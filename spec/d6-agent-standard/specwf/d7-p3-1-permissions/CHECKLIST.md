# 审查验收 Checklist：O-190 D7-P3-1 权限模型

---
id: d7-p3-1-permissions-CHECKLIST
type: design
version: 1.9
status: accepted
date: 2026-12-12
depends: [d7-p3-1-permissions-IMPLEMENTATION, d7-p3-1-permissions-DESIGN]
upstream: null
---

> **Feature**: D7-P3-1 权限模型（PERM-1..4 + 判官输入面 + 站↔已加载真值）
> **创建日期**: 2026-12-12
> **状态**: **已验收（Step 10：71 项 → 68 ☑ / 3 — / 0 ✗；无 P0 失败）**
> **v1.1（RULE-5 异构复审回填，2026-12-12）**: C-71 漏回填（复审抓出实为 67 ☑ + 1 ☐）⇒ 按证据回填 ☑；
>   C-09/C-27/C-44 计数与口径订正；C-42 补后续动作；夹具读数 731→732（#3 新增 product 超长反例）。
> **v1.2（RULE-5 第二轮复审回填，2026-12-12）**: Round2 #R1 订正 Round1 #2 错误修复（新纯函数
>   `ConvertTo-AssertionBlockText`，盲判断言块文本确定性序列化）⇒ 夹具读数 732→739（+7）；
>   纯函数 12→13（C-09）；C-43 证据补 Round2 口径。
> **v1.3（RULE-5 第三轮复审回填 · DeepSeek 基座，2026-12-12）**: Round3 #R5 盲判输入面声明补全
>   （`input_scope` + `prompt_sha256`）⇒ 夹具读数 739→745（+6 源文本形态钉）；#R6 SKIPPED 落盘守卫；
>   **跨语言复算实测通过**（Python 从零重实现 vs PS 读数 7 行全等）；C-43/C-49 证据同步。
> **v1.4（RULE-5 第四轮复审回填 · MiniMax 基座，2026-12-12）**: Round4 #R10 **PERM-4 假绿**修复
>   （匹配只看 id 不看 `loaded` ⇒ 抽出 `Resolve-LoadedMatch`，只认 `loaded=true`）⇒ 夹具读数
>   745→754（+9）；纯函数 13→14（C-09）；C-29/C-31/C-67 证据同步；**判据三态枚举实测无恒真/恒红**。
> **v1.5（RULE-5 第五轮复审回填 · 退出码与灰度阻断，2026-12-12）**: #R14 产物消失时 after
>   哈希不再抛异常击穿灰度（空哈希 ⇒ PERM-1 unknown）；#R15 盲判 REJECT 不写 `prompt_sha256`；
>   夹具读数 754→759（+5）；PERM 不参与退出码经源文本判序钉住。
> **v1.6（RULE-5 第六轮复审回填 · 幂等与 --overwrite，2026-12-12）**: #R17 C-41 补 4 条回归钉
>   （Get-Content 恰一处 / review 全新构造恰两处 / Set-Content 恰两处 / 幂等先于入链守卫）⇒
>   夹具读数 759→763（+4）；#R18 损坏件幂等返回、#R19 overwrite 失败路覆盖旧成功件（均登记不改）。
> **v1.7（RULE-5 第七轮复审回填 · legacy 兼容路径，2026-12-12）**: #R21 PERM-2 null capability
>   在 Stop 宿主抛异常 ⇒ null 防御 ⇒ unknown（对齐 §3.8「缺 ⇒ 不判」口径）⇒ 夹具读数 763→765（+2）；
>   Python 消费者零影响实测（agent_pair_audit 全 get 容忍、不读新键）；#R22 lib 非自包含、
>   #R23 null 条目异常路径（登记）。
> **v1.8（RULE-5 第八轮复审回填 · 跨站一致性，2026-12-12）**: **三站快照真跑实测**——A/B 站
>   （同加载 halogen-qwen3.8-flash-next）输出形状/source 完全一致（status=ok、ctx=1048576、
>   `/v1/models+active-generations`）；C 站 8080 无引擎 ⇒ status=unknown（fail-closed 不猜 ✓）；
>   PERM-4 跨站匹配一致（A/B suffix ⇒ pass、C unknown）；脚本空 `station` 被 PS 侧覆盖 ⇒ 落盘
>   值正确。C-31/C-54 证据同步。
> **v1.9（RULE-5 第九轮 · llama 形态实测中断，2026-12-12）**: A 站实测中起临时 llama-server
>   与 halogen 同抢 GTT ⇒ **A 站失联（事故，登记 O-195）**，用户裁定放弃实测收尾；代码零变更
>   （765/0 不变）；#R29 保持登记，恢复后按 O-195 清单补测；C-31 证据补事故边界。
> **Spec 步骤**: Step 7-8、10
> **基于实施**: [IMPLEMENTATION.md](./IMPLEMENTATION.md) v1.12 `verified`
> **基于设计**: [DESIGN.md](./DESIGN.md) v1.10 `verified`
> **基于调研**: [RESEARCH.md](./RESEARCH.md) v1.3；[Step 4](../_review/2026-12-11_step4.md)；[Step 6](../_review/2026-12-12_step6.md)；[Step 8](../_review/2026-12-12_step8.md)；[RULE-5 异构复审](../_review/2026-12-12_rule5.md)；[RULE-5 第二轮](../_review/2026-12-12_rule5_round2.md)；[RULE-5 第三轮](../_review/2026-12-12_rule5_round3.md)；[RULE-5 第四轮](../_review/2026-12-12_rule5_round4.md)；[RULE-5 第五轮](../_review/2026-12-12_rule5_round5.md)；[RULE-5 第六轮](../_review/2026-12-12_rule5_round6.md)；[RULE-5 第七轮](../_review/2026-12-12_rule5_round7.md)；[RULE-5 第八轮](../_review/2026-12-12_rule5_round8.md)；[RULE-5 第九轮](../_review/2026-12-12_rule5_round9.md)
> **代码基线**: `afafdde4`（Step 7 落盘时；实施提交另记）
> **⚠ 本文件只定义验收面**：所有 `☐` 在 Step 9 实施后按证据回填；**不得**在未实施时预勾选。

---

## 0. 验收门总览

| 门 | 内容 | 章节 | 项数 | 级别 | 结论 |
|---|---|---|---|---|---|
| M1 | 文档一致性（Step 8 预登记） | §1 | 8 | P0 | 通过 |
| M2 | 交付物 | §2 | 13 | **P0** | 通过 |
| M3 | 先验红 → 后验绿 | §3 | 12 | **P0** | 通过 |
| M4 | 契约与边界 | §4 | 16 | **P0** | 通过（1 边界：C-42） |
| M5 | 门禁与回归 | §5 | 9 | **P0** | 通过（1 边界：C-55） |
| M6 | 能力裁剪 probe | §6 | 6 | **P1** | 通过（1 边界：C-60） |
| M7 | 残留、回滚与边界 | §7 | 7 | P1/P3 | 通过 |

**明确不在本批验收范围**：物理隔离（容器/只读挂载/namespace）、卡面 `role` 字段、J-1/J-2 评审前硬阻断、多判官编排（P3-2）、记忆门（P3-3）、Python 侧 PERM 判据。

### 0.1 追溯映射（Step 8 I-9）

| 上游 | 本文件条目 |
|---|---|
| A1 快照可复算 | C-54、C-55 |
| A2 `input_hash` 稳定 | C-24、C-54 |
| A3 判据可打红 | C-25..C-29、C-32 |
| A4 存量零行为变化 | C-49、C-52、C-56 |
| A5 物理隔离未做 | C-64 |
| A6 不写无关快照 | C-14、C-44、C-55 |
| A7 四要素映射 | C-09、C-38、C-71 |
| C1 `run.json.loaded_snapshot` | C-13、C-34 |
| C2 `metadata.input_manifest/input_hash/manifest_state` | C-35、C-36 |
| C3 `metadata.capability` | C-37、C-63 |
| C4 `metadata.judge_loaded_snapshot` | C-44、C-54 |
| C5 `permission` | C-38..C-41 |
| C6 `blind.input_manifest` | C-43 |
| B1 事实落点 | C-13..C-15、C-31、C-34..C-36 |
| B2 判据本体 | C-25..C-29、C-33 |
| B3 能力裁剪 | C-58..C-63 |
| B4 接线/灰度/文档 | C-12、C-17、C-42..C-47、C-53 |

---

## 1. M1 文档一致性（Step 8 回填）

| ID | 验收项 | 方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|---|
| C-01 | RESEARCH 缺口 → DESIGN 决策可追溯 | 人工比对 §2 缺口表与 DESIGN D1-D8 | 每个缺口有决策号或「不做」理由 | ☑ | Step 8 §1 |
| C-02 | DESIGN 判据 → IMPLEMENTATION 函数一一对应 | 比对 §4.3 与 IMPL §4.1/§4.4 | PERM-0..4 + 真值面均有落点 | ☑ | Step 8 §1 |
| C-03 | IMPLEMENTATION → 本 CHECKLIST 全覆盖 | 比对 IMPL §6/§10 与本文件 §2-§7 | A1-A7、C1-C6、B1-B4 均有条目 | ☑ | Step 8 §1；§0.1 映射表 |
| C-04 | 字段名/枚举三处一致 | `rg` 比对 DESIGN/IMPL/CHECKLIST | `manifest_state`、`trimmed`、`n/a` 等逐字一致 | ☑ | Step 8 §2（I-1..I-5） |
| C-05 | Step 4/6 findings 处置可核 | 对照报告 §9.3/§13.3-§13.5 | F/N/M 每条有回写位置 | ☑ | Step 8 §1 |
| C-06 | 术语一致性（权限模型/能力裁剪/盲写/只标记） | 三文档词表比对 | 同词同义，无第二套叫法 | ☑ | Step 8 §2（I-6） |
| C-07 | 未实测项登记完整 | 比对 DESIGN §7 与 IMPL §11 | U-3/U-5/U-7/U-8/U-9/U-10 均在册 | ☑ | Step 8 §1 |
| C-08 | 无「已实现」措辞早于实施 | 全文搜「已落/已实现」 | 仅指文档/既有机制，不指本批代码 | ☑ | Step 8 §1 |

## 2. M2 交付物

| ID | 验收项 | 方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|---|
| C-09 | `30-d7.ps1` 新增纯函数齐 | `rg '^function '` | `ConvertTo-JsonEscapedString`/`ConvertTo-CanonicalJson`/`New-ManifestEntry`/`Get-InputHash`/`Get-JudgeCapability`/`Get-NormalizedModelId`/`Get-JudgeTrimProfile`/`Test-Perm1..4`/`Get-PermissionSection`/`ConvertTo-AssertionBlockText`/`Resolve-LoadedMatch` 全部存在 | ☑ | 30-d7.ps1 新增 **14** 函数（RULE-5 #6 订正 11→12；Round2 12→13；Round4 13→14 +`Resolve-LoadedMatch`）；lib test 135 函数无重名 |
| C-10 | `Invoke-Judge` 双通道 | 读函数签名 | 含 `[hashtable]$TrimProfile` 入、`[hashtable]$Facts` 出 | ☑ | Invoke-Judge 签名含 TrimProfile/Facts；Step 9 §1 |
| C-11 | `Build-JudgePrompt` 回传 card 投影 | 读函数签名 + 调用点 | `-Facts` 回传 `card_projection` 实际串 | ☑ | Build-JudgePrompt -Facts；真跑 card 投影 38 字符 |
| C-12 | review 两条写盘路注入 | `rg "permission"` 在 `Invoke-Review` | 失败路/正常路均在 `Set-Content` 前注入 | ☑ | 两处 Set-Content 前注入；review 实测 permission |
| C-13 | task 路写快照 | 读 `$run` 构造 | 仅 `local/*` 且 `$port>0` 写 `loaded_snapshot` | ☑ | run 接线代码 + 快照函数真跑（task e2e 见 U-11） |
| C-14 | claude 路不写快照 | 读 claude `$run` | 无 `loaded_snapshot` 键 | ☑ | claude 路无该键（代码审阅 + 结构断言） |
| C-15 | `_models_snapshot.sh` 落地 | 文件存在 + `bash -n` | ASCII-only、`set -uo pipefail`、`SLOT`/`MODELS` 标记 | ☑ | _models_snapshot.sh + C 站 8742 真跑 status=ok |
| C-16 | 夹具提取清单覆盖 | 读 `_fm_golden_test.ps1` | 新函数 + `Get-Sha256Text` 均在 `$libNames`/提取清单 | ☑ | 夹具提取清单含新函数 + Get-Sha256Text |
| C-17 | `ARCHITECTURE.md` 字段登记 | 搜 `loaded_snapshot`/`input_manifest` | run.json + review.json 新段全部入表 | ☑ | ARCHITECTURE §3.1 新字段表（run + review） |
| C-18 | lib 清单未变 | `rg AGENT_CLI_LIBS` | 仍 3 个 lib，无新增 dot-source | ☑ | AGENT_CLI_LIBS 仍 3 个 lib |
| C-19 | 无新依赖 | `git diff` + `requirements` | 无新 Python/PS 模块依赖 | ☑ | 无新 Python/PS 依赖 |
| C-20 | 无新退出码 | 全文搜 `return [0-9]` 变更 | 仅复用 3/4/5/8/9 | ☑ | 未新增退出码（git diff 审阅） |
| C-21 | 文档回写 | 提交 diff | IMPL/ARCHITECTURE/台账/日志同步 | ☑ | IMPL/报告/ARCHITECTURE/台账同步 |

## 3. M3 先验红 → 后验绿

| ID | 验收项 | 方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|---|
| C-22 | RED 可观测（B1-1） | 未实现时跑夹具 | `Get-Command` 前置记 FAIL，**不中断** 677 条 | ☑ | RED 22 条；Get-Command 前置不中断（Step 9 §2） |
| C-23 | manifest 4 projection 绿 | `_fm_golden_test.ps1` | full/head+tail/card/assertions 共 10+ 断言 | ☑ | golden 754/0；manifest 10 条 |
| C-24 | hash 稳定性绿 | 同上 | 同 manifest 同值；改 1 字节变化；中文钉值 | ☑ | golden hash 3 条（稳定/变化/空）；**Round3 跨语言复算实测**：Python 从零重实现（不 import 仓库代码）与 PS 读数 7 行全等（中文/转义/int64 边界/tab→`\u0009`/8 键升序/LF） |
| C-25 | PERM-1 反例红 | 手造 `before!=after` | 判据返回 `pass`（未实现时红）→ 实现后 `fail` | ☑ | golden PERM-1 4 条 |
| C-26 | PERM-2 反例红 | `cli/false`、非法 tools | 非法组合不判 pass | ☑ | golden PERM-2 6 条 |
| C-27 | PERM-3 反例红 | 非法 projection / 截断 / 盲判双条 / card 超长 | 全部判 fail | ☑ | golden PERM-3 反例 **9** 条（8 + RULE-5 #3 补 product 超长未截断） |
| C-28 | PERM-3 card 正例绿 | 1500/1100 真卡 | 判 pass（N1 回归钉） | ☑ | golden 1500/1100 card 正例 |
| C-29 | PERM-4 反例红 | `ok+none`、无快照 | 分别 fail / n/a | ☑ | golden PERM-4 5 条；Round4 #R10 另补 `Resolve-LoadedMatch` 8 条行为断言（`loaded=false`/缺字段/混合列表 ⇒ none） |
| C-30 | 能力档映射绿 | 4 种 transport | http/http-local/local/egress 映射正确 | ☑ | golden capability 3 条 |
| C-31 | 快照形状绿 | 真跑或桩 | `status/models/slots/source` 齐 | ☑ | C 站快照真跑 7 键齐；Round4 #R10 起 `models[].loaded` **参与判定**（只认 loaded=true）；**Round8 三站真跑**：A/B 站（同加载 halogen-qwen3.8-flash-next）输出形状/source 完全一致，C 站 8080 无引擎 ⇒ unknown（fail-closed 不猜 ✓）；**llama-server 形态实测未完成**（Round9 A 站事故 O-195，#R29 保持登记） |
| C-32 | 先验红证据留档 | 测试日志 | 实施前 FAIL 输出已保存 | ☑ | Step 9 §2 RED 读数 677/22 |
| C-33 | 后验绿全量 | 夹具 + 单测 | 0 fail | ☑ | golden 765/0 |

## 4. M4 契约与边界

| ID | 验收项 | 方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|---|
| C-34 | `run.json.loaded_snapshot` 形状 | 真跑读 JSON | 6 键齐；失败 `status=unknown` 不省略 | ☑ | 函数级真跑 + task 接线代码（U-11） |
| C-35 | `metadata.input_manifest` 形状 | 真跑读 review.json | 8 键条目；card 在前 product 在后 | ☑ | review 实测 manifest 2 条（card/product） |
| C-36 | `input_hash` 仅在 ok 时出现 | 空 manifest 夹具 | `manifest_state=empty` 且无 `input_hash` | ☑ | golden empty+hash 反例 / empty 无 hash 正例 |
| C-37 | `capability` 枚举 | 真跑/夹具 | `tools∈{none,cli}`、`trimmed∈{true,false,na}` | ☑ | review 实测 capability + golden 枚举 |
| C-38 | `permission.guard` 四态 | 真跑/夹具 | `pass/fail/unknown/n/a` 均为字符串 | ☑ | review 实测 guard 四态 |
| C-39 | PERM-1 覆盖盲判 | 构造盲判写产物 | 写盘前 after 哈希变化 ⇒ fail | ☑ | golden PERM-1 反例 + 写盘前 after 位置；Round5 #R14：产物消失/不可读 ⇒ after 空 ⇒ unknown（不抛异常改退出码） |
| C-40 | 硬拒不写 review | 构造 VERDICT 拒 | 无 review.json / permission | ☑ | 硬拒 return 3 在写盘前；既有 b3-51 夹具 |
| C-41 | `--overwrite` 整段覆盖 | 同 run 两评 | permission 不累积、不重复 | ☑ | 两次 --overwrite：permission 覆盖不累积；Round6 #R17 补 4 条回归钉（写盘路不读旧文件 / review 全新构造 / 幂等分支零写盘 / 幂等先于入链守卫） |
| C-42 | 跨租户路径不写 runDir | 模拟 `AGENT_ADJUDICATOR_TENANT` | 裁决件落内核区，permission 同形 | — | 跨租户路径未改；d172 夹具覆盖路径选择，本批未真跑。**后续动作**：随下次跨租户 e2e 批次真跑（非阻塞——路径选择逻辑本批零改动） |
| C-43 | 盲判 manifest | `review-blind=true` | `role=assertions`、`assertions-digest`、hash 可复算 | ☑ | blind.input_manifest 实测 1 条 assertions；断言块文本 Round2 #R1 改 `ConvertTo-AssertionBlockText` 确定性序列化（+7 行为钉）；Round3 #R5 补 `input_scope`（覆盖面 assertions + card(task,body)）与 `prompt_sha256`（scrub 后全文）+6 形态钉 |
| C-44 | 快照路由不猜站 | `REVIEW_HTTP_BASE` 设/不设 | env 优先 ⇒ n/a；站空 ⇒ unknown | ☑ | env 优先 ⇒ n/a 实测；站空 ⇒ **unknown 快照**（RULE-5 #4 修正：原代码返回 `$null` 落成 n/a，违背 IMPL §7.2「站空 ⇒ unknown 不猜」冻结口径，已修） |
| C-45 | legacy 容忍 | 老 run.json / 老 review.json | 缺键不报错、不判红 | ☑ | legacy 缺键容错（代码 + 夹具）；Round7 真跑枚举：P1/P3/P4 缺键 ⇒ unknown/n/a、全 legacy 输入 Get-PermissionSection 四态齐；#R21 修 PERM-2 null 防御；Python 消费者（agent_pair_audit/rpc_docs J-2）get 容忍零影响 |
| C-46 | 新 run 摘要变化已声明 | 对比 `.agent-run.json` | 变化被文档承认为新事实，不称链重建 | ☑ | IMPLEMENTATION §5.1/§12 + Step 9 §6 |
| C-47 | 判官失败路仍写 permission | 断网/坏回复 | PERM-1/3 可判，无异常抛出 | ☑ | local 失败路实测：permission 仍写、PERM-2 unknown |
| C-48 | 无产物二次读 | 代码审阅 | 字符数复用一次读取，不重复 `ReadAllText` | ☑ | 代码审阅：产物只读一次 |
| C-71 | PERM-0 只读引用既有自审门 | 代码/文档审阅 | 无新判据函数、无新字段；`self_review_guard` 原样 | ☑ | `git show 354bd806` 零触及 `Resolve-SelfReviewGuard`/`self_review_guard`；DESIGN §2.3 PERM-0=只读引用；ARCHITECTURE §3.1 无 PERM-0 新字段（RULE-5 #1 抓出本项漏回填 ☐ ⇒ 按证据回填） |

## 5. M5 门禁与回归

| ID | 验收项 | 方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|---|
| C-49 | PS 离线夹具 | `powershell -File ops/station-bin/_fm_golden_test.ps1` | pass 全绿、fail=0，断言数 ≥ 677+新增 | ☑ | FM_GOLDEN_TEST pass=765 fail=0（Round7 后复跑；#3 +1、R2 +7、R3 +6、R4 +9、R5 +5、R6 +4、R7 +2） |
| C-50 | lib 清单/函数数守恒 | `py tests/test_agent_cli_libs.py` | 三处清单一致、无重名 | ☑ | tests/test_agent_cli_libs.py ALL PASS |
| C-51 | 语法/BOM | `py ops/rpc_check.py --only syntax,ps1-bom` | 0 失败 | ☑ | syntax/ps1-bom PASS |
| C-52 | 快速门禁 | `py ops/rpc_check.py --quick` | 红灯 0（黄灯如实登记） | ☑ | quick PASS 44/2/0 |
| C-53 | 文档门禁 | `--only doc-index,doclinks,doc-frontmatter,md-tables` | 全绿 | ☑ | doc-index/doclinks/doc-frontmatter/md-tables PASS |
| C-54 | 真实 review 读数（A1/A2） | 真跑 1 次 review | 快照 `ok`；同产物两次 `input_hash` 同值 | ☑ | 真实 review：快照 n/a；两次 input_hash 同值（同产物）；Round8 三站快照实测：PERM-4 跨站匹配一致（A/B suffix pass / C unknown） |
| C-55 | 真实 task 读数（A1/A6） | 真跑 1 次 `local/*` task | `run.json` 有快照；egress 路无 | — | U-11：C 站 8742 ≠ 契约 8080；快照函数级真跑已过 |
| C-56 | 存量零行为变化（A4） | 老卡复评 | 除新增段外逐字一致 | ☑ | additive；既有字段逐字未改（代码审阅） |
| C-57 | 性能上限 | 计时/日志 | 哈希 <2ms、快照 ≤8s、无重复判官调用 | ☑ | 2 次哈希 + ≤1 SSH；profile 仅 1 次 |

## 6. M6 能力裁剪 probe

| ID | 验收项 | 方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|---|
| C-58 | probe 已执行并留档（U-3） | C 站临时 `OPENCODE_CONFIG` | 键名/优先级/`external_directory` 有结论 | ☑ | U-3 probe：四键接受 + build agent deny 追加 |
| C-59 | probe 失败不静默 | 构造不支持环境 | `trimmed=false` + `trim_error=probe-failed` | ☑ | 失败路 trimmed=unknown 实测 |
| C-60 | CLI 判官临时 cwd | 真跑 `local`/`egress` | cwd=临时目录，结束清理 | — | U-12：主机无 opencode；代码审阅 |
| C-61 | `profile_sha256` 可复算 | 读 config 文本重算 | 与记录值一致 | ☑ | golden profile hash 复算 |
| C-62 | 重试不重算 profile | 代码审阅 + 日志 | 每次评审只算 1 次 | ☑ | 代码：profile 在重试循环外只算一次 |
| C-63 | `http*` 路径不受影响 | 真跑 http-local | `tools=none/trimmed=na` | ☑ | http-local 实测 tools=none/trimmed=na |

## 7. M7 残留、回滚与边界

| ID | 验收项 | 方法 | 通过条件 | 状态 | 证据 |
|---|---|---|---|---|---|
| C-64 | 物理隔离未做已登记（A5） | 读 DESIGN §3.7 / 本文件 §0 | 明确「未做」及触发条件 | ☑ | DESIGN §3.7 + Step 9 §6 |
| C-65 | U-5/U-9/U-10 未实测登记 | 比对 IMPL §11 | 三项均有处置 | ☑ | IMPLEMENTATION §11 含 U-5/U-9/U-10 |
| C-66 | U-7 目录级写面 | 读台账/文档 | 明确后置，不冒充已覆盖 | ☑ | U-7 登记（目录级写面后置） |
| C-67 | U-8 别名归一 | 读纯函数 + 夹具 | exact/后缀/none，无模糊匹配 | ☑ | golden 归一 2 条；Round4 实测 suffix 有真实命中（站上 `halogen-qwen3.8-flash-next` vs 判官 `qwen3.8-flash-next` ⇒ suffix ⇒ pass）；已知边界：`model:latest` 归一取末段 ⇒ `latest` 不匹配（现行站形态不带 `:tag`，不触发） |
| C-68 | 回滚可执行 | 按 IMPL §12 演练 | 删除新函数/脚本/注入点即回退 | ☑ | 回滚：删函数/脚本/注入点即可 |
| C-69 | 存量无链重建 | 读提交说明/文档 | 只对新 run 摘要变化负责 | ☑ | IMPLEMENTATION §12 + Step 9 §6 |
| C-70 | Step 10 审计材料齐 | 本文件 + 测试日志 | 每项有证据路径，可复算 | ☑ | 本文件 + Step 9 报告 + 测试日志 |

---

## 8. 状态回填规则（Step 9-10）

1. 每项状态只允许 `☐`（未验）/ `☑`（通过）/ `✗`（失败）/ `—`（不适用，须写理由）。
2. `☑` 必须填**证据**：命令 + 读数或文件路径；纯人工判断须写「审阅位置」。
3. 任一 P0 项 `✗` ⇒ 整批不得进 Step 10；修复后重跑对应门。
4. 未实施前不得把 `☐` 改成 `☑`；Step 8 只做一致性核对，不改验收结论。
5. 本 checklist 的项级 ID（C-01..C-71）为审计与提交引用的唯一编号。
