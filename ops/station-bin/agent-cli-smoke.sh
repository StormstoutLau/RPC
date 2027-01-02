#!/usr/bin/env bash
# ============================================================================
# agent-cli-smoke.sh — agent CLI 冒烟测试 (主控站 Git Bash 发起)
# 目的: 验证 C/B/A 三站各自的 claude + opencode, 及主控站 ssh 调度链路
# 调用形式 (2026-09-02 实测定版, 勿改):
#   claude:    timeout N claude -p '<prompt>' < /dev/null   (stdin 必须显式关闭)
#   opencode:  echo '<prompt>' | timeout N opencode run -m <provider/model>
#              (1.18.25 位置参数形式挂死, 只能用 stdin 管道形式 —— 位置参数另有一段**观测**(非判据),
#               2026-09-16 由负向断言降级, 理由见下方 G10 段注释)
# 模型 id: provider 统一为 `local`, 即 local/<flavor>；现行可用 `local/m27-q4ks` / `local/qwen3.8-flash-next`
#   / `local/qwen4-35b-a3b` / `local/main`（旧 `local/nemotron`、`local/gpt-oss` 已于 O-200 随模型退役删除）
# 前置: 各站模型已加载 (三站现役本地 GGUF 示例: m27-q4ks); 未加载时报 SKIP 不算 FAIL
# 用法: bash agent-cli-smoke.sh          # 全量
#       bash agent-cli-smoke.sh B        # 仅 B 站
#       bash agent-cli-smoke.sh A        # 仅 A 站
#       bash agent-cli-smoke.sh C        # 仅 C 站
# 退出码: 0 = 全 PASS/SKIP; 1 = 有 FAIL
# ssh/scp 纪律 (2026-09-22 统一): 每个 ssh/scp 调用点都必须带 `-o BatchMode=yes`（并显式给
#   `-o ConnectTimeout=`）。理由: 认证异常时 OpenSSH 会**弹口令阻塞等 stdin** ⇒ 表现为"卡住"而非
#   "失败"（实测挂起 >90s）。本脚本的 heredoc 形态尤其要紧 —— 它的 stdin **正被 heredoc 占用**，
#   无 tty 时 OpenSSH 会从 stdin 取口令 ⇒ 比"挂住"更隐蔽。守卫见 _fm_golden_test.ps1 的文本扫描断言。
# ============================================================================
set -u
SCOPE="${1:-ALL}"
PASS=0; FAIL=0; SKIP=0; INFO=0
P='reply with exactly: OK'

report() { # name status detail
  printf '%-22s %-6s %s\n' "$1" "$2" "$3"
  case "$2" in PASS) PASS=$((PASS+1));; FAIL) FAIL=$((FAIL+1));; SKIP) SKIP=$((SKIP+1));; INFO) INFO=$((INFO+1));; esac
}

# O-177 #9（2026-10-30）：身份与地址不再写死。默认值与原行为**逐字一致**，可被环境变量覆盖。
RPC_USER="${RPC_USER:-$(id -un)}"
HOST_A="${HOST_A:-${RPC_USER}@scott-lau-NEX.local}"
HOST_B="${HOST_B:-${RPC_USER}@scott-lau-GTR-Pro.local}"
HOST_C="${HOST_C:-${RPC_USER}@192.168.10.37}"

# ---------------------------------------------------------------- B 站
if [ "$SCOPE" = "ALL" ] || [ "$SCOPE" = "B" ]; then
  LOADED=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_B" "pgrep -c -f llama-server" 2>/dev/null || echo 0)
  if [ "${LOADED:-0}" -lt 1 ]; then
    report B-backend SKIP "llama-server 未运行, 先 infer-load m27-q4ks"
  else
    # B-claude: 站上 claude -p 形态（模型由站上 claude 配置决定；冷缓存预填可能较慢）
    OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_B" 'bash -s' <<'REMOTE' 2>/dev/null
cd /tmp
out=/tmp/smoke-claude-$$.out
s=$(date +%s)
timeout 420 claude -p 'reply with exactly: OK' < /dev/null > "$out" 2>/dev/null
code=$?
e=$(date +%s)
echo "EXIT=$code DUR=$((e-s))s OUT=$(cat "$out" | head -1)"
rm -f "$out"
REMOTE
)
    if echo "$OUT" | grep -q 'EXIT=0 DUR=.* OUT=OK'; then
      report B-claude PASS "$OUT"
    else
      report B-claude FAIL "$OUT"
    fi
    # B-opencode: local/m27-q4ks (直连本机引擎), stdin 管道形式
    OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_B" 'bash -s' <<'REMOTE' 2>/dev/null
cd /tmp
out=$(echo 'reply with exactly: OK' | timeout 180 opencode run -m local/m27-q4ks 2>/dev/null | tail -1)
echo "OUT=$out"
REMOTE
)
    if echo "$OUT" | grep -q 'OUT=OK'; then
      report B-opencode PASS "$OUT"
    else
      report B-opencode FAIL "$OUT (stdin 管道形式; 位置参数形式是已知 bug)"
    fi
  fi
fi

# ---------------------------------------------------------------- A 站
if [ "$SCOPE" = "ALL" ] || [ "$SCOPE" = "A" ]; then
  : # HOST_A 见文件头（O-177 #9）
  LOADED=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_A" "pgrep -c -f llama-server" 2>/dev/null || echo 0)
  if [ "${LOADED:-0}" -lt 1 ]; then
    report A-backend SKIP "llama-server 未运行, 先 infer-load m27-q4ks"
  else
    # A-claude: 直连 A 本机 llama-server(8080), 快
    OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_A" 'bash -s' <<'REMOTE' 2>/dev/null
cd /tmp
out=/tmp/smoke-claude-$$.out
s=$(date +%s)
timeout 240 claude -p 'reply with exactly: OK' < /dev/null > "$out" 2>/dev/null
code=$?
e=$(date +%s)
echo "EXIT=$code DUR=$((e-s))s OUT=$(cat "$out" | head -1)"
rm -f "$out"
REMOTE
)
    if echo "$OUT" | grep -q 'EXIT=0 DUR=.* OUT=OK'; then
      report A-claude PASS "$OUT"
    else
      report A-claude FAIL "$OUT"
    fi
    # A-opencode: local/m27-q4ks (直连 A 本机引擎)
    OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_A" 'bash -s' <<'REMOTE' 2>/dev/null
cd /tmp
out=$(echo 'reply with exactly: OK' | timeout 180 opencode run -m local/m27-q4ks 2>/dev/null | tail -1)
echo "OUT=$out"
REMOTE
)
    if echo "$OUT" | grep -q 'OUT=OK'; then
      report A-opencode PASS "$OUT"
    else
      report A-opencode FAIL "$OUT"
    fi
  fi
fi

# ---------------------------------------------------------------- C 站
if [ "$SCOPE" = "ALL" ] || [ "$SCOPE" = "C" ]; then
  : # HOST_C 见文件头（O-177 #9）
  LOADED=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_C" "pgrep -c -f llama-server" 2>/dev/null || echo 0)
  if [ "${LOADED:-0}" -lt 1 ]; then
    report C-backend SKIP "llama-server 未运行, 先 cluster.py load m27-q4ks-c"
  else
    # C-claude: 直连 C 本机 llama-server(8080), 同 A 形态
    OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_C" 'bash -s' <<'REMOTE' 2>/dev/null
cd /tmp
out=/tmp/smoke-claude-$$.out
s=$(date +%s)
timeout 240 claude -p 'reply with exactly: OK' < /dev/null > "$out" 2>/dev/null
code=$?
e=$(date +%s)
echo "EXIT=$code DUR=$((e-s))s OUT=$(cat "$out" | head -1)"
rm -f "$out"
REMOTE
)
    if echo "$OUT" | grep -q 'EXIT=0 DUR=.* OUT=OK'; then
      report C-claude PASS "$OUT"
    else
      report C-claude FAIL "$OUT"
    fi
    # C-opencode: local/m27-q4ks (直连本机引擎), stdin 管道形式
    OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_C" 'bash -s' <<'REMOTE' 2>/dev/null
cd /tmp
out=$(echo 'reply with exactly: OK' | timeout 180 opencode run -m local/m27-q4ks 2>/dev/null | tail -1)
echo "OUT=$out"
REMOTE
)
    if echo "$OUT" | grep -q 'OUT=OK'; then
      report C-opencode PASS "$OUT"
    else
      report C-opencode FAIL "$OUT"
    fi
  fi
fi

# ------------------------------------------------- G10 位置参数"观测"（2026-09-16 由断言降级）
# 原设计是"期望失败"型负向断言（位置参数**不该**返回 OK）；现降级为**观测，不判 PASS/FAIL**。
# 降级理由（2026-09-16 重评，三条，均为实测/文档证据）：
#   ① **证据冲突**：2026-09-14 复测位置参数 4/4 成功（仅"间歇性慢"），与本轮"位置参数无输出"
#      相反 ⇒ 该断言描述的不是确定行为；按纪律"不可把间歇现象断言为确定行为"。
#   ② **探针区分不了"挂死"与"慢"**：用例是 `timeout 25` + 尾部取值，模型慢即被算作"仍挂死"
#      ⇒ 会给出假 PASS（把"慢"当"挂死"读）。
#   ③ **官方 CLI 参考里位置参数是常规用法之一** ⇒ 它"能跑"不必然是 bug 修复，原 FAIL 文案
#      （"上游行为已变"）会误导。
# 真正的契约由**正向**守护：wrapper 一律走 stdin 管道（本脚本 A/B/C 的 opencode 用例 +
# CHECKLIST BP-3 静态断言 `opencode run -m ... < .prompt.txt`），与位置参数是否可用无关。
# 保留观测的价值：升级窗口人工比对"耗时/结果"与历史记录，作为行为变更的线索。
if [ "$SCOPE" = "ALL" ] || [ "$SCOPE" = "B" ]; then
  G10B=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_B" "pgrep -c -f llama-server" 2>/dev/null || echo 0)
  if [ "${G10B:-0}" -lt 1 ]; then
    report g10-positional SKIP "B backend 未加载 (未加载时位置参数必然失败, 测不出真假)"
  else
    T0=$(date +%s)
    OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_B" 'bash -s' <<'REMOTE' 2>/dev/null
cd /tmp
out=$(timeout 25 opencode run -m local/m27-q4ks 'reply with exactly: OK' 2>/dev/null | tail -1)
echo "OUT=$out"
REMOTE
)
    EL=$(( $(date +%s) - T0 ))
    report g10-positional INFO "观测(非判据): 位置参数 ${EL}s 内返回='${OUT:-<空>}' —— 与历史记录比对即可"
  fi
fi

echo "--------------------------------"
echo "PASS=$PASS FAIL=$FAIL SKIP=$SKIP INFO=$INFO"

# ---------------------------------------------------------------- D6 agent-cli wrapper（第四节，2026-09-03）
# 端到端探活: agent-cli task 全链（sync->lock->run->collect->.agent-run.json）+ 超时退出码 6 (A13)
# 前置: powershell + B 站 paper 工作区存在（workspace paper --create 已建）+ B 站 backend 已加载
ACF=d:/RPC/ops/station-bin/agent-cli.ps1
CARD=d:/RPC/spec/d6-agent-standard/test-cards/echo.md
PS=powershell.exe
if [ "$SCOPE" = "ALL" ]; then
  B_BACKEND=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST_B" "pgrep -c -f llama-server" 2>/dev/null || echo 0)
  if [ "${B_BACKEND:-0}" -lt 1 ]; then
    report d6-task SKIP "B backend 未加载, 先 infer-load (agent-cli 端到端依赖模型)"
    report d6-timeout SKIP "B backend 未加载, 跳过超时注入"
  else
    OUT=$("$PS" -NoProfile -ExecutionPolicy Bypass -File "$ACF" task paper --card "$CARD" --model m27-q4ks-b 2>&1) || true
    if echo "$OUT" | grep -q 'TASK_DONE .* exit=0'; then
      report d6-task PASS "agent-cli task 端到端 exit=0"
    else
      report d6-task FAIL "no exit=0 in: $OUT"
    fi
    # 超时注入: timeout_s=5 卡死任务 -> wrapper 退出码 6 (A13)
    TMOUT=d:/RPC/spec/d6-agent-standard/test-cards/timeout.md
    "$PS" -NoProfile -ExecutionPolicy Bypass -File "$ACF" task paper --card "$TMOUT" --model m27-q4ks-b >/dev/null 2>&1
    tc=$?
    if [ "$tc" -eq 6 ]; then
      report d6-timeout PASS "timeout_s=5 -> exit 6 (A13)"
    else
      report d6-timeout FAIL "expected 6 got $tc"
    fi
  fi
fi

echo "--------------------------------"
echo "TOTAL PASS=$PASS FAIL=$FAIL SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
