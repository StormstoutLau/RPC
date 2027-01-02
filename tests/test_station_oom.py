"""O-196 收口：`stations` 门禁的 `oom` 子项（`llama-server@.service` 的 OOMScoreAdjust）注入用例。

覆盖 `ops/rpc_stations.py` 的：
  · `LLAMA_OOM_SCORE_ADJ`（真值单一定义点 = 1000）
  · `validate_station_oom`（纯函数：1000 ⇒ info+n=1；非 1000 ⇒ detail+n=1；None ⇒ warn+n=0）
  · `_HEALTH_CMD` 的 `===OOM===` 探针段 + `_parse_health_sections` 解析
  · `check_stations` 源码真的接了 `validate_station_oom`（结构护栏：防「有函数没人调」）

背景：2026-12-12 实测 llama-server(oom_score_adj=0) 触发全局 OOM 却存活、halogen 容器 flash_serve(500) 被杀
⇒ killer 杀错人。A 站 2026-12-14 已加 `OOMScoreAdjust=1000`；2027-01-02 收口实测 **B/C 缺**（= 0）⇒ 已补齐
三站一致，并落本判据锁三站（防再漂移）。
"""
import inspect
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "ops"))

import rpc_stations as S  # noqa: E402


def main() -> int:
    fails = []

    def chk(desc, cond, extra=""):
        print(("  ok   " if cond else "  FAIL ") + desc + (f"  {extra}" if extra and not cond else ""))
        if not cond:
            fails.append(desc)

    chk("① 真值常量 LLAMA_OOM_SCORE_ADJ == 1000（OOM 时优先杀触发者）",
        S.LLAMA_OOM_SCORE_ADJ == 1000, str(S.LLAMA_OOM_SCORE_ADJ))

    d, w, i, n = S.validate_station_oom("A", 1000)
    chk("② 正向：=1000 ⇒ 无 detail/warn、info 1 条、n=1",
        d == [] and w == [] and len(i) == 1 and n == 1, f"d={d} w={w} i={i} n={n}")

    d, w, i, n = S.validate_station_oom("B", 0)
    chk("③ 负向：=0（B/C 收口前的真实读数）⇒ detail 1 条（FAIL 级）、n=1",
        len(d) == 1 and w == [] and n == 1 and "OOMScoreAdjust=0" in d[0], f"d={d} w={w} n={n}")

    d, w, i, n = S.validate_station_oom("C", 500)
    chk("④ 负向：=500 ⇒ detail 且含基线 1000",
        len(d) == 1 and "1000" in d[0] and n == 1, str(d))

    d, w, i, n = S.validate_station_oom("A", None)
    chk("⑤ 探针缺失：None ⇒ warn「未取证」、n=0（判不了 ≠ 通过）",
        d == [] and len(w) == 1 and "未取证" in w[0] and n == 0, f"d={d} w={w} n={n}")

    chk("⑥ 探针段：STATION_CMD 含 `[oom]` + systemctl show llama-server@m27-q4ks -p OOMScoreAdjust",
        "[oom]" in S.STATION_CMD
        and "systemctl show llama-server@m27-q4ks.service -p OOMScoreAdjust" in S.STATION_CMD)

    sec = S._parse_sections("[oom]\nOOMScoreAdjust=1000\n[bproc]\n")
    chk("⑦ 解析：`[oom]` 段被 _parse_sections 收成 'OOMScoreAdjust=1000'",
        sec.get("oom") == "OOMScoreAdjust=1000", str(sec.get("oom")))
    chk("⑦b _parse_station_oom：1000 ⇒ 1000；空/坏 ⇒ None",
        S._parse_station_oom("OOMScoreAdjust=1000") == 1000
        and S._parse_station_oom("") is None and S._parse_station_oom("OOMScoreAdjust=abc") is None)

    src = inspect.getsource(S.check_stations)
    chk("⑧ 结构护栏：check_stations 真的调用 validate_station_oom + _parse_station_oom（防「有函数没人调」）",
        "validate_station_oom(" in src and "_parse_station_oom(live[st].get(\"oom\"))" in src)
    chk("⑨ 结构护栏：check_stations 的 note 含 `/oom{oom_checked}`（采样可直接读数）",
        "/oom{oom_checked}" in src)

    print(f"\nRESULT: {'ALL PASS' if not fails else str(len(fails)) + ' FAILED'}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
