# 设计：D7-P3-1 权限模型（可机判的权限/真值面）

---
id: d7-p3-1-permissions-DESIGN
type: design
version: 1.0
status: draft
date: 2026-12-11
depends: [d7-p3-1-permissions-RESEARCH, d6-agent-standard-OPEN-ISSUES]
upstream: null
---

> **Feature**: O-190 · D7-P3-1 权限模型
> **Spec 步骤**: Step 3–4（设计 + Review；本文件为 Step 3 产物，Step 4 独立审查待做）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）
> **输入**: [RESEARCH.md](./RESEARCH.md) v1.3（Step 1–2，PASS-WITH-ISSUES）
> **射程**: 只做**判据 + 凭据 + 事实落点**；物理隔离（容器/只读挂载）**不在本批**（见 §3.7）。

## 1. 目标与非目标

### 1.1 目标

把「只标记永不改写 / 能力裁剪 / 盲写 / 不得自审」四要素落成**可机判的判据**与**可复算的凭据**，并补上「站 ↔ 已加载模型」的**运行时事实**（不造静态真值表）。

### 1.2 非目标（明确不做）

| 不做 | 理由 / 归属 |
|---|---|
| 物理隔离（容器 / namespace / 只读挂载） | 代价高、跨站、可能切断 `--continue`；触发条件未出现（§3.7） |
| 卡面新增 `role` 字段 | 角色由**执行路径结构**推导即可；卡面自报会变成"第二份真值"（§3.1） |
| 修改 `Verdict` / `l2_marks` / `d7_guard` 语义 | 只许**附加**事实，不许改既有判据语义（§3.8） |
| 把 J-1/J-2 改成评审前硬阻断 | 灰度纪律：先报数后定档（同 O-136/O-97）；本批只补事实落点（§3.6） |
| 在站上判「模型族」 | 族表在本仓、不在站上；站上不假装能判族（既有纪律，沿用） |

## 2. 现状事实基线（E1，读码行号）

### 2.1 四要素现状

| 要素 | 已有机制（事实） | 缺口（本设计要补的） |
|---|---|---|
| **只标记永不改写** | `Resolve-D7PhaseChain` L1622-1633：L2 是 advisory、**不翻转**终态；`New-Verdict` L1635-1661 只**记录** `l2_marks`（L1658）；`review.json.l1.record_sha256`（L6613）= "L2 未改写 L1 记录"的凭据；跨租户裁决件写**内核区**而非目标 runDir（`Resolve-ReviewOutputPath` L6422-6431） | **没有"产物本身未被判官改写"的运行时判据**（现有凭据只覆盖 L1 记录） |
| **不得自审** | `Resolve-SelfReviewGuard` L6298-6338（归一后同名 ⇒ 自审，fail-closed）+ 接线 L6615-6652（自审先自动改选 `Select-Reviewer` L6627，换不到才 `exit 8`）+ `review.json.self_review_guard` L6656-6664/L6826；族级 J-1/J-2 判定本体在 `ops/rpc_docs.py` L158/175/219/241/267，消费者 `ops/agent_pair_audit.py` L148/154 | J-1/J-2 **只在事后审计**（报数），不在评审前机判；出网模型族未全覆盖 ⇒ `unknown`（如实） |
| **盲写** | O-92 已落 `review-blind`（卡面开关 L1260-1262；`Build-BlindPrompt` L5820；`review.json.blind` 段 L6867-6883）；主判提示词由 `Build-JudgePrompt` L5749-5772 组装（含卡 body/accept/golden/runId/产物） | **没有"判官可见输入面"的规范化清单与哈希**；`prompt_hash`（L6803/L6817）混入模板与 runId，不能当"输入工件集合"用；`input_hash` 全文件 grep **0 命中**（RESEARCH §3.2） |
| **能力裁剪** | 传输档决定工具面：`http`/`http-local` 走纯 HTTP（`Invoke-Judge` L6077-6113，**无工具**）；`egress` 走站上 `opencode run`（L6038-6058，**有工具**，cwd = `mktemp -d` 临时目录）；`local` 走本机 `opencode run`（L6060-6076，**有工具**，cwd = **调用方当前目录**、无临时目录隔离） | CLI 型判官的 `edit/bash/webfetch` 未裁剪、未声明、未记录；`local` 还缺目录隔离 |

### 2.2 站 ↔ 已加载模型

| 载体 | 语义 | 能否判「已加载」 |
|---|---|---|
| `inventory/models.yaml` `stations` / `conf`（L78-104） | 模型**可**在该站加载 / 配过实例 | 否（RESEARCH §3.3，E3 语义推断） |
| `inventory/model-families.yaml` `linked_state.status`（L87-89） | 已实测登记为 `runtime-not-truth-table` | 否（有意不造静态表） |
| 站上 `/v1/models` | 含 `loaded` / `context_length`（RESEARCH §3.3 实测片段） | **是**（studio 形态） |
| 站上 `/slots` | 槽位占用/上下文；已有探测 `Invoke-SlotGate` L419-455 | **是**（llama-server 形态） |

⇒ 「已加载」是**运行时事实**，只能按次采集；静态登记的形态已在本仓被拒（路线总表 L874-886）。

## 3. 设计决策

### 3.1 D1 角色由执行路径推导（拒绝卡面 `role`）

- `task` 路径 ⇒ 产出者；`review` 路径 ⇒ 判官。**不新增卡面字段**。
- 理由：① D7 契约 §1.4（L93-104）已裁定「主控站/工作站」是**角色不是机器**，判官角色同理应由**位置**定；② 卡面 `role` 可被卡作者自报，等于把权限声明变成"自证"；③ 与既有「隔离靠结构，不靠命名」（`Resolve-ReviewOutputPath` 注释，L6427）同源。
- **被拒方案**：RESEARCH 候选 B 的「卡面 `role` + 判据」。代价 = 新键须进 `Get-FrontMatter` 白名单（L1242 一带）、须防自报、且与 D7 角色轴同名不同义。

### 3.2 D2 写面清单 + 产物未改写判据

- review 路径的**允许写面** = `review.json`（同租户）或 `ops/station-bin/reviews/<producer>/<runId>.review.json`（跨租户，L6422-6431）；**不得写产物与 runDir 其他件**。
- 新增运行时凭据：`Invoke-Judge` 前后各算一次产物 SHA-256，落 `review.json.permission.product {before, after, mutated}`。
- 判据 **PERM-1（产物未改写）**：`before == after` ⇒ pass；不等 ⇒ fail（灰度期**只报数**，不阻断）。
- 既有 `l1.record_sha256` 保留，作为"L1 记录未改写"的独立凭据；两者合起来覆盖"判官不改产物 / 不改 L1 记录"。

### 3.3 D3 能力裁剪（按传输档声明 + CLI 型判官裁剪）

**传输档 → 能力档映射**（机判的唯一定义点）：

| `judge.type` | 调用形态 | 能力档 | 目标态 |
|---|---|---|---|
| `http` / `http-local` | 纯 HTTP chat completions（L6077-6113） | `none`（协议上无工具） | 已达标 |
| `egress` | 站上 `opencode run`（L6038-6058） | `cli-default`（有工具） | `cli-trimmed` |
| `local` | 本机 `opencode run`（L6060-6076） | `cli-default`（有工具，且 cwd 无隔离） | `cli-trimmed` + 临时 cwd |

- **Trim 机制**：CLI 型判官调用时，① 统一在**临时目录**内运行（`egress` 已有 `mktemp -d`；`local` 需补 `Push-Location`）；② 把 `OPENCODE_CONFIG` 指向**临时只读配置**（`permission: edit deny · bash deny · webfetch deny · external_directory deny`）；③ 调用结束清理临时目录。
  - 证据：opencode agent 的 `permission: edit: deny` 形态见仓内调研 [Agent生态升级与多智能体协作架构调研.md](../../../../docs/Agent生态升级与多智能体协作架构调研.md) A.3（L889-895）；`OPENCODE_CONFIG` 为受支持的环境入口见 [Agent跨项目调用标准与迁移复用调研.md](../../../../docs/Agent跨项目调用标准与迁移复用调研.md) L225。
  - ⚠ **未实测**（E5→E1 待实施批验证）：permission 键名、`OPENCODE_CONFIG` 与项目的优先级、`external_directory` 的取值域。实施批须先跑 probe；probe 不过 ⇒ **不静默降级**，记 `trimmed=false` 并进 PERM-2 的 not-pass。
- **记录**：`review.json.metadata.capability = {transport, tools, trimmed, profile_sha256}`。
- 判据 **PERM-2（能力裁剪）**：`tools=none` ⇒ pass；`tools=cli ∧ trimmed=true` ⇒ pass；`tools=cli ∧ trimmed=false` ⇒ not-pass（灰度只报数）。
- **被拒方案**：直接禁 CLI 判官。代价 = 切断出网跨档判官（`JUDGE_TABLE` 的 `egress` 档正是跨传输档优先的来源，L6347-6348），与 P3-2 的异构目标冲突。

### 3.4 D4 盲写 = 输入面清单 + 可复算哈希

**`input_manifest` 定义**（判官**实际可见**的工件集合，不含模板/runId）：

```json
[
  {"role":"card","name":"<card basename>","sha256":"sha256:...","bytes":1234,"chars":1100,"projection":"task+body+accept+golden","truncated":false},
  {"role":"product","name":"agent-output.txt","sha256":"sha256:...","bytes":4567,"chars":4100,"projection":"head+tail:20000","truncated":true}
]
```

- **口径**：manifest 记**来源工件**（文件级哈希），`projection` 记判官实际收到的**文本投影**（card = `task+body+accept+golden`，不含其他 front-matter；product = `head+tail:20000` 或 `full`）。
- `input_hash = sha256( join("\n", "<role>:<name>:<sha256>:<bytes>:<chars>:<projection>:<truncated>") )`，**顺序固定**（card 在前、product 在后），空 manifest ⇒ 空串（不伪造）。
- 落点：`review.json.metadata.input_manifest` + `metadata.input_hash`；盲判路径（`review-blind=true`）另落 `review.json.blind.input_manifest`（不含 product 全文时 `role=card` + `assertions` 摘要）。
- 判据 **PERM-3（输入面受控）**：① `input_hash` 可按 manifest 复算；② `role` 集合 ⊆ `{card, product, assertions}`；出现 `producer_prompt` / `run_log` / `workspace_file` ⇒ fail；③ `truncated=true` 时 `chars` 必须大于 40000（与 L6732-6737 的**字符数**阈值一致；`bytes` 仅作体积记录，不参与该判定）；④ `projection` 必须在封闭枚举内（`full` / `head+tail:20000` / `task+body+accept+golden`）。
- **与 J-2 的关系**：J-2（`cross_input_verdict`，`rpc_docs.py` L267）继续用两侧 prompt 摘要，**本批不替换**（存量审计口径不断裂）；新增 `J-2b`（artifact 级）作为补充判据，灰度报数。理由：`prompt_hash` 混入模板/runId ⇒ 两侧不同只能当下界；`input_hash` 才是"看到的工件集合"。
- **被拒方案**：用 `input_hash` 直接替换 `prompt_sha256` / `prompt_hash`。代价 = 存量 `agent_pair_audit` 读数断裂，且 prompt 摘要仍能证明"载荷不同"（下界有效）。

### 3.5 D5 站 ↔ 已加载模型（运行时快照，fail-closed）

- 采集点：本地引擎派发前 / review 前，复用 `Invoke-SlotGate`（L419-455）的 SSH 探测路径，取 `GET :8080/v1/models` 与 `/slots`。
- **`loaded_snapshot` 字段**（新落点）：

```json
{
  "captured_at": "2026-12-11T12:34:56Z",
  "station": "B",
  "endpoint": "http://127.0.0.1:8080",
  "status": "ok",
  "models": [{"id":"MiniMax-M2.7-...","loaded":true,"context_length":32768}],
  "slots": {"total":4,"busy":0,"queue":0},
  "source": "/v1/models+/slots"
}
```

- 落点：`task` 路径 ⇒ `run.json.loaded_snapshot`；`review` 路径 ⇒ `review.json.metadata.judge_loaded_snapshot`。**仅本地引擎**；egress 判官/模型不适用 ⇒ 不写（不是空值伪装）。
- 判据 **PERM-4（已加载真值）**：本地判官 ⇒ `status=ok ∧ judge.id ∈ models[loaded=true]` ⇒ pass；`status=unknown` ⇒ not-pass（灰度只报数）；egress ⇒ `n/a`。
- **不造静态表**：`models.yaml` 的 `stations`/`conf` 语义不动；`model-families.yaml` 的 `linked_state.status=runtime-not-truth-table` 不动（L87-89）。
- **被拒方案**：把"已加载"写进 `models.yaml`。代价 = 立刻过期且看起来像真值（路线总表 L874-886 已拒绝的形态）。

### 3.6 D6 不得自审：复用，不重造

- 站上 `Resolve-SelfReviewGuard` + `Select-Reviewer` 已落地（L6298-6387），本仓 J-1/J-2 已有消费者（`agent_pair_audit.py`）。
- 本批**不新造判据**；只把 `review.json.permission` 段引用既有 `self_review_guard` 的事实（不复制结构）。
- 未决：J-1/J-2 在**评审前**的机判（当前只在事后审计）⇒ 登记 U-4，不在本批。

### 3.7 D7 物理隔离（C）后置 + 触发条件

- **触发条件**（任一成立才启动）：① 真实数据出现 `PERM-1 fail`（产物被改写）；② 多判官并行落地（P3-2）；③ 判官需读写共享记忆（P3-3）。
- 届时另立 ADR；候选机制 = 独立工作区 / 只读挂载 / 独立用户或 namespace（代价见 RESEARCH U-1）。
- 本批**如实登记为未做**，不写成"已具备"。

### 3.8 D8 兼容、灰度与回退

- 所有新增字段 **additive**；缺字段 ⇒ legacy（不判、不报红）。
- 新判据三态（0 pass / 1 fail / 2 unknown）写 `review.json.permission.guard`，**跑过才加**（同 `d7_guard` 的"顺序承重"纪律，L6849-6853）。
- 灰度期：只打印 `PERM_*` 行 + 落盘报数，**不阻断**；转硬拒须**另一次用户裁决**（同 O-136 口径）。
- 回退：删除新段落读取即可回到现网行为；不迁移、不重算存量产物。

## 4. 接口契约（Step 5 实施的输入）

| # | 落点 | 字段 | 类型 | 缺失时行为 |
|---|---|---|---|---|
| C1 | `run.json` | `loaded_snapshot` | object | 不写（legacy） |
| C2 | `review.json.metadata` | `input_manifest` / `input_hash` | array / string | 不判（legacy） |
| C3 | `review.json.metadata` | `capability {transport,tools,trimmed,profile_sha256}` | object | 不判（legacy） |
| C4 | `review.json.metadata` | `judge_loaded_snapshot` | object | 不判（legacy） |
| C5 | `review.json.permission` | `product {before,after,mutated}` · `guard {PERM-1..4}` | object | 不写（legacy） |
| C6 | `review.json.blind` | `input_manifest`（仅 `review-blind=true`） | array | 不写 |

退出码：**不新增**。复用既有 3（卡/产物缺）/ 4（档位）/ 8（自审）/ 9（入链后写）；PERM 判据灰度期**不产生退出码**。

## 5. 实施批次（供 Step 5 展开）

| 批 | 内容 | 依赖 | 验收锚点 |
|---|---|---|---|
| B1 | 事实落点：`loaded_snapshot`（task/review 两路）+ `input_manifest/input_hash` | 无 | 真实 run 的 `run.json`/`review.json` 出现字段；零行为变化 |
| B2 | 判据本体：`PERM-1..4` 纯函数 + 夹具（**先验红**） | B1 | 每条判据配可打红的反例 |
| B3 | 能力裁剪：CLI 判官只读配置注入 + 统一临时 cwd（`local` 补隔离）+ probe（键名/优先级） | B2 | probe 通过；`capability.trimmed=true` 可读 |
| B4 | 接线 + 灰度报数 + 文档/台账回写 | B1-B3 | `--quick` 全绿；存量卡零行为变化 |

## 6. 验收判据（Step 7 CHECKLIST 的骨架）

1. **A1**：本地引擎派发的真实 run 里，`run.json.loaded_snapshot.status=ok` 且可复算（同一时刻重采一致）。
2. **A2**：同一产物重复 review 两次 ⇒ `input_hash` **相同**；产物改 1 字节 ⇒ **变红**。
3. **A3**：`PERM-1..4` 各有一条能打红的反例（先验红）。
4. **A4**：存量卡零行为变化（`rpc_check --quick` 全绿；review 输出与现网逐字一致，除非走新字段）。
5. **A5**：物理隔离未做 ⇒ 在文档中显式登记（不得读成"已具备"）。
6. **A6**：egress 判官/模型的 `loaded_snapshot` **不写**（避免空值伪装）。

## 7. 风险与未决项

| # | 风险 / 未决 | 处置 |
|---|---|---|
| U-1 | 物理隔离边界（承 RESEARCH U-1） | 本批不做；触发条件见 §3.7 |
| U-2 | `input_hash` 定义（本设计 §3.4 给出） | Step 4 独立复核；实施前冻结 |
| U-3 | opencode permission 键名 / `OPENCODE_CONFIG` 优先级未实测 | B3 probe；不过 ⇒ `trimmed=false` 并 not-pass（不静默降级） |
| U-4 | J-1/J-2 评审前阻断缺失 | 登记，不在本批；先报数后定档 |
| U-5 | `/v1/models` 在 llama-server 形态可能不存在（仅 studio 有 `loaded`） | `status=unknown` + PERM-4 not-pass；不猜 |
| U-6 | 截断阈值（40000）变更会使 `truncated/bytes` 判据漂移 | 阈值引用唯一常量；改阈值须同步夹具 |

## 8. 与既有批次的边界

| 既有批次 | 关系 |
|---|---|
| D7-P2-1（L1 机械门） | 本批复用 `l1.record_sha256`，不改 L1 判据 |
| D7-P2-2（结论契约） | 本批在 `review.json` 增 `permission` 段，不改 `contract` / `merged` |
| D7-P3-2（编排/多判官） | 本批只做单判官事实面；多判官调度仍归 P3-2（`Merge-JudgeFindings` 不动） |
| D7-P3-3（记忆门） | 无交集 |
| O-92（双盲重推导） | 本批把 `blind` 的输入面纳入 `input_manifest`；不改盲判逻辑 |
| O-188（权限面采集） | 采集对象不同：O-188 = claude settings；本批 = 判官传输档/能力 |

## 9. 幻觉抑制审查（Step 3 自检）

### 9.1 引用核对（F1–F4）

| 声明 | 证据位置 | 状态 |
|---|---|---|
| L2 advisory、不翻转终态 | `agent-cli.ps1` L1622-1633 | ✅ E1 |
| `l2_marks` 只记录 | 同文件 L1658 | ✅ E1 |
| `record_sha256` 存在于 review.json | 同文件 L6613 | ✅ E1 |
| 跨租户裁决件写内核区 | 同文件 L6422-6431 | ✅ E1 |
| 自审门 + 自动改选 + 留档 | 同文件 L6298-6338 / L6615-6652 / L6826 | ✅ E1 |
| judge 提示词可见面 | 同文件 L5749-5772；截断 L6732-6737 | ✅ E1 |
| `http*` 无工具 / CLI 有工具 | 同文件 L6038-6113 | ✅ E1 |
| `prompt_hash` 是提示词哈希 | 同文件 L6803 / L6817 | ✅ E1 |
| J-1/J-2 判定本体与消费者 | `rpc_docs.py` L241/L267；`agent_pair_audit.py` L148/L154 | ✅ E1 |
| `linked_state=runtime-not-truth-table` | `model-families.yaml` L87-89 | ✅ E1 |
| `input_hash` 全文件 0 命中 | RESEARCH §3.2（grep） | ✅ E1 |
| opencode `permission: edit deny` 形态 | 仓内调研 A.3（L889-895） | E3（外部文档转述） |
| `OPENCODE_CONFIG` 入口 | 仓内调研 L225 | E3（外部文档转述） |

**F1**：仓内读取日 2026-12-11（现行工作树）。**F2**：外部/转述证据标 E3，不以 E1 冒充。**F3**：外部锚点沿用 RESEARCH E-1/E-4/E-5（隔离是边界、judge 零上下文）。**F4**：未实测项集中在 §7 U-3/U-5，已在正文标注。

### 9.2 设计自检结论

- 未改变任何既有判据语义；新增均为 additive。
- 「四要素」中**不得自审已落地**（不重造）、其余三项补**事实+判据**；物理隔离**明确后置**。
- 站点边界如实：J-1/J-2 仍事后审计；`/v1/models` 仅 studio 形态可判 `loaded`。

## 10. 参考文献

**仓内**
- `ops/station-bin/agent-cli.ps1`（L1622-1661 / L5749-5772 / L6034-6116 / L6298-6387 / L6422-6431 / L6615-6664 / L6731-6737 / L6803-6853）
- `ops/rpc_docs.py`（L158 / L175 / L219 / L241 / L267）；`ops/agent_pair_audit.py`（L148 / L154）
- `inventory/model-families.yaml`（L87-89）；`inventory/models.yaml`（L78-104）
- [D7 协议契约](../../D7-PROTOCOL-CONTRACT.md) §1.3/§1.4（红线 2、角色定义）
- [D7 结论契约](../../D7-PROTOCOL-CONCLUSION-CONTRACT.md) §5（权限隔离边界）
- [路线总表 §4.3](../../../../docs/2026-09-23_D6-D7分阶段执行方案.md)（D7-P3-1 退出判据；L874-886 拒绝静态真值表）
- [RESEARCH.md](./RESEARCH.md) v1.3；[Step 2 审查](../_review/2026-12-11_step2.md)

**外部（转述，读取日 2026-12-11）**
- OWASP DevSecOps Guideline — AI Agent and MCP Security（isolation is the boundary）
- IETF draft-baysal-asimov-safety-architecture-00（stateless / context-free judge）
- arXiv 2602.13275（Critic 不可访问源材料）
