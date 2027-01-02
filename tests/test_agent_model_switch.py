"""统一管理页 Agent 模型切换 + 移除顶部后端统一下拉（2026-12-16）。

覆盖：
  · `_agent_model_options`: 仅列活跃 local 别名 / strixfold / openrouter / 云端默认，过滤已退役别名；
  · `inventory/agent-runtime.yaml`: opencode.sha256 为 A/B/C 逐站映射；基线行替换只改目标站；
  · `probe_agent_models`: 健康行 + JSON 解析；不依赖真实 SSH（monkeypatch ssh_run）；
  · `switch_opencode_model`: 选项校验 / 非法输入拒绝 / sha 基线同步（不依赖真实 SSH）；
  · `cluster_web`: 页面无 backendSel/{{占位符}}、含 agentModels 面板；
    GET /api/agent-models 与 POST /api/agent-model 的鉴权与状态码。

用法: py tests\\test_agent_model_switch.py
"""
import http.client
import json
import sys
import tempfile
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "ops"))
import cluster_secrets as S                                  # noqa: E402
import cluster_web as W                                      # noqa: E402

fails = []


def chk(name, cond, extra=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("   " + str(extra) if extra else ""))
    if not cond:
        fails.append(name)


# ── 1. 选项生成 / 已退役模型过滤 ────────────────────────────────
sample = {
    "model": "opencode/nemotron-3-ultra-free",
    "providers": {
        "local": {"models": {"main": {}, "gpt-0ss": {}, "gpt-oss": {},
                             "qwen3.8-flash-next": {}, "m27-q4ks": {}}},
        "strixfold": {"models": {"dsv41": {}}},
        "openrouter": {"models": {"foo/bar": {"name": "Foo Bar"}}},
    },
}
opts = S._agent_model_options(sample)
ids = [o["id"] for o in opts]
chk("options 含云端默认", "opencode/nemotron-3-ultra-free" in ids, ids)
chk("options 含 local 活跃三别名",
    all(x in ids for x in ("local/main", "local/qwen3.8-flash-next", "local/m27-q4ks")))
chk("options 含 strixfold/dsv41", "strixfold/dsv41" in ids)
chk("options 含 openrouter/foo/bar", "openrouter/foo/bar" in ids)
chk("已退役 local 别名不出现", not any("gpt-oss" in x or "nemotron" == x for x in ids))
cur = S._agent_model_options({"model": "weird/custom", "providers": {}})
chk("未知当前值兜底列出", any(o["id"] == "weird/custom" and o["group"] == "current" for o in cur))

# ── 2. inventory/agent-runtime.yaml 逐站 sha 结构 ────────────────
import yaml                                                  # noqa: E402
ar = yaml.safe_load((ROOT / "inventory" / "agent-runtime.yaml").read_text(encoding="utf-8"))
oc_sha = ((ar or {}).get("opencode") or {}).get("sha256")
chk("agent-runtime opencode.sha256 为 A/B/C 逐站映射",
    isinstance(oc_sha, dict) and set(oc_sha) == {"A", "B", "C"},
    type(oc_sha).__name__)
cl_profs = ((ar or {}).get("claude") or {}).get("profiles") or {}
chk("agent-runtime claude.profiles 含 halogen/strixfold/crucible-nano/crucible-glm",
    set(cl_profs) == {"halogen", "strixfold", "crucible-nano", "crucible-glm"}
    and cl_profs["halogen"]["base_url"] == "http://127.0.0.1:8731"
    and cl_profs["strixfold"]["base_url"] == "http://127.0.0.1:18084"
    and cl_profs["crucible-nano"]["base_url"] == "http://127.0.0.1:8790"
    and str(cl_profs["crucible-nano"]["context_tokens"]) == "1048576"
    and cl_profs["crucible-glm"]["base_url"] == "http://127.0.0.1:8790"
    and str(cl_profs["crucible-glm"]["context_tokens"]) == "262144",
    list(cl_profs))
am_cat = ((ar or {}).get("agent_models") or {}).get("opencode_providers") or {}
chk("agent-runtime agent_models 清单对齐工作站模型（local/strixfold/crucible）",
    set(am_cat) == {"local", "strixfold", "crucible"}
    and set((am_cat.get("local") or {}).get("models") or {}) == {
        "main", "qwen3.8-flash-next", "qwen4-35b-a3b", "m27-q4ks"}
    and set((am_cat.get("strixfold") or {}).get("models") or {}) == {"dsv41"}
    and set((am_cat.get("crucible") or {}).get("models") or {}) == {
        "nemochonk-nano-95b-a7b-preview", "glm-5.3-flash"},
    sorted(am_cat))

# ── 3. update_opencode_sha_baseline 行替换（临时目录, 不碰仓库文件）──
tmp_yaml = """\
version: 1
opencode:
  # 注释保留
  sha256:
    A: {a}
    B: 1111111111111111111111111111111111111111111111111111111111111111
    C: 2222222222222222222222222222222222222222222222222222222222222222
claude:
  settings_sha256:
    A: 3333333333333333333333333333333333333333333333333333333333333333
    B: 4444444444444444444444444444444444444444444444444444444444444444
    C: 5555555555555555555555555555555555555555555555555555555555555555
  settings_permissions:
    allow: []
""".format(a="0" * 64)
with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)
    (tmp / "ops").mkdir()
    (tmp / "inventory").mkdir()
    y = tmp / "inventory" / "agent-runtime.yaml"
    y.write_text(tmp_yaml, encoding="utf-8")
    orig_file = S.__file__
    try:
        S.__file__ = str(tmp / "ops" / "cluster_secrets.py")
        newa = "a" * 64
        S.update_opencode_sha_baseline("A", newa)
        txt = y.read_text(encoding="utf-8")
        chk("更新 A 行", f"    A: {newa}" in txt)
        chk("B/C 未被改动", "B: " + "1" * 64 in txt and "C: " + "2" * 64 in txt)
        chk("注释保留", "# 注释保留" in txt)
        try:
            S.update_opencode_sha_baseline("X", newa)
            chk("非法站拒绝", False)
        except ValueError:
            chk("非法站拒绝", True)
        try:
            S.update_opencode_sha_baseline("A", "not-a-sha")
            chk("非法 sha 拒绝", False)
        except ValueError:
            chk("非法 sha 拒绝", True)
        newc = "d" * 64
        S.update_claude_sha_baseline("A", newc)
        txt2 = y.read_text(encoding="utf-8")
        chk("claude 基线更新 A 行", f"    A: {newc}" in txt2)
        chk("claude B/C 未被改动",
            "B: " + "4" * 64 in txt2 and "C: " + "5" * 64 in txt2)
        chk("claude 权限段未被改动", "  settings_permissions:\n    allow: []" in txt2)
    finally:
        S.__file__ = orig_file

# ── 4. probe_agent_models 解析（monkeypatch ssh_run）──────────────
probe_json = {
    "ok": True,
    "model": "local/main",
    "sha256": "b" * 64,
    "providers": {
        "local": {"baseURL": "http://127.0.0.1:8080/v1",
                  "models": {"main": {}, "qwen3.8-flash-next": {}, "m27-q4ks": {}}},
        "strixfold": {"baseURL": "http://127.0.0.1:18084/v1", "models": {"dsv41": {}}},
    },
    "claude": {"model": "claude-opus-4-6", "base_url": "http://127.0.0.1:8731",
               "max_ctx": "120000", "max_out": "32000", "wrapper": True,
               "sha256": "e" * 64},
}
canned = ("local_health=200\nstrixfold_health=200\n"
          + json.dumps(probe_json, ensure_ascii=False) + "\n")
orig_ssh = S.ssh_run
S.ssh_run = lambda st, cmd, timeout=25: (True, canned)
try:
    p = S.probe_agent_models("A")
    chk("probe reachable/ok", p["reachable"] is True and p["ok"] is True)
    chk("probe model/sha", p["model"] == "local/main" and p["sha256"] == "b" * 64)
    chk("probe health", p["health"] == {"local": "200", "strixfold": "200"}, p["health"])
    chk("probe claude 字段", p["claude"].get("wrapper") is True
        and p["claude"].get("model") == "claude-opus-4-6"
        and p["claude"].get("sha256") == "e" * 64)
    chk("probe claude profile 识别", p.get("claude_profile") == "halogen"
        and any(x["id"] == "strixfold" and not x["active"] for x in p.get("claude_profiles") or []),
        (p.get("claude_profile"), p.get("claude_profiles")))
    chk("probe options 派生", any(o["id"] == "strixfold/dsv41" for o in p["options"]))
finally:
    S.ssh_run = orig_ssh

# ── 4b. 2026-12-26: 工作站模型 → agent 对齐目标（在线优先级）────────────────────
chk("expected_agent_target 优先级: crucible > halogen > local > strixfold",
    S.expected_agent_target({"health": {"crucible": "200"}, "crucible_model": "nemochonk-nano-95b-a7b-preview"})
        == ("crucible/nemochonk-nano-95b-a7b-preview", "crucible-nano")
    and S.expected_agent_target({"health": {"crucible": "200"}, "crucible_model": "glm-5.3-flash"})
        == ("crucible/glm-5.3-flash", "crucible-glm")
    and S.expected_agent_target({"health": {"halogen": "200"}}) == ("local/main", "halogen")
    and S.expected_agent_target({"health": {"local": "200"}}) == ("local/main", None)
    and S.expected_agent_target({"health": {"strixfold": "200"}}) == ("strixfold/dsv41", "strixfold")
    and S.expected_agent_target({"health": {}}) == (None, None))
_opts_cr = S._agent_model_options({"model": "crucible/glm-5.3-flash",
                                   "providers": {"crucible": {"models": {"glm-5.3-flash": {}}}}})
chk("options 含 crucible 模型选项",
    any(o["id"] == "crucible/glm-5.3-flash" for o in _opts_cr), _opts_cr)

# ── 5. switch_opencode_model 校验与基线同步（monkeypatch）─────────
orig_probe, orig_ssh, orig_upd = S.probe_agent_models, S.ssh_run, S.update_opencode_sha_baseline
calls = []


def fake_probe(st):
    return {"station": st, "reachable": True, "ok": True, "model": "local/main",
            "options": [{"id": "local/main"}, {"id": "strixfold/dsv41"}],
            "claude": {"model": "claude-opus-4-6", "base_url": "http://127.0.0.1:8731",
                       "max_ctx": "120000", "max_out": "32000", "wrapper": True,
                       "sha256": "e" * 64},
            "claude_profiles": [
                {"id": "halogen", "label": "本地 halogen (:8731)", "hint": "", "active": True},
                {"id": "strixfold", "label": "StrixFold 1214 (:18084)", "hint": "", "active": False},
                {"id": "crucible-nano", "label": "Crucible Mistral 5 Nano (:8790)", "hint": "", "active": False},
                {"id": "crucible-glm", "label": "Crucible GLM-5.3-Flash (:8790)", "hint": "", "active": False},
            ],
            "claude_profile": "halogen",
            "error": ""}


def fake_ssh(st, cmd, timeout=25):
    calls.append((st, cmd))
    return True, json.dumps({"ok": True, "sha256": "c" * 64, "model": "local/main",
                             "changed": True})


S.probe_agent_models = fake_probe
S.ssh_run = fake_ssh
S.update_opencode_sha_baseline = lambda st, sha: True
try:
    r = S.switch_opencode_model("A", "local/main")
    chk("switch 成功返回 ok", r.get("ok") is True and r.get("changed") is True, r)
    chk("switch 调用了远端写脚本", len(calls) == 1 and "AGENT_MODEL='local/main'" in calls[0][1])
    calls.clear()
    r_bad = S.switch_opencode_model("A", "weird/model")
    chk("不在允许列表被拒", r_bad.get("ok") is False and not calls, r_bad)
    r_bad2 = S.switch_opencode_model("A", 'local/main"; rm -rf /')
    chk("非法模型名被拒", r_bad2.get("ok") is False and not calls, r_bad2)
    r_bad3 = S.switch_opencode_model("Z", "local/main")
    chk("非法站被拒", r_bad3.get("ok") is False, r_bad3)
finally:
    S.probe_agent_models, S.ssh_run, S.update_opencode_sha_baseline = orig_probe, orig_ssh, orig_upd

# ── 5b. switch_claude_profile 校验与基线同步（monkeypatch）───────
orig_probe, orig_ssh, orig_cl_upd = S.probe_agent_models, S.ssh_run, S.update_claude_sha_baseline
calls2, upd2 = [], []


def fake_probe_claude(st):
    return {"station": st, "reachable": True, "ok": True,
            "claude": {"model": "claude-opus-4-6", "base_url": "http://127.0.0.1:8731"},
            "error": ""}


def fake_ssh_claude(st, cmd, timeout=25):
    calls2.append((st, cmd))
    return True, json.dumps({"ok": True, "sha256": "d" * 64, "changed": True,
                             "base_url": "http://127.0.0.1:18084"})


S.probe_agent_models = fake_probe_claude
S.ssh_run = fake_ssh_claude
S.update_claude_sha_baseline = lambda st, sha: (upd2.append((st, sha)) or True)
try:
    r = S.switch_claude_profile("A", "strixfold")
    chk("claude switch 成功", r.get("ok") is True and r.get("changed") is True, r)
    chk("claude switch env 参数正确（A strixfold）",
        len(calls2) == 1
        and "CLAUDE_BASE_URL='http://127.0.0.1:18084'" in calls2[0][1]
        and "CLAUDE_CTX='1000000'" in calls2[0][1]
        and "CLAUDE_OUT='16384'" in calls2[0][1])
    chk("claude switch 同步基线", upd2 == [("A", "d" * 64)], upd2)
    calls2.clear()
    r_b = S.switch_claude_profile("B", "halogen")
    chk("claude halogen 按站窗口（B=1000000/16384）",
        r_b.get("ok") is True
        and "CLAUDE_BASE_URL='http://127.0.0.1:8731'" in calls2[0][1]
        and "CLAUDE_CTX='1000000'" in calls2[0][1]
        and "CLAUDE_OUT='16384'" in calls2[0][1])
    calls2.clear()
    r_bad = S.switch_claude_profile("A", "bogus")
    chk("claude 未知 profile 被拒", r_bad.get("ok") is False and not calls2, r_bad)
    r_bad2 = S.switch_claude_profile("Z", "halogen")
    chk("claude 非法站被拒", r_bad2.get("ok") is False, r_bad2)
finally:
    S.probe_agent_models, S.ssh_run, S.update_claude_sha_baseline = orig_probe, orig_ssh, orig_cl_upd

# ── 6. cluster_web 页面与端点 ────────────────────────────────────
page = W._build_page()
chk("页面无未替换占位符", "{{" not in page)
chk("页面无 backendSel/backendHint", "backendSel" not in page and "backendHint" not in page)
chk("页面含三站 Agent 模型卡片", 'id="agentModels"' in page)
chk("页面含新端点调用", "/api/agent-models" in page and "/api/agent-model" in page)
chk("页面含 Claude 切换端点与下拉",
    "/api/claude-profile" in page and "doSwitchClaudeProfile" in page and "claudeSel" in page)
chk("页面前端不再传 backend", "backend:bd" not in page and "forceBackend" not in page)
chk("_collect_agent_models 存在", callable(getattr(W, "_collect_agent_models", None)))

TOKEN = "agent-test"
orig_wprobe, orig_wswitch = W.cluster.probe_agent_models, W.cluster.switch_opencode_model
orig_wclaude = W.cluster.switch_claude_profile
W.cluster.probe_agent_models = fake_probe
W.cluster.switch_opencode_model = lambda st, m: (
    {"ok": True, "station": st, "model": m, "log": f"switch {st} -> {m}"}
    if m == "local/main" else {"ok": False, "error": "not allowed"})
W.cluster.switch_claude_profile = lambda st, p: (
    {"ok": True, "station": st, "profile": p, "log": f"claude {st} -> {p}"}
    if p in ("halogen", "strixfold") else {"ok": False, "error": "not allowed"})
W.Handler._token = TOKEN
W.Handler._host = "127.0.0.1"
W.Handler._page = page
srv = W.ThreadingHTTPServer(("127.0.0.1", 0), W.Handler)
threading.Thread(target=srv.serve_forever, daemon=True).start()
port = srv.server_address[1]
try:
    def req(method, path, body=None, token=TOKEN):
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
        hdr = {"Content-Type": "application/json"}
        if token:
            hdr["X-Auth-Token"] = token
        data = json.dumps(body).encode() if body is not None else None
        c.request(method, path, body=data, headers=hdr)
        r = c.getresponse()
        raw = r.read()
        c.close()
        try:
            return r.status, json.loads(raw.decode("utf-8"))
        except Exception:
            return r.status, raw

    st, j = req("GET", "/api/agent-models", token=None)
    chk("GET /api/agent-models 需鉴权", st == 401, st)
    st, j = req("GET", "/api/agent-models")
    chk("GET /api/agent-models 返回三站", st == 200 and set((j.get("stations") or {})) == {"A", "B", "C"}, st)
    chk("GET 含 default 字段", "default" in j and j["default"] == S.AGENT_MODEL_DEFAULT)

    st, j = req("POST", "/api/agent-model", {"station": "A", "model": "local/main"})
    chk("POST 合法切换 200", st == 200 and j.get("ok") is True, (st, j))
    st, j = req("POST", "/api/agent-model", {"station": "A", "model": "weird/model"})
    chk("POST 非法模型 400", st == 400 and j.get("ok") is False, (st, j))
    st, j = req("POST", "/api/agent-model", {"station": "Z", "model": "local/main"})
    chk("POST 非法站 400", st == 400, (st, j))
    st, j = req("POST", "/api/agent-model", {"station": "A", "model": ""})
    chk("POST 空模型 400", st == 400, (st, j))

    st, j = req("GET", "/api/agent-models")
    sa = ((j.get("stations") or {}).get("A") or {})
    chk("GET 含 Claude profile 字段",
        sa.get("claude_profile") == "halogen" and len(sa.get("claude_profiles") or []) == 4,
        (sa.get("claude_profile"), sa.get("claude_profiles")))
    st, j = req("POST", "/api/claude-profile", {"station": "A", "profile": "strixfold"})
    chk("POST claude 合法切换 200", st == 200 and j.get("ok") is True, (st, j))
    st, j = req("POST", "/api/claude-profile", {"station": "A", "profile": "bogus"})
    chk("POST claude 非法 profile 400", st == 400 and j.get("ok") is False, (st, j))
    st, j = req("POST", "/api/claude-profile", {"station": "Z", "profile": "halogen"})
    chk("POST claude 非法站 400", st == 400, (st, j))
    st, j = req("POST", "/api/claude-profile", {"station": "A", "profile": ""})
    chk("POST claude 空 profile 400", st == 400, (st, j))
finally:
    srv.shutdown()
    srv.server_close()
    W.cluster.probe_agent_models, W.cluster.switch_opencode_model = orig_wprobe, orig_wswitch
    W.cluster.switch_claude_profile = orig_wclaude

print("\nRESULT: " + ("ALL PASS" if not fails else "FAIL (" + str(len(fails)) + " 项)") +
      " · 失败: " + (", ".join(fails) if fails else "无"))
sys.exit(0 if not fails else 1)
