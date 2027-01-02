#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""cluster_ssh — SSH 层 + 探测层（`cluster.py` 的拆分模块，阶段 1b）。

为什么存在：`cluster.py` 是单文件 5000+ 行；本模块收拢"跨站怎么连、连上怎么探"这一层。
拆分方案见 docs/2026-09-23_cluster.py模块化重构_调研与方案.md。

边界（改之前先读）：
  · **本模块是唯一的建连入口** —— 任何地方要发 ssh，走 `ssh_run` / `ssh_stream`，
    不要在别处再 `paramiko.SSHClient()`（超时/策略会与 `_connect` 漂，2026-09-22 已统一三个超时）。
  · 只做**传输 + 单站探测**；集群级聚合（collect_*）与命令实现仍在 `cluster.py`。
  · `cluster.py` 显式重导出 `ssh_run` / `ssh_stream` / `_connect` / `probe_station`，
    使外部调用点（含 `cluster_web.py`）保持不变。
"""
import os
import re
import sys
import time
import json
import socket

import paramiko

from cluster_const import STATIONS, STATION_PORT, SSH_TIMEOUT, STRIXFOLD_MODELS, CRUCIBLE_MODELS

# ── SSH 层 ─────────────────────────────────────────────
# 主机名解析缓存 —— 性能关键 (2026-09-14 实测):
#   mDNS 解析 *.local 单次约 14s (A 14.07s / B 14.10s), 而 IP 直连 ssh 仅 0.2s。
#   原先每次 ssh_run 都用主机名重连 ⇒ 每次连接白付 ~14s。9 次串行即 130s
#   (这正是 /api/status 129.6s 的根因, 见 CHECKLIST F19)。
#   C 站一直用 IP 故从未受影响。
#   此处缓存解析结果, 使"解析一次、全程复用"; 长驻的 web 服务受益最大 (热后近 0 成本)。
#   ⚠ 2026-09-16 (ADR-0006) 更新: A/B 的 host 已直接改成 LAN IPv4 ⇒ 本缓存对三站都成了直通
#     (IP 不经解析), "每进程付一次 ~14s" 的成本已彻底消失; 更早的根治理由见 ADR-0006。
_HOST_CACHE = {}


def resolve_host(st: str) -> str:
    """解析站点主机名 -> IP (结果进程内缓存)。解析失败时回退原名, 不阻断。"""
    name = STATIONS[st]["host"]
    if name not in _HOST_CACHE:
        try:
            _HOST_CACHE[name] = socket.gethostbyname(name)
        except OSError:
            _HOST_CACHE[name] = name
    return _HOST_CACHE[name]


def _connect(st: str, timeout: int = SSH_TIMEOUT) -> paramiko.SSHClient:
    """建连的**唯一入口** —— 三个调用点都走它, 别在别处再 `paramiko.SSHClient()`(配置会漂)。

    三个超时都必须显式给 (2026-09-22 统一) —— 这是 OpenSSH 侧
    `-o BatchMode=yes -o ConnectTimeout=N` 的 **paramiko 对应物**:
      · `timeout`        = TCP 建连超时
      · `banner_timeout` = 等 SSH banner
      · `auth_timeout`   = 等认证完成 —— **paramiko 默认 30s** (实测 paramiko 5.0.0 源码:
        `self.banner_timeout = 15` / `self.auth_timeout = 30`), 与 `banner_timeout` **不同源**;
        不显式给 ⇒ "认证阶段卡住"要等 30s 而不是我们的 `SSH_TIMEOUT`, 与 ConnectTimeout 的意图相悖。
    注意差异: paramiko **不会**像 OpenSSH 那样弹口令阻塞等 stdin(它无 BatchMode 选项, 也**没有**
    "挂死"这一形态, 认证失败是抛异常) ⇒ 这一侧要补的只是"把卡住的上界压到 SSH_TIMEOUT"。

    ★ 2026-10-21 安全评审 HIGH-1 修复：原实现是 `AutoAddPolicy()` 且**从不**加载 known_hosts
      ⇒ 每一跳都无条件信任对端（同 LAN 内 ARP 欺骗/冒充站 IP 即中招），而主控 `~/.ssh/known_hosts`
      里三站的指纹**本来就是齐的**，等于"有账本却从不翻"。
      现改为 `load_system_host_keys()` + `RejectPolicy()`：未知主机**直接拒绝**，不再静默写入。
      首次入网（换站/换 IP）时按错误提示做一次 enroll，**不新增并列脚本**（ADR-0004 D2）:
          ssh-keyscan -t ed25519 <host> >> ~/.ssh/known_hosts
      ⚠ 可用 `RPC_KNOWN_HOSTS` 指定额外的 known_hosts（仓库外文件，便于隔离试验）。
    """
    cli = paramiko.SSHClient()
    try:
        cli.load_system_host_keys()
    except OSError:
        pass                      # 无 known_hosts 时不让它崩；下一步 RejectPolicy 会给出明确错误
    extra = os.environ.get("RPC_KNOWN_HOSTS")
    if extra and os.path.isfile(extra):
        cli.load_host_keys(extra)
    cli.set_missing_host_key_policy(paramiko.RejectPolicy())
    try:
        cli.connect(resolve_host(st), username=STATIONS[st]["user"],
                    timeout=timeout, banner_timeout=timeout, auth_timeout=timeout)
    except paramiko.SSHException as e:
        cli.close()
        raise paramiko.SSHException(
            f"{e} —— 主键校验失败或主机未登记；确认对端指纹后执行: "
            f"ssh-keyscan -t ed25519 {resolve_host(st)} >> ~/.ssh/known_hosts"
        ) from e
    return cli


def ssh_run(st: str, cmd: str, timeout: int = SSH_TIMEOUT, strict: bool = False) -> tuple:
    """返回 (ok, output)。

    ⚠ ok 的语义 (**容易误用, 2026-09-15 实测踩到**):
      默认 ok=True 只表示"连接与执行没出异常", **不代表远端退出码为 0**。
      这是刻意的 —— 很多探测用 grep/find, 它们"没匹配到"就返回非 0, 若一律判失败会把
      正常结果当错误。需要"退出码为 0 才算 ok"时显式传 `strict=True`。
      (调用方关心退出码却不用 strict 时, 会把失败当成功 —— 我写验证脚本时正是这么错的。)
    """
    try:
        cli = _connect(st, timeout)
        _, out, err = cli.exec_command(cmd, timeout=timeout + 30)
        text = out.read().decode("utf-8", "replace")
        etext = err.read().decode("utf-8", "replace")
        rc = out.channel.recv_exit_status()
        cli.close()
        body = text if text.strip() else etext
        if strict and rc != 0:
            return False, f"(rc={rc}) {body}"
        return True, body
    except Exception as e:
        return False, f"{type(e).__name__}: {e}"


def ssh_stream(st: str, cmd: str) -> int:
    """实时流式回传长命令 (infer-load 需 40s~3min)。返回远端 exit code。"""
    cli = _connect(st)
    _, out, err = cli.exec_command(cmd, timeout=600)
    chan = out.channel
    while True:
        while chan.recv_ready():
            sys.stdout.write(chan.recv(4096).decode("utf-8", "replace"))
            sys.stdout.flush()
        if chan.exit_status_ready() and not chan.recv_ready():
            break
        time.sleep(0.2)
    rc = chan.recv_exit_status()
    cli.close()
    return rc


# ── 探测层 ─────────────────────────────────────────────
def probe_station(st: str, with_list: bool = True) -> dict:
    """单站探测: llama health + 当前加载实例。端口按 st 取 STATION_PORT。

    with_list=False 跳过 infer-list —— 该脚本自身耗时约 10.3s (三站一致, 与 ssh/mDNS 无关,
    2026-09-14 实测), 而 web 面板并不渲染该字段, 故 web 路径应传 False。
    """
    result = {"station": st, "reachable": False, "llama": "?", "loaded": "?", "list": ""}
    port = STATION_PORT.get(st, 8080)
    # 引擎探测 (2026-09-15 修复): 旧实现只 curl /health + systemd llama-server@*, 而
    # A 站等是 unsloth studio / LM Studio 进程 —— 它们**不响应 /health**(404) 且**非 systemd
    # 单元**, 于是"引擎已加载成功"被误判成"加载失败/未加载"。改为: 监听端口 + 从进程
    # 命令行提取真实模型名 (兼容 `--model path` / `-m path`), 对三套引擎统一。
    # ★ 2026-12-16 (ADR-0018): 追加 StrixFold 双机 pair 探测（rank0 站 18080 /health 带
    #   model=dsv41；两站进程 comm 分别 tensorfold-nati / tf-dsv41-lanes）。仅在命中
    #   dsv41 或进程时覆盖 loaded，不影响既有 8080 引擎识别。
    ok, out = ssh_run(st, (
        f"ss -ltn 2>/dev/null | grep -c ':{port}'; "
        "printf '|MODEL|'; "
        "ps -eo args 2>/dev/null | grep -E 'studio run|llama-server|lmstudio|lms ' "
        "| grep -v grep | grep -oE '(--model[ =][^ ]+| -m [^ ]+)' | head -1; "
        # ★ 2026-10-22: 容器化引擎 (halogen) 的进程 cmdline 没有 --model (用 --checkpoint),
        #   旧探测只能回 "(未加载)"。引擎自己的 /health 带 model 字段 ⇒ 作为第二真值源。
        f"printf '|HEALTH|'; curl -s -m5 http://127.0.0.1:{port}/health 2>/dev/null; "
        "printf '|STRIX|'; curl -s -m5 http://127.0.0.1:18080/health 2>/dev/null; "
        "printf '|SXPS|'; ps -eo comm= 2>/dev/null | grep -x -e tensorfold-nati -e tf-dsv41-lanes | sort -u; "
        # 2026-12-23: Crucible 按需引擎（Mistral 5 Nano 等）探测 :8790 /health + 进程 comm/cmdline
        "printf '|CRUX|'; curl -s -m5 http://127.0.0.1:8790/health 2>/dev/null; "
        "printf '|CRP|'; ps -eo comm= 2>/dev/null | grep -x crucible | head -1; "
        "printf '|CRCMD|'; ps -eo args 2>/dev/null | grep '[c]rucible serve' | head -1"))

    if not ok:
        result["llama"] = "UNREACHABLE"
        return result
    result["reachable"] = True
    listen_part, _, rest = out.partition("|MODEL|")
    mod_part, _, hp = rest.partition("|HEALTH|")
    health_part, _, hx = hp.partition("|STRIX|")
    strix_health, _, sxps_part = hx.partition("|SXPS|")
    sxps_part, _, crx = sxps_part.partition("|CRUX|")
    crux_health, _, crp_part = crx.partition("|CRP|")
    crp_part, _, crcmd_part = crp_part.partition("|CRCMD|")
    listening = (listen_part.strip().splitlines()[-1] if listen_part.strip() else "0").strip()
    mod = (mod_part or "").strip()
    # READY 判定 (2026-09-15 修): 不能只看 STATION_PORT(8080) —— 部分模型的 conf 用
    # 别的端口 (如 qwen3.8-27b-mtp 用 18080), 只看 8080 会把"已加载"误报成 STOPPED。
    # 判据放宽为: 目标端口有监听 **或** 进程命令行能抓到加载的模型名。
    listening_ok = listening.isdigit() and int(listening) > 0
    result["llama"] = "READY" if (listening_ok or mod) else "STOPPED"
    if mod:
        p = mod.replace("--model", "").strip()
        if p.startswith(("=", " ")):
            p = p[1:]
        p = p.replace("-m", "").strip()
        name = os.path.basename(p.rstrip("/"))
        name = re.sub(r"\.gguf$", "", name, flags=re.I)
        name = re.sub(r"-\d{5}-of-\d{5}$", "", name)  # 分片号剥离
        result["loaded"] = name or "(未加载)"
    else:
        # 第二真值源: 引擎 /health 的 model 字段 (halogen / studio 等不带 --model 的形态)。
        m = re.search(r'"model"\s*:\s*"([^"]+)"', health_part or "")
        result["loaded"] = m.group(1) if m else "(未加载)"
    # ★ StrixFold pair（2026-12-22 起 C=rank0 / B=rank1；配置来自 cluster_const.STRIXFOLD_MODELS）
    roles = [x.strip() for x in (sxps_part or "").splitlines() if x.strip()]
    strix_role = ("rank0" if "tensorfold-nati" in roles else
                  ("rank1" if "tf-dsv41-lanes" in roles else ""))
    strix_ready = False
    if strix_health:
        try:
            hj = json.loads(strix_health.strip())
        except ValueError:
            hj = None
        if isinstance(hj, dict) and hj.get("status") == "ok":
            mid = hj.get("model")
            mids = hj.get("model_ids") or []
            if any(str(sp.get("model_id", "")) in ([mid] if mid else []) + list(mids)
                   for sp in (STRIXFOLD_MODELS or {}).values()):
                strix_ready = True
    if strix_ready or strix_role:
        result["strixfold"] = {"ready": strix_ready, "role": strix_role}
        if result["llama"] != "READY":
            result["llama"] = "READY"
        if not mod and not re.search(r'"model"\s*:\s*"([^"]+)"', health_part or ""):
            suffix = " rank1" if (strix_role == "rank1" and not strix_ready) else ""
            result["loaded"] = "dsv41 (StrixFold%s)" % suffix
    # ★ 2026-12-23: Crucible 按需引擎（Mistral 5 Nano 等，:8790）
    crp = (crp_part or "").strip()
    cr_ready, cr_model = False, ""
    if crux_health and (crux_health or "").strip().startswith("{"):
        try:
            _chj = json.loads(crux_health.strip())
        except ValueError:
            _chj = None
        if isinstance(_chj, dict):
            cr_model = str(_chj.get("model") or _chj.get("model_id") or "")
            mids = _chj.get("model_ids") or []
            if _chj.get("status") == "ok" or any(
                    str(sp.get("model_id", "")) in ([cr_model] if cr_model else []) + list(mids)
                    for sp in (CRUCIBLE_MODELS or {}).values()):
                cr_ready = True
    if cr_ready or crp:
        # /health 无 model 字段（Crucible 返回 status/sessions/context）⇒ 用进程 cmdline 里的
        # checkpoint 匹配 CRUCIBLE_MODELS 的 model_id；匹配不到再退回 "crucible"。
        if not cr_model:
            _cmd = (crcmd_part or "").strip()
            for _sp in (CRUCIBLE_MODELS or {}).values():
                _ck = str(_sp.get("checkpoint") or "").rstrip("/")
                if _ck and _ck in _cmd:
                    cr_model = str(_sp.get("model_id") or "")
                    break
        result["crucible"] = {"ready": cr_ready, "model": cr_model or "crucible"}
        if result["llama"] != "READY":
            result["llama"] = "READY"
        if not result.get("strixfold") and not mod and not re.search(r'"model"\s*:\s*"([^"]+)"', health_part or ""):
            result["loaded"] = cr_model or "crucible"
    if not with_list:
        result["list"] = "(skipped)"
        return result
    ok2, out2 = ssh_run(st, "infer-list 2>/dev/null | head -30 || systemctl list-units 'llama-server@*' --no-legend 2>/dev/null")
    result["list"] = out2 if ok2 else "(infer-list 不可用)"
    return result
