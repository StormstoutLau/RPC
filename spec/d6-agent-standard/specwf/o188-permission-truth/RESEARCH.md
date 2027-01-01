# 调研：O-188 权限面真值（分通道口径与外部锚点）

---
id: o188-permission-truth-RESEARCH
type: design
version: 1.1
status: verified
date: 2027-01-01
depends: [d6-agent-standard-OPEN-ISSUES, ADR-0015, ADR-0019]
upstream: null
---

> **Feature**: O-188 · 权限面真值 —— 分通道口径（bridge / wrapper-claude / wrapper-opencode / interactive-terminal）
> **创建日期**: 2027-01-01
> **状态**: verified（已验证）
> **Spec 步骤**: Step 1–2（调研 + Review）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）

---

## 1. 调研目标

**核心问题**:
1. O-188 原文（2026-11-02）说「权限面零真值、建议 `inventory/plugins.yaml` 增第四维」——**2027-01-01 的实际状态**是什么，还缺哪一块？
2. 站上**四条执行通道**（飞书桥接 / wrapper-claude / wrapper-opencode / 交互终端）的期望权限值应如何分通道定义（「桥接明示只读或明示可写、wrapper 产物卡期望可写」的完整版）？
3. 外部官方文档与社区案例对「权限真值 / 分通道口径 / 运行态 vs 配置态」有哪些可引用的锚点，能支撑/反驳哪些结论？

## 2. 调研方法

### 2.1 使用的工具

| 工具 | 用途 | 查询 / 对象 |
|---|---|---|
| `WebSearch`（内置） | 官方文档与外部案例检索 | Claude Code permissions / permission modes / CLI allowedTools / opencode permissions / Codex approval+sandbox / Kubernetes spec-status / systemd daemon-reload / OWASP deny by default |
| `WebFetch`（内置） | 抓取官方文档原文（逐字读） | `code.claude.com/docs/en/settings-reference` · `.../permission-modes` · `.../agent-sdk/permissions` · `.../cli-reference` · `opencode.ai/docs/permissions/` |
| 站上只读实测（ssh） | E1 现状取证 | 三站 `~/.claude/settings.json` 权限面（经 `stations` 门禁）· B 站 `~/.cc-connect/config.toml` `[projects.agent.options]` · `rpc-bridge` 状态与 cc-connect 进程 · 三站 `opencode.jsonc` 的 `permission` 键 · A 站 `:8080/v1/models` |
| 门禁实跑 | E1 对账 | `py ops/rpc_check.py --only stations`（perm3 / bridge1） |
| 仓内读码 | 真值表 / 判据 / 实参 | `inventory/agent-runtime.yaml` · `ops/rpc_stations.py` · `ops/station-bin/agent-cli.ps1` |

**证据分级**（按 SPEC-WORKFLOW-POINTER §4）：**E1** 本会话实测/可重放命令（含本会话读码与门禁实跑）· **E2** 本仓留档实测 · **E3** 外部官方文档/标准 · **E4** 推断 · **E5** 未验证（不入结论）。外部来源另按 T1–T4 分层（T1 官方文档/源码；T2 二手权威；T3 社区；T4 转述）。

### 2.2 调研范围

- **时间范围**：外部文档读取日 2027-01-01（版本以当日在线页为准，未标注者如实写「无版本」）；仓内为 2027-01-01 现行工作树。
- **领域**：Claude Code 权限模型（settings / 模式 / CLI 旗标）· opencode V2 权限规则 · Codex CLI 审批×沙箱 · 配置漂移（期望态 vs 实际态）· 访问控制基线。
- **排除**：主控站（非三站）claude/cc-switch 权限面（不在 O-188 射程）；容器/VM 物理隔离（属 D7-P3-1 射程）；未对学术库（paper-search）检索（本主题为工程规范，官方文档覆盖足够，如实登记）。

## 3. 调研发现

### 3.1 O-188 原文 vs 现状（落点已变，E1）

| 项 | O-188 原文（2026-11-02） | 现状（2027-01-01，E1） |
|---|---|---|
| 真值落点 | 建议 `plugins.yaml` 增第四维 `permissions` | 已在 **`inventory/agent-runtime.yaml`**：`claude.settings_permissions` + `bridge`（2026-11-04 起） |
| 采集 | `plugin-probe` 增采集点 | `stations` (k)/(l) 直接探站（`ops/rpc_stations.py`），无需 `plugin-probe` |
| 判据 | 以运行中 argv 复算 | (l) **有会话时**用 claude 子进程 argv 复核 `--allowedTools` 与 `--permission-mode`；空闲时如实报「未取证」 |
| 桥接 mode/work_dir | 缺真值 | 已入 `bridge`（`work_dir` / `mode` / 两套白名单 / MCP deny 覆盖判据） |
| 期望值分通道 | 待定 | **仍未系统化**（桥接可写已由基线隐含；wrapper / opencode / 交互终端未写口径） |

⇒ `inventory/plugins.yaml` 的「版本/插件集合/技能三维」陈述已过期；**不建议把同一事实再抄进 `plugins.yaml`**（同一事实两处表达 = 本仓头号坏味道），只补交叉引用即可。

### 3.2 四条通道的现状权限面（E1，2027-01-01）

| 通道 | 入口/命令 | 现状配置（真值，E1） | 生效语义（外部官方 E3） | 缺口 |
|---|---|---|---|---|
| **飞书桥接**（B） | `rpc-bridge` → `cc-connect` → `claude -p` | `~/.cc-connect/config.toml` `[projects.agent.options]`：`work_dir=/home/scott-lau/work`；`mode=dontAsk`；`allowed=[Read,Grep,Glob,Bash,Write,Edit]`；`disallowed=[WebSearch,WebFetch,mcp__fetch,mcp__paper-search]`（ssh 实读见 §3.2 明细） | `dontAsk`：需弹窗即拒；工作目录内读 + 只读 Bash 仍自动跑；allow 内工具自动跑；`--allowedTools` 只加白（限制可用工具须 `--tools`）；排除须 `--disallowedTools`/deny | ① `rpc-bridge` 当前 **inactive**、argv 未取证；② argv 复核未含 `--disallowedTools`；③ 「inactive」与「空闲」门禁未区分；④ **Bash 可执行网络/外部路径访问，硬边界未覆盖**（deny 只覆盖 WebSearch/WebFetch/mcp__*；`work_dir` 是工作目录不是 fs 沙箱） |
| **wrapper-claude**（三站 `agent-cli task/review/judge`） | `claude -p --model … [--permission-mode acceptEdits]` | 写型卡：`--permission-mode acceptEdits`；`readonly:true` 卡：**不传模式**（`agent-cli.ps1` L4864-4868）；settings `allow` 4 项全局生效（`agent-runtime.yaml` L86-93 + `stations` 读数） | `acceptEdits`：读/改文件/常见文件命令自动跑；`-p` 默认 Manual：需审批即拒，仅 allow 规则与只读动作放行 | ① 无「实参 ↔ 卡面 `readonly`」的**运行态**真值判据（O-42 golden 已有静态段）；② settings 的 `WebFetch`/`mcp__*` 对 readonly 卡同样放行（现状语义，是否收窄未裁）；③ readonly 卡依赖 `-p` 默认 Manual，未显式传 `--permission-mode default`（U-5） |
| **wrapper-opencode**（`agent-cli task` 默认 `cli=opencode`） | `opencode run -m …`（无权限实参，`agent-cli.ps1` L3326） | 三站 `opencode.jsonc` **无 `permission`/`permissions` 键**（grep 0 命中） | opencode V2 默认 base policy：`*/* allow`，仅 `.env`/`.env.*` ask、`.env.example` allow；`external_directory` 默认不询问 | **权限面零真值**：wrapper 的 `readonly` 在 opencode 通道无权限层表达（引擎默认可写）；`ask` 规则在非交互下的行为未实测（E4 推断） |
| **交互终端**（人 `ssh` + `claude`/`opencode`） | 用户自带会话 | `defaultMode` **未声明**（null）（`stations` 读数） | （外部语义，非站上实测）终端内置默认随版本漂移（v2.1.283+ 为 `auto`；旧版 Manual）；`-p`/SDK 默认 `default` | 不声明 = 期望值不可判（升级即变）；建议显式 `defaultMode`（U-3） |

**E1 实读明细（可重放）**：
- 三站 `settings.json` 权限面：`stations` 报「A/B/C 站 settings permissions 与基线一致（allow 4 项 · deny 0 · defaultMode 未声明）」；基线见 `inventory/agent-runtime.yaml` L86-93（`allow`: `WebFetch` + `mcp__fetch__fetch` + `mcp__paper-search` + `mcp__MCP_DOCKER`）。
- B 站桥接：`stations` 报「B 站桥接空闲（无 claude 子进程）—— 仅按 config 对账，runtime argv 未取证」「B 站桥接权限面与基线一致（work_dir/mode/白名单 + MCP 策略 deny）」；`systemctl is-active rpc-bridge` = `inactive`；`pgrep cc-connect` 无结果。
- B 站桥接配置实读（ssh）：`sed -n '/\[projects.agent.options\]/,/^\[/p' /home/scott-lau/.cc-connect/config.toml` ⇒
  `work_dir = "/home/scott-lau/work"` · `mode = "dontAsk"` · `allowed_tools = ["Read", "Grep", "Glob", "Bash", "Write", "Edit"]` · `disallowed_tools = ["WebSearch", "WebFetch", "mcp__fetch", "mcp__paper-search"]`。
- 三站 `opencode.jsonc` 对 `permission`（不分大小写）grep 计数均 0。
- `agent-cli.ps1` L4864-4868：`$pmArg = if ($readonly) { '' } else { ' --permission-mode acceptEdits' }`；L3326：`opencode run -m "$id"` 无权限参数。
- A 站 `:8080/v1/models` ⇒ `halogen-qwen3.8-flash-next`（262144 ctx）。

### 3.3 具体缺口（可直接变成判据）

1. **桥接运行态**：`stations` (l) 只核 argv 的 `--allowedTools` 与 `--permission-mode`（`rpc_stations.py` L1352/L1362），**未核 `--disallowedTools`**；且 unit `inactive` 与「active 但无子进程」都报同一句「空闲」（L1366/L1368）。
2. **桥接当前 inactive**（E1）：`rpc-bridge` 未运行 ⇒ 仅 config 对账，无 argv 证据（不能报「argv 已复核」）。
3. **桥接 Bash 边界缺口（Step 2 审查 P1 补录）**：`allowed` 含 `Bash`，而 `disallowed` 只覆盖 `WebSearch`/`WebFetch`/`mcp__*` ⇒ **Bash 可执行网络命令（curl 等）与访问 `work_dir` 外路径**；`work_dir` 是启动/工作目录而非文件系统沙箱（官方 E-1：`Edit(//path/**)` 类 deny 只挡文件工具，脚本自己打开文件仍可写；需 Bash sandboxing/`denyWrite` 或命令级 deny）。⇒ 「禁出网 / 工作目录限域」不能写成已成立的硬边界。
4. **wrapper-claude**：`readonly` ↔ `--permission-mode` 的对应目前只由 `agent-cli.ps1` 代码 + O-42 golden 静态钉；`stations` 侧无运行态核对（一次性 `-p` 会话不留 argv）；readonly 卡现状依赖 `-p` 默认 Manual，未显式传 `--permission-mode default`。
5. **wrapper-opencode**：无 `permissions` 真值，且默认 `*` allow（含 edit/shell）与 `readonly:true` 卡面语义不一致；`ask` 规则非交互行为未实测（E4）。
6. **`defaultMode: null`**：真值表把「未声明」记为 null 并判 PASS，但未说明是「有意不声明」还是「缺口」；官方内置默认存在版本漂移风险。

### 3.4 外部锚点（E3；均 2027-01-01 实读/检索）

#### 3.4.1 Claude Code 权限模型（T1 官方，E-1..E-4）

| 锚点 | 原文要点 | 对本仓口径的含义 |
|---|---|---|
| 评估顺序（E-1，Agent SDK 页） | hooks → **deny 规则** → ask 规则 → 权限模式 → allow 规则 → `canUseTool`；deny 来自 `disallowed_tools` 或 settings 文件；**任何模式（含 `bypassPermissions`）都拦** | 「明示只读/可写」不能只看模式；**deny 才是硬边界**。CLI `-p` 的同规则模型由 E-2/E-4 交叉印证（E-1 为 SDK 页，不单独外推到 CLI） |
| `--allowedTools` 语义（E-1/E-4） | E-4 CLI reference 原文：「Tools that execute without prompting for permission… **To restrict which tools are available, use `--tools` instead.**」；E-1：未列出的工具仍可用，需审批的落到权限模式 | `agent-runtime.yaml` 注释（「`--allowedTools` 只加白、不排除」）与官方一致；**要限制可用工具须 `--tools` 或 `--disallowedTools`/deny** ⇒ 桥接必须核 `disallowed_tools`/`--disallowedTools`，若要求「只读」还须 `--tools` 或 deny 命令级规则 |
| `--disallowedTools` 语义（E-4 逐字） | 「Deny rules. A bare tool name removes the matching tools from Claude's context: `"Edit"` removes Edit, `"*"` removes every tool, and `"mcp__*"` removes every MCP tool. A scoped rule such as `Bash(rm *)` leaves the tool available and denies only calls that match as written.」 | 桥接的 `disallowed_tools=[WebSearch,WebFetch,mcp__fetch,mcp__paper-search]` 只移除这些工具；**对 Bash 内网络/路径无约束**（scoped rule 也须按 as written 匹配）；若要限 Bash 须写命令级 deny（如 `Bash(curl *)`）或启 Bash sandboxing |
| 模式语义（E-2） | `default`（Manual）：仅工作目录内读 + 子代理等；`acceptEdits`：读 + 文件编辑 + 常见文件命令；`dontAsk`：预批准工具 + 工作目录内读，**凡需弹窗一律拒**（官方定位 Locked-down CI and scripts）；`bypassPermissions`：几乎全放（仅隔离容器/VM 用） | 桥接 `dontAsk` = 「无人工应答」的正确档；但**不能**把 `dontAsk` 说成「只读」——它是「预批准 + 隐式读 + 其余拒」 |
| `-p`/SDK 默认（E-2） | 未传权限模式时 `claude -p`/SDK 默认 **Manual**（`default`）；需审批的调用被拒，除非 allow 规则/hook/`canUseTool`/`--permission-prompt-tool` 放行 | wrapper `readonly:true` 卡不传模式 = 落 Manual（只读面成立）；但建议显式传 `--permission-mode default` 钉住（U-5） |
| 默认模式优先级/漂移（E-2） | `--permission-mode` 旗标 > settings `permissions.defaultMode` > 内置默认；内置默认按运行方式与版本而变（**终端 v2.1.283+ 为 `auto`；旧版 Manual；`-p`/SDK 为 `default`**）；项目 `.claude/settings.json` 不能设 `auto`/`bypassPermissions` | **不声明 `defaultMode` = 把期望值交给版本** ⇒ 真值要么显式写、要么明确标「走版本默认（可漂移）」 |
| settings 权限键（E-3） | `permissions.allow` / `ask` / `deny` / `defaultMode` / `additionalDirectories` / `disableBypassPermissionsMode` / `denyInsteadOfPrompting`；作用域 User/Project/Local/Managed | (k) 目前只认 `allow`/`deny`/`defaultMode` 三键且多余键会红——**有意严格**；若将来要写 `ask`/`additionalDirectories` 需同步扩展白名单 |
| 其它可考虑档（E-4） | `--tools`（限制可用工具集）· `--restricted`（移除 WebFetch 与执行命令/代码的内置工具，文件工具限工作目录）· hooks/`PreToolUse`（可硬拒） | 桥接若要真「只读/禁出网」，候选替代方案 = `--tools` / 命令级 deny / Bash sandboxing / `--restricted`（会移除 Bash 等，需评估业务可用性）；本轮未纳入，登记 U-4 |

#### 3.4.2 opencode 权限模型（T1 官方 V2，E-5；对应站上 2.6.7）

| 锚点 | 原文要点 | 对本仓口径的含义 |
|---|---|---|
| 规则结构 | V2 `permissions: [{action, resource, effect}]`，effect ∈ `allow`/`deny`/`ask`；**有序匹配、last matching rule wins**（宽规则在前、窄例外在后） | 与 Claude「deny 优先」**不同**；同一句「只读」在两引擎写法不同，真值必须按引擎分口径 |
| 默认策略 | 所有 agent 起始 base policy：`*/* allow`，`.env`/`.env.*` ask，`.env.example` allow；`external_directory` 默认**无**询问规则 ⇒ 目录外读写不弹窗 | **无 `permissions` 键 ≠ 只读**；当前 opencode wrapper 通道实际是可写可 shell 的默认档 |
| 子 agent | `agents.<id>.permissions` 追加在全局规则之后，不替换；自定义 subagent 用**自己的**权限而非父集子集 | 若按卡面 `readonly` 分档，最贴近官方形态的是「readonly 卡走只读 agent/策略」，而非仅靠全局规则 |
| V1/V2 差异 | V1 用 `permission`/`bash`/`task`；V2 用 `permissions`/`shell`/`subagent` | 站上已是 2.6.7（V2），真值键名必须用 `permissions`（与 O-188 原文写法一致） |
| `ask` 非交互行为 | 官方文档只写「Wait for a decision from the client」，未明示 `opencode run` 非交互下是阻塞/超时/拒绝 | **未实测（E4）**：不得写成既定语义；列入 U-2 实测项 |

#### 3.4.3 其它 coding agent / 安全基线（E-9..E-12）

| 锚点 | 要点 | 对本仓口径的含义 |
|---|---|---|
| Codex CLI（E-12，二手，T3/T4） | 把**沙箱能力**（sandbox：技术上能做什么）与**审批策略**（approval：何时问人）拆成两轴，如 `--sandbox workspace-write --ask-for-approval on-request` | 口径建议把「能力上限」与「审批语义」分列：桥接/终端是交互通道（需审批语义），wrapper 是非交互通道（审批=拒） |
| OWASP（E-9/E-10，T1） | **Deny by Default**：默认拒绝，除非显式允许；不能依赖「没匹配到规则就放行」 | 支持「每通道显式写期望值」；默认 `allow *`（opencode 默认）应视为**需显式登记的例外**，不是安全基线 |
| 最小权限（E-11，T3 讲义） | 每个程序/用户只拿完成工作所需的最小权限集（Saltzer & Schroeder 1975） | 支持 readonly 卡/审稿判官通道只读、桥接按用途显式开写 |

#### 3.4.4 期望态 vs 实际态（E-6..E-8）

| 锚点 | 要点 | 对本仓口径的含义 |
|---|---|---|
| Kubernetes `spec`/`status`（E-6，T1） | `spec` = 期望状态，`status` = 当前实际状态；控制面持续把实际状态拉向期望状态 | 真值表 = `spec`，站上运行态 = `status`；门禁职责是**对账并报漂移**，不是假设改完文件就生效 |
| systemd 单元变更（E-7/E-8，T1） | 改 unit 文件后 `daemon-reload` 只重载单元配置（「可能不会立即生效」）；**磁盘文件、已加载单元配置、运行中进程**三层可彼此不一致；启动参数变更须重启进程才生效 | 支持 O-188 原文「**配置改了但进程未重启时 argv 才是事实**」；也说明「unit inactive 时只能核磁盘配置，不能报 argv 已核」 |

#### 3.4.5 锚点 → 结论映射

| 锚点 | 落到哪条结论 |
|---|---|
| Claude 评估顺序 + `--allowedTools` 只加白 / `--tools` 限制（E-1/E-4） | §4.2 桥接口径「显式 deny 必须覆盖 settings 放行；Bash 网络/路径不在现有硬边界内」；§6.2 (l) 增 argv `--disallowedTools` 复核 |
| Claude `dontAsk` 语义（E-2） | §4.2 桥接口径：`dontAsk` ≠ 只读；隐式读/只读 Bash 属预期 |
| Claude `-p` 默认 Manual（E-2） | §4.2 wrapper-claude：`readonly:true` 不传模式即只读面；建议显式 `--permission-mode default`（U-5） |
| Claude `defaultMode` 漂移（E-2） | §6.4 U-3：交互终端建议显式 `defaultMode` |
| opencode last-match-wins + 默认 `*` allow（E-5） | §4.2 wrapper-opencode：当前无真值、默认非只读；§6.4 U-2 |
| Codex sandbox×approval 两轴（E-12） | §4.2 矩阵把「能力」与「审批」分列 |
| OWASP deny-by-default / 最小权限（E-9..E-11） | §4.2 每通道显式期望值；不接受「未声明 = 默认放行」 |
| K8s spec/status + systemd 三层（E-6..E-8） | §6.2 判据：argv 优先、inactive 单列、不假绿 |

## 4. 综合分析

### 4.1 关键发现总结

1. **落点已变**：真值已在 `inventory/agent-runtime.yaml`（`claude.settings_permissions` + `bridge`）并由 `stations` (k)/(l) 对账；O-188 原文「往 `plugins.yaml` 加第四维」已过期，不应双写。 [置信度 ★★★★★（E1）]
2. **桥接口径 = 明示可写 + `dontAsk` + 显式 deny WebSearch/WebFetch/MCP + `work_dir` 工作目录**（与 2026-11-02 乙案及现行基线一致；`--allowedTools` 只加白 ⇒ deny 覆盖必须核）。**但 Bash 网络/外部路径不在现有硬边界内**（deny 未覆盖 Bash；`work_dir` 非 fs 沙箱），需按 U-4 另裁/补强。 [★★★★☆（E1 + E-1/E-2/E-4）]
3. **wrapper-claude = 按卡面 `readonly` 分档**：写型 `acceptEdits`；readonly 不传模式（`-p` 默认 Manual）；建议显式 `--permission-mode default` 钉住（U-5）。 [★★★★★（E1 + E-2）]
4. **wrapper-opencode 当前无真值**（三站无 `permissions` 键；引擎默认 `*` allow），与 `readonly:true` 卡面语义不一致；需裁定「补显式」或「登记缺口」。 [★★★★★（E1 + E-5）]
5. **`defaultMode: null` 属可漂移缺口**：官方内置默认按运行方式/版本而变（终端 v2.1.283+ 为 `auto`，`-p`/SDK 为 `default`）⇒ 建议显式写 `"default"` 或明确记录「接受版本默认」。 [★★★★☆（E1 + E-2）]

### 4.2 候选方案（分通道口径矩阵）

> 原则：**每通道一行、期望值显式写死、真值只落 `inventory/agent-runtime.yaml` 一处**（`plugins.yaml` 只加指向注释，不复制）。「能力上限」与「审批语义」分列（E-12 两轴）。

| 通道 | 能力期望（能否写/出网） | 审批语义 | 硬边界（deny） | 判据 |
|---|---|---|---|---|
| **bridge**（飞书，B） | **明示可写 + 可 shell**（`Write`/`Edit`/`Bash` 在 allow）；工作目录设为 `/home/scott-lau/work`（**启动目录，非 fs 沙箱**）；**网络/外部路径未硬禁（现状缺口 U-4）** | `dontAsk`（需弹窗即拒；工作目录内读 + 只读 Bash 隐式允许） | `WebSearch`/`WebFetch`/`mcp__fetch`/`mcp__paper-search`（`--disallowedTools` 移除工具）；并**必须覆盖** settings `allow` 里本站在用的 `mcp__*`；**Bash 不在 deny 内** ⇒ 若要禁网络/外部路径需命令级 deny（如 `Bash(curl *)`）/Bash sandboxing/`--tools`/`--restricted`（候选，U-4） | (l) config 对账（已有）＋ argv 核 `--allowedTools`/`--permission-mode`/`--disallowedTools`；inactive 单报；Bash 边界按 U-4 裁定后补判据 |
| **wrapper-claude**（task/review/judge） | 按卡面 `readonly`：**写型卡可写**（`acceptEdits`）；**readonly 卡只读**（现状不传模式 ⇒ Manual；建议显式 `--permission-mode default`，U-5） | 非交互：需审批即拒（`-p` 默认 Manual；写型卡 `acceptEdits` 自动批准文件编辑） | settings `allow` 4 项（`WebFetch` + 3 个 `mcp__*`）对两种卡都生效——**现状语义**；若要求 readonly 卡禁出网/MCP，须另裁 | (m) 实参 ↔ 卡面 `readonly` 一致性（扩 O-42 golden）；settings permissions (k) 已有 |
| **wrapper-opencode**（默认 CLI） | **现状：无显式约束（引擎默认 `*` allow，可写可 shell）**；期望值待裁（U-2） | 非交互（`opencode run` 无审批人；`ask` 规则非交互行为**未实测 — E4**） | 现无 deny；若补：`edit`/`write` 按卡面或全局策略 + `shell` ask/allowlist + `external_directory` deny/ask | 待裁后补：opencode `permissions` 真值比（或登记「接受默认」为已知缺口） |
| **interactive-terminal**（人用） | 用户自带会话（不由 wrapper 管） | 由 `defaultMode` 决定；当前 **null**（走版本内置默认，存在漂移风险） | 继承 settings `allow`/`deny` | 建议显式 `defaultMode: "default"`（Manual）入 (k) 真值；或明确接受「null=版本默认」并记录风险（U-3） |

**对 O-188 原文两问的直接回答**：
- 「桥接明示只读或明示可写？」⇒ **明示可写**（2026-11-02 排查后已按乙案落 Write/Edit；口径只是把它写成期望值并用 deny 划边界；**Bash 网络/路径边界另见 U-4**）。
- 「wrapper 产物卡期望可写？」⇒ **是**（`readonly=false` ⇒ `acceptEdits`）；同时明确 **`readonly=true` ⇒ Manual 只读**（建议显式 `--permission-mode default`），且 opencode 通道尚未有对应约束（U-2）。

### 4.3 研究空白

- 桥接 `inactive` 期间 argv 格式（`--disallowedTools` 实际分隔形态）未实测。
- opencode `permissions` 对现有 `agent-cli task`（stdin 管道 / `--model` / 2.6.7）的行为影响未实测；`ask` 规则非交互行为未实测。
- 桥接 Bash 边界可选方案（命令级 deny / Bash sandboxing / `--tools` / `--restricted`）的业务影响未评估（U-4）。
- 主控站（非三站）claude/cc-switch 权限面不在射程。
- 未检索学术库（工程规范主题，官方文档足够；如实登记）。

## 5. 幻觉抑制审查（Step 2 Review）

### 5.1 引用验证（F1–F4）

**F3 降级链（三段式）**：`WebSearch`（成功，命中官方文档与二手案例）→ `WebFetch`（逐字读 E-1..E-5 原文，含 CLI reference）→ 未用 `mcp_paper-search`/`mcp_english-search`（本主题不适用学术库，如实写「未取证」，不据此下结论）。

**F1**：仓内读取日 2027-01-01（现行工作树 + 站上只读实测）；外部读取日 2027-01-01。**F2**：外部页面未标注版本者写「无版本（current，读取日 2027-01-01）」；Claude Code 行为按页面明示的版本条件（如 v2.1.283+）记录。

**F4 引用验证表**：

| 引用 | ID/链接（§7） | 验证方式 | 状态 | 命中或差异 |
|---|---|---|---|---|
| E-1 | Claude Code Configure permissions（Agent SDK 页） | WebFetch 逐字读原文 | ✅ | 命中评估顺序 / deny 任何模式 / allowedTools 只加白；**为 SDK 页**，CLI 结论以 E-2/E-4 交叉印证 |
| E-2 | Claude Code Choose a permission mode | WebFetch 逐字读原文 | ✅ | 命中模式表 / `dontAsk` / `-p` 默认 Manual / 内置默认漂移（终端 v2.1.283+ auto） |
| E-3 | Claude Code All settings | WebFetch 逐字读原文 | ✅ | 命中 `permissions.allow/ask/deny/defaultMode/additionalDirectories` 等键与作用域 |
| E-4 | Claude Code CLI reference | WebFetch 逐字读原文 | ✅ | 命中 `--allowedTools`（只加白；限制可用工具用 `--tools`）/ `--disallowedTools`（裸名移除工具、`mcp__*`）/ `--permission-mode` / `--restricted` |
| E-5 | opencode Permissions | WebFetch 逐字读原文 | ✅ | 命中 V2 `permissions` 有序规则 last-match-wins / 默认 base policy / `external_directory` |
| E-6 | Kubernetes Objects（spec/status） | WebSearch 摘要（官方域） | ✅（摘要级） | 命中期望状态 vs 当前状态持续对账 |
| E-7 | systemd `systemctl` man | WebSearch 摘要（官方域） | ✅（摘要级） | 命中 daemon-reload 仅重载单元配置 |
| E-8 | `systemd.unit(5)` man | WebSearch 摘要（官方域） | ✅（摘要级） | 命中「reload 后配置可能不立即生效」 |
| E-9 | OWASP Authorization Cheat Sheet | WebSearch 摘要（官方域） | ✅（摘要级） | 命中 Deny by Default |
| E-10 | OWASP Proactive Controls C1 | WebSearch 摘要（官方域） | ✅（摘要级） | 命中 deny by default |
| E-11 | Saltzer & Schroeder 最小权限讲义 | WebSearch 摘要（T3） | ✅（摘要级） | 仅作概念旁证，不作 A 类断言 |
| E-12 | Codex CLI approval/sandbox（博客 + NCC 白皮书） | WebSearch 摘要（T3/T4） | ⚠ 线索级（未回原文逐字） | 仅作「两轴拆分」形态旁证，不作 A 类断言 |

### 5.2 技术声明验证

| 声明 | 来源 | 状态 |
|---|---|---|
| 三站 settings 权限面 allow 4 / deny 0 / defaultMode 未声明 | `rpc_check.py --only stations` 实跑 + `inventory/agent-runtime.yaml` L86-93 | ✅ E1 |
| B 站桥接 config 对账 PASS、unit inactive、无 claude 子进程 | `stations` 实跑 + ssh `systemctl is-active` / `pgrep` / `sed -n` 读 config.toml | ✅ E1 |
| 三站 opencode 无 `permission(s)` 键 | ssh grep 三站计数 0 | ✅ E1 |
| wrapper-claude 写型 `acceptEdits` / readonly 不传模式 | `agent-cli.ps1` L4864-4868 | ✅ E1 |
| wrapper-opencode 无权限实参 | `agent-cli.ps1` L3326 | ✅ E1 |
| (l) 未核 argv `--disallowedTools`；inactive 与空闲未区分 | `rpc_stations.py` L1352/L1362/L1366/L1368 | ✅ E1 |
| Claude 评估顺序 / dontAsk / `-p` 默认 Manual / defaultMode 漂移 | E-1/E-2（逐字） | ✅ E3 |
| `--allowedTools` 只加白、限制工具用 `--tools`、`--disallowedTools` 语义 | E-4（逐字） | ✅ E3 |
| opencode last-match-wins / 默认 `*` allow | E-5（逐字） | ✅ E3 |
| K8s / systemd / OWASP 类比 | E-6..E-10（摘要级） | ✅ E3（摘要级，如实） |
| Codex 两轴拆分 | E-12（线索级） | ⚠ 未回原文（仅旁证） |
| opencode `ask` 规则非交互行为 | 未实测（官方只写 Wait for a decision from the client） | ⚠ E4 推断 |

### 5.3 独立审查记录与 findings 处置

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族：Qwen vs DeepSeek；输入面隔离 = 仅 RESEARCH 文本，不含实施者推理/会话记录）。
- **结论**：**PASS-WITH-ISSUES**（7 findings：P1×1 / P2×4 / P3×2，均已处置）。
- **报告**：[../_review/2027-01-01_o188_step2.md](../_review/2027-01-01_o188_step2.md)（原始输出附件 [../_review/attachments/2027-01-01_o188_step2/review-out.md](../_review/attachments/2027-01-01_o188_step2/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P1 | 桥接 allow 含 `Bash`，硬边界未覆盖 Bash 网络/外部路径 ⇒「禁出网 / 工作目录限域」不成立 | ✅ §3.2 缺口④、§3.3-3、§4.1-2、§4.2 bridge 行改口径（Bash 不在 deny；`work_dir` 非 fs 沙箱）；新增 U-4（候选：命令级 deny / Bash sandboxing / `--tools` / `--restricted`） |
| 2 | P2 | E-1 为 Agent SDK 页，未证 CLI `-p` 同语义 | ✅ §3.4.1 标注 SDK 页 + 以 E-2/E-4 交叉印证；E-4 已 WebFetch 逐字读（`--allowedTools`/`--tools`/`--disallowedTools`/`--restricted`） |
| 3 | P2 | 「settings allow 4 项全局生效」证据错指 `agent-cli.ps1` L4864-4868 | ✅ 改引 `agent-runtime.yaml` L86-93 + `stations` 读数；`agent-cli.ps1` 仅作 `$pmArg` 实参证据 |
| 4 | P2 | wrapper-opencode「`ask` 规则会等客户端」未实测 | ✅ §3.2/§3.4.2/§4.2 标为 E4 推断；列入 U-2 实测项 |
| 5 | P2 | wrapper-claude readonly 依赖 `-p` 默认 Manual，未处理漂移风险 | ✅ §4.2 注明；新增 U-5（建议显式 `--permission-mode default`） |
| 6 | P3 | 桥接白名单缺可复现命令/路径/输出 | ✅ §3.2 明细补 ssh `sed -n` 命令与 config.toml 实读输出 |
| 7 | P3 | 「终端内置默认已从 Manual 变为 auto」表述过绝对 | ✅ 改为「按版本/运行方式而变（终端 v2.1.283+ 为 auto；旧版 Manual；`-p`/SDK 为 default）」 |

## 6. 对设计的输入

### 6.1 可用技术方案

- 维持真值落点 `inventory/agent-runtime.yaml`；口径矩阵（§4.2）直接作为 DESIGN 的决策输入。
- 判据扩展：(l) 桥接 argv 增 `--disallowedTools` + inactive 单列；(m) wrapper 实参 ↔ `readonly` 一致性（扩 O-42 golden）；opencode 真值按 U-2 裁决决定是否新增；Bash 边界按 U-4 裁决补强。
- 替代方案（未纳入本轮，登记）：`--tools` / 命令级 deny / Bash sandboxing（`denyWrite`）/ `--restricted` / `PreToolUse` hook 硬拒。

### 6.2 关键约束

- 不双写：`plugins.yaml` 不复制权限真值，只补交叉引用注释（同一事实一处维护）。
- 不改 `settings.json` 的 `allow`/`deny`/`defaultMode` 语义判据 (k)（已覆盖）；不新立 `permissions.yaml`（O-188 原文已否决）。
- 不假绿：inactive / 空闲 / argv 未取证必须显式报，不得以 config 对账冒充运行态已核。
- 任何口径改动若动站上配置（如 `defaultMode` 或 opencode `permissions`），须同步真值与 `settings_sha256` / `opencode.sha256`。
- 桥接「禁出网」不得写成已成立：Bash 网络/路径未硬禁（U-4）。

### 6.3 风险

- 桥接 argv 的 `--disallowedTools` 实际格式未实测 ⇒ 先抓一次真实 argv 再写判据（U-1）。
- 给 opencode 补 `permissions` 可能影响现有 task/review 行为（如 ask 规则等客户端、edit deny 阻断写型任务）⇒ 需 A 站试点 + 先验红（U-2）。
- 给三站 settings 写 `defaultMode` 会改 `settings.json` 逐站 sha256 与 (k) 真值 ⇒ 需同步三站 + 重算 sha（U-3）。
- 桥接若加 Bash 限制（`--tools`/命令级 deny/sandbox）可能改变手机端可用性（写型任务依赖 Bash 编辑/命令）⇒ 需按用途评估（U-4）。

### 6.4 未决项登记（四元块）

- **U-1 桥接 argv `--disallowedTools` 实际形态与 inactive 判据**
  - **判据**：在真实 claude 会话时抓到 argv 中 disallowed 列表形态（空格/逗号），并让 (l) 对 argv 的 allowed/mode/disallowed 三项都能比对；unit inactive 时单独报「未运行，仅 config 对账」
  - **触发条件**：实现 (l) 扩展前 / 桥接重新启用并有 claude 子进程时
  - **当前倾向**：先按 config 对账，argv 三项在有会话时核；inactive 单列
  - **证据等级**：E1（现状）+ E4（argv 形态）
- **U-2 opencode 通道是否补显式 `permissions`**
  - **判据**：裁定「补显式」（三站 `opencode.jsonc` 增 `permissions` + 真值/门禁 + A 站试点通过，并实测 `ask` 规则非交互行为）或「登记缺口」（写入 `agent-runtime.yaml` 注释与台账，不新增门禁）
  - **触发条件**：用户确认 §4.2 口径时
  - **当前倾向**：先登记缺口（显式例外，经用户确认），另立小项补显式（避免本轮改三站 opencode 配置引入 task/review 回归）
  - **证据等级**：E1（现状）+ E3（E-5）；`ask` 非交互行为为 E4 待实测
- **U-3 交互终端 `defaultMode` 是否显式**
  - **判据**：三站 settings 写 `"defaultMode": "default"` 并同步 sha256/(k) 真值，或明确接受 null（走版本默认）并记录风险
  - **触发条件**：用户确认 §4.2 口径时
  - **当前倾向**：显式写 `"default"`（消除版本漂移）
  - **证据等级**：E1（现状）+ E3（E-2）
- **U-4 桥接 Bash 网络/外部路径边界**
  - **判据**：裁定处理方式 —— (甲) 补命令级 deny/allowlist（如 `Bash(curl *)`、路径限制）· (乙) 启 Bash sandboxing/`denyWrite` · (丙) 用 `--tools` 收窄可用工具 · (丁) 明示接受「可写可 shell，网络未硬禁」并写入口径；并给出可机判判据
  - **触发条件**：用户确认 §4.2 口径时（Step 3 设计前）
  - **当前倾向**：先在口径中如实写「Bash 网络/路径未硬禁」，处理方式待用户裁（若需强约束，优先评估命令级 deny + sandbox，避免 `--tools` 去掉 Bash 影响写型任务）
  - **证据等级**：E1（现状）+ E3（E-1/E-2/E-4）
- **U-5 wrapper-claude readonly 卡是否显式 `--permission-mode default`**
  - **判据**：`agent-cli.ps1` `$pmArg` 改为 readonly 卡也显式传 `--permission-mode default`（并扩 O-42 golden 正反断言），或登记「依赖 `-p` 默认 Manual」为已知风险
  - **触发条件**：实现 (m) 判据时
  - **当前倾向**：显式传 `default`（不依赖版本默认；与 U-3 同族）
  - **证据等级**：E1（现状）+ E3（E-2）

## 7. 参考文献

**仓内**
- `spec/d6-agent-standard/OPEN-ISSUES.md`（O-188）
- `inventory/agent-runtime.yaml`（`claude.settings_permissions` L86-93；`bridge` L178-190）
- `ops/rpc_stations.py`（`stations` (k)/(l)：L1318/L1333/L1352/L1362/L1366/L1368）
- `ops/station-bin/agent-cli.ps1`（O-42 `$pmArg` L4864-4868；opencode 实参 L3326）
- `docs/2026-11-02_claude-code无write权限排查_飞书桥接与B站终端.md`
- `adr/ADR-0015-飞书远程操作桥接引入.md` · `adr/ADR-0019-StrixFold阶段B-Agent接入面观测适配与互斥加固.md`

**外部（读取日 2027-01-01）**
- E-1 Claude Code — Configure permissions：https://code.claude.com/docs/en/agent-sdk/permissions
- E-2 Claude Code — Choose a permission mode：https://code.claude.com/docs/en/permission-modes
- E-3 Claude Code — All settings：https://code.claude.com/docs/en/settings-reference
- E-4 Claude Code — CLI reference：https://code.claude.com/docs/en/cli-reference
- E-5 opencode — Permissions：https://opencode.ai/docs/permissions/
- E-6 Kubernetes — Objects In Kubernetes：https://kubernetes.io/docs/concepts/overview/working-with-objects/
- E-7 systemd — `systemctl`：https://www.freedesktop.org/software/systemd/man/latest/systemctl.html
- E-8 systemd — `systemd.unit(5)`：https://manpages.debian.org/trixie/systemd/systemd.unit.5.en.html
- E-9 OWASP — Authorization Cheat Sheet：https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html
- E-10 OWASP — Proactive Controls C1：https://owasp.org/www-project-proactive-controls/the-top-10/c1-accesscontrol/
- E-11 Saltzer & Schroeder 最小权限（课程讲义）：https://people.cs.rutgers.edu/~pxk/classes/419/notes/access-2.html
- E-12 Codex CLI 审批与沙箱（二手）：https://bridge-terminal.com/atlas/blog/codex-cli-install-approval-modes-sandbox/ · https://www.nccgroup.com/media/jtepwx1t/nccgroup_codingagentswhitepaper.pdf

---

**Review 签字**: A 站 halogen `qwen3.8-flash-next`（独立基座）· 2027-01-01 · **PASS-WITH-ISSUES**（7 findings 已处置）· 报告见 [../_review/2027-01-01_o188_step2.md](../_review/2027-01-01_o188_step2.md)
