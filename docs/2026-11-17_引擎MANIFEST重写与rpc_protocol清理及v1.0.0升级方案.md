# 2026-11-17 引擎 MANIFEST 重写与 rpc_protocol 清理及 v1.0.0 升级方案

> **状态**：分析定稿；执行记录见 §6（2026-11-17 逐步追加）。
> **2026-11-26 复核**：上游已发布 **`v1.1.0`**（semver 正式版，含 DSpark 官方化 #32016、RPC #32896/#32651、槽位调度重构 #32154）；本文 §5 的「升级候选 = v1.0.0」**已过期**，目标版本见 [TRACKER §1.21](../spec/upstream-tracker/TRACKER.md)（改为 **≥ v1.1.0**）。§1–§4 的 MANIFEST / protocol 结论不变。
> **真值**：[engine-versions.yaml](../inventory/engine-versions.yaml)（台账）· [UPGRADE_SOP.md](../spec/vulkan-version-control/UPGRADE_SOP.md)（流程）。
> **触发**：补测 `rpc_protocol` 后发现 MANIFEST 头部仍是迁移期假值，且 `/opt` 下 5 个目录承载 4 种 RPC 协议。

---

## 1. 结论

1. **MANIFEST 不全量重写。** 只重建现役 `23b0202a` 的 9 行头部（每个值都有实物来源），`[md5]` 段原样保留；`glm5next` 只改 rpc 单行；`v0.7.0` 先决定去留再动；`9859`、`91f6a6cf` 不碰。
2. **rpc_protocol 的「多版本」不能统一成一个号** —— 它是构建产物属性。能清理的是承载它的目录：可立即 5→4（退役 `91f6a6cf`）；`glm5next` 因 arch 兼容被卡住、不能退役，`v0.7.0` 是否可退待完整加载；因此本轮下限是 **4 目录 / 3 种协议**。
3. **升级唯一现实候选是 v1.0.0**（tag `b1b770d`，RPC **v10.0.0**），但性能理由不成立（落后 907 提交、EV-14 净收益≈0）。影子探针显示：v1.0.0 **无法加载现有 GLM GGUF**（`unknown model architecture: 'glm5next'`），因此「升级后退役 glm5next」不成立；Nemotron omni 代码存在但未完整加载。⇒ **本轮不升级**，维持 `23b0202a`。

---

## 2. 证据（2026-11-17 实测）

| 目录 | 实测 rpc | 二进制自述 | MANIFEST 现状 | 处置 |
|---|---|---|---|---|
| llama.cpp-9859 | v4.0.1 | 9859 (4fc4ec554) | 自洽；A/B 仅 build_host 与 rpc 注释不同 | 不动（冻结基线） |
| llama.cpp-master-91f6a6cf | v6.0.0 | 0.4.0-dev build 1533, commit 91f6a6cf | 自洽 | 退役候选 |
| llama.cpp-master-23b0202a | v8.0.0 | 0.6.0-dev build 0, commit unknown | commit unknown, version 0, build_date 2026-07-02, cmake unknown | 重建头部 |
| llama.cpp-glm5next-20260928 | v7.0.0 | 0.4.1-dev build 0, commit unknown | 第 11 行 rpc 待复核；[md5] 在第 13 行 | 只改 rpc 单行 |
| llama.cpp-v0.7.0-620d2225 | v8.0.0 | 0.7.0-dev build 0, commit unknown | A/B 79 条 md5 全不符；C 为 10-17 原产物 | 暂缓，待影子结论 |

补充事实：

- **上游**：`master` HEAD = `d998c676`（2026-11-16T19:39Z）；现役 `23b0202a` 与其比较为 `ahead_by 907 / behind_by 0`。
- **v1.0.0**：annotated tag `a6d1a74d` → commit `b1b770d90d94cad9e9ea5b993bdbc383a522fb28`；B 站已有构建 `~/build/llama-v1.0.0`（2026-11-16 19:56），**未部署**，启动实测 **RPC v10.0.0**。
- **影子对照**：B 站 `~/build/llama-master-e197cef4`（10-22）RPC v8.0.1。
- **cmake 真实值**：B 站 `~/build/llama-master-23b0202a/CMakeCache.txt` 与 `~/build/llama-v0.7.0-620d2225/CMakeCache.txt` 均存在，确认 `Release`、`GGML_VULKAN=1`、`GGML_RPC=ON`、`GGML_HIP=OFF`、`GGML_CUDA=OFF`、GNU 13.3.0。
- **三站 MANIFEST 不必字节一致**：`9859` 在 A 与 B/C 的差异只有 `build_host` 与 rpc 注释，三站 `md5sum -c` 各自通过。真正的不变式是「本机 md5 段通过 + current 的 commit/version/rpc_protocol 三站一致 + 台账为唯一真值」。
- **tarball 构建的引擎无法自证 commit**：`23b0202a`、`glm5next`、`v0.7.0` 的 `--version` 均自报 `commit unknown`。MANIFEST 的 commit 是声明，不是证明。

---

## 3. MANIFEST 裁定

### 3.1 23b0202a 新头部（`[md5]` 保持第 10 行起）

```text
# MANIFEST — 生成于 2026-10-11 由 gen_manifest.sh；头部于 2026-11-17 按构建残留/产物实测重建（commit 取自源 tar 名，tarball 无 .git；cmake_flags 取自 CMakeCache.txt；rpc_protocol 三站启动实测）
commit       = 23b0202a
version      = 0.6.0-dev
build_host   = scott-lau-GTR-Pro
build_date   = 2026-10-11
toolchain    = GNU 13.3.0 for Linux x86_64
cmake_flags  = -DGGML_VULKAN=1 -DGGML_RPC=ON -DCMAKE_BUILD_TYPE=Release (GGML_HIP=OFF GGML_CUDA=OFF; CMakeCache.txt)
rpc_protocol = v8.0.0
[md5]
```

纪律：

- **只在 B 站生成一次，再原样分发 A/C**。`gen_manifest.sh` 读 `hostname`，各站各跑会写出不同 `build_host`。
- `commit` 的证据等级写在首行注释，台账保留 `provenance_gap: true`。
- **字段归一**：`rpc_protocol` 只留裸 `vX.Y.Z`，把「三站实测」移到首行注释与台账；`cluster.py versions` 的跨站字符串比较不能被长注释污染。

### 3.2 其余目录

| 目录 | 裁定 | 理由 |
|---|---|---|
| 9859 | 不重写 | 冻结回滚基线；A/B 差异合法 |
| 91f6a6cf | 不重写 | 直接退役，重写无意义 |
| glm5next | 只改第 11 行 `rpc_protocol = v7.0.0` | 行数不变，`[md5]` 偏移不变；commit 不可恢复（source 是分支 URL） |
| v0.7.0 | 暂缓 | A/B 为 11-06 重建、C 为 10-17 原产物；若影子验证后退役则不必重建；若保留则统一到 11-06 构建后重生成一次 MANIFEST |

### 3.3 不做全量重写的理由

- `glm5next` 的 commit 无法恢复，硬写等于造假；`v0.7.0` 三站是不同产物，强行一致会掩盖差异。
- 重写只让门禁变绿，不改变证据等级。建议门禁增加一条：台账中 `current` 带 `provenance_gap: true` ⇒ 额外报 WARN（否则「重写成绿色」会掩盖缺口）。

---

## 4. rpc_protocol 清理

### 4.1 概念

- 协议版本由构建决定，**不能配置统一**；多目录并存本身不冲突（只有 `/opt/llama.cpp` 指向的那个在跑）。
- 兼容性是严格同版握手：v8 head 只能连 v8 worker，v10 只能连 v10，**没有向后兼容**。所以「清理协议版本」实际是「清理构建目录」。

当前 4 种协议：`v4.0.1`（9859）· `v6.0.0`（91f6a6cf）· `v7.0.0`（glm5next）· `v8.0.0`（23b0202a、v0.7.0）。

### 4.2 清理矩阵

| 目录 | 协议 | 活跃引用 | 门禁约束 | 裁定 |
|---|---|---|---|---|
| 9859 | v4.0.1 | 回滚基线 | `backend` 强制三站在位 | 不可删 |
| 23b0202a | v8.0.0 | 现役 symlink | `engine`、`engine-manifest` | 不可删 |
| glm5next | v7.0.0 | GLM 加载必须 `--engine glm5next-20260928`（[cluster_const.py](../ops/cluster_const.py)） | — | 保留，或升级验证后退役 |
| v0.7.0 | v8.0.0 | Nemotron 3.5 Super VL 指定 `LLAMA_SERVER_BIN`（[models.yaml](../inventory/models.yaml)） | — | 保留，或升级验证后退役 |
| 91f6a6cf | v6.0.0 | 无模型/配置引用；回滚目标是 9859 | — | 立即退役 |

### 4.3 两步清理

**第一步（可立即，5→4，协议 4→3）**：归档并删除 `91f6a6cf`。
- `/data/backup/llama-cleanup-20261117/` 存 tar + sha256 + MANIFEST 副本；
- 同步台账、SOP、TRACKER；
- B 站 `~/src` 与 `~/build` 的 91f6a6cf 保留（构建溯源），只删 `/opt` 产物。

**第二步（条件，4→2，协议 2 种）**：v1.0.0 验证通过后退役两个变体。
- GLM 在 v1.0.0 主线可加载（#27773 已于 2026-09-30 合入）+ Nemotron VL 可加载；
- 归档删除 `glm5next-20260928` 与 `v0.7.0-620d2225`，回到 SOP 原始规则「current + 9859」。

### 4.4 注意

- **同名不同物**：`v0.7.0` 在 A/B 是 11-06 重建、C 是 10-17 原产物。若保留，必须统一到一个构建，否则台账单值模型无法表达两站。
- **`glm5next` 的 `[md5]` 在 13 行**：通用 `tail -n +10` 校验会对它产生假红；工具应改成按 `[md5]` 行号解析。
- 删目录不改变运行时协议；协议由 symlink 目标决定。

---

## 5. v1.0.0 升级方案

### 5.1 决策门

**升**，仅当满足其一：

1. 影子 A/B 显示明确收益（建议门槛：prefill ≥ +10%，或 decode ≥ +5%，且无回归）；
2. v1.0.0 能替代 `glm5next` 与 `v0.7.0`（操作收益：4 目录/4 协议 → 2 目录/2 协议）；
3. 某个必须的修复只在新版。

**不升**：仅「版本新」不构成理由；1M 仍不可用（据 2026-11-16 实测，v1.0.0 总量降至 9.93 GB，但 4 GiB 单张量仍在，`#30815` 仍 OPEN）。EV-14 已证明 261 提交的净收益≈0，907 提交需要重新证明。

**2026-11-17 影子实测否定合并路径**：v1.0.0 的 `libllama` 含 `llama_model_glm5_next` / `glm5-next` / `GLM5-Next MTP`，但现有 GGUF 的 arch 串是 `glm5next`，加载直接失败（`unknown model architecture: 'glm5next'`）。除非重转或改模型元数据，否则变体无法退役。Nemotron 的 `nemotron_omni` 在 v1.0.0 的 `libmtmd` 中存在，完整加载未测。⇒ 本轮升级无充分理由。

### 5.2 四阶段

**Phase 0 · 影子验证（不动生产）**
- 用 B 站现成 `~/build/llama-v1.0.0`，非生产端口跑 DS4 512k、GLM 512k、Nemotron VL 加载 + 一次 decode；
- 记录 prefill/decode、加载时长、GTT/普通内存峰值；
- 扫 907 提交中 Vulkan/RPC/MoE/GLM/AMD-HIP 相关项，确认 `#31009`、`#31243` 在内、有无 revert 命中。

**Phase 1 · 产物化**
- 从完整 sha 取源：`codeload.../tar.gz/b1b770d90d94cad9e9ea5b993bdbc383a522fb28`，`gzip -t` 自证；
- B 站构建到 `/opt/llama.cpp-v1.0.0-b1b770d`；
- 新版 MANIFEST 一次写全：commit、version、build_host、build_date、toolchain、cmake_flags、rpc_protocol；行尾 LF；79 条 md5；
- tar + md5 记录，分发 A/C，三站 `md5sum -c` + MANIFEST 三字段一致。

**Phase 2 · 原子切换（维护窗）**
- 不沿用 SOP 的「A 先 B 后运行中切换」：A worker 变 v10 而 B head 仍是 v8，握手必失败。改为停 head + 两 worker → 三站同时切 symlink → 先起 A/C worker → 再起 B head；
- 验收：单机 PONG、RPC 双机 PONG、三站 `Starting RPC server v10.0.0`、`engine`/`backend`/`engine-manifest` PASS、GLM/DS4/Nemotron 三档冒烟。

**Phase 3 · 清理与收口**
- 先归档删 `91f6a6cf`（与升级无关，可提前）；
- 变体验证通过后归档删 `glm5next`、`v0.7.0`，并把 `models.yaml`/`cluster_const.py` 里的 `--engine` 路由改回默认；
- 更新台账 / SOP / TRACKER / README；保留 `v1.0.0-b1b770d` + `9859`。

### 5.3 回滚

- 三站 symlink 一起回 `23b0202a`，重启 workers/head；不能只回一站（v10/v8 不兼容）；
- `9859` 只能作为整机降级退路（协议 v4.0.1，模型与配置兼容性需另验），不是快速回滚目标。

### 5.4 前置检查

- Claude settings：A/C `MAX_CONTEXT=1M`、B `120k`，验收 512k/1M 前先对齐测试口径；
- 内存边界：cgroup `memory.max` 不覆盖 GTT，影子测试要同时看 GTT 与普通内存；
- v1.0.0 现有构建是 tarball 无 `.git`（commit unknown），必须按完整 sha 重新落档。

---

## 6. 执行记录（2026-11-17）

1. **落档**：本文件创建；分析依据为当日三站实测与上游 API。
2. **退役 91f6a6cf（已完成）**：三站归档到 `/data/backup/llama-cleanup-20261117/`
   （tar 各 24 MB + sha256 + MANIFEST 副本，127 条目），删除 `/opt/llama.cpp-master-91f6a6cf`；
   B 站 `~/src`/`~/build` 的源码与构建保留。`/opt` 现存 symlink + 4 目录。
3. **重建 23b0202a MANIFEST（已完成）**：9 行头部按 §3.1 写入，`[md5]` 段原样；
   三站同一哈希 `1ed309d38c035f496a2b84fb9ee4eb1c`，79 条 `md5sum -c` 全通过；原文件存备份目录。
4. **glm5next 单行更正（已完成）**：第 11 行改为 `rpc_protocol  = v7.0.0`，行数 141 不变，
   `[md5]` 仍在第 13 行；三站同一哈希 `b30ee637d0c290ba95085390b866a2ac`。
5. **v0.7.0（暂缓）**：A/B 为 11-06 重建、C 为 10-17 原产物，MANIFEST 未重建；
   待 v1.0.0 影子验证后二选一（退役归档，或统一到 11-06 构建后重生成）。
6. **架构兼容影子（已完成，低成本）**：
   - v1.0.0 加载现有 GLM GGUF：`unknown model architecture: 'glm5next'`（失败）；
   - 但 v1.0.0 的 `libllama` 含 `llama_model_glm5_next` / `glm5-next` / `GLM5-Next MTP` ⇒ 主线支持的是新 arch 名，现有 GGUF 需重转或改元数据；
   - v1.0.0 的 `libmtmd` 含 `nemotron_omni` / `nemotron_v2_vl` 等 ⇒ Nemotron VL 代码在（完整加载未测）。
7. **结论修订**：升级 v1.0.0 **不能**退役 `glm5next`；EV-14 净收益≈0 仍成立 ⇒ **本轮不升级**，维持 `23b0202a`。
   `v0.7.0` 是否可被 v1.0.0 替代留待下次完整加载验证，本轮保持现状。
8. **门禁**：`engine-manifest` 台账 4 目录 / 三站可达，余 3 条 WARN 均为已登记 `provenance_gap`；
   `backend`、`doclinks`、`md-tables`、`syntax`、`inventory` 全 PASS；`cluster.py versions` 三站一致。
   **决策记录** = [ADR-0016](../adr/ADR-0016-引擎产物溯源重建与v1.0.0暂缓升级.md)。
9. **事故与更正（B 站 kernel panic）**：为验证 `glm53-mainline`（147 GB，arch=`glm5-next`）在 v1.0.0 下
   的可加载性，在 B 站单机执行 `-ngl 0` 直读；13:16:59 `llama-server invoked oom-killer`，系统
   deadlocked on memory，13:25 人工重启。重启后：内存 121G 空闲、无遗留进程、引擎/MANIFEST/79 条 md5
   全部正常、无 I/O 错误，`models meta` 与三站指纹恢复。**更正**：v1.0.0 与 `glm53-mainline` 的
   **运行时**兼容性仍未验证，仅确认了 arch 名匹配；后续必须双机 RPC + 内存预算，禁止单站硬读 147 GB 权重。

