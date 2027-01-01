# -*- coding: utf-8 -*-
"""O-188 Step 10 复审后补取证：把 M-04 注入、O-42 明细、先验红复现、[bcfg]/U-1 原始输出、git diff 写入留档。"""
import hashlib
import subprocess
import sys
from pathlib import Path

ROOT = Path(r"d:\RPC")
ATT = ROOT / "spec/d6-agent-standard/specwf/_review/attachments/2027-01-01_o188_step10"
PS = r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
log = []


def run(label, cmd, timeout=300, note=""):
    r = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True,
                       encoding="utf-8", errors="replace", timeout=timeout)
    log.append(f"=== {label} ===\n说明: {note}\n退出码: {r.returncode}\n命令: {cmd if isinstance(cmd, str) else ' '.join(cmd)}")
    out = r.stdout + ("\n[stderr]\n" + r.stderr if r.stderr else "")
    log.append(out.strip())
    return r.returncode, out


# 1. M-04 注入脚本（落盘 .ps1，完整内容也打印进日志）
m04_ps1 = ROOT / "tmp/o188_m04_inject.ps1"
m04_ps1.write_text(r'''
$ErrorActionPreference = 'Stop'
$src = 'd:\RPC\ops\station-bin\agent-cli.ps1'
$tmp = Join-Path $env:TEMP 'agent-cli-o188-step10-inject.ps1'
Copy-Item $src $tmp -Force
$t = [IO.File]::ReadAllText($tmp, [Text.UTF8Encoding]::new($false))
$t2 = $t.Replace('timeout -k 10 $timeout opencode run -m "$id"', 'timeout -k 10 $timeout opencode run --permission-mode default -m "$id"')
if ($t2 -eq $t) { Write-Output 'REPLACE_MISS'; exit 1 }
[IO.File]::WriteAllText($tmp, $t2, [Text.UTF8Encoding]::new($false))
$sha = (Get-FileHash -Algorithm SHA256 $tmp).Hash.ToLower()
$baseHits = @(($t -split "`n") | Where-Object { $_ -match '\bopencode\s+run\b' -and $_ -match '--permission-mode|--dangerously-skip-permissions|--tools' })
$hits = @(($t2 -split "`n") | Where-Object { $_ -match '\bopencode\s+run\b' -and $_ -match '--permission-mode|--dangerously-skip-permissions|--tools' })
Write-Output ("TMP_PATH=" + $tmp)
Write-Output ("TMP_SHA256=" + $sha)
Write-Output ("BASELINE_HITS=" + $baseHits.Count)
Write-Output ("INJECT_HITS=" + $hits.Count)
foreach ($h in $hits) { Write-Output ("HIT_LINE=" + $h.Trim()) }
Remove-Item $tmp -Force
Write-Output ("TMP_EXISTS_AFTER_DELETE=" + (Test-Path $tmp))
''', encoding="utf-8-sig")
log.append("=== M-04 注入脚本原文 (tmp/o188_m04_inject.ps1) ===\n" + m04_ps1.read_text(encoding="utf-8"))
rc, out = run("M-04 opencode 注入非恒真实测", [PS, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(m04_ps1)],
              note="对抗场景：临时副本在 opencode run 行注入 --permission-mode default；基线命中应 0、注入后命中应 >=1")
assert "BASELINE_HITS=0" in out and "INJECT_HITS=1" in out and "TMP_EXISTS_AFTER_DELETE=False" in out, out

# 2. golden 全量重跑并保留 o42 全部断言行 + 汇总
rc, out = run("golden 全量（含 O-42 明细）", [PS, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "ops/station-bin/_fm_golden_test.ps1"])
o42_lines = "\n".join(l for l in out.splitlines() if "o42" in l or "FM_GOLDEN_TEST" in l or l.startswith("FAIL"))
log.append("=== golden O-42 明细与汇总 ===\n" + o42_lines)
assert "FM_GOLDEN_TEST pass=818 fail=0" in out

# 3. O-42 断言块对「旧 $pmArg 定义行」的重放（证明那几条断言对旧值必红）
golden_txt = (ROOT / "ops/station-bin/_fm_golden_test.ps1").read_text(encoding="utf-8")
i0 = golden_txt.index("$o42J = ([regex]::Matches(")
i1 = golden_txt.index("($o42Oc.Count -eq 0)")
i1 = golden_txt.index("\n", i1) + 1
block = golden_txt[i0:i1]
harness = r'''
$ErrorActionPreference = 'Continue'
$script:PassN = 0
$script:FailN = 0
function Assert-True($name, $cond) {
    if ($cond) { $script:PassN++; Write-Output ("PASS " + $name) }
    else { $script:FailN++; Write-Output ("FAIL " + $name) }
}
$content = [IO.File]::ReadAllText('d:\RPC\ops\station-bin\agent-cli.ps1', [Text.UTF8Encoding]::new($false))
$allSrc = $content
$mode = $args[0]
if ($mode -eq 'old') {
    $newLine = "    `$pmArg = if (`$readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }"
    $oldLine = "    `$pmArg = if (`$readonly) { '' } else { ' --permission-mode acceptEdits' }"
    $content = $content.Replace($newLine, $oldLine)
    $allSrc = $content
}
Write-Output ("=== MODE=" + $mode + " ===")
''' + block + r'''
Write-Output ("O42_BLOCK pass=" + $script:PassN + " fail=" + $script:FailN)
'''
hp = ROOT / "tmp/o188_o42_block_replay.ps1"
hp.write_text(harness, encoding="utf-8-sig")
rc_old, out_old = run("先验红复现 A：O-42 断言块 + 旧 $pmArg 定义行（内存替换，不改仓库文件）",
                      [PS, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(hp), "old"],
                      note="可复现重放：把当前 agent-cli.ps1 的 $pmArg 定义行换回 O-188 前旧值（readonly 空串）")
assert "O42_BLOCK pass=4 fail=2" in out_old, out_old
rc_cur, out_cur = run("后验绿对照：O-42 断言块 + 当前 $pmArg 定义行",
                      [PS, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(hp), "current"])
assert "O42_BLOCK pass=6 fail=0" in out_cur, out_cur

# 4. 单测先验红复现：用 HEAD 版 rpc_stations.py 跑当前 test_mcp_truth.py（独立临时目录，不碰工作树）
red_dir = ROOT / "tmp/o188_red_repro"
red_dir.mkdir(parents=True, exist_ok=True)
head_src = subprocess.run(["git", "show", "HEAD:ops/rpc_stations.py"], cwd=str(ROOT),
                          capture_output=True, check=True).stdout
(red_dir / "rpc_stations.py").write_bytes(head_src)
runner = red_dir / "run_red.py"
runner.write_text(
    "import sys, runpy\n"
    "sys.path.insert(0, r'" + str(red_dir) + "')\n"
    "sys.path.append(r'd:\\RPC\\ops')\n"
    "import rpc_stations\n"
    "print('IMPORTED rpc_stations from:', rpc_stations.__file__)\n"
    "runpy.run_path(r'd:\\RPC\\tests\\test_mcp_truth.py', run_name='__main__')\n",
    encoding="utf-8")
rc_red, out_red = run("先验红复现 B：HEAD 版 rpc_stations.py（2999 行旧实现）+ 当前 test_mcp_truth.py",
                      [sys.executable, str(runner)],
                      note="在独立 tmp 目录载入 HEAD 旧判据模块，运行当前测试；不修改工作树实现文件")
log.append("注：实现前当次会话终端实跑（工作树旧实现）读数为 25/47、22 FAIL；golden 当次会话实跑为 pass=816 fail=2。"
           "上述复现 B 为基于 HEAD:ops/rpc_stations.py 的可重放对照，FAIL 集合如有差异以本日志实跑输出为准。")

# 5. B 站 U-1 只读原始输出 + 实际 STATION_CMD 的 [bcfg] 段原始输出
sys.path.insert(0, str(ROOT / "ops"))
import rpc_stations as S  # noqa: E402
s = S.STATION_CMD
i_b = s.index("printf '\\n[bcfg]\\n'")
# 取 [bcfg] 组末尾（下一个 printf 新段标题之前）
j_b = s.index("printf '\\n", i_b + 20)
bcfg_cmd = s[i_b:j_b]
log.append("=== probe 实际 STATION_CMD 中 [bcfg] 段字符串 ===\n" + bcfg_cmd)
run("B 站 probe [bcfg] 段原样 ssh 执行（原始 stdout）",
    ["ssh", "scott-lau-GTR-Pro.local", bcfg_cmd],
    note="直接执行 rpc_stations.STATION_CMD 的 [bcfg] 段，不经过解析器，保留原始 unit=/state=/conf=/键值行")
run("U-1 只读取证原始命令（B 站状态与进程）",
    ["ssh", "scott-lau-GTR-Pro.local",
     "date -Iseconds; systemctl is-active rpc-bridge; systemctl show rpc-bridge -p ActiveState -p SubState -p NRestarts; "
     "pgrep -c cc-connect; ps -eo pid=,ppid=,comm=,args= | grep -E 'cc-connect|claude' | grep -v grep; echo PROC_DONE"],
    note="只读 systemctl/ps/pgrep；grep 无匹配退出 1 属预期（无 cc-connect/claude 进程）")

# 6. git diff 原始输出与文件时间戳（归因核验）
run("git diff inventory/plugins.yaml（全量，区分本批注释行与既有未提交改动）",
    ["git", "diff", "--", "inventory/plugins.yaml"])
run("git diff inventory/projects.yaml（全量，核验外部 2 项目键）",
    ["git", "diff", "--", "inventory/projects.yaml"])
run("git diff 时间/内容对照：agent-cli.ps1 $pmArg 与 opencode 未改动",
    ["git", "diff", "-U2", "--", "ops/station-bin/agent-cli.ps1"], timeout=60)
run("本批触碰文件清单（mtime）与 projects.yaml/cluster.py/rpc_check.py mtime",
    ["py", "-c",
     "import pathlib,datetime; fs=['inventory/projects.yaml','ops/cluster.py','ops/rpc_check.py','inventory/plugins.yaml',"
     "'ops/rpc_stations.py','ops/rpc_agent_runtime.py','ops/station-bin/agent-cli.ps1','tests/test_mcp_truth.py'];"
     "[print(f, datetime.datetime.fromtimestamp(pathlib.Path(f).stat().st_mtime).isoformat()) for f in fs]"])

(ATT / "verify-log-supplement.txt").write_text("\n\n".join(log) + "\n", encoding="utf-8")
print("WROTE", ATT / "verify-log-supplement.txt", "len=", len("\n\n".join(log)))
