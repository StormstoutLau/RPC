# strix-halo-engine-lab 在本集群的部署可行性调研

---

id: research-strix-halo-engine-lab-2026-12-11
type: research
version: 1.2
status: done（E1 集群只读取证 + E2/E3 上游文档与 issue；未构建、未加载权重；2026-12-11 增补 DS 成熟度、上游更新与社区复现专项）
date: 2026-12-11
related: [ADR-0004, ADR-0014]

---

> **一句话**：`hyukudan/strix-halo-engine-lab` 的目标硬件与本集群三站（Ryzen AI Max+ 395 / Radeon 8060S / gfx1151 / 124 GiB）完全同构，但**当前只有「单机隔离实验」可行**；**双机路线（DeepSeek V4.1 / GLM-5.3 / MiniMax M3.1）不可部署** —— 自定义 USB4 驱动只支持 7.3-rc5，集群 6.17 没有 `thunderbolt_stream`/`gpu_direct`，且权重格式与体积都不匹配。**不建议替换现役 halogen。**
>
> **证据分级**：E1 = 本集群只读 SSH / sysfs 实测；E2 = 上游仓库 README/docs 直读；E3 = GitHub issue / 社区反馈。**本轮零变更**：未安装、未停服务、未写站上文件、未下载权重。
>
> **口径**：文中「可行」仅指「技术上能构建/能启动」；是否可生产见 §8 的 T0–T3 分级。

## 0. 结论前置

1. **硬件完全对口**：三站均为 Ryzen AI Max+ 395 / Radeon 8060S / gfx1151，RAM 121–124 GiB，GTT 117.2 GiB，与仓库的「one node 128 GB」目标一致。
2. **软件栈差一档**：仓库测试基线是 ROCm core-10.1 / HIP 7.16 / Ubuntu 26.04 / kernel 7.4-rc1；本集群 B/C 是 core-10.0 / HIP 7.15 / Ubuntu 24.04 / kernel 6.17，A 只有 ROCm 7.2.4。
3. **构建工具只缺 ninja**：cmake 3.28.3 ≥ 3.24、g++ 13.3（C++20）、Python 3.12.3 均满足；ninja 三站都未安装。
4. **单机 Qwen3.8-Flash-Next 能启动但还不能当服务**：issue #758 在**同款 124 GiB 节点**上，111.3 GB UD-Q4_K_XL + distill-G sidecar 可起 4 slots @33,280 context，但 **2 并发请求会让进程退出**、4 并发全 500；重测 decode 8.6 tok/s、prefill 27.3 tok/s，远低于 README 的 34–55 tok/s。
5. **单机 Qwen3.8-27B 更轻但需自转**：Q8_0 约 27.2 GB，单机余量充足；仓库只提供 `tools/qwen35/convert.py`，没有现成 GGUF 镜像，需先从 HF 拉 BF16 再转。
6. **双机路线当前不可行**：`thunderbolt_stream` 在三站 6.17 上都不存在，configfs 无 stream 目录；驱动系列只对 7.3-rc5，stock kernel 缺 `gpu_direct`（#1411）；C 站还带 `amd_iommu=off`，与仓库「保持 IOMMU translated」的要求相反。
7. **每对节点只有一根 USB4 线**：A/B/C 是三角形，每对一条；DeepSeek README 明说「一根也能跑」，所以**线不是硬阻断，驱动/内核才是**。这些 TB 链路同时承载现役 RPC ring（10.10.10/11/12.x），双机测试会争用。
8. **DS 系列只覆盖 V4.1 Flash 1017**：仓库的 `deepseek41` 家族收据明确 scoped 到 **1017 checkpoint + Q2 experts + 6.5-bit/trellis dense**；三条形态是 HIP USB4 pair、pair+RTX、单 RTX，**没有单 Strix 节点路线**。本集群现役 `V4-Flash-0731` MXFP4 不在公开路线内，不能假定兼容。
9. **DS 双机的形式化状态是 pair/multi-node=`packaged`，serve=`connected`**：README 称 Production，但支持矩阵只把 pair/rank 路径打到 packaged，HTTP serve 仍是 connected；CUDA 120 `validated`，CUDA 86/89 `implemented` 待硬件。**「Production」是维护者口径，不等于本集群可直接投产。**
10. **权重资产零复用**：Qwen `.hgn` 62 GB ≠ UD-Q4_K_XL GGUF 111 GB；DeepSeek MXFP4 156 GB ≠ 2-bit expert + 6.5-bit dense overlay + trellis；MiniMax M2.7 ≠ M3.1 EXL3；GLM 只有 4.6 GB MTP head，没有 EXL3 4.05 bpw 主体。每个双机路线都要重新拉 100 GB 级资产。
11. **权重获取是现实瓶颈**：A/B 直连 HuggingFace resolve 端点被 reset（curl 35）；`hf-mirror.com` 单连接实测约 0.52 MB/s；111 GB 约 60 小时，且本轮未做 aria2c 多连接复测。
12. **DS 上游更新极快，但没有发布工程**：GitHub participation 最近 4 个周桶（旧→新）为 **394 → 987 → 1,334 → 2,474** 次提交；DS 相关 PR 到 12-10 仍在合（#1444/#1450）。但公开 tags（已查 458 个）全是 `archive/*`、**无 v* 版本 tag**，Releases 为空；部署只能 pin SHA，不能跟 main。
13. **DS 最大短板是外部可复现性**：issue #116 要求复现 `cab238d6` 的 24-prompt campaign；维护者 2026-12-06 以「历史快照/提示词/收据不可得」关闭为 **not reproducible**。新 campaign 文档只有模板，尚无公开结果；头条 49.97 / code 70.57 t/s 不能被独立复现。但同模型/同硬件在 **StrixFold** 有公开社区复现（one-chat 52.8 / code 70.7–74.5 / prose 40–43 / prefill 1.2–1.5k，EXL3 2.9 bpw + Engram），说明硬件与模型可达；**这不等于 strix 引擎/配方复现**。
14. **社区复现的启示**：StrixFold 走 **plain USB4 TCP（`thunderbolt_net`）**，**不依赖 `thunderbolt_stream`/pinned 7.3-rc5**；同硬件 one-chat 52.8 / code 70.7–74.5 tok/s、单线只比双线低约 1.8%。若目标是 DS V4.1 1017 双机，应先把 StrixFold 作为低门槛对照评估，而不是直接上 strix pair。
15. **不建议替换 halogen**：现役 halogen v2 62.11 GiB 的 decode 既有记录约 58 tok/s；strix 在 124 GiB 上的实测 8.6 tok/s（口径不同，但差距足够大）。strix 的增量价值在双机路线，而双机路线正是本集群现在跑不起来的。

---

## 1. 调研范围与方法

- **对象**：`hyukudan/strix-halo-engine-lab`（C++/HIP + CUDA，Apache-2.0），以及配套 `hyukudan/strix-halo-usb4-driver`。
- **问题**：能否在本集群 A/B/C 三站部署；哪些模型/路线可行；需要哪些前置条件；对现役 halogen / llama.cpp RPC 的影响。
- **方法**：
  - E1：三站只读 SSH（`uname` / `rocminfo` / `hipconfig` / `modinfo` / sysfs / `ss` / `df` / `free` / USB4 peers / 模型目录）。
  - E2：仓库 README、getting-started、install、support-matrix、Qwen/DeepSeek/GLM 模型页、pair/two-node 文档直读。
  - E3：GitHub issues #758 / #1411 / #1437 / #1331 / #116，DS 相关 issue/PR 检索，commit participation、tags、releases 状态。
- **约束**：**不动生产**。未执行 `git clone`、构建、下载、停 halogen、改 systemd、改 `cluster.py`。
- **术语**：「单机」= 一个 Strix Halo 节点；「双机」= 两节点 rank0/rank1 pair；E1/E2/E3 同上。

---

## 2. 目标仓库画像

| 维度 | 事实 | 级别 |
|---|---|---|
| 仓库 | `hyukudan/strix-halo-engine-lab` | E2 |
| 许可 | Apache-2.0 | E2 |
| 语言/构建 | C++20，CMake ≥3.24 + Ninja，HIP/ROCm；CUDA 可选 | E2 |
| 目标硬件 | Strix Halo `gfx1151` 单节点或 USB4 双节点；RTX PRO 6000 CUDA | E2 |
| 模型覆盖 | Qwen3.8-Flash-Next / Qwen3.8-27B / DeepSeek V4.1 Flash（**仅 1017 checkpoint**；无 0731/V4-Flash 条目）/ GLM-5.3 Flash / MiniMax M3.1 Flash / Hy4-flash / Nemotron 3.5 Bolt E4B / MiniMax H3 等 | E2 |
| DS 形式化状态 | pair/multi-node=`packaged`；cli-generate/serve/vision=`connected`；CUDA 120=`validated`；CUDA 86/89=`implemented`（PENDING-HARDWARE） | E2 |
| 服务面 | 每引擎自带 HTTP server；Qwen 明确 OpenAI/Anthropic 兼容（含 `/v1/messages`）；DeepSeek 为 chat/completions/Responses，**未见 `/v1/messages`** | E2 |
| 多机 | pair：TP2 / expert parallel / layer split；DeepSeek 文档称一根 USB4 线也能跑 | E2 |
| 发布形态 | 文档描述 0.1.0 DEB/RPM/tar.gz；公开 tags（已查 458 个）全为 `archive/*`，**无 v\* 版本 tag**；GitHub Releases API 为空 | E1/E2 |
| 上游节奏 | 2026-09-29 创建；最近 4 个周桶提交 **394 → 987 → 1,334 → 2,474**；44 stars / 10 forks / 15 open issues；单维护者 | E3 |

---

## 3. 本集群取证（E1）

### 3.1 三站基线

| 项 | A（scott-lau-NEX） | B（scott-lau-GTR-Pro） | C（seaviv） |
|---|---|---|---|
| CPU/GPU | Ryzen AI Max+ 395 / Radeon 8060S / gfx1151 | 同左 | 同左 |
| RAM | 124 GiB | 124 GiB | 121 GiB |
| GTT | 117.2 GiB | 117.2 GiB | 117.2 GiB |
| 内核 | 6.17.0-40-generic | 6.17.0-23-generic | 6.17.0-23-generic |
| ROCm | **仅 7.2.4**（HIP 7.2） | 7.2.4 + **core-10.0 / HIP 7.15** | **core-10.0 / HIP 7.15** |
| cmake / g++ | 3.28.3 / 13.3 | 3.28.3 / 13.3 | 3.28.3 / 13.3 |
| ninja | 缺失 | 缺失 | 缺失 |
| 根盘可用 | 588 G | 977 G | 989 G |
| 8080/8731 | 已占用（halogen） | 已占用 | 已占用 |
| IOMMU | on（`ivhd0`） | on（`ivhd0`） | **off（`amd_iommu=off`）** |
| 关键 cmdline | `amdgpu.gttsize=120000 ttm.pages_limit=30720000` | 同左 | `amdgpu.gttsize=120000 ttm.pages_limit=32000000 amd_iommu=off` |

> GTT 原始值三站均为 `125829120000 B = 117.2 GiB`；RAM 为 `free -g` 的 total。

### 3.2 USB4 拓扑与模块

| 链路 | 实测对端（sysfs） | TB 地址 | 线数 |
|---|---|---|---|
| A↔B | A `1-2 → scott-lau-GTR-Pro`；B `0-2 → scott-lau-NEX` | 10.10.10.1 ↔ 10.10.10.2 | 1 |
| A↔C | A `0-2 → seaviv`；C `0-2 → scott-lau-NEX` | 10.10.12.1 ↔ 10.10.12.3 | 1 |
| B↔C | B `1-2 → seaviv`；C `1-2 → scott-lau-GTR-Pro` | 10.10.11.1 ↔ 10.10.11.3 | 1 |

- **三角形拓扑**：每对节点只有一根 USB4 线；不是仓库基准里的「两节点两条直连」。
- **无 `thunderbolt_stream`**：三站 `modinfo thunderbolt_stream` 均为空，`/sys/kernel/config/thunderbolt/stream` 不存在；只加载了 `thunderbolt_net`。
- **C 站 IOMMU off**：与仓库驱动 README「Keep USB4 controllers translated; never disable IOMMU for speed」相反。
- **与 RPC 争用**：这些 TB 链路承载现役 RPC ring（A worker `10.10.10.1:50052`、C worker `10.10.11.3:50052`）；双机测试会与 RPC 流量共享链路。

### 3.3 模型资产盘点

| 站 | `/data/models` 主要内容 | 与 strix 的关系 |
|---|---|---|
| A | `gguf` 262 G：DeepSeek V4-Flash-0731 MXFP4 156 GB、MiniMax M2.7 UD-IQ4_XS 108 GB、GLM-5.3 MTP head 4.6 GB、GLM-5.3-Flash-GGUF 目录仅 59 B；`hgn` 231 G：Qwen v2 62 GB、abliterated 88.7 GB | 无可直接复用 |
| B | `gguf` 11 G：dspark 10.9 GB，GLM/MiniMax 目录为空；`hgn` 194 G：Qwen v2、abliterated | 无可直接复用 |
| C | `gguf` 12 K（空）；`hgn` 194 G：Qwen v2、abliterated | 无可直接复用 |

> 结论：**现有权重没有一种能直接喂给 strix**。Qwen 是 `.hgn` 私有格式；DeepSeek 是 MXFP4 全量档；MiniMax 是 M2.7 而非 M3.1；GLM 只有 MTP head，没有 EXL3 主体。

### 3.4 服务、工具链与治理

- 三站 **8080/8731 全被 halogen 占用**；跑 111 GB 权重必须先停 halogen 腾内存。
- `cluster.py` 的后端白名单没有 `strix`（`BACKENDS = {unsloth, llama-rpc, llama-single, vllm, ds4, halogen}`，见 [cluster_const.py](../../ops/cluster_const.py#L84)）。
- 站级预留 `STATION_RESERVED_GIB = 8.0`，用于吸收 UMA 抖动（见 [cluster_const.py](../../ops/cluster_const.py#L102-L111)）；124 GiB 节点加载 111 GB 权重后只剩约 13 GiB，余量很紧。
- 端口登记真值在 [inventory/ports.yaml](../../inventory/ports.yaml)；新服务不得自占端口。
- 治理约束：[ADR-0004](../../adr/ADR-0004-统一管理入口为唯一管理面.md) 要求统一管理入口、无自加载 daemon；仓库自带 `strix.service`（systemd），**若生产化必须由 `cluster.py` 管理，不能直接 `systemctl enable`**。
- 现役引擎：[ADR-0014](../../adr/ADR-0014-halogen引擎引入与容器写动作扩权.md)。

---

## 4. 仓库要求 vs 本集群

| 项目 | 仓库要求 / 测试基线 | 本集群 | 判定 |
|---|---|---|---|
| GPU/arch | `gfx1151` qualified | `gfx1151` | 满足 |
| OS | 测试于 Ubuntu 26.04；DEB floor 24.04 | Ubuntu 24.04 | 源码构建可行，未实测 |
| ROCm | core-10.1 / HIP 7.16 | B/C core-10.0 / HIP 7.15；A 7.2.4 | B/C 差一个小版本，需实测；A 不建议 |
| 构建工具 | CMake ≥3.24、Ninja、C++20 | cmake 3.28.3、g++ 13.3、ninja 缺失 | 只缺 ninja |
| 单机内核 | 测试 7.4-rc1 | 6.17 | 未被仓库验证；单机 HIP 大概率可用 |
| 双机内核 | 自定义 USB4 驱动针对 7.3-rc5；stock 7.2.15 可走 host streams；DKMS 仅为脚本级验证 | 6.17 无 `thunderbolt_stream` | **硬阻断**（DKMS 未在 6.17 验证） |
| USB4 线 | 双机两条（40+20 Gb/s；DeepSeek 称一条也能跑） | 每对一条 | 可跑但带宽减半 |
| DS 版本 | V4.1 Flash **1017** + Q2 experts + 6.5-bit dense overlay + trellis | 现役 `V4-Flash-0731` MXFP4 156 GB | **不匹配**，不能直接加载 |
| DS 形式化状态 | pair/multi-node=`packaged`；serve=`connected` | 未部署 | 需按 serve 路径单独验收 |
| 上游发布 | 无 v\* tag / Release，只能源码 pin SHA | 自建构建与回退 | 版本漂移风险 |
| 权重 | 见 §5.3 / §6.4 | 见 §3.3 | 零复用 |
| 服务端口 | 默认 8080 | 三站占用 | 需换端口 / 停 halogen |
| 发布包 | 文档描述 0.1.0 | Releases 为空 | 必须源码构建 |
| 许可 | Apache-2.0 | 兼容 | 满足 |

---

## 5. 分路线可行性

### 5.1 Qwen3.8-Flash-Next 单机

- **权重**：`UD-Q4_K_XL` GGUF 111 GB + distill-G `Q8_0` MTP sidecar 2.8 GB（E2）。
- **能力**：单机 128 GB；MTP；262K native / 1M YaRN；HTTP OpenAI/Anthropic；README 单机 HTTP C1 34.8–55.8 tok/s（E2）。
- **本集群**：124 GiB + 117.2 GiB GTT 足够加载，但只剩约 13 GiB；需停 halogen 腾内存。
- **现况**：#758 在 124 GiB 上能起，但 2 并发崩、4 并发 500；重测 8.6 tok/s decode / 27.3 tok/s prefill；维护者 11-27 表示静态修复已进 main，但要求 issue 继续 open，等实机复测（E3）。
- **判定**：**PoC 可行，生产不可**。前置 = 111 GB 权重 + 停 halogen + 8090 端口 + 单/双/四并发验收 + 1 h soak + 与 halogen 同 prompt 对比。

### 5.2 Qwen3.8-27B 单机

- **权重**：BF16 pack 约 51.2 GB / Q8_0 约 27.2 GB；需 `tools/qwen35/convert.py` 从 HF 转换（E2）。
- **服务**：`strix-hip-qwen35-serve --model MODEL.gguf --context 4096 --slots 16 --packed-rows 32`（E2）。
- **本集群**：27.2 GB 单机余量充足；但没有现成 GGUF 镜像，仍需一次 50 GB 级搬运 + 转换。
- **判定**：**技术可行，可作为 T0 之后的低成本验证路线**；但不能替代 Qwen3.8-Flash-Next 的能力/质量。

### 5.3 DeepSeek 系列双机（重点）

#### 5.3.1 覆盖范围：只有 V4.1 Flash 1017

- 仓库的 DS 家族是 `deepseek41`，公开文档只写 **DeepSeek V4.1 Flash（1017 checkpoint）**；支持矩阵收据明确 scoped to「checkpoint 1017 with Q2 experts and 6.5-bit/trellis dense weights」（E2）。
- 三条形态：HIP USB4 pair；pair + RTX PRO 6000（layers 0-21 走 1 GbE）；单 RTX PRO 6000。**没有单 Strix Halo 节点路线**（模型放不下）。
- 本集群现役是 `DeepSeek-V4-Flash-0731-MXFP4.gguf`（156 GB），**不是 1017**；仓库没有 0731/V4-Flash 的 family/recipe。不能假设同一 loader 能读 0731；要用必须新增适配并做数值/精确性验证（E1/E2）。
- 资产：2-bit routed expert GGUF + 6.5-bit dense overlay（`c-u6.gguf`）+ trellis packs `ours-K4`/`ours-K5` + DSpark `*-DSpark-MXFP4.gguf` + vocab `core48k.bin`/`core32k.bin`；production identity 约 **72 GiB/node**（E2）。

#### 5.3.2 分布式架构与已公开能力

- **EP decode**：每节点持一半 routed experts + 一半 TP dense projection；每层交换 partial results；**EP device prefill**；**TP attention**；两 rank 各一个 DSpark drafter；batched decode；HTTP server（E2）。
- **传输**：两条直连 USB4（40+20 Gb/s）最理想；**一条也能跑**；`gpu_direct` 缺失时走 host streams；pinned 7.3-rc5 才有 GPU-direct；DKMS 可替换三模块但「仅在脚本层验证」（E2）。
- **已公开读数**（E2）：
  - HTTP C1 decode：code 60.2 / 54.4 / 59.1；prose 50.7 / 52.6 / 54.2；chat 31.8 / 31.7 / 35.4 tok/s（三档 prompt 长度）。
  - CLI TP2 prefill：785.7 / 1,681.7 / 1,522.3 tok/s（2K/8K/32K）；HTTP prefill 695.7 tok/s @1,971。
  - HTTP cohorts（8 slots / 8192 ctx）：C1 37.5 → C16 67.4 aggregate tok/s。
  - 72 GiB/node；两 rank 都按 production identity 装入。
- **精确性**：tokens / logits slice / attention state 在两 rank 上逐位相等；32K prefill 的 logits + state digest 相等；FAST prefill 用 1,280 行 teacher-forced gate；这些是仓库最强的质量证据（E2）。

#### 5.3.3 成熟度评分（本报告口径，非上游官方）

| 维度 | 证据 | 评级 |
|---|---|---|
| 功能完整度 | EP decode + EP prefill + TP attention + DSpark + batched HTTP + vision | A |
| 形式化状态 | pair/multi-node `packaged`；serve `connected` | B+ |
| 数值/质量验证 | 双 rank 逐位相等、32K state digest、FAST 1,280 行 gate | A- |
| 外部可复现性 | strix 引擎无独立复现（#116 not reproducible）；同模型/硬件在 StrixFold 有 one-chat 52.8 / code 70.7–74.5 tok/s 社区复现（不同引擎/权重） | C（引擎）/ B-（模型+硬件） |
| 运行前提 | 1017 专用资产、trellis、USB4 stream/DKMS、两 rank 同 identity | C+ |
| 稳定性 | #1437 链路高负载退化/崩溃后单向死锁；#1411 stock kernel 无 `gpu_direct` | C |
| 上游维护 | 12-10 仍有 DS PR #1444/#1450；DS 相关 issue/PR 196 条 | A |
| 发布工程 | 458 个 tag 全 `archive/*`，无 v\*，Releases 为空 | D |
| 社区/总线 | 44 stars / 10 forks / 单维护者 | C |

> 结论：**技术深度 A-，可运维/可复现 C**。它是「维护者实验室里的 Production」，不是「本集群可直接投产的 Production」。

#### 5.3.4 在本集群的运行前提

- **内核/驱动**：三站 6.17 都没有 `thunderbolt_stream`；stock 7.2.15 可走 host streams（#1411 环境）；pinned 7.3-rc5 才有 `gpu_direct`；DKMS 未在 6.17 验证。**当前不能直接起 pair**。
- **配对选择**：A/B 都 IOMMU on，是唯一符合「保持 IOMMU translated」的 pair；C `amd_iommu=off`，除非改内核参数。A/B 同时是现役 Qwen 节点，跑 DS pair 必须停掉它们的 halogen；只剩 C 单站，Qwen 服务会降级。
- **资产/构建**：1017 Q2 experts + U6 overlay + K4/K5 trellis + DSpark + vocab；两 rank 同 build、同 pack、同 context/slots；trellis 库需单独构建。
- **服务面**：DS serve 是 chat/completions/Responses，**没有 `/v1/messages`**；Claude Code 消费方需要适配层，或继续用 Qwen 的 Anthropic 面。
- **治理**：`cluster.py` 无 DS/strix backend；仓库自带 `strix.service`，直接 enable 违 ADR-0004；必须先 pin SHA，再决定是否加 backend。

#### 5.3.5 与现役 0731 RPC 的对比

| 维度 | 现役 `V4-Flash-0731` RPC | strix `V4.1-1017` pair |
|---|---|---|
| 权重 | MXFP4 156 GB，B head + A worker | Q2 experts + 6.5-bit overlay + trellis；72 GiB/node |
| 传输 | TB ring 上的 llama.cpp RPC | 2×USB4 理想 / 1 根可跑；host streams 或 `gpu_direct` |
| decode | DSpark 14.23 → 22.17 t/s（既有记录） | HTTP C1 31.8–60.2 t/s（不同 checkpoint/量化） |
| prefill | 既有 RPC 口径未在本表复测 | CLI TP2 785.7–1,681.7；HTTP 695.7 |
| 状态 | 生产运行中，三站 | pair/multi-node packaged，serve connected，本集群未部署 |
| 阻断 | 无 | 6.17 无 stream 模块、DKMS 未验证、0731 不兼容、资产/trellis 缺失、#1437/#1411、#116 不可复现 |
| 结论 | 当前唯一可用生产 | 纸面 1.4–2.7×，但**不同口径**；只有 T2 全部验收后才有替换价值 |

> 现役 0731 的 DSpark 读数来源：[2026-11-22_DSpark投机解码RPC落地与GLM加速面.md](./2026-11-22_DSpark投机解码RPC落地与GLM加速面.md)（14.23 → 22.17 t/s，接受率 68.7–76.6%）。

#### 5.3.6 判定

**当前不可部署**。不是「模型代码不行」，而是四件事同时成立：

1. 集群内核没有 pair 传输所需的 `thunderbolt_stream`，DKMS 未在 6.17 验证；
2. 现役 0731 权重不在 `deepseek41` 的公开路线内，必须重新获取 1017 专用 Q2+overlay+trellis+DSpark；
3. HTTP serve 只是 `connected`，且没有 Anthropic `/v1/messages`；
4. 上游没有 release/tag，原始 campaign 不可复现，只能 pin SHA + 自建回归。

**值得跟踪，但应在独立 pair 上做**：若愿意把 A+B 从 Qwen 生产里拿出来、装 DKMS 或 pinned 7.3-rc5、拉 1017 全套资产并构建 trellis，可以按 T2 验收；不要在现役三站上直接换内核。

### 5.4 GLM-5.3 / MiniMax M3.1 双机

- **权重**：GLM EXL3 4.05 bpw + native MTP；MiniMax M3.1 EXL3 3.06 bpw + DSpark；均需 trellis 库；现有 GLM GGUF / MiniMax M2.7 不匹配（E1/E2）。
- **形式化状态**：pair/multi-node=`validated`，serve=`connected`（GLM/MiniMax）；比 DS 的 pair `packaged` 低一档，但 serve 同档（E2）。
- **本集群**：6.17 无 stream 模块、C IOMMU off；#1331 GLM TP2 卡住；#1437 链路问题同样适用（E3）。
- **判定**：**现阶段不可部署**；与 DS 共用同一套内核/传输前置。

### 5.5 RTX PRO 6000

- 仓库有 CUDA 路线，但本集群无 NVIDIA 卡；主控 RTX 4060 8 GB 也不在支持档。判定：**不适用**。

---

## 6. 关键阻断点与外部证据

### 6.1 #758：单机 HTTP+MTP 未验收（124 GiB）

- 环境与我们的节点同类：124 GiB、`gfx1151`、111.3 GB `UD-Q4_K_XL` + distill-G sidecar。
- 现象：arena admission 已修，4 slots @33,280 context 可监听；但 **2 个并发请求进程退出**（`known-window shared expert was detached without its combine`），4 并发全 500。
- 吞吐：重测 **decode 8.6 tok/s、prefill 27.3 tok/s**，原因是 `automatic fp16 declined: decode-profile-not-dense-a8`；与 README 的 34–55 tok/s 差距大。
- 维护者口径（2026-11-27）：静态修复已进 main，但「**HTTP+MTP serving is not qualified**」，要求继续 open，等 124 GiB 实机复测。
- **对本集群的含义**：可以把「能启动」当作 PoC 通过，但**不能把它接到 Claude Code 之类的生产消费方**；T1 验收必须覆盖 2/4 并发与 1 h soak。

### 6.2 #1411：stock kernel 无 `gpu_direct`

- 现象：`ds41-pair check` 能过 stream/link 验证，但 `setup-usb4stream-lab` 写 `.../stream/0-2.0/data0/gpu_direct` 失败；stock kernel 的 `thunderbolt_stream` 只有 `busy_poll/in_hopid/index/out_hopid/ring_size/throttling`，**没有 `gpu_direct`**。
- 驱动系列针对 Linux **7.3-rc5**；若 stock kernel 自带 `thunderbolt_stream`，可走 **host streams**（#1411 的环境是 7.2.15，仅缺 `gpu_direct`）；要 GPU-direct 才需要 pinned 内核或 DKMS。
- DKMS 路线会替换 `thunderbolt` / `thunderbolt_stream` / `thunderbolt_net` 三模块，但仓库自述「仅在脚本层验证」，**6.17 ABI 未验证**。
- **本集群**：三站 6.17 连 `thunderbolt_stream` 都没有；所以 pair 只有三条路：等 stock 内核带模块、DKMS（未验证）、pinned 7.3-rc5（全局风险）。

### 6.3 #1437 / #1331：双机稳定性未闭环

- #1437：USB4 host-to-host 链路在高负载下退化，TP2 rank 崩溃后**单向死锁**（两台 Framework Desktop，kernel 7.3.6）。
- #1331：GLM-5.3 TP2 pair 在 MTP verify 窗口一个 rank 的 GPU 卡住（`producer of sequence N not published within the timeout`）。
- 这两条与「双机生产」直接冲突；即使驱动问题解决，也需要上游先关闭或给出稳定版本。

### 6.4 权重格式与获取

| 路线 | strix 需要 | 本集群现有 | 差距 |
|---|---|---|---|
| Qwen3.8-Flash-Next | UD-Q4_K_XL GGUF 111 GB + Q8_0 MTP 2.8 GB | `.hgn` v2 62 GB / abliterated 88.7 GB | 格式与体积都不同，需重下 |
| DeepSeek V4.1 | **1017** Q2 experts + 6.5-bit dense overlay + trellis + DSpark | `V4-Flash-0731` MXFP4 156 GB + dspark 10.9 GB | 版本/格式均不同；DSpark 也需按 1017 重取（现有 BF16 dspark 不一定兼容） |
| GLM-5.3 | EXL3 4.05 bpw + native MTP | 只有 4.6 GB MTP head；GGUF 目录几乎为空 | 主体缺失，格式不同 |
| MiniMax M3.1 | EXL3 3.06 bpw + DSpark | M2.7 UD-IQ4_XS 108 GB | 版本与格式都不同 |

**获取实测**：
- A/B 直连 `huggingface.co/.../resolve/...` 被 reset（`curl: (35) Recv failure`）。
- `hf-mirror.com` 单连接 32–64 MB 分片实测约 **0.52 MB/s**（A 0.532 / B 0.518）；按此 111 GB 约 60 小时。
- 本轮未做 aria2c 多连接/分片复测；该项直接决定 T1 是否值得启动。

### 6.5 工程与治理

- **端口**：三站 8080/8731 全占；strix 默认也是 8080，必须换端口或停 halogen。
- **内存**：111 GB 权重 + 2.8 GB MTP + KV 在 124 GiB 上只剩约 13 GiB；低于「8 GiB 站级预留 + 桌面/docker 开销」的安全边界。
- **管理面**：`cluster.py` 无 strix backend；仓库自带 `strix.service`，直接启用会与 ADR-0004 的「唯一管理面 / 无 daemon」冲突。
- **发布**：GitHub Releases 为空，无现成 DEB/RPM 可装；必须源码构建。
- **成熟度**：2.5 个月、44 stars、15 open issues、单维护者；适合实验，不适合作为生产单点。

### 6.6 DS 上游更新与可复现性（重点）

**更新节奏（E3，GitHub participation）**

| 周桶（旧→新） | commits |
|---|---:|
| 11-15 ~ 11-21 | 394 |
| 11-22 ~ 11-28 | 987 |
| 11-29 ~ 12-05 | 1,334 |
| 12-06 ~ 12-11（当前周，未完整） | **2,474** |

- 最近 100 次提交集中在 12-09/12-10，多为 merge train（#1430–#1436）；DS 侧仍有 PR #1444（DeepSeek-V4.1 HTTP hybrid rot_lut head）和 #1450（ATTN_A8 + joint-layer、defer unshared prefill snapshots）在 12-10 合入。
- 仍有开放中的大 PR #1454（Wave 5E：Default-ON optimizations、rot_lut4+6、DFlash2、GPU Vision、Full Family Parity）——默认值与全家族 parity 还在变。
- 搜索 `deepseek` 命中 **196** 条 issue/PR；其中 `is:issue` 只有 3 条（#1437/#1411 open、#116 closed），说明 DS 主要是工程 PR 在推进，公开缺陷集中在传输层。

**发布工程（E2/E3）**

| 信号 | 读数 | 含义 |
|---|---|---|
| tags | 已查 458 个，全 `archive/*`，无 v\* | 没有语义版本 |
| GitHub Releases | 空 | 没有可下载 DEB/RPM/tar.gz |
| `install.md` | 描述 0.1.0 包 | 只有文档，CI 未发布 |
| stars / forks | 44 / 10 | 小社区 |
| open issues | 15（含 PR） | 单维护者 |
| 许可 | Apache-2.0 | 可自建，但需自担回归 |

**外部可复现性（E3）**

- issue #116 要求复现 `cab238d6` 的 24-prompt campaign（8 EN + 8 ES + 8 code，256 generated tokens，三交替；49.97 overall / code 70.57）。
- 维护者 2026-11-19 承认：`cab238d6` 通过 GitHub commit endpoint 返回 **422**；原 24 prompt/模板/收据不在公开集；`scripts/bench/expected.json` 明确 `"workload_match": false`。
- 2026-12-06 关闭为 **not reproducible**：原话是「The historical cab238d6 snapshot, its 24 prompts and receipts are not available, so an exact reproduction cannot be supported」。
- 新的 `campaign-issue-116.md` 是**新基线**：用可访问 main commit + 公开 kit prompts，要求保留 source/asset/build hashes、prompts、raw receipts；但文档里的 Results template 仍是空表，仓库没有公开的新 campaign 结果。
- **对本集群的含义**：README 的 DS 头条数字不能当「可复现基线」；T2 必须自己按新 campaign kit 跑一套并保存 receipts，不能引用 49.97 / 70.57 作为验收值。

**结论**：strix 的 DS 代码更新快、精确性工程扎实，但**发布与自身可复现性是短板**；同模型/硬件在 StrixFold 有社区复现，说明不是模型/硬件不可行，而是 strix 的引擎/发布路径未被打通。

#### 6.6.1 社区复现现状（2026-12-11 检索）

**结论**：**strix 自身没有找到公开的速度复现**；但同一模型（V4.1 1017）在同一硬件（2× Strix Halo）上，**StrixFold** 有官方 + 多人社区复现。两者不是同一个引擎/权重配方，不能互相背书。

| 对象 | 来源 | 引擎/硬件 | 权重 | 读数 | 性质 |
|---|---|---|---|---|---|
| strix 自身 | issue #116 | `deepseek41` pair，2× Strix Halo | Q2 + 6.5-bit/trellis | **无公开结果** | 外部请求；维护者 2026-12-06 关闭为 not reproducible |
| strix 自身 | issue #1411 | 2× Framework Desktop，DS V4.1 TP2，plain TCP | 未说明 | **46 tok/s decode** | 外部反馈；配置命名（`COLL_KIND`/`TP_STRIPE`）更像 StrixFold/同类，不是 strix 的 `usb4auto` 路线 |
| StrixFold 官方 | repo README + `docs/RESULTS.md` | 2× Ryzen AI Halo 128 GB，2× USB4 | EXL3 2.9 bpw 211 GB + Engram 203 GB | **52.84 one chat / 1,543 prefill / 108 eight chats** | 项目自报，附测量方法与 raw manifest |
| StrixFold 社区 | `docs/COMMUNITY-RESULTS.md` | 5 组：Ryzen AI Halo / Bosgame M5 / Framework+MS-S1 / 2× Framework / GMKtec EVO-X2 | 同上 | **70.7–74.5 code / 40.5–42.4 prose / 1,222–1,381 prefill** | 第三方用户，含姓名/handle |
| StrixFold issue #83 | HIM0413 | 2× Minisforum MS-S1 MAX，TCP / RDMA | 同上 | **63.78 code / 42.96 prose / 1,418 prefill**（TCP）；RDMA 59.1 | 第三方实测，8 组配置 |
| StrixFold issue #8 | TheBeaninator | 2× Ryzen AI Max+ 395，100GbE | 同上 | **60.4 → 62.9 code / 46.1 → 48.1 prose** | 贡献者实测（RDMA vs TCP） |

**怎么读这张表**：

1. **模型/硬件层面：有复现。** StrixFold 的 one-chat 52.8 / code 70.7–74.5 / prose 40–43 / prefill 1.2–1.5k 与 strix 的 60.2 code / 50.7–54.4 prose / 785–1,681 prefill 同一量级 ⇒ **1017 在双 Strix Halo 上 50–75 tok/s 是可达的**，strix 的数字不离谱。
2. **引擎/配方层面：没有复现。** StrixFold 用 EXL3 2.9 bpw + Engram，strix 用 Q2 experts + 6.5-bit/trellis；权重、量化、传输、调度都不同。**不能拿 StrixFold 的 one-chat 52.8 / code 70.7–74.5 给 strix 的 60.2 背书**。
3. **strix 的数字仍只有维护者自报**；#116 明确 not reproducible；#1411 的 46 tok/s 按配置命名更像 StrixFold/同类，不是 strix `usb4auto` 路线。
4. **社区反馈集中在传输层**：#1437（链路错误/170,683-token prompt 超时/崩溃后单向死锁）、#1411（stock kernel 无 `gpu_direct`）、usb4-driver #10（询问 DMA-BUF 能否直接接 llama.cpp/vLLM）；**没有第二个外部用户报告 strix 的 DS 速度**。
5. **社区规模对比**：StrixFold 114 stars / 29 issues / Discord / 5 组社区结果（3 组第三方）；strix 44 stars / 10 forks / 无 release。**同模型同硬件已有更成熟的社区对照，strix 不是唯一/首选复现对象。**
6. **战略含义**：StrixFold 走 **plain USB4 `thunderbolt_net` TCP**，不依赖 `thunderbolt_stream`/pinned 7.3-rc5；测试内核 7.2.7、ROCm 10.0。本集群 B/C 有 ROCm 10.0，A/B 已有 `thunderbolt_net` 与 10.10.x 链路；#83 实测单线只比双线低约 1.8%（62.64 vs 63.78 code）⇒ **DS 1017 双机的内核门槛低于 strix pair**。代价：EXL3 2.9 bpw 211 GB + Engram 203 GB 资产、Zig/Python 构建、自身稳定性未在本集群验证。**StrixFold 自身的可行性/方案已单独成文：[StrixFold 本集群部署可行性调研与方案](./2026-12-11_StrixFold本集群部署可行性调研与方案.md)**（本文不再重复维护其细节）。

---

## 7. 与现役 halogen 的对比

| 维度 | halogen（现役） | strix（候选） | 判定 |
|---|---|---|---|
| 定位 | 单机容器，UMA，`.hgn`/GGUF | 单机/双机 C++ 引擎 | 单机同定位；双机是唯一增量 |
| 现役读数 | v2 62.11 GiB：decode 58.16 / 54.25；GGUF 39.42 / 35.97 | README 34–55；#758 124 GiB 实测 8.6 | strix 无明显优势 |
| 权重开销 | 62 GB `.hgn`（可回退 GGUF） | 111 GB UD-Q4_K_XL + 2.8 GB MTP | strix 更大，余量更紧 |
| 服务面 | 8080/8731，生产消费方已接 | OpenAI/Anthropic | 同档 |
| 多机 | 无（单机） | pair TP2 / EP | strix 有增量，但被内核阻断 |
| 成熟度 | 三站同版、digest pin、生产运行中 | 2.5 个月、无 release、open issues | halogen 更稳 |
| 治理 | `cluster.py` + container plan | 无 backend，自带 systemd | strix 接入需新增 backend，且不能违 ADR-0004 |
| 许可 | 闭源容器 | Apache-2.0 | strix 更开放，但不是决策主因 |

> 现役读数来源：[v2-hgn/results-v2.md](../../spec/rpc-optimization/o138-p3-20261024/v2-hgn/results-v2.md)（短/长 decode 58.16 / 54.25，GGUF 39.42 / 35.97；本轮未复测）。两者 prompt / 采样 / 量化不同，不能直接当同口径 AB。
>
> DS 双机的专项对比见 §5.3.5；本表只比较单机 Qwen/halogen。

---

## 8. 分级结论与建议

### 8.1 T0（可立即做，零生产影响）

- 在 C 站（989 G 空闲，core-10.0）装 ninja，clone 到 `/data/lab/strix-halo-engine-lab`，用 `-DCMAKE_HIP_ARCHITECTURES=gfx1151 -DSTRIX_ENABLE_HIP_RUNTIME=ON` 构建 `strix-hip-decode-token`；跑 `strix-hip-host-header-tests` + smoke；**不加载 111 GB 权重**。
- 验收：构建成功；`--help` / `--print-effective-config` 可运行；站上无系统改动；回滚 = 删除目录。
- 约束：不要 `systemctl enable strix`；不要占 8080/8731。

### 8.2 T1（有条件 PoC，单机 Qwen）

- 前置：111 GB 权重落地并 SHA256 校验；停 C 站 halogen 腾内存；用 8090；`STRIX_SERVE_T16K=0`；不加显式 `--known-prefix-*`；单请求 / 2 并发 / 4 并发；1 小时 soak；记录 MemAvailable。
- 门槛：2/4 并发不崩；decode ≥ 现役 halogen 的 0.8×（同 prompt / 同 max_tokens / 同温度）；MemAvailable ≥ 8 GiB；无 OOM / 进程退出。
- 任一不满足 ⇒ 停止，不进入生产。

### 8.3 T2（暂缓，DS 双机）

- **前置（缺一不可）**：
  1. **独立 pair**：A+B（IOMMU on，唯一合规 pair）或 B+C（需重开 C 的 IOMMU）；必须把 pair 从 Qwen 生产里拿出来，C 单站承载 Qwen。
  2. **内核**：有 `thunderbolt_stream` 的 stock（如 7.2.15，host-only）或 pinned 7.3-rc5（`gpu_direct`）；DKMS 先在测试节点验证 6.17 ABI，失败即停。
  3. **资产**：V4.1 1017 的 Q2 experts + U6 overlay + K4/K5 trellis + DSpark + vocab；两 rank 同 build/同 pack；trellis 库构建成功。
  4. **上游**：#1437 / #1411 关闭；#116 的新 campaign 至少有一套公开 receipts；DS serve 路径有独立验收。
  5. **治理**：pin SHA + 自建回归；不跟 main；不直接 `systemctl enable`。
- **验收门槛**：两 rank tokens/logits/state 逐位相等；1/2/4/8 并发不崩；1 h soak；72 GiB/node 下 MemAvailable ≥8 GiB；无链路退化/单向死锁；decode/prefill 达到新 campaign 自己的 receipt（不是 49.97 / 70.57 头条）。
- 不建议在现役三站上换内核；如必须，先做整机快照与回滚演练，并停 RPC / halogen。
- **若目标只是 DS 1017 双机**：先按 §6.6.1 评 StrixFold（plain USB4 TCP，不依赖 `thunderbolt_stream`）作为低门槛对照；strix pair 只在确实需要 Q2+6.5-bit/trellis 配方时再进 T2。

### 8.4 T3（不适用）

- RTX PRO 6000 路线；集群无 N 卡。

### 8.5 最终建议

- **保持 halogen 为生产**；strix 仅作 C 站离线实验；先 T0，再决定是否投入 111 GB 下载；双机路线等上游成熟或单独节点。
- 若目标是「用 strix 替代 llama.cpp RPC 双机」，当前证据不支持；若目标是「单机 Qwen 的另一个实现」，先证明它比 halogen 更快/更稳，否则没有引入理由。
- 若目标是 **DS 系列**：继续用现役 `V4-Flash-0731` RPC；若要上 1017，**先评 StrixFold**（plain USB4 TCP，不依赖 `thunderbolt_stream`；已有 one-chat 52.8 / code 70.7–74.5 tok/s 社区复现），把 strix pair 作为需要 Q2+trellis 配方时的第二对照；两者都需新资产与独立验收。

---

## 9. 未实测 / 待确认

1. 在 core-10.0 / HIP 7.15 上构建（仓库测试 10.1 / 7.16）。
2. 6.17 内核上单机 HIP 运行（仓库测试 7.4-rc1）。
3. #758 的 11-27 静态修复在 124 GiB 实机上的 2/4 并发是否已消除。
4. 111 GB 权重用 aria2c 多连接/分片的实际吞吐（本轮只有单连接 0.52 MB/s）。
5. 124 GiB 节点上 111 GB 权重 + sidecar + 桌面/docker 的余量是否稳定 ≥ 8 GiB。
6. 双机在 6.17 上是否存在绕过 `gpu_direct` 的 host-only 传输路径（strix 文档要求驱动；StrixFold 的 plain USB4 TCP 是候选，未在本集群实测）。
7. trellis 库的公开来源与构建（仓库 `third_party/` 只有 `stb`；文档要求外部 `TRELLIS` checkout）。
8. strix 与 halogen 的同 prompt / 同温度 / 同 max_tokens 对比（本轮只有不同口径的公开数字）。
9. `cluster.py` 新增 strix backend 的接口与 ADR-0004 合规性（自带 systemd 服务不能直接 enable）。
10. 111 GB 权重 + 2.8 GB MTP 的 SHA256 / 来源可信度（第三方镜像，需按仓库 recipe 的 pin 校验）。
11. `deepseek41` loader 是否能读本集群现役 `V4-Flash-0731`（公开文档只覆盖 1017；未实测，不能假定兼容）。
12. 1017 的 Q2 experts + U6 overlay + K4/K5 trellis + DSpark + vocab 的获取、SHA 与磁盘/内存预算（未实测）。
13. 6.17 上 DKMS 三模块的编译/加载/`gpu_direct` 是否可用（文档只做脚本级验证；未实测）。
14. DS serve 的 2/4/8 并发稳定性、崩溃恢复，以及 `/v1/messages` 适配（当前只有 chat/completions/Responses）。
15. #116 新 campaign 的独立复现（仓库只有模板，无公开结果）；另需 strix vs StrixFold 同 prompt/同模型/同硬件的交叉对比（权重/引擎不同，未实测）。

---

## 10. 证据来源

- 仓库主页：`https://github.com/hyukudan/strix-halo-engine-lab`
- Getting started（硬件/构建/运行）：`docs/getting-started/README.md`
- Qwen3.8-Flash-Next 单机：`docs/models/qwen3.8/README.md`
- Qwen3.8-27B 单机：`docs/models/qwen3.8-27b/README.md`
- DeepSeek V4.1 双机：`docs/models/deepseek-v4.1/README.md`
- DeepSeek V4.1 production defaults：`docs/models/deepseek-v4.1/production-defaults.md`
- DeepSeek issue #116 campaign 新基线：`docs/models/deepseek-v4.1/campaign-issue-116.md`
- 双机传输与 USB4 DKMS：`docs/pair.md` / `docs/usb4-dkms.md`
- GLM-5.3 双机：`docs/models/glm-5.3/README.md`
- 安装与运行时依赖：`docs/install.md`
- 支持矩阵：`docs/support-matrix.md`
- 双机设置：`docs/pair-setup.md` / `docs/engine/serve/two-node.md`
- USB4 驱动：`https://github.com/hyukudan/strix-halo-usb4-driver`
- issue #758：`https://github.com/hyukudan/strix-halo-engine-lab/issues/758`
- issue #1411：`https://github.com/hyukudan/strix-halo-engine-lab/issues/1411`
- issue #1437：`https://github.com/hyukudan/strix-halo-engine-lab/issues/1437`
- issue #1331：`https://github.com/hyukudan/strix-halo-engine-lab/issues/1331`
- DS issue #116（not reproducible）：`https://github.com/hyukudan/strix-halo-engine-lab/issues/116`
- DS PR #1444 / #1450 / #1454：`https://github.com/hyukudan/strix-halo-engine-lab/pull/1444` · `https://github.com/hyukudan/strix-halo-engine-lab/pull/1450` · `https://github.com/hyukudan/strix-halo-engine-lab/pull/1454`
- StrixFold（同模型/同硬件的社区复现）：`https://github.com/Shoestring-dev/StrixFold` · `docs/RESULTS.md` · `docs/COMMUNITY-RESULTS.md`
- StrixFold issue #83（第三方 8 组配置）：`https://github.com/Shoestring-dev/StrixFold/issues/83`
- StrixFold issue #8（100GbE TCP/RDMA）：`https://github.com/Shoestring-dev/StrixFold/issues/8`
- 周提交统计：`https://api.github.com/repos/hyukudan/strix-halo-engine-lab/stats/participation`
- releases / tags：`https://api.github.com/repos/hyukudan/strix-halo-engine-lab/releases` · `https://api.github.com/repos/hyukudan/strix-halo-engine-lab/tags`

---

## 附录 A：E1 取证命令（只读）

```bash
# 三站通用
uname -r; cat /proc/cmdline
ls -d /opt/rocm* /opt/rocm/core-*; /opt/rocm/core-10.0/bin/hipconfig --version
cmake --version; g++ --version; ninja --version; python3 --version
free -g; cat /sys/class/drm/card1/device/mem_info_gtt_total
df -h /data /home
ls /data/models; find /data/models -maxdepth 5 -name '*.gguf' -printf '%s %p\n' | sort -nr | head
lspci -nn | grep -iE 'thunderbolt|usb4'
for d in /sys/bus/thunderbolt/devices/?-*; do cat "$d/device_name" 2>/dev/null; done
lsmod | grep -E 'thunderbolt|usb4'; modinfo thunderbolt_stream
ss -ltn | grep -E ':8080|:8731'
```

> 以上均为只读；未执行 `git clone` / 构建 / 下载 / 停服务。

## 附录 B：口径说明

- `decode tok/s` 均为生成阶段，不含 TTFT；不同引擎的 prompt / 采样 / 量化不同，不能直接横比。
- `124 GiB` 是 `free -g` 的 total；`GTT 117.2 GiB` 来自 `mem_info_gtt_total = 125829120000 B`。
- #758 的 8.6 tok/s 是该用户在同款 124 GiB 节点、111.3 GB 权重、automatic T8192 下的读数；**不是本集群实测**。
- 本轮 HF 吞吐是单连接、单文件、`gpt2` 分片测试；只代表该时段该路径，未做多连接/aria2c 复测。
- `72 GiB/node` 是 DS production identity 的权重 + 状态 + workspace 预算，不是下载文件大小；下载体积需按 HF 资产清单另算。
