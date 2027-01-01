PASS-WITH-ISSUES

| # | 严重度(P1/P2/P3) | 位置(§) | 问题 | 建议 |
|---|---|---|---|---|
| 1 | P1 | §4.2 A / §6.2 | “写型通道零回归 / 写型卡行为不变”口径过强。即使 `$ocAgentArg=''` 使命令行逐字节一致，新增全局 `permissions` 仍会把 `external_directory` 从默认 allow 改为 deny，并使 `.env ask` 在非交互下自动拒绝，写型通道权限行为并非不变。 | 改为“写型通道调用零回归，权限面受控变更”；在 DESIGN 中明确列出写型通道行为变化（外部目录读/写、`.env` 读取、shell 旁路口径），并补写型回归用例。 |
| 2 | P1 | §4.2 A / §6.2 | readonly agent 的 deny 面不完整。全局为 `*/* allow` 时，只 deny `edit/shell/webfetch/websearch/subagent/execute` 仍可能放行 `skill`、MCP `<server>_<tool>`、`generate_image`、`question`、`browser` 及未来新增 action，不能保证“只读硬边界”。 | readonly agent 应改为 deny-by-default 后白名单 `read/glob/grep`，或完整枚举所有非只读 action（含 `external_directory`、`skill`、MCP、`generate_image`、`question`、`browser`）；真值需记录有效规则集。 |
| 3 | P2 | §3.1 | “改配置后需重载/重启才会被后台服务采纳”被写成现状事实，但 §3.3/§6.4 又说明未实测，证据等级不一致。 | 将该句降为 E4 推断，或改为“可能存在后台服务缓存，生效方式待 U-1 实测”。 |
| 4 | P2 | §3.1 | “历史卡能跑通正是因为 readonly 无权限层”是因果推断，当前仅凭读卡/读码，未给出历史运行日志或复现证据。 | 标注为 E4 推断；如需作为结论，补历史任务日志、复现记录或 A 站试点证据。 |
| 5 | P2 | §3.3 T2/T8 | 规则顺序证据存在对象混淆风险：T2 描述 readonly agent 时出现“内置 build 追加”，T8 描述 OPENCODE_CONFIG 与内置追加顺序，但未明确 `OPENCODE_CONFIG` 相对 agent rules 的官方优先级。 | 明确每条 debug agents 输出对应哪个 agent；补测/注记 `OPENCODE_CONFIG` 与 `agents.<id>.permissions` 的相对顺序，避免 DESIGN 误判判官 trim profile 是否会被 agent rules 覆盖。 |
| 6 | P2 | §3.3 T1 / §4.1 | “ask 在 `opencode run` 非交互下自动拒绝”主要由 `shell ask` 单例实测支撑，结论泛化到所有 action 略强。 | 改为“shell ask 已实测自动拒绝；其他 action 的 ask 行为待 A 站试点复测”，或在 U-2 中明确覆盖 read/edit/external_directory 等 ask。 |
| 7 | P2 | §3.3 T3 | “readonly agent 使 edit/shell 工具从会话移除”表述过强。实测只能证明写文件被阻断、模型称无写/shell 工具，不能直接证明引擎从会话移除工具。 | 改为“edit/shell 工具不可用或被权限拒绝”；如需“移除”口径，需补 debug/trace 证据。 |
| 8 | P2 | §3.3 T7 / §4.1 | “readonly 通道下 `external_directory deny` 为硬边界”仅验证了 read 工具与无 shell 场景，未覆盖 glob/grep/MCP/skill 等潜在旁路。 | 改为“在已测 read/edit/shell 路径无旁路”；完整硬边界需 readonly agent deny 所有非只读 action 并补旁路测试。 |
| 9 | P2 | §4.2 A | 候选方案 A 的风险遗漏：全局 `opencode.jsonc` 改动会影响站上所有 opencode 使用面（Web、手工 run、serve、插件、MCP、ARS 子代理、项目级配置），不只是 wrapper task。 | 增加全局配置影响面风险与缓解：备份、JSONC 校验、A 站试点覆盖非 wrapper 调用、项目级配置核查、插件/MCP 回归。 |
| 10 | P2 | §4.2 | 候选方案遗漏可替代路径：例如按任务注入 `OPENCODE_CONFIG` readonly profile、使用内置 plan/explore、使用顶层 `policies` 等。文档未说明为何不选。 | 至少补一行“已考虑但未采用”的替代方案及排除理由，避免 DESIGN 阶段重复讨论。 |
| 11 | P2 | §6.2 | “只读通道可写 edit/shell/external_directory/webfetch/websearch/subagent/execute 均拒”与 A 方案 readonly agent 权限列表不完全一致：`external_directory` 依赖全局 deny，而非 readonly agent 自身 deny。 | 真值应记录 readonly 的有效规则集，或在 readonly agent 内也显式 deny `external_directory`，避免口径与配置来源不一致。 |
| 12 | P2 | §6.4 U-4 | “split 只支持 readonly 卡”作为处置依据出现，但前文未给出代码/文档来源，证据等级不足。 | 补仓内读码来源或标注 E4；若为硬约束，应进入 §3.1 现状证据。 |
| 13 | P2 | §6.4 / §6.3 | 缺少“站上判官 trim profile 与 OPENCODE_CONFIG 层顺序”的独立未决项。§6.3 提到试点复测，但 U-1..U-5 未覆盖。 | 增加 U-6 或扩展 U-2：A 站验证 `OPENCODE_CONFIG=denyall` 下 build agent 有效规则末条为 deny，且判官调用不被新全局配置抵消。 |
| 14 | P2 | §6.1 / §6.2 | 真值/门禁设计缺少“有效配置”和“顺序语义”要求。V2 是 last-match-wins，规则顺序、JSONC 注释、deprecated 键、项目级配置、OPENCODE_CONFIG 都会影响判定。 | DESIGN 要求 `[ocperm]` 采集 `opencode debug agents` 的有效规则（至少 build/readonly），并定义规范化比较：action/resource/effect/顺序、忽略注释、拒绝 deprecated 键。 |
| 15 | P2 | §3.3 T1 / §6.2 | `ask` 自动拒绝时 rc=0，若后续门禁或卡验收只看退出码，会假绿。 | 增加约束：非交互 ask 拒绝不得以 rc=0 判定成功；必须检查 stderr、产物缺失、工具调用记录或 accept 条件。 |
| 16 | P3 | §4.1 #1 | “`opencode run --help` 实读含 `--agent string`”未出现在 §2 工具表或 §3.3 实测表中，证据链略断。 | 补命令输出或将其并入 E1 实测记录；否则降级为 E3/E4。 |
| 17 | P3 | §3.3 T2 | “正式配置已修正”属于 DESIGN/IMPLEMENTATION 结论，RESEARCH 阶段不宜写成已完成事实。 | 改为“正式配置需修正为……”。 |
| 18 | P3 | §4.2 A | “重声明 `.env ask` 三规则”表述不准确：base 是两条 ask（`.env`、`.env.*`）加一条 allow（`.env.example`）。 | 改为“重声明 base 的 `.env` 三条规则（两条 ask、一条 allow）”。 |
| 19 | P3 | §2 | 证据分级中 E1 含“schema”，但外部 schema 按定义应为 E3；§3.2 又标 E3，存在口径混用。 | 明确：本地 `debug config` 为 E1，外部 schema/文档为 E3。 |
| 20 | P3 | §3.2 | “无规则匹配时默认 ask”与“内置 base policy 含 `*/* allow`”并列时易被误读为无配置也默认 ask。 | 补充说明：默认 ask 仅指规则集内无匹配；实际默认 agent 因 base `*/* allow` 多数动作 allow。 |

总体评价：调研主线扎实，现状取证、引擎规则、关键实测（ask/readonly/external_directory/OPENCODE_CONFIG）基本自洽，可作为 DESIGN 输入。
主要问题集中在“零回归/硬边界”口径过强、readonly deny 面不完整、若干推断未标 E4，以及真值/门禁需补有效配置与顺序语义。
建议按 P1/P2 修订后再进入 DESIGN，避免把受控权限变更误写成无回归。