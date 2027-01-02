# 「Mistral 95B」与 Qwen3.8-Flash-Next 对比调研

---

id: research-mistral95b-vs-qwen38-flashnext-2026-12-20
type: research
version: 2.1
status: done（E1 仓内事实核对 + E3 上游/第三方检索；**未下载权重、未加载、未改任何站上配置**）· **v1.1** §5.1–5.3 · **v1.2** §5.4 HIP · **v1.3** §5.5 DwarfStar 现状 · **v1.4** §5.6 ds4 判定 · **v1.5** §5.7 下载 · **v1.6** §5.8（误判，已废） · **v2.0** §5.8 更正为首选引擎 · **v2.1（2026-12-21）★ §5.9 GLM/Qwen3.8 的量化档·吞吐·质量损失**
date: 2026-12-20
depends: [upstream-tracker]
upstream: [ADR-0014, ADR-0010]

> **触发**：Scott 令「调研分析一下 Mistral 95B 模型 对比 qwen 3.8 flash next」。
> **证据分级**：E1 = 本仓/本集群既有实测与配置真值；E2 = 上游 README/模型卡/官方博客；E3 = 第三方检索（媒体、社区实测贴、GGUF 转换者）。
> **边界**：本文**不下载、不部署、不改任何站上配置**。所有「能跑多快」的 Mistral 侧数字均为**别人机器上的单次读数**，未在本集群复现。

---

## 0. 结论前置

| # | 问题 | 判定 | 依据 |
|---|---|---|---|
| 1 | 到底有没有「Mistral 95B」这个型号 | ★ **没有叫这个名字的型号**；用户所指 = **Mistral 5 Nano**（`mistralai/NemoChonk-Nano-95B-A7B-Preview`，**95.2B 总参 / 6.7B 激活**），2026-12-17 开放权重预览发布 | §1 |
| 2 | 能力谁强 | ★ **Nano 强，且是同一把尺子量出来的**：Artificial Analysis Intelligence Index v5.0.2 总分 **35.7 vs 28.2**，10 项子测里 Nano 赢 7 项 | §3 |
| 3 | 本集群吞吐谁强 | ★ **Qwen3.8-Flash-Next 明显强**：decode **58.16 / 54.25** vs Nano 在 Strix Halo 上 **32.9（MTP 40.2）**；prefill **~1,990** vs **339**（@16k） | §6 |
| 4 | 谁能落地 | ★ **两者都能，但形态不同**：Qwen 走**闭源 halogen 容器 + 私有 `.hgn`**（已生产验证，1M 实测可用）；Nano 走**开放 GGUF + llama.cpp/DwarfStar**（权重可审，但 gfx1151 上 llama.cpp **未验证**） | §5 |
| 5 | 建议 | ★ **不替换生产**。Nano 列为「**合规可审的第二单机档**」候选，先做**不改生产**的影子验证；仅当「能力优先、且可接受 <40 t/s」时才考虑让 Nano 顶 Qwen | §7/§8 |
| 6 | 顺带发现 | ★ 同集群的 **Qwen4-35B-A3B**（decode 189.6 t/s、8 并发聚合 371.7）在吞吐上比两者都快一个数量级，能力档 24.7 —— 说明「快」与「聪明」在本集群是**两条曲线**，不要用一条轴选型 | §3/§6 |
| 7 | **（2026-12-21 补充）若要部署，用什么推理端与量化档** | ★ **路线 A（首选）= llama.cpp 主线 Vulkan 平行构建 + `Q3_K_XL`（44.20 GB，KL 0.0334）**，MXFP4 冒烟通过再切 `MXFP4_MOE`（53.35 GB，KL 0.00243 ≈ 无损）；**路线 B（备选）= DwarfStar/ROCm + `mistral5-nano-best`（54.49 GiB，0% 掉分）**，它是同款芯片上**唯一有一级读数**的组合。★ **不要用 IQ2/Q2_K 档**：Nano 每 token 只读 0.87 GiB 专家，压专家不提速只掉质 | §5.1/§5.2/§5.3 |
| 8 | ★★ **（2026-12-21 更正）真正的首选引擎是 Crucible** | **`jaedync/crucible-strix-halo`**（gfx1151 专用 C++20/HIP + Rust，Apache-2.0，v0.51.4）：Nano **4.41 bpw** 实测 **78.2 / 76.5 t/s、prefill 2,515@16K、8 流 194.3** ⇒ 比 DwarfStar 快 **2.4× / 7.4×**，也反超 halogen 跑 Qwen3.8（58.16）。它同一套 sweep 对 **GLM-5.3 单机 28.7 vs 我们双机 19.4**、**Qwen3.8 16K prefill 2,193 vs 1,990** 也有优势 ⇒ **它对本集群的价值大于 Nano 本身**。llama.cpp / DwarfStar 降为备选；§5.8 的「不可行」是认错仓库（Grimvane 同名产品），已更正 | §5.8 |

---

## 1. 型号澄清（先纠正题面）

- **不存在名为「Mistral 95B」的型号**。2026-12-17 Mistral 发布 **Mistral 5 预览**（内部代号 **NemoChonk**），一次两款：**Nano** 与 **Flash**。其中 **Nano 的官方精确参数量 = 95.2B 总参 / 6.7B 激活**（博客四舍五入成「95B / 7B」）⇒ **这就是题面说的「Mistral 95B」**。
- 同批的 **Flash = 422.1B 总参 / 24.1B 激活**，**不在本集群单站可行范围**（见 §5）。
- Qwen 侧题面写「qwen 3.8 flash next」= **Qwen3.8-Flash-Next**（官方发布 2026-08-26，125B 主模型 + 51B n-gram 表 + 4B MTP head / 6B 激活），与本集群生产名 `qwen3.8-flash-next` 同一物（E2 + E1）。

> ⚠ 两个容易混的点：① **Mistral 5 是与 NVIDIA 经 Nemotron Coalition 联合预训练**、Mistral 做的后训练（E3）；② Nano/Flash 都是 **Preview**，Mistral 明说后续还会改进 ⇒ **权重与 GGUF 都可能变、需重下**（E3）。

---

## 2. 规格对账

| 项 | Mistral 5 Nano（= 题面「Mistral 95B」） | Qwen3.8-Flash-Next | 说明 |
|---|---|---|---|
| 形态 | MoE，95.2B 总 / **6.7B 激活** | MoE，125B 主 + **51B n-gram 表**（挂宿主侧）+ 4B MTP / 6B 激活 | 两边都靠「大存量 + 小激活」 |
| 架构特征 | 512 专家 / 每 token 激活 10；稀疏注意力（压缩 indexer）；hyper-connection | **GDN + QSA** 混合注意力；Gated Residual 4 分支；n-gram embedding 可 offload 到 host | 都是「稀疏注意力 + 索引器」路线，同代思路 |
| 上下文 | **1M**（卡上写明；max output 256K） | **原生 262,144 → YaRN 1M** | 本集群 Qwen 1M 已实测（E1） |
| 多模态 | 文本 + 图像输入，文本输出 | 多模态（文本 + 视觉） | halogen 视觉侧车默认不加载 |
| 原生精度 | **MXFP4** | 未在博客标注（官方发布为高精权重） | 决定量化策略（见 §5） |
| 权重体积 | HF **63.3 GB / 4 分片** | 本集群生产 `.hgn` **62.11 GiB** + ngram **47.68 GiB**（分页） | 见 §5 容量 |
| 推理控制 | `reasoning_effort` low/high/max（默认 high） | 思考链/effort 由模板与引擎控制 | 影响「同分数不同算力」的比较口径 |
| 推荐采样 | temp 1.0 / top_p 1.0 / min_p 0.005 | 按官方卡 | — |
| 分词器 | n4-v6，约 262k 词表 | 自有 tokenizer（`.hgn` 配套） | llama.cpp 侧需 `--special`（E3） |
| 官方参考栈 | **Mistral 自家 vLLM fork**（`mistral/Mistral5-NemoChonk-Preview`），3-token MTP 内置 | vLLM/SGLang 官方栈 + 本集群 halogen | 两者都不是「llama.cpp 优先」 |
| 许可 | **Mistral 5 Ecosystem Open-Weight License**（改良 MIT） | **Qwen Community License 1.0**（第三方转述；HF 字段另有 apache-2.0 记录，**口径存疑未核**） | 见 §4 |

---

## 3. 能力对比（同尺子，但**厂商转述**）

★★ 全表来自 **Artificial Analysis Intelligence Index v5.0.2**，由 Mistral 在模型卡上**并列引用**（E3，非我方实测）：

| 基准 | Mistral 5 Nano（Max） | Qwen3.8-Flash-Next | 谁赢 |
|---|---:|---:|---|
| **总分** | **35.7** | 28.2 | Nano（+7.5） |
| AA-Briefcase v1.1 | **54.6** | 53.2 | Nano（+1.4，接近） |
| AutomationBench-AA | **70.2** | 55.9 | Nano（+14.3） |
| GDP.pdf | **23.6** | 15.6 | Nano |
| FrontierCode 2.0-AA | **28.2** | 27.1 | Nano（+1.1，接近） |
| Terminal-Bench 4.1 | **32.8** | 24.2 | Nano（+8.6） |
| Terminal-Bench-Science 0.1 | **18.1** | 7.1 | Nano（+11.0） |
| CritPt v2 Hard | **40.0** | 24.5 | Nano（+15.5） |
| AA-Omniscience 准确率 | 19.7 | **23.5** | Qwen（Nano 事实知识更少） |
| AA-Omniscience 非幻觉率 | **82.4** | 53.2 | Nano（+29.2） |
| HLE-Diamond | 24.6 | **16.3** | Nano |

**怎么读这张表（三条口径警告）**：

1. ★ **它是厂商引用、不是中立复测**：Mistral 自己把 Qwen3.8-Flash-Next 列进对比表，且 **Nano 用 `Max` 档**、Qwen 侧档位未标注 ⇒ 「35.7 vs 28.2」应读作「**同等价格带上 Nano 的上限更高**」，不是「逐项实测盖章」。
2. ★ **Nano 的能力形状是「推理强、知识弱」**：CritPt/自动化/Terminal 系大幅领先，但 Omniscience 准确率反而**低于** Qwen（19.7 vs 23.5）。模型卡自己给的解释是「知道得少、但更愿意承认不知道」——**适合当 agent 执行器，不适合当知识库/事实检索**。
3. ★ **两侧官方基准不可横比**：Qwen 官方卡用的是 DeepSWE 1.1 / SWE-bench Pro / CoWorkBench 等另一套口径（SWE-bench Pro **62.5**、GPQA Diamond **91.7**），**与 AA 指数没有可比性**，不要拼接引用。

**编码 agent（AA Coding Agent Index v2.1）**：Nano **31.1**（Terminal-Bench 25.8 / SWE-Atlas 48.4 / FrontierCode 19.2），**低于** GLM-5.3-Flash 的 **36.8**（同 Mistral Vibe harness）；AA 尚未给 Qwen3.8-Flash-Next 出该指数 ⇒ **agent 编码这项无法与 Qwen 对表**。

---

## 4. 许可与供应链（治理面，最容易被跳过）

| 维度 | Mistral 5 Nano | Qwen3.8-Flash-Next（本集群形态） | 对本站的含义 |
|---|---|---|---|
| 许可形态 | **改良 MIT**（`Mistral 5 Ecosystem Open-Weight License`） | 官方 Qwen Community License 1.0（存疑）；**但生产实际是第三方 halogen EULA + 私有 `.hgn`** | 两者都**不是**纯 Apache/MIT |
| 商业化限制 | §2：**做 MaaS 转售** 或 **集团连续 12 个月营收 > 10 亿美元** ⇒ 需单独商业授权；§3a 临时内部测试、§3b 走官方产品例外 | Qwen 侧：从事 MaaS / AI 办公助手需单独授权 | ★ **本站自用不触发**；但**不得对外提供 API 转售** |
| 权重可审 | ✅ safetensors 开放（HF）+ 社区 GGUF 多家 | ❌ 生产权重为**私有 `.hgn`**，无 GGUF 生产路径 | ★ 这是 Nano 的**唯一结构性优势**：跑在一个能读的文件上 |
| 引擎可审 | ✅ llama.cpp（开源）；DwarfStar（MIT） | ❌ halogen 为**闭源 OCI 二进制**（EULA 允许基准发布、零遥测） | 供应链风险对比见 [Qwen3.8 系列调研](./2026-10-01_Qwen3.8系列本地推理加速调研.md) §1 |
| 版本稳定性 | ⚠ **Preview**，权重会变 | ✅ 生产已 pin digest + 固定 `.hgn` | Nano 暂不适合当生产基线 |

---

## 5. 本集群部署可行性（E1 硬件真值 + E3 上游要求）

**硬件前提（E1）**：三站各 Ryzen AI Max+ 395 / 128 GiB / gfx1151 / **GTT 上限 117.2 GiB**（`amdgpu.gttsize=120000`；C 站 `ttm.pages_limit=32000000`、B 站 `30720000`）；纪律 = **禁止同站叠加加载**。

| 检查项 | Mistral 5 Nano | Qwen3.8-Flash-Next | 判定 |
|---|---|---|---|
| 权重可得性 | ✅ HF 开放 63.3 GB / 4 分片；社区 GGUF 至少 4 家（antirez / Xylolabs / unsloth / ggml-org） | ✅ 官方开放；本集群生产用 halogen `.hgn`（62.11 GiB + 47.68 GiB ngram） | 两者都可下 |
| 单站容量 | ✅ **best 档 54.49 GiB**（antirez）→ GTT 117.2 余量充足，KV 空间大 | ⚠ 1M / 4 slots 实占 **≈100 GiB**（C 站 2026-12-16），余 **17–20 GiB** | Nano 容量余量明显更好 |
| 引擎支持 | ⚠ **本仓 `/opt/llama.cpp` 主线 `master-d521ac52`（2026-12-11）不含 `nemochonk`** —— 上游 **PR #35028 于 12-17 合入**、**#35052（内嵌 MTP）12-18 合入** ⇒ **必须先升引擎** | ✅ halogen 0.20.7 / 0.23.4 已生产验证 | Nano 需一次引擎升级（走影子 A/B，非直接上生产） |
| gfx1151 / RDNA 适配 | ⚠ **llama.cpp 侧 Vulkan/ROCm 均未验证**（12-18 社区口径「nothing runs RDNA yet」）；**唯一有 Strix Halo 读数的是 DwarfStar（ROCm）** | ✅ 已长跑（含 1M / int8 KV） | Nano 的「本集群可跑」目前**只有 DwarfStar 一条证据链** |
| 量化档策略 | ★ 模型**「量化敌对」**：专家内先平方再降维，up 矩阵误差被平方放大 ⇒ MXFP4→2bit 时 log-perplexity 0.636→1.643；**只能压 down 矩阵** | 生产 `.hgn` 5.53 bpw；GGUF 路径已退役（历史 IQ4_XS 27.55 t/s） | Nano 低于 4 bpw 会明显掉质 |
| 1M 上下文可达性 | ⚠ 能力档 1M，但**当前构建 KV 走 16-bit（原生 8-bit）**，Strix Halo 上开多大未公布 ⇒ **未实测** | ✅ 已实测 1M（`HALOGEN_CTX=1048576` + KV8 + YaRN4） | 长上下文**仍是 Qwen 的地盘** |
| 视觉输入 | ⚠ 需视觉侧车（部分 GGUF 含 Pixtral encoder ≈3.38 GB） | halogen 视觉侧车默认不加载（`.hgn` 857 MiB） | 两者都要额外开 |
| 磁盘 | ✅ best 54.49 GiB（或 Q3_K_XL 44.20 GB） | 已占用（62.11 + 47.68 GiB） | 无压力 |

**Mistral 5 Flash 直接排除**：flash-best **226.32 GiB**、flash-smallest **133.75 GiB** ⇒ 128 GB 单站只能 **SSD streaming**，Strix Halo 实测 **decode 6.17 t/s / prefill 60.3 t/s**（E3）⇒ **不在本集群可用范围**。

### 5.1 推理端候选（谁能吃 `nemochonk`，且能在 gfx1151 上跑）

| 推理端 | 许可/形态 | gfx1151 证据 | 判定 |
|---|---|---|---|
| ★★ **Crucible**（`jaedync/crucible-strix-halo`） | **Apache-2.0** · C++20/HIP + Rust server | ✅ **gfx1151 专用**，上游在 8060S + ROCm 10.2 上有五族实测（含 Nano **78.2/76.5、prefill 2,515@16K**）；**私有 ROCm 10.2 由 `setup` 另取 134 MB（非随包附带）**，不落系统 ROCm | ★★ **首选**（2026-12-21 更正，详见 §5.8）；须防 bus factor 与快迭代（pin tag）；**GTT 需 ≥130 GB（C 现状 125.8 GB 待改内核参数）** |
| **llama.cpp 主线**（本仓 `/opt/llama.cpp` = **Vulkan 构建**，`master-d521ac52`） | MIT | ❌ 现役提交**不含** `nemochonk`（上游 **PR #35028** 12-17、**#35052** MTP 12-18 才合入）；Vulkan/RDNA 无公开验证 | 备选（零新引擎路线）：须**平行构建 + 影子验证**，不得覆盖现役构建 |
| **DwarfStar / ds4**（`antirez/ds4`） | MIT | ✅ **同款 Ryzen AI Max+ 395 + ROCm 有一级读数**：decode **32.9 / MTP 40.2**、prefill **339@16k**、**131,072 ctx 分配可跑** | 次选：唯一「已在同芯片上证明能跑」的组合；但 ★ **本集群 ds4 已整体卸载**（2026-12-21 用户告知）⇒ 属**重装**而非"已有备用"（代价见 §5.5）；且 [ADR-0010](../../adr/ADR-0010-DwarfStar第二引擎引入立项.md) v1.3 = 「引擎保留 / 专属量化清退」⇒ **重新启用须补裁** |
| Mistral 官方 vLLM fork | Mistral 参考实现 | ❌ CUDA（FlashMLA SM100 / Hopper 专用内核），gfx1151 无路径 | **排除**（仅作官方口径参照） |
| NInfer-all / Basalt | 第三方 | ❌ CUDA（RTX 3090/5090/PRO 6000 读数） | **排除**（可作跨平台读数参照） |
| chonk.cpp（@V3sr） | MIT | ⚠ llama.cpp 的 CUDA + **Vulkan** 专家缓存扩展（RTX 3090 上 108.2 t/s），**gfx1151 未验** | **观察不引入**（等于第四个引擎，须 ADR） |
| MLX / oMLX | — | ❌ Apple Silicon | **排除** |

> ★ 注：本集群是 **128 GiB 统一内存**，模型可**整块驻留**，因此 chonk.cpp / NInfer 那类「专家缓存 + PCIe 预取」的卖点在本集群**无收益**（那是 24–48 GB 卡才需要的）。

### 5.2 量化档候选（按「质量/体积」选，不是「越小越好」）

★★ **先记住一个数**：Nano 的**每 token 实际读取 ≈8.92 GiB**，其中 **8.05 GiB 是 dense/shared（BF16+FP8）**、**只有 ≈0.87 GiB 是 routed experts**（E3，实测口径）⇒ **压专家几乎不提速，只掉质量**；而 117.2 GiB GTT 装 50 GiB 级权重毫无压力 ⇒ **本集群应选质量档，不选省内存档**。

| 文件（来源） | 体积 | 专家位宽 | 质量证据（口径不同，**不可横比**） | 建议 |
|---|---:|---|---|---|
| Xylolabs `MXFP4_MOE` | **53.35 GB** | 原生 MXFP4（专家**无损**） | 相对 MXFP4+BF16 参考：mean KL **0.00243** / top-1 **98.04%** | ★ **首选**（前提：Vulkan 上 MXFP4 内核可用，需冒烟） |
| Xylolabs `Q3_K_XL` | **44.20 GB** | 3.71 bpw | KL **0.0334** / top-1 **92.75%** | ★ **Vulkan 安全档**（k-quant 内核最成熟） |
| Xylolabs `IQ3_XXS` | 40.60 GB | 3.41 bpw | KL 0.0946 / 87.91% | 备选（需留更多 KV 空间时） |
| Xylolabs `IQ2_XS` / `IQ2_XXS` | 32.44 / 28.21 GB | 2.73 / 2.37 bpw | KL **0.348 / 0.529**、top-1 **≤77%** | ❌ **不用** |
| antirez `mistral5-nano-best` | **54.49 GiB** | MXFP4 up / MXFP4 down（dense Q8_0） | 相对同系 best 掉分 **0%**（代码/文本 perplexity） | ★ **DwarfStar 路线唯一推荐档** |
| antirez `balanced` / `compact` / `smallest` | 45.66 / 36.82 / 33.76 GiB | down 降 Q2_K 起 | 代码 perplexity **+3.7% / +18.9% / +23.1%** | ❌ 128 GB 机器**没有理由**付这个代价 |
| ox-ox `BF16-MXFP4` | 58.02 GB（含 MTP + 视觉 3.38 GB） | 原生（含 Pixtral 编码器） | — | 仅**需要图像输入**时选 |

> ⚠ 两套质量数**不能混用**：Xylolabs 是对「MXFP4+BF16 参考」的 **mean KL / top-1**；antirez 是对**具体样本**（Redis 源码、Mistral 续写）的 **log-perplexity**。做决策只看**同一张表内**的相对关系。

### 5.3 推荐组合与内存预算

| 路线 | 推理端 | 量化档 | 上下文起点 | 预期（参考值，**未在本集群复现**） | 落地前置 |
|---|---|---|---|---|---|
| **A（首选）** | llama.cpp 主线 **Vulkan**，**平行构建**（如 `/opt/llama.cpp-nemochonk`，不覆盖现役） | `Q3_K_XL` 44.20 GB；MXFP4 冒烟通过则切 `MXFP4_MOE` 53.35 GB | 32k → 262k | 同芯片参照：decode **33–40**、prefill **339@16k** | 升引擎（含 #35028/#35052）+ 影子；端口沿用 8080（**须停 halogen，互斥**） |
| **B（备选）** | **DwarfStar / ds4**（ROCm） | `mistral5-nano-best` **54.49 GiB** | 32k → 131k（已证） | **即上表 E3 一级读数**（32.9 / 40.2、339@16k） | ★ **ds4 已卸载 ⇒ 需重装 ROCm 10.0 + 引擎 + 专属 GGUF**（§5.5）；补裁 ADR-0010 |

**内存预算（路线 A，Q3_K_XL 档 / 117.2 GiB GTT）**：

| 项 | 32k ctx | 262k ctx | 1M ctx | 口径 |
|---|---:|---:|---:|---|
| 权重 | 44.20 GiB | 44.20 GiB | 44.20 GiB | 文件体积 |
| KV（第三方估 ~4 KB/token FP8） | ≈0.13 GiB | ≈1.0 GiB | ≈4.1 GiB | **估算**，非实测 |
| KV（当前构建 16-bit ⇒ ×2） | ≈0.26 GiB | ≈2.1 GiB | ≈8.2 GiB | **估算**，非实测 |
| prefill/工作缓冲 | ≈2–6 GiB | ≈2–6 GiB | ≈2–6 GiB | 随 `-ub` 变化 |
| **合计** | **≈47–51 GiB** | **≈48–53 GiB** | **≈55–59 GiB** | 余 **58–62 GiB** ⇒ **容量不是瓶颈** |

> ★ 结论：**1M 在容量上完全够**（余量 >55 GiB），真正的未知是**引擎侧**（Vulkan 上 `nemochonk` + 16-bit KV 在 1M 的实现质量），不是内存。
> ★ 若走 `MXFP4_MOE`（53.35 GB）或路线 B（54.49 GiB），把上表权重列 +9~10 GiB，仍余 ~48 GiB。

**启动命令形状**（照上游用法，**未执行**）：

```bash
# 路线 A：llama.cpp（--special 走 tekken 分词；-fit off 关自动适配）
llama-server -hf Xylolabs/NemoChonk-Nano-95B-A7B-Preview-GGUF:Q3_K_XL \
  -ngl 99 -c 32768 -fit off --special --host 127.0.0.1 --port 8080

# 路线 B：DwarfStar（backend 开关按站上 ./ds4 --help 核对；MTP 已内嵌在文件里）
./ds4 --ctx 32768 -m gguf/mistral5-nano-best.gguf --mtp --mtp-timing
```

### 5.4 「llama.cpp **HIP** 能不能跑 Nano」专答（2026-12-21 追加）

**结论：技术上能，但本集群不推荐作为首选；且必须"重建引擎"，不能用现役二进制。**

| 关口 | 判定 | 依据 |
|---|---|---|
| **架构（`nemochonk`）** | ✅ 与后端无关 | llama.cpp 的架构支持是**图/张量层**实现（PR #35028），HIP 与 Vulkan 共用同一份模型代码；差别只在算子覆盖与后端内核 |
| **HIP 后端本质** | ✅ 即 `ggml-cuda` 的 AMD 编译 | llama.cpp 的 HIP = CUDA 后端经 hipify ⇒ **张量类型支持与 CUDA 同源**，不存在「HIP 少了某个模型」这回事 |
| **`MXFP4` 张量（`MXFP4_MOE` 档）** | ⚠ 能跑但**无硬件加速** | FP4 tensor-core 指令是 Blackwell 专属；非 Blackwell（含 gfx1151）走**软件反量化**路径，只拿到「省内存」，拿不到「算得快」。先例：gpt-oss 系列本身就是 MXFP4 权重，在 ROCm 上可跑 ⇒ 类型不是阻塞项 |
| **构建版本** | ❌ 现役两个构建都不合格 | `/opt/llama.cpp`（`master-d521ac52`，**Vulkan**）缺 #35028/#35052；`~/.unsloth/llama.cpp`（**studio HIP** `b13099`）更旧 ⇒ **必须新开一份 `GGML_HIP=ON -DAMDGPU_TARGETS=gfx1151` 平行构建** |
| **ROCm 运行时** | ✅ 已有 | 站上 `/opt/rocm-7.2.4` 与 `/opt/rocm/core-10.0` 并存（[ADR-0010](../../adr/ADR-0010-DwarfStar第二引擎引入立项.md) 双隔离），ds4 已在 gfx1151 上跑通 ROCm ⇒ 运行时不是瓶颈 |
| **gfx1151 的 HIP 历史包袱** | ⚠ 有 | 本集群自有读数：Nemotron 120B **HIP 20.5 vs Vulkan 23.2**（HIP 反而慢 ~12%）；Qwen3.8-Flash-Next 的「长 ctx 塌缩 5.5–6.1」**是 HIP 路径读数**（已作废）⇒ **HIP 在本集群的长上下文表现劣迹更多** |
| **GTT / 大模型适配** | ✅ 中性偏好 | HIP 直接吃 GTT 117 GiB，无 Vulkan 的分片/碎片调参；MoE 可走 `-ot` / `--n-cpu-moe` 分层策略 |

**⇒ 选型含义（三条）**：

1. **HIP 不是"不可行"，是"不划算"**：要它，就得同时付「平行 HIP 构建 + 重建/复验 ROCm 依赖 + gfx1151 长上下文劣迹」三笔代价，换来的只是「不用 Vulkan」。
2. **若坚持 HIP**：量化档**必须**从 `Q3_K_XL`（44.20 GB，k-quant，HIP/Vulkan 内核都成熟）起步；`MXFP4_MOE` 只在**同一次冒烟里**顺带测——它在本硬件上大概率退化成反量化通用 GEMM，**很可能比 Q3_K_XL 更慢**（虽然 KL 更好：0.00243 vs 0.0334）。
3. **若目标是"最快跑起来"**：仍走 §5.3 路线 A（**Vulkan 平行构建**）或路线 B（**DwarfStar/ROCm**，它已有同芯片一级读数）。**HIP 版本排在第三顺位**，只在 Vulkan 冒烟失败时才值得投入。

---

### 5.5 DwarfStar 上游仓库现状 + 本集群「ds4 已卸载」后的真实代价（2026-12-21 增补）

**上游现状（E3 检索，2026-12-19/20 快照）**：

| 项 | 现状 |
|---|---|
| 仓库 | `antirez/ds4`（**C 语言 · MIT** · 2026-05-06 创建） |
| 体量/活跃 | **≈24–24.9k ★** / 2.4k fork / **~954 open issues**；最后提交 **2026-12-19**；约 40 位贡献者 |
| 发布方式 | ★ **没有 GitHub Release、也没有 tag —— 滚动 `main`**（第三方仓库页直书 "No release published"）⇒ 只能 **pin 提交号**，没有"版本号"可引用 |
| 定位纪律 | ★ 官方逐字：**"DwarfStar is not a general GGUF runner"** ⇒ **只能用它的 `download_model.sh` 目标**；llama.cpp 那套 GGUF（Xylolabs 等）**不能喂给它** |
| 模型覆盖 | DeepSeek V4 Flash / PRO · GLM-5.2/5.3 · Qwen3.8-Flash-Next · **Mistral 5 Nano / Flash（2026-12-18 进）** |
| 后端 | **Metal（主）** · **CUDA（DGX Spark 一等公民，且支持多卡——上游唯一覆盖多 GPU 的路径）** · **ROCm（resident MXFP4 + pipeline）** |
| 差异化能力 | SSD streaming + 专家缓存、prefill read-ahead、内嵌 MTP（`--mtp`）；文档自带 Strix Halo ROCm 实测表（即 §6 那些读数） |

**本集群状态（E1，用户 2026-12-21 告知）**：★ **ds4 框架已整体卸载**（注意与 2026-09-29 的「只清量化、留引擎」[专属量化清退](./2026-09-29_DwarfStar专属量化清退方案.md) 不同 —— 现在连引擎也没了）。

⇒ **这直接改变了路线 B 的成本结构**：它不再是"已有引擎、只差权重"，而是**一次完整重装**：

| 重装项 | 具体内容 | 量级 |
|---|---|---|
| ROCm 运行时 | `/opt/rocm/core-10.0`（ADR-0010 双隔离布局）；⚠ 官方签名 key **未随 `packages.gpg` 发布**，装源须 `trusted=yes`（**不可验签**） | 30–57 包 |
| ds4 构建 | 源码 + 上游固有缺陷的 **1 行本地补丁**（`rocm/ds4_rocm_deepseek4_vision.cuh:239` 的 `rsqrtf`）⇒ **每次升级都要重打** | 一次构建 + 补丁 |
| 权重 | **`mistral5-nano-best` 54.49 GiB**（**专属格式，不能用 llama.cpp GGUF**） | 54.49 GiB |
| 裁决 | [ADR-0010](../../adr/ADR-0010-DwarfStar第二引擎引入立项.md) v1.3 = 「引擎保留 / 专属量化清退」⇒ 重启须**补裁**，且要写清"为何为了一个模型重装第二引擎" | 流程 |

**⇒ 判定修订**：路线 B 由「备选」降级为「**需重新投入的备选**」。

1. **首选仍是 §5.3 路线 A（llama.cpp Vulkan 平行构建）** —— 不碰 ROCm 依赖、不与 ADR-0010 纠缠。
2. **只有两个条件同时成立**才值得重装 ds4：① Vulkan 上 `nemochonk` 冒烟**失败或不可用**；② Nano 确有业务价值（能力档 35.7 vs Qwen 28.2 的差距能换来实际收益）。
3. 重装后**先复验两件事**：ds4 的 `--mtp` 在 gfx1151 上的接受率、以及 131k ctx 分配是否仍成立（2026-12-18 的数据来自上游自测，非本集群）。

### 5.6 结论：ds4 值不值得重新引入 —— 按现役三轴逐项核增量（2026-12-21）

**现役三轴（E1）**：DS V4.1-Flash-1214 → **StrixFold** A+B pair（1M · 4 lanes · code 79.9 / prose 43.1 · prefill ~1,172）；Qwen3.8-Flash-Next → **halogen**（decode 58.16/54.25 · prefill ~1,990 · 1M/4 slots）；GLM-5.3-Flash → **llama.cpp RPC**（MTP 19.4 · 1M）。

| 轴 | 现役读数（E1） | ds4 同轴最好读数（E3） | 增量 |
|---|---|---|---|
| DeepSeek V4 | StrixFold **79.9（code）/ 43.1（prose）** | PR #1036 双机 **16.6**（100GbE，未合） | ★ **负**（现役约 2.6–4.8×） |
| GLM-5.3-Flash | llama.cpp RPC **19.4**（MTP，1M） | PR #1011 单机 **11.9** | ★ **负**（现役 1.6×） |
| Qwen3.8-Flash-Next | halogen **58.16 / 54.25** | 无公开读数（且须重下专属 GGUF） | **0 或负** |
| **Mistral 5 Nano** | **无承载** | **32.9 / MTP 40.2 · prefill 339@16k** | ★ **唯一正增量**，但 llama.cpp Vulkan 能以更低成本覆盖 |

**非性能维度（四问四答）**：

| 维度 | 判断 | 说明 |
|---|---|---|
| 供应链独立性 | 有价值但非必需 | ds4 开源可审；但要让 Qwen 走它就得重下 ~94 GB GGUF，且历史同盘只有 **27.55 t/s** 档 ⇒ **用约一半吞吐买可审性**，而 llama.cpp 本身就能给这个可审性 |
| >128 GiB 流式能力 | ★ **唯一不可替代项** | Mistral 5 Flash 133–226 GiB、DS V4 PRO 这类只有 ds4 有量产流式证据 —— **但我们当前没有这种需求** |
| 多机轴 | **无增量** | ds4 的 ROCm PP **冻结**（#1141 SIGSEGV），只有 CUDA 多卡；本集群全 AMD，且多机轴已由 StrixFold 占据 |
| 运维面 | **纯成本** | 新增第 4 后端须并入 `cluster.py`（ADR-0004 唯一管理面）+ `infer-unload` 白名单 + 端口登记；且上游**无 release/tag**，只能每日 pin 提交号 |

**判定：不引入（维持「已卸载」状态）。** 三条依据：

1. **对现役三轴的性能增量全为负** —— ds4 的历史读数（16.6 / 11.9）都低于现役（79.9 / 19.4），换过去是**倒退**。
2. **唯一正增量（Mistral 5 Nano）有更便宜的路径** —— llama.cpp Vulkan 平行构建；走 ds4 还要付「重装 ROCm 10.0（key 不可验签）+ 每次升级重打 1 行补丁 + 54.49 GiB 专属权重 + 补裁 ADR」。
3. **唯一不可替代的能力（>128 GiB SSD 流式）当前无业务需求** —— 为"用不到的能力"装一套不可验签的 ROCm 栈不划算。

**重开条件（写死，避免反复讨论）** —— 三条**任一**成立才重新立项：

| # | 触发条件 | 为什么它成立时才值得 |
|---|---|---|
| A | 要跑 **>128 GiB 的 MoE**（Mistral 5 Flash / DS V4 PRO 级），且接受流式吞吐 | 这是 ds4 唯一别人给不了的能力 |
| B | **Vulkan llama.cpp 跑 `nemochonk` 失败**，且 Mistral 5 Nano 被判定有业务价值 | 那时 ds4 是唯一有同芯片读数的退路 |
| C | 上游**修好 ROCm 多机（PP/TP）**并合入 | 只有那时它才可能碰 StrixFold 的多机轴 |

> ★ 一句话：**ds4 对本集群的增量贡献 ≈ 0；它不是"缺的引擎"，而是"给没有的需求准备的引擎"**。当前该投入的是 llama.cpp 平行构建（覆盖 Mistral 5），而不是第四个引擎。

> ★★ **2026-12-21 续**：本节结论**仍成立**（ds4 不重装），但"该投入什么"要改 —— 优先级变为 **Crucible（§5.8）> llama.cpp 平行构建 > ds4**。Crucible 在**不碰系统 ROCm**、**有 tag/预编译包**、**五族全支持且实测更快**这三点上全面优于 ds4，ds4 剩下的唯一独占项仍是 ">128 GiB SSD 流式"。

### 5.7 下载方案（沿用本仓既有 `lm-download@` 通道，2026-12-21）

**先分清一件事**：与 halogen 的 62–63 GiB **单文件**不同，Nano 的 GGUF **分片都 <50 GB**（`Q3_K_XL` 2 片、`MXFP4_MOE` 2 片）⇒ **不会撞 HF「>50 GB 常规 HTTP 上限」**。所以这里走 aria2c 是**为了速度**，不是为了绕限制。

| 通道 | 可行性 | 判定 |
|---|---|---|
| **hf-mirror + `lm-download@`**（aria2c `-c -x16 -s16` 分段 Range，净 46–52 MB/s） | ✅ | ★ **采用**（与 halogen / ds4-glm53-q4 同一闸门） |
| `hf download` / huggingface_hub（`HF_ENDPOINT=hf-mirror`） | ⚠ 可行但慢（单流 ~4.5 MB/s），且 Xet 仓库在镜像**无端点** | 仅兜底 |
| 容器内置 `HALOGEN_DOWNLOAD` | ❌ | 那是 halogen 的机制，不适用 |
| ds4 `download_model.sh` | ❌ | 专属格式，且已卸载（§5.5） |
| 浏览器 / IDM 手动 | ❌ | 无 size/sha 校验 |

**步骤（四步，全部在站上）**：

```bash
# ① 先取清单 —— ★ 不要凭猜文件名
curl -s "https://hf-mirror.com/api/models/Xylolabs/NemoChonk-Nano-95B-A7B-Preview-GGUF?blobs=true" \
 | python3 -c 'import json,sys;d=json.load(sys.stdin);[print(s["rfilename"], (s.get("lfs") or {}).get("size","-"), ((s.get("lfs") or {}).get("oid") or "-")[:12]) for s in d.get("siblings",[])]'

# ② 既有闸门：三变量任务定义（每个分片一次）
sudo tee /etc/lm-download/tasks/mistral5-nano-q3kxl-s1.env >/dev/null <<'EOF'
DL_URL=https://hf-mirror.com/Xylolabs/NemoChonk-Nano-95B-A7B-Preview-GGUF/resolve/main/Q3_K_XL/<①里的真名>-00001-of-00002.gguf
DL_DIR=/data/models/gguf/Xylolabs/NemoChonk-Nano-95B-A7B-Preview-GGUF/Q3_K_XL
DL_OUT=NemoChonk-Nano-95B-A7B-Preview-Q3_K_XL-00001-of-00002.gguf
EOF
sudo systemctl start lm-download@mistral5-nano-q3kxl-s1
journalctl -u lm-download@mistral5-nano-q3kxl-s1 -f     # 看进度；完成后再起 s2

# ③ 落盘路径对齐既有约定
#    /data/models/gguf/<org>/<repo>/<QUANT>/     ← 与 Qwen3.8-Flash-Next 的 UD-IQ4_XS 同级

# ④ 三道校验
stat -c%s <file>          # 必须等于 ① 的字节数
sha256sum <file>          # 必须等于 ① 的 lfs.oid
# 再用 llama-server 加载一次看 n_tensors / expert 数是否与模型卡一致（加载期最后一道）
```

**体积与时间（@48 MB/s）**：

| 档 | 体积 | 盘需求 | 预计耗时 | 建议 |
|---|---:|---:|---:|---|
| `Q3_K_XL`（2 片） | **44.20 GB** | 44.2 GB | **≈16 分钟** | ★ **先只下这个** |
| `MXFP4_MOE`（2 片） | 53.35 GB | 53.4 GB | ≈19 分钟 | 等 Vulkan 冒烟证明 MXFP4 内核可用再下 |
| 官方 safetensors | 63.3 GB（4 片） | 63.3 GB | ≈22 分钟 | ⚠ **只在采用 Crucible 时才下**（§5.8.3 的 Nano 原生 checkpoint，pin `9cd610c3`）；llama.cpp 路线不用 |
| `IQ2_*` 档 | 28–32 GB | — | — | ❌ **不要下**（§5.2：压专家不提速只掉质） |

**四条纪律**：

1. **下载不占 GTT ⇒ 不必停 halogen**；但**加载必须停**（同站互斥），两者别混为一谈。
2. 落盘建议 **A 站**（余量最大，2026-12-15 口径约 1.1 T）；**开下前先 `df -h /data` 复核**，本仓盘位数字会变动。
3. [ADR-0004](../../adr/ADR-0004-统一管理入口为唯一管理面.md) D1：`lm-download@` **不是** `cluster.py` 子命令 ⇒ 要纳入唯一入口需**薄封装**（`models fetch <repo>`），属**待裁**项，本轮**不做**，仍用既有闸门。
4. 若 ① 显示该仓库为 **Xet 后端**（`resolve` 302 到 `cas-bridge.xethub.hf.co` 且需 token）⇒ aria2c 会 403；此时退回 ② 的 `hf download` 兜底（慢但能成），并在记录里写明。

### 5.8 ★★ 更正：Crucible（`jaedync/crucible-strix-halo`）可行性 = **可行，且当前最优候选**（2026-12-21 修订）

> ★ **本文 v1.6 曾把「Crucible」误判为 Grimvane 那个 CUDA-only 的 Python 引擎 —— 那是错的**（纠错保留在 §5.8.4）。社区所指是 **`jaedync/crucible-strix-halo`**：专为 **gfx1151** 写的 **C++20/HIP + Rust** 引擎。以下为更正后的结论。

#### 5.8.1 它是什么（E3：GitHub API + 上游 README/docs）

| 项 | 值 |
|---|---|
| 仓库 | `jaedync/crucible-strix-halo`（**Apache-2.0**；C++20 HIP 插件 + Rust server） |
| 体量/活跃 | **159 ★ / 21 fork / 11 open issues**；创建 2026-10-15；**2026-12-21 发 v0.51.4**（**有 tag、有预编译包**，与 ds4 的滚动 main 相反） |
| 安装 | 源码 `./crucible setup`（系统 ROCm 10.2，≈20 min）**或预编译包**（120.7 MB，SHA-256 校验；**私有 ROCm 10.2 由 setup 从 `stable.repo.amd.com` 取 134 MB**，C 该仓 ~13–104 B/s 需投递） |
| 服务面 | **OpenAI Chat/Responses + Anthropic Messages**、vision、`--lora`、`--ablate`、最多 **16 streams** |
| KV | **统一动态 GPU KV 池**（前缀共享、LIFO 暂停/恢复、**SSD spill**）+ `/v1/crucible/kv-pool` |
| 投机 | **精确投机解码**（MTP / DSpark / DFlash2，由目标模型验证）；Nano 默认 **MTP-5 贪心 / MTP-3 采样**；`--lookup 7` 后缀查找 |
| 硬件前提 | Ryzen AI Max+ 395（8060S / gfx1151）、96 或 128 GB、Linux GLIBC ≥2.36、两个内核参数开 UMA |

#### 5.8.2 上游实测 sweep（E3，v0.50.0 / 2026-12-19）对照本集群 E1

| 模型 | Crucible 单流（贪心/采样） | Crucible 16K prefill | Crucible 并发聚合 | 本集群现役（E1） | 谁赢 |
|---|---:|---:|---:|---|---|
| **NemoChonk Nano 4.41 bpw** | **78.2 / 76.5** | **2,515** | 194.3（8 流） | 无承载（ds4 口径 32.9/40.2、339@16k） | **Crucible**（vs ds4 ≈**2.4× / 7.4×**） |
| Qwen3.8-Flash-Next 4.05 bpw | **81.3 / 77.4** | **2,193** | **176.1**（8 流） | halogen **58.16 / 54.25**、prefill ~1,990、4 slots ~95 | **Crucible**（decode **+40%**、并发 **+85%**） |
| Qwen4-35B 4.08 bpw | 125.2 / 116.7 | 4,052 | **501.5**（16 流） | halogen **189.6**、8 并发 371.7 | 单流**本集群更快**；聚合 Crucible 更高 |
| GLM-5.3-Flash 91 GB | **28.7 / 26.7** | **687** | 48.0（4 流） | llama RPC（**2–3 机**）**19.4**、prefill 130@32k | **Crucible 单机胜**（decode **+48%**、prefill **5.3×**，且释放 A/B） |
| DeepSeek-V4.1-Flash 1.60 bpw | 31.6 / 25.4 | 1,105 | 42.2（8 流） | **StrixFold 双机 79.9 / 43.1**、prefill ~1,172 | **本集群仍胜**（双机 2.5×）；Crucible 单机 1M + NVMe spill 可作备份档 |

#### 5.8.3 Nano 在本集群的可行性关卡

| 关卡 | 判定 | 依据 |
|---|---|---|
| 硬件/内核 | ⚠ **待改内核参数** | 同款 395 + gfx1151；但 **C 站实测 `mem_info_gtt_total=125,829,120,000 B`（117.2 GiB）< 上游 `setup` 门槛 130 GB** ⇒ 须改 `amdgpu.gttsize=126976` / `ttm.pages_limit=32505856` + 重启（或降级 3.05 包） |
| OS | ✅ | 需 GLIBC ≥2.36（C 实测 **2.39**） |
| ROCm | ⚠ 需投递 | 预编译包**不带**运行时：`setup` 从 `stable.repo.amd.com` 取 **134 MB** 私有 ROCm 10.2；C 实测该仓 **13–104 B/s** ⇒ 需代下投递；系统 **7.2.4 + core-10.0 两树**保持不动 |
| 权重 | ⚠ 通道待补 | pin `revision 9cd610c3`；4 分片 ≈**63.3 GB**，分片均 <50 GB；但 **C 无 `lm-download@`/aria2c/hf** ⇒ 需补装 unit+aria2c 或由 B 站中转 |
| 内存 | ✅ | 载入期打包成 **4.41 bpw**（保留 MXFP4 码 + Q4/Q5/Q6 dense）+ vision tower **3.34 GB**（RAM 紧张时**自动关视觉**） |
| 上下文 | ✅ | `--ctx` 按 `1,048,576 / streams` 均分（如 4×262,144、8×131,072）；KV 池可 **SSD spill** |
| 服务面 | ⚠ 需加固 | 默认只绑 `127.0.0.1`、**无 TLS/无 key**；对外绑定必须先加 key（其 SECURITY.md 同此要求） |
| 许可 | ✅ | 引擎 Apache-2.0；权重 Mistral 5 Open-Weight（自用不触发 §4 的 MaaS/10 亿美元条款） |

#### 5.8.4 口径纠错（保留，防再踩）

「Crucible」至少四个同名物：**① `jaedync/crucible-strix-halo` = 本节这个，gfx1151 专用**；② **Grimvane 的 Crucible**（from-scratch Python、CuPy/CUDA，**只支持 Llama/Phi/Gemma dense**、量化仅 F16/Q8_0/Q4_K_M/Q4_0、射程 ≤30B ⇒ **跑不了 Nano**）；③ `crucible-eval`（评测工具）；④ ai-crucible.com（比价平台）。**判引擎能不能跑某模型，只能按仓库判、不能按同名产品页判** —— 这是本轮的实际教训。

#### 5.8.5 修订判定与建议动作

**判定**：Nano 在 Crucible 上**可行**，且是当前**最优承载**（是否值得上 Nano 另论，见 §7）。而对**整个集群**，Crucible 的价值远大于 Nano 本身 —— 它在 **GLM-5.3（单机替 2–3 机 RPC）** 与 **Qwen3.8-Flash-Next（halogen 之上 +40% decode / +85% 并发）** 两条主力轴上都有上游实测优势。

| # | 动作 | 判据 | 备注 |
|---|---|---|---|
| C1 | 影子装**预编译包**（私有 ROCm 10.2 需代下投递，**不动系统 ROCm 两树**） | `./crucible models` 能列出五族；`ldd --version` ≥2.36（C 已确认 2.39） | 单站；驻留前须停 halogen + 停 gdm（互斥）；GTT 需先达 ≥130 GB |
| C2 | 下 Nano **原生 checkpoint**（pin `9cd610c3`，≈63.3 GB / 4 片） | 走 §5.7 的 `lm-download@`；★ **不必下 Q3_K_XL GGUF**（那条只对 llama.cpp 有效） | 4 片均 <50 GB，不撞 HF 上限 |
| C3 | 复测三件事：16K prefill、MTP-5 接受率、`--lookup 7` 增益 | 对照 2,515 / 78.2 / 155.9（**必须同 prompt set 口径**） | ≈30 分钟 |
| C4 | C3 达标后，**先在 GLM-5.3 上做替换试验**（收益最大：单机替双机） | decode ≥25、prefill ≥600@16K | 新增第 4 后端 ⇒ 须改 ADR-0004 管理面 |
| C5 | Qwen3.8 侧做**影子 A/B**（halogen vs Crucible 4.05 bpw） | decode ≥70、8 流聚合 ≥150 | 与 `O-137`（halogen 闭源）联动评估 |

**风险（新增，必须写进决策）**：① **bus factor** —— 159 ★、单作者主导、11 open issues，且自述 *"research software for one GPU architecture"*；② **迭代极快**（v0.50 → v0.51.4 仅 2 天）⇒ **必须 pin tag**，不跟 main；③ **所有数字是上游自测**，prompt set / 功耗档与本站不同，**必须同口径复测**后才可引用；④ 默认无鉴权绑定，接入前须加固。

> ► **落地路径已另立方案**：[C 站 Crucible 迁移方案](../2026-12-21_C站Crucible迁移方案.md)（P0 裁决 → P1 体检 → P2 安装 → P3 下载 → P4 影子 → P5 质量 → P6 性能 → P7 切换/回滚）。本节只保留**结论与证据**，不重复执行步骤。► **立项裁定（草稿）**：[ADR-0020](../../adr/ADR-0020-Crucible引擎引入与C站Qwen3.8替换.md)（proposed，待裁）。

### 5.9 Crucible 跑 GLM-5.3-Flash / Qwen3.8-Flash-Next：量化档、吞吐、质量损失（2026-12-21）

#### 5.9.1 两个模型的可用量化档（E3：上游 README / QUICKSTART / GLM5.md）

| 模型 | 档位 | 盘上体积 | 上游定位 | 吞吐（v0.50.0 实测） |
|---|---|---:|---|---|
| **Qwen3.8-Flash-Next** | `3.05bpw_h5_ng5` | ≈85 GB（盘 90） | **更快、质量更低**；96 GB 机可用（2×262,144） | **未公布**（仅称 faster） |
| | **`4.05bpw_h6_ng6`（默认）** | ≈107 GB（盘 110） | **高质量档**（Quickstart 默认） | **81.31 / 77.44**（C=1）· **176.11 / 164.85**（C=8）· prefill **2,193@16K** |
| | `4.18bpw_h6_ng8` | ≈122 GB（盘 125） | 「**质量同 4.05、更慢**」（ng8 更宽） | 未公布 |
| **GLM-5.3-Flash** | `sc_2.32bpw`（sweep 用档） | **≈91 GB** | 最激进档 | **28.72 / 26.72**（C=1）· **48.00 / 43.92**（C=4）· prefill **687@16K** |
| | **`sc_2.60bpw`（文档示例档）** | **101.437 GiB**（下载 108.92 GB） | 文档默认示例；`4×256K` 或 `2×524K`（**每 256K 槽 ≈1.76 GiB**），可 `1×1M` | 早期 `v0.44.x` 口径 C=1 AR ≈14.5 / 4 流 MTP3 ≈41.7（**版本不同，不可与上格直比**） |

#### 5.9.2 「性能损失」要分两层看（关键结论）

| 层 | 是否有损失 | 证据 |
|---|---|---|
| **引擎层（Crucible 自身）** | ★ **无损失** | 上游每个优化都带 **`0.0000` nats KLD / bit-exact / `CRUCIBLE_EXACT=1` 100%** 门禁（Nano 12,582,912 FP32 logits 逐位一致；GLM 147–159 个 kernel `SCRATCH=VSPILL=SSPILL=0`，默认 prefill `KL ≤1.49e-6`）⇒ **速度差不等于质量差**，这跟我们用 halogen（闭源）时无法自证是本质区别 |
| **量化层（EXL3 档位）** | ⚠ **有，且档位越低越大** | 见 §5.9.3 的 KLD / top-1 表 |

#### 5.9.3 量化质量证据（E3，**来源不同、口径不同，只可在同列内比较**）

| 模型/档 | 质量指标 | 备注 |
|---|---|---|
| Qwen3.8-Flash-Next EXL3 **SC 3.18 bpw** | **KLD 0.0138**、GPQA-D 91.4%、ERQA 68.0%、SWE-mini 76% | turboderp 卡（经 HF//RADAR 转述） |
| Qwen3.8-Flash-Next EXL3 **SC 3.68 bpw** | **KLD 0.0087**、GPQA-D 91.9%、ERQA 66.8%、SWE-mini 74% | 同上；★ bpw 标签与 Crucible 的 3.05/4.05/4.18 **不完全对应** |
| GLM-5.3-Flash EXL3 **≈3.05 bpw**（他仓） | top-1 ≈**93.05%**、**KLD ≈0.050** | 第三方「由已发布 3.0bpw 结果估算」，非实测 |
| GLM-5.3-Flash EXL3 **2.05 bpw**（他仓 Spark 档） | top-1 **0.80842**（base 2.05 = 0.78902） | Friendli 卡的 top-1 一致率 |
| **本仓对照**：GLM cafonez GGUF **3 bpw 档** | **KLD 0.146 / top-1 87.3%** | E2，见 [cafonez 调研](./2026-12-15_cafonez-GLM-5.3-Flash-Strix-128GB单机部署可行性调研.md) |

> ★ **必须说清的差值**：我们现役两条主力都**比 Crucible 默认档更"重"** —— GLM 现役是 **157 GB**（≈3.9 bpw 级，llama RPC 双机）vs Crucible **91–101 GB（2.32/2.60 bpw）**；Qwen3.8 现役 halogen `.hgn` 是 **5.53 bpw**（E2）vs Crucible **4.05 bpw**。⇒ **换 Crucible 拿速度，一定要接受一段质量下降**，且这段下降**只能靠本集群同 prompt 复测来定价**，不能靠上表跨来源拼接。

#### 5.9.4 选型建议

| 场景 | 建议档 | 理由 |
|---|---|---|
| **Qwen3.8 影子 A/B** | **4.05bpw（默认）** | 唯一有完整吞吐实测的档；`3.05` 快但质量明显低；`4.18` **同质量更慢更占盘 ⇒ 无意义** |
| **GLM 替换试验** | **2.60bpw（101.4 GiB）** | 128 GB 放得下（`4×256K`，每槽 1.76 GiB）；`2.32` 的 91 GB 只省 10 GiB，却更激进地压专家 |
| 质量红线 | 复测 **中文长文复读** + 与现役同 prompt 的 top-1 一致率 | 本仓在低比特中文复读上踩过坑（RCO-152E） |
| 不达标时的退路 | GLM 保留 llama RPC **157 GB** 档；Qwen3.8 保留 halogen 5.53 bpw | 速度换质量不划算时不要硬换 |



> ★ **本节为更正后结论**。v1.6 曾据 Grimvane 的同名产品页判「不可行」，那是**认错了仓库**；该误判的完整内容已压缩进 §5.8.4 作为口径纠错，不再保留原表。

---





---


## 6. 吞吐预期（E3 外部 vs E1 本集群，**不可严格横比**）

| 口径 | Nano（DwarfStar/ROCm） | Nano（**Crucible v0.50**） | Qwen3.8-Flash-Next（halogen） | 结论 |
|---|---:|---:|---:|---|
| decode（贪心/短） | 32.9 | **78.2** | **58.16**（长 54.25） | ★ 换引擎后**结论反转**：Crucible 下 Nano 反超 Qwen **+34%** |
| decode + 投机 | 40.2（MTP） | 76.5（MTP-5 采样） | ~55–59（内置 MTP） | 同上，Nano 仍领先 |
| prefill | 339 @16K | **2,515 @16K** | ~1,990 @4.1k | ★ Nano 的差距是**引擎差**（7.4×），不是模型差 |
| 并发聚合 | 未公布 | **194.3**（8 流） | ~95（4 slots） | Crucible ≈ **2×** |
| 权重常驻 | 54.49 GiB | 盘 63.3 GB → 载入期打包 **4.41 bpw** | 62.11 GiB（+47.68 GiB ngram 分页） | 量级相当 |

> ★ **这张表在 2026-12-21 被实质改写**：原版只有 DwarfStar 口径（Nano 全面落后 Qwen），补上 Crucible 后「Nano vs Qwen」在**单流 decode 与并发**上反转。**变的是引擎，不是模型** —— 这正说明本主题的瓶颈一直在引擎侧。

**三条必须写明的口径差异**（否则这张表会被误用）：

1. **引擎不同**：Nano 是 DwarfStar 单机 ROCm，Qwen 是 halogen 专用内核容器 —— 属「引擎 + 模型」联合对比，不是纯模型对比。
2. **prompt set 不同**：Nano 读数是其项目**自有 Redis 代码短样本单次运行**；Qwen 是本集群随机 prompt / `max_tokens=128` 的 API 口径。
3. **MTP 收益随负载形状剧烈变化**：同一 draft head，chat/散文上 **净负**（38.6→38.2）、重复 JSON 上 **近乎翻倍**（67.0→108.2）、高 reasoning 档接受率可达 **71–72%** ⇒ 只有「同任务同 harness」的 MTP 数字才有意义。

★ 参考锚：**同硅片不同模型**更能说明问题 —— 双 3060 机主实测 Nano（6.7B 激活）40–45 t/s，而 **Qwen4-35B-A3B（3B 激活）150 t/s**（E3）；本集群 Qwen4-35B-A3B 实测 **189.6 t/s**（E1）⇒ **激活参数决定速度上限，能力决定够不够用**。

---

## 7. 判定表

| 你的问题 | 选谁 | 理由 |
|---|---|---|
| 「同样 128 GB 单站，谁更聪明」 | **Mistral 5 Nano** | AA v5.0.2 **35.7 vs 28.2**，7/10 子项领先（口径见 §3） |
| 「本集群要吞吐/长上下文/agent 会话」 | **Qwen3.8-Flash-Next（现状不动）** | decode 1.4–1.8×、prefill 5–6×、1M 已实测；Nano 1M 未实测 |
| 「要可审计、可脱离闭源容器」 | **Mistral 5 Nano** | 权重 safetensors 开放 + llama.cpp/DwarfStar 可审；Qwen 生产是私有 `.hgn` |
| 「事实知识 / 检索问答」 | **Qwen3.8-Flash-Next** | Nano Omniscience 准确率 19.7 < 23.5 |
| 「极致便宜量大」 | **Qwen4-35B-A3B**（本集群已有） | 189.6 t/s / 8 并发 371.7，能力档 24.7 仍高于多数小模型 |
| 「400B 级的开源对手」 | **Mistral 5 Flash** | 单站不可行（SSD streaming 6.17 t/s），需 4×H200/2×B200 级硬件 |

**一句话**：**Nano 赢在「能力/重量/合规」，Qwen 赢在「本集群吞吐/长上下文成熟度」**；两者不是替代关系，而是**同一台 128 GB 机器上的两种取舍**。

---

## 8. 建议动作（全部为**不改生产**的影子验证；未执行）

前置纪律：本仓禁止同站叠加加载；halogen 容器名/端口与 llama.cpp 互斥；任何引擎升级先做**影子 A/B**（参照 [2026-12-11 回归主线记录](../2026-12-11_GLM-5.3-Flash-mainline引擎回归主线.md) 的做法）。

| # | 动作 | 判据 | 代价 |
|---|---|---|---|
| A1 | **平行构建**（如 `/opt/llama.cpp-nemochonk`）含 **PR #35028 + #35052** 的提交（`nemochonk` + 内嵌 MTP），**不覆盖现役 `/opt/llama.cpp`**（GLM 生产 RPC 在用）；先 `--help`/加载冒烟 | `llama-server -hf Xylolabs/…:Q3_K_XL -fit off --special` 能起、能出 token；现役 GLM 不受影响 | 一次构建 + 一次影子加载 |
| A2 | 量化档：**基线 `Q3_K_XL`（44.20 GB，KL 0.0334 / top-1 92.75%）**；同时冒烟 **`MXFP4_MOE`（53.35 GB，KL 0.00243 / 98.04%）**，能跑则覆盖基线 | **不要**用 `IQ2_*`（KL ≥0.35、top-1 ≤77%）；理由见 §5.2「专家只占 0.87 GiB/token」 | 两次下载（44 GB + 53 GB） |
| A3 | 固定 prompt 正确性冒烟：中文长文 + 复读检查 + 工具调用 | 无中文复读、工具参数可解析（低比特中文复读是本仓踩过的坑，见 RCO-152E） | 半小时 |
| A4 | 吞吐复测 @8k / 32k：decode、prefill、MTP 接受率 | 与 halogen **58/54 + ~1,990 prefill** 对照；记录引擎版本 + prompt set | 半小时 |
| A5 | 只读证据落 `/data/backup`；**验证通过再**考虑立 ADR（新增引擎/模型条目 + `inventory` 登记） | 未通过 ⇒ 维持「候选」不动 inventory | 按流程 |

**若 A1 在 gfx1151 上失败**（Vulkan/RDNA 未验证，属已知风险）：退路 = 用 **DwarfStar（MIT，已有 Strix Halo ROCm 读数）** 复核，但那要触碰 [ADR-0010](../../adr/ADR-0010-DwarfStar第二引擎引入立项.md) 的「观察保留」状态 ⇒ **须先裁 ADR，不要在影子阶段默认引入第二引擎**。

---

## 9. 风险与未实测清单

| # | 项 | 等级 | 说明 |
|---|---|---|---|
| R1 | **Preview 权重会变** | 高 | Mistral 明说后续改进；GGUF 可能需重下 ⇒ 不能当生产 pin |
| R2 | **gfx1151 上 llama.cpp `nemochonk` 未验证** | 高 | 12-18 社区口径「nothing runs RDNA yet」；Vulkan 侧虽有 mxfp4 反量化路径的侧证，但 **MoE 专家路径 + gfx1151** 组合**未核**；且 `MXFP4_MOE` 在非 CUDA 后端可能退化为反量化通用 GEMM |
| R3 | **1M 上下文可用性未实测** | 中 | 当前构建 KV 16-bit（原生 8-bit），Strix Halo 能开多大无公开数据 |
| R4 | **量化敌对 + 中文风险** | 中 | 专家平方非线性放大 up 矩阵误差；低比特中文长文复读需实测 |
| R5 | **AA 分数为厂商引用** | 中 | Nano 用 Max 档、Qwen 档位未标注；agent 编码一项 AA 未给 Qwen 打分 |
| R6 | **许可边界** | 低 | 自用不触发；**对外提供 API/MaaS 需商业授权**；>10 亿美元营收集团需单独授权 |
| R7 | **Qwen 许可口径存疑** | 低 | Qwen Community License 1.0（第三方转述）vs HF 字段 apache-2.0 ⇒ 未核 |
| R8 | Flash 档不可用 | — | 133.75–226.32 GiB，单站只能 SSD streaming（6.17 t/s） |

---

## 10. 来源

**E2 官方面**
- Qwen 官方博客《Qwen3.8-Flash-Next: A New Architecture, Towards Ultimate Cost-Efficiency》（2026-08-26）— https://qwen.ai/blog?id=qwen3.8-flash-next
- Mistral 5 Nano 模型卡（HF `mistralai/NemoChonk-Nano-95B-A7B-Preview`）— 经 Xylolabs 镜像转述 https://modelzoo.xylolabs.com/m/nemochonk-nano-95b-a7b-preview-gguf/
- 官方参考栈 = Mistral vLLM fork `mistral/Mistral5-NemoChonk-Preview`

**E3 第三方**
- Mervin Praison《Mistral 5 Flash and Nano: 1M Context and an Open-Weights Preview》（2026-12-17）— https://mer.vin/news/mistral-5-flash-nano-open-weights-1m-context-pricing-benchmarks/
- Darius《Mistral 5 Nano/Flash previews: 95B and 422B, Flash 40.4 on AA Index》（2026-12-18）— https://www.darius.wiki/en/daily/2026-12-18/mistral-5-nano-flash
- Thomas Wilde Tech《Mistral 5 Nano (NemoChonk) first numbers》（2026-12-18，含各机 decode/prefill 与 expert cache/MTP 结论）— https://thomaswildetech.com/software-development/ai-agents/hardware-comparison/nemochonk-nano-95b/
- Pasquale Pillitteri《Mistral 5 Nano e Flash in locale…》（2026-12-19，**DwarfStar 在 Strix Halo 的 32.9/40.2 t/s、prefill 339**）— https://pasqualepillitteri.it/news/44343/mistral-5-nano-flash-locale-gguf-dwarfstar
- Apidog《Run Mistral 5 Nano Locally》（llama.cpp **PR #35028 于 12-17 合入、#35052 MTP 于 12-18 合入**）— https://apidog.com/blog/run-mistral-5-nano-locally/
- Neural Brew（许可 §2/§3a/§3b 原文转述）— https://neuralbrew.ai/en/articles/2026/12/mistral-5-nano-flash-nemochonks-api-pricing-billion-dollar-license/
- 阿里云开发者社区（Qwen Community License 1.0 口径）— https://developer.aliyun.com/article/1779272

**E3 引擎侧（2026-12-21 补充）**
- DwarfStar 官方《Mistral 5 conversion notes》`docs/MISTRAL5.md`（**专家量化取舍、Strix Halo ROCm 的 decode 32.9/40.2 与 prefill 339@16k、131,072 ctx 分配、`--mtp`**）— https://github.com/antirez/ds4/blob/main/docs/MISTRAL5.md
- DwarfStar 官方 `docs/MODELS.md`（**「不是通用 GGUF runner」：只能用项目指定的下载目标**；MXFP4 在 Metal/CUDA/ROCm 的支持口径）— https://github.com/antirez/ds4/blob/main/docs/MODELS.md
- oflight《Mistral 5 Nano/Flash Requirements》（2026-12-18，**KV ≈4 KB/token 的 FP8 估算**，自标 estimate）— https://www.oflight.co.jp/en/columns/mistral-5-nano-flash-requirements-vram-2026
- chonk.cpp（@V3sr，llama.cpp 的 CUDA/Vulkan 专家缓存扩展，RTX 3090 上 108.2 t/s）— https://www.eloviral.com.br/post/chonk-cpp-roda-modelo-de-95-bilhoes-de-parametros-a-108-tokens-s-na-rtx-3090-mxuo7sxy
- llama-cpp-pydist（**Vulkan 等后端已有 mxfp4 反量化路径**的侧证）— https://pypi.org/project/llama-cpp-pydist/
- `antirez/ds4` 仓库页（24k ★ / 2.4k fork / 954 open issues / 最后更新 2026-12-19）— https://theinfinity.dev/tools/ds4
- Rising 仓库页（**"No release published"**、创建 2026-05-06、MIT、Metal/CUDA/ROCm）— https://rising.dev/gh/antirez/ds4/
- InsiderLLM《Every SSD-Streaming MoE Engine》（ds4 ≈19.7k ★ / 40 contributors / 2026-07-28 快照，横向对照用）— https://insiderllm.com/pdfs/ssd-streaming-moe-engines.pdf

**E3 Crucible（2026-12-21 更正后的一手来源）**
- 仓库元数据：`jaedync/crucible-strix-halo`（Apache-2.0、159 ★ / 21 fork / 11 open issues、创建 2026-10-15、最后 push 2026-12-21）— https://api.github.com/repos/jaedync/crucible-strix-halo
- 最新 release **v0.51.4**（2026-12-21；资产 `crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz`）— https://github.com/jaedync/crucible-strix-halo/releases/latest
- README（**五族 sweep 表**：Nano 78.2/76.5、2,515@16K、194.3@8 流；Qwen3.8 81.3/2,193；GLM 28.7/687；DS 31.6/1,105）— https://github.com/jaedync/crucible-strix-halo
- `docs/NEMOCHONK_DESIGN.md`（**pin `9cd610c3`、4.41 bpw 打包、vision 3.34 GB、MTP-5/3、`--lookup 7`、`--ctx` 均分 1,048,576**）— https://github.com/jaedync/crucible-strix-halo/blob/main/docs/NEMOCHONK_DESIGN.md
- 对照（**同名误判来源，仅作纠错留档**）：Grimvane 的 Crucible — https://crucible.grimvane.ai/

**E1 仓内真值**
- [三机推理集群使用手册](../三机推理集群使用手册.md) §3.5（Qwen3.8-Flash-Next decode 58.16/54.25、prefill ~1,988–1,998；Qwen4-35B-A3B 189.6）
- [inventory/models.yaml](../../inventory/models.yaml) `qwen3.8-flash-next` / `qwen3.8-flash-next-1m`（`.hgn` 体积、1M env、同镜像换 checkpoint 1.48×/1.51×）
- [C站双halogen共存内存评估](./2026-12-16_C站双halogen共存_Qwen3.8-Flash-Next与Qwen4-35B内存评估.md)（1M/4 slots ≈100 GiB、余 17–20 GiB）
- [2026-10-01_Qwen3.8系列本地推理加速调研.md](./2026-10-01_Qwen3.8系列本地推理加速调研.md)（halogen EULA、`.hgn` 私有格式、engine 侧约束）
- [2026-12-15_cafonez-GLM-5.3-Flash-Strix-128GB单机部署可行性调研.md](./2026-12-15_cafonez-GLM-5.3-Flash-Strix-128GB单机部署可行性调研.md)（GTT 117.2 GiB 口径与「能塞进但余量窄」的同类判例）
- [ADR-0010](../../adr/ADR-0010-DwarfStar第二引擎引入立项.md)（DwarfStar（ds4）当前 = 观察保留）
