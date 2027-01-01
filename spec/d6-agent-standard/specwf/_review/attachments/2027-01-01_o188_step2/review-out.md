## 1. 结论

PASS-WITH-ISSUES

## 2. Findings

| # | 严重度 | 位置 | 问题 | 建议 |
|---|---|---|---|---|
| 1 | P1 | §3.2 / §4.2 | 桥接 `allowed` 含 `Bash`，但硬边界只禁 `WebSearch/WebFetch/mcp__*`，未覆盖 Bash 可执行网络访问、外部路径访问等能力；“禁出网 / 工作目录限域”口径不成立。 | 补 Bash 命令级 allow/deny、网络隔离或沙箱约束；否则将桥接口径改为“可写可 shell，网络未硬禁”。 |
| 2 | P2 | §3.4.1 / E-1 | 关键 CLI 权限结论引用 `agent-sdk/permissions`，未证明 CLI `claude -p` 与 Agent SDK 完全同语义。 | 补 CLI reference / settings 文档逐字证据，或明确区分 SDK 与 CLI。 |
| 3 | P2 | §3.2 | “settings allow 4 项全局生效”证据指向 `agent-cli.ps1 L4864-4868`，该处是 `$pmArg`，不是 settings 生效证据。 | 改引 `settings.json`、`stations` 输出或 `agent-runtime.yaml`。 |
| 4 | P2 | §4.2 | wrapper-opencode “`ask` 规则会等客户端”未实测，属推断，却写入审批语义。 | 标为 E4，或补 A 站 `opencode run` 实测。 |
| 5 | P2 | §3.2 / §4.2 | wrapper-claude readonly 卡依赖 `-p` 默认 Manual，未处理默认模式漂移风险。 | 建议显式传 `--permission-mode default`，或登记为已知风险。 |
| 6 | P3 | §3.2 | 桥接 `allowed/disallowed` 具体列表缺可复现命令、文件路径或输出摘要。 | 补 ssh 命令、配置路径与关键输出。 |
| 7 | P3 | §4.1 | “官方终端内置默认已从 Manual 变为 auto”表述过绝对，未限定版本与运行方式。 | 改为“特定版本/运行方式下默认可能为 auto”。 |

## 3. 重点检查

a) **E1 证据**：多数 E1 有代码位置或命令读数，如 `rpc_stations.py`、`agent-cli.ps1`、`systemctl`、`pgrep`、grep 计数。但桥接白名单具体列表、settings allow 生效证据存在可复现性或证据位置不足。

b) **E3 外推**：Claude Code 与 opencode 官方语义大体未过度外推；但 E-1 用 Agent SDK 页支撑 CLI 结论、E-4 仅摘要级却支撑 `--disallowedTools` 关键判据，需补强。opencode `ask` 等待客户端属推断，不应按 E3 使用。

c) **内部一致性**：无重大表格/正文矛盾。主要问题是证据位置错配、个别结论绝对化，以及桥接“禁出网”与 Bash 允许之间的口径不一致。

d) **遗漏风险/替代方案**：遗漏 Bash 网络与外部路径风险；未讨论 hooks / `canUseTool` 作为硬边界替代；未讨论 wrapper-claude readonly 显式传 `default` 以降低版本漂移。

e) **U-1/U-2/U-3 倾向**：U-1、U-3 有 E1/E3 支撑；U-2 “先登记缺口”可接受，但与 deny-by-default 原则冲突，需明确例外审批与回归风险。

f) **事实性/幻觉**：未发现明显事实错误；主要风险是引用层级不足和 SDK/CLI 语义边界未澄清。
