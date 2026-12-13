# 设计：D7-P3-2 多判官编排（Council 实跑）

---
id: d7-p3-2-council-DESIGN
type: design
version: 1.0
status: verified
date: 2026-12-13
depends: [d7-p3-2-council-RESEARCH, d6-agent-standard-D7-PROTOCOL-CONCLUSION-CONTRACT, d7-p3-1-permissions-DESIGN, d7-p3-2-council-REVIEW]
upstream: null
---

> **Feature**: O-191 · D7-P3-2 编排层 —— 站上路径 `judges=1` → `judges=N`
> **Spec 步骤**: Step 2（设计）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)

## 1. 目标与非目标

### 1.1 目标

1. 站上 `review` 可一次跑 N 个**不同 id** 的判官，N 个 verdict 喂既有 `Merge-JudgeFindings`。
2. **N=1 行为与当前逐字相同**（schema 不新增键、门链不变、退出码不变）。
   ⚠ **一个有意的例外**（Step 4 review F6）：**自审避让的候选集**因 §3.2 的敏感度筛选而**收紧**（`local-only` 卡不再能换到出网判官）。这是**安全修复**而非回归：旧行为是“换到出网判官后**不再过**敏感度门”。**schema/正常路径/退出码仍逐字不变**；`sel-1~sel-11` 全过（它们均为 `public` 场景）。
3. 每判官各自过门（敏感度 / 自审）与各自留痕（capability / snapshot / loaded_match / blind）。
4. 部分失败**如实报**（`planned` vs `succeeded`），不得读成"一致通过"。

### 1.2 非目标（明确不做）

| 项 | 理由 |
|---|---|
| 并行调用【**能力边界**：站上并发/锁未验证】 | 串行是真值风险最低的形态；并行会把"多判官"变成新故障面 |
| 默认 N>1【**政策**】 | 成本 ×N；覆盖率仅 2/246 意味着现在**就没跑多少次**，默认多判官会进一步括大单次成本、压低将来覆盖率 ⇒ 默认 1（Step 4 review F15 补因果链） |
| 族级去重【**职责外**】 | 族表不在站上（`D7-P3-1` 既定边界）⇒ 只去重**归一 id**；族级留在本仓 `agent_pair_audit.py` |
| 多判官共识的**语义**仲裁【**职责外**】 | 契约 §3 明确：本层只做**位置对齐 + 三分类**，语义判断未做（契约 §未实测登记 6） |
| 改 `Merge-JudgeFindings`【**无需做**】 | 已就绪（N 支持 + `Get-AnchorKey` 归一 + 规模字段）⇒ 零改动 |

> **被拒方案（架构级，Step 4 review F18）**：在 `Invoke-Review` **外**再包一层 `Invoke-ReviewCouncil` 循环调用 N 次
> —— 否决理由：会把「L1 门 / 产物读取 / prompt 构造 / 写盘」重复 N 遍（N 份 `review.json` 或手工拼装），
> 且 `merged` 需跨调用合并 ⇒ **制造第二套写盘与合并路径**（本仓头号失败形态）。
> 代价：外层循环"看起来改动更小"，但 schema 一致性只能靠约定，无法被单点钉住。

## 2. 接口面

### 2.1 CLI 与卡面

| 来源 | 键 | 优先级 | 值域 |
|---|---|---|---|
| CLI | `-Judges <int>` | 1（最高） | 1–3；越界 ⇒ `exit 2` |
| 卡面 front-matter | `review-judges: <int>` | 2 | 同上 |
| 缺省 | — | 3 | **1**（逐字保持现网） |

- `-Model` 语义**不变**：首选判官 alias。N>1 时它只是 `picks[0]` 的**偏好**（`Select-Reviewer` 的 `prefer` 排序项），不是强制。
- **上限 3** 的理由：判官池现存 **5** 个不同 id（`ultra`/`free-1m` 同 id 去重后；A 站失联下对 local-only 卡**实际可用 0 个**，见 RESEARCH §3.3）⇒ 3 已覆盖"三站各一"的意图；再高只是成本放大（Step 8 review G6 修正计数）。

### 2.2 输出

- 退出码**全部沿用现状**：成功 0 · **参数/usage 校验 2**（既有码，本批只复用）· 卡/runDir 缺 3 · 档位拒 4 · L1 拦 5 · 自审拦 8 · after-chain 9。
  ⚠ `-Judges` 的**哨兵值 0 = 未指定**（按 CLI > 卡面 > 1 解析），**不属于**值域 1–3 的越界；只有显式传入 `≤01` 或 `>3` 才 exit 2。
  ⚠ **码表补全**（Step 8 review **G13**）：**7 = 判官调用失败/advisory 路**（`review` 为 advisory，写盘成功但评审未得出可用结论时以 7 告知；原文“全部沿用现状”未列出它，为遗漏）。
- 新增控制台行（N>1 时）：
  - `COUNCIL: planned=N picked=<a,b,...>`
  - `COUNCIL_PARTIAL: planned=N succeeded=M failed=<x,...>`（仅部分失败）
  - ~~`COUNCIL_DONE: judges=M consensus=<n> disagreement=<n> unique=<n>`~~
    ⚠ **未按此落地**（Step 8 review **G12**）：实现为 `COUNCIL_RESULT: planned=/succeeded=/mode=[/failed=]`。理由：三分类计数已在 `review.json.contract.merged`（机读正本），控制台不再重复一份（避免“同一事实两个输出点”）；`COUNCIL_PARTIAL` 保留（它是警告不是统计）。

## 3. 判官选择（`Select-Reviewer -Count`）

### 3.1 扩展而非新建

`Select-Reviewer` 增 `-Count`（默认 1）：

- 返回新增 **`picked`** = 已排序候选的**前 N 个**（`@{alias;id;egress;cross_tier;prefer}` 数组）。
  （Step 8 review **G11**：正文原写“`picks`”，代码实际返回键为 **`picked`**；`$picks` 仅是函数内部变量）。
- `Count=1` 时 `alias`/`id` 仍取 `picked[0]` ⇒ **sel-1~sel-11 全部通过**（返回值只增不改）。
  ⚠ **但夹具需连带补字段**（Step 8 review **G16**）：因 §3.2 敏感度参与候选筛选，测试表 `$jT`/`$jTdup`/`$onlySelf` 必须补 `compliance`（真实 `JUDGE_TABLE` 每条都有）。**“原样通过”不成立，准确说法是“断言不变、测试数据补齐”**。
- **去重按归一 id**（复用函数内既有 `$key` 归一）：同一 id 只保留排序最靠前者（`ultra`/`free-1m` 同 id ⇒ 只留一个）。
- 候选不足 N：`picks` 如实短（`ok=true` 但 `short=true`），由调用方决定（见 §5.2）。

> **被拒方案**：新建 `Select-ReviewerSet` 复制排序逻辑 —— 违反"同一事实一个定义点"（排序口径会出现两份）。

### 3.2 ★ 敏感度参与候选筛选（实测暴露的既有缺陷，实施期追加）

原实现（2026-09-26）的 `-Sensitivity` **只记不判**。真跑实证其后果：

```
local-only 卡 + 判官与产出者同名
  ⇒ "先换后拒" 换成 commercial（出网判官）
  ⇒ 换完只重过自审门（sg2），**没有重过敏感度门**
  ⇒ 出网判官被放行到调用阶段
```

⇒ 修在**选择器**（两条路共同的上游）：候选池只含档位允许的判官；`compliance` 缺失 ⇒ 拒。
**不回退**为"在避让路径再补一次门调用"—— 那会制造第二个求值点（同一道门两处定义）。

> ⚠ 这条与 §4.1 的"逐判官敏感度门"**不重复**：§4.1 是**调用侧**的最终校验（兜底），
> 本条是**候选侧**的准入（源头）。两道都在，是因为"候选侧"可能被绕过（手写 alias），
> 而"调用侧"不能靠候选侧的自律。

## 4. 门链 N 化

### 4.1 逐判官 vs 单次

| 门 | 求值次数 | 依据 |
|---|---|---|
| 租户门（`Resolve-AdjudicatorTenantGuard`） | **1 次** | 与判官无关（producer ↔ adjudicator tenant），且位于最前（省出网） |
| L1 门（`Resolve-L1Gate`） | **1 次** | run 级事实，与判官无关 |
| after-chain 门 | **1 次** | run 级事实 |
| 敏感度门（`Get-SensitivityBackendReject` + `Get-JudgeComplianceReject`） | **逐判官** | `egress`/`compliance` 是表里**每判官**的字段（`ultra`=出网 vs `main`=本地，结论不同） |
| 自审门（`Resolve-SelfReviewGuard`） | **逐判官** | 每个判官与 producer 的同名关系不同 |
| 提示词 block/scrub（`Resolve-ReviewPrompt`） | **1 次** | 提示词文本与判官无关（`Build-JudgePrompt` 不吃 judge） |

### 4.2 被门剔除的判官

- 敏感度门拒 ⇒ 该判官**从候选剔除**，记 `rejected[]`（含原因），继续用其余判官。
- 自审门判 `self` ⇒ 该判官剔除（`Select-Reviewer` 本已排除同名，此处是**兜底断言**）。
- **剩余 = 0** ⇒ fail-closed，**一律 `exit 8`**（Step 8 review **G3**：实现与真跑均为 8，原文“按最后一道门分派 4/8”与代码不符且退出码是对外契约，故**以实现为准改文档**）；门别由 `COUNCIL_REJECT[alias]: <原因>` 行**逐条区分**（不依赖退出码承载门别）。
- ⚠ N=1 时**保持"先换后拒"原逻辑**（`switchedFrom` 留痕 + `sg2` 重过门）—— 那是 sel 系列夹具钉住的行为，不动。

## 5. 调用与失败语义

### 5.1 串行调用

**正式签名**（Step 8 review G29：原文只有伪代码多值赋值，无法与代码核对）：

```powershell
function Invoke-JudgeOnce {
    param([hashtable]$Judge, [string]$Prompt, [int]$TimeoutS, [hashtable]$TrimProfile = $null)
    # returns @{ raw; call_code; retries; elapsed_s; error; facts }
}
```

```
foreach pending in $council:                     # 串行，N≤3
    $once = Invoke-JudgeOnce -Judge <judge> -Prompt <prompt> -TimeoutS <rt> -TrimProfile <tp>
    $obj  = ConvertFrom-JudgeOutput -raw $once.raw
    $judgeRuns += @{ alias; id; status; obj; call_code; retries; elapsed_s;
                     capability; snapshot_status; loaded_match; error }
```

**字段映射**（Step 8 review G28 —— 中间形状与 `judges[]` 投影的对应）：

| 中间形状（`$judgeRuns` 项） | `ConvertTo-JudgeRunEntry` 输出（13 键） | 来源 |
|---|---|---|
| `alias` / `id` | `alias` / `id` | 选择器 |
| `status`（ok / call_failed / unparseable / gate_rejected） | `status` | 调用结果 |
| `obj.verdict` | `verdict` | 逐判官契约校验循环写入 |
| `@($obj.findings).Count` | `findings_count` | 同上 |
| `Test-ConclusionContract` 结果 | `contract_ok` / `contract_reasons` | 同上 |
| `call_code` / `retries` / `elapsed_s` | 同名 | `Invoke-JudgeOnce` 返回 |
| `capability` | `capability` | `Get-JudgeCapability`（逐判官） |
| `snapshot_status` / `loaded_match` | 同名 | `Get-ReviewLoadedSnapshot` + `Resolve-LoadedMatch`（逐判官） |
| `error` | **不投影**（只汇入失败路 `review_error`） | 设计选择：避免把临时错误串当稳定 schema |

- `Invoke-JudgeOnce` = **从现有 `review` 内联重试循环原样抽出**（3 次调用重试 + 1 次 JSON 重试），逻辑不变 ⇒ 单判官路径行为不变。
- prompt / `trimProfile`（按判官 `type`）/ `rt`：prompt 构造**一次**共享；`trimProfile` **逐判官**计算（`egress` 与 `local` 档位不同）。

### 5.2 fail-closed 语义（核心）

| 情形 | 语义 | 落盘 |
|---|---|---|
| `succeeded == planned` | 全成功 | `merged.judges = planned` |
| `0 < succeeded < planned` | **部分成功**：按成功者合并；失败者逐个登记 | `judges[].status` + `contract.judges_partial={planned,succeeded,failed[]}` + 控制台 `COUNCIL_PARTIAL` |
| `succeeded == 0` | 走**现有失败路**（`review_error` 汇总每判官的 `status`）；flag 按**主导失败类型分派**：全部传输层失败 ⇒ `JUDGE_CALL_FAILED`，全部解析失败 ⇒ `JUDGE_OUTPUT_UNPARSEABLE`，混合 ⇒ 两者都落（Step 4 review F13） | 同现状（含 l1/contract/self_review_guard 段） |
| `eligible < planned`（门剔除） | 按 `eligible` 实跑；`planned` 仍报**用户意图值**，`eligible` 另报 | `judges[]` 含被剔者的 `status='gate_rejected'` |

⚠ **硬纪律**：`merged.judges` 永远 = **实际参与合并的成功 verdict 数**，绝不写成 `planned`。这是"单判官不得渲染成多家共识"（契约 L83）的 N 版对称条款。

### 5.3 主结论（`output` 段）

- 取 **picks 顺序第一个成功判官**的 `score/pass/evidence/flags_hit/conclusion`（保持向后兼容）。
- `metadata.judge_alias`/`judge_model` 同步取该判官（下游消费者照旧可读）。
- N>1 时新增 `metadata.judges_planned` 与顶层 `judges[]`（§6）。

> **被拒方案**：按多数票重算 `pass` —— 契约 §3 明写"显式分类而非多数投票"；重算 = 在编排层偷偷引入第二套裁决语义。

## 6. 留痕 schema

### 6.1 N=1（逐字不变）

`review.json` 键集与当前完全一致；**不新增任何键**（存量消费者零感知）。

### 6.2 N>1（新增，且只在 N>1 时出现）

```jsonc
{
  "metadata": { "judge_alias": "...", "judge_model": "...", "judges_planned": 2, ... },
  "judges": [
    { "alias": "ultra", "id": "openrouter/...", "status": "ok|unparseable|call_failed|gate_rejected",
      "elapsed_s": 12, "call_code": 0, "retries": 0,
      "verdict": "accept|revise|reject|uncertain", "findings_count": 3,
      "contract_ok": true, "contract_reasons": [],
      "capability": { "transport": "egress", "tools": "none", "trimmed": "na", "profile_sha256": "" },
      "loaded_match": "none", "snapshot_status": "n/a" }
  ],
  "contract": {
    "ok": true, "reasons": [], "verdict": "<主判官>", "findings_count": 3,
    "merged": { "judges": 2, "opinions": 6, "anchors": 4, "findings": [ ... ] },
    "judges_partial": { "planned": 2, "succeeded": 1, "failed": ["main"] }   // 仅部分失败时
  },
  "blind": {
    "status": "DONE|PARTIAL|SKIPPED|REJECT|UNPARSEABLE",
    "input_manifest": [ ... ],          // ★ 共享（输入面与判官无关）
    "input_scope": ["assertions", "card(task,body)"],
    "prompt_sha256": "sha256:...",      // ★ 共享：**scrub 后基准文本**的哈希（**不含**各判官的 trim 截断；见下方⚠）
    "judges": [ { "alias": "ultra", "id": "...", "status": "DONE",
                  "n": 4, "needs_arbitration": 1, "verdicts": [ ... ] } ]
  }
}
```

★ **`input_manifest` / `prompt_sha256` 在 blind 段保持顶层共享**，不进 `judges[]`：输入面是同一份事实，复制 N 份 = 制造"同一事实 N 个定义点"（本仓头号失败形态）。每判官只留**回包侧**差异（`verdicts`/`needs_arbitration`）。
> ⚠ **口径边界**（Step 4 review F14）：`prompt_sha256` 记的是**共享的 scrub 后文本**，**不是**“每判官实际发送字节”——`trimProfile` 按判官 `type` 不同（`egress` 不截断、`local` 有截断），所以**实发文本可能不同**。本批不为此逐判官存一份 sha（那会把“输入面同源”拆成 N 份阈值）；**如需逐判官可复现发送形态，应在 `judges[]` 另加 `sent_sha256`（本批未做，列入未实测）**。

### 6.3 逐判官 PERM 事实

`capability` / `snapshot_status` / `loaded_match` 是**每判官**的（`ultra` 是 egress ⇒ `trimmed=na`；`m27` 是 http-local ⇒ 需快照探活）⇒ 放进 `judges[]` 每项，而不是 `metadata` 单值。

## 7. 盲判面 N 化

- 断言块文本 / `Build-BlindPrompt` / scrub：**构造一次**（与判官无关）。
- 逐判官调用 `Invoke-Judge` → `ConvertFrom-JudgeOutput` → `Compare-AssertionChains`。
- 汇总 `blind.status`：
  - 全 DONE ⇒ `DONE`；部分 DONE ⇒ `PARTIAL`；全失败 ⇒ `UNPARSEABLE`
  - `needs_arbitration` 顶层取**各判官之和**（每判官各自数不一致项，和 = 总需仲裁面）
- N=1 时保持现有形状（`blind` 顶层含 `status/n/needs_arbitration/verdicts`）。

## 8. 接线点清单（逐行）

> ⚠ **行号口径**（Step 4 review F25）：下表行号取**提交 `944ac8f1` 时点**的 `agent-cli.ps1`；
> 后续编辑会漂移 ⇒ **主锚点是函数名/特征串**（第二列），行号仅作快速定位。

| # | 位置 | 改动 |
|---|---|---|
| W1 | 顶层 param（L12-36） | 增 `[int]$Judges = 0` |
| W2 | review 分发（L7465-7469） | 传 `-Judges $Judges` |
| W3 | `Invoke-Review` 签名（L6631-6641） | 增 `[int]$judges = 0` |
| W4 | 判官解析段（L6675-6694） | 解析 N（CLI > 卡面 > 1）；`picks` 生成；**逐判官**敏感度门；N=1 走原路 |
| W5 | 自审门段（L6736-6770） | N=1 原样；N>1 逐判官过滤 + 兜底 |
| W6 | 调用段（L6904-6936） | 抽 `Invoke-JudgeOnce`；外层 foreach |
| W7 | PERM 段（L6938-6948） | 进 foreach（每判官 capability/snapshot/match） |
| W8 | 契约+合并（L6950-6967） | 逐 verdict 契约；`merged` 喂 N 个 |
| W9 | 失败路（L6971-7020） | `succeeded==0` 才走；`review_error` 汇总 N 个失败原因 |
| W10 | 盲判段（L7055-7120） | N=1 原样；N>1 逐判官 + `blind.judges[]` |
| W11 | 写盘段（L7122-7150） | N>1 增 `judges[]` / `judges_planned` / `judges_partial` |
| W12 | 夹具（L1918） | 接线钉 `@($judgeObj)` → 改为按 N 分支断言 |

## 9. 夹具计划（离线，不依赖站）

| 组 | 用例 | 断言 |
|---|---|---|
| `cj-1`~`cj-4` | `Select-Reviewer -Count` | ① `Count=2` 返回 2 picks · ② 同 id 去重（`ultra`/`free-1m` 只留 1）· ③ 候选不足如实短 · ④ `Count=1` 与旧返回兼容（Step 4 review F22 修正编号） |
| `cj-5`~`cj-7` | 失败语义纯函数 | 若失败语义抽成纯函数 `Resolve-CouncilOutcome`：全成功/部分/全失败三态 + `merged.judges=succeeded` 硬纪律 |
| `cj-8` | 接线钉 | N>1 分支存在且 `Merge-JudgeFindings -Verdicts @($verdicts)`（非 `@($judgeObj)`）；N=1 分支仍单元素 |
| `cj-9` | schema 不变钉 | N=1 路径不出现 `judges_planned` / `judges[]` 键（源码级断言 + 行为级夹具） |

> ⚠ **实施期编号重排**（Step 8 review **G10**）：本表是**规划**（9 条），实际交付 **16 条**且编号语义重排为：
> `cj-1`~`cj-4` 选择器 · `cj-5`~`cj-8` 三态+门剔除 · `cj-9`~`cj-10` 投影 · `cj-11`~`cj-14` 接线 ·
> `cj-15`~`cj-16` 敏感度筛选（实施期补的缺陷修复）。
> **凡文档写 `cj-N` 一律以 `_fm_golden_test.ps1` 实际断言名称为准**；本表只保留"规划意图"。
> 规划里的「接线钉」（`@($verdicts)`）实际落在**旧断言 `cc-25`** 的升级，不是新 cj 编号。

## 10. 风险与缓解

| 风险 | 缓解 |
|---|---|
| 单判官路径被重构改坏 | `ak-1~ak-9` + `sel-1~sel-11` = **20 条**既有断言（grep 实数）+ 新增 `cj-9` schema 不变铉；N=1 分支代码与现状逐字一致**（除 §3.2 选择器修复外**，Step 8 review G21 修正原文“逐字一致”与 §1.1⚠ 矛盾） |
| N 判官成本 ×N 且串行慢 | 默认 1；上限 3；`COUNCIL` 行报 planned/耗时 |
| 部分失败被误读 | `judges_partial` 段 + `COUNCIL_PARTIAL` 控制台行 + `merged.judges=succeeded` |
| 同 id 判官冒充两票 | 选择器按归一 id 去重（`cj-3` 钉）；族级去重如实登记不做 |
| C 站判官需 load 才可用 | **不会自动 load**：`Invoke-JudgeHttpOnStation` 直接 `curl`，未加载 ⇒ `JUDGE_HTTP_ON_STATION_FAIL` throw ⇒ `call_failed`（`O-151` 明写不回落、不自动拉起；实测 `rpc-v4flash` 报 `curl: (7) Couldn't connect`）（Step 4 review F2 修正：初版“触发按需 load”**无代码依据**） |
| **当前可用判官同站**（Step 4 review F16） | A 站失联下 2 个即时可用判官（`ultra`/`main`）**都在 B 站** ⇒ 本批实跑**不构成跨站独立性**；跨站 Council（A/B/C 各一）待 O-195 恢复后补测 |

## 11. 验收标准

1. `--quick` 门禁全绿（新增键不破 `md-tables`/`ledger-status`/`ps1-golden`）。
2. ps1 夹具：既有 765 条全过 + 新增 `cj-*` 全过。
3. `N=1` 真跑一张卡：`review.json` 与改动前**逐字段比对**（不只键集：`contract.merged` 数值、`output.verdict`、`metadata.judge_model` 均须一致；Step 4 review F20 收紧）。
4. `N=2` 真跑：`merged.judges=2`，`judges[]` 2 项，`blind.judges[]` 2 项（若卡面开盲判）。
   ⚠ **原定“`ultra`+`main`”不可满足**（Step 8 review **G19**）：`ultra` 为出网，而 §3.2 修复后 `local-only` 卡**不得**选入出网判官；且现存卡全为 local-only。⇒ 实现评估改为：先**安装或 load 一个本地判官**（`opencode` 或 C 站引擎），再跑 N=2。
5. 台账 O-191 关闭（证据 = 上述实测产物 + 夹具输出）。
