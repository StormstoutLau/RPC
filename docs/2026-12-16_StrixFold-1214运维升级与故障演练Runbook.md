# StrixFold 1214 运维卫生 / 升级回滚 / 故障演练 Runbook

> 归属：ADR-0019 阶段 B-5（2026-12-16）；适用：**C/B pair**（2026-12-22 起 C 替换 A 作 rank0）的 `deepseek-v4-flash-1214`。
> 边界：A 站已退出 pair（仅保留旧 deploy/权重/旧 conf 作回滚资产，relay 停用，tunnel 改指 C；本 Runbook 所有命令只涉及 C/B 或主控；读门禁时 A 只读探活）。2026-12-15 前 A/B pair 的历史记录保留在 §2.4/§3 中（按当时拓扑读）。
> 相关：[ADR-0019](../adr/ADR-0019-StrixFold阶段B-Agent接入面观测适配与互斥加固.md) v1.7 · [阶段 B 调研](research/2026-12-16_StrixFold-1214阶段B深入调研.md) §16 · [使用手册](三机推理集群使用手册.md) · [inventory/net.yaml](../inventory/net.yaml)

## 0. Pin 清单与唯一真值（升级前必须逐项核对）

| 项 | 当前值 | 唯一真值/核对方式 |
|---|---|---|
| 模型别名 / API id | `deepseek-v4-flash-1214` / `dsv41` | `STRIXFOLD_MODELS`（cluster_const.py） |
| deploy commit | `23fe13fadb4a524a6ae65eae2e5cdf74839aa8b0`（2026-12-22 升级，上游 main `e7495f52161d`） | `/opt/strixfold/deploy/current/DEPLOY.json` ↔ `STRIXFOLD_MODELS.deploy_commit` |
| conf sha256 | `5353fe295b081610e34f0662fa53386a83571082fb7efd80c2485d9f3c687101`（2026-12-23 phase 2：`PROMPT_CACHE_GIB=0.4` + `PROMPT_DISK_GIB=32` + `PROMPT_DISK_QUEUE_MIB=256`；备份 `.bak-phase1-20261223` / `.bak-20261223`） | `/etc/strixfold/pair-1214.conf` ↔ `STRIXFOLD_MODELS.conf_sha256` |
| bundle manifest sha256 | `c544315ca64f6d82c8a93fbe97d62e30af2280b4da9b7db9c113e1d46e7a20df` | `/data/models/tf-port/inputs-tp2-nixlab1214-307f7d7c/inputs_manifest.json` ↔ `STRIXFOLD_MODELS.bundle_sha256` |
| PEAK_GIB | 108（空载 C 121.50 GiB 总内存 / B 124.95 GiB 总内存；108+8=116） | `/etc/strixfold/pair-1214.conf`；`serve_idle` 用 `MemAvailable ≥ PEAK_GIB+8` |
| 引擎面 / agent 面 | `127.0.0.1:18080`(C rank0) / `127.0.0.1:18084`(C relay, A/B SSH 隧道→C) | `ports.yaml`、ADR-0019 D1 |
| 运行根目录 | `/var/lib/strixfold/serve`（C/B） | `latest` 符号链接、`RUN_ROOT` |
| 控制站/角色 | C=rank0（API），B=rank1 + control（`first_light.sh` 运行站） | `STRIXFOLD_MODELS` |

核对命令（主控）：

```powershell
& $py d:\RPC\ops\cluster.py versions        # C/B StrixFold deploy/conf/bundle 与 STRIXFOLD_MODELS pin 比对
& $py d:\RPC\ops\cluster.py e2e             # C :18080 + B rank1 + A :8080 在线冒烟
& $py d:\RPC\ops\rpc_check.py --only strixfold,gates,usb4,engine,stations
& $py d:\RPC\ops\cluster.py flow verify --no-ledger   # 10 项断言（含 strixfold）
```

> ⚠ **不得直接改只读 DEPLOY 树**（`/opt/strixfold/deploy/current/**` 为 root 0444/0555 + `DEPLOY.json` 逐文件 sha256 + `SHA256SUMS`；改 tree 内文件必须走 upstream 补丁或显式登记本地 delta，并由整体升级流程替换）。

### 0.1 2026-12-22 C/B 拓扑迁移记录（C 替换 A 作 rank0）

- **触发**：A 站 2026-12-22 21:57 再次在 StrixFold 1214 ~60K 长上下文请求时整机失联（复盘见 [2026-12-20_A站离线事故复盘与宕机自愈调研](2026-12-20_A站离线事故复盘与宕机自愈调研.md) §8/§9）；A 退出 pair。
- **拓扑**：C=rank0（`MASTER_IP=10.10.10.1`、`TP_STRIPE=10.10.13.1`，API `127.0.0.1:18080`）、B=rank1 + control；C↔B 双 USB4（`thunderbolt0` 10.10.10.1/24 ↔ 10.10.10.2/24，`thunderbolt1` 10.10.13.1/24 ↔ 10.10.13.2/24，MTU 1500，双向 `ping -M do -s 1472` 通过）。
- **C 站改动**：`/etc/netplan/90-NM-*.yaml` 两份改为上述地址（备份 `.bak-strixfold-20261222`）；`/etc/security/limits.d/99-strixfold-memlock.conf`（memlock unlimited）；`/opt/strixfold/deploy/current -> 23fe13fadb4a`（从 A 复制，属主 root:root）；`/etc/strixfold/pair-1214.conf`（sha `66806622…`）；`strixfold-relay.socket` enabled/active（18084→18080），原 `strixfold-tunnel.service` disable/stop；`~/tfp/bin/tf-dsv41-check`（sha `6b495a14…`，从 A 复制）；`/data/models/tf-port` 从 A rsync（**486G du / 521,505,504,544 B、75 files，2026-12-22 23:56 完成**，四目录大小与 A 一致）；`/var/lib/strixfold/serve` 已建（scott-lau）。
- **A/B 改动**：A `strixfold-tunnel.service` 改指 `scott-lau@192.168.10.37`（active），A `strixfold-relay.socket` disable（备份 `.bak-strixfold-20261222`），A 旧 conf/deploy/488G 权重保留作回滚；B `/etc/strixfold/pair-1214.conf` 替换为新版（备份 `.bak-strixfold-20261222`），B 权重 585G 已在位。
- **校验与加载验收（2026-12-23 00:13/00:14）**：
  - C `verify_inputs.sh`（`TFP_BIN=$HOME/tfp/bin`、`TFP_INPUT_LOCK=.../locks/nixlab-1214-307f7d7c.json`）**13 项全 pass、rc=0**（17m11s），产出 `inputs-tp2-nixlab1214-307f7d7c.verify-rank0-seaviv.json`（host=seaviv，manifest `c544315c…`）。
  - `strixfold` 门禁 PASS；`cluster.py load deepseek-v4-flash-1214` 成功：**run `20261222T161415Z`**，rank1 `loaded_s=39.3`、`arena_used=3.45 GiB`；BENCH **code 74.47 / prose 40.19 / prefill 1157.4 t/s**；`/health` `model=dsv41 context_length=1046510 max_batch_size=4`；C GTT 112.8GB / B GTT 111.9GB；C `MemAvailable` 12 GiB / B 16 GiB；C 空载 edge 37°C / PPT 15.1W。
  - 三站 18084 `/health` 均 200（C relay、B tunnel、A tunnel→C）；C 18080 200；C 18084 `/v1/chat/completions` 200（`exact_mode=exact`）；`flow verify --no-ledger` PASS（10/10）；`versions` C/B deploy/conf/bundle 与 pin 一致；`reqlog sample` engine=strixfold（p=841.4 / g=52.8 t/s，MTP 72%）。
  - `cluster.py e2e`：C/B ✓；A `:8080` 离线属预期（A 已退出 pair 且零自加载、无引擎在跑）。
  - 已知小项：B `infer-unload` 仍按旧 `nodes.env` 探测 `10.10.10.1:50052`（现为 C 的 USB4 地址），报 SSH host key changed 警告；RPC 已退役无实际影响，后续可清理 B `nodes.env`。
- **主控 cc-switch / 隧道同步（2026-12-23）**：主控 `cc-switch-tunnels.cmd` 的 `18084` 由 `A:18080` 改为直连 `C:18080`（备份 `.bak-20261223-strixfold-cb`），已重启隧道并实测 `127.0.0.1:18084/health` 200（`model=dsv41`）；cc-switch DB（`~/.cc-switch/cc-switch.db`，备份 `.bak-20261223-strixfold-cb`）中 `claude`（`d12b418d…`）、`claude-desktop`（`344bc464…`）、`opencode`（`strixfold`）三个 provider 名称/notes 更新为 **C+B**（UUID 与 `Base URL=http://127.0.0.1:18084` 不变，路由不失效）。

## 1. 运维卫生（2026-12-16 已落地）

### 1.1 nodes.env 陈旧 C 节点修复（2min 超时消除）

- **问题**：B 站 `/etc/llama-instances/nodes.env` 的 `RPC_NODES` 仍含 `10.10.11.3:50052`（C 站 USB4 地址，C 已于 2026-12-15 摘出 USB4 环），导致 B 站 `infer-unload` 每次 SSH 等该节点超时 ~2m14s。
- **修复**：repo `ops/nodes.env` 与 B 站 `/etc/llama-instances/nodes.env` 同步改为 `RPC_NODES="10.10.10.1:50052"`（保留 `RPC_USER=scott-lau`）；B 站备份 `nodes.env.bak-20261216`。**未改 `infer-unload`/`rpc-nodes` 站上件**（避免触碰 C 站的三站同步件），靠清单消除不可达节点。
- **验证（E1）**：B 站 `rpc-nodes --all` = `10.10.10.1:50052`；`timeout 25 infer-unload __b5_no_such_alias__` 用时 **0.39s**（此前 2m13s–2m14s），pair 不受影响。
- **约束**：若未来新增 RPC worker，须在 `nodes.env` 只登记当前可达节点；若恢复三角环/重新接入 C，需同步 `inventory/net.yaml`、`ops/nodes.env` 与 B 站 `/etc/llama-instances/nodes.env`。

### 1.2 run 目录保留策略

- **命令**（仅 pair 节点 C/B；默认 dry-run，`--go` 才删除；默认保留最新 10 个 + `latest` 指向）：

```powershell
& $py d:\RPC\ops\cluster.py strixfold prune                # dry-run（keep=10）
& $py d:\RPC\ops\cluster.py strixfold prune --keep 5      # 查看将清理哪些旧 run
& $py d:\RPC\ops\cluster.py strixfold prune --go           # 执行清理（仅删合法 UTC run 名，保留 latest 指向）
```

- **规则**：仅匹配 `^\d{8}T\d{6}Z$` 的目录参与；保留最新 `N`（默认 10）个 + `latest` 符号链接目标（即使不在最新 N 内）；`latest` 与当前运行目录绝不被删；非配对节点不访问（C 不在 `STRIXFOLD_MODELS` rank0/rank1）。
- **现状（2026-12-16 演练后；2026-12-22 起 pair 节点 = C/B）**：A/B 各 8 个 run（约 248K/296K），`keep=10` dry-run 待清 0；迁移前旧 `~/tfp/run/serve`（A 1.3M/B 1.1M）为历史快照，**不在策略内、默认保留**（如确认无需回滚证据可人工归档/删除）。C 站首次加载后开始积累 run（`/var/lib/strixfold/serve`）。
- **回归测试**：`tests/test_strixfold_prune.py`（纯函数保留/清理边界 + nodes.env 无 C 陈旧节点）。

### 1.3 已知边界（不在 B-5 改站点件）

- `serve_idle` 的 llama/flash_serve 进程名单缺口仍在只读 DEPLOY 树（B-3 边界）；当前 PEAK_GIB=108 使阈值 116 GiB，空载 120 GiB 下 >~4 GiB 占用会被 MemAvailable 闸拦下；统一 flock 延后。
- `infer-unload` 未加 `-o ConnectTimeout`（避免改三站同步件而触碰 C）；陈旧节点已从清单移除。若未来节点不可达风险回归，应在允许改三站站上件时加 `ConnectTimeout` 并做三站 md5 同步。

## 2. 升级 Runbook（1214 kit / conf / 上游引擎）

### 2.1 升级前（只读记录 + 停服）

1. 记录当前 pin 与证据：`cluster.py versions`、`e2e`、`reqlog sample`（C）、`cluster.py status`；保存 `/opt/strixfold/deploy/current/DEPLOY.json`、`/etc/strixfold/pair-1214.conf`（C/B）、`/var/lib/strixfold/serve/latest/{first_light.json,rank0.log,rank1.log,rank0.pid,rank1.pid}` 到维护目录（主控或站上备份）。
2. 确认无活跃请求/agent 占用（`reqlog` / 观察 18084 流量），宣布维护窗口。
3. 停 pair：`python ops/cluster.py unload --alias deepseek-v4-flash-1214`；确认：C/B 无 `tensorfold-nati`/`tf-dsv41-lanes`、`18080` 不监听、`/var/tmp/halo-gpu.lock` `flock -n` 返回 0（自由）、两站 GTT <2 GB。
4. 如需改 `PEAK_GIB`/conf：两站写入完全相同内容（root:root 644）→ 计算新 sha256 → 更新 `STRIXFOLD_MODELS.conf_sha256`（B-3 已走过 101→108，空载实测后定值，保持 `PEAK_GIB+8 ≤ min(空载 MemAvailable)` 且高于实测峰值）。
5. 如需升级 kit/deploy：将新 deploy/kit/bundle 放至 `/opt/strixfold/deploy/<新commit>` 与 `/data/models/tf-port/...`（校验 manifest/SHA256SUMS），原子切换 `current` 符号链接；`chmod -R a+rX` 确保非 root 可读（阶段 A 踩坑：root 拥有 0600 会导致 `AccessDenied`）；**不要**改 DEPLOY 树内文件内容；更新 `STRIXFOLD_MODELS` 的 deploy commit / conf / bundle pin；若上游改变 `serve_idle`/conf 语义，按 ADR-0019 失效条件重走 B-3 验收（PEAK_GIB/互斥）。

### 2.2 加载与验收（必须逐项）

```powershell
& $py d:\RPC\ops\cluster.py load deepseek-v4-flash-1214   # PREFLIGHT(pin) → serve_idle → first_light up → rank link → BENCH → /health → READY
& $py d:\RPC\ops\cluster.py versions        # C/B deploy/conf/bundle == STRIXFOLD_MODELS pin
& $py d:\RPC\ops\cluster.py e2e             # C :18080 + B rank1 + A :8080（A 只读）
& $py d:\RPC\ops\cluster.py reqlog sample; & $py d:\RPC\ops\cluster.py reqlog summary   # C engine=strixfold 有样本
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
2. 恢复上一版 `/opt/strixfold/deploy/current` 符号链接（或上一 commit 目录）+ 恢复上一版 C/B `/etc/strixfold/pair-1214.conf`（同字节）+ 恢复 `STRIXFOLD_MODELS` 对应 pin（deploy_commit/conf_sha256/bundle_sha256）。若改了 `STRIXFOLD_MODELS` 注释/值，用 `git diff` 仅恢复该常量块。**回滚到 A/B 拓扑**：A 旧 conf/deploy/权重仍保留，恢复 A/B `pair-1214.conf.bak-strixfold-20261222`、A `strixfold-relay.socket`、B/C tunnel 指向 A 并改回 `STRIXFOLD_MODELS`（rank0=A/rank1=B/conf sha `a176184c…`）。
3. 重新执行 2.2 加载与验收；记录回滚 run 与 `versions`/`e2e` 证据；旧的 `/var/lib/strixfold/serve/<旧run>` 仍在（默认保留 10 个）可供比对。
4. 若新方案不可回滚（上游 conf/引擎不兼容），保持 pair 停止（零自加载允许停机），按 2.1 重新准备并与阶段 A 回退演练同法验证。

### 2.4 2026-12-22 影子升级记录（`a58d64d96274` → `23fe13fadb4a`，上游 main `e7495f52161d`）

- **上游基线**：`Shoestring-dev/StrixFold` main `e7495f52161dc60f260266602cd776747fdee74e`（12-21；含 #129/#130/#131/#132/#133）；B 站导入本地 commit `23fe13fadb4a524a6ae65eae2e5cdf74839aa8b0`（tree `400c547b72a02b697eeca9b571b338bfacb77b75`，与上游 tree 一致）。
- **构建**：B 站 `zig_build.sh install` + `zig_build.sh test test-dsv41-hip-host native-hip dsv41-hip-gpu-test -Dhip-triton-kit=$HOME/tfp/tri/kit/gfx1151 -Drocm=/opt/rocm/core-10.0` rc=0；kit manifest `1756cfb33aab…`（172 objects / 357 kernels）；GPU 测试 smoke/abi PASS，glue 12/13（仅既有 `clock` 标定检查失败，与 12-14 旧回执同型）。回执：`/home/scott-lau/tfp/arch/receipts/20261222T052601Z/`。
- **部署**：新快照 `/opt/strixfold/deploy/23fe13fadb4a`（A/B 同哈希，`SHA256SUMS` 通过）；`current -> 23fe13fadb4a`；旧 `a58d64d96274` 保留。`STRIXFOLD_MODELS.deploy_commit` 更新为 `23fe13fadb4a…`；conf/bundle pin 不变。
- **加载验收（run `20261222T052951Z`）**：rank1 `loaded_s=39.9`、`model open 39.87s`、`arena_used=3.45 GiB`（旧约 4.86 GiB）；BENCH code 82.71 / prose 45.46 / prefill 1258.9 tok/s（12-16 旧版 code 79.9 / prose 43.1 / prefill 1172.4，单次口径）；`/health` `model=dsv41 context_length=1046510`；`memory.active≈104.3 GiB`；GTT A/B ≈105.1/104.2 GiB（旧 114.32/113.32 GB）；`MemAvailable` A/B ≈15.2/16.0 GiB（旧 12.8/14.5 GiB）。
- **门禁/冒烟**：`cluster.py versions` ✓、`e2e` 三站 ✓、`rpc_check --only strixfold,gates,usb4,engine,stations` PASS（stations 既有黄灯）、`flow verify --no-ledger` PASS（10/10）；主控 18081–18084 隧道已恢复，`18084/health` 200，`/v1/chat/completions` 冒烟 200（`exact_mode=exact`）。
- **回滚**：`/opt/strixfold/deploy/current -> a58d64d96274` + `STRIXFOLD_MODELS.deploy_commit` 回 `a58d64d9627465ac2c7d8c4c4690bbaaeab96739` 后按 §2.2 重新 load。

### 2.5 2026-12-22 升级后回归与主机自愈加固

**回归（run `20261222T052951Z` 仍在线）**：
- 长上下文：30,011 prompt tokens 请求 200，wall 19.078s，回复 `OK`。
- 4 流并发：4/4 200，整批 wall 4.407s（每请求 58–99 completion tokens）。
- Soak：150.5s、475 请求、**0 错误**，平均延迟 1.066s、p95 1.235s；结束后 `/health` `memory.active=112,011,163,348`（与基线一致，无增长）；A/B GTT ≈112.90/111.88 GB；rank0/rank1 日志末 200 行无 error/fail/timeout/warn；run 未重启。

**A 站 netconsole 时序修复**：
- 根因：原 `modules-load.d/netconsole.conf` 在启动 5s 加载时 `thunderbolt0` 未创建，`netpoll: netconsole: thunderbolt0 doesn't exist, aborting`。
- 修复：A `/etc/modprobe.d/netconsole.conf` 改为 LAN 目标 `6665@192.168.10.33/enp195s0,6665@192.168.10.32/78:55:36:09:70:00`；早期 `modules-load.d/netconsole.conf` 改名为 `.disabled-20261222`；新增并 enable `/etc/systemd/system/netconsole.service`（`After=network-online.target NetworkManager.service`，oneshot `modprobe netconsole`）。B `/usr/local/bin/netconsole-listen.py` 由绑 `10.10.10.2` 改为 `0.0.0.0:6665`（备份 `.bak-20261222`）并重启服务。
- 验证：A dmesg 显示 `network logging started`（local 192.168.10.33/enp195s0 → remote 192.168.10.32）；测试 `<2>netconsole LAN test` 已落入 B `/var/log/netconsole-a.log`（13:39:45）。

**2026-12-22 双向对称取证（B 加 sender + A 加 receiver）**：
- B `/etc/modprobe.d/netconsole.conf`：`6665@192.168.10.32/enp193s0,6665@192.168.10.33/c8:ff:bf:0c:66:f4`；新增并 enable `/etc/systemd/system/netconsole.service`（同 A 模板，Description=B→A）；模块 `netconsole` 已加载（dmesg：remote 192.168.10.33 / remote ethernet c8:ff:bf:0c:66:f4 / network logging started）。
- A 新增 `/usr/local/bin/netconsole-listen.py` + `netconsole-listen.service`（+ `OOMScoreAdjust=-800` drop-in），enable/active，监听 `0.0.0.0:6665`。
- 接收脚本升级为按来源 IP 分文件：`192.168.10.33 → /var/log/netconsole-a.log`（B 端，沿用原路径）、`192.168.10.32 → /var/log/netconsole-b.log`（A 端）；B 原脚本备份 `/usr/local/bin/netconsole-listen.py.bak-bidir-20261222`。
- 验证（`<1>` 级 kmsg；因 `kernel.printk` console_loglevel=4，测试需 `<1>` 才出 console，真实 panic/oops 为 ≤3 级会正常发送）：A→B 落入 B `/var/log/netconsole-a.log`（21:31:15 `netconsole-test-A2B_L1-20261222`）；B→A 落入 A `/var/log/netconsole-b.log`（21:31:15 `netconsole-test-B2A_L1-20261222`）。
- 回滚：B `systemctl disable --now netconsole.service` + 删 `/etc/modprobe.d/netconsole.conf`；A `systemctl disable --now netconsole-listen.service`。边界：C 站仍无 netconsole sender/receiver（未在本次范围）。

**三站内核自愈配置**：
- 写入/更新 `/etc/sysctl.d/99-softlockup-forensics.conf`（A 旧文件备份 `.bak-20261222`）：`kernel.watchdog=1`、`kernel.softlockup_all_cpu_backtrace=1`、`kernel.softlockup_panic=1`、`kernel.hardlockup_panic=1`、`kernel.panic=10`、`kernel.hung_task_panic=0`、`vm.panic_on_oom=0`。
- A/B/C `sysctl -p` 已生效并复核（`panic=10 / softlockup_panic=1 / hardlockup_panic=1 / backtrace=1 / hung_task_panic=0 / panic_on_oops=0 / panic_on_oom=0`）。
- 边界：不触发真实 panic 测试；不重启站；软/硬 lockup 自动重启路径需后续维护窗口演练验证。回滚：A 恢复 `.bak-20261222`（B/C 删除该文件），`sysctl --system`；netconsole 回滚恢复 `.bak-20261222` 并 disable `netconsole.service`。

**cluster-watchdog M5 识别 StrixFold（2026-12-22）**：
- 原因：StrixFold 1214 运行占 GTT ≈105G，但 `llama-server@*` 为空 ⇒ M5 每分钟误报 `GTT 残留 105G/104G (无 active 实例)`。
- 修复：仓库 `ops/station-bin/cluster-watchdog` 新增 `STRIXFOLD=$(pgrep -f 'native-hip/bin/(tensorfold-native|tf-dsv41-lanes)')`，M5 条件改为 `[ -z "$ACTIVE" ] && [ -z "$STRIXFOLD" ]`；三站同步（B/C md5 `daa35204…`、A 变体 `a89c4a62…`；备份 `.bak-m5strixfold-20261222`；C 仅同步脚本不启用 timer）。
- 验证：A/B 手动 `systemctl start cluster-watchdog.service` + 等待 timer 一轮，`/var/log/cluster-watchdog.log` mtime 停在 21:45:45/44，无新增 M5 WARN；`pgrep` 命中 StrixFold rank PID（A 19209 / B 36951）。

### 2.6 2026-12-23 Prompt cache 首期启用（PROMPT_CACHE_GIB=0.4）

- **配置**：B/C `/etc/strixfold/pair-1214.conf` 第 222 行 `PROMPT_CACHE_GIB=0` → **`0.4`**（每 rank 预算，pair 合计约 0.8 GiB GTT）；`REPLY_STATES` 保持空（关）、`PROMPT_DISK_GIB=0`；两站同字节 sha256 **`88948f651d7db1e589ef6530746fa2442e96476c7d0b249b949323ddeb49e4cd`**，备份 `/etc/strixfold/pair-1214.conf.bak-20261223`；已同步 `STRIXFOLD_MODELS.conf_sha256`。
- **重载**：`cluster.py unload/load deepseek-v4-flash-1214` → run **`20261223T051439Z`**；`config 88948f651d7d`；rank1 linked `loaded_s=39.9`；BENCH 单次 code 74.37 / prose 40.59 / prefill 1149.3 tok/s（单次口径，波动）。
- **缓存命中验证**（经主控 `18084` → C `18080`）：
  - `/v1/chat/completions` 冷请求 9,110 prompt tokens `cached_tokens=0`；第二轮 9,120 tokens **`cached_tokens=8192`**；第三轮 9,131 tokens **`cached_tokens=8192`**；
  - `/v1/messages`（Claude Code 路径）同 system 前缀 `cache_read_input_tokens=8192`；
  - `/metrics`：`prompt_cache_hits_total=3`、`misses=5`、`kept=2`、`evicted=0`、`refused=0`、`prompt_tokens_cached_total=32768`；rank0 日志 `done ... cached=8192`。
- **资源**：`/health` `memory.active=112,024,532,692`（较缓存前 +13.4 MB，仅 2 个 state）；C/B `MemAvailable≈12/15 GiB`、GTT `112.83/111.92 GB`（与缓存前基本持平，预算未占满）；`versions` conf `88948f651d7d` == pin；`rpc_check --only strixfold,gates,usb4,engine,stations` PASS（stations 既有黄灯）；`flow verify --no-ledger` PASS（10/10）；`e2e` B/C ✓、A :8080 离线（A 已退出 pair，预期）。
- **回滚**：两站恢复 `/etc/strixfold/pair-1214.conf.bak-20261223`（或 `PROMPT_CACHE_GIB=0`）→ `conf_sha256` 回 `66806622fbbb…` → `cluster.py unload/load`；重载会清空内存缓存。

### 2.7 2026-12-23 Prompt cache 二期：sf-disk 磁盘层启用

- **配置**：B/C `pair-1214.conf`：`PROMPT_DISK_GIB=0` → **`32`**（每 node 预算）、`PROMPT_DISK_QUEUE_MIB=1024` → **`256`**（每 rank 宿主队列）；其余 `PROMPT_DISK_DIR=/var/lib/strixfold/cache/prefix`、`PROMPT_DISK_FLOOR_GIB=16`、`PROMPT_DISK_MIN_TOKENS=8192`、`PROMPT_DISK_RATE_MIB=1024` 保持；`PROMPT_CACHE_GIB=0.4`、`REPLY_STATES` 关。两站同字节 sha256 **`5353fe295b081610e34f0662fa53386a83571082fb7efd80c2485d9f3c687101`**，备份 `.bak-phase1-20261223`；pin 已同步。
- **重载**：run `20261223T051858Z`（config `5353fe295b08`），rank1 linked `loaded_s=34.7`；sf-disk 两站 open：rank0 ns `31a2386664a8f482b79c88b78742e788`、rank1 ns `335689b8d18a31565403e97558db6397`，`budget_gib=32`、`block_bytes=1,822,720`、`slot_bytes=6,684,672`（6.375 MiB），目录 `/var/lib/strixfold/cache/prefix/<ns>/{s,b}` 自动创建（0700）。
- **写入验证**：9,113 tokens 冷请求（`cached_tokens=0`）→ 后台写盘 1 个 state / 4 blocks / **13,976,120 B**（~13.3 MiB/rank）；两站各 6 文件、`du=14M`；日志 `sf-disk: rank=0 event=save result=written tokens=8192 blocks=4 bytes=6684888 ms=136`（rank1 226ms）；metrics `prompt_disk_saved_total=1`、`prompt_disk_bytes=13976120`、`failed/skipped/evicted=0`。
- **跨重启复用验证**：再次 unload/load → run `20261223T052056Z`；两站 `event=open states=1 blocks=4 mib=13`、`event=reconcile states=1 dropped=0`；同一 9,113 tokens 请求返回 **`cached_tokens=8192`**；日志 `event=resume result=hit tokens=8192 bytes=13976120 ms=187 rank0=ok rank1=ok`；metrics `prompt_disk_hits_total=1`、`misses=0`、`prompt_tokens_cached_total=8192`。
- **资源/门禁**：`/health` `memory.active=112,017,848,020`；C/B `MemAvailable≈12/16 GiB`、GTT `112.83/111.92 GB`；磁盘占用 14M；`versions` conf `5353fe295b08` == pin；`rpc_check --only strixfold,gates,usb4,engine,stations` PASS（stations 既有黄灯）；`flow verify --no-ledger` PASS。
- **回滚**：恢复 `.bak-phase1-20261223`（仅内存缓存）或 `.bak-20261223`（缓存关闭）→ pin 同步回 `88948f65…` / `66806622…` → unload/load；旧 namespace 文件不会自动删除，确认不再需要后可清理 `/var/lib/strixfold/cache/prefix`。

### 2.8 Prompt cache 运行管理、清理与回滚矩阵（2026-12-23）

**配置真值与备份**

| 阶段 | `PROMPT_CACHE_GIB` | `PROMPT_DISK_GIB` | `PROMPT_DISK_QUEUE_MIB` | conf sha256 | 备份（B/C 两站） |
|---|---|---|---|---|---|
| 当前（phase 2） | 0.4 | 32 | 256 | `5353fe295b081610e34f0662fa53386a83571082fb7efd80c2485d9f3c687101` | 当前文件；变更前备份 `.bak-phase1-20261223` |
| phase 1（仅内存） | 0.4 | 0 | 1024 | `88948f651d7db1e589ef6530746fa2442e96476c7d0b249b949323ddeb49e4cd` | `.bak-phase1-20261223` |
| phase 0（关闭） | 0 | 0 | 1024 | `66806622fbbb6dcc9655a5646cc6487b98df9d9bd1f87cd8cb6e0d3b0e425240` | `.bak-20261223` |

- 两站 conf 必须**同字节**；任何修改流程：两站备份 → 同时改 B/C → `sha256sum` 核对一致 → 更新 [cluster_const.py](../ops/cluster_const.py) 的 `STRIXFOLD_MODELS.conf_sha256` → `cluster.py unload/load`；否则 `versions`/preflight 报错。
- `REPLY_STATES` 保持空/0；`PROMPT_DISK_GIB>0` 必须 `PROMPT_CACHE_GIB>0` 且 WORLD=2（`serve_lib.sh` 校验）。

**日常观测（权威口径）**

- 指标：C `127.0.0.1:18080/metrics`（或主控 `18084/metrics`）：
  - 内存层：`prompt_cache_hits_total / misses_total / kept_total / evicted_total / refused_total / failed_total`、`prompt_tokens_cached_total`；
  - 磁盘层：`prompt_disk_hits_total / misses_total / saved_total / skipped_total / failed_total / evicted_total`、`prompt_disk_bytes`。
- 日志：C `/var/lib/strixfold/serve/latest/rank0.log` 的 `done chatcmpl ... cached=...`、`sf-disk: rank=0 event=open/save/resume`；B rank1 的 `sf-disk: rank=1 event=open/load/save`。
- `/health` 的 `memory.cache` 字段始终为 0，**不代表 prompt cache**；以 `/metrics`、日志与 `du -sh /var/lib/strixfold/cache/prefix` 为准。
- 目录：`/var/lib/strixfold/cache/prefix/<namespace>/{s,b}`（0700，每 rank 独立 namespace；block 共享 + state 文件）。

**管理操作**

- **清空内存缓存**：`cluster.py unload/load deepseek-v4-flash-1214`（重载即清空内存层；磁盘层保留，重载后可读回）。
- **清空磁盘缓存**：先 `cluster.py unload --alias deepseek-v4-flash-1214`（停 pair 后执行），再在 B/C 删除目标 namespace 或 `rm -rf /var/lib/strixfold/cache/prefix`；重新 `load` 时自动重建目录。**pair 运行中不要删除**。
- **扩容/缩容**：若 `prompt_cache_evicted_total` 增长快或命中率偏低，可在确认 `MemAvailable`/GTT 余量后把 `PROMPT_CACHE_GIB` 从 0.4 逐步调到 0.5/1.0；若 `prompt_disk_evicted_total` 增长或 `prompt_disk_bytes` 接近 32 GiB，可提高 `PROMPT_DISK_GIB` 或清理旧 namespace；`refused>0` 说明单 state 超过预算（当前 6.375 MiB << 0.4 GiB，正常不会出现）。
- **注意**：任何 conf/deploy/bundle/kit 变更都会改变 sf-disk identity/namespace，旧 namespace 文件保留但不再命中；确认不需要后可清理。

**回滚矩阵**

| 目标 | 操作 | 预期验证 |
|---|---|---|
| phase 2 → phase 1（关磁盘、保留内存缓存） | B/C 恢复 `pair-1214.conf.bak-phase1-20261223` → pin 改回 `88948f65…` → `unload/load` | `versions` conf 匹配；无 `sf-disk event=open`；内存缓存 `cached=8192` 仍工作；旧 namespace 文件保留但不再读取 |
| phase 2/1 → phase 0（缓存全关） | B/C 恢复 `pair-1214.conf.bak-20261223` → pin 改回 `66806622…` → `unload/load` | `versions` conf 匹配；`prompt_cache_*`/`prompt_disk_*` 指标消失或为 0；`done ... cached=0`；无 sf-disk open |
| 清理旧磁盘数据 | 停 pair 后删除 `/var/lib/strixfold/cache/prefix`（或指定旧 ns）；再 load | 新 namespace 重建，磁盘占用回到 0；不影响内存缓存 |

- 回滚后建议跑 `cluster.py versions`、`rpc_check --only strixfold,gates,...`、`flow verify --no-ledger` 并记录 run；`.bak-20261223` / `.bak-phase1-20261223` 两份备份不要覆盖。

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
| 访问面健康 | A/B 本地 `curl 127.0.0.1:18084/health`，C 本机 `18084`/`18080` | 连续 2 次（每 60s）非 200 或 model 非 dsv41 ⇒ 告警；先查 `strixfold-relay.socket/service`(C) 与 `strixfold-tunnel.service`(A/B) |
| 常驻单元 | C `systemctl is-active strixfold-relay.socket`，A/B `is-active/is-enabled strixfold-tunnel.service` | inactive/disabled ⇒ 告警；A/B 隧道 unit `Restart=always`，反复重启需查 SSH/网络 |
| 双 rank 进程 | C `pgrep -x tensorfold-nati`，B `pgrep -x tf-dsv41-lanes` | 只存在一个 ⇒ pair 半死，按 §3 恢复（`unload`→`load`）；无自动重启，勿手删锁文件（先确认无持有者） |
| GTT / 内存 | C/B `mem_info_gtt_used`、`MemAvailable` | 运行中 GTT≈113GB、avail≈12–15GB 属正常（C 空载 MemAvailable ≈119 GiB）；空闲 GTT <2GB；异常高且无进程 ⇒ 残留告警 |
| 锁 | `/var/tmp/halo-gpu.lock` `flock -n` 测试 | pair 运行时应持有（rc=1）；空闲时或 kill 后应释放（rc=0）；空闲仍持有 ⇒ 查 `lock_watch`/残留进程 |
| 端口/监听 | C `18080`、三站 `18084` 仅 loopback 监听 | 0.0.0.0 暴露或端口被未知占用 ⇒ 告警；`ports` 断言可查 |
| run 目录/资产 | `cluster.py strixfold prune` dry-run；`du -sh /var/lib/strixfold/serve` | run >10 或目录异常增长 ⇒ 定期 prune；旧 `~/tfp/run/serve` 可归档；磁盘/权重 manifest 校验随 `versions`/`strixfold` 门禁 |
| Pin 漂移 | `cluster.py versions`、`rpc_check --only strixfold` | 任一 C/B pin 与 `STRIXFOLD_MODELS` 不符 ⇒ 阻断升级/加载（preflight fail-closed） |
| 质量/吞吐 | `reqlog summary`（engine=strixfold、g_tps、完成请求、MTP 接受率）、`e2e`/`flow verify` | 性能回归或 MTP 接受率异常下降 ⇒ 查新 run BENCH/日志；`flow verify` 应 10/10 |
| 升级/变更 | 记录 run 时间戳与 DEPLOY/conf/bundle pin | 每次升级后按 §2.2 逐项验收并留档；A 站不在本 pair 监控范围（仅只读 `e2e`/门禁） |

## 5. 证据与未覆盖边界

- 演练原始输出与时间戳见阶段 B 调研 §16 及本轮执行记录；`nodes.env` 备份 `/etc/llama-instances/nodes.env.bak-20261216`；`rpc-nodes --all` 现只输出 `10.10.10.1:50052`；B 站 dummy `infer-unload` 0.39s。
- 未覆盖：rank 进程崩溃后的**自动重启**（上游/设计无，人工 `unload`→`load` 恢复）；`serve_idle`/统一 flock（B-3 已知边界）；C 站不纳入本 runbook 的任何变更（读门禁除外）。
- 升级若改变 DEPLOY 树/conf 语义，触发 ADR-0019 失效条件，须重走对应 B-3/B-2 验收。
