# O-204 试点发现（U-6）：后台服务运行期 `OPENCODE_CONFIG` 被忽略 ⇒ 判官 trim profile 既有缺陷

> 证据分级：E1（本会话主控 + A 站实测）
> 定性：**D7-P3-1/O-190 既有缺陷，非 O-204 引入**；O-204 站上全局 `permissions` 改动前后均为 build agent allow ⇒ **无回归**；另立台账 **O-205** 跟踪。

## 1. 实测读数

### 1.1 A 站（`opencode v2.6.7`，后台 `opencode serve --service` 在跑）

| 调用 | `OPENCODE_CONFIG=/tmp/o204_denyall.json` | 结果 |
|---|---|---|
| `opencode debug agents`（经服务） | 是（`export`） | build 规则**不含** deny-all（服务按启动时加载的站上 `opencode.jsonc`） |
| `opencode debug agents --standalone` | 是 | build 规则**含** deny-all（全局之后、内置追加之前）⇒ 生效 |
| `opencode run -m local/main`（无 `--standalone`，经服务） | 是 | 模型实际执行 `$ echo DENY_TEST_OK` ⇒ **trim 未生效** |
| `opencode run --standalone -m local/main` | 是 | 模型输出原始 `<tool_call>` 文本、未执行 shell ⇒ trim 生效 |
| `opencode run --standalone -m local/main` | 否 | `STANDALONE_OK`（正常） |

### 1.2 主控（Windows，`opencode v2.6.7`，后台服务进程存在）

| 调用 | `OPENCODE_CONFIG=denyall.json` | 结果 |
|---|---|---|
| `opencode run -m strixfold/dsv41`（无 `--standalone`） | 是 | stderr 出现 `$ echo DENY_TEST_OK` / `DENY_TEST_OK`（工具实际执行）→ 随后 120s 超时（模型继续尝试）⇒ **trim 未生效** |
| `opencode run --standalone -m strixfold/dsv41`（shell 提示） | 是 | 120s 超时且无输出（模型在无工具下未产出文本；不据此判 trim 失败） |

> 补充：T1–T11 主控实测均带 `--standalone` ⇒ 结论只适用于 `--standalone` 路径。

## 2. 影响与结论

- `Invoke-Judge` 的 egress（站上 `opencode run -m <judge>`，L6230）与 local（主控 `& $exe run -m $m`，L6290）都**未带 `--standalone`**，依赖 `OPENCODE_CONFIG` 注入 trim profile（`permissions` deny-all）。
- 在后台服务运行期（三站与主控均有 `opencode serve --service`），该注入**不被服务采纳** ⇒ 判官调用实际使用默认 `build` agent（工具可用）。**O-204 之前**站上/主控默认即 `*/* allow`（无 `permissions` 键），**之后**为显式 `*/* allow` + `.env` ask + `external_directory deny` ⇒ 判官可用工具面**无实质变化（无回归）**，但 trim 的「判官无工具」保证在服务模式下**从未成立**。
- 现实影响面：egress 判官（`ultra`/`free-1m`，`station=B`）与 local 判官（`main`）在服务运行期可能带工具循环；D7-P3-2 R1 的 `main` 判官在 80s 正常返回 JSON（未触发工具循环，但 `trimmed=true` 仅代表传了 profile，不代表服务采纳）。
- **处置**：不在 O-204 内改判官调用（属 D7-P3-1/O-190 射程，需独立验证）；登记 **O-205**（◐）：候选修法 = 判官 `opencode run` 加 `--standalone`（已实测 standalone 下 trim 生效且正常调用可用），或判官调用前 `opencode reload`/独立配置目录；修法须回归 D7-P3-2 判官真跑（main/flash-next）与 `_fm_golden_test.ps1` 判官断言。
