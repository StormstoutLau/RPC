# StrixFold 1214 运维卫生 / 升级回滚 / 故障演练 Runbook

> 归属：ADR-0019 阶段 B-5（2026-12-16）；适用：A/B pair 的 `deepseek-v4-flash-1214`。
> 边界：**不动 C 站**（2026-12-15 起 C 已摘出 USB4 环，仅 LAN + 单机 halogen；本 Runbook 所有命令只涉及 A/B 或主控；读门禁时 C 只读探活）。
> 相关：[ADR-0019](../adr/ADR-0019-StrixFold阶段B-Agent接入面观测适配与互斥加固.md) v1.7 · [阶段 B 调研](research/2026-12-16_StrixFold-1214阶段B深入调研.md) §16 · [使用手册](三机推理集群使用手册.md) · [inventory/net.yaml](../inventory/net.yaml)

## 0. Pin 清单与唯一真值（升级前必须逐项核对）

| 项 | 当前值 | 唯一真值/核对方式 |
|---|---|---|
| 模型别名 / API id | `deepseek-v4-flash-1214` / `dsv41` | `STRIXFOLD_MODELS`（cluster_const.py） |
| deploy commit | `a58d64d9627465ac2c7d8c4c4690bbaaeab96739` | `/opt/strixfold/deploy/current/DEPLOY.json` ↔ `STRIXFOLD_MODELS.deploy_commit` |
| conf sha256 | `a176184cc04ce90e775cb15fd8a4d937834fe66eb8aacf6392601ff8ba03575e` | `/etc/strixfold/pair-1214.conf` ↔ `STRIXFOLD_MODELS.conf_sha256` |
| bundle manifest sha256 | `c544315ca64f6d82c8a93fbe97d62e30af2280b4da9b7db9c113e1d46e7a20df` | `/data/models/tf-port/inputs-tp2-nixlab1214-307f7d7c/inputs_manifest.json` ↔ `STRIXFOLD_MODELS.bundle_sha256` |
| PEAK_GIB | 108（空载 A 120.78 / B 120.97 GiB；108+8=116） | `/etc/strixfold/pair-1214.conf`；`serve_idle` 用 `MemAvailable ≥ PEAK_GIB+8` |
| 引擎面 / agent 面 | `127.0.0.1:18080`(A rank0) / `127.0.0.1:18084`(A relay, B/C SSH 隧道) | `ports.yaml`、ADR-0019 D1 |
| 运行根目录 | `/var/lib/strixfold/serve`（A/B） | `latest` 符号链接、`RUN_ROOT` |
| 控制站/角色 | A=rank0（API），B=rank1 + control（`first_light.sh` 运行站） | `STRIXFOLD_MODELS` |

核对命令（主控）：

```powershell
& $py d:\RPC\ops\cluster.py versions        # A/B StrixFold deploy/conf/bundle 与 STRIXFOLD_MODELS pin 比对
& $py d:\RPC\ops\cluster.py e2e             # A :18080 + B rank1 + C :8080 在线冒烟
& $py d:\RPC\ops\rpc_check.py --only strixfold,gates,usb4,engine,stations
& $py d:\RPC\ops\cluster.py flow verify --no-ledger   # 10 项断言（含 strixfold）
```

> ⚠ **不得直接改只读 DEPLOY 树**（`/opt/strixfold/deploy/current/**` 为 root 0444/0555 + `DEPLOY.json` 逐文件 sha256 + `SHA256SUMS`；改 tree 内文件必须走 upstream 补丁或显式登记本地 delta，并由整体升级流程替换）。

## 1. 运维卫生（2026-12-16 已落地）

### 1.1 nodes.env 陈旧 C 节点修复（2min 超时消除）

- **问题**：B 站 `/etc/llama-instances/nodes.env` 的 `RPC_NODES` 仍含 `10.10.11.3:50052`（C 站 USB4 地址，C 已于 2026-12-15 摘出 USB4 环），导致 B 站 `infer-unload` 每次 SSH 等该节点超时 ~2m14s。
- **修复**：repo `ops/nodes.env` 与 B 站 `/etc/llama-instances/nodes.env` 同步改为 `RPC_NODES="10.10.10.1:50052"`（保留 `RPC_USER=scott-lau`）；B 站备份 `nodes.env.bak-20261216`。**未改 `infer-unload`/`rpc-nodes` 站上件**（避免触碰 C 站的三站同步件），靠清单消除不可达节点。
- **验证（E1）**：B 站 `rpc-nodes --all` = `10.10.10.1:50052`；`timeout 25 infer-unload __b5_no_such_alias__` 用时 **0.39s**（此前 2m13s–2m14s），pair 不受影响。
- **约束**：若未来新增 RPC worker，须在 `nodes.env` 只登记当前可达节点；若恢复三角环/重新接入 C，需同步 `inventory/net.yaml`、`ops/nodes.env` 与 B 站 `/etc/llama-instances/nodes.env`。

### 1.2 run 目录保留策略

- **命令**（仅 A/B；默认 dry-run，`--go` 才删除；默认保留最新 10 个 + `latest` 指向）：

```powershell
& $py d:\RPC\ops\cluster.py strixfold prune                # dry-run（keep=10）
& $py d:\RPC\ops\cluster.py strixfold prune --keep 5      # 查看将清理哪些旧 run
& $py d:\RPC\ops\cluster.py strixfold prune --go           # 执行清理（仅删合法 UTC run 名，保留 latest 指向）
```

- **规则**：仅匹配 `^\d{8}T\d{6}Z$` 的目录参与；保留最新 `N`（默认 10）个 + `latest` 符号链接目标（即使不在最新 N 内）；`latest` 与当前运行目录绝不被删；非配对节点不访问（C 不在 `STRIXFOLD_MODELS` rank0/rank1）。
- **现状（2026-12-16 演练后）**：A/B 各 8 个 run（约 248K/296K），`keep=10` dry-run 待清 0；迁移前旧 `~/tfp/run/serve`（A 1.3M/B 1.1M）为历史快照，**不在策略内、默认保留**（如确认无需回滚证据可人工归档/删除）。
- **回归测试**：`tests/test_strixfold_prune.py`（纯函数保留/清理边界 + nodes.env 无 C 陈旧节点）。

### 1.3 已知边界（不在 B-5 改站点件）

- `serve_idle` 的 llama/flash_serve 进程名单缺口仍在只读 DEPLOY 树（B-3 边界）；当前 PEAK_GIB=108 使阈值 116 GiB，空载 120 GiB 下 >~4 GiB 占用会被 MemAvailable 闸拦下；统一 flock 延后。
- `infer-unload` 未加 `-o ConnectTimeout`（避免改三站同步件而触碰 C）；陈旧节点已从清单移除。若未来节点不可达风险回归，应在允许改三站站上件时加 `ConnectTimeout` 并做三站 md5 同步。

## 2. 升级 Runbook（1214 kit / conf / 上游引擎）

### 2.1 升级前（只读记录 + 停服）

1. 记录当前 pin 与证据：`cluster.py versions`、`e2e`、`reqlog sample`（A）、`cluster.py status`；保存 `/opt/strixfold/deploy/current/DEPLOY.json`、`/etc/strixfold/pair-1214.conf`（A/B）、`/var/lib/strixfold/serve/latest/{first_light.json,rank0.log,rank1.log,rank0.pid,rank1.pid}` 到维护目录（主控或站上备份）。
2. 确认无活跃请求/agent 占用（`reqlog` / 观察 18084 流量），宣布维护窗口。
3. 停 pair：`python ops/cluster.py unload --alias deepseek-v4-flash-1214`；确认：A/B 无 `tensorfold-nati`/`tf-dsv41-lanes`、`18080` 不监听、`/var/tmp/halo-gpu.lock` `flock -n` 返回 0（自由）、两站 GTT <2 GB。
4. 如需改 `PEAK_GIB`/conf：两站写入完全相同内容（root:root 644）→ 计算新 sha256 → 更新 `STRIXFOLD_MODELS.conf_sha256`（B-3 已走过 101→108，空载实测后定值，保持 `PEAK_GIB+8 ≤ min(空载 MemAvailable)` 且高于实测峰值）。
5. 如需升级 kit/deploy：将新 deploy/kit/bundle 放至 `/opt/strixfold/deploy/<新commit>` 与 `/data/models/tf-port/...`（校验 manifest/SHA256SUMS），原子切换 `current` 符号链接；`chmod -R a+rX` 确保非 root 可读（阶段 A 踩坑：root 拥有 0600 会导致 `AccessDenied`）；**不要**改 DEPLOY 树内文件内容；更新 `STRIXFOLD_MODELS` 的 deploy commit / conf / bundle pin；若上游改变 `serve_idle`/conf 语义，按 ADR-0019 失效条件重走 B-3 验收（PEAK_GIB/互斥）。

### 2.2 加载与验收（必须逐项）

```powershell
& $py d:\RPC\ops\cluster.py load deepseek-v4-flash-1214   # PREFLIGHT(pin) → serve_idle → first_light up → rank link → BENCH → /health → READY
& $py d:\RPC\ops\cluster.py versions        # A/B deploy/conf/bundle == STRIXFOLD_MODELS pin
& $py d:\RPC\ops\cluster.py e2e             # A :18080 + B rank1 + C :8080（C 只读）
& $py d:\RPC\ops\cluster.py reqlog sample; & $py d:\RPC\ops\cluster.py reqlog summary   # A engine=strixfold 有样本
& $py d:\RPC\ops\cluster.py estimate deepseek-v4-flash-1214  # 固定预算输出
& $py d:\RPC\ops\cluster.py ttl status      # pair 只读展示，TTL 仍关
& $py d:\RPC\ops\rpc_check.py --only strixfold,gates,usb4,engine,stations
& $py d:\RPC\ops\cluster.py flow verify --no-ledger   # 10 项 PASS
```

- 记录新 run 时间戳（`/var/lib/strixfold/serve/latest` → `<UTC>/first_light.json`）、BENCH（code/prose/prefill）、`/health`（`model=dsv41`,`context_length=1046510`）。
- 可选 agent 冒烟：`claude-1214 -p "Say OK" < /dev/null`（三站任一），`echo hi | opencode run -m strixfold/dsv41`。
- 互斥回归：pair 运行中直连 `infer-load` 应 exit 9、`load-gate 1` 应 ABORT exit 1（不实际加载/不伤服务）。
- 将结果写入 `docs/research/2026-12-16_StrixFold-1214阶段B深入调研.md` 新记录或 ADR-0019 修订历史。

### 2.3 回滚（分钟级；依赖备份与 pin 可回退）

1. `cluster.py unload --alias deepseek-v4-flash-1214`（幂等；即使 pair 半死也可先确认无进程/锁自由/GTT 释放）。
2. 恢复上一版 `/opt/strixfold/deploy/current` 符号链接（或上一 commit 目录）+ 恢复上一版 A/B `/etc/strixfold/pair-1214.conf`（同字节）+ 恢复 `STRIXFOLD_MODELS` 对应 pin（deploy_commit/conf_sha256/bundle_sha256）。若改了 `STRIXFOLD_MODELS` 注释/值，用 `git diff` 仅恢复该常量块。
3. 重新执行 2.2 加载与验收；记录回滚 run 与 `versions`/`e2e` 证据；旧的 `/var/lib/strixfold/serve/<旧run>` 仍在（默认保留 10 个）可供比对。
4. 若新方案不可回滚（上游 conf/引擎不兼容），保持 pair 停止（零自加载允许停机），按 2.1 重新准备并与阶段 A 回退演练同法验证。

## 3. 故障演练记录（2026-12-16 E1；仅 A/B，未触碰 C）

| 演练 | 注入 | 观测 | 恢复 | 结果 |
|---|---|---|---|---|
| D1 隧道断 | B `systemctl stop strixfold-tunnel.service` | B `18084/health` 000；A `18080/health` 200，pair 进程/锁不变；A 本地 18084 转发仍 200 | `systemctl start`（active）；B `18084/health` 恢复 200 | ✅ 隧道单点断开不影响引擎；systemd 手动拉起恢复 |
| D2 kill rank1 | B `kill -9 tf-dsv41-lanes` | B 进程消失；B 锁 `flock -n` 释放（rc=0）；A rank0 仍在但 pair 实质不完整（`18080` 仍 200 不代表性）；`18084` B→A 仍 200 | `cluster.py unload --alias` 3.0s（停 rank0+释放两站锁，`GPU lock released`）；`load` 66.1s → run `20261216T105450Z` READY；A/B GTT 114.3/113.3GB，`18084` 200 | ✅ 半死可幂等清理并恢复 |
| D3 kill rank0 | A `kill -9 tensorfold-nati` | A/B 进程均消失；两站锁自动释放（`flock -n` rc=0）；`18080`/`18084` 均 000；GTT 回落 ~0.14/0.46GB；`unload` 0.8s 返回 `not-running`（幂等） | `load` 69.5s → run `20261216T105615Z` READY（health `model=dsv41`,`context_length=1046510`；rank1 linked 43.5s；BENCH code 79.9 / prose 43.1 / prefill 1172.4）；两站 `18084/health` 200，锁重新持有 | ✅ 锁残留/半死清理与恢复通过 |
| D4 锁残留观测 | 由 D2/D3 覆盖 | 进程被杀后 `lock_watch.sh` 自动释放对应锁；`cluster.py unload` 输出 `GPU lock released on <host>`；卸载后两站 `flock -n` rc=0；重载后 rc=1（正常持有） | 无需人工删锁文件（空文件可留，flock 随持有者退出释放） | ✅ 无锁残留；最终 pair 运行中 |

最终状态：run **`20261216T105615Z`**，A/B 各 `tensorfold-nati`/`tf-dsv41-lanes` 1 个，`18080`/`18084` health 200，GTT ≈114.32/113.31GB，锁两站各 1 个持有者；C 站未改动。

## 4. 监控与告警建议（不新增常驻守护进程；可接 Beszel/Cockpit/定时器）

| 观测项 | 建议检查 | 阈值/动作 |
|---|---|---|
| 访问面健康 | B/C 本地 `curl 127.0.0.1:18084/health`，A 本机 `18084`/`18080` | 连续 2 次（每 60s）非 200 或 model 非 dsv41 ⇒ 告警；先查 `strixfold-relay.socket/service`(A) 与 `strixfold-tunnel.service`(B/C) |
| 常驻单元 | A `systemctl is-active strixfold-relay.socket`，B/C `is-active/is-enabled strixfold-tunnel.service` | inactive/disabled ⇒ 告警；B/C 隧道 unit `Restart=always`，反复重启需查 SSH/网络 |
| 双 rank 进程 | A `pgrep -x tensorfold-nati`，B `pgrep -x tf-dsv41-lanes` | 只存在一个 ⇒ pair 半死，按 §3 恢复（`unload`→`load`）；无自动重启，勿手删锁文件（先确认无持有者） |
| GTT / 内存 | A/B `mem_info_gtt_used`、`MemAvailable` | 运行中 GTT≈113GB、avail≈13–15GB 属正常；空闲 GTT <2GB；异常高且无进程 ⇒ 残留告警 |
| 锁 | `/var/tmp/halo-gpu.lock` `flock -n` 测试 | pair 运行时应持有（rc=1）；空闲时或 kill 后应释放（rc=0）；空闲仍持有 ⇒ 查 `lock_watch`/残留进程 |
| 端口/监听 | A `18080`、三站 `18084` 仅 loopback 监听 | 0.0.0.0 暴露或端口被未知占用 ⇒ 告警；`ports` 断言可查 |
| run 目录/资产 | `cluster.py strixfold prune` dry-run；`du -sh /var/lib/strixfold/serve` | run >10 或目录异常增长 ⇒ 定期 prune；旧 `~/tfp/run/serve` 可归档；磁盘/权重 manifest 校验随 `versions`/`strixfold` 门禁 |
| Pin 漂移 | `cluster.py versions`、`rpc_check --only strixfold` | 任一 A/B pin 与 `STRIXFOLD_MODELS` 不符 ⇒ 阻断升级/加载（preflight fail-closed） |
| 质量/吞吐 | `reqlog summary`（engine=strixfold、g_tps、完成请求、MTP 接受率）、`e2e`/`flow verify` | 性能回归或 MTP 接受率异常下降 ⇒ 查新 run BENCH/日志；`flow verify` 应 10/10 |
| 升级/变更 | 记录 run 时间戳与 DEPLOY/conf/bundle pin | 每次升级后按 §2.2 逐项验收并留档；C 站不在本 pair 监控范围（仅只读 `e2e`/门禁） |

## 5. 证据与未覆盖边界

- 演练原始输出与时间戳见阶段 B 调研 §16 及本轮执行记录；`nodes.env` 备份 `/etc/llama-instances/nodes.env.bak-20261216`；`rpc-nodes --all` 现只输出 `10.10.10.1:50052`；B 站 dummy `infer-unload` 0.39s。
- 未覆盖：rank 进程崩溃后的**自动重启**（上游/设计无，人工 `unload`→`load` 恢复）；`serve_idle`/统一 flock（B-3 已知边界）；C 站不纳入本 runbook 的任何变更（读门禁除外）。
- 升级若改变 DEPLOY 树/conf 语义，触发 ADR-0019 失效条件，须重走对应 B-3/B-2 验收。
