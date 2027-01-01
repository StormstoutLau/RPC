# -*- coding: utf-8 -*-
"""第二轮复审后补证：blob 锚定、plugins.yaml 分 hunk 归属与权限键 0 新增证明、全量测试最新读数。"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(r"d:\RPC")
ATT = ROOT / "spec/d6-agent-standard/specwf/_review/attachments/2027-01-01_o188_step10"
log = []


def run(label, cmd):
    r = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True,
                       encoding="utf-8", errors="replace", timeout=900)
    log.append(f"=== {label} ===\n退出码: {r.returncode}\n命令: {' '.join(cmd)}\n" +
               (r.stdout + (("\n[stderr]\n" + r.stderr) if r.stderr else "")).strip())
    return r.stdout


head = run("当前 HEAD commit", ["git", "rev-parse", "HEAD"]).strip()
run("repro B 所用旧模块文件的 git blob hash", ["git", "hash-object", "tmp/o188_red_repro/rpc_stations.py"])
commits = run("近期 rpc_stations.py 提交列表", ["git", "log", "--format=%H", "-n", "8", "--", "ops/rpc_stations.py"]).split()
blob_repro = run("repro B 文件 blob（复读）", ["git", "hash-object", "tmp/o188_red_repro/rpc_stations.py"]).strip()
match = [c for c in commits if run(f"commit {c} 的 rpc_stations blob", ["git", "rev-parse", f"{c}:ops/rpc_stations.py"]).strip() == blob_repro]
log.append(f"=== 结论：repro B 精确对应的提交 === {match if match else '（不在近 8 条提交内，原文件字节 sha256 如下）'}")

d = run("plugins.yaml 相对当前 HEAD 的全量 diff（供逐 hunk 核对）", ["git", "diff", "--", "inventory/plugins.yaml"])
hunk_lines = [l for l in d.splitlines() if l.startswith("@@")]
plus_lines = [l for l in d.splitlines() if l.startswith("+") and not l.startswith("+++")]
add_dm = [l for l in plus_lines if "defaultMode" in l or l.startswith("+") and "permissions" in l and "agent-runtime" not in l]
log.append("=== plugins.yaml diff hunk 清单 ===\n" + "\n".join(hunk_lines) +
           f"\n新增行总数 = {len(plus_lines)}（其中权限键 defaultMode / permissions 数据新增行数 = {len(add_dm)}）")
assert len(add_dm) == 0, add_dm

run("plugins.yaml 中是否存在 defaultMode / settings_permissions 数据键（全文件）",
    [sys.executable, "-c", "import pathlib; t=pathlib.Path('inventory/plugins.yaml').read_text(encoding='utf-8'); "
     "print('defaultMode in file:', 'defaultMode' in t); print('settings_permissions in file:', 'settings_permissions' in t)"])
assert "defaultMode in file: False" in log[-1] and "settings_permissions in file: False" in log[-1]

out = run("全量 Python 测试最新读数（当前 HEAD + 本批未提交改动）", [sys.executable, "tests/run_py_tests.py"])
assert "81/81" in out or "ALL PASS" in out, out[-500:]

(ATT / "verify-log-supplement2.txt").write_text("\n\n".join(log) + "\n", encoding="utf-8")
print("WROTE supplement2; HEAD=", head[:10], "match=", match, "add_dm=", len(add_dm))
