PASS-WITH-ISSUES

| # | 严重度(P1/P2/P3) | 位置(§) | 问题 | 建议 |
|---|---|---|---|---|
| 1 | P2 | §4.3 / §6.2 | `[ocperm]` 用 `jq` 直接解析 `opencode.jsonc`，隐含“文件是严格 JSON”。若现站存在 JSONC 注释、尾逗号或非法 JSON，会落入“未取证 warn”，且 `cluster_secrets.py` 按行替换模型也可能不足。 | 实施前逐站 `jq empty` 校验；若为 JSONC，改用 jsonc 解析/预处理，并登记为未决项或验收前置。 |
| 2 | P2 | §4.5 / §10.1 | 假设 `opencode run --continue` 支持 `--agent readonly`，但 U 项未覆盖。若 `--continue` 不接受 `--agent`，readonly 续跑会失败。 | 增加 U 或把“续跑带 `--agent readonly`”列为 A 站必测；失败则改为仅首跑注入或调整续跑策略。 |
| 3 | P2 | §4.4 / §3.4 | `_oc_rules_norm` 对非法规则返回 `None`，但 `rules_equal` 对 `None` 的语义未定义，可能异常或误判。 | 明确 `None` 一律视为不等并产生 detail；单测覆盖 `permissions=None`、非 list、规则项非 dict、非字符串值。 |
| 4 | P2 | §1 / §8.5 | “写型调用零回归”容易被读成“写型行为零变化”，但全局 `external_directory` 从默认 allow 变 deny，权限面有受控变化。 | 统一口径为“写型 wrapper 命令行零回归；权限面仅受控变化”。 |
| 5 | P2 | U-5 / §8.7 | “只读卡为 deny-by-default 硬边界”夸大。手工 `opencode run` 不带 `--agent readonly` 可绕过 readonly agent，全局配置也不阻止写。 | 改为“wrapper 只读卡 deny-by-default；非硬边界，需入口约束”。 |
| 6 | P2 | §2.1 / §4.1 | 多个关键事实依赖 RESEARCH 的 T1–T10 与 opencode 2.6.7 语义，DESIGN 本身未给出可复核证据；独立审查无法确认。 | IMPLEMENTATION 前附 RESEARCH 证据摘要/链接；把 last-match、OPENCODE_CONFIG 顺序、action 名列为验收证据。 |
| 7 | P2 | §4.1 / §4.2 | `.env` 资源模式 `*.env` / `*.env.*` / `*.env.example` 是否与 opencode 资源匹配语义一致未验证，可能漏保根目录或子目录 `.env`。 | A 站试点用根目录、子目录、隐藏文件、`.env.example` 实测核验。 |
| 8 | P2 | §4.1 | `agents.readonly.mode: primary` 是否允许 `--agent readonly` 且不影响默认 `build` 未验证。 | 试点用 `debug agents` 核验 readonly 可选、build 规则不变。 |
| 9 | P2 | §4.5 / §4.6 | golden 只能静态钉死源码模式，不能证明运行时命令“逐字节一致”。 | 口径改为“源码级零回归”；如可行增加 wrapper dry-run/命令捕获测试。 |
| 10 | P3 | §4.6 | 拼接计数断言可能把注释、示例或未来新增行计入，导致误红/误绿。 | 限定匹配实际命令行或排除注释，并分别断言首跑、续跑各 1 处。 |
| 11 | P3 | §3.4 / §7 | `agents` 非 dict 与缺 `agents.readonly` 的 detail 文案在伪代码/错误表中不够一致。 | 区分“agents 非对象”“agents 缺 readonly”“readonly 非对象”三类文案。 |
| 12 | P3 | §4.7 | V1–V13 未覆盖 `facts.agents` 非 dict、`permissions` 非 list、`readonly_agent.permissions` 非 list 等形态。 | 补形态非法用例，确保不抛异常且 detail 稳定。 |
| 13 | P3 | §6.2 | 备份文件名固定 `bak-pre-o204-20270101`，重复执行可能覆盖原始备份。 | 加时间戳或“存在则不覆盖”；回滚脚本优先取最早备份。 |
| 14 | P3 | §4.3 | `_parse_ocperm_facts` “取首个非空行”可能误取 ssh banner/警告。 | 按 `[ocperm]` 段标记后取第一行，或确保 STATION_CMD 只输出一行。 |
| 15 | P3 | §4.4 | note `/ocpermN` 的 N 语义未明确：是检查数、通过数还是取证数。 | 明确 N=已取证检查数；warn 不计，detail 仍计。 |
| 16 | P3 | §10.2 | 风险未覆盖 opencode 版本升级导致 action 名、内置 base、规则形态变化。 | 增加版本 pin 或升级时重跑 RESEARCH/更新真值的流程。 |
| 17 | P3 | §4.5 | “判官 trim profile 不受影响”依赖 OPENCODE_CONFIG 层顺序，U-6 未实测前不宜写成确定结论。 | 改为“预期不受影响，A 站试点必测”。 |
| 18 | P3 | §8.7 | “已测 read/edit/shell 路径无旁路”若仅主控证据，不代表三站已测。 | 标注证据范围；站上试点后再写“已测”。 |
| 19 | P3 | §6.3 | 狗粮卡修正依赖 split 只支持 readonly 的结构约束；后续若改 split 逻辑，U-4 范围可能扩大。 | CHECKLIST 增加 split 逻辑变更时复查 U-4。 |
| 20 | P3 | §4.2 | `agents` 严格集合只允许 readonly，但未定义未来新增合法 agent 的登记流程。 | 补“新增 agent 必须先改真值、测试、门禁，再启用”的流程。 |
| 21 | P3 | §4.1 | YAML 注释称列表顺序是真值一部分，但未明确要求实现读取保持顺序。 | 单测验证 YAML 解析后顺序不变；禁止排序/集合化。 |
| 22 | P3 | §10.1 | 试点验证组合未显式包含 readonly 续跑正向/负向。 | 加入 `agent-cli task` 续跑只读卡测试。 |
| 23 | P3 | §4.3 | deprecated 检测用 `(.permission != null)`，键存在但值为 `null` 也会判 deprecated。 | 若这是预期，补说明；否则改为键存在性检测。 |
| 24 | P3 | §7 | 错误表“缺 agents.readonly / agents 非对象”合并，但伪代码分支更细。 | 错误表与伪代码一一对应，避免实现歧义。 |

总体评价：设计整体可实施，目标、边界、替代方案和风险缓解较完整，未发现 P1 级阻断。主要问题集中在若干未验证引擎假设、探针 JSONC 兼容、续跑 agent 参数、口径夸大和判据边界细节。建议补齐 U/测试并收紧措辞后进入 IMPLEMENTATION。