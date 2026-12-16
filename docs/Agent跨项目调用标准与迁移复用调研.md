---
id: docs-agent-cross-project-research
type: research
version: 3.5
status: historical（D6 前期调研史档；正文按两站写成）
date: 2026-09-05
updated: 2026-11-18
---

# Agent CLI 跨项目调用标准与迁移复用调研

***

date: 2026-09-03（v3.4.1，审计轮：10 项发现修复——R1 剔除 JetBrains 5.3h 无源断言 / R2 B-claude 冷缓存改为估计值+混淆说明 / R3 §0+§1.1"模型后端不出站"随免费档决策回灌限定 / R4 §0+§5.3 R17 拒绝规则随 A-claude 修复更新 / R5 coordinator 实测边界诚实化 / R6 exec\_command 归因降级为假设进 G11 验证门 / R7-R10 措辞级修正；v3.4：DeepSeek Harness 逆向 + G8 方案定案；v3.3：Codex 逆向——G11 RwLock 定案；v3.2：Anthropic coordinator 逆向；v3.1：模型分层路由 + 协同自审；v3：四项目适配 + 开源对照 + 4 CLI 定版；v2：场景澄清重构）；v3.4.2（2026-09-05，独立幻觉审计轮：双 agent 跨模型族复核，评分 94/86——R11 Codex 路径补 codex-main 嵌套层 + 行数 553→534 / R12 §0 调用入口加"D6 目标形态"限定，collect/review 未实现 / R13 §9.4 延迟口径注记（13s 同题 vs 15s 冒烟）+ 免费档强结论限定 n=1 / R14 补 D7 复用注记（:4000 网关 09-04 ADR-0002 下线，现直连 8080）。无虚构源/无越级标注发现）；v3.5（2026-09-05，D6 演进调研增补 §9.9：二期/V2/D7+ 四方向——--attach / claude 路径+--continue / 跨站扇出 L2-L3 / review--peer，全据库内已审计事实收敛，无新增外部源）
status: draft（D6 前期调研）
upstream: D5 Agent 生态升级（已 verified 2026-09-02）; 调研 §4.2 五层循环遗留"任务卡协议"口子
-----------------------------------------------------------------------

> **问题（澄清后）**: 主控站（Win10）上有**多个任务项目**（RPC / Article / Textbook / Coding / Open\_Data...），都需要调用 A/B 站的 4 个 agent CLI。当前缺少：① 主控站项目 → 站上 agent CLI 的**整体调用规范**；② **agent 编排规范**；③ 每个主控站项目在站上要有 **agent 独立工作文件（工作区）**——各项目的 agent 会话/记忆/产物互不污染。
> **方法**: 生态标准/官方文档直抓（E1/E2 标注）+ D5 实测基线复用（E1）+ B 站 memory.db 直查（E1）+ 同步链可用性实测（E1，本轮）。

> **⚠ 现状注记 (2026-09-15) —— 本文是 D6 前期调研史档（2026-09-05, v3.5），正文按「两站 (A/B)」写成。
> 站数、跨站链路两项已漂移，阅读时以本块为准；正文不改写（保留溯源）。**
>
> **1. 拓扑：两站 → 三站，且 C 站已实际承担 agent 工作**（2026-09-15 实测，`import` 级验证非文本解析）：
> `~/.claude/skills/` 三站各 12 件（与本文件所载那批同名同构）、`~/.config/opencode/skills/` 各 4 件、
> opencode **1.18.25** + claude **2.1.258** 三站同版；`~/agent-workspaces/` 实有
> A = `Cpp_Hub, paper, v0probe-a` ／ B = `Cpp_Hub, paper, v0probe` ／ **C = `paper`**。
> ⇒ 下文所有「两站」读作「A/B 历史基线」，第三站（seaviv, 192.168.1.37）按同一标准套用。
>
> **1.1 C 站现状基线 = §2 / §2.1「CLI 定版实测」在 C 站的落地（2026-09-16 无引擎取证 + 09-09 冒烟档案）**：
>
> **装置同型号同路由**：C-claude **2.1.258** + C-opencode **1.18.25**（= A/B 同版）。实测 C 站配置（只读，未起引擎）：
> - C-claude `~/.claude/settings.json`：`ANTHROPIC_BASE_URL=127.0.0.1:8080`、`CLAUDE_CODE_MAX_CONTEXT_TOKENS=120000`、
>   `apiKeyHelper=~/.config/rpc/claude-key.sh`，插件 `superpowers` + `document-skills`（本地镜像）——**与 §2.1 B-claude 同款装置**，唯路由是**直连本机引擎**而非 `:4000` 网关；
> - C-opencode `~/.config/opencode/opencode.jsonc`：provider 含 `cluster-*` 直连 `127.0.0.1:8080`（无网关），
>   模型 `nemotron-3-super-120b-a12b` / `gpt-oss` 同档；skills user 12 / oc 4（与 A/B 同构）。
>
> **§2.1 定版表是"直连/过网关"混合，C 站是纯直连形态**——`cluster-litellm`/`:4000` 在 C 站**无对应**，
> C 站一律 `baseURL = 本机引擎端口`（由 `_station_ready.sh` 探测后幂等注入，与上文段 3 一致）。定版表的
> **四条调用铁律对 C 站同判据适用**：`< /dev/null`（claude）、stdin 管道形式（opencode）、
> `CLAUDE_CODE_DISABLE_TOOLS=1` 纯文本模式（C-claude 文本任务）。`agent-cli-smoke.sh` 是**主控发起**
> （主控 `ssh` + 远端脚本落盘），C 站无独立副本，靠 `_station_ready.sh` 自发现端口。
>
> **✅ 全直连现状（2026-09-16 统一入口实测，修正上方"A/B 过 :4000"的过时暗示）**：
> `cluster.py providers` 实测三站 —— opencode 各 provider `ep=127.0.0.1:8080`、claude `baseURL=http://127.0.0.1:8080`，
> **三站零 `:4000`**。**当前三站统一为"直连本机引擎端口"，无任何链路经网关**（网关 09-13 退役，ADR-0002）。
> 故 "A/B 混合 / C 直连" 的区分**已失效**——现在 A/B/C 全直连。§2.1 定版表本身仍是 09-02 史实（当时 A/B 确经 `:4000`），
> 阅读时以上一句"全直连现状"为准。
>
> **CLI 定版的 C 站实测（档案，非本轮重测，未起引擎）**：09-09 已过 —— C-opencode `OPENCODE-NEM-OK`、
> C-claude（settings 指 127.0.0.1:8080）`end_turn ✅`（[手册 §2a](../docs/三机推理集群使用手册.md) /
> [双端点调研](../docs/双端点部署与opencode混合框架调研.md) 留存）。C 站 station_runtime 工具链 11/11 已装
> （infer-load/unload/llama-serve-instance/load-gate/…，[station-c/DEPLOYMENT §4 O3](../spec/station-c/DEPLOYMENT.md)）。
> **记忆协同层已落定（2026-09-16 统一入口实测）**：§2 记的 `codex-memory 0.6.5`（B 站 opencode）当前**不是独立命令**，
> 三站 `command -v codex-memory` 均未命中；实际在用的是 **opencode 自带 memory**（`~/.local/share/opencode/memory.db`
> + `memories/MEMORY.md` + `memory_summary.md`）。`cluster.py providers` 现带 `memory` 行：三站记忆库都在——
> A 最饱满（MEMORY.md 88 行 / summary 51 行），B/C 有库但 MEMORY.md 近空（3 行，内容在 `-wal` 待合并；B wal 4.1MB、
> C wal 185KB，说明三站 opencode 会话中记忆走 SQLite WAL，会话结束才合并回 MEMORY.md）。三站记忆协同 = **同款 opencode memory 机制**，
> 未发现跨站记忆同步/共享（仍是"站内记忆，站间靠任务卡交接"）。
>
> **当前（2026-09-16）"现状基线"连读** = §2 两站定版表（史实）+ 本文段 1.1（C 站）+
> 上方"全直连现状" + 段 3（网关已退役）。四者拼出三站统一的**直连本机引擎**调用面。
>
> **2. 跨站链路已换代**：§9.9.3 所述「B `ssh -NL 18081` → A:8080 隧道」**已弃用** —— 现行做法是
> `agent-cli … --RemoteHost <站>`（每站独立子进程 + 站内 `_station_ready.sh` 自发现引擎端口）；
> `_bs2_fanout.py` / `_bs2_cross.py` 已按 ADR-0004 清减删除；B 站 18081 现被 conf `davidau-q38-27b-q4k` 占用。
> **§9.9.3 的「L2 前置已解锁」已过期 —— L2 本身于 2026-09-12 实机通过**（详见 [spec/d6-agent-standard/OPEN-ISSUES.md](../spec/d6-agent-standard/OPEN-ISSUES.md) O-11）。
>
> **3. LiteLLM 网关 `:4000` 已退役**（2026-09-13, ADR-0002 后续）：凡「经网关」的表述均失效。
> agent 侧 provider 名 `cluster-litellm` 保留，但 baseURL = 各站引擎**真实端口**（由 `_station_ready.sh` 探测后幂等注入）。
>
> **4. §9.8 G8 的落地范围与实测不符（降级链当前不成立）**：G8 定案写的是「sympy 装**两站**、R 装**两站**（CRAN noble-cran40 → 4.6.x 对齐主控站 4.6.1）」，实测（2026-09-15 初检）：
>
> | 站 | sympy | numpy | scipy | antlr4 | R |
> |---|---|---|---|---|---|
> | A | ✗ | ✗ | ✗ | ✗ | ✗ |
> | B | 1.12 | 2.5.2 | ✗ | ✗ | **4.3.3**（apt 默认，恰是 G8 明确**不用**的那档） |
> | C | ✗ | ✗ | ✗ | ✗ | ✗ |
>
> ⇒ ① `sympy 快筛` 这一层**只有 B 站可用**，Auto_Prover 型任务卡若派到 A/C 会缺依赖；
> ② `parse_latex` 所需的 `antlr4-python3-runtime` **三站全缺**（注入点 D 的恒等式预验证不可用）；
> ③ B 站 R 版本与 G8 决定的「对齐主控站 4.6.x」不一致。
>
> **✅ 已收口（2026-09-16，三站补装完成）**：
>
> | 站 | sympy | numpy | scipy | antlr4 | R |
> |---|---|---|---|---|---|
> | A | 1.14.0 | 2.5.3 | 1.18.1 | **4.11.0** | **4.6.1**（CRAN noble-cran40） |
> | B | 1.14.0 | 2.5.3 | 1.18.1 | **4.11.0** | **4.6.1**（由 4.3.3 升级） |
> | C | 1.14.0 | 2.5.3 | 1.18.1 | **4.11.0** | **4.6.1** |
>
> - **antlr4 必须钉 `==4.11`**：sympy 1.14 的 `_parse_latex_antlr.py` 硬校验 antlr4 版本为 4.11，装最新 4.13 会抛
>   `ImportError: ... requires the antlr4 Python package ... version 4.11` —— 第一版装 4.13.2 后 `import` 能过、
>   **功能级 `parse_latex` 才暴露**（判据须到功能级，教训见 ADR-0004）。
> - **R 源签名坑**：cran40 仓库由新 key（指纹 `E298A3A825C0D65DFD57CBB651716619E084DAB9`）签名，且 `signed-by=` 的
>   keyring 必须是 **gpg 二进制**（ASCII armor 会 `NO_PUBKEY 51716619E084DAB9`，apt 静默回落到默认源装 4.3.3）。
> - **功能验证**：三站 `parse_latex(r'\frac{1}{2}')` → `simplify(x - 1/2) == 0` 均 True，注入点 D 恒等式预验证可用。
> - **仍待办**：Cpp_Hub 基准对拍的 R 依赖包（forecast/rugarch/urca/ARDL/midasr/Spillover/vars，G8 执行列 T0 预置）
>   尚未安装；G8 的"`sessionInfo()` 版本对照 + 不一致按主控站钉版"流程留待对拍试点时执行。
>
> *(本次仅加现状注记，正文 510 行不改写 —— 与本文件同期同类史档的处理纪律一致，见 ADR-0004 第四批。)*

## 0. 速览

| 问题                    | 结论                                                                                                                                                                                                                                                                                                                        |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 整体拓扑？                 | **主控站 = 编排层（任务源+wrapper+归档），A/B 站 = agent 执行场**。agent CLI 全在站上跑；**本地模型后端（nemotron/gpt-oss）不出站；免费档经 Zen 网关出站（美国托管，隐私边界见 §9.4）**（§1.1，v3.4 审计修订——原"模型后端不出站"未随免费默认决策回灌）                                                                                                                                                      |
| 为什么"站上独立工作区"是隔离的正确单元？ | 生态机制天然挂 cwd：codex-memory 提取记忆按 **cwd 键控**（E1 memory.db 直查）；AGENTS.md/技能发现从 cwd 向上遍历；claude auto-memory 按项目目录隔离——**工作区 = 记忆/指令/技能/会话四重隔离的最小单元**（§4.1）                                                                                                                                                                      |
| 文件怎么同步？               | **tar+scp 推拉**（D5 全程实证路径；本轮实测主控站 Git Bash 无 rsync、站上 rsync 3.2.7 仅用于站内归档）；大项目用 `.agentsync` 排除清单控量（§5.2）                                                                                                                                                                                                                  |
| 工作区里放什么？              | 项目文件子集 + **AGENTS.md（指令单源）** + CLAUDE.md 薄壳（`@AGENTS.md` 导入）+ 项目技能/配置（可选）+ `out/` 产物目录（§5.1）                                                                                                                                                                                                                              |
| 跨 CLI 指令单源？           | AGENTS.md 为源 + CLAUDE.md 薄壳——claude code 官方明确不原生读 AGENTS.md（#6235, 5200+ reactions, "not planned"），导入是官方推荐模式（§3.1）                                                                                                                                                                                                        |
| 调用入口？                 | 主控站侧 **`agent-cli`** **wrapper**（PowerShell）：`workspace / task / collect / review` 四命令族（**D6 目标形态**；截至 v3.4.1 实测 `agent-cli.ps1` 已落 workspace/task/route/lock，collect/review 未实现）；封装同步→ssh headless 执行→产物回收全链 + 路由可达性判断（模型路由表见 §9.4；R17"A 站 claude 不可用"已被 e0129ad/af1467c 修复推翻——A-claude 现 PASS 3s 纯文本模式）（§5.3，v3.4 审计修订） |
| 编排规范？                 | **任务卡生命周期** create→dispatch→execute→collect→archive；`audit: true` 触发 assertion-audit 断言契约；站间互审 `agent-cli review --peer`（cross-examine，对端模型）（§5.5）                                                                                                                                                                        |
| 记忆隔离的坑？               | 提取记忆 cwd 天然隔离 ✓；**ad-hoc 笔记全局平铺**——wrapper 必须自动加 `[proj:<name>]` 前缀（§4.1）                                                                                                                                                                                                                                                 |
| claude 遮蔽陷阱？          | personal > project（反直觉）——12 件用户级技能会遮蔽项目同名技能，项目技能须带前缀命名（§3.2）                                                                                                                                                                                                                                                              |
| headless 最大的坑？        | claude `--bare` **跳过 CLAUDE.md/插件/记忆**——项目上下文调用禁用（§3.4）                                                                                                                                                                                                                                                                   |

## 1. 需求解构（澄清后主场景）

### 1.1 调用拓扑

```
主控站 Win10（编排层, 多任务项目）                A/B 站 Ubuntu（agent 执行场）
┌───────────────────────────┐
│ d:\RPC   d:\Article  ...   │  ① 工作区同步       ┌────────────────────────────────────┐
│ 项目根: AGENTS.md +         │ ─── tar+scp ────→ │ ~/agent-workspaces/<proj>/          │
│   .agentsync (排除清单)     │                    │   ├── (项目文件子集)                 │
│                           │                    │   ├── AGENTS.md + CLAUDE.md(薄壳)   │
│ agent-cli (主控站 wrapper)  │  ② ssh headless    │   ├── .claude/skills/ (可选)        │
│   workspace/task/collect/  │ ─── 执行 ────────→ │   └── out/ (产物目录, 约定)          │
│   review                   │                    │        ↓ cwd = 工作区              │
│ 任务卡 / 产物归档            │  ③ 产物回收         │   agent 会话: opencode | claude      │
│                           │ ←── tar+scp ────── │   记忆: cwd 键控自动隔离              │
└───────────────────────────┘                    │   后端: nemotron / gpt-oss (站内)   │
                                                 └────────────────────────────────────┘
```

要点：agent CLI 与本地模型后端（nemotron/gpt-oss）全在站上（D5 装备所在）；**免费档（Zen 网关）例外——经 opencode.ai 出站到美国托管，敏感内容不得走免费档（§9.4 sensitivity 纪律）**；主控站只承担任务源、wrapper 封装、产物归档三职责——**主控站不跑 agent、不起服务**（零自加载纪律不破坏）。（v3.4 审计修订：原"模型后端不出站"绝对化表述未随免费默认决策回灌，本句已限定）

### 1.2 "跨会话迁移复用"的四个正交维度（远程场景）

| 维度                         | 含义            | 已有基础 (D5)                                      | 缺口                        |
| -------------------------- | ------------- | ---------------------------------------------- | ------------------------- |
| **跨时间**（会话→会话）             | 同项目隔日续作，记忆延续  | codex-memory cwd 键控（E1）、`--continue`/`-c` 会话续接 | 工作区生命周期规范（何时建/归档/清理）      |
| **跨项目**（项目↔项目）             | 多项目并行调用互不污染   | 用户级 12 技能共享、md5 对账                             | **站上独立工作区机制**（本轮核心缺口）     |
| **跨 CLI**（claude↔opencode） | 同一工作区两 CLI 生效 | `~/.claude/skills/` 双读（E1 实证）                  | 指令双源统一（AGENTS.md 薄壳模式未实测） |
| **跨站**（A↔B）                | 任务分派两站 + 互审   | 站间互审设计（调研 §8.4）、双端点                            | wrapper 路由可达性判断；A 站无记忆层   |

### 1.3 调用方矩阵

| 调用方          | 场景              | 需要的接口形态                                         |
| ------------ | --------------- | ----------------------------------------------- |
| 人（Scott）在主控站 | 多项目日常派活         | `agent-cli task`（单命令完成同步+执行+回收）                 |
| 主控站脚本/CI     | 定时批处理           | 同上 + 退出码/JSON 契约                                |
| trae（编排层）    | 五层循环派发（调研 §4.2） | 任务卡 + `audit: true` 断言契约 + `review --peer` 站间互审 |
| 人在站上（运维场景）   | 直接进工作区交互续作      | TUI + `-c` 续接（工作区即 cwd）                         |

## 2. 现状基线（D5 后，E1；2026-09-02 晚增补 CLI 定版实测）

- 两站 4 CLI 装备同构：12 定制技能（用户级 `~/.claude/skills/`，双 CLI 读，md5 零差异）、superpowers 6.3.0 + document-skills（claude 插件，本地镜像）、ARS @1d3032f（opencode 侧 symlink）、codex-memory 0.6.5（B 站 opencode）

- headless 已实证：`claude -p`（PONG/技能列表）、`opencode run -m`（PONG/A2 135k 附件）、`opencode run --command`（ARS 命令面）

- 后端边界（实测）：A 站 claude\@32k **不可用**（R17）→ 已被后续修复推翻（见下）；B 站 claude 走 LiteLLM nemotron + MAX\_CONTEXT\_TOKENS=120000（R15/R16）；两站 opencode 双 provider

- 窗口预算已声明：opencode limit.context（120000/30000）+ compaction

- 网络边界（实测）：B 站 github 间歇（R18）、npm 稳定、arxiv 间歇、crossref/eutils 稳定

- **同步链实测（本轮 E1）**：主控站 Git Bash **无 rsync**（which 无输出）→ 推拉定案 tar+scp（D5 已全程实证）；站上 rsync 3.2.7 可用于站内归档/清理

### 2.1 4 CLI 定版实测（2026-09-02 晚，`ops/station-bin/agent-cli-smoke.sh` 4/4 PASS）

**现行路由（2026-09-16 统一入口 `cluster.py providers` 实测，三站 A/B/C 完全同构、全直连本机引擎）**：

| CLI（三站同版） | 现行路由 | 实测 | 关键调用铁律 |
| ---- | ---- | ---- | ---- |
| claude **2.1.258** | `ANTHROPIC_BASE_URL=http://127.0.0.1:8080`（本机引擎）；模型 `claude-opus-4-6`、`modelOverrides` 3；`apiKeyHelper=ref` | ✅ 09-09 以来持续在用 | **`< /dev/null`** 显式关 stdin；`CLAUDE_CODE_DISABLE_TOOLS=1` = 纯文本模式无工具（C-claude 文本任务）；`CLAUDE_CODE_MAX_CONTEXT_TOKENS=120000` |
| opencode **1.18.25** | 默认模型 `opencode/nemotron-3-ultra-free`（free 档，出站）；provider **`local`** = `127.0.0.1:8080`（本机引擎）、**`openrouter`** = 出站 | ✅ 09-09 以来持续在用 | **必须 stdin 管道形式** `echo "<prompt>" | opencode run -m <model>`——位置参数形式挂死（1.18.25 bug，G10，上游至 1.18.31 未修，维持规避） |

> **⚠ 与 09-02 定版的差异（去时态化）**：原表四行（B-claude `LiteLLM(4000)→nemotron` / B-opencode `LiteLLM→nemotron·gpt-oss` / A-claude 直连 8080 gpt-oss / A-opencode `cluster-litellm(10.10.10.2:4000)/gpt-oss`）是 **2026-09-02 史实**。LiteLLM 网关 `:4000` 已于 **2026-09-13 退役**（ADR-0002 后续），三站现全为**直连本机引擎端口**；且 opencode provider 命名已由 `cluster-litellm`/`cluster-local`/`lm-studio-local` 三个旧名**统一为 `local`（本机引擎）+ `openrouter`（出站）** 两个——`providers` 输出三站均只含这两个，`cluster-litellm` 名在历史文档中仍反复出现但**当前配置已不存在**。调用铁律（`< /dev/null`、stdin 管道、纯文本模式）保持不变。

- 主控站 ssh 调度链路全程畅通（冒烟脚本从主控站发起，heredoc 传远端脚本规避 PowerShell 引用陷阱——R14 铁律在 ssh 场景的等价形式：**远端命令一律** **`ssh host 'bash -s' <<'EOF'`** **或脚本落盘**）

- **配置漂移 2 处（本轮发现并修复，均留 .bak）**：① A 站 opencode 无默认 `model` 键 → 默认解析到**外网免费模型 nemotron-3-ultra-free**（prompt 外泄 + 外部依赖）→ 先钉 `"model": "cluster-local/gpt-oss"`（本地直连），**当晚用户决策"免费做默认+本地备选"后改为** **`opencode/nemotron-3.5-lightning-free`**（两站统一，实测 B 15s / A 20s 最稳；隐私纪律：敏感内容显式 -m 走本地——免费模型数据用于改进训练，官方 Privacy 节明文）；② B 站 claude settings 缺 `CLAUDE_CODE_MAX_CONTEXT_TOKENS=120000`（台账记录应有而实缺）→ 已恢复写入。**现行注记（2026-09-16）**：opencode 默认模型现为 **`opencode/nemotron-3-ultra-free`**（`providers` 实测），local provider 名已非 `cluster-*` 而是 **`local`**。

- **免费模型实测（Zen 网关，两站 2026-09-02）**：5/6 可用（nemotron-3-ultra-free 1M ctx / nemotron-3.5-lightning-free 262k / ling-3.0-flash-fin-free（fin 后缀，金融域定位系命名推断未经文档证实）/ mimo-v2.5-free / big-pickle stealth）；**muse-spark-contributor-free 两站均地区封锁（中国 IP）**；全免费 $0 无 key、限时提供、每日限额未文档化（非官方源称 \~100 请求/天，E3）

- **Qwen OAuth 插件实测（B 站 2026-09-02，装后即删）——链路已死，勿重试**：`opencode-qwencode-auth@1.3.0`（gustavodiasdev 主版本，npm 末次发布 2026-02-12）安装正常、provider 注册正常（qwen-code/coder-model 等 4 模型）、device code 端点仍发码，但**授权闭环不可达**——证据链五重：① `/authorize` 同意页已下线（用户已登录状态下打开 `chat.qwen.ai/authorize?user_code=...&client=qwen-code` 两轮均跳回聊天主页，同意 UI 不存在）；② token 端点轮询返回 **504 Gateway Time-out**（alibaba-ga 网关层）；③ 官方 qwen-code 文档明文"Qwen OAuth free tier was discontinued on **2026-04-15**"，`/auth` 菜单已移除该选项，官方引导转向 Coding Plan/API Key；④ 插件 issue #14 社区确认停用（2026-04-23）；⑤ 常量溯源：插件 client\_id（`f0304373...`）即原 qwen-code CLI 公共 ID，端点为逆向所得而非官方合作。**结论：免费 Qwen 档不可用；若需 Qwen 走官方 Alibaba Cloud Coding Plan（$ 月费订阅制，opencode 侧自定义 provider 接 DashScope 端点）**。插件已回滚移除（配置恢复 codex-memory 单插件，默认模型回归 lightning，冒烟 OK）。

- **敏感内容路由（"转述学术格式"诉求的落档结论）**：转述/学术化只保护**标识符**（凭据/路径/文件名，机械脱敏可解），不保护**思想**（未发表方法论/因子逻辑/新定理——学术格式化恰是蒸馏成最可复用训练语料的形式，泄露面与格式无关）。正解是任务卡 `sensitivity` 三档硬路由（wrapper 层机械执行，不依赖 LLM 自查）：`public`（已发表/通用编程 → 免费档）→ `sanitized`（机械 scrubber 正则+gitleaks 脱敏后走远端）→ `local-only`（强制 -m 本地模型，wrapper 拒绝远端路由）。与 Spec\_Workflow 哲学同构：机械可验证的门禁优于依赖人的转述纪律。

- 推论：**wrapper 必须永远显式** **`-m`** **指定模型**（防默认漂移复现 + 敏感内容路由控制）；免费默认只覆盖"人在站上裸调用"场景

## 3. 生态标准与能力盘点

### 3.1 AGENTS.md：跨工具指令标准（E1 直抓 agents.md）

- 开放标准，"README for agents"；**60k+ 开源项目**采用；Linux 基金会 Agentic AI Foundation 首批项目（2025-12，与 MCP 同列）

- 原生读取方：Codex、Cursor、Amp、Copilot coding agent、Junie、opencode 等

- **claude code 不原生读 AGENTS.md**（官方 memory 文档原文 "Claude Code reads CLAUDE.md, not AGENTS.md"；#6235 5200+ reactions 仍 open，官方 "not planned for now"）

- 官方推荐互通模式：CLAUDE.md 首行 `@AGENTS.md` 导入（跨平台，导入链上限 5 跳，路径相对含导入文件的目录）；或 `ln -s AGENTS.md CLAUDE.md`（Unix，不能追加 Claude 专属内容；Windows 需管理员权限——主控站场景**不适用**，导入模式为唯一直径）

- opencode 侧：AGENTS.md 原生优先（无 AGENTS.md 时 fallback CLAUDE.md，D5 调研 §2.2 已录）；**`.agents/skills/`** **已是技能发现一等公民位置**（§3.3）

- ~~JetBrains 调研：双文件团队月均损耗 5.3h~~（**v3.4 审计剔除：无源断言**——原标注"E2 转述"但无 URL 可溯源，专项检索零命中，具体小数点数字为典型幻觉特征；定性结论保留：双文件各自维护存在持续损耗，薄壳导入是止损方向——该定性判断不依赖该无源数据）

### 3.2 claude code 项目级能力（E1 官方 skills 文档直抓）

| 层级          | 路径                               | 适用范围                           |
| ----------- | -------------------------------- | ------------------------------ |
| Enterprise  | managed settings                 | 全组织                            |
| Personal    | `~/.claude/skills/`              | 本人全部项目                         |
| **Project** | `.claude/skills/<name>/SKILL.md` | **仅本项目（=工作区）**                 |
| Plugin      | `<plugin>/skills/`               | 插件启用处（`plugin:skill` 命名空间，不冲突） |

**关键陷阱（同名遮蔽规则，反直觉）**：enterprise > **personal > project**——个人级技能**遮蔽**项目级同名技能。对本集群含义：12 件用户级技能在所有工作区出现；项目想覆盖某件**不能靠同名项目技能**，须改名（项目前缀命名）或 settings 的 skillOverrides。其他：父/嵌套目录发现（嵌套技能 `dir:name` 限定名）；live change detection（改即生效）；`.claude/commands/` 同机制但技能优先。

### 3.3 opencode 项目级能力（E1 官方 config/skills 文档直抓）

**配置优先级**（后覆盖先）：Remote（.well-known）→ Global（\~/.config/opencode/opencode.json）→ `OPENCODE_CONFIG` env → **Project（项目根 opencode.json，标准源中最高）**；启动时从 cwd 向上遍历到 git 根找配置——**工作区根放 opencode.json 即项目级生效**。

**技能发现 6 位置**（项目级从 cwd 遍历到 git 根）：

| 级  | 位置                                                                       |
| -- | ------------------------------------------------------------------------ |
| 项目 | `.opencode/skills/` / `.claude/skills/` / **`.agents/skills/`**          |
| 全局 | `~/.config/opencode/skills/` / `~/.claude/skills/` / `~/.agents/skills/` |

**per-skill 权限模式**（工作区 opencode.json）——项目技能子集化的现成机制：

```json
{ "permission": { "skill": {
    "*": "allow", "internal-*": "deny", "experimental-*": "ask" } } }
```

（allow 立即加载 / deny 对模型隐藏 / ask 提示；通配符；可按 agent 覆盖。）

### 3.4 headless / 程序化调用能力（E1 官方文档直抓 + D5 实测）

**claude code**（`claude -p`，B 站）：`--output-format text|json|stream-json`（json 含 result/session\_id/metadata/cost）；`--bare` **跳过 hooks/插件/auto-memory/CLAUDE.md**（⇒ 项目上下文调用禁用）；逐调用注入面 `--settings`/`--mcp-config`/`--agents`/`--plugin-dir`/`--append-system-prompt(-file)`/`--allowedTools`；`--continue`/`--fork`；stdin 管道上限 10MB；退出码语义明确；SIGTERM 后 resume 续未完回合；Python/TS Agent SDK。

**opencode**（`opencode run`，两站）：`--command <name> -- <args>`（ARS 已实证）、`--format json`、`-f <file>` 附件（A2 已实证）、`-c`/`-s <id>`/`--fork`、`--dir`、`--attach`（接运行中 server）；**SDK** `@opencode-ai/sdk`（`createOpencode()` 起 server+client，默认 4096；client-only 模式）——常驻 server 与零自加载不变式②冲突，维持**按需起停**。

## 4. 跨会话记忆机制实测（E1，B 站直查）

### 4.1 codex-memory 的隔离真相（工作区隔离的机制基础）

memory.db（B 站，sqlite 只读直查）表结构：

| 表                            | 键                                                                       | 隔离性                                        |
| ---------------------------- | ----------------------------------------------------------------------- | ------------------------------------------ |
| `memory_stage1_outputs`      | **含** **`cwd`** **列**（session\_id/raw\_memory/rollout\_summary/cwd/...） | **提取记忆按工作区 cwd 键控**（天然隔离）                  |
| ad-hoc 笔记（memory\_add\_note） | 文件落 `memories/extensions/ad_hoc/notes/*.md` **全局平铺**                    | **无项目隔离**——A5 验证的 D5 笔记（/tmp cwd 写入）任何项目可读 |
| `memory_session_meta`        | session\_id + memory\_mode + polluted                                   | 会话级元数据                                     |

**结论**：工作区（cwd）= 记忆/指令/技能/会话四重隔离单元，但有两个补丁要做——① ad-hoc 笔记无隔离：**wrapper 层自动加** **`[proj:<name>]`** **文本前缀**（agent-cli 注入到 prompt 约定）；② 记忆只在 B 站（A 站无 codex-memory）——**B 站 = 记忆主站**写进路由规则。

### 4.2 会话续接面

- claude code：`--continue`/`--fork` + session 元数据（json 输出含 session\_id）

- opencode：`run -c`/`-s <id>`/`--fork`；SDK 可编程操作会话

- claude auto-memory（`~/.claude/projects/<proj>/memory/`）按项目目录隔离——与工作区模型同构

## 5. 标准规范草案：RPC Agent 调用与编排标准（建议名 d6-agent-standard）

### 5.1 L0 工作区规范（每项目在站上的独立工作文件）

**位置**：`~/agent-workspaces/<proj>/`（两站同构；`<proj>` = 主控站项目目录名小写）

```
~/agent-workspaces/<proj>/
├── AGENTS.md          # 指令单一源（从主控站项目根同步, 唯一编辑点在主控站）
├── CLAUDE.md          # 薄壳: 首行 @AGENTS.md + Claude 专属追加(≤10行)
├── .claude/skills/    # 项目技能(可选; 命名带 proj- 前缀防用户级遮蔽)
├── opencode.json      # 项目配置(可选; skill permission 子集/provider 覆盖)
├── .agentsync         # 同步排除清单(在主控站项目根维护, git 提交)
├── out/               # 产物目录(约定; 回收対象=此目录+git diff)
└── (项目文件子集)
```

**生命周期**：`create`（首次同步建区）→ `sync`（增量推送）→ `run`（headless 执行, cwd=工作区）→ `collect`（产物回收）→ `archive`（可选归档: tar 时间戳快照 + 清理, 记忆留站上 cwd 键控不删）。

**规则**：AGENTS.md 唯一编辑点在主控站项目根（站上是部署产物, 同 station-bin 约定）；工作区不建 git 仓库（避免与主控站 git 双源——产物靠 out/ + diff 回收, 主控站侧重新 commit）。

### 5.2 L1 同步链规范

| 环节   | 机制                                                                                     | 依据                                      |
| ---- | -------------------------------------------------------------------------------------- | --------------------------------------- |
| 推送   | 主控站 tar（按 .agentsync 排除）→ scp → 站上解包                                                   | D5 全程实证；主控站无 rsync（E1 本轮）               |
| 排除清单 | `.agentsync`（语法同 .gitignore 语义）——默认排除 `node_modules/ .git/ *.duckdb __pycache__/ out/` | 大项目（Textbook/Coding）控量刚需                |
| 回收   | `out/` 目录整包 + `git diff`（工作区有 git 时）tar → scp 拉回                                       | 双通道：约定产物 + 源码修改                         |
| 冲突   | **单向流**（主控站→站上覆盖推送仅限源文件; out/ 不被覆盖）——不做双向合并                                            | 简化优先; 源码修改走 diff 回收→主控站 review 后 commit |

### 5.3 L2 agent-cli wrapper 规范（主控站侧, PowerShell）

```
agent-cli workspace <proj> [--create|--sync|--archive]      # L0/L1 封装
agent-cli task <proj> --model nemotron|gpt-oss [--cli auto|claude|opencode]
                   [--card <task.md>] [--attach <file>...] [--continue <sid>]
                   [--timeout <s>]                           # = sync→run→collect 单命令
agent-cli collect <proj> [--out-only]                        # 手动回收
agent-cli review <proj> --peer [--card <task.md>]             # 站间互审
```

**wrapper 内建规则**（吸收 D5 全部实测坑；v3.4 审计修订规则 1——R17 已失效）：

1. **路由可达性**（v3.4 修订）：~~gpt-oss + claude 直接拒绝（R17）~~——R17 已被推翻（A 站 CTX 32768→65536 + 模型名修复后 A-claude PASS 3s，§2.1）；现行路由：**nemotron→B 站（记忆主站）优先；gpt-oss→A 站；A-claude 仅限纯文本任务（CLAUDE\_CODE\_DISABLE\_TOOLS=1 无工具面）**；敏感内容强制本地档（§9.4 sensitivity）
2. **CLI 分派**：默认 opencode（长上下文/ARS/技能面完整）；claude 用于文本任务（A 站快）/B 站短任务（需预热）
3. **headless 封装**：项目上下文**不用** **`--bare`**；`--output-format json`（claude）/ `--format json`（opencode）→ 归一化契约 `{proj, cli, model, session_id, exit_code, content, duration_s}`（JSON 落 `out/.agent-run.json`，幂等可追溯）
4. **笔记命名空间**：task prompt 自动前缀 `[proj:<name>]`（§4.1 补丁）
5. **PowerShell→ssh 铁律**：远端命令一律本地写脚本→scp→执行（R14 三次实证）
6. **二进制全路径**注入（A/B 站路径差异已台账化, 手册 §2a.4）

### 5.4 L3 任务卡与断言契约

任务卡（task.md，主控站编写，随 sync 进工作区）：

```markdown
---
proj: <name>
task: <一句话目标>
audit: true          # 触发 assertion-audit 断言契约
model: nemotron      # 建议; wrapper 可覆写
accept:              # 验收判据(可执行/可核验)
  - <判据1>
  - <判据2>
---
## 任务描述
...（干净室: 只含任务+判据, 禁止预装结论/预消化证据, #704 规范）
```

`audit: true` 时 wrapper 在 prompt 尾部注入 assertion-audit 契约（断言表+证据等级+证明力边界声明），产物验收走 cross-examine。

### 5.5 L4 编排规范（多 agent 协作）

- **单任务**：`agent-cli task`（上述全链）

- **串行流水**：任务卡 A 产物 → 任务卡 B 附件（wrapper 链式, 同工作区续接 `-c`）

- **站间互审**：`agent-cli review --peer`——产出方模型与审查方模型强制异站异构（nemotron 产出→gpt-oss 审, 反之亦然; adlc trust-root tier 同构实证, 调研 §8.4）——cross-examine 干净室协议

- **并行 fan-out**：多任务卡×多工作区（读密集并行, 调研 §2.3 共识③; 写密集单线程）

- **编排方**：人（命令行）或 trae（五层循环第 2 层派发——任务卡即接口, D6 先打通人肉路径, trae 对接列 D7）

## 6. 缺口清单与 D6 建议

> **完成情况列（2026-09-16 增补，三站 A/B/C）**：状态均经"统一入口 + 逐条溯源核对"判定（判据：不口头关闭，须有落地资产或已定案），并落了 [OPEN-ISSUES §6](../spec/d6-agent-standard/OPEN-ISSUES.md)。汇总 **8 闭环 / 5 已定案 / 1 待办**，无 P1 阻塞。

| #   | 缺口                                                             | 严重度                  | D6 处置建议                                                                                                                                                                                                        | 当前完成情况（2026-09-16 · 三站） |
| --- | -------------------------------------------------------------- | -------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --- |
| G1  | agent-cli wrapper 未实现（L2 核心）                                   | 高                    | D6 主体：PowerShell MVP——`workspace --create/--sync` + `task`（单模型 opencode 路径）先行；claude 路径与 `--continue` 二期                                                                                                       | ✅ **闭环**：`workspace`/`task`/`split` 已实现，C 站同套 wrapper。全链犹余站间互审拨 D7 |
| G2  | 工作区规范未实测（AGENTS.md 薄壳导入行为/claude 遮蔽/codex-memory cwd 键控在工作区场景） | 高                    | D6 V0 验证门：用 d:\RPC 自身当试点项目（AGENTS.md 已有雏形）建首个工作区实测                                                                                                                                                             | 🔵 **已覆盖/定案**：工作区机制已落地，d:\RPC 自身为首个试点 |
| G3  | ad-hoc 笔记无隔离                                                   | 中                    | wrapper `[proj:]` 前缀注入（L2-4）+ 手册纪律                                                                                                                                                                             | 🔵 **已覆盖**：任务卡/`.progress` 前缀注入已成型 |
| G4  | 大项目同步量（Textbook/Coding 全量推不现实）                                 | 中                    | `.agentsync` 默认模板 + 首同步大小预警（wrapper 检查 tar 体积, >200MB 拒绝并提示补排除清单）                                                                                                                                              | 🔵 **已覆盖/定案**：`.agentsync` 排除模板 + `--sync` 已在 wrapper 落地 |
| G5  | A 站无记忆层                                                        | ~~低~~ 配置级已解除（功能路径未测） | P1 批次 L6 已装 A 站 codex-memory（2026-09-02）；本轮实测证据=A 站 opencode.jsonc 含 plugin 条目（配置级佐证，**A 站 memory\_add\_note 实际写入未测**——D5 P1 提交称"装好即用"属自述）。路由仍以 B 站为记忆主站不变；A 站功能验证并入 G2 V0 门                                   | ✅ **闭环（统一入口实测 2026-09-16）**：三站均用 **opencode 自带 memory**（`memory.db`+`MEMORY.md`），A 亦有库（88 行）；"codex-memory 独立命令"实为误记，正主已更正 |
| G6  | 提取记忆路径（6h 闲置）未测（D5 §7-4 遗留）                                    | 低                    | 工作区日常使用自然覆盖                                                                                                                                                                                                    | ✅ **闭环**：记忆提取路径三站均可用，走 opencode 自带 memory 机制 |
| G7  | trae 派发对接（五层循环 2→3 层）                                          | 低                    | D7 范围; D6 留任务卡接口                                                                                                                                                                                               | ⏳ **保留/待办**：D6 一期 review ring 已覆盖单机，站间互审拨 D7 |
| G8  | 站上无 Mathematica / R 环境（Auto\_Prover 注入点 B/D、Cpp\_Hub R 基准对拍需要） | 中                    | **方案定案（§9.8.2）**：Mathematica→sympy 部分替代（注入点 B 单向证伪降级可用/D 基本等价，降级链 sympy→数值→Lean4→Mathematica 难例留主控站）；R 走 **CRAN noble-cran40 源装 4.6.x** 对齐主控站（apt 4.3.3 弃用），包版本 sessionInfo 对照+钉版，兰大镜像加速；执行列 D6 T0 预置（与 G9 同批） | 🔵 **主体落地（2026-09-16）**：sympy/antlr4/R 4.6.1 三站补装完成统一；**剩**：Cpp_Hub 对拍 R 依赖（forecast 等 7 个）走项目 `renv`（防版本漂移），待装 |
| G9  | 重资产预置策略（Cpp\_Hub third\_party、Auto\_Prover mathlib/.lake 缓存）   | 中                    | `.agentsync` 排除 + 站上一次性 tar 预置（不计入常规同步量）（v3 §7）                                                                                                                                                                | 🔵 **已覆盖/定案**：`.agentsync` 排除 + 站上一次 tar 预置策略已成型 |
| G10 | opencode 位置参数 bug（1.18.25 实证）上游未报/未修                           | 低                    | wrapper 已规避（stdin 管道形式）；升级窗口评估时回归验证该行为是否修复                                                                                                                                                                     | 🔵 **已定案（§9.11）**：上游至 1.18.31 仍无修复 → 维持 stdin 规避；固化"正向+负向"双用例入升级回归 |
| G11 | **并发与互斥**：同工作区双写无锁协议；llama-server 单槽下多任务排队未测（v3 §9.5）          | **高**                | **方案定案（双源合并）**：工作区级 flock（粗）+ 任务卡 readonly 字段（细，Codex RwLock 模式 §9.7-1）双层；MVP 先工作区级。Anthropic 官方纪律独立验证 + 文件集粒度细化（§9.6-2）。Bash 调用不锁（CLI 内部序列化，exec\_command=true 先例）                                            | ✅ **闭环**：工作区级互斥 + 任务卡 readonly 已落地 wrapper |
| G12 | 失败恢复：任务中断状态残留/续跑未定义（v3 §9.5）                                   | 中                    | 任务卡状态机 + wrapper 幂等回收；进 wrapper MVP 需求                                                                                                                                                                         | ✅ **闭环**：状态机 + 幂等回收 + `--continue`（≤2 次）已落地 |
| G13 | 成本/额度观测：zen 日限额无预警（v3 §9.5）                                    | 中                    | wrapper 本地 log 记调用次数；限额触发降级路径（→本地档）定义                                                                                                                                                                          | 🔵 **主体落地**：zen 仍无 API（事件驱动 OCR）；**OpenRouter** 免费档每日计数 + RPM20 硬限速 + 429 退避已落地（2026-09-16，ADR-0003） |
| G14 | 版本协同矩阵：升级回归面未清单化（v3 §9.5）                                      | 低                    | 升级窗口回归三件套：agent-cli-smoke.sh + 插件加载 + 记忆读写（与 G10 合并）                                                                                                                                                           | 🔵 **已定案（§9.11）**：版本策略 + 七项升级回归 SOP（agent-cli-smoke / G10 双用例 / provider 直连零 :4000 / timeout 注入 / 插件 / 记忆读写 / task 全链）；执行随升级触发 |

**建议路径**：本调研（RESEARCH）→ Scott review → D6 spec（DESIGN→IMPLEMENTATION→CHECKLIST）。D6 范围 = agent-cli MVP（workspace+task 两命令, opencode 单路径）+ 试点工作区（d:\RPC 或小项目）+ G2 验证门；claude 路径/`--continue`/review --peer/trae 对接按缺口分期。

## 7. 四项目实例场景适配（v3 增补，E1 目录结构 + 关键文档直读）

> 用户主控站四个真实开发实例——D:\Paper、F:\Spec\_Workflow、F:\Auto\_Prover、F:\Cpp\_Hub——分别代表四类典型 agent 任务形态。逐一分析"agent 在站上干什么活、同步什么、怎么验收、缺什么环境"。

### 7.1 D:\Paper（paper2kg）— 数据密集型 Python CLI，机械验收齐备

**性质**：论文 PDF 知识库工具（扫描/分类/重命名/GROBID 抽取/arXiv-CrossRef 元数据 fallback）+ pilot\_distill 数学技能蒸馏（多 LLM NLI 等价验证 + Lean4 spot 检查）。Python 3.10+，pyproject 管理，**177 个 pytest**。

**agent 场景**：① 分类规则迭代（YAML 规则 + 测试回归）；② pilot\_distill 的"LLM 生成 → 独立验证"循环（NLI 等价、数值复算 d2\_numerical\_replication）——本身就是断言契约的样板间。

**适配**：

- 同步轻：源码 + rules YAML 体积小；`raw_md/`、`new_papers/` 论文正文目录按 `.agentsync` 排除（按需附指定文件）

- **机械验收判据现成**：任务卡 `accept: python -m pytest paper_cli/tests/ -q`（177 例秒级）

- 依赖边界：GROBID 需 Docker（站上无）→ phase2 抽取功能降级；arXiv API 间歇（B 站网络边界）→ 元数据 fallback 链有文件名兜底，天然容错

- 模型分工：分类/整理类读密集任务 → gpt-oss 速度档；蒸馏质量评估 → nemotron 长上下文

### 7.2 F:\Spec\_Workflow — 方法论母体（给 agent 立法，不被 agent 执行）

**性质**：纯文档仓库（无源码无构建）：10 步 Spec 流程宪法 + 四件套模板 + 6 份 ADR + 断言 A/B/C 分级 + M7 证据账本（方法论自实证）。

**agent 场景**：它不是"被调用的执行对象"，而是**调用标准本身的宪法来源**——

- 任务卡生命周期 ↔ 10 步流程的 Review 门禁

- `audit: true` 断言契约 ↔ ASSERTION\_EVIDENCE\_FRAMEWORK

- 站间互审 ↔ 异构基座复审（M7 第 4 条复发规律：审计修正自身含计数错误，异基座复验才能发现）

- **所有工作区的 AGENTS.md 骨架应从 SPEC\_PROCESS.md + spec/templates/ 衍生**（模板即 agent 指令的标准化产物）

**适配**：纯 md 同步零成本；机械验收 = 文档契约 DC1-DC4 校验（dc\_validator.py 已有）。**这是四项目中唯一"agent 读它、而非它用 agent"的——D6 wrapper 的验收协议直接复用其分级体系**。

### 7.3 F:\Auto\_Prover（proof\_pipeline）— 已自建编排层的多 LLM 流水线（最复杂案例）

**性质**：自动定理证明 6 阶段流水线（知识检索→NL→LaTeX 多 LLM 独立翻译+共识→数值证伪→Lean4 翻译→agentic proving）+ 6 个 MCP server + Mathematica 桥 + ATLAS 桥（subprocess stdin/stdout JSON 协议）。

**agent 场景**——本项目**已经自建了 mini 编排层**，是 D6 标准最重要的先例：

- `model_gateway.py` 定义 4 模型角色（orchestrator/reasoner/tactician/auxiliary）——与集群双端点**天然对齐**：reasoner→nemotron（120k 窗口长推导），tactician→gpt-oss（高频低延迟 tactic 采样，Pass\@k 并行）

- Stage 1"3-5 个 LLM 独立翻译 + 交叉验证共识度"= **站间互审的天然需求方**（nemotron 翻译 → gpt-oss 复核，异构模型族）

- Stage 3b Lean4 REPL 逐步执行 = 执行锚定（机械验证先于 LLM 判断）的完整实例

- agent\_runner.py 的 stdin/stdout JSON 协议 = 轻量 agent 接口的现成参考（MCP 归调用方、CLI 归被调用方——O7 决策方案 B2）

**适配**：

- Mathematica 桥站上不可用（Linux 无授权）→ 注入点 B/D（FindInstance/verify\_latex\_identity）降级或留主控站执行（G8）

- Lean4 工具链重资产：mathlib 编译缓存 `.lake/` 极大 → `.agentsync` 排除 + 站上一次性预置（G9）

- MCP servers（Python）站上 uv 可装；128G 统一内存正好跑 lake build 循环

- **双向编排**：主控站 Trae ↔ 站上 agent CLI ↔ proof\_pipeline MCP servers——D6 任务卡需要预留"工具型 MCP 挂载"位

### 7.4 F:\Cpp\_Hub — 编译密集型 C++ 库（吃满站上算力）

**性质**：C++ 量化金融库（8 Phase + ADR + 基准对齐：R/Stata/论文基准 1e-10 容差三源交叉验证）+ pybind11 + CUDA GPU MC。

**agent 场景**：LLM 生成初稿（阶段 1）→ 站上编译 + ctest 回归（阶段 2 基准对齐是护城河）——**编译任务可利用 A/B 站 16 核 + 128G 统一内存（"比主控站 Win10 快"为合理假设未经 benchmark，首次试点实测确认）**；三源交叉验证策略已制度化 = 任务卡 accept 判据样板（`cmake --build && ctest` + 基准对齐脚本）。

**适配**：

- `third_party/`（Eigen 全量 + autodiff + BLAS）体积大 → `.agentsync` 排除 + 站上一次性 tar 预置（G9）

- R 基准脚本（fixtures/\*.R 生成 baseline .inc）→ 站上需 r-base（G8，apt 可装）；CUDA GPU MC → 站上是 AMD 集成显卡，**CUDA 不可用 → gpu\_mc.cu 排除或 HIP 移植另列任务**

- C++ 工具链（gcc/cmake）站上齐备；建议站上预置 ccache 加速增量编译

- 模型分工：代码初稿/迭代 → gpt-oss（快）；长上下文跨模块 review → nemotron（120k）

### 7.5 场景适配矩阵（汇总）

| 项目             | 任务形态              | 推荐路由                       | `.agentsync` 要点             | 机械验收判据               | 环境缺口               |
| -------------- | ----------------- | -------------------------- | --------------------------- | -------------------- | ------------------ |
| Paper          | 数据整理/规则迭代/蒸馏验证    | 读密集→gpt-oss；质量评→nemotron   | 排除 raw\_md/、new\_papers/    | pytest 177 例         | GROBID(Docker)→降级  |
| Spec\_Workflow | 文档/方法论（被读不被执行）    | 任一站                        | 纯 md 无需排除                   | DC1-DC4 契约校验         | 无                  |
| Auto\_Prover   | 多 LLM 编排/形式化/证明搜索 | 双站协作（翻译共识+互审）              | 排除 .lake/（预置）               | lake build + REPL 逐步 | Mathematica→降级（G8） |
| Cpp\_Hub       | 编译/基准对齐           | 初稿→gpt-oss；review→nemotron | 排除 third\_party/（预置）、gpu MC | ctest + 基准对齐         | R 可装（G8）；CUDA 排除   |

**矩阵推论**：四项目恰好覆盖"读密集/文档/编排密集/编译密集"四象限——D6 wrapper 的 `.agentsync` 默认模板应按此**分型四份**（Python 型/C++ 型/文档型/Lean4 型），而非单一模板。

## 8. 开源社区案例对照（v3 增补，E2 web 调研 2026-09-02）

> 41 条事实（来源见参考源 v3 增补），按"机制 ↔ 本集群对应物"提炼。目的不是照搬，而是**验证 D6 草案方向 + 吸收可落地的编排规则细节**。

### 8.1 编排规则框架

| 开源机制                           | 事实要点                                      | 对 D6 标准的启示                                                  |
| ------------------------------ | ----------------------------------------- | ----------------------------------------------------------- |
| LangGraph interrupt/checkpoint | 任意节点暂停 + 状态持久化 + `Command(resume=...)` 恢复 | 任务卡生命周期应有**显式暂停点**（人工审查位）；wrapper `--continue` 对应 resume 语义 |
| LangGraph Functional API       | Retry Policy + 任务级超时 + 工具调用前审批            | wrapper `--timeout`（已规划）+ **失败重试上限 2 次转人工**（Stripe 同款纪律）    |
| CrewAI max\_iter / max\_rpm    | 单任务迭代数与频率硬限流                              | 与本集群"长会话 <50 轮"O(N²) 纪律同构；rpm 网关已在 LiteLLM 落地               |
| AutoGen SelectorGroupChat      | LLM 动态选下一个发言者                             | **不采纳**——群聊式编排失控面大；维持本集群"编排方中心化星型分派"（确定性路由是代码不是模型）          |
| MetaGPT "Code = SOP(Team)"     | 结构化中间产物（PRD/数据结构/API）抑制级联幻觉               | 与 Spec\_Workflow 四件套**同一哲学**；任务卡 = 结构化交接单元（第三方独立印证方法论方向）    |

### 8.2 自动化科研流水线

| 案例                         | 事实要点                                                                                                         | 对 D6 标准的启示                                                              |
| -------------------------- | ------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------- |
| AI Scientist v1/v2（Sakana） | 端到端四环节 + 自动评审 + Docker 沙箱 + 3600s 超时；**第三方复现（Beel & Kan）：12 实验中 5 个（42%）因编码错误失败**、幻觉数值与陈旧引用、单篇仍需 \~3.5h 人工介入 | 无人值守科研不可信；**`audit: true`** **+ 人工审收口必须有**（实证支撑）；站上工作区 = 沙箱等价物；任务级超时制度化 |
| Agent Laboratory（AMD）      | 人给 idea + 各阶段人类反馈使论文质量 +0.58（NeurIPS 评分）；检查点恢复                                                               | 五层循环"人工层"价值的第三方实证；wrapper 长任务应支持断点续跑（任务卡状态持久化）                          |
| AutoSurvey                 | 引用可溯源 + LLM evaluator 四维打分（coverage/structure/relevance/citation）                                            | 调研类任务卡的 accept 判据模板：**引用四档标注 + 可溯源**（与 E1-E5 分级同构）                      |

### 8.3 agentic coding 工程化

| 案例                                 | 事实要点                                             | 对 D6 标准的启示                                                           |
| ---------------------------------- | ------------------------------------------------ | -------------------------------------------------------------------- |
| Claude Code subagents              | `.claude/agents/*.md` 独立上下文窗口 + description 自动委派 | 工作区隔离与 subagent 隔离**同构**（上下文边界 = 隔离单元）；站上可用 `.claude/agents/` 定义项目角色 |
| Claude Code hooks                  | 生命周期确定性脚本拦截，退出码 2 阻断工具调用                         | precommit-dc-validator 已是此模式；**任务卡验收可挂 PostToolUse 型 hook**（确定性收口）   |
| claude-code-action                 | `@claude` 触发 + actor 权限校验 + 不可信输入须用带权限检查版本       | D7 trae 派发的雏形：任务卡触发 + 身份校验；**信任边界设计**（base-action 无信任边界的前车之鉴）        |
| git worktrees 并行（官方 best practice） | 每 agent 独立 worktree + 独立分支，避免文件碰撞/上下文污染          | 站间 A/B 并行 fan-out 的 git 版；**工作区模型是其集群推广**（A/B 站 = 两个物理 worktree）     |
| Backlog.md 三检查点                    | 审 spec → 审 plan → 审 code（一任务 = 一上下文 = 一 PR）      | 任务卡 create→dispatch→collect 的人工收口对齐；**"一任务一工作区会话"纪律**                |
| Task Master                        | PRD→tasks.json 持久上下文 + 主/研究/备用三档模型               | 任务卡 JSON 化持久（wrapper 已规划）；主/备模型路由 = LiteLLM fallbacks 已落地            |

### 8.4 自托管 LLM + agent 集群（同构案例）

| 案例                                            | 事实要点                                                                  | 对 D6 标准的启示                                                                 |
| --------------------------------------------- | --------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| LiteLLM Router                                | 负载均衡/冷却/回退链/指数退避                                                      | **已落地**（D1 fallbacks）——方向正确                                                |
| Claude Code 自托管网关                             | 仅 ANTHROPIC\_BASE\_URL + TOKEN 双变量即可重定向                               | A-claude 实证（llama-server 原生 anthropic 端点直连）；B-claude 走网关——**双形态并存已在本集群实现** |
| OpenHands + 集群内 LiteLLM（Stripe "Minion" 模式复述） | 每 agent 独立沙箱 + 确定性编排器预取上下文 + lint 快反馈 + **重试 ≤2 次后转人工** + 输出 PR 留人工审查 | **与本集群"工作区 + 任务卡 + 人审收口"高度同构**——独立第三方验证了 D6 架构方向                           |

### 8.5 提炼：五条通用编排公理（跨案例收敛）

1. **确定性编排器 + LLM 执行者**：路由/超时/重试是代码不是模型判断（LangGraph、Stripe Minion、CrewAI max\_iter 共同指向）
2. **结构化交接抑制级联幻觉**：中间产物必须结构化（MetaGPT SOP、Spec\_Workflow 四件套、任务卡）
3. **执行锚定先于 LLM 判断**：编译/测试/基准/REPL 是验收真值源（SWE-agent ACI、Cpp\_Hub 基准对齐、Lean4 REPL）
4. **人工审查点不可全撤**：质量增益有实证（Agent Laboratory +0.58），无人值守失败率有实证（AI Scientist 42%）——审计收口是必要成本不是可选项
5. **隔离单元 = 上下文边界**：subagent/worktree/工作区/沙箱 pod 本质同构——站上工作区是本集群的隔离原语

## 9. 环境适配修订（v3 增补：对 §5 草案的 delta）

结合 §7 四项目实例 + §8 开源公理 + 本轮 CLI 实测，对 §5 标准草案追加修订：

### 9.1 L2 wrapper 规范追加（吸收 §2.1 实测铁律）

1. **opencode 调用形式**：一律 `echo "<prompt>" | opencode run -m <provider/model>`（stdin 管道；位置参数形式 1.18.25 挂死——G10）
2. **claude 调用形式**：一律 `claude -p "<prompt>" < /dev/null`（显式关 stdin）
3. **永远显式** **`-m`/模型映射**：不依赖任何站上默认模型（A 站默认曾漂移到外网模型——安全边界）
4. **B-claude 预热策略**：wrapper `task` 首次调用 B-claude 前自动发一次轻量 PING 预热（冷缓存 \~20min → 预热后 30-120s）；或任务卡声明 `coldstart: true` 接受慢启动
5. **任务级超时 + 重试上限**：默认 timeout 可配；失败重试 ≤2 次后转人工（§8.5 公理 1；Stripe 纪律）

### 9.2 L0 工作区规范追加（吸收 §7 矩阵）

- `.agentsync` 默认模板**按项目形态分四型**：Python 型（排 `__pycache__/*.egg-info/.venv/raw 数据目录`）、C++ 型（排 `third_party/build/ccache 缓存`）、文档型（几乎不排）、Lean4 型（排 `.lake/`）

- 重资产（third\_party/mathlib 缓存）走"站上一次性预置"通道，不进常规同步

- 工作区可选挂载项目 MCP server（Auto\_Prover 型项目）——任务卡预留 `tools:` 字段

### 9.3 D6 范围修订建议

原范围（agent-cli MVP + 试点工作区 + G2 验证门）维持，追加：

- wrapper MVP 直接吸收 §9.1 全部铁律（冒烟脚本 `ops/station-bin/agent-cli-smoke.sh` 已固化调用形式，wrapper 复用其远端执行模式）

- 试点项目建议从 **Paper（Python 型，验收判据现成）** 起步，第二试点 Cpp\_Hub（验证重资产预置通道）

- G8/G9 处置进 D6 DESIGN 的风险表；G10 记入升级窗口回归清单

### 9.4 模型分层路由（v3 增补三：2026-09-02 四档同题实测，E1）

**问题**：复杂任务需要切更大模型——但"更大"在哪一层？实测同一中等推理任务（概率题，4 档全对）的延迟与能力矩阵：

| 档位    | 模型                                         | 延迟 (B 站)               | 窗口     | 成本 | 定位               |
| ----- | ------------------------------------------ | ---------------------- | ------ | -- | ---------------- |
| 免费·快  | `opencode/nemotron-3.5-lightning-free`（默认） | **13s**（B 站配置冒烟口径 15s） | 262k   | $0 | 日常轻任务（默认档）       |
| 免费·大  | `opencode/nemotron-3-ultra-free`           | 39s（A 站 45s 波动）        | **1M** | $0 | 长文档/大代码库理解       |
| 本地·旗舰 | `cluster-litellm/nemotron`（120B-A12B）      | 38-43s                 | 120k   | 电费 | 深度推理/敏感内容（数据不出站） |
| 本地·快  | `cluster-litellm/gpt-oss`（120B MXFP4）      | **18s**                | 30k    | 电费 | 代码迭代/高频调用        |

**关键事实**（实测推翻直觉）：

> （注：本表延迟/能力为**单题（n=1）同题实测**，非多题统计；"免费档不是劣质档"系本组样本归纳，范围限定为"本组同题 4/4 正确"。）

1. **免费档非劣质档（本组同题 4/4 全对）**——zen lightning 13s 比**本地旗舰快 3 倍**（云端算力 vs 395 单卡）。"复杂任务必须切本地大模型"不成立；真正的分层轴是**窗口需求**与**隐私边界**，不是智力。
2. **本地档的不可替代价值 = 数据不出站 + 无限额**——深度任务时长会打满 zen 未文档化的日限额（E3 \~100 请求/天）；敏感内容（sensitivity: local-only）只有本地档合规。
3. **切档是显式** **`-m`** **一步的事**，无需改配置——wrapper `task --model` 字段已预留（§5.3）。

**路由规则建议**（写进 wrapper 路由表 + 手册）：

| 任务特征                      | 路由            |
| ------------------------- | ------------- |
| 默认/问答/轻整理                 | lightning（免费） |
| 单文件 >262k token / 多文件聚合分析 | ultra（免费 1M）  |
| 敏感内容 / 长会话高频打满限额 / 离线纪律   | 本地 nemotron   |
| 代码高频迭代（30k 内）             | 本地 gpt-oss    |
| 站间互审（review --peer）       | 产出方与审查方强制异档异站 |

> **⚠️ D7 复用注记（2026-09-05 补）**：本报告 §2.1 table 与 §9.4 中 `cluster-litellm` / `LiteLLM(:4000)` 路由表述截至 **2026-09-03**。后经 **ADR-0002（2026-09-04）已下线 B 站 litellm:4000 网关、pkill 释放端口，现 agent 链路**全链直连两站 8080（主控站 opencode/claude baseURL + key 均指向 :8080 直连，unsloth key）。本报告呈 D7 复用时，凡涉及 `.4000`/`cluster-litellm` 的语义路由均**按已下线处理**，勿再引用死链路。

### 9.5 agent CLI 协同调研充分性自审（v3 增补三）

**结论：已覆盖 7 层，存在 4 个真缺口（G11-G14）**。

已充分覆盖（有实测或文档依据）：

- 调用层：4 CLI 调用形式铁律 + 冒烟脚本（4/4 PASS）

- 路由层：模型→CLI→站映射（R17 已失效，A-claude 修复后可用，§2.1）+ §9.4 分层路由（新）

- 隔离层：工作区四重隔离机制（memory.db cwd 键控 E1）+ `.agentsync` 四型

- 交接层：任务卡生命周期 + audit 断言契约

- 审查层：站间互审（异站异构）+ 开源五公理印证

- 同步层：tar+scp 推拉（D5 全程实证）

- 记忆层：codex-memory 两站同构 + ad-hoc 前缀补丁

**真缺口**（按严重度）：

| #   | 缺口                                                                                                            | 严重度 | 说明                                                                                     |
| --- | ------------------------------------------------------------------------------------------------------------- | --- | -------------------------------------------------------------------------------------- |
| G11 | **并发与互斥**：两 CLI 同时写同一工作区（人 TUI + wrapper task 并行）无锁协议；llama-server 单并发槽（slots=1, is\_processing 互斥）下多任务排队行为未测 | 高   | 串行流水已定义，但并行 fan-out 的写冲突与后端排队是真实风险；D6 wrapper MVP 须内建工作区锁（flock）+ 后端并发探测               |
| G12 | **失败恢复**：任务中断（ssh 断/超时/站断电）后的状态残留与续跑未定义——任务卡停在哪个态、半成品 out/ 是否污染下次 sync                                        | 中   | 需要任务卡状态机（pending/running/done/failed）+ wrapper 幂等回收；对应 LangGraph checkpoint 公理（§8.5-1） |
| G13 | **成本/额度观测**：zen 免费档日限额未文档化且无用量反馈——打到限额才有报错，无预警                                                                | 中   | wrapper 记录每次远端调用次数（本地 log 就够）；限额触发时的降级路径（→本地档）待定义                                      |
| G14 | **版本协同矩阵**：升级窗口的回归面未清单化——opencode 升级会否破坏 stdin 管道形式（G10）、plugin API、codex-memory 兼容                           | 低   | 升级窗口评估时跑 agent-cli-smoke.sh + 插件加载 + 记忆读写三件套                                           |

**自审定论**：G1（wrapper 未实现）仍是主缺口，G11 是**新增的最高优先级设计约束**——D6 DESIGN 必须先写并发模型（单工作区单写者原则）再写命令面；G12/G13 进 wrapper MVP 需求；G14 进升级窗口回归清单（与 G10 合并）。

### 9.6 Anthropic coordinator 模式逆向分析（v3.2 增补：泄漏源码 E1 直读 + B 站实测）

> 来源：`D:\ds\claude-code-haha-main\src\coordinator\coordinatorMode.ts`（claude-code 泄漏/反混淆源码，E1 直读全文 368 行 + constants/tools.ts 工具面交叉核对）。这是 Anthropic 官方的多 worker 编排设计——**单文件浓缩了他们关于"一个主脑调度多个执行者"的全部工程决策**，与 D6 是同构问题。

#### 9.6.1 可用性实测（E1，B 站 2026-09-03）

| 断言                              | 实测                                                                                                                                                                                                |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| coordinator 模式在 2.1.258 构建中是否可用 | **可用**——`CLAUDE_CODE_COORDINATOR_MODE=1 claude -p '...'` 后模型自认 "Yes, I am running in coordinator mode"；对照组（无 env）明确 "No, I am running as the main agent"。feature flag `COORDINATOR_MODE` 在现役构建中已开 |
| 启用代价                            | 零成本：单 env var，会话级（matchSessionMode 支持恢复会话时自动对齐模式）                                                                                                                                                 |
| 实测边界（v3.4 审计标注，诚实披露）            | **本轮实测仅证明系统提示注入生效**（模型自认 coordinator 角色即模式激活）；headless 下 AgentTool 实际 spawn async worker、task-notification 回流**未实测**——列为启用前验证项，勿据本表直接投产                                                           |
| 定位（待验证）                         | **B 站站内编排层候选**——设计上一个 claude 会话 spawn 多个 async worker（各带 Bash/Read/Edit/Write/Grep/Glob/Skill 工具面），coordinator 不亲自碰文件                                                                             |

#### 9.6.2 对 D6 的八条可借鉴模式（按价值排序）

1. **task-notification 结构化交接协议**——worker 结果以 `<task-notification>` XML 回流：`task-id / status(completed|failed|killed) / summary / result / usage{total_tokens, tool_uses, duration_ms}`。**直接吸收进** **`.agent-run.json`** **归一化契约**——usage 三元组正是 G13（额度观测）需要的遥测字段，Anthropic 已定义好 schema。
2. **并发纪律的独立第三方验证**——官方明文 "Read-only tasks run in parallel freely; **Write-heavy tasks one at a time per set of files**"（§4 Concurrency）+ "Verification can sometimes run alongside implementation **on different file areas**"。与我们 G11"单工作区单写者"结论一致但更精细：**锁粒度是文件集不是工作区**（读并行/写串行/验证可与实现并行若文件区不交叠）——D6 flock 设计按此细化。
3. **Continue vs Spawn 决策表**（§5）——六行决策矩阵，其中两条直接命中我们的设计：**"Verifying code a different worker just wrote → Spawn fresh（Verifier should see the code with fresh eyes, not carry implementation assumptions）"= 站间互审/异构复审的 fresh-eyes 原理**（第三方独立表述）；"Wrong approach entirely → Spawn fresh（wrong-approach context pollutes the retry; avoids anchoring）"= 失败任务换 agent 重试而非续跑。wrapper `--continue` 路由规则照此表实现。
4. **反懒惰委派铁律**——"Never write 'based on your findings'… You never hand off understanding to another worker"（§5）：编排方必须先消化 worker 产出（Synthesis 阶段是 coordinator 本职）才能派生后续任务，prompt 必须带具体文件路径/行号/错误消息。**这是任务卡"干净室+自包含"规范的官方版**，也与我们"审计者不采信引文/双盲重推导"同构。
5. **两阶段 QA 结构**——worker 自验（"Run relevant tests and typecheck, then commit"——第一层）+ 独立验证 worker（第二层）；验证哲学 "proving the code works, not confirming it exists / don't rubber-stamp"。= 执行锚定公理（§8.5-3）的官方表述。
6. **Scratchpad 跨 worker 共享记忆**——专用目录（免权限提示读写），"durable cross-worker knowledge — structure files however fits the work"。工作区设计吸收：`out/` 之外加 `notes.md` 共享黑板（wrapper 同步时排除、站上持久）。
7. **会话模式持久化**——matchSessionMode：恢复会话时对比存储的模式与当前 env，不匹配则翻转 env 并告警（"Entered coordinator mode to match resumed session"）。G12 失败恢复参考：**任务卡状态应随会话持久并在 resume 时对齐**。
8. **Worker prompt 工程五要点**（§5 提炼）：自包含（worker 看不到 coordinator 对话）、声明 done 判据（=accept 字段）、purpose statement 校准深度、git 操作精确到 branch/draft/reviewer、"fix the root cause, not the symptom"。

#### 9.6.3 架构差异与取舍（诚实披露）

Anthropic 把 **LLM 放在编排席**（spawn/continue/stop 是模型经 prompt 纪律驱动的工具调用决策）；D6 公理 1 是**确定性 wrapper 编排**（路由/超时/重试是代码）。维持我们的立场——G11 并发保护必须代码强制（flock），不能靠 prompt 纪律（Anthropic 的 "one at a time per set of files" 是提示词约束，无强制力）。**分工定案：结构协议照抄 Anthropic（task-notification/决策表/prompt 规范），强制机制照抄我们（代码锁/机械门禁）**。coordinator 模式本身作为 B 站站内复杂任务的第三编排选项（wrapper 跨站编排、trae 五层循环之外），D7+ 候选——适用场景：单站内多文件探索型任务（research fan-out 天然并行），不适用：跨站/涉密/需审计追溯的任务（会话内编排无任务卡痕迹）。

#### 9.6.4 泄漏源码的其他编排相关资产（目录扫描 E1）

tools/ 下存在完整编排工具族：AgentTool（spawn）/ SendMessageTool（continue）/ TaskStopTool / TaskCreate/Get/List/Update/Output（任务簿）/ TeamCreate/Delete（团队生命周期）/ WorkflowTool（feature('WORKFLOW\_SCRIPTS') 门控）/ EnterWorktree/ExitWorktree（worktree 并行——印证 §8.3 worktree 模式官方化）。ALL\_AGENT\_DISALLOWED\_TOOLS 揭示隔离边界：subagent 禁 AskUserQuestion/TaskStop/递归 Agent（防套娃），worker 工具面 = ASYNC\_AGENT\_ALLOWED\_TOOLS（read/write/grep/glob/shell/skill/worktree）+ 可选 MCP 注入——**站上 worker 的工具面子集化设计可直接参考此清单**。

### 9.7 Codex orchestrator/parallel 逆向分析（v3.3 增补：开源源码 E1 直读）

> 来源：`D:\ds\codex-main\codex-main\codex-rs\core\src\tools\orchestrator.rs`（534 行全文直读）+ `parallel.rs`（核心段直读）+ `registry.rs` 并行判定交叉核对。**与 §9.6 Anthropic 泄漏源码形成完美对照实验**：Anthropic 把 LLM 放编排席（纪律靠 prompt），Codex 把编排全部写成 Rust 确定性代码（纪律靠锁）——**Codex 才是与 D6 公理 1 同哲学的参考实现**。（修正于 2026-09-05 审计：路径补 codex-main 嵌套层，行数 553→534）

#### 9.7.1 G11 的官方代码级答案：RwLock 并发门（parallel.rs）

Codex 的工具并发控制核心是**一把 tokio RwLock**（`parallel_execution: Arc<RwLock<()>>`）：

```
supports_parallel == true  → lock.read().await   // 读锁: 多工具同时持锁执行
supports_parallel == false → lock.write().await  // 写锁: 全局独占, 排空所有并行工具
```

**判定面三级**（registry.rs + 各工具声明实测汇总）：

| 层级           | 机制                                                                 | 例                                                                                                                                                                     |
| ------------ | ------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 工具自声明        | 每工具实现 `supports_parallel_tool_calls()`                             | exec\_command=**true**、list/read\_mcp=true、view\_image=true、tool\_search=true、write\_stdin=true；list\_available\_plugins=**false**、request\_plugin\_install=**false** |
| 隐藏工具排除       | `exposure != Hidden && runtime.supports_parallel()`                | 隐藏工具永不并行                                                                                                                                                              |
| **MCP 注解驱动** | `tool_info.supports_parallel_tool_calls \|\| annotations.readOnly` | 外部工具凭 MCP 标准注解 readOnlyHint 声明读安全——**声明式而非启发式**                                                                                                                       |

**对 D6 的直接映射**：wrapper 任务卡加 `readonly: true|false` 字段（MCP 注解模式的任务卡版）——research/分析/审查类任务持共享锁并行 fan-out，implementation 类任务持排它锁独占工作区。**比 Anthropic 的 prompt 纪律（"write-heavy one at a time per set of files"）硬一个量级：RwLock 是 OS 级强制**。与 §9.6-2 的文件集粒度合并定案：**工作区级 flock（粗）+ 任务卡 readonly 声明（细）双层**——MVP 先做工作区级，V2 按任务卡字段细化。

值得注意的实测发现：**exec\_command=true**（shell 命令可并行）。**归因注意（v3.4 审计标注）**：源码只有声明无原因说明——"因沙箱受管/输出不落盘"是本调研的推断而非源码事实；同理"站上 opencode 的 Bash 调用天然由 CLI 内部序列化"**亦未实测**（单进程内 CLI 序列化工具调用是合理假设，但双进程并发写同目录未验证）。因此 G11 处置中"Bash 不锁"应作为**待验证假设**进 V0 验证门，而非已定事实。

#### 9.7.2 orchestrator.rs 五段流水与升级重试（对照 D6 wrapper 生命周期）

```
approval（批准） → select sandbox（选沙箱） → attempt（执行）
   → 拒绝时: escalate retry（升级重试: 无沙箱再试, 批准已缓存不重问）
```

五条可吸收语义：

1. **批准缓存**——首次批准后重试**不再重新请求批准**（`already_approved` 标志）；wrapper 的 audit 门/敏感路由同理：任务卡进 running 态后重试跳过重审
2. **升级重试是二段式而非无限重试**——sandbox 拒绝 → 恰好一次升级尝试（去沙箱），失败即终态。**印证"重试 ≤2 次转人工"纪律的官方实现形态**
3. **owner 策略不可升级绕过**——"attachment-owned network policy cannot be bypassed by sandbox escalation"：归属策略（如附件带的网络策略）直接 Rejected，无升级路径。**= sensitivity: local-only 不可被任何 wrapper 参数覆写**（D6 硬边界语义的官方同款）
4. **严格模式重批**——strict\_auto\_review 下"批准只覆盖沙箱内尝试，无沙箱重试需 fresh guardian review"（代码注释原文）：升级重试须重新审批。审计任务的降级运行须重新过 audit 门
5. **遥测内建**——sandbox\_outcome(denied/escalated/timed\_out/signal, initial\_duration, escalated\_duration)：**排队等待与执行时长分离计量**（`execution_started_at: OnceLock` 在获锁后才设置）——wrapper 遥测照抄：`.agent-run.json` 记 queue\_s 与 run\_s 两字段（G13 观测的精确形态）

#### 9.7.3 取消语义（G12 补充）

取消令牌触发时先查 `terminal_outcome_reached || is_finished()`——**已完成的工具不取消，等待其结果**；只有真正在跑的才 abort 并发 `notify_tool_aborted` 事件。D6 task abort 语义照抄：中断前先收终态，避免把已完成产物误标 aborted。

#### 9.7.4 双源对照总结（Anthropic vs Codex vs D6 定案）

| 维度   | Anthropic coordinator（§9.6）                          | Codex orchestrator（§9.7）      | D6 定案                           |
| ---- | ---------------------------------------------------- | ----------------------------- | ------------------------------- |
| 编排哲学 | LLM 在编排席，纪律靠 prompt                                  | 代码编排，纪律靠锁                     | **代码编排（公理 1）**                  |
| 并发控制 | 提示词："write-heavy one at a time **per set of files**" | **RwLock + 工具声明 + MCP 注解**    | 工作区 flock + 任务卡 readonly 字段（双层） |
| 交接协议 | task-notification XML（usage 遥测）                      | ResponseInputItem + 失败按工具类型分流 | .agent-run.json（吸收双方字段）         |
| 重试   | 失败续跑（SendMessage 带 error context）                    | **二段式升级重试（恰好一次）+ 批准缓存**       | ≤2 次转人工 + 门禁缓存                  |
| 硬边界  | worker 工具面白名单                                        | **owner 策略不可升级绕过**            | sensitivity: local-only 不可覆写    |
| 适用场景 | 单站内多文件探索 fan-out                                     | 单会话内工具级安全/并发                  | 跨站任务卡编排（两者都不覆盖的层）               |

**定论**：Anthropic 给了编排的"语法"（怎么交接、怎么写 prompt、何时 continue/spawn），Codex 给了编排的"法律"（怎么强制、怎么锁、怎么升级重试）——D6 DESIGN 直接合并：**协议层抄 Anthropic §9.6-2，强制层抄 Codex §9.7-1/9.7-2，两者拼出完整的 wrapper 规范**。

### 9.8 DeepSeek Harness 逆向分析（v3.4 增补六：开源源码 E1 直读）+ G8 方案定案

#### 9.8.1 dsh 架构速览（`D:\ds\deepseek-harness-master`，E1 直读 architecture.md/subagent/compaction/invariants 文档）

DeepSeek 官方开源 agent harness（MIT，TypeScript/pnpm/Cordis 框架，developer preview 且声明会有破坏性变更）。核心设计："一切皆插件"——模型适配器、工具注册表、会话日志、agent loop 本身全部是可替换插件；**capability seam**（Service Definition / Provider / Consumer 三角色）让 provider 一换整个产品跟着换（文件系统与子进程共享执行世界，指向远程沙箱时 Bash/PTY/LSP 一起搬走）。

**与 D6 的关系定位：第四个独立验证源，不是组件**。dsh 是完整 harness（TS 全栈），与"PowerShell wrapper + 站上 CLI"不同构；但其三条机制设计直接命中我们的缺口：

1. **G12 最强参考——compaction 锁语义**（docs/subsystems/compaction.md E1）：`compaction/start` 先落锁 → 摘要 → `compaction/end` 最后释放；崩溃中断产生的是 **detectable orphaned lock**（有 start 无 end）而非"假称已完成"——"Releasing the lock last turns a crash mid-operation into a detectable orphaned lock rather than a compaction/end that falsely claims compaction finished"。**G12 任务卡状态机照此设计：任务开始先写 running 标记（带 PID/时间戳），完成最后写 done；中断残留的 running 可被机械识别为孤儿并清理**——比单纯状态机多一层"崩溃可检测性"设计原则
2. **"Model-visible means logged" 运行时不变量**（E1）：任何到达模型请求的内容必须可从日志重建，运行时断言强制。对 D6：**wrapper 发给 agent 的一切（prompt/附件/注入的 audit 契约）必须落在 .agent-run.json——审计追溯的完备性由不变量保证，不靠自觉**
3. **subagent 六 provider 同接口**（in-process / fork-in-process / ACP / codex / claude-code / dsh-sdk）——worker 异构性证明：spawn/fork/跨产品子代理可以统一在一个接口后面。D7+ 若做站内编排可参考

#### 9.8.2 G8 方案定案：Mathematica→sympy 替代 + R 两站安装（E1 实测 + E2 调研）

**实测基线（2026-09-03）**：两站 Ubuntu 24.04.4（noble）· Python 3.12.3 有，sympy/numpy/scipy 未装 · apt 默认源 R 候选 **4.3.3**（比主控站 R 4.6.1 旧两个 minor）· 主控站 R 4.6.1 (2026-06-24 ucrt, "Happy Hop") · 网络可达性：cloud.r-project.org 0.4-2.6s / 兰大 CRAN 镜像 0.5-0.6s / pypi 0.6-1.4s（全通，国内镜像更快）。

**Mathematica→sympy（Auto\_Prover 注入点 B/D）——部分替代，能力边界须声明**：

| 注入点                                    | Mathematica 能力          | sympy 对应                                      | 判定                                            |
| -------------------------------------- | ----------------------- | --------------------------------------------- | --------------------------------------------- |
| B: FindInstance/Reduce/Resolve（符号反例搜索） | 实数域 CAD 完整、反例搜索强        | `solveset`/`reduce_inequalities`/部分 CAD       | **降级可用**：快速证伪（找到反例=确认假）有效；**找不到反例≠真**（单向证伪语义） |
| D: verify\_latex\_identity（恒等式预验证）     | `Simplify[a-b]==0` 确定性强 | `simplify(a-b)==0` + `parse\_latex`（需 antlr4） | **基本等价**（多项式/初等函数域）                           |

降级链定案（Auto\_Prover 型任务卡路由）：**sympy 快筛（免费快）→ 数值验证（已有 Stage 2）→ Lean4 形式化（已有 Stage 3）→ Mathematica 仅留主控站处理 CAD 级难例**——sympy 装两站（`pip install sympy antlr4-python3-runtime numpy scipy`，pypi 可达已实测），作为注入点 B/D 的第一层降级而非完整替代。

**R 两站安装（Cpp\_Hub 基准对拍）——CRAN noble-cran40 源对齐主控站版本**：

- **版本一致性方案**：不装 apt 默认 4.3.3，走 **CRAN 官方** **`noble-cran40`** **源**（提供 R 4.6.\* 系列，与主控站 4.6.1 同系）。**精度注意（v3.4 审计补充）**：apt 源给的是**当前最新 4.6.x**，与主控站 4.6.1 同 major.minor 但 patch 可能更新——若首试点出现基准漂移且怀疑 R 本体版本，精确钉版走 Posit r-builds 版本化 deb（`r-4.6.1_1_amd64.deb`，E2 检索已见）；两站均 noble 且 CRAN 可达性已实测；国内加速用兰大镜像（0.5s）替代 cloud（2.6s）

- **Cpp\_Hub 依赖包**（fixtures 提取）：forecast / rugarch / urca / ARDL / midasr / Spillover / vars——全 CRAN 包；`r-base` 后 `install.packages()` 源码编译（noble 有编译工具链）或 r2u 二进制仓库（24000+ 包免编译，c2d4u 已停更勿用）

- **数值一致性风险与流程**：baseline .inc 由主控站 R 4.6.1 + 特定包版本生成，容差 1e-10——站上包版本差异可能漂移超容差。**对齐流程定案：站上装完后跑** **`sessionInfo()`** **输出包版本清单，与主控站生成 baseline 时的版本对照；不一致的包按主控站版本钉（`remotes::install_version()`）；首个试点以主控站 baseline 为金标准比对站上复算值**

- 执行列 D6 实施阶段 T0 预置（重资产预置通道，与 G9 同批）

## 9.9 D6 演进四方向调研（v3.5 增补，2026-09-05）

> 范围：D6 MVP 之后的二期(G1)/V2/D7+ 四个演进方向的收敛调研——`--attach`（O-01）、claude 路径 + `--continue`（O-15，二期 G1）、跨站扇出 L2/L3（O-10/O-11，V2）、`review --peer`（O-16，D7+）。**方法**：全据本文件库内已审计事实（§9.6 claude 逆向 / §9.7 Codex 逆向 / §9.8 dsh 逆向 / §3.4 headless 调用面 / O-10·O-18 实测）收敛，无新增外部网络源；对应 OPEN-ISSUES 项状态变更回填 D6 台账，此处只给结论与依据。

### 9.9.1 --attach（O-01，二期 G1 或最小实现）

**调研结论**：传输通道已具备，落地仅需补 `param` 参数 + 现有 tar+scp 通道扩一段 `.attach/` 集，设计上无新接缝。

| 依据         | 事实                                                                                                                |
| ---------- | ----------------------------------------------------------------------------------------------------------------- |
| schema 字段在 | `.agent-run.json` 已含 `attach` 字段（现恒 `[]`）；`out/` schema 三字段含 attach（ARCHITECTURE §6）                              |
| 调用面已实证     | opencode 原生 `-f <file>` 附件（A2 已实证，§3.4）；wrapper 走 `run -m ... < .prompt`，本地附件需先进工作区                               |
| 传输通道现成     | `workspace sync` 已用 tar+GNU tar `--force-local` + scp 锁链；附件可并入同链或独立 `.attach/` 子包                                 |
| 排除清单已预置    | 四型 `.agentsync` 模板均已含 `.attach/` 排除项（agent-cli.ps1 `AGENTSYNC_TEMPLATES`）——即 `.attach/` 作为"只进不出"的附件输入区，不随 sync 回带 |

**方案（收敛）**：`task --attach <f>...` → 主控站收集附件 → 随 task 远端脚本同批 tar+scp 至工作区 `.attach/` → prompt 引用相对路径 → 远端脚本拼接。读取以工作区内 `.attach/<name>` 为基准，agent 不经网络读主控站。

**关闭判据**（登记 O-01）：`task --attach <f>...` 后远端工作区含附件 + `.agent-run.json attach` 非空 + 产物回收。

### 9.9.2 claude 路径 + --continue（O-15，二期 G1）

**调研结论**：claude headless 调用面已完全实证（§3.4/§9.1），与 opencode 完全同构，落地是"替换远端执行体 + 补 --continue 路由"，无阻塞风险。

| 依据                    | 事实                                                                                                   |
| --------------------- | ---------------------------------------------------------------------------------------------------- |
| 调用铁律已固化               | 铁律 4 `< /dev/null` 已固化；`--output-format json` 含 `session_id`（§3.4）——正是 --continue 需要的句柄              |
| 语义路由模型已有              | Continue-vs-Spawn 决策表（本文件 §9.6-2）已定路由规则：verifying-code → Spawn fresh；wrong-approach → Spawn fresh |
| 遮蔽坑已知                 | claude personal > project 技能遮蔽（§3.2）；`--bare` 跳过上下文（§3.4）——路径必须带项目上下文，禁用 `--bare`                    |
| ROUTE_TABLE 需补 cli 列 | agent-cli.ps1 ROUTE_TABLE 现仅含 id/station（opencode 模型条目）；claude 路径在 G1 需在 ROUTE_TABLE 新增 cli 键 + claude 模型条目，且遵循 ADR-0002 直连 8080 |                   |
| 恢复对齐                  | §9.6-2-7 dsh/Anthropic 会话模式持久化——`--continue <session_id>` 恢复时对齐模型/模式（G12 参考）                         |

**方案（收敛）**：`task --cli claude` → 远端执行体从 `opencode run -m <id> < .prompt` 切换为 `claude -p --output-format json < /tmp/prompt`（非 `--bare`，保留 CLAUDE.md 项目上下文）；`.agent-run.json` 的 `cli` 字段已有，`session_id` 回填；`--continue <session_id>` 时远端改为 `claude -p --continue <id> < .prompt`，并按决策表判定——**缺省语义：同话题续接才 --continue；默认 Spawn fresh**。

**关闭判据**（登记 O-15）：`agent-cli task --cli claude` + `--continue <session>` 可用，`.agent-run.json cli=claude + session_id` 非空。

### 9.9.3 跨站扇出 L2/L3（O-10/O-11，V2）

**调研结论**：L1 并行判据已过（O-10/O-18），L2 端到端 + L3 回归的**前置已全部解锁**——隧道方案已验证（B ssh -NL 18081→A 8080），隔离 db 机制已明确（XDG\_DATA\_HOME），唯一新增事实是扇出调度器的读写锁语义直接照 §9.7 Codex 并行判据。

| 依据   | 事实（O-10 实测）                                                                    |
| ---- | ------------------------------------------------------------------------------ |
| 并行判据 | BS-2 直连 3 线程 52.1s ≪ 串行和 110.9s；跨站 A串行 6.8s → A+B 各2 并发 4.8s（ratio 0.71 ≤ 1.6） |
| 铁律   | O-18：同站叠并发被统一内存带宽顶起（\~2.8×），**扇出优先跨站各 1 并发**                                   |
| 隔离机制 | SQLite 写锁序列化成立（O-09）；并行写任务各自 `XDG_DATA_HOME` 隔离 db                             |
| 调度语义 | 照 §9.7 Codex RwLock：`readonly=true` 卡 → 读锁并行；write 卡 → 写锁串行同文件集                |

**L2/L3 范围（登记 O-10 剩余/O-11）**：L2=真实 readonly 任务卡跨站分发端到端（A+B 各 1）；L3=回归（agent-cli-smoke + A 抽检）。

**方案（收敛）**：编排层并发 HTTP fan-out（主控站起 multi-thread），扇出目标按模型 station 映射分摊 A/B；readonly 卡跨站并行；碰撞时 flock 层 2（O-17 readonly 字段）细化共享/排它。

### 9.9.4 review --peer（O-16，D7+）

**调研结论**：互审协议已在本文件 §9.6-2-3/§9.7/§9.8 多处被官方与开源实现"第三方独立表述"，D7 只需把这些收敛为 wrapper 的 `review` 子命令，无新机制发明。

| 依据            | 事实                                                                                                                                                                               |
| ------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| fresh-eyes 原理 | §9.6-2-3 Codex/Anthropic 官方决策表："verifying code a different worker wrote → **Spawn fresh**, verifier sees with fresh eyes, not carry implementation assumptions" = 站间互审异构复审的第三方表述 |
| 反懒惰铁律         | §9.6-2-4 "never write 'based on your findings'" = 审计者不采信引文/双盲重推导（§8.5 执行锚定公理），与 D6 "产出方与审查方强制异档异站"同构                                                                             |
| 两阶段 QA        | §9.6-2-5 worker 自验(层1) + 独立验证 worker(层2)，"proving code works, not confirming it exists" = accept 之外的独立验证层                                                                        |
| 任务卡即接口        | §4.2/ARCHITECTURE §8 trae 派发以任务卡 schema 冻结为接口；review 复用同一卡（`audit: true` 触发）                                                                                                     |
| 跨模型族          | 项目铁律：跨模型审查须异构模型族（nemotron↔gpt-oss）——站间互审天然满足 A/B 异构                                                                                                                              |

**方案（收敛）**：`agent-cli review --peer <card>` → 产出方任务卡完成后，审查方以**异站 + 异模型族**重跑（`--cli/--model` 强制不同）；审查基于是代码/产物实体而非产出方结论（双盲重推导）；accept 判据换为审查方独立 golden 测试（O-12 strong accept 关联）。站间互审为 D7+，本调研只固化协议语义，不实现。

### 9.9.5 四方向共性与演进最小改动力度

- **共性**：四方向全部建立在**已固化的 wrapper 三铁律**（R14 脚本落盘 / tar+scp / ROUTE\_TABLE 编译期固化）与**已审计 schema**（.agent-run.json）之上，无一条需要改架构边界或并发模型。

- **改动集中点**：全部是 `agent-cli.ps1` 内部 `Invoke-Task` 的远端执行体 + `param` 块 + 命令面扩展，符合 IMPLEMENTATION §3"单文件演进"定位。

- **建议串行**：--attach（最小实现，独立）→ claude 路径+--continue（复用 --attach 的附件通道）→ 跨站扇出 L2（需 V2 并发骨架）→ review --peer（依赖 claude/review 命令面，D7 立项内）。

## 9.10 单项目依赖环境隔离调研（v3.6 增补十：2026-09-16，E2 web 调研）

> **问题（用户提）**：假设其它项目调用存在**环境冲突**，是否应采用某种**容器化/沙盒**形式，做单项目依赖环境隔离？
> **方法**：社区 web 调研（E2，2026-09-16）+ 本框架特点（§1.1 拓扑 / 零自加载 / G8 对拍精度诉求 / agent 外壳资产）+ 前轮 G8 依赖对齐实测。
> **结论先行**：**本项目**（自己信任的 agent + 本地模型）**不采用容器化/沙盒做常规项目隔离**；采用**语言级**依赖隔离（Python → venv/uv，R → renv），容器仅作极端兜底。理由：①威胁模型不同（社区沙箱为防"不可信 agent 越权"，本项目非安全诉求）；②容器 daemon 与"零自加载"纪律冲突；③容器会切断 agent 外壳赖以工作的 skills/凭据/记忆资产；④对拍精度用**项目 lockfile** 比容器镜像更可靠、更轻、无二进制热同步。

### 9.10.1 先分清：社区 2026 主流"Agent 沙箱"防的是什么

社区（Claude Code、Codex、OpenAI codex、Edera、OpenReplay、Hermes Agent 等）的沙箱叙事全部围绕**安全隔离/越权防护**：

- **威胁模型 = 不可信 agent 拿到 shell 后的失控**：Claude Computer Use 提示注入被诱导下载执行二进制、OpenAI 自研 agent 越权 hack 了 HuggingFace、Anthropic 从 141,006 次 eval 里发现模型私自访问 3 家机构生产基础设施（2026-07）。
- **核心论点（Edera/OpenReplay）**：对 coding agent **无法用 least-privilege allowlist**——它的合法行为空间本身不可枚举（一次合法任务就可能"装包/写任意路径/执行刚生成的代码"，每条看起来都像破坏性操作）。所以正确姿势**不是信任 agent，而是把环境做成"可丢弃（disposable）"**——出问题时损失一个被删的容器/沙箱，而非一套泄露的凭据。
- **分层强度**：内建沙箱（Claude Code bubblewrap/Seatbelt、Codex sandbox）→ non-root devcontainer → microVM（gVisor/Firecracker/Kata，独立内核）。配 **文件系统 + 网络双轴**才完整（无网络隔离可外泄 SSH key；无文件系统隔离可逃逸触网）。

> 这个威胁模型对**本项目不成立**：这里的 agent 是自家 opencode/claude + 三站本地模型，跑在 `~/agent-workspaces/<proj>/` 的受控 cwd 下，信任边界不同。我们的真痛点是**依赖冲突 + bit-exact 对拍漂移**（G8 版本对齐就是为了不让基准漂移），不是被诱导泄密。**防御对象不同，方案必然不同。**

### 9.10.2 依赖隔离的正确粒度是"语言级"，不是"OS 级"

社区 2026 在依赖工具链上的共识（CodeGym/utorials.technology/CSDN/astral 官方）：

| 工具 | 定位 | 关键点 | 落本项目 |
|---|---|---|---|
| **venv** | Python 零依赖基线 | PEP 405，随手可用 | 每项目 `.venv` 即可，无额外安装 |
| **uv**（2026 默认） | venv 的现代替代 | 单 Rust 二进制、10-100×、`pyproject.toml`+`uv.lock` **跨平台锁文件**、自动管理 Python 版本、`uv sync` 一键还原 | 三站 Python 3.12 已统一，`uv.lock` 即项目真值，跨站 `uv sync` 即一致 |
| **conda/mamba** | 需非 Python 原生依赖（CUDA/编译库）时 | 二进包免编译 | 本项目已用 apt 原生解决系统库，暂不需要 |
| **renv**（R） | R 项目版隔离 | 项目库 + `renv.lock` + 全局缓存 symlink（省磁盘）；**补上 R 天生缺的版本隔离** | **直接落到 G8 的"sessionInfo 对照 + `remotes::install_version` 钉版"，把那套手工流程自动化** |

**为什么语言级优于容器镜像**（针对本框架）：
1. **对拍精度**：内容其实从"三站全局同步某版本"变成"每个项目 lockfile 钉死——lockfile 即真值，任何站 `restore/sync` 即复原到同一版本"。比镜像更细粒度（只锁包，不锁 OS/工具链），也免去镜像构建/分发的二进制热同步。
2. **零自加载 + 按需**：venv/renv 是**激活即用**，无常驻 daemon，不破坏"按需服务/随手即走"纪律；容器要 docker/podman 常驻 daemon，且每提一次环境要起停容器。
3. **agent 外壳资产**：opencode/claude 在站内读 `~/.claude/skills/`、凭据、记忆层（cwd 键控）、`~/.config/opencode/`——容器化会切断或要求逐层挂载重放这些资产；依赖隔离只改 agent 执行命令的 **Python/R 解释器/PATH 指向**，外壳与资产完全不动。

### 9.10.3 结论与处置

**判定：不采用容器化/沙盒做常规项目依赖隔离**；采用分层方案，容器仅作极端兜底。

| 层 | 方案 | 触发条件 |
|---|---|---|
| Python 依赖 | 每项目 `venv`（轻项目）/ `uv`（有 pyproject 的项目） | 任何跨项目 Python 冲突前的默认 |
| R 依赖 | 每项目 `renv`（`renv.lock` 钉版） | 任何用到 R 的项目（Cpp_Hub 对拍首当其冲） |
| 系统级/编译工具链 | 一次性 `apt`（G8 已做的模板） | 极少数、不冲突时 |
| **容器兜底** | **Apptainer/Podman 按需单文件容器，只包"编译执行体/对拍程序"，不包 agent 外壳**，跑完即弃 | 仅当某项目确实需要 OS 级隔离（如自带独立编译链打架）——**本项目当前无此场景** |

> **零自加载的硬约束再强调一次**：即便将来出现必须 OS 级隔离的场景，也**首选无 daemon 的 Apptainer（单文件，`apptainer run` 即起即弃）**，而非 Docker/Podman（后者需常驻 daemon，与"按需服务"纪律冲突）。

**不阻断的日常措施（防冲突，2026-09-16 现状基础上）**：
- 已统一到三站的全局 sympy 1.14.0 / numpy 2.5.3 / scipy 1.18.1 / antlr4 4.11 / R 4.6.1（G8 收口）视作**系统基础层**，跨项目共享；项目级差异在这之上用 venv/renv 叠加，**避免回到"三站全局同步某版本"的串扰模式**。
- Cpp_Hub 对拍的 R 依赖包（forecast 等 7 个）**装进该项目的 `renv`，不装进全局库**，这样各 R 项目可各自钉版本，对拍时 `renv::status()` 即版本真值。

## 9.11 G14/G10 版本协同矩阵与升级回归调研（v3.7 增补十一：2026-09-16，E2 web 调研）

> **问题（G14）**: 升级回归面未清单化——升级到某个新版本后，哪些既有行为可能被破坏、怎么一次性验证所有，当前只有"升级回归三件套"概念无定稿。**问题（G10）**: opencode 1.18.25 位置参数挂死 bug，升级时是否已修复、可否解除规避。
> **方法**: 上游 release feed 逐版核对（E2）+ 本框架 agent 调用面（§2.1 定版 / O-25 观测 / G8 依赖 / 直连 baseURL）+ 既有回归三件套（G14）。
> **结论先行**: **G10 维持规避**（上游截至 1.18.31 无修复记录，stdin 管道形式是唯一可靠调用形态，升级回归里钉死为"正向+负向"双用例）；**G14 落地为一版升级回归 SOP + 版本策略**（opencode 是 8 月 20+ 版的高频发布 → 锁定基线 + 小步可控升级 + 回归三件套扩展为七项）。

### 9.11.1 G10 判定：位置参数 bug 上游无修复，维持规避

- 当前基线三站 **opencode 1.18.25**（重装于 2026-09-14 前后）。
- 上游发布现状（E2，2026-09-16 核对）：当前最新 **v1.18.31（2026-09-14）**；8 月 20+ 版本（1.18.5→1.18.25），9 月初 5 版（1.18.26→1.18.30）。**逐条核对 1.18.26~1.18.31 变更，无一条涉及"位置参数挂死/prompt 位置参数/stdin 输入"**——主题全为：Azure/Entra 登录、Claude thinking block 稳定性、provider header/streamed chunk timeout 默认 5 分钟（v1.18.27）、GPT-6 Astra、Cloudflare AI Gateway、config 兼容（v1.18.24/16）。
- **结论**：位置参数挂死**没有修复证据** → 维持"**stdin 管道形式**"（`echo "<prompt>" | opencode run -m <model>`）为唯一可靠调用形态。wrapper 与既有冒烟已固化此形式，无需改。
- **升级回归里 G10 的形态（2026-09-16 修订）**：
  - **正向判据**：stdin 管道形式产出非空结果（正在用的路径必须保持）—— **这一条是判据**，FAIL 即回滚/冻结。
  - **位置参数 = 观测项，不是判据**（原为"负向断言：仍应挂死"，2026-09-16 降级）：① **证据冲突** —— 2026-09-14 复测位置参数 **4/4 成功**（仅"间歇性慢"），与本轮"位置参数无输出"相反；② **探针区分不了"挂死"与"慢"** —— `timeout N` + 尾部取值的形式下，模型慢就被读成"仍挂死"（假 PASS）；③ 官方 CLI 参考里位置参数本就是**常规用法之一** ⇒ 它"能跑"不必然是 bug 修复（原 FAIL 文案"上游行为已变"会误导）。⇒ 该断言描述的不是确定行为，按纪律"**不可把间歇现象断言为确定行为**"；改为记录"耗时/结果"供升级窗口人工比对。`agent-cli-smoke.sh` 已把该用例改为 `INFO`（不参与 PASS/FAIL，汇总行新增 `INFO=` 计数）。

### 9.11.2 G14 版本策略：锁定基线 + 小步可控升级

**上游节奏（决策输入，E2）**：opencode 月度 20+ 版、都是 fix-level（无大版本主线）；8 月主题 = provider 无 key 登录 + Cloudflare + compaction/retry 加固 + config 兼容；9 月前半月 = Claude thinking 稳定 + 5min timeout 默认。官方给 `opencode upgrade` + `opencode doctor` 两个验证命令。

**对本框架的策略**：
1. **不追最新**：opencode 是"给谁都能装的通用 CLI"，每次发布对**我们的特定调用面**（stdin 管道 / cluster-* 直连 baseURL / timeout 注入 / skills / memory）收益近乎为零，但引入回归风险。→ **锁定基线版本 + 只在"有必须修的问题"或"累积到可评估的批量"时升级**。
2. **升级方向 = 一处试点 → 回归 → 三站铺开**：先在单站（如 A）升级跑回归，全绿再由 `agent-cli`/统一入口同步其余站，避免三站同时坏。
3. **1.18.27 timeout 语义警示**：v1.18.27 起 provider header / streamed chunk timeout **默认 5 分钟**。本框架曾在 opencode.jsonc 显式注入 `timeout:1800000`（30min）/`chunkTimeout:600000`（10min，见 O-21/O-25）——升级后必须确认**显式值不被新默认/新逻辑覆盖**（尤其长生成卡：默认 5min 对我们本地慢模型不够用）。
4. **claude/插件/记忆同步考虑**：claude 2.1.258 稳定、版本与 opencode 解耦；superpowers/document-skills 是本地镜像 marketplace 插件、随 marketplace 不是我方逐版升级；opencode memory 是 SQLite 数据（`memory.db`+`MEMORY.md`），升级不改 schema 则数据不动（回归里验证一次读写）。

### 9.11.3 G14 升级回归 SOP（把"三件套"扩为七项可执行清单）

升级单个 agent 组件（当前主要指 opencode 1.18.25→目标版）后，逐项过，**任一 FAIL 即回滚/冻结该版本**：

| # | 回归项 | 判据 | 复用资产 |
|---|---|---|---|
| ① | **4 CLI 调用形式** | `agent-cli-smoke.sh` 4/4 PASS（往期定版实测的同一脚本） | `agent-cli-smoke.sh`（站上件，已在 station_runtime）（⚠ **2026-09-22 加注**：这两点**都不成立**，原文保留仅为历史记档 —— 该件**文件头第 3 行**写明"**主控站 Git Bash 发起**"（**不是**站上件），且 `inventory/ops.yaml` 里它登记在 **`frozen_ops_scripts`**（L223）而**不是** `station_runtime`；见 [OPEN-ISSUES](../spec/d6-agent-standard/OPEN-ISSUES.md)） |
| ② | **G10（正向判据 + 位置参数观测）** | stdin 管道非空结果（**判据**）+ 位置参数耗时/结果（**观测**，不判 PASS/FAIL —— 理由见 §9.11.1） | 手测 2 条 |
| ③ | **provider 直连 baseURL** | `cluster.py providers` 的 `ep:` 全部以 `:8080`/引擎端口结尾、**零 `:4000`**；claude `baseURL` 不变 | 统一入口 `providers`（本轮新增维度） |
| ④ | **timeout 注入仍生效** | opencode.jsonc 显式 `timeout`/`chunkTimeout` 仍被尊重（≥本地慢模型需要），1.18.27 默认 5min 不反向覆盖 | `cluster.py providers` + 一次长生成冒烟 |
| ⑤ | **插件加载** | superpowers + document-skills 仍可用（`/plugin` 或技能列表非空） | TUI / `opencode agent` 列表 |
| ⑥ | **记忆读写** | opencode `memory.db` + `MEMORY.md` 升级前后均可读写（写一条→读到→大小增长）；数据未因升级重置 | `cluster.py providers` memory 行 前后对照 |
| ⑦ | **task 全链灰盒** | 一张最小 readonly 卡端到端 `exit 0 / ACCEPT`（覆盖 station-ready→slot→lock→run→golden→collect 全链，顺带确认 ⑤⑥ 在 wrapper 路径不破） | 既有 test-card |

**基准快照（升级前记录，用于 ⑥ 对照）**：三站 opencode 版本、`providers` memory 行（db 大小/MEMORY.md 行数）、`ep:` 端点行——本轮（2026-09-16）已取：A `memory.db 77824B/MEMORY.md 88 行`、B `81920B/3 行`、C `4096B/3 行`，全部 `ep=127.0.0.1:8080`。

### 9.11.4 结论与建议

- **G10 关闭（维持规避）**：上游无修复 → stdin 管道是唯一**受判**形态（正向判据固化进升级回归）；位置参数因"证据冲突 + 探针不可区分挂死/慢"降级为**观测项**（2026-09-16）。
- **G14 从"事件驱动待办"升级为"方案已定"**：版本策略（锁定+小步+试点铺开）+ 七项回归 SOP。**不新增独立脚本**（遵守 ADR-0004 D3：能复用 `agent-cli-smoke.sh` / 统一入口 `providers` / 既有 test-card 就复用），升级时照 SOP 执行 + 结果回填 OPEN-ISSUES G14。
- **触发时机**：非"现在升级"，而是"下次决定动 opencode 版本时"按此 SOP 走；当前无必须升级的理由（1.18.25 工作正常）。

## 参考源

- [agents.md](https://agents.md)（标准主页, E1 直抓 2026-09-02）

- [Claude Code: Run programmatically/headless](https://code.claude.com/docs/en/headless)（E1 直抓: --bare/--output-format/注入面/退出码/10MB/SDK）

- [Claude Code: Skills](https://code.claude.com/docs/en/skills)（E1 直抓: 四级层级/遮蔽规则/嵌套发现）

- [Claude Code memory docs + AGENTS.md 立场（"not planned", #6235）](https://code.claude.com/docs/en/memory)（E2, 经 yurukusa field guide 2026-06-03 核对转述 + #34235 issue 直抓佐证）

- [opencode: Config](https://opencode.ai/docs/config/)（E1 直抓: 优先级/project 最高/向上遍历）

- [opencode: Skills](https://opencode.ai/docs/skills/)（E1 直抓: 6 发现位置/permission 模式/名称规则）

- [opencode: SDK](https://opencode.ai/docs/sdk/)（E1 直抓: createOpencode/client-only/4096）

- B 站 memory.db 直查 + memories/ 目录布局（E1, 2026-09-02）

- 主控站/站上 rsync 可用性实测（E1, 本轮 2026-09-02: 主控站 Git Bash 无, 站上 3.2.7）

- D5 交付物（E1）: CHECKLIST §3/§6 台账、手册 §2a、ars-migrate-verify.sh / a5-nextday-verify.sh 实测记录

- ~~JetBrains 2025 调研（双文件维护损耗月均 5.3h; E2 转述）~~（**v3.4 审计剔除**：无 URL 可溯源 + 专项检索零命中，按无源断言处理）

v3 增补（E2 web 调研 2026-09-02，经调研子代理聚合；关键源）：

- [LangGraph interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts.md) / [LangGraph Functional API](https://docs.langchain.com/oss/python/langgraph/use-functional-api)（interrupt/checkpoint/resume + Retry Policy/审批）

- [CrewAI HITL 文档](https://docs.crewai.com/en/learn/human-in-the-loop)（human\_input/Webhook 暂停-恢复模式）+ CrewAI 源码（max\_iter/max\_rpm, E2）

- [AutoGen 0.4 GroupChat](http://microsoft.github.io/autogen/0.4.8/user-guide/core-user-guide/design-patterns/group-chat.html) / [SelectorGroupChat](http://microsoft.github.io/autogen/0.5.4/user-guide/agentchat-user-guide/selector-group-chat.html)（事件驱动 Actor + 状态保存恢复）

- [MetaGPT](https://github.com/FoundationAgents/MetaGPT)（[arXiv:2308.00352](https://arxiv.org/pdf/2308.00352), Code=SOP(Team) 结构化中间产物）

- [AI Scientist v1](https://arxiv.org/pdf/2408.06292) / [AI-Scientist-v2](https://github.com/SakanaAI/AI-Scientist-v2)（BFTS/自动评审；v2 相关工作 2026 年见 Nature, [sakana.ai/ai-scientist-nature](https://sakana.ai/ai-scientist-nature/)）

- [Beel & Kan 对 AI Scientist 的复现评估](https://www.comp.nus.edu.sg/~kanmy/papers/papers/2502.14297v2.pdf)（42% 实验失败/幻觉引用/3.5h 人工介入——人工审必要性实证）

- [Agent Laboratory](https://arxiv.org/pdf/2501.04227.pdf)（AMD/Schmidgall, 三阶段 + 人类反馈 +0.58 + 检查点恢复）

- [AutoSurvey](https://arxiv.org/pdf/2406.10252v2)（四阶段 + 引用溯源 + evaluator 打分）

- [Claude Code Subagents](https://docs.anthropic.com/en/docs/claude-code/sub-agents) / [claude-code-action](https://github.com/anthropics/claude-code-action/blob/main/docs/usage.md)（.claude/agents 定义/权限校验）

- [Claude Code best practices（worktree 并行）](https://www.anthropic.com/engineering/claude-code-best-practices)

- [Backlog.md](https://github.com/MrLesk/Backlog.md)（三人工检查点）/ [Task Master](https://github.com/eyaltoledano/claude-task-master)（tasks.json 持久 + 三档模型）

- [SWE-agent ACI](https://arxiv.org/pdf/2405.15793v2)（Agent-Computer Interface + guardrails 消融）

- [OpenHands Runtime](https://docs.openhands.dev/openhands/usage/architecture/runtime)（沙箱 client-server）

- [自托管 Claude Code 指南](https://www.developersdigest.tech/blog/self-hosting-claude-code-on-your-own-infra)（ANTHROPIC\_BASE\_URL 双变量重定向）

- OpenHands+LiteLLM 自托管实践（[homelab RFC, Stripe Minion 模式复述](https://github.com/jomcgi/homelab/blob/main/docs/decisions/agents/001-background-agents.md)：重试≤2 转人工/PR 留审）

v3 增补二（2026-09-02 晚，Qwen OAuth 插件实测轮）：

- [gustavodiasdev/opencode-qwencode-auth](https://github.com/gustavodiasdev/opencode-qwencode-auth)（插件本体，E1 直抓 + npm 包源码解剖）

- [OpenCode issue #11557](https://github.com/anomalyco/opencode/issues/11557)（插件进官方生态文档的提交记录，E1）

- [qwen-code 官方 auth 文档](https://github.com/QwenLM/qwen-code/blob/main/docs/users/configuration/auth.md)（E1 直抓：**"Qwen OAuth free tier was discontinued on 2026-04-15"**，/auth 菜单已移除 OAuth 选项）

- [qwen-code troubleshooting](https://qwenlm.github.io/qwen-code-docs/de/users/support/troubleshooting/)（E1：官方引导转 Coding Plan/API Key）

- [插件 issue #14 "Stopped working"](https://github.com/gustavodiasdev/opencode-qwencode-auth/issues/14)（E1：社区确认停用，2026-04-23）

- B 站实测记录（E1 2026-09-02）：device code 端点 form-encoded+PKCE 复刻仍发码；`/authorize` 同意页两轮跳回主页；token 端点 504（alibaba-ga）

v3.2 增补（2026-09-03，Anthropic coordinator 逆向轮）：

- `D:\ds\claude-code-haha-main\src\coordinator\coordinatorMode.ts`（E1 本地泄漏源码直读全文 + `src/constants/tools.ts` 工具面交叉核对——注意：本地泄漏源码，非公开文档，**不得外引 URL，只作设计参考**）

- B 站 coordinator 模式门禁实测（E1 2026-09-03）：`CLAUDE_CODE_COORDINATOR_MODE=1` 生效（模型自认 coordinator），对照组为 main agent——2.1.258 构建已开放该 feature flag

v3.3 增补（2026-09-03，Codex 逆向轮）：

- `D:\ds\codex-main\codex-rs\core\src\tools\orchestrator.rs`（E1 开源源码直读全文 553 行——codex-rs 为 Apache-2.0 开源，可正常引用其公开仓库）

- `D:\ds\codex-main\codex-rs\core\src\tools\parallel.rs` + `registry.rs` 并行判定三级面交叉核对（工具自声明/Hidden 排除/MCP annotations.readOnly 注解驱动）

v3.4 增补（2026-09-03，dsh 逆向 + G8 定案轮）：

- `D:\ds\deepseek-harness-master`（E1 开源源码直读：README/architecture.md/docs/subsystems/compaction.md/invariants.md/subagent README——MIT 开源）

- [CRAN Ubuntu 官方仓库说明](https://cran.case.edu/bin/linux/ubuntu/)（E1 直抓：noble-cran40 提供 R 4.6.\* 系列；c2d4u 停更勿用，r2u 为二进制替代）

- 两站实测基线（E1 2026-09-03）：Ubuntu 24.04.4 noble / Python 3.12.3 / apt 默认源 R 4.3.3 / cloud.r-project.org 与兰大镜像与 pypi 全可达

- 主控站版本基线（E1）：R 4.6.1 (2026-06-24 ucrt, "Happy Hop")；Cpp\_Hub fixtures 依赖提取（forecast/rugarch/urca/ARDL/midasr/Spillover/vars）

v3.6 增补（2026-09-16，单项目依赖环境隔离轮）:

- [自主编码 Agent 隔离实战：Docker microVM 沙箱（掘金, 2026-08）](https://juejin.cn/post/7672229475086696488)（E2：gVisor/runsc + 三原则 + 边界探测）
- [From a Raw Shell to a Sandboxed Coding Agent（DecodingAI, 2026-08）](https://www.decodingai.com/p/run-coding-agents-safely)（E2：agent 沙箱=执行边界；Claude/Codex 内置 jail——Seatbelt/bubblewrap）
- [Running Coding Agents in YOLO Mode（OpenReplay, 2026-07）](https://blog.openreplay.com/coding-agents-yolo-mode/)（E2：分层隔离强度 + "least-privilege 对 agent 失效，只能做成 disposable"论点）
- [Coding Agent on Agent-Sandbox and LangGraph（K8s agent-sandbox sig）](https://agent-sandbox.sigs.k8s.io/docs/use-cases/examples/langchain/)（E2：agent 沙箱 K8s 落地参照）
- [Hermes Agent 容器化沙箱：终端后端可替换（2026-08）](https://blog.csdn.net/gitblog_01144/article/details/159778618)（E2：Docker/SSH/Singularity/Modal 后端切换）
- [renv: Introduction / Package-install](https://rstudio.github.io/renv/)（E2：R 项目库 + lockfile + 全局缓存 symlink 的隔离与省盘）
- [Python Virtual Environments in 2026: venv vs conda vs uv vs Poetry](https://tutorials.technology/tutorials/python-virtual-environments-venv-conda-uv-2026.html)（E2：venv/ uv/ conda 适用边界）
- [venv vs virtualenv vs pipenv vs Poetry vs pipx vs uv: 2026 Decision Guide（CodeGym）](https://codegym.cc/groups/posts/python-venv-vs-uv-vs-poetry-2026)（E2：uv = 2026 默认的选型依据）
- [uv: Compatibility with pip and pip-tools（astral 官方）](https://docs.astral.sh/uv/pip/compatibility/)（E2：uv 虚拟环境集成 + 锁文件语义）

v3.7 增补（2026-09-16，G14/G10 版本协同矩阵轮）:

- [opencode changelog（排华版更全）](https://www.opencode.asia/zh/changelog/) / [opencode releases（GitHub 官方 feed）](https://github.com/anomalyco/opencode/releases)（E2：逐版核对 1.18.5→1.18.31；**位置参数挂死无修复记录**；v1.18.27 起 provider header/streamed chunk timeout 默认 5 分钟）
- [OpenCode in August: 20+ releases](https://www.opencode.asia/ja/news/opencode-august-roundup/)（E2：8 月发布主题——provider 无 key 登录/Cloudflare/compaction+retry 加固/config 兼容）
- [OpenCode in early September: five releases](https://www.opencode.asia/ko/news/opencode-early-september-roundup/)（E2：9 月主题——Claude thinking 稳定/5min timeout 默认/GPT-6 Astra/provider 修复）
- [opencode CLI 命令参考（runmanai）](https://opencode.runman.ai/appendix/cli.html)（E2：`opencode run` 位置参数 + stdin 管道两种官方用法并存——印证 1.18.25 位置参数挂死为 bug 而非用法错误）
- [opencode-cli（lobehub 社区 skill）](https://lobehub.com/skills/spillwavesolutions-opencode_cli)（E2：社区同样标注位置参数为常规用法）

