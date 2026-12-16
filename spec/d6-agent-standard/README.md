# spec/d6-agent-standard — D6 代理标准域导航

> **本 README 只指路，不复制正文。** 真值在各文件自身；同一事实不在两处维护。
> 域定位：D6 = 单 agent 的判据、交付证据、评审与闭环标准；D7 = 站间互审（边界见 [DECISIONS.md](DECISIONS.md) 与 ADR-0009）。
> 全仓文档入口：[docs/README.md](../../docs/README.md) · 自动索引：[docs/INDEX.md](../../docs/INDEX.md)。

## 1. 先读（按目的）

| 你要做什么 | 读哪一篇 |
|---|---|
| 看当前未决问题 / 待办 | [OPEN-ISSUES.md](OPEN-ISSUES.md)（唯一真值台账） |
| 追某次改动的过程与证据 | [DEVELOPMENT-LOG.md](DEVELOPMENT-LOG.md)（按编号追加，只追加不改写） |
| 看已裁定的决策 | [DECISIONS.md](DECISIONS.md) |
| 看不可违反的约束 | [CONSTRAINTS.md](CONSTRAINTS.md) |
| 看吞吐 / 基线读数 | [THROUGHPUT-BASELINE.md](THROUGHPUT-BASELINE.md) |
| 看插件登记 | [PLUGIN-LEDGER.md](PLUGIN-LEDGER.md) |

## 2. 标准与协议

| 文档 | 作用 |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | D6 架构与职责边界 |
| [CROSS-PROJECT-WORK-STANDARD.md](CROSS-PROJECT-WORK-STANDARD.md) | 跨项目工作标准（含卡面输入来源义务） |
| [U1-ARTIFACT-IDENTITY.md](U1-ARTIFACT-IDENTITY.md) | U-1 产物身份（可复算） |
| [U3-EDGE-FORMAT.md](U3-EDGE-FORMAT.md) | U-3 依赖边格式 |
| [U4-INVALIDATION-RULES.md](U4-INVALIDATION-RULES.md) | U-4 失效规则 |
| [U5-TRUST-BASIS.md](U5-TRUST-BASIS.md) | U-5 信任基础 |
| [D7-PROTOCOL-CONTRACT.md](D7-PROTOCOL-CONTRACT.md) | D7 协议契约 |
| [D7-PROTOCOL-CONCLUSION-CONTRACT.md](D7-PROTOCOL-CONCLUSION-CONTRACT.md) | D7 结论契约 |

## 3. 设计与实施

| 文档 | 作用 |
|---|---|
| [DESIGN.md](DESIGN.md) | 本域设计 |
| [IMPLEMENTATION.md](IMPLEMENTATION.md) | 实施记录 |
| [CHECKLIST.md](CHECKLIST.md) | 验收清单 |
| [PROOF-STATE-GRAPH.md](PROOF-STATE-GRAPH.md) | 证明状态图 |
| [A-LIST-LANDING-PLAN.md](A-LIST-LANDING-PLAN.md) | A 类落地计划 |
| [REMEDIATION-PLAN.md](REMEDIATION-PLAN.md) | 修复计划 |
| [UNTESTED-TRIAGE-PLAN.md](UNTESTED-TRIAGE-PLAN.md) | 未实测项分诊计划 |
| [OPEN-ISSUES-PLAN-2026-09-14.md](OPEN-ISSUES-PLAN-2026-09-14.md) | 历史问题清理计划 |

## 4. 审计与专项

| 文档 | 作用 |
|---|---|
| [BLINDSCAN-v2-orchestration.md](BLINDSCAN-v2-orchestration.md) | 盲扫 v2（编排） |
| [BLINDSCAN-v3-concurrency.md](BLINDSCAN-v3-concurrency.md) | 盲扫 v3（并发） |
| [CLOSED-LOOP-ANALYSIS-2026-09-09.md](CLOSED-LOOP-ANALYSIS-2026-09-09.md) | 闭环分析 |
| [G1-continue-spawn-decision.md](G1-continue-spawn-decision.md) | G1 继续派生裁定 |
| [HARNESS-SAME-MODEL-BENCH-2026-09.md](HARNESS-SAME-MODEL-BENCH-2026-09.md) | 同模型基线评测 |
| [O102-line-ending-closure-verification.md](O102-line-ending-closure-verification.md) | O-102 行尾闭环取证 |
| [O21-ctx-closure-verification.md](O21-ctx-closure-verification.md) | O-21 ctx 闭环取证 |
| [RESEARCH_2026-09-12_Cpp_Hub_3station.md](RESEARCH_2026-09-12_Cpp_Hub_3station.md) | Cpp_Hub 三站调研 |
| [unsloth-a-station.md](unsloth-a-station.md) | A 站 unsloth 专项 |

## 5. 子目录

| 目录 | 用途 |
|---|---|
| `constraints/` | 约束文件与变体 |
| `Cpp_Hub/` | Cpp_Hub 专项材料 |
| `dogfood-cards/` | dogfood 卡 |
| `evidence-chain/` | 证据链归档 |
| `fixtures/` | 测试夹具 |
| `strong-accept/` | 强验收材料 |
| `specwf/` | Spec 驱动四文档（RESEARCH/DESIGN/IMPLEMENTATION/CHECKLIST，按 feature 分目录） |
| `test-cards/` | 测试卡 |

## 6. 阅读纪律

1. **真值唯一**：未决问题看 `OPEN-ISSUES.md`，过程看 `DEVELOPMENT-LOG.md`，决策看 `DECISIONS.md`；本 README 不造第二定义点。
2. **一个主题一篇承载文档**：跨文档只建链接，不复制正文。
3. **新增文档**：带 YAML front-matter（`id/type/version/status/date`）以便进入自动索引；纯操作记录按 `YYYY-MM-DD_主题.md` 命名。
4. **上游/引擎真值**不在本域：见 [TRACKER.md](../upstream-tracker/TRACKER.md)。
