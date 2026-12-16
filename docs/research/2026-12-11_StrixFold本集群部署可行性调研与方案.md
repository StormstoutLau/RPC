# StrixFold 在本集群的部署可行性调研与方案

---

id: research-strixfold-2026-12-11
type: research
version: 1.43
status: done（E1 三站只读取证 + E2 上游文档直读；2026-12-14 A 的 ROCm 10 已由手工树转为 **apt 包管理**（46 包、dpkg -V 0 差异），A+B 列为并列首选；**T1 已在 B 站跑通并跑到数值契约**：kit 280/280、构建 rc=0、GPU 10/11（设备时钟断言）、`tri` 套件 1009 PASS / 0 FAIL；`t_hipgate` 归因为测试 harness 自始写错几何（已用上游 1108 提交历史核实），补丁端到端验证 0 FAIL / 14 PASS，**已向上游提交 PR #100**；**T2 的 385.5 GiB 资产已于 2026-12-15 在 B 站下完并全量校验**（68/68 文件、`413,892,121,485 B` 逐字节相等、sha256 48/48 成功 0 失败）；内存准入按源码公式 + B 站实测代入，三道 fail-closed 闸余量 **12.1 / 10.4 / 15.6 GiB**，单站单 rank 不会 OOM（§5.4.6）；未上 C 站）
date: 2026-12-11
related: [ADR-0004, ADR-0014]

---

> **一句话**：`Shoestring-dev/StrixFold` 让 **DeepSeek-V4.1-Flash-1017 在两台 Strix Halo 上以 EXL3 2.9 bpw + Engram 双机 TP2 跑满**，且**不要自定义 USB4 驱动、不要 `thunderbolt_stream`、不要 7.3-rc5 内核**——只走 stock `thunderbolt_net` TCP。本集群 B/C 两站的 GPU 栈（ROCm core-10.0 / HIP 7.15）与它的实测基线同档，**技术上 T2（双机首答 + 基准）可做**；真正卡住的是 **414 GB 资产 + 6.17 内核未验证 + 每对只有一根 10 Gb/s USB4 线**。**不建议替换现役 halogen**，建议按「维护窗影子评估」推进。
>
> **证据分级**：E1 = 本集群只读 SSH / sysfs / 网络实测；E2 = 上游 README/docs 直读；E3 = issue / 社区结果。**首轮零变更**：未 clone 到站上、未装包、未下载权重、未停服务、未改 `cluster.py`。**例外（均可回滚）**：2026-12-14 T1 工具链三件套装到 A/B（§3.3.1，不动系统 `python3`）；2026-12-15 T1 在 **B 站**落源码/kit/构建产物（全在 `~/tfp` 下，约 10 MB 源码 + 428 MB Triton 轮子 + 5.7 MB kit，§5.4.1）。**仍未下载权重、未停 halogen、未改仓库脚本**。
>
> **边界**：本文只做**可行性 + 方案**；是否引入属决策，另立 ADR（ADR-0004 唯一管理面）。同模型同硬件的另一条路线见 [strix-halo-engine-lab 调研](./2026-12-11_strix-halo-engine-lab本集群部署可行性调研.md)。

## 0. 结论前置

1. **定位清楚**：StrixFold 不是通用推理引擎，而是 **TensorFold 的 Strix Halo HIP 分支**（经 bertholomus 的 DeepSeek fork），只做一件事——把 **DeepSeek-V4.1-Flash-1017** 以 TP2 切到两台 128 GB Strix Halo 上，走 **plain USB4 TCP**。Apache-2.0，C++/HIP 内核 + **Zig** 主体。
2. **硬门槛与 strix-halo-engine-lab 完全不同**：它**不依赖** `thunderbolt_stream`、**不依赖**自定义 DKMS 驱动、**不要求** 7.3-rc5 内核。本集群 6.17 上「没有 stream 驱动」这条阻断**在这里不成立**。
3. **成对选 B + C**：两站原生 **ROCm core-10.0 / HIP 7.15.26333 / clang 23**，与上游实测的 `10.0.0-4 (HIP 7.15, clang 23)` 同档。**A 站已于 2026-12-14 并列安装同名 10.0（sha256 与 B 一致，m27 实测通过）**，现已具备 rank 条件；但推荐组合仍是 B+C（零系统改动、磁盘更大），A 只作备选。B/C 之间直连 USB4（`10.10.11.1 ↔ 10.10.11.3`），可复用为数据面。
4. **内存够，且不会 OOM**：上游每 rank **98.1 GiB 权重（GTT 实测 98.8 GiB）+ 2.5–2.8 GiB KV**；本集群 GTT **117.2 GiB**、MemAvailable **121.1 GiB** ⇒ **不必改 `amdgpu.gttsize`/`ttm.pages_limit`，不必重启**。引擎有 **fail-closed 内存准入**（不够就拒绝启动，不是跑崩），B 站代入后三道闸余量 **12.1 / 10.4 / 15.6 GiB**（§5.4.6）。代价是比上游 124 GiB 少 6.8 GiB 余量。
5. **磁盘够但紧**：每站需 checkpoint 211 GB + Engram 203 GB + 本 rank 输入包 106 GB ≈ **520 GB**，node1 峰值 **≈660 GB**。实测可用：**B 977 G / C 834 G / A 940 G**（A 于 2026-12-14 清空 181 G rpccache；三站 `/data` 与 `/` 同一文件系统）。
6. **网络：主损失是「单缆」，不是「Gen2」**。上游固定两台、两台之间两根线（明确「三台及以上不支持」）；本集群是三机环，每站 2 个 USB4 口全部占满（每域恰好 1 个 `usb4_port2`，`link=usb4`，**无空口**），**要凑 B↔C 双线必须把 A 踢出 USB4 网**（§3.2.1）。速率：**A-B 已跑 Gen3 40G（20.0 Gb/s/lane ×2），A-C/B-C 仍 Gen2 20G**；三根线同品牌同型号 ⇒ **线材排除**；A、B 两口均 40G、**C 的 USB4 口只到 20G 级（规格仅标 DP1.4）⇒ 瓶颈在 C**；**但三对 TCP 都在 9.1–9.3 Gb/s**（Gen3 9.27 / Gen2 9.11）⇒ **H2H 未开才是上限**（`FchHNusb4H2HEnhanceEnable` / SMU `0x2C`），不是线材、也不是链路速率。开启只值 **+1~2% decode / +6% prefill**；**单缆本身值 −6~7% / −14~16%**（丢的是第二个 proxy 线程与条带，不是带宽）。
7. **源码可取，但 GitHub 在本环境不可达**：三站与主控 `git ls-remote https://github.com/...` 全部 reset/timeout；`gh-proxy.com` 可正常 `git ls-remote`（`main = 89dd6b71`）。**部署必须走代理或离线包**。
8. **资产是时间大头，但已落地**：HF 直连 reset，`hf-mirror.com` 可用；单流 6.4 MB/s ⇒ 414 GB 约 18 h。**2026-12-15 改用 aria2c 8 连接后实际聚合 24–26 MB/s，385.5 GiB 一次下完并全量校验通过**（68/68 文件、`413,892,121,485 B` 逐字节相等、sha256 48/48、0 失败，§5.4.5）。shard 47 实测 `101,535,150,936 B`，与 203 GB 口径一致。
9. **工具链三件套已在 A/B 就位（T1 子项完成）**：`zig 0.17.0`（`/opt/zig-0.17.0-py/ziglang/zig`，`/usr/local/bin/zig` 软链）、`ninja 1.11.1`、`Python 3.13.18`（deadsnakes PPA，`python3.13 -m venv` 实测可用）。**C 尚未装**（T1 推荐对 B+C 做，C 待补同一组）。取证要点：`ziglang.org` 虽 200 但**限速 ~8 KB/s**，国内镜像 404/403，aria2c 多线程两次 sha256 不符且 `xz -t` 报压缩损坏 ⇒ 最终改走 **PyPI 清华镜像 `pip download ziglang==0.17.0`**（101 MB / 5.7 s / 28 MB/s）。详见 §3.3。
10. **HIP 7 未注册进 loader**：`ldconfig -p` 只有 `libamdhip64.so.5`，而 `core-10.0` 下有 `libamdhip64.so.7.15.26333`，`/opt/rocm/lib` 未登记。上游明确警告此状态会让程序报 `DriverUnavailable`（`rocminfo` 仍正常）⇒ 用 `LD_LIBRARY_PATH` 即可绕开，**不需要改系统**。
11. **内核 6.17 属未验证区，但连续 3 次加载均未 wedge**：上游只在 **7.2.7（Debian rex）** 与 **7.3.0（stock Ubuntu 26.10）** 上跑通；**stock 内核出现过 load wedge**（SVM restore livelock，需 staggered start + 冷却 150 s）。**2026-12-15 B 站连续 3 次单机加载全部干净**（每次 GTT 峰值 99 GiB、停后归零、换出 0、内核无 SVM/reset，§5.4.7）⇒ 6.17 上的 wedge 风险显著下降，但双机首答仍未做。
12. **与生产互斥但可共存**：服务端默认 `127.0.0.1:18080`（`serve.conf`），**三站 18080 空闲**、8080/8731 归 halogen；但运行时每站吃 **≈98.8 GiB GTT** ⇒ **halogen 大模型无法同时驻留**（当前**三站 halogen 均 `inactive`、无 RPC worker 监听**，窗口本身是空闲的）。GPU 锁 `/var/tmp/halo-gpu.lock` 归它自己用，不冲突。
13. **接口面比预期好**：除 OpenAI `chat/completions`、`responses` 外，**提供 Anthropic `/v1/messages` 与 `count_tokens`**（`x-api-key`），Claude Code 类客户端可直连；另有 `/tokenize`、`/detokenize`、`/metrics`。
14. **结论（2026-12-15 更新：T2 已在 A-B 单缆上通过）**：C 的 USB4 只到 Gen2 且其 1017 资产已删 ⇒ **C 不再作为双机候选**，目标对 **A（node0）+ B（node1）**，先单缆、再双缆，性能达标后把 C 摘出 USB4 环（§5.4.8，§5.6 的 B+C 推荐作废）。**T1 已实做**；**T2 已通过**——两 rank 同 commit、`loaded_s=45.6 s`、`/health` ok、探针命中 `Paris`，首轮 code **64.27 tok/s** / prefill **940 tok/s**（1818 tok，TTFT 1.93 s）。**T3**：decode 达标（≥60），prefill 略低于 1,000 目标，待 quiet window 与多 stream。**不建议替换 halogen**。

---

## 1. 调研范围与方法

- **对象**：`Shoestring-dev/StrixFold`（Apache-2.0，Zig + HIP），及其上游 `ashhart/TensorFold`、`bertholomus/TensorFold`。
- **问题**：本集群能否部署；需要哪些前置；性能预期；与现役 halogen / llama.cpp RPC 及 strix-halo-engine-lab 的关系。
- **方法**：
  - E1：三站只读 SSH（`uname` / `free` / `df` / `rocminfo` / `hipconfig` / `ldconfig` / `ip -br addr` / `rx_speed` / `ss` / `ufw` / 站间 ssh），以及**站上到下载源的可达性与吞吐实测**。
  - E2：README / `docs/GETTING-STARTED.md` / `docs/HARDWARE.md` / `docs/TUNING.md` / `docs/RESULTS.md` / `docs/api.md` / `tools/dsv41-hip/BUILD_AND_RUN.md` / `tools/dsv41-hip/tri/README.md` / `docs/FRAMEWORK-DESKTOP.md` 直读。
  - E3：GitHub 仓库元数据（stars/forks/issues/releases/tags）、社区结果页。
- **约束**：**不动生产**。未 clone、未装包、未下载权重、未停 halogen、未改内核参数与 `cluster.py`。

---

## 2. 上游画像（E2 / E3）

| 维度 | 事实 | 级别 |
|---|---|---|
| 仓库 | `Shoestring-dev/StrixFold`，Apache-2.0，主语言 **Zig** | E2 |
| 血缘 | `ashhart/TensorFold` → `bertholomus/TensorFold`（DeepSeek fork）→ 加 HIP 后端 + gfx1151 内核 + 双机 TP2 | E2 |
| 创建 / 最后推送 | 2026-10-28 / **2026-11-26**；`main = 89dd6b71` | E1/E2 |
| 社区规模 | 114 stars / 17 forks / **29 open issues**；Discord + X | E3 |
| 发布 | **Releases 0**；tags 仅 `setup-2026-11-25`；只有 `RELEASE-NOTES-1.0.0.md`（文档形态） | E1 |
| 模型 | **DeepSeek-V4.1-Flash-1017**，EXL3 **2.9 bpw**（211 GB）+ Engram shards 47/48（203 GB） | E2 |
| 量化来源 | `LibertAIDAI/DeepSeek-V4.1-Flash-1017-EXL3-2.9bpw` @ `c178a012`（HF，MIT）；Engram @ `1bae0e10` | E2 |
| 实测吞吐 | one chat **52.84** tok/s；prefill **1,543**（11.6k prompt）/ 1,413.8（3k）；8 chats **107.96**；drafting off ≈32 | E2 |
| 质量口径 | MMLU-Pro **84.8%**、HumanEval+ **92%**；`gates.json` 存 logits 哈希 + decode 收据 | E2 |
| 上下文 | 16K → **1M**；1M 首读 948–962 s，命中缓存 2.3–3.9 s | E2 |
| 每 rank 内存 | **98.1 GiB 权重（GTT 98.8 GiB 实测）+ 2.5–2.8 GiB KV**；保留 ≥8 GiB MemAvailable | E2 |
| 磁盘需求 | node1 ≈**660 GB**、node0 ≈**550 GB**；inputs 读 ≈1 TB、写 212 GB；校验 15 min/box | E2 |
| 链路 | **两根** USB4（`thunderbolt0/1`），`10.40.0.1/2` + `10.40.1.1/2`，**MTU 1500** | E2 |
| 实测栈 | Debian 13 rex / **kernel 7.2.7** / ROCm **10.0.0-4**（HIP 7.15）/ Zig **0.17.0** / Python **3.13** | E2 |
| 已验证变体 | Ubuntu 26.10 stock **7.3.0** + ROCm 10.1；Fedora 44/45 + Podman + ROCm 10.1 | E2 |
| 接口 | OpenAI chat/completions、completions、responses；**Anthropic `/v1/messages`**、`count_tokens`；tokenize/metrics | E2 |
| 端口 | `serve.conf` 默认 `127.0.0.1:18080`；`api.md` 的 native 默认 8080（可配） | E2 |
| 已知缺陷 | 请求恰好填满 context → 500；对端挂后 rank0 仍 500 而 `/health` 仍 ok；图像需 `MODALITIES=text_image` | E2 |

> **社区结果（E3）**：`docs/COMMUNITY-RESULTS.md` 收录 5 组第三方（Ryzen AI Halo / Bosgame M5 / Framework+MS-S1 / 2×Framework / GMKtec EVO-X2），**70.7–74.5 code / 40.5–42.4 prose / 1,222–1,381 prefill**；issue #83 单线 62.64 vs 双线 63.78 code（**−1.8%**）；issue #8 100GbE TCP 60.4→62.9。**说明：同模型同硬件在别人机器上已被多次复现**。

---

## 3. 本集群取证（E1）

### 3.1 三站基线与本方案取用

| 项 | A `scott-lau-NEX` | B `scott-lau-GTR-Pro` | C `seaviv` |
|---|---|---|---|
| 内核 | 6.17.0-40-generic | 6.17.0-23-generic | 6.17.0-23-generic |
| CPU 线程 | 32 | 32 | 32 |
| RAM / GTT | 124 GiB / 117.2 GiB | 124 GiB / 117.2 GiB | 121 GiB / 117.2 GiB |
| ROCm | **7.2.4（默认）+ core-10.0（并列，10.0.0 / HIP 7.15）** | **core-10.0 / HIP 7.15.26333（默认 7.2.4）** | **core-10.0 / HIP 7.15.26333（默认 7.2.4）** |
| Python | 3.12.3（**2026-12-14 并列 3.13.18**） | 3.12.3（**2026-12-14 并列 3.13.18**） | 3.12.3 |
| `/` 可用（`/data` 同 fs） | **940 G** | **977 G** | **834 G** |
| 角色（本方案） | 备选（已具备 rank 条件，默认不参与） | **node1 / rank1 / 构建机** | **node0 / rank0 / 服务端** |

> 选择依据：上游基线就是 HIP 7.15；B/C 原生满足。A 的 10.0 是 2026-12-14 手工并列安装（校验一致、m27 实测通过），但它是现役 RPC worker、且推荐组合无需它 ⇒ **保持 B+C**，A 只作故障备选。

### 3.2 USB4 链路

> **2026-12-14 13:45 已在 B 站对调 A-B / B-C 两根线的插口，三角环恢复**（详见 §3.2.4）。下表为最新实测。

| 链路 | 接口与地址（两端） | 线数 | `rx_speed` | lanes | TCP 实测 |
|---|---|---|---|---|---|
| **A↔B** | A `thunderbolt1 10.10.10.1` ↔ B `thunderbolt0 10.10.10.2` | 1 | **20.0 Gb/s（Gen3 40G）** | 2/2 | **9.27 Gb/s** |
| A↔C | A `thunderbolt0 10.10.12.1` ↔ C `thunderbolt1 10.10.12.3` | 1 | 10.0 Gb/s（Gen2 20G） | 2/2 | 未测（同型 Gen2） |
| **B↔C** | B `thunderbolt1 10.10.11.1` ↔ C `thunderbolt0 10.10.11.3` | 1 | 10.0 Gb/s（Gen2 20G） | 2/2 | **9.11 Gb/s** |

- **口径**：`rx_speed` 是**每通道**速率；`10.0×2 = Gen2 20G`、`20.0×2 = Gen3 40G`。三对链路**并非同速**：只有 A-B 段跑到 Gen3。
- **决定性事实：链路提速不涨吞吐**。A-B 是 Gen3 40G，TCP **9.27 Gb/s**；B-C 是 Gen2 20G，TCP **9.11 Gb/s**——**几乎一样**。⇒ 瓶颈是 **H2H 未开**（`FchHNusb4H2HEnhanceEnable` / SMU `0x2C`），不是线材、也不是链路速率。上游同口径：H2H 关闭单流 8.8 Gb/s，开启后 30.2 Gb/s。
- **A-B 之前的"零检测"根因是 B 的 `c8:00.5` 端口**：同一根线、同一台机器，换到 `c8:00.6` 立刻建链并协商到 Gen3。⇒ 该口要么只支持 Gen2，要么连接器/retimer 有缺陷；**与线材无关**。
- `10.40.0.0/24` 未被占用（`ip route` 无 10.40 项）⇒ 可直接按上游地址规划；`MTU` 必须保持 1500。
- 这条线**同时承载现役 llama.cpp RPC ring**（B `10.10.11.1`、C `10.10.11.3`）⇒ 测试窗口内必须停 RPC。**当前三站 halogen 均 `inactive`、无 50052 监听**，窗口本身是空闲的。

### 3.2.1 拓扑：三机环 vs 上游「双机两线」

**上游**：固定**两台**、两台之间**两根线**，`serve.conf` 里两条链路分工固定——`thunderbolt0` 走控制与逐 token 数据，`thunderbolt1` 走条带与批量拷贝；`docs/HARDWARE.md` 的 "What doesn't work yet" 明确写 **Three or more boxes: StrixFold splits the model across exactly two**。

**本集群**是**三角形环**，每站两个 USB4 口、全部占满：

| 站 | 口 1（对端） | 口 2（对端） | 空闲口 |
|---|---|---|---|
| A `NEX` | `0-2 / c7:00.5 → C`（10.10.12.1，Gen2） | `1-2 / c7:00.6 → B`（10.10.10.1，**Gen3**） | 0 |
| B `GTR-Pro` | `0-2 / c8:00.5 → C`（10.10.11.1，Gen2） | `1-2 / c8:00.6 → A`（10.10.10.2，**Gen3**） | 0 |
| C `R1 PLUS` | `0-2 / c8:00.5 → A`（10.10.12.3，Gen2） | `1-2 / c8:00.6 → B`（10.10.11.3，Gen2） | 0 |

- 3 站 × 2 口 = **3 条独立链路 = 一个 2-正则图（环）**，所以**每对必然只有 1 根**。这不是配置遗漏，是端口预算决定的。
- **要凑出 B↔C 两根线，只能把 A 的两个口都腾出来**：拔掉 A↔B 与 A↔C ⇒ **A 退出 USB4 网**。A 的 RPC worker 只能落到 LAN（`enp193s0` 实测 **1000 Mb/s**），现役 DS V4-Flash 的 RPC 路径直接失效。
- 其它“补第二根”的办法都不成立：USB4 hub/dock 一般不做 host-to-host XDomain（上游未验证，`docs/HARDWARE.md` 只列直连）；把 LAN 1 GbE 当第二根（`10.40.1.x` 配到 LAN 网卡）理论只有 **0.11 GB/s ≈ USB4 的 1/10**，条带线程会被它拖慢。
- **结论**：本集群部署 StrixFold **只能是单缆**。上游实测：单缆代价（−6~7% decode / −14~16% prefill）来自**少一个 proxy 线程与 16 KiB 条带**，不是带宽；而 **Gen2→Gen3 本身只值 +1~2% decode / +6% prefill**（§3.2.2）。所以本集群的**主损失是「单缆」，不是「Gen2」**。

### 3.2.2 端口现状与「为什么是 20G」——根因不是线材

**端口盘点（E1，`/sys/bus/thunderbolt` + `lspci`）**：每站 2 个 USB4 Host Router（`1022:158d` / `1022:158e`，各带 1 个域），每个域下**恰好 1 个 USB4 端口**（`usb4_port2`，`link=usb4`，即已按 USB4 而非 TB3 回退模式训练）；**两端口全部占用，无空口**。

| 站 | 主板 / BIOS | 域 0（口） | 域 1（口） | 空闲 USB4 口 |
|---|---|---|---|---|
| A `NEX` | TianBei / **1.02** | `0-2` → C（`thunderbolt1 10.10.12.1`） | `1-2` → B（`thunderbolt0 10.10.10.1`） | **0** |
| B `GTR-Pro` | AZW / **GTRPR07**（2026-03-18） | `0-2` → A（`thunderbolt1 10.10.10.2`） | `1-2` → C（`thunderbolt0 10.10.11.1`） | **0** |
| C `R1 PLUS` | Yinghe / **1.09** | `0-2` → A（`thunderbolt1 10.10.12.3`） | `1-2` → B（`thunderbolt0 10.10.11.3`） | **0** |

- **接口名会漂移**：今天的规律是三站一致的 `thunderbolt1 → domain0 → 0-2`、`thunderbolt0 → domain1 → 1-2`；但 [2026-09-15 归档](../../docs/2026-09-15_B站USB4无连接排查与归档.md#L87-L93) 里 B 站是反的。⇒ 配 `10.40.0.x` 前**必须用 `readlink -f /sys/class/net/thunderboltX/device` + `device_name` 反查**，不能按名字下注。
- `ethtool thunderbolt0` 在本内核（6.17）直接 `netlink error: Operation not permitted` ⇒ **测速只能看 `0-2/rx_speed` + `iperf3`**。

**链路速率（E1，2026-12-14 修正）**：A-B 段换到 B 的 `c8:00.6` 后**跑到 `20.0 Gb/s/lane ×2 = Gen3 40G`**；A-C / B-C 仍是 `10.0 Gb/s/lane`（Gen2 20G）。⇒ 之前"A-B 是 40G 认证线仍 20G"的判断要改：**线材是 40G，限制在 B 的 `c8:00.5` 端口**。但 **TCP 三对都在 9.1–9.3 Gb/s**（Gen3 9.27 / Gen2 9.11）⇒ **吞吐与链路速率无关，H2H 未开才是上限**。

- **线材认证无法从 OS 读取**：`/sys/class/typec` 为空（三站 0 项），`thunderbolt_net` 不暴露 e-marker，`dmesg` 无 USB4 线材信息（A 站那批 "Maybe the USB cable is bad" 属 `usb5-port1` 的普通 USB 报错，与 USB4 无关）。且 **H2H 关闭时任何线都训练在 Gen2**，所以**速率也不能反推线材等级**。
- **仓库记录**：[2026-08-28 评估](../../spec/rpc-optimization/USB4-40G链路能力评估.md#L57-L61) 只给了采购建议；[2026-09-15 归档](../../docs/2026-09-15_B站USB4无连接排查与归档.md#L165) 的「换 USB-IF 认证 ≤0.8m 40G 线」仍是**未勾选的遗留项**；`inventory/net.yaml` 只登记 `tb_pci`，**无任何线材字段**。⇒ **除 A-B（用户确认）外，A-C / B-C 无换线记录，按记录推断仍是原线**；这是"无记录"推断，不是实测。

**根因（E2，上游 2026-11 实证）**：AMD 固件有一个 **host-to-host 增强开关**（AMD 代码里的 `FchHNUsb4H2HEnhanceEnable`，通过 SMU 消息 `0x2C` 下发），**默认关闭且 BIOS 菜单里不显示**：

| 状态 | iperf3 单缆 | 双缆合计 | StrixFold 影响 |
|---|---|---|---|
| 关闭（= 本集群现状） | **8.8 Gb/s** | 19 Gb/s | 基线 |
| 开启（Gen3 + H2H） | **30.2 Gb/s** | 51.4 Gb/s | decode +1~2%、prefill +6% |

- 我们的 **8.88 Gb/s 与上游「关闭态 8.8 Gb/s」逐位吻合** ⇒ 三站都停在 H2H 关闭态，与线材是否 40G 无关。
- 上游的开启手段是 **`tools/m5-usb4/` 内核模块**（向两个 USB4 router 各发一次 SMU `0x2C`，再经 ACPI 复位控制器），但**它硬性限制在 Sixunited AXB35-02（Bosgame M5）板**；本集群是 **TianBei NEX / AZW GTR Pro / Yinghe R1 PLUS，三块都不是 AXB35-02**，**不能直接套用**。
- 上游同时警告：**SMU 邮箱写错可把机器挂死**（模块先发测试消息，答错即停）。⇒ **不在生产机上试这个模块**。
- 可行路径只有两条：① 进 BIOS 找 H2H 开关（B 的 BIOS 是 2026-03，较新，可能已带；A 1.02 / C 1.09 未知）；② 接受 Gen2——**因为 Gen2→Gen3 对 StrixFold 只值 1~2% decode / 6% prefill**，不值得为此冒 SMU 风险。

**稳定性（E1，2026-12-11 快照）**：`retimer disconnected` 计数 A **432** / C **303** / B **13**；C 站日志在 2301 s 出现一次 `0-2 host disconnected`（A-C 链路）后重新枚举。B 站 boot 时有一次内核 WARNING（`thunderbolt nhi.c:146 ring_interrupt_active`，RX ring 1 中断重复使能）。三条链路的数据面目前稳定（iperf3 0 重传），但**idle 振荡是已知老问题**（[USB4-40G 评估 §4.2](../../spec/rpc-optimization/USB4-40G链路能力评估.md#L39-L47)），长跑基准前应把"链路不掉"计入 soak 判据。

### 3.2.3 2026-12-14 换线后现场（E1）

> 现场已更换 **B-C、A-C** 两根 USB4 线，三站于 2026-12-14 重启（uptime ≈5 min）。

| 段 | 链路状态 | 协商速率 | 地址（实测） | 连通 |
|---|---|---|---|---|
| **A-B** | **未枚举**（A `c7:00.6`、B `c8:00.5` 均不在；A `1-0/usb4_port2/link=none`） | — | — | **双向 100% 丢包** |
| A-C | up（A `0-2` ↔ C `0-2`） | 10.0 Gb/s/lane ×2（Gen2） | A **`10.10.10.1`（挂错）** / C `10.10.12.3` | **ping 不通**（网段错位） |
| B-C | up（B `1-2` ↔ C `1-2`） | 10.0 Gb/s/lane ×2（Gen2） | B `10.10.11.1` / C `10.10.11.3` | 通，RTT **0.40 ms**，iperf3 **9.02 Gb/s** |

- **换线没有改变速率**：仍是 Gen2 ×2，B-C TCP **9.02 Gb/s**（换线前 8.88，噪声内）⇒ 再次确认 **H2H 未开才是上限，线材不是**（与 §3.2.2 一致）。
- **A-B 段断了**：两端对应 `tb_pci` 端口都没枚举，最可能是换线时被拔掉/没插回/插错口；这条与换线动作在时间上重合，需现场确认。
- **A 站地址挂错端口**：重启后接口名翻转，`thunderbolt0` 现在是 `c7:00.5`（**A-C 口**），但 NM 按名字把 `10.10.10.1` 配了上来；A 的 `10.10.12.1` 消失，并缺 `10.10.11.0/24 via 10.10.12.3` 主路由（现为 `via 10.10.10.2 m200`）。
- **仓库门禁已报红**：`py -3 ops/rpc_check.py --only usb4` → **FAIL**，明细与上表一致（A/B 端点接不上、A 地址与物理端口不符、四条 ping 不通、A 缺 primary 路由）。

**处置顺序**：
1. **物理**：把 A-B 线两端重新插紧（A `c7:00.6` ↔ B `c8:00.5`），确认 A `1-2` / B `0-2` 重新出现、`usb4_port2/link=usb4`。
2. **地址**：A 站把 `10.10.10.1` 移回 A-B 口、给 A-C 口配 `10.10.12.1`；按 `tb_pci`（不是接口名）绑定，补 `10.10.11.0/24 via 10.10.12.3` 主路由。对应真值见 [inventory/net.yaml](../../inventory/net.yaml)。
3. **复验**：`py -3 ops/rpc_check.py --only usb4` 应变绿；再跑一次 B-C `iperf3` 与 §7 T2 链路稳定性观察。
4. **不影响 StrixFold 结论**：B-C 段本身可用（9.02 Gb/s、0 重传），但 A-B 断开会破坏 RPC 三角环，**任何双机测试前必须先修回**。

**持久化修复（2026-12-14 已执行并验证）**

| 站 | 改动 | 验证结果 |
|---|---|---|
| A | A-C profile（UUID `3bdf2925…`）**去掉 `name` 匹配、只留 MAC** `02:B0:11:8E:18:72`；A-B profile（`27fcd87a…`）改匹配稳定名 `tb-ab`；新增 `/etc/systemd/network/10-tb-ab.link`（`Path=pci-0000:c7:00.6` → `Name=tb-ab`） | **`10.10.12.1/24` + 主路由 `10.10.11.0/24 via 10.10.12.3 m102` 已生效**；A→C **0.46 ms**、A→10.10.11.3 **0.66 ms** |
| B | **补上原本缺失的 A-B 端点 profile**（`10.10.10.2/24`，MTU 9000）+ `10-tb-ab.link`（`Path=pci-0000:c8:00.5` → `tb-ab`） | B-C 未受影响（`10.10.11.1`，ping C 0.64 ms）；`tb-ab` 待 A-B 插回后自动生效 |
| C | **未改**（原本就是纯 MAC 绑定，`10.10.12.3` / `10.10.11.3` 双路由齐备） | C→A **0.117 ms** |

- 备份：A 上 `90-NM-3bdf2925-….yaml.bak-20261214`、`90-NM-27fcd87a-….yaml.bak-20261214`。
- **门禁复跑**：`usb4` 仍 FAIL，但明细已收敛到**唯一物理原因**——A/B 两端 `c7:00.6` / `c8:00.5` 未枚举、A→10.10.10.2 与 B→10.10.10.1 不通、A 缺 backup 路由、C→10.10.10.1 不通；这些**随 A-B 插回自动恢复**（A 的 backup 路由已写进 profile）。
- **待验证**：`tb-ab` 重命名依赖 udev `Path=` 匹配；A-B 插回后若名字仍是 `thunderboltN`，回退方案是改回按 MAC 绑定（届时可读到 MAC）。
- **2026-12-14 13:15 复插复查**：A/B 两端 A-B 口仍 `usb4_port2/link=none`，`journalctl -k` 自 boot 起**没有任何新的 thunderbolt/USB 事件** ⇒ 链路层完全没检测到对端，属**线材/端口/插错口**，不是软件或地址问题。下一步只剩物理隔离：换一根已知好线、翻转 USB-C 方向、确认插的是 USB4 口（不是 USB 3.2 口）。

**2026-12-14 13:28 重启+复插后复查（E1）**

三站 13:20/13:21 重启，13:28 实测：

| 段 | 链路 | 速率 | 地址 | 连通 |
|---|---|---|---|---|
| A-B | **零检测**（A `1-2` 空、B `0-2` 空；A domain1 **无任何 retimer 事件**） | — | — | 不通 |
| A-C | up，但**迟到**：A 侧 `0-0:2.1` retimer 重试 **223 次**，13:27:44 才 `new host found`（boot 后 ≈7 min） | 10.0 Gb/s/lane ×2 | A `10.10.12.1` ↔ C `10.10.12.3`（**按 MAC 生效**） | A→C **0.80 ms**、A→10.10.11.3 **0.23 ms** |
| B-C | up | 10.0 Gb/s/lane ×2 | `10.10.11.1` ↔ `10.10.11.3`（按 MAC 生效） | **0.19 ms**，iperf3 9.02 Gb/s |

- **A-B 与 A-C 是两种不同的故障**：A-C 是"检测到但训练慢"（有 retimer 事件、7 min 建链）；A-B 是**两端都零检测**（连 retimer 都没有）⇒ 更底层，指向**插在非 USB4 口 / 线断**，而非内核或地址。
- **配置层已验证**：A-C、B-C、C 的两条全部**按 MAC** 正确拿到地址，不再依赖接口名；A-B 的 `tb-ab` 设备始终没出现，udev 改名规则仍未被执行/验证。
- **对 StrixFold 的含义**：A-C 这种"7 分钟慢建链"必须写进 T2 门禁（启动后等待链路稳定 ≥8 min 再起服务），否则 `first_light.sh` 的 ready 探针会误判失败。

**2026-12-14 13:33 强制重枚举测试（E1）**

- 对 A-B 两端控制器做 PCI `unbind/bind`（A `0000:c7:00.6`、B `0000:c8:00.5`），两端均重绑成功，`lspci -k` 显示 `Kernel driver in use: thunderbolt`、`rocminfo` 仍可见 `gfx1151`。
- **结果仍是零**：两端 `usb4_port2/link=none`，**没有任何 retimer / host 事件**。
- **副作用（记录）**：A 侧重绑触发了共享上游复位，**A-C 掉线 66 s**（13:32:04 `host disconnected` → 13:33:10 `new host found`），随后地址自动回到 `10.10.12.1`；B-C 未受影响。⇒ 生产窗口内不要做控制器 rebind。
- **判读**：控制器、驱动、GPU、A-C/B-C 链路都健康，唯独 A-B 在"零电存在"状态。结合两端都无 retimer，指向 **A-B 线本身不是 USB4 数据线（充电线 / USB 3.2 单 lane）**，或 **B 端插在非 USB4 的 USB-C 口**（B 站有 2 个 USB4 口 `c8:00.5/c8:00.6`，其余 USB-C 是 3.2）。
- **UI「2 台设备已连接」不等于链路**：三站都显示 2，但 A 只有 1 个 peer、C 有 2 个 peer（`ls /sys/bus/thunderbolt/devices | grep -c -- '-2$'`）⇒ 该计数是**每站 2 个 USB4 端口/域**，不是对端设备数。USB-C 的 CC/PD 通道独立于 USB4 高速对：插充电线也能"检测到设备"，但缺 e-marker/2 lane 时 `link=none`。判定只认内核：`*-2/device_name` 有名字、`journalctl -k` 出现 `new host found`、`ip` 出现 `tb-ab 10.10.10.x`。
- **注**：`inventory/net.yaml` 的 `iface` 字段已按 2026-12-14 实际更新（见 §3.2.4）。

### 3.2.4 2026-12-14 13:45 对调 B 站插口后：三角环恢复（E1）

现场把 B 站的 **A-B 线与 B-C 线插口对调**（A 端不动），结果：

| 段 | 链路 | 速率 | 地址 | 连通 |
|---|---|---|---|---|
| **A-B** | up（A `1-2 / c7:00.6` ↔ B `1-2 / c8:00.6`） | **20.0 Gb/s/lane ×2 = Gen3 40G** | `10.10.10.1` ↔ `10.10.10.2` | 0.31 ms，**iperf3 9.27 Gb/s** |
| A-C | up（A `0-2 / c7:00.5` ↔ C `0-2 / c8:00.5`） | 10.0 Gb/s/lane ×2（Gen2） | `10.10.12.1` ↔ `10.10.12.3` | 0.70 ms |
| B-C | up（B `0-2 / c8:00.5` ↔ C `1-2 / c8:00.6`） | 10.0 Gb/s/lane ×2（Gen2） | `10.10.11.1` ↔ `10.10.11.3` | 0.68 ms，iperf3 **9.11 Gb/s** |

- **`usb4` 门禁转 PASS**：`链路 3/3 · 地址 6 端 · 连通 8 向 · 路由 4 条(主备) · 段 3 · 按物理端口对上 6/6`。
- **根因：B 的 `c8:00.5` 与该根 A-B 插头的"配合"，不是端口能力、也不是线材**。三条互斥证据：
  1. 换口后 A 侧枚举到 **2 个 retimer**（`0x7fea` + `0x1da0`）、B 侧 **1 个**（`0x1da0`）；原配置（插 `c8:00.5`）两端都是 **0 个** ⇒ 当时连**线缆电子标识**都没读到，属物理层未接通，而非训练失败。
  2. 同一个 `c8:00.5` 口插 **B-C 线**时，B 侧能枚举 **2 个 retimer** 并跑 Gen2 ⇒ 该口电路本身能工作。
  3. 同一根 A-B 线插 `c8:00.6` 跑到 **Gen3** ⇒ 线本身没坏。
  ⇒ 结论：**单端口-单插头的接触问题**（插座公差/磨损/氧化，或插头 SBU/CC/VBUS 某针在该口接触不良）；换口同时改变了接触位置与插头方向，所以"换一下就好"。
- **验证/复现方法**（可选）：把两根线换回原插法，若 A-B 立刻回到"零 retimer"，即可确认是接触配合；再在 `c8:00.5` 把 A-B 插头**翻转 180°** 重插，若变好则指向单侧针脚/方向。
- **运维含义**：不要再随意对调 B 的两根线；`c8:00.5` 与 A-B 插头记为**已证不兼容组合**，换线后必须用 `0-2/1-2` 的 `device_name` + retimer 数量复验。
- **链路提速不涨吞吐**：Gen3 段 9.27 Gb/s vs Gen2 段 9.11 Gb/s，差 1.7% ⇒ **H2H 未开把单 TCP 流钉在 ~9 Gb/s**，与上游"关闭态 8.8 / 开启态 30.2"完全一致。**换 40G 线/换 Gen3 口对 StrixFold 没有收益，除非同时开 H2H。**
- **配置修正（已落地）**：
  - B 的两个 MAC 绑定 profile 随插口对调**互换地址**：`02:66:BD:12:DC:35`（今 `c8:00.6`，A 链路）→ `10.10.10.2`；`02:00:D2:46:C4:6B`（今 `c8:00.5`，C 链路）→ `10.10.11.1`。备份 `90-NM-27fcd87a….yaml.bak-20261214b`、`90-NM-73aad587….yaml.bak-20261214b`。
  - A 的 A-B 口**放弃 udev 改名**（`tb-ab` 会让仓库门禁的名字过滤看不到），改为**按 MAC `02:90:AE:9C:90:DF` 绑定**、名字回归 `thunderbolt1`；备份 `90-NM-27fcd87a….yaml.bak-20261214c`。
  - `inventory/net.yaml` 三段 `tb_pci`/`iface` 已按实际更新（B 的 A-B→`c8:00.6`、B-C→`c8:00.5`；A 的 A-C→`thunderbolt0`）。
- **给 StrixFold 的结论不变**：B-C 单缆 9.1 Gb/s 可用；A-B 即使是 Gen3 也只有 9.27 Gb/s，**不构成换对（B+C→A+B）的理由**，何况 A 还缺 ROCm 10.0。

### 3.2.5 为什么只有 A-B 是 Gen3（2026-12-14 二次澄清后）

现场规格（用户确认）：**A、B 的两个 USB4 口均为 40 Gbps；C 的 USB4 口规格仅标 DP1.4（低配口）**；三根线同品牌 0.5 m USB4 认证。

| 链路 | 是否经过 C | 控制器组合 | 实测 |
|---|---|---|---|
| A-B | **否** | `158e ↔ 158e` | **Gen3 40G** |
| A-C | 是 | `158d ↔ 158d` | Gen2 20G |
| B-C | 是 | `158d ↔ 158e`（C 侧为 `158e`） | Gen2 20G |

- **关键反证**：B-C 在 C 侧用的是 `158e`，却仍是 Gen2 ⇒ **控制器型号不是判据**；三条链路的共同项是「**经过 C 站**」。A-C / B-C 都经过 C，A-B 不经过 C。
- **结论**：Gen2 由 **C 站端口上限**造成（其 USB4 口只到 20G 级）；A/B 的 `158d` 口并未被证明是 20G 上限，只是恰好都出现在通往 C 的链路上（此前的 `158d=Gen2` 推断是**混淆**，现予更正）。
- **线材**：三根同型号 + A-B 能跑 Gen3 ⇒ 线材可排除。
- **遗留细节**：A-B 早先在 B 的 `c8:00.5` 上是"零检测"而非 Gen2，属**单插头-单插座接触**问题（同型号的 B-C 线在同一个 `c8:00.5` 上能正常跑 Gen2）；与端口速率等级是两件事。
- **运维结论**：C 是硬件瓶颈 ⇒ **A-C / B-C 不可能升到 Gen3**；A-B 虽可 40G，但 A 缺 ROCm 10.0。由于 H2H 未开、三对 TCP 都封顶 ~9 Gb/s（§3.2.4），**StrixFold 仍选 B+C（单缆 Gen2）最优**，不必改线。

### 3.3 工具链与服务面

| 项 | 实测 | 影响 |
|---|---|---|
| Zig 0.17.0 | **A/B 已装 `0.17.0`**（`/opt/zig-0.17.0-py/ziglang/zig`，`zig env` 的 `lib_dir`/`std_dir` 均指向该树）；C 未装 | 官方 tar.xz **不可用**（限速 8 KB/s / 镜像 404 / aria2c 两次哈希不符）⇒ 走 PyPI wheel |
| Python 3.13 | **A/B 已装 `3.13.18`**（deadsnakes PPA，`python3.13-venv` 可建 venv）；系统 `python3` 仍 3.12.3 | 必须另装（24.04 官方源无 `python3.13`）；**不替换系统 Python** |
| ninja | **A/B 已装 `1.11.1`**；C 未装 | 上游用 `zig build`，ninja 非必需；已随手补齐 |
| `ldconfig` HIP | 仅 `libamdhip64.so.5`；`core-10.0` 内有 `.so.7.15`，`/opt/rocm/lib` 未登记 | 用 `LD_LIBRARY_PATH` 绕开，避免 `DriverUnavailable` |
| 端口 | **18080 全空闲**；8080/8731 归 halogen | 无需改端口 |
| halogen | **三站均 `inactive`**（当前），无 8080/8731 占用；无 RPC worker（50052 无监听） | 窗口空闲 |
| 防火墙 | `ufw` 服务 active 但 **status 不活动**（无规则） | 站间 TCP 不被拦 |
| 站间 SSH | B → C `scott-lau@192.168.10.37` **免密 rc=0** | `RANK0_HOST/RANK1_HOST` 可直接用 LAN IP |
| GPU 锁 | `/var/tmp/halo-gpu.lock`（上游脚本用它） | 与 halogen 无命名冲突 |

#### 3.3.1 安装实录（A/B，2026-12-14，T1 前置）

| 组件 | 实际做法 | 验收 |
|---|---|---|
| Zig 0.17.0 | PyPI 清华镜像 `pip download ziglang==0.17.0`（101 MB / 5.7 s / ≈28 MB/s）→ wheel 装到 `/opt/zig-0.17.0-py` → `ln -sf /opt/zig-0.17.0-py/ziglang/zig /usr/local/bin/zig` | `zig version` → `0.17.0`；`zig env` 的 `zig_exe` / `lib_dir` / `std_dir` 均落在 `/opt/zig-0.17.0-py/ziglang` |
| ninja | `apt-get install -y ninja-build` | `ninja --version` → `1.11.1` |
| Python 3.13 | `add-apt-repository -y ppa:deadsnakes/ppa` → `apt-get install -y python3.13 python3.13-venv`（**系统 `python3` 仍 3.12.3，不替换**） | `python3.13 -V` → `3.13.18`；`python3.13 -m venv` 建 venv 并起解释器成功 |

**为什么最终不用官方 tar.xz（E1 取证，2026-12-14）**：

- `ziglang.org` 直连两站均 **~5–8 KB/s**（101 MB 要数小时）；
- 国内镜像 TUNA / NJU / aliyun **404**、USTC **403**；
- `aria2c -x16` 可达 **1.58 MB/s**，但**两次下载 sha256 均不匹配**、`xz -t` 报“压缩数据已损坏”；
- ⇒ 官方产物在本网络下既慢又不可信；**PyPI wheel 是唯一一次通过哈希校验的通道**。
- 备注：`pip` 对 `ziglang==0.17.0` 提示 *yanked*（未给原因）。哈希自洽 + `zig env` 指向正确 ⇒ **接受**；若日后 PyPI 移除该版本，需改走离线包。

**未做**：C 站三件套（T1 推荐对 B+C 做，C 待补同一组命令）；`uv` 未安装（`python3.13 -m venv` 已够用，`uv` 仅为可选加速）。

### 3.4 网络可达性与吞吐（站上实测）

| 目标 | 结果 | 结论 |
|---|---|---|
| `github.com`（A/B/C + 主控 git） | **timeout / reset** | 不能直连 clone |
| `gh-proxy.com` → github | `git ls-remote` **成功**（`main=89dd6b71`） | 源码通道可用 |
| `huggingface.co` | `curl (35) Recv failure` | 不能直连下载 |
| `hf-mirror.com` | 200；模型元数据正常；**6.4 MB/s**（116 MB/18.1 s） | 资产通道可用，**≈18 h / 414 GB** |
| `ziglang.org` / `rocm.nightlies.amd.com` | 200 / 200 | 工具链可下 |
| `ppa.launchpadcontent.net` / `stable.repo.amd.com` | 200 / 200 | Python 3.13 可装 |

---

## 4. 要求矩阵

| 项目 | 上游要求 | 本集群（B/C） | 判定 |
|---|---|---|---|
| GPU / arch | gfx1151（Radeon 8060S） | gfx1151 | 满足 |
| 统一内存 | 每站 128 GB，GPU 给 124 GiB | 124/121 GiB，GTT 117.2 GiB | **满足**（运行时 98.8+2.8 GiB） |
| ROCm | 10.0.0-4（HIP 7.15）实测；10.1 亦可 | core-10.0 / HIP 7.15.26333 | 满足 |
| 内核 | 7.2.7（rex）/ 7.3.0（stock） | **6.17** | **未验证** |
| 链路 | 两根 40 Gb/s USB4，`thunderbolt_net` | **一根 10.0 Gb/s** | **降级可用** |
| IOMMU | 需 host-to-host（Framework 需 `amd_iommu=pt`） | A/B on、C **off**，但 B↔C 链路已 up | 满足（我方固件已放行） |
| 磁盘 | node1 660 GB / node0 550 GB | 977 G / 834 G | 满足 |
| 工具链 | Zig 0.17.0、Python 3.13、Triton 固定轮子 | **A/B 已有 Zig 0.17.0 + ninja 1.11.1 + Python 3.13.18**；Triton 轮子与 C 站仍缺 | **部分满足** |
| 资产 | EXL3 211 GB + Engram 203 GB | 无 | **需下载 414 GB** |
| 端口 | 18080 | 空闲 | 满足 |
| 源码 | GitHub | 需代理 | **需绕行** |
| 发布工程 | 无 release，只有 `main` + 一个 setup tag | — | 只能 pin SHA |

---

## 5. 部署方案

### 5.1 拓扑与地址

```text
        LAN 192.168.10.0/24（管理面 / ssh / rsync）
   B  scott-lau-GTR-Pro (192.168.10.32)  ── node1 / rank1 / 构建机
        │
        │  USB4 单线 thunderbolt0（现 10.10.11.0/24，承载现役 RPC）
        │  数据面追加 10.40.0.2/24 ↔ 10.40.0.1/24
        │
   C  seaviv (192.168.10.37)             ── node0 / rank0 / OpenAI+Anthropic 服务
```

- **数据面**：在 B/C 的 `thunderbolt0` 上**追加**第二地址 `10.40.0.2/24` / `10.40.0.1/24`（不替换 `10.10.11.x`，避免破坏 RPC 定义）；`serve.conf` 中 `TP_STRIPE` 置空、`COLL_PROXY_STRIPE_KIB=0`（上游对单线的明确配法）。**单缆是端口预算的必然结果（§3.2.1），不是可选项**。
- **管理面**：`RANK0_HOST=192.168.10.37`、`RANK1_HOST=192.168.10.32`，复用已有免密 SSH，不新建全局 key。
- **接口名不可下注**：今天三站一致为 `thunderbolt0 → domain1 → 1-2`、`thunderbolt1 → domain0 → 0-2`，但 [2026-09-15 归档](../../docs/2026-09-15_B站USB4无连接排查与归档.md#L87-L93) 里 B 站是反的。配 `10.40.0.x` 前必须 `readlink -f /sys/class/net/thunderboltX/device` + `cat /sys/bus/thunderbolt/devices/<N-2>/device_name` 反查；B↔C 两端都应落在 **`domain1/1-2`**。
- **MTU 要临时降**：现网三站 USB4 接口 **MTU=9000**（2026-09-15 定档），而 StrixFold 要 **1500**（上游实测 65520 丢包 4.7%、9000 为 0.22%、1500 为 0.04%，且 1500 下条带更快）。窗口内只把 B/C 这条链路降到 1500，结束后 `ip link set … mtu 9000` 恢复；不改 netplan/NM 持久配置，重启即回到 9000。

### 5.2 资产与容量

| 站 | 角色 | 需要内容 | 峰值占用 | 可用 |
|---|---|---|---|---|
| B | node1 | checkpoint 211 GB + Engram 203 GB + **两个 rank 的 cache（106×2）** + 表 | **≈660 GB** | 977 G |
| C | node0 | checkpoint 211 GB + Engram 203 GB + **rank0 cache 106 GB** | **≈550 GB** | 834 G |

- 通道：`HF_ENDPOINT=https://hf-mirror.com` + 上游 `hf download --revision` 固定版本（`c178a012` / `1bae0e10`）。
- 时间：**414 GB @ 6.4 MB/s ≈ 18 h**（若回落到 0.5 MB/s 则 ≥9 天 ⇒ 必须分段/多连接并监控）。
- 校验：`prepare_inputs.sh` 会对着 HF 元数据逐文件认证；`verify_inputs.sh` 每站约 15 min。
- 回收：评估结束后 checkpoint + Engram + inputs 共 ≈520 GB/站可整体删除，**不进入生产资产目录**（建议放 `~/models/tf-port`，与 `inventory/models.yaml` 分离）。

### 5.3 环境基线与改动清单（B/C，全部可逆）

#### 5.3.1 现状（E1，2026-12-11）

| 项 | B `GTR-Pro` | C `R1 PLUS` | StrixFold 要求 | 判定 |
|---|---|---|---|---|
| OS / glibc | Ubuntu 24.04.5 / 2.39 | 同左 | Debian 13 / Ubuntu 26.10 | 源码构建可用 |
| 内核 | 6.17.0-40 | 6.17.0-40 | 7.2.7 / 7.3.0 | **未验证**（B/C 于 2026-12-14 由 -23 升到 -40） |
| systemd | 255（`--user` running） | 255（`--user` running） | `systemd-run --user --scope` | 满足 |
| ROCm | core-10.0 = **10.0.0** | 同左 | 10.0.0-4 | 满足 |
| HIP / clang | HIP 7.15.26333 / **AMD clang 23.0.0git** | 同左 | HIP 7.15 / clang 23 | **逐项吻合** |
| Python | 3.12.3（系统）+ **3.13.18** | 3.12.3（系统，**未装 3.13**） | **3.13** | **B 满足 / C 待装** |
| Zig / ninja | **0.17.0 / 1.11.1** | 均无 | Zig 0.17.0 | **B 满足 / C 待装** |
| HIP 库注册 | `ldconfig` 只有 `.so.5`；core-10.0 有 `.so.7.15` | 同左 | loader 可见 | **需绕开** |
| 账户/组 | `render`、`docker`、`sudo` | `render`+`video`、`docker`、`sudo` | GPU 访问 | 满足 |
| 文件描述符 | soft 1024 / hard 1048576 | 同左 | 服务自抬 | 满足 |
| memlock | **unlimited** | **15.9 GB** | 未声明 | 不对称，低风险 |
| swap | 8 GB `swap.img`，未用 | 同左 | 未要求 | 保持不用 |
| 磁盘（`/`=`/data`） | 1832 G，**可用 977 G** | 1830 G，**可用 834 G** | 660 / 550 G | 满足 |
| 功耗档 | `platform_profile` 为空 | 同左 | 默认 balanced | 无标准档，需记录 |
| 网络出口 | PyPI 200、hf-mirror、ziglang、rocm.nightlies 可达；GitHub 不可达 | 同左 | 需 GitHub + HF | 需代理/镜像 |

#### 5.3.1a A 站差异（`scott-lau-NEX`，本轮 E1）

| 项 | A 实测 | 与 B/C 的差异 | 影响 |
|---|---|---|---|
| OS / 内核 | Ubuntu **24.04.4** / **6.17.0-40** | 版本略旧 / 补丁号不同 | 无实质差异，但同样属「未验证内核」 |
| ROCm | 默认 **`/opt/rocm` → `/opt/rocm-7.2.4`**；**已并列 `core-10.0`（10.0.0 / HIP 7.15）** | A 的 10.0 为手工拷贝（dpkg 不登记），B/C 为 apt 包 | **已具备 rank 条件**（仍需按 §5.3.2 注入 env） |
| clang | 7.2.4 自带 + **core-10.0 的 clang 23**（已就位） | 无实质差异 | 与 B/C 同档 |
| HIP 库名 | `libamdhip64.so.7`（soname 与 10.0 **相同**） | 仅路径不同 | `LD_LIBRARY_PATH` 可切换，但**误导出会静默用错版本** |
| 磁盘（`/`=`/data`） | 1830 G，**可用 940 G**（清 181 G rpccache 后） | 比 B 少 37 G、比 C 多 106 G | node1 660 G 余 280 G；node0 550 G 余 390 G |
| memlock | **unlimited** | C 只有 15.9 GB | 优于 C |
| 账户 / sudo | `render`+`video`+`docker`，`sudo -n` 可用 | 一致 | 满足 |
| nofile / swap / profile | 1024→1048576 / 8 GB 未用 / 空 | 一致 | 一致 |
| 链路 | A-B **Gen3 40G**、A-C Gen2 20G（C 口上限） | B/C 之间 Gen2 | 单缆约束同样成立 |
| MTU / 18080 | **9000** / **空闲** | 一致 | 运行时按 §5.3.2 第 8/9 项处理 |
| 出口 | PyPI / hf-mirror / ziglang / rocm.nightlies **全 200** | 一致 | 下载通道可用 |

**A 作 rank 的现状（2026-12-14）**：10.0 已并列装好且通过 m27 实测；**仍不推荐作首选**（现役 RPC worker、磁盘比 B 少 37 G、且是手工安装不受 dpkg 管理）。若 B/C 故障需替补，A 可直接按 §5.3.2 注入 env 使用——注意两版 soname 都是 `libamdhip64.so.7`，**选错不会报错、只会静默跑 7.2**，必须在 run 脚本里硬校验 `amdclang --version` 与 `hipRuntimeGetVersion`。**首选仍是 B(node1)+C(node0)**。

- **统一方式（2026-12-14 已执行）**：B/C 的 10.0 原本来自 AMD core 仓（46 个 `amdrocm-*10.0` 包，10.0.0-4，源 `stable.repo.amd.com/rocm/core/packages/ubuntu2404`，装到 `/opt/rocm/core-10.0`，7.5 G）。**实测该仓在本环境被限速到 49–56 B/s（832 MB 下载不可行）** ⇒ 改为**从 B 经 USB4 rsync 安装树**（`rsync -aH`，7.5 GB）到 A 的 `/opt/rocm/core-10.0`，并 `update-alternatives --install /opt/rocm/core-10 core-10 /opt/rocm/core-10.0 100`；**默认 `/opt/rocm` 仍指 7.2.4**。
- **验收（A，2026-12-14）**：`.info/version`=**10.0.0**；`hipconfig`=**7.15.26333**；`amdclang`=**23.0.0git**；`rocminfo` 见 **gfx1151**；`ldd` **0 缺失**；`libamdhip64.so.7.15.26333-0000000` 的 sha256 与 B **逐位一致**（`817aeadf…`）。
- **与 B/C 的剩余差异**：A 已把 `amdclang`/`hipcc`/`hipconfig`/`rocm-smi` 指向 10.0（与 B 一致），`rocm` 主条目与 `rocminfo` 仍指 7.2.4 ⇒ StrixFold 侧仍建议用**绝对路径**或 `PATH=/opt/rocm/core-10.0/bin:$PATH` + `LD_LIBRARY_PATH=/opt/rocm/core-10.0/lib`。**该树已于 2026-12-14 由手工拷贝转为 apt 包管理**（46 包、`dpkg -V` 0 差异）；本地仓在 B 的 `~/rocm10-repo`（826 M），A 的本地源默认 `.disabled`。
- **回滚**：`rm -rf /opt/rocm/core-10.0` + `update-alternatives --remove core-10 /opt/rocm/core-10.0`。
- **HIP 10.0 兼容性实测（2026-12-14，A 站）**：
  - alternatives 指向 10.0（`amdclang`/`hipcc`/`hipconfig`/`rocm-smi`，`rocm` 主条目仍 7.2.4）后，**m27 正常加载**（`infer-load` 报 `READY ✓`）；但进程 `maps` 显示它仍用 **7.2.4**——unsloth studio 自己把 `LD_LIBRARY_PATH=/opt/rocm/lib:…` 排在前面，**alternatives 不改变模型运行时**。
  - **强制 10.0**：直接以 `LD_LIBRARY_PATH=/opt/rocm/core-10.0/lib` 启动同一 unsloth 引擎，100 G 的 m27 **加载成功并完成 chat completion**；`maps` 确认为 `libamdhip64.so.7.15.26333`；实测 **prompt 100.1 tok/s、decode 27.6 tok/s**（16 tok、单请求）。
  - **裸二进制**：`hipcc`（10.0）编译的 HIP 样例在**不设** `LD_LIBRARY_PATH` 时报 `libamdhip64.so.7: cannot open shared object file`，设了即通过（`result=2`）⇒ 与 B/C 一致，**StrixFold 必须注入 env**。
  - **结论：A 的 10.0 运行时可用、m27 兼容**；默认 `/opt/rocm` 仍 7.2.4，现役 RPC/halogen 路径不受影响。
- **不要把 7.2.4 下线（2026-12-14 结论）**：B/C 同样保留 7.2.4 作默认（`/opt/rocm → /opt/rocm-7.2.4`），A 现状已与两站同构。且 **10.0 树物理位于 `/opt/rocm-7.2.4/core-10.0`**（`/opt/rocm` 是符号链接），purge/删目录会**连 10.0 一起删**；`rocm-core` 还被 `rocm`/`transferbench-dev`/`rocwwma-dev`/`roctracer-dev` 反向依赖；unsloth 默认 `LD_LIBRARY_PATH=/opt/rocm/lib` 也指向它。净磁盘收益仅 **≈2.4 G**（9.9 G 总量里 7.5 G 是 10.0），却丢掉回滚基线 ⇒ **保持现状**；若将来要"全站只留 10.0"，须先把 10.0 树迁到 `/opt/rocm-10.0`、改 studio 路径、三站同步切 alternatives 并全量回归，另立变更。

#### 5.3.1c 把 A 的 ROCm 10.0 从「手工树」转为「可管理 / 可校验」

**现状（2026-12-14 已做）**：用手工校验证明完整性——把 B 的 46 个 `amdrocm-*.md5sums`（**18,224 个文件**）合并后在 A 上跑 `md5sum -c`，**RC=0、0 处不匹配** ⇒ 文件级与包安装**逐字节一致**，但 dpkg 仍不知道它们的存在。

| 方案 | 做法 | 能否被 apt 升级 | 风险/成本 | 建议 |
|---|---|---|---|---|
| **A. 本地 apt 仓（推荐）** | B 上 `dpkg-repack` 46 个包 → `dpkg-scanpackages` 建仓 → 经 USB4 临时 HTTP（或 `file://`）给 A，`apt install amdrocm-*` | **能**（`apt update && apt upgrade` 可管） | 需装 `dpkg-repack`（1.52，候选已在 B 的 apt 源）；占 ~3 GB 仓；需维护窗口 | **首选**，一次做完三站可复用 |
| B. 直接装 repack 的 .deb | `dpkg-repack` 后拷到 A，`apt install ./debs` | 部分（dpkg 可管，升级仍需源） | 同 A 但少建仓；apt 会记为手动安装 | 次选 |
| C. 仅校验清单 | 在 `core-10.0/.provenance/` 存 md5/sha256 清单 + 校验脚本 | 否 | 零风险、可审计 | **已完成**，作为过渡 |
| D. 等 AMD 仓恢复 | 重试 `stable.repo.amd.com` | 能 | 实测 **37 B/s**（v4/http1/http2 都一样）⇒ 不可行 | 不采用 |

**推荐两步走**：
1. **现在**：把 `amdrocm.md5` 与来源信息（B、10.0.0-4、46 包）落到 A 的 `~/.provenance/rocm10/`，附一个 `verify.sh`（`cd / && md5sum -c`）。已完成校验，可随时复验。
2. **维护窗**：B 装 `dpkg-repack` → 生成 46 个 deb → 建本地仓 → A 先 `mv core-10.0 core-10.0.manual-bak`，再 `apt install` 同组包 → `dpkg -V` 全绿、`sha256sum` 与 B 一致 → 保留备份 1 周后删除。回滚 = purge 46 包 + 恢复备份目录。

**执行结果（2026-12-14，方案 A 已落地）**：
- B：装 `dpkg-repack 1.52`；重建 **46 个 deb（826 M）** 于 `~/rocm10-repo`，`dpkg-scanpackages` 生成 `Packages.gz`；临时 HTTP 绑 `10.10.10.2:8081`（已停）。
- A：手工树移到 `/opt/rocm-7.2.4/core-10.0.manual-bak`，从本地仓 `apt install` 同组 46 包；**`dpkg -V` 逐包校验 0 差异**、`dpkg -S` 归属 `amdrocm-runtime10.0`、`.info/version=10.0.0`、`hipcc=7.15.26333`、`amdclang=23.0.0git`、`rocminfo` 见 `gfx1151`；`~/.provenance/rocm10/verify.sh` 仍 **OK**。
- 收尾：A 的本地源已改名 `rocm10-local.list.disabled`（避免 apt update 等待）；B 的仓保留（重启用：起 `python3 -m http.server 8081 --bind 10.10.10.2` + 恢复 `.list`）。默认 `/opt/rocm` 仍 7.2.4。
- 回滚：`apt purge` 46 包 + 把 `.manual-bak` 移回；或直接删除包并恢复备份。

#### 5.3.2 改动清单

| # | 改动 | 层级 | 命令要点 | 回滚 |
|---|---|---|---|---|
| 1 | 装 Zig 0.17.0 | **系统级（A/B 已完成）** | **不走官方 tar.xz**（限速/镜像失效/哈希不符）⇒ `pip download ziglang==0.17.0`（清华镜像）→ wheel 装 `/opt/zig-0.17.0-py` → `ln -sf /opt/zig-0.17.0-py/ziglang/zig /usr/local/bin/zig` | `rm -rf /opt/zig-0.17.0-py /usr/local/bin/zig` |
| 2 | 装 Python 3.13 | **系统级（A/B 已完成）** | `add-apt-repository -y ppa:deadsnakes/ppa` → `apt-get install -y python3.13 python3.13-venv`（24.04 官方源**无** `python3.13`；**不动系统 `python3`**） | `apt purge python3.13 python3.13-venv` + `add-apt-repository -r ppa:deadsnakes/ppa` |
| 3 | inputs venv | 用户 | `python3.13 -m venv ~/venvs/tfp-inputs`（或 `uv venv --python 3.13`）+ `requirements-inputs.lock.txt --require-hashes`（torch 2.9.0+cpu，PyPI 可达） | 删 venv |
| 4 | Triton venv | 用户 | `triton-3.8.0+git675c5987.rocm10.1.0a20260822-cp313`（`rocm.nightlies.amd.com`，`--no-deps`） | 删 venv |
| 5 | HIP 运行库 | **进程级** | `LD_LIBRARY_PATH=/opt/rocm/core-10.0/lib`（**不改 `/etc/ld.so.conf.d`**，`ldconfig` 里只有 `.so.5`） | 不设即回 |
| 6 | 源码 | 用户 | `git clone https://gh-proxy.com/https://github.com/Shoestring-dev/StrixFold.git`（pin `89dd6b71`） | 删 `~/tfp` |
| 7 | 385.5 GiB 资产（**B 站已完成**） | 用户 | manifest 从 `https://hf-mirror.com/api/models/{repo}/revision/{rev}?blobs=true` 取 `siblings`（含 `size` / `lfs.oid`），再 `aria2c -i list-all.txt -x8 -s8 -k1M -c -j2`（`hf download` 走 Xet 在本网络不可用，§5.4.5）；校验 `sha256sum -c` + 逐文件字节比对 | 删 `~/models/tf-port` |
| 8 | 数据面地址 | **运行时**（需 sudo） | B/C 的 B↔C 接口加 `10.40.0.2/24` / `10.40.0.1/24` | `ip addr del` |
| 9 | MTU 9000→1500 | **运行时**（需 sudo） | `ip link set <if> mtu 1500`（两侧） | `ip link set <if> mtu 9000` 或重启 |
| 10 | 构建限核 | 会话级 | `systemd-run --user --scope -p CPUQuota=800% -p MemoryMax=16G taskset -c 8-15,24-31` | 会话结束即回 |

**不要改**：内核（不上 7.2.7/DKMS）、`amdgpu.gttsize`（117.2 GiB 已够 98.8+2.8 GiB）、`ld.so.conf.d`、netplan/NM 持久配置、系统 `python3`、`systemd` 常驻服务（ADR-0004）、M5 的 SMU 模块。

#### 5.3.3 环境风险点

1. **6.17 未验证**：B 站 boot 有 `thunderbolt nhi.c:146` WARNING；A/C `retimer disconnected` 计数高（§3.2.2）⇒ 先做 30 min 链路稳定性观察再进 T2。
2. **C 站 `amd_iommu=off`**：`boltctl` 显示 `security=user`（A/B 为 `iommu+user`），上游未在该配置下验证，需记录但不阻断。
3. **memlock 不对称**：B unlimited / C 15.9 GB；若出现 `hipHostMalloc` 失败再单独调（`limits.conf`）。
4. **磁盘同池**：B/C 的 `/` 与 `/data` 同一文件系统，520–660 GB 会挤压现役模型缓存（A 的 `/data/rpccache` 345 G 即前例）⇒ 资产放 `~/models/tf-port`，评估完整体删除。
5. **无标准功耗档**：`platform_profile` 为空，性能受 EC/BIOS 限制；基准须固定 CPU governor 并注明（上游 M5 上 85 W 与 105–120 W 差 5–10%）。
6. **出口限制**：`cdn.jsdelivr.net` 被 reset（uv 的独立安装脚本会失败）⇒ 用 PyPI 的 `pip install --user uv`。
7. **A 站同 soname 陷阱**：7.2.4 与 core-10.0 的 HIP 库都是 `libamdhip64.so.7`，仅靠路径区分；若将来 A 参与，必须校验版本（见 §5.3.1a）。

### 5.4 构建与输入准备（顺序即门禁）

| # | 步骤 | 产物 / 判据 |
|---|---|---|
| 1 | `git clone https://gh-proxy.com/https://github.com/Shoestring-dev/StrixFold.git` | `main = 89dd6b71`；`./strixfold doctor` 只读自检 |
| 2 | Triton AOT kit（`aot_build.py`，限定核 8-15/24-31，800% CPU） | 280 variants，0 failed |
| 3 | `zig_build.sh install` + `zig_build.sh test …` | `Build Summary: N/N steps succeeded` |
| 4 | `run_gpu_tests.sh`（不传 `EXTRA_KIT`） | smoke / ABI / glue 全 0 |
| 5 | `hf download` 两包 + `rsync` 到 C | 211 GB + 203 GB 齐全 |
| 6 | `prepare_inputs.sh`（读 ≈1 TB、写 212 GB） | `inputs_manifest.json` + `$H` |
| 7 | `rsync --exclude rank1/` + 两站 `verify_inputs.sh` | 两站 report `pass` |
| 8 | `deploy_rank0.sh`（node0 + local） | 两站同 commit 同 kit，`~/tfp/deploy/current` 只读 |

#### 5.4.1 T1 实做记录（2026-12-15，仅 B 站）

| 步骤 | 结果 | 关键取证 |
|---|---|---|
| 源码 | **完成** | `gh-proxy.com` 的 git smart-HTTP 现在返回**空 refs**（`git ls-remote` 无输出、`clone` 得到无提交的空库）；archive 端点只 ~270 B/s。改走 **`hk.gh-proxy.com`** 取 `archive/89dd6b71.tar.gz`：10,227,248 B，sha256 `c7ab5992…b81086670057`，约 2 min |
| 落盘与提交 | **完成** | 解到 `~/tfp/src/TensorFold`（上游约定 `~/tfp` 是工作区根：`tri/`、`deploy/`、`run/` 都在其下），`git init -b main` + 一次提交 `8f08b46b`（提交说明记上游 SHA 与 tarball sha256）⇒ 树干净，满足 `deploy_rank0.sh` 的"无未提交改动"前提 |
| `strixfold doctor` | 7 ok / 16 todo / 0 bad | 硬件、磁盘（1008 GB 可用 / 需 ~657）、空闲内存（120 GiB）全绿；缺的都是工具链与资产。注意它把 Zig 期望路径写死为 `~/opt/zig/zig` ⇒ 需补软链 |
| Triton kit | **完成** | `fetch_upstream.sh` 依赖两个历史提交（`222a9c0b`、`58e0171`），tarball 无历史；但 `fixtures/launches.json` 的 sha256 **恰等于 `tri/SHA256SUMS` 的 `205cc2c2…eb50f`**，`derived_launches.json`、`tri_kernels.py` 也都是随仓库提交的产物 ⇒ **跳过 fetch，直接 AOT**。`aot_build.py`：**280 built / 0 failed / 202 distinct**，`hsaco/` 159 个去重文件 + `aot.json`（203 条），kit 导入报 **202 variants, 0 refused, 25 spill regs** |
| `native-hip` 构建 | **通过（需两处绕行）** | 见下"两个坑"；最终 `zig build -j8 native-hip dsv41-hip-gpu-test test-dsv41-hip-host` → `zig_rc=0`，`kit dsv41 (gfx1151, ABI 1): 13 objects, 114 kernels … ok`，`isa-lint: 114 functions, 0 fp16 mixed-fma` |
| GPU 测试 | **10 passed / 1 failed** | `smoke exit 0`、`abi exit 0`、`glue exit 1`；glue 内 11 项里只有 `clock` 失败（见下），其余 10 项（bf16/f16 转换、scatter/gather、argmax、markov、hipBLAS fp64、exl3 绑定）全 PASS。receipt：`~/tfp/arch/final` |

**两个坑（都会让构建"看起来成功"但其实没有产物）**：

1. **`--rocm-path` 默认 `/opt/rocm`，而 B 的 `/opt/rocm` 仍指 7.2.4**（`core-10.0` 是并列安装）⇒ hipcc 报 `cannot find ROCm device library`（它去找 `/opt/rocm/lib/llvm/amdgcn/bitcode`，那是 7.2.4 的布局）。上游 `build.zig` 有现成开关：**`-Drocm=/opt/rocm/core-10.0`**。`HIP_PATH`/`ROCM_PATH`/`LD_LIBRARY_PATH` 设了也不够——`zig_build.sh` 走 `systemd-run --user --scope`，**scope 不继承调用方环境**，要么用 `--setenv=`，要么绕过脚本直接调 `zig build`。
2. **zig 直接 exec `/usr/bin/hipcc` 时 13 个 `.hsaco` 全部失败**：打印 `failed command: /usr/bin/hipcc …`，**没有任何 clang 错误**，产物不生成；而同一条命令行在交互 shell 里 `rc=0`、产物正常（已在最小 `env -i` 下复验，排除环境变量）。更危险的是**这种失败可能让 `zig build` 返回 0**（取决于请求的 step 图）⇒ **判绿不能只看退出码，必须 `ls zig-out/native-hip/bin` 与 13 个对象**。绕行：`-Dhipcc=$HOME/tfp/bin/hipcc-shim`（把 hipcc 的 stdout/stderr 落临时文件再回显，`rc` 原样透传），垫片后全绿。

**`clock` 断言失败（唯一红灯，非数据面）**：测试实测 2 s 主机等待内**设备时钟只走了 1,997,071,070 ns**（三次复跑 1.9962–1.9971 s，稳定复现），而主机括号是 `[2000000052, 2001034991]`，容差仅 ±49 µs ⇒ 判失败。折算设备时钟 **≈99.85 MHz**，而上游按"整 100 MHz"断言（源码注释自己提到 `99.81 MHz` 与 100 MHz 差 0.19%）。已排除 DPM：把 `power_dpm_force_performance_level` 钉到 `high` 后仍失败（1.9962 s），随后已恢复 `auto`。判断：**平台时钟域差异，不是 kernel 正确性问题**；但它会让 `run_gpu_tests.sh` 恒返回 1，故 T1 门禁需按"10/11 + 已知偏差"记账。

**本轮未做**：C 站任何步骤（工具链、源码、kit、构建）；`coll_fault_matrix.sh`；`prepare_inputs.sh`（资产本身已于 2026-12-15 下完并校验，§5.4.5）。

#### 5.4.2 `tri/run_tests.sh` 数值契约（2026-12-15，B 站，已跑）

**先补三处站上产物**（都不在仓库里，测试按固定路径找）：

| 测试需要的路径 | 来源（本轮做法） |
|---|---|
| `~/tfp/tri/upstream/launches.json` | 直接用树内 `zig/src/families/dsv41/fixtures/launches.json`（sha256 与 `tri/SHA256SUMS` 一致） |
| `~/tfp/tri/build/aux.hsaco` + `aux_{rope,attn,index,hc,gate}.hsaco` | 用与 `zig build` 相同的 hipcc 参数（`--genco --offload-arch=gfx1151 -O3 -std=c++20 -fno-gpu-rdc -mno-wavefrontsize64 -ffp-contract=off -mno-wavefrontsize64 … -D__HIP_PLATFORM_AMD__`）从 `zig/kernels/hip/dsv41/*.hip` 编出 |
| `~/tfp/tri/kit/gfx1151-native/` | `make_hip.py ~/tfp/tri/upstream ~/tfp/tri/kit/gfx1151-native`；**5 个 CUDA 源就在树内**（`zig/kernels/cuda/…`）且 sha256 **全部命中 `SHA256SUMS`** ⇒ 同样不需要 git 历史 |

**结果**（`t_real` 需 checkpoint，未跑）：

| 测试 | 结果 |
|---|---|
| `t_basic` / `t_hc` / `t_route` / `t_index` | 127 / 132 / 147 / 194 PASS，**0 FAIL** |
| `t_attn` / `t_markov` / `t_gemm` / `t_wmma` | 72 / 65 / 17 / 2 PASS，**0 FAIL** |
| `t_cover`（无 GPU） | 40 PASS —— 每个录制/派生 launch 在 kit 里都有变体 |
| `t_native`（CUDA 移植文本核 + hipBLAS） | 45 PASS，**0 FAIL** |
| `t_hiprope` / `t_hipattn` / `t_hipindex` / `t_hiphc` | 40 / 33 / 26 / 59 PASS，**0 FAIL** |
| `t_hipgate` | **8 PASS / 6 FAIL**，见 §5.4.3（已归因：测试几何过期） |

合计 **1009 PASS / 0 FAIL**（不含 `t_hipgate`）。

**`t_hipgate` 的 6 个失败全部集中在 `aux.gate_logits`**（MoE router logits 的 HIP 版，用来替代 `x.float() @ gate_w.float().T` 的 hipBLAS 路径）：`max_abs ≈ 1.54e16`、`max_err_over_bound ≈ 8e17`、`nonfinite 0`，而**行不变性 6/6 PASS** ⇒ 确定性错误、不是竞态。已用**构建产出的规范对象**（`zig-out/native-hip/test/dsv41-kit/objects/823fcd6c…`，manifest 里的 `aux.gate_logits`）复跑，**同样失败** ⇒ 排除"我们手工 `--genco` 编错"这一项。该测试结尾还抛 `KeyError: 'layers.2.attn.indexer.weights_proj.weight'`（缺 checkpoint 导致）。

**判定**：Triton 侧（39 个入口核 + `_gemm`，202 变体）在本集群数值契约**全绿**；HIP 侧 12 个 `tf_ds_aux_*` 里 **gate_logits 一项存疑**，属上游待查项（不影响 T1 的"能构建、能跑 GPU"结论，但 T2 出首答后要核对 router 行为）。**该项已在 §5.4.3 归因：是测试 launch 几何过期，kernel 数值正确。**

#### 5.4.3 `t_hipgate` 归因：测试的 launch 几何过期，不是 kernel/平台问题（2026-12-15，2026-12-15 独立复核）

**现象**：6 个 FAIL 全在 `aux.gate_logits`，`max_abs` 恒为 **1.5365e16**、`nonfinite 0`、行不变性 6/6 PASS。

**根因（E1）**：

- `t_hipgate.build_of()` 给路由 build 返回 `(BM=64, BN=128)`，grid 算成 `((rows+63)//64, ne//128)`；而 kernel 侧是 `template <BM, BN, WM, WN> gate_logits(...)` 实例化 `gate_logits<128, 64, 4, 2>`，**映射写在代码里**：`r0 = blockIdx.x * BM, e0 = blockIdx.y * BN` ⇒ **每块 128 行 × 64 专家**，grid.y 应为 `ne//64`。测试给 `ne//128`，**只覆盖一半专家列**（ne=384 覆盖 192 列、ne=128 覆盖 64 列）。
- 未覆盖区就是测试自己的哨兵：`hip_gate()` 先 `out.fill(0x5A)`（`Buf.fill` = `hipMemset`），每个 float32 为 `0x5A5A5A5A`，即 1.53652e16 ⇒ **那片内存根本没被写**，不是算错。

**独立复核（判决性实验，`~/tfp/bin/gate_audit.py`）**——用**未打补丁的原始几何**跑，同时验证两个可证伪的预测：

| 用例 | A. 覆盖列 `[0, cov)` vs fp64 参考 | B. 未覆盖列 `[cov, ne)` 逐位等于哨兵 |
|---|---|---|
| rows=1, ne=384, cov=192 | 在界内（`max_err_over_bound` 0.0051） | **192/192** |
| rows=17, ne=384, cov=192 | 在界内（0.0087） | **3264/3264** |
| rows=64, ne=128, cov=64 | 在界内（0.0085） | **4096/4096** |
| rows=100, ne=384, cov=192 | 在界内（0.0084） | **19200/19200** |
| rows=512, ne=384, cov=192 | 在界内（0.0098） | **98304/98304** |

分界精确落在 `cov = (ne//128)*64`，一个元素不多一个不少；A 证明 kernel 算得对，B 证明另一半确实没写。**该结论不依赖任何注释，也不依赖"改了参数就过了"**。

**复核中纠正的两处说法**（此前记述不严谨，已更正）：

1. `max_abs` **不是原值**：`cmp_bound` 里它是 `max|got − ref|`（误差）。`0x5A5A5A5A` 转 double 是 `1.5365221879119872e+16`，而日志报 `…876e+16`/`…878e+16`，差的 4 就是参考值量级；edge-case 用例报到 `1.5365221879928188e+16` 更是因为 fp16 权重含 65504 量级、参考值更大。**"恰好等于哨兵"是错的措辞**，正确依据是上表的逐位比对。
2. 之前引用 kernel **注释**说明 128×64；实际已从代码本身（`e0 = blockIdx.y * BN` + 模板实参）确认，不再依赖注释。

**补充证据**：

- **对照实验**：只把 `BM/BN` 换成 128/64（数据、参考、容差一字未改），5 个随机用例全部 PASS，整块输出 `max_err_over_bound` 0.0088–0.0111、`max_abs` ≈1.7–2.1e-4。探针 `~/tfp/bin/gate_fix.py`。
- **反证**：同一文件里 `ne=32` 用例走 `FN32`（32×32），与 kernel `gate_logits<32, 32, 2, 2>` 本来就一致，它在原始日志里就是 PASS（`max_abs` 16.50）⇒ 排除平台、编译器与结构体 ABI。
- **换对象复跑**：把 `TRI_GATE_HSACO` 指向构建产出的规范对象（manifest 里 `aux.gate_logits` 的 `objects/823fcd6c…`），失败一字不变 ⇒ 排除"手工 `--genco` 编错"。

**成因（2026-12-15 用上游完整历史核实，此前的推断作废）**：主控已可直连 GitHub，clone 到工作区外 `D:\tmp\strixfold-pr`（**1108 个提交**，真实历史非 squash）。`git log -S` 与 `git log --follow` 的结果：

- `zig/kernels/hip/dsv41/aux_gate.hip` 全历史**只有一次提交** `4a424f2`（2026-10-28），创建时即为 `gate_logits<128, 64, 4, 2>`，源码里的 "p-pre2" 注释也在这次提交中，**此后未再修改**；
- `tools/dsv41-hip/tri/t_hipgate.py` 全历史也**只有一次提交** `5216b9c`（2026-10-28），创建时即为 `D, BM, BN = 5120, 64, 128`，**此后未再修改**；
- `git merge-base --is-ancestor 4a424f2 5216b9c` 成立 ⇒ kernel 先落地、harness 后落地；
- 历史上**从未出现过** `gate_logits<64, 128>` 之类的 tiling。

⇒ **不是"kernel 后来重调、harness 没跟上"的漂移，而是 harness 从第一次提交起就写错了几何**。此前依据 kernel 注释里的 "p-pre2" 做的"漂移"推断不成立，已更正。`tools/dsv41-hip/gates.json` 里仍无 `gate_logits` / `hipgate` 条目 ⇒ 该测试不在上游资格门里，所以错误一直没被发现。

**社区（E3）**：拉取上游 **98 条 issue/PR 标题**全文检索 `gate_logits` / `hipgate` / `wmma` **均无命中**——与"不是平台问题"的判断一致（若真是 gfx1151 WMMA 算错，会表现为跨形状的普遍回归，而不是随 grid 常量整齐地剩一半哨兵）。顺带检索到一条编译器侧的公开说明：`__builtin_amdgcn_wmma_f32_16x16x16_bf16_w32` 的 A/B 操作数类型是 `_ExtVector<16, short>` 而**不是** `__bf16`；本 kernel 传的是 `__bf16` 向量，**在我们这里结果正确**，故仅记录，不作根因。

**处置**：不擅自改上游树（`deploy_rank0.sh` 要求干净树）。本集群按「**测试漂移、kernel 数值正确**」记账；具体补丁与 PR 建议见 §5.4.4。

#### 5.4.4 补丁、验证与是否向上游提 PR（2026-12-15）

**补丁本体**（2 行，等价于改 `tools/dsv41-hip/tri/t_hipgate.py`）：

| 行 | 现状 | 应为 |
|---|---|---|
| 28 | `D, BM, BN = 5120, 64, 128` | `D, BM, BN = 5120, 128, 64` |
| 26 | `# ne a multiple of 128: 64 x 128 a workgroup, 256 threads` | `# ne a multiple of 64: 128 x 64 a workgroup, 256 threads` |

第 33 行 `build_of` 的 `FN32` 分支硬编码 `(32, 32, 128)`，与 `gate_logits<32, 32, 2, 2>` 一致，**不用动**。补丁文件已放在 B 站 `~/tfp/bin/t_hipgate.patch`（由 `diff -u` 生成，标签为 `a/`、`b/` 相对仓库根）。

**补丁的端到端验证**（不是 monkeypatch，是真改文件再跑原版测试）：

| 步骤 | 结果 |
|---|---|
| `git apply --check ~/tfp/bin/t_hipgate.patch` | **OK** |
| 套用后跑原版 `t_hipgate.py` | **0 FAIL / 14 PASS**（7 个 check + 7 个行不变性），原 6 个 FAIL 全部消除 |
| 剩余失败 | 仍是 `KeyError: 'layers.2.attn.indexer.weights_proj.weight'`——**缺 checkpoint**（需 211 GB 资产），与本缺陷无关 |
| 跑完 `git checkout -- tools/dsv41-hip/tri/t_hipgate.py` | `git status --porcelain` **0 行**，树干净 |

**本集群处置**：保持树干净是硬约束（`deploy_rank0.sh` 拒绝有未提交改动的树，且只有 `main` 上的 commit 能成为 `current`）⇒ **不要把补丁做成 `main` 上的本地提交**（会改变 bin-commit 身份并与上游 SHA 脱钩）。用「跑前 `git apply`、跑后 `git checkout --`」的临时套用方式，或直接用 `~/tfp/bin/gate_patched_full.py` 这类外部探针。

**是否向上游提 PR**：**建议提，但不阻塞 T2**。

- 依据（已核对上游最新 `main`）：从 raw 取到的 `main` 版 `t_hipgate.py` 第 28 行**仍是** `D, BM, BN = 5120, 64, 128`，`main` 版 `aux_gate.hip` **仍是** `gate_logits<128, 64, 4, 2>` ⇒ 缺陷在最新 main 依然存在。
- 成本：2 行 + 可复跑证据（`gate_audit.py`）。
- 风险：单维护者、仓库 0 release、29 个 open issue；且该测试**不在 `tools/dsv41-hip/gates.json`** 里，说明上游没把它当门禁，PR 可能长期无人处理。
- 建议路径：**先开 issue 确认不是"有意保留旧常量"**（他们 issue 区活跃），再提 PR。

**证据充分性边界**（避免把推断当结论）：

- 已充分（均可复跑）：几何不匹配（代码级）、未覆盖区逐位等于哨兵、覆盖区与 fp64 参考在界内、`ne=32` 反证、换规范对象复跑、补丁后 7/7（外部探针）与 0 FAIL / 14 PASS（真改文件）。
- 已解决（2026-12-15）：① **"为什么会漂"**——已用上游完整历史核实：两个文件各只有一次提交，harness 自创建起就与 kernel 不一致（§5.4.3），原先的"漂移"推断作废。
- 仍不充分：② 仅在 **B 站**验证（推理上与硬件无关，但无第二台实证）；③ 补丁后**依赖 checkpoint 的 8 组用例**（`real … weights_proj` 与 `routing()`）仍未跑；④ `ne` 非 64 倍数的契约未验证（属上游契约问题，非本缺陷）；⑤ `lean_check.py` 的基线是在 B 站 tarball 树上量的（959 files / 2324 problems）——主控**无法在本地重跑**，见下。

**PR 准备（主控侧，2026-12-15，只读部分已完成）**：

- `git ls-remote` 确认上游 HEAD = `89dd6b715f69d6d56035bcca03f87a040d91db54`，与 B 站取证所用归档同一提交；`gh` 已登录 `StormstoutLau`（scope 含 `repo`），git 身份为 `92368281+StormstoutLau@users.noreply.github.com`（符合 CONTRIBUTING 的公开身份要求）。
- **Windows 无法检出该仓库的工作树**：`zig/kernels/hip/dsv41/aux.hip`（`AUX` 是保留设备名）与 `zig/tests/server/golden/tools/choice-{"type": …}.json`（含 `"` 与 `:`）都无法创建；`git checkout -f` 与 `sparse-checkout` 均失败。因此**不要指望在主控上跑套件或 `lean_check.py`**，这两项仍以 B 站为准。
- 本地 PR 提交用 **git plumbing** 构造（不依赖工作树）：`read-tree` 需加 `-c core.protectNTFS=false`，再 `update-index --cacheinfo` + `write-tree` + `commit-tree` + `update-ref`。已生成：
  - 分支 `fix/t-hipgate-launch-geometry`
  - commit `69862b875aa46c3f31d10297d3fc4b1a6247a7b6`（parent `89dd6b71…`，作者为上述 noreply 身份）
  - 信息：`dsv41 tri: t_hipgate launches the router gate with a 64 x 128 grid while aux_gate.hip tiles 128 x 64`
  - diff 恰好 2 行。
- **PR 已提交（2026-12-15）**：
  - fork `StormstoutLau/StrixFold`，分支 `fix/t-hipgate-launch-geometry`，commit `69862b875aa46c3f31d10297d3fc4b1a6247a7b6`；
  - PR **#100**（`https://github.com/Shoestring-dev/StrixFold/pull/100`），base `main`，**1 file changed / +2 / −2**，state `OPEN`，非 draft；
  - 正文按 `.github/pull_request_template.md` 写四段（What this changes / Receipt / Commit history / Checklist），**Checklist 第 6 项如实留空**并注明"未新增测试；既有测试改前 6 FAIL、改后 0 FAIL"；
  - 提交身份 `StormstoutLau <92368281+StormstoutLau@users.noreply.github.com>`，无 co-author trailer；正文不含机器名、本地路径或内网地址。
  - **未单独开 issue**：CONTRIBUTING 只要求"新 family / backend / arithmetic 改动前先开 issue"，本次属测试 harness；正文里保留了"若该 build 另有几何意图请告知"的问句。
- **2026-12-15 21:10 复核（PR 动态 + #101 范围）**：PR **#101**（dturini12，1214 支持，5 commits / 14 files）改的全是**输入工具链**（`prepare_inputs.sh`、`verify_inputs.py/.sh`、`locks/nixlab-1214-307f7d7c.json`、`docs/DEEPSEEK-1214.md` 等），**不含** `tools/dsv41-hip/tri/t_hipgate.py` 与 `zig/kernels/hip/dsv41/aux_gate.hip` ⇒ **不修本缺陷**；上游 `main` 这两个文件仍为 `D, BM, BN = 5120, 64, 128`（L28）与 `gate_logits<128, 64, 4, 2>(a)`（L157）。`main` 仍停在 `89dd6b71`（最后提交 2026-11-25）⇒ 与我们的 pin 一致、**无 rebase 风险**；**PR #100 创建 24 h+ 仍 `open` / `mergeable_state=clean` / 0 review / 0 comment**；#101 head 已到 `4be55669`（最后 `01:51Z`），本地 `~/tfp/src/TensorFold-1214` 的 `a58d64d` 提交信息即 "import upstream PR #101 head 4be55669" ⇒ **已同步、无增量**。社区评论指出 **`LibertAIDAI/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw`** 存在，实测 **69 文件 / 196.6 GiB、与 nixlab 仅 9 个同名（5 个同字节）**、`config.json`/索引/`quantization_config.json` 均不同 ⇒ **不是 nixlab 的替代**（换它须重做 lock）。另：**#102**（server 图片占位符转义）今日创建、**#96**（"bunch of improvements"，100+ 文件，含 dsv41-hip 的 DMA/RDMA/prefill）持续更新，均未合并。⇒ 本地 1214 树仍须套 `~/tfp/bin/t_hipgate.patch`。

#### 5.4.5 资产下载与校验（T2 前置，2026-12-15 在 B 站完成）

**目标与 pin**（与 `tools/dsv41-hip/source_lock.json` 一致）：

| 仓库 | revision | 落点 | 文件数 | 字节（实测） |
|---|---|---|---|---|
| `LibertAIDAI/DeepSeek-V4.1-Flash-1017-EXL3-2.9bpw` | `c178a01284fc5c0e859d8668cffaac81ca8f4042` | `~/models/tf-port/libertai-2.9bpw` | 66 | 210,819,043,909（196.3 GiB） |
| `deepseek-ai/DeepSeek-V4.1-Flash-1017`（仅 Engram 分片 47/48） | `1bae0e1088993b9b82de08f59de5be5a34e42170` | `~/models/tf-port/ds1017-1bae0e10` | 2 | 203,073,077,576（189.1 GiB） |
| **合计** | | | 68 | **413,892,121,485 B（385.5 GiB）** |

**结果（E1，2026-12-15 10:1x–10:2x 实测）**：

- `aria2c` 已自行退出，无残留 `*.aria2` 控制文件 ⇒ 全部任务终结；`du -sb` 两目录合计 **413,892,121,485 B**，与清单**逐字节相等**。
- 逐文件字节核对（脚本 [check_sizes.py](file:///d:/RPC/tmp/check_sizes.py) 按 HF API `siblings[].size` 比对）：**ok=68 / mismatch=0**。23 个无 `lfs.sha256` 的小文件（`config.json` 3,628 B、`quantization_config.json` 54,653,012 B、`tokenizer.json` 6,367,257 B、`exl3_k_map.json` 1,409 B、`encoding/*` 等）靠该项兜住。
- `MISSING` 81 条**全部属 Engram 仓库**（上游只要分片 47/48，其余 46 片与 index/tokenizer 本就不取）；**checkpoint 仓库零缺失**。
- `aria.log` 中 44 条 `ERR` 均为同一类无害告警：aria2 发现文件已存在但缺 `.aria2` 控制文件而主动取消（早前 `hf` 留下的完整副本），随后按清单重下并全部落 `|OK|` 收据。
- sha256 校验：**48/48 全部「成功」，0 FAILED**（`~/tfp/dl/verify.log`，49 行含末尾 `ALLDONE`；耗时约 5 min，读取 385.5 GiB）。

**为什么不用 `hf download`（E1 实测，2026-12-15）**：

- B 站**没有 HF token**（匿名），`hf download` 走 Xet 通道：checkpoint 仅 **3.3 MB/s**；Engram 两小时只落了 67 MB 后**完全停滞**（`~/.cache/huggingface` 30 s 内增长 0 字节），日志出现 "used a large amount of egress … downloads will be throttled or blocked" 的配额提示。
- 同一组 URL 用普通 HTTP Range：单流 **8.87 MB/s**（206），8 连接 aria2c 单文件 **18 MB/s**。
- ⇒ 改用 **aria2c 多连接**（`-x8 -s8 -k1M -c -j2`），实际聚合 **24–26 MB/s**（约为 `hf` 通道的 7–8 倍）。`hf` 的残留 partial（各仓库目录下的 `.cache/huggingface/download/*.incomplete`）已清理。

**校验不依赖下载器自报**：清单由脚本 [fetch_assets.py](file:///d:/RPC/tmp/fetch_assets.py) 从 HF API 的 `lfs.oid`（sha256）生成，落在 `~/tfp/dl/sha-<tag>.txt`；checkpoint 66 个文件里 **46 个有 lfs sha256**（其余为 config/tokenizer 等小文件），Engram **2/2** 有。下载完成后：

```sh
cd ~/models/tf-port/libertai-2.9bpw && sha256sum -c ~/tfp/dl/sha-libertai-2.9bpw.txt
cd ~/models/tf-port/ds1017-1bae0e10 && sha256sum -c ~/tfp/dl/sha-ds1017-1bae0e10.txt
```

**运行与观测**：`pgrep -af aria2c`（PID 单进程，`-j2` 两文件并行）；进度 `du -s --block-size=1M ~/models/tf-port/*`；日志 `~/tfp/dl/aria.log`；中断后重跑同一条 `aria2c -i ~/tfp/dl/list-all.txt …` 即断点续传（`-c` + `.aria2` 控制文件）。

**磁盘预算**：下载前 `/` 可用 **977 G**，完成后 **550 G**（占用 420 G 与清单口径一致）；后续 `prepare_inputs` 再写 212 GB 仍余 ~338 G。`/` 与 `/data` 同一文件系统，不与现役模型目录共享路径。

**风险**：① 匿名下载受 HF 配额策略约束 —— 本次实际未触发硬限（`hf` 报过配额提示，aria2c 走普通 Range 未受限），**风险已证伪**；② 两文件并行 + 8 连接对上行有压力，若影响其他服务可把 `-j2` 降为 `-j1`/`-x4`（**未触发**）；③ 磁盘只剩 ~60% 时不宜再开 Engram 之外的资产（当前 550/1.8T 可用，余量充足）。

#### 5.4.6 内存准入账（T2 前置：会不会 OOM，源码公式 + B 站实测代入）

> **一句话**：单站单 rank **不会 OOM**，且它有一道 **fail-closed 准入闸**——内存不够是**拒绝启动**（报一行可读的错），不是跑起来再被内核杀。

**三道闸，按触发顺序**（前两道是拒绝启动，第三道是驱动分配失败）：

| # | 闸 | 判据（源码/配置） | B 站实测代入 | 结果 |
|---|---|---|---|---|
| 1 | `serve_idle` 空闲检查 | `MemAvailable ≥ PEAK_GIB + 8`（`serve.conf` 的 `PEAK_GIB=101`，即 8K context / 1 stream 的 rank 峰值） | MemAvailable **121.08 GiB** vs 需 **109** | **过，余 12.1 GiB** |
| 2 | 权重准入 `room` | `room = min(MemAvailable − reserve, MEMORY_LIMIT_GB − held)`；`reserve = max(4 GiB, MemTotal/10)` | `121.08 − 12.49 = 108.58` vs 权重 **98.17 GiB** | **过，余 10.4 GiB** |
| 3 | GTT 硬上限 | `/sys/class/drm/card1/device/mem_info_gtt_total` | **117.19 GiB** vs 权重 98.8 + KV 2.5–2.8 = 101.3–101.6 | **过，余 15.6–15.9 GiB** |

- 闸 1 与闸 2 的代码位置：`tools/dsv41-hip/serve_lib.sh` 的 `serve_idle`（`avail -ge PEAK_GIB + 8`）、`zig/src/native/hip.zig` 的 `pool()`（集显取 **MemAvailable** 而非 GTT 做 `free`）与 `zig/src/native/cuda_memory.zig` 的 `Pool.room` / `reserveBytes`。
- **口径要点**：集显是 unified memory，引擎把 `/proc/meminfo` 的 **MemAvailable 当"显存可用"**；因此 `buff/cache`（当前 110 GiB 的模型页缓存）**不占额度**，真正扣额度的是别的引擎的常驻匿名内存。

**三个可钉的旋钮（都不必改，先记录默认值）**：

| 旋钮（`serve.conf` 键 → 环境变量） | 默认 | 在本集群的含义 |
|---|---|---|
| `PEAK_GIB` → `PEAK_GIB`（`serve_lib.sh` 读） | **101** | 闸 1 的基数；CONTEXT 8192 / 1 stream 的实测峰值。改大才会让闸 1 更严 |
| `MEMORY_LIMIT_GB` → `TENSORFOLD_HIP_MEMORY_LIMIT_GB` | **110** | 闸 2 的上限项。当前 `room` 由 `MemAvailable − reserve`（108.58）决定、**未触及 110**，故不必改 |
| `MEMORY_RESERVE_GIB` → `TENSORFOLD_MEMORY_RESERVE_GIB` | **空**（引擎取 `max(4, MemTotal/10)` = **12.49 GiB**） | 给宿主的保留量。上表已按默认值算过；调小它只会让 `room` 变大，风险不对称，**不建议动** |

**一处易误判：Engram 的 203 GB 不进内存**。`zig/src/families/dsv41/engram_aio.zig` 用 **Linux AIO + `O_DIRECT`**，按行取 4 KiB 对齐 span 到 slot ring（`slot = 2 * 4096`）。所以 203 GB 是**盘上常量**，既不占 GTT 也不占匿名内存；若把它算进内存需求，会得出"必然 OOM"的错结论。

**两种"单机"必须分清**：

| 读法 | 结论 |
|---|---|
| 单站、**单 rank**（T2 加载稳定性测试要做的） | **不会 OOM**：三道闸余量分别为 12.1 / 10.4 / 15.6 GiB |
| 单站塞**两个 rank** | **不可能**：196 GiB 权重 vs `room` 108.58、GTT 117.19 ⇒ 闸 2 直接拒绝（仍不是 OOM） |

**加载后宿主余量（推算）**：GTT 吃 101.3–101.6 GiB 走的是系统内存，故 MemAvailable ≈ `121.08 − 101.6` ≈ **19.5 GiB**，高于上游 8 GiB 地板 11.5 GiB；上游 124 GiB 机器同口径实测 18.36–20.45 GiB，**推算与实测一致**。

**真正的风险不是 OOM**：

1. **load wedge**（上游 stock 内核复现过的 SVM restore livelock）——这才是「连续 3 次干净加载」门禁要测的对象，见 §6 R4。
2. **本集群 GTT 比上游薄 4.5 GiB**：本机 `mem_info_gtt_total` 117.19 GiB，上游 `hipMemGetInfo` free 121.66 GiB；上游 device plan 上限 104.6 GiB、margin 17.1，本集群需 101.6、余 15.6 ⇒ **仍在线但更薄**。
3. 窗口内若 halogen 在跑（~72 GiB 常驻），MemAvailable 掉到 ~50 ⇒ 闸 1 / 闸 2 拒绝启动（**不是 OOM**），这正好把「与生产互斥」变成一条硬判据。

**加载时应同挂的收据**：上游 `tools/dsv41-hip/qual/memledger.py`（1 Hz）判据为「引擎无 swap-out、无 OOM/`memory.max` 事件、MemAvailable 从不低于 8 GiB、记录 load 后 GTT」。它既是安全网，也正好产出 T2 门禁要的证据。

#### 5.4.7 单机加载实测（T2 加载门，2026-12-15 B 站，rank 1 单独加载）

> **一句话**：**单站单 rank 加载成功且不 OOM** —— 106 GB rank cache 以 **3.2 GiB/s** 落地，GTT 稳态 **99.98 GiB**，MemAvailable 最低 **17.33 GiB**，OOM 事件 0。加载完成后进程停在 `SYN-SENT → 10.40.0.1:29620` 等 rank0（TP2 的对端），所以 `loaded_s` 未打印——**这是预期，不是失败**。

**跑通的前置链**（全部在本轮完成）：

| 步骤 | 命令 | 结果 |
|---|---|---|
| host 工具 | `zig build install`（T1 已做） | `zig-out/bin/{tf-dsv41-rank-cache,tf-dsv41-check}` |
| inputs venv | `python3.13 -m venv ~/venvs/tfp-inputs` + `pip install --no-deps --require-hashes -r requirements-inputs.lock.txt --extra-index-url https://download.pytorch.org/whl/cpu -i <清华>` | torch `2.9.0+cpu`、numpy `2.3.5`、tokenizers `0.22.1` 全对 |
| 生成 inputs | `prepare_inputs.sh <checkpoint> <engram> ~/models/tf-port/inputs-tp2-c178a012` | **pass**，54 min 14 s，198 G / 18 文件 |
| rank1 校验 | `verify_inputs.sh … 1 … $H` | **pass**，27 min，12 项全 pass |
| 部署 | `deploy_rank0.sh --host local --native zig-out/native-hip --bin-commit $C --ds-kit … --integ main` | `~/tfp/deploy/8f08b46b796d`，只读，`current` 已切 |
| 加载 | `serve-rank1.sh start`（`RUN_ID=load-t2`）+ `memledger.py sample …` | 见下表 |

- `prepare_inputs` 关键数：`inputs_manifest.json` sha256 **`35cdd10e…97adf3`**；`rank0of2-07aebb3f372c40cfc047.bin` **106,204,316,135 B**、`rank1of2-4f1433d690cae303f7ce.bin` **106,204,743,320 B**（合计与 §5.4.5 的 211 GB 口径一致）；写入实测 **136–242 MB/s**，后段 13 min 是全文 byte-check + 清单哈希（读约 424 GB）。

**加载实测（`~/tfp/run/load-t2/mem.jsonl`，1 Hz）**：

| 量 | 实测 | 对照 §5.4.6 |
|---|---|---|
| rank cache 读取 | 95.1 GiB / **29.4 s ≈ 3.2 GiB/s** | — |
| **GTT 加载后** | **99.98 GiB**（107,348,643,840 B），稳态不涨 | 预估 101.3–101.6；上限 117.19 ⇒ 余 17.2 |
| **MemAvailable 最低 / 稳态** | **17.33 GiB / 20.96 GiB** | 预估 ≈19.5；地板 8 ⇒ 余 9.3 |
| OOM / `oom_kill` / `memory.max` | **0 / 0 / 0** | ✅ |
| 换出 | **192,038 页 ≈ 750 MB**（`no_swap_out: false`） | ⚠️ 见下 |
| 结束后 | `SYN-SENT 192.168.10.32:34334 → 10.40.0.1:29620` | 等 rank0，符合 TP2 |

- `memledger summary` 的 `pass: false` 是**阶段标注造成的**：没进 warmup 阶段，`gtt_loaded_gib` / `rank_rss_loaded_gib` 为 `null`，两条 check 必然 false；有意义的四条里 `mem_available_floor_8gib: true`、`no_oom_or_max_events: true`。
- **换出 750 MB 是真实信号**：GTT 吃到 100 GiB 时内核开始回收，印证「本机 GTT 比上游少 4.5 GiB」的薄余量。8 GB swap 结束时只占 313 MB，未失控；但若开 `STREAMS>1` 或更长 `CONTEXT` 需重新过一遍这笔账。

**连续 3 次干净加载（12:38–12:48，同一配置，每次跑到 GTT 稳定即停）**：

| 次 | start_rc | 到 GTT 稳定 | GTT 峰值 | 停后 GTT | MemAvailable 最低 | 换出页 | OOM kill | 日志 |
|---|---|---|---|---|---|---|---|---|
| 1 | 0 | 238 s | 99 GiB | **0 GiB** | 18.44 GiB | **0** | 0 | `95.1 GiB … in 30.1 s` |
| 2 | 0 | 61 s | 99 GiB | **0 GiB** | 17.05 GiB | **0** | 0 | `95.1 GiB … in 30.7 s` |
| 3 | 0 | 89 s | 99 GiB | **0 GiB** | 18.46 GiB | **0** | 0 | `95.1 GiB … in 30.5 s` |

- 三次 expert cache 读取耗时几乎一致（**30.1 / 30.7 / 30.5 s**），GTT 峰值与稳态都钉在 **99 GiB**，停后立刻回落到 0 ⇒ **无泄漏、无残留**。
- 第一次 238 s 是冷页缓存下的首触（发生在 `verify_inputs` 之后），后两次 61 / 89 s。
- **换出页三次都是 0**：§5.4.7 首轮观测到的 750 MB 是一次性状态（紧跟生成/校验之后），非稳定行为——这条更正回「加载不触发换出」。
- 内核日志同期只有 teardown 的 `Freeing queue vital buffer … queue evicted` 与一条 `kfd_process_wq_release` 占用 CPU >10 ms 的调度提示；**没有 SVM restore livelock、没有 GPU reset、没有 hang** ⇒ 上游在 stock 内核上遇到过的 load wedge 在本集群 6.17 上**三次均未复现**。

**两个必查的坑（本轮踩到并解决）**：

1. **`serve_spawn` 用 `env -i` 起进程**，环境是白名单，本机 `/opt/rocm` 仍指 7.2.4、`libamdhip64.so.7` 未进 `ldconfig`（§0 第 10 条）⇒ 必须从外面注入。上游留了 `WRAP$RANK` 钩子（`env -i … <wrap> <cmd>`），但**值不能带空格**：`WRAP1=env LD_LIBRARY_PATH=/opt/...` 会被 bash 解析成「`WRAP1` 只赋 `env`，后半截当命令执行」，静默失效。正解是单 token 的包装脚本 `WRAP1=$HOME/tfp/bin/hip-env.sh`（内容 `exec env LD_LIBRARY_PATH=/opt/rocm/core-10.0/lib "$@"`）。
2. **缺库时不会报加载错误**：`tf-dsv41-lanes` 对 `libamdhip64` 是 **`dlopen`（`ldd` 里没有 amdhip/hsa 条目）**，找不到就退化成 `error: DriverUnavailable`——很容易误判成"驱动坏了"。看到这个错先查 `LD_LIBRARY_PATH`。

**仍未关闭**：`loaded_s` 与"双机首答"要求完整走在曲线的 rank；单机只能验到「权重全落 GTT 且稳定、三次无 wedge」。真正的加载门需要 rank0 就位（C 站 rsync `rank0/` 106 GB + 同部署）。

#### 5.4.8 目标拓扑改为 **A-B 单缆**（2026-12-15 决策变更，取代 §5.6 的 B+C 推荐）

**决策（用户 2026-12-15 给出，优先级高于本文此前的推荐）**：

1. **C 站退出双机集群的候选**：C 的 USB4 口规格只到 Gen2 级（§3.2 已证），且 **C 上的 DeepSeek-V4.1-Flash-1017 资产已删除**。后续目标对是 **A（node0/rank0）+ B（node1/rank1）**。
2. **先打通 A-B 单缆**（现有那根 Gen3 线），再试双缆（把 A-C 或 B-C 的那根挪给 A-B）。
3. **性能达标后把 C 从 USB4 环网摘除**，需要时再手动接回。⇒ 本文 §5.6 的「B-C 推荐」**作废**，改为「A-B 优先」。

**A 站是否具备 node0 条件（2026-12-15 E1 实测）**：

| 项 | 实测 | 判定 |
|---|---|---|
| 磁盘 | `/` 可用 **930 G**（2026-12-15 13:05） | ✅ 需 520 GB |
| 内存 / GTT | 124 GiB / 117.2 GiB | ✅ 与 B 同档 |
| ROCm | `/opt/rocm/core-10.0` 并列，`libamdhip64.so.7` 在；`/opt/rocm` 仍指 7.2.4 | ✅ 与 B 同构 |
| 工具链 | zig 0.17.0、Python 3.13.18、ninja 1.11.1 | ✅ T1 已装 |
| 端口 | 8080 / 8095 / 18080 / 29620 全空闲 | ✅ 窗口干净 |
| **MTU** | `thunderbolt0/1` 原为 **9000** | ❌ 已改 **1500**（见下） |

**已执行的步骤（2026-12-15 13:00–13:25）**：

| # | 动作 | 结果 |
|---|---|---|
| 1 | A/B 的 `thunderbolt1`（10.10.10.1 ↔ .2）MTU 9000 → **1500** | 两侧生效；`ping -M do -s 1472` 通、0% 丢包、0.15 ms |
| 2 | `deploy_rank0.sh --host 192.168.10.33 --native … --ds-kit … --integ main` | A 上 `~/tfp/deploy/8f08b46b796d`（只读），`current` 已切 |
| 3 | A 建 `~/venvs/tfp-inputs`（Python 3.13 + 锁文件） | torch `2.9.0+cpu`、numpy `2.3.5`、tokenizers `0.22.1`，`pip check` 无冲突 |
| 4 | B→A 搬 520 GB（`libertai-2.9bpw` + `ds1017-1bae0e10` + `inputs-…` 去 `rank1/`） | **20 min**（约 430 MB/s），13:24:31 收尾 `rc=0`；A 上 197G/190G/100G GiB |
| 5 | A 装 CPU 工具与包装脚本 | `~/tfp/bin/{tf-dsv41-check,tf-dsv41-rank-cache,hip-env.sh}` |
| 6 | A 的 `pair.conf`（与 B 同路径 `~/tfp/run/conf/pair.conf`） | `MASTER_IP=10.10.10.1`、`RANK0_HOST=192.168.10.33`、`RANK1_HOST=192.168.10.32`、`TP_STRIPE=`（空）、`COLL_PROXY_STRIPE_KIB=0`、`WRAP0/WRAP1=$HOME/tfp/bin/hip-env.sh`、`BUNDLE_SHA256=35cdd10e…` |
| 7 | A 的 `verify_inputs.sh … 0 …`（`TFP_BIN=$HOME/tfp/bin`） | 13:25 起，约 27 min |

**单缆必须改的三处**（与 §5.6 的双缆口径相反，务必注意）：

- `TP_STRIPE=` **留空**（默认 `10.40.1.1` 指第二根线，单缆下不存在）
- `COLL_PROXY_STRIPE_KIB=0`（否则第二个 proxy 线程指向不存在的条带链路）
- `MASTER_IP` 指向**现有 A-B 线**的 rank0 地址 `10.10.10.1`，而不是上游示例的 `10.40.0.1`；两侧 MTU 必须 1500

**下一步（1214）**：上游 PR **#101**（`dturini12:deepseek-1214`，open）新增 `TFP_INPUT_LOCK` / `--lock` 与 `locks/nixlab-1214-307f7d7c.json`，可服务 **nixlab EXL3 2.9bpw 的 1214**（`307f7d7c`）+ 1214 Engram（`1589ebaa`），**引擎代码不变**。已定：先 1017 打通 A-B，再切该 PR 分支构建输入工具并重建 inputs（1214 的**视觉塔已重训**、Engram 必须用 1214 自己的分片）。

**A-B 单缆首答：成功（2026-12-15 13:47，`RUN_ID=ab-1`）**

```
both ranks: deploy 8f08b46b796d, kit fbb2a7e86c8b, config 0e99f2287e54, collectives tcp (proxy)
rank 1 linked: {"loaded_s": 45.6, "pool": 8192, "context": 8192, "drafts": true, "arena_used": 3266755024}
{"reply": "The capital of France is Paris.", ..., "wall_s": 0.378, "completion_tok_per_s_wall": 21.17}
ready: http://127.0.0.1:18080   （rank0 在 A，服务只绑 127.0.0.1）
```

| 项 | 实测 | 对照 |
|---|---|---|
| rank1 `loaded_s` | **45.6 s**（pool 8192、drafts on、arena 3.27 GB） | 单机加载 30 s 读取 + 支撑结构 |
| 首答 | "The capital of France is Paris."，**0.378 s / 8 tokens** | — |
| code 400 tok | **64.27 tok/s** decode，TTFT 0.24 s | 上游 M5 单缆 76.4 / 本方案 T3 目标 ≥60 ⇒ **达标** |
| prose 400 tok | **38.9 tok/s** | 上游单缆 40.5–42.4 |
| prefill 1818 tok | **940.1 tok/s**，TTFT 1.93 s | 上游单缆 1,085–1,245 / 本方案目标 ≥1,000 ⇒ **略低** |
| GTT（A / B） | **103.0 / 103.3 GiB** | 单机 99.98；+3.3 来自 arena（drafts+pool）；上限 117.19 ⇒ 余 ~14 GiB |
| MemAvailable（A / B） | **17.2 / 18.1 GiB** | 地板 8 ⇒ 余 ~10 GiB |
| 中文对话 | "我是DeepSeek，由深度求索公司创造的AI助手…"（21 tokens，stop） | 文本面正常 |

- **T2 判定：通过**（两 rank 同 commit / 同 kit / 同 config，`loaded_s` 打印，`/health` ok，探针命中 `Paris`）。
- **T3 判定：初值达标**（见下「安静窗口复测」）。
- 服务当前仍在运行（`~/tfp/run/serve/ab-1`，`first_light.sh down` 可停）；停之前两站各占 ~103 GiB GTT，**halogen / RPC 不能同时起**。

**安静窗口复测与 STREAMS 对照（2026-12-15 14:0x–14:1x）**

先说一个坑：上游的 `qual/qual_bench.sh` 需要 **creator prompt set** `~/tfp/qual/bench/creator/prompts-v1.json`（recipe `9fa230d3`），本集群没有这份资产 ⇒ 直接跑会以 `no …/prompts-v1.json` 退出。改用两条不依赖它的路径：**`first_light.sh up` 自带的 BENCH**（3 个固定用例，且它自己会调 `QUIET_BIN` 开安静窗口）+ 自写的并发客户端 [conc.py](file:///d:/RPC/tmp/conc.py)（`N` 路并发投递、按总 tokens/墙钟算 delivered）。另外补了 `~/bin/halo-quiet`（`on|off TAG`：记录 loadavg 与本机前 5 名 CPU 进程，发现非引擎进程 >20% 时记 WARN），两站都装了。

| 配置 | loaded_s | code | prose | prefill 1818 tok |
|---|---|---|---|---|
| **S=1 首轮（非安静窗口）** | 45.6 | 64.27 | 38.9 | 940.1（TTFT 1.93） |
| **S=1 安静窗口**（`q-s1`） | 44.1 | **65.63** | **39.73** | **1,072.9**（TTFT 1.69） |
| S=4（`q-s4`，同一时刻） | 41.8 | 62.83 | 39.13 | 973.4（TTFT 1.87） |

- **安静窗口把 prefill 从 940 抬到 1,073（+14%）**，恰好跨过 T3 的 ≥1,000 门；decode 65.63 ≥ 60 也仍达标 ⇒ **T3 两项门在 S=1 单缆下均通过**。
- 首轮偏低的原因可解释：那次 `uptime` 显示 load 2.95，是 520 GB rsync 与 `verify_inputs` 的余温。

**并发对照**（同一提示集，`max_tokens=200`，A 站本地投递）：

| 服务配置 | 并发数 | delivered tok/s | 单请求 tok/s |
|---|---|---|---|
| STREAMS=1 | 1 | 56.1 / 56.4 | 56.1 |
| STREAMS=1 | 4 | **40.1**（排队） | 8.1–35.2（严重不均） |
| STREAMS=4 | 1 | 55.9 / 56.7 | 55.9 |
| STREAMS=4 | 4 | **56.3 / 61.3** | 13–25 |

- **STREAMS=4 相对 STREAMS=1 的收益只有 +4~9%**（58.8 均值 vs 56.4），且单请求被摊薄到 13–25 tok/s ⇒ 该配置是**计算/集合通信受限**，不是排队受限；`STREAMS=1` 下 4 路并发反而掉 29%（排队）。
- 与上游 8 chats 107.96 tok/s 的差距，主要来自 context（本文 8K vs 上游 1M+）与未调优，**不构成单缆的结论**。

**双缆实测（2026-12-15 14:44 接线，15:0x 测；C 已摘出环网）**

物理：把 A-C 与 B-C 两根从 C 端拔下，其中一根改接 **A `thunderbolt0` ↔ B `thunderbolt0`**；两根都协商到 **20.0 Gb/s/lane（Gen3 40G）**，`dmesg` 里两端互见主机名。地址：链路 1 仍是 `10.10.10.1/2`，链路 2 新建 **`10.10.13.1/2`**，两侧 MTU 1500，1472 B DF ping 双向 0% 丢包（0.11–0.18 ms）。配置 `pair-dual.conf`：`TP_STRIPE=10.10.13.1`、`COLL_PROXY_STRIPE_KIB=16`，config sha `3674440ca3e1`。

| 口径 | 单缆 | **双缆（两次）** | 变化 |
|---|---|---|---|
| code 400 tok | 65.63 | **66.66 / 67.02** | **+1.6~2.1%** |
| prose 400 tok | 39.73 | **40.72 / 40.83** | **+2.5~2.8%** |
| prefill 1818 tok | 1,072.9（TTFT 1.69） | **1,282.5 / 1,265.9**（TTFT 1.42） | **+18.0~19.5%** |
| `loaded_s` | 44.1 | 41.5 / 41.6 | −2.5 s |

- **第二根线确实在承载流量**：`rank1.log` 的 `cable2` 计数在双缆下从 0 → 261 → 8,265 → 26,504 递增，而单缆那次全程 `cable2 0`。不是"配了没用"。
- 与上游口径对照：**prefill +14~16% 的预期被超过（+19%）**，**decode +6~7% 未达（只 +2%）** ⇒ 条带化主要吃到的是 prefill 的批量 gather，decode 的单 token 集合通信量小、摊不开。
- **T3 目标全部跨过**：code 66.8 ≥ 60、prefill 1,274 ≥ 1,000。

**C 站已摘出 USB4 环（2026-12-15）**：C 的两根线都已离开，只剩 LAN `192.168.10.37` 管理面；A 的 `thunderbolt0` 原 `10.10.12.1` 与 B 的 `thunderbolt0` 原 `10.10.11.1` 已撤，`inventory/net.yaml` 与 `usb4` 门禁需同步（新地址 `10.10.13.0/24` 未登记）。回退到三角环＝再拔一次。
> **现状注记（2026-12-16）**：`inventory/net.yaml` v3 与 `usb4` 门禁已按 A-B 双缆真值同步（`10.10.10.0/24` + `10.10.13.0/24`，MTU 1500；C 仅 LAN），`check_usb4` 通过。**三角环并非不可逆**：若遇大文件同步（需要 A-C/B-C 链路）或三站 TP/张量并行加载更大模型试验，可手动切回三角环（重接线 + 恢复 net.yaml 三段/routes + A/B/C 旧地址/路由；若 C 重新作 RPC worker 还需同步 B 站 `nodes.env` 的 C 节点并确认可达/超时）；详见手册 §1.1 与 net.yaml 头注。

**同物理状态下的单/双缆 A/B（第二根线插着，只切 `TP_STRIPE`）**

prefill 随长度（`max_tokens=1`，墙钟近似首 token 时间，自写 [longbench.py](file:///d:/RPC/tmp/longbench.py)）：

| prompt tokens | 单缆 | 双缆 | 提升 |
|---|---|---|---|
| 1,562 | 1,009.6 | **1,150.9** | **+14.0%** |
| 3,113 | 1,135.3 | **1,299.3** | **+14.4%** |
| 5,827 | 1,199.1 | **1,432.6** | **+19.5%** |

- 与上游「单缆→双缆 prefill +14~16%」的口径**吻合**，且**随 prompt 变长而放大**（条带化对批量 gather 才有意义）。
- 单缆 5,827 tok 的 1,199 与 `first_light` 的 1,818 tok 1,032 自洽（短 prompt 有固定开销）。

并发（同一提示集、`max_tokens=200`、A 站本地投递）：

| 配置 | 1 路 | 4 路 delivered |
|---|---|---|
| 单缆 S=1 | 56.1 / 56.4 | 40.1（排队） |
| 单缆 S=4 | 55.9 / 56.7 | 56.3 / 61.3（均 58.8） |
| **双缆 S=4** | 56.2 / 60.6（均 58.4） | **63.2 / 66.4（均 64.8）** |

- 双缆把 4 路 delivered 从 58.8 抬到 **64.8（+10%）**，单路基本不变 ⇒ 收益集中在**多流/长 prefill**，单路 decode 仍是计算受限。
- 双缆下 4 路仍只有 64.8，而 8 路的上游 107.96 需要更大 context 与调优，本文不作等价比较。

**900 s 长时间稳定性（2026-12-15 15:09–15:24，双缆 + S=4，4 路持续压）**

| 量 | 结果 |
|---|---|
| 时长 / 并发 / max_tokens | 903.3 s / 4 / 128 |
| 请求 | **666 OK，0 错误**（error_rate 0.0） |
| 吞吐 | **73.09 delivered tok/s**，0.737 req/s，66,024 tokens |
| 延迟 | p50 **4.94 s**、p95 **8.40 s**、max 9.10 s（含 128 token 生成本身） |
| GTT | A 110,645,100,544 → 110,648,500,224（**+3.4 MB**）；B +5.4 MB ⇒ **无增长/无泄漏** |
| MemAvailable | A 18.13 → 17.94 GiB |
| USB4 链路 | `rx_missed / rx_err / tx_err / rx_drop / tx_drop` 四条计数**全程增量为 0**（`tx_dropped` 的 8–15 是历史值，未变） |
| TCP | `TcpRetransSegs` **A +9,100 / B +215**；`TCPLostRetransmit` +128 / +38；`TCPTimeouts` +117 / +89 |

- **零请求错误、零链路丢帧、内存曲线平** ⇒ 15 分钟持续负载下服务稳定，符合 T3 的「900 s soak 无 500/超时」。
- **重传严重不对称**（A 比 B 多 42 倍）：rank0 是条带/批量拷贝的发送端，重传集中在它的出口；这是 host-staged TCP 的已知形态，本次**未影响任何请求**，但值得在更长 soak 里盯。
- 收据目录：`~/tfp/qual/soak-20261215T070857Z/`（`soak.json` + 前后两份链路/内存快照）。

#### 5.4.9 DeepSeek-V4.1-Flash-1214 切换与全量回归（2026-12-16）

**切换口径**：沿用 PR #101 树（`a58d64d96274`，引擎代码不变），只换模型资产——nixlab EXL3 2.9 bpw 的 **DeepSeek-V4.1-Flash-1214**（`307f7d7c`）+ 1214 Engram（`1589ebaa`）+ 重训视觉塔（`vision-nixlab1214-307f7d7c`）。生产配置 `~/tfp/run/conf/pair-1214.conf`（两站同路径）：`CONTEXT=1048527`、`STREAMS=4`、`PARALLEL=4`、`MODALITIES=text_image`、`L2_PREFETCH=1`、双缆 `TP_STRIPE=10.10.13.1` + `COLL_PROXY_STRIPE_KIB=16`；`BUNDLE_SHA256=c544315ca64f6d82c8a93fbe97d62e30af2280b4da9b7db9c113e1d46e7a20df`、`ENGRAM_DIR=ds1214-1589ebaa`、`VISION_BIAS_SHA256=4745da4b…`；启动自检 deploy `a58d64d96274` / kit `e98390aa79df`。同口径锚点配置 `pair-1214-8k-s1.conf`（8k/S1/text/L2=0）与 `pair-1214-8k-s4.conf`（8k/S4/text/L2=0）用于对照 1017 的双缆基准。

**基础基准（first_light 自带 BENCH，quiet window；A 站 rank0 `127.0.0.1:18080`）**

| 1214 配置 | loaded_s | code tok/s | prose tok/s | prefill 1818 tok |
|---|---|---|---|---|
| 8k / S1 / text | 43.6 | **77.25** | 41.55 | 1,255.8 |
| 8k / S4 / text | 41.7 | **78.05** | 41.27 | 1,193.0 |
| 1M / S4 / text_image（生产） | 43.7 | **78.21** | **42.77** | 1,257.6 |

- 对照 **1017 双缆**（§5.4.8）：S1 code 66.66–67.02 / prose 40.72–40.83 / prefill 1,265.9–1,282.5；S4 并发 4 路 delivered 64.8；`loaded_s` 41.5。⇒ 1214 单流 code **+15~17%**、prose **+2~5%**、prefill 持平（−0.7~−1.9%）；加载时间同档（41.7–43.7 s）。
- 生产配置重启复测：loaded 41.7 s、code **78.95**、prose **42.57**、prefill **1,264.8**，与上表一致（2026-12-16 收尾实测）。

**长上下文 prefill（1M/S4，`longbench.py`，max_tokens=1）**

| prompt tokens | 档位 | wall_s | prefill tok/s | A 站 MemAvailable（测前→测后） |
|---|---|---|---|---|
| 15,517 | 16k | — | 1,501.7 | — |
| 31,027 | 32k | — | 1,422.6 | — |
| 62,042 | 64k | — | 1,440.3 | — |
| 124,073 | 124k | — | 1,406.6 | — |
| 260,541 | 262k | 191.7 | 1,359.0 | 13.08 → 12.98 GiB |
| 521,070 | 524k | 413.3 | 1,260.7 | 13.01 → 13.00 GiB |
| 1,027,397 | 1M（上限 1,046,510） | 920.7 | 1,115.8 | 13.01 → 13.01 GiB |

- 262k / 524k / 1M 为 1214 新增覆盖（1017 只测到 **5,827 tok**，双缆 1,150.9 / 1,299.3 / 1,432.6，不能直接同长度比较）。
- 1M 档吞吐为 262k 档的 82%（长序列 attention 开销）；全程内存无增长：A 站 GTT 稳定在 114.33 GB（测后回落），B 站 MemAvailable 13.53 GiB 未见下降，未触及 8 GiB 地板。
- 1M 档距上限仅余 ~1.9 万 tokens，长上下文使用建议 ≤1.0M。

**并发（`conc.py`，`max_tokens=200`）**

| 并发 | delivered tok/s（1M/S4） | 备注 |
|---|---|---|
| 1 | 60.3 | 单请求 ≈60 |
| 2 | 55.8 | |
| 4 | 66.6 | 8k/S4 同口径 65.8；8k/S1 4 路 41.5 |
| 8 | 67.9 | 超过 STREAMS=4，含排队 |

- 4 路与 8 路 delivered 接近（66.6 / 67.9）⇒ 4 个 stream 已打满算力，8 路溢出在排队、不增吞吐。相比 1017 双缆 4 路 **64.8**，1214 为 **+2.8%**。

**900 s soak（1M/S4，4 路，max_tokens=128，`RUN_ID=1214-1m-s4`）**

| 量 | 1214 | 1017 双缆（对照） |
|---|---|---|
| 时长 / 并发 / max_tokens | 903.5 s / 4 / 128 | 903.3 s / 4 / 128 |
| 请求 | **657 OK，0 错误** | 666 OK，0 错误 |
| 吞吐 | **73.8 delivered tok/s**，0.727 req/s | 73.09 tok/s，0.737 req/s |
| 延迟 | p50 **5.216 s** / p95 **8.085 s** / max 9.211 s | p50 4.94 / p95 8.40 / max 9.10 |
| GTT | A 114,325,090,304 → 114,325,090,304（前值 114,329,939,968）；B 113,310,355,456 | A +3.4 MB / B +5.4 MB |
| MemAvailable | A ~13.0 → 13.08 GiB；B 13.31 → 13.22 GiB | A 18.13 → 17.94 GiB |
| USB4 错误计数增量 | 0 | 0 |

- 零错误、零链路丢帧、内存曲线平 ⇒ 15 分钟持续负载稳定，符合 T3。1214 的 MemAvailable 基线比 1017 低 ~5 GiB（模型/视觉/1M 池更大），但仍在 8 GiB 地板上方 ~5 GiB 且不增长。

**消融（1M/S4，首启 BENCH + 4 路并发）**

| 配置 | loaded_s | code | prose | prefill | 4 路 delivered |
|---|---|---|---|---|---|
| 基线（DRAFTS=1 / L2=1 / text_image） | 43.7 | 78.21 | 42.77 | 1,257.6 | 66.6 |
| DRAFTS=0 | 40.5 | 33.49（−57%） | 33.29（−22%） | 1,264.2（≈0） | 64.14 / 64.96 |
| L2_PREFETCH=0 | 41.4 | 77.72（−0.6%） | 40.88（−4.4%） | 1,232.4（−2.0%） | 65.92 / 66.27 |
| MODALITIES=text | 43.4 | 78.78（+0.7%） | 42.50（−0.6%） | 1,186.6\*（噪声） | 66.22 / 66.56 |

\* MODALITIES=text 的 1,186.6 是单次噪声：随后生产配置重启复测 1,264.8，且 text 变体的 code / prose / 并发均与基线持平。

- **DSpark drafting 是单流提速主因**：关掉后单流 code −57%、prose −22%；但 4 路并发 delivered 几乎不变（64.1–65.0 vs 66.6）⇒ 验证行开销在并发 batch 下抵消了收益。
- L2_PREFETCH 与视觉塔加载对文本路径无显著影响（均在噪声级）。

**视觉 smoke（1M/S4 text_image，PIL 生成 64×64 PNG 走 data URI）**

| 用例 | prompt_tokens | completion_tokens | wall_s | 回复 |
|---|---|---|---|---|
| 纯文本 | 30 | 20 | 0.601 | （文本回答） |
| 文本 + 图像 | 214（图像 token 增量 ~184） | 16 | 1.070 | "The image shows a white circle inside a blue square against a red background."（红底/蓝方块/白圆，**正确**） |

- 视觉链路（tower / gate bias / token map）正常；图像请求端到端 1.07 s，较纯文本 +0.47 s。脚本 [vision_smoke.py](file:///d:/RPC/tmp/vision_smoke.py)。

**当前服务状态（2026-12-16 收尾）**：`RUN_ID=1214-prod`、配置 `pair-1214.conf`、服务只绑 A 站 `127.0.0.1:18080`；停用 `ssh 192.168.10.32 'TF_SERVE_CONF=$HOME/tfp/run/conf/pair-1214.conf RUN_ID=1214-prod ~/tfp/deploy/current/tools/dsv41-hip/first_light.sh down'`。消融配置 `pair-1214-drafts0.conf` / `pair-1214-l2p0.conf` / `pair-1214-text.conf` 均已同步到两站 `~/tfp/run/conf/`；运行目录 `~/tfp/run/serve/1214-{8k-s1,8k-s4,1m-s4,drafts0,l2p0,text,prod}`。

> **纳管方案（2026-12-16）**：见 [StrixFold-1214 统一纳管调研与方案](./2026-12-16_StrixFold-1214统一纳管调研与方案.md) 与 [ADR-0018](../../adr/ADR-0018-StrixFold引擎引入与1214统一纳管.md)。

### 5.5 服务与接口

- 起停：`first_light.sh up|status|down|restart`（`TF_SERVE_CONF=~/tfp/run/conf/strixfold.conf`）。
- 契约：`up` 会校验两 rank 的 commit / kit manifest / 配置 / `BUNDLE_SHA256` 全一致，并以探针答复为 ready 判据。
- 端口：`SERVE_HOST=127.0.0.1, SERVE_PORT=18080`（无需开放到 LAN；需要时经现有管理面转发）。
- 接口：OpenAI `chat/completions`、`responses`；**Anthropic `/v1/messages`**（`x-api-key`）；`/health`、`/metrics`。
- 首参：`STREAMS=1, PARALLEL=1, CONTEXT=8192, DRAFTS=1, GRAPHS=1, COLL_KIND=proxy`。

### 5.6 若改「双缆」：两种拓扑方案对比

上游要同一对节点两根线（`thunderbolt0` 控制 + `thunderbolt1` 条带）。本集群每站只有 2 个 USB4 口，**任何双缆方案都必须让第三台退出 USB4 网**：

| 方案 | 改法 | 留下的第三站 | 每缆速率 | 合计 TCP | 额外前置 | 评价 |
|---|---|---|---|---|---|---|
| **A-B 双缆** | A.5↔B.5 + A.6↔B.6（用现有线） | **C 退出**（仅 LAN 1 GbE，保留单机 halogen） | 2×40G（Gen3） | **~18.2 Gb/s**（H2H 关闭，每缆 ~9.1） | **A 必须并列安装 ROCm `core-10.0`**（现只有 7.2.4，系统级、约 5–8 GB） | 有 40G 余量（若将来开 H2H 可到 2×30），但多一项系统改动 |
| **B-C 双缆（推荐）** | B.5↔C.5 + B.6↔C.6 | **A 退出**（仅 LAN，保留单机 halogen） | 2×20G（C 口上限 Gen2） | **~18.2 Gb/s**（同上） | **无**（B/C 已有 core-10.0/HIP 7.15/clang 23） | 免装 ROCm；吞吐与 A-B 双缆相同（H2H 关闭下链路速率不折现） |

- 两方案的**磁盘都够**：node1 B 977 G（需 660）、node0 C 834 G / A 767 G（需 550）。
- **代价**：退出 USB4 的那台失去 RPC worker 角色与三机模式（`RPC_MODELS` 的 worker 可在 A/C 间切换，剩下一台仍可当 worker），其本机单机模型不受影响；`inventory/net.yaml`、`usb4` 门禁、路由都要改。
- **收益有限**：上游「单缆→双缆」= decode **+6~7%**、prefill **+14~16%**；换算到本集群双缆（2×9 Gb/s）约 M5 同档 **~70 code / ~1,390 prefill**，而单缆目标已是 60/1,000。
- **结论**：双缆**技术可达**，但属于「拿三机环换 StrixFold 双缆」的拓扑重构，**应先单缆 T2，再按生产化决策另立 ADR**；若确定要双缆，**优先 B+C**（免装 ROCm）。

### 5.7 隔离、回滚与生产边界

- **内存互斥**：98.8 GiB GTT / 站 ⇒ 与 halogen 的大模型**不可共存**；窗口内 `cluster.py` 应把 B/C 置为维护态，**不新增 `strix` 后端**（`BACKENDS` 白名单见 [cluster_const.py](../../ops/cluster_const.py#L84)）。
- **链路互斥**：B↔C 的 USB4 同时是 RPC ring；窗口内停 RPC worker，结束后按 [inventory/ports.yaml](../../inventory/ports.yaml) 恢复。
- **回滚**：所有改动都在 `~`（`~/tfp`、`~/models/tf-port`、`~/opt/zig`、`~/venvs`）；系统级只允许「`thunderbolt0` 追加 IP」与「临时防火墙/防火墙无需动」，用 `ip addr del` + 删目录即可完全回退。
- **治理**：不自建 systemd 常驻（ADR-0004）；`strix.service` 只作实验用 `first_light.sh` 驱动。

---

## 6. 风险与阻断

| # | 风险 | 证据 | 等级 | 处置 |
|---|---|---|---|---|
| R1 | GitHub 不可达 | 三站 + 主控 reset/timeout；`gh-proxy.com` 可 clone | 中 | 代理 clone 或主控打包上传；**只 pin SHA** |
| R2 | 385.5 GiB 资产 / 18 h+ | ~~6.4 MB/s 单流~~ → **aria2c 24–26 MB/s，2026-12-15 已下完并校验通过**（§5.4.5） | **已关闭** | 多连接 + 断点续传；manifest 由 API 生成，不依赖下载器自报 |
| R3 | Python 3.13 缺失 | ~~三站 3.12.3~~ → **A/B 已装 3.13.18**（§3.3.1）；C 仍缺 | **低** | deadsnakes PPA（A/B 已用）；不动系统 `python3` |
| R4 | 6.17 内核未验证 | 上游仅 7.2.7/7.3.0；stock 有 load wedge | **高** | 连续 3 次干净加载门禁；失败即停 |
| R5 | 单缆 + H2H 关闭 | 每对 1 根；**A-B Gen3 40G 仍只 9.27、B-C Gen2 9.11**（同上游 H2H 关闭态 8.8）；上游单缆 −6~7%/−14~16% | **高** | 按单缆验收；**线材/链路速率已排除**（Gen3 不涨吞吐）；可选核查 BIOS 是否有 H2H 开关（`FchHNusb4H2HEnhanceEnable`）；**禁用 M5 的 `tools/m5-usb4` 模块**（只限 AXB35-02，SMU 写错可挂机） |
| R6 | HIP 7 未注册 | `ldconfig` 只有 `.so.5` | 低 | 仅进程级 `LD_LIBRARY_PATH` |
| R7 | 与 halogen / RPC 互斥 | 98.8 GiB GTT、同一根 USB4 | 中 | 维护窗 + 明确恢复清单 |
| R8 | 无发布工程 | releases 0、tags 仅 1 个 setup | 中 | pin `89dd6b71`；升级须重新走基准 |
| R9 | 单点维护者 + 上游正把改动回流 TensorFold | README 提到 #2065/#2066 | 低 | 视为「可替换上游」的实验件，不做生产依赖 |

---

## 7. 分级与验收门（T0–T3）

| 级 | 内容 | 门禁（全部满足才进下一级） |
|---|---|---|
| **T0** | 只读预检：clone 到 `~/tfp/src`、`./strixfold doctor`、资产清单核对 | 无系统改动；doctor 输出可解释 |
| **T1** | 工具链 + 构建 + 单机 GPU 测试（B 站） | kit 280/280；`Build Summary` 全绿；GPU 测试 0 退出。**2026-12-15 实测：kit 280/280 ✅、构建 `zig_rc=0` ✅、GPU 测试 10/11（仅 `clock` 断言失败，平台时钟 99.85 MHz，§5.4.1）⚠️** |
| **T2** | 385.5 GiB 资产（**B 站已下完并校验**）+ `prepare_inputs` + 双机首答 | 两站 verify `pass`；`first_light.sh up` 出首答；**连续 3 次干净加载**（无 wedge）；**启动前两条 tb 链路稳定 ≥8 min**（A 侧曾有 223 次 retimer 重试 / 7 min 建链前科，§3.2.3）；加载时 `memledger.py` 无 swap-out / 无 OOM 事件、MemAvailable 不低于 8 GiB（**单站单 rank 预估余量 19.5 GiB**，§5.4.6） |
| **T3** | 基准与稳定 | code ≥60 tok/s 且 prefill ≥1,000 tok/s（上游 M5 同档 Gen2 **单缆**：76.4 / 1,085–1,245；本集群功耗曲线未测，留 20% 余量）；`qual_serve` 全绿；900 s soak 无 500/超时**且链路不掉**；`served_faults` 通过 |

**建议顺序**：T0 → T1（1 个维护窗，几小时内）→ **T2 前先确认 R2 的下载窗口**（18 h 级）→ T2 → T3。**任一门失败即停在原地**，不进入 `cluster.py` 集成。

---

## 8. 路线对比与建议

| 维度 | **StrixFold** | strix-halo-engine-lab | 现役 halogen / llama.cpp RPC |
|---|---|---|---|
| 模型 | DS V4.1-Flash **1017**（EXL3 2.9 bpw + Engram） | DS V4.1-Flash **1017**（Q2 experts + 6.5-bit dense + trellis） | 现役 `V4-Flash-0731` MXFP4 156 GB（RPC 双机） |
| 双机传输 | **plain USB4 TCP**（`thunderbolt_net`），本集群单缆：B-C Gen2 **9.11** / A-B Gen3 **9.27 Gb/s**（H2H 未开，非线材/链路速率） | 自定义 USB4 stream 驱动（7.3-rc5） | llama.cpp RPC（同 TCP） |
| 本集群内核门槛 | **低**（6.17 未知但无需驱动） | **硬阻断**（无 `thunderbolt_stream`） | 已在跑 |
| 每 rank 内存 | 98.8 GiB GTT | ~72 GiB/节点（production identity） | 现役配置 |
| 外部复现 | **官方 + 5 组第三方 + #83/#8** | 仅维护者自报（#116 not reproducible） | 本集群自有实测 |
| 接口 | OpenAI + **Anthropic** | OpenAI（未见 `/v1/messages`） | 经 halogen |
| 资产 | 414 GB | 约 400 GB（Q2+overlay+trellis） | 已在站上 |
| 判定 | **T2 可做，先评估** | 先评 StrixFold 再谈 | **保持不动** |

**建议**：
1. **不替换 halogen**。StrixFold 是「单模型、双机、专用」的实验件，不是多租户主服务；其 98.8 GiB GTT 决定它无法与现役服务并存。
2. 若目标是「让 DS V4.1-Flash 1017 在本集群跑起来」，**StrixFold 是当前唯一有公开复现的低门槛路线**，优先于 strix pair。
3. 推进方式：**维护窗 T1 → 下载 T2 → 基准 T3**；决策（是否立项、是否纳入 `cluster.py`）另立 ADR。
4. **A+B 的定位（2026-12-14 更新）**：若确定"**StrixFold 实测超越当前 DS RPC 就弃用旧 RPC**"，则"占用 A（现役 worker）"的成本归零 ⇒ **A+B 升为与 B+C 并列的首选候选**；决策依据变为：① T2 实测（两对可各测一次）② A 的 10.0 是否转成包管理（§5.3.1c）③ A-B 链路连续稳定性。注意：A-B 虽 Gen3 40G，但 H2H 未开时 TCP 仅 9.27 vs 9.11，**当前不构成性能优势**，别为"40G"提前改线。
5. **若真弃用 DS RPC**：需同步把 `RPC_MODELS`/`RPC_TARGET`/worker 选路与三机 halogen 模式列入退役清单（另立 ADR）；C 可退回单机/测试用途，A 则专供 StrixFold。

---

## 9. 未实测（不得当结论引用）

1. 6.17 内核上是否出现 `PeerNeverLinked` 式 load wedge（上游 stock 7.3 复现过）。
2. 单缆的**实际** decode/prefill（当前 TCP：B-C 9.11 / A-B 9.27 Gb/s）；**参照**上游 M5 同档单缆 76.4 code / 1,085–1,245 prefill，本集群功耗与散热曲线不同，未实测。
3. A-C / B-C 两段虽与 A-B 同品牌 0.5 m USB4 认证线，但受 C 口上限只能 Gen2；**线材已排除**，不影响吞吐（H2H 封顶 ~9 Gb/s）。
4. 三块板（TianBei NEX `1.02` / AZW GTR Pro `GTRPR07` / Yinghe R1 PLUS `1.09`）BIOS 是否带 `FchHNusb4H2HEnhanceEnable`；三块均非 AXB35-02，**M5 模块不可用**。
5. 117.2 GiB GTT（vs 上游 124 GiB）在 **8 streams** 下的余量：**1 stream / 8K 已按源码公式算出**（余 15.6 GiB，§5.4.6），多 stream 的 KV 增量仍未测。
6. `gh-proxy.com` 长时间 clone 的完整性（本机只做了 `ls-remote`）。
7. ~~385.5 GiB 资产在 6.4 MB/s 下的稳定性~~ → **已实测关闭**：aria2c 单次跑完、聚合 24–26 MB/s、`413,892,121,485 B` 逐字节相等、sha256 48/48（§5.4.5）。
8. 与 halogen/RPC 同一根线并发时的干扰幅度（本方案要求窗口内互斥，未测共存）。
9. C 站 `amd_iommu=off` 在长时间大流量下是否影响 host-to-host 稳定性。
10. `serve.conf` 的 `RANK0_HOST` 用 LAN IP 而非 10.40.0.1 时的行为（上游默认走数据面 IP）。
11. A 站 10.0 运行时与 **RPC worker（`ggml-rpc-server`）** 的兼容性：只验证了 m27 单机与裸 HIP 样例，未测 RPC 路径。
12. A 的 10.0 已由手工拷贝树转为 **apt 包管理**（46 包、`dpkg -V` 0 差异），但仍需验证其与后续 `apt upgrade` 的兼容性（当前无 apt 源指向 10.0 的更新通道，不会自动升级）。

---

## 10. 来源

- StrixFold 仓库：`https://github.com/Shoestring-dev/StrixFold`（`main=89dd6b71`，2026-11-26）
- 复现指南：`docs/GETTING-STARTED.md` · `docs/HARDWARE.md` · `docs/TUNING.md` · `docs/RESULTS.md` · `docs/COMMUNITY-RESULTS.md`
- 构建与运行：`tools/dsv41-hip/BUILD_AND_RUN.md` · `tools/dsv41-hip/tri/README.md`
- 其它平台：`docs/FRAMEWORK-DESKTOP.md`（stock 内核 load wedge §9）· `docs/BOSGAME-M5.md` · `docs/FEDORA-PODMAN.md`
- 接口：`docs/api.md`（`/v1/messages`、`/v1/responses`、tokenize、metrics）
- 资产：`LibertAIDAI/DeepSeek-V4.1-Flash-1017-EXL3-2.9bpw@c178a012` · `deepseek-ai/DeepSeek-V4.1-Flash-1017@1bae0e10`（shard 47 实测 101,535,150,936 B）
- 同模型另一路线：[strix-halo-engine-lab 调研](./2026-12-11_strix-halo-engine-lab本集群部署可行性调研.md)
- 本集群约束：[cluster_const.py](../../ops/cluster_const.py#L84) · [ports.yaml](../../inventory/ports.yaml) · [ADR-0004](../../adr/ADR-0004-统一管理入口为唯一管理面.md) · [ADR-0014](../../adr/ADR-0014-halogen引擎引入与容器写动作扩权.md)

---

## 11. 变更记录（回写）

| 版本 | 日期 | 主要变更 |
|---|---|---|
| 1.0 | 2026-12-11 | 首版：仓库画像、三站取证、要求矩阵、B+C 单缆方案、T0–T3 |
| 1.1–1.2 | 2026-12-11 | 补链路拓扑（三机环 vs 双机两线）、端口盘点、H2H 根因 |
| 1.3–1.5 | 2026-12-14 | 现场换线/复插排查：A-B 零检测、A 地址挂错端口、B 端口接触问题；环恢复前状态 |
| 1.6 | 2026-12-14 | A/B 端点持久化修复（MAC 绑定、`tb-ab`、inventory 更新） |
| 1.7–1.8 | 2026-12-14 | 重启+复插复查、控制器 rebind 测试（A-C 掉 66 s 后自愈） |
| 1.9–1.10 | 2026-12-14 | 对调 B 插口后环恢复：**A-B 跑 Gen3 40G**、门禁 6/6 PASS；根因细化到「插头-插座配合」 |
| 1.11–1.13 | 2026-12-14 | 澄清三根同型号线 ⇒ 线材排除；最终归因 **C 站 USB4 口只到 20G**；撤回 `158d=Gen2` 推断 |
| 1.14 | 2026-12-14 | 增补 §5.6 双缆方案（A-B 双缆 vs B-C 双缆，推荐后者） |
| 1.15 | 2026-12-14 | 清空 A rpccache **181 G**（DS 84 + GLM 97 + 空 qwen）；核实 ROCm 10 统一路径 |
| 1.16 | 2026-12-14 | AMD core 仓限速（49–56 B/s）⇒ 从 B 经 USB4 **rsync 整树**装 A 的 core-10.0；sha256 与 B 一致 |
| 1.17 | 2026-12-14 | A 的 HIP alternatives 指 10.0；**m27 在 10.0 上实测通过**（prompt 100.1 / decode 27.6 tok/s）；裸 HIP 样例通过 |
| 1.18 | 2026-12-14 | 评估「下线 7.2.4」⇒ 不推荐（10.0 物理嵌在 `/opt/rocm-7.2.4/core-10.0`，收益仅 2.4 G） |
| 1.19 | 2026-12-14 | **全面回写**：§0/§3.1/§5.3.1a/§9 按现状同步（A 已具备 rank 条件、磁盘 940 G、链路 Gen3/Gen2 分布） |
| 1.20–1.21 | 2026-12-14 | 同日局部校订（§3.2 链路归因、§5.6 双缆方案等），结论未变 |
| 1.22 | 2026-12-14 | **T1 工具链三件套在 A/B 落地**：`zig 0.17.0`（PyPI wheel 绕过限速）/ `ninja 1.11.1` / `Python 3.13.18`（deadsnakes）；新增 §3.3.1 安装实录，同步 §0-9/§0-14/§3.3/§5.3.2；C 待补 |
| 1.23 | 2026-12-15 | **T1 在 B 站实做**：源码改走 `hk.gh-proxy.com` 归档（git 通道失效）、落 `~/tfp/src/TensorFold` 并本地提交；Triton kit **280/280 built**（无需 git 历史）；`native-hip` 构建通过（需 `-Drocm=` + hipcc 垫片）；GPU 测试 **10/11**，唯一红灯为设备时钟 ≈99.85 MHz 的 `clock` 断言。新增 §5.4.1 |
| 1.24 | 2026-12-15 | **`tri/run_tests.sh` 数值契约**：**1009 PASS / 0 FAIL**（14 个文件；`t_real` 缺 checkpoint 未跑）；补记三处站上产物来源（`upstream/launches.json`、`build/aux*.hsaco`、`kit/gfx1151-native`）。`t_hipgate` 的 `aux.gate_logits` **6 项失败且可用规范对象复现**，列为上游待查。新增 §5.4.2 |
| 1.25 | 2026-12-15 | **`gate_logits` 归因完成**：失败值 1.5365e16 = 测试哨兵 `0x5A5A5A5A` ⇒ 该区域未被写；`t_hipgate` 的 `BM/BN=64/128` 与 kernel `gate_logits<128,64,4,2>` 不一致（grid.y 少一半）。只改几何后 5/5 用例 PASS（`max_err_over_bound` 0.009–0.011）。上游 98 条 issue/PR 无相关命中；`gates.json` 无该测试条目。新增 §5.4.3 |
| 1.26 | 2026-12-15 | **归因的独立复核**：用**未打补丁的原始几何**做判决性实验——覆盖列 `[0,cov)` 全部在界内、未覆盖列 `[cov,ne)` **逐位**等于哨兵（192/192、3264/3264、4096/4096、19200/19200、98304/98304），分界精确落在 `cov=(ne//128)*64`。**更正两处不严谨说法**：`max_abs` 是 `max\|got−ref\|` 而非原值；BN=64 由代码（`e0 = blockIdx.y * BN`）而非注释确认。结论不变 |
| 1.27 | 2026-12-15 | **补丁与 PR 决策**：补丁 2 行（第 28 行常量 + 第 26 行注释），落 `~/tfp/bin/t_hipgate.patch`；**端到端验证**——`git apply --check` OK、套用后原版 `t_hipgate.py` **0 FAIL / 14 PASS**、还原后树 0 脏行。核对上游 `main` **仍未修**（第 28 行仍 64/128、kernel 仍 `<128,64,4,2>`）⇒ 建议先 issue 再 PR。新增 §5.4.4 |
| 1.28 | 2026-12-15 | **主控直连 GitHub 后的只读核验**：`ls-remote` 确认 HEAD = `89dd6b71…`（与取证归档同提交）；clone 到工作区外 `D:\tmp\strixfold-pr`（1108 提交）。**用历史推翻"漂移"推断**：`aux_gate.hip` 只有 `4a424f2`、`t_hipgate.py` 只有 `5216b9c`（均 2026-10-28，kernel 在先），此后未改，且从未有 64×128 tiling ⇒ harness 自始写错。Windows 无法检出工作树（`aux.hip` 保留名、golden 文件名含 `"`/`:`），改用 git plumbing 生成 PR 提交 `69862b87…` |
| 1.29 | 2026-12-15 | **PR 已提交**：fork `StormstoutLau/StrixFold`、push `fix/t-hipgate-launch-geometry`、**PR #100**（base `main`，1 file / +2 / −2，OPEN，非 draft）。正文按 PR 模板四段，Checklist 第 6 项如实留空；未单独开 issue（不属 CONTRIBUTING 要求先 issue 的三类） |
| 1.30 | 2026-12-15 | **T2 资产下载启动**：`hf download` 走 Xet 在本网络**不可用**（checkpoint 3.3 MB/s、Engram 停滞且触发配额提示）⇒ 改 **aria2c 8 连接**，实测聚合 **24–26 MB/s**。385.5 GiB 两个 pin 已核对；校验清单由 API `lfs.oid` 生成。新增 §5.4.5 |
| 1.31 | 2026-12-15 | **T2 资产门关闭**：68/68 文件下完，`du -sb` 合计 **413,892,121,485 B** 与清单逐字节相等；逐文件字节核对 **ok=68 / mismatch=0**（23 个无 lfs 哈希的小文件靠 `siblings[].size` 兜住，`MISSING` 81 条全属 Engram 未取分片）；`sha256sum -c` **48/48 成功、0 FAILED**（约 5 min）。同步把 §0 第 8/14 条、§5.3.2 第 7 项、§5.4.1「本轮未做」、R2、未验证清单第 7 项改成完成态；顺带订正第 12 项（A 的 10.0 已是 apt 包管理，非手工树） |
| 1.32 | 2026-12-15 | **内存准入账入档**：读源码确认集显走 unified 路径、`free` 取 **MemAvailable** 而非 GTT；`reserve = max(4, MemTotal/10)`、`room = min(free−reserve, MEMORY_LIMIT_GB−held)`；加上 `serve_lib.sh` 的 `MemAvailable ≥ PEAK_GIB+8`，共 **三道 fail-closed 闸**。B 站实测代入（MemTotal 124.94 / MemAvailable 121.08 / GTT 117.19 GiB）余量 **12.1 / 10.4 / 15.6 GiB** ⇒ 单站单 rank 不会 OOM，单站双 rank 会被闸 2 拒绝；并澄清 **Engram 203 GB 经 AIO+O_DIRECT 流式读盘、不驻留**。新增 §5.4.6 |
| 1.33 | 2026-12-15 | **T2 加载门（单机）实测通过**：inputs venv（torch 2.9.0+cpu）→ `prepare_inputs.sh` **pass**（54 min、198 G、manifest `35cdd10e…`）→ `verify_inputs.sh` **pass**（27 min、12 项全过）→ 本地部署 `8f08b46b796d` → rank1 单独加载：rank cache 95.1 GiB / **29.4 s（3.2 GiB/s）**、**GTT 稳态 99.98 GiB**、**MemAvailable 最低 17.33 GiB**、OOM 事件 0；加载后停在 `SYN-SENT → 10.40.0.1:29620` 等 rank0（TP2 预期），故 `loaded_s` 未打印。记录两个坑：`env -i` 白名单使 `LD_LIBRARY_PATH` 必须用单 token 的 `WRAP1` 包装脚本注入（带空格会被 bash 吃掉、静默失效）；`libamdhip64` 是 `dlopen`，缺库退化成 `DriverUnavailable` 而非加载错误。新增 §5.4.7 |
| 1.34 | 2026-12-15 | **连续 3 次干净加载通过**（12:38–12:48）：三次 `start_rc=0`，expert cache 读取 **30.1 / 30.7 / 30.5 s**，GTT 峰值与稳态均 **99 GiB**，停后回落到 **0 GiB**（无泄漏），MemAvailable 最低 **18.44 / 17.05 / 18.46 GiB**，**换出页 0、OOM kill 0**；内核同期无 SVM livelock / GPU reset / hang ⇒ 上游在 stock 内核遇到的 **load wedge 在 6.17 上三次未复现**。并更正 §5.4.7 首轮「换出 750 MB」为一次性状态，非稳定行为。§0 第 11 条与第 14 条同步 |
| 1.35 | 2026-12-15 | **目标拓扑改为 A-B 单缆**（用户决策：C 的 USB4 只到 Gen2、C 的 1017 资产已删、后续摘 C 出环）⇒ §5.6 的「B-C 推荐」作废。新增 §5.4.8：A 站 node0 条件实测（930 G / ROCm 10 在 / 工具链齐 / 端口空 / 原 MTU 9000）、已执行 7 步（MTU→1500、部署 `8f08b46b796d` 到 A、A 的 inputs venv、**520 GB rsync 20 min ≈430 MB/s**、CPU 工具与 `hip-env.sh`、`pair.conf`、A 的 `verify_inputs`），并记下单缆必改三处（`TP_STRIPE=` 空、`COLL_PROXY_STRIPE_KIB=0`、`MASTER_IP=10.10.10.1`）与 1214/#101 的路线 |
| 1.36 | 2026-12-15 | **T2 通过：A-B 单缆双机首答成功**（13:47，`RUN_ID=ab-1`）。两 rank 同 commit `8f08b46b796d` / kit `fbb2a7e8` / config `0e99f228`，`loaded_s=45.6 s`，`/health` ok，探针命中 `Paris`（0.378 s）。首轮基准（非 quiet window）：code **64.27** tok/s、prose 38.9、prefill 1818 tok **940.1** tok/s（TTFT 1.93 s）；GTT A/B **103.0/103.3 GiB**（余 ~14），MemAvailable **17.2/18.1 GiB**。中文对话正常。**T3 初值**：decode 达标、prefill 略低于 1,000 目标 |
| 1.37 | 2026-12-15 | **安静窗口复测 + STREAMS 对照**：`qual_bench` 因缺 creator prompt set（`~/tfp/qual/bench/creator/prompts-v1.json`，recipe `9fa230d3`）不可用 ⇒ 改用 `first_light` 自带 BENCH + 自写并发客户端 `conc.py`，并补 `~/bin/halo-quiet`。安静窗口 S=1：code **65.63**、prose 39.73、prefill **1,072.9**（TTFT 1.69）⇒ **T3 两项门均过**（首轮 940 是 rsync/verify 余温，load 2.95）。并发：S=4 相对 S=1 仅 **+4~9%**（58.8 vs 56.4），S=1 下 4 路排队掉 29% ⇒ 该配置计算/集合通信受限 |
| 1.38 | 2026-12-15 | **双缆通过、C 摘出环网**：A-C/B-C 两根改接成 A `tb0`↔B `tb0`，两根均协商 **20.0 Gb/s/lane（Gen3 40G）**；链路 2 用 `10.10.13.1/2`、MTU 1500，`TP_STRIPE=10.10.13.1` + `COLL_PROXY_STRIPE_KIB=16`。两次取样：code **66.66/67.02**、prose 40.72/40.83、prefill **1,282.5/1,265.9**（+18~19.5%），`loaded_s` 41.5。`cable2` 计数由 0 增至 26,504，证明确实在用第二根。**decode 只 +2%（上游口径 +6~7%）**。C 现只剩 LAN 管理面，`inventory/net.yaml` 与 `usb4` 门禁待同步 |
| 1.39 | 2026-12-15 | **单/双缆 A/B 补齐**（同物理状态，只切 `TP_STRIPE`）：prefill 随长度 1,562→5,827 tok 单缆 1,009.6/1,135.3/1,199.1 vs 双缆 **1,150.9/1,299.3/1,432.6**，提升 **+14.0/+14.4/+19.5%**，与上游口径吻合且随长度放大；并发 4 路 delivered 由单缆 S=4 的 58.8 升到**双缆 64.8（+10%）**，单路 58.4 基本不变 ⇒ 收益集中在多流/长 prefill。新增 `longbench.py` 与两张对照表 |
| 1.40 | 2026-12-15 | **900 s soak 通过**（双缆 S=4，4 路持续 903.3 s）：**666 请求 / 0 错误**，73.09 delivered tok/s（0.737 req/s），p50 4.94 s / p95 8.40 s；GTT 仅 +3.4/+5.4 MB（无泄漏）、MemAvailable 18.13→17.94 GiB；**USB4 四种错误计数全程增量为 0**；`TcpRetransSegs` A +9,100 / B +215（不对称，rank0 是条带发送端），未影响任何请求。收据 `~/tfp/qual/soak-20261215T070857Z/` |
| 1.41 | 2026-12-15 | **上游复核：1214 PR 不修 t_hipgate**。PR #101（1214 支持，5 commits / 14 files）只动输入工具链（锁/清单/文档/测试），未触 `t_hipgate.py` / `aux_gate.hip`；上游 `main` 仍为 `D, BM, BN = 5120, 64, 128` 对 `gate_logits<128, 64, 4, 2>`；PR #100 仍 open、`mergeable_state=clean`、0 review/0 comment，16 个 open PR 中仅它涉及该几何 ⇒ 缺陷仍待上游，本地 1214 树须自行套补丁 |
| 1.42 | 2026-12-15 | **PR 动态再核（21:10）**：`main` 仍 `89dd6b71`（11-25 后无提交）⇒ 无 rebase 风险；#100 24 h+ 无 review/comment；#101 head=`4be55669`，本地 `a58d64d` 已 import 该 head（无增量）；社区提示 LibertAIDAI 1214 EXL3 2.9bpw，实测 **69 文件 / 196.6 GiB、仅 9 同名（5 同字节）** ⇒ 非 nixlab 替代；#102 新开、#96（100+ 文件，dsv41-hip DMA/RDMA/prefill）持续更新，均未合并 |
| 1.43 | 2026-12-16 | **1214 切换并全量回归（新增 §5.4.9）**：PR #101 树 `a58d64d96274` 换 1214 资产（nixlab EXL3 2.9bpw `307f7d7c` + Engram `1589ebaa` + 重训视觉塔），`pair-1214.conf`（1M/S4/text_image/L2=1，双缆）。基准：8k/S1 code **77.25** / prose 41.55 / prefill 1,255.8；8k/S4 78.05/41.27/1,193.0；1M/S4 78.21/42.77/1,257.6（对照 1017 双缆 66.66–67.02/40.72–40.83/1,265.9–1,282.5 ⇒ code +15~17%）。**长上下文新增覆盖**：262k 1,359.0、524k 1,260.7、1M（1,027,397 tok）**1,115.8 tok/s**（920.7 s），内存/GTT 全程无增长、测后回落；并发 1/2/4/8 路 60.3/55.8/66.6/67.9（1017 4 路 64.8，+2.8%）；900 s soak 657 req/0 err、73.8 tok/s、p50 5.216/p95 8.085 s、USB4 增量 0、MemAvailable 13.0→13.08/13.31→13.22 GiB。**消融**：DRAFTS=0 单流 code 33.49（−57%）/ prose 33.29（−22%），但 4 路 64.1–65.0（与 66.6 持平）；L2_PREFETCH=0 与 MODALITIES=text 均在噪声级。**视觉 smoke**：64×64 PNG 214 prompt tokens（图像增量 ~184）、1.07 s、颜色形状问答正确。当前服务 `RUN_ID=1214-prod` |
