---
id: research-hermes-retire-free-agent-cli-nous-portal-2026-12-16
type: research
version: 0.2
status: done（2026-12-16 已按方案 1 完成三站 Hermes 完整卸载）
date: 2026-12-16
related: [ADR-0004, ADR-0012]
---

# Hermes Agent 去留评估、免费 Agent CLI 考察与 Nous Portal 免费模型深挖

> **一句话**：三站 Hermes 为闲置约 6 个月的旧安装（A 3.0GB、B 481MB、C 468MB），无进程/服务/cron/运行依赖，最后一次真实使用还是付费 DeepSeek API；Hermes 本体不提供免费 API 额度，但官方 **Nous Portal 有 $0 Free 计划**（仅免费模型、$0 credits、标准限速；当前公开目录仅 `upstage/solar-mini-4-5:free`，名单按周轮换/限时）。结论 = **免费额度不是固定赠额且当前安装未接 Portal，不构成保留理由；建议卸载/归档**；**2026-12-16 已按方案 1 完成三站完整卸载**（见 §3.1）；需要免费模型优先用已装的 opencode（OpenCode Zen 免费模型）或 Antigravity CLI / Copilot CLI / Codex CLI / OpenRouter 免费模型。
>
> **证据分级**：E1 = 本轮站上只读实测（2026-12-16）；E3 = 官方页面/第三方公开资料（已列出来源）；E4 = 推断/待实测（明确标注）。

---

## 0. 结论摘要

1. **存在必要性低**：三站 `~/.hermes` 无运行进程、无 systemd unit、无 hermes crontab；A 站 gateway 自 2026-06-07 stopped，8642 不监听，Docker 无容器；`state.db` 最后真实会话为 2026-06-07/08（DeepSeek 付费 API，估算合计约 $2.37），最后本地会话 2026-05-24/25（localhost:1234 LM Studio）；2026-09-14 仅环境统一验收 `hermes -z`。当前版本 v0.21.1（2026.9.7），而 Hermes Agent 已在 2026-12-08 发布 1.0（第三方信息，未在本机升级）。
2. **是否提供免费 API 额度**：
   - Hermes Agent 本体 MIT 免费开源，**不提供模型 API 额度**；
   - **Nous Portal** 有 **Free $0 计划**：`$0 monthly credits`、`Free models only`、`Standard rate limits`；第三方转述官方 OpenAPI 为 **50 RPM / 500,000 TPM**；免费模型清单**轮换/限时**，并非固定 token 包；付费模型不可用（官方源码按 tier 把付费模型置灰不可选）；
   - 当前站上 Hermes **没有配置 Nous Portal**（`auth.json` providers 为空，credential pool 仅 `custom`/`deepseek`；`config.yaml` 指向本地 `:8080`），所以现安装 **没有产生任何免费额度收益**。
3. **Nous Portal 免费模型现状（2026-12-16 E3）**：官方模型页 Free 列表当前**仅 `upstage/solar-mini-4-5:free`**；官方对比页称 2026-11-10 时 Step 3.7 Flash、Solar Mini 4 曾免费，社区记录 10 月有 stealth `MissingNo`（`stealth/missingno`）限时免费；第三方记录 11 月底还有 LongCat-2.5:Free、Hy4 flash 等，12-05 上架的 stealth/tinsel-alpha 到 12-14 已从公开目录消失 ⇒ **免费名单按周变化，不能当稳定额度**。第三方文章称 Solar Mini 4.5 在 Hermes 的免费窗口持续到 **2027-01-06**（非官方页面，待核实）。
4. **能力/速度/社区反馈**：
   - **Solar Mini 4.5**：Upstage 34B 总参/3B 激活 MoE，512K 输入/128K 输出；厂商宣称 Terminal-Bench 2.1 82.4、SWE-bench Pro v2 Hard 80.4、OfficeQA Pro 69.9、AAII 24.45（150B 以下领先），单 B200 下 474 tok/s（32k 输入/1k 输出）、524K 输入 TTFT ≈14s；第三方实测韩国博客给 271 tok/s / TTFT 1.98s；但独立 Plotly DataAnalyticsBench 仅 31/43（72%，C 级，64 模型中排 51），权重不公开、API-only，**不是前沿大模型替代品**。
   - **MissingNo（限时 stealth，社区测试）**：官方未公布底模/参数/benchmark；262,144 上下文/131,072 输出；社区实操（GoldieBench，2026-10-27）称 `/learn` 建技能很好很快、工具调用快、回复快，但简单小游戏约 5 分钟、编码中等**非前沿水平**，纯文本，免费无公布截止日且可能随时下线/收费。
   - **隐私/条款**：官方 Privacy Policy（2026-11-10）明确会收集 prompts/inputs/outputs/工具交互/使用日志，并可用于/披露给关联方、研究伙伴、模型提供方用于 train/fine-tune/evaluate/improve（Google 用户数据除外）；没有在政策正文看到免费档的显式训练 opt-out。**敏感代码/未发表内容不要走 Portal 免费模型**。
   - **社区信号**：官方模型页把 Solar Mini 4.5 (free) 列在 Daily usage 第 #2（共 349 个模型，2026-12-16 页面），说明免费档使用量大；官方对比页称 Hermes Agent 中 Web Search 在所有 Portal 计划（含免费）免费（Perplexity Fast Search，仅 Hermes Agent，不含裸 API）。Reddit/HN 本轮搜索未返回可引用的一手讨论串（检索索引限制）；公开反馈多来自 2026-10 的独立博客/实测文章，需注意其中部分内容有 SEO/推广属性。
5. **卸载建议**：**建议卸载（或脱敏归档后卸载）**。卸载不影响现有 1214/opencode/claude/Docker/端口服务；需同步清理/注记 [ADR-0012](../../adr/ADR-0012-A站容器栈纳管.md)、[ports.yaml](../../inventory/ports.yaml) 的 8642 条目、[密钥轮换清单](../security/2026-09-13_密钥轮换清单.md) 的 Hermes 分发点；不要保留含明文 key 的 `config.yaml`/`.env`/`auth.json`。**已于 2026-12-16 按方案 1 执行完成，执行记录见 §3.1。**

---

## 1. 三站 Hermes 现状审计（E1，2026-12-16）

| 项 | A 站 | B 站 | C 站 |
|---|---|---|---|
| 版本/安装 | Hermes Agent **v0.21.1 (2026.9.7)**，`.install_method=git`，`~/.hermes/hermes-agent/.venv/bin/hermes` + `~/.local/bin/hermes` shim | 同版本（精简部署） | 同版本（另留 `hermes-agent.old_222400`） |
| 占用 | **3.0 GB**：`hermes-office` 1.2G（其中 node_modules 1.0G）、升级前备份 1.4G、`hermes-agent` 343M、lsp 37M、state.db 22M、sessions 12M、skills 11M、profiles 11M、bin 12M、logs 1.6M | **481 MB** | **468 MB** |
| 运行状态 | 无 hermes 进程；无 systemd unit；crontab 无 hermes；gateway 自 **2026-06-07** stopped；`processes.json=[]`；8642 未监听 | 无进程/服务 | 无进程/服务 |
| 配置 | `model.default=main`、`provider=custom`、`base_url=http://127.0.0.1:8080/v1`、`context_length=131072`；platforms 仅 `api_server`；cron 只有 `.tick.lock`（无任务） | 159B 极简 config | 138B 极简 config |
| 使用痕迹 | `state.db`：12 sessions / 1091 messages。5/24–5/25 本地 LM Studio (`localhost:1234`) qwen3.6/gpt-oss/hermes-4；6/7–6/8 DeepSeek `https://api.deepseek.com/v1` `deepseek-v4-pro`（6 个 session 估算成本合计 **≈$2.37**，`actual_cost_usd` 记 0）；**6/8 之后无真实会话**；2026-09-14 仅环境统一验收（`agent.log`/`errors.log` 最后修改；文档记录 `hermes -z` 返回 `HERMES_OK`） | 无业务痕迹 | 无业务痕迹 |
| 依赖面 | Docker 当前无容器（仅表头）；8888/8642 未监听；`~/searxng` 不存在；`~/.hermes/hermes-agent/docker-compose.yml` 与 `optional-skills/research/searxng-search/` 存在但未运行 | 无 | 无 |
| 凭据面 | `config.yaml`/`.env`/`auth.json` 含明文 key/凭据（Hermes 机制所需；本文不记录值）；`auth.json` providers 为空、credential_pool 仅 `custom`/`deepseek`；密钥轮换清单已登记其明文分发点 | `.env` 极小 | `.env` 极小 |

**判断**：当前安装是历史实验遗留（5–6 月本地/DeepSeek 试用 + 9 月统一验收），**无运行依赖、无业务使用、与 opencode/claude 能力重叠**；`Hermes Agent 1.0`（2026-12-08，第三方报道）又与本机 v0.21.1 差距大；维持成本包括 3.95GB 磁盘、明文凭据面、文档/门禁引用维护。

---

## 2. Hermes 免费 API 额度与 Nous Portal 深挖（E3，2026-12-16）

### 2.1 定性

- **Hermes Agent 本身**：MIT 开源，**不收软件费、不发模型 API 额度**；模型调用由所接 provider 计费，本地模型免费（官方 FAQ）。
- **Nous Portal**：Nous 自有统一推理/工具/云主机订阅网关。官网/Portal 定价表：
  - **Free**：`$0`（pay as you go / "Trying Hermes on free models"）；`Free models only`；`Standard rate limits`；`$0 monthly credits`；不能选付费模型；
  - **Plus $20/月**：$22 credits/月（rollover 上限 $10）、免费+付费模型、400 RPM / 4M TPM（第三方转述）、每日/周/月限额、含 1 个 Hermes Cloud agent（4GB RAM/25GB disk）；
  - **Super $100/月**：$110 credits（rollover $50）；**Ultra $200/月**：$220 credits（rollover $100）。
- **API 形态**：Portal 提供 OpenAI 兼容端点 `https://inference-api.nousresearch.com/v1`，接受 OpenRouter 风格 model ID；**API key 按 token 从 credits 扣费（pay-as-you-go），不消耗计划内含用量**；官方对比页称创建 Portal API key 需在加 credits 或开始计划之后。Free 计划主要通过 Hermes OAuth（`hermes setup --portal`）使用免费模型；免费档直接拿 API key 的路径需实测（见 §5 冲突信息）。

### 2.2 当前 Free 模型清单与轮换（关键）

| 时间/来源 | Free 模型观察 | 说明 |
|---|---|---|
| **2026-12-16 官方 `portal.nousresearch.com/models`（E3，本轮抓取）** | **仅 `upstage/solar-mini-4-5:free`（FREE）**；付费 Solar Mini 4.5 在 90% promo（$0.01/$0.04 per 1M） | 官方模型页"Free Models"当前只有 1 个；All Models 349 个中该免费模型按 Daily usage 排 **#2** |
| 官方 `compare/openrouter`（更新 2026-11-11） | 称 2026-11-10 时 **Step 3.7 Flash、Solar Mini 4 在 Portal 免费、OpenRouter 收费**；建议以模型页 Free 过滤为准 | 证明名单会变，也证明"免费"是限时策略 |
| 第三方（limzero，2026-12） | 免费名单按周增删：11 月底还有 LongCat-2.5:Free、Step 3.7 Flash、Hy4 flash 等；**12-05 上架的 stealth/tinsel-alpha 到 12-14 已从公开目录消失**；当前仅 `solar-mini-4-5:free` | 强证据：免费模型高流动性，不可当固定额度 |
| 社区（GoldieBench，2026-10-27） | 记录当时约 8 个免费模型：MissingNo、LongCat-2.0、Step 5 Preview、Step 3.7 Flash、Ling 3.0、Solar Mini 4 等；MissingNo 为 2026-10-10 宣布的限时免费 stealth 模型（`stealth/missingno`，262,144 上下文 / 131,072 输出，无公布下架日期） | 社区测试所见；当前官方 Free 页已不含 MissingNo（是否仍可通过 API/历史 profile 访问未验证） |
| 第三方（dev.to 2026-12-09） | 称 Solar Mini 4.5 在 Hermes Agent via Nous Portal 的免费期 **到 2027-01-06**；Upstage 90% 发布折扣到 2026-12-15 | 免费档是限时 promo，非永久永久额度；具体截止日需以 Portal 页面/账号为准 |

### 2.3 免费额度政策与使用限制（汇总）

| 维度 | 现状/限制 | 来源/可信度 |
|---|---|---|
| 价格/额度 | Free $0/月；$0 credits；**只能用免费模型**；付费模型不可选 | 官方 Portal/定价表 + 官方 GitHub `models.py`（free tier 仅 free models selectable） |
| 速率限制 | 第三方转述**官方 OpenAPI：50 RPM / 500,000 TPM**；官方页面只写 `Standard rate limits`/`standard rate limits`（Plus 400 RPM/4M TPM）；未见公开的每日/每月免费 token 总额 | 第三方（limzero、tekimobile、risewithvishwas 等）转述；官方未直接展示数字（E3 冲突标注） |
| 请求/Agent 放大 | 免费档 TPM/速率限制按 token 与请求计；Agent 一轮可能多请求（工具调用/重试/压缩），会更快消耗限额；社区报告可能出现中途 token 用尽（对任何免费模型） | 官方限速 + GoldieBench 提示 |
| 支付方式 | 有第三方称 Free 需 Stripe checkout 绑定支付方式（$0 不扣款）；另一第三方称无需信用卡；官方 Portal 仅写 $0；**待实测** | 冲突（free-llm.com vs ai.limzero）；标 E3/未确认 |
| 免费模型期限 | 名单按周/限时轮换；当前 Solar Mini 4.5 免费（第三方称至 2027-01-06）；MissingNo 限时代已过/不确定 | 官方模型页 + 第三方；不可当长期额度 |
| 工具面 | **Hermes Agent 内 Web Search 在所有 Portal 计划（含 Free）免费**（Perplexity Fast Search，仅 Hermes Agent，不含裸 API）；图片/语音/云 Browser 等工具需付费计划；FREE 计划没有 Cloud agent | 官方 compare 页面（2026-11-11） |
| 上下文/输出 | Solar Mini 4.5：524,288 输入 / 最高 128K 输出；MissingNo 记录 262,144/131,072（stealth） | 第三方/社区 |
| 数据/隐私（重要） | 官方 Privacy Policy（2026-11-10）：收集 prompts/inputs/outputs/工具交互/使用日志，可用于/披露给关联方、研究合作方、基础设施/模型提供方进行 **train/fine-tune/evaluate/improve**（Google user data 除外）；政策正文未见"免费档默认关闭训练"承诺（第三方称账号可开 privacy mode，待核实） | 官方隐私政策全文；**敏感数据不要走 Portal 免费模型** |
| 可用性/网络 | 海外服务；需要能访问 Portal/inference-api；官方未给 SLA；免费模型权重不公开（Solar Mini 4.5 API-only，不能下载/自托管/微调） | 第三方 + 官方 Portal/Upstage 信息 |
| 兼容性 | Portal API OpenAI 兼容；Hermes OAuth 接入 `hermes setup --portal` 后可 `/model` 切换；OpenRouter 风格 model ID | 官方文档 |

### 2.4 模型能力与速度（区分厂商宣称/独立测试/社区反馈）

**A. Solar Mini 4.5（`upstage/solar-mini-4-5:free`，当前唯一公开 Free）**
- 规格：Upstage 2026-12-03 发布，34B 总参 / 3B 激活 MoE（34B-A3B），512K（524,288）输入、最高 128K 输出，支持 OpenAI SDK、tool calling、结构化输出、reasoning mode；**权重不公开，API-only/本地部署另议**。
- 厂商宣称 benchmark（E3，厂商自选口径）：Terminal-Bench 2.1 **82.4**、SWE-bench Pro v2 Hard **80.4**、OfficeQA Pro **69.9**、JobBench **54.4**、AAII 综合 **24.45**（称 150B 以下领先，约与 Qwen4-35B 的 25 同级）。
- 速度（厂商，单 B200/单请求）：**474 tok/s**（32K 输入/1K 输出）；最大 524K 输入时 **TTFT ≈14s**。第三方韩国博客实测：**271 tok/s、TTFT 1.98s、端到端 42.49s**（对比 Qwen3.5 等模型；测试环境/负载未详）。
- **独立/反例**：Plotly DataAnalyticsBench（43 个真实 agentic 数据分析任务）Solar Mini 4.5 通过 **31/43（72%，C 级）**、64 个模型中排 **51**（成本 $0.47）⇒ 厂商自选基准的领先不保证在你的任务上领先；适合作为**小而快/长上下文/办公与工具调用**模型，**不适合当通用前沿编码/推理主力**。
- 评价：在免费档中能力/速度/上下文（524K）非常有竞争力，但免费是限时窗口且数据训练条款需注意。

**B. MissingNo（`stealth/missingno`，2026-10-10 宣布限时免费 stealth 模型；当前官方 Free 页未列）**
- 官方未公布底模/参数/benchmark；社区记录 262,144 上下文、131,072 输出；纯文本；限时免费、无公布截止日，可能随时下线/转付费/额度耗尽。
- GoldieBench 实操（Julian Goldie，2026-10-27，非标准化分数）：`/learn` 创建技能"很好很快"；**简单 ping-pong 小游戏约 5 分钟、可用但中等、非 frontier**；**工具调用快**、适合 agent loop；Hermes Cloud 上回复快。AI Profit Boardroom 同型评价：工具调用快、适合 skills/bots、不是前沿编码器。
- 说明：上述是社区/博客单点体验（且部分来源有 SEO/推广性质），**不是严格评测**；不能当稳定 coding 主力。

**C. 社区总体反馈/信号**
- 正面：免费档"永久免费层而非试用赠金"是社区关注点；50 RPM 在免费档中较宽裕（第三方）；官方模型页 Solar Mini 4.5 (free) 日用量 #2；Hermes Agent 中免费 Web Search 是实际差异化工具能力；Official compare 称免费模型在 Portal 上常比 OpenRouter 更早/免费。
- 负面/风险：免费模型**按周消失/轮换**（tinsel-alpha 上线 9 天消失、MissingNo 不确定）；**不是前沿模型**（MissingNo 中等编码、Solar Mini 4.5 独立测试中游）；可能**中途耗尽 tokens**；**隐私默认允许训练**；免费档需接受限速（50 RPM/500K TPM）和可能的支付方式绑定争议；没有免费云 agent；官方免费清单页面是唯一真值，"某博客说永久 3 个免费模型"已过时。
- **社区检索限制**：本轮 Reddit/HN 定向搜索没有返回可引用的一手讨论串；公开反馈主要来自 2026-10 独立博客/YouTube 型评测与第三方目录，存在营销偏差，建议仅作参考、以自己实测为准。

### 2.5 与站内替代方案的对比（免费额度维度）

| 方案 | 免费内容 | 额度/限制 | 速度/能力定位 | 数据/隐私 |
|---|---|---|---|---|
| **Nous Portal Free + Hermes** | Free $0，仅轮换免费模型（当前 Solar Mini 4.5:free；此前 Step3.7/SolarMini4/MissingNo 等限时）；Hermes 内免费 Web Search | 50 RPM/500K TPM（第三方转述官方）；$0 credits；不能选付费模型；免费名单按周变；Solar Mini 4.5 免费至 2027-01-06（第三方） | Solar Mini 4.5 小快/长上下文/办公强、非前沿；MissingNo 工具快、编码中等；需装/升级 Hermes | 政策允许 prompts/输出用于训练/评估（Google 数据除外）；敏感数据不适用 |
| **opencode + OpenCode Zen** | 多个 Free 模型（Space Bunny/LongCat/Step5/Exo/MiMo/Ling/Nemotron/Muse/Jev/Big Pickle 等，部分限时） | 免费模型限时/轮换，具体限速以 Zen 页面为准 | 模型多样，含 Nemotron 3 Ultra（本机当前默认 `opencode/nemotron-3-ultra-free`），已有现成工厂 | 免费模型同样需查隐私；敏感走本地 |
| **OpenRouter 免费模型** | 20+ `:free` 模型 | 20 RPM、50 请求/天；累计充值 ≥$10 后 1,000/天；失败请求也计数 | 模型多，可接 opencode/其他客户端；上下文常小于付费版 | 免费模型训练/数据政策因 provider 而异，需逐个看 |
| **Google Antigravity（CLI+IDE）** | 个人 Free $0：CLI/IDE/app/Python SDK；每周刷新配额 + 每周速率限制；核心 Gemini 4 Hydrogen | 配额按容量/工作量动态，无 BYOK；需 Google 账号；Gemini CLI 个人免费档已于 2026-06-18 停止并迁移至此 | Gemini 4 Hydrogen 属新一代模型；适合作为强免费 coding/agent 补充 | Google 条款（免费计划数据用于改进产品需按 Google 条款评估） |
| **GitHub Copilot CLI** | Copilot Free 计划含有限 AI Credits/自动选模型；CLI 在 Free 计划可用（第三方/文档记录） | 月度额度有限；2026-06 起 AI Credits 计费；具体额度以 GitHub 账号页为准 | 编码场景原生；免费档自动选模型 | GitHub 条款 |
| **OpenAI Codex CLI** | 所有 ChatGPT 计划（含 Free/Go）包含 Codex；Cloud 功能 Free/Go 不含 | 用量限制随计划；Free/Go 额度低于付费；CLI 可用性按 rollout | 取决于账号可用模型；编码主力候选 | OpenAI 条款 |
| **Qwen Code** | CLI Apache-2.0 免费，但 **Qwen OAuth 免费额度 2026-04-15 已停**；现走百炼/OpenRouter/Fireworks/BYOK | 无官方免费额度 | CLI 本身可用；免费模型需外部来源 | 按所选 provider |
| **Qoder CLI** | 200 次/天 Qwen3.7-Max 免费活动 **2026-06-01～06-22 已结束** | 当前无持续免费假设 | — | — |
| **iFlow CLI** | 官网仍在写 Kimi K2/Qwen3 Coder/GLM4.5 免费 | 第三方记录产品 **2026-03-20 停维 / 2026-04-17 关闭**；官网可能滞后 | 不建议纳入（已停服风险） | — |
| **Gemini CLI** | 个人免费档已停（2026-06-18 迁移 Antigravity） | 现主要面向付费 API/Vertex/企业版 | 不再按免费选 | — |
| **Kimi Code** | 付费 Kimi 会员权益（CLI/VS Code 扩展） | 非免费；超额 pay-as-you-go | — | — |

---

## 3. 卸载/归档建议与清理清单（2026-12-16 已按方案 1 执行）

**建议**：当前三站 Hermes **可以卸载**（如果不想为"轮换免费模型"保留旧安装）。若希望保留未来试用 Portal 免费模型的可能性，可**升级到 1.0 后重装**，成本低（官方 install 脚本/命令）。

卸载/归档前确认：
1. 无进程/服务/cron：均无（E1）；
2. 无运行中 Docker/compose 依赖：`docker ps -a` 空、8888/8642 不监听；`~/searxng` 不存在（ADR-0012 仅历史引用）；
3. 清理对象：
   - A：`~/.hermes`（3.0G）、`~/.local/bin/hermes`（shim）、检查 shell rc 引用；
   - B：`~/.hermes`（481M）、`~/.local/bin/hermes`；
   - C：`~/.hermes`（468M，含 `hermes-agent.old_222400`）、`~/.local/bin/hermes`；
   - 可选：`hermes-office`/`hermes-agent.bak*` 单独确认无需保留。
4. 文档/真值同步：
   - [ports.yaml](../../inventory/ports.yaml) 8642 条目移 deprecated 或标注未使用（当前 `configured_but_stopped`）；重生成派生视图；
   - [ADR-0012](../../adr/ADR-0012-A站容器栈纳管.md) 中 `~/.hermes/hermes-agent/...` 路径引用加"已随 Hermes 卸载移除"注记（ADR 历史不改写，仅现状说明）；
   - [密钥轮换清单](../security/2026-09-13_密钥轮换清单.md) 与 `docs/research/2026-09-14_暴露问题调研.md` 等 Hermes 分发点注记清理；若 `.env`/config 有仍有效凭据，先撤销/轮换再删；
   - `cluster.py providers` 将显示 `hermes: absent`；`cluster_secrets` 仅报告不失败；相关 spec/docs 引用加注记即可（历史调研不回改）。
5. 备份：不建议整包保留含明文凭据的 `.hermes`；若要留存，只取脱敏 sessions/skills/配置模板，或加密存放到受控备份位置。

### 3.1 执行记录（E1，2026-12-16，方案 1 完整卸载）

**执行方式**：经 `ops/cluster_ssh.ssh_run`（ADR-0004 唯一 SSH 入口）三站只读 preflight → `rm -rf` 精确路径 → 同会话回读校验；未新增仓库脚本（临时脚本位于 `tmp/`，不进仓）。

| 站 | 删除对象 | 释放空间（`df` avail 增量） | 校验 |
|---|---|---|---|
| A | `~/.hermes`（3.0G）、`~/.local/bin/hermes`（shim）、`~/.config/hermes-desktop`（3.0M，桌面端 WebView 配置/缓存）、`~/.cc-switch/backups/hermes`（12K，Hermes YAML 备份） | **2,861,805,568 B**（≈2.67 GiB） | 全部 `REMOVED_OK`；`command -v hermes` 无输出；`find ~ -maxdepth 4 -iname '*hermes*'` 无命中；1214 `/health` = 200 |
| B | `~/.hermes`（481M）、`~/.local/bin/hermes`、`~/.config/hermes-desktop`（3.0M）、`~/.cc-switch/backups/hermes`（176K）、`~/安装包/hermes-desktop-0.4.5.zip`（131MB） | **471,146,496 B**（≈449 MiB） | 全部 `REMOVED_OK`；无 hermes 命令；唯一剩余命中 = `~/.dsh/sessions/--home-scott-lau-.hermes--`（156K，属 dsh 会话目录，非 Hermes 组件，**保留未删**） |
| C | `~/.hermes`（468M，含 `hermes-agent.old_222400`）、`~/.local/bin/hermes` | **269,037,568 B**（≈257 MiB） | 全部 `REMOVED_OK`；无 hermes 命令；find 无命中 |

**卸载前只读确认（E1）**：三站均无 `hermes` 进程、无 systemd system/user unit、无 hermes crontab、无 `~/.bashrc`/`.profile`/`environment.d` 引用、`8642/8888` 无监听；A 站 Docker 无容器、B/C 的运行容器与 Hermes 无关。

**同步清理/注记**：
- [`inventory/ports.yaml`](../../inventory/ports.yaml)：8642 从 `managed` 移入 `deprecated`（`status: retired`）；8080 `consumers` 去掉 `hermes`；[`docs/派生视图_端口分配.md`](../派生视图_端口分配.md) 已用 `ops/derived_view.py --emit` 重渲染。
- [`adr/ADR-0012-A站容器栈纳管.md`](../../adr/ADR-0012-A站容器栈纳管.md)：v1.1 增加现状注记（文中 `~/.hermes/...` 引用对象已移除，历史决策不改写）。
- [`docs/security/2026-09-13_密钥轮换清单.md`](../security/2026-09-13_密钥轮换清单.md)：hermes 分发点、A 站 Hermes 明文面（死 DeepSeek key、LM Studio key/API_SERVER_KEY）标记为「已随卸载清除」；cc-switch Hermes 备份同删，**无需轮换**。
- `ops/cluster.py providers` 对 Hermes 的探测保持原样（`~/.hermes/config.yaml` 不存在 ⇒ 返回 `absent`），只读无副作用。

**遗留说明**：
- B 站 `~/.dsh/sessions/--home-scott-lau-.hermes--`（156K）是 dsh 在该目录下的历史会话元数据，不属于 Hermes 安装；本轮保留，若需彻底洁净可由用户确认后单删。
- 历史文档（如 `docs/research/2026-09-14_暴露问题调研.md`、`spec/d6-agent-standard/PLUGIN-LEDGER.md` §6）中关于 Hermes 的描述均为当时实况记录，不回改。

---

## 4. 未实测/待确认项

1. **无 Nous Portal 账号**：未实际注册/登录 `hermes setup --portal`，未实测免费档 API key 是否必须绑定支付方式（第三方冲突：需 Stripe 卡 vs 无需卡）；未实测 50 RPM/500K TPM（来自第三方转述官方 OpenAPI）。
2. **免费截止日**：Solar Mini 4.5 免费至 2027-01-06 来自第三方文章（dev.to），官方模型页未标截止日；MissingNo 是否仍可用/何时下线未验证（当前官方 Free 页未列）。
3. **社区一手讨论**：Reddit/HN 定向搜索无返回；GoldieBench/AI Profit Boardroom 等为独立博客/联盟营销可能存在偏向；Solar Mini 4.5 的独立 Plotly 测试与厂商基准差异明显，需以本集群实际任务评测为准。
4. **Hermes 1.0**：2026-12-08 发布信息来自第三方；本机仍是 v0.21.1；升级后 Portal 免费模型流程/CLI 差异未在本机验证。
5. **隐私模式**：第三方称 Portal 账号设置可切换 privacy mode 关闭训练；官方隐私政策正文未见明确免费档 opt-out 描述，需登录后核实。
6. **卸载状态**：✅ 2026-12-16 已按方案 1 完成三站完整卸载（执行记录见 §3.1）；仅 B 站非 Hermes 的 dsh 会话目录保留。

---

## 5. 证据与来源（E3 外部链接）

- Hermes Agent 官方与费用/提供商 FAQ：https://hermes-agent.nousresearch.com/ ，https://hermes-agent.nousresearch.com/docs/zh-Hans/reference/faq
- Nous Portal：https://portal.nousresearch.com/ ，模型页 https://portal.nousresearch.com/models ，对比页 https://portal.nousresearch.com/compare/openrouter ，隐私政策 https://portal.nousresearch.com/privacy
- Hermes 官方 Nous Portal 集成文档：https://hermes-agent.nousresearch.com/docs/integrations/nous-portal
- 第三方免费模型目录/限速转述：https://ai.limzero.com/free/resources/nous-research-portal/ ，https://tekimobile.com/dicas/quanto-custa-hermes-agent/ ，https://risewithvishwas.com/ai_tools_post/nous-portal/ ，https://free-llm.com/api/nous-portal
- Solar Mini 4.5 发布/评测：https://dev.to/tng_thnhnhn_c933ee88b/upstages-solar-mini-45-a-34b-model-that-activates-3b-and-beats-a-552b-giant-on-office-work-8ec ，https://www.flexis.co.kr/blog/upstage-solar-mini-4-5-daum-2026-12 ，https://news.hada.io/topic?id=38646
- MissingNo 社区实测：https://goldiebench.com/blog/hermes-missingno ，https://aiprofitboardroom.com/blog/hermes-missingno/
- 其它 agent CLI 免费政策：OpenCode Zen https://opencode.ai/docs/zen ；OpenRouter limits https://openrouter.ai/docs/api_reference/limits ；Antigravity plans https://antigravity.google/docs/plans ；Gemini CLI 迁移 https://www.npmjs.com/package/@google/gemini-cli ；Qwen Code 免费档停止 https://qwenlm.github.io/qwen-code-docs/en/blog/updates/weekly-update-2026-04-16/ ；Qoder 活动 https://docs.qoder.com/events/qwen-max-daily-free ；OpenAI Codex help https://help.openai.com/zh-hans-cn/articles/11369540-using-codex-with-your-chatgpt-plan ；Copilot CLI/Free https://code.visualstudio.com/docs/copilot/overview ，https://github.blog/jp/2026-02-26-github-copilot-cli-is-now-in-public-preview/ ；Kimi Code https://www.kimi.ai/resources/kimi-code-introduction ；iFlow 停服第三方 https://openi.cn/sites/320248.html

---

## 6. 变更记录

| 版本 | 日期 | 变更 |
|---|---|---|
| 0.1 | 2026-12-16 | 首版：三站 Hermes E1 审计 + 去留建议 + 其他免费 Agent CLI 对比 + Nous Portal 免费模型/额度/限制/能力/速度/社区反馈深挖 |
| 0.2 | 2026-12-16 | 增补 §3.1：按方案 1 完成三站完整卸载（含 hermes-desktop 配置/cc-switch 备份/B 安装包），记录空间释放、校验结果与端口/ADR/密钥清单同步 |
