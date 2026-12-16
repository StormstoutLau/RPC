# ADR-0019: StrixFold 阶段 B — Agent 接入面、观测适配与互斥加固

---

id: ADR-0019
type: adr
version: 1.7
status: accepted
date: 2026-12-16
updated: 2026-12-16
depends: [ADR-0004, ADR-0015, ADR-0018]
upstream: [ADR-0004, ADR-0015]

---

> **Feature**: 承接 [ADR-0018](ADR-0018-StrixFold引擎引入与1214统一纳管.md) 阶段 B 的深度调研（[阶段 B 调研](../docs/research/2026-12-16_StrixFold-1214阶段B深入调研.md) v0.2 §10），按用户 2026-12-16 B-0 拍板结果，为 A/B/C 三站建立 **127.0.0.1:18084 StrixFold 访问面**（A 站本地转发 + B/C SSH 隧道）、更新 **opencode / Claude Code provider 基线**，并明确 B-1→B-5 的分阶段授权与验收门。
> **创建日期**: 2026-12-16 ｜ **决策者**: Scott (鹏) + agent
> **状态**: accepted（**B-0 已拍板；B-1、B-2、B-3、B-4、B-5 全部实施并验收通过（2026-12-16）；阶段 B 完成**）
> **与 ADR-0004 / ADR-0015 的关系**: **增量修订** —— 为「零自加载 / 无 daemon」追加 **可枚举的隧道/转发单元例外**（`strixfold-relay.socket` / `strixfold-relay.service` / `strixfold-tunnel.service`），不推翻其正文与 `rpc-bridge` 例外。
> **适用**: StrixFold / 1214 的跨站 agent 访问面、provider 基线、观测适配、互斥与运维加固；**不**改变阶段 A 已验收结论、其它引擎配方或主控 `agent-cli.ps1` 路由表

---

## 元数据

| 字段 | 值 |
|---|---|
| 编号 | ADR-0019 |
| 日期 | 2026-12-16 |
| 状态 | accepted（B-0 拍板；B-1～B-5 全部实施并验收通过 2026-12-16；阶段 B 完成） |
| 决策者 | Scott (鹏) + agent |
| 相关文档 | [阶段 B 深入调研](../docs/research/2026-12-16_StrixFold-1214阶段B深入调研.md) · [阶段 A 调研与实施](../docs/research/2026-12-16_StrixFold-1214统一纳管调研与方案.md) · [Hermes 去留调研](../docs/research/2026-12-16_Hermes去留与免费Agent-CLI及NousPortal调研.md) · [ADR-0018](ADR-0018-StrixFold引擎引入与1214统一纳管.md) · [ADR-0004](ADR-0004-统一管理入口为唯一管理面.md) · [ADR-0015](ADR-0015-飞书远程操作桥接引入.md) · [`inventory/ports.yaml`](../inventory/ports.yaml) · [`inventory/agent-runtime.yaml`](../inventory/agent-runtime.yaml) · [`ops/station-bin/README.md`](../ops/station-bin/README.md) |
| 取代 | 无（新增）；对 ADR-0004「无 daemon」与 ADR-0015「唯一常驻例外」是**增量枚举例外**，不取代其正文 |

**证据等级约定**：E1 = 本会话实测/读码；E2 = 前会话实测留档；E3 = 外部文档；E4 = 推断。

---

## 范围声明（先于一切）

本 ADR 只约束 **阶段 B** 的实施边界；不改变：

- 阶段 A 已验收的路径/配方/pin/门禁（`/etc/strixfold`、`/opt/strixfold`、`/data/models/tf-port`、`STRIXFOLD_MODELS`、`strixfold` 门禁）；
- 1214 引擎服务面：**`SERVE_HOST=127.0.0.1` / `SERVE_PORT=18080` 不变**（阶段 A D5 安全边界继续生效）；不改 1214 无鉴权事实、不暴露 LAN；
- opencode / Claude Code 的**默认模型**（opencode `opencode/nemotron-3-ultra-free`、Claude Code `claude-opus-4-6` + 8731 halogen）；
- 其它引擎（unsloth / llama-rpc / llama-single / vllm / halogen）配方与启动路径（B-3 的互斥加固只加**fail-closed 前置检查**，不改引擎配方）；
- `rpc-bridge`（ADR-0015）、主控 `agent-cli.ps1`/cc-switch 隧道（18081–18083，不在 B-1 范围）；
- Hermes（已于 2026-12-16 三站完整卸载，阶段 B 不纳入、不恢复）。

---

## 背景（Context）

阶段 B 调研（v0.2）E1 取证结论：

1. **协议兼容成立但体验受限**：1214 的 `/v1/messages`（非流/SSE/tools/`count_tokens`）与 `/v1/chat/completions` 兼容 Claude Code CLI 与 opencode 协议层；但**无前缀缓存**（7,008-token 同 prompt 两次 4.59s、`cache_read=0`），Claude Code 31k 输入 TTFT 25.6s，prefill ~1,250–1,500 tok/s ⇒ 交互式多轮每轮重算完整 prompt，**不能当默认模型**。
2. **接入通路**：1214 仅 A 站 loopback `127.0.0.1:18080` 提供 API（无鉴权）；B/C 经既有 SSH BatchMode 通道实测可 `-L` 转发到 A:18080；三站 `18084` 空闲，三站均有 `/lib/systemd/systemd-socket-proxyd`；linger 状态 A=yes、B/C=no（故隧道采用 system 单元避免依赖 linger）；主控已有 18081–18083 隧道只到三站 :8080。
3. **provider 现状**：opencode 三站同字节（sha256 `3cd0ab55…`，2,735 B），provider 仅 `local(8080)`/`openrouter`，默认模型 `opencode/nemotron-3-ultra-free`；Claude Code 三站 `settings.json` 按站 sha 写死 `inventory/agent-runtime.yaml`（A/C 1M 档、B 120k 档），base 8731 halogen；`rpc-bridge` 走 B 本地 claude→halogen；wrapper/隧道目前不在门禁基线。
4. **治理约束**：`ADR-0004` 确立零自加载/无 daemon；`ADR-0015` 将常驻例外收窄为**唯一** `rpc-bridge.service`。B-1 新增隧道/转发单元若不经 ADR 立例外，即绕过该纪律。
5. **阶段 B 其余项现状**：三站 `cluster-ttl.timer` 均 disabled、`TTL_ENABLED=0`；`/var/tmp/halo-gpu.lock` 仅 StrixFold 使用（llama/halogen 不碰）；`serve_idle` 在只读 DEPLOY 树（root 0444/0555 + `DEPLOY.json` 逐文件 sha256），`PEAK_GIB=101` 低于现役 1M/4 流 GTT 实测（≈106.45/105.52 GiB）。

**B-0 用户拍板（2026-12-16）**：① 隧道 = 18084 + A 本地转发（不改 `SERVE_PORT`）；② agent 范围 = opencode + `claude-1214`（Hermes 不纳入）；③ 默认模型不变、仅显式 opt-in；④ TTL 暂不实现 pair 动作面（仅只读可见 + 文档约束）；⑤ OS 锁 = 轻量 fail-closed + 修正 `PEAK_GIB`（统一 flock 延后；`serve_idle` 补丁单独定）；⑥ 新立本 ADR 并按 B-1→B-5 逐个验收。

---

## 决策（Decision）

### D1. 访问面：三站统一 `127.0.0.1:18084`（A 本地转发 + B/C SSH 隧道）

- **A 站（rank0 所在）**：system systemd 单元 `strixfold-relay.socket` + `strixfold-relay.service`，由 `systemd-socket-proxyd` 把 `127.0.0.1:18084` 转发到 `127.0.0.1:18080`（按连接激活；socket 单元常驻监听，空闲无常驻转发进程）。
- **B / C 站**：system systemd 单元 `strixfold-tunnel.service`（`User=scott-lau`、`Environment=HOME=/home/scott-lau`、`Restart=always`、`RestartSec=2`），执行
  `ssh -N -o ExitOnForwardFailure=yes -o BatchMode=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -L 127.0.0.1:18084:127.0.0.1:18080 scott-lau@192.168.10.33`。
- **不改** `pair-1214.conf` 的 `SERVE_PORT=18080`（保持阶段 A conf sha pin/门禁/文档一致）；**不改** 1214 的 loopback 绑定。
- **端口真值**：[`inventory/ports.yaml`](../inventory/ports.yaml) 新增 `18084`（scope `[A, B, C]`、`bind/expect_bind: 127.0.0.1`、owner 记 A 转发器/B/C ssh 隧道），`expect_bind` 参与 `stations` (d) 暴露面检查。
- **生命周期**：隧道/转发单元随系统自启，**不依赖 1214 是否加载**；1214 未加载时请求连接失败，不自动加载 pair（零自加载）；错误提示/使用前置条件写入手册。
- **量测**：B-1 对经隧道的中等/长 prompt 做一次耗时记录（文本 MB 级相对 prefill 百秒级可忽略，但需实测留证）。

### D2. 常驻例外：为隧道/转发单元追加可枚举例外（修订 ADR-0004 / ADR-0015 的边界）

- 在 ADR-0004「无 daemon」与 ADR-0015「唯一常驻例外 `rpc-bridge`」的既有纪律上，**追加仅限以下 3 个单元名**的例外（按站枚举）：
  - A：`strixfold-relay.socket`、`strixfold-relay.service`（socket 激活的本地回环转发）；
  - B：`strixfold-tunnel.service`（SSH 本地转发到 A:18080）；
  - C：`strixfold-tunnel.service`（同 B）。
- 边界写死：全部 `User=scott-lau`/非 root、仅监听 `127.0.0.1`、不新增出网（SSH 走既有管理 LAN 通道）、不写/不读模型凭据、不加载模型；隧道 `Restart=always` 仅恢复访问通路，不构成自加载。
- 同步更新 `adr/README.md` 的阅读顺序/ADR 清单与 [`inventory/agent-runtime.yaml`](../inventory/agent-runtime.yaml) 中「唯一常驻例外」的注记（ADR-0015 原文不改写，例外以本 ADR 为准）。

### D3. Agent 接入范围与 provider 基线

- **范围**：opencode + Claude Code（`claude-1214` wrapper）。**Hermes 不纳入**（已于 2026-12-16 三站卸载；无免费额度收益、需明文 key 配置）。
- **opencode**（三站同字节，`stations` (a) 对账）在 `~/.config/opencode/opencode.jsonc` 的 `provider` 增加 `strixfold`：
  - `baseURL: http://127.0.0.1:18084/v1`；`apiKey: {file:~/.config/rpc/unsloth.key}`（复用既有文件引用，不写明文）；`timeout: 1800000`、`chunkTimeout: 600000`；
  - `models.dsv41`：`limit.context=1000000`、`limit.output=16384`（保守值；后续实测再调）；
  - **默认 `model` 不改**（仍 `opencode/nemotron-3-ultra-free`），1214 仅通过 `-m strixfold/dsv41` 显式选择。
  - `inventory/agent-runtime.yaml` 增加 `opencode.sha256` 基线；`stations` (a) 对 opencode.jsonc 按该 sha 对账（不再只要求三站一致）。
- **Claude Code**：不改 `~/.claude/settings.json`（per-station sha 基线不动）；新增三站同内容可为的 wrapper `/usr/local/bin/claude-1214`（仓库副本 [`ops/station-bin/claude-1214`](../ops/station-bin/claude-1214)）：
  - `exec claude --settings '{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:18084","CLAUDE_CODE_MAX_CONTEXT_TOKENS":"1000000","CLAUDE_CODE_MAX_OUTPUT_TOKENS":"16384"}}' "$@"`
  - 不改默认模型名/`modelOverrides`（1214 接受任意模型名并恒返回 `dsv41`）；复用全局 `apiKeyHelper`（1214 不校验 key）。
  - wrapper 纳入 `ops/station-bin` + `STATION_BINS`（`gates` 逐站 md5 对账）与 `inventory/ops.yaml` 的 `station_runtime`/`shell_strict`（`set -euo pipefail`）。
- **观测**：`cluster.py providers` 增加 `strixfold` provider 展示、`claude-1214` wrapper 存在/指纹、18084 隧道健康（HTTP 状态；pair 未加载时为连接失败，不判故障）。

### D4. 默认模型与显式选择策略

- **三站默认模型不变**：opencode 默认 `opencode/nemotron-3-ultra-free`；Claude Code 默认 `claude-opus-4-6`/8731 halogen（`rpc-bridge` 亦依赖 B 的 claude→halogen 8731）。
- 1214 仅作为显式 opt-in（`opencode -m strixfold/dsv41`、`claude-1214 ...`）；文档明确：pair 占 A+B、无前缀缓存、交互轮次 prefill 代价高、加载前需 `cluster.py load deepseek-v4-flash-1214`，未加载时隧道虽监听但请求失败（不自动拉起）。
- 若后续要改默认模型，须另立决策/修订本 ADR 并同步 `settings.json`/agent-runtime 基线与桥接影响评估。

### D5. TTL：暂不实现 pair-aware 动作面（仅只读可见）

- 三站 `TTL_ENABLED=0`、`cluster-ttl.timer` 均 disabled；`cluster-ttl` 只认 `llama-server`/`flash_serve`，不认识 tensorfold；不修改 `ops/station-bin/cluster-ttl` 的动作路径，不启用定时器。
- **B-2** 在 `cluster.py ttl status` / Web 中增加**只读**的 pair 状态展示（说明「pair 由人工/`cluster.py` 管理」），避免把「无引擎」误读为健康；文档明确「开启 B/C/A 的 TTL 前必须先实现 pair-aware TTL 并另裁」。
- 若未来要自动释放 pair：按阶段 B 调研 §4.3 设计（B 站唯一 owner、A 只报告不动作、通过 SSH 取 A `/metrics` 的 `tensorfold:` 指标做差分、缺指标不动作、动作走 `first_light.sh down` 并复核），以修订本 ADR 或新 ADR 授权。

### D6. 互斥加固：轻量 fail-closed + 修正 `PEAK_GIB`；统一 flock 延后

- **B-3 范围（仓库可改件）**：
  - `ops/station-bin/infer-load` 开头增加显式 pair 检测（存在 `tensorfold-nati`/`tf-dsv41-lanes` 则快速 abort，不进入 pkill/加载）；
  - `ops/station-bin/load-gate` 增加 tensorfold pair 的 fail-closed 检查（或将其纳入"已有实例"判据），保持既有四条规则与输出格式兼容；
  - `/etc/strixfold/pair-1214.conf` 的 `PEAK_GIB` 按 B-3 实测空载 `MemAvailable` 与现役 1M/4 流峰值上调（候选 106–108；须满足 `PEAK_GIB+8 ≤ 空载 MemAvailable` 且高于现役峰值），同步更新 `STRIXFOLD_MODELS.conf_sha256` pin 与阶段 A A-1 证据注记；
  - `cluster.py` 既有双向互斥（阶段 A）不动。
- **`serve_idle` 的 `llama-server`/`flash_serve` 进程名单缺口**：`serve_lib.sh` 位于只读 DEPLOY 树（root 0444/0555 + `DEPLOY.json` 逐文件 sha256），不得直接改站上文件；优先走 upstream 补丁，或在后续修订中**显式登记本地 delta 及其升级/校验流程**。B-3 先交付仓库可改件与 PEAK_GIB，未覆盖部分列为 B-3 待办/已知边界，不静默。
- **不做统一 `/var/tmp/halo-gpu.lock`**：让 llama-serve-instance/studio/RPC/容器全生命周期持锁的改动面与死锁风险大；仅在后续出现真实冲突事故或明确需求时另立 ADR 评估。

### D7. 分阶段授权与验收（B-1 → B-5 逐项）

| 阶段 | 内容（以阶段 B 调研 §7 为准） | 授权/验收 |
|---|---|---|
| **B-1** | 18084 访问面（A relay + B/C tunnel system 单元）+ ports.yaml 登记；opencode `strixfold` provider（三站同字节）+ `agent-runtime.yaml` sha 基线；`claude-1214` wrapper 进 `STATION_BINS`/`station_runtime`/`shell_strict`；`providers` 观测升级；文档/手工册更新 | 验收门见「验证」；通过后方可进入 B-2 |
| **B-2** | reqlog/probe_metrics/Web metrics 支持 tensorfold；e2e/status/versions/estimate/providers 适配；flow 显式拒绝或 pair 安全分支；ttl status 只读 pair 展示 | 每命令输出正确 + 门禁全绿 |
| **B-3** | 互斥加固（D6）：infer-load/load-gate fail-closed + PEAK_GIB + 测试/文档；`serve_idle` 缺口处置留档 | 双向/直连绕过测试通过且不伤在线服务 |
| **B-4** | **仅只读状态与文档约束**（D5；pair-aware TTL 动作面延后，不交付卸载动作） | ttl status/Web 显示正确，三站 TTL 仍关闭 |
| **B-5** | nodes.env 陈旧 C 节点/ConnectTimeout、run 目录保留、升级 runbook、故障注入演练、监控建议 | 2min 超时消除、演练留档、最终服务稳定 |

每阶段完成后更新阶段 B 调研文档/Open Issues 与本 ADR 修订历史；**上一阶段未验收不进入下一阶段**（承 ADR-0007/阶段 A 的 A-0…A-8 纪律）。

### D8. 回退方案（逐项可逆）

- 访问面：`sudo systemctl disable --now strixfold-relay.socket`（A）/`strixfold-tunnel.service`（B/C）→ 删除 unit → `daemon-reload`；不影响 1214/其它引擎。
- opencode：恢复三站 `opencode.jsonc` 备份（B-1 前 sha `3cd0ab55…`）；恢复 `agent-runtime.yaml` 基线并重跑门禁。
- Claude wrapper：移除 `/usr/local/bin/claude-1214`（从 `STATION_BINS`/`station_runtime`/`shell_strict` 同步移除）；`settings.json` 从未修改。
- ports.yaml：18084 条目移除（或按维护约定移入 deprecated）；重跑 `derived_view.py --emit`。
- PEAK_GIB/conf：回退 conf 并恢复 `STRIXFOLD_MODELS.conf_sha256`（B-3 回退）。

---

## 考虑的替代方案（Alternatives Considered）

| 方案 | 未选理由 | 何时可能改选 |
|---|---|---|
| **改 `SERVE_PORT=18084` 省去 A 转发** | 要改 conf sha pin、`STRIXFOLD_MODELS`、`cluster_ssh.py` 硬编码 18080、`ENGINE_PORTS`、tests/docs；18084 在 A 是引擎/B/C 是隧道，ports.yaml 同端口单分组不可重复只能混合 owner；只省一个可 socket 激活的转发器 | 若未来 A 站无法使用 systemd-socket-proxyd 或需彻底统一单端口语义（另立修订） |
| **LAN 直连 1214**（`SERVE_HOST=0.0.0.0` 或 LAN IP，加网关/鉴权） | 1214 无鉴权，违反阶段 A loopback 边界；需防火墙/令牌网关/审计，不是 B-1 低风险改动 | 将来需要独立认证/配额网关时另立 ADR |
| **同时适配 Hermes / 其它 CLI** | Hermes 已卸载、无免费额度收益、需恢复明文 key 配置与新基线；增加维护面 | 用户重新要求使用 Hermes 时按新需求立项 |
| **把 1214 设为默认模型** | 无前缀缓存、31k 输入 TTFT 25.6s、多轮 prefill 代价高；pair 占 A+B 且加载会停 A/B 其它引擎；未加载时默认 provider 直接失败；破坏 B 站 `rpc-bridge`→halogen 8731 语义 | 若未来有前缀缓存/更快引擎且确定长期驻留 pair |
| **B-0 即实现 pair-aware TTL（默认关）** | 三站 TTL 全关、timer 全 disabled，无现网需求；跨站停机逻辑风险（误停/部分死亡）高于收益 | 用户计划启用 TTL 时，必须先实现并 dry-run 验收（修订本 ADR） |
| **直接统一 `/var/tmp/halo-gpu.lock`** | 需改 llama-serve-instance、unsloth studio、rpc-serve-instance、halogen 容器启动与容器侧持锁/崩溃释放；跨两站锁顺序与 1800s 等待语义复杂 | 出现真实并发冲突事故或长期需求时另立 ADR |
| **不立 ADR 直接实施阶段 B** | 违反 ADR-0018 D4（阶段 B 另裁）与失效条件；新增常驻单元绕过 ADR-0004/0015 纪律；provider/安全边界无裁定留痕 | 无 |

---

## 后果（Consequences）

**正面**

- 三站 agent 获得统一、仅 loopback 的 1214 访问口 `127.0.0.1:18084`；引擎面 `18080` 不动，阶段 A pin/门禁/回退保持有效。
- provider 改动全部可机判：opencode sha 基线 + wrapper 进 `STATION_BINS` + ports.yaml 18084 + `strixfold`/`gates`/`stations` 门禁。
- 常驻例外从「1 个」变成「可枚举的 4 个单元名」，仍窄且可审计；不影响零自加载与其它引擎。
- 默认模型/桥接/其它引擎行为不变，回退简单。

**负面 / 代价**

- 新增 3 个 systemd 单元（A 2 个 + B/C 各 1 个）需维护、监控；B/C SSH 隧道进程常驻（断线自动重连）。
- 隧道为无鉴权 HTTP 加一层 SSH 加密通道，不改变「能 SSH 到 A 的服务用户即可调用 1214」的信任边界（凭证管理仍关键）。
- 锁统一、pair TTL 自动释放继续缺失（已登记为延后/边界）。
- `serve_idle` 的 llama/flash_serve 进程名单缺口在 B-3 前仍靠 PEAK_GIB+MemAvailable+`cluster.py` 互斥兜底。

**中性 / 需后续行动**

- B-1 验收需实测 `claude --settings` env 覆盖优先级与 opencode 端到端工具循环；未通过时须调整 wrapper/provider 配置后再验收。
- 隧道长 prompt 延迟与 `sshd PermitOpen` 收紧评估记录在 B-1 验收。
- ADR 清单/文档索引/agent-runtime 注记需随 B-1 同步更新。

---

## 验证（Validation）

**B-0 前置证据（E1，2026-12-16，详见阶段 B 调研 §10）**

- 三站 18084 空闲；A linger=yes、B/C=no；三站均有 `systemd-socket-proxyd`；B/C→A SSH BatchMode 通；18080 在 A 监听（tensorfold-native）。
- 三站 opencode.jsonc 同 sha256 `3cd0ab55…`；Claude settings per-station sha 与 `agent-runtime.yaml` 一致；三站 TTL 关闭、timer disabled。

**B-1 验收门（2026-12-16 实施并验收，E1）**

| # | 验收项 | 状态 / 证据 |
|---|---|---|
| V1 | 三站 `systemctl is-enabled/is-active`：A `strixfold-relay.socket`、B/C `strixfold-tunnel.service`；`ss -ltn` 三站仅见 `127.0.0.1:18084`（无 `0.0.0.0`/LAN 绑定） | ✅ PASS：A `strixfold-relay.socket` enabled/active，`strixfold-relay.service` 空闲后按预期 inactive（socket 激活，`--exit-idle-time=30s`）；B/C `strixfold-tunnel.service` enabled/active（`ssh -N -L`）；三站 `ss` 仅 `127.0.0.1:18084`，A 另 `127.0.0.1:18080`（引擎面不变） |
| V2 | 三站 `curl -s http://127.0.0.1:18084/health` → 200（model=dsv41） | ✅ PASS：三站均 200，`model=dsv41`、`status=ok`、`context_length=1046510` |
| V3 | 三站 `opencode run -m strixfold/dsv41 ...` 端到端成功（含工具循环/最小提示） | ✅ PASS（最小提示）：A 25.8s / B 19.4s / C 20.8s，输出 `OK`、RC=0（B 有 plugin rate-limit 提示属其自身节流，不影响结果）；工具循环/compaction 未专项测 |
| V4 | 三站 `claude-1214 -p ...` 成功（证明 `--settings` env 覆盖 18084 与窗口变量）；三站 `settings.json` sha 不变 | ✅ PASS：三站 `subtype=success/is_error=false/result=OK`，input tokens 42548/41404/41705，TTFT 33.83/32.96/33.57s，duration ≈33–34s；三站 `settings.json` sha 仍为 A/C `be2f6ca7…`、B `d291364d…` 未变；⚠ 输出仍显示 `contextWindow=200000`（见未实测登记 3） |
| V5 | `opencode.jsonc` 三站同字节且 sha 与 `inventory/agent-runtime.yaml` 基线一致；`strixfold` provider 在 `cluster.py providers` 可见 | ✅ PASS：三站 sha256 `78b593d487a76b8d…` == `agent-runtime.yaml` 基线；`providers` 三站均显示 `strixfold key:ref ep:127.0.0.1:18084`、`tunnel :18084 listen=1 health=200`、`wrapper claude-1214 present e5e9519641f8b30e` |
| V6 | `ports`/`stations`/`secrets`/`gates`/`strixfold`/`shell-strict`/`scripts` 及文档门禁 PASS；`STATION_BINS` 含 `claude-1214` 且三站 md5 == 仓库副本 | ✅ **最终 PASS（v1.2 已清理既有红灯）**：`strixfold` PASS（含 18084 三站监听+单元 active/enabled）、`ports` PASS（managed 15 · third_party 10）、`secrets` PASS、`shell-strict`/`scripts`/`station-layout`/`syntax`/`deps`/`facade`/文档门禁 PASS；`claude-1214` 三站 md5 `9706bfa8…` == 仓库副本；**`gates` PASS 42/42**（完成 O-196 站上件三站同步：`infer-load` 300s 超时修复部署三站、`llama-serve-instance` mem-precheck 钩子同步仓库+三站、`llama-mem-precheck` 部署 B/C 并纳入 `STATION_BINS`；`check_gates` 对 pair 运行中的 A/B 不再以内存余量≤0 判 FAIL）；**`stations` 无红灯**（B 站 artex 容器端口 8732/8787/8788/8797/8798 补登 `third_party`；仅余 `plugins.yaml` 既知 `claude-plugins-official` WARN） |
| V7 | 经 18084 隧道的中等/长上下文请求耗时实测记录（对比直连参照）；失败提示（pair 未加载）文档化 | ✅ PASS：14,020-token prompt（`/v1/chat/completions`，max_tokens=4，非流式）A 直连 8.88s vs B 经隧道 9.33s（+0.45s）/ C 经隧道 9.36s（+0.48s），三站结果均正确；隧道开销约 0.4–0.5s（~5%，含测量抖动）；pair 未加载时隧道监听但请求连接失败、不自动加载已写入手册 |

> **后续红灯解除（v1.6，2026-12-16）**：B-2/B-3 留档的既有 `usb4`/`engine` 红灯已修复 —— `inventory/net.yaml` v3 同步 2026-12-15 A-B 双缆真值（10.10.10/24 + 10.10.13/24，MTU 1500；C 仅 LAN；`NET_ENDS` 补 10.10.13.1/2）；`check_engine` 对同名容器 `halogen` 改为合法 digest 允许集（0.20.7 `77307344…` / 0.23.4 `2a239d9f…`）；实测 `flow verify --no-ledger` **10/10 PASS**（inventory/ports/plugins/aliases/usb4/gates/engine/models/stations/strixfold）。

### B-2 实施与验收记录（2026-12-16 E1）

**实施**（承 D5/D7；未改引擎/默认模型/TTL 开关）：
- `ops/station-bin/reqlog`（部署三站 md5 `af6aa510a90f…`，纳入 `STATION_BINS`，`gates` 45/45）：识别 `llama-server` / `tensorfold-native`（A 站 :18080）/ `tf-dsv41-lanes`(rank1 跳过不写样)；解析 `tensorfold:` 前缀（去标签、跳过 `_bucket`）；映射 `d_prompt_tokens_total`/`d_tokens_predicted_total`/`d_prompt_seconds_total`/`d_tokens_predicted_seconds_total`/`d_requests`（`request_latency_seconds_count`）/`d_n_decode_total`/`d_mtp_drafted_total`/`d_mtp_accepted_total`；gauge `requests_running`/`requests_waiting`/`generation_tokens_running`/`kv_cache_usage_ratio`/`device_memory_bytes`；不伪造 `slots_busy`（`slots_known=false`）。
- `ops/cluster_runtime.py`：`probe_metrics` 支持 llama + tensorfold（A engine=strixfold/port=18080/ctx=1046510；B engine=strixfold-rank1/port=0；C 未识别）；`cmd_status` 显示 StrixFold rank0 :18080 / rank1；`cmd_estimate` 新增固定预算分支（每站 106.5 GiB + 8 GiB 垫 = 114.5 GiB；运行中直接 FITS，未运行时按 A/B avail 给 FITS/TIGHT/NO_FIT/UNKNOWN）；新增只读 `strixfold_pair_status()`。
- `ops/cluster_flow.py`：`e2e` 识别 pair（A :18080 health + B rank1 进程；C 维持原逻辑）→ 三站在线 exit 0；`_reqlog_aggregate`/`cmd_reqlog` 支持 engine/requests/MTP/slots_known；`_flow_verify_checks` 增 `strixfold`（10 项）；`flow bench` 对 pair 显式拒绝（alias 或运行中检测，exit 2，不动引擎）；`_flow_step_bench` 再拒绝 StrixFold；`_flow_teardown_bench` 必须按 alias 卸载（无 alias 拒绝无参 `cmd_unload`）。
- `ops/cluster_ops.py`：`ttl status` 只读显示 pair 角色（StrixFold rank0/rank1，人工管理）与说明；TTL 三站仍全关（pair TTL 动作未实现，D5）。
- `ops/cluster_catalog.py`：`versions` 增 StrixFold deploy/conf/bundle（A/B deployed；C 未部署）并与 `STRIXFOLD_MODELS` pin 比对。
- `ops/cluster_web.py`：metrics（engine/rank1、running/waiting、GTT、prefill avg、MTP）、versions（StrixFold A/B 表）、reqlog（engine/请求/MTP 行）、ttl（pair 只读提示）、planes（StrixFold 访问面条）适配；内联 JS 经 `node --check` 通过。

**验收结果（E1，2026-12-16）**：

| 项 | 结果 |
|---|---|
| `e2e` | ✅ A 站 :18080 StrixFold rank0 在线；B 站 StrixFold rank1 ✓；C 站 :8080 在线；exit 0（修复前 A/B 误报离线） |
| `reqlog sample/summary`（A） | ✅ 第二次采样 `Δt=18s p_tok=6 g_tok=2`、`p_tps=82.4/g_tps=45.1`、`请求 1`、`MTP 1/2 (50%)`；聚合显示 `engine strixfold`、完成请求 30、MTP 769/1098 (70%)、槽占用 n/a（无 /slots）；B rank1 正确跳过不写样 |
| `estimate deepseek-v4-flash-1214` | ✅ 固定预算输出；当前运行中 → 【FITS】并显示 A/B 内存（含卸载提示）；--ctx/--parallel 不参与固定预算说明已打印 |
| `versions` | ✅ A/B 显示 deploy `a58d64d9…` / conf `7c20ad64…` / bundle `c544315c…` 且三项 == `STRIXFOLD_MODELS` pin；C 显示未部署 |
| `status` | ✅ A 显示 `引擎: StrixFold rank0 :18080 : READY`；B 显示 `StrixFold rank1 (pair 由 A 站 :18080 服务；本机 :18084 隧道)`；C 维持 llama:8080 |
| `ttl status` | ✅ A/B 引擎列 `StrixFold rank0/rank1` + `人工管理`，附只读说明；三站开关仍「关」、timer disabled |
| `flow bench` | ✅ 对 pair 别名或运行中 pair 显式拒绝（exit 2，未做任何加载/卸载）；`flow bench --plan` 同样拒绝 |
| `flow verify` | ✅ 断言清单含 `strixfold`（10 项）；实际执行 PASS strixfold，但整条仍因**既有非 B-2** 的 `usb4`（C 站无 thunderbolt 接口/路由不符）与 `engine`（C 站 halogen digest 与 pin 不符）返回 FAIL，未在 B-2 处理 |
| Web 采集函数 | ✅ `_collect_metrics/_collect_versions/_collect_reqlog/_collect_ttl/_collect_planes` 均含 StrixFold 字段且 `json.dumps` 通过；JS `node --check` PASS |
| 门禁 | ✅ `syntax/py-tests(77/77)/gates(45/45)/strixfold/secrets/scripts/shell-strict/station-layout/deps/facade/ports/derived-view` PASS；`stations` 仅既知 plugins WARN |

### B-3 实施与验收记录（2026-12-16 E1）

**实施**（承 D6；不改 `serve_lib.sh`/DEPLOY 树、不统一 flock、不改 TTL）：
- `ops/station-bin/infer-load`（三站部署 md5 `a38ec231e52f…`）：在参数解析后、任何 pkill/旧实例清理/加载之前加 **StrixFold pair 进程检测**（`pgrep -x 'tensorfold-nati|tf-dsv41-lanes|tf-dsv41-layer'`）→ 命中即打印出路并 **exit 9**（fail-closed，未改动服务）。
- `ops/station-bin/load-gate`（三站部署 md5 `fdc46aef87bc…`）：`gethost_facts` 增加 pair 进程探测（本机/peer ssh 同构），在既有四条算术规则之前输出 `[ABORT] StrixFold pair 运行中 (...)` exit 1；保持 `set +e`、既有主行格式与无 pair 时行为不变。
- `/etc/strixfold/pair-1214.conf`：`PEAK_GIB 101 → 108`（两站同字节 644 root:root）；空载实测 `MemAvailable` A=**120.78 GiB** / B=**120.97 GiB**（无引擎、锁释放、GTT 0.13/0.45GB），现役 1M/4 流 GTT≈106.45/105.52 GiB；`108+8=116 ≤ 120` 且高于现役峰值。新 conf sha256 **`a176184cc04ce90e775cb15fd8a4d937834fe66eb8aacf6392601ff8ba03575e`**，已同步 `STRIXFOLD_MODELS.conf_sha256`；阶段 A A-1 / ADR-0018 已加现状注记（deploy/bundle pin 不变）。
- 测试：新增 [`tests/test_strixfold_guards.py`](../tests/test_strixfold_guards.py)（静态契约：guard 顺序/exit 9/输出兼容）；`py-tests` 78/78。
- **`serve_idle` 残余边界（如实登记）**：`serve_lib.sh` 在只读 DEPLOY 树（root 0444/0555 + `DEPLOY.json` 逐文件 sha256），本轮未改；其 `pgrep` 名单仍不含 `llama-server`/`flash_serve`/docker（`serve_idle` 仍检 ds4/tensorfold + `MemAvailable ≥ PEAK_GIB+8`）。PEAK_GIB 上调后阈值 116 GiB：空载 120 GiB ⇒ 其它引擎/容器占用 >~4 GiB 即会被 MemAvailable 闸拦下，理论上仅 <~4 GiB 小引擎可能漏网。优先上游补丁或另立 local delta 流程；统一 flock 仍延后。

**验收结果（E1，2026-12-16）**：

| 项 | 结果 |
|---|---|
| 直连绕过（pair 运行中） | ✅ A/B `infer-load m27-q4ks` 均立即 `exit 9`（提示先 `cluster.py unload --alias deepseek-v4-flash-1214`），前后进程列表均仍为原 `tensorfold-nati`/`tf-dsv41-lanes`（未 pkill、未加载） |
| `load-gate`（pair 运行中） | ✅ A/B `load-gate 1` 在算术前 `[ABORT] StrixFold pair 运行中` exit 1；C 站（无 pair）`load-gate 1` 正常 `ALL PASS` exit 0（输出主行兼容） |
| 空载测量与卸载清理 | ✅ `cluster.py unload --alias deepseek-v4-flash-1214` rc=0：两站无引擎进程、无锁持有、18080 关闭（18084 隧道仍在听）、GTT A 0.13GB/B 0.45GB（无残留） |
| PEAK_GIB 生效验证 | ✅ 更新 conf+pins 后 `cluster.py load deepseek-v4-flash-1214`：PREFLIGHT ok（config `a176184cc04c`）→ `serve_idle` 通过（空载 120 ≥ 116）→ rank1 linked 44.2s → `/health` `model=dsv41` `context_length=1046510` → READY（run `20261216T102456Z`）；BENCH code 78.99 / prose 43.16 / prefill 1178.3；重载后 MemAvailable A 12.79 / B 14.48 GiB、GTT 114.32/113.32 GB、三站 `18084/health` 200 |
| 门禁/测试 | ✅ `py-tests` 78/78（含新增静态测试）；`gates` 45/45；`strixfold` PASS；`syntax/secrets/scripts/shell-strict/station-layout/deps/facade/ports/derived-view` 与文档门禁 PASS（详见 recheck） |

### B-4 只读 TTL 状态与文档约束记录（2026-12-16 E1）

**范围**：仅只读展示与文档约束（D5）；**不改** `ops/station-bin/cluster-ttl` 动作路径、不启用 timer、不实现 pair TTL 自动卸载。

**实施/确认**：
- `cluster.py ttl status`（B-2 已落、B-4 复核）：A/B 显示 `StrixFold rank0/rank1` + `人工管理`，并附说明「由人工/cluster.py 管理；pair-aware TTL 暂未实现（ADR-0019 D5/B-4 只读）」；三站开关均「关」、timer `disabled/inactive`。
- Web `/api/ttl` 与 TTL 卡片（B-2 已落、B-4 复核）：返回 `strixfold_pairs` = `{A:{key,role:rank0,control:B}, B:{key,role:rank1,control:B}}`；卡片引擎列显示 pair 角色 + 人工管理，并附只读提示。
- **文档约束**：`ops/station-bin/README.md` TTL 节、`docs/三机推理集群使用手册.md` TTL 命令注释增加显式约束 —— pair 不参与 TTL；**开启任何站（尤其 A/B pair 节点）TTL 前必须先实现 pair-aware TTL 并另裁（修订 D5）**；不得把「无引擎」误读为 pair 已由 TTL 管理。
- 未改动 `cluster-ttl`（三站仍为部署件；`gates` 45/45）；未启用任何 timer。

**验收证据（E1）**：
- `cluster.py ttl status`：A `关/1800s/disabled/inactive/StrixFold rank0/人工管理`、B `关/.../StrixFold rank1/人工管理`、C `关/.../pid=59105:8080`；附两条 `★ ... pair 运行中` 说明；exit 0。
- `cluster_web._collect_ttl()`：`stations` A/B/C `enabled=false`、`timer_enabled=disabled`、`timer_active=inactive`；`strixfold_pairs` 含 A rank0 / B rank1（control B）；JSON 序列化通过。
- 三站站上实测：`/etc/llama-instances/ttl.env` 均 `TTL_ENABLED=0`/`TTL_DRY_RUN=0`；`systemctl is-enabled/is-active cluster-ttl.timer` 均 `disabled`/`inactive`；`cluster-ttl --status --json` 均 `enabled=False`。
- 结论：**三站 TTL 仍关闭，pair 仅只读可见，无任何 pair 自动卸载能力交付**。

### B-5 运维卫生/升级/故障演练记录（2026-12-16 E1）

**约束**：本轮全程**未触碰 C 站**（未部署/未重启/未改配置；仅 A/B 与主控变更；最终门禁对 C 只读探活）。

**实施**：
- **nodes.env 陈旧 C 节点**：`ops/nodes.env` 与 B 站 `/etc/llama-instances/nodes.env` 的 `RPC_NODES` 去掉 `10.10.11.3:50052`（C 已摘出 USB4，RPC 退役），现仅 `10.10.10.1:50052`（保留 `RPC_USER=scott-lau`）；B 站备份 `nodes.env.bak-20261216`。**未改 `infer-unload` 站上件**（避免触碰 C 站的三站同步件）；B 站 dummy `infer-unload` 实测 **0.39s**（此前 2m13s–2m14s）。回归：`tests/test_strixfold_prune.py`。
- **run 目录保留策略**：新增 `cluster.py strixfold prune [--keep N] [--go]`（`cluster_ops.strixfold_prune_plan` 纯函数；默认 keep=10、只保留最新 N + `latest` 指向、仅合法 `YYYYMMDDTHHMMSSZ`、仅 A/B；默认 dry-run、`--go` 才删；不动迁移前 `~/tfp/run/serve` 历史快照）。实测默认 dry-run：A/B 各 8 run、待清 0；`--keep 5` dry-run 显示候选 1 个（未执行删除）。回归：`tests/test_strixfold_prune.py`。
- **升级/回滚 Runbook + 监控建议**：新增 [`docs/2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md`](../docs/2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md)（pin 清单、升级前/加载验收/回滚步骤、故障恢复、监控项与阈值建议，含“不得直改只读 DEPLOY 树”“不动 C 站”边界）；手册 §2.4 命令块与 §6 监控节加指针。
- **故障演练（仅 A/B）**：
  - D1 隧道断：B `systemctl stop strixfold-tunnel.service` → B 18084/health=000 而 A 18080/health=200、pair 进程/锁不变；`start` 后 B 18084=200。
  - D2 kill rank1(B)：rank1 消失、B 锁由 `lock_watch` 释放（`flock -n` rc=0）、A rank0 仍在；`cluster.py unload --alias` 3.0s 停 rank0 并释放两站锁（`GPU lock released on …`）→ `load` 66.1s 恢复 run `20261216T105450Z` READY，GTT 114.3/113.3GB。
  - D3 kill rank0(A)：A/B 进程均消失、两站锁自动释放（`flock -n` rc=0）、GTT 回落 0.14/0.46GB；`unload` 0.8s 返回 `not-running`（幂等）→ `load` 69.5s 恢复 run `20261216T105615Z` READY（rank1 linked 43.5s、BENCH code 79.9/prose 43.1/prefill 1172.4、health `model=dsv41` `context_length=1046510`）。
  - D4 锁残留：由 D2/D3 覆盖 —— 进程杀后 `lock_watch` 自动释放；卸载后两站 `flock -n` rc=0；重载后 rc=1（正常持有）；无需人工删锁文件。
- **监控建议**：已写入 Runbook §4（18084/18080 健康、relay/tunnel 单元、两 rank 进程、GTT/内存、锁持有态、18080/18084 仅 loopback、run 目录/资产、pin 漂移、reqlog/flow verify）；不新增常驻守护进程。

**验收结果（E1）**：
- 2min 超时消除：B `rpc-nodes --all`=`10.10.10.1:50052`；dummy `infer-unload` **0.39s**；pair 未受影响。
- 演练留档与恢复成功：D1–D4 见上；最终 pair 运行中（run `20261216T105615Z`，A/B 各 1 进程，18080/18084 health 200，GTT≈114.32/113.31GB，锁各 1 持有者）；C 站未改动。
- 工具/测试：`strixfold prune --keep 10` dry-run A/B runs=8 待清 0；`test_strixfold_prune.py` PASS；`py-tests` 79/79；`gates` 45/45；`strixfold`/`usb4`/`engine`/`flow verify`(10/10) PASS；文档门禁复跑 PASS。
- **未覆盖边界**：rank 崩溃**无自动重启**（设计如此；人工 `unload`→`load` 恢复）；`serve_idle` 进程名单缺口/统一 flock 仍按 B-3 留档；`infer-unload` 未加 ConnectTimeout（因不能改 C 站同步件，已用 nodes.env 清单移除不可达节点）。

**失效条件（何时重审本 ADR）**

- 1214 需要暴露到 LAN/公网或新增鉴权网关 ⇒ 重审 D1/D4 与 ADR-0018 D5；
- 需要启用 TTL 或统一 GPU 锁 ⇒ 按 D5/D6 先修订/新立 ADR；
- 隧道/转发单元出现故障、性能瓶颈或安全事件 ⇒ 重审 D1/D2 与 PermitOpen 策略；
- StrixFold 上游升级导致 `PEAK_GIB`/`serve_idle`/conf 语义变化 ⇒ 重走 B-3 验收。

---

## 未实测登记（不静默）

1. **B-1～B-5 全部实施并验收通过（2026-12-16 E1）；阶段 B 完成**。流程说明：`flow verify` 已含 `strixfold` 断言；既有非 B-2 的 `usb4`（已按 A-B 双缆真值同步）与 `engine`（同名容器多 digest 允许集）红灯已于 v1.6 修复，`flow verify` 10/10 PASS。B-3 的 `serve_idle` 进程名单缺口仍在（见 B-3 记录边界）。B-4 仅只读展示/文档约束，pair-aware TTL 动作未实现。B-5 完成运维卫生/升级回滚 Runbook/故障演练/监控建议（未动 C 站）。
2. **`claude --settings` 的 env 覆盖优先级**：✅ B-1 实测通过（V4 三站 TTFT ≈33s 与 1214 prefill 量级吻合、`settings.json` 未变、1214 收到请求）；但输出 `modelUsage.contextWindow=200000` 说明 `CLAUDE_CODE_MAX_CONTEXT_TOKENS=1000000` 的实际窗口/截断行为仍需专项核对（见第 3 条）。
3. **Claude Code 上下文口径**：`claude-1214` 输出 `contextWindow=200000`（即使 `--settings` 写了 1,000,000）；未测试 >200k prompt / compaction 行为，需 B-2 或专门验证并必要时调整 wrapper 变量写法。
4. **opencode 端到端**：最小提示（无工具调用）三站成功（V3）；**工具循环、DCP/compaction、上下文上限行为未专项测试**（B-1 仅验证显式 provider 可用）。
5. **隧道 systemd 行为**：B-1 实测了 enable/active/监听/200/relay 空闲退出（`--exit-idle-time=30s`）与首次 socket 激活；**开机自启、A 重启后 B/C ssh 重连、journald 轮转**未做重启演练。
6. **`sshd PermitOpen` 收紧**：暂不改 A 站 sshd；若后续收紧需保留主控 18083→A:8080（或按 `Match Address` 约束 B/C）——未验证影响面。
7. **B-3 的 `PEAK_GIB` 定值与空载 MemAvailable**：✅ 已实测并落地（2026-12-16）：空载 A 120.78 / B 120.97 GiB，`PEAK_GIB=108`（+8=116 ≤ 120，高于现役峰值≈106.45 GiB），conf sha `a176184c…` 已入 pin，重载验证通过。**`serve_idle` 的 llama/flash_serve 缺口仍为残余边界**（DEPLOY 树只读；靠 PEAK_GIB+MemAvailable 当前可拦 >~4 GiB 占用，upstream 补丁/本地 delta 待定）。
8. **长上下文经隧道吞吐**：14,020-token prompt 实测隧道开销 +0.45/+0.48s（V7）；124k/1M prompt 经 SSH 隧道的端到端耗时/CPU 未测。
9. **既有门禁红灯（非 B-1 引入）**：✅ **已于 2026-12-16（v1.2）处理** —— `gates` = 同步三站 `infer-load`（仓库 300s 超时修复）、补齐 `llama-serve-instance` 的 O-196 `llama-mem-precheck` 钩子（仓库与三站一致）、把 `llama-mem-precheck` 部署 B/C 并纳入 `STATION_BINS`、`check_gates` 对 pair 运行中站跳过内存余量≤0 判 FAIL；`stations` = B 站 `artex` 容器端口 8732/8787/8788/8797/8798 登记为 `third_party`。当前 `gates` PASS 42/42、`stations` 无红灯（仅既知 plugins WARN）；未改第三方 artex 项目配置（8787 仍为既有 0.0.0.0 暴露）。

---

## 修订历史

| 版本 | 日期 | 变更 |
|---|---|---|
| 1.0 | 2026-12-16 | 首版：承接 B-0 六项拍板；D1 18084 访问面、D2 常驻例外枚举、D3 provider 基线、D4 默认模型不变、D5 TTL 只读/延后、D6 轻量互斥+PEAK_GIB、D7 B-1→B-5 逐项验收、D8 回退；B-1 验收门 V1–V7；未实测登记 |
| 1.1 | 2026-12-16 | **B-1 实施与验收回写**：三站部署 `strixfold-relay.socket/service`(A) 与 `strixfold-tunnel.service`(B/C)、wrapper `claude-1214`、opencode `strixfold` provider（三站同字节 sha `78b593d4…`）、ports.yaml 18084；V1–V7 实测通过；记录既有非 B-1 门禁红灯与 contextWindow=200000 未决项 |
| 1.2 | 2026-12-16 | **清理既有 gates/stations 红灯**：station-bin 三件三站同步（`infer-load`/`llama-serve-instance`/`llama-mem-precheck`，`STATION_BINS` 42/42）、`check_gates` 识别 StrixFold pair 运行态、ports.yaml 补登 B 站 artex 5 端口；`gates` PASS、`stations` 无红灯 |
| 1.3 | 2026-12-16 | **B-2 观测适配实施与验收**：reqlog tensorfold 解析/部署（`STATION_BINS` 45/45）、probe_metrics/status/estimate/versions/e2e/ttl 只读 pair/flow 保护/Web 卡片适配；B-2 验收记录与既有 usb4/engine 红灯说明 |
| 1.4 | 2026-12-16 | **B-3 互斥加固实施与验收**：`infer-load`/`load-gate` pair fail-closed（三站部署、直连绕过实测 exit 9 / ABORT）；空载实测定 `PEAK_GIB=108`、conf sha `a176184c…` 入 pin、重载验证通过；新增静态测试 `test_strixfold_guards.py`（py-tests 78/78）；`serve_idle` 缺口登记为残余边界 |
| 1.5 | 2026-12-16 | **B-4 只读 TTL 状态与文档约束**：复核 `ttl status`/Web `strixfold_pairs` 只读显示与三站 TTL `enabled=0`/timer disabled；manual 与 station-bin README 显式写入「开 TTL 前须先实现 pair-aware 并另裁」约束；未改 cluster-ttl 动作路径、未启用 timer |
| 1.6 | 2026-12-16 | **既有 usb4/engine 红灯处置**：inventory/net.yaml v3 同步 A-B 双缆拓扑（MTU 1500；C 摘出 USB4 仅 LAN；NET_ENDS 补 10.10.13.1/2）；`check_engine` 同容器名改为合法 digest 集合（修 C 站 halogen 0.20.7 误报）；`flow verify` 10/10 PASS |
| 1.7 | 2026-12-16 | **B-5 运维卫生/升级/故障演练**：B 站 nodes.env 移除陈旧 C 节点（infer-unload 0.39s）；`cluster.py strixfold prune` run 目录保留策略 + 测试；新增升级/回滚/演练/监控 Runbook；A/B 故障演练 D1–D4 成功并恢复（最终 run `20261216T105615Z`）；未动 C 站；阶段 B 完成 |
