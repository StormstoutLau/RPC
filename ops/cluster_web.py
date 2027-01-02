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
    # ── 2026-12-16 (ADR-0018): StrixFold 双机 pair 条目（pair 两站可见同一别名）────────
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
    # ── 2026-12-23: Crucible 按需引擎模型（Mistral 5 Nano 等）──────────────────
    for _al in sorted(getattr(cluster, "CRUCIBLE_MODELS", {}) or {}):
        _spec = cluster.CRUCIBLE_MODELS[_al]
        if st not in (_spec.get("stations") or ["A", "B", "C"]):
            continue
        _cr = ps.get("crucible") or {}
        _loaded = bool(_cr.get("ready") and _cr.get("model") == _spec.get("model_id"))
        d["models"].append({
            "alias": _al,
            "display": _al,
            "repo": "crucible: " + str(_spec.get("checkpoint", "")).rstrip("/").rsplit("/", 1)[-1],
            "size_gb": _spec.get("size_gb") or 0,
            "size_note": "≈" if _spec.get("size_gb") else "",
            "has_conf": True,
            "container": False,
            "backend": _spec.get("backend") or "crucible",
            "loaded": _loaded,
            "ctx_native": _spec.get("ctx_native") or 262144,
            "arch": "safetensors",
            "quant": _spec.get("quant") or "—",
            "quant_src": None,
            "params": {"ctx": _spec.get("ctx_native") or 262144,
                       "backend": _spec.get("backend") or "crucible",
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


def _append_agent_align(res):
    """load/unload 成功后把三站 agent 模型配置自动对齐日志并入响应（失败不影响操作结果）。"""
    if (res or {}).get("rc") == 0:
        try:
            a = _run_capture(lambda: (cluster._align_agents_after_change(), 0)[1])
            if a.get("log"):
                res["log"] = (res.get("log") or "") + a["log"]
        except Exception as e:
            res["log"] = (res.get("log") or "") + f"[cluster-web] ⚠ agent 自动对齐跳过: {e}\n"
    return res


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
            _append_agent_align(res)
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
            _append_agent_align(res)
            return self._json(200 if res["rc"] == 0 else 400, res)
        if path == "/api/unload":
            station = (body.get("station") or "").strip().upper()
            if station:
                if station not in ("A", "B", "C"):
                    return self._json(400, {"error": f"bad station '{station}'"})
                res = _run_capture(lambda: cluster.cmd_unload_on(station))
            else:
                res = _run_capture(cluster.cmd_unload)
            _append_agent_align(res)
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
            cr_key = cluster._crucible_key(alias)
            if not cr_key:
                try:
                    _st_cr, _matched_cr, _is_rpc_cr, _how_cr = cluster.resolve_alias(alias)
                    if _matched_cr and cluster._crucible_key(_matched_cr):
                        cr_key = cluster._crucible_key(_matched_cr)
                        if not station:
                            station = _st_cr
                except Exception:
                    pass
            if cr_key:
                res = cluster.estimate_crucible(
                    cr_key, cluster.CRUCIBLE_MODELS[cr_key], station_opt=station,
                    ctx=_int(body.get("ctx")), npar=_int(body.get("parallel")))
                return self._json(200 if res.get("ok") else 400, res)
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
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>三机推理集群 · 统一管理</title>
<link rel="icon" href="data:,">
<style>
/* 三机推理集群统一管理页（Tufte dark++ 默认；零依赖、单文件自包含）
   主题/模式/字体由 html[data-theme][data-mode][data-font] 驱动；参考 opencode 的 theme name + mode: system。
   配色与对比度依据 docs/research/2026-12-17_统一管理页面UI重设计_立项调研.md §10.4/§10.11；
   改色请同步该对比度表与静态测试。无外部字体/CDN/构建链。 */
:root{
  --bg:#0d1117; --card:#161b22; --inset:#010409; --line:#30363d; --line-mut:#21262d;
  --fg:#e6edf3; --mut:#8b949e; --dim:#6e7681;
  --accent:#58a6ff; --accent-emph:#1f6feb; --accent-emph-hover:#388bfd;
  --accent-bg:#12233f; --accent-bd:#1f4d7a;
  --ok:#3fb950; --ok-bg:#12261e; --ok-bd:#1f4d2e;
  --warn:#d29922; --warn-bg:#272115; --warn-bd:#6b5324;
  --err:#f85149; --err-bg:#2d1618; --err-bd:#582226;
  --neutral-bg:#21262d; --btn-hover:#30363d; --border-hover:#484f58; --log-fg:#c9d1d9;
  --row-action:#272115;
  --radius:6px;
  --font-ui:'Segoe UI','Microsoft YaHei',system-ui,sans-serif;
  --serif:Georgia,'Songti SC','SimSun',serif;
  --mono:Consolas,ui-monospace,'SFMono-Regular',Menlo,monospace;
  --ui:var(--font-ui); --heading:var(--serif);
  --ctrl-bd:#6e7681; --focus:#58a6ff;
}
html[data-mode="dark"]{color-scheme:dark}
html[data-mode="light"]{color-scheme:light}
html[data-font="mono"]{--ui:var(--mono); --heading:var(--mono)}
html[data-font="serif"]{--ui:var(--serif); --heading:var(--serif)}
/* Tufte light（纸白） */
html[data-theme="tufte"][data-mode="light"]{
  --bg:#f6f4ee;--card:#fffdf7;--inset:#efede5;--line:#d5d0c3;--line-mut:#e3dfd4;
  --fg:#1f2328;--mut:#57606a;--dim:#6e7781;--accent:#0969da;--accent-emph:#0550ae;--accent-emph-hover:#0969da;
  --accent-bg:#ddf4ff;--accent-bd:#96d0ff;--ok:#1a7f37;--ok-bg:#dafbe1;--ok-bd:#9be9a8;
  --warn:#9a6700;--warn-bg:#fff8c5;--warn-bd:#eac54f;--err:#cf222e;--err-bg:#ffebe9;--err-bd:#ff8182;
  --neutral-bg:#eae9e2;--btn-hover:#e7e4da;--border-hover:#6e7781;--log-fg:#1f2328;--ctrl-bd:#6e7781;--focus:#0969da;--row-action:#fff8c5;
}
/* TokyoNight */
html[data-theme="tokyonight"][data-mode="dark"]{
  --bg:#1a1b26;--card:#24283b;--inset:#16161e;--line:#3b4261;--line-mut:#2f334d;
  --fg:#c0caf5;--mut:#9aa5ce;--dim:#565f89;--accent:#7aa2f7;--accent-emph:#3d59a1;--accent-emph-hover:#4a63a8;
  --accent-bg:#1e2a4a;--accent-bd:#3d59a1;--ok:#9ece6a;--ok-bg:#1e2b1f;--ok-bd:#3d6b3f;
  --warn:#e0af68;--warn-bg:#30291c;--warn-bd:#745b2d;--err:#f7768e;--err-bg:#341f26;--err-bd:#7a3443;
  --neutral-bg:#2f334d;--btn-hover:#343b57;--border-hover:#545f8f;--log-fg:#c0caf5;--ctrl-bd:#7b88bd;--focus:#7aa2f7;--row-action:#30291c;
}
html[data-theme="tokyonight"][data-mode="light"]{
  --bg:#e1e2e7;--card:#ffffff;--inset:#d8dae2;--line:#9da3b8;--line-mut:#c9ccd8;
  --fg:#1a1b26;--mut:#4c5270;--dim:#696f8c;--accent:#2e5cbf;--accent-emph:#2e5cbf;--accent-emph-hover:#4178e0;
  --accent-bg:#dbe4ff;--accent-bd:#7e9ef0;--ok:#2e6b3e;--ok-bg:#dff5e4;--ok-bd:#7fc48f;
  --warn:#7a5300;--warn-bg:#fff3c4;--warn-bd:#e0b84a;--err:#b3263b;--err-bg:#ffe3e6;--err-bd:#ed8a97;
  --neutral-bg:#e6e8ef;--btn-hover:#d3d7e3;--border-hover:#696f8c;--log-fg:#1a1b26;--ctrl-bd:#696f8c;--focus:#2e5cbf;--row-action:#fff3c4;
}
/* Everforest */
html[data-theme="everforest"][data-mode="dark"]{
  --bg:#2d353b;--card:#343f44;--inset:#232a2e;--line:#4f585e;--line-mut:#3d484d;
  --fg:#d3c6aa;--mut:#a8b3a9;--dim:#8b978f;--accent:#a7c080;--accent-emph:#3a6b4f;--accent-emph-hover:#4a7d60;
  --accent-bg:#2a3a31;--accent-bd:#5f8f6f;--ok:#a7c080;--ok-bg:#26352a;--ok-bd:#4f6f52;
  --warn:#dbbc7f;--warn-bg:#362f27;--warn-bd:#7e6a44;--err:#ff8f91;--err-bg:#3a2528;--err-bd:#8a4c4f;
  --neutral-bg:#3d484d;--btn-hover:#3f4b50;--border-hover:#6a7570;--log-fg:#d3c6aa;--ctrl-bd:#94a09a;--focus:#a7c080;--row-action:#362f27;
}
html[data-theme="everforest"][data-mode="light"]{
  --bg:#f3ead3;--card:#fdf6e3;--inset:#e9dfc6;--line:#c9bfa5;--line-mut:#ded4bb;
  --fg:#3d484d;--mut:#5f6b61;--dim:#6f7a70;--accent:#2f6f4f;--accent-emph:#2f6f4f;--accent-emph-hover:#3a7d5a;
  --accent-bg:#e0efdf;--accent-bd:#93b89b;--ok:#447033;--ok-bg:#e5f0d8;--ok-bd:#a3bf86;
  --warn:#8a5f00;--warn-bg:#f7ecd0;--warn-bd:#d9b85f;--err:#b23b3e;--err-bg:#fae0df;--err-bd:#d98a8c;
  --neutral-bg:#ede4cf;--btn-hover:#e4dbc4;--border-hover:#7d887f;--log-fg:#3d484d;--ctrl-bd:#7d887f;--focus:#2f6f4f;--row-action:#f7ecd0;
}
/* Dracula / Alucard light */
html[data-theme="dracula"][data-mode="dark"]{
  --bg:#282a36;--card:#343746;--inset:#21222c;--line:#44475a;--line-mut:#383a4a;
  --fg:#f8f8f2;--mut:#b8bcd0;--dim:#8f93ad;--accent:#bd93f9;--accent-emph:#6d4bb8;--accent-emph-hover:#7d5bc8;
  --accent-bg:#2e2a47;--accent-bd:#5d4a8a;--ok:#50fa7b;--ok-bg:#1c3528;--ok-bd:#2f6f44;
  --warn:#ffb86c;--warn-bg:#3b2f22;--warn-bd:#8a6339;--err:#ff8a8a;--err-bg:#3d2228;--err-bd:#8b3a3f;
  --neutral-bg:#44475a;--btn-hover:#4a4e63;--border-hover:#6c7293;--log-fg:#f8f8f2;--ctrl-bd:#7a7f9c;--focus:#bd93f9;--row-action:#3b2f22;
}
html[data-theme="dracula"][data-mode="light"]{
  --bg:#fffbeb;--card:#fffdf5;--inset:#f0ead8;--line:#cfc8b8;--line-mut:#e4ddcc;
  --fg:#1f1f1f;--mut:#5c5661;--dim:#7f788a;--accent:#644ac9;--accent-emph:#644ac9;--accent-emph-hover:#7a5fe0;
  --accent-bg:#ece7ff;--accent-bd:#b1a1f0;--ok:#14710a;--ok-bg:#e3f4e0;--ok-bd:#8fc48a;
  --warn:#a34d14;--warn-bg:#fbe9d9;--warn-bd:#dca071;--err:#a3144d;--err-bg:#fadfe6;--err-bd:#de8ca7;
  --neutral-bg:#eee8d8;--btn-hover:#e8e1cf;--border-hover:#7f788a;--log-fg:#1f1f1f;--ctrl-bd:#7f788a;--focus:#644ac9;--row-action:#fbe9d9;
}
*{box-sizing:border-box}
html{scroll-padding-top:84px}
body{font-family:var(--ui);margin:0;background:var(--bg);color:var(--fg);font-size:14px;line-height:1.5;text-wrap:pretty}
button,input,select{font-family:inherit;font-size:13px}
button{cursor:pointer}
code{font-family:var(--mono);font-size:.92em;overflow-wrap:anywhere}
[hidden]{display:none!important}
select{appearance:none;-webkit-appearance:none;padding:5px 26px 5px 8px;border:1px solid var(--ctrl-bd);border-radius:var(--radius);background-color:var(--bg);background-image:linear-gradient(45deg,transparent 50%,var(--mut) 50%),linear-gradient(135deg,var(--mut) 50%,transparent 50%);background-position:calc(100% - 13px) 50%,calc(100% - 8px) 50%;background-size:5px 5px,5px 5px;background-repeat:no-repeat;color:var(--fg);min-height:32px;max-width:100%}
select:hover{border-color:var(--mut)}
:focus-visible{outline:2px solid var(--focus);outline-offset:2px;border-radius:4px}
.skip-link{position:absolute;left:-9999px;top:8px;background:var(--accent-emph);color:#fff;padding:8px 12px;border-radius:var(--radius);z-index:100}
.skip-link:focus{left:8px}
.sr-only{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0,0,0,0);white-space:nowrap}
header.appbar{background:var(--card);border-bottom:1px solid var(--line);padding:10px 22px;display:flex;align-items:center;gap:10px;flex-wrap:wrap;position:sticky;top:0;z-index:30}
.brand{font-family:var(--heading);font-size:17px;font-weight:600;letter-spacing:.01em;margin:0;white-space:nowrap}
.brand small{font-family:var(--mono);font-size:11px;color:var(--mut);font-weight:400;margin-left:8px;letter-spacing:0}
.spacer{flex:1}
.top-actions{display:flex;align-items:center;gap:8px;flex-wrap:wrap}
.btn{font-size:13px;padding:6px 12px;border:1px solid var(--line);background:var(--neutral-bg);color:var(--fg);border-radius:var(--radius);transition:background .15s,border-color .15s;min-height:34px;white-space:nowrap}
.btn:hover:not(:disabled){background:var(--btn-hover);border-color:var(--border-hover)}
.btn.primary{background:var(--accent-emph);border-color:var(--accent-emph);color:#fff}
.btn.primary:hover:not(:disabled){background:var(--accent-emph-hover)}
.btn.danger{color:var(--err);border-color:var(--err-bd)}
.btn.danger:hover:not(:disabled){background:var(--err-bg);border-color:var(--err)}
.btn.mini{padding:3px 9px;font-size:12px;min-height:28px}
.btn:disabled{opacity:.45;cursor:not-allowed}
.linkish{background:none;border:0;color:var(--accent);padding:2px 4px;text-decoration:underline;font-size:12px}
.status-pill{display:inline-flex;align-items:center;gap:6px;padding:2px 9px;border-radius:20px;font-size:11px;border:1px solid var(--line-mut);background:var(--neutral-bg);color:var(--mut);white-space:nowrap}
.status-pill.ok{background:var(--ok-bg);color:var(--ok);border-color:var(--ok-bd)}
.status-pill.warn{background:var(--warn-bg);color:var(--warn);border-color:var(--warn-bd)}
.status-pill.err{background:var(--err-bg);color:var(--err);border-color:var(--err-bd)}
.dot{width:8px;height:8px;border-radius:50%;display:inline-block;flex:0 0 auto}
.dot.ok{background:var(--ok)}.dot.off{background:var(--dim)}.dot.err{background:var(--err)}.dot.warn{background:var(--warn)}
.tabbar{display:flex;gap:4px;padding:0 22px;background:var(--card);border-bottom:1px solid var(--line);position:sticky;top:55px;z-index:25;overflow-x:auto}
.tab{appearance:none;background:none;border:0;border-bottom:2px solid transparent;color:var(--mut);padding:10px 12px;font-size:13px;white-space:nowrap;border-radius:0;min-height:40px}
.tab:hover{color:var(--fg);background:var(--btn-hover)}
.tab[aria-selected="true"]{color:var(--fg);border-bottom-color:var(--accent);font-weight:600}
.wrap{padding:16px 22px 84px;max-width:1600px;margin:0 auto}
.view[hidden]{display:none!important}
.view-head{display:flex;align-items:baseline;gap:10px;flex-wrap:wrap;margin:2px 0 12px}
.view-head h2{font-family:var(--heading);font-size:16px;margin:0;font-weight:600}
.view-head .mut{font-size:12px;color:var(--mut)}
.summary{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px;margin:0 0 14px}
.tile{background:var(--card);border:1px solid var(--line);border-radius:var(--radius);padding:10px 13px;min-width:0}
.tile .k{font-size:11px;color:var(--mut);letter-spacing:.03em}
.tile .v{font-size:20px;font-weight:600;font-variant-numeric:tabular-nums;margin-top:2px;white-space:nowrap}
.tile .v small{font-size:12px;color:var(--mut);font-weight:400;margin-left:4px}
.tile .s{font-size:11px;color:var(--mut);margin-top:1px;overflow-wrap:anywhere}
.tile.alert .v{color:var(--warn)}
.card{background:var(--card);border:1px solid var(--line);border-radius:var(--radius);overflow:hidden}
.card + .card{margin-top:14px}
.card-head{padding:10px 14px;border-bottom:1px solid var(--line);display:flex;align-items:center;gap:8px;flex-wrap:wrap;background:var(--inset)}
.card-head h3{font-family:var(--heading);font-size:14px;margin:0;font-weight:600}
.card-head .mut{font-size:12px;color:var(--mut)}
.card-body{padding:0}
.card-pad{padding:12px 14px}
.mut{color:var(--mut);font-size:12px}
.mono{font-family:var(--mono);font-size:12px}
.mmeta{font-family:var(--mono);font-size:11px;color:var(--mut);margin-top:2px;overflow-wrap:anywhere}
.badge{display:inline-flex;align-items:center;gap:4px;font-size:11px;padding:1px 7px;border-radius:20px;background:var(--neutral-bg);color:var(--mut);white-space:nowrap;border:1px solid var(--line-mut);line-height:1.6}
.badge.ok{background:var(--ok-bg);color:var(--ok);border-color:var(--ok-bd)}
.badge.warn{background:var(--warn-bg);color:var(--warn);border-color:var(--warn-bd)}
.badge.err{background:var(--err-bg);color:var(--err);border-color:var(--err-bd)}
.badge.accent{background:var(--accent-bg);color:var(--accent);border-color:var(--accent-bd)}
.badge.solid{background:var(--accent-emph);color:#fff;border-color:var(--accent-emph)}
.station-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px}
.station-card .card-body{padding:0}
.st-top{display:flex;align-items:center;gap:8px;flex-wrap:wrap;padding:10px 14px;border-bottom:1px solid var(--line-mut)}
.st-title{font-family:var(--heading);font-weight:600;font-size:14px}
.st-sub{color:var(--mut);font-size:12px}
.metrics{display:flex;gap:6px;flex-wrap:wrap;padding:9px 14px;border-bottom:1px solid var(--line-mut);background:var(--inset);align-items:center}
.metric{display:inline-flex;align-items:baseline;gap:4px;padding:2px 7px;border:1px solid var(--line-mut);border-radius:4px;background:var(--bg);font-size:11px;color:var(--mut);white-space:nowrap}
.metric b{font-family:var(--mono);font-size:12px;color:var(--fg);font-weight:600;font-variant-numeric:tabular-nums}
.metric span{font-size:11px;color:var(--fg);font-variant-numeric:tabular-nums}
.metric.warn{border-color:var(--warn-bd);background:var(--warn-bg)}
.metric.warn b,.metric.warn span{color:var(--warn)}
.st-rows{padding:4px 0}
.st-row{display:flex;gap:8px;align-items:flex-start;padding:6px 14px;font-size:12px;flex-wrap:wrap}
.st-row .k{color:var(--mut);min-width:70px}
.st-row .v{flex:1;min-width:0;overflow-wrap:anywhere}
.st-acts{display:flex;gap:6px;flex-wrap:wrap;justify-content:flex-end;padding:8px 14px;border-top:1px solid var(--line-mut)}
.table-wrap{overflow-x:auto;max-width:100%}
table{width:100%;border-collapse:collapse}
th,td{text-align:left;padding:7px 11px;font-size:13px;border-bottom:1px solid var(--line-mut);vertical-align:top;font-variant-numeric:tabular-nums;overflow-wrap:anywhere}
th{background:var(--inset);color:var(--mut);font-weight:600;font-size:11px;letter-spacing:.04em;text-transform:uppercase;position:sticky;top:0;border-bottom:1px solid var(--line);white-space:nowrap}
tbody tr:last-child td{border-bottom:0}
tr.loaded{background:var(--ok-bg)}
tr.muted-row{opacity:.72}
td.acts,.card-head .acts,th.acts{white-space:nowrap;text-align:right}
td.acts .btn + .btn{margin-left:4px}
td.wrapcell{min-width:220px}
.empty{padding:16px 14px;color:var(--mut);font-size:13px}
.errorbox{margin:10px 14px;padding:9px 11px;border:1px solid var(--err-bd);background:var(--err-bg);border-radius:var(--radius);color:var(--fg);font-size:12px;overflow-wrap:anywhere}
.errorbox .mut{color:var(--mut)}
.stale{color:var(--warn)}
.warnbar{padding:9px 11px;border:1px solid var(--warn-bd);background:var(--warn-bg);border-radius:var(--radius);font-size:12px;line-height:1.6;overflow-wrap:anywhere}
.filterbar{display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin-bottom:10px}
.search{position:relative;flex:1;min-width:200px;max-width:420px}
.search input{width:100%;padding:7px 10px 7px 30px;border:1px solid var(--ctrl-bd);border-radius:var(--radius);background:var(--inset);color:var(--fg);font-size:13px;min-height:36px}
.search input::placeholder{color:var(--mut);opacity:1}
.search svg{position:absolute;left:9px;top:50%;transform:translateY(-50%);color:var(--mut);pointer-events:none}
.chips{display:flex;gap:6px;flex-wrap:wrap;align-items:center}
.chip{appearance:none;border:1px solid var(--ctrl-bd);background:var(--bg);color:var(--mut);border-radius:20px;padding:3px 10px;font-size:12px;min-height:30px}
.chip:hover{border-color:var(--mut);color:var(--fg)}
.chip[aria-pressed="true"]{background:var(--accent-bg);border-color:var(--accent);color:var(--accent)}
.model-cards{display:none}
.model-card{border:1px solid var(--line);border-radius:var(--radius);background:var(--card);padding:10px 12px;margin:10px}
.model-card .mc-top{display:flex;gap:8px;align-items:flex-start;justify-content:space-between}
.model-card .mc-name{font-weight:600;overflow-wrap:anywhere}
.model-card .mc-repo{font-family:var(--mono);font-size:11px;color:var(--mut);overflow-wrap:anywhere;margin-top:2px}
.model-card .mc-meta{display:flex;gap:6px;flex-wrap:wrap;margin-top:6px}
.model-card .mc-acts{display:flex;gap:8px;flex-wrap:wrap;margin-top:8px}
.model-card .mc-acts .btn{min-height:40px;flex:1}
.agent-card{border:1px solid var(--line);border-radius:var(--radius);background:var(--card);padding:11px 12px;margin-bottom:10px}
.agent-card .ac-top{display:flex;align-items:center;gap:7px;flex-wrap:wrap;margin-bottom:7px}
.agent-card .ac-st{font-family:var(--heading);font-weight:600;font-size:14px}
.agent-card .ac-field{margin-top:8px}
.agent-card .ac-field label{display:block;font-size:11px;color:var(--mut);margin-bottom:3px}
.agent-card select{width:100%;padding:8px 28px 8px 9px;border:1px solid var(--ctrl-bd);border-radius:var(--radius);background-color:var(--inset);color:var(--fg);min-height:40px;font-size:13px}
.agent-card .ac-acts{margin-top:9px;display:flex;gap:8px}
.agent-card .ac-acts .btn{flex:1;min-height:40px}
.agent-card .ac-meta{font-size:11px;color:var(--mut);overflow-wrap:anywhere;margin-top:3px}
.pane-tabs{display:flex;gap:4px;overflow-x:auto;border-bottom:1px solid var(--line);margin-bottom:12px;background:var(--card);border:1px solid var(--line);border-radius:var(--radius);padding:4px}
.pane-tab{appearance:none;border:0;background:none;color:var(--mut);padding:6px 11px;font-size:12px;border-radius:4px;white-space:nowrap;min-height:32px}
.pane-tab:hover{color:var(--fg);background:var(--btn-hover)}
.pane-tab[aria-selected="true"]{background:var(--accent-bg);color:var(--accent);font-weight:600}
.pane{display:none}
.pane.show{display:block}
.kv-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px}
.kv-box{border:1px solid var(--line-mut);border-radius:var(--radius);padding:9px 11px;background:var(--inset);min-width:0}
.kv-box h4{margin:0 0 5px;font-size:12px;color:var(--mut);font-weight:600}
.kv-box .line{display:flex;justify-content:space-between;gap:8px;font-size:12px;padding:2px 0;overflow-wrap:anywhere}
.kv-box .line span:last-child{font-family:var(--mono);font-size:11px;color:var(--fg);text-align:right;overflow-wrap:anywhere}
dialog{border:1px solid var(--line);border-radius:8px;background:var(--card);color:var(--fg);padding:0;max-width:560px;width:calc(100vw - 32px);box-shadow:0 12px 40px rgba(0,0,0,.5)}
dialog::backdrop{background:rgba(1,4,9,.72)}
.dlg-head{padding:12px 15px;border-bottom:1px solid var(--line);font-family:var(--heading);font-weight:600;font-size:15px}
.dlg-body{padding:12px 15px;font-size:13px;line-height:1.65;color:var(--fg);overflow-wrap:anywhere}
.dlg-body p{margin:0 0 8px}
.dlg-body code{font-family:var(--mono);font-size:12px;background:var(--inset);padding:1px 4px;border-radius:3px;overflow-wrap:anywhere}
.dlg-body input[type="number"]{padding:5px 8px;border:1px solid var(--ctrl-bd);border-radius:var(--radius);background:var(--inset);color:var(--fg);min-height:32px}
.dlg-acts{display:flex;justify-content:flex-end;gap:8px;padding:10px 15px;border-top:1px solid var(--line);background:var(--inset)}
.drawer{position:fixed;top:0;right:0;bottom:0;width:min(620px,100vw);background:var(--inset);border-left:1px solid var(--line);transform:translateX(100%);visibility:hidden;transition:transform .2s ease,visibility .2s ease;z-index:60;display:flex;flex-direction:column}
.drawer.open{transform:translateX(0);visibility:visible}
.drawer-head{display:flex;align-items:center;gap:8px;padding:11px 14px;border-bottom:1px solid var(--line);background:var(--card);flex-wrap:wrap}
.drawer-head h3{margin:0;font-family:var(--heading);font-size:14px}
.drawer-log{padding:12px 14px;overflow:auto;flex:1;font-family:var(--mono);font-size:12px;white-space:pre-wrap;color:var(--log-fg);overflow-wrap:anywhere}
.drawer-empty{color:var(--mut)}
.toast-host{position:fixed;right:16px;bottom:16px;z-index:70;display:flex;flex-direction:column;gap:8px;max-width:min(420px,calc(100vw - 32px))}
.toast{background:var(--card);border:1px solid var(--line);border-left:3px solid var(--accent);padding:9px 12px;border-radius:var(--radius);font-size:13px;box-shadow:0 6px 20px rgba(0,0,0,.4);overflow-wrap:anywhere}
.toast.ok{border-left-color:var(--ok)}.toast.err{border-left-color:var(--err)}.toast.warn{border-left-color:var(--warn)}
.bottom-nav{display:none}
.skel{height:14px;border-radius:4px;background:linear-gradient(90deg,var(--card) 25%,var(--line-mut) 37%,var(--card) 63%);background-size:400% 100%;animation:skel 1.4s ease infinite}
@keyframes skel{0%{background-position:100% 0}100%{background-position:0 0}}
.login-banner{display:none;margin:14px 22px 0;padding:10px 13px;background:var(--warn-bg);border:1px solid var(--warn-bd);border-left:2px solid var(--warn);border-radius:var(--radius);align-items:center;gap:8px;flex-wrap:wrap;font-size:13px}
.login-banner.show{display:flex}
.login-banner input{padding:5px 8px;border:1px solid var(--ctrl-bd);border-radius:var(--radius);background:var(--inset);color:var(--fg);min-height:32px}
.more-wrap{position:relative;display:none}
.more-menu{position:absolute;right:0;top:38px;background:var(--card);border:1px solid var(--line);border-radius:var(--radius);padding:5px;display:none;flex-direction:column;gap:3px;min-width:190px;z-index:40;box-shadow:0 8px 24px rgba(0,0,0,.45)}
.more-menu.open{display:flex}
.more-menu .btn{border:0;text-align:left;background:none}
.more-menu .btn:hover{background:var(--btn-hover)}
.segmented{display:none;border:1px solid var(--ctrl-bd);border-radius:var(--radius);overflow:hidden;margin-bottom:10px}
.segmented .btn{border:0;border-radius:0;flex:1;background:var(--bg);color:var(--mut);padding:7px 4px;min-height:40px}
.segmented .btn[aria-pressed="true"]{background:var(--accent-bg);color:var(--accent)}
.fieldset{border:0;padding:0;margin:0 0 13px}
.fieldset legend{font-size:11px;color:var(--mut);letter-spacing:.04em;margin-bottom:6px;padding:0;font-weight:600}
.theme-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:7px}
.theme-option{display:flex;align-items:center;gap:8px;text-align:left;border:1px solid var(--ctrl-bd);background:var(--bg);color:var(--fg);border-radius:var(--radius);padding:7px 9px;min-height:44px}
.theme-option:hover{border-color:var(--mut)}
.theme-option[aria-pressed="true"]{border-color:var(--accent);background:var(--accent-bg)}
.theme-option .swatch{display:flex;flex:0 0 auto;border-radius:4px;overflow:hidden;border:1px solid var(--line);width:38px;height:26px}
.theme-option .swatch i{display:block;flex:1}
.theme-option > span:last-child{min-width:0}
.theme-option .tname{display:block;font-size:12px;font-weight:600}
.theme-option .tdesc{display:block;font-size:11px;color:var(--mut);margin-top:1px;overflow-wrap:anywhere}
.font-preview{margin-top:7px;border:1px solid var(--line-mut);border-radius:var(--radius);background:var(--inset);padding:9px 10px;font-size:13px;overflow-wrap:anywhere}
.font-preview small{display:block;color:var(--mut);font-size:11px;margin-top:4px;font-family:var(--font-ui)}
.seg-3{display:flex;border:1px solid var(--ctrl-bd);border-radius:var(--radius);overflow:hidden}
.seg-3 button{appearance:none;flex:1;border:0;border-right:1px solid var(--ctrl-bd);background:var(--bg);color:var(--mut);padding:7px 6px;font-size:12px;min-height:36px}
.seg-3 button:last-child{border-right:0}
.seg-3 button[aria-pressed="true"]{background:var(--accent-bg);color:var(--accent);font-weight:600}
.appearance-note{font-size:11px;color:var(--mut);line-height:1.55;margin:2px 0 0}
.unsaved-tag{margin-left:6px}
.station-models + .station-models{margin-top:14px}
@media (max-width:1023px){
  .station-grid{grid-template-columns:1fr}
  .kv-grid{grid-template-columns:1fr}
  .summary{grid-template-columns:repeat(2,minmax(0,1fr))}
  .tabbar{padding:0 14px;top:55px}
  header.appbar{padding:10px 14px}
  .wrap{padding:14px 14px 84px}
  .models-desktop th:first-child,.models-desktop td:first-child{position:sticky;left:0;background:var(--card);z-index:1}
  .models-desktop th:last-child,.models-desktop td:last-child{position:sticky;right:0;background:var(--card);z-index:1}
}
@media (max-width:767px){
  .station-models.mobile-hide{display:none}
  body{padding-bottom:0}
  .tabbar{display:none}
  header.appbar{position:sticky;top:0;padding:9px 12px;gap:6px}
  .brand{font-size:15px;white-space:normal}
  .brand small{display:none}
  .top-actions .hide-mobile{display:none}
  .more-wrap{display:block}
  .wrap{padding:12px 12px 84px}
  .summary{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}
  .tile{padding:8px 10px}
  .tile .v{font-size:17px}
  .card-head{padding:9px 12px}
  .st-row{padding:5px 12px}
  .st-acts{padding:8px 12px}
  .models-desktop{display:none}
  .model-cards{display:block}
  .segmented{display:flex}
  .filterbar{position:sticky;top:47px;z-index:20;background:var(--bg);padding:8px 0 6px;margin-bottom:6px}
  .search{max-width:none;min-width:0;flex-basis:100%}
  .view-head{margin-bottom:8px}
  .view-head h2{font-size:15px}
  dialog{width:calc(100vw - 20px);max-height:85dvh;margin-bottom:10px}
  .dlg-body{max-height:52dvh;overflow:auto}
  .dlg-acts{flex-direction:column-reverse}
  .dlg-acts .btn{width:100%;min-height:44px}
  .drawer{width:100vw;border-left:0}
  .toast-host{left:12px;right:12px;bottom:70px;max-width:none}
  .bottom-nav{display:flex;position:fixed;left:0;right:0;bottom:0;z-index:50;background:var(--card);border-top:1px solid var(--line);padding-bottom:env(safe-area-inset-bottom)}
  .bottom-nav .tab{flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:2px;min-height:56px;padding:4px 2px;border-bottom:0;border-radius:0;font-size:11px;color:var(--mut)}
  .bottom-nav .tab[aria-selected="true"]{color:var(--accent);font-weight:600;border-top:2px solid var(--accent);padding-top:2px}
  .bottom-nav .tab svg{width:18px;height:18px}
  .pane-tabs{padding:3px}
  .table-wrap{overflow-x:auto}
  .kv-grid{grid-template-columns:1fr}
  .login-banner{margin:10px 12px 0}
  .theme-grid{grid-template-columns:1fr}
}
@media (max-width:480px){
  .wrap{padding:10px 10px 84px}
  header.appbar{padding:8px 10px}
  .brand{font-size:14px}
  .summary{gap:6px}
  .tile{padding:7px 8px}
  .tile .v{font-size:15px}
  .card-head{padding:8px 10px}
  .st-top{padding:8px 10px}
  .st-acts .btn{flex:1;min-height:38px}
  .status-pill{font-size:10px}
  .toast-host{bottom:66px}
}
@media (prefers-reduced-motion:reduce){
  *{animation:none!important;transition:none!important;scroll-behavior:auto!important}
}
</style>
<script>
/* 首屏绘制前应用外观偏好，避免主题闪烁；仅存非敏感外观偏好，不触碰登录 token */
(function(){
  try{
    var a=JSON.parse(localStorage.getItem('cluster_web.ui.appearance')||'{}')||{};
    var themes=['tufte','tokyonight','everforest','dracula'], modes=['system','dark','light'], fonts=['default','mono','serif'];
    var t=themes.indexOf(a.theme)>=0?a.theme:'tufte', m=modes.indexOf(a.mode)>=0?a.mode:'system', f=fonts.indexOf(a.font)>=0?a.font:'default';
    var r=document.documentElement; r.dataset.theme=t; r.dataset.modePref=m; r.dataset.font=f;
    r.dataset.mode=(m==='system')?(matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light'):m;
  }catch(e){var r=document.documentElement; r.dataset.theme='tufte'; r.dataset.mode='dark'; r.dataset.font='default';}
})();
</script>
</head>
<body>
<a class="skip-link" href="#main">跳到主内容</a>
<header class="appbar">
  <h1 class="brand">三机推理集群 · 统一管理</h1>
  <span class="spacer"></span>
  <div class="top-actions">
    <span class="status-pill" id="connPill" role="status" aria-live="polite"><span class="dot off" aria-hidden="true"></span><span id="connText">连接中…</span></span>
    <button class="btn hide-mobile" type="button" data-action="refresh" aria-label="刷新当前视图">刷新</button>
    <button class="btn hide-mobile" type="button" data-action="toggle-auto" id="autoBtn" aria-pressed="true" title="自动刷新开关">自动刷新：开</button>
    <button class="btn danger hide-mobile" type="button" id="bUnloadAll" data-action="unload-all">三站全部卸载</button>
    <button class="btn hide-mobile" type="button" id="bPush" data-action="push-creds">凭据重下发</button>
    <button class="btn hide-mobile" type="button" data-action="open-appearance" title="主题与字体（参考 opencode）">外观</button>
    <button class="btn hide-mobile" type="button" data-action="open-log">日志</button>
    <div class="more-wrap">
      <button class="btn" type="button" id="moreBtn" aria-expanded="false" aria-controls="moreMenu" data-action="toggle-more">更多 ▾</button>
      <div class="more-menu" id="moreMenu" role="menu">
        <button class="btn" role="menuitem" type="button" data-action="refresh">刷新当前视图</button>
        <button class="btn" role="menuitem" type="button" data-action="toggle-auto"><span class="js-auto-label">自动刷新：开</span></button>
        <button class="btn" role="menuitem" type="button" data-action="open-appearance">外观设置…</button>
        <button class="btn" role="menuitem" type="button" data-action="open-log">查看日志</button>
        <button class="btn danger" role="menuitem" type="button" data-action="unload-all">三站全部卸载</button>
        <button class="btn" role="menuitem" type="button" data-action="push-creds">凭据重下发</button>
      </div>
    </div>
  </div>
</header>
<div class="login-banner" id="loginBanner" role="region" aria-label="登录">
  <label for="tokInput">输入管理 Token</label>
  <input id="tokInput" type="password" placeholder="管理 token（仅保存在本机浏览器）" autocomplete="off">
  <button class="btn primary" type="button" data-action="login">登录</button>
  <span class="mut">?token= 链接会自动完成本机登录并清除地址栏 token（沿用现状）；完整 token 见 ~/.local/share/rpc/web-token（服务重启复用；日志里只有掩码）</span>
</div>
<nav class="tabbar" role="tablist" aria-label="主导航" id="tabbar">
  <button class="tab" role="tab" id="tab-overview" aria-controls="view-overview" aria-selected="true" tabindex="0" data-view="overview">总览 Overview</button>
  <button class="tab" role="tab" id="tab-models" aria-controls="view-models" aria-selected="false" tabindex="-1" data-view="models">模型 Models</button>
  <button class="tab" role="tab" id="tab-agents" aria-controls="view-agents" aria-selected="false" tabindex="-1" data-view="agents">Agent</button>
  <button class="tab" role="tab" id="tab-observe" aria-controls="view-observe" aria-selected="false" tabindex="-1" data-view="observe">观测 Observe</button>
  <button class="tab" role="tab" id="tab-tasks" aria-controls="view-tasks" aria-selected="false" tabindex="-1" data-view="tasks">任务 Tasks</button>
</nav>
<main id="main" class="wrap" tabindex="-1">
  <section class="view" id="view-overview" role="tabpanel" aria-labelledby="tab-overview" data-view="overview">
    <div class="view-head"><h2>总览 Overview</h2><span class="mut" id="overviewUpdated">加载中…</span><span class="spacer"></span><span class="mut">状态 8s · 模型 20s 轮询</span></div>
    <div id="overviewBody"><div class="card card-pad" aria-hidden="true"><div class="skel" style="width:40%;margin-bottom:8px"></div><div class="skel" style="width:70%"></div></div></div>
  </section>
  <section class="view" id="view-models" role="tabpanel" aria-labelledby="tab-models" data-view="models" hidden>
    <div class="view-head"><h2>模型 Models</h2><span class="mut">按站查看模型库、配置与加载状态；引擎由模型专用配方自动判定</span><span class="spacer"></span><span class="mut" id="modelsUpdated">加载中…</span></div>
    <div class="filterbar" id="modelFilterBar">
      <div class="search">
        <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.2-3.2"/></svg>
        <label class="sr-only" for="modelSearch">搜索模型、别名或仓库</label>
        <input id="modelSearch" type="search" placeholder="搜索模型 / 别名 / 仓库…" autocomplete="off">
      </div>
      <div class="chips" id="modelChips" role="group" aria-label="模型筛选"></div>
      <button class="linkish" type="button" data-action="reset-filter">重置筛选</button>
    </div>
    <div class="segmented" id="stationSeg" role="group" aria-label="选择站点" hidden></div>
    <div id="modelsBody"><div class="card card-pad" aria-hidden="true"><div class="skel" style="width:45%;margin-bottom:8px"></div><div class="skel" style="width:72%"></div></div></div>
  </section>
  <section class="view" id="view-agents" role="tabpanel" aria-labelledby="tab-agents" data-view="agents" hidden>
    <div class="view-head"><h2>A/B/C 三站 Agent 模型</h2><span class="mut">opencode 默认模型 / Claude Code 入口逐站切换（改配置并同步逐站 sha 基线）</span><span class="spacer"></span><span class="mut" id="agentsUpdated">加载中…</span></div>
    <div id="agentModels"><div class="card card-pad" aria-hidden="true"><div class="skel" style="width:38%;margin-bottom:8px"></div><div class="skel" style="width:70%"></div></div></div>
  </section>
  <section class="view" id="view-observe" role="tabpanel" aria-labelledby="tab-observe" data-view="observe" hidden>
    <div class="view-head"><h2>观测 Observe</h2><span class="mut">框架运行状态 / 统一入口平面 / 版本矩阵 / 请求统计 / 空闲 TTL</span><span class="spacer"></span><span class="mut" id="observeUpdated">加载中…</span></div>
    <div class="pane-tabs" role="tablist" aria-label="观测子页签" id="paneTabs">
      <button class="pane-tab" role="tab" id="ptab-status" aria-controls="pane-status" aria-selected="true" tabindex="0" data-pane="status">框架状态</button>
      <button class="pane-tab" role="tab" id="ptab-planes" aria-controls="pane-planes" aria-selected="false" tabindex="-1" data-pane="planes">入口平面</button>
      <button class="pane-tab" role="tab" id="ptab-versions" aria-controls="pane-versions" aria-selected="false" tabindex="-1" data-pane="versions">版本矩阵</button>
      <button class="pane-tab" role="tab" id="ptab-reqlog" aria-controls="pane-reqlog" aria-selected="false" tabindex="-1" data-pane="reqlog">请求统计</button>
      <button class="pane-tab" role="tab" id="ptab-ttl" aria-controls="pane-ttl" aria-selected="false" tabindex="-1" data-pane="ttl">空闲 TTL</button>
    </div>
    <div class="pane show" id="pane-status" role="tabpanel" aria-labelledby="ptab-status"></div>
    <div class="pane" id="pane-planes" role="tabpanel" aria-labelledby="ptab-planes"></div>
    <div class="pane" id="pane-versions" role="tabpanel" aria-labelledby="ptab-versions"></div>
    <div class="pane" id="pane-reqlog" role="tabpanel" aria-labelledby="ptab-reqlog"></div>
    <div class="pane" id="pane-ttl" role="tabpanel" aria-labelledby="ptab-ttl"></div>
  </section>
  <section class="view" id="view-tasks" role="tabpanel" aria-labelledby="tab-tasks" data-view="tasks" hidden>
    <div class="view-head"><h2>任务 Tasks</h2><span class="mut">受理区跨项目进度 + Agent 任务（只读 · 15s 自动刷新）</span><span class="spacer"></span><span class="mut" id="tasksUpdated">加载中…</span></div>
    <div id="tasksBody"><div class="card card-pad" aria-hidden="true"><div class="skel" style="width:36%;margin-bottom:8px"></div><div class="skel" style="width:68%"></div></div></div>
  </section>
</main>
<nav class="bottom-nav" role="tablist" aria-label="主导航移动端" id="bottomNav">
  <button class="tab" role="tab" aria-selected="true" tabindex="0" data-view="overview" aria-controls="view-overview"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/></svg>总览</button>
  <button class="tab" role="tab" aria-selected="false" tabindex="-1" data-view="models" aria-controls="view-models"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="M12 3 3 7.5 12 12l9-4.5L12 3Z"/><path d="M3 12l9 4.5 9-4.5"/><path d="M3 16.5 12 21l9-4.5"/></svg>模型</button>
  <button class="tab" role="tab" aria-selected="false" tabindex="-1" data-view="agents" aria-controls="view-agents"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><rect x="4" y="8" width="16" height="12" rx="2"/><path d="M12 8V4"/><circle cx="9" cy="14" r="1"/><circle cx="15" cy="14" r="1"/></svg>Agent</button>
  <button class="tab" role="tab" aria-selected="false" tabindex="-1" data-view="observe" aria-controls="view-observe"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="M3 12h4l2-7 4 14 2-7h6"/></svg>观测</button>
  <button class="tab" role="tab" aria-selected="false" tabindex="-1" data-view="tasks" aria-controls="view-tasks"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="M9 6h11M9 12h11M9 18h11"/><path d="M4 6h.01M4 12h.01M4 18h.01"/></svg>任务</button>
</nav>
<dialog id="confirmDlg" aria-labelledby="dlgTitle" aria-describedby="dlgBody">
  <div class="dlg-head" id="dlgTitle"></div>
  <div class="dlg-body" id="dlgBody"></div>
  <div class="dlg-acts" id="dlgActs"></div>
</dialog>
<dialog id="appearanceDlg" aria-labelledby="appearanceTitle" aria-describedby="appearanceDesc">
  <div class="dlg-head" id="appearanceTitle">外观设置</div>
  <div class="dlg-body">
    <p id="appearanceDesc" class="mut" style="margin-top:0">参考 opencode：主题名 + 外观模式（跟随系统/深色/浅色）；仅影响本页外观，偏好保存在本机 localStorage，不触碰登录 token。</p>
    <fieldset class="fieldset"><legend>外观模式</legend>
      <div class="seg-3" id="modeSeg" role="group" aria-label="外观模式">
        <button type="button" data-action="set-mode" data-mode="system">跟随系统</button>
        <button type="button" data-action="set-mode" data-mode="dark">深色</button>
        <button type="button" data-action="set-mode" data-mode="light">浅色</button>
      </div>
      <div class="appearance-note" id="modeHint"></div>
    </fieldset>
    <fieldset class="fieldset"><legend>主题</legend><div class="theme-grid" id="themeGrid" role="group" aria-label="主题"></div></fieldset>
    <fieldset class="fieldset"><legend>界面字体</legend>
      <label class="sr-only" for="fontSel">界面字体</label>
      <select id="fontSel">
        <option value="default">系统无衬线（Segoe UI / 微软雅黑）</option>
        <option value="mono">等宽（Consolas / Cascadia Mono）</option>
        <option value="serif">衬线（Georgia / 宋体）</option>
      </select>
      <div class="font-preview" id="fontPreview">deepseek-v4-flash-1214 · GTT 89.0 / 117.2 GiB · halogen 容器运行中<small>模型别名、数字与路径保持等宽；此预览展示当前界面字体</small></div>
    </fieldset>
  </div>
  <div class="dlg-acts"><button class="btn" type="button" data-action="appearance-reset">恢复默认</button><button class="btn primary" type="button" data-action="appearance-done">完成</button></div>
</dialog>
<aside class="drawer" id="logDrawer" aria-label="操作日志" aria-hidden="true">
  <div class="drawer-head"><h3>操作日志</h3><span class="mut" id="logMeta">共 0 条</span><span class="spacer"></span><button class="btn mini" type="button" data-action="copy-log">复制</button><button class="btn mini" type="button" data-action="download-log">下载</button><button class="btn mini" type="button" data-action="close-log">关闭</button></div>
  <div class="drawer-log" id="logBox"><span class="drawer-empty">尚无操作记录。操作确认、结果与错误会记录在此。</span></div>
</aside>
<div class="toast-host" id="toastHost" aria-live="polite" aria-atomic="false"></div>
<script>
'use strict';
/* ── 工具 ── */
let token = localStorage.getItem('cluster_token') || '';
const $ = function(s, r){ return (r || document).querySelector(s); };
const $$ = function(s, r){ return Array.from((r || document).querySelectorAll(s)); };
function esc(s){ return String(s == null ? '' : s).replace(/[&<>"']/g, function(c){
  return ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c];
}); }
function fmtTime(d){ const p = function(n){ return String(n).padStart(2,'0'); };
  return p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds()); }
const ST = ['A','B','C'];
const VIEWS = ['overview','models','agents','observe','tasks'];
const PANES = ['status','planes','versions','reqlog','ttl'];
const FRAME_NAMES = ['llama','unsloth','vllm','litellm','opencode','claude','strixfold'];
const POLL_MS = {status:8000, models:20000, metrics:20000, planes:20000, ttl:20000, inbox:15000, agent:15000, agentModels:30000};

const S = {
  view:'overview', pane:'status',
  data:{}, at:{}, err:{}, busy:{}, gen:{}, timers:{}, renderedSig:{}, pendingArea:{},
  filter:{q:'', chip:'all', station:'A'}, dropField:{},
  logs:[], opBusy:false, auto:true, authErr:false,
  appearance:{theme:'tufte', mode:'system', font:'default'},
  pending:null, logOpen:false
};

/* ── 外观偏好（主题名 + 模式 + 字体；参考 opencode；与登录 token 分离） ── */
const THEMES = [
  {id:'tufte', name:'Tufte', desc:'默认 · 纸感高对比', sw:['#0d1117','#161b22','#58a6ff']},
  {id:'tokyonight', name:'TokyoNight', desc:'深蓝紫 · opencode 内置风格', sw:['#1a1b26','#24283b','#7aa2f7']},
  {id:'everforest', name:'Everforest', desc:'护眼绿褐', sw:['#2d353b','#343f44','#a7c080']},
  {id:'dracula', name:'Dracula', desc:'高饱和紫红', sw:['#282a36','#343746','#bd93f9']}
];
function loadAppearance(){
  const r = document.documentElement;
  return {
    theme: THEMES.some(function(t){ return t.id === r.dataset.theme; }) ? r.dataset.theme : 'tufte',
    mode: ['system','dark','light'].indexOf(r.dataset.modePref) >= 0 ? r.dataset.modePref : 'system',
    font: ['default','mono','serif'].indexOf(r.dataset.font) >= 0 ? r.dataset.font : 'default'
  };
}
function saveAppearance(){ try{ localStorage.setItem('cluster_web.ui.appearance', JSON.stringify(S.appearance)); }catch(_){} }
function resolvedMode(){ return S.appearance.mode === 'system'
  ? (window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light')
  : S.appearance.mode; }
function applyAppearance(){
  const r = document.documentElement; const res = resolvedMode();
  r.dataset.theme = S.appearance.theme; r.dataset.modePref = S.appearance.mode;
  r.dataset.mode = res; r.dataset.font = S.appearance.font;
}
function renderAppearance(){
  $$('#modeSeg [data-mode]').forEach(function(b){ b.setAttribute('aria-pressed', String(b.dataset.mode === S.appearance.mode)); });
  const hint = $('#modeHint');
  if(hint) hint.textContent = '当前生效：' + (resolvedMode() === 'dark' ? '深色' : '浅色') + '（跟随系统由 prefers-color-scheme 决定）';
  const grid = $('#themeGrid');
  if(grid) grid.innerHTML = THEMES.map(function(t){
    return '<button type="button" class="theme-option" data-action="set-theme" data-theme="' + t.id + '" aria-pressed="' + (S.appearance.theme === t.id) + '">'
      + '<span class="swatch" aria-hidden="true">' + t.sw.map(function(c){ return '<i style="background:' + c + '"></i>'; }).join('') + '</span>'
      + '<span><span class="tname">' + esc(t.name) + '</span><span class="tdesc">' + esc(t.desc) + '</span></span></button>';
  }).join('');
  const fs = $('#fontSel'); if(fs) fs.value = S.appearance.font;
}
function openAppearance(){
  const m = $('#moreMenu'); if(m) m.classList.remove('open');
  const mb = $('#moreBtn'); if(mb) mb.setAttribute('aria-expanded','false');
  renderAppearance();
  const d = $('#appearanceDlg');
  if(d && typeof d.showModal === 'function' && !d.open) d.showModal();
}

/* ── 鉴权（沿用现状：手动 token 存 localStorage + X-Auth-Token；?token= 由服务端 302 + Cookie 引导） ── */
function showLogin(){ S.authErr = true; const b = $('#loginBanner'); if(b) b.classList.add('show'); renderConn(); }
function hideLogin(){ S.authErr = false; const b = $('#loginBanner'); if(b) b.classList.remove('show'); }
async function saveToken(){
  const box = $('#tokInput'); token = box ? box.value.trim() : '';
  try{ localStorage.setItem('cluster_token', token); }catch(_){}
  if(!token){ showLogin(); showToast('Token 为空，请重新输入', 'warn'); return; }
  let ok = true;
  try{
    const r = await fetch('/api/ttl', {headers:{'X-Auth-Token':token}});
    ok = (r.status !== 401);
  }catch(_){ ok = true; }
  if(!ok){ showLogin(); showToast('Token 无效或已过期，请重新输入', 'err'); return; }
  hideLogin();
  showToast('已保存 Token，正在刷新当前视图', 'ok');
  const keys = activeKeys().slice();
  if(S.view === 'observe' && (S.pane === 'versions' || S.pane === 'reqlog')) keys.push(S.pane);
  Array.from(new Set(keys)).forEach(function(k){ refresh(k, true); });
}
async function api(method, path, body){
  const r = await fetch(path, {method:method, headers:{'Content-Type':'application/json','X-Auth-Token':token}, body: body ? JSON.stringify(body) : undefined});
  if(r.status === 401){ showLogin(); throw new Error('unauthorized'); }
  if(r.status === 404) throw new Error('not found');
  let j = null;
  try{ j = await r.json(); }catch(_){ j = null; }
  if(r.status >= 500 && !(j && (j.log !== undefined || j.rc !== undefined))) throw new Error('server ' + r.status);
  if(j === null) throw new Error('bad response');
  return j;
}

/* ── Toast / 日志抽屉 ── */
function showToast(msg, kind){
  const h = $('#toastHost'); if(!h) return;
  const el = document.createElement('div'); el.className = 'toast ' + (kind || 'ok');
  el.setAttribute('role', kind === 'err' ? 'alert' : 'status'); el.textContent = msg;
  h.appendChild(el); setTimeout(function(){ el.remove(); }, 4200);
}
function appendLog(msg){
  S.logs.push('[' + fmtTime(new Date()) + '] ' + msg);
  const box = $('#logBox');
  if(box){ box.textContent = S.logs.join('\n'); box.scrollTop = box.scrollHeight; }
  const meta = $('#logMeta'); if(meta) meta.textContent = '共 ' + S.logs.length + ' 条';
}
function openLog(){ S.logOpen = true; const d = $('#logDrawer'); if(d){ d.classList.add('open'); d.setAttribute('aria-hidden','false'); } }
function closeLog(){ S.logOpen = false; const d = $('#logDrawer'); if(d){ d.classList.remove('open'); d.setAttribute('aria-hidden','true'); } }
function logShow(msg){ appendLog(msg); openLog(); }
function copyText(txt){
  if(navigator.clipboard && navigator.clipboard.writeText) return navigator.clipboard.writeText(txt);
  return new Promise(function(resolve, reject){
    const ta = document.createElement('textarea'); ta.value = txt; ta.style.position = 'fixed'; ta.style.left = '-9999px';
    document.body.appendChild(ta); ta.select();
    try{ document.execCommand('copy'); resolve(); }catch(e){ reject(e); }finally{ ta.remove(); }
  });
}
function downloadLog(){
  const txt = S.logs.join('\n'); if(!txt){ showToast('暂无日志可下载', 'warn'); return; }
  const blob = new Blob([txt], {type:'text/plain;charset=utf-8'});
  const url = URL.createObjectURL(blob); const a = document.createElement('a');
  a.href = url; a.download = 'cluster-web-log-' + Date.now() + '.txt';
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(function(){ URL.revokeObjectURL(url); }, 1000);
}

/* ── 确认弹窗（<dialog>；不支持时回退 window.confirm） ── */
let dlgLastFocus = null;
function openConfirm(opt){
  const d = $('#confirmDlg');
  if(!d || typeof d.showModal !== 'function'){
    const tmp = document.createElement('div'); tmp.innerHTML = opt.bodyHtml || '';
    if(window.confirm((opt.title || '确认操作') + '\n\n' + (tmp.textContent || ''))){
      const data = typeof opt.collect === 'function' ? opt.collect() : null;
      if(data !== false && typeof opt.onConfirm === 'function') opt.onConfirm(data);
    }
    return;
  }
  dlgLastFocus = document.activeElement;
  $('#dlgTitle').textContent = opt.title || '确认操作';
  $('#dlgBody').innerHTML = opt.bodyHtml || '';
  const acts = $('#dlgActs'); acts.innerHTML = '';
  const cancel = document.createElement('button'); cancel.type = 'button'; cancel.className = 'btn';
  cancel.textContent = opt.cancelLabel || '取消'; cancel.dataset.action = 'dlg-cancel';
  const ok = document.createElement('button'); ok.type = 'button'; ok.className = 'btn ' + (opt.danger ? 'danger' : 'primary');
  ok.textContent = opt.confirmLabel || '确认'; ok.dataset.action = 'dlg-confirm';
  acts.appendChild(cancel); acts.appendChild(ok);
  S.pending = opt;
  d.showModal();
  try{ (opt.danger || opt.focusCancel ? cancel : ok).focus(); }catch(_){}
}
function closeConfirm(){ const d = $('#confirmDlg'); if(d && d.open) d.close(); S.pending = null; }

/* ── 状态保持渲染 ── */
function isEditingIn(root){
  const ae = document.activeElement;
  if(!ae || !root.contains(ae)) return false;
  return /^(INPUT|SELECT|TEXTAREA)$/.test(ae.tagName || '');
}
function captureUi(root){
  const snap = {scrollTop:root.scrollTop, scrollLeft:root.scrollLeft, tables:[], fields:[], activeId:null};
  root.querySelectorAll('.table-wrap').forEach(function(w, i){ snap.tables.push({i:i, left:w.scrollLeft}); });
  const ae = document.activeElement;
  if(ae && root.contains(ae) && ae.id) snap.activeId = ae.id;
  root.querySelectorAll('select[id],input[id]').forEach(function(el){
    if(S.dropField && S.dropField[el.id]){ delete S.dropField[el.id]; return; }
    snap.fields.push({id:el.id, value:el.value, orig:el.dataset.orig || ''});
  });
  return snap;
}
function syncDirty(el){
  if(!el || el.tagName !== 'SELECT') return;
  const orig = el.dataset.orig || '';
  const dirty = !!orig && el.value !== orig;
  if(dirty){ el.dataset.dirty = '1'; el.title = '未保存的选择（点击“切换”提交）'; }
  else { delete el.dataset.dirty; el.removeAttribute('title'); }
  const next = el.nextElementSibling;
  const tag = (next && next.classList && next.classList.contains('unsaved-tag')) ? next : null;
  if(dirty){
    if(!tag){
      const sp = document.createElement('span'); sp.className = 'badge warn unsaved-tag'; sp.textContent = '未保存';
      el.insertAdjacentElement('afterend', sp);
    }
  } else if(tag){ tag.remove(); }
}
function restoreUi(root, snap){
  root.scrollTop = snap.scrollTop || 0; root.scrollLeft = snap.scrollLeft || 0;
  root.querySelectorAll('.table-wrap').forEach(function(w, i){
    const rec = snap.tables.find(function(t){ return t.i === i; });
    if(rec) w.scrollLeft = rec.left;
  });
  snap.fields.forEach(function(rec){
    const el = document.getElementById(rec.id);
    if(!el) return;
    if(el.tagName === 'SELECT' && rec.value){
      const has = Array.from(el.options || []).some(function(o){ return o.value === rec.value; });
      if(has) el.value = rec.value;
    }
    syncDirty(el);
  });
  if(snap.activeId){
    const a = document.getElementById(snap.activeId);
    if(a && root.contains(a)){ try{ a.focus({preventScroll:true}); }catch(_){} }
  }
}
function applyArea(area, html){
  const el = document.getElementById(area); if(!el) return;
  if(S.renderedSig[area] === html){
    if(!isEditingIn(el) && el.dataset.stale){ el.dataset.stale = ''; delete S.pendingArea[area]; }
    return;
  }
  if(isEditingIn(el)){
    el.dataset.stale = '1';
    S.pendingArea[area] = true;
    return;
  }
  const snap = captureUi(el);
  el.innerHTML = html;
  restoreUi(el, snap);
  S.renderedSig[area] = html;
  delete S.pendingArea[area];
  el.dataset.stale = '';
}
function anyDialogOpen(){
  const c = $('#confirmDlg'), a = $('#appearanceDlg');
  return !!((c && c.open) || (a && a.open));
}
function flushStale(){
  if(anyDialogOpen() || S.opBusy) return;
  const ae = document.activeElement;
  if(ae && /^(INPUT|SELECT|TEXTAREA)$/.test(ae.tagName || '') && ae.closest('[data-stale="1"]')) return;
  S.pendingArea = {}; S.renderedSig = {};
  renderView(S.view);
}

/* ── 轮询调度与状态缓存 ── */
function activeKeys(){
  if(S.view === 'overview') return ['status','models','metrics'];
  if(S.view === 'models') return ['models','metrics'];
  if(S.view === 'agents') return ['agentModels'];
  if(S.view === 'observe'){
    if(S.pane === 'status') return ['status'];
    if(S.pane === 'planes') return ['planes'];
    if(S.pane === 'ttl') return ['ttl'];
    return [];
  }
  if(S.view === 'tasks') return ['inbox','agent'];
  return [];
}
function clearTimer(k){ if(S.timers[k]){ clearTimeout(S.timers[k]); S.timers[k] = null; } }
function clearAllTimers(){ Object.keys(S.timers).forEach(clearTimer); }
function schedule(k){
  clearTimer(k);
  if(!S.auto || document.hidden) return;
  if(!POLL_MS[k]) return;
  if(activeKeys().indexOf(k) < 0) return;
  S.timers[k] = setTimeout(function(){ S.timers[k] = null; refresh(k); }, POLL_MS[k]);
}
function syncTimers(){
  Object.keys(S.timers).forEach(function(k){
    if(!S.auto || document.hidden || activeKeys().indexOf(k) < 0) clearTimer(k);
  });
  if(S.auto && !document.hidden){
    activeKeys().forEach(function(k){ if(POLL_MS[k] && !S.timers[k]) schedule(k); });
  }
}
function fetchKey(k){
  const map = {status:'/api/status', models:'/api/models', metrics:'/api/metrics', planes:'/api/planes',
    ttl:'/api/ttl', inbox:'/api/inbox', agent:'/api/agent', agentModels:'/api/agent-models',
    versions:'/api/versions', reqlog:'/api/reqlog'};
  return api('GET', map[k]);
}
async function refresh(k, force){
  if(document.hidden && !force) return;
  if(S.busy[k] && !force) return;
  const gen = S.gen[k] = (S.gen[k] || 0) + 1;
  S.busy[k] = true;
  try{
    const data = await fetchKey(k);
    if(gen !== S.gen[k]) return;
    S.data[k] = data; S.at[k] = Date.now(); S.err[k] = null;
    renderKey(k);
  }catch(e){
    if(e && e.message === 'unauthorized'){ renderConn(); return; }
    if(gen !== S.gen[k]) return;
    S.err[k] = (e && e.message) ? e.message : String(e);
    renderKey(k);
  }finally{
    if(gen === S.gen[k]) S.busy[k] = false;
    if(POLL_MS[k]) schedule(k);
  }
}
function ensureKey(k){
  if(S.busy[k]) return;
  const poll = POLL_MS[k];
  if(!S.at[k] || (poll && (Date.now() - S.at[k] > 2 * poll))) refresh(k);
}
function ensureVisibleKeys(){
  activeKeys().forEach(ensureKey);
  if(S.view === 'observe' && (S.pane === 'versions' || S.pane === 'reqlog')) ensureKey(S.pane);
}
function manualRefresh(){
  const keys = activeKeys().slice();
  if(S.view === 'observe' && (S.pane === 'versions' || S.pane === 'reqlog')) keys.push(S.pane);
  const uniq = Array.from(new Set(keys));
  if(!uniq.length) return;
  uniq.forEach(function(k){ refresh(k, true); });
  showToast('已刷新当前视图', 'ok');
}
function toggleAuto(){
  S.auto = !S.auto;
  $$('[data-action="toggle-auto"]').forEach(function(b){
    if(b.id === 'autoBtn') b.setAttribute('aria-pressed', String(S.auto));
    const lab = b.querySelector('.js-auto-label');
    if(lab) lab.textContent = '自动刷新：' + (S.auto ? '开' : '暂停');
    else if(b.id === 'autoBtn') b.textContent = '自动刷新：' + (S.auto ? '开' : '暂停');
  });
  if(S.auto){ syncTimers(); ensureVisibleKeys(); showToast('自动刷新已开启', 'ok'); }
  else { clearAllTimers(); showToast('自动刷新已暂停（仍可手动刷新）', 'warn'); }
}

/* ── 渲染基础件 ── */
function humanErr(msg){
  const s = String(msg || '');
  if(/Failed to fetch|NetworkError|network|Load failed/i.test(s)) return '网络不可用或服务未响应';
  if(/timeout|timed out/i.test(s)) return '请求超时';
  const m = s.match(/^server (\d+)$/); if(m) return '服务端错误 HTTP ' + m[1];
  if(/not found/i.test(s)) return '接口不存在';
  if(/bad response/i.test(s)) return '响应格式异常';
  return '请求失败';
}
function errorBox(keys){
  let out = '';
  (keys || []).forEach(function(k){
    if(S.err[k]){
      out += '<div class="errorbox" role="alert"><b>加载失败：' + esc(humanErr(S.err[k])) + '</b> '
        + '<code class="mono">' + esc(S.err[k]) + '</code> '
        + '<button class="linkish" type="button" data-action="retry" data-key="' + esc(k) + '">重试</button></div>';
    }
  });
  return out;
}
function skeletonCard(n){
  let s = '';
  for(let i = 0; i < (n || 3); i++) s += '<div class="skel" style="width:' + (68 - i * 13) + '%;margin-bottom:8px"></div>';
  return '<div class="card card-pad" aria-hidden="true">' + s + '</div>';
}
function tile(k, vHtml, sub, alert){
  return '<div class="tile' + (alert ? ' alert' : '') + '"><div class="k">' + esc(k) + '</div><div class="v">' + vHtml + '</div><div class="s">' + esc(sub) + '</div></div>';
}
function metric(label, val, kind, title){
  return '<span class="metric' + (kind ? ' ' + kind : '') + '"' + (title ? ' title="' + esc(title) + '"' : '') + '><b>' + esc(label) + '</b> <span>' + esc(val) + '</span></span>';
}
function fmtNum(v){ return (v === null || v === undefined || isNaN(v)) ? '—' : Number(v).toFixed(1); }
function statusBadge(kind, text){
  return '<span class="badge' + (kind ? ' ' + kind : '') + '">' + esc(text) + '</span>';
}
function frameBadge(raw){
  const t = String(raw || 'Unknown');
  if(t === 'RUNNING') return '<span class="badge ok" title="' + esc(t) + '"><span class="dot ok" aria-hidden="true"></span>正常</span>';
  if(t === 'STOPPED') return '<span class="badge" title="' + esc(t) + '"><span class="dot off" aria-hidden="true"></span>未监听</span>';
  return '<span class="badge warn" title="' + esc(t) + '"><span class="dot warn" aria-hidden="true"></span>关注</span>';
}
function healthBadge(code, base){
  const c = String(code == null ? '' : code);
  if(c === '200') return '<span class="badge ok"><span class="dot ok" aria-hidden="true"></span>' + esc(base) + ' 正常</span>';
  if(c === '000') return '<span class="badge warn"><span class="dot warn" aria-hidden="true"></span>' + esc(base) + ' 未监听</span>';
  if(!c || c === '0') return '<span class="badge warn"><span class="dot warn" aria-hidden="true"></span>' + esc(base) + ' 不可达</span>';
  return '<span class="badge warn"><span class="dot warn" aria-hidden="true"></span>' + esc(base) + ' 异常 (' + esc(c) + ')</span>';
}

/* ── 顶栏连接状态 ── */
function renderConn(){
  const pill = $('#connPill'), txt = $('#connText');
  if(!pill || !txt) return;
  const dot = pill.querySelector('.dot');
  function set(kind, text, aria){
    pill.className = 'status-pill ' + kind;
    if(dot) dot.className = 'dot ' + (kind === 'ok' ? 'ok' : kind === 'warn' ? 'warn' : 'err');
    txt.textContent = text;
    pill.setAttribute('aria-label', '连接状态：' + (aria || text));
  }
  if(S.authErr){ set('warn', '连接中断 · 需要登录', '连接中断，需要输入管理 Token'); return; }
  const d = S.data.status;
  if(S.err.status){
    const last = S.at.status ? (' · 上次成功 ' + fmtTime(new Date(S.at.status))) : '';
    set('err', '连接中断' + last, '连接中断' + last);
    return;
  }
  if(!d){ set('warn', '连接中…', '正在连接'); return; }
  let online = 0;
  ST.forEach(function(s){ if(((d.stations || {})[s] || {}).reachable) online++; });
  if(online === 3) set('ok', '连接正常 3/3 在线', '连接正常，三站全部在线');
  else if(online === 0) set('err', '连接中断 0/3 在线', '连接中断，三站均不可达');
  else set('warn', '部分站不可达 ' + online + '/3 在线', '部分站不可达，' + online + '/3 在线');
}
function timeText(keys){
  let at = 0, anyErr = false;
  (keys || []).forEach(function(k){
    if(S.at[k] && S.at[k] > at) at = S.at[k];
    if(S.err[k]) anyErr = true;
  });
  if(!at) return anyErr ? '加载失败' : '加载中…';
  if(anyErr) return '更新失败，显示上次数据 · 上次成功 ' + fmtTime(new Date(at));
  return '更新于 ' + fmtTime(new Date(at));
}
function updateTimes(){
  const map = {
    overviewUpdated: ['status','models','metrics'],
    modelsUpdated: ['models','metrics'],
    agentsUpdated: ['agentModels'],
    observeUpdated: [S.pane === 'versions' ? 'versions' : S.pane === 'reqlog' ? 'reqlog' : S.pane],
    tasksUpdated: ['inbox','agent']
  };
  Object.keys(map).forEach(function(id){
    const el = document.getElementById(id); if(el) el.textContent = timeText(map[id]);
  });
}

/* ── 引擎指标行（halogen 容器按“容器运行中（指标采集未接入）”，不误报“引擎未运行”） ── */
function stationMetricsHTML(stName, mt, mm, ms){
  const engine = (mt && mt.engine) || '';
  const models = (mm && mm.models) || [];
  const halogenLoaded = models.some(function(m){ return m.loaded && m.container; });
  if(engine === 'strixfold-rank1'){
    return '<div class="metrics"><span class="mut">指标：StrixFold rank1（无本地 API，指标见 rank0 站 :18080）</span></div>';
  }
  if(!mt || !mt.port){
    let msg = '引擎未运行';
    if(halogenLoaded) msg = 'halogen 容器运行中（指标采集未接入）';
    else if(ms && ms.reachable === false) msg = '站不可达';
    else if(mt && mt.reachable === false) msg = '站不可达';
    return '<div class="metrics"><span class="mut">' + esc(msg) + '</span></div>';
  }
  const m = mt.metrics || {};
  const has = Object.keys(m).length > 0;
  const nv = function(k){ return (m[k] !== undefined && m[k] !== null) ? Number(m[k]) : null; };
  const chips = ['<span class="badge">端口 :' + esc(mt.port) + '</span>'];
  if(engine === 'strixfold'){
    const run = nv('requests_running'), wait = nv('requests_waiting');
    chips.push(metric('运行中 running', run === null ? '—' : String(run)));
    chips.push(metric('排队中 waiting', wait === null ? '—' : String(wait), (wait !== null && wait > 0) ? 'warn' : ''));
    chips.push(metric('上下文 ctx', String(mt.ctx || 0)));
    if(nv('device_memory_bytes') !== null) chips.push(metric('显存映射 GTT', (nv('device_memory_bytes') / 1e9).toFixed(1) + ' GiB', '', 'GPU 统一内存映射'));
    const pc = nv('request_prefill_seconds_count');
    if(pc !== null && pc > 0) chips.push(metric('预填充均值 prefill avg', ((nv('request_prefill_seconds_sum') || 0) / pc).toFixed(2) + ' s/req'));
    const drafted = nv('mtp_drafted_total');
    if(drafted !== null && drafted > 0) chips.push(metric('MTP 接受率', (100 * (nv('mtp_accepted_total') || 0) / drafted).toFixed(0) + '%'));
    if(!has) chips.push('<span class="badge warn">/metrics 未启用</span>');
  } else if(engine === 'crucible'){
    chips.push(metric('按需引擎', 'Crucible', '', 'Mistral 5 Nano 等'));
    chips.push(metric('上下文 ctx', String(mt.ctx || 0)));
    if(!has) chips.push('<span class="badge warn">/metrics 未启用</span>');
  } else {
    chips.push(metric('预填充 prefill', fmtNum(nv('prompt_tokens_seconds')) + ' t/s', '', 'tokens/s'));
    chips.push(metric('解码 decode', fmtNum(nv('predicted_tokens_seconds')) + ' t/s', '', 'tokens/s'));
    chips.push(metric('槽位 slots', (mt.slots_busy || 0) + '/' + (mt.n_slots || 0), '', '使用中/总数'));
    chips.push(metric('上下文 ctx', String(mt.ctx || 0)));
    const def = nv('requests_deferred');
    if(def !== null && def > 0) chips.push(metric('排队中 waiting', String(def), 'warn'));
    if(!has) chips.push('<span class="badge warn">/metrics 未启用</span>');
  }
  return '<div class="metrics">' + chips.join('') + '</div>';
}

/* ── 总览 ── */
function stationCard(s, ms, mm, mmt){
  const reachable = mm ? !!mm.reachable : (ms ? !!ms.reachable : null);
  const engine = (ms && ms.engine) || (mm && mm.engine) || '—';
  const loaded = (ms && ms.loaded) || (mm && mm.loaded) || '(无)';
  const models = (mm && mm.models) || [];
  const frames = (ms && ms.frames) || {};
  const running = [];
  FRAME_NAMES.forEach(function(k){ if((frames[k] || {}).status === 'RUNNING') running.push(k); });
  const frameBadges = running.map(function(k){
    return '<span class="badge ok"><span class="dot ok" aria-hidden="true"></span>' + esc(k) + '</span>';
  }).join(' ');
  const libBadges = models.slice(0, 3).map(function(m){ return '<span class="badge">' + esc(m.alias) + '</span>'; }).join(' ')
    + (models.length > 3 ? ' <span class="mut">+' + (models.length - 3) + '</span>' : '');
  let pill;
  if(reachable === null) pill = '<span class="status-pill"><span class="dot off" aria-hidden="true"></span>加载中</span>';
  else if(reachable) pill = '<span class="status-pill ok"><span class="dot ok" aria-hidden="true"></span>在线</span>';
  else pill = '<span class="status-pill err"><span class="dot err" aria-hidden="true"></span>不可达</span>';
  let engPill = '';
  if(engine === 'READY') engPill = '<span class="badge ok">已就绪</span>';
  else if(engine === 'STOPPED') engPill = '<span class="badge">空闲</span>';
  else if(engine && engine !== '—' && engine !== '?') engPill = '<span class="badge err">' + esc(engine) + '</span>';
  return '<article class="card station-card" aria-label="' + s + ' 站状态">'
    + '<div class="st-top"><span class="st-title">' + s + ' 站</span>' + pill + (engPill ? ' ' + engPill : '')
    + '<span class="st-sub">引擎 ' + esc(engine) + '</span><span class="spacer"></span>'
    + '<span class="mut">' + esc(mm ? String(models.length) : '—') + ' 模型</span></div>'
    + stationMetricsHTML(s, mmt, mm, ms)
    + '<div class="st-rows">'
    + '<div class="st-row"><span class="k">已加载</span><span class="v"><code class="mono">' + esc(loaded === '?' ? '—' : loaded) + '</code></span></div>'
    + '<div class="st-row"><span class="k">关键帧</span><span class="v">' + (frameBadges || '<span class="mut">无运行中的框架</span>') + '</span></div>'
    + '<div class="st-row"><span class="k">模型库</span><span class="v">' + (libBadges || '<span class="mut">—</span>') + '</span></div>'
    + '</div><div class="st-acts">'
    + '<button class="btn mini" type="button" data-action="goto" data-view="models" data-station="' + s + '">查看模型</button>'
    + '<button class="btn mini" type="button" data-action="goto" data-view="agents" data-station="' + s + '">Agent 切换</button>'
    + '<button class="btn mini" type="button" data-action="goto" data-view="observe">查看观测</button>'
    + '</div></article>';
}
function renderOverview(){
  const el = $('#overviewBody'); if(!el) return;
  const st = S.data.status || null, md = S.data.models || null, mt = S.data.metrics || null;
  if(!st && !md){
    let h = errorBox(['status','models','metrics']);
    if(!h){
      h = '<div class="summary">' + [0,1,2,3].map(function(){
        return '<div class="tile"><div class="skel" style="width:60%"></div><div class="skel" style="width:42%;margin-top:8px"></div></div>';
      }).join('') + '</div>' + skeletonCard(3);
    }
    applyArea('overviewBody', h);
    return;
  }
  let online = 0, onlineKnown = false;
  if(md && md.stations){ onlineKnown = true; ST.forEach(function(s){ if((md.stations[s] || {}).reachable) online++; }); }
  else if(st && st.stations){ onlineKnown = true; ST.forEach(function(s){ if((st.stations[s] || {}).reachable) online++; }); }
  const loadedSet = new Set();
  if(md && md.stations){
    ST.forEach(function(s){ (((md.stations[s] || {}).models) || []).forEach(function(m){ if(m.loaded) loadedSet.add(m.alias); }); });
  }
  let alerts = 0;
  ST.forEach(function(s){
    const ms = (st && st.stations) ? st.stations[s] : null;
    const mm = (md && md.stations) ? md.stations[s] : null;
    if(mm){
      if(mm.reachable === false) alerts++;
      else alerts += ((mm.broken || []).length + (mm.unmanaged || []).length);
    } else if(ms && ms.reachable === false) alerts++;
    if(ms && ms.reachable !== false && ms.frames){
      Object.keys(ms.frames).forEach(function(k){
        const fs = (ms.frames[k] || {}).status;
        if(fs && fs !== 'RUNNING' && fs !== 'STOPPED') alerts++;
      });
    }
  });
  let lastAt = 0;
  ['status','models','metrics'].forEach(function(k){ if(S.at[k] && S.at[k] > lastAt) lastAt = S.at[k]; });
  let h = errorBox(['status','models','metrics']);
  h += '<div class="summary">'
    + tile('在线站', onlineKnown ? (online + '<small>/ 3</small>') : '—', onlineKnown ? (online === 3 ? '三站全部可达' : '部分站不可达') : '读取中…', onlineKnown && online < 3)
    + tile('已加载模型', md ? String(loadedSet.size) : '—', '按 alias 去重 · 不含 GTT', false)
    + tile('需关注', (st || md) ? String(alerts) : '—', alerts ? '不可达 / 未托管 / 断链 / 框架异常' : '当前无告警', alerts > 0)
    + tile('最后刷新', lastAt ? fmtTime(new Date(lastAt)) : '—', '状态 8s · 模型 20s 轮询', false)
    + '</div><div class="station-grid">';
  ST.forEach(function(s){
    const ms = (st && st.stations) ? (st.stations[s] || null) : null;
    const mm = (md && md.stations) ? (md.stations[s] || null) : null;
    const mmt = (mt && mt.stations) ? (mt.stations[s] || null) : null;
    if(!ms && !mm){
      h += '<article class="card station-card"><div class="card-pad"><div class="skel" style="width:40%;margin-bottom:8px"></div><div class="skel" style="width:70%"></div></div></article>';
      return;
    }
    h += stationCard(s, ms, mm, mmt);
  });
  h += '</div>';
  applyArea('overviewBody', h);
}

/* ── 模型视图 ── */
const CHIPS = [['all','全部'],['loaded','已加载'],['container','容器配方'],['pair','双机配方'],['gguf','GGUF'],['unmanaged','未托管'],['broken','断链']];
function matchChip(m, chip){
  if(chip === 'all') return true;
  if(chip === 'loaded') return !!m.loaded;
  if(chip === 'container') return !!m.container;
  if(chip === 'pair') return !!m.pair;
  if(chip === 'gguf') return !m.container && !m.pair;
  return true;
}
function renderModelChips(){
  const chips = $('#modelChips');
  if(chips) chips.innerHTML = CHIPS.map(function(c){
    return '<button class="chip" type="button" aria-pressed="' + (S.filter.chip === c[0] ? 'true' : 'false') + '" data-action="chip" data-chip="' + c[0] + '">' + esc(c[1]) + '</button>';
  }).join('');
  const seg = $('#stationSeg');
  if(seg) seg.innerHTML = ST.map(function(st){
    return '<button class="btn mini" type="button" aria-pressed="' + (S.filter.station === st ? 'true' : 'false') + '" data-action="station" data-station="' + st + '">' + st + ' 站</button>';
  }).join('');
}
function modelBadges(m){
  let b = '';
  if(m.loaded) b += statusBadge('ok', '已加载');
  if(m.container) b += statusBadge('accent', '容器配方 halogen');
  if(m.pair) b += statusBadge('accent', '双机配方 StrixFold');
  if(m.has_conf) b += statusBadge('', '已有配置 conf');
  else b += statusBadge('warn', '无配置（加载时生成）');
  if(!m.container && !m.pair) b += statusBadge('', 'GGUF');
  return b;
}
function modelActions(m, st){
  const alias = esc(m.alias);
  let h = '';
  if(!m.container && !m.pair) h += '<button class="btn mini" type="button" data-action="estimate-model" data-station="' + st + '" data-alias="' + alias + '" aria-label="预估 ' + st + ' 站 ' + alias + '">预估</button>';
  h += '<button class="btn mini primary" type="button" data-action="load-model" data-station="' + st + '" data-alias="' + alias + '" aria-label="在 ' + st + ' 站加载 ' + alias + '">加载</button>';
  if(m.loaded) h += '<button class="btn mini danger" type="button" data-action="unload-station" data-station="' + st + '" data-alias="' + alias + '" aria-label="卸载 ' + st + ' 站 ' + alias + '">卸载</button>';
  return h;
}
function modelMetaBits(m){
  const bits = ['原生上下文 ctx ' + (m.ctx_native == null ? '?' : m.ctx_native)];
  if(m.arch) bits.push(m.arch);
  const p = m.params || {};
  if(p.ctx) bits.push('加载上下文 ctx ' + p.ctx);
  if(p.backend) bits.push('后端 backend ' + p.backend);
  if(p.port) bits.push('端口 :' + p.port);
  if(p.n_cpu_moe) bits.push('CPU MoE 层数 n_cpu_moe ' + p.n_cpu_moe);
  if(p.rpc_target) bits.push('RPC 目标 rpc_target ' + p.rpc_target);
  return bits;
}
function modelTableHTML(list, st){
  const rows = list.map(function(m){
    const ctx = (m.params && m.params.ctx != null) ? Number(m.params.ctx).toLocaleString('en-US') : '—';
    const quant = m.quant
      ? esc(m.quant) + (m.quant_src ? ' <span class="mut">（' + (m.quant_src === 'ledger' ? '台账' : '文件名') + '）</span>' : '')
      : '<span class="mut">—</span>';
    const size = m.size_gb ? esc((m.size_note || '') + m.size_gb + ' GB') : '—';
    const meta = esc(modelMetaBits(m).join(' · '));
    return '<tr class="' + (m.loaded ? 'loaded' : '') + '">'
      + '<td class="wrapcell"><div><b>' + esc(m.display) + '</b></div>'
      + '<div class="mmeta">' + esc(m.alias) + ' · ' + esc(m.repo) + '</div>'
      + '<div class="mmeta">' + meta + '</div></td>'
      + '<td>' + size + '</td><td>' + ctx + ' · ' + quant + '</td>'
      + '<td><div class="chips">' + modelBadges(m) + '</div></td>'
      + '<td class="acts">' + modelActions(m, st) + '</td></tr>';
  }).join('');
  return '<div class="table-wrap models-desktop"><table aria-label="' + st + ' 站模型表"><thead><tr>'
    + '<th>模型</th><th>大小</th><th>上下文 ctx / 量化 quant</th><th>配置</th><th style="text-align:right">操作</th>'
    + '</tr></thead><tbody>' + rows + '</tbody></table></div>';
}
function modelCardsHTML(list, st){
  return list.map(function(m){
    const size = m.size_gb ? (m.size_note || '') + m.size_gb + ' GB' : '—';
    const ctx = (m.params && m.params.ctx != null) ? Number(m.params.ctx).toLocaleString('en-US') : '—';
    const quant = m.quant || '—';
    const meta = esc(modelMetaBits(m).join(' · '));
    return '<div class="model-card"><div class="mc-top"><div>'
      + '<div class="mc-name">' + esc(m.display) + '</div>'
      + '<div class="mc-repo">' + esc(m.alias) + ' · ' + esc(m.repo) + '</div></div>'
      + (m.loaded ? statusBadge('ok', '已加载') : '') + '</div>'
      + '<div class="mc-meta">' + metric('大小', size) + metric('上下文 ctx', ctx) + metric('量化 quant', quant) + '</div>'
      + '<div class="mmeta">' + meta + '</div>'
      + '<div class="chips" style="margin-top:6px">' + modelBadges(m) + '</div>'
      + '<div class="mc-acts">' + modelActions(m, st) + '</div></div>';
  }).join('');
}
function renderModelsView(){
  renderModelChips();
  const el = $('#modelsBody'); if(!el) return;
  const md = S.data.models;
  if(!md){
    let h = errorBox(['models']);
    if(!h) h = skeletonCard(3);
    applyArea('modelsBody', h);
    return;
  }
  const q = S.filter.q.trim().toLowerCase();
  const chip = S.filter.chip;
  let out = errorBox(['models']);
  ST.forEach(function(st){
    const stt = (md.stations || {})[st] || {};
    const reachable = !!stt.reachable;
    const un = stt.unmanaged || [], br = stt.broken || [];
    let body = '';
    if(!reachable){
      body = '<div class="empty">站不可达，无法读取模型清单</div>';
    } else if(chip === 'unmanaged' || chip === 'broken'){
      const list = chip === 'unmanaged' ? un : br;
      if(!list.length){
        body = '<div class="empty">该站无' + (chip === 'unmanaged' ? '未纳管模型' : '断链软链') + '</div>';
      } else {
        body = '<div class="card-pad"><div class="mut" style="margin-bottom:8px">'
          + (chip === 'unmanaged' ? '未纳管模型（有权重、无软链）' : '断链软链（目标不存在）') + ' · ' + list.length + ' 个</div>'
          + '<div class="chips">' + list.map(function(x){ return '<code class="mono">' + esc(x) + '</code>'; }).join(' ') + '</div>'
          + (chip === 'unmanaged' ? '<div style="margin-top:10px"><button class="btn mini" type="button" data-action="models-link" data-station="' + st + '">一键补链</button></div>' : '')
          + '</div>';
      }
    } else {
      const list = (stt.models || []).filter(function(m){
        if(!matchChip(m, chip)) return false;
        if(!q) return true;
        const hay = [m.alias, m.display, m.repo, m.quant, m.arch].filter(Boolean).join(' ').toLowerCase();
        return hay.indexOf(q) >= 0;
      });
      let warn = '';
      if(un.length || br.length){
        warn = '<div class="card-pad"><div class="warnbar">';
        if(un.length) warn += '<div><b>' + un.length + '</b> 个模型未纳管（有权重、无软链 → 清单与加载都看不到） '
          + '<button class="btn mini" type="button" data-action="models-link" data-station="' + st + '">一键补链</button></div>'
          + '<div class="mmeta">' + un.map(esc).join(' · ') + '</div>';
        if(br.length) warn += '<div' + (un.length ? ' style="margin-top:6px"' : '') + '><b>' + br.length + '</b> 个软链已断（目标不存在，建议清理）</div>'
          + '<div class="mmeta">' + br.map(esc).join(' · ') + '</div>';
        warn += '</div></div>';
      }
      if(!list.length){
        body = warn + '<div class="empty">该站暂无匹配模型，试试重置筛选。<button class="linkish" type="button" data-action="reset-filter">重置筛选</button></div>';
      } else {
        body = warn + modelTableHTML(list, st) + '<div class="model-cards">' + modelCardsHTML(list, st) + '</div>';
      }
    }
    const hasLoadedRow = (stt.models || []).some(function(m){ return m.loaded; });
    const headUnload = (reachable && stt.loaded && stt.loaded !== '?' && stt.loaded !== '(无)' && !hasLoadedRow)
      ? ' <button class="btn mini danger" type="button" data-action="unload-station" data-station="' + st + '">卸载本站</button>' : '';
    out += '<section class="station-models" data-st="' + st + '" aria-label="' + st + ' 站模型">'
      + '<div class="card"><div class="card-head"><h3>' + st + ' 站</h3>'
      + '<span class="mut">引擎 ' + esc(stt.engine || '—') + ' · 已加载 ' + esc(stt.loaded || '—') + '</span>'
      + '<span class="spacer"></span>'
      + '<span class="status-pill ' + (reachable ? 'ok' : 'err') + '"><span class="dot ' + (reachable ? 'ok' : 'err') + '" aria-hidden="true"></span>' + (reachable ? '在线' : '不可达') + '</span>'
      + headUnload + '</div><div class="card-body">' + body + '</div></div></section>';
  });
  applyArea('modelsBody', out);
  syncStationVisibility();
}
function syncStationVisibility(){
  const mobile = window.matchMedia('(max-width:767px)').matches;
  $$('.station-models').forEach(function(el){
    el.classList.toggle('mobile-hide', mobile && el.dataset.st !== S.filter.station);
  });
  const seg = $('#stationSeg');
  if(seg) seg.hidden = !mobile;
}

/* ── Agent 视图（opencode 默认模型 / Claude Code 默认入口） ── */
function profilesLabel(profs, id){
  const p = (profs || []).find(function(x){ return x.id === id; });
  return p ? (p.label || p.id) : id;
}
function agentSelOpts(opts, curId){
  return (opts || []).map(function(o){
    return '<option value="' + esc(o.id) + '" title="' + esc(o.hint || '') + '"' + (o.id === curId ? ' selected' : '') + '>' + esc(o.label || o.id) + '</option>';
  }).join('');
}
function claudeSelOpts(profs, curId){
  return (profs || []).map(function(p){
    return '<option value="' + esc(p.id) + '" title="' + esc(p.hint || '') + '"' + ((p.active || p.id === curId) ? ' selected' : '') + '>' + esc(p.label || p.id) + '</option>';
  }).join('');
}
function agentsDesktop(am){
  const stations = am.stations || {};
  let h = '<div class="card"><div class="card-head"><h3>opencode 默认模型</h3>'
    + '<span class="mut">写 opencode.jsonc 顶层 model；已开会话需重启生效；不影响正在运行的推理引擎</span></div>'
    + '<div class="card-body"><div class="table-wrap"><table aria-label="opencode 默认模型"><thead><tr>'
    + '<th>站</th><th>当前默认模型</th><th>切换为</th><th>引擎健康</th><th class="acts">操作</th></tr></thead><tbody>';
  ST.forEach(function(st){
    const s = stations[st] || {};
    if(!s.reachable){ h += '<tr><td><b>' + st + '</b></td><td colspan="4" class="mut">站不可达</td></tr>'; return; }
    if(!s.ok){ h += '<tr><td><b>' + st + '</b></td><td colspan="4" class="mut">配置解析失败：<code class="mono">' + esc(s.error || '?') + '</code></td></tr>'; return; }
    const opts = s.options || [];
    const cur = opts.find(function(o){ return o.id === s.model; });
    h += '<tr><td><b>' + st + '</b></td>'
      + '<td><code class="mono">' + esc(s.model || '') + '</code>'
      + (cur && cur.hint ? '<div class="mmeta">' + esc(cur.hint) + '</div>' : '')
      + '<div class="mmeta">sha ' + esc(String(s.sha256 || '').slice(0,12)) + '…</div></td>'
      + '<td><label class="sr-only" for="agentSel' + st + '">' + st + ' 站 opencode 默认模型选择</label>'
      + '<select id="agentSel' + st + '" data-orig="' + esc(s.model || '') + '" aria-label="' + st + ' 站 opencode 默认模型选择">' + agentSelOpts(opts, s.model) + '</select></td>'
      + '<td><div class="chips">' + healthBadge((s.health || {}).local, '推理 :8080') + healthBadge((s.health || {}).strixfold, 'StrixFold :18084') + healthBadge((s.health || {}).crucible, 'Crucible :8790') + healthBadge((s.health || {}).halogen, 'halogen :8731') + '</div></td>'
      + '<td class="acts"><button class="btn mini primary" type="button" data-action="switch-agent" data-station="' + st + '">切换</button></td></tr>';
  });
  h += '</tbody></table></div></div></div>';
  h += '<div class="card"><div class="card-head"><h3>Claude Code 默认入口</h3>'
    + '<span class="mut">写 ~/.claude/settings.json 的 env 三项并同步逐站 sha 基线；不改 permissions / apiKeyHelper</span></div>'
    + '<div class="card-body"><div class="table-wrap"><table aria-label="Claude Code 默认入口"><thead><tr>'
    + '<th>站</th><th>当前入口</th><th>切换为</th><th>会话模型 · 窗口</th><th class="acts">操作</th></tr></thead><tbody>';
  ST.forEach(function(st){
    const s = stations[st] || {}; const cl = s.claude || {};
    if(!s.reachable){ h += '<tr><td><b>' + st + '</b></td><td colspan="4" class="mut">站不可达</td></tr>'; return; }
    if(cl.error){ h += '<tr><td><b>' + st + '</b></td><td colspan="4" class="mut">claude settings 解析失败：<code class="mono">' + esc(cl.error) + '</code></td></tr>'; return; }
    const profs = s.claude_profiles || [];
    const curLabel = profilesLabel(profs, s.claude_profile);
    const curHtml = s.claude_profile
      ? '<code class="mono">' + esc(curLabel || s.claude_profile) + '</code>'
      : '<span class="badge warn">自定义入口</span>';
    const win = (cl.model || '?') + (cl.max_ctx ? ' · ctx ' + cl.max_ctx + '/' + (cl.max_out || '?') : '');
    h += '<tr><td><b>' + st + '</b></td>'
      + '<td>' + curHtml + (cl.wrapper ? ' <span class="badge ok">claude-1214 包装器可用</span>' : '')
      + '<div class="mmeta">' + esc(cl.base_url || '?') + ' · sha ' + esc(String(cl.sha256 || '').slice(0,12)) + '…</div></td>'
      + '<td><label class="sr-only" for="claudeSel' + st + '">' + st + ' 站 Claude Code 默认入口选择</label>'
      + '<select id="claudeSel' + st + '" data-orig="' + esc(s.claude_profile || '') + '" aria-label="' + st + ' 站 Claude Code 默认入口选择">' + claudeSelOpts(profs, s.claude_profile) + '</select></td>'
      + '<td class="mut">' + esc(win) + '</td>'
      + '<td class="acts"><button class="btn mini primary" type="button" data-action="switch-claude" data-station="' + st + '">切换</button></td></tr>';
  });
  h += '</tbody></table></div></div></div>';
  const anyOpts = ((stations.A || {}).options) || [];
  h += '<div class="mut" style="margin-top:10px;line-height:1.6">当前默认模型：<code class="mono">' + esc(am.default || '—') + '</code>。'
    + (anyOpts.length ? 'opencode 选项：' + esc(anyOpts.map(function(o){ return o.id + (o.hint ? ' — ' + o.hint : ''); }).join(' · ')) + '。' : '')
    + '切换后已开会话需重启/新会话生效；<code class="mono">claude-1214</code> wrapper 仍可显式 opt-in :18084。</div>';
  return h;
}
function agentsMobile(am){
  const stations = am.stations || {};
  let h = '<div class="card"><div class="card-head"><h3>opencode 默认模型</h3><span class="mut">新会话生效</span></div><div class="card-pad">';
  ST.forEach(function(st){
    const s = stations[st] || {};
    if(!s.reachable || !s.ok){
      h += '<div class="agent-card"><div class="ac-top"><span class="ac-st">' + st + ' 站</span></div><div class="mut">'
        + (s.reachable ? ('配置解析失败：<code class="mono">' + esc(s.error || '?') + '</code>') : '站不可达') + '</div></div>';
      return;
    }
    const opts = s.options || [];
    const cur = opts.find(function(o){ return o.id === s.model; });
    h += '<div class="agent-card"><div class="ac-top"><span class="ac-st">' + st + ' 站</span>'
      + healthBadge((s.health || {}).local, '推理 :8080') + healthBadge((s.health || {}).strixfold, 'StrixFold :18084') + '</div>'
      + '<div class="mut">当前默认模型</div><div class="mono" style="overflow-wrap:anywhere">' + esc(s.model || '') + '</div>'
      + '<div class="ac-meta">' + esc((cur && cur.hint) || '') + (cur && cur.hint ? ' · ' : '') + 'sha ' + esc(String(s.sha256 || '').slice(0,12)) + '…</div>'
      + '<div class="ac-field"><label for="agentSel' + st + '">切换为</label>'
      + '<select id="agentSel' + st + '" data-orig="' + esc(s.model || '') + '" aria-label="' + st + ' 站 opencode 默认模型选择">' + agentSelOpts(opts, s.model) + '</select></div>'
      + '<div class="ac-acts"><button class="btn primary" type="button" data-action="switch-agent" data-station="' + st + '">切换</button></div></div>';
  });
  h += '</div></div>';
  h += '<div class="card"><div class="card-head"><h3>Claude Code 默认入口</h3><span class="mut">新会话生效</span></div><div class="card-pad">';
  ST.forEach(function(st){
    const s = stations[st] || {}; const cl = s.claude || {};
    if(!s.reachable || cl.error){
      h += '<div class="agent-card"><div class="ac-top"><span class="ac-st">' + st + ' 站</span></div><div class="mut">'
        + (s.reachable ? 'settings 解析失败' : '站不可达') + '</div></div>';
      return;
    }
    const profs = s.claude_profiles || [];
    const curLabel = profilesLabel(profs, s.claude_profile);
    h += '<div class="agent-card"><div class="ac-top"><span class="ac-st">' + st + ' 站</span>'
      + (s.claude_profile ? '' : '<span class="badge warn">自定义入口</span>')
      + (cl.wrapper ? '<span class="badge ok">claude-1214 包装器可用</span>' : '') + '</div>'
      + '<div class="mut">当前入口</div><div>'
      + (s.claude_profile ? '<code class="mono">' + esc(curLabel || s.claude_profile) + '</code>' : '<span class="badge warn">自定义入口</span>') + '</div>'
      + '<div class="ac-meta">' + esc(cl.base_url || '?') + ' · sha ' + esc(String(cl.sha256 || '').slice(0,12)) + '…</div>'
      + '<div class="mut" style="margin-top:6px">会话模型 · 窗口</div><div class="mono">' + esc((cl.model || '?') + ' · ctx ' + (cl.max_ctx || '?') + '/' + (cl.max_out || '?')) + '</div>'
      + '<div class="ac-field"><label for="claudeSel' + st + '">切换为</label>'
      + '<select id="claudeSel' + st + '" data-orig="' + esc(s.claude_profile || '') + '" aria-label="' + st + ' 站 Claude Code 默认入口选择">' + claudeSelOpts(profs, s.claude_profile) + '</select></div>'
      + '<div class="ac-acts"><button class="btn primary" type="button" data-action="switch-claude" data-station="' + st + '">切换</button></div></div>';
  });
  h += '</div></div><div class="mut" style="margin-top:8px;line-height:1.6">当前默认模型：<code class="mono">' + esc(am.default || '—') + '</code>。</div>';
  return h;
}
function renderAgentsView(){
  const el = $('#agentModels'); if(!el) return;
  if(!S.data.agentModels){
    let h = errorBox(['agentModels']);
    if(!h) h = skeletonCard(2);
    applyArea('agentModels', h);
    return;
  }
  const am = S.data.agentModels;
  const mobile = window.matchMedia('(max-width:767px)').matches;
  const h = errorBox(['agentModels']) + (mobile ? agentsMobile(am) : agentsDesktop(am));
  applyArea('agentModels', h);
}

/* ── 观测视图（5 个子页签） ── */
function renderPaneStatus(){
  const el = $('#pane-status'); if(!el) return;
  const d = S.data.status;
  if(!d){
    let h = errorBox(['status']);
    if(!h) h = skeletonCard(3);
    applyArea('pane-status', h); return;
  }
  let rows = '';
  ST.forEach(function(st){
    const stt = (d.stations || {})[st] || {};
    FRAME_NAMES.forEach(function(name){
      const f = (stt.frames || {})[name] || {status:'Unknown', detail:''};
      rows += '<tr><td><b>' + st + '</b>' + (stt.reachable === false ? ' <span class="badge err">不可达</span>' : '') + '</td>'
        + '<td class="mono">' + esc(name) + '</td><td>' + frameBadge(f.status) + '</td><td class="mut">' + esc(f.detail || '—') + '</td></tr>';
    });
  });
  const h = errorBox(['status'])
    + '<div class="card"><div class="card-head"><h3>框架运行状态</h3>'
    + '<span class="mut">llama / unsloth / vLLM / litellm / opencode / claude / strixfold</span></div>'
    + '<div class="card-body"><div class="table-wrap"><table aria-label="框架运行状态"><thead><tr>'
    + '<th>站</th><th>框架</th><th>状态</th><th>详情</th></tr></thead><tbody>' + rows + '</tbody></table></div></div></div>'
    + '<div class="mut" style="margin-top:8px">halogen 容器当前仅显示“容器运行中（指标采集未接入）”；P2 再评估是否扩展指标采集。</div>';
  applyArea('pane-status', h);
}
function renderPanePlanes(){
  const el = $('#pane-planes'); if(!el) return;
  const d = S.data.planes;
  if(!d){
    let h = errorBox(['planes']);
    if(!h) h = skeletonCard(3);
    applyArea('pane-planes', h); return;
  }
  let h = errorBox(['planes']) + '<div class="kv-grid">';
  ST.forEach(function(st){
    const sec = (d.secrets || {})[st] || {};
    const p = (d.providers || {})[st] || {};
    const e = (d.egress || {})[st] || {};
    const oc = p.opencode || {};
    const cl = p.claude || {};
    const sf = p.strixfold || {};
    const tw = sf.tunnel || {};
    const wr = sf.wrapper || {};
    const secOk = sec.state === 'OK';
    const egOk = String(e.http) === '200';
    const ocTxt = oc.model || oc.error || '?';
    const clTxt = (cl.token_form || cl.error || '?') + (cl.helper ? ' +apiKeyHelper' : '');
    const sfTxt = ':18084 listen=' + (tw.listen || '?') + ' health=' + (tw.health || '?')
      + ' · wrapper ' + (wr.present ? (wr.sha16 || 'present') : 'absent');
    const egTxt = egOk ? ('OK ' + (e.time || '') + 's') : ('FAIL ' + (e.http == null ? '?' : e.http));
    h += '<div class="kv-box" aria-label="' + st + ' 站入口平面"><h4>' + st + ' 站 · 平面 ② ③</h4>'
      + '<div class="line"><span>凭据落点</span><span><span class="dot ' + (secOk ? 'ok' : 'err') + '" aria-hidden="true"></span> ' + esc(sec.state || '?') + ' ' + esc(sec.note || '') + '</span></div>'
      + '<div class="line"><span>opencode 默认模型</span><span>' + esc(ocTxt) + '</span></div>'
      + '<div class="line"><span>Claude 凭据</span><span>' + esc(clTxt) + '</span></div>'
      + '<div class="line"><span>StrixFold 访问面</span><span>' + esc(sfTxt) + '</span></div>'
      + '<div class="line"><span>出站 OpenRouter</span><span>' + esc(egTxt) + '</span></div></div>';
  });
  h += '</div>';
  applyArea('pane-planes', h);
}
function renderPaneVersions(){
  const el = $('#pane-versions'); if(!el) return;
  const d = S.data.versions;
  const head = '<div class="card"><div class="card-head"><h3>引擎版本矩阵</h3>'
    + '<span class="mut">按需加载 · 不自动轮询</span><span class="spacer"></span>'
    + '<button class="btn mini" type="button" data-action="refresh-versions">刷新版本</button></div><div class="card-body">';
  let body = '';
  if(S.err.versions) body += errorBox(['versions']);
  if(!d){
    if(!S.err.versions) body += '<div class="card-pad"><div class="skel" style="width:45%;margin-bottom:8px"></div><div class="skel" style="width:72%"></div></div>';
  } else {
    const SS = d.stations || {};
    const dims = [
      ['RPC 引擎 (/opt/llama.cpp)', function(s){ return (s.rpc || {}).commit; },
        function(s){ return ((s.rpc || {}).version || '') + ((s.rpc && s.rpc.built) ? ' · ' + s.rpc.built : ''); }],
      ['RPC 完整性 (md5sum -c)', function(s){ return s.md5; }, null],
      ['单机引擎 (~/llama.cpp)', function(s){ return String((s.single || {}).commit || '').slice(0,7); },
        function(s){ return (s.single || {}).version || ''; }],
      ['LM Studio', function(s){ return s.lmstudio; }, null],
      ['opencode', function(s){ return s.opencode; }, null],
      ['内核', function(s){ return s.kernel; }, null]
    ];
    let rows = '';
    dims.forEach(function(dim){
      const name = dim[0], keyf = dim[1], extf = dim[2];
      const vals = ST.map(function(st){ return keyf(SS[st] || {}); });
      const same = vals.every(function(v){ return v === vals[0]; });
      rows += '<tr><td><b>' + esc(name) + '</b></td>';
      ST.forEach(function(st){
        const s = SS[st] || {};
        const mainV = keyf(s);
        rows += '<td class="mono"' + (same ? '' : ' style="color:var(--err);font-weight:600"') + '>'
          + esc(String(mainV === undefined ? '?' : mainV))
          + (extf && extf(s) ? '<div class="mut">' + esc(String(extf(s))) + '</div>' : '') + '</td>';
      });
      rows += '<td>' + (same ? '<span class="badge ok">一致</span>' : '<span class="badge warn">漂移</span>') + '</td></tr>';
    });
    body += '<div class="table-wrap"><table aria-label="引擎版本矩阵"><thead><tr><th>维度</th><th>A</th><th>B</th><th>C</th><th>判定</th></tr></thead><tbody>' + rows + '</tbody></table></div>';
    const sfS = function(s){ return (s && s.strixfold && s.strixfold.deployed) ? s.strixfold : null; };
    if(sfS(SS.C) || sfS(SS.B)){
      const sfDims = [
        ['StrixFold deploy', function(s){ return (sfS(s) || {}).deploy_commit || '—'; }, function(s){ return (sfS(s) || {}).deploy_created || ''; }],
        ['StrixFold conf sha', function(s){ return (sfS(s) || {}).conf_sha256 || '—'; }, null],
        ['StrixFold bundle sha', function(s){ return (sfS(s) || {}).bundle_sha256 || '—'; }, null]
      ];
      let rows2 = '';
      sfDims.forEach(function(dim){
        const name = dim[0], keyf = dim[1], extf = dim[2];
        const va = keyf(SS.C || {}), vb = keyf(SS.B || {});
        const same = (va === vb);
        rows2 += '<tr><td><b>' + esc(name) + '</b></td><td class="mono">' + esc(String(va).slice(0,12))
          + (extf && extf(SS.C || {}) ? '<div class="mut">' + esc(String(extf(SS.C || {}))) + '</div>' : '') + '</td>'
          + '<td class="mono">' + esc(String(vb).slice(0,12)) + '</td><td>'
          + (same ? '<span class="badge ok">一致</span>' : '<span class="badge warn">漂移</span>') + '</td></tr>';
      });
      body += '<div class="table-wrap"><table aria-label="StrixFold 版本矩阵"><thead><tr><th>StrixFold 1214 (C+B pair)</th><th>C</th><th>B</th><th>判定</th></tr></thead><tbody>' + rows2 + '</tbody></table></div>';
    }
  }
  applyArea('pane-versions', head + body + '</div></div>');
}
function renderPaneReqlog(){
  const el = $('#pane-reqlog'); if(!el) return;
  const d = S.data.reqlog;
  const head = '<div class="card"><div class="card-head"><h3>引擎请求 / token 统计</h3>'
    + '<span class="mut">引擎耗时口径为主 · 采样按需</span><span class="spacer"></span>'
    + '<button class="btn mini primary" type="button" data-action="sample-reqlog">采样一次（三站）</button></div><div class="card-body">';
  let body = '';
  if(S.err.reqlog) body += errorBox(['reqlog']);
  if(!d){
    if(!S.err.reqlog) body += '<div class="card-pad"><div class="skel" style="width:45%;margin-bottom:8px"></div><div class="skel" style="width:72%"></div></div>';
  } else {
    const SS = d.stations || {};
    let any = false, rows = '';
    ST.forEach(function(st){
      const s = SS[st] || {}, a = s.agg;
      if(!a){
        rows += '<tr><td><b>' + st + '</b></td><td colspan="9" class="mut">' + (s.ok ? '无样本' : '站不可达') + '</td></tr>';
        return;
      }
      any = true;
      rows += '<tr><td><b>' + st + '</b></td><td>' + esc(a.n || 0) + '</td><td>' + (a.p_tok || 0).toFixed(0) + '</td><td>' + (a.g_tok || 0).toFixed(0) + '</td>'
        + '<td><b>' + (a.p_tps == null ? '-' : esc(a.p_tps)) + '</b></td>'
        + '<td><b>' + (a.g_tps == null ? '-' : esc(a.g_tps)) + '</b></td>'
        + '<td class="mut">' + (a.g_tps_wall == null ? '-' : esc(a.g_tps_wall)) + '</td>'
        + '<td class="mut">' + (a.g_busy_ratio == null ? '-' : esc(a.g_busy_ratio)) + '</td>'
        + '<td>' + esc(a.peak_proc || 0) + '</td>'
        + '<td>' + (a.restarts ? ('<span class="badge err">' + esc(a.restarts) + '</span>') : '0') + '</td></tr>';
      if(a.cached_tok){
        rows += '<tr><td></td><td colspan="9" class="mut">KV 前缀缓存命中 ' + a.cached_tok.toFixed(0) + ' tok · 端口 ' + esc((a.ports || []).join(',')) + '</td></tr>';
      }
      if((a.engines || []).indexOf('strixfold') >= 0 || a.mtp_drafted){
        let extra = '引擎 ' + esc((a.engines || []).join(','));
        if(typeof a.requests === 'number') extra += ' · 完成请求 ' + a.requests.toFixed(0) + '（latency_count 差分）';
        if(a.mtp_drafted) extra += ' · MTP 接受 ' + a.mtp_accepted.toFixed(0) + '/' + a.mtp_drafted.toFixed(0) + ' (' + Math.round(100 * (a.mtp_accept_ratio || 0)) + '%)';
        rows += '<tr><td></td><td colspan="9" class="mut">' + extra + '</td></tr>';
      }
    });
    body += '<div class="table-wrap"><table aria-label="请求统计"><thead><tr><th>站</th><th>样本</th>'
      + '<th>提示词 token<div class="mut">prompt tok</div></th><th>生成 token<div class="mut">gen tok</div></th>'
      + '<th>预填充 pp t/s<div class="mut">引擎耗时口径</div></th><th>解码 tg t/s<div class="mut">引擎耗时口径</div></th>'
      + '<th>解码 tg t/s<div class="mut">墙钟口径</div></th><th>忙占比</th><th>峰值并发</th><th>重启</th></tr></thead><tbody>' + rows + '</tbody></table></div>';
    if(!any) body += '<div class="empty">尚无采样，点击“采样一次（三站）”。</div>';
    body += '<div class="mut" style="padding:8px 14px">站上落点 <code class="mono">' + esc(d.file || '') + '</code> · 聚合时间 ' + esc(d.time || '')
      + (any ? '' : ' · llama /metrics 无 requests 计数器；StrixFold 用 request_latency_seconds_count 表示完成请求') + '</div>';
  }
  applyArea('pane-reqlog', head + body + '</div></div>');
}
function renderPaneTtl(){
  const el = $('#pane-ttl'); if(!el) return;
  const d = S.data.ttl;
  if(!d){
    let h = errorBox(['ttl']);
    if(!h) h = skeletonCard(3);
    applyArea('pane-ttl', h); return;
  }
  const SS = d.stations || {}, pairs = d.strixfold_pairs || {};
  let rows = '';
  ST.forEach(function(st){
    const s = SS[st] || {};
    if(!s.deployed){
      rows += '<tr><td><b>' + st + '</b></td><td colspan="7" class="mut">未部署（同步 ops/station-bin/cluster-ttl 与 cluster-ttl.service/.timer）</td></tr>';
      return;
    }
    const on = s.enabled === true;
    const pair = pairs[st];
    const eng = s.engine_pid
      ? ('pid=' + esc(s.engine_pid) + ':' + esc(s.engine_port))
      : (pair ? ('<span class="badge accent">StrixFold ' + esc(pair.role || '?') + '</span> <span class="mut">人工管理</span>') : '<span class="mut">无</span>');
    const idle = (s.idle_s == null) ? '<span class="mut">未比对</span>' : (esc(s.idle_s) + 's / ' + esc(s.ttl_s) + 's');
    const la = s.last_action || {};
    const laTxt = la.iso
      ? (esc(String(la.iso).slice(11,19)) + ' ' + (la.result === 'unloaded' ? '<b>已卸载</b>' : esc(la.result)) + ' <span class="mut">(idle ' + esc(la.idle_s) + 's)</span>')
      : '<span class="mut">无</span>';
    const btn = on
      ? '<button class="btn mini danger" type="button" data-action="ttl-disable" data-station="' + st + '">关闭</button>'
      : '<button class="btn mini" type="button" data-action="ttl-enable" data-station="' + st + '">开启</button>';
    rows += '<tr><td><b>' + st + '</b></td>'
      + '<td>' + (on ? '<span class="badge ok">开</span>' : '<span class="badge">关</span>') + (s.conf_dry_run ? ' <span class="badge warn">演练</span>' : '') + '</td>'
      + '<td class="mut">' + (s.ttl_s == null ? '—' : esc(s.ttl_s) + 's') + '</td>'
      + '<td class="mut">' + esc(s.timer_enabled) + ' / ' + esc(s.timer_active) + '</td>'
      + '<td class="mut">' + eng + '</td><td>' + idle + '</td><td class="mut">' + laTxt + '</td>'
      + '<td class="acts">' + btn + '</td></tr>';
  });
  let h = errorBox(['ttl'])
    + '<div class="card"><div class="card-head"><h3>空闲 TTL 自动卸载</h3><span class="mut">默认关 · 显式开关需确认</span></div>'
    + '<div class="card-body"><div class="table-wrap"><table aria-label="空闲 TTL 状态"><thead><tr>'
    + '<th>站</th><th>开关</th><th>阈值</th><th>定时器<div class="mut">enabled / active</div></th><th>引擎</th><th>空闲 / 阈值</th><th>最近动作</th><th class="acts">操作</th>'
    + '</tr></thead><tbody>' + rows + '</tbody></table></div></div></div>';
  if(Object.keys(pairs).length){
    h += '<div class="mut" style="padding:8px 2px 0">StrixFold pair 运行中（'
      + esc(Object.keys(pairs).map(function(k){ return k + ':' + ((pairs[k] || {}).role || '?'); }).join(', '))
      + '）—— 由人工 / cluster.py 管理；pair-aware TTL 暂不实现（ADR-0019 D5/B-4 只读）</div>';
  }
  h += '<div class="mut" style="padding:6px 2px 0;line-height:1.6">默认关。开启后站上 <b>cluster-ttl</b> 每 60s 判一次：引擎空闲 ≥ 阈值即执行 <b>infer-unload</b>（会一并停掉 RPC worker）。'
    + '空闲判据是 /metrics 累计计数器的<b>差分</b>（llama.cpp 没有“最后请求时间”），Δtok=0 才计空闲；在途请求 &gt; 0 视为活跃；引擎重启/刚加载则空闲时钟重新起算。'
    + '与「零自加载」方针并存 —— TTL 只释放已加载资源，从不加载模型。聚合时间 ' + esc(d.time || '') + '</div>';
  applyArea('pane-ttl', h);
}
function renderObservePane(name){
  if(name === 'status') renderPaneStatus();
  else if(name === 'planes') renderPanePlanes();
  else if(name === 'versions') renderPaneVersions();
  else if(name === 'reqlog') renderPaneReqlog();
  else if(name === 'ttl') renderPaneTtl();
  updateTimes();
}

/* ── 任务视图（受理区 + Agent 任务；只读） ── */
const INBOX_BADGE = {{INBOX_BADGE}};
function inboxBadge(st){
  const b = INBOX_BADGE[st] || 'err';
  return '<span class="badge' + (b === 'none' ? '' : ' ' + b) + '">' + esc(st) + '</span>';
}
function fmtAge(s){
  if(s == null) return '—';
  if(s < 90) return s + 's';
  if(s < 5400) return (s / 60).toFixed(1) + 'm';
  if(s < 172800) return (s / 3600).toFixed(1) + 'h';
  return (s / 86400).toFixed(1) + 'd';
}
function renderInboxCard(){
  const head = '<div class="card"><div class="card-head"><h3>受理区 · 跨项目进度</h3><span class="mut">只读 · 15s 自动刷新</span></div><div class="card-body">';
  if(!S.data.inbox){
    return head + errorBox(['inbox'])
      + ((S.err.inbox) ? '' : '<div class="card-pad"><div class="skel" style="width:40%;margin-bottom:8px"></div><div class="skel" style="width:70%"></div></div>')
      + '</div></div>';
  }
  const d = S.data.inbox, sm = d.summary || {}, rows = d.rows || [];
  const activeRows = rows.filter(function(r){ return r.group !== 'closed'; });
  const closedRows = rows.filter(function(r){ return r.group === 'closed'; });
  let h = head + errorBox(['inbox']);
  h += '<div class="card-pad mut">受理区健康快照：共 ' + esc(sm.total == null ? '—' : sm.total) + ' 笔 · '
    + (sm.action ? ('<b style="color:var(--warn)">需动作 ' + esc(sm.action) + '</b> · ') : '需动作 0 · ')
    + '进行中 ' + esc(sm.active == null ? '—' : sm.active) + '（需动作 = 等需求方 / 等外部条件 / 等验收）</div>';
  if(!rows.length){
    h += '<div class="empty">暂无待办/受理记录</div>';
  } else {
    h += '<div class="table-wrap"><table aria-label="受理区跨项目进度"><thead><tr><th>受理项目</th><th>状态</th><th>下一动作（待办聚合）</th><th>最近变更</th></tr></thead><tbody>';
    activeRows.forEach(function(r){
      const rowCss = r.group === 'action' ? ' style="background:var(--row-action);box-shadow:inset 2px 0 0 var(--warn)"' : '';
      h += '<tr' + rowCss + '><td><b>' + esc(r.dir) + '</b></td><td>' + inboxBadge(r.state) + '</td><td>' + esc(r.next) + '</td><td class="mut">' + esc(r.updated_at) + '</td></tr>';
    });
    if(closedRows.length){
      h += '<tr><td colspan="4" class="mut" style="padding:8px 12px">— 已关闭 (' + closedRows.length + ') —</td></tr>';
      closedRows.forEach(function(r){
        h += '<tr class="muted-row"><td><b>' + esc(r.dir) + '</b></td><td>' + inboxBadge(r.state) + '</td><td>' + esc(r.next) + '</td><td class="mut">' + esc(r.updated_at) + '</td></tr>';
      });
    }
    h += '</tbody></table></div>';
  }
  h += '<div class="mut" style="padding:8px 14px">下一动作由状态机派生（见 <code>inbox/README</code> §3），无需手动维护。聚合时间 ' + esc(d.time || '') + '</div></div></div>';
  return h;
}
function renderAgentCards(){
  const head = '<div class="card"><div class="card-head"><h3>Agent 任务</h3></div><div class="card-body">';
  if(!S.data.agent){
    return head + errorBox(['agent'])
      + ((S.err.agent) ? '' : '<div class="card-pad"><div class="skel" style="width:40%;margin-bottom:8px"></div><div class="skel" style="width:70%"></div></div>')
      + '</div></div>';
  }
  const d = S.data.agent, sm = d.summary || {}, live = d.live || [], runs = d.runs || [];
  let h = errorBox(['agent']);
  h += '<div class="card"><div class="card-head"><h3>Agent 任务 · 进行中</h3><span class="mut">站上 .progress 节拍（字节口径）</span></div><div class="card-body"><div class="table-wrap"><table aria-label="进行中的 Agent 任务"><thead><tr>'
    + '<th>站</th><th>项目 proj</th><th>状态</th><th>已跑</th><th>已产出 bytes<div class="mut">字节口径</div></th><th>B/s<div class="mut">字节口径</div></th><th>距上次节拍</th><th>ETA</th><th>节拍时刻</th></tr></thead><tbody>';
  if(!live.length) h += '<tr><td colspan="9" class="empty">暂无进行中的 Agent 任务（三站均无 .progress）</td></tr>';
  live.forEach(function(b){
    if(b.error){ h += '<tr><td><b>' + esc(b.station) + '</b></td><td colspan="8" class="mut">站不可达：' + esc(b.error) + '</td></tr>'; return; }
    const on = b.running === true;
    let stTxt = on ? '<span class="badge ok">运行中 working</span>' : '<span class="badge">已完成 finished</span>';
    if(on && b.stale) stTxt += ' <span class="badge err">陈旧</span>';
    h += '<tr><td><b>' + esc(b.station) + '</b></td><td>' + esc(b.proj) + '</td><td>' + stTxt + '</td>'
      + '<td class="mut">' + (on ? esc(b.t) + 's' : '—') + '</td><td>' + esc(b.bytes) + '</td><td><b>' + esc(b.bytes_s) + '</b></td>'
      + '<td' + (on && b.stale ? ' style="color:var(--err)"' : '') + '>' + esc(fmtAge(b.age_s)) + '</td>'
      + '<td class="mut">NA<div class="mut">无 max_output 目标</div></td><td class="mut">' + esc(b.beat_at) + '</td></tr>';
  });
  h += '</tbody></table></div></div></div>';
  h += '<div class="card"><div class="card-head"><h3>Agent 任务 · 已完成台账</h3><span class="mut">字节口径 · 只读</span></div><div class="card-body">';
  h += '<div class="card-pad mut" style="line-height:1.7">口径：产出列 = <b>agent 产出字节口径</b>（bytes / B/s），<b>不是 token</b> —— 与「引擎请求/token 统计」的引擎耗时口径 t/s 互不可比，不要并列平均。'
    + 'ETA 需目标量（max_output 只在 run 结束的 run.json 里）⇒ 运行中一律 NA。节拍阈值 ' + esc(d.beat_stale_s) + 's。'
    + (sm.stale ? ' <b style="color:var(--err)">' + esc(sm.stale) + ' 条节拍陈旧（疑似卡死）</b>' : '')
    + (sm.unreachable ? ' <b>' + esc(sm.unreachable) + ' 站不可达</b>' : '') + '</div>';
  const lf = d.ledger_freshness || {};
  h += '<div class="card-pad mut">已完成台账：最新一条 ' + esc(lf.label || '—') + '（距今 ' + esc(fmtAge(lf.age_s)) + '）'
    + (lf.age_s > 172800 ? ' <span class="badge err">已久未更新</span>' : '') + ' · 计 ' + runs.length + ' 条</div>';
  h += '<div class="table-wrap"><table aria-label="已完成的 Agent 任务"><thead><tr>'
    + '<th>时间</th><th>项目 proj</th><th>模型</th><th>敏感级 sens</th><th>退出码 exit</th><th>状态</th><th>耗时 run_s</th><th>产出字节<div class="mut">字节口径</div></th><th>B/s</th><th>槽位 slot</th><th>配置 profile</th>'
    + '</tr></thead><tbody>';
  if(!runs.length) h += '<tr><td colspan="11" class="empty">台账为空</td></tr>';
  runs.forEach(function(r){
    const dd = r.detail || {};
    const stt = dd.status || r.status;
    const cls = (stt === 'completed') ? 'ok' : ((stt === 'timeout') ? 'warn' : 'err');
    const slot = (dd.slot && dd.slot.gated) ? (esc(dd.slot.action) + '(' + esc(dd.slot.busy) + '/' + esc(dd.slot.total) + ')') : '—';
    let prof = '—';
    if(dd.profile){
      prof = esc(dd.profile.name) + ' ctx=' + esc(dd.profile.context) + ' max=' + esc(dd.profile.max_output)
        + (dd.accept === false ? ' <span class="badge err">accept=Fail</span>' : '');
    }
    h += '<tr><td>' + esc(r.label) + '</td><td>' + esc(r.proj) + '</td><td>' + esc(r.model) + '</td><td>' + esc(r.sens) + '</td><td>' + esc(r.code) + '</td>'
      + '<td><span class="badge ' + cls + '">' + esc(stt) + '</span></td>'
      + '<td>' + (dd.run_s != null ? esc(dd.run_s) : '—') + '</td><td>' + (dd.output_bytes != null ? esc(dd.output_bytes) : '—') + '</td>'
      + '<td>' + (dd.output_bps != null ? esc(dd.output_bps) : '—') + '</td><td class="mut">' + slot + '</td><td class="mut">' + prof + '</td></tr>';
  });
  h += '</tbody></table></div>';
  h += '<div class="mut" style="padding:8px 14px 12px">详情缺失（—）属正常：早于 O-25 的 run 未落 .agent-run.json；台账里的 run_s/queue_s 恒 0 ⇒ 耗时看 run 详情列。usage.total_tokens 实测恒 0（无头 run 不吐 usage）⇒ 不给 token 速率。'
    + '数据源：主控 agent-runs.log + &lt;projRoot&gt;/agent-out/&lt;ts&gt;/.agent-run.json + 站上 .progress；聚合时间 ' + esc(d.time || '') + '</div>';
  h += '</div></div>';
  return h;
}
function renderTasksView(){
  const el = $('#tasksBody'); if(!el) return;
  if(!S.data.inbox && !S.data.agent && !S.err.inbox && !S.err.agent){
    applyArea('tasksBody', skeletonCard(2)); return;
  }
  applyArea('tasksBody', renderInboxCard() + renderAgentCards());
}

/* ── 数据 key → 视图渲染分发 ── */
function renderKey(k){
  renderConn();
  if(k === 'status' || k === 'models' || k === 'metrics'){
    if(S.view === 'overview') renderOverview();
  }
  if(k === 'models' || k === 'metrics'){
    if(S.view === 'models') renderModelsView();
  }
  if(k === 'agentModels'){ if(S.view === 'agents') renderAgentsView(); }
  if(S.view === 'observe'){
    if(k === 'status' && S.pane === 'status') renderObservePane('status');
    if(k === 'planes' && S.pane === 'planes') renderObservePane('planes');
    if(k === 'ttl' && S.pane === 'ttl') renderObservePane('ttl');
    if(k === 'versions' && S.pane === 'versions') renderObservePane('versions');
    if(k === 'reqlog' && S.pane === 'reqlog') renderObservePane('reqlog');
  }
  if((k === 'inbox' || k === 'agent') && S.view === 'tasks') renderTasksView();
  updateTimes();
}
function renderView(view){
  if(view === 'overview') renderOverview();
  else if(view === 'models') renderModelsView();
  else if(view === 'agents') renderAgentsView();
  else if(view === 'observe') renderObservePane(S.pane);
  else if(view === 'tasks') renderTasksView();
  updateTimes();
}

/* ── 路由 / Tab 导航 / 观测子页签 ── */
function hashView(){
  const m = (location.hash || '').match(/^#\/(overview|models|agents|observe|tasks)$/);
  return m ? m[1] : null;
}
function syncTabs(){
  VIEWS.forEach(function(v){
    const on = v === S.view;
    $$('[role="tab"][data-view="' + v + '"]').forEach(function(btn){
      btn.setAttribute('aria-selected', on ? 'true' : 'false');
      btn.tabIndex = on ? 0 : -1;
    });
    const panel = document.getElementById('view-' + v);
    if(panel) panel.hidden = !on;
  });
}
function switchView(view, updateHash){
  if(VIEWS.indexOf(view) < 0) view = 'overview';
  S.view = view;
  if(updateHash !== false && location.hash !== '#/' + view){ try{ location.hash = '#/' + view; }catch(_){} }
  syncTabs();
  renderView(view);
  syncTimers();
  ensureVisibleKeys();
  try{ window.scrollTo(0, 0); }catch(_){}
}
function setPane(name){
  if(PANES.indexOf(name) < 0) name = 'status';
  S.pane = name;
  $$('#paneTabs .pane-tab').forEach(function(t){
    const on = t.dataset.pane === name;
    t.setAttribute('aria-selected', on ? 'true' : 'false'); t.tabIndex = on ? 0 : -1;
  });
  $$('#view-observe .pane').forEach(function(p){ p.classList.toggle('show', p.id === 'pane-' + name); });
  renderObservePane(name);
  syncTimers();
  if(S.view === 'observe') ensureVisibleKeys();
  updateTimes();
}
function bindArrowKeys(container, itemSel, attr){
  if(!container) return;
  container.addEventListener('keydown', function(e){
    const items = $$(itemSel, container); const cur = document.activeElement;
    const i = items.indexOf(cur); if(i < 0) return;
    let n = -1;
    if(e.key === 'ArrowRight' || e.key === 'ArrowDown') n = (i + 1) % items.length;
    else if(e.key === 'ArrowLeft' || e.key === 'ArrowUp') n = (i - 1 + items.length) % items.length;
    else if(e.key === 'Home') n = 0;
    else if(e.key === 'End') n = items.length - 1;
    if(n < 0) return;
    e.preventDefault(); items[n].focus();
    if(attr === 'view'){
      const v = items[n].dataset.view;
      if(location.hash === '#/' + v) switchView(v, false); else location.hash = '#/' + v;
    } else if(attr === 'pane'){ setPane(items[n].dataset.pane); }
  });
}
function saveFilter(){ try{ sessionStorage.setItem('cluster_web.ui.models', JSON.stringify(S.filter)); }catch(_){} }
function loadFilter(){
  try{
    const x = JSON.parse(sessionStorage.getItem('cluster_web.ui.models') || 'null');
    if(x && typeof x === 'object'){
      S.filter.q = String(x.q || '');
      S.filter.chip = ['all','loaded','container','pair','gguf','unmanaged','broken'].indexOf(x.chip) >= 0 ? x.chip : 'all';
      S.filter.station = ST.indexOf(x.station) >= 0 ? x.station : 'A';
    }
  }catch(_){}
}

/* ── 写操作（全部经页内确认弹窗 → 执行 → toast + 日志抽屉） ── */
function setOpBusy(v){
  S.opBusy = !!v;
  $$('[data-action="unload-all"],[data-action="push-creds"]').forEach(function(el){
    el.disabled = !!v; el.setAttribute('aria-busy', v ? 'true' : 'false');
  });
}
function fmtEstimate(r){
  const m = r.model || {}, mem = r.mem || {};
  if(r && (r.engine === 'crucible' || r.kind === 'crucible')){
    let t = '=== 事前预估: ' + (r.alias || '') + ' @ Crucible ' + r.station + ' 站 ===\n';
    t += '  引擎      : Crucible ' + (m.version || '?') + ' · ' + (m.quant || '—')
       + ' · ctx ' + (r.ctx != null ? r.ctx : '?') + ' / ' + (r.n_parallel || '?') + ' streams\n';
    t += '  固定预算  : 驻留 ≈' + r.need_gib + ' GiB + ' + r.pad_gib + ' GiB 垫 = '
       + (r.threshold_gib != null ? r.threshold_gib : '?') + ' GiB\n';
    if(mem.total) t += '  站上内存  : total ' + mem.total + ' / used ' + mem.used + ' / avail ' + mem.avail + ' GiB\n';
    t += '  结论      : 【' + r.verdict + '】\n';
    (r.notes || []).forEach(function(x){ t += '    · ' + x + '\n'; });
    (r.reasons || []).forEach(function(x){ t += '    ✗ ' + x + '\n'; });
    (r.advice || []).forEach(function(x){ t += '    → ' + x + '\n'; });
    return t;
  }
  let t = '=== 事前预估: ' + (r.alias || '') + ' @ ' + r.station + ' 站 ===\n';
  let kvh = m.head_count_kv;
  if(Array.isArray(kvh)) kvh = '逐层(全注意力 ' + r.n_attn_layer + '/' + m.block_count + ' 层)';
  t += '  模型      : ' + m.name + ' [' + m.arch + '] 层=' + m.block_count + ' kv_heads=' + kvh
     + ' head_dim=' + r.head_dim + ' 原生ctx=' + m.context_length + '\n';
  t += '  加载参数  : ctx=' + r.ctx + ' parallel=' + r.n_parallel + ' KV=(' + r.ctk + ',' + r.ctv + ')\n';
  t += '  权重      : ' + r.weights_gib + ' GiB\n';
  t += '  KV cache  : ' + r.kv_gib + ' GiB  (全注意力层 ' + r.n_attn_layer + ' 层)\n';
  if(r.ssm_gib) t += '  SSM state : ' + r.ssm_gib + ' GiB  (hybrid 架构, 近似, 与 ctx 无关)\n';
  t += '  运行开销  : ' + r.overhead_gib + ' GiB\n';
  t += '  ─────────────────────\n';
  t += '  合计需求  : ' + r.need_gib + ' GiB\n';
  if(mem.total) t += '  站上内存  : total ' + mem.total + ' / used ' + mem.used + ' / avail ' + mem.avail
                   + (mem.existing_rss ? ' / 已有引擎RSS ' + mem.existing_rss : '') + ' GiB\n';
  t += '  门禁判据  : (对齐 load-gate) avail_eff '
     + (r.avail_effective !== undefined ? r.avail_effective : '?') + ' ≥ need+' + r.pad_gib + '\n';
  t += '  结论      : 【' + r.verdict + '】\n';
  (r.notes || []).forEach(function(x){ t += '    · ' + x + '\n'; });
  (r.reasons || []).forEach(function(x){ t += '    ✗ ' + x + '\n'; });
  (r.advice || []).forEach(function(x){ t += '    → ' + x + '\n'; });
  return t;
}
async function doEstimate(st, alias){
  if(S.opBusy || !alias) return;
  setOpBusy(true); logShow('[' + st + '] 预估 ' + alias + ' 中…');
  try{
    const r = await api('POST', '/api/estimate', {station:st, alias:alias});
    if(!r || r.ok === false){
      const msg = '预估失败：' + (((r && r.reasons) || []).join('; ') || ((r && r.error) || '未知原因'));
      appendLog(msg); showToast('预估失败：' + st + ' ' + alias, 'err');
    } else {
      appendLog(fmtEstimate(r));
      showToast('预估完成：【' + (r.verdict || '?') + '】（' + st + ' ' + alias + '）', 'ok');
    }
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('预估失败: ' + e.message); showToast('预估失败：' + humanErr(e.message), 'err'); }
  }finally{ setOpBusy(false); }
}
async function promptLoad(st, alias){
  if(S.opBusy || !alias) return;
  setOpBusy(true);
  let est = null;
  try{ est = await api('POST', '/api/estimate', {station:st, alias:alias}); }
  catch(e){ if(e && e.message === 'unauthorized'){ setOpBusy(false); return; } }
  setOpBusy(false);
  let estHtml = '';
  if(est && est.ok){
    const avail = (est.avail_effective !== undefined ? est.avail_effective : ((est.mem || {}).avail));
    const verdict = est.verdict || '?';
    estHtml = '<p class="mut">预估：需求 ' + esc(est.need_gib) + ' GiB / 可用 ' + esc(avail !== undefined ? avail : '?') + ' GiB → 【' + esc(verdict) + '】</p>';
    if(verdict === 'NO_FIT'){
      estHtml += '<p><b>预估不通过</b>：' + esc(((est.reasons || []).join('; ') || '—')) + '</p>'
        + '<p class="mut">建议：' + esc(((est.advice || []).join('; ') || '—')) + '</p>';
    } else if((est.notes || []).length){
      estHtml += '<p class="mut">' + esc((est.notes || []).slice(0, 2).join('；')) + '</p>';
    }
  }
  openConfirm({
    title:'加载模型',
    bodyHtml:'<p>将在 <b>' + esc(st) + '</b> 站加载 <code>' + esc(alias) + '</code>。</p>'
      + '<p>引擎按模型专用配方自动判定（<b>halogen 容器</b> / <b>StrixFold 双机</b> / <b>llama.cpp RPC</b> / 单站 llama.cpp）。同站互斥规则仍然生效。</p>'
      + estHtml
      + '<p class="mut">确认后会先卸载该站当前引擎；大模型可能需 1-3 分钟。</p>',
    confirmLabel:'确认加载',
    onConfirm:function(){ doLoad(st, alias); }
  });
}
async function doLoad(st, alias){
  if(S.opBusy) return;
  setOpBusy(true); logShow('[' + st + '] 加载 ' + alias + ' 中…（大模型请耐心等待，完成后此处显示日志）');
  try{
    const res = await api('POST', '/api/load', {station:st, alias:alias});
    const rc = (res && res.rc !== undefined) ? res.rc : 1;
    appendLog(((res && res.log) || '').trim() + '\n[exit ' + rc + ']');
    if(rc === 0) showToast('已加载 ' + alias + '（' + st + '）', 'ok');
    else showToast('加载失败：' + st + ' ' + alias + '（exit ' + rc + '，详见日志）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('加载失败: ' + e.message); showToast('加载失败：' + humanErr(e.message), 'err'); }
  }finally{
    setOpBusy(false);
    setTimeout(function(){ refresh('models', true); refresh('metrics', true); refresh('status', true); }, 600);
  }
}
function promptUnload(st, alias){
  if(S.opBusy) return;
  openConfirm({
    title:'卸载 ' + st + ' 站引擎？',
    bodyHtml:'<p>将停止 <b>' + esc(st) + '</b> 站的' + esc(alias ? ('模型 ' + alias) : '当前推理引擎') + ' 与 RPC worker，正在进行的请求会中断。</p>',
    confirmLabel:'确认卸载', danger:true, focusCancel:true,
    onConfirm:function(){ doUnloadStation(st); }
  });
}
async function doUnloadStation(st){
  if(S.opBusy) return;
  setOpBusy(true); logShow('[' + st + '] 卸载中…');
  try{
    const res = await api('POST', '/api/unload', {station:st});
    const rc = (res && res.rc !== undefined) ? res.rc : 1;
    appendLog(((res && res.log) || '').trim() + '\n[exit ' + rc + ']');
    if(rc === 0) showToast('已卸载 ' + st + ' 站引擎', 'ok');
    else showToast('卸载失败：' + st + ' 站（exit ' + rc + '，详见日志）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('卸载失败: ' + e.message); showToast('卸载失败：' + humanErr(e.message), 'err'); }
  }finally{
    setOpBusy(false);
    setTimeout(function(){ refresh('models', true); refresh('metrics', true); refresh('status', true); }, 600);
  }
}
function promptUnloadAll(){
  if(S.opBusy) return;
  openConfirm({
    title:'卸载三站全部模型？',
    bodyHtml:'<p>将停止 A/B/C 上所有推理引擎与 RPC worker，正在进行的请求会中断。</p>',
    confirmLabel:'三站全部卸载', danger:true, focusCancel:true,
    onConfirm:function(){ doUnloadAll(); }
  });
}
async function doUnloadAll(){
  if(S.opBusy) return;
  setOpBusy(true); logShow('[ALL] 三站卸载中…');
  try{
    const res = await api('POST', '/api/unload', {});
    const rc = (res && res.rc !== undefined) ? res.rc : 1;
    appendLog(((res && res.log) || '').trim() + '\n[exit ' + rc + ']');
    if(rc === 0) showToast('已卸载三站全部模型', 'ok');
    else showToast('三站卸载失败（exit ' + rc + '，详见日志）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('三站卸载失败: ' + e.message); showToast('三站卸载失败：' + humanErr(e.message), 'err'); }
  }finally{
    setOpBusy(false);
    setTimeout(function(){ refresh('models', true); refresh('metrics', true); refresh('status', true); }, 600);
  }
}
function promptPush(){
  if(S.opBusy) return;
  openConfirm({
    title:'凭据重下发',
    bodyHtml:'<p>用主控 <code>secrets/stations/</code> 正本覆盖三站 <code>~/.config/rpc/</code> 离线凭据。</p>'
      + '<p class="mut">站内产物型凭据默认跳过覆盖；站内 agent 需重启生效。</p>',
    confirmLabel:'确认重下发',
    onConfirm:function(){ doPush(); }
  });
}
async function doPush(){
  if(S.opBusy) return;
  setOpBusy(true); logShow('[ALL] 凭据重下发中…');
  try{
    const res = await api('POST', '/api/secrets-push', {});
    const rc = (res && res.rc !== undefined) ? res.rc : 1;
    appendLog(((res && res.log) || '').trim() + '\n[exit ' + rc + ']\n凭据已重下发，站内 agent 需重启生效');
    if(rc === 0) showToast('凭据重下发完成（站内 agent 需重启生效）', 'ok');
    else showToast('凭据重下发失败（exit ' + rc + '，详见日志）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('凭据重下发失败: ' + e.message); showToast('凭据重下发失败：' + humanErr(e.message), 'err'); }
  }finally{
    setOpBusy(false);
    setTimeout(function(){ refresh('planes', true); }, 800);
  }
}
function promptModelsLink(st){
  if(S.opBusy) return;
  openConfirm({
    title:'补链未纳管模型',
    bodyHtml:'<p>在 <b>' + esc(st) + '</b> 站为所有未纳管模型创建软链：<code>/data/models/gguf</code> 指向 <code>~/.lmstudio/models</code>（不复制权重）。</p>',
    confirmLabel:'一键补链',
    onConfirm:function(){ doModelsLink(st); }
  });
}
async function doModelsLink(st){
  if(S.opBusy) return;
  setOpBusy(true); logShow('[' + st + '] 补链未纳管模型 中…');
  try{
    const res = await api('POST', '/api/models-link', {station:st});
    appendLog(((res && res.log) || '').trim());
    if(res && res.ok) showToast('已补链：' + st + ' 站 ' + (res.count != null ? res.count : 0) + ' 个', 'ok');
    else showToast('补链失败：' + st + ' 站（详见日志）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('补链失败: ' + e.message); showToast('补链失败：' + humanErr(e.message), 'err'); }
  }finally{
    setOpBusy(false);
    setTimeout(function(){ refresh('models', true); }, 800);
  }
}
function promptSwitchAgent(st){
  if(S.opBusy) return;
  const sel = document.getElementById('agentSel' + st); if(!sel) return;
  const model = sel.value; if(!model) return;
  const stObj = ((S.data.agentModels || {}).stations || {})[st] || {};
  const o = (stObj.options || []).find(function(x){ return x.id === model; }) || {};
  openConfirm({
    title:'切换 opencode 默认模型',
    bodyHtml:'<p>切换 <b>' + esc(st) + '</b> 站 opencode 默认模型为 <code>' + esc(model) + '</code>？</p>'
      + '<p>将写 <code>~/.config/opencode/opencode.jsonc</code> 顶层 <code>"model"</code>，并同步 <code>inventory/agent-runtime.yaml</code> 逐站 sha256 基线。</p>'
      + '<p>已开会话需重启生效；不影响正在运行的推理引擎。</p>'
      + (o.hint ? '<p class="mut">目标：' + esc(o.hint) + '</p>' : ''),
    confirmLabel:'确认切换',
    onConfirm:function(){ doSwitchAgentModel(st); }
  });
}
async function doSwitchAgentModel(st){
  if(S.opBusy) return;
  const sel = document.getElementById('agentSel' + st); if(!sel) return;
  const model = sel.value; if(!model) return;
  setOpBusy(true); logShow('[' + st + '] 切换 opencode 默认模型 → ' + model + ' 中…');
  try{
    const r = await api('POST', '/api/agent-model', {station:st, model:model});
    const ok = !!(r && r.ok);
    appendLog(((r && r.log) || '') + (ok ? '' : ('\n失败: ' + ((r && r.error) || '未知'))));
    if(ok){
      S.dropField['agentSel' + st] = true;
      const selNow = document.getElementById('agentSel' + st);
      if(selNow){ selNow.dataset.orig = model; syncDirty(selNow); }
      delete S.renderedSig['agentModels'];
    }
    if(ok) showToast('已切换：' + st + ' 站 opencode → ' + model, 'ok');
    else showToast('切换失败：' + ((r && r.error) || '未知') + '（配置未改）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('切换失败: ' + e.message); showToast('切换失败：' + humanErr(e.message) + '（配置未改）', 'err'); }
  }finally{
    setOpBusy(false);
    setTimeout(function(){ refresh('agentModels', true); }, 600);
  }
}
function promptSwitchClaude(st){
  if(S.opBusy) return;
  const sel = document.getElementById('claudeSel' + st); if(!sel) return;
  const pid = sel.value; if(!pid) return;
  const stObj = ((S.data.agentModels || {}).stations || {})[st] || {};
  const prof = (stObj.claude_profiles || []).find(function(x){ return x.id === pid; }) || {};
  openConfirm({
    title:'切换 Claude Code 默认入口',
    bodyHtml:'<p>切换 <b>' + esc(st) + '</b> 站 Claude Code 默认入口为 <code>' + esc(prof.label || pid) + '</code>？</p>'
      + '<p>将写 <code>~/.claude/settings.json</code> 的 env 三项（<code>ANTHROPIC_BASE_URL</code> / <code>CLAUDE_CODE_MAX_CONTEXT_TOKENS</code> / <code>CLAUDE_CODE_MAX_OUTPUT_TOKENS</code>）并同步逐站 sha 基线；不改 <code>permissions</code> / <code>apiKeyHelper</code>；已开会话需重启。</p>'
      + (prof.hint ? '<p class="mut">目标：' + esc(prof.hint) + '</p>' : ''),
    confirmLabel:'确认切换',
    onConfirm:function(){ doSwitchClaudeProfile(st); }
  });
}
async function doSwitchClaudeProfile(st){
  if(S.opBusy) return;
  const sel = document.getElementById('claudeSel' + st); if(!sel) return;
  const profile = sel.value; if(!profile) return;
  const stObj = ((S.data.agentModels || {}).stations || {})[st] || {};
  const prof = (stObj.claude_profiles || []).find(function(x){ return x.id === profile; }) || {};
  setOpBusy(true); logShow('[' + st + '] 切换 Claude Code 默认入口 → ' + (prof.label || profile) + ' 中…');
  try{
    const r = await api('POST', '/api/claude-profile', {station:st, profile:profile});
    const ok = !!(r && r.ok);
    appendLog(((r && r.log) || '') + (ok ? '' : ('\n失败: ' + ((r && r.error) || '未知'))));
    if(ok){
      S.dropField['claudeSel' + st] = true;
      const selNow = document.getElementById('claudeSel' + st);
      if(selNow){ selNow.dataset.orig = profile; syncDirty(selNow); }
      delete S.renderedSig['agentModels'];
    }
    if(ok) showToast('已切换：' + st + ' 站 Claude Code → ' + (prof.label || profile), 'ok');
    else showToast('切换失败：' + ((r && r.error) || '未知') + '（配置未改）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('切换失败: ' + e.message); showToast('切换失败：' + humanErr(e.message) + '（配置未改）', 'err'); }
  }finally{
    setOpBusy(false);
    setTimeout(function(){ refresh('agentModels', true); }, 600);
  }
}
function promptTtlEnable(st){
  if(S.opBusy) return;
  const t = ((S.data.ttl || {}).stations || {})[st] || {};
  const defMin = t.ttl_s ? Math.round(t.ttl_s / 60) : 30;
  openConfirm({
    title:'开启空闲 TTL 自动卸载',
    bodyHtml:'<p>开启 <b>' + esc(st) + '</b> 站空闲 TTL 自动卸载（阈值 <b id="ttlMinEcho">' + esc(defMin) + '</b> 分钟）。</p>'
      + '<p><label for="ttlMinInput">空闲阈值（分钟）</label> <input id="ttlMinInput" type="number" min="1" step="1" value="' + esc(defMin) + '" aria-label="空闲阈值（分钟）">（可修改）</p>'
      + '<p class="mut">引擎空闲 ≥ 阈值即执行 <code>infer-unload</code>（会一并停掉 RPC worker）。TTL 只释放已加载资源，从不加载模型。</p>',
    confirmLabel:'确认开启',
    collect:function(){
      const inp = document.getElementById('ttlMinInput');
      const v = inp ? parseInt(inp.value, 10) : NaN;
      if(!(v > 0)){ showToast('请输入有效的空闲阈值（分钟）', 'err'); if(inp) inp.focus(); return false; }
      return {ttlSec: v * 60};
    },
    onConfirm:function(data){ doTtl('enable', st, data ? data.ttlSec : defMin * 60); }
  });
}
function promptTtlDisable(st){
  if(S.opBusy) return;
  const t = ((S.data.ttl || {}).stations || {})[st] || {};
  const min = t.ttl_s != null ? Math.round(t.ttl_s / 60) : '?';
  openConfirm({
    title:'关闭空闲 TTL 自动卸载',
    bodyHtml:'<p>关闭 <b>' + esc(st) + '</b> 站空闲 TTL 自动卸载（阈值 ' + esc(min) + ' 分钟）？</p>'
      + '<p class="mut">已加载的模型不会被卸载。</p>',
    confirmLabel:'确认关闭', danger:true, focusCancel:true,
    onConfirm:function(){ doTtl('disable', st, null); }
  });
}
async function doTtl(action, st, ttlSec){
  if(S.opBusy) return;
  setOpBusy(true); logShow('[' + st + '] 空闲 TTL ' + (action === 'enable' ? ('开启 ttl=' + ttlSec + 's') : '关闭') + ' 中…');
  try{
    const body = {action:action, station:st};
    if(action === 'enable') body.ttl = ttlSec;
    const res = await api('POST', '/api/ttl-toggle', body);
    const rc = (res && res.rc !== undefined) ? res.rc : 1;
    appendLog(((res && res.log) || '').trim() + '\n[exit ' + rc + ']');
    if(rc === 0) showToast(st + ' 站空闲 TTL 已' + (action === 'enable' ? '开启' : '关闭'), 'ok');
    else showToast('TTL 操作失败：' + st + ' 站（exit ' + rc + '，详见日志）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('TTL 失败: ' + e.message); showToast('TTL 操作失败：' + humanErr(e.message), 'err'); }
  }finally{
    setOpBusy(false);
    setTimeout(function(){ refresh('ttl', true); refresh('status', true); }, 800);
  }
}
async function doReqlogSample(){
  if(S.opBusy) return;
  setOpBusy(true); logShow('三站采样中…');
  const btn = document.querySelector('[data-action="sample-reqlog"]');
  if(btn){ btn.disabled = true; btn.setAttribute('aria-busy', 'true'); btn.textContent = '采样中…'; }
  try{
    const res = await api('POST', '/api/reqlog-sample', {});
    appendLog(((res && res.log) || '').trim());
    if(res && res.ok) showToast('采样完成', 'ok'); else showToast('采样失败（详见日志）', 'err');
  }catch(e){
    if(e && e.message !== 'unauthorized'){ appendLog('采样失败: ' + e.message); showToast('采样失败：' + humanErr(e.message), 'err'); }
  }finally{
    setOpBusy(false);
    const b2 = document.querySelector('[data-action="sample-reqlog"]');
    if(b2){ b2.disabled = false; b2.setAttribute('aria-busy', 'false'); b2.textContent = '采样一次（三站）'; }
    refresh('reqlog', true);
  }
}

/* ── 事件绑定（事件委托；所有动态行只在 data-* 放已转义值） ── */
document.addEventListener('click', function(e){
  const more = $('#moreMenu');
  if(more && more.classList.contains('open') && !e.target.closest('.more-wrap')){
    more.classList.remove('open');
    const mb = $('#moreBtn'); if(mb) mb.setAttribute('aria-expanded', 'false');
  }
  const el = e.target.closest('[data-action]'); if(!el) return;
  const act = el.dataset.action; const st = el.dataset.station || '';
  if(el.closest('.more-menu')){
    const m = $('#moreMenu');
    if(m){ m.classList.remove('open'); const mb = $('#moreBtn'); if(mb) mb.setAttribute('aria-expanded', 'false'); }
  }
  if(act === 'dlg-cancel'){ closeConfirm(); return; }
  if(act === 'dlg-confirm'){
    const p = S.pending; if(!p){ closeConfirm(); return; }
    let data = null;
    if(typeof p.collect === 'function'){ data = p.collect(); if(data === false) return; }
    closeConfirm();
    if(typeof p.onConfirm === 'function') p.onConfirm(data);
    return;
  }
  if(act === 'refresh'){ manualRefresh(); return; }
  if(act === 'toggle-auto'){ toggleAuto(); return; }
  if(act === 'retry'){ const k = el.dataset.key; if(k) refresh(k, true); return; }
  if(act === 'goto'){
    const v = el.dataset.view || 'overview';
    if(el.dataset.station){ S.filter.station = el.dataset.station; saveFilter(); }
    if(location.hash === '#/' + v) switchView(v, false); else location.hash = '#/' + v;
    return;
  }
  if(act === 'open-log'){ openLog(); return; }
  if(act === 'close-log'){ closeLog(); return; }
  if(act === 'copy-log'){
    const txt = S.logs.join('\n');
    if(!txt){ showToast('暂无日志可复制', 'warn'); return; }
    copyText(txt).then(function(){ showToast('日志已复制', 'ok'); }, function(){ showToast('复制失败', 'err'); });
    return;
  }
  if(act === 'download-log'){ downloadLog(); return; }
  if(act === 'toggle-more'){
    e.stopPropagation();
    const m = $('#moreMenu'); if(!m) return;
    const open = !m.classList.contains('open');
    m.classList.toggle('open', open); el.setAttribute('aria-expanded', String(open));
    return;
  }
  if(act === 'open-appearance'){ openAppearance(); return; }
  if(act === 'appearance-done'){ const d = $('#appearanceDlg'); if(d && d.open) d.close(); return; }
  if(act === 'appearance-reset'){
    S.appearance = {theme:'tufte', mode:'system', font:'default'};
    applyAppearance(); saveAppearance(); renderAppearance();
    showToast('已恢复默认外观（Tufte / 跟随系统 / 默认字体）', 'ok');
    appendLog('外观重置为默认');
    return;
  }
  if(act === 'set-mode'){ S.appearance.mode = el.dataset.mode; applyAppearance(); saveAppearance(); renderAppearance(); return; }
  if(act === 'set-theme'){ S.appearance.theme = el.dataset.theme; applyAppearance(); saveAppearance(); renderAppearance(); return; }
  if(act === 'login'){ saveToken(); return; }
  if(act === 'chip'){ S.filter.chip = el.dataset.chip; renderModelsView(); saveFilter(); return; }
  if(act === 'station'){ S.filter.station = st; renderModelsView(); saveFilter(); return; }
  if(act === 'reset-filter'){
    S.filter = {q:'', chip:'all', station:'A'};
    const inp = $('#modelSearch'); if(inp) inp.value = '';
    renderModelsView(); saveFilter(); showToast('已重置筛选', 'ok');
    return;
  }
  if(act === 'estimate-model'){ doEstimate(st, el.dataset.alias || ''); return; }
  if(act === 'load-model'){ promptLoad(st, el.dataset.alias || ''); return; }
  if(act === 'unload-station'){ promptUnload(st, el.dataset.alias || ''); return; }
  if(act === 'unload-all'){ promptUnloadAll(); return; }
  if(act === 'push-creds'){ promptPush(); return; }
  if(act === 'models-link'){ promptModelsLink(st); return; }
  if(act === 'switch-agent'){ promptSwitchAgent(st); return; }
  if(act === 'switch-claude'){ promptSwitchClaude(st); return; }
  if(act === 'refresh-versions'){ refresh('versions', true); return; }
  if(act === 'sample-reqlog'){ doReqlogSample(); return; }
  if(act === 'ttl-enable'){ promptTtlEnable(st); return; }
  if(act === 'ttl-disable'){ promptTtlDisable(st); return; }
});
document.addEventListener('input', function(e){
  const t = e.target; if(!t) return;
  if(t.id === 'modelSearch'){ S.filter.q = t.value; renderModelsView(); saveFilter(); }
  else if(t.id === 'ttlMinInput'){ const echo = document.getElementById('ttlMinEcho'); if(echo) echo.textContent = t.value || '?'; }
});
document.addEventListener('change', function(e){
  const t = e.target; if(!t) return;
  if(t.id === 'fontSel'){ S.appearance.font = t.value; applyAppearance(); saveAppearance(); }
  else if(/^(agentSel|claudeSel)[ABC]$/.test(t.id || '')){ syncDirty(t); }
});
document.addEventListener('focusout', function(){
  setTimeout(function(){ if(Object.keys(S.pendingArea || {}).length) flushStale(); }, 180);
});
document.addEventListener('keydown', function(e){
  if(e.key === 'Escape' && S.logOpen && !anyDialogOpen()){ closeLog(); return; }
  if(e.key === 'Enter' && e.target && e.target.id === 'tokInput'){ saveToken(); }
});
const confirmDlgEl = $('#confirmDlg');
if(confirmDlgEl){
  confirmDlgEl.addEventListener('close', function(){
    S.pending = null;
    if(dlgLastFocus && document.contains(dlgLastFocus)){ try{ dlgLastFocus.focus(); }catch(_){} }
    dlgLastFocus = null;
    setTimeout(function(){ if(Object.keys(S.pendingArea || {}).length) flushStale(); }, 150);
  });
}
const appearanceDlgEl = $('#appearanceDlg');
if(appearanceDlgEl){
  appearanceDlgEl.addEventListener('close', function(){
    setTimeout(function(){ if(Object.keys(S.pendingArea || {}).length) flushStale(); }, 150);
  });
}
const tabbarEl = $('#tabbar');
if(tabbarEl) tabbarEl.addEventListener('click', function(e){
  const b = e.target.closest('[data-view]'); if(b) location.hash = '#/' + b.dataset.view;
});
const bottomNavEl = $('#bottomNav');
if(bottomNavEl) bottomNavEl.addEventListener('click', function(e){
  const b = e.target.closest('[data-view]'); if(b) location.hash = '#/' + b.dataset.view;
});
const paneTabsEl = $('#paneTabs');
if(paneTabsEl) paneTabsEl.addEventListener('click', function(e){
  const b = e.target.closest('[data-pane]'); if(b) setPane(b.dataset.pane);
});
bindArrowKeys(tabbarEl, '[role="tab"][data-view]', 'view');
bindArrowKeys(bottomNavEl, '[role="tab"][data-view]', 'view');
bindArrowKeys(paneTabsEl, '.pane-tab', 'pane');
window.addEventListener('hashchange', function(){
  const v = hashView();
  if(!v){
    if(location.hash && location.hash !== '#/overview'){ try{ history.replaceState(null, '', '#/overview'); }catch(_){} }
    if(S.view !== 'overview') switchView('overview', false);
    return;
  }
  if(v !== S.view) switchView(v, false);
});
document.addEventListener('visibilitychange', function(){
  if(document.hidden){ clearAllTimers(); return; }
  syncTimers();
  if(!S.auto) return;
  const keys = activeKeys().slice();
  if(S.view === 'observe' && (S.pane === 'versions' || S.pane === 'reqlog')) keys.push(S.pane);
  Array.from(new Set(keys)).forEach(function(k){
    if(!S.at[k] || (Date.now() - S.at[k] > 2000)) refresh(k);
  });
});
window.addEventListener('pageshow', function(ev){
  if(ev && ev.persisted){ clearAllTimers(); syncTimers(); if(S.auto) ensureVisibleKeys(); }
});
let lastMobile = window.matchMedia('(max-width:767px)').matches;
window.addEventListener('resize', function(){
  syncStationVisibility();
  const m = window.matchMedia('(max-width:767px)').matches;
  if(m !== lastMobile){ lastMobile = m; if(S.view === 'agents') renderAgentsView(); }
});
try{
  const mq = window.matchMedia('(prefers-color-scheme: dark)');
  const onScheme = function(){
    if(S.appearance.mode === 'system'){
      applyAppearance();
      const d = $('#appearanceDlg'); if(d && d.open) renderAppearance();
    }
  };
  if(mq.addEventListener) mq.addEventListener('change', onScheme);
  else if(mq.addListener) mq.addListener(onScheme);
}catch(_){}

/* ── 初始化 ── */
S.appearance = loadAppearance();
applyAppearance();
const tokBox = $('#tokInput'); if(tokBox) tokBox.value = token;
loadFilter();
const searchInput = $('#modelSearch'); if(searchInput) searchInput.value = S.filter.q;
renderConn();
renderModelChips();
let initView = hashView();
if(!initView){
  if(location.hash && location.hash !== '#/overview'){ try{ history.replaceState(null, '', '#/overview'); }catch(_){} }
  initView = 'overview';
} else if(!location.hash){
  try{ history.replaceState(null, '', '#/overview'); }catch(_){}
}
switchView(initView, false);
</script></body></html>
"""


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
    token_path = None
    if not explicit:
        # 2026-12-23: 自动 token 改为**重启复用**（原实现每次启动都重新生成并覆盖文件，
        # 浏览器 localStorage 里的旧 token 立刻 401，表现为"经常登录错误"）。
        # 首次生成写 0600 文件；删除该文件或显式 --token 可轮换。
        token_path = Path.home() / ".local" / "share" / "rpc" / "web-token"
        try:
            old = token_path.read_text(encoding="utf-8").strip() if token_path.is_file() else ""
        except OSError:
            old = ""
        token = old or secrets.token_urlsafe(9)
    Handler._token = token
    Handler._host = host
    Handler._page = _build_page()

    # token 落点 (P1 #10): 显式 --token 不落盘；自动生成/复用写 0600 文件，日志只打路径+掩码。
    token_file = None
    if not explicit:
        p = token_path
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