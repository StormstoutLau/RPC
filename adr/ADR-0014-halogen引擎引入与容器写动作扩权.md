# ADR-0014: halogen 引擎引入（A 站 · 测试性）+ 容器管理扩权（只读 → 写动作）

---------------------------------------------------------------------

id: ADR-0014
type: adr
version: 2.7
status: accepted
date: 2026-10-10
updated: 2026-12-15
depends: [ADR-0004, ADR-0012]
upstream: [ADR-0004]

---------------------------------------------------------------------

> **Feature**: ① **立项引入**第三方 OCI 推理引擎 **halogen**（`ghcr.io/peonist-ai/halogen-flash-server`，
> 用于给 **Qwen3.8-Flash-Next** 做本地加速，**三站 · 测试性** —— A 站首发，B/C 于 v2.1 复用落地）；
> ② 把 `ADR-0012` 的容器管理能力**从「只读」扩到「写动作」**（`pull` / `up` / `down`）——
> 仍走**唯一管理面** `ops/cluster.py`，**默认 `--plan`、`--go` 才动手**，**不新增并列脚本**。
> **创建日期**: 2026-10-10 ｜ **修订**: 2026-10-22（**v2.0**：A 站真部署落地 + D7/D8 新增；**v2.1**：B/C 复用落地真部署 + D7 前置解 + ports.yaml scope 同步；**v2.2**：digest pin 实施 + 未实测登记 #2/#6/#7/#9 闭环 + 镜像升 0.18.13）
> **状态**: accepted（**立项 + A/B/C 三站真部署已落地**；`containers` 子命令见 §验证 · V6/V6.1 见 §验证）
> **适用**: 三站 halogen 测试性部署的准入、端口真值、安全边界；`cluster.py containers` 写动作的授权边界
> ★ 本 ADR **不**改变宿主 `dockerd` / `containerd` 的系统服务归属，**不**为 halogen 的**生产可靠性**背书。

---------------------------------------------------------------------

## 元数据

| 字段   | 值 |
| ---- | ---- |
| 编号   | ADR-0014 |
| 日期   | 2026-10-10 |
| 状态   | accepted |
| 决策者 | Scott (鹏) |
| 相关文档 | [ADR-0004](ADR-0004-统一管理入口为唯一管理面.md)（唯一管理面）· [ADR-0012](ADR-0012-A站容器栈纳管.md)（A 站容器栈纳管 · **D5 明文排除推理栈背书**）· [Qwen3.8 系列本地推理加速调研](../docs/research/2026-10-01_Qwen3.8系列本地推理加速调研.md)（§5 三闸 / §7 站选择 / §8.1 P1–P3 / §9 未核清单）· [`inventory/ports.yaml`](../inventory/ports.yaml) · [`ops/station-bin/load-gate`](../ops/station-bin/load-gate) |
| 取代   | 无（新增）；对 `ADR-0012` **D2 的增量**（只读 → 只读 + 写动作），**不取代** `ADR-0012` |

**证据等级约定**: E1=本会话实测；E2=前会话实测留档；E3=外部文档；E4=推断。

---

## 背景（Context）

1. **需求**：为 **Qwen3.8-Flash-Next**（站上已有 BYO GGUF，三站齐备，`UD-IQ4_XS` 三片 ≈ 93.7 GB）
   寻求**本地推理加速**。第三方 OCI 引擎 **halogen** 提供了一条**非 llama.cpp** 的路径：
   镜像 `ghcr.io/peonist-ai/halogen-flash-server`（**v0.17.4**；**镜像体积未公开**，E3 上游），
   容器内服务端口 **8730**、对外发布端口 **8731**；BYO GGUF 额外只需 draft head
   **`qwen38-flash-next-mtp.hgn`（1.42 GiB）** + tokenizer（E3 上游）。引擎**单硅片写死、无 RPC / 无多机**。
2. **★ 不能搭 `ADR-0012` 的车（E1，本仓读档）**：`ADR-0012` **D5 明文排除**
   ——「本 ADR **不**为任何推理栈（vLLM / kyuz0 / ds4）背书 …… **不**新增任何镜像、**不**改变引擎拓扑」。
   ⇒ halogen 的引入**必须另立 ADR**（本条），且**不得**被读成 `ADR-0012` 的延伸。
   （调研文档 §8 与 §11 两处均已写明此边界，本条与之一致、**不造第二份裁定**。）
3. **★ 站选择 = A 站（E1，本会话 2026-10-10T19:29 实测）**：
   - **A 站是唯一容器栈就绪站**：`systemctl is-active docker` = `active`、有 `/usr/bin/dockerd`、
     docker 组齐、**`video` / `render` 组齐**（halogen 的 `--group-add` 前置）；
   - **B / C 站无 `dockerd` 二进制、无 `docker.service`**（B 还缺 `video` 组）⇒ 容器路径**只**在 A 站可行；
   - **`8730` / `8731` 三站均 FREE**；`ghcr.io` 三站可达（DNS `20.205.243.164`，HTTP 405 = registry 响应）；
   - A 站 IOMMU = **默认开**（无 `iommu` 内核参数；C 站为 `amd_iommu=off`）。
4. **★ `ADR-0012` 已立项但实现未落地（E1，本仓读档）**：`ADR-0012` **D2** 的首期能力
   `cluster.py containers status` **至今未实现**（其 V3 标「未做」；`DEVELOPMENT-LOG` 亦登记为未做）。
   ⇒ 本 ADR 在引入引擎的同时，**必须**把 `ADR-0012` D2 的只读首期**落地**，
   并把**写动作**（`ADR-0012` D2 预留的「日后若要」）**一并扩权**，否则「经统一入口执行 docker」无对象可用。
5. **风险面（E3，上游 + 常识）**：
   - **供应链**：镜像是**第三方**制品，且**体积未公开** ⇒ 拉取前**无法**预估占盘；
     digest **未钉死**；
   - **★ 引擎协议无鉴权**：上游配置表逐字 *"The engine protocol has no authentication; keep it unpublished."*
     ⇒ 宿主发布端口**必须**绑 **loopback**（`-p 127.0.0.1:8731:8731`），**不得** `0.0.0.0`；
   - 该引擎**与既有 llama.cpp / unsloth studio 栈并列**，属**另起拓扑**（非替换）。

---

## 决策（Decision）

### D1. **引入** halogen 引擎（立项）—— 单站 · A 站 · 测试性
在 **A 站**引入 `ghcr.io/peonist-ai/halogen-flash-server`（**v0.17.4**）作为**测试性**推理引擎，
用途 = 给 **Qwen3.8-Flash-Next** 做本地加速。形态：
- **BYO GGUF**：复用站上既有 `UD-IQ4_XS` 权重；额外只需 draft head `qwen38-flash-next-mtp.hgn`（1.42 GiB）+ tokenizer；
- **单硅片写死**：**无 RPC / 无多机** ⇒ 与既有 RPC 双机编排**无关**，**不**并入 `BACKENDS`；
- **测试性 ≠ 常驻**：**不**替代、**不**改动既有常驻引擎与拓扑；验证结束即按 `down` 回收。

### D2. 容器管理能力**从「只读」扩到「写动作」**（对 `ADR-0012` D2 的增量）
- 统一入口 `ops/cluster.py` **新增 `containers` 子命令**（`ADR-0004` D2：新管理能力 = 加子命令，**不新增并列脚本**）：
  - **`status`**（**只读**，落地 `ADR-0012` D2）：三站 `docker ps -a` / `docker images` / `docker compose ls` + 端口对账；
    **恒 `exit 0`** 且**必须显式报「无容器」**（`ADR-0012` D2 判据），**不得**打印空；
  - **`pull` / `up` / `down`**（**写动作**，`ADR-0012` D2 预留的「日后若要」）：
    ★ **默认 `--plan`（只打印将下发的命令，不连站执行）**，**`--go` 才动手**（与 `models` / `flow` / `egress borrow` 既有约定一致）。
  - **`install`**（**写动作**，★ **2026-10-11 v2.0 增量**，见 D8(a)）：给站上补 **dockerd / docker.service**
    （B/C 实测「**有 CLI、无 daemon**」）；**幂等**（已有 dockerd 且 `docker` active ⇒ 跳过），
    **默认 `--plan`、`--go` 才动手**；与 A 站配置对齐（apt 源 + systemd unit + ssh 用户进 `docker` 组 + `daemon.json` 镜像源）。
- **复用** `cluster_ssh.ssh_run`（唯一建连入口）；写动作**须**以 `strict=True` 取远端退出码，
  **不**把「没抛异常」当成功（`ssh_run` 默认语义）。
- **零新入口、零新脚本**：不写一次性 `ssh + docker` 脚本（`ADR-0004` D2 正是要拦该形态）。

### D3. 端口真值收敛 —— `8730` / `8731` 一律进 `inventory/ports.yaml`
- **`8731`**（**宿主对外发布**）：`scope: [A]` · `bind: 127.0.0.1` · `mode: on_demand` ·
  `owner: "docker (halogen-flash-server)"` · `status: configured_but_stopped`
  ⇒ 未监听**不算故障**（豁免本表「声明在用却没监听」的反向对账）。
- **`8730`**（**容器内**端口）：按 `ADR-0012` D3 口径**同表登记**，说明其**不在宿主监听面**（无 scope 歧义）。
- `containers status` **对账**：把容器**已发布宿主端口**与 `ports.yaml` 比对，未登记即**报出**
  （把 latent 撞车从「下次 `up` 才发现」提前到**登记时可见**）。⚠ 站上占用对账的**权威**仍是 `rpc_check` 的 `ports` 断言，
  本条**不**复刻其站上扫描（**不造第二份真值**）。

### D4. 安全边界（**硬约束**，非建议）
- **必须 loopback 发布**：`publish` 的宿主绑定**只准** `127.0.0.1`（引擎协议无鉴权，见 §背景 5）；
  `containers` 的 `up` 对非 loopback 的 `publish` **报警**。
- **GPU 分组 = 数字 GID（★ 2026-10-11 实测回写，取代原「组名」写法）**：`--group-add 44 --group-add 992`
  （即 `video` / `render` 的 GID）。★ **原写法 `--group-add video --group-add render` 实测 `docker run` rc=125**
  —— `unable to find group render: no matching entries in group file`（**虽 host `/etc/group` 有 `render:x:992`**）
  ⇒ 容器运行时**按名字解析组会失败**，**按数字 GID 才过**。上游 Docker 路径的语义不变（仍是 Docker，非 Podman 的 `keep-groups`）。
- **不改宿主归属**：`dockerd` / `containerd` 的系统服务归属**不属**本 ADR 射程（承 `ADR-0012` D4）。

### D5. 失效条件与回退（默认可撤）
- **失效条件**：镜像拉取失败 / 与站上内核或驱动不兼容 / 冒烟或基准不达标 / 占盘不可接受 —— 任一即 **`down` 回收**。
- **回退**：回到既有 **unsloth studio（8080）** 路径；本 ADR **不动**既有引擎与端口。
- **状态**：本条**不**把 halogen 升格为常驻/default；升级须另裁（承 `ADR-0012` D5 的精神）。

### D6. 供应链与证据边界（**如实标注，不假装已受控**）
- 镜像是**第三方制品**、体积**未公开**、**digest 未钉死** ⇒ 本 ADR 只**立项**，
  **不**审查容器内权限、**不**审计镜像供应链；★ **别把「已纳管」读成「已合规」**（同 `ADR-0012` 后果一节）。
- **不足以支撑生产**：本条批准的是**测试性**验证，**不是**生产采用。

---

### D7. **「Qwen3.8-Flash-Next 默认执行框架 = halogen」**（用户裁定 2026-10-11；★ 本条即 D5 预留的「升级须另裁」）

- **触发（E1，用户原话）**：*"qwen 3.8 flash next 加载推理默认用 halogen 框架执行"*。
- **含义**：`qwen3.8-flash-next` 的**默认后端**由既有 llama.cpp / unsloth studio 路径改为 **halogen**（OpenAI 兼容 API，**三站**各自 `127.0.0.1:8731`）；既有路径**降为非默认 / 回退**。
  ⚠ **2026-12-15 勘误**：该「回退」已随 C 站 GGUF 权重删除而失效（实测无权重可载）—— 现状与证据见 §V6.6 勘误。
- **联动面（须一并改，否则「默认」是空话）**：`ops/cluster.py` 的 `ROUTE` / `BACKENDS`（按站路由 `qwen3.8-flash-next-{a,b,c}`）；`ops/rpc_check.py` 的路由断言；`load-gate` 的容器占用判据；`inventory/models.yaml` 的 `route` 字段。
- **★ 前置已解（E1 2026-10-11）**：D7 要求「默认框架」在**三站**都成立 ⇒ 前提是 B/C **也能跑 halogen**。该前提由 **D8(a) 落地 + B/C 真部署**（见 §V6.1 实证）**已满足**：三站 `containers status` 均 `docker: active` 且各起 `halogen` 容器、`/health` = `ok`、冒烟同档。
  ★ 用户指令为「**D7 文档等 BC 复用配置成功后更新**」⇒ 本节**按 BC 复用成功**回写；**代码层**（`ROUTE`/`BACKENDS`/`rpc_check`/`load-gate`/`models.yaml`）仍**未改**，**待用户确认后**执行（见未实测登记 #8）。
- ★★ **代码层已落地（E1 2026-10-21，用户裁定「halogen 默认引擎主线」）**：
  · `ops/cluster_const.py` 新增 **`CONTAINER_MODELS`**（别名 → 整份 `docker run` 配方，与 `DS4_PP_MODELS` 同构）
    + `BACKENDS` 增 `halogen`；
  · `ops/cluster.py` 新增 **`_load_container_model`**：`load` / `load-on` 在解析出别名后分派
    （缺省 backend 或 `--backend halogen` ⇒ 容器路径；显式 `--backend unsloth` ⇒ **保留回退路径**），
    命令仍由既有 `containers_plan("up", …)` 生成（计划与执行同源）；
  · `unload` / `unload-on` 改为 **先 `docker rm -f` 再 `infer-unload`** —— 否则 `infer-unload` 的
    `wait_gtt` 会因容器仍持 ~90 GB GTT 白等满 180 s；
  · `rpc_check` 占用者白名单增 **`docker-publish`**（宿主监听者是 `docker-proxy`，非引擎进程；
    同时把 `flash_serve` 纳入 `engine` 断言的进程判据，避免「有端口无 llama 进程」误报），
    占用者探测改 `sudo -n ss -ltnp`（root 进程对普通用户不可见 ⇒ 旧实现恒 `unknown`）；
  · **镜像升 0.18.11**（0.18.1 起 `/v1/messages` 才钳制超 `max_tokens_cap` 的请求）。
  · **B 站实证**：`/health` = ok / `context=262144` / `kv_pool_positions=524288`（无 `LOWERING THE POOL`）/
    `model=halogen-qwen3.8-flash-next`；chat 与 messages 200；`max_tokens=100000` 的 messages 请求 → **200**（钳制生效）；
    回退 `--backend unsloth` 可用；配套的 **`STUDIO_FLAGS`** 已落（B 站 conf → 回退 cmdline 实测
    `--parallel 1 -b 4096 -ub 1024 --cache-reuse 256`；禁 `-c/-fa`，命中即 `exit 1`）。
  · A/C 两站按同一配方复验（见「未实测登记」处置状态）。
- ⚠ 与 **D1「测试性 ≠ 常驻」** 的关系：D7 是**升格**，D1 是**引入形态**。D7 生效后，三站 halogen 从「测试性」变为「Qwen3.8-Flash-Next 的默认执行框架」。

### D8. **B/C 两站复用 A 站配方 —— ★ 已落地并真部署（E1 2026-10-11）**

- **用户要求**：*"B C 两站复用 A 站配置结果"*。
- **★ 实测起点（阻断事实）**：B/C **均有 docker CLI**（B `29.6.0` / C `29.8.2`，`/usr/local/bin/docker`）与 `video`/`render` 组、`/dev/kfd`、`/dev/dri`（GID **992**），但 **无 `dockerd` 二进制、无守护进程、无 `docker.service`**（`systemctl is-active docker` = `inactive`、`is-enabled` = `not-found`；`docker info` 只出 Client 段）⇒ **「有 CLI、无 daemon」**。
- **★ 用户裁定 = (a)**（2026-10-11）：给 B/C 装 `dockerd` / `docker.service`（**不**放开 A 站 loopback、**不**退为「只在 A 站跑」）。
- **★ 落地（E1）**：经统一入口 **`cluster.py containers install --go`**（新增动作，见 **D2** 增量）——
  B/C 由 apt 装 `docker-ce` + `containerd.io`（B：**修 dist-upgrade 改名** `.distUpgrade`→`.list`，源 tuna 镜像；C：源已活，`download.docker.com`）
  + `systemctl enable --now docker` + 把 ssh 用户 `scott-lau` 加进 `docker` 组 + `daemon.json` 对齐 A 站 4 镜像源。
  **结果**：B `dockerd 29.9.0` / C `dockerd 29.8.2`，`systemctl is-active docker` 均 **active**；
  `containers status` 三站 **docker: active**（A 站幂等自跳过 ⇒ 未改动）。
  ★ **另修**：B 站 docker CLI `currentContext=desktop-linux`（指向未启的 Docker Desktop socket ⇒ `docker` 全废）
  ⇒ `install` 脚本首尾均 `docker context use default` 对齐 A/C。
- **★ 真部署（E1，完成）**：B/C 经 `cluster.py containers up --go`（**照抄 A 站配方**：数字 GID 44/992 + `--ipc=host`
  + `--ulimit memlock=-1:-1` + `-v <UD-IQ4_XS>:/models`（rw）+ `HALOGEN_CHECKPOINT`/`HALOGEN_DOWNLOAD`/`HF_ENDPOINT`/`HF_HUB_DISABLE_XET`
  + `-p 127.0.0.1:8731:8731`）各起 `halogen` 容器 ⇒ `/health` = `ok`、冒烟（短 prompt）与 A 站**同档**
  （MTP serial：A `36.29` / B `34.27` / C `34.50` t/s）。实证见 **§V6.1**。
- **备选（未采纳）**：**(b)** 放开 A 站 `8731` 绑定（现 loopback）让 B/C 远程调用 ⇒ **直接撞 D4 硬约束**（引擎协议无鉴权）；
  **(c)** 暂只在 A 站跑。★ 上游事实：该引擎**单硅片写死、无 RPC / 无多机**（承 D1）⇒ 「B/C 复用」**不可能**靠 halogen 自己跨机。
- ⚠ **后续**：`8730` / `8731` 的 `inventory/ports.yaml` **scope 已由 `[A]` → `[A, B, C]`**（B/C 也 loopback 监听 8731，
  否则 `rpc_check --only ports` 反向对账会把 B/C 判为「有监听未登记」）。

---

## 考虑的替代方案（Alternatives Considered）

| # | 方案 | 为何不采纳 |
|---|---|---|
| 甲 | **不引入**，只用既有 llama.cpp / unsloth 栈 | 无法验证 halogen 的加速假设；且既有 `O-121` 裁「当前不引入第三方容器」针对的是**当时的候选**，本条的触发是**用户 2026-10-10 明示要测 halogen** ⇒ 需**重裁**而非沿用 |
| 乙 | **搭 `ADR-0012` 的车**（把它当作推理栈纳管的延伸） | `ADR-0012` **D5 明文排除**「不为任何推理栈背书 / 不新增镜像」⇒ 搭车 = **直接违反**该 ADR；且会造成「**同一栈两处裁定**」 |
| 丙 | 在 **B / C 站**部署（算力或负载更优） | **E1 实测**：B / C **无 `dockerd` 二进制、无 `docker.service`**（B 还缺 `video` 组）⇒ 容器路径**当场不可行** |
| 丁 | 写**一次性 `ssh + docker` 脚本**部署 | 正是 `ADR-0004` D2 与 `ADR-0012` D2 要拦的形态（**动作在入口之外发生**）；且新增 `ops/` 脚本会被 `scripts` 断言拦 |
| 戊 | 用 **Podman** 或**裸进程**方式运行 | 上游 Docker 支持路径明确（`--group-add`）；站上**只有 Docker**（Podman 的 `keep-groups` 需另装）⇒ 多引入一个运行时，收益不明 |
| 己 | 只做 `status`、**暂不做写动作**，部署时手敲 `docker` | 会把「真部署」逼回一次性 ssh 命令（= 丁 的变体）；`ADR-0012` D2 已预留写动作「仍是同一入口子命令」⇒ 现在一并落地更省一次返工 |

---

## 后果（Consequences）

**正面**
- halogen 的引入从「**管理面外**」变为「**有 ADR、有入口、有端口真值、有判据**」；
- `ADR-0012` D2 的**只读首期**（V3 长期挂账）**落地**，且写动作**一并**就位 ⇒ 第 4 步部署可**只经统一入口**完成；
- 复用 `cluster_ssh` + 加子命令 ⇒ **零新脚本**（`scripts` 断言不受影响）。

**代价 / 风险**
- `cluster.py` 增 `containers` 子命令 ⇒ 模块 docstring（用法表 + 子命令清单）须**同步**；
  ⚠ 新 `cmd_*` 符号**不**会触发 `facade` 断言 FAIL，只会让「无消费者引用」报数 +1 ⇒ **需人读报数**。
- **测试性部署会占用 A 站磁盘与（若有）GPU 显存** ⇒ 与既有常驻模型**竞争**；
  `load-gate` 的既有判据**看不见 docker 容器**（其 `rssm` 只统计 `llama-server` 等进程名）
  ⇒ 本条**顺带**给 `load-gate` 补「容器占用」判据（见 §验证 V4）。
- ★ **「已纳管」≠「已安全」**：供应链 / 容器内权限 / digest 均**未**受控（D6）。

---

## 验证（Validation）

| # | 判据 | 状态 |
|---|---|---|
| V1 | `cluster.py containers status` 可跑、**恒 `exit 0`**、且**显式报「无容器」**（A 站） | ⏳ 本轮落地（见下节 U1） |
| V2 | `containers pull/up/down` **默认只出计划**；`--go` 才下发；写动作走 `ssh_run(strict=True)` | ⏳ 本轮落地（夹具 + 参数解析） |
| V3 | `8730` / `8731` 进入 `inventory/ports.yaml`，`inventory` + `ports` 两条断言 **PASS** | ⏳ 本轮落地 |
| V4 | `load-gate` 能看见 **docker 容器占用**（facts 行显示容器数/内存 + 有容器时 **WARN 级**判据）；★ **不改**既有三闸的算术判据 | ⏳ 本轮落地 |
| V5 | 门禁 `scripts` 未因本条新增未登记脚本；`run_py_tests` 全绿 | ⏳ 本轮复跑确认 |
| V6 | halogen **真部署**（拉镜像 → 取 draft head → BYO GGUF 起容器 → 冒烟 + serial decode 短/长 ctx） | ✅ **已做**（2026-10-11 · **A/B/C 三站**；A 站实证见 §V6，B/C 复用实证见 §V6.1） |

---

## §V6 实证（2026-10-11 · A 站 · E1）

**结论**：halogen 在 A 站**真部署上线并跑通冒烟**，`/health` = `status: ok`、`checkpoint_format: gguf`、
api/engine 均 `0.17.4`、`chat_template.probe: passed`、`drafter_weights_loaded: true`。
全程**只经** `ops/cluster.py containers pull/up/down`（含 `--plan` 预演），无一次性 ssh 脚本。

### 1. 镜像（供应链口径上修）
- **拉取路径**：`ghcr.io` 直连在 A 站**停滞**（8s RX ≈ 12–18 KB/s）⇒ 按用户拍板走南大域名替换
  **`ghcr.nju.edu.cn`**（实测 ≈ **5.5 MB/s**）。
- **落地**：镜像 **4.56 GB**，digest **`sha256:485cc8cb0adc7159b985772a5bbb368ab73bcb3d201eabbf32abb0cf6b655ca8`**
  （⇒ 本 ADR §D6「体积未公开 / digest 未钉死」在**本次实测**中**已获净值**，见未实测登记 #2）。
- ★ 域名替换**不改** digest 语义（同制品同摘要）；南大镜像为**社区镜像**，非上游背书。

### 2. 模型（BYO GGUF + 专用 head/tokenizer）
- **BYO GGUF**：复用 A 站既有 `UD-IQ4_XS`（`/data/models/gguf/lmstudio-community/Qwen3.8-Flash-Next-GGUF/UD-IQ4_XS/`，
  三片 ≈ 93.7 GB）——`HALOGEN_CHECKPOINT` 指向**任一分片**，兄弟片按名自寻。
- **★ 专用 head/tokenizer（用户 2026-10-11 纠正）**：halogen 用的是 Qwen3.8-Flash-Next 的**专用打包**
  （`peonist-ai/halogen-qwen3.8-flash-next`）；即便 BYO GGUF，也**必须**自该专用仓库取
  **MTP draft head** `qwen38-flash-next-mtp.hgn`（**1,523,566,720 B ≈ 1.42 GiB**）+ tokenizer。
  ⇒ 上游「BYO GGUF 免转换」**不等于**「站上既有权重即完整」。
- **取件走 `HALOGEN_DOWNLOAD`**（HF repo id，只取所需：head + tokenizer），需 **models 卷可写**（rw）。

### 3. 内存与端口
- 权重 **72.0 GiB** 锁定 + KV **14.4 GiB** + 工作 **12.8 GiB** = **99.2 GiB**，`host memory left 22.0 GiB`。
- **引擎 `127.0.0.1:8730`（未发布）**；**API 发布 `127.0.0.1:8731`**（loopback，守 D4）。

### 4. 冒烟（serial decode 短/长 ctx）
prompt set = **上游 `tools/eval-prompts.json`**（10 例：code/proof/proc/chat/prose × a/b）；
数据取自**引擎 ledger 行**（`serve_api: batch N tok in Xs = Y t/s`｜`mtp … R rounds, commit Z/round`）。

| 场景 | serial decode | MTP |
|---|---|---|
| 短 ctx（`code_a`） | **27.83 t/s** | **51.87 t/s** |
| 长 ctx（≈30k） | **27.28 t/s**（**无塌缩**） | **39.35 t/s** |

- 长 ctx prefill ≈ **1595 t/s**（18.85 s）。
- 对照既有 llama.cpp 基线：**长 ctx 塌缩 5.5–6.1 t/s** ⇒ 本引擎**未复现该塌缩**（加速假设**初证**，口径须写明）。

### 5. 相对原设计的**三处修正**（★ 均为实测倒逼，非偏好）
1. **镜像域名**：`ghcr.io` → **`ghcr.nju.edu.cn`**（直连停滞）。
2. **`--group-add`**：原设计（D4）字面 `video` / `render` ⇒ `docker run` **rc=125**
   （`unable to find group render`，虽 host `/etc/group` 有 `render:x:992`）。改用**数字 GID**
   **`--group-add 44 --group-add 992`** → rc=0。★ **此为对 D4 字面的偏离**，须登记（见未实测登记 #7）。
3. **出网**：`huggingface.co` 从 A 站 `http=000` ⇒ 容器报 `[Errno 104] Connection reset by peer`
   （5 次重试全败，引擎 `no draft head …`）。加 `-e HF_ENDPOINT=https://hf-mirror.com`（实测 **8.8 MB/s**）；
   另 Xet 后端 **401** ⇒ 加 `-e HF_HUB_DISABLE_XET=1` 后方取到 tokenizer 并启动成功。

### 6. 副作用（已登记，未静默）
容器向站上**共享权重目录**（`…/UD-IQ4_XS/`）**写入**：`qwen38-flash-next-mtp.hgn`（1.5 GB，owner root）、
`tokenizer/`、`.cache/`（owner root）。⇒ 该目录**不再只读**；清理须 `down` + 手工删落物（见未实测登记 #9）。

---

## §V6.1 实证 —— B/C 复用（2026-10-11 · E1）

**结论**：B/C **照抄 A 站配方**（D8(a)）真部署成功，`containers status` 三站均 `docker: active` +
各 1 个 `halogen` 容器（`127.0.0.1:8731->8731/tcp`）；三站 `/health` = `status: ok`；冒烟（同一短 prompt，code-only）
三站**输出一致**、MTP serial 吞吐**同档**：**A `36.29` / B `34.27` / C `34.50` t/s**。

- **统一入口**：全程只经 `ops/cluster.py containers install --go`（补 daemon）+ `containers up --go`（起容器），
  无一次性 ssh 脚本（守 `ADR-0004` D2）。
- **镜像**：B/C 拉取落盘 **4.56 GB**，digest **`sha256:485cc8cb…f6b655ca8`**（与 A 站**同一制品**）。
- **取件**：B/C 首次起容器时经 `HALOGEN_DOWNLOAD` + `HF_ENDPOINT=https://hf-mirror.com` + `HF_HUB_DISABLE_XET=1`
  自 `peonist-ai/halogen-qwen3.8-flash-next` 取 head（`qwen38-flash-next-mtp.hgn` 1,523,566,720 B）+ tokenizer（≈ 60–90 s）。
- **加载**：GGUF repack（1166 tensors → 70.55 GiB）后 `/health` = ok（B ≈ 1 min，C ≈ 2 min）。
- **副作用（同 A 站，已登记）**：B/C 的 `UD-IQ4_XS/` 亦被写入 `qwen38-flash-next-mtp.hgn` / `tokenizer/` / `.cache/`（root 属主）。

---

## §V6.2 实证 —— 镜像升 0.18.13（2026-10-22 · E1）

**结论**：三站 `0.18.11` → **`0.18.13`** 升级完成；`/health` 三项一致、同一 greedy 请求输出一致、`engine` 门禁 PASS。

- **制品**：`ghcr.nju.edu.cn/peonist-ai/halogen-flash-server:0.18.13@sha256:2e98dc53…`（0.18.12 = `b6403f1d…`；0.18.11 = `a5797467…`）。`CONTAINER_MODELS.image` 已改到新 pin。
- **理由（上游 CHANGELOG，E1 实读）**：0.18.12 称「prompts 每个长度都更快」+ `HALOGEN_CACHE_STAGE=2`（★ **本集群冷 8k/32k 未复现**，见下）；0.18.13 流式拼接 / 短请求嵌套默认开（`HALOGEN_ADMIT_SPLICE_MS=500` / `HALOGEN_ADMIT_NEST=1`）+ NPU 故障不再拖垮容器（★ **本集群公平性收益已复现**，见下）。两版均**未改 Flash checkpoint**、temp=0 逐字节一致于前一版。
- **执行**：三站 `docker pull` 新 digest（后台，4.56 GB）→ `cluster.py load qwen3.8-flash-next`（B）/ `…-a`（A）/ `…-c`（C）逐站重建（`_load_container_model`：`docker rm -f` → `docker run` → `/health` 轮询）。全程只经统一入口。
- **验证**：三站 `Config.Image` / `RepoDigests` 均 = 新 pin；`/health` = `status:ok`、`version={"api":"0.18.13","engine":"0.18.13","match":true}`、`context=262144`、`kv_pool_positions=524288`、`prompt_cache.mode=2`、`drafter_weights_loaded=true`；同一 greedy 请求（`enable_thinking=false`）三站均返回 `PONG`、`usage=18/3` 一致；`py -3 ops\rpc_check.py --only engine` **PASS**（含 digest 漂移判定）。
- **回滚**：把 `CONTAINER_MODELS.image` 改回 `…:0.18.11@sha256:a5797467…` 后逐站 `load` 重建（★ **2026-10-22 已按用户指示清理 0.18.11 / 0.18.12 镜像** ⇒ 回滚前须先 `docker pull` 该 digest（约 4.56 GB），再逐站 `load`）。
- **定量 A/B（2026-10-22 · C 站单站 · E1）**：同一 checkpoint / 同一容器配方 / 同一请求体；每臂冷启后测 8k/32k 冷 prefill（`max_tokens=1`、唯一盐值、`cache_n=0`）×3，并发公平性各 ×2。短请求 = 1024 token 流式；长请求 = ≈32k token、`max_tokens=1`。测试臂启停用 `cluster.py containers down/up --go`（同一 `containers_plan` 生成器，配方照抄 `CONTAINER_MODELS`；臂间只换 image，对照臂额外加两个 env）；测后 C 已用 `load qwen3.8-flash-next-c` 恢复 0.18.13。

  | 臂 | 8k prefill | 32k prefill | 短请求 TTFT（长 prompt 在读） | 流式最大中断（长 prompt 在读） | 并发时长 prompt prefill |
  |---|---|---|---|---|---|
  | 0.18.11 | 1926.7 t/s / 4182 ms | 1999.4 t/s / 16109 ms | 15.77 s | 15.96 s | 16.00 s |
  | 0.18.12 | 1933.4 / 4172 | 2010.6 / 15933 | 15.71 s | 16.04 s | 15.96 s |
  | 0.18.13 | 1950.2 / 4140 | 2012.3 / 15983 | **0.80 s** | **0.85 s** | 17.42 s |
  | 0.18.13 + `SPLICE_MS=0` + `NEST=0` | — | — | 15.78 s | 16.04 s | 16.02 s |
  | 0.18.11 末次复测 | 1927.7 / 4207 | 2004.2 / 16022 | — | — | — |

  **结论**：① **0.18.12 的 prefill 提速在冷 8k/32k 长 prompt 上未复现**（+0.3% / +0.6%，与 0.18.11 末次复测的 +0.05% / +0.24% 同量级 ⇒ **噪声**）；② **0.18.13 的并发公平性可复现且量级大**：短请求 TTFT **15.77 → 0.80 s（≈19.8×）**、流式最大中断 **15.96 → 0.85 s（≈18.8×）**；**关闭 splice/nest 后回到 15.78 / 16.04 s** ⇒ **归因成立**；③ **代价**：并发时**长 prompt 的 prefill 从 16.00 s 增到 17.42 s（+8.9%）**（与上游"5–7% 更晚"同向，本测略高）；④ 单流冷 prefill 三臂无实质差异（≤1.2%，含漂移）。
  ⚠ **射程**：仅 **C 站**、Qwen3.8-Flash-Next、**冷 8k/32k 长 prompt**、`enable_thinking=false`；**短 prompt / cache-on 首请求 / >2 并发**未测。原始 JSONL / probe / analysis 已入库：[spec/rpc-optimization/ab-halogen-20261022](../spec/rpc-optimization/ab-halogen-20261022/)。

## §V6.3 实证 —— **MTP 投机是默认生效的**（2026-10-24 · 站 C · E1）

> 开题动因：`O-138` 的 P3（draft/MTP）原写"须等上游 `#27836`/`#28243` 并入主线，或给 llama.cpp 打约 400 行补丁"。
> 本轮先核"我们自己的容器到底吃没吃到投机"，结果推翻该前置。

**两条硬事实（逐字取证）**

1. **draft head 放在 GGUF 旁边即被自动拾取，无需任何开关**：本轮**未**设 `HALOGEN_MTP_HEAD`，
   容器启动日志自报 `MTP depth-2 (up to 7, confidence gate) selectable (drafter 1, speculates while alone)`，
   且 `checkpoint: 71.97 GiB in 1197 tensor(s) already resident (the repacked arena and **the head file**)`。
   ⇒ 本仓 #9 登记的那个 `qwen38-flash-next-mtp.hgn`（1.5 G）**正是这条路的必需件**，且早就在位。
2. **关闭开关唯一且简单**：`HALOGEN_MTP=0`（上游 FLAGS 文档：关掉后无 head 可跑，启动时会说明）。
   ⚠ 关掉 MTP **不等于纯串行** —— prompt-lookup（`HALOGEN_PLD`）仍工作，`drafter` 会显示 `lookup`；
   要纯串行须再关 `HALOGEN_PLD=0`（本轮未做）。

**定量 A/B（站 C · 引擎 0.18.13 · 同一 checkpoint · ctx 32768 · temp 0 · `enable_thinking=false`）**

探针 = `probe_halogen.py`（与 `O-138` P1 的 `probe.py` **逐字同逻辑**，仅 URL 参数化）；每档 3 次；读数取引擎自报 `timings.predicted_per_second`。

| 档 | MTP 默认（on） | `HALOGEN_MTP=0` | 比 | 对照：llama.cpp Vulkan 现役 |
|---|---|---|---|---|
| 短 ≈560 tok | **39.42** t/s | 28.97 | **1.36×** | 27.55 |
| 长 ≈4.1k tok | **35.97** | 28.48 | **1.26×** | 26.85 |

- 投机统计（逐字）：`"drafter":"mtp"` · head 2 轮 **9/9 接受** · lookup 3 轮 **6/6** · `draft_n=15 / draft_n_accepted=15`。
- 接受率 **0.49–0.57**（"写长段续写"散文型），与同 SoC 社区实测的 prose **0.55–0.67** 同区间。
- ★★ **因果拆开**：`off ≈ llama.cpp（+5%/+6%）` ⇒ **"换引擎"本身几乎不赚；+34~43% 全部来自投机**。
  这条同时把 `O-138` 的 P4（换引擎）从"待评估"推向"不推"。

**射程（如实）**：单站 C · 单流 · 3 次/档（轮间波动 ±6%）· ctx 32768（**>32k 未测**）· 质量锚**未测** ·
Arm B 非纯串行（见上）· 与同 SoC 社区的档位不同（其 `UD-Q3_K_XL` 83.8 GiB / ctx 65536）**不可互换**。

**工程细节**：`docker` **不认** `--group-add keep-groups`（那是 podman 语法 ⇒ 实测 `rc=125 unable to find group`），
沿用 D4/#7 已定的**数字 GID 44/992**；ctx / KV 池 / 驻留预算全走 `CONTAINER_MODELS` 的 `env`
（`HALOGEN_CTX` / `HALOGEN_KV_POOL_POSITIONS` / `HALOGEN_HOST_RESERVE_GIB`），容器**不读站上 conf**。
证据：[spec/rpc-optimization/o138-p3-20261024](../spec/rpc-optimization/o138-p3-20261024/)（两臂 `docker logs`、响应 JSON、`docker inspect`、探针）。

## §V6.4 实证 —— **BYO GGUF vs 官方 v2 checkpoint 单变量**（2026-10-25 · 站 C · E1）

> 动因：§V6.3 的 A/B 用的是 BYO GGUF（`UD-IQ4_XS`）；而 README 的官方吞吐数字全测在 v2 `.hgn` 上。
> 于是把 109.8 GiB 权重下到站上，做**只换 checkpoint** 的对照。

**结果（除 checkpoint 外全部冻结：同镜像 digest · ctx 262144 · 4 槽 · `max_tok` 32768 · MTP `drafter 1` · `xhigh` · temp 0 · 同探针 ×3）**

| 档 | BYO GGUF（4.25 bpw） | **v2 `.hgn`（4.16 bpw）** | 比 |
|---|---|---|---|
| 短 ≈560 tok decode | 39.42 t/s | **58.16** | **1.48×** |
| 长 ≈4.1k tok decode | 35.97 | **54.25** | **1.51×** |
| prefill ≈4.1k | 1698–1725 | 1988–1998 | +16% |
| 驻留权重 | 72.0 GiB | **62.1 GiB** | −13.7% |

★ **结论**：差异**不是**"GGUF 格式开销 ~2%"（bpw 只差 0.19），而是 **~50%**；且 v2 的读数**与官方 README 的 prose 54 t/s 吻合**。
⇒ **要复现官方吞吐，checkpoint 是必要条件**（不是可选项）；GGUF 只适合"零下载、先跑通"。

**v2 的三个隐含依赖（换档时必须一起带）**：① 必须配 `qwen38-flash-next-ngram.hgn`（47.68 GiB）**同目录**，否则拒启
（逐字 `does not carry the model's lookup table …`）；② 必须有 `tokenizer/`（`/models` 下或 `HALOGEN_TOKENIZER` 指扁平 dir，
本次借用 GGUF 目录的 `tokenizer/`）；③ **不需要** quality overlay（`overlay: none needed (this checkpoint carries its own trunk precision)`）。

⚠ **射程**：单站单流 · 3 次/档 · ctx 32768 以下的 prompt（长 ctx 见 **§V6.5**）· **未做**逐张量位宽对比或 kernel profile ⇒
**"自有布局更贴合 MMA"是假设，不是结论**。证据：[o138-p3-20261024/v2-hgn](../spec/rpc-optimization/o138-p3-20261024/v2-hgn/results-v2.md)。

---

## §V6.5 实证 —— **128-token 窗口复核 + 1M YaRN/KV8 长 ctx**（2026-10-25 · 站 C · E1）

> 动因：两条指令 —— (a) 换更长输出 workload 复核 128-token 窗口是否高估；(b) 上 1M YaRN + KV8 换长 ctx 能力（**牺牲速度，不是提速**）。

**(a) 512-token 输出复核 ⇒ 128-token 没有高估**

| 档 | 128 tok（`v2c_probe_*`） | 512 tok（`longout_*_512`） | 差 |
|---|---|---|---|
| 短 420 | 58.16（54.1/61.8/58.6） | 57.99（55.0/57.8/61.1） | **−0.3%** |
| 长 3300 | 54.25（54.3/51.9/56.5） | 56.08（53.4/54.8/60.0） | **+3.4%** |

- 两档差都落在 §矩阵已量到的 **±6% 轮间带**内 ⇒ **128-token 读数可继续当基线，不构成高估**。
- 512 两组内部都是 run3 > run2 > run1（单调上升），128 组（每次 2.5–4.5 s）没有这个爬坡 ⇒ 更长的 decode 让 GPU 时钟爬满；**若有偏差，128-token 在保守一侧**。
- 接受率两档几乎不变（0.58/0.57 vs 0.60/0.57）⇒ 差异不是投机命中率引起的。

**(b) 1M YaRN + KV8 ⇒ 能力可用，代价是输出上限与 KV 精度**

| 项 | 默认 | 1M YaRN + KV8 |
|---|---|---|
| `context` / `slot_ctx` / `kv_pool_positions` | 262,144 / 262,144 / 524,288 | **1,048,576 ×3** |
| `kv_cache` | bf16 | **int8**（16,712 B/position） |
| `rope_scaling` | 原生 | **static YaRN ×4**（over 262,144；attention scale 1.138629） |
| `max_tok`（启动日志口径） | 32,768 | **16,384**（`HALOGEN_MAX_TOK 32768 is capped at 16384 here`） |
| 常驻 | 62.1 权重 + 14.4 KV + 12.5 工作 = **89.0 GiB** | 62.1 + **16.3** + 8.0 = **86.4 GiB** |

- **decode**（128 tok）：55.08 / 58.82 vs 58.16 / 54.25 ⇒ −5.3% / +8.4%，**中位 −2.6% / +0.7%** ⇒ 在噪声带内，**这是能力档不是提速档**。
- **needle**（标记埋 prompt 开头、末尾追问）：131k / 350k / **899k** prompt **全部命中**；prefill 1855.6 → 1627.1 → 1441.5 t/s（−22.3%，**无悬崖**）；899k 时序 626 s。
- ⚠ **三项一起换**（ctx ×4 · YaRN ×4 · KV bf16→int8）⇒ 这组读数**不是 "YaRN 单独成本"的受控实验**。
- 证据：[o138-p3-20261024/v2-hgn](../spec/rpc-optimization/o138-p3-20261024/v2-hgn/results-v2.md) 第三段 + 同目录 `longout_*_512.txt` / `yarn_*.json|log|txt`（探针 = [o138_needle.py](../spec/rpc-optimization/o138-p3-20261024/o138_needle.py)）。

---

## §V6.6 实证 —— **GGUF 三片退役 · 生产权重全切 v2 `.hgn`**（2026-10-25 · 用户裁方案乙）

> 触发（用户原话）：「采用方案乙 但是具体存储gguf模型根据三站磁盘空间来定 生产方案全切换至halogen」。

- **保留站 = C**（按 `df -BG` 实测余量：C **877G** > A 742G > B 627G；且 C 已同时持有 v2 与 GGUF ⇒ **零删除**）。
  ⇒ **A/B 删除 GGUF**（各 89 GiB），**C 保留 GGUF + `qwen3.8-flash-next.env`** 作冷回退。
- ★ **2026-12-15 勘误（本条「C 保留作冷回退」已作废）**：2026-12-10/11 的清理把 **C 站 `UD-IQ4_XS` 三片一并删除**
  （A/B 残档同批），实测 C 站 `find /data/models/gguf -maxdepth 3 -iname '*Qwen3.8*'` = **空**，
  `/data/models/hgn/peonist-ai/` 只剩 halogen 的 `.hgn` 权重与 tokenizer ⇒ **冷回退在权重层面已不存在**，
  不是"仅未启用"。恢复它需重下三片（≈93.7 GB）并新建 `qwen3.8-flash-next.env`（原档的 `.env.retired-20261025`
  留存件已于 2026-12-15 删除，见文末射程注）。
- **生产配方**（单一真值 = `CONTAINER_MODELS`）：
  `checkpoint=/hgn/qwen38-flash-next-v2.hgn` · 同目录 `qwen38-flash-next-ngram.hgn` · 独立 tokenizer
  （`/data/models/hgn/peonist-ai/qwen38-flash-next-tokenizer` → `/tokenizer:ro`，22 MB）。
  **不挂 GGUF 目录**，**移除 `HALOGEN_DOWNLOAD` / `HF_ENDPOINT` / `HF_HUB_DISABLE_XET`**。
- **自包含证据（E1）**：完全不挂 GGUF 的实跑 ⇒ `/health` `drafter_weights_loaded=true` / `drafter_default=mtp`、
  启动日志**无** `draft head` 行、decode **56.02 / 56.75**（对照 58.16 / 54.25，噪声带内）⇒
  ★ **MTP head 由 checkpoint 自带，GGUF 目录不再是运行依赖**。
- **分发**：C → A（`10.10.12.1`）/ B（`10.10.11.1`）走 **10GbE** rsync，110 GiB ×2 并行实测 **3 min 36 s**，
  两站 sha256 与源一致（`71246c6a…fc687` / `3450acada…dffe`）。
- **判据联动（一处，已先验红）**：`check_aliases` (7) 原判「按站路由名必须在 inventory 声明 conf」，
  生产全切 halogen 后 A/B 无 conf ⇒ **逐字假红**（`qwen3.8-flash-next-a/-b … 未声明 … 有 conf`）。
  改为「**有 conf 或该别名有 `CONTAINER_MODELS` 配方**」⇒ 复跑 PASS（41 例）。
- **回退**：`cluster.py load qwen3.8-flash-next-c --backend unsloth`（llama.cpp 需要 GGUF，只有 C 站还有）。
  ★ **2026-12-15 勘误：该命令当前必失败** —— C 站已无 GGUF（见上条），`MODEL_PATH` 指向的文件不存在；
  `qwen3.8-flash-next` 现存的**唯一可用形态 = halogen 容器**（`CONTAINER_MODELS[qwen3.8-flash-next]`，
  `.hgn` 权重三站齐备）。若要恢复 llama 回退，须重下 `UD-IQ4_XS` 三片 + 重建 C 站 conf。
- **落地读数（E1）**：三站 `load qwen3.8-flash-next-{a,b,c}` 均 **READY**（`context=262144` / `kv_pool_positions=524288` / `drafter=mtp`）；
  decode 两轮（短 / 长）：**A 57.33 / 51.65 → 54.39 / 56.67** · **B 52.29 / 52.38 → 51.57 / 50.21** · **C 54.21 / 53.38**；
  `df -BG` 前→后：A **742→721G** · B **627→602G** · C **877G**（保留 GGUF）⇒ 三站合计 **−46 GiB**
  （v2 +220、GGUF −178、其余 −4）。B 低 5–8%：同配方、启动 **0 compaction stalls**、89 GiB 常驻 ⇒ **记读数，不归因**（未做逐站热/频对照）。
- ⚠ **射程**：A/B 的 `qwen3.8-flash-next.env` 仅停用（`.env.retired-20261025`，恢复即可）；
  C 的 GGUF 仍在盘 ⇒ 「退役」= **生产不再走 GGUF**，不是"全仓零 GGUF 副本"。
  ★ **2026-12-15 勘误：这两句都已被后续清理推翻** —— ① C 的 GGUF 已删 ⇒ 现在是**三站零 GGUF 副本**；
  ② A/B 的 `.env.retired-20261025`（A 391 B / mtime 2026-10-22、B 395 B / mtime 2026-10-21；删除前复核：
  全站 0 引用、不匹配 `*.env` 通配，故 infer-load/infer-unload/infer-list 与 stations 门禁都不会碰它）
  所指 GGUF 已不存在 ⇒ **「恢复即可」不再成立**；该两份文件已于 2026-12-15 **按用户指示删除**
  （A 站剩余 `m27-q4ks.env` / `ttl.env`；B 站剩余 `chat-templates` / `glm-5.3-flash.env` / `m27-q4ks.env` /
  `nodes.env` / `ttl.env`）⇒ 现在连"改名留存"的痕迹也没有了。

---

## 未实测登记（不静默）

1. ~~**`containers` 子命令与真部署分两批**~~ **→ 已实测（2026-10-11 · A 站）**：V6 对象即本轮真部署，全程只经统一入口。
2. ~~**镜像 digest 未钉死、体积未实测**~~ **→ 已实测**：4.56 GB、digest `sha256:485cc8cb…f6b655ca8`（见 §V6 实证 1）。
   ✅ **已实施（2026-10-22 · E1）**：`CONTAINER_MODELS.image` 已改为
   `…:0.18.11@sha256:a5797467…`；B 站重建容器实测 `Config.Image` = 该 pin（`docker run` 接受 tag@digest，
   镜像存在性检查照常通过）。漂移检查已接入 `rpc_check --only engine`：**先验红**（临时把 pin 改成
   `sha256:000…` ⇒ 三站 FAIL 并逐站点名）→ 恢复真值后 **PASS**。
   详见 [闭环调研 §2.1](../docs/research/2026-10-22_ADR-0014开放项闭环调研.md)。
   ★ **2026-10-22 晚已按同一机制升到 0.18.13**（新 digest `2e98dc53…`），三站重建 + `/health` + `engine` 门禁 PASS，见 **§V6.2**。
   ★ **2026-10-29 再升到 0.18.18**（digest `d6cb2a7d…`，与 `ghcr.io` 上游逐字节一致）：C 先切，A/B 随后各起容器
   （**只发布 `127.0.0.1:8731`，不占 8080**，给将来的 deepseek head 让位）。同时把 `CONTAINER_MODELS.image`
   与新 pin 对齐，并在 `rpc_check` 的 `ENGINE_PORTS` 补 **8731** —— 否则只发布 8731 的站会被误判成
   「引擎未运行 + 63G RSS 残留」。⚠ **事故**：切换脚本首跑为 **CRLF** ⇒ `pipefail\r` 报错，此时旧容器已删、
   服务中断约 **1 分钟**；**部署 `.sh` / `.env` 前必须先转 LF**。详见 `O-181` 与
   [TRACKER §5](../spec/upstream-tracker/TRACKER.md)（2026-10-30 行）。
3. ~~**A 站 IOMMU = 默认开，halogen 在该内核/驱动组合下是否可用未实测**~~ **→ 已实测**：A 站（内核 6.17.0-40-generic）**可用**，冒烟通过。
4. ~~**`--group-add video/render` 的实际效果未验**~~ **→ 部分实测**：容器内 GPU **可见且推理成功**；
   ⚠ 但生效值是**数字 GID**（44/992），**非** D4 字面的组名 —— 见 #7。
5. ~~**加速假设未验（serial decode 对比未做）**~~ **→ 初证实测**：短/长 ctx serial **27.83 / 27.28 t/s**、
   长 ctx 无塌缩（llama.cpp 基线 5.5–6.1）⇒ 加速假设**成立**（见 §V6 实证 4）。prompt set 已写明（`tools/eval-prompts.json`）。
6. ~~**与 A 站既有容器的相互影响未评**~~ **→ 已实测（2026-10-22 · E1）**：A 站 halogen 服务中起 `~/searxng`
   （**144 MiB / 0.00% CPU**）⇒ 8k 冷 **3.96→3.81 s**、32k **14.56→14.60 s**、热 0.01 s
   ⇒ **轻载共驻无可测干扰**。⚠ 射程：**大 GPU 负载**（第二个推理引擎 / VLM）未测；
   现网「单引擎」策略下不在风险面。详见 [闭环调研 §2.2](../docs/research/2026-10-22_ADR-0014开放项闭环调研.md)。
7. ~~**★ D4 组名口径偏离未回写**（新登记）~~ **→ 已回写 · 关闭（2026-10-22 核）**：D4 正文**已是数字 GID**
   `44/992`（2026-10-11 回写；组名写法仅作失败历史保留）。E1 `rc=125` + E3 独立第三方同向
   ⇒ **无需再裁**；本项原「待裁定」文字是**登记项过期**，就地关闭。
8. ~~**D7「默认执行框架 = halogen」落地未做**~~ **→ 已落（2026-10-21 · E1）**：代码面见 D7 的「代码层已落地」段；
   **三站**均以 0.18.11 起容器并 `/health` = ok（B 首跑 + A/C 复验，`context=262144` / `kv_pool_positions=524288`）。
   ✅ **A/C 已于 2026-10-22 补齐 A/B 并落值**：同文本 8k/32k、`max_tokens=1` 只计 prefill ——
   A 冷 **33.88→28.15 s**（1.20×）/ 32k **129.73→103.40 s**（1.25×）；C 8k **42.79→31.93 s**（1.34×）/
   32k **143.54→100.09 s**（1.43×）；热轮 0.21–0.47 s 基本不变。⇒ 三站 conf 均含 `STUDIO_FLAGS`。
9. **共享权重目录落物（已裁定 · 保留）**：`down` 后 `qwen38-flash-next-mtp.hgn`（1.5 G）/ `tokenizer/`（22 M）/
   `.cache/`（60 K，root 属主）仍在 `UD-IQ4_XS/`。E1（2026-10-22）：三站同量；`/data` 余量 629 G–1.1 T；
   删后首次 `up` 需重取件 60–90 s ⇒ **用户裁定（2026-10-22）= 保留**（复起优先）。
   ⚠ 该目录**不是纯只读**，含引擎落物（root）；详见 [闭环调研 §2.4](../docs/research/2026-10-22_ADR-0014开放项闭环调研.md)。
10. ~~**B/C 复用 A 配方仍阻断**~~ **→ 已解（2026-10-11）**：用户裁定 **(a)** ⇒ 经 `containers install` 补 daemon + `containers up` 真部署，
    B/C `/health` = ok、冒烟同档（见 §V6.1）。✅ **共驻现状（2026-10-22 核）**：B/C 当前 `docker ps` **仅 halogen**，
    无既有容器/负载共驻 ⇒ #6 的轻载结论可类推；**大 GPU 负载仍未测**（同 #6 射程）；
    `8730/8731` 的 `ports.yaml` **scope 已同步 `[A, B, C]`**（见 D8 后续）。
11. ~~**空闲 TTL 不回收容器**~~ **→ 已修（2026-10-21 · E1）**：`cluster-ttl` 先 `docker rm -f halogen`
    再 `infer-unload`；`find_engine` 纳入 `flash_serve`（容器内引擎）并把 `/metrics` 打到宿主发布口 8080。
    三站部署同 md5；B 站 `--status` 实测 `引擎 pid=… :8080`（不再误判"无引擎"）。TTL 仍**默认关**。

---

## 修订历史

| 版本 | 日期 | 变更 |
|---|---|---|
| 1.0 | 2026-10-10 | 立项：D1–D6（halogen 引入 A 站测试性 / 容器写动作扩权 / 端口真值 / 安全边界 / 失效回退 / 供应链边界）；替代方案甲–己。承 `ADR-0004` · `ADR-0012`。 |
| 2.0 | 2026-10-11 | **A 站真部署落地**（V6 由「未做」→「已做」，新增 §V6 实证：镜像 digest/体积、BYO GGUF + 专用 head/tokenizer、内存/端口、冒烟短/长 ctx、**三处实测修正**、副作用）；新增 **D7**（Qwen3.8-Flash-Next 默认执行框架 = halogen，裁定已下/落地未做）与 **D8**（B/C 复用 —— 实测「有 CLI、无 daemon」阻断，备选 a/b/c）；未实测登记重排（#1–#5 标已实测、新增 #7–#10）。 |
| 2.1 | 2026-10-11 | **B/C 复用落地真部署**（D8(a)：`containers install` 补 daemon + `containers up` 照抄 A 配方；B/C `/health` ok、冒烟同档，新增 **§V6.1 实证**）；**D7 前置解**（三站均可跑 halogen ⇒ 默认框架前提已满足，代码层仍待确认）；`8730/8731` 的 `inventory/ports.yaml` **scope `[A]`→`[A, B, C]`**；未实测登记 #10 标已解。 |
| 2.2 | 2026-10-22 | **digest pin 实施 + 开放项闭环 + 镜像升 0.18.13**：`CONTAINER_MODELS.image` 由 tag 改为 `tag@sha256`（0.18.11 → 0.18.13），`rpc_check --only engine` 加 digest 漂移判定；#2/#6/#7/#9 闭环（#9 用户裁定保留）；**三站 0.18.13 真升级**（新增 **§V6.2 实证**：三站 `Config.Image`/`RepoDigests` = 新 pin、`version.api=engine=0.18.13`、greedy 冒烟三站一致、`engine` PASS）。 |
| 2.3 | 2026-10-24 | **MTP 投机被证实"默认生效"**（新增 **§V6.3 实证**）：head 放 GGUF 旁即自动拾取（无需 `HALOGEN_MTP_HEAD`）、`HALOGEN_MTP=0` 为关闭开关；本集群 A/B decode **39.42/35.97 vs 28.97/28.48 t/s**（短/长 = 1.36×/1.26×），对照 llama.cpp 27.55/26.85 ⇒ **换引擎本身≈0 收益，+34~43% 全来自投机**；同时注销 `O-138` 的 P3 前置（"须等上游 `#28243` / 打 400 行补丁"）。 |
| 2.4 | 2026-10-25 | **checkpoint 单变量对照落地**（新增 **§V6.4 实证**）：下 109.8 GiB 的 v2 `.hgn`（62.11 GiB + ngram 47.68 GiB），只换 checkpoint、其余全冻结 ⇒ decode **58.16 / 54.25 vs GGUF 39.42 / 35.97**（**1.48× / 1.51×**），驻留权重 62.1 vs 72.0 GiB；v2 与官方 README prose **54 t/s 吻合** ⇒ **复现官方吞吐的必经项 = v2 checkpoint**，并记录 v2 的三个隐含依赖（ngram 同目录 / tokenizer / 无 overlay）。 |
| 2.5 | 2026-10-25 | **128-token 窗口复核 + 1M YaRN/KV8 长 ctx**（新增 **§V6.5 实证**）：512-token 输出 **57.99 / 56.08** vs 128-token **58.16 / 54.25**（差 −0.3%/+3.4%，落在 ±6% 噪声带 ⇒ **128-token 未高估**，长 decode 反而因时钟爬满略高）；`HALOGEN_CTX=1048576 + HALOGEN_ROPE_YARN=4 + HALOGEN_KV8=1` ⇒ `context/slot_ctx/kv_pool` 全 **1,048,576**、KV **int8**、static YaRN ×4；needle **131k / 350k / 899k 全命中**，prefill 1855.6→1441.5 t/s（无悬崖）；代价 = `max_tok` **32,768→16,384**、KV 池 16.3 GiB。**能力档，不是提速档**；容器已恢复默认 A0。 |
| 2.6 | 2026-10-25 | **GGUF 三片退役 · 生产权重全切 v2 `.hgn`**（新增 **§V6.6 实证**，用户裁方案乙）：`CONTAINER_MODELS` 改 v2 + 独立 tokenizer（不挂 GGUF、去掉 `HALOGEN_DOWNLOAD`/`HF_*`）；自包含实测通过（`drafter_weights_loaded=true`、无 `draft head` 行、decode 56.02/56.75）；C→A/B 10GbE 分发 + sha256；**GGUF 只留 C 站作冷回退**（A/B 删 89 GiB、conf 改名停用）；`check_aliases` (7) 放宽为「conf 或容器配方」并先验红；`models.yaml` 的 `conf [A,B,C]→[C]`。**生产不再走 GGUF**。 |
| 2.7 | 2026-12-15 | **勘误：C 站 GGUF 冷回退已不存在（不改任何历史读数）**。2026-12-10/11 清理已删除 C 站 `UD-IQ4_XS` 三片（A/B 残档同批）⇒ §V6.6 的「C 保留 GGUF 作冷回退」「`load …-c --backend unsloth` 可用」「全仓非零 GGUF 副本」三处同时作废；实测 C 站 `/data/models/gguf` 下 `*Qwen3.8*` = 空、B 站 retired conf 的 `MODEL_PATH` 不存在 ⇒ 唯一可用形态 = halogen 容器（`.hgn`）。A/B 的 `.env.retired-20261025` 于同日按用户指示删除（删除前复核 0 引用、不匹配 `*.env`，不影响工具/门禁）。 |