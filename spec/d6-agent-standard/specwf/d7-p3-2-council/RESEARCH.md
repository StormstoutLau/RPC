# 调研：D7-P3-2 多判官编排（Council 实跑）

---
id: d7-p3-2-council-RESEARCH
type: design
version: 1.0
status: draft
date: 2026-12-13
depends: [d6-agent-standard-OPEN-ISSUES, d6-agent-standard-D7-PROTOCOL-CONCLUSION-CONTRACT, d7-p3-1-permissions-DESIGN]
upstream: null
---

> **Feature**: O-191 · D7-P3-2 编排层 —— 多判官调度（站上路径从 `judges=1` 到 `judges=N`）
> **Spec 步骤**: Step 1（调研）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）

## 1. 调研目标

1. 「多判官未落地」到底缺哪一层：合并器缺、调度缺、还是 schema 缺？（三者分开取证）
2. 判官池在**当前实况**下能凑出几个**不同 id** 的判官（A 站失联下）？
3. 哪些既有门/留痕（自审、租户、敏感度、L1、盲判面）在 N 判官下**必须逐判官重过**，而不是只过一次？

## 2. 调研方法

### 2.1 取证方式

| 方式 | 用途 |
|---|---|
| 仓内读码 | `agent-cli.ps1` 的 `Invoke-Review` 全链、`Merge-JudgeFindings`、`Select-Reviewer`、`JUDGE_TABLE` |
| 夹具清点 | `_fm_golden_test.ps1` 的 `ak-*` / `sel-*` 断言（不采信文档声称值，逐条 grep） |
| 契约对读 | `D7-PROTOCOL-CONCLUSION-CONTRACT.md` §3 三分类与规模口径 |
| 站上实测 | B 站 `openrouter.key` / `opencode`+`claude` CLI；C 站 `:8080/v1/models` 与进程表（2026-12-13） |

### 2.2 调研范围

- **代码面**：`ops/station-bin/agent-cli.ps1` 的 review 路径（L6631-7200）。
- **真值面**：`agent-cli-lib/10-tables.ps1` 的 `JUDGE_TABLE`。
- **排除**：A2A 第三方异构（路线总表 §4.5 非范围）；A 站判官（O-195 失联，不可用）。

## 3. 调研发现

### 3.1 合并器已就绪（**不是**缺口）

`Merge-JudgeFindings`（L6360-6417）的形态已经是 N 判官：

| 事实 | 证据 |
|---|---|
| 入参是数组 | `param([object]$Verdicts)`，`$judges = @($Verdicts)` |
| 显式报规模 | 输出 `judges = $nj` / `opinions` / `anchors` |
| 三分类已定义 | `unique`（n≤1）/ `disagreement`（hit 分歧）/ `consensus`（同锚点同 hit） |
| 锚点归一已收口 | 键走 `Get-AnchorKey`（`D7-CC #7`） |
| 离线已被喂过 N>1 | 夹具 `ak-2`~`ak-5`（`ak-5` = 两判官变体写法 ⇒ 1 锚点 consensus judges=2） |

⇒ **合并语义本身不需要改**。缺口在**调度**（谁去调 N 次）与**留痕 schema**（怎么记 N 份）。

### 3.2 缺口精确定位：三处单值假设 + 一处接线钉

| # | 位置 | 现状 | N 判官下必须改 |
|---|---|---|---|
| G1 | L6966 | `merged = (Merge-JudgeFindings -Verdicts @($judgeObj))` —— **恒单元素** | 收集 N 个 verdict 后一次喂入 |
| G2 | L7131-7135 | `metadata.judge_alias` / `judge_model` **单值** | 需 `judges[]` 数组（每判官 alias/id/elapsed/call_code/retries） |
| G3 | L7122-7136 | `output.score/pass/conclusion` **单判官** | 需定义聚合口径（主判官 or 多数）并显式登记 |
| G4 | L7055-7119 | `blind` 段**单段**（`input_manifest` 数组当前仅 1 条 assertions） | 每判官各自一份盲判面事实 |
| G5 | 夹具 L1918 | 钉住 `@($judgeObj)` 单元素接线 | 该断言应升级为 `@($verdicts)`（否则实现改了夹具先红） |

⚠ **门链（L6651-6760）当前全是单判官语义**：租户门、敏感度门、L1 门、自审门都只对**一个** judge 求值。
⇒ N 判官时**必须逐判官重过**（尤其自审门与敏感度门：不同判官的 egress/compliance/同名关系都不同）。
**不能**只过第一个判官就复制结论 —— 那正是"把两件事说成一件"。

### 3.3 判官池实况（2026-12-13 实测）

`JUDGE_TABLE`（`10-tables.ps1` L130-141）6 别名 ⇒ **4 个不同 id**：

| alias | id | type | 站 | egress | 可用性（实测） |
|---|---|---|---|---|---|
| `ultra` | `openrouter/nvidia/nemotron-3-ultra-...:free` | egress | B | true | ✅ B 站 `openrouter.key` 在（9-21 落盘） |
| `free-1m` | 同上 **同 id** | egress | B | true | ⚠ **与 ultra 同 id ⇒ 不得同时入选**（同模型审两次 ≠ 两判官） |
| `main` | `main-opencode-cli` | local | B | false | ✅ B 站 `/usr/local/bin/opencode` + `claude` 均在 |
| `commercial` | `commercial` | http | — | true | ⚠ ENV 注入（K/base 由调用方给）⇒ 无 ENV 时不可用 |
| `m27` | `local/m27-q4ks` | http-local | C | false | ⚠ C 站 `:8080/v1/models` **空** + 无 llama-server 进程 ⇒ 需按需 load |
| `rpc-v4flash` | `cluster-v4flash` | http-local | C | false | ⚠ 同上 |

**结论**：A 站失联下，**可即时用 2 个**（`ultra` + `main`，均在 B 站）；
要凑 3 个需先给 C 站 load 引擎（`m27` 或 `rpc-v4flash`）——本批实跑按 2 判官起步，3 判官列为可选实测。

### 3.4 既有夹具覆盖面（逐条 grep 清点）

| 组 | 条数 | 覆盖 |
|---|---|---|
| `ak-1`~`ak-6` | 6 | `Merge-JudgeFindings` 三分类 + 规模字段 + 空集 + `Get-AnchorKey` 接线（含 N=2 端到端） |
| `sel-1`~`sel-11` | 11 | `Select-Reviewer` 排除同名 / 跨档优先 / 稳定序 / fail-closed / 先换后拒 / 留痕 |
| **N 判官调度** | **0** | ★ 没有任何用例覆盖"调 N 次 + 逐判官过门 + 汇总" —— 这就是本批要补的 |

`Select-Reviewer` 的排序（`prefer > cross_tier > alias`）已是**可复现的全序** ⇒ 取 top-N 天然有定义，无需新排序逻辑。

### 3.5 契约口径（已有，不新增语义）

`D7-PROTOCOL-CONCLUSION-CONTRACT.md`：

- L83：**单判官 ⇒ 只可能 unique，且必须同时报 `judges=1`** —— 不许渲染成"多家共识"
- L103-104：**多判官编排属 D7-P3-2**；站上当前只跑 1 个，故分类必然 unique
- L316：`judges=2 / opinions=2 / anchors=2` 明示【共识结构性不可能】—— 可数 ≠ 有共识

⇒ 本批**不改契约语义**，只把"站上恒 1"这个事实变成"站上可 N"，并保证 N>1 时规模字段如实。

### 3.6 成本与覆盖率

- 现状 review 覆盖率实测 **2/246**（路线总表 L830 一带）——多判官会把单次成本 ×N。
- ⇒ **默认必须仍是 1**（不破坏现网、不放大成本）；多判官走**显式开关**（同 `AGENT_ADJUDICATOR_TENANT` 的"默认关"纪律）。

## 4. 缺口结论（本批最小集合）

1. **调度**：`Invoke-Review` 内把"选 1 个 → 调 1 次"改为"选 N 个（去重 id）→ 逐判官过门 → 调 N 次 → 汇总"。
2. **门**：租户/敏感度/L1/自审四门**逐判官求值**（任何一门拒 ⇒ 该判官不得入选；全部拒 ⇒ fail-closed 退出）。
3. **留痕**：`review.json` 增 `judges[]`（每判官 alias/id/elapsed/call_code/retries/status）；`merged` 喂 N 个成功 verdict；`output` 聚合口径显式写进 schema。
4. **盲判面**：N 判官时每判官各自盲判 → 各自 `input_manifest` / `prompt_sha256`（**不得**共享一份冒充）。
5. **fail-closed**：部分判官失败 ⇒ 成功数如实报（`planned` vs `succeeded`），不得把"2 个里 1 个失败"读成"一致通过"。
6. **夹具**：L1918 接线钉升级 + 新增 N 判官调度用例（含去重同 id、部分失败、全失败）。

## 5. 未实测与边界（如实登记）

- **A 站判官**：O-195 失联 ⇒ 不可用；三站判官池的完整实测待恢复后补。
- **C 站 `m27`/`rpc-v4flash`**：需按需 load 才可用（零自加载）⇒ 本批实跑若用则先 load，事后按纪律确认 halogen 状态。
- **`commercial`**：ENV 未注入 ⇒ 本批不纳入实跑。
- **同 id 去重**：`ultra`/`free-1m` 同 id 已识别；**同族不同 id**（如两个 Qwen 微调）**本层判不了**（族表不在站上，同 `D7-P3-1` 边界）⇒ 只能去重 id，族级去重留在本仓 `agent_pair_audit.py`。
- **延迟**：N 判官串行调用 ⇒ `elapsed_s` 线性增长；本批不引入并行（站上并发/锁未验证，风险大于收益）。
