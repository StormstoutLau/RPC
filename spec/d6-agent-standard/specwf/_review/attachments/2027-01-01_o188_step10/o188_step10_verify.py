# -*- coding: utf-8 -*-
"""O-188 Step 10 验收汇总取证脚本（只读站上/内存注入，不改任何站上配置与仓库真值）。"""
import hashlib
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(r"d:\RPC")
OUT = ROOT / "spec/d6-agent-standard/specwf/_review/attachments/2027-01-01_o188_step10"
OUT.mkdir(parents=True, exist_ok=True)

lines = []


def run(label, cmd, shell=False, timeout=600):
    t0 = time.time()
    r = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True,
                       encoding="utf-8", errors="replace", shell=shell, timeout=timeout)
    dt = time.time() - t0
    lines.append(f"=== {label} (exit={r.returncode}, {dt:.2f}s) ===\n$ {' '.join(cmd) if isinstance(cmd, list) else cmd}")
    out = (r.stdout + ("\n" + r.stderr if r.stderr else "")).strip()
    lines.append(out[-6000:])
    return r.returncode, out


# 1. 内容锚（sha256 前 16 位 + 完整 sha）
anchors = {}
for rel in [
    "ops/rpc_stations.py", "ops/rpc_agent_runtime.py", "ops/station-bin/agent-cli.ps1",
    "ops/station-bin/_fm_golden_test.ps1", "tests/test_mcp_truth.py",
    "tests/test_rpc_check_modules.py", "inventory/agent-runtime.yaml",
    "inventory/plugins.yaml", "inventory/ops.yaml",
]:
    b = (ROOT / rel).read_bytes()
    anchors[rel] = hashlib.sha256(b).hexdigest()
lines.append("=== 内容锚 sha256 ===")
lines.append(json.dumps(anchors, ensure_ascii=False, indent=2))

rc, out = run("单测 test_mcp_truth", [sys.executable, "tests/test_mcp_truth.py"])
assert "RESULT: 47/47 passed" in out, out[-500:]

rc, out = run("模块边界 test_rpc_check_modules", [sys.executable, "tests/test_rpc_check_modules.py"])
assert "ALL PASS" in out, out[-500:]

rc, out = run("golden 夹具", [
    r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe",
    "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
    "ops/station-bin/_fm_golden_test.ps1"], timeout=300)
assert "fail=0" in out and "pass=" in out, out[-500:]

rc, out = run("门禁 stations/plugins/inventory/scripts/syntax", [
    sys.executable, "ops/rpc_check.py", "--only", "stations,plugins,inventory,scripts,syntax"], timeout=300)

rc, out = run("文档门禁 9 项", [
    sys.executable, "ops/rpc_check.py", "--only",
    "ledger-status,doclinks,md-tables,doc-frontmatter,doc-index,research-index,conclusion-ledger,doc-status,spec-untested"], timeout=300)

rc, out = run("C-E03 非破坏注入（A sha 改回旧值）", [sys.executable, "tmp/o188_ce03_check.py"], timeout=300)
assert "C-E03 injected status = FAIL" in out

# 全量 py 测试（记录既有外部失败）
rc, out = run("全量 Python 测试 run_py_tests.py", [sys.executable, "tests/run_py_tests.py"], timeout=900)

# 台账行数与开着项
sys.path.insert(0, str(ROOT / "ops"))
import rpc_docs  # noqa: E402
rows = rpc_docs.parse_ledger_rows((ROOT / "spec/d6-agent-standard/OPEN-ISSUES.md").read_text(encoding="utf-8"))
closed = sum(1 for r in rows if r["status"].startswith("✅"))
lines.append(f"=== 台账 === 数据行 {len(rows)} · ✅ {closed} · 仍开着 {len(rows)-closed}")
open_ids = [r["id"] for r in rows if not r["status"].startswith("✅")]
lines.append("开着项: " + ", ".join(open_ids))

(OUT / "verify-log.txt").write_text("\n\n".join(lines) + "\n", encoding="utf-8")
print("WROTE", OUT / "verify-log.txt")
print("anchors:")
for k, v in anchors.items():
    print(f"  {k}: {v[:16]}")
print("open count:", len(rows) - closed, open_ids)
