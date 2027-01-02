<div align="center">

# RPC

**三机本地推理集群 · Spec-Driven Agent 协议框架**
*A three-node local inference cluster & a spec-driven agent protocol framework*

[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Python](https://img.shields.io/badge/python-3.11-3776AB.svg)](https://www.python.org/)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE.svg)](https://learn.microsoft.com/powershell/)
[![Engine](https://img.shields.io/badge/engine-halogen%20%7C%20StrixFold%20%7C%20llama.cpp-000000.svg)](docs/三机推理集群使用手册.md)
[![Backend](https://img.shields.io/badge/backend-ROCm%20%7C%20Vulkan-ED1C24.svg)](adr/ADR-0004-统一管理入口为唯一管理面.md)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%20%2B%20Strix%20Halo-0078D6.svg)](#三机推理集群)
[![Privacy](https://img.shields.io/badge/privacy-local--first-success.svg)](#设计原则)
[![Docs](https://img.shields.io/badge/docs-spec--driven-informational.svg)](spec/d6-agent-standard/ARCHITECTURE.md)
[![Gates](https://img.shields.io/badge/gates-pre--commit%20%2B%20pre--push-orange.svg)](docs/三机推理集群使用手册.md)

**[English](#english) · [中文](#中文)**

</div>

---

## English

### Overview

`RPC` is a **single-operator** framework that runs a **three-node local LLM inference cluster**
(AMD Ryzen AI Max+ 395 / Strix Halo / `gfx1151`, **128 GB unified memory per node**) over a
**USB4 A–B dual-link fabric** (C is LAN-only today; the triangle ring is **reversible** — manually
re-cable for large-file sync or three-node TP/tensor-parallel experiments; see `inventory/net.yaml`),
and layers a **spec-driven agent protocol** on top of it. Everything here is built to answer one question:
*how do you know that what you produced is real?*

It has three layers, each with a single source of truth:

| Layer | Single face | Role |
|---|---|---|
| Engine | `ops/cluster.py` (ADR-0004) | Load / unload / route / versions / containers across stations |
| Agent (D6) | `ops/station-bin/agent-cli.ps1` | Task cards → dispatch → collect → verify (7 command faces) |
| Gates | `ops/rpc_check.py` via `ops/rpc.ps1 check` | Assertions (see `check -List`; count not hardcoded here), run as **pre-commit / pre-push** hooks |

### At a glance

- **3 nodes**, current USB4 **A↔B dual-link** (`10.10.10.0/24` + `10.10.13.0/24`, MTU 1500, Gen3 40G); C is LAN-only (`192.168.10.37`). **The triangle ring is not irreversible** — for large-file sync or three-node TP/tensor-parallel larger-model experiments, re-cable manually and restore the three-segment truth in [inventory/net.yaml](inventory/net.yaml) (+ routes/nodes.env).
- **Engines (current):** **halogen container (`0.20.7`/`0.23.4`, `.hgn`)** is the single-node main path for Qwen (Qwen3.8-Flash-Next, Qwen4-35B-A3B); **StrixFold 1214** A+B pair carries DeepSeek-V4.1-Flash-1214 (`dsv41`, API `18080` / agent `18084`); **llama.cpp RPC (Vulkan)** now serves **only `glm-5.3-flash`** (head B + worker A); llama.cpp single-node HIP remains secondary/compat (`m27-q4ks`); vLLM/LiteLLM are retired. Distributed layer split on llama RPC is `-sm layer` — `-sm tensor` is no-go on that fabric (three-node TP experiments require switching back to the ring).
- **Zero self-loading:** nothing auto-loads on boot in principle; engines are loaded explicitly via `cluster.py` (currently C halogen is resident and the A+B 1214 pair is loaded).
- **Agent protocol (D6/D7):** 7 command faces, carried by **three envelopes**
  (`TaskContract` / `RunReport` / `Verdict`) and a **D7 six-phase** lifecycle.
- **Sensitivity routing:** `local-only` cards are hard-routed away from any egress model.
- **Evidence chain:** append-only, with an **off-machine anchor** so a rewrite of the archive is detectable.

### Management UI snapshot

`python ops\cluster.py web` serves a zero-dependency, single-file local management page:
5 hash-routed views, responsive desktop/mobile layouts, and 4 themes × light/dark × 3 fonts.
Screenshots below use demo data captured on 2026-12-18 (not live cluster state).

| Overview (1440, Tufte dark) | Models & filters (1440) |
|---|---|
| ![Management page overview at 1440px](docs/assets/cluster-web-ui/20261218_overview_1440.png) | ![Models view at 1440px](docs/assets/cluster-web-ui/20261218_models_1440.png) |
| Appearance: themes & fonts (1440) | Mobile overview (375) |
| ![Appearance dialog at 1440px](docs/assets/cluster-web-ui/20261218_appearance_1440.png) | ![Mobile overview at 375px](docs/assets/cluster-web-ui/20261218_overview_375.png) |

More states (Agent, Observe, Tasks, confirm/log dialogs, light theme, tablet) are listed in the
[snapshot manifest](docs/assets/cluster-web-ui/manifest.yaml); implementation and acceptance record:
[UI redesign §11](docs/research/2026-12-17_统一管理页面UI重设计_立项调研.md#11-生产实现与验收记录2026-12-18).

### Topology

```mermaid
flowchart TB
    subgraph Console["主控站 · Windows 10"]
        M["ops/cluster.py<br/>唯一管理面 (ADR-0004)"]
        W["ops/station-bin/agent-cli.ps1<br/>D6 派发 · 7 命令面"]
        G["ops/rpc_check.py<br/>门禁 · pre-commit / pre-push"]
    end
    subgraph Cluster["三机推理集群 · USB4 A-B 双缆 / C LAN"]
        A["A 站 · Strix Halo · 128 GB UMA · RPC worker"]
        B["B 站 · Strix Halo · 128 GB UMA · master"]
        C["C 站 · Strix Halo · 128 GB UMA"]
    end
    M --> A
    M --> B
    M --> C
    W --> A
    W --> B
    W --> C
    A === B
    A -. LAN .- C
    B -. LAN .- C
```

### Design principles

- **One face per concern.** Each layer exposes exactly one entry point; there is no second way to do the same thing.
- **A source of truth, then a derived view.** Facts live in `inventory/*.yaml`; documents and mirrors are *derived* and checked against them.
- **A predicate must be able to fail.** Every gate ships with a *pre-red* case proving it is not vacuous (i.e. that it can actually go red).
- **Fail-closed, never fail-open.** Unknown state is rejected, not assumed. No silent downgrade.
- **Local-first.** Data stays on the ring unless explicitly routed out; `sensitivity` decides.

### Repository layout

| Path | Contents |
|---|---|
| `ops/` | Control face (`cluster.py`), gates (`rpc_check.py`), wrapper (`station-bin/agent-cli.ps1`) |
| `inventory/` | Machine-readable sources of truth (`*.yaml` — ports, models, projects, memory-gates, …) |
| `spec/` | Design docs per subsystem (D6 agent standard, infer-load, rpc-optimization, upstream-tracker, …) |
| `adr/` | Architecture Decision Records (ADR-0001 … ADR-0019) |
| `docs/` | Operator manual, dev logs, research notes, UI snapshots (`assets/cluster-web-ui/`) |
| `tests/` | Python test suite (one entry point) + offline PowerShell golden fixture |
| `inbox/` | Cross-project intake area (task packages, state machine) |

### Quickstart

```powershell
# Gates: run everything (includes the three stations); -Quick is the local, fast subset
ops\rpc.ps1 check
ops\rpc.ps1 check -Quick
ops\rpc.ps1 check -List                 # list all assertions + their remediation hints

# Cluster: load / inspect / unload an engine across the stations
python ops\cluster.py load qwen3.8-flash-next-c   # single-node main: Qwen halogen (A/B/C)
python ops\cluster.py load deepseek-v4-flash-1214 # StrixFold A+B pair (occupies A+B)
# python ops\cluster.py load glm-5.3-flash --worker A  # 已退役 2026-12-22（GLM 改走 Crucible，见迁移方案 §17）
python ops\cluster.py versions
python ops\cluster.py unload --alias deepseek-v4-flash-1214
python ops\cluster.py web                 # local management UI: http://127.0.0.1:8095

# Agent: dispatch a task card to a station, then review it (advisory)
ops\station-bin\agent-cli.ps1 task   <proj> --card <task.md>
ops\station-bin\agent-cli.ps1 review <proj> -Card <task.md> -Model <judge-alias>
```

### Quality gates

`ops/rpc_check.py` is the single gate implementation; `ops/rpc.ps1` is only its shell. Assertions have
two severities of failure (**FAIL** blocks the commit / push; **WARN** is reported, not blocking), and each
assertion carries its own remediation hint (`check -List`). The suite runs as **pre-commit** (quick subset)
and **pre-push** (full, includes the ring). Nothing is hardcoded twice: a mirror gate *recomputes* identities
rather than trusting declared strings.

### Status & honest scope

- **Active**, single-operator, **19 ADRs** and a large spec/decision record. Open items are enumerated in a
  single ledger — see [OPEN-ISSUES.md](spec/d6-agent-standard/OPEN-ISSUES.md); counts are never duplicated
  in prose (read the ledger, don't read a summary of it).
- **Not** a product or a library: it is an operator's toolchain, tuned for one specific three-node cluster.
- Limits are documented as limits: tensor-parallel across the current dual-link A–B fabric is a **no-go**
  (not irreversible: re-cable to the triangle ring for three-node TP / large-file sync experiments — see
  [inventory/net.yaml](inventory/net.yaml) and the operator manual). Retired models (Nemotron / GPT-OSS /
  Qwen3.8-27B-MTP / DeepSeek-V4-Flash-0731) have no hot copies — see [inventory/models.yaml](inventory/models.yaml).
- **Known current boundary:** llama.cpp RPC serves only GLM-5.3-Flash (A/B); the 1M GLM path was moved to
  mainline shards/engine as recorded in [TRACKER](spec/upstream-tracker/TRACKER.md) (historical 512k Vulkan
  single-allocation note kept in `archive/` cold docs). StrixFold 1214 has no prefix cache and no auto-restart;
  see the [StrixFold 1214 runbook](docs/2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md).

### Start here

- [Operator manual (使用手册)](docs/三机推理集群使用手册.md) — commands, topology, exit codes
- [ARCHITECTURE.md](spec/d6-agent-standard/ARCHITECTURE.md) — current system boundary (§1a)
- [OPEN-ISSUES.md](spec/d6-agent-standard/OPEN-ISSUES.md) — the single ledger of open items
- [ADR-0004](adr/ADR-0004-统一管理入口为唯一管理面.md) — single management face
- [Upstream tracker](spec/upstream-tracker/TRACKER.md) — engine PR/issue status

### License

MIT © 2026 StormstoutLau — see [LICENSE](LICENSE).

---

## 中文

### 概览

`RPC` 是一套**单人维护**的框架：在 **USB4 A-B 双缆**（C 站当前仅 LAN/单机；**环网并非不可逆** —— 大文件同步或三站 TP 张量并行加载更大模型试验可手动切回三角环，见 `inventory/net.yaml`）上运行一个**三机本地大模型推理集群**
（AMD Ryzen AI Max+ 395 / Strix Halo / `gfx1151`，**每站 128 GB 统一内存**），并在其上叠加一层
**spec 驱动的 Agent 协议**。它的一切都围绕一个问题：*你凭什么知道你产出的东西是真的？*

它分三层，每层只有**一个**入口：

| 层 | 唯一面 | 职责 |
|---|---|---|
| 引擎层 | `ops/cluster.py`（ADR-0004） | 跨站加载 / 卸载 / 路由 / 版本 / 容器 |
| Agent 层（D6） | `ops/station-bin/agent-cli.ps1` | 任务卡 → 派发 → 回收 → 复核（7 个命令面） |
| 门禁层 | `ops/rpc_check.py`（经 `ops\rpc.ps1 check`） | 断言集（项数以 `check -List` 当场自报为准，不在散文写死），作为 **pre-commit / pre-push** 钩子运行 |

### 一屏

- **三站**：USB4 现为 **A↔B 双缆**（`10.10.10.0/24` + `10.10.13.0/24`，MTU 1500，Gen3 40G）；C 仅 LAN（`192.168.10.37`）。**三角环并非不可逆** —— 大文件同步或三站 TP 张量并行加载更大模型试验时，可手动重接三根线并恢复 [inventory/net.yaml](inventory/net.yaml) 三段真值（+ 路由/`nodes.env`）。
- **引擎（当前）**：**halogen 容器（`0.20.7`/`0.23.4`，`.hgn`）** 是单站主力（Qwen3.8-Flash-Next、Qwen4-35B-A3B）；**StrixFold 1214** A+B pair 承载 DeepSeek-V4.1-Flash-1214（`dsv41`，API `18080`/agent `18084`）；**llama.cpp RPC** 当前**仅跑 `glm-5.3-flash`**（head B + worker A）；llama.cpp 单站 HIP 为次要/兼容（`m27-q4ks`）；vLLM/LiteLLM 已退役。llama RPC 分布式切分仅 `-sm layer`，`-sm tensor` 在本链路 No-Go（三站 TP 试验需切回环网）。
- **零自加载**：开机不自动加载推理服务，引擎由 `cluster.py` 显式管理（当前 C 站 halogen 常驻、A+B 1214 pair 已加载）。
- **Agent 协议（D6/D7）**：7 个命令面，由**三信封**（`TaskContract` / `RunReport` / `Verdict`）
  与 **D7 六相**生命周期承载。
- **敏感路由**：`local-only` 的卡被硬路由挡在任何出网模型之外。
- **证据链**：append-only，并配**机外锚**，使整链被回写可被发现。

### 管理页效果快照

`python ops\cluster.py web` 提供零依赖、单文件内嵌的本机统一管理页：5 个 hash 路由视图、
桌面/移动响应式布局、4 主题 × 深浅模式 × 3 字体。以下为 2026-12-18 用演示数据采集的界面快照
（非实时集群状态）。

| 总览（1440，Tufte dark） | 模型页与筛选（1440） |
|---|---|
| ![管理页总览 1440](docs/assets/cluster-web-ui/20261218_overview_1440.png) | ![模型页 1440](docs/assets/cluster-web-ui/20261218_models_1440.png) |
| 外观弹窗：主题与字体（1440） | 移动端总览（375） |
| ![外观弹窗 1440](docs/assets/cluster-web-ui/20261218_appearance_1440.png) | ![移动端总览 375](docs/assets/cluster-web-ui/20261218_overview_375.png) |

更多状态（Agent、观测、任务、确认/日志弹窗、浅色主题、平板）见
[截图清单 manifest](docs/assets/cluster-web-ui/manifest.yaml)；实现与验收记录见
[UI 重设计调研 §11](docs/research/2026-12-17_统一管理页面UI重设计_立项调研.md#11-生产实现与验收记录2026-12-18)。

### 拓扑

```mermaid
flowchart TB
    subgraph Console["主控站 · Windows 10"]
        M["ops/cluster.py<br/>唯一管理面 (ADR-0004)"]
        W["ops/station-bin/agent-cli.ps1<br/>D6 派发 · 7 命令面"]
        G["ops/rpc_check.py<br/>门禁 · pre-commit / pre-push"]
    end
    subgraph Cluster["三机推理集群 · USB4 A-B 双缆 / C LAN"]
        A["A 站 · Strix Halo · 128 GB UMA · RPC worker"]
        B["B 站 · Strix Halo · 128 GB UMA · master"]
        C["C 站 · Strix Halo · 128 GB UMA"]
    end
    M --> A
    M --> B
    M --> C
    W --> A
    W --> B
    W --> C
    A === B
    A -. LAN .- C
    B -. LAN .- C
```

### 设计原则

- **一事一面**：每一层只暴露一个入口，同一件事不存在第二条做法。
- **先有真值，再有派生视图**：事实写在 `inventory/*.yaml`；文档与镜像都是**派生**的，并与真值对账。
- **判据必须命得中**：每条门禁都配一条**先验红**用例，证它**不是恒真**（真能判红）。
- **fail-closed，不 fail-open**：未知状态一律**拒**，不假设、不静默降级。
- **本地优先**：数据默认不出环；是否出网由 `sensitivity` 决定。

### 目录结构

| 路径 | 内容 |
|---|---|
| `ops/` | 控制面（`cluster.py`）、门禁（`rpc_check.py`）、派发壳（`station-bin/agent-cli.ps1`） |
| `inventory/` | 机读真值（`*.yaml` —— 端口、模型、项目注册表、记忆门禁 …） |
| `spec/` | 各子系统设计（D6 agent 标准、infer-load、rpc-optimization、upstream-tracker …） |
| `adr/` | 架构决策记录（ADR-0001 … ADR-0019） |
| `docs/` | 操作手册、开发日志、调研笔记、UI 快照（`assets/cluster-web-ui/`） |
| `tests/` | Python 测试套件（统一入口）+ PowerShell 离线黄金夹具 |
| `inbox/` | 跨项目受理区（任务转运包、状态机） |

### 快速开始

```powershell
# 门禁：全量（含三站 ssh）· -Quick 为本地快检
ops\rpc.ps1 check
ops\rpc.ps1 check -Quick
ops\rpc.ps1 check -List                 # 列全部断言 + 各自的处置建议

# 集群：跨站加载 / 查态 / 卸载
python ops\cluster.py load qwen3.8-flash-next-c   # 单站主力 Qwen halogen（A/B/C 可加载）
python ops\cluster.py load deepseek-v4-flash-1214 # StrixFold A+B pair（占满 A+B）
# python ops\cluster.py load glm-5.3-flash --worker A  # 已退役 2026-12-22（GLM 改走 Crucible）
python ops\cluster.py versions
python ops\cluster.py unload --alias deepseek-v4-flash-1214
python ops\cluster.py web                 # 本机统一管理页：http://127.0.0.1:8095

# Agent：把任务卡派发到某站，再复核（advisory）
ops\station-bin\agent-cli.ps1 task   <proj> --card <task.md>
ops\station-bin\agent-cli.ps1 review <proj> -Card <task.md> -Model <judge-alias>
```

### 门禁

`ops/rpc_check.py` 是门禁的**唯一实现**，`ops\rpc.ps1` 只是它的外壳。断言分两级失败：
**FAIL** 会阻断提交 / 推送；**WARN** 只如实报出、不阻断。每条断言自带处置建议（`check -List`）。
套件在 **pre-commit**（快检）与 **pre-push**（全量，含环链路）两处运行。**同一事实绝不两处定义**：
镜像门禁**复算**身份，而不是采信声明出来的串。

### 状态与诚实射程

- **活跃中**，单人维护，**19 份 ADR** 与大量 spec/决策记录。未决项**只在一处枚举** ——
  见 [OPEN-ISSUES.md](spec/d6-agent-standard/OPEN-ISSUES.md)；**计数不在散文里重复**
  （要读就读台账本身，别读它的摘要）。
- **不是**产品、也不是库：它是一位运维者的工具链，针对这一套特定三机集群调优。
- 边界如实写在文档里：跨当前 A-B 双缆的张量并行是 **No-Go**；但**并非不可逆** —— 大文件同步或三站 TP/张量并行更大模型试验时可手动切回三角环（见 [inventory/net.yaml](inventory/net.yaml) 与手册 §1.1）。已退役模型（Nemotron / GPT-OSS / Qwen3.8-27B-MTP / DeepSeek-V4-Flash-0731 / glm-5.3-flash RPC）无热副本，见 [inventory/models.yaml](inventory/models.yaml)。
- **当前边界**：llama.cpp RPC 已于 2026-12-22 退役（原仅 `glm-5.3-flash`；旧权重冷存 `E:\LLM Model`；`RPC_MODELS` 现为空集合）；GLM-5.3-Flash 改由 Crucible 在 A/B/C 按需 serve（包 `/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw`，见 [迁移方案 §17](docs/2026-12-21_C站Crucible迁移方案.md)）。StrixFold 1214 无前缀缓存、无自动重启，详见 [StrixFold 1214 运行手册](docs/2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md)。

### 从这里开始

- [操作手册](docs/三机推理集群使用手册.md) —— 命令、拓扑、退出码
- [ARCHITECTURE.md](spec/d6-agent-standard/ARCHITECTURE.md) —— 现行系统边界（§1a）
- [OPEN-ISSUES.md](spec/d6-agent-standard/OPEN-ISSUES.md) —— 未决项的单一台账
- [ADR-0004](adr/ADR-0004-统一管理入口为唯一管理面.md) —— 唯一管理面
- [上游跟踪台账](spec/upstream-tracker/TRACKER.md) —— 引擎 PR/Issue 状态

### 许可

MIT © 2026 StormstoutLau —— 见 [LICENSE](LICENSE)。

---

<div align="center">
<sub>Built for one question: <b>how do you know that what you produced is real?</b> · 为一个问题而建：<b>你凭什么知道你产出的东西是真的？</b></sub>
</div>
