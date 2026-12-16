#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
cluster_web.py — cluster.py web 子命令: 傻瓜式推理框架管理 Web UI (按需服务, 主控站)
零外部框架依赖 (纯 stdlib http.server + paramiko)。用 Ctrl-C 退出即停, 不常驻。

用法:
    python ops/cluster.py web [--host 127.0.0.1] [--port 8095] [--token <可选>]

端点:
    GET  /            单页 HTML (公开)
    GET  /api/status  三站框架状态 + 引擎 :8080 + 加载实例  (需 token)
    GET  /api/ttl     三站空闲 TTL 状态 (开关/阈值/定时器/空闲秒/最近动作)  (需 token)
    GET  /api/agent-models  三站 opencode 默认模型/可选项/健康 + Claude 只读  (需 token)
    POST /api/load    {alias, station?} 加载模型（引擎由模型专用配方自动判定） (需 token)
    POST /api/unload  三站并行卸载                          (需 token)
    POST /api/backend {alias, backend} 显式后端覆盖（legacy 兼容入口） (需 token)
    POST /api/agent-model {station, model} 切换单站 opencode 默认模型（同步 sha 基线） (需 token)
    POST /api/claude-profile {station, profile} 切换单站 Claude Code 入口 profile（同步 sha 基线） (需 token)
    POST /api/ttl-toggle {station?, action:enable|disable, ttl?, dry_run?} 开关空闲 TTL (需 token)

鉴权: X-Auth-Token header; 首次 401 前端弹 token 存 localStorage。
设计: spec/d2-cluster-cli/  .trae/documents/cluster-web-ui-实现计划.md
"""
import io
import os
import re
import sys
import json
import time
import hmac
import socket
import hashlib
import secrets
import contextlib
import threading
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, unquote, urlparse

import cluster  # 复用 ssh_run / probe_frames / cmd_load / cmd_unload / BACKENDS / ROUTE 等

WEB_HOST = "127.0.0.1"
WEB_PORT = 8095

# 前端模型清单改为 /api/models 动态渲染 (2026-09-15):
# 旧实现 _model_suggestions() 只返回 ROUTE(2)+RPC_MODELS(2) 共 4 个静态名字, 与实际
# 可加载模型 (站上 /data/models/gguf/*/*/, 10+) 严重不符 —— 见 _station_models 注释。


def _collect_status():
    """聚合三站: 框架探测 + 引擎 :8080 health + 加载实例。返回可 JSON 化 dict。

    并行说明 (2026-09-14, 修 CHECKLIST F19): 复用 cluster 里**已并行**的
    collect_frames() / collect_status(), 而不是逐站串行调用 (原实现为
    3×probe_frames + 3×probe_station 串行 = 9 次 ssh, 实测 129.6s)。
    2026-09-16 (ADR-0006): 那次修复只治了"串行 + 每进程一次解析"; 现在 A/B 的 host
    已绑定 LAN IPv4 (cluster.STATIONS), 解析成本根本身消失 ⇒ 本页也不再受该因素影响。
    """
    fd = cluster.collect_frames()      # 三站并行
    st_status = cluster.collect_status(with_list=False)   # 三站并行; 跳过慢的 infer-list
    base = {"time": st_status["time"], "stations": {}}
    for st in ("A", "B", "C"):
        f = fd.get(st, {})
        ps = st_status["stations"].get(st, {})
        fr = {}
        for name in ("llama", "unsloth", "vllm", "litellm", "opencode", "claude", "strixfold"):
            status, detail = f.get("frames", {}).get(name, ("Unknown", ""))
            fr[name] = {"status": status, "detail": detail}
        base["stations"][st] = {
            "reachable": f.get("reachable", False),
            "frames": fr,
            "engine": ps.get("llama", "?"),
            "loaded": ps.get("loaded", "?"),
        }
    return base


# ── 模型清单 (2026-09-15 新增) ────────────────────────────────
# 为什么: 旧实现 _model_suggestions() 只把 ROUTE(2) + RPC_MODELS(2) 共 4 个名字
# 塞进下拉框。而站上实际可加载模型有 10+ 个 —— infer-load 扫的是
# /data/models/gguf/*/*/ 并按需**自动生成 conf**, 所以"有权重 = 可加载"。
# 结果: B/C 站的 MiniMax-M2.7 等根本不在下拉里, 用户既看不到也点不了。
# 新实现直扫站上模型库 (与 infer-load 同一数据源), 保证"页面所见 = 站上可加载"。
_MODEL_SCAN = (
    "echo '===M==='; "
    # 深度用 -mindepth 2 不限上限: 实测三种落点 (仓库级直放 / 模型目录 / 模型目录下的量化子目录),
    # 早期写 -mindepth 3 会漏掉"仓库级直放"那一类 (B 站 davidau-q38-27b-q4k, 有 conf、能加载,
    # 却在清单里看不到)。分组规则见 cluster.group_by_model。
    "find -L /data/models/gguf -mindepth 2 -name '*.gguf' ! -name 'mmproj*' -printf '%s|%p\\n' 2>/dev/null; "
    "echo '===C==='; ls /etc/llama-instances/ 2>/dev/null; "
    # 物理库与聚合视图的差集 = 孤儿 (物理库有、聚合视图无 → 清单看不到、也加载不了)。
    # 见 cluster._scan_models 的说明; 这里并进同一次 ssh, 避免多一轮往返。
    "echo '===PHY==='; find -L ~/.lmstudio/models -mindepth 2 -maxdepth 2 -type d 2>/dev/null "
    "| sed 's|.*/models/||' | sort; "
    "echo '===AGG==='; find -L /data/models/gguf -mindepth 2 -maxdepth 2 -type d 2>/dev/null "
    "| sed 's|.*/gguf/||' | sort; "
    "echo '===BRK==='; find /data/models/gguf -mindepth 2 -maxdepth 2 -type l "
    "! -exec test -e {} \\; -print 2>/dev/null | sed 's|.*/gguf/||' | sort; "
    # P1-6 模型元数据 (原生 ctx / 量化 / conf 加载参数): 并进同一次 ssh。
    # 采集器与解析器都在 cluster.py —— 单一定义点, CLI `models meta` 复用同一份。
    + cluster._MODEL_META_SCAN
)


def _alias_of(model_dir: str) -> str:
    """目录名 → infer-load 别名 (单一定义点在 cluster.alias_of)。"""
    return cluster.alias_of(model_dir)



def _station_models(st: str) -> dict:
    """单站: 模型库清单 (含大小/conf 状态/是否已加载/元数据) + 引擎态。"""
    d = {"station": st, "reachable": False, "engine": "?", "loaded": "?", "models": []}
    # timeout 120: 这次 ssh 里含 find + 每个 gguf 一次 gguf-meta (实测单站 0.5~15s, 视模型数)
    ok, out = cluster.ssh_run(st, _MODEL_SCAN, timeout=120)
    if not ok:
        return d
    d["reachable"] = True
    m_part, _, tail = out.partition("===C===")
    c_part, _, phy_agg = tail.partition("===PHY===")
    phy_raw, _, rest_agg = phy_agg.partition("===AGG===")
    agg_raw, _, rest_brk = rest_agg.partition("===BRK===")
    # BRK 段**必须**在 ===G=== 处截断: 后面还有 P1-6 的元数据段, 不截断会把
    # 每条元数据行都当成一个"断链"(2026-09-15 实测踩到: 断链数被虚报为 10/29/17)。
    brk_raw, _, _meta = rest_brk.partition("===G===")
    # 孤儿 = 物理库有、聚合视图无 (→ 清单看不到、infer-load 也找不到, 需补软链)
    # 断链 = 聚合视图里的软链指向不存在的目标 (真目录不算, 见 cluster._scan_models)
    phy_set = {x.strip() for x in phy_raw.splitlines() if x.strip()}
    agg_set = {x.strip() for x in agg_raw.splitlines() if x.strip()}
    d["unmanaged"] = sorted(phy_set - agg_set)
    d["broken"] = sorted(x.strip() for x in brk_raw.splitlines() if x.strip())
    size_of = {}
    for line in m_part.replace("===M===", "").splitlines():
        line = line.strip()
        if "|" not in line:
            continue
        sz, _, path = line.partition("|")
        try:
            size_of[path] = size_of.get(path, 0) + int(sz)
        except ValueError:
            pass
    # 模型粒度 (repo, model_dir) 的单一定义点在 cluster.group_by_model —— 它也处理
    # "仓库级直放"(<repo>/<file>.gguf) 这一形态, 见其 docstring。
    groups = cluster.group_by_model(size_of)
    sizes = {k: sum(size_of[p] for p in ps) for k, ps in groups.items()}
    # P1-6 元数据: 原生 ctx / 量化 / conf 加载参数 (解析器与 CLI 共用)
    meta = cluster.parse_model_meta(out)
    gguf_meta, conf_params = meta["gguf"], meta["params"]
    confs = {c for c in c_part.split() if c.endswith(".env")}
    ps = cluster.probe_station(st, with_list=False)
    d["engine"] = ps.get("llama", "?")
    d["loaded"] = ps.get("loaded", "?")
    loaded_low = (ps.get("loaded") or "").lower()
    for (repo, model), sz in sorted(sizes.items()):
        alias = _alias_of(model or repo)
        disp = re.sub(r"-GGUF$", "", model or repo, flags=re.I)
        # 已加载判定: A 站 unsloth 报的是 "gpt-oss-120b-MXFP4", 目录名是 "gpt-oss-120b-GGUF",
        # 故用"显示名的首个词段"做包含匹配 (gpt-oss-120b / m27 / qwen3.8 等前缀足够区分)。
        stem = disp.lower().split("-")[0]
        rep = cluster.pick_representative(groups[(repo, model)])
        gm = gguf_meta.get(rep, {})
        quant, quant_src = cluster.resolve_quant(alias, rep)
        d["models"].append({
            "alias": alias,
            "display": disp,
            "repo": repo,
            "size_gb": round(sz / 1073741824, 1),
            "has_conf": (alias + ".env") in confs,
            "loaded": bool(loaded_low) and bool(stem) and stem in loaded_low,
            # ── P1-6 元数据 ──
            # ctx_native: 模型自带上下文上限 (GGUF); ctx: 站上 conf 的实际加载值。
            # 两者常不同 (如 qwen3.8-27b-mtp 原生 262144 / B 站按 32768 加载) ——
            # 它们回答的是不同问题, 故并列暴露, 不合并。
            "ctx_native": gm.get("ctx"),
            "arch": gm.get("arch") or "",
            "quant": quant,
            "quant_src": quant_src,
            "params": conf_params.get(alias) or {},
        })
    # ── 2026-12-14: 容器化模型（Qwen 系列）并入清单 ──────────────────────────
    # 为什么必须单独并: 它们是 `.hgn` + docker 容器，**不在 GGUF 扫描/聚合视图**里，
    # 于是页面上完全看不到、也没有加载入口（用户 2026-12-14 反馈）。
    # 配方单一真值 = cluster.CONTAINER_MODELS；size 取配方 assets 下限之和（页面标 ≥）。
    for _al in sorted(cluster.CONTAINER_MODELS):
        _spec = cluster.CONTAINER_MODELS[_al]
        _env = dict(e.split("=", 1) for e in (_spec.get("env") or []) if "=" in e)
        _gb = sum(int(a.get("min_bytes") or 0) for a in (_spec.get("assets") or [])) / 1073741824.0
        d["models"].append({
            "alias": _al,
            "display": _al,
            "repo": "container: " + str(_spec.get("image", "")).split("/")[-1].split("@")[0],
            "size_gb": round(_gb, 1) if _gb else 0,
            "size_note": "≥" if _gb else "",
            "has_conf": True,          # 配方即参数，站点不需要 conf
            "container": True,
            "backend": _spec.get("backend") or "halogen",
            "loaded": bool(loaded_low) and _al in loaded_low,
            "ctx_native": None,
            "arch": "hgn",
            "quant": None,
            "quant_src": None,
            "params": {"ctx": _env.get("HALOGEN_CTX"), "backend": _spec.get("backend"),
                       "port": "8080"},
        })
    # ── 2026-12-16 (ADR-0018): StrixFold 双机 pair 条目（A/B 两站可见同一别名）────────
    # 与容器模型同样是「不在 GGUF 扫描/聚合视图里」的配方模型：配方单一真值 =
    # cluster.STRIXFOLD_MODELS；loaded 由 probe_station 的 strixfold 探测（A health / 两站进程）。
    for _al in sorted(getattr(cluster, "STRIXFOLD_MODELS", {}) or {}):
        _spec = cluster.STRIXFOLD_MODELS[_al]
        if st not in (_spec.get("rank0"), _spec.get("rank1")):
            continue
        _sz = _spec.get("size_gb") or {}
        _gb = _sz.get(st, 0) if isinstance(_sz, dict) else _sz
        d["models"].append({
            "alias": _al,
            "display": _al,
            "repo": "strixfold: pair %s+%s" % (_spec.get("rank0"), _spec.get("rank1")),
            "size_gb": _gb or 0,
            "size_note": "≈" if _gb else "",
            "has_conf": True,
            "container": False,
            "pair": True,
            "backend": _spec.get("backend") or "strixfold",
            "loaded": bool(ps.get("strixfold")),
            "ctx_native": 1048527,
            "arch": "strixfold",
            "quant": "EXL3-2.9bpw",
            "quant_src": None,
            "params": {"ctx": 1048527, "backend": _spec.get("backend"),
                       "port": _spec.get("port")},
        })
    return d


def _collect_models():
    """三站模型清单聚合 (并行)。耗时主要在站上 find, 三站并行 ~数秒。"""
    res = {}
    threads = [threading.Thread(target=lambda s=st: res.__setitem__(s, _station_models(s)))
               for st in ("A", "B", "C")]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return {"time": time.strftime("%Y-%m-%d %H:%M:%S"),
            "stations": {st: res.get(st, {}) for st in ("A", "B", "C")}}


def _collect_metrics():
    """三站引擎指标聚合 (并行): 内层端口 + Prometheus /metrics + /slots。

    数据源是 llama.cpp 原生端点 (见 cluster.probe_metrics), 不引入 exporter/时序库。
    """
    res = {}
    threads = [threading.Thread(target=lambda s=st: res.__setitem__(s, cluster.probe_metrics(s)))
               for st in ("A", "B", "C")]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return {"time": time.strftime("%Y-%m-%d %H:%M:%S"),
            "stations": {st: res.get(st, {}) for st in ("A", "B", "C")}}


def _collect_versions():
    """三站引擎版本矩阵 (并行)。P1-3: 暴露版本漂移与受控路径完整性缺口。"""
    res = {}
    threads = [threading.Thread(target=lambda s=st: res.__setitem__(s, cluster.probe_versions(s)))
               for st in ("A", "B", "C")]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return {"time": time.strftime("%Y-%m-%d %H:%M:%S"),
            "stations": {st: res.get(st, {}) for st in ("A", "B", "C")}}


def _collect_reqlog(n: int = 200):
    """三站引擎请求/token 统计聚合 (P2-3)。

    只读: 取回各站采样日志的最近 N 条, 聚合在**主控侧**(与 CLI 共用
    cluster._reqlog_aggregate) —— 聚合口径只有一处实现。
    不给"请求数": /metrics 实测无 requests 计数器 (只有两个 gauge)。
    """
    res = {}
    threads = [threading.Thread(target=lambda s=st: res.__setitem__(
        s, cluster._reqlog_station(s, "tail", n))) for st in ("A", "B", "C")]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    out = {}
    for st in ("A", "B", "C"):
        r = res.get(st) or {}
        recs = r.get("recs") or []
        agg = cluster._reqlog_aggregate(recs) if recs else None
        if agg:
            agg["ports"] = sorted(agg["ports"])
            agg["engines"] = sorted(agg.get("engines") or [])
        out[st] = {"ok": bool(r.get("ok")), "samples": len(recs), "agg": agg}
    return {"time": time.strftime("%Y-%m-%d %H:%M:%S"), "stations": out,
            "file": "~/.local/share/rpc/reqlog.jsonl"}


def _collect_ttl():
    """三站空闲 TTL 状态聚合 (P2-5, 并行)。只读: 取各站 cluster-ttl --status --json。

    状态解析复用 cluster._ttl_parallel (与 CLI `ttl status` 同一份实现) —— 单一定义点。
    """
    res = cluster._ttl_parallel(["A", "B", "C"])
    try:
        sf_pairs = cluster.strixfold_pair_status()
    except Exception:
        sf_pairs = {}
    out = {}
    for st in ("A", "B", "C"):
        r = res.get(st) or {}
        s = r.get("state") or {}
        out[st] = {"deployed": bool(r.get("deployed")), "unit": bool(r.get("unit")),
                   "timer_enabled": r.get("timer_enabled"), "timer_active": r.get("timer_active"),
                   "enabled": s.get("enabled"), "ttl_s": s.get("ttl_s"),
                   "conf_dry_run": s.get("conf_dry_run"),
                   "engine_pid": s.get("engine_pid"), "engine_port": s.get("engine_port"),
                   "idle_s": s.get("idle_s"), "gtt_gib": s.get("gtt_gib"),
                   "last_action": s.get("last_action")}
    return {"time": time.strftime("%Y-%m-%d %H:%M:%S"), "stations": out,
            "strixfold_pairs": sf_pairs}


def _collect_agent(limit: int = 20):
    """三站 agent 任务视图聚合 (P1, 只读)。取数与 CLI `agent` **共用 cluster 的实现**。

    两块数据: 已完成的派发台账(+run 详情) / 运行中节拍。**口径分列 + 新鲜度自显**是本项的两条
    硬要求 (调研 §4.2): 产出是**字节口径**(不是 token), 且必须能看出数据是多久以前的。
    """
    rows, note = cluster.agent_runs(limit)
    beats = cluster.agent_live(["A", "B", "C"])
    working = [b for b in beats if b.get("running")]
    return {"time": time.strftime("%Y-%m-%d %H:%M:%S"),
            "limit": limit, "note": note,
            "beat_stale_s": cluster.AGENT_BEAT_STALE_S,
            "ledger_freshness": cluster.agent_ledger_freshness(rows),
            "live": beats, "runs": rows,
            "summary": {"working": len(working),
                        "finished": len([b for b in beats if not b.get("running") and not b.get("error")]),
                        "unreachable": len([b for b in beats if b.get("error")]),
                        "stale": len([b for b in beats if b.get("stale") and b.get("running")])}}


# ── 受理区跨项目进度 + 待办聚合 (ADR-0008) ─────────────────────────
# 读 inbox/<proj>-<date>/40_state/STATE.json → 派生下一动作 (待办聚合, 无需用户手动给提示词)。
# 分组: action(需动作,高亮: waiting/plan-review/release) · active(进行中) · closed(已关闭,折叠)。
INBOX_ROOT = cluster.REPO_ROOT / "inbox"
# 状态机真值**已收敛**到 inventory/inbox.yaml (D6-P1-2 M-5/M-6) —— 本文件不再各抄一份。
# 消费形态: states 映射 -> 白名单/下一动作/分组三者由同一份真值派生 (改一处即全改)。
_INBOX_YAML = cluster.REPO_ROOT / "inventory" / "inbox.yaml"


def _load_inbox_truth():
    """读受理状态机真值 (inventory/inbox.yaml 的 `states:` 段)。

    失败**不静默兜底**(抛出) —— 真值源坏掉时宁可让 cluster_web 启动即错, 也不显示一份假状态机。
    """
    import yaml
    data = yaml.safe_load(_INBOX_YAML.read_text(encoding="utf-8"))
    states = data.get("states") if isinstance(data, dict) else None
    if not isinstance(states, dict):
        raise ValueError(f"{_INBOX_YAML} 缺 `states:` 映射段")
    return states


_INBOX_TRUTH = _load_inbox_truth()
INBOX_STATES = set(_INBOX_TRUTH)
# 状态 → 下一动作 (待办聚合; 与 inbox/README §3 状态机同源)
_INBOX_NEXT = {k: (v or {}).get("next", "") for k, v in _INBOX_TRUTH.items()}
# 状态 → 待办分组 (action/active/closed) —— 分组也来自真值, 不再靠 `else ⇒ closed` 兜底
_INBOX_GROUP = {k: (v or {}).get("group", "closed") for k, v in _INBOX_TRUTH.items()}
# 状态 → 看板徽章类 (ok/warn/err/none) —— 由真值 `badge` 派生 (原为前端 JS 里第 5 份硬编码)
_INBOX_BADGE = {k: (v or {}).get("badge", "err") for k, v in _INBOX_TRUTH.items()}


def _collect_inbox():
    """受理区跨项目进度 + 待办聚合。纯本地, 无站上依赖。"""
    rows = []
    if INBOX_ROOT.is_dir():
        for d in sorted(p for p in INBOX_ROOT.iterdir() if p.is_dir()):
            if d.name.startswith("_"):
                continue
            st, ts, broken, note = "no-state", "", "", ""
            f = d / "40_state" / "STATE.json"
            if f.is_file():
                try:
                    j = json.loads(f.read_text(encoding="utf-8"))
                    st = j.get("state", "no-state")
                    ts = j.get("updated_at", "")
                except Exception:
                    st, broken = "BAD-JSON", "STATE.json 非法"
            # 分组直接取自真值 (no-state/BAD-JSON 非法态 => closed, 与旧兜底行为一致)
            group = _INBOX_GROUP.get(st, "closed")
            next_action = note or _INBOX_NEXT.get(st, "未知状态")
            rows.append({"dir": d.name, "state": st, "updated_at": ts,
                         "next": next_action, "group": group, "broken": broken})
    action_n = sum(1 for r in rows if r["group"] == "action")
    active_n = sum(1 for r in rows if r["group"] == "active")
    return {"time": time.strftime("%Y-%m-%d %H:%M:%S"),
            "rows": rows,
            "summary": {"total": len(rows), "action": action_n, "active": active_n}}


def _collect_planes():
    """凭据 / Provider / 出站 三平面聚合 (统一入口的 ②③ 平面)。"""
    sec, pv, eg = {}, {}, {}
    threads = []
    for st in ("A", "B", "C"):
        threads.append(threading.Thread(target=lambda s=st: sec.__setitem__(s, cluster.probe_secrets(s))))
        threads.append(threading.Thread(target=lambda s=st: pv.__setitem__(s, cluster.probe_providers(s))))
        threads.append(threading.Thread(target=lambda s=st: eg.__setitem__(s, cluster.probe_egress_station(s))))
    for t in threads:
        t.start()
    for t in threads:
        t.join()

    out = {"time": time.strftime("%Y-%m-%d %H:%M:%S"), "secrets": {}, "providers": {}, "egress": {}}
    for st in ("A", "B", "C"):
        state, note = cluster._secrets_verdict(sec.get(st, {}))
        out["secrets"][st] = {"state": state, "note": note}
        d = pv.get(st, {}) or {}
        out["providers"][st] = {"opencode": d.get("opencode", {}), "claude": d.get("claude", {}),
                                "strixfold": {"tunnel": d.get("tunnel", {}),
                                              "wrapper": d.get("wrapper", {})}}
        r = eg.get(st, {}) or {}
        out["egress"][st] = {"http": r.get("http"), "time": r.get("time"), "info": r.get("info", {})}
    return out


def _collect_agent_models():
    """三站 Agent 模型聚合 (并行, 只读): opencode 默认模型/可选/健康 + Claude 只读。

    写操作走 POST /api/agent-model → cluster.switch_opencode_model（实现复用 cluster_secrets：
    只改顶层 "model"、原子写、同步 inventory/agent-runtime.yaml 逐站 sha256 基线）。
    """
    res = {}
    threads = [threading.Thread(target=lambda s=st: res.__setitem__(s, cluster.probe_agent_models(s)))
               for st in ("A", "B", "C")]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return {"time": time.strftime("%Y-%m-%d %H:%M:%S"),
            "default": getattr(cluster, "AGENT_MODEL_DEFAULT", ""),
            "stations": {st: res.get(st, {}) for st in ("A", "B", "C")}}


def _run_capture(fn):
    """在后台线程执行 fn (write 到 stdout 会被捕获), 返回 {rc, log}。"""
    buf = io.StringIO()
    result = {}

    def _target():
        with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
            result["rc"] = fn()

    t = threading.Thread(target=_target)
    t.start()
    t.join()
    return {"rc": result.get("rc", 1), "log": buf.getvalue()}


def _load_action(alias, backend):
    if backend is None:
        rc = cluster.cmd_load(alias)
    else:
        # 换后端与加载同为 cmd_load(alias, backend); 白名单校验已在 cmd_load 内
        rc = cluster.cmd_load(alias, backend)
    return rc


def _token_eq(a, b) -> bool:
    """常量时间比较（P1 #10）。空值/非字符串 ⇒ False；统一转 bytes 以兼容非 ASCII。"""
    if not a or not b:
        return False
    try:
        return hmac.compare_digest(a.encode("utf-8"), b.encode("utf-8"))
    except (AttributeError, TypeError):
        return False


def _mask_token(t: str) -> str:
    """日志用掩码：前 4 位 + sha256 前 8 位；不输出完整 token。"""
    h = hashlib.sha256(t.encode("utf-8")).hexdigest()[:8]
    return f"{t[:4]}…{h}" if len(t) > 4 else f"…{h}"


def _startup_lines(port, token, token_file, host) -> list:
    """启动日志（纯函数，便于测试断言"不含完整 token"）。"""
    lines = [
        "[cluster-web] 三机推理框架管理 UI 已启动 (按需服务, Ctrl-C 退出)",
        f"[cluster-web]   token: {_mask_token(token)}"
        + (f" (文件 {token_file})" if token_file else " (来自 --token)"),
        f"[cluster-web]   打开: http://127.0.0.1:{port}/  "
        f"(loopback 首次用 ?token= 引导；token 见{'文件' if token_file else '启动参数'})",
        f"[cluster-web]   监听: {port} (localhost 与 127.0.0.1 均可用)",
    ]
    if host not in ("127.0.0.1", "localhost", "::1"):
        lines.append("[cluster-web]   ⚠ 已绑定非 loopback：?token= 引导已禁用，"
                     "仅允许 X-Auth-Token header / rpc_token Cookie 鉴权")
    return lines


class Handler(BaseHTTPRequestHandler):

    server_version = "ClusterWeb/0.1"
    _token = ""
    _page = ""
    _host = "127.0.0.1"

    def _auth_ok(self):
        """Header 或 Cookie 任一通过；比较必须用 _token_eq（常量时间）。"""
        cands = [self.headers.get("X-Auth-Token") or ""]
        raw = self.headers.get("Cookie") or ""
        for part in raw.split(";"):
            k, _, v = part.strip().partition("=")
            if k == "rpc_token":
                cands.append(unquote(v))
                break
        return any(_token_eq(c, self._token) for c in cands)

    def _common_headers(self, code):
        self.send_header("Referrer-Policy", "no-referrer")
        if code in (302, 401):
            self.send_header("Cache-Control", "no-store")

    def _json(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self._common_headers(code)
        self.end_headers()
        self.wfile.write(body)

    def _text(self, code, text, ctype="text/html; charset=utf-8"):
        body = text.encode("utf-8") if isinstance(text, str) else text
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self._common_headers(code)
        self.end_headers()
        self.wfile.write(body)

    def _redirect(self, location, cookie=None):
        self.send_response(302)
        self.send_header("Location", location)
        if cookie:
            self.send_header("Set-Cookie", cookie)
        self.send_header("Content-Length", "0")
        self._common_headers(302)
        self.end_headers()

    def _bootstrap_allowed(self):
        """`?token=` 引导只在 loopback 绑定 + loopback 客户端时允许。"""
        return (self._host in ("127.0.0.1", "localhost", "::1")
                and self.client_address[0] in ("127.0.0.1", "::1"))

    def log_message(self, fmt, *args):
        """默认实现会打印含 query 的 requestline ⇒ 把 token 值脱敏。"""
        msg = re.sub(r"([?&]token=)[^&\s\"]+", r"\1***", fmt % args)
        super().log_message("%s", msg)

    def _body_json(self):
        try:
            length = int(self.headers.get("Content-Length", 0))
            if length:
                return json.loads(self.rfile.read(length).decode("utf-8"))
        except Exception:
            pass
        return {}

    def do_GET(self):
        # ⚠️ 必须先剥离 query string! `self.path` 形如 "/?token=xxx",
        # 直接与 "/" 比较会失配 → 免输链接 /?token=… 会返回 {"error":"not found"}。
        # 2026-09-15 实测踩到: 只测了不带 query 的 "/", 漏测了带 token 的真实入口。
        # 2026-10-27 (P1 #10): query token 改为 **loopback 一次性引导** ——
        #   校验通过 ⇒ Set-Cookie + 302 到 "/"（history 里不留 query）；
        #   非 loopback 绑定 ⇒ 401，禁用引导（token 只能走 header/cookie）。
        u = urlparse(self.path)
        path = u.path
        if path in ("/", "/index.html"):
            qs = parse_qs(u.query)
            if "token" in qs:
                if not self._bootstrap_allowed():
                    return self._json(401, {"error": "unauthorized"})
                cand = qs["token"][0] if qs["token"] else ""
                if not _token_eq(cand, self._token):
                    return self._json(401, {"error": "unauthorized"})
                cookie = (f"rpc_token={quote(self._token, safe='')}; "
                          f"HttpOnly; SameSite=Strict; Path=/")
                return self._redirect("/", cookie=cookie)
            return self._text(200, self._page)
        if path == "/api/status":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_status())
        if path == "/api/models":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_models())
        if path == "/api/versions":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_versions())
        if path == "/api/metrics":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_metrics())
        if path == "/api/planes":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_planes())
        if path == "/api/reqlog":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_reqlog())
        if path == "/api/ttl":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_ttl())
        if path == "/api/agent":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_agent())
        if path == "/api/inbox":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_inbox())
        if path == "/api/agent-models":
            if not self._auth_ok():
                return self._json(401, {"error": "unauthorized"})
            return self._json(200, _collect_agent_models())
        return self._json(404, {"error": "not found"})

    def do_POST(self):
        if not self._auth_ok():
            return self._json(401, {"error": "unauthorized"})
        body = self._body_json()
        path = urlparse(self.path).path      # 同上: 剥离 query string
        if path == "/api/load":
            alias = (body.get("alias") or "").strip()
            station = (body.get("station") or "").strip().upper()
            if not alias:
                return self._json(400, {"error": "alias required"})
            if station:
                # 按站加载 (2026-09-15): 用户在某一站的模型列表里点了"加载",
                # 目标站已明确 → 走 cmd_load_on (跳过别名路由, 不再"猜站")。
                if station not in ("A", "B", "C"):
                    return self._json(400, {"error": f"bad station '{station}'"})
                res = _run_capture(lambda: cluster.cmd_load_on(station, alias, body.get("backend")))
            else:
                res = _run_capture(lambda: _load_action(alias, body.get("backend")))
            return self._json(200 if res["rc"] == 0 else 400, res)
        if path == "/api/backend":
            alias = (body.get("alias") or "").strip()
            backend = (body.get("backend") or "").strip()
            station = (body.get("station") or "").strip().upper()
            if not alias or not backend:
                return self._json(400, {"error": "alias and backend required"})
            if station:
                if station not in ("A", "B", "C"):
                    return self._json(400, {"error": f"bad station '{station}'"})
                res = _run_capture(lambda: cluster.cmd_load_on(station, alias, backend))
            else:
                res = _run_capture(lambda: cluster.cmd_load(alias, backend))
            return self._json(200 if res["rc"] == 0 else 400, res)
        if path == "/api/unload":
            station = (body.get("station") or "").strip().upper()
            if station:
                if station not in ("A", "B", "C"):
                    return self._json(400, {"error": f"bad station '{station}'"})
                res = _run_capture(lambda: cluster.cmd_unload_on(station))
            else:
                res = _run_capture(cluster.cmd_unload)
            return self._json(200 if res["rc"] == 0 else 400, res)
        if path == "/api/estimate":
            # 事前预估 (2026-09-15, P1-1): 提交加载前先算"能不能装下 / 该改哪个参数"。
            alias = (body.get("alias") or "").strip()
            station = (body.get("station") or "").strip().upper()
            if not alias:
                return self._json(400, {"error": "alias required"})
            if station and station not in ("A", "B", "C"):
                return self._json(400, {"error": f"bad station '{station}'"})
            if not station:
                try:
                    station = cluster.resolve_alias(alias)[0]
                except Exception:
                    station = None
                station = station or cluster.DEFAULT_STATION
            def _int(v):
                try:
                    return int(v) if v not in (None, "") else None
                except (TypeError, ValueError):
                    return None
            res = cluster.estimate_load(
                station, alias, _int(body.get("ctx")), _int(body.get("parallel")),
                (body.get("ctk") or "q8_0"), (body.get("ctv") or "q8_0"))
            return self._json(200 if res.get("ok") else 400, res)
        if path == "/api/models-link":
            # P1-2 模型全生命周期: 给"未纳管"模型补软链 (物理库有、聚合视图无 → 清单与加载都看不到)。
            # 只建软链, 不复制权重 —— 权重留在 ~/.lmstudio/models, /data/models/gguf 只是聚合视图。
            st = (body or {}).get("station")
            if st not in ("A", "B", "C"):
                return self._json(400, {"error": "station 必须是 A/B/C"})
            m = cluster._scan_models(st) or {}
            orph = m.get("orphans", [])
            logs = [cluster._link_model(st, x, dry=False) for x in orph]
            return self._json(200, {"ok": True, "station": st, "count": len(orph),
                                    "log": "\n".join(logs) if logs else "无孤儿, 无需补链"})
        if path == "/api/secrets-push":
            # 凭据管理: 从主控 secrets/stations/<st>/ 重下发三站 ~/.config/rpc/
            # (密钥轮换落地: 覆盖正本后在这里一键 push, 对齐审计 §16.3 ① 的闭环)。
            # 已在 do_POST 入口过了 token, 前端另有 confirm 二次确认。
            res = _run_capture(cluster._secrets_push)
            return self._json(200 if res["rc"] == 0 else 500, res)
        if path == "/api/reqlog-sample":
            # P2-3: 显式触发一次三站采样 (写盘是副作用, 故**不放进自动轮询**)。
            # 本项目不新增常驻采样服务 (方案 §5.4 边界); 要连续采样用主控站计划任务。
            lines, rc = [], 0
            for st in ("A", "B", "C"):
                r = cluster._reqlog_station(st, "sample")
                lines.append(f"{st} 站: {r.get('out') or '(无输出)'}")
                if not r.get("ok"):
                    rc = 1
            return self._json(200 if rc == 0 else 500,
                              {"ok": rc == 0, "log": "\n".join(lines)})
        if path == "/api/ttl-toggle":
            # P2-5 空闲 TTL 开关。**默认关**; 开启 = 站上每 60s 判一次, 引擎空闲 ≥ 阈值
            # 即执行 infer-unload (会一并停掉 RPC worker)。前端另有 confirm 二次确认。
            action = (body.get("action") or "").strip()
            st = (body.get("station") or "").strip().upper()
            if action not in ("enable", "disable"):
                return self._json(400, {"error": "action 必须是 enable|disable"})
            if st and st not in ("A", "B", "C"):
                return self._json(400, {"error": f"bad station '{st}'"})
            argv = [action] + (["--station", st] if st else [])
            if action == "enable":
                try:
                    argv += ["--ttl", str(int(body.get("ttl") or cluster.TTL_DEFAULT_S))]
                except (TypeError, ValueError):
                    return self._json(400, {"error": "ttl 必须是秒数"})
                if body.get("dry_run"):
                    argv.append("--dry-run")
            res = _run_capture(lambda: cluster.cmd_ttl(argv))
            return self._json(200 if res["rc"] == 0 else 400, res)
        if path == "/api/agent-model":
            # 三站 Agent 模型切换 (2026-12-16): 只改站上 opencode.jsonc 顶层 "model",
            # 并同步仓库侧 inventory/agent-runtime.yaml 的逐站 sha256 基线。
            # Claude Code 入口只读展示（settings.json 不动）。
            station = (body.get("station") or "").strip().upper()
            model = (body.get("model") or "").strip()
            if station not in ("A", "B", "C"):
                return self._json(400, {"error": f"bad station '{station}'"})
            if not model:
                return self._json(400, {"error": "model required"})
            r = cluster.switch_opencode_model(station, model)
            return self._json(200 if r.get("ok") else 400, r)
        if path == "/api/claude-profile":
            # 三站 Claude Code 入口 profile 切换 (2026-12-16): 只改 settings.json env 三项
            # （BASE_URL / 上下文 / 输出）+ 同步 inventory/agent-runtime.yaml 逐站 sha 基线。
            station = (body.get("station") or "").strip().upper()
            profile = (body.get("profile") or "").strip()
            if station not in ("A", "B", "C"):
                return self._json(400, {"error": f"bad station '{station}'"})
            if not profile:
                return self._json(400, {"error": "profile required"})
            r = cluster.switch_claude_profile(station, profile)
            return self._json(200 if r.get("ok") else 400, r)
        return self._json(404, {"error": "not found"})

    def log_message(self, fmt, *args):  # 静默访问日志, 保持控制台干净
        pass


PAGE_HTML = r"""<!DOCTYPE html>
<html lang="zh"><head><meta charset="utf-8">
<title>三机推理集群 · 框架管理</title>
<style>
/* ── 设计：Edward Tufte 信息设计原则 × GitHub Dark 调色板 ──
   为什么是这套：本页是“一个人每天看的运维台”，核心价值是高密度、诚实、可横向比较的数据
   ⇒ Tufte 的纪律（data-ink ratio / small multiples / 颜色只承载信息 / 表格如安静的公园）天然对口。
   配色取 GitHub 官方深色语义令牌（非“均匀深蓝 + 通用霓虹 glow”的 AI 通用解：
   GitHub Dark 是真实设计系统，颜色**只承状态语义**，无渐变、无 glow。）
   ⚠ 改配色务必同步 JS 侧的内联色（已全部改用本文件的 CSS 变量，见 var(--err)/var(--warn)）。 */
:root{
  /* GitHub Primer dark 语义令牌 */
  --bg:#0d1117; --card:#161b22; --inset:#010409; --line:#30363d; --line-mut:#21262d;
  --fg:#e6edf3; --mut:#8b949e; --dim:#6e7681;
  --accent:#58a6ff; --accent-emph:#1f6feb;
  --ok:#3fb950; --warn:#d29922; --err:#f85149;
  /* 语义底色（深色下用低饱和叠加，不用亮色块） */
  --ok-bg:#12261e; --warn-bg:#272115; --err-bg:#2d1618; --neutral-bg:#21262d;
  --row-action:#272115;      /* 需动作行：极淡底 + 左侧语义细规 */
  --radius:6px;
  --serif:Georgia,'Songti SC','SimSun',serif;
  --mono:Consolas,ui-monospace,'SFMono-Regular',Menlo,monospace;
}
*{box-sizing:border-box}
body{font-family:'Segoe UI','Microsoft YaHei',system-ui,sans-serif;margin:0;
     background:var(--bg);color:var(--fg);font-size:14px;line-height:1.5;text-wrap:pretty}
/* 报头：衬线标题（台账感）；Tufte：结构靠规线，不靠容器堆叠 */
header{background:var(--card);border-bottom:1px solid var(--line);padding:12px 22px;
       display:flex;align-items:center;gap:12px;flex-wrap:wrap;position:sticky;top:0;z-index:10}
header h1{font-family:var(--serif);font-size:17px;margin:0;font-weight:600;letter-spacing:.01em}
.spacer{flex:1}
button{font-family:inherit;font-size:13px;padding:6px 13px;border:1px solid var(--line);
       background:var(--neutral-bg);color:var(--fg);border-radius:var(--radius);cursor:pointer;transition:.15s}
button:hover:not(:disabled){background:#30363d;border-color:#484f58}
button.primary{background:var(--accent-emph);border-color:var(--accent-emph);color:#fff}
button.primary:hover:not(:disabled){background:#388bfd}
button.danger{color:var(--err);border-color:#582226}
button.danger:hover:not(:disabled){background:#2d1618;border-color:var(--err)}
button:disabled{opacity:.45;cursor:not-allowed}
button.mini{padding:3px 9px;font-size:12px}
select{font-family:inherit;font-size:13px;padding:5px 8px;border:1px solid var(--line);
       border-radius:var(--radius);background:var(--neutral-bg);color:var(--fg)}
.wrap{padding:18px 22px 80px}
.warnbar{margin:0 0 14px;padding:9px 12px;border:1px solid #6b5324;background:var(--warn-bg);
         border-left:2px solid var(--warn);border-radius:0;color:#e3b341;font-size:13px;line-height:1.5}
.login{background:var(--warn-bg);border:1px solid #6b5324;border-left:2px solid var(--warn);
       padding:11px 14px;margin:16px 22px 0;border-radius:var(--radius)}
.login input{font-family:inherit;font-size:13px;padding:5px 8px;border:1px solid var(--line);
             border-radius:var(--radius);background:var(--inset);color:var(--fg);min-width:220px}
/* small multiples：三站同构 —— 等宽网格 + 字段顺序固定，便于纵向比对（Tufte） */
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(420px,1fr));gap:14px}
.card{background:var(--card);border:1px solid var(--line);border-radius:var(--radius);overflow:hidden}
.card-head{padding:11px 15px;border-bottom:1px solid var(--line);display:flex;
           align-items:center;gap:9px;flex-wrap:wrap;background:var(--inset)}
.card-head b{font-size:14px;font-family:var(--serif);font-weight:600}
.card-body{padding:0;max-height:460px;overflow:auto}
.dot{width:9px;height:9px;border-radius:50%;display:inline-block;flex:0 0 auto}
.ok{background:var(--ok)}.off{background:var(--dim)}.err{background:var(--err)}.warn{background:var(--warn)}
.badge{font-size:11px;padding:2px 8px;border-radius:20px;background:var(--neutral-bg);
       color:var(--mut);white-space:nowrap;border:1px solid var(--line-mut)}
.badge.conf,.badge.ok{background:var(--ok-bg);color:var(--ok);border-color:#1f4d2e}
.badge.noconf{background:var(--warn-bg);color:var(--warn);border-color:#6b5324}
.badge.err,.badge.warnb{background:var(--err-bg);color:var(--err);border-color:#582226}
.stmeta{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
.metrics{display:flex;gap:6px;flex-wrap:wrap;padding:8px 15px;
         border-bottom:1px solid var(--line);background:var(--inset)}
/* 表格：Tufte —— 只有行规线，无外框、无斑马纹；数字等宽对齐 */
table{width:100%;border-collapse:collapse}
th,td{text-align:left;padding:7px 11px;font-size:13px;border-bottom:1px solid var(--line-mut);
      font-variant-numeric:tabular-nums}
th{background:var(--inset);color:var(--mut);font-weight:600;font-size:11px;letter-spacing:.04em;
   text-transform:uppercase;position:sticky;top:0;border-bottom:1px solid var(--line)}
tr.loaded{background:var(--ok-bg)}
td.acts{white-space:nowrap;text-align:right}
.mut{color:var(--mut);font-size:12px}
.mmeta{font-size:11px;color:var(--dim);margin-top:2px}
.empty{color:var(--mut);padding:12px}
details{margin-top:14px;background:var(--card);border:1px solid var(--line);border-radius:var(--radius)}
summary{padding:11px 15px;cursor:pointer;font-weight:600;font-size:13px;color:var(--fg)}
summary:hover{background:#1c2129}
details>div{padding:0 15px 15px}
details[open]>summary{border-bottom:1px solid var(--line)}
/* 输出面板（等宽；GitHub dark inset） */
#log{position:fixed;left:0;right:0;bottom:0;max-height:40vh;overflow:auto;background:var(--inset);
     color:#c9d1d9;font-family:var(--mono);font-size:12px;padding:13px 17px 17px;
     white-space:pre-wrap;display:none;border-top:1px solid var(--line);z-index:20}
#log.show{display:block}
#logBar{position:fixed;right:14px;bottom:calc(40vh + 8px);z-index:21;display:none}
#logBar.show{display:block}
</style></head><body>
<header>
  <h1>三机推理集群 · 模型与框架管理</h1>
  <span class="spacer"></span>
  <span class="mut" title="引擎由模型专用配方自动判定：Qwen→halogen 容器、deepseek-v4-flash-1214→StrixFold pair、glm-5.3-flash→llama.cpp RPC、其余→单站 llama.cpp。">引擎：按模型专用配方自动判定</span>
  <button class="danger" onclick="doUnloadAll()" id="bUnloadAll">三站全部卸载</button>
  <button onclick="doPush()" id="bPush">凭据重下发</button>
  <span class="badge" id="foot">连接中…</span>
</header>

<div class="login" id="loginBox">
  首次访问请输入服务 token: <input type="password" id="tokInput" placeholder="token" />
  <button class="primary" onclick="saveToken()">保存</button>
  <span class="mut">(存浏览器 localStorage)</span>
</div>

<div class="wrap">
  <div class="grid" id="stations"></div>
  <div class="card" style="margin-top:14px">
    <div class="card-head">
      <b>A/B/C 三站 Agent 模型</b>
      <span class="mut">opencode 默认模型 / Claude Code 入口逐站切换（改配置并同步 inventory 逐站 sha 基线）</span>
      <span class="spacer"></span>
      <span class="mut" id="agentModelsTime"></span>
    </div>
    <div class="card-body" id="agentModels" style="max-height:none"></div>
  </div>
  <details>
    <summary>框架运行状态 (llama / unsloth / vLLM / litellm / opencode / claude)</summary>
    <div id="panels"></div>
  </details>
  <details>
    <summary>统一入口平面 ② ③ (凭据 / Provider / 出站)</summary>
    <div id="planes"></div>
  </details>
  <details>
    <summary>引擎版本矩阵 (RPC 引擎 / 单机引擎 / LM Studio / opencode / 内核)</summary>
    <div id="versions"></div>
  </details>
  <details>
    <summary>引擎请求/token 统计 (采样日志 · 引擎耗时口径为主)</summary>
    <div id="reqlog"></div>
    <div style="padding:0 12px 14px">
      <button class="mini" onclick="doReqlogSample()">采样一次 (三站)</button>
      <span class="mut" style="margin-left:8px">
        逐请求日志引擎不提供（/metrics 只有累计计数器）→ 故用差分采样；
        采样**按需**触发，不常驻（要连续采样用主控站计划任务调 cluster.py reqlog sample）
      </span>
    </div>
  </details>
  <details>
    <summary>空闲 TTL 自动卸载 (P2-5 · 默认关)</summary>
    <div id="ttl"></div>
  </details>
  <details>
    <summary>受理区 · 跨项目进度 + 待办聚合 (只读, 15s 自动刷新)</summary>
    <div id="inbox"></div>
  </details>
  <details>
    <summary>Agent 任务 (进行中 / 已完成) · 只读</summary>
    <div id="agent"></div>
  </details>
</div>

<button id="logBar" onclick="closeLog()">收起输出 ✕</button>
<div id="log"></div>

<script>
let token = localStorage.getItem('cluster_token') || '';
// P1 #10: ?token= 由服务端做 loopback 一次性引导（302 + HttpOnly Cookie），
// 前端**不再**从 URL 取 token、也不再把它写进 localStorage（避免 token 留在历史/存储）。
// 手输入口保留，作为 Cookie 不可用（非 loopback / 换浏览器）时的 header 回退。
let busy = false;
const tokBox = document.getElementById('tokInput');
tokBox.value = token;
document.getElementById('loginBox').style.display = 'none';

function esc(s){ return String(s==null?'':s).replace(/[&<>"']/g, c =>
  ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); }

function saveToken(){ token = tokBox.value.trim(); localStorage.setItem('cluster_token', token);
  document.getElementById('loginBox').style.display='none'; refreshAll(); }

async function api(method, path, body){
  const r = await fetch(path, {method, headers:{'Content-Type':'application/json',
    'X-Auth-Token': token}, body: body?JSON.stringify(body):undefined});
  if(r.status===401){ document.getElementById('loginBox').style.display='block'; throw new Error('unauthorized'); }
  if(r.status===404) throw new Error('not found');
  if(r.status>=500) throw new Error('server '+r.status);
  return r.json();
}

function showLog(txt){ const d=document.getElementById('log'); d.textContent=txt;
  d.classList.add('show'); document.getElementById('logBar').classList.add('show'); }
function closeLog(){ document.getElementById('log').classList.remove('show');
  document.getElementById('logBar').classList.remove('show'); }

function engineDot(e){
  if(e==='READY') return '<span class="dot ok"></span>已就绪';
  if(e==='STOPPED') return '<span class="dot off"></span>空闲';
  return '<span class="dot err"></span>'+esc(e);
}

// 引擎实时指标行 (数据源: llama.cpp 原生 /metrics + /slots, 经内层端口)
function metricsLine(mt){
  if(mt && mt.engine==='strixfold-rank1') return '<div class="metrics"><span class="mut">指标: StrixFold rank1（无本地 API，指标见 A 站 :18080）</span></div>';
  if(!mt || !mt.port) return '<div class="metrics"><span class="mut">指标: 引擎未运行</span></div>';
  const m = mt.metrics || {};
  if(mt.engine==='strixfold'){
    const nv = k => (m[k]!==undefined ? Number(m[k]) : null);
    let s = '<div class="metrics">'
          + '<span class="badge">端口 '+mt.port+'</span>'
          + '<span class="badge">引擎 strixfold</span>'
          + '<span class="badge">running '+(nv('requests_running')===null?'—':nv('requests_running'))+' / waiting '+(nv('requests_waiting')===null?'—':nv('requests_waiting'))+'</span>'
          + '<span class="badge">ctx '+(mt.ctx||0)+'</span>';
    if(nv('device_memory_bytes')!==null) s += '<span class="badge">GTT '+(nv('device_memory_bytes')/1e9).toFixed(1)+'G</span>';
    if(nv('request_prefill_seconds_count')>0) s += '<span class="badge">prefill avg '+(nv('request_prefill_seconds_sum')/nv('request_prefill_seconds_count')).toFixed(2)+'s/req</span>';
    if(nv('mtp_drafted_total')>0) s += '<span class="badge">MTP '+(100*nv('mtp_accepted_total')/nv('mtp_drafted_total')).toFixed(0)+'%</span>';
    if(Object.keys(m).length===0) s += '<span class="badge noconf">/metrics 未启用</span>';
    return s + '</div>';
  }
  const f = k => (m[k]!==undefined ? Number(m[k]).toFixed(1) : '—');
  let s = '<div class="metrics">'
        + '<span class="badge">端口 '+mt.port+'</span>'
        + '<span class="badge">prefill '+f('prompt_tokens_seconds')+' t/s</span>'
        + '<span class="badge">decode '+f('predicted_tokens_seconds')+' t/s</span>'
        + '<span class="badge">槽位 '+(mt.slots_busy||0)+'/'+(mt.n_slots||0)+'</span>'
        + '<span class="badge">ctx '+(mt.ctx||0)+'</span>';
  if(m.requests_deferred > 0) s += '<span class="badge warnb">排队 '+m.requests_deferred+'</span>';
  if(Object.keys(m).length === 0) s += '<span class="badge noconf">/metrics 未启用</span>';
  return s + '</div>';
}

// 单站一张卡片: 站头(状态+已加载+卸载本站) + 指标行 + 该站模型清单(每行可加载)
// P1-6 模型元数据行: 原生 ctx / 架构 / 量化(含来源) / 站上 conf 的加载参数。
// 刻意把"原生 ctx"与"加载 ctx"并列显示 —— 它们回答不同问题 (模型能吃到多少 vs 本站
// 实际给了多少), 合并成一个数字会掩盖 conf 把 ctx 调小这类事实。
function metaLine(m){
  const bits = ['原生 ctx ' + (m.ctx_native==null ? '?' : m.ctx_native)];
  if(m.arch) bits.push(m.arch);
  if(m.quant) bits.push(m.quant + (m.quant_src==='ledger' ? '(台账)' : '(文件名)'));
  const p = m.params || {};
  if(p.ctx) bits.push('加载 ctx ' + p.ctx);
  if(p.backend) bits.push(p.backend);
  if(p.port) bits.push(':' + p.port);
  if(p.n_cpu_moe) bits.push('n_cpu_moe ' + p.n_cpu_moe);
  if(p.rpc_target) bits.push('rpc ' + p.rpc_target);
  return '<div class="mut mmeta">'+esc(bits.join(' · '))+'</div>';
}
function stationCard(st, s, mt){
  const loc = {A:'NEX', B:'GTR-Pro', C:'seaviv'}[st] || '';
  let h = '<div class="card"><div class="card-head">'
        + '<b>'+st+' 站</b><span class="mut">'+loc+'</span>'
        + '<span class="stmeta">'+engineDot(s.engine)+'</span>'
        + '<span class="spacer"></span>'
        + '<span class="mut">已加载: '+esc(s.loaded||'(无)')+'</span>'
        + '<button class="mini danger" onclick="doUnload(\''+st+'\')">卸载本站</button>'
        + '</div>' + metricsLine(mt) + '<div class="card-body">';
  if(!s.reachable){ h += '<div style="padding:16px" class="mut">站不可达</div>'; }
  else if(!s.models || !s.models.length){ h += '<div style="padding:16px" class="mut">模型库为空</div>'; }
  else {
    h += '<table><tr><th>模型</th><th>大小</th><th>状态</th><th style="text-align:right">操作</th></tr>';
    for(const m of s.models){
      const badge = m.container ? '<span class="badge conf">容器配方</span>'
                    : (m.pair ? '<span class="badge conf">双机配方</span>'
                              : (m.has_conf ? '<span class="badge conf">conf ✓</span>'
                                            : '<span class="badge noconf">加载时自动生成 conf</span>'));
      const stt = m.loaded ? ' <span class="badge">已加载</span>' : '';
      h += '<tr class="'+(m.loaded?'loaded':'')+'">'
         + '<td><div>'+esc(m.display)+'</div>'
         + '<div class="mut">'+esc(m.alias)+' · '+esc(m.repo)+'</div>'
         + metaLine(m) + '</td>'
         + '<td class="mut">'+(m.size_note||'')+m.size_gb+'G</td>'
         + '<td>'+badge+stt+'</td>'
         + '<td class="acts">'
         // 2026-12-14: 容器模型（Qwen 系列）不适用「预估」（1M/4 槽由配方固定），
         // 且加载必须带配方后端（halogen），否则会落到 llama 路径。
         // 2026-12-16: StrixFold 双机 pair 同理（固定配方/双机资源）。
         + ((m.container || m.pair) ? '' : '<button class="mini" onclick="doEstimate(\''+st+'\',\''+esc(m.alias)+'\')">预估</button> ')
         + '<button class="mini" onclick="doLoad(\''+st+'\',\''+esc(m.alias)+'\')">加载</button>'
         + (m.loaded ? ' <button class="mini danger" onclick="doUnload(\''+st+'\')">卸载</button>' : '')
         + '</td></tr>';
    }
    h += '</table>';
    // 未纳管 / 断链 (2026-09-15 P1-2): 物理库里有权重、但聚合视图(/data/models/gguf)里
    // 没有软链的模型 —— "文件在, 清单看不到, infer-load 也找不到"。这正是 MiniMax-M2.7
    // 当初"存在却加载不了"的形态。这里显式暴露, 并给一键补链。
    const un = s.unmanaged||[], br = s.broken||[];
    if(un.length || br.length){
      h += '<div class="warnbar">';
      if(un.length)
        h += '⚠ <b>'+un.length+'</b> 个模型未纳管（有权重、无软链 → 清单与加载都看不到）'
           + '<div class="mut" style="margin:3px 0">'+un.map(esc).join(' · ')+'</div>'
           + '<button class="mini" onclick="doModelsLink(\''+st+'\')">一键补链</button>';
      if(br.length)
        h += (un.length?'<div style="margin-top:6px"></div>':'')
           + '⚠ <b>'+br.length+'</b> 个软链已断（目标不存在，建议清理）'
           + '<div class="mut" style="margin:3px 0">'+br.map(esc).join(' · ')+'</div>';
      h += '</div>';
    }
  }
  return h + '</div></div>';
}

// 轮询一律「完成后自调度」+ in-flight 去重 (沿用 CHECKLIST F20 修复, 防并发堆积)
let modelsBusy=false, statusBusy=false, planesBusy=false;

async function loadModels(){
  if(modelsBusy) return; modelsBusy=true;
  try{
    // 模型清单 + 引擎指标并行拉取 (指标来自 llama.cpp 原生 /metrics 与 /slots)
    const [d, mt] = await Promise.all([api('GET','/api/models'), api('GET','/api/metrics')]);
    let h='';
    for(const st of ['A','B','C'])
      h += stationCard(st, d.stations[st]||{}, ((mt.stations||{})[st])||{});
    document.getElementById('stations').innerHTML = h;
  }catch(e){
    if(e.message!=='unauthorized')
      document.getElementById('stations').innerHTML='<div class="mut">模型清单拉取失败: '+esc(e.message)+'</div>';
  }
  finally{ modelsBusy=false; setTimeout(loadModels, 20000); }
}

async function loadStatus(){
  if(statusBusy) return; statusBusy=true;
  try{
    const d = await api('GET','/api/status');
    const names=['llama','unsloth','vllm','litellm','opencode','claude','strixfold'];
    let h='<table><tr><th>站</th>'+names.map(n=>'<th>'+n+'</th>').join('')+'</tr>';
    for(const st of ['A','B','C']){
      const s=d.stations[st]||{};
      h += '<tr><td><b>'+st+'</b>'+(s.reachable?'':' <span class="mut">不可达</span>')+'</td>';
      for(const n of names){
        const fr=(s.frames||{})[n]||{};
        const t=fr.status||'Unknown';
        h += '<td><span class="dot '+(t==='RUNNING'?'ok':(t==='STOPPED'?'off':'err'))+'"></span> '+t+'</td>';
      }
      h += '</tr>';
    }
    document.getElementById('panels').innerHTML = h+'</table>';
    document.getElementById('foot').textContent = '更新于 '+d.time;
  }catch(e){ if(e.message!=='unauthorized') document.getElementById('foot').textContent='状态拉取失败'; }
  finally{ statusBusy=false; setTimeout(loadStatus, 8000); }
}

async function loadPlanes(){
  if(planesBusy) return; planesBusy=true;
  try{
    const d = await api('GET','/api/planes');
    let h='<table><tr><th>站</th><th>凭据 (~/.config/rpc)</th><th>opencode 默认模型</th>'
         +'<th>claude 凭据</th><th>StrixFold 访问面</th><th>出站 OpenRouter</th></tr>';
    for(const st of ['A','B','C']){
      const s=d.secrets[st]||{}, p=d.providers[st]||{}, e=d.egress[st]||{};
      const oc=(p.opencode&&(p.opencode.model||p.opencode.error))||'?';
      const cl=(p.claude&&(p.claude.token_form||p.claude.error))||'?';
      const eg=(e.http==='200')?('OK '+(e.time||'')+'s'):('FAIL '+e.http);
      const sf=p.strixfold||{}, tw=sf.tunnel||{}, wr=sf.wrapper||{};
      const sft=':18084 listen='+(tw.listen||'?')+' health='+(tw.health||'?')
               +' · wrapper '+(wr.present?(wr.sha16||'present'):'absent');
      h+='<tr><td><b>'+st+'</b></td>'
       + '<td><span class="dot '+(s.state==='OK'?'ok':'err')+'"></span> '+esc(s.state)
       + ' <span class="mut">'+esc(s.note||'')+'</span></td>'
       + '<td class="mut">'+esc(oc)+'</td>'
       + '<td class="mut">'+esc(cl)+((p.claude&&p.claude.helper)?' +apiKeyHelper':'')+'</td>'
       + '<td class="mut">'+esc(sft)+'</td>'
       + '<td class="mut">'+esc(eg)+'</td></tr>';
    }
    document.getElementById('planes').innerHTML=h+'</table>';
  }catch(e){}
  finally{ planesBusy=false; setTimeout(loadPlanes, 20000); }
}

function setBtns(dis){
  for(const id of ['bUnloadAll','bPush']){ const el=document.getElementById(id); if(el) el.disabled=dis; }
}

// 事前预估 (P1-1): 提交前算"能不能装下 / 该改哪个参数"
async function doEstimate(st, alias){
  if(busy) return;
  busy=true; setBtns(true); showLog('['+st+'] 预估 '+alias+' 中… (读 GGUF 元数据 + 站上内存)');
  try{
    const r = await api('POST','/api/estimate',{station:st, alias:alias});
    if(!r.ok){ showLog('预估失败: '+((r.reasons||[]).join('; ')||'未知原因')); return; }
    const m = r.model||{}, mem = r.mem||{};
    let t = '=== 事前预估: '+alias+' @ '+r.station+' 站 ===\n';
    t += '  模型      : '+(m.name||'?')+' ['+(m.arch||'?')+'] 层='+m.block_count
       + ' kv_heads='+m.head_count_kv+' head_dim='+r.head_dim+' 原生ctx='+m.context_length+'\n';
    t += '  加载参数  : ctx='+r.ctx+' parallel='+r.n_parallel+' KV=('+r.ctk+','+r.ctv+')\n';
    t += '  权重      : '+r.weights_gib+' GiB\n';
    t += '  KV cache  : '+r.kv_gib+' GiB   (全注意力层 '+r.n_attn_layer+' 层)\n';
    if(r.ssm_gib) t += '  SSM state : '+r.ssm_gib+' GiB  (hybrid 架构, 近似, 与 ctx 无关)\n';
    t += '  运行开销  : '+r.overhead_gib+' GiB\n';
    t += '  ────────────────────────\n';
    t += '  合计需求  : '+r.need_gib+' GiB\n';
    if(mem.total) t += '  站上内存  : total '+mem.total+' / used '+mem.used+' / avail '+mem.avail+' GiB\n';
    t += '  结论      : 【'+r.verdict+'】\n';
    for(const x of (r.reasons||[])) t += '    ✗ '+x+'\n';
    for(const x of (r.advice||[]))  t += '    → '+x+'\n';
    showLog(t);
  }catch(e){ showLog('预估失败: '+e.message); }
  finally{ busy=false; setBtns(false); }
}

// 预估结果 → 可读文本 (与 CLI `cluster.py estimate` 同口径)
function fmtEstimate(r){
  const m=r.model||{}, mem=r.mem||{};
  let t = '=== 事前预估: '+(r.alias||'')+' @ '+r.station+' 站 ===\n';
  let kvh = m.head_count_kv;
  if(Array.isArray(kvh)) kvh = '逐层(全注意力 '+r.n_attn_layer+'/'+m.block_count+' 层)';
  t += '  模型      : '+m.name+' ['+m.arch+'] 层='+m.block_count+' kv_heads='+kvh
     + ' head_dim='+r.head_dim+' 原生ctx='+m.context_length+'\n';
  t += '  加载参数  : ctx='+r.ctx+' parallel='+r.n_parallel+' KV=('+r.ctk+','+r.ctv+')\n';
  t += '  权重      : '+r.weights_gib+' GiB\n';
  t += '  KV cache  : '+r.kv_gib+' GiB  (全注意力层 '+r.n_attn_layer+' 层)\n';
  if(r.ssm_gib) t += '  SSM state : '+r.ssm_gib+' GiB  (hybrid 架构, 近似, 与 ctx 无关)\n';
  t += '  运行开销  : '+r.overhead_gib+' GiB\n';
  t += '  ─────────────────────\n';
  t += '  合计需求  : '+r.need_gib+' GiB\n';
  if(mem.total) t += '  站上内存  : total '+mem.total+' / used '+mem.used+' / avail '+mem.avail
                   + (mem.existing_rss ? ' / 已有引擎RSS '+mem.existing_rss : '') + ' GiB\n';
  t += '  门禁判据  : (对齐 load-gate) avail_eff '
     + (r.avail_effective !== undefined ? r.avail_effective : '?') + ' ≥ need+'+r.pad_gib+'\n';
  t += '  结论      : 【'+r.verdict+'】\n';
  (r.notes||[]).forEach(function(x){ t += '    · '+x+'\n'; });
  (r.reasons||[]).forEach(function(x){ t += '    ✗ '+x+'\n'; });
  (r.advice||[]).forEach(function(x){ t += '    → '+x+'\n'; });
  return t;
}

async function doEstimate(st, alias){
  if(busy) return;
  busy=true; setBtns(true); showLog('['+st+'] 预估 '+alias+' 中…');
  try{
    const r = await api('POST','/api/estimate',{station:st, alias:alias});
    showLog(r.ok ? fmtEstimate(r) : ('预估失败: '+((r.reasons||[]).join('; ')||'未知')));
  }catch(e){ showLog('预估失败: '+e.message); }
  finally{ busy=false; setBtns(false); }
}

async function doLoad(st, alias){
  if(busy) return;
  busy=true; setBtns(true);
  // 2026-12-16: 引擎由模型专用配方自动判定（容器 halogen / StrixFold pair / RPC / 单站 llama），
  // 不再由顶部统一下拉框传递 backend。
  // 加载前自动预估: NO_FIT 时把原因与建议放进确认框 (预估失败不阻断加载)
  let warn = '';
  try{
    const est = await api('POST','/api/estimate',{station:st, alias:alias});
    if(est && est.ok){
      const avail = (est.avail_effective !== undefined ? est.avail_effective
                    : (est.mem && est.mem.avail));
      warn = '预估: 需求 '+est.need_gib+'G / 可用 '+(avail!==undefined?avail:'?')+'G → 【'+est.verdict+'】\n';
      if((est.notes||[]).length) warn += est.notes.join('\n')+'\n';
      if(est.verdict === 'NO_FIT'){
        warn += '原因: '+((est.reasons||[]).join('; ')||'—')+'\n';
        warn += '建议: '+((est.advice||[]).join('; ')||'—')+'\n';
      }
    }
  }catch(e){ /* 预估不可用则跳过 */ }
  if(!confirm('在 '+st+' 站加载 '+alias+'（引擎按模型专用配方自动判定） ?\n\n'+warn+'\n会先卸载该站当前引擎; 大模型可能需 1-3 分钟。')){
    busy=false; setBtns(false); showLog('已取消'); return;
  }
  showLog('['+st+'] 加载 '+alias+' 中… (大模型请耐心等待, 完成后此处显示日志)');
  try{
    const res = await api('POST','/api/load',{station:st, alias:alias});
    showLog((res.log||'').trim()+'\n[exit '+res.rc+']');
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); setTimeout(loadModels,600); setTimeout(loadStatus,600); }
}

async function doUnload(st){
  if(busy) return;
  if(!confirm('卸载 '+st+' 站引擎?')) return;
  busy=true; setBtns(true); showLog('['+st+'] 卸载中…');
  try{
    const res = await api('POST','/api/unload',{station:st});
    showLog((res.log||'').trim()+'\n[exit '+res.rc+']');
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); setTimeout(loadModels,600); setTimeout(loadStatus,600); }
}

async function doUnloadAll(){
  if(busy) return;
  if(!confirm('三站全部卸载?')) return;
  busy=true; setBtns(true); showLog('三站卸载中…');
  try{
    const res = await api('POST','/api/unload',{});
    showLog((res.log||'').trim()+'\n[exit '+res.rc+']');
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); setTimeout(loadModels,600); setTimeout(loadStatus,600); }
}

async function doPush(){
  if(busy) return;
  if(!confirm('用主控 secrets/stations/ 正本覆盖三站离线凭据?')) return;
  busy=true; setBtns(true); showLog('凭据重下发中…');
  try{
    const res = await api('POST','/api/secrets-push',{});
    showLog((res.log||'').trim()+'\n[exit '+res.rc+']\n凭据已重下发, 站内 agent 需重启生效');
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); }
}

async function doModelsLink(st){
  if(busy) return;
  if(!confirm(st+' 站: 给所有未纳管模型补软链?\n（在 /data/models/gguf 下建指向 ~/.lmstudio/models 的软链，不复制权重）')) return;
  busy=true; setBtns(true); showLog(st+' 站补链中…');
  try{
    const res = await api('POST','/api/models-link',{station:st});
    showLog((res.log||'').trim()+'\n[exit '+(res.ok?0:1)+']');
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); setTimeout(loadModels,800); }
}

// P1-3 引擎版本矩阵: 逐维度比对三站, 不一致打红并标"漂移"
let verBusy=false;
async function loadVersions(){
  if(verBusy) return; verBusy=true;
  try{
    const d = await api('GET','/api/versions');
    const S = d.stations||{};
    const dims = [
      ['RPC 引擎 (/opt/llama.cpp)', s=>(s.rpc||{}).commit,
        s=>((s.rpc||{}).version||'')+(s.rpc&&s.rpc.built?' · '+s.rpc.built:'')],
      ['RPC 完整性 (md5sum -c)', s=>s.md5, null],
      ['单机引擎 (~/llama.cpp)', s=>((s.single||{}).commit||'').slice(0,7),
        s=>(s.single||{}).version||''],
      ['LM Studio', s=>s.lmstudio, null],
      ['opencode', s=>s.opencode, null],
      ['内核', s=>s.kernel, null],
    ];
    let h='<table style="margin:8px 12px"><tr><th>维度</th><th>A</th><th>B</th><th>C</th><th>一致</th></tr>';
    for(const [name,keyf,extf] of dims){
      const vals = ['A','B','C'].map(st=>keyf(S[st]||{}));
      const same = vals.every(v=>v===vals[0]);
      h += '<tr><td>'+esc(name)+'</td>';
      for(const st of ['A','B','C']){
        const s=S[st]||{};
        const main = esc(String(keyf(s)===undefined?'?':keyf(s)));
        h += '<td'+(same?'':' style="color:var(--err);font-weight:600"')+'>'+main
           + (extf && extf(s) ? '<div class="mut">'+esc(String(extf(s)))+'</div>' : '')
           + '</td>';
      }
      h += '<td>'+(same?'<span class="badge ok">一致</span>'
                        :'<span class="badge err">漂移</span>')+'</td></tr>';
    }
    h += '</table>';
    const sfS = s => (s && s.strixfold && s.strixfold.deployed) ? s.strixfold : null;
    if(sfS(S.A)||sfS(S.B)){
      const sfDims = [
        ['StrixFold deploy', s=>(sfS(s)||{}).deploy_commit||'—', s=>(sfS(s)||{}).deploy_created||''],
        ['StrixFold conf sha', s=>(sfS(s)||{}).conf_sha256||'—', null],
        ['StrixFold bundle sha', s=>(sfS(s)||{}).bundle_sha256||'—', null],
      ];
      h += '<table style="margin:8px 12px"><tr><th>StrixFold 1214 (A+B pair)</th><th>A</th><th>B</th><th>一致</th></tr>';
      for(const [name,keyf,extf] of sfDims){
        const va=keyf(S.A||{}), vb=keyf(S.B||{});
        const same=(va===vb);
        h += '<tr><td>'+esc(name)+'</td><td>'+esc(String(va).slice(0,12))
           + (extf&&extf(S.A||{})?'<div class="mut">'+esc(String(extf(S.A||{})))+'</div>':'') + '</td>'
           + '<td>'+esc(String(vb).slice(0,12))+'</td><td>'+(same?'<span class="badge ok">一致</span>':'<span class="badge err">漂移</span>')+'</td></tr>';
      }
      h += '</table>';
    }
    document.getElementById('versions').innerHTML = h;
  }catch(e){
    if(e.message!=='unauthorized')
      document.getElementById('versions').innerHTML =
        '<div class="mut" style="padding:12px">加载失败: '+esc(e.message)+'</div>';
  }finally{ verBusy=false; }
}

// P2-3 引擎请求/token 统计: 三站采样日志的加权聚合。
// 口径纪律: **引擎耗时口径**(ΣΔtoken/ΣΔ引擎耗时)为主口径 —— 与 API timings 可比;
// 墙钟口径(含空闲)只作辅助, 两个都显示是为了让"忙占比"能解释差异, 不是二选一。
async function loadReqlog(){
  try{
    const d = await api('GET','/api/reqlog');
    const S = d.stations||{};
    let h = '<table style="margin:8px 12px"><tr><th>站</th><th>样本</th><th>prompt tok</th>'
          + '<th>gen tok</th><th>pp t/s<div class="mut">引擎耗时口径</div></th>'
          + '<th>tg t/s<div class="mut">引擎耗时口径</div></th>'
          + '<th>tg t/s<div class="mut">墙钟口径</div></th>'
          + '<th>忙占比</th><th>峰值并发</th><th>重启</th></tr>';
    let any=false;
    for(const st of ['A','B','C']){
      const s = S[st]||{}, a = s.agg;
      if(!a){
        h += '<tr><td>'+st+'</td><td colspan="9" class="mut">'
           + (s.ok ? '无样本 —— 点下面「采样一次」' : '站不可达') + '</td></tr>';
        continue;
      }
      any=true;
      h += '<tr><td>'+st+'</td><td>'+a.n+'</td><td>'+(a.p_tok||0).toFixed(0)+'</td>'
         + '<td>'+(a.g_tok||0).toFixed(0)+'</td>'
         + '<td><b>'+(a.p_tps==null?'-':a.p_tps)+'</b></td>'
         + '<td><b>'+(a.g_tps==null?'-':a.g_tps)+'</b></td>'
         + '<td class="mut">'+(a.g_tps_wall==null?'-':a.g_tps_wall)+'</td>'
         + '<td class="mut">'+(a.g_busy_ratio==null?'-':a.g_busy_ratio)+'</td>'
         + '<td>'+(a.peak_proc||0)+'</td>'
         + '<td>'+(a.restarts?(('<span class="badge err">'+a.restarts+'</span>')):'0')+'</td></tr>';
      if(a.cached_tok)
        h += '<tr><td></td><td colspan="9" class="mut">KV 前缀缓存命中 '
           + a.cached_tok.toFixed(0)+' tok · 端口 '+(a.ports||[]).join(',')+'</td></tr>';
      if((a.engines||[]).includes('strixfold') || a.mtp_drafted){
        let extra = 'engine '+esc((a.engines||[]).join(','));
        if(typeof a.requests==='number') extra += ' · 完成请求 '+a.requests.toFixed(0)+'（latency_count 差分）';
        if(a.mtp_drafted) extra += ' · MTP 接受 '+a.mtp_accepted.toFixed(0)+'/'+a.mtp_drafted.toFixed(0)+' ('+Math.round(100*(a.mtp_accept_ratio||0))+'%)';
        h += '<tr><td></td><td colspan="9" class="mut">'+extra+'</td></tr>';
      }
    }
    h += '</table>';
    h += '<div class="mut" style="padding:0 12px 8px">'
       + '站上落点 '+esc(d.file||'')+' · 聚合时间 '+esc(d.time||'')
       + (any ? '' : ' · llama /metrics 无 requests 计数器；StrixFold 用 request_latency_seconds_count 表示完成请求') + '</div>';
    document.getElementById('reqlog').innerHTML = h;
  }catch(e){
    if(e.message!=='unauthorized')
      document.getElementById('reqlog').innerHTML =
        '<div class="mut" style="padding:12px">加载失败: '+esc(e.message)+'</div>';
  }
}

async function doReqlogSample(){
  if(busy) return;
  busy=true; setBtns(true); showLog('三站采样中…');
  try{
    const res = await api('POST','/api/reqlog-sample',{});
    showLog((res.log||'').trim());
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); loadReqlog(); }
}

// P2-5 空闲 TTL: 默认关; 开启 = 站上每 60s 判一次, 引擎空闲 ≥ 阈值即 infer-unload。
// 只对已部署 cluster-ttl 的站给按钮 —— 未部署的站显示原因而不是给一个必然失败的按钮。
let ttlBusy=false;
async function loadTtl(){
  if(ttlBusy) return; ttlBusy=true;
  try{
    const d = await api('GET','/api/ttl');
    const S = d.stations||{};
    const pairs = d.strixfold_pairs||{};
    let h = '<table style="margin:8px 12px"><tr><th>站</th><th>开关</th><th>阈值</th>'
          + '<th>定时器<div class="mut">enabled/active</div></th><th>引擎</th>'
          + '<th>空闲/阈值</th><th>最近动作</th><th style="text-align:right">操作</th></tr>';
    for(const st of ['A','B','C']){
      const s = S[st]||{};
      if(!s.deployed){
        h += '<tr><td><b>'+st+'</b></td><td colspan="7" class="mut">未部署 '
           + '(同步 ops/station-bin/cluster-ttl 与 cluster-ttl.service/.timer)</td></tr>';
        continue;
      }
      const on = s.enabled===true;
      const pair = pairs[st];
      const eng = s.engine_pid ? ('pid='+s.engine_pid+':'+s.engine_port)
                : (pair ? '<span class="badge conf">StrixFold '+esc(pair.role||'?')+'</span> <span class="mut">人工管理</span>'
                        : '<span class="mut">无</span>');
      const idle = (s.idle_s==null) ? '<span class="mut">未比对</span>'
                                    : (s.idle_s+'s / '+s.ttl_s+'s');
      const la = s.last_action||{};
      const laTxt = la.iso
        ? (esc(String(la.iso).slice(11,19))+' '+(la.result==='unloaded'?'<b>已卸载</b>':esc(la.result))
           +' <span class="mut">(idle '+la.idle_s+'s)</span>')
        : '<span class="mut">无</span>';
      const btn = on
        ? '<button class="mini danger" onclick="doTtl(\'disable\',\''+st+'\')">关闭</button>'
        : '<button class="mini" onclick="doTtl(\'enable\',\''+st+'\')">开启</button>';
      h += '<tr><td><b>'+st+'</b></td>'
         + '<td>'+(on?'<span class="badge ok">开</span>':'<span class="badge">关</span>')
         + (s.conf_dry_run?' <span class="badge noconf">演练</span>':'')+'</td>'
         + '<td class="mut">'+(s.ttl_s==null?'-':s.ttl_s+'s')+'</td>'
         + '<td class="mut">'+esc(s.timer_enabled)+' / '+esc(s.timer_active)+'</td>'
         + '<td class="mut">'+eng+'</td><td>'+idle+'</td><td class="mut">'+laTxt+'</td>'
         + '<td class="acts">'+btn+'</td></tr>';
    }
    h += '</table>';
    if(Object.keys(pairs).length){
      h += '<div class="mut" style="padding:0 12px 4px">★ StrixFold pair 运行中（'
         + Object.keys(pairs).map(k=>k+':'+(pairs[k].role||'?')).join(', ')
         + '）—— 由人工/cluster.py 管理；pair-aware TTL 暂不实现（ADR-0019 D5/B-4 只读）</div>';
    }
    h += '<div class="mut" style="padding:0 12px 10px">'
       + '默认关。开启后站上 <b>cluster-ttl</b> 每 60s 判一次: 引擎空闲 ≥ 阈值即执行 '
       + '<b>infer-unload</b> (会一并停掉 RPC worker)。空闲判据是 /metrics 累计计数器的'
       + '<b>差分</b> (llama.cpp 没有"最后请求时间"), Δtok=0 才计空闲; 在途请求 &gt;0 视为活跃; '
       + '引擎重启/刚加载则空闲时钟重新起算。与「零自加载」方针并存 —— TTL 只释放已加载资源, 从不加载模型。'
       + '聚合时间 '+esc(d.time||'')+'</div>';
    document.getElementById('ttl').innerHTML = h;
  }catch(e){
    if(e.message!=='unauthorized')
      document.getElementById('ttl').innerHTML =
        '<div class="mut" style="padding:12px">加载失败: '+esc(e.message)+'</div>';
  }finally{ ttlBusy=false; setTimeout(loadTtl, 20000); }
}

async function doTtl(action, st){
  if(busy) return;
  let ttl = null;
  if(action==='enable'){
    const v = prompt('开启 '+st+' 站空闲 TTL — 空闲多少秒后自动卸载?\n(留空 = 默认 1800s = 30min)', '1800');
    if(v===null) return;
    ttl = parseInt(v,10); if(isNaN(ttl)) ttl = 1800;
    if(!confirm(st+' 站: 引擎空闲 ≥ '+ttl+'s 将自动执行 infer-unload (含停 RPC worker)。确认开启?')) return;
  }else{
    if(!confirm(st+' 站: 关闭空闲 TTL? (已加载的模型不会被卸载)')) return;
  }
  busy=true; setBtns(true); showLog(st+' 站 TTL '+action+(ttl?(' ttl='+ttl+'s'):'')+' 中…');
  try{
    const body = {action:action, station:st};
    if(ttl) body.ttl = ttl;
    const res = await api('POST','/api/ttl-toggle', body);
    showLog((res.log||'').trim()+'\n[exit '+res.rc+']');
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); loadTtl(); setTimeout(loadStatus,800); }
}

// P1 agent 任务视图: 两块 = 运行中节拍 (站上 .progress) + 已完成派发台账 (+run 详情)。
// 两条硬要求 (调研 §4.2): **口径分列**(产出是**字节口径**, 不是 token, 与 reqlog 的引擎耗时口径
// t/s 不可比) + **新鲜度自显**(运行中给"距上次节拍", 台账给"最新一条距今多久")。
// 判据: 末行 t=end ⇒ finished (**上一次 run 的终值残留不算在跑**); 节拍超阈值 ⇒ 标 ⚠陈旧。
let agentBusy=false;
function fmtAge(s){
  if(s==null) return '-';
  if(s<90) return s+'s';
  if(s<5400) return (s/60).toFixed(1)+'m';
  if(s<172800) return (s/3600).toFixed(1)+'h';
  return (s/86400).toFixed(1)+'d';
}
async function loadAgent(){
  if(agentBusy) return; agentBusy=true;
  try{
    const d = await api('GET','/api/agent');
    const sm = d.summary||{}, live = d.live||[], runs = d.runs||[];
    let h = '<table style="margin:8px 12px"><tr><th>站</th><th>proj</th><th>状态</th>'
          + '<th>已跑</th><th>已产出 bytes<div class="mut">字节口径</div></th>'
          + '<th>B/s<div class="mut">字节口径</div></th>'
          + '<th>距上次节拍</th><th>ETA</th><th>节拍时刻</th></tr>';
    if(!live.length){
      h += '<tr><td colspan="9" class="empty">没有任务在跑 (三站均无 .progress)</td></tr>';
    }
    for(const b of live){
      if(b.error){
        h += '<tr><td><b>'+esc(b.station)+'</b></td><td colspan="8" class="mut">站不可达: '+esc(b.error)+'</td></tr>';
        continue;
      }
      const on = b.running===true;
      let stTxt = on ? '<span class="badge ok">working</span>' : '<span class="badge">finished</span>';
      if(on && b.stale) stTxt += ' <span class="badge err">⚠陈旧</span>';
      h += '<tr><td><b>'+esc(b.station)+'</b></td><td>'+esc(b.proj)+'</td><td>'+stTxt+'</td>'
         + '<td class="mut">'+(on?esc(b.t)+'s':'-')+'</td>'
         + '<td>'+esc(b.bytes)+'</td><td><b>'+esc(b.bytes_s)+'</b></td>'
         + '<td'+(on&&b.stale?' style="color:var(--err)"':'')+'>'+fmtAge(b.age_s)+'</td>'
         + '<td class="mut">NA<div class="mut">无 max_output 目标</div></td>'
         + '<td class="mut">'+esc(b.beat_at)+'</td></tr>';
    }
    h += '</table>';
    h += '<div class="mut" style="padding:0 4px 6px 12px">'
       + '口径: 产出列 = <b>agent 产出字节口径</b>(bytes / B/s), <b>不是 token</b> —— '
       + '与「引擎请求/token 统计」的引擎耗时口径 t/s 互不可比, 不要并列平均。'
       + 'ETA 需目标量(max_output 只在 run 结束的 run.json 里) ⇒ 运行中一律 NA。'
       + '节拍阈值 '+esc(d.beat_stale_s)+'s。'
       + (sm.stale?(' <b style="color:var(--err)">'+sm.stale+' 条节拍陈旧(疑似卡死)</b>'):'')
       + (sm.unreachable?(' <b>'+sm.unreachable+' 站不可达</b>'):'') + '</div>';

    const lf = d.ledger_freshness||{};
    h += '<div class="mut" style="padding:0 4px 2px 12px">已完成台账: 最新一条 '
       + esc(lf.label||'-') + ' (距今 '+fmtAge(lf.age_s)+')'
       + (lf.age_s>172800 ? ' <span class="badge err">已久未更新</span>' : '')
       + ' · 计 '+runs.length+' 条</div>';
    h += '<table style="margin:8px 12px"><tr><th>时间</th><th>proj</th><th>模型</th><th>sens</th>'
       + '<th>exit</th><th>状态</th><th>run_s</th><th>产出字节<div class="mut">字节口径</div></th>'
       + '<th>B/s</th><th>slot</th><th>profile</th></tr>';
    if(!runs.length){
      h += '<tr><td colspan="11" class="empty">台账为空</td></tr>';
    }
    for(const r of runs){
      const dd = r.detail||{};
      const st = dd.status || r.status;
      const cls = (st==='completed')?'ok':((st==='timeout')?'warn':'err');
      const slot = (dd.slot&&dd.slot.gated) ? esc(dd.slot.action)+'('+esc(dd.slot.busy)+'/'+esc(dd.slot.total)+')' : '-';
      let prof = '-';
      if(dd.profile){
        prof = esc(dd.profile.name)+' ctx='+esc(dd.profile.context)+' max='+esc(dd.profile.max_output)
             + (dd.accept===false ? ' <span class="badge err">accept=Fail</span>' : '');
      }
      h += '<tr><td>'+esc(r.label)+'</td><td>'+esc(r.proj)+'</td><td>'+esc(r.model)+'</td>'
         + '<td>'+esc(r.sens)+'</td><td>'+esc(r.code)+'</td>'
         + '<td><span class="badge '+cls+'">'+esc(st)+'</span></td>'
         + '<td>'+(dd.run_s!=null?esc(dd.run_s):'-')+'</td>'
         + '<td>'+(dd.output_bytes!=null?esc(dd.output_bytes):'-')+'</td>'
         + '<td>'+(dd.output_bps!=null?esc(dd.output_bps):'-')+'</td>'
         + '<td class="mut">'+slot+'</td><td class="mut">'+prof+'</td></tr>';
    }
    h += '</table>';
    h += '<div class="mut" style="padding:0 12px 12px">'
       + '详情缺失(-)属正常: 早于 O-25 的 run 未落 .agent-run.json; 台账里的 run_s/queue_s 恒 0 ⇒ '
       + '耗时看 run 详情列。usage.total_tokens 实测恒 0 (无头 run 不吐 usage) ⇒ 不给 token 速率。'
       + '数据源: 主控 agent-runs.log + &lt;projRoot&gt;/agent-out/&lt;ts&gt;/.agent-run.json + 站上 .progress; '
       + '聚合时间 '+esc(d.time||'')+'</div>';
    document.getElementById('agent').innerHTML = h;
  }catch(e){
    if(e.message!=='unauthorized')
      document.getElementById('agent').innerHTML =
        '<div class="mut" style="padding:12px">加载失败: '+esc(e.message)+'</div>';
  }finally{ agentBusy=false; setTimeout(loadAgent, 15000); }
}

// ── 受理区跨项目进度 + 待办聚合 (ADR-0008) ─────────────────────────
// 派生视图: 从 STATE.json 读状态 / 下一动作, 无人手维护。分组:
//   action(需动作, 黄底) = waiting/plan-review/release · active(进行中) · closed(关闭,折叠)。
let inboxBusy=false;
const INBOX_BADGE = {{INBOX_BADGE}};   // 状态→徽章类, 由真值 inventory/inbox.yaml 注入 (见 _build_page)
function inboxBadge(st){
  const b = INBOX_BADGE[st] || 'err';  // 未知态显红(与旧兜底一致)
  return '<span class="badge'+(b==='none'?'':' '+b)+'">'+esc(st)+'</span>';
}
async function loadInbox(){
  if(inboxBusy) return; inboxBusy=true;
  try{
    const d = await api('GET','/api/inbox');
    const sm = d.summary||{}, rows = d.rows||[];
    const activeRows = rows.filter(r=>r.group!=='closed');
    const closedRows = rows.filter(r=>r.group==='closed');
    let h = '<div style="padding:8px 12px">'
      + '<b>受理区健康快照</b>: 共 '+sm.total+' 笔 · '
      + (sm.action?('<b style="color:var(--warn)">需动作 '+sm.action+'</b> · '):('需动作 0 · '))
      + '进行中 '+sm.active
      + '<span class="mut">(需动作 = 等需求方/等外部条件/等验收, 聚合于下方)</span></div>';
    if(!rows.length){
      h += '<table style="margin:8px 12px"><tr><td class="empty">受理区为空 (无跨项目请求)</td></tr></table>';
    }
    else{
      h += '<table style="margin:8px 12px"><tr><th>受理项目</th><th>状态</th>'
         + '<th>下一动作 (待办聚合)</th><th>最近变更</th></tr>';
      for(const r of activeRows){
        const rowCss = r.group==='action' ? ' style="background:var(--row-action);box-shadow:inset 2px 0 0 var(--warn)"' : '';
        h += '<tr'+rowCss+'><td><b>'+esc(r.dir)+'</b></td><td>'+inboxBadge(r.state)+'</td>'
           + '<td>'+esc(r.next)+'</td><td class="mut">'+esc(r.updated_at)+'</td></tr>';
      }
      if(closedRows.length){
        h += '<tr><td colspan="4" class="mut" style="padding:8px 12px">'
           + '— 已关闭 ('+closedRows.length+') · 点击展开 —</td></tr>';
        for(const r of closedRows){
          h += '<tr class="muted-row"><td><b>'+esc(r.dir)+'</b></td><td>'+inboxBadge(r.state)+'</td>'
             + '<td>'+esc(r.next)+'</td><td class="mut">'+esc(r.updated_at)+'</td></tr>';
        }
      }
      h += '</table>';
    }
    h += '<div class="mut" style="padding:0 12px 8px">'
       + '下一动作由状态机派生(见 <code>inbox/README</code> §3), 无需手动维护。'
       + '聚合时间 '+esc(d.time||'')+'</div>';
    document.getElementById('inbox').innerHTML = h;
  }catch(e){
    if(e.message!=='unauthorized')
      document.getElementById('inbox').innerHTML =
        '<div class="mut" style="padding:12px">加载失败: '+esc(e.message)+'</div>';
  }finally{ inboxBusy=false; setTimeout(loadInbox, 15000); }
}

// ── 三站 Agent 模型切换 (2026-12-16) ────────────────────────────
// opencode: 写 ~/.config/opencode/opencode.jsonc 顶层 "model" + 同步 inventory 逐站 sha 基线。
// Claude Code: 写 ~/.claude/settings.json 的 env 三项（BASE_URL/ctx/out）+ 同步逐站 sha 基线；
//   不改 permissions/apiKeyHelper/modelOverrides；cc-switch 不参与逐站切换。
let agentModelsBusy=false;
function agentHealthBadge(code, label){
  const ok = String(code)==='200';
  return '<span class="badge'+(ok?' ok':' warnb')+'">'+esc(label)+' '+(code?esc(code):'—')+'</span>';
}
async function loadAgentModels(){
  if(agentModelsBusy) return; agentModelsBusy=true;
  try{
    const d = await api('GET','/api/agent-models');
    let h = '<div class="mut" style="padding:9px 12px 4px"><b>opencode 默认模型</b>（写 opencode.jsonc 顶层 model，新会话生效）</div>';
    h += '<table><tr><th>站</th><th>当前默认模型</th><th>切换为</th>'
       + '<th>引擎健康</th><th style="text-align:right">操作</th></tr>';
    for(const st of ['A','B','C']){
      const s = ((d.stations||{})[st])||{};
      if(!s.reachable){
        h += '<tr><td><b>'+st+'</b></td><td colspan="4" class="mut">站不可达</td></tr>';
        continue;
      }
      if(!s.ok){
        h += '<tr><td><b>'+st+'</b></td><td colspan="4" class="mut">opencode 配置解析失败: '+esc(s.error||'?')+'</td></tr>';
        continue;
      }
      const opts = s.options||[];
      let sel = '<select id="agentSel'+st+'">';
      for(const o of opts){
        const cur = o.id===s.model ? ' selected' : '';
        sel += '<option value="'+esc(o.id)+'" title="'+esc(o.hint||'')+'"'+cur+'>'+esc(o.label||o.id)+'</option>';
      }
      sel += '</select>';
      const hd = s.health||{};
      const hl = agentHealthBadge(hd.local, ':8080');
      const hs = agentHealthBadge(hd.strixfold, ':18084');
      h += '<tr><td><b>'+st+'</b></td>'
         + '<td><code>'+esc(s.model||'')+'</code>'
         + '<div class="mut mmeta">sha '+esc((s.sha256||'').slice(0,12))+'…</div></td>'
         + '<td>'+sel+'</td>'
         + '<td>'+hl+' '+hs+'</td>'
         + '<td class="acts"><button class="mini primary" onclick="doSwitchAgentModel(\''+st+'\')">切换</button></td>'
         + '</tr>';
    }
    h += '</table>';

    h += '<div class="mut" style="padding:11px 12px 4px"><b>Claude Code 默认入口</b>'
       + '（写 ~/.claude/settings.json 的 env 三项并同步 sha 基线；不改 permissions/apiKeyHelper）</div>';
    h += '<table><tr><th>站</th><th>当前入口</th><th>切换为</th>'
       + '<th>会话模型 / 窗口</th><th style="text-align:right">操作</th></tr>';
    for(const st of ['A','B','C']){
      const s = ((d.stations||{})[st])||{};
      if(!s.reachable){
        h += '<tr><td><b>'+st+'</b></td><td colspan="4" class="mut">站不可达</td></tr>';
        continue;
      }
      const cl = s.claude||{};
      if(cl.error){
        h += '<tr><td><b>'+st+'</b></td><td colspan="4" class="mut">claude settings 解析失败: '+esc(cl.error)+'</td></tr>';
        continue;
      }
      const profs = s.claude_profiles||[];
      let csel = '<select id="claudeSel'+st+'">';
      for(const p of profs){
        const cur = p.active ? ' selected' : '';
        csel += '<option value="'+esc(p.id)+'" title="'+esc(p.hint||'')+'"'+cur+'>'+esc(p.label||p.id)+'</option>';
      }
      csel += '</select>';
      const curProf = s.claude_profile ? '<code>'+esc(s.claude_profile)+'</code>' : '<span class="badge warnb">自定义入口</span>';
      const curMeta = '<div class="mut mmeta">'+esc(cl.base_url||'?')
                    + ' · sha '+esc((cl.sha256||'').slice(0,12))+'…</div>';
      const winTxt = (cl.model||'?') + (cl.max_ctx ? ' · ctx '+cl.max_ctx+'/'+(cl.max_out||'?') : '');
      h += '<tr><td><b>'+st+'</b></td>'
         + '<td>'+curProf+(cl.wrapper?' <span class="badge">claude-1214 ✓</span>':'')+curMeta+'</td>'
         + '<td>'+csel+'</td>'
         + '<td class="mut">'+esc(winTxt)+'</td>'
         + '<td class="acts"><button class="mini primary" onclick="doSwitchClaudeProfile(\''+st+'\')">切换</button></td>'
         + '</tr>';
    }
    h += '</table>';
    const anyOpts = ((d.stations||{}).A||{}).options||[];
    h += '<div class="mut" style="padding:8px 12px">'
       + (anyOpts.length ? 'opencode 选项: '
          + esc(anyOpts.map(function(o){ return o.id+(o.hint?(' — '+o.hint):''); }).join(' · ')) + '。' : '')
       + '切换后已开会话需重启/新会话生效；`claude-1214` wrapper 仍可显式 opt-in 18084。</div>';
    document.getElementById('agentModels').innerHTML = h;
    const t = document.getElementById('agentModelsTime');
    if(t) t.textContent = '更新于 '+(d.time||'');
  }catch(e){
    if(e.message!=='unauthorized')
      document.getElementById('agentModels').innerHTML =
        '<div class="mut" style="padding:12px">加载失败: '+esc(e.message)+'</div>';
  }finally{ agentModelsBusy=false; setTimeout(loadAgentModels, 30000); }
}
async function doSwitchAgentModel(st){
  if(busy) return;
  const sel = document.getElementById('agentSel'+st);
  if(!sel) return;
  const model = sel.value;
  if(!model) return;
  if(!confirm('把 '+st+' 站 opencode 默认模型切换为 '+model+' ?\n\n'
      + '将写 ~/.config/opencode/opencode.jsonc 顶层 "model"，并同步 inventory/agent-runtime.yaml 的逐站 sha256 基线。\n'
      + '当前已开 opencode 会话需重启生效；不影响正在运行的推理引擎。')) return;
  busy=true; setBtns(true); showLog('['+st+'] 切换 opencode 默认模型 → '+model+' 中…');
  try{
    const r = await api('POST','/api/agent-model',{station:st, model:model});
    showLog((r.log||'') + (r.ok ? '' : ('\n失败: '+(r.error||'未知'))));
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); setTimeout(loadAgentModels, 600); }
}
async function doSwitchClaudeProfile(st){
  if(busy) return;
  const sel = document.getElementById('claudeSel'+st);
  if(!sel) return;
  const profile = sel.value;
  if(!profile) return;
  if(!confirm('把 '+st+' 站 Claude Code 默认入口切换为 '+profile+' ?\n\n'
      + '将改 ~/.claude/settings.json 的 env（ANTHROPIC_BASE_URL / CLAUDE_CODE_MAX_CONTEXT_TOKENS / CLAUDE_CODE_MAX_OUTPUT_TOKENS），\n'
      + '并同步 inventory/agent-runtime.yaml 的逐站 sha256 基线。不改 permissions / apiKeyHelper / modelOverrides；\n'
      + '已开 Claude Code 会话需重启生效；不影响正在运行的推理引擎。')) return;
  busy=true; setBtns(true); showLog('['+st+'] 切换 Claude Code 入口 → '+profile+' 中…');
  try{
    const r = await api('POST','/api/claude-profile',{station:st, profile:profile});
    showLog((r.log||'') + (r.ok ? '' : ('\n失败: '+(r.error||'未知'))));
  }catch(e){ showLog('失败: '+e.message); }
  finally{ busy=false; setBtns(false); setTimeout(loadAgentModels, 600); }
}

function refreshAll(){ loadModels(); loadStatus(); loadPlanes(); loadVersions(); loadReqlog(); loadTtl(); loadAgent(); loadInbox(); loadAgentModels(); }
refreshAll();
</script></body></html>"""


def _build_page():
    # ALIAS_OPTIONS 已废弃 (2026-09-15): 模型列表由前端 /api/models 动态渲染。
    # 2026-12-16: 顶部「后端」统一下拉框移除 —— 模型数量收敛后各模型已有专用引擎配方
    # （halogen 容器 / StrixFold pair / llama.cpp RPC / 单站 llama.cpp），由后端自动判定。
    return PAGE_HTML.replace("{{INBOX_BADGE}}", json.dumps(_INBOX_BADGE, ensure_ascii=False))


def serve(argv=None):
    argv = argv if argv is not None else sys.argv[1:]
    host, port, token = WEB_HOST, WEB_PORT, None
    i = 0
    while i < len(argv):
        if argv[i] == "--host" and i + 1 < len(argv):
            host = argv[i + 1]; i += 2; continue
        if argv[i] == "--port" and i + 1 < len(argv):
            port = int(argv[i + 1]); i += 2; continue
        if argv[i] == "--token" and i + 1 < len(argv):
            token = argv[i + 1]; i += 2; continue
        i += 1
    explicit = token is not None
    token = token or secrets.token_urlsafe(9)
    Handler._token = token
    Handler._host = host
    Handler._page = _build_page()

    # token 落点 (P1 #10): 显式 --token 不落盘；自动生成写 0600 文件，日志只打路径+掩码。
    token_file = None
    if not explicit:
        p = Path.home() / ".local" / "share" / "rpc" / "web-token"
        try:
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(token + "\n", encoding="utf-8")
            os.chmod(p, 0o600)
            token_file = p
        except OSError as e:
            print(f"[cluster-web] 无法写 token 文件 {p}: {e} —— 请用 --token 显式指定")
            return 1

    # 双栈监听 (2026-09-15 修): Windows 下 `localhost` 会同时解析出 `::1`(IPv6) 与
    # `127.0.0.1`, 且 **::1 排在前面**; 而默认 ThreadingHTTPServer 只绑 IPv4 →
    # 浏览器访问 http://localhost:port 先试 ::1 被拒, 部分浏览器不做 fallback 直接报错
    # (curl 有 happy-eyeballs fallback, 所以命令行测不出来)。故 IPv4 / IPv6 各起一个。
    if host in ("127.0.0.1", "localhost"):
        bindings = [(socket.AF_INET, "127.0.0.1"), (socket.AF_INET6, "::1")]
    elif host in ("0.0.0.0", ""):
        bindings = [(socket.AF_INET, "0.0.0.0"), (socket.AF_INET6, "::")]
    else:
        bindings = [(socket.AF_INET, host)]

    servers, bound = [], []
    for fam, addr in bindings:
        try:
            cls = type("_Srv", (ThreadingHTTPServer,), {"address_family": fam})
            servers.append(cls((addr, port), Handler))
            bound.append(addr)
        except OSError as e:
            if fam == socket.AF_INET:
                print(f"[cluster-web] 绑定失败 {addr}:{port}: {e}")
                # 2026-09-15 实测: 主控站上默认端口 8095 落在 **Windows 保留端口段**内
                # (Hyper-V/WSL 的动态端口范围, 如 7981-8080 / 8081-8180), 表现为
                # WinError 10013 "以一种访问权限不允许的方式做了一个访问套接字的尝试" ——
                # 极易被误读成"权限不够/被占用"。故显式指路, 别让人去猜。
                if getattr(e, "winerror", None) == 10013:
                    print("[cluster-web]   提示: WinError 10013 通常是端口落在 Windows "
                          "**保留端口段** (非权限问题)。查: "
                          "netsh int ipv4 show excludedportrange protocol=tcp")
                    print("[cluster-web]   换端口重试, 例如: cluster.py web --port 8850")
                return 1
            print(f"[cluster-web] (提示) IPv6 未绑定 {addr}:{port}: {e}")

    for line in _startup_lines(port, token, token_file, host):
        print(line)
    print(f"[cluster-web]   监听: {', '.join(bound)}  (port {port}; localhost 与 127.0.0.1 均可用)")
    try:
        for s in servers[1:]:
            threading.Thread(target=s.serve_forever, daemon=True).start()
        servers[0].serve_forever()
    except KeyboardInterrupt:
        print("\n[cluster-web] 退出, 端口已释放。")
    finally:
        for s in servers:
            s.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(serve())