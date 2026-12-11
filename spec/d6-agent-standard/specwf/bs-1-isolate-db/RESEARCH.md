# 调研：BS-1 isolate_db（O-09 跨工作区并行 opencode.db 隔离）

---
id: bs-1-isolate-db-RESEARCH
type: design
version: 1.4
status: draft
date: 2026-12-11
depends: [d6-agent-standard-OPEN-ISSUES, d6-agent-standard-BLINDSCAN-v2-orchestration]
upstream: null
---

> **Feature**: O-09 · BS-1「跨工作区并行需 isolate_db」
> **Spec 步骤**: Step 1–2（调研 + Review）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）

## 1. 调研目标

1. BS-1 的隔离机制是否已实现、验证到哪一级？
2. 当前默认策略（opt-in/默认开）与边界（哪些目录被隔离、哪些仍共享）？
3. 台账状态是否滞后（O-09 是否可闭环）？

## 2. 调研方法

### 2.1 使用的工具

| 工具 | 用途 | 查询 |
|---|---|---|
| `mcp_english-search_search_web` | 英文社区检索 | `opencode multiple instances XDG_DATA_HOME sqlite database lock isolate`（返回 **522**，失败） |
| `mcp_stackexchange_search_questions` | SO 实践 | `sqlite concurrent writes separate database per process WAL busy_timeout`（0 命中）；放宽为 `multiple processes sqlite database locked WAL`（3 条，采用 1 条） |
| `mcp_paper-search_search_semantic` | 学术 | 本主题未检索（SQLite 并发属工程实践，学术价值低；如实登记） |
| `WebSearch`（内置） | 降级主通道 | `opencode XDG_DATA_HOME multiple instances database lock` |
| 仓内读码 + E2 留档 | E1/E2 | `agent-cli.ps1` / `DEV-LOG-011` §9.4 / `_bs1_iso.py` |

### 2.2 调研范围

- **时间范围**：2017–2026（SO 2017，OpenCode 官方文档为 current）。
- **领域**：SQLite 多进程并发、opencode 数据目录/数据库位置。
- **排除**：非公开来源；本主题未做学术检索（理由见 2.1）。

## 3. 调研发现

### 3.1 机制已实现（opt-in）

| 位置 | 内容 |
|---|---|
| `agent-cli.ps1` L1242 | 卡面默认 `'isolate-xdg'=$false` |
| `agent-cli.ps1` L1358-1359 | 采集：字符串 `true` 才归一为 `$true` |
| `agent-cli.ps1` L2367-2368 | 透传到远程 `$body` |
| `agent-cli.ps1` L3007-3014 | 远程注入：`export XDG_DATA_HOME="$W/.xdg"` |

### 3.2 L1 验证已 PASS（E2）

- **判据**：同批 2 写任务，共享 db vs 独立 db 的墙钟比。
- **结果**：共享 `batch_wall=62.7ms`（≈2.3× 单写 = 串行化）→ 独立 `30.9ms`（≈1.15× = 真并行），**A/B=0.49 < 1.0，busy_hits=0**（原始查询输出留档见 `DEV-LOG-011` §9.4，L210-214）。
- **auth 风险排除**：B 站 `opencode.db` 的 `credential/account/account_state` 全 0 行 ⇒ 隔离不切断鉴权（同上留档）。
- **计量教训**：初版探针 300 行被 GIL 掩盖；改递归 CTE 20 万行后才显形。

### 3.3 边界（如实）

- **只隔离 data 目录**：`~/.config/opencode`（含 provider baseURL）仍共享。
- `memory.db` 以 **symlink 保留**，不随隔离分叉（`agent-cli.ps1` L3010/L3013）。
- `--continue` 同 `$W` 同 XDG，不受影响。
- **默认关闭**（opt-in）；生产 fan-out 仍优先跨站各 1（O-18 铁律）。

### 3.4 台账滞后

- OPEN-ISSUES **O-09** 原状态「—」，但机制 + L1 判据均已成立 ⇒ **已回写 `✅`**；剩余问题是「默认策略」而非「是否实现」。

### 3.5 外部社区案例锚点（2026-12-11 补做，E-7/E-8）

| # | 来源（链接见 §7） | 发布日 | 版本 | 关键结论 |
|---|---|---|---|---|
| E-7 | OpenCode 官方 Troubleshooting 文档 | 未标注（读取 2026-12-11） | current | 数据目录 `~/.local/share/opencode/`、db 为 `opencode.db`；**`OPENCODE_DB` 可覆盖数据库位置** |
| E-8 | StackOverflow #46023203 | 2017-09-03 | — | SQLite 3 WAL 多进程并发可致 database corruption（1 答，score 3） |

⇒ 外部实践与本件结论一致：隔离 db 路径是受支持的运维路径；共享 db 的多进程写存在损坏风险。

## 4. 综合分析

### 4.1 关键发现（置信度）

1. isolate-xdg 机制已实现（代码 4 处 + 卡面字段）—— ★★★★★（E1）
2. L1 判据 PASS（A/B=0.49、busy_hits=0）—— ★★★★★（E2）
3. 默认 opt-in，生产未强制 —— ★★★★★（E1）
4. 外部支持「改 db 路径」为官方能力 —— ★★★★☆（E-7）
5. O-09 台账滞后已纠正 —— ★★★★★（E1）

### 4.2 剩余问题

| 问题 | 说明 |
|---|---|
| 默认策略 | V2 fan-out 是否强制 `isolate-xdg: true`（或默认开） |
| L2/L3 端到端 | O-10（已并入 O-11）、O-11（跨站扇出 L2/L3）**已于 2026-09-12 闭环**（OPEN-ISSUES 总览表 L53-54；证据 = `test-cards/o11-fanout-readonly.md` 双站并发 `ACCEPT_OK/GOLDEN_OK`，DEV-LOG L1943）⇒ **前置依赖已解除**。⚠ v1.4 订正：Step 2 finding 2.3 回写的「均未闭环」与台账不符，以台账为准 |
| 隔离外共享面 | config 共享、memory.db symlink 的边界需显式声明 |

### 4.3 研究空白

- 未测「isolate-xdg + 跨站扇出」组合；
- 未测 `.xdg` 长期增长/清理策略。

## 5. 幻觉抑制审查（Step 2 Review）

### 5.1 引用验证（F1–F4）

**F3 降级链（三段式）**：`mcp_english-search`（522）→ `WebSearch`（成功）→ 命中 E-7；`mcp_stackexchange` 首查 0 → 放宽后 3 条 → 采用 E-8；`mcp_paper-search` 本主题**未检索**（如实登记，不冒充已检）。

**F4 引用验证表**：

| 引用 | ID/链接（§7） | 验证方式 | 状态 | 命中或差异 |
|---|---|---|---|---|
| E-7 | OpenCode Troubleshooting | WebSearch 摘要 | ✅ | 命中 db 路径与 `OPENCODE_DB` |
| E-8 | SO #46023203 | StackExchange API + WebSearch | ✅ | 命中多进程 WAL corruption 风险；与「隔离」结论一致 |

**F1**：仓内读取日 2026-12-11；外部读取日 2026-12-11（发布日见 §3.5）。**F2**：仓内现行工作树 + 行号；外部无版本者写「无版本/current」。

- 独立审查：MiniMax-M2.7（C 站 b13099），**PASS-WITH-ISSUES**（v1.1），报告见 [../_review/2026-12-11_step2.md](../_review/2026-12-11_step2.md)；**v1.2/v1.3 仅补外部锚点与 F 字段，结论未变，未重审**；**v1.4 仅订正 §4.2 的 O-10/O-11 前置状态（引台账，结论未变）**。

### 5.2 技术声明验证

| 声明 | 来源 | 状态 |
|---|---|---|
| 默认 `isolate-xdg=false` | L1242 | ✅ E1 |
| 远程 `XDG_DATA_HOME=$W/.xdg` | L3014 | ✅ E1 |
| memory.db symlink 保留 | L3010/L3013 | ✅ E1 |
| L1 并行比 0.49、busy_hits=0 | DEV-LOG-011 §9.4（L210-214） | ✅ E2 |
| auth 风险排除（全 0 行） | DEV-LOG-011 §9.4 | ✅ E2 |
| 改 db 路径是官方能力 | E-7 | ✅ 外部（E3 级） |

## 6. 对设计的输入

### 6.1 方案

- **本批不新增机制**：isolate-xdg 已实现且有 L1 证据。
- 动作：① O-09 已闭环；② 「默认策略」登记为 U-1；③ 卡面文档写明 `isolate-xdg` 适用条件。

### 6.2 约束

- 不改默认行为（跨站优先，O-18）。
- 不得隔离 `~/.config/opencode`（会切断 provider 配置）。
- `memory.db` symlink 语义保持。

### 6.3 风险

- 若默认开，`--continue` 跨 run 的 `.xdg` 需一致。
- `.xdg` 长期增长（`DEV-LOG-014` L1312 实测 opencode.db 达 180MB）需清理策略。

### 6.4 未决项登记

- **U-1 默认策略**
  - **判据**：V2 门要求「跨工作区并行卡必须隔离」或「默认开且回退开关明确」
  - **触发条件**：O-10/O-11 的 L2/L3 验证批
  - **当前倾向**：保持 opt-in，卡面文档强制声明适用条件
  - **证据等级**：E4
- **U-2 `.xdg` 清理**
  - **判据**：给出保留/清理规则（按工作区生命周期）
  - **触发条件**：首次长期并发运行后
  - **当前倾向**：随工作区归档清理
  - **证据等级**：E4

## 7. 参考文献

**仓内**
- `ops/station-bin/agent-cli.ps1`（isolate-xdg 4 处 + memory.db L3010/L3013；现行工作树）
- `docs/DEV-LOG-011-d6-agent-standard.md` §9.4（L1 判据 + auth 排除）
- `ops/station-bin/_bs1_iso.py`（验证探针）
- `spec/d6-agent-standard/BLINDSCAN-v2-orchestration.md` §1

**外部（读取日 2026-12-11）**
- E-7 OpenCode Troubleshooting：https://docs.opencode.ai/docs/troubleshooting/
- E-8 StackOverflow #46023203：https://stackoverflow.com/questions/46023203/sqlite-3-wal-mode-multiple-processes-frequently-corrupting-database

---
**Review 签字**: MiniMax-M2.7（C 站 b13099）· 2026-12-11 · **PASS-WITH-ISSUES**（findings 已修订）· 报告见 [../_review/2026-12-11_step2.md](../_review/2026-12-11_step2.md)
