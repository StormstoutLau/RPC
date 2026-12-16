# DSpark 投机解码在 RPC 双机落地 —— 0731 实测 + GLM-5.3 加速面复核

---

id: research-dspark-rpc-0731-2026-11-22
type: research
version: 1.0
status: done（E1 实测 + 配置已固化；旧变体已清理；未动生产 symlink）
date: 2026-11-22
depends: [upstream-tracker]
upstream: [ADR-0004, ADR-0014]

> **触发**：Scott 令「用 A B 两站测试，先停掉 AB 当前模型，B 站作 head、A 站作 worker」→「固化配置」→「旧变体删除，分析 GLM-5.3-Flash 有没有类似的提速 PR」。
> **证据分级**：E1 = 本仓/站上实测；E2 = 上游 PR/源码直读；E3 = 外部检索。

---

## 0. 结论前置

1. **DSpark 在 RPC 双机形态可用，收益显著**：`deepseek-v4-flash-0731`（B head + A worker，`--tensor-split 0.55,0.45`）decode **14.23 → 22.17 t/s（+55.8%，中位 +57.4%）**，draft 接受率 **68.7–76.6%**，4 槽全部 `speculative: true`，无 `GGML_ASSERT`。
2. **RPC 下未退化为 host copies**：日志 `DFlash target features via device buffer` —— 即用上了 #31506（11-03 合并）的「hidden features 走设备拷贝」路径，这是 RPC 形态能吃到收益的关键。
3. **踩到一个非确定性 SEGV，根因是自建引擎的调试打印**：`ggml-alloc.c` 的 `[VBUF] ... %s` 对 `g_alloc_rec[].name` 解引用，该字段是**野指针而非 NULL**（空判断无效），只在开 draft 后出现无名缓冲时触发。已在源码删除该解引用，重建为变体 `dspark2-20261122`（增量 ~100 s）。
4. **配置已固化到 conf**：引擎 + 4 个投机参数落在 `/etc/llama-instances/deepseek-v4-flash-0731.env`，普通 `load`（不带 `--engine`）已验证可复现同一数值。
5. **GLM-5.3-Flash 不缺 MTP**：现役 conf 已有 `--spec-type draft-mtp`，历史实测接受率 **0.52–0.75 / mean len ≈ 3.1**；上游 `#29928（GLM5Next MTP）` 已于 **2026-10-07 合并**（本仓 tracker §5 v3.23 已登记），#27917 仍是 OPEN/draft/CONFLICTING。
6. **GLM 真正还没吃到的增量是 Vulkan 内核**：`#28528 stream-k MUL_MAT`（11-19 合）、`#30207 chunked GATED_DELTA_NET`（11-20 合）**均晚于我们 11-16 的构建树**（源码 grep 确认不存在）。
7. **风险登记**：`#32045 OPEN` —— DFlash `accept()` 未回滚被拒位置的 KV；0731 的 DSpark 在**长生成**下需单独验证（本次只测 256 tok）。

---

## 1. 测试口径与结果（E1）

引擎：`/opt/llama.cpp-dspark2-20261122`（v1.0.0 树，Vulkan+RPC，head/worker 同版，md5 双站一致）。
draft：`dspark-DeepSeek-V4-Flash-0731-BF16.gguf`（10,896,057,568 B，md5 `330d2011be80d7b167dc3b699d934104`，arch `dflash`，81 张量）。
请求：`/v1/chat/completions`，`temperature=0`、`cache_prompt=false`、`max_tokens=256`，取 `timings.predicted_per_second`；每轮 3 次。

| 轮次 | 无投机基线 | DSpark | draft 接受率 |
|---|---|---|---|
| 1 | 14.215 t/s | 22.413 | 75.2%（176/234） |
| 2 | 14.242 t/s | 22.805 | 76.6%（177/231） |
| 3 | 14.232 t/s | 21.285 | 68.7%（171/249） |

固化后普通 load 复验：22.357 / 22.634 / 21.241，接受率逐位相同（确定性输出）。

## 2. 固化配置（单一真值 = B 站 conf）

```
EXTRA_FLAGS="-fa on --metrics --tensor-split 0.55,0.45 -md /data/models/gguf/6block/DeepSeek-V4-Flash-0731-GGUF/dspark-DeepSeek-V4-Flash-0731-BF16.gguf -devd Vulkan0 -ngld 99 --spec-type draft-dspark"
LLAMA_SERVER_BIN="/opt/llama.cpp-dspark2-20261122/llama-server"
LLAMA_RPC_SERVER_BIN="/opt/llama.cpp-dspark2-20261122/ggml-rpc-server"
```

- 加载：`python ops\cluster.py load deepseek-v4-flash-0731 --backend llama-rpc --worker A`（不再需要 `--engine`）；
- 备份：`/etc/llama-instances/deepseek-v4-flash-0731.env.bak-dspark2`（回退即还原该文件 + 重新 load）；
- 生产 symlink `/opt/llama.cpp` 未动；旧变体 `/opt/llama.cpp-dspark-v1.0.0-20261116` 已在 A/B 双站删除。

## 3. SEGV 根因与修复（E1 + E2）

- 现象：加载至 `[VBUF] chunks=5 recs=8256` → `chunk=0` 后 `SIGSEGV`（systemd `core-dump`，ExecMainStatus=11）；偶发成功，属非确定性。
- 取证：apport 的 `.crash`（`CoreDump: base64` 为 gzip）→ `gdb bt` 定位到 `ggml_gallocr_reserve_n_impl` 内的调试 `fprintf`，`%s` 实参为野指针，`strlen` 崩溃。
- 第一次只加空判断无效（打印出二进制乱码即证明指针非 NULL）；最终删除 name 解引用，重编 + 双站分发（`libggml-base` md5 `5a390a13…`）后稳定。
- 该打印是**该构建树自带的调试插桩**（`[VBUF]` / `[BIGCHUNK]`），上游无此代码；基线形态不触发。

## 4. GLM-5.3-Flash 加速面（E2）

| 项 | 状态 | 对我方含义 |
|---|---|---|
| `#29928` GLM5Next MTP | **10-07 已合** | 现役 `glm5next-20260928` 变体已等效具备，conf 已开 `--spec-type draft-mtp` |
| `#27917` Add MTP for GLM-5.3-Flash | OPEN / draft / CONFLICTING（2417 行） | 与 #29928 路线重叠，无需跟进 |
| `#28528` Vulkan stream-k MUL_MAT | **11-19 已合** | ❌ 不在 11-16 构建树；decode 主力算子，值得吃 |
| `#30207` Vulkan chunked GATED_DELTA_NET | **11-20 已合** | ❌ 不在构建树；AMD 需 RADV `KHR_coopmat_maintenance1`，未验证 |
| `#30499` GLM-5.3 next `-sm tensor` | 11-03 已合 | 本集群仍「合并≠可用」（#30075/#29418/#29466 全开，另有 #31081 对 MoE 禁用）⇒ 不建议 |
| `#32016` DFlash 投机框架重构 | 11-14 已合 | ✅ 已在 dspark2 树内 |
| `#31037/#31415/#31750/#27489/#27210/#27897` | 全 OPEN | MTP 后续增强，暂不可用 |
| `#32045` DFlash accept 未回滚被拒 KV | OPEN | ⚠ 0731 长生成质量风险，需长文验证 |

**结构性机会**：v1.0.0 源码已实建 `src/models/glm5-next.cpp`（含 `blk.*.nextn.*` 与 `GLM5-Next MTP` 断言）⇒ GLM-5.3 的架构 + MTP 已在主线，可考虑用单一线（新构建）替代未合入分支。历史拦路证据（E1）：mainline 直载 GLM 时 worker 侧 `failed to allocate RPC0 buffer of size 11057251712` / `compute pp buffers` 失败 ⇒ 换引擎必须同时调 ctx 与 tensor-split。

## 5. 建议的下一步（未执行，待批准）

EV-xx（影子 A/B，不切 symlink）：B 站从 **≥ `b12600`** 构建（含 #28528 + #30207 + 上游 glm5 MTP），分发 A 后：

1. 0731：dspark2 vs 新版（decode + **长生成一致性**，顺带覆盖 #32045 影响面）；
2. GLM-5.3：glm5next 分支 vs 新版主线（decode/acceptance，并解 worker compute buffer 分配）。
