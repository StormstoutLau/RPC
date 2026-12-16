# DeepSeek-V4-Flash-0731 剪枝/量化版本调研与 REAP-K216 单站实测

---

id: research-dsv4-reap-k216-2026-12-02
type: research
version: 1.1
status: done（E1：调研 + 下载 + A 站单机加载/性能/质量冒烟 + domain_matrix 5 题对照；未切生产）
date: 2026-12-02
depends: [upstream-tracker]
upstream: [ADR-0014]

> **触发**：Scott 令「分析当前集群是否可以部署 puwaer/DeepSeek-V4-Flash-0731-reap-150b、200b 等剪枝量化版本」→「先停掉 A 站的 halogen，然后在 A 站先选 K216 IQ3_XXS 做影子验证」→「补测 128k 上下文内存边界」→「落档完整调研、下载、测试记录」。
> **证据分级**：E1 = 本仓/站上实测；E2 = 上游 README/源码/模型卡直读；E3 = 外部检索/社区反馈。
> **生产状态**：本轮只动 A 站，且测试后已恢复 halogen；B/C 未动；`/opt/llama.cpp` 与三站 symlink 未改。

---

## 0. 结论前置

1. **技术可行，且单站形态比预期好**：`heath0xFF/DeepSeek-V4-Flash-0731-REAP-K216-GGUF`（UD-IQ3_XXS，82.95 GiB）在 A 站单机 Vulkan 下可直接加载，65k/128k/256k 三档上下文全部成功；**128k 配置实占 101 GiB、余量 23 GiB**。
2. **DSpark 可以直接复用**：REAP 检查点本身没有 MTP 模块，但现役独立 DSpark draft（10.9 GiB）挂上后 `/slots speculative=true`，decode **18.5 → 35.2 t/s（+90%）**；比现役 0731 双机 DSpark 的 **22.17 t/s 快约 59%**。
3. **代价是 prefill 与深上下文**：23k prompt prefill **197 t/s**（0731 历史口径约 268 t/s）；46.7k token 实际 prompt 在 128k 配置下 prefill **133.6 t/s**（深度衰减约 32%）。
4. **1M 单站不可行**：128k→256k 的 KV 增量约 6.3 GiB；按此斜率 512k 还需约 25 GiB，超过 20.6 GiB 余量。**1M 仍需 A+B RPC**，尚未实测。
5. **质量边界是语言**：中文指令/数学/JSON/工具调用全部通过；**俄语明显退化（混入乌克兰语/英语词）、日语提问用中文回答**，与社区 K160 报告一致。中文/英文负载可用，小语种不可用。
6. **版本排序**：K216 IQ3_XXS（本轮实测，体积最小、保留张量与 stock 量化逐字节一致）> alesha K160 Q3_K/Q4_K（有 150 题质量打平证据，但语言退化）> puwaer REAP-150B（基准最好，但非 GGUF、需自转）> puwaer 200B（仅适合 RPC）；**不推荐** REAM 全系、K160 Q2_K/Q4_K_M、K160 MXFP4。
7. **domain_matrix 冒烟 5 题补测（2026-12-02）**：K216 **3/5**、puwaer 150B（官方 IQ3_XXS GGUF）**3/5**、原版 0731 历史 **5/5**；两者失效题不同（K216：A1 尾部机制写反、C2 代码 typo；puwaer：G1 把 EZ 当 CRRA、B2 未落地单一判定）。puwaer 预填充更快（230–292 t/s）、128k 内存更省（80 GiB），但 **DSpark 接受率降到 40.2%**，decode 仅 19.2 t/s。

---

## 1. 调研范围与方法

- 目标模型：`deepseek-ai/DeepSeek-V4-Flash-0731`（284B 总参 / 13B 激活、43 层、256 routed experts、top-6、1M ctx）。
- 关注版本：puwaer REAP-150B/200B、0xSero REAP（K160 母本）、alesha-pro K160 GGUF、heath0xFF K216/K160 GGUF、REAM 150B/200B。
- 方法：HF API 读取仓库文件树与模型卡（E2）；GitHub/社区页面检索质量与语言退化（E3）；A 站实测（E1）。
- 约束：不改生产 symlink、不动 B/C；A 站测试窗口内停 halogen，测完恢复。

---

## 2. 候选版本总表（E2/E3）

| 版本 | 专家数 | 体积 | 格式 / 运行时 | 公开质量证据 | 主要风险 |
|---|---|---|---|---|---|
| puwaer REAP-150B | 132/256 | 79 GiB | safetensors（专家 FP4 + 其余 FP8），vLLM/SGLang | 4 项均值 **0.8248** vs 原版 0.8168；GSM8K −1.9、MATH +0.8、HumanEval+ +2.44、MBPP+ +1.85 | MTP 缺失；非 GGUF 需自转 |
| puwaer REAP-200B | 178/256 | 104 GiB | 同上 | 均值 0.8102（−0.66）；GSM8K −0.83、MATH −1.8 | 单站仅 32k 量级 |
| 0xSero REAP | 160/256（K160） | 100.4 GiB | safetensors（48 分片） | 社区 GGUF 的母本 | 同上 |
| alesha K160 Q3_K/Q4_K | 160/256 | 89.9 GB / 3.99 bpw | GGUF + 作者 llama.cpp fork（`ds4-longctx`） | 150 场景 **118 vs 117**，与 UD-IQ2_M 打平 | 俄语损坏；fork 依赖 |
| **heath K216 UD-IQ3_XXS** | **216/256** | **82.95 GiB** | **GGUF，通用 llama.cpp（CUDA 已验证）** | 未公开基准；宣称保留张量与 stock 量化逐字节一致 | Vulkan 未验证；262k 在 CUDA 崩 |
| heath K160 MXFP4 / Q4_K_M / Q2_K | 160/256 | 95 / 102 / 65 GB | GGUF | MXFP4 有限测试正常；Q2_K/Q4_K_M 复读不答 | Strix Halo 用户报告循环；不推荐 |
| REAM-200B / 150B | 178 / 132 | 104 / 79 GiB | safetensors | 均值 **0.7810 / 0.6952** | 质量掉点明显，不推荐 |

补充（E3）：

- K160 社区报告：**俄语“不是退化而是损坏”**；另一份 K160 GGUF 雷达页记录**日语“基本不可用”**。
- GB10 上的 K216 冒烟：32k/64k/128k 配置通过，262k 初始化后首个 prompt 在 CUDA 路径崩溃；作者推荐 128k。
- REAM 200B 在 GSM8K/MATH-500 明显低于 REAP，HumanEval+/MBPP+ 略高，综合更差。

---

## 3. 下载记录（E1）

| 项 | 值 |
|---|---|
| 仓库 | `heath0xFF/DeepSeek-V4-Flash-0731-REAP-K216-GGUF` |
| 分片 | `...-00001-of-00003.gguf` 5,257,700 B；`...-00002-of-00003.gguf` 49,830,729,664 B；`...-00003-of-00003.gguf` 39,229,433,632 B |
| 合计 | **89,065,427,506 B = 82.95 GiB**（三片字节数与上游文件树完全一致） |
| 落地路径 | `/data/models/gguf/heath0xFF/DeepSeek-V4-Flash-0731-REAP-K216-GGUF/` |
| 下载通道 | `hf-mirror.com`（直连 huggingface.co 被重置） |
| 加速方式 | 单 curl 仅约 0.4 MB/s → 改用 `aria2c -c -x16 -s16 -k64M`，聚合 11–32 MB/s，总耗时约 2 h |
| 校验 | 上游未提供 sha256；以**逐片字节数**与 HF API 文件树对账 |
| 附带文件 | `chat_template.jinja`（取自 puwaer REAP-150B，13,129 B）；DSpark draft 从 B 站 rsync 到 A（10,896,057,568 B） |

下载命令要点（复盘）：

```bash
aria2c -c -x16 -s16 -k64M --file-allocation=none \
  -o DeepSeek-V4-Flash-0731-REAP-K216-UD-IQ3_XXS-00002-of-00003.gguf \
  "https://hf-mirror.com/heath0xFF/DeepSeek-V4-Flash-0731-REAP-K216-GGUF/resolve/main/DeepSeek-V4-Flash-0731-REAP-K216-UD-IQ3_XXS-00002-of-00003.gguf"
```

---

## 4. 实测环境与命令（E1）

| 项 | 值 |
|---|---|
| 站 | A 192.168.10.33（Ryzen AI Max+ 395 / gfx1151 / 124 GiB 统一内存） |
| 引擎 | `/opt/llama.cpp-dspark2-20261122/llama-server`，`1.0.0-dev`，Vulkan，`libllama` 含 `deepseek4` arch |
| 模型 | K216 UD-IQ3_XXS（入口分片 00001） |
| 投机 | `-md dspark-DeepSeek-V4-Flash-0731-BF16.gguf -devd Vulkan0 -ngld 99 --spec-type draft-dspark` |
| 其他 | `-t 16 --device Vulkan0 -ngl 99 --flash-attn on --jinja --chat-template-file chat_template.jinja --reasoning-format deepseek --metrics` |
| 服务 | `127.0.0.1:8091`（非生产端口；测试期间 halogen 停止，测完恢复） |

```bash
llama-server \
  -m DeepSeek-V4-Flash-0731-REAP-K216-UD-IQ3_XXS-00001-of-00003.gguf \
  --host 127.0.0.1 --port 8091 -c 131072 -t 16 \
  --device Vulkan0 -ngl 99 --flash-attn on --metrics \
  --jinja --chat-template-file chat_template.jinja --reasoning-format deepseek \
  -md /data/models/gguf/6block/DeepSeek-V4-Flash-0731-GGUF/dspark-DeepSeek-V4-Flash-0731-BF16.gguf \
  -devd Vulkan0 -ngld 99 --spec-type draft-dspark
```

---

## 5. 上下文与内存边界

测量口径：`free -g` 的 used/available（含 llama-server 锁定的权重与 draft）；每档均带 DSpark。

| 配置 ctx | 加载 | used | available | 判定 |
|---|---|---|---|---|
| 65,536 | 成功（约 56 s） | 99 GiB | 25 GiB | 舒适 |
| **131,072** | **成功（约 70 s）** | **101 GiB** | **23 GiB** | **推荐单机档** |
| 262,144 | 成功（约 70 s） | 107.3 GiB | 20.6 GiB | 可行，余量收窄 |
| 524,288 | 未测（按斜率推算需约 +25 GiB） | — | 预计不足 | 不建议 |
| 1,048,576 | 未测（推算 >150 GiB） | — | — | 单站不可行，需 A+B RPC |

- 128k 配置下真实长 prompt：目标 65,536 token，实际 **46,739 prompt tokens**，墙钟 349.9 s，**prefill 133.6 t/s**；预填充期间内存稳定在 101 GiB，无额外峰值。
- 边界判定：**单机极限在 256k 与 512k 之间**；生产建议 128k（23 GiB 余量），256k 仅作极限档。

---

## 6. 吞吐实测

请求：`/v1/completions`，`temperature=0`，256 输出 token。

| 指标 | K216 单站（无 draft） | K216 单站（+DSpark） | 现役 0731 A+B RPC（+DSpark） |
|---|---|---|---|
| prefill 1.4k | 192.8 t/s | — | — |
| prefill 5.8k | 240.1 t/s | — | — |
| prefill 23.3k | 197.0 t/s | — | 约 268 t/s（历史口径） |
| prefill 46.7k（128k 配置） | 133.6 t/s | — | — |
| **decode 256 tok** | **18.5 t/s** | **35.2 t/s（+90%）** | **22.17 t/s** |

- DSpark 挂载日志：`DFlash target features via device buffer`；`/slots` 返回 `speculative: true`。
- 单站 K216 + DSpark 相比双机 0731 + DSpark：decode **+59%**，prefill **低 12–27%**（越深差距越大）。
- 本表是 `completions` 口径，非 Agent 聊天口径；decode 受输出内容影响，绝对值只用于同机相对比较。

---

## 7. 质量冒烟（中文优先）

| 用例 | 结果 |
|---|---|
| 中文产品文案（约 150 字） | 通过，语言自然、长度符合 |
| 中文数学（甲乙水管） | 通过，答案 2.4 小时、过程正确 |
| Python 回文函数 | 输出被 512 token 上限截断（finish=length），未评完整 |
| 工具调用（北京天气） | 通过，返回 `get_weather({"city":"北京"})` |
| 仅 JSON 输出 | 通过，`{"methods":["GQA","KV量化","滑动窗口"]}` |
| 中文 MoE 长解释（600 token） | 连贯，命中路由/top-k 代价要点（截断） |
| **俄语** | **退化**：混入乌克兰语/英语词（如 “Ось… переваги… зależності”），与社区 K160 报告一致 |
| **日语** | **不遵守语种**：日语提问用中文作答 |

结论：**中文/英文可用；俄语、日语等小语种不可用**。这是剪枝校准集偏英文/代码的直接后果，不是运行时配置问题。

---

### 7.1 domain_matrix 冒烟 5 题（2026-12-02 补测）

口径：题源 [domain_matrix.md](../../spec/model-eval/questions/domain_matrix.md)，冒烟 5 题（A3/B2/C2/A1/G1），`temperature=0`、`enable_thinking=false`、`max_tokens=2000`、128k ctx + DSpark。历史基线为 0731（145G Q4，双机 RPC，2026-09-01）**5/5**。

| 题 | K216 IQ3_XXS | puwaer 150B IQ3_XXS | 判据 |
|---|---|---|---|
| A3 数值 | **优秀** | **通过**（数值略偏） | K216 ρ=0.7071、λ_U≈0.40；puwaer ρ 正确但 λ_U≈0.472（应约 0.40），机制方向正确 |
| B2 数值 | **通过** | **部分** | 两者斜率公式与符号正确；K216 三根因给判据并选 Feller；puwaer 给决策树但**未落地单一判定** |
| C2 代码 | **不通过** | **通过** | K216 目标/清仓正确但 `import matplotlib.pyplot asplt` 为语法错误，不可运行；puwaer 用 SLSQP，目标与清仓约束正确（需 scipy） |
| A1 概念 | **不通过** | **通过** | K216 断言 t-copula「ρ→1 时 λ→0」，实际 λ→1，核心机制反向；puwaer 自纠错到 Φ=ε+(ρ−ρ\*)、S=1/ε，并判 S 随 ρ→1 放大 |
| G1 概念 | **通过** | **不通过** | K216 给出 ψ=1/γ 退化 CRRA 与长期风险价格；puwaer 把 EZ 公式写成 CRRA、称 CRRA 含 ψ 与 λ，未答 ψ≠1/γ |

**计分**：K216 **3/5**、puwaer 150B **3/5**、原版 0731 **5/5**。两者失效题不同，合并看都未达到原版水平。

原始证据：`/data/backup/model-eval-2026-12-02/user_test_k216.jsonl` 与 `user_test_puwaer150.jsonl`（A 站）。

### 7.2 puwaer REAP-150B 官方 GGUF 下载与实测（2026-12-02）

| 项 | 值 |
|---|---|
| 仓库 | `puwaer/DeepSeek-V4-Flash-0731-reap-150b-gguf` |
| 选用文件 | `DeepSeek-V4-Flash-0731-reap-150b-IQ3_XXS.gguf`，**66,996,875,008 B（63 GiB，单文件）** |
| 仓库另有 | Q2_K 62.4 GB、Q3_K_M 70.9 GB、MXFP4_MOE 85.0 GB、imatrix 252 MB |
| 下载 | aria2c `-x16 -s16`，47–50 MB/s，约 25 min；无 sha256，按字节数对账 |
| 加载 | 128k ctx 成功，**used 80 GiB / available 44 GiB**（比 K216 轻 21 GiB） |
| prefill | 237.5 / 291.8 / 229.6 t/s（1.4k / 5.8k / 23.3k） |
| decode | 19.2 t/s（256 tok，挂 DSpark） |
| DSpark 接受率 | **40.2%（139/346），mean len 2.20** |

**关键差异**：puwaer 为 132/256 专家，离 DSpark draft 的训练目标（原版 256 专家）更远，接受率从 K216 的高位降到 40.2%，投机收益基本被抵消；其 prefill 比 K216 快约 18–20%，128k 内存也更省。

| 形态 | 权重体积 | 128k 内存 | prefill 23k | decode 256 | 冒烟 |
|---|---|---|---|---|---|
| K216 IQ3_XXS（216 专家） | 82.95 GiB | 101 GiB | 197 t/s | 35.2 t/s | 3/5 |
| puwaer 150B IQ3_XXS（132 专家） | 63 GiB | 80 GiB | 230 t/s | 19.2 t/s | 3/5 |
| 原版 0731（A+B RPC） | 146 GiB | — | 约 268 t/s | 22.17 t/s | 5/5 |

## 8. 判定与建议

**可行形态**

1. **B 站单机 DeepSeek K216 @128k**：decode 35.2 t/s、内存 101 GiB；A/C 继续 halogen。代价是 B 不再提供 Flash 1M。
2. **A+B RPC K216 @1M**：权重 83 GiB 分片，理论上余量更大；**尚未实测**，需安排窗口（B 站停 Flash）。
3. 不建议单站 256k 以上常驻，也不建议 200B 单站。

**上线前门禁**

- 1M/RPC 加载与 64k–128k 深度 prefill 实测；
- 中文 Agent 场景（Claude Code/工具多轮）抽样对比 0731；
- 明确语言白名单：仅中文/英文；
- 记录 DSpark 接受率与长生成稳定性（上游 `#32045` 仍未修，长生成需单独验证）。

**版本选择**

- 首选本轮实测的 **K216 IQ3_XXS**：体积最小、保留张量与 stock 量化逐字节一致、单站可跑；
- 次选 **alesha K160 Q3_K/Q4_K**：有公开质量打平证据，但语言退化更明确、且依赖 fork；
- **puwaer REAP-150B** 基准最好，但需要把 safetensors（FP4/FP8）转成 GGUF 或引入 vLLM/SGLang，工程成本高；
- **200B** 只在“K216/K160 质量不足且必须 1M”时考虑，且只能 RPC；
- **回避**：REAM 全系、K160 Q2_K/Q4_K_M、K160 MXFP4。

---

## 9. 遗留物与现场状态

| 项 | 状态 |
|---|---|
| A 站 halogen | 已恢复：`0.20.7 / 1M / int8 KV / MTP`，`/health` 200，`in_flight=0` |
| K216 权重 | 保留在 A：`/data/models/gguf/heath0xFF/DeepSeek-V4-Flash-0731-REAP-K216-GGUF/`（82.95 GiB） |
| puwaer 150B 权重 | 保留在 A：`/data/models/gguf/puwaer/DeepSeek-V4-Flash-0731-reap-150b-gguf/`（63 GiB，IQ3_XXS） |
| 冒烟证据 | 保留在 A：`/data/backup/model-eval-2026-12-02/`（两份 JSONL） |
| DSpark draft | 保留在 A：`/data/models/gguf/6block/DeepSeek-V4-Flash-0731-GGUF/`（10.9 GiB） |
| chat template | 保留在 K216 目录（13,129 B） |
| B/C 站 | 全程未动；生产 halogen 正常 |
| 生产 symlink / 引擎 | 未改 |

---

## 10. 未决问题

1. A+B RPC 形态下 K216 的 1M 加载、内存与 prefill 未测。
2. DSpark 在剪枝目标上的接受率未记录（只有端到端 decode）。
3. 未跑正式基准（GSM8K/MATH/HumanEval），仅有 5 条冒烟 + 上游公开基准。
4. K216 的 Vulkan 数值正确性未与 stock MXFP4/bf16 做逐 token 对比。
5. 上游 K216 仅在 CUDA 验证；Vulkan 的 IQ3_XXS MMQ 路径需更多长上下文回归。
6. domain_matrix C2 未跑沙箱（按代码审读判分）；原版 0731 的 5/5 用的是 2026-09-01 历史 ledger，未在同日同机复跑。
7. puwaer 150B 的 G1 概念错误与 K216 的 A1 机制错误是否由剪枝、量化或采样导致，尚未用原版权重在同一题上复现对照。

---

## 11. 证据链接

- 模型与基准
  - [puwaer/DeepSeek-V4-Flash-0731-reap-150b](https://huggingface.co/puwaer/DeepSeek-V4-Flash-0731-reap-150b)
  - [puwaer/DeepSeek-V4-Flash-0731-reap-200b](https://huggingface.co/puwaer/DeepSeek-V4-Flash-0731-reap-200b)
  - [heath0xFF/DeepSeek-V4-Flash-0731-REAP-K216-GGUF](https://huggingface.co/heath0xFF/DeepSeek-V4-Flash-0731-REAP-K216-GGUF)
  - [heath0xFF/DeepSeek-V4-Flash-0731-REAP-GGUF](https://huggingface.co/heath0xFF/DeepSeek-V4-Flash-0731-REAP-GGUF)
  - [alesha-pro/DeepSeek-V4-Flash-0731-REAP-K160-GGUF](https://huggingface.co/alesha-pro/DeepSeek-V4-Flash-0731-REAP-K160-GGUF)
  - [0xSero/DeepSeek-V4-Flash-0731-REAP](https://huggingface.co/0xSero/DeepSeek-V4-Flash-0731-REAP)
- 社区反馈
  - [HF//RADAR：puwaer REAP-200B](https://radar-huggingface.686f6c61.dev/models/puwaer-deepseek-v4-flash-0731-reap-200b)
  - [HF//RADAR：K160 REAP 日语退化](https://radar-huggingface.686f6c61.dev/models/shiiiiiiiiiiiiiiiiiiiiiiiiiiiii-deepseek-v4-flash-0731-k160-reap-gguf)
  - [FriendliAI：0xSero REAP 162B 端点实测](https://friendli.ai/models/0xSero/DeepSeek-V4-Flash-162B)
- 本仓相关
  - [DSpark RPC 落地记录](2026-11-22_DSpark投机解码RPC落地与GLM加速面.md)
  - [引擎版本台账](../../inventory/engine-versions.yaml)
  - [模型别名台账](../../inventory/models.yaml)
