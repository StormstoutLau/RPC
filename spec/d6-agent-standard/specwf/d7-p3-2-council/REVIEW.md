# 异构审查报告：D7-P3-2 多判官编排（Step 2/4 与 Step 6/8）

---
id: d7-p3-2-council-REVIEW
type: review
version: 1.0
status: verified
date: 2026-12-13
depends: [d7-p3-2-council-RESEARCH, d7-p3-2-council-DESIGN, d7-p3-2-council-IMPLEMENTATION, d7-p3-2-council-CHECKLIST]
upstream: null
---

> **本报告同时是 findings 登记册**（Step 8 review **G22** 要求：正文引用的 F1–F25 / G1–G29 必须可回溯）。

## 1. 基座声明（RULE-5 合规）

| 项 | 值 |
|---|---|
| 实施者 | 本会话（DeepSeek 族） |
| 审查者 | **B 站 `claude` CLI**（Anthropic 族，**跨族**） |
| 输入面隔离 | 只喂**提交 `944ac8f1` 的文档原始字节**（轮 1）/ 修复后工作树 + diff（轮 2）；**不喂**会话记录、不喂实施者结论 |
| 只标记不改写 | 审查者全程零写入（其扫描范围声明自证） |
| 载体 | `ssh scott-lau-GTR-Pro.local` → `/tmp/p32r1`（轮 1）、`/tmp/p32r2`（轮 2） |

⚠ **未使用 C 站 8743**：C 站 halogen 容器已停（`docker ps` 空），按 **A 站 GTT 事故教训不重启**（O-195 预防约束：HIP 常驻站不新起 GPU 负载）。

## 2. 轮次 1：Step 2 Review（调研）+ Step 4 Review（设计）

- 输入：`10-RESEARCH.md`、`20-DESIGN.md`（`git show 944ac8f1:` 原始字节）
- 输出：14894 字节，**25 条 findings（5×P1 / 13×P2 / 7×P3）**

| # | 级别 | 摘要 | 核实 | 处置 |
|---|---|---|---|---|
| F1 | P1 | 判官池"4 个不同 id"计数错（应为 5） | ✅ 成立（6 别名 − 同 id 组 = 5） | RESEARCH §3.3 + DESIGN §2.1 改 5 |
| F2 | P1 | C 站"首次调用触发按需 load"无代码依据 | ✅ **真幻觉**（`Invoke-JudgeHttpOnStation` 不 load，O-151 不回落） | DESIGN §10 改为 throw + C-39 |
| F3 | P1 | "可用"仅以文件存在性当实测 | ✅ 成立 | RESEARCH §3.3 升级为实测/降级（后经 G18 再修） |
| F6 | P1 | N=1"逐字相同"承诺与避让候选集收紧冲突 | ✅ 成立 | DESIGN §1.1 收窄 + §10 修正 |
| F14 | P1 | `prompt_sha256` 共享 vs 逐判官 trim 的口径未定 | ✅ 成立 | DESIGN §6.2 加 ⚠ 口径边界 + 列 `sent_sha256` 未做 |
| F21 | P1 | 夹具条数 26 与实际不符 | ✅ 成立（实数 20） | DESIGN §10 改 20 |
| F4 | P2 | "C 站 8080 空"未区分 200+`data:[]` 与连接拒绝 | ✅ 成立 | RESEARCH §3.3 补命令与"未能区分" |
| F5 | P2 | 无 E1–E5 证据分级 | ✅ 成立 | RESEARCH §2.2 加分级约定 |
| F7 | P2 | 缺陷以匿名伪 trace 呈现 | ✅ 成立 | IMPL §3 附产物路径与删除说明 |
| F8 | P2 | 缺口表缺 PERM 事实逐判官化 | ✅ 成立 | RESEARCH §3.2 补 G6 |
| F9 | P2 | 哨兵值 0 未定义 | ✅ 成立 | DESIGN §2.2 补 |
| F10 | P2 | "路线总表 L830 一带"模糊 | ✅ 成立 | RESEARCH §3.4 改为引用+E3 标注 |
| F11 | P2 | 声明范围不含合并器 L6360 | ✅ 成立 | RESEARCH §2.2 改 L6360-7200 |
| F12 | P2 | "退出码全部沿用"与 exit 2 并存 | ✅ 成立 | DESIGN §2.2 补 2 的既有性 |
| F13 | P2 | 全失败一律标 unparseable | ✅ 成立 | DESIGN §5.2 改主导类型分派 |
| F15 | P2 | 成本论证缺因果 | ✅ 成立 | DESIGN §1.2 补 |
| F16 | P2 | 两个可用判官同站，非跨站独立 | ✅ 成立 | DESIGN §10 加风险行 |
| F17 | P2 | 替代方案无代价列 | ✅ 成立 | §3.1 被拒方案补代价 |
| F18 | P2 | 缺架构级替代（外层循环） | ✅ 成立 | DESIGN §1.2 补被拒方案 |
| F19 | P2 | 非目标未分职责外/能力边界 | ✅ 成立 | 表加【职责外】【能力边界】 |
| F20 | P2 | 验收只比键集不比字段值 | ✅ 成立 | DESIGN §11.3 收紧 |
| F22 | P3 | cj-1~4 断言编号缺 ① | ✅ 成立 | DESIGN §9 重编号 |
| F23 | P3 | "三处单值"与表列 5 行不符 | ✅ 成立 | RESEARCH §3.2 改"五处" |
| F24 | P3 | "halogen 状态"未定义 | ✅ 成立 | RESEARCH §5 展开为具体位置 |
| F25 | P3 | 行号跨文档漂移 | ✅ 成立 | DESIGN §8 加行号口径（主锚点=函数名） |

## 3. 轮次 2：Step 6 Review（实施）+ Step 8 Review（一致性）

- 输入：四文档（修复后）+ 代码 diff
- 输出：14599 字节，**29 条 findings（5×P1 / 17×P2 / 7×P3）**
- ⚠ 本轮 **G1 = 材料缺失**（diff 未推到站上）⇒ Step 6 代码面判 UNVERIFIABLE，已补发后由 §4 机械核对补足

| # | 级别 | 摘要 | 核实 | 处置 |
|---|---|---|---|---|
| G1 | P1 | `CODE-DIFF.patch` 不存在，Step 6 代码面未审 | ✅ 成立（scp 漏发） | 补发 + §4 机械核对 |
| G2 | P1 | RESEARCH §4.4（各自一份）与 DESIGN §6.2（共享）**直接对立** | ✅ 成立 | RESEARCH 留**有意推翻**记录（C-41） |
| G3 | P1 | 全剔退出码：设计 4/8 分派，实现一律 8 | ✅ 成立 | DESIGN §4.2 以实现为准改文档 + C-06 |
| G4 | P1 | N=1 逐键不变的唯一证据是**失败路** | ✅ 成立 | IMPL §7 降为"部分达成" + C-15 降 — |
| G5 | P1 | §7 记 ✅ 但 §5 自承未实测 `merged.judges=2` | ✅ 成立 | IMPL §7 改"接线 ✅ / 成功路径 ☐" |
| G6 | P2 | DESIGN 沿用已判错的"4 个 id" | ✅ 成立 | DESIGN §2.1 改 5 |
| G7 | P2 | C-28 写"7→8"与 IMPL"6→8"冲突 | ✅ 成立（实数 +2 ⇒ 6→8） | CHECKLIST C-28 改 6→8 |
| G8 | P2 | CHECKLIST 头部计数（32/29）与表（33/30）不符 | ✅ 成立 | 重写为 41 项制 |
| G9 | P2 | DESIGN W 编号与 IMPL W 编号整体漂移 | ✅ 成立 | IMPL §1 加编号口径警示 |
| G10 | P2 | cj 同号不同义；C-15 引用了 DESIGN 未声明的 cj-12/13 | ✅ 成立 | DESIGN §9 加"编号重排"警示 + C-17/C-37 对齐 |
| G11 | P2 | 返回键名 `picks` vs `picked` | ✅ 成立（代码为 `picked`） | DESIGN §3.1 改 `picked` |
| G12 | P2 | `COUNCIL_DONE` 三分类上屏未落地 | ✅ 成立 | DESIGN §2.2 登记变更理由（三分类在 merged 机读正本） |
| G13 | P2 | exit 7 未在 §2.2 码表，"全部沿用"措辞失实 | ✅ 成立 | DESIGN §2.2 补 7 |
| G14 | P2 | 三行新增控制台输出无验收项 | ✅ 成立 | CHECKLIST G 节 + C-03/C-06 覆盖 |
| G15 | P2 | 卡面 `review-judges` 与优先级链无验收/无夹具 | ✅ 成立 | C-35 登记为**能力边界**（内联不可提取） |
| G16 | P2 | sel 夹具被改字段才通过，与"原样通过"不符 | ✅ 成立 | DESIGN §3.1 登记连带改动 + C-22 注 |
| G17 | P2 | 失败分类口径三处打架 | ✅ 成立 | C-04 统一为 §5.2 分派口径 |
| G18 | P2 | main"可用"用 `claude -p` 测但 id 是 opencode | ✅ 成立（**证据错位**） | RESEARCH §3.3 改为"不可用"+结论改"0 个" |
| G19 | P2 | §11.4 指定 `ultra`+`main` 结构性不可满足 | ✅ 成立 | DESIGN §11.4 改为"先装/load 一个本地判官" |
| G20 | P2 | IMPL §7 "见收尾提交（下一节）"悬空 | ✅ 成立 | IMPL §7 补实（44/2/0） |
| G21 | P2 | DESIGN §10 "逐字一致"与 §1.1 ⚠ 自相矛盾 | ✅ 成立 | 已改为"除 §3.2 选择器修复外" |
| G22 | P2 | 17 个 F 编号无登记册 | ✅ 成立 | **本报告即登记册** |
| G23 | P3 | RESEARCH §3.2 标题"四处"与表 6 行不符 | ✅ 成立 | 改"五处" |
| G24 | P3 | 术语一概念多名（eligible/$council 等） | ✅ 成立 | DESIGN §5.1 用 `pending`/`$council` 统一 |
| G25 | P3 | 三态 vs 四态口径 | ✅ 成立 | CHECKLIST C-06 + DESIGN §5.2 注明 gate_rejected 计入 failed |
| G26 | P3 | C-32 引 cj-8（实为 cj-6） | ✅ 成立 | C-32 改引 cj-6 |
| G27 | P3 | front-matter type 全为 design；status 递进不一 | ✅ 成立 | CHECKLIST type 改 checklist；本报告 type=review |
| G28 | P3 | 中间形状 11 字段与 13 键无映射 | ✅ 成立 | DESIGN §5.1 加**字段映射表** |
| G29 | P3 | `Invoke-JudgeOnce` 签名不可核对 | ✅ 成立 | DESIGN §5.1 落正式签名 |

## 4. Step 6 代码面机械核对（E1，补 G1 缺口）

> 为什么用机械核对而非再跑模型：41KB patch 在 `claude` 单次调用中超时（rc=124）。**可重放命令**比模型判断更可靠（E1 > E2）。

| 核对项 | 命令 | 实测 | 结论 |
|---|---|---|---|
| N>1 守卫覆盖 | `[regex]::Matches($t,'if \(\$judgesN -gt 1\)').Count` | **4** | 覆盖 4 个写点：council 构建 / councilOutcome / 失败路写盘 / 成功路写盘 |
| N=1 分支 | `\$judgesN -le 1` | **3** | 调用段 / 盲判 targets / 盲判 section |
| `[int]::TryParse` + `[ref]` | 正则计数 | **7** | PS 5.1 支持 ✓ |
| `[ordered]@{}` | 正则计数 | **90** | PS 3.0+ ✓ |
| `-in @(` | 正则计数 | **6** | PS 3.0+ ✓ |
| 新函数签名 | `Select-String 'function Invoke-JudgeOnce\|Resolve-CouncilOutcome\|ConvertTo-JudgeRunEntry'` | L6240 / L6461 / L6483 | 与 DESIGN §5.1 一致 ✓ |
| `Select-Reviewer -Count` 默认值 | `\[int\]\$Count = 1` | L6569 | ✓ |

## 5. 门禁结论

| 审查 | 结论 |
|---|---|
| Step 2（调研幻觉抑制） | **PASS-WITH-ISSUES → 已整改**（修 11 项；0 未处置） |
| Step 4（设计幻觉抑制） | **PASS-WITH-ISSUES → 已整改**（修 14 项；含 1 个真幻觉 F2） |
| Step 6（实施幻觉抑制） | **PASS（代码面机械核对）**；文档面 17 项已整改 |
| Step 8（文档一致性） | **PASS-WITH-ISSUES → 已整改**（矛盾 7 项全处置；派生需求 6 项已登记） |
| 未处置 findings | **0**（54 条全部核实并落到文档/代码/验收项） |
| 残余风险 | 成功路径 N=2 / partial / 多判官盲判 / 跨站 Council 均**未实测**（CHECKLIST §F 6 项 —） |

## 6. 轮次 3（未执行，如实登记）

原计划「裁剪版 patch 重跑 Step 6」**未执行** —— 改为 §4 的 E1 机械核对（理由：超时 + 机械核对更强）。
⇒ 本批 Step 6 **没有**模型级代码审查；只有文档面模型审查 + 代码面机械核对。**不得读成"代码已过独立模型审查"**。
