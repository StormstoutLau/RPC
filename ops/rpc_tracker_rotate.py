#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""上游 TRACKER 冷热机制：阈值体检 + §5 变更日志自动轮转（2026-12-15）。

为什么单列：TRACKER 是长线活文档（v4.0 起热表 ≤40 KB、§5 ≤10 行），体量靠……
"每次更新时人工记着轮转"必然会忘；本脚本把**阈值**做成可执行检查，并把 §5 的
溢出轮转做成**幂等、只追加**的动作：
    · 热表 = spec/upstream-tracker/TRACKER.md
    · 冷档 = archive/upstream-tracker/CHANGELOG-<YYYY>.md（§5 剪出的旧行；只追加）

用法:
    py -3 ops/rpc_tracker_rotate.py --check            # 体检（默认动作）；硬超限 exit 1
    py -3 ops/rpc_tracker_rotate.py --rotate           # 预演：打印要剪出哪些 §5 行
    py -3 ops/rpc_tracker_rotate.py --rotate --go      # 执行：剪出 → 追加冷档 → 重写热表
    py -3 ops/rpc_tracker_rotate.py --check --json     # 机读
    --file / --cold-dir 可指向副本（自测用）

纪律（阈值单一真值在这里；TRACKER.md §0.2 的表格是给读者看的抄本，改这里要同步改那里）：
    · 热表字节:   WARN ≥ 32 KB · HARD > 40 KB（必须轮转）
    · §5 数据行:  WARN > 8 行  · HARD > 10 行（超出由 --rotate 剪最旧行）
    · 单节（###）: WARN ≥ 5 KB  · HARD > 8 KB（§1.x 旧条目移冷 / 人工）
    · 冷档单文件: WARN > 2 MB（建议拆年 / 拆快照）
    · 复核时效:   最新 §5 日期距今 >14 天 WARN · >30 天 FAIL（提醒核对上游）

退出码：0 = 无 HARD 违规（可有 WARN）；1 = 有 HARD 违规；2 = 输入错误（文件缺失等）。
纯本地、不联网、不改 archive 以外任何文件。
"""
import argparse
import datetime
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOT_DEFAULT = ROOT / "spec" / "upstream-tracker" / "TRACKER.md"
COLD_DIR_DEFAULT = ROOT / "archive" / "upstream-tracker"

# ── 阈值（单一真值；改这里须同步 TRACKER.md §0.2 表）────────────────────
WARN_HOT_BYTES = 32 * 1024
MAX_HOT_BYTES = 40 * 1024
WARN_CHANGELOG_ROWS = 8
MAX_CHANGELOG_ROWS = 10
WARN_SECTION_BYTES = 5120
MAX_SECTION_BYTES = 8192
MAX_COLD_BYTES = 2 * 1024 * 1024
WARN_REVIEW_DAYS = 14
MAX_REVIEW_DAYS = 30

SEC_CHANGELOG = "## 5. 变更日志"
ROW_DATE = re.compile(r"^\|\s*(\d{4}-\d{2}-\d{2})\s*\|")
SEC_HEAD = re.compile(r"^#{2,3} ")


def _bytes(text: str) -> int:
    return len(text.encode("utf-8"))


def sections(lines):
    """[(heading, start_idx, end_idx)]，按 `## `/`### ` 标题切块（end 不含）。"""
    out = []
    starts = [i for i, ln in enumerate(lines) if SEC_HEAD.match(ln)]
    for k, i in enumerate(starts):
        j = starts[k + 1] if k + 1 < len(starts) else len(lines)
        out.append((lines[i].strip(), i, j))
    return out


def changelog_span(lines):
    """返回 (sec_start, sec_end, row_indexes)。找不到 §5 返回 None。"""
    start = None
    for i, ln in enumerate(lines):
        if ln.startswith(SEC_CHANGELOG):
            start = i
            break
    if start is None:
        return None
    end = len(lines)
    for j in range(start + 1, len(lines)):
        if lines[j].startswith("## "):
            end = j
            break
    rows = [i for i in range(start + 1, end) if ROW_DATE.match(lines[i])]
    return start, end, rows


def row_date(line: str) -> str:
    m = ROW_DATE.match(line)
    return m.group(1) if m else ""


def latest_date(lines):
    sp = changelog_span(lines)
    if not sp:
        return None
    ds = [row_date(lines[i]) for i in sp[2]]
    return max(ds) if ds else None


def audit(hot: Path, cold_dir: Path, today=None):
    """返回 (findings, stats)；findings=[(level, id, msg)]，level∈PASS/WARN/FAIL。"""
    today = today or datetime.date.today()
    if not hot.exists():
        return [("FAIL", "hot-missing", f"热表不存在: {hot}")], {}
    raw = hot.read_bytes()
    text = raw.decode("utf-8")
    lines = text.splitlines()
    findings = []
    stats = {"hot_bytes": len(raw), "hot_lines": len(lines)}

    # 1) 热表字节
    if len(raw) > MAX_HOT_BYTES:
        findings.append(("FAIL", "hot-bytes",
                         f"热表 {len(raw)} B > 硬阈值 {MAX_HOT_BYTES} B (40 KB) ⇒ 本次必须轮转"))
    elif len(raw) >= WARN_HOT_BYTES:
        findings.append(("WARN", "hot-bytes",
                         f"热表 {len(raw)} B ≥ 软阈值 {WARN_HOT_BYTES} B (32 KB) ⇒ 准备轮转"))
    else:
        findings.append(("PASS", "hot-bytes",
                         f"热表 {len(raw)} B ({len(raw) / 1024:.1f} KB) ≤ {WARN_HOT_BYTES // 1024} KB 软阈值"))

    # 2) §5 行数
    sp = changelog_span(lines)
    if not sp:
        findings.append(("FAIL", "changelog", "找不到 `## 5. 变更日志` 节"))
        n_rows = 0
    else:
        n_rows = len(sp[2])
        if n_rows > MAX_CHANGELOG_ROWS:
            findings.append(("FAIL", "changelog-rows",
                             f"§5 变更日志 {n_rows} 行 > 硬阈值 {MAX_CHANGELOG_ROWS} 行 ⇒ 跑 `--rotate --go`"))
        elif n_rows > WARN_CHANGELOG_ROWS:
            findings.append(("WARN", "changelog-rows",
                             f"§5 变更日志 {n_rows} 行 > 软阈值 {WARN_CHANGELOG_ROWS} 行 ⇒ 下次更新前轮转"))
        else:
            findings.append(("PASS", "changelog-rows", f"§5 变更日志 {n_rows}/{MAX_CHANGELOG_ROWS} 行"))
    stats["changelog_rows"] = n_rows

    # 3) 单节大小（系 ### 块，含标题行）
    big = []
    for head, s, e in sections(lines):
        if not head.startswith("### "):
            continue
        sz = _bytes("\n".join(lines[s:e]))
        if sz > MAX_SECTION_BYTES:
            findings.append(("FAIL", "section-bytes",
                             f"`{head[:46]}` {sz} B > {MAX_SECTION_BYTES} B ⇒ 旧条目移冷 / 人工轮转"))
        elif sz >= WARN_SECTION_BYTES:
            findings.append(("WARN", "section-bytes",
                             f"`{head[:46]}` {sz} B ≥ {WARN_SECTION_BYTES} B ⇒ 考虑把旧条目移冷"))
        big.append((sz, head))
    big.sort(reverse=True)
    stats["largest_sections"] = [{"bytes": s, "head": h[:70]} for s, h in big[:4]]

    # 4) 冷档体积
    cold_files = []
    if cold_dir.is_dir():
        for p in sorted(cold_dir.glob("*.md")):
            n = p.stat().st_size
            cold_files.append({"name": p.name, "bytes": n})
            if n > MAX_COLD_BYTES:
                findings.append(("WARN", "cold-bytes",
                                 f"冷档 `{p.name}` {n} B > {MAX_COLD_BYTES} B ⇒ 建议按年/快照拆分"))
    stats["cold_files"] = cold_files

    # 5) 复核时效
    ld = latest_date(lines)
    stats["latest_changelog_date"] = ld
    if ld:
        try:
            days = (today - datetime.date.fromisoformat(ld)).days
            stats["review_age_days"] = days
            if days > MAX_REVIEW_DAYS:
                findings.append(("FAIL", "stale-review",
                                 f"§5 最新日期 {ld} 距今 {days} 天 > {MAX_REVIEW_DAYS} ⇒ 必须复核上游"))
            elif days > WARN_REVIEW_DAYS:
                findings.append(("WARN", "stale-review",
                                 f"§5 最新日期 {ld} 距今 {days} 天 > {WARN_REVIEW_DAYS} ⇒ 该复核上游了"))
            else:
                findings.append(("PASS", "stale-review", f"§5 最新日期 {ld}（{days} 天前）"))
        except ValueError:
            findings.append(("WARN", "stale-review", f"§5 最新日期无法解析: {ld}"))
    else:
        findings.append(("WARN", "stale-review", "§5 无数据行"))
    return findings, stats


def plan_rotation(lines):
    """返回 (keep_rows_idx, evict_rows_idx) —— 按日期降序稳定取最新 MAX 行，其余剪出。"""
    sp = changelog_span(lines)
    if not sp:
        return [], []
    rows = sp[2]
    # 稳定排序：日期降序，同日期保持原相对顺序
    order = sorted(range(len(rows)), key=lambda k: (row_date(lines[rows[k]]), -k), reverse=True)
    keep = {rows[k] for k in order[:MAX_CHANGELOG_ROWS]}
    keep_idx = [i for i in rows if i in keep]
    evict_idx = [i for i in rows if i not in keep]
    return keep_idx, evict_idx


def _cold_header(year):
    return (f"# TRACKER 变更日志冷档（{year}）\n\n"
            "> 由 `ops/rpc_tracker_rotate.py` 从 `spec/upstream-tracker/TRACKER.md` §5 轮转出来的行；"
            "只追加不改写。\n\n| 日期 | 操作 | 内容 |\n|---|---|---|\n")


def write_rotation(hot: Path, cold_dir: Path, go: bool):
    raw = hot.read_text(encoding="utf-8")
    lines = raw.splitlines()
    keep_idx, evict_idx = plan_rotation(lines)
    print(f"[rotate] §5 数据行 {len(keep_idx) + len(evict_idx)} 行 → 保留 {len(keep_idx)} / 剪出 {len(evict_idx)}"
          + ("" if go else "（预演，加 --go 执行）"))
    if not evict_idx:
        print("[rotate] 无需轮转（§5 ≤ 10 行）")
        return 0
    evict = sorted((lines[i] for i in evict_idx), key=lambda x: (row_date(x), x))
    for ln in evict:
        print("  剪出:", ln[:110])
    if not go:
        return 0

    cold_dir.mkdir(parents=True, exist_ok=True)
    # 按年写入冷档（先按年分组，年内按日期升序追加）
    by_year = {}
    for ln in evict:
        by_year.setdefault(row_date(ln)[:4], []).append(ln)
    for year, rows in sorted(by_year.items()):
        cp = cold_dir / f"CHANGELOG-{year}.md"
        if cp.exists():
            ctext = cp.read_text(encoding="utf-8")
        else:
            ctext = _cold_header(year)
        existing = {ln for ln in ctext.splitlines() if ROW_DATE.match(ln)}
        add = [r for r in rows if r not in existing]
        if add:
            if not ctext.endswith("\n"):
                ctext += "\n"
            ctext += "\n".join(add) + "\n"
            cp.write_text(ctext, encoding="utf-8", newline="\n")
        print(f"  → {cp.relative_to(ROOT)} 追加 {len(add)} 行（去重跳过 {len(rows) - len(add)}）")

    # 重写热表：删除被剪出的行，并把 §5 数据行按日期降序（稳定）排好
    sp = changelog_span(lines)
    start, end = sp[0], sp[1]
    block = lines[start:end]
    data_idx = {i: lines[i] for i in sp[2]}
    kept_sorted = [lines[i] for i in keep_idx]
    # 找到 section 内第一条数据行位置与最后一条数据行位置，用排序后的 keep 行替换该区间
    if sp[2]:
        first_pos = sp[2][0] - start
        last_pos = sp[2][-1] - start
        new_block = block[:first_pos] + kept_sorted + block[last_pos + 1:]
        new_lines = lines[:start] + new_block + lines[end:]
        out = "\n".join(new_lines) + ("\n" if raw.endswith("\n") else "")
        hot.write_text(out, encoding="utf-8", newline="\n")
        print(f"  → {hot.relative_to(ROOT)} 重写（§5 保留 {len(kept_sorted)} 行）")
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description="TRACKER 冷热机制体检 + §5 自动轮转")
    ap.add_argument("--check", action="store_true", help="体检（默认）：阈值 + 时效；有 HARD 违规 exit 1")
    ap.add_argument("--rotate", action="store_true", help="§5 溢出轮转（默认预演；--go 才写文件）")
    ap.add_argument("--go", action="store_true", help="与 --rotate 连用：真正写冷档并重写热表")
    ap.add_argument("--json", action="store_true", help="JSON 输出（--check）")
    ap.add_argument("--file", default=str(HOT_DEFAULT), help="热表路径（自测用）")
    ap.add_argument("--cold-dir", default=str(COLD_DIR_DEFAULT), help="冷档目录（自测用）")
    a = ap.parse_args(argv)
    hot, cold_dir = Path(a.file), Path(a.cold_dir)

    if a.rotate:
        if not hot.exists():
            print(f"[rotate] 文件不存在: {hot}", file=sys.stderr)
            return 2
        return write_rotation(hot, cold_dir, a.go)

    findings, stats = audit(hot, cold_dir)
    hard = [f for f in findings if f[0] == "FAIL"]
    if a.json:
        print(json.dumps({"ok": not hard, "findings": [
            {"level": lv, "id": i, "msg": m} for lv, i, m in findings], "stats": stats},
            ensure_ascii=False, indent=2))
    else:
        print(f"tracker 冷热体检 · {hot.name} ({stats.get('hot_bytes', 0)} B)")
        for lv, i, m in findings:
            icon = {"PASS": "✓", "WARN": "▲", "FAIL": "✕"}[lv]
            print(f"  [{lv:4}] {icon} {i:<16} {m}")
        print(f"\n结论: {'FAIL' if hard else 'PASS'} · 硬违规 {len(hard)} / WARN {sum(1 for f in findings if f[0] == 'WARN')}")
        if hard:
            print("处置: §5 溢出 → `py -3 ops/rpc_tracker_rotate.py --rotate --go`；"
                  "单节/总字节超限 → 按 TRACKER.md §0.2 把旧条目移冷")
    return 1 if hard else 0


if __name__ == "__main__":
    sys.exit(main())
