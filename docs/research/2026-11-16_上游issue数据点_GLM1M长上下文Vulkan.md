# 上游 issue 数据点：GLM-5.3-Flash 1M ctx 在 gfx1151（Vulkan+RPC）上不可用

---

id: upstream-datapoint-glm5-1m-vulkan-2026-11-16
type: research
version: 1.0
status: published（已发 #30815：comment-6917211265；#31009：comment-6917564515）
date: 2026-11-16
depends: [upstream-tracker, research-longctx-single-alloc-4gib-2026-11-16]
upstream: [ADR-0004, ADR-0014]
---

> **用途**：把本集群 2026-11-16 的 1M 实测整理成可直接贴到 [#30815](https://github.com/ggml-org/llama.cpp/pull/30815) / [#31009](https://github.com/ggml-org/llama.cpp/pull/31009) 或新 issue 的**数据点**（英文正文在 §2 起）。
> **射程**：只陈述可复现事实与日志，不要求上游立即修复。
> **发布状态**：★ **已发到 #30815** — [comment-6917211265](https://github.com/ggml-org/llama.cpp/pull/30815#issuecomment-6917211265)（2026-11-16）；**#31009 交叉引用暂缓**。
> **证据分级**：E1 = 本站实测；E2 = 上游 PR 正文。

---

## 1. 一句话

GLM-5.3-Flash 在 `gfx1151`（Strix Halo，124 GiB UMA）上以 `-c 1048576` 起 **Vulkan + RPC 分布式**时：v0.7.0 在 `graph_reserve` 因 **单个 4.00 GiB 张量**超过 RADV `maxMemoryAllocationSize=0xFFFFFFFC` 失败；v1.0.0（含 #31009/#31243）只省了 ~1.1 GB，仍有 4 GiB；本地把 token/pool 两轴都分块后 4 GiB 消失，但 1M **在图预留后挂起**，加 `MemoryMax=80G` 仍整机 OOM（GTT 72 GiB 不受 memcg 约束）。

---

## 2. Issue body draft (English)

### Title
`GLM-5.3-Flash 1M context fails (4 GiB single tensor) or hangs on gfx1151 Vulkan+RPC`

### Environment

| Item | Value |
|---|---|
| Hardware | 2× AMD Ryzen AI Max+ 395 (Strix Halo / gfx1151), 128 GB each (~124 GiB usable UMA) |
| OS | Ubuntu, kernel `6.17.0-40-generic` (head) / `6.17.0-23-generic` (worker) |
| Backend | Vulkan (RADV GFX1151), `ggml-rpc` over TCP (1 head + 1 worker) |
| Builds | `v0.7.0` (commit `620d2225`) and `v1.0.0` (tag, build `b12359`), `-DGGML_VULKAN=ON -DGGML_RPC=ON -DCMAKE_BUILD_TYPE=Release` |
| Model | `unsloth/GLM-5.3-Flash-GGUF` UD-IQ4_XS, 5 shards, 156,822,111,200 B, `general.architecture = glm5-next` |
| Command | `llama-server -m <shard1> -c 1048576 --n-cpu-moe 8 -t 16 -fa on --tensor-split 0.60,0.40 --rpc <worker>:50052` |

### Observed A — v0.7.0: 4 GiB single allocation fails in `graph_reserve`

```
W [ggml_backend_rpc_buffer_type_alloc_buffer] endpoint: <worker>:50052, device: 0, size: 4.00 GiB -> failed
E ggml_gallocr_reserve_n_impl: failed to allocate RPC0[<worker>:50052] buffer of size 11057251712
E graph_reserve: failed to allocate compute buffers
E llama_init_from_model: failed to initialize the context: failed to allocate compute pp buffers
```

Worker side (same run):

```
ggml_vulkan: Device memory allocation of size 4294967296 failed.
ggml_vulkan: Requested buffer size exceeds device buffer size limit: ErrorOutOfDeviceMemory
[alloc_buffer] device: 0, size: 4.00 GiB -> failed
```

`vulkaninfo` on the worker: `maxMemoryAllocationSize = 0xFFFFFFFC` (4 GiB − 4 B), `maxBufferSize = 0xFFFFFFFC`.

### Observed B — v1.0.0: ~1.1 GB saved, still 4 GiB

Same command, clean v1.0.0 build:
`graph_reserve` total drops **11,057,251,712 → 9,933,178,240**, but the failing request is still **4.00 GiB**.

With a temporary allocator log (size ≥ 2 GiB, printing op/shape/sources) the remaining large tensors are:

```
[GIANT] node_442 op=GET_ROWS ne=[256,4194304,1,1] nb0=4
        src0=cache_idx_k_l3 (view)/VIEW src1=<rpc leaf>/NONE
[GIANT] node_445 op=ADD ne=[128,4,1048576,1]
[GIANT] node_449 op=SOFT_MAX ne=[4,134217728,1,1]
```

i.e. `node_442` is the **key|gate gather** `kpool_cache.gather_key_gate(new_pool_idxs)` in the k-pool update path: `[2*n_embd_indexer, kpool*n_new]` with `n_new ≈ n_kv(1M)` and `kpool=4` ⇒ 256 × 4,194,304 × 4 B = 4 GiB, one per indexer layer (`node_1408/2374/…`). There are also 2 GiB `indexer_score-*` tensors.

### Observed C — local WIP chunking: 4 GiB gone, but 1M hangs

Local (unsubmitted) patch splits **token axis** (256 tokens/chunk + per-chunk attention, `prev_sel` as `std::vector`) and **pool axis** (65,536 new pools per gather/score chunk, per-chunk top-k merged across chunks). After both:

- No 4 GiB single tensor remains (allocator dump max entry **1026 MiB**);
- But `-c 1048576` reaches `graph_reserve`, then **hangs**: `/health` returns 503 for >15 min, CPU low, head GTT stable at ~110 GiB, **no error, no `model loaded`**;
- 512k with the same patch loads and answers (tg ~14–18 t/s), though prefill is slower.

### Observed D — memory guard does not cover GTT (important for anyone testing 1M)

Running the RPC worker under `systemd-run -p MemoryMax=80G -p MemorySwapMax=0` (verified `MemoryMax=85899345920`) still crashes the whole machine:

```
20:45:46  watchdog: GTT 残留 72G (无 active 实例)
20:46:19  kernel: containerd invoked oom-killer: gfp_mask=0x140cca(GFP_HIGHUSER_MOVABLE|__GFP_COMP), order=0, oom_score_adj=-999
(log ends; no "Killed process" line was persisted; machine hung/panicked)
```

⇒ `cgroup memory.max` does **not** account for amdgpu GTT, so it cannot cap this workload. A 1M context on 124 GiB UMA needs a **GTT-side** cap (`amdgpu.gttsize=` or `dmem.max`) or a bigger box; we froze the experiment after two crashes.

### Questions

1. Is the 4 GiB `gather_key_gate` / `indexer_score` single-tensor requirement at 1M a known limitation, and is pool-axis chunking (like #30815 does for QSA token axis) planned for `glm5-next`?
2. Is there a recommended upper bound for `n_ctx` with `glm5-next` on a **4 GiB single-allocation** Vulkan device (we see 512k OK, 1M not)?
3. For the hang in Observed C: is there a known interaction between many per-chunk `ggml_concat`/`ggml_top_k` nodes and the scheduler/Vulkan (`GGML_VBUFFER_MAX_CHUNKS`, fused ops), or a recommended chunk size?

### Scope

Data point only; no upstream change is requested immediately. We can share the WIP patch (`glm5next-a2b-wip.patch`, ~320 lines) and full logs if useful.

---

## 3. 附：中文摘要（发帖时可不带）

| 观测 | 结论 |
|---|---|
| v0.7.0 1M | 4.00 GiB 单张量 × RADV 上限 4 GiB−4 ⇒ 失败，总量 11.06 GB |
| v1.0.0 1M | #31009 生效（省 ~1.1 GB），仍 4.00 GiB；定位为 `gather_key_gate`（`GET_ROWS`，`[256, 4×1M]`） |
| 本地 token+pool 分块 | 4 GiB 消失（最大 1026 MiB），但 1M 在 `graph_reserve` 后挂起 |
| `MemoryMax=80G` | 整机仍 OOM（GTT 72 GiB 不计入 memcg）⇒ 不能作为护栏 |
| 512k | 主线可加载、可回答（含分块补丁） |

---

## 4. 取证与附件

| 项 | 路径/命令 |
|---|---|
| v0.7.0 构建 | `B:~/build/llama-v0.7.0-620d2225`（`620d2225`） |
| v1.0.0 构建 | `B:~/build/llama-v1.0.0`（tag `v1.0.0`，`b12359`） |
| WIP 补丁 | `B:~/src/glm5next-a2b-wip.patch`（321 行，含 token/pool 分块 + 归因日志 + `GGML_VBUFFER_MAX_CHUNKS=64`） |
| 崩溃日志 | `A: journalctl -b -1`（20:34–20:46 boot） |
| 分配归因 | `ggml-alloc.c` 临时日志（`[BIGALLOC]/[GIANT]/[VBUF]`），仅诊断用 |
| 上游依据 | #31009（MERGED 10-23，QSA without kq_mask）· #31243（MERGED 10-27，selection 独立于 mask 布局）· #30815（OPEN，chunked QSA） |

---

## 5. #31009 交叉引用（已发布 v3）

> **拟发位置**：[#31009](https://github.com/ggml-org/llama.cpp/pull/31009)（QSA without kq_mask，已 MERGED）
> **状态**：**已发布** — [#31009 comment-6917564515](https://github.com/ggml-org/llama.cpp/pull/31009#issuecomment-6917564515)（2026-11-16，v3）；v3 已按反向审稿降级（见 §6）。与 #30815 的分工 = #30815 放完整数据点，本条只做「确认 mask 收益方向 + 澄清余下限制不是 mask」的交叉引用。
> **注意**：发布前核对 #31009 是否已有关闭/合并后的讨论迁移（若 PR 已冻结，改发新 issue 或 #30815 追评）。

```markdown
Cross-reference for #31009 (QSA without kq_mask), not a bug report. Full data point is in #30815: https://github.com/ggml-org/llama.cpp/pull/30815#issuecomment-6917211265

Setup: 2× Strix Halo (RADV gfx1151), ~124 GiB UMA each, Vulkan + `ggml-rpc` (1 head + 1 worker), GLM-5.3-Flash UD-IQ4_XS (`glm5-next`, 5 shards), `-c 1048576 -fa on --n-cpu-moe 8 -t 16 --tensor-split 0.60,0.40`. Device limit: `maxMemoryAllocationSize = maxBufferSize = 0xFFFFFFFC`. This is not a minimal repro: the model needs both nodes, so RPC is part of the setup rather than a variable I can remove.

Build-to-build delta (same command, clean builds):

| build | `graph_reserve` total | outcome |
|---|---|---|
| v0.7.0 (`620d2225`) | 11,057,251,712 | 4.00 GiB single alloc fails |
| v1.0.0 (`b12359`) | 9,933,178,240 | still fails, 4.00 GiB |

v1.0.0 is ~1.1 GB lower, in the direction #31009 predicts. Caveat: this is a release-to-release delta (it also contains #31243 and other commits); I did not build a revert-only pair, so I cannot attribute the 1.1 GB to #31009 alone.

What is left at 1M does not look like the mask. On the unpatched v1.0.0 build, a temporary ≥2 GiB allocation log names the failing tensors:

```
[GIANT] node_442 op=GET_ROWS ne=[256,4194304,1,1] src0=cache_idx_k_l3 (view)/VIEW
[BIGALLOC] tensor=indexer_score-3 size=2147614720 (2.00 GiB)
```

`node_442` is `kpool_cache.gather_key_gate(new_pool_idxs)`, shape `[2*n_embd_indexer, kpool*n_new]`. With `kpool = 4` and `ne[1] = 4,194,304 = 4 × 1,048,576`, `n_new ≈ n_kv` (inferred from the shape, not read back from cache state). The same 4 GiB copies also appear on the local Vulkan device, so this is not an RPC-only limit. That is the **pool axis**, not the token axis.

Context limits: 512k loads, 1M does not. Caveat: the 512k run was v0.7.0 + a local token-axis patch; vanilla v1.0.0 was not tested at 512k, and master (`b12428`) was not tested at all.

A local WIP patch (token axis + pool axis) removes every 4 GiB tensor (largest allocation 1026 MiB), but 1M then hangs after `graph_reserve`: `/health` 503 for >15 min, CPU low, head GTT ~110 GiB, no error and no `model loaded`. I did not capture a stack trace, so this is one observation without a diagnosis, not a claim about the scheduler.

One environment note (not a request): the same run under `MemoryMax=80G` still ended in a machine OOM (`GTT 72G`, then `containerd invoked oom-killer`, no `Killed process` persisted), so `cgroup memory.max` is not a guard for GTT-heavy runs. Whether `dmem.max`/`amdgpu.gttsize` would cap it is unverified.

Questions (optional):
1. Is 1M on a 4 GiB-single-allocation Vulkan device considered out of reach for `glm5-next` for now, or is pool-axis chunking of the k-pool gather/score expected?
2. Any recommended `n_ctx` ceiling for such devices?
```
[GIANT] node_442 op=GET_ROWS ne=[256,4194304,1,1] src0=cache_idx_k_l3 (view)/VIEW
```

`node_442` is `kpool_cache.gather_key_gate(new_pool_idxs)`; the shape is `[2*n_embd_indexer, kpool*n_new]`, and since `kpool = 4` and `ne[1] = 4,194,304 = 4 × 1,048,576`, **`n_new ≈ n_kv` (inferred from the shape, not read back from the cache state)**. There are also 2 GiB `indexer_score-*` tensors. This is the **pool axis**, not the token axis.

Context limits observed: **512k loads, 1M does not**. Note: the 512k run used a local chunking patch on v0.7.0 (token axis); I have **not** run vanilla v1.0.0 at 512k, so 512k-vs-1M is not a clean same-build comparison.

A local WIP patch (token axis + pool axis) removes every 4 GiB tensor — largest allocation drops to 1026 MiB — but 1M then **hangs after `graph_reserve`**: `/health` stays 503 for >15 min, CPU low, head GTT ~110 GiB, no error and no `model loaded`. I did **not** capture a stack trace, so the cause is unknown (scheduler, fused ops, or RPC).

Memory note: capping the RPC worker with `MemoryMax=80G` did not protect the machine. The watchdog recorded `GTT 72G` at 20:45:46, then at 20:46:19 `containerd invoked oom-killer`, and the box hung with no `Killed process` persisted. I did not snapshot `MemAvailable`/GTT at the OOM instant, so "GTT + page cache exceeded 124 GiB" is an **inference**, not a measurement. It does show that `cgroup memory.max` is not a sufficient guard for this workload; whether `dmem.max` or `amdgpu.gttsize` actually caps GTT is **not yet verified**.

Questions (optional, not blocking):
1. Is 1M context on a 4 GiB single-allocation Vulkan device considered out of reach for `glm5-next` for now, or is pool-axis chunking of the k-pool gather/score expected?
2. Any recommended `n_ctx` ceiling for such devices?

Full data point (four observations + WIP patch + crash log): https://github.com/ggml-org/llama.cpp/pull/30815#issuecomment-6917211265
```
[GIANT] node_442 op=GET_ROWS ne=[256,4194304,1,1] src0=cache_idx_k_l3 (view)/VIEW
```

i.e. `gather_key_gate(new_pool_idxs)` → `[2*n_embd_indexer, kpool*n_new]` with `n_new ≈ n_kv`, plus 2 GiB `indexer_score-*`. That is the **pool axis**, not the token axis. 512k works; 1M does not.

I posted the full data point (including a WIP token+pool chunking that removes every 4 GiB tensor but then hangs after `graph_reserve`) in #30815: https://github.com/ggml-org/llama.cpp/pull/30815#issuecomment-6917211265

Two questions, if in scope for this PR:
1. Is pool-axis chunking of the k-pool gather/score part of the plan, or is 1M on a 4 GiB device considered out of reach for now?
2. Any recommended `n_ctx` ceiling for Vulkan devices with a 4 GiB single-allocation limit?

No action requested — just cross-referencing the two changes so the remaining limit is not attributed to the mask.
```

---

## 6. 反向审稿记录（维护者视角，2026-11-16）

> 目的：假设读者是 llama.cpp maintainer，逐条找可反驳点；结论决定「能发 / 需降级 / 不能发」。
> 结论：**按 v3 可发**（#31009 仅交叉引用）；**#30815 那条已发布内容也应按同样的降级口径复查**（尤其中「hang」与「OOM」两段）。

| # | 维护者可能的质疑 | 我方现有证据 | 判定 | v3 处理 |
|---|---|---|---|---|
| 1 | 「这不是最小复现，RPC 是变量」 | 模型 147 GiB、单站 124 GiB，无法去掉 RPC | **半站得住** | 明说「not a minimal repro，RPC 不可去除」 |
| 2 | 「4 GiB 是 driver 限制，去报 RADV」 | 4 GiB−4 是 RADV 合法实现值；llama.cpp 的 `get_max_size` 只能分 chunk，**单张量**无法拆 | **站得住** | 保留「single tensor」表述，不要求改 driver |
| 3 | 「你怎么证明 1.1 GB 是 #31009 省的？」 | 只有版本对比，没有 revert-only 对拍 | **会被驳回** | 改为「方向一致，未隔离 #31009」 |
| 4 | 「512k 与 1M 不是同构建对比」 | 512k 用的是 v0.7.0 + 本地补丁 | **会被驳回** | 明确标注三条口径（v0.7.0+补丁 / vanilla v1.0.0 未测 / master 未测） |
| 5 | 「hang 没有栈，无法行动」 | 未取栈（1M 会 OOM，实验已冻结，不能补跑） | **会被驳回** | 降级为「one observation without a diagnosis」 |
| 6 | 「OOM 是环境问题，与 PR 无关」 | 只有 GTT 72G 与 OOM 行，无中间快照 | **会被当噪声** | 压成一句 environment note，并标 unverified |
| 7 | 「n_new≈n_kv 是猜的？」 | 仅形状推断，未回读 cache 状态 | **半站得住** | 标注 `inferred from the shape` |
| 8 | 「4 GiB 只在 RPC 侧？」 | 早期诊断里 Vulkan0 也有 4 GiB 副本 | **站得住** | 补一句「same copies appear on the local Vulkan device」 |
| 9 | 「用 master 复测了吗？」 | 未测；v1.0.0 是发行版 | **会被要求** | 明写 master 未测 |
| 10 | 「为什么需要 1M？」 | 业务未在上游陈述 | 非技术反驳 | 不展开，保持 data point 定位 |

**发布前必须承认的三件事（v3 已写入）**：① 无最小复现（RPC 不可去）；② hang 无栈；③ master 未测。

**不能补的数据**：1M 复跑会再次 OOM（已两次打崩 A 站，实验冻结），所以**只能降级表述，不能补栈**；若要补，必须先解决 GTT 配额（`amdgpu.gttsize`/`dmem.max`）并在 512k 验证拦截。

**建议**：#31009 只做交叉引用、不重复 #30815 的细节；真正的技术讨论留在 #30815。
