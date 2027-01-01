#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""agent 运行面判据（O-188；2027-01-01 从 `rpc_stations.py` 整段拆出，行为不变）：MCP server / claude settings 权限 / 飞书桥接（含运行中 argv 复核）。

为什么单列模块：
  · `rpc_stations.py` 有 ≤3000 行硬门禁（tests/test_rpc_check_modules.py）；O-188 增补前已恰为 3000 行
    ⇒ 运行面判据整体外迁，`rpc_stations.py` 只 `from rpc_agent_runtime import …` 重导出（名字仍可达，调用方/单测零改动）。
  · 三者同属「agent 运行面真值 ↔ 站上实况」对账（真值 = inventory/agent-runtime.yaml），纯函数、无 IO ⇒ 可离线正反夹测。

判据入口（由 `rpc_stations.check_stations` 的 (j)/(k)/(l) 段调用）：
  validate_mcp_truth / validate_settings_permissions / validate_bridge_truth
  + 解析器 `_parse_mcp_facts` / `_parse_perm_facts` / `_parse_bridge_facts` 与纯函数 `_argv_tools` / `_dis_covers` / `_dis_matches`。
"""
import json
import re


# ── MCP 真值 / 桥接权限面判据（纯函数，便于正反注入；2026-11-04）──────────────
def _parse_mcp_facts(raw):
    """站上 `[mcp]` 段的一行 JSON → {name: {...}}。空/坏 ⇒ None（判不了 ≠ 通过）。"""
    txt = (raw or "").strip()
    if not txt:
        return None
    try:
        data = json.loads(txt.splitlines()[0])
    except Exception:
        return None
    return data if isinstance(data, dict) else None


def _parse_perm_facts(raw):
    """站上 `[perm]` 段的一行 JSON（settings.json 的 `.permissions`）→ dict；坏 ⇒ None。"""
    txt = (raw or "").strip()
    if not txt:
        return None
    try:
        data = json.loads(txt.splitlines()[0])
    except Exception:
        return None
    return data if isinstance(data, dict) else None


def _parse_bridge_facts(cfg_raw, proc_raw):
    """把 `[bcfg]` / `[bproc]` 两段解析成 dict；没有 `unit=` 行 ⇒ None。

    `[bcfg]` 行形态：`unit=present|absent` / `state=<systemctl is-active>` / `conf=<path>` /
    `allowed_tools = [...]`（TOML 数组与 JSON 数组字面同形，故可直接 `json.loads`；
    解析失败记 None＝缺键）。`state` 缺失/空值记 None＝未知（不冒充 inactive/active，O-188）。
    """
    facts = {"unit": None, "conf": "", "state": None, "proc": []}
    for line in (cfg_raw or "").splitlines():
        s = line.strip()
        if not s:
            continue
        if s.startswith("unit="):
            facts["unit"] = s.split("=", 1)[1].strip()
            continue
        if s.startswith("conf="):
            facts["conf"] = s.split("=", 1)[1].strip()
            continue
        if s.startswith("state="):
            facts["state"] = s.split("=", 1)[1].strip() or None
            continue
        if "=" in s:
            k = s.split("=", 1)[0].strip()
            if k in ("allowed_tools", "disallowed_tools", "permission_mode", "reset_on_idle_mins",
                     "work_dir", "mode"):
                v = s.split("=", 1)[1].strip()
                if v.startswith("["):
                    try:
                        facts[k] = json.loads(v)
                    except Exception:
                        facts[k] = None
                else:
                    facts[k] = v.strip('"')
    for line in (proc_raw or "").splitlines():
        f = line.split(None, 3)
        if len(f) >= 3 and f[0].isdigit():
            facts["proc"].append({"pid": f[0], "ppid": f[1], "comm": f[2],
                                  "args": f[3] if len(f) > 3 else ""})
    return facts if facts["unit"] is not None else None


def validate_mcp_truth(doc, station, facts):
    """单站 MCP 集合 ↔ inventory/agent-runtime.yaml 的 `stations` 段。返回 (d, w, i, n)。

    判据只比 **name / type / command**（刻意不比 args：fetch 的 UA 等调参会变，
    逐字比对必误报；要防的是「同名不同入口」，例：paper-search 三站分别为
    Docker 网关 / `~/.local/bin` / 专用 venv）。
    """
    detail, warn, info = [], [], []
    exp = ((doc.get("stations") or {}).get(station) or {})
    if facts is None:
        return [], [f"{station} 站无法读取 ~/.claude.json 的 mcpServers —— MCP 面未取证"], [], 0
    if not exp:
        return [], [f"inventory/agent-runtime.yaml 未登记 {station} 站的 MCP 基线 —— 判不了 ≠ 通过"], [], 0
    checked = len(exp)
    for name, meta in sorted(exp.items()):
        meta = meta if isinstance(meta, dict) else {}
        got = facts.get(name)
        if got is None:
            detail.append(f"{station} 站缺少已登记 MCP server {name!r} —— 站上被删或 inventory 过期")
            continue
        got = got if isinstance(got, dict) else {}
        etype = str(meta.get("type") or "stdio")
        gtype = str(got.get("type") or "stdio")
        if gtype != etype:
            detail.append(f"{station} 站 MCP {name!r} 传输类型 {gtype} ≠ 基线 {etype}")
        ecmd, gcmd = meta.get("command"), got.get("command")
        if ecmd and str(gcmd or "") != str(ecmd):
            detail.append(f"{station} 站 MCP {name!r} command {gcmd or '(空)'} ≠ 基线 {ecmd}")
    extra = sorted(set(facts) - set(exp))
    if extra:
        detail.append(f"{station} 站有未登记 MCP server: {', '.join(extra)} —— "
                      f"新装/新加必须先登记 inventory/agent-runtime.yaml")
    if not detail:
        info.append(f"{station} 站 MCP {checked} 项与基线一致: {', '.join(sorted(exp))}")
    return detail, warn, info, checked


def validate_settings_permissions(doc, station, facts):
    """单站 `settings.json` 的 `.permissions` ↔ `claude.settings_permissions`。

    为什么这条**不能**只靠 (a) 的 sha256：三站逐字节同构时，**一起**加
    `defaultMode: bypassPermissions` 或 `allow: ["mcp__*"]` 仍然全绿 ⇒ 必须判语义。
    期望 `defaultMode: null` 表示该键**必须不存在**；出现任何未登记键（如 `ask`）即 FAIL。
    """
    exp = ((doc.get("claude") or {}).get("settings_permissions") or {})
    if not exp:
        return [], [f"inventory/agent-runtime.yaml 未登记 claude.settings_permissions —— "
                    f"判不了 ≠ 通过"], [], 0
    if facts is None:
        return [], [f"{station} 站无法读取 settings.json 的 permissions —— 权限面未取证"], [], 0
    detail, info = [], []
    exp_allow = sorted(str(x) for x in (exp.get("allow") or []))
    got_allow = sorted(str(x) for x in (facts.get("allow") or []))
    if got_allow != exp_allow:
        detail.append(f"{station} 站 permissions.allow = {got_allow} ≠ 基线 {exp_allow} "
                      f"（改 settings.json 须同步 inventory/agent-runtime.yaml）")
    exp_deny = sorted(str(x) for x in (exp.get("deny") or []))
    got_deny = sorted(str(x) for x in (facts.get("deny") or []))
    if got_deny != exp_deny:
        detail.append(f"{station} 站 permissions.deny = {got_deny} ≠ 基线 {exp_deny}")
    exp_mode = exp.get("defaultMode")
    got_mode = facts.get("defaultMode")
    if exp_mode is None:
        if got_mode is not None:
            detail.append(f"{station} 站 permissions.defaultMode = {got_mode!r}，基线为**未声明** "
                          f"—— 新增默认模式会改全局行为（例 bypassPermissions）")
    elif str(got_mode) != str(exp_mode):
        detail.append(f"{station} 站 permissions.defaultMode = {got_mode!r} ≠ 基线 {exp_mode!r}")
    extra = sorted(set(facts) - {"allow", "deny", "defaultMode"})
    if extra:
        detail.append(f"{station} 站 permissions 有未登记键 {extra} —— 新权限面必须先登记再启用")
    if not detail:
        mode_desc = "未声明" if exp_mode is None else str(exp_mode)
        info.append(f"{station} 站 settings permissions 与基线一致"
                    f"（allow {len(exp_allow)} 项 · deny {len(exp_deny)} · defaultMode {mode_desc}）")
    return detail, [], info, 1


def _mcp_rule_server(rule):
    """`mcp__fetch__fetch` → `fetch`；`mcp__paper-search` → `paper-search`。非法形态返回空串。"""
    parts = str(rule or "").split("__")
    return parts[1] if len(parts) >= 2 and parts[1] else ""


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


def validate_bridge_truth(doc, station, facts, settings_facts=None):
    """单站飞书桥接权限面 ↔ inventory/agent-runtime.yaml 的 `bridge` 段。

    判据四半：① config 的 `work_dir` / `mode` / 两套白名单必须与基线一致；
    ② ★ **settings 层的 MCP 放行必须被 `disallowed_tools` 覆盖** —— `--allowedTools` 只加白、
    不排除，settings 的 `permissions.allow` 里若有 `mcp__*`，单靠桥接白名单**不能**保证 deny；
    ③ 按 `state` 分报（O-188）：failed⇒detail / inactive·deactivating·activating⇒info /
    未知或缺失⇒warn（不假定 active）/ active 且有 claude 子进程时用 argv 复核三项
    （`--allowedTools` / `--permission-mode` / `--disallowedTools`，后者按覆盖语义）；
    ④ active 空闲时如实报「runtime argv 未取证」。
    """
    br = doc.get("bridge") or {}
    if not br or str(br.get("station")) != station:
        return [], [], [], 0
    detail, warn, info = [], [], []
    if facts is None:
        return [], [f"{station} 站桥接采集段缺失 —— 权限面未取证（判不了 ≠ 通过）"], [], 0
    if str(facts.get("unit")) != "present":
        return ([f"{station} 站 {br.get('unit')} unit 不存在 —— 服务被删/改名/换机，"
                 f"桥接权限面无法对账"], [], [], 1)
    conf = str(facts.get("conf") or "")
    if conf != str(br.get("config")):
        detail.append(f"{station} 站桥接 config 路径 {conf or '(空)'} ≠ 基线 {br.get('config')}")
    for key in ("work_dir", "mode"):
        exp, got = br.get(key), facts.get(key)
        if got is None:
            detail.append(f"{station} 站 config 缺 {key}（基线 {exp}）—— 缺键等于把默认值交给 cc-connect")
        elif str(got) != str(exp):
            detail.append(f"{station} 站桥接 {key} = {got} ≠ 基线 {exp}")

    def _cmp(key):
        exp = [str(x) for x in (br.get(key) or [])]
        got = facts.get(key)
        if got is None:
            detail.append(f"{station} 站 config 缺或不可解析 {key}（基线 {exp}）—— "
                          f"缺键等于把默认值交给 cc-connect")
        elif sorted(str(x) for x in got) != sorted(exp):
            detail.append(f"{station} 站桥接 {key} = {got} ≠ 基线 {exp} "
                          f"（改配置须同步 inventory/agent-runtime.yaml + ADR-0015）")

    _cmp("allowed_tools")
    _cmp("disallowed_tools")
    policy = str((br.get("mcp") or {}).get("policy") or "deny")
    why = str((br.get("mcp") or {}).get("why") or "—")
    allowed = [str(x) for x in (facts.get("allowed_tools") or [])]
    wild = [t for t in allowed if t.startswith("mcp__")]
    if policy == "deny" and wild:
        detail.append(f"{station} 站桥接 allowed_tools 含 MCP 项 {wild}，但基线策略 = deny（{why}）"
                      f" —— 确需放行只能按 mcp__server__tool 具体名，并同步 ADR-0015")
    elif policy != "deny" and wild:
        info.append(f"{station} 站桥接放行 MCP 项 {wild}（已登记策略 = {policy}）")

    # ★ settings 层放行 vs 桥接排除：只统计**本站在装的** server（settings.json 三站同构，
    #   会带着本站不存在的 server 条目）。MCP_DOCKER 不在 B 站 ⇒ 不要求 deny。
    if settings_facts:
        present = set(((doc.get("stations") or {}).get(station) or {}))
        dis = {str(x) for x in (facts.get("disallowed_tools") or [])}
        for rule in (settings_facts.get("allow") or []):
            rule = str(rule)
            if not rule.startswith("mcp__"):
                continue
            srv = _mcp_rule_server(rule)
            if not srv or srv not in present:
                continue
            if f"mcp__{srv}" not in dis and rule not in dis:
                detail.append(f"{station} 站 settings allow 放行了 {rule}，但桥接 disallowed_tools "
                              f"未覆盖 mcp__{srv} ⇒ **MCP deny 不成立**"
                              f"（--allowedTools 只加白、不排除）")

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
            n_det0 = len(detail)             # 仅当三项 argv 校验均未产生 detail 才报「已复核」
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
                detail.append(f"{station} 站运行时 --permission-mode = {got_pm[0]} "
                              f"≠ 基线 {br.get('mode')}")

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
    if not detail:
        info.append(f"{station} 站桥接权限面与基线一致"
                    f"（work_dir/mode/白名单 + MCP 策略 {policy}）")
    return detail, warn, info, 1


# ── opencode 通道权限面判据（O-204；2027-01-01）──────────────────────────────
def _parse_ocperm_facts(raw):
    """站上 `[ocperm]` 段 → dict；空/坏 JSON ⇒ None（未取证，不冒充通过）。

    遍历非空行，取**最后一行以 `{` 开头**的行做 json.loads（避开 ssh 警告/横幅行；
    `[ocperm]` 段体只含 jq 输出，取最后一行防前导噪声）；非 dict ⇒ None。
    """
    cand = None
    for line in (raw or "").splitlines():
        s = line.strip()
        if s and s.startswith("{"):
            cand = s
    if cand is None:
        return None
    try:
        data = json.loads(cand)
    except Exception:
        return None
    return data if isinstance(data, dict) else None


def _oc_rules_norm(rules):
    """有序规则集规范化 → [(action, resource, effect), ...]；形态不合法 ⇒ None。

    每项必须为 dict，键集**恰为** {action, resource, effect} 且三值均为 str；
    列表顺序保留（禁止排序/集合化）。
    """
    if not isinstance(rules, list):
        return None
    out = []
    for r in rules:
        if not isinstance(r, dict) or set(r) != {"action", "resource", "effect"}:
            return None
        a, res, e = r.get("action"), r.get("resource"), r.get("effect")
        if not (isinstance(a, str) and isinstance(res, str) and isinstance(e, str)):
            return None
        out.append((a, res, e))
    return out


def _oc_rules_equal(got, exp):
    """有序规则集比较 → (bool, why)；任一侧形态非法一律不等（不抛异常）。"""
    ng, ne = _oc_rules_norm(got), _oc_rules_norm(exp)
    if ng is None or ne is None:
        return False, "形态非法"
    if len(ng) != len(ne):
        return False, f"条数 {len(ng)}≠{len(ne)}"
    for i, (a, b) in enumerate(zip(ng, ne)):
        if a != b:
            return False, f"首个差异在第 {i} 项（got={a} vs exp={b}）"
    return True, "ok"


def validate_opencode_permissions(doc, station, facts):
    """单站 opencode.jsonc 权限面 ↔ inventory/agent-runtime.yaml 的 `opencode` 段（O-204）。

    严格口径（DESIGN §3.4/§4.4）：
      · permissions / agents.<id>.permissions 按**有序**列表逐项比较；
      · agents 键集仅允许 {readonly_agent.id}；agent 对象键集仅允许 {description, mode, permissions}；
      · deprecated 键 permission/agent 出现即 detail；
      · 真值缺失或 facts None ⇒ warn（判不了 ≠ 通过），n=0；真值与 facts 均可用 ⇒ n=1。
    """
    exp = (doc.get("opencode") or {})
    exp_rules = exp.get("permissions")
    exp_ag = exp.get("readonly_agent") or {}
    aid = str(exp_ag.get("id") or "")
    if exp_rules is None or not aid or exp_ag.get("permissions") is None:
        return [], ["inventory/agent-runtime.yaml 未登记 opencode.permissions/readonly_agent —— "
                    "判不了 ≠ 通过"], [], 0
    if aid != "readonly":
        return [], [f"inventory/agent-runtime.yaml 的 opencode.readonly_agent.id = {aid!r} ≠ 'readonly'"
                    f" —— wrapper 硬编码 `--agent readonly`，真值 id 必须为 readonly"], [], 0
    if facts is None:
        return [], [f"{station} 站无法读取 opencode.jsonc 的 permissions/agents —— 权限面未取证"], [], 0
    detail, info = [], []
    if facts.get("deprecated_permission") or facts.get("deprecated_agent"):
        detail.append(f"{station} 站 opencode.jsonc 仍含 deprecated 键（permission/agent）—— "
                      f"V2 应使用 permissions/agents")
    got_rules = facts.get("permissions")
    if got_rules is None:
        detail.append(f"{station} 站 opencode.jsonc 缺 permissions 键 —— "
                      f"引擎默认 */* allow，权限面未显式化")
    else:
        ok, why = _oc_rules_equal(got_rules, exp_rules)
        if not ok:
            detail.append(f"{station} 站 opencode permissions ≠ 基线（{why}）")
    agents = facts.get("agents")
    if not isinstance(agents, dict):
        detail.append(f"{station} 站 opencode.jsonc 的 agents 不是对象"
                      f"（缺 agents.{aid} 定义 —— readonly 卡需要 --agent {aid}）")
    else:
        extra = sorted(set(agents) - {aid})
        if extra:
            detail.append(f"{station} 站 opencode agents 含未登记条目 {extra} —— "
                          f"新 agent 必须先登记再启用")
        ag = agents.get(aid)
        if not isinstance(ag, dict):
            detail.append(f"{station} 站 opencode.jsonc 缺 agents.{aid} 定义"
                          f"（readonly 卡需要 --agent {aid}）")
        else:
            extra_k = sorted(set(ag) - {"description", "mode", "permissions"})
            if extra_k:
                detail.append(f"{station} 站 agents.{aid} 含未登记键 {extra_k}")
            if str(ag.get("mode") or "") != str(exp_ag.get("mode") or ""):
                detail.append(f"{station} 站 agents.{aid}.mode = {ag.get('mode')!r} "
                              f"≠ 基线 {exp_ag.get('mode')!r}")
            ok2, why2 = _oc_rules_equal(ag.get("permissions"), exp_ag.get("permissions"))
            if not ok2:
                detail.append(f"{station} 站 agents.{aid}.permissions ≠ 基线（{why2}）")
    if not detail:
        info.append(f"{station} 站 opencode 权限面与基线一致"
                    f"（permissions {len(exp_rules)} 条 · agents.{aid} "
                    f"{len(exp_ag.get('permissions') or [])} 条）")
    return detail, [], info, 1
