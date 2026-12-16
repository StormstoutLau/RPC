"""StrixFold 互斥护栏的静态契约（ADR-0019 D6/B-3）。

判据（都是"改回去就出事"的形态）：
  1. infer-load 在**任何 pkill/旧实例清理之前**检测 StrixFold pair 进程并 fail-closed（exit 9）；
  2. load-gate 检测 pair 进程并在算术四规则之前 ABORT（fail-closed），且保留既有规则/输出主行；
  3. 两份站的脚本都在（仓库快照）；真机实跑见 B-3 验收记录。
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INFER = ROOT / "ops" / "station-bin" / "infer-load"
GATE = ROOT / "ops" / "station-bin" / "load-gate"
PROC_PAT = "tensorfold-nati|tf-dsv41-lanes|tf-dsv41-layer"


def main() -> int:
    fails = []

    def chk(desc, cond, hint=""):
        print(("  ok   " if cond else "  FAIL ") + desc)
        if not cond:
            fails.append(f"{desc} ⇒ {hint}")

    load = INFER.read_text(encoding="utf-8", errors="replace")
    gate = GATE.read_text(encoding="utf-8", errors="replace")

    # 1) infer-load：guard 位于 pkill/旧实例清理之前
    i_guard = load.find(PROC_PAT)
    i_pkill_marker = load.find('停旧实例 (llama/vllm/unsloth/ds4)')
    chk("infer-load 含 StrixFold 进程检测（三 comm 名）", i_guard != -1, "缺 pgrep 检测链路")
    chk("infer-load guard 早于旧实例清理段", i_guard != -1 and i_pkill_marker != -1 and i_guard < i_pkill_marker,
        "guard 必须放在 pkill/停旧实例之前，否则会先杀旧服务")
    guard_block = load[i_guard - 400:i_guard + 600] if i_guard != -1 else ""
    chk("infer-load guard fail-closed（exit 9 + 未改动提示）",
        "exit 9" in guard_block and "fail-closed" in guard_block,
        "缺 exit 9/fail-closed 文案 ⇒ 失败会继续走 pkill/加载路径")
    chk("infer-load guard 指引 cluster.py unload",
        "cluster.py unload --alias deepseek-v4-flash-1214" in guard_block,
        "用户需明确出路")

    # 2) load-gate：pair 检测 + ABORT 在算术规则前
    chk("load-gate 含 StrixFold 进程检测", PROC_PAT in gate, "缺 pair 检测")
    i_g = gate.find("StrixFold pair 运行中")
    i_arith = gate.find("加法超限")
    chk("load-gate pair ABORT 先于四规则算术",
        i_g != -1 and i_arith != -1 and i_g < i_arith,
        "fail-closed 必须在 used/avail 算术之前")
    chk("load-gate 保留既有报告头格式",
        "need=${NEED}G avail=" in gate and "existing_rss=" in gate and "docker=" in gate,
        "改坏既有输出主行会破坏下游解析")
    chk("load-gate 仍为 set +e 豁免形态（壳严格门禁允许）",
        re.search(r"^\s*set \+e\s*$", gate, re.M) is not None,
        "被改成 set -e 会改变报告型门禁语义")

    if fails:
        print("FAIL:")
        for x in fails:
            print("  - " + x)
        print(f"RESULT: {len(fails)} FAIL")
        return 1
    print("RESULT: ALL PASS (4 checks groups)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
