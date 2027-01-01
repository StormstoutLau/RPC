# -*- coding: utf-8 -*-
"""C-E03 非破坏注入：内存中把 A 站 settings_sha256 换成旧值，跑真实 check_stations，验证 (a) 必红。"""
import sys
from pathlib import Path

ROOT = Path(r"d:\RPC")
sys.path.insert(0, str(ROOT / "ops"))
import rpc_stations as S  # noqa: E402

orig = S._agent_runtime_doc


def patched():
    d = orig()
    d["claude"]["settings_sha256"]["A"] = "5f79a14fb6f01b6d70b2575525f93f5ada0bf99f9e1996c938bb90299eb0e792"
    return d


S._agent_runtime_doc = patched
status, note, detail = S.check_stations({})
sha_lines = [x for x in detail if "settings.json" in x and ("sha" in x or "指纹" in x or "期望" in x or "基线" in x or "≠" in x)]
print("C-E03 injected status =", status)
print("C-E03 sha detail count =", len(sha_lines))
for x in sha_lines[:5]:
    print("  DETAIL:", x)
