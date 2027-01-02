#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""cluster_secrets — 凭据平面 (secrets / providers)（`cluster.py` 的拆分模块，阶段 2a）。

为什么存在：`cluster.py` 是单文件 5000+ 行；本模块收拢"凭据落点与一致性 / Provider 集合与漂移"
这一平面。拆分方案见 docs/2026-09-23_cluster.py模块化重构_调研与方案.md。

边界（改之前先读）：
  · 只做**凭据 / Provider 平面**；出站平面与 OpenRouter 额度借用不在本模块（见 cluster_egress.py）。
  · `_secrets_push` 是**跨模块依赖点**（cluster_egress 的额度借用会用到）⇒ 保持在本模块可导入。
  · ⚠ 本模块含明文凭据路径与脱敏规则（KEY_PAT / MASK_SED）—— 改动须同步 `secrets` 门禁断言的判据。
  · `cluster.py` 显式重导出全部符号，外部调用点（cluster_web.py 的 cluster.probe_secrets /
    cluster._secrets_verdict / cluster.probe_providers）与 cluster.py 内部调用点均不变。
"""
import base64
import hashlib
import json
import os
import re
import threading
from pathlib import Path

from cluster_const import STATIONS
from cluster_ssh import _connect, ssh_run

# ── 凭据平面 (secrets / providers) ─────────────────────────────────────────────
# 收敛约定 (2026-09-14 明文治理): 站内唯一落点 ~/.config/rpc/*.key (700/600),
# 配置侧用引用而非明文 —— opencode 走 {file:...}, claude code 走 apiKeyHelper。
RPC_DIR = "~/.config/rpc"
SECRETS_ROOT = Path(__file__).parent.parent / "secrets" / "stations"   # 主控正本
# "站内产物"型凭据 (2026-09-16): 真值在**站上**, 主控正本只是兜底。
#   unsloth.key = unsloth studio 每次加载重铸, 唯一写入方是站上 infer-load ⇒ 正本必然陈旧,
#   而 push 会用陈旧值**覆盖站上真 key**, 直接打断该站的 opencode/claude。
#   ⇒ push 对这类文件**默认拒绝覆盖**(除非 --force); 要收回站上真值用 `secrets pull`。
STATION_MINTED = {"unsloth.key"}
# 明文 key 指纹: 用于巡检。占位符 ***REMOVED*** 与 {file:...} 不命中。
KEY_PAT = r"sk-(or-v1|unsloth|RPC|local|lm)-[A-Za-z0-9_-]{6,}"
MASK_SED = r"sed -E 's/(sk-[A-Za-z0-9_-]{4})[A-Za-z0-9_-]+/\1***/g'"
OPC_CONF = "~/.config/opencode/opencode.jsonc"
CLD_CONF = "~/.claude/settings.json"

SECRETS_PROBE = (
    "printf '\\n[dir]\\n'; ls -1 " + RPC_DIR + "/ 2>/dev/null || echo '(未建立)'; "
    "printf '\\n[perm]\\n'; stat -c '%a %n' " + RPC_DIR + " " + RPC_DIR + "/* 2>/dev/null; "
    "printf '\\n[live]\\n'; grep -lE '" + KEY_PAT + "' " + OPC_CONF + " " + CLD_CONF + " 2>/dev/null; "
    "printf '\\n[archive]\\n'; grep -rlE '" + KEY_PAT + "' ~/.config/opencode/backups-keys-* "
    "~/.claude/backups-keys-* 2>/dev/null | wc -l; "
    "printf '\\n[refs]\\n'; grep -hoE '\\{file:[^}]*\\}' " + OPC_CONF + " 2>/dev/null | sort -u; "
    "printf '\\n[helper]\\n'; grep -oE '\"apiKeyHelper\": *\"[^\"]*\"' " + CLD_CONF + " 2>/dev/null; "
    # [kv] "站内产物"型凭据的**归一化指纹** (去尾换行后 sha256 前 12 位) —— 供 status 判定
    # "站上 vs 主控正本"是否一致 (不一致 ⇒ push 会跳过, 需先 secrets pull)。
    # 只打指纹不打值: 巡检输出不应携带密钥材料。
    "printf '\\n[kv]\\n'; for n in " + " ".join(sorted(STATION_MINTED)) + "; do "
    "v=$(tr -d '\\n' < " + RPC_DIR + "/$n 2>/dev/null); "
    "[ -n \"$v\" ] && printf '%s %s\\n' \"$n\" \"$(printf '%s' \"$v\" | sha256sum | cut -c1-12)\"; done"
)


def probe_secrets(st: str) -> dict:
    """单站凭据落点探测。返回 {station, reachable, dir, perm, live, archive, refs, helper}。"""
    res = {"station": st, "reachable": False, "dir": [], "perm": [],
           "live": [], "archive": 0, "refs": [], "helper": "", "kv": {}}
    ok, out = ssh_run(st, SECRETS_PROBE, timeout=20)
    if not ok:
        return res
    res["reachable"] = True
    section = None
    for line in out.splitlines():
        s = line.strip()
        if s.startswith("[") and s.endswith("]"):
            section = s[1:-1]
            continue
        if not s or section is None:
            continue
        if section == "dir":
            res["dir"].append(s.split()[-1])
        elif section == "perm":
            parts = s.split()
            if len(parts) >= 2:
                res["perm"].append((parts[0], parts[-1]))
        elif section == "live":
            res["live"].append(s)
        elif section == "archive":
            res["archive"] = int(s) if s.isdigit() else -1
        elif section == "refs":
            res["refs"].append(s)
        elif section == "helper":
            res["helper"] = s
        elif section == "kv":
            parts = s.split()
            if len(parts) == 2:
                res["kv"][parts[0]] = parts[1]
    return res


def _secrets_verdict(p: dict) -> tuple:
    """返回 (状态, 说明)。关键判据: 生效配置无明文 + 归档无明文 + 权限收紧。"""
    if not p["reachable"]:
        return "UNREACHABLE", "站不可达"
    problems = []
    if p["live"]:
        problems.append(f"生效配置明文 x{len(p['live'])}")
    if p["archive"]:
        problems.append(f"归档明文 x{p['archive']}")
    loose = [n for m, n in p["perm"] if m not in ("600", "700") and not n.endswith(RPC_DIR.split("/")[-1])]
    if loose:
        problems.append(f"权限过宽 {len(loose)}")
    keys = [f for f in p["dir"] if f.endswith(".key")]
    if not p["dir"]:
        problems.append("无站内落点")
    if problems:
        return "ATTENTION", "; ".join(problems)
    return "OK", f"落点 {len(keys)} key; 引用 {len(p['refs'])} 处"


def _master_minted_fp(st: str, name: str):
    """主控正本里"站内产物"型凭据的**归一化指纹** (去换行后 sha256 前 12 位)。

    口径必须与站上探针 `[kv]` 完全一致, 否则比较会假阳/假阴。只算指纹不返回值。
    """
    p = SECRETS_ROOT / st / name
    if not p.is_file():
        return None
    v = p.read_bytes().replace(b"\n", b"").replace(b"\r", b"")
    if not v:
        return None
    return hashlib.sha256(v).hexdigest()[:12]


def cmd_secrets(action: str = "status", extra: list = None) -> int:
    extra = extra or []
    if action not in ("status", "scan", "push", "pull"):
        print(f"用法: cluster.py secrets {{status|scan|push [A|B|C] [--force]|pull [A|B|C]}}  (未知动作: {action})")
        return 1
    if action == "push":
        # 2026-09-21: 支持 `secrets push <A|B|C>` 单站下发(额度借用只需改一站); 位置参数可选。
        only = next((x for x in extra if x.upper() in STATIONS), None)
        return _secrets_push(force=("--force" in extra), only=only)
    if action == "pull":
        return _secrets_pull(extra[0] if extra else None)

    probes = {}
    threads = []
    for st in ("A", "B", "C"):
        t = threading.Thread(target=lambda s=st: probes.__setitem__(s, probe_secrets(s)))
        t.start(); threads.append(t)
    for t in threads:
        t.join()

    hits = 0
    for st in ("A", "B", "C"):
        p = probes.get(st, {})
        state, note = _secrets_verdict(p)
        if action == "scan":
            plain = len(p.get("live", [])) + p.get("archive", 0)
            hits += plain
            print(f"{st} 站 明文命中 {plain:2d} 处  ({note})")
        else:
            print(f"── {st} 站 {STATIONS[st]['host']} ──")
            print(f"    状态     : {state:10s}{note}")
            print(f"    站内落点 : {', '.join(p.get('dir') or ['(未建立)'])}")
            print(f"    引用点   : {', '.join(p.get('refs') or ['(无)'])}")
            print(f"    claude   : {p.get('helper') or '(无 apiKeyHelper)'}")
            # 站内产物 vs 正本 (2026-09-16): 不一致时 push 会跳过该文件 (防覆盖真 key),
            # 这里把它显式报出来并给出下一步 —— 否则"push 看着成功却少下发一个"很难察觉。
            for name in sorted(STATION_MINTED):
                fp_r = (p.get("kv") or {}).get(name)
                fp_m = _master_minted_fp(st, name)
                if fp_r is None and fp_m is None:
                    continue
                if fp_r is None:
                    verdict = "站上缺失 (下一次 infer-load 会重建)"
                elif fp_m is None:
                    verdict = "正本缺失 (可 secrets pull 回写)"
                elif fp_r == fp_m:
                    verdict = "一致 ✓"
                else:
                    verdict = f"**不一致** —— push 会跳过该文件; 先回写: cluster.py secrets pull {st}"
                print(f"    站内产物 : {name} 站上={fp_r or '—'} 正本={fp_m or '—'}  {verdict}")
            loose = [f"{m} {n}" for m, n in p.get("perm", []) if m not in ("600", "700")]
            if loose:
                print(f"    权限告警 : {'; '.join(loose)}")
            print()
    if action == "scan":
        print(f"[secrets] 明文命中合计 {hits} 处 -> {'FAIL' if hits else 'PASS'}")
        return 1 if hits else 0
    return 0


def _remote_secret(st: str, name: str):
    """读站上 ~/.config/rpc/<name> 的**原始字节**; 不存在返回 None。仅用于"站内产物"型凭据。"""
    try:
        cli = _connect(st)          # 统一入口(勿在此处再 new SSHClient: 超时/策略会与 _connect 漂)
        sftp = cli.open_sftp()
        try:
            with sftp.open(f"/home/{STATIONS[st]['user']}/.config/rpc/{name}", "rb") as fh:
                data = fh.read()
        except Exception:
            data = None
        sftp.close(); cli.close()
        return data
    except Exception as e:
        print(f"[secrets] {st} 站读取 {name} 失败: {type(e).__name__}: {e}")
        return None


def _secrets_pull(only: str = None) -> int:
    """把"站内产物"型凭据从**站上取回**主控正本 (2026-09-16)。

    存在理由: `unsloth.key` 由 unsloth studio 每次加载重铸 ⇒ **站上才是真值**, 正本必然陈旧,
    而 `push` 若直接下发会用陈旧值**覆盖站上真 key**、打断该站 opencode/claude。正确顺序 =
    「先 pull 回写正本 → 再 push (此时幂等)」。把这一步做成入口动作, 而不是手工 scp。
    """
    sts = [only] if only in ("A", "B", "C") else ["A", "B", "C"]
    total = 0
    for st in sts:
        dst = SECRETS_ROOT / st
        if not dst.is_dir():
            print(f"[secrets] {st} 站: 跳过 (无正本目录 {dst})")
            continue
        written = []
        for name in sorted(STATION_MINTED):
            data = _remote_secret(st, name)
            if data is None:
                print(f"[secrets] {st} 站 {name}: 站上不存在 -> 跳过")
                continue
            cur = dst / name
            if cur.is_file() and cur.read_bytes().strip() == data.strip():
                print(f"[secrets] {st} 站 {name}: 已一致 -> 跳过")
                continue
            cur.write_bytes(data)
            written.append(name)
            total += 1
        if written:
            print(f"[secrets] {st} 站 回写正本 {len(written)} 个: {', '.join(written)}")
    print(f"[secrets] pull 完成, 共回写 {total} 个 (之后 push 才是幂等的)")
    return 0


def _secrets_push(force: bool = False, only: str = None) -> int:
    """从主控 secrets/stations/<st>/ 下发到各站 ~/.config/rpc/ (SFTP, 600 / 脚本 700)。

    `--force` 之外, "站内产物"型凭据 (STATION_MINTED) **站上已有且与正本不同则跳过** ——
    那种情况下站上才是真值, 覆盖会打断该站; 要收回真值用 `secrets pull`。
    `only`(2026-09-21 加, 与 `_secrets_pull(only)` 对称): 只下发单站 —— 额度借用只需改一站,
    全量下发会顺带触碰另两站(无谓的风险面)。
    """
    if not SECRETS_ROOT.is_dir():
        print(f"[secrets] 主控正本目录不存在: {SECRETS_ROOT}")
        return 1
    stations = (only.upper(),) if only else ("A", "B", "C")
    if only and only.upper() not in STATIONS:
        print(f"[secrets] 未知站: {only} (可选 A|B|C)")
        return 1
    total = 0
    for st in stations:
        src = SECRETS_ROOT / st
        if not src.is_dir():
            print(f"[secrets] {st} 站: 跳过 (无正本 {src})")
            continue
        try:
            cli = _connect(st)          # 统一入口(勿在此处再 new SSHClient: 超时/策略会与 _connect 漂)
            ssh_run(st, f"mkdir -p {RPC_DIR} && chmod 700 {RPC_DIR}")   # 复用 ssh_run 建目录
            sftp = cli.open_sftp()
            names = []
            skipped = []
            for f in sorted(src.iterdir()):
                if not f.is_file():
                    continue
                remote = f"/home/{STATIONS[st]['user']}/.config/rpc/{f.name}"
                # "站内产物"型凭据保护 (2026-09-16): 站上已有且与正本不同 ⇒ 站上才是真值, 跳过。
                if f.name in STATION_MINTED and not force:
                    try:
                        with sftp.open(remote, "rb") as fh:
                            cur = fh.read()
                    except Exception:
                        cur = None
                    if cur is not None and cur.strip() != f.read_bytes().strip():
                        skipped.append(f.name)
                        continue
                with sftp.open(remote, "w") as fh:
                    fh.write(f.read_bytes())
                sftp.chmod(remote, 0o700 if f.name.endswith(".sh") else 0o600)
                names.append(f.name)
                total += 1
            sftp.close(); cli.close()
            print(f"[secrets] {st} 站 下发 {len(names)} 个: {', '.join(names) if names else '(无)'}")
            if skipped:
                print(f"[secrets] {st} 站 **跳过** {len(skipped)} 个'站内产物'型凭据: {', '.join(skipped)}")
                print(f"[secrets]   ↑ 站上值 ≠ 正本(站上才是真值, 覆盖会打断该站 opencode/claude)。"
                      f"回写正本: cluster.py secrets pull {st} ; 强制覆盖: secrets push --force")
        except Exception as e:
            print(f"[secrets] {st} 站 下发失败: {type(e).__name__}: {e}")
            return 1
    print(f"[secrets] 完成, 共 {total} 个文件 (站内 agent 需重启生效)")
    return 0


PROVIDERS_PROBE = (
    # 用 printf 前置换行: 部分配置文件无尾换行, 直接 echo marker 会被粘到上一行末尾
    "printf '\\n### opencode\\n'; " + MASK_SED + " " + OPC_CONF + " 2>/dev/null; "
    "printf '\\n### claude\\n'; " + MASK_SED + " " + CLD_CONF + " 2>/dev/null; "
    "printf '\\n### hermes\\n'; test -f ~/.hermes/config.yaml && echo present || echo absent; "
    # 记忆协同层 (2026-09-16 增补): opencode 自带 memory (MEMORY.md + SQLite), 非独立 codex-memory 命令
    # 判据: memory.db 存在 + 大小 + MEMORY.md 行数。--wal/--shm 为连接态伴生文件, 一并列示(说明此刻有 opencode 会话在写)。
    "printf '\\n### mem\\n'; "
    "ls -la ~/.local/share/opencode/memory.db* 2>/dev/null | awk '{print $5\"\\t\"$NF}'; "
    "echo -n 'MEMORY.md lines: '; wc -l < ~/.local/share/opencode/memories/MEMORY.md 2>/dev/null || echo '—'; "
    "echo -n 'summary lines: '; wc -l < ~/.local/share/opencode/memories/memory_summary.md 2>/dev/null || echo '—'; "
    # 2026-12-16 (ADR-0019 D1/D3/B-1): StrixFold 18084 访问面 + claude-1214 wrapper 观测
    "printf '\\n### tunnel\\n'; "
    "printf 'listen18084='; ss -ltn 2>/dev/null | awk '$4==\"127.0.0.1:18084\"{n++} END{print n+0}'; "
    "printf 'health18084='; curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:18084/health 2>/dev/null; echo; "
    "printf '\\n### wrapper\\n'; "
    "if [ -x /usr/local/bin/claude-1214 ]; then echo present; sha256sum /usr/local/bin/claude-1214 | cut -c1-16; else echo absent; fi"
)


def _api_key_form(prov: dict) -> str:
    v = str((prov.get("options") or {}).get("apiKey", ""))
    if not v:
        return "—"
    if v.startswith("{file:") or v.startswith("{env:"):
        return "ref"
    return "PLAIN"


def _ep_form(prov: dict) -> str:
    """opencode provider 端点形态: 网关(:4000) vs 直连引擎端口。2026-09-16。
    判据: 只认 options.baseURL 里的端口; 无 baseURL(如 openrouter 外呼)返回原 URL(缩略)。"""
    url = str((prov.get("options") or {}).get("baseURL", ""))
    if not url:
        return "—"
    if ":4000" in url:
        return "⚠ 网关:4000(已退役, 应直连)"
    if url.startswith("http://"):
        # 缩略: 只留 host:port, 省得 k8s/pod 路径刷屏
        try:
            return url.split("//")[1].split("/")[0]
        except Exception:
            return url
    return url


def _claude_forms(cl: dict) -> dict:
    """判定 claude settings.json 的凭据形态。env token 需区分 ref/真密钥/占位符,
    否则本地占位值(如 'lmstudio')会被误报为明文。"""
    env = cl.get("env") or {}
    tok = str(env.get("ANTHROPIC_AUTH_TOKEN", ""))
    if not tok:
        form = "—"
    elif tok.startswith("{file:") or tok.startswith("{env:"):
        form = "ref"
    elif len(tok) >= 20:
        form = "PLAIN"
    else:
        form = f"占位符({len(tok)}B)"
    return {
        "model": cl.get("model", "(未设)"),
        "helper": bool(cl.get("apiKeyHelper")),
        "token_form": form,
        "base_url": str(env.get("ANTHROPIC_BASE_URL", "")),
        "overrides": len(cl.get("modelOverrides") or {}),
    }


def probe_providers(st: str) -> dict:
    """单站 agent provider 聚合 (key 值已脱敏, 只判形态)。"""
    res = {"station": st, "reachable": False, "opencode": {}, "claude": {}, "hermes": "absent"}
    ok, out = ssh_run(st, PROVIDERS_PROBE, timeout=20)
    if not ok:
        return res
    res["reachable"] = True
    blocks, name = {}, None
    for line in out.splitlines():
        if line.startswith("### "):
            name = line[4:].strip(); blocks[name] = []
        elif name:
            blocks[name].append(line)
    try:
        oc = json.loads("\n".join(blocks.get("opencode", [])))
        providers = oc.get("provider", {}) or {}
        res["opencode"] = {
            "model": oc.get("model", "(未设)"),
            "providers": {k: _api_key_form(v or {}) for k, v in providers.items()},
            # 端点形态 (2026-09-16): 判断是否仍过 :4000 网关, 还是已改直连引擎端口
            "eps": {k: _ep_form(v or {}) for k, v in providers.items()},
        }
    except Exception as e:
        res["opencode"] = {"error": f"parse: {type(e).__name__}"}
    try:
        cl = json.loads("\n".join(blocks.get("claude", [])))
        res["claude"] = _claude_forms(cl)
    except Exception as e:
        res["claude"] = {"error": f"parse: {type(e).__name__}"}
    res["hermes"] = (blocks.get("hermes", ["absent"]) or ["absent"])[0].strip()
    res["mem"] = blocks.get("mem") or []   # 记忆协同层 (memory.db + MEMORY.md), 2026-09-16
    # 2026-12-16 (ADR-0019 B-1): 18084 访问面健康 + claude-1214 wrapper 指纹
    tw = {}
    for line in blocks.get("tunnel", []) or []:
        if "=" in line:
            k, v = line.split("=", 1)
            tw[k.strip()] = v.strip()
    res["tunnel"] = {"listen": tw.get("listen18084", "?"), "health": tw.get("health18084", "?")}
    wl = [x.strip() for x in (blocks.get("wrapper") or []) if x.strip()]
    res["wrapper"] = {"present": bool(wl and wl[0] == "present"),
                      "sha16": (wl[1] if len(wl) > 1 else "")}
    return res


def cmd_providers() -> int:
    """三站 agent provider 聚合 + 漂移检测 (恒 exit 0, 仅供观测)。"""
    data = {}
    threads = []
    for st in ("A", "B", "C"):
        t = threading.Thread(target=lambda s=st: data.__setitem__(s, probe_providers(s)))
        t.start(); threads.append(t)
    for t in threads:
        t.join()

    for st in ("A", "B", "C"):
        d = data.get(st, {})
        oc = d.get("opencode", {})
        print(f"── {st} 站 {STATIONS[st]['host']} ──")
        if oc.get("error"):
            print(f"    opencode : {oc['error']}")
        else:
            print(f"    opencode : 默认模型 {oc.get('model')}")
            for name, form in (oc.get("providers") or {}).items():
                ep = (oc.get("eps") or {}).get(name, "")
                flag = "  ← 明文!" if form == "PLAIN" else ""
                print(f"               {name:18s} key:{form:5s} ep:{ep}{flag}")
        cl = d.get("claude", {})
        if cl.get("error"):
            print(f"    claude   : {cl['error']}")
        else:
            flag = "  ← 明文!" if cl.get("token_form") == "PLAIN" else ""
            bu = cl.get("base_url") or "—"
            g = "  ⚠ 网关:4000!" if ":4000" in str(bu) else ""
            print(f"    claude   : 模型 {cl.get('model')}; apiKeyHelper {cl.get('helper')}; "
                  f"env token {cl.get('token_form')}{flag}; modelOverrides {cl.get('overrides')}"
                  f"; baseURL {bu}{g}")
        print(f"    hermes   : config.yaml {d.get('hermes')}")
        tw = d.get("tunnel") or {}
        wr = d.get("wrapper") or {}
        wr_s = (f"present {wr.get('sha16', '')}" if wr.get("present") else "absent")
        print(f"    strixfold: tunnel :18084 listen={tw.get('listen', '?')} "
              f"health={tw.get('health', '?')}; wrapper claude-1214 {wr_s}")
        # 记忆协同层 (2026-09-16)
        mem = d.get("mem") or []
        if mem:
            print("    memory   : opencode 记忆库（见下）")
            for ln in mem:
                print(f"               {ln}")
        else:
            print("    memory   : — (未发现 opencode memory)")
        print()

    # 漂移检测: 默认模型 / provider 集合
    live = {st: data.get(st, {}).get("opencode", {}) for st in ("A", "B", "C")}
    models = {st: v.get("model") for st, v in live.items() if not v.get("error")}
    if len(set(models.values())) > 1:
        print("[providers] opencode 默认模型漂移:")
        for st, m in models.items():
            print(f"    {st}: {m}")
    prov_sets = {st: frozenset((v.get("providers") or {}).keys()) for st, v in live.items() if not v.get("error")}
    if prov_sets:
        common = set.intersection(*[set(s) for s in prov_sets.values()]) if prov_sets else set()
        for st, s in prov_sets.items():
            only = set(s) - common
            if only:
                print(f"[providers] {st} 站独有 provider: {', '.join(sorted(only))}")
    return 0

# ── Agent 默认模型切换（Web 统一管理；2026-12-16）─────────────────────────────
# 三站 opencode 默认模型（~/.config/opencode/opencode.jsonc 的顶层 "model"）。
# 写操作只改顶层 model 字段（保留注释/其余内容/权限），并自动同步
# inventory/agent-runtime.yaml 的 opencode.sha256.<站> 基线；Claude Code 入口
# 只读展示（默认 halogen 8731 / `claude-1214` 显式 wrapper，不改 settings.json）。
AGENT_MODEL_DEFAULT = "opencode/nemotron-3-ultra-free"
_AGENT_MODEL_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:/-]{0,120}$")
_ACTIVE_LOCAL_MODELS = (
    ("main", "本地当前加载 (local/main)", "跟随 :8080 当前引擎（Qwen halogen / 单站 llama）"),
    ("qwen3.8-flash-next", "本地 Qwen3.8-Flash-Next (local/qwen3.8-flash-next)", ":8080 需已加载 Qwen halogen"),
    ("qwen4-35b-a3b", "本地 Qwen4-35B-A3B (local/qwen4-35b-a3b)", ":8080 需已加载 Qwen4 halogen"),
    ("m27-q4ks", "本地 MiniMax m27-q4ks (local/m27-q4ks)", ":8080 需已加载 m27（单站 llama）"),
)

_AGENT_MODELS_PY = r"""
import hashlib, json, os, re
p = os.path.expanduser("~/.config/opencode/opencode.jsonc")
res = {"file": p, "ok": False}
try:
    raw = open(p, encoding="utf-8").read()
    res["sha256"] = hashlib.sha256(raw.encode("utf-8")).hexdigest()
    clean = "\n".join("" if re.match(r"^\s*//", ln) else ln for ln in raw.splitlines())
    d = json.loads(clean)
    res["ok"] = True
    res["model"] = d.get("model") or ""
    providers = {}
    for name, cfg in (d.get("provider") or {}).items():
        if not isinstance(cfg, dict):
            continue
        opts = cfg.get("options") or {}
        mods = {}
        for mid, mv in (cfg.get("models") or {}).items():
            if isinstance(mv, dict):
                lim = mv.get("limit") or {}
                mods[mid] = {"name": mv.get("name") or mid,
                             "context": lim.get("context"), "output": lim.get("output")}
        providers[name] = {"baseURL": opts.get("baseURL"), "models": mods}
    res["providers"] = providers
except Exception as e:
    res["error"] = f"{type(e).__name__}: {e}"
try:
    cp = os.path.expanduser("~/.claude/settings.json")
    craw = open(cp, "rb").read()
    cd = json.loads(craw.decode("utf-8"))
    env = cd.get("env") or {}
    res["claude"] = {
        "model": cd.get("model"), "base_url": env.get("ANTHROPIC_BASE_URL"),
        "max_ctx": env.get("CLAUDE_CODE_MAX_CONTEXT_TOKENS"),
        "max_out": env.get("CLAUDE_CODE_MAX_OUTPUT_TOKENS"),
        "wrapper": os.path.exists("/usr/local/bin/claude-1214"),
        "sha256": hashlib.sha256(craw).hexdigest(),
    }
except Exception as e:
    res["claude"] = {"error": f"{type(e).__name__}: {e}"}
print(json.dumps(res, ensure_ascii=False))
"""

_AGENT_MODELS_CMD = (
    "printf 'local_health='; curl -s -o /dev/null -w '%{http_code}' --max-time 3 "
    "http://127.0.0.1:8080/health 2>/dev/null; echo; "
    "printf 'halogen_health='; curl -s -o /dev/null -w '%{http_code}' --max-time 3 "
    "http://127.0.0.1:8731/health 2>/dev/null; echo; "
    "printf 'crucible_health='; curl -s -o /dev/null -w '%{http_code}' --max-time 3 "
    "http://127.0.0.1:8790/health 2>/dev/null; echo; "
    "printf 'strixfold_health='; curl -s -o /dev/null -w '%{http_code}' --max-time 3 "
    "http://127.0.0.1:18084/health 2>/dev/null; echo; "
    "printf 'crucible_models='; curl -s --max-time 3 http://127.0.0.1:8790/v1/models 2>/dev/null "
    "| tr '\\n' ' '; echo; "
    "python3 - <<'AGENT_MODELS_PY'\n" + _AGENT_MODELS_PY + "\nAGENT_MODELS_PY"
)

_AGENT_MODEL_SET_PY = r"""
import hashlib, json, os, re, stat, tempfile
new_model = os.environ["AGENT_MODEL"]
p = os.path.expanduser("~/.config/opencode/opencode.jsonc")
raw = open(p, encoding="utf-8").read()
clean = "\n".join("" if re.match(r"^\s*//", ln) else ln for ln in raw.splitlines())
json.loads(clean)
pat = re.compile(r'(^[ \t]*"model"[ \t]*:[ \t]*)"([^"\n]*)"', re.M)
m = pat.search(raw)
if not m:
    raise SystemExit("top-level model line not found")
new_raw = raw[:m.start(2)] + new_model + raw[m.end(2):]
clean2 = "\n".join("" if re.match(r"^\s*//", ln) else ln for ln in new_raw.splitlines())
d2 = json.loads(clean2)
if d2.get("model") != new_model:
    raise SystemExit("validation failed: model not top-level")
st = os.stat(p)
fd, tmp = tempfile.mkstemp(prefix=".opencode.jsonc.tmp", dir=os.path.dirname(p))
with os.fdopen(fd, "w", encoding="utf-8", newline="") as fh:
    fh.write(new_raw)
os.chmod(tmp, stat.S_IMODE(st.st_mode))
os.replace(tmp, p)
print(json.dumps({"ok": True, "sha256": hashlib.sha256(new_raw.encode("utf-8")).hexdigest(),
                  "model": new_model, "changed": new_raw != raw}))
"""


def _ar_path():
    """inventory/agent-runtime.yaml 路径（按模块 __file__ 解析，便于单测替换）。"""
    return Path(__file__).resolve().parent.parent / "inventory" / "agent-runtime.yaml"


def claude_profiles() -> dict:
    """Claude Code 入口 profile 真值（inventory/agent-runtime.yaml 的 claude.profiles）。"""
    import yaml
    try:
        doc = yaml.safe_load(_ar_path().read_text(encoding="utf-8")) or {}
        raw = (doc.get("claude") or {}).get("profiles") or {}
    except Exception:
        raw = {}
    out = {}
    for pid, p in raw.items():
        if isinstance(p, dict):
            out[str(pid)] = {
                "id": str(pid),
                "label": str(p.get("label") or pid),
                "base_url": str(p.get("base_url") or ""),
                "context_tokens": p.get("context_tokens"),
                "output_tokens": p.get("output_tokens"),
                "hint": str(p.get("hint") or ""),
            }
    return out


def _profile_value(v, station: str) -> str:
    if isinstance(v, dict):
        v = v.get(station)
    return "" if v is None else str(v)


def _agent_model_options(d):
    """把探测结果转成前端选项列表（只列当前活跃模型，不列已退役 local 别名）。"""
    opts, seen = [], set()

    def add(mid, label, group, hint=""):
        if mid and mid not in seen:
            seen.add(mid)
            opts.append({"id": mid, "label": label, "group": group, "hint": hint})

    provs = d.get("providers") or {}
    local = (provs.get("local") or {}).get("models") or {}
    for mid, label, hint in _ACTIVE_LOCAL_MODELS:
        if mid in local:
            add("local/" + mid, label, "local", hint)
    for mid in sorted(((provs.get("strixfold") or {}).get("models") or {})):
        add("strixfold/" + mid, f"StrixFold 1214 (strixfold/{mid})", "pair",
            "需 1214 pair 运行中且 18084 health=200")
    for mid in sorted(((provs.get("crucible") or {}).get("models") or {})):
        add("crucible/" + mid, f"Crucible 按需 ({mid})", "local",
            "需本站 cluster.py load 对应 Crucible 模型（:8790 health=200）")
    for mid, mv in ((provs.get("openrouter") or {}).get("models") or {}).items():
        name = (mv or {}).get("name") or mid
        add("openrouter/" + mid, f"OpenRouter · {name}", "cloud", "云端（出网；按 key/额度）")
    add(AGENT_MODEL_DEFAULT, "OpenCode 免费默认（云端）", "cloud", "免费档；轻任务/非敏感")
    cur = str(d.get("model") or "")
    if cur and cur not in seen:
        add(cur, f"当前值 ({cur})", "current", "配置内当前值")
    return opts


def probe_agent_models(st: str) -> dict:
    """只读：单站 opencode 默认模型/可用选项/健康 + Claude Code 入口（不输出密钥）。"""
    res = {"station": st, "reachable": False, "ok": False, "model": "",
           "options": [], "providers": {}, "sha256": "", "health": {}, "claude": {}}
    ok, out = ssh_run(st, _AGENT_MODELS_CMD, timeout=25)
    if not ok:
        return res
    res["reachable"] = True
    health, data, crucible_models_raw = {}, None, ""
    for line in (out or "").splitlines():
        s = line.strip()
        if s.startswith("local_health="):
            health["local"] = s.split("=", 1)[1].strip()
        elif s.startswith("halogen_health="):
            health["halogen"] = s.split("=", 1)[1].strip()
        elif s.startswith("crucible_health="):
            health["crucible"] = s.split("=", 1)[1].strip()
        elif s.startswith("strixfold_health="):
            health["strixfold"] = s.split("=", 1)[1].strip()
        elif s.startswith("crucible_models="):
            crucible_models_raw = s.split("=", 1)[1].strip()
        elif s.startswith("{"):
            try:
                data = json.loads(s)
            except ValueError:
                pass
    res["health"] = health
    if not data:
        res["error"] = "probe output parse failed"
        return res
    res["ok"] = bool(data.get("ok"))
    res["error"] = data.get("error", "")
    res["model"] = str(data.get("model") or "")
    res["sha256"] = str(data.get("sha256") or "")
    res["providers"] = data.get("providers") or {}
    res["claude"] = data.get("claude") or {}
    res["options"] = _agent_model_options(data)
    res["crucible_model"] = ""
    if crucible_models_raw:
        try:
            cmj = json.loads(crucible_models_raw)
            ids = [str(m.get("id") or "") for m in (cmj.get("data") or []) if isinstance(m, dict)]
            ids = [i for i in ids if i]
            res["crucible_model"] = next((i for i in ids if not i.endswith("-prime")),
                                         ids[0] if ids else "")
        except ValueError:
            pass
    profs = claude_profiles()
    cur_base = str((res["claude"] or {}).get("base_url") or "")
    cur_ctx = str((res["claude"] or {}).get("max_ctx") or "")
    cur_out = str((res["claude"] or {}).get("max_out") or "")

    def _prof_match(p) -> bool:
        if p["base_url"] != cur_base:
            return False
        if p["context_tokens"] is not None and _profile_value(p["context_tokens"], st) != cur_ctx:
            return False
        if p["output_tokens"] is not None and _profile_value(p["output_tokens"], st) != cur_out:
            return False
        return True

    matched = next((pid for pid, p in profs.items() if _prof_match(p)), "")
    res["claude_profiles"] = [
        {"id": pid, "label": p["label"], "hint": p["hint"], "active": pid == matched}
        for pid, p in profs.items()
    ]
    res["claude_profile"] = matched
    return res


_SECTION_SHA_KEY = {"opencode": r"^\s+sha256:\s*$", "claude": r"^\s+settings_sha256:\s*$"}


def _update_runtime_sha(section: str, station: str, new_sha: str) -> bool:
    st = str(station).upper()
    if st not in ("A", "B", "C"):
        raise ValueError(f"未知站 {station}")
    if not re.match(r"^[0-9a-f]{64}$", str(new_sha or "")):
        raise ValueError("sha256 格式非法")
    path = _ar_path()
    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    in_sec = in_sha = updated = False
    sha_re = _SECTION_SHA_KEY[section]
    for i, ln in enumerate(lines):
        if re.match(r"^" + re.escape(section) + r":\s*$", ln):
            in_sec, in_sha = True, False
            continue
        if not in_sec:
            continue
        if ln and not ln.startswith((" ", "\t", "#")):
            break
        if re.match(sha_re, ln):
            in_sha = True
            continue
        if in_sha:
            m = re.match(r"^(\s+)([ABC]):\s*[0-9a-fA-F]{64}(\s*(?:#.*)?)$", ln.rstrip("\r\n"))
            if m:
                if m.group(2) == st:
                    eol = "\r\n" if ln.endswith("\r\n") else ("\n" if ln.endswith("\n") else "")
                    lines[i] = f"{m.group(1)}{st}: {new_sha}{m.group(3)}{eol}"
                    updated = True
                    break
            elif ln.strip() and not ln.lstrip().startswith("#"):
                break
    if not updated:
        raise ValueError(f"inventory/agent-runtime.yaml 找不到 {section}.sha 映射的 {st} 行")
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text("".join(lines), encoding="utf-8", newline="")
    tmp.replace(path)
    return True


def update_opencode_sha_baseline(station: str, new_sha: str) -> bool:
    """把 inventory/agent-runtime.yaml 的 opencode.sha256.<站> 更新为 new_sha（保留注释）。"""
    return _update_runtime_sha("opencode", station, new_sha)


def update_claude_sha_baseline(station: str, new_sha: str) -> bool:
    """把 inventory/agent-runtime.yaml 的 claude.settings_sha256.<站> 更新为 new_sha。"""
    return _update_runtime_sha("claude", station, new_sha)


def switch_opencode_model(station: str, model: str) -> dict:
    """切换单站 opencode 默认模型（校验选项 → 原子改配置 → 同步 sha 基线）。"""
    st = str(station or "").upper()
    if st not in STATIONS:
        return {"ok": False, "error": "station 必须是 A/B/C"}
    model = str(model or "").strip()
    if not _AGENT_MODEL_RE.match(model):
        return {"ok": False, "error": f"非法模型名: {model!r}"}
    probe = probe_agent_models(st)
    if not probe.get("reachable"):
        return {"ok": False, "error": f"{st} 站不可达"}
    if not probe.get("ok"):
        return {"ok": False, "error": f"{st} 站 opencode 配置解析失败: {probe.get('error')}"}
    allowed = {o["id"] for o in (probe.get("options") or [])}
    if model not in allowed and model != probe.get("model"):
        return {"ok": False, "error": f"模型 {model!r} 不在允许列表（{', '.join(sorted(allowed))}）"}
    cmd = ("AGENT_MODEL='" + model + "' python3 - <<'AGENT_SET_PY'\n"
           + _AGENT_MODEL_SET_PY + "\nAGENT_SET_PY")
    ok, out = ssh_run(st, cmd, timeout=25)
    data = None
    for line in (out or "").splitlines():
        s = line.strip()
        if s.startswith("{"):
            try:
                data = json.loads(s)
            except ValueError:
                pass
    if not ok or not data or not data.get("ok"):
        return {"ok": False, "error": f"{st} 站写配置失败: {(out or '').strip()[:200]}"}
    sha = str(data.get("sha256") or "")
    try:
        update_opencode_sha_baseline(st, sha)
        base_ok, base_err = True, ""
    except Exception as e:
        base_ok, base_err = False, f"{type(e).__name__}: {e}"
    msg = (f"[{st}] opencode 默认模型 → {model} ({'已变更' if data.get('changed') else '无变化'})"
           f" · sha {sha[:12]}… · 基线{'已同步' if base_ok else '同步失败: ' + base_err}")
    return {"ok": base_ok, "station": st, "model": model, "sha256": sha,
            "changed": bool(data.get("changed")), "baseline_updated": base_ok,
            "log": msg}


_CLAUDE_SET_PY = r"""
import hashlib, json, os, stat, tempfile
p = os.path.expanduser("~/.claude/settings.json")
raw = open(p, encoding="utf-8").read()
d = json.loads(raw)
env = d.setdefault("env", {})
new = {
    "ANTHROPIC_BASE_URL": os.environ["CLAUDE_BASE_URL"],
    "CLAUDE_CODE_MAX_CONTEXT_TOKENS": os.environ["CLAUDE_CTX"],
    "CLAUDE_CODE_MAX_OUTPUT_TOKENS": os.environ["CLAUDE_OUT"],
}
changed = any(str(env.get(k)) != v for k, v in new.items())
if changed:
    env.update(new)
    new_raw = json.dumps(d, ensure_ascii=False, indent=2)
    if raw.endswith("\n"):
        new_raw += "\n"
    d2 = json.loads(new_raw)
    if (d2.get("env") or {}).get("ANTHROPIC_BASE_URL") != new["ANTHROPIC_BASE_URL"]:
        raise SystemExit("validation failed")
    st = os.stat(p)
    fd, tmp = tempfile.mkstemp(prefix=".claude-settings.tmp", dir=os.path.dirname(p))
    with os.fdopen(fd, "w", encoding="utf-8", newline="") as fh:
        fh.write(new_raw)
    os.chmod(tmp, stat.S_IMODE(st.st_mode))
    os.replace(tmp, p)
else:
    new_raw = raw
print(json.dumps({"ok": True, "sha256": hashlib.sha256(new_raw.encode("utf-8")).hexdigest(),
                  "changed": changed, "base_url": new["ANTHROPIC_BASE_URL"]}))
"""


def switch_claude_profile(station: str, profile: str) -> dict:
    """切换单站 Claude Code 默认入口（仅改 settings.json env 三项 + 同步逐站 sha 基线）。"""
    st = str(station or "").upper()
    pid = str(profile or "").strip()
    if st not in STATIONS:
        return {"ok": False, "error": "station 必须是 A/B/C"}
    profs = claude_profiles()
    if pid not in profs:
        return {"ok": False, "error": f"未知 Claude 入口: {pid!r}（可选: {', '.join(sorted(profs))}）"}
    p = profs[pid]
    base_url = p["base_url"]
    ctx = _profile_value(p["context_tokens"], st)
    out_v = _profile_value(p["output_tokens"], st)
    if (not re.match(r"^https?://[A-Za-z0-9.:/_-]{1,120}$", base_url)
            or not re.match(r"^\d{1,8}$", ctx) or not re.match(r"^\d{1,8}$", out_v)):
        return {"ok": False, "error": f"Claude profile {pid!r} 定义非法"}
    probe = probe_agent_models(st)
    if not probe.get("reachable"):
        return {"ok": False, "error": f"{st} 站不可达"}
    cl = probe.get("claude") or {}
    if cl.get("error"):
        return {"ok": False, "error": f"{st} 站 claude settings 解析失败: {cl['error']}"}
    cmd = ("CLAUDE_BASE_URL='" + base_url + "' CLAUDE_CTX='" + ctx + "' CLAUDE_OUT='" + out_v + "' "
           "python3 - <<'CLAUDE_SET_PY'\n" + _CLAUDE_SET_PY + "\nCLAUDE_SET_PY")
    ok, out = ssh_run(st, cmd, timeout=25)
    data = None
    for line in (out or "").splitlines():
        s = line.strip()
        if s.startswith("{"):
            try:
                data = json.loads(s)
            except ValueError:
                pass
    if not ok or not data or not data.get("ok"):
        return {"ok": False, "error": f"{st} 站写 claude settings 失败: {(out or '').strip()[:200]}"}
    sha = str(data.get("sha256") or "")
    try:
        update_claude_sha_baseline(st, sha)
        base_ok, base_err = True, ""
    except Exception as e:
        base_ok, base_err = False, f"{type(e).__name__}: {e}"
    msg = (f"[{st}] Claude Code 入口 → {pid}（{p['label']} · {base_url} · ctx {ctx}/{out_v}）"
           f" · {'已变更' if data.get('changed') else '无变化'} · sha {sha[:12]}…"
           f" · 基线{'已同步' if base_ok else '同步失败: ' + base_err}")
    return {"ok": base_ok, "station": st, "profile": pid, "base_url": base_url,
            "sha256": sha, "changed": bool(data.get("changed")),
            "baseline_updated": base_ok, "log": msg}


# ── Agent 模型对齐（2026-12-26）：工作站本地模型 ↔ opencode / Claude Code ─────────
# 为什么存在：站上 opencode.jsonc / Claude settings.json 此前是**人工维护的快照** —— 本地模型
# 上下线/退役后配置仍停在旧值（gpt-oss/nemotron/qwen 死 model、Claude 默认 :8731 已停 halogen）。
# 真值 = inventory/agent-runtime.yaml `agent_models`（模型清单）+ 在线 health 探测（默认入口）。
def agent_model_catalog() -> dict:
    """inventory/agent-runtime.yaml 的 agent_models 段（工作站模型 → agent 配置真值）。"""
    import yaml
    try:
        doc = yaml.safe_load(_ar_path().read_text(encoding="utf-8")) or {}
        cat = doc.get("agent_models") or {}
    except Exception:
        cat = {}
    return cat if isinstance(cat, dict) else {}


def _expected_opencode_providers() -> dict:
    raw = agent_model_catalog().get("opencode_providers") or {}
    out = {}
    for name, p in raw.items():
        if not isinstance(p, dict):
            continue
        models = {}
        for mid, mv in (p.get("models") or {}).items():
            if isinstance(mv, dict):
                models[str(mid)] = {
                    "name": str(mv.get("name") or mid),
                    "context": int(mv.get("context") or 131072),
                    "output": int(mv.get("output") or 16384),
                }
        out[str(name)] = {"name": str(p.get("name") or name),
                          "baseURL": str(p.get("baseURL") or ""), "models": models}
    return out


def expected_agent_target(probe: dict):
    """在线探测 → (opencode 目标模型, Claude 目标 profile)；无在线本地模型 ⇒ (None, None)。

    优先级（inventory/agent-runtime.yaml `agent_models.align_priority`）：
      本站 Crucible(:8790) > 本站 halogen(:8731) > 本站通用 :8080 > StrixFold pair(:18084) > 保持当前。
    """
    h = probe.get("health") or {}

    def _up(k: str) -> bool:
        return str(h.get(k) or "") == "200"

    if _up("crucible") and probe.get("crucible_model"):
        mid = str(probe.get("crucible_model"))
        prof = {"nemochonk-nano-95b-a7b-preview": "crucible-nano",
                "glm-5.3-flash": "crucible-glm"}.get(mid)
        return f"crucible/{mid}", prof
    if _up("halogen"):
        return "local/main", "halogen"
    if _up("local"):
        return "local/main", None
    if _up("strixfold"):
        return "strixfold/dsv41", "strixfold"
    return None, None


_AGENT_ALIGN_PY = r"""
import base64, hashlib, json, os, re, stat, tempfile

payload = json.loads(base64.b64decode(os.environ["AGENT_ALIGN_B64"]).decode("utf-8"))
prov_patch = payload.get("providers") or {}
target_model = payload.get("model") or ""
claude = payload.get("claude") or None


def _atomic_write(path, text):
    st = os.stat(path)
    fd, tmp = tempfile.mkstemp(prefix=".agent-align.tmp", dir=os.path.dirname(path))
    with os.fdopen(fd, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    os.chmod(tmp, stat.S_IMODE(st.st_mode))
    os.replace(tmp, path)


out = {"ok": False}
p = os.path.expanduser("~/.config/opencode/opencode.jsonc")
raw = open(p, encoding="utf-8").read()
clean = "\n".join("" if re.match(r"^\s*//", ln) else ln for ln in raw.splitlines())
d = json.loads(clean)
provs = d.setdefault("provider", {})
for name, tmpl in prov_patch.items():
    cur = provs.get(name) if isinstance(provs.get(name), dict) else {}
    opts = dict(cur.get("options") or {})
    opts["baseURL"] = tmpl.get("baseURL") or opts.get("baseURL") or ""
    if not opts.get("apiKey"):
        opts["apiKey"] = "{file:~/.config/rpc/unsloth.key}"
    opts.setdefault("timeout", 1800000)
    opts.setdefault("chunkTimeout", 600000)
    provs[name] = {
        "name": tmpl.get("name") or cur.get("name") or name,
        "npm": cur.get("npm") or "@ai-sdk/openai-compatible",
        "options": opts,
        "models": {
            mid: {"name": mv.get("name") or mid,
                  "limit": {"context": mv.get("context"), "output": mv.get("output")}}
            for mid, mv in (tmpl.get("models") or {}).items()
        },
    }
if target_model:
    allowed = {f"{pn}/{mid}" for pn, cfg in provs.items() for mid in (cfg.get("models") or {})}
    if target_model not in allowed:
        raise SystemExit("target model not in options: " + target_model)
    d["model"] = target_model
new_raw = json.dumps(d, ensure_ascii=False, indent=2)
if raw.endswith("\n"):
    new_raw += "\n"
oc_changed = new_raw != raw
if oc_changed:
    _atomic_write(p, new_raw)
out["opencode_sha256"] = hashlib.sha256(new_raw.encode("utf-8")).hexdigest()
out["opencode_changed"] = oc_changed
out["model"] = str(d.get("model") or "")
out["claude_changed"] = False
if claude:
    cp = os.path.expanduser("~/.claude/settings.json")
    craw = open(cp, encoding="utf-8").read()
    cd = json.loads(craw)
    env = cd.setdefault("env", {})
    newv = {
        "ANTHROPIC_BASE_URL": str(claude.get("base_url") or ""),
        "CLAUDE_CODE_MAX_CONTEXT_TOKENS": str(claude.get("ctx") or ""),
        "CLAUDE_CODE_MAX_OUTPUT_TOKENS": str(claude.get("out") or ""),
    }
    cl_changed = any(str(env.get(k)) != v for k, v in newv.items())
    if cl_changed:
        env.update(newv)
        cnew = json.dumps(cd, ensure_ascii=False, indent=2)
        if craw.endswith("\n"):
            cnew += "\n"
        _atomic_write(cp, cnew)
    else:
        cnew = craw
    out["claude_sha256"] = hashlib.sha256(cnew.encode("utf-8")).hexdigest()
    out["claude_changed"] = cl_changed
    out["claude_base_url"] = str(claude.get("base_url") or "")
out["ok"] = True
print(json.dumps(out, ensure_ascii=False))
"""


def align_station_agents(station: str, check_only: bool = False, force: bool = False) -> dict:
    """对齐单站编程 agent 模型配置（opencode 模型清单/默认模型 + Claude Code 入口）。

    check_only=True ⇒ 只报告漂移（不改站、不改基线）；patrol / 门禁使用。
    """
    st = str(station or "").upper()
    if st not in STATIONS:
        return {"ok": False, "station": st, "error": "station 必须是 A/B/C"}
    probe = probe_agent_models(st)
    if not probe.get("reachable"):
        return {"ok": False, "station": st, "reachable": False,
                "error": f"{st} 站不可达", "drift": []}
    if not probe.get("ok"):
        return {"ok": False, "station": st, "reachable": True, "drift": [],
                "error": f"{st} 站 opencode 配置解析失败: {probe.get('error')}"}
    exp = _expected_opencode_providers()
    provs = probe.get("providers") or {}
    drift = []
    for pname in ("local", "strixfold", "crucible"):
        want_spec = exp.get(pname) or {}
        if not want_spec:
            continue
        want = set((want_spec.get("models") or {}).keys())
        have = set(((provs.get(pname) or {}).get("models") or {}).keys())
        if want != have:
            drift.append(f"opencode provider `{pname}` 模型清单不符: 期望 {sorted(want)} / 实际 {sorted(have)}")
        base = str((provs.get(pname) or {}).get("baseURL") or "")
        if base and want_spec.get("baseURL") and base.rstrip("/") != str(want_spec["baseURL"]).rstrip("/"):
            drift.append(f"opencode provider `{pname}` baseURL 不符: {base} ≠ {want_spec['baseURL']}")
    tmodel, tprof = expected_agent_target(probe)
    if tmodel and probe.get("model") != tmodel:
        drift.append(f"opencode 默认模型未对齐在线本地模型: 当前 {probe.get('model')!r} → 应为 {tmodel!r}")
    if tprof and probe.get("claude_profile") != tprof:
        drift.append(f"Claude Code 入口未对齐在线本地模型: 当前 "
                     f"{probe.get('claude_profile') or (probe.get('claude') or {}).get('base_url')!r} → 应为 {tprof!r}")
    target = {"model": tmodel or "", "profile": tprof or ""}
    if check_only:
        return {"ok": not drift, "station": st, "aligned": not drift, "drift": drift,
                "target": target, "model": probe.get("model"), "profile": probe.get("claude_profile"),
                "health": probe.get("health") or {}}
    if not drift and not force:
        # 已对齐时也把本文件基线与站上实际 sha 对齐（例如上一次写盘成功但响应解析失败/人工修过基线）
        try:
            if probe.get("sha256"):
                update_opencode_sha_baseline(st, str(probe["sha256"]))
            csha = str((probe.get("claude") or {}).get("sha256") or "")
            if csha:
                update_claude_sha_baseline(st, csha)
        except Exception as e:
            return {"ok": False, "station": st, "aligned": True, "changed": False,
                    "drift": [], "error": f"基线同步失败: {type(e).__name__}: {e}",
                    "target": target, "model": probe.get("model"),
                    "profile": probe.get("claude_profile"), "health": probe.get("health") or {}}
        return {"ok": True, "station": st, "aligned": True, "changed": False,
                "drift": [], "target": target, "model": probe.get("model"),
                "profile": probe.get("claude_profile"), "health": probe.get("health") or {}}
    claude_payload = None
    if tprof:
        prof = claude_profiles().get(tprof) or {}
        if prof:
            claude_payload = {
                "base_url": prof.get("base_url") or "",
                "ctx": _profile_value(prof.get("context_tokens"), st),
                "out": _profile_value(prof.get("output_tokens"), st),
            }
    payload = {"providers": exp, "model": tmodel or "", "claude": claude_payload}
    b64 = base64.b64encode(json.dumps(payload, ensure_ascii=False).encode("utf-8")).decode("ascii")
    cmd = ("AGENT_ALIGN_B64='" + b64 + "' python3 - <<'AGENT_ALIGN_PY'\n"
           + _AGENT_ALIGN_PY + "\nAGENT_ALIGN_PY")
    ok, out = ssh_run(st, cmd, timeout=30)
    data = None
    for line in (out or "").splitlines():
        s = line.strip()
        if s.startswith("{"):
            try:
                data = json.loads(s)
            except ValueError:
                pass
    if not ok or not data or not data.get("ok"):
        return {"ok": False, "station": st, "error": f"{st} 站写 agent 配置失败: {(out or '').strip()[:200]}",
                "drift": drift}
    base_ok, base_err = True, ""
    try:
        if data.get("opencode_sha256"):
            update_opencode_sha_baseline(st, str(data["opencode_sha256"]))
        if data.get("claude_sha256"):
            update_claude_sha_baseline(st, str(data["claude_sha256"]))
    except Exception as e:
        base_ok, base_err = False, f"{type(e).__name__}: {e}"
    msg = (f"[{st}] agent 对齐: opencode model={data.get('model')} ({'已变更' if data.get('opencode_changed') else '无变化'})"
           f" · Claude={'→ ' + str(data.get('claude_base_url')) if data.get('claude_base_url') else '保持'}"
           f" ({'已变更' if data.get('claude_changed') else '无变化'})"
           f" · 基线{'已同步' if base_ok else '同步失败: ' + base_err}")
    return {"ok": base_ok, "station": st, "aligned": True, "changed": bool(
                data.get("opencode_changed") or data.get("claude_changed")),
            "drift": drift, "target": target, "model": data.get("model"),
            "profile": tprof or probe.get("claude_profile"),
            "claude_base_url": data.get("claude_base_url", ""),
            "opencode_sha256": data.get("opencode_sha256", ""),
            "claude_sha256": data.get("claude_sha256", ""),
            "log": msg}


def align_all_stations(check_only: bool = False, stations=("A", "B", "C")) -> dict:
    """三站并行对齐（或 --check）；返回 {station: result}。"""
    res = {}
    threads = []
    for st in stations:
        t = threading.Thread(target=lambda s=st: res.__setitem__(s, align_station_agents(s, check_only=check_only)))
        t.start()
        threads.append(t)
    for t in threads:
        t.join()
    return {st: res.get(st, {"ok": False, "station": st, "error": "线程未回填", "drift": []})
            for st in stations}


def agent_alignment_patrol(reach, info, detail, warn) -> None:
    """rpc_check stations 的 (a2) 段：三站编程 agent 模型配置对齐巡检（复用 align --check 实现）。"""
    try:
        al = align_all_stations(check_only=True)
    except Exception as e:
        warn.append(f"agent 模型对齐巡检跳过: {type(e).__name__}: {e}")
        return
    for st in reach:
        r = (al or {}).get(st) or {}
        if not r:
            continue
        if r.get("ok") and r.get("aligned"):
            info.append(f"{st} 站编程 agent 模型配置已对齐"
                        f"（opencode={r.get('model')} / Claude={r.get('profile') or '—'}）")
        elif r.get("drift"):
            detail.append(f"{st} 站编程 agent 模型配置未对齐: " + "; ".join(r.get("drift") or [])
                          + " —— 运行 `py ops/cluster.py agent align` 修复")
        elif not r.get("ok"):
            detail.append(f"{st} 站 agent 模型对齐巡检失败: {r.get('error') or r}")


def auto_align_agents_after_change() -> dict:
    """load/unload 成功后的自动对齐钩子（失败只打印警告，不改变命令退出码）。"""
    try:
        res = align_all_stations(check_only=False)
    except Exception as e:
        print(f"[cluster] ⚠ agent 自动对齐异常（不影响 load/unload 结果）: {type(e).__name__}: {e}")
        return {}
    for st in ("A", "B", "C"):
        r = res.get(st) or {}
        if r.get("changed"):
            print(f"[cluster] agent 自动对齐 {r.get('log')}")
        elif not r.get("ok"):
            print(f"[cluster] ⚠ agent 自动对齐 {st} 未完成: {r.get('error')}")
    return res
