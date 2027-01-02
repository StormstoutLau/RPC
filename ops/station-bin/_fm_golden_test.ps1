# ============================================================================
# _fm_golden_test.ps1 — 离线单测: Get-FrontMatter 解析 accept-golden (IMPLEMENTATION §8.1)
# 用法: powershell -NoProfile -ExecutionPolicy Bypass -File ops/station-bin/_fm_golden_test.ps1
# 退出码: 0 = all pass; 1 = fail
# 隔离方式: 从 agent-cli.ps1 用 AST 提取 Get-FrontMatter 函数体单独定义(不执行主入口)
# ============================================================================
$ErrorActionPreference = 'Stop'
# 路径一律从本文件位置派生（CI 的 checkout 根不是 `d:\RPC`；写死绝对路径会让夹具在 runner 上崩）
$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$cli = Join-Path $PSScriptRoot 'agent-cli.ps1'
$tmpCards = Join-Path $env:TEMP 'agent-cli-fm-test'
if (-not (Test-Path $tmpCards)) { New-Item -ItemType Directory -Path $tmpCards -Force | Out-Null }

# --- 提取 Get-FrontMatter 定义 ---
# .NET ReadAllText 默认按 UTF-8 解码（无 BOM 也按 UTF8），ParseFile 则按系统 ANSI (GBK) 解码
# 中文注释会乱码导致假解析错误 —— 故用 ReadAllText + ParseInput（IMPL §2.3 PS5.1 UTF-8 纪律）。
$content = [System.IO.File]::ReadAllText($cli, [System.Text.UTF8Encoding]::new($false))
# ★ 2026-10-28（review-p2-split 8C）：判据库已拆到 `agent-cli-lib\` ⇒ **单文件解析不再完整**。
#   拼接顺序 = 入口 `$Script:AGENT_CLI_LIBS` 的**声明顺序**（三处清单由 `tests/test_agent_cli_libs.py` 钉死逐项相同）。
#   ⚠ `$content` 仍**只含入口**（下方大量文本断言按"入口里有什么"判）；AST 用 `$allSrc`。
$libNames = @('10-tables.ps1', '20-scrub.ps1', '30-d7.ps1')
$libSrc = ''
foreach ($n in $libNames) {
    $libSrc += "`n" + [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "agent-cli-lib\$n"), [System.Text.UTF8Encoding]::new($false))
}
$allSrc = $content + $libSrc
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($allSrc, [ref]$tokens, [ref]$errors)
if ($errors -and $errors.Count -gt 0) { throw "agent-cli.ps1(+lib) parse errors: $($errors | Out-String)" }
$fns = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
Write-Host "DEBUG fns count=$(@($fns).Count)"
$fn = @($fns) | Where-Object { $_.Name -eq 'Get-FrontMatter' } | Select-Object -First 1
Write-Host "DEBUG fn found=$([bool]$fn)"
if (-not $fn) { throw 'Get-FrontMatter not found in agent-cli.ps1' }
Invoke-Expression $fn.Extent.Text   # 定义函数到当前会话

# --- ADR-0007 路B: 一并提取框架基线两函数 ---
# 它们是**纯函数**(只吃 $accept/$goldenActive/卡 subjects, 不碰站、不碰文件系统)
# ⇒ 可离线单测; 这正是"派发路径改动"能被验证而不用每次都真派发的关键。
# O-15/AUDIT (2026-09-21): 追加提取 claude 按路基线(Get-ClaudeFrameworkSubjects) 与 fallback 判定 (Test-FallbackEligible)。
foreach ($nm in @('Get-FrameworkSubjects', 'Get-ClaudeFrameworkSubjects', 'Merge-EvidenceSubjects', 'Test-EvmStatePull',
# 2026-10-23 (O-29 同族②): 产物拉回的**执行体**（唯一实现点）—— 主路/备路共用 ⇒ 必须能被离线真跑（本地面）。
'Invoke-EvmStatePull',
'Test-FallbackEligible', 'Test-CtxOverflowError', 'Resolve-CtxOverflowCode', 'Resolve-ClaudeStationCandidates', 'Get-SensitivityBackendReject', 'Get-BackendEgress', 'Get-JudgeEgress', 'Get-JudgeComplianceReject', 'Get-AttachEgressReject', 'Get-ScrubRules', 'Invoke-Scrubber', 'Get-ScrubBlockReason', 'Resolve-ReviewPrompt', 'Resolve-ClaudeBudget', 'Resolve-LocalBash', 'Invoke-LocalBashCmd', 'Resolve-ExitCode', 'Test-GateSummaryOk', 'Resolve-GateCommand',
# O-92 (2026-09-26): 双盲重推导 —— 三个**纯函数** + `Read-ReviewResource`（`Build-BlindPrompt` 依赖它）。
# ⚠ 把 `Read-ReviewResource` 也提取进来 ⇒ 本夹具读的是**真模板文件**
#   ⇒ "盲判模板里不得有 `{{PRODUCT}}`"这条能变成**行为断言**（真跑一遍看输出），而不是扫文本。
'Read-ReviewResource', 'Get-AssertionBlock', 'Build-BlindPrompt', 'Compare-AssertionChains',
# D7-P2-1 (2026-09-26): **机械门先行** 的判定本体（纯函数：只吃已解析的 run 记录 ⇒ 可离线单测）。
# D7-P2-2 (2026-09-26): **结论契约** —— 三个纯函数（校验器 + 综合器）。
'Test-FindingShape', 'Test-ConclusionContract', 'Get-AnchorKey', 'Merge-JudgeFindings', 'Resolve-L1Gate',
# D6⑥⑤ (2026-11-02): 非产出方裁决者 —— 租户独立性门 + 跨租户写出路径（两个纯函数 ⇒ 可离线真跑）。
'Resolve-AdjudicatorTenantGuard', 'Resolve-ReviewOutputPath',
# O-141 P0 (2026-10-05): `split` 的**派发计划**（纯函数：容量 = 站 × 腿 + 片→站映射）——
#   ★ 此前 split **零覆盖**；有了它，"站×腿/映射走 .Count" 才能被**真跑**而不是扫文本。
'Get-SplitDispatchPlan',
# O-147 乙+丙 (2026-10-20): 出网档的**候选站排序**（纯函数：吃 站池 + 按站计数 ⇒ 可离线单测）。
#   ★ 依据 = 本地按站计数（**用得少在前**）；计数读不到/缺键 ⇒ **fail-closed 退回按站轮转**（绝不退回只吃 B）。
'Get-EgressStationCandidates', 'Get-EgressStationStateFile', 'Read-EgressStationState', 'Write-EgressStationPick',
# X1 甲 (2026-10-20): 出网档**选站的 run 级留痕段**（纯函数：吃 alias/站/basis ⇒ 可离线单测）。
#   ★ 单独提它的理由：形状（五键 + 键序）与"跑过才加"的语义都要能被**真调用**钉住。
'New-EgressPick',
# R7 (2026-10-20 · 用户裁「(a)=(a-1) 端到端连通探针 · (b)=(b-1) 保持人工」): 默认出网档
#   「候选首站出不了网 ⇒ 降级到 B + 留痕」的**降级留痕段**（纯函数：吃 alias/from/to/依据/读数 ⇒ 可离线单测）。
#   ★ 与 `New-EgressPick` **同址同法**（纯函数 + 键序写死 + "跑过才加"）。
'New-EgressDegrade',
# 2026-10-13 (P1 · `CONCLUSION #6` 兑现): join 的两个**纯函数** = 声明解析（唯一解析点）+ 汇聚判定核。
'Expand-DecomposeSubject', 'Resolve-SplitJoin',
# 2026-10-16（方案 `a`）：分片依赖声明 `needs=` 的**完整性校验核**（纯函数：吃声明数组 ⇒ 离线可单测）。
'Resolve-SplitNeeds',
# D7-P3-1 (2026-09-26): **不得自审**的判定本体（纯函数）。
'Resolve-SelfReviewGuard',
# D7-P3-2 (2026-09-26): **编排层 —— 谁审谁** 的选择器（纯函数）。
'Select-Reviewer',
# O-203 (2026-12-17): 判官响应 `model` vs 判官 id 同模型校验（纯函数；防引擎忽略请求 model 字段冒名）。
'Test-JudgeResponseModelMatch',
# D7-P3-2 (2026-12-13): **多判官** —— 结果三态判定 + judges[] 单条投影（两个纯函数）。
'Resolve-CouncilOutcome', 'ConvertTo-JudgeRunEntry',
# A1 / ADR-0009 §2 (2026-09-29): **D6/D7 层级归属**的求值本体（纯函数：只吃三个布尔 ⇒ 可离线单测）。
'Resolve-D6D7Boundary',
# O-124 (2026-09-30): 批报告取【实际执行站】的判定本体（纯函数：只吃日志行数组 ⇒ 可离线单测）。
# O-124 候选① (2026-09-30): host -> 站字母 的**唯一反查点** + 它的真值源 `Get-TargetHost`
#   （⚠ 必须一并提取 `Get-TargetHost` —— 反查若自己另抄一份 host 表, 就是"同一事实两处表达"）。
# O-125 候选① (2026-09-30): 卡面 `backend:` 的**唯一解析点**（纯函数：吃档位 + 字段值 ⇒ 离线可单测）。
'Get-ActualStation', 'Get-StationLetterFromHost', 'Get-TargetHost', 'Resolve-CardBackendLocal',
# B3 第二半 (2026-10-01): `PRH`（同机可见性）的**两侧事实**推导（纯函数：吃站字母 ⇒ 两个 host 串）。
#   ⚠ 必须一并提取 `Get-TargetHost`（上面已有）—— 它推产出机时用的就是**同一个** host 表，
#     另抄一份 host 表 = "同一事实两处表达"（本仓头号形态）。
'Resolve-D7Hosts',
# 2026-10-01（`O-136` "灰度转硬拒"前置）：`gaps` 的**两分**（纯函数：吃 gaps 名数组）。
#   ⚠ 它依赖 `$Script:D7_GAP_CLASS` 表 ⇒ 必须**一并提取那张表**（同 ROUTE_TABLE/JUDGE_TABLE 的处置）——
#     否则在夹具里表为 `$null` ⇒ 每一项都落 `unknown` ⇒ **断言会假绿**（"看起来分了类"）。
'Split-D7Gaps',
# 2026-10-13（裁 A-甲）："转硬拒"的**按信封开关**（纯函数：只吃 Tag）—— 唯一开关点。
'Resolve-D7HardReject',
# O-140 (2026-10-01 裁【甲·可机判版】): **该 run 是否已入证据链**（纯函数：吃链件路径 + proj/run_id）；
#   ⚠ 它只吃**路径**、不碰 `$Script:REPO_ROOT` ⇒ 夹具喂**临时链件**即可**真跑**三态（不是形态断言）。
'Resolve-RunChained',
# D7-CC #8 + #3 (2026-09-30): 判官**取哪件产物**（卡声明 + 强制回退）与**提示词注入产物相对名**
#   （`Resolve-ReviewProduct` 的 `-Exists` 可注入 ⇒ 离线真跑；`Build-JudgePrompt` 依赖已提取的 `Read-ReviewResource`）。
# B 段 (2026-10-01): **P0 立契**的产信封本体（纯函数：只吃已解析的 $fm/$cardId ⇒ 可离线单测）
#   ⚠ 必须一并提取 `Get-Sha256Text` —— 它是 `criteria_hash` 的**唯一**实现点（不许另抄一份哈希）。
'Resolve-ReviewProduct', 'Build-JudgePrompt',
'Get-Sha256Text', 'New-TaskContract',
# B2 (2026-10-01): **P3 回收 / P4a-P4b-P5** 的**纯**那半（产 RunReport / 相序列 / 产 Verdict）
#   ⚠ 有副作用的那半（`Invoke-D7Cli` / `Write-D7Report` / `Write-D7Adjudication`）**刻意不提取** ——
#     它们起子进程；只在本夹具里做**接线形态**断言（判据本体由 py 侧用例覆盖）。
'New-RunReport', 'Resolve-D7PhaseChain', 'New-Verdict')) {
    $f = @($fns) | Where-Object { $_.Name -eq $nm } | Select-Object -First 1
    if (-not $f) { throw "$nm not found in agent-cli.ps1" }
    Invoke-Expression $f.Extent.Text
}
# D7-P3-1 / O-190（2026-12-12）：权限模型纯函数（PERM-1..4 + manifest/hash/capability）
# ★ RULE-5 复审 finding#7（2026-12-12）：perm 12 函数改**容错提取** —— 缺失 ⇒ 跳过 + 显式提示，
#   行为用例走下方「函数缺失」FAIL 分支（RED 可观测性：函数缺失只记 FAIL，**不中断**夹具，
#   与 C-22 声称一致）；其余函数保持 throw（清单与库漂移 = 夹具自身失真，必须响）。
foreach ($nm in @('ConvertTo-JsonEscapedString', 'ConvertTo-CanonicalJson', 'New-ManifestEntry', 'Get-InputHash',
                  'Get-JudgeCapability', 'Get-NormalizedModelId', 'Get-JudgeTrimProfile',
                  'Test-Perm1Product', 'Test-Perm2Capability', 'Test-Perm3Input', 'Test-Perm4Loaded', 'Get-PermissionSection',
                  'ConvertTo-AssertionBlockText', 'Resolve-LoadedMatch')) {
    $f = @($fns) | Where-Object { $_.Name -eq $nm } | Select-Object -First 1
    if (-not $f) { Write-Host ("PERM-EXTRACT-SKIP: {0} 缺失 ⇒ 行为用例走「函数缺失」FAIL 分支（不中断）" -f $nm); continue }
    Invoke-Expression $f.Extent.Text
}

# --- 2026-09-21: 提取**真实 ROUTE_TABLE**(它是赋值语句, 不是函数) ---
# 为什么必须测真表: `_probe_fallback.ps1` 的 `Resolve-Model` 是 **stub** ⇒ 守护不到真表;
#   而 claude 备路型号一旦回退成 **Claude 原生 id**, 经 OpenRouter 会 **403 地区墙**(2026-09-21 实测)
#   —— 这条回归**没有别的守卫**。
$rtAst = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq '$Script:ROUTE_TABLE' }, $true)) | Select-Object -First 1
if (-not $rtAst) { throw '$Script:ROUTE_TABLE assignment not found in agent-cli.ps1' }
Invoke-Expression $rtAst.Extent.Text
Write-Host "DEBUG ROUTE_TABLE keys=$(@($Script:ROUTE_TABLE.Keys).Count)"

# --- W1a (2026-09-21): 一并提取**真实 JUDGE_TABLE**（同为赋值语句） ---
# 为什么必须测真表: W1a 把 `egress` / `compliance` 从"声明了但没人读"变成真判据 ⇒ 表里的数据
#   本身就是判据的真值源 ⇒ 必须断言"**每个 judge 都分类了**"（否则新增 judge 会静默走 fail-closed 或漏判）。
$jtAst = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq '$Script:JUDGE_TABLE' }, $true)) | Select-Object -First 1
if (-not $jtAst) { throw '$Script:JUDGE_TABLE assignment not found in agent-cli.ps1' }
Invoke-Expression $jtAst.Extent.Text
Write-Host "DEBUG JUDGE_TABLE keys=$(@($Script:JUDGE_TABLE.Keys).Count)"

# --- O-90 (2026-09-26): 一并提取**真实门禁表 + 汇总行正则 + 复用表**（同为赋值语句） ---
# 为什么必须测真表: `Resolve-GateCommand` 是**纯查表**函数 ⇒ 表空了它就"恒不命中"
#   ⇒ 断言会变成"**判据什么都没判**"（本仓头号形态）。故必须验**真表非空**且值真的是命令。
# `$Script:GATE_SUMMARY_RE` 也必须提取 —— `Test-GateSummaryOk` 依赖它（漏了它会整段抛错）。
foreach ($asn in @('$Script:GATE_TABLE', '$Script:GATE_SUMMARY_RE', '$Script:GATE_CACHE',
                   # O-92: 断言块正则 / 封闭枚举。
                   # ⚠ **刻意不含 `$Script:REVIEW_DIR`** —— 它那条赋值读 `$PSScriptRoot`，
                   #   而 **`Invoke-Expression` 的子作用域里取不到 `$PSScriptRoot`**（下文 O-92⓪ 有实测记录）
                   #   ⇒ 提取它会抛 "Cannot bind argument to parameter 'Path' ... empty string"。
                   '$Script:ASSERT_BLOCK_RE', '$Script:ASSERT_OPS',
                   # 2026-10-01（`O-136` "灰度转硬拒"前置）：`gaps` 两分的**唯一真值表**。
                   #   ⚠ 漏提取 ⇒ `Split-D7Gaps` 见到的表是 `$null` ⇒ **每一项都落 `unknown`** ⇒
                   #     下面的分类断言会**假绿**（"看起来分了类"）—— 故必须提取**真表**。
                   '$Script:D7_GAP_CLASS',
                   # O-147 乙+丙 (2026-10-20): **站池** + **默认出网档清单**（唯一定义点；状态件与接线都读它们）。
                   #   ⚠ 漏提取 ⇒ `$Script:STATION_POOL` 为空 ⇒ 状态件写不出"全站键" ⇒ 本组断言会**假绿**
                   #     （"看起来在按站统计"，其实只补了被选那站）。
                   '$Script:STATION_POOL', '$Script:EGRESS_MULTI_ALIASES')) {
    $a = @($ast.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
        $n.Left.Extent.Text -eq $asn }, $true)) | Select-Object -First 1
    if (-not $a) { throw "$asn assignment not found in agent-cli.ps1" }
    Invoke-Expression $a.Extent.Text
}
Write-Host "DEBUG GATE_TABLE keys=$(@($Script:GATE_TABLE.Keys).Count)"

$pass = 0; $fail = 0
function Assert-True($name, $cond) {
    if ($cond) { $script:pass++; Write-Host "PASS  $name" }
    else { $script:fail++; Write-Host "FAIL  $name" }
}

# --- 用例卡 ---
$goldenCard = Join-Path $tmpCards 'golden.md'
@"
---
proj: paper
task: golden parse test
model: gpt-oss
accept-golden:
  source: spec/d6-agent-standard/strong-accept/golden/path_guard_golden.py
  cmd: ./.venv/bin/python .golden/path_guard_golden.py
---
## 任务描述
body here
"@ | Set-Content $goldenCard -Encoding utf8

$plainCard = Join-Path $tmpCards 'plain.md'
@"
---
proj: paper
task: plain parse test
model: nemotron
accept:
  - echo ok
---
## 任务描述
plain body
"@ | Set-Content $plainCard -Encoding utf8

$partialCard = Join-Path $tmpCards 'partial.md'
@"
---
proj: paper
task: partial golden
model: gpt-oss
accept-golden:
  source: spec/x/y.py
---
## 任务描述
partial body
"@ | Set-Content $partialCard -Encoding utf8

# 缺口10 回归 (2026-09-18): 正文里的 markdown 分隔线 `---` 之后的 **`key: value` 形正文行**,
#   不得被当成 front-matter 吸收(会**覆盖已解析的键**)。
#   机制: 原判据"遇 `---` 即翻转 inFreq"且无 `bodyRead` 守卫 ⇒ 正文分隔线把 inFreq 翻回 true,
#     之后的正文行走 front-matter 分支; 因 `$h.ContainsKey($k)` 命中已知键即 `$h[$k] = $v`,
#     **标量键被静默覆盖**(如 readonly/task/model), 而 `accept`/`decompose` 会被追加。
#   ⚠ 注意失效形态**不是**"正文整体丢失" —— `$bodyRead` 不重置, 普通正文行仍走 body 分支
#     (我最初如此断言, 被本用例证伪 ⇒ 判据必须实测, 不能凭推理)。
$fenceCard = Join-Path $tmpCards 'fence.md'
@"
---
proj: paper
task: fence trap test
readonly: true
model: gpt-oss
---
## 任务描述
下面这段是**引用另一个卡片的 front-matter 示例**, 必须原样保留在正文里:

---

task: EVIL-OVERWRITE
readonly: false
model: EVIL-MODEL
"@ | Set-Content $fenceCard -Encoding utf8

# ADR-0007 阶段 1 (2026-09-18): evidence-manifest 三级嵌套。
#   关键坑: 键名含 `-`, 而通用键正则 `^\s*([A-Za-z_\-]+)\s*:` 的字符类**也含 `-`** 且允许前导
#   空白 ⇒ 若新分支顺序错位, `evidence-manifest:` 会落到通用分支, 因 ContainsKey 命中而
#   `$h[$k] = $v`(**空串覆盖整个哈希表**) ⇒ 顶层键同时被清。本用例同时守这两件事。
$evmCard = Join-Path $tmpCards 'evm.md'
@"
---
proj: paper
task: evm parse test
model: gpt-oss
evidence-manifest:
  version: 1
  subjects:
    - name: agent-output
      path: agent-output.txt
      digest: sha256
    - name: workspace-diff
      collect: "find . -newer .marker"
      digest: sha256
    - name: station-tmp-log
      collect: "tail -5 /tmp/x.log"
      ephemeral: true
    - name: station-reality
      path: station-reality.json
      state: out/station-reality.json
      digest: sha256
# 3-b-2: manifest 块内的注释行(以 # 开头)必须被**忽略** —— 卡作者要能就地写说明,
#   而不会被当成键(已实测: `#` 不在通用键正则的字符类内 ⇒ 落到无匹配分支 ⇒ 忽略)。
    - name: after-comment
      path: after-comment.txt
      digest: sha256
---
## 任务描述
evm body
"@ | Set-Content $evmCard -Encoding utf8

# --- 用例 ---
$h = Get-FrontMatter $goldenCard
Assert-True "golden: source parsed" ($h['accept-golden'].source -eq 'spec/d6-agent-standard/strong-accept/golden/path_guard_golden.py')
Assert-True "golden: cmd parsed" ($h['accept-golden'].cmd -eq './.venv/bin/python .golden/path_guard_golden.py')
Assert-True "golden: other keys unaffected (task)" ($h['task'] -eq 'golden parse test')
Assert-True "golden: body intact" ($h['body'] -match 'body here')
Assert-True "golden: accept empty" ($h['accept'].Count -eq 0)

$h2 = Get-FrontMatter $plainCard
Assert-True "plain: accept-golden source empty (back-compat)" ($h2['accept-golden'].source -eq '')
Assert-True "plain: accept-golden cmd empty" ($h2['accept-golden'].cmd -eq '')
Assert-True "plain: accept list preserved" ($h2['accept'].Count -eq 1 -and $h2['accept'][0] -eq 'echo ok')

$h3 = Get-FrontMatter $partialCard
Assert-True "partial: source parsed, cmd empty" ($h3['accept-golden'].source -eq 'spec/x/y.py' -and $h3['accept-golden'].cmd -eq '')

$h4 = Get-FrontMatter $fenceCard
Assert-True "fence: header task NOT overwritten by body line (缺口10)" ($h4['task'] -eq 'fence trap test')
Assert-True "fence: header readonly NOT overwritten by body line (缺口10)" ($h4['readonly'] -eq $true)
Assert-True "fence: header model NOT overwritten by body line (缺口10)" ($h4['model'] -eq 'gpt-oss')
Assert-True "fence: body keeps the quoted lines verbatim" ($h4['body'] -match 'EVIL-OVERWRITE')

$h5 = Get-FrontMatter $evmCard
$ev = $h5['evidence-manifest']
Assert-True "evm: version parsed" ($ev['version'] -eq '1')
Assert-True "evm: five subjects" (@($ev['subjects']).Count -eq 5)
Assert-True "evm: subject[0] name/path/digest" ($ev['subjects'][0]['name'] -eq 'agent-output' -and $ev['subjects'][0]['path'] -eq 'agent-output.txt' -and $ev['subjects'][0]['digest'] -eq 'sha256')
Assert-True "evm: subject[1] collect parsed, path empty" ($ev['subjects'][1]['name'] -eq 'workspace-diff' -and $ev['subjects'][1]['collect'] -match 'find \. -newer' -and $ev['subjects'][1]['path'] -eq '')
Assert-True "evm: top-level keys NOT clobbered" ($h5['task'] -eq 'evm parse test' -and $h5['model'] -eq 'gpt-oss')
Assert-True "evm: body intact" ($h5['body'] -match 'evm body')
# ADR-0007 3-b-2: subject 级 ephemeral(设计性临时产物) —— 布尔归一 + 未声明者缺省 false
Assert-True "evm: ephemeral true on subject[2]" ($ev['subjects'][2]['ephemeral'] -eq $true)
Assert-True "evm: ephemeral default false on subject[0]/[1]" ($ev['subjects'][0]['ephemeral'] -eq $false -and $ev['subjects'][1]['ephemeral'] -eq $false)
# 3-b-2: manifest 块内注释行被忽略(不影响其后的 subject 解析)
Assert-True "evm: subject after in-block comment parsed" ($ev['subjects'][4]['name'] -eq 'after-comment' -and $ev['subjects'][4]['path'] -eq 'after-comment.txt')
# O-40/A-1 (2026-09-24): subject 级 `state`(站上源路径) —— 解析出值; 未声明者缺省空串
Assert-True "evm: state 解析(有声明者取到站上路径)" ($ev['subjects'][3]['state'] -eq 'out/station-reality.json')
Assert-True "evm: state 缺省为空串(未声明者不泄漏/不为 null)" ($ev['subjects'][0]['state'] -eq '' -and $ev['subjects'][2]['state'] -eq '')
# O-40/A-1 (2026-09-24): 产物拉回的白名单判定 —— 正反用例(防恒真/恒假)
Assert-True "evm-state: 正例 out/* 扁平 → ok" ((Test-EvmStatePull -state 'out/station-reality.json' -path 'station-reality.json').ok -eq $true)
Assert-True "evm-state: 反例 非 out/ 前缀 → 拒" ((Test-EvmStatePull -state 'tmp/station-reality.json' -path 'station-reality.json').ok -eq $false)
Assert-True "evm-state: 反例 绝对路径 / 根(Linux) → 拒" ((Test-EvmStatePull -state '/etc/passwd' -path 'passwd.json').ok -eq $false)
Assert-True "evm-state: 反例 绝对路径(C:) → 拒" ((Test-EvmStatePull -state 'C:\x\y.json' -path 'y.json').ok -eq $false)
Assert-True "evm-state: 反例 state 含 .. → 拒" ((Test-EvmStatePull -state 'out/../secrets/x' -path 'x.txt').ok -eq $false)
Assert-True "evm-state: 反例 path(落盘名)含 .. → 拒" ((Test-EvmStatePull -state 'out/x.json' -path '../x.json').ok -eq $false)
Assert-True "evm-state: 反例 path 非扁平(含 /) → 拒(防目录穿越)" ((Test-EvmStatePull -state 'out/x.json' -path 'sub/x.json').ok -eq $false)
Assert-True "evm-state: 反例 state 为空 → 拒" ((Test-EvmStatePull -state '' -path 'x.json').ok -eq $false)
Assert-True "evm-state: 反例 path 为空 → 拒" ((Test-EvmStatePull -state 'out/x.json' -path '').ok -eq $false)

# --- ADR-0007 路B: 框架固定件基线 + 合并 (纯函数, 无需真派发即可验证) ---
# 2026-09-25 (D6-P3-2 接线): 期望 11 → **10** —— **不是回归**: O-29(2026-09-23) 把 `golden-cmd`
#   从"裸列"改成"`$goldenActive` 条件列"（见 agent-cli.ps1 该件注释：裸列会让每个无 golden 的 run
#   记一条 missing-artifact gap）⇒ **基线少 1 件**。该期望值当时没跟着改，而本夹具此前不在门禁里
#   ⇒ **静静积累了多轮**。⚠ 判据：这是**合法演进**（有代码注释为证），不是回归 —— 故改期望值而非改代码。
# ★ A2 (2026-09-29): 期望 9 → **10/14** —— **合法演进**（非回归）: 主路基线新增 `executor-trace` 件
#   （执行侧过程留痕, 见 agent-cli.ps1 该处注释 + A-LIST-LANDING-PLAN §2.4）。⇒ 无 accept/golden = 10、
#   有 accept+golden = 14。**判据**：有代码注释为证 ⇒ 改期望值, 不改代码。
$b0 = @(Get-FrameworkSubjects @() $false)
$n0 = @($b0 | ForEach-Object { $_.name })
Assert-True "baseline: 无 accept 无 golden => 12 件" ($b0.Count -eq 12)   # ★ 2026-10-12: 10→11（+`d7-phases`·O-136 ① 相流水·ephemeral）；★ 2027-01-02: 11→12（+`d7-guards`·ephemeral）
Assert-True "baseline: 含 judgment-record/prompt/workspace-diff/executor-trace/card" (
    ($n0 -contains 'judgment-record') -and ($n0 -contains 'prompt') -and
    ($n0 -contains 'workspace-diff') -and ($n0 -contains 'executor-trace') -and ($n0 -contains 'card'))
# 这条是**负向自证**: 实测无 accept 的 run 上该两件不存在 ⇒ 基线若无条件列入, 每个这类 run
#   都会假报 missing-artifact(把缺口判据变成噪声) ⇒ 必须**不**列入。
Assert-True "baseline: 无 accept => 不含 accept-output(否则每 run 假报缺件)" (-not ($n0 -contains 'accept-output'))

# W1b/W4 收口 (2026-09-22): `review` 件 —— 为什么既要**在**基线里、又要**带 ephemeral**:
#   ① 不在基线里 ⇒ `review` 一旦写过 `review.json`, 门禁的 undeclared 判据(**动态枚举 runDir**)
#      就把该件报成"已归档但未被任何 subject 覆盖"的可重放缺口(实测 run `202609221131192690`)。
#   ② 在基线里但**不带** ephemeral ⇒ 每个没 review 过的 run 都假报 `missing-artifact`(噪声判据)。
#   ⇒ 两条必须**同时**成立, 故本块的两个断言缺一不可(只断言"存在"会放过 ②, 只断言 ephemeral 会放过 ①)。
$rb = @($b0 | Where-Object { $_.name -eq 'review' })
Assert-True "baseline: 含 review 件(path=review.json)" (
    $rb.Count -eq 1 -and $rb[0].path -eq 'review.json')
Assert-True "baseline: review 件带 ephemeral=true(否则未 review 的 run 假报 missing-artifact)" (
    $rb.Count -eq 1 -and $rb[0]['ephemeral'] -eq $true)
# ★ 2027-01-02（覆盖缺口修复）：`d7-guards` 件 —— 同 review 的两条逻辑（必须在基线 + 必须 ephemeral）；
#   不加 ⇒ 每个产出 d7-guards.json 的 run 被 audit 报「已归档但未被任何 subject 覆盖」（实测 25 条新增缺口）。
$gb = @($b0 | Where-Object { $_.name -eq 'd7-guards' })
Assert-True "baseline: 含 d7-guards 件(path=d7-guards.json) 且 ephemeral=true" (
    $gb.Count -eq 1 -and $gb[0].path -eq 'd7-guards.json' -and $gb[0]['ephemeral'] -eq $true)

$b1 = @(Get-FrameworkSubjects @('echo ok') $true)
$n1 = @($b1 | ForEach-Object { $_.name })
Assert-True "baseline: 有 accept+golden => 16 件" ($b1.Count -eq 16)   # ★ 2026-10-12: 14→15（同 +`d7-phases`）；★ 2027-01-02: 15→16（+`d7-guards`）
Assert-True "baseline: 有 accept+golden => 含 accept-output/accept-golden-output" (
    ($n1 -contains 'accept-output') -and ($n1 -contains 'accept-golden-output'))

# 合并: 卡里历史遗留的框架件声明必须与基线**去重**(否则同一件在链上出现两次)
$cardSubs = @(
    @{ name = 'prompt'; path = 'prompt.txt'; digest = 'sha256'; collect = ''; ephemeral = $false }
    @{ name = 'station-tmp-log'; path = ''; collect = 'tail -5 /tmp/x.log'; digest = 'sha256'; ephemeral = $true }
)
$mg = @(Merge-EvidenceSubjects $cardSubs @() $false)
# 10(基线) + 2(卡声明) - 1(其中 prompt 与基线同 path, 去重) = 11
# O-56 (2026-09-25): 10 -> 9 —— `accept-cmds` 已改**条件列**（无 accept 的卡站上**永不产出**该件）。
#   与 §218 那条同性质: **合法演进**（判据缺陷修复），故改期望值而非改代码。
# ★ A2 (2026-09-29): 9 -> 10(基线) ⇒ 合并结果 11 —— 基线新增一件（`executor-trace`）。
Assert-True "merge: 基线12 + 卡声明2 - 重复1 = 13" ($mg.Count -eq 13)   # ★ 2026-10-12: 基线 10→11（同 +`d7-phases`）；★ 2027-01-02: 11→12（+`d7-guards`）
Assert-True "merge: 卡声明与基线同 path 只出现一次" ((@($mg | Where-Object { $_.path -eq 'prompt.txt' })).Count -eq 1)
$tmp = @($mg | Where-Object { $_.name -eq 'station-tmp-log' })
Assert-True "merge: 卡特有 subject 保留(collect/ephemeral 未丢)" (
    $tmp.Count -eq 1 -and $tmp[0].collect -eq 'tail -5 /tmp/x.log' -and $tmp[0].ephemeral -eq $true)
Assert-True "merge: 五键齐备(免得下游取键得 null 静默传播)" (
    (@($mg | Where-Object { -not ($_.Contains('name') -and $_.Contains('path') -and
                                $_.Contains('collect') -and $_.Contains('digest') -and
                                $_.Contains('ephemeral')) })).Count -eq 0)
# 合并必须**透传** ephemeral: 若 Merge 这一环把 ephemeral 吃成缺省 false, 基线里那两条 review 断言
#   就只是"函数返回值好看", 发射到 run.json 的形状仍是 false ⇒ 缺口照旧。断言合并**结果**而非仅基线。
Assert-True "merge: review 件经合并后仍 ephemeral=true(透传, 非仅基线好看)" (
    (@($mg | Where-Object { $_.name -eq 'review' -and $_.ephemeral -eq $true })).Count -eq 1)

# O-37 补足 (2026-09-24): run.json 的 subjects 也要带 `state` 足迹 —— merge 结果**透传**卡声明
#   与基线的 state, 使"collect 用 state 拉了文件"这件事**在元数据里有痕**(而非 collect 侧二次取卡对账)。
#   两个方向都证: ①有声明者透传到合并结果; ②无声明者缺省空串(保六键纯净, 不插 null)。
$cardSubsSt = @(@{ name = 'station-reality'; path = 'station-reality.json'; collect = ''; digest = 'sha256'; ephemeral = $false; state = 'out/station-reality.json' })
$mgSt = @(Merge-EvidenceSubjects $cardSubsSt @() $false)
$srSt = @($mgSt | Where-Object { $_.name -eq 'station-reality' })
Assert-True "merge: 卡声明 state 透传到合并结果(run.json 留痕)" ($srSt.Count -eq 1 -and $srSt[0]['state'] -eq 'out/station-reality.json')
Assert-True "merge: 未声明 state 的件缺省空串(保六键纯净, 不插 null)" ((@($mgSt | Where-Object { $_.state -eq '' })).Count -ge 9)

# 路B 的核心目的: **无 manifest 的卡**(= 71 个真实 run 的来源)也能拿到非空声明 ⇒ 不再是 recipe v1
$m0 = @(Merge-EvidenceSubjects @() @() $false)
Assert-True "merge: 空卡仍得 12 件(=> 不再退化为 recipe v1)" ($m0.Count -eq 12)   # ★ 2026-10-12: 10→11（同 +`d7-phases`）；★ 2027-01-02: 11→12（+`d7-guards`）

# --- O-15/AUDIT (2026-09-21): claude 备路按路基线(证据面到齐 => recipe v2) ---
# 该路归档件集 = opencode 子集 + stderr, 无 judgment-record 等远端合成批件
$cb = @(Get-ClaudeFrameworkSubjects @() $false)
$cbn = @($cb | ForEach-Object { $_.name })
Assert-True "claude: 无 accept/golden => 6 件" ($cb.Count -eq 6)   # ★ 2027-01-02: 5→6（+`d7-guards`·ephemeral）
Assert-True "claude: 含 agent-output/prompt/stderr/card" (
    ($cbn -contains 'agent-output') -and ($cbn -contains 'prompt') -and
    ($cbn -contains 'stderr') -and ($cbn -contains 'card'))
# W1b/W4 收口: 与主路同理(该路 run 一样可被 review ⇒ 一样落 review.json) ⇒ 两条件同时断言
$crb = @($cb | Where-Object { $_.name -eq 'review' })
Assert-True "claude baseline: 含 review 件且 ephemeral=true(否则重演同一条 undeclared 缺口)" (
    $crb.Count -eq 1 -and $crb[0].path -eq 'review.json' -and $crb[0]['ephemeral'] -eq $true)
# ★ 2027-01-02：本路落盘点也调 `Write-D7GuardSink`（L5154）⇒ 同主路补 `d7-guards`（ephemeral）。
$cgb = @($cb | Where-Object { $_.name -eq 'd7-guards' })
Assert-True "claude baseline: 含 d7-guards 件(path=d7-guards.json) 且 ephemeral=true" (
    $cgb.Count -eq 1 -and $cgb[0].path -eq 'd7-guards.json' -and $cgb[0]['ephemeral'] -eq $true)
# 负向自证: claude 基线**不得**混入 opencode 专用件, 否则每 run 假报缺件(噪声判据)
Assert-True "claude: 无 judgment-record/workdiff/sessmeta/attach/mishap" (-not (
    ($cbn -contains 'judgment-record') -or ($cbn -contains 'workspace-diff') -or
    ($cbn -contains 'session-meta') -or ($cbn -contains 'attach-manifest') -or
    ($cbn -contains 'progress-trace') -or ($cbn -contains 'accept-cmds') -or ($cbn -contains 'golden-cmd')))

$cb1 = @(Get-ClaudeFrameworkSubjects @('echo ok') $true)
$cbn1 = @($cb1 | ForEach-Object { $_.name })
Assert-True "claude: 有 accept+golden => 8 件" ($cb1.Count -eq 8)   # ★ 2027-01-02: 7→8（+`d7-guards`）
Assert-True "claude: 含 accept-output/accept-golden-output" (
    ($cbn1 -contains 'accept-output') -and ($cbn1 -contains 'accept-golden-output'))

# 合并: claude 走 baselineFn 分支 —— 空卡 => 得 claude 基线(6), 不掺主路 12 件
$cmg = @(Merge-EvidenceSubjects @() @() $false { param($ac,$ga) Get-ClaudeFrameworkSubjects $ac $ga })
Assert-True "claude merge: 空卡 => 6 件(claude 基线, 而非主路 12)" ($cmg.Count -eq 6)   # ★ 2027-01-02: 5→6（+`d7-guards`）
# 去重: 卡声明与 claude 基线同 path(prompt.txt)只出现一次
$csubs = @(
    @{ name = 'prompt'; path = 'prompt.txt'; digest = 'sha256'; collect = ''; ephemeral = $false }
    @{ name = 'station-tmp-log'; path = ''; collect = 'tail -5 /tmp/x.log'; digest = 'sha256'; ephemeral = $true }
)
$cmg2 = @(Merge-EvidenceSubjects $csubs @() $false { param($ac,$ga) Get-ClaudeFrameworkSubjects $ac $ga })
Assert-True "claude merge: 基线6 + 卡声明2 - 重复1 = 7" ($cmg2.Count -eq 7)   # ★ 2027-01-02: 6→7（+`d7-guards`）
Assert-True "claude merge: prompt.txt 只出现一次" ((@($cmg2 | Where-Object { $_.path -eq 'prompt.txt' })).Count -eq 1)
Assert-True "claude merge: 卡特有件保留" ((@($cmg2 | Where-Object { $_.name -eq 'station-tmp-log' })).Count -eq 1)
# baselineFn 缺省(主路调用点)不传时行为不变 => 既有的合并仍成立(防退化; O-56: 10 -> 9; A2: 9 -> 10)
$defmg = @(Merge-EvidenceSubjects @() @() $false)
Assert-True "claude merge: 缺省 baselineFn 仍得主路 12 件(未破坏主路调用)" ($defmg.Count -eq 12)   # ★ 2026-10-12: 10→11（同 +`d7-phases`）；★ 2027-01-02: 11→12（+`d7-guards`）

# --- O-15/AUDIT (2026-09-21): auto-fallback 触发判定(纯函数, rc 表) ---
# 正向: 只认 rc=6(引擎死锁/超时)才切 claude 备路
Assert-True "fallback: rc=6 => true(引擎死锁/超时才兜底)" (Test-FallbackEligible 6)
# 负向: 任务真实结果/基建门**不得**触发 fallback(否则掩盖真实错误)
$noFallback = ($true)
foreach ($rc in @(0, 1, 5, 9, 10, 12, 24, 13)) {
    if (Test-FallbackEligible $rc) { $noFallback = $false }
}
Assert-True "fallback: rc in {0,1,5,9,10,12,24,13} 均不触发(不掩盖真实错误)" $noFallback

# --- C1 (2026-09-21): 「引擎**明确拒绝**」(ctx 超限 400) 必须从 rc=6 里分出来 → rc=14 ---
# 为什么: rc=6 的语义是"引擎在预算内产不出终态" ⇒ 备路该兜; 而 ctx 超限是**引擎秒回 400、
#   客户端不识别而挂死**(O-21/O-23 + 社区 anomalyco/opencode#11286 已定性) ⇒ **换后端也兜不住**
#   (ctx 不够, 换到哪都不够) ⇒ 让备路兜它 = 白烧一轮 + 把配置问题伪装成引擎问题。
Assert-True "ctxoverflow: llama.cpp 逐字串 ⇒ true" (
    Test-CtxOverflowError 'Error: request (12536 tokens) exceeds the available context size (8192 tokens)')
Assert-True "ctxoverflow: 异常类名 ContextOverflowError ⇒ true" (
    Test-CtxOverflowError 'ContextOverflowError: request (62079 tokens) exceeds ...')
Assert-True "ctxoverflow: 普通 agent 输出 ⇒ false(不误判)" (
    -not (Test-CtxOverflowError "I finished the task. All tests pass. context was sufficient."))
Assert-True "ctxoverflow: 空/null ⇒ false(不抛)" (
    (-not (Test-CtxOverflowError '')) -and (-not (Test-CtxOverflowError $null)))
Assert-True "ctxoverflow: 只提到 context 但非该串 ⇒ false(判据刻意不宽泛)" (
    -not (Test-CtxOverflowError 'the context window is large enough; timeout after 10s'))
# ⚠ 实弹 (2026-09-21) 逐字取自真实站的 opencode 错误体 —— **形态 B**(客户端/SDK 侧长度校验)。
#   它与形态 A(引擎侧 llama.cpp 400)**落点不同**: B 是**快速失败 rc=1**, A 是**挂死 ⇒ rc=6**。
#   两类都要认(否则形态 B 混在"agent 自己失败"里看不出), 但**只有 A 才改 rc**(见下)。
$formBReal = 'Error: {"message":"Message too long: 104003 tokens exceeds the 32768-token context window. Try increasing the Context Length in Model settings, or shorten the conversation.","type":"invalid_request_error","param":"messages","code":"context_length_exceeded"}'
Assert-True "ctxoverflow: 形态B 真实错误体 ⇒ true(实弹逐字)" (Test-CtxOverflowError $formBReal)
Assert-True "ctxoverflow: 形态B 错误码单独出现也认" (Test-CtxOverflowError '{"code":"context_length_exceeded"}')
# 是否改写 rc —— 纯函数, 正负双向 + 不掩盖性
Assert-True "ctxcode: 形态A(rc=6)+命中 ⇒ 14(分出来, 阻止备路兜错)" (
    (Resolve-CtxOverflowCode -code 6 -isOverflow $true) -eq 14)
Assert-True "ctxcode: 形态B(rc=1)+命中 ⇒ **维持 1**(不掩盖 rc=1 的其它含义)" (
    (Resolve-CtxOverflowCode -code 1 -isOverflow $true) -eq 1)
Assert-True "ctxcode: 未命中 ⇒ 原码不变(6/1/0/9 抽查)" (
    ((Resolve-CtxOverflowCode -code 6 -isOverflow $false) -eq 6) -and
    ((Resolve-CtxOverflowCode -code 1 -isOverflow $false) -eq 1) -and
    ((Resolve-CtxOverflowCode -code 0 -isOverflow $false) -eq 0) -and
    ((Resolve-CtxOverflowCode -code 9 -isOverflow $false) -eq 9))

# --- P3 (2026-09-21): claude 备路**站上化**（按 sensitivity 分流） ---
# 目标: `local-only` 卡的 claude 通道必须跑在**站上**并打**站上本地引擎**(物理不出网);
#   站上不可用 ⇒ **fail-closed**(绝不退回主控本地 —— 那会打云端 OpenRouter = 出网)。
# 选站纯函数: **优先排除刚 rc=6 的那一站**(它的引擎可能已被 wedge), 但不丢掉它(放最后)。
Assert-True "station: avoid='B' ⇒ 异站优先且被排除者排最后 (A,C,B)" (
    ((Resolve-ClaudeStationCandidates -Avoid 'B' -Stations @('A', 'B', 'C')) -join ',') -eq 'A,C,B')
Assert-True "station: avoid='' ⇒ 原序 (A,B,C)" (
    ((Resolve-ClaudeStationCandidates -Avoid '' -Stations @('A', 'B', 'C')) -join ',') -eq 'A,B,C')
Assert-True "station: 只有被排除的那一站 ⇒ **仍返回它**(不因排除而丢候选)" (
    ((Resolve-ClaudeStationCandidates -Avoid 'A' -Stations @('A')) -join ',') -eq 'A')
Assert-True "station: 候选为空 ⇒ 空数组(调用方据此 fail-closed)" (
    (@(Resolve-ClaudeStationCandidates -Avoid 'A' -Stations @()).Count) -eq 0)
# ⚠ 2026-09-21 复查发现的**交互缺陷**: pref(卡的 model 指向的站) 会**覆盖率** avoid —— 而兜底场景下
#   pref 常正是刚死锁的那一站 ⇒ 不修就等于"避免死锁站"被架空。规则①(avoid)必须胜过规则②(pref)。
Assert-True "station: pref=B, avoid=B ⇒ **avoid 胜**(B 垫底, 不是第一)(复查修掉的交互缺陷)" (
    ((Resolve-ClaudeStationCandidates -Avoid 'B' -Stations @('A','B','C') -Preferred 'B') -join ',') -eq 'A,C,B')
Assert-True "station: pref=B, avoid='' ⇒ pref 提前 (B,A,C)" (
    ((Resolve-ClaudeStationCandidates -Avoid '' -Stations @('A','B','C') -Preferred 'B') -join ',') -eq 'B,A,C')
Assert-True "station: pref=C, avoid=B ⇒ pref 提到最前 (C,A,B)" (
    ((Resolve-ClaudeStationCandidates -Avoid 'B' -Stations @('A','B','C') -Preferred 'C') -join ',') -eq 'C,A,B')
Assert-True "station: pref 不在候选集 ⇒ 顺序不变(不因未知 pref 而丢站)" (
    ((Resolve-ClaudeStationCandidates -Avoid '' -Stations @('A','B') -Preferred 'Z') -join ',') -eq 'A,B')
# 结构性断言(安全带): ① 判据按**后端属性**参数化(P2 的核心), 不再硬编码 $true;
#   ② 站上不可用时**明确 return 4**(fail-closed)且**不**回退本地 spawn。
Assert-True "station: 判据已参数化 -backendEgress (-not \$backendLocal)(P2 的核心; D7 起与位置解耦)" (
    $content.Contains('-backendEgress (-not $backendLocal)'))
Assert-True "station: 分流判据 = local-only **或** 路由声明了站(D7 拆成两个量)" (
    $content.Contains('$useStation = $backendLocal -or [bool]$r[''station''] -or [bool]$PreferredStation'))
# ⚠ O-125 候选① (2026-09-30): 原字面量 `$backendLocal = ($sens -eq 'local-only')` **已不存在**
#   （判定改由纯函数 `Resolve-CardBackendLocal`）⇒ 本守卫的字面量随之更新；
#   ★ **不变式一个字没改**: 后端属性**仍与位置解耦**（判定输入 = 档位 + 卡面 `backend`，**不含站**）。
Assert-True "station: 后端属性独立于位置(判定输入 = 档位 + 卡面 backend; 不含站)(D7 拆锁)" (
    $content.Contains('$br = Resolve-CardBackendLocal -Sensitivity $sens -Backend ([string]$fm[''backend''])'))
Assert-True "station: 站上不可用 ⇒ fail-closed(有 REJECT 行 + return 4, 且该分支内无 Invoke-ClaudeFly 回退)" (
    $content.Contains('REJECT local-only-no-station-engine (exit 4)'))
$iNoSt = $content.IndexOf('REJECT local-only-no-station-engine')
$iBlk  = $content.IndexOf('$useStation = $backendLocal -or [bool]$r[''station''] -or [bool]$PreferredStation')
$blkSeg = $content.Substring($iBlk, $iNoSt - $iBlk)
Assert-True "station: fail-closed 分支里**没有**主控本地 spawn(回退=出网)" (
    -not ($blkSeg -match 'Invoke-ClaudeFly\s'))
Assert-True "station: 两处 runner 调用点都已分流(首跑 + resume)" (
    ([regex]::Matches($content, 'Invoke-ClaudeFly-Station -hostName')).Count -ge 2)
# ⚠ 位置断言 —— 2026-09-21 **实弹踩到的顺序 bug**: 初版把 `$stPref` 块放在 `$useStation` 赋值
#   **之前** ⇒ PS 未定义变量为 `$null` ⇒ `if ($useStation)` 为假 ⇒ 走旧的 `REJECT claude-station`
#   分支 ⇒ `local-only` 卡被旧语义误拒。**夹具当时全绿**(它只查"串在不", 查不出顺序) ⇒ 补此条。
#   ⚠ O-124 候选① (2026-09-30): 两行**字面量都改过**（`$useStation` 增 `-or [bool]$PreferredStation`；
#     `$stPref` 由 `''` 改为 `[string]$r['station']` + 回落行）⇒ 本条断言的字面量随之更新 ——
#     **守卫的语义一个字没改**（仍钉"赋值早于使用"）。
#   ⚠ O-125 候选① (2026-09-30): `$useStation` 的字面量**再改一次**（`($sens -eq 'local-only')` ⇒ `$backendLocal`）
#     ⇒ 同法更新；★ **并补一条同族的次序守卫**（见下）:`$backendLocal` 的解析块也必须早于 `$useStation`
#     —— 这**不是假想**: 本次实现时第一版正是把它放在 `$useStation` 之后（PS 下 `$null` ⇒ 假 ⇒ 静默走错通道）。
$iUse = $content.IndexOf('$useStation = $backendLocal -or [bool]$r[''station''] -or [bool]$PreferredStation')
$iPref = $content.IndexOf('$stPref = [string]$r[''station'']')
Assert-True "station: \$useStation 赋值**早于** \$stPref 使用(实弹踩到的顺序 bug)" (
    $iUse -gt 0 -and $iPref -gt 0 -and $iUse -lt $iPref)
$iBr = $content.IndexOf('$backendLocal = $br[''local'']')
Assert-True "station: \$backendLocal 解析**早于** \$useStation 使用(同族的顺序硬约束)" (
    $iBr -gt 0 -and $iUse -gt 0 -and $iBr -lt $iUse)

# --- D7 (2026-09-25): **站上 claude + OpenRouter**（撤掉"站上 ⇒ 必不出网"那把锁） ---
# 锁的形态: `$useStation = ($sens -eq 'local-only')` 让"跑在站上"与"不出网"互为充要
#   ⇒ 站上 claude **永远配不了 OpenRouter**(真正想跑的形态)。D7 把它拆成两个独立量。
Assert-True "D7: 旧闸已撤除(无 `REJECT claude-station=` 残留)" (
    -not $content.Contains('REJECT claude-station=$'))
Assert-True "D7: 替代闸 = 站上 egress 模式打 local/* id ⇒ 前置拒(fail-closed)" (
    $content.Contains('REJECT claude-station-egress-local-id'))
Assert-True "D7: 站不可用 ⇒ 拒跑并列出替代站(**不静默换站**, 用户裁定 2026-09-25)" (
    $content.Contains('REJECT claude-station-unavailable='))
Assert-True "D7: 站上 egress 就绪判据是**独立函数**(不是引擎就绪)" (
    $content.Contains('function Test-StationClaudeEgressReady'))
Assert-True "D7: 该判据含 claude bin + 站上 openrouter.key 两条" (
    $content.Contains('command -v claude') -and $content.Contains('$HOME/.config/rpc/openrouter.key'))
# egress 分支**不得**复用引擎就绪探针 —— 那会要求先 infer-load, 而该模式物理上不需要引擎(实测)。
$iM2 = $content.IndexOf('模式② (2026-09-25)')
$iEg = $content.IndexOf('CLAUDE_EGRESS_STATION_SELECT')
Assert-True "D7: egress 分支内**不**调 Test-StationEngineReady(该模式不需要引擎)" (
    $iM2 -gt 0 -and $iEg -gt $iM2 -and
    -not ($content.Substring($iM2, $iEg - $iM2) -match 'Test-StationEngineReady'))
Assert-True "D7: 站上脚本有 or 分支(OpenRouter 三件套语义)且 API_KEY 显式置空" (
    $content.Contains('"ANTHROPIC_BASE_URL":"https://openrouter.ai/api"') -and
    $content.Contains('"ANTHROPIC_API_KEY":""'))
Assert-True "D7: or 模式缺站上 openrouter.key ⇒ 站上脚本 fail-closed(不回落本地引擎)" (
    $content.Contains('缺 $ORKEYF ⇒ fail-closed'))
Assert-True "D7: 站上 --model 实参按后端分(local=引擎别名 main / or=真 id)" (
    $content.Contains('$stModelAlias = if ($backendLocal) { ''main'' } else { $id }'))
Assert-True "D7: 两处 runner 调用点都传 -Mode/-ModelId(站上 settings 按后端分叉)" (
    ([regex]::Matches($content, '-WorkDir \$stWorkDir -Mode \$stMode -ModelId \$stModelId')).Count -ge 2)
Assert-True "D7: 站上脚本调用透传 mode/model-id(第 5/6 个实参)" (
    $content.Contains('$p3id'' ''$Mode'' ''$ModelId'))
# ⚠ 2026-09-25 实测踩到(同族第 2 例): `Invoke-RemoteScript` 早在 2026-09-24 补过 CRLF→LF 归一(R9 根因),
#   但 `Invoke-ClaudeFly-Station` **自写文件**、绕过那道归一 ⇒ Windows checkout 下站上 `set -uo pipefail\r`
#   失败(`rc=7`) ⇒ 站上 claude 路径**整条**不可用(含 P3 原有的 local-only 支)。故就地补归一 + 护栏。
Assert-True "D7: 生成站上脚本时做 CRLF→LF 归一(本函数自写文件, R9 那道保护不到)" (
    $content.Contains('$runSh = $runSh -replace "`r`n", "`n"'))
# ⚠ 2026-09-25 实测踩到(同族第 3 例): O-31 把站上临时名"固定名 → $PFX 前缀"时**丢了 `/tmp/`**,
#   而脚本已 `cd "$WORK"` ⇒ 相对路径解析到工作区 ⇒ `没有那个文件或目录` ⇒ 首跑+续跑均 rc=7。
#   (O-31 注记自认"站上实机并发复跑未做" ⇒ 这正是漏掉的。) 故钉住**绝对路径**形态。
Assert-True "D7: 站上脚本的 stdin/out/err 引用带 /tmp/(O-31 前缀化时丢过 ⇒ 实测 rc=7)" (
    $content.Contains('"/tmp/${PFX}_in.txt"') -and
    $content.Contains('"/tmp/${PFX}_out.txt"') -and
    $content.Contains('"/tmp/${PFX}_err.txt"'))
# ROUTE_TABLE 真值断言(用**提取出来的真表**, 不是文本 grep): 三别名同 id、站分别 A/B/C、cli=claude。
Assert-True "D7: ROUTE_TABLE claude-a/-b/-c = 同一 id + station A/B/C + cli=claude" (
    $Script:ROUTE_TABLE['claude-a']['station'] -eq 'A' -and
    $Script:ROUTE_TABLE['claude-b']['station'] -eq 'B' -and
    $Script:ROUTE_TABLE['claude-c']['station'] -eq 'C' -and
    $Script:ROUTE_TABLE['claude-a']['id'] -eq $Script:ROUTE_TABLE['claude']['id'] -and
    $Script:ROUTE_TABLE['claude-c']['id'] -eq $Script:ROUTE_TABLE['claude']['id'] -and
    $Script:ROUTE_TABLE['claude-a']['cli'] -eq 'claude' -and
    $Script:ROUTE_TABLE['claude']['station'] -eq '')
# ⚠ "优先选与死锁站不同的一站"这条 **2026-09-21 复查时实测未生效**(只读 env, 而无人填 env):
#   ⇒ 兜底调用点必须把主路死锁站传进来; 且 `$avoid` 必须**优先取参数**(env 降级为手工覆盖通道)。
Assert-True "station: AUTO_FALLBACK 调用点把主路死锁站传进来(-AvoidStation \$station)" (
    $content.Contains('-taskType $taskType -AvoidStation $station'))
Assert-True "station: \$avoid **优先取参数**, env 降级为手工覆盖通道" (
    $content.Contains('$avoid = if ($AvoidStation) { $AvoidStation } elseif ($env:AGENT_AVOID_STATION)'))
# 位置断言(结构性, 守"四处一致"的不变式): 检测必须**早于**台账 `$line = …$code…` —— 否则
#   台账说 6、进程返 14(以及 run.json/TASK_DONE 与 fallback 判定各自打架) ⇒ 自己造一次"rc 不可信"。
$iCtx = $content.IndexOf('Test-CtxOverflowError $agentOutText')
$iLed = $content.IndexOf('$line = "$ts,$proj,$id,$sens,$code,$queue_s,$run_s"')
Assert-True "ctxoverflow: 检测点存在且**早于台账行**(四处 $code 一致性)" (
    $iCtx -gt 0 -and $iLed -gt 0 -and $iCtx -lt $iLed)
Assert-True "ctxoverflow: 检测**早于** AUTOFALLBACK 判定点(否则备路仍会被触发)" (
    $iCtx -lt $content.IndexOf('$AutoFallback -and $effectiveCli -eq ''opencode'''))

# --- P0 止血 (2026-09-21): sensitivity × **后端出网性** 硬闸 ---
# 洞: local-only 硬闸三处判据一律只判 `^opencode/`, 而 claude 备路(直接入口 + AUTO_FALLBACK
#   入口)无 sensitivity 判据 ⇒ local-only 卡的 prompt 可**实际出网**(破 DESIGN §358 不变式)。
# ⚠ **同日撤回**了一条 `sanitized × 可能训练` 规则 —— 理由见 Get-SensitivityBackendReject 的留档
#   注释(①与档位定义冲突: sanitized 抹完 = public; ②不对称 ⇒ 虚假安心; ③"免费档可能训练"是使用
#   免费额度的固有代价)。⇒ 本夹具只剩"出网"这一维; **探针的 C/D 例反向守卫"不许再加回那条闸"**。
Assert-True "reject: local-only + 出网后端 => 'local-only+egress'" (
    (Get-SensitivityBackendReject -sensitivity 'local-only' -backendEgress $true) -eq 'local-only+egress')
Assert-True "reject: local-only + 本地引擎(不出网) => 放行" (
    (Get-SensitivityBackendReject -sensitivity 'local-only' -backendEgress $false) -eq '')
Assert-True "reject: sanitized + 出网后端 => 放行(无'训练档'判据 —— 那条规则已撤回)" (
    (Get-SensitivityBackendReject -sensitivity 'sanitized' -backendEgress $true) -eq '')
Assert-True "reject: public + 出网后端 => 放行(public 是唯一无闸档)" (
    (Get-SensitivityBackendReject -sensitivity 'public' -backendEgress $true) -eq '')
Assert-True "reject: 缺省(空 sensitivity) + 出网后端 => 放行(与既有三处闸'缺省=public'一致)" (
    (Get-SensitivityBackendReject -sensitivity '' -backendEgress $true) -eq '')
# 覆盖(结构): 判据必须在**两个入口都真被调用** —— 只判一处会漏(这正是本洞的成因)。
# ⚠ P3 (2026-09-21) 更新: 原断言要求两处**都**是 `-backendEgress $true`(P0 期的实现细节)。
#   分流后**有意**不同: 兜底入口起的 claude 在**主控本地**(=云端=出网) ⇒ `$true`;
#   直接入口按**后端属性** ⇒ `(-not $backendLocal)`(站上本地时不出网)。故断言改为:
#   "两处都调判据" + "两种输入形式都在"(后者正是 P2 的核心, 单列一条以防被改回硬编码)。
#   ⚠ D7 (2026-09-25): 直接入口的入参由 `$useStation` 改为 `$backendLocal` —— **值等价**,
#     但语义**独立于位置**(站上也能出网) ⇒ 断言同步。
Assert-True "reject: 判据在两个入口均被调用(直接入口 + 兜底入口)" (
    ([regex]::Matches($content, [regex]::Escape('Get-SensitivityBackendReject -sensitivity $sens -backendEgress'))).Count -ge 2)
Assert-True "reject: 兜底入口用 \$true(主控本地=出网), 直接入口用 (-not \$backendLocal) 按后端属性" (
    $content.Contains('Get-SensitivityBackendReject -sensitivity $sens -backendEgress $true') -and
    $content.Contains('Get-SensitivityBackendReject -sensitivity $sens -backendEgress (-not $backendLocal)'))
Assert-True "reject: 两条路径的拒绝串可分辨路径(claude-direct / fallback 均在)" (
    $content.Contains('(claude-direct, $id)') -and $content.Contains('(fallback, $fbModel)'))

# --- P4 (2026-09-21): claude 通道的**独立预算** `fallback-timeout-s` ---
# 缺陷: 备路是被主路失败**触发**的, 却继承同一张卡的 `timeout_s`; 而主路往往正是**耗尽**预算才
#   rc=6(实测 fallback-deadlock 卡 `timeout_s:10` 就是被 `timeout 10` 掐断) ⇒ 备路 = "用别人烧剩的"
#   ⇒ 必然立刻超时 ⇒ **白切**。修法: claude 通道用自己的首跑预算。
$bA = Resolve-ClaudeBudget -timeoutS 900 -fallbackTimeoutS 0 -continueTimeoutS 0
Assert-True "budget: 卡未设 fallback => first 回落 timeout_s(不回归)" (
    $bA['first'] -eq 900 -and $bA['first_src'] -eq 'timeout_s')
Assert-True "budget: 卡未设 fallback => resume 跟随 first(=900)" ($bA['resume'] -eq 900)
$bB = Resolve-ClaudeBudget -timeoutS 10 -fallbackTimeoutS 120 -continueTimeoutS 0
Assert-True "budget: 卡设了 fallback => first 用它(120) 且来源可判" (
    $bB['first'] -eq 120 -and $bB['first_src'] -eq 'fallback-timeout-s')
# ⚠ 行为变更点: resume 的**原**缺省是 timeout_s, 现改为跟随 first —— 否则"设了 fallback 但没设
#   continue"的卡会"首跑用备路预算、续接回落主路预算"(错配)。此断言守住该变更。
Assert-True "budget: fallback 生效时 resume 跟随 first(120), **不**回落主路 10" ($bB['resume'] -eq 120)
$bC = Resolve-ClaudeBudget -timeoutS 10 -fallbackTimeoutS 120 -continueTimeoutS 30
Assert-True "budget: continue-timeout-s > 0 时优先(30)" ($bC['resume'] -eq 30)
Assert-True "budget: 畸形/非正值一律回落(fallback=-1 => 取 timeout_s 7)" (
    (Resolve-ClaudeBudget -timeoutS 7 -fallbackTimeoutS -1 -continueTimeoutS -1)['first'] -eq 7)
# ⚠ 卡键必须同时进 `Get-FrontMatter` 的**预置键集** —— 通用键分支有 `ContainsKey` 白名单门,
#   否则卡里写了也会被**静默丢弃**(该门的历史坑见 evidence-manifest/accept-golden 注释)。
$ftsCard = Join-Path $tmpCards 'fallback-budget.md'
@"
---
proj: paper
task: budget parse test
model: claude
sensitivity: public
timeout_s: 10
fallback-timeout-s: 77
---
body
"@ | Set-Content $ftsCard -Encoding utf8
Assert-True "budget: 卡里的 fallback-timeout-s 真能解析进 front-matter(白名单不丢)" (
    ([int]((Get-FrontMatter $ftsCard)['fallback-timeout-s'])) -eq 77)
Assert-True "budget: 未写该键的卡 => 归一为 0 sentinel(不是空串/异常)" (
    ([int]((Get-FrontMatter $plainCard)['fallback-timeout-s'])) -eq 0)

# --- O-15/AUDIT (2026-09-21): claude 本地备路的判据 shell 语义 = bash(本地 Git Bash) ---
# 定案: 卡的 accept/accept-golden **一律 bash 语义**; 两条路只差执行机器与 cwd, 不差 shell。
#   (原用 PowerShell Invoke-Expression ⇒ 实测 `true` 得 rc=1 ⇒ 即使 claude 成功 accept 也必判失败)
$lb = Resolve-LocalBash
Assert-True "bash: 解析到本地 Git Bash 且**不是** WSL 的 system32\bash.exe" ($lb -ne '' -and $lb -notmatch 'system32')
# `true` 是 bash 内建; 在 PS 里 `Invoke-Expression 'true'` 会抛 ⇒ 这正是本次修掉的"判据级假红灯"
$fmLog = Join-Path $env:TEMP 'fm_bash_semantics.log'
Assert-True "bash: 'true' => rc 0 (PS Invoke-Expression 会得 1 = 本次修的 bug)" (
    (Invoke-LocalBashCmd -bashPath $lb -cmd 'true' -cwd $env:TEMP -logFile $fmLog) -eq 0)
Assert-True "bash: 'false' => rc 非 0(判据真能 FAIL, 非恒过)" (
    (Invoke-LocalBashCmd -bashPath $lb -cmd 'false' -cwd $env:TEMP -logFile $fmLog) -ne 0)
Remove-Item $fmLog -ErrorAction SilentlyContinue

# --- 2026-09-21: claude 备路型号必须**经 OpenRouter 可服务**(不能是 Claude 原生 id) ---
# 实测依据: claude-opus-4-7 / claude-sonnet-4-5 / claude-opus-4-1 经 OpenRouter **全部 403**
#   `This model is not available in your region.`(Claude 原生 id 被路由到真实 Anthropic 上游);
#   而 thinkingmachines/*:free 与 nvidia/*:free 可用。故这里守的是**不变量**而非具体型号。
$rtc = $Script:ROUTE_TABLE['claude']; $rto = $Script:ROUTE_TABLE['claude-opus']
Assert-True "route: claude 备路型号非 Claude 原生 id(否则经 OpenRouter 403 地区墙)" ("$($rtc.id)" -notmatch '^claude-')
Assert-True "route: claude-opus 备路型号非 Claude 原生 id" ("$($rto.id)" -notmatch '^claude-')
Assert-True "route: 备路型号形如 OpenRouter id(含 /)" ("$($rtc.id)" -match '/' -and "$($rto.id)" -match '/')
Assert-True "route: claude/claude-opus 仍 station=''(本地执行, 不走 ssh)" ("$($rtc.station)" -eq '' -and "$($rto.station)" -eq '')
Assert-True "route: claude/claude-opus 仍 cli='claude'" ("$($rtc.cli)" -eq 'claude' -and "$($rto.cli)" -eq 'claude')
# env AGENT_FALLBACK_MODEL 覆盖需能解析 ⇒ 必须有 full-id 直传条目
Assert-True "route: 备路型号有 full-id 直传条目(env AGENT_FALLBACK_MODEL 才能解析)" (
    $Script:ROUTE_TABLE.ContainsKey("$($rtc.id)"))
# 备路两型号均为 `:free` —— 这是 OPEN-ISSUES「备路全档依赖'免费模型允许训练'开关 + 免费日额度」
#   那条登记的**事实前提**。若谁把备路换成付费型号, 这条会亮提醒同步那条登记(与闸无关: 那条
#   `sanitized × 可能训练` 规则已于 2026-09-21 撤回, 见上)。
Assert-True "route: 备路两型号均为 :free(⇒ OPEN-ISSUES 的'依赖免费开关/额度'前提成立)" (
    "$($rtc.id)" -match ':free' -and "$($rto.id)" -match ':free')

# --- 2026-09-21: claude 本地路的 **cwd 接线**(P3 首跑实弹发现的缺陷, 见 Invoke-ClaudeFly 注释) ---
#   缺陷形态: `Invoke-ClaudeFly` 的 `ProcessStartInfo` 不设 `WorkingDirectory` ⇒ 子进程继承**控制台** cwd
#   (常态 `d:\RPC`), 而 prompt 用**相对路径**引用附件(`.attach/<name>`)且附件落在 `<projRoot>\.attach`
#   ⇒ **附件不可达**。实测: 转录 `~/.claude/projects/D--RPC/<s>.jsonl` 里 `cwd="D:\RPC"` + `tool_use blocks=0`。
# ⚠ 这是**结构断言**(查"接线在不"), **不是行为断言** —— 行为证据只有实弹能给。仍然值得守:
#   去掉 `-cwd` 传参或 `WorkingDirectory` 赋值都不会报错、不会让别的断言变红 ⇒ 没有这条就会**静默回退**。
$flyAst = @($fns) | Where-Object { $_.Name -eq 'Invoke-ClaudeFly' } | Select-Object -First 1
Assert-True "cwd: Invoke-ClaudeFly 存在且形参含 `$cwd" (
    $flyAst -and $flyAst.Extent.Text -match '\$cwd\s*=\s*''''')
Assert-True "cwd: Invoke-ClaudeFly 体内**显式**设 WorkingDirectory(不设则继承控制台 cwd)" (
    $flyAst -and $flyAst.Extent.Text -match '\$psi\.WorkingDirectory\s*=\s*\$cwd')
$cliText = [IO.File]::ReadAllText($cli)
$cwdCallSites = ([regex]::Matches($cliText, 'Invoke-ClaudeFly -argStr [^\r\n]*-budgetS \$\w+(?:Timeout)? -cwd \$projRoot')).Count
Assert-True "cwd: 两个本地调用点(首跑 + resume)都传 -cwd `$projRoot(实测 $cwdCallSites 处)" ($cwdCallSites -eq 2)

# --- W1a (2026-09-21): 后端属性判据 —— 把"型号前缀"换成"后端属性"的结构根因验证 ---
# 背景: 旧判据是白名单式 `-match '^opencode/'`, 每加一个云后端就漏一次(已漏两次: claude 备路 / review judge)。
# 三层断言: ① 函数行为(含**假想云端后端**) ② **真表覆盖率**(每个 id / 每个 judge 都被分类)
#           ③ **结构断言**(AST, 免疫注释): 全仓不再有"按型号前缀判敏感度"的残留。
# ⚠ 这些是**结构/单元**断言 —— 它们证明"接线正确"; **行为证据仍只有实弹能给**(见 REMEDIATION-PLAN §2)。
Assert-True "egress: 站内本地引擎(local/*) => 不出网" ((Get-BackendEgress 'local/gpt-oss-20b') -eq $false)
Assert-True "egress: 站上 openrouter(openrouter/*) => 出网" ((Get-BackendEgress 'openrouter/thinkingmachines/inkling:free') -eq $true)
Assert-True "egress: zen(opencode/*) => 出网" ((Get-BackendEgress 'opencode/nemotron-3-ultra-free') -eq $true)
# ★ 这条是**结构根因**的证明: 一个本仓**不存在**的云后端, 无需改判据即被纳管
Assert-True "egress: ★假想云端后端(brand-new-vendor/*) => 出网(新后端无需改判据)" ((Get-BackendEgress 'brand-new-vendor/some-model:free') -eq $true)
Assert-True "egress: 未知/空 id => 出网(fail-closed, 不默认放行)" ((Get-BackendEgress '') -eq $true -and (Get-BackendEgress 'noslash') -eq $true)

$rtIds = @($Script:ROUTE_TABLE.Values | ForEach-Object { [string]$_['id'] } | Sort-Object -Unique)
$rtEgress = @($rtIds | Where-Object { Get-BackendEgress $_ })
$rtLocal = @($rtIds | Where-Object { -not (Get-BackendEgress $_) })
Assert-True "egress: ROUTE_TABLE 扫 $($rtIds.Count) 个 id => 出网 $($rtEgress.Count) / 站内 $($rtLocal.Count)(两类都必须非空, 防判据恒真恒假)" ($rtIds.Count -gt 0 -and $rtEgress.Count -gt 0 -and $rtLocal.Count -gt 0)

$jtMissing = @($Script:JUDGE_TABLE.Keys | Where-Object {
        -not $Script:JUDGE_TABLE[$_].ContainsKey('egress') -or -not $Script:JUDGE_TABLE[$_].ContainsKey('compliance') })
Assert-True "egress: JUDGE_TABLE 全部 $($Script:JUDGE_TABLE.Keys.Count) 个 judge 都声明 egress+compliance(缺: $($jtMissing -join ','))" ($jtMissing.Count -eq 0)

# judge 三态 —— 与 review 闸**同构**（硬不变式 + 表驱动），故这里等于把闸的行为离线复现
function JudgeReject($alias, $sens) {
    $j = $Script:JUDGE_TABLE[$alias]
    $r = Get-SensitivityBackendReject -sensitivity $sens -backendEgress (Get-JudgeEgress $j)
    if (-not $r) { $r = Get-JudgeComplianceReject -judge $j -sensitivity $sens }
    return $r
}
Assert-True "judge: local-only × egress judge(ultra) => 拒" ((JudgeReject 'ultra' 'local-only') -ne '')
Assert-True "judge: sanitized × egress judge(ultra) => 放行(compliance 声明 public,sanitized)" ((JudgeReject 'ultra' 'sanitized') -eq '')
Assert-True "judge: public × egress judge(ultra) => 放行" ((JudgeReject 'ultra' 'public') -eq '')
Assert-True "judge: sanitized × 本地 judge(main) => 放行" ((JudgeReject 'main' 'sanitized') -eq '')
Assert-True "judge: local-only × 本地 judge(main) => 放行(本地不出网 —— 正是敏感卡该走的路)" ((JudgeReject 'main' 'local-only') -eq '')
Assert-True "judge: local-only × commercial(ENV 注入, 按出网) => 拒" ((JudgeReject 'commercial' 'local-only') -ne '')
Assert-True "judge: 未声明 compliance => 拒(fail-closed, 手工构造)" ((Get-JudgeComplianceReject -judge @{ type = 'local' } -sensitivity 'public') -eq 'judge-compliance-undeclared')

$ocMatch = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.BinaryExpressionAst] -and
            $n.Operator -eq 'Match' -and
            $n.Right.Extent.Text -match 'opencode/' }, $true))
Assert-True "gate: AST 中不再存在 `-match '<...>opencode/' 形式的判据(注释不算) —— 实测 $($ocMatch.Count) 处" ($ocMatch.Count -eq 0)
$gateCalls = ([regex]::Matches($cliText, 'Get-SensitivityBackendReject -sensitivity')).Count
# ★ D7-P3-2（2026-12-13）：6 → 8 —— 两处新增都是**有意的**：
#   ⑦ Council 逐判官敏感度门（不同判官的 egress/compliance 不同 ⇒ 不能只过主判官再复制结论）；
#   ⑧ `Select-Reviewer` 的**候选筛选用**敏感度判据（修既有缺陷：避让换到出网判官后不再过门）。
Assert-True "gate: Get-SensitivityBackendReject 调用点 = 8(实测 $gateCalls) ⚠ 增删闸须同步改本数" ($gateCalls -eq 8)
Assert-True "gate: review 闸已接线 compliance(调用 Get-JudgeComplianceReject)" ($cliText -match 'Get-JudgeComplianceReject -judge')
Assert-True "gate: review 闸已接线 judge 属性(调用 Get-JudgeEgress)" ($cliText -match 'Get-JudgeEgress \$judge')

# --- W1b 裁定 A（2026-09-22）: review 出网前过同一套 scrub + block ---
# 决策被提成**纯函数** `Resolve-ReviewPrompt` ⇒ 这里给的是**行为证据**（不是"接线在不"），
#   因为返回值里带**真正要送出去的文本** —— 正是"行为证据不必依赖实弹"的那条路。
# ⚠ 样串一律**按段拼接**（不写字面量）: ① 本地 `secrets` 门禁会拦未掩码的 `sk-` 样串（它要求掩码或白名单）；
#   ② 远端 GitHub push-protection 另外会拦 `PRIVATE KEY` 字面量。两处都不是"能糊过去的东西"，故与
#   `_scrubber_coverage_test.ps1` 同法处理。
$SAMPLE_LEAKY = 'api key: ' + 'sk-' + 'a8bprobe1234567890abcdef' + ' and path D:\Paper\agent-out\secret.xlsx'
$revSend = Resolve-ReviewPrompt -prompt $SAMPLE_LEAKY -sensitivity 'public'
Assert-True "review: public => 原样发出(不抹, 保住评审保真度)" (
    $revSend['action'] -eq 'send' -and $revSend['reason'] -eq 'as-is' -and $revSend['prompt'] -eq $SAMPLE_LEAKY)
$revScrub = Resolve-ReviewPrompt -prompt $SAMPLE_LEAKY -sensitivity 'sanitized'
Assert-True "review: sanitized => 发出的是**被抹后**的文本(原文消失 + 出现占位符)" (
    $revScrub['action'] -eq 'send' -and $revScrub['reason'] -eq 'scrubbed' -and
    -not ($revScrub['prompt'] -like '*sk-a8bprobe*') -and $revScrub['prompt'] -like '*[[]REDACTED-KEY[]]*')
Assert-True "review: 抹是幂等的(对已抹文本再抹不二次破坏)" (
    (Resolve-ReviewPrompt -prompt $revScrub['prompt'] -sensitivity 'sanitized')['prompt'] -eq $revScrub['prompt'])
# ⚠ 私钥样串**按段拼接**（不写字面量）—— 远端 GitHub push-protection 会拦 PRIVATE KEY 字面量
#   （本地 `secrets` 门禁只认 `sk-`，拦不住它 ⇒ 这一条是**远端**约束）。见 _scrubber_coverage_test.ps1 同族注释。
$PEM = '-----BEGIN ' + 'OPENSSH PRIVATE KEY-----'
Assert-True "review: 私钥块 => 拒发(不是抹) —— 任何 sensitivity 都拒" (
    (Resolve-ReviewPrompt -prompt ("x`n$PEM`nAAA`n" + '-----END ' + 'OPENSSH PRIVATE KEY-----') -sensitivity 'sanitized')['action'] -eq 'reject' -and
    (Resolve-ReviewPrompt -prompt $PEM -sensitivity 'public')['action'] -eq 'reject')
# 位置断言: 消毒/拒必须在**发请求之前**（"算了不用"或"先发后抹"都会静默失效 —— 这类错很隐蔽）
# ⚠ 用 **AST 找实际的命令调用**，不用文本 IndexOf —— 前者免疫注释。
#   （实测教训: 第一版用文本搜 `Resolve-ReviewPrompt` 时命中的是**上方注释里的函数名**，
#     于是"调用被搬走/删掉"它照样 PASS ⇒ 判据在跑但没在判。这类错只在变异测试里才现形。）
$rvFn = @($fns) | Where-Object { $_.Name -eq 'Invoke-Review' } | Select-Object -First 1
Assert-True "review: Invoke-Review 函数体可被 AST 定位" ([bool]$rvFn)
$rvCmds = @($rvFn.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
$guardCmd = @($rvCmds | Where-Object { $_.GetCommandName() -eq 'Resolve-ReviewPrompt' }) | Select-Object -First 1
$sendCmd = @($rvCmds | Where-Object { $_.GetCommandName() -eq 'Invoke-Judge' }) | Select-Object -First 1
$iGuard = if ($guardCmd) { $guardCmd.Extent.StartOffset - $rvFn.Extent.StartOffset } else { -1 }
$iSend = if ($sendCmd) { $sendCmd.Extent.StartOffset - $rvFn.Extent.StartOffset } else { -1 }
Assert-True "review: 位置断言(AST) —— 消毒判定($iGuard) 早于 发请求($iSend)" ($iGuard -gt 0 -and $iSend -gt 0 -and $iGuard -lt $iSend)
$rvBody = $rvFn.Extent.Text
Assert-True "review: 抹后的文本**真的被用于发送**(`$prompt = `$rp['prompt'] 存在)" ($rvBody -match "\`$prompt = \`$rp\['prompt'\]")

# --- W4 裁定 B（2026-09-22）: 附件默认不出网 + 显式放行 ---
Assert-True "attach: 有附件 + 出网后端 + 未声明 => 拒" ((Get-AttachEgressReject -attachCount 1 -backendEgress $true -declared '') -eq 'attach-egress-unconfirmed')
Assert-True "attach: 有附件 + 出网后端 + 声明 ok => 放行" ((Get-AttachEgressReject -attachCount 1 -backendEgress $true -declared 'ok') -eq '')
Assert-True "attach: 声明的容忍(大小写/空白): 'YES'/' true ' 都放行, 'no' 仍拒" (
    (Get-AttachEgressReject -attachCount 1 -backendEgress $true -declared 'YES') -eq '' -and
    (Get-AttachEgressReject -attachCount 1 -backendEgress $true -declared ' true ') -eq '' -and
    (Get-AttachEgressReject -attachCount 1 -backendEgress $true -declared 'no') -ne '')
Assert-True "attach: 后端**不出网** => 放行(无需声明 —— 本条保证不误伤现存本地附件卡)" ((Get-AttachEgressReject -attachCount 1 -backendEgress $false -declared '') -eq '')
Assert-True "attach: **无附件** => 放行(与附件无关的卡不受影响)" ((Get-AttachEgressReject -attachCount 0 -backendEgress $true -declared '') -eq '')
$attCalls = ([regex]::Matches($cliText, 'Get-AttachEgressReject -attachCount')).Count
Assert-True "attach: 两个通道各判一次 = 2(实测 $attCalls)(opencode 通道 + claude 运行时通道)" ($attCalls -eq 2)
Assert-True "attach: 前端 schema 已加预置键 attach-egress" ($cliText -match "\`$h\['attach-egress'\] = ''")

# --- W3（2026-09-22）: claude 路站上变体 —— 步 1 的"一律拒绝"已由步 2"真的同步"取代 ---
# 背景: 站上变体在**站上**跑 claude（原先 `cd` 到 HOME），而附件只落主控本地 ⇒ 读不到 ⇒ "缺件跑完"= 假绿灯。
#   步 1 用 fail-closed 闸挡住；步 2 **把能力做出来**（站上建专用工作区 + 附件 scp 上去 + cwd 指过去），
#   并把"同步失败"做成 fail-closed ⇒ **安全性质不变**（绝不在缺件下跑完），但危险形态变成可用的能力。
# ⚠ 本块守住四条不变量（缺任一条，能力就会静默退化成"假绿灯"）:
#   ① 旧的"一律拒绝"闸**已撤**（不是被悄悄加回来，那会把能力重新关掉）
#   ② 站上 spawn **两处**都传 `-WorkDir`（少传一处 ⇒ 那条路径的 cwd 退回旧语义）
#   ③ 站上脚本**不再** cd 到 HOME，且工作区不可用时**退 8**（fail-closed）
#   ④ 附件上站任何一步失败 ⇒ **非零退出**（绝不静默继续）
$ccFn = @($fns) | Where-Object { $_.Name -eq 'Invoke-Task-Claude' } | Select-Object -First 1
Assert-True "w3: Invoke-Task-Claude 函数体可被 AST 定位" ([bool]$ccFn)
$w3OldGate = ([regex]::Matches($cliText, 'claude-station-attach-unsupported')).Count
Assert-True "w3: 旧的'站上+附件一律拒绝'闸**已撤**(实测 $w3OldGate 处)" ($w3OldGate -eq 0)
$w3WorkDirCalls = ([regex]::Matches($cliText, 'Invoke-ClaudeFly-Station -hostName .*-WorkDir \$stWorkDir')).Count
Assert-True "w3: 站上 spawn 两处都传 -WorkDir = 2(实测 $w3WorkDirCalls)" ($w3WorkDirCalls -eq 2)
# ⚠ **行首锚定**(`(?m)^cd ...`)，不是全文 `-match` —— 因为站上脚本是**here-string**(AST 看不进去),
#   只能文本判; 而全文匹配会被**注释**骗(本仓已踩过 4 次)。锚行首 = "这是一条真命令", 注释行以 `#` 开头。
Assert-True "w3: 站上脚本不再 cd 到 HOME(附件/项目相对路径就地可解析)" (-not ($cliText -match '(?m)^cd "\$HOME"'))
Assert-True "w3: 站上脚本对工作区不可用 **fail-closed**(退 8, 不在错的 cwd 下跑完)" ($cliText -match 'workdir 不可用')
$w3SyncFail = ([regex]::Matches($cliText, 'claude-station-attach-sync-failed')).Count
Assert-True "w3: 附件上站失败 => fail-closed(实测 $w3SyncFail 处; 非零退出, 绝不静默继续)" ($w3SyncFail -eq 1)
# 位置断言（**AST**，不是文本）: 附件上站必须**早于站上 spawn** —— 否则 agent 先跑、附件后到 = 缺件跑完
$ccCmds = @($ccFn.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
$w3Sync = @($ccCmds | Where-Object { $_.Extent.Text -match 'claude-ws-reset\.sh' }) | Select-Object -First 1
$w3Spawn = @($ccCmds | Where-Object { $_.GetCommandName() -eq 'Invoke-ClaudeFly-Station' }) | Select-Object -First 1
$iW3Sync = if ($w3Sync) { $w3Sync.Extent.StartOffset - $ccFn.Extent.StartOffset } else { -1 }
$iW3Spawn = if ($w3Spawn) { $w3Spawn.Extent.StartOffset - $ccFn.Extent.StartOffset } else { -1 }
Assert-True "w3: 位置断言(AST) —— 附件上站($iW3Sync) 早于 站上 spawn($iW3Spawn)" ($iW3Sync -gt 0 -and $iW3Spawn -gt 0 -and $iW3Sync -lt $iW3Spawn)
# 步 2b（2026-09-22）: **站上 claude 的项目工作区** —— 光有附件不够: 卡里"读 `src/x.py`"这类
#   **项目相对路径**若解析不到, **没有任何判据会因此报错** ⇒ 与"缺件却跑完"是同一族(假绿灯)。
#   做法 = **复用主路同一套** `Invoke-Workspace -act sync`，cwd 指向**项目工作区**。
#   ⚠ 刻意**不**自建 scratch: 两套工作区概念会让"附件/项目文件在哪儿"随路径而异 —— 而"同一件事
#   有两个定义点"正是本仓反复踩的坑。
$w3WsSync = ([regex]::Matches($cliText, "-act 'sync'")).Count
Assert-True "w3b: 两条路各同步一次项目工作区 = 2(实测 $w3WsSync) —— 站上支复用主路同一套" ($w3WsSync -eq 2)
Assert-True "w3b: 站上 cwd = **项目工作区**(不是自建 scratch)" ($cliText -match '\$stWorkDir = "\$Script:WORKSPACE_ROOT/\$proj"')
$w3Scratch = ([regex]::Matches($cliText, '_p3_claude_ws')).Count
Assert-True "w3b: 不存在'第二套工作区概念'(实测 $w3Scratch 处自建 scratch)" ($w3Scratch -eq 0)
$w3WsCmd = @($ccCmds | Where-Object { $_.GetCommandName() -eq 'Invoke-Workspace' }) | Select-Object -First 1
$iW3Ws = if ($w3WsCmd) { $w3WsCmd.Extent.StartOffset - $ccFn.Extent.StartOffset } else { -1 }
Assert-True "w3b: 位置断言(AST) —— 工作区同步($iW3Ws) 早于 站上 spawn($iW3Spawn)" ($iW3Ws -gt 0 -and $iW3Spawn -gt 0 -and $iW3Ws -lt $iW3Spawn)
# --- 台账/run.json 的 model 列 = **实际执行身份**（2026-09-22 续）---
# 病: 两处都写 `$id`（路由 id）。站上分支实际跑**站上本地引擎**（别名 main）⇒ 对一个 `local-only`
#   （"物理不出网"）的 run, **台账与 .agent-run.json 会报一个云端型号**（实测 run `202609221331304084`
#   写成 `thinkingmachines/inkling:free`）。而"按 model 列判该 run 是否出网"是个**看起来能用**的判据
#   ⇒ 会读出假警报（同族的反向错误会**掩盖真出网**）。
# 判据四条: ① 两件都写 `$execModel` ② 站上分支才有 `station:` 前缀 ③ `--model` 实参与执行身份串
#   用**同一个** `$stModelAlias`（防两处漂移）④ **反向**: 本地支仍写 `$id`（别把非站上分支也改坏）。
Assert-True "ledger: 台账行写 execModel(不是路由 id)" ($cliText -match '\$line = "\$ts,\$proj,\$execModel,')
Assert-True "run.json: model = execModel(不是路由 id)" ($cliText -match 'cli = ''claude''; model = \$execModel')
Assert-True "execModel: 站上分支带 station:<站>/<别名> 前缀" ($cliText -match '\$execModel = if \(\$useStation\) \{ "station:\$st/\$stModelAlias"')
# ⚠ 拼 needle 时用 `[char]39` 表示单引号 —— 少写一层 `\"`/`''` 转义（本行第一版就是被转义写坏的）。
$needleStAlias = '--model "' + [char]39 + ' + $stModelAlias'
$w3AliasCalls = ([regex]::Matches($cliText, [regex]::Escape($needleStAlias))).Count
Assert-True "execModel: `--model` 实参与执行身份串**同源**(`$stModelAlias`, 实测 $w3AliasCalls 处=站上首跑+resume)" ($w3AliasCalls -eq 2)
$needleLocalId = '--model "' + [char]39 + ' + $id'
$w3LocalModel = ([regex]::Matches($cliText, [regex]::Escape($needleLocalId))).Count
Assert-True "反向: 本地支仍用 \$id(实测 $w3LocalModel 处=本地首跑+resume) —— 别把非站上分支改坏" ($w3LocalModel -eq 2)

# --- W2（2026-09-22）: 进程退出码可信性 —— `exit $数组` 会把 rc 抹成 0 ---
# 实测（临时脚本直测进程 rc）: exit 4 ⇒ 4 / exit @($null,4) ⇒ **0** / exit @(0,4) ⇒ **0**
#   ⇒ 数组一律取不到真值。真例: `Invoke-Task` 内一处**裸调用** `Invoke-RemoteScript`
#   （返回 int rc、成功后=0，且**每次派发都跑**）⇒ `$code = @(0, <真 rc>)` ⇒
#   修前实测: 日志/台账写 `exit=6` 而**进程 rc=0**（**不带** AUTO_FALLBACK 的普通超时 run 同样如此，
#   即"失败被静默读成成功"）。探针 `_probe_fallback.ps1` 里有同名规则的 `Scalar`（取末元素），
#   所以探针一直没被骗到 —— 只有 CLI 的调用方被骗。
Assert-True "rc: 标量化 —— 单值原样透传 (4 => 4)" ((Resolve-ExitCode 4) -eq 4)
Assert-True "rc: 标量化 —— **本 bug 的确切形状** @(0,4) => 4(修前 exit @(0,4) 得 0)" ((Resolve-ExitCode @(0, 4)) -eq 4)
Assert-True "rc: 标量化 —— @(`$null,4) => 4(exit @(`$null,4) 实测得 0)" ((Resolve-ExitCode @($null, 4)) -eq 4)
Assert-True "rc: 标量化 —— 文本杂音 @('stray',4) => 4(exit 同样得 0)" ((Resolve-ExitCode @('stray', 4)) -eq 4)
Assert-True "rc: 标量化 —— 单元素数组 @(6) => 6(不退化为数组)" ((Resolve-ExitCode @(6)) -eq 6)
Assert-True "rc: 标量化 —— 返回类型是 Int32(不是数组/字符串)" ((Resolve-ExitCode @(0, 6)).GetType().Name -eq 'Int32')
# 末元素不可转 int ⇒ **抛错**(故意): 契约是"这些函数返回 int rc", 违契约要响, 不静默给 0
$rcThrew = $false
try { [void](Resolve-ExitCode @(0, 'not-a-code')) } catch { $rcThrew = $true }
Assert-True "rc: 末元素非数字 => 抛错(响, 而非静默 0)" $rcThrew
# 结构性: 出口**全部**走守卫(否则新增子命令又漏) ⇒ 计数断言(故意的摩擦)
$exitRaw = ([regex]::Matches($cliText, 'exit \$code')).Count
Assert-True "rc: 全仓不再有裸 exit `$code 写法(实测 $exitRaw 处 ⇒ 必须过标量化守卫)" ($exitRaw -eq 0)
$exitGuard = ([regex]::Matches($cliText, 'exit \(Resolve-ExitCode \$code\)')).Count
Assert-True "rc: exit (Resolve-ExitCode `$code) = 6(实测 $exitGuard) ⚠ 增删子命令须同步改本数（2026-09-26 加 batch ⇒ 5→6）" ($exitGuard -eq 6)
# ⚠ 用 **AST** 判"裸调用"(不是文本 —— 文本会被注释里的函数名骗, 本项目踩过):
#   裸调用 = 该命令是**单元素管道**且父节点是语句容器(既没被赋值、也没 `| Out-Null`)。
# ⚠⚠ **本判据第一版是假判(变异自证当场抓到, 2026-09-22)**: 只判了 `StatementBlockAst`,
#   而**函数体是 `NamedBlockAst`, 与 `StatementBlockAst` 是兄弟类(不是子类)**
#   ⇒ "直接写在函数体顶层的语句"**全被漏掉**。而本 bug 的那处裸调用(attach-reset)恰在
#   `Invoke-Task` 体**顶层** ⇒ 把 `| Out-Null` 删回去,**第一版判据照样 PASS**(假安全)。
#   ⇒ 两个容器类型都要收。**教训(与"位置断言被注释骗"同族): 结构判据必须先在"已知该红"的
#   变异上验红, 否则它只是"在跑", 不是在判。**
$bareRemote = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.PipelineAst] -and
            $n.PipelineElements.Count -eq 1 -and
            ($n.Parent -is [System.Management.Automation.Language.StatementBlockAst] -or
             $n.Parent -is [System.Management.Automation.Language.NamedBlockAst]) -and
            $n.PipelineElements[0] -is [System.Management.Automation.Language.CommandAst] -and
            $n.PipelineElements[0].GetCommandName() -eq 'Invoke-RemoteScript' }, $true))
Assert-True "rc: 全仓无**裸调用** Invoke-RemoteScript(返回 int rc ⇒ 裸调用必污染调用方 `$code)(实测 $($bareRemote.Count) 处)" ($bareRemote.Count -eq 0)

# --- 探针冒烟（2026-09-22）: 治"**守门人自己死了，而没有任何判据判它活着**" ---
# `_probe_fallback.ps1` 曾有一处**硬编码提取清单**的腐烂面（静默烂过一次，坏了 8 天没人知道）。
# **2026-09-22 已改为"提取全部 `FunctionDefinitionAst`、再覆盖 stub"** ⇒ 清单不再存在，
#   "漂移"这一失效模式**被构造性消除**；但它**换来一个新的失效模式**：**顺序**。
#   （stub 必须在提取之后定义才生效；若被挪到提取之前就会被真函数覆盖 ⇒ 探针可能**真的去 ssh**。）
# 探针自带 `-SmokeOnly` 静态自检，判两条：① `Invoke-Task`/`Invoke-Task-Claude` 存在；
#   ② **顺序不变量** —— 本文件每个 `function` 都晚于提取边界。
# ⇒ 本夹具**跑它一遍**，把"探针还活着"接到一个**有调用点的判据**上。
# ⚠ 两次变异自证都当场红：① （旧的清单形状）拿掉 `Get-BackendEgress` ⇒ 旧自检红；
#   ② （新的顺序形状）把一个 stub 放到提取边界**之前** ⇒ 自检红 + 本夹具红并点名。
$probePath = Join-Path (Split-Path $cli -Parent) '_probe_fallback.ps1'
$probeSmoke = @(); $probeSmokeRc = -1
try {
    $probeSmoke = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $probePath -SmokeOnly 2>&1)
    $probeSmokeRc = $LASTEXITCODE
} catch { $probeSmoke = @($_.Exception.Message) }
Assert-True "probe: `-SmokeOnly` 通过(rc=0) —— 探针可驱动那条链、且 stub 未被提取覆盖(顺序不变量)" ($probeSmokeRc -eq 0)
if ($probeSmokeRc -ne 0) { Write-Host ('        smoke: ' + ((@($probeSmoke) | Select-Object -Last 3) -join ' / ')) }
else { Write-Host ('        smoke: ' + ((@($probeSmoke) | Where-Object { "$_" -match 'PROBE_SMOKE_OK' }) -join '')) }

# --- X2（2026-10-20）: 探针"能驱动派发"的**可机判**判据 —— 补上一条 (`-SmokeOnly`) 的盲区 ---
# 为什么要这一维（与上一条互补、**两条都不可省**）: 上一条是**静态**自检（`Invoke-Task` 是否存在 + stub
#   顺序不变量）⇒ 它**从不真的调用** `Invoke-Task` ⇒ 探针"**首次派发就抛**"这类死亡**照样绿**。
#   ★★ 实测（本仓）: `$Script:D7_GAP_CLASS` **未被提取** ⇒ `Split-D7Gaps` 读 `$null` ⇒ 首次派发报
#   `Cannot index into a null array` ⇒ 探针**已死约 3 周**，而夹具只跑 `-SmokeOnly` ⇒ **没有任何判据
#   看见它**（= 本仓最防的形态："守门人自己死了, 而没判据判它活着"）。⇒ 本维 = 驱动一次**真派发**。
# 判据 = 「零触站 · 不发任何出网请求」的**一次 dry 派发**：`-DryDispatch`（探针里 `model=claude`/`cli=opencode`
#   ⇒ 路由站为空 ⇒ 不进 R7 的站上连通探针）⇒ 断言**它不 throw**（只判"守门人还活着"，**不**判具体 rc）。
# ⚠ 手工变异自证（已验证）：拿掉探针里 `$Script:*` 赋值提取那行 ⇒ dry 派发**当场抛**（栈在 `Write-D7Report`）
#   ⇒ 本判据红（实测 **635/1**），**而上一条 `-SmokeOnly` 照样绿** —— 这就是"两条互补、缺一不可"的直接证据。
#   ★ 另一向（原理由"注释掉 dry 块"）**已弃用**：PS 对**未声明**的 `-DryDispatch` **不报错** ⇒ 探针会**静默落回
#     完整跑法**（真发出网请求 ⇒ 又慢又不隔离）⇒ 那不是一条干净的负样本（本批实测踩到，如实记录）。
$probeDry = @(); $probeDryRc = -1
try {
    $probeDry = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $probePath -DryDispatch 2>&1)
    $probeDryRc = $LASTEXITCODE
} catch { $probeDry = @($_.Exception.Message) }
Assert-True "probe: `-DryDispatch` 通过(rc=0) —— 首次 `Invoke-Task` 调用不 throw(零触站 · 零出网请求)" ($probeDryRc -eq 0)
if ($probeDryRc -ne 0) { Write-Host ('        dry: ' + ((@($probeDry) | Select-Object -Last 3) -join ' / ')) }
else { Write-Host ('        dry: ' + ((@($probeDry) | Where-Object { "$_" -match 'PROBE_DRY_OK' }) -join '')) }

# --- ssh/scp 调用纪律（2026-09-22 统一）: 每个调用点必须带 `-o BatchMode=yes` ---
# 为什么: 认证异常时（典型 = `~/.ssh/config` 缺身份块 ⇒ 用户名退化）OpenSSH 会**弹口令并阻塞等
#   stdin** ⇒ 自动化里表现为"卡住"（实测挂起 >90s）而不是"失败"。BatchMode 让它立刻失败。
# ⚠ 用 **AST** 取真实命令节点 —— 文本匹配会被注释骗（本文件顶部刚加的纪律注释里**就写着**
#   `ssh -o ConnectTimeout=10` 这个形状，用文本判必假红/假绿；同族教训本项目已踩 4 次）。
$sshCalls = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            @('ssh', 'scp') -contains $n.GetCommandName() }, $true))
$sshNoBatch = @($sshCalls | Where-Object {
            -not (@($_.CommandElements | ForEach-Object { $_.Extent.Text }) -match 'BatchMode=yes') })
Assert-True "ssh: 全部 ssh/scp 调用点带 `-o BatchMode=yes`（实测 $(@($sshCalls).Count) 处，缺 $(@($sshNoBatch).Count) 处）" (@($sshCalls).Count -gt 0 -and @($sshNoBatch).Count -eq 0)
if (@($sshNoBatch).Count -gt 0) {
    Write-Host ('        缺 BatchMode 的行: ' + ((@($sshNoBatch) | ForEach-Object { $_.Extent.StartLineNumber }) -join ', '))
}
# 同一条不变量**也套到另一个入口** `_switch_qwen_flavor.ps1`（2026-09-22）：该件原为**半修** ——
#   3 处 ssh 带了 BatchMode、2 处 scp 没带（"只修一半的修复看起来是完整的"，本仓已记过同族）。
#   ⚠ 要求 ≥5 是**防恒真**的下界：若哪天解析失败/文件改名导致 0 处命中，必须红，不能静默通过
#   （"0 覆盖与 100% 通过不可区分"是本仓的既有教训）。
$switchPs1 = Join-Path (Split-Path $cli -Parent) '_switch_qwen_flavor.ps1'
$swT = $null; $swErr = $null
$swAst = [System.Management.Automation.Language.Parser]::ParseInput(
    [System.IO.File]::ReadAllText($switchPs1, [System.Text.UTF8Encoding]::new($false)), [ref]$swT, [ref]$swErr)
$swCalls = @($swAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            @('ssh', 'scp') -contains $n.GetCommandName() }, $true))
$swBad = @($swCalls | Where-Object {
            -not (@($_.CommandElements | ForEach-Object { $_.Extent.Text }) -match 'BatchMode=yes') })
Assert-True "ssh: _switch_qwen_flavor.ps1 的全部 ssh/scp 也带 BatchMode（实测 $(@($swCalls).Count) 处，缺 $(@($swBad).Count) 处；解析错 $(@($swErr).Count)）" (@($swCalls).Count -ge 5 -and @($swBad).Count -eq 0 -and @($swErr).Count -eq 0)

# --- .sh 侧（2026-09-22）：**没有可用 AST** ⇒ 只能文本扫描兜底（边界显式声明）---
# 为什么还是要做: `agent-cli-smoke.sh` 有 **12 处**裸调用（其中 7 处 heredoc 形态**连 `-o` 都没有**），
#   而该文件是**升级窗口回归三件套**之一 ⇒ 不能只修不加守卫（"修完就漂"是本仓的常态）。
# ⚠ 边界（诚实声明）: 文本判据会被注释/字符串骗（本项目已踩 5 次）。本扫描靠三条压假阳：
#   ① 只取 `#` 之前的代码段；② 命中点**引号奇偶**判是否在串内；③ 逐文件要求**命中数恰为登记值**。
#   已知残留边界: **跨行字符串**（如 docstring）判不出；`.sh` 里没有 Python AST 可用。
$shScan = @'
import re, sys
CALL = re.compile(r"(?<![\w.\-])(?:&\s*)?(ssh|scp)\s")

def in_quote(s, pos):
    return s[:pos].count('"') % 2 == 1 or s[:pos].count("'") % 2 == 1

for f in sys.argv[1:]:
    bare, total = [], 0
    for i, ln in enumerate(open(f, encoding="utf-8", errors="replace").read().splitlines(), 1):
        code = ln.split("#", 1)[0]
        if not code.strip():
            continue
        for m in CALL.finditer(code):
            if in_quote(code, m.start()):
                continue
            total += 1
            if "BatchMode" not in code:
                bare.append(i)
            break
    print("{} bare={} total={}".format(f.replace("\\", "/").rsplit("/", 1)[-1], len(bare), total))
'@
$shScanFiles = @(
    (Join-Path (Split-Path $cli -Parent) 'agent-cli-smoke.sh'),
    (Join-Path (Split-Path $cli -Parent) 'load-gate'))
$shRes = 'PYERR: not run'
try {
    $shRes = (@(@($shScan | python - @shScanFiles 2>&1) | Where-Object { "$_" -match 'bare=' }) -join ' | ')
} catch { $shRes = "PYERR: $($_.Exception.Message)" }
# ⚠ 逐文件登记值是**防恒真**的下界（0 命中必须红）：⚠ 增删调用须同步改本数（故意的摩擦）
# 2026-12-16 (ADR-0019 D6/B-3): load-gate 增 1 条 peer ssh 探测 StrixFold pair（带 BatchMode+ConnectTimeout）⇒ 6→7
Assert-True "ssh: .sh 侧无裸调用（文本扫描兜底，实测 $shRes）" ($shRes -eq 'agent-cli-smoke.sh bare=0 total=12 | load-gate bare=0 total=7')
# `Test-StationEngineReady` 的 scp 走 `Start-Process -FilePath 'scp' -ArgumentList $scpArgs`
# ⇒ 没有 scp 的 CommandAst 节点，**真实选项在 `$scpArgs` 那个赋值里**。
# ⚠ 第一版我把断言打在 Start-Process 的 `Extent.Text` 上 ⇒ 那串文本里只有 `$scpArgs`（变量名），
#   必红。判据要打**真值所在的那一行**（赋值语句），否则"判了但不是你以为的东西"。
$spScp = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -eq 'Start-Process' -and $n.Extent.Text -match "FilePath 'scp'" }, $true))
$spArgs = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$scpArgs' }, $true))
Assert-True "ssh: Start-Process 形式的 scp 也带 BatchMode（调用 $(@($spScp).Count) 处 / `$scpArgs 赋值 $(@($spArgs).Count) 处）" (@($spScp).Count -gt 0 -and @($spArgs).Count -eq 1 -and $spArgs[0].Extent.Text -match 'BatchMode=yes')

# --- cluster_ssh.py（paramiko 侧）: 建连走**唯一入口** `_connect` 且三个超时全显式 ---
# 2026-09-25 (D6-P3-2 接线): 扫描目标 `cluster.py` → **`cluster_ssh.py`**。
#   为什么: `cluster.py` 模块化重构把 paramiko 建连**下沉**到 `cluster_ssh.py` ⇒ 旧目标上恒得
#   `SSHClient=0 connect=0` ⇒ 两条断言恒失败。⚠ 而本夹具此前**不在门禁里** ⇒ 该失败**静静积累了多轮**
#   （正是"有测试但没人跑"的腐化）。这是本轮把它接进 CHECKS 的**直接收益**。
# paramiko 无 BatchMode（它不弹口令、认证失败是抛异常）⇒ 这一侧的对应物是"把卡住的上界压到 SSH_TIMEOUT"。
# ⚠ 上游事实（paramiko 5.0.0 **实测源码**，非推测）: `self.banner_timeout = 15` / `self.auth_timeout = 30`
#   ⇒ 两者**不同源**，只给 banner_timeout 的话认证阶段仍会等 30s。
# ⚠⚠ 这里**必须用 Python 的 AST**，不能用文本判：第一版我用
#   `[regex]::Matches($text, 'paramiko\.SSHClient\(\)')` 数出 **2 处**，其中一处是 `_connect` 的
#   **docstring 里提到这个名字** —— 正是"文本判据被注释骗"（本项目第 5 次）。改用 `ast` 数**真实调用节点**。
$clusterPy = Join-Path (Split-Path (Split-Path $cli -Parent) -Parent) 'cluster_ssh.py'
$pyProbe = @'
import ast, sys
tree = ast.parse(open(sys.argv[1], encoding="utf-8").read())
calls = [n for n in ast.walk(tree) if isinstance(n, ast.Call)]
newc = [c for c in calls if isinstance(c.func, ast.Attribute) and c.func.attr == "SSHClient"]
conn = [c for c in calls if isinstance(c.func, ast.Attribute) and c.func.attr == "connect"]
kw = sorted({k.arg for c in conn for k in c.keywords})
print("SSHClient={} connect={} kwargs={}".format(len(newc), len(conn), ",".join(kw)))
'@
$pyRes = 'PYERR: not run'
try { $pyRes = (@($pyProbe | python - $clusterPy 2>&1) | Select-Object -Last 1) } catch { $pyRes = "PYERR: $($_.Exception.Message)" }
Assert-True "ssh: cluster_ssh.py 建连只有唯一入口（AST: SSHClient 调用=1, connect 调用=1）—— 实测 $pyRes" ($pyRes -match '^SSHClient=1 connect=1 ')
Assert-True "ssh: cluster_ssh.py 的 connect 三超时全显式（否则 auth 默认 30s）—— 实测 $pyRes" ($pyRes -match 'kwargs=auth_timeout,banner_timeout,timeout')

# O-42 (2026-09-24) / O-188 (2027-01-01): claude 通道 `-p` 的权限开关 —— 正反注入(文本级, 不真派发)。
#   正: readonly=true 显式 `--permission-mode default`(Manual); readonly=false 为 `acceptEdits`。
#   反: readonly 卡若带 acceptEdits/bypassPermissions/空串 ⇒ 破卡面契约(= D-06/D-07 级安全面);
#       写型卡若为 default/bypassPermissions ⇒ 产物型任务写不出/越权。
#   O-188 U-5: readonly 不再依赖 `-p` 的版本默认(显式传, 消除默认模式漂移)。
$o42J = ([regex]::Matches($content, '\+ \$pmArg\)')).Count
Assert-True 'o42: 四处 claude argStr 拼接均带 $pmArg(站上/本地 × 首跑/resume=4)' ($o42J -eq 4)
$o42Def = "    `$pmArg = if (`$readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }"
Assert-True 'o42: $pmArg 定义 readonly 显式 default(Manual) / 写型 acceptEdits' ($content.Contains($o42Def))
$o42M = [regex]::Match($content, '\$pmArg\s*=\s*if\s*\(\s*\$readonly\s*\)\s*\{\s*''(?<ro>[^'']*)''\s*\}\s*else\s*\{\s*''(?<wr>[^'']*)''\s*\}')
Assert-True 'o42: $pmArg 定义行可解析(readonly/写型两支)' $o42M.Success
if ($o42M.Success) {
    $o42Ro = $o42M.Groups['ro'].Value.Trim()
    $o42Wr = $o42M.Groups['wr'].Value.Trim()
    Assert-True "o42 反例: readonly 分支不得为 acceptEdits/bypassPermissions/空串（实测 '$o42Ro'）" ($o42Ro -notmatch 'acceptEdits|bypassPermissions' -and $o42Ro -ne '')
    Assert-True "o42 反例: 写型分支不得为 default/bypassPermissions（实测 '$o42Wr'）" ($o42Wr -notmatch '(^|\s)--permission-mode\s+(default|bypassPermissions)\b')
} else {
    Assert-True 'o42 反例: readonly 分支不得为 acceptEdits/bypassPermissions/空串（定义行不可解析）' $false
    Assert-True 'o42 反例: 写型分支不得为 default/bypassPermissions（定义行不可解析）' $false
}
# O-188: opencode 分支命令模板不得带权限实参（opencode 通道当前无权限层约束, O-204 另立小项）。
#   基线现状: `opencode run -m "$id"` 无权限实参 ⇒ 断言应绿; 先验红用注入副本验证非恒真。
$o42Oc = @(($allSrc -split "`n") | Where-Object { $_ -match '\bopencode\s+run\b' -and $_ -match '--permission-mode|--dangerously-skip-permissions|--tools' })
Assert-True "o42: opencode 分支不得带权限实参（命中 $($o42Oc.Count) 行）" ($o42Oc.Count -eq 0)
# O-204 (2027-01-01): opencode readonly 卡走 --agent readonly（写型卡空串，命令行源码级零回归）。
$o204Def = "    `$ocAgentArg = if (`$readonly) { ' --agent readonly' } else { '' }"
Assert-True 'o204: $ocAgentArg 定义行（readonly → --agent readonly / 写型空串）' ($content.Contains($o204Def))
$o204M = [regex]::Match($content, '\$ocAgentArg\s*=\s*if\s*\(\s*\$readonly\s*\)\s*\{\s*''(?<ro>[^'']*)''\s*\}\s*else\s*\{\s*''(?<wr>[^'']*)''\s*\}')
Assert-True 'o204: $ocAgentArg 定义行可解析(readonly/写型两支)' $o204M.Success
if ($o204M.Success) {
    $o204Ro = $o204M.Groups['ro'].Value.Trim()
    $o204Wr = $o204M.Groups['wr'].Value.Trim()
    Assert-True "o204 反例: readonly 分支必须为 --agent readonly（实测 '$o204Ro'）" ($o204Ro -eq '--agent readonly')
    Assert-True "o204 反例: 写型分支必须为空串（实测 '$o204Wr'）" ($o204Wr -eq '')
} else {
    Assert-True 'o204 反例: readonly 分支必须为 --agent readonly（定义行不可解析）' $false
    Assert-True 'o204 反例: 写型分支必须为空串（定义行不可解析）' $false
}
$o204Run = @(($content -split "`n") | Where-Object { $_ -notmatch '^\s*#' -and $_ -match '\bopencode\s+run\b' -and $_ -match '\$ocAgentArg' })
Assert-True "o204: 两处 task opencode run（首跑/续跑）均拼 ocAgentArg（命中 $($o204Run.Count) 行）" ($o204Run.Count -eq 2)
$o204First = @(($content -split "`n") | Where-Object { $_ -notmatch '^\s*#' -and $_ -match 'opencode run -m "\$id"\$ocAgentArg' })
Assert-True "o204: 首跑行含 opencode run -m id + ocAgentArg（命中 $($o204First.Count) 行）" ($o204First.Count -eq 1)
$o204Cont = @(($content -split "`n") | Where-Object { $_ -notmatch '^\s*#' -and $_ -match 'opencode run --continue -m "\$id"\$ocAgentArg' })
Assert-True "o204: 续跑行含 opencode run --continue -m id + ocAgentArg（命中 $($o204Cont.Count) 行）" ($o204Cont.Count -eq 1)

# --- O-57-A (2026-09-25): 站上证据暂存件 —— 派发前清理, 且清单**只有一份** ---
# 根因(实测 2026-09-25): `out/` 是累计的 + 固定名拉回**无 run 窗口** ⇒ 上一次 run 的
#   `.accept-cmds.txt` 被当**本次**证据归档(4 个 proj 根 83 个 run 里 **12 条**)。
#   原 reset **只在失败路径**(`O46_CLEAN`) ⇒ 成功路径不清。修法 = 把清提前到**派发前**,
#   与既有的 `.attach/` 无条件 reset **同段**(那也是它的既有纪律)。
# ★ 2026-09-25 (O-68/D1) **就地更正本段**: 真值由"名字数组"升级为"名字 + pull 表"
#   ⇒ 原断言钉的 `$Script:EV_STAGE_NAMES = @(` **字面量已不存在**(清单改为从表**派生**)。
#   **方向是改写断言、不是回退代码** —— 这正是 O-65 的教训(改实现必须同步改断言)。
$evTbl = ([regex]::Matches($content, '\$Script:EV_FILES = @\(')).Count
Assert-True "o57: 暂存件真值**只定义一处**(禁第二份枚举 —— 本仓头号失败形态)" ($evTbl -eq 1)
$evAll = @('.meta', '.prompt.txt', '.progress', '.accept-cmds.txt', '.golden-cmd.txt',
           '.workspace-diff.txt', '.executor-trace.txt', '.attach-manifest.txt', '.session-meta.txt',
           '.agent-output.txt', '.accept-output.txt', '.accept-golden-output.txt')
$evMiss = @($evAll | Where-Object { -not $content.Contains("name = '$_'") })
Assert-True "o57: 真值表含全部 **12** 个暂存件(逐名核对; 缺: $($evMiss -join ', '))" ($evMiss.Count -eq 0)
Assert-True "o57: 合批清单**从真值表派生**(不手写第二份枚举)" (
    $content.Contains('$Script:EV_FILES | Where-Object { $_.pull -eq ''batch'' }'))
Assert-True "o57: per-run **后缀**的构造规则**只定义一处**(唯一命名规则)" (
    ([regex]::Matches($content, 'function Get-EvSuffix\(')).Count -eq 1)
Assert-True "o57: 后缀分隔符**只有一处定义**(`Script:EV_SUFFIX_SEP" (
    ([regex]::Matches($content, '\$Script:EV_SUFFIX_SEP = ')).Count -eq 1)
Assert-True "o57: 清理命令由该**唯一真值派生**(不是手写 8 条 rm)" (
    $content.Contains('$Script:EV_FILES | ForEach-Object {'))
# ★★ O-68/D2-D3 (2026-09-25) —— 本批**只落 D1 + D3**，**D2 与 D4 同批**（见下）。
#   为什么 D2 必须等 D4: 移除 O-57-A 的 reset 而**尚未** per-run 改名 ⇒ 裸名仍被 collect 读 ⇒
#     **等于把 O-57 放回"修前"状态**（上一次 run 的残留被当本次证据）⇒ 两件**互为前提**。
#   ⇒ 断言按**当前真实状态**钉住三件事（这比"假装已完成"有用）:
#     ① GC **存在**且**只按龄**（`-mtime +7 -delete`）—— 即"不可能误删活件"这个**语义**；
#     ② O-57-A 的 reset **仍在**（过渡态，不是遗漏）；
#     ③ 源码里**写明了"D2 尚未落地"及其理由** —— 防未来有人"顺手"删掉 reset 却没做 D4。
Assert-True "o68: 派发前**有按龄 GC**(只删 >7 天死件 ⇒ 不可能误删活件)" (
    $content.Contains('$evGcCmd') -and $content.Contains('-mtime +7 -delete'))
Assert-True "o68: ★ GC 的**裕度理由**写在源码里(7天 vs 最长 timeout_s=1800s ⇒ 300×)" (
    $content.Contains('1800') -and $content.Contains('300'))
# ⚠ O-73 (2026-09-25) **就地修判据**: 下面这条原用**全文子串**判"已无该变量" ⇒ 而 O-73 的修复注释里
#   为说明"与 D2 移除的那处同类"**提到了这个变量名** ⇒ 判据**假红**。
#   ⇒ 与 O-65 那次"全文子串 ⇒ 可被注释蒙过"是**同一个坑的两个方向**（那次是假绿, 这次是假红）:
#     判据必须**只看代码**。此处就地做代码/注释分离（去 `#` 之后的部分）。
$codeOnlyFull = (($content -split "`n") | ForEach-Object { $_ -replace '#.*$', '' }) -join "`n"
# ★ 2026-09-26: 夹具此前**只读 agent-cli.ps1**（`$content`/`$codeOnlyFull`），但 O-70 的 `[orph2]` 探针
#   **住在 `ops/rpc_check.py`** ⇒ 断言必须读**那个文件**。
#   ⚠ 我第一版把 o70 断言写在 `$codeOnlyFull` 上（= 读错了被测对象）⇒ **门禁 P3-2 当场判红**
#     —— 那条"先判是回归还是夹具期望值陈旧"的护栏正为此存在，这次它咬的是**我**。
# ★ 2026-10-28（review-p2-split 8B-3）：判据已拆到 `ops/rpc_*.py` 七个文件 ⇒ 读**全部**（按名排序，
#   保证夹具确定性）；再拆分也不用回来改这里。
$checkSrc = ((Get-ChildItem (Join-Path $repoRoot 'ops') -Filter 'rpc_*.py' | Sort-Object Name |
    ForEach-Object { [System.IO.File]::ReadAllText($_.FullName, [System.Text.UTF8Encoding]::new($false)) }) -join "`n")
$checkCode = (($checkSrc -split "`n") | ForEach-Object { $_ -replace '#.*$', '' }) -join "`n"
Assert-True "o68: ★★ **已无**'无条件删固定名'(D2 落地 = O-68 修法的**前提条件**; 只看代码)" (
    -not $codeOnlyFull.Contains('$evRmCmd'))
Assert-True "o68: ★ 源码**写明**'不要把它加回来'的理由(防有人手滑复原 reset)" (
    $content.Contains('不要加回来'))
Assert-True "o57: 清理段已接进**派发前**那个 body(与附件中转同段); ★ O-156 甲′（2026-10-08）: 中转**只建不清**" (
    $content.Contains('$evGcCmd') -and $content.Contains('mkdir -p "$stage/attach"') -and
    -not $content.Contains('rm -rf "`$STAGE" && mkdir -p'))

# --- ★★ O-68/D4-D6 (2026-09-25): per-run 命名 —— 站上 10 件 + 主控 3 处 + helper 1 处 ---
Assert-True "o68: 站上后缀变量与主控**同源**(body 内 `EV_SUF=` + PS 变量 `evSuf)" (
    $content.Contains('EV_SUF="$evSuf"'))
$iSufDef = $content.IndexOf('EV_SUF="$evSuf"')
# ⚠ 参考点**不能**取 golden 段: 它的**字符串定义**在 `EV_SUF=` **之前**, 而它的**插值点**在**之后**
#   ⇒ 文本位置只能拿"body 内自己的写点"当参考（这里取 `.prompt.txt`, 在 body 主段内）。
$iFirstEv = $content.IndexOf('$W/out/.prompt.txt`$EV_SUF')
Assert-True "o68: ★ 后缀定义**早于** body 内第一个写点(位置不变量)" (
    $iSufDef -gt 0 -and $iFirstEv -gt $iSufDef)
# golden 段另判**插值点**（它自己也写两件 ⇒ 必须晚于后缀定义, 否则那两件会落成裸名）
$iGoldenUse = $content.IndexOf("`n`$goldenBlock`n")
Assert-True "o68: ★ golden 段的**插值点**晚于后缀定义(故它那两件也带后缀)" (
    $iGoldenUse -gt $iSufDef)
# ★★ 最强的那条: **11 个 body 内基名的写点全部带后缀**, 且**裸名残留必须为 0**
$evBases = @('.meta', '.prompt.txt', '.progress', '.accept-cmds.txt', '.golden-cmd.txt',
             '.workspace-diff.txt', '.executor-trace.txt', '.attach-manifest.txt',
             '.agent-output.txt', '.accept-output.txt', '.accept-golden-output.txt')
$evBare = @($evBases | Where-Object { $content.Contains('$W/out/' + $_ + '"') })
Assert-True "o68: ★★ 站上写点**无裸名残留**(逐个核对; 残留: $($evBare -join ', '))" ($evBare.Count -eq 0)
$evNoSuf = @($evBases | Where-Object { -not $content.Contains('$W/out/' + $_ + '`$EV_SUF') })
Assert-True "o68: ★★ 11 个基名**逐个**都插了后缀(缺: $($evNoSuf -join ', '))" ($evNoSuf.Count -eq 0)
Assert-True "o68: 主控侧三处用 **PS 变量 `evSuf`**(不是站上那个 bash 变量 ⇒ 语法域不同)" (
    ([regex]::Matches($content, '\$W/out/\.(agent-output|accept-output|accept-golden-output)\.txt\$evSuf')).Count -ge 3)
Assert-True "o68: 会话遥测 helper 的目标路径也带后缀(它**不走** body ⇒ 单独一处)" (
    $content.Contains(".session-meta.txt`$evSuf'"))
Assert-True "o68: 合批的远端路径带后缀, 但 **marker 仍发基名**(归档映射靠基名)" (
    $content.Contains('$W/out/$($_)$evSuf') -and $content.Contains('echo FILE:$_'))

# --- ★★ A2 (2026-09-29): 执行侧**过程留痕** —— 5 项采集点 + `[tool]` 恒 uncore ---
#   为什么: 判据只能看**产物**, 看不到**过程**（幻觉抑制最缺的那类证据 —— 它怎么得出这个结论）。
#   ⚠ **最关键的一条是负向的**: `[tool]`（工具调用链）由**执行体内部**产生 ⇒ 恒标 `uncore`（不可核）——
#     若有人把它改成"可核/verified", 就是把**没判的说成判了且通过**（本仓头号形态）⇒ 断言必须红。
Assert-True "a2: `[cmd]`/`[env]`/`[fs]`/`[tool]`/`[artifact]` 五个采集点**逐个**在 body 里" (
    $content.Contains('[cmd] cmd=') -and $content.Contains('[env] caught_at=') -and
    $content.Contains('[fs] diff_pointer=') -and $content.Contains('[tool] chain=') -and
    $content.Contains('[artifact] hashes='))
Assert-True "a2: `[env]` 采集点在**启动器**(fork 前捕获 ⇒ launch_ns 早于 agent 运行)" (
    ([regex]::Matches($content, '\[env\] caught_at=launcher')).Count -eq 1)
Assert-True "a2: ★ `[tool]` **恒 uncore**(执行体内部 ⇒ 不可核; 绝不冒充可核证据)" (
    $content.Contains('[tool] chain=uncore'))
Assert-True "a2: ★ 负向自证 —— body 里**不存在**把它标成可核的形态(`chain=core`/`chain=verified`)" (
    -not ($content.Contains('chain=core') -or $content.Contains('chain=verified')))
Assert-True "a2: env 采集只用**可达命令**(`free -m`, 不读 `/proc` —— README 纪律 8)" (
    $content.Contains('free -m') -and -not $content.Contains('cat /proc/meminfo'))
Assert-True "a2: `[env]` 段用 `>` 建件 + `[cmd/fs/tool/artifact]` 段用 `>>` 追加(同 run 分两处采集)" (
    $content.Contains('} > "`$W/out/.executor-trace.txt`$EV_SUF"') -and
    $content.Contains('} >> "`$W/out/.executor-trace.txt`$EV_SUF"'))
Assert-True "a2: 主控侧把留痕件**归档进 runDir**(executor-trace.txt)" (
    $content.Contains("(Join-Path `$runDir 'executor-trace.txt')"))
# ⚠ 2026-09-25 (T1) **就地更正本条**: 原断言要求"派发前 body 里也有 `.attach` 的 reset" ——
#   T1 之后那条**已移进锁内落盘段**(理由见 DEV-LOG §27.11-A), 故此处改为只认"中转目录"。
#   若有人把 `.attach` 的重置搬回派发前, 由下面 t1 段的**位置断言**兜住。
Assert-True "o57: collect 的拉回清单**改为引用**同一真值(不再手写字面量)" (
    $content.Contains('$evNames = $Script:EV_STAGE_NAMES'))
# 位置不变量: 清理段必须**早于**主 run body 对 `out/` 的写入(否则会删掉本次自己刚写的件)。
$iGc = $content.IndexOf('$evGcCmd')
$iProg = $content.IndexOf('out/.progress')
Assert-True "o57: 清理段**早于** out/ 任何写入(位置不变量)" (
    $iGc -gt 0 -and $iProg -gt $iGc)

# --- ★★ O-71 (2026-09-25): 环境层 `Remove-Item` 包装器吐 `$null` ⇒ 把**函数返回值**污染成数组 ---
# 一手复现(最小, 已写进 DEV-LOG §38): 本机 profile 把 `Remove-Item` 别名到 `__Safe-Remove-Item-Wrapper`,
#   该包装器**每次调用都往管道吐 1 个 `$null`**（同一命令、同一文件的两个计数: 包装器 = 1,
#   原生 `Microsoft.PowerShell.Management\Remove-Item` = 0）。
# 症状链(实测): `Get-UniqueRunStamp` 的**抢占 GC 一执行** ⇒ 它返回 `@($null, <ts>)` ⇒ 调用方 `$ts` 变**数组**
#   ⇒ `"agent-cli-task-$ts.sh"` 里多一个空格 ⇒ 远端 `bash: /tmp/agent-cli-task-: 没有那个文件或目录`
#   ⇒ **exit 255**（报错点离病因很远 ⇒ 曾被误判为"网络/站上问题"）。
# ⇒ 判据取**全文件级**（不逐函数写），防"下次换个函数再漏一遍"。
$rmBad = @()
$rmNo = 0
foreach ($ln in ($content -split "`n")) {
    $rmNo++
    # ⚠ 归一化两步都**必需**: ① 去注释(`#` 之后非代码) ② 剥单/双引号内文本。
    #   漏掉 ② 会**恒红** —— 本段自己的 ABORT 消息串里就含 `Remove-Item` 这个词（实测）;
    #   而"用全文子串判"正是 O-65 那次假绿的同一个坑（该判据必须只看代码）。
    $cOnly = $ln -replace '#.*$', ''
    $cOnly = $cOnly -replace "'[^']*'", 'Q'
    $cOnly = $cOnly -replace '"[^"]*"', 'Q'
    $nRm = ([regex]::Matches($cOnly, 'Remove-Item')).Count
    if ($nRm -gt 0) {
        $nOut = ([regex]::Matches($cOnly, '\| Out-Null')).Count
        if ($nOut -lt $nRm) { $rmBad += "L$rmNo($nRm/$nOut)" }
    }
}
Assert-True "o71①: 代码行里**每个** Remove-Item 都 `| Out-Null`(违规: $($rmBad -join ', '))" (
    $rmBad.Count -eq 0)
Assert-True "o71②: `Get-UniqueRunStamp` 尾注**写明**根因与包装器名(防有人把它当噪声删掉)" (
    $content.Contains('本函数**返回一个 18 位字符串**') -and
    $content.Contains('__Safe-Remove-Item-Wrapper'))
Assert-True "o71③: `$ts` 消费点有**形状 fail-closed**(数组 ⇒ exit 13; 绝不静默取一个元素接着跑)" (
    $content.Contains('if ($ts -is [array]) { Write-Host "ABORT: ts 形状异常'))

# --- O-73 (2026-09-25): 失败路径清理的**射程收窄**（`rm` 掉 `.agent-lock` = unlink ⇒ 并发持锁者被静默降级） ---
# 为什么这条是 P1: `flock` 的互斥**绑在 inode 上**; `rm` 只 unlink 目录项 ⇒ 并存的持有者仍锁着**旧** inode,
#   后来者却能在**新** inode 上取到 "exclusive" ⇒ 与仍然活着的 shared 持有者并存 = rwlock 语义被破。
# 旁证(一手): O-72 抓到的孤儿 `fd 9 = .agent-lock (deleted)` —— "持锁者存在而锁文件已被 unlink" 真实发生过。
# 另一半: `out/.meta` / `out/.progress` 在 D4(per-run 命名)后**已不是本 run 的件** ⇒ 去删它们 = 删别人的件,
#   与 D2 刚移除的 `$evRmCmd` **完全同类**。⇒ 两项都去掉, **只留 subject-state**（卡的产物不是 per-run 命名的）。
Assert-True "o73①: 失败清理**不再预置**固定名(旧四项 `out/.meta`+`out/.progress`+lock+state 已删)" (
    $content.Contains('$del = @()') -and
    -not $content.Contains("'out/.meta','out/.progress'") -and
    -not $content.Contains("'.agent-lock','.agent-state.json'"))
Assert-True "o73②: 声明产物(subject state)仍被清 —— 收窄没有把它一起关掉" (
    $content.Contains('$del += $st'))
Assert-True "o73③: 射程打成**可观测行**(`O46_CLEAN_SCOPE:`) —— 否则『刻意不清』与『没清』长得一样" (
    $content.Contains('O46_CLEAN_SCOPE: 按 O-73 刻意**不删**'))

# --- O-75 (2026-09-25): 探针 ssh 必须有**整体墙钟**（`ConnectTimeout` 只管 TCP connect, 不管名字解析） ---
# 一手实测: 六并发时 A/B 两站(`.local` ⇒ mDNS)的 `ssh … 'echo alive'` 各**挂约 10 分钟**;
#   杀掉那两条探头 ⇒ 两条 run 立刻继续并 `exit=0` ⇒ 卡点只在探头。正反两侧已在本机验过
#   (远端 `sleep 60` + 3s 上限 ⇒ `code=124 / 耗时 3s`; `echo alive` ⇒ `ok=True`)。
Assert-True "o75①: 有**有墙钟的探针执行器**(常量 + WaitForExit(ms) + 超时 Kill + 124 码)" (
    $content.Contains('$Script:SSH_PROBE_CAP_S = 45') -and
    $content.Contains('if (-not $p.WaitForExit($TimeoutS * 1000))') -and
    $content.Contains('try { $p.Kill() } catch { }') -and
    $content.Contains('return @{ ok = $false; code = 124;'))
# ⚠ 结构性保证: BatchMode 由 helper **强制**加 —— 那条"全部 ssh 调用点必带 BatchMode"的夹具是 **AST 级**
#   的, 扫不到 `$psi.Arguments` 这个字符串 ⇒ 靠调用方自觉就会**静默**跳出护栏。
Assert-True "o75②: `-o BatchMode=yes` 由该 helper **强制**加(不靠调用方自觉, 见 o75 注释)" (
    $content.Contains('-o BatchMode=yes " + $Arguments'))
Assert-True "o75③: `Test-RemoteReach` 改走该 helper(它是四条主路 ssh 入口的共同前置闸)" (
    $content.Contains('$r = Invoke-CappedSsh -Arguments "-o ConnectTimeout=8 $hostName') -and
    -not $content.Contains('ssh -o ConnectTimeout=8 -o BatchMode=yes $hostName'))
# ⚠ **诚实边界**: 派发主体**刻意不加**主控侧墙钟(强杀 ssh 会让远端任务继续跑而证据全丢) ⇒ 源码必须写明,
#   否则后来者会"顺手全加"并把那条纪律变成假全覆盖。
Assert-True "o75④: 源码写明『派发主体刻意不加墙钟』及其理由(防顺手全加 ⇒ 假全覆盖)" (
    $content.Contains('刻意不加') -and $content.Contains('远端任务还在跑 + 本地证据全丢'))
# --- O-75 残面② 收口 (2026-09-26): 站上 claude 的两条**前置探针**也改走有整体墙钟的执行器 ---
# 为什么当时没做（原文）: 它们的 argv 里含**双引号**（`test -f "$HOME/…"`），改用原始参数字符串会重开纪律 12 的引号地狱。
# ⇒ 本轮的做法是**从根上消掉引号**：路径不含空格 ⇒ 那对双引号本来就不需要。
Assert-True "o75⑤: 两条站上前置探针改走有**整体墙钟**的执行器（残面②收口）" (
    $codeOnlyFull.Contains('Invoke-CappedSsh -Arguments ("-o ConnectTimeout=8 ${remoteUser}@${hostName} bash /tmp/_station_ready.sh $alias")') -and
    $codeOnlyFull.Contains('Invoke-CappedSsh -Arguments ("-o ConnectTimeout=8 ${remoteUser}@${hostName} " + $probe)'))
Assert-True "o75⑥: 探针命令**一个双引号都不含**（`$HOME` 那对引号已去掉 ⇒ 不再有引号地狱可踩）" (
    $content.Contains("test -f `$HOME/.config/rpc/openrouter.key") -and
    -not $content.Contains('test -f "$HOME/.config/rpc/openrouter.key"'))

# --- O-72 (2026-09-25): 采样器子壳**必须能自停** + 站上脚本副本**有出口** ---
# 一手取证: B 站抓到一条**活了 28.6h** 的孤儿 `bash /tmp/agent-cli-task-*.sh`(PPID=1, 继承锁 fd),
#   每 5s 往裸名 `.progress` 追写(kill 前持续增长 / kill 后立刻冻结) ⇒ 它就是那个写者。
#   机制: `sample_progress &` 是**子壳**, 父壳末尾 `SAMPLE=f` 到不了它 ⇒ 只能靠 `kill $SPID`。
Assert-True "o72①: 采样器**自带上限**且有 `break` 自停(SIGKILL 下陷阱不触发 ⇒ 这是最后一道防线)" (
    $content.Contains('SAMPLE_MAX_S=`$(( $timeout * 4 + 600 ))') -and
    $content.Contains('[ `$(( SAMPLE_N * 5 )) -ge `$SAMPLE_MAX_S ] && break'))
$iSampler = $content.IndexOf('sample_progress() {')
$iBreak = $content.IndexOf('SAMPLE_N * 5', $iSampler)
$iSleep = $content.IndexOf('sleep 5', $iSampler)
Assert-True "o72①b: `break` 在采样循环的 `sleep 5` **之前**(位置不变量)" (
    $iSampler -gt 0 -and $iBreak -gt $iSampler -and $iSleep -gt $iSampler -and $iBreak -lt $iSleep)
Assert-True "o72②: 有 `HUP/TERM/EXIT` 陷阱兜底杀子壳, 且陷阱体**始终 return 0**(rc 是契约字段)" (
    $content.Contains('trap cleanup_sampler HUP TERM EXIT') -and
    $content.Contains('kill "`$SPID" 2>/dev/null || true') -and
    $content.Contains('return 0'))
Assert-True "o72③: 站上脚本副本 `/tmp/agent-cli-task-*.sh` **按龄清**(无出口 ⇒ 腐化; 实测 B 站 101 个)" (
    $content.Contains("find /tmp -maxdepth 1 -name 'agent-cli-task-*.sh' -mtime +7 -delete"))
# ⚠ 这条是**防倒退**的: T1 那两个中转脚本用 `trap 'rm -f "$0"'` 自删(因为它们**不**走重试链),
#   而主 body **走** `Invoke-RemoteScript` 的网络重试(同一路径再 bash 一次) ⇒ 自删会把"成功"判成 127。
# ⚠ 2026-09-29 期望值更新（**不是回归**）：该句原文里的 `` `bash` `` 落在**双引号 here-string 内** ⇒
#   PS 会把单反引号当转义吃掉 ⇒ 生成件与源码不一致（详见 `o117`）。⇒ 源码按设计改为**双写**
#   ``` ``bash`` ```（渲染出字面反引号）⇒ 本断言同步改期望值。★ 语义一字未变。
Assert-True "o72④: 源码写明【为什么主 body 不自删】(防后来者照抄 T1 的 trap 自删)" (
    $content.Contains('把成功判成失败') -and $content.Contains('再 ``bash`` 一次'))
# ── o117 (2026-09-29): 双引号 here-string 内的「反引号 + 转义字母」会把 markdown 内联码变成**控制字符** ──
#   一手事故: 当日 23:01 批 **4/4 全挂 `exit=255`** —— A2 的采集点注释里写了 `` `nproc` `` / `` `free -m` `` /
#   `` `nvidia-smi` ``，而 `@"..."@` **先做 PS 转义**：`` `n ``→LF · `` `f ``→FF ⇒ 注释**后半截被推出 `#` 之外**
#   ⇒ bash 当命令跑（`proc/ree: 没有那个文件或目录`）⇒ **整条派发链死**（且报错点离病因很远）。
#   ★★ 当时静态断言 `o72④` **全绿** —— 又是本夹具自述的「查'串在不', 查不出'这条链现在跑不跑得起来'」。
#   ⇒ 口径: 双引号 here-string **区段内**，**奇数个**反引号紧邻 [nftbrva0] ⇒ 必红。
#      （**双写** ``` `` ``` 即安全 —— PS 渲染成**字面反引号**，源码与生成件重新一致。）
#   ⚠ 区段判定用**行式**（行尾 `@"` 开、行内仅 `"@` 收）—— 与 `Invoke-RemoteScript` 实际生成的一致，
#     不用跨文件非贪婪正则（那会被注释里偶然出现的 `@"` 骗出假区段）。
$hLines = $content.Split("`n")
$hInDq = $false
$hBad = @()
for ($hk = 0; $hk -lt $hLines.Count; $hk++) {
    $hCur = $hLines[$hk]
    if ($hInDq) {
        if ($hCur.Trim() -eq '"@') { $hInDq = $false; continue }
        foreach ($hmm in [regex]::Matches($hCur, '(`+)([nftbrva0])')) {
            if (($hmm.Groups[1].Value.Length % 2) -eq 1) { $hBad += ("L$($hk+1)=" + $hCur.Trim()) }
        }
    } elseif ($hCur.TrimEnd().EndsWith('@"')) { $hInDq = $true }
}
Assert-True "o117: 双引号 here-string 内**不得**出现【奇数个反引号 + n/f/t/b/r/v/a/0】(PS 当转义 ⇒ 注入控制字符 ⇒ 生成件坏)（危险点 $($hBad.Count) 处）" ($hBad.Count -eq 0)
# ★★ o72⑤/⑥ = **行为测试**（离线, 用本地 Git Bash 跑**同一段结构**）——
#   为什么非有不可: 静态断言只验"那行文本在"。而**首跑(2026-09-26)实测**抓到的缺陷恰恰是
#   "文本在、但**跑不起来**": `[ $(( n * 5 )) -ge SAMPLE_MAX_S ]` 少了 `$` ⇒ `[: SAMPLE_MAX_S: 需要整数表达式`
#   ⇒ 整个 run `exit=255`。⇒ 正是 DEV-LOG §26.4「夹具查'串在不', 查不出'这条链现在跑不跑得起来'」。
#   (`$lb` = 上面 O-15 段已解析出的本地 Git Bash; 跑命令用 `Invoke-LocalBashCmd` ——
#    它把 stdout+stderr 落日志并只回 rc ⇒ **不会**因 bash 往 stderr 写字而触发 PS 的 NativeCommandError,
#    这正是本次第一版踩的坑: 直接 `2>&1` 捕获负例 ⇒ 夹具自己中断(exit 1)而不是报 FAIL)。
$logLoop = Join-Path $env:TEMP 'fm_o72_loop.log'
$logPos = Join-Path $env:TEMP 'fm_o72_pos.log'
$logNeg = Join-Path $env:TEMP 'fm_o72_neg.log'
foreach ($f in @($logLoop, $logPos, $logNeg)) { Remove-Item $f -ErrorAction SilentlyContinue }
$rcLoop = Invoke-LocalBashCmd -bashPath $lb -cwd $env:TEMP -logFile $logLoop -cmd 'SAMPLE_MAX_S=12; SAMPLE_N=0; while [ 1 = 1 ]; do SAMPLE_N=$(( SAMPLE_N + 1 )); [ $(( SAMPLE_N * 5 )) -ge $SAMPLE_MAX_S ] && break; sleep 0; done; echo "STOPPED_N=$SAMPLE_N"'
$rcPos = Invoke-LocalBashCmd -bashPath $lb -cwd $env:TEMP -logFile $logPos -cmd 'SAMPLE_N=3; SAMPLE_MAX_S=12; [ $(( SAMPLE_N * 5 )) -ge $SAMPLE_MAX_S ] && echo CMP_OK'
$rcNeg = Invoke-LocalBashCmd -bashPath $lb -cwd $env:TEMP -logFile $logNeg -cmd 'SAMPLE_N=3; SAMPLE_MAX_S=12; [ $(( SAMPLE_N * 5 )) -ge SAMPLE_MAX_S ] && echo CMP_OK'
$outLoop = "$(Get-Content $logLoop -Raw -ErrorAction SilentlyContinue)"
$outPos = "$(Get-Content $logPos -Raw -ErrorAction SilentlyContinue)"
$outNeg = "$(Get-Content $logNeg -Raw -ErrorAction SilentlyContinue)"
Assert-True "o72⑤(行为): 采样循环**真能自停**(上限 12s ⇒ n=3 即 break; 不是'文本在就算过')" (
    $rcLoop -eq 0 -and $outLoop -match 'STOPPED_N=3')
Assert-True "o72⑥(行为·先验红): 带 `$` ⇒ 比较成立; **裸名** ⇒ `[` 报错、打不出 CMP_OK" (
    $rcPos -eq 0 -and $outPos -match 'CMP_OK' -and -not $outNeg.Contains('CMP_OK'))
foreach ($f in @($logLoop, $logPos, $logNeg)) { Remove-Item $f -ErrorAction SilentlyContinue }

# --- O-67 (2026-09-25): egress 的 `SPLIT_WARN` 措辞必须与**实测**一致（实测 2 片/2 站 = **真并行**） ---
# 旧措辞 "egress has single route, fanout may not parallelize" 是**读码推断**，已被 `split` 实测推翻
#   （`wall_ms=31396` ≈ 单片+开销，远低于串行下界 44s）⇒ 留着它会让读者**放弃一条可用的能力**。
# ⚠ 判据必须**只看代码**：改动说明里必然要**引用旧措辞**（否则读者不知道改了什么），
#   而全文子串会让"引用"与"仍在用"混为一谈。⇒ 复用上面 o68 段已建好的 `$codeOnlyFull`（去 `#` 之后的部分）。
#   ★ 这是同一个坑的**第三次**实例：O-65（假绿：注释能蒙过判据）· O-73（假红：注释里的变量名绊倒判据）· 本条。
#     ⇒ 凡"判某串在/不在"的断言，**先问一句：它会不会被注释影响？**
Assert-True "o67①: SPLIT_WARN **不再**断言『出网档 fan-out 可能不并行』(只看代码)" (
    -not $codeOnlyFull.Contains('fanout may not parallelize'))
# ⚠ 2026-09-26 期望值更新（**是"夹具陈旧"不是回归**）：代码侧按新的取证把括号里的实测数字
#   从「2 片/2 站成立」改成「2 片/2 站、3 片/3 站均成立」（O-67 补测满宽度 3/3，见台账）。
#   ⇒ 顺手把本断言**改成不锚具体数字** —— 否则"证据每增长一次就要改一次夹具"，
#     而这类摩擦的常见下场是**有人干脆把断言删掉**（比不锚更危险）。
Assert-True "o67②: 把条件写成**账户/站粒度**（跨站独立 key ⇒ 可并行）；实测数字随取证更新，断言只锚措辞结构" (
    $content.Contains('并行性取决于**账户/站粒度**') -and
    $content.Contains('跨站（各站独立 key）= 可并行') -and
    $content.Contains('实测') -and $content.Contains('均成立'))

# --- O-70 修法③ (2026-09-26): `orph2` 的**自匹配**不能靠"文本巧合"来挡 ---
# 一手实测（三站对照）: 无残留时 **NAIVE 版（只把排除键换成 `ps -eo`）会多报 1 行 —— 就是 `grep` 进程自己**；
#   而 **NEW 版（按 pgid 排除自己的进程组）0 行**；有真残留时 NEW **只列出真的那条**。
Assert-True "o70①: 探针按 **pgid** 排除自己的进程组（结构性修法，不靠模式串）· **读 ops/rpc_*.py**" (
    $checkCode.Contains('pid=,pgid=,etimes=,args=') -and
    $checkCode.Contains('awk -v pg=$(') -and
    $checkCode.Contains('$2!=pg'))
Assert-True "o70②: **反向断言** —— 不许退回 `grep -v -e grep` 那种'恰好挡住'的文本巧合（它会静默排掉含 `grep` 的真残留）" (
    -not $checkCode.Contains('grep -v -e grep'))

# --- O-76 (2026-09-25): 私有中转目录的**按龄清**（"派发在 body 之前中止"那一格的出口） ---
# 一手泄漏: B 站 2 个残留（含 attach/ 与 golden.tgz，其中一个是 O-71 那次 aborted 派发）。
# ⚠ 这条是**破坏性命令** ⇒ 判据必须双向: ①源码只按龄 ②**行为上**老件被删、**新件保留**。
Assert-True "o76①: 有 `agent-stage-*` 的按龄清(目录形态 + `-mtime +7` + `-exec rm -rf`)" (
    $content.Contains("find /tmp -maxdepth 1 -type d -name 'agent-stage-*' -mtime +7 -exec rm -rf {} +"))
# ⚠ 只看代码: O-46 段的**注释**里为警示写了"绝不能用通配 `/tmp/agent-stage-*`" ⇒ 全文子串会假红
#   （同 o67① 的坑，第三次；见上面 o67 那段的注释）。
Assert-True "o76②: 代码里**没有**『通配删所有 agent-stage』的危险写法(会误删在飞的)" (
    -not $codeOnlyFull.Contains('rm -rf /tmp/agent-stage-*') -and
    -not $codeOnlyFull.Contains("/tmp/agent-stage-*'"))
# ★★ 行为测试（本地 Git Bash）: 造"8 天前"与"刚刚"各一个 agent-stage-*，跑**同一条 find** ⇒
#   老件必须被删、**新件必须留下**（后者才是"不误删在飞的"那半个判据；只验"删掉老的"是不够的）。
$o76Root = (Join-Path $env:TEMP 'fm_o76_stage_probe').Replace('\', '/')
$log76 = Join-Path $env:TEMP 'fm_o76_find.log'
Remove-Item $log76 -ErrorAction SilentlyContinue
$oldStamp = (Get-Date).AddDays(-8).ToString('yyyyMMddHHmm')
$cmd76 = "rm -rf '$o76Root'; mkdir -p '$o76Root/agent-stage-OLD/a' '$o76Root/agent-stage-NEW/b'; touch -t $oldStamp '$o76Root/agent-stage-OLD'; find '$o76Root' -maxdepth 1 -type d -name 'agent-stage-*' -mtime +7 -exec rm -rf {} + ; ls -1 '$o76Root'"
$rc76 = Invoke-LocalBashCmd -bashPath $lb -cwd $env:TEMP -logFile $log76 -cmd $cmd76
$out76 = "$(Get-Content $log76 -Raw -ErrorAction SilentlyContinue)"
Assert-True "o76③(行为): 8 天前的被删、**刚刚的保留**（= 不误删在飞的；双向）" (
    $rc76 -eq 0 -and $out76 -match 'agent-stage-NEW' -and -not $out76.Contains('agent-stage-OLD'))
Remove-Item $log76 -ErrorAction SilentlyContinue
if (Test-Path ($o76Root -replace '/', '\')) { Remove-Item ($o76Root -replace '/', '\') -Recurse -Force -ErrorAction SilentlyContinue }

# --- O-77 (2026-09-26): 框架保留目录必须永远从 sync 排除（同站并发 tar race 的根因） ---
# 一手实测: 同站 3 张 readonly 卡并发 ⇒ 3/3 死在 sync（`tar: ./agent-out: file changed as we read it`）。
# ⚠ O-78② 把"补一个字面量"改成"取唯一真值常量" ⇒ 本组断言**随之改形**（旧断言查 `@('agent-out')`，已不存在）。
Assert-True "o77①: 唯一真值常量含 agent-out（框架保留目录不再散落各写一份）" (
    $codeOnlyFull.Contains("`$Script:FRAMEWORK_RESERVED_DIRS = @('out', '.golden', '.attach', 'agent-out', '.agentsync', '.git')"))
# ⚠ 顺序判据: 并入必须**发生在** Convert-ToExcludeArgs **之前** —— 否则清单算出来也不会进 tar 的 --exclude
#   （同族先例: D4 的"后缀定义必须早于第一个写点"）。
Assert-True "o77②: sync 并入的是**该常量**，且发生在 Convert-ToExcludeArgs 之前（否则不生效）" (
    $codeOnlyFull.Contains('$excl = @($excl) + $Script:FRAMEWORK_RESERVED_DIRS') -and
    $codeOnlyFull.IndexOf('$excl = @($excl) + $Script:FRAMEWORK_RESERVED_DIRS') -lt
    $codeOnlyFull.IndexOf('$exArgs = Convert-ToExcludeArgs $excl'))
# ⚠ 只看代码会漏掉这条: 本条要的正是**源码注释里必须存留的理由**（为什么写在代码而非各 proj 的 .agentsync）。
Assert-True "o77③: 源码里写明了『为什么写在代码而非载体 .agentsync』(版本控制内才是真值源)" (
    $content.Contains('修复必须落在版本控制内的真值源上') -and $content.Contains('file changed as we read it'))

# --- O-78 (2026-09-26): 并行面两处"说了等于没说" ---
# ① 排他拒绝的**文案**：实测（DEV-LOG-014 §40.6）3 个 **shared** run 在跑时，一张想取 exclusive 的卡被拒，
#    文案却写「已有**排他**派发在跑」⇒ 把持有者说错、把排障方向指反。修法 = 按事实说话 + 明说不可得。
Assert-True "o78①: 源码**不再**断言『已有排他派发在跑』（实测会说错持有者）" (
    -not $codeOnlyFull.Contains('已有**排他**派发在跑'))
Assert-True "o78①b: 拒绝分支改报**实际持有者**，且读不到时明确说不可得（不退回去猜）" (
    $codeOnlyFull.Contains('Format-WorkspaceLeaseHolder') -and
    $content.Contains('持有者**不可得**') -and
    $content.Contains('绝不退回去猜'))
Assert-True "o78①c: 租约获取时写 who 旁路（Windows 文件锁**没有元数据** ⇒ 只能靠旁路文件）" (
    $codeOnlyFull.Contains('Get-LeaseWhoPath') -and $codeOnlyFull.Contains('agent-cli-lease-') -and
    $codeOnlyFull.Contains('mode=$(if ($Exclusive) { ''exclusive'' } else { ''shared'' })'))
# ② 框架保留清单**合流为单一真值**：此前 sync 排除与站上 diff 过滤各写一份 ⇒ 各自漂移（O-77 就是这么踩的）。
Assert-True "o78②: 站上 diff 过滤的正则**从常量派生**，源码里不再留第二份字面量" (
    $codeOnlyFull.Contains('Get-FrameworkReservedDirRegex') -and
    $codeOnlyFull.Contains('Get-FrameworkReservedFileRegex') -and
    -not $codeOnlyFull.Contains("grep -v -E '^(out|"))
Assert-True "o78②b: 两条派生正则**确被站上 body 调用**（常量存在 ≠ 真用上了）" (
    $codeOnlyFull.Contains("grep -v -E '`$(Get-FrameworkReservedDirRegex)'") -and
    $codeOnlyFull.Contains("grep -v -E '`$(Get-FrameworkReservedFileRegex)'"))

# --- O-79 真根因 (2026-09-26): `Invoke-CappedSsh` 必须给子进程"空且立即关闭的 stdin" ---
# 一手 A/B/C（后台 job 上下文）: ① stdin 继承 ⇒ TIMEOUT 20s ② redirect+Close ⇒ 179ms ③ 裸 `ssh -n` ⇒ 179ms。
# ⚠ 这条缺陷能装一天没被发现, 是因为它**只在后台/批处理上下文**触发（交互上下文里 stdin 会 EOF）。
Assert-True "o79①: helper 重定向 stdin（否则 ssh 等 stdin EOF ⇒ 后台/批处理上下文每次必挂）" (
    $codeOnlyFull.Contains('$psi.RedirectStandardInput = $true'))
Assert-True "o79②: 启动后**立即** Close() 子进程 stdin（只设 redirect 不关 = 仍永不 EOF ⇒ 白设）" (
    $codeOnlyFull.Contains('$p.StandardInput.Close()'))
Assert-True "o79③: 三条对照证据留在源码里（继承=TIMEOUT / redirect+Close=179ms / 裸 ssh -n=179ms）" (
    $content.Contains('stdin 继承** ⇒ **TIMEOUT 20s') -and $content.Contains('裸 `ssh -n`'))
Assert-True "o79④: 写明『为什么单发测不出来』（交互上下文 stdin 会 EOF；后台/批处理才触发）" (
    $content.Contains('为什么单发时测不出来') -and $content.Contains('每次必挂'))

# --- O-80 (2026-09-26): 批次派发入口（"多张不同卡并发"）—— 落档见 DEV-LOG-014 §42 ---
Assert-True "o80①: 有 batch verb 且落在既有 `$Command` 派发链里 + 进 usage 文本" (
    $codeOnlyFull.Contains("`$Command -eq 'batch'") -and
    $codeOnlyFull.Contains('agent-cli batch <proj> --card <清单文件>'))
# ⚠ 措辞就地更正（§42.7 ② 原写"子进程必须 redirect stdin+Close"）: 实际选型 = **Start-Job + 原生调用**,
#   **不自起 ProcessStartInfo** ⇒ 子进程 stdin 由 shell 正常处理、ssh 的 stdin 由 `Invoke-CappedSsh`（O-79 修好）承担。
#   ⇒ 判据改成: 用 Start-Job 机制 + 源码写明"不在本层重复造一遍"（重复造 = 两处真值）。
Assert-True "o80②: batch 用 Start-Job 机制, 且源码写明『不在本层重复造 stdin 处理』" (
    $codeOnlyFull.Contains('Start-Job -ScriptBlock') -and $content.Contains('不在本层重复造一遍'))
Assert-True "o80③: 输出落日志文件（源码写明不用 OS 管道收集, 防缓冲死锁）" (
    $codeOnlyFull.Contains('_batch\') -and $content.Contains('不用 OS 管道收集'))
Assert-True "o80④: 每站默认并发 1（v1 只跨站并行）" (
    $codeOnlyFull.Contains('$Script:BATCH_PER_STATION = 1'))
Assert-True "o80⑤: 单卡墙钟默认 2400s, 且超时**显式记为未完成**（绝不静默）" (
    $codeOnlyFull.Contains('$Script:BATCH_TIMEOUT_S = 2400') -and $content.Contains('显式记为未完成'))
Assert-True "o80⑥: 三条硬约束写在源码里（ADR-0004 不加脚本 / param 块加不了参数 / env 桥是权宜）" (
    $content.Contains('ADR-0004') -and $content.Contains('加不了新参数') -and $content.Contains('权宜, 不是设计偏好'))
Assert-True "o80⑦: >1 每站并发**显式拒绝**（不许静默按 1 跑）+ 说明『计划==现实』的钉站理由" (
    $codeOnlyFull.Contains('BATCH_ABORT: AGENT_BATCH_PER_STATION=') -and $content.Contains('plan == reality'))
# v1.1（2026-09-26）：清单新增逐卡附件 `attach=`（D7-P0 三卡都要输入摘要 ⇒ 无它就只能单张跑）
Assert-True "o80⑧: 清单支持逐卡附件 `attach=`（解析 + 缺失 fail-fast + 传绝对路径进 -Attach）" (
    $codeOnlyFull.Contains("'^(?i)attach=(.+)$'") -and $codeOnlyFull.Contains("'ATTACH_NOT_FOUND'") -and
    $codeOnlyFull.Contains('$h.Attach = @($c.attachAbs)'))
# ★ 2026-09-26 检查时发现的自伤: 汇总声称"以 runDir 为真值", 但文件名写成 `run.json`（**该文件永不存在**）
#   ⇒ Test-Path 恒假 ⇒ **静默回落到日志**。真值源是 **`.agent-run.json`**（有点前缀，含 exit_code/status/accept）。
Assert-True "o80⑨: 汇总从 **`.agent-run.json`** 读真值（不是 `run.json`）+ 回落时显式标来源" (
    $codeOnlyFull.Contains("'.agent-run.json'") -and -not $codeOnlyFull.Contains("Join-Path `$runDir 'run.json'") -and
    $codeOnlyFull.Contains("`$exitSrc = 'log'") -and $codeOnlyFull.Contains('src={5}'))
# ★ 2026-09-26 补：**标签也必须是真名**。上一版只判了"读哪"（路径），没判"说读了哪"（标签）
#   ⇒ 实测汇总里打出 `src=run.json`（而实际读的是 `.agent-run.json`）= **标签在说谎**，
#     与 O-81 是同一件事的下一层（上次错在读的文件名、这次错在对外声明的文件名）。
Assert-True "o80⑨b: `src=` 打出的**标签**也必须是真名（读对了但说错，仍是'没读到'的同族）" (
    -not $codeOnlyFull.Contains("`$exitSrc = 'run.json'") -and
    $codeOnlyFull.Contains("`$exitSrc = '.agent-run.json'"))
# ★ O-116（2026-09-29）: 汇总**逐卡取值必须限定在"本卡的块"内** —— 站级日志是"多卡**顺序追加**"
#   （同站串行 ⇒ 一个 log 文件里 N 张卡首尾相接）。在**整站**日志里取 `TASK_DONE`/`RUNSTAMP` 的末行
#   ⇒ **每张卡都拿到末卡的值** ⇒ 用**末卡**的 runDir 读 `.agent-run.json` ⇒ 覆盖逐卡 rc。
#   一手实证（本批 3 卡同钉 B）：`xrev2` 真 `rc=1` / 站级日志 `TASK_RC=9` / 产物缺失，
#   而官方汇总三行**同一个 runDir**（末卡 `xrev3` 的）+ `exit=0` + `BATCH_DONE: 失败或未完成=0`
#   ⇒ 这不是"读数偏差"，是**判决级假绿**（失败被报成成功）。同族 = O-57（跨 run 证据错配）。
Assert-True "o80⑩: 汇总**先按卡切块**（块首 = 子进程写的 marker `=== CARD <卡> rc=<rc> ===`）" (
    $codeOnlyFull.Contains("^=== CARD (.+) rc=.* ===") -and $codeOnlyFull.Contains('$blocks'))
# ⚠ 两条合起来才非空转：⑩b 单独被"删掉整个取值段"满足（那是不算）⇒ ⑩c 必须证明"改成从块里取"
Assert-True "o80⑩b: `TASK_DONE`/`RUNSTAMP` **不再取自整站 `$txt`**（整站取末行 = 每卡拿到末卡的值）" (
    -not $codeOnlyFull.Contains('$txt | Where-Object { "$_" -like ''*TASK_DONE dir=*'' }') -and
    -not $codeOnlyFull.Contains('$txt | Where-Object { "$_" -like ''*RUNSTAMP:*'' }'))
Assert-True "o80⑩c: 两者**取自本卡的块**（`$clines`），且按卡取块是「取最后一个」（同卡重复行时以末次为准）" (
    $codeOnlyFull.Contains('$clines | Where-Object { "$_" -like ''*TASK_DONE dir=*'' }') -and
    $codeOnlyFull.Contains('$clines | Where-Object { "$_" -like ''*RUNSTAMP:*'' }') -and
    $codeOnlyFull.Contains('$blocks | Where-Object { $_.card -eq $c.card } | Select-Object -Last 1'))

# --- O-56 (2026-09-25): 基线"**声明无条件 / 产出有条件**"(两处) ---
# ① 主路: `accept-cmds` 原为**裸列**, 而站上只在 `[ -n "$ACCEPT_B64" ]` 时才写 ⇒ 无 accept 的卡
#    每个 run 假报一条 missing-artifact gap。⇒ 与 `accept-output` **同条件列**(= O-29 对 golden-cmd 的同法)。
$iFn = $content.IndexOf('function Get-FrameworkSubjects')
$iList = $content.IndexOf('$list = @(', $iFn)
$iHasAcc = $content.IndexOf('if ($hasAccept) {', $iList)
$segBase = if ($iList -gt 0 -and $iHasAcc -gt $iList) { $content.Substring($iList, $iHasAcc - $iList) } else { '' }
# ⚠ needle 必须用**键值形态** `name = 'accept-cmds'`，不能用裸词 —— 该段里有说明注释也含这个词
#   (夹具自身踩过: 第一版用裸词 ⇒ 恒红)。
Assert-True "o56①: 主路基线**不再裸列** accept-cmds(无 accept 的卡永不产出该件)" (
    $iFn -gt 0 -and $iList -gt $iFn -and $iHasAcc -gt $iList -and -not ($segBase -match "name = 'accept-cmds'"))
Assert-True "o56①: accept-cmds 已与 accept-output **一起**条件列" (
    $iHasAcc -gt 0 -and ($content.Substring($iHasAcc, 400) -match "name = 'accept-cmds'"))
# ② 备路: `stderr` 在基线里**无条件声明** ⇒ 归档侧**必须**保证产出(缺件则补空件),
#    **不改成条件声明** —— 失败路径的 stderr 恰是最该留的证据。
Assert-True "o56②: 备路基线仍**无条件声明** stderr(未被改成条件声明)" (
    $content.Contains("@{ name = 'stderr';"))
Assert-True "o56②: 备路归档侧补空件(声明无条件 ⇒ 产出也必须无条件)" (
    $content.Contains('if (-not (Test-Path $errTxt))'))

# --- O-59 / T1 (2026-09-25): staging 进锁 + **危险面 ⇒ 排他**（一对，缺一不可） ---
# 先验红(实测, DEV-LOG §27.11-G): 两跑各带 1 件却都 `ATTACH_MANIFEST_LINES=2`、agent 都列出对方的件。
# 本段钉四件事: ① 危险面判据 ② 锁模式公式 ③ `.attach` 的重置**只在锁内** ④ 落盘段早于 manifest 采样。
Assert-True "t1①: 危险面判据 = 有附件 ∨ golden active(**单一来源** `$leaseX`, O-62/C1 上移)" (
    $content.Contains('$leaseX = (($attach.Count -gt 0) -or $goldenActive)') -and
    $content.Contains('$dangerFace = $leaseX'))
Assert-True "t1②: 锁模式 = `readonly ∧ ¬危险面` 才 shared(否则 exclusive)" (
    $content.Contains('$flockShared = if ($readonly -and -not $dangerFace) { ''1'' } else { ''0'' }'))
$iLockAcq = $content.IndexOf('LOCK_ACQUIRED pid=')
$iAttachReset = $content.IndexOf('rm -rf "`$W/.attach" && mkdir -p "`$W/.attach"')
Assert-True "t1③: `.attach` 的重置**出现在 LOCK_ACQUIRED 之后**(⇒ 只在锁内)" (
    $iLockAcq -gt 0 -and $iAttachReset -gt $iLockAcq)
Assert-True "t1④: 落盘段早于 `.attach-manifest` 采样(manifest 记的是注入的字节)" (
    $content.IndexOf('ATTACH_STAGED=') -gt 0 -and
    $content.IndexOf('ATTACH_STAGED=') -lt $content.IndexOf('out/.attach-manifest.txt'))
# console 侧**不得**再碰共享面: 附件 scp 目标与 golden 中转都必须落在 `$stage`
Assert-True "t1⑤: 附件 scp 落点 = 私有中转(不是 `$W`)" (
    -not $content.Contains('${hostName}:$Script:WORKSPACE_ROOT/$proj/.attach/') -and
    $content.Contains('${hostName}:$stage/attach/'))
Assert-True "t1⑥: golden 只传中转(`$stage/golden.tgz`), 旧的 `$goldenInject` 已删" (
    $content.Contains('${hostName}:$stage/golden.tgz') -and
    -not $content.Contains('$goldenInject'))
Assert-True "t1⑦: 中转目录有**失败路径兜底**清理(且用本 run token, 不用通配)" (
    $content.Contains('rm -rf `"/tmp/agent-stage-$($Script:RUN_TOKEN)`"'))
# ⚠ O-59/T1 实测踩到(并发才现形): 这两个 body 的内容现在是 **per-run** 的(含各自 `$STAGE`),
#   而远端落点曾是**固定名** ⇒ 并发时 B 覆盖 A 的脚本 ⇒ A 建出 **B 的** stage ⇒ A 的 scp 必失败。
#   (与 F-1/F-2/F-14/O-31 同族: "固定远端名 + 并发"必互踩。) 故名字必须带 per-run 身份。
Assert-True "t1⑧: 两处附件中转脚本名带 per-run 身份(固定名 + per-run 内容 = 并发互踩)" (
    $content.Contains('LocalName "agent-cli-attach-reset-$($Script:RUN_TOKEN).sh"') -and
    $content.Contains('LocalName "agent-cli-attach-mkdir-dir-$($Script:RUN_TOKEN).sh"'))
# ⚠ per-run 名的**代价**: 不再互相覆盖 ⇒ 会在 /tmp **累积**(实测三站 0/4/0 个) ⇒ 必须自删。
$trapNeedle = 'trap ''rm -f "`$0"'' EXIT'
Assert-True "t1⑨: 两处中转脚本**自删**(trap EXIT, 覆盖早退路径)" (
    ([regex]::Matches($content, [regex]::Escape($trapNeedle))).Count -ge 2)
# ⚠ 2026-09-25 另一条实测缺陷(**非 T1 引入**): 备路 `$ts` 无去重 ⇒ 同滴答内两个 claude run 共用
#   `%TEMP%\agent-cli-claude-<ts>` scratch ⇒ 互相搬走 agent-output.txt(实测 cc-A/cc-B 同 ts, cc-B 失败)。
#   **后续 (O-63)**: 先补的 `Test-Path` 式判据被实测证明只是 check-then-act(两进程同时通过、`TS_DEDUP`
#   一次未打印) ⇒ 见下方 o63 段, 那层判据已被**原子抢占**取代。

# --- O-63 (2026-09-25): ts 必须**原子**取得（create-or-fail），两条通道共用同一判据 ---
# 先验证据(实测): 两 claude run 同 ts、`TS_DEDUP` 一次未打印、**该 ts 下只有一个 runDir**(而两跑各应有一个)、
#   一方 rc=7。⚠ 件数**不作为论据**: 备路 runDir 的**正常件数就是 5**(9 是主路 opencode 的件数) ——
#   我起初把撞车写成"5 件 vs 正常 9 件", 那是**跨通道**拿错了基线; 换成"runDir 个数"才不受件数影响。
# 钉四件事: ① create-or-fail 不带 -Force ② 两处调用点 ③ 旧 check-then-act 已消失 ④ 抢占物有 GC(有出口)
Assert-True "o63①: 用 `[IO.File]::Open(..., CreateNew, ...)` 做 create-or-fail(文档级原子)" (
    $content.Contains('[IO.File]::Open($cf, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)'))
# ⚠ 这条钉的是**实测教训**: 第一版用 `New-Item -ItemType Directory`（它也抛 IOException）,
#   但 12 进程 hammer 下**仍出现一对重复**(uniq=11) ⇒ 换成 CreateNew。别改回去。
#   (注: 不能用"是否含 -Force"当判据 —— `Remove-Item $cf -Force` 里那个 -Force 是**合法**的;
#    第一版断言就那么写, 结果 needle 被 PS 插值成噪声 ⇒ 恒红。)
Assert-True "o63①b: 抢占**不再**用 `New-Item` 建目录(实测它会漏)" (
    -not $content.Contains('New-Item -ItemType Directory -Path (Join-Path $claims $cand)'))
Assert-True "o63②: 主路 + 备路**都**改调 Get-UniqueRunStamp(跨通道同判据 ⇒ 不会互撞)" (
    ([regex]::Matches($content, 'Get-UniqueRunStamp -ProjOutRoot')).Count -ge 2)
Assert-True "o63③: 旧 check-then-act 去重已消失(`TS_DEDUP` 不再出现)" (
    -not $content.Contains('TS_DEDUP:'))
Assert-True "o63④: 抢占目录有**出口**(对应 runDir 已存在 或 超 7 天 ⇒ 删；防'登记无出口')" (
    $content.Contains("agent-cli-claims") -and $content.Contains('$d.CreationTime -lt $cut'))
Assert-True "o63⑤: 抢占物刻意**不在 agent-out 里**(证据根不放判据看不见的杂物)" (
    $content.Contains("Join-Path `$env:TEMP 'agent-cli-claims'"))

# --- O-62 / C3 + C1 (2026-09-25): 控制台侧**工作区租约**(覆盖 staging; 三处调用) ---
# 实测背景: 同站同 proj 并发两 claude run ⇒ 站上 `.attach` 剩两件、agent 见到不属于它的件。
Assert-True "o62①: 租约为 **rwlock**(排他=`FileShare.None` / 共享=`FileShare.Read`)" (
    $content.Contains('[IO.FileShare]::None') -and $content.Contains('[IO.FileShare]::Read') -and
    $content.Contains('$Script:LEASES +='))
Assert-True "o62②: 备路站上取租约在 **staging 之前**(`$useStation` 分支开头)" (
    $content.IndexOf('Enter-WorkspaceLease -Key "st-$st/$proj"') -lt $content.IndexOf('CLAUDE-STATION: sync 项目工作区'))
Assert-True "o62③: 备路站上取不到 ⇒ **显式 REJECT**(exit 3, 与主路 LOCK_HELD 同码)" (
    $content.Contains('REJECT claude-station-busy (exit 3)') -and $content.Contains('return 3'))
# C1: 主路也参与**同一把逻辑锁**(key 格式 `st-<站>/<proj>`) ⇒ **跨通道**闭环
Assert-True "o62④(C1): 主路取租约在 `TASK sync` 之前, 且 key 与备路**同格式**" (
    $content.IndexOf('Enter-WorkspaceLease -Key $leaseKey -Exclusive $leaseX') -lt $content.IndexOf('TASK sync source ->') -and
    $content.Contains('$leaseKey = $(if ($station) { "st-$station" } else { ''local'' }) + "/$proj"'))
Assert-True "o62⑤(C1): 主路模式按危险面(有附件 ∨ golden) 决定排他/共享" (
    $content.Contains('$leaseX = (($attach.Count -gt 0) -or $goldenActive)') -and
    $content.Contains('REJECT main-workspace-busy (exit 3)'))
# 危险面判据**单一来源**(防两份判据漂移 = 本仓头号失败形态)
# ⚠ 计数 = **2**(不是 1): 两个通道各算一次 —— 主路 `Invoke-Task` 一份、备路 claude 一份。
#   "单一来源"指的是**同一函数内不得有两份**(原先备路就有两份: 附件块内 + golden 段) ⇒ 出 3 即回归。
Assert-True "o62⑥: 危险面表达式**每通道仅一处**(全仓 2 处; 主路一份 + 备路一份)" (
    $content.Contains('$dangerFace = $leaseX') -and
    ([regex]::Matches($content, '\$leaseX = \(\(\$attach\.Count')).Count -eq 2)
Assert-True "o62⑦(本地): 本地带附件时取租约(key=`local/$proj`)且**早于** `projRoot\.attach` 复制" (
    $content.Contains('Enter-WorkspaceLease -Key "local/$proj"') -and
    $content.Contains('REJECT claude-local-busy (exit 3)') -and
    $content.IndexOf('Enter-WorkspaceLease -Key "local/$proj"') -lt $content.IndexOf('$attachLocal = Join-Path $projRoot'))
# ⚠ **实测回归**(2026-09-25, 被**我自己的**跨通道对照实验抓到): 第一版把备路两处租约都写死
#   `-Exclusive $true` ⇒ 良性跨通道配对(只读·无附件, 如 6 并发里的 oc+cc 同站对)也被串行化
#   ⇒ 当场 `REJECT claude-station-busy`。修: 两处都改成危险面 `$leaseX`。
#   ⚠ 漏掉它的根因: **只复跑了 claude×claude，没复跑 6 并发**(该对照是唯一能看见"良性配对"的夹具)。
Assert-True "o62⑧(回归): 备路两处租约都按危险面取模式(非硬编码排他)" (
    ([regex]::Matches($content, [regex]::Escape('Enter-WorkspaceLease -Key "st-$st/$proj" -Exclusive $leaseX'))).Count -eq 1 -and
    ([regex]::Matches($content, [regex]::Escape('Enter-WorkspaceLease -Key "local/$proj" -Exclusive $leaseX'))).Count -eq 1)
# ⚠ 回归的**根因**是判据位置: 危险面原在"有附件"块内算 ⇒ **无附件的站上 golden run** 读到 `$null`(=共享)
#   ⇒ 危险序① 漏挡。修: 上移到本函数开头(两处租约之前)**单点**算。这条钉住**位置不变式**。
Assert-True "o62⑨(根因): 危险面判据在 `if ($useStation)` **之前**(否则无附件站上 golden run 会漏挡)" (
    $content.IndexOf('$leaseX = (($attach.Count -gt 0) -or $goldenActive)') -gt 0 -and
    $content.IndexOf('$leaseX = (($attach.Count -gt 0) -or $goldenActive)') -lt $content.IndexOf('if ($useStation)'))

# --- O-90（2026-09-26）: **流程前置** —— 门禁未过 ⇒ 拒绝派发 ---
# 为什么必须在这里测: 派发路径改动的**唯一离线验证面**是本夹具（真派发要站）。
# 判据本体刻意拆成纯函数（Test-GateSummaryOk / Resolve-GateCommand）正是为了能在这里跑。

# ① 真表非空 + 值真的是命令（防"表空了 ⇒ 判据恒不命中"= 判据什么都没判）
Assert-True "o90①: GATE_TABLE 非空且 rpc-check 映射到真命令（实测 $(@($Script:GATE_TABLE.Keys) -join '|')）" (
    @($Script:GATE_TABLE.Keys).Count -ge 2 -and (Resolve-GateCommand 'rpc-check') -match 'rpc_check\.py')

# ② 未登记 / 空名 ⇒ **fail-closed 返回 $null**（不猜、不放过）
Assert-True "o90②: 未登记门禁名 ⇒ `$null（fail-closed，不猜）" (
    $null -eq (Resolve-GateCommand 'no-such-gate') -and $null -eq (Resolve-GateCommand ''))

# ③ 汇总行判据（正例）
$gOk = Test-GateSummaryOk "扫描 239 个 md`n结论: PASS · 绿灯 31 · 黄灯 2 · 红灯 0"
Assert-True "o90③: 有汇总行 ⇒ ok（line=$($gOk.line)）" ($gOk.ok -and $gOk.line -match '结论: PASS')

# ④ ★★ **exit 0 但无汇总行 ⇒ 必须不 ok** —— 这就是 O-89 的判据化，
#    也正是本机制与参考实现（Spec_Runner 只看 exit code）的**分野**。
$gNo = Test-GateSummaryOk "  ok   test_a`n  ok   test_b"
Assert-True "o90④: **无汇总行 ⇒ 不 ok**（exit 0 也可能一条断言都没跑）" (
    (-not $gNo.ok) -and $gNo.reason -match '无汇总行')

# ⑤ 空 / 纯空白输出 ⇒ 不 ok（防"空输出被当成通过"）
Assert-True "o90⑤: 空输出与纯空白 ⇒ 不 ok" (
    (-not (Test-GateSummaryOk '').ok) -and (-not (Test-GateSummaryOk "  `n `t ").ok))

# ⑥ ★ **先验红**：一个"只看 exit code"的桩会放过 ④ 那条 ⇒ 证明真判据不是恒真
$naiveGate = { param($text, $code) ($code -eq 0) }
Assert-True "o90⑥(先验红): 只看 exit code 的桩放过 ④ ⇒ 真判据不是恒真" (
    (& $naiveGate "  ok   test_a" 0) -and (-not (Test-GateSummaryOk "  ok   test_a").ok))

# ⑦ ★★ **白名单护栏（行为级）**：卡写 `require-gate:` 必须**真被解析出来**。
#    ⚠ `Get-FrontMatter` 是**白名单解析**（未知键静默丢弃）⇒ 漏登记会让这条纪律
#      "**看起来写了、其实没人读**"（= 假防线，O-81 同族）⇒ 故这里**真跑解析**，不是扫文本。
$rgCard = Join-Path $tmpCards 'o90-require-gate.md'
[System.IO.File]::WriteAllText($rgCard, "---`nproj: dogfood`ntask: t`nrequire-gate: rpc-check`n---`n`nbody`n", [System.Text.UTF8Encoding]::new($false))
$rgFm = Get-FrontMatter $rgCard
Assert-True "o90⑦: 卡的 require-gate **真被解析**（白名单已登记）" ([string]$rgFm['require-gate'] -eq 'rpc-check')
$rgCard2 = Join-Path $tmpCards 'o90-no-gate.md'
[System.IO.File]::WriteAllText($rgCard2, "---`nproj: dogfood`ntask: t`n---`n`nbody`n", [System.Text.UTF8Encoding]::new($false))
$rgFm2 = Get-FrontMatter $rgCard2
Assert-True "o90⑦b(反向): 未声明 ⇒ 空串 = **不要求**（存量卡行为不变，向后兼容）" ([string]$rgFm2['require-gate'] -eq '')

# ⑧ 接线：派发入口必须**真的调用**它，且失败**真的拒发**
Assert-True "o90⑧: Invoke-Task 接线（调 Invoke-GateCheck 且失败 return 3）" (
    $content -match 'Invoke-GateCheck -Name \$reqGate' -and $content -match 'return 3 \}\s+# 3 = GATE_BLOCK')
Assert-True "o90⑨: 批量侧逐项接线（fail-fast ⇒ 该行标 GATE_BLOCK，不整批崩）" (
    $content -match '\$rgB -and -not \(Invoke-GateCheck' -and $content -match "\`$err = 'GATE_BLOCK'")

# ═══════════════════════════════════════════════════════════════════════════════
# O-92（2026-09-26）：**双盲重推导** —— 判据在三个纯函数里，这里**真跑**它们（不是扫文本）。
# 为什么：主评审模板带 `{{PRODUCT}}` ⇒ "原推理里的跳步会被它再走一遍"（锚定效应）
#   ⇒ 形态 III（**把两件事说成一件**）**结构性拦不住**。盲判 = 只给「源 + 命题」，让 judge 独立重推。
# ⚠ 本组最值钱的是 ③④（**不得泄漏原链 / 原产物**）：盲判若把 claimed chain 递过去，等于**没盲**。
# ═══════════════════════════════════════════════════════════════════════════════
function O92-Doc([string]$json) { "产物正文 SENTINEL_PRODUCT_PROSE`n`n" + '```assertions' + "`n" + $json + "`n" + '```' + "`n" }

# ⓪ `Read-ReviewResource` 依赖 `$Script:REVIEW_DIR`（`agent-cli.ps1` 里它 = `Join-Path $PSScriptRoot 'review'`）。
# ★★ 实测机制（本批踩到，记下来防下次再撞）：**`$PSScriptRoot` 在 `Invoke-Expression` 的子作用域里取不到**
#   ⇒ 直接提取那条赋值会抛 `Cannot bind argument to parameter 'Path' because it is an empty string`，
#   **且报错指向 `Invoke-Expression` 那一行**（不指向赋值本身）⇒ 极易误判成"AST 没找到"。
#   实测对照：同一句 `Join-Path $PSScriptRoot 'review'` **直接求值正常**、包进 `Invoke-Expression` 即抛错。
# ⇒ 这里用**夹具自己的位置**（与 agent-cli.ps1 同目录 ⇒ 指向同一个真资源目录），并**断言该目录真的可用**。
$Script:REVIEW_DIR = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'review'
Assert-True "o92⓪: 评审资源目录可得（盲判模板真存在）——否则后面的断言会以误导形式失败" (
    (Test-Path (Join-Path $Script:REVIEW_DIR 'judge-prompt-blind.tmpl')))
$o92Good = O92-Doc '[ {"id":"B1","conclusion":"站点数为 3","op":"counting","chain":["列出三站","数一遍得 3"],"sources":["inventory/cluster.yaml"]}, {"id":"B2","conclusion":"门禁与实现同一份代码","op":"equivalence","chain":["读门禁","读实现","比对通过"],"sources":["ops/rpc_check.py"]} ]'
$o92Ab = Get-AssertionBlock $o92Good

# ① 正例：真解析（2 条命题）—— ⚠ 名字里带 `reason`，失败时**当场看到原因**（不必再复现）
Assert-True "o92①: Get-AssertionBlock 正例（真解析出 2 条命题）[ok=$($o92Ab.ok) reason=$($o92Ab.reason)]" (
    $o92Ab['ok'] -and @($o92Ab['assertions']).Count -eq 2)

# ①b ★★ 回归护栏：**单条**也必须 ok。
#    ⚠ 本批真踩过：PS 5.1 的 `ConvertFrom-Json` 把顶层数组当**一个对象**发出 ⇒ 写成 `@($j | ConvertFrom-Json)`
#      会得到 **1 个元素（=整个数组）**，`$a.id` 走成员枚举返回 "B1 B2"、`$a.op` 返回 "counting equivalence"
#      ⇒ **1 条能过、2 条必红**（一个"看起来在工作"的解析器）。这条与 ① 成对，专门钉住那个不对称。
$o92One = Get-AssertionBlock (O92-Doc '[ {"id":"B1","conclusion":"只有一条","op":"counting","chain":["a"]} ]')
Assert-True "o92①b: **单条**断言也必须 ok（防「1 条过、2 条红」的不对称）[ok=$($o92One.ok) reason=$($o92One.reason)]" (
    $o92One['ok'] -and @($o92One['assertions']).Count -eq 1)

# ② 反例族：**每一类都必须不可用**（fail-closed —— 块不在 / 空 / op 越界 / 缺 chain）
Assert-True 'o92②: 无 ```assertions 块 ⇒ 不可用' (-not (Get-AssertionBlock "正文里没有那个块").ok)
Assert-True "o92②b: 空数组 ⇒ 不可用（防'块在但没内容'被当通过）" (-not (Get-AssertionBlock (O92-Doc '[]')).ok)
$o92OpBad = Get-AssertionBlock (O92-Doc '[ {"id":"B1","conclusion":"x","op":"我觉得","chain":["a"]} ]')
Assert-True "o92②c: op 不在**封闭枚举** ⇒ 不可用（否则枚举形同虚设）" (
    (-not $o92OpBad.ok) -and $o92OpBad.reason -match '封闭枚举')
$o92ChBad = Get-AssertionBlock (O92-Doc '[ {"id":"B1","conclusion":"x","op":"counting"} ]')
Assert-True "o92②d: 缺 chain ⇒ 不可用（没有链就没法做步数对照）" (
    (-not $o92ChBad.ok) -and $o92ChBad.reason -match 'chain')

# ③ ★★ 泄漏护栏：盲判提示词含**命题**，但**不含原链任一步**
$o92Fm = @{ task = 't'; body = '源材料正文' }
$o92Prompt = Build-BlindPrompt -fm $o92Fm -assertions $o92Ab['assertions'] -runId 'r-o92'
Assert-True "o92③: 盲判提示词含**命题**但**不含**原链任一步（否则=没盲）" (
    $o92Prompt.Contains('站点数为 3') -and
    -not $o92Prompt.Contains('列出三站') -and -not $o92Prompt.Contains('数一遍得 3') -and
    -not $o92Prompt.Contains('比对通过'))

# ④ ★ 盲判提示词**不含产物正文**（哨兵）且**不含 `{{PRODUCT}}` 占位符**
Assert-True "o92④: 不含产物正文（哨兵）且不含 `{{PRODUCT}}`（真读真模板，非扫文本）" (
    -not $o92Prompt.Contains('SENTINEL_PRODUCT_PROSE') -and -not $o92Prompt.Contains('{{PRODUCT}}'))
Assert-True "o92④b: 其余占位符**都已被替换**（防'新模板少填一个变量'静默漏）" (
    -not ($o92Prompt -match '\{\{[A-Z_]+\}\}'))

# ⑤ Compare-AssertionChains 五态（★ 结论一致∧步数相同 = MATCH）
#   ⚠ 观测值打进退化名 ⇒ 失败时**当场看到实际状态**（与 ① 同一手法）。
$o92C0 = @($o92Ab['assertions'])[0]
$o92Same = @(Compare-AssertionChains -claimed @($o92C0) -blind @(@{ id = 'B1'; verdict = 'TRUE'; chain = @('a', 'b'); key_reason = 'k' }))
Assert-True "o92⑤: 结论一致 ∧ 步数相同 ⇒ **MATCH** [n=$($o92Same.Count) state0=$($o92Same[0].state)]" (
    $o92Same.Count -eq 1 -and $o92Same[0].state -eq 'MATCH')
$o92Gap = @(Compare-AssertionChains -claimed @($o92C0) -blind @(@{ id = 'B1'; verdict = 'TRUE'; chain = @('a'); key_reason = 'k' }))
Assert-True "o92⑤b: 结论一致 ∧ 步数不同 ⇒ **STEP_GAP_OPEN**（机器**不**闭合）[state0=$($o92Gap[0].state)]" (
    $o92Gap[0].state -eq 'STEP_GAP_OPEN')
$o92Fal = @(Compare-AssertionChains -claimed @($o92C0) -blind @(@{ id = 'B1'; verdict = 'FALSE'; chain = @('a'); key_reason = '反证' }))
Assert-True "o92⑤c: 盲判 FALSE ⇒ **CONFLICT**（必须仲裁）[state0=$($o92Fal[0].state)]" (
    $o92Fal[0].state -eq 'CONFLICT')
$o92NoP = @(Compare-AssertionChains -claimed @($o92C0) -blind @(@{ id = 'B9'; verdict = 'TRUE'; chain = @('a') }))
Assert-True "o92⑤d: 盲判没返回该条 ⇒ **NO_PROBE**（**不算通过**）[state0=$($o92NoP[0].state)]" (
    $o92NoP[0].state -eq 'NO_PROBE')
$o92Unc = @(Compare-AssertionChains -claimed @($o92C0) -blind @(@{ id = 'B1'; verdict = 'UNCERTAIN'; chain = @(); key_reason = '依据不足' }))
Assert-True "o92⑤e: 盲判 UNCERTAIN ⇒ **UNCERTAIN**（诚实优先，不算通过）[state0=$($o92Unc[0].state)]" (
    $o92Unc[0].state -eq 'UNCERTAIN')

# ⑥ ★★ **机器不产出 CLOSED**（写成正向断言，防日后有人"顺手补上"）
$o92All = @()
foreach ($bl in @(@{ id = 'B1'; verdict = 'TRUE'; chain = @('a', 'b') }, @{ id = 'B1'; verdict = 'TRUE'; chain = @('a') },
                   @{ id = 'B1'; verdict = 'FALSE'; chain = @('a') }, @{ id = 'B9'; verdict = 'TRUE'; chain = @('a') },
                   @{ id = 'B1'; verdict = 'UNCERTAIN'; chain = @() })) {
    $o92All += @(Compare-AssertionChains -claimed @($o92C0) -blind @($bl))
}
Assert-True "o92⑥: 状态集内**永不出现** STEP_GAP_CLOSED（差额步无法机器闭合）" (
    -not (@($o92All | ForEach-Object { $_.state }) -contains 'STEP_GAP_CLOSED'))
Assert-True "o92⑥b: **源码里也**没把它写成产物（防注释与实现不符）" (
    -not $codeOnlyFull.Contains('STEP_GAP_CLOSED'))

# ⑦ **不静默**：三条"没跑成"的路径都必须**显式落状态**（O-89 同族：静默 = 假绿）
Assert-True "o92⑦: SKIPPED / REJECT / UNPARSEABLE 三条路径都**显式落状态**" (
    $content -match "status = 'SKIPPED'" -and $content -match "status = 'REJECT'" -and
    $content -match "status = 'UNPARSEABLE'")

# ⑧ 白名单（行为级）：卡写 `review-blind: true` **真被解析**；未声明 ⇒ false（向后兼容）
$rbCard = Join-Path $tmpCards 'o92-review-blind.md'
[System.IO.File]::WriteAllText($rbCard, "---`nproj: dogfood`ntask: t`nreview-blind: true`n---`n`nbody`n", [System.Text.UTF8Encoding]::new($false))
Assert-True "o92⑧: 卡的 review-blind **真被解析**（白名单已登记）" (
    (Get-FrontMatter $rbCard)['review-blind'] -eq 'true')
$rbCard2 = Join-Path $tmpCards 'o92-no-blind.md'
[System.IO.File]::WriteAllText($rbCard2, "---`nproj: dogfood`ntask: t`n---`n`nbody`n", [System.Text.UTF8Encoding]::new($false))
Assert-True "o92⑧b(反向): 未声明 ⇒ 'false' = **不跑盲判**（存量卡行为不变）" (
    (Get-FrontMatter $rbCard2)['review-blind'] -eq 'false')

# ⑨ 接线：`Invoke-Review` 真的调用纯函数、真的由卡面门控、真的把结果写进 review
Assert-True "o92⑨: 接线（取命题 + 对照 + 写 `blind` 段）" (
    $content -match 'Get-AssertionBlock \$productText' -and
    $content -match 'Compare-AssertionChains -claimed \$ab\[' -and
    $content -match "\`$review\['blind'\] = \`$blindSection")
Assert-True "o92⑨b: **默认关**（门控用卡面值，不是「一上来就跑两次」）" (
    $content -match "\[string\]\`$fm\['review-blind'\] -eq 'true'")
Assert-True "o92⑨c: 盲判提示词**与主判同规矩**出网（过 Resolve-ReviewPrompt，不绕门面）" (
    $content -match 'Resolve-ReviewPrompt -prompt \$blindPrompt')
Assert-True "o92⑨d: `blind` 段**仅在跑过时**才加（关掉开关时 review.json schema 不变）" (
    $content -match "if \(\`$blindSection\) \{ \`$review\['blind'\] = \`$blindSection \}")

# ⑩ D7-P2-1（2026-09-26）：**机械门先行 —— L1 全绿才允许进 L2**
# 为什么要有这组：此前 `Invoke-Review` 只看产物、不读 run 记录 ⇒ "accept 红/没跑"的 run 也能被打出
#   语义结论并**与机械面并列呈现**。判定是本组上方提取的**纯函数** `Resolve-L1Gate`。
$l1g = Resolve-L1Gate -Record (@{ status = 'completed'; exit_code = 0; accept = @{ passed = $true } })
Assert-True "l1-1 全绿（卡无金标）⇒ ok + green" ($l1g['ok'] -and $l1g['verdict'] -eq 'green')
$l1g2 = Resolve-L1Gate -Record (@{ status = 'completed'; exit_code = 0; accept = @{ passed = $true };
                                   accept_golden = @{ passed = $true } })
Assert-True "l1-2 金标启用且过 ⇒ green" ($l1g2['ok'] -and $l1g2['verdict'] -eq 'green')
$l1gf = Resolve-L1Gate -Record (@{ status = 'completed'; exit_code = 0; accept = @{ passed = $true };
                                   accept_golden = @{ passed = $false } })
Assert-True "l1-3 金标红 ⇒ 拒（red，reason 点名 golden）" (
    (-not $l1gf['ok']) -and $l1gf['verdict'] -eq 'red' -and $l1gf['reason'] -match 'golden=FAIL')
$l1af = Resolve-L1Gate -Record (@{ status = 'completed'; exit_code = 0; accept = @{ passed = $false } })
Assert-True "l1-4 accept 红 ⇒ 拒（reason 点名 accept）" (
    (-not $l1af['ok']) -and $l1af['reason'] -match 'accept=FAIL')
$l1st = Resolve-L1Gate -Record (@{ status = 'failed'; exit_code = 1; accept = @{ passed = $true } })
Assert-True "l1-5 status != completed ⇒ 拒（reason 带 status 值）" (
    (-not $l1st['ok']) -and $l1st['reason'] -match 'status=failed')
Assert-True "l1-6 ★**金标未启用（键缺）不是红**（防假红：把'没这道门'读成'这道门红了'）" (
    (Resolve-L1Gate -Record (@{ status = 'completed'; exit_code = 0; accept = @{ passed = $true } }))['verdict'] -eq 'green')
$l1nr = Resolve-L1Gate -Record $null
Assert-True "l1-7 记录缺 ⇒ unknown + 拒（读不到 != 已通过）" (
    (-not $l1nr['ok']) -and $l1nr['verdict'] -eq 'unknown' -and $l1nr['reason'] -eq 'NO_RECORD')
Assert-True "l1-8 status 空 ⇒ unknown" (
    (Resolve-L1Gate -Record (@{ accept = @{ passed = $true } }))['verdict'] -eq 'unknown')
Assert-True "l1-9 accept 键缺 ⇒ unknown（不可当'不适用=通过'）" (
    (Resolve-L1Gate -Record (@{ status = 'completed' }))['verdict'] -eq 'unknown')
$l1al = Resolve-L1Gate -Record (@{ status = 'failed'; exit_code = 1; accept = @{ passed = $false } }) -AllowRed
Assert-True "l1-10 显式 AllowRed ⇒ 放行但 **verdict 仍 red**（降级 != 隐藏）" (
    $l1al['ok'] -and $l1al['verdict'] -eq 'red')
Assert-True "l1-11 放行时 facts 仍如实带 status/exit_code（结论永远带标签）" (
    $l1al['facts']['status'] -eq 'failed' -and $l1al['facts']['exit_code'] -eq 1)
# ── 接线（防"写了但没跑"）──
Assert-True "l1-12 接线：L2 里真过了 L1 门（拒 ⇒ return 5）" (
    $content -match 'Resolve-L1Gate -Record \$l1Record -AllowRed:\$allowL1Red' -and
    $content -match 'return 5')
Assert-True "l1-13 接线：L1 门在**读产物之前**（红就不把产物送出去判）" (
    $content.IndexOf('Resolve-L1Gate -Record $l1Record') -lt
    $content.IndexOf('$productText = [System.IO.File]::ReadAllText($product'))
Assert-True "l1-14 L1 事实写进 review.json（**两处**写点都带 ⇒ 判官失败也留档）" (
    ([regex]::Matches($content, "\`$review\['l1'\] = \`$l1Section")).Count -ge 2)
Assert-True "l1-15 **L2 无权改写可机判**：review 自带 run 记录摘要（事后可验）" (
    $content -match 'record_sha256 = "sha256:\$l1RecSha"')
$fnRev = @($fns) | Where-Object { $_.Name -eq 'Invoke-Review' } | Select-Object -First 1
Assert-True "l1-16 ★**结构护栏**：`Invoke-Review` 函数体内**没有**对 `.agent-run.json` 的写" (
    $null -ne $fnRev -and -not ($fnRev.Extent.Text -match 'Set-Content[^\r\n]*\.agent-run\.json'))
Assert-True "l1-17 卡面/命令行有**显式放行通道**（不是偷偷放行）" (
    $content -match '\[switch\]\$allowL1Red' -and $content -match '--allow-l1-red')

# ⑪ D7-P2-2（2026-09-26）：**结论契约** —— `Test-FindingShape` / `Test-ConclusionContract` / `Merge-JudgeFindings`
# ★ 每条判据都配一个**能把它打红的反例**（防"恒真判据"= D7-P2-3 的最小可用形态）。
$fOK = @{ id = 'F1'; statement = 'x'; hit = $true; priority = 3; confidence = 0.8;
          path = 'ops/a.py'; line_range = 'L10-L20' }
Assert-True "cc-1 合法 finding ⇒ ok" ((Test-FindingShape -Finding $fOK)['ok'])
Assert-True "cc-2 单行 `L7` 合法" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $false; priority = 0; confidence = 0.0;
                                    path = 'a'; line_range = 'L7' }))['ok'])
Assert-True "cc-3 `L7-`（开放区间）合法" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $false; priority = 1; confidence = 1.0;
                                    path = 'a'; line_range = 'L7-' }))['ok'])
Assert-True "cc-4 缺 path ⇒ NO_PATH" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $true; priority = 1; confidence = 0.5;
                                    path = ''; line_range = 'L1' }))['reasons'] -contains 'NO_PATH')
Assert-True "cc-5 `line_range` 形态错（120-134）⇒ BAD_LINE_RANGE" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $true; priority = 1; confidence = 0.5;
                                    path = 'a'; line_range = '120-134' }))['reasons'] -match 'BAD_LINE_RANGE')
Assert-True "cc-6 priority 小数 ⇒ PRIORITY_NOT_INT（浮点 priority 会让排序'看起来有区别'）" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $true; priority = 3.5; confidence = 0.5;
                                    path = 'a'; line_range = 'L1' }))['reasons'] -contains 'PRIORITY_NOT_INT')
Assert-True "cc-7 priority 负 ⇒ PRIORITY_NEGATIVE" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $true; priority = -1; confidence = 0.5;
                                    path = 'a'; line_range = 'L1' }))['reasons'] -match 'PRIORITY_NEGATIVE')
Assert-True "cc-8 confidence 越界 1.5 ⇒ OUT_OF_RANGE" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $true; priority = 1; confidence = 1.5;
                                    path = 'a'; line_range = 'L1' }))['reasons'] -match 'CONFIDENCE_OUT_OF_RANGE')
Assert-True "cc-9 confidence 不是数（'high'）⇒ NOT_NUMBER" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $true; priority = 1; confidence = 'high';
                                    path = 'a'; line_range = 'L1' }))['reasons'] -contains 'CONFIDENCE_NOT_NUMBER')
Assert-True "cc-10 hit 不是布尔（'yes'）⇒ HIT_NOT_BOOL" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = 'yes'; priority = 1; confidence = 0.5;
                                    path = 'a'; line_range = 'L1' }))['reasons'] -contains 'HIT_NOT_BOOL')
Assert-True "cc-11 ★**判官自报 agreement ⇒ 拒**（自证；分类只能由综合器算）" (
    (Test-FindingShape -Finding (@{ statement = 's'; hit = $true; priority = 1; confidence = 0.5;
                                    path = 'a'; line_range = 'L1'; agreement = 'consensus' }))['reasons'] -contains 'AGREEMENT_SELF_REPORTED')
Assert-True "cc-12 statement 空 ⇒ NO_STATEMENT" (
    (Test-FindingShape -Finding (@{ statement = ' '; hit = $true; priority = 1; confidence = 0.5;
                                    path = 'a'; line_range = 'L1' }))['reasons'] -contains 'NO_STATEMENT')
$ccGood = Test-ConclusionContract -Verdict 'revise' -Findings @($fOK)
Assert-True "cc-13 整体：合法 verdict + 合法 findings ⇒ ok" ($ccGood['ok'] -and $ccGood['count'] -eq 1)
Assert-True "cc-14 自造 verdict（looks-good）⇒ BAD_VERDICT" (
    (Test-ConclusionContract -Verdict 'looks-good' -Findings @())['reasons'] -match 'BAD_VERDICT')
Assert-True "cc-15 findings 空 ⇒ **合法**（但 count=0 被显式报出，不是'没问题'）" (
    (Test-ConclusionContract -Verdict 'accept' -Findings @())['ok'] -and
    (Test-ConclusionContract -Verdict 'accept' -Findings @())['count'] -eq 0)
Assert-True "cc-16 一条坏 ⇒ 整体 reason **点名序位**" (
    (Test-ConclusionContract -Verdict 'accept' -Findings @($fOK, @{ statement = ''; hit = $true;
        priority = 1; confidence = 0.5; path = 'a'; line_range = 'L1' }))['reasons'] -match '#1:')
# ── 综合（N 判官 ⇒ 三分类）──
$jA = @{ findings = @(@{ statement = 'a'; hit = $true; priority = 1; confidence = 0.5; path = 'p'; line_range = 'L1' }) }
$jB = @{ findings = @(@{ statement = 'b'; hit = $true; priority = 2; confidence = 0.6; path = 'p'; line_range = 'L1' }) }
$jC = @{ findings = @(@{ statement = 'c'; hit = $false; priority = 3; confidence = 0.7; path = 'p'; line_range = 'L1' }) }
$m1 = Merge-JudgeFindings -Verdicts @($jA)
Assert-True "cc-17 ★单判官 ⇒ **只可能 unique** 且显式报 judges=1" (
    $m1['judges'] -eq 1 -and $m1['findings'].Count -eq 1 -and $m1['findings'][0]['agreement'] -eq 'unique')
$m2 = Merge-JudgeFindings -Verdicts @($jA, $jB)
Assert-True "cc-18 两判官 · 同锚点 · 同 hit ⇒ consensus（措辞不同不影响对齐）" (
    $m2['findings'][0]['agreement'] -eq 'consensus' -and $m2['findings'][0]['judges'] -eq 2)
$m3 = Merge-JudgeFindings -Verdicts @($jA, $jC)
Assert-True "cc-19 两判官 · 同锚点 · hit 相反 ⇒ disagreement" (
    $m3['findings'][0]['agreement'] -eq 'disagreement')
$jD = @{ findings = @(@{ statement = 'd'; hit = $true; priority = 1; confidence = 0.5; path = 'q'; line_range = 'L9' }) }
$m4 = Merge-JudgeFindings -Verdicts @($jA, $jD)
Assert-True "cc-20 两判官 · 不同锚点 ⇒ 两条各自 unique" (
    @($m4['findings'] | Where-Object { $_['agreement'] -eq 'unique' }).Count -eq 2)
$m5 = Merge-JudgeFindings -Verdicts @(@{ findings = @() }, @{ findings = @() })
Assert-True "cc-21 ★**空集不产共识**：opinions=0 且 findings 空（0/0 不许读成'没问题'）" (
    $m5['opinions'] -eq 0 -and @($m5['findings']).Count -eq 0)
Assert-True "cc-22 判官数为 0（null 输入）⇒ judges=0（规模显式）" (
    (Merge-JudgeFindings -Verdicts @($null))['judges'] -eq 0)
Assert-True "cc-23 综合结果**带规模**（judges 与 opinions 都在）" (
    ($m2.Contains('judges')) -and ($m2.Contains('opinions')))
# ── D7-CC **#7**（2026-10-04 落）：**锚点归一化** —— `Get-AnchorKey` 是归一化的**唯一定义点** ──
# ★★ 先验红·**同源对照**：先证"旧键（裸 `.Trim()`）在两个变体写法上**确实不同**"（⇒ 本组断言**有对象**、
#    不是恒真），再证 `Get-AnchorKey` 把它们归一成**同一个键**。
Assert-True "ak-1 ★对照：变体写法在【裸 Trim 口径】下**确实是两个不同键**（否则本组无对象）" (
    (('./Docs/A.MD').Trim() + '|L3') -ne (('docs\a.md').Trim() + '|L3'))
Assert-True "ak-2 归一化：`./Docs/A.MD` 与 `docs\a.md`（同位置）⇒ **同一个键**" (
    (Get-AnchorKey -Path './Docs/A.MD' -LineRange 'L3') -eq
    (Get-AnchorKey -Path 'docs\a.md' -LineRange 'L3'))
Assert-True "ak-3 归一化：`L6-L6` 与 `L6`（**同行集** = 同位置）⇒ 同一个键" (
    (Get-AnchorKey -Path 'p' -LineRange 'L6-L6') -eq (Get-AnchorKey -Path 'p' -LineRange 'L6'))
Assert-True "ak-4 ★**防过度归一化**：**不同位置**（L1 vs L2）仍**不**合并" (
    (Get-AnchorKey -Path 'p' -LineRange 'L1') -ne (Get-AnchorKey -Path 'p' -LineRange 'L2'))
$jV = @{ findings = @(@{ statement = 'v'; hit = $true; priority = 1; confidence = 0.5;
    path = './P/'; line_range = 'L1-L1' }) }   # 归一化后 = `p|L1`，与 $jA **同位置、同 hit**
$m7 = Merge-JudgeFindings -Verdicts @($jA, $jV)
Assert-True "ak-5 ★端到端：两判官写**变体写法**（同位置同 hit）⇒ **1 锚点 · consensus · judges=2**" (
    @($m7['findings']).Count -eq 1 -and $m7['findings'][0]['agreement'] -eq 'consensus' -and
    $m7['findings'][0]['judges'] -eq 2)
Assert-True "ak-6 接线：`Merge-JudgeFindings` 的键**走** `Get-AnchorKey`（防'写了但没跑'）" (
    $content -match '\$key = Get-AnchorKey -Path \$f\.path -LineRange \$f\.line_range')
# ── D7-CC **#6**（2026-10-04 部分处置）：**`anchors` 报数**（不含语义断言、不设阈值）──
# 目的：把"两判官落在**不同锚点**"从'看不见'变成'可数' ⇒ 读者看得出【共识结构性不可能】，
#   而不是把它误读成"两个孤例"。★ 先验红·同源对照：同一组输入只差"锚点是否相同"。
Assert-True "ak-7 ★#6 报数：同锚点 ⇒ anchors=1（与 judges=2/opinions=2 并读 ⇒ 共识**有可能**）" (
    $m2['anchors'] -eq 1 -and $m2['judges'] -eq 2 -and $m2['opinions'] -eq 2)
Assert-True "ak-8 ★#6 报数：**异锚点** ⇒ anchors=2（两判官各 1 条 ⇒ 共识**结构性不可能**，区别于'两个孤例'）" (
    $m4['anchors'] -eq 2 -and $m4['judges'] -eq 2 -and $m4['opinions'] -eq 2)
Assert-True "ak-9 ★#6 报数：空输入 ⇒ anchors=0（**不假装**有锚点；同 cc-21 的 0/0 纪律）" (
    $m5['anchors'] -eq 0)
# ── 接线（防"写了但没跑"）──
Assert-True "cc-24 接线：review.json 写契约段（**两处**写点都带）" (
    ([regex]::Matches($content, "\`$review\['contract'\] = \`$ccSection")).Count -ge 2)
Assert-True "cc-25 接线：契约段由**校验器 + 综合器**共同产出" (
    $content -match 'Test-ConclusionContract -Verdict \(\[string\]\$judgeObj\.verdict\)' -and
    # D7-P3-2（2026-12-13）：喂给综合器的 verdict 集合已从单元素改为 `$mergedVerdicts`
    #   （N=1 时它就是 @($judgeObj)；N>1 时是成功判官的数组）—— 断言随实现同步升级。
    $content -match 'merged = \(Merge-JudgeFindings -Verdicts \$mergedVerdicts\)')
# ⚠ 必须用 UTF-8 **显式**读模板：PS 5.1 的 `Get-Content` 默认按系统 ANSI(GBK) 解码 ⇒ 中文会乱码
#   ⇒ 对中文关键字做正则会**假红**（本夹具顶部记过同族坑）。
$ccTmpl = [System.IO.File]::ReadAllText((Join-Path (Split-Path $cli) 'review\judge-prompt.tmpl'),
                                        [System.Text.UTF8Encoding]::new($false))
Assert-True "cc-26 提示词模板**明确禁止**判官自报分类" ($ccTmpl -match '禁止输出 `agreement`')
Assert-True "cc-27 提示词模板要求 `path`/`line_range` 必填" (
    $ccTmpl -match 'line_range' -and $ccTmpl -match '必填')
# ⑪b D7-CC **#8 + #3**（2026-09-30 裁 / O-123）：判官**取哪件产物** + **注入产物相对名**（`path` 相对根 = runDir）
# ★ `Resolve-ReviewProduct` 的 `-Exists` **可注入** ⇒ 下列断言**离线真跑**（不碰文件系统、不发请求）。
# ⚠ 注入的存在性判据按**叶名**判（`Join-Path` 在 Windows 上产出 `\run\x` 而不是 `/run/x` —— 第一版按全路径比，实测 5 红）。
$present = @('dec-cc.md')
$ex = { param($p) $present -contains (Split-Path $p -Leaf) }
$exAgent = { param($p) (Split-Path $p -Leaf) -eq 'agent-output.txt' }
$exAcc = { param($p) (Split-Path $p -Leaf) -eq 'accept-output.txt' }
$exNone = { param($p) $false }
$fmSub = @{ 'evidence-manifest' = @{ subjects = @(@{ name = 'dec-cc'; path = 'dec-cc.md'; state = 'out/dec-cc.md' }) } }
$r1 = Resolve-ReviewProduct -runDir '/run' -fm $fmSub -Exists $ex
Assert-True "cc-28 ★#8 卡声明产物**在 runDir** ⇒ 取它（source=evidence-manifest.subjects）" (
    $r1['ok'] -and $r1['name'] -eq 'dec-cc.md' -and $r1['source'] -eq 'evidence-manifest.subjects')
$r2 = Resolve-ReviewProduct -runDir '/run' -fm $fmSub -Exists $exAgent
Assert-True "cc-29 ★#8 声明产物**不在 runDir** ⇒ 回退 agent-output.txt（source=fallback）" (
    $r2['ok'] -and $r2['name'] -eq 'agent-output.txt' -and $r2['source'] -eq 'fallback')
$r3 = Resolve-ReviewProduct -runDir '/run' -fm $fmSub -Exists $exAcc
Assert-True "cc-30 #8 两级回退：agent-output 也没有 ⇒ accept-output.txt" (
    $r3['ok'] -and $r3['name'] -eq 'accept-output.txt')
$r4 = Resolve-ReviewProduct -runDir '/run' -fm $fmSub -Exists $exNone
Assert-True "cc-31 ★#8 三者都无 ⇒ ok=false 且 tried 逐项列出（不静默）" (
    (-not $r4['ok']) -and (@($r4['tried']) -contains 'dec-cc.md') -and
    (@($r4['tried']) -contains 'agent-output.txt') -and (@($r4['tried']) -contains 'accept-output.txt'))
$fmEvil = @{ 'evidence-manifest' = @{ subjects = @(@{ path = '../../etc/passwd' }, @{ path = 'C:\win\evil.md' }) } }
$r5 = Resolve-ReviewProduct -runDir '/run' -fm $fmEvil -Exists $exAgent
Assert-True "cc-32 ★#8 安全边界：绝对路径 / 含 .. 的声明**驳回并登记**，不 Join 出仓" (
    $r5['ok'] -and $r5['source'] -eq 'fallback' -and
    @($r5['tried'] | Where-Object { $_ -match '驳回' }).Count -eq 2)
$r6 = Resolve-ReviewProduct -runDir '/run' -fm @{} -Exists $exAgent
Assert-True "cc-33 #8 无 evidence-manifest ⇒ 直接走回退（不报错）" (
    $r6['ok'] -and $r6['source'] -eq 'fallback' -and $r6['name'] -eq 'agent-output.txt')
Assert-True "cc-34 接线：Invoke-Review 用 Resolve-ReviewProduct（不再硬编码产物名）" (
    $content.Contains('Resolve-ReviewProduct -runDir $runDir -fm $fm') -and
    (-not $content.Contains("`$product = Join-Path `$runDir 'agent-output.txt'")))
# ── #3 注入面：真跑 `Build-JudgePrompt`（读**真模板**）──
$p1 = Build-JudgePrompt -fm @{ task = 'T'; body = 'B'; accept = @('test -f out/dec-cc.md') } `
                        -product 'PRODUCT_TEXT' -runId 'RUNX' -cardPath 'x.md' -productName 'dec-cc.md'
Assert-True "cc-35 ★#3 注入：提示词带**产物相对名**，且**无未替换占位**（{{…}} 一个不剩）" (
    $p1 -match 'dec-cc\.md' -and (-not ($p1 -match '\{\{')))
Assert-True "cc-36 ★#3 注入面写明相对根 = runDir（判官无从自推 ⇒ 只能由外壳喂）" (
    $p1 -match '相对根 = `runDir`')
Assert-True "cc-37 #3 既有占位仍全部替换（PRODUCT / RUN_ID 逐字在）" (
    $p1 -match 'PRODUCT_TEXT' -and $p1 -match 'RUNX')
Assert-True "cc-38 模板已写明 `path` 相对根 = runDir（#3 的注入面）" (
    $ccTmpl -match '相对根 = `runDir`' -and $ccTmpl -match 'PRODUCT_NAME')

# ⑫ D7-P3-1（2026-09-26）：**不得自审**（权限模型四要素之一）
# 为什么要有：站上**只做粗判（归一后同名 ⇒ 自审）**；族级细判在本仓（`agent_pair_audit.py`）
#   —— 因为**族表不在站上** ⇒ 站上**不假装能判族**。本组守的就是"粗判"这一层。
$g1 = Resolve-SelfReviewGuard -ProducerModel 'local/m27-q4ks' -JudgeId 'local/m27-q4ks' -JudgeAlias 'm27'
Assert-True "sr-1 同名 ⇒ self 且**拒**" ((-not $g1['ok']) -and $g1['verdict'] -eq 'self')
$g2 = Resolve-SelfReviewGuard -ProducerModel 'local/m27-q4ks' -JudgeId 'cluster-litellm/m27-q4ks' -JudgeAlias 'x'
Assert-True "sr-2 ★**跨传输前缀同名** ⇒ self（归一穿透前缀）" ($g2['verdict'] -eq 'self')
$g3 = Resolve-SelfReviewGuard -ProducerModel 'local/gpt-oss-20b' -JudgeId 'openrouter/nvidia/gpt-oss-20b:free' -JudgeAlias 'x'
Assert-True "sr-3 ★**尾参差异**（`:free`）仍判 self" ($g3['verdict'] -eq 'self')
$g4 = Resolve-SelfReviewGuard -ProducerModel 'Station:A/ThinkingMachines/Inkling:Free' -JudgeId 'thinkingmachines/inkling' -JudgeAlias 'x'
Assert-True "sr-4 大小写与前缀差异 ⇒ self" ($g4['verdict'] -eq 'self')
$g5 = Resolve-SelfReviewGuard -ProducerModel 'local/gpt-oss-20b' -JudgeId 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free' -JudgeAlias 'ultra'
Assert-True "sr-5 不同名 ⇒ ok（放行进 L2）" ($g5['ok'] -and $g5['verdict'] -eq 'ok')
$g6 = Resolve-SelfReviewGuard -ProducerModel '' -JudgeId 'local/m27-q4ks' -JudgeAlias 'm27'
Assert-True "sr-6 ★producer 的 model **读不出 ⇒ 拒**（fail-closed：读不到 ≠ 不同）" (
    (-not $g6['ok']) -and $g6['verdict'] -eq 'unknown')
$g7 = Resolve-SelfReviewGuard -ProducerModel '' -JudgeId 'local/m27-q4ks' -JudgeAlias 'm27' -Allow
Assert-True "sr-7 显式 Allow ⇒ 放行但 **verdict 仍 unknown**（降级 != 隐藏）" ($g7['ok'] -and $g7['verdict'] -eq 'unknown')
$g8 = Resolve-SelfReviewGuard -ProducerModel 'local/m27-q4ks' -JudgeId 'local/m27-q4ks' -JudgeAlias 'm27' -Allow
Assert-True "sr-8 显式 Allow ⇒ 放行但 **verdict 仍 self**" ($g8['ok'] -and $g8['verdict'] -eq 'self')
$g9 = Resolve-SelfReviewGuard -ProducerModel 'local/gpt-oss-20b' -JudgeId '' -JudgeAlias ''
Assert-True "sr-9 judge id 读不出 ⇒ **Allow 也不放行**（配置错误，不是'不可判'）" (-not $g9['ok'])
Assert-True "sr-10 facts 带两侧原始值（可追溯）" (
    $g1['facts']['producer_model'] -eq 'local/m27-q4ks' -and $g1['facts']['judge_id'] -eq 'local/m27-q4ks')
# 接线（防"写了但没跑"）
Assert-True "sr-11 接线：门在**读产物之前**且**拒码独立**（exit 8）" (
    $content.IndexOf('Resolve-SelfReviewGuard -ProducerModel') -lt
    $content.IndexOf('$productText = [System.IO.File]::ReadAllText($product') -and
    $content -match 'return 8')
Assert-True "sr-12 两处写点都留 self_review_guard" (
    ([regex]::Matches($content, "\`$review\['self_review_guard'\] = \`$sgSection")).Count -ge 2)
Assert-True "sr-13 有显式放行通道（不是偷偷放行）" (
    $content -match '\[switch\]\$allowSelfReview' -and $content -match '--allow-self-review')

# ⑬ D7-P3-2（2026-09-26）：**编排层 —— 谁审谁**（自动避让，而非只拒）
# 为什么要有：`D7-P3-1` 的门只"拒"，**没解决"该谁审"**（实测 review 覆盖 2/246）⇒ 本组守"换得对"。
$jT = [ordered]@{
    # ★ D7-P3-2（2026-12-13）：补 `compliance` —— `Select-Reviewer` 现在**参与敏感度筛选**
    #   （真实 `JUDGE_TABLE` 每条都声明它；缺声明 ⇒ fail-closed 拒，见 cj-16）。
    # ★ O-197（2026-12-17）：`rpc-v4flash` 已从真表移除（O-198），夹具镜像真表改 `flash-next`。
    # ★ 2027-01-02：`main` backend 改 `a-halogen:qwen3.8-flash-next`（A 站 halogen qwen），与 `flash-next`
    #   （历史标签 `c-halogen:qwen3.8-flash-next`）键不同 ⇒ fn-5 期望 Count=2；同后端去重由 cj-3/ultra+free-1m 守。
    'ultra'       = @{ egress = $true;  id = 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free'; compliance = 'public,sanitized' }
    'main'        = @{ egress = $false; id = 'main-opencode-cli'; compliance = 'all'; backend = 'a-halogen:qwen3.8-flash-next' }
    'm27'         = @{ egress = $false; id = 'local/m27-q4ks'; compliance = 'all' }
    'flash-next'  = @{ egress = $false; id = 'local/qwen3.8-flash-next'; compliance = 'all'; backend = 'c-halogen:qwen3.8-flash-next' }
}
$s1 = Select-Reviewer -ProducerModel 'local/m27-q4ks' -Table $jT -PreferAlias 'm27' -Sensitivity 'public'
Assert-True "sel-1 ★原选中与产出者同名 ⇒ **被排除**，自动改选" ($s1['ok'] -and $s1['alias'] -ne 'm27', $s1['alias'])
Assert-True "sel-2 ★改选**跨传输档优先**（产出者本机 ⇒ 优选出网判官）" ($s1['alias'] -eq 'ultra' -and $s1['cross_tier'])
Assert-True "sel-3 被排除者**点名**（可追溯，不静默）" (@($s1['rejected']) -join ' ') -match 'm27\(与产出者同名\)'
$s2 = Select-Reviewer -ProducerModel 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free' -Table $jT -PreferAlias 'ultra' -Sensitivity 'public'
Assert-True "sel-4 产出者是出网档 ⇒ 优选**本机判官**（即 cross_tier 为真，且原选中被排除）" (
    $s2['ok'] -and $s2['cross_tier'] -and $s2['alias'] -ne 'ultra')
# ⚠ **期望不钉死具体 alias**：并列时的次序键是 `alias` 升序，而 `m27` < `main`
#   （**数字 '2'(50) 先于字母 'a'(97)**）—— 我先按"字典直觉"写成 `main` ⇒ 假红。
#   ⇒ 断言**性质**（跨档 + 非同名）比钉死一个名字更耐用；名字本身由 `sel-8` 的可复现性守。
$s3 = Select-Reviewer -ProducerModel 'local/gpt-oss-20b' -Table $jT -PreferAlias 'm27' -Sensitivity 'public'
Assert-True "sel-5 ★原选中**可用时保持不变**（尊重卡/命令行的显式选择）" ($s3['alias'] -eq 'm27')
$s4 = Select-Reviewer -ProducerModel 'local/gpt-oss-20b' -Table $jT -PreferAlias 'nope' -Sensitivity 'public'
Assert-True "sel-6 prefer 是无效 alias ⇒ 仍能选出（不因 prefer 错而失败）" ($s4['ok'] -and $s4['alias'])
$onlySelf = [ordered]@{ 'a' = @{ egress = $false; id = 'local/x'; compliance = 'all' }; 'b' = @{ egress = $true; id = 'openrouter/y/x'; compliance = 'public' } }
$s5 = Select-Reviewer -ProducerModel 'local/x' -Table $onlySelf -PreferAlias 'a' -Sensitivity 'public'
Assert-True "sel-7 ★全部候选都被排除 ⇒ **ok=false**（fail-closed，不偷偷放行）" (-not $s5['ok'], $s5['reason'])
$s6 = Select-Reviewer -ProducerModel 'local/m27-q4ks' -Table $jT -PreferAlias 'm27' -Sensitivity 'public'
Assert-True "sel-8 **可复现**（同输入两次同结果）" ($s6['alias'] -eq $s1['alias'])
# 接线（防"写了但没跑"）
Assert-True "sel-9 接线：**先换后拒**（换在前面，拒在后面）" (
    $content.IndexOf('Select-Reviewer -ProducerModel') -lt $content.IndexOf('REJECT SELF_REVIEW_BLOCK'))
Assert-True "sel-10 接线：换过之后**重新过一遍**门（不是换完就算）" (
    $content -match '\$sg2 = Resolve-SelfReviewGuard' -and $content -match "if \(\`$sg2\['ok'\]\)")
Assert-True "sel-11 留痕：review.json 记 `switched_from`（未换 = 空串）" (
    $content -match "switched_from = \`$switchedFrom")

# ⑭ D7-P3-2（2026-12-13）：**多判官（Council）** —— 选择器 N 化 + 三态判定 + judges[] 投影
# 为什么要有：`merged.judges` 此前恒 1（站上单判官）⇒ 本组守"N 个真判官"与"失败如实报"。
$s7 = Select-Reviewer -ProducerModel 'local/gpt-oss-20b' -Table $jT -PreferAlias 'm27' -Sensitivity 'public' -Count 2
Assert-True "cj-1 Count=2 ⇒ 返回 2 个 picks（排序与 Count=1 同源）" (
    $s7['ok'] -and @($s7['picked']).Count -eq 2 -and -not $s7['short'])
$s1c = Select-Reviewer -ProducerModel 'local/gpt-oss-20b' -Table $jT -PreferAlias 'm27' -Sensitivity 'public'
Assert-True "cj-2 Count=1 与旧返回**兼容**（alias = picks[0].alias；picked 只增不改）" (
    $s1c['alias'] -eq @($s7['picked'])[0].alias -and @($s1c['picked']).Count -eq 1)
# ★ 同 id 去重：ultra 与 free-1m 同 id ⇒ 只留一个（同一模型审两次 ≠ 两个判官）
$jTdup = [ordered]@{
    'ultra'   = @{ egress = $true;  id = 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free'; compliance = 'public,sanitized' }
    'free-1m' = @{ egress = $true;  id = 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free'; compliance = 'public,sanitized' }
    'main'    = @{ egress = $false; id = 'main-opencode-cli'; compliance = 'all' }
}
$s8 = Select-Reviewer -ProducerModel 'local/x' -Table $jTdup -PreferAlias 'ultra' -Sensitivity 'public' -Count 3
$dupUltra = @($s8['picked'] | Where-Object { $_.id -eq 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free' })
Assert-True ("cj-3 ★同 id 去重：ultra/free-1m 只算一个判官 (actual=" + $dupUltra.Count +
             "; picked=" + ((@($s8['picked']) | ForEach-Object { $_.alias }) -join ',') + ")") ($dupUltra.Count -eq 1)
Assert-True "cj-4 候选不足 N ⇒ short=true 且 picks **如实短**（不重复凑数）" (
    $s8['short'] -and @($s8['picked']).Count -eq 2)
# ★ D7-P3-2（2026-12-13）：**敏感度参与候选筛选** —— 修既有缺陷（避让换到出网判官后不再过门）
$s10 = Select-Reviewer -ProducerModel 'local/m27-q4ks' -Table $jT -PreferAlias 'm27' -Sensitivity 'local-only'
Assert-True ("cj-15 ★local-only ⇒ 候选池**不含出网判官**（避让不可能换到出网） alias=" + $s10['alias'] +
             "; rejected=" + (@($s10['rejected']) -join ' ')) (
    $s10['ok'] -and (@('main', 'flash-next') -contains $s10['alias']) -and
    ((@($s10['rejected']) -join ' ') -match 'ultra\(档位不合规'))
$jTnoComp = [ordered]@{ 'x' = @{ egress = $false; id = 'local/x' } }
$s11 = Select-Reviewer -ProducerModel 'local/y' -Table $jTnoComp -PreferAlias 'x' -Sensitivity 'public'
Assert-True "cj-16 ★compliance 缺失 ⇒ 候选被拒（fail-closed，不默认放行）" (
    -not $s11['ok'], (@($s11['rejected']) -join ' '))
# ★ O-197 / O-198（2026-12-17）：真表验收 —— `flash-next` 入表 + 同后端（`main`）去重 + `rpc-v4flash` 移除
$jtHasFn = $Script:JUDGE_TABLE.ContainsKey('flash-next')
$fnj = if ($jtHasFn) { $Script:JUDGE_TABLE['flash-next'] } else { $null }
Assert-True ("fn-1 ★真表 `flash-next` 字段正确（A 站 halogen / http-local / 1M / 不出网 / all；2027-01-01 C→A 站位更正）actual=" +
             $(if ($fnj) { "type=$($fnj['type']);id=$($fnj['id']);station=$($fnj['station']);ctx=$($fnj['ctx']);egress=$($fnj['egress']);compliance=$($fnj['compliance']);maxtokens=$($fnj['maxtokens'])" } else { '<缺失>' })) (
    $jtHasFn -and $fnj['type'] -eq 'http-local' -and $fnj['id'] -eq 'local/qwen3.8-flash-next' -and
    $fnj['station'] -eq 'A' -and [int]$fnj['ctx'] -eq 1048576 -and $fnj['egress'] -eq $false -and
    $fnj['compliance'] -eq 'all' -and [int]$fnj['maxtokens'] -eq 16384)
$mainBk = if ($Script:JUDGE_TABLE.ContainsKey('main')) { [string]$Script:JUDGE_TABLE['main']['backend'] } else { '' }
$fnBk = if ($fnj) { [string]$fnj['backend'] } else { '' }
Assert-True ("fn-2 ★`main` 后端 = A 站 halogen qwen3.8-flash-next（backend=a-halogen:qwen3.8-flash-next；2027-01-02 主控改回 local/qwen3.8-flash-next）(actual main='$mainBk' flash-next='$fnBk')") (
    $mainBk -eq 'a-halogen:qwen3.8-flash-next' -and $fnBk -eq 'c-halogen:qwen3.8-flash-next' -and ($mainBk -ne $fnBk))
Assert-True "fn-3 ★真表无 `rpc-v4flash`（O-198 退役移除）" (-not $Script:JUDGE_TABLE.ContainsKey('rpc-v4flash'))
Assert-True "fn-4 `m27` 保留（O-198 仅加互斥注记，非死条目）" ($Script:JUDGE_TABLE.ContainsKey('m27'))
# 不同 backend 键（行为断言，吃**真表条目**）：2027-01-02 起 main=a-halogen:qwen3.8-flash-next / flash-next=c-halogen:qwen3.8-flash-next
#   ⇒ 两键字符串不同，Count=2 应能同时入选（不去重成 1 票）；同后端去重仍由下方 cj-3 / ultra+free-1m 守。
$jTbk = [ordered]@{}
foreach ($a in @('main', 'flash-next')) {
    if ($Script:JUDGE_TABLE.ContainsKey($a)) { $jTbk[$a] = $Script:JUDGE_TABLE[$a] }
}
$sBk = Select-Reviewer -ProducerModel 'local/x' -Table $jTbk -PreferAlias 'main' -Sensitivity 'public' -Count 2
Assert-True ("fn-5 ★main+flash-next（真表条目，已非同后端）Count=2 ⇒ 同时入选 2 个且 short=false (picked=" +
             ((@($sBk['picked']) | ForEach-Object { $_.alias }) -join ',') + "; short=$($sBk['short']))") (
    $sBk['ok'] -and @($sBk['picked']).Count -eq 2 -and (-not $sBk['short']))
Assert-True "fn-6 unknown-judge 报错名单动态取自 JUDGE_TABLE（不再硬编码）" (
    $content.Contains('JUDGE_TABLE.Keys) | Sort-Object') -and -not $content.Contains('rpc-v4flash'))

# ★ O-203（2026-12-17）：引擎忽略请求 model 字段 ⇒ 响应 model 校验（fail-closed）+ m27 不可自动入选
$respMatchFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-JudgeResponseModelMatch' }, $true))
if (Get-Command Test-JudgeResponseModelMatch -ErrorAction SilentlyContinue) {
    Assert-True "o203-1 ★响应 model 与判官 id 同模型（local/ 判官 + halogen 前缀响应）⇒ true" (
        Test-JudgeResponseModelMatch -JudgeId 'local/qwen3.8-flash-next' -ResponseModel 'halogen-qwen3.8-flash-next')
    Assert-True "o203-2 ★实测反例：判官 local/m27-q4ks 但响应 halogen-qwen3.8-flash-next ⇒ false" (
        -not (Test-JudgeResponseModelMatch -JudgeId 'local/m27-q4ks' -ResponseModel 'halogen-qwen3.8-flash-next'))
    Assert-True "o203-3 m27 真加载（响应 m27-q4ks）⇒ true" (
        Test-JudgeResponseModelMatch -JudgeId 'local/m27-q4ks' -ResponseModel 'm27-q4ks')
    Assert-True "o203-4 响应 model 缺失 ⇒ false（fail-closed，读不到 ≠ 通过）" (
        -not (Test-JudgeResponseModelMatch -JudgeId 'local/m27-q4ks' -ResponseModel ''))
} else { Assert-True "o203: Test-JudgeResponseModelMatch 存在" $false }
$m27Real = $Script:JUDGE_TABLE['m27']
Assert-True "o203-5 真表 m27 标 selectable=false（不进自动候选；显式 -Model 仍由响应 model 校验兜底）" (
    $m27Real -and $m27Real.ContainsKey('selectable') -and (-not [bool]$m27Real['selectable']))
$jTm27 = [ordered]@{
    'm27'        = @{ egress = $false; id = 'local/m27-q4ks'; compliance = 'all'; selectable = $false }
    'flash-next' = @{ egress = $false; id = 'local/qwen3.8-flash-next'; compliance = 'all' }
}
$sM27 = Select-Reviewer -ProducerModel 'local/x' -Table $jTm27 -PreferAlias 'm27' -Sensitivity 'public' -Count 2
Assert-True ("o203-6 ★selectable=false ⇒ Select-Reviewer 跳过（即使 PreferAlias=m27）picked=" +
             ((@($sM27['picked']) | ForEach-Object { $_.alias }) -join ',') +
             "; rejected=" + (@($sM27['rejected']) -join ' ')) (
    $sM27['ok'] -and @($sM27['picked']).Count -eq 1 -and
    $sM27['short'] -and @($sM27['picked'])[0].alias -eq 'flash-next' -and
    ((@($sM27['rejected']) -join ' ') -match 'm27\(表内标记 selectable=false\)'))
$irFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-JudgeHttp' }, $true))
Assert-True "o203-7 接线：Invoke-JudgeHttp 支持 -ExpectedModel 并校验（不符 throw JUDGE_MODEL_MISMATCH）" (
    $irFn.Count -eq 1 -and $irFn[0].Extent.Text.Contains('$ExpectedModel') -and
    $irFn[0].Extent.Text.Contains('Test-JudgeResponseModelMatch') -and
    $irFn[0].Extent.Text.Contains('JUDGE_MODEL_MISMATCH'))
$istFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-JudgeHttpOnStation' }, $true))
Assert-True "o203-8 接线：站上直发也校验响应 model（m27 被 halogen 应答 ⇒ throw）" (
    $istFn.Count -eq 1 -and $istFn[0].Extent.Text.Contains('Test-JudgeResponseModelMatch') -and
    $istFn[0].Extent.Text.Contains('JUDGE_MODEL_MISMATCH'))
$ijFnO = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Judge' }, $true))
$ijSrcO = if ($ijFnO.Count -eq 1) { $ijFnO[0].Extent.Text } else { '' }
Assert-True "o203-9 接线：http-local env 路径把判官 id 作为 -ExpectedModel 传入" (
    $ijSrcO.Contains('-ExpectedModel $($judge[''id''])'))
# ★ O-200（2026-12-17）：ROUTE_TABLE 对齐现役机群（清 9 条死 local 路由 + 补 strixfold/dsv41 + 站内不出网口径）
$deadAliases = @('nemotron','qwen','gpt-oss','gpt-oss-20b','gpt-oss-c','nemotron-c',
                 'local/nemotron','local/qwen','local/gpt-oss')
$deadLeft = @($deadAliases | Where-Object { $Script:ROUTE_TABLE.ContainsKey($_) })
Assert-True ("o200-1 ★9 条死 local 路由已从真 ROUTE_TABLE 清除 (剩余=" + ($deadLeft -join ',') + ")") (
    $deadLeft.Count -eq 0)
$sfRoute = $Script:ROUTE_TABLE['strixfold/dsv41']
Assert-True "o200-2 真 ROUTE_TABLE 补 strixfold/dsv41（id=strixfold/dsv41 · station=A）" (
    $Script:ROUTE_TABLE.ContainsKey('strixfold/dsv41') -and
    [string]$sfRoute['id'] -eq 'strixfold/dsv41' -and [string]$sfRoute['station'] -eq 'A')
Assert-True "o200-3 strixfold/* 判站内不出网（Get-BackendEgress ⇒ false；仍 fail-closed 对其它前缀 true）" (
    (Get-BackendEgress 'strixfold/dsv41') -eq $false -and
    (Get-BackendEgress 'brand-new-vendor/some-model:free') -eq $true)
Assert-True "o200-4 下游死引用已清：ctxMax 不再含 nemotron/qwen/gpt-oss；TpBench 不再含 local/gpt-oss|local/nemotron" (
    -not $content.Contains("'nemotron'=131072") -and
    -not $content.Contains("'local/gpt-oss' = @{ prefill") -and
    -not $content.Contains("'local/nemotron' = @{ prefill"))
# 三态判定（all / partial / none）—— `succeeded` 永远 = 实际成功数
$cjAll = Resolve-CouncilOutcome -Planned 2 -Judges @(
    @{ alias = 'a'; status = 'ok' }, @{ alias = 'b'; status = 'ok' })
Assert-True "cj-5 全成功 ⇒ mode=all / succeeded=2 / failed 空" (
    $cjAll.mode -eq 'all' -and $cjAll.succeeded -eq 2 -and @($cjAll.failed).Count -eq 0 -and -not $cjAll.partial)
$cjPart = Resolve-CouncilOutcome -Planned 2 -Judges @(
    @{ alias = 'a'; status = 'ok' }, @{ alias = 'b'; status = 'unparseable' })
Assert-True "cj-6 ★部分失败 ⇒ mode=partial + failed **点名**（不得读成一致通过）" (
    $cjPart.mode -eq 'partial' -and $cjPart.succeeded -eq 1 -and ((@($cjPart.failed)) -join ',') -eq 'b' -and $cjPart.partial)
$cjNone = Resolve-CouncilOutcome -Planned 2 -Judges @(
    @{ alias = 'a'; status = 'call_failed' }, @{ alias = 'b'; status = 'unparseable' })
Assert-True "cj-7 全失败 ⇒ mode=none / succeeded=0（空集不许读成没问题）" (
    $cjNone.mode -eq 'none' -and $cjNone.succeeded -eq 0)
$cjGate = Resolve-CouncilOutcome -Planned 3 -Judges @(
    @{ alias = 'a'; status = 'ok' }, @{ alias = 'b'; status = 'gate_rejected' }, @{ alias = 'c'; status = 'ok' })
Assert-True "cj-8 门剔除者：不计入 succeeded，但计入 failed（点名可见）" (
    $cjGate.succeeded -eq 2 -and ((@($cjGate.failed)) -join ',') -eq 'b' -and $cjGate.partial)
# judges[] 单条投影（唯一形状定义点）
$cjEntry = ConvertTo-JudgeRunEntry -Run @{ alias = 'a'; id = 'x/y'; status = 'ok'; verdict = 'accept'
    findings_count = 2; contract_ok = $true; contract_reasons = @(); call_code = 0; retries = 0
    elapsed_s = 5; capability = @{ transport = 'egress' }; snapshot_status = 'n/a'; loaded_match = 'none' }
$cjKeyCount = @($cjEntry.Keys).Count
Assert-True ("cj-9 投影：13 键齐 + 值域直通 (actual=" + $cjKeyCount + "; alias=" + [string]$cjEntry['alias'] +
             "; verdict=" + [string]$cjEntry['verdict'] + ")") (
    $cjKeyCount -eq 13 -and [string]$cjEntry['alias'] -eq 'a' -and [string]$cjEntry['verdict'] -eq 'accept')
$cjEntry2 = ConvertTo-JudgeRunEntry -Run @{ alias = 'b'; id = 'z'; status = 'gate_rejected' }
Assert-True "cj-10 投影：gate_rejected 缺键 ⇒ 默认值（status 自证没跑，不假装跑过）" (
    $cjEntry2.status -eq 'gate_rejected' -and $cjEntry2.verdict -eq '' -and
    $cjEntry2.findings_count -eq 0 -and -not $cjEntry2.contract_ok)
# 接线（防"改了选择器但没接进 N 判官路径"）
Assert-True "cj-11 接线：N>1 路径存在（COUNCIL 段 + 全剔除 fail-closed）" (
    $content -match 'COUNCIL: planned=' -and $content -match 'COUNCIL_NO_ELIGIBLE_JUDGE')
Assert-True "cj-12 ★schema 不变钉：N=1 不落 judges 键（两处写点都有 `judgesN -gt 1` 守卫）" (
    ([regex]::Matches($content, "if \(\`$judgesN -gt 1\)")).Count -ge 2)
Assert-True "cj-13 接线：judges_planned 只在 N>1 落" (
    $content -match "review\['metadata'\]\['judges_planned'\] = \`$judgesN")
Assert-True "cj-14 接线：盲判逐判官（blind.judges 只在 N>1 落）" (
    $content -match 'BLIND_COUNCIL: status=' -and $content -match 'judges = @\(\$blindStats\)')

# --- ★★ A1 (2026-09-29): D6/D7 分界判据求值（ADR-0009 §2 三分支）---
#   为什么: A1 的实质 = "**派发前**对三判据求值 ⇒ 唯一归属"；而"**互斥且穷尽**"是它的**全部价值**
#     —— 8 种取值组合必须**全命中且仅命中一条**（既不落空、也不双命中）。
#   ⚠ 第三分支（¬B-3 ∧ ¬B-1 ∧ ¬B-2 ⇒ D6）是**约定归属**（修 O-115）⇒ 删掉它，下面
#     "3 行灰项"形态的用例**必须红**（这正是 A-LIST-LANDING-PLAN §2.2 点名的**先验红点**）。
$c = Resolve-D6D7Boundary 'true' 'true' 'true'
Assert-True "a1: 是/是/是 ⇒ D7（第一分支 B-1∨B-2 优先，压过 B-3）" ($c.resolved -and $c.layer -eq 'D7' -and $c.branch -eq 'B-1orB-2')
$c = Resolve-D6D7Boundary 'false' 'false' 'true'
Assert-True "a1: 否/否/是 ⇒ D6（第二分支：仅本次派发内部质量门，如判官抽检）" (
    $c.resolved -and $c.layer -eq 'D6' -and $c.branch -eq 'B-3')
$c = Resolve-D6D7Boundary 'false' 'false' 'false'
Assert-True "a1: ★否/否/否 ⇒ D6（**第三分支=约定归属**；ADR §3 三行灰项正是此形）" (
    $c.resolved -and $c.layer -eq 'D6' -and $c.branch -eq 'convention')
$c = Resolve-D6D7Boundary 'true' 'false' 'false'
Assert-True "a1: 是/否/否 ⇒ D7（B-1：需非产出方给结论，如需求方验收/跨站派发）" ($c.resolved -and $c.layer -eq 'D7')
$c = Resolve-D6D7Boundary 'false' 'true' 'false'
Assert-True "a1: 否/是/否 ⇒ D7（B-2：同产物多轮往返，如多轮续聊 审→改→再审）" ($c.resolved -and $c.layer -eq 'D7')
# 穷尽性：8 种组合**逐个**求值 ⇒ resolved 必有、layer 必 ∈ {D6,D7}（**无一落空**）。
$miss = @(); $nD6 = 0; $nD7 = 0
foreach ($a in @('true', 'false')) { foreach ($bb in @('true', 'false')) { foreach ($d in @('true', 'false')) {
    $r = Resolve-D6D7Boundary $a $bb $d
    if (-not $r.resolved -or -not $r.layer) { $miss += "$a/$bb/$d" } elseif ($r.layer -eq 'D6') { $nD6++ } else { $nD7++ }
}}}
Assert-True "a1: ★8 种取值组合**全命中**（无一落空；落空者: $($miss -join ',')）" ($miss.Count -eq 0)
Assert-True "a1: 互斥穷尽 ⇒ D6/D7 计数 = 2/6（D7 = B-1∨B-2 为真的 3×2；D6 = 其余 1×2）" (
    $nD6 -eq 2 -and $nD7 -eq 6)
# 诚实性：任一键未声明（空/非 true|false）⇒ **不假装已求值**。
$c = Resolve-D6D7Boundary '' 'false' 'true'
Assert-True "a1: 任一键未声明 ⇒ resolved=false 且 layer 空（「没判」≠「判了且归 D6」）" (
    (-not $c.resolved) -and $c.layer -eq '')
$c = Resolve-D6D7Boundary 'yes' 'false' 'true'
Assert-True "a1: 非枚举值（yes）不被当成 true ⇒ 未求值（fail-soft，不扩大取值域）" (
    (-not $c.resolved) -and $c.layer -eq '')
# 行为断言（**非文本扫描**，避免 O-65 那种"用全文子串判"的假绿）: 三键经真 Get-FrontMatter 解析。
$bCard = Join-Path $tmpCards 'boundary.md'
@"
---
proj: paper
task: boundary parse test
model: gpt-oss
needs_non_producer_verdict: true
needs_multi_round_review: false
is_intra_dispatch_quality_gate: false
---
## 任务描述
boundary body
"@ | Set-Content $bCard -Encoding utf8
$bm = Get-FrontMatter $bCard
Assert-True "a1: 三键经 Get-FrontMatter **解析出来**（登记进白名单生效，非「写了没人读」）" (
    $bm['needs_non_producer_verdict'] -eq 'true' -and $bm['needs_multi_round_review'] -eq 'false' -and
    $bm['is_intra_dispatch_quality_gate'] -eq 'false')
Assert-True "a1: 三键与求值闭合（解析出的三键喂给求值 ⇒ 是/否/否 ⇒ D7，与 §3 B-1 行一致）" (
    (Resolve-D6D7Boundary $bm['needs_non_producer_verdict'] $bm['needs_multi_round_review'] $bm['is_intra_dispatch_quality_gate']).layer -eq 'D7')
$plainB = Get-FrontMatter (Join-Path $tmpCards 'plain.md')
Assert-True "a1: ★存量卡（无这三键）⇒ 三键缺省空串 ⇒ 求值 resolved=false（**向后兼容**，不误判归属）" (
    $plainB['needs_non_producer_verdict'] -eq '' -and $plainB['needs_multi_round_review'] -eq '' -and
    $plainB['is_intra_dispatch_quality_gate'] -eq '' -and
    (-not (Resolve-D6D7Boundary $plainB['needs_non_producer_verdict'] $plainB['needs_multi_round_review'] $plainB['is_intra_dispatch_quality_gate']).resolved))
# 接线（防"写了但没跑"）: 派发前求值 + run.json 落键。
Assert-True "a1: 接线：`$run 落 boundary 键（派发前求值随 run.json 留痕）" (
    $content -match 'boundary = \$boundary')
Assert-True "a1: 接线：求值点在**派发前**（早于主路 body 的 `out/.progress` 写入）" (
    ($content.IndexOf('Resolve-D6D7Boundary $fm')) -gt 0 -and
    ($content.IndexOf('Resolve-D6D7Boundary $fm')) -lt $content.IndexOf('out/.progress'))

# ══════════════════════════════════════════════════════════════════════════════
# --- o118 (2026-09-30, `O-118` 甲): 循环检测 —— 「同一步重复 N 次 ⇒ 判循环并终止续跑」---
#   动机: opencode **无内置循环检测 / 打断** ⇒ 死循环只能人工监控
#     （实测本地 qwen3-coder-next 良率 0% / 死循环 273 次 grep）。
#   设计: 只读本站**已留痕**的 `out/.agent-output.txt`（不新增采集面 / 不改协议 / 不出网）;
#     检测到即**终止续跑**（把同一循环重跑一遍 = 白烧 token）; 不杀首跑（那是 `timeout -k 10` 的职责）。
#   阈值 `LOOP_N=20` = **设计选择、未实测**（无真实死循环样本可校准; 已知样本 273 ⇒ 20 远离它）。
#   ★ 本条**必须**有行为测试: 静态断言只能证"那段文本在"——
#     正是 o117 的教训（查'串在不', 查不出'这条链现在跑不跑得起来'）。
Assert-True "o118①: body 在循环检测段（LOOP_DETECTED + **排除空行** + LOOP_N 阈值）" (
    $content.Contains('LOOP_DETECTED=1') -and
    $content.Contains("grep -v '^[[:space:]]*$'") -and
    $content.Contains('LOOP_N=20'))
Assert-True "o118②: 续跑 while **必须**带 `LOOP_DETECTED -eq 0` 闸（检测到循环 ⇒ 不续跑; 缺闸 = 白烧 token）" (
    $content.Contains('[ "`$LOOP_DETECTED" -eq 0 ]'))
Assert-True "o118③: 两处**显式报** LOOP_DETECTED（`.meta` + executor-trace）⇒ 可审计, 不静默" (
    $content.Contains('LOOP_DETECTED=%s') -and $content.Contains('loop_detected=%s'))
# 行为: 用**本地 Git Bash** 跑同一段 bash 结构（含阈值判定 + 续跑闸）。
# ⚠ 传参纪律（本仓老坑）: `& $bashPath -c $cmd` 走 **PowerShell 原生参数** ⇒ `-cmd` 串里
#   **不得含双引号**（PS 会剥引号 + 按空白重切 ⇒ 命令被截断；实测 `echo "AA BB CC"` 只吐 `AA`）。
#   ⇒ 本段用**单引号 / 裸词**改写（等价结构，非等价引号）。body 侧不受此限（那是**写进文件**的 bash）。
$q = [char]39
$fLoopP = Join-Path $env:TEMP 'fm_o118_pos.txt'
$fLoopN = Join-Path $env:TEMP 'fm_o118_neg.txt'
$logLoopP = Join-Path $env:TEMP 'fm_o118_pos.log'
$logLoopN = Join-Path $env:TEMP 'fm_o118_neg.log'
foreach ($f in @($logLoopP, $logLoopN)) { Remove-Item $f -ErrorAction SilentlyContinue }
# 正例: 同一行重复 **25** 次 **且** 混入 **30 个空行**（空行必须被排除, 否则空行会把计数堆到假阳）
Set-Content -Path $fLoopP -Encoding ASCII -Value (@(1..25 | ForEach-Object { 'grep -rn FOO .' }) + @(1..30 | ForEach-Object { '' }))
# 负例: 40 行**互不相同**（一条正常失败日志的样子 —— 不该被判成循环）
Set-Content -Path $fLoopN -Encoding ASCII -Value (1..40 | ForEach-Object { "step line $_" })
$snipBody = 'LOOP_N=20; LOOP_MAX=$(grep -v ' + $q + '^[[:space:]]*$' + $q + ' $F 2>/dev/null | sort | uniq -c | sort -rn | head -1 | awk ' + $q + '{print $1}' + $q + '); LOOP_DETECTED=0; if [ x$LOOP_MAX != x ] && [ $LOOP_MAX -ge $LOOP_N ]; then LOOP_DETECTED=1; fi; RC=1; CONT_ATTEMPT=0; N=0; while [ $RC -ne 0 ] && [ $CONT_ATTEMPT -lt 3 ] && [ $LOOP_DETECTED -eq 0 ]; do N=$((N+1)); CONT_ATTEMPT=$((CONT_ATTEMPT+1)); break; done; echo LD=$LOOP_DETECTED MAX=$LOOP_MAX RESUME_RAN=$N'
$cmdLoopP = 'F=' + $q + ($fLoopP -replace '\\', '/') + $q + '; ' + $snipBody
$cmdLoopN = 'F=' + $q + ($fLoopN -replace '\\', '/') + $q + '; ' + $snipBody
$rcLoopP = Invoke-LocalBashCmd -bashPath $lb -cwd $env:TEMP -logFile $logLoopP -cmd $cmdLoopP
$rcLoopN = Invoke-LocalBashCmd -bashPath $lb -cwd $env:TEMP -logFile $logLoopN -cmd $cmdLoopN
$outLoopP = "$(Get-Content $logLoopP -Raw -ErrorAction SilentlyContinue)"
$outLoopN = "$(Get-Content $logLoopN -Raw -ErrorAction SilentlyContinue)"
Assert-True "o118④(行为): 同行重复 25 次（且 30 空行被排除）⇒ LD=1 · 续跑**未跑**（RESUME_RAN=0）" (
    $rcLoopP -eq 0 -and $outLoopP -match 'LD=1' -and $outLoopP -match 'MAX=25' -and $outLoopP -match 'RESUME_RAN=0')
Assert-True "o118⑤(行为·先验红): **无**重复行 ⇒ LD=0 · 续跑**照常跑**（RESUME_RAN=1）（否则判据会把正常失败也当循环）" (
    $rcLoopN -eq 0 -and $outLoopN -match 'LD=0' -and $outLoopN -match 'RESUME_RAN=1')
foreach ($f in @($fLoopP, $fLoopN)) { Remove-Item $f -ErrorAction SilentlyContinue }

# ══════════════════════════════════════════════════════════════════════════════
# --- o124 (2026-09-30, `O-124` 候选②): 批报告的 `st=` 必须取【实际站】（不可判时如实回落）---
#   一手事故: `local-only` 档下 claude **自己按"引擎就绪顺序"选站** ⇒ 三次实测**全落 A 站**
#     （三份 `.agent-run.json` 均 `station:A/main`），而批报告打的是 `st=A / st=B / st=C`。
#   ★ 本函数**只报事实**: 日志里没有那两行 ⇒ 返回 ''（= **不可判**）⇒ 调用方**如实回落**请求值。
$stLogLocal = @(
    'P3_CANDIDATES: A,B,C (pref= avoid=)',
    'P3_STATION_SELECT: station=A host=scott-lau-NEX.local (local engine ready) avoid=',
    'RUNSTAMP: 202609301456389799 (atomic claim; O-63)'
)
$stLogEgress = @('CLAUDE_EGRESS_STATION_SELECT: station=C host=192.168.10.37 (backend=OpenRouter)')
$stLogNone = @('BATCH_PLAN: 行=3', 'RUNSTAMP: 123 (atomic claim; O-63)')
$stLogResel = @(
    'P3_STATION_SELECT: station=A host=h1 (local engine ready) avoid=',
    'P3_STATION_SELECT: station=B host=h2 (local engine ready) avoid='
)
Assert-True "o124①: local 档日志 ⇒ 实际站 = A（报告将打 A 而不是请求值）" (
    (Get-ActualStation -Lines $stLogLocal) -eq 'A')
Assert-True "o124②: 出网档日志 ⇒ 实际站 = C（**另一种行名也认**）" (
    (Get-ActualStation -Lines $stLogEgress) -eq 'C')
Assert-True "o124③(先验红·边界): 日志里**没有**那两行 ⇒ 返回 ''（**不可判**）—— 必须回落, 不许猜" (
    (Get-ActualStation -Lines $stLogNone) -eq '')
Assert-True "o124④: 同名多行（resume 重选）⇒ 取**最后一条**（= 最终实际用的站）" (
    (Get-ActualStation -Lines $stLogResel) -eq 'B')
Assert-True "o124⑤: 接线 —— 批报告用 `Get-ActualStation` 取实际站, 且**取不到时回落请求值**" (
    $content.Contains('$stActual = Get-ActualStation -Lines $clines') -and
    $content.Contains('$stLabel = if ($stActual -and $stActual -ne $j.station)'))

# --- o124b (2026-09-30, `O-124` 候选①): 卡/批行的 `station=` 必须**真的被采纳**（local 档的 pref）---
#   根因（读码）: 卡用 `model: claude`（自然写法）⇒ `Resolve-Model` 给出 `station=''`
#     ⇒ `$stPref` 恒空 ⇒ `P3_CANDIDATES: A,B,C (pref= avoid=)` ⇒ 三行 `station=A/B/C` **全落第一站**。
#   ⇒ 修法 = 路由无站时**回落** `-PreferredStation`（来源 = 批行 `station=` 经 `--remotehost` 转成的 host 串）。
#   ⚠ 边界: `Get-TargetHost` 对**未知**输入**默认返回 B 的 host** ⇒ 反查**不能**直接拿它比
#     （否则任意串都会"反查成 B"）。本用例 o124b② 就是钉这条。
#   ⚠ 写卡/写断言须知（本次踩到）: `Assert-True "…"` 的描述串**不得以反引号结尾**
#     —— `` `" `` 会被 PS 读成**转义引号** ⇒ 字符串不终止 ⇒ 报 "string is missing the terminator"
#     （错报位置在**文件末尾**，不在出错行 ⇒ 别按报的位置找）。
Assert-True "o124b①: host -> 站字母（A/B/C 三条**全部**可反查）" (
    (Get-StationLetterFromHost 'scott-lau-NEX.local') -eq 'A' -and
    (Get-StationLetterFromHost 'scott-lau-GTR-Pro.local') -eq 'B' -and
    (Get-StationLetterFromHost '192.168.10.37') -eq 'C')
Assert-True "o124b②(先验红·边界): **未知 host** ⇒ ''（不许因 `Get-TargetHost` 的 B 默认而误判成 B）" (
    (Get-StationLetterFromHost 'scott-lau-WHATEVER.local') -eq '' -and
    (Get-StationLetterFromHost '') -eq '')
Assert-True "o124b③: 端到端（纯函数链）—— 批行 host 经反查后**真的**成为 pref 首选" (
    ((Resolve-ClaudeStationCandidates -Avoid '' -Stations @('A', 'B', 'C') -Preferred (Get-StationLetterFromHost 'scott-lau-GTR-Pro.local')) -join ',') -eq 'B,A,C')
Assert-True "o124b④: 接线 —— `Invoke-Task-Claude` 在**路由无站**时回落到 `-PreferredStation`（pref 回填）" (
    $content.Contains('if (-not $stPref) { $stPref = [string]$PreferredStation }'))
Assert-True "o124b⑤: 接线 —— pin 使通道**成为站上通道**（否则出网档的 pin 仍被静默丢弃）" (
    $content.Contains('-or [bool]$PreferredStation'))
Assert-True "o124b⑥: 接线 —— claude 分支把 `-hostName` 反查成站并**传下去**" (
    $content.Contains('$pinSt = Get-StationLetterFromHost $hostName') -and
    $content.Contains('-PreferredStation $pinSt'))

# --- o125 (2026-09-30, `O-125` 候选①): `backend` 从 `sensitivity` 拆出（**可选字段** + 缺省推导）---
#   为什么: `sensitivity` 一个字段扛两个语义（内容档位 / 执行后端），而**后端是档位的副作用**
#     ⇒ 想"按内容判档、却测另一条执行链"的作者没有正当写法（实测: 为测本地引擎被迫把 public 卡写成
#     local-only = **过分类**）。⇒ 加可选 `backend: local|egress`，**缺省仍由档位推导**（向后兼容：
#     实测全仓 **0 张卡**在用该键 ⇒ 迁移面为空）。
#   ★ 判据（`O-125` 明写）: 卡面**同时**声明 `sensitivity` 与 `backend` 且**互相矛盾** ⇒ FAIL。
#     `local-only` + `backend: egress` = 内容标了"不出网"却显式要出网 ⇒ **拒**（不猜、不静默取一边）。
#   ⚠ 未知取值同样 fail-closed（`backend: egresss` 这种拼错**不许静默退回推导值**）。
function BE([string]$s, [string]$b) { return (Resolve-CardBackendLocal -Sensitivity $s -Backend $b) }
Assert-True "o125①(先验红·缺省推导): 不带 `backend` ⇒ 与旧式**逐字等价**（local-only ⇒ local；其余 ⇒ egress）" (
    (BE 'local-only' '').ok -and (BE 'local-only' '').local -eq $true -and
    (BE 'public' '').ok -and (BE 'public' '').local -eq $false -and
    (BE 'sanitized' '').ok -and (BE 'sanitized' '').local -eq $false -and
    (BE 'unverified' '').ok -and (BE 'unverified' '').local -eq $false)
Assert-True "o125②: 显式 `backend: local` 在**非** local-only 档上生效（= 过分类/选链，允许）" (
    (BE 'public' 'local').ok -and (BE 'public' 'local').local -eq $true -and
    (BE 'sanitized' 'LOCAL').ok -and (BE 'sanitized' 'LOCAL').local -eq $true)
Assert-True "o125③: 显式 `backend: egress` 在 local-only 档上 ⇒ **矛盾**（ok=false，不许猜）" (
    -not (BE 'local-only' 'egress').ok)
Assert-True "o125④: 显式 `backend: egress` + 非 local-only 档 ⇒ 与缺省同值（egress）" (
    (BE 'public' 'egress').ok -and (BE 'public' 'egress').local -eq $false -and
    (BE 'local-only' 'local').ok -and (BE 'local-only' 'local').local -eq $true)
Assert-True "o125⑤(先验红·边界): 未知取值（拼错）⇒ fail-closed（不许静默退回推导值）" (
    -not (BE 'public' 'egresss').ok -and -not (BE 'local-only' 'l').ok -and -not (BE 'public' '1').ok)
Assert-True "o125⑥: 接线 —— 唯一赋值点改用该纯函数, 且 `$useStation` 把 `$backendLocal` 也算进去" (
    $content.Contains('$br = Resolve-CardBackendLocal -Sensitivity $sens -Backend ([string]$fm[''backend''])') -and
    $content.Contains('$backendLocal = $br[''local'']') -and
    $content.Contains('$useStation = $backendLocal -or [bool]$r[''station''] -or [bool]$PreferredStation'))

# --- o127 (2026-09-30, `O-127`): 批清单**必须显式按 UTF-8 读**（裸 `Get-Content` ⇒ ANSI ⇒ 吞换行）---
#   一手实测: 同一份 BOM-less UTF-8 清单，裸读 = **21 行/kept=0**（卡行被并进注释 ⇒ 整批 ABORT）；
#     加 `-Encoding UTF8` = **33 行/kept=1**（卡行完好）。⇒ 这是**读侧**的病，不是"清单要带 BOM"的约定。
Assert-True "o127: 批清单解析**显式 -Encoding UTF8**（裸 `Get-Content` 会按 ANSI 解码 ⇒ 吞掉换行 ⇒ 0 行）" (
    $content.Contains('Get-Content -LiteralPath $listFile -Encoding UTF8'))

# --- b1 (2026-10-01, `O-135` **B 段**): **P0 立契** —— 卡 → `TaskContract` 信封（纯函数）--------
#   契约 = `D7-PROTOCOL-CONTRACT.md` §1.1；判据 = `ops/rpc_check.py` 的 `validate_envelope`
#     （★ 判据**不在本夹具里重写** —— 这里只测"**产信封**"这一半；判据那一半由
#      `tests/test_rpc_check_d7_protocol.py` 的 CLI 用例覆盖）。
#   ★ 本批**唯一新增的计算** = `criteria_hash`（= 红线 3「判据与 golden 哈希在 **P0 固化**」的固化动作）。
#   ⚠ `gaps` = 本仓**当前不提供真值**的字段（如实报出）—— 断言它**非空**，防"占位被读成有值"。
$fmT = @{ accept = @('test -f out/x.md', 'echo ok'); 'accept-golden' = @{ source = 'golden/g.py'; cmd = './g.py' }
          task = 'TC 夹具'; timeout_s = 900; sensitivity = 'local-only'; readonly = $true }
$cidT = @{ path = 'card.md'; sha256 = 'sha256:deadbeef'; bytes = 1; front_matter = $true }
$TCT = New-TaskContract -Fm $fmT -CardId $cidT
Assert-True "b1①: task_id 取卡身份哈希（本仓唯一的任务标识）" (
    $TCT.contract.task_id -eq 'sha256:deadbeef')
Assert-True "b1②: accept 每项含 criteria + criteria_hash，且哈希 = 判据文本的哈希（**可复算**）" (
    $TCT.contract.accept.Count -eq 2 -and
    $TCT.contract.accept[0].criteria -eq 'test -f out/x.md' -and
    $TCT.contract.accept[0].criteria_hash -eq ("sha256:" + (Get-Sha256Text 'test -f out/x.md')))
Assert-True "b1③: 两条不同判据 ⇒ 两个不同哈希（否则「固化」是恒真判据）" (
    $TCT.contract.accept[0].criteria_hash -ne $TCT.contract.accept[1].criteria_hash)
Assert-True "b1④: golden/inputs/evidence_budget 的**子键键在**（摘要逐字给出的键，值可为空）" (
    $TCT.contract.golden.Contains('ref') -and $TCT.contract.golden.Contains('checksum') -and
    $TCT.contract.inputs.Contains('ref') -and $TCT.contract.inputs.Contains('digest') -and
    $TCT.contract.evidence_budget.Contains('anchors') -and
    $TCT.contract.evidence_budget.Contains('tool_calls') -and
    $TCT.contract.golden.ref -eq 'golden/g.py')
Assert-True "b1⑤: gaps 如实报出本仓**不提供真值**的三项" (
    (@($TCT.gaps) -join ',') -eq 'evidence_budget,constraints,golden.checksum')
Assert-True "b1⑥(先验红·空 accept): 无判据的卡 ⇒ accept 为空表（判据会因此拒 ⇒ 非恒真）" (
    (New-TaskContract -Fm @{ accept = @(); 'accept-golden' = @{ source = '' }; task = 't'
                             timeout_s = 900; sensitivity = ''; readonly = $false } -CardId $cidT).contract.accept.Count -eq 0)
Assert-True "b1⑦: 空白判据串被跳过（不产生 criteria_hash 空哈希的假条目）" (
    (New-TaskContract -Fm @{ accept = @('  ', 'a'); 'accept-golden' = @{ source = '' }; task = 't'
                             timeout_s = 900; sensitivity = ''; readonly = $false } -CardId $cidT).contract.accept.Count -eq 1)
Assert-True "b1⑧: 接线 —— P0 立契在 `Invoke-Task` 内，且**调判据本体**（外壳不重写判据）" (
    # ★ 2026-10-13（P0 尾款）：调用形态 +`-GoldenChecksum`（D1 的 P0 固化）
    $content.Contains('$d7tc = New-TaskContract -Fm $fm -CardId $cardId -GoldenChecksum $d7GoldenSha') -and
    $content.Contains("Write-D7Report -Kind 'TaskContract'") -and
    $content.Contains('Invoke-D7Cli -Argv') -and
    ([regex]::Matches($content, [regex]::Escape('--d7-envelope'))).Count -ge 1)
$d7blk = ''
$bi0 = $content.IndexOf('$d7tc = New-TaskContract')
$bi1 = $content.IndexOf('# A1 / ADR-0009', $bi0)
if ($bi0 -ge 0 -and $bi1 -gt $bi0) { $d7blk = $content.Substring($bi0, $bi1 - $bi0) }
Assert-True "b1⑨: 接线 —— P0 块内**唯一的 return 是硬拒守卫**（★ 2026-10-13 晚 TC 已转；不再是'整块不阻断'）" (
    $d7blk.Length -gt 0 -and
    # 旧断言（"无 return"）已过时：TC 清空后已转硬拒 ⇒ 只钉"该 return **受开关守卫** 且 **恰一处**"。
    # ⚠ 按**代码行形**匹配（注释里提到该语句会给"按子串计数"造成假计数 —— o117 同族教训）。
    ([regex]::Matches($d7blk, '(?m)^\s+return 3\s*$').Count -eq 1) -and
    $d7blk.Contains("Resolve-D7HardReject -Tag 'CONTRACT'") -and
    $d7blk.Contains("`$d7t['CONTRACT.envelope'] -eq 1") -and
    $content.Contains('-Gaps $d7tc'))

# --- b2 (2026-10-01, `O-136` **B2**): **P3 回收 + P4a/P4b/P5**（产信封 / 相序列 / 判据接线）-------
#   ★ 纯的那半（`New-RunReport` / `Resolve-D7PhaseChain` / `New-Verdict`）**离线真跑**；
#     有副作用的那半（`Invoke-D7Cli` / `Write-D7Report` / `Write-D7Adjudication`）只做**接线形态**断言
#     （判据本体由 `tests/test_rpc_check_d7_protocol.py` 覆盖 ⇒ **不在此处抄第二份**）。
$runT = [ordered]@{
    task_id = 'task-20260101000000000000'; exit_code = 0
    content_digest = 'sha256:aaaa'; output_bytes = 123
    usage = [ordered]@{ total_tokens = 7 }
    card = [ordered]@{ sha256 = 'sha256:card' }
}
$RRT = New-RunReport -Run $runT -RunDir 'C:\runs\1'
Assert-True "b2①: RunReport 取到**真值**的五项（run_id/artifact{digest,size}/inputs_digest/exit_code/usage）" (
    $RRT.report.run_id -eq 'task-20260101000000000000' -and
    $RRT.report.artifact.digest -eq 'sha256:aaaa' -and $RRT.report.artifact.size -eq 123 -and
    $RRT.report.inputs_digest -eq 'sha256:card' -and $RRT.report.exit_code -eq 0 -and
    $RRT.report.usage.total_tokens -eq 7)
Assert-True "b2②(★红线): RunReport **不含 verdict**（产出方不得自评 —— 契约 §1.1 的 ★）" (
    -not $RRT.report.Contains('verdict'))
Assert-True "b2③: gaps 如实报出**无读数项**（★ 2026-10-13 D3/D4 后 = attempt/decisions；`evidence` 已接线）" (
    # ★ 口径变更（P0 尾款）：`evidence` 自 D3 起有真值（content_digest 非空时）⇒ 不再入 gaps；`attempt` 仍缺读数（未传 -Attempt）⇒ 仍报
    (@($RRT.gaps) -join ',') -eq 'attempt,decisions')
Assert-True "b2④: RunReport 顶层**恰**八键（摘要逐字；多一个少一个都算漂）" (
    (@($RRT.report.Keys) -join ',') -eq 'run_id,attempt,artifact,inputs_digest,exit_code,decisions,evidence,usage')

$pcA = Resolve-D7PhaseChain -L1Verdict 'green' -L2Ran $true
$pcB = Resolve-D7PhaseChain -L1Verdict 'green' -L2Ran $false
$pcC = Resolve-D7PhaseChain -L1Verdict 'red'   -L2Ran $true
Assert-True "b2⑤: 相序列 —— L2 跑过 ⇒ 走 `sem_verified`；**没跑 ⇒ 跳过**（P4b 可选）" (
    ($pcA.states -join '>') -eq 'collected>mech_verified>sem_verified>accepted' -and
    ($pcB.states -join '>') -eq 'collected>mech_verified>accepted')
Assert-True "b2⑥: 终态 = `accepted` **iff L1=green**（L2 是 advisory ⇒ **不翻转**终态）" (
    $pcA.terminal -eq 'accepted' -and $pcC.terminal -eq 'rejected' -and $pcC.states[2] -eq 'sem_verified')
Assert-True "b2⑦(★非法跳自证): 相序列**从不**跳过 `mech_verified`（跳过 L1 = 红线 2 违规）" (
    $pcA.states[1] -eq 'mech_verified' -and $pcB.states[1] -eq 'mech_verified' -and
    $pcC.states[1] -eq 'mech_verified')

$l1T = [ordered]@{ verdict = 'green'; status = 'completed'; exit_code = 0; accept_passed = $true
                   golden_active = $false; golden_passed = $null; allowed_red = $false
                   record_sha256 = 'sha256:rec' }
$ccT = [ordered]@{ ok = $true; reasons = @(); verdict = 'accept'; findings_count = 2 }
$V1 = New-Verdict -ExitCode 0 -L1Section $l1T -L2Marks @($ccT)
Assert-True "b2⑧: Verdict.verdict = **整数**（exit code；★ 不是判官四值 —— 值类型即切分）" (
    ($V1.verdict.verdict -is [int]) -and $V1.verdict.verdict -eq 0)
Assert-True "b2⑨: phase/recorded_at/seq 在；`l1_results` = **原文照收**（复算凭据未丢）" (
    $V1.verdict.phase -eq 'P5' -and $V1.verdict.recorded_at -match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$' -and
    $V1.verdict.seq -eq 1 -and $V1.verdict.l1_results.Count -eq 1 -and
    $V1.verdict.l1_results[0].verdict -eq 'green' -and
    $V1.verdict.l1_results[0].record_sha256 -eq 'sha256:rec')
Assert-True "b2⑩: `l2_marks` **可选** —— 传则有键、不传则**键不存在**（不是 null 占位）" (
    $V1.verdict.Contains('l2_marks') -and $V1.verdict.l2_marks[0].verdict -eq 'accept' -and
    -not (New-Verdict -ExitCode 0 -L1Section $l1T).verdict.Contains('l2_marks'))
Assert-True "b2⑪(如实): gaps 含 `seq`（上游未给其语义 ⇒ 本仓自定**快照语义恒 1**；仍如实标出**非上游真值**）" (
    (@($V1.gaps) -join ',') -eq 'seq')
Assert-True "b2⑫: 接线 —— P3 在**两处** `.agent-run.json` 写出点（主路 + claude 备路）" (
    ([regex]::Matches($content, [regex]::Escape("Write-D7Report -Kind 'RunReport'"))).Count -eq 2)
Assert-True "b2⑬: 接线 —— P5 在**两处** review 写出点，且 L2 没跑时**如实**传 -L2Ran false" (
    ([regex]::Matches($content, [regex]::Escape('Get-D7Adjudication -L1Section'))).Count -eq 2 -and
    $content.Contains('-L2Ran $false'))
Assert-True "b2⑭: 接线 —— 三个判据入口都被调（envelope / block / transition **各至少一处**）" (
    ([regex]::Matches($allSrc, [regex]::Escape('--d7-envelope'))).Count -ge 1 -and
    ([regex]::Matches($allSrc, [regex]::Escape('--d7-block'))).Count -ge 2 -and
    ([regex]::Matches($allSrc, [regex]::Escape('--d7-transition'))).Count -ge 1)
# ★ 先验红自证（同源对照）：**同一份信封**，只多一个 `verdict` 键 ⇒ 两者必须不同
#   （= 证明 b2② 那条断言**真的在看**这个键，而不是恒真）。
$rrCopy = [ordered]@{}
foreach ($k in $RRT.report.Keys) { $rrCopy[$k] = $RRT.report[$k] }
$rrCopy['verdict'] = 0
Assert-True "b2⑮(先验红·同源对照): 加 `verdict` 的副本 与 真产物 **不同**（b2② 非恒真）" (
    $rrCopy.Contains('verdict') -and (-not $RRT.report.Contains('verdict')) -and
    (@($rrCopy.Keys).Count -eq @($RRT.report.Keys).Count + 1))

# --- b3 (2026-10-01, `O-136` **B3**): **P1/P2 状态名落站**（站上 `.agent-state.json` 词汇对齐契约）---
#   ★★ 本批的真实风险（也是主判据的由来）：旧孤儿判据**逐字比** `= running`，而写入侧现在不再
#     写 `running` ⇒ **只改写方 = 孤儿检测静默失效**（fail-open，本仓最防的形态）。
#     ⇒ 判据不只是"词对不对"，而是"**读侧是否与写侧同源**"。
#   ★ 口径：本块只测**接线形态 + 词汇守恒**（站上 bash 无法离线真跑）；相序列 / 判据本体那一半
#     由 `tests/test_rpc_check_d7_protocol.py` 覆盖 ⇒ **不在此抄第二份**（同 b1/b2 的切分口径）。
Assert-True "b3①: 唯一真值 —— 活跃态谓词**只定义一次**，两处 body 插值**同一变量**（不各写一份词表）" (
    ([regex]::Matches($content, [regex]::Escape("STATE_ACTIVE_ERE = '^(claimed|executing|running)$'"))).Count -eq 1 -and
    ([regex]::Matches($content, '\$activeEre\s*=\s*\$Script:STATE_ACTIVE_ERE')).Count -eq 2)
Assert-True "b3②(★主判据): 孤儿判据**不再逐字比** legacy 词，改用活跃态谓词，且**两处都改**" (
    -not $content.Contains('`$st" = running') -and
    ([regex]::Matches($content, [regex]::Escape('if echo "`$st" | grep -qE "$activeEre"'))).Count -eq 2)
Assert-True "b3③: 两个写入相各有**唯一真值来源**（P1 在 lock 函数 / P2 在任务体，各捕获一次局部名）" (
    $content.Contains('$stClaimed = $Script:STATE_CLAIMED') -and
    $content.Contains('$stExecuting = $Script:STATE_EXECUTING'))
Assert-True "b3④(★词汇守恒): 写入侧**不再产出** legacy 词 `running`；两个契约相各**恰一个**写入点" (
    ([regex]::Matches($content, [regex]::Escape('"state":"running"'))).Count -eq 0 -and
    ([regex]::Matches($content, [regex]::Escape('"state":"$stClaimed"'))).Count -eq 1 -and
    ([regex]::Matches($content, [regex]::Escape('"state":"$stExecuting"'))).Count -eq 1)
Assert-True "b3⑤(★legacy 可读): 活跃态集合**含** `running` ⇒ 残留 state 件的孤儿回收不会静默失效" (
    $content.Contains("STATE_ACTIVE_ERE = '^(claimed|executing|running)$'"))
Assert-True "b3⑥(★红线 1): 站上状态件**从不**写 D7 终态 —— 完成信号权只在主控站（产出方不得自评）" (
    -not $content.Contains('"state":"accepted"') -and -not $content.Contains('"state":"rejected"'))
Assert-True "b3⑦: 两个**非契约词**仍在（锁释放 / 孤儿回收 = 生命周期，**不是**相）" (
    $content.Contains('"state":"done"') -and $content.Contains('"state":"orphaned"'))
Assert-True "b3⑧(先验红·同源对照): b3④ 那条**真的在看** —— 同串放进样本里计数为 1，而真源件为 0" (
    ([regex]::Matches('x "state":"running" x', [regex]::Escape('"state":"running"'))).Count -eq 1 -and
    ([regex]::Matches($content, [regex]::Escape('"state":"running"'))).Count -eq 0)
Assert-True "b3⑨: 接线 —— 备路（claude 本地路）也落 P2 词，并**就地标注 PRM 冲突**（不静默放过）" (
    $content.Contains('+ $Script:STATE_EXECUTING +') -and $content.Contains('角色禁项 PRM'))

# --- ADR-0017（`O-185`）：规则级唯一开关点 `Resolve-D7RuleEnforce` ---
#   ★ 口径：只测**开关形态 + 默认全关**（8 条判据本体由 py 侧用例覆盖，不在此抄第二份）。
#   ★ 为什么必须测"默认全关"：ADR §6 的零行为承诺 = 全 `$false` 时与改造前**逐字节等价**。
#   ★ 隔离方式同本文件全局纪律：AST 提取函数体单独定义（不执行主入口）。
$fnAdr17 = @($fns) | Where-Object { $_.Name -eq 'Resolve-D7RuleEnforce' } | Select-Object -First 1
if (-not $fnAdr17) { throw 'Resolve-D7RuleEnforce not found in agent-cli.ps1' }
Invoke-Expression $fnAdr17.Extent.Text
$r8 = @('RL1', 'RL2', 'RL3', 'I1', 'I3', 'I6', 'PRM', 'PRW')
Assert-True "adr17①: 8 条规则全部返回 `$false`（默认全关 ⇒ 与改造前等价）" (
    (@($r8 | Where-Object { Resolve-D7RuleEnforce -Rule $_ })).Count -eq 0)
Assert-True "adr17②: 开关点**唯一**（`Resolve-D7RuleEnforce` 定义恰 1 处）" (
    ([regex]::Matches($allSrc, 'function Resolve-D7RuleEnforce')).Count -eq 1)
Assert-True "adr17③: 6 处灰度点**全部**受制于开关（键名各异、非同一键复用）" (
    ([regex]::Matches($allSrc, [regex]::Escape('Resolve-D7RuleEnforce -Rule'))).Count -eq 6 -and
    ([regex]::Matches($allSrc, "Resolve-D7RuleEnforce -Rule '(RL1|RL2|I1|I6|PRM|PRW)'")).Count -eq 6)
$threwBad = $false
try { $null = Resolve-D7RuleEnforce -Rule 'RL9' } catch { $threwBad = $true }
Assert-True "adr17④(先验红): 未知规则名 ⇒ throw（fail-closed，不静默当 `$false`）" ($threwBad)
$threwGood = $false
try { $null = Resolve-D7RuleEnforce -Rule 'RL1' } catch { $threwGood = $true }
Assert-True "adr17⑤(同源对照): 合法键**不** throw（否则 ④ 恒真）" (-not $threwGood)
Assert-True "adr17⑥: G-3 退场标记在源码里（8 键全 `$true` ⇒ 删本函数，删则本行一并消失）" (
    $allSrc.Contains('G-3 退场条件'))
# ★ adr17⑦/⑧ = 首键**可达性**验证（受控变异）：证明开关不是空壳。
#   ⚠ 不等于"毕业"：毕业还须判据①（零误报），而 I6 的历史读数含**环境故障类**（见 ADR §7.4）。
$mutSrc = $fnAdr17.Extent.Text.Replace("'I6'  = `$false", "'I6'  = `$true")
if ($mutSrc -eq $fnAdr17.Extent.Text) { throw 'adr17⑦ 变异未生效（锚点漂移：`I6` 键写法变了）' }
$mutSrc = $mutSrc.Replace('function Resolve-D7RuleEnforce', 'function Resolve-D7RuleEnforceMut')
Invoke-Expression $mutSrc
Assert-True "adr17⑦(受控变异): 翻 `I6` 键 ⇒ 该键返 `$true`，其余 7 键仍 `$false`（键可独立翻）" (
    (Resolve-D7RuleEnforceMut -Rule 'I6') -eq $true -and
    (@($r8 | Where-Object { $_ -ne 'I6' -and (Resolve-D7RuleEnforceMut -Rule $_) }).Count -eq 0))
Assert-True "adr17⑧(通道): 6 条规则**各含**硬拒分支（按名点名）+ throw 出现 ≥5 处" (
    (@(@('I1', 'I6', 'RL1', 'RL2', 'PRM', 'PRW') | Where-Object { $allSrc -notmatch ($_ + '_HARD_REJECT') }).Count -eq 0) -and
    ([regex]::Matches($allSrc, ([regex]::Escape('throw')))).Count -ge 5)
# ★ adr17⑨ = ADR-0017 §7.5 **P-1**（`$dec` 三态化）：防回退到"1 与 2 压成一类"。
Assert-True "adr17⑨(P-1): I6 的 decision **三态化**（reject / undecidable 不再压成 not-pass）" (
    $allSrc.Contains("{ 'reject' } else { 'undecidable' }") -and
    -not $allSrc.Contains("'not-pass'"))
# ★ adr17⑩/⑪ = ADR-0017 §7.5 **P-2**（读数落盘）：证明"拒因可回看"真的有载体。
$fnWgs = @($fns) | Where-Object { $_.Name -eq 'Write-D7GuardSink' } | Select-Object -First 1
if (-not $fnWgs) { throw 'Write-D7GuardSink not found in agent-cli.ps1' }
Invoke-Expression $fnWgs.Extent.Text
$tmpG = Join-Path ([System.IO.Path]::GetTempPath()) ('d7g_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmpG -Force | Out-Null
Write-D7GuardSink -Dir $tmpG -Sink ([ordered]@{ 'RL1' = 0; 'I6' = 1; 'VERDICT.envelope' = 0 })
$gj = Get-Content (Join-Path $tmpG 'd7-guards.json') -Raw | ConvertFrom-Json
Assert-True "adr17⑩(P-2): 读数落盘 d7-guards.json（schema + guards 逐键可回看）" (
    $gj.schema -eq 'd7-guards/v1' -and $gj.guards.RL1 -eq 0 -and $gj.guards.I6 -eq 1)
Write-D7GuardSink -Dir (Join-Path $tmpG 'nope') -Sink ([ordered]@{ 'I6' = 1 })
Assert-True "adr17⑪(负向): 目录不存在 ⇒ 静默跳过、不创建（零副作用）" (
    -not (Test-Path (Join-Path $tmpG 'nope')))
Remove-Item $tmpG -Recurse -Force -ErrorAction SilentlyContinue

# --- b3 第二半 (2026-10-01, `O-136` **B3**): `PRH` 接线 + 四条按调用点接入（I-1/I-6/PRM/PRW）---
#   ★★ 本块的主判据 = "**四条不在 P5 一处堆**"（契约 §1.6 逐字：全堆在 P5 = **挂名接线**）
#      ⇒ 断言形态是"**每条恰一处调用点**"，不是"都调过"。
#   ★ 口径同 b1/b2/b3 前半：只测**接线形态 + 纯函数三态**（判据本体由 py 侧用例覆盖，不在此抄第二份）。
$hEmpty = Resolve-D7Hosts -Station ''
$hA = Resolve-D7Hosts -Station 'A'
$hB = Resolve-D7Hosts -Station 'B'
$hZ = Resolve-D7Hosts -Station 'Z'
Assert-True "b3⑩: `Resolve-D7Hosts` 三态 —— 站空 ⇒ 产出==裁决（本地跑=同机）· 站 A/B ⇒ 产出=站 host · 站 Z ⇒ 产出=''（不可判）" (
    $hEmpty.exec_host -eq $hEmpty.arbiter_host -and [bool]$hEmpty.exec_host -and
    $hA.exec_host -eq (Get-TargetHost 'A') -and $hB.exec_host -eq (Get-TargetHost 'B') -and
    $hZ.exec_host -eq '' -and [bool]$hZ.arbiter_host)
Assert-True "b3⑪(★不堆在 P5 · 主判据): 四条 `--d7-block` **各恰一处**调用点（I1 事件流写点 / I6 决策点 / PRM·PRW 角色动作点）" (
    ([regex]::Matches($allSrc, [regex]::Escape("@('--d7-block', 'I1')"))).Count -eq 1 -and
    ([regex]::Matches($allSrc, [regex]::Escape("@('--d7-block', 'I6')"))).Count -eq 1 -and
    ([regex]::Matches($allSrc, [regex]::Escape("@('--d7-block', 'PRM')"))).Count -eq 1 -and
    ([regex]::Matches($allSrc, [regex]::Escape("@('--d7-block', 'PRW')"))).Count -eq 1)
Assert-True "b3⑫: `I-1` 判据在**重试循环之前** ⇒ 只跑一次（放进循环会让重试次数变成判据调用次数）" (
    $content.IndexOf("@('--d7-block', 'I1')") -gt 0 -and
    $content.IndexOf("@('--d7-block', 'I1')") -lt $content.IndexOf('for ($i = 0; $i -lt 10; $i++) {'))
Assert-True "b3⑬: `PRH` 两侧事实落在**两处** `.agent-run.json` 写出点（主路 + claude 备路，同一实现）" (
    ([regex]::Matches($content, [regex]::Escape('Resolve-D7Hosts -Station'))).Count -eq 2 -and
    ([regex]::Matches($content, [regex]::Escape("Set-Content (Join-Path `$runDir '.agent-run.json')"))).Count -eq 2 -and
    ([regex]::Matches($content, [regex]::Escape('$run[''exec_host''] ='))).Count -eq 2 -and
    ([regex]::Matches($content, [regex]::Escape('$run[''arbiter_host''] ='))).Count -eq 2)
Assert-True "b3⑭: `--d7-host-sep` 已接 + **自家先判空**（argv 空值不可表达 ⇒ 不许把空串交给 CLI）+ 三态分支齐" (
    $allSrc.IndexOf('if (-not $ExecHost -or -not $arb)') -gt 0 -and
    $allSrc.IndexOf('if (-not $ExecHost -or -not $arb)') -lt $allSrc.IndexOf("@('--d7-host-sep'") -and
    $allSrc.Contains('D7_PRH_UNDECIDABLE') -and $allSrc.Contains('D7_PRH_SAME') -and
    $allSrc.Contains('D7_PRH_SEPARATE'))
Assert-True "b3⑮(先验红·同源对照): 四条分支产出**互不相同**（含 'Z' ⇒ ''）⇒ b3⑩ 非恒真（恒真桩会三态同值）" (
    $hEmpty.exec_host -ne $hA.exec_host -and $hA.exec_host -ne $hB.exec_host -and
    $hZ.exec_host -ne $hB.exec_host -and $hZ.exec_host -eq '' -and $hZ.station -eq 'Z')

# --- b3 第三刀 (2026-10-01, `O-136` **C 段首次真跑**): 两个**真缺陷**的回归护栏 -----------
#   ★★ 本块记的是"C 段第一次真跑就崩了"这件事本身 —— 两个缺陷**都不是**"判据错了"，
#      而是**外壳与判据的交界**错了（判据本体一直是对的）。四条 b3⑯/⑰ 就是那两处交界。
#   ⚠ 口径同前：本夹具只做**形态断言**（真跑需要站 + py 子进程 ⇒ 不在离线夹具里）。
Assert-True "b3⑯(★真缺陷①): JSON 入参**按入口分形态** —— `--d7-envelope` 收位置参数 / `--d7-block` 收 `--d7-ctx`，且未知入口 throw" (
    $content.Contains("'--d7-envelope' { , `$tmp }") -and
    $content.Contains("'--d7-block'    { '--d7-ctx'; `$tmp }") -and
    $content.Contains('D7_CLI_UNKNOWN_MODE') -and
    ([regex]::Matches($content, [regex]::Escape("@('--d7-ctx', `$tmp)")).Count -eq 0) -and
    -not $content.Contains('$a += $tmp'))
Assert-True "b3⑰(★真缺陷②): 末行提取**空管道安全** —— `.Trim()` 不许与 `[string](...)` 同表达式（PS 把方法落在内部管道上）" (
    $content.Contains('$line = ([string]$hit).Trim()') -and
    -not $content.Contains('[string]($out -split'))
# ★ 先验红自证（本机真跑 PS 解析规则）：旧写法在**空管道**上**确实会抛** ⇒ b3⑰ 非恒真。
$oldThrew = $false
try { $null = ([string]('' -split "`r?`n" | Where-Object { $_ -match '^D7_' } | Select-Object -Last 1)).Trim() }
catch { $oldThrew = $true }
Assert-True "b3⑱(先验红·同源对照): 旧写法在空管道上**当场抛**（b3⑰ 非恒真；恒真的断言在这里会红）" (
    $oldThrew -and $content.Contains('$line = ([string]$hit).Trim()'))
Assert-True "b3⑲(★真缺陷③): 无读数列表填空 = **空数组**（`null` 会被判据当场拒）；★ D3 后 `evidence` 有真值、归 `d7w` 管" (
    ($RRT.report.decisions -is [array]) -and @($RRT.report.decisions).Count -eq 0 -and
    # ★ 同源对照：**空表仍进 gaps**（"类型合规" 不冒充 "有真值"）—— `evidence` 自 D3 起出列（映射见 §1.6）
    (@($RRT.gaps) -join ',') -eq 'attempt,decisions')

# --- d7w 刀（2026-10-13 · **P0 尾款**）：TC/RR 四项清空 —— D1/D2/D3/D4 的本地映射与新口径 -------
#   ★ 先验红：旧口径（无条件报 `golden.checksum`）在"无 golden"样本上**必为真** ⇒ 本刀②当场红。
$tcNoG = New-TaskContract -Fm @{ accept = @(); 'accept-golden' = @{ source = ''; cmd = '' }; task = 't'
    timeout_s = 900; sensitivity = ''; readonly = $false; 'evidence-budget' = @{ anchors = $null; tool_calls = $null } } -CardId $cidT
Assert-True "d7w①(D1 口径): 无 golden ⇒ `golden.checksum` **不进 gaps**（不适用 ≠ 缺口）；`evidence_budget` 未声明 ⇒ 仍报" (
    (@($tcNoG.gaps) -join ',') -eq 'evidence_budget,constraints')
Assert-True "d7w②(先验红·同源对照): **旧口径**（无条件按空 checksum 报）在①样本上必为真、而新口径不入列 ⇒ 判据有对象" (
    (-not $tcNoG.contract.golden.checksum) -and
    (-not ($tcNoG.gaps -contains 'golden.checksum')))
$tcGOk = New-TaskContract -Fm $fmT -CardId $cidT -GoldenChecksum 'sha256:feed'
Assert-True "d7w③(D1): 有 golden 且 checksum 已固化 ⇒ 不进 gaps，且值**逐字=传入值**" (
    (-not ($tcGOk.gaps -contains 'golden.checksum')) -and $tcGOk.contract.golden.checksum -eq 'sha256:feed')
$tcEB = New-TaskContract -Fm @{ accept = @(); 'accept-golden' = @{ source = ''; cmd = '' }; task = 't'
    timeout_s = 900; sensitivity = ''; readonly = $false; 'evidence-budget' = @{ anchors = 3; tool_calls = 10 } } -CardId $cidT
Assert-True "d7w④(D2): 卡声明 `evidence-budget` ⇒ 不进 gaps（原样透传，值可复读）" (
    (-not ($tcEB.gaps -contains 'evidence_budget')) -and $tcEB.contract.evidence_budget.anchors -eq 3 -and
    $tcEB.contract.evidence_budget.tool_calls -eq 10)
Assert-True "d7w⑤(D4): `attempt` —— 传 ≥1 ⇒ 真值且不进 gaps；缺/0 ⇒ `$null` 且仍报" (
    ((New-RunReport -Run $runT -RunDir 'C:\runs\1' -Attempt 2).report.attempt -eq 2) -and
    ((New-RunReport -Run $runT -RunDir 'C:\runs\1' -Attempt 2).gaps -notcontains 'attempt') -and
    ($null -eq (New-RunReport -Run $runT -RunDir 'C:\runs\1').report.attempt) -and
    ((New-RunReport -Run $runT -RunDir 'C:\runs\1').gaps -contains 'attempt'))
$rrE = New-RunReport -Run $runT -RunDir 'C:\runs\1'
Assert-True "d7w⑥(D3): `evidence[]` —— content_digest 非空 ⇒ 恰一件 `{anchor,digest}`（**是数组**，不摊平）；空 ⇒ 空表 + gap" (
    ($rrE.report.evidence -is [array]) -and (@($rrE.report.evidence).Count -eq 1) -and
    (@($rrE.report.evidence)[0].anchor -eq 'agent-output.txt') -and
    (@($rrE.report.evidence)[0].digest -eq 'sha256:aaaa') -and
    ((New-RunReport -Run @{ task_id = 't'; exit_code = 0; content_digest = ''; output_bytes = 0
                            usage = $null; card = @{ sha256 = 'sha256:c' } } -RunDir '').gaps -contains 'evidence'))

# --- b3 第四刀 (2026-10-01, `O-139` **甲**): P5 登记面落地 —— Verdict 段随 review.json 落盘 ----
#   ★★ 判据的由来：C 段真跑查出旧实现把 P5 跑在 `Set-Content` **之后** ⇒ 判据校验过的 `Verdict`
#      **只活在 stdout**（契约叫「裁决登记」而登记面是空的）⇒ 本刀的**唯一技术含量 = 顺序**。
#   ★ 口径同前：夹具只做**形态/顺序**断言（真跑要站 + py 子进程）。
# ⚠ 钉到**调用形态**（带 `-L1Section`）：只钉前半段会**把注释里的引用也算进去** ⇒ 计数失真（第一次就踩了）。
$inj = @([regex]::Matches($content, [regex]::Escape("`$review['d7_verdict'] = Get-D7Adjudication -L1Section")))
$wrt = @([regex]::Matches($content, [regex]::Escape('Set-Content $reviewPath')))
Assert-True "b3⑳(★O-139 甲·主判据): Verdict 段在**两处**写盘点**之前**注入（一次写盘；旧实现是写盘后才跑）" (
    $inj.Count -eq 2 -and $wrt.Count -eq 2 -and
    $inj[0].Index -lt $wrt[0].Index -and $inj[1].Index -lt $wrt[1].Index)
Assert-True "b3㉑(★O-139 甲): 组装点**只有一个**（`New-Verdict` 仅在 `Get-D7Adjudication` 内被调），且段**逐字取既有事实**" (
    ([regex]::Matches($allSrc, [regex]::Escape('$d7v = New-Verdict -ExitCode'))).Count -eq 1 -and
    ([regex]::Matches($allSrc, [regex]::Escape('Get-D7Adjudication -L1Section $l1Section -CcSection $ccSection'))).Count -eq 2 -and
    $allSrc.Contains("return `$d7v['verdict']") -and
    # ★ 改名要**收干净**：旧名不许再作为**调用**出现（注释里提到旧名不算 —— 故钉 ` -L1Section`）
    ([regex]::Matches($allSrc, [regex]::Escape('Write-D7Adjudication -L1Section'))).Count -eq 0)
# ★ 先验红·同源对照：把**旧顺序**（先写盘、后裁决）放进样本 ⇒ 同一条顺序判据必须**当场为假**
#   ⇒ 证明 b3⑳ 真的在看顺序，而不是恒真。
$oldOrder = "`$review | ConvertTo-Json -Depth 8 | Set-Content `$reviewPath`n`$review['d7_verdict'] = Get-D7Adjudication -L1Section `$l1Section"
$oldInj = [regex]::Matches($oldOrder, [regex]::Escape("`$review['d7_verdict'] = Get-D7Adjudication -L1Section"))
$oldWrt = [regex]::Matches($oldOrder, [regex]::Escape('Set-Content $reviewPath'))
# --- b3 第五刀 (2026-10-01, `O-140` **裁【甲·可机判版】**): 入链后再 review ⇒ 默认拦（可机判）------
#   ★★ 判据的由来（`O-140` 实测）：`review.json` 是链钉住的 subject，而 `review` 可重跑 ⇒ 对已入链的
#      run 写 review.json 会让门禁 `evidence` 报 `digest 不符` **FAIL**，且 `chain`（幂等去重）与
#      `--reanchor`（只重写锚）**都改不了已有条目** ⇒ 只能事后恢复。**本刀把它提前成"动手前判"**。
#   ★ 口径：判据本体 = **纯函数** `Resolve-RunChained` ⇒ 本块**真跑三态**（喂临时链件），
#      外加接线/顺序的**形态**断言（外壳那半起子进程，不进离线夹具）。
$chTmp = Join-Path $tmpCards 'chain-probe.json'
# ⚠ 链件是**对象**（`{entries:[…]}`），不是裸数组 —— 第一次就写错成裸数组，
#   而判据**当场报"判不了"**（不是静默放行）⇒ 这一条本身就是"形状不对 ⇒ fail-closed"的现场证据。
[IO.File]::WriteAllText($chTmp, '{"entries":[{"proj":"dogfood","run_id":"202601010000000001"},{"proj":"paper","run_id":"ts-b"}],"head":{"proj":"paper"}}', [Text.UTF8Encoding]::new($false))
$chHit = Resolve-RunChained -ChainPath $chTmp -Proj 'dogfood' -RunId '202601010000000001'
$chMiss = Resolve-RunChained -ChainPath $chTmp -Proj 'dogfood' -RunId '202601010000000099'
$chGone = Resolve-RunChained -ChainPath (Join-Path $tmpCards 'no-such-chain.json') -Proj 'dogfood' -RunId 'x'
[IO.File]::WriteAllText($chTmp, '{"head":{}}', [Text.UTF8Encoding]::new($false))
$chEmpty = Resolve-RunChained -ChainPath $chTmp -Proj 'dogfood' -RunId 'x'
Assert-True "b3㉓(★O-140 主判据): 三态不可混 —— 已在链内 ⇒ true · 不在 ⇒ false · 链件缺/无 entries ⇒ **不可判(null)**" (
    ($chHit.chained -eq $true) -and ($chMiss.chained -eq $false) -and
    ($null -eq $chGone.chained) -and ($null -eq $chEmpty.chained))
Assert-True "b3㉔(★fail-closed): 外壳对**不可判**按「已入链」处理 —— 条件必须是 -ne `$false（含 `$null`）" (
    $content.Contains("if (`$acChk['chained'] -ne `$false) {") -and
    $content.Contains('REJECT REVIEW_AFTER_CHAIN') -and $content.Contains('return 9'))
Assert-True "b3㉕(★顺序承重): 入链拦在**幂等守卫之后**（那个守卫不写盘 ⇒ 不该被拦）" (
    $content.IndexOf('REVIEW_IDEMPOTENT') -lt $content.IndexOf('REJECT REVIEW_AFTER_CHAIN'))
Assert-True "b3㉖: 显式通道**降级但留痕** —— `--allow-after-chain` 写进 review.json（**两处**写点各一）" (
    ([regex]::Matches($content, [regex]::Escape('if ($acSection) { $review[''after_chain_guard''] = $acSection }')).Count -eq 2) -and
    $content.Contains('REVIEW_AFTER_CHAIN_ALLOWED') -and
    $content.Contains('$AllowAfterChain') -and $content.Contains('[switch]$allowAfterChain'))
# ★ 先验红·同源对照：**恒 false 桩**（= "什么都不在链内"）在同一批样本上必须**当场红**
#   ⇒ 证明 b3㉓ 真的在看链内容，而不是恒真。
$stubSaysNotChained = { param($p, $j) @{ chained = $false; reason = 'stub' } }
$redHit = & $stubSaysNotChained $chTmp '202601010000000001'
Assert-True "b3㉗(先验红·同源对照): 恒 false 桩在「已在链内」样本上给出 false ⇒ b3㉓ 非恒真" (
    ($redHit.chained -eq $false) -and ($chHit.chained -eq $true))

# --- b3 第六刀 (2026-10-01, `O-136` 的「灰度转硬拒」前置): `gaps` 两分 ---------------------------
#   ★★ 由来（读码 + 契约核对）：契约 §1.6 的收紧条件写的是「对应信封的 `gaps` **清空** ⇒ 转硬拒」，
#      但 TaskContract 的 `constraints` 与 RunReport 的 `decisions` 属 §1.5 **射程边界（明令不判不补）**
#      ⇒ **永不消失** ⇒ 「清空」**按构造不可达**。「规则对、门槛错」—— 本刀只把两类**分开报**，
#      **不动门槛**（★ 改门槛 = **2026-10-07 已裁③甲**：改为"只看 `open`"，见契约 §1.6；本夹具**不判门槛**，
#      只判"两分正确"与"分类只在一处" ⇒ **裁前裁后本刀断言不变**）。
$gTC = Split-D7Gaps -Gaps @('evidence_budget', 'constraints', 'golden.checksum')
$gRR = Split-D7Gaps -Gaps @('attempt', 'decisions', 'evidence')
$gVD = Split-D7Gaps -Gaps @('seq')
Assert-True "b3㉘(★主判据): 两分正确 —— TC 的 `constraints` 与 RR 的 `decisions` 归 **boundary**（永久不补）" (
    (@($gTC.boundary) -join ',') -eq 'constraints' -and
    (@($gRR.boundary) -join ',') -eq 'decisions' -and
    (@($gTC.open) -join ',') -eq 'evidence_budget,golden.checksum' -and
    (@($gRR.open) -join ',') -eq 'attempt,evidence' -and
    # ★★ 2026-10-13 裁【甲】：`seq` 改判 `boundary` ⇒ VD 的 `open` 桶**可为空**（"转硬拒"门槛解封）——
    #   本行期望值随裁定更新（**口径变更，非回归**）；裁前对照见主仓 docs/...O-136 方案 §7.2。
    (@($gVD.boundary) -join ',') -eq 'seq' -and (@($gVD.open).Count -eq 0))
Assert-True "b3㉙(★fail-closed): **未登记的 gap 名 ⇒ unknown**，不许静默当成 open（那会高估「可清」）" (
    (@((Split-D7Gaps -Gaps @('brand.new.gap')).unknown) -join ',') -eq 'brand.new.gap' -and
    (@((Split-D7Gaps -Gaps @('brand.new.gap')).open).Count -eq 0))
Assert-True "b3㉚: 表**非空且只有两个值**（防空表 ⇒ 全落 unknown 的假绿；也防将来有人加第三个类而不说清）" (
    (@($Script:D7_GAP_CLASS.Keys).Count -ge 8) -and
    (@($Script:D7_GAP_CLASS.Values | Sort-Object -Unique) -join ',') -eq 'boundary,open')
Assert-True "b3㉛(★接线): 分类**只在一处**（唯一汇报壳），且分类行明示「不计入转硬拒门槛」" (
    ([regex]::Matches($content, [regex]::Escape('$gc = Split-D7Gaps -Gaps $Gaps')).Count -eq 1) -and
    $content.Contains('_GAPS_CLASS: ') -and $content.Contains('不计入「转硬拒」门槛'))
# ★ 先验红·同源对照：**恒 open 桩**（= "什么都能清"）在同一批样本上必须**当场红**
#   ⇒ 证明 b3㉘ 真的在看那张表，而不是恒真。
$stubAllOpen = { param($g) @{ open = @($g); boundary = @(); unknown = @() } }
$redOpen = & $stubAllOpen @('constraints')
# --- b3 第七刀 (2026-10-01, `O-136` **测收益的 ②**): D7 判据报数落点 ----------------------------
#   ★ 由来：`D7_*` 那些行此前**只走 stdout** ⇒「每千次 review 拦了多少」**算不出来**
#     （与 `O-139` 的 `Verdict` 只走 stdout **同病**，只是病在**报数面**）。
#   ★ 机制：`-GuardSink`（`IDictionary`）—— 靠 **PS 引用语义**把三态码写回调用方；
#     ⚠ **不用返回值**：那两个函数是**裸调用**的 ⇒ 加返回值会往管道吐对象，破**归零纪律**。
$sinkProbe = [ordered]@{}
function _sinkProbeFn { param([System.Collections.IDictionary]$Sink) $Sink['k'] = 7 }
_sinkProbeFn -Sink $sinkProbe
Assert-True "b3㉝(★口径自证): PS 引用语义成立 —— 被调方写 sink，**调用方看得见**（否则全部落点是空的假绿）" (
    ($sinkProbe['k'] -eq 7) -and ($sinkProbe -is [System.Collections.IDictionary]))
Assert-True "b3㉞(★类型坑): sink 形参必须是 `IDictionary` —— `[ordered]@{}` **不是** `[hashtable]`（写错会绑定失败）" (
    $allSrc.Contains('[System.Collections.IDictionary]$GuardSink') -and
    -not $allSrc.Contains('[hashtable]$GuardSink'))
Assert-True "b3㉟(★记录点齐): 九台判据各有一处入 sink（transition 记两键 + RL2/RL1/PRM/PRW/PRH + 信封·I6 由汇报壳记）" (
    ([regex]::Matches($allSrc, '\$GuardSink\[')).Count -ge 8 -and
    $allSrc.Contains("`$GuardSink['transition.rejected']") -and
    $allSrc.Contains("`$GuardSink['completed'] = 1") -and
    # ★ 汇报壳两处入 sink（envelope / i6）—— 靠 `$Tag` 前缀区分用具名 tag
    ([regex]::Matches($allSrc, [regex]::Escape('$GuardSink["$Tag.envelope"]')).Count -eq 1) -and
    ([regex]::Matches($allSrc, [regex]::Escape('$GuardSink["$Tag.i6"]')).Count -eq 1))
Assert-True "b3㊱(★假绿防护): 报「跑完了」的 `completed` 标记**只在函数末尾** ⇒ 聚合能分开「没跑」与「跑了且全 ok」" (
    $allSrc.IndexOf("`$GuardSink['completed'] = 1") -gt $allSrc.IndexOf("`$GuardSink['PRH'] =") -and
    $allSrc.IndexOf("`$GuardSink['completed'] = 1") -lt $allSrc.IndexOf('return $d7v[''verdict'']'))
# ⚠⚠ **必须判【顺序】，不能只判【存在】**（2026-10-01 真跑当场抓到）：首版把注入行写在
#   `Get-D7Adjudication` **之前** ⇒ 那时 sink 还空 ⇒ `Count -gt 0` 为假 ⇒ **什么都没落盘**；
#   而**只计数**的断言照样全绿 —— 这就是"**假绿**"的教科书形态（同 `O-139` 的"顺序承重"家族）。
$sinkIdx = @(); foreach ($m in [regex]::Matches($content, [regex]::Escape('-GuardSink $d7g'))) { $sinkIdx += $m.Index }
$injIdx  = @(); foreach ($m in [regex]::Matches($content, [regex]::Escape('if ($d7g.Count -gt 0) { $review[''d7_guard''] = $d7g }'))) { $injIdx += $m.Index }
$wrtIdx  = @(); foreach ($m in [regex]::Matches($content, [regex]::Escape('Set-Content $reviewPath'))) { $wrtIdx += $m.Index }
Assert-True "b3㊲(★接线两处 + 顺序承重): 每处都是 sink → 注入 → 写盘（先注入后填充 = 空落盘，只计数会假绿）" (
    ($sinkIdx.Count -eq 2) -and ($injIdx.Count -eq 2) -and ($wrtIdx.Count -eq 2) -and
    ($sinkIdx[0] -lt $injIdx[0]) -and ($injIdx[0] -lt $wrtIdx[0]) -and
    ($sinkIdx[1] -lt $injIdx[1]) -and ($injIdx[1] -lt $wrtIdx[1]) -and
    # ⚠ 必须 `Escape`：`[ordered]` 在**正则**里是**字符类**（匹配单个 o/r/d/e）⇒ 不转义则计数为 0（本批踩到）
    ([regex]::Matches($content, [regex]::Escape('$d7g = [ordered]@{}')).Count -eq 1))
# ★ 先验红·同源对照：把**错顺序**（先注入、后填充）放进样本 ⇒ 同一条判据必须当场为假
$badOrder = "if (`$d7g.Count -gt 0) { `$review['d7_guard'] = `$d7g }`n-A' -GuardSink `$d7g  |  Set-Content `$reviewPath"
$bSink = [regex]::Matches($badOrder, [regex]::Escape('-GuardSink $d7g'))[0].Index
$bInj  = [regex]::Matches($badOrder, [regex]::Escape("if (`$d7g.Count -gt 0) { `$review['d7_guard'] = `$d7g }"))[0].Index
Assert-True "b3㊳(先验红·同源对照): **错顺序**样本上 `sink < 注入` 为假 ⇒ b3㊲ 非恒真" (
    -not ($bSink -lt $bInj))

# --- b3 第八刀 (2026-10-01, `O-136` 测收益的 ②·task 侧): 报数落进 `.agent-run.json` -----------------
#   ★ 为什么 task 侧必须另找落点：P0/P3/`I-1` 发生在**创建 `review.json` 之前**，且该 run
#     **可能永不 review** ⇒ 不落在 run 记录里就**永远算不出来**。
#   ★ 落 `.agent-run.json` **不破** `l1.record_sha256`：键在 run **写盘时一并落** ⇒ 它本来就是
#     run 的**原始字节**（⚠ 与 `O-139` 排除的"**事后**再写"**不是一回事**）。
$tSink = @(); foreach ($m in [regex]::Matches($content, [regex]::Escape("`$run['d7_guard'] = `$d7t"))) { $tSink += $m.Index }
$tSinkWrt = @(); foreach ($m in [regex]::Matches($content, [regex]::Escape("`$run | ConvertTo-Json -Depth 6 | Set-Content"))) { $tSinkWrt += $m.Index }
$tRep = @(); foreach ($m in [regex]::Matches($content, [regex]::Escape("-Tag 'RUNREPORT' -Card `$card ``"))) { $tRep += $m.Index }
Assert-True "b3㊴(★两处写点 + 顺序): 主路与 claude 备路**都**落 `d7_guard`，且**都在写盘之前**（先落键后写盘）" (
    ($tSink.Count -eq 2) -and ($tSinkWrt.Count -eq 2) -and
    ($tSink[0] -lt $tSinkWrt[0]) -and ($tSink[1] -lt $tSinkWrt[1]))
Assert-True "b3㊵(★顺序承重·主判据): P3 报数**挪到了写盘之前**（旧位置在写盘之后 ⇒ `RUNREPORT.*` 赶不上）" (
    ($tRep.Count -eq 2) -and
    ($tRep[0] -lt $tSinkWrt[0]) -and ($tRep[1] -lt $tSinkWrt[1]))
Assert-True "b3㊶(★P0 与 I1 入 sink): P0 的 `CONTRACT.*`（经汇报壳 `-GuardSink $d7t`）与 `I1`（经 Add-LedgerLine）都记" (
    # P0 一处 + 主路 P3 一处 + 备路 P3 一处 ≥3；`I1` 两处（主路 + 备路 ledger 追加）
    ([regex]::Matches($content, [regex]::Escape('-GuardSink $d7t')).Count -ge 3) -and
    ([regex]::Matches($content, [regex]::Escape("-Line `$line -GuardSink `$d7t")).Count -eq 2))
Assert-True "b3㊷(★备路带上 P0): `Add-LedgerLine` 与 `Invoke-Task-Claude` **都**收 sink ⇒ 备路 run 记录含 CONTRACT.*" (
    # 三个函数各有形参（汇报壳 / ledger / 备路）
    ([regex]::Matches($content, [regex]::Escape('[System.Collections.IDictionary]$GuardSink = $null')).Count -ge 3) -and
    # `Invoke-Task-Claude` 的**两处调用**都传（站路由路 + AUTO_FALLBACK 路）
    ([regex]::Matches($content, 'Invoke-Task-Claude[^\r\n]*-GuardSink \$d7t').Count -eq 2) -and
    # 备路内的 `$d7t = $GuardSink` 别名（缺省自建）—— 缺它则备路写的是一个**空的新 sink**
    ([regex]::Matches($content, [regex]::Escape('$d7t = $GuardSink')).Count -eq 1))
# ★ 先验红·同源对照：**写盘后**才落键的样本上，"键在写盘之前"必须为假
$badT = "`$run | ConvertTo-Json -Depth 6 | Set-Content x`nif (`$d7t.Count -gt 0) { `$run['d7_guard'] = `$d7t }"
$bW = [regex]::Matches($badT, [regex]::Escape("`$run | ConvertTo-Json -Depth 6 | Set-Content"))[0].Index
$bK = [regex]::Matches($badT, [regex]::Escape("`$run['d7_guard'] = `$d7t"))[0].Index
Assert-True "b3㊸(先验红·同源对照): **写盘后才落键**样本上 `键 < 写盘` 为假 ⇒ b3㊴ 非恒真" (
    -not ($bK -lt $bW) -and ($tSink[0] -lt $tSinkWrt[0]))
Assert-True "b3㉜(先验红·同源对照): 恒 open 桩把 constraints 也说成 open ⇒ b3㉘ 非恒真" (
    (@($redOpen.boundary).Count -eq 0) -and (@($gTC.boundary) -join ',') -eq 'constraints')
Assert-True "b3㉒(先验红·同源对照): **旧顺序**样本上同一条判据为假（b3⑳ 非恒真）" (
    ($oldInj.Count -eq 1) -and ($oldWrt.Count -eq 1) -and
    -not ($oldInj[0].Index -lt $oldWrt[0].Index))

# --- b3 第八刀 (2026-10-12, `O-136` ①): `CONTRACT #2` 归档形态 —— 站上相流水 --------------------
#   ★ 由来：契约 §未实测 2 —— `claimed`/`executing` 两契约相**无归档证据**（状态件单槽、后写覆盖）。
#   ★ 形态：站上追加式 `.d7-phases.txt` 搭**既有 `EV_FILES` 通道**（写点×3 → 合批拉回 → 归档
#     `d7-phases.txt` → subjects 声明 ephemeral）；**不是判据、不是信封、不入链**（设计案 §2.4 reconcile）。
#   ⚠ 本刀只判**接线形态**（字符串计数）；运行时行为由真跑归档件覆盖（设计案 §4.3）。
# ★★ 判据是**活性行**（行首 `printf …`），不是"子串在不"—— 先验红实测：注释掉整行后
#   "子串计数"仍为 3（假绿）；改成按行匹配后，注释行**不计数**（同 o117 的教训：查"串在不"，查不出"跑不跑得起来"）。
#   ★ 先验红已实跑：抽掉 claimed 写点 ⇒ b3㊺/㊽ 当场红（563/2），恢复后回绿（565/0）。
$isPhLine = { param($l) $l -match '^\s*printf ''\{"phase":"%s"' }
$phAct = @($content.Split("`n") | Where-Object { & $isPhLine $_ })
Assert-True "b3㊹(★唯一真值表): `EV_FILES` 恰一条 `.d7-phases.txt` / `pull='batch'`（两处枚举漂移会当场红）" (
    ([regex]::Matches($content, "name = '\.d7-phases\.txt';\s+pull = 'batch'").Count -eq 1) -and
    $content.Contains("EV_FILES | Where-Object { `$_.pull -eq 'batch' }"))
Assert-True "b3㊺(★主判据): 三个**活性**写点齐（claimed/executing/终态）· 同一文件名表达式 · 全部 best-effort" (
    ($phAct.Count -eq 3) -and
    (@($phAct | Where-Object { $_ -match 'd7-phases\.txt' }).Count -eq 3) -and
    (@($phAct | Where-Object { $_.TrimEnd().EndsWith('2>/dev/null || true') }).Count -eq 3) -and
    $content.Contains('"$stClaimed"') -and $content.Contains('"$stExecuting"') -and
    $content.Contains('"`$ST"'))
Assert-True "b3㊻: 归档搬移**恰一行**（`.d7-phases.txt` → `d7-phases.txt`；漏搬 = 文件烂在 TEMP）" (
    ([regex]::Matches($content, [regex]::Escape("Move-Item `$phSrc (Join-Path `$runDir 'd7-phases.txt')")).Count -eq 1) -and
    $content.Contains("Join-Path `$evDir '.d7-phases.txt'"))
Assert-True "b3㊼(★防噪声): subjects 声明 **ephemeral**（早失败路径可缺席 ⇒ 不假报 missing-artifact）" (
    ([regex]::Matches($content, "name = 'd7-phases'; [^\r\n]*ephemeral = \`$true").Count -eq 1) -and
    # ⚠ `review` 在主路/备路两条基线**各一处**（同一第三态先例）⇒ `-ge 1`，不作为唯一性判据
    ([regex]::Matches($content, "name = 'review'; [^\r\n]*ephemeral = \`$true").Count -ge 1))
Assert-True "b3㊽(★红线 1 + 先验红·同源对照): 流水**从不**写 D7 终态（accepted/rejected）；活性判据**非恒真**" (
    (-not $content.Contains('{"phase":"accepted"')) -and (-not $content.Contains('{"phase":"rejected"')) -and
    ((& $isPhLine '# printf ''{"phase":"%s" x') -eq $false) -and
    ((& $isPhLine 'printf ''{"phase":"%s" x') -eq $true) -and
    ($phAct.Count -eq 3))

# --- b3 第九刀 (2026-10-13, 裁 A-甲): "转硬拒" —— VD 已转 / TC·RR 维持灰度 ----------------------
#   ★ 由来：B 裁（`seq`→`boundary`）后 VD 的 `open` 桶清空 ⇒ 按裁 A-甲（总授权）**VD 已转硬拒**；
#     ★ 2026-10-13 晚（P0 尾款）：四清空达成 ⇒ **TC 已转**（动作面 = P0 块内"拒派发"）；
#     **RR 同晚「另起一件」已转**（动作面 = 契约 §1.6 写死的 `return 3`，落点 = 主/备两路 `.agent-run.json` 写盘之前）。
#   ⚠ 判据面：① 开关是**纯函数**（唯一开关点）；② 两处 review 写出点**各恰一处**接线；③ 拒收 = **不写盘**（`return 3` 在 `Set-Content` 之前）。
Assert-True "b3㊾(★开关·主判据): **VD/TC/RR 三信封全转** · 未登记 ⇒ false（fail-closed）" (
    (Resolve-D7HardReject -Tag 'VERDICT') -eq $true -and
    (Resolve-D7HardReject -Tag 'CONTRACT') -eq $true -and
    (Resolve-D7HardReject -Tag 'RUNREPORT') -eq $true -and  # ★ 2026-10-13 晚「另起一件」：已转
    (Resolve-D7HardReject -Tag 'NOPE') -eq $false)
Assert-True "b3㊿(★接线): 两处 review 写出点**各恰一处**硬拒检查（VD）· TC 拒派发 call-site 恰一处 · 且恒 return 3" (
    ([regex]::Matches($content, [regex]::Escape("Resolve-D7HardReject -Tag 'VERDICT'")).Count -eq 2) -and
    ([regex]::Matches($content, [regex]::Escape('Write-Host "D7_VERDICT_REJECT_HARD:')).Count -eq 2) -and
    ([regex]::Matches($content, [regex]::Escape("`$d7g['VERDICT.envelope'] -eq 1")).Count -eq 2) -and
    # ★ 2026-10-13 晚（P0 尾款）：TC 的"拒派发" call-site（恰一处，P0 块内）
    ([regex]::Matches($content, [regex]::Escape("Resolve-D7HardReject -Tag 'CONTRACT'")).Count -eq 1) -and
    ([regex]::Matches($content, [regex]::Escape('D7_CONTRACT_REJECT_HARD:')).Count -eq 1) -and
    ([regex]::Matches($content, [regex]::Escape("`$d7t['CONTRACT.envelope'] -eq 1")).Count -eq 1) -and
    # ★ 2026-10-13 晚：RR 的"拒收"call-site（**主/备两路**各一处 ⇒ 共 2；落点均在 `.agent-run.json` 写盘之前）
    ([regex]::Matches($content, [regex]::Escape("Resolve-D7HardReject -Tag 'RUNREPORT'")).Count -eq 2) -and
    ([regex]::Matches($content, [regex]::Escape('D7_RUNREPORT_REJECT_HARD:')).Count -eq 2) -and
    ([regex]::Matches($content, [regex]::Escape("`$d7t['RUNREPORT.envelope'] -eq 1")).Count -eq 2) -and
    # 顺序承重：RR 检查必在写盘之前（两路各一；用 RR 报数落点作锚）
    (@([regex]::Matches($content, [regex]::Escape("if (`$d7t.Count -gt 0) { `$run['d7_guard'] = `$d7t }"))).Count -eq 2) -and
    ([regex]::Matches($content, [regex]::Escape("Resolve-D7HardReject -Tag 'RUNREPORT'")).Count -le
     [regex]::Matches($content, [regex]::Escape("Set-Content (Join-Path `$runDir '.agent-run.json')")).Count))
$gd = [regex]::Matches($content, [regex]::Escape('Get-D7Adjudication -L1Section'))
$hr = [regex]::Matches($content, [regex]::Escape("Resolve-D7HardReject -Tag 'VERDICT'"))
$sc = [regex]::Matches($content, [regex]::Escape('Set-Content $reviewPath'))
Assert-True "b3-51(★顺序承重: 拒收=不写盘): 两处检查都在各自 Get-D7Adjudication **之后**、写盘 **之前**" (
    ($gd.Count -eq 2) -and ($hr.Count -eq 2) -and ($sc.Count -eq 2) -and
    ($hr[0].Index -gt $gd[0].Index) -and ($hr[1].Index -gt $gd[1].Index) -and
    ($sc[0].Index -gt $hr[0].Index) -and ($sc[1].Index -gt $hr[1].Index))
# ★ 先验红·同源对照：① 恒 false 桩在 VD 上必须**当场为假**（证 ㊾ 非恒真）；
#   ② 把"检查放到写盘之后"的样本上，51 的顺序判据必须为假（证 51 真的在看顺序）。
$stubNoHard = { param($t) $false }
$badOrder = "Set-Content `$reviewPath`nif ((Resolve-D7HardReject -Tag 'VERDICT')) { return 3 }"
$bSc = [regex]::Matches($badOrder, [regex]::Escape('Set-Content $reviewPath'))[0].Index
$bHr = [regex]::Matches($badOrder, [regex]::Escape("Resolve-D7HardReject -Tag 'VERDICT'"))[0].Index
Assert-True "b3-52(先验红·同源对照): 恒 false 桩 ⇒ 非真；且**写盘在前**样本上 51 的顺序判据为假" (
    ((& $stubNoHard 'VERDICT') -eq $false) -and ((Resolve-D7HardReject -Tag 'VERDICT') -eq $true) -and
    (-not ($bSc -gt $bHr)))

# ══ O-141 P0（2026-10-05）：`split` 派发计划 —— **首个真跑覆盖**（此前 split 零覆盖）══
#   被测 = `Get-SplitDispatchPlan`（纯函数 · 由文件头「提取全部函数定义」自动载入 ⇒ 本组是**真调用**）。
#   钉三件：① 容量 = 站 × 腿（**"腿"真的乘进去**，用**同源对照**证非恒真）· ② 片→站映射走 `.Count`
#   （★ 回归：本次修掉的**静默错位** = 旧代码里字面量 `% 3`）· ③ 边界不崩（空池 / 0 片 / legs<1 归一）。
$sp2 = Get-SplitDispatchPlan -Width 2 -StationPool @('A','B','C') -LegsPerStation 1
Assert-True "O141-split①: 2 片/3 站/1 腿 ⇒ ok、容量 3、映射 A,B" (
    $sp2.ok -and ($sp2.capacity -eq 3) -and (($sp2.assignments -join ',') -eq 'A,B'))

$sp3 = Get-SplitDispatchPlan -Width 3 -StationPool @('A','B','C') -LegsPerStation 1
Assert-True "O141-split②: 3 片/3 站 ⇒ ok（恰好满 ⇒ 边界含等号）" (
    $sp3.ok -and (($sp3.assignments -join ',') -eq 'A,B,C'))

# ★ 先验红·同源对照：**同一个 4 片输入**，只改 legs ⇒ ok 必须翻转（证"腿"真进了容量、① 非恒真）
$sp4a = Get-SplitDispatchPlan -Width 4 -StationPool @('A','B','C') -LegsPerStation 1
$sp4b = Get-SplitDispatchPlan -Width 4 -StationPool @('A','B','C') -LegsPerStation 2
Assert-True "O141-split③(先验红·同源对照): 4 片/3 站/legs=1 ⇒ **not ok**（容量 3）" (
    (-not $sp4a.ok) -and ($sp4a.capacity -eq 3))
Assert-True "O141-split④: 同 4 片/legs=2 ⇒ ok、容量 6（腿乘进去了 ⇒ ③ 非恒真）" (
    $sp4b.ok -and ($sp4b.capacity -eq 6))

# ★★ 回归（本次修掉的静默错位）：**池缩到 2 站** ⇒ 4 片映射必须 A,B,A,B（走 .Count，不是字面量 3）
$sp2b = Get-SplitDispatchPlan -Width 4 -StationPool @('A','B') -LegsPerStation 1
Assert-True "O141-split⑤(回归): 池=2 站 ⇒ 4 片映射 A,B,A,B（**不得**按字面量 3 错位）" (
    (($sp2b.assignments -join ',') -eq 'A,B,A,B') -and ($sp2b.capacity -eq 2))

# 边界三例：空池 / 0 片 / legs<1 归一 —— 均不得崩、且语义正确
$spE = Get-SplitDispatchPlan -Width 2 -StationPool @() -LegsPerStation 1
Assert-True "O141-split⑥(边界): 空池 ⇒ not ok、容量 0、不崩" (
    (-not $spE.ok) -and ($spE.capacity -eq 0) -and (@($spE.assignments).Count -eq 0))
$spZ = Get-SplitDispatchPlan -Width 0 -StationPool @('A','B','C') -LegsPerStation 1
Assert-True "O141-split⑦(边界): 0 片 ⇒ ok、映射为空" (
    $spZ.ok -and (@($spZ.assignments).Count -eq 0))
$spN = Get-SplitDispatchPlan -Width 3 -StationPool @('A','B','C') -LegsPerStation 0
Assert-True "O141-split⑧(边界): legs=0 ⇒ 归一为 1（容量 3、3 片 ok）" (
    $spN.ok -and ($spN.capacity -eq 3))

# ★ 结构性护栏（防回退）：`Invoke-SplitTask` 内**不得**再出现字面量取模 `% 3`
$splitFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-SplitTask' }, $true))
Assert-True "O141-split⑨(结构): Invoke-SplitTask 内无字面「% 3」（映射必须经 Get-SplitDispatchPlan）" (
    ($splitFn.Count -eq 1) -and (-not ($splitFn[0].Extent.Text -match '%\s*3')))

# ══ O-147 乙+丙（2026-10-20）：出网档**候选站排序** —— 依据 = 本地按站计数；读不到 ⇒ fail-closed 轮转 ══
#   被测 = `Get-EgressStationCandidates`（纯函数 ⇒ 本组是**真调用**）。
#   钉三件：① 依据真进排序（用**同源对照**证非恒真）· ② fail-closed 退回**按站轮转**（**不退回只吃 B**）·
#   ③ 边界（空站池 ⇒ @() · 缺键 ⇒ 判不了 ⇒ 退回轮转）。
$ec1 = Get-EgressStationCandidates -Stations @('A','B','C') -Counts @{A=0;B=5;C=2}
Assert-True "O147-egress①(按计数排): 计数 0/5/2 ⇒ 序 A,C,B（**用得少在前**）" (
    (($ec1 -join ',') -eq 'A,C,B'))
$ecSwap = Get-EgressStationCandidates -Stations @('A','B','C') -Counts @{A=5;B=0;C=2}
Assert-True "O147-egress②(先验红·同源对照): 同一组站、**只换计数** ⇒ 序必须翻转（① 非恒真）" (
    ((($ecSwap -join ',') -eq 'B,C,A') -and (($ec1 -join ',') -ne ($ecSwap -join ','))))
$ec2 = Get-EgressStationCandidates -Stations @('A','B','C') -Counts @{A=3;B=3;C=3}
Assert-True "O147-egress③(并列稳定): 三站同计数 ⇒ 保持站池稳定序 A,B,C（不额外轮转）" (
    (($ec2 -join ',') -eq 'A,B,C'))
$ec3 = Get-EgressStationCandidates -Stations @('A','B','C') -Counts $null -LastUsed 'B'
Assert-True "O147-egress④(fail-closed): 计数读不到 ⇒ **按站轮转**、从 B 之后起 = C,A,B（**绝不退回只吃 B**）" (
    (($ec3 -join ',') -eq 'C,A,B'))
Assert-True "O147-egress⑤(同源对照): ④ 的首选 ≠ B（证「不退回只吃 B」非恒真）" (
    ($ec3[0] -ne 'B'))
$ec5 = Get-EgressStationCandidates -Stations @('A','B','C') -Counts @{A=0;B=1}
Assert-True "O147-egress⑥(fail-closed·缺键): 缺一个站的计数 ⇒ **判不了** ⇒ 退回轮转（不得按半个计数排）" (
    (($ec5 -join ',') -eq 'A,B,C'))
$ec4 = Get-EgressStationCandidates -Stations @() -Counts @{A=0}
Assert-True "O147-egress⑦(边界): 空站池 ⇒ @()（无候选 ⇒ 调用方须 fail-closed，不得本地代跑）" (
    (@($ec4).Count -eq 0))

# 状态件**真跑**（写在系统 TEMP，**不落仓**）：⑧ round-trip · ⑨ 该件喂排序 · ⑩ 缺件 fail-closed
$esPath = Join-Path $env:TEMP ('egress_st_' + [guid]::NewGuid().ToString('N') + '.json')
try {
    $null = Write-EgressStationPick -Station 'C' -Path $esPath
    $null = Write-EgressStationPick -Station 'C' -Path $esPath
    $null = Write-EgressStationPick -Station 'A' -Path $esPath
    $esSt = Read-EgressStationState -Path $esPath
    Assert-True "O147-egress⑧(状态件 round-trip): C×2 + A×1 ⇒ **全站键齐**(C=2/A=1/B=0)、last_used=A" (
        ($esSt -and ([int]$esSt.counts['C'] -eq 2) -and ([int]$esSt.counts['A'] -eq 1) -and
         ([int]$esSt.counts['B'] -eq 0) -and ($esSt.last_used -eq 'A')))
    Assert-True "O147-egress⑨(状态件 ⇒ 喂排序): 该 counts（B 最少）⇒ 候选首站 = B（依据真的接上了）" (
        (((Get-EgressStationCandidates -Stations @($Script:STATION_POOL) -Counts $esSt.counts) -join ',') -eq 'B,A,C'))
    Assert-True "O147-egress⑩(fail-closed): 不存在的状态件 ⇒ `$null（判不了 ⇒ 调用方退轮转，**绝不只吃 B**）" (
        ($null -eq (Read-EgressStationState -Path ($esPath + '.nope'))))
} finally { Remove-Item -Force -ErrorAction SilentlyContinue $esPath }

# ⑪ 唯一清单一处表达：清单里每个别名都**必须**在**真 ROUTE_TABLE** 里且**都是出网**
$multiMissing = @($Script:EGRESS_MULTI_ALIASES | Where-Object { -not $Script:ROUTE_TABLE.ContainsKey($_) })
$multiNonEgress = @($Script:EGRESS_MULTI_ALIASES | Where-Object {
    $Script:ROUTE_TABLE.ContainsKey($_) -and ([string]$Script:ROUTE_TABLE[$_]['id']) -notlike 'openrouter/*' })
Assert-True "O147-egress⑪(清单一致性): EGRESS_MULTI_ALIASES 每个别名都在真表里、且都是出网" (
    (($multiMissing.Count -eq 0) -and ($multiNonEgress.Count -eq 0) -and (@($Script:EGRESS_MULTI_ALIASES).Count -ge 1)))

# ⑫ 结构护栏：`Invoke-Task` 内**必须真调**该函数（防"函数在、没人用"；同 O141-split⑨ 路子）
$itFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Task' }, $true))
$ecCall = @($itFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'Get-EgressStationCandidates') }, $true))
Assert-True "O147-egress⑫(结构): Invoke-Task 内**真的调** Get-EgressStationCandidates（接线不得被摘掉）" (
    ($itFn.Count -eq 1) -and ($ecCall.Count -eq 1))

# ══ X1 甲（2026-10-20 · 用户裁「按建议方案执行 R4 和 X1 的裁定与落地」）═════════════════════
#   `EGRESS_PICK` 的 **run 级留痕**：段形状（真调用 `New-EgressPick`）+ **注入点相对写盘点的位置**。
#   ★★ 为什么位置**必须用 AST 判**、不许用文本匹配：本仓"文本判据被注释骗"已发生多次（★ **本批就现场
#     踩到一次** —— 我在注释里写了 `Resolve-D7Hosts -Station`，b3⑬ 的**字符串计数** 2→3 **当场红**）
#     ⇒ 只有 AST 能回答"**真的**有一条把键写进 `$run` 的语句，且它在**真的**写盘语句之前"。
$ep1 = New-EgressPick -Alias 'ultra' -RouteStation 'B' -Chosen 'A' -Candidates @('A','B','C') -Basis 'fail-closed-rotation'
Assert-True "X1-egress⑬(形状 · X1′=甲 全量): 五键齐 + 键序 == alias,basis,candidates,chosen,route_station" (
    ((@($ep1.Keys) -join ',') -eq 'alias,basis,candidates,chosen,route_station'))
Assert-True "X1-egress⑭(值直通): alias/route_station/chosen/basis 原样 + candidates 实名数组" (
    ($ep1.alias -eq 'ultra') -and ($ep1.route_station -eq 'B') -and ($ep1.chosen -eq 'A') -and
    ($ep1.basis -eq 'fail-closed-rotation') -and ((@($ep1.candidates) -join ',') -eq 'A,B,C'))
$ep2 = New-EgressPick -Alias 'ultra' -RouteStation 'B' -Chosen 'B' -Candidates @('B','C','A') -Basis 'local-count'
Assert-True "X1-egress⑮(先验红·同源对照): 同一别名、**只换依据** ⇒ basis 与 chosen **必须不同**（⑭ 非恒真）" (
    ($ep2.basis -ne $ep1.basis) -and ($ep2.chosen -ne $ep1.chosen))
$ep3 = New-EgressPick -Alias 'x' -RouteStation 'A' -Chosen '' -Candidates @($null, '', 'A') -Basis 'b'
Assert-True "X1-egress⑯(边界): 候选里的 `$null`/空串被剔除（只留实名站）；空候选 ⇒ 空数组" (
    ((@($ep3.candidates) -join ',') -eq 'A') -and
    (@((New-EgressPick -Alias 'x' -Chosen '' -Candidates @()).candidates).Count -eq 0))

# ★★ 主判据：**两处写点各判一次** —— "注入段 < 写盘"（AST 取位置）
$epInjNodes = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq "`$run['egress_pick']" }, $true))
$epWrtNodes = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and
    ($n.GetCommandName() -eq 'Set-Content') -and ($n.Extent.Text -match 'agent-run\.json') }, $true))
Assert-True "X1-egress⑰(★两处写点 + 顺序承重): 注入段**恰 2 处**(主路 + claude 备路) · 写盘恰 2 处 · 每处都 **注入 < 写盘**" (
    ($epInjNodes.Count -eq 2) -and ($epWrtNodes.Count -eq 2) -and
    ($epInjNodes[0].Extent.StartOffset -lt $epWrtNodes[0].Extent.StartOffset) -and
    ($epInjNodes[1].Extent.StartOffset -lt $epWrtNodes[1].Extent.StartOffset))
Assert-True "X1-egress⑱(★防「只落一处」): 注入点分处文件两端(主路在前、备路在后) ⇒ 不是同一处被数两遍" (
    ($epInjNodes[0].Extent.StartOffset -lt $epInjNodes[1].Extent.StartOffset) -and
    ($epWrtNodes[0].Extent.StartOffset -lt $epWrtNodes[1].Extent.StartOffset))

# ★ 先验红·同源对照：**错顺序**样本（注入挪到写盘**之后**）⇒ 同一条判据必须为假
$epBad = "`$run | ConvertTo-Json -Depth 6 | Set-Content (Join-Path `$runDir '.agent-run.json')`nif (`$egressPick) { `$run['egress_pick'] = `$egressPick }"
$epbTok = $null; $epbErr = $null
$epbAst = [System.Management.Automation.Language.Parser]::ParseInput($epBad, [ref]$epbTok, [ref]$epbErr)
$epbInj = @($epbAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq "`$run['egress_pick']" }, $true))
$epbWrt = @($epbAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and
    ($n.GetCommandName() -eq 'Set-Content') -and ($n.Extent.Text -match 'agent-run\.json') }, $true))
Assert-True "X1-egress⑲(先验红·同源对照): **写盘后**才注入的样本上「注入 < 写盘」为假 ⇒ ⑰ 非恒真" (
    ($epbInj.Count -eq 1) -and ($epbWrt.Count -eq 1) -and
    -not ($epbInj[0].Extent.StartOffset -lt $epbWrt[0].Extent.StartOffset))

# ⑳ 结构护栏：`Invoke-Task` / `Invoke-Task-Claude` 内**各恰一处**调 `New-EgressPick`（防"函数在、没人用"）
$epCallTask = @($itFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'New-EgressPick') }, $true))
$qFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Task-Claude' }, $true))
$epCallClaude = @($qFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'New-EgressPick') }, $true))
Assert-True "X1-egress⑳(结构): 主路与备路**各**恰一处调 New-EgressPick（接线不得被摘掉）" (
    ($qFn.Count -eq 1) -and ($epCallTask.Count -eq 1) -and ($epCallClaude.Count -eq 1))

# ══ R7（2026-10-20 · 用户裁「(a)=(a-1) 端到端连通探针 · (b)=(b-1) 保持人工」）═════════════════
#   默认出网档：「候选首站当前出不了网 ⇒ 降级到 B + 留痕」（设计稿 §8；边界四条照 §3-C）。
#   ★★ 本组**承重的判据全在结构面（AST）** —— 形状类断言**单独不承重**（纯函数本来就能过）；
#     真正要防的是本仓头号形态："**函数在、没人用** / 用了却**不在唯一点** / 注入了却**写在写盘之后**"。
$ed1 = New-EgressDegrade -Alias 'ultra' -From 'A' -To 'B' -BaseBasis 'local-count' -Reason 'probe-failed' -Probe '000'
Assert-True "R7-degrade①(形状): 六键齐 + 键序 == alias,base_basis,from,probe,reason,to" (
    ((@($ed1.Keys) -join ',') -eq 'alias,base_basis,from,probe,reason,to'))
Assert-True "R7-degrade②(值直通 · 不加工成结论): alias/from/to/依据/原因 原样；probe 保持**原始读数**" (
    ($ed1.alias -eq 'ultra') -and ($ed1.from -eq 'A') -and ($ed1.to -eq 'B') -and
    ($ed1.base_basis -eq 'local-count') -and ($ed1.reason -eq 'probe-failed') -and ($ed1.probe -eq '000'))
$ed2 = New-EgressDegrade -Alias 'ultra' -From 'C' -To 'B' -BaseBasis 'fail-closed-rotation' -Reason 'probe-failed' -Probe 'TIMEOUT(8s)'
Assert-True "R7-degrade③(先验红·同源对照): 同一别名、**只换** from/依据/读数 ⇒ 三值必须不同（② 非恒真）" (
    ($ed2.from -ne $ed1.from) -and ($ed2.base_basis -ne $ed1.base_basis) -and ($ed2.probe -ne $ed1.probe))

# ④ 结构：`Invoke-Task` 内**真的调**探针（防"函数在、没人用"；同 O147-egress⑫ 路子）
$orCall = @($itFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and
    ($n.GetCommandName() -eq 'Test-StationOpenRouterEgressReady') }, $true))
Assert-True "R7-degrade④(结构): Invoke-Task 内**恰一处**调出网探针（接线不得被摘掉）" (
    ($itFn.Count -eq 1) -and ($orCall.Count -eq 1))
# ⑤ 结构 · 边界 (ii)：探针调用点**必须落在「默认出网档」那一块内**（不进 pin 路 ⇒ 降级不外溢）
$emIf = @($itFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.IfStatementAst] -and
    ($n.Extent.Text -match 'EGRESS_MULTI_ALIASES\s+-contains') }, $true)) | Select-Object -First 1
Assert-True "R7-degrade⑤(结构 · 边界(ii)): 探针调用点落在 if(EGRESS_MULTI_ALIASES -contains `$m) 块内" (
    ($orCall.Count -eq 1) -and ($null -ne $emIf) -and
    ($orCall[0].Extent.StartOffset -gt $emIf.Extent.StartOffset) -and
    ($orCall[0].Extent.StartOffset -lt $emIf.Extent.EndOffset))
# ⑥ 结构 · 边界 (iv)：降级段**只在同一块内建一次**，且 `-To` 是**字符串字面量 'B'**（固定目标落在**调用方**）
#   ⚠⚠ 本批踩到的形状坑（记下来防下次再撞）：**命令实参的元素是 `CommandParameterAst`、不是 `ParameterAst`**
#     —— 后者是 **`param()` 块**的东西 ⇒ 用 `ParameterAst` 取 `-To` **一个都取不到**（本夹具第一版就这么假红了一次）。
#     且 `-To 'B'` 是**空格分隔**形式 ⇒ 实参 = `-To` 那个元素的**下一个** `CommandElement`（不是 `.Argument`）。
$edCall = @($itFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and
    ($n.GetCommandName() -eq 'New-EgressDegrade') }, $true))
$edToEl = $null
if ($edCall.Count -eq 1) {
    $edEls = @($edCall[0].CommandElements)
    for ($i = 0; $i -lt $edEls.Count; $i++) {
        if (($edEls[$i] -is [System.Management.Automation.Language.CommandParameterAst]) -and
            ($edEls[$i].ParameterName -eq 'To') -and ($i + 1 -lt $edEls.Count)) { $edToEl = $edEls[$i + 1] }
    }
}
Assert-True "R7-degrade⑥(结构 · 边界(iv)): 恰一处建降级段 · 落在同一 if 块内 · `-To` 是字面量 'B'（不走候选序）" (
    ($edCall.Count -eq 1) -and ($null -ne $emIf) -and
    ($edCall[0].Extent.StartOffset -gt $emIf.Extent.StartOffset) -and
    ($edCall[0].Extent.StartOffset -lt $emIf.Extent.EndOffset) -and
    ($null -ne $edToEl) -and
    ($edToEl -is [System.Management.Automation.Language.StringConstantExpressionAst]) -and
    ($edToEl.Value -eq 'B'))
# ⑥b 先验红·同源对照：**取项改成候选序**（`-To $cand[1]`）的样本 ⇒ 同一条取法**取不到字面量** ⇒ ⑥ 非恒真
$edToBadSrc = '$d = New-EgressDegrade -Alias ultra -From A -To $cand[1] -BaseBasis b -Reason r -Probe p'
$edtTok = $null; $edtErr = $null
$edtAst = [System.Management.Automation.Language.Parser]::ParseInput($edToBadSrc, [ref]$edtTok, [ref]$edtErr)
$edtEl = $null
foreach ($edtCmd in @($edtAst.FindAll({ param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and
        ($n.GetCommandName() -eq 'New-EgressDegrade') }, $true))) {
    $edtEls = @($edtCmd.CommandElements)
    for ($i = 0; $i -lt $edtEls.Count; $i++) {
        if (($edtEls[$i] -is [System.Management.Automation.Language.CommandParameterAst]) -and
            ($edtEls[$i].ParameterName -eq 'To') -and ($i + 1 -lt $edtEls.Count)) { $edtEl = $edtEls[$i + 1] }
    }
}
Assert-True "R7-degrade⑥b(先验红·同源对照): `-To` 走候选序的样本上「是字面量 'B'」为假 ⇒ ⑥ 非恒真" (
    ($null -ne $edtEl) -and
    -not ($edtEl -is [System.Management.Automation.Language.StringConstantExpressionAst]))

# ⑦ 结构 · 承重：`$run['egress_degrade']` 的**注入 < 写盘**（同 X1-egress⑰ 判法；AST 取位置）
$edInjNodes = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq "`$run['egress_degrade']" }, $true))
$edWrtNodes = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and
    ($n.GetCommandName() -eq 'Set-Content') -and ($n.Extent.Text -match 'agent-run\.json') }, $true))
Assert-True "R7-degrade⑦(★顺序承重): 降级段**恰 1 处**注入（只走 opencode 主路）· 写盘恰 2 处 · **注入 < 主路写盘**" (
    ($edInjNodes.Count -eq 1) -and ($edWrtNodes.Count -eq 2) -and
    ($edInjNodes[0].Extent.StartOffset -lt $edWrtNodes[0].Extent.StartOffset))
# ⑧ 先验红·同源对照：**写盘之后**才注入的样本 ⇒ ⑦ 的同一判据必须为假
$edBad = "`$run | ConvertTo-Json -Depth 6 | Set-Content (Join-Path `$runDir '.agent-run.json')`nif (`$egressDegrade) { `$run['egress_degrade'] = `$egressDegrade }"
$edbTok = $null; $edbErr = $null
$edbAst = [System.Management.Automation.Language.Parser]::ParseInput($edBad, [ref]$edbTok, [ref]$edbErr)
$edbInj = @($edbAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq "`$run['egress_degrade']" }, $true))
$edbWrt = @($edbAst.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and
    ($n.GetCommandName() -eq 'Set-Content') -and ($n.Extent.Text -match 'agent-run\.json') }, $true))
Assert-True "R7-degrade⑧(先验红·同源对照): 写盘后才注入的样本上「注入 < 写盘」为假 ⇒ ⑦ 非恒真" (
    ($edbInj.Count -eq 1) -and ($edbWrt.Count -eq 1) -and
    -not ($edbInj[0].Extent.StartOffset -lt $edbWrt[0].Extent.StartOffset))
# ⑨ 结构：探针函数**存在且是 ssh 探针**（防"空壳/纯函数冒充"：它必须真的走 `Invoke-CappedSsh` ⇒ 有整体墙钟）
$orFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $n.Name -eq 'Test-StationOpenRouterEgressReady' }, $true))
$orSsh = @()
if ($orFn.Count -eq 1) {
    $orSsh = @($orFn[0].FindAll({ param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and
        ($n.GetCommandName() -eq 'Invoke-CappedSsh') }, $true))
}
Assert-True "R7-degrade⑨(结构): 探针函数恰 1 处定义，且**真的**走 Invoke-CappedSsh（有墙钟；不是空壳）" (
    ($orFn.Count -eq 1) -and ($orSsh.Count -ge 1))

# ══ O-141 P1（2026-10-13 · `CONCLUSION #6` 兑现）：跨片 join —— 声明式主体 + fail-closed ══════════
#   语义真值 = 结论契约 §6.2（五条定案）；载体 = 【选项①】（卡面声明，非产物自述）—— 映射见契约 §6.3。
#   ⚠ 本组 = **真调用**（两个纯函数由文件头"提取全部函数定义"自动载入）；接线面另以源文本形态钉住。
$e1 = Expand-DecomposeSubject 'subject=路由层 | 分析 router 数据流'
Assert-True "O141-join①(解析): subject=<X> | <task> ⇒ 两段正确切开" (
    ($e1.subject -eq '路由层') -and ($e1.task -eq '分析 router 数据流'))
$e2 = Expand-DecomposeSubject '分析日志格式'
Assert-True "O141-join②(附加式): 无前缀 ⇒ subject 为空、task 保留原文（**不推断**）" (
    ($e2.subject -eq '') -and ($e2.task -eq '分析日志格式'))
Assert-True "O141-join③(先验红·同源对照): 两条输入产出不同 ⇒ ① 非恒真（恒量桩会两值同）" (
    ($e1.subject -ne $e2.subject) -and ($e1.task -ne $e2.task))
$j1 = Resolve-SplitJoin -Shards @(
    @{ idx = 1; station = 'A'; rc = 0; subject = '路由层' },
    @{ idx = 2; station = 'B'; rc = 0; subject = '缓存层' })
Assert-True "O141-join④: 主体各异 ⇒ 无同主体组 · status=ok · declared=2（**不发明"冲突"**）" (
    ($j1.status -eq 'ok') -and ($j1.declared -eq 2) -and (@($j1.same_subject_groups).Count -eq 0))
$j2 = Resolve-SplitJoin -Shards @(
    @{ idx = 1; station = 'A'; rc = 0; subject = '路由层' },
    @{ idx = 2; station = 'B'; rc = 0; subject = '路由层' })
Assert-True "O141-join⑤(★主判据): 同主体 ×2 ⇒ **同主体组报出**（潜在冲突，只报不裁）" (
    (@($j2.same_subject_groups).Count -eq 1) -and ($j2.same_subject_groups[0].subject -eq '路由层') -and
    ((@($j2.same_subject_groups[0].shards) -join ',') -eq '1,2'))
$j3 = Resolve-SplitJoin -Shards @(
    @{ idx = 1; station = 'A'; rc = 0; subject = '路由层' },
    @{ idx = 2; station = 'B'; rc = 0; subject = '' })
Assert-True "O141-join⑥(★fail-closed 不变量): 有未声明 ⇒ status='undeclared'（**绝不许当作「无冲突」**）" (
    ($j3.status -eq 'undeclared') -and ($j3.undeclared_count -eq 1) -and
    ((@($j3.undeclared) | Select-Object -First 1) -eq '#2@B'))
$stubJoinOk = { param($x) 'ok' }
Assert-True "O141-join⑦(先验红·同源对照): 恒 ok 桩在 ⑥ 的输入上**必为假** ⇒ fail-closed 判据有对象" (
    ((& $stubJoinOk $j3) -eq 'ok') -and ($j3.status -eq 'undeclared'))
Assert-True "O141-join⑧(接线·主控侧): SPLIT_JOIN 恰一处打印 + join.json 恰一处写盘 + Resolve-SplitJoin 恰一处真调用" (
    ([regex]::Matches($content, [regex]::Escape('Write-Host $jline')).Count -eq 1) -and
    ([regex]::Matches($content, [regex]::Escape("Join-Path `$mergedDir 'join.json'")).Count -eq 1) -and
    ([regex]::Matches($content, [regex]::Escape('$join = Resolve-SplitJoin -Shards $joinRows')).Count -eq 1) -and
    $content.Contains('SPLIT_JOIN: n='))
Assert-True "O141-join⑨(接线·片卡声明): 分片卡生成处用了 Expand-DecomposeSubject（恰一处）且 subject 落进片卡文本" (
    ([regex]::Matches($content, [regex]::Escape('$shardSpec = Expand-DecomposeSubject $shardBody')).Count -eq 1) -and
    $content.Contains('声明主体（subject）=「'))

# ══ 2026-10-16（方案 `a`）：分片依赖声明 `needs=` —— 解析扩展 + 完整性校验 + **接线顺序** ═══════════
#   验证 §5.0 的"离线层"；"真跑层"见设计与实施方案 §5（另批真派发）。
$n1 = Expand-DecomposeSubject 'subject=路由层 | needs=缓存层 | 分析 router 数据流'
Assert-True "NEEDS①(解析): subject=/needs= 两前缀 ⇒ 三段正确切开" (
    ($n1.subject -eq '路由层') -and ((@($n1.needs) -join ',') -eq '缓存层') -and ($n1.task -eq '分析 router 数据流'))
$n2 = Expand-DecomposeSubject 'needs=缓存层 | 只写 needs 不写 subject'
Assert-True "NEEDS②(解析·附加式): 只带 needs ⇒ subject 空、needs 有值、task 保留原文" (
    ($n2.subject -eq '') -and ((@($n2.needs) -join ',') -eq '缓存层') -and ($n2.task -eq '只写 needs 不写 subject'))
$n3 = Expand-DecomposeSubject 'subject=路由层 | 分析 router 数据流'
Assert-True "★NEEDS③(向后兼容·逐字): 旧 `subject=X | task` ⇒ subject/task 与旧实现逐字相同 · needs 空" (
    ($n3.subject -eq '路由层') -and ($n3.task -eq '分析 router 数据流') -and (@($n3.needs).Count -eq 0))
$n4 = Expand-DecomposeSubject '分析日志格式'
Assert-True "★NEEDS④(向后兼容·逐字): 裸字符串 ⇒ subject 空 · task 原文 · needs 空" (
    ($n4.subject -eq '') -and ($n4.task -eq '分析日志格式') -and (@($n4.needs).Count -eq 0))
$n5 = Expand-DecomposeSubject 'subject=A | subject=B | 任务'
Assert-True "★NEEDS⑤(向后兼容·同键只解析一次): 第二个 `subject=` 归 task（保旧语义）" (
    ($n5.subject -eq 'A') -and ($n5.task -eq 'subject=B | 任务'))
$n6 = Expand-DecomposeSubject 'subject=A | A | B'
Assert-True "★NEEDS⑥(向后兼容·task 含裸 `|`): task 里的 `|` 不失真（旧行为保留）" (
    ($n6.subject -eq 'A') -and ($n6.task -eq 'A | B'))

$k0 = Resolve-SplitNeeds -Decls @(
    @{ idx = 1; station = 'A'; subject = '路由层'; needs = @() },
    @{ idx = 2; station = 'B'; subject = '缓存层'; needs = @('路由层') })
Assert-True "NEEDS⑦(校验·正例): 引用可达 ⇒ ok · with_needs=1 · 恰一条边" (
    ($k0.ok) -and ($k0.n_with_needs -eq 1) -and (@($k0.edges).Count -eq 1) -and ($k0.status -eq 'ok'))
$k1 = Resolve-SplitNeeds -Decls @(
    @{ idx = 1; station = 'A'; subject = '路由层'; needs = @() },
    @{ idx = 2; station = 'B'; subject = '缓存层'; needs = @('不存在的主体') })
Assert-True "NEEDS⑧(校验·★反例 悬空): 引用未声明主体 ⇒ !ok · dangling 恰 1" (
    (-not $k1.ok) -and (@($k1.dangling).Count -eq 1) -and ($k1.status -eq 'bad'))
$k2 = Resolve-SplitNeeds -Decls @(
    @{ idx = 1; station = 'A'; subject = '路由层'; needs = @('路由层') },
    @{ idx = 2; station = 'B'; subject = '缓存层'; needs = @() })
Assert-True "NEEDS⑨(校验·★反例 自指): needs 指自己 ⇒ !ok · selfref 恰 1" (
    (-not $k2.ok) -and (@($k2.selfref).Count -eq 1))
$k3 = Resolve-SplitNeeds -Decls @(
    @{ idx = 1; station = 'A'; subject = 'A'; needs = @('B') },
    @{ idx = 2; station = 'B'; subject = 'B'; needs = @('A') })
Assert-True "NEEDS⑩(校验·★反例 环): A→B→A ⇒ !ok · cycle 非空" (
    (-not $k3.ok) -and (@($k3.cycle).Count -ge 1))
$k4 = Resolve-SplitNeeds -Decls @(
    @{ idx = 1; station = 'A'; subject = '同'; needs = @() },
    @{ idx = 2; station = 'B'; subject = '同'; needs = @() },
    @{ idx = 3; station = 'C'; subject = 'X'; needs = @('同') })
Assert-True "NEEDS⑪(校验·★反例 歧义): 被引用主体由两片声明 ⇒ !ok · ambiguous 恰 1（与 join「只报出」立场不同）" (
    (-not $k4.ok) -and (@($k4.ambiguous).Count -eq 1))
$stubNeedsOk = { param($x) @{ ok = $true } }
Assert-True "★NEEDS⑫(先验红·同源对照): 恒 ok 桩在 ⑧ 的输入上为真 ⇒ 真判据能判红、绝不恒真" (
    ((& $stubNeedsOk $k1).ok) -and (-not $k1.ok))
Assert-True "NEEDS⑬(接线): 校验调用在 · 打印 SPLIT_NEEDS · join.json 增记 needs_graph 且标『派生非真值』" (
    ([regex]::Matches($content, [regex]::Escape('$needChk = Resolve-SplitNeeds -Decls $decls')).Count -eq 1) -and
    $content.Contains('SPLIT_NEEDS: n=') -and $content.Contains("`$join['needs_graph']") -and
    $content.Contains('派生非真值'))
Assert-True "★NEEDS⑭(接线·★顺序不变量): `needs` 校验 **早于** 首个 `Start-Process`（最便宜的失败点）" (
    ($content.IndexOf('$needChk = Resolve-SplitNeeds -Decls $decls') -ge 0) -and
    ($content.IndexOf('$needChk = Resolve-SplitNeeds -Decls $decls') -lt $content.IndexOf('Start-Process -FilePath $pshell')))
Assert-True "★NEEDS⑮(接线·★前缀不落片正文): 片卡任务取自**已剥前缀**的 `$shardSpec.task`（承吃狗粮复审 a-prefix）" (
    $content.Contains('$shardTask = if ($shardSpec.task) { $shardSpec.task } else { $shardBody }') -and
    (-not $content.Contains('$shardTask = $shardBody')))

# ══ 2026-10-16（`O-161` · 真跑当场抓到的回归）：`split` 子进程的 REPO_ROOT 在注册表数据化后失效 ══════
#   根因：子进程 BOM 副本落在 TEMP ⇒ `$PSScriptRoot` 不在 `ops\station-bin` ⇒ 算不出 REPO_ROOT ⇒
#        载 `$Script:PROJECTS` 得空表（fail-closed）⇒ 子进程 `unknown/missing project ... (registered: )`。
#   修法：父进程经 env 传根（`Start-Process` 继承 env），子进程 INIT **优先**取它（⚠ 无 env ⇒ 逐字回退旧算法）。
Assert-True "O161①(父侧接线): `Invoke-SplitTask` 在派发前把 REPO_ROOT 经 env 传下去" (
    $content.Contains('$env:AGENT_CLI_REPO_ROOT = $Script:REPO_ROOT'))
Assert-True "O161②(子侧优先·向后兼容): REPO_ROOT 解析**优先取 env**（无 env ⇒ 回退旧算法，常规调用零变化）" (
    $content.Contains('if ($env:AGENT_CLI_REPO_ROOT) { [string]$env:AGENT_CLI_REPO_ROOT }'))
Assert-True "★O161③(接线·★顺序): env 赋值 **早于** 首个 `Start-Process`（否则子进程拿不到）" (
    ($content.IndexOf('$env:AGENT_CLI_REPO_ROOT = $Script:REPO_ROOT') -ge 0) -and
    ($content.IndexOf('$env:AGENT_CLI_REPO_ROOT = $Script:REPO_ROOT') -lt $content.IndexOf('Start-Process -FilePath $pshell')))

# --- ★★ O-151 (2026-10-07): `http-local` 判官的**常规路径 = 站上直发**（消掉手工 SSH 隧道）-----
#   由来：首次 `sem_verified` 靠**手工 SSH 隧道 + 手设 REVIEW_HTTP_BASE**（非常规 ⇒ 不可重复）。
#   ★ 本刀把 `JUDGE_TABLE.station`（**此前声明了、但 `http-local` 从没读** = 假防线，同 W1a 的
#     `compliance`）接成**承重值**；★ 兼容口径 = **纯增量**（env 仍优先 ⇒ 既有调用方零影响）。
#   ⚠ 夹具**不执行**它（要 ssh + 站上引擎在位）⇒ 只做**源文本 / 判序**断言 + **先验红·同源对照**。
$jrFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Judge' }, $true))
Assert-True "O151①(结构): `Invoke-Judge` 恰一处（下面所有断言都锚在这一段源文本上）" ($jrFn.Count -eq 1)
$jrSrc = if ($jrFn.Count -eq 1) { $jrFn[0].Extent.Text } else { '' }
$iHL = $jrSrc.IndexOf("'http-local'")
$iH  = $jrSrc.IndexOf("'http' {")
Assert-True "O151②(取段): 能切出 `http-local` 分支（切不出 ⇒ 下面断言会退化成**空判**）" (
    ($iHL -ge 0) -and ($iH -gt $iHL))
$hlSrc = if (($iHL -ge 0) -and ($iH -gt $iHL)) { $jrSrc.Substring($iHL, $iH - $iHL) } else { '' }
# ★③ **接线**：读 `$judge['station']` —— 锚在**代码行**上，不锚在注释上（注释里也提到过该字段 ⇒ 会假绿）
Assert-True "O151③(★接线): `http-local` 分支**读** `judge['station']`（该字段此前声明却无人读 = 假防线）" (
    $hlSrc.Contains("`$st = [string]`$judge['station']"))
# ★④ **判序·兼容**：env 覆盖**在**站上直发**之前**（顺序承重 —— 本仓已栽两次）
$iEnv = $hlSrc.IndexOf("if (`$env:REVIEW_HTTP_BASE) {")
$iOn  = $hlSrc.IndexOf('Invoke-JudgeHttpOnStation -Station')
Assert-True "O151④(★判序·兼容): env 覆盖在站上直发**之前**（否则 env 形同虚设）" (
    ($iEnv -ge 0) -and ($iOn -gt $iEnv))
Assert-True "O151⑤(兼容): env 那条路**仍然调用**主控侧 `Invoke-JudgeHttp`（隧道派不失效）" (
    $hlSrc.Contains("Invoke-JudgeHttp -base `$env:REVIEW_HTTP_BASE"))
# ★⑥ fail-closed：缺 `station` ⇒ **throw**（**不猜站**）
Assert-True "O151⑥(★fail-closed): `station` 缺 ⇒ **throw**（不猜站；猜站会把'打错站'变静默错）" (
    $hlSrc.Contains('未声明 station'))
$stFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-JudgeHttpOnStation' }, $true))
Assert-True "O151⑦(结构): `Invoke-JudgeHttpOnStation` 恰一处，且**调用**既有 `Invoke-RemoteCapture`（不新造通道）" (
    ($stFn.Count -eq 1) -and $stFn[0].Extent.Text.Contains("Invoke-RemoteCapture -HostName `$hostName"))
Assert-True "O151⑧: 站上基址取自**具名常量**（函数体内不出现第二份 loopback 字面）" (
    ($stFn.Count -eq 1) -and $stFn[0].Extent.Text.Contains("`$Script:STATION_ENGINE_BASE") -and
    (-not ($stFn[0].Extent.Text -match 'http://127\.0\.0\.1:8080/v1')))
Assert-True "O151⑨: 常量 = loopback 引擎面，且注释**指向真值源** `inventory/ports.yaml`（不造第二份真值）" (
    $content.Contains("`$Script:STATION_ENGINE_BASE = 'http://127.0.0.1:8080/v1'") -and
    $content.Contains('inventory/ports.yaml'))
# ★⑩ **先验红·同源对照**：**旧版**（env-only、无 station-local）在同一批判据上**必为假** ⇒ ③④ 非恒真
$oldHl = @'
        'http-local' {
            if (-not $env:REVIEW_HTTP_BASE) { throw "JUDGE_UNREADY: ..." }
            $mt = 8000
            return (Invoke-JudgeHttp -base $env:REVIEW_HTTP_BASE -key $env:REVIEW_HTTP_KEY -model 'x' -prompt 'p' -timeoutS 1)
        }
'@
$oEnv = $oldHl.IndexOf("if (`$env:REVIEW_HTTP_BASE) {")
$oOn  = $oldHl.IndexOf('Invoke-JudgeHttpOnStation -Station')
Assert-True "O151⑩(先验红·同源对照): 旧版（env-only）在 ③④ 上**必为假**（同源对照 ⇒ 两条断言非恒真）" (
    (-not $oldHl.Contains("`$st = [string]`$judge['station']")) -and
    (-not (($oEnv -ge 0) -and ($oOn -gt $oEnv))))

# --- ★★ O-154 (2026-10-07): `attach-reset` 站上脚本的**转义护栏** -----------------------------
#   由来（实测）：该 here-string 是**双引号**的，里面写了**未转义**的 `$evGcCmd` ⇒ PS **插值** ⇒ 12 行 GC 块
#   被注入**注释行中间** ⇒ 逃逸用的成对反引号被拆开、游离反引号落进**真实命令行** ⇒ 站上 bash 报
#   `行 66: 未预期的 EOF` ⇒ **整脚本零执行**（stage 不建 + 两处按龄 GC 不跑），而调用点原先 `| Out-Null` ⇒ **无声**。
#   ★ 本刀**只判"转义形态"**（不跑 bash）：`$evGcCmd` 前那串反引号的个数必须是**奇数**（奇 = `$` 已被转义；
#     偶 = 裸 `$` ⇒ 会被 PS 二次插值）。
$arFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Task' }, $true))
Assert-True "O154①(结构): `Invoke-Task` 恰一处（下面锚在这一段源文本上）" ($arFn.Count -eq 1)
$arSrc = if ($arFn.Count -eq 1) { $arFn[0].Extent.Text } else { '' }
$arBody = ([regex]::Matches($arSrc, '(?s)@\"(.*?)\"@') | Where-Object { $_.Groups[1].Value -match '\$evGcCmd' } | Select-Object -First 1)
Assert-True "O154②(取段): 能切出含 `$evGcCmd` 的那个 here-string（切不出 ⇒ ③④ 退化成**空判**）" ($null -ne $arBody)
$arTxt = if ($arBody) { $arBody.Groups[1].Value } else { '' }
$btRuns = @([regex]::Matches($arTxt, '(`+)\$evGcCmd') | ForEach-Object { $_.Groups[1].Value.Length })
Assert-True "O154③(★护栏): `$evGcCmd` 出现处**其前反引号个数必须全为奇数**（裸 `$` ⇒ 二次插值 ⇒ 站上脚本零执行）" (
    ($btRuns.Count -ge 1) -and (@($btRuns | Where-Object { $_ % 2 -eq 0 }).Count -eq 0))
# ★④ **先验红·同源对照**：把旧写法（两个反引号 + 裸 `$`）喂给**同一条判据** ⇒ 必须被判红
$oldTxt = '裕度理由见上面 ``$evGcCmd`` 定义处。'
$oldRuns = @([regex]::Matches($oldTxt, '(`+)\$evGcCmd') | ForEach-Object { $_.Groups[1].Value.Length })
Assert-True "O154④(先验红·同源对照): 旧写法在该判据下**必被标红** ⇒ ③ 非恒真" (
    (@($oldRuns | Where-Object { $_ % 2 -eq 0 }).Count -ge 1))

# --- O-157 甲2 (2026-10-08): usage 里声明的开关必须【真的接线】 ---
# 为什么要有它：`--allow-l1-red` / `--allow-self-review` **两处 usage 都写着**，而
#   **顶层 param 无声明、review 调用点也不传** ⇒ 形参绑定即失败、通道【完全不可达】
#   （实测 `review … --allow-l1-red` ⇒ NamedParameterNotFound；见台账 O-157）。
#   ★ 本仓已付过代价的同一形态 = `compliance` / `station`「声明了却无人读」= **假防线**。
#   ⇒ 判据：**外层 usage 里每个 review 开关，都必须同时满足【已声明】与【已传】两件事**。
$cliSrc2 = [System.IO.File]::ReadAllText($cli, [System.Text.UTF8Encoding]::new($false))
# ⚠ 取数注意（本刀实测踩到）：`usage: agent-cli review` 在本文件出现**两次** —— 函数内 L5728 是
#   **PS 风格** `[-Xxx]`，外层 review 分支注释才是**双横线** `[--xxx]` ⇒ 必须**挑含 `[--` 的那一条**，
#   否则 `Match` 取到函数内那条 ⇒ 开关数 = 0（判据退化成空判）。
$usageLine2 = (@([regex]::Matches($cliSrc2, 'usage: agent-cli review [^\r\n]*') | ForEach-Object { $_.Value }) |
               Where-Object { $_ -match '\[--' } | Select-Object -First 1)
$flags2 = @([regex]::Matches([string]$usageLine2, '\[--(allow-[a-z0-9\-]+|overwrite)') | ForEach-Object { $_.Groups[1].Value.Replace('-','') })
$pblock2 = ([regex]::Match($cliSrc2, '(?s)param\((.*?)\r?\n\)')).Groups[1].Value
$declared2 = @([regex]::Matches($pblock2, '\[switch\]\$([A-Za-z0-9_]+)') | ForEach-Object { $_.Groups[1].Value.ToLower() })
$iRev2 = $cliSrc2.IndexOf("elseif (`$Command -eq 'review')")
$iNext2 = $cliSrc2.IndexOf('elseif ($Command -eq', $iRev2 + 10)
$revBlock2 = if ($iRev2 -ge 0 -and $iNext2 -gt $iRev2) { $cliSrc2.Substring($iRev2, $iNext2 - $iRev2) } else { '' }
$passed2 = @([regex]::Matches($revBlock2, '-([A-Za-z][A-Za-z0-9]*):') | ForEach-Object { $_.Groups[1].Value.ToLower() })
$miss2 = @($flags2 | Where-Object { $declared2 -notcontains $_ -or $passed2 -notcontains $_ })
Assert-True "O157①: usage 的 review 开关**逐个**都【已声明 + 已传】(共 $($flags2.Count) 个; 缺 = $($miss2 -join ','))" (
    ($flags2.Count -ge 3) -and ($miss2.Count -eq 0))
# ★② **先验红·同源对照**：把调用点的一处传参**摘掉**，喂给**同一条判据** ⇒ 必须变红
$mutSrc2 = $cliSrc2.Replace('-allowL1Red:$AllowL1Red ', '')
$iRevM = $mutSrc2.IndexOf("elseif (`$Command -eq 'review')")
$iNextM = $mutSrc2.IndexOf('elseif ($Command -eq', $iRevM + 10)
$revBlockM = if ($iRevM -ge 0 -and $iNextM -gt $iRevM) { $mutSrc2.Substring($iRevM, $iNextM - $iRevM) } else { '' }
$passedM = @([regex]::Matches($revBlockM, '-([A-Za-z][A-Za-z0-9]*):') | ForEach-Object { $_.Groups[1].Value.ToLower() })
$missM = @($flags2 | Where-Object { $declared2 -notcontains $_ -or $passedM -notcontains $_ })
Assert-True "O157②(先验红·同源对照): 摘掉一处传参 ⇒ 同一条判据**必被判红** ⇒ ① 非恒真" ($missM.Count -ge 1)

# --- 项目注册表接线（2026-10-13 · `$PROJECTS` 数据化）-----------------------------------------
#   ★ 判据面：① 硬编码字面量**已收干净**（防"两处真值"）；② 载入块在（唯一读路 = `--list-projects`）；
#     ③ 载入块**必须晚于** `$Script:REPO_ROOT`（否则 Join-Path 取不到根）。
Assert-True "PROJ①: 硬编码 `$PROJECTS` 字面量**已收干净**（`@{ paper = ` 不再出现）⇒ 单一真值" (
    (-not $content.Contains('@{ paper =')) -and
    (-not $content.Contains("Auto_Prover = 'F:\Auto_Prover'")))
Assert-True "PROJ②: 载入块在（唯一读路 = 判据侧 `--list-projects`，外壳不自己解析 YAML）" (
    ($content.Contains('rpc_check.py')) -and ($content.Contains('--list-projects')))
Assert-True "PROJ③: 载入块**晚于** `$Script:REPO_ROOT`（否则 Join-Path 无根）· 且 fail-closed（不回退硬编码）" (
    ($content.IndexOf('$Script:PROJECTS = @{}') -ge 0) -and
    ($content.IndexOf('--list-projects') -gt $content.IndexOf('$Script:REPO_ROOT')) -and
    $content.Contains('$Script:PROJECTS_ERR'))

# ══ 备路 state/glob 采集（2026-10-23 · O-29 同族第二实例 `dogfood/202610081856215133`）══════
# 缺口事实: 该 run（卡 glob-probe.md, cli=claude, 主控本地）exit 0 且 accept 通过, 但卡声明的
#   `state: out/*.txt` **一次都没执行** —— claude 路压根不接 collect 段的 state 拉回 ⇒ 产物留在
#   工作区、runDir 缺件（**静默丢件**: exit/accept 全绿）。
# 判据三面（缺一不可）:
#   ① 共享函数存在（主路/备路 = **唯一实现点**; 禁止把主路段复制一份到备路）
#   ② 两路**各恰一处**接线（防"函数在、没人用"）
#   ③ 本地面**行为**三态（窗口内恰 1 / 窗口 0 且候选恰 1 / 其余拒）—— 真跑, 不扫文本。
$pullAst = @($fns) | Where-Object { $_.Name -eq 'Invoke-EvmStatePull' } | Select-Object -First 1
Assert-True "evm-pull①: 共享函数 Invoke-EvmStatePull 存在（唯一实现点）" ([bool]$pullAst)
$pullCallMain = @($itFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'Invoke-EvmStatePull') }, $true))
$pullCallClaude = @($qFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'Invoke-EvmStatePull') }, $true))
Assert-True "evm-pull②: 主路/备路**各**恰一处调 Invoke-EvmStatePull（实测 $($pullCallMain.Count)+$($pullCallClaude.Count)）" (
    ($pullCallMain.Count -eq 1) -and ($pullCallClaude.Count -eq 1))
Assert-True "evm-pull③: 主路段**不再内联**远端枚举（`==CAND==` 已抽走 ⇒ 无第二份实现）" (
    -not ($itFn[0].Extent.Text -match '==CAND=='))

# ③ 行为：本地面三态（真建目录、真写件、真调用；判据 = 落盘件与计数）
$pullTmp = Join-Path $env:TEMP 'agent-cli-evm-pull-test'
Remove-Item -LiteralPath $pullTmp -Recurse -Force -ErrorAction SilentlyContinue
$pullNow = Get-Date
function New-PullCase([string]$sub) {
    $root = Join-Path $pullTmp $sub
    New-Item -ItemType Directory -Path (Join-Path $root 'out') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $root 'rd') -Force | Out-Null
    return $root
}
function Add-PullFile([string]$root, [string]$name, [string]$body, [int]$minutes) {
    $p = Join-Path $root "out/$name"
    [IO.File]::WriteAllText($p, $body)
    (Get-Item -LiteralPath $p).LastWriteTime = $pullNow.AddMinutes($minutes)
}
function Add-PullMarker([string]$root, [int]$minutes) {
    $p = Join-Path $root '.run-marker'
    [IO.File]::WriteAllText($p, '')
    (Get-Item -LiteralPath $p).LastWriteTime = $pullNow.AddMinutes($minutes)
}
$pullSubj = @(@{ name = 'glob-probe'; path = 'glob-probe.txt'; state = 'out/*.txt' })

# ④ 窗口内恰 1（旧件也在候选里）⇒ 取窗口那件，落盘名按 path（不是通配原文）
$p4 = New-PullCase 'win1'
Add-PullFile $p4 'old.txt' 'OLD' -10
Add-PullMarker $p4 -5
Add-PullFile $p4 'new.txt' 'NEW' -1
$r4 = Invoke-EvmStatePull -Subjects $pullSubj -RunDir (Join-Path $p4 'rd') -WorkRoot $p4
$rd4 = Join-Path (Join-Path $p4 'rd') 'glob-probe.txt'
Assert-True "evm-pull④(行为·窗口内恰 1): pulled=1 且以 path 落盘、内容 = 窗口那件" (
    ($r4.pulled -eq 1) -and ($r4.rejected -eq 0) -and (Test-Path -LiteralPath $rd4) -and
    ([IO.File]::ReadAllText($rd4) -eq 'NEW'))

# ⑤ 窗口内 0 且候选恰 1 ⇒ 退回旧语义（不制造回归）
$p5 = New-PullCase 'win0cand1'
Add-PullFile $p5 'only.txt' 'ONLY' -10
Add-PullMarker $p5 -5
$r5 = Invoke-EvmStatePull -Subjects $pullSubj -RunDir (Join-Path $p5 'rd') -WorkRoot $p5
$rd5 = Join-Path (Join-Path $p5 'rd') 'glob-probe.txt'
Assert-True "evm-pull⑤(行为·窗口 0 且候选恰 1): 取唯一候选（旧语义保留）" (
    ($r5.pulled -eq 1) -and (Test-Path -LiteralPath $rd5) -and ([IO.File]::ReadAllText($rd5) -eq 'ONLY'))

# ⑥ 窗口内 0 且候选 2 ⇒ 拒（不猜）
$p6 = New-PullCase 'win0cand2'
Add-PullFile $p6 'a.txt' 'A' -10
Add-PullFile $p6 'b.txt' 'B' -10
Add-PullMarker $p6 -5
$r6 = Invoke-EvmStatePull -Subjects $pullSubj -RunDir (Join-Path $p6 'rd') -WorkRoot $p6
Assert-True "evm-pull⑥(行为·窗口 0 候选 2): rejected=1 且**不落盘**" (
    ($r6.pulled -eq 0) -and ($r6.rejected -eq 1) -and
    -not (Test-Path -LiteralPath (Join-Path (Join-Path $p6 'rd') 'glob-probe.txt')))

# ⑦ 窗口内 2 ⇒ 拒（不猜）
$p7 = New-PullCase 'win2'
Add-PullMarker $p7 -5
Add-PullFile $p7 'a.txt' 'A' -1
Add-PullFile $p7 'b.txt' 'B' -1
$r7 = Invoke-EvmStatePull -Subjects $pullSubj -RunDir (Join-Path $p7 'rd') -WorkRoot $p7
Assert-True "evm-pull⑦(行为·窗口内 2): rejected=1 且**不落盘**" (
    ($r7.pulled -eq 0) -and ($r7.rejected -eq 1) -and
    -not (Test-Path -LiteralPath (Join-Path (Join-Path $p7 'rd') 'glob-probe.txt')))

# ⑧ 白名单在**执行体**里也生效（不是只有纯函数有）—— 非 out/ 前缀 ⇒ 拒，不落盘
$p8 = New-PullCase 'charset'
Add-PullFile $p8 'x.txt' 'X' -1
$r8 = Invoke-EvmStatePull -Subjects @(@{ name='bad'; path='x.txt'; state='tmp/x.txt' }) -RunDir (Join-Path $p8 'rd') -WorkRoot $p8
Assert-True "evm-pull⑧(行为·白名单接线): 非 out/ 前缀 ⇒ rejected=1 且不落盘" (
    ($r8.pulled -eq 0) -and ($r8.rejected -eq 1) -and
    -not (Test-Path -LiteralPath (Join-Path (Join-Path $p8 'rd') 'x.txt')))

# ══ 备路 `RunReport.attempt` 接线（2026-10-23 · 与 state/glob 缺口**同族**）══════════════
# 缺口事实: 主路传 `-Attempt`（`.meta` 的 `RESUME_ATTEMPTS`+1），备路**没传** ⇒ 每次备路 run 的
#   `RunReport.attempt` 恒 `$null` ⇒ 真跑日志 `D7_RUNREPORT_GAPS open=[attempt]`。
#   `decisions` 属 boundary、`evidence`/`artifact.digest` 已有真值 ⇒ **RUNREPORT 的 open 桶只剩它**
#   （D7 #7/#8 的转硬拒门槛 = 「`open` 桶清空」）。
# 判据 = **结构**：全仓两处 `New-RunReport` 调用**都必须**传 `-Attempt`（缺一即红）。
$rrCalls = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'New-RunReport') }, $true))
$rrNoAttempt = @($rrCalls | Where-Object { $_.Extent.Text -notmatch '-Attempt' })
Assert-True "d7-attempt①(结构): 全部 New-RunReport 调用都传 -Attempt（共 $($rrCalls.Count) 处；缺 $($rrNoAttempt.Count) 处）" (
    ($rrCalls.Count -eq 2) -and ($rrNoAttempt.Count -eq 0))

# ══ 备路判定根 / golden 注入（2026-10-23 · O-165 / O-166）════════════════════════
# 缺口: 站上 accept 判主控旧件（O-165）; golden 注入 scratch 而判据 cwd=projRoot（O-166）。
# 判据 = 结构六 + 行为二（脚本生成器可离线真跑 ⇒ 不扫文本）。
$judgeRootAssigns = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $n.Left.Extent.Text -eq '$judgeRoot' }, $true))
Assert-True "g165①(结构): `$judgeRoot` 恰好一处赋值（实测 $($judgeRootAssigns.Count)）" ($judgeRootAssigns.Count -eq 1)

$localBashCalls = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'Invoke-LocalBashCmd') }, $true))
$badCwd = @($localBashCalls | Where-Object { $_.Extent.Text -notmatch '-cwd\s+\$judgeRoot' })
Assert-True "g165②(结构): 全部 Invoke-LocalBashCmd 用 -cwd `$judgeRoot（共 $($localBashCalls.Count) 处；非 judgeRoot $($badCwd.Count) 处）" (
    ($localBashCalls.Count -ge 2) -and ($badCwd.Count -eq 0))

$accStation = @($qFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'New-StationAcceptScript') }, $true))
Assert-True "g165③(结构): 备路站上有 accept 脚本生成点（防只改本地支）" ($accStation.Count -eq 1)

Assert-True "g166①(结构): golden 不再注入 scratch（`Join-Path `$scratch '.golden' 已消失）" (
    -not $qFn[0].Extent.Text.Contains("Join-Path `$scratch '.golden'"))

$gStation = @($qFn[0].FindAll({ param($n)
    $n -is [System.Management.Automation.Language.CommandAst] -and ($n.GetCommandName() -eq 'New-StationGoldenScript') }, $true))
Assert-True "g166②(结构): 备路站上有 golden 脚本生成点" ($gStation.Count -eq 1)

Assert-True "g166③(结构): 本地 golden 失败输出含 GOLDEN_FAIL rc=" (
    $qFn[0].Extent.Text -match 'GOLDEN_FAIL rc=')

# O-167 (2026-10-23): accept 的**产物新鲜度**前置判据（防陈旧同名件假绿）。
#   先验红 = 真实 run `202610232318032793`（agent rc=1、station 旧件 10-08 仍判绿）—— 修复前无本判据。
Assert-True "g167①(结构): 主路 accept 体含 STALE_PRODUCT 前置判据" ($itFn[0].Extent.Text -match 'STALE_PRODUCT')
Assert-True "g167②(结构): 备路本地/站上 accept 含 STALE_PRODUCT" (
    ($qFn[0].Extent.Text -match 'STALE_PRODUCT') -and ($content -match 'STALE_PRODUCT'))

# O-168 丙 (2026-10-24): 站上 claude 本地模式 ctx 不足 ⇒ fail-fast（不烧 300s、不 resume）。
Assert-True "g168①(结构): 站上 claude 本地模式含 ctx fail-fast" ($content -match 'claude-local-ctx-too-small')
Assert-True "g168②(结构): rc=14 fail-fast 不触发 resume" ($qFn[0].Extent.Text -match '\$rc -ne 14')

# O-170 (2026-10-24): glob subject 的产物新鲜度按**窗口**（state 通配），不是固定 path。
#   先验红 = 卡面 task 允许自由文件名、accept 却固定 out/glob-probe.txt（见台账 O-170）。
$gdpAst = @($fns) | Where-Object { $_.Name -eq 'Get-DeclaredProductPaths' } | Select-Object -First 1
if ($gdpAst) { Invoke-Expression $gdpAst.Extent.Text }
$g170Prods = if ($gdpAst) { @(Get-DeclaredProductPaths @(
    @{ name='glob-probe'; path='glob-probe.txt'; state='out/*.txt' },
    @{ name='v4'; path='v4-evidence.txt'; state='out/v4-evidence.txt' })) } else { @() }
Assert-True "g170①(行为): glob subject ⇒ glob=1/src=out/*.txt；非 glob ⇒ glob=0/src=out/v4-evidence.txt" (
    $g170Prods.Count -eq 2 -and [bool]$g170Prods[0].glob -and $g170Prods[0].src -eq 'out/*.txt' -and
    -not [bool]$g170Prods[1].glob -and $g170Prods[1].src -eq 'out/v4-evidence.txt')
$gCard170 = [IO.File]::ReadAllText((Join-Path $repoRoot 'spec\d6-agent-standard\dogfood-cards\glob-probe.md'))
Assert-True "g170④(结构): glob-probe 卡 accept 用窗口（find ... -newer .run-marker）" (
    ($gCard170 -match 'find out -maxdepth 1.*-name') -and ($gCard170 -match '-newer \.run-marker'))

# 行为：脚本生成器（纯函数）—— 用 Git Bash 真跑，覆盖 PWD/rc/篡改。
$gBash = Resolve-LocalBash
$nasAst = @($fns) | Where-Object { $_.Name -eq 'New-StationAcceptScript' } | Select-Object -First 1
$ngsAst = @($fns) | Where-Object { $_.Name -eq 'New-StationGoldenScript' } | Select-Object -First 1
if ($nasAst) { Invoke-Expression $nasAst.Extent.Text }
if ($ngsAst) { Invoke-Expression $ngsAst.Extent.Text }

$gTmp = Join-Path $env:TEMP 'agent-cli-g165-test'
Remove-Item -LiteralPath $gTmp -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $gTmp 'out') -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $gTmp 'out/x.txt'), 'X')
$gTmpBash = $gTmp -replace '\\','/'
$accB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('test -f out/x.txt'))
$accScriptPath = Join-Path $gTmp 'accept.sh'
$accScript = if ($nasAst) { New-StationAcceptScript -JudgeRoot $gTmpBash -RunStamp 'g165' -AcceptB64 $accB64 } else { '' }
[IO.File]::WriteAllText($accScriptPath, ($accScript -replace "`r`n", "`n"), [Text.UTF8Encoding]::new($false))
$accSyn = if ($nasAst) { & $gBash -n $accScriptPath 2>&1 | Out-Null; $LASTEXITCODE } else { 1 }
$accRc = if ($nasAst) { & $gBash $accScriptPath 2>&1 | Out-Null; $LASTEXITCODE } else { 1 }
$accOutFile = Join-Path $gTmp 'out/.accept-output.g165.txt'
$accOut = if (Test-Path $accOutFile) { [IO.File]::ReadAllText($accOutFile) } else { '' }
Assert-True "g165-4(行为): 站上 accept 脚本可解析/通过/落 PWD + ACCEPT_OK=1" (
    [bool]$nasAst -and ($accSyn -eq 0) -and ($accRc -eq 0) -and
    ($accOut -match 'PWD=') -and ($accOut -match 'ACCEPT_OK=1'))
Remove-Item -LiteralPath (Join-Path $gTmp 'out/x.txt') -Force
$accRc2 = if ($nasAst) { & $gBash $accScriptPath 2>&1 | Out-Null; $LASTEXITCODE } else { 1 }
$accOut2 = if (Test-Path $accOutFile) { [IO.File]::ReadAllText($accOutFile) } else { '' }
Assert-True "g165-5(行为): 缺产物 ⇒ rc=1 + ACCEPT_OK=0（失败闭合）" (
    [bool]$nasAst -and ($accRc2 -eq 1) -and ($accOut2 -match 'ACCEPT_OK=0'))

# O-170 行为：站上 accept 的 glob 窗口（旧件 + 新件 ⇒ 恰 1；删新件 ⇒ STALE）。
$gTmp170 = Join-Path $env:TEMP 'agent-cli-g170-test'
Remove-Item -LiteralPath $gTmp170 -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $gTmp170 'out') -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $gTmp170 '.run-marker'), '')
# ⚠ 2026-10-28（CI 实跑抓到的**时钟粒度**假阴性）：marker 与 note-1 若落在同一秒，
#   `find -newer` 在 NTFS/Git-Bash 上会判"不更新" ⇒ 窗口 0 件 ⇒ g170② 假 FAIL（本地快、runner 慢）。
#   显式把 marker 压到 5 分钟前：glob-probe(-10) < marker(-5) < note(now)，三档互不重叠。
(Get-Item -LiteralPath (Join-Path $gTmp170 '.run-marker')).LastWriteTime = (Get-Date).AddMinutes(-5)
[IO.File]::WriteAllText((Join-Path $gTmp170 'out/glob-probe.txt'), 'GLOB_PROBE_OK')
(Get-Item -LiteralPath (Join-Path $gTmp170 'out/glob-probe.txt')).LastWriteTime = (Get-Date).AddMinutes(-10)
[IO.File]::WriteAllText((Join-Path $gTmp170 'out/note-1.txt'), 'GLOB_PROBE_OK')
[IO.File]::WriteAllText((Join-Path $gTmp170 'out/report.json'), '{}')
$gTmp170Bash = $gTmp170 -replace '\\','/'
$prod170B64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("1`tout/*.txt`tglob-probe.txt`n0`tout/report.json`treport.json"))
$acc170B64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('true'))
$g170ScriptPath = Join-Path $gTmp170 'accept.sh'
$g170Script = if ($nasAst) { New-StationAcceptScript -JudgeRoot $gTmp170Bash -RunStamp 'g170' -AcceptB64 $acc170B64 -ProductB64 $prod170B64 } else { '' }
[IO.File]::WriteAllText($g170ScriptPath, ($g170Script -replace "`r`n", "`n"), [Text.UTF8Encoding]::new($false))
$g170Rc = if ($nasAst) { & $gBash $g170ScriptPath 2>&1 | Out-Null; $LASTEXITCODE } else { 1 }
$g170OutFile = Join-Path $gTmp170 'out/.accept-output.g170.txt'
$g170Out = if (Test-Path $g170OutFile) { [IO.File]::ReadAllText($g170OutFile) } else { '' }
Assert-True "g170②(行为): glob 窗口（旧件+新件）⇒ 恰 1 ⇒ ACCEPT_OK=1" (
    [bool]$nasAst -and ($g170Rc -eq 0) -and ($g170Out -match 'ACCEPT_OK=1') -and ($g170Out -notmatch 'STALE_PRODUCT'))
Remove-Item -LiteralPath (Join-Path $gTmp170 'out/note-1.txt') -Force
$g170Rc2 = if ($nasAst) { & $gBash $g170ScriptPath 2>&1 | Out-Null; $LASTEXITCODE } else { 1 }
$g170Out2 = if (Test-Path $g170OutFile) { [IO.File]::ReadAllText($g170OutFile) } else { '' }
Assert-True "g170③(行为): glob 窗口 0 ⇒ STALE_PRODUCT + ACCEPT_OK=0" (
    [bool]$nasAst -and ($g170Rc2 -eq 1) -and ($g170Out2 -match 'STALE_PRODUCT') -and ($g170Out2 -match 'ACCEPT_OK=0'))

$gRoot = Join-Path $env:TEMP 'agent-cli-g166-test'
Remove-Item -LiteralPath $gRoot -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $gRoot '.golden'),(Join-Path $gRoot 'out') -Force | Out-Null
$gSrcFile = Join-Path $repoRoot 'ops\station-bin\golden\smoke_dispatch_golden.sh'
Copy-Item -LiteralPath $gSrcFile -Destination (Join-Path $gRoot '.golden/smoke_dispatch_golden.sh') -Force
# ⚠ 不用 `Get-FileHash`：GitHub Windows runner 的 Windows PowerShell 里它可能不可用
#   （实测 `CommandNotFoundException` ⇒ 夹具整段中止、连汇总行都打不出）⇒ 直接走 .NET SHA256。
$gSha = ([BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash(
    [System.IO.File]::ReadAllBytes((Join-Path $gRoot '.golden/smoke_dispatch_golden.sh')))) -replace '-', '').ToLower()
$gCmdB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('bash .golden/smoke_dispatch_golden.sh'))
$gRootBash = $gRoot -replace '\\','/'
$gScriptPath = Join-Path $gRoot 'golden.sh'
$gScript = if ($ngsAst) { New-StationGoldenScript -JudgeRoot $gRootBash -RunStamp 'g166' -GoldenSha $gSha -GoldenBase 'smoke_dispatch_golden.sh' -GoldenCmdB64 $gCmdB64 } else { '' }
[IO.File]::WriteAllText($gScriptPath, ($gScript -replace "`r`n", "`n"), [Text.UTF8Encoding]::new($false))
$gSyn = if ($ngsAst) { & $gBash -n $gScriptPath 2>&1 | Out-Null; $LASTEXITCODE } else { 1 }
$gRc = if ($ngsAst) { & $gBash $gScriptPath 2>&1 | Out-Null; $LASTEXITCODE } else { 1 }
$gOutFile = Join-Path $gRoot 'out/.accept-golden-output.g166.txt'
$gOut = if (Test-Path $gOutFile) { [IO.File]::ReadAllText($gOutFile) } else { '' }
Assert-True "g166-4(行为): 站上 golden 脚本在 judgeRoot 通过（PWD + SMOKE_GOLDEN_OK + ACCEPT_GOLDEN_OK=1）" (
    [bool]$ngsAst -and ($gSyn -eq 0) -and ($gRc -eq 0) -and
    ($gOut -match 'PWD=') -and ($gOut -match 'SMOKE_GOLDEN_OK') -and ($gOut -match 'ACCEPT_GOLDEN_OK=1'))
Add-Content -LiteralPath (Join-Path $gRoot '.golden/smoke_dispatch_golden.sh') -Value '# tamper'
$gRc2 = if ($ngsAst) { & $gBash $gScriptPath 2>&1 | Out-Null; $LASTEXITCODE } else { 1 }
$gOut2 = if (Test-Path $gOutFile) { [IO.File]::ReadAllText($gOutFile) } else { '' }
Assert-True "g166-5(行为): 篡改 ⇒ rc=91 + GOLDEN_TAMPERED + ACCEPT_GOLDEN_OK=0" (
    [bool]$ngsAst -and ($gRc2 -eq 91) -and ($gOut2 -match 'GOLDEN_TAMPERED') -and ($gOut2 -match 'ACCEPT_GOLDEN_OK=0'))

# --- D167: worker fixed entry (ADR-0013 D6-6 #1) ---
$wePs = ([regex]::Match($content, '\$Script:WORKER_ENTRY_VERSION\s*=\s*(\d+)')).Groups[1].Value
$weSh = ([regex]::Match([IO.File]::ReadAllText((Join-Path $PSScriptRoot '_worker_entry.sh')), 'WORKER_ENTRY_VERSION=(\d+)')).Groups[1].Value
Assert-True "d167(结构): worker 入口版本两处逐值一致（ps=$wePs sh=$weSh）" ($wePs -ne '' -and $wePs -eq $weSh)
Assert-True "d167(结构): worker 入口被 Invoke-RemoteScript 以固定名调用（版本门 + 消费点接线）" (
    $content.Contains('/tmp/_worker_entry.sh') -and
    $content.Contains('--expect-version $($Script:WORKER_ENTRY_VERSION)') -and
    $content.Contains('-WorkerEntry:$WorkerEntry')
)

# --- D171: ledger per-tenant (ADR-0013 D6-6 #4) ---
Assert-True "d171(结构): 台账路径由 Resolve-LedgerPath 决定（默认关 + 两处写点都走它）" (
    $content.Contains('function Resolve-LedgerPath') -and
    ([regex]::Matches($content, [regex]::Escape('$ledger = Resolve-LedgerPath -Proj $proj')).Count -eq 2) -and
    $content.Contains('$env:AGENT_LEDGER_TENANT') -and
    $content.Contains('agent-runs.d'))
Assert-True "d171(结构): 分租户首写先建父目录（Add-LedgerLine 不得因目录缺失丢首条）" (
    $content.Contains('Split-Path -Parent $Path') -and
    $content.Contains('New-Item -ItemType Directory -Path $dir -Force'))
$caSrc = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\cluster_agent.py'))
Assert-True "d171(结构): 内核只读聚合单文件 + 租户目录（cluster_agent 有 AGENT_LEDGER_DIR/_agent_ledger_files）" (
    $caSrc.Contains('AGENT_LEDGER_DIR') -and
    $caSrc.Contains('agent-runs.d') -and
    $caSrc.Contains('def _agent_ledger_files'))

# --- D172: non-producer adjudicator (ADR-0013 D6-6 #5) ---
Assert-True "d172(结构): review 在判官调用前套租户独立性门（env 桥 + exit 8 + 无 override）" (
    $content.Contains('AGENT_ADJUDICATOR_TENANT') -and
    $content.Contains('SELF_ADJUDICATION_BLOCK') -and
    $content.Contains('Resolve-AdjudicatorTenantGuard') -and
    -not $content.Contains('AllowSelfAdjudication'))
Assert-True "d172(结构): 两处 review 产物都按 CrossTenant 选路径 + adjudicator 段留档（2 处）" (
    $content.Contains('Resolve-ReviewOutputPath') -and
    $content.Contains('-CrossTenant:$tenantGuard.enabled') -and
    ([regex]::Matches($content, [regex]::Escape("`$review['adjudicator'] = `$tenantSection")).Count -eq 2) -and
    ([regex]::Matches($content, [regex]::Escape('Set-Content $reviewPath')).Count -eq 2))
$tgLegacy = Resolve-AdjudicatorTenantGuard -ProducerTenant 'paper' -AdjudicatorTenant ''
Assert-True "d172(行为): 未声明裁决方租户 ⇒ legacy 放行（默认关）" (
    -not $tgLegacy.enabled -and $tgLegacy.ok -and $tgLegacy.verdict -eq 'legacy')
$tgSelf = Resolve-AdjudicatorTenantGuard -ProducerTenant 'paper' -AdjudicatorTenant 'paper'
Assert-True "d172(行为): 裁决方 = 产出方 ⇒ self 拒（自产出方不得自裁）" (
    $tgSelf.enabled -and -not $tgSelf.ok -and $tgSelf.verdict -eq 'self')
$tgCase = Resolve-AdjudicatorTenantGuard -ProducerTenant 'paper' -AdjudicatorTenant 'PAPER'
Assert-True "d172(行为): 租户名大小写不同仍判同一租户（self）" (
    -not $tgCase.ok -and $tgCase.verdict -eq 'self')
$tgCross = Resolve-AdjudicatorTenantGuard -ProducerTenant 'paper' -AdjudicatorTenant 'kernel'
Assert-True "d172(行为): 跨租户 ⇒ ok" ($tgCross.enabled -and $tgCross.ok -and $tgCross.verdict -eq 'ok')
$tgUnknown = Resolve-AdjudicatorTenantGuard -ProducerTenant '' -AdjudicatorTenant 'kernel'
Assert-True "d172(行为): 产出方读不出 ⇒ fail-closed（unknown 拒）" (
    -not $tgUnknown.ok -and $tgUnknown.verdict -eq 'unknown')
$outLegacy = Resolve-ReviewOutputPath -RepoRoot $repoRoot -RunDir 'C:\run' -RunName '20260101000000000000' -ProducerTenant 'paper'
Assert-True "d172(行为): 默认写 runDir/review.json（逐字不变）" (
    $outLegacy -eq (Join-Path 'C:\run' 'review.json'))
$outCross = Resolve-ReviewOutputPath -RepoRoot $repoRoot -RunDir 'C:\run' -RunName '20260101000000000000' `
    -ProducerTenant 'paper' -CrossTenant
Assert-True "d172(行为): 跨租户写内核区（不写租户 runDir）" (
    $outCross -eq (Join-Path $repoRoot 'ops\station-bin\reviews\paper\20260101000000000000.review.json') -and
    -not $outCross.StartsWith('C:\run'))

# === D7-P3-1 PERM（O-190 · Step 9 TDD；先验红：函数缺失只记 FAIL，不中断） ===
# ★ RULE-5 Round2（2026-12-12）：+ConvertTo-AssertionBlockText（盲判断言块文本确定性序列化）
# ★ RULE-5 Round4（2026-12-12）：+Resolve-LoadedMatch（PERM-4 已加载真值匹配本体，14 函数）
$permFns = @('ConvertTo-CanonicalJson','ConvertTo-JsonEscapedString','New-ManifestEntry','Get-InputHash',
             'Get-JudgeCapability','Get-NormalizedModelId','Get-JudgeTrimProfile',
             'Test-Perm1Product','Test-Perm2Capability','Test-Perm3Input','Test-Perm4Loaded','Get-PermissionSection',
             'ConvertTo-AssertionBlockText','Resolve-LoadedMatch')
foreach ($nm in $permFns) {
    Assert-True "perm⑨: $nm 存在" ([bool](Get-Command $nm -ErrorAction SilentlyContinue))
}
if (Get-Command New-ManifestEntry -ErrorAction SilentlyContinue) {
    $mFull = New-ManifestEntry -Role 'product' -Name 'a.txt' -Sha256 'sha256:aa' -Bytes 10 -OriginalChars 10 -JudgeChars 10 -Projection 'full'
    Assert-True "perm⑨: full ⇒ truncated=false ∧ judge=orig" ((-not $mFull.truncated) -and ($mFull.judge_chars -eq 10))
    $mTrunc = New-ManifestEntry -Role 'product' -Name 'a.txt' -Sha256 'sha256:aa' -Bytes 41000 -OriginalChars 41000 -JudgeChars 40040 -Projection 'head+tail:20000'
    Assert-True "perm⑨: head+tail ⇒ truncated=true ∧ judge≥40000" ($mTrunc.truncated -and ($mTrunc.judge_chars -ge 40000))
    $mCard = New-ManifestEntry -Role 'card' -Name '中文卡.md' -Sha256 'sha256:bb' -Bytes 1500 -OriginalChars 1500 -JudgeChars 1100 -Projection 'task+body+accept+golden'
    Assert-True "perm⑨: card ⇒ truncated=false ∧ judge=投影长" ((-not $mCard.truncated) -and ($mCard.judge_chars -eq 1100))
    $mAssert = New-ManifestEntry -Role 'assertions' -Name 'assertions' -Sha256 'sha256:cc' -Bytes 20 -OriginalChars 10 -JudgeChars 10 -Projection 'assertions-digest'
    Assert-True "perm⑨: assertions ⇒ judge=orig" ((-not $mAssert.truncated) -and ($mAssert.judge_chars -eq 10))
} else { Assert-True "perm⑨: manifest 行为用例（函数缺失）" $false }

if (Get-Command Get-InputHash -ErrorAction SilentlyContinue) {
    $manA = @($mCard, $mTrunc)
    $h1 = Get-InputHash $manA; $h2 = Get-InputHash $manA
    Assert-True "perm⑨: hash 稳定且 sha256 形" (($h1.state -eq 'ok') -and ($h1.hash -eq $h2.hash) -and ($h1.hash -match '^sha256:[0-9a-f]{64}$'))
    $mCard2 = New-ManifestEntry -Role 'card' -Name '中文卡.md' -Sha256 'sha256:bd' -Bytes 1500 -OriginalChars 1500 -JudgeChars 1100 -Projection 'task+body+accept+golden'
    Assert-True "perm⑨: 改 1 字节 ⇒ hash 变" ((Get-InputHash @($mCard2, $mTrunc)).hash -ne $h1.hash)
    $h0 = Get-InputHash @()
    Assert-True "perm⑨: 空 manifest ⇒ empty/无 hash" (($h0.state -eq 'empty') -and ($h0.hash -eq ''))
} else { Assert-True "perm⑨: hash 行为用例（函数缺失）" $false }

if (Get-Command Test-Perm1Product -ErrorAction SilentlyContinue) {
    Assert-True "perm⑨: PERM-1 同哈希 pass" ((Test-Perm1Product 'sha256:a' 'sha256:a') -eq 'pass')
    Assert-True "perm⑨: PERM-1 异哈希 fail" ((Test-Perm1Product 'sha256:a' 'sha256:b') -eq 'fail')
    Assert-True "perm⑨: PERM-1 空 before unknown" ((Test-Perm1Product '' 'sha256:b') -eq 'unknown')
    Assert-True "perm⑨: PERM-1 空 after unknown" ((Test-Perm1Product 'sha256:a' '') -eq 'unknown')
} else { Assert-True "perm⑨: PERM-1 行为用例（函数缺失）" $false }

if (Get-Command Test-Perm2Capability -ErrorAction SilentlyContinue) {
    Assert-True "perm⑨: PERM-2 http/none/na pass" ((Test-Perm2Capability @{ tools='none'; trimmed='na'; profile_sha256=$null }) -eq 'pass')
    Assert-True "perm⑨: PERM-2 cli/true/hash pass" ((Test-Perm2Capability @{ tools='cli'; trimmed='true'; profile_sha256='sha256:x' }) -eq 'pass')
    Assert-True "perm⑨: PERM-2 cli/false fail" ((Test-Perm2Capability @{ tools='cli'; trimmed='false'; profile_sha256='' }) -eq 'fail')
    Assert-True "perm⑨: PERM-2 cli/true/空 hash unknown" ((Test-Perm2Capability @{ tools='cli'; trimmed='true'; profile_sha256='' }) -eq 'unknown')
    Assert-True "perm⑨: PERM-2 none/true unknown" ((Test-Perm2Capability @{ tools='none'; trimmed='true'; profile_sha256=$null }) -eq 'unknown')
    Assert-True "perm⑨: PERM-2 非法 tools unknown" ((Test-Perm2Capability @{ tools='x'; trimmed='na'; profile_sha256=$null }) -eq 'unknown')
} else { Assert-True "perm⑨: PERM-2 行为用例（函数缺失）" $false }

if (Get-Command Test-Perm3Input -ErrorAction SilentlyContinue) {
    $manOk = @($mCard, $mTrunc)
    $hOk = Get-InputHash $manOk
    Assert-True "perm⑨: PERM-3 合法 manifest pass" ((Test-Perm3Input -Manifest $manOk -ManifestState 'ok' -InputHash $hOk.hash) -eq 'pass')
    Assert-True "perm⑨: PERM-3 记录 hash 不符 fail" ((Test-Perm3Input -Manifest $manOk -ManifestState 'ok' -InputHash 'sha256:dead') -eq 'fail')
    $mBadRole = New-ManifestEntry -Role 'producer_prompt' -Name 'p' -Sha256 'sha256:dd' -Bytes 1 -OriginalChars 1 -JudgeChars 1 -Projection 'full'
    Assert-True "perm⑨: PERM-3 非法 role fail" ((Test-Perm3Input -Manifest @($mBadRole) -ManifestState 'ok' -InputHash (Get-InputHash @($mBadRole)).hash) -eq 'fail')
    $mBadProj = @{ role='product'; name='a'; sha256='sha256:aa'; bytes=1; original_chars=1; judge_chars=1; projection='bogus'; truncated=$false }
    Assert-True "perm⑨: PERM-3 非法 projection fail" ((Test-Perm3Input -Manifest @($mBadProj) -ManifestState 'ok' -InputHash (Get-InputHash @($mBadProj)).hash) -eq 'fail')
    $mBadTrunc = New-ManifestEntry -Role 'product' -Name 'a' -Sha256 'sha256:aa' -Bytes 41000 -OriginalChars 41000 -JudgeChars 39999 -Projection 'head+tail:20000'
    Assert-True "perm⑨: PERM-3 截断不自洽 fail" ((Test-Perm3Input -Manifest @($mBadTrunc) -ManifestState 'ok' -InputHash (Get-InputHash @($mBadTrunc)).hash) -eq 'fail')
    Assert-True "perm⑨: PERM-3 card 1500/1100 pass（N1 回归钉）" ((Test-Perm3Input -Manifest @($mCard) -ManifestState 'ok' -InputHash (Get-InputHash @($mCard)).hash) -eq 'pass')
    $mCardWide = New-ManifestEntry -Role 'card' -Name 'c' -Sha256 'sha256:ee' -Bytes 1100 -OriginalChars 1100 -JudgeChars 1500 -Projection 'task+body+accept+golden'
    Assert-True "perm⑨: PERM-3 card judge>orig fail" ((Test-Perm3Input -Manifest @($mCardWide) -ManifestState 'ok' -InputHash (Get-InputHash @($mCardWide)).hash) -eq 'fail')
    # RULE-5 复审 finding#3（2026-12-12）：DESIGN §3.4 冻结口径「product 路 truncated = original_chars > 40000」是**定义式（双向）**
    #   ⇒ product 超 40000 却 full/未截断 = 违背口径（判官被喂全量长文，绕过 trim 策略）⇒ 必须机判 fail。
    $mBigFull = New-ManifestEntry -Role 'product' -Name 'big.txt' -Sha256 'sha256:ee' -Bytes 41000 -OriginalChars 41000 -JudgeChars 41000 -Projection 'full'
    Assert-True "perm⑨: PERM-3 product 超长未截断 fail（RULE-5 #3）" ((Test-Perm3Input -Manifest @($mBigFull) -ManifestState 'ok' -InputHash (Get-InputHash @($mBigFull)).hash) -eq 'fail')
    Assert-True "perm⑨: PERM-3 empty+hash fail" ((Test-Perm3Input -Manifest @() -ManifestState 'empty' -InputHash 'sha256:x') -eq 'fail')
    Assert-True "perm⑨: PERM-3 empty 无 hash pass" ((Test-Perm3Input -Manifest @() -ManifestState 'empty' -InputHash '') -eq 'pass')
    $aText = 'A1 counting'
    $aSha = 'sha256:' + (Get-Sha256Text $aText)
    $mB = New-ManifestEntry -Role 'assertions' -Name 'assertions' -Sha256 $aSha -Bytes ([Text.Encoding]::UTF8.GetByteCount($aText)) -OriginalChars $aText.Length -JudgeChars $aText.Length -Projection 'assertions-digest'
    Assert-True "perm⑨: PERM-3 盲判行 pass" ((Test-Perm3Input -Manifest $manOk -ManifestState 'ok' -InputHash $hOk.hash -BlindManifest @($mB) -BlindHash $aSha -AssertionText $aText) -eq 'pass')
    Assert-True "perm⑨: PERM-3 盲判双条 fail" ((Test-Perm3Input -Manifest $manOk -ManifestState 'ok' -InputHash $hOk.hash -BlindManifest @($mB, $mB) -BlindHash $aSha -AssertionText $aText) -eq 'fail')
    Assert-True "perm⑨: PERM-3 盲判 hash 不符 fail" ((Test-Perm3Input -Manifest $manOk -ManifestState 'ok' -InputHash $hOk.hash -BlindManifest @($mB) -BlindHash 'sha256:dead' -AssertionText $aText) -eq 'fail')
    # ★ RULE-5 Round2 复审（2026-12-12）：盲判断言块文本**确定性序列化** —— Round1 #2 的修复错用
    #   `[string]$_` 强转 PSCustomObject（Get-AssertionBlock 元素是 ConvertFrom-Json 对象）⇒ 产出
    #   PS 内部形态（@{...}/属性顺序不定）⇒ 哈希与断言内容脱钩、跨版本不可复算。修复 = 新纯函数
    #   `ConvertTo-AssertionBlockText`：冻结 4 键（id/conclusion/op/sources）固定顺序手工 JSON，
    #   **刻意不含 chain**（盲判 prompt 不给原推理 ⇒ 哈希覆盖面 = 判官输入面，Build-BlindPrompt 同源）。
    if (Get-Command ConvertTo-AssertionBlockText -ErrorAction SilentlyContinue) {
        $abObj1 = [pscustomobject]@{ id='B1'; conclusion='一句结论'; op='counting'; chain=@('步1'); sources=@('源A') }
        $abObj2 = [pscustomobject]@{ id='B2'; conclusion='第二条'; op='equivalence'; sources=@() }
        $abTextWant1 = '[{"id":"B1","conclusion":"一句结论","op":"counting","sources":["源A"]},{"id":"B2","conclusion":"第二条","op":"equivalence","sources":[]}]'
        Assert-True "perm⑨: 断言块文本 = 冻结 4 键 JSON 数组（Round2 #R1）" ((ConvertTo-AssertionBlockText @($abObj1, $abObj2)) -eq $abTextWant1)
        $abObj1x = [pscustomobject]@{ op='counting'; conclusion='一句结论'; sources=@('源A'); chain=@('步1'); id='B1' }
        Assert-True "perm⑨: 断言块文本与对象属性顺序无关（Round2 #R2）" ((ConvertTo-AssertionBlockText @($abObj1x)) -eq '[{"id":"B1","conclusion":"一句结论","op":"counting","sources":["源A"]}]')
        Assert-True "perm⑨: 断言块文本忽略 chain（Round2 #R3）" ((ConvertTo-AssertionBlockText @($abObj1)) -notmatch '步1')
        Assert-True "perm⑨: 断言块文本转义引号（Round2 #R4）" ((ConvertTo-AssertionBlockText @([pscustomobject]@{ id='B"1'; conclusion='含"引号'; op='counting'; sources=@() })) -eq '[{"id":"B\"1","conclusion":"含\"引号","op":"counting","sources":[]}]')
        Assert-True "perm⑨: 断言块文本空输入 = []（Round2 #R5）" ((ConvertTo-AssertionBlockText @()) -eq '[]')
        Assert-True "perm⑨: 断言块文本可作 blindHash 输入复算（Round2 #R6）" ((Get-Sha256Text (ConvertTo-AssertionBlockText @($abObj1))) -eq (Get-Sha256Text (ConvertTo-AssertionBlockText @($abObj1x))))
    } else { Assert-True "perm⑨: ConvertTo-AssertionBlockText 存在（Round2）" $false }
} else { Assert-True "perm⑨: PERM-3 行为用例（函数缺失）" $false }

# ★★ RULE-5 Round4 复审（2026-12-12）：PERM-4「已加载真值」的匹配本体（抽纯函数 ⇒ 可离线真跑）
#   缺陷：接线层只按 **id** 匹配快照条目，**不看 loaded 字段** ⇒ 一个 `loaded=false`（引擎报告
#   「该 id 存在但未加载」）的条目会被记成 exact ⇒ PERM-4 = pass = **假绿**（声称已加载而实际未加载）。
#   DESIGN §3.4「PERM-4（已加载真值）」+ §3.5 快照形状含 loaded + U-5「仅 studio 有 loaded ⇒ 不猜」
#   ⇒ 口径：**只认 loaded=true 的条目**；缺 loaded 字段 ⇒ 不算已加载。
if (Get-Command Resolve-LoadedMatch -ErrorAction SilentlyContinue) {
    $snapLoaded = @{ status = 'ok'; models = @(@{ id = 'qwen3.8-flash-next'; loaded = $true }) }
    $snapNotLoaded = @{ status = 'ok'; models = @(@{ id = 'qwen3.8-flash-next'; loaded = $false }) }
    $snapNoField = @{ status = 'ok'; models = @(@{ id = 'qwen3.8-flash-next' }) }
    $snapOther = @{ status = 'ok'; models = @(@{ id = 'other-model'; loaded = $true }) }
    $snapMixed = @{ status = 'ok'; models = @(@{ id = 'other-model'; loaded = $true }, @{ id = 'qwen3.8-flash-next'; loaded = $false }) }
    Assert-True "perm⑨(Round4#1): PERM-4 已加载 + 同名 ⇒ exact" ((Resolve-LoadedMatch -Snapshot $snapLoaded -JudgeId 'Qwen/Qwen3.8-Flash-Next') -eq 'exact')
    Assert-True "perm⑨(Round4#2): PERM-4 loaded=false **不算**已加载 ⇒ none" ((Resolve-LoadedMatch -Snapshot $snapNotLoaded -JudgeId 'qwen3.8-flash-next') -eq 'none')
    Assert-True "perm⑨(Round4#3): PERM-4 缺 loaded 字段 ⇒ none（U-5 不猜）" ((Resolve-LoadedMatch -Snapshot $snapNoField -JudgeId 'qwen3.8-flash-next') -eq 'none')
    # ⚠ 后缀方向：快照 id 以判官 id 结尾（站上 'qwen3.8-flash-next' vs 判官 'flash-next'）⇒ suffix
    #   （归一后取末段，版本号差异（'-1m'/'-v2'）**不是**后缀关系 ⇒ 不命中）
    Assert-True "perm⑨(Round4#4): PERM-4 后缀匹配 ⇒ suffix" ((Resolve-LoadedMatch -Snapshot $snapLoaded -JudgeId 'flash-next') -eq 'suffix')
    Assert-True "perm⑨(Round4#5): PERM-4 无快照 ⇒ none" ((Resolve-LoadedMatch -Snapshot $null -JudgeId 'x') -eq 'none')
    Assert-True "perm⑨(Round4#6): PERM-4 id 不匹配 ⇒ none" ((Resolve-LoadedMatch -Snapshot $snapOther -JudgeId 'qwen3.8-flash-next') -eq 'none')
    Assert-True "perm⑨(Round4#7): PERM-4 混合列表里未加载的同名条目不算 ⇒ none" ((Resolve-LoadedMatch -Snapshot $snapMixed -JudgeId 'qwen3.8-flash-next') -eq 'none')
    Assert-True "perm⑨(Round4#8): PERM-4 空判官 id ⇒ none" ((Resolve-LoadedMatch -Snapshot $snapLoaded -JudgeId '') -eq 'none')
    # ★ O-199（2026-12-17 真跑暴露）：真快照来自 ConvertFrom-Json（models 元素 = PSCustomObject）
    #   ⇒ 夹具必须用 PSCustomObject 形态再夹一次（@{} 测不出 `$mm['loaded']` 恒 null 的坑）。
    $snapJsonOk = '{"status":"ok","models":[{"id":"halogen-qwen3.8-flash-next","loaded":true}]}' | ConvertFrom-Json
    $snapJsonNo = '{"status":"ok","models":[{"id":"halogen-qwen3.8-flash-next","loaded":false}]}' | ConvertFrom-Json
    Assert-True "perm⑨(Round4#9): ★ConvertFrom-Json 快照（PSCustomObject）已加载 + local/ 判官 id ⇒ suffix" (
        (Resolve-LoadedMatch -Snapshot $snapJsonOk -JudgeId 'local/qwen3.8-flash-next') -eq 'suffix')
    Assert-True "perm⑨(Round4#10): ConvertFrom-Json 快照 loaded=false ⇒ none" (
        (Resolve-LoadedMatch -Snapshot $snapJsonNo -JudgeId 'local/qwen3.8-flash-next') -eq 'none')
} else { Assert-True "perm⑨: Resolve-LoadedMatch 存在（Round4）" $false }

# ★ O-199（2026-12-17）：IRL 接线钉 —— 判官 local 分支的 native opencode 调用不得让 PS5.1 EAP=Stop
#   把 stderr 横幅当 terminating error（旧形态 = EAP=Continue 包住 PS 管道调用）。
# ★ O-205（2027-01-02）：local 判官改走 Start-Process 文件重定向（stdin=judge-in.txt / stdout=judge-out.txt /
#   stderr=judge.err）⇒ 不再经 PS 管道 native 调用，O-199 的 EAP 陷阱与 PS 5.1 管道编码坑一并消失。
Assert-True "o199-1/o205-1 接线：Invoke-Judge local 分支走 Start-Process 文件重定向（stdin/stdout/stderr）" (
    $content.Contains('-RedirectStandardInput $tf') -and
    $content.Contains('-RedirectStandardOutput $outPath') -and
    $content.Contains('-RedirectStandardError $errPath'))
Assert-True "o205-2 反例：local 判官不再走 PS 管道 native 调用（无 `| & `$exe run`）" (
    -not $content.Contains('| & $exe run'))

# ★★ O-205（2027-01-02）：判官隔离两处修正 —— ① 两路 `--standalone`（不带时走后台 serve --service，
#   服务不采纳 OPENCODE_CONFIG ⇒ deny-all trim 不生效、判官以 build 全工具面运行；U-6 实测）；
#   ② local 分支超时清理（WaitForExit + taskkill /T /F；egress 站上脚本 timeout -k 10 杀进程组 + trap 清临时目录）。
Assert-True 'o205-3 接线：egress 判官站上行 = timeout -k 10 $timeoutS opencode run --standalone -m <judge.id>' (
    $content.Contains('timeout -k 10 $timeoutS opencode run --standalone -m "$($judge[''id''])"'))
Assert-True 'o205-4 接线：local 判官 runArgs = run --standalone -m $m' (
    $content.Contains("`$runArgs = @('run', '--standalone', '-m', `$m)"))
Assert-True 'o205-5 接线：local 判官 WaitForExit($timeoutMs) 超时 + taskkill /T /F 进程树' (
    $content.Contains('$proc.WaitForExit($timeoutMs)') -and
    $content.Contains('taskkill.exe') -and
    $content.Contains("'/T', '/F'"))
Assert-True 'o205-6 接线：local 判官超时返回 JUDGE_LOCAL_TIMEOUT（不可解析 ⇒ 走既有重试/失败路）' (
    $content.Contains('JUDGE_LOCAL_TIMEOUT'))
Assert-True 'o205-7 接线：egress 站上脚本 trap EXIT 清理临时目录（含超时/失败路）' (
    $content.Contains('trap ''rm -rf "`$D"'' EXIT'))
Assert-True 'o205-8 接线：local 判官超时上限取 $timeoutS（<=0 回退 600s）' (
    $content.Contains('$timeoutMs = if ($timeoutS -gt 0) { $timeoutS * 1000 } else { 600 * 1000 }'))

# ★★ RULE-5 Round3 复审（2026-12-12）：盲判段**输入面声明完整性**（接线层源文本钉）
#   Round1/Round2 只钉了 assertionText 的内容形态，没钉「落盘时声明了什么覆盖面」。实测缺口：
#   Build-BlindPrompt 喂给判官的是 TASK + CARD_BODY + ASSERTIONS，而 blind.input_manifest 只声明
#   assertions 一条 ⇒ 复算者从 review.json **无法得知** task/body 也在判官输入面；且 SKIPPED
#   （没跑）分支也执行落盘语句，靠「ConvertTo-Json 吞 null」兜底（隐式依赖）。
#   ⇒ 修复口径：仅"真构造了输入面"（$blindManifest 非空）才落 input_manifest，并补
#   input_scope（覆盖面声明）+ prompt_sha256（判官实际收到的 scrub 后全文哈希 ⇒ 完整可复算）。
$rvFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Review' }, $true))
Assert-True "perm⑨(Round3): Invoke-Review 恰一处（下面锚在这段源文本上）" ($rvFn.Count -eq 1)
$rvSrc = if ($rvFn.Count -eq 1) { $rvFn[0].Extent.Text } else { '' }
Assert-True "perm⑨(Round3#1): 盲判落盘以 `$blindManifest 为守卫（SKIPPED 不落空 manifest）" (
    $rvSrc.Contains('if ($blindSection -and $blindManifest)'))
Assert-True "perm⑨(Round3#2): 盲判段声明 input_scope（覆盖面：assertions + card(task,body)）" (
    $rvSrc.Contains("`$blindSection['input_scope']"))
Assert-True "perm⑨(Round3#3): 盲判段记 prompt_sha256（判官输入全文可复算）" (
    $rvSrc.Contains("`$blindSection['prompt_sha256']"))
Assert-True "perm⑨(Round3#4): prompt_sha256 取 scrub **后**文本（`$brp['prompt']`，非 `$blindPrompt` 原串）" (
    $rvSrc.Contains("(Get-Sha256Text ([string]`$brp['prompt']))"))
Assert-True "perm⑨(Round3#5): 不再有裸 `if (`$blindSection) { `$blindSection['input_manifest']` 形态（旧写法）" (
    -not $rvSrc.Contains("if (`$blindSection) { `$blindSection['input_manifest'] = @(`$blindEntry) }"))

# ★ RULE-5 Round5（2026-12-12）：退出码 / 灰度阻断语义
#   #R14：判官删除产物 ⇒ 写盘前 Get-FileHash 抛异常 ⇒ PERM-1 的 unknown 形态不可达，
#         review 不落盘且进程异常退出（违背「灰度只报数、不改退出码」）。
#   #R15：盲判 REJECT（提示词从未发送）仍写 prompt_sha256 ⇒ 把「拟发送文本」冒充「实际收到文本」。
$r5HashFn = @($ast.FindAll({ param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-OptionalFileSha256' }, $true))
if ($r5HashFn.Count -eq 1) { Invoke-Expression $r5HashFn[0].Extent.Text }
if (Get-Command Get-OptionalFileSha256 -ErrorAction SilentlyContinue) {
    $r5Tmp = Join-Path $env:TEMP ('r5-hash-' + [guid]::NewGuid().ToString('N') + '.txt')
    try {
        [IO.File]::WriteAllText($r5Tmp, 'abc', [Text.UTF8Encoding]::new($false))
        $r5Hash = Get-OptionalFileSha256 -Path $r5Tmp
        Assert-True "perm⑨(Round5#1): 可选哈希存在文件 ⇒ sha256 原字节口径" ($r5Hash -eq ('sha256:' + (Get-FileHash -LiteralPath $r5Tmp -Algorithm SHA256).Hash.ToLower()))
        Remove-Item -LiteralPath $r5Tmp -Force | Out-Null
        Assert-True "perm⑨(Round5#2): 产物消失 ⇒ 空哈希（不抛异常，PERM-1 可落 unknown）" ((Get-OptionalFileSha256 -Path $r5Tmp) -eq '')
    }
    finally { Remove-Item -LiteralPath $r5Tmp -Force -ErrorAction SilentlyContinue | Out-Null }
} else { Assert-True "perm⑨: Get-OptionalFileSha256 存在（Round5）" $false }
Assert-True "perm⑨(Round5#3): 两条写盘路的 after 哈希均走可选封装（不再裸 Get-FileHash）" (
    ([regex]::Matches($rvSrc, [regex]::Escape('$productAfter = Get-OptionalFileSha256 -Path $product')).Count -eq 2) -and
    ($rvSrc.Contains('$productAfter = "sha256:" + (Get-FileHash -LiteralPath $product') -eq $false))
Assert-True "perm⑨(Round5#4): 盲判 prompt_sha256 仅在 action=send 时写（REJECT 不冒充已发送）" (
    $rvSrc.Contains("if (`$brp['action'] -eq 'send') { `$blindSection['prompt_sha256']"))
Assert-True "perm⑨(Round5#5): PERM 结果不参与退出码（失败路仍只按 callCode，正常路仍 return 0）" (
    $rvSrc.Contains('if ($callCode -ge 5) { return $callCode }') -and
    $rvSrc.Contains('return 0   # advisory: score=') -and
    $rvSrc.Contains('$permSection.guard') -and
    ([regex]::Matches($rvSrc, [regex]::Escape("if (`$permSection.guard")).Count -eq 0))

# ★ RULE-5 Round6（2026-12-12）：幂等与 --overwrite —— C-41「permission 整段覆盖不累积」的回归钉。
#   此前 C-41 证据只有 Step 9 的一次真跑；若未来有人在写盘路先 Get-Content 旧文件再拼键，
#   覆盖会变成累积而无人发现 ⇒ 把「覆盖 = 全新构造」钉进夹具。
Assert-True "perm⑨(Round6#1): Get-Content `$reviewPath 全函数恰一处（仅幂等分支；写盘路不读旧文件拼接）" (
    ([regex]::Matches($rvSrc, [regex]::Escape('Get-Content $reviewPath')).Count -eq 1))
Assert-True "perm⑨(Round6#2): 两条写盘路的 review 均全新 [ordered] 构造（覆盖 = 整段替换，不累积）" (
    ([regex]::Matches($rvSrc, [regex]::Escape('$review = [ordered]@{')).Count -eq 2))
Assert-True "perm⑨(Round6#3): Set-Content `$reviewPath 恰两处（幂等分支零写盘；覆盖面 = 全文件）" (
    ([regex]::Matches($rvSrc, [regex]::Escape('Set-Content $reviewPath')).Count -eq 2))
Assert-True "perm⑨(Round6#4): 幂等守卫先于入链守卫（函数内判序：无事发生的早退不撞链）" (
    ($rvSrc.IndexOf('REVIEW_IDEMPOTENT') -ge 0) -and
    ($rvSrc.IndexOf('REVIEW_IDEMPOTENT') -lt $rvSrc.IndexOf('REJECT REVIEW_AFTER_CHAIN')))

# ★ RULE-5 Round7（2026-12-12）：legacy 兼容 —— DESIGN §3.8「缺字段 ⇒ 不判（unknown/n/a），不报红」
#   #R21：Test-Perm2Capability 对 $null Capability 索引 null 数组 ⇒ 在 agent-cli 的
#   $ErrorActionPreference='Stop' 宿主下抛 RuntimeException（击穿判据面）。⇒ null 防御 ⇒ unknown。
$r7StopNull = & { $ErrorActionPreference = 'Stop'; try { Test-Perm2Capability $null } catch { 'THROWS' } }
Assert-True "perm⑨(Round7#1): PERM-2 null capability ⇒ unknown（Stop 宿主不抛异常）" ($r7StopNull -eq 'unknown')
$r7StopEmpty = & { $ErrorActionPreference = 'Stop'; try { Test-Perm2Capability @{} } catch { 'THROWS' } }
Assert-True "perm⑨(Round7#2): PERM-2 空 capability 表 ⇒ unknown" ($r7StopEmpty -eq 'unknown')

if (Get-Command Test-Perm4Loaded -ErrorAction SilentlyContinue) {
    Assert-True "perm⑨: PERM-4 ok+exact pass" ((Test-Perm4Loaded @{ status='ok' } 'exact') -eq 'pass')
    Assert-True "perm⑨: PERM-4 ok+suffix pass" ((Test-Perm4Loaded @{ status='ok' } 'suffix') -eq 'pass')
    Assert-True "perm⑨: PERM-4 ok+none fail" ((Test-Perm4Loaded @{ status='ok' } 'none') -eq 'fail')
    Assert-True "perm⑨: PERM-4 无快照 n/a" ((Test-Perm4Loaded $null '') -eq 'n/a')
    Assert-True "perm⑨: PERM-4 unknown" ((Test-Perm4Loaded @{ status='unknown' } 'none') -eq 'unknown')
} else { Assert-True "perm⑨: PERM-4 行为用例（函数缺失）" $false }

if (Get-Command Get-NormalizedModelId -ErrorAction SilentlyContinue) {
    Assert-True "perm⑨: 归一 vendor/model" ((Get-NormalizedModelId 'Vendor/Qwen4-35B') -eq 'qwen4-35b')
    Assert-True "perm⑨: 归一 host:port/model" ((Get-NormalizedModelId 'h:8080/M') -eq 'm')
} else { Assert-True "perm⑨: 归一行為用例（函数缺失）" $false }

if (Get-Command Get-JudgeCapability -ErrorAction SilentlyContinue) {
    $cHttp = Get-JudgeCapability -Judge @{ type='http' }
    Assert-True "perm⑨: capability http ⇒ none/na" (($cHttp.transport -eq 'http') -and ($cHttp.tools -eq 'none') -and ($cHttp.trimmed -eq 'na'))
    $cCli = Get-JudgeCapability -Judge @{ type='egress' } -Trimmed 'true' -ProfileSha 'sha256:x'
    Assert-True "perm⑨: capability egress ⇒ cli/true" (($cCli.tools -eq 'cli') -and ($cCli.trimmed -eq 'true') -and ($cCli.profile_sha256 -eq 'sha256:x'))
    $cMiss = Get-JudgeCapability -Judge @{ type='local' }
    Assert-True "perm⑨: capability 缺 trimmed ⇒ unknown" (($cMiss.tools -eq 'cli') -and ($cMiss.trimmed -eq 'unknown'))
} else { Assert-True "perm⑨: capability 行为用例（函数缺失）" $false }

if (Get-Command Get-JudgeTrimProfile -ErrorAction SilentlyContinue) {
    $tp = Get-JudgeTrimProfile -Transport 'egress'
    Assert-True "perm⑨: trim profile 有 permission 且 hash 可复算" (
        $tp.text.Contains('"permission"') -and ($tp.sha256 -eq ('sha256:' + (Get-Sha256Text $tp.text))))
} else { Assert-True "perm⑨: trim profile 行为用例（函数缺失）" $false }

if (Get-Command Get-PermissionSection -ErrorAction SilentlyContinue) {
    $manS = @($mCard, $mTrunc); $hS = Get-InputHash $manS
    $sec = Get-PermissionSection -BeforeSha 'sha256:a' -AfterSha 'sha256:a' -Capability @{ tools='none'; trimmed='na'; profile_sha256=$null } `
        -Manifest $manS -ManifestState 'ok' -InputHash $hS.hash -Snapshot $null -Match ''
    Assert-True "perm⑨: section product.mutated=false" (-not $sec.product.mutated)
    Assert-True "perm⑨: section guard 四态齐" (($sec.guard['PERM-1'] -eq 'pass') -and ($sec.guard['PERM-2'] -eq 'pass') -and ($sec.guard['PERM-3'] -eq 'pass') -and ($sec.guard['PERM-4'] -eq 'n/a'))
} else { Assert-True "perm⑨: section 行为用例（函数缺失）" $false }

# ══ P-008 / graph-shard-dependency：`needs=` 执行面（乙 / 甲1 / 甲2）离线夹具 ══
#   被测 = 真 `Invoke-SplitTask`（早退闸 / 波次派发 / 失败传播 / 搬运接线）+ 纯函数 `Get-SplitWaves` 等。
#   最小桩：`Start-Process`（记录调用 + 可控 rc，绝不真起子进程）、`Resolve-Model`/`Get-BackendEgress`/
#   `Get-SensitivityBackendReject`（不触真路由表）；其余全走真函数。
$script:SplitOpsDir = $PSScriptRoot
# P-008 甲1（2027-01-02）：波次唯一计算点（纯函数）—— 旧实现缺失时落「恒单波」桩（先验红：分层用例当场红）
$gwFn = @($fns) | Where-Object { $_.Name -eq 'Get-SplitWaves' } | Select-Object -First 1
if ($gwFn) { Invoke-Expression $gwFn.Extent.Text }
else { function Get-SplitWaves { param([object[]]$Edges, [int]$ShardCount) return @{ ok = $true; waves = @(,@(1..$ShardCount)); width_max = $ShardCount; reasons = @() } } }
$splitFnAst = @($fns) | Where-Object { $_.Name -eq 'Invoke-SplitTask' } | Select-Object -First 1
if (-not $splitFnAst) { throw 'Invoke-SplitTask not found in agent-cli.ps1' }
# Invoke-Expression 提取的函数体在 PS5.1 下 $MyInvocation.MyCommand.Path 为空 ⇒ 以真实路径字面量代入（仅夹具内）
$splitSrc = $splitFnAst.Extent.Text.Replace('$MyInvocation.MyCommand.Path', ("'" + (Join-Path $script:SplitOpsDir 'agent-cli.ps1') + "'"))
Invoke-Expression $splitSrc
foreach ($nm in @('Assert-AgentOutWritable')) {
    $f = @($fns) | Where-Object { $_.Name -eq $nm } | Select-Object -First 1
    if ($f) { Invoke-Expression $f.Extent.Text }
}
function Resolve-Model { param([string]$m) return @{ id = 'stub-model'; cli = 'opencode' } }
function Get-BackendEgress { param($id) return $false }
function Get-SensitivityBackendReject { param($sensitivity, $backendEgress) return '' }
$Script:RUN_TOKEN = 'p008test'
$Script:TMP_ROOT = Join-Path $env:TEMP 'agent-cli-p008-test'
if (-not (Test-Path $Script:TMP_ROOT)) { New-Item -ItemType Directory -Path $Script:TMP_ROOT -Force | Out-Null }
$splitTmpProj = Join-Path $env:TEMP 'agent-cli-p008-proj'
if (-not (Test-Path (Join-Path $splitTmpProj 'agent-out'))) { New-Item -ItemType Directory -Path (Join-Path $splitTmpProj 'agent-out') -Force | Out-Null }
$Script:PROJECTS = @{ 'p008test' = $splitTmpProj }
$Script:SplitSpawnLog = New-Object System.Collections.ArrayList
$Script:SplitSpawnRc = @{}
$Script:SplitOmitTaskDone = $false
$Script:SplitAttachSeen = @{}
function Start-Process {
    param([string]$FilePath, [object[]]$ArgumentList, [string]$RedirectStandardOutput, [string]$RedirectStandardError, [string]$WindowStyle, [switch]$PassThru)
    $al = @($ArgumentList | ForEach-Object { [string]$_ })
    $cardArg = ''
    for ($k = 0; $k -lt $al.Count - 1; $k++) { if ($al[$k] -eq '--card') { $cardArg = $al[$k + 1].Trim('"') } }
    $shard = if ($cardArg -match 'shard(\d+)\.md$') { [int]$Matches[1] } else { 0 }
    $att = @()
    for ($k = 0; $k -lt $al.Count - 1; $k++) { if ($al[$k] -eq '--Attach') { $att += $al[$k + 1].Trim('"') } }
    [void]$Script:SplitSpawnLog.Add(@{ shard = $shard; card = $cardArg; args = $al; attach = @($att) })
    $rc = 0
    if ($Script:SplitSpawnRc.ContainsKey($shard)) { $rc = [int]$Script:SplitSpawnRc[$shard] }
    $fakeRun = Join-Path $splitTmpProj ("agent-out\\shard$shard-run")
    if (-not (Test-Path $fakeRun)) { New-Item -ItemType Directory -Path $fakeRun -Force | Out-Null }
    if ($RedirectStandardOutput) {
        if ($Script:SplitOmitTaskDone) { Set-Content -Path $RedirectStandardOutput -Value "stub log shard$shard" -Encoding utf8 }
        else { Set-Content -Path $RedirectStandardOutput -Value ("stub log shard$shard`nTASK_DONE dir=$fakeRun exit=$rc") -Encoding utf8 }
    }
    $fake = New-Object psobject
    $fake | Add-Member -MemberType NoteProperty -Name Id -Value (1000 + $shard)
    $fake | Add-Member -MemberType NoteProperty -Name ExitCode -Value $rc
    $fake | Add-Member -MemberType ScriptMethod -Name Refresh -Value { }
    $fake | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { return $true }
    return $fake
}
function New-SplitTestCard {
    param([string]$Name, [string[]]$Decompose, [bool]$Manifest = $false, [string]$DigestMode = '', [switch]$TwoSubjects)
    $p = Join-Path $env:TEMP ("agent-cli-p008-card-$Name.md")
    $lines = @('---', 'model: stub-model', 'sensitivity: public', 'readonly: true', 'timeout_s: 30', 'accept:', '  - test -s out/x.txt', 'decompose:')
    foreach ($d in $Decompose) { $lines += "  - $d" }
    if ($Manifest) {
        $lines += 'evidence-manifest:'
        $lines += '  version: 1'
        $lines += '  subjects:'
        $lines += '    - name: shard-written'
        $lines += '      path: shard-written.txt'
        $lines += '      state: out/shard-written.txt'
        if ($DigestMode) { $lines += "      digest: $DigestMode" }
        if ($TwoSubjects) {
            $lines += '    - name: shard-missing'
            $lines += '      path: missing.txt'
            $lines += '      state: out/missing.txt'
        }
    }
    $lines += '---'
    $lines += ''
    $lines += 'stub body'
    [System.IO.File]::WriteAllLines($p, $lines, (New-Object System.Text.UTF8Encoding $true))
    return $p
}
function Invoke-SplitCapture {
    param([string]$Card)
    # Invoke-Expression 提取的函数体在 PS5.1 下看不到脚本级 $PSScriptRoot（实测为空）⇒ 经动态作用域注入
    $PSScriptRoot = $script:SplitOpsDir
    $all = & { Invoke-SplitTask -proj 'p008test' -card $Card } 6>&1
    $rc = 0
    $ints = @($all | Where-Object { $_ -is [int] })
    if ($ints.Count -gt 0) { $rc = [int]$ints[-1] }
    $txt = (@($all | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n")
    return @{ rc = $rc; out = $txt }
}

# ── NEEDS-乙①–④（乙期：带 needs 一律响亮拒绝、零子进程；空 needs= 视作未声明；坏声明仍先报 FAIL）──
$Script:SplitSpawnLog.Clear()
$cardYi1 = New-SplitTestCard -Name 'yi1' -Decompose @('subject=路由层 | 说明路由层', 'subject=缓存层 | needs=路由层 | 说明缓存层')
$rYi1 = Invoke-SplitCapture -Card $cardYi1
Assert-True "NEEDS-乙①（甲1 起：按波次派发）: 带 1 条 needs ⇒ exit 0 · 不再拒 · 派发 2 片（波次 [[1],[2]]）" (
    ($rYi1.rc -eq 0) -and ($rYi1.out -notmatch 'SPLIT_NEEDS_UNSUPPORTED') -and ($Script:SplitSpawnLog.Count -eq 2))

$Script:SplitSpawnLog.Clear()
$cardYi2 = New-SplitTestCard -Name 'yi2' -Decompose @('subject=A层 | 说明A', 'subject=B层 | needs=A层 | 说明B', 'subject=C层 | needs=A层,B层 | 说明C')
$rYi2 = Invoke-SplitCapture -Card $cardYi2
Assert-True "NEEDS-乙②（甲1 起：按波次派发）: 带 2 条 needs（3 片）⇒ exit 0 · 派发 3 片（波次 [[1],[2,3]]）" (
    ($rYi2.rc -eq 0) -and ($rYi2.out -notmatch 'SPLIT_NEEDS_UNSUPPORTED') -and ($Script:SplitSpawnLog.Count -eq 3))

$Script:SplitSpawnLog.Clear()
$cardYi3 = New-SplitTestCard -Name 'yi3' -Decompose @('subject=A层 | needs= | 任务A', 'subject=B层 | 任务B')
$rYi3 = Invoke-SplitCapture -Card $cardYi3
Assert-True "NEEDS-乙③: 带 needs 但全空 ⇒ 视作未声明（不拒；走无 needs 原路，派发 2 片）" (
    ($rYi3.rc -eq 0) -and ($rYi3.out -notmatch 'SPLIT_NEEDS_UNSUPPORTED') -and ($Script:SplitSpawnLog.Count -eq 2))

$Script:SplitSpawnLog.Clear()
$cardYi4 = New-SplitTestCard -Name 'yi4' -Decompose @('subject=A层 | 任务A', 'subject=B层 | needs=不存在 | 任务B')
$rYi4 = Invoke-SplitCapture -Card $cardYi4
Assert-True "NEEDS-乙④: 带 needs 且坏声明（悬空）⇒ 先报 SPLIT_NEEDS_FAIL（非 UNSUPPORTED）· exit 2 · 零子进程" (
    ($rYi4.rc -eq 2) -and ($rYi4.out -match 'SPLIT_NEEDS_FAIL') -and ($rYi4.out -notmatch 'SPLIT_NEEDS_UNSUPPORTED') -and ($Script:SplitSpawnLog.Count -eq 0))

# ── WAVES①–⑩（甲1 纯函数 `Get-SplitWaves`：Kahn 分层 + width_max + fail-closed）──
$wv0 = Get-SplitWaves -Edges @() -ShardCount 3
Assert-True "WAVES①: 无边 3 片 ⇒ 单波 [[1,2,3]] · width_max=3 · ok" (
    $wv0.ok -and (@($wv0.waves).Count -eq 1) -and ((@($wv0.waves[0]) -join ',') -eq '1,2,3') -and ($wv0.width_max -eq 3))
$wvChain = Get-SplitWaves -Edges @(@{ from = 2; to_idx = 1 }, @{ from = 3; to_idx = 2 }) -ShardCount 3
Assert-True "WAVES②(链): 2→1、3→2 ⇒ [[1],[2],[3]] · width_max=1" (
    $wvChain.ok -and (@($wvChain.waves).Count -eq 3) -and ((@($wvChain.waves[0]) -join ',') -eq '1') -and ((@($wvChain.waves[1]) -join ',') -eq '2') -and ((@($wvChain.waves[2]) -join ',') -eq '3') -and ($wvChain.width_max -eq 1))
Assert-True "WAVES⑧(先验红·同源对照): 恒单波桩在链输入上为假（waves.Count=1≠3 / width_max=3≠1）⇒ ② 非恒真" (
    (@($wvChain.waves).Count -ne 1) -and ($wvChain.width_max -ne 3))
$wvDia = Get-SplitWaves -Edges @(@{ from = 2; to_idx = 1 }, @{ from = 3; to_idx = 1 }, @{ from = 4; to_idx = 2 }, @{ from = 4; to_idx = 3 }) -ShardCount 4
Assert-True "WAVES③(菱形): 2,3→1；4→2,3 ⇒ [[1],[2,3],[4]] · width_max=2" (
    $wvDia.ok -and (@($wvDia.waves).Count -eq 3) -and ((@($wvDia.waves[0]) -join ',') -eq '1') -and ((@($wvDia.waves[1]) -join ',') -eq '2,3') -and ((@($wvDia.waves[2]) -join ',') -eq '4') -and ($wvDia.width_max -eq 2))
$wvMulti = Get-SplitWaves -Edges @(@{ from = 3; to_idx = 1 }, @{ from = 3; to_idx = 2 }) -ShardCount 3
Assert-True "WAVES④(多入边): 3→1,2 ⇒ [[1,2],[3]] · width_max=2" (
    $wvMulti.ok -and (@($wvMulti.waves).Count -eq 2) -and ((@($wvMulti.waves[0]) -join ',') -eq '1,2') -and ((@($wvMulti.waves[1]) -join ',') -eq '3') -and ($wvMulti.width_max -eq 2))
$wvBad = Get-SplitWaves -Edges @(@{ from = 1; to_idx = 5 }) -ShardCount 3
Assert-True "WAVES⑤(越界边): to_idx=5 > ShardCount=3 ⇒ ok=false · waves 空" (
    (-not $wvBad.ok) -and (@($wvBad.waves).Count -eq 0))
$wvZero = Get-SplitWaves -Edges @() -ShardCount 0
Assert-True "WAVES⑥(边界): ShardCount=0 ⇒ ok=false（fail-closed）" (
    (-not $wvZero.ok) -and (@($wvZero.waves).Count -eq 0))
$wvCycle = Get-SplitWaves -Edges @(@{ from = 1; to_idx = 2 }, @{ from = 2; to_idx = 1 }) -ShardCount 2
Assert-True "WAVES⑦(自造环): 1→2、2→1 ⇒ ok=false · reasons 非空" (
    (-not $wvCycle.ok) -and (@($wvCycle.reasons).Count -gt 0))
$wvShuf = Get-SplitWaves -Edges @(@{ from = 3; to_idx = 2 }, @{ from = 2; to_idx = 1 }) -ShardCount 3
Assert-True "WAVES⑨(确定性): 边序打乱 ⇒ 波次与 ② 相同（[[1],[2],[3]]）" (
    $wvShuf.ok -and (@($wvShuf.waves).Count -eq 3) -and ((@($wvShuf.waves[0]) -join ',') -eq '1'))
$wvOne = Get-SplitWaves -Edges @() -ShardCount 1
Assert-True "WAVES⑩(单节点): 1 片无边 ⇒ [[1]] · width_max=1" (
    $wvOne.ok -and (@($wvOne.waves).Count -eq 1) -and ((@($wvOne.waves[0]) -join ',') -eq '1') -and ($wvOne.width_max -eq 1))

# ── O141-split⑩–⑫（甲1：波次派发 + 宽度判据 + 唯一计算点结构护栏）──
$Script:SplitSpawnRc = @{}
$Script:SplitSpawnLog.Clear()
$cardSerial = New-SplitTestCard -Name 'serial4' -Decompose @('subject=S1 | 任务1', 'subject=S2 | needs=S1 | 任务2', 'subject=S3 | needs=S2 | 任务3', 'subject=S4 | needs=S3 | 任务4')
$rSerial = Invoke-SplitCapture -Card $cardSerial
Assert-True "O141-split⑩(串行链 4 片/宽度1): 不再 SPLIT_INFEASIBLE/UNSUPPORTED ⇒ exit 0 · 派发 4 片 · 波次 [[1],[2],[3],[4]]" (
    ($rSerial.rc -eq 0) -and ($rSerial.out -notmatch 'SPLIT_INFEASIBLE') -and ($Script:SplitSpawnLog.Count -eq 4) -and
    ((@($Script:SplitSpawnLog | ForEach-Object { $_.shard }) -join ',') -eq '1,2,3,4'))
$Script:SplitSpawnLog.Clear()
$cardWide = New-SplitTestCard -Name 'wide4' -Decompose @('subject=W1 | 任务1', 'subject=W2 | 任务2', 'subject=W3 | 任务3', 'subject=W4 | 任务4')
$rWide = Invoke-SplitCapture -Card $cardWide
Assert-True "O141-split⑪(宽度 4 > 容量 3): exit 18 · 日志含 wave #1 width 4 · 零子进程" (
    ($rWide.rc -eq 18) -and ($rWide.out -match 'wave #1 width 4') -and ($Script:SplitSpawnLog.Count -eq 0))
$splitFnNow = @($fns) | Where-Object { $_.Name -eq 'Invoke-SplitTask' } | Select-Object -First 1
$splitFnTxt = $splitFnNow.Extent.Text
Assert-True "O141-split⑫(结构·唯一计算点): Invoke-SplitTask 调 Get-SplitWaves / Get-SplitDispatchPlan -Width，且无就地 Kahn（indeg）实现" (
    $splitFnTxt.Contains('Get-SplitWaves -Edges $needChk.edges -ShardCount $shards.Count') -and
    $splitFnTxt.Contains('Get-SplitDispatchPlan -Width') -and
    (-not ($splitFnTxt -match '\bindeg\b')) -and
    $splitFnTxt.Contains("`$join['waves'] = @(`$wavesInfo.waves)"))

# ── NEEDS-甲1（失败传播：上游 rc≠0 ⇒ 下游不派发 · SPLIT_SKIPPED · 整体 rc=1）──
$Script:SplitSpawnLog.Clear()
$Script:SplitSpawnRc = @{ 1 = 1 }
$cardFail = New-SplitTestCard -Name 'failchain' -Decompose @('subject=F1 | 任务1', 'subject=F2 | needs=F1 | 任务2', 'subject=F3 | needs=F2 | 任务3')
$rFail = Invoke-SplitCapture -Card $cardFail
$spawnedFail = @($Script:SplitSpawnLog | ForEach-Object { $_.shard }) -join ','
Assert-True "NEEDS-甲1(失败传播): 片1 rc=1 ⇒ 片2/3 不派发（仅派发 shard 1）· SPLIT_SKIPPED · 整体 rc=1" (
    ($rFail.rc -eq 1) -and ($spawnedFail -eq '1') -and ($rFail.out -match 'SPLIT_SKIPPED shard=2 needs=F1 upstream=shard1 rc=1') -and ($rFail.out -match 'SPLIT_SKIPPED shard=3 needs=F2 upstream=shard2 rc=-1'))
$lastSplitDir = Get-ChildItem (Join-Path $splitTmpProj 'agent-out') -Directory -Filter 'split-*' | Sort-Object LastWriteTime | Select-Object -Last 1
$lastJoin = if ($lastSplitDir) { Get-Content (Join-Path $lastSplitDir.FullName 'join.json') -Raw | ConvertFrom-Json } else { $null }
Assert-True "NEEDS-甲1(join.json): skipped_count=2 · status=skipped · waves=[[1],[2],[3]] · width_max=1" (
    $lastJoin -and ($lastJoin.skipped_count -eq 2) -and ($lastJoin.status -eq 'skipped') -and (@($lastJoin.waves).Count -eq 3) -and ($lastJoin.width_max -eq 1))
$mergedFail = if ($lastSplitDir) { Get-Content (Join-Path $lastSplitDir.FullName 'merged-output.txt') -Raw } else { '' }
Assert-True "NEEDS-甲1(merged): 跳过片写占位行 rc=SKIPPED（不伪装成通过）" (
    ($mergedFail -match 'shard 2 \(skipped\) rc=SKIPPED') -and ($mergedFail -match 'shard 3 \(skipped\) rc=SKIPPED'))
$Script:SplitSpawnRc = @{}

# ── XPORT①–⑥（甲2：manifest 派生 + 波末回收 + --Attach 注入 + digest 校验）──
$Script:SplitStationWork = Join-Path $env:TEMP 'agent-cli-p008-workroot'
if (Test-Path $Script:SplitStationWork) { Remove-Item $Script:SplitStationWork -Recurse -Force }
New-Item -ItemType Directory -Path (Join-Path $Script:SplitStationWork 'out') -Force | Out-Null
Set-Content -Path (Join-Path $Script:SplitStationWork 'out/shard-written.txt') -Value 'upstream product v1' -Encoding utf8
function Invoke-EvmStatePull {
    param($Subjects, [string]$RunDir, [string]$WorkRoot, [string]$HostName = '', [string]$RemoteUser = '')
    $pulled = 0; $rejected = 0
    foreach ($sub in @($Subjects)) {
        $st = ([string]$sub['state']).Trim()
        $rp = ([string]$sub['path']).Trim()
        if (-not $st -or -not $rp) { continue }
        $src = Join-Path $Script:SplitStationWork $st
        $dst = Join-Path $RunDir $rp
        if (Test-Path -LiteralPath $src) {
            $dDir = Split-Path $dst -Parent
            if (-not (Test-Path $dDir)) { New-Item -ItemType Directory -Path $dDir -Force | Out-Null }
            Copy-Item -LiteralPath $src -Destination $dst -Force
            $pulled++
        } else { $rejected++ }
    }
    return [ordered]@{ pulled = $pulled; rejected = $rejected }
}

$Script:SplitSpawnRc = @{}
$Script:SplitSpawnLog.Clear()
$cardX1 = New-SplitTestCard -Name 'xport1' -Manifest $true -Decompose @('subject=X1 | 任务1', 'subject=X2 | needs=X1 | 任务2')
Remove-Item -LiteralPath (Join-Path $Script:SplitStationWork 'out/shard-written.txt') -Force -ErrorAction SilentlyContinue
$rX1 = Invoke-SplitCapture -Card $cardX1
Assert-True "XPORT①(上游零产物): 回收 0 件 ⇒ SPLIT_PRODUCT_MISSING · 中止后续波次（仅派发 shard 1）· rc=1" (
    ($rX1.rc -eq 1) -and ($rX1.out -match 'SPLIT_PRODUCT_MISSING: shard=1') -and ($Script:SplitSpawnLog.Count -eq 1))
Set-Content -Path (Join-Path $Script:SplitStationWork 'out/shard-written.txt') -Value 'upstream product v1' -Encoding utf8

$Script:SplitSpawnLog.Clear()
$cardX2 = New-SplitTestCard -Name 'xport2' -Manifest $true -DigestMode ('sha256:' + ('0' * 64)) -Decompose @('subject=X1 | 任务1', 'subject=X2 | needs=X1 | 任务2')
$rX2 = Invoke-SplitCapture -Card $cardX2
Assert-True "XPORT②(摘要不符): digest 显式声明且不符 ⇒ SPLIT_DIGEST_MISMATCH · 中止（仅派发 shard 1）· rc=1" (
    ($rX2.rc -eq 1) -and ($rX2.out -match 'SPLIT_DIGEST_MISMATCH: shard=1') -and ($Script:SplitSpawnLog.Count -eq 1))

$Script:SplitSpawnLog.Clear()
$cardX3 = New-SplitTestCard -Name 'xport3' -Manifest $true -Decompose @('subject=X1 | 任务1', 'subject=X2 | needs=X1 | 任务2')
$rX3 = Invoke-SplitCapture -Card $cardX3
$x3Spawn = @($Script:SplitSpawnLog | Where-Object { $_.shard -eq 2 })
$x3Attach = @()
if ($x3Spawn.Count -gt 0) { $x3Attach = @($x3Spawn[0].attach | ForEach-Object { [string]$_ }) }
Assert-True "XPORT③(产物可见): 正常回收 + 依赖片 --Attach 注入（attach 目录含上游件）· rc=0 · 派发 2 片" (
    ($rX3.rc -eq 0) -and ($Script:SplitSpawnLog.Count -eq 2) -and ($x3Attach.Count -eq 1) -and
    (Test-Path (Join-Path $x3Attach[0] 'shard-written.txt')))
Assert-True "XPORT⑥(跨站路径): attach 目录位于 split-<cid>/attach/shard1" (
    ($x3Attach.Count -eq 1) -and ($x3Attach[0] -match 'split-[^\\/]+[\\/]attach[\\/]shard1$'))
$x3SubDir = Join-Path $Script:TMP_ROOT 'split-agent-cli-p008-card-xport3'
$x3Shard2Card = if (Test-Path (Join-Path $x3SubDir 'shard2.md')) { Get-Content (Join-Path $x3SubDir 'shard2.md') -Raw } else { '' }
$x3Shard1Card = if (Test-Path (Join-Path $x3SubDir 'shard1.md')) { Get-Content (Join-Path $x3SubDir 'shard1.md') -Raw } else { '' }
Assert-True "XPORT③(T5 派生): 仅带 needs 的子卡（shard2）派生 evidence-manifest；无 needs 的 shard1 不派生" (
    ($x3Shard2Card -match 'evidence-manifest:') -and ($x3Shard1Card -notmatch 'evidence-manifest:'))

$Script:SplitSpawnLog.Clear()
$cardX4 = New-SplitTestCard -Name 'xport4' -Manifest $false -Decompose @('subject=X1 | 任务1', 'subject=X2 | needs=X1 | 任务2')
$rX4 = Invoke-SplitCapture -Card $cardX4
$x4SubDir = Join-Path $Script:TMP_ROOT 'split-agent-cli-p008-card-xport4'
$x4Shard2Card = if (Test-Path (Join-Path $x4SubDir 'shard2.md')) { Get-Content (Join-Path $x4SubDir 'shard2.md') -Raw } else { '' }
$x4AttachCount = @($Script:SplitSpawnLog | Where-Object { $_.shard -eq 2 } | ForEach-Object { @($_.attach).Count } | Measure-Object -Sum).Sum
Assert-True "XPORT④(无 manifest): 不派生、不改子卡、无 --Attach；行为与甲1一致（rc=0 · 派发 2 片）" (
    ($rX4.rc -eq 0) -and ($Script:SplitSpawnLog.Count -eq 2) -and ($x4Shard2Card -notmatch 'evidence-manifest:') -and ([int]$x4AttachCount -eq 0))

$Script:SplitSpawnLog.Clear()
$cardX5 = New-SplitTestCard -Name 'xport5' -Manifest $true -Decompose @('subject=X1 | 任务1', 'subject=X2 | 任务2')
$rX5 = Invoke-SplitCapture -Card $cardX5
$x5SubDir = Join-Path $Script:TMP_ROOT 'split-agent-cli-p008-card-xport5'
$x5Shard1Card = if (Test-Path (Join-Path $x5SubDir 'shard1.md')) { Get-Content (Join-Path $x5SubDir 'shard1.md') -Raw } else { '' }
$x5AttachCount = @($Script:SplitSpawnLog | ForEach-Object { @($_.attach).Count } | Measure-Object -Sum).Sum
Assert-True "XPORT⑤(无 needs 零变化): 子卡 front-matter 不派生 manifest、无 --Attach；rc=0" (
    ($rX5.rc -eq 0) -and ($x5Shard1Card -notmatch 'evidence-manifest:') -and ([int]$x5AttachCount -eq 0))

# ── XPORT⑦（ERR-7：SPLIT_TRANSFER_FAIL —— 日志缺 TASK_DONE dir / 回收不全）──
$Script:SplitSpawnRc = @{}
$Script:SplitOmitTaskDone = $true
$Script:SplitSpawnLog.Clear()
$cardX7a = New-SplitTestCard -Name 'xport7a' -Manifest $true -Decompose @('subject=X1 | 任务1', 'subject=X2 | needs=X1 | 任务2')
$rX7a = Invoke-SplitCapture -Card $cardX7a
$Script:SplitOmitTaskDone = $false
Assert-True "XPORT⑦a(ERR-7 通道失败): 日志缺 TASK_DONE dir ⇒ SPLIT_TRANSFER_FAIL · 中止后续波次（仅派发 shard 1）· rc=1" (
    ($rX7a.rc -eq 1) -and ($rX7a.out -match 'SPLIT_TRANSFER_FAIL: shard=1') -and ($Script:SplitSpawnLog.Count -eq 1))
$Script:SplitSpawnLog.Clear()
$cardX7b = New-SplitTestCard -Name 'xport7b' -Manifest $true -TwoSubjects -Decompose @('subject=X1 | 任务1', 'subject=X2 | needs=X1 | 任务2')
$rX7b = Invoke-SplitCapture -Card $cardX7b
Assert-True "XPORT⑦b(ERR-7 回收不全): 2 声明件仅回收 1 ⇒ SPLIT_TRANSFER_FAIL 回收不全 pulled=1 expected=2 · rc=1" (
    ($rX7b.rc -eq 1) -and ($rX7b.out -match 'SPLIT_TRANSFER_FAIL: shard=1 回收不全 pulled=1 expected=2') -and ($Script:SplitSpawnLog.Count -eq 1))
$Script:SplitSpawnRc = @{}

Write-Host "--------------------------------"
Write-Host "FM_GOLDEN_TEST pass=$pass fail=$fail"
exit $(if ($fail -eq 0) { 0 } else { 1 })