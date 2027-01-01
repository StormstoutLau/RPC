# 设计：O-204 opencode 通道权限面显式化（显式 permissions + readonly agent + 真值/门禁）

---
id: o204-opencode-permissions-DESIGN
type: design
version: 1.2
status: verified
date: 2027-01-01
depends: [o204-opencode-permissions-RESEARCH]
upstream: null
---

> **Feature**: O-204 · opencode 通道权限面显式化（全局显式 `permissions` + `agents.readonly` deny-by-default + wrapper `--agent readonly` + 真值/门禁 + A 站试点）
> **创建日期**: 2027-01-01
> **状态**: verified（Step 4 独立审查 PASS-WITH-ISSUES，24 findings 已处置；v1.2 回写 A 站试点结果：U-1/U-2/U-3/U-7 已实测收口，U-6 暴露 D7-P3-1 既有缺陷 → 另立 O-205，O-204 无回归）
> **Spec 步骤**: Step 3–4
> **基于调研**: [RESEARCH.md](./RESEARCH.md)（v1.1 `verified`）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）

---

## 1. 设计目标

把 O-204 落成「单一真值 + 可机判判据 + wrapper 按卡面 readonly」，补齐 O-188 留下的 opencode 通道权限面缺口：

1. **站上配置显式化**（三站 `~/.config/opencode/opencode.jsonc`，只增两键）：
   - 全局 `permissions`：显式 `*/* allow` + **重声明 base 的 `.env` 三条规则**（`.env` ask / `.env.*` ask / `.env.example` allow）+ `external_directory deny`。
   - `agents.readonly`：`mode: primary`，`permissions` = **`*/* deny` → `read`/`glob`/`grep` 各 `* allow` → `.env` 三条规则**（deny-by-default，覆盖 edit/shell/webfetch/websearch/subagent/skill/question/MCP/`generate_image`/`browser`/`execute`/`external_directory` 及未来新 action）。
2. **wrapper 按卡面选 agent**：`agent-cli.ps1` 增 `$ocAgentArg = if ($readonly) { ' --agent readonly' } else { '' }`，拼到两处 task `opencode run`（首跑 L3326 / 续跑 L3364）；写型卡 `$ocAgentArg=''` ⇒ **源码级命令行零回归**（golden 静态钉死；运行时由 A 站试点写型卡真跑验证）；**权限面仅受控变化**（`external_directory` 默认 allow→deny；`.env` 保持 ask）。
3. **单一真值**：`inventory/agent-runtime.yaml` 的 `opencode` 段增 `permissions`（有序规则）+ `readonly_agent`（`id`/`mode`/`permissions`），更新三站 `sha256`，旧注释加现状注记。
4. **门禁**：`ops/rpc_agent_runtime.py` 增 `_parse_ocperm_facts` + `validate_opencode_permissions`（有序规则严格比对 + 拒 deprecated 键 `permission`/`agent` + `agents` 严格集合）；`ops/rpc_stations.py` 的 `STATION_CMD` 增 `[ocperm]` 段，`stations` 判据调用并计入 note（`/ocpermN`）。
5. **测试**：`tests/test_mcp_truth.py` 增 O-204 正反用例（先验红）；`_fm_golden_test.ps1` O-42 增 `$ocAgentArg` 正反断言（先验红）。
6. **A 站试点 → 三站铺开**：备份 → 写入两键 → 生效方式确认（reload/restart，U-1）→ 有效规则核验（`opencode debug agents --standalone`，U-1/审查 #14）→ 判官 trim 复测（U-6）→ `agent-cli task` 只读正向/负向 + 写型正向 → 非 wrapper 入口抽查（手工 `opencode run`、`cluster.py agent align --check`）→ 通过后铺 B/C。
7. **连带修正**（纪律 10）：`d7-council-probe.md`、`p0-tail-probe.md`、`review-fallback-probe.md` 的 `readonly: true` → `false`（它们要求落盘产物）；`needs-decl-probe.md` / `split-join-*.md` 受 `agent-cli.ps1` L4224-4226「split 只支持 readonly 卡」结构约束，登记遗留（U-4）。
8. **台账/索引**：Step 10 验收后 O-204 行转 ✅ 并写证据；`docs/INDEX.md` 重生成。

**不做**：不改 claude/桥接配置（O-188 已落）· 不引入顶层 `policies` · 不做全局 deny-by-default（方案 B 否决）· 不改 `cluster_secrets.py` 的模型切换逻辑 · 不迁移 ARS 子代理 markdown 的 V1 `permission:` 字段 · 不新增站上脚本 · 不改写 O-188 历史文档（其「无权限层」为当时事实）。

## 2. 设计依据

> **证据入口**：RESEARCH §3.3 的 T1–T10 为可重放实测（ask 自动拒绝、readonly deny-by-default、external_directory、`OPENCODE_CONFIG` 层顺序等）；站上现状见 RESEARCH §3.1。Step 9 前置：三站 `jq empty ~/.config/opencode/opencode.jsonc` 均已实测 `JQ_EMPTY_OK`（2027-01-01，E1）⇒ 探针按严格 JSON 解析成立。

### 2.1 调研结论 → 设计决策

| 调研发现（RESEARCH） | 设计决策 | 引用 |
|---|---|---|
| 三站 `opencode.jsonc` 无 `permissions`/`agents`；引擎默认 `*/* allow`；readonly 与写型在 opencode 通道行为相同 | 三站显式写入全局 `permissions` + `agents.readonly`（方案 A）；只增两键、备份可回滚 | RESEARCH §3.1、§3.4-1/2 |
| 内置 base：`*/* allow` + `.env` 三条；全局 `*/* allow` 会覆盖 base `.env` ask（T2） | 全局 `permissions` 必须**重声明** base 的 `.env` 三条规则（两条 ask + 一条 allow）在 `*/* allow` 之后 | RESEARCH §3.2、§4.1-4、T2 |
| `external_directory` 默认 allow；对 read/edit 生效；build 可经 shell 绕过（T6），readonly 无 shell（T7/T9） | 全局加 `external_directory deny`；如实注记写型通道 shell 旁路（不宣称硬边界）；readonly 的 deny-by-default 覆盖 external_directory | RESEARCH §3.2、§4.1-3、T6/T7/T9、U-5 |
| readonly 需覆盖全部非只读 action（skill/MCP/generate_image/question/browser/未来 action） | `agents.readonly.permissions` 以 `*/* deny` 起步，仅放行 `read`/`glob`/`grep`，再重声明 `.env` 三条 | RESEARCH §5.3 #2/#11、T9 |
| `ask` 非交互自动拒绝且 **rc=0**（shell 实测；其它 action 待站上复测） | 不把 `ask` 用作写型通道策略；口径写明「不得以 rc=0 判成功，须看 accept/产物/证据」；`.env` ask 保持 ask（行为同旧默认） | RESEARCH §3.3 T1、§3.4-6、U-2 |
| 配置层顺序：base → 全局 → `OPENCODE_CONFIG` → agent rules → 内置追加（T8/T10） | 判官 trim profile（`OPENCODE_CONFIG` deny-all）在默认 `build` agent 下仍压过全局；试点复测（U-6）；本批不用 `--agent readonly` + `OPENCODE_CONFIG` 组合 | RESEARCH §3.2、§4.1-5、T8/T10 |
| `opencode run --help` 含 `--agent string` | wrapper 用 `--agent readonly` 按卡面切换（单文件、单真值、官方 `agents.<id>.permissions` 形态） | RESEARCH §3.2、§4.2 |
| `stations` (a) 只比 sha256，无法防三站一起改宽；`[perm]` 只采 claude settings | 增 `[ocperm]` 探针 + `validate_opencode_permissions` 语义判据（有序严格比对 + deprecated 拒 + agents 严格集合）；有效规则 `debug agents` 试点/铺开留档（不进 `stations` 门禁，理由见 §4.3） | RESEARCH §3.4-3/4、§5.3 #14 |
| 历史卡 `readonly: true` 与落盘要求冲突（纪律 10）；split 仅支持 readonly 主卡 | 连带修正 3 张非 split 卡为 `readonly: false`；`needs-decl-probe` / `split-join-*` 登记遗留（U-4） | RESEARCH §3.1、§6.4 U-4 |
| 全局配置影响所有 opencode 入口（Web/手工/serve/插件/MCP/ARS） | 试点做非 wrapper 入口抽查（手工 `opencode run` 冒烟、`cluster.py agent align --check`、`debug agents`）；回滚 = 备份文件 + 旧 sha | RESEARCH §3.1、§4.2、§6.3 |

### 2.2 相关 ADR / 先例

| 先例 | 对本设计的影响 |
|---|---|
| O-188 权限面真值（[o188-permission-truth](../o188-permission-truth/DESIGN.md)） | 同构模式：单一真值（`agent-runtime.yaml`）+ 探针（`[perm]`）+ 纯函数判据（`rpc_agent_runtime.py`）+ 正反单测 + golden 静态钉死；本批沿用其「不假绿 / 不夸大 / 逐站 sha 同步」纪律 |
| ADR-0019（三站统一 agent 接入面与逐站 sha256 真值） | 改三站 `opencode.jsonc` 必须同步 `opencode.sha256.{A,B,C}` |
| ADR-0004（统一管理面） | 不新增站上脚本/服务；只改 `opencode.jsonc` 两键 + 仓库判据/脚本 |
| ADR-0007（证据流与改动验证闭环） | 先验红（单测 + golden 注入）+ 后验绿 + 真跑留档 |
| ADR-0010 三问（新增面评估） | ① 放哪层：既有 `stations` 门禁 + `agent-runtime.yaml` 真值 + `agent-cli.ps1` 实参，不新增工具/依赖；② 激活条件：不适用；③ 未激活副作用：0 |

### 2.3 职责边界

- **职责内**：`inventory/agent-runtime.yaml`（opencode 段真值/注释/sha）· `ops/rpc_agent_runtime.py`（`_parse_ocperm_facts` / `validate_opencode_permissions`）· `ops/rpc_stations.py`（`STATION_CMD` `[ocperm]` + 调用 + note）· `ops/station-bin/agent-cli.ps1`（`$ocAgentArg` + 两处拼接）· `ops/station-bin/_fm_golden_test.ps1`（O-42 O-204 断言）· `tests/test_mcp_truth.py`（O-204 用例）· 三站 `~/.config/opencode/opencode.jsonc`（两键 + 备份）· `spec/d6-agent-standard/dogfood-cards/{d7-council-probe,p0-tail-probe,review-fallback-probe}.md`（`readonly: false`）· `OPEN-ISSUES.md`（O-204 状态/证据）· `docs/INDEX.md`（重生成）。
- **职责外**：claude 通道/桥接（O-188）· 桥接 Bash 边界（O-188 U-4）· ARS 子代理 V1 权限字段迁移 · 写型通道 shell 限制 · 顶层 `policies` · 主控站权限面 · 容器/VM 隔离（D7-P3-1）。

## 3. 架构设计

### 3.1 整体架构（真值 → 采集 → 判据 → wrapper → 证据）

```
inventory/agent-runtime.yaml（opencode 段：sha256 逐站 / permissions 有序规则 / readonly_agent）
        │
        ├── stations (a)  sha256 逐站对账（既有；改站必须同步）
        ├── stations [ocperm] 探针 → _parse_ocperm_facts → validate_opencode_permissions
        │        · permissions 有序严格比对（逐项恰 action/resource/effect 三字符串键）
        │        · agents 严格集合：仅允许 readonly_agent.id；比对 mode + permissions；拒未登记键
        │        · 拒 deprecated 键 permission/agent
        └── 试点/铺开留档：opencode debug agents --standalone（有效规则核验，不进 stations 门禁）
ops/station-bin/agent-cli.ps1  $ocAgentArg = if ($readonly) { ' --agent readonly' } else { '' }
        └── 两处 task opencode run（首跑 L3326 / 续跑 L3364）拼 $ocAgentArg
ops/station-bin/_fm_golden_test.ps1  O-42 增 $ocAgentArg 定义/分支/拼接计数断言
tests/test_mcp_truth.py   O-204 正反用例（解析 + 判据 + 顺序敏感 + deprecated + agents 严格集合）
三站 ~/.config/opencode/opencode.jsonc  全局 permissions + agents.readonly（纯 JSON；备份可回滚）
OPEN-ISSUES.md  O-204（◐ → Step 10 后 ✅）
```

### 3.2 模块划分

| 模块 | 职责 | 输入 | 输出 | 依赖 |
|---|---|---|---|---|
| `inventory/agent-runtime.yaml` | opencode 权限真值/注释/sha | 站上实况（实现时同步） | 真值基线 | `stations` 判据 |
| `ops/rpc_stations.py` `STATION_CMD` | 采 `[ocperm]` 一行 JSON | 站上 `jq` 读 `opencode.jsonc` | `[ocperm]` 段 | ssh |
| `ops/rpc_agent_runtime.py` | `_parse_ocperm_facts` + `validate_opencode_permissions`（纯函数） | `[ocperm]` 文本 + 真值 doc | detail/warn/info/n | 无 IO |
| `ops/rpc_stations.py` `check_stations` | 调用判据、累加 `ocperm_checked`、note 显示 | `live[st]['ocperm']` + `rdoc` | detail/warn/info/note | `rpc_agent_runtime` |
| `ops/station-bin/agent-cli.ps1` | `$ocAgentArg` 生成 + 两处拼接 | `$readonly` | 站上 task 命令（`--agent readonly` 或无） | golden |
| `ops/station-bin/_fm_golden_test.ps1` | O-42 静态正反断言 | `agent-cli.ps1` 文本 | pass/fail 计数 | `agent-cli.ps1` |
| `tests/test_mcp_truth.py` | 判据单测（桩 facts） | 构造 facts dict | 断言 detail/warn/info/n | `rpc_agent_runtime` |
| `~/.config/opencode/opencode.jsonc`（三站） | 运行时权限配置 | 真值基线（实现时写） | 引擎实际策略 | `stations` (a)/[ocperm] |

### 3.3 数据流

1. 真值：`inventory/agent-runtime.yaml` 的 `opencode` 段写入 `permissions`（5 条）与 `readonly_agent`（`id: readonly`、`mode: primary`、`permissions` 7 条），实现时同步三站 `opencode.jsonc` 并回填逐站 `sha256`。
2. 站上探针：`STATION_CMD` 新增 `[ocperm]` 段（`jq -c` 输出一行 JSON：`permissions`/`agents`/`deprecated_permission`/`deprecated_agent`）。
3. 判据：`stations` 解析 `[ocperm]` → `_parse_ocperm_facts` → `validate_opencode_permissions`；通过时 info 一行；失败进 detail（红）；读不到/坏 JSON ⇒ warn（未取证，不冒充通过）。
4. wrapper：`agent-cli.ps1` 按 `$readonly` 生成 `$ocAgentArg`；站上 task body 里 `opencode run -m "$id"$ocAgentArg` 与 `opencode run --continue -m "$id"$ocAgentArg`；写型卡 `$ocAgentArg=''`（零变化），只读卡 `--agent readonly`。
5. 引擎侧有效规则（试点/铺开留档）：`opencode debug agents --standalone` 的 `build`/`readonly` 序列核对（见 §4.3 末）。

### 3.4 控制流（判据伪代码）

```
validate_opencode_permissions(doc, station, facts):
  exp = doc.opencode; exp_rules = exp.permissions; exp_ag = exp.readonly_agent
  if exp_rules 缺失 or exp_ag.id 缺失 or exp_ag.permissions 缺失:
      return warn("inventory/agent-runtime.yaml 未登记 opencode.permissions/readonly_agent —— 判不了 ≠ 通过"), n=0
  if exp_ag.id != "readonly":
      return warn("inventory/agent-runtime.yaml 的 opencode.readonly_agent.id ≠ 'readonly' —— wrapper 硬编码 --agent readonly，真值 id 必须为 readonly"), n=0
  if facts is None:
      return warn(f"{station} 站无法读取 opencode.jsonc 的 permissions/agents —— 权限面未取证"), n=0
  detail = []
  if facts.deprecated_permission or facts.deprecated_agent:
      detail += f"{station} 站 opencode.jsonc 仍含 deprecated 键（permission/agent）—— V2 应使用 permissions/agents"
  if facts.permissions is None:
      detail += f"{station} 站 opencode.jsonc 缺 permissions 键 —— 引擎默认 */* allow，权限面未显式化"
  elif not rules_equal(facts.permissions, exp_rules):
      detail += f"{station} 站 opencode permissions ≠ 基线（{why}）"
  agents = facts.agents
  if not isinstance(agents, dict):
      detail += f"{station} 站 opencode.jsonc 的 agents 不是对象（缺 agents.{aid} 定义 —— readonly 卡需要 --agent {aid}）"
  else:
      extra = sorted(set(agents) - {aid})
      if extra: detail += f"{station} 站 opencode agents 含未登记条目 {extra} —— 新 agent 必须先登记再启用"
      ag = agents.get(aid)
      if not isinstance(ag, dict):
          detail += f"{station} 站 opencode.jsonc 缺 agents.{aid} 定义（readonly 卡需要 --agent {aid}）"
      else:
          extra_k = sorted(set(ag) - {"description","mode","permissions"})
          if extra_k: detail += f"{station} 站 agents.{aid} 含未登记键 {extra_k}"
          if str(ag.get("mode") or "") != str(exp_ag.get("mode") or ""): detail += f"{station} 站 agents.{aid}.mode = … ≠ 基线 primary"
          if not _oc_rules_equal(ag.get("permissions"), exp_ag.permissions): detail += f"{station} 站 agents.{aid}.permissions ≠ 基线（{why}）"
  if not detail:
      info += f"{station} 站 opencode 权限面与基线一致（permissions {n} 条 · agents.{aid} {m} 条）"
  return detail, [], info, 1
```

> `_oc_rules_equal(got, exp)`：两侧先经 `_oc_rules_norm` 规范化；**任一侧为 None（形态非法/缺键）一律返回 False**（并给出原因：`形态非法` / `条数 N≠M` / `首个差异在第 i 项`），不抛异常。`n` 语义：真值与 facts 均可用时 `n=1`（无论通过或 detail）；真值缺失或 facts None ⇒ `n=0`（warn）。

## 4. 接口定义

### 4.1 真值（`inventory/agent-runtime.yaml` 的 `opencode` 段）

```yaml
opencode:
  sha256:
    A: <同步后 64 hex>
    B: <同步后 64 hex>
    C: <同步后 64 hex>
  # ── O-204（2027-01-01）：opencode 通道权限面真值（`opencode.jsonc` 顶层 `permissions` + `agents.readonly`）──
  # 规则形态 = opencode 2.6.7 V2 `{action, resource, effect}`；有序、last matching rule wins；
  #   加载顺序 = 内置 base → 全局 permissions →（OPENCODE_CONFIG）→ agents.<id>.permissions → 内置追加。
  # 全局：显式 `*/* allow` + 重声明 base 的 `.env` 三条（否则 `*/* allow` 覆盖 base 的 `.env` ask）+
  #   `external_directory deny`（⚠ 写型卡可 shell ⇒ 仅工具级边界，非硬边界；O-188 U-4 同族）。
  permissions:
    - { action: "*", resource: "*", effect: allow }
    - { action: read, resource: "*.env", effect: ask }
    - { action: read, resource: "*.env.*", effect: ask }
    - { action: read, resource: "*.env.example", effect: allow }
    - { action: external_directory, resource: "*", effect: deny }
  # readonly 卡专用 agent（wrapper `--agent readonly`）：deny-by-default，仅放行 read/glob/grep；
  #   其余 action（edit/shell/webfetch/websearch/subagent/skill/question/MCP/generate_image/browser/
  #   execute/external_directory/未来新 action）全部落 `*/* deny`。
  readonly_agent:
    id: readonly
    mode: primary
    permissions:
      - { action: "*", resource: "*", effect: deny }
      - { action: read, resource: "*", effect: allow }
      - { action: glob, resource: "*", effect: allow }
      - { action: grep, resource: "*", effect: allow }
      - { action: read, resource: "*.env", effect: ask }
      - { action: read, resource: "*.env.*", effect: ask }
      - { action: read, resource: "*.env.example", effect: allow }
```

> 注：YAML 里的注释只作口径说明；`permissions`/`readonly_agent.permissions` 的**列表顺序**是真值的一部分（有序比对）。

### 4.2 站上 `opencode.jsonc` 目标形态（三站同构，`model` 行保持各站现值）

在现有纯 JSON 顶层新增（实现时按站插入，备份 `~/.config/opencode/opencode.jsonc.bak-pre-o204-20270101`）：

```json
"permissions": [
  { "action": "*", "resource": "*", "effect": "allow" },
  { "action": "read", "resource": "*.env", "effect": "ask" },
  { "action": "read", "resource": "*.env.*", "effect": "ask" },
  { "action": "read", "resource": "*.env.example", "effect": "allow" },
  { "action": "external_directory", "resource": "*", "effect": "deny" }
],
"agents": {
  "readonly": {
    "description": "O-204 read-only agent for agent-cli readonly cards: deny-by-default, allow read/glob/grep only",
    "mode": "primary",
    "permissions": [
      { "action": "*", "resource": "*", "effect": "deny" },
      { "action": "read", "resource": "*", "effect": "allow" },
      { "action": "glob", "resource": "*", "effect": "allow" },
      { "action": "grep", "resource": "*", "effect": "allow" },
      { "action": "read", "resource": "*.env", "effect": "ask" },
      { "action": "read", "resource": "*.env.*", "effect": "ask" },
      { "action": "read", "resource": "*.env.example", "effect": "allow" }
    ]
  }
}
```

- 保持严格 JSON（无注释/尾逗号）：`jq` 探针与 `cluster_secrets.py` 的模型切换（按行替换 `model`）都能保留这两键；**前置已实测**三站 `jq empty` 均 `JQ_EMPTY_OK`（2027-01-01）。
- `agents` 下只允许 `readonly` 一个键（判据严格集合；ARS 子代理在 `~/.config/opencode/agents/*.md` 不在 jsonc `agents` 内）。
- **未来新增 agent 的登记流程**：先改真值（`inventory/agent-runtime.yaml` 的 `opencode` 段）→ 判据/单测/门禁 → 再改站上 `opencode.jsonc`；未登记条目在 `stations` 判据一律 detail（`agents 含未登记条目`）。

### 4.3 `ops/rpc_stations.py` probe `[ocperm]`（字符串片段）

在 `STATION_CMD` 的 `[perm]` 段之后新增：

```text
printf '\n[ocperm]\n'; jq -c '{permissions:(.permissions // null),agents:(.agents // null),deprecated_permission:has("permission"),deprecated_agent:has("agent")}' ~/.config/opencode/opencode.jsonc 2>/dev/null || true;
```

- **失败语义**：`jq` 失败/文件缺失 ⇒ 该段为空 ⇒ `_parse_ocperm_facts("")` 返回 `None` ⇒ warn「未取证」（不冒充通过）。刻意**不用** `[perm]` 的 `|| echo '{}'`（`{}` 是合法 JSON，会被读成「缺 permissions 键」的 detail；这里「读不到」与「读到了但缺键」要分开）。
- `deprecated_permission`/`deprecated_agent` 用 `has("permission")`/`has("agent")`（键存在即 true，含值为 `null` 的情况）；在 Python 源码字符串中写 `has(\"permission\")`（已通过 python ssh 三站实测，输出 `false/false`）。
- **`_parse_ocperm_facts` 取行规则**：遍历非空行，取**最后一行以 `{` 开头**的行做 `json.loads`；非 dict/解析失败 ⇒ `None`（避免 ssh 警告行被误当 JSON；`[ocperm]` 段体只含 jq 输出，取最后一行防前导噪声）。

### 4.4 `ops/rpc_agent_runtime.py`（新增函数，纯函数）

```python
def _parse_ocperm_facts(raw):
    """站上 `[ocperm]` 段 → dict；空/坏 JSON ⇒ None（未取证，不冒充通过）。
    遍历非空行，取**最后一行以 `{` 开头**的行 json.loads；非 dict ⇒ None（避开 ssh 警告行）。"""

def _oc_rules_norm(rules):
    """有序规则集规范化 → [(action, resource, effect), ...]；形态不合法 ⇒ None。
    每项必须为 dict，键集**恰为** {action, resource, effect} 且三值均为 str；列表顺序保留（禁止排序/集合化）。
    None / 非 list / 非 dict 项 / 缺键 / 多键 / 非字符串 ⇒ None。"""

def _oc_rules_equal(got, exp):
    """两侧规范化后逐项（有序）比较；任一侧 None 一律 False；返回 (bool, why)。
    why ∈ {'ok', '形态非法', '条数 N≠M', '首个差异在第 i 项（got=(a,r,e) vs exp=(a,r,e)）'}。"""

def validate_opencode_permissions(doc, station, facts):
    """单站 opencode.jsonc 权限面 ↔ inventory/agent-runtime.yaml 的 opencode 段。
    返回 (detail, warn, info, n)；语义见 DESIGN §3.4。
    严格口径：
      · permissions / agents.<id>.permissions 按**有序**列表逐项比较（顺序是语义的一部分）；
      · agents 键集仅允许 {readonly_agent.id}；agent 对象键集仅允许 {description, mode, permissions}；
      · deprecated 键 permission/agent 出现即 detail；
      · 真值缺失或 facts None ⇒ warn（判不了 ≠ 通过），n=0。
    """
```

- 顺序敏感示例（必须红）：把 `*/* allow` 移到 `.env` ask 之后 ⇒ 列表不等 ⇒ detail；把 readonly 的 `*/* deny` 移到 `read allow` 之后 ⇒ detail。
- `stations` 调用（`rpc_stations.py` 的 (j)/(k)/(l) 块之后）：`ocperm_checked = 0` 初始化；对 `reach` 每站 `of = _parse_ocperm_facts(live[st].get("ocperm"))` → `validate_opencode_permissions(rdoc, st, of)`；note 追加 `/ocperm{ocperm_checked}`。
- **有效规则核验（不进 `stations` 门禁）**：A 站试点与三站铺开时逐站跑 `opencode debug agents --standalone`（或经后台服务）核对：`build` 序列含全局 5 条且末条 `*` 匹配为 allow、`external_directory` 为 deny；`readonly` 序列含 `*/* deny` 后接 read/glob/grep allow 与 `.env` 三条，且无 `OPENCODE_CONFIG` 时最终有效；输出摘录留档 IMPLEMENTATION。**不进 `stations` 门禁的理由**：门禁须离线可测（`tests/test_mcp_truth.py` 纯函数）+ 避免把 `opencode` CLI 执行/2.6.7 内置 base 规则形状耦合进 `stations`（引擎升级会改内置规则）；原始配置有序比对 + (a) sha256 已足以拦漂移。

### 4.5 `ops/station-bin/agent-cli.ps1`（wrapper）

在 `$body = @"` 之前的 PS 作用域（与 `$flockShared`/`$goldenHint` 同段）新增：

```powershell
    # O-204 (2027-01-01): readonly 卡走 opencode 只读 agent（deny-by-default：仅 read/glob/grep）；
    #   写型卡保持空串（opencode 命令行逐字节不变）。agent 定义在站上 opencode.jsonc 的 agents.readonly
    #   （真值 = inventory/agent-runtime.yaml opencode.readonly_agent；门禁 = stations [ocperm]）。
    $ocAgentArg = if ($readonly) { ' --agent readonly' } else { '' }
```

两处 task 调用拼接（其余逐字节不变）：

```bash
timeout -k 10 $timeout opencode run -m "$id"$ocAgentArg < "`$W/out/.prompt.txt`$EV_SUF" > "`$W/out/.agent-output.txt`$EV_SUF" 2>&1
...
    | timeout -k 10 $continueTimeout opencode run --continue -m "$id"$ocAgentArg \
```

- 首跑/续跑都带（`--continue` 续跑同一只读会话；带同一 agent 参数保持一致）。**主控已实测** `opencode run --standalone --agent readonly -m strixfold/dsv41` → `--continue --agent readonly`：首跑 `FIRST_OK`（rc=0 · 15.2s）→ 续跑 `SECOND_OK`（rc=0 · 20.4s），续跑输出仍标 `> readonly · dsv41`（T11）；站上 A 站试点复测（U-7）。
- 判官两处（L6230 站上 egress、L6290 主控 local）**不改**：它们走 `OPENCODE_CONFIG` trim profile（deny-all），不依赖站上 `agents.readonly`。
  **⚠ v1.2 试点发现（U-6，2027-01-01）**：`OPENCODE_CONFIG` 仅在 `--standalone`（或后台服务未运行）时被 `opencode run` 采纳；三站与主控均有 `opencode serve --service` 在跑 ⇒ 判官 trim profile 在服务模式下**本就不生效**（**D7-P3-1/O-190 既有缺陷，非 O-204 引入**；O-204 前后站上/主控 build agent 均为 allow ⇒ **无回归**）。已另立台账 **O-205**（候选修法：判官调用加 `--standalone`，已实测 standalone 下 deny-all 生效且正常调用可用）。O-204 不改判官调用（属 D7-P3-1 射程）。证据：[evidence/2027-01-01_u6_trim_finding.md](./evidence/2027-01-01_u6_trim_finding.md)。
- **边界**：`--agent readonly` 只由 wrapper 对 `readonly: true` 卡注入；手工 `opencode run`（不带 `--agent`）仍走默认 `build` agent（可写可 shell）——**不是全局硬边界**，wrapper 是入口约束（如实注记）。

### 4.6 `_fm_golden_test.ps1` O-42 段新增断言（O-204）

在既有 O-188 opencode 静态断言（L1086-1089）之后新增：

1. `$ocAgentArg` 定义行逐字断言：`    $ocAgentArg = if ($readonly) { ' --agent readonly' } else { '' }`。
2. 定义行可解析（正则抓 readonly/写型两支）：
   - readonly 分支**必须** `-eq '--agent readonly'`；
   - 写型分支**必须** `-eq ''`（不得带 `--agent` 等）。
3. 拼接计数（**排除注释行**，只数实际命令行）：`$allSrc` 中 `-notmatch '^\s*#'` 且含 `\bopencode\s+run\b` 且含 `$ocAgentArg` 的行数 **= 2**；并分别断言首跑行含 `opencode run -m "$id"$ocAgentArg`（1 处）、续跑行含 `opencode run --continue -m "$id"$ocAgentArg`（1 处）。
4. 既有 O-188 断言（`opencode` 行不得带 `--permission-mode`/`--dangerously-skip-permissions`/`--tools`）保持通过（`--agent` 不在该 pattern 内）。
5. 先验红：先加断言（旧 `agent-cli.ps1` 无 `$ocAgentArg`）⇒ 跑 golden 红；再加 wrapper 改动 ⇒ 绿。golden 只证明**源码级**零回归；运行时由 A 站试点写型卡真跑验证。

### 4.7 `tests/test_mcp_truth.py` 新增 O-204 用例（先验红）

`DOC_OC` 构造同 §4.1 真值；用例（编号 V1..V17，共 23 条断言；V17 为 Step 6 回写新增）：

| # | 用例 | 期望 |
|---|---|---|
| V1 | `_parse_ocperm_facts` 合法 JSON | 返回 dict |
| V2 | `_parse_ocperm_facts` 空串/坏 JSON | 返回 None |
| V3 | 正向：permissions + agents.readonly 与真值一致 | 无 detail/warn，n=1，info 含「与基线一致」 |
| V4 | 缺 `permissions` 键（facts permissions=None） | detail 含「缺 permissions 键」 |
| V5 | permissions 顺序被换（`*/* allow` 放到 `.env` ask 之后） | detail 含「≠ 基线」（顺序敏感） |
| V6 | permissions 多一条/少一条 | detail |
| V7 | permissions 规则项缺键/多键/非字符串 | detail（形态非法） |
| V8 | deprecated 键 `permission`/`agent` 存在 | detail 含「deprecated」 |
| V9 | 缺 `agents.readonly` | detail 含「缺 agents.readonly」 |
| V10 | `agents` 多未登记条目（如 `evil`） | detail 含「未登记条目」 |
| V11 | readonly `mode` 漂移（`subagent`）或 `permissions` 漂移（删 `*/* deny` / 顺序变） | detail |
| V12 | readonly agent 对象多未登记键（如 `disabled`/`model`） | detail 含「未登记键」 |
| V13 | 真值缺 `opencode.permissions`/`readonly_agent` 或 facts=None | warn（判不了 ≠ 通过），n=0，无 detail |
| V14 | 形态非法：`permissions` 非 list / 规则项非 dict / 值非字符串；`readonly_agent.permissions` 非 list | detail（不抛异常，`_oc_rules_norm` 返回 None ⇒ 不等） |
| V15 | `agents` 非 dict / `agents.readonly` 非 dict | detail（文案分别为「agents 不是对象」/「缺 agents.readonly 定义」） |
| V16 | YAML 规则列表顺序保真 | 解析后顺序与源一致（不得排序/集合化） |
| V17 | 真值 `readonly_agent.id` ≠ `readonly` | warn（「必须为 readonly」），n=0 |

> **顺序保真**：V3/V5/V11 断言 `yaml`/`json` 解析后的列表顺序被原样使用（不排序、不集合化）；实现读取 `inventory/agent-runtime.yaml` 时不得对规则列表排序。

## 5. 替代方案

- **方案 A（选择）**：全局显式 `permissions` + `agents.readonly`（deny-by-default）+ wrapper `--agent readonly` + 真值/门禁。优点：官方形态、单文件单真值、写型调用零回归、只读 deny-by-default、可离线正反夹测、可回滚。缺点：改三站全局配置影响所有 opencode 入口（试点抽查 + 回滚缓解）；写型通道权限面受控变化（`external_directory` 默认 allow→deny；`.env` 保持 ask）。
- **方案 B（否决）**：全局 `*/* deny` + 白名单 action。缺点：插件自定义 action/MCP/新工具会被默认拒（`ask` 非交互=拒）⇒ 回归面大；需枚举全部 action 才能不误伤。
- **方案 C（否决）**：只登记/文档不改配置。违反 O-204 目标（显式化 + 门禁 + 试点）；readonly 仍名义化。
- **方案 D（否决）**：全局 `shell ask` + 命令白名单。`ask` 非交互=自动拒 ⇒ 写型 task 的 shell 全被拒；为写型 agent 覆盖 allow 会改默认 agent、复杂度高。
- **已考虑但未采用**：① 按任务注入 `OPENCODE_CONFIG` readonly profile（多一份站上配置 + 部署/sha/真值，且 `OPENCODE_CONFIG` 层在全局与 agent rules 之间，与 `agents.<id>.permissions` 重复）；② 复用内置 `plan`/`explore`（`plan` 仍允许 shell/webfetch/websearch 且允许写 `~/.opencode/plan`；`explore` 允许 shell/webfetch/websearch/external ⇒ 都不是只读）；③ 顶层 `policies` 硬 deny（管理面形态，全局硬 deny 会打死写型通道）。

## 6. 数据结构

### 6.1 `inventory/agent-runtime.yaml`（opencode 段改动）

- `sha256.{A,B,C}` 更新为三站新配置完整 sha256（实现时逐站计算回填）。
- 新增 `permissions`（5 条有序规则）与 `readonly_agent`（`id`/`mode`/`permissions` 7 条有序规则）——见 §4.1。
- 注释更新：删「无 permissions 键 ⇒ 默认 * allow ⇒ readonly 无权限层（O-204 另立）」的旧注记，改为「O-204（2027-01-01）：显式 permissions + agents.readonly；写型 shell 旁路 external_directory 仅工具级；详见 specwf/o204-opencode-permissions/DESIGN.md」。

### 6.2 三站 `~/.config/opencode/opencode.jsonc`（改动）

- 备份：`[ -e ~/.config/opencode/opencode.jsonc.bak-pre-o204-20270101 ] || cp -a ~/.config/opencode/opencode.jsonc ~/.config/opencode/opencode.jsonc.bak-pre-o204-20270101`（**已存在则不覆盖**，保留最早原始备份）。
- 前置校验：逐站 `jq empty ~/.config/opencode/opencode.jsonc`（三站已实测 `JQ_EMPTY_OK`）；不通过则先停下（不在非严格 JSON 上写）。
- 写入：用站上 python3 读取 JSON（严格 JSON），在顶层插入 `permissions` 与 `agents` 两键（其余键原样保留，缩进 2 空格），`json.loads` 校验后原子替换（保留权限位），计算新 sha256。
- 生效：先 `opencode reload`；若 `opencode debug agents`（经后台服务）未见 `readonly` 则 `opencode service restart`（U-1，以实测为准）。
- 回滚：`cp -a opencode.jsonc.bak-pre-o204-20270101 opencode.jsonc` + 恢复 `inventory` 旧 sha + `opencode reload/restart`。

### 6.3 狗粮卡连带修正（`readonly: true` → `false`）

| 卡 | 原因 |
|---|---|
| `spec/d6-agent-standard/dogfood-cards/d7-council-probe.md` | accept 要求落盘 `out/council-probe.txt`（纪律 10：要产物必须 `readonly: false`）；D7-P3-2 证据卡复跑需要 |
| `spec/d6-agent-standard/dogfood-cards/p0-tail-probe.md` | accept 要求落盘 `out/p0-tail-ok.txt` |
| `spec/d6-agent-standard/dogfood-cards/review-fallback-probe.md` | accept 要求落盘 `out/fallback-ok.txt` |

遗留（U-4，不改）：`needs-decl-probe.md`（split 卡，`decompose` 仅接受 readonly 主卡 L4224-4226；正文要求片写 `out/shard-written.txt` 与纪律 10 冲突）· `split-join-{probe,distinct,nodecl}.md`（无 accept；正文提到 `out/` 写盘，纯 stdout 亦可完成 `SPLIT_JOIN` 判定）。⚠ 若后续改动 split 逻辑（如允许 `readonly: false` 主卡拆片），**须回查 U-4 范围**（CHECKLIST 登记复查项）。

### 6.4 `OPEN-ISSUES.md` O-204 行

- Step 5–8：保留 ◐，进展文字补「已立项 specwf/o204-opencode-permissions（Step 1–8）」。
- Step 10 验收后：状态转 ✅，格内写证据（三站配置 + 判据 + 测试 + A 站试点真跑读数 + 报告链接）。按 O-153 写入纪律：锚点含 `O-204` 独有串、竖线用全角 `｜`、改后 grep 复验。

## 7. 错误处理

| 错误场景 | 处理方式 | 用户可见信息 |
|---|---|---|
| `[ocperm]` 段缺失/坏 JSON/空 | `_parse_ocperm_facts` 返回 None ⇒ **warn**（不冒充通过），n=0 | `X 站无法读取 opencode.jsonc 的 permissions/agents —— 权限面未取证` |
| 真值缺 `opencode.permissions`/`readonly_agent` | **warn**，n=0 | `inventory/agent-runtime.yaml 未登记 opencode.permissions/readonly_agent —— 判不了 ≠ 通过` |
| 真值 `readonly_agent.id ≠ readonly` | **warn**，n=0 | `inventory/agent-runtime.yaml 的 opencode.readonly_agent.id = … ≠ 'readonly' —— wrapper 硬编码 --agent readonly，真值 id 必须为 readonly` |
| `opencode.jsonc` 缺 `permissions` 键 | **detail**（红） | `X 站 opencode.jsonc 缺 permissions 键 —— 引擎默认 */* allow，权限面未显式化` |
| `permissions` 与真值不等（值/顺序/条数/形态） | **detail**（红），带首个差异索引 | `X 站 opencode permissions ≠ 基线（…）` |
| 出现 deprecated 键 `permission`/`agent` | **detail**（红） | `X 站 opencode.jsonc 仍含 deprecated 键（permission/agent）—— V2 应使用 permissions/agents` |
| `agents` 非对象（缺失或类型错） | **detail**（红） | `X 站 opencode.jsonc 的 agents 不是对象（缺 agents.readonly 定义 —— readonly 卡需要 --agent readonly）` |
| `agents` 缺 `readonly` 键 / `agents.readonly` 非对象 | **detail**（红） | `X 站 opencode.jsonc 缺 agents.readonly 定义（readonly 卡需要 --agent readonly）` |
| `agents` 多未登记条目 | **detail**（红） | `X 站 opencode agents 含未登记条目 [...] —— 新 agent 必须先登记再启用` |
| `agents.readonly.mode` 漂移 | **detail**（红） | `X 站 agents.readonly.mode = … ≠ 基线 primary` |
| `agents.readonly.permissions` 与真值不等 | **detail**（红） | `X 站 agents.readonly.permissions ≠ 基线（…）` |
| `agents.readonly` 含未登记键（`disabled`/`model`/`system` 等） | **detail**（红） | `X 站 agents.readonly 含未登记键 [...]` |
| 改站上 `opencode.jsonc` 未同步 `opencode.sha256` | (a) sha256 对账 **detail**（既有） | `与 inventory 期望不符: …/opencode.jsonc …` |
| readonly 卡试图写盘/shell/外部读 | 引擎拒绝（工具不可用/权限拒绝）；**rc 可能仍 0** | 判成功只看 accept/产物/证据（不得以 rc=0 判成功） |
| 写型卡（`$readonly=false`） | `$ocAgentArg=''`；命令行与旧版逐字节一致 | golden `o204` 写型分支空串断言 |
| readonly 卡 `$ocAgentArg` 不是 `--agent readonly` | golden 红（先验红） | `o204 反例: readonly 分支必须为 --agent readonly` |
| 两处 task `opencode run` 未拼 `$ocAgentArg` | golden 红 | `o204: 两处 task opencode run（首跑/续跑）均拼 $ocAgentArg（命中 N 行）` |
| 判官 trim profile 被全局配置抵消 | A 站试点 U-6 核验（`OPENCODE_CONFIG=denyall` 下 build 有效规则末条 deny） | 试点记录；不通过则不铺开 |

## 8. 不变式（Invariants）

1. **单一真值**：opencode 权限真值只落 `inventory/agent-runtime.yaml` 的 `opencode` 段；`plugins.yaml` 不复制。
2. **有序严格比对**：`permissions` 与 `agents.<id>.permissions` 按列表顺序逐项比较（每项恰 `action`/`resource`/`effect` 三字符串键）；不得集合化。
3. **严格集合**：`opencode.jsonc` 的 `agents` 仅允许 `readonly`；`agents.readonly` 对象键仅允许 `description`/`mode`/`permissions`；出现未登记 agent/键/ deprecated 键一律 detail。
4. **readonly deny-by-default**：`agents.readonly.permissions` 必须以 `*/* deny` 开头，仅放行 `read`/`glob`/`grep`，并重声明 `.env` 三条；不得以「黑名单枚举」替代。
5. **写型 wrapper 命令行零回归；权限面仅受控变化**：`$readonly=false` 时 `$ocAgentArg=''`，两处 `opencode run` 源码级与旧版逐字节一致（golden 钉死；运行时由 A 站试点写型卡真跑验证）；权限面变化仅限 `external_directory`（allow→deny）与显式化的 `.env` ask（行为同旧默认 ask）。
6. **不假绿**：探针失败/缺失 ⇒ warn（n=0），缺键/漂移 ⇒ detail；`ask` 自动拒绝 rc=0 不得当成功（看 accept/产物/证据）。
7. **口径不夸大**：写型通道 `external_directory deny` 仅工具级（shell 可绕过，T6）；**wrapper 只读卡**为 deny-by-default（仅 read/glob/grep），**不是全局硬边界**（手工 `opencode run` 不带 `--agent readonly` 走默认 build agent 仍可写）；「已测路径无旁路」证据范围 = 主控实测（T7/T9），站上 A 试点后补。
8. **改站必同步**：三站 `opencode.jsonc` 任何改动必须同步 `opencode.sha256.{A,B,C}`，否则 `stations` (a) 红。
9. **判官不回归**：判官两处调用（`OPENCODE_CONFIG` trim profile）不改；v1.2 试点确认：服务运行期 `OPENCODE_CONFIG` 不被采纳是 **D7-P3-1 既有缺陷（O-205）**，O-204 前后判官可用工具面均为 build allow ⇒ 无回归；O-204 不声称 trim 在服务模式下生效。

## 9. 幻觉抑制审查（Step 4 Review）

### 9.1 设计基于已验证的调研结论

- [x] 所有设计决策可追溯到 RESEARCH.md（§2.1 映射表；证据入口见 §2 顶部）
- [x] 无未经验证的假设（`--continue --agent readonly` 主控已实测 T11；`.env` 匹配/后台服务生效/项目级配置列试点 U-1..U-3/U-7；判官 trim 列 U-6）
- [x] 无论证驱动的归因扭曲

### 9.2 替代方案审查

- [x] 至少列 2 个替代方案（B/C/D 被否 + 3 条「已考虑但未采用」）

### 9.3 职责边界审查

- [x] 职责边界清晰（§2.3；claude/桥接/policies/ARS/物理隔离明确划出）

### 9.4 独立审查记录与 findings 处置

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族：Qwen vs DeepSeek；输入面隔离 = 仅 DESIGN.md 文本）。
- **结论**：**PASS-WITH-ISSUES**（24 findings：P2×9 / P3×15，均已处置；无 P1）。
- **报告**：[../_review/2027-01-01_o204_step4.md](../_review/2027-01-01_o204_step4.md)（原始输出附件 [../_review/attachments/2027-01-01_o204_step4/review-out.md](../_review/attachments/2027-01-01_o204_step4/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P2 | `[ocperm]` 用 jq 隐含严格 JSON，现站若有注释/尾逗号会落 warn | ✅ §2 证据入口 + §4.2/§6.2：三站 `jq empty` 已实测 `JQ_EMPTY_OK`；实施前置逐站校验，不通过即停 |
| 2 | P2 | `--continue --agent readonly` 假设未测 | ✅ 主控 T11 实测通过（FIRST_OK→SECOND_OK）；站上试点复测列 U-7 |
| 3 | P2 | `_oc_rules_norm` 返回 None 时 `rules_equal` 语义未定义 | ✅ §3.4/§4.4：`_oc_rules_equal` 任一侧 None 一律 False（不抛异常），why 分类；V14 覆盖 |
| 4 | P2 | 「写型零回归」易被读成行为零变化 | ✅ 全文统一「写型 wrapper 命令行零回归；权限面仅受控变化」（§1/§8.5） |
| 5 | P2 | 「只读卡硬边界」夸大（手工 run 不带 agent 可绕过） | ✅ §4.5/§8.7：边界限定为 **wrapper 只读卡**（入口约束），非全局硬边界 |
| 6 | P2 | 关键事实缺 DESIGN 内可复核证据 | ✅ §2 顶部加证据入口（RESEARCH §3.3 T1–T11 + 站上现状）；§10.1 验证项列 last-match/OPENCODE_CONFIG/action 名 |
| 7 | P2 | `.env` 资源模式匹配（根/子目录/隐藏文件）未验证 | ✅ §10.1-3④ + U-7：A 站试点用根 `.env`/子目录 `.env`/`.env.example` 实测 |
| 8 | P2 | `mode: primary` 下 `--agent readonly` 可选且不影响 build 未验证 | ✅ 主控 T9/T10 已见 readonly 出现且 build 序列不变；A 站试点 `debug agents` 复核（§10.1-3①） |
| 9 | P2 | golden 只能静态钉死源码 | ✅ 口径改「源码级零回归」；运行时由 A 站试点写型卡真跑验证（§4.6-5） |
| 10 | P3 | 拼接计数可能把注释/示例行计入 | ✅ §4.6-3：排除注释行 + 首跑/续跑各断言 1 处 |
| 11 | P3 | 错误文案三态不一致 | ✅ §3.4 伪代码 + §7 拆成「agents 非对象 / 缺 readonly / readonly 非对象」三行 |
| 12 | P3 | V1–V13 未覆盖形态非法 | ✅ 增 V14（非 list/非 dict/非字符串）、V15（agents/readonly 非 dict） |
| 13 | P3 | 备份固定名可能覆盖原始备份 | ✅ §6.2：`[ -e bak ] \|\| cp -a`（存在不覆盖） |
| 14 | P3 | `_parse_ocperm_facts` 取首个非空行可能误取 ssh 警告 | ✅ §4.3：取第一行以 `{` 开头者；非 dict/失败 ⇒ None |
| 15 | P3 | note `/ocpermN` 的 N 语义未定义 | ✅ §3.4 注：真值与 facts 均可用时 n=1（无论通过/detail）；warn 时 n=0 |
| 16 | P3 | 未覆盖 opencode 升级导致 action/base 变化风险 | ✅ §10.2 新增版本升级风险行（pin 2.6.7 + 升级重跑 RESEARCH/试点） |
| 17 | P3 | 判官 trim 不受影响写成确定结论 | ✅ §4.5/§8.9：改「预期不受影响（T8）；A 站必测 U-6，不通过不铺开」 |
| 18 | P3 | 「已测路径无旁路」未标证据范围 | ✅ §8.7：标「主控实测（T7/T9），站上 A 试点后补」 |
| 19 | P3 | split 逻辑若变，U-4 范围可能扩大 | ✅ §6.3 加「split 逻辑变更须回查 U-4」（CHECKLIST 登记） |
| 20 | P3 | 未来新增合法 agent 的登记流程未定义 | ✅ §4.2 加登记流程（先真值→判据/测试/门禁→再站上） |
| 21 | P3 | 未要求实现保持 YAML 列表顺序 | ✅ §4.7 注：顺序保真（不排序/集合化）；V3/V5/V11 断言 |
| 22 | P3 | 试点验证未含 readonly 续跑 | ✅ §10.1-3④ + U-7：`agent-cli task` 只读卡续跑（首跑/续跑） |
| 23 | P3 | `!= null` 检测 deprecated 键遇 null 值漏报 | ✅ §4.3 改 `has("permission")`/`has("agent")`（含 null 值；Python 源码 `\"` 转义，已实测） |
| 24 | P3 | 错误表合并文案与伪代码不一致 | ✅ §7 已拆分三行，与 §3.4 逐字对应 |

## 10. 对实施的输入

### 10.1 关键工程约束

1. **先验红（TDD）**：
   - 单测：先在 `tests/test_mcp_truth.py` 写 O-204 用例（V1–V17，共 23 条；V17 为 Step 6 回写新增）⇒ 跑 `py tests/test_mcp_truth.py` 红（旧实现无 `_parse_ocperm_facts`/`validate_opencode_permissions`）⇒ 再实现 `rpc_agent_runtime.py` 两函数 + `rpc_stations.py` 接线 ⇒ 绿。
   - golden：先在 `_fm_golden_test.ps1` 加 O-204 断言 ⇒ 跑 golden 红（旧 `agent-cli.ps1` 无 `$ocAgentArg`）⇒ 再改 `agent-cli.ps1` ⇒ 绿；opencode 静态反例用注入副本验证非恒真（不改仓库原文件）。
2. **站上改动安全**：每站先备份 `opencode.jsonc.bak-pre-o204-20270101`；只增 `permissions`/`agents` 两键（其余键原样）；`json.loads` 校验后原子替换并保留权限位；改完立即计算新 sha256 回填 `inventory/agent-runtime.yaml` 对应站。
3. **试点顺序（A 站先）**：
   - ① 前置 `jq empty` 通过 → 备份（不覆盖）→ 写配置 → 生效（`opencode reload`；必要时 `opencode service restart`）→ `opencode debug agents`（经服务）见 `readonly` 且规则序符合 §4.1/§4.3、默认 `build` 序列不变（U-1）；
   - ② 有效规则核验：`opencode debug agents --standalone` 抓 `build`/`readonly` 规则序列留档；`OPENCODE_CONFIG=<denyall>` 下 build 末条 `*` 为 deny（U-6）；
   - ③ 非 wrapper 入口抽查：手工 `opencode run -m local/main`（或 `strixfold/dsv41`）冒烟、`py ops/cluster.py agent align --station A --check`（若可用）；
   - ④ `agent-cli task` 真跑：只读正向（纯 stdout 只读卡，exit 0/accept 通过，含续跑 `--continue` 路径）；只读负向（试图落盘的只读卡 ⇒ 写被拒/产物缺失）；写型正向（`readonly: false` 落盘卡 ⇒ 成功，验证运行时零回归与受控变化：工作区写/shell/外部路径读）；`.env` 资源匹配实测（根 `.env` / 子目录 `.env` / `.env.example` 的 `read ask` 行为，U-7）；判官 `review -Model main`（或等价）在新配置下仍正常（U-6）；
   - ⑤ 全绿后铺 B/C（同流程，配置同构、`model` 行保持各站现值）。
4. **不改清单**：claude `settings.json`、桥接 `config.toml`、`cluster_secrets.py`、`plugins.yaml` 数据、判官调用代码、ARS 子代理 markdown。
5. **验证组合**：`py ops/rpc_check.py --only stations,ledger-status,doclinks,md-tables,doc-frontmatter,doc-index,doc-status` + `py ops/rpc_check.py --quick` + `_fm_golden_test.ps1` + `py tests/run_py_tests.py`。
6. **连带修正与台账**：3 张狗粮卡 `readonly: false`；Step 10 O-204 转 ✅；`docs/INDEX.md` 重生成；提交按 hunk 拆分（工作区有其它会话未提交改动，勿卷入）。

### 10.2 风险与缓解

| 风险 | 缓解 |
|---|---|
| 写坏站上 `opencode.jsonc` / 影响 Web 切模型 | 备份 + 只增两键 + JSON 校验 + 原子替换；改后 `stations` (a)/[ocperm] + `cluster.py agent align --check` 抽查 |
| 后台服务缓存旧配置 | 试点先确认 `opencode reload` / `opencode service restart`（U-1），以 `debug agents` 见 `readonly` 为准 |
| 全局配置影响非 wrapper 入口（Web/手工/serve/插件/MCP/ARS） | 试点做非 wrapper 抽查（§10.1-3③）；出问题按备份回滚 + 恢复旧 sha |
| readonly 历史卡违例暴露 | 本批修正 3 张非 split 卡；其余登记 U-4（遗留） |
| 判官 trim profile 被全局 `permissions` 抵消 | 主控 T8 已证 `OPENCODE_CONFIG` 在全局之后；A 站复测 U-6；不通过不铺开 |
| `ask` 自动拒绝 rc=0 假绿 | 口径/测试明确「看 accept/产物/证据，不看 rc」 |
| 门禁与引擎版本耦合 | `stations` 只做原始配置有序比对；有效规则 `debug agents` 仅试点/铺开留档，不进门禁 |
| opencode 升级（action 名/内置 base/规则形态变化） | 版本 pin：`inventory/plugins.yaml` `cli.opencode: 2.6.7` + `stations` (h) `plugin-probe` 对账；升级前重跑 RESEARCH §3.3 的关键实测（ask / readonly / 规则序）并更新真值/判据；升级按 G14 七项 SOP（先单站试点） |

## 11. 未决项登记（四元块）

> **v1.2 试点回写（2027-01-01，A 站先行 → B/C 铺开）**：
> - **U-1 已收口**：三站 `opencode reload` 即生效（`Configuration reloaded`），`opencode debug agents`（经服务）见 `readonly`，无需 `service restart`。
> - **U-2 已收口**：A 站实测 shell/`.env` read `ask` 非交互自动拒绝（根与子目录 `.env` 均拒）；`.env.example` 放行；`--agent readonly` 读可/写拒。
> - **U-3 已收口**：三站工作区无项目级 `opencode.json(c)`（0 命中）。
> - **U-4 已执行**：3 张非 split 卡改 `readonly: false`；`needs-decl-probe`/`split-join-*` 登记遗留。
> - **U-5 已注记**：真值注释/DESIGN/台账一致（写型 shell 旁路仅工具级；wrapper 只读卡 deny-by-default，非全局硬边界）。
> - **U-6 已复核（结果=暴露既有缺陷）**：服务运行期 `OPENCODE_CONFIG` 被 `opencode run` 忽略 ⇒ 判官 trim profile 在服务模式下不生效（D7-P3-1 既有缺陷；O-204 无回归）→ 另立 **O-205**；standalone 下实测生效。证据 [evidence/2027-01-01_u6_trim_finding.md](./evidence/2027-01-01_u6_trim_finding.md)。
> - **U-7 已收口**：A 站 `--continue --agent readonly` 成功（FIRST_A_OK → SECOND_A_OK，仍标 readonly）；`.env` 根/子目录/`.env.example` 匹配符合预期。

- **U-1 站上配置生效方式（reload vs service restart）**
  - **判据**：A 站改 `opencode.jsonc` 后，`opencode debug agents`（经后台服务）能看到 `readonly` 且规则生效；或明确 `opencode reload` / `opencode service restart` 步骤并留档
  - **触发条件**：A 站试点配置落盘后
  - **当前倾向**：先 `opencode reload`，不行再 `opencode service restart`；以实读为准
  - **证据等级**：E4（未实测）
- **U-2 站上 `opencode run` 非交互 `ask`（shell / `.env read`）与 `--agent readonly` 行为**
  - **判据**：A 站实测 shell ask 自动拒绝、`.env read ask` 行为如实记录；`--agent readonly` 写被拒、纯读/纯 stdout 正常
  - **触发条件**：A 站试点
  - **当前倾向**：预期与主控 T1–T11 一致（同一 2.6.7 二进制）；若 `.env` ask 不同则按实测定口径
  - **证据等级**：E1（主控 shell ask）+ E4（站上/其它 action）
- **U-3 站上工作区是否有项目级 `opencode.json(c)`**
  - **判据**：A/B/C 站 `agent-workspaces/*` 下无 `opencode.json` / `.opencode/opencode.json`（或如实登记）
  - **触发条件**：A 站试点
  - **当前倾向**：无；若发现则登记并评估 `OPENCODE_CONFIG_PROJECT_DISABLE`
  - **证据等级**：E4
- **U-4 历史狗粮卡 `readonly: true` 与落盘冲突的处置范围**
  - **判据**：本批修正 3 张非 split 卡（§6.3）；其余登记遗留并写进 CHECKLIST
  - **触发条件**：Step 5 实施
  - **当前倾向**：按 §6.3 执行；`needs-decl-probe` / `split-join-*` 遗留
  - **证据等级**：E1（读卡/读码 + L4224-4226）
- **U-5 写型通道 shell 旁路 `external_directory` 的口径**
  - **判据**：真值注释 / DESIGN / 台账三处一致写明「写型卡可 shell ⇒ external_directory deny 仅工具级，非硬边界；**wrapper 只读卡**为 deny-by-default（入口约束，非全局硬边界：手工 `opencode run` 不带 `--agent readonly` 仍走可写 build agent）」
  - **触发条件**：Step 5 实施
  - **当前倾向**：如实注记，不追加 shell 限制
  - **证据等级**：E1（T6/T7/T9）
- **U-6 站上判官 trim profile 与 `OPENCODE_CONFIG` 层顺序复测**
  - **判据**：A 站 `OPENCODE_CONFIG=<denyall>` 下 `opencode debug agents --standalone` 的 `build` 有效规则末条 `*` 为 deny；真实判官调用（`review -Model main` 或等价）仍返回合契约 JSON
  - **触发条件**：A 站试点
  - **当前倾向**：主控 T8 已证；站上以实测为准
  - **证据等级**：E1（主控）+ E4（站上）
- **U-7 站上 `--continue --agent readonly` 与 `.env` 资源模式匹配**
  - **判据**：A 站实测只读卡续跑（`--continue --agent readonly`）成功且仍标 `readonly`；根 `.env` / 子目录 `.env` / `.env.example` 的 `read ask` 行为如实记录（预期两条 ask 自动拒绝、`.env.example` allow）
  - **触发条件**：A 站试点
  - **当前倾向**：主控 T11 已证 `--continue --agent readonly` 可用（FIRST_OK→SECOND_OK）；`.env` 匹配语义按官方「`*` 含 `/`」预期覆盖根与子目录，站上实测为准
  - **证据等级**：E1（主控 T11）+ E4（站上）

---

**Review 签字**: A 站 halogen `qwen3.8-flash-next`（独立基座）· 2027-01-01 · **PASS-WITH-ISSUES**（24 findings 已处置）· 报告见 [../_review/2027-01-01_o204_step4.md](../_review/2027-01-01_o204_step4.md)
