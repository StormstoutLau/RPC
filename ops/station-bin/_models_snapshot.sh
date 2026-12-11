#!/bin/bash
# _models_snapshot.sh - probe engine runtime state (O-190 PERM-4). Usage: bash _models_snapshot.sh <port>
# Output: MODELS_JSON_B64_START / <base64 json> / MODELS_JSON_B64_END
# NOTE: ASCII only (no non-ASCII comment) - avoids BOM/concat pitfalls inherited across scp/ssh.
# RULE-5 review finding#5 (2026-12-12): slots face falls back to llama-server /slots when the
#   studio active-generations endpoint is absent (DESIGN 3.5 frozen wording); "source" records
#   the endpoints actually used. finding#11: temp files cleaned via trap EXIT.
set -uo pipefail
PORT="${1:-8080}"
KEYF="$HOME/.config/rpc/unsloth.key"
K=""
[ -f "$KEYF" ] && K=$(tr -d '[:space:]' < "$KEYF" 2>/dev/null)
MF=/tmp/_models_snapshot_models.json
SF=/tmp/_models_snapshot_slots.json
S2F=/tmp/_models_snapshot_slots2.json
trap 'rm -f "$MF" "$SF" "$S2F" 2>/dev/null' EXIT
if [ -n "$K" ]; then
  curl -s -m5 -H "Authorization: Bearer $K" "http://127.0.0.1:$PORT/v1/models" 2>/dev/null > "$MF"
  curl -s -m5 -H "Authorization: Bearer $K" "http://127.0.0.1:$PORT/api/inference/active-generations" 2>/dev/null > "$SF"
  curl -s -m5 -H "Authorization: Bearer $K" "http://127.0.0.1:$PORT/slots" 2>/dev/null > "$S2F"
else
  curl -s -m5 "http://127.0.0.1:$PORT/v1/models" 2>/dev/null > "$MF"
  curl -s -m5 "http://127.0.0.1:$PORT/api/inference/active-generations" 2>/dev/null > "$SF"
  curl -s -m5 "http://127.0.0.1:$PORT/slots" 2>/dev/null > "$S2F"
fi
python3 - "$PORT" <<'PY'
import base64, datetime, json, sys

port = sys.argv[1]


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None


m = load("/tmp/_models_snapshot_models.json")
s = load("/tmp/_models_snapshot_slots.json")
s2 = load("/tmp/_models_snapshot_slots2.json")
out = {
    "captured_at": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"),
    "station": "",
    "endpoint": "http://127.0.0.1:%s" % port,
    "status": "ok" if isinstance(m, dict) else "unknown",
    "models": [],
    "slots": {"total": 0, "busy": 0, "queue": 0},
    "source": "/v1/models",
}
if isinstance(m, dict):
    for x in (m.get("data") or []):
        out["models"].append({
            "id": x.get("id"),
            "loaded": bool(x.get("loaded", True)),
            "context_length": x.get("context_length"),
        })
# slots face: prefer studio active-generations; fall back to llama-server /slots (DESIGN 3.5)
slots_used = ""
if isinstance(s, dict):
    out["slots"] = {
        "total": int(s.get("parallel_slots") or 0),
        "busy": int(s.get("count") or 0),
        "queue": 0,
    }
    slots_used = "active-generations"
else:
    arr = None
    if isinstance(s2, list):
        arr = s2
    elif isinstance(s2, dict) and isinstance(s2.get("slots"), list):
        arr = s2["slots"]
    if isinstance(arr, list):
        busy = sum(1 for x in arr if isinstance(x, dict) and isinstance(x.get("state"), int) and x.get("state") != 0)
        out["slots"] = {"total": len(arr), "busy": busy, "queue": 0}
        slots_used = "slots"
if slots_used:
    out["source"] = "/v1/models+" + slots_used
print("MODELS_JSON_B64_START")
print(base64.b64encode(json.dumps(out, ensure_ascii=False).encode()).decode())
print("MODELS_JSON_B64_END")
PY
