# D6/D7 开发流程规范指针（F:\Spec_Workflow）

id: d6-agent-spec-workflow-pointer
type: process-spec
version: 1.0
status: verified
date: 2026-12-11
depends: [d6-agent-standard-OPEN-ISSUES, d6-agent-standard-PROOF-STATE-GRAPH]
upstream: F:\Spec_Workflow

---

## 1. 定位

D6/D7 后续开发（含图编排、权限模型、多判官、记忆门）遵循 **`F:\Spec_Workflow`** 的 Spec 驱动方法论。该仓是 **Layer-0 纯文档方法论**（10 步流程 + 六条 Review 规则 + ADD 审计 + DC 契约），本仓只把它当**规范指针**：

- **不迁移其 P 编号台账**：本仓待办真值 = [OPEN-ISSUES.md](./OPEN-ISSUES.md) 的 `O-xxx`。
- **不引入其 Layer-1 工具链**（`dc_validator` / `m7_stats` / `repo_stats` / `spec_runner`）；本仓提交前仍跑本仓门禁。
- 方法论权威源：`F:\Spec_Workflow\SPEC_PROCESS.md`；操作摘要：`F:\Spec_Workflow\AGENTS.md`。

## 2. 已裁定事项（2026-12-11）

| # | 裁定 | 落地 |
|---|---|---|
| 1 | 编号台账**以本仓现有编号为准**（O-xxx） | 新批次在 OPEN-ISSUES 登记；F 仓 P 编号不引用、不双写 |
| 2 | D6/D7 **新文档升级为 DC1 七字段** | `id` / `type` / `version` / `status` / `date` / `depends` / `upstream`（围栏允许 H1 后前 10 行） |
| 3 | 工具引入**暂不要求** | 不跑 F 仓三校验器；但须回答懒加载三问（§3） |

## 3. 懒加载三问（ADR-0010 口径）

| 问 | 回答 |
|---|---|
| ① 放哪层 | **Layer-0 纯文档**：本指针 + 后续 `specwf/` 四文档；不新增工具、不加依赖 |
| ② 激活条件 | 出现「必须机械校验四文档结构 / 证据分级 / 回写图」的批次，且本仓门禁无法覆盖时，再评估以只读方式调用 F 仓脚本 |
| ③ 未激活副作用 | **0**：不 import、不启动、不扫描；现有 `rpc_check` / 文档门禁 / pre-commit 完全不变 |

## 4. 开发流程落点

每个工作项（如 O-190 权限模型）按 10 步流程产四文档，落：

```
spec/d6-agent-standard/specwf/<feature>/
├── RESEARCH.md        # 步骤 1–2（含 Review）
├── DESIGN.md          # 步骤 3–4
├── IMPLEMENTATION.md  # 步骤 5–6
└── CHECKLIST.md       # 步骤 7–10（含 ADD 审计）
```

- 偶数步为 Review 门禁；Review 需**独立基座**（跨站/跨模型且输入面隔离）。
- 证据分级统一 **E1–E5**（E1 本会话实测 / E2 留档 / E3 外部文档 / E4 推断 / E5 未验证）；断言按 A/B/C 分级。
- ADD Iron Law：「测试通过 ≠ 设计落地」；P1 清零才算完成。
- 回写：`upstream_impact ∈ {none, partial, overturned}`；非 none 须登记返工。
- 文档命名沿用本仓习惯（`YYYY-MM-DD_主题.md` 记录类可无 front-matter；进入 specwf 的 feature 文档一律七字段）。

## 5. 与本仓既有门禁的关系

| 门禁 | 关系 |
|---|---|
| `doc-frontmatter` / `doc-index` / `doclinks` / `md-tables` | 继续执行；七字段是五键超集，兼容 |
| `ledger-status` | 新批次在 OPEN-ISSUES 登记，状态用 `◐/✅/⏳/🔵` 格首 |
| `spec-untested` | 不受影响（射程为 `U*.md` / `D7-PROTOCOL-*.md`） |
| F 仓三校验器 | **不引入**（§3 ②） |
