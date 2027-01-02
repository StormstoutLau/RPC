# station-bin/ — 两站 /usr/local/bin 推理框架的仓库快照

> 快照时间: 2026-09-04 · 来源: B 站（两站 md5 一致，见下）
> 用途: 版本控制 + 灾难恢复参照。修改站侧脚本时**先改这里（review）再同步上站**，保持两站一致。
>
> **2026-10-28 布局（review-p2-big #8A）**：本目录**只放部署件 / 入口运行时件 / 在跑夹具**；
> 一次性 `_*` 探针已归档到 [`archive/station-bin-probes/`](../../archive/station-bin-probes/README.md)
> （只读证据，不部署、不进门禁）。新增根目录 `_*` 件会被 `station-layout` 门禁判红 —— 白名单只有 9 项（见 `inventory/ops.yaml` 的 `station_bin_layout.root_keep`）。

## 文件清单

| 文件                   | 站侧路径                                | 说明                                         |
| -------------------- | ----------------------------------- | ------------------------------------------ |
| infer-load           | /usr/local/bin/infer-load           | 加载入口（默认后端 unsloth；--backend 回退 llama-rpc/single/vllm；显式后端同时决定 RPC 与否 + 写运行时覆盖层） |
| infer-unload         | /usr/local/bin/infer-unload         | 卸载（含 unsloth 清理 + F2：rpc-server 未运行时跳过 GTT 等待 + 2026-09-15：停**全部** worker 的 rpc-server） |
| infer-list           | /usr/local/bin/infer-list           | 模型清单（建议后端=unsloth，embedding/AWQ 特殊）          |
| llama-serve-instance | /usr/local/bin/llama-serve-instance | systemd 实例包装器（回退路径用；head 侧，消费 conf 的 `LLAMA_SERVER_BIN`/`N_GPU_LAYERS`） |
| rpc-serve-instance   | /usr/local/bin/rpc-serve-instance   | **RPC worker 包装器**（2026-09-29 新增；`rpc-server@<alias>` 单元调它，消费 conf 的 `LLAMA_RPC_SERVER_BIN` —— head 与 worker **同版引擎**这一条就靠它落地） |
| cluster-ttl          | /usr/local/bin/cluster-ttl          | 空闲 TTL 自动卸载检查器（60s oneshot，**默认关**；见下 P2-5）  |
| load-gate            | /usr/local/bin/load-gate            | **加载前内存门禁**（4 条硬规则：used+need+12G≤total / avail≥need+12G / 已有 llama RSS+need+12G≤total / loadavg1>8 WARN）；默认查本机，可传 peer 站 |
| load-mem-gate        | /usr/local/bin/load-mem-gate        | 内存门（12G 垫）                                 |
| wait-gtt-release     | /usr/local/bin/wait-gtt-release     | GTT 回收等待                                   |
| model-locate.sh      | /usr/local/bin/model-locate.sh      | **模型定位共享库**（P1 #3，2026-10-27；`infer-load`/`infer-list` 共同 source） |
| conf-lib.sh          | /usr/local/bin/conf-lib.sh          | **conf 读写共享库**（P1 #4；双引号+转义+原子写，`infer-load` source） |
| conf-get             | /usr/local/bin/conf-get             | conf 读取 CLI 薄壳（`conf-get <file> <key>`；`rpc_check` 权重存在性检查用） |
| cluster-watchdog     | /usr/local/bin/cluster-watchdog     | 双机 health 看门狗（60s oneshot；A/B 两站仅 `PEER` 不同：A=192.168.10.32 / B=192.168.10.33，管理 LAN） |
| claude-1214          | /usr/local/bin/claude-1214          | **Claude Code 显式 opt-in 1214 包装命令**（ADR-0019 D3，三站同内容；`--settings` 覆盖 `ANTHROPIC_BASE_URL=127.0.0.1:18084`/1M/16k；不改 `settings.json`；`STATION_BINS` md5 对账） |
| llama-mem-precheck   | /usr/local/bin/llama-mem-precheck   | **拉起前内存预检**（O-196；由 `llama-serve-instance` 调用；97=内存不足/98=已知 No-Go 128k 单站；三站同构，`STATION_BINS` md5 对账） |
| reqlog               | /usr/local/bin/reqlog               | 请求/时延/token 采样式日志（ADR-0019 B-2：支持 llama 与 StrixFold `tensorfold:` 指标；无 /slots 不伪造槽；`STATION_BINS` md5 对账） |
| thermal-monitor      | /usr/local/bin/thermal-monitor      | **L1 温度/功耗采样+阈值告警**（2026-12-22 A 站热管理；`thermal-monitor.timer` 每 5s oneshot，JSONL 写 `/var/log/thermal-monitor.jsonl`，超阈值写 `/dev/kmsg` 经 netconsole 到对端；三站同件 `STATION_BINS` md5 对账，当前仅 A 启用 timer） |

## 站上一致性

修改后核对：`md5sum /usr/local/bin/<file>`（三站必须一致；`cluster-watchdog` 例外：A 站为 A 变体）。
**当前（2026-10-28，站上件 · 三站）**：infer-load **`8432f5fa...`**、infer-unload **`f09e5524...`**、
llama-serve-instance **`8cc80844...`**、**rpc-serve-instance `3296d972...`**、infer-list **`c7fc5176...`**、
**cluster-ttl `89af1078...`**、**model-locate.sh `c9e0374c...`**、**conf-lib.sh `8a311f9e...`**、
**conf-get `c079f0a2...`**、load-mem-gate **`0f3ee521...`**、wait-gtt-release **`a27edcc9...`**、
cluster-watchdog **B/C `daa35204...` · A `a89c4a62...`**（2026-12-22 M5 加入 StrixFold 识别：`STRIXFOLD=$(pgrep -f 'native-hip/bin/(tensorfold-native|tf-dsv41-lanes)')`，有 StrixFold 进程时跳过 GTT 残留告警；三站已同步，A 为 PEER=192.168.10.32 变体，备份 `.bak-m5strixfold-20261222`；C 仅同步脚本不启用 timer）。
**thermal-monitor `324caa53...`**（2026-12-22 新增；三站同件已部署，A 启用 `thermal-monitor.timer`（每 5s，`/var/log/thermal-monitor.jsonl` + 超阈值 `/dev/kmsg`→netconsole 到 B），B/C 仅同步脚本未启用 timer；仓库单元 `ops/thermal-monitor.service`/`.timer`）。
（2026-10-28 `review-p2-big` 改动：12 个执行件 prologue → `set -euo pipefail`（`load-gate` 保留 `set +e` 豁免）；
`cluster-watchdog` 的远端探测改**引用型 heredoc**（原单引号串里嵌 `awk '{print $1}'` 被提前闭合 ⇒ `$1` 本地展开，
开 `-u` 后当场暴露）；`infer-list`/`ocrun` 补显式守卫。部署：三站「备份 `*.bak-p2big-20261028` → `install -m 755`
→ `bash -n` → md5 对账」；`gates` **36/36**。冒烟（B）：`load-gate 1` rc=0 · `load-mem-gate 1` rc=0 ·
`infer-list B` 14 行 · `conf-get` 输出真实路径 · `rpc-nodes --all` 2 节点 · watchdog oneshot rc=0；
A/C：`infer-list` rc=0、watchdog rc=0（C 无该 unit，直接跑二进制）。`ocrun` 三站已更新；
`rpc-nodes` A/B 更新（C 无此件）；`backup-memories.sh` 三站均无（未部署，属手动件）。）
（2026-10-28 P2 `review-p2-small` 改动：`infer-load` `184dc54c…` → `891165f3…`（身份/家目录收敛：
`AWORK=$(id -un)@…`、`/home/<user>/*` → `$HOME/*`）；`infer-unload` `a9f8f3f0…` → `0f1844a6…`（`$HOME` + `RPC_USER` 派生）；
`infer-list` `b33f6437…` → `98c084c4…`（NODE 去 `.local`，仅管理 LAN IP + `$(id -un)`）；
`cluster-watchdog` `…` → B/C `183c22b0…` / A `6abcd44f…`（`PEER` 改 IP、`SERVICE_USER` 单点）。
部署：三站「备份 `*.bak-p2small-20261027` → `install -m 755` → `bash -n` → md5 对账」；A 站 watchdog 以
`PEER=192.168.10.32` 变体部署，B/C 用仓库缺省 `PEER=192.168.10.33`。冒烟：B/A `infer-list` 均能扫出三站清单。）
（2026-10-22 `infer-load` 改动 `582fd068…` → `28ce417c…`：新增 **`--rpc-target <ip:port>`**（仅 llama-rpc；
仅本次加载覆盖 conf 的 RPC_TARGET，并经 `/run` 覆盖层让 systemd 单元同样生效；值有字符白名单）；GTT 等待改为等**实际 worker**
（auto 仍等 A）；RPC 节点启动改为**只起本次 worker**（传 rpc-nodes 第三参数）。
同批 `ops/rpc-nodes` 改动 `30b1a71d…` → `e3b75914…`（A/B 两站）：`--start <alias> [<ip:port>]` 第三参数
= 节点过滤（不匹配则 skip；过滤器不在 RPC_NODES 内 ⇒ exit 3）；`--start` 改为输出**本次已起**节点
（原先 `exec "$0"` 会重探全部，过滤时会误报未用节点）。）
（2026-10-21 `infer-load` 改动 `2dd2f6cf…` → `582fd068…`：新增 `STUDIO_FLAGS`（conf 键 + unsloth 启动行追加
+ 禁 `-c/--ctx-size/-fa/--flash-attn` 的守卫）；`cluster-ttl` 改动：容器先 `docker rm -f` + `flash_serve` 识别。
两张 `.bak-studioflags-20261021` / `.bak-halogen-20261021` 留在三站 `/usr/local/bin`。）
（2026-10-12 `infer-load` 改动 `a2e8604f…` → `2dd2f6cf…`：**Bug B** = `ALL_ALIASES` 改为按 gguf **文件**
分组（覆盖"仓库级直放"depth-1，与 `infer-list` 同规则）；**Bug C** = `_set_conf_key` 追加前补换行（防末行粘连）。
详见 [单站引擎轴不一致调研与统一方案 §5.2](../../docs/2026-10-12_单站引擎轴不一致调研与统一方案.md)。
⚠ 同批（2026-10-12）：**`load-gate` 三站落后仓库一份（ADR-0014，2026-10-10；站上 56 行 vs 仓库 71 行）**
⇒ `gates` 曾判红；**已按纪律部署对齐**（备份 `…bak-adr0014-20261012` → `install -m 755` → 核 md5 == 仓库
`f082f8c689…` → `bash -n` → 冒烟 `load-gate 1` rc=0）⇒ `gates` **PASS**（站上件一致 **27/27**）。
见同文档 §5.3。）
（2026-09-29 的 `llama-serve-instance` 值 = `df8f7bbb...`，见下条。）
（`gates` 门禁按仓库副本逐站比对 md5 ⇒ 上表值可由 `ops\rpc.ps1 check -Only gates` 复算，
无需手工核 —— 改了仓库副本就必须部署，否则当场判红。）

**2026-10-03 `llama-serve-instance` 改动（`df8f7bbb...` → `e8c20ede...`）**：把**硬编码的 `--host 0.0.0.0`** 收敛为
`--host 127.0.0.1`。依据三条：① 本仓规范已定目标值（`spec/d6-agent-standard/unsloth-a-station.md`：
「`--host 0.0.0.0` → 可跨机访问（**D6 不跨机, 现状保留 `127.0.0.1`**）」）；② 实测**无任何跨机消费者** —— 现役
全是「`ssh <站>` + `curl 127.0.0.1:8080`」（`ops/cluster.py` 的 e2e/load/unload/健康探测、站上
`~/.config/opencode/opencode.jsonc` 与 `~/.claude/settings.json` 三站**均为 `127.0.0.1:8080`**），
跨机引用全属**已退役的 LiteLLM 网关时代或纯文档**；③ 本仓已把「默认 `0.0.0.0` 对局域网无认证开放」登记为
安全隐患（`docs/分布式推理.md` §安全加固）。⚠ **RPC 面不受影响**（worker 走 `:50052`，`ports.yaml` 已绑 `10.10.10.1`）。
**部署**：三站「备份 `*.bak-20261003` → `install -m 755` → 核 md5 == 仓库副本 → `bash -n`」；
A 站引擎**重启一次**生效（journal 实测 `listening on http://127.0.0.1:8080`，推理 **56.6 t/s** 正常）。
★ 另两处同源 `0.0.0.0` 已一并收敛（均**非站上件**、无运行影响）：顶层遗留副本 `../llama-serve-instance`（**已删除**）、
B 站遗留单元 `../llama-server.service`（**实测 `disabled`/`inactive`**，非活单元）。
★ **第三处同源但【不改】**：本目录的 `_davidau_start.sh`（`--host 0.0.0.0 --port 18081`）——
**2026-10-03 实测三站 `1808x` 全部无监听**（该服务当前未跑），且它是**下划线私有临时件**
（个人 build 路径 `~/llama.cpp/build/bin/llama-server` + `nohup` + `/tmp` 日志；**不在 `STATION_BINS`、非 conf 驱动**）
⇒ 判为「**按需手工启动的实验辅助**，`0.0.0.0` 只在手工启动时生效」⇒ **留在原样并登记在此**（改它无收益，反而改动了别人的实验件）。
⚠ 若将来该件转为**常驻/纳管**，须按本文件同一条纪律收敛绑定。

★★ **行尾陷阱（2026-09-29 踩到两次，必读）**：本仓 `core.autocrlf=true` ⇒ **任何**重写工作树的
git 操作（`checkout` / `stash pop` / `reset --hard`）都会把文本文件落成 **CRLF**。而这些件在 Linux 上
由 **bash 执行** ⇒ ① 部署后 `bash -n` 报 `未预期的记号 $'in\r'`（脚本全坏）；② `gates` 的**逐字节**
比对判红（内容其实一致 ⇒ **假红**，会诱导人去"修"没坏的东西）。
实测两次：首次部署当场语法错误；同日 `git stash pop` 后门禁从 `站上件一致 18/18` 掉回 `10/18`。
⇒ **已由 [`.gitattributes`](../../.gitattributes) 结构性锁死**（`ops/station-bin/*` · `ops/rpc-nodes` ·
`ops/*.service` · `ops/*.timer` ⇒ `text eol=lf`），删文件重新检出**实测仍是 LF**。
不再依赖"改的时候记得检查"这种人工承诺。**部署仍一律用「SFTP 上传 + `install -m 755`」**。
（下表 2026-09-17 / 2026-09-04 的旧值已作废，保留仅为历史：infer-load `229c1328...`(B)/`09e8b60e...`(A)、infer-unload `dc948d63...`、infer-list `5b6d40fc...`。）
（infer-load `e474b761` = 2026-09-17 遗留 1+2 修复版：头部注释改为实测口径 + **移除 `LLAMA_SERVER_PATH` 注入**；前一版 `d57a9021...` 已备份为 `/usr/local/bin/infer-load.bak-20260917-llamaserverpath`。详见 [TRACKER §2.6](../../spec/upstream-tracker/TRACKER.md)。）
**2026-09-22 补登记 `load-gate`**（此前本表漏列 ⇒ 该件无部署记录、无 md5 基线）：当前值 **`07ad7e01...`**（**三站一致**，且 == 仓库副本 [load-gate](./load-gate)，0 个 CR）。本次改动 = 4 处 peer ssh 补 `-o BatchMode=yes`；改法是"先改仓库副本 → 三站 `cp -a` 备份（备份 md5 == 原 `6acec519...`，逐站核过）→ `install -m 755` → 逐站核新 md5 + `bash -n` + 跑 `load-gate 1` 回归"；回滚 = 三站 `sudo cp -a /usr/local/bin/load-gate.bak-20260922 /usr/local/bin/load-gate`。
**2026-09-22 再补 `wait-gtt-release`，并把本表的"手工 md5 约定"升级为机器判据**：该件仓库副本 = `a60b1877...`（判据是 `TOTAL*0.82` 相对总内存的新版）；**A/B 当时仍是旧版 `40d6cfe4...`（`-ge 102400` 绝对 100G）且首行带 UTF-8 BOM** ⇒ 已按同一闭环推 A/B（备份 → `install -m 755` → 核新 md5 + **`FIRST3=23212f` 证明 BOM 已消除** → 回归 `timeout 20 wait-gtt-release` rc=0）。⇒ 门禁 `gates` 现按 [`rpc_check.py`](../rpc_check.py) 的 `STATION_BINS`（**9 件**，2026-09-29 补 `rpc-serve-instance`）**逐站比对仓库副本 md5，不一致即 FAIL**（复用健康探针、零额外连接；期望值运行期取仓库副本 ⇒ 不立第二定义点）。**改这些件时必须走「改仓库 → 核对 → 部署三站」**；只改仓库或只推一站都会被门禁当场点名。

## 空闲 TTL 自动卸载（2026-09-15, P2-5，**默认关**）

**件**：`cluster-ttl`（检查器，本目录）+ `ttl.env`（配置模板 → `/etc/llama-instances/ttl.env`）
+ `../cluster-ttl.service` / `../cluster-ttl.timer`（60s oneshot）。**装即 disabled**，显式
`cluster.py ttl enable` 才生效。

**行为**：引擎空闲 ≥ `TTL_IDLE_SECONDS`（默认 1800s）即执行 `infer-unload`（会一并停掉全部 RPC worker）。

**空闲判据**（为什么不能更省事）：llama.cpp `/metrics` 全是累计计数器，**没有**"最后请求时间"，
故取差分 —— `Δtok>0` 活跃、`Δtok=0` 且在途请求为 0 才计空闲；`pid` 变化或计数器下降 ⇒ 时钟重新起算。
`/metrics` 不可用或计数器缺失 ⇒ **不动作**（不拿别的信号冒名顶替）。`requests_processing>0` 或
`/slots` 有 busy 槽 ⇒ 判活跃，**绝不打断在途请求**。

**三层闸门**：`TTL_ENABLED=0`（默认，只演练）→ `TTL_DRY_RUN=1`（只演练）→ `cluster.py ttl check --go`（真卸）。

**证据**：判定行（pid/在途/Δtok/idle/阈值）进 journald；结论写
`/var/lib/cluster-ttl/state.json` 的 `last_action`（谁在何时被卸、依据）。

**实测**（B 站 gpt-oss-20b @ llama-single）：关时到期只演练不卸 ✓；在途请求判定
`在途=1 busy槽=1 Δtok=78.0 → 活跃` 未卸 ✓；真开后由 timer **62s** 自动卸载
（`idle 60s ≥ 3s`，GTT 12.5G → 0.3G）✓。细节见 `docs/2026-09-15_统一管理入口_深入分析与优化方案_v2.md` §A.6 P2-5。

> **StrixFold 1214 pair 不参与 TTL（文档约束，ADR-0019 D5/B-4，2026-12-16）**：`cluster-ttl` 只认
> `llama-server`/`flash_serve`，**不识别** `tensorfold-native`/`tf-dsv41-lanes`；pair-aware TTL **未实现**，
> 三站默认 `TTL_ENABLED=0` 且 `cluster-ttl.timer` 为 `disabled`。`cluster.py ttl status` / Web 仅**只读**
> 显示 pair 角色（`StrixFold rank0/rank1`，`人工管理`）。**开启任何站（尤其 A/B pair 节点）的 TTL 前，
> 必须先实现 pair-aware TTL 并另裁（修订 ADR-0019 D5）**；不得把「无引擎」误读为 pair 已被 TTL 管理。

## 双机 RPC 回退修复记录（2026-09-15）

**现象**：`--backend llama-rpc`"加载看起来成功"，实际是 master 单机在跑（命令行无 `--rpc`），`/health` 照样通过。
三个真因（缺一即可复现，详见 `docs/2026-09-15_统一管理入口_深入分析与优化方案_v2.md` §A.6 P2-4）：

1. **身份错**：infer-load 经 `sudo` 跑 ⇒ 以 root 执行 ssh，而 root 无节点密钥（`Host key verification failed.`）；
   `set -uo pipefail` 无 `-e` 把失败吞掉 → 节点从没起 → 回退单机。修：`sudo -u <服务用户> rpc-nodes --start <alias>`，
   拿不到节点 **exit 7**（拒静默回退）。
2. **没等端口**：`RPC_TARGET=auto` 展开是单次探测无重试 → 改用自带 `wait_port`(15×2s) 的 `rpc-nodes --start`。
3. **单元重新读 conf**：单机路径走 systemd 单元，单元里 wrapper 会**重新 source conf** → 清 infer-load 自己 shell 的
   `RPC_TARGET` 对单元无效（"名义单机、实际双机"）。修：**运行时覆盖层** `/run/llama-instances/<alias>.env`
   （tmpfs，重启自清）—— infer-load 在显式指定 `--backend` 时写入，wrapper 在 `source "$CONF"` **之后**再 source；
   未显式指定后端则删除该文件，回归 conf 语义。

**顺带**：`infer-unload` 原先只停 A 站 rpc-server（硬编码），C 站成为 worker 后每轮双机加载都在 C 留常驻
`rpc-server`（门禁 engine 项黄灯）。现改为「本站就地停 + master 侧按 `nodes.env` 停全部远端 worker」。

**验证**：wrapper 级 4/4；端到端 `flow paths gpt-oss-120b-fable-5-distilled --go` → 单机 `rpc=否 tg=36.7` /
双机 `rpc=是(A+C) tg=27.1`，PASS；unload 后 A/C worker 均 0；门禁 11 绿 / 1 黄 / 0 红。

## unsloth 改造记录（2026-09-04）

- **默认后端 unsloth**：infer-load 默认 `unsloth studio run`（KV q8_0，**引擎 = studio 自带 `~/.unsloth/llama.cpp/llama-server`（HIP/ROCm，`--device ROCm0`）**，端口按 conf 若占用自动+1 并日志标注实际端口），健康检查解析 API Key 后带认证 `/v1/models`。
  > 2026-09-17 订正：原文写"引擎=LLAMA_SERVER_PATH"**与实测不符**（该变量的缺省值指向 9/8 已清除的 `~/llama.cpp-vulkan-b10715`）；其注入已于本日移除。详见 [TRACKER §2.6](../../spec/upstream-tracker/TRACKER.md)。
- **回退**：`--backend llama-single|llama-rpc|vllm` 走原 systemd llama-server 路径。
- **infer-unload**：补充 `pkill -9 -f "[u]nsloth studio run"` 清理 unsloth 实例。
- **infer-list**：建议后端列默认 unsloth（embedding=llama-emb / AWQ=vllm 除外）。
- **实测**：A/B 两站 infer-load gpt-oss-120b → READY :8080（unsloth, KV q8_0, CTX 按 conf），chat 2+2=4；infer-unload 停实例 + GTT 回收。
- **备份**：站侧 `*.bak-unsloth-20260904`（两站）。

## F2 修复记录（2026-09-02）

- **现象**: 双端点模式下 B 站 load/unload 固定空等 \~18min（A 站常驻 gpt-oss GTT 135G 永不 <2G，90 次×\~12s SSH 轮询走满才 WARN 放行）

- **修复**: infer-load 按 `RPC_TARGET` 判空跳过；infer-unload 按 "A 站 rpc-server 是否本就运行" 判定跳过（RPC 模式行为不变）

- **实测**: nemotron 换载 20min → 2.7min；双站 unload 32s

- **备份**: 站侧 `*.bak-f2fix` ×2/站

