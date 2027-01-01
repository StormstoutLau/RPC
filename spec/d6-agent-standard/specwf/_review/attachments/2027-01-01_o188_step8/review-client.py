import json
import sys
import urllib.request

sys_path, user_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
sys_txt = open(sys_path, encoding="utf-8").read()
usr_txt = open(user_path, encoding="utf-8").read()

payload = {
    "model": "halogen-qwen3.8-flash-next",
    "messages": [
        {"role": "system", "content": sys_txt},
        {"role": "user", "content": usr_txt},
    ],
    "temperature": 0,
    "max_tokens": 8000,
    "stream": False,
}
req = urllib.request.Request(
    "http://127.0.0.1:8080/v1/chat/completions",
    data=json.dumps(payload).encode("utf-8"),
    headers={"Content-Type": "application/json"},
)
try:
    with urllib.request.urlopen(req, timeout=600) as r:
        raw = r.read().decode("utf-8")
except Exception as e:
    print("HTTP_ERROR", type(e).__name__, str(e)[:400])
    if hasattr(e, "read"):
        try:
            print("BODY", e.read().decode("utf-8", "replace")[:800])
        except Exception:
            pass
    sys.exit(2)

data = json.loads(raw)
msg = data["choices"][0]["message"]["content"]
open(out_path, "w", encoding="utf-8").write(msg)
print("OK usage=", data.get("usage"), "len=", len(msg))
