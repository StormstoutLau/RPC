#!/bin/bash
# _models_snapshot.sh - probe engine runtime state (O-190 PERM-4). Usage: bash _models_snapshot.sh <port>
# Output: MODELS_JSON_B64_START / <base64 json> / MODELS_JSON_B64_END
# NOTE: ASCII only (no non-ASCII comment) - avoids BOM/concat pitfalls inherited across scp/ssh.
set -uo pipefail
PORT="${1:-8080}"
KEYF="$HOME/.config/rpc/unsloth.key"
K=""
[ -f "$KEYF" ] && K=$(tr -d '[:space:]' < "$KEYF" 2>/dev/null)
MODELS=""
SLOTS=""
if [ -n "$K" ]; then
  MODELS=$(curl -s -m5 -H "Authorization: Bearer $K" "http://127.0.0.1:$PORT/v1/models" 2>/dev/null)
  SLOTS=$(curl -s -m5 -H "Authorization: Bearer $K" "http://127.0.0.1:$PORT/api/inference/active-generations" 2>/dev/null)
else
  MODELS=$(curl -s -m5 "http://127.0.0.1:$PORT/v1/models" 2>/dev/null)
  SLOTS=$(curl -s -m5 "http://127.0.0.1:$PORT/api/inference/active-generations" 2>/dev/null)
fi
printf '%s' "$MODELS" > /tmp/_models_snapshot_models.json
printf '%s' "$SLOTS" > /tmp/_models_snapshot_slots.json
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
out = {
    "captured_at": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"),
    "station": "",
    "endpoint": "http://127.0.0.1:%s" % port,
    "status": "ok" if isinstance(m, dict) else "unknown",
    "models": [],
    "slots": {"total": 0, "busy": 0, "queue": 0},
    "source": "/v1/models+active-generations",
}
if isinstance(m, dict):
    for x in (m.get("data") or []):
        out["models"].append({
            "id": x.get("id"),
            "loaded": bool(x.get("loaded", True)),
            "context_length": x.get("context_length"),
        })
if isinstance(s, dict):
    out["slots"] = {
        "total": int(s.get("parallel_slots") or 0),
        "busy": int(s.get("count") or 0),
        "queue": 0,
    }
print("MODELS_JSON_B64_START")
print(base64.b64encode(json.dumps(out, ensure_ascii=False).encode()).decode())
print("MODELS_JSON_B64_END")
PY
