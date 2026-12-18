"""cluster_web UI 重设计静态契约（P0+P1，2026-12-17）。

覆盖 docs/research/2026-12-17_统一管理页面UI重设计_立项调研.md §8.5 / §10.11：
  · 零外部依赖：无 http(s) 资源引用、无 @import/url()、无外部字体；
  · 无障碍与响应式结构：@media、role=tablist/tab、aria-controls、aria-live、:focus-visible、<dialog>；
  · 5 视图 + 观测子页签 + 外观弹窗/日志抽屉/确认弹窗的关键容器 ID；
  · 外观四主题 × 深浅模式 × 三字体与首屏脚本（localStorage['cluster_web.ui.appearance']，与 token 分离）；
  · 状态保持与反馈层钩子：POLL_MS/visibilitychange/sessionStorage 筛选/data-orig/data-stale；
  · 无遗留占位符、无原生 confirm()/prompt()（仅 window.confirm 降级）、无内联 onclick；
  · 既有鉴权存储与端点契约保持（X-Auth-Token / localStorage['cluster_token'] / 相对路径 /api/*）。

用法: py tests\\test_cluster_web_ui.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "ops"))
import cluster_web as W                                  # noqa: E402

fails = []


def chk(name, cond, extra=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("   " + str(extra) if extra else ""))
    if not cond:
        fails.append(name)


page = W._build_page()
raw = W.PAGE_HTML

# ── 1. 占位符与注入 ───────────────────────────────────────────
chk("构建产物无遗留 {{ 占位符", "{{" not in page)
chk("源码仅保留 {{INBOX_BADGE}} 一个占位符", raw.count("{{") == 1 and "{{INBOX_BADGE}}" in raw, raw.count("{{"))
chk("_build_page 注入 INBOX_BADGE 映射", "const INBOX_BADGE = {" in page and '"waiting"' in page)

# ── 2. 零外部依赖 ─────────────────────────────────────────────
chk("无 http:// 或 https:// 字面量", "http://" not in page and "https://" not in page)
chk("无 @import", "@import" not in page)
chk("无 CSS url(http)", not re.search(r"url\(\s*['\"]?https?:", page))
chk("无 src=http(s) 资源", not re.search(r"src\s*=\s*['\"]https?:", page))
chk("无 href=http(s) 资源", not re.search(r"href\s*=\s*['\"]https?:", page))
chk("无外部字体 @font-face", "@font-face" not in page)

# ── 3. 结构与可访问性 ─────────────────────────────────────────
for token in [
    "@media", "role=\"tablist\"", "role=\"tab\"", "aria-controls", "aria-live",
    ":focus-visible", "<dialog", "aria-selected", "aria-label", "aria-labelledby",
    "prefers-reduced-motion", "skip-link", "sr-only",
]:
    chk("页面含 " + token, token in page)
chk("含 4 个断点相关 @media（含 reduced-motion）", page.count("@media") >= 4, page.count("@media"))
chk("含 dialog showModal 与降级 window.confirm", "showModal" in page and page.count("window.confirm(") == 1)
chk("无原生 confirm() 直接调用", not re.search(r"(?<!window\.)\bconfirm\s*\(", page))
chk("无原生 prompt() 调用", not re.search(r"\bprompt\s*\(", page) and "window.prompt" not in page)
chk("无内联 onclick 处理器", "onclick=" not in page)

# ── 4. 关键容器与视图 ─────────────────────────────────────────
for el_id in [
    "tabbar", "bottomNav", "main", "view-overview", "view-models", "view-agents",
    "view-observe", "view-tasks", "overviewBody", "modelsBody", "agentModels",
    "tasksBody", "pane-status", "pane-planes", "pane-versions", "pane-reqlog",
    "pane-ttl", "modelSearch", "modelChips", "stationSeg", "connPill",
    "loginBanner", "tokInput", "confirmDlg", "appearanceDlg", "logDrawer",
    "logBox", "toastHost", "moreMenu",
]:
    chk("页面含 ID=" + el_id, ('id="' + el_id + '"') in page)
chk("观测子页签 5 个", sum(page.count('data-pane="%s"' % p) for p in ("status", "planes", "versions", "reqlog", "ttl")) >= 5)
chk("hash 路由覆盖 5 视图", bool(re.search(r"#\\/\(overview\|models\|agents\|observe\|tasks\)", page)) and "#/overview" in page)

# ── 5. 外观：四主题 × 明暗 × 三字体 + 早期脚本 ─────────────────
for theme in ("tufte", "tokyonight", "everforest", "dracula"):
    chk("主题块存在: " + theme, ('html[data-theme="' + theme + '"]') in page)
chk("明暗模式块存在", 'html[data-mode="dark"]' in page and 'html[data-mode="light"]' in page)
chk("字体切换块存在", 'html[data-font="mono"]' in page and 'html[data-font="serif"]' in page)
chk("外观持久化键存在", "cluster_web.ui.appearance" in page)
chk("外观弹窗含模式/主题/字体控件",
    'id="modeSeg"' in page and 'id="themeGrid"' in page and 'id="fontSel"' in page
    and "set-mode" in page and "set-theme" in page and "appearance-reset" in page)
scripts = re.findall(r"<script>(.*?)</script>", page, re.S)
chk("页面含 2 段脚本（首屏外观 + 主脚本）", len(scripts) == 2, len(scripts))
chk("首屏外观脚本不触碰登录 token", len(scripts) == 2 and "cluster_token" not in scripts[0])
chk("首屏外观脚本先于 body 应用 data-theme/mode/font",
    len(scripts) == 2 and all(k in scripts[0] for k in ("dataset.theme", "dataset.mode", "dataset.font")))
chk("无残留深色硬编码按钮 hover（使用变量）", "#30363d" not in page.split(":root", 1)[-1].split("}", 1)[-1])
chk("文本次级色使用 --mut（--dim 不用于正文）", "color:var(--dim)" not in page and "--mut:#8b949e" in page)
chk("select 使用 appearance:none + 变量边框", "appearance:none" in page and "var(--ctrl-bd)" in page)

# ── 6. 状态保持 / 轮询 / 筛选 ─────────────────────────────────
for token in [
    "POLL_MS", "visibilitychange", "document.hidden", "sessionStorage",
    "cluster_web.ui.models", "data-orig", "data-stale", "captureUi", "restoreUi",
    "syncDirty", "aria-busy", "window.confirm(",
]:
    chk("页面含状态保持钩子 " + token, token in page)
chk("按视图轮询映射存在", "activeKeys" in page and "agentModels:30000" in page)
chk("模型筛选 chips 含 未托管/断链", "unmanaged" in page and "broken" in page and "未托管" in page and "断链" in page)
chk("确认弹窗用于全部写操作（含 TTL/加载/切换/补链）",
    all(k in page for k in ("promptLoad", "promptUnload", "promptSwitchAgent",
                             "promptSwitchClaude", "promptTtlEnable", "promptModelsLink")))

# ── 7. 既有 API / 鉴权契约保持 ────────────────────────────────
for ep in [
    "/api/status", "/api/models", "/api/metrics", "/api/agent-models", "/api/planes",
    "/api/versions", "/api/reqlog", "/api/ttl", "/api/inbox", "/api/agent",
    "/api/load", "/api/estimate", "/api/unload", "/api/agent-model",
    "/api/claude-profile", "/api/ttl-toggle", "/api/secrets-push", "/api/models-link",
    "/api/reqlog-sample",
]:
    chk("页面引用端点 " + ep, ep in page)
chk("鉴权沿用 localStorage['cluster_token'] + X-Auth-Token",
    "localStorage.getItem('cluster_token')" in page and "localStorage.setItem('cluster_token'" in page
    and "'X-Auth-Token':token" in page)
chk("前端不从 URL 读取 token", "location.search" not in page and "URLSearchParams" not in page)
chk("后端测试契约保留（agentModels/agent-model/claude-profile/doSwitchClaudeProfile/claudeSel）",
    all(k in page for k in ('id="agentModels"', "/api/agent-models", "/api/agent-model",
                             "/api/claude-profile", "doSwitchClaudeProfile", "claudeSel")))
chk("无 backendSel/backendHint/backend:bd/forceBackend",
    not any(k in page for k in ("backendSel", "backendHint", "backend:bd", "forceBackend")))
chk("动态值与属性经 esc() 转义（事件委托 data-*）",
    "function esc(s)" in page and 'data-action="load-model"' in page and "data-alias=\"" in page)

# ── 8. 后端契约不回归（鉴权符号仍在源码） ──────────────────────
src = (ROOT / "ops" / "cluster_web.py").read_text(encoding="utf-8")
chk("源码保留 compare_digest/_startup_lines/_mask_token",
    all(k in src for k in ("compare_digest", "_startup_lines", "_mask_token")))
chk("源码保留 302 + HttpOnly Cookie 引导",
    "HttpOnly; SameSite=Strict; Path=/" in src and "sc.get(\"location\")" not in src)

print("\nRESULT: " + ("ALL PASS" if not fails else "FAIL (" + str(len(fails)) + " 项)") +
      " · 失败: " + (", ".join(fails) if fails else "无"))
sys.exit(0 if not fails else 1)
