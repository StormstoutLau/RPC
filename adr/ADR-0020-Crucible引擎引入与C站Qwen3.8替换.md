# ADR-0020: Crucible 引擎引入（gfx1151 第四推理后端）与 C 站 Qwen3.8-Flash-Next 替换

---

id: ADR-0020
type: adr
version: 1.14
status: accepted
date: 2026-12-21
depends: [ADR-0004, ADR-0014]
upstream: [ADR-0004]

---

> **Feature**: 立项引入 **Crucible**（`jaedync/crucible-strix-halo`，Apache-2.0，C++20/HIP + Rust，**gfx1151 专用**）作为本集群**第四推理后端**（后端名 `crucible`，单站形态）；首选落点 **C 站**，目标是以 **Qwen3.8-Flash-Next EXL3 4.05 bpw** 替换现役 halogen `qwen3.8-flash-next-1m`，并为 **GLM-5.3-Flash `sc_2.60bpw`** 单机替换（释放 A/B 双机 RPC）留出第二阶段。
> **创建日期**: 2026-12-21 ｜ **修订**: 2026-12-21（**v1.1**：按 C 站实测环境 + StrixFold 部署先例校正 D1/D2/D3/D4/D5/D6/D7/D8；**v1.2**：D4 GTT 口径澄清 —— 133.17 GB 为十进制 = 124.0 GiB < 128 GiB，GTT 是映射窗口非预留；新增「门槛二：实际足迹」；**v1.3**：★ **Mistral 5 Nano 由「不在本次范围」改为阶段 3 可选**（D5 + 阶段边界 + 待验证项），补 `9cd610c3` / 63.3 GB / 4.41 bpw / ≈52 GiB 足迹；**v1.4**：★ **P0-9 已裁=甲 —— Nano 正式纳入阶段 3**，用途授权限「推理/agent」、按需 load 不占生产时段；**v1.5**：★ **P0-7=(a) 但 GRUB 暂不动（执行时点推后）+ P0-8=甲（C 补装 aria2c/`lm-download@`，纳入既有下载闸门）**，执行顺序改为 P1→P3→改内核→P2→P4；**v1.6**：★ **P0-8=甲 已实施** —— C 装 aria2 1.37.0 + `lm-download@` + tasks 目录；**修 `models fetch` 的 `resolve/main` 硬编码（新增 `--revision`）**；27 文件 / 107,463,600,896 B 已下发，实测 C 出口 ≈205 Mbps）
> **决策者**: Scott (鹏) + agent
> **状态**: accepted（2026-12-22 最终裁定：阶段 1 影子/评测已完成；**Crucible Qwen3.8-Flash 4.05bpw 暂不取代 halogen**（见 D10）；halogen 已恢复 C 站生产；Qwen 4.05bpw 模型冷存 `E:\LLM Model`）
> **适用**: Crucible 的引入边界、C 站替换 halogen 的准入与回滚、端口/运行时/量化档约束（含**阶段 3 Nano 按需加载**）；**不**改变 StrixFold（DS V4.1-1214）、llama.cpp RPC（GLM）、halogen（A/B/C）的既有配方与门禁口径
> **证据等级约定**: E1 = 本仓/本集群既有实测或读码；E2 = 前会话实测留档；E3 = 外部文档/上游自述（**未在本集群复现**）；E4 = 推断

---

## 元数据

| 字段 | 值 |
|---|---|
| 编号 | ADR-0020 |
| 日期 | 2026-12-21 |
| 状态 | accepted（2026-12-22 裁定：Qwen3.8 暂不取代 halogen） |
| 决策者 | Scott (鹏) + agent |
| 相关文档 | [对比调研 §5.8/§5.9](../docs/research/2026-12-20_Mistral-95B与Qwen3.8-Flash-Next对比调研.md) · [C 站 Crucible 迁移方案](../docs/2026-12-21_C站Crucible迁移方案.md) · [ADR-0004](ADR-0004-统一管理入口为唯一管理面.md)（唯一管理面）· [ADR-0014](ADR-0014-halogen引擎引入与容器写动作扩权.md)（halogen 引入与回滚资产）· [ADR-0018](ADR-0018-StrixFold引擎引入与1214统一纳管.md)（引擎纳管先例）· [`inventory/models.yaml`](../inventory/models.yaml) · [`inventory/ports.yaml`](../inventory/ports.yaml) |
| 取代 | 无（新增）；**不**取代 ADR-0010（ds4）/ ADR-0014（halogen）/ ADR-0018（StrixFold） |

---

## 范围声明（先于一切）

**本决策只约束 Crucible 的引入、C 站替换 halogen 的分阶段准入与回滚，不改变：**

- StrixFold（DS V4.1-Flash-1214，A+B 双机 TP2）的配方、端口、门禁与路线；
- llama.cpp RPC（GLM-5.3-Flash，A/B）的既有形态（**第二阶段**的 GLM 替换另以 P5/P6 证据为闸门，不在本 ADR 首阶段授权内）；
- halogen 在 A/B/C 的既有容器、镜像 digest、`.hgn` 权重与 `CONTAINER_MODELS` 配方（**只保留、不删除**，作为回滚资产）；
- ds4 的「已卸载」状态（不因本 ADR 恢复）；
- `ADR-0004` 的唯一管理面与「不新增并列脚本」纪律；
- 任何 agent provider / 路由配置（C 站客户端接入面在 P7 才动）。

**阶段边界**：本 ADR 通过后**只授权阶段 1（影子）**——P1 体检、P2 安装、P3 下载、P4 影子起服；**阶段 2（P5 质量 + P6 性能 + P7 切换/回写）** 须先提交实测证据并获确认，不构成通过即执行的承诺；**阶段 3（Mistral 5 Nano，见 D5）** 已由 **P0-9 裁为「甲：纳入」**——**按需加载、用完即停、不占生产时段**，用途限定**推理 / agent 执行器**（不做事实检索/知识库），且须在主链路（P1–P4）完成、门槛一/二已过后才可加载。

---

## 背景（Context）

### 触发实例（E3 + E1）

1. **Crucible 是 gfx1151 专用、有实测 sweep 的第四后端（E3，上游 README / docs）**：
   - 仓库 `jaedync/crucible-strix-halo`（**Apache-2.0**，C++20/HIP 插件 + Rust server；**159 ★ / 21 fork / 11 open issues**；创建 2026-10-15；**v0.51.4 发布于 2026-12-21**，有 tag 与预编译包 `crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz`；**私有 ROCm 10.2 不随包附带，由 `setup` 另取 134 MB**）。
   - 支持五族：NemoChonk Nano、Qwen4-35B、**Qwen3.8-Flash-Next**、**GLM-5.3-Flash**、DeepSeek-V4.1-Flash；服务面含 **OpenAI Chat/Responses + Anthropic Messages**、vision、最多 16 streams、统一动态 KV 池（前缀共享 / SSD spill）。
   - **v0.50.0 统一 sweep（2026-12-19，8060S 128 GB，ROCm 10.2，120 W sustained / 140 W boost）**：
     - Qwen3.8-Flash-Next `4.05bpw_h6_ng6`：C=1 **81.31 / 77.44**、C=8 聚合 **176.11 / 164.85**、16K prefill **2,193**；
     - GLM-5.3-Flash `91 GB (2.32 bpw)`：C=1 **28.72 / 26.72**、C=4 聚合 **48.00 / 43.92**、16K prefill **687**；
     - NemoChonk Nano `4.41 bpw`：C=1 **78.18 / 76.45**、C=8 聚合 **194.26 / 187.19**、16K prefill **2,515**；
     - DeepSeek-V4.1-Flash `1.60 bpw`：C=1 **31.62 / 25.36**、C=8 聚合 **42.19 / 34.32**、16K prefill **1,105**；
     - Qwen4-35B `4.08 bpw`：C=1 **125.2 / 116.7**、C=16 聚合 **501.5 / 458.9**、16K prefill **4,052**。
2. **对本集群现役的增量（E1 对照，口径不完全同源，仅作方向）**：
   - Qwen3.8-Flash-Next：现役 halogen decode **58.16 / 54.25**、prefill ≈1,990、4 slots ≈95；Crucible 上游 **81.31 / 77.44**、prefill 2,193、C=8 176 ⇒ **decode +40% / 并发 +85%**；
   - GLM-5.3-Flash：现役 llama.cpp RPC（A/B 双机）**19.4**、prefill 130@32k；Crucible **单机** 28.72 / 687@16K ⇒ **单机替换双机**，且释放 A/B；
   - DS V4.1-Flash-1214：现役 StrixFold 双机 **79.9 / 43.1** 仍显著高于 Crucible 单机 31.6 ⇒ **不在本 ADR 替换范围**。
3. **质量与引擎层结论（E3）**：
   - 引擎层每次优化都带 `0.0000 nats KLD` / bit-exact / `CRUCIBLE_EXACT=1` 门禁 ⇒ **速度差不等于质量差**（与闭源 halogen 无法自证有本质区别）；
   - 量化层有损：Qwen3.8 现役 `.hgn` **5.53 bpw** vs Crucible 默认 **4.05 bpw**；GLM 现役 157 GB（≈3.9 bpw）vs Crucible **2.60 bpw** ⇒ **替换必然付质量下降**，须靠 P5 同 prompt 复测「定价」。
4. **C 站现状（E1，2026-12-21 实测，逐项见下表）**：C 站 = `192.168.10.37`（`scott-lau`，LAN 管理面，USB4 已于 2026-12-15 摘出环）；现役 = `qwen3.8-flash-next-1m`（halogen 容器 `0.20.7`，1M / 4 slots / KV8 int8，发布 `8080→8731`，`inventory/models.yaml` 记 `stations: [C]`）。

| 项 | C 站实测（2026-12-21） | 对 Crucible 的含义 |
|---|---|---|
| OS / 内核 / glibc | Ubuntu 24.04.5 · `6.17.0-40-generic` · **GLIBC 2.39** | ✅ 满足 `≥2.36`；内核非上游 7.2.11（记录口径） |
| 内存 | `MemTotal` 121 GiB；现役 halogen 下 `available` 90 GiB；`flash_serve` RSS **89.1 GiB** | 同站互斥成立；可用 90 GiB **装不下** Crucible Qwen 4.05 |
| **GTT** | `amdgpu.gttsize=120000` + `ttm.pages_limit=32000000`（**C 与 B 的 `30720000` 不同**）；`mem_info_gtt_total=125,829,120,000 B` = **125.83 GB = 117.19 GiB**；当前 `gtt_used=24.6 GiB` | ★ **不满足上游 `setup` 的 ≥130 GB（十进制）检查**；**换算后 133.17 GB 仅 124.0 GiB，未超 128 GiB**（见 D4 口径澄清） |
| UMA VRAM | `mem_info_vram_total=4 GiB` | 上游参考机 512 MB；系统 RAM 少 ~3.5 GiB（记录，不改 BIOS） |
| 磁盘 | `/`（`/data`/`/opt`/`/home` 同 fs）1.8 T，**可用 944 GB** | ✅ 装 107 GB 包后仍余 ~830 GB |
| ROCm | 默认 `/opt/rocm` → **7.2.4**；另有 **`/opt/rocm/core-10.0`（10.0.0，46 个 `amdrocm-*` 包）**（StrixFold 期遗留） | ★ **没有 10.2**；两棵树均为既有基线，安装前后对账须**都不变** |
| docker / 容器 | `docker active`；容器 `halogen`（`ghcr.nju.edu.cn/peonist-ai/halogen-flash-server:0.20.7`，Up 7 days）；镜像 2 个 / 11.35 GB | 保留不删；加载前先停 |
| 端口 | `127.0.0.1:8080`、`127.0.0.1:8731` 在听；**8790 空闲**；18080 无监听 | 8790 需登记；最终可改绑 8080 |
| 桌面会话 | ★ **gdm active + GNOME 会话（tty2）在跑**（`gnome-shell`/`missioncenter`/`update-manager`） | ★ **C 非 headless**；上游明确要求运行期不要桌面会话（见 D6） |
| 锁页 / 电源 | `memlock` soft=hard=**15.9 GB**（B 为 unlimited）；无 `platform_profile`；governor=`performance` | 记录；若 `hipHostMalloc` 失败再调 `limits.conf` |
| 网络出口 | **GitHub / raw.githubusercontent 超时（000）**；`hk.gh-proxy.com` 302 可用；`gh-proxy.com` / `ghfast.top` 超时；**hf-mirror API 可达**；`stable.repo.amd.com` **≈13–104 B/s** | ★ 引擎/运行时/权重**都不能假设 C 直连下载**（见 D1/D5） |
| 下载组件 | **C 无 `/etc/lm-download`、无 `lm-download@.service`、无 aria2c、无 `hf` CLI**（B 站有 unit + aria2c） | ★ P3「走既有 `lm-download@`」在 C **落空**，须补装或改由 B 中转（见 D5） |
| 其它 | `~/tfp` 残留 1.3 GB（StrixFold 期）；`~/venvs/tfp-inputs`；`zig` 已装；`python3 3.12.3`；`sudo -n` 可用；无 `/var/tmp/halo-gpu.lock` | 记录；`~/tfp` 可择机清理 |

5. **ds4 已卸载（E1，2026-12-21 用户告知）**：本集群 ds4 框架已整体卸载；且 [对比调研 §5.6](../docs/research/2026-12-20_Mistral-95B与Qwen3.8-Flash-Next对比调研.md) 已裁「不重装」⇒ **第四后端候选只剩 Crucible**。

### 根因

本集群现役三轴（StrixFold / halogen / llama RPC）各自绑定了「一个模型族 + 一个引擎 + 一套配方」，**没有可复用的第四后端承载位**；同时 halogen 是闭源容器 + 私有 `.hgn`（供应链不可审），而 GLM 的双机 RPC 占住 A/B 两站。Crucible 是**唯一同时满足**「gfx1151 原生、Apache-2.0 可审、覆盖 Qwen3.8/GLM/Nano 三族、有同芯片实测」的候选 ⇒ 必须显式立项并划定准入/回滚边界，否则会以「手工装一套」的形态漂移到管理面之外（同 ADR-0018 的根因）。

---

## 决策（Decision）

### D1. **引入** Crucible 作为 gfx1151 **第四推理后端**（立项）

- 引擎：`jaedync/crucible-strix-halo`，**pin tag `v0.51.4`**（源码 tag 或预编译包 `crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz`，120.7 MB）；**不跟 `main`**。
- **投递路径（按 C 站 E1 实测校正）**：C 直连 GitHub / raw.githubusercontent **超时**，`gh-proxy.com` / `ghfast.top` 亦不可用 ⇒ **必须**经 **`hk.gh-proxy.com`** 取 tag tarball / release 资产，或由主控/他站代下后 `scp`；`curl raw.githubusercontent.com/.../install.sh | bash` 在 C **不可用**。
- **只能走预编译包**：C 站无 ROCm 10.2（仅 7.2.4 + core-10.0），源码构建需 10.2 编译器 ⇒ 本轮**不做源码构建**；预编译包解压即用，`./crucible setup` 负责引导。
- 后端名固定 **`crucible`**；在 [`ops/cluster_const.py`](../ops/cluster_const.py) 新增 **`CRUCIBLE_MODELS`** 配方（与 `CONTAINER_MODELS` / `DS4_PP_MODELS` / `STRIXFOLD_MODELS` 同构），登记别名、量化档、路径、端口、健康 URL、pin。
- 形态：**单站**（无多机 / 无 RPC）；**首选落点 C 站**（现役只跑 halogen 1M，替换面最小）。**不**并入 StrixFold 或 llama RPC 编排。

### D2. **分阶段授权**：本 ADR 通过只授权「影子阶段」

- **阶段 1（授权）**：P1 体检（只读）→ P2 安装（预编译包 + 私有运行时；`--service no`）→ P3 下载权重（C 需先补装/借用下载通道，见 D5）→ P4 影子起服（**端口 8790**，不改客户端，加载前停 halogen 并保持可回滚）。
- **阶段 2（另以证据为闸门）**：P5 质量对表 + P6 性能复测 → 全部达标且业务签字 → P7 切换（**Crucible 直接改绑 8080** / 登记回写）。
- **前置门槛（新增，来自 C 站实测）**：① **GTT ≥ 130 GB**（上游 `setup` 检查；C 现状 125.8 GB 不达标，须按 D4 处理）；② **运行期停桌面会话**（C 有 gdm/GNOME）；③ **私有 ROCm 10.2 运行时可得**（C 从 AMD 仓下载被限速，须代下/投递）。
- 步骤细节以 [迁移方案](../docs/2026-12-21_C站Crucible迁移方案.md) 为准；本 ADR 只定边界与判据。

### D3. 端口与安全边界（**硬约束**）

- **只绑 loopback**：`127.0.0.1`；**不得** `0.0.0.0`（上游服务默认无 TLS / 无 key）。
- **影子期端口 8790**（C 实测空闲），登记 [`inventory/ports.yaml`](../inventory/ports.yaml)（`scope: [C]` · `bind: 127.0.0.1` · `mode: on_demand`）。
- **切换期端口 = 8080**：P7 时让 Crucible **直接监听 8080**（`--port 8080`）—— 与 halogen 同站互斥，halogen 停掉后 8080 本就空闲，**不需要** `systemd-socket-proxyd`（避免新增常驻单元）；`ports.yaml` 的 8080 条目 `owner` 增 `crucible`。**同一时刻 8080 只能有一个占用者**（`rpc_check --only ports` 必须 PASS）。
- 跨机访问一律 **SSH 隧道**（同 halogen 的既有做法）。

### D4. 运行时隔离：**私有 ROCm 10.2**，不动系统 ROCm；**GTT 需先达标**

- **私有运行时**：`./crucible setup`（v0.51.4 无 `--private-runtime` 开关，**默认就装** pin 死的 ROCm 10.2）从 `stable.repo.amd.com` 下载 `rocm_sdk_core-10.2.0-py3-none-linux_x86_64.whl`（**480,115,833 B**）并解出 19 文件（16 运行时 + 3 license，≈134 MiB）到 **`~/.local/share/crucible/rocm-runtime`**（XDG 数据目录，不落系统、不改 dpkg）。★ **2026-12-22 实测 C 单流 3.35 MB/s**（早先「13–104 B/s」的旧读数不再成立）⇒ `setup --yes` 直接下完；`runtime.json` 记 `rocm 10.2 / hip 7.17.26434 / files 19`。**不得**改系统 ROCm 充当 10.2。
  - ★ **P2 已执行（2026-12-22 10:40–10:45，E1）**：引擎包经 `hk.gh-proxy.com` + `aria2c -x16` 下完（单流 curl 仅 22 KB/s；120,686,792 B，sha256 `8389911d…` 校验通过）；**扁平包**（`crucible` + 6 个 `libcrucible_*.so` + `manifest.json`）解压到 `~/crucible`（**不可** `--strip-components=1`）；`./crucible setup --yes --no-update-check` 装完私有运行时；`./crucible version` = 0.51.4；`setup --check` 全绿（`Host 128 GB / MemTotal 121.5 GiB`、`KFD gfx1151`、`GTT 133.1 GB (ok)`、`NVMe 27 C (ok)`、`ROCm runtime: private (state=current, version=10.2)`、6 插件）；`./crucible models` 列 6 族全 `FITS yes`（三包 `CACHED no`，P4 用路径 serve）；**无 systemd unit 被创建**；系统 ROCm 两树不变（`/opt/rocm`→7.2.4、`/opt/rocm/core-10.0` 在、dpkg `rocm=52` / `amdrocm=46`）。
- **系统 ROCm 对账基线 = 两棵树**：默认 `/opt/rocm` → **7.2.4** + `/opt/rocm/core-10.0`（10.0.0，46 个 `amdrocm-*` 包）。安装前后 `ls -d /opt/rocm*`、`dpkg -l | grep -c rocm`、`dpkg -l | grep -c amdrocm` **都必须不变**。
- ★ **GTT 门槛（新增，潜在阻断）**：上游 `setup` 检查要求 `mem_info_gtt_total ≥ 130 GB`（**十进制 GB**；参考机 `amdgpu.gttsize=126976 ttm.pages_limit=32505856` → 126976 MiB = **133.17 GB = 124.0 GiB = 128 GiB 的 96.875%**）。**C 现状 125,829,120,000 B = 125.83 GB = 117.19 GiB**（`gttsize=120000` / `pages_limit=32000000`，后者折 122.07 GiB，**非约束项**）**不达标，差 7.34 GB / 6.81 GiB** ⇒ 二选一（需 Scott 裁）：
  - ★ **口径澄清（2026-12-21 复查）**：**不存在「GTT 大于 128 GB 物理内存」的矛盾**——① 上游 133.17 GB 是十进制，换算 **124.0 GiB < 128 GiB**（`gttsize` 单位是 MiB，而 `setup` 比的是字节）；② GTT 是 **GPU 侧映射窗口 / 记账上限（GART aperture）**，非预留：页表按需建立、物理页在访问时才从统一内存池分配，故**允许略大于物理可用**（C 现网 `gtt_total` 117.2 GiB 而 `gtt_used` 仅 24.6 GiB 即证）；改造成本仅 GART 页表 ≈ 32,505,856 × 8 B ≈ **248 MiB** RAM。⇒ 该门槛是「**平台别把统一内存吃掉太多、窗口要覆盖模型足迹**」的**代理指标**，**不是**「需要 130 GB 可用内存」。
  - ★ **真正的阻断是足迹，不是形式门槛**：改成 124 GiB 后 **GTT（124 GiB）> C 的 `MemTotal`（121 GiB）**，属有意 overcommit ⇒ **「GTT 达标」≠「装得下」**。故本 ADR 另立**门槛二（实际足迹）**：权重 **100.0 GiB**（107.4 GB 十进制）+ KV/scratch ≤ `MemTotal` 121 GiB − 安全余量（建议 ≥8 GiB）⇒ **P1 记录、P4 启动日志复核**，超限即回退至 (b)。这也使「运行期停桌面会话」在 C 站由建议升为**硬前置**。
  - ★ **上游为什么是 `126976` / `32505856`（2026-12-22 复核：E3 原文 + E1 三站实测）**：
    - **两个数是同一个 124 GiB 的两种单位写法**：`amdgpu.gttsize` 以 MiB 计 ⇒ 124 × 1024 = **126,976 MiB**；`ttm.pages_limit` 以 4 KiB 页计 ⇒ 124 GiB ÷ 4 KiB = 124 × 262,144 = **32,505,856 页**。二者都 = **133,143,986,176 B（133.14 GB）**。**必须同时设**：前者是 GTT 映射窗口上限，后者是 TTM 页池上限，只改一个会被另一个卡住（A/B 现状也是成对的 `120000 MiB ↔ 30,720,000 页` = 117.19 GiB）。
    - **为什么是 124 而不是 128**：上游 QUICKSTART 原文「The GPU can then use **about 124 GiB of the 128 GiB**」「The 4.05 pack with 4 long sessions needs most of the 128 GB」。128 − 124 = 4 GiB 的构成 ≈ **0.5 GiB UMA carveout（参考机 BIOS 设 512 MB）+ ≈2.5 GiB 内核/固件保留 + ≈1 GiB OS 余量**（E1 反算：B 站 512 MB carveout → `MemTotal` 124.95 GiB；128 − 0.5 − 2.55 = 124.95，吻合）。
    - **门槛为什么是 ≥130 GB**：130 GB（十进制）= 121.07 GiB，卡在 120000 MiB（117.19 GiB = 125.83 GB，**不过**）与 126976 MiB（133.14 GB，**过**）之间；能过检的最小 `gttsize` 是 **124,000 MiB = 130.02 GB**。即门槛的设计意图 = 「把窗口拉到 ~124 GiB 量级」，不是「需要 130 GB 物理内存」。
    - **上游参考机的另两项口径**（QUICKSTART Step 2 原文）：「The test machine also has `amd_iommu=off`, and the GPU memory (UMA frame buffer) in the firmware setup is set to **512 MB**. All reference runs used those two settings.」⇒ C 站 `amd_iommu=off` 已具备；**UMA carveout 与参考机不同**（见下）。
    - ★ **C 与 A/B 的 BIOS 差异（历史文档有载）**：C = 影核 R1 Plus（AMI BIOS 1.09 / 2026-05-18，GPU 子系统 `2014:801d` ODM 公板），**BIOS 最小 carveout 仅 1G、无 512M 档**；2026-09-08 排障定案 **UMA 必须设 4G**（1G 档 → SVM page fault；Auto=64G → HIP 池仅 61G；4G 档两者兼优）——见 [C站硬件身份与BIOS更新源分析_20260908](../docs/C站硬件身份与BIOS更新源分析_20260908.md) §2/§5。C 的 `amd_iommu=off` + `ttm.pages_limit=32000000` 也是那次排障按 jstormes/StrixHalo 建议加的（同文 §6.3），后未回退。A/B = AMD 原厂 `1002:0124` + carveout **512 MB**（[2026-12-14 三站内核评估](../docs/2026-12-14_三站内核与系统版本升级评估.md) §2.6 记 BIOS A 1.02 / B GTRPR07 / C 1.09，且「BIOS 会改变 USB4 训练 / GTT 行为，没坏不动」）。
    - **三站实测（2026-12-22，E1）**：B（GTR Pro）carveout 512 MiB → `MemTotal` **124.95 GiB**、`gtt_total` 117.19 GiB、cmdline `gttsize=120000 pages_limit=30720000`；C（影核 R1 Plus）carveout **4 GiB** → `MemTotal` **121.50 GiB**、`gtt_total` 117.19 GiB、cmdline `gttsize=120000 pages_limit=32000000 amd_iommu=off`（`pages_limit` 122.07 GiB 高于 `gttsize`，**非约束项**，系 2026-09-08 排障遗留）；A 本次 ssh 超时未取到（历史同 B）。⇒ **C 比 B 少 3.47 GiB ≈（4 GiB − 512 MiB）**，是 carveout 差异的直接结果。
    - ★ **结论**：C 改成 126976/32505856 后**窗口 124 GiB > `MemTotal` 121.50 GiB**（overcommit 2.5 GiB），`setup` 的 ≥130 GB 能过，但**物理天花板仍是 121.50 GiB** ⇒ **门槛二（足迹 ≤ 121.5 − 8 = 113.5 GiB）才是真闸门**。理论上也可设 `gttsize=124000 / pages_limit=31744000`（121.09 GiB = 130.02 GB，刚好过检且不超 MemTotal），但余量仅 0.02 GB 且偏离上游参考口径 ⇒ **不采纳，仍用上游值**。
  - **(a) 推荐**：P1 后改 C 站 GRUB `GRUB_CMDLINE_LINUX_DEFAULT` 为 `amdgpu.gttsize=126976 ttm.pages_limit=32505856`（保留 `amd_iommu=off` 等其余参数）+ **重启**；属系统级、需维护窗与用户确认；会打破「三站 gttsize 一致 120000」的手册口径 ⇒ 须同步改手册/调研基线，并复验 halogen/llama 在 C 上不受影响；保留旧 boot entry 作回滚。
  - **(b) 不改内核**：只能降级到上游 96 GB 机指引的 **3.05 bpw 包 + 2×262k 会话**（与 D5「用 4.05 高质量档」冲突，须重裁），或跳过 `setup` 检查手工 `serve`（**未验证，不推荐**）。
  - ★ **P0-7 裁决（2026-12-21，Scott 选「(a)」，但 GRUB 暂不动）**：**方向 = (a)**（改 `amdgpu.gttsize=126976 ttm.pages_limit=32505856` + 重启），**执行时点推后**——**先把 P3 权重下载做完**，再择维护窗改 GRUB。依据：**下载权重不占 GTT、不需要停 halogen、也不依赖 `setup`**；而 `setup` 的 ≥130 GB 是硬检查，GRUB 未改前必然被拒 ⇒ **P2 安装必须排在 P0-7(a) 执行之后**。**执行顺序据此调整为：P1 体检 → P3 下载 → P0-7(a) 改 GRUB + 重启 → P2 安装 → P4 影子 → P5/P6/P7**。
  - ★ **P0-7(a) 已执行（2026-12-22 10:20，E1）**：Scott 令「好的，执行吧」→ 已改 C 站 `/etc/default/grub` 为 `GRUB_CMDLINE_LINUX_DEFAULT="quiet splash amdgpu.gttsize=126976 ttm.pages_limit=32505856 amd_iommu=off"`（备份 `grub.bak-crucible-20261222`）并 `update-grub`。**实测结果**：`uname -r` = 6.17.0-40-generic；`mem_info_gtt_total` = **133,143,986,176 B（133.14 GB ≥ 130 GB）**；`gtt_used` = 18.6 MB；`MemTotal` = 121.50 GiB；`iommu_groups=0`；docker active；三包文件完好。★ **踩坑**：C 的 `GRUB_DEFAULT`（裸 id / 标题路径 / `1>2` 三种写法）在重启时**均被忽略**，GRUB 恒落 entry 0（`Ubuntu` → 7.0.0-31）；临时调试钩子证实 boot 时 `default=1>2` 已正确设置仍选 entry 0（E4：GRUB 2.12 子菜单 default 解析问题，未深究）；`grub-reboot "1>2"`（写 `next_entry`）可正确进 6.17.0-40 ⇒ 内核与参数本身无问题。**处置**：新增 `/etc/grub.d/09_pinned_kernel` 置顶 menuentry（固定 `vmlinuz-6.17.0-40-generic` + 新 cmdline）+ `GRUB_DEFAULT=0`，此后即使 default 被忽略，回退 entry 0 也是 6.17.0-40。回滚：恢复 `grub.bak-crucible-20261222` + 删该脚本 + `update-grub`。
- **其它实测差异（记录，不改）**：C 的 `memlock` soft=hard=**15.9 GB**（B 为 unlimited）——若 `hipHostMalloc`/锁页失败再调 `limits.conf`；C 的 UMA VRAM **4 GiB**（上游参考 512 MB）⇒ 系统 RAM 少 ~3.5 GiB。
- **禁用 `./crucible update` 自动更新**；升级走「影子新 tag → P5/P6 复测 → 切」，失败自动回滚。
- 前置：`GLIBC ≥ 2.36`（C 已确认 **2.39**）。

### D5. 量化档策略（**按质量选，不按省内存选**）

| 目标模型 | 采用档（**HF revision / 分支**） | 盘占用 | 明确不用 |
|---|---|---:|---|
| **Qwen3.8-Flash-Next**（阶段 1/2） | **`4.05bpw_h6_ng6`** 分支（commit `55a732e0…`；默认高质量档） | **≈107.4 GB**（9 分片 67.7 + ngram 39.04 + vision 0.56 + 配置） | `3.05`（更快但质量更低）、`4.18`（**同质量、更慢、更占盘**） |
| **GLM-5.3-Flash**（阶段 2，排班不并存） | **`sc_2.60bpw`** revision | 101.437 GiB（下载 108.92 GB） | `sc_2.32bpw`（91 GB，更激进压专家） |
| **NemoChonk Nano（★ 阶段 3，已裁纳入 · P0-9=甲）** | 原生 checkpoint `mistralai/NemoChonk-Nano-95B-A7B-Preview` @ **`9cd610c3`**（**载入期打包 4.41 bpw**，保留 MXFP4 码 + Q4/Q5/Q6 dense，**非二次量化**） | **63.3 GB**（4 片，单片 <50 GB）· **驻留 ≈52 GiB** | GGUF 的 `IQ2_*` / `Q2_K` 档（压专家不提速只掉质）；**`Q3_K_XL` GGUF**（44.20 GB，属 llama.cpp 路线） |

- **revision 必须钉死**：`turboderp/Qwen3.8-Flash-Next-exl3` 的量化包是**分支**（`4.05bpw_h6_ng6` → commit `55a732e0c4c3d4614bc42b68493bb930d9b02c0a`），不是 `main` 下子目录；下载 URL 形如 `https://hf-mirror.com/turboderp/Qwen3.8-Flash-Next-exl3/resolve/4.05bpw_h6_ng6/<file>`。最大单文件 **39.04 GB**（`ngram_embedding.safetensors`），**全部 <50 GB** ⇒ 常规 HTTP 可，但该仓带 `xetHash`（Xet 仓库）⇒ hf-mirror 无 Xet 端点，优先 aria2c 分段。
- **下载通道（按 C 实测校正）**：C 站**无 `lm-download@` / 无 aria2c / 无 `hf` CLI**（B 站有 unit + aria2c；`cluster.py models fetch` 对 C 会报 `UNIT_MISSING`）⇒ P3 三选一：① 从 B 站复制 `lm-download@.service` + 装 aria2c 到 C（把下载纳入既有闸门）；② **B 站下载后 LAN rsync 到 C**（B 磁盘余 513 GB，可容纳 107 GB）；③ 装 `huggingface_hub` 用 `hf download`（单流慢，兜底）。落盘 `/data/models/exl3/Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6/`，逐文件核对 size + sha256。
  - ★ **P0-8 裁决（2026-12-21，Scott 选「甲」= 上面的 ①）**：在 C 站**补装 `aria2c` + 复制 B 站的 `lm-download@.service` + 建 `/etc/lm-download/tasks/`**，把 C 纳入既有下载闸门，之后一律用 `cluster.py models fetch --station C` 下发，**不再手工 curl/wget**。一次投入可复用于 Qwen 107.4 GB、Nano 63.3 GB、GLM 108.92 GB 三包。
    - **已实施（E1）**：C 装 `aria2 1.37.0+debian-1build3`；unit 467 B（与 B 同内容）+ `daemon-reload`；tasks 目录就位。
    - ★ **代码缺口（已修，属本 ADR 授权范围内的必要改动）**：`_fetch_plan()` 原把 URL 硬编码 `resolve/main/`，而 EXL3 包在**分支**上 ⇒ 全量 404。已增 **`--revision`**（缺省 `main`，向后兼容），并在 tasks env 里记 `# revision:`。**未新增并列脚本**（遵循 ADR-0004）。
    - **实测口径**：单任务 8 MiB/s → 6 任务 27 MiB/s → 11 任务 24 MiB/s（≈205 Mbps）⇒ **瓶颈是 C 出口链路**，不是在跑的任务数；107.4 GB ≈ 72 min。
- **同站互斥**：Qwen 4.05 与 GLM 2.60 相加超过 GTT 117.2 GiB ⇒ **C 站一次只跑一个包**；GLM 用「分时段/分用途」排班，不并存。
- ★ **P0-9 裁决（2026-12-21，Scott 选「甲」）**：Mistral 5 Nano **正式纳入为阶段 3** —— **按需 `serve`、用完即停，不占 Qwen/GLM 的生产时段**（C 站同刻只驻留一个包）；**业务用途授权 = 推理 / agent 执行器**，**明确不做事实检索 / 知识库**（依据：AA v5.0.2 总分 35.7 > Qwen3.8 的 28.2，但 **AA-Omniscience 准确率 19.7 < 23.5**、非幻觉率 82.4）。加载前置：P1–P4 主链路完成且门槛一/二已过；★ **Nano 足迹 ≈52 GiB 不触发门槛二（足迹），但不免除门槛一**（`setup` 的 ≥130 GB 是装机期一次性检查）。

### D6. 验收门（**切换前必须全过**，口径必须本站同 prompt）

- **环境前置（P4/P6 前）**：GTT ≥130 GB 已生效（见 D4）；**临时停桌面会话**（C 实测 `gdm active` + GNOME 会话；上游明确 *"Do not run a desktop session or other large programs while the server runs"*）——`sudo systemctl stop gdm`（可逆，重启恢复），并在记录里写明；否则内存与基准都会失真。
- **质量（P5）**：Q1 中文长文 ≥4K **无复读/无语言漂移**；Q2 代码/工具调用参数解析率 **100%**；Q3 10 条固定问答与 halogen 逐题对照并记录（不设阈值，只记录 + 业务签字）。
- **性能（P6，本站通过线）**：decode C=1 ≥ **68** tok/s；prefill @8K/32K ≥ **1,600** tok/s；C=8 聚合 ≥ **140** tok/s；`/v1/models` 与 `/v1/messages` 双面 200；无 swap 增长；`free -g` 可用 ≥ **25 GiB**。
- **口径记录（必须写进验收附件）**：上游参考 = Arch Linux 7.2.11 + 120 W sustained / 140 W boost + headless + 512 MB UMA；C = Ubuntu 6.17 + 无 `platform_profile`（governor `performance`）+ GNOME 已停 + 4 GiB UMA ⇒ 差异必须注明，**禁止跨口径引用**。
- **量化代价必须书面化**：5.53 bpw → 4.05 bpw 的下降是**已知且预期**的；P5 的产出是「是否越过业务红线」，不是「是否下降」。

### D7. 回滚与 halogen 保留（**halogen 不删**）

- **保留**：halogen 容器（`0.20.7`，1M/4 slots/KV8）、镜像 digest、`.hgn` 权重（`/data/models/hgn` 231 GB 在盘）、`CONTAINER_MODELS["qwen3.8-flash-next-1m"]` 配方**全部保留不删**。
- **回滚路径**（目标 < 5 分钟，**无 systemd 常驻服务**）：停 Crucible（`cluster.py unload` 或 `pkill -f "crucible serve"`）→ `cluster.py load qwen3.8-flash-next-1m-c` → 冒烟 rc=0。
- **回滚触发**（任一即回滚）：质量红线失守；decode < 68 或 prefill < 1,600；观察期（建议 7 天）内 OOM/崩溃 ≥ 2 次或 swap 持续 > 1 GiB；上游破坏性变更无法 pin 住。

### D8. 管理面归属（ADR-0004）与**常驻禁令**

- 纳入唯一管理面 `ops/cluster.py`：`BACKENDS` 增 `crucible`，`load` / `unload` / `status` 走既有子命令，**默认 `--plan`、`--go` 才动手**；`cluster_web.py` 同源可见。
- ★ **不安装 systemd 常驻服务**：ADR-0004 零自加载/不自建常驻；同 StrixFold「不自建 systemd 常驻」先例。★ **实测 v0.51.4 的 `setup` 没有 `--service` 开关、也不会装 unit**（`systemctl list-unit-files | grep -i crucible` 为空）——main 分支 QUICKSTART 里的「`--service no`」是文档漂移；按需起停由 `cluster.py` 负责；若未来确需开机常驻，须另立 ADR 修订 ADR-0004/ADR-0015 的受控常驻例外清单。
- **不新增并列脚本**（`scripts` 断言）；`infer-unload` 的 kill 白名单须增 `crucible` 进程名（否则互斥回收不掉，参照 ADR-0018 的教训）。
- 实施若跨多轮，先在 `inventory/models.yaml` 与 `inventory/ports.yaml` 落条目，再改代码；门禁 `--only models,ports,engine,backend` 必须 PASS。

### D9. 许可与供应链边界（**如实标注，不假装已受控**）

- 引擎 **Apache-2.0**；Qwen3.8 权重 **Qwen Community License 1.0**；GLM 权重 **MIT**；Mistral 权重（如未来用到）**Mistral 5 Open-Weight**（自用不触发 MaaS / 10 亿美元条款）。
- **bus factor 高**：159 ★、单作者主导、11 open issues、自述 *"research software for one GPU architecture"*、2 天一个版本 ⇒ 本地保留 v0.51.4 源码 tar 与预编译包；**「已纳管」≠「已合规」**；本 ADR **不**为生产 SLA 背书。

### D10. ★ 最终裁定：Crucible Qwen3.8-Flash 4.05bpw **暂不取代 halogen**（2026-12-22，Scott）

- **裁定**：Crucible Qwen3.8-Flash（EXL3 4.05bpw）**暂不取代** C 站现役 halogen `qwen3.8-flash-next-1m`；halogen 继续作为 C 站生产模型；Crucible 引擎与 GLM/Nano 模型留 C 站作**按需试验档**（不占生产时段、无 systemd 常驻）。
- **依据（E1，2026-12-22；详表见迁移方案 §13）**：
  - **P6 未过本站通过线**：prefill @12K **1,478–1,486 t/s**（<1,600，−7.6%）、C=8 聚合 **128.68**（streams=8，<140，−8%）；P6b 已排除 `CRUCIBLE_PLE_HOST=1` 因素（无 PLE_HOST 时 prefill 1,486 ≈ 1,478、decode 88.6 ≈ 89.5），差距归因 C 站平台口径（ODM 板 / UMA 4G / 无 `platform_profile`）或上游版本口径。
  - **真实同题面吞吐未占优**：domain_matrix 20 题（同日、同题面、temp 0）Crucible Qwen 单流 decode 中位 **42.5** / 均值 46.0 t/s，低于 halogen 的 **61.0** / 63.0 t/s（20 题总墙钟 93.6 s vs 74.9 s，慢约 25%），与 P6 受控值 74.6–89.5 不一致。
  - **1M ctx 在 C 站不成立**：Qwen3.8 原生 `max_position_embeddings=262144`；>262,144 需 `CRUCIBLE_ROPE_MODE=yarn:4/auto:4`（上游标 **TEST ONLY**、禁 `--state-dir`）；C 站 1M 准入估算 **136.0–136.6 GiB > 119.0 GiB 预算**（q8 KV 仍 124.7 GiB）；当前仅 262,144×4（plain），而 halogen 现役 **1M/4 slots/KV8** 已生产验证。
  - **质量**：domain_matrix 20 题 9 优 / 9 良 / 2 及格（B1、D2）vs halogen 11/8/1（B1）；fail=0、幻觉=0 —— 无红线但略降（4.05 vs 5.53 bpw 量化损失已知）。
- **处置（2026-12-22，E1）**：
  - 停止 C 站 Crucible（`pkill -f "crucible serve"`；8790/8080/8731 均无监听；MemAvailable 119 GiB、`gtt_used` 47 MB；gdm active）；
  - 恢复 halogen：`python ops/cluster.py load qwen3.8-flash-next-1m-c` → READY（`halogen-qwen3.8-flash-next` 0.20.7、`context=1048576`、`kv_pool_positions=1048576`）；
  - **Qwen 4.05bpw 模型冷存至 `E:\LLM Model\Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6`**（24 文件 / 107,463,530,810 B；size 全对 + sha256 24/24 OK，清单 `E:\LLM Model\cold-archive-20261222.sha256`）；**C 站源目录已删除**（2026-12-22，释放 101 GiB，`/data` 余 779 GB；冷存为唯一主档）；
  - GLM-5.3-Flash `sc_2.60bpw` 与 Nano `9cd610c3` 保留在 C 站（未冷存）。
- **重审触发**：上游修复 prefill/C=8 或 C 站平台调优后复测过线；业务确认不需要 1M 且接受 4.05bpw 质量；上游 YaRN/内存支持变化。

---

## 考虑的替代方案（Alternatives Considered）

| # | 方案 | 否决理由 |
|---|---|---|
| 甲 | **维持 halogen，不引入** | 现役 Qwen3.8 为 58.16/54.25、4 slots ≈95；Crucible 上游 81.31/77.44、C=8 176（E3）⇒ 放弃 +40% decode / +85% 并发；且 halogen 闭源容器 + 私有 `.hgn`，供应链不可审 |
| 乙 | **llama.cpp Vulkan 平行构建**跑 Qwen3.8 / GLM | 现役 `master-d521ac52` 不含 `nemochonk`（PR #35028/#35052 12-17/18 才合入），需平行构建；Vulkan/RDNA 无公开验证；缺 Crucible 那样同芯片实测与五族覆盖；**保留为 Vulkan 冒烟失败时的退路** |
| 丙 | **重装 DwarfStar / ds4** | 已裁「不重装」（对比调研 §5.6）：对现役三轴增量全负（DS 79.9 vs 16.6、GLM 19.4 vs 11.9）；要整机装 ROCm 10.0（key 不可验签）+ 每次升级重打 1 行补丁 + 专属 GGUF；且本集群已卸载 |
| 丁 | 用**同名 Grimvane Crucible** | CUDA-only Python 引擎，仅支持 Llama/Phi/Gemma dense、量化仅 F16/Q8_0/Q4_K_M/Q4_0、射程 ≤30B ⇒ **结构性跑不了** Nano/Qwen3.8/GLM 这类 MoE（对比调研 §5.8.4 已纠错） |
| 戊 | **不替换、C 站旁挂 Crucible 与 halogen 并存** | 同站互斥：halogen 1M/4 slots ≈100 GiB + Crucible Qwen 4.05（≈63 GiB 权重 + KV）> GTT 117.2 GiB ⇒ 装不下，且违反本仓「禁止同站叠加加载」纪律 |
| 己 | **先在 A/B 铺开三站** | A/B 现役是 GLM RPC 与 StrixFold 生产；先单站 C 验证（替换面最小、回滚成本最低），三站推广另裁 |

> 另：**推迟到上游更成熟再立项**不采纳 —— v0.51.4 已发、有 tag/预编译包、指标可复测；但「pin tag + 禁自动更新 + halogen 保留」正是对该风险的缓释。

---

## 后果（Consequences）

**正面**

- 集群获得第四后端承载位：Qwen3.8 有 +40% decode / +85% 并发的实测预期，GLM 有望**单机替双机**并释放 A/B；
- 引擎 Apache-2.0 可审，且自带私有 ROCm 10.2 ⇒ **不污染系统 ROCm**、不触碰 StrixFold / llama 栈；
- 与 ADR-0014 / ADR-0018 同构：有配方、有端口真值、有门禁、有回滚，不会漂移到管理面外。

**代价 / 风险**

- **质量下降是必然**：Qwen 5.53 → 4.05 bpw、GLM ≈3.9 → 2.60 bpw；须 P5 同 prompt 复测 + 业务签字；
- **上游数字 ≠ 本站数字**：所有「81.31 / 2,193 / 28.72」都是上游 120 W profile 自测，本站必须按 D6 通过线复测后才可引用；
- **bus factor / 快迭代**：单作者、2 天一个版本 ⇒ 必须 pin tag、本地留档、禁自动更新；
- **服务面无鉴权**：只能 loopback + SSH 隧道；接入前须加固；
- **同站互斥**：C 站一次只能跑一个包（Qwen 或 GLM），GLM 替换须排班。

**中性 / 需要后续行动**

- `inventory/models.yaml` / `ports.yaml` 新增条目；`cluster_const.py` 增 `CRUCIBLE_MODELS` + `BACKENDS`；`infer-unload` / `load-gate` 白名单增 `crucible`；
- `cluster.py` 的 `containers` 与 `unload` 需感知 Crucible 进程（否则互斥回收不掉）；
- 阶段 2（GLM）与三站推广均需另附证据后再议。

---

## 验证（Validation）

### 已有实证

| 依据 | 来源 | 状态 |
|---|---|---|
| 上游 v0.50.0 五族 sweep（Qwen3.8 81.31/77.44、2,193@16K；GLM 28.72/687；Nano 78.2/2,515） | Crucible README / docs/BENCHMARKS.md（E3） | ⚠️ 上游自测，**未在本集群复现** |
| 引擎层无损门禁（`0.0000 nats KLD` / bit-exact / `CRUCIBLE_EXACT=1`） | Crucible docs/BENCHMARKS.md（E3） | ⚠️ 上游自述 |
| **C 站环境实测（2026-12-21）**：Ubuntu 24.04.5 / 6.17.0-40 / glibc 2.39；MemTotal 121 GiB、可用 90 GiB；GTT 125,829,120,000 B（117.2 GiB，`gttsize=120000`/`pages_limit=32000000`）；VRAM 4 GiB；盘余 944 GB；ROCm 7.2.4 + core-10.0（46 包）；docker active + halogen 0.20.7（1M/4 slots/KV8，RSS 89 GiB）；8080/8731 在听、8790 空闲；gdm active；memlock 15.9 GB | 本会话 ssh 只读探测（E1） | ✅ |
| **C 站出口实测（2026-12-21）**：GitHub / raw 超时；`hk.gh-proxy.com` 302 可用；hf-mirror API 可达；`stable.repo.amd.com` ≈13–104 B/s；C **无 `lm-download@`/aria2c/hf**（B 有） | 本会话 ssh 只读探测（E1） | ✅ |
| **上游 `setup` 检查**：`mem_info_gtt_total ≥ 130 GB`；参考机 `amdgpu.gttsize=126976 ttm.pages_limit=32505856`；运行期不要桌面会话 | Crucible docs/QUICKSTART.md（E3） | ⚠️ 上游文档；**C 现状不达标** |
| Qwen 4.05 包 = 分支 `4.05bpw_h6_ng6`（commit `55a732e0…`），9 分片 + ngram 39.04 GB + vision 0.56 GB，最大单文件 39.04 GB | hf-mirror API 实查（E3） | ✅ 已核 |
| ds4 已卸载、对比调研裁「不重装」 | 用户告知（E1）+ 对比调研 §5.6 | ✅ |
| 量化档体积与定位（3.05/4.05/4.18；2.32/2.60） | Crucible QUICKSTART / GLM5.md（E3） | ⚠️ 上游文档 |
| **Nano 原生 checkpoint**：HF `mistralai/NemoChonk-Nano-95B-A7B-Preview` @ `9cd610c3`，4 片 ≈63.3 GB；载入期打包 4.41 bpw（MXFP4 码 + Q4/Q5/Q6 dense）；vision 3.34 GB；MTP-5/3；`--lookup 7`；`--ctx` 按 1,048,576 均分 | Crucible `docs/NEMOCHONK_DESIGN.md`（pin `9cd610c3`，E3） | ⚠️ 上游文档；**63.3 GB 已列入盘位预算，未下载** |

### 待验证项（阶段 1/2 的闸门）

- [ ] **P1 体检**：`GLIBC ≥ 2.36` ✅（已确认 2.39）；内核参数/GTT 记录；盘 ≥150 GB ✅（944 GB）；ROCm 两树对账基线；halogen digest；swap；**gdm 会话**；memlock；出口（hk.gh-proxy / hf-mirror / AMD 仓）；
- [ ] **GTT 决策（新）**：确认是否改 GRUB `amdgpu.gttsize=126976 ttm.pages_limit=32505856` + 重启（或降级 3.05 包重裁）；改后复核 `mem_info_gtt_total ≈133 GB` 且 halogen/llama 在 C 正常；
- [x] **P2 安装**（2026-12-22 10:45 完成，E1）：引擎包经 `hk.gh-proxy.com` + `aria2c -x16` 下载（sha256 `8389911d…` 通过）、扁平解压到 `~/crucible`；`setup --yes --no-update-check` 装私有 ROCm 10.2 到 `~/.local/share/crucible/rocm-runtime`；`setup --check` 全绿（GTT 133.1 GB ok、`ROCm runtime: private (state=current, version=10.2)`、6 插件）；`./crucible models` 6 族 `FITS yes`；`version 0.51.4`；**无 systemd unit**；系统 ROCm 两树不变（`rocm=52`、`amdrocm=46`）；
- [ ] **P3 下载**：先解决 C 无 `lm-download@`（补装 unit+aria2c 或 B 站中转）；`4.05bpw_h6_ng6` 逐文件 size/sha256 核对；
- [x] **P4 影子**（2026-12-22 10:55 完成，E1）：`systemctl stop gdm` → inactive；`CRUCIBLE_PLE_HOST=1 ./crucible serve /data/models/exl3/Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6 --port 8790 --streams 4 --ctx 262144 --conversation-cache-mib 0 --state-dir ~/.crucible-state --no-update-check`；`loaded 68.38 GB in 25.6 s`、`device free 47.35 GB`、`MemAvailable 47.1 GB（≈44 GiB）`、`gtt_used 79.5 GB`、swap 104 MB 不增长；`/v1/models` 200、`/v1/chat/completions` 200、`/v1/messages` 200；TTFT 116–139 ms；实测 decode **61.7–64.8 t/s**（默认采样，P6 再按统一口径复测）；**无 systemd unit**；8080/8731 未动；
- [ ] **P5 质量**：Q1/Q2/Q3 结论 + 业务签字；★ **Crucible 侧已测（2026-12-22，§6.1）**：Q1 中文长文 1887 字/CJK 0.86/重复块 0 ✅；Q2 工具调用 `get_weather` args 可解析 ✅ + `is_prime` 代码 compile 通过 ✅；Q3 10/10 正确；**待补**：halogen 同 prompt 基线（需重载 halogen）+ 业务签字；
- [ ] **P6 性能**：decode ≥68、prefill ≥1,600、C=8 ≥140（记录口径差异）；★ **已测（2026-12-22，§7.1）**：decode C=1 贪心 89.5 / 采样中位 74.6–77.2 ✅；**prefill 1,455–1,487 ❌**（<1,600）；**C=8 128.68（streams=8）❌**（<140）；P6b 已排除 PLE_HOST（prefill 1,486 ≈ 1,478）；★ **2026-12-22 裁定：不切换（D10）**；
- [x] **P7 切换：不执行（D10 裁定暂不取代 halogen）**；回滚已实测：停止 Crucible → `cluster.py load qwen3.8-flash-next-1m-c` → READY（`context=1048576`）；
- [ ] 阶段 2（GLM `sc_2.60bpw`）：另附证据后再裁；
- [ ] 阶段 3（Nano `9cd610c3`）：★ **P0-9 已裁=甲（纳入，按需 load）**；判据 decode ≥70、prefill ≥2,000@16K、8 流 ≥160、KV 池 1M 不崩；用途限定推理/agent（授权已给）；**跑 Nano 不构成绕过 GTT 门槛的捷径**（`setup` 为装机期一次性检查）。

### 失效条件（何时重审本 ADR）

- 上游出现破坏性变更 / 仓库归档 / 超过 1 个月无提交；
- P5 质量红线失守且无法通过档位调整解决；
- P6 性能不达本站通过线（decode <68 或 prefill <1,600）；
- 观察期内 OOM/崩溃 ≥2 次或 swap 持续 >1 GiB；
- **GTT 门槛无法解决**（不改内核则 4.05 包不成立）；
- 业务不再需要 Qwen3.8 / GLM 的替换（前提消失）。

---

## 修订历史

| 日期 | 变更 |
|---|---|
| 2026-12-21 | 初始版本（proposed）：立项 + 阶段边界 + 端口/运行时/量化档/验收/回滚/管理面/许可边界 |
| 2026-12-21 | **v1.1**：按 C 站实测 + StrixFold 部署先例校正 —— ① C 站环境快照表（GTT 125.8 GB/117.2 GiB、VRAM 4 GiB、ROCm 7.2.4+core-10.0、gdm 在跑、memlock 15.9 GB、出口受限）；② **新增 GTT ≥130 GB 门槛**（C 现状不达标 ⇒ 改内核参数或降级 3.05 包，待裁）；③ D1 投递路径改 `hk.gh-proxy.com`/主控（C 直连 GitHub 超时）+ 只走预编译包；④ D3 切换期直绑 8080（去掉 socket-proxyd）；⑤ D5 钉 revision 分支 `4.05bpw_h6_ng6`（commit `55a732e0…`、文件清单/最大 39.04 GB）+ 下载通道按 C 无 `lm-download@` 校正；⑥ D6 加「运行期停 gdm」与口径记录；⑦ D7/D8 **不装 systemd 常驻服务**（`--service no`，遵循 ADR-0004） |
| 2026-12-21 | **v1.2**：★ **D4 GTT 口径澄清**（Scott 质询「128 GB 平台为何 GTT > 130 GB」）—— 确认 ① 上游 133.17 GB 为十进制 = **124.0 GiB < 128 GiB**，无矛盾（`gttsize` 单位 MiB，`setup` 比的是字节）；② GTT 是 GART 映射窗口/记账上限，**非预留**、允许略超物理可用（证据：C 现网 `gtt_total` 117.2 GiB 而 `gtt_used` 24.6 GiB；改造成本仅 ≈248 MiB 页表）；③ 该门槛为**代理指标**，**新增「门槛二：实际足迹」**（权重 100.0 GiB + KV/scratch ≤ `MemTotal` 121 GiB − 8 GiB），因改后 GTT 124 GiB > `MemTotal` 121 GiB 属有意 overcommit ⇒ **「GTT 达标」≠「装得下」**；④「停桌面会话」由建议升为 C 站硬前置 |
| 2026-12-21 | **v1.3**：★ **Mistral 5 Nano 纳入范围（阶段 3）**——Scott 令「方案里面需要补充 mistral nano 模型部署」。① D5 表由「不在本次范围」改为**阶段 3 档**：原生 checkpoint `mistralai/NemoChonk-Nano-95B-A7B-Preview` @ **`9cd610c3`**、4 片 **63.3 GB**、载入期打包 **4.41 bpw**（非二次量化）、驻留 **≈52 GiB**；② 阶段边界新增阶段 3 定义；③ 待验证项补阶段 3 判据（decode ≥70 / prefill ≥2,000@16K / 8 流 ≥160）；④ 更正背景「预编译包自带 ROCm 10.2」为「`setup` 另取 134 MB」 |
| 2026-12-21 | **v1.4**：★ **P0-9 裁决落定（Scott 选「甲」）**——Mistral 5 Nano **正式纳入阶段 3**：① D5 表格标签改「已裁纳入 · P0-9=甲」并新增裁决条目（按需 `serve`、用完即停、不占 Qwen/GLM 生产时段；**业务用途授权 = 推理/agent 执行器，不做事实检索/知识库**，依据 AA-Omniscience 19.7 < Qwen 23.5）；② 阶段边界把「须 P0-9 裁决」改为已裁状态 + 主链路完成前置；③ 待验证项阶段 3 更新为已授权 |
| 2026-12-21 | **v1.5**：★ **P0-7 / P0-8 裁决落定** —— Scott 选「P0-7=(a)、P0-8=甲」，但**明示 C 站 GRUB 暂不改动、先处理模型下载**。① D4 记：**方向=(a)**、**执行时点推后至 P3 之后**（依据：下载权重不占 GTT、不停 halogen、不依赖 `setup`；而 `setup` 的 ≥130 GB 为硬检查 ⇒ P2 必须排在改 GRUB 之后），**阶段顺序改为 P1→P3→改内核→P2→P4→P5/P6/P7**；② D5 记：**P0-8=甲** —— C 补装 `aria2c` + 复制 B 站 `lm-download@.service` + 建 `/etc/lm-download/tasks/`，一律经 `cluster.py models fetch --station C` 下发，不手工 curl/wget；③ 本轮授权范围收窄为「P3 下载及其前置」，不含引擎安装、不停 halogen、不动 8080/8731 |
| 2026-12-21 | **v1.6**：★ **P0-8=甲 实施完成（E1）** —— Scott 令「先处理模型下载问题」。① C 站装 `aria2 1.37.0+debian-1build3`、`/etc/systemd/system/lm-download@.service`（467 B，与 B 同内容）+ `daemon-reload`、`/etc/lm-download/tasks/` 就位；② ★ **发现并修代码缺口**：`_fetch_plan()` 硬编码 `resolve/main/`，EXL3 包在分支 `4.05bpw_h6_ng6` 上会全量 404 ⇒ 新增 `--revision`（缺省 `main`，向后兼容；未新增并列脚本）；③ 清单 27 文件 / **107,463,600,896 B = 100.08 GiB** 已核定并下发（24 个任务分 4 批）；④ 实测吞吐：单任务 8 MiB/s → 6 任务 27 → 11 任务 24 MiB/s（≈205 Mbps）⇒ **瓶颈为 C 出口链路**，107.4 GB ≈ 72 min。**未改 GRUB、未装引擎、未停 halogen、未动 8080/8731** |
| 2026-12-22 | **v1.7**：★ **D4 增补「上游为何是 126976/32505856」与 C 站 BIOS 差异**（Scott 令「分析上游要求 + C 站 BIOS 与 A/B 不同，历史文档有记载」）—— ① 两数为**同一个 124 GiB 的两种单位**（126,976 MiB = 124 GiB；32,505,856 × 4 KiB 页 = 124 GiB），必须同时设；② 124 GiB = 128 − 4（0.5 GiB carveout + ≈2.5 GiB 保留 + ≈1 GiB OS 余量），引上游 QUICKSTART 原文「about 124 GiB of the 128 GiB」；③ 门槛 130 GB = 121.07 GiB，卡在 120000 MiB（125.83 GB，不过）与 126976 MiB（133.14 GB，过）之间，最小过检值 124,000 MiB；④ 上游参考机口径 `amd_iommu=off` + **UMA 512 MB**；⑤ **C 站 BIOS 差异有历史记录**：影核 R1 Plus（`2014:801d` ODM，BIOS 1.09，最小 carveout 1G）因 1G 档 SVM page fault / Auto 64G 压缩 HIP 池，**2026-09-08 定案必须设 4G**（[C站硬件身份与BIOS更新源分析_20260908](../docs/C站硬件身份与BIOS更新源分析_20260908.md)），`amd_iommu=off`+`pages_limit=32000000` 为同次排障遗留；⑥ **三站实测**：B carveout 512 MiB → `MemTotal` 124.95 GiB；C carveout 4 GiB → `MemTotal` **121.50 GiB**（少 3.47 GiB = 4G−512M 的直接结果）；⑦ **结论**：C 改后窗口 124 GiB > MemTotal 121.50 GiB（overcommit 2.5 GiB），**门槛二（≤121.5−8=113.5 GiB）才是真闸门**；`gttsize=124000/pages_limit=31744000` 虽刚好过检但不采纳（余量仅 0.02 GB、偏离参考口径） |
| 2026-12-22 | **v1.8**：★ **P0-7(a) 已执行（E1，10:20）** —— Scott 令「好的，执行吧」。① C 站 `/etc/default/grub` 改为 `quiet splash amdgpu.gttsize=126976 ttm.pages_limit=32505856 amd_iommu=off`（备份 `grub.bak-crucible-20261222`）+ `update-grub`；② **踩坑**：C 的 `GRUB_DEFAULT`（裸 id / 标题路径 / `1>2`）重启时均被忽略、恒落 entry 0（`Ubuntu`→7.0.0-31）；临时调试钩子证实 boot 时 `default=1>2` 已正确设置仍选 entry 0；`grub-reboot "1>2"` 可正确进 6.17.0-40 ⇒ 问题只在 `default` 解析；③ **处置**：新增 `/etc/grub.d/09_pinned_kernel` 置顶 menuentry（固定 `vmlinuz-6.17.0-40-generic` + 新 cmdline）+ `GRUB_DEFAULT=0`，10:20 重启后实测 `uname=6.17.0-40-generic`、`mem_info_gtt_total=133,143,986,176 B`（133.14 GB ≥ 130 GB）、`gtt_used=18.6 MB`、`MemTotal=121.50 GiB`、`iommu_groups=0`、docker active、三包文件 24/7/23 完好；④ 回滚：恢复备份 + 删脚本 + `update-grub` |
| 2026-12-22 | **v1.9**：★ **P2 安装完成（E1，10:40–10:45）** —— Scott 令「继续执行 P2 安装」。① 引擎包经 `hk.gh-proxy.com` + `aria2c -x16` 下完（单流 curl 仅 22 KB/s；120,686,792 B，sha256 `8389911d…` 通过），**扁平包**解压到 `~/crucible`（`crucible` + 6 个 `libcrucible_*.so` + `manifest.json`，**不可** `--strip-components=1`）；② `./crucible setup --yes --no-update-check` 装 **私有 ROCm 10.2**（wheel 480,115,833 B → 19 文件 ≈134 MiB → `~/.local/share/crucible/rocm-runtime`，`runtime.json` 记 hip 7.17.26434）；★ **CLI 漂移校正**：v0.51.4 的 setup **没有** `--private-runtime/--service/--port` 开关，也**不会**装 systemd unit；③ `setup --check` 全绿（MemTotal 121.5 GiB、gfx1151、**GTT 133.1 GB (ok)**、NVMe 27 C、`ROCm runtime: private (state=current, version=10.2)`、6 插件）；`./crucible models` 6 族 `FITS yes`（三包 `CACHED no`，P4 用路径 serve）；`./crucible version`=0.51.4；④ 系统 ROCm 两树不变（`/opt/rocm`→7.2.4、`/opt/rocm/core-10.0` 在、dpkg `rocm=52`、`amdrocm=46`）；无 systemd unit；盘余 683 GB |
| 2026-12-22 | **v1.10**：★ **P4 影子已起服（E1，10:55）** —— Scott 令「继续执行 P4 影子起服」。① `systemctl stop gdm`（→inactive）；② 首次起服（未设 PLE_HOST）：加载 107.42 GB / 38.9 s，`MemAvailable 9.1 GiB`、swap 570 MB、上游警告 ngram 表占 GPU 内存；③ 按警告以 **`CRUCIBLE_PLE_HOST=1`** 重启：`loaded 68.38 GB in 25.6 s`、`device free 47.35 GB`、`MemAvailable 47.1 GB`、`gtt_used 79.5 GB`、swap 104 MB 不增长；④ `Crucible is ready at http://127.0.0.1:8790/v1`（Sessions: 4 of 262,144 tokens）；`/v1/models` 200（`qwen3.8-flash-next`，max_model_len 262144）、`/v1/chat/completions` 200、`/v1/messages` 200；TTFT 116–139 ms；实测 decode **61.7–64.8 t/s**（默认采样；上游 sweep 报 77.44，口径待 P6 对齐）；⑤ 无 systemd unit；8080/8731 未动；回滚 = `pkill -f 'crucible serve'` → `cluster.py load qwen3.8-flash-next-1m-c` |
| 2026-12-22 | **v1.11**：★ **gdm 围栏批准 + P5/P6 实测（E1）** —— Scott 令「P5/P6 开始时自动停 gdm、结束后自动恢复」。① 方案 §6/§7 加 gdm 围栏（停 → 测 → 恢复）；② **P5（Crucible 侧）**：Q1 中文长文 1887 字 / CJK 0.86 / 重复 20 字块 0 ✅；Q2 工具调用 `get_weather` args `{"city":"Beijing","unit":"c"}` 可解析 ✅、`is_prime` compile 通过 ✅；Q3 10/10 正确；**halogen 同 prompt 基线待补**（需重载 halogen）；③ **P6**：decode C=1 贪心 **89.47**（s4）/ 87.01（s8）；采样中位 **74.57**（s4）/ 77.22（s8）✅（≥68）；**prefill 1,455–1,487 ❌**（<1,600）；**C=8 89.89（s4）/ 128.68（s8）❌**（<140）；MTP 接受 70.1%（贪心）；KV 池接口 200；④ 判读：疑因 `CRUCIBLE_PLE_HOST=1`（ngram 走 host）与 C 站功耗/BIOS 口径差异，待 P6b 分离；⑤ gdm 已恢复（`active`），影子服务回到 streams=4 + PLE_HOST=1（MemAvailable 45 GiB、`/v1/models` 200） |
| 2026-12-22 | **v1.12**：★ **P6b 对照完成（E1）** —— Scott 令「直接做 P6b」。去掉 `CRUCIBLE_PLE_HOST`（ngram 回 GPU）重测：decode C=1 贪心 **88.6**（≈89.5）、采样中位 **74.5**（≈74.57）、prefill @12,120 tok **1,486**（≈1,478）⇒ **PLE_HOST 与 prefill 低于 1,600 无关**；但无 PLE_HOST 时 streams=8 **起不来**（`not enough device memory for the MTP cache`）、prefill @50,567 tok **卡死 >8 min**（MemAvailable 7 GiB、swap 600 MB、KV spill）⇒ **PLE_HOST=1 必须保留**。已恢复 PLE_HOST=1 / streams=4 / gdm=active（45 GiB 可用、200） |
| 2026-12-22 | **v1.13**：★ **最终裁定：Crucible Qwen3.8-Flash 4.05bpw 暂不取代 halogen（D10）** —— Scott 令「停止 C 站 Crucible；裁定 crucible qwen 3.8flash 暂时不取代 halogen；Crucible Qwen 4.05bpw 模型冷存至 `E:\LLM Model`」。① 依据：P6 prefill 1,478–1,486 < 1,600、C=8 128.68 < 140（P6b 已排除 PLE_HOST）；同题面 domain_matrix 评测 decode 中位 42.5 vs halogen 61.0 t/s；Qwen3.8 原生 262,144、1M 需 YaRN TEST ONLY 且 C 站 1M 准入 136.0–136.6 GiB > 119.0 GiB（q8 仍 124.7）；质量 9/9/2 vs halogen 11/8/1（0 fail / 0 幻觉）；② 处置：停止 C 站 Crucible（`pkill`；8790/8080/8731 空闲、MemAvailable 119 GiB）；`cluster.py load qwen3.8-flash-next-1m-c` 恢复 halogen（READY，1M/4 slots/KV8）；Qwen 4.05bpw 冷存 `E:\LLM Model\Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6`（24 文件 / 107,463,530,810 B，size 全对 + sha256 24/24 OK，清单 `E:\LLM Model\cold-archive-20261222.sha256`）；GLM/Nano 留 C 站按需试验；③ 分析落档：迁移方案 §13（Qwen 吞吐评估、1M 评估、GLM 稳定 ctx 分析）· results-ledger「Crucible 评估结论与裁定（2026-12-22）」 |
| 2026-12-22 | **v1.14**：★ **C 站 Qwen 4.05bpw 源目录已删除（E1）** —— Scott 令「C 站源目录 `/data/models/exl3/Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6` 执行删除」。冷存副本 24/24 sha256 已校验（`E:\LLM Model\...`）后 `sudo rm -rf`：释放 **101 GiB**，`/data` 余 **779 GB**；halogen `/health=200` 不受影响；C 站热副本清零，冷存为主档 |
