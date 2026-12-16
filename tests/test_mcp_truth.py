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

B_FACTS = {"fetch": {"type": "stdio", "command": "/x/mcp-server-fetch"},
           "paper-search": {"type": "stdio", "command": "/x/paper-search-mcp"}}

CFG_OK = "\n".join([
    "unit=present",
    "conf=/home/u/.cc-connect/config.toml",
    'work_dir = "/home/u/work"',
    'mode = "dontAsk"',
    'allowed_tools = ["Read", "Grep", "Glob", "Bash", "Write", "Edit"]',
    'disallowed_tools = ["WebSearch", "WebFetch", "mcp__fetch", "mcp__paper-search"]',
])
PROC_IDLE = "2258470 1 cc-connect /usr/bin/cc-connect -config /home/u/.cc-connect/config.toml"


def cfg(allowed=None, unit="present", conf="/home/u/.cc-connect/config.toml",
        work_dir="/home/u/work", mode="dontAsk", disallowed=None):
    if disallowed is None:
        disallowed = ["WebSearch", "WebFetch", "mcp__fetch", "mcp__paper-search"]
    rows = [f"unit={unit}", f"conf={conf}", f'work_dir = "{work_dir}"', f'mode = "{mode}"']
    if allowed is not None:
        rows.append("allowed_tools = [" + ", ".join(f'"{x}"' for x in allowed) + "]")
        rows.append("disallowed_tools = [" + ", ".join(f'"{x}"' for x in disallowed) + "]")
    return "\n".join(rows)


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

print()
print(f"RESULT: {total - len(fails)}/{total} passed" + (f" · FAILED: {fails}" if fails else ""))
sys.exit(1 if fails else 0)
