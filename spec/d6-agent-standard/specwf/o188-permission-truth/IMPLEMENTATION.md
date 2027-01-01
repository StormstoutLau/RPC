# 实施：O-188 权限面真值（分通道口径落地）

---
id: o188-permission-truth-IMPLEMENTATION
type: implementation
version: 1.3
status: verified
date: 2027-01-01
depends: [o188-permission-truth-DESIGN, o188-permission-truth-RESEARCH]
upstream: null
---

> **Feature**: O-188 · 权限面真值 —— 分通道口径落地（真值注记 / 判据扩展 / wrapper 显式权限模式）
> **创建日期**: 2027-01-01
> **状态**: verified（已验证）
> **Spec 步骤**: Step 5–6
> **基于设计**: [DESIGN.md](./DESIGN.md)（v1.1 `verified`）
> **基于调研**: [RESEARCH.md](./RESEARCH.md)（v1.1 `verified`）
> **规范**: [SPEC-WORKFLOW-POINTER.md](../../SPEC-WORKFLOW-POINTER.md)（`F:\Spec_Workflow` 指针）
> **⚠ 行号口径**: 文内行号 = 2027-01-01 基线（E1，本会话实读）；实施时**以函数名/代码锚为准**，行号漂移不算偏离。

---

## 1. 实施概述

按 DESIGN v1.1 的**方案 A**，把已确认的四通道权限口径落成「单一真值 + 可机判判据」，共 5 组改动（不动桥接 config、不动三站 opencode.jsonc、不改 `bridge` 真值字段）：

1. **判据（`ops/rpc_stations.py`）**：probe `[bcfg]` 增 `state=`（`systemctl is-active rpc-bridge`）；`_parse_bridge_facts` 收 `"state"`；`validate_settings_permissions` 的 info 显示实际 `defaultMode`；`validate_bridge_truth` 增四态分支（`failed` / `inactive·deactivating·activating` / 未知 `None` / `active`）+ active 且有 claude 子进程时 argv 三旗标（`--allowedTools` / `--permission-mode` / `--disallowedTools`）核对，新增两个纯函数 `_argv_tools` 与 `_dis_covers` / `_dis_matches`。
2. **wrapper（`ops/station-bin/agent-cli.ps1` L4868）**：`$pmArg` 的 readonly 分支由空串改为显式 `' --permission-mode default'`（U-5 裁决）。
3. **夹具（`ops/station-bin/_fm_golden_test.ps1` O-42 段）**：定义行断言更新 + 正反分支断言 + opencode 分支无权限实参静态断言（基线已满足）。
4. **单测（`tests/test_mcp_truth.py`）**：扩桩 facts 直调，覆盖四态、argv 三旗标缺/多/覆盖/形态不支持、`defaultMode` 显式值、未知键。
5. **真值与站上**：三站 `~/.claude/settings.json` 备份后只加 `permissions.defaultMode = "default"`，重算三站 sha256 写回 `inventory/agent-runtime.yaml`（`defaultMode: "default"` + 三站 `settings_sha256` + 注释）；`inventory/plugins.yaml` 只加交叉引用注释；`OPEN-ISSUES.md` 在 Step 10 回写。

实施顺序严格按 **TDD 先验红 → 后验绿**（DESIGN §10.1-2）：先改夹具/单测跑出红，再改实现跑出绿；最后才动三站 settings 并同步真值。**前置取证 U-1**（桥接真实 claude 子进程 argv 形态）在改 (l) 之前执行（见 §10 Step 0）。

## 2. 工程细节

### 2.1 技术栈

| 组件 | 技术 | 版本 | 验证状态 |
|------|------|------|---------|
| 判据/单测 | Python（仅 stdlib：`re` / `json` / `sys`） | 3.12.10（E1：2027-01-01 `py --version`） | ✅ 本会话实测 |
| 真值读取 | PyYAML（既有，`_agent_runtime_doc` / `check_doc_status` 已用） | 既有环境 | ✅ 既有依赖，无新增 |
| wrapper / golden | Windows PowerShell 5.1 | 5.1（既有夹具头注「PS5.1 UTF-8 纪律」） | ✅ 既有夹具同环境 |
| 站上探针 | POSIX sh + `systemctl` / `jq` / `ps` | 三站既有（probe 已用同套命令） | ✅ 既有命令，仅增 `systemctl is-active` |
| 新增第三方依赖 | 无 | — | ✅ N/A |

### 2.2 依赖版本验证

- **无新增三方依赖**（DESIGN §2.2 ADR-0010 三问：不新增工具/依赖）⇒ PyPI/npm 查询 N/A。
- **stdlib API 下限检查**（SPEC Step 6）：新增代码只用 `re.compile/search/finditer`、`str.startswith/split/lstrip/strip`、`sorted/set/any`、`json.loads` —— 均为 Python 3.0+ 既有 API，运行环境实测 3.12.10；**不引入** `str.removeprefix` 之外的新语法（且本批不用它）。
- PowerShell 侧只用 `.Contains()`、`-match`、`[regex]::Match/Matches`、`Where-Object` —— PS 5.1 既有。
- **类型注解口径（Step 6 F2 回写）**：实施代码沿用 `rpc_stations.py` 既有风格**不写类型注解**；文档签名里的 `dict | None` / `list[str]` 只是**说明性记法**，不是源码语法。兼容下限按保守声明见 §5.1（3.10+；实际实现语法 3.8+ 可用但未测，不作承诺）。

### 2.3 文件结构与改动面

```
d:\RPC\
├── ops/
│   ├── rpc_stations.py                     # 改：probe [bcfg] / (k)/(l) 接线 + 重导出；运行面判据块外迁（DR-5）
│   ├── rpc_agent_runtime.py                # 新建（DR-5）：_parse_* / validate_* / _argv_tools / _dis_*（原 rpc_stations 340 行整块外迁）
│   └── station-bin/
│       ├── agent-cli.ps1                   # 改：L4864-4868 注释 + $pmArg
│       └── _fm_golden_test.ps1             # 改：L1066-1072 O-42 段
├── tests/
│   ├── test_mcp_truth.py                   # 改：夹具加 state= + 新增 ~22 条断言
│   └── test_rpc_check_modules.py           # 改（DR-5）：MODULES 增 rpc_agent_runtime.py（同样受 ≤3000 行/边界约束）
├── inventory/
│   ├── agent-runtime.yaml                  # 改：defaultMode / 三站 settings_sha256 / 注释
│   ├── ops.yaml                            # 改（DR-5）：entry_modules 登记 ops/rpc_agent_runtime.py
│   └── plugins.yaml                        # 改：仅顶部注释加交叉引用一行（不复制真值）
└── spec/d6-agent-standard/
    ├── OPEN-ISSUES.md                      # 改：O-188 进展（Step 5-10）
    └── specwf/o188-permission-truth/       # 本批四文档
站上（B/A/C 三站）：~/.claude/settings.json  # 备份后只加 permissions.defaultMode="default"
```

**不改清单**（DESIGN §10.1-4）：`~/.cc-connect/config.toml`、三站 `~/.config/opencode/opencode.jsonc`、`bridge` 真值字段、`plugins.yaml` 数据/键、`agent-cli.ps1` 的 4 处 `+ $pmArg` 拼接、其它任何 `opencode run` 调用。

## 3. 模块实施

### 3.1 probe `[bcfg]`（`ops/rpc_stations.py` L883-888）

- **职责**：采集桥接 unit 运行态（`state=`），与既有 `unit/conf/白名单` 同行输出。
- **接口**：`STATION_CMD` 内字符串片段（见 §4.1）。
- **实施要点**：
  - 只在 `unit=present` 分支内追加：`ST=$(systemctl is-active rpc-bridge 2>/dev/null || true); echo "state=$ST";`（unit 不存在时不输出 `state=` ⇒ `facts["state"] is None`）。
  - `systemctl is-active` 非 active 时退出码非 0 ⇒ 必须 `|| true`，否则在 `set -e` 语义下会截断后续 `conf=` 采集（本仓探针是拼接字符串，无 `set -e`，但 `|| true` 保稳）。
  - 输出值域 = systemd 词表：`active` / `inactive` / `failed` / `activating` / `deactivating` / `unknown`（及空串）。
- **低效操作排除**：与既有 `[bcfg]` 同一次 ssh 往返内完成，无新增往返（`systemctl is-active` 本地一次调用，ms 级）。

### 3.2 `_parse_bridge_facts`（L1160-1194）

- **职责**：`[bcfg]`/`[bproc]` → dict；白名单键增 `"state"`。
- **接口签名**：`_parse_bridge_facts(cfg_raw: str, proc_raw: str) -> dict | None`（签名不变）。
- **实施要点**：
  - `facts` 初值增 `"state": None`；显式 `if s.startswith("state="):` 分支 ⇒ `facts["state"] = s.split("=", 1)[1].strip() or None`（空值归一为 `None`＝未知，不冒充 inactive）。
  - 其余键（`unit/conf/allowed_tools/disallowed_tools/permission_mode/reset_on_idle_mins/work_dir/mode`）逻辑不变。
- **低效操作排除**：单遍行扫描，O(n) 不变。

### 3.3 (k) `validate_settings_permissions`（L1234-1271）

- **职责**：`settings.json.permissions` 语义对账；本批只改 info 文案。
- **接口签名**：`validate_settings_permissions(doc, station, facts) -> (detail, warn, info, n)`（不变）。
- **实施要点**：
  - `allow`/`deny`/`defaultMode` 比对逻辑与「未知键 ⇒ detail」**保持不变**（DESIGN §4.3 显式契约，文案沿用：`{station} 站 permissions 有未登记键 {extra} —— 新权限面必须先登记再启用`）。
  - info 文案：`mode_desc = "未声明" if exp_mode is None else str(exp_mode)` ⇒
    `f"{station} 站 settings permissions 与基线一致（allow {len(exp_allow)} 项 · deny {len(exp_deny)} · defaultMode {mode_desc}）"`。
  - docstring 补一句：`defaultMode` 为 `null` 表示键必须不存在；非 null 按字符串相等比对（`str(got) != str(exp)`）。
- **低效操作排除**：无新增循环/IO。

### 3.4 (l) `validate_bridge_truth`（L1280-1372）+ 两个纯函数（DR-5 后实现位于 `ops/rpc_agent_runtime.py`，经 `rpc_stations` 重导出）

- **职责**：桥接 config + 运行态 + argv 三旗标对账。
- **接口签名**（不变）：`validate_bridge_truth(doc, station, facts, settings_facts=None) -> (detail, warn, info, n)`；新增模块级纯函数 `_argv_tools(args, flag) -> list[str] | None`、`_dis_covers(a, b) -> bool`、`_dis_matches(a, b) -> bool`（见 §4.2）。
- **实施要点**：
  1. `detail, warn, info = [], [], []`（现为 `detail, info`，warn 硬编码 `[]`）⇒ 返回 `detail, warn, info, 1`（`unit != present` 与 `facts is None` 早退分支保持原样）。
  2. config 对账（conf / work_dir / mode / `_cmp("allowed_tools")` / `_cmp("disallowed_tools")` / MCP 策略 / settings 层 MCP 覆盖）**位置与逻辑不变**。
  3. 其后按 `state = facts.get("state")` 四分支（DESIGN §3.4、§4.4）：
     - `"failed"` ⇒ `detail`：`{station} 站 rpc-bridge unit 处于 failed 状态`；
     - `in ("inactive", "deactivating", "activating")` ⇒ `info`：`{station} 站桥接未运行（state={state}）—— 仅按 config 对账，runtime argv 未取证`；
     - 其它（`None` / `""` / `"unknown"` / 任意未登记值）⇒ `warn`：`{station} 站桥接 unit 状态未取证/未知（state={state}）—— 不假定 active，仅按 config 对账`；
     - `"active"` ⇒ 找 claude 子进程（既有 `ccp`/`child` 逻辑）：无 ⇒ `info`：`{station} 站桥接空闲（state=active · 无 claude 子进程）—— 仅按 config 对账，runtime argv 未取证`；有 ⇒ argv 三旗标（见 4）。
  4. argv 三旗标（`args = child.get("args")`）：
     - `--allowedTools`：`_argv_tools(args, "allowedTools")` ⇒ `None` 报形态不支持；`[]` 报未带；否则与基线排序比对（既有）+ MCP 项 deny 策略检查（既有）。
     - `--permission-mode`：`_argv_tools(args, "permission-mode")` ⇒ `None` 报形态不支持；`[]` 报未带；长度 ≠ 1 报形态不支持；否则与 `bridge.mode` 比对（既有比对逻辑）。
     - `--disallowedTools`：`_argv_tools(args, "disallowedTools")` ⇒ `None` 报形态不支持；`[]` 报未带；否则按覆盖语义双向比对（基线每项须被覆盖；argv 每项须匹配基线，多出 ⇒ detail）。
     - 三项都过 ⇒ `info`：`{station} 站桥接运行时 argv 已复核（allowed/mode/disallowed · claude pid {pid}）`。
  5. 末尾 `if not detail: info.append(... 与基线一致 ...)` 保持既有。
- **低效操作排除**：`_argv_tools` 每次调用一次正则扫描（3 次 × 单行 argv，O(n)）；不引入新 ssh/IO。

### 3.5 wrapper `agent-cli.ps1`（L4864-4868）

- **职责**：claude 通道 `-p` 的权限模式实参（O-42/O-188）。
- **实施要点**：
  - 只改 L4868 一行：`$pmArg = if ($readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }`（**保持 4 空格缩进**，golden 逐字匹配）。
  - 同步 L4864-4867 注释：readonly **显式** `default`（Manual），不再依赖 `-p` 版本默认；写型保持 `acceptEdits`；删掉「空串时 argStr 不变(向后兼容)」一句（已无空串分支）。
  - 4 处 `+ $pmArg` 拼接（L4893/L4895 及 resume 两处）**不动**。
- **低效操作排除**：纯字符串拼接，无新增运行时开销。

### 3.6 夹具 `_fm_golden_test.ps1` O-42 段（L1066-1072）

- **职责**：静态正反钉死 `$pmArg` 定义行 + opencode 分支无权限实参。
- **实施要点**（见 §4.5 代码）：
  - 保留 `4 处 + $pmArg` 计数断言；
  - 定义行逐字断言改为新定义行；
  - 正则解析 readonly/写型两支 ⇒ 反例断言：readonly 不得含 `acceptEdits`/`bypassPermissions` 且非空；写型不得为 `--permission-mode default|bypassPermissions`；
  - opencode 静态断言：扫 `$allSrc`（入口 + 三库拼接）中匹配 `\bopencode\s+run\b` 的行，不得含 `--permission-mode` / `--dangerously-skip-permissions` / `--tools`。基线现状（E1）：`opencode run` 出现在入口 L3326 / L3364 / L6229（及 L3394 日志 `printf` 文本行），均无权限实参 ⇒ 断言当前应绿；先验红用**临时副本**注入（不改仓库原文件）。
    - **行号来源注明（Step 6 F4 回写）**：DESIGN §4.6 只锚了 L3326；L3364 / L6229 / L3394 为**本会话实读补充**（仅作基线现状佐证，不构成设计基线，行号漂移不算偏离）。
- **低效操作排除**：纯文本正则扫描，单次启动。

### 3.7 单测 `tests/test_mcp_truth.py`

- **职责**：判据正反用例（零写入、纯函数）。
- **实施要点**：见 §8.1 清单。夹具调整：`cfg()` 增 `state="active"` 形参并在行首输出 `state=<state>`（`state=None` 时不输出该行，用于未知态用例）；`CFG_OK` 增 `state=active`。
- **低效操作排除**：纯内存 dict 构造，无文件/网络/子进程。

### 3.8 真值与台账

| 文件 | 改动 | 要点 |
|---|---|---|
| `inventory/agent-runtime.yaml` | `claude.settings_permissions.defaultMode: null → "default"`；`claude.settings_sha256.{A,B,C}` 重算；`claude` 段头注释、`bridge` 段注释、`opencode` 段注释 | 注释写明：`defaultMode="default"`（O-188 U-3 显式 Manual）；(l) argv 复核三项；**桥接 Bash 网络/外部路径未硬禁、`work_dir` 非 fs 沙箱（U-4 未决）**；**opencode 无 `permissions` 键、引擎默认 `*` allow、readonly 无权限层约束（O-204）**；不复制真值到别处 |
| `inventory/plugins.yaml` | 顶部「与其它真值表的分工」注释加一行 | `agent-runtime.yaml → agent 运行面（MCP / claude settings 权限 / 飞书桥接；O-188 权限面真值落点，本表不复制）` —— **不改 items/数据/键** |
| `OPEN-ISSUES.md` | O-188 行状态与证据；O-204 行确认存在（◐）与互引；Step 10 O-188 转 ✅ | Step 5-8 只改进展文字并**核对 O-204 行已登记**（当前已存在 ◐，若缺失则按 DESIGN §6.5 新增）；Step 10 验收后 O-188 转 ✅ 并写证据（Step 8 F3 回写） |
| 三站 `~/.claude/settings.json` | 备份 + 只加 `permissions.defaultMode="default"` | 备份名 `settings.json.bak-pre-o188-20270101`；改后 `jq -S 'del(.permissions.defaultMode)'` 与旧文件对比必须一致（除该键外零差异）；重算 `sha256sum` 写回真值 |

## 4. 接口实施

### 4.1 probe `[bcfg]`（DESIGN §4.1 对应）

```python
    "printf '\\n[bcfg]\\n'; BU=$(systemctl show rpc-bridge -p ExecStart 2>/dev/null); "
    "if [ -n \"$BU\" ]; then echo unit=present; "
    "ST=$(systemctl is-active rpc-bridge 2>/dev/null || true); echo \"state=$ST\"; "
    "BC=$(printf '%s' \"$BU\" | grep -o '/[^ ]*config.toml' | head -1); echo \"conf=$BC\"; "
```

**签名一致性**：与 DESIGN §4.1 一致 ✅（新增行与 DESIGN 逐字相同，仅在既有 `unit=present` 之后、`conf=` 之前）。

### 4.2 新增纯函数（DESIGN §4.4 对应）

```python
def _argv_tools(args, flag):
    """从运行中 claude argv 解析 `--<flag>` 的工具列表（O-188）。

    返回:
        list[str]  解析成功；`[]` = argv 未带该旗标（调用方报「未带 --<flag>」）
        None       带了该旗标但形态不支持（重复旗标 / 值缺失 / `--flag=` 空值 /
                   `--flag= value`（等号后不得空白）/ 值以 '-' 开头 / 空格多 token /
                   等号后多 token / 逗号拆分后全空如 `--flag=,,`）⇒ 调用方报「形态不支持（U-1）」
    支持形态（DESIGN §4.4）：`--flag <token>` 与 `--flag=<token>`，token 按 `,` 拆（空项丢弃）。
    """
    txt = args or ""
    occ = list(re.finditer(r"(?:^|\s)--" + re.escape(flag) + r"(?=\s|=|$)", txt))
    if not occ:
        return []
    if len(occ) > 1:
        return None
    m = occ[0]
    rest = txt[m.end():]
    if rest.startswith("="):
        rest = rest[1:]
        if not rest or rest[:1].isspace():
            return None                  # `--flag=` 空值 或 `--flag= value`（= 后不得空白）
    elif rest[:1].isspace():
        rest = rest.lstrip()
    else:
        return None
    parts = rest.split(None, 2)
    if not parts:
        return None
    val = parts[0]
    after = parts[1] if len(parts) > 1 else ""
    if not val or val.startswith("-"):
        return None
    if after and not after.startswith("-"):
        return None                      # 空格多 token（`--flag a b` / `--flag=a b`）
    items = [x for x in val.split(",") if x]
    if not items:
        return None                      # `--flag=,,` / `--flag=,` 全空项
    return items


def _dis_covers(a, b):
    """argv 项 a 是否覆盖基线项 b（DESIGN §4.4 覆盖语义）。"""
    a, b = str(a), str(b)
    return a == b or a.startswith(b + "__") or (a == "mcp__*" and b.startswith("mcp__"))


def _dis_matches(a, b):
    """argv 项 a 是否可归因到基线项 b（不含 `mcp__*` 通配 —— 用于「多出项」判定）。

    ⚠ `mcp__*` 出现在 argv 时：`_dis_covers` 层能覆盖基线 mcp 项，但本函数判其**不可归因**
    （DESIGN §4.4：argv 每项须 `a == b` 或 `a.startswith(b + "__")`）⇒ 报「含基线外项」detail。
    语义意图：运行中 argv 比真值**更宽**（通配放行/排除范围扩大）必须红，要先改真值 + ADR-0015。
    """
    a, b = str(a), str(b)
    return a == b or a.startswith(b + "__")
```

**签名一致性**：`_argv_tools(args, flag)` 名称与语义与 DESIGN §4.4 一致 ✅；返回值编码（`[]`＝未带 vs `None`＝形态不支持）为 DESIGN 未写明的**实现层补全**，登记为派生需求候选 DR-1（见 §4.6）。

### 4.3 `validate_bridge_truth` 状态分支与 argv 三旗标（DESIGN §4.4 对应）

```python
    state = facts.get("state")
    if state == "failed":
        detail.append(f"{station} 站 rpc-bridge unit 处于 failed 状态")
    elif state in ("inactive", "deactivating", "activating"):
        info.append(f"{station} 站桥接未运行（state={state}）—— 仅按 config 对账，runtime argv 未取证")
    elif state != "active":
        warn.append(f"{station} 站桥接 unit 状态未取证/未知（state={state}）—— "
                    f"不假定 active，仅按 config 对账")
    else:
        procs = facts.get("proc") or []
        ccp = next((p for p in procs if p.get("comm") == "cc-connect"), None)
        child = next((p for p in procs if p.get("comm") == "claude"
                      and ccp and p.get("ppid") == ccp.get("pid")), None)
        if child:
            n_det0 = len(detail)             # Step 6 F3：仅当三项 argv 校验**均未产生 detail** 才报「已复核」
            args = child.get("args") or ""
            got_at = _argv_tools(args, "allowedTools")
            if got_at is None:
                detail.append(f"{station} 站运行中 argv --allowedTools 形态不支持（U-1 需回写 DESIGN）")
            elif not got_at:
                detail.append(f"{station} 站运行中 argv 未带 --allowedTools（配置未生效或旧进程）")
            else:
                exp_at = [str(x) for x in (br.get("allowed_tools") or [])]
                if sorted(got_at) != sorted(exp_at):
                    detail.append(f"{station} 站运行时 argv --allowedTools = {got_at} ≠ 基线 {exp_at}"
                                  f"（配置改了但进程未重启时，argv 才是事实）")
                wild2 = [t for t in got_at if t.startswith("mcp__")]
                if policy == "deny" and wild2:
                    detail.append(f"{station} 站运行时 argv 含 MCP 项 {wild2}，违反 deny 策略")

            got_pm = _argv_tools(args, "permission-mode")
            if got_pm is None or len(got_pm) > 1:
                detail.append(f"{station} 站运行中 argv --permission-mode 形态不支持（U-1 需回写 DESIGN）")
            elif not got_pm:
                detail.append(f"{station} 站运行中 argv 未带 --permission-mode（配置未生效或旧进程）")
            elif str(got_pm[0]) != str(br.get("mode")):
                detail.append(f"{station} 站运行时 --permission-mode = {got_pm[0]} ≠ 基线 {br.get('mode')}")

            got_dis = _argv_tools(args, "disallowedTools")
            exp_dis = [str(x) for x in (br.get("disallowed_tools") or [])]
            if got_dis is None:
                detail.append(f"{station} 站运行中 argv --disallowedTools 形态不支持（U-1 需回写 DESIGN）")
            elif not got_dis:
                detail.append(f"{station} 站运行中 argv 未带 --disallowedTools（配置未生效或旧进程）")
            else:
                miss = [b for b in exp_dis if not any(_dis_covers(a, b) for a in got_dis)]
                if miss:
                    detail.append(f"{station} 站 argv --disallowedTools 未覆盖基线项 {miss}（argv={got_dis}）")
                extra2 = [a for a in got_dis if not any(_dis_matches(a, b) for b in exp_dis)]
                if extra2:
                    detail.append(f"{station} 站 argv --disallowedTools 含基线外项 {extra2}（argv={got_dis}）"
                                  f" —— 须同步 inventory/agent-runtime.yaml + ADR-0015")
            if len(detail) == n_det0:
                info.append(f"{station} 站桥接运行时 argv 已复核（allowed/mode/disallowed · "
                            f"claude pid {child.get('pid')}）")
        else:
            info.append(f"{station} 站桥接空闲（state=active · 无 claude 子进程）—— "
                        f"仅按 config 对账，runtime argv 未取证")
```

**签名一致性**：与 DESIGN §4.4 一致 ✅（四态分支、三旗标、覆盖语义、文案均对应 §7 表）。**派生需求候选**：`--permission-mode` 值多于 1 项（含逗号）归入「形态不支持」（DR-2）；`active` 空闲 info 文案补 `state=active`（DR-3）；「argv 已复核」info 仅在 argv 校验零 detail 时追加（DR-4，对应 DESIGN §4.4-4「三项都过 ⇒ info」）。

### 4.4 `validate_settings_permissions`（DESIGN §4.3 对应）

```python
    mode_desc = "未声明" if exp_mode is None else str(exp_mode)
    ...
    if not detail:
        info.append(f"{station} 站 settings permissions 与基线一致"
                    f"（allow {len(exp_allow)} 项 · deny {len(exp_deny)} · defaultMode {mode_desc}）")
```

**签名一致性**：与 DESIGN §4.3 一致 ✅（未知键 FAIL 契约与文案不变；info 显示实际 `defaultMode`）。

### 4.5 `agent-cli.ps1` 与 golden O-42（DESIGN §4.5/§4.6 对应）

```powershell
    # O-42 (2026-09-24) / O-188 (2027-01-01): claude 通道 `-p` 的权限开关。`settings.json` 的 `defaultMode` 在 `-p` 下**不生效**,
    #   须 CLI 显式传。产物型任务(readonly=$false)需要写 ⇒ `--permission-mode acceptEdits`;
    #   `readonly: true` 的卡**显式**传 `--permission-mode default`(Manual) —— 不依赖 `-p` 的版本默认值
    #   (O-188 U-5: 默认模式随版本/运行方式漂移; 破卡面契约 = D-06/D-07 同级安全面)。
    #   正反注入见 _fm_golden_test.ps1 的 O-42 段。
    $pmArg = if ($readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }
```

```powershell
# O-42 (2026-09-24) / O-188 (2027-01-01): claude 通道 `-p` 的权限开关 —— 正反注入(文本级, 不真派发)。
#   正: readonly=true 显式 `--permission-mode default`(Manual); readonly=false 为 `acceptEdits`。
#   反: readonly 卡若带 acceptEdits/bypassPermissions/空串 ⇒ 破卡面契约(= D-06/D-07 级安全面);
#       写型卡若为 default/bypassPermissions ⇒ 产物型任务写不出/越权。
$o42J = ([regex]::Matches($content, '\+ \$pmArg\)')).Count
Assert-True 'o42: 四处 claude argStr 拼接均带 $pmArg(站上/本地 × 首跑/resume=4)' ($o42J -eq 4)
$o42Def = "    `$pmArg = if (`$readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }"
Assert-True 'o42: $pmArg 定义 readonly 显式 default(Manual) / 写型 acceptEdits' ($content.Contains($o42Def))
$o42M = [regex]::Match($content, '\$pmArg\s*=\s*if\s*\(\s*\$readonly\s*\)\s*\{\s*''(?<ro>[^'']*)''\s*\}\s*else\s*\{\s*''(?<wr>[^'']*)''\s*\}')
Assert-True 'o42: $pmArg 定义行可解析(readonly/写型两支)' $o42M.Success
if ($o42M.Success) {
    $o42Ro = $o42M.Groups['ro'].Value.Trim()
    $o42Wr = $o42M.Groups['wr'].Value.Trim()
    Assert-True "o42 反例: readonly 分支不得为 acceptEdits/bypassPermissions/空串（实测 '$o42Ro'）" ($o42Ro -notmatch 'acceptEdits|bypassPermissions' -and $o42Ro -ne '')
    Assert-True "o42 反例: 写型分支不得为 default/bypassPermissions（实测 '$o42Wr'）" ($o42Wr -notmatch '(^|\s)--permission-mode\s+(default|bypassPermissions)\b')
} else {
    Assert-True 'o42 反例: readonly 分支不得为 acceptEdits/bypassPermissions/空串（定义行不可解析）' $false
    Assert-True 'o42 反例: 写型分支不得为 default/bypassPermissions（定义行不可解析）' $false
}
# O-188: opencode 分支命令模板不得带权限实参（opencode 通道当前无权限层约束, O-204 另立小项）。
#   基线现状: `opencode run -m "$id"` 无权限实参 ⇒ 断言应绿; 先验红用注入副本验证非恒真。
$o42Oc = @(($allSrc -split "`n") | Where-Object { $_ -match '\bopencode\s+run\b' -and $_ -match '--permission-mode|--dangerously-skip-permissions|--tools' })
Assert-True "o42: opencode 分支不得带权限实参（命中 $($o42Oc.Count) 行）" ($o42Oc.Count -eq 0)
```

**签名一致性**：与 DESIGN §4.5/§4.6 一致 ✅（定义行逐字、正反断言、opencode 静态断言）。

### 4.6 派生需求候选（待 Step 8 正式登记）

| ID | 来源 | 内容 | 设计依据 | 验收 |
|---|---|---|---|---|
| DR-1 | 本批实现层 | `_argv_tools` 返回编码：`[]` = 未带该旗标；`None` = 形态不支持；边界形态（`--flag=` 空值 / `--flag= value` / 值以 `-` 开头 / 空格多 token / 等号后多 token / 逗号拆分全空如 `--flag=,,` / 逗号空项丢弃）一律归 `None`（全空）或丢弃空项（Step 6 F4 回写） | DESIGN §4.4「缺 flag ⇒ detail / 不支持 ⇒ None」需可区分；边界形态属实现层契约 | 单测 U3–U5（含 `--flag= value`、`--flag=,,`）：未带 ⇒ `[]` 且 detail「未带」；重复/多 token/边界 ⇒ `None` 且 detail「形态不支持」 |
| DR-2 | 本批实现层 | `--permission-mode` 解析出 ≠1 个值 ⇒ 归入「形态不支持」detail | DESIGN §4.4 该旗标应为单值；多值属未定义形态 | 单测：`--permission-mode default,acceptEdits` ⇒ detail「形态不支持」 |
| DR-3 | 本批实现层 | `active` 空闲 info 文案补 `state=active` 前缀（既有文案「桥接空闲（无 claude 子进程）」） | DESIGN §4.4-2「既有「空闲」info（明确 active 前提）」 | 单测：info 含 `空闲（state=active` |
| DR-4 | 本批实现层 | 「argv 已复核」info 仅当三项 argv 校验**均未产生 detail** 时追加（`len(detail)` 与进入 child 分支前相等） | DESIGN §4.4-4「三项都过 ⇒ info」；防红绿并存误导 | 单测 U14 正向含「已复核」；U15–U22 反例 info **不含**「已复核」 |
| DR-5 | 本批实现层（Step 9 派生） | **运行面判据块外迁**：`rpc_stations.py` 受 `tests/test_rpc_check_modules.py` 的 **≤3000 行硬门禁**约束，O-188 增补前已恰为 3000 行 ⇒ 把 `_parse_mcp_facts` / `_parse_perm_facts` / `_parse_bridge_facts` / `validate_mcp_truth` / `validate_settings_permissions` / `validate_bridge_truth` / `_mcp_rule_server` / `_argv_tools` / `_dis_covers` / `_dis_matches`（340 行整块）迁至新模块 **`ops/rpc_agent_runtime.py`**，`rpc_stations.py` 顶部 `from rpc_agent_runtime import …` **重导出**（名字仍是 rpc_stations 属性 ⇒ 调用方/单测零改动）；`inventory/ops.yaml` `entry_modules` 登记新模块；`tests/test_rpc_check_modules.py` `MODULES` 纳入新模块 | DESIGN §3.2 模块职责不变（仍由 `rpc_stations` 门禁承载）；行数硬门禁是仓内既有约束（`tests/test_rpc_check_modules.py`），不拆无法通过 Step 9 验证 | `test_rpc_check_modules.py` ALL PASS（rpc_stations 2766 行 / rpc_agent_runtime 357 行，均 ≤3000；新模块已登记 entry_modules）；`test_mcp_truth.py` 47/47（经 rpc_stations 重导出调用）；`scripts` 门禁 PASS（未登记 0） |

### 4.7 不改动项的口径说明（防 Step 6 误判）

- `validate_bridge_truth` 内 settings 层 MCP 覆盖检查（L1331-1344）仍按字面 `mcp__{srv} in dis or rule in dis`，**不改**为 `_dis_covers` —— DESIGN §4.4 只针对 argv `--disallowedTools` 定义覆盖语义；config 层 `disallowed_tools` 与真值逐项相等由 `_cmp` 保证，若改覆盖语义会与 `_cmp` 重复且偏离设计。
- `validate_bridge_truth` 的 `unit != present` 早退（L1294-1296）不读 `state` —— unit 不存在时 `state` 无意义。

## 5. 兼容性

### 5.1 运行环境兼容

| 环境 | 支持 | 说明 |
|------|------|------|
| Python 3.12（实测 3.12.10） | ✅ | 仅 stdlib 既有 API；实施代码不写类型注解 |
| Python 3.10+ | ✅（推断 E4，保守下限） | 文档签名记法含联合类型（`X` 竖线 `Y`）；实施源码无注解、无 walrus/match/removeprefix |
| Python 3.8 / 3.9 | ⚠ 未测 | 源码语法可用（无注解），但未实测且文档签名记法不适用 ⇒ 不作兼容承诺 |
| PowerShell 5.1 | ✅ | 既有夹具同环境；新增仅 `.Contains`/`-match`/`[regex]` |
| 站上 POSIX sh + systemd | ✅ | 仅增 `systemctl is-active`（三站 systemd 既有） |

### 5.2 依赖兼容

无新增依赖；PyYAML 用法不变。

### 5.3 向后兼容

- **旧采集输出（无 `state=` 行）**：`facts["state"] is None` ⇒ (l) 报 **warn**（黄灯，不 FAIL）—— 不冒充 inactive 也不假定 active（不变式 4）。探针与解析同文件，实际运行时不会出现半更新。
- **`settings_permissions.defaultMode: null` 旧真值**：`validate_settings_permissions` 仍支持（`exp_mode is None` ⇒ 键必须不存在，info 显示「未声明」）；本批把真值切到 `"default"` 后走 `str(got) != str(exp)` 分支。
- **`agent-cli.ps1` 旧行为**：readonly 由「不传模式（依赖 `-p` 默认 Manual）」变为「显式 `default`（Manual）」—— 语义等价但不再随版本漂移（U-5）；写型 `acceptEdits` 不变。
- **回退点**：① 代码/真值/夹具全部可 `git checkout` 回退；② 三站 settings 有 `settings.json.bak-pre-o188-20270101` 备份；③ `inventory/agent-runtime.yaml` 的 `defaultMode: null` 为旧值，回退只需改回 + 恢复 sha。

## 6. 错误处理实施

| 错误场景（DESIGN §7） | 处理代码位置 | 输出通道 | 测试 |
|---|---|---|---|
| 三站 `settings.json` defaultMode 未写/写错 | `validate_settings_permissions` L1263-1264（既有） | detail | `test_mcp_truth.py`：perm defaultMode 不符 |
| `settings.json` 出现未登记权限键 | 同函数 L1265-1267（既有） | detail | `perm 反例③ 新增未登记键`（既有） |
| 改 settings 后未同步 `settings_sha256` | `check_stations` (a) L1408-1416（既有） | detail | `stations` 门禁实跑 |
| `rpc-bridge` inactive/deactivating/activating | `validate_bridge_truth` §4.3 分支 2 | info | 单测 `state=inactive` / 表驱动 |
| `state` 缺失/未知值 | 同函数 §4.3 分支 3 | **warn** | 单测 `state=None` / `unknown` |
| `rpc-bridge` failed | 同函数 §4.3 分支 1 | detail | 单测 `state=failed` |
| active 但无 claude 子进程 | 同函数 §4.3 分支 4 无 child | info | 单测 `active 空闲` |
| active 有子进程但 argv 缺三旗标之一 | §4.3 `got_*` 空列表分支 | detail | 单测 3 条（allowed/mode/disallowed） |
| argv 形态不支持 | §4.3 `got_* is None`（及 `len>1`） | detail | 单测 重复 flag / 空格多 token / 等号多 token / mode 多值 |
| argv `--disallowedTools` 未覆盖 / 多出项 | §4.3 `miss` / `extra2` | detail | 单测 覆盖（`mcp__fetch__fetch`、`mcp__*`）/ 多出 |
| readonly 卡实参为 `acceptEdits`/空串 | `_fm_golden_test.ps1` O-42 反例断言 | golden 红 | 先验红注入（旧定义行） |
| opencode 分支出现权限实参 | 同夹具 opencode 静态断言 | golden 红 | 先验红注入副本 |

## 7. 不变式实施

| 不变式（DESIGN §8） | 实施位置 | 验证方式 |
|---|---|---|
| 1 单一真值 | 真值只在 `inventory/agent-runtime.yaml`；`plugins.yaml` 只加注释一行 | 人工 diff 复核（`plugins.yaml` diff 仅注释）+ `plugins` 门禁 PASS |
| 2 严格 schema | `validate_settings_permissions` 未知键 ⇒ detail（既有逻辑不动） | 单测 `ask` 未知键 |
| 3 口径不夸大 | `agent-runtime.yaml` `bridge` 注释写明「Bash 网络/外部路径未硬禁、`work_dir` 非 fs 沙箱（U-4）」；`OPEN-ISSUES` O-188/O-204 措辞 | 人工读注释 + 文档门禁 |
| 4 状态可分、未知不冒充 | `validate_bridge_truth` 四态分支（failed=detail / inactive=info / 未知=warn / active=argv 或空闲） | 单测 6 条状态用例 |
| 5 readonly 显式 | `agent-cli.ps1` L4868 `$pmArg` | golden O-42 定义行 + 正反断言 |
| 6 opencode 不宣称只读 | 真值注释 + O-204 台账 + golden opencode 静态断言（只断言「无权限实参」，不宣称只读） | golden + 人工读注释 |
| 7 改站必同步 | Step 9 三站 settings 改后重算 sha 写回真值 | `stations` (a)/(k) 实跑 PASS |

## 8. 测试策略

### 8.1 单元测试（`tests/test_mcp_truth.py`，纯函数、零写入）

| # | 用例（断言名摘要） | 期望 |
|---|---|---|
| U1 | parse bridge：`state=inactive` 行解析 | `facts["state"] == "inactive"` |
| U2 | parse bridge：无 `state=` 行 | `facts["state"] is None` |
| U3 | `_argv_tools`：未带旗标 | `[]` |
| U4 | `_argv_tools`：`--allowedTools Read,Grep` 与 `--allowedTools=Read,Grep` | 均 `["Read","Grep"]` |
| U5 | `_argv_tools`：重复 flag / `--flag a b` / `--flag=a b` / `--flag` 末尾无值 / `--flag=` / `--flag= value` / `--flag=,,` | 均 `None` |
| U6 | `_dis_covers`：相等 / `mcp__fetch__fetch` 覆盖 `mcp__fetch` / `mcp__*` 覆盖 `mcp__fetch` / 无关项 | True / True / True / False |
| U7 | `_dis_matches`：`mcp__*` 不匹配 `mcp__fetch`（多出项判据） | False |
| U8 | (l) `state=inactive`（配置一致） | detail 空 · info 含「未运行（state=inactive）」· 无 argv 复核 |
| U9 | (l) `state=deactivating` / `activating`（表驱动） | info 含「未运行（state=…）」 |
| U10 | (l) `state=failed` | detail 含「failed 状态」 |
| U11 | (l) `state=None`（无 state 行） | warn 含「状态未取证/未知」· detail 空 |
| U12 | (l) `state=unknown`（未知值） | warn 同上 |
| U13 | (l) `active` 无 claude 子进程 | info 含「空闲（state=active」+「未取证」· detail 空 |
| U14 | (l) `active` 有子进程、argv 三旗标齐且一致 | detail 空 · info 含「已复核（allowed/mode/disallowed」 |
| U15 | (l) argv 缺 `--allowedTools` | detail 含「未带 --allowedTools」 |
| U16 | (l) argv 缺 `--permission-mode` | detail 含「未带 --permission-mode」 |
| U17 | (l) argv 缺 `--disallowedTools` | detail 含「未带 --disallowedTools」 |
| U18 | (l) argv `--disallowedTools` 未覆盖基线（缺 `mcp__paper-search`） | detail 含「未覆盖基线项」 |
| U19 | (l) argv `--disallowedTools` 含 `mcp__fetch__fetch` 覆盖基线 `mcp__fetch`（其余同基线） | detail 空 |
| U20 | (l) argv `--disallowedTools` 含 `mcp__*` + `WebSearch` + `WebFetch`（Step 6 F1 回写） | 覆盖层 `miss` 为空，但 `mcp__*` 不可归因基线 ⇒ detail 含「含基线外项」（argv 比真值更宽必红；`_dis_covers` 的 `mcp__*` 规则只用于「基线项被覆盖」方向） |
| U21 | (l) argv `--disallowedTools` 多出基线外项（如 `Bash`） | detail 含「含基线外项」 |
| U22 | (l) argv 形态不支持：重复 `--allowedTools` / 空格多 token / `--permission-mode default,acceptEdits` | detail 含「形态不支持」· info 不含「已复核」 |
| U23 | (k) 真值 `defaultMode="default"` 正向 | detail 空 · info 含「defaultMode default」 |
| U24 | (k) 真值 `defaultMode="default"` 但站上缺该键 | detail 含「defaultMode」 |
| U25 | (k) 真值 `defaultMode="default"` 但站上 `bypassPermissions` | detail 含「defaultMode」 |
| U26 | (k) 未知键 `ask`（真值含 defaultMode） | detail 含「未登记键」 |
| U27 | (l) 正向（`state=active` + 空闲 + `defaultMode="default"` 真值） | detail 空 · warn 空 · n=1 |

> 现有 18 条用例全部保留；夹具 `cfg()` 默认输出 `state=active`（旧夹具无 `state=` 行会让正向用例落 warn 分支）。U1–U27 部分编号含多断言拆分；实测新增 **29 条 `chk`**（`chk` 总数 18 → 47，2027-01-01 Step 10 实数回写）。**反例 U15–U22 统一追加断言：info 不含「已复核」（DR-4）**。

### 8.2 夹具/集成测试

- **golden**：`powershell -NoProfile -ExecutionPolicy Bypass -File ops/station-bin/_fm_golden_test.ps1` ⇒ 期望 `FM_GOLDEN_TEST pass=<基线+4> fail=0`（Step 6 F5 回写：执行路径断言数 基线 2 → 新 6（+4）= 定义行可解析 1 + readonly 反例 1 + 写型反例 1 + opencode 静态 1；定义行逐字断言为**改写**不计增量；源码另有 else 红路径 2 条 `Assert-True` 行，正常路径不执行）。
  - 先验红（改夹具后、改 `agent-cli.ps1` 前）：`o42: $pmArg 定义…` 与 `o42 反例: readonly 分支不得…` 应为 fail；改 `agent-cli.ps1` 后全绿。
  - opencode 静态断言非恒真验证：在 `$env:TEMP` 复制 `agent-cli.ps1` 副本注入 `--permission-mode default` 到某条 `opencode run` 行，用同一正则验证命中 ≥1 行（不改仓库原文件）。
- **门禁（需 ssh，三站）**：`py ops/rpc_check.py --only stations,plugins` ⇒ 期望 `stations` PASS（三站 (a) sha 对齐、(k) `defaultMode default`、(l) B 站 `inactive` info 不红）；`plugins` PASS（注释改动不影响数据）。
- **文档门禁**：`py ops/rpc_check.py --only ledger-status,doclinks,md-tables,doc-frontmatter,doc-index,research-index,conclusion-ledger,doc-status,spec-untested`。
- **Python 测试入口**：`py tests/run_py_tests.py -k mcp_truth`（或全量 `py tests/run_py_tests.py`）。

### 8.3 属性测试

N/A：判据为离散状态机（四态 × 旗标三值），表驱动单测已穷举分支；无连续/组合空间需属性检验。

## 9. 幻觉抑制审查（Step 6 Review）

> **RULE-1 时序独立**：以下 checkbox 在 Step 6 **独立审查 pass**（A 站 halogen 基座，输入面隔离）后按审查结论回填（v1.1，审查报告见 §9.5）。

### 9.1 依赖版本验证

- [x] 所有依赖版本已查询 PyPI 确认存在（本批无新增三方依赖 ⇒ 检查项为「无新增依赖 + stdlib API 下限」）
- [x] 无虚构的库或函数
- [x] 版本兼容性已验证（含 stdlib；Python 兼容下限已按 F2 收紧为 3.10+ 保守声明）

### 9.2 接口签名验证

- [x] 所有接口签名与 DESIGN.md §4 一致
- [x] 所有签名可实现（无不可能的类型组合）

### 9.3 实施与设计对齐

- [x] 每个模块对应 DESIGN.md §3.2 的一个模块
- [x] 每个接口对应 DESIGN.md §4 的一个接口
- [x] 无设计未覆盖的实施（派生项已登记 DR-1..DR-4）

### 9.4 低效操作排除

- [x] 无 O(n²) 可优化为 O(n log n) 的操作
- [x] 无不必要的 I/O（无新增 ssh 往返）
- [x] 无重复计算

### 9.5 独立审查记录与 findings 处置（Step 6）

- **审查者**：A 站 halogen `qwen3.8-flash-next`（跨站 + 跨模型族：Qwen vs DeepSeek；输入面隔离 = 仅 DESIGN v1.1 + IMPLEMENTATION v1.0 文本）。
- **结论**：**PASS-WITH-ISSUES**（5 findings：P2×2 / P3×3，均已处置）。
- **报告**：[../_review/2027-01-01_o188_step6.md](../_review/2027-01-01_o188_step6.md)（原始输出附件 [../_review/attachments/2027-01-01_o188_step6/review-out.md](../_review/attachments/2027-01-01_o188_step6/review-out.md)）。

| # | 严重度 | 问题摘要 | 处置 |
|---|---|---|---|
| 1 | P2 | `_dis_matches` 不允许 argv `mcp__*` 归因基线，U20 期望「detail 空」与 DESIGN「多出项 ⇒ detail」冲突必红 | ✅ §4.2 `_dis_matches` docstring 写明 `mcp__*` 在 argv 属「基线外项」⇒ detail（覆盖层规则只用于基线项被覆盖方向）；§8.1 U20 期望改为 detail 含「含基线外项」 |
| 2 | P2 | §5.1 声称 Python 3.8+，但签名记法含联合类型（`X` 竖线 `Y`）/ `list[str]` | ✅ §2.2 增「类型注解口径」（实施代码不写注解，签名记法仅说明）；§5.1 改为 3.10+ 保守声明、3.8/3.9 标 ⚠ 未测不作承诺 |
| 3 | P3 | argv 校验产生 detail 后仍追加「argv 已复核」info，红绿并存 | ✅ §4.3 以 `n_det0 = len(detail)` 守卫：仅三项校验零 detail 才报「已复核」；登记 DR-4；§8.1 U22 增断言 info 不含「已复核」 |
| 4 | P3 | `_argv_tools` 边界形态（`--flag=` / `--flag= value` / 空逗号项 / 值以 `-` 开头）未登记派生 | ✅ §4.2 伪代码收紧（`=` 后不得空白；逗号拆分全空 ⇒ `None`）；§4.6 DR-1 扩边界清单；§8.1 U5 增 `--flag= value` / `--flag=,,` |
| 5 | P3 | golden 断言数「+4」与 §4.5 源码行数不一致 | ✅ §8.2 写明口径：执行路径断言 2 → 6（+4），定义行断言为改写不计增量，else 红路径 2 行正常不执行 |

**输入面隔离复核**：审查者只收到 DESIGN v1.1 与 IMPLEMENTATION v1.0 文本 + 审查指令；findings 未引用任何未写入文档的内部推理。**首轮审查发现（同批回写）**：首轮输出另提 4 条（`_argv_tools` `--flag= value` lstrip 偏差、`--flag=,,` 返回 `[]` 误判、info 追加条件、行号来源），其中前两条与 F3/F4 同源已并入上表处置，行号来源已在 §3.6 注明「本会话实读补充，不构成设计基线」。

**v1.2（Step 8 一致性审查回写）**：Step 8 独立审查（A 站 halogen `qwen3.8-flash-next`，输入 = 四文档）结论 PASS-WITH-ISSUES 6 findings（报告 [../_review/2027-01-01_o188_step8.md](../_review/2027-01-01_o188_step8.md)）；本文件处置 F3：§3.8 与 §10 Step 6 补「核对/新增 O-204 台账行」动作与证据；其余 5 条落在 CHECKLIST §1.6/§2/§5/§9/§10.1（计数口径与 DR-4 覆盖）。

**v1.3（Step 9 实施派生回写）**：Step 9 实施中发现 `rpc_stations.py` 已达 ≤3000 行硬门禁（`tests/test_rpc_check_modules.py`，O-188 增补前恰 3000 行）⇒ 运行面判据块整块外迁至 `ops/rpc_agent_runtime.py` 并由 `rpc_stations` 重导出，登记 **DR-5**（§4.6、§2.3、§3.4）；`inventory/ops.yaml` entry_modules 与 `tests/test_rpc_check_modules.py` MODULES 同步登记新模块。对外函数名/签名/行为不变。

## 10. 实施步骤（TDD：先验红 → 后验绿）

### Step 0（U-1 前置取证）：抓桥接真实 argv 形态

- 动作：只读 ssh B 站，`systemctl is-active rpc-bridge` + `ps -eo pid=,ppid=,comm=,args= | grep -E 'cc-connect|claude'` 取 cc-connect 的 claude 子进程 argv（若存在）。
- 判据（U-1）：若抓到 ⇒ 逐字核对 `--allowedTools` / `--permission-mode` / `--disallowedTools` 的实际形态（空格 vs `=` vs 重复 vs 多 token）与本实施 §4.2 契约；**不符 ⇒ 先回写 DESIGN §4.4 再实现**，不猜。
- 现状（E1，2027-01-01）：`rpc-bridge` inactive、无 claude 子进程 ⇒ 预计抓不到；此时按 DESIGN §10.2「桥接 inactive 期间无法验证 argv 分支」处理：argv 分支仅由单测桩 + 注入验证，真实 argv 留 U-1 触发条件（桥接重新启用且有会话时复抓），并在 `OPEN-ISSUES` O-188 记录「argv 形态未实测（E4）」。
- 输出：留档读数写入 Step 10 证据（及必要时的 DESIGN 回写）。

### Step 1（先验红 · 单测）：扩 `tests/test_mcp_truth.py`

- 文件：`tests/test_mcp_truth.py`
- 内容：夹具 `cfg()` 增 `state` 形参、`CFG_OK` 增 `state=active`；新增 U1–U27（§8.1）。
- 测试：`py tests\test_mcp_truth.py` ⇒ **期望红**（旧实现无 `state` 分支 / `_argv_tools` / `_dis_covers`，用例因缺属性或 detail 不匹配而 FAIL）。
- 留证：红读数（FAIL 列表）。

### Step 2（先验红 · 夹具）：改 `_fm_golden_test.ps1` O-42 段

- 文件：`ops/station-bin/_fm_golden_test.ps1`（L1066-1072）
- 内容：按 §4.5 替换为「定义行逐字（新）+ 反例 2 条 + opencode 静态 1 条」。
- 测试：`powershell -NoProfile -ExecutionPolicy Bypass -File ops\station-bin\_fm_golden_test.ps1` ⇒ **期望红**（旧 `$pmArg` 定义行不含 `default` ⇒ 逐字断言与 readonly 反例 fail；其余既有断言应仍 pass）。
- 留证：红读数（fail 项名）。

### Step 3（实现 · 判据）：改 `ops/rpc_stations.py`

- 文件：`ops/rpc_stations.py`
- 内容：§4.1 probe 一行；§4.2 新增 `_argv_tools` / `_dis_covers` / `_dis_matches`；§3.2 `_parse_bridge_facts` 加 `state`；§4.4 info 文案；§4.3 `validate_bridge_truth` 四态 + argv 三旗标（`warn` 列表启用）。
- 测试：`py tests\test_mcp_truth.py` ⇒ **期望绿**（全部 PASS，含既有 18 条）。
- 留证：`RESULT: N/N passed`。

### Step 4（实现 · wrapper）：改 `ops/station-bin/agent-cli.ps1` L4864-4868

- 文件：`ops/station-bin/agent-cli.ps1`
- 内容：§4.5 注释 + `$pmArg` 定义行（4 处 `+ $pmArg` 不动）。
- 测试：`_fm_golden_test.ps1` ⇒ **期望绿**（`fail=0`）；另在 `$env:TEMP` 副本注入 `opencode run --permission-mode default` 验证 opencode 断言非恒真（命中 ≥1 行），然后删除副本。
- 留证：`FM_GOLDEN_TEST pass=N fail=0` + 注入命中读数。

### Step 5（真值与站上 · 三站 settings）

- 动作（逐站 A/B/C，先备份后改）：
  1. `cp ~/.claude/settings.json ~/.claude/settings.json.bak-pre-o188-20270101`；
  2. `jq '.permissions.defaultMode="default"' ~/.claude/settings.json > ~/.claude/settings.json.new`；校验 `jq -S 'del(.permissions.defaultMode)' 旧` 与新文件（去该键）逐字节等价 ⇒ 只改了这一处；
  3. `mv` 覆盖 + `jq -e '.permissions.defaultMode=="default"'` 复核；
  4. `sha256sum ~/.claude/settings.json` 取完整 64 位。
- 文件：`inventory/agent-runtime.yaml` ⇒ `defaultMode: "default"`、三站 `settings_sha256` 新值、段注释（§3.8）；`inventory/plugins.yaml` 顶部注释一行。
- 测试：`py ops/rpc_check.py --only stations,plugins` ⇒ **期望绿**（三站 (a) sha 对齐、(k) info 含 `defaultMode default`、(l) B 站 `inactive` info 不红）。
- 留证：三站改前/改后 sha256 与 diff 摘要（仅 `defaultMode` 一行差异 + 可能 jq 重排）。

### Step 6（台账与收尾）

- 文件：`spec/d6-agent-standard/OPEN-ISSUES.md`（O-188 进展/证据；**核对 O-204 行已登记 ◐ 且与 O-188 互引，缺失则按 DESIGN §6.5 新增**（Step 8 F3 回写）；记录 U-1 实读结果）；必要时 `docs/INDEX.md` 重生成（若文档数变化）。
- 测试：§8.2 全部门禁 + `py tests/run_py_tests.py -k mcp_truth`；`py ops/rpc_check.py --only ledger-status,doclinks,md-tables,doc-frontmatter,doc-index,research-index,conclusion-ledger,doc-status,spec-untested`。
- 留证：门禁读数写入 CHECKLIST §10.1 逐项核对表。

### 回退点

| 层 | 回退动作 |
|---|---|
| 代码/夹具/单测 | `git checkout -- ops/rpc_stations.py ops/station-bin/agent-cli.ps1 ops/station-bin/_fm_golden_test.ps1 tests/test_mcp_truth.py` |
| 真值 | `inventory/agent-runtime.yaml` 改回 `defaultMode: null` 与旧 `settings_sha256`；`plugins.yaml` 删注释行 |
| 站上 settings | `cp ~/.claude/settings.json.bak-pre-o188-20270101 ~/.claude/settings.json`（逐站） |
| 文档 | 四文档与 `_review` 报告按 git 回退；O-188 台账状态回退 |

## 11. 外部复用证据（P-187 / DC6）

> 外部复用: N/A（理由：本批无新增外部依赖 / 上游代码 / 协议算法 / 第三方服务。改动全部落在仓内既有判据函数、既有 PowerShell 夹具与既有真值 YAML；外部语义锚点（Claude Code / opencode 官方文档）已在 RESEARCH §3.4 以 E3/T1 留档，仅作口径依据，不引入代码复用。新增 Python 逻辑只用 stdlib `re` 与字符串操作。）

---

**Review 签字**: A 站 halogen `qwen3.8-flash-next`（独立基座）· 2027-01-01 · **PASS-WITH-ISSUES**（5 findings 已处置）· 报告见 [../_review/2027-01-01_o188_step6.md](../_review/2027-01-01_o188_step6.md)
