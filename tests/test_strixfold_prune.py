"""B-5: StrixFold run 目录保留规则 + nodes.env 陈旧 C 节点清理的回归测试。"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "ops"))
sys.path.insert(0, str(ROOT / "tests"))
from _cluster_proxy import cluster_proxy  # noqa: E402

C = cluster_proxy()
fails = []


def chk(name, cond, extra=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("   " + str(extra) if extra else ""))
    if not cond:
        fails.append(name)


plan = getattr(C, "strixfold_prune_plan", None)
chk("strixfold_prune_plan 存在", callable(plan))
if callable(plan):
    names = [f"20261216T10{i:02d}00Z" for i in range(12)]
    kept, pruned = plan(names, keep=10, latest=names[-1])
    chk("保留最新 10 个", len(kept) == 10 and pruned == list(reversed(sorted(names[:2]))), (len(kept), pruned))
    kept, pruned = plan(names, keep=10, latest=names[0])
    chk("latest 指向旧目录也保留", names[0] in kept and len(kept) == 11 and len(pruned) == 1, kept)
    kept, pruned = plan(names + ["latest", "bogus", "../etc"], keep=1, latest="")
    chk("非法名字忽略 & keep=1", kept == [names[-1]] and len(pruned) == 11, kept)
    chk("过滤后缀 newest 排序正确（新→旧）", plan(names)[0][0] == names[-1], plan(names)[0][0])

env = (ROOT / "ops" / "nodes.env").read_text(encoding="utf-8")
rpc_line = " ".join(ln for ln in env.splitlines() if ln.startswith("RPC_NODES="))
chk("nodes.env RPC_NODES 不再声明 C 陈旧节点 10.10.11.3", "10.10.11.3" not in rpc_line, rpc_line)
chk("nodes.env 保留 A 节点 10.10.10.1:50052 & RPC_USER", "10.10.10.1:50052" in env and "RPC_USER=scott-lau" in env)

print("\nRESULT: " + ("PASS" if not fails else f"FAIL ({len(fails)} 项)") +
      " · 失败: " + (", ".join(fails) if fails else "无"))
sys.exit(0 if not fails else 1)
