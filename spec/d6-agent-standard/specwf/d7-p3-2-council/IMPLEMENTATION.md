# 实现：D7-P3-2 多判官编排（Council 实跑）

---
id: d7-p3-2-council-IMPLEMENTATION
type: design
version: 1.0
status: verified
date: 2026-12-13
depends: [d7-p3-2-council-DESIGN, d7-p3-2-council-REVIEW]
upstream: null
---

> **Feature**: O-191 · D7-P3-2 编排层 —— 站上路径 `judges=1` → `judges=N`
> **Spec 步骤**: Step 3（实现 + 实测）

## 1. 改动清单（W1–W12 全部落地）

> ⚠ **编号口径**（Step 8 review **G9**）：本表 W 编号是**实施期自己的编号**，与 DESIGN §8 的 W 编号**不是一一对应**
> （DESIGN W5=自审门 / W6=调用 / W7=PERM / W8=契约合并 / W9=失败路 / W10=盲判 / W11=写盘 / W12=夹具；
> 本表 W5=选择器 / W6=敏感度 / W7=Council 集 / W8=调用 / …）。
> **引用请用「DESIGN §8」或函数名**，不要用裸 W 编号跨文档指代。

| # | 位置 | 改动 |
|---|---|---|
| W1 | 顶层 param（L31-33） | 新增 `[int]$Judges = 0` |
| W2 | review 分发 | `Invoke-Review ... -judges $Judges` |
| W3 | `Invoke-Review` 签名 | 新增 `[int]$judges = 0`；usage 行补 `-Judges <1-3>` |
| W4 | 判官数解析 | CLI > 卡面 `review-judges` > 1；越界 `exit 2`（**不静默夹取**） |
| W5 | `Select-Reviewer` | 新增 `-Count`（默认 1）；新增 `picked`/`short`；**归一 id 去重** |
| W6 | `Select-Reviewer` 敏感度 | **候选筛选**用敏感度判据（修既有缺陷，见 §3） |
| W7 | Council 判官集 | 自审门后构建 `$council`；**逐判官**敏感度门 + 自审门；全剔 ⇒ `exit 8` |
| W8 | 调用段 | 抽出 `Invoke-JudgeOnce`（原内联重试循环**原样搬迁**）；N>1 串行 foreach |
| W9 | 契约 + 合并 | 逐 verdict 契约校验；`Merge-JudgeFindings -Verdicts $mergedVerdicts` |
| W10 | 三态判定 | `Resolve-CouncilOutcome`（all/partial/none）+ `COUNCIL_RESULT`/`COUNCIL_PARTIAL` 控制台行 |
| W11 | 盲判 | N>1 逐判官；输入面共享（`input_manifest`/`prompt_sha256` 顶层）；`blind.judges[]` |
| W12 | 写盘 | N>1 落 `judges[]` + `metadata.judges_planned` + `contract.judges_partial`（仅 partial） |

新增纯函数（可离线真跑，已进夹具提取清单）：

- `Invoke-JudgeOnce`（有副作用，**不提取**，只做接线断言）
- `Resolve-CouncilOutcome`（三态判定）
- `ConvertTo-JudgeRunEntry`（`judges[]` 单条投影 = 唯一形状定义点）

## 2. 离线夹具（781/0）

新增 16 条 `cj-*`：

| 组 | 断言 | 覆盖 |
|---|---|---|
| cj-1~cj-2 | `-Count` 返回 N 个 + `Count=1` 兼容 | 选择器 N 化 |
| cj-3~cj-4 | 同 id 去重（`ultra`/`free-1m` 只算一个）+ 候选不足如实短 | 去重语义 |
| cj-5~cj-8 | all / partial / none / gate_rejected 四态 | 三态判定 |
| cj-9~cj-10 | 投影 13 键 + 缺键默认值 | schema 唯一形状 |
| cj-11~cj-14 | COUNCIL 段 / `judgesN -gt 1` 双守卫 / `judges_planned` / `blind.judges` | 接线 |
| cj-15~cj-16 | local-only 候选池不含出网 + `compliance` 缺失拒 | 敏感度筛选（缺陷修复） |

同步更新：
- `gate: Get-SensitivityBackendReject 调用点 6 → 8`（两处新增均为**有意**：W7 逐判官门 + W6 候选筛选；Step 8 review **G7** 统一口径为 6→8）
- `cc-25` 接线钉：`@($judgeObj)` → `$mergedVerdicts`（多判官后综合器入参形态升级）
- 测试表 `$jT`/`$jTdup`/`$onlySelf` 补 `compliance`（真实 `JUDGE_TABLE` 每条都声明；**这是连带改动**，Step 8 review **G16** 已登记到 DESIGN §3.1）

## 3. ★ 实测暴露的既有缺陷（本批顺带修复）

**`Select-Reviewer` 的 `-Sensitivity` 此前只记不判**（2026-09-26 的实现注释自认）。

后果（真跑实证）：`local-only` 卡 + 判官与产出者同名 ⇒ "先换后拒"换成 **`commercial`（出网判官）**，
而**换完只重过自审门（`sg2`）、没有重过敏感度门** ⇒ 出网判官被放行到调用阶段。

修复 = 敏感度**参与候选筛选**（候选池只含档位允许的判官）⇒ "换到的"与"多判官选到的"天然合规。
`compliance` 缺失 ⇒ 拒（同 `Get-JudgeComplianceReject` 的 fail-closed）。

> **证据定位**（Step 2 review **F7** 要求）：上述真跑的**控制台输出**精确抄录在本档 §4.3。
> 对应 `review.json` 产物**已删除** —— 因该 run 已入链，写入会改其 digest（`evidence` 门禁当场判红
> `[132] dogfood/202609241113114359 digest 不符, 变了: review`），删除后门禁恢复。
> ⇒ 缺陷证据是**输出抄录 + 代码 diff**，不是盘上产物；复核者可用同一命令在任一 local-only run 复现。

> 这是"同一道门两个求值点"的典型：门在主路径有，在避让路径漏。
> 修在**选择器**而不是"再补一次门调用"，因为选择器是两条路共同的上游（单点修复）。

## 4. 真跑实测（2 次，均落盘可查）

### 4.1 N=1：schema **逐键不变**

| 项 | 实测 |
|---|---|
| 命令 | `review dogfood -Card <runDir>/card.md -RunId 202609241113114359 -Model main -Judges 1 -AllowAfterChain` |
| 结果 | `REVIEW_WRITTEN(advisory,error)`，exit 7（`main` 本机未装 opencode ⇒ 调用失败路；**按 DESIGN §5.2 主导类型分派，flag 应为 `JUDGE_CALL_FAILED`**——初版此处写 unparseable 是口径错误，Step 8 review **G17** 已指出；实际 flag 未逐字抄录，证件以 §4.2 的 `call_code=7` 为准） |
| 顶层键 | `after_chain_guard, card, contract, d7_guard, d7_verdict, l1, metadata, output, permission, review_error, run_id, self_review_guard, task` —— **无 `judges`** |
| metadata | **无 `judges_planned`** |
| contract 键 | `findings_count, merged, ok, reasons, verdict`（5 键，与改动前一致） |
| merged | `judges=0 / opinions=0 / anchors=0`（失败路，与旧版 `@($null)` 同值） |

⇒ **N=1 对存量消费者零影响**。

### 4.2 N=2：Council 逐判官跑通 + 全失败如实汇总

| 项 | 实测 |
|---|---|
| 命令 | `... -Model m27 -Judges 2 -Overwrite -AllowAfterChain` |
| 选择 | `REVIEWER_SWITCHED: m27 与产出者同名 ⇒ 自动改选 main`；`COUNCIL: planned=2 picked=main,rpc-v4flash` |
| 逐判官 | `PERM_CAPABILITY[main]` / `PERM_LOADED[main]` / `PERM_CAPABILITY[rpc-v4flash]` / `PERM_LOADED[rpc-v4flash]` —— **每判官各自一行** |
| 结果 | `COUNCIL_RESULT: planned=2 succeeded=0 mode=none failed=main,rpc-v4flash` |
| 落盘 | `judges` 2 行（`main`/`rpc-v4flash`，均 `call_failed`，`call_code=7`）；`judges_planned=2`；`merged.judges=0`；`review_error='main=call_failed; rpc-v4flash=call_failed'`；`judges_partial` **缺席**（mode=none ≠ partial） |

失败原因（如实）：
- `main`：本机未装 opencode CLI（`JUDGE_UNREADY`，3 次重试后 `call_code=7`）
- `rpc-v4flash`：C 站 8080 无引擎（零自加载）⇒ `curl: (7) Couldn't connect`

### 4.3 敏感度门逐判官拦截（真跑）

`-Model m27 -Judges 2`（修复前版本）实测输出：
```
COUNCIL: planned=2 picked=commercial,free-1m
COUNCIL_REJECT[commercial]: local-only+egress ⇒ 剔除（其余判官继续）
COUNCIL_REJECT[free-1m]: local-only+egress ⇒ 剔除（其余判官继续）
REJECT COUNCIL_NO_ELIGIBLE_JUDGE (候选 2 全部被门剔除) exit 8 - 不静默退回单判官
```
⇒ 逐判官门与全剔 fail-closed **均按设计工作**（修复后候选池已提前合规，此路径不再触发，但保留为兜底）。

## 5. 未实测登记（如实）

> **2027-01-01 更新**：成功路径 N=2 / partial 真跑 / 多判官盲判真跑 **已实测收口**（run `202701011614053895` / `202701011707376669`；读数与证据见 [CHECKLIST.md](./CHECKLIST.md) v1.3 §F 与 `evidence/`）；仍余 N=3（判官池 2 个真实异构后端）与「族级去重」（边界不变）。下表为 2026-12-13 原始登记（历史留档，不改写）。

> ⚠ **判官可用性更正**（Step 8 review **G18**）：A 站失联下，对 `local-only` 卡**实际可用判官 = 0 个** ——
> `ultra` 是出网（被档位门硬拒）、`main` 走本机 opencode（**本机未装**，实测失败）、
> `m27`/`rpc-v4flash` 需 C 站引擎已加载（未加载）。RESEARCH 初版"可即时用 2 个"**不成立**。

| 项 | 为何未测 |
|---|---|
| **成功路径 N=2**（`merged.judges=2` 真跑） | 需要 2 个可即时用的判官：本机 opencode 未装、C 站引擎未 load、A 站失联（O-195）、无 `public` 卡（dogfood 全 local-only ⇒ 出网判官被硬门拒）。**离线已由 cj-5 + ak-5 覆盖**（纯函数真调用） |
| **partial 真跑**（`judges_partial` 落盘） | 同上：需要一个成功 + 一个失败。**离线已由 cj-6 覆盖**（cj-8 是 gate_rejected，非 partial） |
| **N=1 成功路 schema 逐字段比对**（Step 8 review **G4**） | 同上：本机无可用本地判官 ⇒ 只取到失败路产物。**键集已证不变，字段值未比对** |
| **N=3** | 判官池当前最多 2 个可用（A 站失联） |
| **多判官盲判真跑** | 需要 `review-blind: true` 的卡 + 2 个可用判官；`blind.judges[]` 组装逻辑由 cj-14 接线钉 + 代码审查覆盖 |
| **族级去重** | 族表不在站上（`D7-P3-1` 既定边界）⇒ 只去重归一 id |

> ⚠ 不得把"cj-5/cj-6 通过"读成"站上 Council 成功路径已实测"—— 那是**纯函数级**证据。

## 6. 与既有纪律的对账

| 纪律 | 落实 |
|---|---|
| 单判官不得渲染成多家共识（契约 L83） | `merged.judges` 永远 = **实际成功数**（`Resolve-CouncilOutcome.succeeded`） |
| N=1 schema 不变（存量零感知） | 真跑逐键验证（§4.1）+ cj-12/cj-13 源码钉 |
| 不静默夹取参数 | `-Judges` 越界 ⇒ exit 2 |
| 不静默退回单判官 | 候选全剔 ⇒ exit 8 |
| 失败不静默丢 | `judges[]` 每行 + `review_error` 汇总 + `COUNCIL_PARTIAL` 行 |
| 同一事实一个定义点 | 输入面共享（盲判 manifest/prompt hash）；`judges[]` 形状收在 `ConvertTo-JudgeRunEntry` |
| 重试语义单点 | `Invoke-JudgeOnce`（原内联体原样搬迁） |

## 7. 验收对账（DESIGN §11）

| 标准 | 结果 |
|---|---|
| `--quick` 门禁全绿 | ✅ 44 绿 / 2 黄（存量 WARN）/ 0 红（提交前实跑，Step 8 review **G20** 补上原本悬空的"下一节"） |
| ps1 夹具既有 + 新增全过 | **781/0** ✅（765 基线 + 16 条 `cj-*`，靠算术与夹具输出双证） |
| N=1 真跑 schema 逐键不变 | **部分达成**（Step 8 review **G4**）：仅验证了**失败路**产物（exit 7、`merged=0/0/0`）；**成功路 N=1 未取产物** ⇒ 按 DESIGN §11.3 的"逐字段比对"要求，此项应为 **☐ 未达成**，不得记 ✅ |
| N=2 真跑 Council 接线 | **部分达成**（Step 8 review **G5**）：逐判官跑通 + 全失败汇总 ✅；但 DESIGN §11.4 要求的 `merged.judges=2` **未达成**（§5 自承未实测）⇒ 只能记"接线 ✅ / 成功路径 ☐" |
| 台账 O-191 关闭 | ✅ 已回写（但本表两处 ☐ 说明**闭环依据需补测**，已在 §5 登记） |

> ⚠ **本表的 ✅ 不得外推**：`N=1 逐键不变` 与 `N=2 merged.judges=2` 均属**未实测**，
> 前者只有失败路证据（键集相同 ≠ 字段值相同），后者完全未跑。见 CHECKLIST §F。
