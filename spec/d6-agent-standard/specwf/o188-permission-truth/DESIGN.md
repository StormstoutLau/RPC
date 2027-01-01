# 设计：O-188 权限面真值（分通道口径落地）

---
id: o188-permission-truth-DESIGN
type: design
version: 1.1
status: verified
date: 2027-01-01
depends: [o188-permission-truth-RESEARCH]
upstream: null
---

> **Feature**: O-188 · 权限面真值 —— 分通道口径落地（真值注记 / 判据扩展 / wrapper 显式权限模式）
> **创建日期**: 2027-01-01
> **状态**: verified（已验证）
> **Spec 步骤**: Step 3–4
> **基于调研**: [RESEARCH.md](./RESEARCH.md)（v1.1 `verified`）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）

---

## 1. 设计目标

把已确认的**四通道权限口径**落成「单一真值 + 可机判判据」，同时**不扩大权限面**、**不双写真值**：

1. **真值显式化**：`inventory/agent-runtime.yaml` 的 `claude.settings_permissions.defaultMode` 由 `null` 改为 `"default"`（U-3 裁决），三站 `~/.claude/settings.json` 同步写 `"defaultMode": "default"` 并更新 `settings_sha256`。
2. **判据补强**：`stations` (l) 补 `--disallowedTools` argv 复核 + 区分「unit inactive / active 空闲 / 有 claude 子进程」；`stations` (k) 的 info 文案显示实际 `defaultMode`；(m) 扩 O-42 golden：wrapper readonly 卡显式 `--permission-mode default`，并静态钉死 opencode 分支无权限实参。
3. **缺口如实登记**：opencode 通道无 `permissions` 键（引擎默认 `*` allow）⇒ 登记新台账 **O-204**（U-2 裁决：另立小项）；桥接 Bash 网络/外部路径未硬禁（U-4 裁决：本期只如实注记，强约束另裁）；U-1（argv 实际形态）作为实现前置取证项。

**不做**：不改桥接 `config.toml`（不加 Bash deny/`--tools`/sandbox）；不改三站 `opencode.jsonc`；不在 `plugins.yaml` 复制权限真值；不新立 `permissions.yaml`。

## 2. 设计依据

### 2.1 调研结论 → 设计决策

| 调研发现（RESEARCH） | 设计决策 | 引用 |
|---|---|---|
| 真值已在 `agent-runtime.yaml`（`claude.settings_permissions` + `bridge`），`plugins.yaml` 三维陈述过期 | 真值落点维持 `agent-runtime.yaml`；`plugins.yaml` 仅补一行交叉引用注释 | RESEARCH §3.1、§4.1-1 |
| 桥接 = 明示可写 + `dontAsk` + 显式 deny WebSearch/WebFetch/MCP；**Bash 网络/路径未硬禁** | 口径按现状写死（不声称禁出网/限域）；不改桥接配置；U-4 保持未决（强约束另裁） | RESEARCH §3.2、§3.3-3、§4.2、U-4 |
| `(l)` 只核 argv `--allowedTools`/`--permission-mode`，未核 `--disallowedTools`；inactive 与空闲同句 | (l) 扩 argv 三旗标核对 + `[bcfg]` 采 `state=`，三态分报；`--allowedTools` 只加白、`--tools` 才限工具（E-4） | RESEARCH §3.3-1/2、§3.4.1 |
| wrapper-claude：写型 `acceptEdits`；readonly 不传模式（依赖 `-p` 默认 Manual） | readonly 改为显式 `--permission-mode default`；写型保持 `acceptEdits`；golden 正反钉死 | RESEARCH §3.2、§4.2、U-5 |
| 交互终端 `defaultMode` 未声明；官方终端内置默认按版本/运行方式而变（v2.1.283+ 为 `auto`） | 三站显式写 `"defaultMode": "default"`（Manual），同步真值与 `settings_sha256` | RESEARCH §3.2、§3.4.1、U-3 |
| wrapper-opencode 无 `permissions` 键，引擎默认 `*` allow（readonly 无权限层约束） | 本期登记缺口（新台账 **O-204**），不新增 opencode 门禁、不改站上配置；`ask` 非交互行为列 O-204 实测项 | RESEARCH §3.2、§4.2、U-2 |
| `inactive` 期间 argv 格式未实测 | Step 9 实现 (l) 前先抓一次真实 claude 子进程 argv（U-1 触发条件）；形态不符则先回写 DESIGN 再实现 | RESEARCH §3.3-2、U-1 |
| `plugins.yaml` 不复制真值（单一真值） | 仅注释指向 `agent-runtime.yaml` | RESEARCH §3.1、§6.2 |

### 2.2 相关 ADR

| ADR | 决策 | 对本设计的影响 |
|---|---|---|
| [ADR-0015](../../../../adr/ADR-0015-飞书远程操作桥接引入.md) | 飞书桥接为常驻例外；桥接权限面由 config 决定 | 桥接真值/判据沿用既有 `bridge` 段；本设计不改 config、不改 MCP deny 策略 |
| [ADR-0019](../../../../adr/ADR-0019-StrixFold阶段B-Agent接入面观测适配与互斥加固.md) | 三站统一 agent 接入面与逐站 sha256 真值 | 改三站 `settings.json` 必须同步 `claude.settings_sha256`（本设计 §6） |
| ADR-0004（统一管理入口为唯一管理面） | 不新增常驻管理面 | 本设计只改仓库真值/判据/脚本参数，不新增服务/入口 |
| ADR-0007（证据流与改动验证闭环） | 改动须有先验红/后验绿证据 | §10 要求 TDD 先验红（golden/门禁注入）+ 后验绿 |

**ADR-0010 三问（新增面评估）**：① 放哪层 —— 既有 `stations` 门禁 + `agent-runtime.yaml` 真值 + `agent-cli.ps1` 实参，不新增工具/依赖；② 激活条件 —— 不适用（无新面）；③ 未激活副作用 —— 0。

### 2.3 职责边界

- **职责内**：`inventory/agent-runtime.yaml`（真值/注释/sha）· `inventory/plugins.yaml`（交叉引用注释）· `ops/rpc_stations.py`（probe `[bcfg]` + (k)/(l) 判据）· `ops/station-bin/agent-cli.ps1`（`$pmArg`）· `ops/station-bin/_fm_golden_test.ps1`（O-42 golden）· `tests/test_mcp_truth.py`（单测）· 三站 `~/.claude/settings.json`（`defaultMode`）· `OPEN-ISSUES.md`（O-188 进展 + 新 O-204）。
- **职责外**：桥接 Bash 强约束（U-4，另裁）· opencode 显式 `permissions`（O-204）· 主控站权限面 · 容器/VM 物理隔离（D7-P3-1）。

## 3. 架构设计

### 3.1 整体架构（真值 → 采集 → 判据 → 证据）

```
inventory/agent-runtime.yaml  ←── 单一真值（claude.settings_permissions / bridge / settings_sha256）
        │
        ├── stations (k) validate_settings_permissions(settings.json.permissions)
        │        └─ 改：info 文案显示实际 defaultMode（"default"）
        ├── stations (l) validate_bridge_truth(config.toml + proc argv)
        │        ├─ 改：[bcfg] 采 state=active|inactive|failed；四态分报（含 state 未知 warn）
        │        └─ 改：有 claude 子进程时 argv 核 --allowedTools / --permission-mode / --disallowedTools
        └─ stations (a) settings_sha256 逐站对账（三站 settings 改后同步）
ops/station-bin/agent-cli.ps1  $pmArg（readonly → --permission-mode default；写型 → acceptEdits）
ops/station-bin/_fm_golden_test.ps1  O-42 golden（正/反断言；含 opencode 分支无权限实参）
OPEN-ISSUES.md  O-188（进展） + O-204（opencode 权限面显式化 · 另立小项）
```

### 3.2 模块划分

| 模块 | 职责 | 输入 | 输出 | 依赖 |
|---|---|---|---|---|
| `inventory/agent-runtime.yaml` | 权限真值/注释/sha | 站上实况（实现时同步） | 真值基线 | `stations` 判据 |
| `ops/rpc_stations.py` probe | 采 `[bcfg]` 新增 `state=` | 站上 `systemctl is-active rpc-bridge` | `[bcfg]` 行 | ssh/paramiko |
| `ops/rpc_stations.py` (k) | settings permissions 语义对账 | `[perm]` JSON + 真值 | detail/info | 真值 |
| `ops/rpc_stations.py` (l) | 桥接 config + argv 对账 | `[bcfg]`/`[bproc]` + 真值 | detail/warn/info | 真值 |
| `ops/station-bin/agent-cli.ps1` | claude 实参 `$pmArg` | 卡面 `readonly` | `--permission-mode default\|acceptEdits` | golden |
| `ops/station-bin/_fm_golden_test.ps1` | O-42 静态正反断言 | `agent-cli.ps1` 文本 | pass/fail 计数 | `agent-cli.ps1` |
| `tests/test_mcp_truth.py` | 判据单测（桩 facts） | 构造 facts dict | 断言 detail/warn/info | `rpc_stations.py` |
| `OPEN-ISSUES.md` | O-188 进展 + O-204 登记 | — | 台账 | `ledger-status` |

### 3.3 数据流

1. 三站 `settings.json` 写 `"defaultMode": "default"` → 计算新 sha256 → 写回 `agent-runtime.yaml` 的 `claude.settings_sha256.{A,B,C}` 与 `claude.settings_permissions.defaultMode: "default"`。
2. `stations` 门禁采集 `[perm]`（`jq -c '.permissions // {}'`）→ `validate_settings_permissions` 比对 `allow`/`deny`/`defaultMode` 三键（多余键仍 FAIL）→ info 文案显示 `defaultMode=default`。
3. 桥接：`[bcfg]` 新增 `state=<systemctl is-active>` → `_parse_bridge_facts` 收入 `facts["state"]` → `validate_bridge_truth` 按状态分支（failed / 非 active / 未知 / active）；有 claude 子进程时解析 argv 三旗标比对真值。
4. wrapper：`agent-cli.ps1` 按 `$readonly` 生成 `$pmArg`；golden 静态断言钉死正反形态与 4 处拼接。

### 3.4 控制流（判据分支，伪代码）

```
validate_bridge_truth:
  if facts is None → warn 未取证
  if unit != present → detail（既有）
  config 对账（既有：conf/work_dir/mode/allowed_tools/disallowed_tools + MCP deny 覆盖）
  state = facts.get("state")
  if state == "failed" → detail「rpc-bridge unit failed」
  elif state in ("inactive", "deactivating", "activating") →
      info「桥接未运行（state=<state>）—— 仅 config 对账，runtime argv 未取证」
  elif state != "active" → warn「桥接 unit 状态未取证/未知（state=<state>）—— 不假定 active，仅 config 对账」
  else:  # active
      child = claude child of cc-connect
      if child is None → info「桥接空闲（无 claude 子进程）—— 仅 config 对账，runtime argv 未取证」
      else:
          argv 核 --allowedTools（缺 flag ⇒ detail）
          argv 核 --permission-mode（缺 flag ⇒ detail）
          argv 核 --disallowedTools（缺 flag ⇒ detail；解析失败 ⇒ detail；覆盖/多出项 ⇒ detail）
          info「运行时 argv 已复核（allowed/mode/disallowed）」
```

## 4. 接口定义

### 4.1 `ops/rpc_stations.py` probe `[bcfg]`（字符串片段）

```text
printf '\n[bcfg]\n'; BU=$(systemctl show rpc-bridge -p ExecStart 2>/dev/null);
if [ -n "$BU" ]; then echo unit=present;
  ST=$(systemctl is-active rpc-bridge 2>/dev/null || true); echo "state=$ST";
  BC=$(printf '%s' "$BU" | grep -o '/[^ ]*config.toml' | head -1); echo "conf=$BC"; ...
```

### 4.2 `_parse_bridge_facts(cfg_raw, proc_raw) -> dict | None`

- 白名单键增加 `"state"`（`facts["state"] = <active|inactive|failed|…>`）；缺行 ⇒ `facts.get("state") is None`（按「未知」处理，不假定 active）。

### 4.3 `validate_settings_permissions(doc, station, facts) -> (detail, warn, info, n)`

- `allow`/`deny`/`defaultMode` 比对逻辑不变（`defaultMode` 非 null 期望值已支持 `str(got) != str(exp)` 比对）。
- **未知键契约（显式）**：`extra = sorted(set(facts) - {"allow", "deny", "defaultMode"})` 非空 ⇒ **detail（FAIL）**，文案沿用既有：`{station} 站 permissions 有未登记键 {extra} —— 新权限面必须先登记再启用`。
- info 文案：`exp_mode is None` → 「defaultMode 未声明」；否则 → `defaultMode={exp_mode}`（如 `defaultMode=default`）。

### 4.4 `validate_bridge_truth(doc, station, facts, settings_facts=None) -> (detail, warn, info, n)`

新增/修改点（其余保持既有）：
1. `state = facts.get("state")`：
   - `"failed"` ⇒ detail「{station} 站 rpc-bridge unit 处于 failed 状态」；
   - `in ("inactive", "deactivating", "activating")` ⇒ info「桥接未运行（state=…）—— 仅 config 对账，runtime argv 未取证」，**不进入 argv 分支**；
   - `None` 或其它未知值 ⇒ **warn**「桥接 unit 状态未取证/未知（state=…）—— 不假定 active，仅 config 对账」，**不进入 argv 分支**（与 inactive 文案分开）。
2. `state == "active"` 且无 claude 子进程 ⇒ 既有「空闲」info（明确 active 前提）。
3. `state == "active"` 且有 claude 子进程 ⇒ argv 三项：
   - `--allowedTools`：缺 flag ⇒ detail「运行中 argv 未带 --allowedTools（配置未生效或旧进程）」；有 ⇒ 与基线排序比对（既有）。
   - `--permission-mode`：缺 flag ⇒ detail；有 ⇒ 与 `bridge.mode` 比对（既有）。
   - `--disallowedTools`：缺 flag ⇒ detail；解析失败 ⇒ detail；否则按**覆盖语义**比对（见下）。
   - **解析契约 `_argv_tools(args, flag)`**：支持两种形态 —— `--flag <token>` 与 `--flag=<token>`，值按 `,` 拆分为列表（既有 `--allowedTools` 观测形态）；**重复 flag、空格多 token、其它载体** ⇒ 返回 `None` ⇒ detail「运行中 argv 形态不支持（U-1 需回写 DESIGN）」；若 U-1 实测为其它形态，先修订本函数与本节再实现（不假设）。
   - **`--disallowedTools` 覆盖语义（工具名归一化）**：
     - 基线每项 `b` 必须被 argv 某项 `a` 覆盖：`a == b`，或 `a.startswith(b + "__")`（例：`mcp__fetch` 可被 `mcp__fetch` 或 `mcp__fetch__fetch` 覆盖），或 `a == "mcp__*"` 且 `b.startswith("mcp__")`；
     - argv 每项 `a` 必须匹配基线某项 `b`（`a == b` 或 `a.startswith(b + "__")`）——**多出项 ⇒ detail**（argv 与真值不一致，须同步真值/ADR-0015）；
     - 未覆盖 ⇒ detail「argv --disallowedTools 未覆盖基线项 …」。
4. info 文案「运行时 argv 已复核（allowed/mode/disallowed）」。

### 4.5 `ops/station-bin/agent-cli.ps1`（L4868）

```powershell
$pmArg = if ($readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }
```

- 4 处 `+ $pmArg` 拼接（站上/本地 × 首跑/resume）不变。
- 注释更新为 O-42/O-188：readonly 显式 `default`（Manual），写型 `acceptEdits`；不依赖 `-p` 版本默认。

### 4.6 `_fm_golden_test.ps1` O-42 段（m 判据）

- 保留：4 处 `+ $pmArg` 拼接断言。
- 更新定义行断言为：`$pmArg = if ($readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }`。
- 新增反例断言：readonly 分支不得为 `''` 或 `acceptEdits`；写型分支不得为 `default`/`bypassPermissions`。
- 新增静态断言：opencode 分支命令模板（`opencode run -m ...`）不含 `--permission-mode` / `--dangerously-skip-permissions` / `--tools` 等权限实参。
  - **基线现状（E1）**：`agent-cli.ps1` L3326 `opencode run -m "$id"` 无权限实参 ⇒ 该断言当前应绿；先验红用注入副本（在副本中加 `--permission-mode`）验证断言非恒真；若实施时发现其它 opencode 调用带权限实参，纳入修复或先验红。

## 5. 替代方案

### 5.1 方案 A：最小判据补强 + 显式 `default` + 缺口登记（选择）

- 描述：真值仍落 `agent-runtime.yaml`；三站显式 `defaultMode: "default"`；wrapper readonly 显式 `--permission-mode default`；(l) 补 argv `--disallowedTools` + 状态分报；opencode 与桥接 Bash 边界只登记（O-204/U-4）。
- 优点：单点真值；改动面小且可逆；不动桥接/opencode 站上配置 ⇒ 不破坏手机端与 task/review 行为；有先验红/后验绿可钉。
- 缺点：桥接 Bash 网络/外部路径仍无硬边界；opencode 通道 readonly 仍无权限层约束（仅登记）。
- 选择理由：与已确认口径一致；U-2/U-4 的强约束会改站上配置且需试点，拆小项/另裁风险更低（RESEARCH §4.2、§6.4）。

### 5.2 方案 B：全量强约束（桥接 `--tools`/命令级 deny/sandbox + opencode 补 `permissions` 门禁）（否决）

- 描述：本轮同时收窄桥接 Bash 能力并给三站 opencode 配 `permissions` + 新门禁。
- 优点：更接近 deny-by-default；一次性消除 U-2/U-4。
- 缺点：改桥接可能让手机端写型任务（依赖 Bash 编辑/命令）不可用；改 opencode 需 A 站试点 + 回归 task/review，且 `ask` 非交互行为未实测；改动面大、风险高。
- 否决理由：超出已确认口径（U-2 裁「先登记缺口、另立小项」；U-4 裁「本期只如实注记」）；强约束需独立评估/试点（O-204、U-4）。

### 5.3 方案 C：`plugins.yaml` 增第四维复制权限真值（O-188 原文候选甲）（否决）

- 描述：把 `permissions.defaultMode`/`allow.n`/`deny.n`/`bridge.allowed_tools` 抄进 `plugins.yaml` 并由 `plugin-probe` 采集。
- 优点：插件面单表可见。
- 缺点：与 `agent-runtime.yaml` 真值双写；`plugin-probe` 与 `stations` 两套采集；易漂移（本仓头号坏味道）。
- 否决理由：RESEARCH §3.1（真值已在 `agent-runtime.yaml`）；O-188 原文亦否决「新立 permissions.yaml（复制事实源）」。

### 5.4 方案 D：只文档不改判据（O-188 原文候选乙）（否决）

- 描述：维持人工核查，只写口径文档。
- 优点：零代码风险。
- 缺点：无机械门禁；「配置改了但进程未重启」「argv 未带 --disallowedTools」「readonly 传错模式」仍不可拦。
- 否决理由：违反 O-188 目标（真值可机判）；RESEARCH §4.1 已证 (l)/(m) 缺口可直接判。

## 6. 数据结构

### 6.1 `inventory/agent-runtime.yaml`（改动）

```yaml
claude:
  settings_sha256:            # 三站改 defaultMode 后重算（实现时填）
    A: <new-sha256>
    B: <new-sha256>
    C: <new-sha256>
  settings_permissions:
    allow: [WebFetch, mcp__fetch__fetch, mcp__paper-search, mcp__MCP_DOCKER]
    deny: []
    defaultMode: "default"    # 原 null；O-188 U-3：显式 Manual（消除版本默认漂移）
# bridge: 字段不变；注释补「argv 复核三项」「Bash 网络/外部路径未硬禁（U-4）」「work_dir 非 fs 沙箱」
# opencode: 注释补「无 permissions 键；引擎默认 * allow；readonly 无权限层约束（O-204/U-2）」
```

### 6.2 `[bcfg]` 采集段（新增一行）

```text
state=active | inactive | failed | activating | deactivating | unknown
```

### 6.3 `bridge` 真值（不变，仅注释）

```yaml
bridge:
  station: B
  unit: rpc-bridge
  config: /home/scott-lau/.cc-connect/config.toml
  work_dir: /home/scott-lau/work
  mode: dontAsk
  allowed_tools: [Read, Grep, Glob, Bash, Write, Edit]
  disallowed_tools: [WebSearch, WebFetch, mcp__fetch, mcp__paper-search]
```

### 6.4 三站 `~/.claude/settings.json`（改动）

```json
"permissions": { "allow": [ ... 原 4 项 ... ], "deny": [], "defaultMode": "default" }
```

### 6.5 `OPEN-ISSUES.md` 新增 O-204（摘录）

| ID | 类别 | 状态 | 简述 | 证据 |
|---|---|---|---|---|
| O-204 | 判据/真值（agent 运行面） | ◐ 已登记未处置（2027-01-01） | **opencode 通道权限面显式化（O-188 U-2 另立小项）**：三站 `opencode.jsonc` 无 `permissions` 键（引擎默认 `*` allow）⇒ readonly 卡在 opencode 通道无权限层约束；补显式 `permissions`（edit/write 按卡面或全局策略 + shell ask/allowlist + external_directory deny/ask）+ 门禁 + A 站试点 + `ask` 非交互实测 | O-188 调研 U-2（[DESIGN](./DESIGN.md)） |

## 7. 错误处理

| 错误场景 | 处理方式 | 用户可见信息 |
|---|---|---|
| 三站 `settings.json` defaultMode 未写/写错 | (k) detail（既有比对逻辑） | `X 站 permissions.defaultMode = … ≠ 基线 'default'` |
| `settings.json` 出现未登记权限键 | (k) detail（FAIL，显式契约） | `X 站 permissions 有未登记键 […] —— 新权限面必须先登记再启用` |
| 改 settings 后未同步 `settings_sha256` | (a) sha256 对账 detail | 与 inventory 期望不一致 |
| `rpc-bridge` inactive/deactivating/activating | (l) info（不红） | `桥接未运行（state=inactive）—— 仅 config 对账，runtime argv 未取证` |
| `state` 缺失/未知值 | (l) **warn**（不假定 active、不进入 argv 分支） | `桥接 unit 状态未取证/未知（state=…）—— 不假定 active，仅 config 对账` |
| `rpc-bridge` failed | (l) detail（红） | `rpc-bridge unit 处于 failed 状态` |
| active 但无 claude 子进程 | (l) info（既有语义 + active 前提） | `桥接空闲（无 claude 子进程）—— 仅 config 对账，runtime argv 未取证` |
| active 有子进程但 argv 缺三旗标之一 | (l) detail（红） | `运行中 argv 未带 --<flag>（配置未生效或旧进程）` |
| argv 形态不支持（重复 flag/空格多 token/其它载体） | (l) detail（红，不静默通过） | `运行中 argv 形态不支持（U-1 需回写 DESIGN）` |
| argv `--disallowedTools` 未覆盖基线项 / 多出项 | (l) detail（红） | `argv --disallowedTools 未覆盖基线项 …` / `argv --disallowedTools 含基线外项 …` |
| readonly 卡实参出现 `acceptEdits` 或空串 | golden 红（先验红） | `o42: readonly 必须显式 --permission-mode default` |
| opencode 分支出现权限实参 | golden 红（先验红） | `o42: opencode 分支不得带权限实参` |

## 8. 不变式（Invariants）

1. **单一真值**：权限面真值只落 `inventory/agent-runtime.yaml`；`inventory/plugins.yaml` 不出现权限真值副本（仅注释指向）。
2. **严格 schema**：`settings_permissions` 只认 `allow`/`deny`/`defaultMode` 三键，出现其它键（如 `ask`）必红。
3. **口径不夸大**：桥接口径不得写「禁出网」或「工作目录限域」——Bash 未硬禁、`work_dir` 非 fs 沙箱（U-4）。
4. **状态可分、未知不冒充**：`failed`（红）/ `inactive·deactivating·activating`（info）/ 未知或缺失（warn）/ `active-空闲`（info）/ `active-有子进程`（argv 复核）在 (l) 输出可区分；不得以 config 对账冒充 argv 已核，不得把未知状态当 inactive 或 active。
5. **readonly 显式**：wrapper-claude `readonly:true` 卡实参必须显式 `--permission-mode default`（不依赖 `-p` 版本默认）；写型卡为 `acceptEdits`。
6. **opencode 不宣称只读**：opencode 通道当前无权限层约束（O-204）；任何文档/注释不得写成「readonly 在 opencode 生效」。
7. **改站必同步**：三站 `settings.json` 任何改动必须同步 `settings_sha256` 与 (k) 真值。

## 9. 幻觉抑制审查（Step 4 Review）

### 9.1 设计基于已验证的调研结论

- [x] 所有设计决策可追溯到 RESEARCH.md（§2.1 映射表）
- [x] 无未经验证的假设（U-1 argv 形态已登记为前置取证项；opencode `ask` 标 E4；argv 解析契约明确支持/不支持形态）
- [x] 无论证驱动的归因扭曲

### 9.2 替代方案审查

- [x] 至少列 2 个替代方案（B/C/D 共 3 个被否 + A 选择）
- [x] 每个替代方案有明确否决理由与代价

### 9.3 职责边界审查

- [x] 职责边界清晰（§2.3；强约束/opencode/物理隔离明确划出）
- [x] 不越界吞并其他研究范式

### 9.4 独立审查记录与 findings 处置

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族：Qwen vs DeepSeek；输入面隔离 = 仅 DESIGN 文本）。
- **结论**：**PASS-WITH-ISSUES**（6 findings：P2×3 / P3×3，均已处置）。
- **报告**：[../_review/2027-01-01_o188_step4.md](../_review/2027-01-01_o188_step4.md)（原始输出附件 [../_review/attachments/2027-01-01_o188_step4/review-out.md](../_review/attachments/2027-01-01_o188_step4/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P2 | `state` 缺失/采集失败被归入「未运行」info，探针异常可能被误报为正常未运行 | ✅ §3.4/§4.4/§7/不变式 4：`state is None` 或未知值 ⇒ **warn**「状态未取证/未知，不假定 active」，与 inactive info 文案分开 |
| 2 | P2 | `_argv_tools` 仅定义单 token 逗号拆分，未覆盖 `--flag=value`、重复 flag、空格多 token | ✅ §4.4 明确解析契约：支持 `--flag <token>` 与 `--flag=<token>`（逗号拆分）；重复 flag/空格多 token/其它载体 ⇒ detail「形态不支持（U-1 回写）」；U-1 实测不符先回写 DESIGN |
| 3 | P2 | `--disallowedTools` 与基线直接排序比对，未定义 MCP 工具名归一化（`mcp__fetch` vs `mcp__fetch__fetch`） | ✅ §4.4 改为**覆盖语义**：基线项可被相等/`b__*` 展开/`mcp__*` 覆盖；argv 多出项 ⇒ detail |
| 4 | P3 | §4.3 未显式写「未知键必 FAIL」及文案 | ✅ §4.3 增显式契约 + 既有错误文案；§7 表补一行 |
| 5 | P3 | golden opencode 静态断言未说明当前基线是否已满足 | ✅ §4.6 写明基线现状（L3326 无权限实参 ⇒ 断言应绿）；先验红用注入副本验证非恒真 |
| 6 | P3 | 先验红注入未说明如何不改站上配置稳定注入 `state=failed`/缺 flag | ✅ §10.1-2 补测试桩方案：扩 `tests/test_mcp_truth.py` 构造 facts dict 直调 `validate_bridge_truth`/`validate_settings_permissions`；golden 注入用副本 |

## 10. 对实施的输入

### 10.1 关键工程约束

1. **前置取证（U-1）**：Step 9 改 (l) 前，先在桥接有 claude 子进程时抓一次真实 argv，确认 `--allowedTools`/`--permission-mode`/`--disallowedTools` 的实际形态与分隔符；不符则先回写 DESIGN（U-1 判据），不得猜。
2. **先验红（TDD）**：
   - golden：先改 `_fm_golden_test.ps1` 断言（新定义 + 反例 + opencode 静态）⇒ 跑出红（旧 `$pmArg` 不匹配）⇒ 再改 `agent-cli.ps1` ⇒ 绿；opencode 静态断言用临时副本注入权限实参验证非恒真（不改仓库原文件）。
   - 判据单测（不改站上配置）：扩 `tests/test_mcp_truth.py`，构造 facts dict 直调 `validate_bridge_truth(doc, "B", facts, settings_facts)` / `validate_settings_permissions`，覆盖：`state=inactive`（info）、`state=failed`（detail）、`state=None/unknown`（warn）、`active` 无子进程（info 空闲）、`active` 有子进程 argv 缺 `--allowedTools`/`--permission-mode`/`--disallowedTools`（各 detail）、`--disallowedTools` 未覆盖基线（detail）、多出项（detail）、`mcp__fetch__fetch` 覆盖 `mcp__fetch`（pass）、形态不支持（detail）、`defaultMode` 不符（detail）、未知权限键（detail）。
   - 先跑新单测于旧实现 ⇒ 红（旧代码无 state 分支/disallowed 校验）⇒ 改实现 ⇒ 绿。
3. **站上改动安全**：改三站 `~/.claude/settings.json` 前备份（如 `settings.json.bak-pre-o188-<date>`），只改 `permissions.defaultMode` 一处；改完重算 sha256 写回 `inventory/agent-runtime.yaml`；确认三站 `stations` PASS。
4. **不改清单**：`~/.cc-connect/config.toml`、三站 `opencode.jsonc`、`bridge` 真值字段、`plugins.yaml` 数据（只加注释）。
5. **验证组合**：`py ops/rpc_check.py --only stations,plugins,ledger-status,doclinks,md-tables,doc-frontmatter,doc-index,doc-status` + `_fm_golden_test.ps1`（FM_GOLDEN_TEST pass/fail 读数）+ `py tests/run_py_tests.py`（含 `test_mcp_truth.py`）。
6. **台账**：O-188 在 Step 10 验收后转 ✅；O-204 登记（◐）；U-4 保持未决并在真值注释写明。

### 10.2 风险与缓解

| 风险 | 缓解 |
|---|---|
| 三站改 `settings.json` 写坏 JSON / 影响其他 env 字段 | 备份 + 只改 `permissions.defaultMode`（json 解析/序列化保留其余键）+ 改后 `stations` (a)/(k) 复核 |
| argv 实际形态与假设不符导致 (l) 误红 | U-1 前置抓真实 argv；解析失败报 detail 并回写 DESIGN，不静默 |
| 改 `$pmArg` 影响写型卡 | 写型分支保持 `acceptEdits` 不变；golden 正反断言；A 站灰盒跑一张写型卡验证 |
| 桥接 inactive 期间无法验证 argv 分支 | 仅以先验红（桩/注入）+ 单元测试验证分支逻辑；真实 argv 留 U-1 触发条件 |
| `plugins.yaml` 注释改动触发插件门禁 | 只改注释（不改数据/键），跑 `plugins` 门禁确认 PASS |
| opencode 缺口被误读为「已约束」 | 不变式 6 + 真值注释 + O-204 台账三处一致写明 |

## 11. 未决项登记（四元块）与决策矩阵

**11.1 未决项登记**

- **U-1 桥接 argv `--disallowedTools` 实际形态与 inactive 判据**
  - **判据**：在真实 claude 会话时抓到 argv 中 disallowed 列表形态（空格/逗号/其它载体），并让 (l) 对 argv 的 allowed/mode/disallowed 三项都能比对；unit inactive 时单独报「未运行，仅 config 对账」
  - **触发条件**：Step 9 实现 (l) 扩展前 / 桥接重新启用并有 claude 子进程时
  - **当前倾向**：按设计 §4.4 实现状态分报 + 三旗标；形态以实测为准（不符先回写 DESIGN）
  - **证据等级**：E1（现状）+ E4（argv 形态）
- **U-2 opencode 通道是否补显式 `permissions`** → **已裁（2027-01-01）**：本期登记缺口，另立小项 **O-204**（不在 O-188 实施射程；不改三站 opencode 配置）
  - **判据**：O-204 落地（显式 `permissions` + 门禁 + A 站试点 + `ask` 非交互实测）即闭合
  - **触发条件**：O-204 启动时
  - **当前倾向**：O-204 优先「readonly 只读 agent/策略」形态（opencode 官方 `agents.<id>.permissions`），先试点后铺开
  - **证据等级**：E1（现状）+ E3（E-5）
- **U-3 交互终端 `defaultMode` 是否显式** → **已裁（2027-01-01）**：显式 `"default"`（三站 settings + 真值 + sha 同步）
  - **判据**：三站 `stations` (k) 报 `defaultMode=default` 且 `settings_sha256` 对账 PASS
  - **触发条件**：Step 9 实施时
  - **当前倾向**：显式 `"default"`（已采纳）
  - **证据等级**：E1（现状）+ E3（E-2）
- **U-4 桥接 Bash 网络/外部路径边界**（保持未决）
  - **判据**：裁定处理方式 —— (甲) 命令级 deny/allowlist · (乙) Bash sandboxing/`denyWrite` · (丙) `--tools` 收窄 · (丁) 明示接受「可写可 shell，网络未硬禁」；并给出可机判判据
  - **触发条件**：需要远程禁出网/限制外部路径时；或 O-204 落地后一并评估
  - **当前倾向**：本期口径如实注记「Bash 网络/路径未硬禁」；若需强约束，优先评估命令级 deny + sandbox（避免 `--tools` 去掉 Bash 影响写型任务）
  - **证据等级**：E1（现状）+ E3（E-1/E-2/E-4）
- **U-5 wrapper-claude readonly 卡是否显式 `--permission-mode default`** → **已裁（2027-01-01）**：显式 `default`
  - **判据**：`$pmArg` 改为 readonly → `--permission-mode default`；O-42 golden 正反断言通过
  - **触发条件**：Step 9 实施时
  - **当前倾向**：显式 `default`（已采纳）
  - **证据等级**：E1（现状）+ E3（E-2）

**11.2 决策矩阵**：本设计全部为**可逆（Type-2）**改动（可回退真值/判据/脚本参数；站上 settings 有备份），**不启用**不可逆决策矩阵。

---

**Review 签字**: A 站 halogen `qwen3.8-flash-next`（独立基座）· 2027-01-01 · **PASS-WITH-ISSUES**（6 findings 已处置）· 报告见 [../_review/2027-01-01_o188_step4.md](../_review/2027-01-01_o188_step4.md)
