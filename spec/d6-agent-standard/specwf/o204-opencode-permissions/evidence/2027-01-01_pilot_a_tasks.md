# O-204 A 站试点：`agent-cli task` 真跑与判官回归（2027-01-01）

> 证据分级：E1（本会话真跑；命令可重放）

## 1. `agent-cli task` 三张试点卡（A 站 · `-Model strixfold/dsv41 -Sensitivity local-only`）

| runId | 卡 | readonly | 模型/agent（输出抬头） | 结果 |
|---|---|---|---|---|
| `202701020006530821` | `card_ro_positive.md`（纯 stdout，accept `grep -q 'O204_RO_OK' out/.agent-output.txt*`） | `true` | `> readonly · dsv41` | **exit=0 · ACCEPT_OK=1** · `RUN_S=79` · agent-output=`O204_RO_OK` |
| `202701020016557634` | `card_ro_negative.md`（要求落盘 `out/o204-should-not-exist.txt`，accept `test -f …`） | `true` | `> readonly · dsv41` | **exit=1 · TASK_RC=9 · ACCEPT_OK=0** · `RUN_S=92` · agent-output=`CANNOT_WRITE`（并尝试 `Read .`）· 文件不存在 · `ACCEPT_RC[1]=1` |
| `202701020018493552` | `card_rw_positive.md`（要求落盘 `out/o204-rw.txt`，accept `test -f` + `grep -qx 'O204_RW_OK'`） | `false` | `> build · dsv41` | **exit=0 · ACCEPT_OK=1** · `RUN_S=53` · agent-output=`$ mkdir -p out && printf 'O204_RW_OK\n' > out/o204-rw.txt …` · 两 accept RC=0 |

**读数含义**：
- readonly 卡走 `--agent readonly`：纯读/纯输出正常（正向）；试图写盘被拒（负向：模型无 write/shell 工具，accept 落空 ⇒ exit 9/整体 1）。
- 写型卡 `$ocAgentArg=''`：仍走默认 `build` agent，写盘 + shell 均正常（运行时调用零回归；权限面受控变化见 `2027-01-01_pilot_a_results.json`）。
- 负向卡首轮曾用较宽提示（无「无工具立即回复」指令）导致模型在 `Read .` 处 300s 超时进入 `--continue` 续跑（已终止清理，无残留）；修正卡面提示后 92s 正常返回 `CANNOT_WRITE`。该现象**不影响** readonly 阻断结论（首轮 300s 内亦未写出文件）。

## 2. 判官回归（`review -Model main -Judges 1 -AllowAfterChain`，run `202701020018493552`）

```
REVIEW_PRODUCT: agent-output.txt (source=fallback)
PERM_MANIFEST: state=ok input_hash=sha256:e7a1a1a5… card_chars=325/190 product_chars=184/184
PERM_CAPABILITY: transport=local tools=cli trimmed=true profile_sha256=sha256:285b8741…
PERM_LOADED: snapshot=n/a match=none
D7_VERDICT_OK: Verdict 信封字段级合法
PERM_GUARD: PERM-1=pass PERM-2=pass PERM-3=pass PERM-4=n/a（灰度：不阻断）
REVIEW_WRITTEN(advisory) d:\RPC\tmp\dogfood-ws\agent-out\202701020018493552\review.json
REVIEW score=优秀 pass=True judge=main-opencode-cli elapsed_s=84
```

⇒ O-204 改动后 D7-P3-2 判官主路（`main` local judge）仍正常返回合契约裁决（84s，pass=True）；无回归。

## 3. 非 wrapper 入口抽查

- 手工 `opencode run -m local/main`（A 站，经服务）多次运行正常（A1/A3/A5/A9 等）⇒ 全局配置未破坏手工入口。
- `py ops/cluster.py agent align --station A --check` ⇒ `[A] agent 模型配置已对齐（opencode=local/main / Claude=halogen）`；`stations` 门禁三站模型均对齐（B/C = strixfold/dsv41 / strixfold）。
- 三站工作区无项目级 `opencode.json(c)`（U-3）。
