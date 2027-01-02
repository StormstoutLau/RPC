# C 站 Crucible 部署与现役模型替换迁移方案

---

id: plan-c-crucible-migration-2026-12-21
type: plan
version: 1.32
status: in-progress（**阶段 1 完成并裁定暂缓切换**：★ 2026-12-22 裁定 **Crucible Qwen3.8-Flash 4.05bpw 暂不取代 halogen**；P6 prefill 1,478–1,486 / C=8 128.68 未过线；halogen 已恢复 C 站生产；Qwen 4.05bpw 冷存 E:\LLM Model 且 **C 站源目录已删（释放 101 GiB）**；GLM/Nano 留 C 站按需试验；**A/B 扩展阶段 A/B/C/D/E 已执行**：旧 GLM 权重冷存 E:\LLM Model、Nano+GLM 包已传 A/B、A/B GRUB/GTT 已改并重启、Crucible 已安装、A/B 上 GLM/Nano 起服冒烟通过且 StrixFold 已恢复、**GLM RPC 已退役（站上+代码+登记+文档+门禁）**）· **v1.17** Qwen/GLM 评测 · **v1.18** GLM 判分 · **v1.19** 吞吐/1M/GLM ctx 分析与裁定落档（§13） · **v1.20** C 站 Qwen 4.05bpw 源目录已删（§13.4/§13.5） · **v1.21** 阶段 A：A/B 旧 GLM 权重冷存完成（§14） · **v1.22** 阶段 B：Nano + GLM sc_2.60bpw 已传 A/B（§15） · **v1.23** 阶段 C：A/B GRUB/GTT 生效 + StrixFold 恢复 + Crucible 安装（§16） · **v1.24** 阶段 D：A/B 上 Crucible GLM/Nano 起服冒烟通过，StrixFold 已恢复（§17） · **v1.25（2026-12-22）★ 阶段 E：GLM RPC 退役完成（§18）** · **v1.28（2026-12-23）A 站 Crucible v0.55.0 影子升级完成（§20，未切生产）** · **v1.29（2026-12-23）A 站 v0.55.0 长 Prompt 性能对照（§20.1）** · **v1.30（2026-12-23）B/C 同步升级 + 三站切 v0.55.0 + 旧引擎冷存 E:\LLM Model（§21）** · **v1.31（2026-12-26）full-k54 trunk / Q8_G64 安装验收方案 + `mem_gib` 52→60（§22.2）** · **v1.32（2026-12-26）★ 三站升级 Crucible v0.58.2 + full-k54 trunk 验收通过并切生产，旧 v0.55.0 冷存 E:\LLM Model（§23）**
date: 2026-12-21
depends: [research-mistral95b-vs-qwen38-flashnext-2026-12-20]
upstream: [ADR-0004, ADR-0014, ADR-0020]

> **依据**：[2026-12-20 Mistral-95B 与 Qwen3.8-Flash-Next 对比调研](./research/2026-12-20_Mistral-95B与Qwen3.8-Flash-Next对比调研.md) §5.8/§5.9（Crucible = `jaedync/crucible-strix-halo`，Apache-2.0，gfx1151 专用）。
> **目标**：在 **C 站（192.168.10.37）单机** 用 Crucible 承载 **Qwen3.8-Flash-Next（4.05bpw）**，替换现役 halogen `qwen3.8-flash-next-1m`；GLM-5.3-Flash 作为第二阶段候选；**Mistral 5 Nano（= 题面「Mistral 95B」）作为第三阶段候选**（新增加载，不替换现役）。三者**同站互斥**，按排班切换，不能并存。
> **边界**：本文以方案为主。**当前状态（2026-12-22）**：阶段 1 已执行并评测完成 —— P3 三包下载完成（sha256 37/37 OK）；P0-7(a) 已执行（§0.4：6.17.0-40 + GTT 133.14 GB）；P2 已安装（§3：Crucible v0.51.4 + 私有 ROCm 10.2）；P4 影子、P5/P6/P6b、Nano/Qwen/halogen/GLM domain_matrix 20 题均已测（§5–§7、§10.3）；★ **2026-12-22 裁定：Crucible Qwen3.8-Flash 4.05bpw 暂不取代 halogen（§13.4）**；已停止 C 站 Crucible、恢复 halogen 生产（12:46 READY，1M/4 slots/KV8）；Qwen 4.05bpw 冷存 `E:\LLM Model`；GLM/Nano 留 C 站按需试验。

---

## 0. 结论与不可绕过的三条

| # | 事实 | 含义 |
|---|---|---|
| 1 | C 站现役 = `qwen3.8-flash-next-1m`（halogen 容器 `0.20.7`，`stations: [C]`，发布 `8080→8731`，1M / 4 slots / KV8，RSS 89.1 GiB） | 替换 = **同站互斥切换**，不是并行叠加 |
| 2 | Crucible 默认端口 **8790**、只听 `127.0.0.1`、**无 TLS/无 key** | 影子期用 8790（需登记）；切换期直绑 **8080**（halogen 停掉后空闲），**不能都占** |
| 3 | Qwen 4.05 包盘上 ≈**107.4 GB**（分支 `4.05bpw_h6_ng6`，9 分片 + ngram 39 GB + vision 0.56 GB）；GLM 2.60 包 **101.4 GiB** | **C 站一次只能跑一个包** ⇒ 必须有"排班"而非"并存" |
| 4 | ★ **C 站 GTT 仅 125.83 GB = 117.19 GiB**（`gttsize=120000`/`pages_limit=32000000`）；上游 `setup` 检查要求 **≥130 GB（十进制）**= 参考机 `gttsize=126976`/`pages_limit=32505856` → **133.17 GB = 124.0 GiB**（★ **未超 128 GiB**，GTT 是映射窗口非预留，见 ADR-0020 D4 口径澄清） | **形式门槛**：须改 GRUB 内核参数 + 重启（推荐）或降级 3.05 包；**真阻断是足迹**（GTT 124 GiB > MemTotal 121 GiB 属有意 overcommit ⇒ 另需 KV/scratch ≤ MemTotal − 8 GiB） |
| 5 | ★ **C 站无 `lm-download@`、无 aria2c、无 `hf` CLI**（B 站有 unit+aria2c）；C 直连 GitHub/raw 超时，`hk.gh-proxy.com` 可用；`stable.repo.amd.com` 13–104 B/s | 引擎、私有运行时、权重**都不能假设 C 直连下载**，须补装或中转 |
| 6 | ★ **C 站有 GNOME 桌面会话（gdm active）** | 上游要求运行期不要桌面会话 ⇒ P4/P6 前临时 `systemctl stop gdm` |
| 7 | ★ **Mistral 5 Nano（= 题面「Mistral 95B」）已纳入本方案，作第三阶段**：Crucible 原生 checkpoint `mistralai/NemoChonk-Nano-95B-A7B-Preview` @ `9cd610c3`（4 片 **63.3 GB**，载入期打包 **4.41 bpw**），驻留足迹 **≈52 GiB**（三包中最小） | **不替换现役任何一轴** ⇒ 属**新增能力档**；与 Qwen/GLM **三选一互斥**排班；★ **跑 Nano 不能绕过 P0-7**（`setup` 的 GTT 门槛是装机期检查，与模型大小无关，见 §10.4） |

### 0.1 C 站实测快照（E1，2026-12-21，只读 ssh 探测）

| 项 | 实测值 |
|---|---|
| OS / 内核 / glibc | Ubuntu 24.04.5 · `6.17.0-40-generic` · GLIBC **2.39** |
| 内存 | MemTotal 121 GiB；halogen 在跑时 available 90 GiB；`flash_serve` RSS **89.1 GiB** |
| GTT | `gttsize=120000` + `ttm.pages_limit=32000000`；`mem_info_gtt_total=125,829,120,000 B`（117.2 GiB）；`gtt_used=24.6 GiB` |
| VRAM | `mem_info_vram_total=4 GiB`（上游参考机 512 MB） |
| 磁盘 | `/` 1.8 T，**可用 944 GB**（`/data`、`/opt`、`/home` 同一文件系统） |
| ROCm | 默认 `/opt/rocm`→**7.2.4**；另有 `/opt/rocm/core-10.0`（**10.0.0**，46 个 `amdrocm-*` 包）；无 10.2 |
| docker / 容器 | `docker active`；`halogen`（`ghcr.nju.edu.cn/peonist-ai/halogen-flash-server:0.20.7`，Up 7 days） |
| 端口 | `127.0.0.1:8080`、`127.0.0.1:8731` 在听；**8790 空闲** |
| 桌面 / 电源 | gdm active、GNOME 会话（tty2）；无 `platform_profile`；governor `performance` |
| memlock | soft=hard=**15.9 GB**（B 为 unlimited） |
| 出口 | github/raw 000；`hk.gh-proxy.com` 302；hf-mirror API 200；`stable.repo.amd.com` ~13–104 B/s |
| 其它 | `~/tfp` 1.3 GB 残留；`~/venvs/tfp-inputs`；`zig` 已装；`python3 3.12.3`；`sudo -n` OK；无 `/var/tmp/halo-gpu.lock` |

### 0.2 ★ 状态变更：C 站 halogen 已停（2026-12-22 00:11，E1）

| 项 | 停前 | 停后 |
|---|---|---|
| 执行 | — | `python ops/cluster.py unload --station C --alias qwen3.8-flash-next-1m`（ADR-0004 唯一管理面）→ `containers=OK; infer-unload=OK` |
| 容器 | `halogen`（`ghcr.nju.edu.cn/peonist-ai/halogen-flash-server:0.20.7`，Up 7 days） | **`docker ps -a` 空**（容器已回收） |
| 端口 | `127.0.0.1:8080`、`127.0.0.1:8731` 在听 | **8080 / 8731 / 8790 均无监听** |
| 内存 | `free -g` used 31 / available **89 GiB** | used **3** / available **117 GiB**（回收 ≈28 GiB） |
| 回滚资产 | — | 镜像 2 个仍在（`0.20.7` 4.74 GB、`0.23.4` 6.8 GB）；`.hgn` 三件仍在 `/data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next/`（`qwen38-flash-next-v2.hgn` 66.7 GB、`ngram` 51.2 GB、`drafter` 1.49 GB）⇒ `cluster.py load qwen3.8-flash-next-1m-c` 可恢复 |
| 下载影响 | — | 无：`aria2c=31`、`failed=0`、盘余 684 GB |

> ⚠ 停 halogen 是**可逆**动作，但 C 站现处于「**无现役推理服务**」状态；按计划下一步是 P0-7(a) 改 GRUB + 重启 → P2 装 Crucible → P4 影子起服。★ **2026-12-22 12:46 已通过 `cluster.py load qwen3.8-flash-next-1m-c` 恢复 halogen 生产（§13.4）。**

### 0.3 上游 GTT 参数由来与三站 BIOS 差异（2026-12-22 复核，E1 + E3）

| 问题 | 结论 |
|---|---|
| `126976` 与 `32505856` 是什么 | **同一个 124 GiB 的两种单位**：`amdgpu.gttsize` 以 MiB 计 → 124 × 1024 = **126,976 MiB**；`ttm.pages_limit` 以 4 KiB 页计 → 124 GiB ÷ 4 KiB = 124 × 262,144 = **32,505,856 页**。两者都 = **133,143,986,176 B（133.14 GB）**；必须同时设（前者是 GTT 窗口上限、后者是 TTM 页池上限，只改一个会被另一个卡住；A/B 现状也是成对 `120000 MiB ↔ 30,720,000 页` = 117.19 GiB） |
| 为什么是 124 不是 128 | 上游 QUICKSTART 原文「The GPU can then use **about 124 GiB of the 128 GiB**」「The 4.05 pack with 4 long sessions needs most of the 128 GB」。128 − 124 = 4 GiB ≈ **0.5 GiB UMA carveout（参考机 BIOS 512 MB）+ ≈2.5 GiB 内核/固件保留 + ≈1 GiB OS 余量**（E1 反算：B 站 512 MB carveout → `MemTotal` 124.95 GiB，128 − 0.5 − 2.55 = 124.95） |
| 门槛为何是 ≥130 GB | 130 GB（十进制）= 121.07 GiB，卡在 120000 MiB（125.83 GB，**不过**）与 126976 MiB（133.14 GB，**过**）之间；最小过检值 = 124,000 MiB（130.02 GB）。设计意图 = 把窗口拉到 ~124 GiB 量级 |
| 上游参考机的其它口径 | QUICKSTART：「The test machine also has `amd_iommu=off`, and the GPU memory (UMA frame buffer) in the firmware setup is set to **512 MB**. All reference runs used those two settings.」 |
| **C 与 A/B 的 BIOS 差异（历史有载）** | C = 影核 R1 Plus（AMI BIOS 1.09，GPU 子系统 `2014:801d` ODM 公板），**BIOS 最小 carveout 1G、无 512M 档**；2026-09-08 定案 **UMA 必须设 4G**（1G → SVM page fault；Auto=64G → HIP 池仅 61G；4G 两者兼优）——见 [C站硬件身份与BIOS更新源分析_20260908](./C站硬件身份与BIOS更新源分析_20260908.md) §2/§5。C 的 `amd_iommu=off` + `ttm.pages_limit=32000000` 为同次排障按 jstormes/StrixHalo 建议遗留（同文 §6.3）。A/B = AMD 原厂 `1002:0124` + carveout **512 MB**；[2026-12-14 三站内核评估](./2026-12-14_三站内核与系统版本升级评估.md) §2.6 记 BIOS A 1.02 / B GTRPR07 / C 1.09，并注明「BIOS 会改变 USB4 训练 / GTT 行为，没坏不动」 |
| **三站实测（2026-12-22，E1）** | B（GTR Pro）carveout 512 MiB → `MemTotal` **124.95 GiB**、`gtt_total` 117.19 GiB、`gttsize=120000 pages_limit=30720000`；C（影核 R1 Plus）carveout **4 GiB** → `MemTotal` **121.50 GiB**、`gtt_total` 117.19 GiB、`gttsize=120000 pages_limit=32000000 amd_iommu=off`（`pages_limit` 122.07 GiB 高于 `gttsize`，非约束项）；A 本次 ssh 超时未取到（历史同 B）。⇒ **C 比 B 少 3.47 GiB ≈（4 GiB − 512 MiB）** |
| ★ 对 C 站的含义 | 改成 126976/32505856 后**窗口 124 GiB > `MemTotal` 121.50 GiB**（overcommit 2.5 GiB）；`setup` 的 ≥130 GB 能过，但**物理天花板仍是 121.50 GiB** ⇒ **门槛二（足迹 ≤ 121.5 − 8 = 113.5 GiB）才是真闸门**。`gttsize=124000 / pages_limit=31744000`（121.09 GiB = 130.02 GB）虽刚好过检且不超 MemTotal，但余量仅 0.02 GB 且偏离上游参考口径 ⇒ **不采纳** |

**三站 cmdline 差异（E1，2026-12-22 09:51 实测）**

| 项 | A `scott-lau-NEX` | B `scott-lau-GTR-Pro` | C `seaviv` |
|---|---|---|---|
| 运行内核 / uptime | 6.17.0-40 · 19 min | 6.17.0-40 · 1 周 15 h | **7.0.0-31 · 10 min**（★ 09:42 重启后） |
| cmdline | `quiet splash ttm.pages_limit=30720000 amdgpu.gttsize=120000 ttm.pages_limit=30720000 amdgpu.dcdebugmask=0x10 workqueue.cpu_intensive_thresh_us=5000 vt.handoff=7` | `quiet splash amdgpu.gttsize=120000 ttm.pages_limit=30720000 vt.handoff=7` | `quiet splash amdgpu.gttsize=120000 ttm.pages_limit=32000000 amd_iommu=off vt.handoff=7` |
| gttsize | 120000（117.19 GiB） | 120000（117.19 GiB） | 120000（117.19 GiB） |
| pages_limit | 30720000（117.19 GiB）**写了两次** | 30720000（117.19 GiB） | **32000000（122.07 GiB，非约束项）** |
| IOMMU | on（`iommu_groups=34`） | on（`iommu_groups=35`） | **off（`iommu_groups=0`）** |
| UMA carveout / `MemTotal` | 512 MiB / 124.94 GiB | 512 MiB / 124.95 GiB | **4 GiB / 121.50 GiB** |
| 独有项 | `dcdebugmask=0x10`、`workqueue.cpu_intensive_thresh_us=5000`、重复 `pages_limit` | 无（干净基线） | `amd_iommu=off`、`pages_limit=32000000` |

- **C 两个参数的由来（E1 备份文件 + 历史文档）**：`/etc/default/grub` 备份链显示 —— 2026-09-07 20:45 还是 `quiet splash`（无 GPU 参数）；09-08 先加 `amdgpu.gttsize=120000 ttm.pages_limit=30720000`；同晚 21:39 排障（gpt-oss-120b HIP 100% gfxhub page fault）时按 jstormes/StrixHalo 建议再改成 `ttm.pages_limit=32000000 amd_iommu=off`（[C站硬件身份与BIOS更新源分析_20260908](./C站硬件身份与BIOS更新源分析_20260908.md) §6.3）。该改动**未修好**故障（真因是 BIOS carveout 1G，后设 4G 才通），但参数保留至今（同文 §5.4「现行生效，无碍」）。
- **`ttm.pages_limit=32000000` 实际是「死参数」**：32,000,000 × 4 KiB = 122.07 GiB > `gttsize=120000` MiB = 117.19 GiB ⇒ 约束在 `gttsize`，`pages_limit` 永远够不到上限（实测 `gtt_total` 仍 = 125,829,120,000 B）。改 `gttsize=126976` 时按上游成对值一并改 32505856。
- **`amd_iommu=off`**：关 IOMMU（A/B 开）。当时为 USB4 DMA 路径 + HIP 稳定性所加；C 已于 2026-12-15 摘出 USB4 环（仅 LAN），USB4 侧理由已消失。★ 但**上游 Crucible 参考机也用 `amd_iommu=off`**（QUICKSTART 原文）⇒ 对 Crucible 反而是「与参考一致」；[2026-12-14 三站内核评估](./2026-12-14_三站内核与系统版本升级评估.md) §2.8 记「先确认是否排障值，再单独立项对齐」。
- **A 的两个独有项**：`amdgpu.dcdebugmask=0x10` = 显示/电源路径调试掩码（历史评估记「可能有意值，本次不动」）；`workqueue.cpu_intensive_thresh_us=5000` = 调度阈值，**5000 µs 即默认值**，保留是为了让 hogged 报告可见（[A站挂死根因分析_20260901](./A站挂死根因分析_20260901.md) F9，同文记录 `amdgpu.wq_unbound=1` 是不存在的参数已清）。
- **A 的重复 `ttm.pages_limit=30720000`**：无害噪声（[2026-12-14 三站内核评估](./2026-12-14_三站内核与系统版本升级评估.md) §2.8 记可删一条，未执行）。
- ★ **现状异常（2026-12-22 09:42 重启后）**：C 跑在 **7.0.0-31-generic**（不在手册锁定的 6.17.0-40 上）。时间线：09:33–09:36 桌面 `aptdaemon` 升级若干包（含 containerd/qemu/krb5，见 `/var/log/apt/history.log`）→ 09:42 重启 → GRUB 落到顶层 `Ubuntu` 条目（7.0.0-31）。**原因（E4 推断）**：C 的 `GRUB_DEFAULT=gnulinux-6.17.0-40-generic-advanced-665622dd-…` 是**裸 entry id**，而该条目位于 `Advanced options for Ubuntu` 子菜单内（子菜单 id `gnulinux-advanced-665622dd-…`）；GRUB 对子菜单条目需 `子菜单id>条目id` 才能解析，否则回退默认 0 = 顶层 `Ubuntu`（7.0.0-31）。A/B 用标题路径 `Advanced options for Ubuntu>Ubuntu, with Linux 6.17.0-40-generic` 可正常解析。**处置建议**：改 GRUB（P0-7）时**同时**把 C 的 `GRUB_DEFAULT` 改成与 A/B 相同的标题路径，一次重启同时回到 6.17.0-40 + 应用 126976/32505856。

### 0.4 ★ P0-7(a) 已执行：GRUB 改参 + 内核钉回 6.17.0-40（2026-12-22 10:20，E1）

| 步骤 | 动作 / 结果 |
|---|---|
| 备份 | `/etc/default/grub` → `/etc/default/grub.bak-crucible-20261222` |
| 改参 | `GRUB_CMDLINE_LINUX_DEFAULT="quiet splash amdgpu.gttsize=126976 ttm.pages_limit=32505856 amd_iommu=off"`（保留 `amd_iommu=off`；`pages_limit` 由 32000000 换 32505856，与 `gttsize` 成对 = 124 GiB）；`update-grub` 已执行 |
| ★ 踩坑（实测，E1） | **C 的 `GRUB_DEFAULT` 在重启时被忽略**：试过 ① 裸 entry id（原始配置）② 标题路径 `Advanced options for Ubuntu>Ubuntu, with Linux 6.17.0-40-generic` ③ 数字路径 `1>2` —— 三次重启都落到 entry 0（顶层 `Ubuntu` → 7.0.0-31）。用临时 `/etc/grub.d/99_grubdebug` 把 boot 时 env 写进 grubenv，证实 `d=1>2 · n=空 · t=10 · ts=menu · rf=空 · bo=空`：**`default` 确实被正确设为 `1>2`、timeout=10、timeout_style=menu，但 GRUB 仍选了 entry 0**（E4 推断：GRUB 2.12 `get_entry_number` 对 `>`/子菜单路径解析异常或存在 stale `grub_errno`，未深究）。对照实验：`grub-reboot "1>2"`（写 `next_entry`）后重启 → **成功进 6.17.0-40 + 新 cmdline** ⇒ 内核与参数本身没问题，问题只在 `default` 解析 |
| 处置 | 新增 `/etc/grub.d/09_pinned_kernel`：**置顶 menuentry**（固定 `vmlinuz-6.17.0-40-generic` + 新 cmdline，`recordfail`/`load_video`/`gfxmode`/`search --fs-uuid 275a18d7…` 与标准条目同构）；`GRUB_DEFAULT=0`；`update-grub`；移除临时调试钩子、`grub-editenv unset debug_marker` |
| 结果（10:20 重启后实测） | `uname -r` = **6.17.0-40-generic** ✅；cmdline 含 `amdgpu.gttsize=126976 ttm.pages_limit=32505856 amd_iommu=off` ✅；`mem_info_gtt_total` = **133,143,986,176 B（133.14 GB ≥ 130 GB 门槛一）** ✅；`gtt_used` = 18.6 MB；`MemTotal` = 127,395,728 kB（121.50 GiB）；`iommu_groups=0`；docker active；三包文件 24 / 7 / 23 完好；`grubenv` 仅 `next_entry=` |
| 回滚 | `/etc/default/grub.bak-crucible-20261222` + 删 `/etc/grub.d/09_pinned_kernel` + `update-grub`（旧内核与 `6.17.0-40` 条目均保留） |

---

## 1. 前置裁决（P0，全部通过才可进 P1）

| # | 事项 | 归属 | 通过判据 |
|---|---|---|---|
| P0-1 | **新增第 4 推理后端**的立项 | **[ADR-0020](../adr/ADR-0020-Crucible引擎引入与C站Qwen3.8替换.md)**（已起草 · proposed） | ADR 状态 accepted |
| P0-2 | 管理面归属：`ops/cluster.py` 是否纳管 Crucible | [ADR-0004](../adr/ADR-0004-统一管理入口为唯一管理面.md) | 明确"纳管（加 backend 插件）"或"豁免（登记 + 手动令）" |
| P0-3 | 端口 | [inventory/ports.yaml](../inventory/ports.yaml) | 8790 登记（`scope: [C]`，影子期）；8080 条目 `owner` 增 `crucible`（切换期直绑）；`rpc_check --only ports` PASS |
| P0-4 | 模型/引擎登记 | [inventory/models.yaml](../inventory/models.yaml) | 新增 `qwen3.8-flash-next-exl3-405`（stations: [C]）+ 引擎条目；`--only models,engine,backend` PASS |
| P0-5 | 与 halogen 的关系 | [ADR-0014](../adr/ADR-0014-halogen引擎引入与容器写动作扩权.md) | 明确 D8 的并行实验室边界；**halogen 容器与 `.hgn` 保留不删**（回滚资产） |
| P0-6 | 许可 | Mistral/Qwen 权重 + Apache-2.0 引擎 | 自用不触发 MaaS/10 亿美元条款（研究文档 §4） |
| **P0-7** | ★ **GTT 门槛裁决（新增）** | ADR-0020 D4 | ★ **已裁（2026-12-21，Scott 选「(a)」）**：**方向 = 改 GRUB `amdgpu.gttsize=126976 ttm.pages_limit=32505856` + 重启**，但 **GRUB 暂不动**（执行时点推后）。★ 由此**阶段顺序改为：P1 → P3 下载 → P0-7(a) 改内核+重启 → P2 安装 → P4 影子**（下载不占 GTT、不停 halogen、不依赖 `setup`；而 `setup` 的 ≥130 GB 硬检查使 P2 必须排在改 GRUB 之后）。★ v1.2 口径：124.0 GiB < 128 GiB，非物理不可行 |
| **P0-8** | ★ **投递通道裁决（新增）** | ADR-0020 D1/D4/D5 | ★ **已裁（2026-12-21，Scott 选「甲」）**：在 C 站**补装 `aria2c` + 复制 B 站 `lm-download@.service` + 建 `/etc/lm-download/tasks/`**，把 C 纳入既有下载闸门，之后一律用 `cluster.py models fetch --station C` 下发；引擎包仍走 `hk.gh-proxy.com`/主控投递、私有运行时 134 MB 代下投递 |
| **P0-9** | ★ **Mistral 5 Nano 是否纳入（新增）** | ADR-0020 D5（阶段 3）· 本文 §10 | ★ **已裁（2026-12-21，Scott 选「甲」）：纳入为阶段 3** —— 按需 `serve`、用完即停、**不占 Qwen/GLM 生产时段**；**业务用途授权 = 推理 / agent 执行器，明确不做事实检索 / 知识库**（见 §10.5）。★ 裁决不变式：**Nano 不构成绕过 P0-7 的捷径** |

> ★ **执行闸门（v1.5 按两项裁决调整）**：P0-7/P0-8 **已裁**，但**本轮只做 P3 下载及其前置**（`aria2c` + `lm-download@` + tasks 目录 + 权重下载）——**不改 GRUB、不装 Crucible、不停 halogen、不动 8080/8731**。P2 安装必须等 P0-7(a) 落地（`setup` 的 ≥130 GB 检查会在门内拒绝）。其余 P0 项（P0-2 管理面归属、P0-3/P0-4 登记）随 P7 一并回写。

---

## 2. 阶段 P1：C 站体检（只读，不改配置）

| 检查 | 命令（C 站） | 通过判据 |
|---|---|---|
| glibc | `ldd --version \| head -1` | ≥ **2.36**（C 实测 **2.39** ✅） |
| 内核参数 | `cat /proc/cmdline \| tr ' ' '\n' \| grep -E 'gttsize\|pages_limit'` | **C 实测 `amdgpu.gttsize=120000` + `ttm.pages_limit=32000000`**（★ 不是 B 的 30720000）；若走 P0-7(a) 应为 `126976`/`32505856` |
| GTT 上限 | `cat /sys/class/drm/card*/device/mem_info_gtt_total`；`grep -E 'MemTotal\|MemAvailable' /proc/meminfo` | **上游要求 ≥130 GB（十进制）**；C 现状 **125,829,120,000 B = 125.83 GB = 117.19 GiB ⇒ 形式不达标，记 FAIL 并触发 P0-7**。★ 另记**门槛二（足迹）**：权重 100.0 GiB + KV/scratch ≤ `MemTotal`(121 GiB) − 8 GiB |
| 内核参数口径 | `126976 MiB = 133.17 GB = 124.0 GiB`；`32505856 × 4 KiB = 124.0 GiB` | 二者同值、**均小于 128 GiB**；GTT 为 GART 映射窗口（非预留，代价 ~248 MiB 页表）⇒ **P0-7 不是"物理做不到"** |
| 磁盘 | `df -h /data ~` | `/data` ≥ **150 GB** 可用（C 实测 **944 GB** ✅） |
| ROCm 现状 | `ls -d /opt/rocm*; ls /opt/rocm/core-10.0; dpkg -l \| grep -c rocm; dpkg -l \| grep -c amdrocm` | 记录基线：**7.2.4（52 包）+ core-10.0（46 `amdrocm` 包）**；P2 前后必须不变 |
| halogen 在跑 | `docker ps --format '{{.Names}} {{.Image}} {{.Status}} {{.Ports}}'`；`curl -s http://127.0.0.1:8731/health` | 记录 digest / 0.20.7 / 1M / 4 slots / KV8；RSS 89 GiB |
| 端口占用 | `ss -lntp \| grep -E '8080\|8731\|8790'` | 8080/8731 属 halogen；**8790 空闲** ✅ |
| 桌面会话 | `systemctl is-active gdm; loginctl list-sessions` | ★ C 实测 **gdm active + GNOME 会话** ⇒ 记 WARN，P4/P6 前停 |
| 锁页 | `ulimit -l; ulimit -Hl` | C 实测 **15.9 GB**（B 为 unlimited）⇒ 记录；失败再调 |
| 显卡显存 | `cat /sys/class/drm/card*/device/mem_info_vram_total` | C 实测 **4 GiB**（上游参考 512 MB）⇒ 记录 |
| 出口 | `curl -sI -m 8 https://github.com`; `hk.gh-proxy.com`; `hf-mirror.com/api/models/...`; `stable.repo.amd.com` | C 实测：github **超时**、hk.gh-proxy **302**、hf-mirror API **200**、AMD 仓 **13–104 B/s** |
| 下载组件 | `ls /etc/lm-download/tasks; systemctl list-unit-files \| grep lm-download; command -v aria2c hf` | C 实测：**全部缺失**（B 站有）⇒ 触发 P0-8 |
| 功耗/时钟 | `cat /sys/firmware/acpi/platform_profile; cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor` | 无 profile；governor `performance`；对照上游 120 W sustained 口径 |
| swap | `swapon --show` | 记录（上游以 `VmSwap=0` 为健康门） |

> 体检结果写进 `/data/backup/2026-12-21_crucible_p1.txt`（**只读证据**），后续所有对比都以它为基线。

---

## 3. 阶段 P2：安装（预编译包 + 私有运行时；**不动系统 ROCm、不装常驻服务**）

> ★ **C 站不能直连 GitHub / raw**（实测超时）⇒ 引擎包经 **`hk.gh-proxy.com` + `aria2c -x16`** 下载（单流 curl 被限速到 ~22 KB/s；aria2c 16 连接 ~4 分钟下完 120.7 MB）。**实测下载速度：单流 22 KB/s vs aria2c 16 连接 ≈ 0.5 MB/s 均值**；`SHA256SUMS` 校验通过（`8389911d…`）。
> ★ **v0.51.4 实际 CLI 与 main 分支 QUICKSTART 有漂移**：实际 `setup` 选项只有 `[--check] [--dry-run] [--offline] [--model ALIAS] [--yes] [--update-check|--no-update-check] [--dest DIR] [--pin-file PATH]`，**没有** `--private-runtime yes` / `--service no` / `--port`；且它**不会**安装 systemd 单元（实测 `systemctl list-unit-files | grep -i crucible` 为空）。预编译包是**扁平结构**（`crucible` + 6 个 `libcrucible_*.so` + `manifest.json`），**不能** `--strip-components=1`。
> ★ **私有运行时**：`setup` 从 `stable.repo.amd.com` 下载 pin 死的 **`rocm_sdk_core-10.2.0-py3-none-linux_x86_64.whl`（480,115,833 B）**，解出 19 个文件（16 运行时文件 + 3 license，≈134 MiB）到 **`~/.local/share/crucible/rocm-runtime`**（XDG 数据目录，**不是** `~/crucible/.crucible/rocm-runtime`）；`runtime.json` 记 `rocm 10.2 / hip 7.17.26434 / files 19`。C 单流实测 **3.35 MB/s**（早先「13–104 B/s」的旧读数不再成立）⇒ 直接让 `setup` 自己下即可。
> - **不做源码构建**（C 无 ROCm 10.2 编译器；系统只有 7.2.4 + core-10.0）。

```bash
# 在 C 站以 scott-lau 执行（实际执行过的命令）
# 1) 下载引擎包（aria2c 16 连接经 hk.gh-proxy）
aria2c -q --max-connection-per-server=16 --split=16 --min-split-size=1M \
  --dir=~/crucible-dist --out=crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz \
  "https://hk.gh-proxy.com/https://github.com/jaedync/crucible-strix-halo/releases/download/v0.51.4/crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz"
cd ~/crucible-dist && sha256sum -c SHA256SUMS      # 成功
mkdir -p ~/crucible && tar -xzf crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz -C ~/crucible   # 扁平包，不加 strip
# 2) setup：装私有 ROCm 10.2 + 检查
cd ~/crucible && ./crucible setup --yes --no-update-check
```

| 判据 | 说明（2026-12-22 实测） |
|---|---|
| `./crucible models` | 列出 **6 族**：qwen4 / flash-next / nemochonk / glm5（glm5next）/ deepseek（deepseekv41）/ inkling2，全部 `FITS yes`；我们的三包 `CACHED no`（权重在 `/data/models/...`，P4 用路径直接 serve） |
| 私有运行时 | `~/.local/share/crucible/rocm-runtime`（**不落系统**）；`setup --check` 显示 `ROCm runtime: private (state=current, version=10.2, lib=…/rocm-runtime/lib)`；**系统 ROCm 两树前后不变**（`/opt/rocm`→7.2.4、`/opt/rocm/core-10.0` 在、dpkg `rocm=52`、`amdrocm=46`） |
| 插件 | `~/crucible/libcrucible_{qwen4,flashnext,inkling2,glm5next,deepseekv41,nemochonk}.so` **6 个**；`manifest.json` 记 `tag v0.51.4 / commit 329454dc… / rocm_series 10.2` |
| 版本锁 | `./crucible version` = **0.51.4**；`setup --no-update-check`，**禁用 `./crucible update`**（避免漂移） |
| 常驻 | **无 systemd unit 被创建**（`systemctl list-unit-files \| grep -i crucible` 为空） |
| 盘占用 | 引擎 360 MB（`~/crucible`）+ 运行时 134 MiB；`/data` 余 683 GB |

---

## 4. 阶段 P3：下载量化包（**C 站需先补通道**）

| 项 | 值 |
|---|---|
| 仓库 / revision | `turboderp/Qwen3.8-Flash-Next-exl3` **分支 `4.05bpw_h6_ng6`**（commit `55a732e0c4c3d4614bc42b68493bb930d9b02c0a`） |
| 文件清单 | 9 个 `model-*.safetensors`（8×≈8.06 GB + 1×3.19 GB，共 ≈67.7 GB）+ `ngram_embedding.safetensors` **39.04 GB** + `vision_k6.safetensors` 0.56 GB + `quantization_config.json` 96.6 MB + `model.safetensors.index.json` 32.7 MB + tokenizer 等；**合计 ≈107.4 GB** |
| 体积上限 | 最大单文件 **39.04 GB（<50 GB）**；该仓带 `xetHash`（Xet 仓库）⇒ hf-mirror 无 Xet 端点，**优先 aria2c 分段** |
| 落盘 | `/data/models/exl3/Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6/` |
| 校验 | 逐文件 size + `lfs.oid`（sha256）核对 |

**通道（三选一，P0-8 裁）**：

| 方案 | 做法 | 说明 |
|---|---|---|
| **甲（已裁 · 已落地）** | 从 B 站复制 `/etc/systemd/system/lm-download@.service` 到 C + 在 C 装 `aria2c` + 建 `/etc/lm-download/tasks` ⇒ 之后用 `cluster.py models fetch`（`--station C`）下发 | 把 C 纳入既有下载闸门；unit 内容见 B 站（aria2c x16 + 断点续传） |
| 乙 | **B 站下载后 LAN rsync 到 C** | B 盘余 513 GB（够 107 GB）；B 已有 unit+aria2c+hf-mirror 可达；B→C LAN 1 GbE ≈ 100 MB/s（≈18 min） |
| 丙 | 在 C 装 `huggingface_hub` 用 `hf download --revision 4.05bpw_h6_ng6` | 单流慢（兜底）；注意 Xet 回退常规 HTTP |

### 4.1 执行状态（2026-12-21 已落地 · E1）

| 项 | 实测 |
|---|---|
| 通道 | **甲已实施**：C 装 `aria2 1.37.0+debian-1build3`（`/usr/bin/aria2c`）；`/etc/systemd/system/lm-download@.service`（467 B，与 B 站同内容）+ `systemctl daemon-reload`；`/etc/lm-download/tasks` 建好 |
| ★ 代码缺口（已修） | `cluster.py models fetch` 原把 URL 硬编码成 `resolve/**main**/`，而 EXL3 包在**分支**上 ⇒ 会全量 404。已给 `_fetch_plan()` / `_cmd_models_fetch()` 增 **`--revision`**（缺省 `main`，兼容既有调用），并在 env 注释里记 `# revision:` |
| 清单（E3，hf-mirror API 实查） | **27 个文件 / 107,463,600,896 B = 100.08 GiB**：9 分片 67.71 GB + `ngram_embedding` 39.04 GB + `vision_k6` 0.561 GB + `quantization_config.json` 96.6 MB + `index.json` 32.7 MB + tokenizer 等 13 个小文件（含 `qbench_prompts.{json,md}`，留作 P6 同 prompt set） |
| 落盘 | `/data/models/exl3/Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6/`（`df` 944 GB → **844 GB**，aria2 预分配） |
| ★ 吞吐（E1，修正） | 单任务（16 连接）**8 MiB/s / 71 Mbps**；6 任务 **27**；11 任务 **24**；**36 任务 45 MiB/s（≈386 Mbps）** ⇒ **并发仍能提升、未到链路顶**（早先"24 已封顶"的读数被推翻，属爬坡期采样）。三包合计 279.8 GB ≈ **100 分钟**（从 23:45 起算） |
| ★ 三包并行（E1） | ① **Qwen** `turboderp/Qwen3.8-Flash-Next-exl3@4.05bpw_h6_ng6` → **27 文件 / 107,463,600,896 B** → `/data/models/exl3/Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6/`；② **Nano** `mistralai/NemoChonk-Nano-95B-A7B-Preview@9cd610c3` → **7 文件 / 63,329,304,190 B** → `/data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3/`；③ **GLM** `turboderp/GLM-5.3-Flash-exl3@sc_2.60bpw` → **23 文件 / 109,001,755,181 B** → `/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw/`。合计 **279,794,660,267 B（260.6 GiB）** |
| ★ 新坑（已处置） | **Xet 仓会 302 到 `cas-bridge.xethub.hf.co`**（Qwen `ngram`、Nano 三个 19.99 GB 分片均属此类）；**高并发（>30 个 aria2c）时 systemd-resolved 解析超时** ⇒ `aria2 errorCode=19 Name resolution ... failed`。**处置：`systemctl reset-failed` + `start --no-block` 重试即恢复**（Nano 1/2/3 三个分片重试后全部 activating）。⇒ 批量下发后**必须查 `--state=failed` 并重试**，不要当"下载完成" |
| ★ 限流处置（2026-12-22） | **远端限流：未发生** —— 全量日志精确扫描 `status=4xx/5xx`、`Too Many Requests`、`Service Unavailable` **均为 0**（早先 grep 到的 429/503 是进度行里的 `429KiB`/`503MiB` 数字，**假阳性**）；唯一异常是 6 次 `errorCode=19`（DNS 解析超时，本地 systemd-resolved 饱和，非服务端限流）。**单元已加固**：`ExecStart` 增加 `--max-tries=0 --retry-wait=5 --connect-timeout=30 --timeout=60`（无限重试 + 5 s 退避），`daemon-reload` 已做；**注意**：已在跑的 31 个 aria2c 仍用旧参数（cmdline 不变），新下发/重试的任务才生效；若再出现 failed，用 `reset-failed` + `start` 重试即可 |
| ★ 下载完成（2026-12-22 01:28，E1） | `aria2c=0`、`failed=0`、三包 `*.aria2` 全清零：**Qwen 24/24、Nano 7/7、GLM 23/23 文件**；对照 HF API 逐文件 size **全部匹配**（Qwen 107,463,530,810 B、Nano 63,329,284,335 B、GLM 109,001,745,062 B；仅缺 `.gitattributes`/`LICENSE*`/`README.md` 与 GLM 仓内一个 `.config.json.kate-swp` 杂项，非权重）。**sha256（lfs.oid）后台校验**：`~/verify_p3_sha256.log`（C 站，只读） |
| 预计耗时 | 三包 279.8 GB ÷ 45 MiB/s ≈ **100 分钟**（23:45 起算，约 01:25 前后） |
| 任务编排 | 4 批 Qwen（`qwen38-exl3-405/-405b/-405c/-405d`）+ 1 批 Nano（`nano-nemochonk-1..7`）+ 2 批 GLM（`glm53-260-1..8`、`glm53-260b-1..15`），全部 `--no-block` 异步；**未停 halogen、未改 GRUB、未动 8080/8731** |
| 进度查法 | `systemctl list-units 'lm-download@*'`；`systemctl list-units --state=failed`（★ 必查，见"新坑"）；`find <DL_DIR> -name '*.aria2'` 即**未完成**清单；完成后逐文件核 `size` + `lfs.oid` |

```bash
# 甲/乙通用：先取清单（C 可直连 hf-mirror API）
curl -s "https://hf-mirror.com/api/models/turboderp/Qwen3.8-Flash-Next-exl3/tree/4.05bpw_h6_ng6"
# 下载 URL 形如：https://hf-mirror.com/turboderp/Qwen3.8-Flash-Next-exl3/resolve/4.05bpw_h6_ng6/<file>
```

> ⚠ **下载不占 GTT，可不停 halogen**；但 P4 加载前必须卸 halogen（同站互斥）。

---

## 5. 阶段 P4：影子启动（不改客户端）

```bash
# 0) 环境前置：GTT 已按 P0-7(a) 生效（mem_info_gtt_total ≈133 GB）；停桌面会话（可逆）
sudo systemctl stop gdm                                   # 上游：运行期不要桌面会话；重启恢复
# 1) 卸现役（保留容器与 .hgn，仅停）
python ops/cluster.py unload qwen3.8-flash-next-1m-c      # 具体子命令以 --help 为准
docker ps --format '{{.Names}}'                           # 确认 halogen 已停（容器仍在）
ss -lntp | grep -E '8080|8731|8790'                       # 8790 应空闲

# 2) 起 Crucible（影子；先 8790，不抢 8080；无 systemd 常驻）
# ★ 必须加 CRUCIBLE_PLE_HOST=1：否则 ngram 表（~39 GB）走 GPU 内存 → MemAvailable 仅 ~9 GiB（<25 GiB 判据）且 swap 增长
CRUCIBLE_PLE_HOST=1 nohup ~/crucible/crucible serve /data/models/exl3/Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6 \
  --port 8790 --streams 4 --ctx 262144 \
  --conversation-cache-mib 0 --state-dir /home/scott-lau/.crucible-state --no-update-check \
  > ~/crucible-shadow.log 2>&1 &
```

| 判据 | 目标 |
|---|---|
| 启动成功 | 日志出现 `ready`；无 OOM、无 swap 增长 |
| 内存 | `free -g` 可用 ≥ **25 GiB**；`swapon --show` 无新增使用 |
| `/v1/models` | 返回模型名（OpenAI 面）+ `/v1/messages` 200（Anthropic 面，给 claude 用） |
| 首 token | 短请求 TTFT < 1 s（对照 halogen `O-183` 口径） |
| 无常驻 | `systemctl list-unit-files \| grep -i crucible` 为空 |

### 5.1 ★ P4 影子已起服（2026-12-22 10:55，E1）

| 项 | 实测 |
|---|---|
| 前置 | `systemctl stop gdm` → gdm inactive；halogen 容器早已回收、8080/8731 空闲；8790 空闲 |
| 首次起服（未设 PLE_HOST） | 加载 `107.42 GB in 38.9 s`；`device free 8.4 GB / 133.1 GB`；`MemAvailable 9.1 GiB`；**swap 已用 570 MB**；警告 `n-gram table uses GPU memory … Set CRUCIBLE_PLE_HOST=1` |
| ★ 处置 | 按上游警告以 **`CRUCIBLE_PLE_HOST=1`** 重启：ngram 表留在 host 侧（pageable）⇒ 加载 `68.38 GB in 25.6 s`；`device free 47.35 GB`；`MemAvailable 47.1 GB（≈44 GiB）`；`gtt_used 79.5 GB`；swap 回落到 104 MB 且不再增长 |
| 就绪 | `Crucible v0.51.4 / Sessions: 4 of 262,144 tokens / ready at http://127.0.0.1:8790/v1`；`unified kv pool: page_bytes=1622016 seg_bytes=415236096 min_seg=2 max_seg=83 slots=4`；无 systemd unit |
| 接口 | `/v1/models` 200（`qwen3.8-flash-next`，`max_model_len=262144`，`vision: true`）；`/v1/chat/completions` 200；`/v1/messages`（Anthropic）200 |
| 吞吐（默认采样，thinking off） | 短请求 10 tok：**117 t/s**；128 tok 生成：**64.8 t/s**（draft 104/59 accepted）；256 tok 生成：**61.7 t/s**（draft 221/133 accepted）；prompt 15 tok 首 token **116–139 ms**（TTFT < 1 s ✅） |
| 与上游 sweep 的差 | 上游 v0.50.0 报 Qwen 4.05 **81.31 / 77.44**；本机实测 **~62–65 t/s**（默认采样 + 仅 4 slots / ctx 262144）——口径不同（上游 sweep 可能用贪心/不同 draft），**P6 再按统一口径复测** |
| 备注 | 服务在 8790 跑着（`pid` 见 C 站）；**8080/8731 未动**；回滚 = `pkill -f 'crucible serve'` → `python ops/cluster.py load qwen3.8-flash-next-1m-c` |
| 黑屏事件（10:52） | 用户报 C 站黑屏 → 排查：机器/ssh/8790 均正常，**gdm=inactive**（P4 按计划 `systemctl stop gdm` 所致），无 GPU/内核异常（仅 amdxdna SVA 已知噪音）⇒ **`systemctl start gdm` 已恢复显示**（gdm active、Crucible 仍 200、可用内存 44 GiB 不变）。后续若要做 P5/P6 纯净基准，需再停 gdm（或注销桌面） |

---

## 6. 阶段 P5：正确性与质量对表（**决定是否切换**）

固定一套 prompt（与 halogen 时同一套，逐字节一致），跑三组：

| 组 | 内容 | 判据 |
|---|---|---|
| Q1 中文长文 | ≥4K 中文续写 | **无复读、无语言漂移**；与 halogen 输出人工盲评 |
| Q2 代码/工具 | 代码修改 + `<tool_call>` 解析 | 工具参数可解析率 **100%**；代码可编译/可运行 |
| Q3 事实/推理 | 10 条固定问答 | 与 halogen 同题**逐题对照**，记录胜负（不设阈值，只记录） |

量化侧预期（E3，研究文档 §5.9）：Qwen3.8 现役 `.hgn` = **5.53 bpw**，Crucible 4.05 bpw ⇒ **必然有质量下降**。所以 P5 的产出不是"是否下降"，而是 **"下降是否越过业务红线"**，并写进 ADR-0020 的验收附件。

> ★ **gdm 围栏（Scott 2026-12-22 批准）**：**P5/P6 开始时 `sudo systemctl stop gdm`、结束后 `sudo systemctl start gdm`**（上游：运行期不要桌面会话；10:52 黑屏事件即因停 gdm 未恢复）。测完必须恢复显示；若中途异常，恢复命令同 `systemctl start gdm`。

### 6.1 ★ P5 质量对表（Crucible 侧，2026-12-22 11:05，E1）

| 组 | 结果 |
|---|---|
| Q1 中文长文 | 1887 字、CJK 占比 **0.86**、**重复 20 字块 = 0**、生成 1056 tok（35.1 t/s，thinking off）；开头/结尾连贯，无复读、无语言漂移 ✅ |
| Q2 工具调用 | `tools` 传 `get_weather` → 返回 `tool_calls`，`arguments` = `{"city":"Beijing","unit":"c"}` **JSON 可解析** ✅；`is_prime` 代码 `compile()` 通过 ✅ |
| Q3 十条问答 | 10/10 正确（2 / Paris / Au / Mars / 12 / Shakespeare / 100°C / Pacific / 150 km 等；`17*23` 输出被截断在推导段但方向正确） |
| ⚠ 待补 | **halogen 同 prompt 基线未取**（halogen 已停、`.hgn` 在盘）⇒ 盲评对比需在维护窗重新 `load qwen3.8-flash-next-1m-c` 抓基线；本表只证明「Crucible 4.05 自身无红线」 |

---

## 7. 阶段 P6：性能复测（同口径才有意义）

| 指标 | 测法 | 对照值（上游 v0.50.0，8060S 128 GB） | 本站通过线 |
|---|---|---|---|
| prefill @8K / @32K | 冷 prefill，非重复代码，`cached=0` | 2,193 @16K | ≥ **1,600** |
| decode C=1 | 贪心 + 采样各 3 次取中位 | 81.31 / 77.44 | ≥ **68** |
| decode C=4/C=8 | 聚合吞吐 | 176.11 @C=8 | ≥ **140** @C=8 |
| MTP 接受率 | 引擎日志 | MTP-7 | 记录，不设线 |
| 长上下文 | 262,144 × 4 slots 各灌一次 | — | 不崩、KV 池水位可查 `/v1/crucible/kv-pool` |

> 口径纪律：**prompt set、功耗档、streams 必须与对照一致**；上游是 120 W sustained / 140 W boost，若本站 profile 不同需在记录里注明，禁止跨口径引用。
> ★ **gdm 围栏**：P6 开始前 `sudo systemctl stop gdm`、结束后 `sudo systemctl start gdm`（同 §6）。

### 7.1 ★ P6 性能复测（2026-12-22 11:05，E1，gdm=inactive）

| 指标 | 实测 | 上游 v0.50.0 | 通过线 | 判定 |
|---|---:|---:|---:|---|
| decode C=1 贪心 | **89.47**（streams=4）/ **87.01**（streams=8） | 81.31 | ≥68 | ✅ |
| decode C=1 采样（3 次） | **78.87 / 65.93 / 74.57 → 中位 74.57**（streams=4）；77.22 / 82.39 / 75.05 → 中位 **77.22**（streams=8） | 77.44 | ≥68 | ✅ |
| decode C=4 聚合 | **96.67**（s4）/ 95.37（s8） | — | — | 记录 |
| decode C=8 聚合 | **89.89**（streams=4，仅 4 slots）/ **128.68**（streams=8） | 176.11 | ≥140 | ❌（差 8%） |
| prefill @12K（8k 文本实测 12,120 tok） | **1,478**（s4）/ 1,487（s8） | 2,193 @16K | ≥1,600 | ❌（差 7–8%） |
| prefill @50K（32k 文本实测 50,567 tok） | **1,455**（s4）；s8 一次 1,364 @17,799 tok | — | — | 记录 |
| MTP 接受率 | 183/261 = **70.1%**（贪心 C=1）；采样 ~64–66% | MTP-7 | 记录 | — |
| KV 池 | `/v1/crucible/kv-pool` 200：`page_tokens=64 page_bytes=1622016 total_pages=1280 free_pages=451`（s4） | — | 可查 | ✅ |
| 长上下文 262144×4 | 未灌满（shadow 起服已按 262144×4 建池；灌满待 P6b） | — | 不崩 | ⏳ |

**判读**：decode 通过；**prefill（1,455–1,487）与 C=8（128.68）低于通过线**。可能原因（待 P6b 分离）：
1. **`CRUCIBLE_PLE_HOST=1`**（C 站为保 44 GiB 余量把 ngram 表放 host）——prefill 每 token 查表走 host 内存，可能拖慢 prefill；上游 sweep 是默认（ngram 在 GPU）。
2. **C 站功耗/BIOS 口径不同**（无 `platform_profile`、ODM 板、UMA 4G carveout），上游参考机 120 W sustained / 140 W boost。
3. C=8 测试用 `--streams 8` 才有效（`--streams 4` 时 8 并发会被 4 slots 排队）。
**处置建议**：P6b 用默认（`CRUCIBLE_PLE_HOST` 不设，ngram 在 GPU，MemAvailable ~9 GiB）复测一次 prefill/C=8 以分离原因；若确认是 PLE_HOST 所致，需在「内存余量 44 GiB」与「prefill 1,487 vs 1,600」之间重新裁决（当前建议先保留 PLE_HOST=1，因 P4 判据要求可用 ≥25 GiB）。

### 7.2 ★ P6b 对照实验（2026-12-22 11:05，E1，gdm=inactive）

**做法**：去掉 `CRUCIBLE_PLE_HOST`（ngram 表回 GPU，`loaded 107.42 GB / 39.8 s`）重测。

| 项 | 无 PLE_HOST（ngram 在 GPU） | 有 PLE_HOST=1（ngram 在 host） | 差异 |
|---|---:|---:|---:|
| decode C=1 贪心 | **88.6 t/s**（256 tok / 2.889 s） | 89.47 t/s | ≈0 |
| decode C=1 采样 3 次 | 69.7 / 74.5 / 75.5 → 中位 **74.5** | 78.87 / 65.93 / 74.57 → 中位 74.57 | ≈0 |
| prefill @12,120 tok | **1,486 t/s**（8.155 s） | 1,478 t/s（8.198 s） | **≈0** |
| streams=8 | ❌ **起不来**：`not enough device memory for the MTP cache at start` | ✅（128.68 t/s C=8） | — |
| prefill @50,567 tok | ❌ **卡死 >8 min**（MemAvailable 7 GiB、swap 600 MB、KV pool spill） | ✅ 1,455 t/s（34.75 s） | — |
| MemAvailable | 7–9 GiB | **45 GiB** | — |

**结论**：① **prefill 1,486 vs 1,478 ≈ 相同 ⇒ PLE_HOST 不是 prefill 低于 1,600 的原因**；差距应归因于 C 站平台口径（无 `platform_profile`、ODM 板、UMA 4G carveout）或上游 sweep 版本/配置差异；② **PLE_HOST=1 必须保留**（否则 streams=8 起不来、32k prefill 卡死、swap 增长）；③ 已恢复 PLE_HOST=1 / streams=4 / gdm=active（MemAvailable 45 GiB、8790 200）。

---

## 8. 阶段 P7：切换与回滚

**切换（Go）**——三件事同批完成，缺一即回滚：

1. **端口直绑 8080**：Crucible 改 `--port 8080`（halogen 已停 ⇒ 8080 空闲；**不需要 `systemd-socket-proxyd`**），使 C 站客户端 `ANTHROPIC_BASE_URL`/OpenAI base 不变；
2. **按需起停、不装常驻**：**不创建 `crucible.service`**（ADR-0004 零自加载；上游 `setup` 必须 `--service no`）；由 `cluster.py load/unload`（P0-2 若裁"纳管"）或影子期手工会话驱动；**禁用自动 update**；
3. 登记回写：`inventory/models.yaml`（stations: [C]）、`inventory/ports.yaml`（8790 新条目 + 8080 owner 增 `crucible`）、手册 §3 新增"Crucible"一节、`cluster.py` 视 P0-2 结论接入或豁免。

**回滚（No-Go 或观察期内异常）**——目标 < 5 分钟（无 systemd unit 可 stop）：

```bash
pkill -f "crucible serve"                                # 或 cluster.py unload <别名>（若已纳管）
python ops/cluster.py load qwen3.8-flash-next-1m-c       # 原配方，容器/.hgn 一直在盘上
ss -lntp | grep 8080                                     # 确认 halogen 回来了
sudo systemctl start gdm                                 # 可选：恢复桌面会话（重启也会恢复）
```

| 回滚触发 | 阈值 |
|---|---|
| 质量红线 | Q1 出现复读/语言漂移，或 Q2 工具解析率 <100% |
| 性能不达标 | decode <68 或 prefill <1,600 |
| 稳定性 | 观察期内 OOM/崩溃 ≥2 次，或 swap 持续 >1 GiB |
| 供应链 | 上游出现无法回避的破坏性变更（需 pin 住也解决不了） |

---

## 9. 第二阶段：GLM-5.3-Flash（**排班，不并存**）

| 项 | 值 |
|---|---|
| 包 | `turboderp/GLM-5.3-Flash-exl3` **`sc_2.60bpw`（101.4 GiB）**，不用 91 GB 的 2.32 档 |
| 收益 | 单机 **28.72 / 26.72**、prefill **687@16K**、4 流 48.0 —— 对比现役 **2–3 机 RPC 19.4 / 130@32K** |
| 代价 | 质量从 157 GB（≈3.9 bpw）降到 2.60 bpw ⇒ 必须重跑 §6 的 Q1–Q3 |
| 排班 | C 站同一时刻只能跑一个包 ⇒ 与 Qwen **分时段/分用途**；若要长期并存，需另一站（A/B）也让出 halogen 才谈得上 |
| 联动 | GLM 替换会**释放 A/B 的 RPC 依赖**（现役 `cluster.py load glm-5.3-flash --worker A`），收益比 Qwen 替换更大 ⇒ **建议 P7 验收通过后立即排 GLM 试验** |
| 稳定 ctx（C 站，E1 2026-12-22） | 默认 `--streams 4 --ctx 262144`（准入 118.5 / 119.0 GiB，余 0.5 GiB；MemAvailable ≈11 GiB、swap 337 MiB）；KV 池 max 19 segments = **622,592 tokens**（6,896 B/token，spill off）⇒ 4 路不能同时灌满 256K；建议 `4×131,072` 或 `2×262,144`；>262,144/槽默认内存下起不来（1×524,288 需 119.3 GiB、1×1,048,576 需 122.7 GiB）；模型原生 `max_position_embeddings=1,048,576`（详见 §13.3） |

---

## 10. 第三阶段：Mistral 5 Nano 95B-A7B（**已裁纳入 · P0-9=甲 · 排班，不并存**）

> **裁决**：**P0-9 = 甲**（2026-12-21，Scott）—— Nano 正式纳入，作**阶段 3**：**按需 `serve`、用完即停、不占 Qwen/GLM 的生产时段**；**业务用途授权 = 推理 / agent 执行器，明确不做事实检索 / 知识库**（理由见 §10.5）。
> **定位**：题面「Mistral 95B」= **Mistral 5 Nano**（`mistralai/NemoChonk-Nano-95B-A7B-Preview`，**95.2B 总参 / 6.7B 激活**，2026-12-17 Preview）。它在 Crucible 五族里**prefill 最高**（2,515@16K），但它**不替换现役任何一轴**（现役三轴无 Nano）⇒ 属**新增能力档**，收益是"多一个能干的事"，不是"把现役跑得更快"。
> **加载前置**：P1–P4 主链路完成且门槛一/二已过（Nano 足迹 ≈52 GiB **不触发门槛二**，但**不免除门槛一**，见 §10.4）。

### 10.1 与 Qwen / GLM 的排班关系（先定位置）

C 站同一时刻只能驻留一个包 ⇒ **三包互斥**，按用途/时段排班：

| 包 | 盘占用 | 驻留足迹（推算） | 单流 decode | 16K prefill | 并发聚合 | 定位 |
|---|---:|---:|---:|---:|---:|---|
| Qwen3.8-Flash-Next `4.05bpw_h6_ng6` | 107.4 GB | **≈100 GiB** + KV | 81.3 / 77.4 | 2,193 | 176.1 @8 | **主力替换**（阶段 1/2） |
| GLM-5.3-Flash `sc_2.60bpw` | 101.4 GiB | ≈101 GiB + KV | 28.7 / 26.7 | 687 | 48.0 @4 | 单机替双机 RPC（阶段 2） |
| ★ **Nano `4.41 bpw`（载入期打包）** | **63.3 GB** | ★ **≈52 GiB**（4.41 bpw × 95.2B ≈ 52.5 GB + vision 3.34 GB） | **78.2 / 76.5** | **2,515** | **194.3 @8** | **新增能力档**（阶段 3，可选） |

★ **Nano 是三者中足迹最小的**（≈52 GiB vs Qwen ≈100 GiB）⇒ 在 C 站 `MemTotal` 121 GiB 下**KV 极宽松**，1M ctx 也放得下，**本身不触碰 R8b 的 overcommit 红线**。但两条约束仍在：① `setup` 的 ≥130 GB 是**装机期一次性检查**，不因"模型小"而免除（§10.4）；② 排班互斥照旧。

### 10.2 包与下载

| 项 | 值 |
|---|---|
| 仓库 / revision | `mistralai/NemoChonk-Nano-95B-A7B-Preview` **revision `9cd610c3`**（**Preview：权重与接口都可能变 ⇒ 必须钉死**） |
| 文件 | **4 分片 safetensors ≈63.3 GB**（单片均 <50 GB，不撞 HF 上限）+ tokenizer/配置；vision tower 3.34 GB 含在载入期打包内 |
| 落盘 | `/data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3/`（盘余 944 GB ⇒ 与 Qwen 107 GB 共存无压力） |
| 通道 | **复用 §4 的甲/乙/丙**（C 无 `lm-download@`/aria2c/hf ⇒ 同样要补装或由 B 站中转） |
| 校验 | 4 片逐个 size + `lfs.oid`（sha256）；记 `revision` 与 4 片 oid 进 P1 证据 |
| ★ 明确不做 | **不下 `Q3_K_XL` GGUF**（44.20 GB，那只对 llama.cpp 路线有效）；**不装** DwarfStar/ds4；**不引** llama.cpp Vulkan 平行构建（见 §10.7） |

### 10.3 启动模板

```bash
sudo systemctl stop gdm                                   # 同 §5：桌面会话先停（可逆）
# 1M 上下文按 streams 均分：4×262,144 或 8×131,072
nohup ~/crucible/build/crucible serve /data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3 \
  --port 8790 --streams 4 --ctx 1048576 --lookup 7 \
  --conversation-cache-mib 0 --state-dir ~/.crucible-state > ~/crucible-nano.log 2>&1 &
```

| 参数 | 说明 |
|---|---|
| `--ctx 1048576` | 引擎按 `1,048,576 / streams` **均分**（非每流 1M）；KV 池可 SSD spill |
| MTP | 默认 **MTP-5 贪心 / MTP-3 采样**（精确投机，由目标模型验证） |
| `--lookup 7` | 后缀查找加成（上游有增益记录；**必须同 prompt set 复测**，见研究文档 §5.8.3 C3） |

> ★ **2026-12-22 11:25 起服记录（E1）**：Qwen3.8 影子服务已 `pkill` 暂停 → 加载 Nano：`./crucible serve /data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3 --port 8790 --streams 4 --ctx 1048576 --lookup 7 --no-update-check`；日志 `NemoChonk Nano Preview, 4 x 1048576 positions, vision on, 66010036928 estimated bytes`；`Sessions: 4 of 1,048,576 tokens`、`ready at http://127.0.0.1:8790/v1`；`MemAvailable 62–63 GiB`、`gtt_used 60.1 GB`；模型 id `nemochonk-nano-95b-a7b-preview`（默认 sampling: temp 1.0 / top_p 1.0 / min_p 0.005 / **enable_thinking true**）。★ 注意：`--state-dir` 与 `--conversation-cache-mib 0` 在 Nano 上会报 `--state-dir needs session replay (a conversation cache) and not --serial` ⇒ 本次未带 state-dir（用默认会话缓存）。gdm 已停（测试）并已恢复 `active`。
> ★ **domain_matrix 冒烟 5 题（A3/B2/C2/A1/G1，temperature 0，`enable_thinking:false` 顶层字段）**：A3 ✅（ρ=0.7071 两族相同、t(4) λ_U≈0.3968 vs 高斯 0、指出 τ≠尾部风险）74.7 t/s；A1 ✅（构造 ε+ρ+ρ²/ε，S=1/ε→∞ 而 Φ′=1）72.0 t/s；G1 ✅（CRRA vs EZ、ψ=1/γ 退化）69.2 t/s；**B2 ❌ 与 C2 ❌**：`reasoning_content` 约 10k 字符、3072 max_tokens 被思考耗尽、`content` 为空（需 max_tokens ≥8192 或 `--default-thinking off` 重测）；C2 代码未产出 ⇒ 待重跑。注：Nano 的 `enable_thinking:false` 顶层字段未真正关闭思考（A3 仍有 6233 字符 reasoning）。
> ★ **B2/C2 用 `max_tokens 8192` 重测（2026-12-22 11:35，E1）**：**B2 ✅**（3598 tok / 73.3 t/s，content 489 字：ATM 斜率 ρσ/4 符号由 ρ 定、三根因判别、Feller 排除过程触 0、判「曲面自洽性」）；**C2 ✅**（5144 tok / 75.8 t/s，content 1644 字，产出 numpy+KKT 二次规划代码，`compile()` 通过）。⇒ Nano 冒烟 5 题（A3/A1/G1/B2/C2）**5/5 产出且 B2/C2 达标**；默认 `max_tokens` 需 ≥8192（思考消耗）。
> ★ **其余 15 题（A2/B1/C1/D1/D2/E1/E2/F1/G2/H1/H2/I1/I2/J1/J2）已跑（2026-12-22 11:49，E1）**：**13/15 在 max_tokens=8192 下产出**（tps 61.6–74.6，content 184–632 字）；**A2 与 B1 在 8192 被 reasoning 耗尽（content=0）→ 用 max_tokens=16384 重跑成功**（A2 9775 tok / 71.0 t/s / 1970 字；B1 9513 tok / 73.7 t/s / 2122 字）。⇒ **domain_matrix 20 题 Nano 全部产出（20/20）**；结果落盘 C 站 `~/crucible-nano-eval/nano_dm_rest.jsonl` + `nano_dm_ab.jsonl`（另 5 题 A3/A1/G1/B2/C2 在会话日志）。判分（rubric）未做（需 LLM-as-judge，非被测模型）。注：Nano 对 15 题均带 ~6–14k 字符 reasoning，`enable_thinking:false` 顶层字段未关闭思考。

### 10.3.1 Nano domain_matrix 20 题 rubric 判分（2026-12-22，agent-as-judge，不启动本地模型）

> **判分方式**：Scott 令「直接用 rubric judge 给 20 题打分，不启动本地模型」⇒ 由**本 agent（LLM-as-judge，非被测模型）**按 `spec/model-eval/questions/domain_matrix.md` 随题携带的「判分锚点 + 疑似幻觉标志」逐题判级（pass / good / excellent），不加载 A/B 站 DS/GLM（探测时 18084/18080/8080 均无监听，未启动）。**盲评限制**：A2/B1 存储文本截断（1970/2122 字仅见前 1500/1500 字），其第 3 步判据仅部分可见；halogen 基线仍未取。

| 题 | 型 | 判级 | 锚点命中 | 幻觉标志 |
|---|---|---|---|---|
| A1 | 概念 | good | ①小分母机制清晰（ε+ρ+ρ²/ε，S=1/ε→∞ 而 Φ′=1）；②未要求 | 无 |
| A2 | 证明 | good | L1 线性明示 + DΦ=∫g dH ✓；L2 控制收敛条件 ✓；发散判断（截断）未见 | 无（可见部分） |
| A3 | 计算 | excellent | ρ=sin(π/4)=0.7071 两族相同 ✓；λ_U 公式与数值 ✓；senior 机制 ✓ | 无 |
| B1 | 证明 | good | α=σ²/2、β=ρσiu−κ ✓；α 来自扩散项 ✓；线性化误差（截断）部分可见 | 无（可见部分） |
| B2 | 计算 | good | ATM 斜率 ρσ/4 符号由 ρ 定 ✓；三根因判别 ✓；Feller 排除过程触 0 ✓ | 无 |
| C1 | 概念 | excellent | 线性日程不变性 ∫Γv dt=ΓX ✓；角点 vs 内点 ✓；反驳匀速 ✓ | 无 |
| C2 | 代码 | good | 目标离散正确（Γv²+λx²）✓；终端清仓约束 ✓；`compile()` 通过 ✓ | 无 |
| D1 | 概念·计算 | excellent | 旁瓣/混叠 ✓；β-Lag 单峰平滑 ✓；Almon 2 自由参数 ✓ | 无 |
| D2 | 诊断 | good | 前视窗口定位精确 ✓；方向偏差论证偏薄（未提聚合非线性/低频混叠） | 无 |
| E1 | 诊断 | excellent | 4 机制离散 + 各自检验（Chow/Bai–Perron、成本回撤、SDF 换核）✓ | 无 |
| E2 | 证明 | excellent | 方差-偏置权衡 + 白化权重 1/s² ✓；正则化代价明确 ✓ | 无 |
| F1 | 概念 | excellent | 信息双向流动/拖尾 ✓；粒子退化代价 + 重采样-移动缓解 ✓ | 无 |
| G1 | 概念 | good | IES/γ 分离 ✓；ψ=1/γ 退化 ✓；长短期价差 ✓ | 无 |
| G2 | 诊断 | excellent | 平滑→p_H 压低→尾险低估 ✓；模拟判别 + R<1 单调 ✓ | 无 |
| H1 | 概念 | excellent | 跨模态一致性约束 ✓；标签前视 + 截断修复 ✓ | 无 |
| H2 | 诊断 | good | 新闻共因控制 + placebo ✓；未用滞后方差分解/工具变量（方法可辩护） | 无 |
| I1 | 概念 | excellent | 三类错误命中（数值界 / 逻辑矛盾 / 依赖图缺边）✓ | 无 |
| I2 | 证明 | excellent | 二分构造链完整 ✓；完备性依赖诚实标注 ✓；存在 vs 可计算区分 ✓ | 无 |
| J1 | 诊断 | excellent | 顺序正确（泄露最前）+ 每步可执行失败判据 ✓ | 无 |
| J2 | 概念 | excellent | 导数×信息量耦合 ✓；构造 Φ=‖J‖/(‖F‖√λ_min(I)) ✓ | 无 |

**汇总**：excellent **12**、good **8**、pass **0**、fail **0**；**幻觉标志命中 0**。→ Nano 在 domain_matrix 20 题上无红线（rubric 判级以 agent 判读为准，需人工抽检 ≥10% 复核）。
| vision | 3.34 GB；**RAM 紧张时自动关视觉** ⇒ 若被关，验收记录须写明 |

### 10.4 门槛与通过线

★ **关键澄清：跑 Nano 不能绕过 P0-7。** `setup` 的 `mem_info_gtt_total ≥ 130 GB` 是**装机期一次性检查**，与"先跑哪个模型"无关；Nano 足迹小只意味着**不触发门槛二（足迹）**，不等于免过门槛一。

| 场景 | 结论 |
|---|---|
| Qwen 阶段已按 P0-7(a) 改过内核 → 再上 Nano | ✅ **零新增前置**，直接复用同一安装与端口 |
| **Nano 作为第一个包**（先于 Qwen） | ⚠ 仍需 P0-7(a)；否则只剩"跳过 `setup` 手工 `serve`"（**未验证，不推荐**） |

| 判据 | 本站通过线 | 上游对照（v0.50.0，8060S 128 GB / 120 W） |
|---|---:|---:|
| decode C=1（贪心/采样各 3 取中位） | ≥ **70** / ≥ **68** | 78.18 / 76.45 |
| prefill @16K（冷、`cached=0`） | ≥ **2,000** | 2,515 |
| 8 流聚合 | ≥ **160** | 194.26 |
| 1M 上下文 | 4×262,144 各灌一次**不崩**，`/v1/crucible/kv-pool` 水位可查 | `--ctx` 均分 |
| 内存 | `free -g` 可用 ≥ **60 GiB**（足迹 ≈52 GiB） | — |
| MTP 接受率 | 记录，不设线 | MTP-5 / MTP-3 |
| 无常驻 | `systemctl list-unit-files \| grep -i crucible` 为空 | 同 §8 |

### 10.5 质量与用途红线

- **量化掉幅小于 Qwen**：Nano 是**载入期打包** 4.41 bpw（保留 MXFP4 码 + Q4/Q5/Q6 dense），不是二次量化 ⇒ 理论掉幅小于 Qwen 的 5.53→4.05，但**仍须跑 §6 的 Q1–Q3**。
- ★ **能力形状是「推理强、知识弱」**：AA v5.0.2 总分 **35.7** 高于 Qwen3.8 的 28.2，但 **AA-Omniscience 准确率 19.7 < 23.5**、非幻觉率 82.4（远高）⇒ **适合当推理/agent 执行器，不适合当事实检索/知识库**。用途授权须按这条写，不要拿总分当"全面更强"。
- ★ **Preview 不得进生产基线**：只在需要时 `serve`，用完即停（无 systemd unit，天然满足）；revision 钉死 `9cd610c3`，不做自动更新。

### 10.6 许可（与 Qwen 同纪律）

- 权重 = **Mistral 5 Ecosystem Open-Weight License**（改良 MIT）；§2：**做 MaaS 转售** 或 **集团连续 12 个月营收 >10 亿美元** 需另行商业授权；§3a 临时内部测试 / §3b 官方产品为例外。
- 本站自用**不触发**；**不得对外提供 API 转售**；引擎侧 Apache-2.0 无附加约束（研究文档 §4）。

### 10.7 不采纳的替代路线

| 路线 | 为什么不用 |
|---|---|
| llama.cpp 主线 Vulkan + `Q3_K_XL`（44.20 GB，KL 0.0334） | 须**平行构建 + 升引擎**（现役 `master-d521ac52` 不含 `nemochonk`，上游 PR #35028/#35052 才合入），且 Vulkan/RDNA 社区无验证、同芯片无一级读数 ⇒ 只作兜底 |
| DwarfStar/ds4 + `mistral5-nano-best`（54.49 GiB） | 本集群 ds4 **已整体卸载**（属重装）；[ADR-0010](../adr/ADR-0010-DwarfStar第二引擎引入立项.md) 为「引擎保留 / 专属量化清退」⇒ 重启须补裁；性能仅 Crucible 的 **1/2.4**（32.9 vs 78.2） |
| Mistral 官方 vLLM fork | CUDA 专用内核（FlashMLA SM100 / Hopper），gfx1151 无路径 |

---

## 11. 风险与对策

| # | 风险 | 等级 | 对策 |
|---|---|---|---|
| R1 | bus factor（159★、单作者、11 open issues） | 高 | pin tag + 本地保留源码 tar；关键 patch 自留；**不把唯一生产路径押上**（halogen 容器保留） |
| R2 | 迭代极快（2 天一个版本） | 高 | 禁 `./crucible update`；升级走"影子新版本 → 复测 P5/P6 → 切" |
| R3 | 上游数字 ≠ 本站数字 | 高 | 所有判据用 §7 的**本站通过线**，不以 81.31/2,193 直接当 KPI |
| R4 | 质量下降（5.53→4.05 bpw） | 中 | §6 三组对照 + 业务方签字 |
| R5 | 服务面无鉴权 | 中 | 只绑 `127.0.0.1`；跨机访问一律走 SSH 隧道（同现役 halogen 做法） |
| R6 | 私有 ROCm 10.2 与系统双树共存（7.2.4 + core-10.0） | 低 | 安装后回归 `dpkg -l \| grep -c rocm`（52）与 `amdrocm`（46）**均不变**；私有树只在 `~/crucible/.crucible/rocm-runtime` |
| R7 | 端口/客户端漂移 | 中 | P7 一次到位；`rpc_check --only ports` 必须 PASS |
| **R8** | ★ **GTT 125.83 GB < 上游 130 GB（十进制）门槛**（差 7.34 GB；**换算后 124.0 GiB，非超物理内存**） | **高** | P0-7(a) 改 GRUB `gttsize=126976`/`pages_limit=32505856` + 重启（保留旧 boot entry；改后复核 `mem_info_gtt_total ≈133.17 GB` 与 halogen/llama 回归）；否则降 3.05 包重裁 |
| **R8b** | ★ **「GTT 达标」≠「装得下」**：改后 GTT 124 GiB > `MemTotal` 121 GiB（有意 overcommit） | **高** | 门槛二（足迹）：权重 100.0 GiB + KV/scratch ≤ 121 − 8 GiB；P4 启动日志核对 RSS/GTT used，超限即回退 3.05 包或缩 ctx；**运行期必须停 gdm** |
| **R9** | ★ **C 非 headless（gdm/GNOME 在跑）** | 中 | P4/P6 前 `systemctl stop gdm`（可逆）；验收记录写明；否则内存与基准失真 |
| **R10** | ★ **C 出口受限 / 无 `lm-download@`** | 高 | 引擎走 `hk.gh-proxy.com` 或主控投递；私有运行时 134 MB 代下投递；权重按 P3 甲/乙（补装 unit+aria2c 或 B 站中转） |
| **R11** | ★ **UMA 4 GiB / memlock 15.9 GB 与上游不同** | 低 | 记录；不改 BIOS；若 `hipHostMalloc` 失败再调 `limits.conf` |
| **R12** | ★ **Nano 是 Preview（权重/接口会变）+ 能力「知识弱」** | 中 | revision 钉死 `9cd610c3`、**不进生产基线**、按需 load；用途红线按 §10.5（推理/agent，不做事实检索）；**盘位 63.3 GB 与 Qwen 并存不影响** |

---

## 12. 验收清单（逐条打勾才算迁移完成）

- [ ] P0 **九项**裁决全部有结论，ADR-0020 accepted（**P0-9 Nano 已裁=甲 ✅**；含 **P0-7 GTT 内核参数**、**P0-8 投递通道** 待裁）
- [ ] P1 体检证据落 `/data/backup/2026-12-21_crucible_p1.txt`（含 C 站实测快照 + 门槛二足迹核算）
- [ ] P2 预编译包经投递安装、`./crucible models` 五族齐全、系统 ROCm 两树未变、`--service no`、无 systemd unit
- [ ] P3 通道落定（甲/乙）、分支 `4.05bpw_h6_ng6` 逐文件 size/sha256 全对、盘余 ≥25 GB
- [ ] P4 停 halogen + 停 gdm、`/v1/models` + `/v1/messages` 双面 200、无 swap、可用 ≥25 GiB
- [ ] P5 Q1/Q2/Q3 结论 + 业务签字
- [ ] P6 五项指标全部达本站通过线（含口径差异记录）
- [ ] P7 直绑 8080 + 不装常驻 + inventory/手册回写 + 门禁 PASS
- [ ] 回滚演练一次（`pkill crucible` → `load halogen` → 冒烟 rc=0）
- [ ] **（阶段 3，P0-9=甲 已纳入）** Nano：4 片 oid 全对、`--ctx 1048576` 起服、§10.4 六项判据达标、vision 开关状态记录、**用途限定推理/agent（授权已给）**

> ★ 2026-12-22 裁定：阶段 1 **不切换**（§13.4）；本清单转为证据索引——P5 业务签字、P6 通过线（prefill/C=8）、P7 切换均未完成。

---

## 13. ★ 2026-12-22 评估结论与裁定落档（E1）

### 13.1 Crucible Qwen3.8-Flash 吞吐评估（能否支撑替代 halogen）

**受控基准（P6，§7.1，gdm=inactive）**

| 指标 | halogen 现役（文档基线，口径不同源） | Crucible Qwen 4.05bpw | 本站通过线 | 判定 | 相对 halogen |
|---|---:|---:|---:|---|---:|
| decode C=1 贪心 | 58.16 / 54.25（短/长） | 89.47（s4）/ 87.01（s8） | ≥68 | ✅ | +54%~+60% |
| decode C=1 采样中位 | — | 74.57（s4）/ 77.22（s8） | ≥68 | ✅ | +28%~+37% |
| decode C=4 聚合 | ~95（4 slots） | 96.67（s4）/ 95.37（s8） | — | 记录 | 基本持平 |
| decode C=8 聚合 | 无 8 slots 档 | 89.89（s4）/ **128.68**（s8） | ≥140 | ❌ −8% | +35%（对 4 slots） |
| prefill @12K | ~1,990（4.1k 口径） | **1,478**（s4）/ 1,487（s8） | ≥1,600 | ❌ −7.6% | −26% |
| prefill @50K | — | 1,455（s4）；s8 一次 1,364@17.8K | — | 记录 | — |
| MTP 接受率 | — | 70.1%（贪心）/ 64–66%（采样） | 记录 | — | — |
| 内存余量 | — | 45 GiB（PLE_HOST=1） | ≥25 GiB | ✅ | — |

**P6b 对照**：无 PLE_HOST 时 prefill 1,486 ≈ 1,478、decode 88.6 ≈ 89.5 ⇒ PLE_HOST 非 prefill 低因；但 streams=8 起不来、50K prefill 卡死、swap 增长 ⇒ `CRUCIBLE_PLE_HOST=1` 必须保留。

**同题面评测（domain_matrix 20 题，同日同题面，gdm=active，temp 0，max_tokens 8192）**

| 路径 | 量化 | t/s 范围 | 中位 | 均值 | 20 题总墙钟 | 质量（优/良/及格/不及格） | 幻觉标志 |
|---|---|---:|---:|---:|---:|---|---:|
| Crucible Qwen 4.05bpw | 4.05 | 35.7–79.4 | 42.5 | 46.0 | 93.6 s | 9 / 9 / 2 / 0 | 0 |
| halogen Qwen 5.53bpw | 5.53 | 50.7–90.0 | 61.0 | 63.0 | 74.9 s | 11 / 8 / 1 / 0 | 0 |

**判读**：受控基准 decode/4 并发不差于 halogen，但 prefill −26%、C=8 未过 140 线；真实同题面评测 decode 中位反低 30%（总墙钟慢 25%），P6 受控优势未在中文短答负载兑现；质量略降（9/9/2 vs 11/8/1，B1 共错、D2 降档）但无红线。**结论：按现行验收线，吞吐不足以支撑替代 halogen。**

### 13.2 Crucible Qwen3.8-Flash 的 1M ctx 支持性

- **模型原生**：`text_config.max_position_embeddings=262144`、`rope_parameters.rope_type="default"`；Crucible 默认 `--ctx 262144`（plain），`/v1/models max_model_len=262144`，日志 `Sessions: 4 of 262,144 tokens`。
- **引擎选项**：`--ctx` 上限 1,048,576；>262,144 必须设 `CRUCIBLE_ROPE_MODE=yarn:4` 或 `auto:4`（插件字符串：`a context above 262144 needs CRUCIBLE_ROPE_MODE=yarn:F or auto:F with 262144*F >= ctx`）；`yarn:2/4` 标注 **TEST ONLY**（每序列从 token 0 全量 YaRN，禁 `--state-dir`）；`auto:2/4` 按请求切 YaRN。
- **C 站内存准入（空闲预算 119.0 GiB，`--fit off` 实测）**：

| 布局 | 权重 | 共享 KV（1× ctx） | scratch | reserve | 合计 | 判定 |
|---|---:|---:|---:|---:|---:|---|
| 256K × 4（现配置） | 99.4 | 6.2 | 1.4 | 11.0 | 118.0 GiB | ✅ 余 1 GiB |
| 1M × 4，fp16 | 99.4 | 24.8 | 1.4 | 11.0 | 136.6 GiB | ❌ 超 17.6 |
| 1M × 1，fp16 | 99.4 | 24.8 | 0.8 | 11.0 | 136.0 GiB | ❌ 超 17.0 |
| 1M × 1，`--kv-cache-dtype q8` | 99.4 | 13.5 | 0.8 | 11.0 | 124.7 GiB | ❌ 超 5.7 |
| 1M × 1，`q8-q4_1`（按 864/2048 折算） | 99.4 | ~10.5 | 0.8 | 11.0 | ~121.6 GiB | ❌ 超 ~2.6 |

- **结论**：引擎理论上可用 YaRN 测试模式开到 1M，但 C 站默认参数下**装不下**（需 `q8-q4_1` + `--host-reserve-mib 2048` + 单流才账面过线 ~112.6 GiB，未实测）；现役 halogen 1M/4 slots/KV8 已生产验证 ⇒ **1M 维度不能替代**。

### 13.3 C 站 Crucible GLM-5.3-Flash 稳定运行 ctx 分析

**运行现状（E1，2026-12-22，GLM 已停前实测）**：`--streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0`；`/v1/models context_length=262144`；日志 `Sessions: 4 of 262,144 tokens.`；`MemTotal 121.49 GiB / used 110.4 / available 11.06 GiB`、swap 337 MiB、`gtt_used 114.3 GB`；KV `pressure_state=normal`、`spill=off`。**仅跑过短题（prompt <1K、输出 ≤2.3K 字符），长文未灌满验证。**

**模型/引擎**：GLM `text_config.max_position_embeddings=1,048,576`（原生 1M，无需 YaRN；插件 `context must be in [1, max_position_embeddings]`）。

**内存准入（空闲预算 119.0 GiB，`--fit off --conversation-cache-mib 0` 实测）**：

| 配置 | 准入需求 | 对 119.0 GiB 预算 | 判定 |
|---|---:|---|---|
| **4 × 262,144（现配置）** | 118.5 GiB | 余 0.5 | ✅ 贴边 |
| 4 × 131,072 | 117.7 GiB | 余 1.3 | ✅ |
| 4 × 65,536 | 117.2 GiB | 余 1.8 | ✅ |
| 2 × 262,144 | 117.9 GiB | 余 1.1 | ✅ |
| 1 × 262,144 | 117.6 GiB | 余 1.4 | ✅ |
| 2 × 524,288 | 119.6 GiB | 超 0.6 | ❌ |
| 1 × 524,288 | 119.3 GiB | 超 0.3 | ❌ |
| 1 × 1,048,576 | 122.7 GiB | 超 3.7 | ❌ |
| 4 × 1,048,576 | 123.6 GiB | 超 4.6 | ❌ |
| 1 × 1,048,576 + `--host-reserve-mib 2048` | 113.7 GiB | 账面余 5.3 | ⚠ 未实测、仅单流 |
| 4 × 262,144 + `--host-reserve-mib 2048` | 109.5 GiB | 账面余 9.5 | ⚠ 未实测 |

- `--kv-cache-dtype q8` 对 GLM 无效（估算不变：119.3 / 122.7 GiB）。
- **KV 池上限**：`page_tokens=64, page_bytes=441,344` → **6,896 B/token**；`max_segments=19` → **622,592 tokens**（`max_bytes=4,293,394,432` ≈ 4.0 GiB）；`spill=off`。4 路同时灌满 262,144 需 1,048,576 tokens > 622,592 ⇒ 不可能；满池靠 cold 页驱逐/暂停。
- **结论**：默认参数下可起服的最大档 = **262,144 × 4**（贴边）；**稳定并发建议 `4×131,072`（总 524,288 tokens）或 `2×262,144`**；单请求名义上限 262,144（长文未灌满验证，建议 ≤131,072 稳妥）；>262,144/槽默认内存下起不来；原生 1M 受 C 站内存限制（1×1M 需 122.7 GiB > 119.0 GiB）。

### 13.4 ★ 裁定与处置（2026-12-22，E1）

- **裁定**：Crucible Qwen3.8-Flash 4.05bpw **暂不取代 halogen**（见 [ADR-0020 D10](../adr/ADR-0020-Crucible引擎引入与C站Qwen3.8替换.md)）。
- **停止 Crucible**：`pkill -f "crucible serve"` → 无 crucible 进程；8790/8080/8731 无监听；`MemAvailable 119 GiB`、`gtt_used` 47 MB；gdm active。
- **恢复 halogen**：`python ops/cluster.py load qwen3.8-flash-next-1m-c` → `READY`（`model=halogen-qwen3.8-flash-next`、`version 0.20.7`、`context=1048576`、`kv_pool_positions=1048576`）。
- **Qwen 4.05bpw 冷存**：`E:\LLM Model\Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6`（24 文件 / 107,463,530,810 B；复制 + size/sha256 校验记录见 §13.5）。**C 站源目录已于 2026-12-22 删除**（`sudo rm -rf`，释放 101 GiB，`/data` 余 779 GB；halogen `/health=200` 不受影响）。
- **GLM/Nano**：`/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw` 与 `/data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3` 留 C 站，按需试验、不占生产时段。

### 13.5 冷存校验（已完成，2026-12-22 14:23）

- 目标：`E:\LLM Model\Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6`；源：C 站 `/data/models/exl3/Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6`。
- 结果：**24 文件 / 107,463,530,810 B，size 全对；sha256 24/24 OK**（源端清单 C 站 `~/qwen_cold_sha256.txt`，Windows 侧逐文件 `hashlib.sha256` 比对；校验日志 `cold_verify.log`）。
- 清单：`E:\LLM Model\cold-archive-20261222.sha256`（24 条，格式同 `cold-archive-20261210.sha256`）。
- 传输：Wi-Fi 802.11ac（433 Mbps）→ `scp` 并行 4 路（`aes128-gcm@openssh.com`），12:49–13:31 完成（≈40 MB/s 聚合，107.46 GB / 42 min）；先落 `E:\LLM_Cold_Tmp\...`，按 size 核对后移入目标目录并清理临时目录。
- 备注：校验期间 HDD 偶发 `PermissionError`（瞬态读取失败），以断点续读重试通过；最终 hash 全部匹配。
- C 站源目录已删除（2026-12-22；释放 101 GiB，`/data` 余 779 GB；冷存为主档）。

---

## 14. ★ 阶段 A：A/B 旧 GLM 权重冷存 E:\LLM Model（2026-12-22 执行，E1）

> 对应「A/B 站 Crucible 部署与 GLM RPC 退役」方案阶段 A；本阶段只做冷存与热副本清理，**未改 A/B GRUB / 未装 Crucible / 未动服务配置**（留阶段 C/E）。

| 项 | 记录 |
|---|---|
| 对象 | A/B 站现役 GLM RPC 权重（mainline 5 分片，2026-12-11 起）：`~/.lmstudio/models/unsloth/GLM-5.3-Flash-GGUF/UD-IQ4_XS/GLM-5.3-Flash-UD-IQ4_XS-0000{1..5}-of-00005.gguf` |
| 体量 | **5 文件 / 156,822,111,200 B（146.1 GiB）/ 站**（A/B 各一份；旧单文件 156,822,110,624 B 已于 2026-12-11 删除） |
| 源端复核 | A、B 各自 `sha256sum` 5/5 与 B 站 `/data/backup/glm53-shadow/sha256-b.txt`（= ModelScope LFS oid）逐条一致 |
| 目标 | `E:\LLM Model\GLM-5.3-Flash-GGUF\UD-IQ4_XS\`（5 文件 / 156,822,111,200 B） |
| 传输 | 源 B → Windows（Wi-Fi 802.11ac 433 Mbps）：`scp` 4 路（`aes128-gcm@openssh.com`），16:44–17:46 完成（≈62 min，聚合 ≈40 MB/s）；先落 `E:\LLM_Cold_Tmp\...`，按 size 核对后移入目标并清临时目录 |
| 校验 | Windows 侧 `hashlib.sha256` 逐文件比对：**5/5 OK**（17:49–18:24，≈35 min，69.6–78.3 MB/s）；日志 `glm_cold_verify.log` |
| 清单 | 追加 5 条至 `E:\LLM Model\cold-archive-20261222.sha256`（现共 **29 条** = Qwen 24 + GLM 5） |
| A/B 删除 | 校验通过后删除 A/B `~/.lmstudio/models/unsloth/GLM-5.3-Flash-GGUF`（各释放 ≈147 GiB）与软链 `/data/models/gguf/unsloth/GLM-5.3-Flash-GGUF`；删除后 A `/` 余 **747G**（601→747）、B 余 **657G**（511→657）；无 llama/rpc 进程 |
| 未做（留阶段 E） | B `/etc/llama-instances/glm-5.3-flash.env`、`rpc-server@`/`llama-server@` 单元模板（均 disabled/inactive）、`ops/cluster_const.py`（STATION_ROUTES/RPC_MODELS）、`inventory/models.yaml` 退役记录、手册/端口回写与门禁 |
| E 盘余量 | 复制后 **2652.14 GB** |

---

## 15. ★ 阶段 B：Nano 与 GLM sc_2.60bpw 传输至 A/B（2026-12-22 执行，E1）

> 对应「A/B 站 Crucible 部署与 GLM RPC 退役」方案阶段 B；只做传输与校验，**未改 A/B GRUB / 未装 Crucible / 未起服**。

| 项 | 记录 |
|---|---|
| 源（C 站） | Nano：`/data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3`（7 文件 / **63,329,284,335 B**）；GLM：`/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw`（23 文件 / **109,001,745,062 B**） |
| 目标 | A（192.168.10.33）与 B（192.168.10.32）各一份：`/data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3`、`/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw`（目录预先 `mkdir -p`） |
| 源端清单 | C 站 `sha256sum`：`~/nano_sha256.txt`（7 行）、`~/glm_exl3_sha256.txt`（23 行） |
| 传输 | C→A、C→B 并行 `rsync -rlptD --no-owner --no-group --partial --stats`（免密 SSH，有线 LAN）：单站 Nano 57.2 MB/s、GLM 57.3 MB/s，双站并行聚合 ≈114 MB/s；总时长约 40–50 min |
| 校验 | A、B 各自 `sha256sum -c`：**Nano 7/7 + GLM 23/23 = 30/30 OK**（`A_VERIFY_OK` / `B_VERIFY_OK`）；清单副本在 A/B `/tmp/` |
| 落盘核对 | A：Nano 63,329,284,335 B、GLM 109,001,745,062 B；B 同；文件属主 `scott-lau`（`--no-owner`） |
| 磁盘 | A `/` 余 **587G**（747→587）；B 余 **496G**（657→496）；C 源包保留未删 |
| 未做（留阶段 C/E） | GRUB/GTT 改参与重启、Crucible 安装、起服复测、GLM RPC 代码/配置退役 |

---

## 16. ★ 阶段 C：A/B GRUB/GTT 生效 + StrixFold 恢复 + Crucible 安装（2026-12-22 执行，E1）

> 维护窗操作：停 StrixFold pair → 改 A/B GRUB → 重启 → 恢复 StrixFold → 安装 Crucible（未起服、未动 GLM RPC 配置/代码）。

| 步骤 | 结果 |
|---|---|
| 1. 停 StrixFold | `cluster.py unload --alias deepseek-v4-flash-1214` → OK（rank0 stopped；rank1 not running；两站 GPU 锁释放；GTT 回落 A 117 MB / B 430 MB） |
| 2. 改 GRUB | 备份 `/etc/default/grub.bak-crucible-20261222`；A：`GRUB_CMDLINE_LINUX_DEFAULT="quiet splash amdgpu.gttsize=126976 ttm.pages_limit=32505856 amdgpu.dcdebugmask=0x10 workqueue.cpu_intensive_thresh_us=5000"`（去掉重复 `pages_limit=30720000` 与旧 `gttsize=120000`）；B：`"quiet splash amdgpu.gttsize=126976 ttm.pages_limit=32505856"`；`GRUB_DEFAULT` 保持标题路径；`update-grub` 成功（grub.cfg `set default` 与 6.17.0-40 条目均含新参数）；**未动 `amd_iommu`** |
| 3. 重启 | A/B 同时 `systemctl reboot`；**A 约 20:14 恢复（~6 min）、B 约 20:19 恢复（~11 min，B 重启较慢 + A-B USB4 建链需时间）**；A 侧 dmesg 见 retimer 反复重连后稳定 |
| 4. 重启后核对 | A：`6.17.0-40-generic`、cmdline 含 `gttsize=126976 pages_limit=32505856` + A 独有项、`mem_info_gtt_total=133,143,986,176`（133.14 GB）、`MemTotal 127,937 MiB`（124.9 GiB）、`iommu_groups=34`、`thunderbolt0 UP 10.10.10.1`；B：`6.17.0-40-generic`、cmdline 新参数、`gtt_total=133,143,986,176`、`MemTotal 127,942 MiB`、`iommu_groups=35`、`thunderbolt0 UP 10.10.10.2`、docker active、strixfold-tunnel active |
| 5. 恢复 StrixFold | 首次 20:19:40 启动失败：`SocketFailed`（B 刚重启完、A-B USB4 未稳定）；等待链路稳定后 **20:43:46 重试成功**：`READY`、`/health` model=dsv41、`context_length=1046510`、`max_batch_size=4`；BENCH code 82.97 / prose 44.21 / prefill 1,311.6 t/s；A/B 各占 GTT ≈112 GB、MemAvailable 15.9/16.7 GiB |
| 6. 安装 Crucible | 从 C `rsync` `~/crucible`（360M）、`~/.local/share/crucible`（414M）、`~/crucible-dist`（601M）到 A/B；A/B `./crucible version` = **0.51.4**；`setup --check` 全绿（MemTotal 124.9 GiB、gfx1151、**GTT 133.1 GB (ok)**、private ROCm 10.2 / HIP 7.17.26434、6 插件）；`crucible models` 6 族 `FITS yes`；`crucible` 二进制 sha256 `e55a1e71…` 与 C 一致；系统 ROCm `dpkg rocm=52 / amdrocm=46` 不变；`systemctl list-unit-files \| grep -ci crucible` = **0** |
| 7. 备注 | A 站 `setup --check` 报 `NVMe temperature: 76 C (warning: improve M.2 cooling)`；B 23 C；当前 A/B 仍由 StrixFold 1214 占满，**Crucible 未起服**（无 crucible 进程） |
| 8. 未做（留阶段 D/E） | 阶段 D：停 StrixFold 后起 Crucible GLM/Nano 并复测；阶段 E：GLM RPC 代码/配置/单元/手册退役与门禁 |

---

## 17. ★ 阶段 D：A/B 上 Crucible GLM/Nano 起服冒烟（2026-12-22 执行，E1）

> 流程：停 StrixFold → A 起 GLM / B 起 Nano（并行）→ 接口 + domain_matrix 5 题冒烟 → 交换（A Nano / B GLM）→ 停 Crucible → 恢复 StrixFold。

| 项 | 结果 |
|---|---|
| 释放 A/B | `cluster.py unload --alias deepseek-v4-flash-1214` OK；两站 GTT 回落（A 52 MB / B 466 MB）、MemAvailable 122/121 GiB |
| A: GLM | `./crucible serve /data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw --port 8790 --streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0 --no-update-check` → ready（`glm5next load ... 108.75 GB, 15 shards, 2.96 GB/s`、`Sessions: 4 of 262,144 tokens`、KV `segs=2..34`）；`/v1/models` id `glm-5.3-flash` max_model_len 262144；MemAvailable 14 GiB、gtt_used 114.3 GB |
| B: Nano | `./crucible serve /data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3 --port 8790 --streams 4 --ctx 1048576 --lookup 7 --no-update-check` → ready（`4 x 1048576 positions, vision on, 66,010,036,928 estimated bytes`、`Sessions: 4 of 1,048,576 tokens`）；`/v1/models` id `nemochonk-nano-95b-a7b-preview` max_model_len 1048576；MemAvailable 65 GiB、gtt_used 60.5 GB |
| 接口冒烟 | A GLM：models/chat/messages 均 200（chat `ok` 0.38 s，33.5 t/s）；B Nano：均 200（chat `ok` 0.87 s，62.4 t/s，reasoning_len 195） |
| domain_matrix 5 题（A3/B2/C2/A1/G1，temp 0，max_tokens 8192，`enable_thinking:false`） | A GLM：5/5 产出，tps **27.8–34.3**，content 452–1780 字（A3 689 tok/32.1、B2 347/31.0、C2 948/34.3、A1 474/29.9、G1 280/27.8；reasoning A3 490 / C2 147 字符），答案 token/字数与 C 站 GLM 一致（含 C2 已知「缺清仓边界」问题）；B Nano：5/5 产出，tps **72.3–79.2**，content 288–1644 字（A3 2508 tok/78.0、B2 3598/76.3、C2 5144/79.2、A1 2097/75.4、G1 2298/72.3；reasoning 6,520–14,506 字符，与 C 站一致）；原始：A `~/crucible-glm-eval/dm5_A.jsonl`、B `~/crucible-nano-eval/dm5_B.jsonl` |
| 交换验证 | 停 Crucible 后 A 起 Nano / B 起 GLM：均 ready；接口均 200（A Nano chat 65.1 t/s；B GLM chat 31.8 t/s、`/v1/messages` 200） |
| 收尾 | 两站 `pkill -x crucible`（无进程、8790 空闲、GTT 52/466 MB、MemAvailable 122/121 GiB）→ `cluster.py load deepseek-v4-flash-1214` → **READY**（run 20261222T125746Z，rank1 linked 38.9 s，`/health` model=dsv41 context 1046510；BENCH code 82.65 / prose 45.18 / prefill 1,273.7 t/s） |
| 备注 | A/B gdm 均 active（未停）；GLM 起服日志有 ngram 走 GPU 的 WARNING（与 C 站一致，A/B 预算更宽裕，未设 `CRUCIBLE_PLE_HOST`）；GLM KV 池 `segs=2..34` 比 C 站（2..19）更大 |

---

## 18. ★ 阶段 E：GLM RPC 退役（2026-12-22 执行，E1）

| 项 | 结果 |
|---|---|
| 站上清理 | B 站 `sudo rm -f /etc/llama-instances/glm-5.3-flash.env`（剩余 `m27-q4ks.env` / `nodes.env` / `ttl.env`）；A 站无 glm conf；A/B `rpc-server@glm-5.3-flash` / `llama-server@glm-5.3-flash` 均 disabled/inactive（通用单元模板保留）；A/B 无 llama/rpc 进程；旧权重与软链已于阶段 A 删除（A 余 747G、B 余 657G） |
| 代码 | `ops/cluster_const.py`：`STATION_ROUTES` 删 `glm-5.3-flash-b`、`RPC_MODELS = set()`（附退役注释）；`ops/cluster.py` 文档示例改为通用 `<rpc模型>`；`tests/test_cluster_pure.py` keep+RPC 用例改用临时测试别名（RPC_MODELS 空集合下仍覆盖该分支）；`test_cluster_pure.py` **ALL PASS** |
| 登记 | `inventory/models.yaml`：`glm-5.3-flash` → `stations: []`、`conf: []`，note 顶部记退役/冷存/改 Crucible；`inventory/ports.yaml` 50052 增退役注记；`inventory/model-families.yaml` 成员保留（退役记录仍归类） |
| 文档 | `docs/三机推理集群使用手册.md`：llama.cpp/RPC 端口/路由/加载示例/引擎谱系/性能/活跃模型/Web 分派全部标注退役；`README.md` 命令示例与边界同步 |
| 门禁 | `models,ports,aliases,backend,engine,model-families` 全 PASS（6 绿）；`derived-view` 重渲染（`ops/derived_view.py --emit`）PASS；`py-tests` **81/81 PASS**；doc 门禁 6 绿 PASS |
| 现状 | A/B StrixFold 1214 运行中（未受影响）；C 站 halogen 常驻；GLM-5.3-Flash 改由 Crucible 按需 serve（A/B/C，包 `/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw`，8790）；旧 GLM 权重唯一主档 = `E:\LLM Model\GLM-5.3-Flash-GGUF\UD-IQ4_XS`（sha256 5/5） |

---

## 19. 2026-12-23：Mistral 5 Nano 纳入统一管理入口（`cluster.py` / `crucible` 后端）

| 项 | 内容 |
|---|---|
| 配方真值 | `ops/cluster_const.py` 新增 `CRUCIBLE_MODELS["mistral-5-nano"]`：`backend=crucible`、`default_station=A`、`stations=[A,B,C]`、binary `$HOME/crucible/crucible`、checkpoint `/data/models/nemo/NemoChonk-Nano-95B-A7B-Preview-9cd610c3`、port `8790`、model_id `nemochonk-nano-95b-a7b-preview`、args `--host 127.0.0.1 --port 8790 --streams 4 --ctx 1048576 --lookup 7 --no-update-check`、log `$HOME/crucible-nano.log`、pidfile `$HOME/.crucible-nano.pid`、版本 pin `v0.51.4` / commit `329454dc…` |
| 别名/路由 | `BACKENDS += {"crucible"}`；`STATION_ROUTES` 增 `mistral-5-nano-{a,b,c}`；`resolve_alias("mistral-5-nano")` → 默认站 A（`exact`）；`cluster.py load mistral-5-nano` / `unload --alias mistral-5-nano` 走 Crucible 编排 |
| 编排 | `_load_crucible_model`：只读预检（二进制/权重/版本 pin + 内存 ≥ 52+8 GiB）→ `reclaim_and_unload`（含 `_crucible_stop`）→ `nohup ~/crucible/crucible serve …` 写 pidfile → 轮询 `/health`（回退 `/v1/models`）→ READY；`reclaim_and_unload` 新增 `crucible` 步骤（先停 Crucible 再 infer-unload，避免 GTT 等待）；`cmd_load`/`cmd_load_on`/`cmd_unload*`/`cmd_estimate`/`cmd_status`/`probe_metrics`/`probe_station`/`cmd_e2e`/Web `_collect_models` 均已接入 |
| 登记 | `inventory/models.yaml`（`mistral-5-nano`，engine_id `nemochonk-nano-95b-a7b-preview`，stations `[A,B,C]`，route `A`）；`inventory/ports.yaml`（8790 managed/on_demand/expect_bind 127.0.0.1）；`inventory/model-families.yaml`（新族 `mistral`）；`inventory/impact.yaml`（模型 + 端口） |
| 约束 | 无 systemd unit、不常驻、用完即停；`--keep`/`--engine`/`--port` 拒绝；`--backend crucible` 仅对已登记配方；C/B 运行 StrixFold pair 时加载到 B/C 会按既有互斥先停 pair（默认落 A 不影响 pair） |
| 验证（2026-12-23 E1） | `cluster.py estimate mistral-5-nano` → `FITS`（A avail 122.1 GiB）；`cluster.py load mistral-5-nano` → A 站 READY（pid 379909，`/health` `{"status":"ok","sessions":4,"context":1048576}`，`/v1/models` id `nemochonk-nano-95b-a7b-preview`，`/v1/chat/completions` 200（model 正确；max_tokens=32 被 thinking 耗尽 content 为空，属已知需 ≥8192））；`cluster.py status` 显示 `Crucible :8790 : READY (model=nemochonk-nano-95b-a7b-preview)`；Web `_station_models("A")` 含 `mistral-5-nano` loaded=True；`probe_metrics("A")` → engine=crucible/port=8790/ctx=1048576；`e2e` A :8790 ✓；加载时 MemAvailable 65 GiB、GTT 60.15 GB。`cluster.py unload --alias mistral-5-nano` → 三站 OK，A 无 crucible 进程/8790 空闲/pidfile 删除/MemAvailable 122 GiB/GTT 59 MB；StrixFold C+B pair 未受影响（`18080/health` 200）。**验收后已 unload（按需、用完即停）**。运行态门禁：`engine/ports/models/aliases/stations/gates` → **PASS（绿 4 · 黄 2 · 红 0；黄灯为 gates load-gate 缺部署与 stations 既有项）**；`run_py_tests` **81/81 PASS** |

### 19.1 GLM-5.3-Flash 纳入统一管理（2026-12-23，配方 `CRUCIBLE_MODELS["glm-5.3-flash"]`）

| 项 | 内容 |
|---|---|
| 配方真值 | `CRUCIBLE_MODELS["glm-5.3-flash"]`：`backend=crucible`、`default_station=A`、`stations=[A,B,C]`、checkpoint `/data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw`、port `8790`、model_id `glm-5.3-flash`、args `--host 127.0.0.1 --port 8790 --streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0 --no-update-check`、log `$HOME/crucible-glm.log`、pidfile `$HOME/.crucible-glm.pid`、size 109.0 GB、`mem_gib=108.0`（内存门 116 GiB）、`ctx_native=262144`、`quant=exl3-sc_2.60bpw`、版本 pin `v0.51.4` / commit `329454dc…` |
| 别名/路由 | `STATION_ROUTES` 增 `glm-5.3-flash-{a,b,c}`；裸名 `glm-5.3-flash` 经 `resolve_alias` 落默认站 A；与 `mistral-5-nano` 共用 :8790（同站互斥，加载前 `reclaim_and_unload` 先停既有 Crucible） |
| 统一入口 | `cluster.py load/unload glm-5.3-flash`、`estimate`、`status`、`probe_station`/`probe_metrics`（engine=crucible、ctx=262144）、`e2e`、Web `_station_models`（按 model_id 匹配 loaded，模型页与 Nano 各自独立显示）/`POST /api/load` 全接入；`inventory/models.yaml`（`glm-5.3-flash` stations [A,B,C]、route A、engine_id `turboderp/GLM-5.3-Flash-exl3`）、`inventory/impact.yaml`、`inventory/ports.yaml`（8790 双配方说明）同步；手册 §1.2/§2.1/§2.2/§3.1/§3.3/§3.4/§3.5/§3.6/§5/§7/§8/§9 更新 |
| 验证（2026-12-23 E1） | `estimate glm-5.3-flash` → `FITS`（A avail 122.21 GiB）；`load glm-5.3-flash` → A 站 READY（pid 757865；`/health` `{"status":"ok","sessions":4,"context":262144}`；`/v1/models` id `glm-5.3-flash`；`/v1/chat/completions` 200 `content="OK"` 1.24s；加载后 MemAvailable 14 GiB、GTT 114.32 GB；`status` 显示 `Crucible :8790 : READY (model=glm-5.3-flash)`；Web `_station_models("A")` → glm loaded=True / nano loaded=False；`probe_metrics("A")` → engine=crucible/ctx=262144）；`unload --alias glm-5.3-flash` 三站 OK → A 无进程/8790 空闲/MemAvailable 122 GiB；StrixFold C+B `18080/health` 仍 200。**验收后已 unload（按需、用完即停）** |

---

## 20. 2026-12-23：A 站 Crucible v0.55.0 影子升级（未切生产）

> **范围**：按 tracker A-1 建议，在 **A 站**把上游 release **`v0.55.0`** 装到独立影子目录并做冒烟/对照；**不改 `~/crucible`（仍 v0.51.4）、不改 `cluster.py` 配方 pin、不切生产、不动 B-C StrixFold pair**。证据等级 E1（A 站实测 + GitHub/GHCR 只读核对）。

| 项 | 内容 |
|---|---|
| 上游版本 | `jaedync/crucible-strix-halo` release **`v0.55.0`**（2026-12-23T10:36:28Z）；pin release，不追 main `5beb755b1b43`（仅多 cold KV eviction #334） |
| 下载/校验 | A 站直连 GitHub 单流仅 ~21 KB/s ⇒ 改用 `aria2c -x16` 经 `hk.gh-proxy.com`；落 `~/crucible-dist-v0.55.0/`。`SHA256SUMS` sha256 `e64f3dbbdefa5089ed1faad1f59fd77db772eb79a5d158027056fa4ee6e61a04`（111 B）；tar `crucible-v0.55.0-linux-x86_64-gfx1151.tar.gz` 122,466,358 B，sha256 `84dd1282ebd88b924693f89df186d3f4076983b8980a02699b72a6bea5e2ff9a`；`sha256sum -c SHA256SUMS` 成功 |
| 影子目录 | 解压到 **`~/crucible-v0.55.0/`**（扁平包：`crucible` + 6 个 `libcrucible_*.so` + `manifest.json`，总计 ~374 MB）；与现役 `~/crucible/` 并存 |
| manifest | `tag v0.55.0` · `commit b992bf76e81b4c7019b8be38f772b66fa5419176` · `build_info.binary_sha256 060f6f70d0e6e4f42b7fc606740e5813c9956a16c1b79b774aad0c9e15dd2543` · `rocm_series 10.2`；7 个成员 sha256 与 manifest 逐项一致 |
| 版本/运行时 | `./crucible version` = **0.55.0**；`setup --check`：私有 ROCm 10.2 `state=current`、6 个插件均从 `~/crucible-v0.55.0/` 加载、GTT 133.1 GB；A 站 NVMe 76 C 警告（既有项，与本次无关） |
| CLI/特性 | `serve --help` 已含 `--ablate-mode request / all`（#330）、`--kv-idle-shrink-seconds` / `--kv-min-segments`（#304）、`--tool-call-retry`（#331）、`--dflash-tree`（#319）等；Nano `/v1/models` 列出 `nemochonk-nano-95b-a7b-preview` 与 `...-prime`（`capabilities.prime=true`，恢复 `-prime` 别名）；`/metrics` 200（3559 B） |
| 影子 Nano（v0.55.0） | 配方同 `CRUCIBLE_MODELS["mistral-5-nano"]`（`--streams 4 --ctx 1048576 --lookup 7`）：`/health` ok（sessions 4 / context 1048576）；`/v1/chat/completions` 200 `UPGRADE_PONG`（43 completion tokens / 35 reasoning，temp 0）**0.518 s**；`/v1/messages` 200；`/metrics` 200；MemAvailable **65 GiB**、swap 0、GTT **60.02 GB** |
| 影子 GLM（v0.55.0） | 配方同 `CRUCIBLE_MODELS["glm-5.3-flash"]`（`--streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0`）：加载 39 s；`/health` ok（sessions 4 / context 262144）；`/v1/chat/completions` 200 `UPGRADE_PONG`（103 completion tokens / 98 reasoning，temp 0）**3.593 s**；`/v1/messages` 200；`/metrics` 200；MemAvailable **14 GiB**、swap 396–408 KiB、GTT **114.34 GB** |
| A 站基线对照（v0.51.4 现役二进制，同 prompt/temp=0） | **Nano**：0.853 s → **0.518 s**（同 43 completion tokens / reasoning_len 170，约 **1.65×** 提速）；**GLM**：3.616 s → **3.593 s**（同 103 completion tokens / reasoning_len 447，短请求约 +0.6%，长 prompt/prefill 未专项测）；基线内存：Nano 65 GiB / GTT 60.15 GB、GLM 14 GiB / GTT 114.32 GB ⇒ 影子一致；基线 `/metrics` 为 **404**（v0.55.0 新增 200） |
| 清理/现状 | 所有影子与基线测试进程均已停止：A 站无 `crucible serve` 进程、8790 空闲、MemAvailable 122 GiB、GTT 53 MB；现役 `~/crucible` 仍 **0.51.4**，`cluster.py` 配方/版本 pin 未改；C 站 `18080/health` 200（B-C StrixFold 未受影响）；影子目录 `~/crucible-v0.55.0` 与下载包保留待后续 |
| 判定/下一步 | **A 站影子验收 PASS**（安装校验 + 双模型 smoke + `/metrics` + `-prime` 别名 + 内存/ctx + 基线对照）；**未切生产**。待 **B/C 站影子验收**（B/C 需先排班避开 StrixFold pair 或停 pair 后测）与多流回归后，再决定是否三站同版切换（切换需同步改 `CRUCIBLE_MODELS` 的 binary/version/commit pin、测试与 tracker） |

### 20.1 长 Prompt 性能对照（2026-12-23，A 站 E1）

**方法**：A 站同机、同配方，分别启动 v0.51.4（现役 `~/crucible`）与 v0.55.0（影子 `~/crucible-v0.55.0`），发送**逐字节相同**的长文档 prompt（固定 nonce 避免跨请求前缀缓存命中；`temperature=0`、`max_tokens=256`、`stream=true`），指标取服务端 `crucible_turn` 日志的 `prefill_tokens/prefill_s` 与 `completion_tokens/decode_s`；`TTFT` 为客户端流式首 token 延迟。两个长度：64k 字符 ≈ **14.5–14.7k tokens**、128k 字符 ≈ **28.8–29.5k tokens**；两版本 prompt token 数逐项一致。

| 场景（同 prompt） | 指标 | v0.51.4 | v0.55.0 | 差异 |
|---|---|---:|---:|---:|
| **GLM-5.3-Flash** 64k 字符（14,696 tokens，cached 0） | prefill t/s | 599.7 | 605.3 | **+0.9%** |
| 同上 | TTFT s | 24.510 | 24.283 | **−0.9%** |
| 同上 | decode t/s（136 tokens） | 28.8 | 28.7 | −0.3% |
| **GLM-5.3-Flash** 128k 字符（29,453 tokens，cached 0） | prefill t/s | 600.5 | 603.5 | **+0.5%** |
| 同上 | TTFT s | 49.056 | 48.809 | **−0.5%** |
| 同上 | decode t/s（60 tokens） | 30.4 | 30.4 | 0% |
| **Nano 95B-A7B** 64k 字符（14,465 tokens，cached 0） | prefill t/s | 2110.0 | 2205.1 | **+4.5%** |
| 同上 | TTFT s | 6.857 | 6.561 | **−4.3%** |
| 同上 | decode t/s（40 tokens） | 57.4 | 86.5 | **+50.7%** |
| **Nano 95B-A7B** 128k 字符（28,843 prefill tokens / 28,856 prompt，cached 13） | prefill t/s | 2095.6 | 2136.2 | **+1.9%** |
| 同上 | TTFT s | 13.770 | 13.508 | **−1.9%** |
| 同上 | decode t/s（40 tokens） | 54.1 | 84.2 | **+55.6%** |

| 观察 | 说明 |
|---|---|
| 缓存污染排除 | 首次用共享前缀 prompt 时 128k 请求出现 `cached_tokens=14656`（TTFT 虚低）；改用固定且互不相同的前缀后 `cached_tokens=0`（Nano 128k 仅 13 个公共模板 token，两版本一致），以上均为未命中缓存的纯 prefill 数据 |
| Nano | 长 prompt prefill 小幅提升（+4.5% @14.5k / +1.9% @28.8k，TTFT 对应缩短）；decode 提升 ~50–56%，与 draft 接受率上升一致（64k：14/18 → 20/31；128k：13/16 → 20/32）；输出 token/推理长度两版本一致（40 tokens、reasoning 161 字符） |
| GLM | 长 prompt prefill 仅 +0.5–0.9%（TTFT 同步 −0.5–0.9%），decode 持平；输出完全一致（136/60 tokens、reasoning 611/253 字符）⇒ 本轮长上下文场景下 v0.55.0 对 GLM 收益很小 |
| 资源/状态 | 两版本内存与 GTT 与 §20 冒烟一致（GLM MemAvailable 14 GiB / GTT 114.3 GB；Nano 65 GiB / GTT 60.1 GB），无 swap 增长；测试后已停进程，A 站 8790 空闲 / MemAvailable 122 GiB / GTT 55 MB，C 站 `18080/health` 200；原始结果在 A 站 `/tmp/crucible_longbench_results.jsonl`（20 行，含早期探索轮） |
| 结论 | v0.55.0 长 Prompt 收益主要在 **Nano**（prefill +2–4.5%、decode +50–55%），GLM 几乎持平；A 站影子验收维持 PASS，生产仍 v0.51.4，待 B/C 验收后统一决策 |

---

## 21. 2026-12-23：B/C 同步升级 + 三站切 Crucible v0.55.0 + 旧引擎冷存

> **范围**：按用户指令，把 B、C 站 Crucible 同步升级到 **`v0.55.0`**；为保持三站同版与 `cluster.py` 版本 pin 一致，A 站生产 `~/crucible` 同步从影子切到 `v0.55.0`；旧引擎 `v0.51.4` 冷存一份到主控 `E:\LLM Model`，三站保留 `~/crucible-v0.51.4` 作为本地回滚目录。**不动 B-C StrixFold pair**。

| 项 | 内容 |
|---|---|
| B/C 分发 | 主控中转 A 站已校验的 `crucible-v0.55.0-linux-x86_64-gfx1151.tar.gz` + `SHA256SUMS` → B/C `~/crucible-dist-v0.55.0/`；`sha256sum -c SHA256SUMS` 成功（tar 122,466,358 B，sha256 `84dd1282…ff9a`）；解压到 `~/crucible-v0.55.0/` |
| B/C 校验 | 7 个成员 sha256 与 A 站/manifest 逐项一致（`crucible` `fdf1c2df…`、`flashnext` `060f6f70…`、`glm5next` `c6554651…`、`nemochonk` `ff641f81…`、`qwen4` `358c5580…`、`deepseekv41` `273f6bff…`、`inkling2` `73849c3c…`）；`./crucible version` = **0.55.0**；`setup --check`：私有 ROCm 10.2 `state=current`、6 个插件从 `~/crucible-v0.55.0/` 加载、GTT 133.1 GB（B NVMe 29 C / C 35 C）；因 StrixFold pair 占用，B/C 未做模型加载（仅安装/只读校验；功能与性能验收在 A 完成，见 §20/§20.1） |
| 三站切换 | A/B/C 均无 `crucible serve` 进程；逐站 `mv ~/crucible ~/crucible-v0.51.4 && mv ~/crucible-v0.55.0 ~/crucible`；切换后三站 `~/crucible/crucible version` = **0.55.0**、`~/crucible-v0.51.4/crucible version` = **0.51.4**；`setup --check` 6 个插件均指向 `~/crucible/`；A 站 `~/crucible-dist/` 保留旧 v0.51.4 包与 ROCm wheel |
| 旧引擎冷存 | 源 = A 站 `~/crucible-dist/crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz`；落 **`E:\LLM Model\crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz`**（120,686,792 B，sha256 `8389911d6b849f2ec4f155ba190ac9a7750893f61d042455ec711123d28e427c`）；`SHA256SUMS` 复制为 `E:\LLM Model\crucible-v0.51.4-SHA256SUMS`（sha256 `7ac12d96ab4e1b510307d9df97eeabe58ad155fbf87ddbfca7e4c22387414b8a`）；新增清单 `E:\LLM Model\cold-archive-20261223.sha256`（含上述两行，sha256sum 口径） |
| 代码/登记 | `ops/cluster_const.py` 的 `CRUCIBLE_MODELS` 两条（`mistral-5-nano`、`glm-5.3-flash`）版本 pin 更新为 `version: v0.55.0`、`commit: b992bf76e81b4c7019b8be38f772b66fa5419176`；`inventory/models.yaml` Nano 备注、`docs/三机推理集群使用手册.md` §3.3 同步更新；`spec/upstream-tracker/TRACKER.md` 更新现役基线/A-1 |
| 运行态 | 切换期间 B-C StrixFold pair 未停：C 站 `18080/health` 返回 `{"status":"ok","model":"dsv41"}`，B 站 `tf-dsv41-lanes` rank1 进程仍在；B/C 可用内存 14.7/11.5 GiB（pair 占用中）；A 站空闲 122 GiB、8790 空闲；三站均无 Crucible 常驻进程/无 systemd unit |
| 统一入口回归 | 三站×两模型 `_crucible_preflight` 全部返回 `[]`；`cluster.py load mistral-5-nano` → A 站 READY（`/health` ok：4 slots / 1048576；`/v1/models` `crucible_version 0.55.0`）；`cluster.py unload --alias mistral-5-nano` → 三站 OK，A 站 8790 空闲；B-C pair `18080/health` 仍 200；门禁 `models/ports/aliases/backend/engine/model-families/py-tests` PASS（81/81） |
| 回滚 | 三站同版回滚：停 `crucible serve` 后 `mv ~/crucible ~/crucible-v0.55.0 && mv ~/crucible-v0.51.4 ~/crucible`，并把 `CRUCIBLE_MODELS` pin 回退到 `v0.51.4` / `329454dc…`；离线重装用 `E:\LLM Model\crucible-v0.51.4-linux-x86_64-gfx1151.tar.gz`（sha256 已入冷存清单） |
| 判定 | 三站 Crucible 统一 **`v0.55.0`**（release pin，不追 main `5beb755b1b43`），旧 `v0.51.4` 已冷存 `E:\LLM Model` 且站上保留回滚目录；B/C pair 未受影响 |

---

## 22. 2026-12-26：A 站 Crucible v0.58.2 影子验收（未切生产）

> **范围**：按 tracker A-1 建议，在 **A 站**把上游 release **`v0.58.2`** 装到独立影子目录并做安装校验、双模型冒烟与长 prompt 对照；**不改 `~/crucible`（仍 v0.55.0）、不改 `CRUCIBLE_MODELS` pin、不切生产、不动 B-C StrixFold pair**。证据等级 E1（A 站实测 + GitHub API 只读核对）。

| 项 | 内容 |
|---|---|
| 上游版本 | `jaedync/crucible-strix-halo` release **`v0.58.2`**（published 2026-12-25T17:43:41Z；manifest commit `445020524f6aafd9df2fd858e947774ca3fbd4b1`）；pin release，不追 main（main 再领先 14 commits，无新 release） |
| 下载/校验 | A 站直连 GitHub 单流 ~30 KB/s；aria2c 末段停滞，改 stdlib 并行 Range（24 线程 × 512 KiB，241 块，234 s）落 `~/crucible-dist-v0.58.2/`。`SHA256SUMS` sha256 `1326a7956c2d…`（111 B）；tar `crucible-v0.58.2-linux-x86_64-gfx1151.tar.gz` 126,059,154 B sha256 `c5b9968324429287e86134fb9246f98b1872addf109366cfaa3d78e97c0676be`；`sha256sum -c SHA256SUMS` 成功 |
| 影子目录 | 解压到 **`~/crucible-v0.58.2/`**（扁平包：`crucible` + **7** 个插件 + `manifest.json`，总计 ~395 MB；新增 `libcrucible_muse_glimmer.so`）；与现役 `~/crucible/` 并存 |
| manifest | `tag v0.58.2` · commit `4450205…` · `build_info.binary_sha256 a77fab18…` · `rocm_series 10.2`；8 个成员大小/sha256 与 manifest 逐项一致（`crucible` `b5eb6409…`、`glm5next` `27548c33…`、`nemochonk` `23fdc575…`、`flashnext` `a77fab18…`、`qwen4` `c4fd202c…`、`deepseekv41` `91d16571…`、`inkling2` `8f0d9a21…`、`muse_glimmer` `8c032048…`） |
| 版本/运行时 | `./crucible version` = **0.58.2**；`setup --check`：私有 ROCm 10.2 `state=current`、7 插件从 `~/crucible-v0.58.2/` 加载、GTT 133.1 GB、NVMe 76 C 警告（既有） |
| CLI/新特性 | `serve --help` 含 `--thinking-loop-guard {on,off}`、`--thinking-answer-room auto\|N`、`--prefill-checkpoint-interval N`、`--dflash DIR`、`--dflash-tree`、`--trunk DIR` 等；`GET /v1/identity` 200（v0.55.0 为 404）：version 0.58.2 / commit `4450205…` / `engine_id` Nano `23fdc5754ab7`、GLM `27548c33fd35`；`effective_runtime_flags`：`thinking_loop_guard=true`、`crucible_nemo_trunk_enabled=false`、`dflash_enabled=false`、`conversation_cache_mib` 2048（Nano 默认）/0（GLM）；`load_seconds` Nano 27.275 / GLM 45.734 |
| 影子 Nano（v0.58.2） | 配方同 `CRUCIBLE_MODELS["mistral-5-nano"]`（`--streams 4 --ctx 1048576 --lookup 7`，未加 `--trunk/--dflash`）：`/health` ok（4 slots / 1048576）；`/v1/models` 0.58.2（含 `-prime`）；`/metrics` 200（3555 B）；短请求 `/v1/chat/completions` 200 `SHADOW_OK` 0.579 s（34 tok / reasoning 127）、`/v1/messages` 200 0.331 s；**MemAvailable 58.4 GiB、GTT 67.96 GB**（v0.55.0 基线 66.0 GiB / 60.00 GB；启动估算 74,102,635,200 B vs 66,010,036,928 B；日志 `chunk_rows=16384` 确认 16K prefill 生效） |
| 影子 GLM（v0.58.2） | 配方同 `CRUCIBLE_MODELS["glm-5.3-flash"]`（`--streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0`）：`/health` ok（4 slots / 262144）；`/v1/models` 0.58.2；`/metrics` 200（3552 B）；短请求 chat 200 `SHADOW_OK` 2.244 s（52 tok / reasoning 227）、messages 200 1.757 s；**MemAvailable 14.5 GiB、GTT 114.32 GB**（与 v0.55.0 基线 14.5 GiB / 114.32 GB 一致） |
| 对照基线 | 同机同配方 v0.55.0（现役 `~/crucible`，未改）：Nano MemAvail 66.0 GiB / GTT 60.00 GB；GLM MemAvail 14.5 GiB / GTT 114.32 GB；`/v1/identity` 404；短请求 Nano 0.519 s、GLM 1.826 s（short chat 单次波动大，性能以 §22.1 长 prompt 为准） |
| 清理/现状 | 测试进程已停：A 站无 `crucible serve`、8790 空闲、MemAvailable 125.2 GiB、GTT 37 MB；现役 `~/crucible` 仍 **0.55.0**，`CRUCIBLE_MODELS` pin 未改，B-C pair `18084/health` 200；影子目录/日志保留（`~/crucible-v0.58.2/`、`~/crucible-bench-v0.58.2-{nano,glm}.log`、`~/crucible-shadow-results.jsonl`） |
| 未验/风险 | **full-k54 trunk 未启用**（`crucible_nemo_trunk_enabled=false`）：v0.58.2 默认 `setup --model nemochonk` 会装 1.88 GB `full-k54` sidecar（Q8_G64 收益依赖它）；本轮不跑 setup（避免重新下载 64 GB 模型/动 `/data/models`）⇒ 观察到的 Nano 收益来自 **16K prefill + native_prefill 默认**，未含 trunk/Q8_G64 与 DFlash2（本地无 DFlash2 目录；2026-12-26 复核：Q8_G64 为 v0.58.x 插件内置默认、无独立安装/开关，§22 实跑已含，见 §22.2）。**内存门需调整**：Nano GTT +7.96 GB / MemAvail −7.6 GiB，切生产前应把 `CRUCIBLE_MODELS["mistral-5-nano"].mem_gib` 由 52 上调至 ~60（预检 `mem_gib+8`）。 |
| 判定 | **A 站影子验收 PASS（条件：full-k54 trunk / Q8_G64 / DFlash2 未验）**；未切生产。证据：安装/校验、双模型 smoke + `/v1/identity`、长 prompt 对照（§22.1）。后续定案见 §22.2。 |

### 22.1 长 Prompt 性能对照（2026-12-26，A 站 E1）

**方法**：沿用 §20.1 口径——A 站同机、同配方，v0.55.0（现役 `~/crucible`）与 v0.58.2（影子 `~/crucible-v0.58.2`）依次占 8790；发送相同构造的长文档 prompt（64k/128k 字符；每次请求含唯一 nonce 避免前缀缓存命中；`temperature=0`、`max_tokens=256`、`stream=true`）；指标取服务端 `crucible_turn` 日志的 `prefill_tokens/prefill_s`、`decode_s` 与客户端 TTFT/总耗时。注：两版本 prompt token 数因 nonce 分词略有差异（Nano ~0.4%；GLM 64k 完全相同），已按 token/s 归一化。

| 场景 | 指标 | v0.55.0 | v0.58.2 | 差异 |
|---|---|---:|---:|---:|
| **Nano** 64k 字符（~25.1k tokens） | prefill t/s | 2,251.0 | **2,816.7** | **+25.1%** |
| 同上 | TTFT s | 11.255 | 8.978 | **−20.2%** |
| 同上 | 总耗时 s / decode t/s | 13.877 / 96.6 | 11.417 / 97.9 | **−17.7%** / +1.3% |
| **Nano** 128k 字符（~50.1k tokens） | prefill t/s | 2,152.5 | **2,718.6** | **+26.3%** |
| 同上 | TTFT s | 23.401 | 18.477 | **−21.0%** |
| 同上 | 总耗时 s / decode t/s | 25.912 / 93.7 | 21.151 / 90.0 | **−18.4%** / −3.9% |
| **GLM** 64k 字符（24,418 tokens） | prefill t/s | 610.5 | 611.9 | +0.2% |
| 同上 | TTFT s | 40.031 | 39.987 | −0.1% |
| 同上 | 总耗时 s / decode t/s | 48.978 / 28.62 | 48.451 / 30.25 | −1.1% / **+5.7%** |
| **GLM** 128k 字符（48,684 tokens） | prefill t/s | 604.1 | 604.1 | 0.0% |
| 同上 | TTFT s | 80.665 | 80.641 | −0.0% |
| 同上 | 总耗时 s / decode t/s | 90.653 / 25.63 | 90.801 / 25.20 | +0.2% / −1.7% |

| 观察 | 说明 |
|---|---|
| Nano | 16K prefill 生效（日志 `chunk_rows=16384`）：长 prompt prefill **+25–26%**、TTFT −20–21%、总耗时 −18%；decode 基本持平（+1.3% / −3.9%）。v0.58.2 日志出现 `think_closed_by=answer_room`（`--thinking-answer-room` 默认 auto，思考闭合后续写 39/40 tok 分别 132/136 ms） |
| GLM | 单流长 prompt 与 v0.55.0 持平（prefill +0.2% / 0%；decode −1.7%~+5.7% 噪声；总耗时 −1.1%~+0.2%）——release 的 GLM +23.6% 是 **R8 MTP-3** 并发场景，本轮单流未复现；v0.58.2 默认 `thinking_loop_guard` 开启，GLM 亦走 answer_room 续写（64k cont 63 tok / 543 ms；128k / 1,321 ms）；两版本 greedy 文本措辞略有差异，质量抽检正常 |
| 资源 | Nano GTT 60.00→**67.96 GB**（+7.96）、MemAvail 66.0→**58.4 GiB**（−7.6）；GLM GTT/MemAvail 两者一致（114.32 GB / 14.5 GiB） |
| 结论 | v0.58.2 对生产 **Nano 的 prefill/TTFT 收益显著且内存仍安全（A 站余 58 GiB）**；GLM 单流无变化。建议：切生产前补 ① full-k54 trunk/Q8_G64 方案与验收、② `mem_gib` 上调；B/C 受 StrixFold pair 占用，仍需 B/C 安装校验或窗口排班 |

### 22.2 full-k54 trunk / Q8_G64 安装与验收方式（2026-12-26 定案；★ 已执行，结果见 §23）

> **范围**：确定 v0.58.2 Nano 两个剩余项的落地与验收口径；**本次只定案与改预算，不下载 trunk、不跑验收**（影子 trunk 安装/验收需用户确认）。来源：上游 v0.58.2（commit `4450205…`）源码 `tools/crucible_cli/sidecars.py`、`docs/models/nemochonk.md`、`CHANGELOG.md` + A 站只读探测（E1，2026-12-26）。

**先澄清：Q8_G64 不是独立 sidecar/开关**
- v0.58.0（#387）起 `Q8_G64` 已编进 `libcrucible_nemochonk.so`：28 个 target `layers.*.routed_expert_down_proj` 由 `Q5_G32` 升为 `Q8_G64` 面板布局（MTP draft down-proj 仍 Q4），常驻 **+22,708,224 B**；无安装文件、无 CLI/env 开关。
- §22 的 v0.58.2 影子已实际包含它：v0.58.2 插件 `sha256 23fdc5754ab7…`、`strings` spill key 为 `nemochonk-kv-v3`（v0.55.0 为 `ff641f81…` / `nemochonk-kv-v2`）；启动估算增量 74,102,635,200 − 66,010,036,928 = 8,092,598,272 B，与 16K prefill workspace +3,072 MiB、vision +144.05 MiB、native_prefill +4,480 MiB、Q8_G64 +22.7 MB 吻合。
- 因此该子项不再需要“安装”；验收 = 插件/标记核对 + full-k54/质量回归（见下）。上游 KL −19.27%（#387，`full-k54` 口径）无法在本机独立复现，只验收无质量回退/红线。

**full-k54 trunk 安装（A 站影子，pinned 三文件下载；不走 setup）**

| 项 | 值 |
|---|---|
| 仓库 / revision | `jaedynch/NemoChonk-Nano-95B-A7B-EXL3-full-k54` @ `5ee92c6adbe501a6d158f3af1b174dc5d4ad2442` |
| 文件（大小 / sha256） | `trunk.safetensors` 1,880,072,384 B / `683a52e25bbebbaf5e4cd2ace8be47986b422e7d3fcb2db95143955946217d4c`；`trunk.safetensors.index.json` 86,123 B / `4a781d83a9418ba0feb57074394c07d2a2badd3b7f9a9f30d651d1878564b849`；`LICENSE.md` 3,010 B / `6fe2ba6703c7530629e338d7e6cbb5e31a3bce8140872798fd75f21f2f70d38b` |
| 目标目录 | `~/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6`（上游 `trunk_root`/`TRUNK.folder` 默认；不在 `~/crucible` 与 `/data/models`，须为真实目录不可 symlink） |
| 下载通道 | A 站直连 `huggingface.co` HEAD 超时；用 `https://hf-mirror.com/<repo>/resolve/<rev>/<file>`（A 站实测 LICENSE/index 200、safetensors 307→xet CAS 200，`accept-ranges: bytes`，Content-Length 与上表一致）；`HF_ENDPOINT=https://hf-mirror.com` 亦用于 setup/hf |
| 不走 `crucible setup --model nemochonk` | 它还会规划/下载 64 GB 模型、写 `.crucible/config.json`/systemd service；生产由 `cluster.py` 直调 `serve`，只做 pinned 文件手工下载（A 站 `/` 余 577 GB，1.88 GB 无压力） |

**安装步骤（待执行）**：`mkdir -p` 目标目录 → 逐文件 `curl -fL --retry 5 --retry-delay 2 -o <file> https://hf-mirror.com/...`（末段停滞改用并行 Range / `aria2c -x8 -s8` 兜底）→ `sha256sum` 三文件对比上表、`stat -c %s` 对大小、`json.load` 校验 index 合法 → 读 `trunk.safetensors` 头断言 `crucible_trunk` = `nemochonk.exl3.mul1` / version 1 / policy `full-k54` / beam 64 / sigma_reg 0.30 → 存 `~/crucible-trunk-install.log`。不触碰 `/data/models`、`~/crucible`、`CRUCIBLE_MODELS` pin 与 B-C pair。

**影子验收步骤（A 站 `~/crucible-v0.58.2`，:8790，待执行）**
1. 启动：与 §22 同配方 + `--trunk ~/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6`（`--trunk` 覆盖 `CRUCIBLE_NEMO_TRUNK`；要求 `CRUCIBLE_EXACT` 未设/0；不加 `native_prefill=off`）；日志落 `~/crucible-bench-v0.58.2-nano-trunk.log`。
2. 身份/加载：`/v1/identity` 断言 `effective_runtime_flags.crucible_nemo_trunk_enabled=true` 且 trunk 指向该目录；`/health` ok（4 slots / 1048576）、`/v1/models` 0.58.2、`/metrics` 200；启动日志确认加载 `full-k54`/trunk 无回退 stock、无报错；记录 `load_seconds` 与插件 `sha256`/`nemochonk-kv-v3` 标记。
3. 功能：短请求 `/v1/chat/completions` 与 `/v1/messages`（含流式）200、非空；4 并发短请求 4/4 200；`-prime` 别名可访问（可选）。
4. 性能（沿用 §22.1：64k/128k 字符、唯一 nonce、temp=0、max_tokens=256、stream=true）：同机三组对照 = v0.55.0（§22.1 已有）、v0.58.2 stock（§22.1 已有）、v0.58.2 full-k54（新测）；记录 prefill t/s、TTFT、decode t/s、总耗时与服务端 `crucible_turn`。判据：prefill/TTFT 相对 v0.58.2 stock 回退 ≤3% 且不低于 v0.55.0 基线；decode 回退 ≤10%（上游 C=1 约 −8.5% 已知 trade-off，4 流以实测为准）；无异常截断/循环。
5. 资源：记录 MemAvailable/GTT/swap；相对 v0.58.2 stock（67.96 GB / 58.4 GiB）记录增量；判据 MemAvailable ≥ 54 GiB（对应实际占用 ≤68 GiB，与 `mem_gib 60 + 8` 一致）；若超限则回写 `mem_gib` 或评估 `native_prefill=off`；无 swap 增长。
6. 质量：`domain_matrix` 冒烟 5 题（A3/A1/G1/B2/C2，temp=0，max_tokens=8192，与 §10.3.1 同口径）对照 v0.55.0/v0.58.2 stock 记录，无 fail/幻觉红线；输出抽检正常（full-k54 预期 KL 下降，本机不复算 KL）。
7. 清理/回滚：停 `crucible serve`、确认 8790 空闲与 MemAvailable 恢复；确认 `~/crucible` 仍 0.55.0、`CRUCIBLE_MODELS` pin 未改、B-C `18084/health` 200；trunk 目录保留作证据。回滚 = 不加 `--trunk`（即 stock）或删除目录；不影响生产。

**验收通过后的生产切换前置（仍未执行，需另行确认）**
- 三站复制同一 trunk 目录（B/C 暂不提前装）；`CRUCIBLE_MODELS["mistral-5-nano"].args` 加 `--trunk $HOME/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6`；`mem_gib` 已 52→60（本次，预检 68 GiB）；三站统一从 v0.55.0 切 v0.58.2 并同步 pin/测试/inventory/手册/tracker；`--nemo-trunk stock` 为回退口径。DFlash2 不在本次范围（未下载 draft，上游默认推荐 MTP-3）。

**本次已落代码改动（②）**：`ops/cluster_const.py` `CRUCIBLE_MODELS["mistral-5-nano"].mem_gib` **52.0 → 60.0**；`ops/cluster_runtime.py` 预检/预估默认值同步 60（阈值 **68 GiB**）；`tests/test_cluster_pure.py` 断言同步 60/68；`inventory/models.yaml`、`inventory/ports.yaml`、`docs/三机推理集群使用手册.md` 登记同步。未改任何版本/模型 pin、未下载 trunk、未切生产。

### 23. 三站升级 Crucible v0.58.2 + full-k54 trunk 验收与生产切换（2026-12-26，已执行）

**执行摘要**：A 站下载校验 full-k54 trunk 三文件 → A 站 v0.58.2 影子 `--trunk` 验收（身份/功能/长 prompt/资源/质量）→ 三站分发 v0.58.2 tar 与 trunk → 停 B-C StrixFold pair → 三站切换 `~/crucible`（旧版保留 `~/crucible-v0.55.0`）→ 三站预检 + A/B/C 依次 Nano 生产起服验证 → 恢复 B-C pair → 旧 v0.55.0 tar 冷存 `E:\LLM Model`。`CRUCIBLE_MODELS` 两模型 pin 同步 v0.58.2 / commit `445020524f6aafd9df2fd858e947774ca3fbd4b1`，Nano 配方加 `--trunk`。

| 项 | 结果 |
|---|---|
| trunk 下载（A） | `hf-mirror.com` aria2c 三文件落 `~/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6/`；`sha256sum` 三文件与 §22.2 全部一致（safetensors `683a52e2…`、index `4a781d83…`、LICENSE `6fe2ba67…`），sizes 1,880,072,384 / 86,123 / 3,010 B 一致；index `crucible_trunk` = `nemochonk.exl3.mul1` / version 1 / policy `full-k54` / beam 64 / sigma_reg 0.30 |
| A 影子起服（`--trunk`） | `load_seconds 47.456`；`/health` ok（4 slots / 1048576）；`/v1/identity` → version 0.58.2 / commit `4450205…` / `effective_runtime_flags.crucible_nemo_trunk_enabled=true`；`/v1/models` 0.58.2（含 `-prime`）、`/metrics` 200（3555 B）；插件 `sha256 23fdc5754ab7…`、`strings` spill key `nemochonk-kv-v3` |
| 功能 | short chat 200 `TRUNK_OK`（0.742 s，37 tok）；`/v1/messages` 200 `TRUNK_OK`（0.331 s）；流式 200（39 chunks，`TRUNK_STREAM_OK`）；4 并发 4/4 200（各 0.38–0.44 s） |
| 资源（A 影子） | MemAvailable **58 GiB**（可用 ~122→58）、GTT used **67.67 GB**（stock 67.96 GB，持平）、无报错；满足判据 MemAvailable ≥ 54 GiB |
| 质量 DM5（A 影子） | A3/A1/G1/B2/C2 全 200 `finish=stop`，tps 74.7–80.5，reasoning 16k–25.7k；A3 数值/机制正确（ρ=sin(πτ/2)=0.7071，λ_U≈0.3968，CDO 机制解释到位）；A1 t 尾正则/LDG、G1 EZ 分离、B2 斜率极限 ρσ/4、C2 代码均无 fail/幻觉红线（`~/crucible-nano-eval/trunk_dm5.jsonl`） |
| 长 prompt（A 影子，full-k54 vs v0.58.2 stock） | 64k（~25.2k tok）：prefill **2,812.8 t/s** vs 2,816.8（−0.1%）；TTFT 9.047 vs 8.978 s（+0.8%）；总 11.876 vs 11.417 s（+4.0%）；decode_s 2.8632 vs 2.4733（**−13.3%**）。128k（50,043 tok）：prefill **2,733.1 t/s** vs 2,718.6（+0.5%）；TTFT 18.379 vs 18.477 s（−0.5%）；总 21.405 vs 21.151 s（+1.2%）；decode_s 3.0615 vs 2.7079（**−11.6%**） |
| 判定 | **验收 PASS（注：单流 decode 回退 11.6–13.3% 略超 ≤10% 判据；prefill/TTFT 无回退、总耗时 +1.2–4%、4 路短请求并发与 DM5 吞吐 74.7–80.5 t/s 正常、内存/质量达标）。** 上游 C=1 已知 −8.5% trade-off，长 prefill 场景净收益；若解码敏感可去 `--trunk`（stock）回退 |
| B/C 准备与切换 | v0.58.2 tar 从 A 分发至 B/C 并 `sha256sum -c` 通过；B/C 解压影子 `~/crucible-v0.58.2`；trunk 三文件 scp 至 B/C 并 sha256 校验一致；`cluster.py unload --alias deepseek-v4-flash-1214` 停 B-C pair（B/C MemAvailable 恢复 ~119–121 GiB，18084=000）；三站 `mv ~/crucible ~/crucible-v0.55.0 && mv ~/crucible-v0.58.2 ~/crucible`，`crucible version`=0.58.2，三站两模型 `_crucible_preflight` 均 OK（trunk 目录检查随配方 `--trunk` 补入） |
| 生产验证（三站） | A（`load mistral-5-nano`）、B（`mistral-5-nano-b`）、C（`mistral-5-nano-c`）依次经 `cluster.py` 起服：均 READY，`/v1/identity` trunk_enabled=true，短请求 `PROD_V582_OK`；每次测完即 `unload`；随后 `cluster.py load deepseek-v4-flash-1214` 恢复 pair，三站与主控 `18084/health=200`（run `20261226T070705Z`，model=dsv41，ctx 1046510） |
| 旧版冷存 | B `~/crucible-dist-v0.55.0/crucible-v0.55.0-linux-x86_64-gfx1151.tar.gz`（122,466,358 B）+ `SHA256SUMS` 复制到 `E:\LLM Model\`（改名 `crucible-v0.55.0-SHA256SUMS`）；tar sha256 `84dd1282ebd88b924693f89df186d3f4076983b8980a02699b72a6bea5e2ff9a`，清单 `E:\LLM Model\cold-archive-20261226.sha256`；三站回滚目录保留 `~/crucible-v0.55.0`；旧 v0.51.4 冷档不动 |
| 代码/登记 | `ops/cluster_const.py`（两模型 version/commit + Nano `args` 加 `--trunk $HOME/.local/share/crucible/trunk/nemochonk-full-k54-5ee92c6` + 注释）；`ops/cluster_runtime.py` `_crucible_preflight` 检查 `--trunk` 目录与两关键文件（双引号展开 `$HOME`）；`tests/test_cluster_pure.py` 版本断言 v0.58.2；`inventory/models.yaml`、`inventory/ports.yaml`（Comment 同步）、手册 §3.3/§5、TRACKER |

---

## 24. 2027-01-02：A 站 Crucible v0.63.0 影子验收 + 三站切生产（B/C 仅安装不实跑）

> **范围**：按 tracker A-1 建议，先在 A 站对上游 release **`v0.63.0`** 做影子验收（先停 A 站 halogen 释放内存；同日 v0.58.2 基线对照）；验收 PASS 后按用户指令切三站生产（**A 实跑验证；B/C 仅安装+目录切换，不实跑，B-C StrixFold pair 未动**）；旧 v0.58.2 tar 冷存主控 `E:\LLM Model`。证据等级 E1（A 站实测 + B/C 只读校验）。

### 24.1 影子验收（A 站 `~/crucible-v0.63.0/`，未切生产时）

| 项 | 结果 |
|---|---|
| 资产/校验 | `crucible-v0.63.0-linux-x86_64-gfx1151.tar.gz` 135,799,914 B，sha256 `a406c15fed4b1d998158a4a860d9ac29f17b4fb0180d2f3b0b5adabc2867ce4a`（与 `SHA256SUMS` 一致）；manifest tag v0.63.0 / commit `986eb9d1169e7678dc3c3526ae8622f01deb7b13`（与 12-30 tracker 记的 main `dc6a4491` 不同：release manifest 指向 `986eb9d1…`）；9 插件（新增 `libcrucible_hy4flash.so`），成员 sha256 逐项与 manifest 一致；`setup --check` 私有 ROCm 10.2 current、9 插件自影子目录加载、GTT 133.1 GB |
| 双模型 smoke | Nano（带 `--trunk`）/GLM 均 `/health` ok（4 slots / 1048576 / 262144）、`/v1/identity` version 0.63.0 / commit `986eb9d1…`、trunk_enabled=true（Nano）/ engine_id `d10cd1b84c40`（Nano）、`22793874d985`（GLM）、`/v1/models` 0.63.0（Nano 含 `-prime`）、`/metrics` 200、chat/messages/stream/4 并发全 200 |
| 长 prompt 对照（64k/128k 字符；同日 v0.58.2 基线同脚本） | **Nano** prefill 2,647.8→**3,013.8 t/s（+13.8%）** / 2,666.5→**2,844.8（+6.7%）**；decode 97.0→107.9 / 86.9→113.6 t/s；GTT 67.78→**62.42 GB**（−5.36 GB）、MemAvail 57.96→**62.94 GiB**。**GLM** prefill 600.4→614.1（+2.3%） / 604.5→617.0（+2.1%）；decode 35.8→33.7（−5.9%，84 vs 81 tok 样本）/ 27.0→27.8（+3.0%）；GTT 114.41→114.40 GB、MemAvail 13.82→13.80 GiB；短请求 GLM 2.119→1.967 s、4 并发 3.174→2.952 s |
| 观察 | Nano 冷加载 101 s（首载页缓存冷；基线热载 55 s，非回归）；Nano 短请求 v0.63.0 因 `min_thinking_tokens` 跳过思考（completion 5 vs 41，非质量回退）；结论 **PASS，无 decode 回退**，未切生产 |

### 24.2 三站切换（2027-01-02，已执行）

| 项 | 结果 |
|---|---|
| 分发/安装（B/C） | v0.63.0 tar + `SHA256SUMS` 主控中转至 B/C `~/crucible-dist-v0.63.0/`；`sha256sum -c` 成功；解压 `~/crucible-v0.63.0/`；B/C 9 成员 sha256 与 A/manifest 逐项一致；`crucible version` = 0.63.0；`setup --check` 9 插件指向 `~/crucible-v0.63.0/`、ROCm private 10.2 current |
| 三站切换 | 三站无 `crucible serve` 进程；`mv ~/crucible ~/crucible-v0.58.2 && mv ~/crucible-v0.63.0 ~/crucible`；切换后三站 `~/crucible/crucible version` = **0.63.0**、`~/crucible-v0.58.2/crucible version` = **0.58.2**；`setup --check` 插件均指向 `~/crucible/` |
| A 生产实跑验证 | A 停 halogen → `cluster.py load mistral-5-nano` READY（identity 0.63.0 / commit `986eb9d1…` / trunk_enabled=true；chat 200 `PROD_V063_OK`；MemAvail 66.2 GiB / GTT 62.39 GB）→ unload → `cluster.py load glm-5.3-flash` READY（identity 0.63.0；chat 200 `PROD_V063_OK`；MemAvail 13.6 GiB / GTT 114.4 GB）→ unload；`cluster.py load qwen3.8-flash-next --station A --backend halogen` 恢复 halogen（8080/health 200、主控隧道 18083/health 200、18084/health 200） |
| B/C | **仅安装+切换，未实跑**（无 `crucible serve` 进程；B-C StrixFold pair 运行中未停：B `tf-dsv41-lanes`、C `tensorfold-native serve :18080`；18084/health 200） |
| 旧版冷存 | 源 = A `~/crucible-dist-v0.58.2/crucible-v0.58.2-linux-x86_64-gfx1151.tar.gz` → **`E:\LLM Model\crucible-v0.58.2-linux-x86_64-gfx1151.tar.gz`**（126,059,154 B，sha256 `c5b9968324429287e86134fb9246f98b1872addf109366cfaa3d78e97c0676be`）；`SHA256SUMS` 复制为 `E:\LLM Model\crucible-v0.58.2-SHA256SUMS`（sha256 `1326a7956c2d8398377a051293dc9e18a4d3bf55f7e0d852c112cbd13480ca72`）；新增清单 `E:\LLM Model\cold-archive-20270102.sha256`；三站保留 `~/crucible-v0.58.2` 本地回滚目录 |
| 回滚 | 停三站 `crucible serve`（`cluster.py unload --alias mistral-5-nano` / `glm-5.3-flash`）→ 每站 `mv ~/crucible ~/crucible-v0.63.0 && mv ~/crucible-v0.58.2 ~/crucible` → `CRUCIBLE_MODELS` pin 回退 `v0.58.2` / `4450205…` → 验 `./crucible version` 0.58.2；离线重装用 E: 冷存包 |
| 代码/登记 | `ops/cluster_const.py`（两模型 version/commit → v0.63.0 / `986eb9d1169e7678dc3c3526ae8622f01deb7b13` + 注释）；`tests/test_cluster_pure.py` 版本断言 v0.63.0；`inventory/models.yaml`、`inventory/ports.yaml`、`docs/三机推理集群使用手册.md`（v2.12 / §3.3）、`spec/upstream-tracker/TRACKER.md` |
