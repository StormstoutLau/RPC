# ADR-0018: StrixFold 引擎引入与 DeepSeek-V4.1-Flash-1214 纳入统一管理（分阶段 A/B）

---

id: ADR-0018
type: adr
version: 1.3
status: accepted
date: 2026-12-16
updated: 2026-12-16
depends: [ADR-0004]
upstream: [ADR-0004]

---

> **Feature**: 引入 **StrixFold** 引擎（`Shoestring-dev/StrixFold`，TensorFold 的 Strix Halo HIP 分支）服务 **DeepSeek-V4.1-Flash-1214**（nixlab EXL3 2.9 bpw + Engram + 视觉塔，A+B 双机 TP2），并按 **ADR-0004 唯一管理面** 纳入 `ops/cluster.py`（+ `cluster_web.py`）统一管理；同时把 conf / 部署 / 权重从用户家目录迁到 `/etc/strixfold` + `/opt/strixfold` + `/data/models/tf-port`。按用户 2026-12-16 裁定分 **A / B 两阶段**：当前只实施 **阶段 A（统一管理面：起停 / 状态 / 门禁）**；**阶段 B（含 A/B/C agent provider 调用 1214）** 待深入调研后另裁。
> **创建日期**: 2026-12-16 ｜ **决策者**: Scott (鹏) + agent
> **状态**: accepted（**阶段 A 已实施并全项验收 PASS（A-0…A-8 闭环）**；阶段 B 待深入调研；v1.1 已过异构独立复核）
> **适用**: StrixFold / 1214 的引入边界、管理入口、路径真值、门禁与互斥；**不**为其它引擎（halogen / llama-rpc / ds4 / vllm）或 1017 资产做任何变更背书
> **证据等级约定**: E1 = 本会话实测/读码；E2 = 前会话实测留档；E3 = 外部文档；E4 = 推断

---

## 元数据

| 字段 | 值 |
|---|---|
| 编号 | ADR-0018 |
| 日期 | 2026-12-16 |
| 状态 | accepted（阶段 A 立项，待实施逐项验收；阶段 B 待调研） |
| 决策者 | Scott (鹏) + agent |
| 相关文档 | [统一纳管调研与方案](../docs/research/2026-12-16_StrixFold-1214统一纳管调研与方案.md) · [StrixFold 部署可行性调研与方案](../docs/research/2026-12-11_StrixFold本集群部署可行性调研与方案.md) · [ADR-0004](ADR-0004-统一管理入口为唯一管理面.md)（唯一管理面）· [ADR-0014](ADR-0014-halogen引擎引入与容器写动作扩权.md)（引擎纳管先例）· [`inventory/models.yaml`](../inventory/models.yaml) · [`inventory/ports.yaml`](../inventory/ports.yaml) · [`ops/cluster_const.py`](../ops/cluster_const.py) |
| 取代 | 无（新增）；**不**取代 ADR-0010（ds4）/ ADR-0014（halogen） |

**证据等级约定**: E1 = 本会话实测/读码；E2 = 前会话实测留档；E3 = 外部文档；E4 = 推断。

---

## 范围声明（先于一切）

**本决策只约束 StrixFold（DeepSeek-V4.1-Flash-1214）的引入、纳管边界与路径/管理面迁移，不改变：**

- 既有引擎与模型（unsloth / llama-rpc / llama-single / vllm / ds4 / halogen / GLM / Qwen 等）的路由、端口、配方与门禁口径；
- DeepSeek-V4.1-Flash-**1017** 的退役状态与旧资产（不恢复、不迁移 1017）；
- agent provider 配置/路由（阶段 A 明确不接入 A/B/C agent provider；阶段 B 另立调研与裁定）；
- `ADR-0004` 的唯一管理面原则与「不新增并列脚本」纪律；
- `ADR-0014` / `ADR-0010` 已裁定的容器/ds4 边界。

**阶段划分边界**：本 ADR 的「决策」仅对 **阶段 A** 具实施授权；**阶段 B**（agent provider 接入、观测深化、GPU 锁统一等）只登记调研范围，不构成本 ADR 的实施承诺。

---

## 背景（Context）

### 触发实例（E1/E2）

1. **1214 已在 A+B 双机跑通并完成性能/稳定性回归（E2，留档于调研文档 §5.4.9）**：PR #101 树 `a58d64d96274`（引擎代码不变），换 nixlab EXL3 2.9 bpw 1214（`307f7d7c`）+ Engram `1589ebaa` + 重训视觉塔；`1M/S4` 下 code 78.21 / prose 42.77 / prefill 1,257.6 tok/s（对照 1017 双缆 code +15~17%）；262k/524k/1M 预填充 1,359.0 / 1,260.7 / 1,115.8 tok/s；4 路并发 66.6；900 s soak 657 请求 / 0 错误 / 73.8 tok/s；视觉 smoke 正确。
2. **但它完全运行在统一管理之外（E1，2026-12-16 读码 + 门禁实测）**：
   - 入口：只有 B 站手工 `~/tfp/deploy/current/tools/dsv41-hip/first_light.sh` + `~/tfp/run/conf/pair-1214.conf`；`ops/cluster.py` 无 `strixfold` 后端/编排；
   - 运行实体：A 站 `tensorfold-native`（comm 截断 `tensorfold-nati`）听 `127.0.0.1:18080`，B 站 `tf-dsv41-lanes`；两站各持 `/var/tmp/halo-gpu.lock`；
   - **门禁被染红/变黄**：运行态实跑 `py -3 ops/rpc_check.py --only aliases,ports,engine,stations` ⇒ `stations` 报 **`A 站 TCP :18080 有监听但分配表未登记`**（`ports.yaml` 的 18080 `scope` 只有 `[B, C]`）；`engine` 报 **A 站「端口在听但站上无 llama 系进程」WARN**、占用者 `18080:other`（另有 C 站既存 digest 漂移 FAIL，非 1214 引起）；
   - **互斥缺失**：`infer-unload` 的 kill 白名单只含 llama/unsloth/vllm/ds4/rpc-server，**停不掉 `tensorfold-native`/`tf-dsv41-lanes`**；`cluster.py unload` 无法停止 1214；`cluster.py load` 也不会先回收 1214，只能撞 114 GiB GTT 驻留后靠内存兜底失败；
   - **不可见**：`cluster.py status` 只探 8080（A 站运行中仍可能显示 `STOPPED`）；Web `/api/models` 只合并 GGUF 扫描与 `CONTAINER_MODELS`，看不到 1214、也不能点加载；
   - **真值/资产私有**：conf/部署/权重在 `~/tfp` 与 `~/models/tf-port`；`inventory/models.yaml` 无条目；无 deploy commit / bundle sha / conf sha 的 pin 门禁。

### 根因（结构性缺口）

不是「忘记登记一个模型」，而是 **StrixFold 是第三个非 llama.cpp / 非 docker 的推理后端形态**（双机 TP2、两站对等进程、控制站与 API 站分离），既有统一管理只覆盖：① llama.cpp/unsloth/vllm（`infer-load` + `/etc/llama-instances` + GGUF 模型库）、② llama-rpc（head+worker）、③ ds4 PP（`DS4_PP_MODELS` + `infer-load`）、④ halogen 容器（`CONTAINER_MODELS` + `docker run`）。StrixFold 的启动器、路径、资产布局、进程名、端口归属都不在上述真值/门禁/探测面内 ⇒ 必须显式新增一类「配方 + 编排 + 真值/门禁」，否则只能继续靠手工入口与文档约束（本仓库已验证会漂移）。

---

## 决策（Decision）

### D1. 引入 StrixFold 并以别名 `deepseek-v4-flash-1214` / 后端 `strixfold` 纳入唯一管理面
- 别名固定 **`deepseek-v4-flash-1214`**（延续已退役 `deepseek-v4-flash-0731` 的命名族）；后端名固定 **`strixfold`**（`BACKENDS` 新增，仅用于该模型；不改变其它后端）。
- 形态为 **A+B 双机 TP2 pair**：A 站 = rank0（提供 `127.0.0.1:18080` OpenAI/Anthropic 兼容 API），B 站 = rank1 + 控制站（`first_light.sh` 在 B 运行并 ssh 到 A）。无法在单站/单机运行，不提供单站回退路径。
- 在 [`ops/cluster_const.py`](../ops/cluster_const.py) 新增 **`STRIXFOLD_MODELS`** 配方（与 `CONTAINER_MODELS` / `DS4_PP_MODELS` 同构），登记：别名、backend、pair 节点、控制站、conf 路径、工具路径、deploy commit pin、bundle 路径与 sha256、Engram/视觉路径、端口/健康 URL/model id、超时等；作为阶段 A 的单一真值来源。
- 一切管理动作（加载/卸载/状态/门禁）只经 `ops/cluster.py`（+ 同源的 `cluster_web.py`）；**不新增并列入口/独立脚本**，不新增 `cluster.py strixfold` 子命令，复用既有 `load`/`unload`/`status`/Web 路径（承 ADR-0004 D1/D3）。

### D2. 路径真值迁移：`/etc/strixfold` + `/opt/strixfold` + `/data/models/tf-port`
按用户 2026-12-16 裁定，把运行必需件迁出用户家目录并形成稳定真值：

| 对象 | 目标路径 | 说明 |
|---|---|---|
| conf | `/etc/strixfold/pair-1214.conf` | 两站同 sha256；由现行 `pair-1214.conf` 仅改路径键得到 |
| 部署 | `/opt/strixfold/deploy/<commit>/` + `current` 软链 | 工具入口 `/opt/strixfold/deploy/current/tools/dsv41-hip/first_light.sh` |
| 权重/输入 | `/data/models/tf-port/{inputs-tp2-nixlab1214-307f7d7c, ds1214-1589ebaa, vision-nixlab1214-307f7d7c, nixlab-1214-2.9bpw-307f7d7c}` | verify 报告 `inputs-….verify-rank*.json` 随 BUNDLE 前缀一起迁移 |
| 运行目录 | `/var/lib/strixfold/serve` | 新 `RUN_ROOT`；旧 `~/tfp/run/serve` 留作历史 |

- 迁移仅允许**同文件系统 rename**（A/B 两站 `/`、`/opt`、`/etc`、`/data` 同设备，已 E1 实测）；**禁止复制兜底**（B 站剩余 512 GiB < 资产约 585 GiB）；回退按原路径 rename 搬回。
- 迁移后运行时**不依赖** `~/tfp`（`src`/`dl`/`bin` 等留档）；旧手工入口只作维护/调试用途，纳管后以 `cluster.py` 为准。

### D3. 阶段 A 授权：统一管理面「起停 / 状态 / 门禁」+ 双向互斥（当前实施）
阶段 A 具体实现范围（详见调研文档 §3）：
1. **生命周期**：`_load_strixfold` 编排（A+B 既有引擎先回收 → B 站执行 `first_light.sh up` → A:18080 `/health` 就绪判据 → 失败自动回收）；`unload`/`unload_on` 增加 pair 停止步骤；`--keep`/`--engine`/`--worker`/`--port` 对 pair 拒绝；不修改 `reclaim_and_unload` 既有 steps 契约。
2. **双向互斥**：加载 1214 前自动回收 A+B 其它引擎/容器；加载其它引擎到 A/B 前默认回收 1214；`--keep` 场景显式拒绝；失败 fail-closed 且输出可解释。
3. **状态/Web**：`probe_station`/`status`/`frames` 与 Web `/api/models`、`/api/status`、加载/卸载入口识别 1214（A:18080 `/health` model=dsv41）。
4. **真值与门禁**：`inventory/models.yaml` 增 1214 条目（无 `route`，pair 无单站路由语义）；`inventory/ports.yaml` 的 18080 `scope` 扩为 `[A, B, C]` 并登记 StrixFold owner；`rpc_stations.py` 增 occupant 类型 `strixfold`（`tensorfold-native`）与进程识别（注意 B 站 rank1 不应被误判为残留）；新增/扩展只读门禁核对两站 conf sha、deploy commit、bundle sha 与关键资产在位（先验红再恢复）。
5. **验收**：按调研文档 §3.3 的 A-0…A-8 **逐项验收**；全部通过才视为阶段 A 完成（当前状态：方案已定、待实施）。

### D4. 阶段 B 不随阶段 A 实施：仅登记范围，需深入调研后另裁
阶段 B 目标含 **A/B/C 的 agent provider 可调用 1214**，以及 `reqlog`/`cluster-ttl`/`estimate`/`versions`/`flow`/`e2e` 适配、GPU 锁统一、告警与故障注入等。风险包括：引擎无鉴权下的跨站暴露面、隧道/代理形态与 ADR-0004「无 daemon」的关系、`/v1/messages`/工具调用/流式兼容性、provider 配置与 `agent-cli` 路由/槽位门、并发/上下文/内容敏感度边界等。**阶段 B 不得在未完成专项调研与验收前顺手开启**。

### D5. 安全与回退边界
- 1214 服务面在阶段 A **硬性保持 loopback `127.0.0.1:18080`**（`ports.yaml expect_bind` 门禁）；不得为跨站 agent 擅自改为 LAN/`0.0.0.0`。
- 迁移与发布必须有可执行回退（同盘 rename 回旧路径 + 旧 conf/入口）；升级 deploy commit/bundle/conf 须更新配方 pin 并重新走基准/验收。
- 上游为单维护者实验件且 PR #101 未合并：以 pin（commit/hash/sha）管理，不自动追 main。

### D6. 纪律
- `ops/` 不新增脚本；执行面复用上游站上运行时（`/opt/strixfold/deploy/current/tools/dsv41-hip/*`）。若未来必须加站上包装器，须登记 `inventory/ops.yaml` 的 `station_runtime` 并说明理由。
- 手工 `first_light.sh` 与 `cluster.py` 不得并发；`cluster_lock` 仍只保护 `cluster.py` 入口（并发保护覆盖面登记为已知边界）。
- 门禁新增/修改遵循本仓「先验红、再恢复、再 PASS」纪律；新增断言 id 必须同步手册门禁清单/计数与 `rpc_registry` 注册。

---

## 考虑的替代方案（Alternatives Considered）

### 替代方案 A: 保持现状，只在文档登记 1214 与手工入口（否决）
- 优点：零改动、零迁移风险；维护窗口最短。
- 缺点：`cluster.py` 无法起停/回收 1214；A:18080 持续把 `stations` 门禁染红、`engine` 报 WARN；`unload` 停不掉 pair 导致与其它引擎争 114 GiB GTT；路径/配置/部署版本无 pin 门禁，手工改坏无人发现。
- 否决理由：违反 ADR-0004 唯一管理面；实验件长期运行必然漂移（本仓多次实证）。

### 替代方案 B: 只把 1214 当「普通 llama 模型」塞进 `infer-load`/`/etc/llama-instances`（否决）
- 优点：表面复用现有 conf/门禁格式，少加一张表。
- 缺点：StrixFold 不是 llama.cpp（双机 TP2、无 GGUF、无 llama-server、控制站与 API 站分离、两站进程不同名、118 GiB 级 GTT、无 `/etc/llama-instances` 语义）；硬塞会让 `infer-load`/`infer-unload`/`stations` 的五套判据（MODEL_PATH GGUF、kill 白名单、端口 8080/18080 规则）全部失真。
- 否决理由：用错误抽象掩盖差异，会制造第二套真值/假绿；应像 `CONTAINER_MODELS` / `DS4_PP_MODELS` 一样显式建 `STRIXFOLD_MODELS` + 专用编排。

### 替代方案 C: 沿用用户家目录 `~/tfp` + `~/models/tf-port`，只做代码纳管（否决）
- 优点：无需停机迁移；少一组目录/权限变更；回退简单（不改路径）。
- 缺点：用户要求已明确迁到 `/etc` + `/opt/strixfold` + `/data/models/tf-port`；家目录内路径与日志/源码/下载混放（B 站 `~/tfp` 4.2G 含 2.8G src、412M dl），运维真值不稳定、易被个人目录清理误伤；且与现有引擎（`/opt/llama.cpp*`、`/etc/llama-instances`、`/data/models/*`）布局不一致。
- 否决理由：用户已裁定迁移；同盘 rename 成本可控且有回退路径，布局统一收益大于一次性窗口成本。

### 替代方案 D: 一次把 A+B 两阶段（含 agent provider 跨站接入）一起完成（否决）
- 优点：一次上线即可让 A/B/C agent 调用 1214，减少一次变更窗口。
- 缺点：阶段 B 涉及跨站网络/鉴权/隧道或网关、provider 配置、`agent-cli` 路由/槽位门、协议兼容（`/v1/messages` 等）与安全边界，未验证项多；与「减少风险、逐个验收」相悖。
- 否决理由：用户裁定分阶段、当前只做 A；阶段 B 风险多需先深入调研。

### 替代方案 E: 为 1214 新增独立 `cluster.py strixfold` 子命令或单独脚本（否决）
- 优点：可自定义更丰富的 portal/参数，不碰 `load/unload` 既有分支。
- 缺点：形成并列入口，用户必须记住第二套命令；违反 ADR-0004「不新增并存入口」；`ops/` 新脚本还会触 `scripts` 断言。
- 否决理由：统一管理面要求纳入既有 `load/unload/status/Web` 语义（同 halogen/ds4 的既有路径）。

---

## 后果（Consequences）

### 正面

- 1214 从管理面外进入 `ADR-0004` 唯一管理面：起停/回收/状态/门禁/WEB 一体化；
- 运行态下 A:18080 未登记 FAIL 与 engine WARN 被消除，门禁恢复可信；
- conf/部署/权重迁到标准位置并带 pin 门禁，升级/配置漂移可见；
- 与 A/B 其它引擎双向互斥，避免 114 GiB GTT 抢占；
- 阶段划分清晰，阶段 B 风险不反噬阶段 A 验收。

### 负面 / 成本

- 迁移需要维护窗口停一次 1214（同盘 rename，预计窗口短但仍需停/起与验收）；
- `cluster.py`/`cluster_web.py`/`rpc_stations.py`/真值表/测试/手册都要同步改动，新增门禁 id 还需同步门禁清单计数；
- 引入第三个非 llama 后端形态的维护面（StrixFold 上游为实验性单维护者项目），后续升级需重跑验收；
- `~/tfp` 历史文件（src/dl/旧日志）保留会造成目录双份历史（有意留档，不是第二运行真值）。

### 中性 / 需后续行动

- 阶段 B 调研（agent provider 接入、TTL/reqlog/estimate/flow/versions、GPU 锁统一）单独立项；
- verify 报告内旧绝对路径字段属表皮漂移，可选重跑 `verify_inputs.sh` 刷新；
- 运行日志轮转/保留、监控告警、故障注入恢复路径在阶段 B 评估。

---

## 验证（Validation）

### 已有实证（E1/E2）

| 依据 | 来源 | 状态 |
|---|---|---|
| 1214 双机可运行、性能/长上下文/并发/soak/视觉回归 | [调研文档 §5.4.9](../docs/research/2026-12-11_StrixFold本集群部署可行性调研与方案.md) | ✅ E2 留档 |
| 1214 运行态使 `stations`/A:18080 报未登记、`engine` 报 WARN（E1 实测） | 本轮 `rpc_check --only aliases,ports,engine,stations` | ✅ E1 |
| 两站 `/`、`/opt`、`/etc`、`/data` 同设备可 rename；剩余空间 A 597 GiB / B 512 GiB；`sudo -n` 可用 | 本轮 `df`/`ls`/`id` 实测 | ✅ E1 |
| `serve_check` 对 verify 报告只校验 status/rank/manifest_sha256；conf 路径键可解析为绝对路径 | 本轮读 `serve_lib.sh` / `pair-1214.conf` | ✅ E1 |
| 统一管理缺口（load/unload/status/web 不认识 tensorfold） | 本轮读 `cluster_const.py`/`cluster_runtime.py`/`cluster_ssh.py`/`cluster_web.py`/`infer-unload` | ✅ E1 |

### 阶段 A 实施回写（2026-12-16，详见调研文档 §10）

- **A-0** PASS：ADR-0018/models.yaml/ports.yaml/model-families 真值就绪；`aliases,ports,inventory,model-families` PASS。
- **A-1** PASS：两站同盘迁移完成（`/etc/strixfold/pair-1214.conf` sha `7c20ad648206…`、`/opt/strixfold/deploy/current` commit `a58d64d9…`、`/data/models/tf-port`、`/var/lib/strixfold`）；`serve-rank0/1.sh check` rc=0；`strixfold` 门禁迁移前先验红→迁移后 PASS。
- **A-2/A-3** PASS：`cluster.py load deepseek-v4-flash-1214` 多次成功（loaded_s 38.9/43.7/42.3 s，`/health` model=dsv41 context_length=1046510）；`unload --alias` 停 pair、进程/监听/锁释放、重复 unload 幂等 rc=0；`unload --station B` 停掉 B 站 qwen4 容器并 `containers=OK; infer-unload=OK`。
- **A-4** PASS（双向实跑）：① `--keep` 另一引擎实测 exit 3 且 pair 保持运行；② pair 运行中 `load qwen4-35b-a3b-b` 自动先停 pair 再加载容器成功；③ 反向：B 站 qwen4 容器运行时 `load deepseek-v4-flash-1214` 回收 A/B（容器消失）并拉起 pair。
- **A-5** PASS（数据/函数级，未起浏览器点击）：`cluster.py status`/`frames` 识别 A/B 的 StrixFold；Web `_collect_models` A/B 含 pair 且 `loaded=True`；`_build_page` 后端下拉无 strixfold 泄漏；卡片「双机配方」。
- **A-6** PASS：`strixfold` PASS；运行态 `engine` A:18080 占用者=strixfold、进程数 1、无 1214 WARN；`stations` 无 A:18080 未登记；剩余 FAIL 为既有 C 站 digest 与 B 站既有未登记端口（非 1214）。
- **A-7** PASS：加载 BENCH code 78.98 / prose 42.79 / prefill 1261.7；4 路 conc 66.42/66.90；longbench 15,517→1412.5、124,073→1410.8（基线 1406.6）；A MemAvailable 14.14→13.79 GB、GTT 114.32→114.33 GB；B MemAvailable 15.55 GB、GTT 113.28 GB；未重跑 900 s soak。
- **A-8** PASS：回退演练实跑（停 pair → deploy/weights 搬回旧路径 → 旧 conf/first_light 启动 run `20261216T054621Z` 健康/bench 正常 → 旧 down 停服 → 重新迁回新路径恢复权限 → 最终 `cluster.py load` run `20261216T055013Z`）；文档/手册/索引/门禁更新；服务保持运行。
- **实施偏差已在调研文档 §10 登记**：补充迁移 `WRAP0/WRAP1=hip-env.sh` 与 `PROMPT_DISK_DIR`；`chown root` 后必须 `chmod -R a+rX`（ds-kit 原 0600 导致 AccessDenied）；deploy_commit pin 用完整 40 位；既有 `infer-unload` B 站等 C worker 超时约 2 min（非 1214 引入）；修复测试暴露的 `cmd_load` 参数矛盾校验晚于守卫的顺序 bug（避免守卫先停在线服务）。

### 失效条件（何时重审本 ADR）

- StrixFold 上游升级/PR #101 变更导致 deploy commit、bundle hash、conf 键或启动器语义变化，必须重评并重走 A-1/A-7；
- 统一管理需要修改 1214 API 暴露面（如阶段 B 跨站 agent 接入、改 bind/加网关/加鉴权）⇒ 必须另立决策/增补本 ADR；
- 1214 资源占用导致与其它引擎无法共存（OOM/地板突破）或门禁长期噪声 ⇒ 重审互斥/路径/是否保留；
- 若上游出现新的官方多机方案替代 StrixFold，或 1214 路线被放弃 ⇒ 重新评估引入必要性。

---

## 未实测登记（不静默）

1. 阶段 A 已实施并全项实机验收（A-0…A-8 闭环；无已知 PARTIAL 项；阶段 B 未开始）。
2. 迁移后 `verify_inputs.sh` 报告内的旧绝对路径字段是否被未来版本 `serve_check` 使用（当前不校验，E1）。
3. `first_light.sh` 经 paramiko 非交互 `ssh_stream` 执行与手工 ssh 的行为一致性（含 `BENCH=1`、quiet hook 缺席）。
4. B 站 rank1 进程（`tf-dsv41-lanes`）是否/如何纳入 `engine` 门禁而不产生「无端口有进程」WARN。
5. `nixlab-1214-2.9bpw-307f7d7c` 原始 pack（197G×2）的长期保留/归档策略。
6. 阶段 B 全部内容（agent provider 接入、TTL/reqlog/estimate/versions/flow、GPU 锁、告警/故障注入）均未调研定案。
7. **TP 链路端口瞬态监听**（复核补充）：conf 的 `TP_PORT=29620`（+ 数据口 29636）按设计 rank0 监听、rank1 连接，但 E1 实测**稳态无 LISTEN**（建链后消失）；`ENGINE_PORTS` 不含 29620 ⇒ 稳态门禁无感。握手窗口期跑 `stations` 可能瞬时报未登记（29620 < `EPHEMERAL_MIN=32768`）——阶段 A 实施时在握手期实测一次监听面，再定是否以 unmanaged 段位兜底登记（详见调研文档 §9.2-4）。

---

## 修订历史

| 版本 | 日期 | 变更 |
|---|---|---|
| 1.0 | 2026-12-16 | 首版：立项引入 StrixFold / 1214，裁定阶段 A（统一管理面+路径迁移+门禁互斥）与阶段 B 调研边界；替代方案 A–E；验收门与失效条件 |
| 1.1 | 2026-12-16 | **异构独立复核（GLM 交叉审查）**：调研文档 10 项事实断言 E1 复核全部通过、0 处事实更正；补充实施盲区 4 条（Web `web_backends` 排除泄漏 / `inventory` 声明源不覆盖嵌套配方 / 手册端点表即时对账顺序 / TP 端口瞬态监听）+ 既有手册漂移提示；未实测登记补第 7 条（29620/29636 握手期瞬态监听） |
| 1.2 | 2026-12-16 | **阶段 A 实施与验收回写**：路径迁移完成 + 代码/真值/门禁落地；A-0/1/2/3/5/6/7 PASS，A-4/A-8 PARTIAL 如实登记；补记实施偏差（hip-env/PROMPT_DISK_DIR、chmod a+rX、完整 deploy commit pin、infer-unload B 站 2min 既有超时） |
| 1.3 | 2026-12-16 | **阶段 A 剩余项闭环**：A-4 双向实跑、A-3 `--station B`、A-8 回退演练实跑全部 PASS；修复 `cmd_load` 参数矛盾校验晚于守卫的顺序 bug；最终服务 run `20261216T055013Z` 运行中 |
| 1.4 | 2026-12-16 | **B-3 配套注记（ADR-0019 D6）**：`PEAK_GIB` 101→108（空载实测后定值），两站 conf sha 由 `7c20ad64…` 更新为 `a176184c…` 并同步 `STRIXFOLD_MODELS.conf_sha256`；A-1 原证据为当时快照（不改写历史）；deploy/bundle pin 不变 |
