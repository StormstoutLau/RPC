# 运维度量口径（CALIBERS）

> **为什么有这一页**：2026-12-15 的 1214 下载 / 模型路径归一过程中，多次因为"口径不一致"产生假读数与误判 ——
> 稀疏文件被报成满进度、manifest 字段读错判 FAIL、单连接速率当聚合速率用。这些口径对人和 agent 同样适用，
> 所以从项目记忆挪到仓库这一页做单一真值；`project_memory.md` 只留三条行为规则并指向本页。
>
> **用法**：报告里一句话引用，如「口径见 `spec/ops-metrics/CALIBERS.md` §1」。新增口径改本页，不改 memory。

## 1. 体积

- 报"已落盘 / 占用"用 `du -s --block-size=1 <path>`（**块占用**，稀疏文件不虚报）。
- `du -sb` / `du -sh` 是**表观大小**（`-b` 隐含 `--apparent-size`）；aria2 未写完的分片会显示成满尺寸。
- 反例：2026-12-15 17:50 用 `du -sb` 读到 142 GiB，实际只落了 2 GiB（`--file-allocation=none` 的稀疏写）。
- 逻辑视图（含软链目标）用 `du -sL --block-size=1`；物理占用用**不带 `-L`** 的物理库路径。

## 2. 校验（sha256 / 清单）

- HF LFS 文件：以 API `siblings[].lfs.oid`（即 sha256）为准；git 小文件：`blobId`（git blob sha1）。
- 本地复核：`sha256sum -c <manifest>`（`hash  filename` 两列）；不要用 md5 替代。
- **先看清单字段名**：1214 的 `original_files.json` 用 `bytes`（不是 `size`）、`path` 含目录 —— 按 `size` 读会把期望值读成 0 并误判 FAIL。
- **只校验"计划内文件"**：射程由 lock 的 `engram_shard_numbers` / `file_manifest` 决定；清单列全仓 ≠ 要求全下（1214 Engram 只取 47/48）。

## 3. lock / 真值文件位置

- StrixFold 输入工具：`TFP_INPUT_LOCK` **必须位于 `tools/dsv41-hip/` 之内**；不设则回退 1017 的 `source_lock.json`。
- 远端执行：环境变量写进 **ssh 命令内部**（`ssh node0 "TFP_INPUT_LOCK=$HOME/tfp/deploy/current/… cmd"`），本机 `export` 不会被继承。
- 版本真值：`git rev-parse HEAD` 传给 `deploy_rank0.sh --bin-commit`，不要手写 commit。

## 4. 模型路径

- 实体唯一落点：`~/.lmstudio/models/<owner>/<repo>`；`/data/models/gguf/<owner>/<repo>` **只允许软链**。
- 判形态用 `[ -L ]`；`find -L` 会穿透软链，**看不出**形态。
- 修法：孤儿 `cluster.py models link --go`；聚合视图真目录 `models normalize --go`；死链 `models prune --go`。
- 门禁：`rpc_check --only models` 同时判孤儿 / 断链 / **形态漂移**。

## 5. 速率

- 必须说明测法：**单连接 / N 并行聚合 / N 文件 × M 连接**，三者不可互换。
- `curl` 8 MiB Range + `--max-time 30` 要求 ≥0.27 MB/s 才有非零读数；`0 KB/s` 应读作"低于可测"，不是断网。
- 门控阈值与下载器连接数必须同口径：`单连门槛 ≈ 聚合门槛 / 连接数`。
- 反例：3 MiB/s 的**单连接**门控，在"单连 0.2 MB/s、8 连接聚合 2 MB/s"的链路上永远不会触发（2026-12-15 实测 0 次启动）。
- 聚合真实速率以 `du -s --block-size=1` 的增量 / 时间计算（见 §1）。

## 6. 模型清单真值

- 别名 / 站上 conf：`inventory/models.yaml`（门禁 `inventory` + `aliases`）。
- 文件级身份：StrixFold 的 `locks/*.json` + `assets/*_files.json`（含 sha256 / tensor 计数 / K2 直方图）。
- 两套不混用；**同名不同 layout 的仓库不是替代**（nixlab 1214 = 52 文件、LibertAIDAI 1214 = 69 文件，仅 9 个同名）。

## 7. 时间

- 站上日志为本地时区（+0800）；与 GitHub（UTC）比对前先换算（`date -u`）。
- 判"某动作是否发生过"用**事件计数 + 目录 mtime**（如 `grep -c '启动 aria2c'`），不要只看有没有进程。

## 8. 本页的边界

- 本页只定义"怎么量、量什么"；不改任何组件行为。
- 口径若与代码冲突，以**代码 + 门禁输出**为准，并回头修本页。
