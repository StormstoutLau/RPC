# 审查验收 Checklist：O-191 D7-P3-2 多判官编排（Council）

---
id: d7-p3-2-council-CHECKLIST
type: checklist
version: 1.3
status: accepted
date: 2026-12-13
depends: [d7-p3-2-council-IMPLEMENTATION, d7-p3-2-council-DESIGN, d7-p3-2-council-REVIEW]
upstream: null
---

> **Feature**: D7-P3-2 编排层 —— 站上 `judges=1` → `judges=N`
> **状态**: 已验收（Step 10：41 项 → **38 ☑ / 3 — / 0 ✗**；1.3 版（2027-01-01）：**C-31 成功路径 N=2 / C-32 partial / C-33 多判官盲判真跑** 全部真跑收口（证据归档 `evidence/`）+ 真跑修 3 处 e2e 缺陷（flash-next 判官站位 C→A · trim profile v2 permissions deny-all · local 判官 PS 5.1 编码）；剩余 3 —（C-34 跨站 Council 缺第三后端 / C-35 能力边界 / C-36 未做）如实登记，无 P0 失败）
> **证据分级**（按 `F:\Spec_Workflow` E1–E5）：E1 可重放命令 / E2 运行时脚本 / E3 静态读码@hash / E4 盲区扫描 / E5 推测（不入结论）

## A. 契约与口径（8）

| # | 项 | 级 | 结果 |
|---|---|---|---|
| C-01 | `merged.judges` 永远 = **实际成功**判官数（`Resolve-CouncilOutcome.succeeded`），不写 planned | E3 | ☑ |
| C-02 | N=1 ⇒ 分类只可能 `unique` 且 `judges=1`（契约 L83 不变式未破） | E3 | ☑ |
| C-03 | 部分失败必须**点名**（`failed[]` + `review_error` + `COUNCIL_PARTIAL`） | E3 | ☑ |
| C-04 | 全失败 ⇒ `mode=none`，走既有失败路；flag 按**主导失败类型分派**（全传输失败⇒`JUDGE_CALL_FAILED`／全解析失败⇒`JUDGE_OUTPUT_UNPARSEABLE`／混合⇒两者都落） | E3 | ☑（Step 8 review G17 统一口径） |
| C-05 | `-Judges` 越界（显式 ≤0 或 >3）⇒ `exit 2`；**哨兵 0 = 未指定**不算越界 | E3 | ☑ |
| C-06 | 候选全被门剔 ⇒ `exit 8`（一律），门别由 `COUNCIL_REJECT[alias]` 行区分 | E2 | ☑（Step 8 review G3 以实现为准） |
| C-07 | 同 id 不得算两票（去重）；族级去重**职责外**并登记 | E1 | ☑ |
| C-08 | `judges[]` 形状唯一（`ConvertTo-JudgeRunEntry`），失败路/成功路共用 | E3 | ☑ |

## B. 门链（6）

| # | 项 | 级 | 结果 |
|---|---|---|---|
| C-09 | 租户门 / L1 门 / after-chain 门：**每趟 1 次** | E3 | ☑ |
| C-10 | 敏感度门：**逐判官**求值 | E2 | ☑（真跑两候选全剔） |
| C-11 | 自审门：**逐判官**求值 | E3 | ☑ |
| C-12 | 提示词 block/scrub：**每趟 1 次**（与判官无关） | E3 | ☑ |
| C-13 | ★ `Select-Reviewer` 的 `-Sensitivity` 由"只记"改为**参与候选筛选**（修既有缺陷） | E1 | ☑ |
| C-14 | `compliance` 缺失 ⇒ 候选拒（fail-closed） | E1 | ☑ |

## C. 留痕 schema（6）

| # | 项 | 级 | 结果 |
|---|---|---|---|
| C-15 | N=1：**零新增键** | E2 | ☑（2026-12-17 O-199 成功路真跑 ×2：run `202612171406415716` `main` / `202612171407146499` `flash-next`；review.json 顶层 11 键无 `judges`、metadata 无 `judges_planned`、contract 无 `judges_partial`） |
| C-16 | N>1：`metadata.judges_planned` + 顶层 `judges[]` | E2 | ☑ |
| C-17 | `judges[]` 每行 13 键 | E1 | ☑（夹具 cj-9 实数 13） |
| C-18 | `contract.judges_partial` **只在 partial** 出现 | E3 | ☑ |
| C-19 | 盲判输入面**顶层共享**，`blind.judges[]` 只留回包差异（RESEARCH §4.4 的"各自一份"已被**有意推翻**并留记录） | E3 | ☑ |
| C-20 | 逐判官 PERM 事实进 `judges[]`，不进 `metadata` 单值 | E2 | ☑（真跑 `PERM_CAPABILITY[x]` 两行） |

## D. 实现（5）

| # | 项 | 级 | 结果 |
|---|---|---|---|
| C-21 | `Invoke-JudgeOnce` = 原内联重试循环原样搬迁（签名见 DESIGN §5.1） | E3 | ☑ |
| C-22 | `Select-Reviewer -Count` 默认 1 ⇒ 返回值只增不改（**sel 断言不变，但测试数据补了 `compliance`**，见 C-38） | E1 | ☑ |
| C-23 | 串行调用（不并行）—— 如实登记为设计选择 | E3 | ☑ |
| C-24 | 主判官（output/metadata）取**第一个成功**判官 | E3 | ☑ |
| C-25 | 盲判 N>1 逐判官；N=1 保持原形状 | E3 | ☑ |

## E. 测试与门禁（5）

| # | 项 | 级 | 结果 |
|---|---|---|---|
| C-26 | 夹具 **781 / 0**（765 基线 + 16 条 `cj-*`） | E1 | ☑ |
| C-27 | 夹具抓出 PSCustomObject 索引访问坑（`$_['id']`⇒`$null`）并改点访问 | E1 | ☑ |
| C-28 | `Get-SensitivityBackendReject` 调用点 **6 → 8**（两处新增均为有意） | E1 | ☑（Step 8 review G7 统一为 6→8） |
| C-29 | `cc-25` 接线钉升级（`@($judgeObj)` → `$mergedVerdicts`） | E1 | ☑ |
| C-30 | `--quick` 全量门禁：44 绿 / 2 黄（存量）/ 0 红 | E1 | ☑ |

## F. 未实测（6，如实登记）

| # | 项 | 原因 | 结果 |
|---|---|---|---|
| C-31 | 成功路径 N=2（`merged.judges=2`） | 需 2 个**真实不同模型**的可用判官；2026-12-26 起 `main`=strixfold:dsv41 与 `flash-next`=A 站 halogen qwen 不再同后端，且 `main` 判官 2 处调用缺陷修复后已具备 | ☑ **2027-01-01 真跑**：run `202701011614053895`（卡 `dogfood-cards/d7-council-probe.md`，public，producer `openrouter/nvidia/nemotron-3-ultra-550b-a55b:free`）`review -Model main -Judges 2` ⇒ `COUNCIL: planned=2 picked=main,flash-next` · `COUNCIL_RESULT: planned=2 succeeded=2 mode=all` · `judges[]` 2 项均 `ok`（main=accept/0 findings/contract_ok=true/80s；flash-next=reject/2 findings/contract_ok=true/113s，snapshot=ok match=suffix）· `contract.merged.judges=2`（opinions=2 · anchors=1）· `metadata.judges_planned=2` · `judges_partial` 缺席。证据：[evidence/2027-01-01_c31_n2_review.json](./evidence/2027-01-01_c31_n2_review.json) · [console.log](./evidence/2027-01-01_c31_n2_console.log) |
| C-32 | partial 真跑（`judges_partial` 落盘） | 同上（无可用第二判官做真实多判官对照）；离线由 cj-6 覆盖（**不是 cj-8**，Step 8 review G26 修正） | ☑ **2027-01-01 真跑**：run `202701011707376669`（同卡 public）`review -Model commercial -Judges 2` ⇒ `COUNCIL: planned=2 picked=commercial,flash-next` · commercial 3× `JUDGE_CALL_FAIL: JUDGE_UNREADY`（未注入 ENV）⇒ `status=call_failed`/`call_code=7`/`retries=2` · flash-next `ok`（reject/1 finding）· `COUNCIL_RESULT: planned=2 succeeded=1 mode=partial failed=commercial` + `COUNCIL_PARTIAL: planned=2 succeeded=1 failed=commercial` · `contract.judges_partial={planned:2,succeeded:1,failed:["commercial"]}` · `contract.merged.judges=1`（=实际成功数，不写 planned）。证据：[evidence/2027-01-01_c32_partial_review.json](./evidence/2027-01-01_c32_partial_review.json) · [console.log](./evidence/2027-01-01_c32_partial_console.log) |
| C-33 | 多判官盲判真跑 | 需 `review-blind: true` 卡 + 2 个可用判官 | ☑ **2027-01-01 真跑**：run `202701011614053895`（卡声明 `review-blind: true`，产物含 `assertions` 机读块 B1）⇒ `BLIND_DONE[main]: n=1 需仲裁=1（UNCERTAIN）` · `BLIND_DONE[flash-next]: n=1 需仲裁=1（UNCERTAIN）` · `BLIND_COUNCIL: status=DONE done=2/2 需仲裁合计=2` · `review.json.blind.status=DONE`、`n=1`、`needs_arbitration=2`、`blind.judges[]` 2 项（各 DONE/n=1/needs_arbitration=1）· `input_scope=[assertions, card(task,body)]` · `prompt_sha256` 落盘（共享一份） |
| C-34 | 跨站 Council（A/B/C 各一） | A 站已恢复（O-195），但可用判官池无 A/B/C 三站各异模型（同 C-31 约束） | —（2027-01-01 复核：判官池现 2 个真实异构后端 = `main`=strixfold:dsv41（主控 opencode→C:18080 pair，非站上）+ `flash-next`=A 站 halogen qwen；仍无 A/B/C 三站各异模型 —— 第三后端需如 public 卡用 `ultra` 出网判官，或 `http-local` 支持非 8080 端点） |
| C-35 | 卡面 `review-judges` 解析 | 内联在 `Invoke-Review` 里，夹具机制只能提取独立函数 ⇒ **能力边界**；真跑亦未测 | —（Step 8 review G15） |
| C-36 | `sent_sha256`（每判官实发文本哈希） | DESIGN §6.2 ⚠ 已登记口径边界；未做 | — |

> **2026-12-17 O-199 重评读数（N=1 成功路已实测；C-31/C-32 仍未）**：
> ① `review -Model main`（run `202612171406415716`，producer `local/qwen3.8-flash-next`，local-only）⇒ `call_code=0`、`verdict=accept`、`contract.ok=true`、`review.json` 落盘；
> ② `review -Model flash-next`（run `202612171407146499`，producer `openrouter/nvidia/nemotron-3-ultra-550b-a55b:free`，public）⇒ `call_code=0`、`verdict=reject`、`contract.ok=true`、`PERM-1..4=pass`（`match=suffix`）；
> ③ N=1 schema 零新增键（顶层无 `judges`，metadata 无 `judges_planned`，contract 无 `judges_partial`）。
> 真跑暴露并修复 2 处 e2e 缺陷：**(a)** `Invoke-Judge` local 分支在 EAP=Stop 下，native opencode 写 stderr（`> build · …`）被 PS5.1 抛成 terminating error ⇒ 被 catch 吞成 `JUDGE_LOCAL_FAIL` 文本（`call_code` 仍 0）⇒ 判官回复恒 `unparseable`（修复：仅该次 native 调用期间 EAP=Continue）；**(b)** `Resolve-LoadedMatch` 对 ConvertFrom-Json 的 PSCustomObject 用 `$mm['loaded']` 索引恒 `$null` ⇒ 真快照恒 `none`、PERM-4 假红（修复：点访问 `$mm.loaded`/`$mm.id`/`$Snapshot.models`；夹具补 Round4#9/#10）。
> ⚠ 本次重评新发现：C 站 halogen 忽略 OpenAI `model` 字段（请求 `local/m27-q4ks` ⇒ 200 `model=halogen-qwen3.8-flash-next`）⇒ `m27` 名义判官实为 halogen ⇒ 已登记并闭环 **O-203**（`selectable=false` + 响应 `model` 校验 `JUDGE_MODEL_MISMATCH` fail-closed；不得把 m27 当第二判官凑 N=2）。

## G. 两轮异构审查整改（5）

| # | 项 | 级 | 结果 |
|---|---|---|---|
| C-37 | Step 2/4 审查（B 站 `claude`，Anthropic 族）：25 条 findings 全部核实并处置 | E2 | ☑（报告 [REVIEW.md](./REVIEW.md)） |
| C-38 | Step 6/8 审查（同基座，第二轮）：29 条 findings 全部核实并处置（含 G1 材料缺失→补发重跑） | E2 | ☑ |
| C-39 | 审查抓出的**真幻觉**已修：DESIGN "首次调用触发按需 load"（代码实际 `JUDGE_HTTP_ON_STATION_FAIL` throw，O-151 不回落） | E3 | ☑ |
| C-40 | 审查抓出的**计数错误**已修：判官池 4→5、夹具 ak 6→9、DESIGN 26→20 | E1 | ☑ |
| C-41 | 审查抓出的**文档对立**已处置：RESEARCH §4.4（各自一份）vs DESIGN §6.2（共享）—— 择一并留推翻记录 | E3 | ☑ |

## 判据计数

| 项 | 数 |
|---|---|
| ☑ 通过 | 38 |
| — 不适用/未实测 | 3（C-34~C-36） |
| ✗ 失败 | 0 |
| **合计** | **41** |

> **2027-01-01 真跑收口读数（C-31/C-32/C-33 已实测；C-34~C-36 仍 —）**：
> ① **C-31 N=2 成功路**（run `202701011614053895`，`review -Model main -Judges 2`）：`picked=main,flash-next` / `succeeded=2 mode=all` / `merged.judges=2` / `judges[]` 2 项 ok / `blind.judges[]` 2 项 DONE（`evidence/` 归档）；
> ② **C-32 partial**（run `202701011707376669`，`review -Model commercial -Judges 2`）：`succeeded=1 mode=partial failed=commercial` / `judges_partial={planned:2,succeeded:1,failed:["commercial"]}` / `merged.judges=1`；
> ③ **C-33 多判官盲判**（run `202701011614053895`，卡 `review-blind: true`）：`BLIND_COUNCIL: status=DONE done=2/2 需仲裁合计=2`；两判官盲判状态均 `UNCERTAIN`（如实：需人工/第二视角仲裁，**不读成通过**）。
> ④ **真跑暴露并修复的 3 处 e2e 缺陷**：
>    (a) **`flash-next` 判官/路由站位漂移 C→A**：2026-12-22 起 1214 pair 占 C+B（C 站 halogen 已停，C:8080 `health=000`），halogen 现跑 A 站 :8080（`health=200 halogen-qwen3.8-flash-next`，容器 Up 3 days）⇒ `JUDGE_TABLE['flash-next'].station` 与 `ROUTE_TABLE['flash-next']`/`local/qwen3.8-flash-next` 改 `A`（`10-tables.ps1`；夹具 `fn-1` 同步 A）；否则站上直发打 C:8080 ⇒ `JUDGE_HTTP_ON_STATION_FAIL`。
>    (b) **trim profile 在 opencode 2.6.7 下不再关死工具面**：旧 `permission` 对象只 deny edit/bash/webfetch/external_directory，新工具 `read`/`execute`(JS) 仍 allow ⇒ `main` 判官（dsv41）在 `opencode run` 里陷入工具循环、永不回 JSON（judge.err 825 行全是 Read/execute 调用，挂 >15min）⇒ `Get-JudgeTrimProfile` 补 v2 `permissions` 规则集 deny-all（`{"action":"*","resource":"*","effect":"deny"}`，保留旧 `permission` 键）⇒ 同 prompt 64s 返回合契约 JSON。
>    (c) **`Invoke-Judge` local 分支 PS 5.1 编码两连坑**：`-NoProfile` 下 ① `Get-Content -Raw` 无 `-Encoding UTF8` ⇒ 按 GBK 解码 UTF-8 = 乱码；② `$OutputEncoding` 默认 **us-ascii** 且 `$exe` 是 npm shim `opencode.ps1`（局部赋值传不到 shim 作用域）⇒ 管道喂给 opencode 的中文 prompt 全变 `?` ⇒ 判官不按 JSON 契约答、同样陷入工具循环 ⇒ 修：`Get-Content -Encoding UTF8` + 调用期间 `$global:OutputEncoding`=UTF-8（无 BOM），调用后恢复。
> ⑤ 夹具：`_fm_golden_test.ps1` **818 / 0**（含 `fn-1` 改 A 后复跑）。

> ⚠ **"已验收"的边界**：C-34 跨站 Council（A/B/C 各一）**仍未实测**（缺第三异构后端）；C-35（卡面 `review-judges` 解析内联不可夹具提取）为能力边界；C-36（`sent_sha256`）未做（DESIGN §6.2 已登记边界）。**不得把 C-31/C-32 的纯函数级证据当作站上实测**——本表 C-31/C-32/C-33 的 ☑ 依据是 2027-01-01 的真跑 `review.json`（见 `evidence/`）。
> 站上真跑已实测：N=1 失败路 schema（键集）+ **N=1 成功路 ×2（2026-12-17：main / flash-next）** + N=2 逐判官接线 + 全失败如实汇总 + 敏感度门拦截 + **N=2 成功路 / partial / 多判官盲判（2027-01-01）**。
