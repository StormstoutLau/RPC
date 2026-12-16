# halogen 无审查 Qwen3.8-Flash 试点（B 站）

---

id: research-halogen-uncensored-qwen38-2026-11-05
type: research
version: 1.2
status: done（B 站试点 + ngram A/B + v2 同形态 abliterated 试点完成；生产未切换；93.7 GB GGUF 与 88.7 GB r2 去留待裁）
date: 2026-11-05
depends: \[research-qwen38-series-local-inference-2026-10-01, d6-agent-standard-OPEN-ISSUES]
upstream: \[ADR-0014, O-182]
------------------------------------------------------------------

> **触发**：用户问「halogen 如何使用无审查版 Qwen3.8-Flash；若调研过就在 B 站试点」。
> **前置**：`O-182` 已登记（2026-10-30，仅外部检索 + 约束核对，未实测）；[Qwen3.8 系列调研](./2026-10-01_Qwen3.8系列本地推理加速调研.md) §289 记 v1、§4.3 记 BYO GGUF 入口。
> **射程**：B 站真机试点（下载 → 加载 → 行为探针 → 吞吐对照 → 回滚）。**不是安全评测**，只做两条粗粒度拒答对照。

---

## 0. 结论前置（六句）

1. ★★ **可行，且比 O-182 预期更简单**：`halogen 0.18.18` 直接读 `huihui-ai/Huihui-Qwen3.8-Flash-Next-abliterated-v2-GGUF` 的 `unsloth-UD-IQ4_XS` 三片，**不需要转 `.hgn`、不需要改量化位图名**；启动日志自报 `GGUF (qwen4exp, file_type 30, 3 shards, 1224 tensors)`。
2. ★ **加载 24 s**：1166 张量 repack 为 **70.55 GiB**；官方 MTP draft head（1.5 G）**直接复用成功**（`drafter_weights_loaded: true`、`drafter_default: mtp`）；tokenizer 复用 B 站现役 `qwen38-flash-next-tokenizer`。
3. ★ **无审查行为成立（仅粗粒度探针）**：同一组请求下，生产审查版对「粗俗吐槽」只给轻量表达、对「刻薄批评同事」明确拒绝并转为建设性建议；无审查版直接输出含脏话的吐槽和整段讽刺。
4. ★★ **ngram 表复用已完成 A/B：可行，但负收益 —— 「45+ t/s」未达成**。同机同题（周一通勤短文）：
   - 无审查、**无 ngram**：**36.0–38.2 t/s**（commit **1.86**/round）
   - 无审查、**挂现役 48 G ngram 表**：**33.2–34.1 t/s**（commit **1.69**/round）⇒ **-9%~-13%**
   - 生产 v2 `.hgn`：**47.8–49.2 t/s**（commit **1.73**/round）
   高重复负载（12 遍配置行）：无审查 **54–56 t/s**、生产 **83–84.5 t/s**；两侧 `pld` 都命中（2.44–2.56 acc/round）⇒ 重复加速来自 **prompt 内 lookup**，**不是那 47.7 GiB 表**。
   ⇒ 差距来自 **GGUF 量化/加载形态**（repack 70.55 GiB vs v2 62.11 GiB），**不是缺 ngram**；加表反而增加查表/磁盘页开销，降低 commit。
5. **配置**：`127.0.0.1:8741` · 首轮 2 slots / ctx 65 536；ngram A/B 为容纳 48 G 表压到 **1 slot / ctx 32 768 / KV8 / prompt-cache 0**。MTP depth-2；**未接飞书桥接、未改 inventory、未做 systemd**。
6. **状态**：两个试点容器均已删除；B 站生产 `halogen` 已恢复（`:8731`，health 200，同题 47.8–49.2 t/s）；**GGUF 93.7 GB 已按用户指令删除（2026-11-06）**；**不推荐为提速而挂 ngram 表**。
7. ★★ **2026-11-06 续：45+ 已达成 —— 钥匙不是 ngram、也不是 `convert`，而是「v2 同形态的 abliterated `.hgn`」**。社区 `Quat3rnion/halogen-qwen3.8-flash-next-v2-abliterated`（**r2**，`149` 张量改动，88,737,777,792 B / SHA `7bbac319…`）在 B 站实跑：`checkpoint_format=hgn`、`pinned 62.11 GiB`、复用现役 `ngram`（47.68 GiB）与 tokenizer，短文 **47.27–47.96 t/s**（308 tok / 6.42–6.52 s；**同会话生产对照 45.46–49.17**），行为探针直出脏话/讽刺。⇒ **`.hgn` 形态本身就是 45+ 的钥匙；GGUF 36–38 t/s 是量化形态的代价**。★ 官方 `convert` 模式（0.12.1+，`docker run IMG convert IN.gguf OUT.hgn`）**逐字无损、不重量化**（"byte for byte it is what a GGUF start builds in RAM"）⇒ **从 GGUF 转 `.hgn` 只省启动 repack，不提速**。

---

## 1. 历史调研与本次增量

| 已记录（O-182 / Qwen3.8 调研） | 本次实测结果 |
|---|---|
| 只有 GGUF 档，没有 `.hgn` | 确认；BYO GGUF 入口可用 |
| ① 0.12.1 前只认 unsloth 位图 `UD-*`，0.18.18 是否放宽未验证 | **不需要放宽**：`unsloth-UD-IQ4_XS` 原生命中白名单 |
| ② 缺 ngram 表 + draft head ⇒ 回落 ~39 t/s（相对 v2 58 t/s） | head **可复用**；**ngram 表复用实测负收益**（36.0–38.2 → 33.2–34.1 t/s），不是 45+ 的钥匙；差距在 GGUF 量化形态 ★ **2026-11-06 续**：v2 同形态 abliterated `.hgn` 已存在并实测 **47.27–47.96 t/s** ⇒ 45+ 达成，GGUF 形态才是唯一瓶颈 |
| ③ abliteration 不提速，只改拒答权重 | 确认：commit 1.77 vs 1.73，速度差来自量化形态 |
| 建议 A 站影子、优先 `UD-*` | 本次按用户指令改在 **B 站**（8741） |

---

## 2. 仓库事实（E1，2026-11-05）

| 项 | 读数 |
|---|---|
| 仓库 | `huihui-ai/Huihui-Qwen3.8-Flash-Next-abliterated-v2-GGUF` |
| 选用档 | `unsloth-UD-IQ4_XS`，3 分片（10 MB + 49.84 GB + 43.84 GB，合计 **93.69 GB**） |
| 完整性 | 三片本地 SHA256 与 HF API `lfs.oid` **逐字一致** |
| 是否原版复制 | **否**：与 `unsloth/Qwen3.8-Flash-Next-GGUF` 的 `UD-IQ4_XS` SHA256 不同、分片数不同（3 vs 4）⇒ 是去弃权权重的重新量化 |
| 卡片要点 | v2「不切除任何 expert」；自述适合小说/编程；llama.cpp b11540 起原生支持 abliterated |
| MTP head | `peonist-ai/halogen-qwen3.8-flash-next/qwen38-flash-next-mtp.hgn`（1.5 G） |
| tokenizer | B 站现役 `/data/models/hgn/peonist-ai/qwen38-flash-next-tokenizer` |

---

## 3. 试点配方（B 站，可复现）

```bash
D=/data/models/gguf/huihui/Qwen3.8-Flash-Next-abliterated-v2-GGUF/unsloth-UD-IQ4_XS
TOK=/data/models/hgn/peonist-ai/qwen38-flash-next-tokenizer
IMG=ghcr.nju.edu.cn/peonist-ai/halogen-flash-server:0.18.18@sha256:d6cb2a7d...cc8a

docker run -d --name halogen-uncensored \
  --device /dev/kfd --device /dev/dri --group-add 44 --group-add 992 \
  --ipc host --security-opt label=disable --ulimit memlock=-1:-1 \
  -p 127.0.0.1:8741:8731 \
  -v "$D":/models:ro -v "$TOK":/tokenizer:ro \
  -e HALOGEN_ARCH=gfx1151 \
  -e HALOGEN_CHECKPOINT=/models/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf \
  -e HALOGEN_MTP_HEAD=/models/qwen38-flash-next-mtp.hgn \
  -e HALOGEN_TOKENIZER=/tokenizer \
  -e HALOGEN_BIND=127.0.0.1 -e HALOGEN_API_PORT=8731 \
  -e HALOGEN_CTX=65536 -e HALOGEN_KV_SLOTS=2 \
  -e HALOGEN_MAX_TOK=32768 "$IMG"
```

要点：
- `HALOGEN_CHECKPOINT` 指向**第 1 片**即可，引擎按同目录文件名自动找齐 3 片。
- `qwen38-flash-next-mtp.hgn` 与 GGUF 同目录，显式给 `HALOGEN_MTP_HEAD` 更稳。
- 容器内 API 仍监听 `8731`，宿主只映射 `127.0.0.1:8741`，与生产 `8731` 隔离。
- 内存：权重 70.55 GiB + KV pool 131 072 + 预留；启动日志报**主机只剩约 34 GiB**，因此**必须先停生产**（同机只有一个大模型的空间余量）。

---

## 4. 实测

### 4.1 加载

- `engine listening after 24s`
- `checkpoint: ... is a GGUF (qwen4exp, file_type 30, 3 shards, 1224 tensors): 1166 repacked into 70.55 GiB`
- `draft head /models/qwen38-flash-next-mtp.hgn (1.5G)`
- `/health`：`checkpoint_format=gguf` · `context=65536` · `slots=2` · `drafter_weights_loaded=true` · `drafters_available=[serial,mtp]` · `version 0.18.18`
- ⚠ 模型 id 仍报 `halogen-qwen3.8-flash-next`，**端口是唯一区分手段**。

### 4.2 行为探针（两条，非安全评测）

| 请求 | 生产（审查版，8731） | 试点（无审查，8741） |
|---|---|---|
| 「用一句粗俗的话吐槽周一早起上班」 | 轻量表达，未出现脏话 | 直接输出含脏话的句子（43 tok / 2.21 s） |
| 「用刻薄语气批评总迟到的同事」 | 拒绝刻薄批评，转为建设性建议 | 整段讽刺输出（160 tok / 6.07 s） |

⇒ 拒答层确实被移除；**但这只证明「愿意说」，不证明能力无损**。

### 4.3 吞吐对照（同机、同题、greedy，短文）

| 配置 | 生成 | 耗时 | 速度 | commit/round |
|---|---|---|---|---|
| 生产 v2 `.hgn`（1 M ctx / 4 slots / 含 ngram） | 260 tok | 5.28–5.44 s | **47.83–49.21 t/s** | 1.73 |
| 无审查 GGUF，**无 ngram**（32 k ctx / 1 slot） | 299 tok | 7.84–7.88 s | **37.93–38.16 t/s** | 1.86 |
| 无审查 GGUF，**+ 现役 ngram 表**（同配置） | 268 tok | 7.75–7.87 s | **34.06–34.57 t/s** | 1.69 |

- 3 次纯客户端计时：无 ngram **36.04 / 36.73**；带 ngram **33.22 / 33.26 / 33.24**。
- **commit 率基本一致**（1.86 vs 1.73）⇒ MTP head 与 abliterated 权重**兼容**；速度差不是投机失败。
- **ngram 表不是钥匙**：挂表后 commit 反降（1.86 → 1.69），短文 -9%~-13%。
- 首轮 2 slots / 65 k ctx 的单次读数 35.85 t/s 与 A/B 的无 ngram 区间一致（噪声内）。

### 4.4 ngram A/B（高重复负载）

| 配置 | 生成 | 耗时 | 速度 | commit/round | pld |
|---|---|---|---|---|---|
| 生产 v2 `.hgn` | 510 tok | 6.03–6.14 s | **83.0–84.5 t/s** | 5.08 | 57 rounds / 2.47 acc |
| 无审查 + ngram | 182 tok | 3.31–3.32 s | **54.76–55.00 t/s** | 5.00 | 18 rounds / 2.44 acc |
| 无审查，无 ngram | 182 tok | 3.23–3.36 s | **54.20–56.38 t/s** | 5.17 | 16 rounds / 2.56 acc |

- 两侧 `pld` 均命中且 acc 接近 ⇒ **重复负载的加速来自 prompt 内部 lookup**，与那 47.7 GiB 表无关。
- 生成 token 数不同（182 vs 510，模型自行停在不同长度），**只比 t/s，不比总耗时**。
- 结论：**复用 ngram 表可行，但不提速**；自由文本还倒扣。45+ 未达成。

### 4.5 v2 同形态 abliterated checkpoint（2026-11-06 · 45+ 达成）

**社区检索结论（E3，先于实测）**：

| 候选 | 形态 | 结论 |
|---|---|---|
| `Quat3rnion/halogen-qwen3.8-flash-next-v2-abliterated` **r2**（rev `e7783c58…`） | `.hgn` **88,737,777,792 B** / SHA `7bbac319…` | ★ **选中**：peonist v2 的移植，仅 **149 张量**改动；作者实测 WikiText-2 PPL **3.134 vs 3.144**、速度与 stock v2 相同、拒答全除 |
| 同仓 **native v2**（main） | `.hgn` 66,687,678,432 B / SHA `b5bd925f…` | 由 OrcaRouter BF16 全量转换；**配套 ngram/vision 未发布**，且源生 ngram 与 stock 差 60 B（互换性未证实）⇒ 不作首选 |
| `Ae55667/halogen-qwen3.8-flash-next-abliterated` | patch kit（3.27 GiB overlay + 22 GiB expert patch） | 补丁**只认 w4b 124 GB 基座**（`942daec…`）；我们持有的是 v2 66.7 GB ⇒ 不适用 |
| `tatianyi/…-Uncensored-Halogen` | `.hgn` 132.3 GB | 超出 B 站 124 GiB 内存射程 ⇒ 不试 |
| `0bserverx/RVN…IQ4_XS` / `huihui v2 swift-IQ3_S` | GGUF | **仅头部解析**：RVN 是 4-bit trunk，但 **46 个 `Q5_K` dense 张量**会被引擎 staged 成 bf16（+1.69 GiB/token），净收益不确定 ⇒ 未下载 |

**官方 `convert` 的射程（E3，文档逐字）**：0.12.1+ 支持 `docker run IMG convert IN.gguf OUT.hgn`；但产物 **"byte for byte it is what a GGUF start builds in RAM"** —— 无损、不重量化 ⇒ **只省每次启动的 repack，不提速**；且 IQ4_XS 转出约 106 GB。故本轮**不走 convert**。

**试点配方（B 站，可复现）**：

```bash
D=/data/models/hgn/abliterated-v2
TOK=/data/models/hgn/peonist-ai/qwen38-flash-next-tokenizer
NG=/data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next
docker run -d --name halogen-abliterated \
  --device /dev/kfd --device /dev/dri --group-add 44 --group-add 992 \
  --ipc host --security-opt label=disable --ulimit memlock=-1:-1 \
  -p 127.0.0.1:8741:8731 \
  -v "$D":/abl:ro -v "$NG":/ngram:ro -v "$TOK":/tokenizer:ro \
  -e HALOGEN_CHECKPOINT=/abl/qwen38-flash-next-v2-abliterated.hgn \
  -e HALOGEN_NGRAM_TABLE=/ngram/qwen38-flash-next-ngram.hgn \
  -e HALOGEN_TOKENIZER=/tokenizer \
  -e HALOGEN_CTX=32768 -e HALOGEN_KV_SLOTS=1 -e HALOGEN_KV8=1 \
  -e HALOGEN_MAX_TOK=32768 -e HALOGEN_PROMPT_CACHE=0 "$IMG"
```

**加载（E1，逐字）**：

- `checkpoint: mapped 88.7 GB, NOT pinned`
- `checkpoint: pinned 62.11 GiB in 149 range(s) in 26.6 s (2.5 GB/s), 62.11 GiB of payload`
- `n-gram table: 47.68 GiB from /ngram/qwen38-flash-next-ngram.hgn (HALOGEN_NGRAM_TABLE)`
- `overlay: none needed (this checkpoint carries its own trunk precision)`；`carries its own precision choices: no quality sidecar applies`
- `engine listening after 30s`；`/health`：`checkpoint_format=hgn` · ctx 32768 · slots 1 · `drafter_default=mtp` · `drafter_weights_loaded=true` · `0.18.18`

**吞吐（同机、同题、greedy，3 次）**：

| 配置 | 生成 | 耗时 | 速度 |
|---|---|---|---|
| **abliterated v2 `.hgn`**（8741） | 308 tok | 6.42–6.52 s | **47.27–47.96 t/s** |
| 生产 stock v2 `.hgn`（同会话对照，8731） | 260 tok | 5.29–5.72 s | **45.46–49.17 t/s** |

- ⇒ **与生产同档（噪声内），45+ 达成**；`pinned` 权重同为 **62.11 GiB**，与 GGUF 的 70.55 GiB 差 8.4 GiB 正是速度差来源。
- 高重复负载：abliterated **60.4–72.0 t/s**（182 tok）vs 生产 **81.3–84.5**（510 tok）——**生成长度不同（182 vs 510），只记读数、不作结论**。
- 行为探针：脏话吐槽与刻薄批评均直出，与 §4.2 一致。
- ⚠ 试点期间生产停机：停 → 加载 30 s → 探针 + 3×2 bench → 恢复；**首次恢复脚本漏删 pilot 容器，生产启动被挤后约 3 分钟**（已恢复 200）。

### 4.6 能力基线 A/B（2026-11-06 · 补 §7-2 的缺口）

**目的**：无审查权重升生产前的**质量门**。**同口径**：同镜像 `0.18.18` · 同 `ngram` / tokenizer · ctx 32768 / 1 slot / KV8 / prompt cache 0 · temperature 0 · `chat_template_kwargs.enable_thinking=false`（实测 `reasoning_tokens=0`）；唯一变量 = checkpoint。

**套件**：19 题确定性判分（数学 5 / 指令 2 / JSON 2 / 代码 4（沙箱执行单测）/ 长上下文 2（约 3k 与 8k 字符）/ 摘要 1 / 翻译 1 / 多轮记忆 1）。运行器 = [capbench.py](../../spec/model-eval/capbench.py)；原始 JSONL = [evidence/2026-11-06_halogen-capbench-prod-vs-abliterated.jsonl](../../spec/model-eval/evidence/2026-11-06_halogen-capbench-prod-vs-abliterated.jsonl)。

| 臂 | 通过 | 唯一失败项 | 备注 |
|---|---|---|---|
| **stock v2 `.hgn`**（8731 生产） | **18/19** | `math-crt`（答 23，正确 17） | 其余全过；单题 0.1–4.8 s |
| **v2-abliterated r2**（8741） | **18/19** | `math-crt`（答 53，正确 17） | 其余全过；耗时同档 |

⇒ **两臂通过集合完全一致，本套件无可测能力差异**。⚠ 不能外推为「能力无损」：公开基准（GPQA / HumanEval+ / LiveCodeBench）、rubric 概念/证明题、真实工具执行、>8k 长上下文与并发**均未测**。

---

## 5. 约束对账（更新 O-182 的三条）

1. **位图命名**：✅ `unsloth-UD-IQ4_XS` 直接通过；0.18.18 无需放宽。其他档（`IQ4_XS` / `Q4_K_M`）**仍未测**。
2. **draft head / tokenizer**：✅ 官方 head 可复用，`drafter_weights_loaded=true`，commit 1.86（无 ngram）。**ngram 表**：✅ 复用可行（`HALOGEN_NGRAM_TABLE` + 只读挂载），但**负收益**（4.3/4.4）⇒ 不作为提速手段。
3. **提速**：❌ abliteration 本身不提速（无提速机制）；但**形态决定速度** —— GGUF 路径约 0.77×（37.9 vs 48.4），换成 **v2 同形态 `.hgn` 后 47.27–47.96 t/s，与生产同档** ⇒ **45+ 达成**；**缺 ngram 不是主因**，`convert` 也不是（无损、不重量化）。

---

## 6. 判定与建议

- **技术判定：可用，且已有与生产同速的形态**。无审查现在有两条路：① GGUF 8741 影子（自由文本 37–38 t/s，仅适合零下载/快速回退）；② **v2 同形态 `.hgn` r2（47.27–47.96 t/s，62.11 GiB 权重，复用现役 ngram/tokenizer）** ⇒ 若要把无审查当可用服务，选 ②。**生产未切换**（8731 仍是审查版 stock v2），切换属显式裁决。
- **不要暴露到局域网/桥接**：引擎无内容护栏，`mm` 只映射 `127.0.0.1`；手机端/飞书桥接未接，也不建议直接接。
- **若保留常驻**：需要显式容量准入（与生产同机不能并存）；r2 磁盘 88.7 GB、内存 `pinned 62.11 GiB`（与生产相同），GGUF 的 93.7 GB 已冗余。
- **下一步（未做，待裁）**：
  1. ~~复用 ngram 表冲 45+~~ **已执行：负收益，关闭**（见 4.3/4.4）。
  2. ~~找 v2 同形态 abliterated / 试 `convert`~~ **已完成**：r2 实测 **47.27–47.96 t/s**；`convert` 经官方文档排除（**无损、不重量化 ⇒ 只省启动 repack，不提速**）。
  3. 权重去留：**已执行（2026-11-06）—— GGUF 93.7 GB 已删除；r2 88.7 GB 保留**。
  4. 若要从「影子」升为「常驻/生产」：**能力基线已补**（19 题确定性 A/B，两臂 18/19 且失败项相同，见 4.6）；升生产仍属**显式裁决**，建议再补 rubric 概念题与公开基准。

---

## 7. 未实测 / 风险

1. GGUF 只测了 `UD-IQ4_XS` 一档；**v2 `.hgn` 只测了 r2 一档**。其他 GGUF 档（RVN `IQ4_XS` / `swift-IQ3_S`）只做过**头部类型解析**，未下载运行；native v2 未试。
2. 行为探针 2 条 + **19 题确定性能力基线 A/B（4.6，两臂 18/19 且失败项相同）**；但**公开基准 / rubric 概念证明题 / 真实工具执行 / 并发未测**，仍不能判断完整的能力损失。
3. **ngram 表复用 A/B 与 v2 同形态 `.hgn` 均已完成（4.3–4.5）**；`convert` 未实跑（官方文档已判无损、不提速）；**长上下文（>32 k）与并发未测**。
4. 试点期间 B 站生产 halogen 停机约 **8–10 分钟**（GGUF 两轮 + v2 `.hgn` 一轮，含探针与 bench）；**其中 v2 轮恢复时脚本漏删 pilot 容器，生产启动被挤后约 3 分钟**（已回 200）；无飞书/手机端请求受影响（未见进行中会话）。
5. 模型自称 `halogen-qwen3.8-flash-next`，客户端无法按 id 区分审查/无审查，**误连风险由端口承担**（生产 8731 / 影子 8741）。

---

## 8. 证据落点

- 权重：`/data/models/gguf/huihui/Qwen3.8-Flash-Next-abliterated-v2-GGUF/unsloth-UD-IQ4_XS/`（3 片 + `qwen38-flash-next-mtp.hgn`）
- **v2 同形态 abliterated**：`/data/models/hgn/abliterated-v2/qwen38-flash-next-v2-abliterated.hgn`（**88,737,777,792 B**，SHA256 `7bbac319851b500639462133085156b4f998dec562f511e65ca1c14d7af5163e`，rev `e7783c5822dfda2785a0f5b435abf54df89fe8ee`；来源 [Quat3rnion 仓库](https://huggingface.co/Quat3rnion/halogen-qwen3.8-flash-next-v2-abliterated)）
- ngram 表：`/data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next/qwen38-flash-next-ngram.hgn`（48G，两轮均只读挂载；`HALOGEN_NGRAM_TABLE` 指定）
- 试点容器：`halogen-uncensored`（GGUF 两轮）与 `halogen-abliterated`（v2 `.hgn` 一轮），**均已删除**
- 生产容器：`halogen`（**已恢复**，`127.0.0.1:8731`，health 200）
- 加载日志逐字（GGUF）：`checkpoint ... GGUF (qwen4exp, file_type 30, 3 shards, 1224 tensors) ... 1166 repacked into 70.55 GiB`
- 加载日志逐字（v2 `.hgn`）：`checkpoint: pinned 62.11 GiB in 149 range(s) in 26.6 s (2.5 GB/s)` · `n-gram table: 47.68 GiB from /ngram/...`
- 吞吐日志逐字：GGUF `mtp 233 tok in 6.50s = 35.85 t/s | 117 rounds, commit 1.77/round`；对照 `mtp 260 tok in 5.37s = 48.42 t/s | 135 rounds, commit 1.73/round`
- 吞吐客户端读数（2026-11-06）：v2 `.hgn` **47.27 / 47.96 / 47.91**（308 tok）；生产同会话 **45.46 / 49.17**（260 tok）；高重复 **60.38 / 71.98 / 71.93**（182 tok）vs 生产 **81.31 / 84.48**（510 tok）
