# 上游跟踪台账：当前生产模型的上游状态 + 引擎基线（单一真源）

***

id: upstream-tracker
type: tracker
version: 4.0
status: active（维护中）
date: 2026-12-15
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
| 1 | **GLM-5.3-Flash**（A/B，llama RPC） | llama.cpp `/opt/llama.cpp` RPC（`master-d521ac52`）+ 主线 `glm5-next` 5 分片 · 1M ctx · MTP | llama.cpp 的 GLM-5.3-Flash 相关 PR/issue：`glm5-next` · KDA · sparse MLA · MoE · MTP/draft · RPC | `ggml-org/llama.cpp` | DeepSeek V4-Flash / 0731 的任何项（已删） |
| 2 | **MiniMax M2.7**（`m27-q4ks`，单机） | 单机 llama（studio HIP，`BACKEND=unsloth`，b13099） | 单机 llama 引擎的**性能提升** PR/issue：minimax-m2 权重路径 · Vulkan/HIP 算子 · MoE · KV/上下文 · 加载 | `ggml-org/llama.cpp` | CUDA / Metal 专用项 |
| 3 | **Qwen 系列**：Qwen3.8-Flash-Next（含 1M / abliterated）· Qwen4-35B-A3B | **halogen 容器**（0.20.7 / 0.23.4） | **只跟踪 halogen 进展**：tags / CHANGELOG / issue / PR | `peonist-ai/halogen-flash-server` | llama.cpp 的 qwen 相关（生产不走它） |
| 4 | **DeepSeek V4.1 Flash 1214**（A-B 双机 TP2） | **StrixFold**（专用引擎，pin `main=89dd6b71` + PR #101 head `4be55669`） | StrixFold 上游 PR/issue（#100/#101 等）+ 1214 资产/lock 的上游变化 | `Shoestring-dev/StrixFold` | llama.cpp 的 `deepseek4` / `deepseek41`（1214 不走它） |
| 5 | **机会面**（每轮扫描，不锚定单一模型） | — | (a) 原本**需双机**的模型（>124 GiB 权重）出现**专用剪枝/量化版本**、可单机部署；(b) 出现**类似 halogen / StrixFold 的高性能专用引擎** | HF API 检索 + GitHub 检索 | 通用新模型发布 / 无所谓"专用"的常规量化 |

**已退役、不再跟踪（2026-12-15 起）**：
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

## 1. 上游跟踪（按生产模型 · 2026-12-15 复核）

### 1.1 GLM-5.3-Flash —— llama.cpp（RPC）

> **基线（2026-12-15）**：上游 HEAD **`557d1664`**（12-15T13:29Z `rpc : erase the cached graphs on the server when a buffer is freed (#34669)`）；最新 release **`v1.1.1`**（12-04）；现役 `/opt` = **`master-d521ac52`**（`1.1.1-dev`，RPC v11.0.0）⇒ **ahead 194 / behind 0**。
> 生产形态（供判断影响）：`glm5-next` 主线 5 分片（A/B），1M ctx，MTP 已开（`--spec-type draft-mtp`，走权重内嵌 nextn）；RPC `-sm layer`（`-sm tensor` 仍 No-Go）。

**在跟踪项（open，按对生产的风险排序）**

| PR/Issue | 内容 | 状态（12-15 复核） | 对本集群影响 / 触发 |
|---|---|---|---|
| [#31415](https://github.com/ggml-org/llama.cpp/pull/31415) | `llama : fix MTP graph reallocations when switching inputs` | 🔴 **open**（upd 11-25） | ★ **生产 MTP 已开** ⇒ 多请求/换输入场景的 MTP 图复用风险；观察：若出现切换输入后异常先查该项 |
| [#33586](https://github.com/ggml-org/llama.cpp/pull/33586) | `spec : verify drafts on the backend when backend sampling is on` | 🔴 **open**（upd 12-04） | backend sampling 下的 draft 验证路径；观察（是否命中需看是否用 `--sampling` backend） |
| [#30093](https://github.com/ggml-org/llama.cpp/issues/30093) | `glm5-next + --spec-type draft-dflash` 首请求 abort（`GGML_ASSERT`） | 🔴 **open**（upd 12-15，活跃） | GLM + **dflash** 组合；生产走 MTP 非 dflash ⇒ 低相关，仍挂观察 |
| [#29418](https://github.com/ggml-org/llama.cpp/issues/29418) | `[Vulkan] GGML_ASSERT(neq0 == HSK)` MTP + tensor split | 🔴 **open**（upd 12-13） | 只在 `-sm tensor` 下；生产 `-sm layer` ⇒ 不命中；若将来试 tensor 必查 |
| [#33979](https://github.com/ggml-org/llama.cpp/issues/33979) | `glm5-next: 1M context hits a 4 GiB single k-pool gather allocation on gfx1151 Vulkan` | 🔴 **open**（upd 12-09） | ★ **GLM 1M 是我们的生产配置**；与旧 #30815/#32887（closed 未合）同一 1M 分块缺口；观察：1M 长生成失败时对照本 issue |
| [#30268](https://github.com/ggml-org/llama.cpp/pull/30268) | `server: support for input layer embeddings in GLM5-next` | 🔴 open（upd 11-29） | 低相关（server 特性） |
| [#27917](https://github.com/ggml-org/llama.cpp/pull/27917) | `Add MTP for GLM-5.3-Flash`（timkhronos 线） | 🔴 open（upd 10-04） | **已被主线 #29928 覆盖** ⇒ 降为并行线、只观察 |
| [#32045](https://github.com/ggml-org/llama.cpp/pull/32045) | `fix: roll back draft KV cache for rejected positions in DFlash accept()` | 🔴 open（upd 11-12） | 仅 DFlash（GLM 用 MTP）；低相关 |
| [#30113](https://github.com/ggml-org/llama.cpp/pull/30113) | `server: add --decision-type CLI option and fallback detection for /v1/systemone` | 🔴 open（upd 10-07） | 非 GLM 专属（systemone 决策面）；低优先 |

**12-10 起已合并（命中 GLM/RPC 面，现役 `d521ac52` 不含 ⇒ 下次构建候选）**：**#34302** `rpc: do not run custom ops on the server`（12-10）· **#34357** `DSpark: avoid ggml_cont_1d for anchors`（12-11）· **#33937** `vulkan: support LIGHTNING_INDEXER on devices without fp16`（12-11）· **#34027** `vulkan: fix AMD allreduce slowdown, remove sync_fd path`（12-10）· 以及 12-15 HEAD 的 **#34669** `rpc: erase the cached graphs on the server when a buffer is freed`。

**判定**：生产零改动；下次 llama.cpp 构建候选 **≥ `557d1664`**（按 UPGRADE_SOP 先影子 A/B）；优先验 **#34302**（RPC 自定义算子行为）与 **#34027**（layer-split 下是否有意义）。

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
| [#34427](https://github.com/ggml-org/llama.cpp/pull/34427) | `Support -sm tensor for minimax-m3` | 🔴 open（12-11） | M3 非 M2.7；观察同族演进 |
| [#32614](https://github.com/ggml-org/llama.cpp/pull/32614) | `minimax-m3 : use ggml_top_k_mask for fused sparse attention mask` | 🔴 open（12-10） | M3 专用 |
| [#33111](https://github.com/ggml-org/llama.cpp/pull/33111) | `load MiniMax-M3 indexer tensors from the GGUF on every layer` | 🔴 open（12-04） | M3 专用 |
| [#29949](https://github.com/ggml-org/llama.cpp/issues/29949) | `MoE expert cache with GPU-resident LRU` | 🔴 open（12-09） | 通用 MoE 性能面（M2.7 可能受益，未验） |
| [#34224](https://github.com/ggml-org/llama.cpp/issues/34224) | `release and restore the MoE expert cache at runtime` | 🔴 open（12-15） | 通用 MoE 性能面 |
| [#34646](https://github.com/ggml-org/llama.cpp/issues/34646) | `vulkan: cap scalar flash attention at 8 rows for large heads on AMD GCN` | 🔴 open（12-14） | Vulkan FA 修正（是否命中 M2.7 未验） |

**判定**：M2.7 专属 open PR 本轮检索未见；生产维持 studio HIP。**下次升级前须补 HIP vs 新 Vulkan 对照**（旧 A/B 只测了旧 Vulkan vs 新 Vulkan、旧 HIP vs 新 HIP）。

### 1.3 Qwen 系列 —— halogen（只跟踪 halogen 进展）

> **基线（2026-12-16 复核）**：生产 Flash-Next **`0.20.7`**（`HALOGEN_IMAGE` pin `sha256:773073448dc9…`）；Qwen4-35B-A3B **`0.23.4`**（`HALOGEN_IMAGE_QWEN4` pin `sha256:2a239d9f167f…`，12-14 三站同版）；`0.22.2` 镜像已删（回滚需重拉）。**上游最新 tag `v0.23.5`（2026-12-15T17:51Z，commit `0af28a50`；无 GitHub Releases，只打 tag）；main HEAD `986567c6`（12-15T19:58Z docs）；open PR 仍仅 #82（09-28）。v0.23.5 GHCR digest `sha256:e7215dc510e4fa784dde97133160b2337b8f4d78cb7303c38e173e307422d4e0`（只查 manifest，未拉取/未部署）。**

**v0.23.5 CHANGELOG 要点（12-16 复核）**：① Qwen4-35B-A3B `HALOGEN_KV_SLOTS>8` 多会话下部分 JSON schema 请求中途失败（影响 0.23.2–0.23.4；默认 8 槽不受影响；本集群 Qwen4 用 4 槽 ⇒ 不命中）；② 磁盘 prompt cache 满时淘汰不再阻塞恢复请求（#295；CHANGELOG 明写 “Flash-Next gets this fix in its next update” ⇒ 现役 0.20.7 尚无）；③ 请求 `model` 指定另一个 halogen GPU 模型但未加载 ⇒ 404 `model_not_found`（#322；已加载模型自身 id 与未知任意名仍照旧）；④ `anyOf` string-or-list 工具参数列表以 list 返回（#323，所有模型）；另 #256 NPU 启动行文案、#324 GGUF 文档澄清（Qwen4 仅 `.hgn`，不读 GGUF）。Flash-Next / Qwen3.8-27B / Loom 引擎与 0.23.4 相同。

**issues 状态（2026-12-16 复核，按相关度）**

| Issue | 内容 | 状态 | 对本集群影响 |
|---|---|---|---|
| [#294](https://github.com/peonist-ai/halogen-flash-server/issues/294) | `0.20.6+ produces garbled output / grammar errors with drafter-r2 on qwen38-flash-next-v2.hgn` | closed（12-16，completed） | 根因 = 旧 GPU 固件 MEC 0x18；MEC 0x22 复测不复现。本集群 GPU 固件：A/B MEC 0x23、C MEC 0x22（均 >0x18）⇒ **不命中**；Flash-Next 0.20.7 保持 |
| [#297](https://github.com/peonist-ai/halogen-flash-server/issues/297) | 冷启首答 ~195 t/s（ngram 表未进 page cache） | closed（12-16，completed） | upstream 确认非 cache bug；0.23.3 起 `HALOGEN_NGRAM_PREWARM=1` 可缓解，或 warm-up `ionice -c3 cat`；勿 pin 47.7 GiB 表 ⇒ 非升级理由 |
| [#322](https://github.com/peonist-ai/halogen-flash-server/issues/322) | `model` 字段未校验（指定未加载 halogen 模型仍 200） | closed（12-15，fixed 0.23.5） | 0.23.5 起未加载 halogen GPU 模型名 ⇒ 404 `model_not_found`；本集群客户端用 `dsv41`/`claude-*`/任意名，影响低 |
| [#323](https://github.com/peonist-ai/halogen-flash-server/issues/323) | `anyOf` string/list 工具参数返回 JSON 字符串 | closed（12-15，fixed 0.23.5） | 所有模型受益；有工具调用需求的升级项 |
| [#295](https://github.com/peonist-ai/halogen-flash-server/issues/295) | 磁盘 prompt cache 淘汰阻塞恢复 | open（0.23.5 已修 Qwen4 侧） | Flash-Next 待其 next update；观察 |
| [#320](https://github.com/peonist-ai/halogen-flash-server/issues/320) | Qwen4 19 GiB ngram 表与 page cache 竞争 | open | 0.23.5 称或改善慢恢复，但表仍 19.07 GiB 无缩小选项；观察 |
| [#321](https://github.com/peonist-ai/halogen-flash-server/issues/321) | prompt cache 仅存整 32,768-token chunk | open（实为 mode 1 行为） | 默认 mode 2 无步长；本集群 C `prompt_cache.mode=2` ⇒ 不受影响 |
| [#324](https://github.com/peonist-ai/halogen-flash-server/issues/324) | Qwen4-35B-A3B GGUF 是否可用 | open | upstream 明确 halogen **不读 Qwen4 GGUF**，只服务 `.hgn`；0.23.5 文档已澄清 |
| [#309](https://github.com/peonist-ai/halogen-flash-server/issues/309) / [#306](https://github.com/peonist-ai/halogen-flash-server/issues/306) / [#301](https://github.com/peonist-ai/halogen-flash-server/issues/301) | Qwen4 thinking stall / tool-call reasoning-effort / thinking loop | open | Qwen4 质量面；观察 |
| #262 · #278 · #293 · #299 · #304 · #305 · #310 · #314 · #315 · #317 · #319 等 | 性能询问 / loop / 功能请求（NPU prefill、/metrics、json_schema、LoRA 等） | open | 观察即可（完整清单 `gh issue list -R peonist-ai/halogen-flash-server`） |

**判定**：生产零改动——Flash-Next 保持 0.20.7、Qwen4 保持 0.23.4（现役 pin/digest 不变）；v0.23.5 是 Qwen4/API 修复而非 Flash-Next 内核更新。Qwen4 若要拿 #322/#323/#295 等修复，先影子 A/B（核镜像 digest、4 slots 下 JSON schema 多会话/disk cache/tool args 回归）再按 O-181 三站同版纪律升级；Flash-Next 按既定策略不动。

### 1.4 DeepSeek V4.1 Flash 1214 —— StrixFold（专用引擎）

| 项 | 内容 | 状态（12-15 复核） |
|---|---|---|
| 上游 `main` | `89dd6b71`（2026-11-25 后未动，无 Releases） | 与本地 pin 一致（无 rebase 风险） |
| **PR #101** | `dsv41 inputs: serve DeepSeek-V4.1-Flash-1214 (nixlab EXL3) through a selectable checkpoint lock`（5 commits / 14 files / +1029 −7；head `4be55669`） | 🔴 open · `mergeable=clean` · 0 review；**本地已 import 该 head**（`~/tfp/src/TensorFold-1214` commit `a58d64d`） |
| **PR #100** | `dsv41 tri: t_hipgate launches the router gate with the geometry aux_gate.hip tiles (128 x 64)`（+2 −2；head `69862b87`） | 🔴 open · `mergeable=clean` · 0 review / 0 comment（创建 12-14）；本地补丁 `~/tfp/bin/t_hipgate.patch` |
| 判定 | 1214 只走 StrixFold，**不跟踪 llama.cpp `deepseek41`**（0731 已删）；#100 合并前本地套补丁，合并后 rebase 掉 | |

### 1.5 机会面（每轮扫描）

**类别**：(a) 原本需双机（>124 GiB 权重）的模型出现**专用剪枝 / 量化版本**可单机部署；(b) 出现**类似 halogen / StrixFold 的高性能专用引擎**。

| 候选（已观察，非动作） | 现状 | 出处 |
|---|---|---|
| GLM-5.3-Flash 剪枝 RCO-152E（152/288 experts） | Q4_K_M **102.6 GB** / Q3_K_M **75.1 GB**；A 站单机实测可用（decode 14.1 t/s，domain_matrix 3/5） | [2026-12-02 调研](../../docs/research/2026-12-02_GLM-5.3-Flash-RCO-152E剪枝量化调研与A站实测.md) |
| DeepSeek V4-Flash 剪枝 REAP / K216 | 84 GiB 级单站候选（0731 已退役，仅作同类参照） | [2026-12-02 调研](../../docs/research/2026-12-02_DeepSeek-V4-Flash-REAP剪枝量化调研与K216实测.md) |
| MiniMax M3 双机 RPC | 上游 `minimax-m3` 在 llama.cpp 有 arch 但缺 Vulkan 内核；未见单机剪枝版 | 冷档旧 §1.27 |
| 专用引擎 | 已采用：halogen（Qwen）、StrixFold（DS V4.1）；其它（Strata/Kyojin/Gufo）见冷档旧 §1.17 | 冷档 |

**扫描方法（每次复核做一次，结果写回本表）**：
1. HF API 检索：`GLM-5.3` / `MiniMax-M3` / `DeepSeek-V4.1` × `REAP|prune|RCO|IQ3|Q3_K|Q4_K`，找新单机档（≤ ~105 GiB）；
2. GitHub 检索：`<模型> + Strix Halo / single node / dedicated engine`。

***

## 2. 引擎基线（现役，2026-12-15）

| 用途 | 引擎 / 版本 | 位置 / pin | 备注 |
|---|---|---|---|
| **GLM-5.3-Flash（RPC 双机）** | llama.cpp `master-d521ac52`（`1.1.1-dev`，RPC v11.0.0） | 三站 `/opt/llama.cpp`（MANIFEST 79 OK） | 主线 `glm5-next` 5 分片 + MTP（`--spec-type draft-mtp`）；`-sm layer` |
| **MiniMax M2.7（单机）** | studio HIP `b13099-mix-fd2a566`（`1.1.1-dev`，12-10 升） | 三站 studio 自带；conf `BACKEND=unsloth` | `/opt/llama.cpp-m27-d521ac52` 为 A/B 变体（未切生产） |
| **Qwen3.8-Flash-Next** | halogen **0.20.7** | `HALOGEN_IMAGE` pin `sha256:773073448dc9…` | 含 1M / abliterated 配方 |
| **Qwen4-35B-A3B** | halogen **0.23.4** | `HALOGEN_IMAGE_QWEN4` pin `sha256:2a239d9f167f…` | 12-14 三站同版；`0.22.2` 已删；上游 `v0.23.5`（12-15）未部署 |
| **DS V4.1 Flash 1214** | StrixFold（`main=89dd6b71` + PR #101 head `4be55669`） | A/B 双机 TP2；`~/tfp/src/TensorFold-1214` | 1214 输入 bundle/下载进行中；引擎代码与 1017 相同 |

**上游 HEAD 对照（12-15；halogen 12-16 复核更新）**：llama.cpp `557d1664`（相对现役 `d521ac52` ahead 194）· 最新 release `v1.1.1`（12-04）· halogen tag **`v0.23.5`**（12-15T17:51Z，main `986567c6`；现役 0.20.7/0.23.4 未动）· StrixFold `main 89dd6b71`（11-25）。

***

## 3. 未闭环动作队列（hot，active only）

| # | 事项 | 触发 / 现状 | 下一步 |
|---|---|---|---|
| **A-1** | GLM-5.3 MTP 两个 open 修复（#31415 / #33586） | 生产 MTP 已开；两项 open | 每轮复核盯；多请求/换输入异常先查 #31415 |
| **A-2** | GLM 1M 的 k-pool gather 4 GiB（#33979） | open（12-09） | 观察；1M 长生成失败时对照 |
| **A-3** | MiniMax M2.7 单机引擎升级（新 Vulkan 32k prefill **+310.8%**，decode 持平） | A/B 已做（12-10）；生产仍 studio HIP | 用户决策项；**切换前须补 HIP vs 新 Vulkan 对照** |
| **A-4** | halogen 版本/issue 观察：现役 0.20.7 + 0.23.4；上游 **v0.23.5**（12-15，Qwen4/API 修复） | #294/#297/#322/#323 已关闭；#320/#321/#295 等 open | Flash-Next 不动；Qwen4 是否升 0.23.5 先影子 A/B 再定 |
| **A-5** | 机会面扫描（§1.5） | 每轮做一次 | 结果写回 §1.5 |
| **A-6** | StrixFold PR #100 / #101 等合并 | 均 open clean，0 review | 合并前本地补丁/PR#101 树；合并后 rebase |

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
| 2026-12-16 | **halogen 上游复核（增量；生产零改动）** | E1（gh api）复核：最新 tag **v0.23.5**（2026-12-15T17:51Z，commit `0af28a50`；main `986567c6`；无 Releases；open PR 仅 #82）；GHCR digest `sha256:e7215dc5…`（仅 manifest，未拉取/未部署）。CHANGELOG：Qwen4-35B-A3B 修 `KV_SLOTS>8` JSON schema 多会话中断（影响 0.23.2–0.23.4；本集群 4 槽不命中）、磁盘 prompt cache 淘汰阻塞（#295；Flash-Next 待其 next update）、请求指定未加载 halogen GPU 模型返回 404 `model_not_found`（#322）、anyOf string-or-list 工具参数返回 list（#323）；Flash-Next/Qwen3.8-27B/Loom 引擎与 0.23.4 相同。Issue 状态：**#294 关闭**（旧 GPU 固件 MEC 0x18；MEC 0x22 不复现；本集群 A/B MEC 0x23、C 0x22，不命中）、**#297 关闭**（`HALOGEN_NGRAM_PREWARM=1` 0.23.3）、#322/#323 关闭（0.23.5）；新增 #324（Qwen4 GGUF 不支持，仅 `.hgn`）。判定：Flash-Next 保持 0.20.7、Qwen4 保持 0.23.4，生产零改动。 |
| 2026-12-15 | **冷热机制补阈值 + 自动化脚本（v4.0 续）** | 新增 `ops/rpc_tracker_rotate.py`：`--check` 按阈值体检（热表 32/40 KB · §5 8/10 行 · 单节 5/8 KB · 冷档 2 MB · 复核时效 14/30 天），`--rotate [--go]` 把 §5 溢出的最旧行剪入 `archive/upstream-tracker/CHANGELOG-<YYYY>.md`（幂等、只追加）并重写热表。阈值表与用法落 §0.2。自测：合成 12 行 → 剪 2 行 → 冷档 2 行 / 热表 10 行，复检 PASS。当前实测：热表 21.8 KB、§5 2 行 → PASS。 |
| 2026-12-15 | **v4.0 重构：跟踪范围锚定生产模型 + 冷热分层** | Scott 令「上游引擎跟踪需要锚定当前生产模型…tracker 文档体量过大 需要冷存 建立冷热机制」。**① 范围（§0.1）**：GLM-5.3 → llama.cpp RPC；MiniMax M2.7 → 单机 llama 性能；Qwen 系列 → 只跟踪 halogen；DS V4.1 1214 → StrixFold；机会面 = 双机模型剪枝/量化单机版 + 专用引擎；DS 0731 及 gpt-oss/nemotron/27b 退役不再跟踪。**② 冷热（§0.2）**：旧全文 363 KB 逐字节冷存 `archive/upstream-tracker/TRACKER-cold-2026-12-15.md`；热表只留 §1 活跃项 / §2 基线 / §3 队列 / §4 指针 / §5 ≤10 行；轮转规则 4 条。**③ 12-15 复核（E1，gh API）**：llama.cpp HEAD `557d1664`（12-15，#34669）· v1.1.1 · 现役 `d521ac52` **ahead 194**；GLM 面 open：#31415 · #33586 · #30093 · #29418 · #33979（新登记）· #30268 · #27917 · #32045 · #30113；已合（12-10~15）：#34302 · #34357 · #33937 · #34027 · #34669。MiniMax：12-10 A/B 构建已含 #33170/#33172/#34030；M2.7 专属 open 无；同族 open：#34427/#32614/#33111；通用：#29949/#34224/#34646。halogen：最新 tag **v0.23.4**（12-13），open 关注 #294/#320/#321/#323/#295/#262/#297；open PR 仅 #82。StrixFold：`main 89dd6b71` 未动，#100/#101 均 open clean（0 review）。**④ 生产零改动**。 |
