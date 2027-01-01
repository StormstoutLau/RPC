# 审查验收 Checklist：O-188 权限面真值（分通道口径落地）

---
id: o188-permission-truth-CHECKLIST
type: design
version: 1.3
status: accepted
date: 2027-01-01
depends: [o188-permission-truth-IMPLEMENTATION, o188-permission-truth-DESIGN]
upstream: null
---

> **Feature**: O-188 · 权限面真值 —— 分通道口径落地（真值注记 / 判据扩展 / wrapper 显式权限模式）
> **创建日期**: 2027-01-01
> **状态**: 已验收
> **Spec 步骤**: Step 7–8, 10
> **基于实施**: [IMPLEMENTATION.md](./IMPLEMENTATION.md)（v1.1 `verified`）
> **基于设计**: [DESIGN.md](./DESIGN.md)（v1.1 `verified`）
> **基于调研**: [RESEARCH.md](./RESEARCH.md)（v1.1 `verified`）
> **口径**: Step 7 起草时全部 `☐`；Step 8 填 §1；Step 9–10 逐项据实回填 §2–§7；Step 10 填 §8–§10（`accepted`）。**RULE-2**：§10.1 由脚本按每行实际 `☑/☐` 逐格计数生成，非事后推算。

---

## 1. 文档一致性验收（Step 8）

### 1.1 RESEARCH.md ↔ DESIGN.md 对齐

| 检查项 | 状态 | 说明 |
|--------|------|------|
| DESIGN.md 的设计决策可追溯到 RESEARCH.md（§2.1 映射表） | ☑ | DESIGN §2.1 七行映射全覆盖；Step 8 审查确认 |
| RESEARCH.md 的关键发现（六缺口 / 四通道现状 / E-1..E-12）被 DESIGN.md 使用 | ☑ | 六缺口 → §2.1/§3.3；E-1..E-12 用于 §2.1/§4.4 依据 |
| RESEARCH 的未决项 U-1..U-5 在 DESIGN §11 有对应裁决/保留 | ☑ | U-1 保留前置取证、U-2→O-204、U-3/U-5 已裁、U-4 保留 |

### 1.2 DESIGN.md ↔ IMPLEMENTATION.md 对齐

| 检查项 | 状态 | 说明 |
|--------|------|------|
| DESIGN §3.2 模块表每个模块在 IMPLEMENTATION §3 有对应实施 | ☑ | §3.1–§3.8 逐模块对应（probe / parse / (k) / (l) / wrapper / golden / tests / 真值台账） |
| DESIGN §4.1–§4.6 接口在 IMPLEMENTATION §4 签名一致（含 probe 片段逐字） | ☑ | §4.1–§4.5 逐项标注一致；Step 6 审查确认 |
| DESIGN §7 错误处理表每行在 IMPLEMENTATION §6/§8 有落点与测试 | ☑ | §6 十二行映射 + §8.1 U1–U27 覆盖 |
| DESIGN §8 不变式 1–7 在 IMPLEMENTATION §7 有实施位置与验证方式 | ☑ | §7 七行逐条对应 |
| 无设计未覆盖的实施（派生项已登记 DR-1..DR-5，见 IMPLEMENTATION §4.6） | ☑ | DR-1..DR-4 已登记；**DR-5（Step 9 派生）**：`rpc_stations.py` 触 ≤3000 行硬门禁 ⇒ 运行面判据块外迁 `ops/rpc_agent_runtime.py` 并重导出（IMPLEMENTATION v1.3） |

### 1.3 IMPLEMENTATION.md ↔ CHECKLIST.md 对齐

| 检查项 | 状态 | 说明 |
|--------|------|------|
| IMPLEMENTATION §3–§10 的功能点在 CHECKLIST §2–§7 有验收项 | ☑ | 功能 25 / 接口 15 / 不变式 7 / 错误 12 / 性能 2 / 兼容 5 |
| CHECKLIST 每个验收项可追溯到 IMPLEMENTATION 章节 | ☑ | 每项引用 IMPLEMENTATION 章节或 §8.1 用例号 |

### 1.4 术语一致性

| 术语 | RESEARCH.md | DESIGN.md | IMPLEMENTATION.md | 一致 |
|------|------------|-----------|-------------------|------|
| 四通道（bridge / wrapper-claude / wrapper-opencode / interactive-terminal） | 同 | 同 | 同 | ☑ |
| `state` 四态（failed / inactive 类 / 未知 / active） | 同 | 同 | 同 | ☑ |
| `defaultMode: "default"`（Manual 显式） | 同 | 同 | 同 | ☑ |
| `--disallowedTools` 覆盖语义（`mcp__fetch` ← `mcp__fetch__fetch` / `mcp__*`） | 同 | 同 | 同 | ☑ |
| U-1 / U-2→O-204 / U-3 / U-4 / U-5 编号 | 同 | 同 | 同 | ☑ |

### 1.5 双向引用与断言延续（ADR-0008 D6）

| 检查项 | 状态 | 说明 |
|--------|------|------|
| 四文档互引成立（相对链接可达，`doclinks` PASS） | ☑ | `doclinks` 扫描 0 失效（Step 8 后复跑） |
| 引用的 ADR（ADR-0015 / ADR-0019 / ADR-0004 / ADR-0007 / ADR-0010）存在且相关 | ☑ | Step 8 审查 f 确认无失效引用 |
| RESEARCH 的断言分级（E1–E5）在 DESIGN/IMPLEMENTATION 引用处保持同级标注 | ☑ | Step 8 审查 d 确认未见降级/误标 |

### 1.6 Step 8 独立审查记录与 findings 处置

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族；输入面隔离 = 仅四文档文本）。
- **结论**：**PASS-WITH-ISSUES**（6 findings：P2×3 / P3×3，均已处置）。
- **报告**：[../_review/2027-01-01_o188_step8.md](../_review/2027-01-01_o188_step8.md)（原始输出附件 [../_review/attachments/2027-01-01_o188_step8/review-out.md](../_review/attachments/2027-01-01_o188_step8/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P2 | §10.1「文档一致性=12」与 §1 实际 18 项不符 | ✅ §10.1 改为 22（§1 18 + §9 4），总计 84 → 94；口径注写明 |
| 2 | P2 | ADD 审计统计 6 与 §8 可核对项数口径不清 | ✅ §10.1 口径注写明 ADD 6 = §8.1 汇总 1 + §8.2 发现结论 1 + §8.3 Iron Law 4 |
| 3 | P2 | IMPLEMENTATION 未写 O-204 新增/确认动作 | ✅ IMPLEMENTATION v1.2 §3.8 / §10 Step 6 补「核对 O-204 已登记 ◐，缺失则按 DESIGN §6.5 新增」+ 证据 |
| 4 | P3 | DR-4（反例 info 不含「已复核」）在 CHECKLIST 验收未明确 | ✅ C-F09/C-F10/C-F11 通过条件与 C-E08/C-E09 预期补「info 不含已复核」 |
| 5 | P3 | C-F20「新增 U1–U27」与 IMPLEMENTATION「新增约 22 条」口径不一 | ✅ C-F20 改为「U1–U27 全部通过（其中新增约 22 条，其余为等价断言复用）」；C-F21 保留既有 18 条 |
| 6 | P3 | §9 文档完整性计 4 还是 8 不清 | ✅ §10.1 口径注：§9 每文档计 1 项（存在且与实现一致合并判定）= 4 项 |

## 2. 功能验收

### 2.1 真值（`inventory/agent-runtime.yaml` / `plugins.yaml`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|--------|---------|---------|------|------|
| C-F01 `claude.settings_permissions.defaultMode = "default"` | 读 YAML | 字段值 = `"default"` | ☑ | yaml.safe_load 实读 `defaultMode=default`（2027-01-01） |
| C-F02 三站 `settings_sha256` 与站上 `sha256sum` 一致 | `stations` (a) | 三站全一致 PASS | ☑ | `stations` (a)：A=f3dc8725231966b8 · B=C=cfe6061bdc290743 与期望一致；备份 sha = 旧基线（5f79…/3060…/ea80…） |
| C-F03 注释写明三项口径（argv 复核三项 / Bash 未硬禁 U-4 / opencode 无权限层 O-204） | 人工读 `bridge`/`opencode`/`claude` 段注释 | 三句均在 | ☑ | agent-runtime.yaml `bridge` 段（argv 三项 + U-1/U-4 注记）、`opencode` 段（O-204）、`claude` 段（defaultMode 语义） |
| C-F04 `plugins.yaml` 不复制权限真值（本批改动仅注释） | `git diff` 分 hunk 核对 + 权限数据键 grep + `plugins` 门禁 | 本批写入仅加注释、不新增权限数据键；门禁 PASS | ☑ | 本批 Edit 仅新增 hunk 1 的 1 行交叉引用注释；`git diff` 其余 4 hunk 为既有未提交的 opencode 2.6.7 迁移（版本/plugins/ARS 计数）；机械核验：全文件 `defaultMode`/`settings_permissions` **0 命中**、diff 新增权限数据行 **0**；`plugins` PASS（15 项）。原始 diff 与计数见 `verify-log-supplement.txt` / `verify-log-supplement2.txt` |

### 2.2 判据（`ops/rpc_stations.py`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|--------|---------|---------|------|------|
| C-F05 probe `[bcfg]` 实采 `state=` | `stations` 实跑 | B 站 `[bcfg]` 含 `state=inactive`（当前态） | ☑ | `stations` 实跑 (l) 输出 B 站 `未运行（state=inactive）`（证明 probe `state=` 已被采集并解析） |
| C-F06 `_parse_bridge_facts` 收 `state` 键 | `tests/test_mcp_truth.py` U1/U2 | `state=inactive` 解析为 `inactive`；无该行 ⇒ `None` | ☑ | `test_mcp_truth.py` U1/U2 PASS（47/47） |
| C-F07 (k) info 显示 `defaultMode default` | 单测 U23 + `stations` info | info 文案含 `defaultMode default` | ☑ | 单测 U23 PASS + `stations` info 三站 `defaultMode default` |
| C-F08 (l) 四态分支可分 | 单测 U8–U13 | inactive 类=info / failed=detail / 未知=warn / active 分空闲与 argv | ☑ | 单测 U8–U13 PASS（四态 + active 空闲） |
| C-F09 (l) argv `--allowedTools` 缺 ⇒ detail；有 ⇒ 比对 | 单测 U14/U15 | detail 含「未带 --allowedTools」/ 一致时无 detail；反例 info 不含「已复核」（DR-4） | ☑ | 单测 U14/U15 PASS；U15 info 不含「已复核」（DR-4） |
| C-F10 (l) argv `--permission-mode` 缺 ⇒ detail；有 ⇒ 比对 | 单测 U14/U16 | detail 含「未带 --permission-mode」/ 一致时无 detail；反例 info 不含「已复核」（DR-4） | ☑ | 单测 U14/U16 PASS；U16 info 不含「已复核」（DR-4） |
| C-F11 (l) argv `--disallowedTools` 缺/覆盖/多出/形态不支持 | 单测 U14/U17–U22 | 四种形态输出符合 IMPLEMENTATION §6 表；反例 info 不含「已复核」（DR-4） | ☑ | 单测 U14/U17–U22 PASS（缺/覆盖/多出/形态不支持均符合 §6 表） |
| C-F12 (l) 未知 `state` 不与 inactive 同文案、不假定 active | 单测 U11/U12 | warn 含「状态未取证/未知」；info 不含「未运行」 | ☑ | 单测 U11/U12 PASS：warn「状态未取证/未知」且 info 不含「未运行」 |

### 2.3 wrapper（`ops/station-bin/agent-cli.ps1`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|--------|---------|---------|------|------|
| C-F13 readonly 分支为 `' --permission-mode default'` | golden O-42 + 读 L4868 | 定义行逐字匹配 + 反例断言通过 | ☑ | golden O-42 定义行断言与 readonly 反例 PASS（`pass=818 fail=0`） |
| C-F14 写型分支保持 `' --permission-mode acceptEdits'` | 同上 | 反例断言（不得 default/bypassPermissions）通过 | ☑ | golden 写型反例断言 PASS |
| C-F15 4 处 `+ $pmArg` 拼接不变 | golden 计数断言 | `o42J -eq 4` PASS | ☑ | golden `o42J -eq 4` PASS |

### 2.4 夹具（`ops/station-bin/_fm_golden_test.ps1`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|--------|---------|---------|------|------|
| C-F16 定义行逐字断言更新 | golden 运行 | 断言 PASS | ☑ | golden 定义行逐字断言 PASS |
| C-F17 readonly / 写型反例断言（2 条） | golden 运行 | 断言 PASS | ☑ | golden readonly / 写型反例 2 条 PASS |
| C-F18 opencode 分支无权限实参静态断言（非恒真） | golden 运行 + 临时副本注入 | 基线 PASS；注入副本命中 ≥1 行 | ☑ | 基线 PASS；`$env:TEMP` 副本注入 `opencode run --permission-mode default` 命中 1 行 |
| C-F19 先验红留证（改夹具后、改 `agent-cli.ps1` 前） | 运行记录 | 至少定义行/反例断言 fail | ☑ | 先验红读数：改夹具后未改 `agent-cli.ps1` 时 `FM_GOLDEN_TEST pass=816 fail=2`（定义行 + readonly 反例 fail） |

### 2.5 单测（`tests/test_mcp_truth.py`）

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|--------|---------|---------|------|------|
| C-F20 U1–U27 全部通过（编号 U1–U27，部分含多断言拆分） | `py tests\test_mcp_truth.py` | `RESULT: N/N passed`，0 FAIL | ☑ | `py tests\test_mcp_truth.py` ⇒ `RESULT: 47/47 passed`（实测 47 条 `chk` = 既有 18 + 新增 29，编号 U1–U27 部分含多断言拆分） |
| C-F21 既有 18 条用例保留且全绿 | 同上 | 无回归 | ☑ | 既有 18 条在先验红轮（25/47 轮内）与后验绿轮（47/47）均 PASS |
| C-F22 先验红留证（旧实现 + 新单测） | 运行记录 | 红（缺 `state` 分支/`_argv_tools` 等） | ☑ | 先验红留证：旧实现 + 新单测 `RESULT: 25/47 passed`、22 FAIL（U1/U3–U18/U20–U23/U27 等） |

### 2.6 台账与口径

| 验收项 | 测试方法 | 通过条件 | 状态 | 证据 |
|--------|---------|---------|------|------|
| C-F23 O-188 在 Step 10 转 ✅ 并附证据 | 读 `OPEN-ISSUES.md` + `ledger-status` | 状态格 ✅；门禁 PASS | ☑ | OPEN-ISSUES O-188 状态格已改 `✅ 已闭环`；`ledger-status` 复跑 `✅ 闭环 185 · 仍开着 14` PASS（`verify-log-post-accept.txt`） |
| C-F24 O-204 已登记（◐）且与 O-188 互引 | 读 `OPEN-ISSUES.md` | O-204 行存在，状态 ◐ | ☑ | `OPEN-ISSUES.md` O-204 行存在（◐），与 O-188 互引；`ledger-status` PASS |
| C-F25 U-4 保持未决并如实注记；U-1 实测状态记录 | 读真值注释 + 台账 | 无「禁出网/限域」夸大表述；U-1 记录实读结果 | ☑ | 真值 `bridge` 注释写明「Bash 网络访问/外部路径未硬禁…`work_dir`…不是 fs 沙箱」（U-4 未决）；台账已记 U-1 实读 `inactive/dead`、argv 未实测（E4） |

## 3. 接口验收

| 验收项 | 通过条件 | 状态 |
|--------|---------|------|
| C-I01 probe `[bcfg]` 片段与 DESIGN §4.1 一致且 shell 可执行 | 实采输出含 `unit=present`/`state=`/`conf=`（证据：`stations` 实采 `[bcfg]` 输出 `unit=present`/`state=inactive`/`conf=…` 正常）| ☑ |
| C-I02 `_parse_bridge_facts` 签名不变、增 `state` | 返回 dict 含 `state`；无该行 ⇒ `None`（证据：U1/U2 PASS：`state` 键存在；无行 ⇒ `None`）| ☑ |
| C-I03 `validate_settings_permissions` 签名不变、info 显示实际 `defaultMode` | U23 通过（证据：U23 PASS：info 含 `defaultMode default`）| ☑ |
| C-I04 `validate_settings_permissions` 未知键 ⇒ detail（契约不变） | U26 通过（证据：U26 PASS：未知键 `ask` ⇒ detail 含「未登记键」）| ☑ |
| C-I05 `validate_bridge_truth` 签名不变、返回 `warn` 启用 | 未知 state 走 warn 通道（U11）（证据：U11 PASS：未知 state 走 warn 通道（返回 4 元组第二项非空））| ☑ |
| C-I06 `validate_bridge_truth` 四态分支顺序 failed→inactive类→未知→active | U8–U13 通过（证据：U8–U13 PASS：failed/inactive 类/未知/active 四分支顺序与 DESIGN 一致）| ☑ |
| C-I07 `validate_bridge_truth` argv 三旗标核对与覆盖语义 | U14–U22 通过（证据：U14–U22 PASS：三旗标与覆盖语义全过）| ☑ |
| C-I08 `_argv_tools` 支持 `--flag <token>` 与 `--flag=<token>` | U4 通过（证据：U4 PASS：空格/等号两种形态均解析为列表）| ☑ |
| C-I09 `_argv_tools` 未带 ⇒ `[]`；边界/重复/多 token ⇒ `None` | U3/U5 通过（证据：U3/U5 PASS：未带 ⇒ `[]`；7 种边界形态 ⇒ `None`）| ☑ |
| C-I10 `_argv_tools` 仅用 stdlib `re` + 字符串操作、无类型注解 | 读源码（证据：静态读码 `ops/rpc_agent_runtime.py:168` `_argv_tools` 仅 `re.finditer` + 字符串切分、无类型注解（与 IMPLEMENTATION §2.2 类型注解口径一致））| ☑ |
| C-I11 `_dis_covers` 覆盖规则（相等 / `b__*` / `mcp__*`） | U6 通过（证据：U6 PASS：相等 / `b__*` / `mcp__*` / 无关项四种判定符合）| ☑ |
| C-I12 `_dis_matches` 多出项判定（`mcp__*` 不可归因） | U7/U20 通过（证据：U7/U20 PASS：`mcp__*` 在 argv 判不可归因 ⇒ 「含基线外项」）| ☑ |
| C-I13 `$pmArg` 定义行与 DESIGN §4.5 逐字一致（4 空格缩进） | golden 定义行断言 PASS（证据：golden 定义行逐字断言 PASS（4 空格缩进与 DESIGN §4.5 一致））| ☑ |
| C-I14 golden 断言可解析（正则匹配两支）且 else 红路径存在 | 读夹具 + golden PASS（证据：golden `$pmArg` 可解析断言 PASS；夹具保留 `else` 分支 2 条 `$false` 断言）| ☑ |
| C-I15 不改项未被改动（4 处拼接 / `config.toml` / `opencode.jsonc` / `bridge` 字段） | `git diff` 复核（证据：`agent-cli.ps1` 仅改 L4864–4869 注释与 `$pmArg` 定义行（4 处 `+ $pmArg` 未动）；`config.toml`/`opencode.jsonc`/`bridge` 字段未改（U-1 ssh 白名单键复核一致））| ☑ |
| C-I16 运行面判据块外迁（DR-5）：`rpc_stations.py` ≤3000 行、`ops/rpc_agent_runtime.py` 登记 `entry_modules`、重导出名字可达、模块边界测试 PASS | `py tests\test_rpc_check_modules.py` + `--only scripts`（证据：`test_rpc_check_modules.py` ALL PASS（rpc_stations 2766 行 / rpc_agent_runtime 357 行均 ≤3000）；`ops.yaml` entry_modules 含新模块；`scripts` PASS（未登记 0）；经 `S._argv_tools` 等重导出调用单测全过）| ☑ |

## 4. 不变式验收

| 不变式（来自 DESIGN.md §8） | 验证方法 | 状态 |
|---------------------------|---------|------|
| C-V01 单一真值：权限真值只在 `agent-runtime.yaml`，`plugins.yaml` 仅注释 | 全文件键 grep + diff 新增权限数据行计数 + `plugins` 门禁（全文件无 `defaultMode`/`settings_permissions`，diff 新增权限数据行 0；本批仅加 1 行指针注释；`plugins` PASS 15 项） | ☑ |
| C-V02 严格 schema：`settings_permissions` 只认三键，未知键必红 | U26 + 既有 `ask` 用例（U26 + 既有 `perm 反例③` 均 PASS）| ☑ |
| C-V03 口径不夸大：无「禁出网/工作目录限域」表述 | 人工读真值注释/台账/文档（真值注释/台账写明「未硬禁」「不是 fs 沙箱」；「禁出网/限域」仅以否定/禁止写法出现）| ☑ |
| C-V04 状态可分、未知不冒充（五态输出可区分） | U8–U13（U8–U13 五类输出（failed / inactive / deactivating / activating / 未知 warn / active 空闲）可区分）| ☑ |
| C-V05 readonly 显式 `--permission-mode default` | golden O-42 + U 无需（`agent-cli.ps1:4869` + golden O-42 PASS）| ☑ |
| C-V06 opencode 不宣称只读（注释/台账/golden 三处一致） | 人工读 + golden opencode 断言（`opencode` 段注释 + O-204 台账（◐）+ golden opencode 静态断言三处一致）| ☑ |
| C-V07 改站必同步：三站 settings 改动同步 sha 与 (k) 真值 | `stations` (a)/(k) 实跑 PASS（`stations` (a) 三站 sha 一致、(k) `defaultMode default` PASS）| ☑ |

## 5. 错误处理验收

| 错误场景（来自 DESIGN.md §7） | 触发方式 | 预期行为 | 状态 |
|------------------------------|---------|---------|------|
| C-E01 三站 settings defaultMode 未写/写错 | 单测 U24/U25 | detail 含 `defaultMode`（实测：U24/U25 PASS）| ☑ |
| C-E02 settings 出现未登记权限键 | 单测 U26（`ask`） | detail 含「未登记键」（实测：U26 PASS）| ☑ |
| C-E03 改 settings 未同步 `settings_sha256` | 改后先不更新真值跑 `stations`（再同步） |非破坏内存注入（`tmp/o188_ce03_check.py`）A sha 改回旧值 ⇒ `check_stations` 返回 **FAIL**，detail「与 inventory 期望不符…改站上 settings.json 须同步 inventory/agent-runtime.yaml」（不改站上配置与文件）| ☑ |
| C-E04 `rpc-bridge` inactive/deactivating/activating | 单测 U8/U9 | info「未运行（state=…）」不红（实测：U8/U9 PASS）| ☑ |
| C-E05 `state` 缺失/未知值 | 单测 U11/U12 | warn「状态未取证/未知」（实测：U11/U12 PASS）| ☑ |
| C-E06 `rpc-bridge` failed | 单测 U10 | detail「failed 状态」（实测：U10 PASS）| ☑ |
| C-E07 active 但无 claude 子进程 | 单测 U13 | info「空闲（state=active …」（实测：U13 PASS）| ☑ |
| C-E08 active 有子进程但 argv 缺三旗标之一 | 单测 U15/U16/U17 | detail 含「未带 --<flag>」；info 不含「已复核」（DR-4）（实测：U15/U16/U17 PASS；info 不含「已复核」）| ☑ |
| C-E09 argv 形态不支持 | 单测 U22 | detail 含「形态不支持」；info 不含「已复核」（DR-4）（实测：U22 PASS（3 种形态）；info 不含「已复核」）| ☑ |
| C-E10 argv `--disallowedTools` 未覆盖 / 多出项 | 单测 U18/U20/U21 | detail 含「未覆盖基线项」/「含基线外项」（实测：U18/U20/U21 PASS）| ☑ |
| C-E11 readonly 卡实参为 acceptEdits/空串 | 先验红（旧定义行）+ golden 反例 | golden 红（实测：先验红轮 golden `fail=2`（readonly 实测为 `''` 反例红）已留证）| ☑ |
| C-E12 opencode 分支出现权限实参 | 临时副本注入 | golden 静态断言红（实测：临时副本注入 `--permission-mode` 后同一正则命中 1 行 ⇒ 断言判据非恒真）| ☑ |

## 6. 性能验收

| 性能指标 | 目标 | 实测 | 状态 |
|---------|------|------|------|
| C-P01 无新增 ssh 往返 | `[bcfg]` 同一次往返内完成 | 满足（`state=` 在 `rpc_stations.py:890` 既有 `STATION_CMD` 字符串内拼接，未新增 ssh 调用；`stations` 一次实跑完成全部对账） | ☑ |
| C-P02 `test_mcp_truth.py` 耗时无显著回归 | 与基线同量级（秒级） | 全量 47 条 `chk` 实测约 0.1s（`verify-log.txt`） | ☑ |

## 7. 兼容性验收

| 环境 | 版本 | 状态 | 说明 |
|------|------|------|------|
| Python（本机） | 3.12.10 | ☑ | 单测 47/47 + `stations` 实跑通过 |
| Python（下限声明） | 3.10+ | ☑ | 实施源码无类型注解、无新语法（保守声明 3.10+；3.8/3.9 未测不作承诺） |
| PowerShell | 5.1 | ☑ | golden `pass=818 fail=0` |
| 站上 sh + systemd | 三站既有 | ☑ | 三站实采 `systemctl is-active` 成功（B 站 `state=inactive`） |
| 向后兼容 | 旧无 `state=` 行 / `defaultMode: null` 真值 | ☑ | U2+U11：无 state 行 ⇒ `None` ⇒ warn 不 FAIL；`defaultMode: null` 分支代码保留（`mode_desc="未声明"`，既有 perm 用例全绿） |

## 8. ADD 审计（Step 10）

### 8.1 Spec 质量门（Phase 0）

| 维度 | 得分（0-1） | 说明 |
|------|-----------|------|
| 可测试约束 | 0.9 | 不变式 1–7、错误表 12 行均可证伪（U1–U27 + golden 注入）；U-1 真实 argv 形态暂为 E4 桩验证（已留触发条件） |
| 模块映射 | 0.95 | DESIGN §3.2 各模块均有实施；DR-5 外迁至 `rpc_agent_runtime.py` 已显式登记并重导出 |
| 接口契约 | 0.9 | 签名一致；`_argv_tools` 返回值编码（`[]` vs `None`）与边界形态在 Step 6 后才补全为 DR-1/DR-2（已回写 IMPLEMENTATION v1.1） |
| 修正项 | 0.95 | Step 2/4/6/8 审查 findings（7/6/5/6 条）全部闭环并回写文档与测试 |
| 跨模块契约 | 0.9 | probe ↔ parse ↔ (k)/(l) ↔ 真值 sha ↔ wrapper ↔ golden 端到端对齐；真值 sha 与站上实测一致 |
| **总分** | 4.6/5 | **档位**: 通过（五维均 ≥0.9，无「规格模糊退回重写」项；总分作描述性汇总，不设虚构阈值） |

### 8.2 ADD 审计发现

| 严重性 | 发现 | 证据 | 修复建议 |
|--------|------|------|---------|
| P1 | **无（0 项）** | Phase 1–4 审计 + 全部门禁读数（见 ADD 报告 §4） | — |
| P2 | **无（0 项）** | U-1 真实 argv 未实测属**已声明环境边界**（桥接 inactive），非实现缺陷 ⇒ 列边界清单不列 P2 | 按触发条件复抓（CHECKLIST §11） |
| P3 | 3 项记录（均非阻断，均已闭环/外部闭环）：① C-F20 原文案「新增约 22 条」与实测新增 29 条 `chk` 不符（已改）；② C-F04/C-V01 早期把「本批仅改 1 行注释」误写为「`git diff` 相对 HEAD 全量仅 +1 行」（漏看其余 4 个 opencode 2.6.7 既有 hunk，复审指出后已更正为分 hunk 归属 + 权限数据键 0 新增的机械证明）；③ 早期全量 `run_py_tests.py` 80/81 的 `test_rpc_check_projects.py` 失败属外部 `projects.yaml` 变更，外部批次提交 `124a9ab7` 后已恢复（最新全量 **81/81 通过**） | ① `chk` 计数 47（原 18）② `verify-log-supplement2.txt` hunk 与 0 权限数据行计数 ③ `verify-log-supplement2.txt` 81/81 读数 | ①② 已回写修正；③ 外部批次已闭环，本批只复核读数 |

### 8.3 ADD Iron Law 检查

- [x] 断言恒真式已排除（golden opencode 注入副本非恒真命中 1 行；单测先验红 22 FAIL / golden 先验红 2 FAIL）
- [x] 单文件检查盲区已检查（全量 `py tests\run_py_tests.py` 最新 **81/81 通过 · ALL PASS**；早期一轮 80/81 的外部 `projects.yaml` 键集失败已由外部批次提交 `124a9ab7` 解决并复核，非本批改动）
- [x] 设计文档独有约束有测试（不变式 1–7 逐条有验证方式且均 ☑，见 §4）
- [x] 修正阻断性项有测试（Step 6 findings 对应 U20/U22/U5 及 DR-4 反例断言均已入单测并 PASS）

## 9. 文档完整性

| 文档 | 存在 | 与实现一致 |
|------|------|----------|
| RESEARCH.md | ☑ | ☑（口径矩阵与现状一致） |
| DESIGN.md | ☑ | ☑（模块职责一致；实现位置拆分差异已登记 DR-5 于 IMPLEMENTATION v1.3） |
| IMPLEMENTATION.md | ☑ | ☑（v1.3 含 DR-5 与实数 `chk` 口径回写） |
| CHECKLIST.md（本文件） | ☑ | ☑（Step 10 逐项据实回填） |

## 10. 验收结论

### 10.1 验收统计

| 类别 | 总数 | 通过 | 失败 | 待办 |
|------|------|------|------|------|
| 文档一致性 | 22 | 22 | 0 | 0 |
| 功能 | 25 | 25 | 0 | 0 |
| 接口 | 16 | 16 | 0 | 0 |
| 不变式 | 7 | 7 | 0 | 0 |
| 错误处理 | 12 | 12 | 0 | 0 |
| 性能 | 2 | 2 | 0 | 0 |
| 兼容性 | 5 | 5 | 0 | 0 |
| ADD 审计 | 6 | 6 | 0 | 0 |
| **总计** | 95 | 95 | 0 | 0 |

> **统计口径（RULE-2）**：上表来自本文件逐项核对（每项独立标记），非事后汇总推算。计数口径（Step 8 F1/F2/F6 回写）：**文档一致性 22 = §1 共 18 项（1.1=3 + 1.2=5 + 1.3=2 + 1.4=5 + 1.5=3）+ §9 共 4 项（每文档计 1 项：「存在且与实现一致」合并判定）**；Step 8 已完成 §1 的 18 项（通过），§9 的 4 项待 Step 10 与实现一致核对；Step 9–10 逐轮核对后，2027-01-01 收口定稿：**全部 95 项 `☑`**（其中 C-F23 在台账转 ✅ 后勾选；ADD 审计 6 项 = 质量门已评 + P1/P2 清零 + Iron Law 4 条全过）。**ADD 审计 6 = §8.1 汇总判定 1 + §8.2 审计发现结论 1 + §8.3 Iron Law 4**。功能 25 = §2.1 4 + §2.2 8 + §2.3 3 + §2.4 4 + §2.5 3 + §2.6 3；接口 16 = C-I01..C-I16；其余类别按表行计。Step 9–10 按实际核对逐项回填。

### 10.2 验收决定

- [x] **验收通过**：P1=0 / P2=0，CHECKLIST 95 项全 ☑（带已声明环境边界 U-1：桥接真实 argv 未实测，按触发条件复抓；见 ADD 报告 §5）
- [ ] **有条件通过**：—
- [ ] **验收失败**：—

### 10.3 签字

| 角色 | 签字 | 日期 |
|------|------|------|
| 实施者 | 本会话实施 Agent（Kimi-K3.2-Flash，承接前序 DeepSeek-V4.1-Flash 之 Step 1–8 制品） | 2027-01-01 |
| 审查者 | Step 2/4/6/8 独立基座：A 站 halogen `qwen3.8-flash-next`；Step 10 独立复审：三轮 REJECT → REJECT → **终审 PASS · 0 findings**（A 站 halogen）；ADD 报告 `_review/2027-01-01_o188_step10.md` v1.2 `verified` | 2027-01-01 |

## 11. 后续行动

| 行动 | 责任人 | 期限 | 状态 |
|------|--------|------|------|
| O-204（opencode 权限面显式化）启动评估 | — | 另立小项 | 待启动 |
| U-4（桥接 Bash 边界）另裁 | — | 保持未决 | 未决 |
| U-1（真实 argv 形态）在桥接有会话时复抓 | — | 触发条件见 DESIGN §11 | 待触发 |
| 更新 `OPEN-ISSUES.md`（Step 10 回写） | — | Step 10 | 待办 |
