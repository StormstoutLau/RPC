# DEV-LOG-016: halogen 0.19.1 B 站影子验证（EV-16）

> **日期**: 2026-11-12
> **Feature**: 按 [TRACKER §1.17](../spec/upstream-tracker/TRACKER.md) 的判定，在 B 站对 `0.19.1` 做单站影子验证；A 站由主控 claude code 在用，**全程未动 A 站**
> **性质**: **含实测**（容器 `/health`、19 题 capbench、3 题吞吐、工具参数回归）
> **依据**: [TRACKER §1.15/§1.17](../spec/upstream-tracker/TRACKER.md) · [2026-11-05 无审查试点](research/2026-11-05_halogen无审查Qwen3.8-Flash-B站试点.md)

---

## 1. 方法

| 臂 | 站 | 镜像 | checkpoint | ctx | 端口 |
|---|---|---|---|---|---|
| 影子 | B | **0.19.1**（digest `7ab5c3df…`，与 #251 报告者同一镜像） | abliterated r2 / stock v2（两轮） | 1048576 | 127.0.0.1:8741 |
| 对照 | C | 0.18.18（现役） | stock v2 | 1048576 | 127.0.0.1:8080 |

- 影子期间 **B 站生产停机**（同一张卡只能跑一个 1M 实例）；完成后已用统一入口恢复。
- **对照臂是 C 站**，不是 A 站：A 站正被主控 claude code 使用，按用户要求不抢资源 ⇒ 吞吐是**跨站 + 跨 checkpoint** 口径，只作「不退化」判据，不作精确增益。

## 2. 结果

### 2.1 加载与能力档（E1）

- `/health`：`engine=0.19.1` · `context=kv_pool_positions=1048576` · `kv_cache=int8` · `checkpoint_format=hgn` · `drafter_weights_loaded=true`
- **abliterated r2 `.hgn` 可直接加载**（0.20.0 声明 checkpoint 不变，0.19.1 同样兼容）；MTP head 正常
- 无 `LOWERING THE POOL`；启动日志新增 `warm start: one 15-token request ... before listening`（0.19.1 行为）
- 监听面变为 `[::]` + `0.0.0.0`（#231 的 IPv4+IPv6），但 publish 仍是 `127.0.0.1:8741` ⇒ 安全边界不变

### 2.2 质量（capbench 19 题，0.19.1 + stock）

**18/19**，唯一失败 `math-crt`（答 23，正确 17）——与 2026-11-06 两臂历史**完全一致**（stock 也答 23；abliterated 答 53）。无可测能力退化。

### 2.3 吞吐（3 题，greedy，enable_thinking=false，160 tok 上限）

| 臂 | Q1 | Q2 | Q3 |
|---|---|---|---|
| 0.19.1 + abliterated（B，8741） | 56.03 t/s（99 tok） | 65.46（26） | 82.09（107） |
| 0.18.18 + stock（C，8080） | 53.17（107） | 56.03（44） | 78.27（106） |

- 输出长度不同（Q2 26 vs 44）⇒ 只读「**不退化**」，不外推 +5~17% 的增益。
- 0.19.0 的「整文件重写 +30%」需要长文件生成场景才能测，本轮未覆盖。

### 2.4 工具参数回归（#227 同族）

构造：要求模型调用 `write_file`，内容三行，第二行是字面量 `</parameter>`。

| 镜像 | checkpoint | 参数里的 `</parameter>` | 第三行 |
|---|---|---|---|
| 0.19.1 | stock | **完整** | 在 |
| 0.19.1 | abliterated | `</parameter`（**丢 `>`**） | 在 |
| 0.18.18 | abliterated | `</parameter`（**丢 `>`**） | 在 |
| 0.18.18 | stock（C 站） | **完整** | 在 |

⇒ **丢 `>` 是 abliterated 权重的字面复制行为，两个版本一致，与升级无关**；0.19.1 不引入该问题，也不修复它。★ **2026-11-12 补充调研**（[调研稿](research/2026-11-12_abliterated工具参数协议冲突_调研.md)）：根因是 **qwen-xml 协议歧义**（内容里的 `<parameter=` / `</parameter>` 被当控制符）——非 strict 下 stock 3/3 完整、abliterated 5/6 吞整行；**strict 下两臂都截断**（halogen 文档明示「string 参数不能含 `</parameter>` 行」）。可用绕过：base64、`<\/parameter>` 字面量、bash heredoc；`strict` 与零宽字符不可用。

## 3. 未覆盖（如实）

- #221 的 `forced tool_choice` 502 与「文本折进末参数」两形态：我们的构造 case 在 0.18.18 上**不复现**，因此本轮无法反向验证修复。
- #232（reasoning 内结束后伪造 user 下一句）：需 thinking 开 + 多轮构造，未测。
- 0.20.x：按 TRACKER §1.17 判定挂「等 #251」，未做影子。
- 长文件写回的真实增益（0.19.0 的 +30%）：未测。

## 4. 结论与现场

- **0.19.1 通过影子门**：1M / int8 / MTP / abliterated 全部可用，质量 18/19 同历史，吞吐不退化。
- **建议**：三站统一升 `0.19.1`（`0.18.18 → 0.19.1`，跳过 `0.20.x` 待 #251 结论）；升级窗口需逐站停机 ~1 分钟。
- **2026-11-12 执行（B/C 先行）**：镜像 pin 已改为 `0.19.1@sha256:7ab5c3df…`（`HALOGEN_IMAGE` 单一真值）；B 站走统一入口重建、C 站按原参数只换镜像（stock v2 + 1M + `HALOGEN_KV_SLOTS=4`）。两站 `/health` 均 `engine=0.19.1 / context=1048576`，主控 18081/18082 经隧道复核通过，B 站 `claude -p` 返回 OK。
- **A 站（同日窗口后升级）**：首轮只拉镜像、不重启容器；用户给窗口后 `cluster.py load qwen3.8-flash-next-abl-1m-a --backend halogen` 重建，主控 `18083` 复核 `engine=0.19.1 / context=1048576`。三站统一 `0.19.1` 后 `rpc_check --only engine` 转 **PASS**。
- **现场**：三站均 `0.19.1`（A/B = abliterated 1M，C = stock 1M）；C 站旧容器保留为 `halogen-01818-backup`。
- **回滚**：C 站 `docker rm -f halogen && docker rename halogen-01818-backup halogen && docker start halogen`；B 站把 `HALOGEN_IMAGE` 回退到 `d6cb2a7d…` 后 `cluster.py load qwen3.8-flash-next-abl-1m-b`。
