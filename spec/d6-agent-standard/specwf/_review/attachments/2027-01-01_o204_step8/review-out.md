PASS-WITH-ISSUES

| # | 严重度 | 位置 | 问题 | 建议 |
|---|---|---|---|---|
| 1 | P2 | DESIGN §4.3 vs §4.4 | `_parse_ocperm_facts` 取行规则自相矛盾：§4.3 写“取第一行 `{`”，§4.4 写“取最后一行 `{`”；IMPLEMENTATION/CHECKLIST 已按“最后一行”实现。 | 统一 DESIGN 为“最后一行 `{`”，并说明防 ssh 前导噪声；避免后续按 §4.3 误实现。 |
| 2 | P2 | DESIGN §4.7 | 单测用例编号口径错误：标题写 V1..V13，但表内含 V14/V15/V17，且缺 V16；与 IMPLEMENTATION/CHECKLIST 的 V1–V17/23 条不一致。 | 修正 DESIGN 用例表为 V1–V17，补 V16 YAML 顺序保真，并统一“23 条断言”。 |
| 3 | P2 | DESIGN §10.1 | 实施输入仍写“单测 V1–V13”，未同步 V14/V15/V16/V17，导致 TDD 范围与实现/验收不一致。 | 改为 V1–V17，并说明 V17 为 Step 6 回写新增。 |
| 4 | P2 | IMPLEMENTATION §4 | 接口一致性表写“DESIGN §4.7 单测 V1–V16”，但 W6 与 CHECKLIST 均为 V1–V17；计数口径不一致。 | 改为 V1–V17，并补 V17 来源。 |
| 5 | P2 | DESIGN §7 vs IMPLEMENTATION §6 / CHECKLIST §5 | DESIGN 错误表未列“真值 `readonly_agent.id ≠ readonly` ⇒ warn n=0”，但实现、单测 V17、CHECKLIST 已验收该行为。 | DESIGN §7 补该错误行，保持错误表与判据/单测一致。 |
| 6 | P2 | CHECKLIST §1.1 | 声称“RESEARCH 未决项 U-1..U-7 在 DESIGN §11 有对应处置”，但 RESEARCH 仅登记 U-1..U-6；U-7 是 DESIGN 新增派生项。 | 改为“RESEARCH U-1..U-6 + DESIGN 新增 U-7”，避免追溯失真。 |
| 7 | P2 | CHECKLIST §1.1 / DESIGN §2/§4.5 | 多处引用 T11，但 RESEARCH §3.3 仅 T1–T10；T11 作为 `--continue --agent readonly` 关键证据未进入 RESEARCH 或独立证据表。 | 将 T11 补入 RESEARCH/证据附件，或把 CHECKLIST/DESIGN 改为“RESEARCH T1–T10 + DESIGN 补充 T11”。 |
| 8 | P2 | CHECKLIST §1.2 | 声称 DESIGN §7 错误表“18 行”映射到 IMPLEMENTATION §6；实际 DESIGN §7 约 17 行，IMPLEMENTATION §6 约 16/17 行，计数不准。 | 重新逐行计数并修正；同时补 `readonly_agent.id` 行后重算。 |
| 9 | P2 | CHECKLIST §1.3 | 验收项分布计数错误：写“golden 5 / 试点 9 / 卡 3”，实际 §2.4 为 4、§2.7 为 11、§2.8 为 4（卡 2 + 台账 2）。总数虽为 51，但分类计数会误导 Step 10 统计。 | 按 C-01..C-51 重新分类统计，修正 §1.3。 |
| 10 | P2 | IMPLEMENTATION W11 | 改动清单把 `_review/...step8,10.md` 列为“五份独立审查报告”，但 CHECKLIST §1.6/§9 明确 Step 8/10 待回填；存在超前声明。 | 将 Step 8/10 报告标为“计划产物”或从已完成改动清单移除，待实际产出后回填。 |
| 11 | P2 | DESIGN §4.5 / §9.1 | “主控已实测 T11”作为设计依据，但四文档内未给出 T11 原始读数/命令/输出，证据链弱于 T1–T10。 | 补 T11 证据文件或降级为“A 站 A9a/A9b 实测收口”。 |
| 12 | P3 | RESEARCH §3.2 | 加载顺序文字未提 `OPENCODE_CONFIG` 层，虽 T8/T10 已实测；与 DESIGN/IMPLEMENTATION 的“base → 全局 → OPENCODE_CONFIG → agent rules → 内置追加”口径不完全一致。 | 在 RESEARCH §3.2 补注：官方文档未显式列 `OPENCODE_CONFIG`，实测位于全局与 agent rules 之间。 |
| 13 | P3 | CHECKLIST §1.4 | 术语表称 U-1..U-7 / O-205 / DR-1..DR-4 在 RESEARCH/DESIGN/IMPLEMENTATION 均“同”，但 RESEARCH 无 U-7/O-205/DR。 | 改为“DESIGN/IMPLEMENTATION 新增项”，避免四文档术语对齐误判。 |
| 14 | P3 | CHECKLIST §1.5 | “doclinks PASS（Step 8 后复跑）”与 §1.6 Step 8 独立审查待回填并存，时间口径略超前。 | 标注为“自查复跑”或待 Step 8 审查完成后再写“Step 8 后”。 |
| 15 | P3 | CHECKLIST C-33 | “build 仅新增全局 5 条”易误读为 5 条均产生新约束；IMPLEMENTATION 已说明其中 4 条与 base 等价，实际新增有效约束主要是 `external_directory deny`。 | 改为“build 序列新增全局 5 条，其中有效新增为 external_directory deny”。 |
| 16 | P3 | CHECKLIST C-46 | 判官回归验收项未复述 `trimmed=true` 仅表示传入 profile、不代表服务采纳 `OPENCODE_CONFIG` 的关键口径；虽 IMPLEMENTATION §5.3 有说明，但 CHECKLIST 独立阅读时可能误读。 | 在 C-46 证据或说明中补 `trimmed=true` 口径。 |
| 17 | P3 | IMPLEMENTATION §5.2 | A8 系列仅列 A8b/A8c/A8e/A8f，缺 A8a/A8d 标签；若 A8a/A8d 为 debug agents 或对照项，证据编号不完整。 | 补齐 A8a/A8d 或说明编号跳过原因。 |
| 18 | P3 | CHECKLIST C-25 | “总断言 47→70”与先验红“48/69”并列易混淆；实际 V17 为 Step 6 回写后新增，先验红未包含 V17。 | 加一句“先验红不含 V17，故 69；后验含 V17，故 70”。 |
| 19 | P3 | CHECKLIST §6 | §1.5 已写 doclinks PASS，但 §6 文档门禁整体仍待 Step 10；需区分单项 doclinks 与完整文档门禁，避免状态看似矛盾。 | 在 §6 注明“doclinks 单项已跑，完整文档门禁待 Step 10”。 |
| 20 | P3 | IMPLEMENTATION §2 / CHECKLIST §5 | sha 漂移无本批负例单测、stations 旧态未实跑虽已如实登记，但 Step 10 若要求“错误表均有负例”可能成为验收缺口。 | Step 10 结论中明确该缺口为已登记边界，或补最小负例单测。 |
| 21 | P3 | DESIGN §11 / IMPLEMENTATION §5.4 | O-205 为 P1 且判官 trim 服务模式既有缺陷，O-204 虽“无回归”但 Step 10 结论若只写 O-204 ✅，可能弱化 P1 边界。 | Step 10 结论必须并列 O-205 P1 未处置边界，避免 O-204 被读成判官隔离面已修复。 |

总体评价：四文档主链路、核心证据和边界披露总体扎实，关键实测与口径基本可验收。主要问题集中在 DESIGN/IMPLEMENTATION/CHECKLIST 的计数、用例编号、错误表与未决项追溯不一致，以及少量超前声明。建议 Step 9–10 前修正上述 P2 文档一致性问题，否则台账统计和验收结论易被质疑。