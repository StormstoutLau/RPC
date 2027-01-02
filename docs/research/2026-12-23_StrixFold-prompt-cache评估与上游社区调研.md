---
id: research-strixfold-prompt-cache-2026-12-23
type: research
version: 0.4
status: done（评估与社区调研完成；2026-12-23 已完成首期 PROMPT_CACHE_GIB=0.4 与二期 sf-disk 32 GiB/node + queue 256 MiB，并验证内存命中、重载后磁盘命中及 Claude Code 恢复会话实测 cached=323584；REPLY_STATES 关）
date: 2026-12-23
related: [ADR-0018, ADR-0019]
---

# StrixFold prompt/prefix cache 开启评估与上游/社区方案调研

> **一句话结论**：**StrixFold 上游已内置精确 prompt/prefix cache 与磁盘持久化层 sf-disk；2026-12-23 已在 B-C 生产完成首期 `PROMPT_CACHE_GIB=0.4` 与二期 `PROMPT_DISK_GIB=32` / `PROMPT_DISK_QUEUE_MIB=256` 并重载验证命中**。多轮 Claude Code 对话不必每轮重算 320k prefill，重试也能命中；基础 prompt cache 为精确前缀复用（`REPLY_STATES` 才非 bit-exact，保持关闭）。主要约束是 GTT 余量很紧：C 站模型加载后 reserve 之外仅剩 0.4 GiB，0.4 GiB/rank 内存预算实测运行稳定；磁盘层 32 GiB/node 用于跨重启复用。
>
> **关联**：[StrixFold 1214 运行手册](../2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md) · [1214 阶段 B 深入调研](./2026-12-16_StrixFold-1214阶段B深入调研.md) · [三机 TP3 调研](./2026-12-20_StrixFold三机环网TP3可行性调研.md) · [上游 TRACKER](../../spec/upstream-tracker/TRACKER.md)
> **证据分级**：E1 = 2026-12-23 站上实测（B-C 当前 pair、`pair-1214.conf`、C rank0 启动日志、B/C `free -g` 与 GTT、`health`）；E2 = 上游 `e7495f52161d` 源码/文档/PR/issue（B 站 `~/tfp/src/TensorFold-1214` 与 GitHub）；E3 = 开源社区文档与文章（llama.cpp、vLLM、SGLang、Claude Code 等）。

---

## 0. 结论摘要

| 问题 | 结论 |
|---|---|
| 上游是否已有 prompt/prefix cache？ | **有，且是 dsv41 HIP 原生能力**：`--prompt-cache-gib`、`--prompt-cache-over-cap`、`REPLY_STATES`、`PROMPT_DISK_GIB`（sf-disk）、`shared_messages`、`--learn` 均已在上游 `e7495f52` 中。 |
| 当前生效状态？ | 2026-12-23 已启用：`PROMPT_CACHE_GIB=0.4`、`PROMPT_DISK_GIB=32`、`PROMPT_DISK_QUEUE_MIB=256`（B/C 同字节 sha256 `5353fe29…`）；首期与二期均已完成重载验证（见 §4.1a / §4.2a）。此前原因为 conf 显式设 0。 |
| 基础 prompt cache 是否改变输出？ | 上游 `docs/api.md` 称 exact prompt reuse；PR #117 的 exactness 回执显示开关关闭时 24 请求/3637 轮/14059 行 logits 全等。**只有 `REPLY_STATES=1` 非 bit-exact**（命中与否可能改变回复措辞），应保持关闭。 |
| 单个 state 多大？ | 实测 **6.375 MiB/state/rank**（sf-disk open 日志 `slot_bytes=6,684,672 B`；40 层 window ring 5.625 MiB + raw KV/score 0.75 MiB）；rank0/rank1 各存一半。 |
| 当前能放多大？ | C 站启动日志：`model 104.32 GiB; 4 streams ... of 0.4 GiB left after a 12.1 GiB reserve`；C `MemAvailable≈12 GiB`、B≈15 GiB；GTT 已用约 105.1 GiB。0.4 GiB/rank 可存约 **64** state/rank（pair 总预算约 0.8 GiB GTT）。 |
| 收益多大？ | 当前 320k 冷 prefill 约 300s；命中后每轮只读上一条回复+新消息等少量后缀（通常秒级）；上游 RESULTS：冷读占 pair 时间 47% → 6–7%，共享 pair 解码中位数 21.2/23.5 → 27.3/27.6 tok/s。 |
| 是否需要外挂 LMCache/vLLM APC？ | **不需要**；StrixFold 是自有 HIP TP2 引擎，外挂 KV cache 无法接入；原生 cache + sf-disk 即对应方案。 |
| 建议/现状 | **首期内存层 `PROMPT_CACHE_GIB=0.4` + 二期 `PROMPT_DISK_GIB=32` / `QUEUE_MIB=256` 已启用并验证**；`REPLY_STATES` 保持关闭。后续可观察 `prompt_cache_*` / `prompt_disk_*` 命中与淘汰情况再调预算。 |

---

## 1. 上游能力与代码事实（E2）

上游 `main e7495f52161d`（本地导入/部署 `23fe13fadb4a`）已包含以下配置（`tools/dsv41-hip/serve.conf`、`docs/api.md#keeping-the-prompt-cache`）：

| 配置/特性 | 行为 | 默认/当前 | 备注 |
|---|---|---|---|
| `PROMPT_CACHE_GIB` | 内存 kept states 预算；按 2,048-token 边界保存，精确前缀匹配后恢复；共享系统前缀也可复用；LRU 淘汰 | serve.conf 默认 0；当前生产 **0.4** | HIP 代码未设置时回退 0.5 GiB；pair conf 显式传值，rank0 决定预算，rank1 镜像各半 |
| `REPLY_STATES` | 生成回复内部每 128 token 也保存状态，下一轮可跳过上一条回复 | 空（关） | **非 bit-exact**；命中与否可能改变回复；保持关闭 |
| `PROMPT_DISK_GIB` | sf-disk 磁盘层：kept states 写入磁盘，重启后读回 | **32 GiB/node（phase 2 已启用）** | 需 `PROMPT_CACHE_GIB>0`；按 deploy/bundle/kit/settings 身份分命名空间 |
| `PROMPT_DISK_QUEUE_MIB` | 磁盘写队列宿主内存（每 rank） | **256 MiB（phase 2）** | 原默认 1024 MiB，因宿主余量偏紧下调 |
| `PROMPT_DISK_FLOOR_GIB` / `MIN_TOKENS` / `RATE_MIB` | 磁盘保护阈值/最短保存长度/写入限速 | 16 / 8192 / 1024 | 当前 B/C 盘余约 495 GiB |
| `shared_messages` | Chat Completions 请求级共享前缀 cut | — | `/v1/messages` 不传递，Claude Code 路径不适用；系统前缀共享自动生效 |
| `--learn` / `LEARN_GIB` | 共享 cut 学习写盘，跨会话/重启复用 | 未用 | 暂不需要 |
| 指标 | `prompt_cache_hits/misses/kept/evicted/refused/failed_total`、`prompt_tokens_cached_total`、`prompt_disk_*` | — | `/metrics` 与 `done ... cached=` 日志可观测 |

**state 大小计算（E1/E2）**：

- 1214 config：40 层、`head_dim=512`、`window=128`、`ring_extra=16`、`raw_rows=64`；`compress_ratios` 为 2 层 ratio 0、18 层 ratio 2、20 层 ratio 1。
- ring：`40 × (128+16) × 512 × 2 B = 5,898,240 B = 5.625 MiB`。
- **实测修正**：2026-12-23 sf-disk open 日志给出 `slot_bytes=6,684,672 B`（**6.375 MiB/state/rank**），比早期按 18 层 ratio=2 推算的 10.125 MiB 小；raw KV/score 实际占用为 0.75 MiB（模型内实际非零 raw cache 层数少于 ratio=2 层数，以 live `slot_bytes` 为准）。每个 kept state 在 rank0/rank1 各占一份。

---

## 2. 启用前基线与当前运行状态（E1）

**启用前基线（run `20261222T161415Z`，2026-12-23 00:14 启动）**：

- pair：C 站 rank0 `tensorfold-native serve` + B 站 rank1 `tf-dsv41-lanes`。
- `/health`：`model=dsv41`、`context_length=1046510`、`memory.active=112,011,163,348`、`cache=0`、`connections=0`。
- `free -g`：C `MemAvailable≈12 GiB`（total 121、used 109）；B `MemAvailable≈15 GiB`（total 124、used 109）。
- GTT used：C `112,842,493,952 B`（≈105.1 GiB）、B `111,933,255,680 B`（≈104.2 GiB）。

**当前运行状态（run `20261223T052056Z`，2026-12-23 13:32 实测）**：

- 配置：`PROMPT_CACHE_GIB=0.4`、`PROMPT_DISK_GIB=32`、`PROMPT_DISK_QUEUE_MIB=256`、`REPLY_STATES` 关；conf sha256 `5353fe29…`。
- `/health`：`memory.active=112,044,586,708`、`connections=1`（Claude Code 活跃请求）；C/B `MemAvailable≈12/15 GiB`、GTT `112.86/111.93 GB`。
- `/metrics`：`prompt_cache_hits_total=2`、`misses=6`、`kept=4`、`evicted=0`、`refused=0`、`failed=0`；`prompt_tokens_cached_total=655,360`；`prompt_disk_hits_total=1`、`saved=4`、`bytes=330,553,408`（约 315 MiB）；磁盘占用 `317M`（预算 32 GiB/node）。
- Claude Code 恢复会话实测：首轮 323,715 tokens 冷读约 325s（越过旧 300s 超时线并成功返回）；次轮 324,661 tokens **`cached_tokens=323584`**，第三轮 326,513 tokens 同样 `cached=323584`；`autoCompactWindow=450000` 尚未触发。
- 详细实施/验证/回滚见 [Runbook §2.6–§2.8](../2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md)。
- C 站 rank0 启动日志：

```text
[tensorfold] HIP gfx1151 device 0 (AMD Radeon 8060S Graphics, memory shared with the host):
model 104.32 GiB; 4 streams at once, 0.00 GiB each at a 1048527-token window,
of 0.4 GiB left after a 12.1 GiB reserve; prompts in 2048-row chunks
```

**推论**：

- 模型已占绝大部分 GTT；reserve 之外仅 0.4 GiB room。缓存分配走 `gpu.DeviceBuffer.alloc`，超过 0.4 GiB 的部分会进入 12.1 GiB reserve。
- 0.5 GiB/rank 约挤占 0.1 GiB/rank reserve；0.4 GiB/rank 可基本落在 room 内。pair 总 GTT 约 0.8–1.0 GiB。
- 按实测 6.375 MiB/state/rank：0.4 GiB/rank 可存约 **64** 个 state/rank，0.5 GiB 约 80 个，1 GiB 约 160 个。长对话每轮新增一个 history 边界 state（约 6.4 MiB），最新 state 命中即可让下一轮跳过全部历史；LRU 淘汰旧 state 不影响最新 state。
- HIP 路径没有 FlashNext 的 `CacheOverCap` 拒绝逻辑；预算过大只会持续挤占 reserve，因此不建议首期超过 0.5 GiB/rank。

---

## 3. 预期收益与本案例映射

- 当前 320k 对话每轮冷 prefill 约 300s（`ended ... prompt=320693 after=300.x s`），每次重试从 0 重算（`from 0: no kept state`）。
- 开启基础 prompt cache 后：
  - 首次请求仍冷读（约 300s；无磁盘层时重启后缓存为空）；
  - 后续每轮从上一轮 history 边界恢复，只读上一条回复+新消息等少量后缀（通常几千 token，秒级），不再每轮 5 分钟；
  - Claude Code 重试同一 prompt 也会命中；同一目录、同 system/tools 的新会话可复用共享前缀；
  - `REPLY_STATES=0` 时每轮仍需重读上一条回复（通常远小于整个历史），换取精确性。
- 上游 `docs/RESULTS.md`：启用 prompt cache 后冷读占 pair 时间 **47% → 6–7%**；共享 pair 的请求解码中位数 **21.2/23.5 → 27.3/27.6 tok/s**。
- 上游 `docs/api.md`：未命中冷读约 1,100–1,250 tok/s；131K 会话冷读 108s（Ryzen AI Halo pair）；命中后只读变化后缀。

---

## 4. 启用方案与实施进度（2026-12-23 首期 + 二期均已完成）

| 阶段 | 状态 | 实际配置 | 验证结果 |
|---|---|---|---|
| 首期：内存 prompt cache | **已完成** | `PROMPT_CACHE_GIB=0.4`（非原计划的 0.5） | 9k 多轮 `cached_tokens=8192`；Claude Code 恢复会话 `cached=323584`（见 §4.1a / §2） |
| 二期：sf-disk 磁盘层 | **已完成** | `PROMPT_DISK_GIB=32`、`PROMPT_DISK_QUEUE_MIB=256` | 写盘 1 state/4 blocks/13,976,120 B；重载后 `prompt_disk_hits_total=1`、`cached_tokens=8192`（见 §4.2a） |
| 端到端 Claude Code | **已验证** | 30 分钟看门狗 + 450k 自动压缩 | 首轮 323,715 tokens 冷读 325s 成功；次轮 `cached=323584`；无重试/超时 |
| 后续 | 观察中 | 保持 `REPLY_STATES` 关 | 观察 `evicted/refused/failed`、磁盘占用与 450k 压缩触发行为 |

### 4.1 首期：内存层（已实施）

> 以下为已执行步骤（实际采用 `PROMPT_CACHE_GIB=0.4`，结果见 §4.1a）；原计划中的 0.5 仅作为后续调参备选。

1. 备份 B/C 两站 `/etc/strixfold/pair-1214.conf`。
2. 两站同步设置：`PROMPT_CACHE_GIB=0.4`；保持 `REPLY_STATES=` 空、`PROMPT_DISK_GIB=0`（首期时）。
3. conf 变更会改变 `conf_sha256`，需同步更新 [cluster_const.py](../../ops/cluster_const.py) 的 `STRIXFOLD_MODELS.conf_sha256`，以及 Runbook/TRACKER 记录。
4. 空闲窗口重载：`cluster.py unload --alias deepseek-v4-flash-1214` → `load`（约 40s，缓存初始为空）。
5. 验收：
   - `/health`、`/metrics` 出现 `prompt_cache_*` 与 `prompt_tokens_cached_total`；
   - 两轮同前缀请求：第一轮 `cached=0`，第二轮 `cached_tokens` 为 2048 倍数且 >0，`done ... cached=...` 非零，延迟显著下降；
   - 观察 A/B `GTT` 与 `MemAvailable` 变化约 0.5 GiB/rank；检查 `evicted/refused/failed`；
   - 跑 `e2e`、`flow verify`、`rpc_check --only strixfold,gates,...`；建议做一次小规模冷/热前缀回复一致性对比。
6. 调参/回滚：命中不足可升至 1 GiB/rank（先确认余量）；回滚设 `PROMPT_CACHE_GIB=0`、恢复 conf sha pin、重载。

### 4.1a 首期实施结果（2026-12-23 已完成）

- B/C `pair-1214.conf` 已设 `PROMPT_CACHE_GIB=0.4`（备份 `.bak-20261223`），新 sha256 `88948f651d7db1e589ef6530746fa2442e96476c7d0b249b949323ddeb49e4cd`，pin 已同步。
- 重载 run `20261223T051439Z`（config `88948f651d7d`）：`/v1/chat/completions` 冷 9,110 tokens `cached=0` → 第二轮 9,120 **`cached_tokens=8192`** → 第三轮 9,131 **`cached_tokens=8192`**；`/v1/messages` 同前缀 `cache_read_input_tokens=8192`。
- `/metrics`：hits 3 / misses 5 / kept 2 / evicted 0 / refused 0 / cached_tokens 32768；`memory.active` 112,024,532,692（+13.4 MB）；C/B MemAvailable 12/15 GiB、GTT 112.83/111.92 GB；`versions`、`rpc_check`、`flow verify` 均通过（stations 既有黄灯；e2e A 离线为预期，A 已退出 pair）。
- 详细记录与回滚见 [Runbook §2.6](../2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md#26-2026-12-23-prompt-cache-首期启用prompt_cache_gib04)。

### 4.2 二期：sf-disk 磁盘层（2026-12-23 已启用）

- `PROMPT_DISK_GIB=32`（每 node，pair 预算 64 GiB）；`PROMPT_DISK_QUEUE_MIB=256`；`PROMPT_DISK_FLOOR_GIB=16`；`PROMPT_DISK_MIN_TOKENS=8192`；`PROMPT_DISK_RATE_MIB=1024`；目录 `/var/lib/strixfold/cache/prefix`。
- 作用：重启后读回 kept states（跨重启/长会话复用）；需 `PROMPT_CACHE_GIB>0` 且同一身份（deploy/bundle/kit/settings/conf）。
- 注意：每次配置/部署变更切换 disk namespace，首次冷启动；写入为 idle I/O 限速；增加宿主队列内存与磁盘占用。

### 4.2a 二期实施结果（2026-12-23 已完成）

- B/C `pair-1214.conf`：`PROMPT_DISK_GIB=32`、`PROMPT_DISK_QUEUE_MIB=256`（备份 `.bak-phase1-20261223`），新 sha256 `5353fe295b081610e34f0662fa53386a83571082fb7efd80c2485d9f3c687101`，pin 已同步。
- 重载 run `20261223T051858Z`（config `5353fe295b08`）：sf-disk 两站 open（rank0 ns `31a23866…`、rank1 ns `335689b8…`；`budget_gib=32`、`block_bytes=1,822,720`、`slot_bytes=6,684,672`），目录自动创建（0700）。
- 写入验证：9,113 tokens 冷请求（`cached=0`）→ 保存 1 state / 4 blocks / **13,976,120 B**（约 13.3 MiB/rank；两站各 6 文件、`du=14M`）；日志 `event=save result=written tokens=8192 blocks=4 bytes=6684888 ms=136`（rank1 226ms）。
- 跨重启验证：再次 unload/load → run `20261223T052056Z`；两站 `event=open states=1 blocks=4 mib=13`、`reconcile states=1 dropped=0`；同一请求 **`cached_tokens=8192`**；`event=resume result=hit tokens=8192 bytes=13976120 ms=187 rank0=ok rank1=ok`；metrics `prompt_disk_hits_total=1`、`misses=0`、`prompt_disk_bytes=13976120`。
- 资源/门禁：`memory.active=112,017,848,020`；C/B MemAvailable≈12/16 GiB、GTT 112.83/111.92 GB；`versions` conf `5353fe295b08` == pin；`rpc_check` PASS（stations 既有黄灯）；`flow verify` PASS。详细记录、缓存管理机制（观测/清理/调参）与回滚矩阵见 [Runbook §2.7–§2.8](../2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md#27-2026-12-23-prompt-cache-二期sf-disk-磁盘层启用)。

---

## 5. Claude Code 命中率关键约束（E2/E3）

来自上游 `docs/api.md` 与 Anthropic/Claude Code prompt caching 规则：

- 保持 **system 文本、tools 列表及顺序、thinking/effort 设置** 在整个会话不变；
- 每轮变化的内容（时间、状态、文件列表）放**最新 user message**，不要放 system；
- 不要使用 `tool_choice: "none"`（会丢弃 tools 块导致整段缓存失效；`required` 保留 tools；上游 issue #28）；
- 历史消息尽量原样回传；**少裁切、深裁切**：每轮删一点会导致每轮从裁切点重读；
- `shared_messages` 仅 Chat Completions 生效；Claude Code 经 `/v1/messages` 不传该字段，但同 system 前缀自动共享；
- auto mode 分类器请求的 system/tools 与主线程不同，会形成独立前缀并占用少量 state；LRU 会优先保留最近使用的主对话 state；
- `REPLY_STATES=1` 虽可进一步减少重读上一条回复，但非 bit-exact（命中与否可能改变回复措辞），首期保持关闭；
- 上游 issue #134（1214 长多轮答错旧问题）经作者与第三方验证 **与 prompt cache 无关**（`PROMPT_CACHE_GIB=0 PROMPT_DISK_GIB=0` 仍复现），属模型/模板已知问题，需单独关注。

---

## 6. 开源社区方案对照（E3）

| 方案 | 机制 | 与 StrixFold 的关系/借鉴 |
|---|---|---|
| **StrixFold 原生 prompt cache** | 2048-token 边界 kept states，精确前缀匹配，LRU；sf-disk 磁盘层 | **首选**；已在本引擎内，无需外挂 |
| **vLLM APC** | `enable_prefix_caching=True`，固定 block 哈希链，自动复用前缀；新版有 cache-aware admission | 思想等价；StrixFold 的 `Store`/LRU 即同类能力 |
| **SGLang RadixAttention / HiCache** | radix tree 按 token 序列匹配最长前缀，默认开启；HiCache 扩展到 host/disk/分布式（Mooncake、3FS、NIXL） | sf-disk 类似 HiCache 的磁盘层；分布式层当前不需要 |
| **llama.cpp server prompt cache** | RAM prompt cache（`--cache-ram` 默认 8192 MiB）、`--cache-disk` 持久化、slot 复用 | 本地模型常见做法；StrixFold 的 `PROMPT_CACHE_GIB` / `PROMPT_DISK_GIB` 对应 |
| **LocalAI** | `cache_idle_slots` 等默认开启，任务切换保留 idle slot KV | 单机多槽场景参考 |
| **LMCache / CacheBlend** | KV cache 存储抽象、内容命名、跨请求/RAG 复用 | StrixFold 是自有 HIP TP2 引擎，外挂 LMCache 无法直接接入；可借鉴内容命名/分层存储 |
| **Anthropic / Claude Code prompt caching** | 前缀匹配；稳定 system/tools 顺序；缓存按机器+目录；动态内容放最新消息 | 与 StrixFold `docs/api.md` 的缓存保持规则一致，直接用于提升命中率 |

**社区共识**：本地推理引擎应优先启用原生前缀缓存（内存 + 可选磁盘/分层），而不是在代理层做文本缓存；代理层无法复用 KV，最多做请求规范化/稳定前缀。对 Claude Code + 本地模型，稳定 system/tools/顺序、动态信息放 user message 是命中率关键。

---

## 7. 进度与后续观察项

1. **首期预算**：已采用 `0.4 GiB/rank`（实测约 64 state/rank，运行稳定）；`0.5/1.0 GiB` 留作后续调参，需先看 `prompt_cache_evicted_total` 与命中率。
2. **冷/热一致性对比**：尚未做正式的小规模 A/B 文本一致性对照（当前已验证 `cached_tokens` 与正常回复）；可后续补 8k/32k 前缀对照。
3. **二期 sf-disk**：**已完成**——`PROMPT_DISK_GIB=32`、`QUEUE_MIB=256` 已启用；写盘与重载后磁盘命中已验证；清理/回滚矩阵见 [Runbook §2.8](../2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md#28-prompt-cache-运行管理清理与回滚矩阵2026-12-23)。
4. **`REPLY_STATES`**：保持关闭（非 bit-exact，当前基础缓存已足够）。
5. **上游 issue #134**：长多轮答错旧问题与 cache 无关，持续跟踪模型/模板修复。
6. **450k 自动压缩**：当前 Claude Code 上下文约 326k，尚未触发；后续到阈值时观察压缩请求的缓存命中与耗时。
7. **端到端运行观察**：Claude Code 恢复会话已验证首轮冷读越过 300s、后续 `cached=323584`；持续观察 `evicted/refused/failed` 与磁盘占用（当前 317M / 32 GiB 预算）。

---

## 8. 证据与来源索引

- **站上实测（E1，2026-12-23）**：
  - 启用前基线：B/C `/etc/strixfold/pair-1214.conf`：`PROMPT_CACHE_GIB=0`、`PROMPT_DISK_GIB=0`、`REPLY_STATES` 未设置；当前配置见 §2 当前运行状态与 §4.1a/§4.2a；
  - C `/var/lib/strixfold/serve/latest/rank0.log` 启动行：`model 104.32 GiB; 4 streams ... 0.4 GiB left after a 12.1 GiB reserve`；
  - B/C `/health` `cache=0`、`memory.active=112011163348`；`free -g` C available 12 / B 15；GTT C 112.84 GB / B 111.93 GB。
- **上游代码/文档（E2，`e7495f52161d`）**：
  - `docs/api.md#keeping-the-prompt-cache`、`tools/dsv41-hip/serve.conf`、`docs/DEEPSEEK-1214.md`、`docs/RESULTS.md`；
  - `zig/src/native/hip.zig`（`--prompt-cache-gib` / `prompt_cache_over_cap` / 0.5 GiB 默认）、`zig/src/core/prompt_cache.zig`、`zig/src/families/dsv41/model.zig`（`snapBytes`）、`zig/src/families/dsv41/disk.zig`（sf-disk）；
  - PR #117（REPLY_STATES 非 bit-exact）、PR #13（shared_messages）、PR #87（metrics）、PR #22（图像缓存）、issue #28（tool_choice none）、issue #134（与 cache 无关）。
- **社区/官方（E3）**：
  - [StrixFold docs/api.md — Keeping the prompt cache](https://github.com/Shoestring-dev/StrixFold/blob/e7495f52161dc60f260266602cd776747fdee74e/docs/api.md#keeping-the-prompt-cache)
  - [StrixFold tools/dsv41-hip/serve.conf](https://github.com/Shoestring-dev/StrixFold/blob/e7495f52161dc60f260266602cd776747fdee74e/tools/dsv41-hip/serve.conf)
  - [StrixFold docs/RESULTS.md](https://github.com/Shoestring-dev/StrixFold/blob/e7495f52161dc60f260266602cd776747fdee74e/docs/RESULTS.md)
  - [StrixFold PR #117 — REPLY_STATES](https://github.com/Shoestring-dev/StrixFold/pull/117)
  - [StrixFold issue #134 — long multi-turn recall](https://github.com/Shoestring-dev/StrixFold/issues/134)
  - [StrixFold issue #28 — tool_choice none drops tools](https://github.com/Shoestring-dev/StrixFold/issues/28)
  - [Claude Code Docs — How Claude Code uses prompt caching](https://code.claude.com/docs/en/prompt-caching)
  - [vLLM — Automatic Prefix Caching](https://docs.vllm.ai/en/stable/features/automatic_prefix_caching/)
  - [SGLang — HiCache System Design](https://docs.sglang.io/advanced_features/hicache_design.html)
  - [llama.cpp Disk Prompt Cache guide](https://freakyjolly.com/llama-cpp-disk-cache/)
  - [Claude Code prompt caching lessons](https://claude.dev/blog/lessons-from-building-claude-code-prompt-caching-is-everything/)
