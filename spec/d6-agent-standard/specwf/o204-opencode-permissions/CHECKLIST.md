# 审查验收 Checklist：O-204 opencode 通道权限面显式化

---
id: o204-opencode-permissions-CHECKLIST
type: design
version: 1.1
status: accepted
date: 2027-01-01
depends: [o204-opencode-permissions-IMPLEMENTATION, o204-opencode-permissions-DESIGN, o204-opencode-permissions-RESEARCH]
upstream: null
---

> **Feature**: O-204 · opencode 通道权限面显式化（`opencode.jsonc` 显式 `permissions` + `agents.readonly` deny-by-default + wrapper `--agent readonly` + 真值/门禁 + A 站试点 → B/C 铺开）
> **创建日期**: 2027-01-01
> **状态**: 已验收（Step 10：§2 验收项 51/51 ☑；门禁 `--quick` PASS 44 绿/2 黄/0 红 · 文档门禁 6/6 PASS · `stations` PASS（ocperm3）· 单测 70/70 · golden 825/0 · 全量 py 测试 81/81；边界 10 项如实登记（§7 9 + §5 trim 1），**O-205（P1）判官 trim 既有缺陷未处置**并列于 §9）
> **Spec 步骤**: Step 7–8, 10
> **基于实施**: [IMPLEMENTATION.md](./IMPLEMENTATION.md)（v1.1 `verified`）
> **基于设计**: [DESIGN.md](./DESIGN.md)（v1.2 `verified`）
> **基于调研**: [RESEARCH.md](./RESEARCH.md)（v1.1 `verified`）
> **口径**: 证据分级按 `F:\Spec_Workflow` E1–E5（E1 本会话实测 / E2 本仓留档 / E3 外部文档 / E4 推断 / E5 未验证）。**本表验收读数均为 E1**（本会话实测/门禁实跑）；引用文件/审查报告为 E2 留档；引擎行为外部锚点（E-1..E-3）见 RESEARCH §3.2（E3）。

---

## 1. 文档一致性验收（Step 8）

### 1.1 RESEARCH.md ↔ DESIGN.md 对齐

| 检查项 | 状态 | 说明 |
|---|---|---|
| DESIGN 设计决策可追溯到 RESEARCH（§2.1 映射表） | ☑ | DESIGN §2.1 十行映射覆盖三站现状/引擎规则/T1–T11/缺口/门禁 |
| RESEARCH 关键发现（V2 规则、ask 自动拒绝、deny-by-default、external_directory、层顺序、历史卡冲突）被 DESIGN 使用 | ☑ | DESIGN §2.1/§4.2/§6.2 逐条引用 |
| RESEARCH 未决项 U-1..U-6 + DESIGN 新增 U-7 在 DESIGN §11 有对应处置 | ☑ | U-1..U-6 来自 RESEARCH §6.4；U-7 为 DESIGN 派生（续跑 + `.env` 匹配）；DESIGN v1.2 试点回写全部结果 |

### 1.2 DESIGN.md ↔ IMPLEMENTATION.md 对齐

| 检查项 | 状态 | 说明 |
|---|---|---|
| DESIGN §3.2 模块表每模块在 IMPLEMENTATION §1 有对应改动（W1–W12） | ☑ | 真值 W1 · 判据 W2 · 探针/接线 W3 · wrapper W4 · golden W5 · 单测 W6 · 站上配置 W7 · 狗粮卡 W8 · 台账 W9 · 证据 W10 · 文档 W11 · 索引 W12 |
| DESIGN §4.1–§4.7 接口在 IMPLEMENTATION §4 有一致性核对 | ☑ | IMPLEMENTATION §4 逐项 ✅（含 `_oc_rules_equal` helper 说明） |
| DESIGN §7 错误处理表每行在 IMPLEMENTATION §6 有落点与测试 | ☑ | DESIGN §7 共 18 行 → IMPLEMENTATION §6 映射 16 行（合并同类：`agents` 三态合 1 行、golden 两行合 1 行），每行均有单测/golden/试点落点 |
| DESIGN §8 不变式 1–9 在 IMPLEMENTATION §7 有实施位置与验证方式 | ☑ | §7 九行逐条对应（#9 为「有条件通过」，trim 既有缺陷另立 O-205） |
| 无设计未覆盖的实施（派生项已登记 DR-1..DR-4） | ☑ | DR-1 O-205 · DR-2 三张卡 · DR-3 golden 断言数 · DR-4 `_oc_rules_equal` |

### 1.3 IMPLEMENTATION.md ↔ CHECKLIST.md 对齐

| 检查项 | 状态 | 说明 |
|---|---|---|
| IMPLEMENTATION §1–§10 功能点在 CHECKLIST §2–§6 有验收项 | ☑ | 共 51 项：真值 6（C-01..06）/ 判据 10（07..16）/ wrapper 4（17..20）/ golden 4（21..24）/ 单测 4（25..28）/ 站上配置 8（29..36）/ 试点 11（37..47）/ 卡与台账 4（48..51） |
| CHECKLIST 每项可追溯到 IMPLEMENTATION 章节/证据 | ☑ | 每项「证据」列引 IMPLEMENTATION § 或 evidence 文件 |

### 1.4 术语一致性

| 术语 | RESEARCH | DESIGN | IMPLEMENTATION | 一致 |
|---|---|---|---|---|
| `permissions` / `agents.readonly` / `agents.<id>.permissions` | 同 | 同 | 同 | ☑ |
| `--agent readonly` / `$ocAgentArg` | — | 同 | 同 | ☑ |
| `[ocperm]` / `validate_opencode_permissions` / `ocperm_checked` | — | 同 | 同 | ☑ |
| deny-by-default（`*/* deny` → read/glob/grep allow → `.env` 三条） | 同 | 同 | 同 | ☑ |
| 「写型 wrapper 命令行零回归；权限面仅受控变化」 | 同 | 同 | 同 | ☑ |
| U-1..U-7 / O-205 / DR-1..DR-4 | RESEARCH 仅 U-1..U-6；U-7/O-205/DR 为 DESIGN/IMPLEMENTATION 新增 | 同 | 同 | ☑（新增项已在 DESIGN/IMPLEMENTATION 定义） |

### 1.5 双向引用与断言延续

| 检查项 | 状态 | 说明 |
|---|---|---|
| 四文档互引成立（`doclinks` PASS） | ☑ | Step 7 后自查 496 篇 · 失效 0；Step 10 终态复跑 **501 篇** · 失效 0 |
| 引用的先例/ADR 存在（O-188 DESIGN、ADR-0019/0004/0007/0010） | ☑ | 见 RESEARCH §7 / DESIGN §2.2 |
| 证据分级在引用处保持同级标注 | ☑ | T1–T11 E1；E-1..E-3 E3；历史卡「侥幸通过」E4；U 项逐条标级 |

### 1.6 Step 8 独立审查记录与 findings 处置

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族；输入面隔离 = 四文档合并文本）。
- **结论**：**PASS-WITH-ISSUES**（21 findings：P2×11 / P3×10，无 P1；均已处置）。
- **报告**：[../_review/2027-01-01_o204_step8.md](../_review/2027-01-01_o204_step8.md)（原始输出附件 [../_review/attachments/2027-01-01_o204_step8/review-out.md](../_review/attachments/2027-01-01_o204_step8/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P2 | DESIGN §4.3 vs §4.4 取行规则矛盾 | ✅ §4.3 统一「最后一行 `{`」 |
| 2 | P2 | DESIGN §4.7 编号缺 V16/V17 | ✅ 改 V1..V17（23 条），补 V16 行 |
| 3 | P2 | DESIGN §10.1 仍写 V1–V13 | ✅ 改 V1–V17（V17 Step 6 新增） |
| 4 | P2 | IMPLEMENTATION §4 写 V1–V16 | ✅ 改 V1–V17 |
| 5 | P2 | DESIGN §7 缺 id≠readonly 行 | ✅ 补该错误行 |
| 6 | P2 | CHECKLIST §1.1 U-1..U-7 来源 | ✅ 改「RESEARCH U-1..U-6 + DESIGN 新增 U-7」 |
| 7 | P2 | T11 未进 RESEARCH | ✅ RESEARCH v1.2 补 T11（§3.3/§2.1/§5.2） |
| 8 | P2 | CHECKLIST §1.2 错误表行数 | ✅ 改「DESIGN §7 18 行 → IMPL §6 16 行（合并同类）」 |
| 9 | P2 | CHECKLIST §1.3 分类计数 | ✅ 改 51 项分解（6/10/4/4/4/8/11/4） |
| 10 | P2 | W11 超前列 step8/10 报告 | ✅ 标「计划产物」 |
| 11 | P2 | T11 证据链弱 | ✅ 补 T11 读数 + A 站 A9a/A9b |
| 12 | P3 | RESEARCH §3.2 缺 OPENCODE_CONFIG 层 | ✅ 补注（实测位于全局与 agent rules 之间） |
| 13 | P3 | 术语表追溯失真 | ✅ 注明 RESEARCH 仅 U-1..U-6 |
| 14 | P3 | doclinks 时间口径超前 | ✅ 改「Step 7 后自查；Step 10 再复跑」 |
| 15 | P3 | C-33 build 新增措辞 | ✅ 改「新增 5 条，有效新增为 external_directory deny」 |
| 16 | P3 | C-46 缺 trimmed 口径 | ✅ 补「trimmed=true 仅表示传入 profile」 |
| 17 | P3 | A8a/A8d 编号缺说明 | ✅ IMPLEMENTATION §5.2 补说明 |
| 18 | P3 | C-25 47→70 与 48/69 混淆 | ✅ 注先验红不含 V17（69）、后验含（70） |
| 19 | P3 | §6 与 §1.5 doclinks 状态 | ✅ §6 注「单项已跑，完整门禁待 Step 10」 |
| 20 | P3 | sha 漂移无负例/旧态未跑 | ✅ §7 A-09 登记边界；Step 10 结论并列 |
| 21 | P3 | Step 10 结论须并列 O-205 P1 | ✅ Step 10 结论回填时并列 |

## 2. 功能验收

### 2.1 真值（`inventory/agent-runtime.yaml`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| C-01 `opencode.permissions` = 5 条有序规则 | 读 YAML / `yaml.safe_load` | 逐条与 DESIGN §4.1 一致、顺序保留 | ☑ | IMPLEMENTATION W1/§3.4；单测 V16 顺序保真 |
| C-02 `opencode.readonly_agent` = id `readonly` / mode `primary` / permissions 7 条 | 读 YAML | 与 DESIGN §4.1 一致（`*/* deny` 首位） | ☑ | W1/§3.4；单测 V11b/V11c/V17 |
| C-03 三站 `opencode.sha256` 与站上实读一致 | `stations` (a) | `A=62413fd9…` · `B/C=1c52906b…` 与基线一致 | ☑ | `stations` PASS：`A=62413fd990a95afa B=1c52906b2a0fc460 C=1c52906b2a0fc460` |
| C-04 旧「无 permissions 键 / O-204 另立」注释已替换为 O-204 口径注记 | 读 `agent-runtime.yaml` L66-76 | 含显式化口径 / 写型 shell 旁路非硬边界 / 门禁与试点说明 | ☑ | IMPLEMENTATION W1 |
| C-05 `plugins.yaml` 未复制权限真值（本批未改） | `git diff` 分文件核对 | 本批 diff 无 `plugins.yaml` | ☑ | 改动清单 W1–W12 不含 `plugins.yaml` |
| C-06 真值 `readonly_agent.id` 必须为 `readonly`（防 wrapper 硬编码漂移） | 单测 V17 | id ≠ readonly ⇒ warn n=0 | ☑ | 单测 70/70 |

### 2.2 判据（`ops/rpc_agent_runtime.py` / `ops/rpc_stations.py`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| C-07 `_parse_ocperm_facts` 解析合法/空/坏/带前导噪声 | 单测 V1/V2 | 合法 ⇒ dict；空/坏 ⇒ None；带警告行仍取最后 `{` 行 | ☑ | 70/70 |
| C-08 `_oc_rules_norm` 严格三键/字符串/保序 | 单测 V7/V14/V16 | 非 list/缺键/多键/非字符串 ⇒ None；顺序保留 | ☑ | 70/70 |
| C-09 `_oc_rules_equal` 顺序敏感 + None 语义 + 差异详情 | 单测 V5/V6/V6b/V11c/V14 | 换序/多/少/形态非法 ⇒ detail（why 含 got/exp）；不抛异常 | ☑ | 70/70 |
| C-10 `validate_opencode_permissions` 正向 | 单测 V3 | 无 detail/warn · n=1 · info 含「与基线一致」 | ☑ | 70/70 |
| C-11 缺 `permissions` 键 ⇒ detail「缺 permissions 键」 | 单测 V4 | detail 命中 | ☑ | 70/70 |
| C-12 deprecated 键 `permission`/`agent` ⇒ detail | 单测 V8/V8b | detail 含 deprecated | ☑ | 70/70 |
| C-13 `agents` 严格集合（缺/多/非对象/非 dict） | 单测 V9/V10/V15/V15b | detail 文案三类区分 | ☑ | 70/70 |
| C-14 `agents.readonly` mode/permissions 漂移 + 未登记键 | 单测 V11/V11b/V11c/V12 | detail 命中 | ☑ | 70/70 |
| C-15 真值缺失 / facts None ⇒ warn n=0（不冒充通过） | 单测 V13/V13b | warn 且 n=0、无 detail | ☑ | 70/70 |
| C-16 `[ocperm]` 探针 + `check_stations` (m) 接线 + note `/ocpermN` | `stations` 实跑 | 三站 info 一致；note 含 `ocperm3` | ☑ | `stations` PASS：`/mcp6/perm3/ocperm3/bridge1`；三站「opencode 权限面与基线一致（permissions 5 条 · agents.readonly 7 条）」 |

### 2.3 wrapper（`ops/station-bin/agent-cli.ps1`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| C-17 `$ocAgentArg` 定义行（readonly → `--agent readonly` / 写型空串） | golden ①②③④ | 定义行逐字 + 分支断言 PASS | ☑ | golden 825/0（先验红 818/7） |
| C-18 两处 task `opencode run`（首跑/续跑）均拼 `$ocAgentArg` | golden ⑤⑥⑦ | 计数=2；首跑=1；续跑=1（排除注释行） | ☑ | golden 825/0 |
| C-19 写型卡 `$ocAgentArg=''`（源码级零回归） | golden ④⑦ + A 站任务真跑 | 写型分支空串断言 PASS；run `202701020018493552` exit=0/ACCEPT_OK=1 | ☑ | evidence/2027-01-01_pilot_a_tasks.md |
| C-20 判官两处调用未改（L6230/L6290） | `git diff` 核对 | 判官行无改动 | ☑ | IMPLEMENTATION W4/§4；diff 仅 3 处 hunk |

### 2.4 golden（`ops/station-bin/_fm_golden_test.ps1`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| C-21 O-204 7 条断言存在且先验红 | 先加断言跑 golden（旧 CLI） | 818 pass / 7 fail | ☑ | IMPLEMENTATION §2 |
| C-22 后验绿 | 跑 golden（新 CLI） | 825 pass / 0 fail | ☑ | 825/0（2027-01-01 复跑） |
| C-23 既有 O-188 断言保持通过 | golden | 0 fail | ☑ | 825/0 |
| C-24 断言不恒真 | 先验红（旧 CLI 7 fail） | 已证 | ☑ | §2 |

### 2.5 单测（`tests/test_mcp_truth.py`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| C-25 V1–V17 共 23 条断言存在 | 读文件/跑测 | 全部 PASS | ☑ | `RESULT: 70/70 passed` = `test_mcp_truth.py` 全部 `chk` 断言（既有 47 + O-204 新增 23；V1–V17 编号含 V6/V8/V11/V13/V15 的 a/b 两条 ⇒ 23 条 chk）；先验红 48/69 **不含 V17**，后验含 V17 故 70 |
| C-26 先验红 | 实现前跑测 | 48/69（21 FAIL） | ☑ | IMPLEMENTATION §2 |
| C-27 形态非法不抛异常 | V7/V14/V15 | 不抛异常且 detail 稳定 | ☑ | 70/70 |
| C-28 顺序保真 | V16 + V5/V11c | 顺序换 ⇒ detail；YAML 保序 | ☑ | 70/70 |

### 2.6 站上配置与铺开

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| C-29 三站 `opencode.jsonc` 含 `permissions` + `agents.readonly` 两键 | ssh 实读 / `stations` [ocperm] | 三站 info 一致（5 条 + 7 条） | ☑ | stations PASS；rollout evidence |
| C-30 三站备份存在（不覆盖） | ssh 实读 | `opencode.jsonc.bak-pre-o204-20270101` 存在 | ☑ | rollout evidence §1 |
| C-31 三站 `jq empty` 通过 | ssh | `JQ_EMPTY_OK`（改前/改后） | ☑ | rollout evidence §1 |
| C-32 `opencode reload` 生效（U-1） | ssh `reload` + `debug agents` | `Configuration reloaded`；三站见 `readonly` | ☑ | rollout evidence §2 |
| C-33 有效规则序列（build/readonly） | `debug agents`（经服务 + `--standalone`） | readonly = base → 全局 → agent（deny-all → read/glob/grep → .env 三条）→ 内置；build 序列新增全局 5 条，其中**有效新增为 `external_directory deny`**（其余 4 条与 base 等价） | ☑ | rollout evidence §2；IMPLEMENTATION §5.1/§5.4 |
| C-34 sha 同步回填 | `stations` (a) | 三站与基线一致 | ☑ | stations PASS |
| C-35 B/C 最小只读 smoke | ssh `opencode run --agent readonly` | `B_RO_OK` / `C_RO_OK` 且标 `> readonly · dsv41` | ☑ | IMPLEMENTATION §5.1 |
| C-36 三站工作区无项目级 opencode 配置（U-3） | ssh find | 0 命中 | ☑ | rollout evidence §4 |

### 2.7 A 站试点真跑

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| C-37 readonly 可读工作区 | A 站直接 `opencode run --agent readonly` | `READ_OK` rc=0 | ☑ | evidence/pilot_a_results.json A1 |
| C-38 readonly 阻断写盘 | 同 | 模型答无写工具、文件不存在 | ☑ | A2 |
| C-39 写型（build）可写工作区 | 同 | `WRITE_OK` 文件生成 | ☑ | A3 |
| C-40 `.env` ask 非交互自动拒绝（根 + 子目录） | 同 | 两条均 auto-reject；`.env.example` 放行 | ☑ | A4/A5/A6 |
| C-41 `external_directory deny` 工具级 + build shell 旁路 | 同 | Read 工具被拒；shell 可读（如实注记） | ☑ | A7 |
| C-42 readonly `--continue` 续跑（U-7） | 同 | FIRST_A_OK → SECOND_A_OK，仍标 readonly | ☑ | A9a/A9b |
| C-43 `agent-cli task` 只读正向 | 真跑（run `202701020006530821`） | exit=0 · ACCEPT_OK=1 · 抬头 `> readonly · dsv41` | ☑ | evidence/pilot_a_tasks.md §1 |
| C-44 `agent-cli task` 只读负向 | 真跑（run `202701020016557634`） | exit=1 · TASK_RC=9 · ACCEPT_OK=0 · `CANNOT_WRITE` · 文件不存在 | ☑ | 同上 |
| C-45 `agent-cli task` 写型正向 | 真跑（run `202701020018493552`） | exit=0 · ACCEPT_OK=1 · 抬头 `> build · dsv41` | ☑ | 同上 |
| C-46 判官主路回归 | `review -Model main -Judges 1 -AllowAfterChain` | `REVIEW score=优秀 pass=True`（84s）· review.json 落盘；⚠ **仅验证主路回归，不验证 O-205 trim 隔离**；`trimmed=true` 仅表示传入 TrimProfile、**不代表服务采纳 `OPENCODE_CONFIG`**（trim 服务模式既有缺陷见 O-205） | ☑ | 同上 §2；IMPLEMENTATION §5.3/§5.4 |
| C-47 非 wrapper 入口抽查 | 手工 `opencode run` + `cluster.py agent align --check` | 手工正常；A 已对齐 | ☑ | 同上 §3 |

### 2.8 狗粮卡与台账

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|
| C-48 三张落盘卡 `readonly: false` | 读卡 | `d7-council-probe` / `p0-tail-probe` / `review-fallback-probe` 均 false | ☑ | IMPLEMENTATION W8/§3.5 |
| C-49 其余冲突卡登记遗留（U-4） | 读 DESIGN §6.3 / CHECKLIST | `needs-decl-probe` / `split-join-*` 已登记 + split 变更回查项 | ☑ | DESIGN §6.3/§11 U-4；IMPLEMENTATION §9-6 |
| C-50 O-205 已登记（◐，P1，含风险与回归要求） | 读 OPEN-ISSUES | O-205 行存在、状态 ◐、5 格、锚点唯一 | ☑ | OPEN-ISSUES L274；`ledger-status` PASS（数据行 200 · 仍开着 15） |
| C-51 O-204 行 Step 10 转 ✅ 并写证据 | 读 OPEN-ISSUES | Step 10 后为 ✅ 含证据链接 | ☑ | `OPEN-ISSUES.md` O-204 行：`✅ 已闭环（2027-01-01）` + 收口证据（5 格 · 锚点唯一） |

## 3. 接口验收

| 验收项 | 状态 | 证据 |
|---|---|---|
| I-01 `inventory/agent-runtime.yaml` `opencode.permissions`（5 条）+ `readonly_agent`（id/mode/7 条）形态与 DESIGN §4.1 一致 | ☑ | W1；stations [ocperm] 通过 |
| I-02 `STATION_CMD` `[ocperm]` 单行 JSON（含 deprecated 检测） | ☑ | W3；stations 实跑 ocperm3 |
| I-03 `_parse_ocperm_facts` / `_oc_rules_norm` / `_oc_rules_equal` / `validate_opencode_permissions` 签名与语义 | ☑ | W2；单测 V1–V17 |
| I-04 `$ocAgentArg` 定义 + 两处拼接（首跑/续跑） | ☑ | W4；golden ①–⑦ |
| I-05 golden O-204 断言 7 条 | ☑ | W5；825/0 |
| I-06 单测 V1–V17（23 条） | ☑ | W6；70/70 |
| I-07 三站 `opencode.jsonc` 两键形态（严格 JSON，其余键原样） | ☑ | W7；rollout evidence §1；`cluster.py agent align --check` A 已对齐 |

## 4. 不变式验收（DESIGN §8）

| # | 不变式 | 状态 | 证据 |
|---|---|---|---|
| 1 | 单一真值（`agent-runtime.yaml`；`plugins.yaml` 不复制） | ☑ | 本批未改 `plugins.yaml`；stations 读真值判据通过 |
| 2 | 有序严格比对 | ☑ | 单测 V5/V11c/V16 |
| 3 | 严格集合（agents 仅 readonly；agent 键集；拒 deprecated） | ☑ | 单测 V8/V8b/V10/V12/V15 |
| 4 | readonly deny-by-default（`*/* deny` 首位，仅 read/glob/grep，重声明 `.env` 三条） | ☑ | 真值 §3.4；V11b；三站 debug agents 序列；A1/A2/A4/A5/A6 |
| 5 | 写型 wrapper 命令行零回归；权限面仅受控变化 | ☑ | golden ④⑥⑦；run `202701020018493552`；A3/A7 |
| 6 | 不假绿 | ☑ | V13/V13b warn n=0；A4/A6 拒绝 rc=0 仍以 accept/产物判失败（run `202701020016557634`） |
| 7 | 口径不夸大 | ☑ | 真值注释 / DESIGN v1.2 / OPEN-ISSUES O-204/O-205 一致 |
| 8 | 改站必同步 | ☑ | stations (a) 三站 sha 与基线一致 |
| 9 | 判官不回归（**有条件通过**） | ☑ | 主判官 `review -Model main` pass（84s）；build 前后 diff 仅新增 `external_directory deny`；trim 服务模式既有缺陷 → O-205（P1） |

## 5. 错误处理验收（DESIGN §7）

| 场景 | 状态 | 证据 |
|---|---|---|
| `[ocperm]` 缺失/坏 JSON ⇒ warn n=0 | ☑ | 单测 V13b；`_parse_ocperm_facts` V2 |
| 真值缺 `opencode.permissions`/`readonly_agent` ⇒ warn n=0 | ☑ | 单测 V13 |
| 真值 `readonly_agent.id ≠ readonly` ⇒ warn n=0 | ☑ | 单测 V17 |
| 缺 `permissions` 键 ⇒ detail | ☑ | 单测 V4 |
| `permissions` 值/顺序/条数/形态不符 ⇒ detail | ☑ | 单测 V5/V6/V6b/V7 |
| deprecated 键 ⇒ detail | ☑ | 单测 V8/V8b |
| `agents` 非对象 / 缺 `readonly` / `readonly` 非对象 ⇒ detail | ☑ | 单测 V15/V9/V15b |
| `agents` 多未登记条目 ⇒ detail | ☑ | 单测 V10 |
| `mode` 漂移 ⇒ detail | ☑ | 单测 V11 |
| `agents.readonly.permissions` 漂移/顺序 ⇒ detail | ☑ | 单测 V11b/V11c/V14 |
| agent 对象多未登记键 ⇒ detail | ☑ | 单测 V12 |
| 改站未同步 sha ⇒ (a) detail | ☑（既有逻辑，本批无负例） | `stations` (a) 既有逻辑 + 三站正例对账（本批未加负例单测，边界 A-09 已登记） |
| readonly 卡写盘/shell/外部读被拒；rc 可能 0 | ☑ | A2/A4/A6/A7；run `202701020016557634` |
| 写型卡 `$ocAgentArg=''` 源码级零回归 | ☑ | golden ④⑥⑦；run `202701020018493552` |
| readonly 分支非 `--agent readonly` / 拼接缺失 ⇒ golden 红 | ☑ | golden ①–⑦（先验红 7 fail） |
| 判官 trim 被全局配置抵消 | —（既有缺陷，已登记 O-205） | U-6：服务模式既有不生效（O-205，P1）；standalone 生效（A8c/A8e）；判官真跑 pass（仅主路） |

## 6. 测试与门禁读数（Step 9–10 回填）

| 门禁/测试 | 读数 | 状态 |
|---|---|---|
| `py tests\test_mcp_truth.py` | `RESULT: 70/70 passed` | ☑ |
| `_fm_golden_test.ps1` | `FM_GOLDEN_TEST pass=825 fail=0` | ☑ |
| `py ops\rpc_check.py --only stations` | PASS（黄灯 1 既有 WARN）· `ocperm3` · 三站 opencode 权限面一致 | ☑ |
| `py ops\rpc_check.py --quick` | **PASS · 绿灯 44 · 黄灯 2 · 红灯 0**（2 黄为既有：evidence 覆盖缺口（含本次 3 个新 run 的 `d7-guards.json` 未覆盖，属覆盖缺口非 FAIL）/ memory-gates 引擎侧无门通道；**`stations` 不在 quick 集，其既有黄灯 WARN 不计入此 2 黄**） | ☑ |
| `py tests\run_py_tests.py` | **81/81 通过**（82.9s，ALL PASS） | ☑ |
| 文档门禁（ledger-status/doclinks/md-tables/doc-frontmatter/doc-index/doc-status） | **PASS · 6/6**（台账 200 行 · 闭环 186 · 仍开 14（含 O-205）；doclinks 501 篇/失效 0；doc-index 345 篇；doc-frontmatter 违规 0；doc-status 一致 76；md-tables 新增违规 0） | ☑ |

## 7. ADD 审计与边界（如实）

| 项 | 说明 | 状态 |
|---|---|---|
| A-01 未实测：B/C 的 `agent-cli task` 全链灰盒 | B/C 做了配置铺开 + reload + debug agents + 最小只读 smoke；task 全链仅 A 站 | 已登记（IMPLEMENTATION §9-2） |
| A-02 未实测：回滚演练 | 备份存在 + 回滚流程写入 DESIGN/IMPLEMENTATION；未实际回滚 | 已登记（IMPLEMENTATION §9-3） |
| A-03 未实测：ARS 子代理 V1 `permission:` 字段迁移 | 不在 wrapper 默认路径；被调用时受全局 `permissions` 先约束 | 已登记（IMPLEMENTATION §9-7） |
| A-04 未全测：其它 action 的 `ask` 非交互行为 | 实测 shell/`.env read` ask 自动拒绝；其余按需复测 | 已登记（IMPLEMENTATION §9-9） |
| A-05 既有缺陷另立：判官 trim profile 服务模式不生效 | O-205（P1）；O-204 不改判官调用；回归要求写入台账 | 已登记（O-205） |
| A-06 写型通道 shell 旁路 `external_directory` | 工具级边界（A7 实证）；不宣称硬边界 | 已登记（DESIGN §8.7 / IMPLEMENTATION §9-4） |
| A-07 wrapper 只读卡边界为入口约束 | 手工 `opencode run` 不带 `--agent readonly` 仍可写 | 已登记（IMPLEMENTATION §9-5） |
| A-08 历史卡遗留（split 约束） | `needs-decl-probe` / `split-join-*` 仍 readonly:true；改 split 逻辑须回查 | 已登记（DESIGN §6.3 / U-4） |
| A-09 sha 漂移无本批负例单测 + `stations` 旧态未实跑 | (a) 既有逻辑 + 三站正例对账；`[ocperm]` 缺失由单测 V13b 等价覆盖 | 已登记（IMPLEMENTATION §2/§6） |

## 8. 判据计数（Step 10）

| 项 | 数 |
|---|---|
| ☑ 通过 | **107**（§1 文档一致性 19 · §2 功能 51 · §3 接口 7 · §4 不变式 9 · §5 错误处理 15 · §6 门禁读数 6；含 1 项「既有逻辑无本批负例」= sha 漂移，边界 A-09） |
| — 边界/未实测/既有缺陷（已登记） | **10**（§7 A-01..A-09 共 9 + §5「判官 trim 被全局配置抵消」→ O-205 1） |
| ✗ 失败 | 0 |
| **合计** | **117**（☑ 107 + — 10；核心功能 §2 为 51/51） |

## 9. Step 10 验收结论

**结论：O-204 已验收（`status: accepted`，CHECKLIST v1.1）。**

- **交付**：三站 `opencode.jsonc` 显式 `permissions`（5 条）+ `agents.readonly`（deny-by-default 7 条）· wrapper `$ocAgentArg`（只读卡 `--agent readonly` / 写型卡空串）· 真值（`inventory/agent-runtime.yaml`）· 判据（`validate_opencode_permissions` + `[ocperm]` + `ocperm3`）· 测试（单测 70/70 · golden 825/0）· A 站试点真跑（task 三卡 exit 0/1/0 · `review -Model main` pass 84s）· B/C 铺开 + 最小只读 smoke · 3 张落盘卡连带修正 · 证据 `evidence/` · 审查报告 step2/4/6/8/10。
- **最终门禁读数**：`--quick` **PASS**（44 绿 / 2 黄（既有）/ 0 红）· 文档门禁 **6/6 PASS** · `stations` **PASS**（`ocperm3`）· `py tests/run_py_tests.py` **81/81** · golden **825/0**。
- ⚠ **边界并列（必须与「已验收」同读）**：
  1. **O-205（P1，未处置）**：判官 trim profile 在 opencode 后台服务运行期不生效（D7-P3-1 既有缺陷，非 O-204 引入）；**O-204 验收 ≠ 判官隔离面已修复**。O-204 后判官实际受站上全局 permissions 约束（新增 `external_directory deny` 工具级；`shell`/`edit` 仍 allow）。
  2. 写型通道 `external_directory deny` 仅工具级（shell 可绕过，A7）；wrapper 只读卡为入口约束（手工 `opencode run` 不带 `--agent readonly` 仍可写）。
  3. 历史 split 卡（`needs-decl-probe` / `split-join-*`）仍 `readonly: true` 且正文要求写 `out/`（受 split 仅 readonly 结构约束，U-4 遗留）。
  4. B/C 仅配置铺开 + reload + debug agents + 最小只读 smoke；完整 `agent-cli task` 全链仅 A 站；回滚未演练；ARS 子代理 V1 `permission:` 未迁移；sha 漂移无本批负例单测；其它 action 的 `ask` 非交互行为未全测。

### 9.1 Step 10 独立审查记录

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族；输入面隔离 = CHECKLIST.md v1.1 文本）。
- **结论**：**PASS-WITH-ISSUES**（8 findings：P2×2 / P3×6，无 P1；均已处置）。
- **报告**：[../_review/2027-01-01_o204_step10.md](../_review/2027-01-01_o204_step10.md)（原始输出附件 [../_review/attachments/2027-01-01_o204_step10/review-out.md](../_review/attachments/2027-01-01_o204_step10/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P2 | §9.1 Step 10 审查记录待回填却已标 accepted | ✅ 本表回填；报告 step10 已产出 |
| 2 | P2 | sha 漂移行标 ☑ 但无本批负例 | ✅ 改「☑（既有逻辑，本批无负例）」+ 边界 A-09；§8 计数注明 |
| 3 | P3 | doclinks 496 vs 499 篇 | ✅ §1.5 注明 Step 7 自查 496 / Step 10 复跑 499 |
| 4 | P3 | `--quick` 2 黄构成与 stations 关系 | ✅ §6 注明 2 黄明细 + stations 不在 quick 集、不计入 |
| 5 | P3 | 「判官 trim 被全局配置抵消」标 ☑ 易误读 | ✅ 改「—（既有缺陷，已登记 O-205）」；§8 计数同步（— 10） |
| 6 | P3 | C-25 断言数 23 vs 70/70 口径 | ✅ 注明 70 = 既有 47 + 新增 23；V1–V17 含 a/b 两条 ⇒ 23 chk |
| 7 | P3 | 证据列缺 E 级标注 | ✅ 头部口径注明：本表验收读数均 E1；文件/报告 E2；外部锚点 E3 见 RESEARCH |
| 8 | P3 | C-46 未强化「不含 trim 隔离」 | ✅ 补「仅验证主路回归，不验证 O-205 trim 隔离」 |
