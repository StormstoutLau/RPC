#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""cluster_const — 统一入口的**常量层**（`cluster.py` 的拆分模块）。

为什么存在：`cluster.py` 是单文件 5000+ 行；本模块是阶段 1a 抽出的第一刀（零耦合、纯声明）。
拆分方案见 docs/2026-09-23_cluster.py模块化重构_调研与方案.md。

约束（**改这里之前先读**）：
  · 本模块**只放声明**（常量表），不放逻辑 —— 逻辑进各自的功能模块。
  · `cluster.py` 以显式 `from cluster_const import (...)` 重导出这些名字，
    使 `cluster.STATIONS` / `cluster.ROUTE` 等**外部调用点保持不变**
    （`cluster_web.py` / `rpc_check.py` 依赖 `cluster.*` 命名空间）。
  · **不要**直接 `import cluster_const` 后到处用 —— 那会把"单一真值"裂成两处引用面。
"""
from pathlib import Path

# ── 路径真值（2026-10-28 从 `cluster.py` 下沉）─────────────────────────────
# 为什么下沉：拆模块后 **flow / agent / ops 三组都要用**它（`LEDGERS`、inbox 路径等），
#   留在 `cluster.py` 会逼出"下级 import 门面"的反向依赖（门禁 `deps` 直接判 FAIL）；
#   常量层是最底层 ⇒ 放这里不产生任何新边。
REPO_ROOT = Path(__file__).resolve().parent.parent

# ── 常量层 ──────────────────────────────────────────────
STATIONS = {
    # 2026-09-16 (ADR-0006): A/B 由 `*.local` 名改为 **LAN IPv4** —— 与 C 站同一结论(见下行注释)。
    #   理由: Windows 解析 `*.local` 需 ~16-17s 且**只返回公网 IPv6**(2409:8a20:...) => 控制面经
    #   ISP IPv6 绕行而非走局域网; 实测按名 16.2s -> 按 LAN IPv4 0.18s (约 90x)。
    #   真值见 inventory/net.yaml 的 lan 段; 漂移会被门禁 stations 断言报 FAIL(不比"ssh 连不上"更难查)。
    # ★★ 2026-09-29：**路由器由桥模式改为路由模式** ⇒ 整张 LAN 重建（`192.168.1.0/24` → `192.168.10.0/24`），
    #   三站 LAN **已改为站上静态**（不再是 DHCP 租约）：末位八位组**保持不变**、只换网段段。
    #   ⇒ 真值 = `inventory/net.yaml` §lan（同源）；改动历史见
    #     docs/research/2026-09-29_路由器模式切换_LAN寻址重建与静态化方案.md。
    #   ⚠ 历史勘误（勿回改）：本列表旧值 `.33/.32/.37`（第三段为 `1`）**已随旧网段作废**；
    #     上一代勘误记录（2026-09-09 的 `.24 → .37`）保留在下方 C 站注释里作为时间线。
    "A": {"host": "192.168.10.33", "user": "scott-lau"},
    "B": {"host": "192.168.10.32", "user": "scott-lau"},
    "C": {"host": "192.168.10.37", "user": "scott-lau"},   # seaviv (2026-09-29 静态化; 沿革: 2026-09-09 原 192.168.1.24 过期 → .37; seaviv.local 可解析但保持 IPv4 规避 paramiko/IPv6)
}
# P2 #9: 站上服务用户单点（三站同用户）。换身份只改 STATIONS，不在各脚本散落。
SERVICE_USER = STATIONS["B"]["user"]
# 各站引擎 /health 端口 (A/B/C 均 8080; 原 C=18080 为过时值)
STATION_PORT = {"A": 8080, "B": 8080, "C": 8080}
ROUTE = {"m27-q4ks": "C", "qwen3-embedding-8b": "A"}     # 其余一律 B (DEFAULT_STATION)；qwen3-embedding-8b 仅 A 站
# 注: qwen3.8-flash-next 三站齐备 (2026-09-16) 但仍**保持默认 B** —— 不改既有路由行为;
# 要指定站用按站路由名 qwen3.8-flash-next-{a,b,c}。m27-q4ks 为新增, 默认归 C (源站/基线站)。
# ⚠ **别名必须以站上 infer-load 的 alias 空间为准** (`infer-list` 第一列), 不能照模型技术名自造:
#   MiniMax-M2.7 的站上规范别名是 `m27-q4ks` (infer-load 内有归一化 sed: minimax-m2.7.* -> m27-q4ks)。
#   2026-09-16 曾误用 `minimax-m2.7` 建 conf/路由 => `infer-load minimax-m2.7` 直接 "无匹配" (回归, 当日修正)。

# ── 按站路由名: 显式指明"从哪个工作站加载本地模型" ──────────────────
# 键 = 站上真实别名 + "-" + 站小写;  值 = (station, 站上真实别名)。
#
# 为什么需要: 同一别名可能在多个站都有 conf (如 gpt-oss-120b 在 A/B/C 都有), 而 ROUTE
# 只能给一个默认站。按站路由名让用户直接说"我要 C 站那个"。
# 它同时是手册 §2.2 里 `gpt-oss-c` / `nemotron-c` 的**现行替代品** —— 那两个名字是
# LiteLLM 时代的网关别名, 网关依 ADR-0002 退役后已失效 (nemotron 甚至不是站上别名)。
#
# 命名刻意用「完整别名 + 站后缀」而非「短名 + 站后缀」: 短名无法从真值表派生, 会再引入
# 一套要人工同步的命名。且因为是**精确查表** (不做后缀解析), 不存在歧义 ——
# "qwen3.8-27b-mtp-b" 到底是别名还是"别名+站后缀", 查表即知。
# 门禁 aliases 断言会校验此表与 inventory/models.yaml 的 conf 声明一致。
STATION_ROUTES = {
    # 2026-12-15: `deepseek-v4-flash-0731-b` **已删** —— 该模型 A/B/C 三站权重与缓存均已删除,
    #   B 站 conf 同日删除 ⇒ 保留按站路由名只会解析到必然失败的加载 (退役记录见
    #   inventory/models.yaml 的 known_issues)。
    # 2026-12-22: `glm-5.3-flash-b` **已删** —— GLM RPC 退役（旧权重冷存 E:\LLM Model；
    #   A/B 热副本与软链、B 站 conf 已删；见下方 RPC_MODELS 注释与迁移方案 §17）。
    # 2026-12-14: `qwen3.8-flash-next-a` / `-b` **已删** —— A/B 站均无 GGUF 权重（生产全走 halogen 容器，
    #   配方 = CONTAINER_MODELS[qwen3.8-flash-next]）⇒ 这两条按站路由名只会解析到**必然失败的本地加载**
    #   （ADR-0014 §V6.6 已记为"逐字假红"）。
    # ★ 2026-12-15 勘误: `-c` 保留，但**它不再是 llama 回退路径** —— 2026-12-10/11 清理已把 C 站 GGUF
    #   三片一并删除（2026-12-15 实测 `find /data/models/gguf -maxdepth 3 -iname '*Qwen3.8*'` 为空），
    #   `load qwen3.8-flash-next-c --backend unsloth` **必失败**；该路由名现在的用途是
    #   "在 C 站起 halogen 容器"（裸名落 DEFAULT_STATION=B，`-c` 是唯一的按站点名）。见 ADR-0014 §V6.6 勘误。
    "qwen3.8-flash-next-c": ("C", "qwen3.8-flash-next"),
    # 2026-11-09: 无审查 + 1M 档（CONTAINER_MODELS 同名配方）—— A/B 两站各一条按站路由名
    "qwen3.8-flash-next-abl-1m-a": ("A", "qwen3.8-flash-next-abl-1m"),
    "qwen3.8-flash-next-abl-1m-b": ("B", "qwen3.8-flash-next-abl-1m"),
    # 2026-11-18: stock + 1M 档（C 站正式配方）—— 裸名与 -c 都指向 C，供 cc-switch 18082 provider 使用
    "qwen3.8-flash-next-1m": ("C", "qwen3.8-flash-next-1m"),
    # 2026-12-14: Qwen4-35B-A3B 正式配方（halogen 0.23.4）—— 三站同版，按站路由名逐站可点。
    #   裸名 `qwen4-35b-a3b` 不在本条表内 ⇒ 落 DEFAULT_STATION（B），与 inventory 的 route 一致。
    "qwen4-35b-a3b-a": ("A", "qwen4-35b-a3b"),
    "qwen4-35b-a3b-b": ("B", "qwen4-35b-a3b"),
    "qwen4-35b-a3b-c": ("C", "qwen4-35b-a3b"),
    "qwen3.8-flash-next-1m-c": ("C", "qwen3.8-flash-next-1m"),
    "m27-q4ks-a": ("A", "m27-q4ks"),
    "m27-q4ks-b": ("B", "m27-q4ks"),
    "m27-q4ks-c": ("C", "m27-q4ks"),
    # 2026-12-24: Qwen3-Embedding-8B（llama-single embedding，仅 A 站；裸名经 ROUTE 落 A）
    "qwen3-embedding-8b-a": ("A", "qwen3-embedding-8b"),
    # 2026-12-23: Mistral 5 Nano（Crucible 按需引擎）—— 三站权重同在 /data/models/nemo/…；
    #   裸名默认 A 站（见 CRUCIBLE_MODELS.default_station；A 当前空闲、C/B 由 StrixFold pair 占用）。
    "mistral-5-nano-a": ("A", "mistral-5-nano"),
    "mistral-5-nano-b": ("B", "mistral-5-nano"),
    "mistral-5-nano-c": ("C", "mistral-5-nano"),
    # 2026-12-23: GLM-5.3-Flash（Crucible 按需引擎，exl3 sc_2.60bpw 包）—— 与 Nano 共用 :8790
    #   （同站互斥；加载前 reclaim_and_unload 会先停既有 Crucible）。裸名默认 A。
    "glm-5.3-flash-a": ("A", "glm-5.3-flash"),
    "glm-5.3-flash-b": ("B", "glm-5.3-flash"),
    "glm-5.3-flash-c": ("C", "glm-5.3-flash"),
}
# 与路由表解耦: 后端是站内概念, 换后端不改 alias->station 映射。C 专属键应置于本字典尾部以保前缀匹配序
# infer-load --backend 白名单; ds4 = DwarfStar (2026-09-28 并入, 见 spec/ds4-backend/DESIGN.md)
# halogen = 容器化引擎 (2026-10-21 并入): **不经站上 infer-load**, 由 cluster.py 的容器分支
#   (`_load_container_model`) 用 `containers_plan("up")` 起容器 —— 见 CONTAINER_MODELS。
#   列入本表只为让 `load --backend halogen` 通过白名单; 站内 infer-load 并不认它。
BACKENDS = {"unsloth", "llama-rpc", "llama-single", "vllm", "ds4", "halogen", "strixfold", "crucible"}
DEFAULT_STATION = "B"
# C 站 (2026-09-09): 常驻引擎为手动 /opt/llama.cpp llama-server (Vulkan, 如 nemotron Q4_K_M :8080),
# 非 systemd llama-server@*.service 单元。infer-* 工具链已补装 (load 用 infer-load, 含 pkill 兜底),
# 故 C 站 load/unload 与 A/B 同路径。C_ENGINE_UNIT(systemd 特判) 已废弃。
# 走 RPC 双机通道的模型 (resolve_alias 据此判 is_rpc)。
# qwen3.8-flash-next 已移出 RPC 双机通道 (2026-09-15)；
# ★ 2026-12-14: 其**生产路径 = halogen 容器**（`CONTAINER_MODELS[qwen3.8-flash-next]`）——
#   A/B 的本地加载路由名已删除；C 站路由名保留，但 2026-12-10/11 起**也没有 GGUF 可回退**
#   （见 STATION_ROUTES 里 2026-12-15 注）⇒ `-c` 现在等价于"在 C 站起 halogen"。
RPC_MODELS = set()
# ★ 2026-12-22: `glm-5.3-flash` RPC 已退役（阶段 E）—— 旧权重（mainline 5 分片）已冷存
#   `E:\LLM Model\GLM-5.3-Flash-GGUF\UD-IQ4_XS`（sha256 5/5 OK，清单 cold-archive-20261222.sha256）；
#   A/B 热副本与软链、B 站 `/etc/llama-instances/glm-5.3-flash.env` 已删；RPC 通道现为空集合。
#   GLM-5.3-Flash 改由 Crucible 在 A/B/C 按需 serve（包 `/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw`，
#   见 docs/2026-12-21_C站Crucible迁移方案.md §17）。以下为 RPC 历史注释。
# ★ 2026-12-15: `deepseek-v4-flash-0731` 已退役 —— 三站权重/缓存与 B 站 conf 均已删除（无热副本、
#   冷存主档亦因 CRC 读失败删除）⇒ 从本集合与 STATION_ROUTES 一并摘除；再 load 该别名只会失败。
# ── RPC worker 站字母 -> ring 地址（**CLI 便利映射**；节点真值 = B 站 nodes.env）──────────
# 2026-10-22：RPC 加载默认 = **1 head + 1 worker**（head 固定为权重所在站 B），
#   `cluster.py load <rpc模型> --worker A|C` 让用户在加载时指派 worker，不改 conf。
# ⚠ 这是**便利映射**，不是第二真值：加载前由 `rpc-nodes --all` 的声明清单校验；
#   若 nodes.env 改了 ring 地址，这里必须同步（否则 --worker 会被校验拒绝，响亮失败）。
RPC_WORKER_IPS = {
    "A": "10.10.10.1:50052",
    "C": "10.10.11.3:50052",
}
# ── 站级预留（O-179 P0 补强，2026-10-28）─────────────────────────────────
# 容量门在算「还剩多少能放」时**先扣掉它**。为什么必须有（不是保险数字）：
#   · 本集群是 UMA（AMD 8060S），权重/KV 与「显存」同池，GTT 总量 125.8G；
#   · A 站 worker 常态占用 110.7G（余 15.2G），而 2026-10-26 两次
#     worker 侧 `vk::DeviceLostError` 就发生在余 15~24G 区间 —— 「算得下」与「跑得稳」
#     之间需要一笔显式预留；
#   · 同族做法见 GPUStack 的 `worker.system_reserved.{ram,vram}`
#     （docs/research/2026-10-28_gpustack可复用性分析.md §5）。
# 取值 8G：小于一次典型 KV 增长，又不至于把「20B 级小模型」永久挡在门外。
STATION_RESERVED_GIB = 8.0
# ★ glm-5.3-flash 入表 (2026-09-29): 146.1 GiB 单文件 > 单站 124 GiB ⇒ **必须**双机层切分
#   (`-sm layer`), 与 V4-Flash 同形态。★ 2026-12-12 起引擎已**回归主线**：
#   conf 直接 pin `/opt/llama.cpp`（master-d521ac52）+ mainline 5 分片，
#   正常 `cluster.py load glm-5.3-flash` 即可，**不再需要 `--engine`**；
#   `--engine` 仅保留给**未并入主线**的变体（两端一致性由 infer-load 落 conf 的
#   LLAMA_SERVER_BIN + LLAMA_RPC_SERVER_BIN 与 `rpc-nodes --start` 透传保证）。
#   历史：2026-09-29 ~ 2026-12-11 曾必须 `--engine glm5next-20260928`（该变体引擎已删除）。
# ds4 (DwarfStar) 双机 PP 路由表 (2026-09-28, 见 spec/ds4-backend/DESIGN.md)。
# ★ ds4 在 ROCm 上**不支持 TP** —— 源码门禁原话 "tensor parallelism requires the Metal backend",
#   故双机**只有 PP** (层切片 --layers), 不提供 --tensor-parallel 路径。
# 形态对标 RPC_MODELS (别名 -> 双机编排), 但值语义不同: 值 = (coordinator 站, worker 站)。
#   · RPC 是 "master 发起 + 远端 worker" (见 _load_rpc); ds4 PP 是**对等两进程**:
#     coordinator 持 prompt/采样/客户端 API, worker 持层片 + KV 分片。
#   · 官方要求**先起 worker, 再起 coordinator** (coordinator 等 worker 注册层片路由) —— 序不可反。
DS4_PP_MODELS = {"glm53-q4": ("B", "C")}   # 值 = (coordinator 站, worker 站)
# ── 容器化模型: 别名 -> **整份 docker run 配方** (2026-10-21, 见 ADR-0014 D7) ──────────
# 与 DS4_PP_MODELS 同构 (别名 -> 特殊编排), 但**值不同**: 这里是"从零起一个容器"的全部参数,
# 由 cluster.py `_load_container_model` 交给既有的 `containers_plan("up", ...)` 生成命令 ——
# 计划与执行同源 (ADR-0012 D2), 不在别处另拼一份 docker run。
#
# ★ 只登记**经本仓实测**的字段 (ADR-0014 §V6/§V6.1):
#   · image: 0.18.13 (2026-10-22 升级) —— 升级理由: 实测 0.18.13 的 splice/nest 显著改善
#     并发公平性 (短请求 TTFT 15.77→0.80 s、流式中断 15.96→0.85 s; 代价长 prompt prefill
#     +8.9%); 0.18.12 的「prompts 更快」在冷 8k/32k 未复现 (噪声内); ★ 两版均**未改
#     Flash checkpoint**、temp=0 逐字节一致 (上游 CHANGELOG + 本仓 A/B), 故升级风险低。
#     0.18.1 起 `/v1/messages` 才把超 `max_tokens_cap`
#     (65536) 的请求钳制 (docs/claude-code.md), 而 qwen3.8-flash-next 的默认消费者就是
#     claude code。0.17.4 无此钳制 (实测: 审计类任务撞 32k cap 返回 length)。
#   · group_add: **数字 GID** 44/992 —— 组名会 rc=125 (docker 按**容器内** /etc/group 解析,
#     容器里没有 video/render); 与 ADR-0014 未实测登记 #7 的实测修正一致。
#   · volume 用 **rw** (不写 :ro): `HALOGEN_DOWNLOAD` 要往该目录写 MTP head (1.4 GiB) + tokenizer。
#   · publish 双绑: 8080 给既有客户端 (零迁移), 8731 保留引擎原生 API 面 (与 0.17.4 部署一致)。
#   · **刻意不写** HALOGEN_CTX / HALOGEN_KV_POOL_POSITIONS / PROMPT_CACHE:
#     保持镜像默认。ctx 约束的是**单请求**(非分配), pool 才是内存旋钮, 且启动可能自动下调
#     (日志打 `LOWERING THE POOL TO N`) —— 先按默认跑, 实测后再决定是否收紧 (见验证步骤)。
#   ★ 2026-11-13: **唯一例外 = HALOGEN_KV_SLOTS=4**（三站正式档）。B 站实测（docs/research/
#     2026-11-12_halogen多并发_第二容器可行性实测.md）: 4 并发聚合 51.9→95.3 tok/s、尾延迟
#     9.86→5.37 s，内存 +0.4 GB；同站第二容器因每引擎独立 pin 62.1 GiB 权重而不可行。
#     ⚠ 槽数只影响并发调度，**不改 RoPE/ctx**；C 站 1M 仍由加载时 env 注入（不在本配方）。
#     ★ 回退: `load <别名> --backend unsloth` 仍走站内 infer-load, 本表不改变那条路径。
#       ⚠ 2026-12-15: `qwen3.8-flash-next` 是**例外** —— 其 GGUF 权重三站均已删除,
#       该别名已无 unsloth 回退（详见 ADR-0014 §V6.6 勘误）。
# ★ 2026-11-09：镜像**单一真值** —— 两个容器配方共用，升级只改这里（避免两处 digest 漂移）。
# ★ 2026-11-12 升 0.19.1（EV-16 影子通过，见 docs/DEV-LOG-016）：修 #221 工具解析 / #227 写文件静默截断 /
#   #232 伪造 user 消息，并带 0.19.0 的整文件写回 +30%。**B/C 先升，A 站待窗口**（A 正被主控 claude code 使用）；
#   halogen 是单机容器、不涉 RPC 协议，混版无技术风险，但 O-181 三站同版纪律待 A 补上。
HALOGEN_IMAGE = (
    "ghcr.nju.edu.cn/peonist-ai/halogen-flash-server:0.20.7"
    "@sha256:773073448dc9ff4a8c6b6c278802e254fd5f1546764e27531aeb3b77cb13482e"
)
# ★ 2026-12-14: pin 由 `0.19.1` 校正为**三站实况 `0.20.7`**（原 pin 是 2026-11-23 升级时
#   「刻意未固化、待观察」的遗留；三站 `RepoDigests` 实测逐字一致：
#   `sha256:773073448dc9…`）。**低风险** —— 三站现役本来就是这一版，pin 只让
#   `load` 重建时不再把镜像降级回 0.19.1。Flash-Next 的 checkpoint / env 一字未改。
#
# ── Qwen4 运行镜像（双版本并存的「新版本」）──────────────────────────────────
# 2026-12-14 A 站影子 A/B（Q4-AB-01，见 spec/upstream-tracker/TRACKER.md §1.30 ④）：
#   `0.22.2 → 0.23.4` prefill 8k +5.2% / 32k +9.0%、decode +11.3%、8 并发 +8.0%、
#   warm 加载 14→13 s，工具调用 / greedy 一致性 / 10 请求 soak 全过 ⇒ Qwen4 侧切 0.23.4。
#   ★ 换源理由：`ghcr.nju.edu.cn` 的 0.23.4 tag 返 **502**，`ghcr.chenby.cn` 可用；
#     digest 与上游 GHCR 同名 tag 一致（拉取后三站实测比对，见 §1.30 ⑤）。
HALOGEN_IMAGE_QWEN4 = (
    "ghcr.chenby.cn/peonist-ai/halogen-flash-server:0.23.4"
    "@sha256:2a239d9f167f7e00a8de62c1b05065e11d2b98f41277b990756482cde08136d1"
)
CONTAINER_MODELS = {
    "qwen3.8-flash-next": {
        "backend": "halogen",
        "name": "halogen",
        # ★ 2026-10-22 (ADR-0014 #2 裁定【甲】): 按 **digest 钉死** —— tag 保留可读性, digest 才是真值。
        #   三站 `RepoDigests`/`Id` 已实测逐字一致; 更新制品 = 显式改这里的 digest (Docker 官方语义)。
        #   漂移检查 = `rpc_check --only engine` (三站在跑容器的 RepoDigests vs 本串)。
        # ★ 2026-10-29（O-181）：升到 0.18.18（上游 0.18.14–0.18.18，含 #204/#212/#214/#216）。
        "image": HALOGEN_IMAGE,
        # ★ 2026-10-25 生产权重 = **v2 `.hgn`** (ADR-0014 §V6.4/§V6.6): 只换 checkpoint 实测
        #   decode 58.16 / 54.25 vs BYO GGUF 39.42 / 35.97 (**1.48× / 1.51×**), 驻留 62.1 vs 72.0 GiB。
        #   v2 **自包含** (实测不挂 GGUF 目录即可跑, 见 o138-p3 的 results-v2):
        #     · /hgn/qwen38-flash-next-v2.hgn (62.11 GiB)
        #     · /hgn/qwen38-flash-next-ngram.hgn (47.68 GiB, **必须同目录**)
        #     · tokenizer 目录 (22 MB) —— 由 HALOGEN_TOKENIZER 指向独立挂载
        #   MTP head 由 checkpoint 自带 (GGUF 档才需要旁边那份 1.5 GiB 的 mtp.hgn)。
        # ⚠ **不再带 HALOGEN_DOWNLOAD / HF_* **: 主档 62 GB 走 HF/xet 拉不动 (o138 download-notes),
        #   分发路径 = 站间 10GbE 从 C 复制 + sha256 校验 ⇒ 配方只描述"已就位"的挂载。
        # ★ GGUF 三片退役 (2026-10-25 用户裁方案乙): 生产三站全走 halogen。
        #   ★ 2026-12-15 勘误: 当时"GGUF 只留 C 站作冷回退"已被后续清理推翻 —— C 站三片
        #   于 2026-12-10/11 删除 ⇒ 本集群**已无 GGUF 副本**,
        #   `load qwen3.8-flash-next-c --backend unsloth` 必失败
        #   (要回退到 GGUF 须先重下 ≈93.7 GB 三片 + 重建 C 站 conf)。详见 ADR-0014 §V6.6 勘误。
        "models_dir": "/data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next",
        "volume": [
            "/data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next:/hgn",
            "/data/models/hgn/peonist-ai/qwen38-flash-next-tokenizer:/tokenizer:ro",
        ],
        "checkpoint": "/hgn/qwen38-flash-next-v2.hgn",
        # ★ 2026-10-26: 预检资产声明（**容器内**路径）。宿主路径由 cluster._host_path_for
        #   从 volume 派生 ⇒ 不新增第二份 host 路径真值（DESIGN §8 不变式 6）。
        #   min_bytes 是**下限**：只抓"没到 / 被截断 / 挂错目录"，不抓版本差异/同尺寸损坏。
        #   实测 v2 62.11 GiB、ngram 47.68 GiB ⇒ 取 60/45 GiB 留 ~2 GiB 余量。
        "assets": [
            {"path": "/hgn/qwen38-flash-next-v2.hgn", "kind": "file", "min_bytes": 60 * 1024**3},
            {"path": "/hgn/qwen38-flash-next-ngram.hgn", "kind": "file", "min_bytes": 45 * 1024**3},
            {"path": "/tokenizer", "kind": "dir", "min_entries": 1},
        ],
        "device": ["/dev/kfd", "/dev/dri"],
        "group_add": ["44", "992"],
        "ipc": "host",
        "ulimit": ["memlock=-1:-1"],
        "publish": ["127.0.0.1:8080:8731", "127.0.0.1:8731:8731"],
        "env": [
            "HALOGEN_CHECKPOINT=/hgn/qwen38-flash-next-v2.hgn",
            "HALOGEN_TOKENIZER=/tokenizer",
            # 2026-11-13: 三站统一 4 槽（见本节头部实测指针）
            "HALOGEN_KV_SLOTS=4",
        ],
        "ready_timeout": 300,   # v2 冷启实测 ~3–46 s (页缓存冷时 41 s 钉权重); 300 留余量
    },
    # ── stock + 1M 能力档 (2026-11-18, C 站正式配方) ──────────────────────────
    # 与 stock 262k / abliterated 共用容器名 halogen 与 8080/8731 ⇒ 同站互斥。
    # 权重同 stock v2（qwen38-flash-next-v2.hgn + ngram），只加 1M 三件套与 max_tok 上限。
    # 实测：context=kv_pool_positions=1048576、kv_cache=int8、max_tok 32768→16384。
    "qwen3.8-flash-next-1m": {
        "backend": "halogen",
        "name": "halogen",
        "fallback_alias": "qwen3.8-flash-next",
        "image": HALOGEN_IMAGE,
        "models_dir": "/data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next",
        "volume": [
            "/data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next:/hgn",
            "/data/models/hgn/peonist-ai/qwen38-flash-next-tokenizer:/tokenizer:ro",
        ],
        "checkpoint": "/hgn/qwen38-flash-next-v2.hgn",
        "assets": [
            {"path": "/hgn/qwen38-flash-next-v2.hgn", "kind": "file", "min_bytes": 60 * 1024**3},
            {"path": "/hgn/qwen38-flash-next-ngram.hgn", "kind": "file", "min_bytes": 45 * 1024**3},
            {"path": "/tokenizer", "kind": "dir", "min_entries": 1},
        ],
        "device": ["/dev/kfd", "/dev/dri"],
        "group_add": ["44", "992"],
        "ipc": "host",
        "ulimit": ["memlock=-1:-1"],
        "publish": ["127.0.0.1:8080:8731", "127.0.0.1:8731:8731"],
        "env": [
            "HALOGEN_CHECKPOINT=/hgn/qwen38-flash-next-v2.hgn",
            "HALOGEN_TOKENIZER=/tokenizer",
            "HALOGEN_KV_SLOTS=4",
            "HALOGEN_CTX=1048576",
            "HALOGEN_ROPE_YARN=4",
            "HALOGEN_KV8=1",
            "HALOGEN_MAX_TOK=16384",
        ],
        "ready_timeout": 300,
    },
    # ── 无审查档 + 1M 能力档 (2026-11-09, O-182 试点转生产) ────────────────────
    # 与 stock `qwen3.8-flash-next` **互斥**: 容器名同为 halogen、端口同为 8080/8731,
    #   同一站同一时刻只能跑一个 (`load` 会先 `docker rm -f halogen`)。
    # checkpoint = Quat3rnion r2 (88,737,777,792 B, sha256 7bbac319…): 149 张量改动,
    #   PPL 3.134 vs stock 3.144, 拒答全除; 试点 47.27–47.96 t/s 与 stock 同档 (E1 2026-11-06)。
    # 1M 三件套 = HALOGEN_CTX / ROPE_YARN / KV8; 实测 context=kv_pool_positions=1048576、
    #   kv_cache=int8; 代价 max_tok 32768→16384 (启动日志逐字), 见手册 §3.4。
    # 挂载一律 `:ro`: checkpoint 自带 MTP head, 不需要 HALOGEN_DOWNLOAD 写模型目录。
    # 分发: A 站副本由 B 站经雷电链路 rsync + sha256 校验 (与 B 站原件逐字节一致)。
    "qwen3.8-flash-next-abl-1m": {
        "backend": "halogen",
        "name": "halogen",
        # 回退目标: 本别名没有站内 conf ⇒ `--backend unsloth` 不可用, 真正可回退的是 stock 容器配方
        "fallback_alias": "qwen3.8-flash-next",
        "image": HALOGEN_IMAGE,
        "models_dir": "/data/models/hgn/abliterated-v2",
        "volume": [
            "/data/models/hgn/abliterated-v2:/abl:ro",
            "/data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next:/ngram:ro",
            "/data/models/hgn/peonist-ai/qwen38-flash-next-tokenizer:/tokenizer:ro",
        ],
        "checkpoint": "/abl/qwen38-flash-next-v2-abliterated.hgn",
        "assets": [
            {"path": "/abl/qwen38-flash-next-v2-abliterated.hgn", "kind": "file", "min_bytes": 80 * 1024**3},
            {"path": "/ngram/qwen38-flash-next-ngram.hgn", "kind": "file", "min_bytes": 45 * 1024**3},
            {"path": "/tokenizer", "kind": "dir", "min_entries": 1},
        ],
        "device": ["/dev/kfd", "/dev/dri"],
        "group_add": ["44", "992"],
        "ipc": "host",
        "ulimit": ["memlock=-1:-1"],
        "publish": ["127.0.0.1:8080:8731", "127.0.0.1:8731:8731"],
        "env": [
            "HALOGEN_CHECKPOINT=/abl/qwen38-flash-next-v2-abliterated.hgn",
            "HALOGEN_NGRAM_TABLE=/ngram/qwen38-flash-next-ngram.hgn",
            "HALOGEN_TOKENIZER=/tokenizer",
            "HALOGEN_CTX=1048576",
            "HALOGEN_ROPE_YARN=4",
            "HALOGEN_KV8=1",
            # 2026-11-13: 1→4（B 站实测 1.84× 聚合吞吐，KV 池仍 1M 共享）
            "HALOGEN_KV_SLOTS=4",
        ],
        "ready_timeout": 300,
    },
    # ── Qwen4-35B-A3B（2026-12-14 转正式配方；三站同版 0.23.4）─────────────────
    # 背景：「双 halogen 版本」——旧版（HALOGEN_IMAGE = 0.20.7）跑 Qwen3.8 Flash-Next，
    #   新版（HALOGEN_IMAGE_QWEN4 = 0.23.4）跑 Qwen4-35B-A3B。
    #   ★ 两档**不能同时驻留**（GTT 117 GiB：Flash-Next v2 62 GiB + Qwen4 ~40 GiB 已顶满，
    #     再各带 1M KV 池必 OOM）⇒ 共用容器名 `halogen` 与 8080/8731，**同站互斥**，
    #     `load` 会先 `docker rm -f halogen`（与本表其它别名一致）。
    # 权重（三站同路径，2026-12-14 实测）：checkpoint 18,395,858,880 B ·
    #   ngram 20,480,459,136 B · drafter v1 55,716,032 B · vision 893,196,800 B + tokenizer/。
    # env 逐字取自 C 站 `halogen-qwen4-test` 的实测配方（A/B 两臂同配方，仅换镜像）：
    #   `HALOGEN_ATTN_FA=64` / `PROMPT_CACHE=2` / `PREFILL_CHUNK=32768` / `MATMUL_*` /
    #   `DRAFT_VOCAB_FILE` / `QUEUE_TIMEOUT=3600` / `ARCH=gfx1151` / `HIP_FORCE_DEV_KERNARG=1`。
    # ⚠ `HALOGEN_MATMUL_TUNING_FILE` / `HALOGEN_DRAFT_VOCAB_FILE` 指向**镜像内**路径
    #   （`/opt/halogen/*`，0.22.2 起自带）⇒ 不新增挂载；镜像缺该文件时行为由引擎兜底。
    # 实测（A 站，0.23.4，1M pool / 4 slots / bf16 KV）：prefill 8k 3,794 / 32k 4,938 t/s ·
    #   decode 189.6 t/s · 8 并发聚合 371.7 t/s · warm 加载 13 s。
    "qwen4-35b-a3b": {
        "backend": "halogen",
        "name": "halogen",
        # 回退 = 生产 Flash-Next 容器配方（本别名无站内 conf ⇒ `--backend unsloth` 无意义）
        "fallback_alias": "qwen3.8-flash-next",
        "image": HALOGEN_IMAGE_QWEN4,
        "models_dir": "/data/models/hgn/peonist-ai/halogen-qwen4-35b-a3b-ht4",
        "volume": [
            "/data/models/hgn/peonist-ai/halogen-qwen4-35b-a3b-ht4:/models:ro",
            "/data/models/hgn/peonist-ai/halogen-qwen4-35b-a3b-ht4/tokenizer:/tokenizer:ro",
        ],
        "checkpoint": "/models/qwen4-35b-a3b-ht4.hgn",
        "assets": [
            {"path": "/models/qwen4-35b-a3b-ht4.hgn", "kind": "file", "min_bytes": 17 * 1024**3},
            {"path": "/models/qwen4-35b-a3b-ht4-ngram.hgn", "kind": "file", "min_bytes": 19 * 1024**3},
            {"path": "/models/qwen4-35b-a3b-drafter-v1.hgn", "kind": "file", "min_bytes": 50 * 1024**2},
            {"path": "/models/qwen4-35b-a3b-vision.hgn", "kind": "file", "min_bytes": 850 * 1024**2},
            {"path": "/tokenizer", "kind": "dir", "min_entries": 1},
        ],
        "device": ["/dev/kfd", "/dev/dri"],
        "group_add": ["44", "992"],
        "ipc": "host",
        "ulimit": ["memlock=-1:-1"],
        "publish": ["127.0.0.1:8080:8731", "127.0.0.1:8731:8731"],
        "env": [
            "HALOGEN_CHECKPOINT=/models/qwen4-35b-a3b-ht4.hgn",
            "HALOGEN_TOKENIZER=/tokenizer",
            "HALOGEN_CTX=1048576",
            "HALOGEN_KV_POOL_POSITIONS=1048576",
            "HALOGEN_KV_SLOTS=4",
            "HALOGEN_MAX_TOK=16384",
            "HALOGEN_MAX_TOKENS_CAP=65536",
            "HALOGEN_ATTN_FA=64",
            "HALOGEN_PROMPT_CACHE=2",
            "HALOGEN_PREFILL_CHUNK=32768",
            "HALOGEN_MATMUL_ALGOS=1",
            "HALOGEN_MATMUL_BUCKET=1",
            "HALOGEN_MATMUL_TUNING_FILE=/opt/halogen/flash-tune.plan",
            "HALOGEN_DRAFT_VOCAB_FILE=/opt/halogen/draft-vocab.lists",
            "HALOGEN_PORT=8730",
            "HALOGEN_BIND=127.0.0.1",
            "HALOGEN_API_PORT=8731",
            "HALOGEN_QUEUE_TIMEOUT=3600",
            "HALOGEN_ARCH=gfx1151",
            "HIP_FORCE_DEV_KERNARG=1",
        ],
        # warm 加载 13 s；B/C 首次冷启要读 39 GB 权重 + ngram 表 ⇒ 给足 600 s
        "ready_timeout": 600,
    },
}
# ── StrixFold 双机 pair 模型（2026-12-16 纳入统一管理，ADR-0018 / 调研 2026-12-16）──
# 别名 -> 整份 pair 配方。与 CONTAINER_MODELS / DS4_PP_MODELS 同构：别名 -> 特殊编排。
# 控制站 B 执行 first_light.sh（它 ssh 到 C 起 rank0），C=rank0（API 127.0.0.1:18080），
# B=rank1；路径/身份 pin 为单一真值（迁移后全部离开家目录）。
# 2026-12-22: C 替换 A 作 rank0（A 因反复掉电/热问题退出 pair；B-C 双 USB4 直连）。
# ⚠ 本表是嵌套字典，不在 inventory 门禁 CONST_DICT_RE 的扫描范围（键名不含 PORT/ROUTE 且
#   嵌套）⇒ 由 rpc_check 的 `strixfold` 断言（check_strixfold）独立核对 conf/deploy/bundle pin。
# 运行时目录：conf /etc/strixfold、部署 /opt/strixfold、权重 /data/models/tf-port、
# 运行状态 /var/lib/strixfold（RUN_ROOT + PROMPT_DISK_DIR）。
STRIXFOLD_MODELS = {
    "deepseek-v4-flash-1214": {
        "backend": "strixfold",
        "rank0": "C",                 # rank 0（API/协调，127.0.0.1:18080；2026-12-22 由 A 迁至 C）
        "rank1": "B",
        "control": "B",               # first_light.sh 运行站（node1，ssh 到 node0）
        "conf": "/etc/strixfold/pair-1214.conf",
        # 2026-12-16 (ADR-0019 D6/B-3): PEAK_GIB 101→108；2026-12-22 C 作 rank0：conf 改
        #   RANK0_HOST=192.168.10.37（C）+ 新 sha256 66806622…（B/C 同字节）。
        # 2026-12-23 phase 2：PROMPT_CACHE_GIB=0.4 + PROMPT_DISK_GIB=32 + PROMPT_DISK_QUEUE_MIB=256（B/C 同字节；
        # 备份 pair-1214.conf.bak-phase1-20261223；更早备份 .bak-20261223）。
        "conf_sha256": "5353fe295b081610e34f0662fa53386a83571082fb7efd80c2485d9f3c687101",
        "deploy_dir": "/opt/strixfold/deploy/current",
        # 2026-12-22 影子升级：上游 main e7495f52161d（含 #129/#130/#131/#132）导入为本地 commit 23fe13fadb4a；
        #   保持既有 307f7d7c bundle；旧快照 a58d64d96274 保留供回滚；C 已同步 23fe13fadb4a。
        "deploy_commit": "23fe13fadb4a524a6ae65eae2e5cdf74839aa8b0",
        "tools": "/opt/strixfold/deploy/current/tools/dsv41-hip",
        "bundle": "/data/models/tf-port/inputs-tp2-nixlab1214-307f7d7c",
        "bundle_sha256": "c544315ca64f6d82c8a93fbe97d62e30af2280b4da9b7db9c113e1d46e7a20df",
        "engram_dir": "/data/models/tf-port/ds1214-1589ebaa",
        "vision_dir": "/data/models/tf-port/vision-nixlab1214-307f7d7c",
        "run_root": "/var/lib/strixfold/serve",
        "port": 18080,
        "health_url": "http://127.0.0.1:18080/health",
        "model_id": "dsv41",
        "size_gb": {"C": 488, "B": 585},
        "ready_timeout_s": 180,
        "stop_timeout_s": 120,
    },
}
# ── Crucible 按需引擎模型（2026-12-23 纳入统一管理，Mistral 5 Nano）──────────────
# 别名 -> 整份按需 serve 配方。与 CONTAINER_MODELS / STRIXFOLD_MODELS 同构：别名 -> 特殊编排，
# 但**不经 infer-load、不装 systemd unit、不常驻**：由 cluster.py 直接以站上 `~/crucible/crucible serve`
# 起停（无 systemd unit 天然满足「用完即停」；`~/.crucible-state` 仅 C 站历史遗留，不影响配方）。
# 权重三站同路径 `/data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3`（63.3 GB，revision 钉死 9cd610c3）。
# 默认站 A（当前空闲；C/B 被 StrixFold pair 占用）；按站路由名 `mistral-5-nano-{a,b,c}`。
# 端口 8790 仅绑 127.0.0.1（`inventory/ports.yaml` 已登记 managed/on_demand）；API 无鉴权同 halogen/StrixFold。
# 实测（2026-12-22，迁移方案 §10/§17）：`--streams 4 --ctx 1048576 --lookup 7`，足迹 ≈52 GiB，
# 1M ctx（4×262144）可放；`/v1/models` id `nemochonk-nano-95b-a7b-preview`；decode ~70–79 t/s。
# ★ 2026-12-26：A 站 v0.58.2 影子实测（16K prefill + native_prefill 默认）GTT 60.00→67.96 GB、
#   MemAvail 66.0→58.4 GiB ⇒ `mem_gib` 52→60（预检/预估 `mem_gib+8=68 GiB`）；现役 v0.55.0 实际
#   足迹仍 ≈52 GiB，预算提前覆盖 v0.58.2（full-k54 trunk 安装/验收方式见迁移方案 §22.2）。
# ★ 2026-12-26：三站切 Crucible v0.58.2；Nano 配方加 `--trunk $HOME/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6`
#   （full-k54 pinned 三文件 1.88 GB，sha256 已入迁移方案 §22.2；回退 = 去掉 `--trunk` 或上游 `--nemo-trunk stock`）。
#   v0.58.2 插件 sha256 23fdc575… / spill key nemochonk-kv-v3（已内置 Q8_G64，无独立开关）。
# ★ 2027-01-02：A 站 v0.63.0 影子验收 PASS（Nano prefill +13.8%/+6.7%、GTT 67.78→62.42 GB、MemAvail +4.98 GiB；
#   GLM prefill +2.3%/+2.1%、decode 持平）→ 三站切 Crucible v0.63.0（commit 986eb9d1…，9 插件含 hy4flash；
#   旧 v0.58.2 tar 冷存 E:\LLM Model，站上 ~/crucible-v0.58.2 回滚；B/C 仅安装切换未实跑，迁移方案 §24）。
# ⚠ `--state-dir` 与 `--conversation-cache-mib 0` 在 Nano 上会报 "needs session replay" ⇒ 配方不带。
CRUCIBLE_MODELS = {
    "mistral-5-nano": {
        "backend": "crucible",
        "default_station": "A",
        "stations": ["A", "B", "C"],
        "binary": "$HOME/crucible/crucible",
        "checkpoint": "/data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3",
        "port": 8790,
        "model_id": "nemochonk-nano-95b-a7b-preview",
        "health_url": "http://127.0.0.1:8790/health",
        "args": ["--host", "127.0.0.1", "--port", "8790", "--streams", "4",
                 "--ctx", "1048576", "--lookup", "7", "--no-update-check",
                 "--trunk", "$HOME/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6"],
        "log": "$HOME/crucible-nano.log",
        "pidfile": "$HOME/.crucible-nano.pid",
        "size_gb": 63.3,
        "mem_gib": 60.0,
        "ctx_native": 1048576,
        "quant": "4.41bpw",
        "ready_timeout_s": 300,
        "stop_timeout_s": 60,
        "version": "v0.63.0",
        "commit": "986eb9d1169e7678dc3c3526ae8622f01deb7b13",
    },
    # 2026-12-23: GLM-5.3-Flash 纳入统一管理入口（原 RPC 退役后改 Crucible 按需，迁移方案 §17/§19）。
    # 包：turboderp/GLM-5.3-Flash-exl3 sc_2.60bpw（109,001,745,062 B / 15 shards；三站同路径）。
    # 实测配方（迁移方案 §17 line 684）：`--streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0`
    #   → glm5next load 108.75 GB、Sessions 4 of 262,144、`/v1/models` id `glm-5.3-flash` max_model_len 262144；
    #   驻留 GTT ≈114.3 GB（A 站加载后 MemAvailable ≈14 GiB）⇒ 内存门取 108+8=116 GiB（A 空闲 122 / C 空闲 119 可放）。
    #   裸名默认 A（不触碰 C/B 的 StrixFold pair）；显式 `-b/-c` 会按既有 StrixFold 互斥先停 pair 再预检。
    # ⚠ 与 mistral-5-nano 共用 :8790（同站互斥）；`_crucible_stop(station, None)` 会先停站内全部 Crucible。
    # ⚠ GLM 配方必须带 `--conversation-cache-mib 0`（Nano 带此参数会报 needs session replay ⇒ 仅 GLM 配方带）。
    "glm-5.3-flash": {
        "backend": "crucible",
        "default_station": "A",
        "stations": ["A", "B", "C"],
        "binary": "$HOME/crucible/crucible",
        "checkpoint": "/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw",
        "port": 8790,
        "model_id": "glm-5.3-flash",
        "health_url": "http://127.0.0.1:8790/health",
        "args": ["--host", "127.0.0.1", "--port", "8790", "--streams", "4",
                 "--ctx", "262144", "--lookup", "7", "--conversation-cache-mib", "0",
                 "--no-update-check"],
        "log": "$HOME/crucible-glm.log",
        "pidfile": "$HOME/.crucible-glm.pid",
        "size_gb": 109.0,
        "mem_gib": 108.0,
        "ctx_native": 262144,
        "quant": "exl3-sc_2.60bpw",
        "ready_timeout_s": 300,
        "stop_timeout_s": 60,
        "version": "v0.63.0",
        "commit": "986eb9d1169e7678dc3c3526ae8622f01deb7b13",
    },
}
# LiteLLM 网关服务 :4000 已退役 (2026-09-13): ADR-0002 决策 C 后链路一律直连各站引擎端口。
# 2026-09-16: opencode provider 名统一为 `local`（三站实况仅 local + openrouter）；旧名 "cluster-litellm" 已不存在。
# 网关已无活依赖。故移除 LITELLM_BASE / KEY_FILE / read_key 及 status/e2e 对网关的硬依赖。
HTML_OUT = Path(__file__).parent / "cluster_status.html"
SSH_TIMEOUT = 8


PANELS = [
    ("Beszel 监控", "http://192.168.10.32:8090"),
    ("Cockpit B", "https://192.168.10.32:9095"),
    ("Cockpit A", "https://192.168.10.33:9095"),
    ("Cockpit C", "https://192.168.10.37:9095"),
]
