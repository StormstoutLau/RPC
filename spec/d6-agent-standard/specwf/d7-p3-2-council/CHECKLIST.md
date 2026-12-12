# 审查验收 Checklist：O-191 D7-P3-2 多判官编排（Council）

---
id: d7-p3-2-council-CHECKLIST
type: design
version: 1.0
status: accepted
date: 2026-12-13
depends: [d7-p3-2-council-IMPLEMENTATION, d7-p3-2-council-DESIGN]
upstream: null
---

> **Feature**: D7-P3-2 编排层 —— 站上 `judges=1` → `judges=N`
> **创建日期**: 2026-12-13
> **状态**: **已验收（32 项 → 29 ☑ / 3 — / 0 ✗）**

## A. 契约与口径（8）

- ☑ C-01 `merged.judges` 永远 = **实际成功**判官数（`Resolve-CouncilOutcome.succeeded`），不得写 planned
- ☑ C-02 N=1 ⇒ 分类只可能 `unique` 且 `judges=1`（既有契约 L83 未被破坏）
- ☑ C-03 部分失败必须**点名**（`failed[]` + `review_error` 汇总 + 控制台 `COUNCIL_PARTIAL`）
- ☑ C-04 全失败 ⇒ `mode=none`，走既有 unparseable 失败路（`merged.judges=0`，空集不读成"没问题"）
- ☑ C-05 `-Judges` 越界（<1 或 >3）⇒ `exit 2`，**不静默夹取**
- ☑ C-06 候选全被门剔 ⇒ `exit 8`，**不静默退回单判官**
- ☑ C-07 同 id 不得算两票（`ultra`/`free-1m` 去重）；族级去重如实登记不做
- ☑ C-08 `judges[]` 形状唯一（`ConvertTo-JudgeRunEntry`），失败路/成功路共用

## B. 门链（6）

- ☑ C-09 租户门 / L1 门 / after-chain 门：**每趟 1 次**（判官无关）
- ☑ C-10 敏感度门：**逐判官**求值（`egress`/`compliance` 是每判官字段）
- ☑ C-11 自审门：**逐判官**求值（同名关系各不同）
- ☑ C-12 提示词 block/scrub：**每趟 1 次**（提示词文本与判官无关）
- ☑ C-13 ★ `Select-Reviewer` 的 `-Sensitivity` 由"只记"改为**参与候选筛选**（修既有缺陷：避让换到出网判官后不再过门）
- ☑ C-14 `compliance` 缺失 ⇒ 候选拒（fail-closed，不默认放行）

## C. 留痕 schema（6）

- ☑ C-15 N=1：**零新增键**（真跑逐键验证；cj-12/13 源码钉双守卫）
- ☑ C-16 N>1：`metadata.judges_planned` + 顶层 `judges[]`
- ☑ C-17 `judges[]` 每行含 alias/id/status/verdict/findings_count/contract_*/call_code/retries/elapsed_s/capability/snapshot_status/loaded_match（13 键）
- ☑ C-18 `contract.judges_partial` **只在 partial 时**出现（全成功/全失败不制造噪音）
- ☑ C-19 盲判输入面（`input_manifest`/`input_scope`/`prompt_sha256`）**顶层共享**，只在 `blind.judges[]` 留回包差异
- ☑ C-20 逐判官 PERM 事实（capability/snapshot/loaded_match）进 `judges[]`，不进 `metadata` 单值

## D. 实现（5）

- ☑ C-21 `Invoke-JudgeOnce` = 原内联重试循环**原样搬迁**（重试语义单点）
- ☑ C-22 `Select-Reviewer -Count` 默认 1 ⇒ 返回值只增不改（sel-1~11 全过）
- ☑ C-23 串行调用（不并行）—— 站上并发/锁未验证，如实登记为设计选择
- ☑ C-24 主判官（output/metadata）取**第一个成功**判官；全失败才走失败路
- ☑ C-25 盲判 N>1 逐判官；N=1 保持原形状（DONE = status/n/needs_arbitration/verdicts）

## E. 测试与门禁（5）

- ☑ C-26 夹具 **781 / 0**（原 765 + 新增 16 条 `cj-*`）
- ☑ C-27 `cj-3`/`cj-9` 实测抓出 PSCustomObject 索引访问坑（`$_['id']` 返回 $null）⇒ 改点访问
- ☑ C-28 `gate: Get-SensitivityBackendReject 调用点 7 → 8`（两处新增均为有意，理由写进夹具注释）
- ☑ C-29 `cc-25` 接线钉升级（`@($judgeObj)` → `$mergedVerdicts`）
- ☑ C-30 `--quick` 全量门禁（收尾提交时绿）

## F. 未实测（3，如实登记）

- — C-31 **成功路径 N=2**（`merged.judges=2` 真跑）：需 2 个可用判官；本机 opencode 未装 / C 站引擎未 load / A 站失联 / 无 public 卡 ⇒ 离线已由 cj-5 + ak-5 覆盖
- — C-32 **partial 真跑**（`judges_partial` 落盘）：同上；离线已由 cj-6/cj-8 覆盖
- — C-33 **多判官盲判真跑**：需 `review-blind: true` 卡 + 2 个可用判官；组装逻辑由 cj-14 接线钉覆盖

## 判据计数

| 项 | 数 |
|---|---|
| ☑ 通过 | 30 |
| — 不适用/未实测 | 3 |
| ✗ 失败 | 0 |
| **合计** | **33** |

> ⚠ **不得把 C-31/C-32 读成"站上 Council 成功路径已实测"** —— 那是纯函数级证据。
> 站上真跑已实测的部分 = N=1 schema 不变 + N=2 逐判官接线 + 全失败如实汇总 + 敏感度门拦截。
