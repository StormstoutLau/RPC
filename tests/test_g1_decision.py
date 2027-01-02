"""O-186「G1 四路决策（continue/fork/spawn/human）可机判判据」的注入用例 —— 永久护栏

覆盖 `ops/rpc_protocol.py` 的：
  · `resolve_g1_decision`（**纯函数**求值：三输入 → 四值 + rule）
  · `validate_g1_decisions`（卡面 `decision` 声明 ↔ 求值 **一致性**；只判一致，不判决策对错）
  · `check_g1_decision`（门禁：命中集为 0 ⇒ FAIL，防空判）
  · `CHECKS` 注册（`g1-decision` · quick=True）

规则（有序，阈值口径见 `spec/d6-agent-standard/G1-continue-spawn-decision.md`）：
  ① evidence_conflict ⇒ human (G1-H1)
  ② tool_fail_count ≥ 3 ⇒ human (G1-H2)
  ③ context_remaining_pct < 20 ⇒ spawn (G1-S1)
  ④ context_remaining_pct < 50 ⇒ fork (G1-F1)
  ⑤ tool_fail_count ≥ 1 ⇒ fork (G1-F2)
  ⑥ 否则 ⇒ continue (G1-C1)
"""
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "ops"))

import rpc_check as R  # noqa: E402
import rpc_protocol as P  # noqa: E402


def card(**kw):
    """造一张合成卡：`(label, frontmatter, body)`。"""
    body = kw.pop("_body", "")
    fm = {"proj": "x", "task": "t", "model": "m", "cli": "opencode", "readonly": "false", "timeout_s": "60"}
    fm.update(kw)
    return (f"<syn:{kw.get('decision')}>", fm, body)


def g1card(decision, pct, conflict, fails):
    return card(decision=decision, **{
        "g1-context-remaining-pct": str(pct),
        "g1-evidence-conflict": "true" if conflict else "false",
        "g1-tool-fail-count": str(fails),
    })


def main() -> int:
    fails = []

    def chk(desc, cond, extra=""):
        print(("  ok   " if cond else "  FAIL ") + desc + (f"  {extra}" if extra and not cond else ""))
        if not cond:
            fails.append(desc)

    res = R.resolve_g1_decision

    # ── 六条规则（每条命中一次 + rule 号）───────────────────────────────────
    chk("① 余量 60 / 无冲突 / 无失败 ⇒ continue (G1-C1)", res(60, False, 0) == ("continue", "G1-C1"), str(res(60, False, 0)))
    chk("② 余量 35 / 无冲突 / 无失败 ⇒ fork (G1-F1)", res(35, False, 0) == ("fork", "G1-F1"), str(res(35, False, 0)))
    chk("③ 余量 80 / 无冲突 / 失败 1 ⇒ fork (G1-F2)", res(80, False, 1) == ("fork", "G1-F2"), str(res(80, False, 1)))
    chk("④ 余量 10 / 无冲突 / 无失败 ⇒ spawn (G1-S1)", res(10, False, 0) == ("spawn", "G1-S1"), str(res(10, False, 0)))
    chk("⑤ 余量 90 / 证据冲突 ⇒ human (G1-H1)", res(90, True, 0) == ("human", "G1-H1"), str(res(90, True, 0)))
    chk("⑥ 余量 90 / 无冲突 / 失败 3 ⇒ human (G1-H2)", res(90, False, 3) == ("human", "G1-H2"), str(res(90, False, 3)))

    # ── 边界（阈值语义：<20 / <50 / ≥3 / ≥1）────────────────────────────────
    chk("⑦ 边界：余量 50 ⇒ continue（占用 50% 未过 rot 线）", res(50, False, 0) == ("continue", "G1-C1"))
    chk("⑧ 边界：余量 49 ⇒ fork (F1)", res(49, False, 0) == ("fork", "G1-F1"))
    chk("⑨ 边界：余量 20 ⇒ fork (F1)（不是 spawn）", res(20, False, 0) == ("fork", "G1-F1"))
    chk("⑩ 边界：余量 19 ⇒ spawn (S1)", res(19, False, 0) == ("spawn", "G1-S1"))
    chk("⑪ 边界：余量 0 ⇒ spawn（合法值）", res(0, False, 0) == ("spawn", "G1-S1"))
    chk("⑫ 边界：余量 100 ⇒ continue", res(100, False, 0) == ("continue", "G1-C1"))
    chk("⑬ 边界：失败 2 ⇒ fork (F2)（未到 human）", res(80, False, 2) == ("fork", "G1-F2"))
    chk("⑭ 优先级：证据冲突 + 余量 0 + 失败 9 ⇒ human (H1 最优先)", res(0, True, 9) == ("human", "G1-H1"))
    chk("⑮ 优先级：余量 10 + 失败 3 ⇒ human (H2 先于 S1)", res(10, False, 3) == ("human", "G1-H2"))
    chk("⑯ 优先级：余量 10 + 失败 1 ⇒ spawn (S1 先于 F2)", res(10, False, 1) == ("spawn", "G1-S1"))
    chk("⑰ 浮点余量可用（49.9 ⇒ fork）", res(49.9, False, 0) == ("fork", "G1-F1"))

    # ── 非法输入 ⇒ fail-closed 抛 BAD_G1_INPUT ─────────────────────────────
    for bad, desc in [
        ((-1, False, 0), "余量 -1"), ((101, False, 0), "余量 101"),
        (("60", False, 0), "余量字符串"), ((True, False, 0), "余量 bool"),
        ((60, 1, 0), "冲突非 bool"), ((60, "false", 0), "冲突字符串"),
        ((60, False, -1), "失败 -1"), ((60, False, 1.5), "失败浮点"), ((60, False, True), "失败 bool"),
    ]:
        try:
            res(*bad)
            chk(f"非法输入抛 BAD_G1_INPUT：{desc}", False, "未抛")
        except ValueError as e:
            chk(f"非法输入抛 BAD_G1_INPUT：{desc}", "BAD_G1_INPUT" in str(e), str(e))

    # ── validate_g1_decisions（纯函数：声明 ↔ 求值一致）─────────────────────
    f, st = R.validate_g1_decisions([card()])
    chk("⑱ 未声明 decision ⇒ 不触发（可选字段）", f == [] and st["declared"] == 0, f"f={f} st={st}")

    f, st = R.validate_g1_decisions([g1card("continue", 60, False, 0)])
    chk("⑲ 声明=求值（continue）⇒ 无 FAIL，declared=1 ok=1", f == [] and st["declared"] == 1 and st["ok"] == 1, f"f={f} st={st}")

    f, st = R.validate_g1_decisions([g1card("fork", 35, False, 1)])
    chk("⑳ 声明=求值（fork）⇒ 无 FAIL", f == [] and st["ok"] == 1, f"f={f}")

    f, st = R.validate_g1_decisions([g1card("continue", 35, False, 1)])
    chk("㉑ ★ 声明 continue 但求值 fork ⇒ FAIL（不一致，且消息含 rule）",
        len(f) == 1 and "不一致" in f[0] and "G1-F1" in f[0], str(f))

    f, _ = R.validate_g1_decisions([g1card("human", 90, False, 0)])
    chk("㉒ ★ 声明 human 但求值 continue ⇒ FAIL", len(f) == 1 and "不一致" in f[0], str(f))

    f, _ = R.validate_g1_decisions([card(decision="rewind", **{
        "g1-context-remaining-pct": "60", "g1-evidence-conflict": "false", "g1-tool-fail-count": "0"})])
    chk("㉓ decision 不在四值闭集 ⇒ FAIL", len(f) == 1 and "四值闭集" in f[0], str(f))

    f, _ = R.validate_g1_decisions([card(decision="continue")])
    chk("㉔ 声明 decision 但缺三输入 ⇒ FAIL（缺字段清单）", len(f) == 1 and "缺 G1 三输入" in f[0], str(f))

    f, _ = R.validate_g1_decisions([card(decision="continue", **{
        "g1-context-remaining-pct": "60", "g1-evidence-conflict": "maybe", "g1-tool-fail-count": "0"})])
    chk("㉕ 三输入非法（evidence-conflict=maybe）⇒ FAIL", len(f) == 1 and "BAD_G1_INPUT" in f[0], str(f))

    f, _ = R.validate_g1_decisions([card(decision="continue", **{
        "g1-context-remaining-pct": "60", "g1-evidence-conflict": "false", "g1-tool-fail-count": "abc"})])
    chk("㉖ 三输入非法（tool-fail-count=abc）⇒ FAIL", len(f) == 1 and "BAD_G1_INPUT" in f[0], str(f))

    f, _ = R.validate_g1_decisions([g1card("continue", 101, False, 0)])
    chk("㉗ 三输入非法（余量 101）⇒ FAIL", len(f) == 1 and "BAD_G1_INPUT" in f[0], str(f))

    # ── 空判护栏：声明 0 张 ⇒ check_g1_decision 必须 FAIL ────────────────────
    with tempfile.TemporaryDirectory() as td:
        # ⚠ `check_g1_decision` 定义在 `rpc_protocol`（`rpc_check` 只是 facade 引用）⇒ 必须改 **P** 的模块全局
        old_root, old_glob = P.ROOT, P.CARD_GLOB
        try:
            P.ROOT = Path(td)
            P.CARD_GLOB = "**/*.md"
            (Path(td) / "plain.md").write_text("---\nproj: x\ntask: t\n---\n正文\n", encoding="utf-8")
            st0, note0, det0 = R.check_g1_decision({})
            chk("㉘ ★ 命中集为 0 ⇒ FAIL（防退化空判 = 假绿）",
                st0 == "FAIL" and any("命中集为 0" in d for d in det0), f"st={st0} det={det0}")
        finally:
            P.ROOT, P.CARD_GLOB = old_root, old_glob

    # ── 结构护栏：判据真的接进了 CHECKS ────────────────────────────────────
    entry = next((c for c in R.CHECKS if c.get("id") == "g1-decision"), None)
    chk("㉙ CHECKS 内有 `g1-decision` 且 quick=True、fn=check_g1_decision",
        bool(entry) and entry.get("quick") is True and entry.get("fn") is R.check_g1_decision)

    # ── 真实基线：全仓卡跑一遍必须无 FAIL 且 declared ≥ 1 ────────────────────
    cards = []
    for p in sorted(ROOT.glob(R.CARD_GLOB)):
        if p.name.lower() == "readme.md":
            continue
        fm = R._card_frontmatter(p)
        if fm is None:
            continue
        cards.append((p.relative_to(ROOT).as_posix(), fm, p.read_text(encoding="utf-8", errors="replace")))
    f, st = R.validate_g1_decisions(cards)
    chk(f"㉚ 真实基线：{st['cards']} 张卡 · 声明 decision {st['declared']} 张 ⇒ 无 FAIL", f == [], str(f))
    chk("㉛ 真实基线：声明 decision ≥ 1 张（否则门禁会报命中集为 0）", st["declared"] >= 1, f"declared={st['declared']}")

    print(f"\nRESULT: {'ALL PASS' if not fails else str(len(fails)) + ' FAILED'}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
