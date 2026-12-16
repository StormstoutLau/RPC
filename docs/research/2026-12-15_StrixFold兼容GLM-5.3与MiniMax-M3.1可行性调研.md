# StrixFold 兼容 GLM-5.3-Flash 与 MiniMax M3.1 的可行性调研

---

id: research-strixfold-port-glm5-minimax-2026-12-15
type: research
version: 1.0
status: done（E1 源码实测 + E2 上游直读；未构建、未下载、未改生产）
date: 2026-12-15
related: [ADR-0014]

---

> **一句话**：**GLM-5.3 有条件可行但属"重写 kernel"量级** —— StrixFold 已有 `glm` family（5,369 行），但只实现了
> Metal/MLX 与 CUDA 两条后端，**HIP 面只有 dsv41**；**MiniMax M3.1 不建议在 StrixFold 上做** —— 仓库里 0 行相关代码，
> 且它的 EXL3 **trellis 3.06 bpw** 权重连 StrixFold 现有的 EXL3 读取器都进不来。参考实现 `hyukudan/strix-halo-engine-lab`
> 两条都已 Production，但那是**另一套 C++ 引擎**，且双机路线依赖自定义 USB4 驱动（6.17 上不成立，见
> [2026-12-11 调研](./2026-12-11_strix-halo-engine-lab本集群部署可行性调研.md)）。
>
> **证据分级**：E1 = B 站源码树（`~/tfp/src/TensorFold-1214`，PR #101 树 `a58d64d96`）实测；E2 = 上游仓库
> README/配方直读（GitHub API，未 clone）；E3 = lab 文档直读。**本轮零变更**：未构建、未下载、未动生产权重。

## 0. 结论前置

1. **StrixFold 的 family 抽象是真的，但 GPU 侧按 family 复制**：`zig/src/families/` 有 6 个 family
   （`dsv41` 33,496 行 / `flashnext` 9,726 / `glm` 5,369 / `nemotron` 8,821 / `kimi_k3` 1,453 / `qwen3_5` 1,126），
   而 `zig/kernels/hip/` **只有 `dsv41` 一个目录（17 个 kernel 文件）**。
2. **HIP 面是 dsv41 专属契约**：`zig/src/gpu/hip_facade.zig` 首行注释即"the HIP runtime under the backend-neutral
   names **the dsv41 family** uses"；`zig/src/gpu/interface.zig` 是"the backend-neutral GPU surface **the dsv41 family**
   uses"；`build.zig` 里 HIP 构建目标是独立导入的 `zig/build/hip_dsv41.zig`。新 family 要上 HIP，必须新开一套
   facade 契约与构建目标（不是改配置）。
3. **可复用的是"引擎外壳"不是"kernel"**：`zig/src/cluster` + `zig/src/fabric` 共 76 个文件、**0 处** `dsv41` 字样
   ⇒ TP2/USB4 传输、成员与准入、收敛轮次、HTTP 契约（`core/engine_api.zig`）是模型无关的，可被新 family 直接继承。
   上游自己的 `docs/recipes/adding-a-zig-family.md` 也直说："**GPU side is barely shared yet**… a family supplies its
   config, weight map and layer graph, **plus kernels only for what is its own: a mixer such as KDA, GDN or MLA**"。
4. **GLM-5.3 的缺口是"HIP 版 mixer"**：GLM family 的 18 个 `.zig` 文件**每个都 `@import("metal")`**（MLX lane），
   CUDA 两 rank 路线靠通用 CUDA kernel + 限定读取器（只认 **4-bit mcg-codebook 路由专家 + 其余 BF16**，配方原文
   "not arbitrary EXL3 layouts"）。要上本集群，缺 KDA（delta rule + conv4）、sparse MLA + block indexer、
   hyper-connections（`hc=4`/sinkhorn）、288 专家 MoE 的 HIP 实现，以及能读我们手上量化的读取器。
5. **MiniMax M3.1 的缺口是"从零到一"**：StrixFold 全仓 `minimax` 命中 **0**；lab 的模型图显示它是
   **60 层 MSA** + per-head Gemma RMSNorm + block indexer + 三套 KV cache + **128 routed experts（两 rank 各持
   中间切片）** + unscaled shared experts，**没有 MTP 块**（draft 由 DSpark 资产提供），权重是 **EXL3 trellis
   3.06 bpw** —— 与 StrixFold 现有 EXL3 读取器（mcg codebook）不是同一格式。
6. **建议：两条都不做全量移植**。GLM 维持 halogen/llama.cpp（我们已有 1M ctx + MTP，halogen decode ≈58 t/s）；
   MiniMax 维持 llama.cpp 路线（M3.1 支持状态需另行取证）。若一定要投，只投 **GLM 的 HIP spike**，
   并以三个门槛为前置（见 §6）。

---

## 1. 范围与方法

- **对象**：`Shoestring-dev/StrixFold`（Zig + HIP，本集群 DS V4.1-Flash 双机的现役引擎）；参照
  `hyukudan/strix-halo-engine-lab`（C++/HIP，GLM-5.3 与 MiniMax M3.1 已 Production 的对照实现）。
- **问题**：能否通过改造 StrixFold，使其同时支持 GLM-5.3-Flash 与 MiniMax M3.1（本集群 A-B 双机 TP2）。
- **方法**：
  - E1：B 站 `~/tfp/src/TensorFold-1214`（PR #101 树）逐目录 `ls`/`grep`，统计 family 行数、后端 import、
    kernel 目录、fabric 耦合；`gguf-meta` 读 GLM-5.3 主分片元数据。
  - E2：GitHub API 直读两仓库树/README/`docs/recipes/glm-5.3-flash.md`/`tools/dsv41-hip/KERNELS.md`/
    `docs/recipes/adding-a-zig-family.md`。
  - E3：lab 的 `docs/models/glm-5.3/README.md`、`docs/models/minimax-m3.1/README.md`、
    `docs/architecture/minimax-model-graph.md`。
- **约束**：零变更（不 clone、不构建、不下载、不动现役服务）。

---

## 2. 三方画像

| 维度 | StrixFold（现役） | strix-halo-engine-lab（参照） | 本集群现役（llama.cpp / halogen） |
|---|---|---|---|
| 语言/引擎 | Zig + HIP（dsv41 专用） | C++20 + HIP/CUDA（按模型分 app） | C++（llama.cpp RPC / halogen 容器） |
| 模型覆盖（HIP） | **仅 DS V4.1 Flash 1017/1214** | Qwen / DS V4.1 / **GLM-5.3** / **MiniMax M3.1** / ERNIE / Nemotron / Hy4 等 | GLM-5.3（1M+MTP）、MiniMax M2.7、Qwen 系列 |
| 双机传输 | **plain USB4 TCP**，A-B 双缆实测 code 66.8 / prefill 1,274 | 自定义 `thunderbolt_stream`，需 7.3-rc5（本集群 6.17 不成立） | llama.cpp RPC（USB4/TCP） |
| 发布状态 | pin SHA（无 v* tag） | GLM/MiniMax 自称 Production，但 pair 仍是 `packaged` 级 | 生产在用 |
| 代码规模 | 1,695 文件 / 18 MB | 8,776 文件 / 76 MB（GLM 367、MiniMax 279 文件） | — |

---

## 3. StrixFold 的耦合解剖（E1）

### 3.1 family 抽象与后端矩阵

| family | Zig 行数 | HIP kernel | 实际后端（E1） |
|---|---:|---|---|
| `dsv41` | 33,496 | **有**（`zig/kernels/hip/dsv41/` 17 文件，来自捕获的 Triton cubin AOT kit） | HIP（本集群现役）+ CUDA |
| `flashnext` | 9,726 | 无 | Metal（`@import("metal")`，replay 记录 lane kernel） |
| `glm` | 5,369 | 无 | Metal/MLX（18 个文件全 `@import("metal")`）；CUDA 走通用 CUDA kernel |
| `nemotron` | 8,821 | 无 | Metal + CUDA |
| `kimi_k3` | 1,453 | 无 | Metal |
| `qwen3_5` | 1,126 | 无 | Metal/MLX |

### 3.2 HIP 面是 dsv41 专属（三条硬证据）

1. `zig/kernels/hip/` 下**只有** `dsv41/`；其余后端目录（metal/cuda）里才有 glm/kimi/nemotron 的 kernel。
2. `zig/src/gpu/hip_facade.zig` 注释："The `gpu` module of a HIP build: the HIP runtime (hip/root.zig) under the
   backend-neutral names **the dsv41 family** uses (ADAPTER.md sections 2 and 8)"。
3. `build.zig` L4/L136：HIP 目标由 `zig/build/hip_dsv41.zig` 单独注册；`interface.zig` 是"**dsv41 family** 可调用的
   编译期契约"，新 family 若要用 HIP，必须扩展该契约并重做编译期校验。

### 3.3 可复用的部分（模型无关）

- `zig/src/cluster` + `zig/src/fabric`：76 文件，`grep -ril dsv41` = **0** ⇒ 成员/规划/加载/收敛轮次与传输是通用的；
- `zig/src/core/engine_api.zig`（HTTP 契约）、`core/draft_depth.zig`（draft 深度策略）等；
- **本集群已验证的 A-B 双缆 40G 与 prefill 1.27k t/s** ⇒ 若有了新 HIP family，传输层不是瓶颈。

### 3.4 GLM 在 StrixFold 里"已有但不在 HIP 上"

- `docs/recipes/glm-5.3-flash.md`（E2）：`glm5_next` family 服务 `TensorFold/GLM-5.3-Flash-MLX-4bit-MTP`，
  **两 rank CUDA** 或 **256 GB Mac 的 MLX lane**；架构描述"**Kimi delta attention, sparse MLA and MoE blocks
  mix four residual streams**"。
- 权重：MLX 4-bit affine（group 64，含 MTP 层）或 `brandonmusic/GLM-5.3-Flash-tr3-4bpw`（EXL3/TR3 4bpw，
  CUDA 实验）；**读取器只支持 4-bit mcg-codebook 路由专家 + 其余 BF16**，"not arbitrary EXL3 layouts"。
- 结论：**语义层（config/权重图/层图）已有，缺的是 HIP kernel 与对应读取器**。

### 3.5 MiniMax 在 StrixFold 里是零

`grep -ril minimax` 全仓 **0 命中**；`kimi_k3`/`qwen3_5` 虽有 family，但同样只有 Metal 实现。

---

## 4. 目标模型需要什么

### 4.1 GLM-5.3-Flash（E1 GGUF 元数据 + `families/glm/config.zig`）

| 项 | 值 |
|---|---|
| 层数 / hidden / vocab | 46（45 backbone + MTP）/ 4,096 / 154,880 |
| 注意力 | **每层二选一**：`KDA`（delta-rule，64 heads × 128，conv 4）或 **sparse MLA**（64 heads，nope 256，v 256，q_lora 1,536，kv_lora 512，indexer 32×128、topk 2,048） |
| MoE | 288 routed experts、top-8、expert inter 2,048、routed_scale 2.5、swiglu_limit 10；前 3 层 dense（inter 12,288） |
| 残差 | **hyper-connections `hc=4` + sinkhorn 20 轮**（四残差流混合） |
| MTP | 1 层（权重内含） |
| 上下文 | 1,048,576（GGUF 元数据） |
| 本集群权重 | GGUF `UD-IQ4_XS` 5 分片（156.8 GB）、`glm5-next` 架构 |

**HIP 侧缺口清单**：① KDA（递归 delta rule + 短卷积 + gate）；② sparse MLA + block indexer（吸收/稀疏选择）；
③ hyper-connections（hc=4、sinkhorn）；④ 288×top-8 的 MoE 路由与分组 GEMM（含 4-bit 量化布局）；
⑤ 读取器（MLX 4-bit affine 或 EXL3/TR3，或先写 GGUF 读取——StrixFold 现无 GGUF 运行时，仅有一个
`glm5_q8_0_gguf_to_mlx.py` 转换器）；⑥ TP2 切分（KDA/MLA heads、专家按行）——cluster 层可复用。

### 4.2 MiniMax M3.1（E3 lab 模型图 + 模型页）

| 项 | 值 |
|---|---|
| 主干 | **60 层 MSA**（Multi-head Sparse Attention）+ per-head Gemma RMSNorm + RoPE 语义 |
| 结构件 | block indexer、**三套序列 cache**、dense prefix、routed + **unscaled shared experts** |
| 专家 | **128 routed**（两 rank 各持"每个专家的中间切片"，不是互斥 ID 集） |
| 投机 | **无 MTP 块**；draft 来自 DSpark 资产（lab 称 structural DSpark auto admission） |
| 权重 | **EXL3 trellis 3.06 bpw**（lab）；另有 FAST_I4 在线 INT4（损失性、opt-in） |
| lab 状态 | HIP USB4 pair 上自称 **Production**，TP2，MSA prefill mode 10、grouped prefill |

**结论**：需要新 family（config/权重图/层图）+ MSA/block-indexer/HIP kernel + **trellis 权重读取器** +
DSpark draft 管线。相对 GLM，多出"权重格式"与"无 MTP、改写投机路径"两项结构性工作。

---

## 5. 路线对比

| 路线 | 内容 | 代码量级（锚点） | 风险 | 结论 |
|---|---|---|---|---|
| A. StrixFold + GLM（HIP） | 复用 cluster/fabric/serving；新写 KDA/稀疏 MLA/hc/MoE HIP kernel + 读取器 | 参考 dsv41 HIP 33.5k 行 + 17 kernel 文件；glm 的 Metal 实现 5.4k 行 | 中高：量化格式与 mixer 均需新写；上游无承诺 | **仅建议做 spike** |
| B. StrixFold + MiniMax（HIP） | 从零 family + trellis reader + DSpark draft | 0 行基座；lab 用了 279 个 C++ 文件 | 高：等于再做一个 dsv41 规模的后端 | **不建议** |
| C. 移植 lab 到本集群 | 直接用 lab 的 GLM/MiniMax pair | 8,776 文件 C++；构建链 CMake/Ninja | 高：pair 需自定义 USB4 驱动（6.17 不成立）；与现役 halogen 冲突 | **不可行**（前一份调研已判） |
| D. 维持现役 | GLM 走 halogen/llama.cpp；MiniMax 走 llama.cpp | 0 | 低；GLM 已有 1M + MTP（halogen decode ≈58 t/s） | **推荐** |

---

## 6. 建议

1. **不做全量移植**。当前瓶颈不在"能不能跑"——GLM-5.3 与 MiniMax 在本集群都有可服务路径（llama.cpp / halogen），
   StrixFold 的增量价值只在 DS V4.1 那条已被验证的路径上。
2. **若投 GLM，先过三个门槛（spike，任一不过就停）**：
   - ① **KDA 的 HIP 可行性**：delta-rule 递归 + conv4 + gate 在 gfx1151 上能否达到可用吞吐（最小原型 + 数值对齐）；
   - ② **稀疏 MLA + indexer** 的 HIP 实现（可先做 dense MLA 等价验证，再上稀疏）；
   - ③ **权重进入路径**：MLX 4-bit affine / EXL3-TR3 / 我们手上的 GGUF `UD-IQ4_XS` 三选一（含 MTP 头），
     并验证与 llama.cpp 同 prompt 的输出一致性。
3. **MiniMax M3.1 不投**：等两件事之一 —— ① 上游 StrixFold 出现非 dsv41 的 HIP family（说明 facade 已通用化）；
   ② lab 的 pair 路线在 stock 内核上可跑（那样直接评估 C 路线更划算）。
4. **观察上游信号**：`adding-a-zig-family.md` 明说"GPU side is barely shared yet"，并把"把 kernel 下沉 core"列为方向；
   `CHANGES.md` 若出现 HIP 通用化 / 第二个 HIP family，重新评估本调研。
5. **本集群侧的既得优势保留**：A-B 双缆 40G（code 66.8 / prefill 1,274）只服务 DS；GLM 的 1M 与 MTP 已在
   halogen/llama.cpp 上跑通，不因本调研改动。

---

## 7. 未决问题（可验证清单）

1. **GLM 的 KDA 在 HIP 上的最小可行原型**：lab 的 GLM 是 C++ 实现（367 文件），能否抽出 KDA 的数学契约做 Zig 对照？
2. **读取器口径**：StrixFold 的 EXL3 读取器（4-bit mcg codebook）与 lab 的 GLM EXL3 4.05 bpw 是否同格式？
   （lab 未在其文档里声明 mcg；需比对权重头。）
3. **M3.1 在 llama.cpp 的支持状态**：本集群只有 M2.7 权重；M3.1 的 `arch` 是否已进 llama.cpp 主线需另行取证
   （本调研未查）。
4. **上游 HIP facade 的扩展成本**：`interface.zig` 是声明式清单（top/methods），新增 family 会不会破坏
   dsv41 的编译期契约？需要一次只读的 `zig build` 实验（本轮未做）。
5. **lab 的 pair 是否已支持 plain `thunderbolt_net`**：前一份调研判定其 pair 依赖自定义驱动；若上游已改，
   C 路线的结论要重判。

---

## 8. 参考

- StrixFold：`https://github.com/Shoestring-dev/StrixFold`（`main=89dd6b71`；配方 `docs/recipes/glm-5.3-flash.md`、
  `docs/recipes/adding-a-zig-family.md`；HIP 契约 `tools/dsv41-hip/ADAPTER.md`、`tools/dsv41-hip/KERNELS.md`）
- strix-halo-engine-lab：`https://github.com/hyukudan/strix-halo-engine-lab`
  （`docs/models/glm-5.3/README.md`、`docs/models/minimax-m3.1/README.md`、`docs/architecture/minimax-model-graph.md`）
- 本集群前序调研：[2026-12-11_strix-halo-engine-lab 部署可行性](./2026-12-11_strix-halo-engine-lab本集群部署可行性调研.md) ·
  [2026-12-11_StrixFold 部署可行性](./2026-12-11_StrixFold本集群部署可行性调研与方案.md)
- 现役 GLM 路径：[ADR-0014](../../adr/ADR-0014-halogen引擎引入与容器写动作扩权.md)
