# Strata 引擎调研：单机 MoE 能力边界与集群定位

---
id: research-strata-engine-2026-11-04
type: research
version: 1.0
status: done（结论已出；**仅桌面调研，未安装、未改任何配置**）
date: 2026-11-04
depends: \[research-qwen38-series-local-inference-2026-10-01, d6-agent-standard-OPEN-ISSUES]
upstream: \[ADR-0014]
------------------------------------------------------------------

> **触发**：确认历史调研是否覆盖 `Niko1221/Strata`（`https://github.com/Niko1221/Strata`）。全仓精确检索无命中 ⇒ 新开本调研。
> **射程**：定位仓库 → 能力边界 → 与本集群 llama.cpp RPC / halogen 的定位关系 → 是否值得试点。**不含实际安装与实测**。
> **方法**：E1 仓库/文档审计（GitHub API + 稀疏克隆 `docs/`）· E2 三站运行时盘点（SSH 实读磁盘/内存）· E3 推断（明确标注）。

> **2026-11-11 复核（v0.2.10 → v0.2.13）**：0.2.11 支持 Unsloth **Dynamic v3.1** 七档；0.2.12 把 **Strix Halo（Windows）** 的 prompt 提到 1.24–2.14×、加 DFlash2 drafter；0.2.13 按卡调 DFlash2（Strix Halo 46.6→49.1 t/s）、修 **Linux** expert store 与外置盘。**本文结论不变**：Strix Halo 的提速条目仍全部带 **Windows** 前缀，Linux 侧未见 Strix Halo 一等支持，**DeepSeek V4.1 的 Linux 引擎包仍未出现** ⇒ 「三站跑不了 V4.1」维持；Qwen 侧仍只建议 C 站单点试点，且试点前先核对 GGUF 是否为 v3.1 批次。逐项见 [TRACKER §1.17](../../spec/upstream-tracker/TRACKER.md)。

---

## 0. 结论前置（六句）

1. ★★ **Strata 值得「单站试点」，但不能替代 llama.cpp RPC**：它是**单机 MoE 引擎**（多 GPU 也只在同一台 PC），跨机 handover 明确写着「transport does not exist」（[SPLIT_SERVE §Another PC](https://github.com/Niko1221/Strata/blob/main/docs/SPLIT_SERVE.md)）。
2. ★★ **它与 halogen 同定位**：都跑 Qwen3.8-Flash-Next 单站。维护者在 Linux Strix Halo 上报 **51–60 tok/s**、prompt **1.2–1.3k tok/s**（UD-IQ4_XS / IQ3_S，0.1.40 的 fast config）；现役 halogen 是 **40–47 tok/s**（三站 0.18.18）⇒ **看起来更快，但量化档/配置/版本不同，必须同机同题 A/B**。
3. ★ **唯一明确的增量是 DeepSeek V4.1-Flash**：Strix Halo 上 12–21 tok/s，而本集群现有 llama.cpp / halogen 对 V4.1 没有可用路径。**但 Strix Halo 只有 Windows 引擎；Linux 无 DeepSeek 引擎包，WSL 不支持** ⇒ 三站（Ubuntu）**当前跑不了**；主控 RTX 4060（8 GB）+ 32 GB RAM 也低于最低要求（12 GB VRAM / 46 GB RAM / 257 GB 磁盘）。
4. ★ **架构是「专家分层」而非「层切分」**：GPU 存 attention/mixer/shared experts/head/KV + 自适应 expert cache；RAM 钉住全部 24,576 个 experts；CPU 与 GPU 并行计算未命中 experts；SSD 只放 28.8 GB n-gram 表。基于 llama.cpp/ggml 的部分（MIT）。
5. ★ **工程信号**：MIT · **无遥测**（文档逐条声明，引擎无网络代码）· 0.2.10（2026-11-02）· 但仓库仅 **1.5 个月**、35.6k★、**1,089 open issues**、主作者 4,526 commits ⇒ 热度高、成熟度未证。
6. **建议 = 丙案（暂缓铺开）+ 乙案（C 站单点试点 Qwen）**：C 站磁盘 872 GB、可用内存 ~89 GB，够 IQ3_S（54.8 GB 权重）；端口用 8741，**不 systemd、不进 inventory**；DeepSeek 试点**暂缓**（Linux 不可用）。

---

## 1. 仓库事实（E1，2026-11-04 读数）

| 项 | 读数 |
|---|---|
| 仓库 | `Niko1221/Strata`（C++，MIT） |
| 建仓 / 最后推送 | **2026-09-24** / **2026-10-28**（约 1.5 个月） |
| 星标 / fork / open issues | **35,686** / 3,836 / **1,089** |
| 最新 release | **v0.2.10**（2026-11-02）；README 仍写 0.2.9 资产（文档漂移一档） |
| 规模 | 仓库 80,662 KB；`docs/` **80 份**；主作者 Niko1221 **4,526** contributions（贡献者首页 10 人） |
| 定位 | Qwen3.8-Flash-Next 在消费级硬件；Windows/Linux 一键安装；localhost 提供 **OpenAI / Anthropic 兼容 API**；可选图片输入 |
| 依赖 | 基于 llama.cpp / ggml 的部分 + 自研 expert cache / split engine（sFNX，MIT） |

---

## 2. 能力边界

### 2.1 模型

| 模型 | 档位 | 备注 |
|---|---|---|
| **Qwen3.8-Flash-Next** | ISTA-DAS：Q2_0 / IQ2_XS / IQ3_XXS / IQ3_S（Coder 另 IQ1_M）；Unsloth：UD-IQ4_XS…Q8_0；Gyro；Swift 1.5；NVFP4；Orca IQ3_XXS | 官方推荐 ISTA-DAS；**IQ3_S 权重 54.8 GB**（RAM+VRAM） |
| Qwen3.6-35B-A3B | Unsloth UD-Q4_K_XL / UD-Q6_K_XL / Q8_0 | 32–52 GB RAM |
| **DeepSeek V4.1-Flash** | IST-DAS 1.75 / 2.00 / 2.25 bpw | 下载 239–274 GB；需 12 GB+ GPU、46 GB+ RAM、NVMe |

### 2.2 硬件与并行

| 维度 | 支持情况 |
|---|---|
| NVIDIA | RTX 20/30/40/50（Windows/Linux） |
| AMD | RX 7700/7800/7900、RX 9060/9070、AI PRO R9700；RX 6000 experimental |
| Intel Arc | Linux |
| Apple Silicon | M1+ |
| **Strix Halo gfx1151** | **experimental**；Linux `linux-x86_64-hip-halo`、Windows `windows-x86_64-hip-rdna3`；**DeepSeek 只有 Windows 引擎，Linux 无、WSL 不支持** |
| 多 GPU | 层切分；all-cards split engine（sFNX）；split serving（prefill/decode 两张卡） |
| **跨机** | ✗ **未实现**：session handover 无网络传输/鉴权，官方原文「does not exist」 |

### 2.3 接口 / 集成

| 项 | 读数 |
|---|---|
| API | OpenAI 兼容 + **Anthropic 兼容**（localhost）⇒ 理论上可作为 claude code 的 `ANTHROPIC_BASE_URL` |
| 客户端 | `strata connect` 给出 Claude Code / Codex / OpenCode / oh-my-pi / Hermes 等接入说明 |
| MCP | `tools/strata_mcp.py` 是**助手管理 Strata** 的 MCP server（安装/启停/查询），不是模型工具 |
| 隐私 | **无遥测**；引擎本体无网络代码；外部模型服务 / Cloudflare / Tailscale 仅在显式配置时出网 |

---

## 3. 与本集群三轴的定位关系

| 维度 | **halogen（现役）** | **Strata（候选）** | **llama.cpp RPC（分布式轴）** |
|---|---|---|---|
| 形态 | 单站容器（`halogen-flash-server`，`.hgn`/BYO GGUF） | 单站原生引擎（GGUF + expert cache） | 跨机层切分 |
| 模型 | Qwen3.8-Flash-Next | Qwen3.8-Flash-Next + Qwen3.6 + **DeepSeek V4.1** | GLM-5.3 / Qwen3.8 / V4.1（架构支持范围内） |
| Decode（现役口径） | **40–47 tok/s**（三站 0.18.18） | Linux 维护者 51–60（fast config） | GLM 11–12（双机） |
| Prefill | ~1,285 tok/s（O-183 实测） | 1.2–1.3k tok/s | 低于单站 |
| 跨机扩展 | ✗ | ✗ | ✓ |
| 定位结论 | **生产基线** | **单站替代/第三引擎候选** | **唯一分布式路径** |

> **一句话**：Strata 解决的是「**一张消费级卡如何跑大 MoE**」，不是「**多台机器如何拼一个大模型**」。所以它只能和 halogen 抢单站位置，不能替代 RPC。

### 3.1 性能对照（外部数据，非同口径）

| 平台 / 版本 | 模型 | Prompt | Output | 来源 |
|---|---|---|---|---|
| Linux Strix Halo / 0.1.40 fast config | UD-IQ4_XS 8K | 1,293 tok/s | 53.8 | 官方 STRIX_HALO.md 历史表 |
| 同上 | UD-IQ4_XS 128K | 1,320 | 51.4 | 同上 |
| 同上 | IQ3_S 8K | 1,242 | **59.7** | 同上 |
| 同上 | IQ3_S 128K | 1,312 | 42.8 | 同上 |
| Windows Strix Halo / 0.2.7 | IQ3_S 短聊 | — | **44.0**（40.6–59.5） | STRIX_HALO_WINDOWS.md |
| Windows Strix Halo / 0.2.7 | IQ3_S 4K/16K/32K | 755 / 821 / 792 | 47（agent） | 同上 |
| **本集群 halogen 0.18.18** | Qwen3.8-Flash-Next | ~1,285 | **41.6 / 40.3 / 47.7** | 本仓 O-181 |

⚠ 差异项：量化档（IQ3_S vs 现役 UD-IQ4_XS/`.hgn`）、操作系统、ROCm 版本、fast config 开关、prompt 集。**不能直接判定 Strata 更快**，只能作为试点预期。

---

## 4. 试点建议（乙案：C 站单点）

### 4.1 为什么是 C 站

| 站 | 磁盘余量 | 内存（总/可用） | 备注 |
|---|---|---|---|
| A | 691 GB | 124 / 91 GB | 有 gpt-oss-120b、MiniMax-M2.7，无 Qwen GGUF |
| B | 608 GB | 124 / 91 GB | 同上 |
| **C** | **872 GB** | 121 / 89 GB | 磁盘最宽；适合 66–76 GB 下载 |

### 4.2 步骤（待批准后执行）

1. **隔离安装**：`/home/scott-lau/strata-pilot`，不用 systemd、不改 `inventory`、不碰 8080/8731；服务端口用 **8741**。
2. **模型**：现役 halogen 的 `.hgn` **不能**被 Strata 使用；站上也没有 Qwen GGUF。下载 **ISTA-DAS IQ3_S**（权重 54.8 GB，下载 66–76 GB；HF 不可达时走 hf-mirror）。
3. **启动**：`strata launch`（终端）或 AppImage；按官方 `STRIX_HALO.md` 的 gfx1151 默认；只在本机 loopback 监听。
4. **A/B（同机同题）**：短聊 / code / 8K / 32K / 128K；记录 decode、prompt、TTFT、GTT/RSS；对照 halogen 40–47 tok/s 与 ~1,285 prefill。
5. **验收判据**：decode ≥ 40 tok/s（不劣于 halogen）、prompt ≥ 1k、1 小时稳定、无 orphan；通过才谈「是否替换/并存」。
6. **回退**：停进程 + 删 `/home/scott-lau/strata-pilot`；不写任何站上配置。

### 4.3 DeepSeek V4.1：暂缓

- **Linux 无 DeepSeek 引擎包**（`STRIX_HALO.md` 明确），WSL 不支持；三站是 Ubuntu ⇒ 当前不可行。
- 主控：RTX 4060（8 GB）+ **32 GB RAM**，低于最低要求（12 GB+ VRAM / 46 GB+ RAM / 257 GB 磁盘）⇒ 不可行。
- 只有在出现 **Windows Strix Halo（128 GB）** 或 **Linux 官方引擎包** 后再评估。

---

## 5. 风险与边界

| 风险 | 说明 |
|---|---|
| 成熟度 | 仓库 1.5 个月、1,089 open issues、35.6k★（热度可能超前于稳定度）；主作者集中 |
| Strix Halo | 官方标注 **experimental**；Linux DeepSeek 缺失；WSL 明确不支持 |
| 口径 | 官方性能来自维护者 fast config 与特定量化档；与本集群现役不可直接比 |
| 供应链 | 安装走 `curl \| sh` / `irm \| iex` 或 AppImage；模型文件有校验声明，但安装脚本未见独立审计 |
| 许可 | 代码 MIT；**模型文件各自许可**（Qwen Community License、DeepSeek 等）另算 |
| 架构边界 | 单机多 GPU ≠ 跨机；不能替代 RPC；集群路由/回收/证据链均未接入 |
| 集成成本 | 若转正：需 ADR + `inventory`（引擎/端口/模型路径）+ 手册；本仓 ADR-0004 要求单一管理面 |

---

## 6. 未实测登记

1. **未安装、未跑任何模型**：本文全部结论来自仓库/文档与三站硬件盘点。
2. **Strix Halo Linux 实机未测**：官方数据来自 Ubuntu 26.04 / kernel 7.0 / ROCm 7.14.1；本集群是 Ubuntu 24.04 / kernel 6.17 / ROCm 7.2.4，兼容性未证。
3. **Qwen GGUF 档兼容性未证**：现役 `.hgn` 不可用；站上无 Qwen GGUF；需下载后验证分片布局（shard 2 是 29 GB embedding 表）。
4. **DeepSeek V4.1 在 Linux 的可用时间未知**：官方只给 Windows 引擎。
5. **Anthropic `/v1/messages` 与本集群 claude code 的兼容未测**：README 声称兼容，未发请求。
6. **性能数字非本机口径**：fast config / 量化档 / prompt 集均不同。
7. **安全未审计**：安装脚本与桌面 app 仅读文档声明（无遥测、引擎无网络），未做独立复核。

---

## 7. 来源

- [github.com/Niko1221/Strata](https://github.com/Niko1221/Strata)（README / `docs/` 稀疏克隆，2026-11-04）
- [README](https://github.com/Niko1221/Strata/blob/main/README.md) · [HOW_IT_WORKS](https://github.com/Niko1221/Strata/blob/main/docs/HOW_IT_WORKS.md) · [MODELS](https://github.com/Niko1221/Strata/blob/main/docs/MODELS.md)
- [STRIX_HALO](https://github.com/Niko1221/Strata/blob/main/docs/STRIX_HALO.md) · [STRIX_HALO_WINDOWS](https://github.com/Niko1221/Strata/blob/main/docs/STRIX_HALO_WINDOWS.md)
- [SPLIT_SERVE](https://github.com/Niko1221/Strata/blob/main/docs/SPLIT_SERVE.md) · [SPLIT_ENGINE](https://github.com/Niko1221/Strata/blob/main/docs/SPLIT_ENGINE.md) · [MCP_SERVER](https://github.com/Niko1221/Strata/blob/main/docs/MCP_SERVER.md) · [SAFETY](https://github.com/Niko1221/Strata/blob/main/docs/SAFETY.md)
- [GitHub REST API](https://api.github.com/repos/Niko1221/Strata)（建仓/星标/issues/license）· [v0.2.10](https://github.com/Niko1221/Strata/releases/tag/v0.2.10) · [contributors](https://api.github.com/repos/Niko1221/Strata/contributors)
- 本仓：[ADR-0014](../../adr/ADR-0014-halogen引擎引入与容器写动作扩权.md) · [ADR-0004](../../adr/ADR-0004-统一管理入口为唯一管理面.md) · [Qwen3.8 系列调研](./2026-10-01_Qwen3.8系列本地推理加速调研.md) · [三机推理集群使用手册](../三机推理集群使用手册.md)
- 三站 SSH 实读（2026-11-04）：`df -h` / `free -g`；主控 `Win32_VideoController` / RAM（RTX 4060 / 32 GB）

---

## 8. 2026-11-06 复核

| 项 | 本文原判（v0.2.10，11-04） | 复核（v0.2.11） |
|---|---|---|
| Linux 版 V4.1 引擎包 | 「未知，官方只给 Windows」（§6-4） | **已有 Linux `dsv41` 包，但目标仅 `hip-rx9070 (gfx1201)` / `aarch64-cuda`** ⇒ **gfx1151（Strix Halo）仍 Windows-only** |
| 多机 / 分布式 | §6-2 未测 | **[#4776](https://github.com/Niko1221/Strata/issues/4776)（2026-10-31，OPEN）** 为多机请求，无官方承诺 |

⇒ **判定不变**：三站 Ubuntu + gfx1151 **仍不可用 Strata**；Linux 支持在扩张，但**不是我们的芯片**。
