# cafonez/GLM-5.3-Flash-Strix-128GB-GGUF 本集群单机部署可行性调研

---

id: research-glm53-strix128-cafonez-2026-12-15
type: research
version: 1.0
status: done（E2/E3 上游资料 + E1 本集群硬件/引擎实测核对；**未下载、未加载**）
date: 2026-12-15
depends: [upstream-tracker]
upstream: [ADR-0014]

> **触发**：Scott 令「调研 `cafonez/GLM-5.3-Flash-Strix-128GB-GGUF` 在本集群单机部署可行性」。
> **证据分级**：E1 = 本集群站上实测/实读；E2 = 上游 README/模型卡；E3 = 外部检索。
> **边界**：本轮只做可行性判定，**未下载 112 GiB 权重、未停生产、未改任何 conf**。

---

## 0. 结论前置

1. **容量上“能塞进”，但余量极窄**：文件 112.0 GiB / 加载后 109.3 GiB；上游实测 llama.cpp 64K ctx `-ub 512` 占 **GTT 111.0 GiB**，本集群 GTT 上限 **117.2 GiB**（`amdgpu.gttsize=120000` + `ttm.pages_limit=30,720,000`）⇒ 余约 **6 GiB**；开 MTP（+2.7 GiB）后 GTT 约 **114.3 GiB**，余约 **2.9 GiB**，接近风险线。
2. **引擎侧 arch/量化都支持，但缺关键加载模式**：本集群主线 `master-d521ac52`（Vulkan）已实测支持 `glm5-next` 与内嵌 MTP；`libggml-vulkan.so` 含 `iq2_s`/`iq3` 着色器（33/104 处命中）⇒ IQ2_S/IQ3_XXS 理论可跑。**但本构建只有 `auto/mmap/mmap+mlock`，没有上游作者使用的 `-lm dio`（direct I/O）**。
3. **上游明确警告 Vulkan 未验证**：README 原文「The Vulkan backend was not verified with this file: on the test machine its model load pushed the system into swap.」测试机是 **192 GB**；本集群只有 124 GiB，**直接按主线 Vulkan 加载有较高 swap/抖动风险**。
4. **速度分两条线**：普通 ROCm 档 decode **13.2–18.3 t/s**、prefill 136–194 t/s；**ROCmFPX `glm-5.3-flash-strix128` 专用分支**（gfx1151 LDS-staged IQ2_S/IQ3_XXS 专家 tile + multi-token expert kernel）把 prefill 拉到 **481 t/s @4K、507 t/s @8K（-ub8192）**，decode 与 main 持平（18–19 t/s），并可叠加 n-gram+MTP。本集群现役 mainline GLM（157 GB、双机 RPC、MTP、1M）为 decode 19.81 / prefill 130.28（32k）——**分支档的预填充显著更高，但解码仍同量级，且质量更低**。
5. **质量：3 bpw，KLD 0.146、top-1 87.3%**（相对 3.84 bpw Gorgon 参考档），HumanEval 156/164（95.1%）；但**中文长文未验证**，参考 RCO-152E 的经验，低比特剪枝档的中文复读风险需实测。
6. **判定**：**“有条件可行，仅建议作实验/备份单机档”**。可作为“停掉 A/B 双机依赖、单机 64K 服务”的备选；不建议直接替换现役 157 GB RPC 配置。落地前置 = 先在非生产窗口验证 Vulkan 加载（必须监控 swap/GTT），失败则需 HIP 构建或 ROCmFPX 分支。

---

## 1. 模型规格（E2）

| 项 | 值 |
|---|---|
| 仓库 | `cafonez/GLM-5.3-Flash-Strix-128GB-GGUF`（MIT，2026-10-22 最后更新） |
| 基座 | `zai-org/GLM-5.3-Flash`（320.8B 总参 / 288 experts / top-8 / 18B 激活） |
| 格式 | llama.cpp `glm5-next`；**文本 only**（不含视觉编码器） |
| 分片 | 3 片：44,275,838,912 + 44,629,079,488 + 31,354,396,416 B = **120,259,314,816 B（112.0 GiB）** |
| 加载后 | **109.3 GiB** 权重；MTP 层 **+2.7 GiB**（随 spec 开启才加载） |
| 目标硬件 | 128 GB Strix Halo（gfx1151），全 GPU（GTT）驻留 |

量化配方（E2）：

| 张量 | 类型 | bpw | 体积 |
|---|---|---|---|
| routed expert gate/up, layers 3–24 | IQ3_XXS | 3.06 | 37.9 GiB |
| routed expert gate/up, layers 25–44 | IQ2_S | 2.56 | 28.8 GiB |
| routed expert down, layers 3–44 | IQ3_XXS | 3.06 | 36.2 GiB |
| MTP layer (45) experts | IQ3_XXS | 3.06 | 2.6 GiB |
| attention(MLA)/KDA/dense FFN/shared experts | Q5_K | 5.50 | 4.6 GiB |
| indexer、hyper-connections、小投影 | Q8_0 | 8.50 | 1.2 GiB |
| output head | Q6_K | 6.56 | 0.5 GiB |

- 保留全部 288 experts（尝试剪 15% 最低频专家会把 KLD 抬到 0.43，被作者否决）。
- 非专家张量直接复用 `GLM-5.3-Flash-Gorgon-GGUF` 的字节副本。

## 2. 与本集群硬件对照（E1）

| 项 | 上游要求/实测 | 本集群（A/B/C 同型） | 判定 |
|---|---|---|---|
| 内存 | 128 GB 机器约 125 GiB 可用 | 124 GiB RAM | 接近 |
| GTT 上限 | 建议 120 GiB（`ttm.pages_limit=31457280`） | **117.2 GiB**（`gttsize=120000`，`pages_limit=30,720,000`） | 少 2.8 GiB，需压缩配置 |
| llama.cpp 64K/-ub512 | GTT 111.0 / 总 112.9 GiB | 117.2 GiB 上限 | ✅ 余 ~6 GiB |
| + MTP | GTT 114.3 / 总 116.5 GiB | 117.2 GiB 上限 | ⚠ 余 ~2.9 GiB |
| 128K 无 MTP | GTT 111.3 | 117.2 GiB | ✅ 余 ~5.9 GiB |
| 磁盘 | 112 GiB | B 732G / A 1.1T / C 949G 空闲 | ✅ |
| 其它 GPU 占用 | 建议 headless | 各站常驻 halogen（约 29 GiB RAM / GTT 少量） | 必须停 |

- 本集群未装桌面会话，属“headless”形态，这点优于上游测试机。
- `-ub` 每升一档增加约 2 GiB 计算缓冲（作者实测 `-ub 4096` + drafter）；124 GiB 机器建议 `-ub 512`（128K 时）或最多 2048（64K）。

## 3. 引擎兼容性（E1 + E2）

| 检查 | 结果 |
|---|---|
| arch | `glm5-next`；本集群主线 `master-d521ac52` 已加载 157 GB mainline GLM 成功 |
| 量化类型 | `libggml-vulkan.so` 含 `iq2_s`（33 处）/`iq3`（104 处）⇒ IQ2_S/IQ3_XXS 有 Vulkan 内核 |
| MTP | 文件含 layer 45 MTP；本集群主线已实测 `--spec-type draft-mtp` 走内嵌 nextn（GLM 19.81 t/s） |
| 聊天模板 | 需 `--jinja`；主线支持 |
| **加载模式** | 本构建 `-lm` 仅 `auto/mmap/mmap+mlock`，**无 `dio`**；上游作者用 `-lm dio` 规避 112 GiB page cache 与模型争内存 |
| Vulkan 验证 | 上游**明确未验证**，且 192 GB 测试机 Vulkan 加载曾进 swap |

> 结论：**arch/量化/MTP 不是阻塞项；“Vulkan + 无 dio + 124 GiB”才是主要风险**。

## 4. 性能预期（E2 上游 ROCm 实测）

| 引擎 | prefill 2K | prefill 24K | code | JSON | chat | 15K ctx | 24K ctx |
|---|---:|---:|---:|---:|---:|---:|---:|
| llama.cpp（ROCm） | 194 | 136 | 16.3 | 16.3 | 16.3 | 13.2 | 13.2 |
| ROCmFPX main 无投机 | 88 | 68 | 16.8 | 16.8 | 16.8 | 14.8 | 14.1 |
| ROCmFPX main + MTP | — | — | 21.6 | 17.8 | 18.3 | — | — |
| ROCmFPX 分支无投机 | 456 | 435 | 18.6 | 18.5 | 18.4 | 16.5 | 18.2 |
| 分支 n-gram+MTP | 430 | — | 66.6 | 22.7 | 20.8 | 23.0 | — |

- 以上均为 **ROCm/HIP** 数据；Vulkan 的 IQ 反量化通常更慢，**不能直接套用**。
- 现役对照：mainline GLM 157 GB + RPC（B head + A worker）+ MTP，32k 档 **130.28 / 19.81**；37k needle **87.57 / 17.21**。单机 112 GiB 档预计 **decode 10–18 t/s**（待实测）。

## 4.1 ROCmFPX `glm-5.3-flash-strix128` 专用分支（补充调研）

> 该分支由 GGUF 作者本人（commit 作者 `caf`）维护，**只针对本文件 + gfx1151**，是“把 112 GiB 档跑快”的关键。

| 项 | 值 |
|---|---|
| 仓库/分支 | `charlie12345/ROCmFPX` @ `glm-5.3-flash-strix128` |
| HEAD | `c9999944`（2026-10-22，“hip, glm5-next: GLM-5.3-Flash on 128 GB Strix Halo (IQ2_S/IQ3_XXS experts)”） |
| 上游关系 | ROCmFPX `main` 最新提交 2026-10-15；该分支**未合入 main**，只能按 commit pin |
| 构建 | `cmake -B build -DGGML_HIP=ON -DAMDGPU_TARGETS=gfx1151 -DGGML_HIP_NO_VMM=ON -DCMAKE_BUILD_TYPE=Release`；ROCm 7.1 / 10.2 实测 |
| 运行 | `ROCMFPX_DRAFT_VOCAB=16384`；`--spec-type ngram-mod,draft-mtp --spec-draft-n-max 3 --spec-draft-p-min 0.75` |

内核改动（commit 原文要点）：

1. **mmb：LDS-staged IQ3_XXS / IQ2_S 专家 tile**（融合 gate/up 与 routed down）
   - GLM routed down @4096 tokens：IQ3_XXS **39.0 → 26.1 ms**（−33%）、IQ2_S **33.0 → 25.8 ms**（−22%）；
   - 整体 **pp4096 448 → 481 t/s（+7.4%）**，`pp8192 @ -ub 8192` **507 t/s**；**decode 不变**；对上一构建 **KLD 0.000**（数值等价）。
   - 模型卡里的 “**481 t/s vs ROCmFPX main ~121 t/s（约 4×）**” 是“分支 vs main（无 LDS-staged 专家 tile）”的口径；分支**内部**增量是 448→481，两者不要叠加理解。
2. **mmvq：multi-token MUL_MAT_ID expert window**（RDNA3.5，2–12 tokens）
   - 同一 expert 的行对每个 token/slot 对只读一次 ⇒ **投机验证 batch 5–8 tokens 便宜 12–15%**；
   - `GGML_CUDA_MOE_WINDOW=0` 关闭、`GGML_CUDA_MOE_WINDOW_MIN` 设起始 batch；按 288 experts / top-8 调优。
3. **mmvq：Q4_K/Q5_K/Q6_K 在 4–8 tokens 用 2/4 rows per block**（RDNA3.5），并修复末块越界读。
4. **glm5-next：为 DFlash drafter 的 layer capture 发布层输入**；loader 支持多 sidecar `LLAMA_WEIGHT_OVERRIDE`（`:` 分隔，后者覆盖前者）。

对本集群的含义：

- 若走 HIP 路线，**该分支是首选实验对象**：预填充从 main 的 ~121 t/s 提升到 481/507 t/s，decode 与 main 持平（18–19 t/s），并可叠加 `ngram-mod + draft-mtp`。
- 代价：维护一个**未合入上游的个人分支**（需 pin commit、独立引擎变体、后续 rebase 成本），且 GTT 约束不变（116 GiB 档仍需 64K + `-ub 2048`，或 128K + `-ub 512`）。
- 本集群具备构建条件：三站 gfx1151 + ROCm（A 站 `/opt/rocm-7.2.4`、另装 core-10.0；HIP 7.15），磁盘充足；但构建/验证应在影子窗口完成，不替换 `/opt/llama.cpp` symlink。

## 5. 质量（E2）

| 指标 | 本档（3.00 bpw） | 参考档 Gorgon 3.84 bpw |
|---|---:|---:|
| 平均 KLD | 0.146 | 0 |
| perplexity（英文文档 16×512） | 3.80 | 3.75 |
| 同 top-1 | 87.3% | 100% |
| HumanEval | 156/164（95.1%） | 156/164 |
| HumanEval+ | 149/164（90.9%） | — |

- 校准语料含中文（32K tokens 混合英文/中文/Python），但**中文生成质量未给指标**。
- 参照 RCO-152E 的教训：低比特剪枝档在**非英文长文**上更易复读，需 domain_matrix + 中文长推理实测。

## 6. 可行性判定

| 场景 | 判定 | 理由 |
|---|---|---|
| 单机 Vulkan 直接上线（生产） | ❌ 不建议 | 无 `dio`；上游 Vulkan 未验证且在 192G 机器进过 swap；GTT 余量 <3 GiB（开 MTP） |
| 单机 Vulkan 实验（64K、-ub512、无 MTP） | ⚠ 有条件可行 | 余 ~6 GiB；需停 halogen、headless、监控 swap/GTT；失败可无损回滚 |
| 单机 HIP + ROCmFPX `glm-5.3-flash-strix128` 专用分支 | ✅ 可行性最高（推荐实验路径） | 与作者验证路径一致：prefill 481/507 t/s、decode 18–19、可叠 n-gram+MTP；代价 = 未合入上游的个人分支需 pin commit + 独立引擎变体；GTT 约束不变 |
| 替换现役 RPC 157 GB 方案 | ❌ 暂无收益 | 现役 decode 19.81 / prefill 130 / 1M，质量更高（IQ4 级）；本档更慢且质量更低 |

## 7. 若执行验证（建议顺序）

1. **选站**：A 站（磁盘 1.1T 空闲，当前仅 halogen；停 A halogen 不影响 B/C 生产，但 GLM/DS 的 RPC worker A 在窗口内不可用）。
2. **下载**：优先 `hf-mirror.com`（A 站直连 HF 会 reset；ModelScope 无此仓库）；112 GiB，按 500 MB/s 约 4 分钟，按 25 MB/s 约 75 分钟。
3. **首测（Vulkan 主线）**：
   `-m ...00001-of-00003.gguf -c 65536 -b 2048 -ub 512 -fa on --jinja --host 127.0.0.1 --port 8096`（先**不**开 MTP）
   监控：`mem_info_gtt_used`、`SwapUsed`、`dmesg`；出现 swap 抖动或 device lost 立即停。
4. **加压**：32k/64k prefill+decode；开 `--spec-type draft-mtp` 复测（GTT 余量最小）；domain_matrix 5 题 + 中文长推理复读检查。
5. **兜底**：若 Vulkan 不可用，构建 ROCm 主线（`-DGGML_HIP=ON -DAMDGPU_TARGETS=gfx1151`）或 ROCmFPX 分支，再复测。
6. **收尾**：卸载、恢复 halogen、证据落 `/data/backup`。

## 8. 风险清单

1. **GTT 余量**：开 MTP 后仅 ~2.9 GiB；`-ub` 上调或并发请求即可能 device lost。
2. **Vulkan 加载 swap**：本构建无 `dio`；mmap 的 112 GiB page cache 会与模型争 124 GiB 内存。
3. **速度不确定（Vulkan 路线）**：Vulkan IQ 反量化可能显著低于 ROCm 的 13–18 t/s；专用分支的 481/507 t/s 是 **HIP** 数据，不能套到 Vulkan。
4. **分支维护成本（HIP 路线）**：`glm-5.3-flash-strix128` 是**未合入 ROCmFPX main** 的个人分支（HEAD `c9999944`，2026-10-22），需 pin commit、独立构建/变体目录，后续上游更新需 rebase；`GGML_HIP_NO_VMM` 等构建开关与本集群现有 HIP 产物不同。
5. **中文质量/复读**：3 bpw + 中文长文是已知薄弱面，需实测。
6. **单机独占**：测试窗口内该站不能跑其它大模型；若选 A 会中断 RPC worker 能力。

## 9. 来源

- HF 镜像 API/README：`cafonez/GLM-5.3-Flash-Strix-128GB-GGUF`（lastModified 2026-10-22；文件清单与全部实测表）
- llama.cpp GLM-5.3 支持：PR #27773
- ROCmFPX：<https://github.com/ROCmFPX/ROCmFPX> 与分支 `charlie12345/ROCmFPX:glm-5.3-flash-strix128`
- 专用分支提交：`c9999944`（2026-10-22，作者 `caf`）—— LDS-staged IQ2_S/IQ3_XXS 专家 tile、multi-token expert window kernel、pp4096 448→481 t/s / pp8192 507 t/s、KLD 0.000 的原始记录
- 本集群实测：`/opt/llama.cpp` = `master-d521ac52`（Vulkan，1.1.1-dev）；GTT/内核参数、磁盘读数见 §2；现役 GLM 对照见 [2026-12-11 回归主线记录](../../docs/2026-12-11_GLM-5.3-Flash-mainline引擎回归主线.md)
