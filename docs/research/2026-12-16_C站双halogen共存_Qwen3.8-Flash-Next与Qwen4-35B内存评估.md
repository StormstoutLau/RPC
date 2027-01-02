---
id: research-c-halogen-coexist-qwen4-2026-12-16
type: research
version: 1.1
status: done（2026-12-16：C 站现状只读实测 + 两档 1M 互斥与降 ctx 共存内存预算；2026-12-17 补充 `free/MemAvailable` 与“常驻工作集余量”双口径说明；未改 C 站配置、未实际加载 Qwen4）
date: 2026-12-16
related: [ADR-0014]
---

# C 站 halogen Qwen3.8-Flash-Next 与 Qwen4-35B-A3B 同站共存内存评估

> **一句话**：C 站当前运行的 `halogen-qwen3.8-flash-next`（1M/4 slots，halogen 0.20.7）已常驻工作集约 100 GiB；**不驱逐现有工作集前提下的可分配余量约 17–20 GiB**（`free` 显示的 `available 90 GiB` 主要是可回收文件页缓存，口径区别见 §1.1）。`qwen4-35b-a3b` 的 1M/4 slots 配方需约 47.5 GiB，因此**当前不能同时稳定拉起/共存**。
>
> **降 ctx 是否可行**：**可以，但仅“把两边 ctx 都设成 262k”不够**（默认 2× KV 池 + bf16 仍约 124 GiB）。需要两边都 `ctx ≤ 262144`、把 `HALOGEN_KV_POOL_POSITIONS` 固定为 1×ctx、Flash-Next 开 `HALOGEN_KV8=1`（int8 KV）并降低 `HALOGEN_MAX_TOK`：这样理论合计约 103–107 GiB，余量约 9–13 GiB，属**偏紧但可行**；都降到 131k 约 98–102 GiB，余量约 14–18 GiB，更稳。
>
> **当前入口限制**：两档共用容器名 `halogen` 与 8080/8731，统一入口 `cluster.py load ... --keep` 也会先删现有 `halogen` 容器并等 8080 释放，因此**现有正式配方与统一入口不支持同站双 halogen**；要共存需新配方（独立容器名/端口）并做受控实测。

---

## 1. 现状实测（E1，2026-12-16 22:48 CST，只读）

### 1.1 C 站系统与容器

| 项 | 读数 |
|---|---|
| 运行容器 | `halogen`（镜像 `0.20.7`，`Up 2 days`），发布 `127.0.0.1:8080->8731`、`127.0.0.1:8731->8731` |
| `/health` | `status=ok`、`model=halogen-qwen3.8-flash-next`、`context=1048576`、`slots=4`、`slot_ctx=1048576`、`kv_pool_positions=1048576`、`kv_cache=int8`、`in_flight=0` |
| 容器启动 env | `HALOGEN_CTX=1048576`、`HALOGEN_KV_SLOTS=4`、`HALOGEN_ROPE_YARN=4`、`HALOGEN_KV8=1`、`HALOGEN_MAX_TOK=16384` |
| `free -g` | total 121 / used 30 / free 0 / buff-cache 91 / available 90 |
| `/proc/meminfo` | `MemTotal 127,395,728 kB` ≈ **121.5 GiB**；`MemFree 808,504 kB` ≈ 0.77 GiB；`MemAvailable 94,999,184–95,022,288 kB` ≈ **90.6 GiB**；`Cached 94,860,284 kB` ≈ 90.5 GiB；Swap 8 GiB（几乎未用） |
| 容器 cgroup `memory.current` | `85,994,885,120 B` ≈ **80.1 GiB**：`anon 2.37 GiB`、`file 77.2 GiB`（`file_mapped 77.16 GiB`、`active_file 62.4 GiB`、`inactive_file 14.3 GiB`）、`kernel 0.50 GiB`、`shmem 0.56 GiB` |
| DRM / GTT | GTT total `125,829,120,000 B` ≈ **117.2 GiB**；GTT used `26,364,538,880 B` ≈ **24.55 GiB**；VRAM total 4 GiB / used 0.46 GiB |
| 磁盘 | `/`（含 `/data`）1.8T，已用 792G，可用 **946G** |

**先分清两种口径（2026-12-17 补充）**：`free -g` 的 `available 90 GiB` 与“还空着多少内存可分配”不是同一个指标，容易误读。

| 口径 | 实测值 | 含义 |
|---|---|---|
| `free` 的 `free` / `/proc/meminfo MemFree` | 0.75–0.77 GiB | 完全未使用、无需回收即可分配的内存 |
| `free` 的 `used` | 30 GiB | `MemTotal - free - buff/cache`；含 **GTT 24.55 GiB**（GPU 驱动 KV/计算缓冲，UMA 上同样从系统内存扣，但 `free` 不单列）+ anon 2.4 GiB + kernel/驱动等 |
| `buff/cache` / `Cached` | 90.4–90.5 GiB | 干净文件页：容器 `file` 77.2 GiB（`file_mapped` 77.16，其中 Flash-Next 权重 62.1 GiB + ngram/其他文件页约 15 GiB；`active_file` 62.4、`inactive_file` 14.3 GiB）+ 宿主其他页缓存约 13 GiB |
| `available` / `MemAvailable` | 90.6 GiB | 内核估算 = `MemFree` + 可回收页缓存；因 `Mlocked` 仅 16 kB、绝大部分 `Cached` 是干净文件页，所以几乎全部 `Cached` 被计为可回收 |

因此 `available 90 GiB` 是**“必要时可驱逐文件页腾出”的天花板**，不是“分配给新模型且不影响 Flash-Next 的余量”。其中约 77 GiB 正在承载 Flash-Next 权重/ngram 热页；真正空闲的 `MemFree` 只有 0.77 GiB；靠回收 active 模型页腾空间会直接造成 Flash-Next 抖动和重读。

**为“再叠加一档模型”做容量规划时，用“已常驻工作集 + 不可回收占用”口径**：

- 按 cgroup `80.1 GiB` + GTT `24.55 GiB` ≈ **104.6 GiB** → 相对 121.5 GiB 剩约 **16.9 GiB**；
- 按 `file_mapped 77.2 GiB` + GTT `24.55 GiB` ≈ 101.7 GiB → 约剩 **19.8 GiB**（不含 anon/kernel）。
- 即：**不驱逐 Flash-Next 现有工作集的前提下，可分配余量约 17–20 GiB**（此前文中简称“余量”）；该口径用于判断 Qwen4 1M（需 47.5 GiB）能否稳定叠加，结论是远远不够。

### 1.2 Qwen4 资产与镜像（均已就位，不是存储/镜像问题）

| 项 | 大小/状态 |
|---|---|
| 资产目录 | `/data/models/hgn/peonist-ai/halogen-qwen4-35b-a3b-ht4`，`du -sh` 38G |
| `qwen4-35b-a3b-ht4.hgn` | 18,395,858,880 B ≈ 17.13 GiB |
| `qwen4-35b-a3b-ht4-ngram.hgn` | 20,480,459,136 B ≈ 19.07 GiB（文件缓存，不常驻） |
| `qwen4-35b-a3b-drafter-v1.hgn` | 55,716,032 B ≈ 0.05 GiB |
| `qwen4-35b-a3b-vision.hgn` | 893,196,800 B ≈ 0.83 GiB |
| 镜像 | `halogen-flash-server:0.23.4`（`2a239d9f167f`，6.8GB）与 `0.20.7`（`773073448dc9`，4.74GB）都在盘上 |
| 端口 | 当前仅 `127.0.0.1:8080`、`127.0.0.1:8731` 在听；无 8741–8743 |

---

## 2. 两模型内存需求（E2/E3 + 换算）

### 2.1 Flash-Next（Qwen3.8-Flash-Next v2 `.hgn`）

据 `spec/model-eval` 与启动日志（`o138-p3-20261024/v2-hgn/startup`）：

| 配方 | 权重 | KV pool | working | 合计 | 备注 |
|---|---|---|---|---|---|
| 1M + YaRN + KV8（当前 C 实跑） | 62.1 GiB | 16.3 GiB（`1,048,576 pos`，int8，约 16.7 KiB/pos） | 8.0 GiB | **86.4 GiB** | `max_tok=16384`；无前缀缓存 |
| 262k stock 默认 | 62.1 GiB | 14.4 GiB（`524,288 pos`，bf16） | 12.5 GiB | **89.0 GiB** | 0.20.x 默认 KV 池 = 2×ctx；`max_tok=32768` |

### 2.2 Qwen4-35B-A3B

据 `spec/model-eval/results-ledger.md`（A 站 0.22.2 实测）：

| 配方 | 权重 | KV pool | working | 合计 | 备注 |
|---|---|---|---|---|---|
| 1M/4 slots | 17.1 GiB | 24.9 GiB（`1,048,576 pos`，bf16，约 25.5 KiB/pos） | 5.7 GiB | **47.5 GiB** | ngram 19.1 GiB 走文件缓存不常驻；`max_tok=16384` |
| 262k/4 slots（估算） | 17.1 GiB | 约 12.4 GiB（若池 `524,288 pos`）；池固定 `262,144 pos` 约 6.2 GiB | 5.7 GiB | 约 **29–35 GiB** | 按 KV 随 positions 线性缩放推导，未在 262k 直接测内存 |

> 两档 KV 数据类型不同：Flash-Next 1M 用 `HALOGEN_KV8=1`（int8，16,712 B/pos）；stock 262k 是 bf16（约 28.8 KiB/pos）；Qwen4 是 bf16（约 25.5 KiB/pos）。
>
> 0.20.x 的 `HALOGEN_CTX` 是单请求上限，`HALOGEN_KV_POOL_POSITIONS` 才是内存旋钮，默认由 1×ctx 变为 2×ctx；不显式 pin 会多占一倍池再被自动下调（详见 `docs/2026-11-23_主控隧道端口落档与halogen上游升级评估.md`）。

---

## 3. 不同 ctx 组合的预算（总量 121.5 GiB）

假设：给宿主/驱动/系统预留约 5 GiB；working 用上表值或区间（Flash 降 `max_tok` 后约 8–12 GiB）；Qwen4 262k/131k 的 KV 为线性外推（标注估算）。余量 = 121.5 − 5 − 合计。

**口径提醒**：本节直接用“常驻工作集（权重 + KV + working）合计”与 121.5 GiB 比较，不把可回收文件页缓存当作免费余量（见 §1.1 双口径）。若只看 `MemAvailable 90.6 GiB`，会误以为 Qwen4 1M（47.5 GiB）能直接装下；但那样必须驱逐约 35 GiB 的 Flash-Next 权重热页，导致其推理反复缺页读盘、性能崩塌，且 ngram 页缓存进一步竞争；因此 1M + 1M 的“超过 121.5 GiB”判定仍然成立。

| 组合 | 合计估算 | 余量估算 | 判断 |
|---|---:|---:|---|
| 现状：Flash 1M + Qwen4 1M | 86.4 + 47.5 = **133.9 GiB** | 约 **-17.4 GiB** | 不行 |
| 两边 262k，默认 2× 池（`524,288`） | 89.0 + 35.2 ≈ **124.2 GiB** | 约 **-7.7 GiB** | 仍不够 |
| 两边 262k，池固定 `262,144`，Flash 开 KV8 int8 | 74–78 + 29.0 ≈ **103–107 GiB** | 约 **+9.5–13.5 GiB** | 理论可行，偏紧 |
| 两边 131k，池固定 `131,072`，Flash 开 KV8 int8 | 72–76 + 25.9 ≈ **98–102 GiB** | 约 **+14.5–18.5 GiB** | 更稳 |
| Flash 1M + Qwen4 262k（池 `262,144`） | 86.4 + 29.0 ≈ **115.4 GiB** | 约 **+1.1 GiB** | 几乎无余量，不可靠 |
| Flash 262k（池 `262,144`） + Qwen4 1M | 74–78 + 47.5 ≈ **121.5–125.5 GiB** | 约 **-5 到 -9 GiB** | 不行 |

**结论**：限 ctx 后要共存，必须同时满足：

1. **两侧 `ctx ≤ 262144`**（再稳一些用 131k）；
2. **显式 pin `HALOGEN_KV_POOL_POSITIONS` ≈ ctx**（不要用 2× 默认池）；
3. **Flash-Next 设 `HALOGEN_KV8=1`（int8 KV）**，并降低 `HALOGEN_MAX_TOK`（建议 8192–16384）；
4. 留出 8–10 GiB 以上余量，不使用 8 GiB swap 撑内存；
5. 降低 `HALOGEN_KV_SLOTS`（如 1–2）可减小 working 与并发争抢，但**槽数本身不减少 KV 池 bytes**（4 槽共享同一位置池，见 `docs/research/2026-11-12_halogen多并发_第二容器可行性实测.md`）。

---

## 4. 除内存外的互斥与风险

1. **同名容器与同端口**：`CONTAINER_MODELS` 中 `qwen3.8-flash-next` 与 `qwen4-35b-a3b` 的 `name` 都是 `halogen`，发布端口都是 `127.0.0.1:8080:8731` + `127.0.0.1:8731:8731`。第二个容器无法用同名/同端口启动。
2. **统一入口会先回收现有容器**：`_load_container_model` 的 `[1/4]` 步调用 `reclaim_and_unload(station, alias if keep else None)`；由于 `qwen4-35b-a3b` 属于 `CONTAINER_MODELS`，`_reclaim_containers` 不会跳过，而是执行 `_container_cleanup_cmd()`（`docker rm -f halogen` 并轮询 8080 释放）。因此 `cluster.py load qwen4-35b-a3b-c --keep` 也会把现有 Flash-Next 停掉，**不是共存**。
3. **GPU 设备与 UMA 争抢**：两者都需要 `/dev/kfd`、`/dev/dri`、`--ipc host`、`ulimit memlock=-1:-1`；gfx1151 无 MIG/分区能力。即使内存勉强装下，两个引擎同时推理会抢同一 UMA 带宽与 GPU 计算，违背“同站不叠并发”的既有纪律（同站并发会明显拖慢彼此）。
4. **ngram 文件缓存竞争**：Flash-Next ngram 47.68 GiB + Qwen4 ngram 19.07 GiB ≈ 66.75 GiB，剩余 10–18 GiB 页缓存不可能同时容纳，双方会互相驱逐，Flash-Next 的 ngram/prompt 缓存加速明显退化；文件页可回收，通常不直接 OOM，但性能不稳定。
5. **启动期连续性风险**：KV 池需要连续 2 MiB 块；余量偏紧时可能出现池自动下调（`LOWERING THE POOL`）或启动失败。

---

## 5. 若要实现共存：需要改什么

当前不建议直接上；若确需长期共存，必须按新配方推进：

1. **新增两个 coexist 专用别名/配方**（不改现有 1M 正式配方）：不同容器名（如 `halogen-flash`、`halogen-qwen4`）、不同发布端口（如 Flash-Next 保留 8080/8731，Qwen4 用 8742/8082 或 8742/8743），并同步 `inventory/ports.yaml`（含 `derive_view` 重渲染）与相关门禁。
2. **显式内存参数**：例如两边 `HALOGEN_CTX=262144`、`HALOGEN_KV_POOL_POSITIONS=262144`（或更低 131k）；Flash-Next 追加 `HALOGEN_KV8=1`、两边 `HALOGEN_MAX_TOK=8192/16384`；Qwen4 降低 `HALOGEN_KV_SLOTS`。
3. **受控实测与回滚**：备份现有容器配置/镜像引用；按先 Flash 后 Qwen4 启动，读启动日志确认无 `LOWERING THE POOL`，记录 `free -g`、cgroup、GTT、`/health`、单请求与并发冒烟；不达标立即停掉一个并回退到单容器正式配方（`cluster.py load qwen3.8-flash-next-1m-c`）。
4. **管理语义**：`cluster.py` 的容器回收/stations/engine 门禁目前假设单站一个 `halogen` 容器，需明确多容器同站的校验与状态展示（属后续改动，不在本次只读评估范围）。

**正常使用建议**：维持同站互斥——要跑 Qwen4 就 `cluster.py unload` 现有容器再 `load qwen4-35b-a3b-c`；要跑 Flash-Next 1M 再切回 `load qwen3.8-flash-next-1m-c`。磁盘（946G 可用）、镜像（0.23.4 已在盘）与资产（38G）均已就绪，切换不涉及下载。

---

## 6. 未实测 / 待确认（如实）

1. Qwen4 在 262k / 131k 下的真实内存未直接实测（本文按 1M 实测的 KV 线性缩放估算）。
2. Flash-Next 在 262k/131k + int8 + 低 `max_tok` 下的 working memory 未直接实测（本文用 8–12 GiB 区间）。
3. 两容器同时挂载 `/dev/kfd`、`/dev/dri` 时的 HIP 多进程共存行为未在本集群实测。
4. `HALOGEN_CTX` 的最小允许值、降低 ctx 时是否需同时设置 `HALOGEN_ROPE_YARN`/`HALOGEN_KV_POOL_POSITIONS` 的下限约束未逐一实测。
5. 本次评估为只读探测，未改 C 站任何配置、未停止现有 Flash-Next 容器、未加载 Qwen4。

---

## 7. 关联文档与真值

- 配方/入口： [cluster_const.py](../../ops/cluster_const.py)（`CONTAINER_MODELS`）· [cluster_runtime.py](../../ops/cluster_runtime.py)（`_load_container_model` / `_reclaim_containers` / `_container_cleanup_cmd`）· [inventory/models.yaml](../../inventory/models.yaml) · [inventory/ports.yaml](../../inventory/ports.yaml) · [ADR-0014](../../adr/ADR-0014-halogen引擎引入与容器写动作扩权.md)
- 内存实测台账： [results-ledger.md](../../spec/model-eval/results-ledger.md)（Qwen4 1M 权重+KV+working=47.5 GiB）· [MODEL-SOURCING-2026-09.md](../../spec/model-eval/MODEL-SOURCING-2026-09.md) 附录 J · [v2-hgn/results-v2.md](../../spec/rpc-optimization/o138-p3-20261024/v2-hgn/results-v2.md)（Flash-Next 1M KV8 16.3 GiB / 262k 14.4 GiB）· 启动日志同目录 `yarn_startup.log` / `nogguf_startup.log`
- 现状与相关分析： [2026-11-23_主控隧道端口落档与halogen上游升级评估.md](../2026-11-23_主控隧道端口落档与halogen上游升级评估.md)（0.20.x KV 池 2×CTX 语义）· [2026-11-12_halogen多并发_第二容器可行性实测.md](./2026-11-12_halogen多并发_第二容器可行性实测.md)（多槽共享同一位置池）· [2026-12-14_三站内核与系统版本升级评估.md](../2026-12-14_三站内核与系统版本升级评估.md)（C 站 Qwen4 冒烟已通过）· [2026-12-16_主控会话跨站异构调用与D6-D7扇出机制分析.md](./2026-12-16_主控会话跨站异构调用与D6-D7扇出机制分析.md) · [三机推理集群使用手册](../三机推理集群使用手册.md)
