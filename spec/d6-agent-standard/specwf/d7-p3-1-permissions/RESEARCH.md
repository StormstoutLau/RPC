# 调研：D7-P3-1 权限模型（L2 只读凭据 → 可机判的权限/真值面）

---
id: d7-p3-1-permissions-RESEARCH
type: design
version: 1.3
status: draft
date: 2026-12-11
depends: [d6-agent-standard-OPEN-ISSUES, d6-agent-standard-D7-PROTOCOL-CONTRACT, d6-agent-standard-PROOF-STATE-GRAPH]
upstream: null
---

> **Feature**: O-190 · D7-P3-1 权限模型（只标记永不改写 / 能力裁剪 / 盲写 / 不得自审）
> **Spec 步骤**: Step 1–2（调研 + Review）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）

## 1. 调研目标

1. 当前「L2 无权改写」在代码里到底是什么形态（凭据 / 物理隔离）？
2. 「不得自审 / 盲写 / 能力裁剪」的机判缺什么真值（站↔**已加载**模型、judge 输入面）？
3. 最小可落地的权限模型（不引容器/框架）能覆盖到哪一层？

## 2. 调研方法

### 2.1 使用的工具

| 工具 | 用途 | 查询 |
|---|---|---|
| `mcp_english-search_search_web` | 英文社区检索 | `LLM agent sandbox read-only judge cannot modify artifacts least privilege`（返回 **522**，失败） |
| `mcp_stackexchange_search_questions` | SO 实践 | `sqlite concurrent writes separate database per process WAL busy_timeout`（0 命中）；放宽为 `multiple processes sqlite database locked WAL`（3 条） |
| `mcp_paper-search_search_semantic` | 学术 | `LLM agent sandboxing least privilege tool execution permission`（空） |
| `WebSearch`（内置） | 降级主通道 | 三条：OWASP excessive agency / opencode XDG / agent judge read-only separation of duties |
| 仓内读码 + 站上实测 | E1 | `agent-cli.ps1` / `models.yaml` / B·C 站 `/v1/models` |

### 2.2 调研范围

- **时间范围**：2017–2026（外部锚点最早为 SO 2017，OWASP/IETF/arXiv 为 2025–2026）。
- **领域**：agent 权限/沙箱/盲审、SQLite 多进程并发。
- **排除**：非公开来源、无 URL 的二手转述；非英文来源未纳入（本件为权限语义，英文规范覆盖足够）。

## 3. 调研发现

### 3.1 「L2 无权改写」= 事后凭据，不是物理隔离

| 证据 | 内容 |
|---|---|
| `agent-cli.ps1` L1627-1630 | `L2 是 **advisory** ⇒ **不翻转**终态`；`if ($L2Ran) { $s += 'sem_verified' }` |
| `agent-cli.ps1` L1636-1658 | `Verdict` 纯函数只吃 `ExitCode` + `L1Section` + `L2Marks`；`l2_marks` 是**记录**，无写权限控制 |
| 方案 §4.3（L823-825） | 「L2 无权改写目前是**事后可验凭据**（摘要）而非**物理隔离** ⇒ 真隔离属 `D7-P3-1`」 |

⇒ 结论：判官进程**仍可**写产物；「无权改写」靠审计发现，不靠机制阻止。

### 3.2 「不得自审 / 盲写」的判据族已有一半

- **D6/D7 分界 B-1/B-2/B-3** 已落为 `Resolve-*` 纯函数（`agent-cli.ps1` L6254-6285，ADR-0009）。
- **缺口**：**现有代码未记录 `judge.input_hash`**（`agent-cli.ps1` 全文 grep `input_hash` **0 命中**）⇒ 盲写判据无输入面真值；判官真调用只记录 `review.json.metadata.judge_model`。

### 3.3 「站↔已加载模型」真值缺失

| 载体 | 语义 | 能否判「已加载」 |
|---|---|---|
| `inventory/models.yaml` 的 `stations` / `conf` | 模型**可**在该站加载 / 有 conf（L78-81、L100-104） | **否**（E3 语义推断） |
| `inventory/plugins.yaml`（O-188，已闭环） | claude 权限面（allow/deny/MCP） | 否（客户端权限，非模型加载） |
| 站上 `/v1/models`（E1） | 返回模型列表，含 `loaded` / `context_length` | **是**（studio） |
| 站上 `/slots` | 槽位占用/上下文 | **是**（llama-server 形态） |

**实测片段（E1，2026-12-11，B/C 站 studio）**：

```
GET http://127.0.0.1:8080/v1/models
{"object":"list","data":[{"id":"MiniMax-M2.7-UD-IQ4_XS-00001-of-00004","object":"model",
 "created":1796911123,"owned_by":"unsloth-studio","context_length":32768,
 "max_context_length":86016,"native_context_length":196608,"loaded":true}]}
```

### 3.4 可复用先例

- **O-188**：`settings.json` 的 `permissions.allow/deny/defaultMode` 已作为真值采集。
- **O-25-P1**：派发前 `/slots` 探测 + 槽位满拒绝（`agent-cli.ps1` L2530）。
- **B-1/B-2/B-3**：纯函数判据 + 派发前求值，形态可复制。

### 3.5 外部社区案例锚点（2026-12-11 补做，E-1..E-6）

| # | 来源（链接见 §7） | 发布日 | 版本 | 关键结论 |
|---|---|---|---|---|
| E-1 | OWASP DevSecOps Guideline《AI Agent and MCP Security》 | 未标注（读取 2026-12-11） | 无版本 | 「Permission prompts are **not** a security boundary；**isolation is**」；OS 级沙箱 + 出网 allowlist |
| E-2 | OWASP《AI Agent Security Cheat Sheet》 | 未标注（读取 2026-12-11） | 无版本 | least privilege、HITL、隔离 memory/context |
| E-3 | OWASP LLM06:2025 Excessive Agency | 2025 | v2.0 | minimize extension permissions |
| E-4 | IETF draft-baysal-asimov-safety-architecture-00 | 未标注（读取 2026-12-11） | `-00`（draft） | 双门之一 = **stateless、context-free LLM judge** |
| E-5 | arXiv 2602.13275《Artificial Organisations》 | 2026 | v1 | Critic **cannot access source materials**（架构级信息隔离） |
| E-6 | NVIDIA secure agent workspace blueprint | 未标注（读取 2026-12-11） | latest | 默认 least-privilege read-only；写入需 human approval |

⇒ 外部实践与本件结论一致：**隔离是边界、提示不是**；盲写要求 judge 零上下文/不可见源材料。

## 4. 综合分析

### 4.1 关键发现（置信度）

1. L2 当前是 advisory 凭据，非物理隔离 —— ★★★★★（E1 读码）
2. 「不得自审」分界判据已有；现有代码未记录 `judge.input_hash` —— ★★★★☆（E1 读码）
3. 「站↔已加载模型」需运行时快照（`/v1/models.loaded` + `/slots`）—— ★★★★★（E1 实测）
4. 外部实践支持「隔离是边界、盲写零上下文」 —— ★★★★★（E-1/E-4/E-5）
5. 权限模型分层落地：先判据+凭据，物理隔离后置 —— ★★★★☆（E4 推断）

### 4.2 候选方案

| 方案 | 内容 | 代价 |
|---|---|---|
| A 真值面 | 采集「站↔已加载模型」快照 → 新真值载体 | 低（复用 O-25 探测） |
| B 判据面 | 卡面 `role` + 判据（instance≠/family≠/`input_hash`≠）+ 结构化凭据 | 中（需定义 input_hash） |
| C 物理隔离 | 判官独立工作区/只读挂载/容器 | 高（跨站/容器），P1 |

### 4.3 研究空白

- 无「判官输入面」现有定义（产物 vs 原始输入）；
- 无「已加载模型」快照格式；
- 物理隔离边界（用户/挂载/namespace）未评估。

## 5. 幻觉抑制审查（Step 2 Review）

### 5.1 引用验证（F1–F4）

**F3 降级链（三段式）**：`mcp_english-search`（522）→ `WebSearch`（成功）→ 命中 E-1..E-6；`mcp_stackexchange` 首查 0 → 放宽后 3 条（本件未采用，见产物 2 的 E-8）；`mcp_paper-search` 空 → **未取证**（不据此下结论）。

**F4 引用验证表**：

| 引用 | ID/链接（§7） | 验证方式 | 状态 | 命中或差异 |
|---|---|---|---|---|
| E-1 | OWASP DevSecOps | WebSearch 摘要 + 原文片段 | ✅ | 命中「isolation is the boundary」 |
| E-2 | OWASP Cheat Sheet | 同上 | ✅ | 命中 least privilege / HITL |
| E-3 | OWASP LLM06 | 同上 | ✅ | 命中最小权限 |
| E-4 | IETF ASA draft | 同上 | ✅ | 命中 stateless context-free judge |
| E-5 | arXiv 2602.13275 | 同上 | ✅ | 命中 Critic 不可见源材料 |
| E-6 | NVIDIA blueprint | 同上 | ✅ | 命中默认只读 + 人工批准 |

**F1**：仓内读取日 2026-12-11；外部读取日 2026-12-11，发布日见 §3.5（未标注者如实写）。**F2**：仓内为现行工作树 + 行号；外部无版本者写「无版本」，有版本者写 `-00`/`v1`/`v2.0`/`latest`。

- 独立审查：MiniMax-M2.7（C 站 b13099），**PASS-WITH-ISSUES**（v1.1），报告见 [../_review/2026-12-11_step2.md](../_review/2026-12-11_step2.md)；**v1.2/v1.3 仅补外部锚点与 F 字段，结论未变，未重审**。

### 5.2 技术声明验证

| 声明 | 来源 | 状态 |
|---|---|---|
| L2 advisory 不翻转终态 | `agent-cli.ps1` L1627 | ✅ E1 |
| B-1/B-2/B-3 已落 | `agent-cli.ps1` L6254-6285 + ADR-0009 | ✅ E1 |
| `/v1/models` 含 `loaded` | §3.3 实测片段 | ✅ E1 |
| `stations`/`conf` ≠ 已加载 | `models.yaml` L78-81/L100-104 | ✅ E3 |
| 现有代码未记录 `input_hash` | grep 0 命中 | ✅ E1 |
| 隔离优于提示 | E-1/E-4/E-5 | ✅ 外部（E3 级） |

## 6. 对设计的输入

### 6.1 可用技术方案

- A/B 组合（低风险，先落）；C 物理隔离（P1，另立 ADR）。

### 6.2 关键约束

- 不改 `Verdict`/`l2_marks` 语义（只许附加）；判据纯函数、可离线测。
- 快照采集复用 O-25 路径，超时/失败 fail-closed。
- 新判据先报数，灰度收口见 O-185。

### 6.3 风险

- 快照时效（加载/卸载漂移）⇒ 带时间戳与「未知」态。
- 「blind」定义不清导致误判。
- 物理隔离默认开启可能切断 `--continue`/鉴权。

### 6.4 未决项登记

- **U-1 物理隔离边界**
  - **判据**：明确最小机制（只读挂载/独立工作区/独立用户）并给验证方案
  - **触发条件**：A/B 判据落地后仍出现「判官改写」实例
  - **当前倾向**：本批只做判据+凭据
  - **证据等级**：E4
- **U-2 input_hash 定义**
  - **判据**：给出确定性定义（对什么内容取哈希）
  - **触发条件**：B 判据实现前
  - **当前倾向**：对判官可见输入工件集合取规范化哈希
  - **证据等级**：E4

## 7. 参考文献

**仓内**
- `ops/station-bin/agent-cli.ps1`（L2/Verdict/判据族；v 现行工作树）
- `docs/2026-09-23_D6-D7分阶段执行方案.md` §4.3（v1.x）
- `spec/d6-agent-standard/ARCHITECTURE.md`（D7 判据族）
- `inventory/models.yaml`（L78-81/L100-104）

**外部（读取日 2026-12-11）**
- E-1 OWASP DevSecOps Guideline — AI Agent and MCP Security：https://owasp.github.io/DevSecOpsGuideline/2-Process/2-2-Develop/2-2-5-AI-Agent-and-MCP-Security/
- E-2 OWASP AI Agent Security Cheat Sheet：https://cheatsheetseries.owasp.org/cheatsheets/AI_Agent_Security_Cheat_Sheet.html
- E-3 OWASP LLM06:2025：https://owasp.org/www-project-top-10-for-large-language-model-applications/2_0_vulns/LLM06_ExcessiveAgency.html
- E-4 IETF draft-baysal-asimov-safety-architecture-00：https://www.ietf.org/archive/id/draft-baysal-asimov-safety-architecture-00.txt
- E-5 arXiv 2602.13275：https://arxiv.org/html/2602.13275v1
- E-6 NVIDIA secure agent workspace：https://docs.nvidia.com/enterprise-reference-architectures/secure-agent-workspace-reference-design/latest/agent-blueprint-patterns.html

---
**Review 签字**: MiniMax-M2.7（C 站 b13099）· 2026-12-11 · **PASS-WITH-ISSUES**（findings 已修订）· 报告见 [../_review/2026-12-11_step2.md](../_review/2026-12-11_step2.md)
