"""agent 运行面判据的正反用例（O-188：MCP / settings permissions / 桥接 work_dir，2026-11-04）。

为什么要有它：这三条判据守的都是**此前完全不可见**的面 ——
  ① `~/.claude.json` 的 `mcpServers` 没有真值；
  ② `settings.json` 的 `permissions` 靠 (a) 的 sha256 **只能证明三站一样，不能证明没被一起放宽**；
  ③ 飞书桥接的 `work_dir` / `mode` / 白名单只能靠人读 config.toml 与运行中 argv。
判据若只会「绿」，等于给盲区盖绿灯地毯 ⇒ 本测试同时注入该红的形态：
  缺 server · 多 server · 同名换入口 · allow 漂移 · defaultMode 被加 · work_dir/mode 漂移 ·
  settings 层 MCP 放行未被 disallowed 覆盖。

★ **零写入**：全部是纯函数 + 合成数据，不读站上、不碰真文件。

用法（退出码 0 = 全过）：
    py tests\\test_mcp_truth.py
"""
import copy
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "ops"))
import rpc_stations as S                                 # noqa: E402

fails = []
total = 0


def chk(name, cond, extra=""):
    global total
    total += 1
    print(("PASS  " if cond else "FAIL  ") + name + ("   " + extra if extra else ""))
    if not cond:
        fails.append(name)


PERM_OK = {"allow": ["WebFetch", "mcp__fetch__fetch", "mcp__paper-search", "mcp__MCP_DOCKER"],
           "deny": [],
           "defaultMode": None}

DOC = {
    "claude": {"settings_permissions": PERM_OK},
    "stations": {
        "A": {"fetch": {"type": "stdio", "command": "/x/mcp-server-fetch"},
              "MCP_DOCKER": {"type": "stdio", "command": "docker"}},
        "B": {"fetch": {"type": "stdio", "command": "/x/mcp-server-fetch"},
              "paper-search": {"type": "stdio", "command": "/x/paper-search-mcp"}},
        "C": {"fetch": {"type": "stdio", "command": "/x/mcp-server-fetch"},
              "paper-search": {"type": "stdio", "command": "/y/paper-search-mcp"}},
    },
    "bridge": {
        "station": "B",
        "unit": "rpc-bridge",
        "config": "/home/u/.cc-connect/config.toml",
        "work_dir": "/home/u/work",
        "mode": "dontAsk",
        "allowed_tools": ["Read", "Grep", "Glob", "Bash", "Write", "Edit"],
        "disallowed_tools": ["WebSearch", "WebFetch", "mcp__fetch", "mcp__paper-search"],
        "mcp": {"policy": "deny", "why": "手机端是远程控制面"},
    },
}

PERM_DEF = dict(PERM_OK, defaultMode="default")          # O-188 U-3：显式 Manual
DOC_DEF = copy.deepcopy(DOC)
DOC_DEF["claude"]["settings_permissions"] = PERM_DEF

B_FACTS = {"fetch": {"type": "stdio", "command": "/x/mcp-server-fetch"},
           "paper-search": {"type": "stdio", "command": "/x/paper-search-mcp"}}

CFG_OK = "\n".join([
    "unit=present",
    "state=active",
    "conf=/home/u/.cc-connect/config.toml",
    'work_dir = "/home/u/work"',
    'mode = "dontAsk"',
    'allowed_tools = ["Read", "Grep", "Glob", "Bash", "Write", "Edit"]',
    'disallowed_tools = ["WebSearch", "WebFetch", "mcp__fetch", "mcp__paper-search"]',
])
PROC_IDLE = "2258470 1 cc-connect /usr/bin/cc-connect -config /home/u/.cc-connect/config.toml"
PROC_HEAD = "10 1 cc-connect /usr/bin/cc-connect\n99 10 claude "
ARGV_OK = ("--permission-mode dontAsk --allowedTools Read,Grep,Glob,Bash,Write,Edit "
           "--disallowedTools WebSearch,WebFetch,mcp__fetch,mcp__paper-search")


def cfg(allowed=None, unit="present", conf="/home/u/.cc-connect/config.toml",
        work_dir="/home/u/work", mode="dontAsk", disallowed=None, state="active"):
    if disallowed is None:
        disallowed = ["WebSearch", "WebFetch", "mcp__fetch", "mcp__paper-search"]
    rows = [f"unit={unit}", f"conf={conf}", f'work_dir = "{work_dir}"', f'mode = "{mode}"']
    if state is not None:
        rows.insert(1, f"state={state}")
    if allowed is not None:
        rows.append("allowed_tools = [" + ", ".join(f'"{x}"' for x in allowed) + "]")
        rows.append("disallowed_tools = [" + ", ".join(f'"{x}"' for x in disallowed) + "]")
    return "\n".join(rows)


def run_bridge(cfg_text, argv, doc=None, perm=None, proc_head=PROC_HEAD):
    """构造「active + 有 claude 子进程」的 facts，直调 validate_bridge_truth。"""
    facts = S._parse_bridge_facts(cfg_text, proc_head + argv)
    return S.validate_bridge_truth(doc or DOC, "B", facts, wrap(perm or PERM_OK))


def _opt(name, missing):
    """取 O-188 新增纯函数；旧实现缺该函数时返回占位函数（让用例 FAIL 而不是抛异常）。"""
    return getattr(S, name, None) or (lambda *a: missing)


_argv_tools = _opt("_argv_tools", "MISSING")
_dis_covers = _opt("_dis_covers", "MISSING")
_dis_matches = _opt("_dis_matches", "MISSING")


def wrap(perm):
    return S._parse_perm_facts(__import__("json").dumps(perm))


# ── 解析层 ───────────────────────────────────────────────────────────
chk("parse mcp: 合法 JSON", S._parse_mcp_facts('{"fetch":{"type":"stdio"}}') ==
    {"fetch": {"type": "stdio"}})
chk("parse mcp: 坏 JSON ⇒ None（判不了 ≠ 通过）", S._parse_mcp_facts("{oops") is None)
chk("parse bridge: 无 unit 行 ⇒ None", S._parse_bridge_facts("conf=/x", "") is None)
bf = S._parse_bridge_facts(CFG_OK, PROC_IDLE)
chk("parse bridge: work_dir/mode/白名单/进程齐", bf is not None and bf.get("unit") == "present"
    and bf.get("work_dir") == "/home/u/work" and bf.get("mode") == "dontAsk"
    and bf.get("allowed_tools") == DOC["bridge"]["allowed_tools"]
    and len(bf.get("proc") or []) == 1)

# ── MCP 真值：正向 + 该红的形态 ─────────────────────────────────────
d, w, i, n = S.validate_mcp_truth(DOC, "B", dict(B_FACTS))
chk("MCP 正向: B 站 2 项一致", not d and n == 2, f"detail={d}")
d, _, _, _ = S.validate_mcp_truth(DOC, "B", {"fetch": {"type": "stdio", "command": "/x/mcp-server-fetch"}})
chk("MCP 反例① 缺 server ⇒ FAIL", any("缺少" in x for x in d), f"detail={d}")
d, _, _, _ = S.validate_mcp_truth(DOC, "B", dict(B_FACTS, donsetch={"type": "stdio", "command": "donsetch"}))
chk("MCP 反例② 多未登记 server ⇒ FAIL", any("未登记" in x for x in d), f"detail={d}")
d, _, _, _ = S.validate_mcp_truth(DOC, "B", dict(B_FACTS, **{
    "paper-search": {"type": "stdio", "command": "/opt/wrong/paper-search-mcp"}}))
chk("MCP 反例③ 同名换入口 ⇒ FAIL", any("command" in x for x in d), f"detail={d}")

# ── settings permissions：正向 + 该红的形态 ─────────────────────────
d, _, i, n = S.validate_settings_permissions(DOC, "B", wrap(PERM_OK))
chk("perm 正向: allow/deny/defaultMode 一致", not d and n == 1, f"detail={d}")
d, _, _, _ = S.validate_settings_permissions(DOC, "B", wrap(dict(PERM_OK, allow=PERM_OK["allow"] + ["Bash"])))
chk("perm 反例① allow 被加项 ⇒ FAIL", any("allow" in x for x in d), f"detail={d}")
d, _, _, _ = S.validate_settings_permissions(DOC, "B", wrap(dict(PERM_OK, defaultMode="bypassPermissions")))
chk("perm 反例② 新增 defaultMode ⇒ FAIL", any("defaultMode" in x for x in d), f"detail={d}")
d, _, _, _ = S.validate_settings_permissions(DOC, "B", wrap(dict(PERM_OK, ask=["Bash"])))
chk("perm 反例③ 新增未登记键 ⇒ FAIL", any("未登记键" in x for x in d), f"detail={d}")

# ── 桥接：正向 + work_dir/mode/覆盖率/argv ──────────────────────────
d, w, i, n = S.validate_bridge_truth(DOC, "B", bf, wrap(PERM_OK))
chk("桥接正向: work_dir/mode/白名单 + settings 覆盖 + 空闲如实报", not d and n == 1
    and any("未取证" in x for x in i), f"detail={d} info={i}")
chk("桥接射程: A/C 不适用 ⇒ 不计入", S.validate_bridge_truth(DOC, "A", S._parse_bridge_facts(
    "unit=absent", ""))[3] == 0)
d, _, _, _ = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    cfg(["Read", "Grep", "Glob", "Bash"]), PROC_IDLE), wrap(PERM_OK))
chk("桥接反例① 白名单被削 ⇒ FAIL", any("allowed_tools" in x for x in d), f"detail={d}")
d, _, _, _ = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    cfg(DOC["bridge"]["allowed_tools"], work_dir="/home/u/other"), PROC_IDLE), wrap(PERM_OK))
chk("桥接反例② work_dir 漂移 ⇒ FAIL", any("work_dir" in x for x in d), f"detail={d}")
d, _, _, _ = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    cfg(DOC["bridge"]["allowed_tools"], mode="acceptEdits"), PROC_IDLE), wrap(PERM_OK))
chk("桥接反例③ mode 漂移 ⇒ FAIL", any(" mode " in x for x in d), f"detail={d}")
_nd = copy.deepcopy(DOC)
_nd["bridge"]["disallowed_tools"] = ["WebSearch", "WebFetch"]
bf_nd = S._parse_bridge_facts(CFG_OK, PROC_IDLE)
bf_nd["disallowed_tools"] = ["WebSearch", "WebFetch"]
d, _, _, _ = S.validate_bridge_truth(_nd, "B", bf_nd, wrap(PERM_OK))
chk("桥接反例④ settings 放行 MCP 未被 disallowed 覆盖 ⇒ FAIL",
    any("MCP deny 不成立" in x for x in d), f"detail={d}")
d, _, _, _ = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    cfg(DOC["bridge"]["allowed_tools"] + ["mcp__donsetch__web_search"]), PROC_IDLE), wrap(PERM_OK))
chk("桥接反例⑤ CLI 白名单放行 mcp__ ⇒ FAIL（deny 策略）", any("MCP 项" in x for x in d), f"detail={d}")
d, _, _, _ = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    CFG_OK, "10 1 cc-connect /usr/bin/cc-connect\n99 10 claude --permission-mode dontAsk "
            "--allowedTools Read,Grep,Glob,Bash"), wrap(PERM_OK))
chk("桥接反例⑥ 有会话且 argv 少了 Write/Edit ⇒ FAIL", any("argv" in x for x in d), f"detail={d}")

# ══ O-188 (2027-01-01)：state 四态 + argv 三旗标 + 覆盖语义 + defaultMode 显式 ══
AT = DOC["bridge"]["allowed_tools"]

# U1/U2 解析层：state 行
bf_i = S._parse_bridge_facts(cfg(AT, state="inactive"), PROC_IDLE)
chk("U1 parse bridge: state=inactive 行解析", bf_i.get("state") == "inactive",
    f"state={bf_i.get('state')!r}")
bf_n = S._parse_bridge_facts(
    "\n".join(x for x in CFG_OK.splitlines() if not x.startswith("state=")), PROC_IDLE)
chk("U2 parse bridge: 无 state= 行 ⇒ None（未知不冒充 inactive）", bf_n.get("state") is None,
    f"state={bf_n.get('state')!r}")

# U3–U7 纯函数：_argv_tools / _dis_covers / _dis_matches
chk("U3 _argv_tools: 未带该旗标 ⇒ []",
    _argv_tools("--model main --permission-mode dontAsk", "allowedTools") == [])
chk("U4 _argv_tools: 空格与等号两种形态均支持（逗号拆分）",
    _argv_tools("--allowedTools Read,Grep", "allowedTools") == ["Read", "Grep"]
    and _argv_tools("--allowedTools=Read,Grep", "allowedTools") == ["Read", "Grep"])
_u5 = [
    "--allowedTools Read --allowedTools Grep",
    "--allowedTools Read Grep",
    "--allowedTools=Read Grep",
    "--model main --allowedTools",
    "--allowedTools=",
    "--allowedTools= Read,Grep",
    "--allowedTools=,,",
]
chk("U5 _argv_tools: 重复/空格多 token/无值/空值/等号后空白/全空项 ⇒ None",
    all(_argv_tools(x, "allowedTools") is None for x in _u5),
    f"got={[_argv_tools(x, 'allowedTools') for x in _u5]}")
chk("U6 _dis_covers: 相等 / b__* 展开 / mcp__* 覆盖 / 无关项",
    _dis_covers("WebSearch", "WebSearch") is True
    and _dis_covers("mcp__fetch__fetch", "mcp__fetch") is True
    and _dis_covers("mcp__*", "mcp__fetch") is True
    and _dis_covers("Bash", "WebSearch") is False
    and _dis_covers("mcp__fetch", "mcp__paper-search") is False)
chk("U7 _dis_matches: b__* 可归因基线；mcp__* 不可归因（多出项判据）",
    _dis_matches("mcp__fetch__fetch", "mcp__fetch") is True
    and _dis_matches("mcp__*", "mcp__fetch") is False)

# U8–U13 (l) 状态四态
d, w, i, n = S.validate_bridge_truth(DOC, "B", bf_i, wrap(PERM_OK))
chk("U8 (l) state=inactive ⇒ info「未运行（state=inactive）」· 不进入 argv",
    not d and not w and any("未运行（state=inactive）" in x for x in i)
    and not any("argv 已复核" in x for x in i), f"d={d} w={w} i={i}")
_bad9 = []
for _st in ("deactivating", "activating"):
    d, w, i, n = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
        cfg(AT, state=_st), PROC_IDLE), wrap(PERM_OK))
    if d or w or not any(f"未运行（state={_st}）" in x for x in i):
        _bad9.append((_st, d, w, i))
chk("U9 (l) state=deactivating / activating ⇒ info「未运行（state=…）」", not _bad9, f"bad={_bad9}")
d, w, i, n = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    cfg(AT, state="failed"), PROC_IDLE), wrap(PERM_OK))
chk("U10 (l) state=failed ⇒ detail「failed 状态」", any("failed 状态" in x for x in d), f"d={d}")
d, w, i, n = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    cfg(AT, state=None), PROC_IDLE), wrap(PERM_OK))
chk("U11 (l) state 缺失 ⇒ warn「状态未取证/未知」· 不冒充 inactive/active",
    not d and any("状态未取证/未知" in x for x in w)
    and not any("未运行" in x for x in i), f"d={d} w={w} i={i}")
d, w, i, n = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    cfg(AT, state="unknown"), PROC_IDLE), wrap(PERM_OK))
chk("U12 (l) state=unknown（未知值）⇒ warn", not d and any("状态未取证/未知" in x for x in w),
    f"d={d} w={w}")
d, w, i, n = S.validate_bridge_truth(DOC, "B", S._parse_bridge_facts(
    cfg(AT), PROC_IDLE), wrap(PERM_OK))
chk("U13 (l) active 且无 claude 子进程 ⇒ info「空闲（state=active …」+ 未取证",
    not d and not w and any("空闲（state=active" in x for x in i)
    and any("未取证" in x for x in i), f"d={d} w={w} i={i}")

# U14–U22 (l) active 有子进程：argv 三旗标 + 覆盖语义 + 形态不支持
d, w, i, n = run_bridge(cfg(AT), ARGV_OK)
chk("U14 (l) active + argv 三旗标齐且一致 ⇒ 无 detail + info「已复核（allowed/mode/disallowed」",
    not d and not w and any("已复核（allowed/mode/disallowed" in x for x in i),
    f"d={d} w={w} i={i}")
d, w, i, n = run_bridge(cfg(AT), "--permission-mode dontAsk "
                        "--disallowedTools WebSearch,WebFetch,mcp__fetch,mcp__paper-search")
chk("U15 (l) argv 缺 --allowedTools ⇒ detail「未带 --allowedTools」· info 不含已复核",
    any("未带 --allowedTools" in x for x in d)
    and not any("已复核" in x for x in i), f"d={d} i={i}")
d, w, i, n = run_bridge(cfg(AT), "--allowedTools Read,Grep,Glob,Bash,Write,Edit "
                        "--disallowedTools WebSearch,WebFetch,mcp__fetch,mcp__paper-search")
chk("U16 (l) argv 缺 --permission-mode ⇒ detail「未带 --permission-mode」· info 不含已复核",
    any("未带 --permission-mode" in x for x in d)
    and not any("已复核" in x for x in i), f"d={d} i={i}")
d, w, i, n = run_bridge(cfg(AT), "--permission-mode dontAsk "
                        "--allowedTools Read,Grep,Glob,Bash,Write,Edit")
chk("U17 (l) argv 缺 --disallowedTools ⇒ detail「未带 --disallowedTools」· info 不含已复核",
    any("未带 --disallowedTools" in x for x in d)
    and not any("已复核" in x for x in i), f"d={d} i={i}")
d, w, i, n = run_bridge(cfg(AT), "--permission-mode dontAsk "
                        "--allowedTools Read,Grep,Glob,Bash,Write,Edit "
                        "--disallowedTools WebSearch,WebFetch,mcp__fetch")
chk("U18 (l) argv --disallowedTools 未覆盖基线项 ⇒ detail「未覆盖基线项」",
    any("未覆盖基线项" in x and "mcp__paper-search" in x for x in d), f"d={d}")
d, w, i, n = run_bridge(cfg(AT), "--permission-mode dontAsk "
                        "--allowedTools Read,Grep,Glob,Bash,Write,Edit "
                        "--disallowedTools WebSearch,WebFetch,mcp__fetch__fetch,mcp__paper-search")
chk("U19 (l) argv mcp__fetch__fetch 覆盖基线 mcp__fetch ⇒ 通过（无 detail）",
    not d and any("已复核" in x for x in i), f"d={d} i={i}")
d, w, i, n = run_bridge(cfg(AT), "--permission-mode dontAsk "
                        "--allowedTools Read,Grep,Glob,Bash,Write,Edit "
                        "--disallowedTools WebSearch,WebFetch,mcp__*")
chk("U20 (l) argv 用 mcp__* 通配（比真值更宽）⇒ 覆盖成立但报「含基线外项」",
    any("含基线外项" in x and "mcp__*" in x for x in d)
    and not any("未覆盖基线项" in x for x in d), f"d={d}")
d, w, i, n = run_bridge(cfg(AT), "--permission-mode dontAsk "
                        "--allowedTools Read,Grep,Glob,Bash,Write,Edit "
                        "--disallowedTools WebSearch,WebFetch,mcp__fetch,mcp__paper-search,Bash")
chk("U21 (l) argv --disallowedTools 含基线外项 ⇒ detail「含基线外项」",
    any("含基线外项" in x and "Bash" in x for x in d), f"d={d}")
_u22 = [
    "--permission-mode dontAsk --allowedTools Read --allowedTools Grep "
    "--disallowedTools WebSearch,WebFetch,mcp__fetch,mcp__paper-search",
    "--permission-mode dontAsk --allowedTools Read Grep "
    "--disallowedTools WebSearch,WebFetch,mcp__fetch,mcp__paper-search",
    "--permission-mode default,acceptEdits --allowedTools Read,Grep,Glob,Bash,Write,Edit "
    "--disallowedTools WebSearch,WebFetch,mcp__fetch,mcp__paper-search",
]
_bad22 = []
for _a in _u22:
    d, w, i, n = run_bridge(cfg(AT), _a)
    if not any("形态不支持" in x for x in d) or any("已复核" in x for x in i):
        _bad22.append((_a, d, i))
chk("U22 (l) argv 形态不支持（重复 flag / 空格多 token / mode 多值）⇒ detail「形态不支持」· 无已复核",
    not _bad22, f"bad={_bad22}")

# U23–U27 (k) defaultMode 显式 "default" 真值
d, _, i, n = S.validate_settings_permissions(DOC_DEF, "B", wrap(PERM_DEF))
chk("U23 (k) 真值 defaultMode=default 正向 ⇒ info 含「defaultMode default」",
    not d and any("defaultMode default" in x for x in i), f"d={d} i={i}")
d, _, _, _ = S.validate_settings_permissions(DOC_DEF, "B", wrap({"allow": PERM_OK["allow"], "deny": []}))
chk("U24 (k) 真值 defaultMode=default 但站上缺该键 ⇒ detail 含 defaultMode",
    any("defaultMode" in x for x in d), f"d={d}")
d, _, _, _ = S.validate_settings_permissions(DOC_DEF, "B", wrap(dict(PERM_DEF, defaultMode="bypassPermissions")))
chk("U25 (k) 站上 defaultMode=bypassPermissions ⇒ detail 含 defaultMode",
    any("defaultMode" in x for x in d), f"d={d}")
d, _, _, _ = S.validate_settings_permissions(DOC_DEF, "B", wrap(dict(PERM_DEF, ask=["Bash"])))
chk("U26 (k) 真值含 defaultMode 时新增未登记键 ask ⇒ detail「未登记键」",
    any("未登记键" in x for x in d), f"d={d}")
d, w, i, n = run_bridge(cfg(AT), "", doc=DOC_DEF, perm=PERM_DEF, proc_head=PROC_IDLE)
chk("U27 (l) 正向（DOC_DEF + active 空闲）⇒ detail/warn 空 · n=1 · info 含 defaultMode 无涉",
    not d and not w and n == 1 and any("空闲（state=active" in x for x in i),
    f"d={d} w={w} i={i}")

# ══ O-204 (2027-01-01)：opencode 通道权限面（全局 permissions + agents.readonly） ══
import json as _json
import yaml as _yaml

OC_PERM = [
    {"action": "*", "resource": "*", "effect": "allow"},
    {"action": "read", "resource": "*.env", "effect": "ask"},
    {"action": "read", "resource": "*.env.*", "effect": "ask"},
    {"action": "read", "resource": "*.env.example", "effect": "allow"},
    {"action": "external_directory", "resource": "*", "effect": "deny"},
]
OC_RO = [
    {"action": "*", "resource": "*", "effect": "deny"},
    {"action": "read", "resource": "*", "effect": "allow"},
    {"action": "glob", "resource": "*", "effect": "allow"},
    {"action": "grep", "resource": "*", "effect": "allow"},
    {"action": "read", "resource": "*.env", "effect": "ask"},
    {"action": "read", "resource": "*.env.*", "effect": "ask"},
    {"action": "read", "resource": "*.env.example", "effect": "allow"},
]
DOC_OC = {"opencode": {"permissions": OC_PERM,
                       "readonly_agent": {"id": "readonly", "mode": "primary", "permissions": OC_RO}}}
OC_FACTS = {
    "permissions": OC_PERM,
    "agents": {"readonly": {"description": "x", "mode": "primary", "permissions": OC_RO}},
    "deprecated_permission": False,
    "deprecated_agent": False,
}


def ocfacts(**kw):
    f = copy.deepcopy(OC_FACTS)
    f.update(kw)
    return f


def ocval(doc=None, facts=None, station="A"):
    fn = getattr(S, "validate_opencode_permissions", None)
    if fn is None:
        return [], ["MISSING validate_opencode_permissions"], [], 0
    return fn(doc if doc is not None else DOC_OC, station, facts)


def ocparse(raw):
    fn = getattr(S, "_parse_ocperm_facts", None)
    return None if fn is None else fn(raw)


# V1/V2 解析层
_ocp = ocparse(_json.dumps(OC_FACTS))
chk("V1 parse ocperm: 合法 JSON ⇒ dict 且 permissions 保留顺序",
    isinstance(_ocp, dict) and _ocp.get("permissions") == OC_PERM)
chk("V2 parse ocperm: 空/坏 JSON ⇒ None；带前导警告行仍取 `{` 开头行",
    ocparse("") is None and ocparse("{oops") is None
    and isinstance(ocparse('some ssh warning\n{"permissions": null}'), dict))

# V3 正向
d, w, i, n = ocval(facts=ocfacts())
chk("V3 (oc) 正向: permissions + agents.readonly 与真值一致 ⇒ 无 detail/warn · n=1 · info 一致",
    not d and not w and n == 1 and any("与基线一致" in x for x in i), f"d={d} w={w} i={i}")

# V4 缺 permissions 键
d, _, _, _ = ocval(facts=ocfacts(permissions=None))
chk("V4 (oc) 缺 permissions 键 ⇒ detail「缺 permissions 键」",
    any("缺 permissions 键" in x for x in d), f"d={d}")

# V5 顺序敏感（*/* allow 移到 .env ask 之后）
_oc_bad_order = [OC_PERM[1], OC_PERM[2], OC_PERM[3], OC_PERM[0], OC_PERM[4]]
d, _, _, _ = ocval(facts=ocfacts(permissions=_oc_bad_order))
chk("V5 (oc) permissions 顺序被换（*/* allow 在 .env ask 后）⇒ detail「≠ 基线」",
    any("≠ 基线" in x for x in d), f"d={d}")

# V6 多/少一条
d, _, _, _ = ocval(facts=ocfacts(permissions=OC_PERM + [{"action": "shell", "resource": "*", "effect": "allow"}]))
chk("V6 (oc) permissions 多一条 ⇒ detail「≠ 基线」", any("≠ 基线" in x for x in d), f"d={d}")
d, _, _, _ = ocval(facts=ocfacts(permissions=OC_PERM[:-1]))
chk("V6b (oc) permissions 少一条 ⇒ detail「≠ 基线」", any("≠ 基线" in x for x in d), f"d={d}")

# V7 形态非法（非 list / 缺键 / 多键 / 非字符串）
_oc_shape_bad = [
    "not-a-list",
    [{"action": "*", "resource": "*"}],
    [{"action": "*", "resource": "*", "effect": "allow", "extra": 1}],
    [{"action": "*", "resource": "*", "effect": 1}],
    [42],
]
_bad7 = []
for _b in _oc_shape_bad:
    try:
        d, _, _, _ = ocval(facts=ocfacts(permissions=_b))
        if not any("≠ 基线" in x for x in d):
            _bad7.append((_b, d))
    except Exception as e:
        _bad7.append((_b, f"EXC {type(e).__name__}: {e}"))
chk("V7 (oc) permissions 形态非法（非 list/缺键/多键/非字符串/非 dict）⇒ detail 且不抛异常",
    not _bad7, f"bad={_bad7}")

# V8 deprecated 键
d, _, _, _ = ocval(facts=ocfacts(deprecated_permission=True))
chk("V8 (oc) deprecated 键 permission ⇒ detail「deprecated」",
    any("deprecated" in x for x in d), f"d={d}")
d, _, _, _ = ocval(facts=ocfacts(deprecated_agent=True))
chk("V8b (oc) deprecated 键 agent ⇒ detail「deprecated」",
    any("deprecated" in x for x in d), f"d={d}")

# V9/V10 agents 缺 / 多
d, _, _, _ = ocval(facts=ocfacts(agents={}))
chk("V9 (oc) agents 缺 readonly ⇒ detail「缺 agents.readonly」",
    any("缺 agents.readonly" in x for x in d), f"d={d}")
_oc_agents_extra = copy.deepcopy(OC_FACTS["agents"])
_oc_agents_extra["evil"] = {"mode": "primary", "permissions": []}
d, _, _, _ = ocval(facts=ocfacts(agents=_oc_agents_extra))
chk("V10 (oc) agents 多未登记条目 ⇒ detail「未登记条目」",
    any("未登记条目" in x and "evil" in x for x in d), f"d={d}")

# V11 mode / permissions 漂移
_oc_ag_mode = copy.deepcopy(OC_FACTS["agents"])
_oc_ag_mode["readonly"]["mode"] = "subagent"
d, _, _, _ = ocval(facts=ocfacts(agents=_oc_ag_mode))
chk("V11 (oc) readonly mode 漂移 ⇒ detail「mode」", any("mode" in x for x in d), f"d={d}")
_oc_ag_perm = copy.deepcopy(OC_FACTS["agents"])
_oc_ag_perm["readonly"]["permissions"] = OC_RO[1:]      # 删 */* deny
d, _, _, _ = ocval(facts=ocfacts(agents=_oc_ag_perm))
chk("V11b (oc) readonly permissions 漂移（删 */* deny）⇒ detail「≠ 基线」",
    any("≠ 基线" in x for x in d), f"d={d}")
_oc_ag_perm2 = copy.deepcopy(OC_FACTS["agents"])
_oc_ag_perm2["readonly"]["permissions"] = [OC_RO[1], OC_RO[0]] + OC_RO[2:]
d, _, _, _ = ocval(facts=ocfacts(agents=_oc_ag_perm2))
chk("V11c (oc) readonly permissions 顺序被换（*/* deny 不在首位）⇒ detail「≠ 基线」",
    any("≠ 基线" in x for x in d), f"d={d}")

# V12 readonly 多未登记键
_oc_ag_extra = copy.deepcopy(OC_FACTS["agents"])
_oc_ag_extra["readonly"]["disabled"] = True
d, _, _, _ = ocval(facts=ocfacts(agents=_oc_ag_extra))
chk("V12 (oc) readonly 对象多未登记键 disabled ⇒ detail「未登记键」",
    any("未登记键" in x for x in d), f"d={d}")

# V13 真值缺失 / facts None ⇒ warn n=0
d, w, i, n = ocval(doc={}, facts=ocfacts())
chk("V13 (oc) 真值缺 opencode.permissions/readonly_agent ⇒ warn · n=0",
    not d and any("未登记" in x for x in w) and n == 0, f"d={d} w={w} n={n}")
d, w, i, n = ocval(facts=None)
chk("V13b (oc) facts=None ⇒ warn「未取证」· n=0",
    not d and any("未取证" in x for x in w) and n == 0, f"d={d} w={w} n={n}")

# V14 形态非法：readonly permissions 非 list
_oc_ag_bad = copy.deepcopy(OC_FACTS["agents"])
_oc_ag_bad["readonly"]["permissions"] = "nope"
d, _, _, _ = ocval(facts=ocfacts(agents=_oc_ag_bad))
chk("V14 (oc) readonly permissions 非 list ⇒ detail 且不抛异常",
    any("≠ 基线" in x for x in d), f"d={d}")

# V15 agents / readonly 非 dict
d, _, _, _ = ocval(facts=ocfacts(agents=["x"]))
chk("V15 (oc) agents 非对象 ⇒ detail「agents 不是对象」",
    any("agents 不是对象" in x for x in d), f"d={d}")
d, _, _, _ = ocval(facts=ocfacts(agents={"readonly": "nope"}))
chk("V15b (oc) agents.readonly 非对象 ⇒ detail「缺 agents.readonly 定义」",
    any("缺 agents.readonly" in x for x in d), f"d={d}")

# V17 真值 readonly_agent.id 必须为 readonly（wrapper 硬编码 --agent readonly）
_oc_doc_badid = copy.deepcopy(DOC_OC)
_oc_doc_badid["opencode"]["readonly_agent"]["id"] = "foo"
d, w, i, n = ocval(doc=_oc_doc_badid, facts=ocfacts())
chk("V17 (oc) 真值 readonly_agent.id ≠ readonly ⇒ warn · n=0",
    not d and any("必须为 readonly" in x for x in w) and n == 0, f"d={d} w={w} n={n}")

# V16 YAML 规则列表顺序保真（不得排序/集合化）
_yd = _yaml.safe_load("permissions:\n"
                      "  - {action: '*', resource: '*', effect: allow}\n"
                      "  - {action: read, resource: '*.env', effect: ask}\n")
chk("V16 YAML 规则列表顺序保真", [r["resource"] for r in _yd["permissions"]] == ["*", "*.env"])

print()
print(f"RESULT: {total - len(fails)}/{total} passed" + (f" · FAILED: {fails}" if fails else ""))
sys.exit(1 if fails else 0)
