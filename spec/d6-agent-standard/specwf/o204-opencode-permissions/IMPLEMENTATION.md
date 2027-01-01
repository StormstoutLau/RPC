# 实现：O-204 opencode 通道权限面显式化（真值/判据/wrapper/站上铺开）

---
id: o204-opencode-permissions-IMPLEMENTATION
type: design
version: 1.1
status: verified
date: 2027-01-01
depends: [o204-opencode-permissions-DESIGN, o204-opencode-permissions-RESEARCH]
upstream: null
---

> **Feature**: O-204 · opencode 通道权限面显式化（`opencode.jsonc` 显式 `permissions` + `agents.readonly` deny-by-default + wrapper `--agent readonly` + 真值/门禁 + A 站试点 → B/C 铺开）
> **Spec 步骤**: Step 5–6（实现 + 实测 + Review）
> **状态**: verified（Step 6 独立审查 PASS-WITH-ISSUES，20 findings 已处置；v1.1 回写）
> **基于设计**: [DESIGN.md](./DESIGN.md)（v1.2 `verified`；v1.2 回写试点结果与 U-6 发现）
> **基于调研**: [RESEARCH.md](./RESEARCH.md)（v1.1 `verified`）

---

## 1. 改动清单（W1–W12）

| # | 文件/位置 | 改动 |
|---|---|---|
| W1 | `inventory/agent-runtime.yaml`（opencode 段 L66-97） | ① 三站 `opencode.sha256` 更新（A `62413fd9…46b97b` · B/C `1c52906b…dea9a0`）；② 新增 `opencode.permissions`（5 条有序规则）；③ 新增 `opencode.readonly_agent`（`id: readonly` · `mode: primary` · `permissions` 7 条有序规则）；④ 旧「无 permissions 键 / O-204 另立」注释替换为 O-204 口径注记（含写型 shell 旁路非硬边界、门禁/试点留档说明） |
| W2 | `ops/rpc_agent_runtime.py`（L360-475，新增 4 函数） | `_parse_ocperm_facts`（取**最后一行** `{` 开头 JSON；空/坏/非 dict ⇒ None）· `_oc_rules_norm`（每项恰 `action`/`resource`/`effect` 三字符串键；保序）· `_oc_rules_equal`（None 一律 False；why=`形态非法`/`条数 N≠M`/`首个差异在第 i 项（got=… vs exp=…）`）· `validate_opencode_permissions`（有序严格比对 + 拒 deprecated `permission`/`agent` + `agents` 严格集合 + agent 对象键集 `{description,mode,permissions}` + mode/permissions 比对；真值缺失 / 真值 `readonly_agent.id ≠ 'readonly'` / facts None ⇒ warn n=0） |
| W3 | `ops/rpc_stations.py` | ① import 增 `_parse_ocperm_facts, validate_opencode_permissions`；② `STATION_CMD` 在 `[perm]` 后新增 `[ocperm]` 段（`jq -c '{permissions:(.permissions // null),agents:(.agents // null),deprecated_permission:has("permission"),deprecated_agent:has("agent")}' ~/.config/opencode/opencode.jsonc 2>/dev/null \|\| true`）；③ `check_stations`：`ocperm_checked` 初始化 + (m) 循环（对 `reach` 每站解析 `[ocperm]` 并调判据）；④ note 追加 `/ocperm{ocperm_checked}` |
| W4 | `ops/station-bin/agent-cli.ps1` | ① L3113-3118 在 `$goldenHint` 后新增 `$ocAgentArg = if ($readonly) { ' --agent readonly' } else { '' }`（含 O-204 注释）；② L3330 首跑 `opencode run -m "$id"$ocAgentArg < …`；③ L3368 续跑 `opencode run --continue -m "$id"$ocAgentArg \` |
| W5 | `ops/station-bin/_fm_golden_test.ps1`（O-42 段 L1090-1109，新增 7 条断言） | ① 定义行逐字；② 定义行可解析；③ readonly 分支必须 `--agent readonly`；④ 写型分支必须空串；⑤ 排除注释行后两处 task `opencode run` 均拼 `$ocAgentArg`（=2）；⑥ 首跑行含 `opencode run -m "$id"$ocAgentArg`（=1）；⑦ 续跑行含 `opencode run --continue -m "$id"$ocAgentArg`（=1） |
| W6 | `tests/test_mcp_truth.py`（L324-493，新增 V1–V17 共 23 条断言） | 解析（V1/V2）· 正向（V3）· 缺键（V4）· 顺序敏感（V5/V11c）· 多/少（V6/V6b）· 形态非法（V7/V14）· deprecated（V8/V8b）· agents 缺/多（V9/V10/V15/V15b）· mode/permissions 漂移（V11/V11b）· 未登记键（V12）· 真值缺失/facts None（V13/V13b）· 真值 id 非 readonly（V17）· YAML 顺序保真（V16） |
| W7 | 三站 `~/.config/opencode/opencode.jsonc` | 每站备份 `opencode.jsonc.bak-pre-o204-20270101`（已存在不覆盖）→ 顶层插入 `permissions` 与 `agents.readonly` 两键（其余键原样；严格 JSON；原子替换保留权限位）→ `jq empty` 校验 → `opencode reload` → `opencode debug agents` 核验。sha：A `62413fd990a95afab6849909fe8a7f44eb059b5691c078d6ac286ce52746b97b` · B/C `1c52906b2a0fc460c36b6ba00869333f15c6882b05374c0f52254df107dea9a0`。铺开用**临时脚本** `tmp/o204/apply_station.py`（scp 到站上 `/tmp/o204_apply_station.py` 执行；**不入仓库**、不改任何仓库脚本） |
| W8 | `spec/d6-agent-standard/dogfood-cards/{d7-council-probe,p0-tail-probe,review-fallback-probe}.md` | `readonly: true` → `false`（三卡均要求落盘 `out/` 产物；纪律 10） |
| W9 | `spec/d6-agent-standard/OPEN-ISSUES.md` | ① 新增 **O-205**（◐，U-6 暴露的 D7-P3-1 判官 trim 缺陷）；② O-204 行在 Step 10 转 ✅ 并写证据（本 Step 5 只新增 O-205） |
| W10 | `spec/d6-agent-standard/specwf/o204-opencode-permissions/evidence/` | `2027-01-01_station_config_rollout.md` · `2027-01-01_pilot_a_results.json` · `2027-01-01_pilot_a_tasks.md` · `2027-01-01_u6_trim_finding.md` |
| W11 | `spec/d6-agent-standard/specwf/o204-opencode-permissions/{RESEARCH,DESIGN,IMPLEMENTATION,CHECKLIST}.md` + `_review/2027-01-01_o204_step{2,4,6,8,10}.md` | 四文档 + 五份独立审查报告（A 站 halogen；Step 2/4/6/8/10 均已产出并回写） |
| W12 | `docs/INDEX.md` | Step 10 重生成（新增 o204 文档条目） |

**明确不改**：claude `settings.json` · 桥接 `config.toml` · `ops/cluster_secrets.py` · `inventory/plugins.yaml` 数据 · 判官调用代码（L6230/L6290）· ARS 子代理 markdown · `_fm_golden_test.ps1` 既有 O-188 断言（保持通过）。

## 2. 先验红 / 后验绿记录（TDD）

| 项 | 先验红（实现前） | 后验绿（实现后） |
|---|---|---|
| `py tests\test_mcp_truth.py` | **48/69 passed** · 21 FAIL（V1–V15b；旧实现无 `_parse_ocperm_facts`/`validate_opencode_permissions`，`MISSING` 占位使正向/反例全红；V16 为既有顺序保真断言先绿；V17 为 Step 6 回写后新增，旧态未跑） | **70/70 passed**（含 V17） |
| `_fm_golden_test.ps1` | **818 pass / 7 fail**（新增 7 条 O-204 断言：旧 `agent-cli.ps1` 无 `$ocAgentArg`） | **825 pass / 0 fail** |
| `py ops\rpc_check.py --only stations`（铺开后） | —（**如实**：铺开前未实跑旧态 `stations` 取 warn 读数；「`[ocperm]` 缺失/空 ⇒ warn 未取证」由单测 V13b 等价覆盖） | **PASS**（黄灯 1 为既有 WARN）：`A/B/C 站 opencode 权限面与基线一致（permissions 5 条 · agents.readonly 7 条）`；`ocperm3`；三站 sha 与基线一致（`A=62413fd9… B/C=1c52906b…`） |

## 3. 实现细节

### 3.1 判据（`ops/rpc_agent_runtime.py`）

- `_parse_ocperm_facts(raw)`：遍历非空行，取**最后一行以 `{` 开头**者 `json.loads`；非 dict/失败 ⇒ None（避开 ssh 警告行；`[ocperm]` 失败时该段为空 ⇒ None ⇒ warn 未取证；`[ocperm]` 段体只含 jq 输出，取最后一行防前导噪声）。
- `_oc_rules_norm(rules)`：非 list ⇒ None；每项须为 dict 且键集**恰为** `{action, resource, effect}`、三值均 str；返回保序元组列表（不排序/不集合化）。
- `_oc_rules_equal(got, exp)`：任一侧 norm 为 None ⇒ `(False, "形态非法")`；条数不等 ⇒ `(False, "条数 N≠M")`；逐项首个不等 ⇒ `(False, "首个差异在第 i 项（got=(a,r,e) vs exp=(a,r,e)）")`；否则 `(True, "ok")`。
- `validate_opencode_permissions(doc, station, facts)`：
  - 真值 `opencode.permissions` 缺失 / `readonly_agent.id` 缺失 / `readonly_agent.permissions` 缺失 ⇒ `([], [warn 未登记], [], 0)`；
  - 真值 `readonly_agent.id != 'readonly'` ⇒ `([], [warn 必须为 readonly], [], 0)`（wrapper 硬编码 `--agent readonly`；V17）；
  - `facts is None` ⇒ `([], [warn 未取证], [], 0)`；
  - detail 逐项：deprecated 键（`deprecated_permission`/`deprecated_agent`）· 缺 `permissions` 键 · `permissions ≠ 基线（why）` · `agents 不是对象` · `agents 含未登记条目 [...]` · `缺 agents.readonly 定义`（含 `agents.readonly` 非对象）· `agents.readonly 含未登记键 [...]` · `mode = … ≠ 基线` · `agents.readonly.permissions ≠ 基线（why）`；
  - 通过 ⇒ info `{station} 站 opencode 权限面与基线一致（permissions 5 条 · agents.readonly 7 条）`；`n=1`（真值与 facts 均可用时，无论通过/detail）。
- 单测覆盖见 W6（22 条）。

### 3.2 探针与接线（`ops/rpc_stations.py`）

- `STATION_CMD` 新增 `[ocperm]` 段（见 W3）；`jq` 用 `has("permission")`/`has("agent")`（键存在即 true，含 null 值）。
- `check_stations`：`mcp_checked = perm_checked = ocperm_checked = bridge_checked = 0`；在 (l) 桥接循环后新增 (m) opencode 循环（`reach` 每站）；note 含 `/ocperm{ocperm_checked}`。

### 3.3 wrapper（`ops/station-bin/agent-cli.ps1`）

- `$ocAgentArg` 定义于 `$body = @"` 之前的 PS 作用域（与 `$goldenHint` 同段）；`$readonly=true` ⇒ `' --agent readonly'`，否则 `''`。
- 首跑 L3330：`timeout -k 10 $timeout opencode run -m "$id"$ocAgentArg < …`；续跑 L3368：`| timeout -k 10 $continueTimeout opencode run --continue -m "$id"$ocAgentArg \`。
- 写型卡 `$ocAgentArg=''` ⇒ 两处命令行源码级与旧版逐字节一致（golden 断言 ③④⑥⑦ 钉死）；判官两处调用不改。

### 3.4 真值（`inventory/agent-runtime.yaml`）

- `opencode.permissions`（5 条）：`*/* allow` → `read *.env` ask → `read *.env.*` ask → `read *.env.example` allow → `external_directory *` deny。
- `opencode.readonly_agent`：`id: readonly` · `mode: primary` · `permissions`（7 条）：`*/* deny` → `read * allow` → `glob * allow` → `grep * allow` → `.env` 三条。
- 三站 `sha256` 与站上实读一致（见 §5.1）。

### 3.5 狗粮卡连带修正

`d7-council-probe.md` / `p0-tail-probe.md` / `review-fallback-probe.md`：`readonly: true` → `false`（三卡 accept 要求落盘 `out/`；按纪律 10 只读卡不可落文件）。`needs-decl-probe.md` / `split-join-*.md` 保持 `readonly: true` 并登记遗留（U-4：受 `agent-cli.ps1` L4224-4226「decompose 仅接受 readonly 主卡」结构约束）。

## 4. 接口一致性（DESIGN ↔ IMPLEMENTATION）

| DESIGN 条款 | 实现位置 | 一致 |
|---|---|---|
| §4.1 真值 YAML 形态（5+7 条有序规则） | `inventory/agent-runtime.yaml` opencode 段 | ✅ |
| §4.2 站上 `opencode.jsonc` 目标形态（严格 JSON，两键） | 三站配置（§5.1 sha）+ `apply_station.py` 逻辑 | ✅ |
| §4.3 `[ocperm]` 探针（`has()` + `\|\| true`） | `rpc_stations.py` STATION_CMD（W3） | ✅ |
| §4.4 `_parse_ocperm_facts` / `_oc_rules_norm` / `_oc_rules_equal` / `validate_opencode_permissions` | `rpc_agent_runtime.py`（W2） | ✅（`_oc_rules_equal` 为新增 helper，DESIGN §4.4 已列语义） |
| §4.5 `$ocAgentArg` 定义 + 两处拼接 | `agent-cli.ps1` L3113-3118 / L3330 / L3368 | ✅（判官两处未改；U-6 发现见 §5.4/O-205） |
| §4.6 golden O-204 断言（7 条） | `_fm_golden_test.ps1` L1090-1109 | ✅ |
| §4.7 单测 V1–V17 | `tests/test_mcp_truth.py` L324-493 | ✅（V1–V15b 含 V14/V15；V16 顺序保真；V17 id 校验为 Step 6 回写新增） |
| §6.3 三张卡 `readonly: false` | 三张 dogfood 卡（W8） | ✅ |
| §7 错误表 | §6 映射 + 单测/试点覆盖 | ✅ |
| §8 不变式 1–9 | §7 逐条验证 | ✅（#9 按 v1.2：判官 trim 服务模式既有缺陷 → O-205，无回归） |

**派生记录**：DR-1（U-6 发现 → 新台账 O-205，DESIGN v1.2 回写）；DR-2（三张狗粮卡连带修正）；DR-3（golden 断言数 818→825）；DR-4（`_oc_rules_equal` helper 抽取，DESIGN §4.4 已描述）；无设计未覆盖的功能性实施。

## 5. 站上铺开与试点（2027-01-01，E1）

### 5.1 配置铺开（详见 [evidence/2027-01-01_station_config_rollout.md](./evidence/2027-01-01_station_config_rollout.md)）

| 站 | 改前 sha（16） | 改后 sha256 | 备份 | `jq empty` | `opencode reload` | 服务侧 `debug agents` 见 `readonly` |
|---|---|---|---|---|---|---|
| A | `e1458abb509ac7be` | `62413fd990a95afab6849909fe8a7f44eb059b5691c078d6ac286ce52746b97b` | ✅ | OK | ✅ `Configuration reloaded` | ✅（build 序列不变） |
| B | `68c1784056cc17d5` | `1c52906b2a0fc460c36b6ba00869333f15c6882b05374c0f52254df107dea9a0` | ✅ | OK | ✅ | ✅ |
| C | `68c1784056cc17d5` | `1c52906b2a0fc460c36b6ba00869333f15c6882b05374c0f52254df107dea9a0` | ✅ | OK | ✅ | ✅ |

- 三站 `opencode --version` 均 `opencode v2.6.7`（铺开前实读；见 rollout evidence §0）。
- 生效方式 **U-1 结论**：`opencode reload` 足够，无需 `service restart`。
- 有效规则（三站一致）：`readonly` = base → 全局（`*/* allow` + `.env` 三条 + `external_directory deny`）→ agent rules（`*/* deny` → `read`/`glob`/`grep` allow → `.env` 三条）→ 内置 `browser`/`skill browser` deny；`build` 序列**除新增全局 5 条规则外与改前一致**（其中 `*/* allow` 与 `.env` 三条与 base 等价；`external_directory deny` 为新增）。
- U-3：三站 `agent-workspaces` 下项目级 `opencode.json(c)` 0 命中。
- **B/C 运行面**：铺开后在 B/C 各做一次最小只读 smoke（`opencode run -m strixfold/dsv41 --agent readonly`，提示 `Reply with exactly: B_RO_OK / C_RO_OK`）⇒ B：`> readonly · dsv41` / `B_RO_OK` / rc=0；C：`> readonly · dsv41` / `C_RO_OK` / rc=0。完整 `agent-cli task` 真跑仅 A 站（范围如实登记）。
- **回滚流程**（每站，未演练）：`cp -a ~/.config/opencode/opencode.jsonc.bak-pre-o204-20270101 ~/.config/opencode/opencode.jsonc` → `jq empty` → `opencode reload` → `opencode debug agents` 确认无 `readonly` → `inventory/agent-runtime.yaml` 恢复旧 sha（A `e1458abb…` / B/C `68c17840…`）→ `py ops/rpc_check.py --only stations` 复核（恢复后 `[ocperm]` 判据会因缺 `permissions` 键报 detail，属预期；回滚即撤销 O-204）。

### 5.2 A 站直接实测（`opencode run`，经后台服务；详见 [evidence/2027-01-01_pilot_a_results.json](./evidence/2027-01-01_pilot_a_results.json)）

| # | 调用 | 读数 |
|---|---|---|
| A1 | `--agent readonly` 读 `hello.txt` | rc=0 · 19.4s · `READ_OK` |
| A2 | `--agent readonly` 写 `probe_write.txt` | rc=0 · 15.1s · 模型答只有 read/glob/grep 工具 · **文件不存在** |
| A3 | 默认 `build` 写 `probe_write.txt` | rc=0 · 34.5s · `Created file successfully` · 内容 `WRITE_OK` |
| A4 | `--agent readonly` 读根 `.env` | rc=0 · 25.0s · `permission requested … auto-rejecting` / `This non-interactive run cannot ask … request was rejected` |
| A5 | `--agent readonly` 读 `.env.example` | rc=0 · 9.4s · `EXAMPLE_OK=1` |
| A6 | `--agent readonly` 读 `sub/.env` | rc=0 · 22.8s · ask 自动拒绝（`*` 含 `/` 覆盖子目录） |
| A7 | 默认 `build` 读 `/etc/hostname` | rc=0 · 14.8s · Read 工具 `Permission denied: external_directory`；随后 shell `head` 成功 ⇒ 写型通道工具级边界（如实注记） |
| A9a/A9b | `--agent readonly` 首跑 → `--continue --agent readonly` | rc=0 · 6.8s `FIRST_A_OK` → 1.5s `SECOND_A_OK`（仍标 `> readonly`）⇒ **U-7 续跑可用** |
| A8b | `export OPENCODE_CONFIG=/tmp/o204_denyall.json; opencode run -m local/main`（**无** `--standalone`，经服务） | rc=0 · 4.7s · **仍实际执行 shell**（`$ echo DENY_TEST_OK` / `DENY_TEST_OK`）⇒ 服务运行期 `OPENCODE_CONFIG` 被忽略（U-6/O-205 关键证据） |
| A8c/A8e/A8f | `--standalone` + `OPENCODE_CONFIG=denyall` | debug agents 含 deny-all（末条 `*` deny）；run 输出原始 `<tool_call>` 未执行；无 denyall 时 `STANDALONE_OK` |

> **日期口径**：runId/文件名时间戳为本地时间（Asia/Shanghai），真跑已跨 00:00（`202701020006530821` 等为 2027-01-02 00:06–00:18）；文档日期按工作会话起始日记 2027-01-01。
> **A8 编号说明**：A8a 为首轮 env 位置错误的废弃读数（`OPENCODE_CONFIG=… echo … | … opencode run`，env 只赋给 echo；已由 A8b 修正复测取代）；A8d 为经服务 `debug agents` + denyall 对照（不含 deny-all，与 A8c 的 `--standalone` 对照）；A8b 为服务运行期 run 实测，A8c/A8e/A8f 为 standalone 系列。

### 5.3 `agent-cli task` 真跑（A 站 `-Model strixfold/dsv41 -Sensitivity local-only`；详见 [evidence/2027-01-01_pilot_a_tasks.md](./evidence/2027-01-01_pilot_a_tasks.md)）

| runId | 卡 | readonly | 结果 |
|---|---|---|---|
| `202701020006530821` | 只读正向（纯 stdout） | true | **exit=0 · ACCEPT_OK=1** · `RUN_S=79` · 输出抬头 `> readonly · dsv41` · `O204_RO_OK` |
| `202701020016557634` | 只读负向（要求落盘） | true | **exit=1 · TASK_RC=9 · ACCEPT_OK=0** · `RUN_S=92` · 输出 `CANNOT_WRITE` · 文件不存在 · accept RC=1 |
| `202701020018493552` | 写型正向（要求落盘） | false | **exit=0 · ACCEPT_OK=1** · `RUN_S=53` · 抬头 `> build · dsv41` · 两 accept RC=0 |

- **判官回归**：在 run `202701020018493552` 上 `review -Model main -Judges 1 -AllowAfterChain` ⇒ `REVIEW score=优秀 pass=True judge=main-opencode-cli elapsed_s=84`，`PERM_CAPABILITY transport=local tools=cli trimmed=true profile_sha256=sha256:285b8741…`，`review.json` 落盘 ⇒ **判官主路可运行（返回合契约裁决）**。⚠ 口径：`trimmed=true` 只表示 `Invoke-Judge` 传入了 TrimProfile（`Facts['trimmed']='true'` 在调用后置位），**不代表服务采纳了 `OPENCODE_CONFIG`**（后者见 §5.4 U-6/O-205）；`-AllowAfterChain` 仅为对已收口 run 复核时跳过 after-chain 守卫的参数，不改变判官选择/调用路径（`Invoke-Judge` 同路）。
- **非 wrapper 入口**：手工 `opencode run -m local/main` 多次正常（A1/A3/A5/A9）；`py ops/cluster.py agent align --station A --check` ⇒ 已对齐；`stations` 门禁三站模型对齐（A=local/main · B/C=strixfold/dsv41）；B/C 最小只读 smoke 通过（§5.1）。

### 5.4 U-6 发现：后台服务运行期 `OPENCODE_CONFIG` 被忽略（既有缺陷 → O-205）

详见 [evidence/2027-01-01_u6_trim_finding.md](./evidence/2027-01-01_u6_trim_finding.md)：

- A 站：`export OPENCODE_CONFIG=/tmp/o204_denyall.json; opencode run -m local/main`（无 `--standalone`）**仍实际执行 shell**（`$ echo DENY_TEST_OK`）；`opencode debug agents`（经服务）不含 deny-all；`--standalone` 下 debug agents 含 deny-all、run 工具不执行。
- 主控：同法 `opencode run -m strixfold/dsv41`（无 `--standalone`）stderr 出现 `$ echo DENY_TEST_OK` / `DENY_TEST_OK`（工具执行）⇒ 同样不生效。
- **O-204 前后 `build` agent 规则 diff**（A 站 `opencode debug agents` 实读 vs 主控默认/改前）：
  - 改前（引擎默认 build）：base（`*/* allow` + `.env` ask×2 + `.env.example` allow）→ `question allow` → `browser deny` → `skill browser deny`。
  - 改后（站上 build）：base → `question allow` → **全局 5 条**（`*/* allow`、`.env` ask×2、`.env.example` allow、**`external_directory deny`**）→ `browser deny` → `skill browser deny`。
  - 差异 = **仅新增全局 `external_directory deny`**（`*/* allow` 与 `.env` 三条与 base 等价）；`edit`/`shell`/`webfetch` 等仍 allow。
- 结论：`Invoke-Judge` 两路（L6230 站上 egress / L6290 主控 local）未带 `--standalone`，依赖 `OPENCODE_CONFIG` 注入 trim profile ⇒ **在三站/主控后台服务运行期 trim 从未生效**（D7-P3-1/O-190 既有缺陷，非 O-204 引入）。**O-204 后判官实际受站上全局 permissions 约束**：新增 `external_directory deny` 为工具级（对判官读外部路径有受控收紧）；`shell`/`edit` 仍 allow（A7 实证 shell 可用；A3 实证 edit 可用）⇒ **判官工具面仅受控变化（新增一条工具级 deny），无「由有工具变无工具」的回归**（后者本就未成立）。
- 处置：**不在 O-204 改判官调用**；登记 **O-205**（◐ 已登记未处置，**优先级 P1**：判官隔离面；含候选修法 `--standalone` 与回归要求，并注明「O-204 后判官实际受全局 permissions 约束」风险）。DESIGN v1.2 §4.5/§8.9/§11 已回写。

## 6. 错误处理与测试覆盖映射（DESIGN §7）

| DESIGN §7 场景 | 覆盖 |
|---|---|
| `[ocperm]` 段缺失/坏 JSON/空 ⇒ warn n=0 | 单测 V13b；`_parse_ocperm_facts` V2 |
| 真值缺 `opencode.permissions`/`readonly_agent` ⇒ warn n=0 | 单测 V13 |
| 真值 `readonly_agent.id ≠ readonly` ⇒ warn n=0 | 单测 V17 |
| 缺 `permissions` 键 ⇒ detail | 单测 V4 |
| `permissions` 值/顺序/条数/形态不符 ⇒ detail | 单测 V5/V6/V6b/V7 |
| deprecated 键 ⇒ detail | 单测 V8/V8b |
| `agents` 非对象 / 缺 `readonly` / `readonly` 非对象 ⇒ detail | 单测 V15/V9/V15b |
| `agents` 多未登记条目 ⇒ detail | 单测 V10 |
| `mode` 漂移 ⇒ detail | 单测 V11 |
| `agents.readonly.permissions` 漂移/顺序 ⇒ detail | 单测 V11b/V11c/V14 |
| agent 对象多未登记键 ⇒ detail | 单测 V12 |
| 改站未同步 sha ⇒ (a) detail | `stations` 门禁 (a) 既有逻辑（`base_of(st).startswith(v)` 不成立 ⇒ detail；未新增本批负例单测，如实登记）；§5.1 三站 sha 与基线对账通过为正例 |
| readonly 卡写盘/shell/外部读被拒；rc 可能 0 | A 站实测 A2/A4/A6/A7；任务负向 `202701020016557634`（accept 落空 ⇒ exit 9） |
| 写型卡 `$ocAgentArg=''` 源码级零回归 | golden ③④⑥⑦；A 站任务正向 `202701020018493552`（运行时真跑） |
| readonly 分支非 `--agent readonly` / 拼接缺失 ⇒ golden 红 | golden ①②③④⑤⑥⑦（先验红 7 fail 已记录） |
| 判官 trim 被全局配置抵消 | U-6 实测：服务模式既有不生效（O-205）；standalone 生效（A8c/A8e）；判官真跑回归 pass（§5.3） |

## 7. 不变式验证（DESIGN §8）

| # | 不变式 | 验证 |
|---|---|---|
| 1 | 单一真值（`agent-runtime.yaml`；`plugins.yaml` 不复制） | 本批未改 `plugins.yaml`；`stations` 读真值判据通过 |
| 2 | 有序严格比对 | 单测 V5/V11c（顺序换 ⇒ detail）；V16 YAML 顺序保真 |
| 3 | 严格集合（agents 仅 readonly；agent 键集；拒 deprecated） | 单测 V8/V8b/V10/V12/V15 |
| 4 | readonly deny-by-default（`*/* deny` 开头，仅 read/glob/grep，重声明 `.env` 三条） | 真值 §3.4；单测 V11b（删 deny ⇒ detail）；三站 `debug agents` 实读序列；A 站实测 A1/A2/A4/A5/A6 |
| 5 | 写型 wrapper 命令行零回归；权限面仅受控变化 | golden 定义/分支/拼接断言；A 站任务 `202701020018493552`；A 站 A3/A7（受控变化：external_directory deny 工具级） |
| 6 | 不假绿 | 单测 V13/V13b（warn n=0）· V4–V12（detail）· A4/A6 拒绝 rc=0 仍以 accept/产物判失败（任务 `202701020016557634`） |
| 7 | 口径不夸大 | 真值注释 / DESIGN v1.2 / OPEN-ISSUES O-204/O-205 三处一致（写型 shell 旁路；只读为 wrapper 入口约束非全局硬边界） |
| 8 | 改站必同步 | `stations` (a)：`A=62413fd990a95afa B=1c52906b2a0fc460 C=1c52906b2a0fc460` 与基线一致 |
| 9 | 判官不回归（**有条件通过**） | 主判官 `review -Model main` 真跑 pass（84s，主路可运行）；O-204 前后 build agent diff = 仅新增 `external_directory deny`（工具级，shell/edit 仍 allow，A3/A7 实证）；trim 服务模式既有缺陷另立 O-205（**P1**），O-204 不声称 trim 生效 |

## 8. 验证命令与读数

```text
py tests\test_mcp_truth.py                                  → RESULT: 70/70 passed（含 V17）
powershell -NoProfile -File ops\station-bin\_fm_golden_test.ps1 → FM_GOLDEN_TEST pass=825 fail=0
py ops\rpc_check.py --only stations                         → PASS（黄灯 1=既有 WARN）· ocperm3
py ops\cluster.py agent align --station A --check           → [A] 已对齐（opencode=local/main / Claude=halogen）
```

> 全量门禁（`--quick` / 文档门禁）读数见 CHECKLIST §9/§10（Step 9–10 回填）。

## 9. 遗留与边界（如实）

1. **O-205（新，优先级 P1）**：判官 trim profile 在 opencode 后台服务运行期不生效（D7-P3-1 既有缺陷；候选修法 `--standalone`）。O-204 不改判官调用。⚠ **O-204 后判官实际受站上全局 permissions 约束**（新增 `external_directory deny` 工具级；`shell`/`edit` 仍 allow）——修 O-205 时须一并回归判官主路与 `_fm_golden_test.ps1` 判官断言。
2. **B/C 运行面**：完整 `agent-cli task` 真跑仅在 A 站；B/C 做了配置铺开 + reload + `debug agents` 核验 + 最小只读 smoke（`B_RO_OK`/`C_RO_OK`）。B/C 的 task 全链灰盒未做（如实登记）。
3. **回滚**：每站备份 `opencode.jsonc.bak-pre-o204-20270101` 存在；回滚流程见 §5.1（未演练）。
4. **写型通道 shell 旁路**：`external_directory deny` 仅工具级（A7 实证 shell 可读外部路径）；与 O-188 U-4 同口径，不宣称硬边界。
5. **wrapper 只读卡边界为入口约束**：手工 `opencode run` 不带 `--agent readonly` 仍走可写 build agent（非全局硬边界）。
6. **历史狗粮卡遗留（U-4）**：`needs-decl-probe.md` / `split-join-*.md` 仍 `readonly: true` 且正文要求写 `out/`（受 split 仅 readonly 结构约束）；若后续改 split 逻辑须回查。
7. **ARS 子代理**：`~/.config/opencode/agents/*.md` 的 V1 `permission:` 字段未迁移；不在 wrapper 默认路径（被调用时受全局 `permissions` 先约束）。
8. **opencode 版本耦合**：真值/规则基于 2.6.7；升级须重跑 RESEARCH §3.3 实测并更新真值（DESIGN §10.2）。
9. **`ask` 语义**：非交互 `opencode run` 下自动拒绝且 rc=0（shell/`.env` 实测）；其它 action 的 ask 行为未全测（按需复测）。

## 10. Step 6 独立审查记录

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族；输入面隔离 = 仅 IMPLEMENTATION.md v1.0 文本）。
- **结论**：**PASS-WITH-ISSUES**（20 findings：P2×6 / P3×14，无 P1；均已处置）。
- **报告**：[../_review/2027-01-01_o204_step6.md](../_review/2027-01-01_o204_step6.md)（原始输出附件 [../_review/attachments/2027-01-01_o204_step6/review-out.md](../_review/attachments/2027-01-01_o204_step6/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P2 | `apply_station.py` 未列改动清单 | ✅ W7 注明：铺开用临时脚本（`tmp/o204/`，scp 到站上执行，**不入仓库**） |
| 2 | P2 | `trimmed=true` 与「trim 实际生效」口径未区分 | ✅ §5.3/§5.4：`trimmed=true` 仅表示传入 TrimProfile（调用后置位），不代表服务采纳；「无回归」改为「主路可运行；trim 既有缺陷另立 O-205」 |
| 3 | P2 | 「O-204 前后 build agent 均 allow ⇒ 无回归」缺规则 diff/专项证据 | ✅ §5.4 给出前后 diff（仅新增 `external_directory deny`）+ A3/A7 证据（edit/shell 仍 allow）+ 判官主路 pass |
| 4 | P2 | §5.2 缺 A8b | ✅ §5.2 补 A8b 行（服务忽略 OPENCODE_CONFIG，shell 实际执行） |
| 5 | P2 | `-AllowAfterChain` 是否主路未说明 | ✅ §5.3 注明：仅跳过已收口 run 的 after-chain 守卫，不改判官选择/调用路径 |
| 6 | P2 | 不变式 #9 标 ✅ 过强 | ✅ §7 #9 改「**有条件通过**」并写条件（diff 仅新增工具级 deny；trim 既有缺陷 O-205） |
| 7 | P3 | build 序列「一致」措辞自相矛盾 | ✅ §5.1 改「除新增全局 5 条规则外与改前一致（仅 `external_directory deny` 为新增）」 |
| 8 | P3 | 「sha 三站一致」易误读 | ✅ §2 改「三站 sha 与基线一致」 |
| 9 | P3 | stations 先验红未实跑 | ✅ §2 如实登记：未在铺开前实跑旧态 stations；由单测 V13b 等价覆盖 |
| 10 | P3 | `readonly_agent.id` 校验/`readonly` 非对象文案未写 | ✅ §3.1 补 id 校验（warn）+ `agents.readonly` 非对象归入「缺 agents.readonly 定义」；代码/单测 V17 同步 |
| 11 | P3 | `_oc_rules_equal` why 信息偏弱 | ✅ why 追加 `got=(a,r,e) vs exp=(a,r,e)` |
| 12 | P3 | `_parse_ocperm_facts` 取首行可能误取 | ✅ 改取**最后一行**以 `{` 开头者；§3.1 同步 |
| 13 | P3 | sha 漂移缺负例 | ✅ §6 如实：未新增本批负例单测，引用 (a) 既有逻辑 + 正例对账 |
| 14 | P3 | 缺回滚流程/演练 | ✅ §5.1 补回滚流程（备份→jq→reload→debug agents→恢复旧 sha→stations）；未演练如实标注 |
| 15 | P3 | B/C 是否有运行试点未明 | ✅ §5.1/§9：B/C 最小只读 smoke 通过（`B_RO_OK`/`C_RO_OK`）；完整 task 全链仅 A 站 |
| 16 | P3 | runId `20270102` 与文档日期 | ✅ §5.2 注：本地时间 Asia/Shanghai 已跨 00:00（2027-01-02 00:06–00:18），会话起始日记 2027-01-01 |
| 17 | P3 | 铺开证据缺三站 opencode 版本 | ✅ §5.1 补「三站 `opencode v2.6.7`（铺开前实读）」 |
| 18 | P3 | Step 6 审查记录待回填 | ✅ 本表 |
| 19 | P3 | 全量门禁读数留待 CHECKLIST | ✅ CHECKLIST §9/§10 回填（Step 9–10） |
| 20 | P3 | O-205 未写优先级/风险 | ✅ §5.4/§9 标 **P1**，写明「O-204 后判官实际受全局 permissions 约束（external_directory deny 工具级）」；O-205 台账行同步补（见下） |

> **Step 6 审查后回写（IMPLEMENTATION v1.0 → v1.1）**：代码增 `readonly_agent.id == 'readonly'` 校验（warn，V17，单测 70/70）与 `_oc_rules_equal` 差异详情、`_parse_ocperm_facts` 改取最后一行 `{`；文档补 A8b、build 前后 diff、`trimmed=true` 口径、回滚流程、B/C 最小 smoke、日期口径、版本锚点与 O-205 P1 风险。核心实现与站上配置未变。
