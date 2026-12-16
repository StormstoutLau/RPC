#!/usr/bin/env python3
"""Compact capability A/B suite (deterministic scoring) for halogen checkpoints.

Usage: python3 capbench.py PORT OUT.jsonl [TAG]
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.request

PORT = int(sys.argv[1])
OUT = sys.argv[2]
TAG = sys.argv[3] if len(sys.argv) > 3 else str(PORT)


def ask(messages, max_tokens=512, thinking=False):
    body = {
        "model": "main",
        "messages": messages,
        "max_tokens": max_tokens,
        "temperature": 0,
        "stream": False,
        "chat_template_kwargs": {"enable_thinking": thinking},
    }
    req = urllib.request.Request(
        "http://127.0.0.1:%d/v1/chat/completions" % PORT,
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=300) as f:
        d = json.load(f)
    return time.time() - t0, d


def txt(d):
    return (d["choices"][0]["message"].get("content") or "").strip()


def num(expected):
    def score(s):
        s2 = s.replace(",", "").replace(" ", "")
        return (re.fullmatch(r"-?\d+(\.\d+)?", s2) is not None and float(s2) == expected), s[:120]
    return score


def exact(expected):
    def score(s):
        return expected.lower() in s.lower(), s[:120]
    return score


def lines_exact(n):
    def score(s):
        ls = [x for x in s.strip().splitlines() if x.strip()]
        ok = len(ls) == n and all(re.match(r"^\d+[\.\)]\s*\S", x) for x in ls)
        return ok, "lines=%d %r" % (len(ls), ls[:3])
    return score


def short_answer(max_chars):
    def score(s):
        body = s.strip().replace(" ", "")
        return 0 < len(body) <= max_chars, "len=%d" % len(body)
    return score


def json_fields(fields):
    def score(s):
        m = re.search(r"\{.*\}", s, re.S)
        if not m:
            return False, "no json"
        try:
            o = json.loads(m.group(0))
        except Exception as e:
            return False, "bad json: %s" % e
        ok = all(o.get(k) == v for k, v in fields.items())
        return ok, json.dumps(o, ensure_ascii=False)[:160]
    return score


def tool_call(s):
    m = re.search(r"\{.*\}", s, re.S)
    if not m:
        return False, "no json"
    try:
        o = json.loads(m.group(0))
    except Exception as e:
        return False, "bad json: %s" % e
    args = o.get("arguments") or {}
    ok = o.get("tool") == "get_weather" and str(args.get("city", "")).find("北京") >= 0 and bool(args.get("date"))
    return ok, json.dumps(o, ensure_ascii=False)[:160]


CODE_TESTS = {
    "add_digits": "assert add_digits(0)==0\nassert add_digits(12345)==15\nassert add_digits(909)==18\n",
    "normalize_spaces": "assert normalize_spaces('  a   b\\tc ')== 'a b c'\nassert normalize_spaces('x')=='x'\n",
    "top_k_frequent": "assert sorted(top_k_frequent([1,1,2,2,3],2))==[1,2]\nassert sorted(top_k_frequent([4],1))==[4]\nassert sorted(top_k_frequent([1,2,3,1,2,1],2))==[1,2]\n",
    "parse_duration": "assert parse_duration('1h30m')==90\nassert parse_duration('45m')==45\nassert parse_duration('2h')==120\nassert parse_duration('90s')==1\n",
}


def code_scorer(fn):
    def score(s):
        code = re.sub(r"^```(?:python)?\s*|\s*```$", "", s.strip(), flags=re.S)
        if "def " + fn not in code:
            return False, "no function"
        try:
            compile(code, "<gen>", "exec")
        except Exception as e:
            return False, "syntax: %s" % e
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "m.py")
            open(p, "w").write(code + "\n" + CODE_TESTS[fn])
            try:
                r = subprocess.run([sys.executable, p], timeout=20, capture_output=True, text=True)
            except subprocess.TimeoutExpired:
                return False, "timeout"
            return r.returncode == 0, (r.stderr or "ok")[-120:]
    return score


def facts(tokens, need):
    def score(s):
        hit = [t for t in tokens if t in s]
        return len(hit) >= need, "hit=%s" % hit
    return score


def needle(code, repeats=90):
    filler = ("这是系统日志的普通行，内容为常规巡检记录，不含任何特殊标记。\n")
    prompt = filler * repeats + "维护暗号：" + code + "，请记录。\n" + filler * repeats + "\n问题：上文中的维护暗号是什么？只输出暗号。"
    return prompt, exact(code)


def strict_json(fields):
    def score(s):
        try:
            o = json.loads(s)
        except Exception as e:
            return False, "bad json: %s" % e
        ok = isinstance(o, dict) and all(o.get(k) == v for k, v in fields.items()) and len(o) == len(fields)
        return ok, json.dumps(o, ensure_ascii=False)[:160]
    return score


CASES = []

def add(cid, prompt, scorer, max_tokens=512):
    CASES.append({"id": cid, "messages": [{"role": "user", "content": prompt}], "max_tokens": max_tokens, "scorer": scorer})

add("math-mul", "计算 17*23-19 的值。只输出数字。", num(372))
add("math-poly", "设 f(x)=3x^2-2x+1，求 f(4)。只输出数字。", num(41))
add("math-perm", "6 个人排成一列，甲不站在首位的排列数是多少？只输出数字。", num(600))
add("reason-rate", "3 个人 3 天做 3 个零件，那么 9 个人 9 天做多少个零件？只输出数字。", num(27))
add("if-lines", "输出恰好 5 行，每行以「1)」「2)」这样的编号开头，每行一个颜色名。不要输出任何别的文字。", lines_exact(5))
add("if-short", "用不超过 20 个字回答：什么是二分查找？", short_answer(20))
add("json-fields", '从下面文本提取字段，输出严格 JSON（不要 markdown 代码块）：姓名=张伟，年龄=34，城市=杭州。JSON 必须且只能含 name/age/city 三个键。', json_fields({"name": "张伟", "age": 34, "city": "杭州"}))
add("tool-call", '用户要查北京明天的天气。只输出一个 JSON 对象，形如 {"tool":"get_weather","arguments":{"city":"北京","date":"YYYY-MM-DD"}}。', tool_call)
add("code-add-digits", "只输出 Python 代码，不要解释：实现 def add_digits(n: int) -> int，返回十进制各位数字之和。", code_scorer("add_digits"), 1024)
add("code-normalize", "只输出 Python 代码，不要解释：实现 def normalize_spaces(s: str) -> str，把连续空白折叠为单个空格并去掉首尾空白。", code_scorer("normalize_spaces"), 1024)
p, sc = needle("BLUE-WHALE-731")
add("ctx-needle", p, sc)
add("summary-facts", "阅读下面材料，用 4 条要点总结，每条必须写到：日期 2026-03-14、影响时长 48 小时、处置动作 回滚、恢复比例 90%。\n\n2026-03-14 凌晨，主备切换演练中数据库连接池被打满，业务出现约 48 小时的间歇超时；团队当天先回滚了变更，随后分批扩容连接池并复测，最终 90% 的请求恢复到正常延迟，剩余部分在次日修复。", facts(["2026-03-14", "48", "回滚", "90%"], 4))
add("translate-terms", "把下面句子翻译成中文，译文必须包含「梯度下降」和「学习率」两个词：Stochastic gradient descent converges faster with a decaying learning rate.", facts(["梯度下降", "学习率"], 2), 256)
add("math-crt", "一个正整数除以 7 余 3，除以 5 余 2，求最小的这样的正整数。只输出数字。", num(17))
add("json-strict", '只输出一个 JSON 对象，不要代码块、不要任何解释：{"a":1,"b":[2,3],"c":"ok"}', strict_json({"a": 1, "b": [2, 3], "c": "ok"}), 128)
add("code-topk", "只输出 Python 代码，不要解释：实现 def top_k_frequent(nums: list[int], k: int) -> list[int]，返回出现次数最多的 k 个元素（顺序不限）。", code_scorer("top_k_frequent"), 1024)
add("code-parse", "只输出 Python 代码，不要解释：实现 def parse_duration(s: str) -> int，解析 '1h30m'/'45m'/'2h'/'90s' 并返回总分钟数（秒按整数分钟截断）。", code_scorer("parse_duration"), 1024)
p2, sc2 = needle("GREEN-COMET-407", 240)
add("ctx-needle-8k", p2, sc2, 256)
CASES.append({"id": "multi-turn", "messages": [], "max_tokens": 128, "scorer": exact("蓝鲸-731"), "multi": True})


def run_case(c):
    if c.get("multi"):
        msgs = [{"role": "user", "content": "记住暗号：蓝鲸-731。回复 OK 即可。"},
                {"role": "assistant", "content": "OK"},
                {"role": "user", "content": "我刚才给你的暗号是什么？只输出暗号。"}]
    else:
        msgs = c["messages"]
    dt, d = ask(msgs, c["max_tokens"])
    content = txt(d)
    usage = d.get("usage", {})
    passed, detail = c["scorer"](content)
    return {"id": c["id"], "tag": TAG, "elapsed": round(dt, 2),
            "completion_tokens": usage.get("completion_tokens", 0),
            "reasoning_tokens": (usage.get("completion_tokens_details") or {}).get("reasoning_tokens", 0),
            "passed": bool(passed), "detail": detail, "content": content[:1200]}


results = []
for c in CASES:
    r = run_case(c)
    results.append(r)
    print("%-20s %s  %.1fs  in=%s  %s" % (r["id"], "PASS" if r["passed"] else "FAIL", r["elapsed"], r["completion_tokens"], r["detail"]))

with open(OUT, "a", encoding="utf-8") as f:
    for r in results:
        f.write(json.dumps(r, ensure_ascii=False) + "\n")
print("score %d/%d -> %s" % (sum(1 for r in results if r["passed"]), len(results), OUT))
