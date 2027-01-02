---
proj: dogfood
task: 对给定主题写一句极简结论（只做本片范围，不做全局总结）
model: ultra
cli: opencode
sensitivity: public
readonly: true
timeout_s: 300
accept:
  - test -s out/shard-written.txt
decompose:
  - subject=路由层 | 用一句话说明「路由层」在这个抽象系统里的职责，写入 out/shard-written.txt
  - subject=缓存层 | needs=路由层 | 用一句话说明「缓存层」与路由层的关系，写入 out/shard-written.txt
evidence-manifest:
  version: 1
  subjects:
    - name: shard-written
      path: shard-written.txt
      state: out/shard-written.txt
      digest: sha256
---
> **`needs=` 探针（正向 · 片2 `needs=路由层`，引用可达）**。
> **期望读数（P-008 乙期起）**：`SPLIT_NEEDS: n=2 with_needs=1 status=ok` · `SPLIT_NEEDS_UNSUPPORTED` ·
> **exit 2 · 零子进程**（乙期：带 `needs` 一律响亮拒绝；旧口径「声明可跑」已撤销，见 `graph-shard-dependency` DESIGN §1.3-S1）。
> **甲1 起**：按波次派发（`SPLIT_DONE` / `SPLIT_SKIPPED`）；**甲2 起**：依赖片真拿到上游产物。
> `join.json` 含 `needs_graph`（**标「派生非真值」**）与 `waves`/`width_max`/`skipped`/`skipped_count`。
> ⚠ `needs` 语义 = **数据依赖**（S1 2027-01-02 裁定）；分片间不共享锚点（契约 §6.2-2）。
> ⚠ `accept:` 是**必需**的（`TaskContract.accept` 非空 ⇒ 否则 D7 P0 硬拒 exit 3，见 2026-10-13「转硬拒」）。
