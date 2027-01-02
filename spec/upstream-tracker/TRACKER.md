# 上游跟踪台账：当前生产模型的上游状态 + 引擎基线（单一真源）

***

id: upstream-tracker
type: tracker
version: 4.8
status: active（维护中）
date: 2027-01-02
depends: [vulkan-version-control-UPGRADE_SOP v1.0, operator-optimization-DESIGN v1.1, model-eval-MODEL-SOURCING v1.0]

> **用途**: 本集群所有「上游活数据」的**单一真值台账**——按**当前生产模型**锚定的上游 PR/Issue 状态、现役引擎基线、以及上游变动对集群的触发动作。**状态变更必须回写本表**。
> **★ 2026-12-15 重构（v3.53 → v4.0）**：用户裁定「上游引擎跟踪需要锚定当前生产模型」——旧表 §1.2（DeepSeek V4 算子链）/ §1.2b / §1.2c / §1.4（分布式索引）/ §1.6–§1.30（历史复核）/ 旧 §2 / 旧 §5（3.x 变更日志）共 ~363 KB **全量冷存**到 `archive/upstream-tracker/TRACKER-cold-2026-12-15.md`（逐字节快照，节号原样保留）。本热表只留"当前要跟踪什么 + 现在什么状态 + 下一步做什么"。
> **核查仪式**: 每次会话触碰本表主题 → 先看文末「最近一次复核」；> 2 天则 fetch 上游核对，状态变化只改本表（历史明细由冷档承载）。
> **关闭标准**: 条目失效（PR merged 且集群已验证 / 模型退役）→ 移入冷档；引擎基线随每次 UPGRADE_SOP 升级原子更新本表。

***

## 0. 跟踪范围（锚定当前生产模型）与冷热机制

### 0.1 跟踪范围（2026-12-15 用户裁定）

| # | 当前生产模型 | 引擎 / 形态 | 跟踪什么 | 来源 | 明确不跟踪 |
|---|---|---|---|---|---|
| 1 | **GLM-5.3-Flash**（A/B/C 按需）· **Mistral 5 Nano**（A/B/C 按需） | **Crucible**（`CRUCIBLE_MODELS`，:8790，按需 `nohup`；现役 v0.63.0 + full-k54 trunk） | Crucible 上游 releases / CHANGELOG / 性能与稳定性（GLM-5.3 · NemoChonk/Nano · DSA · MTP · KV pool） | `jaedync/crucible-strix-halo` | 未部署插件/实验档（只观察） |
| 2 | **MiniMax M2.7**（`m27-q4ks`，单机） | 单机 llama（studio HIP，`BACKEND=unsloth`，b13099） | 单机 llama 引擎的**性能提升** PR/issue：minimax-m2 权重路径 · Vulkan/HIP 算子 · MoE · KV/上下文 · 加载 | `ggml-org/llama.cpp` | CUDA / Metal 专用项 |
| 3 | **Qwen 系列**：Qwen3.8-Flash-Next（含 1M / abliterated）· Qwen4-35B-A3B | **halogen 容器**（0.20.7 / 0.23.4） | **只跟踪 halogen 进展**：tags / CHANGELOG / issue / PR | `peonist-ai/halogen-flash-server` | llama.cpp 的 qwen 相关（生产不走它） |
| 4 | **DeepSeek V4.1 Flash 1214**（B-C 双机 TP2） | **StrixFold**（专用引擎；本地部署快照 `23fe13fadb4a`，上游 main `a371cd10b085`） | StrixFold 上游 PR/issue + 1214 资产/lock 的上游变化 | `Shoestring-dev/StrixFold` | llama.cpp 的 `deepseek4` / `deepseek41`（1214 不走它） |
| 5 | **机会面**（每轮扫描，不锚定单一模型） | — | (a) 原本**需双机**的模型（>124 GiB 权重）出现**专用剪枝/量化版本**、可单机部署；(b) 出现**类似 halogen / StrixFold 的高性能专用引擎** | HF API 检索 + GitHub 检索 | 通用新模型发布 / 无所谓"专用"的常规量化 |

**已退役、不再跟踪**：
- `glm-5.3-flash` llama RPC（2026-12-22 退役）— 旧 §1.1 的 llama.cpp GLM 跟踪项（#31415/#33586/#30093/#29418/#33979/#30268/#27917/#32045/#30113 均 open；12-10~15 已合 #34302/#34357/#33937/#34027/#34669）随 RPC 退役转历史；A/B 热副本与 conf 已删，权重冷存 `E:\LLM Model\GLM-5.3-Flash-GGUF\UD-IQ4_XS`；GLM 现归 §1.1 Crucible。
- `deepseek-v4-flash-0731` — 权重与 conf 已删（2026-12-15）；`/opt/llama.cpp-dspark2-20261122`、DSpark 线不再跟踪。
- `qwen3.8-27b-mtp`、`gpt-oss-*`、`nvidia-nemotron-*`（2026-12-10 退役）。
- 退役模型的旧跟踪节（如 DS V4 算子链、V4.1 社区档、DSpark 复核）已随全量历史进冷档，需要时到冷档查原节号。

### 0.2 冷热机制（hot / cold）

- **热（本文件）= 活表**：只放 ① §1 各生产模型的活跃上游项 ② §2 现役引擎基线 ③ §3 未闭环动作队列 ④ §4 冷档指针 ⑤ §5 最近 ≤10 条变更日志。**目标体量 ≤ 40 KB**（v4.0 实测 21.8 KB）。
- **冷（`archive/upstream-tracker/`）= 历史归档**：只追加不改写。现有 `TRACKER-cold-2026-12-15.md`（v3.53 全量，552 KB）与 `CHANGELOG-<YYYY>.md`（§5 剪出的旧行，首次轮转建立）。
- **轮转阈值（单一真值 = `ops/rpc_tracker_rotate.py` 顶部常量；改阈值两处同步）**：

| 指标 | 软阈值（WARN） | 硬阈值（必须轮转 / FAIL） | 处置 |
|---|---|---|---|
| 热表总字节 | ≥ 32 KB | **> 40 KB** | 按 §1/§3 把旧条目/已关闭项移冷；§5 溢出先跑脚本 |
| §5 变更日志数据行 | > 8 行 | **> 10 行** | `--rotate --go` 自动剪最旧行 → `CHANGELOG-<YYYY>.md` |
| 单个 `###` 节（模型节） | ≥ 5 KB | **> 8 KB** | 该节旧条目移冷（人工）；热表只留活跃项 |
| 冷档单文件 | — | > 2 MB（WARN） | 按年 / 按快照拆分 |
| 复核时效（§5 最新日期距今） | > 14 天 | **> 30 天** | 重新核对上游并写 §5 / §1 |

- **自动化脚本**：`ops/rpc_tracker_rotate.py`（纯本地、幂等、不联网）

```powershell
py -3 ops\rpc_tracker_rotate.py --check          # 体检：按上表逐项 PASS/WARN/FAIL；有硬违规 exit 1
py -3 ops\rpc_tracker_rotate.py --rotate         # 预演 §5 剪哪几行（不改文件）
py -3 ops\rpc_tracker_rotate.py --rotate --go    # 执行：剪最旧行 → 追加冷档 CHANGELOG-<YYYY>.md → 重写热表
```

  - `--rotate` 只处理 §5 溢出（可自动、可逆：行仍在冷档）；**总字节 / 单节超限属人工**（需判断哪条已失效）。
  - 固定顺序（每次更新本表后）：写 §5 新行 → `--check` → 有 FAIL 跑 `--rotate --go` / 人工移冷 → 再 `--check` 到 PASS。
  - 未登记进 `rpc_check` 门禁（避免改 `CHECKS` 计数影响既有断言）；需要强制时可挂 pre-commit 或 `rpc_check --only`。
- **读法**：查「现在要做什么」→ 热表 §1 / §3；查历史数值 / 旧节号（如 `§1.1` 的 10-02 结论）→ 冷档同号节。
- `archive/` 不被 doclinks 检查，冷档引用只写纯文字参见。

***

## 1. 上游跟踪（按生产模型 · 2026-12-26 复核）

### 1.1 GLM-5.3-Flash / Mistral 5 Nano —— Crucible（按需引擎）

> **基线（2027-01-02 复核，E1：A/B/C 实测）**：三站现役 **`v0.63.0`**（commit `986eb9d1169e7678dc3c3526ae8622f01deb7b13`，2027-01-02 切换；旧 `v0.58.2` tar 冷存 `E:\LLM Model\crucible-v0.58.2-…tar.gz` / 清单 `cold-archive-20270102.sha256`，站上 `~/crucible-v0.58.2` 回滚；`v0.55.0` / `v0.51.4` 仍在冷档/站上）；Nano 配方加 full-k54 `--trunk`（pinned 1.88 GB，sha256 已核）。生产形态：`CRUCIBLE_MODELS`（`:8790` 按需 `nohup`；GLM `sc_2.60bpw` ctx 262144，Nano `9cd610c3` ctx 1048576；裸名默认 A；`mem_gib=60` / 预检 68）。**上游最新 release `v0.63.0`**（2026-12-29T07:13:59Z，manifest commit `986eb9d1…`；12-26 后连发 v0.59.0–v0.63.0）；现役 = 最新 release（不追 main `dc6a4491`）。

**上游 release 要点（v0.55.0 → v0.63.0，v0.63.0 已部署）**
- **v0.56.0**：Muse-Glimmer 第 7 插件；live in-place slot append（Nano 思考帽→答案首 token 20x 提速）；Nano Pixtral vision BF16 WMMA（2.87–5.34x）；KV cold age limits。
- **v0.57.0**：**Nano 无损 DFlash2**（`--dflash DIR` opt-in，MTP-3 仍默认；opt-in linear adaptive 推理 +20.8%）；**`--thinking-loop-guard on` 默认** + `--thinking-answer-room` 默认 `auto`；mid-prefill checkpoints / Anthropic `cache_control`；`GET /v1/identity`。
- **v0.58.0**：多轮前缀缓存补齐 7 族（GLM-5.3 投机 turn-end KDA/MTP checkpoint）；**GLM-5.3 decode +23.6% @R8 MTP-3**（R4 +2.0%，AR +0.6–0.9%）；**Nano native prefill 3,471 tok/s @16K** + `Q8_G64` expert down-proj（KL −19.27%，+22.7 MB）；320K 会话准备 1s→25ms；40+ 修复；Linux 7.3 gfx1151 GPU freeze 告警。
- **v0.58.1**：修 v0.58.0 Qwen4/Flash-Next decode 回退（非本集群生产模型）。
- **v0.58.2**：NemoChonk 默认统一：16K prefill 默认开 + 无损 native_prefill 默认开（+4,480 MiB） + `setup --model nemochonk` 默认 `full-k54` trunk（1.88 GB EXL3 sidecar）；修 native GDP scan；旧 config 保持 stock。
- **v0.59.0**：Muse-Glimmer 第 8 插件；Engram paged reads + fixed-read sanitizer；UMA arena 优化（2MiB locked arenas）。
- **v0.60.0**：KV pool 自适应 shrink/grow；prefill chunking + draft head 优化；MTP/DSpark 接口改进；MoE cache 预取。
- **v0.61.0**：多模型 sidecar + 短 catalog 别名；NemoChonk safe landing + opt-in `--tool-call-retry`；v2 评估面板；GLM-5.3 decode 提速（#324）。
- **v0.62.0**：KV pool idle shrink seconds 配置化；多模型 API key 管理；cold KV eviction（`--kv-idle-shrink-seconds`）。
- **v0.63.0**：HSA_SVM_FOR_PAGED_MEM guard；2MiB locked arenas；fixed O_DIRECT io_uring；LLRU eviction（+2.3% 至 +3.1% on GB10 @ 4 streams，identical tokens #676）。

**v0.63.0 资产**：`crucible-v0.63.0-linux-x86_64-gfx1151.tar.gz`（135,799,914 B，sha256 `a406c15fed4b1d998158a4a860d9ac29f17b4fb0180d2f3b0b5adabc2867ce4a`；manifest tag v0.63.0 / commit `986eb9d1169e7678dc3c3526ae8622f01deb7b13`；9 插件，新增 `libcrucible_hy4flash.so`）；旧 v0.58.2 资产 126,059,154 B sha256 `c5b9968324429287e86134fb9246f98b1872addf109366cfaa3d78e97c0676be`（已冷存 `E:\LLM Model`）。

**判定（2027-01-02）**：**三站现役 v0.63.0 + full-k54 trunk**（不追 main `dc6a4491`）。A 站影子验收 PASS（同日 v0.58.2 基线对照，64k/128k 字符）：**Nano** prefill 2,647.8→**3,013.8 t/s（+13.8%）** / 2,666.5→**2,844.8（+6.7%）**，decode 97.0→107.9 / 86.9→113.6 t/s，GTT 67.78→**62.42 GB**、MemAvail 57.96→**62.94 GiB**；**GLM** prefill 600.4→614.1（+2.3%）/ 604.5→617.0（+2.1%），decode 35.8→33.7 / 27.0→27.8 t/s（无回退），GTT 114.41→114.40 GB、MemAvail 13.82→13.80 GiB；双模型 smoke/identity/metrics/4 并发全 200；详见迁移方案 §24。

**三站切生产（2027-01-02，E1）**：v0.63.0 tar 分发 B/C 并 `sha256sum -c`、9 成员 sha256 与 A/manifest 一致；三站 `~/crucible` 切 **v0.63.0**（`~/crucible-v0.58.2` 回滚，`setup --check` 插件自 `~/crucible/` 加载）。**A 生产实跑**：`cluster.py load mistral-5-nano`（READY、identity 0.63.0 / `986eb9d1…`、trunk=true、chat `PROD_V063_OK`；MemAvail 66.2 GiB / GTT 62.39 GB）与 `glm-5.3-flash`（READY、`PROD_V063_OK`；MemAvail 13.6 GiB / GTT 114.4 GB）→ unload → 恢复 A halogen（容器重建，8080/18083/18084 health 200）。**B/C 仅安装切换未实跑**（无 crucible 进程；B-C StrixFold pair 未停，18084=200）。旧 v0.58.2 tar 冷存 `E:\LLM Model\crucible-v0.58.2-linux-x86_64-gfx1151.tar.gz`（126,059,154 B，sha256 `c5b99683…`）+ `crucible-v0.58.2-SHA256SUMS` + 清单 `cold-archive-20270102.sha256`；`CRUCIBLE_MODELS` pin 同步 v0.63.0 / `986eb9d1…`。

### 1.2 MiniMax M2.7 —— 单机 llama.cpp（HIP / Vulkan）

> **基线**：生产单机 M2.7 = studio 自带 HIP **`b13099-mix-fd2a566`**（`1.1.1-dev`，12-10 三站升级；conf `BACKEND=unsloth`）。`/opt/llama.cpp` = `master-d521ac52`（Vulkan，RPC 用）。A/B 结果（2026-12-10，32k）：旧 Vulkan 44.38/15.30 → 新 Vulkan `182.32/14.97`（prefill **+310.8%**，decode 持平）；旧 HIP 143.07/7.45 → 新 HIP `201.97/7.70`（prefill **+41.2%**）；128k 单站 OOM ⇒ **No-Go**；生产未切。

**已合并（12-10 A/B 构建已含：`m27-d521ac52`）**

| PR | 内容 | 状态 |
|---|---|---|
| [#33170](https://github.com/ggml-org/llama.cpp/pull/33170) | `vulkan: optimize expert selection in topk_moe` | ✅ Merged 12-09 |
| [#33172](https://github.com/ggml-org/llama.cpp/pull/33172) | `vulkan: add support for kv rows to Flash Attention` | ✅ Merged 12-02 |
| [#34030](https://github.com/ggml-org/llama.cpp/pull/34030) | `ggml-alloc: reuse view parents in place` | ✅ Merged 12-07 |

**open / 观察（含 M3 同族，防将来迁移）**

| PR/Issue | 内容 | 状态（12-15） | 备注 |
|---|---|---|---|
| [#34427](https://github.com/ggml-org/llama.cpp/pull/34427) / [#32614](https://github.com/ggml-org/llama.cpp/pull/32614) / [#33111](https://github.com/ggml-org/llama.cpp/pull/33111) | M3: `-sm tensor` / sparse attention mask / indexer tensors | 🔴 open（12-04~11） | M3 专用；观察同族演进 |
| [#29949](https://github.com/ggml-org/llama.cpp/issues/29949) | `MoE expert cache with GPU-resident LRU` | 🔴 open（12-09） | 通用 MoE 性能面（M2.7 可能受益，未验） |
| [#34224](https://github.com/ggml-org/llama.cpp/issues/34224) | `release and restore the MoE expert cache at runtime` | 🔴 open（12-15） | 通用 MoE 性能面 |
| [#34646](https://github.com/ggml-org/llama.cpp/issues/34646) | `vulkan: cap scalar flash attention at 8 rows for large heads on AMD GCN` | 🔴 open（12-14） | Vulkan FA 修正（是否命中 M2.7 未验） |

> **llama.cpp 上游（2026-12-23 复核，E1：GitHub API）**：最新 release **`v1.2.0`**（2026-12-16T10:52:54Z）；master 最新 `70138320ccbce7c21f6a59cb34c2d01f786dbbbe`（2026-12-23T12:48:00Z）。v1.2.0 概述：新增 clef-2、Cohere Transcribe 2.0、NVIDIA Nemotron 3.5 Decision 8B BF16、Spark 2.5 DSpark drafts、Kolibri 更名 Bienenelfe；MoE cache in-graph expert lookup / pipelined direct I/O / prefill scratch 复用等；文档记 Nano GGUF PR #35028/#35052 在现役 `d521ac52` 之后合入。三站 `/opt/llama.cpp -> /opt/llama.cpp-master-d521ac52`（`1.1.1-dev`，build 2026-12-10，RPC v11.0.0，`provenance_gap` 保留）。

**判定（12-23）**：M2.7 专属 open PR 本轮检索未见；生产维持 studio HIP。**llama.cpp 升级低优先级暂缓**——GLM RPC 已退役、Qwen→halogen、GLM/Nano→Crucible，生产面仅剩 M2.7（studio HIP）与遗留回退；未来若需再按 UPGRADE_SOP 影子构建 `v1.2.0`（或选定 master），并补 provenance / MANIFEST / `inventory/engine-versions.yaml`。**下次 M2.7 升级前须补 HIP vs 新 Vulkan 对照**（旧 A/B 只测了旧 Vulkan vs 新 Vulkan、旧 HIP vs 新 HIP）。

### 1.3 Qwen 系列 —— halogen（只跟踪 halogen 进展）

> **基线（2026-12-30 复核，E1：GitHub API + GHCR manifest + 三站实测）**：生产 Flash-Next **`0.20.7`**（`HALOGEN_IMAGE` pin `sha256:77307344…`）；Qwen4-35B-A3B **`0.23.4`**（`HALOGEN_IMAGE_QWEN4` pin `sha256:2a239d9f…`，三站同版；0.22.2 已删）。上游最新 tag **`v0.27.0`**（2026-12-29T16:49:40Z，commit `2be493297fd3`）；其前 **v0.26.0**（`7eb2e888e2b3`，12-24T14:43Z）、**v0.25.0**（`8c6f390dff66`，12-23）、**v0.24.2**（`bf37bb2d`，12-24T11:53Z）、**v0.24.1**（`c4a18230`，12-23T13:04Z）、**v0.24.0**（`d4cdd30a`，12-23；ht5 checkpoint）。GHCR manifest：v0.27.0 `sha256:???`、v0.26.0 `sha256:???`、v0.25.0 `sha256:???`、v0.24.2 `sha256:5ae3e6ddc246…`、v0.24.1 `sha256:370c25163246…`（均 200，需拉取验证）；NJU/chenby 镜像同步中。

**上游 CHANGELOG（v0.24.0 → v0.27.0）**：
- **v0.27.0**（12-29）：LoRA adapters on Loom programs，picked per request；更多推理空间 in short Loom replies。
- **v0.26.0**：Qwen3.8 新 4-bit checkpoint（`qwen38-27b-ht4.hgn`）、图像输入、LoRA adapters，**decode ~40% faster** than 0.1.4、prefill long prompts + few% faster。
- **v0.25.0**：视觉塔 + 更长上下文支持。
- **v0.24.2**：Loom 请求默认/图像缓存/必选工具调用 + schema/logit_bias 更广；Qwen4 短 prompt 首 token 更快；**两个 Qwen MoE 模型（含 Flash-Next）** 非英文多轮从上一回复末尾续接（不再重读回复）；GGUF 启动拒绝改清晰提示（#324）。
- **v0.24.1**：Loom 程序槽数启动修复 + 负载下引擎退出修复；内存不足时请求等待而非退出引擎（**其余模型不变**）。
- **v0.24.0**：ht5 checkpoint（Qwen4 需新权重）；DFlash2 drafter；修复 joint_commit 崩溃（#328）。

**issues（12-30，按相关度）**
- **新关（12-29）**：#350 等 v0.27.0 相关。
- **新开**：#348（v0.24.2 Qwen4 JSON-constrained sampled temp>0 间歇 400 `token N is illegal`；16 槽场景，本集群 4 槽未命中）、#347（v0.24.1 wide draft head 在 16 槽饱和被拒→2 t/s 地板）、#346（KV pool `no room for N positions` → held regions 被遗忘 ~266 次/天；flash-next 0.23.3 改池配置；观察）、#343/#342/#344（Loom 图像前缀缓存/参数默认/上下文溢出）。
- **沿用**：#320（Qwen4 19 GiB ngram 表）、#321（prompt cache chunk）、#295（磁盘 cache 淘汰；Flash-Next 待 next update）、#324（GGUF 不读）、#309/#306/#301（Qwen4 thinking stall）、#85 等 open。

**判定（12-30）**：生产零改动——Flash-Next 保持 `0.20.7`；Qwen4 保持 `0.23.4`（ht4）。升级候选：**Qwen4 → `0.26.0/0.27.0`**（decode ~40% faster + LoRA + 图像输入，ht4 权重沿用；先影子 A/B 验 prefill/decode/采样/LoRA 工作流，留意 #348）；Flash-Next 可评 `0.26.0/0.27.0`（新 checkpoint、LoRA、图像、40% decode 提速，需验证与现有 abliterated/1M 配方兼容）；`0.24.0` ht5 需新权重，不优先。

### 1.4 DeepSeek V4.1 Flash 1214 —— StrixFold（专用引擎）

**12-30 复核（E1：GitHub API + 三站实测）**：上游 `Shoestring-dev/StrixFold` `main` 最新 **`a371cd10b085`**（2026-12-30T00:27:14Z，"docs: willaien's 1214 pack is nixlab's"），较 12-26 `8ba268fbf67a` **ahead 13 commits**；无新 release/tag（仍仅 `setup-2026-11-25`）。三站 `/opt/strixfold/deploy/current -> 23fe13fadb4a`（本地导入 `23fe13fadb4a524a…`，对应 12-21 tree `400c547b72a0`；旧 `a58d64d96274` 回滚保留）；生产 pair **B-C**（C=rank0，B=rank1/control；run `20261222T161415Z` 运行中），A 已同步 conf pin `5353fe29…`（12-24）但不在 pair。

**12-25..12-30 合并（PR #150–#157 + 后续）**：① **#150 请求成本上限**（单请求 work/schema 预算、JSON body ≤1,572,864 values、tokenize/count 独立队列上限、body 截止时间）；② **#151 `API_KEY_FILE`**（serve.conf 可选 key 文件，默认空；请求日志仅 owner 可读）；③ **#152 `tool_choice:"none"` 不再返回工具调用（V4.1）**；④ #153 `tools/long_chat.py` 长对话可复跑；⑤ #154 m5-usb4 支持 GMKtec EVO-X2；⑥ #155 CI 无 GPU 单测；⑦ #156/#157 文档与 `doctor`（装机/链路诊断）；⑧ 后续 ~13 commits：文档更新、1214 pack 归属澄清等。合计 ~30 commits 加固结构化输出 schema 编译上限/哈希查名等。

**开放 PR（12-30：~32 open）**：dturini12 25 个（#159–#176 等，均 **off-by-default** 解码/投机/Engram/内核实验：DRAFT_*、COPY_*、INDEX_SPLIT_KEYS、COLL_FOLD_LATE、DENSE_KERNEL、ENGRAM_READAHEAD 等）；另有 #135（多轮图像+prefix cache `imageRowsCap`）、#137（ROUND_MS 自动校准）、#139–#142/#144/#146–#149 等（多为 opt-in 性能/修复/文档）。已合旧项 #100–#133 已并入现役 `23fe13fadb4a`。

**判定（12-30）**：上游无 release，生产 `23fe13fadb4a` 仍为 12-21 main 快照；上游 main `a371cd10` 领先 13 commits（主要 #150–#157 服务端加固/协议修复/doctor）。建议：下一维护窗口影子构建 `a371cd10` 验收 `/v1/messages` 流式、`tool_choice:none`、`API_KEY_FILE`、成本上限对长上下文影响、`doctor` 诊断功能；开放性能 PR 均默认关闭，不追单 PR；回滚见 Runbook §2.3/§2.4。

### 1.5 机会面（每轮扫描）

**类别**：(a) 原本需双机（>124 GiB 权重）的模型出现**专用剪枝 / 量化版本**可单机部署；(b) 出现**类似 halogen / StrixFold 的高性能专用引擎**。

| 候选（已观察，非动作） | 现状 | 出处 |
|---|---|---|
| GLM-5.3-Flash 剪枝 RCO-152E（152/288 experts） | Q4_K_M **102.6 GB** / Q3_K_M **75.1 GB**；A 站单机实测可用（decode 14.1 t/s，domain_matrix 3/5） | [2026-12-02 调研](../../docs/research/2026-12-02_GLM-5.3-Flash-RCO-152E剪枝量化调研与A站实测.md) |
| DeepSeek V4-Flash 剪枝 REAP / K216 | 84 GiB 级单站候选（0731 已退役，仅作同类参照） | [2026-12-02 调研](../../docs/research/2026-12-02_DeepSeek-V4-Flash-REAP剪枝量化调研与K216实测.md) |
| MiniMax M3 双机 RPC | 上游 `minimax-m3` 在 llama.cpp 有 arch 但缺 Vulkan 内核；未见单机剪枝版 | 冷档旧 §1.27 |
| 专用引擎 | 已采用：Crucible（GLM-5.3 / Nano）、halogen（Qwen）、StrixFold（DS V4.1）；其它（Strata/Kyojin/Gufo）见冷档旧 §1.17 | 冷档 |

**扫描方法（每次复核做一次，结果写回本表）**：
1. HF API 检索：`GLM-5.3` / `MiniMax-M3` / `DeepSeek-V4.1` × `REAP|prune|RCO|IQ3|Q3_K|Q4_K`，找新单机档（≤ ~105 GiB）；
2. GitHub 检索：`<模型> + Strix Halo / single node / dedicated engine`。

***

## 2. 引擎基线（现役，2027-01-02）

| 用途 | 引擎 / 版本 | 位置 / pin | 备注 |
|---|---|---|---|
| **GLM-5.3-Flash / Mistral 5 Nano** | Crucible **`v0.63.0`**（commit `986eb9d1`；三站 2027-01-02 切换） | 三站 `~/crucible`；`CRUCIBLE_MODELS`，`:8790` 按需 `nohup` | GLM `sc_2.60bpw` ctx 262144 / Nano `9cd610c3` ctx 1048576 + **full-k54 `--trunk`**（`~/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6`）；旧 v0.58.2 冷存 `E:\LLM Model`（`cold-archive-20270102.sha256`）/ 站上 `~/crucible-v0.58.2` 回滚；B/C 仅安装切换未实跑；现役 = 上游最新 release v0.63.0（不追 main `dc6a4491`） |
| **MiniMax M2.7（单机）** | studio HIP `b13099-mix-fd2a566`（`1.1.1-dev`，12-10 升） | 三站 studio 自带；conf `BACKEND=unsloth` | `/opt/llama.cpp-m27-d521ac52` 为 A/B 变体（未切生产） |
| **llama.cpp（/opt 引擎基线）** | `master-d521ac52`（`1.1.1-dev`，RPC v11.0.0，build 2026-12-10） | 三站 `/opt/llama.cpp -> /opt/llama.cpp-master-d521ac52`（MANIFEST 79 OK） | `provenance_gap` 保留；上游 release `v1.2.0`（12-16）/ master `b13816`（12-30 nightly）未部署，低优先级暂缓 |
| **Qwen3.8-Flash-Next** | halogen **0.20.7** | `HALOGEN_IMAGE` pin `sha256:773073448dc9…` | 含 1M / abliterated 配方；上游 `v0.27.0` 未部署 |
| **Qwen4-35B-A3B** | halogen **0.23.4** | `HALOGEN_IMAGE_QWEN4` pin `sha256:2a239d9f167f…` | 12-14 三站同版；`0.22.2` 已删；上游 `v0.27.0`（ht4 可用/LoRA/图像/40% decode faster）、`v0.24.2`/`v0.24.0` 未部署 |
| **DS V4.1 Flash 1214** | StrixFold（本地部署快照 `23fe13fadb4a`；上游 main `a371cd10b085`，+13 commits over 12-25） | **B-C 双机 TP2**（C=rank0 API `127.0.0.1:18080`，B=rank1/control）；`/opt/strixfold/deploy/current -> 23fe13fadb4a`；配置 `/etc/strixfold/pair-1214.conf`；权重 `/data/models/tf-port` | 2026-12-22 升级、12-23 迁 B-C（run `20261222T161415Z` 运行中）；nixlab EXL3 2.9bpw @ `307f7d7c`；旧 `a58d64d96274` 保留回滚 |

**上游 HEAD 对照（12-30 复核；Crucible 现役 01-02 更新为 v0.63.0）**：Crucible `v0.63.0`（12-29T07:13:59Z；manifest commit `986eb9d1…`；现役 v0.63.0）· halogen `v0.27.0`（12-29T16:49:40Z；现役 0.20.7/0.23.4 未动）· StrixFold `main a371cd10b085`（12-30；现役 `23fe13fadb4a`=12-21 main，领先 13 commits over 12-25，无 release）· llama.cpp `v1.2.0`（12-16）· master `b13816`（12-30 nightly；现役 `d521ac52`）。

**Crucible v0.63.0 升级结果与回滚（2027-01-02，E1）**
- **结果**：A 影子验收 PASS → 三站 `~/crucible` 切 v0.63.0（commit `986eb9d1…`，9 插件含 hy4flash；`CRUCIBLE_MODELS`/单测/inventory/手册同步）；A 生产实跑 Nano/GLM READY + `PROD_V063_OK`，随后恢复 A halogen；B/C 仅安装切换未实跑（pair 未动）；旧 v0.58.2 冷存 `E:\LLM Model`（`cold-archive-20270102.sha256`），站上 `~/crucible-v0.58.2` 回滚（迁移方案 §24）。
- **验证**：tar sha256 与 `SHA256SUMS` 一致、9 成员 sha256 与 manifest 逐项一致、`setup --check` ROCm 10.2 current/9 插件自 `~/crucible/` 加载；双模型 `/health`、`/v1/identity`（0.63.0 / `986eb9d1…` / Nano trunk=true）、`/v1/models`（Nano 含 `-prime`）、`/metrics`、chat、`/v1/messages`、流式、4 并发均 200；A 生产实跑 `PROD_V063_OK`；B/C 仅安装校验未实跑；A halogen 恢复后 8080/18083/18084 health 200。
- **回滚**：停三站 `crucible serve`（`cluster.py unload`）→ 每站 `mv ~/crucible ~/crucible-v0.63.0 && mv ~/crucible-v0.58.2 ~/crucible` → `CRUCIBLE_MODELS` pin 回退 `v0.58.2` / `4450205…`；离线重装用 E: 冷存包。

**Crucible v0.58.2 + full-k54 trunk 升级结果与回滚（2026-12-26，E1）**
- **结果**：三站 `~/crucible` 已切 v0.58.2（commit `4450205…`，`CRUCIBLE_MODELS` 两模型 pin 同步；Nano `args` 增 `--trunk $HOME/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6`，preflight 校验 trunk 目录/两关键文件）；三站 trunk 三文件 sha256 与 §22.2 一致；A 影子 `--trunk` 验收 PASS（identity trunk=true、DM5 5/5、长 prompt prefill −0.1~+0.5% / decode −11.6~−13.3% 略超 ≤10%、MemAvail 58 GiB）；停 B-C pair 窗口内完成 B/C 安装/切换 + 三站 Nano 生产起服验证，随后恢复 pair（18084=200）；旧 v0.55.0 tar 冷存 `E:\LLM Model\crucible-v0.55.0-linux-x86_64-gfx1151.tar.gz`（清单 `cold-archive-20261226.sha256`）。
- **回滚**：停三站 `crucible serve`（`cluster.py unload --alias mistral-5-nano` / `glm-5.3-flash`）→ 每站 `mv ~/crucible ~/crucible-v0.58.2 && mv ~/crucible-v0.55.0 ~/crucible` → `CRUCIBLE_MODELS` pin 回退 `v0.55.0` / `b992bf76…` 并去掉 Nano `--trunk` → 验 `./crucible version` 0.55.0；离线重装用 E: 冷存包。仅回退出问题项：去掉 Nano `--trunk` 即回 stock（v0.58.2）。

**Crucible v0.55.0 升级结果与回滚（2026-12-23，E1）**
- **结果**：三站 `~/crucible` 已切 v0.55.0（commit `b992bf76…`，`CRUCIBLE_MODELS` pin 同步）；旧 v0.51.4 冷存 `E:\LLM Model\crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz`（sha256 `8389911d…`，清单 `cold-archive-20261223.sha256`）；A 影子+长 prompt PASS，B/C 同步切换且 B-C StrixFold pair 未受影响；`cluster.py load/unload mistral-5-nano` 回归 PASS。
- **回滚**：停三站 `crucible serve`（或 `cluster.py unload --alias mistral-5-nano` / `glm-5.3-flash`）→ 每站 `mv ~/crucible ~/crucible-v0.55.0 && mv ~/crucible-v0.51.4 ~/crucible` → `CRUCIBLE_MODELS` pin 回退 `v0.51.4` / `329454dc…` → 验 `./crucible version` 0.51.4 + `setup --check`；离线重装用上述 E: 冷存包。

***

## 3. 未闭环动作队列（hot，active only）

| # | 事项 | 触发 / 现状 | 下一步 |
|---|---|---|---|
| **A-1** | **✅ 已完成（2027-01-02）：Crucible v0.63.0 三站切生产** | A 影子验收 PASS（Nano prefill +13.8%/+6.7%、GTT −5.36 GB、MemAvail +4.98 GiB；GLM prefill +2.3%/+2.1%、decode 无回退）→ 三站 `~/crucible` 切 v0.63.0（commit `986eb9d1…`）；A 实跑 Nano/GLM READY + `PROD_V063_OK`；B/C 仅安装切换未实跑（StrixFold pair 未动）；旧 v0.58.2 冷存 `E:\LLM Model`（`cold-archive-20270102.sha256`），站上 `~/crucible-v0.58.2` 回滚（§1.1/迁移方案 §24） | 观察运行；不追 main；后续版本按 §1.1 复核节奏再评 |
| **A-2** | llama.cpp 上游 `v1.2.0`（12-16）/ master `b13816`（12-30 nightly） | 现役 `d521ac52`（`provenance_gap`）；生产面仅剩 M2.7（studio HIP）与遗留回退 | 低优先级暂缓；未来若需再影子构建并补 provenance / MANIFEST / `inventory/engine-versions.yaml` |
| **A-3** | MiniMax M2.7 单机引擎升级（新 Vulkan 32k prefill **+310.8%**，decode 持平） | A/B 已做（12-10）；生产仍 studio HIP | 用户决策项；**切换前须补 HIP vs 新 Vulkan 对照** |
| **A-4** | halogen 版本/issue 观察：现役 0.20.7 + 0.23.4；上游 **v0.27.0**（12-29）/ v0.26.0 / v0.25.0 / v0.24.2 / v0.24.0（ht5） | #350/v0.27.0 相关新关；#348/#347/#346/#343–344 open（§1.3） | Flash-Next 保持 0.20.7；Qwen4 升级候选 **0.26.0/0.27.0**（decode ~40% faster/LoRA/图像，ht4 沿用；先影子 A/B 验 prefill/decode/采样/LoRA 工作流，留意 #348）；0.24.0 ht5 需新权重不优先 |
| **A-5** | 机会面扫描（§1.5） | 每轮做一次 | 结果写回 §1.5 |
| **A-6** | StrixFold 上游合并/升级（main `a371cd10b085`，+13 commits over 12-25；12-25..12-30 合 #150–#157+后续） | 生产 B-C 仍跑 `23fe13fadb4a`（run `20261222T161415Z`）；上游无 release；新合项为服务端加固/`tool_choice:none`/`API_KEY_FILE`/doctor | 下一窗口影子构建 `a371cd10b085` 验 `/v1/messages` 流式/长对话/成本上限/`doctor` 后再评升级；开放性能 PR 均默认关，不追单 PR；回滚见 Runbook §2.3/§2.4 |

> 旧 §1.5 的 **EV-1…EV-15** 队列（含 EV-3 CIRU、EV-4 Skulk、EV-5 100GbE 等待决策项、EV-11 GLM arch 对账等）**全量在冷档**；其中 EV-11 已固化（GLM 现役 `glm5-next` 主线 + MTP）、EV-13/14/15 已结项或已升（Qwen4 halogen 0.23.4）。

***

## 4. 冷档索引

- **全量历史**：`archive/upstream-tracker/TRACKER-cold-2026-12-15.md`（v3.53 全量，363k 字符，552 KB）。
  内容：旧 §1.2（DeepSeek V4 算子链）· §1.2b · §1.2c（V4.1 社区档）· §1.3 · §1.4（分布式索引）· §1.5（EV 队列全文）· §1.6–§1.30（历次复核）· 旧 §2（09-08 引擎基线 / 后端矩阵）· 旧 §3 已关闭区 · 旧 §4 反向链接 · 旧 §5（3.x 变更日志全量）。
- **旧节号 → 冷档**：外部文档如引用 `TRACKER.md §1.x` / `§2.x`，读冷档同号节（热表重编号从 §0 起，不再沿用旧节号）。
- **反向链接（各文档引用本表）**：
  - [FRAMEWORK-SURVEY 附录 H.4](file:///d:/RPC/spec/model-eval/FRAMEWORK-SURVEY-2026-09.md) §5.1 → 状态以本表为准
  - [spec/operator-optimization/DESIGN.md](file:///d:/RPC/spec/operator-optimization/DESIGN.md) §6 → 状态以本表为准
  - [spec/model-eval/MODEL-SOURCING-2026-09.md](file:///d:/RPC/spec/model-eval/MODEL-SOURCING-2026-09.md) §6a → 状态以本表为准
  - [spec/station-c/DEPLOYMENT.md](file:///d:/RPC/spec/station-c/DEPLOYMENT.md) → C 站引擎 → 版本描述同步本表 §2

***

## 5. 变更日志（hot，最近 ≤10 条；旧 3.x 全量在冷档）

| 日期 | 操作 | 内容 |
|---|---|---|
| 2027-01-02 | **Crucible v0.63.0 三站切生产 + 旧版冷存（B/C 仅安装不实跑）** | 按用户指令：v0.63.0 tar 分发 B/C（`sha256sum -c` 成功、9 成员 sha256 一致）→ 三站 `~/crucible` 切 v0.63.0（旧 `~/crucible-v0.58.2` 回滚）；`CRUCIBLE_MODELS` pin 同步 `v0.63.0` / `986eb9d1…`（单测/inventory/手册 v2.12/迁移方案 §24）；**A 实跑验证** `cluster.py load mistral-5-nano`（READY、identity 0.63.0、trunk=true、chat `PROD_V063_OK`）与 `glm-5.3-flash`（READY、`PROD_V063_OK`）后 unload，并恢复 A halogen（容器重建，8080/18083/18084 health 200）；**B/C 仅安装切换未实跑**（StrixFold pair 未停）；旧 v0.58.2 tar 冷存 `E:\LLM Model\crucible-v0.58.2-linux-x86_64-gfx1151.tar.gz`（sha256 `c5b99683…`）+ `crucible-v0.58.2-SHA256SUMS` + 清单 `cold-archive-20270102.sha256`。 |
| 2027-01-02 | **A 站 Crucible v0.63.0 影子验收 PASS（未切生产）+ halogen 停/恢复** | 先停 A 站 halogen（仅运行引擎；无 llama/crucible 进程）→ 下载校验 v0.63.0（tar 135,799,914 B sha256 `a406c15f…`；manifest commit `986eb9d1…`，9 插件含 hy4flash）→ `~/crucible-v0.63.0` 安装校验 PASS → Nano（带 trunk）/GLM 影子 smoke/identity/metrics/4 并发 PASS；同日 v0.58.2 基线对照：Nano prefill +13.8%/+6.7%、decode 107.9/113.6 t/s、GTT 67.78→62.42 GB、MemAvail +4.98 GiB；GLM prefill +2.3%/+2.1%、decode 持平、内存持平；无 decode 回退。验收后恢复 halogen（8080/health 200、18083/health 200），8790 空闲；生产三站仍 v0.58.2（§1.1/A-1）。 |
| 2026-12-30 | **四引擎上游复核（Crucible / Halogen / StrixFold / llama.cpp；生产零改动）+ 跟踪面同步** | E1（GitHub API + GHCR manifest + 三站实测）：**Crucible** 上游 **v0.63.0**（12-29，落后 5 release；GLM decode +23.6%@MTP-3、KV pool 自适应、LLRU eviction、O_DIRECT io_uring），建议 A 影子升级验收后三站切（§1.1/A-1）。**Halogen** 新增 tag **v0.27.0/0.26.0/0.25.0**（最新 **v0.27.0**，12-29，LoRA/图像/40% decode faster/Qwen4 短 prompt faster），Qwen4 可评 v0.26.0/0.27.0 影子升级（ht4 沿用，留意 #348），Flash-Next 可评兼容性（§1.3/A-4）。**StrixFold** main **`a371cd10b085`**（12-30，+13 commits over 12-25；#150–#157 服务端加固/协议/doctor），建议下一窗口影子构建验 `/v1/messages`/长对话/成本上限/`doctor` 后再评（§1.4/A-6）。**llama.cpp** `v1.2.0`（12-16）/ master `b13816`（12-30），低优先级暂缓。 |
| 2026-12-29 | **Crucible v0.63.0 发布；Halogen v0.27.0 发布** | Crucible v0.63.0（commit `dc6a4491`）：HSA_SVM_FOR_PAGED_MEM guard、2MiB locked arenas、fixed O_DIRECT io_uring、LLRU eviction（GB10 +2.3~+3.1%@4 streams，identical tokens #676）。Halogen v0.27.0（commit `2be49329`）：LoRA adapters on Loom programs，更多推理空间。均未部署，加入影子验收队列（A-1/A-4）。 |
| 2026-12-26 | **★ Crucible v0.58.2 + full-k54 trunk 三站上线；主控 judge/opencode 对齐；agent 模型自动对齐** | A 站下载校验 full-k54 trunk（三文件 sha256 全对，index `full-k54`/beam 64）→ A 影子 `--trunk` 验收 PASS（`/v1/identity trunk=true`、4 并发/流式/messages、DM5 5/5、prefill 2,812.8/2,733.1 t/s 无回退、decode −11.6~−13.3% 略超 ≤10% 判据、MemAvail 58 GiB/GTT 67.67 GB）；B/C 分发解压 + 停 pair → 三站 `~/crucible` 切 v0.58.2（旧 `~/crucible-v0.55.0`）→ 三站 Nano 生产起服验证 → 恢复 pair（18084=200）；旧 v0.55.0 tar 冷存 `E:\LLM Model`（`cold-archive-20261226.sha256`）。主控 opencode 删 `local` provider 仅 `strixfold/dsv41`；`JUDGE_TABLE['main']` backend `strixfold:dsv41`、`Invoke-Judge` 默认 `strixfold/dsv41`。三站 opencode/Claude 配置按 `agent-runtime.yaml` `agent_models` 对齐工作站在线模型（含 `crucible` provider/:8790、profiles `crucible-nano/glm`、`qwen4-35b-a3b`）；新增 `cluster.py agent align [--check]` + load/unload 成功自动对齐 + `rpc_check --only stations` 巡检。详见迁移方案 §23、手册 v2.8。 |
| 2026-12-26 | **Crucible v0.58.2：full-k54/Q8_G64 方案定案 + Nano `mem_gib` 52→60** | 上游源码核对（v0.58.2 `sidecars.py`/docs/CHANGELOG）：**Q8_G64** 为 v0.58.0+ `libcrucible_nemochonk.so` 内置（28 个 routed_expert_down_proj，+22.7 MB；A 站 v0.58.2 插件标记 `nemochonk-kv-v3` vs v0.55 `v2`），**无需独立安装**，§22 实跑已含；**full-k54 trunk** = HF `jaedynch/NemoChonk-Nano-95B-A7B-EXL3-full-k54`@`5ee92c6a` 三文件 pinned 1.88 GB（sha256 已核；A 站走 hf-mirror），目标 `~/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6`，**A 站影子验收待执行（§22.2）**；**`CRUCIBLE_MODELS["mistral-5-nano"].mem_gib` 52→60**（预检/预估 68 GiB；代码/单测/inventory/手册同步）；生产 pin/版本/trunk 未动。 |
| 2026-12-26 | **A 站 Crucible v0.58.2 影子验收 PASS（未切生产；带条件）** | A 站 `~/crucible-v0.58.2/`（release v0.58.2，commit `4450205…`；tar 126,059,154 B sha256 `c5b99683…`；8 成员 manifest OK；private ROCm 10.2；7 插件）。双模型 smoke + `/v1/identity` 200 + `/metrics` 200；长 prompt 对照（64k/128k 字符）：**Nano** prefill **+25.1%/+26.3%**、TTFT −20.2%/−21.0%、总耗时 −17.7%/−18.4%、decode 约持平；**GLM** 单流持平（prefill +0.2%/0%，decode −1.7%~+5.7%）；Nano GTT 60.00→67.96 GB（MemAvail 66.0→58.4 GiB）；full-k54 trunk/Q8_G64/DFlash2 未验；未改 `~/crucible`/`CRUCIBLE_MODELS`/B-C pair；进程已停、8790 空闲；详见迁移方案 §22。 |
| 2026-12-26 | **三引擎上游复核（Crucible / Halogen / StrixFold；生产零改动）** | E1（GitHub API + GHCR manifest + 三站实测：Crucible 0.55.0、halogen 0.20.7/0.23.4、StrixFold 23fe13fadb4a）。**Crucible**：12-23 后连发 v0.56.0→**v0.58.2**（落后 5 release；GLM decode +23.6%@R8 MTP-3、多轮前缀缓存、Nano 无损 DFlash2/native prefill 3,471 tok/s@16K/Q8_G64/16K 默认 + full-k54 trunk；tar 126,059,154 B sha256 `c5b99683…`），建议 A 影子升级（§1.1）。**Halogen**：新增 tag v0.24.1/v0.24.2（最新 **v0.24.2**，12-24，`bf37bb2d`；digest `5ae3e6dd…`；Flash-Next 不变 + 两 Qwen MoE 非英文多轮续接；Loom 修复），Qwen4 可评 0.24.2（ht4）影子升级（§1.3）。**StrixFold**：main 新 HEAD **`8ba268fbf67a`**（12-25，+62 commits；合 #150–#157：请求成本上限 / `API_KEY_FILE` / `tool_choice:none` / doctor；32 open PR 多为 off-by-default 实验），无 release；建议影子构建后评升级（§1.4）。 |
| 2026-12-23 | **Crucible 三站切 v0.55.0 + 旧引擎冷存** | A 影子验收/长 prompt（§20/§20.1）；B/C 同步升级；三站 `~/crucible` = v0.55.0、`~/crucible-v0.51.4` 回滚；旧包冷存 `E:\LLM Model\crucible-v0.51.4-…tar.gz`（§21）；`CRUCIBLE_MODELS` pin v0.55.0 / commit `b992bf76…`；B-C StrixFold pair 未受影响。 |
| 2026-12-23 | **四引擎上游复核（生产零改动）+ 跟踪面同步** | E1（GitHub API + GHCR + 站上只读）：Crucible 上游 v0.55.0（落后 6 release；tar sha256 `84dd1282…`）建议影子升级；halogen v0.24.0（ht5）/v0.23.13（ht4）；StrixFold 无新提交（`e7495f52161d`）；llama.cpp v1.2.0/master `70138320` 低优先级暂缓；GLM RPC 退役、GLM/Nano 归 Crucible、DS V4.1 迁 B-C。明细由 §1 承载（已按 12-26 复核更新）。 |
