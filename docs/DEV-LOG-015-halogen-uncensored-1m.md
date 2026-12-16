# DEV-LOG-015: 无审查 Qwen3.8-Flash 1M 从手工容器转入统一配方（A/B 两站）

> **日期**: 2026-11-09
> **Feature**: 把 A/B 两站的无审查（abliterated）+ 1M 形态从「手工 `docker run`」收进
> `CONTAINER_MODELS` / `STATION_ROUTES` / `inventory` / 手册，消除「统一入口会把生产覆盖回 stock」的风险
> **性质**: **含实测**（两站 `/health`、`claude -p`、主控 `/v1/messages`、容器 SHA256）
> **依据**: [2026-11-05 无审查 Qwen3.8-Flash B 站试点](research/2026-11-05_halogen无审查Qwen3.8-Flash-B站试点.md) ·
> [2026-10-27 GLM1M/Qwen1M 启动与 cc-switch 接入 §10](2026-10-27_GLM1M_Qwen1M_启动与cc-switch接入.md) ·
> [ADR-0014](../adr/ADR-0014-halogen引擎引入与容器写动作扩权.md) · [手册 §3.2/§3.4](三机推理集群使用手册.md)

---

## 1. 背景：能力有了，但没进管理面

| 日期 | 事件 | 当时的管理形态 |
|---|---|---|
| 2026-11-05 | B 站试点无审查 GGUF（37–38 t/s） | 手工容器 `halogen-uncensored`，用完删除 |
| 2026-11-06 | 换 **v2 同形态 abliterated `.hgn` r2**（47.27–47.96 t/s，capbench 18/19） | 手工容器 `halogen-abliterated`，用完删除 |
| 2026-11-09 | A 站起无审查 1M；随后 B 站同款；B 站 claude code 接 1M；主控 cc-switch 加两条 provider | **手工 `docker run`** |

问题：`CONTAINER_MODELS` 只有一条 stock 配方（`checkpoint=/hgn/qwen38-flash-next-v2.hgn`，262k），
而 `cluster.py load qwen3.8-flash-next --backend halogen` 是统一入口 ——
**任何人跑一次「恢复生产」，都会把 A/B 的无审查 1M 用 `docker rm -f halogen` 覆盖回 stock 262k**。
同时 `inventory/models.yaml` 仍写「三站全 stock v2」，门禁全绿却与实况不符。

## 2. 执行（2026-11-09）

### 2.1 站点动作

| 站 | 动作 | 读数 |
|---|---|---|
| A | 权重 B→A 雷电 rsync（617 MB/s，2m17s）+ sha256 校验 | `7bbac319…` 与 B 站原件一致 |
| A | `halogen-stock-backup` 停机改名 → 起无审查 1M 容器 | `context=1048576`、`kv_cache=int8`、`max_tok=16384` |
| B | 同 A（B 站为原件，不需拷贝） | 同上 |
| B | `~/.claude/settings.json`：`MAX_CONTEXT_TOKENS` 120000→**1000000**、`MAX_OUTPUT` 32000→**16384** | `echo "只回复：OK" \| claude -p` → `OK` |
| 主控 | cc-switch 新增 `Halogen Qwen3.8-Abliterated 1M (A)`(18083) / `(B)`(18081) | 经 18081 `/v1/messages` → 200 |

### 2.2 纳管改动（本次）

| 文件 | 改动 |
|---|---|
| `ops/cluster_const.py` | 新增 `HALOGEN_IMAGE` 单一真值（两配方共用）；`CONTAINER_MODELS["qwen3.8-flash-next-abl-1m"]` 整份配方（checkpoint / 三个挂载 / 1M 三件套 env / `assets.min_bytes` / `fallback_alias`）；`STATION_ROUTES` 加 `-a` / `-b` |
| `ops/cluster_runtime.py` | `_load_container_model` 的 READY 提示支持 `fallback_alias`（无站内 conf 的别名不再给出必失败的 `--backend unsloth` 提示） |
| `inventory/models.yaml` | 新增 `qwen3.8-flash-next-abl-1m`（`stations: [A, B]`、`conf: []`、`route: B`），并写明与 stock 互斥 |
| `docs/三机推理集群使用手册.md` §3.4 | 补 A/B 1M 实况 + 「新增一条容器模型的固定流程」五步 |
| `docs/2026-10-27_..._cc-switch接入.md` §10 | 两站服务形态、主控调用、B 站 claude code 调用、回滚 |

## 3. 门禁与验证

- `py ops\rpc_check.py --quick`：**PASS（41 绿 / 2 黄 / 0 红）**
- `py ops\rpc_check.py --only halogen-assets`：**PASS（5 站例）**——stock A/B/C + 无审查 A/B 的 checkpoint / ngram / tokenizer 全部按 `assets.min_bytes` 就位
- `check_aliases` (7)：新增两条按站路由名 ↔ `inventory` 的 `stations` 双向校验通过；`model-families` 已把新 alias 归入 `qwen` 族（微调者记 note）
- **统一入口实测**：`py ops\cluster.py load qwen3.8-flash-next-abl-1m-b --backend halogen` → `READY ✓ (context=1048576 · kv_pool_positions=1048576)`
- 运行态验证：两站 `/health` 均 `context=kv_pool_positions=1048576`；主控 18081/18083 `/v1/messages` 200
- 顺带修正：`_load_container_model` 的 READY 提示新增 `fallback_alias` 支持 —— 无站内 conf 的容器别名不再提示一条必失败的 `--backend unsloth`，而是回退 stock 容器配方。
- **运行态漂移校验（2026-11-09 补）**：`check_halogen_assets` 新增一段「在跑容器 ↔ 已登记配方」核对——
  ① `HALOGEN_CHECKPOINT` 必须命中某个 `CONTAINER_MODELS` 配方；② 配方声明的每项 `env` 必须逐字一致；
  ③ 该站必须在 `inventory` 的 `stations` 里。**负向验证已做**（内存内改配方、不动站）：
  - 把 `HALOGEN_KV_SLOTS` 改成 2 ⇒ `FAIL`，逐站点名 `期望 '2'，实际 '1'`（A/B 两站）
  - 把 `checkpoint` 改成未登记路径 ⇒ `FAIL`，`checkpoint '…abliterated.hgn' 不属于任何 CONTAINER_MODELS 配方（手工容器/未纳管）`

## 4. 边界与回滚

- **互斥**：stock 与无审查配方同名容器 `halogen`、同端口 `8080/8731` ⇒ 同站同时只能跑一个；`load` 先 `docker rm -f halogen`。
- **回滚 stock**：`cluster.py load qwen3.8-flash-next --backend halogen`（A/B 各一次）。
- **单站回滚（不经统一入口）**：`docker rm -f halogen && docker rename halogen-stock-backup halogen && docker start halogen`。
- **1M 代价**：`max_tok` 32768→16384；静态 YaRN 对每个位置缩放（#225，未修）；短文本质量风险仍在。
- **未纳入**：C 站仍是 stock 262k。
- **运行态校验的射程**：只比对「配方声明过的字段」（checkpoint + `env` 子集）+ 站声明，不比对镜像层之外的自由参数（如 `HALOGEN_ATTN_FA` 等镜像默认项）；容器不存在时跳过，不判红。
