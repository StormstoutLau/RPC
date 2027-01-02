---
id: research-strixfold-tp3-ring-2026-12-20
type: research
version: 0.1
status: done（结论：当前上游不支持三机 TP3，技术改造面 XL；本集群当前 ROI 低，建议暂不投入、列为中期储备）
date: 2026-12-20
related: [ADR-0018, ADR-0019]
---

# StrixFold 拓展至三机环网 TP3 的可行性与收益成本调研

> **一句话结论**：**当前不可直接实现**——上游 StrixFold（`main` `01422f13662a`）的 HIP/dsv41 路径在引擎入口、切分计划、传输集合通信、decode 读出与部署/输入脚本各层都硬编码 **两机 TP2**；四机模式是 CUDA-only 的 2×2 2D 切分，不存在三机 TP3 路径。即使投入改造，本集群三角环每条边只有 1 根 USB4（TCP 约 9.1–9.3 Gb/s、H2H 关闭），且当前模型归约是“fp32 全量 partial 的 all-gather”，TP3 下每个 rank 需要把同一份 partial 发给两个对端，**prefill 收益大概率被通信吃掉；decode 理论有 1.5× 算力上限，但需 C 站让出现役 halogen 且可用性下降**。建议**现阶段不做生产投入**，列为“未来需要 >2 机权重容量或 C 站长期空闲”时的中期储备；近期优先做 main 升级（#106/#118/#119/#120）与长上下文治理。
>
> **关联**：[StrixFold 本集群部署可行性调研](./2026-12-11_StrixFold本集群部署可行性调研与方案.md) · [1214 阶段 B 深入调研](./2026-12-16_StrixFold-1214阶段B深入调研.md) · [上游 TRACKER](../../spec/upstream-tracker/TRACKER.md) · [USB4 真值 net.yaml](../../inventory/net.yaml)
> **证据分级**：E1 = 本轮实读上游 `01422f13662a` 源码、站上配置与仓内真值（2026-12-20）；E2 = 仓内既有实测/文档；E3 = 上游文档/PR 自述。

---

## 0. 结论摘要与建议

| 问题 | 结论 |
|---|---|
| 上游能否直接设 `WORLD=3`？ | **不能**。`native.zig` 只接受 world=2 或 world=4（四机仅 CUDA 2D）；HIP 适配明确排除四机 2D 与 RDMA ring；`tcp_coll.zig` 收到 `world != 2` 直接 `UnsupportedWorld`。 |
| 能否以较小改动支持 TP3？ | **不能**。除集合通信外，切分维度（vocab/heads/o_groups/DSpark）、3 路 rank-ordered 归约与读取、logits/argmax 读出、rank cache、部署脚本、监控/编排全部按 2 机设计，属跨层改造（工程量 XL）。 |
| 收益是否值得？ | **当前不稳定为正**：理论上 3 机聚合算力 +50%、单机权重约 −1/3；但本集群三角环每对仅 1 缆，直接 all-gather partial 流量翻倍、单缆无条带，prefill 一阶估算约 **−5%～+10%**（接近持平），decode 理论有 **+20%～+40%** 空间但未实测，且要牺牲 C 站现役 `halogen-qwen3.8-flash-next`。 |
| 建议 | **不立项实施；保留为中期储备**。低成本动作：可向上游提 TP3 feature request/issue 观察路线；生产近期做 main `01422f13662a` 影子升级（#106/#118/#119/#120）而非三机改造。 |

**建议的待拍板项**

| 决策项 | 建议 | 说明 |
|---|---|---|
| 是否立即改造 StrixFold 支持 TP3 | **否** | 当前上游无 TP3 路线，改造量 XL；且会破坏现役 A-B 双缆与 C 站 Qwen 服务 |
| 是否向上游提 issue / RFC | **可做（低成本）** | 询问三机/通用 world 的路线图；若上游后续原生支持，可显著降低我们的 fork 维护成本 |
| 是否保留三机环网作为中期储备 | **保留记录、不排期** | 触发条件见 §6；先维持 A-B 双缆与 C 站单机 halogen |
| 是否动 C 站现役 halogen | **否** | C 站当前服务 `halogen-qwen3.8-flash-next`（1M context、health OK、/data 余 944G，E1 12-20）；TP3 需整站让位 |

---

## 1. 范围、取证与方法

- **上游代码基线**：`Shoestring-dev/StrixFold` `main` `01422f13662a`（2026-12-19；E1 通过 GitHub API 实读 `docs/HARDWARE.md`、`zig/src/families/dsv41/*`、`zig/src/cluster/topology.zig`、`zig/src/fabric/*`、`tools/dsv41-hip/*` 等文件；行号均指该 commit）。
- **本机与集群现状**：A 站现役 1214 bundle 的 `config.json`（`inputs-tp2-nixlab1214-307f7d7c/model/config.json`，E1）；`inventory/net.yaml`（E1）；C 站 2026-12-20 只读健康与磁盘（E1）；既有实测数据取自本仓 [部署可行性调研](./2026-12-11_StrixFold本集群部署可行性调研与方案.md) 与 [阶段 B 调研](./2026-12-16_StrixFold-1214阶段B深入调研.md)（E2）。
- **限制**：上游没有任何 TP3 实现，本文的收益/耗时均为**基于现有 TP2 实测与本集群链路参数的一阶估算**，不是实测；所有改造项均未实施。

---

## 2. 上游现状：TP2 两机硬编码盘点（E1）

| 层次 | 文件与证据（`01422f13662a`） | 对 TP3 的含义 |
|---|---|---|
| 硬件声明 | [`docs/HARDWARE.md#L3`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/docs/HARDWARE.md#L3)、[`#L87`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/docs/HARDWARE.md#L87)：**“StrixFold needs two boxes”**；What doesn't work yet：**“Three or more boxes. StrixFold splits the model across exactly two.”** | 上游官方定位就是两机，不是三机/任意 N 机 |
| 引擎入口 | [`zig/src/families/dsv41/native.zig#L1-L28`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/native.zig#L1-L28)、[`#L174-L175`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/native.zig#L174-L175)、[`#L336`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/native.zig#L336)：`world != 2 and world != 4 → BadWorld`；报错文案明确“two GPUs or the four nodes of the 2D split **(CUDA builds)**” | 没有 world=3 分支；world=4 不是三机/四机同构 TP，而是 2×2 的 2D 切分 |
| 模型切分 | [`zig/src/families/dsv41/plan.zig#L4-L7`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/plan.zig#L4-L7)、[`#L21-L36`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/plan.zig#L21-L36)：注释明确“Heads 32 a rank / experts intermediate 1152 a rank / vocabulary halves”；`heads/groups/inter/vocab/engramRows` 都是 `c.X / s.world` 的整除切分；`pair` 仅服务四机 2D | 直接把 `world` 设为 3 会发生整数截断丢列/丢 head；2D 的“pair”语义不能表达三角环 |
| 模型初始化 | [`model.zig#L339-L341`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/model.zig#L339-L341)：world 只能是 2 或 4，且 `world==4` 要求 `gpu.features.world4`（HIP 不支持）；[`#L950`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/model.zig#L950)：非 TP2 另有 `NotTwoRanks` 拒绝；多项 HIP 选项（`index_rows`、`engram_pipe`）也只在 `world==2` 打开 | HIP 路径事实上被锁定为 TP2 |
| 集合通信传输 | [`tcp_coll.zig#L129`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/tcp_coll.zig#L129)：构造 `.world = 2` 硬编码；[`#L486`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/tcp_coll.zig#L486)：`if (id.world != 2) return error.UnsupportedWorld`；all-gather 只按 `peer = 1 - rank` 写入单对端槽位 | TCP 集合通信只能两 rank 点对点；三机需要重写 peer 寻址、多对端接收与三角形链路映射 |
| 集合通信设计 | [`COLLECTIVES-DESIGN.md#L21-L51`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/COLLECTIVES-DESIGN.md#L21-L51)：标题即“**What has to be carried (TP2, world 2)**”；所有模型归约都是单个 model stream 上的 **fp32 all-gather + 每 rank 按 rank 顺序相加**；接收布局固定为两个 block（rank0 在前、rank1 在后），`add2_bf16` 只加 2 份，decode logits 只拷贝两个 vocabulary block；设计明确 TP2 不需要 reduce/broadcast/P2P | 这是最核心的架构约束：TP3 若保持 bit-exact 的“按 0→1→2 顺序相加”，需要 3 路布局/归约/读出；若要 reduce/broadcast 则要改数值路径与 golden |
| 运行期 / 内核 | [`round.zig#L1201`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/round.zig#L1201)、[`#L1212`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/round.zig#L1212)：`if (e.world != 2) return notPorted(@src())`；[`#L1278`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/round.zig#L1278) 仍按“vocabulary half”处理；2D 走独立的 `round2d.zig` | 不只是传输层：round/attention/MoE/head 的布局与 kernel 也按 TP2 写 |
| 进程/角色模型 | [`lanes.zig#L760`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/lanes.zig#L760)：`peer: ?link.Link // rank 1`（单对端）；[`#L871-L875`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/lanes.zig#L871-L875)：world4 才向 ranks 1-3 播发；[`#L1705`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/lanes.zig#L1705)：sf-disk 只在 `world==2` 且 HIP 下启用 | rank1 是唯一 follower；TP3 需要改成两个 follower 或真正的对等 rank 角色、同步停启与故障传播 |
| 运行脚本 / 配置 | `serve_lib.sh`：[`#L107`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/serve_lib.sh#L107) DRAFT_BYPASS 仅 `WORLD==2`；[`#L135`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/serve_lib.sh#L135) PROMPT_DISK 非 2 直接 die；[`#L367`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/serve_lib.sh#L367) 启动 tf-dsv41-lanes。`first_light.sh#L2-L3` 明确“TP2 server on both boxes … node1 run, reaches node0 by ssh”；`deploy_rank0.sh#L2-L4` 也是 node0=rank0 / node1=rank1 两机规则 | 运维/编排层也是两机假设；三机需要新的角色、编排、锁与健康检查 |
| 输入缓存准备 | [`prepare_inputs.py#L357-L361`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/prepare_inputs.py#L357-L361)：循环 `for rank in (0, 1)`，调用参数写死 world `"2"`；文件名 `rank{rank}of2-*.bin` | 现有 TP2 的 100G 输入 bundle 不能直接复用为 3 份 rank cache；需重写打包/校验并重新生成 rank2 |
| HIP 适配边界 | [`ADAPTER.md#L62-L63`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/ADAPTER.md#L62-L63)：HIP **明确排除** verbs RDMA ring（`rdma.zig`、`rdma_seq.zig`、`ring2d.zig` 等）与**四机 2D**（`prompt2d.Two`、`round2d`、`draft2d`、`exl3_experts2d`）；[`#L171-L173`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/ADAPTER.md#L171-L173)：NCCL 是 CUDA-only，HIP 上 world4 直接 `BadWorld`/`NoVerbsRdma` | 我们用的 HIP 端连上游已有的四机 2D 都没移植，更不存在 TP3 |
| 通用 fabric 层 | [`COLLECTIVES-DESIGN.md#L303`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/COLLECTIVES-DESIGN.md#L303)：“**The HIP build has no `fabric` module**”；`zig/src/fabric/collective.zig` 虽然实现了通用 N-rank（上限 64）all-reduce/all-to-all 的接口与算法，但 dsv41 HIP 走 family-local `Coll`（`tcp_coll`/`rdma`），未接入；另 `docs/n-link-speed-up.md` 的 N-link 是**同一对 rank 的多根线聚合**（MCDMA/macOS），不是多机 | 不能把 `fabric` 当作现成 TP3 方案；若要用，需要先把它接进 HIP dsv41 的传输与启动/身份握手，并补齐 3 机链路发现 |

**开放 PR 检查**：本轮 7 个开放 PR（#132/#131/#130/#129/#122/#96/#78）与近期合并 PR 中均未见“三机/TP3/通用 world”改动；#122 是 HIP recurrent-depth loop，#96 仍是待拆分的大分支（见 [TRACKER §1.4](../../spec/upstream-tracker/TRACKER.md#L139-L153)）。

---

## 3. TP3 模型切分与数值路径的改造点

### 3.1 1214 维度对 3 的整除性（E1：A 站 `config.json`）

| 维度 / 字段 | 1214 值 | ÷3 | 影响 |
|---|---:|---|---|
| `n_routed_experts` | 384 | **128**（整除） | 路由专家可三等分，权重主体可自然缩放 |
| `moe_intermediate_size`（每 rank 中间宽） | 2304 | **768**（整除） | gate/up/down 的专家内宽可整除 |
| Engram hash 列 `(ngram-1)×heads` | (4−1)×8 = 24 | **8**（整除） | `engramRows` = 8×256 可整除 |
| `vocab_size` | 129280 | 43093.33（不整除；1010×128，1010 也不被 3 整除） | head/embedding 的 vocab 切分需补齐或非均匀：例如 pad 到 1011×128（+128 列，再 337/337/337 个 128 块），或 337/337/336 非均匀块；会牵动 head 读出、argmax/candidates、logits 拼接与可能的 6-bit head 布局 |
| `num_attention_heads` | 64 | 21.33（不整除） | Plan 直接 `heads / world` 会丢 1 个 head；需 pad 到 66（+3.1% attention 计算）或非均匀 22/21/21（最大 rank 负载 +3.1%，且各 rank 张量尺寸需支持不同） |
| `o_groups` | 8 | 2.67（不整除） | pad 到 9（+12.5% 组计算）或非均匀 3/3/2（最大 +12.5%）；固定形状 kernel/通信需支持 padding |
| `hidden_size` | 5120 | 1706.67（不整除） | 现 TP2 的 `wo_b` 输出列在 plain TP 中并不切分（每 rank 算 full hidden partial）；TP3 若继续 full partial，则 hidden 无需整除，但 replicated/partial 工作量不会随 world 线性下降；若改为切 hidden 则要重做 row-parallel 语义 |
| `num_key_value_heads` / `head_dim` / `q_lora_rank` / `o_lora_rank` | 1 / 512 / 1280 / 1024 | 1 / 512 / 1280 / 1024 中仅部分可被 3 整除 | MLA/注意力 dense 权重中会有更多 replicated 或需要额外切分设计，实际内存下降小于理想 33% |
| `dspark_n_routed_experts` / DSpark 3 层 | 128 / 3 | 42.67 | DSpark 当前按 TP2 pair 设计；TP3 需决定 draft 是复制、只在两个 rank 跑（32-64 等不均衡）还是重写切分 |
| `vision_config`（text_image） | 16 heads / 2816 inter / 32 layers | 不整除 | 可让 vision 继续只由 rank0/部分 rank 承担，但需同步 `text_image` 的 encoder 归属、显存与通信；非纯文本 TP3 需单独设计 |

**结论**：**MoE 专家主体（384 experts / 2304 inter）恰好可 3 等分**，这是 TP3 唯一“省心”的部分；但 attention/head/o_groups/vocab/DSpark/vision 都存在不整除或 2D/pair 语义依赖，必须做 padding 或非均匀切分，并让所有 kernel/通信假设各 rank 等长、等 shape 的既有代码适配。

### 3.2 必要改造清单（跨层）

1. **引擎与计划**：`world=3` 分支与错误信息；`plan.Split` 支持 3 份非均匀/补齐的 head/o_group/vocab/engram 切分；rank cache 增加 rank2 与 `rank{r}of3-*.bin`；DSpark/draft、Engram、`text_image` 在 3 rank 下的归属；`native.zig`/`model.zig` 的 `world` 限制与 HIP gating。
2. **集合通信与传输**：把 `tcp_coll` 的单 peer（`1 - rank`）改成 3 rank 三角形/环拓扑；控制握手 `world/rank/plan/身份`、序列号、超时与 abort 协议从两方改三方；当前 A-B 双缆条带（`TP_STRIPE`）在三角环下不复存在，需设计每对 1 缆的数据面；HIP 没有 verbs RDMA ring，TCP 是唯一现实承载；若考虑 generic `fabric`，需整体接入并替换 family-local `Coll`。
3. **Kernels / 数值路径**：`add2_bf16` → 3 路 rank-ordered 相加（保持 0→1→2 顺序才可能 bit-exact）；`hc` 的 `G=[world,rows,D]` 布局、decode logits 的两块拼接、vocab half 的 argmax/candidates 读出、prefill 的 head_g 布局；Triton/HIP Dsv41 kernel 的固定 2 份模板与测试；若引入 ring all-reduce/reduce-scatter 则改变加法顺序与舍入，只能作为非 bit-exact 新模式，需要新质量基线。
4. **输入与部署**：`prepare_inputs.py` 由 `(0,1)/world=2` 改为 3 份并生成校验报告（当前 A 站 inputs bundle 100G，三 rank 权重 cache 总量约 +50%，需 C 站盘余与重打包；现有 A 站余 601G、C 站余 944G 够放，但不能复用旧 rank cache）；`first_light.sh`/`serve-rank0.sh`/`serve-rank1.sh`/GPU 锁/日志/health 从两机改三机；`deploy_rank0.sh` 两机部署规则改三站同版本与原子切换。
5. **管理面与观测**：`ops/cluster_const.py`、`ops/cluster.py` 的 pair 模型、`load/unload/status/versions/flow/e2e`、TTL（目前默认关）、Web 管理页与门禁 `strixfold` 均按 2 机配置；三机后需要新的状态机、健康判据与回滚脚本。
6. **测试与验收**：新增 3 rank golden（含 padding 边界、vocab 非整除、DSpark、多模态）；故障注入（任一 rank 退出/网络丢包/启动乱序）；长跑 soak；新旧版本对比需要重建 1214 金标与性能基准。

---

## 4. 本集群三机环网与性能/内存一阶评估

### 4.1 网络现实（E1/E2）

[`inventory/net.yaml`](../../inventory/net.yaml) 当前真值（2026-12-15 起）：**A-B 双缆**（`10.10.10/24` + `10.10.13/24`，均 Gen3 40G、MTU 1500），**C 已摘出 USB4 环，仅 LAN 管理面**。三站每站只有两个 USB4 口，要恢复三机环必须重接为三角环：

| 项目 | 当前 TP2（A-B 双缆） | TP3 三角环（A-B / A-C / B-C 各 1 缆） |
|---|---|---|
| 站数 / 每站 USB4 口占用 | 2 站 / A、B 各 2 口全占，C 0 | 3 站 / 每站 2 口全占（每对 1 根，无空闲口，不能再条带） |
| 单链路协商 | A-B 两缆均 Gen3 40G | A-B Gen3 40G；A-C / B-C 历史为 Gen2 20G；但实测三对 TCP 都只有 **9.1–9.3 Gb/s**（H2H 未开，Gen2/Gen3 差异可忽略） |
| 对 StrixFold 可用带宽 | 两缆可对同一 peer 条带（`TP_STRIPE=10.10.13.1`，`COLL_PROXY_STRIPE_KIB=16`） | 两条缆各自对一个 peer，**每条都要单独承载一份完整 partial**；聚合口数不变但无法合并成单 peer 的条带 |
| 生效前置 | 现役已运行 | 重接线 + 恢复旧地址/路由/MTU + 改 `net.yaml`/`netplan`/NM + `rpc_check --only usb4,inventory`；停/复验 GLM RPC 与 1214 pair；C 当前仅 LAN（`192.168.10.37`），数据面需接回 USB4 |

> 依据：[`net.yaml#L4-L17`](../../inventory/net.yaml#L4-L17)、[`#L53-L75`](../../inventory/net.yaml#L53-L75)，以及 [部署可行性调研 §5.4.8](./2026-12-11_StrixFold本集群部署可行性调研与方案.md) 的双缆实测与 C 摘环记录（E2）。

### 4.2 通信量：TP3 下每 rank 多一份完整 partial

上游设计的关键事实（[COLLECTIVES-DESIGN §1/§5.1/§5.3](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/COLLECTIVES-DESIGN.md#L21-L51)）：

- 每个模型归约是 **fp32 full partial 的 all-gather**，再由每个 rank 按 rank 顺序相加；每 2048-row prefill chunk 共 42 次 gather，每 rank 每方向约 **2.0 GiB**（约 1.024 MB/prompt token）。
- 上游实测 2048-row chunk 传输：**单缆 MTU 1500 约 807 ms，双缆条带约 512 ms**（E3；本集群实测双缆 vs 单缆 prefill 分别 1,282 vs 1,073 tok/s，+18%，E2）。
- **TP2**：每个 rank 只需把自有 partial 发给唯一对端（双缆可将这 1 份切两半条带，故 512 ms）。
- **TP3（三角环，不改归约算法）**：每个 rank 要把同一份 full partial 分别发给两个对端，**发送字节 2S**（是 TP2 的 2 倍）；每个对端各占一条单缆，每条缆都要传完整 S，2 条缆并行也只能做到与“单缆传 S”同量级（约 807 ms/chunk），相比现役双缆约 512 ms 约 **1.58× 传输时间**（理论上若链路能力完全对称、无 CPU 瓶颈，最乐观也就是每缆 S 的下限；反之若加 padding/三方同步会更差）。
- 若改成**双向环 all-reduce / reduce-scatter+all-gather**：每 rank 总发送可降到约 4S/3，两个方向分摊到两条缆约 2S/3/缆，理想传输约 538 ms/chunk，接近现役双缆 512 ms；但这会改变归约顺序/数值路径（不再 bit-exact）、需要新的 3 rank 协议与同步实现，且必须处理三机 hang/超时（上游现有设计对两机都还没有完整超时/abort，见设计 §1）。

### 4.3 prefill / decode / 内存的一阶估算（假设：现有 TP2 实测按 rank 线性缩放，忽略 padding/同步新开销）

| 指标 | 现役 A-B TP2 双缆（E1/E2） | TP3 三角环（一阶） | 判断 |
|---|---:|---:|---|
| 聚合算力 | 2 站 | 1.5× | 上限 +50%；实际受 padding/o_groups/同步影响 |
| 每 rank 权重 | 1/2 分片 | 1/3（专家/中间宽可整除；注意力等部分 replicated） | 理论约 −1/3，实际约 −25%～−30% 量级，需重打包 |
| prefill 吞吐 | **1,282 tok/s**（1818 tok，TTFT 1.42 s） | 现役 1.42 s 可拆为计算部分约 1.14 s + 现传输约 0.28 s；理想计算 0.76 s + TP3 直接 all-gather 传输约 0.55 s（1.58×单缆口径，按 1818 折算）→ 约 **1.31 s（~1,390 tok/s）**，若考虑 padding/同步可能回到 ~1.42 s 或更慢 | **约 −5%～+10%，大概率接近持平**；不构成明确收益 |
| decode 吞吐 | **66.8 tok/s**（code 400；E2） | 单 token 通信量小（双缆相对单缆仅 +2%，说明 decode 不是通信主瓶颈）；理想算力 1.5× → 上限约 **100 tok/s**；加 padding/3 路同步/三元归约后保守估 **80–90 tok/s（+20%～35%，未实测）** | 理论有吸引力，但需原型实测；且受长上下文 prefill 与 DSpark/前缀缓存约束 |
| 单站显存 / GTT | 现役 A/B active/peak ≈105.6 GiB（health），1M/4 流已可运行 | 权重下降带来约 20–30 GiB 量级余量（未精确拆分 replicated 比例） | 不是当前瓶颈（现役已装下 1M/4 流）；主要价值是未来更大模型或更多槽位 |
| 可用性 / 失败域 | 任一 A/B 故障影响 1214；C 故障不影响 | 任一 A/B/C 故障都影响整个 1214 pair；三站需同版本、同 kit、同配置 | 可用性下降，运维面从 2 站变 3 站 |

> 结论：**在现役 1214 已能跑 1M/4 流的前提下，TP3 最可能兑现的是 decode 的一定提升，而不是 prefill 或容量刚需；TCP 三角环让 prefill 通信成为主要抵消项**。

---

## 5. 成本与代价（非时间估算）

### 5.1 工程成本（XL）

- **上游引擎 fork 维护**：需在 `families/dsv41` 改 `native/model/plan/round/lanes/comm/tcp_coll/rdma/prompt/draft` 与 HIP kernels/Triton 模板，并持续 rebase 上游 main；上游当前 PR 活跃（12-19/20 仍有 #132/#131/#130/#129/#122），长期 fork 冲突风险高。
- **输入资产重新生成**：TP2 inputs bundle 现 100G（A 站 `inputs-tp2-nixlab1214-307f7d7c`）；TP3 需 3 份 rank cache（约 1.5× 权重存储，A 盘余 601G、C 盘余 944G 可放），且 vocab/head/o_group padding 与切分规则会改变 cache key/校验和，不能复用现有 rank0/rank1；需要重新验证 1214 输入资产与量化布局。
- **部署/管理面**：`first_light.sh`、`serve_lib.sh`、`deploy_rank0.sh`、GPU 锁、启动自检、`cluster_const.py`/`cluster.py`、`status/versions/load/unload/flow/e2e`、TTL、Web、门禁与 `rpc_check strixfold` 都是两机模型；需要成对/成三站的新编排与回滚。
- **质量/数值验证**：padding 与非均匀切分、3 路 rank-ordered add、DSpark/多模态/1M context/4 流/故障注入/900s soak；现有 1214 金标只能覆盖 TP2，TP3 需要新基准。

### 5.2 硬件、网络与机会成本

- **接线与网络**：要恢复三角环，必须拆掉现役 A-B 双缆（第二缆改作 A-C 或 B-C），失去 A-B 双缆条带与 GLM RPC 可用的双缆拓扑；三站 USB4 口全占，无升级余量；C 的两段历史为 Gen2 20G（但 TCP 同为 ~9.1–9.3 Gb/s，不是主要问题）；需改 `net.yaml`/netplan/routes/MTU 并重跑 usb4 门禁，期间 1214/GLM RPC 不可用。
- **C 站让位**：C 当前运行 `halogen-qwen3.8-flash-next`（1M context，health `ok`，2026-12-20 E1；该站 /data 余 944G）。StrixFold TP3 要占用 C 的 GPU/GTT 与内存（A/B 的 1214 权重+KV+arena 已近 106 GiB，三站无法与 C 的 ~100 GiB halogen 共存）；因此必须停掉或迁走 Qwen3.8 服务，**直接损失单站主力 Qwen 能力**，且 C 失去独立承载单机模型的可用性。
- **运维风险**：三机任一宕机/断链都中断 1214；H2H 关闭、USB4 retimer 波动、不同站内核/ROCm/HIP kit 版本漂移、GPU 锁顺序、启动时序、日志排障复杂度均增加；回退需重新接线、恢复 A-B 双缆配置和重装 TP2 输入/服务。

### 5.3 非技术替代方案的性价比更高

1. **升级上游 main**（[TRACKER §1.4](../../spec/upstream-tracker/TRACKER.md#L139-L153)）：#118 fast load（model-open ~42.5→36.7–38.7 s、加载峰值 RSS 约减半）、#119 decode +2.1% bit-exact、#120 arena −25% 内存、#106 prefill bit-exact 优化；不改接线、不占 C、不影响 Qwen，风险与成本远低于 TP3。
2. **长上下文/API 超时治理**：1214 现役痛点来自 35 万 tokens 级会话的冷 prefill 与 ~300 s 链路超时（见阶段 B 调研及近期故障记录），优先通过新会话/compact、`API_TIMEOUT_MS`/代理超时治理解决；TP3 对单条超长 prompt 的 prefill 并非净收益。
3. **C 站保持现状**：C 作为单机 `halogen-qwen3.8-flash-next` 保留 1M 单站能力，比让它加入 TP3 的边际价值更高。

---

## 6. 建议与触发条件

**建议：暂不投入工程实现，保留为中期储备。**

满足以下任一条件再重启评估：

1. 出现**两机 128GB×2 装不下的新模型/量化档**，必须用三机总内存（>2×GTT/权重）才能部署；
2. 业务把 **decode 吞吐** 作为 1214 的首要 KPI，且经原型实测 TP3 在本集群能稳定达到约 +20%～35% 以上、同时 C 站可长期让出；
3. 上游原生出现 **通用 N-rank/TP3 支持**（或决定把 `fabric` 接入 HIP dsv41），fork 成本显著降低；
4. C 站 halogen 长期停用/迁移，三机 24×7 可用，且完成三角环与 A-B 双缆切换的运维方案。

若届时启动，建议顺序：**上游 issue/RFC → 3 rank 设计评审与 golden → 非生产原型（先验证通信/数值，再做端到端）→ 影子 A/B/C 实测 → 才讨论切生产**；不要直接在现役 A-B pair 上改动。

---

## 7. 未实测 / 待验证清单

1. 上游是否已有内部 TP3/N-rank 草案或计划（本轮仅检查公开 PR/文档；需 issue/维护者确认）。
2. TP3 在本集群真实 GPU 上的 decode/prefill 比例：本文按 TP2 实测线性外推，未包含 3 路同步、非均匀/padding 开销、A/B/C 硬件差异。
3. `fabric/collective.zig` 若接入 HIP dsv41 的可行性、与 TCP 传输/超时/身份握手的适配成本。
4. 129280 vocab / 64 heads / 8 o_groups 在 padding 或非均匀切分下的量化精度与质量回归（尤其 6-bit head、argmax/candidates）。
5. DSpark/MTP（128 experts、3 层）、vision `text_image` 在 TP3 的归属与性能。
6. C 站加入后三角环的链路稳定性、TCP 重传、USB4 retimer 行为与 900s soak。
7. 3 份 rank cache 的重打包耗时、校验方案与 C 站 GTT/内存峰值。
8. 三机故障注入（任一 rank 被杀、断链、启动乱序）下的超时/回滚行为（上游两机设计当前尚无完整超时/abort）。
9. 与现役 GLM RPC、C 站 Qwen 并发的资源互斥与切换流程。

---

## 8. 参考与证据索引

- 上游 `Shoestring-dev/StrixFold` @ `01422f13662a`：
  - [`docs/HARDWARE.md`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/docs/HARDWARE.md)（两机限制）
  - [`zig/src/families/dsv41/native.zig`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/native.zig)、[`model.zig`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/model.zig)、[`plan.zig`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/plan.zig)
  - [`tcp_coll.zig`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/tcp_coll.zig)、[`coll.zig`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/coll.zig)、[`round.zig`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/round.zig)、[`lanes.zig`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/families/dsv41/lanes.zig)
  - [`tools/dsv41-hip/COLLECTIVES-DESIGN.md`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/COLLECTIVES-DESIGN.md)、[`ADAPTER.md`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/ADAPTER.md)、[`serve_lib.sh`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/serve_lib.sh)、[`first_light.sh`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/first_light.sh)、[`deploy_rank0.sh`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/deploy_rank0.sh)、[`prepare_inputs.py`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/tools/dsv41-hip/prepare_inputs.py)
  - [`zig/src/fabric/collective.zig`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/zig/src/fabric/collective.zig)、[`docs/n-link-speed-up.md`](https://github.com/Shoestring-dev/StrixFold/blob/01422f13662a/docs/n-link-speed-up.md)
- 本集群真值/实测：
  - [inventory/net.yaml](../../inventory/net.yaml)（A-B 双缆、C 摘环与回退说明）
  - [2026-12-11_StrixFold本集群部署可行性调研与方案.md](./2026-12-11_StrixFold本集群部署可行性调研与方案.md)（§3.2 拓扑/网络、§5.4.8 双缆实测）
  - [2026-12-16_StrixFold-1214阶段B深入调研.md](./2026-12-16_StrixFold-1214阶段B深入调研.md)（无前缀缓存/TTFT/现役运行态）
  - [2026-12-16_C站双halogen共存_Qwen3.8-Flash-Next与Qwen4-35B内存评估.md](./2026-12-16_C站双halogen共存_Qwen3.8-Flash-Next与Qwen4-35B内存评估.md)（C 站 halogen 资源占用）
  - [上游 TRACKER](../../spec/upstream-tracker/TRACKER.md)（12-20 复核 main `01422f13662a`、近期 PR/合并项）
