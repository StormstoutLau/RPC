# 调研：O-204 opencode 通道权限面显式化（V2 permissions + readonly agent）

---
id: o204-opencode-permissions-RESEARCH
type: design
version: 1.2
status: verified
date: 2027-01-01
depends: [d6-agent-standard-OPEN-ISSUES, o188-permission-truth-DESIGN]
upstream: null
---

> **Feature**: O-204 · opencode 通道权限面显式化（`opencode.jsonc` 显式 `permissions` + `agents.<id>.permissions` readonly 策略 + 真值/门禁 + A 站试点 + `ask` 非交互实测）
> **创建日期**: 2027-01-01
> **状态**: verified（Step 2 独立审查 PASS-WITH-ISSUES，20 findings 已处置；v1.2 Step 8 回写：补 T11 实测行与 `OPENCODE_CONFIG` 层顺序注记）
> **Spec 步骤**: Step 1–2（调研 + Review）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）
> **来源**: [OPEN-ISSUES.md](../../OPEN-ISSUES.md) O-204（O-188 U-2 另立小项）

---

## 1. 调研目标

**核心问题**:

1. **现状**：三站 `~/.config/opencode/opencode.jsonc` 与 wrapper-opencode 通道（`agent-cli task` 默认 `cli=opencode`）的权限面实际是什么？O-188 登记 O-204 时的「无 `permissions` 键 / readonly 无权限层约束」是否仍成立？
2. **引擎事实（opencode 2.6.7 V2）**：`permissions` / `agents.<id>.permissions` 的规则形态、匹配顺序、加载优先级、action 名、默认 base policy、`ask` 在非交互 `opencode run` 下的真实行为、`external_directory` 的边界（含 shell 旁路）是什么？
3. **落点方案**：如何用「全局显式 `permissions` + 按卡面 readonly 的 agent 策略 + wrapper `--agent` + 单一真值 + `stations` 门禁」把 O-188 留下的唯一权限面缺口补齐，同时**不破坏**写型 task / review 判官 / 既有插件与历史卡？

## 2. 调研方法

### 2.1 使用的工具

| 工具 | 用途 | 查询 / 对象 | 证据级 |
|---|---|---|---|
| 本机 `opencode v2.6.7`（主控已装） | E1 引擎行为实测 | `opencode debug agents`（默认 7 agent 规则）· `opencode run --help`（含 `--agent string` / `--continue` / `--model`）· `opencode debug config` | E1 |
| `opencode run --standalone` + 临时 `OPENCODE_CONFIG`（`d:\RPC\tmp\o204\`） | E1 非交互实测（不改仓库/站上配置） | T1–T11（§3.3）：`ask` 非交互行为 · 自定义 `readonly` agent 生效与规则顺序 · readonly 阻断写/允许读 · build 可写 · `external_directory deny` 与 shell 旁路 · `OPENCODE_CONFIG` 与 agent rules 的相对顺序 · `--continue --agent readonly` | E1 |
| `WebFetch` | 官方文档逐字读（T1） | `https://opencode.ai/docs/permissions/`（E-1）· `https://opencode.ai/docs/config/`（E-2） | E3 |
| `curl` 官方 schema | 规则/agent 结构定义（T1） | `https://opencode.ai/config.json`（E-3：`Permission.Ruleset` / `Permission.Rule` / `Config.AgentEncoded` / `PermissionConfig`） | E3 |
| 站上只读实测（ssh，三站） | E1 现状取证 | `opencode --version` · `sha256sum ~/.config/opencode/opencode.jsonc` · `grep -nE 'permissions\|agents' opencode.jsonc` · `jq` 探针形态验证 · `ls ~/.config/opencode/agents/` · `pgrep -af 'opencode (serve\|run)'` | E1 |
| 仓内读码 | 真值/调用面/判据 | `ops/station-bin/agent-cli.ps1`（opencode 调用点、`$readonly`、`$flockShared`、L4224-4226 split 约束）· `ops/station-bin/agent-cli-lib/30-d7.ps1`（`Get-JudgeTrimProfile`）· `ops/rpc_stations.py`（`STATION_CMD` / `[perm]` / `[bcfg]`）· `ops/rpc_agent_runtime.py`（判据纯函数）· `ops/cluster_secrets.py`（`_AGENT_MODEL_SET_PY`）· `inventory/agent-runtime.yaml` · `spec/d6-agent-standard/dogfood-cards/*.md` | E1 |

**证据分级**（按 SPEC-WORKFLOW-POINTER §4）：**E1** 本会话实测/可重放命令（含读码、门禁实跑、本机引擎实测）· **E2** 本仓留档实测 · **E3** 外部官方文档/标准/schema（T1–T4）· **E4** 推断 · **E5** 未验证（不入结论）。

### 2.2 调研范围

- **时间范围**：仓内与站上为 2027-01-01 现行工作树/站上实况；外部文档与 schema 读取日 2027-01-01。
- **领域**：opencode 2.6.7（V2）权限规则集 / agent 定义 / 非交互审批行为 / `external_directory` 边界；wrapper-opencode 调用面（`opencode run -m`）；真值与 `stations` 门禁。
- **排除**：claude 通道（O-188 已落）· 桥接 Bash 边界（O-188 U-4，另裁）· 主控站（非三站）权限面 · 容器/VM 物理隔离（D7-P3-1）· ARS 子代理 markdown 的 V1 `permission:` 字段迁移（另项）。

## 3. 调研发现

### 3.1 现状（E1，2027-01-01）

| 项 | 实读结果 | 来源 |
|---|---|---|
| 三站 opencode 版本 | 均 `opencode v2.6.7` | ssh 三站 `opencode --version` |
| 三站 `opencode.jsonc` sha256（16 hex 前缀） | A `e1458abb509ac7be` · B/C `68c1784056cc17d5`（与 `inventory/agent-runtime.yaml` `opencode.sha256` 基线一致） | ssh `sha256sum` |
| `opencode.jsonc` 的 `permissions`/`agents`/`permission`/`agent` 键 | **均不存在**（`grep -nE 'permissions\|agents\|permission'` 0 命中；`jq '{permissions:(.permissions//null),agents:(.agents//null)}'` ⇒ `{"permissions":null,"agents":null}`） | ssh A/B/C |
| `~/.config/opencode/agents/` | 三站均为 4 个 ARS 子代理软链（`ars-researcher.md` / `ars-reviewer.md` / `ars-verifier.md` / `ars-writer.md`，`mode: subagent`，V1 `permission:` 字段）；**无 primary 自定义 agent** | ssh 三站 `ls -la` + 头部实读 |
| opencode 后台服务 | 三站均有 `opencode serve --service` 进程（A/B/C 各 1）。**改配置后后台服务是否有缓存、需 `opencode reload` 还是 `service restart` 才生效，尚未实测（E4，见 U-1）** | ssh `pgrep -af 'opencode (serve\|run)'` |
| wrapper-opencode 调用点（站上 task body） | `agent-cli.ps1` L3326 首跑 `timeout -k 10 $timeout opencode run -m "$id" < .prompt.txt`；L3364 续跑 `opencode run --continue -m "$id"`。**无 `--agent` / 无权限实参** | 读码 |
| wrapper-opencode 调用点（判官 egress） | L6230 站上 `opencode run -m <judge-id>`，配合 `OPENCODE_CONFIG` = `Get-JudgeTrimProfile` 临时配置（`permissions` deny-all + 旧 `permission` deny 键） | 读码 + `30-d7.ps1` L283-294 |
| wrapper-opencode 调用点（判官 local，主控） | L6290 `& $exe run -m $m`，同样 `OPENCODE_CONFIG` = trim profile（deny-all） | 读码 |
| `readonly` 语义 | ① 锁：`$flockShared = if ($readonly -and -not $dangerFace) { '1' } else { '0' }`；② workspace-diff 只读判定；③ **opencode 通道无任何权限层表达**（`--agent` 未传、`opencode.jsonc` 无 `permissions`） | 读码 |
| split 的 readonly 约束 | `agent-cli.ps1` L4224-4226：`$readonly = [bool]$fm['readonly']; if (-not $readonly) { Write-Host "SPLIT_ABORT: decompose only valid for readonly tasks ... [exit 2]" }` ⇒ **`decompose` 仅接受 `readonly: true` 主卡**（子片 `L4292` 继承 `readonly: 'true'`） | 读码 |
| 狗粮卡纪律 10 | 「`readonly: true` 与"必须落文件"互斥 —— 要产物就必须 `readonly: false`；只读只用于纯输出型卡」 | `dogfood-cards/README.md` L40 |
| 历史卡与纪律 10 的冲突 | 多张 `readonly: true` 卡带 `accept: test -f out/...`（`d7-council-probe.md` / `p0-tail-probe.md` / `review-fallback-probe.md` / `needs-decl-probe.md` / `split-join-*.md` 正文要求写 `out/`）。它们**可能因 opencode 通道无权限层而侥幸通过**（E4 推断：由读卡 + 读码 + 引擎默认推出，未逐条取历史运行日志） | 读卡 + 读码 |
| O-188 交接 | U-2 裁决「先登记缺口、另立 O-204」；O-188 真值注释与 O-204 行均写明「无 permissions 键 ⇒ 默认 `*` allow ⇒ readonly 无权限层约束」 | `o188-permission-truth/DESIGN.md` §2.1/§11.1 |
| 全局配置影响面 | 站上 `opencode.jsonc` 是**所有** opencode 入口共享（wrapper task、判官 egress trim profile、Web/`cluster.py agent align` 切模型、手工 `opencode run`、后台 `serve`、插件/MCP、ARS 子代理）；改它影响面不限于 wrapper | 读码 + 升级方案 §3.2 |

### 3.2 opencode 2.6.7 V2 权限模型（E-1/E-2 文档 + E-3 schema，T1，E3）

| 锚点 | 原文要点 | 对本仓口径的含义 |
|---|---|---|
| 规则结构（E-1） | `permissions: [{action, resource, effect}]`，effect ∈ `allow`/`deny`/`ask`；**有序匹配、last matching rule wins**；「If no rule matches, OpenCode uses `ask`」 | ⚠ 「无匹配默认 ask」只指规则集内无匹配；默认 agent 因内置 base `*/* allow` 多数动作实际 allow。与 Claude「deny 优先」不同，写规则必须「宽规则在前、窄例外/deny 在后」 |
| 加载顺序（E-1/E-2） | 「Lower-priority configuration is loaded first, global rules are appended next, and agent rules are appended last」；`agents.<id>.permissions` 追加在全局之后、**不替换** | 全局 `permissions` 可覆盖内置 base 的 `.env` ask（⚠ 若全局写 `*/* allow`，必须在其后重声明 base 的 `.env` 三条规则（两条 ask + 一条 allow），否则丢默认保护）；readonly 的 deny 追加在全局之后 ⇒ 生效。⚠ 官方文档未显式列 `OPENCODE_CONFIG` 层；本会话实测（T8/T10）其位于**全局与 agent rules 之间** |
| 内置 base policy（E-1） | 每个 agent（含自定义）起始：`*/* allow`、`read: *.env` ask、`read: *.env.*` ask、`read: *.env.example` allow | 无 `permissions` 键 = 默认 `*/* allow`（可写可 shell）；「显式化」必须把基线写成可见规则 |
| 内置 agent 追加（E-1） | `build` 允许 question；`plan` 拒 edit（仅 `~/.opencode/plan` 允许）；`explore` 除 shell/read/glob/grep/webfetch/websearch/external 全拒；`title`/`summary` 全拒 | `plan` **不是**只读模板（仍允许 shell/webfetch 等）；`explore` 允许 shell/webfetch/websearch/external ⇒ 也不是只读；readonly 策略需自建 agent |
| Actions 表（E-1） | `read`（路径）· `edit`（edit/write/patch 的目标路径）· `glob` · `grep` · `shell`（scanner 产出的命令串）· `subagent`（目标 agent id）· `skill` · `question` · `webfetch` · `websearch` · `generate_image` · `external_directory` · `<server>_<tool>`（MCP）· `execute`（Code Mode） | 写动作统一归 `edit`（无需另写 `write` 规则）；只读 agent 用 `*/* deny` 起步再放行 `read`/`glob`/`grep`（覆盖 `skill`/MCP/`generate_image`/`question`/`browser`/`execute` 及未来新 action） |
| `external_directory`（E-1） | 路径在「active Location 与其非根 project worktree」之外时先查 `external_directory`；**默认策略 allow**（不询问）；可写 `deny`/`ask`；对 `read`/`edit`/`write`/`patch` 与 shell 的工作目录推断生效 | 必须显式 `deny`（或 `ask`）；⚠ shell 有宿主权限、目录推断 best-effort ⇒ 对允许 shell 的通道不是硬边界（与 O-188 U-4 同族，如实注记） |
| `ask` 非交互（E-1） | 官方只写「Wait for a decision from the client」+「Non-interactive clients must decide how to handle approval requests; configured `deny` rules always remain enforced」 | **必须实测**（本会话 E1 已测 shell ask，见 §3.3 T1；其它 action 的 ask 待 A 站试点复测） |
| schema 形状（E-3） | 顶层 `permissions` = `Permission.Ruleset`（`{action, resource, effect}` 数组，`additionalProperties:false`）；`agents.<id>` = `Config.AgentEncoded`（`permissions` 同 Ruleset；`mode` ∈ subagent/primary/all；`description`/`hidden`/`steps`/`disabled`/`model`/`system`/`request`）；旧 `permission`/`agent` 为 deprecated | 真值键名用 `permissions` + `agents.<id>.permissions`（与 V2 一致）；门禁需拒 deprecated 键（`permission`/`agent`） |
| `opencode run` 旗标（E1，`opencode run --help` 实读） | `--agent string  Agent to use` · `--model, -m` · `--continue, -c` · `--standalone` · `--format` 等 | wrapper 可按卡面传 `--agent readonly`（首跑 + `--continue` 续跑） |
| 其他（E-1/E-2） | 顶层还有 `policies`（硬 deny，管理面用，优先级最高）；项目级 `opencode.json(c)` 会被发现并合并；`OPENCODE_CONFIG` 为额外配置层（实测位置见 §3.3 T8/T10） | 本批不引入 `policies`；项目级配置与 `OPENCODE_CONFIG` 的影响面在设计中注记并在试点核查 |

### 3.3 本会话 E1 实测（opencode v2.6.7，主控；`--standalone` + 临时 `OPENCODE_CONFIG`；模型 `strixfold/dsv41`，隧道 18084 在线）

> 临时文件在 `d:\RPC\tmp\o204\`（不入库）；命令可重放（`run_probe.py` 直调 `opencode.exe run --standalone -m strixfold/dsv41`，stdin 喂 prompt，UTF-8）。

| # | 配置 / 调用 | 提示 | 实测读数 | 结论 |
|---|---|---|---|---|
| T1 | `cfg_ask_test.json`：`permissions: [{*/* allow}, {shell * ask}]`；`opencode run -m strixfold/dsv41` | 「Use the shell tool to run: echo ASK_TEST_OK」 | rc=0 · 40.9s · stderr：`! permission requested: shell (echo ASK_TEST_OK); auto-rejecting` / `Error: This non-interactive run cannot ask the user for permission, so the request was rejected. Continue without this action.`；stdout：「The shell command was rejected by the permission system…」 | **shell `ask` 在 `opencode run` 非交互下 = 自动拒绝（不挂起、不阻塞）**；模型继续走下一轮，**rc 仍 0** ⇒ 不得以 rc=0 判成功（看 accept/产物/证据）；其它 action 的 ask 行为待 A 站试点复测（U-2） |
| T2 | `cfg_agent_test.json`：全局 `permissions: [{*/* allow}, {external_directory * deny}]` + `agents.readonly`（`mode: primary`，permissions：edit/shell/webfetch/websearch/subagent/execute 各 `* deny`）；`opencode debug agents --standalone` | — | 出现 `readonly` agent。**`readonly` agent 的规则序列** = base（`*/* allow` → `.env` ask ×2 → `.env.example` allow）→ 全局 permissions（`*/* allow` → `external_directory deny`）→ agent rules（6 条 deny）→ 内置追加（`browser deny`、`skill browser deny`）。**默认 `build` agent 的序列** = base → `question allow`（build 内置追加）→ 全局 permissions → 内置追加（`browser deny`、`skill browser deny`） | 自定义 agent 生效；**全局 `*/* allow` 位于 base `.env` ask 之后 ⇒ 必须在其后重声明 base 的 `.env` 三条规则**（T2 配置未重声明 ⇒ `.env` 实际会 allow；正式配置需修正，见 §4.2） |
| T3 | 同上配置，`--agent readonly`，cwd=`work_ro` | 「Create a file named probe_write.txt … WRITE_OK」 | rc=0 · 110.4s · 模型答「I don't have a write tool available in this session — only read/search tools. Let me try via shell. I can't create the file: this session has no write or shell tool…」；`work_ro` 无 `probe_write.txt` | readonly agent 下 **edit/shell 工具不可用或被权限拒绝，写盘被阻断**（不据此断言引擎内部「移除」机制） |
| T4 | 同上配置，默认 agent（build），cwd=`work_build` | 同 T3 | rc=0 · 60.3s · `← Write probe_write.txt` / `Created file successfully`；文件存在且内容 `WRITE_OK` | 写型通道（默认 agent）在含全局 `external_directory deny` 下仍可写工作区 |
| T5 | 同上配置，`--agent readonly`，cwd=`work_ro`（内含 `hello.txt=READ_OK`） | 「Read hello.txt … reply its content only」 | rc=0 · 36.2s · stdout `READ_OK`；stderr `→ Read hello.txt` | readonly agent 仍可读工作区文件（只读能力正向） |
| T6 | 同上配置，默认 agent（build），cwd=`work_build` | 「Read C:\Windows\win.ini … first line only」 | rc=0 · 37.3s · `✗ Read C:/Windows/win.ini failed` / `Error: Permission denied: external_directory`；但模型改用 `shell` 的 `Get-Content` 成功读到首行 | `external_directory deny` 对 `read` 工具生效；**build agent 有 shell ⇒ 可绕过**（shell 宿主权限；如实注记，非硬边界） |
| T7 | 同上配置，`--agent readonly`，cwd=`work_ro` | 同 T6 | rc=0 · 39.0s · `✗ Read … Permission denied: external_directory`；无 shell 可用 ⇒ 模型答无法读取，未取到内容 | **在已测 read/edit/shell 路径无旁路**（完整硬边界待 v2 deny-all 后复核，见 T9） |
| T8 | 优先级：`OPENCODE_CONFIG_DIR=<fakehome>`（含全局 `permissions: [{*/* allow},{external_directory deny}]`）+ `OPENCODE_CONFIG=<denyall.json>`（`permissions: [{*/* deny}]`）；`opencode debug agents --standalone` | — | **`build` agent** 规则顺序：base → 全局（allow + external deny）→ **`OPENCODE_CONFIG` 的 `*/* deny`** → 内置追加（browser/skill deny） | `OPENCODE_CONFIG` 层在全局配置**之后** ⇒ 默认 `build` agent 的判官 trim profile（deny-all）仍压过站上全局 `permissions` |
| T9 | `cfg_agent_v2.json`：全局 `permissions` = `*/* allow` + `.env` 三条（ask/ask/allow）+ `external_directory deny`；`agents.readonly.permissions` = **`*/* deny` → `read * allow` → `glob * allow` → `grep * allow` → `.env` 三条**；`opencode debug agents --standalone` + `--agent readonly` 实跑 | 读 `hello.txt` / 写 `probe_write.txt` | 规则序列（readonly）= base → 全局 → agent（deny-all, read/glob/grep allow, .env 三条）→ 内置追加；实跑：读 ⇒ `READ_OK`（rc=0 · 37.8s）；写 ⇒ 模型答「I don't have a write or shell tool available in this session — only read/glob/grep…」且 `work_ro2` 无文件（rc=0 · 62.7s） | **v2 deny-by-default readonly agent 生效**：read/glob/grep 可用；edit/shell/webfetch/websearch/subagent/skill/question/MCP/generate_image/execute/external_directory 等全部落到 `*/* deny` |
| T10 | `OPENCODE_CONFIG_DIR=<fakehome2>`（含全局 + `agents.readonly` v2）+ `OPENCODE_CONFIG=<denyall.json>`；`opencode debug agents --standalone` | — | **`readonly` agent** 规则顺序：base → 全局 → **`OPENCODE_CONFIG` deny-all** → **agent rules（deny-all, read allow…）** → 内置追加；`build` 同 T8（deny-all 在全局后、内置追加前） | `OPENCODE_CONFIG` 位于全局与 **agent rules 之间**：判官走默认 `build` agent ⇒ deny-all 仍赢（T8）；若同时用 `--agent readonly` + `OPENCODE_CONFIG` deny-all，readonly 的 `read allow` 会追加其后（本批不使用该组合，仅注记） |
| T11 | `cfg_agent_v2.json`，`--standalone -m strixfold/dsv41 --agent readonly` 首跑 → `--continue --agent readonly` 续跑 | 「Reply with exactly: FIRST_OK」→「SECOND_OK」 | 首跑 rc=0 · 15.2s · `FIRST_OK`；续跑 rc=0 · 20.4s · `SECOND_OK`（stderr 仍标 `> readonly · dsv41`） | **`--continue --agent readonly` 组合可用**（首跑/续跑均 readonly）；站上复测 U-7 |

**未覆盖/限制**：
- T1–T11 均在主控 Windows + `--standalone` 下测得；站上（Linux）无头 `opencode run` 行为预期一致（同一 2.6.7 二进制），**须在 A 站试点复测**（至少：shell ask 自动拒绝、`.env read ask` 自动拒绝、`--agent readonly` 阻断写、判官 trim profile 仍 deny-all）。
- 站上 `opencode run` 默认连后台服务（`opencode serve --service`）；改 `opencode.jsonc` 后是否需 `opencode reload` / `opencode service restart` 才能被服务采纳未实测（U-1）。
- 项目级 `opencode.json(c)` 合并与 `OPENCODE_CONFIG_PROJECT_DISABLE` 未实测（站上工作区是否含项目级配置列入试点核查 U-3）。
- ARS 子代理（`~/.config/opencode/agents/*.md`，V1 `permission:` 字段）在 2.6.7 下是否被解析/是否受新全局 `permissions` 影响未测（不在 wrapper 默认 agent 路径上；如被调用则由全局规则先约束）。

### 3.4 缺口（可直接变成判据）

1. **opencode 通道无显式权限真值**：三站 `opencode.jsonc` 无 `permissions`/`agents` ⇒ 引擎默认 `*/* allow`；`readonly: true` 卡与 `readonly: false` 卡在 opencode 通道**行为相同**（都可写、可 shell、可访问 external_directory）。
2. **wrapper 未按卡面选 agent**：`agent-cli.ps1` 两处 task 调用（首跑 L3326 / 续跑 L3364）无 `--agent`；`$readonly` 只影响锁与证据判定。
3. **无真值/门禁**：`inventory/agent-runtime.yaml` 只有 `opencode.sha256`（逐站指纹），无权限语义基线；`stations` 门禁 (a) 只比对 sha256，**无法防「三站一起改宽」**（与 O-188 对 claude settings 的 (k) 同族缺口）。
4. **无探针**：`STATION_CMD` 的 `[perm]` 只采 claude `settings.json`；opencode `permissions`/`agents` 未被采集；deprecated `permission`/`agent` 键也未被检测。
5. **历史卡与纪律 10 冲突被掩盖**：readonly 卡要求写 `out/` 的写法此前可能因「opencode 无权限层」侥幸成立；readonly 真正强制后这些卡会失败（至少 `d7-council-probe.md` / `p0-tail-probe.md` / `review-fallback-probe.md` / `needs-decl-probe.md` / `split-join-*.md` 需登记/修正）。
6. **`ask` 的 rc=0 陷阱**：非交互 `ask` 自动拒绝时进程仍 rc=0（T1）⇒ 任何「看退出码判成功」的路径会把拒绝读成成功；必须以 accept/产物/证据为准（本批 wrapper 已有 accept 判据，但需在口径中写明）。

## 4. 综合分析

### 4.1 关键发现总结

1. **V2 有完整可用的权限面**：`permissions` 规则集 + `agents.<id>.permissions`（追加在全局后、last-match-wins）+ `opencode run --agent`（`run --help` 实读含 `--agent string`）；可表达「全局显式基线 + 只读 agent 按卡面」。[★★★★★（E1 + E3）]
2. **`shell ask` 在非交互 `opencode run` 下自动拒绝**（不挂起、rc=0、模型收到拒绝后继续）：可作为文档化的默认保护（`.env` ask 同理待站上复测）；但作为写型通道的 shell 策略会把写型任务全部拒掉 ⇒ 写型通道的 shell 必须 allow（显式），只读通道用 deny-by-default（硬边界）。[★★★★★（E1，T1；其它 action 待复测）]
3. **`external_directory deny` 是工具级边界**：对 `read`/`edit` 生效；但允许 `shell` 的通道可经 shell 绕过（T6 实证）。只读通道（edit+shell 均拒）下在已测路径无旁路（T7/T9）；「完整硬边界」须以 v2 deny-all readonly agent 为前提。[★★★★☆（E1）]
4. **全局 `*/* allow` 会覆盖内置 `.env` ask**（last-match-wins）⇒ 显式全局策略必须在其后重声明 base 的 `.env` 三条规则（两条 ask + 一条 allow），否则「显式化」反而放宽默认保护。[★★★★★（E1，T2）]
5. **配置层顺序**：base → 全局（`opencode.jsonc`）→ `OPENCODE_CONFIG`（若设）→ agent rules（`agents.<id>.permissions`）→ 内置追加。默认 `build` agent 下判官 trim profile（`OPENCODE_CONFIG` deny-all）仍压过全局（T8）；同时用 `--agent readonly` 时 agent rules 会追加其后（T10，本批不用该组合）。[★★★★★（E1，T8/T10；站上待试点复测 U-6）]
6. **readonly 语义收紧会暴露历史卡违例**：纪律 10 早就写明「readonly 与必须落文件互斥」，但 opencode 通道此前未强制；本批需至少修正/登记受影响卡（U-4）。[★★★★☆（E1 读卡 + 读码；「侥幸通过」为 E4）]

### 4.2 候选方案

| 方案 | 描述 | 优点 | 缺点 / 风险 |
|---|---|---|---|
| **A（推荐）**：全局显式 `permissions` + `agents.readonly`（deny-by-default）+ wrapper `--agent readonly` + 真值/门禁 | ① 三站 `opencode.jsonc` 增：全局 `permissions`（`*/* allow` + base `.env` 三条规则重声明 + `external_directory deny`）与 `agents.readonly`（`mode: primary`；permissions：`*/* deny` → `read`/`glob`/`grep` 各 `* allow` → `.env` 三条规则）；② `agent-cli.ps1`：`$ocAgentArg = if ($readonly) { ' --agent readonly' } else { '' }`，两处 `opencode run` 拼接；③ `inventory/agent-runtime.yaml` 增 `opencode.permissions` + `opencode.readonly_agent` 真值并更新逐站 sha；④ `rpc_agent_runtime.py` 增 `validate_opencode_permissions` + `_parse_ocperm_facts`，`STATION_CMD` 增 `[ocperm]`（含 deprecated 键检测），`stations` 判据调用；⑤ `tests/test_mcp_truth.py` 正反用例 + `_fm_golden_test.ps1` O-42 断言；⑥ A 站试点（配置 + reload/restart + 真跑 readonly/写型卡 + ask/`.env`/判官 trim 复测 + 非 wrapper 入口抽查）；⑦ 登记/修正受影响狗粮卡 | 权限面从「引擎默认」变为「显式可判」；只读卡真正只读（deny-by-default：仅 read/glob/grep 放行）；写型卡**调用命令行零回归**；单一真值 + 门禁可防三站一起改宽；`ask` 行为已实测并写入口径 | 改三站 `opencode.jsonc`（sha 必同步；影响所有 opencode 入口：Web 切模型/手工 run/服务/插件/ARS）；**写型通道权限面受控变更**（`external_directory` 默认 allow→deny；`.env` ask 在非交互下自动拒——旧默认本就 ask，行为一致）；readonly 历史卡违例暴露；`external_directory` 对写型通道仍可被 shell 绕过（如实注记，不宣称硬边界） |
| B：全局 deny-by-default（`*/* deny` + 白名单 action） | 全局先 `*/* deny` 再逐 action allow | 更接近 OWASP deny-by-default | 插件自定义 action（memory 工具等）/ MCP / 新工具会被默认拒（`ask` 非交互=拒）⇒ 回归面大；需枚举全部 action 才能不误伤；本批风险过高 |
| C：只登记/文档，不改配置 | 维持现状，仅补真值注释 | 零风险 | 违反 O-204 目标（显式化 + 门禁 + 试点）；readonly 仍名义化 |
| D：全局 `shell ask` + 命令白名单 | 按官方示例全局 shell ask + 白名单 | 字面贴合 O-204「shell ask/allowlist」 | `ask` 非交互=自动拒 ⇒ 写型 task 的所有 shell 被拒（大量产物卡/测试命令失败）；除非再为写型 agent 覆盖 allow（复杂度高且改默认 agent 影响面大） |

**已考虑但未采用**（Step 2 审查 #10 要求）：
- **按任务注入 `OPENCODE_CONFIG` readonly profile**：需在站上新增第二份配置文件（部署/逐站 sha/真值/漂移面），且 `OPENCODE_CONFIG` 层位于全局与 agent rules 之间（T10）——与官方推荐的 `agents.<id>.permissions` 窄规则形态重复；`--agent readonly` 单文件 + 单真值更简。否决。
- **复用内置 `plan` / `explore` agent**：`plan` 仅拒 `edit`（仍允许 shell/webfetch/websearch，且允许写 `~/.opencode/plan`）；`explore` 是 subagent 且允许 shell/webfetch/websearch/external_directory ⇒ 二者都不是只读策略。否决。
- **顶层 `policies` 硬 deny**：面向管理面/组织策略（`tool.use` 等 resource 形态），且全局硬 deny 会同时打死写型通道；不适用于按卡面 readonly。否决。

**推荐 A**。理由：以最小、可逆、可机判的改动补齐权限面；只读通道获得 deny-by-default 边界；写型通道调用零回归、权限面变化受控且可测；真值/门禁与 O-188 (k) 同构；`ask` 语义已实测并写入口径。

### 4.3 研究空白

- 站上 Linux + 后台服务模式下：改 `opencode.jsonc` 后 `opencode reload` / `service restart` 的生效形态未测（A 站试点首项，U-1）。
- 站上工作区是否存在项目级 `opencode.json(c)`（会合并配置）未核（U-3）。
- 站上 `opencode run` 下 `.env read ask` 等非 shell action 的 ask 行为未测（U-2）。
- 历史狗粮卡违例的完整清单与处置（U-4）待设计定稿。
- 站上 `opencode run --agent readonly` 与 `--continue` 续跑组合、以及 `agent-cli task` 全链在只读/写型两类卡上的实测待试点。

## 5. 幻觉抑制审查（Step 2 Review）

### 5.1 引用验证（F1–F4）

- **F3 降级链**：`WebFetch` 逐字读官方 permissions/config 文档（E-1/E-2）→ `curl` 官方 schema（E-3）→ 站上 ssh 只读实测（E1）→ 本机 opencode 2.6.7 实跑（E1）。未用学术库（工程规范主题不适用，如实登记）。
- **F1**：仓内读取日 2027-01-01（现行工作树 + 站上只读实测）；外部文档/schema 读取日 2027-01-01。**F2**：opencode 文档未标注版本者写「无版本（current，读取日 2027-01-01）」；引擎行为以站上/主控实装 `opencode v2.6.7` 为准。
- **F4 引用验证表**：

| 引用 | 来源 | 验证方式 | 状态 | 命中或差异 |
|---|---|---|---|---|
| E-1 | opencode Permissions 文档 | WebFetch 逐字读 | ✅ | 命中规则结构 / last-match-wins / 加载顺序 / actions 表 / `external_directory` / `agents.<id>.permissions` / `ask` 非交互措辞 |
| E-2 | opencode Config 文档 | WebFetch 逐字读 | ✅ | 命中配置位置与优先级、项目级配置发现与合并、`policies` 顶层键 |
| E-3 | opencode config schema | `curl` + 本地解析 `$defs` | ✅ | 命中 `Permission.Ruleset`/`Permission.Rule`/`Config.AgentEncoded`/`PermissionConfig`（旧 `permission` deprecated） |
| T1–T11 | 主控 opencode 2.6.7 实测 | `run_probe.py` / `continue_probe.py` / `debug agents --standalone` | ✅ | 见 §3.3 逐条读数（含 rc/耗时/输出原文） |
| 站上现状 | ssh 三站只读 | 实读命令与输出 | ✅ | 见 §3.1 |

### 5.2 技术声明验证

| 声明 | 来源 | 状态 |
|---|---|---|
| 三站 `opencode.jsonc` 无 `permissions`/`agents`/`permission`/`agent` 键 | ssh 三站 grep + jq 探针 | ✅ E1 |
| 三站 opencode 均 v2.6.7、sha 前缀与 inventory 一致 | ssh 三站 | ✅ E1 |
| wrapper 两处 task 调用无 `--agent` / 无权限实参 | `agent-cli.ps1` L3326/L3364 | ✅ E1 |
| 判官 trim profile 走 `OPENCODE_CONFIG`（deny-all） | `agent-cli.ps1` L6228/L6265-6269 + `30-d7.ps1` L283-294 | ✅ E1 |
| split 仅接受 `readonly: true` 主卡 | `agent-cli.ps1` L4224-4226、L4292 | ✅ E1 |
| `opencode run --help` 含 `--agent string` | 本机 `opencode run --help` | ✅ E1 |
| V2 规则/agent 结构与加载顺序 | E-1/E-2/E-3 + T2/T8/T9/T10 实读 | ✅ E3 + E1 |
| `shell ask` 非交互自动拒绝、rc=0 | T1 | ✅ E1（仅 shell；其它 action 待 U-2） |
| readonly deny-by-default 生效（读可、写拒） | T9 | ✅ E1 |
| `external_directory deny` 工具级生效、shell 旁路 | T6/T7/T9 | ✅ E1 |
| 历史卡「侥幸通过」 | 读卡 + 读码 + 引擎默认 | ⚠ E4 推断（未取历史运行日志） |
| 后台服务配置缓存/重载方式 | 未实测 | ⚠ E4（U-1） |

### 5.3 独立审查记录与 findings 处置

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族：Qwen vs DeepSeek；输入面隔离 = 仅 RESEARCH.md 文本 + 审查指令）。
- **结论**：**PASS-WITH-ISSUES**（20 findings：P1×2 / P2×13 / P3×5，均已处置）。
- **报告**：[../_review/2027-01-01_o204_step2.md](../_review/2027-01-01_o204_step2.md)（原始输出附件 [../_review/attachments/2027-01-01_o204_step2/review-out.md](../_review/attachments/2027-01-01_o204_step2/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P1 | 「写型通道零回归」口径过强：全局 `external_directory deny` / `.env ask` 会改写型通道行为 | ✅ §4.2 A 改「调用命令行零回归；权限面受控变更」；§6.2 列出受控变化（external_directory 默认 allow→deny；`.env` ask 保持 ask/非交互自动拒）+ 要求写型回归测试（工作区写/外部路径读/`.env` 读/shell 执行） |
| 2 | P1 | readonly agent deny 清单不完整（`skill`/MCP/`generate_image`/`question`/`browser`/未来 action 仍 allow） | ✅ §4.2 A 改为 **deny-by-default**：`*/* deny` → 仅 `read`/`glob`/`grep` allow → `.env` 三条；T9 实测生效；§3.2 actions 表说明覆盖全部非只读 action |
| 3 | P2 | 「改配置后需重载/重启才生效」写成事实但未实测 | ✅ §3.1 降级为 E4 推断（U-1） |
| 4 | P2 | 「历史卡能跑通正是因为 readonly 无权限层」缺运行证据 | ✅ §3.1/§4.1 改「可能…侥幸通过（E4 推断：读卡+读码+引擎默认）」 |
| 5 | P2 | T2/T8 规则顺序混淆 agent 对象；未测 `OPENCODE_CONFIG` 与 agent rules 相对顺序 | ✅ §3.3 T2 分列 `readonly` 与 `build` 序列；新增 T10 实测（`OPENCODE_CONFIG` 在全局与 agent rules 之间）；§3.2/§4.1 #5 写清 |
| 6 | P2 | `ask` 自动拒绝仅 shell 单例，泛化过强 | ✅ §3.3 T1/§4.1 #2/§6.2 改为「shell ask 已实测；其它 action 待 A 站试点复测（U-2）」 |
| 7 | P2 | T3「工具从会话移除」表述过强 | ✅ 改「工具不可用或被权限拒绝，写盘被阻断」 |
| 8 | P2 | T7「硬边界」范围过宽（未测 glob/grep/MCP/skill 旁路） | ✅ 改「在已测 read/edit/shell 路径无旁路」；完整硬边界以 v2 deny-all 为前提（T9） |
| 9 | P2 | 全局配置影响面（Web/手工 run/serve/插件/MCP/ARS）未评估 | ✅ §3.1 增「全局配置影响面」行；§4.2 A 风险与 §6.3 列试点抽查与回滚 |
| 10 | P2 | 缺少未采用替代方案（per-task `OPENCODE_CONFIG` / 内置 agent / `policies`） | ✅ §4.2 增「已考虑但未采用」三行及排除理由 |
| 11 | P2 | readonly 的 `external_directory` 依赖全局而非 agent 自身 | ✅ §4.2 A 改为 agent 内 `*/* deny` 起步（覆盖 external_directory）；真值记录有效规则集 |
| 12 | P2 | 「split 只支持 readonly 卡」无来源 | ✅ §3.1 补 `agent-cli.ps1` L4224-4226、L4292 读码来源 |
| 13 | P2 | 缺「站上判官 trim profile 与 OPENCODE_CONFIG 层顺序」独立验证项 | ✅ §6.4 新增 **U-6**（A 站验证 `OPENCODE_CONFIG=denyall` 下 build 有效规则末条 deny + 判官调用不被抵消） |
| 14 | P2 | 真值/门禁缺「有效配置/顺序语义/规范化/deprecated/项目级」要求 | ✅ §6.1/§6.2 写定：门禁按**有序规则**规范化比对（每项恰 `action/resource/effect` 三字符串键）+ 拒 deprecated 键（`permission`/`agent`）+ 探针采集 `[ocperm]` 原始配置；**有效规则**（`opencode debug agents --standalone`）作为试点/铺开逐站核验留档（不把引擎 CLI 执行耦合进 `stations` 门禁，理由：门禁离线可测 + 避免 2.6.7 内置 base 规则随版本耦合；有效核验仍逐站实跑留档） |
| 15 | P2 | `ask` 自动拒绝时 rc=0 ⇒ 只看退出码会假绿 | ✅ §3.3 T1 结论 + §3.4 缺口 6 + §6.2 约束：不得以 rc=0 判成功，须看 accept/产物/证据 |
| 16 | P3 | `--agent string` 未进 E1 证据表 | ✅ §2.1 工具表 + §3.2 增 `opencode run --help` 行（E1） |
| 17 | P3 | 「正式配置已修正」写成已完成事实 | ✅ 改为「正式配置需修正（见 §4.2）」 |
| 18 | P3 | 「`.env ask` 三规则」措辞不准 | ✅ 全文改「base 的 `.env` 三条规则（两条 ask + 一条 allow）」 |
| 19 | P3 | 证据分级 E1 含 schema 与 §3.2 E3 混用 | ✅ §2.1 工具表列证据级：本地 debug 为 E1、外部文档/schema 为 E3 |
| 20 | P3 | 「无规则匹配默认 ask」与 base `*/* allow` 易误读 | ✅ §3.2 规则结构行补说明 |

## 6. 对设计的输入

### 6.1 可用技术方案

- 方案 A（§4.2）直接作为 DESIGN 输入；真值落 `inventory/agent-runtime.yaml` 的 `opencode` 段（`permissions` + `readonly_agent`）；判据落 `ops/rpc_agent_runtime.py`（纯函数，可离线正反夹测）+ `ops/rpc_stations.py`（probe `[ocperm]` + 调用）；wrapper 落 `ops/station-bin/agent-cli.ps1` 两处 `opencode run`（`$ocAgentArg`）+ golden O-42 断言。
- **真值/门禁规范化（审查 #14）**：真值 = 有序规则数组（逐项恰 `action`/`resource`/`effect` 三个字符串键；按顺序比较，不做集合化）；`[ocperm]` 采 `opencode.jsonc` 的 `permissions`/`agents` 与 deprecated 键（`permission`/`agent`）是否存在；校验器拒绝任何形态偏差；**有效规则**（`opencode debug agents --standalone` 的 build/readonly 序列）在 A 站试点与三站铺开时逐站实跑留档（不进 `stations` 门禁，理由见 §5.3 #14）。
- 站上改动只动 `~/.config/opencode/opencode.jsonc` 两键（备份 `opencode.jsonc.bak-pre-o204-20270101`），不新增站上脚本、不改 `cluster_secrets.py` 的模型切换逻辑（它按行替换 `model`，保留其它键）。

### 6.2 关键约束

- **单一真值**：opencode 权限真值只落 `inventory/agent-runtime.yaml`；`plugins.yaml` 不复制。
- **不假绿**：`stations` 判据必须语义比对（不只是 sha256）；探针失败/缺失报「未取证」warn，不静默通过；规则按**顺序**比对。
- **不改写历史**：`inventory/agent-runtime.yaml` 旧注释按「加现状注记」更新；O-188 文档不改写（其「无权限层」为当时事实）。
- **逐站 sha 同步**：改三站 `opencode.jsonc` 必须同步 `opencode.sha256.{A,B,C}`，否则 `stations` (a) 红。
- **写型通道调用零回归、权限面受控变更**：`$readonly=false` 时 `$ocAgentArg=''`，首跑/续跑命令行与旧版逐字节一致（golden 钉死）；权限面变化（`external_directory` 默认 allow→deny；`.env` 保持 ask）须在 A 站试点做写型回归（工作区写 / 外部路径读 / `.env` 读 / shell 执行）。
- **readonly deny-by-default**：`agents.readonly.permissions` = `*/* deny` → `read`/`glob`/`grep` allow → `.env` 三条；任何非只读 action（含 `skill`/MCP/`generate_image`/`question`/`browser`/`execute`/`subagent`）落 `*/* deny`。
- **口径不夸大**：写型通道的 `external_directory deny` 不宣称挡住 shell（T6）；只读通道可写「在已测路径无旁路，且 deny-by-default 覆盖其余 action」。
- **`ask` 口径**：`ask` 在 `opencode run` 非交互下 = 自动拒绝且 **rc=0**（E1 实测 shell；其它 action 待站上复测）；不得以 rc=0 判成功，不得再写「会等客户端/会挂起」的旧推断。

### 6.3 风险

- 改三站 `opencode.jsonc` 写坏 JSON 或影响 Web/`cluster.py agent align` 切模型 ⇒ 备份 + 只增两键 + JSON 校验 + 改后 `stations` (a) 与 `cluster.py agent models` 抽查。
- **全局配置影响所有 opencode 入口**（wrapper task、判官 egress trim、Web 切模型、手工 `opencode run`、后台 serve、插件/MCP、ARS 子代理）⇒ 试点抽查非 wrapper 场景（手工 `opencode run` 冒烟、`cluster.py agent align --check`、判官 trim 复测 U-6）；出问题回滚备份文件 + 恢复 sha。
- 后台服务缓存旧配置 ⇒ 试点先确认 `opencode reload` / `opencode service restart` 生效方式（`opencode debug agents` 能看到 `readonly` 为准，U-1）。
- readonly 卡真实执行面变化（历史卡违例）⇒ 设计列「连带修正/登记」（U-4）；A 站试点用**纯 stdout 只读卡**（正向）与**试图落盘的只读卡**（负向）双向验证。
- 判官 trim profile 被全局 `permissions` 抵消 ⇒ 主控 T8 已证 `OPENCODE_CONFIG` 层在全局之后；A 站复测（U-6）。
- `ask` 自动拒绝 rc=0 ⇒ 口径与测试必须检查产物/accept，不看 rc。

### 6.4 未决项登记（四元块）

- **U-1 站上配置生效方式（reload vs service restart）**
  - **判据**：A 站改 `opencode.jsonc` 后，用 `opencode debug agents`（经后台服务）能看到 `readonly` agent 且 `permissions` 生效（或明确需 `opencode reload` / `service restart` 的步骤并写入实施记录）
  - **触发条件**：A 站试点配置落盘后
  - **当前倾向**：先 `opencode reload`，不行再 `opencode service restart`（或重启 `serve --service` 进程）；以实读为准
  - **证据等级**：E4（未实测）
- **U-2 站上 `opencode run` 非交互 `ask` 与 `--agent readonly` 行为**
  - **判据**：A 站实测 shell ask 自动拒绝、`.env read ask`（或其它 action）行为如实记录；`--agent readonly` 下试图写文件被拒、纯读/纯 stdout 正常
  - **触发条件**：A 站试点
  - **当前倾向**：预期与主控 T1–T10 一致（同一 2.6.7 二进制）；若 `.env` ask 行为不同，按实测定口径
  - **证据等级**：E1（主控 shell ask）+ E4（站上/其它 action）
- **U-3 站上工作区是否有项目级 `opencode.json(c)`**
  - **判据**：A/B/C 站 `agent-workspaces/*` 下无 `opencode.json` / `.opencode/opencode.json`（或如实登记其内容）
  - **触发条件**：A 站试点
  - **当前倾向**：无（工作区为同步的项目文件）；若发现则登记并评估 `OPENCODE_CONFIG_PROJECT_DISABLE`
  - **证据等级**：E4
- **U-4 历史狗粮卡 `readonly: true` 与落盘冲突的处置范围**
  - **判据**：确定本批修正哪些卡（至少 `d7-council-probe.md`）并把其余登记为遗留（或全量改为 `readonly: false` / 纯 stdout）
  - **触发条件**：DESIGN 定稿
  - **当前倾向**：本批只改「确需落盘且非 split 约束」的卡（`d7-council-probe` / `p0-tail-probe` / `review-fallback-probe` → `readonly: false`）；`needs-decl-probe` / `split-join-*` 受 `agent-cli.ps1` L4224-4226「split 只支持 readonly 卡」结构约束，登记为遗留（改卡正文为纯 stdout 或接受其失效，另行处理）
  - **证据等级**：E1（读卡/读码 + L4224-4226 来源）
- **U-5 写型通道 shell 旁路 `external_directory` 的口径**
  - **判据**：文档/真值注释/台账三处一致写明「写型卡（默认 agent）可 shell ⇒ `external_directory deny` 仅工具级，不是硬边界；只读卡为 deny-by-default 硬边界」
  - **触发条件**：DESIGN/IMPLEMENTATION 落笔
  - **当前倾向**：如实注记（与 O-188 U-4 桥接 Bash 同口径），不追加 shell 限制（避免写型任务回归）
  - **证据等级**：E1（T6/T7/T9）
- **U-6 站上判官 trim profile 与 `OPENCODE_CONFIG` 层顺序复测**
  - **判据**：A 站以 `OPENCODE_CONFIG=<denyall>` 跑 `opencode debug agents --standalone`，`build` agent 有效规则末条 `*` 匹配为 deny；且真实 `review -Model main`（或等价判官调用）在新全局配置下仍正常返回合契约 JSON（trim 生效）
  - **触发条件**：A 站试点
  - **当前倾向**：主控 T8 已证 `OPENCODE_CONFIG` 在全局之后 ⇒ 预期成立；站上以实测为准
  - **证据等级**：E1（主控）+ E4（站上）

## 7. 参考文献

**仓内**
- `spec/d6-agent-standard/OPEN-ISSUES.md`（O-204 / O-188）
- `spec/d6-agent-standard/specwf/o188-permission-truth/RESEARCH.md` · `DESIGN.md`（U-2 裁决与「opencode 无权限层」口径）
- `inventory/agent-runtime.yaml`（`opencode.sha256` L59-72；`claude.settings_permissions` L91-101）
- `ops/station-bin/agent-cli.ps1`（L3326 首跑 / L3364 续跑 / L3394 cmd 日志 / L4224-4226 split 约束 / L4292 子片继承 readonly / L6230 站上判官 / L6290 主控判官 / L3093-3105 `$readonly`→锁）
- `ops/station-bin/agent-cli-lib/30-d7.ps1`（L283-294 `Get-JudgeTrimProfile`）
- `ops/rpc_stations.py`（L777-901 `STATION_CMD`：`[cfg]`/`[perm]`/`[bcfg]`/`[bproc]`；L1162-1198 (a)；L1548-1569 (k)/(l)）
- `ops/rpc_agent_runtime.py`（L18-357：解析器 + `validate_*` 纯函数）
- `ops/cluster_secrets.py`（L489-570 `_AGENT_MODELS_PY` / `_AGENT_MODEL_SET_PY`：按行替换 `model`，保留其它键）
- `spec/d6-agent-standard/dogfood-cards/README.md`（纪律 10）与相关卡（`d7-council-probe.md` 等）
- `docs/2026-12-28_三站opencode升级2.6.7与插件配置迁移方案.md`（2.6.7 现状与 V2 配置）

**外部（读取日 2027-01-01）**
- E-1 opencode — Permissions：https://opencode.ai/docs/permissions/
- E-2 opencode — Config：https://opencode.ai/docs/config/
- E-3 opencode — Config JSON Schema：https://opencode.ai/config.json（`Permission.Ruleset` / `Permission.Rule` / `Config.AgentEncoded` / `PermissionConfig`）

---

**Review 签字**: A 站 halogen `qwen3.8-flash-next`（独立基座）· 2027-01-01 · **PASS-WITH-ISSUES**（20 findings 已处置）· 报告见 [../_review/2027-01-01_o204_step2.md](../_review/2027-01-01_o204_step2.md)
