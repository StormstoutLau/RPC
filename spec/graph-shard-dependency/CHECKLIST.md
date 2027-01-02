# 审查验收 Checklist：片间依赖边从「只记录」到「可执行」

---

id: graph-shard-dependency-CHECKLIST
type: design
version: 1.0
status: accepted
date: 2026-10-31
depends: [graph-shard-dependency-IMPLEMENTATION, graph-shard-dependency-DESIGN]
upstream: null

---

> **Feature**: 三期验收（乙 / 甲1 / 甲2），每期独立过门；甲1 通过**不**等于「依赖边已可执行」。
> **创建日期**: 2026-10-31
> **状态**: 已验收（**有条件通过**：48 项 = 44 通过 + 0 失败 + 4 待办；条件 = 真站实测完成后转正式通过）
> **Spec 步骤**: Step 7-8, 10
> **基于实施**: [IMPLEMENTATION.md](./IMPLEMENTATION.md)
> **基于设计**: [DESIGN.md](./DESIGN.md)

---

## 0. 验收门总览

| 门 | 覆盖 | 通过判据 | 状态 |
|---|---|---|---|
| **M0 前置** | DESIGN §1.3 语义裁定（含 `after=` 边界） | 用户批复 S1/S2 与「`after=` 本批不做」（台账 `O-184` 留痕；证据 = 调研 §8/§9） | ☑（2027-01-02 批复；O-184 已关闭） |
| **M1 乙** | G1 | 带 `needs` ⇒ exit 2、零子进程；无 `needs` 行为不变 | ☑（`8aee7616`；838/0） |
| **M2 甲1** | G2/G3 | 串行链可跑；宽度判据生效；上游失败 ⇒ `SPLIT_SKIPPED` | ☑（`1c848948`；854/0） |
| **M3 甲2** | G4 | 依赖片真读到上游产物；缺口/摘要不符响亮失败 | ◐（离线 XPORT①–⑦ 绿；真站两片依赖链待跑） |
| **M4 不变式** | DESIGN §8 | 8 条逐条有验证方法 | ☑ |
| **M5 门禁** | 全量 | `rpc_check --quick` 无红；夹具全绿；`id_site_census` 无漂移 | ☑（45 绿/2 黄/0 红；863/0） |
| **M6 文档** | 收尾 | 台账 / 索引 / 本表证据齐全，无「文档比证据新」 | ☑（2027-01-02 回写） |

---

## 1. 文档一致性验收（Step 8）

### 1.1 调研 ↔ 设计

| 检查项 | 状态 | 说明 |
|---|---|---|
| DESIGN 的设计决策可追溯到调研 | ☑ | §1.5 三条前提更正、§2.1 九系统、§3 M1-M5 |
| 调研的关键发现被 DESIGN 使用 | ☑ | 「边无执行语义 + 产物无通道」⇒ 乙/甲1/甲2 分期 |
| 无文档间矛盾 | ☑ | 尤其 `needs` 语义：调研 §6-3 与 DESIGN §1.3 同一取舍 |

### 1.2 设计 ↔ 实施

| 检查项 | 状态 | 说明 |
|---|---|---|
| DESIGN 的模块在 IMPLEMENTATION 有对应 T 项 | ☑ | T1-T7 一一对应 §3.2 |
| 接口签名一致 | ☑ | `Get-SplitWaves` / `Get-SplitDispatchPlan -Width` |
| 不变式在实施中有落点 | ☑ | 不变式 2 ⇒ T4 单波退化；3 ⇒ 唯一计算点 |
| 无实施未覆盖的设计 | ☑ | 甲2 的 digest 只做校验，不做复用（DESIGN §1.2-5 已写） |

### 1.3 实施 ↔ 本表

| 检查项 | 状态 | 说明 |
|---|---|---|
| 每个 T 项有验收项 | ☑ | T1→§2.1；T2/T3/T4→§2.2；T5/T6→§2.3；T7→§3；T8→§2/§5；T9→§9 |
| 本表每项可追溯 T 项 | ☑ | 证据列写命令或 run id |

### 1.4 术语一致性

| 术语 | 调研 | DESIGN | IMPLEMENTATION | 一致 |
|---|---|---|---|---|
| `needs` | 数据依赖（新版） | 数据依赖（§1.3-S1） | 同 | ☑ |
| 波次 / `waves` | Kahn 分层 | `Get-SplitWaves` 唯一计算 | T2 | ☑ |
| 宽度 / `width_max` | 单层最大宽度 | 容量判据 | T3 | ☑ |
| 跳过 / `SPLIT_SKIPPED` | 失败传播 | §3.4 | T4 | ☑ |

---

## 2. 功能验收

### 2.1 乙（M1）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| 带 `needs` 被拒 | `NEEDS-乙①–④` 夹具 | rc=2；日志含 `SPLIT_NEEDS_UNSUPPORTED`；**零子进程** | ☑ | `8aee7616`：pass=838 fail=0（甲1 起 ①② 改为波次派发期望，乙读数保留在 `8aee7616`） |
| 先验红 | 旧实现跑同组 | 旧实现 rc=0（证明确为新增行为） | ☑ | 旧实现 `pass=836 fail=2`（NEEDS-乙①② 红） |
| 无 `needs` 零变化 | `O141-split①–⑨` | 全绿，派发序/日志不变 | ☑ | `FM_GOLDEN_TEST pass=863 fail=0` |

### 2.2 甲1（M2）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| 串行链可跑 | `O141-split⑩` | 不再 `SPLIT_INFEASIBLE`；波次 `[[1],[2],[3]]` | ☑ | `1c848948`：4 片串行链（宽度 1）exit 0、派发 4 片按序、波次 `[[1],[2],[3],[4]]` |
| 宽度超容量拒绝 | `O141-split⑪` | exit 18；日志含 `width 4` | ☑ | `1c848948`：`wave #1 width 4`、零子进程 |
| 波次纯函数 | `WAVES①–⑩` | 含恒 ok 桩**先验红**；无环/菱形/越界/0 片正确 | ☑ | `1c848948`：先验红 `fail=20` → 绿；WAVES①–⑩ 全 PASS（含 ⑧ 同源对照） |
| 失败传播 | `NEEDS-甲1` | 下游不派发；`SPLIT_SKIPPED`；整体 rc=1 | ☑ | `1c848948`：仅派发 shard 1；`SPLIT_SKIPPED shard=2/3`；join `skipped_count=2`/`status=skipped` |
| 无 `needs` 单波退化 | 既有夹具 + 新断言 | `waves=[[1..n]]`、`width=n` ⇒ 旧判等价 | ☑ | WAVES①（无边 3 片 ⇒ 单波 width_max=3）+ `O141-split①–⑨` 全绿 |

### 2.3 甲2（M3）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| 产物可见 | `XPORT③` + **真站两片依赖链** | 依赖片 runDir/`.attach/` 有上游件 | ◐ | 离线 `XPORT③` PASS（`74eb5726`）；**真站两片依赖链待跑**（见 §6） |
| 上游零产物 | `XPORT①` | `SPLIT_PRODUCT_MISSING`，中止后续波次 | ☑ | `74eb5726`：`SPLIT_PRODUCT_MISSING: shard=1`，仅派发 shard 1 |
| 摘要不符 | `XPORT②` | `SPLIT_DIGEST_MISMATCH`，中止 | ☑ | `74eb5726`：`SPLIT_DIGEST_MISMATCH: shard=1`，仅派发 shard 1 |
| 无 manifest | `XPORT④` | 不派生、不改子卡；行为与甲1 一致 | ☑ | `74eb5726`：无 manifest 派生、无 `--Attach`、rc=0 |
| 无 needs 零变化 | `XPORT⑤` | 子卡 front-matter 逐字不变 | ☑ | `74eb5726`：子卡无 `evidence-manifest`、无 `--Attach`、rc=0 |

---

## 3. 接口验收

| 验收项 | 通过条件 | 状态 |
|---|---|---|
| `Get-SplitWaves` 签名与 DESIGN §4.1 一致 | 参数名 `-Edges` / `-ShardCount`；返回键 `ok/waves/width_max/reasons` | ☑（WAVES①–⑩ 真调用） |
| `Get-SplitDispatchPlan` 参数与 DESIGN §4.2 一致 | `-Width`；`-ShardCount` 已删除；夹具同步 | ☑（O141-split①–⑧ 改 `-Width` 全绿） |
| `join.json` 字段与 DESIGN §6.1 一致 | 含 `waves/width_max/skipped/skipped_count`；`needs_graph` 标注保留 | ☑（NEEDS-甲1 join 断言 + O141-split⑫ 结构护栏） |
| 日志行固定 | `SPLIT_NEEDS_UNSUPPORTED` / `SPLIT_SKIPPED` / `SPLIT_PRODUCT_MISSING` / `SPLIT_DIGEST_MISMATCH` / `SPLIT_TRANSFER_FAIL` | ☑（五类均有夹具断言：NEEDS-乙①②/NEEDS-甲1/XPORT①②/XPORT⑦） |

---

## 4. 不变式验收（DESIGN §8）

| 不变式 | 验证方法 | 状态 |
|---|---|---|
| 1 坏声明先于副作用 | 夹具断言 `Start-Process` 调用数为 0（桩计数） | ☑（NEEDS-乙④：`SPLIT_NEEDS_FAIL` + 零子进程） |
| 2 零声明零变化 | 既有 `O141-split①–⑨` + 派发序断言 | ☑（NEEDS-乙③ / XPORT⑤ / O141-split①–⑨ 全绿） |
| 3 唯一计算点 | 结构护栏：`Invoke-SplitTask` 内**无**就地 Kahn/宽度实现（文本扫描） | ☑（O141-split⑫：调 `Get-SplitWaves`/`Get-SplitDispatchPlan -Width`，无 `indeg`） |
| 4 并发是闸门不是准入 | 串行链通过 + 宽度超限拒绝两例 | ☑（O141-split⑩ 宽度 1 通过；⑪ 宽度 4 exit 18） |
| 5 上游失败不被遮掩 | 跳过例：下游 runDir 不存在、日志有 `SPLIT_SKIPPED` | ☑（NEEDS-甲1：仅派发 shard 1 + 占位 `rc=SKIPPED`） |
| 6 只搬声明件 | 注入目录内容 ⊆ manifest `state` 白名单 | ☑（XPORT③：attach 仅含 `shard-written.txt`） |
| 7 无常驻件 | 静态扫描：无新 daemon / 无新退出码 | ☑（改动仅 `agent-cli.ps1`/夹具/探针卡；失败沿用 1、容量 18） |
| 8 文档不引行号 | 新增文档无 `agent-cli.ps1:NNNN` 形态 | ☑（新增注释与文档用函数名定位） |

---

## 5. 错误处理验收

| 场景 | 触发方式 | 预期行为 | 状态 |
|---|---|---|---|
| 悬空 / 歧义 / 自指 / 环 | `NEEDS①–⑥` | `SPLIT_NEEDS_FAIL` exit 2，零子进程 | ☑（既有 NEEDS⑧–⑪ + NEEDS-乙④） |
| 带 `needs`（乙期） | `NEEDS-乙①` | exit 2，零子进程 | ☑（`8aee7616`；甲1 起改为波次派发） |
| 宽度超容量 | `O141-split⑪` | exit 18 | ☑（`wave #1 width 4`、零子进程） |
| 上游失败 | `NEEDS-甲1` | 下游不派发 + `SPLIT_SKIPPED` | ☑（仅派发 shard 1；rc=1） |
| 上游零产物 | `XPORT①` | 中止 + `SPLIT_PRODUCT_MISSING` | ☑（仅派发 shard 1；rc=1） |
| 摘要不符 | `XPORT②` | 中止 + `SPLIT_DIGEST_MISMATCH` | ☑（仅派发 shard 1；rc=1） |
| 回收/注入通道失败 | `XPORT⑦` | 中止 + `SPLIT_TRANSFER_FAIL` | ☑（⑦a 日志缺 `TASK_DONE dir=`；⑦b 回收不全 pulled=1 expected=2） |

---

## 6. 真站与性能

| 项 | 目标 | 实测 | 状态 |
|---|---|---|---|
| 甲1 串行链真跑 | 三波完成，`SPLIT_DONE all_ok=true` | 待跑 | ☐ |
| 甲2 两片依赖链真跑 | 依赖片读到上游件（站上证据） | 待跑 | ☐ |
| 波次间主控开销 | **只记数**（回收 + 注入 + 再派发墙钟），不设阈值 | 待跑 | ☐ |

★ 未跑即记「未实测」，不得写成「已通过」（调研 §6-1/2）。

---

## 7. 兼容性

| 环境 | 状态 | 说明 |
|---|---|---|
| Windows PowerShell 5.1 | ☑ | `agent-cli.ps1` 唯一运行面；夹具真跑 `pass=863 fail=0` |
| UTF-8 BOM | ☑ | `ps1-bom` 门禁（22 文件/0 失败） |
| 无 `py` 环境 | ☑ | 顶层注册表载入已有 fail-closed，本批不新增依赖 |

---

## 8. ADD 审计（Step 10）

### 8.1 Spec 质量门（Phase 0）

| 维度 | 得分（0-1） | 说明 |
|---|---|---|
| 可测试约束 | 1 | 每期有夹具与判据 |
| 模块映射 | 1 | T1-T7 ↔ DESIGN §3.2 |
| 接口契约 | 1 | §4.1/§4.2/§6.1 |
| 修正项 | 1 | 调研 §1.5 三条更正已并入 |
| 跨模块契约 | 1 | join.json / 日志行 / 既有 `Resolve-*` |
| **总分** | 5/5 | **档位**: T1 |

### 8.2 审计发现

| 严重性 | 发现 | 证据 | 修复建议 |
|---|---|---|---|
| P1 | 无 | — | — |
| P2 | 无 | — | — |
| P3 | digest 判定口径基线未定义期望值来源 | XPORT② 覆盖 `sha256:<64hex>` 比对；`sha256` 仅算法名不比；其它 fail-closed | 已在实现与 orca-main P-008 IMPLEMENTATION §2.4 固化 |
| P3 | 乙期判据（rc=2）在甲1 起失效，易被误读为回归 | `8aee7616` 读数保留；甲1 起 `NEEDS-乙①②` 改为波次期望 | 已在 orca-main P-008 文档与测试名注明 |
| P3 | 真站实测未跑（E5） | §6 三项待跑 | 安排真站派发后补测（U-3-T/PERF-1） |

### 8.3 Iron Law

- [x] 断言恒真式已排除（`WAVES` 组必须有能打红的反例）
- [x] 单文件检查盲区已排除（接线断言 + 结构护栏）
- [x] 设计文档独有约束有测试（不变式 3/6）
- [x] 阻断性修正有测试（乙期 T1）

---

## 9. 文档完整性

| 文档 | 存在 | 与实现一致 |
|---|---|---|
| 调研（`docs/research/2026-10-31_片间依赖边从观测到执行_调研.md`） | ☑ | ☑ |
| DESIGN.md | ☑ | ☑ |
| IMPLEMENTATION.md | ☑ | ☑ |
| CHECKLIST.md（本文件） | ☑ | ☑ |
| 台账 `O-184` 回写 | ☑ | ☑（2027-01-02 关闭） |
| `docs/research/README.md` 索引行 | ☑ | ☑（已补实施状态） |

---

## 10. 验收结论

### 10.1 统计

| 类别 | 总数 | 通过 | 失败 | 待办 |
|---|---|---|---|---|
| 文档一致性 | 13 | 13 | 0 | 0 |
| 功能 | 13 | 12 | 0 | 1 |
| 接口 | 4 | 4 | 0 | 0 |
| 不变式 | 8 | 8 | 0 | 0 |
| 错误处理 | 7 | 7 | 0 | 0 |
| 真站/性能 | 3 | 0 | 0 | 3 |
| **总计** | **48** | **44** | **0** | **4** |

### 10.2 验收决定

- [ ] 验收通过（M0-M6 全绿）
- [x] 有条件通过：离线夹具/门禁/文档全绿（44/0/4）；条件 = 真站实测（甲1 串行链、甲2 两片依赖链、波次间开销）完成后转正式通过
- [ ] 验收失败：<原因>

### 10.3 签字

| 角色 | 签字 | 日期 |
|---|---|---|
| 实施者 | DeepSeek-V4.1-Flash | 2027-01-02 |
| 审查者 | RULE-5 异基座（NVIDIA Nemotron 3 Ultra free，见 orca-main P-008 REVIEW-R5-QWEN） | 2027-01-02 |

---

## 11. 后续行动

| 行动 | 责任人 | 状态 |
|---|---|---|
| M0：用户在 `O-184` 批复 DESIGN §1.3-S1/S2 | 用户 | ☑（2027-01-02 批复） |
| 按期更新 `O-184` 状态（乙 / 甲1 / 甲2） | 实施者 | ☑（2027-01-02 关闭） |
| 真站两片依赖链实测并留证据 | 实施者 | ☐（待跑，E5） |
| M5：登记「按输入哈希复用（M5 幂等）」为后续（如触发） | 实施者 | ☐（未触发） |
| 记录开发日志（若跨批次有经验） | 实施者 | ☑（orca-main DEVLOG 2027-01-02 两条） |
