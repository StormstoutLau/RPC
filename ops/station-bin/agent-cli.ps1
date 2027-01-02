# ============================================================================
# agent-cli.ps1 - D6 agent-cli wrapper (Microsoft PowerShell 5.1)
# Main console -> two-node agent CLI cross-project invocation.
# T1 scope (D6 IMPL v1.2): skeleton + ROUTE_TABLE + Invoke-RemoteScript + workspace cmd
#   workspace <proj> --create | --sync | --archive
#   (task cmd in T3; review/collect phase 2)
# Rules (D6): R14 remote cmd always script-on-disk; tar = Git Bash GNU tar (S1);
#             .agentsync patterns -> --exclude; NOTE: source kept ASCII-only for PS5.1
# ============================================================================

[CmdletBinding()]
param(
    [Parameter(Position=0)][string]$Command = '',
    [Parameter(Position=1)][string]$Proj = '',
    [switch]$Create,
    [switch]$Sync,
    [switch]$Archive,
    [string]$Type = '',          # .agentsync template: python|cpp|doc|lean4
    [string]$HostName = '',      # target station override: B|A (default B)
    [string]$KeyFile = '',       # ssh key (optional)
    [string]$Model = '',         # route cmd: model alias or full id
    [string]$Sensitivity = '',   # route cmd: public|sanitized|local-only
    [string]$Act = '',           # lock cmd: acquire|release|status
    [int]$Hold = 0,              # lock cmd: seconds to hold after acquire (A9 test)
    [string]$RemoteHost = '',    # lock cmd: actual remote host; default B
    [string]$Card = '',          # task cmd: path to task card md
    [string[]]$Attach = @(),     # task cmd: attachment files/dirs -> workspace .attach/ (O-01)
    [string]$Complexity = '',    # task cmd: auto|short|standard|long -> 6.4 complexity profile
    [string]$TaskType = '',      # task cmd: code|reason|concept|numeric|doc -> 6.4 thinking/template
    [int]$EngineCtxHint = 0,     # route cmd (test): simulate engine n_ctx to exercise clamp (radical fix B); 0=off
    [string]$RunId = '',         # review cmd (O-16): target runDir ts; empty -> newest completed run
    [int]$Judges = 0,            # review cmd (D7-P3-2 2026-12-13): 判官数 1-3；0=未指定（卡面 review-judges > 默认 1）
    [switch]$Overwrite,          # review cmd (O-16): allow re-review overwriting existing review.json
    [switch]$AllowAfterChain, [switch]$AllowL1Red, [switch]$AllowSelfReview,    # review cmd: AllowAfterChain(O-140 裁甲) · AllowL1Red+AllowSelfReview(★ O-157 甲2 2026-10-08 **补接线** —— 此前两处 usage 都写了它们，但**顶层无声明、调用点也没传** ⇒ 形参绑定即失败 = 通道完全不可达)
    [switch]$SlotAllowBusy,      # O-25 P1: allow task dispatch even if target engine /slots busy
    [string]$Cli = ''            # task cmd (O-15): executor selector: ''(auto by route/card) | opencode | claude (控制台本地备路)
)

# ---------------- constants / env ----------------
$ErrorActionPreference = 'Stop'
$Script:GNU_TAR = 'C:\Program Files\Git\usr\bin\tar.exe'   # S1: not Win10 bsdtar
$Script:REMOTE_USER = 'scott-lau'
$Script:WORKSPACE_ROOT = "/home/$($Script:REMOTE_USER)/agent-workspaces"
$Script:WORKSPACE_ARCHIVE_ROOT = "/home/$($Script:REMOTE_USER)/agent-workspaces-archive"   # O-02 (2026-09-14): archive snapshot root
# ★★ 2026-10-13（`$PROJECTS` 数据化）：真值 = `inventory/projects.yaml`（**项目注册表**）；本处只**声明空表**，
#   实际载入见下方 INIT 块（须排在 `$Script:REPO_ROOT` 之后 —— 它定义在 L48）。
#   ★ 外壳**不自己解析 YAML**（PS 5.1 无 YAML 解析器 ⇒ 自解析会造**第二个解析器**，与门禁
#     `yaml.safe_load` 漂移即 fail-open，本仓头号形态）⇒ 走判据侧 `py ops/rpc_check.py --list-projects`（JSON）。
#   ⚠ 载入失败 ⇒ **fail-closed**：留空表 + 记因（**绝不回退硬编码** —— 回退 = 第二份真值）。
#     失败断面由命令侧既有的 `(registered: $($Script:PROJECTS.Keys -join ','))` 如实暴露（显空）。
#   为何改造：此前是硬编码 ⇒ **接入一仓 = 改内核关键路径**（ADR-0013 §「两个前置」①）。
$Script:PROJECTS = @{}
$Script:PROJECTS_ERR = ''   # 诊断用（载入失败原因）；命令侧以 (registered: ) 断面暴露
$Script:TMP_ROOT = Join-Path $env:TEMP 'agent-cli'
# D167 (ADR-0013 D6-6 #1): worker fixed-entry version - single source of truth.
#   Must equal WORKER_ENTRY_VERSION in ops/station-bin/_worker_entry.sh.
$Script:WORKER_ENTRY_VERSION = 1
# O-12 REPO_ROOT: repo root for golden source resolution (this file is d:\RPC\ops\station-bin\ ->
# two parents up = d:\RPC). NEW script var (IMPLEMENTATION §3.2 P1-1: not inherited/现役).
# ★ 2026-10-16（`O-161` · 注册表数据化的**第三个消费面**）：子进程（`split` 的 BOM 副本落在 TEMP ⇒
#   `$PSScriptRoot` 不在 `ops\station-bin`）**算不出 REPO_ROOT** ⇒ 载 `$Script:PROJECTS` 失败
#   （空表 ⇒ `unknown/missing project ... (registered: )`）。⇒ **父进程经 env 传根**（`Start-Process` 继承 env）：
#   有 `AGENT_CLI_REPO_ROOT` 则**优先**用它；⚠ 无 env ⇒ **逐字回退旧算法**（常规调用/站上**零变化**）。
$Script:REPO_ROOT = if ($env:AGENT_CLI_REPO_ROOT) { [string]$env:AGENT_CLI_REPO_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }

# ---------------- 8C: dot-source 判据库（顺序的**唯一真值**） ----------------
# ★ `$Script:AGENT_CLI_LIBS` 是**唯一顺序真值**：入口 dot-source 与两个夹具（_fm_golden_test /
#   _probe_fallback / _scrubber_coverage_test）的拼接都按这一份清单走（`tests/test_agent_cli_libs.py` 钉死三处逐项相同）。
# ⚠ lib 内**不得**用 `$PSScriptRoot` 互相找：`split` 的 BOM 副本落在 TEMP ⇒ 根会算错（O-161 同源）。
# ⚠ 必须排在上面的 `$Script:REPO_ROOT` **之后**。
$Script:AGENT_CLI_LIBS = @('10-tables.ps1', '20-scrub.ps1', '30-d7.ps1')
foreach ($libName in $Script:AGENT_CLI_LIBS) {
    . (Join-Path $Script:REPO_ROOT "ops\station-bin\agent-cli-lib\$libName")
}
# V2 concurrency (O-11 L2/O-26): 单控制台并发调用时, TMP_ROOT 用 per-invocation token 子目录,
#   避免固定名临时脚本 (agent-cli-attach-mkdir.sh 等) 被并发进程互撞 (shared-temp race)。
$Script:RUN_TOKEN = [Guid]::NewGuid().ToString('N')
$Script:TMP_ROOT = Join-Path $env:TEMP ("agent-cli-" + $Script:RUN_TOKEN)

# ── 项目注册表载入（2026-10-13 `$PROJECTS` 数据化）───────────────────────────────
#   ★ **唯一读路** = 判据侧吐 JSON（见 L44 注记；外壳不自己解析 YAML）。
#   ★ 载入后 `$Script:PROJECTS` 与旧硬编码**逐字等价** ⇒ 下方各处读取点**一字不动**（改动面最小）。
#   ⚠ **必须 try/catch**：本脚本顶部 `$ErrorActionPreference='Stop'`，而 `& py` 在缺 `py` 时**抛**
#     ⇒ 不兜就会**崩断每一条 agent-cli 命令**（不只 project 相关）。兜住后置空表（fail-closed）。
try {
    $projJson = (& py (Join-Path $Script:REPO_ROOT 'ops\rpc_check.py') --list-projects 2>$null | Out-String)
    if ($LASTEXITCODE -ne 0) { throw "判据侧退出码 $LASTEXITCODE（注册表缺失/不自洽）" }
    if (-not $projJson.Trim()) { throw '判据侧输出为空' }
    foreach ($p in ($projJson | ConvertFrom-Json).PSObject.Properties) {
        $Script:PROJECTS[$p.Name] = [string]$p.Value
    }
} catch {
    $Script:PROJECTS_ERR = "项目注册表载入失败: $($_.Exception.Message)"
}

# ---------------- O-147 乙+丙 常量 (2026-10-20) ----------------
# ★ 三站站池 —— **唯一定义点**（出网档候选站排序 与 `split` 容量共用同一份；此前在
#   `Invoke-SplitTask` 内**内联** `@('A','B','C')` ⇒ 同族风险"同一事实两处表达"，本批收拢）。
$Script:STATION_POOL = @('A', 'B', 'C')
# ★ **默认出网档**（= 三个"三站共用、不点名站"的出网别名）⇒ 站位改由【候选站排序】定
#   （依据 = 本地按站计数，见 `Get-EgressStationCandidates`）。
#   ⚠ 与 `ultra-a` / `ultra-b` / `ultra-c`（**per-station 别名 = "指定站"的唯一通道**）**刻意分开**：
#     后者仍**显式定站**，不进候选。★ 本清单是**本仓可控**的显式清单（不 derive，避免"恰好等于 B"这类含糊判据）；
#     新增默认出网别名时**须同步**本清单（夹具 `o147-egress⑪` 钉住"清单里每个别名都存在且是出网"）。
$Script:EGRESS_MULTI_ALIASES = @('ultra', 'free-1m', 'lightning')


# ---------------- .agentsync four-type templates (T1, F3) ----------------
$Script:AGENTSYNC_TEMPLATES = @{
    python = @('__pycache__/', '.venv/', '*.egg-info/', 'raw_md/', 'new_papers/', '*.duckdb', '.git/', 'out/', '.agent-lock', '.agent-state.json', '.attach/')
    cpp    = @('build/', 'third_party/', '*.o', '.git/', 'out/', '.agent-lock', '.agent-state.json', '.attach/')
    doc    = @('.git/', 'out/', '.agent-lock', '.agent-state.json', '.attach/')
    lean4  = @('.lake/', '.git/', 'out/', '.agent-lock', '.agent-state.json', '.attach/')
}

# ---------------- helpers ----------------

# ── O-57-A (2026-09-25): 站上 `out/` 里的**证据暂存件**（点前缀）—— **唯一真值** ──────────────
# ★★ O-68/D1 (2026-09-25): 由"名字数组"升级为**唯一真值表**（`name` + `pull`）。
# 为什么升级: O-68 修法②（per-run 命名）要同时决定**三件事** —— ① 站上名字 ② 是否进合批拉回 ③ 是否参与清理
#   —— 分散在三处就是"两份枚举漂移"（**本仓头号失败形态**）。⇒ 收敛为**一张表**，其余全部**派生**。
# `pull` 语义: `batch` = 走 collect 的 marker+base64 合批（:2158）；`scp` = 单独 scp
#   （`.agent-output.txt` / `.accept-output.txt` / `.accept-golden-output.txt` 三件各有独立本地变量与
#    content_digest/golden 用途 ⇒ 不入合批，避免同一件被拉两次）。
# 两处消费（**只此一份清单，禁在别处再手写**）:
#   ① 派发前清理（原为"无条件 reset"；★ O-68/D3 起改为**按龄 GC**，见 `Invoke-Task` 的 attach-reset body）
#      —— O-57 实测根因: `out/` 是**累计**的，而 collect 的固定名拉回**无 run 窗口** ⇒ 把**上一次 run**
#      的残留当本次证据归档（4 个 proj 根 83 个 run 里 **12 条**归档了别的卡的 `accept-cmds.txt`；
#      门禁**看不见**它，因为它"在" ⇒ 不是 `missing-artifact`）。原 reset **只在失败路径**（`O46_CLEAN`）。
#   ② collect 的固定名拉回清单（`$evNames`）。
# ⚠ **只含暂存件**（点前缀）—— `out/` 里的**交付物绝不能删**（那是卡要产出的东西）。
$Script:EV_FILES = @(
    @{ name = '.meta';                     pull = 'batch' },
    @{ name = '.prompt.txt';               pull = 'batch' },
    @{ name = '.progress';                 pull = 'batch' },
    @{ name = '.accept-cmds.txt';          pull = 'batch' },
    @{ name = '.golden-cmd.txt';           pull = 'batch' },
    @{ name = '.workspace-diff.txt';       pull = 'batch' },
    @{ name = '.executor-trace.txt';       pull = 'batch' },
    @{ name = '.attach-manifest.txt';      pull = 'batch' },
    @{ name = '.session-meta.txt';         pull = 'batch' },
    # ★★ O-136 ① (2026-10-12): D7 站上**相流水**（追加式）—— `claimed`/`executing` 两契约相的**归档证据**
    #   （消契约 §未实测 2「跑过这两个词不可证」那半；设计与取证见 docs/2026-10-12_D7未闭环P0_O-136闭合链_设计与实施方案.md）。
    #   ⚠ **它是什么 / 不是什么**（防误读）：① 它是**站上自述史**（遥测/证据件，同 `.progress` 族）；
    #     **不是**相序列真值源（真值仍在主控 `Resolve-D7PhaseChain`）；② **不是判据**（不进 `d7_block`、不阻断）；
    #     ③ **不是信封**（无三信封语义 ⇒ 不触「不新增信封件」裁【甲】）。
    @{ name = '.d7-phases.txt';            pull = 'batch' },
    @{ name = '.agent-output.txt';         pull = 'scp' },
    @{ name = '.accept-output.txt';        pull = 'scp' },
    @{ name = '.accept-golden-output.txt'; pull = 'scp' }
)
# 派生①：合批拉回清单 —— 与旧 `$evNames` 字面量**同名同值** ⇒ 老消费者不受影响（O-68/D1 零行为变化）。
$Script:EV_STAGE_NAMES = @($Script:EV_FILES | Where-Object { $_.pull -eq 'batch' } | ForEach-Object { $_.name })
# 派生②：★ **per-run 站上名的唯一命名规则**（O-68/D4）—— **禁在别处拼这个字符串**。
#   形状 `<base><后缀>`，后缀 = `.<ts>`（ts = 18 位 runstamp，O-63 原子取号 ⇒ 跨通道唯一）。
#   为什么用 ts 而不是 RUN_TOKEN: collect 在**主控**跑且需要**同一个**标识去构造远端名 ⇒ 只有主控的
#   `$ts` 是双方天然可共享的那一个（`RUN_TOKEN` 是 PS 进程内 Guid，站上拿不到）。
#   ⚠ 为什么做成"**后缀**"而不是"给每个名字一个变量": 站上那份是 **bash**，PS 变量进不去 ⇒ 只能把
#     **同一个后缀值**插值进去（body 内 `EV_SUF=...`），两侧由此**共用同一表达式**（单一定义点）。
$Script:EV_SUFFIX_SEP = '.'
function Get-EvSuffix([string]$Ts) {
    if (-not $Ts) { return '' }             # 兜底：未取到 ts ⇒ 空后缀（退化为原名；调用处据此判）
    return "$($Script:EV_SUFFIX_SEP)$Ts"
}

function Get-TargetHost([string]$station) {
    if ($station -eq 'A') { return 'scott-lau-NEX.local' }
    if ($station -eq 'C') { return '192.168.10.37' }   # C (seaviv): 无 avahi .local, 用管理网 IP（2026-09-29 静态化, 见 net.yaml §lan）
    return 'scott-lau-GTR-Pro.local'   # B default (memory master)
}

function Get-StationLetterFromHost {
    # O-124 候选① (2026-09-30): host 串 -> 站字母 的**唯一**反查点（纯函数 ⇒ 夹具可离线单测）。
    #   为什么需要: claude 通道的"请求站"只能从 `--remotehost`(批行 `station=`) 来 ⇒ 要把它变回 `A|B|C`
    #     才能喂给 `Resolve-ClaudeStationCandidates -Preferred`（该函数吃的是站字母，不是 host）。
    #   ⚠ 不许自己另抄一份 host 表（"同一事实两处表达"）—— 真值源 = `Get-TargetHost`；
    #     但也**不能**直接 `Get-TargetHost $x -eq $h` 逐个试，因为 `Get-TargetHost` 对**未知**输入
    #     **默认返回 B 的 host** ⇒ 任意串都会"反查成 B"。故先建 {host -> letter} 表，**查不到就返回 ''**。
    #   返回 '' = 不可判 ⇒ 调用方必须**如实回落**（不许猜）。
    param([string]$HostName)
    if (-not $HostName) { return '' }
    $map = @{}
    foreach ($s in @('A', 'B', 'C')) { $map[(Get-TargetHost $s)] = $s }
    if ($map.ContainsKey($HostName)) { return [string]$map[$HostName] }
    return ''
}

function Resolve-D7Hosts {
    # ── ★★ B3（2026-10-01）：`PRH`（同机可见性）的**两侧事实** —— 纯函数 ⇒ 可离线单测 ──────────
    # 契约 §1.6「落地状态」①：`.agent-run.json` 记 `exec_host` / `arbiter_host`（**两处**写出点）。
    # ★ **裁决机** = `$env:COMPUTERNAME` —— 依据是契约 §1.6 的既有事实「**外壳只在主控跑**」
    #   （红线 1 的 `actor` 恒为 master，是同一件事）。**不**拿站表反查（那会把"主控是谁"变成猜测）。
    # ★ **产出机** = 由**执行站字母**推：站 ∈ {A,B,C} ⇒ `Get-TargetHost`；站为空 ⇒ **本地跑** ⇒ 同裁决机。
    # ⚠⚠ **站给了但取不到 ⇒ `exec_host=''`（判"不可判"）**，**绝不**回落成裁决机名 —— 否则会把
    #   "不知道在哪跑"**假报成"同机"**。`Get-TargetHost` 对**未知**输入默认返回 B 的 host
    #   （见 `Get-StationLetterFromHost` 的注释，`O-124` 记）⇒ **只对 A/B/C 调它**。
    # ⚠ **不做名字归一**（不抹大小写、不抹 `.local`）：两侧名字须**逐字**同源；归一 = 由本仓发明等价关系。
    #   实测依据（2026-10-01，本机）：裁决机 = `DESKTOP-BR5R8EV`，与三个站 host 串**逐字不同** ⇒
    #   逐字比**不会**假报同机；而"本地 spawn"那一路两侧都取本机名 ⇒ 逐字比**正**能报出同机
    #   （这正是 `PRH` 要看见的形态，`O-124` 实测批 `20260930145220`）。
    param([string]$Station)
    $arbiter = [string]$env:COMPUTERNAME
    $s = ([string]$Station).Trim().ToUpper()
    if (-not $s) {
        return @{ exec_host = $arbiter; arbiter_host = $arbiter; station = ''
                  note = '未给站 ⇒ 本地执行（与裁决同机）' }
    }
    if (@('A', 'B', 'C') -notcontains $s) {
        return @{ exec_host = ''; arbiter_host = $arbiter; station = $s
                  note = "站 $s 不落 A/B/C ⇒ 取不到机器名 ⇒ **不可判**（不许回落成裁决机名）" }
    }
    return @{ exec_host = (Get-TargetHost $s); arbiter_host = $arbiter; station = $s; note = '' }
}

# ── ssh/scp 调用纪律 (2026-09-22 统一) ───────────────────────────────────────
# 本文件**每个** ssh/scp 调用点都必须带 `-o BatchMode=yes`（并显式给 `-o ConnectTimeout=N`）。
# 为什么: 认证异常时（典型 = `~/.ssh/config` 缺对应身份块 ⇒ 用户名退化为本机用户）
#   OpenSSH 会**弹口令提示并阻塞等 stdin** ⇒ 在自动化里表现为"卡住"（实测挂起 >90s），
#   而不是"失败"。`BatchMode=yes` 让它立刻失败 ⇒ 把"卡住"变成"快速失败"。
# 守卫: `_fm_golden_test.ps1` 有 AST 断言（本文件全部 ssh/scp 调用点必须含 BatchMode=yes）
#   —— 新增调用点漏加会当场红，不必靠人记。
# ── O-75 (2026-09-25): **有整体墙钟**的 ssh 执行器 ───────────────────────────────────────────
# 为什么非有不可（一手实测）: `-o ConnectTimeout=N` 只覆盖 **TCP connect**, **不覆盖名字解析**。
#   六并发那次, A/B 两站(主机名是 `.local` ⇒ mDNS)的 `ssh … 'echo alive'` 各**挂住约 10 分钟**
#   (`Get-CimInstance` 抓到两条 ssh 的命令行就是这句探头; 站上同期**没有** sshd 子进程 ⇒ 卡在本地解析/建连)。
#   ⇒ **杀掉那两条探头, 两条 run 立刻继续并最终 `exit=0`** —— 卡点只在探头, 后续链路是好的。
# ⚠ **只给"探针类"用**: 派发主体(`Invoke-RemoteScript` / `Invoke-RemoteCapture` / 站上 claude 的
#   `_p3_run.sh`) **刻意不加**主控侧墙钟 —— 它们的合法时长以**远端** `timeout -k <budget>` 为界;
#   在主控侧强杀 ssh 会把"慢"变成"远端任务还在跑 + 本地证据全丢"(比挂住更糟)。
#   ⇒ 那条残面**已如实登记**(台账 O-75), **不要**为了"看起来全覆盖"就给它们套墙钟。
# ⚠ 超时一律**快速失败**(返回 ok=$false) —— 绝不静默当作成功(本仓头号形态)。
$Script:SSH_PROBE_CAP_S = 45
function Invoke-CappedSsh {
    # 跑一条 ssh, 给**整体墙钟**上限; 超时 ⇒ `Kill()` + 返回 @{ok=$false; code=124}(= 超时码, 与纪律 11 同码)。
    # ⚠ `$Arguments` 是**原始参数字符串**(交给 CreateProcess) ⇒ 调用方**自己**负责引号; 本函数只做时限。
    #   为何不用 `Start-Process -ArgumentList`(数组): PS5.1 的 `Start-Process` 拿到的 `ExitCode` 在
    #   `-Wait` 之外**不可靠**(本文件既有实测记录) —— 而这里**必须**能带时限地拿 rc。
    param([string]$Arguments, [int]$TimeoutS = 0)
    if ($TimeoutS -le 0) { $TimeoutS = $Script:SSH_PROBE_CAP_S }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'ssh'
    # ★ `-o BatchMode=yes` 由**本函数强制**加上（调用方不必再写，重复也无害）。
    #   为什么放在这里而不是靠调用方: 本文件那条"全部 ssh 调用点必须带 BatchMode"的夹具**是 AST 级**的
    #   （按命令名扫调用点）⇒ `$psi.Arguments` 这个**字符串**不在它的射程内 ⇒ 若靠调用方自觉,
    #   未来新增的 `Invoke-CappedSsh` 调用点一旦漏写就**静默**跳出那条护栏。⇒ 改成**结构上不可能漏**。
    $psi.Arguments = "-o BatchMode=yes " + $Arguments
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    # ★★ O-79 真根因（2026-09-26）: **必须给子进程一个"空且立即关闭"的 stdin** —— 否则 ssh **永不退出**。
    #   一手 A/B/C 对照（同一站、同一命令、都在**后台 job** 上下文里）:
    #     ① 重定向 stdout/err 但 **stdin 继承** ⇒ **TIMEOUT 20s**（ssh 一直在等 stdin 关闭）
    #     ② 同上 + `RedirectStandardInput=$true` 且启动后**立即 `Close()`** ⇒ `rc=0 / 179 ms / out=alive` ✅
    #     ③ 裸 `ssh -n`（等价于 stdin 指 /dev/null）⇒ `rc=0 / 179 ms` ✅（与 ② 互为佐证）
    #   ⚠ **为什么单发时测不出来**（= 这个缺陷装了一天没被发现的原因）: 在**交互/主会话**里，子进程拿到的 stdin
    #     **会 EOF** ⇒ ssh 正常退出；只有在**后台 job / 批处理 / 管道**上下文里 stdin 才"**永不 EOF**" ⇒ **每次必挂**。
    #     ⇒ 而那恰恰是**批次派发**要用的上下文（本会话"同站 3 卡并发"正是这样跑出来的）。
    #   ★ 同族先例: ADR-0006「后果与待办」已登记"未统一加 `BatchMode` 防**静默等 stdin**（实测 >90s 挂起）" ——
    #     本条是它的**机制变体**: 不是等认证, 而是**等 stdin EOF**。
    #   ⇒ 修法 = 让 stdin 空且立即关闭（即 `ssh -n` 的等价物，也是 ssh 对非交互调用的建议用法）。
    $psi.RedirectStandardInput = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = $null
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        # ⚠ 只设 `RedirectStandardInput` 而**不关**它 = 仍是"永不 EOF 的管道" ⇒ 白设（② 的对照正是这一点）。
        try { $p.StandardInput.Close() } catch { }
        if (-not $p.WaitForExit($TimeoutS * 1000)) {
            try { $p.Kill() } catch { }
            Write-Host "SSH_PROBE_TIMEOUT: ${TimeoutS}s 未返回 ⇒ 已杀该 ssh(见台账 O-75)"
            return @{ ok = $false; code = 124; out = "TIMEOUT(${TimeoutS}s)" }
        }
        # ⚠ 只在**探针**上用 ⇒ 输出极小(`echo alive` / 一行 READY), 不会撑爆管道缓冲;
        #   若将来要在"大输出"上复用它, 必须先改成异步读(否则 WaitForExit 会死锁)。
        $o = $p.StandardOutput.ReadToEnd()
        $e = $p.StandardError.ReadToEnd()
        return @{ ok = ($p.ExitCode -eq 0); code = $p.ExitCode; out = $o; err = $e }
    }
    catch { return @{ ok = $false; code = 255; out = ''; err = "$($_.Exception.Message)" } }
    finally { if ($p) { try { $p.Dispose() } catch { } } }
}

function Test-RemoteReach([string]$hostName) {
    # PS5.1 landmine (confirmed 2026-09-03): native stderr redirect (2>$null) under EAP=Stop
    # throws NativeCommandError (e.g. DNS failure text) instead of returning - treat any throw as unreachable.
    # ★ O-75 (2026-09-25): 改走 `Invoke-CappedSsh` ⇒ 除"失败即返回 false"外, 还多了**整体墙钟**。
    #   这是**唯一**改动点里覆盖面最大的一个: 它是四条主路 ssh 入口(`Invoke-RemoteScript` 首跑/重试 ·
    #   `Invoke-StationReady` · `Invoke-SlotGate` · `Invoke-RemoteCapture`)的**共同前置闸**。
    #   判据仍只看 **stdout** 含 `alive`(与改动前同口径: 原实现把 stderr 丢掉了)。
    #   ⚠ 参数里**不再写** `-o BatchMode=yes`: 它由 `Invoke-CappedSsh` **强制**加上(见该函数注释)。
    $r = Invoke-CappedSsh -Arguments "-o ConnectTimeout=8 $hostName `"echo alive`""
    return ($r.ok -and ("$($r.out)" -match 'alive'))
}

function Invoke-RemoteScript {
    # R14: only ssh egress. Generate local bash script -> scp -> ssh bash
    [CmdletBinding()]
    param(
        [string]$HostName,
        [string]$ScriptBody,
        [string]$LocalName,
        [switch]$WorkerEntry   # D167: run through fixed worker entry (default off => zero change)
    )
    if (-not (Test-RemoteReach $HostName)) {
        # ssh reach failure -> retry once (inv 7 gate-cache: network-only retry per DESIGN §4.5/F7)
        # ⚠ 归零纪律 (2026-09-18 实测事故): 本函数**只有 `$code` 能进管道** —— 任何 Write-Output /
        #   未被 `Out-Null` 吸收的 cmdlet 输出都会**混进返回值**, 使调用方拿到数组。实测: 环境层的
        #   `Remove-Item` 包装器在"回收站失败"时向管道吐 `$null` ⇒ 远端 rc 变成 `[null,0]` ⇒
        #   run.json `exit_code` 变数组 + `status` 误判 failed + 复验器 TypeError 崩掉(整条链判据消失)。
        #   故本函数内**一律 Write-Host**(通知) + 对可产出输出的 cmdlet 加 `| Out-Null`。
        Write-Host '[retry] remote reach failed, retry once'
        Start-Sleep -Seconds 2
    }
    if (-not (Test-RemoteReach $HostName)) { throw "NETFAIL: remote unreachable: $HostName (ensure station online)" }
    if (-not $LocalName) { $LocalName = "agent-cli-run-$([DateTime]::Now.ToString('HHmmss')).sh" }

    $localPath = Join-Path $Script:TMP_ROOT $LocalName
    if (-not (Test-Path $Script:TMP_ROOT)) { New-Item -ItemType Directory -Path $Script:TMP_ROOT -Force | Out-Null }
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    # 站上脚本 CRLF→LF 归一 (R9 /* set: -* / 根因, 2026-09-24): Windows checkout 下 here-string 是 CRLF,
    #   直写 /tmp 脚本 ⇒ 站上 bash 把 `set -eu\r` 的 `\r` 当无效选项 ⇒ 报 `set: -`(实测复现)。
    $ScriptBody = $ScriptBody -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($localPath, $ScriptBody, $utf8NoBom)

    # D167 (ADR-0013 D6-6 #1): fixed worker entry - version pin + passthrough.
    #   Default OFF => byte-identical legacy path (`bash /tmp/<body>`); ON => upload the
    #   fixed-name entry and invoke it. Body stdout/stderr/exit are passed through unchanged.
    $remoteCmd = "bash /tmp/${LocalName}"
    if ($WorkerEntry) {
        $entryLocal = Join-Path $Script:TMP_ROOT '_worker_entry.sh'
        $entrySrc = Join-Path $Script:REPO_ROOT 'ops\station-bin\_worker_entry.sh'
        $entryText = [System.IO.File]::ReadAllText($entrySrc) -replace "`r`n", "`n"
        [System.IO.File]::WriteAllText($entryLocal, $entryText, $utf8NoBom)
        scp -q -o BatchMode=yes -o ConnectTimeout=10 $entryLocal "${HostName}:/tmp/_worker_entry.sh"
        if ($LASTEXITCODE -ne 0) { throw "NETFAIL: scp _worker_entry.sh failed" }
        $remoteCmd = "bash /tmp/_worker_entry.sh --expect-version $($Script:WORKER_ENTRY_VERSION) --exec /tmp/${LocalName}"
    }

    scp -q -o BatchMode=yes -o ConnectTimeout=10 $localPath "${HostName}:/tmp/${LocalName}"
    if ($LASTEXITCODE -ne 0) { throw "NETFAIL: scp failed: $LocalName" }

    # PS5.1: 2>&1 under EAP=Stop throws NativeCommandError when ssh writes stderr (network fail
    # confirmed 2026-09-03) - catch and classify by message, then by rc.
    try {
        $sshOut = ssh -o BatchMode=yes -o ConnectTimeout=10 $HostName $remoteCmd 2>&1
        $code = $LASTEXITCODE
    }
    catch {
        $sshOut = @("$($_.Exception.Message)")   # NativeCommandError text (e.g. DNS failure)
        $code = 255
    }
    # ssh network-level failure -> retry once (inv 7 gate-cache: retry does NOT re-run scrubber; only network retry per DESIGN §4.5/F7)
    if ($code -ne 0 -and ($sshOut -match 'Could not resolve hostname|Connection (refused|timed out|reset)|Network is unreachable|port 22')) {
        Write-Host "[retry] ssh network failure (rc=$code), retry once (gate-cache: scrubber not re-run)"
        Start-Sleep -Seconds 2
        try {
            $sshOut = ssh -o BatchMode=yes -o ConnectTimeout=10 $HostName $remoteCmd 2>&1
            $code = $LASTEXITCODE
        }
        catch {
            $sshOut = @("$($_.Exception.Message)")
            $code = 255
        }
        # P2-2 (D6 audit): still network-class after retry => terminal network failure -> exit code 5 (DESIGN §8)
        if ($code -ne 0 -and ($sshOut -match 'Could not resolve hostname|Connection (refused|timed out|reset)|Network is unreachable|port 22')) {
            throw "NETFAIL: ssh exec failed after retry (rc=$code, host=$HostName)"
        }
    }
    foreach ($ln in $sshOut) { Write-Host $ln }   # stream remote stdout to console, NOT into return value
    # `| Out-Null` 是**承重**的(2026-09-18 实测): 本函数**只有 `$code` 能进管道** —— 环境层的
    #   `Remove-Item` 包装器在"回收站失败"时会向管道吐 `$null`, 使返回值变数组、污染契约字段。
    Remove-Item $localPath -ErrorAction SilentlyContinue | Out-Null
    return $code
}

function Invoke-StationReady {
    # O-19 (2026-09-05): station env-ready gate BEFORE dispatch.
    # Root cause was port-topology drift: 8080 = unsloth studio (mgmt, auth) while the
    # llama-server OpenAI engine lands on a RANDOM per-load port. opencode baseURL=8080
    # hit mgmt -> "Cannot connect to API".
    # C2 (2026-09-16): 引擎面固定 unsloth studio :8080 (OpenAI + Anthropic + Responses 三协议),
    # _station_ready.sh 只做**就绪校验**, 不再改写任何配置 (旧实现就地改写 local.baseURL
    # => 任务后留下死端口 + 三站 config 漂移 + 门禁 stations 转红)。
    # 密钥新鲜度由 infer-load 落盘 ~/.config/rpc/unsloth.key 保证。
    # (source kept ASCII-only for PS5.1 BOM safety)
    [CmdletBinding()]
    param(
        [string]$HostName,
        [string]$Alias
    )
    if (-not (Test-RemoteReach $HostName)) { throw "NETFAIL: station unreachable: $HostName" }
    $local = Join-Path $Script:REPO_ROOT 'ops\station-bin\_station_ready.sh'
    $tmp = Join-Path $Script:TMP_ROOT '_station_ready.sh'
    New-Item -ItemType Directory -Path $Script:TMP_ROOT -Force | Out-Null
    Copy-Item $local $tmp -Force | Out-Null   # ⚠ 归零纪律: 本函数返回哈希表, 非返回值输出必须吸收(见 Invoke-RemoteScript 注)
    scp -q -o BatchMode=yes -o ConnectTimeout=10 $tmp "${HostName}:/tmp/_station_ready.sh"
    if ($LASTEXITCODE -ne 0) { throw "NETFAIL: scp _station_ready.sh failed" }
    $arg = if ($Alias) { " '$Alias'" } else { '' }
    try {
        $out = ssh -o BatchMode=yes -o ConnectTimeout=10 $HostName "bash /tmp/_station_ready.sh$arg" 2>&1
        $code = $LASTEXITCODE
    }
    catch {
        $out = @("$($_.Exception.Message)")
        $code = 255
    }
    foreach ($ln in $out) { Write-Host $ln }
    $joined = $out -join "`n"
    if ($code -ne 0) {
        if ($joined -match 'ERR_NO_ENGINE') { throw "STATION_NOT_READY: engine not loaded ($HostName) - run load-mem-gate + infer-load first" }
        throw "STATION_NOT_READY: inject failed rc=$code ($HostName)"
    }
    if ($joined -notmatch 'STATION_READY port=' -or $joined -notmatch 'CHAT_OK') { throw "STATION_NOT_READY: readiness not confirmed ($HostName)" }
    # radical fix B: surface real engine n_ctx (if present) so caller clamps profile.context
    $ctx = 0
    if ($joined -match 'ENGINE_CTX=(\d+)') { $ctx = [int]$Matches[1] }
    return @{ ok=$true; engine_ctx=$ctx; raw=$joined }
}

function Invoke-SlotGate {
    # O-25 P1 (2026-09-12): probe llama-server /slots on target station BEFORE dispatch.
    # Criteria O-08/F1: dispatch must NOT silently queue behind an occupied engine -> busy/reject.
    # Only meaningful for in-cluster llama engines; callers decide enforcement (egress have no /slots).
    # Never blocks on probe failure: ssh/scp/pass failures degrade to na=allow (observability, not a
    # hard gate on infra flake). Uses ssh-capture (returns objects), unlike Invoke-RemoteScript which
    # only streams stdout.
    [CmdletBinding()]
    param(
        [string]$HostName,
        [int]$Port
    )
    $na = @{ na = $true; ok = $false; slot_total = 0; slot_busy = 0; slot_queue = 0 }
    if (-not (Test-RemoteReach $HostName)) { return $na }
    $tmp = Join-Path $Script:TMP_ROOT '_slot_gate.sh'
    New-Item -ItemType Directory -Path $Script:TMP_ROOT -Force | Out-Null
    Copy-Item (Join-Path $Script:REPO_ROOT 'ops\station-bin\_slot_gate.sh') $tmp -Force | Out-Null   # ⚠ 归零纪律(见 Invoke-RemoteScript 注)
    scp -q -o BatchMode=yes -o ConnectTimeout=10 $tmp "${HostName}:/tmp/_slot_gate.sh"
    if ($LASTEXITCODE -ne 0) { return $na }
    try {
        $out = ssh -o BatchMode=yes -o ConnectTimeout=10 $HostName "bash /tmp/_slot_gate.sh $Port" 2>&1
        $code = $LASTEXITCODE
    }
    catch {
        $out = @("$($_.Exception.Message)")
        $code = 255
    }
    foreach ($ln in $out) { Write-Host $ln }
    $joined = $out -join "`n"
    if ($code -eq 20) { return $na }
    if ($joined -match 'SLOT_NA') { return @{ na = $true; ok = $true; slot_total = 0; slot_busy = 0; slot_queue = 0 } }
    $t = 0; $b = 0; $q = 0
    if ($joined -match 'SLOT_TOTAL=(\d+)') { $t = [int]$Matches[1] }
    if ($joined -match 'SLOT_BUSY=(\d+)')  { $b = [int]$Matches[1] }
    if ($joined -match 'SLOT_QUEUE=(\d+)') { $q = [int]$Matches[1] }
    return @{ na = $false; ok = $true; slot_total = $t; slot_busy = $b; slot_queue = $q }
}

function Get-LoadedSnapshot {
    # D7-P3-1 / O-190（2026-12-12）：站 ↔ 已加载模型的**运行时事实**（PERM-4）。
    # ⚠ 只做探测，不做判据；失败一律返回 status=unknown（不省略键、不猜）。
    [CmdletBinding()]
    param([string]$Station, [string]$HostName, [int]$Port)
    $now = [DateTime]::UtcNow.ToString('o')
    $na = [ordered]@{
        captured_at = $now; station = $Station; endpoint = "http://127.0.0.1:$Port"
        status = 'unknown'; models = @(); slots = [ordered]@{ total = 0; busy = 0; queue = 0 }
        source = 'probe-failed'
    }
    if (-not $HostName -or $Port -le 0) { return $na }
    if (-not (Test-RemoteReach $HostName)) { return $na }
    $tmp = Join-Path $Script:TMP_ROOT '_models_snapshot.sh'
    New-Item -ItemType Directory -Path $Script:TMP_ROOT -Force | Out-Null
    Copy-Item (Join-Path $Script:REPO_ROOT 'ops\station-bin\_models_snapshot.sh') $tmp -Force | Out-Null
    scp -q -o BatchMode=yes -o ConnectTimeout=10 $tmp "${HostName}:/tmp/_models_snapshot.sh"
    if ($LASTEXITCODE -ne 0) { return $na }
    try {
        $out = ssh -o BatchMode=yes -o ConnectTimeout=10 $HostName "bash /tmp/_models_snapshot.sh $Port" 2>&1
    }
    catch { return $na }
    $b64 = Get-MarkerValue -text ($out -join "`n") -start 'MODELS_JSON_B64_START' -end 'MODELS_JSON_B64_END'
    if (-not $b64) { return $na }
    try {
        $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
        $obj = $json | ConvertFrom-Json
    }
    catch { return $na }
    return [ordered]@{
        captured_at = [string]$obj.captured_at
        station = $Station
        endpoint = [string]$obj.endpoint
        status = [string]$obj.status
        models = @($obj.models | Where-Object { $_ })
        slots = $obj.slots
        source = [string]$obj.source
    }
}

function Get-ReviewLoadedSnapshot {
    # 仅 `http-local ∧ 无 REVIEW_HTTP_BASE`（站上直发）才探站；其余 n/a（DESIGN N5/U-10）。
    # ★ RULE-5 复审 finding#4（2026-12-12）：IMPL §7.2/N5 冻结「站为空 ⇒ unknown（不猜）」——
    #   站空/站名不可解析是「**该判而判不了**」⇒ 记 unknown 快照（PERM-4 unknown），
    #   **不得**借道 $null 落成 n/a（n/a = 不适用，语义不同）。
    param($Judge)
    if ([string]$Judge['type'] -ne 'http-local') { return $null }
    if ($env:REVIEW_HTTP_BASE) { return $null }
    $st = [string]$Judge['station']
    if (-not $st) {
        return [ordered]@{ captured_at = [DateTime]::UtcNow.ToString('o'); station = ''
            endpoint = ''; status = 'unknown'; models = @()
            slots = [ordered]@{ total = 0; busy = 0; queue = 0 }; source = 'station-empty' }
    }
    $hn = Get-TargetHost $st
    if (-not $hn) {
        return [ordered]@{ captured_at = [DateTime]::UtcNow.ToString('o'); station = $st
            endpoint = ''; status = 'unknown'; models = @()
            slots = [ordered]@{ total = 0; busy = 0; queue = 0 }; source = 'station-unresolved' }
    }
    return (Get-LoadedSnapshot -Station $st -HostName $hn -Port 8080)
}

# ---------------- Invoke-Workspace (M1) ----------------

# ★★ O-78② (2026-09-26): 「框架保留目录 / 根级文件」的**唯一真值**。
#
# 为什么单独立常量：这两份清单此前**散在两处**（sync 的排除 vs 站上 diff 过滤），
#   而它们说的是**同一件事** —— "工作区里哪些路径是**框架自有**、不是被同步的内容"。
#   两份清单的下场是**各自漂移**：O-77 实测的那次 `tar: ./agent-out: file changed as we read it`
#   正是"diff 过滤早就排了 `agent-out`、而 sync 排除没排"⇒ 同一事实两个定义点。
#   ⇒ 现在 **sync 排除**与**站上 diff 过滤**都从这里取值（改一处即两处生效）。
# ⚠ 边界（如实写）：载体 `.agentsync` **仍是权威源之一**（它按项目给额外排除）
#   ⇒ 本常量是**下限**（框架保留项），不是"全部排除项"；两者是叠加关系。
$Script:FRAMEWORK_RESERVED_DIRS = @('out', '.golden', '.attach', 'agent-out', '.agentsync', '.git')
$Script:FRAMEWORK_RESERVED_ROOTFILES = @('.agent-lock', '.agent-state.json', '.run-marker', 'agent-runs.log')

function Get-FrameworkReservedDirRegex {
    # 站上 `grep -v -E` 用的正则（**从上面的常量派生**，不许在别处再写一份字面量）
    return '^(' + ((@($Script:FRAMEWORK_RESERVED_DIRS) | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')/'
}

function Get-FrameworkReservedFileRegex {
    return '^(' + ((@($Script:FRAMEWORK_RESERVED_ROOTFILES) | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')$'
}

function Get-AgentsyncExcludes([string]$proj, [string]$type) {
    $projRoot = $Script:PROJECTS[$proj]
    if (-not $type) { $type = 'python' }   # default (Paper pilot)
    $src = $null
    if ($projRoot) { $asPath = Join-Path $projRoot '.agentsync'; if (Test-Path $asPath) { $src = $asPath } }
    if (-not $src) {
        $tmpl = $Script:AGENTSYNC_TEMPLATES[$type]
        if (-not $tmpl) { $tmpl = $Script:AGENTSYNC_TEMPLATES['python'] }
        return $tmpl
    }
    return (Get-Content $src | Where-Object { $_ -and (-not $_.StartsWith('#')) })
}

function Convert-ToExcludeArgs([string[]]$patterns) {
    $args = @()
    foreach ($p in $patterns) {
        $p = $p.Trim().TrimEnd('/')
        if ($p) { $args += "--exclude=$p"; $args += "--exclude=$p/" }
    }
    return $args
}

function Invoke-Workspace {
    param([string]$proj, [string]$act, [string]$type, [string]$Station = '')
    $projRoot = $Script:PROJECTS[$proj]
    if (-not $projRoot -or -not (Test-Path $projRoot)) { throw "unknown/missing project: $proj (registered: $($Script:PROJECTS.Keys -join ','))" }
    # station resolution: explicit Station parameter wins; else bind caller's script-level $HostName ('A'/'B');
    # else default B. Never trust a bare $HostName here: through PowerShell dynamic scope it may be an
    # Invoke-Task $hostName SSH string (e.g. scott-lau-NEX.local) that is not 'A'/'B' -> silent B-target bug.
    $station = if ($Station) { $Station } elseif ($HostName -in @('A','B','C')) { $HostName } else { 'B' }
    $hostName = Get-TargetHost $station

    if ($act -eq 'create') {
        # 1. build skeleton (AGENTS.md/CLAUDE.md/.agentsync/out) in local staging
        $stag = Join-Path $env:TEMP "agent-cli-stag-$proj-$($Script:RUN_TOKEN)"
        if (Test-Path $stag) { Remove-Item $stag -Recurse -Force | Out-Null }
        New-Item -ItemType Directory -Path "$stag\out" -Force | Out-Null

        $agentsSrc = Join-Path $projRoot 'AGENTS.md'
        $agentsDst = Join-Path $stag 'AGENTS.md'
        if (Test-Path $agentsSrc) { Copy-Item $agentsSrc $agentsDst } else {
            $marker = "# $proj project instructions`n`n## marker`n$([DateTime]::Now.ToString('yyyMMdd'))-$proj single source of project instructions.`n"
            [System.IO.File]::WriteAllText($agentsDst, $marker, (New-Object System.Text.UTF8Encoding $false))
        }
        $claude = "@AGENTS.md`n`n($proj D6 workspace thin-shell)`n"
        [System.IO.File]::WriteAllText((Join-Path $stag 'CLAUDE.md'), $claude, (New-Object System.Text.UTF8Encoding $false))
        $excl = Get-AgentsyncExcludes $proj $type
        [System.IO.File]::WriteAllLines((Join-Path $stag '.agentsync'), $excl, (New-Object System.Text.UTF8Encoding $false))

        # 2. tar skeleton (full: AGENTS.md/CLAUDE.md/.agentsync/out)
        $tarFile = Join-Path $env:TEMP "agent-cli-create-$proj-$($Script:RUN_TOKEN).tar"
        if (Test-Path $tarFile) { Remove-Item $tarFile -Force | Out-Null }
        Push-Location $stag
        try {
            & $Script:GNU_TAR --force-local -cf $tarFile AGENTS.md CLAUDE.md .agentsync out
            if ($LASTEXITCODE -ne 0) { throw 'tar skeleton pack failed' }
        } finally { Pop-Location }

        # 3. scp
        scp -q -o BatchMode=yes -o ConnectTimeout=10 $tarFile "${hostName}:/tmp/agent-cli-create-$proj-$($Script:RUN_TOKEN).tar"
        if ($LASTEXITCODE -ne 0) { throw "NETFAIL: scp skeleton failed" }

        # 4. remote mkdir + extract
        $body = @"
set -eu
W="$Script:WORKSPACE_ROOT/$proj"
mkdir -p "`$W"
cd "`$W"
tar -xf /tmp/agent-cli-create-$proj-$($Script:RUN_TOKEN).tar -C "`$W"
mkdir -p out
echo '--- workspace files:'
find "`$W" -maxdepth 2 -type f | sort
echo '--- md5 (AGENTS.md/CLAUDE.md/.agentsync):'
md5sum AGENTS.md CLAUDE.md .agentsync
"@
        # ⚠ W2/归零纪律 (2026-09-22): 本函数返回 int rc ⇒ **裸调用会污染调用方 `$code`**
        #   (见 `Resolve-ExitCode` 注)。全仓凡 `Invoke-RemoteScript` 一律赋值或 `| Out-Null`。
        Invoke-RemoteScript -HostName $hostName -ScriptBody $body -LocalName "agent-cli-ws-create.sh" | Out-Null
        # 5. local md5 for comparison
        $mdLocal = (Get-FileHash (Join-Path $stag 'AGENTS.md') -Algorithm MD5).Hash.ToLower()
        Write-Host "Local AGENTS.md md5: $mdLocal"
    }
    elseif ($act -eq 'sync') {
        # incremental push source subset per .agentsync; never overwrite out/ (unidirectional, inv 6)
        $excl = Get-AgentsyncExcludes $proj $type
        # ★★ O-77 (2026-09-26): **框架保留目录必须永远排除** —— 与 :2238 的 diff 过滤**同一件事**（那里早已排除 `agent-out`）。
        #   一手实测（2026-09-26 02:20，同站 3 张 readonly 卡并发）: **3/3 死在 sync**：
        #     `/usr/bin/tar: ./agent-out: file changed as we read it` ⇒ rc≠0 ⇒ `throw "tar sync failed"`。
        #   根因: 本地结果目录 `agent-out/` 落在 **proj 根内**（dogfood 载体 = `tmp/dogfood-ws`），
        #     而**每个 run 都在往里写自己的 runDir** ⇒ 并发时 tar 读到"正在变"的目录。
        #   ⚠ **这不是锁的问题**: 三个 run 都正常拿到 `shared` 租约、0 个 `exit 3` ⇒ 是**同步面把本地私有目录也带上了**。
        #   语义: `agent-out/` 是**框架自有**的本地结果区（与 `out/` 同族），**不是**被同步的工作区内容。
        #   ⚠ **为什么写在代码里而不是改 proj 的 `.agentsync`**: 后者是**运行时载体**里的文件（`tmp/dogfood-ws/.agentsync`），
        #     **不在版本控制内** ⇒ 修它会随载体重建而**静默消失**（本仓纪律: 修复必须落在版本控制内的真值源上）。
        #     实测该文件当下只排除了 `archive/`、`runs/` —— 两个在该载体里**并不存在**的目录（= 排了个寂寞）。
        #   ⚠ **O-78② 已收口（2026-09-26）**：本节原写"**本轮只修已证实的这一个**；`out/`/`.attach/` 是否同病、
        #     以及'载体 `.agentsync` vs 本清单'如何合流，见 O-78（待实测再定）"。
        #     ⇒ 现在改为**从唯一真值常量取值**（`$Script:FRAMEWORK_RESERVED_DIRS`，与站上 diff 过滤**同源**），
        #     不再"补一个漏一个"；载体 `.agentsync` 仍是**叠加**的另一处排除源（它是按项目的额外排除，不是替代）。
        $excl = @($excl) + $Script:FRAMEWORK_RESERVED_DIRS
        $exArgs = Convert-ToExcludeArgs $excl
        # 2026-09-23 (F-14): 三处 tar 名都必须带 per-invocation 身份 —— 原为共享固定名
        #   `agent-cli-sync-<proj>.tar`(本地 temp 与**站上 /tmp** 同名), 而 **sync 发生在远端 flock 之前**
        #   ⇒ 同 proj 并发 sync 互删 ⇒ 实测 `sync failed: Cannot find path '…\Temp\agent-cli-sync-dogfood.tar'`。
        #   这是 BLINDSCAN-v3 §3 那条跨条目纪律的**第三次实例**(前两次 = F-1 探针 / F-2 死路径)。
        $tarFile = Join-Path $env:TEMP "agent-cli-sync-$proj-$($Script:RUN_TOKEN).tar"
        if (Test-Path $tarFile) { Remove-Item $tarFile -Force | Out-Null }
        Push-Location $projRoot
        try {
            $tarArgs = @('-cf', $tarFile, '--force-local') + $exArgs + @('.')
            & $Script:GNU_TAR @tarArgs
            if ($LASTEXITCODE -ne 0) { throw "tar sync failed (rc=$LASTEXITCODE; trim .agentsync if exceed)" }
        } finally { Pop-Location }
        $size = (Get-Item $tarFile).Length
        if ($size -gt 200MB) { throw "sync pkg $([math]::Round($size/1MB,1))MB > 200MB cap, add excludes (G4)" }
        scp -q -o BatchMode=yes -o ConnectTimeout=10 $tarFile "${hostName}:/tmp/agent-cli-sync-$proj-$($Script:RUN_TOKEN).tar"
        if ($LASTEXITCODE -ne 0) { throw "NETFAIL: scp sync failed (rc=$LASTEXITCODE) - station likely down" }
        $body = @"
set -eu
W="$Script:WORKSPACE_ROOT/$proj"
mkdir -p "`$W"
cd "`$W"
tar -xf /tmp/agent-cli-sync-$proj-$($Script:RUN_TOKEN).tar -C "`$W"
echo "sync OK: `$(du -sh "`$W" | cut -f1)"
"@
        Invoke-RemoteScript -HostName $hostName -ScriptBody $body -LocalName "agent-cli-ws-sync.sh" | Out-Null
    }
    elseif ($act -eq 'archive') {
        # O-02 (2026-09-14): formal archive - timestamp snapshot tar of remote workdir,
        #   kept in ~/agent-workspaces-archive/<proj>/. Preserves live workdir + station memory (R7).
        # Single-quoted here-string: all $ literal (PS keeps $.Replace injects paths reliably vs $Script: interpolation ambiguity).
        $body = @'
set -eu
W=__PLACEHOLDER_W__
AR=__PLACEHOLDER_AR__
STAMP=$(date +%Y%m%d-%H%M%S)
mkdir -p "$AR"
if [ ! -d "$W" ]; then echo "ARCHIVE_SKIP nodir $W"; exit 0; fi
tar -C "$(dirname "$W")" -cf "$AR/__PLACEHOLDER_P__-$STAMP.tar" "$(basename "$W")"
SIZE=$(du -h "$AR/__PLACEHOLDER_P__-$STAMP.tar" | cut -f1)
echo "ARCHIVED $AR/__PLACEHOLDER_P__-$STAMP.tar ($SIZE) live workdir preserved (R7)"
ls -1 "$AR" | sort
'@
        $body = $body.Replace('__PLACEHOLDER_W__', "$Script:WORKSPACE_ROOT/$proj").Replace('__PLACEHOLDER_AR__', "$Script:WORKSPACE_ARCHIVE_ROOT/$proj").Replace('__PLACEHOLDER_P__', $proj)
        Invoke-RemoteScript -HostName $hostName -ScriptBody $body -LocalName "agent-cli-ws-archive.sh" | Out-Null
    }
    else { throw "unknown workspace action: $act (create|sync|archive)" }
}

# ---------------- M3 router ----------------

function Resolve-Model {
    # returns hashtable @{ id; station } or $null if resolution fails (unknown alias/id)
    param([string]$model)
    if (-not $model) { return $null }
    $name = $model.Trim()
    if ($Script:ROUTE_TABLE.ContainsKey($name)) { return $Script:ROUTE_TABLE[$name] }
    return $null
}

function Invoke-Router {
    # D6 M3: three hard reject rules -> caller exit code (2/4/0).
    #   rule A: model missing          -> reject exit 2
    #   rule C: model not in route     -> reject exit 2
    #   rule B: local-only + opencode/*(Zen egress) -> reject exit 4  (owner-policy: no override)
    param(
        [string]$model,
        [string]$sensitivity
    )
    if (-not $sensitivity) { $sensitivity = 'public' }

    # rule A: missing model (explicit-model invariant #3)
    if (-not $model) { Write-Host 'REJECT missing-model (exit 2) - explicit model required (inv 3)'; return 2 }

    # resolve alias/full-id -> @{id;station}
    $r = Resolve-Model $model
    if (-not $r) { Write-Host "REJECT unknown-model ($model) exit 2 - not in route table"; return 2 }

    $id = $r['id']
    $station = $r['station']

    # rule B: local-only never leaves the console。**判据 = 后端属性**（W1a 2026-09-21：不再看型号前缀
    #   `^opencode/` —— 白名单式判据每加一个云后端就漏一次，已漏两次）。
    #   ⚠ **claude 通道豁免**：该通道的实际后端由 P3/D7 决定（`local-only` ⇒ 站上本地引擎 = 不出网；
    #     其余 ⇒ OpenRouter = 出网），故交由 `Invoke-Task-Claude` 以 `-backendEgress (-not $backendLocal)` 按运行时判；
    #     此处若按 route id 判会**误杀 P3**（也会误杀 D7 的站上 OpenRouter 分支）。
    if ([string]$r['cli'] -ne 'claude') {
        $rejB = Get-SensitivityBackendReject -sensitivity $sensitivity -backendEgress (Get-BackendEgress $id)
        if ($rejB) { Write-Host "REJECT $rejB (route, $id) exit 4 - no override channel (owner-policy)"; return 4 }
    }

    Write-Host "ROUTE ok: $model -> $id (station $station, sensitivity=$sensitivity)"
    return 0
}

# ---------------- 6.4 complexity routing ----------------

function Resolve-Profile {
    # 6.4: {model-alias, complexity, taskType} -> resolved inference-param profile.
    # profile = {profile, context, max_output, thinking(ON/OFF), template, reasoning_format, flavor, source}
    # priority: taskType > complexity > default(reason). code/doc force thinking OFF (实测: 满ctx+最高思考横测
    # 代码题思考开启对质量负收益 - cost 94.9x; 见 model-eval/results-ledger 配置变体对照 2026-09-06).
    # reasoning_format fixed = qwen: `--reasoning-format deepseek` 剥不动 qwen 的 thinking/response 标签
    # (llama.cpp #24671, 本集群实证 reasoning_content=0).
    param([string]$model, [string]$complexity, [string]$taskType, [int]$EngineCtx = 0)
    # EngineCtx > 0 = real n_ctx detected from target engine (radical fix B). When present,
    # it becomes the ONLY source of truth: profile.context is clamped to min(intent, EngineCtx),
    # eliminating the engine-ctx < request 400 deadlock (refdedupe 12536 vs nothink -c 8192).
    $typeProfiles = @{
        code    = @{ name='code';    context=8192;  max_output=8192;  thinking='OFF'; template='froggeric'; reasoning_format='qwen'; flavor='nothink' }
        reason  = @{ name='reason';  context=32768; max_output=8192;  thinking='ON';  template='froggeric'; reasoning_format='qwen'; flavor='think' }
        concept = @{ name='reason';  context=32768; max_output=8192;  thinking='ON';  template='froggeric'; reasoning_format='qwen'; flavor='think' }
        numeric = @{ name='short';   context=8192;  max_output=2048;  thinking='ON';  template='froggeric'; reasoning_format='qwen'; flavor='think' }
        doc     = @{ name='doc';     context=0;     max_output=8192;  thinking='OFF'; template='froggeric'; reasoning_format='qwen'; flavor='nothink' }
    }
    $compProfiles = @{
        short    = @{ name='short';  context=8192;  max_output=2048;  thinking='ON';  template='froggeric'; reasoning_format='qwen'; flavor='think' }
        standard = @{ name='reason'; context=32768; max_output=8192;  thinking='ON';  template='froggeric'; reasoning_format='qwen'; flavor='think' }
        long     = @{ name='long';   context=0;     max_output=16384; thinking='ON';  template='froggeric'; reasoning_format='qwen'; flavor='long' }
        auto     = @{ name='reason'; context=32768; max_output=8192;  thinking='ON';  template='froggeric'; reasoning_format='qwen'; flavor='think' }
    }
    # O-200 (2026-12-17): 移除死别名 nemotron/qwen/gpt-oss（模型已退役、路由已清）
    $ctxMax = @{ 'lightning'=262144; 'ultra'=1000000; 'free-1m'=1000000 }
    $modelCtx = 262144
    if ($model -and $ctxMax.ContainsKey($model)) { $modelCtx = $ctxMax[$model] }
    # radical fix B: engine real n_ctx overrides the static ctxMax table entirely when known.
    # (engine ctx = ONLY truth; static table is fallback for engines lacking /props)
    if ($EngineCtx -gt 0) { $modelCtx = $EngineCtx }
    $pro = $null; $src = ''
    if ($taskType -and $typeProfiles.ContainsKey($taskType)) { $pro = $typeProfiles[$taskType].Clone(); $src = "type=$taskType" }
    elseif ($complexity) {
        $cl = if ($compProfiles.ContainsKey($complexity)) { $complexity } else { 'auto' }
        $pro = $compProfiles[$cl].Clone(); $src = "complexity=$complexity"
    }
    else { $pro = $compProfiles['auto'].Clone(); $src = 'default' }
    # context=0 sentinel -> model context max (long/doc)
    if ($pro['context'] -le 0) { $pro['context'] = $modelCtx }
    # conflict: type=code/doc + complexity=long -> keep thinking OFF, bump context to large
    if ($taskType -and $complexity -eq 'long' -and $pro['name'] -in @('code','doc')) { $pro['context'] = $modelCtx }
    if ($pro['name'] -in @('code','doc')) { $pro['thinking'] = 'OFF' }
    # radical fix B: engine ctx clamp. Engine ctx = ONLY truth; intent>engine -> clamp +
    # WARN so the 400-deadlock is impossible and the mismatch is visible in meta.
    if ($EngineCtx -gt 0 -and $pro['context'] -gt $EngineCtx) {
        $pro['context'] = [int]$EngineCtx
        $src = "$src;ctx-clamped-to-engine=$EngineCtx"
    }
    return [pscustomobject]@{ profile=$pro['name']; context=$pro['context']; max_output=$pro['max_output'];
                             thinking=$pro['thinking']; template=$pro['template']; reasoning_format=$pro['reasoning_format'];
                             flavor=$pro['flavor']; source=$src }
}

# ---------------- O-25 P0-①: model-flavor throughput bench (dispatch-time estimate) ----------------

# $TpBench: route model id -> { prefill_tps; decode_tps; src }. Source: THROUGHPUT-BASELINE.md anchors.
# Only HIT rows produce an estimate; MISS rows never fabricate (no-bench discipline: source must be non-empty).
# prefill omitted (null) = unmeasured -> prefill_sec treated as 0 (agent budget is decode-dominated).
# ASCII only on purpose: Edit strips UTF-8 BOM, PS5.1 re-decode of non-ASCII comments can crash parse.
$TpBench = @{
    # O-200 (2026-12-17): 移除死路由 `local/gpt-oss` / `local/nemotron` 两行（模型已退役、无派发别名）
    # 2026-09-16 转正为派发别名后补入 (src 见 THROUGHPUT-BASELINE.md, 均为 decode-level)
    'local/m27-q4ks'           = @{ prefill = $null; decode = 21.5; src = 'THROUGHPUT-BASELINE#L16 (MiniMax-M2.7 UD-IQ4_XS, C 单机)' }
    'local/qwen3.8-flash-next' = @{ prefill = $null; decode = 19;   src = 'THROUGHPUT-BASELINE#L18 (flash-next 短ctx 19-20; 长ctx 塌缩 5.5-6.1)' }
    # deepseek-v4-flash-0731(7.9) 仍非派发别名 -> MISS here until routed via this table.
}

function Get-ThroughputEstimate {
    # Dispatch-time budget estimate (O-25 criteria-3): prefill + decode phases x agent-loop fudge.
    # NON-linear: pure tok/throughput is a lower bound; tool-call/thought/retry adds real wall-clock.
    param([string]$modelId, [int]$maxOutput, [int]$context, [double]$fudge = 1.6)
    # O-39: **出网档（egress）按设计不提供预估** —— 无本地 prefill/decode（延迟在 provider 侧），
    #   硬套 tok/s 公式只会产出**编造数字**（违反本表"no-bench 不打荒"纪律）⇒ 返回第三种状态 `na`。
    #   ★ 必须与"本地档缺基准"**分开报**：两者混成同一句 MISS ⇒ 后者会**隐身**
    #     （"出网档本该 MISS"成了遮住"某本地档一直没测"的挡箭牌 —— 本仓最贵的一类错：把两件事说成一件）。
    if ($modelId -like 'openrouter/*') { return @{ hit = $false; na = $true } }
    if (-not $TpBench.ContainsKey($modelId)) { return @{ hit = $false; na = $false } }
    $b = $TpBench[$modelId]
    $prefillSec = if ($b.prefill -and $context -gt 0) { ([double]$context / [double]$b.prefill) } else { 0.0 }
    $decodeSec  = if ($b.decode -gt 0) { ([double]$maxOutput / [double]$b.decode) } else { 0.0 }
    $total = (([double]$prefillSec + $decodeSec)) * $fudge
    return @{ hit = $true; prefill = $prefillSec; decode = $decodeSec; total = $total; src = $b.src }
}

# ---------------- M4 lock/state ----------------

# ── D7-P1/P2 状态名落站（B3，2026-10-01；契约 `D7-PROTOCOL-CONTRACT.md` §1 与 §1.6）─────────
# ★★ **本块是站上 `.agent-state.json` 词汇的唯一真值** —— 不许在别处再抄一份词表。
#   契约 §1 的相序列 = `drafted→dispatched→claimed→executing→collected→mech_verified→…`
#   而站上这个文件**只承载工作站侧的两个相** + 两个**非契约生命周期词**：
#     `claimed`   ← P1 领取（B3 之前写的是 `running`）
#     `executing` ← P2 执行（B3 之前写的是 `running`）
#     `done`      ← ★ **非契约词**：锁释放 = 持锁进程退出。**不是** D7 终态。
#     `orphaned`  ← ★ **非契约词**：孤儿回收（`out/` 已归档到 `out/orphaned/`）。
#   ⚠⚠ **为什么 `done`/`orphaned` 不许写成 `accepted`/`rejected`**：红线 1「完成信号权
#     只在主控站」（契约 §1.2 / `d7_block('RL1')`）⇒ 工作站写终态 = **产出方自评**。
#     这两个词必须在契约 §1.6 登记为**非契约词**，否则下一个人会把它当相来读。
#   ⚠⚠ **孤儿判据必须与写入点同批改**：旧判据逐字比 `= running`，而 `running` 已不再被写出
#     ⇒ 只改写方 = 孤儿检测**静默失效**（fail-open，本仓最防的形态）。故活跃态判据也收进本块，
#     作为**唯一表达式**被两个 station body 插值（不各写一份）。
$Script:STATE_CLAIMED   = 'claimed'    # P1 领取（契约相）
$Script:STATE_EXECUTING = 'executing'  # P2 执行（契约相）
# 站上 bash 的"活跃态"谓词。★ `running` = **legacy**：B3 之前写出的残留 state 件仍是这个词
#   ⇒ **保留可读**（否则残留件的孤儿回收会静默失效）；但**新写入点一律不产出它**。
#   判据 = 夹具 `b3④/⑤`（"legacy 可读但不写"）。
$Script:STATE_ACTIVE_ERE = '^(claimed|executing|running)$'

function Invoke-LockState {
    # D6 M4: acquire/release/status on remote .agent-lock + .agent-state.json (orphan detection)
    # Lock held on station via flock fd 9 (R14: remote script on disk). Exit codes:
    #   0 ok (or orphan recovered) / 3 lock held (owner pid reported) / 2 bad act.
    # hold>0 (acquire only): keep script running that many secs so A9 can observe contention.
    param(
        [string]$act,       # acquire|release|status
        [string]$proj,
        [string]$hold,      # seconds to hold lock after acquire (A9 concurrency test)
        [string]$hostName,
        [switch]$WorkerEntry,   # D167: opt-in fixed worker entry (default off)
        [switch]$StationLock,   # D168: opt-in station-wide cross-tenant gate (D6-6 #2)
        [string]$Mode = ''      # station lock mode: shared|exclusive (default exclusive)
    )
    if (-not $hostName) { $hostName = 'scott-lau-GTR-Pro.local' }
    $W = "$Script:WORKSPACE_ROOT/$proj"
    if (-not $hold) { $hold = '0' }

    $sleepLine = ''
    if ($act -eq 'acquire' -and [int]$hold -gt 0) { $sleepLine = "sleep $hold  # hold fd open for A9 contention test" }
    # B3: 用**朴素局部名**捕获（而不是在双引号 here-string 里赌 `$Script:x` 的插值行为；
    #   本仓纪律：耦合点越少越好）。唯一真值仍是上面的 `$Script:STATE_*`。
    $activeEre = $Script:STATE_ACTIVE_ERE
    $stClaimed = $Script:STATE_CLAIMED

    # PS5.1 gotcha: inside here-string the REMOTE vars must be backtick-escaped.
    # Only PS-side vars ($act, $sleepLine) are interpolated here directly.
    if ($StationLock) {
        # D168 (ADR-0013 D6-6 #2): station-wide gate -- ONE lock file shared by every proj.
        #   Shared iff Mode=shared, exclusive otherwise. Opt-in: callers pass -StationLock.
        $lockMode = if ($Mode -eq 'shared') { 'shared' } else { 'exclusive' }
        $lockShared = if ($lockMode -eq 'shared') { '1' } else { '0' }
        $stationRoot = $Script:WORKSPACE_ROOT
        $body = @"
set -u
SR="$stationRoot"
SL="`$SR/.station-lock"
SS="`$SR/.station-lock.state"
mkdir -p "`$SR"
LOCK_SHARED=$lockShared
LOCK_FLAGS=""
[ "`$LOCK_SHARED" = 1 ] && LOCK_FLAGS="-s"
case "$act" in
  acquire)
    exec 8> "`$SL"
    if ! flock `$LOCK_FLAGS -n 8; then
      owner=`$(grep -o '"pid": *[0-9]*' "`$SS" 2>/dev/null | grep -o '[0-9]*' | head -1)
      op=`$(grep -o '"proj": *"[^"]*"' "`$SS" 2>/dev/null | cut -d'"' -f4)
      [ -z "`$owner" ] && owner=unknown
      [ -z "`$op" ] && op=unknown
      echo "STATION_LOCK_HELD owner_pid=`$owner proj=`$op mode=`$( [ -n "`$LOCK_FLAGS" ] && echo shared || echo exclusive )"
      exit 3
    fi
    printf '{"state":"station-held","pid":%d,"ts_start":"%s","proj":"%s","mode":"%s","host":"agent-cli"}' "`$$" "`$(date -Is)" "$proj" "$lockMode" > "`$SS"
    echo "STATION_LOCK_ACQUIRED pid=`$$ proj=$proj mode=$lockMode"
    $sleepLine
    ;;
  release)
    printf '{"state":"done","pid":%d,"ts_start":"%s","proj":"%s","mode":"%s","host":"agent-cli"}' "`$$" "`$(date -Is)" "$proj" "$lockMode" > "`$SS"
    echo "STATION_LOCK_RELEASED proj=$proj"
    ;;
  status)
    if [ -f "`$SS" ]; then cat "`$SS"; echo; else echo "NO_STATION_STATE"; fi
    ;;
  *) echo "bad station lock action: $act"; exit 2 ;;
esac
"@
    }
    else {
    $body = @"
set -u
W="$W"
S="`$W/.agent-state.json"
mkdir -p "`$W" "`$W/out"
case "$act" in
  acquire)
    # orphan check first: running + dead pid => archive out/ -> orphaned -> recoverable
    if [ -f "`$S" ]; then
      st=`$(grep -o '"state": *"[^"]*"' "`$S" | head -1 | cut -d'"' -f4 2>/dev/null)
      pid=`$(grep -o '"pid": *[0-9]*' "`$S" | grep -o '[0-9]*' | head -1)
      if echo "`$st" | grep -qE "$activeEre" && [ -n "`$pid" ] && ! kill -0 "`$pid" 2>/dev/null; then
        mkdir -p "`$W/out/orphaned"
        cp -r "`$W/out/"* "`$W/out/orphaned/" 2>/dev/null || true
        printf '{"state":"orphaned","pid":%s,"ts_start":"%s","task_id":"","host":"agent-cli"}' "`$pid" "`$(date -Is)" > "`$S"
        echo "ORPHAN_RECOVERED pid=`$pid archived out/ -> orphaned, then re-acquire"
      fi
    fi
    exec 9> "`$W/.agent-lock"
    if ! flock -n 9; then
      owner=`$(grep -o '"pid": *[0-9]*' "`$S" 2>/dev/null | grep -o '[0-9]*' | head -1)
      [ -z "`$owner" ] && owner=unknown
      echo "LOCK_HELD owner_pid=`$owner"
      exit 3
    fi
    printf '{"state":"$stClaimed","pid":%d,"ts_start":"%s","task_id":"locktest","host":"agent-cli"}' "`$$" "`$(date -Is)" > "`$S"
    echo "LOCK_ACQUIRED pid=`$$"
    $sleepLine
    ;;
  release)
    printf '{"state":"done","pid":%d,"ts_start":"%s","task_id":"locktest","host":"agent-cli"}' "`$$" "`$(date -Is)" > "`$S"
    echo "LOCK_RELEASED pid=`$$"
    ;;
  status)
    if [ -f "`$S" ]; then cat "`$S"; echo; else echo "NO_STATE"; fi
    ;;
  *) echo "bad lock action: $act"; exit 2 ;;
esac
"@
    }
    $code = Invoke-RemoteScript -HostName $hostName -ScriptBody $body -LocalName "agent-cli-lock-$act.sh" -WorkerEntry:$WorkerEntry
    return $code
}

# ---------------- M2 task full-chain ----------------

function Resolve-LedgerPath {
    # 2026-11-02 (ADR-0013 D6⑥④): **台账分租户（默认关）** —— 按租户分文件 + 内核只读聚合。
    #   为什么: 单文件台账在多 master/多租户下是**线性累积的共享写点**；分文件后**每条事件流
    #   仍单写者**（`I-1` 不破），内核只读合并（`ops/cluster_agent.py` 的 `_agent_ledger_files`）。
    #   ⚠ **默认关** ⇒ 返回原路径，现网行为逐字不变。
    #   ⚠ 租户文件名 = proj 净化；**含非安全字符时加 8 位 hash**（防 `a/b` 与 `a_b` 撞同一流）。
    param([string]$Proj)
    $legacy = Join-Path $Script:REPO_ROOT 'ops\station-bin\agent-runs.log'
    if ($env:AGENT_LEDGER_TENANT -ne '1') { return $legacy }
    $safe = ($Proj -replace '[^A-Za-z0-9._-]', '_')
    if (-not $safe) { $safe = '_unknown' }
    if ($safe -ne $Proj) {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $h = -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Proj))[0..3] |
                        ForEach-Object { $_.ToString('x2') })
        }
        finally { $sha.Dispose() }
        $safe = "$safe-$h"
    }
    return (Join-Path $Script:REPO_ROOT ("ops\station-bin\agent-runs.d\$safe.log"))
}

function Add-LedgerLine {
    # 2026-09-23 (F-4): **并发追加安全** —— 用"打开-写入-关闭 + 冲突重试"代替裸 `Add-Content`。
    #   为什么: 裸 `Add-Content` **无显式互斥**(依赖"单行短于缓冲"的偶然性 —— 实测两进程各写一行
    #   未损坏, 但**无保证**); 而 ledger 是**每次 run 都要追加的共享单文件** ⇒ 一旦交错,
    #   证据链里的 run 记录就被损坏(**比"漏一行"更难查**)。
    #   判据同 BLINDSCAN-v3 §3 的跨条目纪律: 共享路径**要么带 per-invocation 身份、要么走真锁**;
    #   ledger **必须共享**(它是全局台账), 故只能走锁 —— 这里用 `FileShare.Read` 隐式互斥 + 退避重试。
    param([string]$Path, [string]$Line, [System.Collections.IDictionary]$GuardSink = $null)
    # ADR-0013 D6⑥④: 分租户后**首次写**时目录可能尚不存在 —— 先建父目录，否则首条就丢。
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        try { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        catch { return $false }
    }
    # ── ★★ B3（2026-10-01）：`I-1` 单写者 —— **事件流写点**就是它的正确调用点 ──────────────────
    # 契约 §1.6「不堆在 P5 一处」：`I-1` 归**事件流写点**（`Add-LedgerLine`）；四条目各有其位。
    # ★ **放在重试循环之前 ⇒ 只跑一次**（判的是"谁在写"，与本次 append 成功与否无关）——
    #   放进循环里会让重试次数变成判据调用次数（同一事实被报 N 次）。
    # ⚠ **归零纪律**：本函数返回 `$true`/`$false` ⇒ 调用一律具名赋值（**不**裸跑），不许有对象混进管道。
    $d7i1 = Invoke-D7Cli -Argv @('--d7-block', 'I1') -Json @{ actor = 'master'; target = 'events' }
    if ($d7i1['code'] -ne 0) {
        # ★ ADR-0017：转硬拒由 `Resolve-D7RuleEnforce` 键 `I1` 定（默认 `$false` ⇒ 与此前逐字节等价）
        if (Resolve-D7RuleEnforce -Rule 'I1') {
            Write-Host ("D7_I1_HARD_REJECT: " + $d7i1['line'] + " ⇒ **转硬拒**（ADR-0017）⇒ 拒写事件流")
            return $false
        }
        Write-Host ("D7_I1_REJECT: " + $d7i1['line'] + " ⇒ **灰度期：不阻断**")
    }
    # ★ 报数落点（2026-10-01 · task 侧）：`I1` 的三态码（缺省 `$null` ⇒ 既有调用零影响）
    if ($GuardSink) { $GuardSink['I1'] = [int]$d7i1['code'] }
    for ($i = 0; $i -lt 10; $i++) {
        try {
            $fs = [IO.File]::Open($Path, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
            $sw = New-Object IO.StreamWriter($fs, (New-Object Text.UTF8Encoding $false))
            $sw.WriteLine($Line)
            $sw.Flush(); $sw.Dispose(); $fs.Dispose()
            return $true
        }
        catch {
            if ($i -ge 9) { return $false }
            Start-Sleep -Milliseconds (20 * ($i + 1))
        }
    }
    return $false
}

# ── O-90（2026-09-26）：**流程前置** —— 门禁未过 ⇒ 拒绝派发 ─────────────────────
# 为什么要有：派发前的既有前置**全是资源 / 安全层** —— `Invoke-StationReady` / `Invoke-SlotGate` /
#   `Assert-AgentOutWritable` / `Enter-WorkspaceLease` / `Test-CardSafetyDeclared`
#   ⇒ **没有任何机制**表达"**这道门禁没过，就不要启动这次派发**"。
#
# ★ 与参考实现（Spec_Runner 的 `gate` + `--require-gate`）**两处刻意不同**：
#   ① **当场跑，不查历史记录** —— Spec_Runner 把 verdict 落进事件流、`--require-gate` 查那条记录；
#      那样**必须**额外解决"**上次过了 ≠ 现在过了**"（其 README 未提绑定）。
#      我们改成**在派发前当场执行门禁** ⇒ 那个问题**结构性消失**（跑的就是此刻的树）。
#      代价：每次派发都要多付一次门禁（本仓 `rpc-check` 约 15–30 s，远小于一次 run）。
#   ② **verdict 不只看 exit code** —— 本仓 O-89 实测过 `exit 0 而一条断言都没跑`（门禁仍报 PASS）
#      ⇒ 本实现**同时要求"输出里有一个汇总行"**。
#      ⚠ 射程必须说清：它只保证"**有收尾**"，**不保证"判了该判的"** —— 后者本机制解决不了。
#
# 卡如何要求：front-matter `require-gate: <名>`（不写 = 不要求；见 `Get-FrontMatter` 白名单）。
# 门禁名 → 命令的**单一真值**下面这张表（未登记 ⇒ fail-closed 拒绝，不猜）。
$Script:GATE_TABLE = [ordered]@{
    'rpc-check' = 'py ops/rpc_check.py'
    'py-tests'  = 'py tests/run_py_tests.py'
}
# 汇总行形态。⚠ 只收**明确的收尾行**，不用 `PASS\b` 这种宽模式 —— 否则"看起来更硬的判据其实没读到"。
$Script:GATE_SUMMARY_RE = '^\s*(RESULT:|结论:|结果:|ALL PASS|ACCEPT_OK=)'
# **进程内**复用表（key = 门禁名）。为什么需要：批量派发时 N 张卡可能声明同一道门禁，
#   不缓存就会跑 N 次（本仓 `rpc-check` 约 15–30 s ⇒ 5 张卡 ≈ 2.5 min 白付）。
# ⚠ 它的**假设**必须写明：**同一进程内的解析期里，被门禁判定的那棵树没有变**。
#   该假设在"一次 batch 解析循环（秒级）"内成立；跨进程**不复用**（每次调用都是新进程）⇒ 不掩盖漂移。
$Script:GATE_CACHE = @{}


function Test-GateSummaryOk {
    # **纯函数**（离线夹具可测）：门禁输出里**有没有一个汇总行**。
    # 返回 @{ ok; line; reason }。⚠ 它判的是"**有没有收尾**"，不是"断言是否真的全过"。
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return @{ ok = $false; line = ''; reason = '输出为空' } }
    $lines = @($Text -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    if ($lines.Count -eq 0) { return @{ ok = $false; line = ''; reason = '输出只有空白' } }
    $hit = @($lines | Where-Object { $_ -match $Script:GATE_SUMMARY_RE })
    if ($hit.Count -eq 0) {
        return @{ ok = $false; line = ([string]$lines[-1]).Trim()
                  reason = '无汇总行（exit 0 也可能一条断言都没跑 —— O-89）' }
    }
    return @{ ok = $true; line = ([string]$hit[-1]).Trim(); reason = '' }
}


function Resolve-GateCommand {
    # **纯函数**：门禁名 → 命令。未登记 ⇒ `$null`（**fail-closed，不猜**）。
    param([string]$Name)
    if (-not $Name) { return $null }
    if ($Script:GATE_TABLE.Contains($Name)) { return [string]$Script:GATE_TABLE[$Name] }
    return $null
}


function Invoke-GateCheck {
    # 流程前置的**执行壳**（有副作用 ⇒ 不进离线夹具；判据本体 = `Test-GateSummaryOk` + exit）。
    # 返回 $true/$false；**调用方据此拒绝派发**（`return 3`）。
    param([string]$Name, [string]$Card)
    if ($Script:GATE_CACHE.ContainsKey($Name)) {
        $c = $Script:GATE_CACHE[$Name]
        Write-Host "GATE_REUSE: $Name · **本次进程内已跑过**（假设：解析期内树未变）· 汇总=$($c.line)"
        return [bool]$c.ok
    }
    $cmd = Resolve-GateCommand $Name
    if (-not $cmd) {
        Write-Host "GATE_BLOCK: 未登记的门禁名 '$Name' ⇒ fail-closed 拒绝派发"
        Write-Host "  已登记: $((@($Script:GATE_TABLE.Keys)) -join ' | ')  （新增门禁请登记进 `$Script:GATE_TABLE`）"
        $Script:GATE_CACHE[$Name] = @{ ok = $false; line = '未登记' }
        return $false
    }
    Write-Host "GATE_RUN: $Name -> $cmd   (cwd=$Script:REPO_ROOT · card=$Card)"
    $out = ''; $code = 0
    Push-Location $Script:REPO_ROOT
    try {
        $out = (Invoke-Expression $cmd 2>&1 | Out-String)
        # 原生命令才会设 $LASTEXITCODE；纯 cmdlet ⇒ 保持 $null（视为 0，不当成失败）
        $code = if ($null -eq $LASTEXITCODE) { 0 } else { [int]$LASTEXITCODE }
    }
    catch { $out = "$out`n$($_.Exception.Message)"; $code = 1 }
    finally { Pop-Location }
    $sum = Test-GateSummaryOk $out
    if ($code -ne 0) {
        Write-Host "GATE_BLOCK: `$name='$Name' exit=$code ≠ 0 ⇒ 拒绝派发（流程前置）"
        Write-Host "  末行: $($sum.line)"
        $Script:GATE_CACHE[$Name] = @{ ok = $false; line = $sum.line }
        return $false
    }
    if (-not $sum.ok) {
        Write-Host "GATE_BLOCK: `$name='$Name' exit=0 但 $($sum.reason) ⇒ 拒绝派发（流程前置）"
        Write-Host "  末行: $($sum.line)"
        $Script:GATE_CACHE[$Name] = @{ ok = $false; line = $sum.line }
        return $false
    }
    Write-Host "GATE_PASS: $Name · 汇总=$($sum.line)"
    $Script:GATE_CACHE[$Name] = @{ ok = $true; line = $sum.line }
    return $true
}


function Assert-AgentOutWritable {
    # TODO-2 pre-flight (2026-09-07): BEFORE any remote sync/run, verify the console agent-out
    # root is writable from the injected sandbox whitelist. A fresh host session may NOT include
    # D:\Paper\agent-out (Settings UI only; global.json does not apply) -> collect would crash
    # AFTER a long run. Probe early and fail fast instead of wasting a run.
    param([string]$projRoot)
    $outRoot = Join-Path $projRoot 'agent-out'
    # 2026-09-23 (F-1 / O-28 RC③): 探针名必须带 **per-invocation 身份**。
    #   旧名 `_preflight_HHmmss.probe` **只有秒级精度** ⇒ 同一秒内启动的两个进程**撞同一个探针文件**:
    #   一方 `Set-Content`、另一方 `Remove-Item`/读 ⇒ 实测 `PREFLIGHT-FAIL … Stream was not readable` + ABORT exit 12。
    #   危害不在"失败", 而在它**把"并发"伪装成"环境不可写"**(错误归因 ⇒ 运维去查权限, 而真因是并发)。
    #   修法**照抄本仓既有样板** `$Script:TMP_ROOT`(用 RUN_TOKEN 做 per-invocation 隔离) —— 不发明新机制。
    #   ⚠ 本函数被 **task 与 split 两处**调用(F-10) ⇒ **修在函数内, 两处同时受益**, 不必改调用点。
    $probe = Join-Path $outRoot "_preflight_$($Script:RUN_TOKEN).probe"
    try {
        if (-not (Test-Path $outRoot)) { New-Item -ItemType Directory -Path $outRoot -Force | Out-Null }
        Set-Content -Path $probe -Value 'ok' -ErrorAction Stop
        Remove-Item $probe -Force -ErrorAction SilentlyContinue | Out-Null
        Write-Host "PREFLIGHT agent-out=WRITABLE ($outRoot)"
        return $true
    }
    catch {
        Write-Host "PREFLIGHT-FAIL: agent-out NOT writable ($outRoot): $($_.Exception.Message)"
        Write-Host "  -> Settings > Permission & Approval > Custom Configuration: ensure this dir is writable (global.json does NOT apply)."
        return $false
    }
}

function Get-UniqueRunStamp {
    # O-63 (2026-09-25): **原子**取 run 时间戳 —— runDir 名唯一性的唯一来源。
    # 为什么必须原子: 原实现是 `while (Test-Path …) { 递增 }` = **check-then-act**。两个并发进程会**同时**
    #   判"不存在" ⇒ 同时取到同一个 ts（实测 2026-09-25: 两 claude run 同 ts、`TS_DEDUP` **一次都没打印**、
    #   **只产生一个 runDir**(5 件 vs 正常 9 件)、一方 rc=7）。runDir 是**不可回改的证据单元**
    #   ⇒ 撞车 = 证据面混且**归属不可复原**（比丢中间产物严重得多 ⇒ 危害序: runDir ≫ scratch）。
    # 修法: 把"检查"换成"**创建**" —— `New-Item -ItemType Directory` **不带 -Force**：已存在即抛错
    #   ⇒ 只有**一个**进程能拿到该 ts（mkdir 在 NTFS 上是原子的）。冲突则微睡后**换一个** ts 重试。
    # 抢占物位置: `%TEMP%\agent-cli-claims\<ts>` —— **刻意不放进 `agent-out`**：
    #   ① 证据根不该有"判据看不见的杂物"；② audit 只认含 `.agent-run.json` 的目录（`cluster.py` 里
    #   `if not jp.is_file(): continue`）⇒ 空的 runDir 会被**静默跳过** ⇒ 那就是**隐形垃圾**。
    # GC（本仓纪律"登记无出口 ⇒ 腐化"）: 每次派发顺带扫一遍抢占目录 —— ① 对应 runDir **已存在**（该 run
    #   已完成）⇒ 使命结束，删；② 创建超 7 天（早已废弃/被杀）⇒ 删。⇒ 不会无限增长。
    # ⚠ 与 `$Script:TMP_ROOT`/`Assert-AgentOutWritable` 同族：**用"per-invocation 身份"而不是"撞了再改"**。
    param([string]$ProjOutRoot, [int]$MaxTry = 200)
    $claims = Join-Path $env:TEMP 'agent-cli-claims'
    try { if (-not (Test-Path $claims)) { New-Item -ItemType Directory -Path $claims -Force | Out-Null } }
    catch { Write-Host "RUNSTAMP_WARN: 抢占目录不可建($claims): $($_.Exception.Message)"; return (Get-Date).ToString('yyyyMMddHHmmssffff') }
    try {
        $cut = (Get-Date).AddDays(-7)
        foreach ($d in @(Get-ChildItem $claims -File -ErrorAction SilentlyContinue)) {
            if ((Test-Path (Join-Path $ProjOutRoot $d.BaseName)) -or ($d.CreationTime -lt $cut)) {
                # ⚠ O-71 (2026-09-25, 根因已定): **必须 `| Out-Null`** —— 见函数尾注释。
                Remove-Item $d.FullName -Force -ErrorAction SilentlyContinue | Out-Null
            }
        }
    }
    catch { }   # GC 是 best-effort，绝不影响派发
    for ($i = 0; $i -lt $MaxTry; $i++) {
        $cand = [DateTime]::Now.ToString('yyyyMMddHHmmssffff')
        # **原子原语**: `[IO.FileMode]::CreateNew` —— 文件已存在即抛 IOException（文档级保证"创建或失败"）。
        #   ⚠ **此处刻意写全限定名**：它同时是 `tests/test_cli_concurrency_guards.py` 的**对抗样本** ——
        #     该判据必须只认**代码**里的原语，**不能被注释蒙过**（2026-09-25 实测：判据第一版用全文子串
        #     ⇒ 只把代码改成 `OpenOrCreate`、注释保留本串，断言仍报 ALL PASS = **假绿**）。
        #     **别"顺手"把它改回短名 `FileMode::CreateNew`**，否则这个常驻样本就没了。
        #   ⚠ 曾用 `New-Item -ItemType Directory`（它**也**会在已存在时抛 IOException），但**实测 12 进程
        #   并发下仍出现一对重复**（hammer 报 uniq=11）⇒ 换成语义最明确的 CreateNew，并把该原语**钉进夹具**。
        #   另注: `[IO.Directory]::CreateDirectory()` 在目录已存在时**不抛**（返回对象）⇒ **不可**用于抢占。
        $cf = Join-Path $claims ($cand + '.lock')
        try {
            $fs = [IO.File]::Open($cf, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
            $fs.Close(); $fs.Dispose()
        }
        catch { Start-Sleep -Milliseconds 3; continue }
        # 双保险: 若该 ts 的 runDir 已存在（历史遗留 / 跨机同 ts），退掉抢占再换一个
        if (Test-Path (Join-Path $ProjOutRoot $cand)) {
            Remove-Item $cf -Force -ErrorAction SilentlyContinue | Out-Null
            continue
        }
        Write-Host "RUNSTAMP: $cand (atomic claim; O-63)"
        return $cand
    }
    Write-Host "RUNSTAMP_FAIL: $MaxTry 次抢占全冲突(异常时钟?); 放弃"
    return $null
}

# ⚠⚠ O-71 (2026-09-25 · **根因已定, 一手复现**) —— 本函数**返回一个 18 位字符串**, 因此
#   **函数体内每一个 `Remove-Item` 都必须 `| Out-Null`**（已全部补上, 共 2 处）。
#   机理（实测）: 本机 PowerShell profile 把 `Remove-Item` 别名到 `__Safe-Remove-Item-Wrapper`,
#     而该包装器**每次调用都往管道吐一个 `$null`**（对照: 原生 `Microsoft.PowerShell.Management\Remove-Item`
#     吐 0 个 —— 同一命令、同一文件, 两个计数）⇒ 未吞掉输出的调用会把**本函数的返回值**变成
#     `@($null, <ts>)` ⇒ 调用方 `$ts` 变成**数组** ⇒ `"agent-cli-task-$ts.sh"` 里多一个空格 ⇒
#     远端报 `bash: /tmp/agent-cli-task-: 没有那个文件或目录` ⇒ **`exit 255`**。
#   触发条件（解释"为什么时好时坏"）: 只有**抢占 GC 分支真的删了东西**时才会走到那两行
#     ⇒ 判据 = "存在一个 claim, 其 runDir 已存在（或用龄 >7 天）" ⇒ **上一次成功 run 之后的那一次**最容易踩中。
#   危害形状（本仓头号形态）: 故障点离病因很远（报错在 ssh/scp, 病因在本函数）⇒ 容易被误判成"网络/站上问题"。
#   同族: `Invoke-RemoteScript` / `Invoke-RemoteCapture` / `Invoke-Judge` 的收尾删除都已按同一条纪律加过
#     `| Out-Null`（各自注释里写了原因）⇒ 本条是**该纪律的漏用**, 不是新错误。
#   护栏: `_fm_golden_test.ps1` 有**全文件级**断言 —— 代码行里每个 `Remove-Item` 都必须同现 `| Out-Null`。

function Get-LeaseWhoPath([string]$Key) {
    $safe = ($Key -replace '[^A-Za-z0-9]', '_')
    return (Join-Path $env:TEMP "agent-cli-lease-$safe.who")
}

function Format-WorkspaceLeaseHolder([string]$Key) {
    # ★ O-78① (2026-09-26): 拒绝文案**不许猜持有者的模式**。
    #   实测病（DEV-LOG-014 §40.6）：3 个 **shared** run 在跑时，一张想取 exclusive 的卡被拒，
    #     文案却写「已有**排他**派发在跑」⇒ **行为对、文案错**，会把排障方向指反。
    #   为什么不能直接从租约读：租约 = Windows **文件锁**（`FileShare.None` / `FileShare.Read`），
    #     锁上**没有元数据**，且排他持有时**连打开都打不开** ⇒ 想报"持有者是谁"只能靠**旁路文件**。
    #   ⇒ 本函数的立场：**能读到就报事实；读不到就明说不可得** —— 绝不退回去猜。
    $w = Get-LeaseWhoPath $Key
    if (-not (Test-Path $w)) {
        return "持有者**不可得**（无 who 记录 —— 可能由旧版进程 / 另一台控制台 / 手工 ssh 持有）"
    }
    $line = ''
    try { $line = (Get-Content $w -Raw -ErrorAction Stop).Trim() } catch { }
    if (-not $line) { return "持有者**不可得**（who 记录为空或读不到）" }
    if ($line -match 'pid=(\d+)') {
        $hp = [int]$Matches[1]
        if (-not (Get-Process -Id $hp -ErrorAction SilentlyContinue)) {
            return "who 记录**已过期**（pid $hp 已不存在）⇒ 持有者不可确定；原文: $line"
        }
    }
    return $line
}

function Enter-WorkspaceLease {
    # O-62 / C3 + O-62/C1 (2026-09-25): **控制台侧的"工作区租约"** —— 覆盖 staging + 执行**整次派发**。
    # 为什么要有它: 两条通道都直接 `rm -rf <workspace>/.attach` + scp，而站上锁只覆盖"执行相"；
    #   危险序① 发生在 **staging 相**（锁外）⇒ 只有把租约放在**发起方**这一侧才能把 staging 一起圈进来
    #   （与 T1 同一结论: **锁的范围必须 ≥ staging + 执行**）。
    # 三处调用（**同一把逻辑锁、同一 key 格式** ⇒ 跨通道也互斥）:
    #   · 主路 `Invoke-Task`（opencode）：`-Exclusive $leaseX`（有附件 ∨ golden ⇒ 排他；否则**共享**）
    #   · 备路站上（`$useStation`）：`-Exclusive $leaseX`（**同一条危险面规则**）
    #   · 备路本地（有附件时）：`-Exclusive $leaseX`（写的是**控制台** `projRoot\.attach`，**非 per-run**）
    # ⚠ **三条都用 `$leaseX`, 不许写死 `$true`**（2026-09-25 实测回归）: 站上/本地备路一律排他 ⇒
    #   把良性跨通道配对（只读·无附件，6 并发里就有 oc+cc 同站对）也串行化 ⇒ 对照实验当场 REJECT。
    # **模式语义**: `FileShare.None` = 排他；`FileShare.Read`（且只读打开）= 共享 ⇒ 即 rwlock：
    #   共享×共享 允许、其余组合互相排斥。⇒ 良性只读并发（如 6 并发那种）**不受影响**。
    # ⚠ **已登记边界（如实写，别当它解决了全部）**:
    #   ① 只覆盖**控制台发起**的派发；第二台控制台 / 手工 ssh 不在内；
    #   ② 本地模式**只在有附件时**取租约（无附件 ⇒ 不碰 `.attach` ⇒ 无须串行）；
    #   ③ 站上**遗留**的长任务（不是本次控制台发起）不会持有租约 ⇒ 覆盖不到。
    # 释放: 句柄挂脚本作用域、由**进程存活期**持有（进程退出即释放）—— 与主路 flock 的"fd 由进程持有"
    #   同一模型 ⇒ **不必**在每条 return 路径手动释放（也就不会漏放）。
    param([string]$Key, [bool]$Exclusive = $true, [string]$Why = '')
    if (-not $Key) { return $null }
    if (-not $Script:LEASES) { $Script:LEASES = @() }
    $safe = ($Key -replace '[^A-Za-z0-9]', '_')
    $p = Join-Path $env:TEMP "agent-cli-lease-$safe.lock"
    try {
        if ($Exclusive) {
            $fs = [IO.File]::Open($p, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        }
        else {
            # 共享模式: `OpenOrCreate` 不能配 `FileAccess.Read`（组合非法）⇒ 先确保文件存在，再只读打开 + 允许他读
            if (-not (Test-Path $p)) { try { [IO.File]::WriteAllText($p, '') } catch { } }
            $fs = [IO.File]::Open($p, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        }
        $Script:LEASES += $fs
        # ★ O-78① (2026-09-26): 写 **who 旁路**（best-effort）—— 让**被拒的一方**能说出"谁持有"。
        #   ⚠ 写失败**不影响**租约（租约本身才是功能，who 只是诊断）⇒ 故整段吞异常。
        try {
            [IO.File]::WriteAllText((Get-LeaseWhoPath $Key),
                "pid=$PID mode=$(if ($Exclusive) { 'exclusive' } else { 'shared' }) why=$(if ($Why) { $Why } else { '-' }) key=$Key at=$(Get-Date -Format o)")
        }
        catch { }
        return $fs
    }
    catch { return $null }
}

function Get-FrontMatter {
    # minimal front-matter parser from a task card md.
    # P1b (D6 audit 2026-09-03): the card BODY is the clean-room task spec (DESIGN §6.1
    # "正文为干净室任务描述") and MUST be transmitted - previously only the one-line
    # front-matter task: was sent and the whole body was silently dropped (A14 finding:
    # model self-designed the deliverable + self-authored its tests => self-certifying accept).
    param([string]$Path)
    $h = @{ model=''; sensitivity=''; readonly=$false; timeout_s=900; task=''; cli='opencode'; accept=@(); body=''; complexity=''; 'task-type'=''; 'isolate-xdg'=$false }
    # O-24 P0-①: continue-timeout-s - independent resume budget (default = timeout_s)
    $h['continue-timeout-s'] = 0
    # P4 (2026-09-21): fallback-timeout-s - **claude 通道(含 AUTO_FALLBACK 备路)的独立预算**;
    #   0 sentinel = 回落 timeout_s。为什么需要: 备路是被主路失败**触发**的, 若它继承主路那张卡的
    #   timeout_s, 就等于"主路烧剩多少它用多少"(而主路往往是**耗尽**预算才 rc=6 的) ⇒ 备路几乎
    #   必然立刻超时 —— 备路等于白切。故 claude 通道要有**自己的**首跑预算。
    $h['fallback-timeout-s'] = 0
    # W4 裁定 B（2026-09-22）: attach-egress - **附件出网的显式放行**。默认空 = 不放行
    #   ⇒ 有附件 + 后端会出网 ⇒ 拒绝（fail-closed）。判据与理由见 `Get-AttachEgressReject` 注释。
    $h['attach-egress'] = ''
    # O-12: accept-golden single-object {source, cmd} (IMPLEMENTATION §3.1 M1)
    $h['accept-golden'] = @{ source=''; cmd='' }
    # O-16 review ring: advisory judge routing + reserved gate toggle + judge timeout budget
    $h['review-model'] = ''
    $h['review-gate']  = 'false'
    $h['review-timeout-s'] = 0
    # O-92 (2026-09-26): 双盲重推导开关（默认 false ⇒ **行为不变**，存量卡不受影响）。
    #   卡面写 `review-blind: true` ⇒ 评审判完后再跑一次「只给源+命题、不给原产物」的独立重推，
    #   并把两条链的对照结果写进 `review.json` 的 `blind` 段（**advisory，不阻断**）。
    $h['review-blind'] = 'false'
    # O-26 Split-Dispatcher (2026-09-12): decompose ordered shard list. Each item = one shard's
    # task description. Dispatcher splits master card into N sub-cards (one per shard) and fans
    # them across stations (cross-station each 1). Only valid for readable (readonly) big tasks.
    $h['decompose'] = @()
    # ADR-0007 阶段 1 (2026-09-18): evidence-manifest —— 卡声明"该产出哪些证据 + 怎么验"。
    #   形状借 in-toto Statement (subjects: name + path|collect + digest), **不自创语义**。
    #   本阶段只做"声明 + 落 run.json"(原文照收, 不规范化 —— ADR-0005 D2 纪律); 复验侧
    #   由复验器按 run.json 声明的 subjects 走 recipe v2 (recipe 已按条目分派, 无需重建链)。
    $h['evidence-manifest'] = @{ version = ''; subjects = @() }
    # ★★ 2026-10-13（P0 尾款 · D2）：`evidence-budget` —— 卡的**事前预算**声明（附加式、可缺省）。
    #   缺省 ⇒ `anchors=$null` ⇒ `New-TaskContract` 如实进 `gaps`（未声明卡照报，不静默）。
    $h['evidence-budget'] = @{ anchors = $null; tool_calls = $null }
    # O-90 (2026-09-26): require-gate —— **流程前置**：卡声明"派发前哪道门禁必须过"。
    #   默认空 = 不要求（向后兼容：存量卡一个都不带它 ⇒ 行为不变）。
    #   ⚠ 必须登记进本白名单 —— 本函数是**白名单解析**（未知键被静默丢弃），
    #     漏登记会让 `require-gate:` **看起来写了、其实没人读**（= 假防线，O-81 同族）。
    $h['require-gate'] = ''
    # ADR-0009 / A1 (2026-09-29): D6/D7 层级归属的**三条判据**（默认 '' = 未声明 ⇒ 存量卡归属不变）。
    #   ⚠ 本函数是**白名单解析**（未知键被静默丢弃）⇒ 漏登记会让卡里写了这三键却**没人读**
    #     （= 假防线，与上一行 `require-gate` 同一警告，O-81 同族）。求值见 `Resolve-D6D7Boundary`。
    $h['needs_non_producer_verdict'] = ''
    $h['needs_multi_round_review'] = ''
    $h['is_intra_dispatch_quality_gate'] = ''
    # O-125 候选① (2026-09-30): backend —— 执行后端的**显式声明**（默认 '' = 按 `sensitivity` 推导）。
    #   ⚠ 必须登记进本白名单 —— 本函数是**白名单解析**（未知键被静默丢弃），漏登记会让卡里写了
    #     `backend:` 却**没人读**（= 假防线，O-81 同族，与上面两处同一警告）。
    #   解析/判据见纯函数 `Resolve-CardBackendLocal`（含"矛盾即拒"与"未知取值即拒"）。
    $h['backend'] = ''
    $inFreq = $false; $bodyRead = $false; $curKey = ''
    $bodyLines = @()
    $lines = [System.IO.File]::ReadAllLines($Path, [System.Text.UTF8Encoding]::new($false))
    foreach ($l in $lines) {
        # 缺口10 修复 (2026-09-18): 围栏判据加 `-not $bodyRead` 守卫。
        #   原判据"遇 `---` 即翻转"⇒ 正文里的 markdown 分隔线把 inFreq 翻回 true, 其后**正文行**
        #   若形如 `key: value` 且命中已知键, 会被 `$h[$k] = $v` **静默覆盖**已解析的 front-matter
        #   (实测能被覆盖的含 `readonly`/`task`/`model` —— 卡正文可静默改写卡契约)。
        #   `$bodyRead` 一旦置真即表示 front-matter 已闭合, 此后任何 `---` 都只是正文。
        #   回归用例: _fm_golden_test.ps1 的 fence 四例。
        if (-not $bodyRead -and $l.Trim() -eq '---') { if (-not $inFreq) { $inFreq = $true; continue } else { $inFreq = $false; $bodyRead = $true; continue } }
        # O-12 M1: nested source/cmd under accept-golden MUST be matched BEFORE the top-level regex
        # (`\s*` allows leading whitespace, so indented `  source:` would hit the generic key branch
        # and be dropped by the whitelist gate - P2-1/IMPLEMENTATION §3.1).
        elseif ($inFreq -and $curKey -eq 'accept-golden' -and $l -match '^\s{2,}(source|cmd)\s*:\s*(.+)$') {
            $h['accept-golden'][$matches[1].ToLower()] = $matches[2].Trim()
        }
        # ★★ 2026-10-13（P0 尾款 · D2）：`evidence-budget` 二级嵌套 —— 同 accept-golden 先例
        #   （必须排在通用键正则**之前**；只收 `\d+`，非法值保持 $null ⇒ **如实进 gaps**，不猜数）
        elseif ($inFreq -and $curKey -eq 'evidence-budget' -and $l -match '^\s{2,}(anchors|tool_calls)\s*:\s*(\d+)\s*$') {
            $h['evidence-budget'][$matches[1].ToLower()] = [int]$matches[2]
        }
        # ADR-0007 阶段 1: evidence-manifest 三级嵌套。**必须整体排在通用键正则之前** ——
        #   通用分支 `^\s*([A-Za-z_\-]+)\s*:` 允许前导空白, 且 `evidence-manifest` 含 `-` 亦在其
        #   字符类内 ⇒ 若落到通用分支, 会因 ContainsKey 命中而 `$h[$k] = $v`(**空串覆盖**整个
        #   哈希表)。与 accept-golden 嵌套键当年踩的是同一个坑(P2-1/IMPLEMENTATION §3.1)。
        elseif ($inFreq -and $l -match '^\s*evidence-manifest\s*:\s*$') { $curKey = 'evm' }
        elseif ($inFreq -and $curKey -eq 'evm' -and $l -match '^\s{2,}version\s*:\s*(.+)$') {
            $h['evidence-manifest']['version'] = $matches[1].Trim()
        }
        elseif ($inFreq -and $curKey -eq 'evm' -and $l -match '^\s{2,}subjects\s*:\s*$') { $curKey = 'evm-subjects' }
        elseif ($inFreq -and $curKey -eq 'evm-subjects' -and $l -match '^\s*-\s*name\s*:\s*(.+)$') {
            # ADR-0007 3-b-2 (2026-09-18): subject 增 `ephemeral`(设计性临时产物) —— 见代码内注释
            #   与 ADR-0007「3-b-2 本体」: 它把"产物在站上 /tmp、设计上就不进 runDir"与"件丢了"分开。
            # O-40/A-1 (2026-09-24): subject 增 `state`(站上相对工作区路径)——"产物拉回"的远端源。
            #   path = runDir 落盘名(离线复现/链钉住); state = 站上源位置(collect 据此 scp 回); 有 state 才触发拉回。
            $h['evidence-manifest']['subjects'] += @{ name = $matches[1].Trim(); path = ''; collect = ''; digest = ''; ephemeral = $false; state = '' }
        }
        elseif ($inFreq -and $curKey -eq 'evm-subjects' -and $l -match '^\s{2,}(path|collect|digest|ephemeral|state)\s*:\s*(.+)$') {
            $subs = $h['evidence-manifest']['subjects']
            if ($subs.Count -gt 0) { $subs[$subs.Count - 1][$matches[1].ToLower()] = $matches[2].Trim() }
        }
        elseif ($inFreq -and $l -match '^\s*([A-Za-z_\-]+)\s*:\s*(.*)$') {
            $k = $matches[1].ToLower(); $v = $matches[2].Trim()
            $curKey = ''
            if ($h.ContainsKey($k)) {
                if ($k -eq 'accept') { $curKey = 'accept' }
                elseif ($k -eq 'accept-golden') { $curKey = 'accept-golden' }   # O-12: enter nested object mode
                elseif ($k -eq 'decompose') { $curKey = 'decompose' }          # O-26: ordered shard list mode
                elseif ($k -eq 'evidence-budget') { $curKey = 'evidence-budget' }  # P0 尾款(D2): nested budget
                else { $h[$k] = $v }
            }
        }
        elseif ($inFreq -and $curKey -eq 'accept' -and $l -match '^\s*-\s+(.+)$') {
            $h['accept'] += $matches[1].Trim()
        }
        elseif ($inFreq -and $curKey -eq 'decompose' -and $l -match '^\s*-\s+(.+)$') {
            $h['decompose'] += $matches[1].Trim()
        }
        elseif ($bodyRead) {
            $bodyLines += $l
            $t = $l -replace '^#{1,6}\s*任务描述\s*', '' -replace '^#{1,6}\s*', ''
            if (-not $h['task'] -and $t.Trim()) { $h['task'] = $t.Trim() }
        }
    }
    $h['body'] = (($bodyLines -join "`n").Trim())
    if ($h['readonly'] -eq 'true') { $h['readonly'] = $true } else { $h['readonly'] = $false }
    # O-09 isolate-xdg: 并行写任务各自 XDG_DATA_HOME 隔离 opencode.db, 消除同站并发写锁串行化.
    if ($h['isolate-xdg'] -eq 'true') { $h['isolate-xdg'] = $true } else { $h['isolate-xdg'] = $false }
    # ADR-0007 3-b-2: subject 级 `ephemeral` 归一为布尔(与 readonly/isolate-xdg 同法, 不用字符串真值)
    foreach ($s in @($h['evidence-manifest']['subjects'])) { $s['ephemeral'] = ("$($s['ephemeral'])" -eq 'true') }
    $ts = 0
    if (-not [int]::TryParse([string]$h['timeout_s'], [ref]$ts) -or $ts -le 0) { $ts = 900 }
    $h['timeout_s'] = $ts
    # O-24 P0-①: continue-timeout-s - independent resume budget; 0 sentinel = fall back to timeout_s
    $cts = 0
    if (-not [int]::TryParse([string]$h['continue-timeout-s'], [ref]$cts) -or $cts -le 0) { $cts = 0 }
    $h['continue-timeout-s'] = $cts
    # P4 (2026-09-21): fallback-timeout-s - claude 通道的首跑预算; 0 sentinel = 回落 timeout_s
    $fts = 0
    if (-not [int]::TryParse([string]$h['fallback-timeout-s'], [ref]$fts) -or $fts -le 0) { $fts = 0 }
    $h['fallback-timeout-s'] = $fts
    return $h
}

function Get-Sha256Text([string]$text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))
    return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Get-OptionalFileSha256 {
    # RULE-5 Round5：写盘前 after 哈希的灰度封装。产物被判官删除/变为不可读时返回空串，
    # 让 PERM-1 落 unknown（BeforeSha 在、AfterSha 缺），不抛异常改变 review 退出码。
    param([string]$Path)
    try { return ('sha256:' + (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()) }
    catch { return '' }
}

function Get-CardIdentity([string]$card) {
    # ADR-0007 前置(2026-09-18): **卡片身份** —— 卡是最大的注入物(决定 prompt / 验收 / golden / manifest 本身),
    #   而此前 run.json 与站上 .meta **都不记卡** ⇒ "那次跑的是**哪张卡的哪个版本**"不可判、复跑无法定版
    #   (实测: Cpp_Hub 的复现关键 `commit=b278151` **只存在于 prompt 文本**里)。
    #   摘要用**原始字节**(Get-FileHash), 便于任何工具独立复核(`Get-FileHash`/`sha256sum`/python 均可)。
    #   **单一实现点**: 主路与 claude 备路共用本函数(避免两处各算一份而漂移)。
    #   注: 只记 path+hash **不够** —— 卡**会改**(同日实测改了 4 张夹具卡) ⇒ 调用方另把卡字节归档为 runDir `card.md`。
    $o = [ordered]@{ path = [string]$card; sha256 = ''; bytes = 0; front_matter = $false }
    try {
        if (Test-Path -LiteralPath $card) {
            $full = (Resolve-Path -LiteralPath $card).Path
            $o.path = $full
            $o.bytes = [int](Get-Item -LiteralPath $full).Length
            $o.sha256 = "sha256:" + (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLower()
            # "有没有 front-matter" **必须看原文围栏**, 不能用 `$fm.Keys.Count` ——
            #   ⚠ 本轮实测(2026-09-18): `Get-FrontMatter` 返回的是**预置 18 键的固定集**(缺的键=空值)
            #   ⇒ `Keys.Count` **恒为 18**、判据恒真, 护栏曾因此**放行**无 front-matter 卡(与"恒真判据"
            #   同族: 批A 的 `TASK_ID != label`、缺口4 的空件被丢)。按 §4 契约, front-matter 以 `---` 围栏给出。
            $txt = [IO.File]::ReadAllText($full)     # ReadAllText 自动去 BOM
            $o.front_matter = [bool]($txt -match '^\s*---\r?\n')
        }
    }
    catch { Write-Host "CARD_ID_WARN: $($_.Exception.Message)" }
    return $o
}

function New-TaskContract {
    # ── ★★ B 段（2026-10-01）：**P0 立契** —— 卡 → `TaskContract` 信封（D7 协议契约 §1.1）─────
    # 契约本体 = `spec/d6-agent-standard/D7-PROTOCOL-CONTRACT.md`；判据本体 = `ops/rpc_check.py`
    #   的 `validate_envelope`。★ **外壳只产信封、不含判定** —— 判定一律走判据本体（`Test-D7Envelope`），
    #   否则就是"同一事实两处表达"（本仓头号失败形态）。
    # ★ 本函数是**纯函数**（只吃已解析的 `$Fm` / `$CardId`，不碰站、不碰文件系统）⇒ 可离线单测。
    # ★★ 唯一**新增的计算** = `criteria_hash`：本仓原本没有"判据哈希"（调研 §3.3 记 `❌ 无`），
    #   而红线 3「判据与 golden 哈希在 **P0 固化**」正需要它 ⇒ **P0 就是固化点**：
    #   判据文本 → 哈希，随契约定格（此后改判据 ⇒ 哈希变 ⇒ 可判"判据被事后改过"）。
    # ⚠⚠ **如实（不冒充当已具备）**：下列字段本仓**当前不提供真值** ⇒ 填空并登记进 `gaps`：
    #   · `evidence_budget{anchors,tool_calls}` —— ★★ 2026-10-13（P0 尾款 · D2）：**卡面 `evidence-budget:` 声明**
    #     （附加式；缺省 ⇒ 仍如实进 gaps —— 未声明卡照报，不静默）；
    #   · `constraints`（统一禁止项清单）—— 本仓**没有**统一清单，由 `sensitivity`/`readonly`/
    #     `attach-egress` 三字段**分散承载**（调研 §3.3）；⚠ **不把三字段塞进 `constraints`** ——
    #     那是**发明结构**（把"分散声明"说成"统一禁止项清单"）；
    #   · `golden.checksum` —— ★★ 2026-10-13（P0 尾款 · D1）：**P0 即固化**（call-site 算 source 文件哈希，
    #     经 `-GoldenChecksum` 传入）；gap 条件 = **有 golden 而未解析出**（无 golden ⇒ 不适用，不再永报）。
    #   ★ 判据只判"**键在不在**"（A 段 §1.5 的射程）⇒ 它们会**通过**；`gaps` 是给**读的人**看的
    #     "这些值不是真值" ⇒ **不制造假绿**（没有假装有值）。
    param($Fm, $CardId, [string]$GoldenChecksum = '')
    $acc = @()
    foreach ($c in @($Fm['accept'])) {
        $t = ([string]$c).Trim()
        if (-not $t) { continue }
        $acc += [ordered]@{ criteria = $t; criteria_hash = ("sha256:" + (Get-Sha256Text $t)) }
    }
    # ⚠ PS 5.1：`$Fm['k']['sub']` 链式索引在**缺键**的 `$Fm` 上会抛（`$null['sub']` = "Cannot index into a null array"）
    #   ⇒ 二级键一律**先取一级、判空再取**（夹具/第三方调用方的 `$Fm` 不保证带齐种子键）。
    $gFm = $Fm['accept-golden']
    $goldenRef = ''; $goldenCmd = ''
    if ($gFm) { $goldenRef = [string]$gFm['source']; $goldenCmd = [string]$gFm['cmd'] }
    $goldenActive = [bool]($goldenRef -and $goldenCmd)
    $ebFm = $Fm['evidence-budget']
    $ebAnchors = $null; $ebToolCalls = $null
    if ($ebFm) { $ebAnchors = $ebFm['anchors']; $ebToolCalls = $ebFm['tool_calls'] }
    $tc = [ordered]@{
        task_id         = [string]$CardId['sha256']
        task_desc       = [string]$Fm['task']
        accept          = $acc
        golden          = [ordered]@{ ref = $goldenRef; checksum = [string]$GoldenChecksum }
        inputs          = [ordered]@{ ref = 'card.md'; digest = [string]$CardId['sha256'] }
        evidence_budget = [ordered]@{ anchors = $ebAnchors; tool_calls = $ebToolCalls }
        constraints     = $null
        timeout_s       = [int]$Fm['timeout_s']
        sensitivity     = [string]$Fm['sensitivity']
        readonly        = [bool]$Fm['readonly']
    }
    # ★ `gaps` = 本仓**当前不提供真值**的字段（如实报出）。⚠ 它**不是判据**（不阻断、不评分）。
    $gaps = @()
    if ($null -eq $tc['evidence_budget']['anchors']) { $gaps += 'evidence_budget' }
    if ($null -eq $tc['constraints'])                { $gaps += 'constraints' }
    if ($goldenActive -and (-not $tc['golden']['checksum'])) { $gaps += 'golden.checksum' }
    return @{ contract = $tc; gaps = $gaps }
}

function Invoke-D7Cli {
    # ── ★★ B 段（2026-10-01）：**唯一的"判据调用壳"** —— 外壳与判据的**唯一交界** ──────────────
    # 判据本体一律在 `ops/rpc_check.py`（**外壳不重写判据** —— 否则同一事实两处表达，本仓头号形态）。
    # ⚠ **有副作用**（起子进程 + 临时文件）⇒ **不进离线夹具**（判据本体由 py 侧用例覆盖；
    #   夹具只做**接线形态**断言）。
    # 退出码**三态不可混**：`0` = ok · `1` = reject · `2` = **无法判**（fail-closed，**不冒充** ok/reject）。
    # ⚠ 用**临时文件**而非 stdin 管道：`ConvertTo-Json` 的产出含中文 ⇒ PS 5.1 管道会用 ANSI 编码
    #   写进子进程 stdin（IMP §2.3 同款坑）⇒ 显式 `WriteAllText` + UTF-8 无 BOM。
    param([string[]]$Argv, $Json = $null)
    $tmp = ''; $out = ''; $code = 2
    Push-Location $Script:REPO_ROOT
    try {
        $a = @($Argv)
        if ($null -ne $Json) {
            $tmp = Join-Path $env:TEMP ("d7-" + [Guid]::NewGuid().ToString('N') + ".json")
            [IO.File]::WriteAllText($tmp, ($Json | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
            # ★★ **JSON 入参的形态【按判据入口分开】** —— 这是本壳唯一的"接口适配"，不许外泄到调用点。
            #   ★★ C 段首次真跑实测（2026-10-01）**两次**踩到它，方向相反、都致命：
            #     · 旧实现把临时路径**裸追加** ⇒ `--d7-block` 的 ctx 是**标志取值**（`--d7-ctx <f>`）
            #       ⇒ `argparse` 报 `unrecognized arguments` ⇒ 退 **2** 且**无 `D7_` 行**
            #       ⇒ 末行 `.Trim()` 在空管道上抛 ⇒ `$ErrorActionPreference='Stop'` **崩断整个 `task`**；
            #     · "一律补 `--d7-ctx`" 也不行 ⇒ `--d7-envelope KIND PATH` 的 PATH 是**位置参数**
            #       ⇒ 信封校验**全部**变 `D7_*_UNDECIDABLE`（实测第二轮）。
            #   ⇒ 结论：**形态由入口决定，写死在这张表里**；不认识入口 ⇒ **当场 throw**（fail-closed，
            #     由下方 catch 归 2），**绝不**猜一个形态把错的东西喂给判据（那才是真的假绿）。
            $mode = if (@($Argv).Count -gt 0) { [string]$Argv[0] } else { '' }
            $a += switch ($mode) {
                '--d7-envelope' { , $tmp }                          # 位置参数：`--d7-envelope KIND PATH`
                '--d7-block'    { '--d7-ctx'; $tmp }                # 标志取值：`--d7-block RULE --d7-ctx JSON`
                default {
                    throw ("D7_CLI_UNKNOWN_MODE: 入口 '$mode' 不吃 JSON 入参（形态未登记 ⇒ 不猜）")
                }
            }
        }
        $out = (& py ops/rpc_check.py @a 2>&1 | Out-String)
        $code = if ($null -eq $LASTEXITCODE) { 2 } else { [int]$LASTEXITCODE }
    }
    # ⚠ 本壳**自己**的失败（入口形态未登记 / 起进程失败）必须**自带可读行** —— 否则 `line` 为空，
    #   调用点只能打印一个裸 exit code，**"判不了"就变成不可诊断**（判不了 ≠ 不可查）。
    catch { $out = "$out`nD7_UNDECIDABLE_LOCAL(壳): $($_.Exception.Message)"; $code = 2 }
    finally {
        Pop-Location
        if ($tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue | Out-Null }
    }
    # ⚠⚠ **空管道会让 `.Trim()` 抛，且 `$ErrorActionPreference='Stop'` 下是【终止性】** ——
    #   PS 解析把 `.Trim()` 落在**内部管道**上（不是 `[string]` 转换的结果上）⇒ 管道为空时
    #   对 `$null` 调方法 ⇒ **整个外壳崩断**（不是"报一行错"）。
    #   ★ C 段首次真跑实测（2026-10-01）：这一行把"判据没吐 `D7_` 行"放大成"派发崩断"。
    #   ⇒ 先转字符串（`$null` ⇒ `''`），**再** `.Trim()`；命中行先滤掉空串（防 `''` 被当命中）。
    $hit = @($out -split "`r?`n" | Where-Object { $_ -match '^D7_' } | Select-Object -Last 1)
    $line = ([string]$hit).Trim()
    return @{ code = $code; ok = ($code -eq 0); line = $line }
}

function Write-D7Report {
    # **共享汇报壳**：把"产信封 → 调判据 → 如实报出（含 gaps）"这一段收敛到**一处**
    #   （P0/P3 各有两处调用点 ⇒ 不复制四份）。
    # ★ **灰度口径（写死）**：**只报不阻断** —— 理由与收紧条件见契约 §1.6。
    # ⚠ **有副作用**（起子进程）⇒ 不进离线夹具；只 `Write-Host`（**不**往管道吐对象 ⇒ 不破坏
    #   `Invoke-Task` 的**归零纪律**）。
    # ★ 2026-10-01（测收益的前置）：`-GuardSink` = **可选**的报数收集器（`IDictionary`）。
    #   ★ 为什么用"收集器"而不是"返回值"：本函数在 P0/P3 **裸调用**（语句位置）⇒ 一旦它有返回值，
    #     那个对象会**混进 `Invoke-Task` 的输出流** ⇒ 撞本仓的**归零纪律**（L2340 那条实测事故）。
    #   ⇒ 靠 PS 的**引用语义**（`[ordered]@{}` 与 `[hashtable]` 都是引用类型）在**调用方**看到写入。
    #   ⚠ 类型写 `IDictionary` 而**不是** `[hashtable]`：`[ordered]@{}` 是 `OrderedDictionary`，
    #     **不继承** `Hashtable` ⇒ 写 `[hashtable]` 会**绑定失败**（PS 5.1 实测过的坑）。
    #   ⚠ 缺省 `$null` ⇒ **对 P0/P3 的既有调用零影响**（`if ($GuardSink)` 直接跳过）。
    param([string]$Kind, $Obj, [string[]]$Gaps, [string]$Tag, [string]$Card = '',
          [System.Collections.IDictionary]$GuardSink = $null)
    $r = Test-D7Envelope -Kind $Kind -Obj $Obj -Card $Card
    # ★ 报数落点（只记"这台判据这一趟给的三态码"，**不记理由文本** —— 理由在 stdout 已有，
    #   而聚合只需要可计数的三态 ⇒ 不复制一份文本 = 不造第二份真值）。
    if ($GuardSink) { $GuardSink["$Tag.envelope"] = [int]$r['code'] }
    if ($r['code'] -eq 0) {
        Write-Host ("D7_" + $Tag + "_OK: " + $Kind + " 信封字段级合法")
    }
    elseif ($r['code'] -eq 1) {
        # ★★ 2026-10-13 裁 A-甲：**打印须与"是否已转硬拒"同源**（否则对已转的信封仍印"灰度期：不阻断" = 文本在说谎）。
        $hard = Resolve-D7HardReject -Tag $Tag
        Write-Host ("D7_" + $Tag + "_REJECT: " + $r['line'] + $(if ($hard) {
            " ⇒ **转硬拒**（裁 A-甲 2026-10-13）：调用方将**拒派发 / 拒收**"
        } else { " ⇒ **灰度期：不阻断**（判据已接线；★ 是否转由 `Resolve-D7HardReject` 定 —— 若该信封 `open` **已清空而此处仍未阻断**，= 其**动作面待定**，见契约 §1.6）" }))
    }
    else {
        Write-Host ("D7_" + $Tag + "_UNDECIDABLE: 判据**跑不起来**（exit=" + $r['code'] +
                    "）⇒ 灰度期不阻断，但**必须有人看**（判不了 ≠ 通过）")
    }
    if (@($Gaps).Count -gt 0) {
        Write-Host ("D7_" + $Tag + "_GAPS: 本仓当前**不提供真值**的字段 = [" + (@($Gaps) -join ', ') +
                    "]（判据只判键在不在 ⇒ 通过 ≠ 有值）")
        # ── ★★ 2026-10-01：**分类行**（`O-136` "灰度转硬拒"的前置）──────────────────────────
        # 为什么加：契约 §1.6 的收紧条件写的是「`gaps` **清空** ⇒ 转硬拒」，但三个信封里各有**一项**
        #   是 §1.5 的**射程边界**（明令不判不补）⇒ **永不消失** ⇒ 「清空」按构造不可达。
        #   ⇒ 把两类**分开报**，读的人（和人裁）才分得清"**缺真值**"与"**边界 ⇒ 永远不补**"。
        # ⚠ **只多打一行，行为零变化**：判据不动、`gaps` 本体不动（★ **门槛已裁③甲**（2026-10-07）＝
        #   改为"只看 `open`"，但**灰度期不变**、仍只报不阻断 ⇒ 本行行为**不随裁变**）。
        $gc = Split-D7Gaps -Gaps $Gaps
        Write-Host ("D7_" + $Tag + "_GAPS_CLASS: open（本仓可控，可清）= [" + (@($gc.open) -join ', ') +
                    "] · boundary（§1.5 射程边界 ⇒ **永久不补**，不计入「转硬拒」门槛）= [" +
                    (@($gc.boundary) -join ', ') + "]" +
                    $(if (@($gc.unknown).Count -gt 0) {
                        " · ⚠unknown（未登记 ⇒ **不静默当 open**）= [" + (@($gc.unknown) -join ', ') + "]" } else { "" }))
    }
    # ── ★★ B3（2026-10-01）：`I-6` fail-closed —— **决策点就在上面那三态**（判据 = `$r['code']`）──
    # 契约 §1.6「不堆在 P5 一处」：`I-6` 归**各判据的决策点** ⇒ 这里（唯一的汇报壳）是它的正确调用点。
    # ★ **三态不可混**：只有 `code -eq 0` 才是**显式 `pass`**；`1`（reject）/ `2`（不可判）**都**不是
    #   pass ⇒ 交给判据判（判据见非 `pass` 即拒）—— **绝不在这里把"判不了"静默读成通过**。
    # ★ ADR-0017 §7.5 P-1（2026-12-13）：**三态** —— 此前 `1`(拒) 与 `2`(不可判) 被压成同一个
    #   `not-pass` ⇒ I6 的拒因**不可分类**（环境故障与真违规混在一起 ⇒ 毕业判据①「零误报」无法达成）。
    #   ★ **行为零变化**：I6 对 `reject` / `undecidable` **都判拒**（fail-closed 语义不变）；
    #     变的只是 I6 的**原因文本**与 `decision=` 读数 ⇒ 可 grep 分类
    #     （`decision=reject` = 真违规 · `decision=undecidable` = 环境类，可登记解释）。
    $dec = if ($r['code'] -eq 0) { 'pass' } elseif ($r['code'] -eq 1) { 'reject' } else { 'undecidable' }
    $i6 = Invoke-D7Cli -Argv @('--d7-block', 'I6') -Json @{ decision = $dec }
    if ($GuardSink) { $GuardSink["$Tag.i6"] = [int]$i6['code'] }
    if ($i6['code'] -ne 0) {
        # ★ ADR-0017：转硬拒由 `Resolve-D7RuleEnforce` 键 `I6` 定（默认 `$false` ⇒ 逐字节等价）
        #   本函数（汇报壳）**无返回值通道** ⇒ 硬拒语义 = `throw`（让调用方中止；不外抛"假拒"）
        if (Resolve-D7RuleEnforce -Rule 'I6') {
            $msg = "D7_" + $Tag + "_I6_HARD_REJECT: " + $i6['line'] + "（decision=" + $dec + "）"
            Write-Host ($msg + " ⇒ **转硬拒**（ADR-0017）")
            throw $msg
        }
        Write-Host ("D7_" + $Tag + "_I6_REJECT: " + $i6['line'] + "（decision=" + $dec +
                    "）⇒ **灰度期：不阻断**")
    }
}

function New-RunReport {
    # ── ★★ B 段（2026-10-01）：**P3 回收** —— `.agent-run.json` → `RunReport` 信封（契约 §1.1）──
    # ★ 纯函数（只吃已解析的 `$Run` + runDir）⇒ 可离线单测。
    # ★★ **本函数【刻意不含】`verdict`** —— 契约 §1.1 的 ★：「`RunReport` 刻意不含 verdict 字段
    #   ⇒ **产出方不得自评**」：这份信封由**产出方**（工作站）写，而完成信号权在主控站（红线 1）。
    # ⚠ 如实（不冒充当已具备）：下列字段本仓**当前无对应读数** ⇒ 填空并进 `gaps`：
    #   · `decisions[]`（摘要只说"八字段"，本仓无此产出 —— 空表 + 仍进 gaps，见下方"填空形态"段）。
    # ★★ 2026-10-13（P0 尾款 · D4/D3）：`attempt` / `evidence[]` **已接线**（本地映射写进契约 §1.6）：
    #   · `attempt` ← 站上 `.meta` 的 `RESUME_ATTEMPTS`（**续跑次数**）**+1** = 该 run 的**执行尝试数**
    #     （★ 首跑成功 ⇒ `RESUME_ATTEMPTS=0` ⇒ 尝试数 = **1**；⚠ 本仓的 `CONT_ATTEMPT` 计的是**续跑**不是尝试
    #      —— 首确认真跑曾按"直接用 0"误报，见 2026-10-13 记）；**缺读数 ⇒ `$null` ⇒ 仍报**；
    #   · `evidence[]` ← 首批只放**已有真值**的一件：`{anchor:'agent-output.txt', digest: content_digest}`
    #     （泛化留白——更多件/更多锚类型 = 新批；**不发明结构**）。
    # ★★ **"填空"的形态 = 空列表，不是 `null`** —— C 段首次真跑实测（2026-10-01）：`decisions=$null`
    #   被判据**当场拒**（`RunReport.decisions 必须是列表`，值类型在射程内）⇒ P3 信封**每次真跑都红**。
    #   ⇒ 与 `New-Verdict` 的既有先例**同一处置**：**空数组 + 仍进 `gaps`**（"类型合规"与"不是真值"
    #     两件事**分开表达**）—— 空表**不发明结构**（没编那八字段），`gaps` 照报"这不是真值"。
    # ⚠ **映射是本地选择**（摘要没给"哪个字段对哪个"）⇒ 已写进契约 §1.6，免得下次另发明一套：
    #   `run_id` ← `task_id`（本仓 run 的既有标识）· `artifact.digest` ← `content_digest` ·
    #   `artifact.size` ← `output_bytes` · `inputs_digest` ← `card.sha256`（卡 = 最大的注入物）。
    param($Run, [string]$RunDir = '', [int]$Attempt = 0)
    $rr = [ordered]@{
        run_id        = [string]$Run['task_id']
        attempt       = $(if ($Attempt -ge 1) { $Attempt } else { $null })
        artifact      = [ordered]@{ digest = [string]$Run['content_digest']; size = [int]$Run['output_bytes'] }
        inputs_digest = [string]$Run['card']['sha256']
        exit_code     = [int]$Run['exit_code']
        decisions     = @()
        evidence      = @()
        usage         = $Run['usage']
    }
    # ★★ D3（P0 尾款）：`evidence[]` —— 只放**已有真值**的件（post-assign 避开 [ordered] 单元素摊平坑）
    if ([string]$Run['content_digest']) {
        $rr['evidence'] = @(@{ anchor = 'agent-output.txt'; digest = [string]$Run['content_digest'] })
    }
    $gaps = @()
    if ($null -eq $rr['attempt'])       { $gaps += 'attempt' }
    if (@($rr['decisions']).Count -eq 0) { $gaps += 'decisions' }
    if (@($rr['evidence']).Count -eq 0)  { $gaps += 'evidence' }
    if (-not $rr['artifact']['digest']) { $gaps += 'artifact.digest' }
    return @{ report = $rr; gaps = $gaps; run_dir = $RunDir }
}

function Resolve-D7PhaseChain {
    # **纯函数**：本仓的**相序列 + 终态**（P4a → P4b 可选 → P5）。
    # ⚠ **本地映射（摘要没给 ⇒ 写进契约 §1.6）**：
    #   · 起点 = `collected`（P1/P2 在站上状态件里，本仓**尚未**把这套状态名落到站 ⇒ **未接**）·
    #   · 终态 = `accepted` **iff L1 verdict = green**（机械门通过 = 本仓"完成信号"的来源）；
    #     L2 是 **advisory** ⇒ **不翻转**终态。
    param([string]$L1Verdict, [bool]$L2Ran)
    $s = @('collected', 'mech_verified')
    if ($L2Ran) { $s += 'sem_verified' }
    $terminal = if ($L1Verdict -eq 'green') { 'accepted' } else { 'rejected' }
    return @{ states = @($s + $terminal); terminal = $terminal }
}

function New-Verdict {
    # ── ★★ B 段（2026-10-01）：**P5 裁决登记** —— L1/L2 事实 → `Verdict` 信封（契约 §1.1）──────
    # ★ 纯函数（只吃已解析的 L1/L2 事实 + exit code）⇒ 可离线单测。
    # ★★ `verdict` = **exit code（整数）** —— 契约 §1.1 的裁定；★ 与**判官四值**（`accept`/`revise`/
    #   `reject`/`uncertain`）**同名不同物**：四值属**结论契约**、落在 `review.json.contract.verdict`
    #   （**嵌套**；`review.json` **顶层没有** `verdict` 键）。判据靠**值类型**切分（非整数即拒）。
    # ★ `l1_results` / `l2_marks` = **原文照收**（不新造结构）：分别取 `review.json` 已有的 `l1` 段
    #   与结论契约段 —— §1.5 已登记"内部结构**不判、不补**"。
    # ⚠⚠ **2026-10-07 裁①【乙】就地更正**：旧注「本仓固定 1…（不是真值）」**已不准确** —— 上游摘要只写
    #   `recorded_at + seq`、未给语义，而本仓的 P5 登记面 `review.json.d7_verdict` 已登记 `not_a_ledger`
    #   （一次一份·不追加·重评覆盖）⇒ 它是「**最新裁决（快照）**」**不是「裁决流水」** ⇒ `seq` **快照语义下恒 `1`**。
    #   ★ **仍进 `gaps`**：该语义是**本仓本地裁定**、非上游给定 ⇒ 不谎称有上游真值（**行为零变化**）。
    param([int]$ExitCode, [string]$Phase = 'P5', $L1Section = $null, $L2Marks = $null)
    $v = [ordered]@{
        verdict     = [int]$ExitCode
        phase       = [string]$Phase
        recorded_at = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        seq         = 1
    }
    # ⚠ 用**下标赋值**（而非在 `[ordered]@{}` 里写 `$(if …)`）：`$()` **会把单元素数组摊平**，
    #   而 `l1_results` 必须是**数组**（消费方按 `[0]` 取；摊平成哈希表会让 `.Count` 变成键数）。
    $v['l1_results'] = $(if ($null -ne $L1Section) { @($L1Section) } else { @() })
    if ($v['l1_results'] -isnot [array]) { $v['l1_results'] = @($v['l1_results']) }
    if ($null -ne $L2Marks) { $v['l2_marks'] = @($L2Marks) }
    $gaps = @('seq')          # ★ seq 语义未定 ⇒ 它不是真值，如实标出
    if ($v['l1_results'].Count -eq 0) { $gaps += 'l1_results' }
    return @{ verdict = $v; gaps = $gaps }
}

# ── ★★ 2026-10-01（`O-136` 的"灰度转硬拒"前置）：**`gaps` 两分 —— 唯一真值表** ──────────────
# 为什么要有它（读码 + 契约核对）：契约 §1.6 写死的收紧条件是「对应信封的 `gaps` **清空** ⇒ 把
#   `D7_*_REJECT` 分支改成 `return 3`」；但三个信封的 `gaps` 里各有**一项**属于契约 §1.5 明令
#   「**射程边界 ⇒ 不判、不补**」的键（补它们 = **由本仓发明真值**）⇒ ★★ **那一项永远不会消失**
#   ⇒ 「清空」**按构造不可达** ⇒ 该条件**实际上等于一张"永久灰度"的许可证**。
#   规则本身是为了**防假红**（存量卡都不带这些真值 ⇒ 硬拒 = 谁都派不了，`O-70` 同族），**坏在门槛选错**。
# ★ 本表把 `gaps` 的每一项**定级**（**只此一处**，不许在别处再判一次 —— 本仓头号失败形态）：
#   · `boundary` = **射程边界**（§1.5 明令不判不补）⇒ **永久项**，**不计入**"转硬拒"门槛；
#   · `open`     = **本仓可控**（缺真值 / 缺接线 / 占位）⇒ **可清**，**应当**计入门槛。
# ★★ **2026-10-07 裁③【甲】**：门槛已改为"**只看 `open`**"（写进契约 §1.6 本节开头那条，
#   原文「`gaps` **清空**」按构造不可达 ⇒ 已就地更正）—— ⚠ 但**行为零变化**（判据与 `gaps` 本体都不动，
#   只**多打印一行**分类；「转硬拒」须**另一次用户裁**才落）。
$Script:D7_GAP_CLASS = [ordered]@{
    # TaskContract
    'constraints'     = 'boundary'   # ★ §1.5：禁止项清单 = 射程边界（不判不补）
    'evidence_budget' = 'open'       # 事前预算：需卡声明（改卡契约）
    'golden.checksum' = 'open'       # ★ 可清但有代价：`$g`/`$goldenActive` 在 P0 之后才算（见契约 §1.6）
    # RunReport
    'decisions'       = 'boundary'   # ★ §1.5：八字段内部结构 = 射程边界（不判不补）
    'attempt'         = 'open'       # ★ 2026-10-23（与 state/glob 同族）：两路**均已接线** —— 主路 ← `.meta`
                                     #   的 `RESUME_ATTEMPTS`+1；备路 ← `CONT_ATTEMPT`+1 ⇒ **新 run 不再**
                                     #   **产生该 gap**；存量 / `.meta` 缺读数仍按 `open` 计（不伪造真值）。
    'evidence'        = 'open'       # 锚点在审计报告侧 ⇒ 要接线到 run 产出侧
    'artifact.digest' = 'open'
    # Verdict
    'seq'             = 'boundary'   # ★★ 2026-10-13 裁【甲】（A/B 二裁之 B，配套 A-甲）：由 'open' 改判 'boundary' ——
                                     #   理由：裁①乙已定"仍进 gaps"（不谎称上游真值）⇒ 无上游真值可补、且"不补"是刻意的
                                     #   ⇒ 属"设计上不补"，与 boundary 定义逐字同性质（此前归 open = **标签与事实冲突**，
                                     #   曾使 VD 的"转硬拒"门槛**按构造不可达**）。行为零变化（gaps/报数不变，仅分类串变）。
                                     #   裁前对照（二方案 × 多维 + 反证条件）见 docs/2026-10-12_D7未闭环P0_O-136闭合链_设计与实施方案.md §7.2。
    'l1_results'      = 'open'
}

function Split-D7Gaps {
    # **纯函数**：把 `gaps` 按 `$Script:D7_GAP_CLASS` 两分 ⇒ `@{ open = @(); boundary = @(); unknown = @() }`。
    # ⚠ **未登记的 gap 名 ⇒ 归 `unknown`**（fail-closed：**不静默当成 `open`** —— 那会让"可清"被高估）。
    param([string[]]$Gaps)
    $open = @(); $bd = @(); $unk = @()
    foreach ($g in @($Gaps)) {
        $k =([string]$g).Trim()
        if (-not $k) { continue }
        $cls = $Script:D7_GAP_CLASS[$k]
        if ($cls -eq 'boundary')     { $bd  += $k }
        elseif ($cls -eq 'open')     { $open += $k }
        else                         { $unk += $k }
    }
    return @{ open = @($open); boundary = @($bd); unknown = @($unk) }
}

function Resolve-D7HardReject {
    # ── ★★ 2026-10-13（裁 A-甲 · 用户「按照建议执行」）：**"转硬拒"的按信封开关 —— 唯一开关点** ──
    # 依据 = 契约 §1.6「各相从'灰度'转'硬拒'的条件 = 对应信封 `gaps` 的 **`open` 桶清空**」
    #   + 方案 §7.1（甲：按信封分批，`open` 清空即转；本裁即总授权，不再逐次裁）。
    # 现状（写死在此，免得下次各判一次）：
    #   · `VERDICT`   = **$true**（已转，2026-10-13 上午）—— `seq` 归类改判 `boundary`（B 裁）后其 `open` 桶
    #       在常规 review 下为空（`l1_results` 恒在场）；判据拒 ⇒ **拒收**（调用方 `return 3`，不写 review.json）。
    #   · `CONTRACT`  = **$true**（已转，2026-10-13 晚 · P0 尾款）—— 四清空后 `open=[]`（确认真跑见 §1.6/O-136）；
    #       判据拒 ⇒ **拒派发**（调用方 `return 3`，P0 块内、派发动作之前）。
    #   · `RUNREPORT` = **$true**（已转，2026-10-13 晚 · P0 尾款「另起一件」）—— 清空达成后按契约
    #       §1.6 写死的动作面 `return 3`；落点 = **主/备两路**各自的 `.agent-run.json` **写盘之前**
    #       （⇒ "拒收" = 该 run 记录**不落盘**，与 VD 同形）；★ 正向实弹见 §1.6/O-136。
    # ⚠ **本函数 = 唯一开关点**：调用方只问它，**不许**各自判码表/各自持一份名单（防"同一事实两处表达"）。
    # ⚠ 纯函数（只吃 Tag）⇒ 可离线单测（夹具 `b3㊾`）。
    param([string]$Tag)
    $hard = @{ 'CONTRACT' = $true; 'RUNREPORT' = $true; 'VERDICT' = $true }
    return [bool]$hard[$Tag]
}

function Resolve-D7RuleEnforce {
    # ── ★★ ADR-0017 v3.1（O-185「灰度开关无可触发终点」）：**规则级"转硬拒"开关 —— 唯一开关点** ──
    # 与上面的 `Resolve-D7HardReject`（信封级）**同族同形态**：纯函数、唯一开关点、字典写死。
    # 为什么需要：8 条拦截（RL1/RL2/RL3/I1/I3/I6/PRM/PRW）**早已接线、已进 `-GuardSink` 读数**，
    #   但"判据拒之后有没有后果"此前是**硬编码文案**（`Write-Host("… ⇒ 灰度期：不阻断")`）
    #   ⇒ 没有任何代码路径能把"打印"变成"阻断"（= O-185 的实质；见 L1616 注释「动作面待定」）。
    # 架构定位（ADR §4.1 A13）：本函数 = **PDP**（集中决策）；6 处灰度点 = **PEP**（分散执行）。
    #   PEP 只问、不各自判 ⇒ 与契约 §1.6「不堆在 P5 一处」同向（执行分散 + 决策集中）。
    # ⚠ **初始全 `$false` ⇒ 与 2026-12-13 之前逐字节等价**（A14：默认 off = 合并零影响）。
    # ★★ **G-3 退场条件（ADR §6-6，强制）**：8 键**全部**为 `$true` ⇒ **删除本函数**，6 处改为
    #   **无条件**阻断。**禁止长期保留**（A17：persistent toggle = 技术债）。
    #   G-1 owner / G-2 runbook：见 `O-185` 处置行 + ADR §6.3（每键"何时可翻 true"= 两条毕业判据）。
    # ⚠ 纯函数（只吃 Rule）⇒ 可离线单测；未知 Rule **throw**（fail-closed：6 处调用均为字面量，
    #   throw 在正常路径**永不触发**；一旦触发即拼写错误，早暴露好过静默当 `$false`）。
    param([Parameter(Mandatory = $true)][string]$Rule)
    $enforce = @{
        'RL1' = $false; 'RL2' = $false; 'RL3' = $false; 'I1' = $false
        'I3'  = $false; 'I6'  = $false; 'PRM' = $false; 'PRW' = $false
    }
    if (-not $enforce.ContainsKey($Rule)) {
        throw "BAD_D7_RULE: '$Rule' 不在 8 条拦截规则内（RL1/RL2/RL3/I1/I3/I6/PRM/PRW）"
    }
    return [bool]$enforce[$Rule]
}

function Write-D7GuardSink {
    # ── ★★ ADR-0017 §7.5 **P-2**（2026-12-13）：`$GuardSink` 读数**落盘** ──
    # 为什么：8 条规则的读数此前**只活 stdout**（`D7_*_REJECT` 行）⇒ 判据①「零误报」**无稳定数据源**
    #   （已核：全仓 `*.json` 中 `"i6"` 键 **0 命中**）。落盘后毕业评估可**逐 run 回看**、可分类统计
    #   （配合 P-1 的三态：`reject` = 真违规 / `undecidable` = 环境类）。
    # ★ **零行为变化**：只**多写一个文件** —— 不读、不改任何判据、不阻断；写失败仅告警，**不改退出码**。
    # ★ 与 `.agent-run.json` **分离**：后者是"运行事实"，本文件是"**拦截读数**"；合在一起会让读数
    #   随 run 结构演进被牵连（`O-186` 的教训：报数面不要与事实面耦合）。
    param([string]$Dir, [System.Collections.IDictionary]$Sink)
    if (-not $Dir -or -not (Test-Path $Dir)) { return }
    if (-not $Sink -or $Sink.Count -eq 0) { return }
    try {
        $obj = [ordered]@{
            schema     = 'd7-guards/v1'
            written_at = (Get-Date).ToString('o')
            guards     = $Sink
        }
        ($obj | ConvertTo-Json -Depth 4) | Set-Content (Join-Path $Dir 'd7-guards.json') -Encoding utf8
    } catch {
        Write-Host "D7_GUARDS_WARN: 落盘失败（不影响判据）: $($_.Exception.Message)"
    }
}

function Test-CardSafetyDeclared([string]$card, $cardId, [string]$sensitive) {
    # ADR-0007 前置(2026-09-18): **无 front-matter 卡的处置** —— 实测这类卡在 D6 路径下会**静默退化**:
    #   `readonly` 永远 false、`sensitivity` 默认 `public`、且无 accept-golden / 无 manifest。
    #   对 local-only 项目(Paper/Cpp_Hub/Auto_Prover 实测均以 local-only 为主)**这就是安全回退**。
    #   实测依据: Cpp_Hub 真正走 D6 的 4 次派发**全部** `sensitivity=local-only` 且带
    #   `accept_golden.cmd`, 即用的是**有 front-matter 的卡**; `F:\Cpp_Hub\dispatch\TASK_*.md` 那批
    #   无 front-matter 的手工任务书走的是 bespoke `dispatch/*.ps1`, 不是本路径。
    #   ⇒ 处置: **要求显式声明安全属性**(`-Sensitive`) 才放行; 否则拒绝(与 §4 统一卡契约一致)。
    if ($cardId -and $cardId.front_matter) { return $true }
    if ($sensitive) {
        Write-Host ("CARD_WARN: 卡无 front-matter ⇒ readonly=false / 无 accept-golden / 无 manifest" +
                    "(已按显式 -Sensitivity=$sensitive 放行)")
        return $true
    }
    Write-Host ("REJECT no-front-matter-card (exit 2) - 卡 $card 无 front-matter ⇒ 会静默退化为 " +
                "sensitivity=public + readonly=false(对 local-only 项目是安全回退)。" +
                "请补 front-matter, 或显式传 -Sensitivity <local-only|public>。")
    return $false
}

function Get-Sha256Lines([string[]]$lines) {
    # ADR-0007 缺口 5: 附件摘要 —— 对已(按相对路径)排序的 `relpath:sha256` 行做整体哈希。
    #   目录附件用**树摘要**; 单文件附件只有一行 ⇒ 摘要即该文件哈希的再哈希(仍可判断"是否被换")。
    #   **单一实现点在本文件**(console)。复验侧刻意**不重算** —— 重算会引入第二实现点, 而原始件
    #   (`attach-manifest.txt`)本身未被链钉住 ⇒ 重算也判不出篡改, 故不做(见 Invoke-Task 内注释)。
    $blob = ''
    if ($lines -and @($lines).Count -gt 0) { $blob = (@($lines) -join "`n") + "`n" }
    return (Get-Sha256Text $blob)
}

function Get-FrameworkSubjects($accept, [bool]$goldenActive) {
    # ADR-0007 路B (2026-09-18): **框架固定件基线** —— 每次派发都由本文件归档、与卡无关的件。
    # 为什么需要它(实测): 84 个 run 里只有 13 个带 evidence_manifest, 且**全部来自夹具卡**
    #   ⇒ 71 个(84%)真实工作 run 是 recipe v1 = **零声明** ⇒ 可重放性判据对真实语料整段不可判。
    #   而"每张卡都声明全部证据件"确实能修, 但会让 12 件框架件在每张卡里重复 —— 实测夹具卡
    #   `smoke-dispatch.md` 13 条声明里有 12 条是框架件, 只有 `station-tmp-log` 是卡特有。
    # ⇒ 把框架件提到**产出方**声明一次; 卡只声明**卡特有件**(站上临时采集物等)。
    # 单一真值(要紧, 别误读): 清单在**产出方**(此处), 复验侧 `cluster.py agent_audit` 的 undeclared
    #   判据仍**动态枚举 runDir**、只与 run.json 记录的声明比对 ⇒ **审计侧不新增硬编码清单** ——
    #   cluster.py 那条"不维护第二份框架件清单"的纪律**不破**: 清单全局只此一份, 且由产出方持有。
    # 反例警戒(实测, 否则基线自己变成噪声源): 基线只能列**该次派发必产出**的件 ——
    #   `accept-output/accept-golden-output` 在无 accept/golden 的 run 上实测**不存在**
    #   (run `202609181751581972` = 无 front-matter 卡, 该两件 0/1 存在) ⇒ 若无条件列入,
    #   每个这类 run 都会假报 `missing-artifact`, 把缺口判据变成天天红的东西。
    #   例外的**合法出路**是 `ephemeral = $true`(第三态): 它不是"必有", 而是"**可合法缺席**" ——
    #   缺席时不报 `missing-artifact`、单列 `artifact-ephemeral-by-design`(cluster.py agent_audit)。
    #
    # W1b/W4 收口 (2026-09-22): 新增 `review` 件。为什么它**必须**进基线(门禁实测缺口):
    #   `review` 子命令事后往 runDir 写 `review.json`(O-16 的"并行键"), 而门禁的 undeclared 判据
    #   **动态枚举 runDir** ⇒ 只要 review 过一次, 该件就成了"已归档但未被任何 subject 覆盖"的
    #   **可重放缺口**(实测 run `202609221131192690`: `已归档但未被任何 subject 覆盖: review.json`)。
    #   为什么它**必须**带 `ephemeral` 而不能像其余件那样裸列: 它由 `review` **事后**写入、**非派发必有**
    #   ⇒ 裸列会让每个没 review 过的 run 都假报 `missing-artifact`(正是上面那条警戒的同族错误)。
    #   缺席的语义差别(要紧, 别混): `missing-artifact` = **该有却没有**(缺陷) /
    #   `artifact-ephemeral-by-design` = **设计上可无**(注释) —— 两者在 audit 里严格分列。
    $list = @(
        @{ name = 'agent-output';    path = 'agent-output.txt' }
        @{ name = 'judgment-record'; path = 'judgment-record.txt' }
        @{ name = 'prompt';          path = 'prompt.txt' }
        @{ name = 'progress-trace';  path = 'progress-trace.txt' }
        @{ name = 'session-meta';    path = 'session-meta.txt' }
        @{ name = 'attach-manifest'; path = 'attach-manifest.txt' }
        @{ name = 'workspace-diff';  path = 'workspace-diff.txt' }
        # A2 (2026-09-29): 执行侧过程留痕 —— 主路**无条件**产出（外壳在启动器写 `[env]`、run 尾追加
        #   cmd/fs/tool/artifact）⇒ 裸列（不是 ephemeral）。claude 备路不产该件 ⇒ **只进主路基线**。
        @{ name = 'executor-trace';  path = 'executor-trace.txt' }
        @{ name = 'card';            path = 'card.md' }
        @{ name = 'review';          path = 'review.json'; ephemeral = $true }
        # ★ O-136 ① (2026-10-12): D7 站上**相流水** —— **ephemeral**（同 `review` 的第三态"可合法缺席"）：
        #   早失败路径（锁未取到 / body 前中断）可能不产出该件 ⇒ 裸列会让这些 run 假报 `missing-artifact`
        #   （同 `accept-cmds`/`golden-cmd` 的教训）；正常路径**无条件产出**（三写点均 best-effort）。
        #   ⚠ 它**不是判据**、**不入链**（见 `EV_FILES` 表注释）；此处只做"归档件 ↔ subjects"的对账声明。
        @{ name = 'd7-phases';       path = 'd7-phases.txt'; ephemeral = $true }
        # ★ 2027-01-02（覆盖缺口修复）：`d7-guards` —— `Write-D7GuardSink`（ADR-0017 P-2）的拦截读数落盘，
        #   **ephemeral**（同 `review`/`d7-phases` 第三态：3 处落盘点均 best-effort，失败/早退可缺席）。
        #   不加则每个产出该件的 run 都被 audit 报「已归档但未被任何 subject 覆盖」（实测 25 条新增缺口）。
        @{ name = 'd7-guards';       path = 'd7-guards.json'; ephemeral = $true }
    )
    $hasAccept = $false
    foreach ($a in @($accept)) { if ("$a".Trim()) { $hasAccept = $true } }
    # O-56 (2026-09-25): `accept-cmds` 原为**裸列** ⇒ 与 `accept-output` 同一条件列。
    #   为什么: 站上只在 `[ -n "$ACCEPT_B64" ]` 时才写 `out/.accept-cmds.txt`（无 accept 的卡**永不产出**），
    #   而裸列的后果 = 每个这类 run 假报一条 `missing-artifact` 可重放 gap（且要人工 `--accept` 才回绿）。
    #   ⚠ 这正是 O-29 当年为 `golden-cmd.txt` 犯过的**同一个错**（见本节尾部注释）—— 本条是**该原则漏用的第二个件**。
    if ($hasAccept) {
        $list += @{ name = 'accept-output'; path = 'accept-output.txt' }
        $list += @{ name = 'accept-cmds';   path = 'accept-cmds.txt' }
    }
    # 2026-09-23 (O-29): `golden-cmd.txt` 只在 `$goldenActive` 时才由远端写入(见 IM 里的 $goldenBlock,
    #   它把命令落盘到 `out/.golden-cmd.txt`) ⇒ **必须与 accept-* 一样条件列**。
    #   旧实现把它**裸列**在本节顶部 ⇒ 无 golden 的卡该件必缺 ⇒ **每个 run 都记一条 missing-artifact 可重放 gap**
    #   (实测吃狗粮 3 个 run 连续命中, 且每次都要人工 `audit --accept` 才能让门禁回绿)。
    #   ⚠ 原则本就在本节注释里写着"accept/golden 件按激活与否条件列" —— 本条是**该原则漏应用的一个件**。
    if ($goldenActive) {
        $list += @{ name = 'golden-cmd'; path = 'golden-cmd.txt' }
        $list += @{ name = 'accept-golden-output'; path = 'accept-golden-output.txt' }
    }
    return $list
}

function Get-ClaudeFrameworkSubjects($accept, [bool]$goldenActive) {
    # O-15/AUDIT (2026-09-21): **claude 备路按路的框架基线**。该路归档件集**与主路不同**:
    #   有 `stderr.txt`(本地 Start-Process 捕获), 而无主路的 `judgment-record`(本地无站上 .meta 回收)、
    #   无 `accept-cmds`/`prompt…`之外的 `progress-trace`/`session-meta`/`attach-manifest`/`workspace-diff`
    #   (那些是远端合成批产物, claude 本地路径不产)。
    #   ⇒ 复用主路基线会让每个 claude run 都假报 `missing-artifact`, 把判据变噪声 —— 审查总账早已提醒
    #   该路 run 恒 v1、"需按路各一份基线、单独立项"; 本次即把该条落地(recipe v2 的关键)。
    # 与主路 Get-FrameworkSubjects 同纪律: **只列该次派发必产出的件**(accept/golden 件按激活与否条件列)。
    # W1b/W4 收口 (2026-09-22): 与主路**同步**补 `review` 件(带 `ephemeral`)。为什么本路也需要:
    #   `Get-ReviewRunDir` 是按 `.agent-run.json` **动态选目录**、**不分路** ⇒ 本路 run 一样能被 review、
    #   一样会落 `review.json` ⇒ 不补则本路必然重演同一条"已归档但未被任何 subject 覆盖"的缺口。
    #   同理必须带 `ephemeral = $true`(事后写入、非派发必有), 否则没 review 过的 claude run 会假报缺件。
    $list = @(
        @{ name = 'agent-output';       path = 'agent-output.txt' }
        @{ name = 'prompt';             path = 'prompt.txt' }
        @{ name = 'stderr';             path = 'stderr.txt' }
        @{ name = 'card';               path = 'card.md' }
        @{ name = 'review';             path = 'review.json'; ephemeral = $true }
        # ★ 2027-01-02（同主路）：本路落盘点也调 `Write-D7GuardSink`（L5154）⇒ 补 `d7-guards`（ephemeral）。
        @{ name = 'd7-guards';          path = 'd7-guards.json'; ephemeral = $true }
    )
    $hasAccept = $false
    foreach ($a in @($accept)) { if ("$a".Trim()) { $hasAccept = $true } }
    if ($hasAccept) { $list += @{ name = 'accept-output'; path = 'accept-output.txt' } }
    if ($goldenActive) { $list += @{ name = 'accept-golden-output'; path = 'accept-golden-output.txt' } }
    return $list
}

function Test-EvmStatePull([string]$state, [string]$path) {
    # O-40/A-1 (2026-09-24): 产物拉回的**白名单判定** —— **纯函数**(只吃 state/path, 不碰站/文件系统)。
    #   为什么提炼成纯函数: collect 段的"校验不过 ⇒ 拒收"必须**离线可测**(与 Get-SensitivityBackendReject
    #   同族 —— 本项目纪律: 运行时关键路径的判据要能被正反夹具独立验证, 不能只靠真派发)。
    #   返回 [ordered]@{ ok; reason }。ok=$true 才允许 scp; 否则 collect 段 WARN + 不落盘。
    #   ★ 安全(ADR-0007 红线, OPEN-ISSUES O-45): **不执行** collect 命令, 只做受限 scp; 白名单收敛在此一处。
    #   规则(任一不满足 ⇒ 拒):
    #     ① state 必须 out/ 前缀(产物约定目录, ADR 已定"交付物写在 out/")
    #     ② state 禁 ..          ③ state 禁绝对路径(Linux `/` / Windows `C:`)
    #     ④ path(落盘名)禁 ..    ⑤ path 必须是扁平文件名(防目录穿越写入 runDir)
    $st = "$state".Trim(); $rp = "$path".Trim()
    if (-not $st) { return [ordered]@{ ok = $false; reason = 'state-empty' } }
    if (-not $rp) { return [ordered]@{ ok = $false; reason = 'path-empty' } }
    if ($st -notlike 'out/*') { return [ordered]@{ ok = $false; reason = 'not-out-prefix' } }
    if ($st -match '(^|/)\.\.(/|$)') { return [ordered]@{ ok = $false; reason = 'state-dotdot' } }
    if ($st -match '^\s*/|^[A-Za-z]:[\\/]') { return [ordered]@{ ok = $false; reason = 'state-absolute' } }
    # ★ O-52 (2026-09-24): **字符集白名单** —— 既约束通配符，又把任何 shell 元字符挡在门外。
    #   为什么必须限字符集: 本 pattern 会被**送到站上**参与一次固定枚举命令（`ls`）⇒ 若允许 `'`/`;`/`$` 等
    #   就等于开了一个**注入面**。允许集 = 字母数字 + `. _ -` + 通配 `* ?`（其余一律拒）。
    if ($st -notmatch '^out/[A-Za-z0-9._*?-]+$') { return [ordered]@{ ok = $false; reason = 'state-charset' } }
    if ($rp -match '(^|/)\.\.(/|$)') { return [ordered]@{ ok = $false; reason = 'path-dotdot' } }
    if ($rp -match '[/\\]') { return [ordered]@{ ok = $false; reason = 'path-not-flat' } }
    # O-52: 含通配 ⇒ **glob 型**（产物名事先不可知）。调用方须先**远端枚举**并把**解析后的具体名**
    #   **再经本函数校验一遍**（名字来自站上文件系统 ⇒ 按不可信输入对待），才允许 scp。
    $isGlob = ($st -match '[*?]')
    return [ordered]@{ ok = $true; reason = 'ok'; glob = $isGlob }
}

function Get-DeclaredProductPaths {
    # O-167/O-170 (2026-10-24): 从卡面 `evidence-manifest.subjects` 取**产物描述**：
    #   path = runDir 落盘名；state = 卡面源声明；glob = 源是否通配；src = 检查用源路径。
    #   ⚠ 对 glob subject（如 `state: out/*.txt`），`path` 是 **runDir 拷贝名**，不是源名
    #     ⇒ 新鲜度必须按 **窗口**（src 通配 + 新于 .run-marker）判，不能把 path 当源（O-170）。
    #   唯一实现点：主路/备路共用这一份解析；判定面各自按传输方式执行（不复制本函数）。
    [CmdletBinding()]
    param($Subjects)
    $out = @()
    foreach ($sub in @($Subjects)) {
        if ($null -eq $sub) { continue }
        $st = "$($sub['state'])".Trim()
        $pp = "$($sub['path'])".Trim()
        if (-not $st -or -not $pp) { continue }
        if ($st -notmatch '^out/') { continue }
        if ($pp -match '\.\.' -or $pp -match '^[/\\]') { continue }   # fail-closed：不许越出 out/
        $glob = ($st -match '[*?]')
        $src = if ($glob) { $st } else { if ($pp -match '^out/') { $pp } else { "out/$pp" } }
        $key = "$glob|$src|$pp"
        $exists = @($out | Where-Object { "$($_.glob)|$($_.src)|$($_.path)" -eq $key }).Count
        if ($exists -eq 0) { $out += [ordered]@{ path = $pp; state = $st; glob = [bool]$glob; src = $src } }
    }
    return $out
}

function Invoke-EvmStatePull {
    # O-40/A-1 (2026-09-24): **产物拉回** —— 卡声明的 `state`(执行点相对工作区路径) 白名单回收到 runDir。
    #   path = runDir 落盘名(A-① 语义); state = 源位置; 有 state 的 subject 才触发拉取。
    #   ★ 安全(ADR-0007 红线, 记录见 OPEN-ISSUES O-45): **不执行** collect 命令, 只做受限拷贝/拉取;
    #     白名单收敛在 `Test-EvmStatePull` **此一处**(校验不过 ⇒ WARN + 不落盘, 不静默)。
    # ★★ 2026-10-23 (O-29 同族第二实例): 本函数是**主路与 claude 备路共用的唯一实现点**。
    #   起因(实测): run `dogfood/202610081856215133`(card=glob-probe.md, cli=claude, 主控本地) exit 0、
    #   accept 通过, 但 manifest 的 `state: out/*.txt` **一次都没执行** ⇒ 产物留在工作区、runDir 缺件。
    #   为什么抽成函数而**不是**在备路复制一份: 同一判据/同一收敛点写两份 ⇒ 迟早漂移(本仓头号形态)。
    # 两种源面: `$HostName` 非空 = 远端(ssh 枚举 + scp); 空 = **本地面**(= claude 本地备路, 执行点 = projRoot)。
    #   ⚠ 两面的**唯一性规则必须同一套**(窗口三态 + 字符集白名单) —— 只是枚举手段不同。
    param(
        $Subjects,
        [string]$RunDir,
        [string]$WorkRoot,
        [string]$HostName = '',
        [string]$RemoteUser = ''
    )
    $pulled = 0; $rejected = 0
    # 远端目标串(与主路历史形态逐字一致: 无 user 时就是裸 host; 备路站上有 user)
    $rt = if ($RemoteUser) { "$RemoteUser@$HostName" } else { $HostName }
    foreach ($evmSub in @($Subjects)) {
        if ($null -eq $evmSub) { continue }
        $st = ([string]$evmSub['state']).Trim()
        if (-not $st) { continue }
        $rp = ([string]$evmSub['path']).Trim()
        $evmT = Test-EvmStatePull -state $st -path $rp
        if (-not $evmT.ok) {
            Write-Host "EVM_STATE_REJECT: subject '$($evmSub['name'])' state=[$st] path=[$rp] 原因=$($evmT.reason)"; $rejected++; continue
        }
        if ($evmT.glob) {
            # O-52 (2026-09-24): 产物名**事先不可知** ⇒ 先枚举后**唯一确定**才收（**不猜**）。
            #   pattern 已过 `Test-EvmStatePull` 的**字符集白名单**（无引号/无元字符）⇒ 它只作**通配词**，
            #   **不构成拼接执行**（这是"仍不执行用户命令"的落点）。
            #   ★ **防注入靠字符集白名单，不靠引号** —— pattern 已过 `^out/[A-Za-z0-9._*?-]+$`
            #     （空格/`;`/`$`/反引号/引号/`&`/`|`/重定向/换行 **全部被排除**），
            #     且以 `out/` 开头 ⇒ 不会被当成选项、也无需引号。
            #   ⚠⚠ **不能加引号**：引号会把 `*` 变成**字面量** ⇒ 永远 0 匹配
            #     （O-52 复跑实测：`ls: 无法访问 'out/*.txt': 没有那个文件或目录`）。
            #     "为了安全的引号"与"通配展开"在此**互相排斥** ⇒ 安全必须由白名单承担。
            #   ★ 另：必须在工作区里跑 —— `scp` 用**绝对**路径（`$WorkRoot/$st`）故 CWD 无所谓，
            #     但这里是**相对** pattern（`out/*.txt`）⇒ **不 cd 就会在 $HOME 里找**。
            # ★ O-52② **运行窗口隔离**（2026-09-24 补）：`out/` 是**累积**的（实测 dogfood 工作区有 4 个
            #   `.txt`）⇒ 只看"候选恰好 1"在真实工作区**几乎必然拒绝**。故引入 `.run-marker` 窗口
            #   （body 在 agent 前 `: > $W/.run-marker`）。规则三态、**不猜**：
            #     · 窗口内恰好 1 → 取它（脏工作区的正解）；
            #     · 窗口内 0 **且**候选恰好 1 → 取它（产物由 `mv`/`cp -p` 而来、mtime 早于 marker
            #       ⇒ 实测落在窗口外；此时**无歧义** ⇒ 退回旧语义，**不制造回归**）；
            #     · 其余 → 拒。⚠ marker 缺失时 `-nt` 恒真 ⇒ 窗口==候选 ⇒ **退化为旧行为**（不更宽）。
            #   ⚠ 仍**不给 pattern 加引号**（`for f in $st` 必须由 shell 展开通配；安全由字符集白名单承担）。
            if ($HostName) {
                $gcmd = 'cd {0} && echo ==CAND==; for f in {1}; do [ -f $f ] && echo $f; done; echo ==WIN==; for f in {1}; do [ -f $f ] && [ $f -nt .run-marker ] && echo $f; done' -f $WorkRoot, $st
                $gout = @(ssh -o BatchMode=yes -o ConnectTimeout=10 $HostName $gcmd 2>$null |
                          ForEach-Object { "$_".Trim() } | Where-Object { $_ })
                $gCand = @(); $gWin = @(); $gSect = ''
                foreach ($gl in $gout) {
                    if ($gl -eq '==CAND==') { $gSect = 'cand'; continue }
                    if ($gl -eq '==WIN==') { $gSect = 'win'; continue }
                    if ($gSect -eq 'cand') { $gCand += $gl } elseif ($gSect -eq 'win') { $gWin += $gl }
                }
            } else {
                # 本地面: 用**同一套规则**枚举(大小写敏感 + 不匹配点开头 = 对齐 bash glob 语义)。
                #   ⚠ 只枚举 `out/` 一层 —— `Test-EvmStatePull` 的字符集白名单**禁 `/`** ⇒ 通配只可能落在这一层。
                $outDir = Join-Path $WorkRoot 'out'
                $allF = @()
                if (Test-Path -LiteralPath $outDir -PathType Container) {
                    $allF = @(Get-ChildItem -LiteralPath $outDir -File -ErrorAction SilentlyContinue |
                              Where-Object { -not $_.Name.StartsWith('.') })
                }
                $wp = New-Object System.Management.Automation.WildcardPattern($st, [System.Management.Automation.WildcardOptions]::None)
                $gCand = @($allF | Where-Object { $wp.IsMatch("out/$($_.Name)") } | ForEach-Object { "out/$($_.Name)" })
                $mkPath = Join-Path $WorkRoot '.run-marker'
                if (Test-Path -LiteralPath $mkPath) {
                    $mkTime = (Get-Item -LiteralPath $mkPath).LastWriteTime
                    $gWin = @($allF | Where-Object { $_.LastWriteTime -gt $mkTime -and $wp.IsMatch("out/$($_.Name)") } |
                               ForEach-Object { "out/$($_.Name)" })
                } else {
                    # marker 缺失 ⇒ `-nt` 恒真 ⇒ 窗口==候选（与远端面**同一退化语义**）
                    $gWin = $gCand
                }
            }
            if ($gWin.Count -eq 1) { $resolved = $gWin[0] }
            elseif ($gWin.Count -eq 0 -and $gCand.Count -eq 1) { $resolved = $gCand[0] }
            else {
                Write-Host "EVM_STATE_REJECT: subject '$($evmSub['name'])' state=[$st] 产物非唯一（窗口内 $($gWin.Count) 个 / 候选 $($gCand.Count) 个，要求恰 1）"
                $rejected++; continue
            }
            # ★ **解析出的名字来自文件系统 ⇒ 按不可信输入重新校验一遍**
            #   （防站上放了带 shell 元字符的文件名 —— 它随后要进 scp 的命令行）
            $resolved = "$resolved".Trim()
            $evmT2 = Test-EvmStatePull -state $resolved -path $rp
            if (-not $evmT2.ok -or $evmT2.glob) {
                Write-Host "EVM_STATE_REJECT: subject '$($evmSub['name'])' 解析名=[$resolved] 复校验不过 原因=$($evmT2.reason)"
                $rejected++; continue
            }
            Write-Host "EVM_STATE_GLOB: subject '$($evmSub['name'])' $st -> $resolved"
            $st = $resolved
        }
        $stDst = Join-Path $RunDir $rp
        if ($HostName) {
            scp -q -o BatchMode=yes -o ConnectTimeout=10 "${rt}:$WorkRoot/$st" "$stDst" 2>$null
        } else {
            Copy-Item -LiteralPath (Join-Path $WorkRoot $st) -Destination $stDst -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $stDst) { $pulled++ }
        else {
            $where = if ($HostName) { "远端 $WorkRoot/$st" } else { "本地 $WorkRoot/$st" }
            Write-Host "EVM_STATE_MISS: subject '$($evmSub['name'])' $where 不存在或拉取失败"
        }
    }
    if (($pulled + $rejected) -gt 0) {
        Write-Host "EVM_STATE: pulled=$pulled rejected=$rejected"
    }
    return [ordered]@{ pulled = $pulled; rejected = $rejected }
}

function Merge-EvidenceSubjects($cardSubjects, $accept, [bool]$goldenActive, $baselineFn = $null) {
    # baselineFn(2026-09-21): 可选**按路基线函数**(脚本块, 签名 (accept, goldenActive))。
    #   缺省 = 主路 Get-FrameworkSubjects; claude 备路传入 Get-ClaudeFrameworkSubjects(归档件集不同)。
    # 合并: **基线在前、卡声明在后**, 同 path(collect 型按同 name)**以先到者为准**。
    #   去重的理由: 夹具卡里还留着历史遗留的框架件声明(逐卡手写时代的产物), 不去重就会双份
    #   ⇒ 链上同一件出现两次、audit 的 covered 集合语义含糊。去重后**改卡与否都不影响结论**。
    #   归一: 每项补齐 name/path/collect/digest/ephemeral/state 六键(与 run.json 发射形状一致),
    #   免得下游按 subject 取键时遇到缺键(PS 哈希表缺键取值为 $null, 会静默传播)。
    #   O-40/A-1 (2026-09-24) 初版不在此保留 state(collect 段直接从卡解析对象读);
    #   O-37 补足 (2026-09-24): 收紧为**保留** —— 让 run.json 的 subjects 也带 `state` 足迹,
    #     否则"collect 用 state 拉了但元数据里无痕"只能靠 collect 侧二次取卡对账。
    #     collect 段仍可从合并结果读 state(见 collect 段), 与 run.json 形状同源。
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $out = New-Object System.Collections.ArrayList
    $baselineItems = if ($baselineFn) { @(& $baselineFn $accept $goldenActive) } else { @(Get-FrameworkSubjects $accept $goldenActive) }
    foreach ($s in @($baselineItems) + @($cardSubjects)) {
        if ($null -eq $s) { continue }
        $p = ([string]$s['path']).Trim()
        $n = ([string]$s['name']).Trim()
        if (-not $n) { continue }
        $key = if ($p) { "path:$p" } else { "name:$n" }
        if (-not $seen.Add($key)) { continue }
        $d = ([string]$s['digest']).Trim()
        if (-not $d) { $d = 'sha256' }
        $out.Add([ordered]@{ name = $n; path = $p; collect = ([string]$s['collect']).Trim()
                             digest = $d; ephemeral = [bool]$s['ephemeral']
                             state = ([string]$s['state']).Trim() }) | Out-Null
    }
    # 返回**扁平**数组。⚠ 别在这里用 `Write-Output -NoEnumerate`(首版就这么写的, 实测踩到):
    #   函数输出集合**本身**就会把结果包成数组 ⇒ 再加 `-NoEnumerate` 得到的是
    #   "1 元素数组、其唯一元素才是真数组" ⇒ 调用方 `.Count` **恒为 1**; 更阴的是
    #   `$_.path` 在数组上走**成员枚举**, 于是 `Where-Object { $_.path -eq 'x' }` 会对整个
    #   内层数组判真 ⇒ 断言**假 PASS**(与"恒真判据"同族: 判了, 但判的不是你以为的东西)。
    #   单元素退化问题由调用方 `@(...)` 兜底, 不在被调方解决。
    return $out.ToArray()
}

function Get-NumOr([string]$s, [double]$def) {
    # ADR-0007 缺口 8: 站上遥测文件的**容错取数** —— 只在形如数字时才转, 否则取默认值。
    #   为什么不用 `[int]$x`: 字段缺失/被截断时会**抛异常**, 而遥测不该影响任务结论(只该显式降级)。
    if ("$s" -match '^-?\d+(\.\d+)?$') { return [double]$s }
    return $def
}

function Resolve-ExitCode {
    # W2 (2026-09-22): **进程退出码的标量化守卫**。返回 int。
    # 为什么必需(实测, 不是推测): PS 函数 = 管道上**全部**输出 ⇒ 函数体内只要有**残留管道输出**
    #   (裸语句: 既没被赋值、也没 `| Out-Null` 吸收、也没被 return), 调用方 `$code = Invoke-Task …`
    #   拿到的就是**数组**; 而 `exit $数组` 会让**进程退出码变 0** —— 实测三例(临时脚本, 直接测进程 rc):
    #     `exit 4`              ⇒ 4
    #     `exit @($null, 4)`    ⇒ **0**
    #     `exit @(0, 4)`        ⇒ **0**
    #   ⇒ "策略拒绝 rc=4 / 引擎超时 rc=6" 在**自动化**眼里变成"一切正常" —— 而 rc 是自动化**唯一**判读面。
    # 本次实例(实测): `Invoke-Task` 内一处**裸调用** `Invoke-RemoteScript`(派发前 reset `.attach/`,
    #   **每次派发都跑**, 其返回值是 int 成功=0) ⇒ `$code = @(0, 6)` ⇒ 进程 rc=0, 而日志与台账里写的是 6。
    #   ⚠ 这不是"只在 fallback 路径" —— 实测**不带 AUTO_FALLBACK** 的普通超时 run 同样是 `exit=6` / `rc=0`
    #   (凡走到 attach-reset 之后的派发都受影响; 成功时看不出来, 失败时被静默掩盖)。
    # 为什么**同时**要这个出口守卫(而不是只修那处残留): 这类残留**已复发两次**(09-18 归零纪律 / 本次 W2),
    #   而出口只有几处 ⇒ 出口守卫是**结构性**的(以后新增裸语句不会再静默改 rc)。两者都要:
    #   残留点也须按归零纪律修掉, 否则多出来的管道元素会被本守卫**静默吞掉**(把本可看见的信号丢掉)。
    # 取**最后一个**元素 = 该函数的语义("返回值在管道末"; `return` 之后不可能再有输出)
    #   —— 与 `_probe_fallback.ps1` 的 `Scalar` **同规则**(该探针早已知道这个形状, 所以它一直没被本 bug 骗到,
    #   而 CLI 入口没有 ⇒ 只有 CLI 的调用方被骗)。
    # 非数字末元素 ⇒ `[int]` 抛错(**故意**): 契约是"这些函数返回 int rc", 违契约要响, 不要静默给 0。
    param($v)
    if ($v -is [array]) { return [int]@($v)[@($v).Count - 1] }
    return [int]$v
}

function Resolve-ReviewPrompt {
    # W1b 裁定 A（2026-09-22）: **review 出网也要过同一套 scrub + block**。
    # 为什么（决定性判据 = **档位语义一致性**）: `sanitized` 这一档的**定义**就是"含可机判敏感项 ⇒
    #   机械 scrub 后进远端"（DESIGN §2.1）⇒ 若对**同一张卡**"派发可出网、review 不可"，档位的含义会
    #   **取决于跑哪个子命令** —— 正是本项目一直在消灭的"同一概念两个定义点"。
    #   （另: 原被考虑的"review 强制本地 judge"方案会让 `sanitized` 在 review 上降级成 `local-only` 语义，
    #     且引入"本地 judge 需引擎在位"的新可用性依赖 ⇒ 已由 §5.5.1 否决，仅保留为卡的显式选项。）
    # 三条规则（与派发路径**完全同规矩**；模式来源 = `Get-ScrubRules`，绝不另写第二套）:
    #   ① **block 判据对任何 sensitivity 都跑** —— 私钥块这类"卡本身就不该出网"的**直接拒发**；
    #      否则"抹完"会把本该被拒的卡**伪装成正常**（沿用 DESIGN §193 的二分依据: 能不能安全抹除）。
    #   ② **只对 `sanitized` 抹** —— `public` 无承诺（原样发出，保住评审保真度）；`local-only` 已被
    #      `compliance`/`egress` 闸限制为只能走本地 judge（不出网 ⇒ 无需抹）。
    #   ③ 抹/拒都发生在**提示词组装之后、发请求之前**（位置由调用方保证 ⇒ 夹具里有位置断言）。
    # 纯函数 ⇒ 夹具可按名提取离线单测 —— **这就是"行为证据不必依赖实弹"的那条路**（与 Get-ScrubBlockReason 同族）。
    # 返回 @{ action='send'|'reject'; reason=''; prompt=<真正要送出去的文本> }
    param([string]$prompt, [string]$sensitivity)
    $blk = Get-ScrubBlockReason $prompt
    if ($blk) { return @{ action = 'reject'; reason = $blk; prompt = $prompt } }
    if ($sensitivity -eq 'sanitized') { return @{ action = 'send'; reason = 'scrubbed'; prompt = (Invoke-Scrubber $prompt) } }
    return @{ action = 'send'; reason = 'as-is'; prompt = $prompt }
}

function Test-FallbackEligible([int]$code) {
    # O-15/AUDIT (2026-09-21): 主路(opencode)失败中**哪一类才值得自动切 claude 备路**。
    # 只认 rc=6(= 远程 `timeout` sentinel→124→6, 及本地 resume 耗尽后的超时) —— 这正是 claude
    # 备路注释里"站内引擎/opencode 死锁时本地兜底"的场景(如 #17307 超时死锁: 引擎在预算内产不出
    # 终态输出 ⇒ 死锁, 重温和继续都无效 ⇒ 换本地 claude 重跑是合理的)。
    # **刻意不认** 1/5/10/12/24/9(任务真实结果: accept 失败/net 挂/station 未就绪/sandbox 不可写/
    # slot/engine 拒绝) —— 换 claude 重跑会**掩盖真实错误**(用户纪律: 自动 fallback 默认关、显式
    # 开启; 即便开启也只对"引擎死锁"这一类兜底, 不对"任务失败"兜底)。
    return ($code -eq 6)
}

function Test-CtxOverflowError {
    # C1 (2026-09-21): 识别"上下文长度被**明确拒绝**"这一类。
    # ⚠ **定性已三次修正, 以 §3.8 实测为准**(docs/research/2026-09-21_D6备路站上化与sensitivity设闸调研与方案.md):
    #   那条 400 是**引擎原生**的 —— 绕过 opencode 直接 curl 引擎, 报文与经 opencode 时**逐字同款**
    #   ⇒ **不是**客户端校验。经不经客户端, 引擎都**立即 400**(实测 0.26s, 未排队未截断)。
    #   唯一的区别在**客户端拿到 400 之后怎么做**:
    #     · **不处理** ⇒ 挂死 ⇒ 被 `timeout` 掐断 ⇒ **rc=6** ⇒ **会被 AUTO_FALLBACK 兜错**
    #       (ctx 不够, 换后端也兜不住) —— **这是本判据存在的唯一理由**。
    #     · **快速失败**(2026-09-21 实测 opencode 即如此) ⇒ **rc=1** ⇒ 本就不触发 fallback
    #       ⇒ 无需防兜错, 只留一行诊断。
    #   ⚠ **当前版本下"挂死"那一支不可复现** ⇒ `rc=14` 是**为旧版本/未来回退准备的防线**
    #     (O-21 记录的挂死属旧版本行为)。保持 `--no-context-shift` 的裁定 + 本判据是其配套依赖,
    #     理由与反对意见见 §3.8。
    # ⚠ **串必须版本化** —— llama.cpp **改过这段文案**(实测):
    #     · **当前版**: `Message too long: N tokens exceeds the M-token context window` + `context_length_exceeded`
    #     · **旧版**(O-21 记录): `request (N) exceeds the available context size (M)` / `ContextOverflowError`
    #   四个都留(版本会变; 少认一个就少一条防线)。取**逐字**串, 不用宽泛模式(免得把普通输出误判成配置错误)。
    # 纯函数 ⇒ 夹具可按名提取离线单测(与 Test-FallbackEligible 同族)。
    param([string]$text)
    if (-not $text) { return $false }
    if ($text -match 'Message too long') { return $true }
    if ($text -match 'context_length_exceeded') { return $true }
    if ($text -match 'exceeds the available context size') { return $true }
    if ($text -match 'ContextOverflowError') { return $true }
    return $false
}

function Resolve-CtxOverflowCode {
    # C1 (2026-09-21): 命中 ctx 超限后**是否改写退出码**。纯函数 ⇒ 夹具可正负双向断言。
    # ⚠ 定性以 §3.8 实测为准(见 Test-CtxOverflowError 注释): 引擎**总是立即 400**,
    #   分岔点在"**客户端拿到 400 之后怎么做**"。
    #   · **客户端不处理** ⇒ 挂死 ⇒ `timeout` 掐断 ⇒ `rc=6` ⇒ **改 14**。目的只有一个: **别让备路兜它**
    #     —— ctx 不够**换后端也兜不住**(换到哪都不够), 兜了就是白烧一轮, 还把"配置问题"
    #     伪装成"引擎问题"。rc=6 的语义是"引擎在预算内产不出终态" ⇒ 与它根本不同。
    #   · **客户端快速失败**(2026-09-21 实测 = `rc=1`) ⇒ **不改码**。理由: `rc=1` 是"agent 退出 1"
    #     这一大类, 把它改写成 14 会**掩盖**该类的其它含义(与"rc 不可信"同源); 且本就不触发
    #     fallback ⇒ 无需防兜错, 只保留一行诊断输出。
    param([int]$code, [bool]$isOverflow)
    if (-not $isOverflow) { return $code }
    if ($code -eq 6) { return 14 }
    return $code
}

function Get-SensitivityBackendReject {
    # 硬闸**判据唯一实现点** (P0 止血, 2026-09-21)。返回 '' = 放行;
    # 否则返回**拒绝原因 token**(供调用点打印, 使证据行能指名"哪条规则拦的")。
    # 为什么判据是"**后端属性**"而不是"型号前缀": 同一个型号在不同通道下属性不同 ——
    #   `gpt-oss-20b` 走站上本地引擎(不出网), 而 `claude` 走**主控本地** spawn =
    #   云端 OpenRouter = **出网**。旧判据把"出网"等同于 `^opencode/` ⇒ 整个 claude 备路失守
    #   (见 OPEN-ISSUES 的安全策略洞)。
    # 规则(**只此一条**):
    #   local-only × 会出网 ⇒ `local-only+egress`
    #     (DESIGN §358 路由不变式: prompt 字节永不离开"主控站→站内本地模型"路径)
    #   sanitized / public 恒放行。
    #
    # ⚠ **同日撤回的一条规则(留档, 防被再次加回)** —— 曾加过
    #   `sanitized × 可能训练/发布 ⇒ sanitized+trains`。**撤回理由**(用户质询后复核):
    #   ① **与档位定义冲突**: DESIGN §5.1 定义 `sanitized` 为"含**可机判**敏感项 ⇒ 先机械 scrub
    #      才可进远端", **未**声明"抹完后剩余内容仍机密" ⇒ 抹完的等级 = `public`;
    #   ② **不对称 ⇒ 制造虚假安心**: 真正用免费档的大头是 `public`(与本规则无关, 全开),
    #      只挡 sanitized 会让人误以为"训练风险已处理" —— 半吊子闸比没有闸更危险;
    #   ③ "免费档可能被训练"是**使用免费额度的固有代价**(引入 OpenRouter 的目的就是免费额度),
    #      不是某个档位的特殊问题 ⇒ 自洽立场只有"全接受(除 local-only)"或"不接受(把那类流量
    #      **改走合规后端**: 站上本地引擎 / 付费+deny·ZDR)"。⚠ **"关免费档开关"不是"不接受"的手段**
    #      —— 该开关是"使用免费档"的**必要条件**, 关它 ≡ 放弃免费档(且会打断 judge/站上 opencode
    #      等其它免费档消费者)。详见 OPEN-ISSUES 该行与 P1 核对报告 §6.1。
    #   ⇒ "训练**不可撤回**"这一真实差别已登记为**已知风险、默认接受**(它与"使用免费额度"是
    #      同一件事); P3 站上本地引擎只是提供**可选的**合规后端, 不是"必须做的事"。**重新加回前
    #      必须先解决 ①②③**, 且探针 C/D 会先变红。
    # 刻意做成**纯函数**(不碰站、不碰文件系统) ⇒ 夹具可按名提取离线单测(与 Test-FallbackEligible 同族)。
    param(
        [string]$sensitivity,
        [bool]$backendEgress
    )
    if ($sensitivity -eq 'local-only' -and $backendEgress) { return 'local-only+egress' }
    return ''
}

function Resolve-CardBackendLocal {
    # O-125 候选① (2026-09-30): **卡可选字段 `backend: local|egress` 的唯一解析点**（纯函数 ⇒ 可离线单测）。
    #
    # 为什么要有它: `sensitivity` 一个字段扛**两个语义** —— ① 内容档位 ② 执行后端
    #   （逐字: `$backendLocal = ($sens -eq 'local-only')`）⇒ 想"内容按 public 判、却要测本地引擎链"
    #   的作者**没有正当写法**，只能**过分类**（把 public 卡写成 local-only）—— 而过分类**同时换了执行链**
    #   （后端/模型/ENGINE_CTX/超时与 resume 行为）⇒ 两档结果不可当"同一实验的两个读数"（O-125 一手踩到）。
    #
    # 返回 `@{ ok=<bool>; local=<bool>; why=<token> }`:
    #   · `backend` **未声明**（''）⇒ **完全按旧式推导**：`local-only` ⇒ local，其余 ⇒ egress
    #     ⇒ 全仓既有卡**零改动**（实测 2026-09-30: 该键此前 **0 张卡**在用 ⇒ 迁移面为空）。
    #   · 显式 `local` 而档位更宽（public/sanitized）⇒ **允许**（= 过分类/选链，方向安全）。
    #   · ★ **矛盾即拒**（O-125 的判据）: `local-only` ∧ `egress` ⇒ ok=false
    #     —— 内容标了"不出网"却显式要出网 ⇒ **不猜、不静默取一边**（fail-closed）。
    #   · **未知取值（拼错）⇒ ok=false** —— 不许静默退回推导值（那会让"写了却没人读"变成假防线，O-81 同族）。
    # ⚠ 射程（如实）: 它只管 **claude 通道**的后端 —— opencode 通道的后端由**路由 id** 决定（`Get-BackendEgress`），不读本字段。
    param(
        [string]$Sensitivity,
        [string]$Backend
    )
    $sens = ("$Sensitivity").Trim().ToLower()
    $bk = ("$Backend").Trim().ToLower()
    if (-not $bk) {
        return @{ ok = $true; local = ($sens -eq 'local-only'); why = '' }
    }
    if ($bk -ne 'local' -and $bk -ne 'egress') {
        return @{ ok = $false; local = $false; why = "card-backend-unknown-value ($bk) - 只接受 local|egress" }
    }
    if ($bk -eq 'egress' -and $sens -eq 'local-only') {
        return @{ ok = $false; local = $false; why = 'card-backend-contradicts-sensitivity (local-only + backend=egress) - 卡面自相矛盾, 不猜' }
    }
    return @{ ok = $true; local = ($bk -eq 'local'); why = '' }
}

# ---------------- W1a (2026-09-21): 后端属性判据（把敏感度闸从"型号前缀"接到"后端属性"上） ----------------
# 为什么要有这三个纯函数（结构根因）:
#   此前判"这个后端会不会出网"用的是**白名单式型号前缀** `-match '^opencode/'`，代价已付过两次 ——
#   ① claude 备路（route id 是 OpenRouter 型号 `thinkingmachines/inkling:free`，前缀不是 opencode/）
#   ② review 的 egress judge（另一套完全独立的窄判据）。
#   ⇒ 白名单式判据**每加一个云后端就漏一次**。本组函数把它换成"后端属性"：**判据只在一处定义**，
#     新增后端**自动纳管**（夹具 `_fm_golden_test.ps1` 有"假想云端后端"负例钉住这一点）。
# ⚠ 调用方注意（一条容易搞错的边界）: **claude 通道不要用 `Get-BackendEgress` 判** —— 那条路的
#   实际后端由 P3/D7 决定（`local-only` ⇒ 站上本地引擎 = 不出网；其余 ⇒ OpenRouter = 出网），
#   由 `Invoke-Task-Claude` 以 `-backendEgress (-not $backendLocal)` 按**运行时**判。此处若按 route id 判会**误杀 P3**。


function Resolve-ClaudeBudget {
    # P4 (2026-09-21): claude 通道(直接入口 + AUTO_FALLBACK 备路)**自己的**预算选择。纯函数 ⇒ 夹具可离线单测。
    # 为什么必须独立(而不复用主路那张卡的 timeout_s): 备路是被主路失败**触发**的, 而主路往往正是
    #   **耗尽**预算才 rc=6(实测: fallback-deadlock 卡 `timeout_s:10` 就是被 `timeout 10` 掐断的)
    #   ⇒ 若备路继承同一张卡的 timeout_s, 等于"用别人烧剩的" ⇒ 必然立刻超时 ⇒ **备路白切**。
    # 缺省链(三个键卡里都可以不写):
    #   first  = `fallback-timeout-s`(>0) ? 它 : `timeout_s`
    #   resume = `continue-timeout-s`(>0) ? 它 : **first**
    #   ⚠ resume 的**原**缺省是 `timeout_s`; 现改为**跟随 first** —— 否则"设了 fallback 但没设 continue"
    #     的卡会出现"首跑用备路预算、续接回落主路预算"的错配。
    param(
        [int]$timeoutS,
        [int]$fallbackTimeoutS,
        [int]$continueTimeoutS
    )
    $src = if ($fallbackTimeoutS -gt 0) { 'fallback-timeout-s' } else { 'timeout_s' }
    $first = if ($fallbackTimeoutS -gt 0) { $fallbackTimeoutS } else { $timeoutS }
    $resume = if ($continueTimeoutS -gt 0) { $continueTimeoutS } else { $first }
    return @{ first = $first; resume = $resume; first_src = $src }
}

function Invoke-Task {
    # D6 M2: full chain sync->lock->run->collect->unlock for a single task card.
    # prompt is transferred via base64 (immune to quote hell); remote reads it and
    # pipes to opencode via stdin (inv 4: no position-arg form).
    param(
        [string]$proj,
        [string]$card,       # local path to task card md
        [string]$model,      # alias/full-id override
        [string]$sensitive,  # sensitivity override
        [string]$type,       # .agentsync type for sync step
        [string]$hostName,
        [string[]]$attach,   # O-01: attachments -> workspace .attach/
        [string]$complexity, # 6.4: auto|short|standard|long
        [string]$taskType,   # 6.4: code|reason|concept|numeric|doc
        [string]$cli,        # O-15 executor: ''(auto by route/card) | opencode | claude (控制台本地备路)
        [switch]$SlotAllowBusy,  # O-25 P1: allow dispatch even if target engine /slots busy
        [switch]$AutoFallback    # O-15/AUDIT: opencode 引擎死锁/超时(rc=6)时自动转本地 claude 备路 (默认关, 显式开启)
    )
    if (-not $card) { Write-Host 'task requires --card <task.md>'; return 2 }
    if (-not (Test-Path $card)) { throw "card not found: $card" }
    $projRoot = $Script:PROJECTS[$proj]
    if (-not $projRoot -or -not (Test-Path $projRoot)) { throw "unknown/missing project: $proj (registered: $($Script:PROJECTS.Keys -join ','))" }
    if (-not $attach) { $attach = @() }
    # O-25 P1: slot-gate decision fields for ledger (default not-gated)
    $slotGate = [ordered]@{ gated=$false; total=0; busy=0; queue=0; action='na' }

    # 1) card front-matter
    $fm = Get-FrontMatter $card
    # ADR-0007 前置: 卡身份(路径/原始字节摘要/字节数/是否含 front-matter) —— 复跑定版的唯一依据。
    #   形状守卫: 环境层会往管道吐 $null 使返回值变数组(缺口 5 实测教训) ⇒ 退化时取首元素。
    $cardId = Get-CardIdentity $card
    if ($cardId -is [array]) { $cardId = $cardId[0] }
    # O-90（2026-09-26）**流程前置**：卡可声明 `require-gate: <名>` ⇒ 派发前**当场**跑该门禁，
    #   未过即拒（rc=3）。位置刻意选在**资源前置之前** —— 门禁是**最便宜**的一道（秒级~几十秒），
    #   而 lock/ssh/slot 都有远端副作用；先跑贵的等于把便宜信号埋在后面。
    #   ⚠ 射程：它只保证"门禁命令**此刻**在本仓跑过且 exit=0 且有汇总行"，
    #     **不保证**"这张卡的产物会是对的"（那是 ACCEPT / judge 的事）。
    $reqGate = [string]$fm['require-gate']
    if ($reqGate) {
        if (-not (Invoke-GateCheck -Name $reqGate -Card $card)) { return 3 }   # 3 = GATE_BLOCK（新增，O-90）
    }
    # ── ★★ B 段（2026-10-01）：**D7 协议 P0 立契**（`D7-PROTOCOL-CONTRACT` §1 的 P0 相）────────
    # 做什么：卡 → `TaskContract` 信封（纯函数 `New-TaskContract`）⇒ 交**判据本体**校验
    #   （`Test-D7Envelope` → `ops/rpc_check.py --d7-envelope`；**外壳不重写判据**）。
    # ★★ **灰度期（首批）**：**不阻断派发**。理由三条（都是登记在案的，不是推测）：
    #   ① 本仓**存量 79 张卡**一个都不带 `criteria_hash`（红线 3 的字段此前**根本不存在**）；
    #   ② `New-TaskContract` 的 `gaps` 有 3 项是"**本仓当前不提供**"（不是卡写错）；
    #   ③ 此时硬拒 = 把**已知缺口**变成"**谁都派不了**" ⇒ 假红的结局是**被加进例外名单**
    #      （O-70 同族，本仓已有教训）。
    #   ⇒ 只**如实报出**（`D7_CONTRACT_*` 行）；**收紧为硬拒的时机 = `gaps` 清空**（见契约 §1.6）。
    # ★★ 报数收集器（2026-10-01 · **task 侧**）：P0/P3/`I-1` 的三态码 —— 落 `.agent-run.json`。
    #   为什么 task 侧**不能**复用 review 侧的 `review.json.d7_guard`：这三段发生在**创建
    #   `review.json` 之前**，且该 run **可能永不 review** ⇒ 不落在这里就**永远算不出来**。
    #   ★ 落 `.agent-run.json` **不破** `l1.record_sha256`：键是在 run **写盘时一并落**的
    #     ⇒ 它本来就是 run 的**原始字节**（⚠ 与 `O-139` 排除的"**事后**再写"**不是一回事**）。
    $d7t = [ordered]@{}
    # ★★ 2026-10-13（P0 尾款 · D1）：golden 哈希**在 P0 固化**（红线 3）—— `source` 当文件路径解析，
    #   可及 ⇒ `Get-FileHash`；无 golden / 不可及 ⇒ 空串（有 golden 而不可及 ⇒ 如实仍进 gaps）。
    $d7GoldenSha = ''
    $d7Gsrc = [string]$fm['accept-golden']['source']
    if ($d7Gsrc -and $fm['accept-golden']['cmd'] -and (Test-Path -LiteralPath $d7Gsrc)) {
        $d7GoldenSha = "sha256:" + (Get-FileHash -LiteralPath $d7Gsrc -Algorithm SHA256).Hash.ToLower()
    }
    $d7tc = New-TaskContract -Fm $fm -CardId $cardId -GoldenChecksum $d7GoldenSha
    Write-D7Report -Kind 'TaskContract' -Obj $d7tc['contract'] -Gaps $d7tc['gaps'] -Tag 'CONTRACT' -Card $card `
                   -GuardSink $d7t
    # ★★ 2026-10-13（P0 尾款 · 裁 A-甲 转硬拒·首例）：`CONTRACT` 的 `open` 桶已清空 ⇒ **已转** ——
    #   信封判据拒（`CONTRACT.envelope`=1）⇒ **拒派发**（`return 3`；本块在**派发动作之前**）。
    #   条件 = 唯一开关点 `Resolve-D7HardReject` ∧ sink 实读（必须在 `Write-D7Report` 之后 —— 同 d7_guard"跑过才可读"）。
    if ((Resolve-D7HardReject -Tag 'CONTRACT') -and ([int]$d7t['CONTRACT.envelope'] -eq 1)) {
        Write-Host "D7_CONTRACT_REJECT_HARD: TaskContract 信封判据拒 ⇒ **拒派发**（裁 A-甲 2026-10-13）[exit 3]"
        return 3
    }
    # A1 / ADR-0009 §2 (2026-09-29): **派发前**对三条判据求值（纯函数，无副作用）⇒ 层级归属落 run.json。
    #   为什么求值点选这里：与 `require-gate` 同处"流程前置" —— 三键**全部来自卡**（派发方在派发前、
    #   受理方在受理阶段写入）⇒ 此刻即可算出，**不依赖任何运行结果**（这正是 ADR-0009 §机制原理 的要害：
    #   判据问的是**流程形态**，不问产物主题 ⇒ 可在产出开始前求值）。
    #   ⚠ 射程（如实）：**claude 本地备路**在下方 `Invoke-Task-Claude` 分支早返回，其 run 记录
    #     **不带**本键（那是另一条写入路径，未纳入本项）。
    $boundary = Resolve-D6D7Boundary $fm['needs_non_producer_verdict'] $fm['needs_multi_round_review'] $fm['is_intra_dispatch_quality_gate']
    $m = if ($model) { $model } else { if ($fm['model']) { $fm['model'] } else { '' } }
    $sens = if ($sensitive) { $sensitive } else { if ($fm['sensitivity']) { $fm['sensitivity'] } else { 'public' } }
    # O-15/AUDIT (2026-09-21 实弹实测修正): 自动 fallback 的**入参必须在此处快照** ——
    #   主路 collect 段有 `$m = Get-Content $metaTxt | Out-String`(见本函数内"遥测解析"上方)
    #   会把 `$m` **改写成 .meta 全文**。真实站点实弹(2026-09-21, B 站 rc=6)正是因此把 meta 文本
    #   当模型名传给 claude 备路 ⇒ `REJECT unknown-model (TASK_ID=202609211645528026 QUEUE_S=2 …)`。
    #   与缺口 5「返回值被非返回值输出污染」同族: **变量被复用即等于被污染**。
    #   ⚠ 注入式夹具(_probe_fallback.ps1)抓不到它 —— stub 不产 .meta 文件 ⇒ `Test-Path $metaTxt`
    #   为假 ⇒ `$m` 未被改写; **只有真实站才暴露**(这是真实实弹不可被注入式替代的实例)。
    $taskModel = $m
    if (-not $m) { Write-Host 'REJECT missing-model (exit 2) - card has no model and no --model (inv 3)'; return 2 }
    # ADR-0007 前置: 无 front-matter 卡**必须显式声明安全属性**才放行(否则静默退化为 public+可写)。
    #   形状守卫同 $cardId(环境层可能吐 $null 使返回值变数组)。
    $cardOk = Test-CardSafetyDeclared $card $cardId $sensitive
    if ($cardOk -is [array]) { $cardOk = @($cardOk | Where-Object { $null -ne $_ })[0] }
    if (-not $cardOk) { return 2 }
    $readonly = [bool]$fm['readonly']
    # O-09 isolate-xdg: 1 => 远程 $body 里 per-task XDG_DATA_HOME 隔离 opencode.db (同站并行写任务用)
    $isolateXdgOn = if ([bool]$fm['isolate-xdg']) { 1 } else { 0 }
    $timeout = [int]$fm['timeout_s']
    # O-24 P0-①: resume gets its OWN budget (continue-timeout-s); 0/absent => same as timeout_s.
    # Real recovery scenario (2026-09-09): first run killed at the timeout, resume must NOT inherit
    # the already-consumed first budget - it gets a fresh full budget and can use it up to the cap.
    $continueTimeout = [int]$fm['continue-timeout-s']
    if ($continueTimeout -le 0) { $continueTimeout = $timeout }
    Write-Host "BUDGET: first=$timeout resume=$continueTimeout"

    # 2) M3 route (reuse Resolve-Model + local-only gate)
    $r = Resolve-Model $m
    if (-not $r) { Write-Host "REJECT unknown-model ($m) exit 2 - not in route table"; return 2 }
    $id = $r['id']; $station = $r['station']
    # O-15 claude 备通道: 有效执行器 = --cli > route.cli > card.cli > opencode. claude => 控制台本地执行分支.
    $effectiveCli = if ($cli) { $cli.ToLower() } elseif ($r['cli']) { [string]$r['cli'] } elseif ($fm['cli']) { [string]$fm['cli'].ToLower() } else { 'opencode' }
    # W1a (2026-09-21): local-only 出网闸。**判据 = 后端属性**（不再看型号前缀 `^opencode/`）。
    #   ⚠ 先算 `$effectiveCli`（故上面那行提前到闸之前）：**claude 通道豁免本闸** —— 其实施后端由 P3
    #     决定（`local-only` ⇒ 站上本地引擎 = 不出网；其余 ⇒ OpenRouter = 出网），交由 `Invoke-Task-Claude` 按运行时判；
    #     此处按 route id 判会**误杀 P3**（也会误杀 D7 的站上 OpenRouter 分支）。
    # ★ X1 甲（2026-10-20 · 用户裁「按建议方案执行 R4 和 X1 的裁定与落地」）：
    #   本函数**只在这一处**建"选站留痕段"（`New-EgressPick`）。★ 未派发 / 非默认出网档 ⇒ 保持 `$null`
    #   ⇒ `.agent-run.json` 里**不出现**该键（"跑过才加"，与 `d7_guard` 同法）。
    $egressPick = $null
    # ★★ R7（2026-10-20 · 用户裁「(a)=(a-1) 端到端连通探针 · (b)=(b-1) 保持人工」）：
    #   同址再建**降级留痕段**（`New-EgressDegrade`）—— ★ 只在"默认出网档 + 候选站探针未通过"时非空
    #   （同"跑过才加"）。★ F6-① 的「就地修」**不自动化** ⇒ 本函数**不** ssh 改站上配置。
    $egressDegrade = $null
    if ($effectiveCli -ne 'claude') {
        $rejB = Get-SensitivityBackendReject -sensitivity $sens -backendEgress (Get-BackendEgress $id)
        if ($rejB) { Write-Host "REJECT $rejB (task, $id) exit 4 - no override channel"; return 4 }
        # W4 裁定 B（2026-09-22）: **附件默认不出网**（后端属性判据；claude 通道那条由
        #   `Invoke-Task-Claude` 按运行时 `$backendLocal` 判 —— 它的后端属性只有那里才知道）。
        $rejAtt = Get-AttachEgressReject -attachCount @($attach).Count -backendEgress (Get-BackendEgress $id) -declared $fm['attach-egress']
        if ($rejAtt) { Write-Host "REJECT $rejAtt (task, $id) exit 4 - 附件默认不出网; 卡里加 ``attach-egress: ok`` 才放行"; return 4 }
        # ★★ O-147 乙+丙（2026-10-20 · 用户裁「解除暂缓 + 落乙+丙（合并一步）」）：
        #   **默认出网档**（`$Script:EGRESS_MULTI_ALIASES`）的站位**不再固定在表里那个站** ——
        #   改由【候选站排序】定（依据 = **本地按站计数**，用得少在前）；
        #   ★ 读不到 ⇒ **fail-closed 按站轮转**（**绝不**退回"只吃 B" —— 那正是本项要治的形态）。
        #   ★ **per-station 别名（`ultra-a/-b/-c`）不进这里** ⇒ "指定站"仍只由它们。
        #   ⚠ 依据**不是**服务端 `free_model_daily_requests`（它有分钟级延迟 ⇒ 只用于巡检/对账）。
        if ($Script:EGRESS_MULTI_ALIASES -contains $m) {
            $stt = Read-EgressStationState
            $cnt = if ($stt) { $stt.counts } else { $null }
            $lst = if ($stt) { $stt.last_used } else { '' }
            $cand = Get-EgressStationCandidates -Stations @($Script:STATION_POOL) -Counts $cnt -LastUsed $lst
            if (@($cand).Count -eq 0) {
                Write-Host "REJECT egress-no-candidate ($id) exit 4 - 候选站池为空 ⇒ fail-closed"
                return 4
            }
            $reqSt = [string]$station
            $station = [string]$cand[0]
            # ★ X1 甲（2026-10-20）: 判据（basis）**只在这里算一次** —— 控制台行与 run 记录**同源**
            #   （各算一次 = 两载体可能说两件事；同族="同一事实两处表达"）。
            $egBaseBasis = if ($cnt) { 'local-count' } else { 'fail-closed-rotation' }
            $pickBasis = $egBaseBasis
            # ★★ R7（2026-10-20 · 用户裁「(a)=(a-1) 端到端连通探针 · (b)=(b-1) 保持人工」）：
            #   F6-② 的自动化 = 「候选站当前出不了网 ⇒ 降级到 B + 留痕」（§3-C 边界四条）。
            #   ★ 判据 = **只读探针**（ssh + 站上 curl 打 openrouter 端点）⇒ **不碰站上配置**；
            #     ★ 为什么**不复用** `Test-StationClaudeEgressReady`：那个判的是**凭据面**（ssh/claude/站上 key），
            #       **不问"到不到得了 openrouter.ai"** ⇒ 本条发作时它**照样通过**（那正是本题要补的缺口）。
            #   ★ 探针顺序：**首选候选**先探；★ 只在它未通过时才**追加探 B**（B = 边界 (iv) 写死的降级目标）
            #     ⇒ **通过路径只探一次**（不加额外开销）；⚠ 探 B 是"降级前先确认目标可用"，**不是**"另找候选"。
            $egProbeStations = @($station)
            if ($station -ne 'B') { $egProbeStations += 'B' }
            $egProbe = @{}
            foreach ($egSt in $egProbeStations) {
                $egProbe[$egSt] = Test-StationOpenRouterEgressReady -hostName (Get-TargetHost $egSt) -remoteUser $Script:REMOTE_USER
                if ($egProbe[$egSt].ok) { break }
            }
            if (-not $egProbe[$station].ok) {
                $egFrom = $station
                $egReason = 'probe-failed'
                if ($station -ne 'B') {
                    if ($egProbe['B'].ok) {
                        # ── 降级：目标**固定 B**（**不**去 `$cand` 后面找"下一个能用的站" = F4 反对的原形）──
                        $station = 'B'
                        $pickBasis = 'egress-probe-degrade'
                        Write-Host ("EGRESS_DEGRADE: {0} from={1} to=B reason=probe-failed base_basis={2} probe={3}" -f `
                            $m, $egFrom, $egBaseBasis, $egProbe[$egFrom].read)
                    }
                    else {
                        Write-Host ("REJECT egress-degrade-target-down ($id) exit 4 - 候选站 {0} 与降级目标 B **都**探针未通过 ⇒ fail-closed（边界 (iv)：**不**找第三候选）；probe={1} / probeB={2}" -f `
                            $egFrom, $egProbe[$egFrom].read, $egProbe['B'].read)
                        return 4
                    }
                }
                else {
                    # 首选站**就是 B** ⇒ 无处可降（**不**改站、**不**报错退出 —— 照现状失败）
                    $egReason = 'probe-failed-already-B'
                    Write-Host "EGRESS_DEGRADE: none (chosen=B) reason=probe-failed-already-B - 首选站即 B 且探针未通过 ⇒ 无处可降（照现状失败）"
                }
                $egressDegrade = New-EgressDegrade -Alias $m -From $egFrom -To 'B' -BaseBasis $egBaseBasis `
                                                   -Reason $egReason -Probe $egProbe[$egFrom].read
            }
            # ⚠ 计数记**实际派发站**（降级后 = B）：否则"用得少在前"的均衡依据会被记到**没被用的**那站。
            $null = Write-EgressStationPick -Station $station
            $egressPick = New-EgressPick -Alias $m -RouteStation $reqSt -Chosen $station `
                                         -Candidates @($cand) -Basis $pickBasis
            Write-Host ("EGRESS_PICK: {0} route_station={1} -> station={2} candidates={3} basis={4}" -f `
                $m, $reqSt, $station, (@($cand) -join ','), $pickBasis)
        }
    }
    Write-Host "CLI=$effectiveCli route_station=$station"
    if ($effectiveCli -eq 'claude') {
        # O-124 候选① (2026-09-30): **把"请求的站"传下去**。批行的 `station=A|B|C` 由批量侧换成 host 串、
        #   经 `--remotehost` 落到本函数的 `-hostName`（见入口 `Invoke-Task … -hostName $RemoteHost`），
        #   而**原实现把这一路整个丢弃** ⇒ claude 通道只认 route 的 station，而 `model: claude`（卡的
        #   自然写法）解析出的 `station` **本就是空** ⇒ `$stPref` 恒空 ⇒ local 档三行 `station=A/B/C`
        #   **全落第一站**（实测 `_batch/20260930145623`：三份 `.agent-run.json` 均 `station:A/main`），
        #   且出网档的 pin 也被静默忽略（那批实测三次全在**主控本地**跑，`model` = 云端型号）。
        #   ⚠ 反查不到（''）= 不可判 ⇒ 如实回落（不猜站）；route 自己声明了站时**以 route 为准**（见下）。
        $pinSt = Get-StationLetterFromHost $hostName
        return Invoke-Task-Claude -proj $proj -card $card -model $m -sensitive $sens -attach $attach -complexity $complexity -taskType $taskType -PreferredStation $pinSt -GuardSink $d7t
    }
    elseif ($effectiveCli -ne 'opencode') {
        Write-Host "REJECT unknown-cli ($effectiveCli) - only opencode|claude supported"
        return 2
    }
    if (-not $hostName) { $hostName = Get-TargetHost $station }
    else {
        # 2026-09-23 (O-28 RC①): **让站覆盖完整**。dispatch 传给 task 的站覆盖参数是 `-RemoteHost`
        #   (见 `Invoke-Task -hostName $RemoteHost`), 而顶层 `-HostName` 对 task **无效** —— 这是个
        #   易踩的双参数陷阱。旧实现只让 `$hostName` 变、`$station` 不变 ⇒ **半覆盖**:
        #   同步/执行去了 A 站, 而 slot-gate / 记账 / 显示仍按 route 的站 ⇒ 三站并发时
        #   "三张卡被当成同站" ⇒ 撞 per-(proj,站) 锁(实测 LOCK_HELD 同一 owner)。
        #   此处由 hostName 反推 station, 使覆盖自洽。
        # ⚠ O-124 候选① (2026-09-30): 反查改用**唯一**实现点 `Get-StationLetterFromHost`（原为就地一份
        #   `foreach` 循环；claude 通道也要同一反查 ⇒ 不抄第二份）。**语义不变**：反查不到 ⇒ 保持原 `$station`。
        $revSt = Get-StationLetterFromHost $hostName
        if ($revSt) { $station = $revSt }
    }

    # 6.4 complexity routing: CLI --complexity/--task-type > card front-matter > default(reason)
    $cx = if ($complexity) { $complexity } else { if ($fm['complexity']) { $fm['complexity'] } else { 'auto' } }
    $tt = if ($taskType) { $taskType } else { if ($fm['task-type']) { $fm['task-type'] } else { '' } }

    # radical fix B (order): station-ready MUST run before profile resolve so the real
    #   engine n_ctx is known -> profile.context clamped to min(intent, engine ctx).
    #   This kills the engine-ctx < request 400 deadlock at its source.
    # 2026-09-23 (ruling A): **station-ready gated by channel** -- probe the engine face ONLY
    #   when the resolved backend does NOT egress (i.e. it IS a local in-cluster engine).
    #   Why: the engine-face probes (/v1/models, /props n_ctx, chat round-trip) are IRRELEVANT
    #   to egress channels (openrouter/*); yet this gate was unconditional, so the three
    #   egress tiers (lightning/ultra/free-1m, re-pointed to station-side openrouter on
    #   2026-09-21 precisely so they need NO local engine) were locked behind an engine.
    #   Asymmetry: the `claude` fallback channel is also egress + zero-engine and it works,
    #   because it branches BEFORE this gate. Judgement criterion = BACKEND PROPERTY
    #   (Get-BackendEgress, W1a 2026-09-21), NOT a mode-string prefix.
    #   Semantics retained: local/* MUST still pass this gate (exit 10 unchanged).
    $baseAliasE = ($m -split '/')[-1]
    $readyInfo = $null
    if (Get-BackendEgress $id) {
        Write-Host "STATION_READY_SKIPPED: egress backend ($id) - engine-face probes not applicable (ruling A 2026-09-23)"
    }
    else {
        try { $readyInfo = Invoke-StationReady -HostName $hostName -Alias $baseAliasE }
        catch { Write-Host "STATION_NOT_READY: $($_.Exception.Message)"; return 10 }
    }
    $engineCtx = if ($readyInfo -and $readyInfo['engine_ctx']) { [int]$readyInfo['engine_ctx'] } else { 0 }

    # O-25 P1: slot gate AFTER station-ready (engine port known), BEFORE sync/run dispatch.
    # Criteria O-08/F1: dispatch must NOT silently queue behind an occupied engine. Default reject-if-busy
    # (exit 24, clear semantics for orchestrator to redirect); --slot-allow-busy overrides.
    # Only gates in-cluster llama engines (local/*); egress (opencode/*) has no /slots -> skip.
    # na (SLOT_NA or probe failure) always allow - probe is observability, never a hard gate on infra flake.
    if ($id -like 'local/*') {
        $port = 0
        if ($readyInfo -and $readyInfo['raw'] -match 'STATION_READY port=(\d+)') { $port = [int]$Matches[1] }
        if ($port -gt 0) {
            $sg = Invoke-SlotGate -HostName $hostName -Port $port
            $slotGate.gated = $true
            $slotGate.total = $sg['slot_total']
            $slotGate.busy  = $sg['slot_busy']
            $slotGate.queue = $sg['slot_queue']
            if ($sg['na']) {
                $slotGate.action = 'na'
                Write-Host "SLOT-GATE: na (no /slots or probe fail), allow"
            }
            elseif ($sg['slot_busy'] -ge $sg['slot_total'] -or $sg['slot_queue'] -gt 0) {
                if ($SlotAllowBusy) {
                    $slotGate.action = 'allow-busy'
                    Write-Host "SLOT-GATE: total=$($sg['slot_total']) busy=$($sg['slot_busy']) queue=$($sg['slot_queue']) - busy, but --slot-allow-busy, allow"
                }
                else {
                    $slotGate.action = 'reject'
                    Write-Host "SLOT-GATE: total=$($sg['slot_total']) busy=$($sg['slot_busy']) queue=$($sg['slot_queue']) - busy, reject dispatch (use --slot-allow-busy to override) [exit 24]"
                    return 24
                }
            }
            else {
                $slotGate.action = 'allow'
                Write-Host "SLOT-GATE: total=$($sg['slot_total']) busy=$($sg['slot_busy']) queue=$($sg['slot_queue']) - idle, allow"
            }
        }
        else {
            $slotGate.action = 'na'
            Write-Host "SLOT-GATE: na (engine port unknown)"
        }
    }
    else {
        $slotGate.action = 'egress'
        Write-Host "SLOT-GATE: skip (egress $id)"
    }

    # D7-P3-1 / O-190：本地引擎派发前采「站↔已加载」快照（PERM-4 事实；失败 status=unknown）
    $loadedSnapshot = $null
    if ($id -like 'local/*' -and $port -gt 0) {
        $loadedSnapshot = Get-LoadedSnapshot -Station $station -HostName $hostName -Port $port
        Write-Host ("LOADED-SNAPSHOT: station=" + $station + " status=" + $loadedSnapshot['status'] +
                    " models=" + @($loadedSnapshot['models']).Count)
    }

    $prof = Resolve-Profile -model $m -complexity $cx -taskType $tt -EngineCtx $engineCtx
    $profTxt = "profile=$($prof.profile) ctx=$($prof.context) max_out=$($prof.max_output) thinking=$($prof.thinking) template=$($prof.template) reasoning=$($prof.reasoning_format) flavor=$($prof.flavor) ($($prof.source))"
    Write-Host "PROFILE: $profTxt"
    if ($engineCtx -gt 0) { Write-Host "ENGINE_CTX=$engineCtx (ctx clamped to engine truth)" }
    # L1 hint (only log, NEVER auto-unload/reload - GTT mutually exclusive, avoid disrupting loaded instance):
    if ($prof.flavor -eq 'nothink' -or $prof.flavor -eq 'long') { Write-Host "PROFILE-L1-HINT: flavor=$($prof.flavor) - requires instance with matching CTX/template; verify loaded instance or reload manually" }

    # O-25 P0-① (criteria-3): dispatch-time budget estimate - prefill+decode phases x fudge, vs hard timeout_s.
    # HIT only from bench table; MISS prints no fabricated number (no-bench discipline).
    $est = Get-ThroughputEstimate -modelId $id -maxOutput $prof.max_output -context $prof.context
    if ($est.hit) {
        Write-Host ("ESTIMATE: model=$id prefill_sec={0:N0} decode_sec={1:N0} est_total_s={2:N0} (bench={3})" -f $est.prefill, $est.decode, $est.total, $est.src)
        if ($est.total -gt $timeout) {
            Write-Host ("TIMEOUT-WARN: est_total_s={0:N0} > timeout_s={1} (x{2:N1}) - first run likely killed; raise timeout_s/continue-timeout-s or lower complexity/max_output" -f $est.total, $timeout, ($est.total / $timeout))
        }
    }
    elseif ($est.na) {
        # O-39: 出网档 —— **按设计不提供预估**（不编造数字）。显式说明以免被误读成"机制坏了"。
        Write-Host "ESTIMATE: model=$id egress - N/A by design (provider-side latency; no local prefill/decode) [O-39]"
    }
    else {
        # O-39: 这是**另一种** MISS —— **本地档但缺基准行** ⇒ 是**真缺口**（该补 $TpBench），
        #   与上面"出网档不适用"**不是一回事**。分开报，后者才不会藏在前者背后。
        Write-Host "ESTIMATE: model=$id no-bench (MISS) - local model missing bench row => should add `$TpBench entry [O-39]"
    }

    # TODO-2 pre-flight (2026-09-07): fail fast on unwritable agent-out BEFORE station-ready/sync/run.
    # Route+profile dry-run above already printed; now verify the local collect destination.
    if (-not (Assert-AgentOutWritable -projRoot $projRoot)) {
        Write-Host "ABORT: agent-out not writable (exit 12) - fix Settings > Permission & Approval > Custom Configuration"
        return 12
    }

    # O-19: station env-ready gate (discover engine port + inject local provider baseURL BEFORE dispatch)
    # (already run above as part of radical fix B - engine ctx discovery)

    # O-62/C1 (2026-09-25): **主路也参与控制台侧租约**（跨通道闭环）。
    #   为什么需要: T1 的站上锁只覆盖 **opencode×opencode**；而**备路 stage 时不取任何站上锁**
    #   ⇒ 备路的 `rm -rf $W/.attach` 仍能在主路的执行相里删掉主路的附件 ⇒ **跨通道**危险序① 可达。
    #   模式按**危险面**（有附件 ∨ golden）⇒ 排他；否则 **共享** ⇒ 与另一条良性只读派发互不阻塞
    #   （"6 并发那种只读·无附件"的形状**不受影响**）。
    #   ⚠ 必须在**第一次 staging 写入之前**取（此处即 sync 之前）。
    #   `$g`/`$goldenActive` 为此刻意**上移**到这里（原来在 §4c 附近）—— 免得为租约另立第二份判据。
    $g = $fm['accept-golden']
    $goldenActive = [bool]($g.source -and $g.cmd)
    $leaseKey = $(if ($station) { "st-$station" } else { 'local' }) + "/$proj"
    $leaseX = (($attach.Count -gt 0) -or $goldenActive)
    $leaseMain = Enter-WorkspaceLease -Key $leaseKey -Exclusive $leaseX -Why 'main-opencode'
    if (-not $leaseMain) {
        $modeTxt = $(if ($leaseX) { 'exclusive' } else { 'shared' })
        # ★ O-78① (2026-09-26): 原文案写死「已有**排他**派发在跑」⇒ **实测会说错持有者**
        #   （3 个 shared 在跑时也这么报）。⇒ 改为"已有派发持有租约"，并**另起一行报实际持有者**
        #   （`Format-WorkspaceLeaseHolder`；读不到就明说不可得，不猜）。
        Write-Host "REJECT main-workspace-busy (exit 3) - $leaseKey 上已有派发持有租约（本 run 想取 $modeTxt）(O-62/C1)"
        Write-Host "  HOLDER: $(Format-WorkspaceLeaseHolder $leaseKey)"
        return 3
    }
    Write-Host "LEASE_ACQUIRED: main $leaseKey ($(if ($leaseX) { 'exclusive' } else { 'shared' }))"

    # 3) sync source subset (never overwrite out/); target station is B (memory master) ws root
    Write-Host "TASK sync source -> $proj (model=$id station=$station sens=$sens readonly=$readonly)"
    try { Invoke-Workspace -proj $proj -act 'sync' -type $type -Station $station | Out-Null }
    catch {
        $msg = $_.Exception.Message
        if ($msg -like 'NETFAIL*') { Write-Host "sync network failure: $msg"; return 5 }   # P2-2: DESIGN §8
        Write-Host "sync failed: $msg"; return 6
    }

    # 3b) attachments (O-01): scp each attachment -> workspace .attach/ (only-if-local isolates console reads;
    #      .attach/ excluded from sync so it stays one-way in; agent reads by relative path in prompt refs)
    $attachNames = @()
    # ADR-0007 缺口 5: 附件身份 —— 除名字外还记**源路径**与**种类**(file/dir), 供 run.json 落
    #   每件摘要(kind 在该 .ps1 内是已知的; 从远端清单反推种类会多一个推断点)。
    $attachSrc = @{}; $attachKind = @{}
    # remote .attach/ reset —— **无条件**(含"本次无附件"的情形)! 2026-09-18 实测发现: 原实现只在
    #   `$attach.Count -gt 0` 时才重建 ⇒ **无附件的派发会留着上一次的附件**(agent 可 `ls`/读到, 且
    #   `attach-manifest` 会把外来文件算进本次 run —— 实测两次无附件 run 都报 `ATTACH_MANIFEST_LINES=3`)。
    #   代价: 无附件派发多一次 ssh(reset) —— 正确性优先, 且该 reset 必须在 scp 之前。
    # ★★ O-68/D2-D3 (2026-09-25) —— **取代** O-57-A 的"无条件 reset"。
    # 为什么取代: O-57-A 的 reset 是**无条件破坏性删除**，且**在远端 flock 之外**（本 body 早于主 run body）
    #   而站上 flock 对 `readonly` 取 **`-s`（共享）** ⇒ **同站同 proj 并存时，后起 run 会删掉先起 run
    #   正在用的件**（O-68）。⚠ 且"移进锁内"**挡不住** —— 共享持有者之间仍互删。
    # ⇒ 治本 = **D4 的 per-run 命名**（名字层就不重叠）⇒ 于是"上次残留"**在名字层不存在** ⇒
    #   **不再需要那个破坏性 reset**（O-57 / O-22 一并从根上消失）。
    # ⚠ 但**移除 reset 必须与"加 GC"成对** —— 否则 `out/` 会**永久累积**（"登记无出口⇒腐化"）。
    # GC 形状: **纯按龄**（`-mtime +7`），**不含任何无条件删除** ⇒ 对"在跑的 run"**结构上不可能误删**。
    #   7 天的依据: 本工具最长 `timeout_s` = 1800s ⇒ 7 天 = **300× 裕度**。
    #   同时覆盖**旧的无后缀名**（D4 后已无生产者/消费者 ⇒ 也是死件，按同一时间窗自然清掉）。
    #   从 **EV_FILES 真值**派生 ⇒ 不手写第二份枚举。
    $evGcCmd = (($Script:EV_FILES | ForEach-Object {
        'find "$W/out" -maxdepth 1 -type f \( -name ''' + $_.name + ''' -o -name ''' + $_.name + '.*'' \) -mtime +7 -delete 2>/dev/null || true'
    }) -join "`n")
    # ★★ O-68/D2 **已落地（2026-09-25）—— O-57-A 的"无条件 reset"已移除**。
    #   为什么可以移除: D4（per-run 改名）已落地 ⇒ "上一次 run 的残留"在**名字层**就不存在
    #     （collect 只按**本 run** `$evSuf` 构造的名字拉回）⇒ reset 无必要。
    #   ⇒ 由此 **O-57 / O-22 从根上消失**（二者同根: 跨 run 残留被当本次证据）。
    #   ⚠ **不要把它加回来**: 它是**破坏性删除且在 flock 之外**，而站上 flock 对 `readonly` 取 `-s`（共享）
    #     ⇒ 同站同 proj 并存时会**删掉先起 run 正在用的件**（O-68 的原始缺陷）。清理职责**只归 D3 的按龄 GC**
    #     （`-mtime +7` ⇒ 结构上不可能误删活件）。夹具 `o68` 段把这个不变量钉住。
    # ── O-59 / T1 (2026-09-25): **staging 中转目录（run 级私有）** ──────────────────────────────
    # 为什么要有它: 附件的 reset+scp 与 golden 的注入原都在**远端 flock 之外**, 而 `readonly:true`
    #   的锁是 **shared** ⇒ 同站同 proj 并发两跑会**互删/互灌 `.attach/`**。**先验红(实测)**: 两跑各带
    #   1 件, 却都 `ATTACH_MANIFEST_LINES=2`、agent 都列出**对方**的件(见 DEV-LOG §27.11-G)。
    # ⇒ 改为: 先落 **私有中转**(`/tmp/agent-stage-<RUN_TOKEN>`, 与 `$W` 零接触 —— 故**不需要**锁),
    #   再由 run body **在锁内**落到 `$W`。见 body 里的「O-59/T1 落盘段」。
    # ⚠ 用 `$Script:RUN_TOKEN` 而非 `$ts`: 后者在**本段之后**才赋值(见 `$ts = …` 那行), 且 RUN_TOKEN
    #   本就是 per-invocation 唯一(Guid) ⇒ 并发下必然不撞。
    # ★★ `O-156` 丙（2026-10-08）：**每次取中转目录都新开一个**（带进程内序号）。
#   依据（实测 · run `202610080335059288`）：同一次进程里发生了**第二次** dispatch 的 `attach-reset`
#   （`RESET_PRE pre=attach,golden.tgz,` ⇒ 它把**第一次刚 scp 上去的件**清掉，body 随即读不到）。
#   ⚠ 旧值只带 `RUN_TOKEN`，而 `RUN_TOKEN` **同进程内不变** ⇒ 两次拿到**同一个目录** ⇒ 必被误清。
#   ⇒ 改为带序号：第二次只会清**它自己那个空目录**，首次暂存件存活。★ 残留由既有按龄 GC 兜底
#     （`find /tmp -maxdepth 1 -name 'agent-stage-*' -mtime +7` ⇒ 名字前缀未变 ⇒ 仍被覆盖 ✓）。
# ★★ 丙（带序号）**已实测【无效】⇒ 本处已回退**（2026-10-08 · run `202610080351069996`）：
#   加序号后**第二次 `RESET_DONE` 仍打印同一个目录** ⇒ 序号没变 ⇒ **说明 `$stage` 赋值段只跑一次**
#   ⇒ 真因不是"两次 Invoke-Task"，而是**同一份远端脚本体被【执行了两次】** ⇒ 序号改不了它。
#   ⇒ 已回退为原值；修法改走**甲（只建不清）**，见下面 attach-reset 段。
    $stage = "/tmp/agent-stage-$($Script:RUN_TOKEN)"
    $body = @"
set -eu
# O-59/T1: 脚本**自删** —— 名字带 per-run 身份后不再互相覆盖 ⇒ 会**累积**(实测三站各 0/4/0 个)。
#   ``trap … EXIT`` 覆盖早退路径(``set -e`` 触发时也删)。旧固定名是"被覆盖"所以不累积, 别退回那种写法。
trap 'rm -f "`$0"' EXIT
W="$Script:WORKSPACE_ROOT/$proj"
STAGE="$stage"
# ADR-0007 缺口 5 实测发现(2026-09-18): ``.attach/`` **从不回收** —— 站上实测残留着 09-05/09-12 五次派发的
#   附件(fileA.md/fileB.txt/inbox.txt/_o11_src.txt/_o26_src.txt + docs/emptydir/), 与 IMPLEMENTATION
#   "``.attach/`` 生命周期=单次 task(结束即回收)" 的声明**正相反**。后果有二: ①**污染本次附件摘要**
#   (上一轮的旧文件混进本次 digest ⇒ 摘要看着正常但内容不是本次注入的); ②agent 可能读到残留件。
#   ⇒ 改为**派发前清空**(等价于所声明的语义, 且不必依赖"collect 回收"那一步)。
# O-59/T1 (2026-09-25): **这里不再碰 ``$W/.attach``** —— 共享锁下两跑会互删(先验红见 DEV-LOG §27.11-G)。
#   改为只备**本 run 私有**的中转目录;``.attach`` 的"重置 + 落件"移到 **run body 的锁内**(见 body 内 O-59/T1 段)。
# O-156 甲（2026-10-08）已验绿（run 202610080400573603）；`RESET_PRE` 诊断已撤。
# ★★ `O-156` 甲（2026-10-08）：**只建不清**。理由与本仓 `O-68/D2` **同源** —— 中转目录名本身
#   per-run 唯一 ⇒ "上一次 run 的残留"**在名字层不存在**；且实测**同一份脚本体会被执行两次**
#   （第二次的 `RESET_PRE` 里能看到刚 scp 上去的 attach 与 golden.tgz）⇒ ★ 一旦清，就把
#   本次暂存件误删 ⇒ body 随即读不到（三症状）。⚠ **不要加回删除那一步**。
#   残留由既有按龄 GC（`-mtime +7`）兜底 —— 见本段上方注释。
mkdir -p "$stage/attach"
# O-156: `RESET_DONE` 诊断已撤（甲′ 验绿后再撤，见上）。
# ★★ O-68/D3 (2026-09-25): 暂存件**按龄 GC**（**新增**，与 O-57-A 的 reset 并存 —— 见下）。
#   用途: 防"per-run 件"（以及旧的无后缀死件）**永久累积**（"登记无出口⇒腐化"）。
#   形状: **只按龄**（``-mtime +7``）⇒ **没有**"删除活件"这种可能；裕度理由见上面 `` `$evGcCmd `` 定义处。
#   ⚠⚠ **不许去掉那个转义反引号**（`O-154` · 2026-10-07 实测）：本 here-string 是**双引号**的 ⇒ 未转义的
#     `$evGcCmd` 会被 PowerShell **插值** ⇒ 12 行 GC 块被注入**注释行中间** ⇒ 逃逸用的成对反引号被拆开、
#     落一个**游离反引号**在真实命令行上 ⇒ 站上 ``bash`` 报 `行 66: 未预期的 EOF`（匹配一个游离反引号）
#     ⇒ ★ **整脚本零执行**（`mkdir -p $STAGE/attach` 与两处按龄 GC 全不跑；调用点原先 `| Out-Null` ⇒ **无声**）。
#   ⚠ 本 body 仍是**每次派发最早的远端写入点** ⇒ 放这里可保证"不会删掉本次 run 自己刚写的件"。
$evGcCmd
# ★★ O-72 (2026-09-25): **站上脚本副本**的按龄清（与上面那条同族、同位置 = 派发前段）。
#   对象: 主 run body 的副本 ``/tmp/agent-cli-task-<ts>.sh``（名字**已是 per-run** ⇒ 不互踩, 但**无出口**）。
#   实测（2026-09-25）: B 站 **101 个** · A 站 10 · C 站 12 ⇒ "登记无出口 ⇒ 腐化"。
#   ⚠ **为什么不给主 body 也加 ``trap 'rm -f "$0"'``**（T1 那两个中转脚本正是那么做的）:
#     主 body 走 ``Invoke-RemoteScript``，而该函数**带网络级重试**（同一路径**再 ``bash`` 一次**）
#     ⇒ 自删会把"远端其实已跑完、只是网络抖了一下"变成
#       ``bash: /tmp/agent-cli-task-xxx.sh: 没有那个文件或目录``(127) = **把成功判成失败**。
#     ⇒ 按龄清是**不会误伤**的那条路（最长 ``timeout_s=1800s`` ⇒ 7 天 = **300×** 裕度, 与 D3 同依据）。
find /tmp -maxdepth 1 -name 'agent-cli-task-*.sh' -mtime +7 -delete 2>/dev/null || true
# ★★ O-76 (2026-09-25): **私有中转目录**的按龄清（同族、同位置；与上面两条共用"只按龄"这条判据）。
#   对象: ``/tmp/agent-stage-<RUN_TOKEN>`` —— 私有中转（附件/golden 的落点；正常路径由锁内 ``rm -rf "$STAGE"`` 删）。
#   实测泄漏面（一手）: B 站抓到 2 个残留 —— ``agent-stage-fd612392…``（含 ``attach/`` + ``golden.tgz``，
#     = **O-71 那次 aborted 派发**）与 ``agent-stage-46e4996f…``（含 ``attach/``）。
#     为什么现成两道清理都盖不住: ① O-59/T1 的清理在 **body 内**（派发在 body 之前就死了 ⇒ 走不到）；
#     ② O-46 的失败清理要求"**归档成功**"（此时 runDir 都还没建）⇒ **"scp 了中转件、却在 body 之前死掉"**无人管。
#   ⚠ **只按龄、禁通配删**: ``-mtime +7`` 对"在飞的"结构上不可能命中（最长 ``timeout_s=1800s`` ⇒ 300× 裕度，与 D3 同依据）；
#     绝**不可**写成"删所有 ``agent-stage-*``" —— 那会**误删并发 run 的中转**（O-59/T1 已为此立过纪律）。
#   ⚠ 用 ``-exec rm -rf {} +`` 而**不是** ``-delete``: 目录**非空**时 ``-delete`` 会失败（``-delete`` 只适合空目录/文件）。
find /tmp -maxdepth 1 -type d -name 'agent-stage-*' -mtime +7 -exec rm -rf {} + 2>/dev/null || true
# ★★ O-68/D2 **已落地（2026-09-25）: 此处原为 O-57-A 的"无条件清"，现已移除**。
#   为什么可以移除: D4 已给所有暂存件加了 per-run 后缀 ⇒ "上一次 run 的残留"在**名字层**不存在
#     （collect 只按**本 run** 的名字拉回）⇒ 无需在派发前破坏性删除。
#   ⚠ **不要加回来**: 它**无条件删固定名**、且在 flock **之外**，而站上 flock 对 ``readonly`` 取 ``-s``（共享）
#     ⇒ 同站同 proj 并存时会**删掉先起 run 正在用的件**（= O-68 的原始缺陷）。
#   ⇒ 清理职责**只归上面那条按龄 GC**（``-mtime +7`` ⇒ 结构上不可能误删活件）。
"@
    # ★ O-68/D2-D3: 上面那段 **GC 清单**由 `$Script:EV_FILES` 真值**派生**（`$W` 用单引号拼出 ⇒ 由 bash
    #   展开，PS 不碰它）。**禁**在此处手写第二份名单 —— 两份枚举漂移正是本仓头号失败形态。
    # ⚠ 与 O-57-A 的**关键区别**: 那时是"**无条件删固定名**"（共享锁下会删掉**别人的活件** = O-68）；
    #   现在是"**只按龄删**（`-mtime +7`）" ⇒ **结构上不可能**误删活件。
    # ⚠⚠ **W2 实测根因 (2026-09-22): 这一行曾漏 `| Out-Null`, 是"进程 rc 恒为 0"的来源** ——
    #   `Invoke-RemoteScript` 返回 int rc(成功=0), 而本行是**裸调用** ⇒ 该 0 落进 `Invoke-Task` 的
    #   **管道**(= 函数返回值集合), 于是调用方拿到 `$code = @(0, <真 rc>)`, 而 `exit $数组` ⇒ **进程 rc=0**。
    #   为什么它比别的裸调用更要命: **每次派发都跑这一行**(09-18 缺口 5 把 `.attach/` 清理改成**无条件** reset),
    #   所以**任何走过此处之后的失败**都被抹成 0(实测: 不带 AUTO_FALLBACK 的普通超时 run 也是 `exit=6` / `rc=0`)。
    #   归零纪律 09-18 清点时只覆盖了 cmdlet(`Copy-Item`/`Move-Item`/`Remove-Item`/`Add-Content`),
    #   **漏了自定义函数的返回值** ⇒ 这次补上; 并加出口守卫 `Resolve-ExitCode`(结构性, 见其注)。
    # ⚠ O-59/T1 (2026-09-25) **实测踩到的并发缺陷**: 本脚本内容现在是 **per-run** 的(含各自的 `$STAGE`),
    #   而远端落点是**固定名** `/tmp/agent-cli-attach-reset.sh` ⇒ 同站并发时 B 会**覆盖** A 的脚本,
    #   A 执行到的是 B 的版本 ⇒ 建出 **B 的** stage 目录 ⇒ A 自己的 `$STAGE/attach` 从不存在
    #   ⇒ `scp: dest open "/tmp/agent-stage-<A-token>/attach/": No such file or directory`(实测)。
    #   ⇒ **名字必须带 per-invocation 身份**(与本仓 F-1/F-2/F-14/O-31 同一族:"固定远端名 + 并发"必互踩)。
    $attachResetRc = Invoke-RemoteScript -HostName $hostName -ScriptBody $body -LocalName "agent-cli-attach-reset-$($Script:RUN_TOKEN).sh"
    if ($attachResetRc -ne 0) {
        # ★★ O-154（2026-10-07）：**不许静默** —— 这段脚本一坏，`rm -rf $STAGE && mkdir -p $STAGE/attach`
        #   与两处按龄 GC **全部不执行**；而调用点原先 `| Out-Null` ⇒ 失败**无声**（实测：2026-10-07 派发时
        #   bash 已报 `行 66: 未预期的 EOF`，派发却仍 `TASK_RC=0`）。★ 该失败正是上一条注释记着的那个
        #   `scp: dest open "…/attach/": No such file or directory` 的**新根因**。
        #   ⚠ **只报不改行为**：本步是"前置准备"、不是判据 ⇒ 不 fail-closed（否则一次脚本坏就挡掉所有派发）。
        Write-Host ("ATTACH_RESET_FAIL: 站上中转准备脚本 rc=$attachResetRc（station=$hostName）" +
                    " ⇒ `$STAGE/attach 未建 + 按龄 GC 未跑（带附件的派发会 scp 失败）")
    }
    if ($attach.Count -gt 0) {
        foreach ($a in $attach) {
            if (-not (Test-Path $a)) { Write-Host "attach missing (skip): $a"; continue }
            $isDir = Test-Path $a -PathType Container   # dir -> scp -r recursion (O-01 dfile)
            $name = Split-Path $a -Leaf
            if ($isDir) {
                # scp -r 不复制空目录 -> 预建远端同名目录兜底 (O-01 edge)
                # O-59/T1: 兜底目录建在**私有中转**里（`cp -a "$STAGE/attach/."` 会连空目录一起带过去）；
                #   若仍建在 `$W/.attach/` 就等于又把共享面从锁外碰了一次。
                $bodyDir = @"
set -eu
# O-59/T1: 同上, 自删(名字已带 per-run 身份 ⇒ 不覆盖但会累积)
trap 'rm -f "`$0"' EXIT
STAGE="$stage"
mkdir -p "`$STAGE/attach/$name"
"@
                Invoke-RemoteScript -HostName $hostName -ScriptBody $bodyDir -LocalName "agent-cli-attach-mkdir-dir-$($Script:RUN_TOKEN).sh" | Out-Null
                scp -q -r -o BatchMode=yes -o ConnectTimeout=10 $a "${hostName}:$stage/attach/" 2>$null
            }
            else {
                scp -q -o BatchMode=yes -o ConnectTimeout=10 $a "${hostName}:$stage/attach/" 2>$null
            }
            if ($LASTEXITCODE -ne 0) { Write-Host "NETFAIL: attach scp failed: $a"; return 5 }
            $attachNames += $name
            $attachKind[$name] = if ($isDir) { 'dir' } else { 'file' }
            $srcAbs = $a
            try { $srcAbs = (Resolve-Path -LiteralPath $a -EA Stop).Path } catch { }
            $attachSrc[$name] = $srcAbs
            Write-Host "ATTACH_OK: $a -> workspace $proj/.attach/$name"
        }
    }

    # 4) prompt + M1 hash (inv 5: Model-visible means logged)
    #    P1b: card BODY (clean-room spec) is transmitted with the task line.
    #    P1a: sanitized gate scrubs on console BEFORE hashing/encoding (inv 2).
    $promptFull = "[proj:$proj]`n$($fm['task'])"
    if ($fm['body']) { $promptFull += "`n`n" + $fm['body'] }
    if ($attachNames.Count -gt 0) {
        $promptFull += "`n`n[attachments in workspace .attach/]: " + ($attachNames -join ', ')
        $promptFull += "`n(" + ((Split-Path $attachNames[0] -Leaf)) + " 等附件已在工作区 .attach/ 目录，按需读取)"
    }
    # L3 prompt deformation (6.4): reasoning/short profiles add "think terse" tail so agent
    # does not blow the thinking budget (实测: 思考无限在短题负收益 / 空响应 - see ledger 2026-09-06).
    if ($prof.thinking -eq 'ON' -and $prof.profile -in @('short','reason')) {
        $promptFull += "`n`n(高效应答: 请尽量精简思考, 直接给出关键步骤与最终结论)"
    }
    if ($sens -eq 'sanitized') {
        # 2026-09-21 (裁定 §5-1): **先过"不可安全抹除"判据** —— 命中即**拒发**(fail-closed),
        #   绝不"抹掉继续"(那会把一张本该被作者修掉的卡伪装成正常卡)。
        $scrubBlock = Get-ScrubBlockReason $promptFull
        if ($scrubBlock) { Write-Host "REJECT $scrubBlock exit 4 - 卡内含不可安全抹除项 ⇒ fail-closed(不改卡不出网)"; return 4 }
        Write-Host 'SANITIZED gate: scrubbing prompt before it leaves console (P1a)'
        $promptFull = Invoke-Scrubber $promptFull
    }
    $promptSha = Get-Sha256Text $promptFull
    $promptB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($promptFull))
    # D170 (ADR-0013 D6-6 #3): worker-side gate - OPT-IN, default off => zero change.
    #   Rules are DATA generated from the single source Get-ScrubRules (no second definition).
    $workerGateOn = if ($env:AGENT_WORKER_GATE -eq '1') { '1' } else { '0' }
    $workerGateSrc = Join-Path $Script:REPO_ROOT 'ops\station-bin\_worker_gate.sh'
    $workerGateB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(
        ([System.IO.File]::ReadAllText($workerGateSrc) -replace "`r`n", "`n")))
    # D170 DEV1: rules must end with LF -- a final line without LF makes `while read` skip it
    #   entirely (fail-open). The gate also uses `|| [ -n "$name" ]` as a second guard.
    $gateRules = (@(Get-ScrubRules | Where-Object { $_.block } | ForEach-Object { "$($_.name)`t$($_.re)" }) -join "`n") + "`n"
    $gateRulesB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($gateRules))
    $gateSens = [string]$sens
    $gateEgress = if (Get-BackendEgress $id) { '1' } else { '0' }

    # 4b) accept criteria (A14): executable verification gate run remotely after agent completes
    $accept = @($fm['accept'])
    if ($accept.Count -gt 0 -and $accept[0]) { $accept = @($accept | Where-Object { $_.Trim() }) } else { $accept = @() }
    $acceptB64 = ''
    if ($accept.Count -gt 0) { $acceptB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($accept -join "`n"))) }
    # O-167 (2026-10-23): 卡声明产物路径（陈旧件判据的唯一路径来源；主路/备路共用）。
    $productPaths = @(Get-DeclaredProductPaths $fm['evidence-manifest']['subjects'])
    $productB64 = if ($productPaths.Count -gt 0) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((($productPaths | ForEach-Object { "$([int]$_.glob)`t$($_.src)`t$($_.path)" }) -join "`n"))) } else { '' }

    # 5) fused remote script: orphan->flock->state->opencode(stdin)->state->output (R14)
    $W = "$Script:WORKSPACE_ROOT/$proj"
    $tsOutRoot = Join-Path $projRoot 'agent-out'
    # O-63 (2026-09-25): ts 改由**原子抢占**取得 —— 取代 O-28 RC② 的 `while (Test-Path …) { 递增 }`。
    #   为什么换: 那是 **check-then-act**，两个并发进程会**同时**判"不存在"而取到同一 ts（实测两进程同 ts ⇒
    #   同 runDir ⇒ 证据面混 + 一方 rc=7）。`Get-UniqueRunStamp` 用 `New-Item` **不带 -Force** 做 create-or-fail。
    #   形状仍是 **18 位数字**（scrubber 的长度判据与全仓引用依赖它）。
    $ts = Get-UniqueRunStamp -ProjOutRoot $tsOutRoot
    if (-not $ts) { Write-Host "ABORT: 无法取得唯一 run 时间戳(exit 13)"; return 13 }
    # ⚠ O-71 (2026-09-25): **形状校验** —— `$ts` 必须是**单个 18 位字符串**。
    #   为什么非判不可: 本机 profile 把 `Remove-Item` 别名到一个"每次调用吐一个 `$null`"的包装器
    #   ⇒ 任何未 `| Out-Null` 的调用都会把上游函数的**返回值**变成 `@($null, <ts>)`。数组一旦流到这里,
    #   下游是**静默畸形**而非报错: `"agent-cli-task-$ts.sh"` 里多一个空格 ⇒ 远端 `bash` 把它拆成两个词
    #   ⇒ `bash: /tmp/agent-cli-task-: 没有那个文件或目录` + `exit 255`（**报错点离病因很远**, 23:23 实测）。
    #   源头已全部补 `| Out-Null`（见 `Get-UniqueRunStamp` 尾注）; 此处再 fail-closed 一道:
    #   **绝不"取数组最后一个元素接着跑"** —— 那是把"污染"当"一个更长的 ts", 属本仓禁的静默降级。
    if ($ts -is [array]) { Write-Host "ABORT: ts 形状异常(数组, 疑似环境层 Remove-Item 包装器污染返回值) exit 13"; return 13 }
    # ★ O-68/D4 (2026-09-25): per-run 后缀 —— **主控侧**的那个值（与站上 `EV_SUF` **必须同值**）。
    #   主控侧消费点: collect 的拉回路径（单独 scp ×2 + 合批 ×1）+ 会话遥测 helper 的参数。
    #   唯一表达式在 `Get-EvSuffix`（见 helpers 段）⇒ 禁在此处手拼。
    #   ⚠ **fail-closed**: 取不到就**中止**，绝不"退化成裸名继续跑" —— 那等于**静默关掉** O-68 的隔离,
    #     而现象上一切正常（正是本仓头号失败形态）。
    $evSuf = Get-EvSuffix $ts
    if (-not $evSuf) { Write-Host "ABORT: per-run 后缀为空(exit 13) - 拒绝以裸名派发(O-68 隔离会静默失效)"; return 13 }

    # 4c) golden (O-12, IMPLEMENTATION §3.2 M2): authoritative golden test injected BEFORE dispatch
    #     (inv 3: after sync, before $body; clean-inject = .golden equals current injection).
    #     source resolved against REPO_ROOT; checksum computed console-side ONCE and embedded as
    #     literal in fused script (inv 5, P1-1: no .golden.sha256 manifest file in workspace).
    # O-62/C1 (2026-09-25): `$g` / `$goldenActive` 已**上移**到 sync 之前（租约需要它判危险面）
    #   —— 此处**不再重算**，免得同一件事存在第二份判据（本仓头号失败形态）。
    $goldenSha = ''; $goldenCmdB64 = ''; $goldenBase = ''
    $goldenBlock = ''
    if ($goldenActive) {
        try {
            $gSrc = Resolve-Path (Join-Path $Script:REPO_ROOT $g.source) -ErrorAction Stop
        }
        catch {
            Write-Host "GOLDEN_SOURCE_MISSING: $($g.source) (resolved under $Script:REPO_ROOT)"
            return 2   # abort BEFORE dispatch - no session started
        }
        $goldenBase   = [IO.Path]::GetFileName($gSrc)
        $goldenSha    = (Get-FileHash -Algorithm SHA256 $gSrc).Hash.ToLower()
        $goldenCmdB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($g.cmd))
        $goldenTgz = Join-Path $env:TEMP "agent-cli-golden-$ts.tgz"
        & $Script:GNU_TAR --force-local -C (Split-Path $gSrc) -cf $goldenTgz $goldenBase
        if ($LASTEXITCODE -ne 0) { Write-Host "GOLDEN_TAR_FAIL: $($g.source)"; Remove-Item $goldenTgz -ErrorAction SilentlyContinue | Out-Null; return 2 }
        scp -q -o BatchMode=yes -o ConnectTimeout=10 $goldenTgz "${hostName}:$stage/golden.tgz"
        if ($LASTEXITCODE -ne 0) { Write-Host "NETFAIL: golden scp failed"; Remove-Item $goldenTgz -ErrorAction SilentlyContinue | Out-Null; return 5 }
        # ⚠ O-71 同族: 本函数**返回 rc**(调用方 `$code = Invoke-Task …`) ⇒ 本行**每次 golden 派发都会执行**
        #   ⇒ 少了 `| Out-Null` 就会把 `$null` 混进返回值（实测机理见 `Get-UniqueRunStamp` 尾注）。
        Remove-Item $goldenTgz -ErrorAction SilentlyContinue | Out-Null
        # ★★ `O-156`（2026-10-07）**落点自证（诊断用 · 定位后应撤）** ───────────────────────────
        #   为什么加它：body 侧报 `ATTACH_STAGED=0` + `GOLDEN_STAGE_FAIL`（= 中转里应当有的件读不到），
        #   但**三处 scp 的 rc 都已查**（attach L2681 / golden L2770，失败会 `return 5`）⇒
        #   ★ 派发**没有** early-return ⇒ **scp 是成功的** ⇒ ★ 分歧只可能在"**件到底在不在中转里**"。
        #   ⇒ 这里**只报数、不改行为**（diagnostic enhancement）：把中转的真实内容摊开。
        #   ★ 判读：① 件**在** ⇒ 分歧在 body 侧（`$STAGE` 不匹配 / body 早退）；
        #           ② 件**不在** ⇒ 分歧在 scp 的"成功"口径（rc=0 但没落盘）。
        # O-156（2026-10-08）：`STAGE_LS` 落点自证**已撤**（甲′ 验绿后，O-156 闭环）。
        #   上面那段「落点自证」注释保留为**历史依据**（它记录了当时的分叉判读），代码已删。
        #   ★ 若日后中转链再出问题，可**照上面注释重建**：`Invoke-RemoteCapture` 打 `ls -la $stage` + `$stage/attach`。
        # ── O-59/T1 (2026-09-25): **注入动作不再在这里做** ───────────────────────────────────────
        # 原来这里是一段独立 remote script: `rm -rf "$W/.golden"` + 解包 —— 与 `.attach` 是**同一族**
        #   (在远端 flock **之外**碰共享面) ⇒ `readonly:true` 的共享锁下两跑会互删/互相覆盖 `.golden`。
        #   ⇒ 现在只把 tgz 落到**私有中转**, 解包移到 run body 的**锁内落盘段**(见 body 内 O-59/T1 段)。
        # ⚠ **别把这段搬回来**: `$goldenBlock`(sha 校验 + 执行)本就在锁内 ⇒ 注入与校验**必须同处锁内**,
        #   否则"被校验的件"与"注入的件"之间又开出一个可被第三方改写的窗口 ⇒ clean-inject 不变式被破。
        # compress convention: plain tar (`-cf`/`-xf`) matches live sync chain (L246/L260) - NOT gzip;
        # mismatched `-xzf` would fail "not in gzip format" (V0 real-run finding, 2026-09-09)
        # M3 golden block (fused into $body below; literal interpolation ONLY for the three
        # console-side values goldenSha/goldenBase/goldenCmdB64 - all remote vars backtick-escaped)
        # ★ `O-149` 丙′（2026-10-08）：**受控变异注入点（测试专用）**。门控值在【控制台侧】读 env
    #   再作为字面量插值进远端脚本 —— ★ 因为远端是 `ssh host bash /tmp/x.sh`，**env 传不过去**，
    #   若写成 `$RPC_GOLDEN_MUTATE` 由 bash 读，它恒为 0 ⇒ 变异永不生效（这个坑我第一版设计就踩了）。
    #   默认（env 未设）⇒ 注入 `0` ⇒ 与既有行为**逐字节一致**（纯增量）。
    $goldenMutate = if ($env:RPC_GOLDEN_MUTATE -eq '1') { '1' } else { '0' }
    $goldenBlock = @"
GOLDEN_ACTIVE=1
GOLDEN_SHA="$goldenSha"
GOLDEN_BASE="$goldenBase"
GOLDEN_CMD_B64="$goldenCmdB64"
[ "$goldenMutate" = "1" ] && rm -f "`$W/.golden/`$GOLDEN_BASE"
echo "`$GOLDEN_SHA  `$W/.golden/`$GOLDEN_BASE" | sha256sum -c >/dev/null 2>&1
TAMPER_RC=`$?
if [ `$TAMPER_RC -ne 0 ]; then
  echo "GOLDEN_TAMPERED"
  ACCEPT_GOLDEN_OK=0
else
  echo "`$GOLDEN_CMD_B64" | base64 -d > "`$W/out/.golden-cmd.txt`$EV_SUF"
  ( cd "`$W" && eval "`$(cat "`$W/out/.golden-cmd.txt`$EV_SUF")" ) > "`$W/out/.accept-golden-output.txt`$EV_SUF" 2>&1
  GOLDEN_RC=`$?
  [ `$GOLDEN_RC -ne 0 ] && { echo "GOLDEN_FAIL rc=`$GOLDEN_RC"; ACCEPT_GOLDEN_OK=0; }
fi
echo "ACCEPT_GOLDEN_OK=`$ACCEPT_GOLDEN_OK"
"@
    }
    # O-17 layer-2 rwlock (2026-09-12, DESIGN §4.1): readonly task -> shared flock, writable -> exclusive.
    # Codex RwLock semantics: shared readers may be concurrent; any writer is exclusive.
    # Concurrency PLANNING stays with slot-gate (O-25) + O-18 cross-station discipline - the lock only
    # guarantees write-safety, it is decoupled from how many readers actually get dispatched.
    # O-59/T1 (2026-09-25): **危险面 ⇒ 排他**。原来只看 `readonly`; 但"落盘段"要重置 `.attach`/`.golden`
    #   (共享面) ⇒ 若两个只读 run 同持**共享**锁, 它们仍会**互删**对方刚落下的件(先验红见 DEV-LOG §27.11-G)。
    #   ⇒ 危险面 = `有附件 ∨ golden active` ⇒ 一律 **exclusive**; 只有"既无附件又无 golden 的只读卡"
    #     才走 shared —— 那种卡的落盘段只做一次 `rm -rf .attach`(两边都是空目录) ⇒ 并发无害。
    # ⚠ 这条与"落盘段"是**一对**(§27.11-A): 只上其一都堵不住危险序①。capability 代价见 §27.11-E。
    # ⚠ O-62/C1 (2026-09-25): 判据**唯一来源 = 上面租约用的 `$leaseX`** —— 此处**不再重写表达式**
    #   （否则同一件事两份判据，正是本仓头号失败形态）。
    $dangerFace = $leaseX
    $flockShared = if ($readonly -and -not $dangerFace) { '1' } else { '0' }
    # D168 (ADR-0013 D6-6 #2): station-wide cross-tenant gate - OPT-IN, default off => zero change.
    #   Same rwlock mode as the workspace lock; fixed order: station (fd 8) -> workspace (fd 9).
    $stationLockOn = if ($env:AGENT_STATION_LOCK -eq '1') { '1' } else { '0' }
    $stationLockRoot = $Script:WORKSPACE_ROOT
    $lockProj = [string]$proj
    # 落盘段用它决定"是否解包 golden"。**刻意走 PS 字面量**(在 body 里落成 `1`/`0`),
    #   不引入新的远端变量 —— 少一个"两边名字必须对齐"的耦合点。
    $goldenHint = if ($goldenActive) { '1' } else { '0' }
    # O-204 (2027-01-01): readonly 卡走 opencode 只读 agent（deny-by-default：仅 read/glob/grep）；
    #   写型卡保持空串（opencode 命令行源码级零回归）。agent 定义在站上 opencode.jsonc 的 agents.readonly
    #   （真值 = inventory/agent-runtime.yaml opencode.readonly_agent；门禁 = stations [ocperm]）。
    $ocAgentArg = if ($readonly) { ' --agent readonly' } else { '' }
    # B3: P2 状态名 + 活跃态谓词（唯一真值 = 上面的 `$Script:STATE_*`；同样走朴素局部名）
    # ★ O-136 ① (2026-10-12): P1 状态名同款捕获 —— 供**相流水**三写点之一（claimed）用；
    #   唯一真值仍是 `$Script:STATE_CLAIMED`（不在 body 里另抄词）。
    $stClaimed   = $Script:STATE_CLAIMED
    $stExecuting = $Script:STATE_EXECUTING
    $activeEre   = $Script:STATE_ACTIVE_ERE
    $body = @"
set -u
# ── ★★ O-72 (2026-09-25): 采样器子壳的**兜底杀**（父壳非正常死亡时 teardown 杀不到它）──────────
# 机制（读站上脚本体 + 一手取证）: ``sample_progress &`` 是**子壳** ⇒ 父壳末尾的 ``SAMPLE=f``
#   **到不了它**（fork 后变量是副本）⇒ 唯一出路是 ``kill $SPID``；而父壳若在 teardown **之前**死
#   （ssh 断/被杀）⇒ 那条 kill 永不执行 ⇒ 子壳 ``while`` **永不停**。
#   ★ 实测: B 站抓到一条**活了 28.6h** 的孤儿 ``bash /tmp/agent-cli-task-*.sh``（PPID=1），
#     每 5s 往**裸名** ``.progress`` 追加一行（kill 它之前文件持续增长、kill 后立刻冻结）；
#     它还**继承了锁 fd**（``/proc/<pid>/fd/9 -> .agent-lock (deleted)``）。
# 两道防线（**缺一不可**）:
#   ① 本陷阱: ssh 断开时 bash 会收到 ``HUP`` ⇒ 立刻杀子壳；``EXIT`` 覆盖正常/异常退出路径；
#   ② 采样器**自身有界**（见下面 ``SAMPLE_MAX_S``）—— 这是**唯一**对 ``SIGKILL`` 也有效的防线
#      （``SIGKILL`` 抓不到，陷阱不会触发）。
# ⚠ 陷阱体**必须始终返回 0**: 本 body 的退出码是**契约字段**（``$body`` 末尾 ``exit $FINAL_RC``），
#   而陷阱里任一条失败的命令都可能把 rc 改掉（本仓 rc 失真属"判据不可信"级）。
cleanup_sampler() {
  if [ -n "`${SPID:-}" ]; then kill "`$SPID" 2>/dev/null || true; fi
  return 0
}
trap cleanup_sampler HUP TERM EXIT
W="$W"
# O-59/T1: 私有中转路径 —— 与 attach-reset body 里那个**同源**（都由 ``$stage`` 插值而来）。
#   ⚠ ``set -u`` 下**必须**在这里定义: 落盘段要用 ``$STAGE``（实测漏定义 ⇒ ``STAGE: 未绑定的变量`` ⇒ rc=255）。
STAGE="$stage"
S="`$W/.agent-state.json"
mkdir -p "`$W" "`$W/out"
# ★★ O-68/D4 (2026-09-25): **per-run 后缀** —— 站上暂存件的名字必须带它。
#   值由主控插值而来（``$evSuf``，唯一表达式 = ``Get-EvSuffix $ts``）⇒ 与 collect 侧**同值**。
#   为什么必须带: 名字层不重叠 ⇒ 并存的 run **不可能**互删/互覆（于是 O-57-A 那个破坏性 reset 可移除）。
#   ⚠ 本行**必须早于**任何写点 —— 尤其早于 golden 段（它同样写 ``.golden-cmd.txt``）。
#   ⚠ 交付物（非点前缀, 例如卡产出的 ``out/x.json``）**不带**后缀 —— 那是卡面契约, 不是暂存件。
EV_SUF="$evSuf"
# O-09 isolate-xdg: 同站并行写任务时把 opencode 数据目录隔离到 per-task 工作区,
#   消除共享 opencode.db 上的写锁串行化 (SQLite 写锁序列化事实见 _bs1.py)。
#   仅隔离 data 目录: config(~/.config/opencode, 含 provider baseURL) 仍共享;
#   memory.db 独立 symlink 保留跨任务共享记忆; auth 不在 db 中(本地直连, 无外挂凭据)。
if [ "${isolateXdgOn}" = 1 ]; then
  mkdir -p "`$W/.xdg/opencode" "`$W/.xdg/cache"
  [ -e "`$HOME/.local/share/opencode/memory.db" ] && ln -sfn "`$HOME/.local/share/opencode/memory.db" "`$W/.xdg/opencode/memory.db"
  export XDG_DATA_HOME="`$W/.xdg"
  export XDG_CACHE_HOME="`$W/.xdg/cache"
  echo "XDG_ISOLATED data=`$W/.xdg"
fi
# orphan check
if [ -f "`$S" ]; then
  st=`$(grep -o '"state": *"[^"]*"' "`$S" | head -1 | cut -d'"' -f4 2>/dev/null)
  pid=`$(grep -o '"pid": *[0-9]*' "`$S" | grep -o '[0-9]*' | head -1)
  if echo "`$st" | grep -qE "$activeEre" && [ -n "`$pid" ] && ! kill -0 "`$pid" 2>/dev/null; then
    mkdir -p "`$W/out/orphaned"
    cp -r "`$W/out/"* "`$W/out/orphaned/" 2>/dev/null || true
    echo "ORPHAN_RECOVERED pid=`$pid"
  fi
fi
# O-17 layer-2 rwlock: shared iff readonly ($flockShared=1), exclusive otherwise (default).
LOCK_SHARED=$flockShared
LOCK_FLAGS=""
[ "`$LOCK_SHARED" = 1 ] && LOCK_FLAGS="-s"
# D168 (ADR-0013 D6-6 #2): station-wide cross-tenant gate -- OPT-IN (AGENT_STATION_LOCK=1).
#   Default off => this block is skipped and the body is byte-equivalent to the pre-D168 path.
STATION_LOCK="$stationLockOn"
if [ "$STATION_LOCK" = 1 ]; then
  SR="$stationLockRoot"
  SL="`$SR/.station-lock"
  SS="`$SR/.station-lock.state"
  mkdir -p "`$SR"
  exec 8> "`$SL"
  if ! flock `$LOCK_FLAGS -n 8; then
    sowner=`$(grep -o '"pid": *[0-9]*' "`$SS" 2>/dev/null | grep -o '[0-9]*' | head -1)
    sop=`$(grep -o '"proj": *"[^"]*"' "`$SS" 2>/dev/null | cut -d'"' -f4)
    [ -z "`$sowner" ] && sowner=unknown
    [ -z "`$sop" ] && sop=unknown
    echo "STATION_LOCK_HELD owner_pid=`$sowner proj=`$sop mode=`$( [ -n "`$LOCK_FLAGS" ] && echo shared || echo exclusive )"
    exit 3
  fi
  printf '{"state":"station-held","pid":%d,"ts_start":"%s","proj":"%s","mode":"%s","host":"agent-cli"}' "`$$" "`$(date -Is)" "$lockProj" "`$( [ -n "`$LOCK_FLAGS" ] && echo shared || echo exclusive )" > "`$SS"
  echo "STATION_LOCK_ACQUIRED pid=`$$ proj=$lockProj mode=`$( [ -n "`$LOCK_FLAGS" ] && echo shared || echo exclusive )"
fi
exec 9> "`$W/.agent-lock"
if ! flock `$LOCK_FLAGS -n 9; then
  owner=`$(grep -o '"pid": *[0-9]*' "`$S" 2>/dev/null | grep -o '[0-9]*' | head -1)
  [ -z "`$owner" ] && owner=unknown
  echo "LOCK_HELD owner_pid=`$owner mode=`$( [ -n "`$LOCK_FLAGS" ] && echo shared || echo exclusive )"
  exit 3
fi
echo "LOCK_ACQUIRED pid=`$$ mode=`$( [ -n "`$LOCK_FLAGS" ] && echo shared || echo exclusive )"
# ★ O-136 ① (2026-10-12): P1 领取（契约相）落**相流水**（追加式；best-effort —— 遥测/证据件不参与成败判定）。
printf '{"phase":"%s","pid":%d,"ts":"%s","task_id":"%s","host":"agent-cli"}\n' "$stClaimed" "`$$" "`$(date -Is)" "$ts" >> "`$W/out/.d7-phases.txt`$EV_SUF" 2>/dev/null || true
# ── O-59/T1 (2026-09-25): **落盘段 —— 必须在锁内** ──────────────────────────────────────────
# 为什么放这里(三个理由, 缺一即错):
#   ① 本段要**重置** ``.attach``/``.golden``(共享面) ⇒ 必须**已持锁**(见上面 ``$flockShared`` 的危险面判据);
#   ② 必须**早于** ``.attach-manifest.txt`` 采样(它在下面) —— 那份 manifest 记的是"**注入的字节**";
#   ③ ``$STAGE`` 是**本 run 私有**的中转(console 侧写入, 与 ``$W`` 零接触, 故它自己不需要锁)。
# ⇒ 落地后立即删中转目录(``rm -rf "$STAGE"``), 不留残留。
# O-156（2026-10-08）：`STAGE_PROBE`/`BODY`/`INBODY` 三处探针**已撤**（甲′ 验绿后，O-156 闭环）。
rm -rf "`$W/.attach" && mkdir -p "`$W/.attach"
if [ -d "`$STAGE/attach" ]; then cp -a "`$STAGE/attach/." "`$W/.attach/" 2>/dev/null || true; fi
echo "ATTACH_STAGED=`$(ls -1 "`$W/.attach" 2>/dev/null | wc -l)"
if [ "$goldenHint" = 1 ]; then
  rm -rf "`$W/.golden" && mkdir -p "`$W/.golden"
  tar -xf "`$STAGE/golden.tgz" -C "`$W/.golden" 2>/dev/null || echo "GOLDEN_STAGE_FAIL"
  echo "GOLDEN_STAGED=`$(ls -1 "`$W/.golden" 2>/dev/null | wc -l)"
fi
rm -rf "`$STAGE"
Q0=`$(date +%s%N)
printf '{"state":"$stExecuting","pid":%d,"ts_start":"%s","task_id":"%s","host":"agent-cli"}' "`$$" "`$(date -Is)" "$ts" > "`$S"
# ★ O-136 ① (2026-10-12): P2 执行（契约相）落**相流水**（同款 best-effort）。
printf '{"phase":"%s","pid":%d,"ts":"%s","task_id":"%s","host":"agent-cli"}\n' "$stExecuting" "`$$" "`$(date -Is)" "$ts" >> "`$W/out/.d7-phases.txt`$EV_SUF" 2>/dev/null || true
sleep 2   # artificial intake gap (BP-4: makes queue_s measurable on contention holder)
printf '%s' "$promptB64" | base64 -d > "`$W/out/.prompt.txt`$EV_SUF"
# D170 (ADR-0013 D6-6 #3): worker-side re-check of egress/sensitivity/scrub gates.
#   Default off => skipped entirely (byte-equivalent legacy path). Fail-closed: reject = exit 4.
WORKER_GATE="$workerGateOn"
if [ "$WORKER_GATE" = 1 ]; then
  printf '%s' "$workerGateB64" | base64 -d > /tmp/_worker_gate.sh
  if ! bash /tmp/_worker_gate.sh --expect-version 1 --sensitivity "$gateSens" --backend-egress "$gateEgress" --prompt-file "`$W/out/.prompt.txt`$EV_SUF" --rules-b64 "$gateRulesB64"; then
    echo "WORKER_GATE: rejected (exit 4, no override)"
    exit 4
  fi
fi
echo "PIPE_STDIN_OK"
cd "`$W" || exit 8    # cwd=workspace so agent reads AGENTS.md + project files (inv 4: stdin pipe, not cwd hijack)
R0=`$(date +%s%N)     # P2-1: run clock starts here (queue = lock+intake up to this point)
# O-24 P0-① (CLOSED-LOOP-ANALYSIS-2026-09-09): first run + resume-on-failure loop.
# Use opencode native --session/--continue to resume partial session (NOT restart/re-read),
# capped at 2 retries to bound wall time / avoid infinite loops. Resume prompt is base64
# literal (ASCII 纪律, same as acceptB64): "Continue the unfinished task from where it stopped.
# Re-read needed files, complete what was left, then verify per original criteria."
CONT_B64="Q29udGludWUgdGhlIHVuZmluaXNoZWQgdGFzayBmcm9tIHdoZXJlIGl0IHN0b3BwZWQuIFJlLXJlYWQgbmVlZGVkIGZpbGVzLCBjb21wbGV0ZSB3aGF0IHdhcyBsZWZ0LCB0aGVuIHZlcmlmeSBwZXIgb3JpZ2luYWwgY3JpdGVyaWEu"
# O-25 P0-② (2026-09-12): lightweight live-progress sampler. opencode run stdout is an
# appending file (``$W/out/.agent-output.txt); no token signal exists in headless run
# (CLOSED-LOOP 3.1), so we sample BYTE GROWTH + wall clock every 5s into ``.progress``.
# Pure stdio-driven, zero external dependency. Sampler records its own clock base SP0
# (R1 is defined only AFTER the run completes, so it must not be referenced here).
SAMPLE=t
# ★★ O-72 (2026-09-25): 采样器的**自带上限**（秒）—— 与上面那条 ``HUP/TERM/EXIT`` 陷阱互为保险。
#   为什么需要它: 陷阱抓不到 ``SIGKILL``（父壳被 ``kill -9`` / 容器清理时）⇒ 那种情况下只有"自己会停"能救。
#   取值的依据: 单次预算 ``timeout`` 的 **4 倍 + 600s**（4 = 首跑 + 3 次续跑的上限；600s = 10min 裕度）。
#   ⚠ 上限到了只**少一段节拍**（``.progress`` 是**遥测**，不参与成败判定 —— 见 collect 段注释），
#     绝不影响 rc / accept / golden。⇒ 宁可少节拍，不要留一条能活 28h 的孤儿（实测过）。
SAMPLE_MAX_S=`$(( $timeout * 4 + 600 ))
SB0=`$(( `$(date +%s%N) / 1000000 ))   # sampler clock base (ms), captured before first run
: > "`$W/out/.progress`$EV_SUF"
# O-37 (2026-09-24): **同时清空 agent 输出文件** —— 否则采样器第一个样本(t=0)读到的是**上一轮残留**。
#   实测两条铁证: A1 ``t=0 bytes=4434`` == 上一轮 ``OUT_BYTES=4434``; B2 ``t=0 bytes=4470`` == A1 的 ``OUT_BYTES=4470``。
#   后果 ① 首样本 bytes_s 假高(实测 1.4e6+ B/s); ② ★ ``bytes>0`` 在 t=0 即成立 ⇒ 任何"以字节增长判已产出"
#   的消费者会在第 0 秒看到**假进度/假完成**(与 T-1「完成信号须与证据同源」、O-22「.meta 残留」同病族)。
#   ⚠ 时序: 本行 → ``sample_progress &`` → opencode(自己的 ``>`` 再截断) ⇒ **必须在这里清**, 晚于此即有残留窗口。
: > "`$W/out/.agent-output.txt`$EV_SUF"
sample_progress() {
  SAMPLE_N=0
  while [ "`$SAMPLE" = t ]; do
    # 2026-09-23 (RC4) **必须容忍文件尚未创建**: agent 启动前 ``out/.agent-output.txt`` 不存在,
    #   而 bash 的**重定向失败消息由 shell 打印, 不受本命令 ``2>/dev/null`` 抑制** ⇒ 实测每 5s 刷一条
    #   "行 61: … 没有那个文件或目录" 噪音, 并把 run 打成 excode=255(采样器处中断)。
    #   ⚠ 连续两轮我都误判为"站上缺 out/" —— 真相是"采样器读了还没创建的文件"(取证定性, 见 O-32)。
    ob=0; [ -f "`$W/out/.agent-output.txt`$EV_SUF" ] && ob=`$(wc -c < "`$W/out/.agent-output.txt`$EV_SUF" 2>/dev/null)
    sw=`$(( `$(date +%s%N) / 1000000 - SB0 ))   # ms since sampler start
    st=`$(( sw / 1000 ))                        # s since sampler start
    bps=`$(( ob*1000/(sw+1) ))
    printf 't=%s bytes=%s bytes_s=%s\n' "`$st" "`$ob" "`$bps" >> "`$W/out/.progress`$EV_SUF"
    # ★ O-72: **自停**（陷阱抓不到 SIGKILL ⇒ 这一行是最后一道防线）。变量名刻意带 SAMPLE_ 前缀,
    #   免得与 body 其它单字母名撞（本函数跑在子壳里, 撞了虽不外泄, 但读起来会误导）。
    #   ⚠ ``[`` 是**普通 test**, 不是算术上下文 ⇒ 右侧**必须**写 `` ``$SAMPLE_MAX_S ``(带 ``$``)。
    #     实测(2026-09-26 首跑): 写成裸名 ⇒ ``[: SAMPLE_MAX_S: 需要整数表达式`` ⇒ run ``exit=255``。
    #     ⚠⚠ 这条**只有真派发才能发现** —— 静态夹具只验"这段文本在", 验不出"这行跑不跑得起来"
    #       (DEV-LOG §26.4: 夹具查"串在不", 查不出"这条链现在跑不跑得起来")。
    SAMPLE_N=`$(( SAMPLE_N + 1 ))
    [ `$(( SAMPLE_N * 5 )) -ge `$SAMPLE_MAX_S ] && break
    sleep 5
  done
}
sample_progress &
SPID=`$!
# ADR-0007 缺口 5: 附件"注入字节"的**原始证据** —— 站上逐文件 ``sha256sum``(``<hex>  <relpath>``)。
#   必须在 agent 运行**之前**采样(故在 marker 之前): 记的是"注入的字节", 而非 agent 可能改写后的。
#   与主控侧对**源文件**的独立哈希互为**跨信任域交叉验证**(e2e 据此自证"记录属实")。
: > "`$W/out/.attach-manifest.txt`$EV_SUF"
if [ -d "`$W/.attach" ]; then
  ( cd "`$W/.attach" && find . -type f -printf '%P\n' 2>/dev/null | LC_ALL=C sort | xargs -r sha256sum ) > "`$W/out/.attach-manifest.txt`$EV_SUF" 2>/dev/null || true
fi
echo "ATTACH_MANIFEST_LINES=`$(wc -l < "`$W/out/.attach-manifest.txt`$EV_SUF" 2>/dev/null || echo 0)"
# ADR-0007 缺口 4: agent 运行**窗口起点**标记 —— 必须在 agent 运行前创建, 否则窗口错位、
#   diff 恒空。后续用 ``find -newer`` 列出本窗口内被改动的文件(与 git 无关: 实测工作区非
#   git 仓库, git diff 会静默返回空 = 假的"未越界")。
: > "`$W/.run-marker"
# ★★ A2 (2026-09-29): **执行侧过程留痕** —— 5 项最小充分集, 采集点**全部在执行体之外**（设计底稿 = 吃狗粮 imp4）。
#   为什么要有它（实测现状）: 与"过程"最接近的两件证据是 ``.progress``（**只有吞吐曲线, 不记"做了什么"**）
#   与 ``.workspace-diff.txt``（**只记改了哪些路径**）⇒ 判据只能看**产物**, 看不到**过程** = 幻觉抑制最缺的那类证据。
#   ⚠ **第 4 项"工具调用链"由执行体内部产生 ⇒ 本仓刻意标 ``uncore``（不可核）**（执行体可篡改/漏报/伪造）——
#     **绝不**把它算作可核证据（本仓头号形态: 把"没判"说成"判了且通过"）。
#   ⚠ 采集点可达性**已核**（README 站上五条硬约束）: env 只用 ``uname``/``hostname``/``nproc``/``free -m``
#     （``/proc/*`` 不可读 ⇒ 纪律 8 用 ``free -m``; 无 ``nvidia-smi`` ⇒ 纪律 9 不采 GPU）;
#     cmd 取外壳自己的 R0/R1/RC; fs 由既有 ``find -newer`` 派生; artifact 由**主控侧**回收时算（本件只留指针）。
ET_LAUNCH_NS=`$(date +%s%N)
ET_PID=`$$
ET_UNAME=`$(uname -srm 2>/dev/null | tr -d '\n')
ET_HOST=`$(hostname 2>/dev/null | tr -d '\n')
ET_NPROC=`$(nproc 2>/dev/null || echo unknown)
ET_FREEM=`$(free -m 2>/dev/null | awk '/^Mem:/{print `$7}')
{
  printf '# executor-trace v1 ts=%s\n' "$ts"
  printf '[env] caught_at=launcher pid=%s launch_ns=%s uname="%s" host="%s" nproc=%s free_m_avail=%s cwd="%s"\n' "`$ET_PID" "`$ET_LAUNCH_NS" "`$ET_UNAME" "`$ET_HOST" "`$ET_NPROC" "`$ET_FREEM" "`$W"
} > "`$W/out/.executor-trace.txt`$EV_SUF"
# O-48: ``-k 10`` = 到点先 TERM、10s 后仍不退则 KILL。**裸 ``timeout`` 对忽略 SIGTERM 的子进程会一直等**
#   (受控复现: ``timeout 2 bash -c 'trap "" TERM; sleep 6'`` ⇒ rc=124 但**耗时 6s**; 同命令加 ``-k 1`` ⇒ rc=137 **3s**)
#   ⇒ opencode 挂死时**永不返回**、留孤儿占槽(B 站实测孤儿曾活 17.2h)。
timeout -k 10 $timeout opencode run -m "$id"$ocAgentArg < "`$W/out/.prompt.txt`$EV_SUF" > "`$W/out/.agent-output.txt`$EV_SUF" 2>&1
RC=`$?
# ★★ O-118 甲 (2026-09-30): 循环检测 —— 「同一步重复 N 次 ⇒ 判循环并终止（终止续跑）」。
#   动机: opencode **无内置循环检测 / 打断** ⇒ 死循环只能人工监控（实测本地 qwen3-coder-next 良率 0%
#   / 死循环 273 次 grep; docs/research/2026-09-28_Textbook…调研.md §6.2）。
#   ★★ 换 CLI（Codex）**买不到**这条能力: 其 ``auto_review`` 是**批准面 / 沙箱**, 不是循环检测
#   （未见拦"同一条无害命令重复 N 次"的证据）⇒ 治死循环的正确位置在 wrapper 侧。
#   ★ 判据**只读本站已留痕**的 ``out/.agent-output.txt``（不新增采集面 / 不改协议 / 不出网）。
#   ★ 与 ``CONT_ATTEMPT`` 上限的分工: 上限治"失败**重试**"; 本条治"**同一动作**被无意义重复" ——
#     后者**续跑无用**（会接着循环）⇒ 检测到即**终止续跑**（不烧 token 把同一循环再跑一遍）。
#   ⚠ 阈值 ``LOOP_N`` = **设计选择、未实测**（无真实死循环样本可校准）: 取 20 **远离**已知样本 273;
#     且**排除空行**以降假阳（长日志的空行会堆出高计数）。假阳的代价被**限制在"不给续跑"** ——
#     不杀首跑（那是 ``timeout -k 10`` 的职责）、不改 rc（下游判据不受扰）、只记 marker。
#   ⚠ 与 O-117 同坑: 本段在**双引号 here-string** 内 ⇒ 注释里凡写字面反引号**一律双写**（PS 先做转义）。
LOOP_N=20
LOOP_MAX=`$(grep -v '^[[:space:]]*$' "`$W/out/.agent-output.txt`$EV_SUF" 2>/dev/null | sort | uniq -c | sort -rn | head -1 | awk '{print `$1}')
LOOP_DETECTED=0
if [ -n "`$LOOP_MAX" ] && [ "`$LOOP_MAX" -ge "`$LOOP_N" ]; then
  LOOP_DETECTED=1
  echo "=== LOOP_DETECTED: 同一行重复 `$LOOP_MAX 次 (>=`$LOOP_N) ⇒ 判循环, 终止续跑 ===" >> "`$W/out/.agent-output.txt`$EV_SUF"
fi
# O-24 P0-① resume loop: on failure retry <=3 via ``--continue`` (opencode isolates sessions
# per workspace path -> in $W it resumes THIS run's session, verified 2026-09-09 on A station;
# no session-id parsing needed; base64 prompt keeps ASCII discipline)
CONT_ATTEMPT=0
# O-46 (2026-09-24): resume cap 2→3 + 前置 provider 冷却退避. B2 实测 5/7 中断于上游
#   503/504 (provider_overloaded / idle timeout), "连续双重试" 全落空 —— 须等冷却窗再续接.
while [ `$RC -ne 0 ] && [ `$CONT_ATTEMPT -lt 3 ] && [ "`$LOOP_DETECTED" -eq 0 ]; do
  CONT_ATTEMPT=`$((CONT_ATTEMPT+1))
  # O-46 退避: 上次输出命中上游过载/超时 → 长退避(30s)尊重 provider 冷却; 否则短退避(5s)
  if grep -qE '503|504|provider_overloaded|Service temporarily overloaded|idle timeout' "`$W/out/.agent-output.txt`$EV_SUF" 2>/dev/null; then
    sleep 30
  else
    sleep 5
  fi
  echo "=== RESUME[`$CONT_ATTEMPT] prev_rc=`$RC ===" >> "`$W/out/.agent-output.txt`$EV_SUF"
  # O-24 P0-①: resume runs under its OWN timeout budget (continue-timeout-s), not the first budget
  echo "`$CONT_B64" | base64 -d \
    | timeout -k 10 $continueTimeout opencode run --continue -m "$id"$ocAgentArg \
       >> "`$W/out/.agent-output.txt`$EV_SUF" 2>&1
  RC=`$?
  echo "=== RESUME[`$CONT_ATTEMPT] rc=`$RC ===" >> "`$W/out/.agent-output.txt`$EV_SUF"
done
R1=`$(date +%s%N)
# O-25 P0-② teardown: stop sampler, flush final write, capture aggregate throughput baseline.
# bytes_total = final output size; RUNS computed below also from R1. bytes_s_total is bytes/RUNS.
SAMPLE=f
kill `$SPID 2>/dev/null   # sampler subshell keeps a COPY of SAMPLE (fork); f won't reach it -> kill directly, else wait blocks forever
wait `$SPID 2>/dev/null
TOTAL_BYTES=`$(wc -c < "`$W/out/.agent-output.txt`$EV_SUF" 2>/dev/null)
TBPS=`$(( TOTAL_BYTES / ( (R1-R0)/1000000000 +1 ) ))
printf 't=end bytes=%s bytes_s=%s\n' "`$TOTAL_BYTES" "`$TBPS" >> "`$W/out/.progress`$EV_SUF"
# ADR-0007 缺口 4: readonly 卡的"未越界"载体 —— **与 git 无关**(实测工作区非 git 仓库,
#   ``git diff`` 在非仓库上静默返回空 = 假的"未越界") ⇒ marker + ``find -newer``, 只列 agent
#   运行窗口内被改动的**工作区相对路径**(``-printf '%P'``)。
#   **放在 golden/accept 门之前** —— 否则会被 golden 自身产出的构建物(如 cpphub beta 编译)污染。
#   排除框架自身产物(漏项 ⇒ diff 恒非空 ⇒ 判据退化为噪声)。
# ★★ O-78② (2026-09-26): 这两条正则**不再是字面量** —— 从 ``$Script:FRAMEWORK_RESERVED_*`` 派生
#   （``Get-FrameworkReservedDirRegex`` / ``Get-FrameworkReservedFileRegex``），与 sync 排除**同源**。
#   ⚠ 之前正是这里的字面量比 sync 那份**更全**（这里早就有 ``agent-out``）⇒ 两份清单漂移，
#     结果 sync 面踩了 O-77（``tar: ./agent-out: file changed as we read it``）。
( cd "`$W" && find . -newer .run-marker -type f -printf '%P\n' 2>/dev/null \
    | grep -v -E '$(Get-FrameworkReservedDirRegex)' \
    | grep -v -E '$(Get-FrameworkReservedFileRegex)' ) > "`$W/out/.workspace-diff.txt`$EV_SUF" 2>/dev/null || true
echo "WORKSPACE_DIFF_LINES=`$(wc -l < "`$W/out/.workspace-diff.txt`$EV_SUF" 2>/dev/null || echo 0)"
# ★★ A2 (2026-09-29): 追加 cmd/fs/tool/artifact 四项留痕（``[env]`` 已在启动器采集）。
#   ⚠ ``[tool]`` 由**执行体内部**产生 ⇒ 恒标 ``uncore``（不可核）—— 本件**如实**记"这一项核不了", 不假装覆盖。
{
  printf '[cmd] cmd="opencode run -m %s" t_start_ns=%s t_end_ns=%s rc=%s resume_attempts=%s loop_detected=%s\n' "$id" "`$R0" "`$R1" "`$RC" "`$CONT_ATTEMPT" "`$LOOP_DETECTED"
  printf '[fs] diff_pointer=out/.workspace-diff.txt lines=%s\n' "`$(wc -l < "`$W/out/.workspace-diff.txt`$EV_SUF" 2>/dev/null || echo 0)"
  printf '[tool] chain=uncore reason=executor-internal\n'
  printf '[artifact] hashes=main-side note=主控侧回收时计算并与 run.json 摘要交叉锚定\n'
} >> "`$W/out/.executor-trace.txt`$EV_SUF"
echo "EXEC_TRACE_LINES=`$(wc -l < "`$W/out/.executor-trace.txt`$EV_SUF" 2>/dev/null || echo 0)"
# accept gate (A14): run executable criteria in workspace after agent completes
# golden gate (O-12, IMPLEMENTATION §3.3 M3): authoritative criteria run BEFORE self accept (inv 2/5)
# default line: ACCEPT_GOLDEN_OK always present in .meta (derived-requirement, IMPLEMENTATION §9.2)
GOLDEN_ACTIVE=0; ACCEPT_GOLDEN_OK=1
ACCEPT_B64="$acceptB64"
PRODUCTS_B64="$productB64"
ACCEPT_OK=1
$goldenBlock
if [ -n "`$ACCEPT_B64" ]; then
  echo "`$ACCEPT_B64" | base64 -d > "`$W/out/.accept-cmds.txt`$EV_SUF"
  : > "`$W/out/.accept-output.txt`$EV_SUF"
  if [ -n "`$PRODUCTS_B64" ]; then
    echo "`$PRODUCTS_B64" | base64 -d > "`$W/out/.declared-products.txt`$EV_SUF"
    while IFS=`$'\t' read -r g src pp || [ -n "`$g" ]; do
      [ -z "`$g" ] && continue
      if [ "`$g" = "1" ]; then
        n=`$(find "`$W/out" -maxdepth 1 -type f -name "`$(basename "`$src")" ! -name '.*' -newer "`$W/.run-marker" 2>/dev/null | wc -l)
        [ "`$n" -eq 1 ] || { echo "STALE_PRODUCT: `$src (window count=`$n, require 1)" >> "`$W/out/.accept-output.txt`$EV_SUF"; ACCEPT_OK=0; }
      else
        if [ ! -f "`$W/`$src" ]; then
          echo "STALE_PRODUCT: `$src (missing)" >> "`$W/out/.accept-output.txt`$EV_SUF"
          ACCEPT_OK=0
        elif [ "`$W/`$src" -ot "`$W/.run-marker" ]; then
          echo "STALE_PRODUCT: `$src (older than .run-marker)" >> "`$W/out/.accept-output.txt`$EV_SUF"
          ACCEPT_OK=0
        fi
      fi
    done < "`$W/out/.declared-products.txt`$EV_SUF"
  fi
  i=0
  while IFS= read -r c || [ -n "`$c" ]; do
    [ -z "`$c" ] && continue
    ((i++))
    echo "=== ACCEPT_CMD[`$i] >>> `$c" >> "`$W/out/.accept-output.txt`$EV_SUF"
    ( cd "`$W" && eval "`$c" ) >> "`$W/out/.accept-output.txt`$EV_SUF" 2>&1
    arc=`$?
    echo "--- ACCEPT_RC[`$i]=`$arc" >> "`$W/out/.accept-output.txt`$EV_SUF"
    [ "`$arc" -ne 0 ] && ACCEPT_OK=0
  done < "`$W/out/.accept-cmds.txt`$EV_SUF"
  echo "ACCEPT_OK=`$ACCEPT_OK"
fi
# G1 C4 guard (2026-09-12, G1-continue-spawn-decision.md): final state must NOT be a silent
# "done" when the task failed after resume exhausted. Pure RC-driven, no context signal needed.
ST=done; RN=0
[ "`$RC" -ne 0 ] && { ST=failed; RN=1; }
printf '{"state":"%s","pid":%d,"ts_start":"%s","task_id":"%s","host":"agent-cli"}' "`$ST" "`$$" "`$(date -Is)" "$ts" > "`$S"
# ★ O-136 ① (2026-10-12): 终态落**相流水** —— ⚠ ``done``/``failed`` 是**生命周期词**（非契约相、**非** D7 终态 ⇒ 红线 1 不触）。
printf '{"phase":"%s","pid":%d,"ts":"%s","task_id":"%s","host":"agent-cli"}\n' "`$ST" "`$$" "`$(date -Is)" "$ts" >> "`$W/out/.d7-phases.txt`$EV_SUF" 2>/dev/null || true
QUEUE=`$(( (R0-Q0)/1000000000 ))    # P2-1: queue = lock wait + intake (sleep 2 => ~2s)
RUNS=`$(( (R1-R0)/1000000000 ))      # P2-1: run = agent generation wall time
echo "QUEUE_S=`$QUEUE"
echo "RUN_S=`$RUNS"
# 2026-09-23 (ruling b, O-27) RC DOMAIN FIX: .meta 的 TASK_RC 必须与控制台看到的
#   **整体退出码**同域。旧实现在此打印 agent 的 ``$RC``(=0), 而 accept/golden 失败时本脚本
#   往下 exit 9, 控制台又把 9 映射成 run.json ``exit_code``=1 (DESIGN 9.5) ⇒ **两域不一致**,
#   而 ``_VERDICT_RC_MAP`` 假设同域 ⇒ 每个"验收失败"的 run 都被判 evidence FAIL(阻断提交)。
#   现: 先算 FINAL_RC(与下面 exit 同值)写进 .meta, 并加 ``RC_DOMAIN=v2`` 标记;
#   cluster.py 据此选域(无标记的历史 run 走 v1 有界宽容)。
FINAL_RC="`$RC"
if { [ "`$GOLDEN_ACTIVE" -eq 1 ] && [ "`$ACCEPT_GOLDEN_OK" -ne 1 ]; } \
 || { [ -n "`$ACCEPT_B64" ] && [ "`$ACCEPT_OK" -ne 1 ]; }; then FINAL_RC=9; fi
echo "TASK_RC=`$FINAL_RC"
echo "ACCEPT_OK=`$ACCEPT_OK"
echo "OUT_BYTES=`$(wc -c < "`$W/out/.agent-output.txt`$EV_SUF" 2>/dev/null)"
printf 'TASK_ID=%s\nQUEUE_S=%s\nRUN_S=%s\nTASK_RC=%s\nRC_DOMAIN=v2\nACCEPT_OK=%s\nACCEPT_GOLDEN_OK=%s\nREVIEW_NEEDED=%s\nLOOP_DETECTED=%s\nRESUME_ATTEMPTS=%s\n' "$ts" "`$QUEUE" "`$RUNS" "`$FINAL_RC" "`$ACCEPT_OK" "`$ACCEPT_GOLDEN_OK" "`$RN" "`$LOOP_DETECTED" "`$CONT_ATTEMPT" > "`$W/out/.meta`$EV_SUF"
# task succeeds only if agent ok AND (golden active -> golden ok) AND (no accept criteria OR accept all pass)
# O-12 P3-1: exit 9 reused for BOTH golden-fail and self-accept-fail (deliberate; run.json
# accept_golden.passed / accept.passed disambiguate at contract layer - IMPLEMENTATION §6.2)
exit `$FINAL_RC
"@
    $code = Invoke-RemoteScript -HostName $hostName -ScriptBody $body -LocalName "agent-cli-task-$ts.sh"
    # DESIGN §9.5 exit-code dispatch: `timeout` 哨兵 -> 6; other remote run rc preserved as failure
    # O-48: 加 `-k 10` 后 **KILL 生效**时 `timeout` 返回 **137**(=128+9) 而非 124 ⇒ 两者都归 6。
    #   ⚠ 137 与 OOM-kill 同码(仅凭 rc 无法区分) —— 但"归 timeout 后走续跑/备路"严格优于旧的
    #   "永久挂死"; 故**先打印原始码留痕**(不把信号抹掉) 再归并。
    Write-Host "TASK remote raw excode=$code"
    if ($code -eq 124 -or $code -eq 137) { $code = 6 }
    Write-Host "TASK remote excode=$code"

    # ADR-0007 缺口 8 (2026-09-18): 站在 **opencode 会话库**取本 run 遥测(session_id / tokens / tool_uses /
    #   时间戳)。**不猜数**: headless run 的 stdout 不吐 usage(见 cluster.py reqlog 注) ⇒ 唯一可自证的
    #   口径是**会话库自己对这次会话的聚合**。只有"取到/取不到"两态: 取不到时下方落
    #   `usage.source=unavailable` 并告警 —— **绝不把 0 当作"用了 0 token"**。
    #   纪律: 遥测**不参与成败判定**(失败只告警, 不改 rc), 与 .meta/.progress 同属"站上原件"。
    try {
        $localSm = Join-Path $Script:REPO_ROOT 'ops\station-bin\_oc_session_meta.sh'
        $tmpSm = Join-Path $Script:TMP_ROOT '_oc_session_meta.sh'
        New-Item -ItemType Directory -Path $Script:TMP_ROOT -Force | Out-Null
        Copy-Item $localSm $tmpSm -Force | Out-Null
        scp -q -o BatchMode=yes -o ConnectTimeout=10 $tmpSm "${hostName}:/tmp/_oc_session_meta.sh" 2>$null
        if ($LASTEXITCODE -ne 0) { Write-Host "SESSION_META_WARN: scp helper failed" }
        else {
            # 窗口起点 = 本 run 的 ts − 5min 裕度 ⇒ 只取"本次新建"的会话(同工作区的旧会话被 since 排除)
            #   ⚠ **PS5.1 地雷(实测 2026-09-18)**: `[DateTime]::UnixEpoch` 在 .NET Framework 4.8 **不存在**
            #   (静默为 `''` ⇒ 相减时抛 `找不到 op_Subtraction 的重载`)。改用 `[DateTimeOffset]`(4.6+ 有
            #   `ToUnixTimeMilliseconds`) —— 该路径虽有 try/catch 兜底(首次实测正是它把 NA 路径跑通了),
            #   但**不能靠兜底当正常路径**。
            $runStart = [DateTimeOffset]::ParseExact($ts.Substring(0, 14), 'yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture)
            $sinceMs = $runStart.ToUnixTimeMilliseconds() - 300000
            # O-68/D5: helper 的目标路径**带 per-run 后缀**（与站上 `EV_SUF` 同值 ⇒ 同文件）。
            & ssh -o BatchMode=yes -o ConnectTimeout=10 $hostName "bash /tmp/_oc_session_meta.sh '$W' $sinceMs '$W/out/.session-meta.txt$evSuf'" 2>$null | Out-Null
        }
    }
    catch { Write-Host "SESSION_META_WARN: $($_.Exception.Message)" }

    # 6) collect: pull out/.meta + out/.agent-output.txt + out/.accept-output.txt, compute content_digest (M1)
    $outTxt = Join-Path $env:TEMP "agent-cli-out-$ts.txt"
    $accTxt = Join-Path $env:TEMP "agent-cli-accept-$ts.txt"
    $accGoldTxt = Join-Path $env:TEMP "agent-cli-accept-golden-$ts.txt"   # O-12 M4 P2-2: golden output pulled (contract observable)
    # ADR-0005 阶段0 (2026-09-16) 证据回收闭环 —— **5 个小文本件合批单连接回收**。
    #   为什么合批: 实测 Win32-OpenSSH 9.5p1 每次连接 14-17s, 且 ControlMaster 不可用
    #   (getsockname failed: Not a socket) ⇒ 逐个 scp 会把 collect 从 5 次连接抬到 8 次(+50s/run)。
    #   通道: 一条 ssh 跑 `tar|base64`, 文本通道沿用本文件既有手法($promptB64/$ACCEPT_B64),
    #   避免"二进制过 PowerShell 重定向被改写"。
    #   回收物: .meta(判据原始记录) / .prompt.txt(输入全文) / .progress(节拍原文)
    #           / .accept-cmds.txt / .golden-cmd.txt —— 这 5 件此前**从不回收**。
    $evDir = Join-Path $env:TEMP "agent-cli-ev-$ts"
    $metaTxt = Join-Path $evDir '.meta'
    $promptTxt = Join-Path $evDir '.prompt.txt'
    $progressTxt = Join-Path $evDir '.progress'
    $accCmdTxt = Join-Path $evDir '.accept-cmds.txt'
    $goldCmdTxt = Join-Path $evDir '.golden-cmd.txt'
    # O-68/D6: 两处**单独 scp** 的远端路径带 per-run 后缀（本地 TEMP 名不变 ⇒ 归档侧零改动）。
    #   ⚠ 这里用 **PS 变量 `$evSuf`**（不是站上那个 bash 变量 `$EV_SUF`）—— 本行是**主控侧**字符串,
    #     由 PS 插值后交给 scp。⇒ 两者**同值**（都出自 `Get-EvSuffix`）但**语法域不同**, 别互抄。
    scp -q -o BatchMode=yes -o ConnectTimeout=10 "${hostName}:$W/out/.agent-output.txt$evSuf" "$outTxt" 2>$null
    if ($accept.Count -gt 0) { scp -q -o BatchMode=yes -o ConnectTimeout=10 "${hostName}:$W/out/.accept-output.txt$evSuf" "$accTxt" 2>$null }
    try {
        # 逐件 `marker + base64`（**刻意不用 tar**）: Windows 侧 GNU tar 对 `C:\...` 会按 host:path 去连
        #   "C" 主机(需 --force-local), 而 --force-local 又不认反斜杠路径 —— 两坑皆实测踩到。base64
        #   文本通道是本文件既有手法, 且全程不经过本机原生工具的参数解析。
        # ADR-0007 缺口 4: 增 `.workspace-diff.txt`(readonly 卡的"未越界"载体) 入合批通道。
        #   远端已由 `find -newer .run-marker` 产出(见 body 内的采集段); 缺件时下面 else 分支跳过。
        # ADR-0007 缺口 5: 增 `.attach-manifest.txt`(附件**注入字节**的逐文件哈希; 无附件时为**空件**,
        #   仍会发 marker ⇒ 靠下面的**存在性**判定归档, 不靠真值判定)。
        # ADR-0007 缺口 8: 增 `.session-meta.txt`(站上会话库遥测; helper **一定**产出该件, 含"取不到"情形)。
        # O-57-A (2026-09-25): 清单**不在此处手写** —— 与派发前的 reset 共用
        #   `$Script:EV_STAGE_NAMES`（唯一真值；两份枚举漂移是本仓头号失败形态）。
        $evNames = $Script:EV_STAGE_NAMES
        # O-68/D6: 合批的远端路径同样带 per-run 后缀。
        #   ⚠ marker 仍发**基名**（`FILE:<base>`）⇒ 本地侧按基名映射到 runDir 的归档名（归档接口零改动）。
        $evCmd = (($evNames | ForEach-Object { "if [ -f $W/out/$($_)$evSuf ]; then echo FILE:$_ ; base64 -w0 $W/out/$($_)$evSuf ; echo ; fi" }) -join ' ; ')
        $evRaw = @(& ssh -o BatchMode=yes -o ConnectTimeout=10 $hostName $evCmd 2>$null)
        $evBuf = @{}; $evCur = ''
        foreach ($ln in $evRaw) {
            $t = "$ln".Trim()
            if ($t -like 'FILE:*') { $evCur = $t.Substring(5); $evBuf[$evCur] = '' }
            elseif ($evCur -and $t) { $evBuf[$evCur] += $t }
        }
        foreach ($n in $evNames) {
            # ⚠ 缺口 4 实测踩到: 原为 `if ($evBuf[$n])` = **真值**判定 ⇒ **空文件被静默丢弃**
            #   (base64 -w0 对空文件输出空串 ⇒ 值为 '' ⇒ falsy)。而 `workspace-diff` 的"零改动"
            #   恰恰是**空文件** = readonly 卡最正常的结果 ⇒ 该例必被丢。改为**存在性**判定:
            #   marker 行 `FILE:<name>` 只要文件存在就发, 故 ContainsKey 即"远端确有该件"。
            if ($evBuf.ContainsKey($n)) {
                if (-not (Test-Path $evDir)) { New-Item -ItemType Directory -Path $evDir -Force | Out-Null }
                [IO.File]::WriteAllBytes((Join-Path $evDir $n), [Convert]::FromBase64String($evBuf[$n]))
            }
        }
    } catch { Write-Host "EVIDENCE_PULL_WARN: $($_.Exception.Message)" }
    # O-12 M4 P2-2: golden output pulled; TAMPERED path does NOT create the file -> scp NativeCommandError under
    # EAP=Stop would pollute exit (V0 real-run finding 2026-09-09) -> silent catch (missing file is expected there)
    if ($goldenActive) {
        try { scp -q -o BatchMode=yes -o ConnectTimeout=10 "${hostName}:$W/out/.accept-golden-output.txt$evSuf" "$accGoldTxt" 2>$null }
        catch { $accGoldTxt = $null; Write-Host "(golden output absent - expected when TAMPERED/FAIL pre-write)" }
    }
    $queue_s = 0; $run_s = 0; $accept_ok = $null; $accept_golden_ok = $null; $resumeAttempts = $null
    $metaTaskId = ''
    if (Test-Path $metaTxt) {
        $m = Get-Content $metaTxt | Out-String
        if ($m -match 'TASK_ID=(\S+)') { $metaTaskId = $matches[1] }
        if ($m -match 'QUEUE_S=(\d+)') { $queue_s = [int]$matches[1] }
        if ($m -match 'RUN_S=(\d+)')   { $run_s = [int]$matches[1] }      # P2-1: run_s now measured (R1-R0)
        if ($m -match 'ACCEPT_OK=(\d+)') { $accept_ok = [int]$matches[1] }
        if ($m -match 'ACCEPT_GOLDEN_OK=(\d+)') { $accept_golden_ok = [int]$matches[1] }   # O-12 M4
        if ($m -match 'RESUME_ATTEMPTS=(\d+)') { $resumeAttempts = [int]$matches[1] }      # ★ P0 尾款(D4)
    }
    # meta stale guard (O-22): .meta is run-end snapshot; if meta TASK_ID != this run's ts
    # it is a previous run leftover -> annotate (queue/run numbers untrusted), never claimed as live.
    # O-12 P2-1: stale ALSO nulls accept/golden verdicts (fail-safe: stale meta = verdict unknown =
    #            treated as fail, never trusts previous round's old values)
    # O-22 族延伸 (2026-09-23): meta TASK_ID != 本次 ts 时, 同批**固定名媒体**(.progress/
    #   .attach-manifest/.workspace-diff)同样无法自证属于本次 —— 尤其孤儿采样器若仍在写固定名
    #   .progress, 主控拉到的节拍是旧 run 的。据此置空节拍并 WARN(不改 rc; 属覆盖缺口非篡改)。
    $evStale = $false
    if ($metaTaskId -and $metaTaskId -ne "$ts") {
        Write-Host "META_STALE: meta TASK_ID=$metaTaskId != this run ts=$ts (previous-run residual; queue/run omitted)"
        $evStale = $true
        $queue_s = 0; $run_s = 0
        $accept_ok = $null; $accept_golden_ok = $null
        $resumeAttempts = $null   # ★ P0 尾款(D4): 陈旧 meta 的 RESUME_ATTEMPTS 同属"上一轮残留" ⇒ 一并置空
    }
    $contentSha = ''
    $agentOutText = ''
    if (Test-Path $outTxt) {
        $agentOutText = [IO.File]::ReadAllText($outTxt)
        $contentSha = Get-Sha256Text $agentOutText
    }
    # ── C1 (2026-09-21): 把"上下文长度被**明确拒绝**"从 rc=6 里分出来 → rc=14 ──
    # 为什么在此处判(而不是等 fallback 判定时再判): 本行之后 `$code` 会依次被写进
    #   **台账**(L1662 `$line`)、**run.json**(exit_code/status)、`TASK_DONE`、以及 fallback 判定
    #   ⇒ 只在这里改才能让四处**一致**(否则归档说 6、进程返 14 = 自己造一次"rc 不可信")。
    # 两种形态的区分与"只形态 A 改 rc"的理由: 见 Test-CtxOverflowError / Resolve-CtxOverflowCode。
    $isCtxOverflow = Test-CtxOverflowError $agentOutText
    if ($isCtxOverflow) {
        $newCode = Resolve-CtxOverflowCode -code $code -isOverflow $true
        if ($newCode -ne $code) {
            Write-Host "CTX_OVERFLOW: 引擎侧 400(形态A, 引擎健康非死锁) ⇒ rc $code -> $newCode; 换后端无意义, 不触发 fallback"
        } else {
            Write-Host "CTX_OVERFLOW(non-timeout): agent 输出含上下文长度拒绝串, rc=$code 维持不变(仅作诊断, 不改 rc 语义)"
        }
        $code = $newCode
    }
    # O-25 P0-②: parse .progress tail ("t=end bytes=.. bytes_s=..") into per-run throughput baseline.
    $outputBytes = 0; $outputBps = 0
    if ($evStale) {
        # O-22 族延伸 (2026-09-23): 主控侧一致性判据 —— 孤儿采样器若可持续写固定名 .progress,
        #   拉到的节拍是旧 run 的, 无法自证本次。置空并 WARN(不改 rc; 覆盖缺口非篡改)。
        Write-Host "EVIDENCE_STALE: .meta TASK_ID != 本次 ts ⇒ .progress 节拍不可信, 置空"
    } elseif (Test-Path $progressTxt) {
        $lastLine = (Get-Content $progressTxt | Where-Object { $_ -match '^t=' } | Select-Object -Last 1)
        if ($lastLine -and $lastLine -match 'bytes=(\d+).*bytes_s=(\d+)') {
            $outputBytes = [int]$matches[1]; $outputBps = [int]$matches[2]
        }
    }
    # accept gate: remote exit 9 => agent ok but accept criteria failed (DESIGN §8 not exposed; local marker)
    $acceptPassed = $true
    if ($accept.Count -gt 0) { $acceptPassed = ($accept_ok -eq 1) }
    # O-12 P2-3: golden verdict EXPLICIT in status (no longer implicit via exit 9->1 only)
    $acceptGoldenPassed = $true
    if ($goldenActive) { $acceptGoldenPassed = ($accept_golden_ok -eq 1) }
    $codeReal = $code
    if ($code -eq 9) { $code = 1 }  # map accept-gate failure to generic failed for shell return

    # ADR-0007 缺口 5 (2026-09-18): **附件身份** —— 把"当次注入的字节"钉进 run.json。
    #   真值来源 = 站上产的 `out/.attach-manifest.txt`(逐文件 `<sha>  <relpath>`; 在 agent 运行**前**采样,
    #   故记的是"注入的字节"而非 agent 可能改写后的)。摘要由**本侧**计算(单一实现点 Get-Sha256Lines);
    #   复验侧刻意**不重算** —— 重算会引入第二实现点, 而原始件 `attach-manifest.txt` 本身**未被链钉住**
    #   ⇒ 重算也判不出篡改。落进 run.json 后**自动被链钉住**(`.agent-run.json` 在件集内) ⇒
    #   事后想换附件摘要必撞 `digest_mismatch`; 这正是"补哈希"的收益所在。
    #   ⚠ **形状变更**: **有附件的新 run** ⇒ `attach` = 对象数组; 老 run 与 claude 备路仍为**名字数组**。
    $attachEntries = @()
    if ($attachNames.Count -gt 0) {
        $amPath = Join-Path $evDir '.attach-manifest.txt'
        $amMissing = -not (Test-Path $amPath)
        if ($amMissing) {
            Write-Host "ATTACH_MANIFEST_ABSENT: 站上无附件清单(回收缺口) ⇒ 本次附件摘要**不可判**, 记空串(不静默当作通过)"
        }
        $amLines = @()
        if (-not $amMissing) { $amLines = @(Get-Content $amPath -Encoding UTF8 | Where-Object { "$_".Trim() }) }
        $grp = @{}
        foreach ($ln in $amLines) {
            # GNU sha256sum 输出 `<hex>  <relpath>`(文件名含换行/反斜杠时行首带 `\`, 见其 --help)
            if ("$ln" -match '^\\?([0-9a-fA-F]{64})\s+\*?(.+)$') {
                $h = $matches[1].ToLower(); $rel = "$($matches[2])".Trim()
                $top = ($rel -split '/')[0]                 # 首段路径 = 附件名(`docs/inner.txt` -> `docs`)
                if (-not $grp.ContainsKey($top)) { $grp[$top] = New-Object System.Collections.ArrayList }
                [void]$grp[$top].Add("$rel`:$h")
            }
        }
        $orphan = @($grp.Keys | Where-Object { $attachNames -notcontains $_ })
        if ($orphan.Count -gt 0) { Write-Host "ATTACH_MANIFEST_UNEXPECTED: 站上 .attach/ 含未发送条目: $($orphan -join ', ')" }
        foreach ($n in $attachNames) {
            # 组缺失**不报错**: 空目录附件本就没有行 ⇒ files=0 且摘要 = 空行集摘要(确定性)。
            $ls = @(); if ($grp.ContainsKey($n)) { $ls = @($grp[$n]) }
            $sha = ''
            if (-not $amMissing) { $sha = Get-Sha256Lines $ls }
            $attachEntries += [ordered]@{
                name   = $n
                src    = "$($attachSrc[$n])"
                kind   = if ($attachKind[$n]) { $attachKind[$n] } else { 'file' }
                files  = $ls.Count
                sha256 = $sha
            }
        }
    }

    # ── ADR-0007 缺口 8 (2026-09-18): **遥测解析**(站上会话库原件 ⇒ run.json) ──
    #   三态而非二态: `SESSION_FOUND=1` ⇒ 落真实值(source=opencode-session-db);
    #   否则 ⇒ `usage.source='unavailable'` + 告警(**不把 0 当成"用了 0 token"**, 与缺口 4/5 的
    #   "不适用/不可判/可判分开报"同一纪律)。文件缺失同样落入 unavailable 分支(件存在性由合批通道保证)。
    $sessKv = @{}
    $smPath = Join-Path $evDir '.session-meta.txt'
    if (Test-Path $smPath) {
        foreach ($ln in @(Get-Content $smPath -Encoding UTF8)) {
            if ("$ln" -match '^([A-Z_]+)=(.*)$') { $sessKv[$matches[1]] = $matches[2] }
        }
    }
    $sessionId = ''; $tsStart = ''; $tsEnd = ''
    $usageObj = [ordered]@{ source = 'unavailable'; total_tokens = 0; tool_uses = 0 }
    if ($sessKv['SESSION_FOUND'] -eq '1') {
        $sessionId = "$($sessKv['SESSION_ID'])"
        $srcTag = 'opencode-session-db'
        if ("$($sessKv['SESSION_AMBIGUOUS'])" -eq '1') {
            # 站上判据: 仅当**另一会话与本会话时间重叠**才算歧义(与钟无关) ⇒ 背靠背派发不会误报;
            #   真并发(同工作区 readonly 共享锁)才会命中 ⇒ 标注而非假装确定。
            $srcTag = "opencode-session-db(时间重叠 $($sessKv['SESSION_CANDIDATES']) 个会话: 归属不确定)"
            Write-Host "SESSION_META_AMBIGUOUS: 该工作区有与本 run **时间重叠**的会话 ⇒ 遥测归属不确定(已标注)"
        }
        $usageObj = [ordered]@{
            source = $srcTag
            total_tokens = [int](Get-NumOr $sessKv['TOKENS_TOTAL'] 0)
            tool_uses = [int](Get-NumOr $sessKv['TOOL_USES'] 0)
            input = [int](Get-NumOr $sessKv['TOKENS_INPUT'] 0)
            output = [int](Get-NumOr $sessKv['TOKENS_OUTPUT'] 0)
            reasoning = [int](Get-NumOr $sessKv['TOKENS_REASONING'] 0)
            cache_read = [int](Get-NumOr $sessKv['TOKENS_CACHE_READ'] 0)
            cache_write = [int](Get-NumOr $sessKv['TOKENS_CACHE_WRITE'] 0)
            cost = Get-NumOr $sessKv['SESSION_COST'] 0
        }
        foreach ($pair in @(@('TS_CREATED_MS', 'start'), @('TS_UPDATED_MS', 'end'))) {
            if ("$($sessKv[$pair[0]])" -match '^\d+$') {
                # ⚠ 同上: 用 [DateTimeOffset](PS5.1 无 [DateTime]::UnixEpoch)
                $iso = [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$sessKv[$pair[0]]).ToLocalTime().ToString('o')
                if ($pair[1] -eq 'start') { $tsStart = $iso } else { $tsEnd = $iso }
            }
        }
    }
    else {
        Write-Host "SESSION_META_UNAVAILABLE: 站上未取到本 run 会话遥测(helper/会话库/窗口不匹配) ⇒ usage.source=unavailable(**不猜数**)"
    }

    # 8) ledger line FIRST (G13) -- fixed to sandbox-writable d:\RPC zone (O-04: projRoot not
    #     sandbox-safe). Run ledger before any agent-out write so a collect crash (startup-
    #     injected sandbox whitelist w/o D:\Paper\agent-out) never loses the run record.
    $ledger = Resolve-LedgerPath -Proj $proj
    # 批B / 缺口6 (2026-09-18): 原为硬编码 `0,0` ⇒ 台账 queue_s/run_s **恒 0**, 与 run.json
    #   和 .meta 直接矛盾(已被 ADR-0007 阶段 0.5 夹具当场复现: 台账 `0,0` 而 .meta=QUEUE_S=2/RUN_S=19)。
    #   `$queue_s/$run_s` 在上方 meta 解析段(L1165-1183)已就绪; META_STALE 时二者已被主动归零,
    #   故与 run.json 的取值保持一致。**注**: claude 本地备路**不在本修范围** —— 其 .meta 本就写
    #   QUEUE_S=0(本地执行无远端队列), 台账/run.json 同为 0, 自洽。
    $line = "$ts,$proj,$id,$sens,$code,$queue_s,$run_s"
    $ledgerOk = Add-LedgerLine -Path $ledger -Line $line -GuardSink $d7t   # ★ 顺带记 `I1` 的三态码
    if (-not $ledgerOk) { Write-Host "LEDGER_WARN: append failed after 10 retries (F-4: 并发追加有互斥+退避)" }

    # 7) .agent-run.json under <proj>/agent-out/<ts>/ (DESIGN §6.2)
    #    Hardened in try/catch: if agent-out is not sandbox-writable (new host session), we
    #    still surface TASK_DONE + a COLLECT_FAIL marker and keep the exit code semantics.
    $collectOk = $true
    try {
        $projOutRoot = Join-Path $projRoot 'agent-out'
        if (-not (Test-Path $projOutRoot)) { New-Item -ItemType Directory -Path $projOutRoot -Force | Out-Null }
        $runDir = Join-Path $projOutRoot $ts
        New-Item -ItemType Directory -Path $runDir -Force | Out-Null
        # ADR-0007 前置: 归档**卡字节**(卡会改 ⇒ 只记 hash 无法复跑; 与 prompt.txt 同族但含 front-matter)
        if ($cardId.path -and (Test-Path -LiteralPath $cardId.path)) {
            Copy-Item -LiteralPath $cardId.path -Destination (Join-Path $runDir 'card.md') -Force | Out-Null
        }
    }
    catch {
        $collectOk = $false
        $runDir = "$projRoot\agent-out\<$ts>"
        Write-Host "COLLECT_FAIL: cannot create agent-out dir: $($_.Exception.Message)"
    }
    $run = [ordered]@{
        proj = $proj
        task_id = "task-$ts"
        cli = 'opencode'
        model = $id
        sensitivity = $sens
        readonly = $readonly
        # ADR-0007 缺口 8: 会话 id / 用量 / 时间戳 —— 源为**站上 opencode 会话库**(见上方遥测解析段);
        #   取不到时 session_id='' 且 usage.source='unavailable'(**不猜数**)。
        session_id = $sessionId
        exit_code = $code
        status = if ($code -eq 0 -and $acceptPassed -and $acceptGoldenPassed) { 'completed' } elseif ($code -eq 6) { 'timeout' } else { 'failed' }
        # A1 / ADR-0009 §2: D6/D7 层级归属（**派发前**求值，见本函数前段 `$boundary`）。
        #   可选键：存量 run.json 无此键 ⇒ 消费者须容忍缺键；卡未声明三键 ⇒ resolved=false（不假装已判）。
        boundary = $boundary
        content_digest = "sha256:$contentSha"
        # 缺口 8: 形状升级 —— 除 total_tokens/tool_uses 外含 breakdown + `source`(血缘: 会话库 vs 取不到)
        usage = $usageObj
        queue_s = $queue_s
        run_s = $run_s
        slot = $slotGate
        output_bytes = $outputBytes
        output_bps = $outputBps
        timestamp_start = $tsStart
        timestamp_end = $tsEnd
        prompt_sha256 = "sha256:$promptSha"
        # ADR-0007 前置(2026-09-18): 卡身份 —— 与 prompt_sha256 同族, 但**卡决定 prompt 自己**
        #   (最大的注入物); 落进 run.json ⇒ 自动被证据链钉住。原始件另存 runDir `card.md`。
        card = $cardId
        # ADR-0007 缺口 5: 有附件时为**对象数组** {name,src,kind,files,sha256}(摘要源于站上清单);
        #   无附件时 `[]`(与老形状一致)。消费方需按"对象数组 / 名字数组"两种形状处理(见 ARCHITECTURE §6)。
        attach = $attachEntries
        profile = [ordered]@{ name=$prof.profile; context=$prof.context; max_output=$prof.max_output;
                              thinking=$prof.thinking; template=$prof.template; reasoning_format=$prof.reasoning_format;
                              flavor=$prof.flavor; source=$prof.source }
        accept = [ordered]@{ cmd = $accept; passed = $acceptPassed }
        collect = if ($collectOk) { 'ok' } else { 'failed' }
    }
    # D7-P3-1 / O-190：快照是**新事实**（additive；旧消费者忽略缺键）
    if ($loadedSnapshot) { $run['loaded_snapshot'] = $loadedSnapshot }
    # ADR-0007 阶段 1 + 路B(2026-09-18): evidence-manifest 落 run.json。
    #   阶段1 时是"卡声明什么就照收什么"; 路B 改为**框架基线合并** ——
    #   框架固定件由 `Get-FrameworkSubjects`(产出方)声明一次, 卡只声明卡特有件。
    #   ⇒ **卡不写 manifest 也能得到 v2**(逐件被链钉住), 这正是把 71 个 v1 真实 run 拉进
    #     可重放性判定面的手段; 写了 manifest 的卡与基线**去重合并**(见 Merge-EvidenceSubjects)。
    #   ⚠ 后果(刻意接受): 新 run **一律带此键** ⇒ 一律走 recipe v2。老 run.json 形状不受影响
    #     (历史条目自带 recipe, 按条目分派 ⇒ 无需重建链, 见 cluster.py 的 recipe 分派注释)。
    #   仍保留"非空才落"的守卫: 若某天基线被清空, 宁可退回 v1 也不要落一个空 subjects
    #     (空 subjects + recipe v2 = `_run_digest` 返回 None ⇒ verify 报 manifest_missing FAIL)。
    $evm = $fm['evidence-manifest']
    $mergedSubjects = @(Merge-EvidenceSubjects @($evm['subjects']) $accept $goldenActive)
    if ($mergedSubjects.Count -gt 0) {
        $mergedVer = "$($evm['version'])".Trim()
        if (-not $mergedVer) { $mergedVer = '1' }   # 卡未写 version ⇒ 取 1(基线 = 框架件, 与阶段1 同代)
        # 2026-09-23 (O-29 / D6-P1-1): 加 `framework_version` —— **框架期望件集的版本**
        #   (与卡的 `version` 区分: 后者是卡声明的 manifest 版本)。
        #   消费者: cluster.py 的 `_gap_key` 用它给 gap key 分桶 ⇒ 判据演化后历史 gap 与新 gap 不再混淆。
        #   当前代 = '2': accept-* 与 golden-cmd 改为**条件列**这一代(O-29)。
        $run['evidence_manifest'] = [ordered]@{ version = $mergedVer; framework_version = '2'; subjects = $mergedSubjects }
    }
    # O-12 M4: accept_golden contract field (only when golden active; optional key, backward compatible)
    if ($goldenActive) {
        $run['accept_golden'] = [ordered]@{
            cmd = @($g.cmd)
            passed = ($accept_golden_ok -eq 1)
            source = 'golden'
            hidden_from_model = $true        # inv 1 extension: golden content never entered prompt
            # ADR-0005 D3 (2026-09-16): 当次注入的权威 checksum **只记于此** —— 此前只在主控变量+远端
            #   脚本字面量里, 事后无法回答"这次跑的是不是我期望的那份 golden"。不另立 .sha256 文件
            #   (避免第二定义点); 复验时用 `echo "<sha>  <base>" | sha256sum -c` 动态生成即可。
            sha256 = $goldenSha
            base = $goldenBase
        }
    }
    if ($collectOk) {
        try {
            # ⚠ **归零纪律**(2026-09-18 实测事故, 见 ADR-0007 缺口 5): 本函数**只有 `$code` 该进管道**,
            #   任何未被 `Out-Null` 吸收的 cmdlet 输出都会**混进返回值**(调用方 `$code = Invoke-Task …`)。
            #   实测: 环境层 `Remove-Item` 包装器在"回收站失败"时往管道吐了 `$null` ⇒ 契约字段畸形。
            #   ⇒ 本段所有 `Move-Item`/`Copy-Item`/`Remove-Item` 一律 `| Out-Null`(它们本就无返回值语义)。
            # ── ★★ B3（2026-10-01）：`PRH` 两侧事实随 run 记录落档（契约 §1.6「落地状态」①）──────
            # ★ 就落在**既有**写出点上（与 P3 的 RunReport 同一处）⇒ **不另起第二个写出点**
            #   （"同一事实两处表达"是本仓头号失败形态；claude 备路同样处理）。
            # ⚠ 归零纪律：赋值语句无管道输出 ⇒ 安全。
            $d7h = Resolve-D7Hosts -Station $station
            $run['exec_host'] = $d7h.exec_host; $run['arbiter_host'] = $d7h.arbiter_host
            # ── ★★ B 段（2026-10-01）：**D7 协议 P3 回收**（工作站产出 `RunReport`）────────────
            # ★ 契约 §1.1 的 ★：`RunReport` **刻意不含 `verdict`**（**产出方不得自评**，红线 1）——
            #   故 `New-RunReport` 里**没有**这个字段（判据见到它即拒）。
            # ★ 灰度期只报不阻断（口径与收紧条件同 P0，见契约 §1.6）；
            #   ⚠ 本块在**归零纪律**内 ⇒ 调用一律 `| Out-Null`（不许有对象混进返回值）。
            # ★★ 2026-10-01 **顺序承重**（同 `O-139`）：P3 报数**必须挪到写盘之前** ——
            #   否则 `RUNREPORT.*` 那两码**赶不上这次写盘**（review 侧首版就是这么错的）。
            $d7rr = New-RunReport -Run $run -RunDir $runDir -Attempt $(if ($null -ne $resumeAttempts) { $resumeAttempts + 1 } else { 0 })
            Write-D7Report -Kind 'RunReport' -Obj $d7rr['report'] -Gaps $d7rr['gaps'] -Tag 'RUNREPORT' -Card $card `
                           -GuardSink $d7t | Out-Null
            # ★ task 侧报数落点（与 review 侧同款"跑过才加"；此处 sink 至少含 P0 与 `I1` ⇒ 必非空）
            if ($d7t.Count -gt 0) { $run['d7_guard'] = $d7t }
            # ── ★★ X1 甲（2026-10-20 · 用户裁「按建议方案执行 R4 和 X1 的裁定与落地」）──────────
            #   出网档**选站**的 run 级留痕。★ 落点刻意与上面 `exec_host`/`d7_guard` 同处
            #   = **先注入、后写盘**（下一行 `Set-Content` 才是写盘）。
            #   ⚠ **不可"事后写"**：`.agent-run.json` 的**字节**被 `review.json.l1.record_sha256` 钉住
            #     ⇒ 事后补键会当场自伤该凭据（`O-139` 已把这件事写死）。
            #   ★ "跑过才加"（同 `d7_guard`）：只有默认出网档派发才有该段（`$egressPick` 见本函数前段）。
            if ($egressPick) { $run['egress_pick'] = $egressPick }
            # ★★ R7（2026-10-20 · 用户裁「(a)=(a-1) 端到端连通探针 · (b)=(b-1) 保持人工」）：
            #   降级留痕段 —— **同址同法**（先注入、后写盘；"跑过才加"）。
            #   ★ 只有"默认出网档 + 探针未通过"才有该段（`$egressDegrade` 见本函数前段）
            #     ⇒ 非默认出网档 / 探针通过 ⇒ 键**不出现**。
            if ($egressDegrade) { $run['egress_degrade'] = $egressDegrade }
            # ★★ 2026-10-13 晚（P0 尾款「另起一件」）：`RUNREPORT` 已转硬拒 —— 信封判据拒 ⇒ **拒收**
            #   （`return 3` = 该 run 记录**不落盘**；落点在下一行写盘**之前** ⇒ 与 VD 同形）。
            #   条件 = 唯一开关点 `Resolve-D7HardReject` ∧ sink 实读（必须在 `Write-D7Report` 之后）。
            if ((Resolve-D7HardReject -Tag 'RUNREPORT') -and ([int]$d7t['RUNREPORT.envelope'] -eq 1)) {
                Write-Host "D7_RUNREPORT_REJECT_HARD: RunReport 信封判据拒 ⇒ **拒收**（裁 A-甲 · P0 尾款 2026-10-13）[exit 3]"
                return 3
            }
            $run | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $runDir '.agent-run.json') -Encoding utf8
            Write-D7GuardSink -Dir $runDir -Sink $d7t   # ★ ADR-0017 P-2：拦截读数落盘（零行为变化）
            # move pulled output into runDir
            if (Test-Path $outTxt) { Move-Item $outTxt (Join-Path $runDir 'agent-output.txt') -Force | Out-Null }
            if (Test-Path $accTxt) { Move-Item $accTxt (Join-Path $runDir 'accept-output.txt') -Force | Out-Null }
            if (Test-Path $accGoldTxt) { Move-Item $accGoldTxt (Join-Path $runDir 'accept-golden-output.txt') -Force | Out-Null }   # O-12 M4 P2-2
            # ADR-0005 D1/D2/D4a (2026-09-16) 证据回收闭环: 判据记录 / 节拍原文 / 输入全文 / 命令清单
            #   一并归 runDir(**原文照收**, 不改写不规范); Move 即同时完成 TEMP 清理(D4a)。
            if (Test-Path $metaTxt) { Move-Item $metaTxt (Join-Path $runDir 'judgment-record.txt') -Force | Out-Null }
            if (Test-Path $progressTxt) { Move-Item $progressTxt (Join-Path $runDir 'progress-trace.txt') -Force | Out-Null }
            if (Test-Path $promptTxt) { Move-Item $promptTxt (Join-Path $runDir 'prompt.txt') -Force | Out-Null }
            if ($accCmdTxt -and (Test-Path $accCmdTxt)) { Move-Item $accCmdTxt (Join-Path $runDir 'accept-cmds.txt') -Force | Out-Null }
            if ($goldCmdTxt -and (Test-Path $goldCmdTxt)) { Move-Item $goldCmdTxt (Join-Path $runDir 'golden-cmd.txt') -Force | Out-Null }
            # ADR-0007 缺口 4: readonly 卡的"未越界"载体 —— console 侧**有则收**(缺件时不动)。
            # ⚠ 原注释写"非 readonly 卡本就没有", **与实测不符**(2026-09-18 复核): 以缺口 4 落地界
            #   `202609181119254134` 划开, 界之后 **13/13** 个 run 全带该件(含 10 个非 readonly,
            #   零例外) ⇒ 站上是**无条件产出**的。不要用它反推 readonly(判 readonly 看 run.json)。
            $wdSrc = Join-Path $evDir '.workspace-diff.txt'
            if (Test-Path $wdSrc) { Move-Item $wdSrc (Join-Path $runDir 'workspace-diff.txt') -Force | Out-Null }
            # A2 (2026-09-29): 执行侧**过程留痕**原件 → runDir（5 项; `[tool]` 恒标 uncore 如实标注）。
            #   合批拉回清单由 `$Script:EV_FILES` 派生（IX）⇒ 此处只做"搬进 runDir"的归档命名。
            $etSrc = Join-Path $evDir '.executor-trace.txt'
            if (Test-Path $etSrc) { Move-Item $etSrc (Join-Path $runDir 'executor-trace.txt') -Force | Out-Null }
            # ADR-0007 缺口 5: 附件清单原件(逐文件 `<sha>  <relpath>`) —— **下钻**用(是"哪份附件里的哪个
            #   文件"的原始证据)。⚠ 本件**未被链钉住**(被钉住的是 run.json 里的摘要), 故"本件 ↔ 摘要"
            #   是否自洽**只能在人/工具侧核对**, 该上限已记入 ADR-0007/ARCHITECTURE。
            $amSrc = Join-Path $evDir '.attach-manifest.txt'
            if (Test-Path $amSrc) { Move-Item $amSrc (Join-Path $runDir 'attach-manifest.txt') -Force | Out-Null }
            # ADR-0007 缺口 8: 遥测原件(会话库取数结果) —— 与 run.json 的解析值**同源**, 便于人/工具复核
            #   (解析若被误改, 可直接比对原件; 摘要未被链钉住 ⇒ 该上限同 attach-manifest, 见 ADR-0007)
            $smSrc = Join-Path $evDir '.session-meta.txt'
            if (Test-Path $smSrc) { Move-Item $smSrc (Join-Path $runDir 'session-meta.txt') -Force | Out-Null }
            # ★ O-136 ① (2026-10-12): D7 站上**相流水**原件（追加式）—— **原文照收**（本件不入链、无 digest 需求）。
            $phSrc = Join-Path $evDir '.d7-phases.txt'
            if (Test-Path $phSrc) { Move-Item $phSrc (Join-Path $runDir 'd7-phases.txt') -Force | Out-Null }
            # O-40/A-1 (2026-09-24): **产物拉回** —— 卡声明的 `state`(站上相对工作区路径) 白名单 scp 到 runDir。
            #   path = runDir 落盘名(A-① 语义); state = 站上源位置; 有 state 的 subject 才触发远端拉取。
            # ★★ 2026-10-23 (O-29 同族②): 判据本体已抽到 `Invoke-EvmStatePull`（**唯一实现点**）——
            #   本路与 claude 备路共用同一套「字符集白名单 + `.run-marker` 窗口三态 + 解析名复校验」。
            #   ⚠ 此段**不得**再内联第二份枚举/唯一性/拷贝逻辑（那正是本次修掉的"备路整段缺失"成因）。
            Invoke-EvmStatePull -Subjects $fm['evidence-manifest']['subjects'] -RunDir $runDir `
                                -WorkRoot $W -HostName $hostName | Out-Null
            # D4a: 合批暂存目录(5 个小件已 Move 走)一并清掉, 不留 TEMP 残留
            if (Test-Path $evDir) { Remove-Item $evDir -Recurse -Force -ErrorAction SilentlyContinue | Out-Null }
            # O-46 缓解② (2026-09-24, **核心防御**): 失败 run 归档成功 → 主动清理远端残留**声明产物**。
            #   B2 实测失败 run 残留 `out/<subject state>` 是下一轮 accept&EVM **命中旧产物**的假绿外因。
            #   此处证该件已入库到 runDir 之后清理远端工作副本 ⇒ 消除源头且不触"collect 失败不得清理"约定。
            #   待删路径全部单引号包裹(bash 内 `''` 转义单引号) + `rm -f -- "$f"` ⇒ 注入面收敛, 非拼接执行。
            # ★★ O-73 (2026-09-25) —— **清理面就地收窄**（原 `$del` 还有 4 项, 两条理由各自独立成立）:
            #   ① **去掉 `.agent-lock` / `.agent-state.json`**: 失败方 `rm` = **unlink 目录项**, 而 `flock` 的互斥
            #      是**绑在 inode 上**的 ⇒ 并存的持有者仍在锁**那个** inode, 后来者却能在**新** inode 上取锁成功
            #      ⇒ **排他被静默降级**（可达序 = 两个 shared 只读 run 并存 ∧ 其一失败 ⇒ 第三方 "exclusive"
            #      与两个活着的 shared 并存）。旁证: O-72 抓到的孤儿 `fd 9 = .agent-lock (deleted)`。
            #   ② **去掉 `out/.meta` / `out/.progress`**: D4(per-run 命名)之后它们**已不是本 run 的件** ——
            #      去删它们 = 删**别人的**/历史残留 = 与 D2 刚移除的 `$evRmCmd` **完全同类**(破坏性删除+跨 run 语义)。
            #   ⚠ **保留 `out/<subject state>`**: 卡的产物**不是** per-run 命名的(§36.E①) ⇒ "失败 run 清掉自己的
            #      产物、免得下轮 accept 命中旧产物"**仍然有意义**。
            if ($code -ne 0) {
                $del = @()
                foreach ($evmSub in @($fm['evidence-manifest']['subjects'])) {
                    $st = ([string]$evmSub['state']).Trim()
                    if ($st -and $st -like 'out/*') { $del += $st }
                }
                $body = "cd `"$W`"`n"
                if ($del.Count -gt 0) {
                    $safef = $del | ForEach-Object { "'" + ($_ -replace "'", "''") + "'" }
                    $body += "for f in $($safef -join ' '); do [ -e `"`$f`" ] && rm -f -- `"`$f`"; done`n"
                }
                # O-59/T1 (2026-09-25): 本 run 的**私有中转目录**也要清 —— 正常路径由锁内落盘段删
                #   (`rm -rf "$STAGE"`), 但**失败路径可能走不到那一步**(如 LOCK_HELD 早退) ⇒ 在此兜底。
                # ⚠ **必须用本 run 的 token**, 绝不能用通配 `/tmp/agent-stage-*` —— 那会**误删并发 run 的中转**。
                $body += "rm -rf `"/tmp/agent-stage-$($Script:RUN_TOKEN)`""
                try { Invoke-RemoteScript -HostName $hostName -ScriptBody $body | Out-Null }
                catch { Write-Host "O46_CLEAN_WARN: 远端清理失败(非阻断): $($_.Exception.Message)" }
                # 把**射程**也打成可观测行 —— 否则后来者只能从"少了 3 项"推断, 而"没清"与"刻意不清"长得一样
                # (本仓头号形态: 把两件事说成一件)。
                Write-Host "O46_CLEAN: 失败 run 已清理远端声明产物 $($del.Count) 项 + 私有中转"
                Write-Host "O46_CLEAN_SCOPE: 按 O-73 刻意**不删** .agent-lock / .agent-state.json (unlink 会致并发持锁者失效) 与 out/.meta / out/.progress (D4 后非本 run 件)"
            }
            # 2026-09-23 (F-2) **已删除**此处原有的一行:
            #   Remove-Item (Join-Path $projRoot 'agent-out\.agent-run.json') -ErrorAction SilentlyContinue
            # 取证(全文件仅此一处引用该**共享固定名**路径, 且**无任何写入方** —— 本函数写的是 per-`<ts>` 的
            #   `$runDir\.agent-run.json`) ⇒ 它是**死路径清理**: 删不到东西, 却制造"共享固定路径是活路径"的
            #   错误印象(审查误导), 且 `-ErrorAction SilentlyContinue` 掩盖一切。
            # ⚠ 若将来有人恢复写该共享名(回滚/分支), 它会**立刻变成真破坏**(并发时删掉他人 run 记录) ⇒ 索性删除。
            # 护栏: tests/test_cli_concurrency_guards.py 静态断言该共享名不再出现。
        }
        catch {
            $collectOk = $false
            Write-Host "COLLECT_FAIL: agent-out write failed: $($_.Exception.Message)"
        }
    }
    # ADR-0005 D4c (2026-09-16): collect 失败时**不得清理** —— 归档路径已失效, 此时清掉就是
    #   "既没归档又被删"。保留原地的证据并打印可寻路径(可 grep)。注: 本分支无法低成本端到端
    #   验证(派发前的 Assert-AgentOutWritable 探针会先拦住多数情形), 属代码走查, 见 ADR 后果段。
    if (-not $collectOk) {
        $left = @(@($outTxt, $metaTxt, $promptTxt, $accTxt, $accCmdTxt, $accGoldTxt, $goldCmdTxt, $progressTxt) |
                  Where-Object { $_ -and (Test-Path $_) })
        if ($left.Count -gt 0) { Write-Host "EVIDENCE_LEFT_IN_TEMP=$($left -join ';')" }
    }

    # (ledger already written above, before collect - G13/O-04)
    Write-Host "TASK_DONE dir=$runDir exit=$code prompt_sha256=sha256:$promptSha content_digest=sha256:$contentSha"
    Write-Host "ledger+=$line"
    # O-15/AUDIT (2026-09-21): **自动 fallback** —— 仅当显式 -AutoFallback 且主路确走 opencode
    #   ($effectiveCli='opencode')且 rc 命中"引擎死锁/超时"(rc=6)时才转本地 claude 备路。
    #   ⚠ 归零纪律: 本函数只有返回值进管道(见 L1634 注); Invoke-Task-Claude 自身已 Out-Null 收敛,
    #   `return (…)` 只会吐其 int 返回值, 不会污染调用方 `$code = Invoke-Task …`。
    #   ⚠ 刻意只对 `effectiveCli -eq 'opencode'`: 若卡/路由本就选 claude(或其自身超时)则**不二次转发**。
    if ($AutoFallback -and $effectiveCli -eq 'opencode' -and (Test-FallbackEligible $code)) {
        # ⚠ P0 止血 (2026-09-21, 安全策略洞 · 出网路径②): 上游闸判的是**主路 route 那个后端**
        #   (站上本地引擎 ⇒ 不出网 ⇒ 放行), 而**兜底的目标后端不是它** —— 是控制台本地 claude
        #   ⇒ OpenRouter **云端** ⇒ `local-only` 的 prompt 会**实际出网**。故**必须在调用点也判**
        #   (Invoke-Task-Claude 内那道守"直接入口", 这道守"自动兜底入口" —— 只判一处会漏)。语义: **拒绝兜底**(fail-closed,
        #   不是"兜底到别处")。返回 4 而**不是**原 rc —— 刻意让"策略拒绝"盖过"超时": 否则调用方
        #   只看到 timeout 会**换站重试**(每次重试都要再跑一遍本地引擎), 策略事件被埋掉。
        #   原 rc 已在上一行 `TASK_DONE … exit=$code` 打印, 未丢失。
        # ⚠ **必须用 `$taskModel`(顶部快照), 不能用 `$m`** —— 后者已被 collect 段改写为 .meta 全文
        #   (2026-09-21 真实站实弹实测踩到, 见上方快照处注释)。
        # 备路模型: **不能透传主路型号** —— 主路型号(如 gpt-oss-20b)解析出 station='B'、且是 `local/*`,
        #   而 claude 站上分支在**非 local-only** 下会用 OpenRouter ⇒ `local/*` id 会被
        #   `REJECT claude-station-egress-local-id (exit 4)` 前置拒掉 ⇒ 备路等于白切。故按语义切到 claude 备路型号:
        #   ⚠ 2026-09-25 更正: 旧文本说"只接受 station='' 的路由, 否则被 `REJECT claude-station` 拦掉" ——
        #     那道闸已撤除(站上 claude 现可用 OpenRouter); 但"**不透传主路型号**"这条结论**不变**,
        #     只是理由从"跨站违规"变成"本地 id 打不了 OpenRouter"。
        #   默认 ROUTE_TABLE 的 `claude`(=**thinkingmachines/inkling:free**, OpenRouter 可服务;
        #   2026-09-21 实测修正: 原值 `claude-sonnet-4-5` 是 Claude 原生 id ⇒ 经 OpenRouter 被路由到
        #   真实 Anthropic 上游 ⇒ **403 地区墙**, 见 ROUTE_TABLE 处注释), 可用 env `AGENT_FALLBACK_MODEL` 覆盖。
        $fbModel = if ($env:AGENT_FALLBACK_MODEL) { $env:AGENT_FALLBACK_MODEL } else { 'claude' }
        $rej = Get-SensitivityBackendReject -sensitivity $sens -backendEgress $true
        if ($rej) {
            Write-Host "AUTO_FALLBACK: opencode rc=$code -> REFUSED (sensitivity=$sens, backup=$fbModel)"
            Write-Host "REJECT $rej (fallback, $fbModel) exit 4 - no override channel (owner-policy)"
            return 4
        }
        Write-Host "AUTO_FALLBACK: opencode rc=$code -> local claude backup (explicit -AutoFallback)"
        Write-Host "AUTO_FALLBACK_MODEL: $taskModel -> $fbModel"
        return (Invoke-Task-Claude -proj $proj -card $card -model $fbModel -sensitive $sens -attach $attach -complexity $complexity -taskType $taskType -AvoidStation $station -GuardSink $d7t)
    }
    return $code
}

# ---------------- O-26 Split-Dispatcher (2026-09-12) ----------------
# 单任务分解派发并行: 主卡 front-matter `decompose:` 有序列表 => N 子卡, 跨站各 1 派发并行.
# 复用(非新建)现有 task cmd 全链: 每个子卡 = 独立 `agent-cli task --RemoteHost <站>` 子进程.
# round-robin 把 N 分片轮询分配到 A/B/C(物理上界 3, O-18 铁律: cross-station each 1).
# readonly 轻量 Merge: 收集各子卡 terminal product(agent-output.txt/accept-output.txt) 按分片序拼装.
# 写型/强依赖任务不拆(O-26 判定: 只拆"可切分 readonly 大任务")。
# ★★ O-141 P0（2026-10-05）：`split` 的**派发计划** —— **唯一定义点**（纯函数 ⇒ 夹具可离线真跑）。
#   为什么要有它：容量（站 × 腿）与"片→站"映射原先**内联在 `Invoke-SplitTask` 里**，其中站位映射曾写成
#   **硬编码 `$i % 3`**（两处）⇒ ★ **池大小一变就静默错位**（映射到不存在的下标/重复站）。**收敛到此处**。
#   口径（写死）：
#     · 容量 = `StationPool.Count * LegsPerStation` —— ★ **是【派发策略】上界，不是物理上界**：
#       本地腿受 `O-18`（跨站各 1）约束 · 出网腿受**出网速率**（`ADR-0003`：20 请求/分 —— ★ **出处 = 官方文档面（E3）**，且**官方未写 per account**）约束。
#     · `LegsPerStation` 缺省 **1**（两种腿均指向"每站每刻约 1 条在飞"）；★ **升 2 须先有 O-141 P0② 实测**，
#       否则 = **凭空取数**（`O-126`），且会**超发各账户配额**。
#     · 片→站映射 = `Pool[$i % Pool.Count]`（**必须走 `.Count`**，不得写字面量）。
function Get-SplitDispatchPlan {
    param(
        [int]$Width,
        [string[]]$StationPool = $Script:STATION_POOL,
        [int]$LegsPerStation = 1
    )
    if ($LegsPerStation -lt 1) { $LegsPerStation = 1 }
    $pool = @($StationPool | Where-Object { $_ })       # 滤空串 ⇒ 池为空时不崩
    $cap = $pool.Count * $LegsPerStation
    $assign = @()
    if ($pool.Count -gt 0) {
        for ($i = 0; $i -lt $Width; $i++) { $assign += $pool[$i % $pool.Count] }
    }
    return [pscustomobject]@{
        ok          = (($pool.Count -gt 0) -and ($Width -le $cap))
        capacity    = $cap
        assignments = $assign
    }
}

function Expand-DecomposeSubject {
    # ── ★★ 2026-10-13（P1 · `CONCLUSION #6` 兑现 · 载体【选项①】）─────────────────────────────
    # 语义真值 = 结论契约 §6.2（五条定案）；本函数 = **唯一解析点**（同 `Get-SplitDispatchPlan` 同族：纯函数 ⇒ 可离线单测）。
    # 形态：`subject=<X> | <task>`（前缀**可缺省** —— 附加式，存量卡零影响）。
    #   · 有前缀 ⇒ @{ subject=<X>;  task=<task> }
    #   · 无前缀（或没写 `|`）⇒ @{ subject=''; task=<原文> } ⇒ join 侧计「**未声明**」（fail-closed，见 Resolve-SplitJoin）
    # ⚠ **不做任何归一/推断**（"这俩是不是同一件事"是**语义**判断 ⇒ 归声明面；`O-126` 禁阈值/相似度）。
    # ── ★★ 2026-10-16（方案 `a`）：追加**可选**前缀 `needs=<s1,s2>`（分片依赖声明）────────────
    #   ★ 2027-01-02（P-008 乙 · DESIGN §1.3-S1）：语义改为**数据依赖**（撤销 2026-10-16「对执行零影响」旧口径）；
    #     本函数只**解析**，完整性判据 = `Resolve-SplitNeeds`（另处，纯函数）；带 `needs` 的执行见 `Invoke-SplitTask`（乙期拒绝）。
    #   解析 = **剥前缀循环**（键 ∈ {subject, needs}，可任意顺序/可缺省；**同一键只解析一次** ⇒
    #   第二个 `subject=` 归 task，保旧语义）。★ **旧语法逐字不变**（旧 `subject=X | task` 与裸字符串的
    #   subject/task = 原值，仅**多一个** `needs` 键）。
    param([string]$Item)
    $s = [string]$Item
    if (-not $s) { return @{ subject = ''; needs = @(); task = '' } }
    $rest = $s.Trim()
    $subject = ''; $needs = @(); $seen = @{}
    while ($true) {
        $m = [regex]::Match($rest, '^\s*(subject|needs)\s*=\s*([^|]*?)\s*\|\s*(.+)$')
        if (-not $m.Success) { break }
        $k = $m.Groups[1].Value
        if ($seen.ContainsKey($k)) { break }          # 同一键只解析一次 ⇒ 第二个 subject= 归 task（保旧行为）
        $seen[$k] = $true
        $v = $m.Groups[2].Value.Trim()
        if ($k -eq 'subject') { $subject = $v }
        else { $needs = @($v -split '\s*,\s*' | Where-Object { $_ -ne '' }) }
        $rest = $m.Groups[3].Value
    }
    return @{ subject = $subject; needs = @($needs); task = $rest }
}

function Resolve-SplitJoin {
    # ── ★★ 2026-10-13（P1 · `CONCLUSION #6` 兑现）：**跨片汇聚（join）判定核**（纯函数）──────
    # 语义 = 结论契约 §6.2：**归并者 = 主控站**（本函数只在 `Invoke-SplitTask` 内被调 ⇒ 角色天然正确）·
    #   片间**不共享锚点** ⇒ **不得借用 `Merge-JudgeFindings` 的锚点对齐**（§6.2-2 逐字）—— 本函数**只用声明式 `subject`**。
    # ★★ **fail-closed 不变量（§6.2-4）**：`subject` 缺/未声明 ⇒ 报「未声明」，**绝不许**当作「无冲突」。
    # ⚠ **禁任何阈值 / 相似度**（`O-126`）：只做**字符串全等**分组 + 计数，**不判"像不像"**。
    # 输入：@( @{ idx; station; rc; subject } … )；`subject` 来自各片声明面（`decompose:` 条目经 `Expand-DecomposeSubject`）。
    # 输出：@{ n; declared; undeclared[]; undeclared_count; same_subject_groups[]; status = 'undeclared'|'ok' }
    #   · `same_subject_groups` = 同一 subject 下 **≥2 片** 的分组（= **潜在冲突，只报出**；谁对谁错属**领域语义**，契约 §6.2-3）。
    param([object[]]$Shards)
    $rows = @($Shards)
    $und = @(); $bySub = [ordered]@{}
    foreach ($r in $rows) {
        $sub = [string]$r['subject']
        if ([string]::IsNullOrWhiteSpace($sub)) { $und += ('#' + [string]$r['idx'] + '@' + [string]$r['station']); continue }
        if (-not $bySub.Contains($sub)) { $bySub[$sub] = @() }
        $bySub[$sub] += [int]$r['idx']
    }
    $groups = @()
    foreach ($k in @($bySub.Keys)) {
        if (@($bySub[$k]).Count -ge 2) { $groups += @{ subject = [string]$k; shards = @($bySub[$k]) } }
    }
    return @{
        n = $rows.Count; declared = ($rows.Count - $und.Count); undeclared = @($und); undeclared_count = $und.Count
        same_subject_groups = @($groups); status = $(if ($und.Count -gt 0) { 'undeclared' } else { 'ok' })
    }
}


function Resolve-SplitNeeds {
    # ── ★★ 2026-10-16（方案 `a`）：分片**依赖声明**（`needs=`）的**完整性校验**（纯函数，离线可单测）──
    # ★ 2027-01-02（P-008 乙 · DESIGN §1.3-S1）：`needs=` = **数据依赖**（撤销「对执行零影响」旧口径）；
    #   本函数只判声明的引用是否完好（悬空 / 歧义 / 自指 / 环）；执行语义由 `Invoke-SplitTask` 分期落地（乙拒 → 甲1 波次 → 甲2 搬运）。
    # 规则（D2）：① 引用**恰被一片**声明（重复 `subject` ⇒ **歧义 ⇒ 拒**）—— ⚠ 与 `Resolve-SplitJoin` 的
    #   `same_subject_groups`「**只报出、不裁决**」**立场不同且必须写明**：那边重复是**潜在冲突（只报）**；
    #   这边重复让**引用不可解析** ⇒ **拒**。② **禁自指** ③ **禁环** ④ **禁阈值/相似度**（`O-126`）。
    # 输入：@( @{ idx; station; subject; needs[] } … )（各片由 `Expand-DecomposeSubject` 产出后组装）
    # 输出：@{ ok; dangling[]; ambiguous[]; selfref[]; cycle[]; n_with_needs; edges[]; status }
    #   · `edges` = 已解析的**血缘边**（`from` → `to_subject`/`to_idx`）—— 仅观测用（写进 `join.json.needs_graph`，
    #     ★ **派生非真值**：机械由卡面 `decompose:` 重算 ⇒ 不许当作第二定义点）。
    param([object[]]$Decls)
    $rows = @($Decls)
    $bySub = [ordered]@{}
    foreach ($r in $rows) {
        $sub = [string]$r['subject']
        if ([string]::IsNullOrWhiteSpace($sub)) { continue }   # 未声明主体 ⇒ 不可作引用目标（join 侧计"未声明"）
        if (-not $bySub.Contains($sub)) { $bySub[$sub] = @() }
        $bySub[$sub] += [int]$r['idx']
    }
    $dangling = @(); $ambiguous = @(); $selfref = @(); $edges = @(); $nWith = 0
    foreach ($r in $rows) {
        $need = @($r['needs'])
        if ($need.Count -eq 0) { continue }
        $nWith++
        $mySub = [string]$r['subject']
        foreach ($t0 in $need) {
            $t = [string]$t0
            if ([string]::IsNullOrWhiteSpace($t)) { continue }
            if (($mySub -ne '') -and ($t -eq $mySub)) { $selfref += ("shard$($r['idx']) needs '$t'（**自指**）"); continue }
            if (-not $bySub.Contains($t)) { $dangling += ("shard$($r['idx']) needs '$t'（**未声明** ⇒ 无此片）"); continue }
            $owners = @($bySub[$t])
            if ($owners.Count -ge 2) { $ambiguous += ("shard$($r['idx']) needs '$t'（被 " + ($owners -join ',') + " 片声明 ⇒ **歧义**）"); continue }
            $edges += @{ from = [int]$r['idx']; to_subject = $t; to_idx = [int]$owners[0] }
        }
    }
    # 环检测（Kahn：处理不完 ⇒ 有环）—— 只在**已解析**的边上
    $nodes = @{}; $indeg = @{}; $adj = @{}
    foreach ($e in $edges) {
        $f = [int]$e.from; $t = [int]$e.to_idx
        $nodes[$f] = $true; $nodes[$t] = $true
        if (-not $adj.ContainsKey($f)) { $adj[$f] = @() }
        $adj[$f] += $t
        if (-not $indeg.ContainsKey($t)) { $indeg[$t] = 0 }
        $indeg[$t] = [int]$indeg[$t] + 1
    }
    foreach ($n in @($nodes.Keys)) { if (-not $indeg.ContainsKey($n)) { $indeg[$n] = 0 } }
    $queue = @(@($nodes.Keys) | Where-Object { [int]$indeg[$_] -eq 0 })
    $processed = 0
    while ($queue.Count -gt 0) {
        $n = $queue[0]; $queue = @($queue | Select-Object -Skip 1)
        $processed++
        if ($adj.ContainsKey($n)) {
            foreach ($k in @($adj[$n])) {
                $indeg[$k] = [int]$indeg[$k] - 1
                if ([int]$indeg[$k] -eq 0) { $queue += $k }
            }
        }
    }
    $cycle = @()
    if ($processed -lt $nodes.Count) { $cycle += ("环: 检出（" + ($nodes.Count - $processed) + " 个节点在环上/被环阻塞）") }
    $bad = @($dangling) + @($ambiguous) + @($selfref) + @($cycle)
    return @{
        ok = ($bad.Count -eq 0)
        dangling = @($dangling); ambiguous = @($ambiguous); selfref = @($selfref); cycle = @($cycle)
        n_with_needs = $nWith; edges = @($edges)
        status = $(if ($bad.Count -eq 0) { 'ok' } else { 'bad' })
    }
}


function Get-SplitWaves {
    # ── ★★ P-008 甲1（DESIGN §4.1）：分片依赖的**波次**（Kahn 分层）—— **唯一计算点**（纯函数 ⇒ 离线可单测）──
    #   输入：`$Edges` = Resolve-SplitNeeds 的 edges（@{ from=int; to_subject=str; to_idx=int }）；`$ShardCount`。
    #   输出：@{ ok; waves=@(@(idx…),…); width_max; reasons }；边引用越界 / ShardCount<=0 ⇒ ok=$false（fail-closed）。
    #   ⚠ 本函数只分层（不吃卡面、不重算引用完整性）；`Invoke-SplitTask` 不得就地再算一遍。
    param([object[]]$Edges, [int]$ShardCount)
    if ($ShardCount -le 0) {
        return @{ ok = $false; waves = @(); width_max = 0; reasons = @('ShardCount<=0') }
    }
    $adj = @{}; $indeg = @{}
    for ($i = 1; $i -le $ShardCount; $i++) { $adj[$i] = @(); $indeg[$i] = 0 }
    $reasons = @()
    foreach ($e in @($Edges)) {
        $f = [int]$e.from; $t = [int]$e.to_idx
        if (($f -lt 1) -or ($f -gt $ShardCount) -or ($t -lt 1) -or ($t -gt $ShardCount)) {
            $reasons += ("边越界: from=$f to=$t (ShardCount=$ShardCount)")
            continue
        }
        # 边语义：from = 依赖方（下游），to_idx = 被依赖方（上游）⇒ 邻接表 = 上游 → 下游，入度 = 未满足上游数
        $adj[$t] += $f
        $indeg[$f] = [int]$indeg[$f] + 1
    }
    if ($reasons.Count -gt 0) {
        return @{ ok = $false; waves = @(); width_max = 0; reasons = @($reasons) }
    }
    $waves = @()
    $ready = @(1..$ShardCount | Where-Object { [int]$indeg[$_] -eq 0 } | Sort-Object)
    $done = 0
    while ($ready.Count -gt 0) {
        $wave = @($ready | Sort-Object -Unique)
        $waves += , @($wave)
        $next = @()
        foreach ($n in $wave) {
            $done++
            foreach ($k in @($adj[$n])) {
                $indeg[$k] = [int]$indeg[$k] - 1
                if ([int]$indeg[$k] -eq 0) { $next += $k }
            }
        }
        $ready = @($next | Sort-Object -Unique)
    }
    if ($done -lt $ShardCount) {
        return @{ ok = $false; waves = @(); width_max = 0; reasons = @("环: 仅 $done/$ShardCount 片可分层") }
    }
    $wmax = 0
    foreach ($w in $waves) { if (@($w).Count -gt $wmax) { $wmax = @($w).Count } }
    return @{ ok = $true; waves = @($waves); width_max = $wmax; reasons = @() }
}

function Invoke-SplitTask {
    param(
        [string]$proj,
        [string]$card,       # master card with decompose:
        [string]$model,      # model alias/full-id override
        [string]$sensitive,
        [string]$type,
        [string]$complexity,
        [string]$taskType,
        [switch]$SlotAllowBusy,
        [string]$cli,
        [string[]]$attach
    )
    if (-not $card) { Write-Host 'split requires --card <task.md>'; return 2 }
    if (-not (Test-Path $card)) { throw "card not found: $card" }
    $projRoot = $Script:PROJECTS[$proj]
    if (-not $projRoot -or -not (Test-Path $projRoot)) { throw "unknown/missing project: $proj (registered: $($Script:PROJECTS.Keys -join ','))" }
    if (-not (Assert-AgentOutWritable -projRoot $projRoot)) { Write-Host "ABORT: agent-out not writable (exit 12)"; return 12 }

    $fm = Get-FrontMatter $card
    $shards = @($fm['decompose'])
    if ($shards.Count -lt 2) {
        Write-Host "SPLIT_REQUIRES_2P: decompose must declare >=2 shards (use 'task' for single dispatch) [exit 2]"
        return 2
    }
    # ★★ 2026-10-16（方案 `a`）：分片依赖声明（`needs=`）**完整性校验** —— ★ 位置（D3 写死）= **解析完 `$shards` 后**
    #   即 **早于 model 解析、更早于任何 `Start-Process`** ⇒ 坏声明**不需要**有效模型 / 引擎 / 站（最便宜的失败点）。
    #   ★ 2027-01-02（P-008 乙 · DESIGN §1.3-S1）：`needs=` = **数据依赖**（撤销「对执行零影响」旧口径）⇒
    #     本处先拒坏声明（悬空 / 歧义 / 自指 / 环）；通过后乙期由下一闸 `SPLIT_NEEDS_UNSUPPORTED` 拒执行（零子进程）。
    #   ⚠ 放在 model 解析**之前**是**判据正确性**要求：否则坏声明卡会先因"未知模型" exit 2 ⇒ 该用例**因错的原因通过**（假绿）。
    $decls = @()
    for ($i = 0; $i -lt $shards.Count; $i++) {
        $sp = Expand-DecomposeSubject ([string]$shards[$i])
        $decls += @{ idx = $i + 1; subject = [string]$sp.subject; needs = @($sp.needs) }
    }
    $needChk = Resolve-SplitNeeds -Decls $decls
    if (-not $needChk.ok) {
        $why = @($needChk.dangling) + @($needChk.ambiguous) + @($needChk.selfref) + @($needChk.cycle)
        Write-Host ("SPLIT_NEEDS_FAIL: " + ($why -join ' · ') + " [exit 2] - 分片依赖声明的引用坏了；**未派发任何子进程**")
        return 2
    }
    Write-Host "SPLIT_NEEDS: n=$($decls.Count) with_needs=$($needChk.n_with_needs) status=ok"
    # ★★ P-008 甲1（DESIGN §3.1/§4.1）：波次 = `Get-SplitWaves` 唯一计算点（吃 Resolve-SplitNeeds 的 edges）
    $wavesInfo = Get-SplitWaves -Edges $needChk.edges -ShardCount $shards.Count
    if (-not $wavesInfo.ok) {
        Write-Host ("SPLIT_WAVES_FAIL: " + (@($wavesInfo.reasons) -join ' · ') + " [exit 2] - 波次计算失败；未派发任何子进程")
        return 2
    }
    $m = if ($model) { $model } else { if ($fm['model']) { $fm['model'] } else { '' } }
    if (-not $m) { Write-Host 'REJECT missing-model (exit 2) - card has no model and no --model (inv 3)'; return 2 }
    $sens = if ($sensitive) { $sensitive } else { if ($fm['sensitivity']) { $fm['sensitivity'] } else { 'public' } }
    $readonly = [bool]$fm['readonly']
    if (-not $readonly) {
        Write-Host "SPLIT_ABORT: decompose only valid for readonly tasks (master card readonly=false) - writable merge not supported [exit 2]"
        return 2
    }
    $timeout = [int]$fm['timeout_s']
    $cid = (Split-Path $card -Leaf)
    $r = Resolve-Model $m
    if (-not $r) { Write-Host "REJECT unknown-model ($m) exit 2 - not in route table"; return 2 }
    $id = $r['id']
    # W1a (2026-09-21): 与 Resolve-Router / Invoke-Task 同一个判据（后端属性），claude 通道豁免（同上游注释）。
    if ([string]$r['cli'] -ne 'claude') {
        $rejB = Get-SensitivityBackendReject -sensitivity $sens -backendEgress (Get-BackendEgress $id)
        if ($rejB) { Write-Host "REJECT $rejB (split, $id) exit 4 - no override channel"; return 4 }
    }
    if (Get-BackendEgress $id) {
        # ★ O-67 (2026-09-25) **措辞就地收窄**（原话是 "egress has single route, fanout may not parallelize"）。
        #   为什么改: 那句是**读码时的推断**，已被实测推翻 —— 出网档 2 片 / 2 站（A+B）跑 `split`：
        #   `SPLIT_DONE all_ok=True wall_ms=31396`，两片 `run_s=16/24s` 且两片 runDir 的 ts **相差 51ms**
        #   ⇒ 墙钟 ≈ 单片耗时 + 派发开销，**比串行下界 44s 低 12s+**。⇒ **真并行**。
        #   真正的条件是**账户/站粒度**: 三站 `openrouter.key` **各不相同（独立账户）** ⇒ 跨站并发 = 各自配额、
        #   互不挤占；而"多片共用同一出网账户 / 挤在同一站"才会排队。
        #   ⚠ 别退回旧措辞: 它会让读者以为"出网档拆片无效"从而**放弃一条实测可用的能力**（本仓头号形态的镜像：
        #     "把两件事说成一件" 的反面 —— 把"有条件的并行"说成"不并行"）。
        # ⚠ 括号里的"实测"数字**随取证更新**（2026-09-26 扩到 3 片/3 站 = 站池的物理上界，结论一致）。
        Write-Host "SPLIT_WARN: model=$id is egress - 并行性取决于**账户/站粒度**: 跨站（各站独立 key）= 可并行【实测 2 片/2 站、3 片/3 站均成立】; 多片共用同一出网账户或同一站 = 可能排队 | ★但见 O-148（2026-10-08 就地更正）: A / C 站上 openrouter.ai 出网【间歇性】失败（DNS 错误应答）⇒ 『跨站 = 可并行』在 A/C 上【发作时不成立】"
    }

    # ★★ O-141 P0 实现面第一件（2026-10-05）：**把"站数"显式化为【站 × 腿】；并去掉"物理上界"这个假边界**。
    #   旧注释/L3735 报错逐字写 "physical upper bound 3" ⇒ ★ 把【派发策略】当【物理边界】（O-141 已登记为
    #   同族错误的**代码化残留**）。真实构成 = 【站 × 腿】：
    #     · **本地腿**受 O-18（跨站各 1）约束；· **出网腿**受**出网速率**（ADR-0003：20 请求/分 —— ★ 出处 = 官方文档面，**官方未写 per account**）约束。
    #   ⇒ 两条都指向"每站每刻约 1 条在飞" ⇒ **当前 legs/station = 1**。
    #   ⚠⚠ **为何仍取 1（不是保守，是不许凭空取数 · O-126）**：出网池在**真实多 agent** 下的排队/429 形态
    #   **未实测**（O-141 P0 ②）⇒ 在没有读数前把 legs 调大 = **凭空取数**，且会**超发各账户配额**。
    #   ⇒ ★ 本次改动 = **结构显式化 + 假边界措辞清除**；容量数值不变（3 = 3 站 × 1 腿）⇒ **行为零变化**。
    $legsPerStation = 1   # ★ 口径见 Get-SplitDispatchPlan（升 2 须先有 P0② 实测）
    $stationPool = @($Script:STATION_POOL)
    $plan = Get-SplitDispatchPlan -Width $wavesInfo.width_max -StationPool $stationPool -LegsPerStation $legsPerStation
    if (-not $plan.ok) {
        $badW = 0; $badK = 0
        for ($wk = 0; $wk -lt @($wavesInfo.waves).Count; $wk++) {
            $ww = @($wavesInfo.waves[$wk]).Count
            if ($ww -gt $plan.capacity) { $badW = $ww; $badK = $wk + 1; break }
        }
        if ($badW -eq 0) { $badW = $wavesInfo.width_max; $badK = 0 }
        Write-Host "SPLIT_INFEASIBLE: wave #$badK width $badW > split capacity $($plan.capacity) (stations $($stationPool.Count) x legs/station $legsPerStation; this is a DISPATCH-POLICY bound, NOT a physical bound; O-18 + ADR-0003) [exit 18]"
        return 18
    }
    $t0 = [DateTime]::UtcNow
    $subDir = Join-Path $Script:TMP_ROOT ('split-' + $cid.Replace('.md',''))
    if (-not (Test-Path $subDir)) { New-Item -ItemType Directory -Path $subDir -Force | Out-Null }
    $pshell = if ($PSVersionTable.PSVersion.Major -ge 6) { (Get-Process -Id $PID).Path } else { 'powershell' }
    $selfPath = $MyInvocation.MyCommand.Path
    if (-not $selfPath) { $selfPath = $PSScriptRoot + '\agent-cli.ps1' }
    if (-not (Test-Path $selfPath)) { $selfPath = Join-Path $PSScriptRoot 'agent-cli.ps1' }
    # V2 子进程启动脚本 = **UTF-8 带 BOM** 的副本：PS5.1 里 `-File` / `&` / `Parser::ParseFile` 对 **BOM-less**
    #   的非 ASCII .ps1 一律**按 ANSI(GBK) 解码** ⇒ 可能吞换行致脚本静默损坏 ⇒ 本仓门禁 `ps1-bom` **要求**
    #   非 ASCII 的 .ps1 必须带 BOM。$MyInvocation 在函数体内无 Path(恒回退原始文件)，故此处显式生成
    #   per-run BOM 副本供 children 使用 (与 O-11 L2 生产 launcher 的 temp-BOM 一致)。
    #   ⚠ **2026-10-16 就地更正**：旧注记写「仓库源 **committed BOM-less**」—— **已不成立**：实测 **HEAD blob
    #     头三字节 = `EF BB BF`**（即**源已带 BOM**）⇒ 错的是"源那句"，**不是**本机制。★ **BOM 是承重件**：
    #     编辑工具剥 BOM ⇒ `-File` / `&` 全按 ANSI 乱码（2026-10-16 实测：剥后 `syntax` 按 ANSI 报 191 错、
    #     门禁 `ps1-bom` 双红）⇒ 该形态**由门禁 `ps1-bom` 兜住**。⚠ 本副本在"源已带 BOM"后是否仍必要 = **未裁**
    #     （登记为 `O-161` 的**后续候选**，本批不动）。
    # ★ 2026-10-16（`O-161`）：子进程 BOM 副本在 TEMP ⇒ 它**算不出 REPO_ROOT** ⇒ 父进程把根**经 env 传下去**
    #   （`Start-Process` 继承 env；子进程 INIT 见 `AGENT_CLI_REPO_ROOT` ⇒ 优先用它，不再靠 `$PSScriptRoot`）。
    $env:AGENT_CLI_REPO_ROOT = $Script:REPO_ROOT
    $ChildScript = Join-Path $subDir 'agent-cli-bom.ps1'
    $scriptSrc = if (Test-Path $selfPath) { [System.IO.File]::ReadAllText($selfPath, [System.Text.Encoding]::UTF8) } else { '' }
    [System.IO.File]::WriteAllText($ChildScript, $scriptSrc, (New-Object System.Text.UTF8Encoding $true))

    # serialize master common fields for prop to child card
    $common = @{
        model = $m; sensitivity = $sens; readonly = 'true'; timeout_s = $timeout;
        'continue-timeout-s' = $fm['continue-timeout-s']; cli = $fm['cli'];
        complexity = $fm['complexity']; 'task-type' = $fm['task-type']; 'isolate-xdg' = $fm['isolate-xdg']
    }
    $accept = @($fm['accept'])
    $golden = $fm['accept-golden']

    $shardFiles = @()
    $shardStations = @{}
    $resultsByShard = @{}
    $failedRc = @{}
    $skipped = @()
    $shardRunDirs = @{}
    $abortMsg = ''
    $needEdges = @($needChk.edges)
    $wallStartAll = [DateTime]::UtcNow
    for ($wIdx = 0; $wIdx -lt @($wavesInfo.waves).Count; $wIdx++) {
        $wave = @($wavesInfo.waves[$wIdx])
        $wPlan = Get-SplitDispatchPlan -Width $wave.Count -StationPool $stationPool -LegsPerStation $legsPerStation
        $waveProcs = @()
        $posInWave = 0
        foreach ($shardNo in $wave) {
            $i = [int]$shardNo - 1
            $ups = @($needEdges | Where-Object { [int]$_.from -eq ($i + 1) })
            $skipBy = $null
            foreach ($e in $ups) {
                $u = [int]$e.to_idx
                if ($failedRc.ContainsKey($u)) { $skipBy = @{ idx = $u; rc = [int]$failedRc[$u]; subj = [string]$e.to_subject }; break }
                $skPrev = @($skipped | Where-Object { [int]$_.shard -eq $u })
                if ($skPrev.Count -gt 0) { $skipBy = @{ idx = $u; rc = -1; subj = [string]$e.to_subject }; break }
            }
            if ($skipBy) {
                Write-Host "SPLIT_SKIPPED shard=$($i+1) needs=$($skipBy.subj) upstream=shard$($skipBy.idx) rc=$($skipBy.rc)"
                $skipped += @{ shard = ($i + 1); needs = $skipBy.subj; upstream = $skipBy.idx; rc = $skipBy.rc }
                $resultsByShard[$i + 1] = [pscustomobject]@{ idx = ($i + 1); station = ''; rc = 'SKIPPED'; ok = $false; log = '' }
                continue
            }
            $station = $wPlan.assignments[$posInWave]
            $posInWave++
            $shardStations[$i + 1] = $station
            $shardBody = [string]$shards[$i]
        # ★★ 2026-10-13（P1 · `#6` 载体①）：解析本片**声明**（`subject=<X> | <task>`）—— join 的唯一抓手；
        #   ⚠ 声明面 = **卡（作者）**（机器可控面），**不是**产物自述 —— 该"理想形态 vs 本仓映射"已**明写**（契约 §6.3，`O-145` 同款）。
        $shardSpec = Expand-DecomposeSubject $shardBody
        $shardTask = if ($shardSpec.task) { $shardSpec.task } else { $shardBody }
        $subCard = Join-Path $subDir ("shard$($i+1).md")
        $lines = @()
        $lines += '---'
        $lines += "model: $m"
        if ($sens) { $lines += "sensitivity: $sens" }
        $lines += 'readonly: true'
        $lines += "timeout-s: $timeout"
        if ([int]$common['continue-timeout-s'] -gt 0) { $lines += "continue-timeout-s: $($common['continue-timeout-s'])" }
        if ($common['cli']) { $lines += "cli: $($common['cli'])" }
        if ($common['complexity']) { $lines += "complexity: $($common['complexity'])" }
        if ($common['task-type']) { $lines += "task-type: $($common['task-type'])" }
        if ([bool]$common['isolate-xdg']) { $lines += 'isolate-xdg: true' }
        if ($accept.Count -gt 0) {
            $lines += 'accept:'
            foreach ($a in $accept) { $lines += "  - $a" }
        }
        if ($golden -and $golden['source'] -and $golden['cmd']) {
            $lines += 'accept-golden:'
            $lines += "  source: $($golden['source'])"
            $lines += "  cmd: $($golden['cmd'])"
        }
        # ★★ P-008 甲2（T5）：主卡声明 evidence-manifest 且本片带 needs ⇒ 逐字派生进子卡 front-matter（否则不写，保无 needs 零变化）
        $evmMain = $fm['evidence-manifest']
        $evmMainSubs = @($evmMain['subjects'])
        if (($evmMainSubs.Count -gt 0) -and (@($shardSpec.needs).Count -gt 0)) {
            $lines += 'evidence-manifest:'
            if ($evmMain['version']) { $lines += "  version: $($evmMain['version'])" }
            $lines += '  subjects:'
            foreach ($s in $evmMainSubs) {
                $lines += "    - name: $($s['name'])"
                if ($s['path']) { $lines += "      path: $($s['path'])" }
                if ($s['collect']) { $lines += "      collect: $($s['collect'])" }
                if ($s['state']) { $lines += "      state: $($s['state'])" }
                if ($s['digest']) { $lines += "      digest: $($s['digest'])" }
                if ([bool]$s['ephemeral']) { $lines += '      ephemeral: true' }
            }
        }
        $lines += '---'
        $lines += ''
        $lines += "任务描述: (shard $($i+1)/$($shards.Count) of $cid) $shardTask"
        if ($fm['body']) {
            $lines += ''
            $lines += $fm['body']
        }
        $lines += ''
        $lines += "【分片约束】你是本大任务的第 $($i+1) 个分片（共 $($shards.Count) 个，并行在其他站执行）。只处理本分片描述的部分，不要越界处理其它分片内容；输出写到 out/ 下以你的分片标识命名的文件，避免与并行分片产物冲突。"
        # ★★ 2026-10-13（P1 · `#6` 载体①）：**声明主体**随片卡下达（join 用**卡面声明**，不赌产物自述格式；
        #   产物首行提示为**人/工具核对**用，**不进 accept** —— 不因 LLM 自由发挥而假红）。
        if ($shardSpec.subject) {
            $lines += "本片**声明主体（subject）=「$($shardSpec.subject)」**：你的结论只覆盖这个主体；与其他分片方向不同的面，请另行说明。产物首行请输出「SUBJECT: $($shardSpec.subject)」一行。"
        }
        [System.IO.File]::WriteAllLines($subCard, $lines, (New-Object System.Text.UTF8Encoding $true))
        $shardFiles += $subCard

        $hostArg = Get-TargetHost $station
        $logFile = Join-Path $subDir ("shard$($i+1).log")
        $childArgs = @('-NoProfile','-File',$ChildScript,'task',$proj,
            '--card',("`"$subCard`""),
            '--RemoteHost',("`"$hostArg`""),
            '--model',("`"$m`""),
            '--sensitivity',("`"$sens`""))
        foreach ($a in @($attach)) {
            if (Test-Path $a) { $childArgs += '--Attach', ("`"$a`"") }
        }
        # ★★ P-008 甲2（T6）：依赖片派发前把上游片 runDir 声明件拷到主控暂存目录 split-<cid>/attach/shard<i>/，以 --Attach 注入
        foreach ($e in $ups) {
            $uIdx = [int]$e.to_idx
            $upRun = if ($shardRunDirs.ContainsKey($uIdx)) { [string]$shardRunDirs[$uIdx] } else { '' }
            if (-not $upRun -or -not (Test-Path -LiteralPath $upRun)) { continue }
            $attDir = Join-Path (Join-Path $subDir 'attach') ("shard$uIdx")
            if (-not (Test-Path $attDir)) { New-Item -ItemType Directory -Path $attDir -Force | Out-Null }
            foreach ($evSub in @($fm['evidence-manifest']['subjects'])) {
                $pth = ([string]$evSub['path']).Trim()
                if (-not $pth) { continue }
                $srcF = Join-Path $upRun $pth
                if (Test-Path -LiteralPath $srcF) {
                    Copy-Item -LiteralPath $srcF -Destination (Join-Path $attDir (Split-Path $pth -Leaf)) -Force | Out-Null
                }
            }
            if (Test-Path $attDir) { $childArgs += '--Attach', ("`"$attDir`"") }
        }
            $p = Start-Process -FilePath $pshell -ArgumentList $childArgs -RedirectStandardOutput $logFile -RedirectStandardError ($logFile + '.err') -WindowStyle Hidden -PassThru
            Write-Host "SPLIT_SHARD[$($i+1)] dispatched station=$station host=$hostArg pid=$($p.Id) card=$subCard"
            $waveProcs += @{ proc = $p; idx = ($i + 1); station = $station; log = $logFile }
        }
        foreach ($wp in $waveProcs) { $wp.proc.WaitForExit() | Out-Null }
        foreach ($wp in $waveProcs) {
            $p = $wp.proc
            $out = if (Test-Path $wp.log) { Get-Content $wp.log -Raw } else { '' }
            # 权威退出码: 优先子进程 .ExitCode; 偶发 $null 时回退解析子任务日志序列化的远程退出码（O-26）
            $rc = $null
            try { $p.Refresh(); $rc = $p.ExitCode } catch { $rc = $null }
            if ($null -eq $rc) {
                if ($out -match 'TASK remote excode=(\d+)') { $rc = [int]$Matches[1] }
                elseif ($out -match 'TASK_DONE\s+.*exit=(\d+)') { $rc = [int]$Matches[1] }
                elseif ($out -match 'ACCEPT_OK=1') { $rc = 0 }
                else { $rc = 1 }
            }
            $ok = ($rc -eq 0)
            if (-not $ok) { $failedRc[$wp.idx] = [int]$rc }
            $resultsByShard[$wp.idx] = [pscustomobject]@{ idx = $wp.idx; station = $wp.station; rc = $rc; ok = $ok; log = $out }
            Write-Host "SPLIT_SHARD_DONE[$($wp.idx)] rc=$rc ok=$ok"
        }
        # ── P-008 甲2（T6）：波末回收 + 产物/摘要校验（仅主卡声明 evidence-manifest 时）──
        $evmWaveSubs = @($fm['evidence-manifest']['subjects'])
        if ($evmWaveSubs.Count -gt 0) {
            $expSubs = @($evmWaveSubs | Where-Object { ([string]$_['state']).Trim() })
            foreach ($wp in $waveProcs) {
                $rb = $resultsByShard[$wp.idx]
                if (-not $rb -or -not $rb.ok) { continue }
                $sRun = ''
                if (([string]$rb.log) -match 'TASK_DONE\s+dir=(\S+)\s+exit=') { $sRun = $Matches[1] }
                if (-not $sRun) {
                    Write-Host "SPLIT_TRANSFER_FAIL: shard=$($wp.idx) 日志缺 TASK_DONE dir（无法定位片 runDir）⇒ 中止后续波次"
                    $abortMsg = 'SPLIT_TRANSFER_FAIL'; break
                }
                $shardRunDirs[$wp.idx] = $sRun
                $stationWork = "$Script:WORKSPACE_ROOT/$proj"
                $pullRes = Invoke-EvmStatePull -Subjects $evmWaveSubs -RunDir $sRun -WorkRoot $stationWork -HostName (Get-TargetHost $wp.station)
                $pulledN = [int]$pullRes['pulled']
                if (($expSubs.Count -gt 0) -and ($pulledN -eq 0)) {
                    Write-Host "SPLIT_PRODUCT_MISSING: shard=$($wp.idx) 声明 $($expSubs[0]['name']) 但回收 0 件"
                    $abortMsg = 'SPLIT_PRODUCT_MISSING'; break
                }
                if ($pulledN -lt $expSubs.Count) {
                    Write-Host "SPLIT_TRANSFER_FAIL: shard=$($wp.idx) 回收不全 pulled=$pulledN expected=$($expSubs.Count)"
                    $abortMsg = 'SPLIT_TRANSFER_FAIL'; break
                }
                foreach ($sub in $expSubs) {
                    $pth = ([string]$sub['path']).Trim()
                    if (-not $pth) { continue }
                    $file = Join-Path $sRun $pth
                    if (-not (Test-Path -LiteralPath $file)) { continue }
                    $dg = ([string]$sub['digest']).Trim()
                    if (-not $dg) { continue }
                    $actual = 'sha256:' + (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLower()
                    if ($dg -match '^sha256:([0-9a-fA-F]{64})$') {
                        if ($actual -ne ('sha256:' + $Matches[1].ToLower())) {
                            Write-Host "SPLIT_DIGEST_MISMATCH: shard=$($wp.idx) $pth expected=$dg actual=$actual"
                            $abortMsg = 'SPLIT_DIGEST_MISMATCH'; break
                        }
                    } elseif ($dg -ne 'sha256') {
                        Write-Host "SPLIT_DIGEST_MISMATCH: shard=$($wp.idx) $pth expected=$dg actual=$actual"
                        $abortMsg = 'SPLIT_DIGEST_MISMATCH'; break
                    }
                }
                if ($abortMsg) { break }
            }
        }
        if ($abortMsg) { break }
    }
    if ($abortMsg) {
        for ($i = 0; $i -lt $shards.Count; $i++) {
            if (-not $resultsByShard.ContainsKey($i + 1)) {
                $resultsByShard[$i + 1] = [pscustomobject]@{ idx = ($i + 1); station = ''; rc = 'SKIPPED'; ok = $false; log = '' }
                $skipped += @{ shard = ($i + 1); needs = ''; upstream = 0; rc = -1 }
            }
        }
    }
    $wallMS = ([DateTime]::UtcNow - $wallStartAll).TotalMilliseconds

    # collect + merge results
    $mergedRoot = Join-Path $projRoot 'agent-out'
    # ★★ O-171（2026-10-24 · 乙）：合并目录名的时间源 = **本地时钟**，与 runDir 名（`Get-UniqueRunStamp`
    #   用 `[DateTime]::Now`）/台账/证据链**同一口径**。原先此处用 `[DateTime]::UtcNow` ⇒ 同一棵树里两套
    #   偏移，目录名**排序 ≠ 时间序**（差 8h：实测 `split-20261023191424` 实际创建于本地 2026-10-24
    #   03:14:24，被读成"昨天的旧目录"）—— RFC 3339 的"字典序 = 时间序"**只在偏移一致时成立**。
    #   ⚠ **纪元边界**：2026-10-24 之前生成的 `split-*` 名仍为 UTC ⇒ 按名排序**跨纪元**仍不可靠。
    #   自动消费者本就没有（`_probe_fallback.ps1` 显式排除 `split-*`；`cluster.py` 只认含
    #   `.agent-run.json` 的目录）⇒ 残余风险只在**人读**，正因如此才要消灭两套口径。
    $mergedDir = Join-Path $mergedRoot ('split-' + [DateTime]::Now.ToString('yyyyMMddHHmmss'))
    New-Item -ItemType Directory -Path $mergedDir -Force | Out-Null
    $results = @()
    $allOk = $true
    for ($i = 0; $i -lt $shards.Count; $i++) {
        $rb = $resultsByShard[$i + 1]
        if (-not $rb) { $rb = [pscustomobject]@{ idx = ($i + 1); station = ''; rc = 'SKIPPED'; ok = $false; log = '' } }
        if (-not $rb.ok) { $allOk = $false }
        $results += $rb
    }

    # readonly merge: concatenate each shard terminal product into merged out.txt (by shard order)
    $mergedTxt = Join-Path $mergedDir 'merged-output.txt'
    $mergedBuf = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $shards.Count; $i++) {
        $rb = $results[$i]
        if ($rb.rc -eq 'SKIPPED') {
            $mergedBuf.Add("===== shard $($i+1) (skipped) rc=SKIPPED =====")
            $mergedBuf.Add('')
            continue
        }
        $mergedBuf.Add("===== shard $($i+1) ($($rb.station)) rc=$($rb.rc) =====")
        $mergedBuf.Add($rb.log)
        $mergedBuf.Add('')
    }
    [System.IO.File]::WriteAllLines($mergedTxt, $mergedBuf, (New-Object System.Text.UTF8Encoding $true))

    # ★★ 2026-10-13（P1 · `CONCLUSION #6` 兑现 · 载体①）：**主控侧 join —— 声明式汇聚**（契约 §6.2 五条）──────
    #   归并者 = **主控站**（本段就跑在主控）· 只用**声明式 `subject`**（片间不共享锚点 ⇒ **不得**借锚点对齐）·
    #   `subject` 缺 ⇒ 报「未声明」且**禁**读成"无冲突" · **禁阈值/相似度**（`O-126`）—— 判定核 = `Resolve-SplitJoin`（纯函数）。
    $joinRows = @()
    for ($i = 0; $i -lt $shards.Count; $i++) {
        $jrc = if ($results[$i].rc -is [int]) { [int]$results[$i].rc } else { -1 }
        $joinRows += @{ idx = $i + 1; station = [string]$results[$i].station; rc = $jrc
                        subject = (Expand-DecomposeSubject ([string]$shards[$i])).subject }
    }
    $join = Resolve-SplitJoin -Shards $joinRows
    $joinFile = Join-Path $mergedDir 'join.json'
    # ★★ 2026-10-16（方案 `a`）：血缘图（**观测面**）—— ★ 标「**派生非真值**」（机械由卡面 `decompose:` 重算
    #   ⇒ 不许当第二个定义点；见 `Resolve-SplitNeeds` 注释与门禁 `conclusion-ledger` 的"不新造账本"纪律）。
    # ★★ P-008 甲1（DESIGN §6.1）：join.json 扩展 waves / width_max / skipped / skipped_count；
    #   跳过不伪装成 ok（有 skipped 且 status 原为 ok ⇒ 记 skipped）。
    $join['needs_graph'] = @{ note = '派生非真值（机械由卡面 decompose: 重算）'; edges = @($needChk.edges) }
    $join['waves'] = @($wavesInfo.waves)
    $join['width_max'] = $wavesInfo.width_max
    $join['skipped'] = @($skipped)
    $join['skipped_count'] = @($skipped).Count
    if ((@($skipped).Count -gt 0) -and ($join['status'] -eq 'ok')) { $join['status'] = 'skipped' }
    $join | ConvertTo-Json -Depth 6 | Set-Content $joinFile -Encoding utf8
    $jline = "SPLIT_JOIN: n=$($join.n) declared=$($join.declared) undeclared=$($join.undeclared_count) status=$($join.status)"
    if ($join.undeclared_count -gt 0) {
        $jline += " · ⚠未声明 = [" + (@($join.undeclared) -join ', ') + "] ⇒ **不得读成「无冲突」**（契约 §6.2-4 fail-closed）"
    }
    if (@($join.same_subject_groups).Count -gt 0) {
        $gs = (@($join.same_subject_groups) | ForEach-Object { $_.subject + "(shards " + (@($_.shards) -join ',') + ")" }) -join ' · '
        $jline += " · 同主体组（**潜在冲突，只报出**；裁决属领域语义）= [" + $gs + "]"
    }
    Write-Host $jline

    Write-Host "SPLIT_DONE shards=$($shards.Count) all_ok=$allOk wall_ms=$([int]$wallMS) merged=$mergedTxt join=$joinFile"
    if (-not $allOk) {
        Write-Host 'SPLIT_PARTIAL_FAIL - at least one shard exited non-zero; review per-shard logs'
        return 1
    }
    return 0
}

# ---------------- O-15 claude 备通道 (本地 headless 执行) ----------------
# 2026-09-12, G1 单机闭环备路: 当站内引擎/opencode 死锁时, 用控制台本地 claude CLI 兜底.
# 语义镜像远程 opencode 分支(fm->route->prompt->golden->accept->run/continue->状态->collect),
# 但取消 ssh/站内工作区/station-ready/slot-gate 依赖:  cwd=projRoot 直读项目源,
# 全部 scratch 写 $env:TEMP, 日志/run.json 契约与远程分支一致(DESIGN §6.2)。
# 调用形式: 首跑 `claude -p "" --model <id>`(stdin 喂 prompt), 失败续接 `claude --continue -p "" --model <id>`.
function Invoke-Task-Claude {
    param(
        [string]$proj,
        [string]$card,
        [string]$model,
        [string]$sensitive,
        [string[]]$attach,
        [string]$complexity,
        [string]$taskType,
        [string]$AvoidStation = '',
        # O-124 候选① (2026-09-30): 调用方**请求的站**（来自批行 `station=` / `--remotehost`）。
        #   只在 route 未声明站时用作 `-Preferred`；'' = 没有请求站（不可判 ⇒ 不改行为）。
        [string]$PreferredStation = '',
        # ★ 2026-10-01（task 侧报数）：由 `Invoke-Task` **传进来的收集器** —— 这样备路的
        #   `.agent-run.json` 能一并带上 **P0 的 `CONTRACT.*`**（P0 在备路被调用**之前**就跑过了；
        #   备路自己重建一个 sink 会**丢掉那两码** ⇒ "同一次派发的报数被劈成两半"）。
        [System.Collections.IDictionary]$GuardSink = $null
    )
    if (-not $GuardSink) { $GuardSink = [ordered]@{} }
    $d7t = $GuardSink
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
        Write-Host "REJECT claude-not-installed (exit 13) - run: npm i -g @anthropic-ai/claude-code, then: claude auth login"
        return 13
    }
    # O-15/AUDIT (2026-09-21): 判据需要本地 **Git Bash**(bash 语义, 见 Resolve-LocalBash 的定案)。
    #   **提前**拒绝(= 在跑 agent 之前, 与 claude-not-installed 同处): 否则会白跑完整轮次才发现
    #   无法判 accept。刻意**不**退回 PowerShell `Invoke-Expression` —— 那正是本次修掉的 bug
    #   (bash 语义的命令在 PS 里必失败 ⇒ 判据假红灯)。缺 Git Bash 是**环境不全**, 该明确拒绝。
    $bashPath = Resolve-LocalBash
    if (-not $bashPath) {
        Write-Host "REJECT local-bash-missing (exit 13) - 未找到 Git Bash(C:\Program Files\Git\bin\bash.exe)。"
        Write-Host "  卡的 accept/accept-golden 是 **bash 语义**, 备路必须用 Git Bash 判(不退回 PowerShell/WSL)。"
        return 13
    }
    if (-not $card) { Write-Host 'task requires --card <task.md>'; return 2 }
    if (-not (Test-Path $card)) { throw "card not found: $card" }
    $projRoot = $Script:PROJECTS[$proj]
    if (-not $projRoot -or -not (Test-Path $projRoot)) { throw "unknown/missing project: $proj (registered: $($Script:PROJECTS.Keys -join ','))" }
    if (-not $attach) { $attach = @() }

    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    $fm = Get-FrontMatter $card
    # ADR-0007 前置(2026-09-18): 卡身份 —— 与主路**共用单一实现点** Get-CardIdentity(避免两处各算一份漂移);
    #   含形状守卫(环境层可能往管道吐 $null 使返回值变数组, 缺口 5 实测教训)。
    $cardId = Get-CardIdentity $card
    if ($cardId -is [array]) { $cardId = $cardId[0] }
    $m = if ($model) { $model } else { if ($fm['model']) { $fm['model'] } else { '' } }
    $sens = if ($sensitive) { $sensitive } else { if ($fm['sensitivity']) { $fm['sensitivity'] } else { 'public' } }
    if (-not $m) { Write-Host 'REJECT missing-model (exit 2) - card has no model and no --model (inv 3)'; return 2 }
    # ADR-0007 前置: 无 front-matter 卡须显式声明安全属性(claude 备路独立入口也要护栏)
    $cardOk = Test-CardSafetyDeclared $card $cardId $sensitive
    if ($cardOk -is [array]) { $cardOk = @($cardOk | Where-Object { $null -ne $_ })[0] }
    if (-not $cardOk) { return 2 }
    $readonly = [bool]$fm['readonly']
    # P4 (2026-09-21): 本通道(= claude 通道, 含 AUTO_FALLBACK 备路)用自己的预算, **不再**继承主路那张卡
    #   已烧剩的 timeout_s —— 理由见 Resolve-ClaudeBudget 注释(备路继承主路预算 ⇒ 必超时 ⇒ 白切)。
    $fbBudget = Resolve-ClaudeBudget -timeoutS ([int]$fm['timeout_s']) `
                  -fallbackTimeoutS ([int]$fm['fallback-timeout-s']) `
                  -continueTimeoutS ([int]$fm['continue-timeout-s'])
    $timeout = [int]$fbBudget['first']
    $continueTimeout = [int]$fbBudget['resume']
    Write-Host ("BUDGET: first={0} resume={1} (claude channel; first_src={2})" -f $timeout, $continueTimeout, $fbBudget['first_src'])


    $r = Resolve-Model $m
    if (-not $r) { Write-Host "REJECT unknown-model ($m) exit 2 - not in route table"; return 2 }
    $id = $r['id']
    # P3: 分流判据 **必须先算** —— 下面 `$stPref` 与硬闸都要用它。⚠ 2026-09-21 实弹踩到:
    #   初版把 `$stPref` 块放在本行**之前** ⇒ PS 里未定义变量为 `$null` ⇒ `if ($useStation)` 为假
    #   ⇒ 走了旧的 `REJECT claude-station` 分支(local-only 卡被旧语义误拒)。夹具只查"串在不"，
    #   **查不出顺序** ⇒ 已补位置断言(见 _fm_golden_test.ps1)。
    # 2026-09-25: **「跑在哪」与「后端是否出网」拆成两个量** —— 原先两者绑在一个 `$useStation` 上,
    #   后果是"站上 claude"与"不出网"互为充要 ⇒ 站上 claude **永远配不了 OpenRouter**(那把锁)。
    #   · `$useStation`   = 跑在站上与否: `local-only`(强制) **或** 路由声明了站(显式别名 claude-a/-b/-c)
    #   · `$backendLocal` = 后端是不是**站上本地引擎**(= 不出网): **只有** `local-only` 是;
    #                       其余一律 OpenRouter(会出网 —— 主控本地 或 站上, 由 `$useStation` 决定在哪台机器)
    #   ⇒ 后端属性**独立于位置**判: 站上也允许出网(站上 OpenRouter, 按站独立 key)。
    #   ★ O-124 候选① (2026-09-30): **请求站也是一个位置来源** —— 原式只看 `local-only` 与 route 的
    #     station ⇒ `model: claude`(route station 为空) **即便批行/`--remotehost` 钉了站也走主控本地**
    #     （实测 `_batch/20260930145220`：三行 `station=A/B/C` 三次全在**主控本地**跑、`model` = 云端型号）。
    #     ⇒ 加上 `[bool]$PreferredStation`；⚠ 这**同时改变出网档**：钉了站 ⇒ 走**站上** OpenRouter（该站独立 key）。
    #   O-125 候选① (2026-09-30): `$backendLocal` 改由**纯函数**解析卡面可选字段 `backend:`（唯一的解析点）
    #     —— 值域 { local | egress }；**缺省（不写）= 按 `sensitivity` 推导**（⇒ 存量卡行为**逐字不变**）。
    #     ★ 本项的要害就在下一行用 `$backendLocal`（而**不是** `$sens -eq 'local-only'`）：
    #       显式 `backend: local` 而档位是 `public` 时**必须**仍走站上通道 ——
    #       否则会落到下面的 `else`(主控本地 spawn) = **出网**，与卡面声明**正好相反**。
    #     ⚠⚠ 次序硬约束: 本块**必须早于** `$useStation`（那行要吃 `$backendLocal`）——
    #       与本函数顶上 "$stPref 必须在 $useStation 之后"是**同一族**（PS 未定义变量 = `$null` = 假）。
    $br = Resolve-CardBackendLocal -Sensitivity $sens -Backend ([string]$fm['backend'])
    if (-not $br['ok']) {
        Write-Host "REJECT $($br['why']) (claude-direct, exit 4) - 卡面 backend 与 sensitivity 必须自洽; 不猜"
        return 4
    }
    $backendLocal = $br['local']
    $useStation = $backendLocal -or [bool]$r['station'] -or [bool]$PreferredStation
    # ⚠ P3 (2026-09-21) 探查期发现的**真实缺口**: `$r['station']` 的语义**按分支不同** ——
    #   · **主控本地** spawn(= 云端后端, 路由未声明站) ⇒ 无 station 可言, 走它自己的路径
    #   · **站上**分支 ⇒ 非空 station 是**偏好站** —— 卡若写 `model: gpt-oss-20b`
    #     (自然的写法: "我只用本地模型"), `Resolve-Model` 必然给出 `station='B'`。
    #     若仍按旧语义拒绝, 则 `local-only` 卡**无解**: 写本地型号被拦, 写云端型号名语义错。
    #     ⇒ 站上分支把它当**首选站**, 不是违规。
    # D7 (2026-09-25): 旧闸 `REJECT claude-station` **已撤除** —— 它把"站上"与"不出网"绑死, 那正是那把锁。
    #   取而代之是下面这条**有意义**的配对闸: 站上 **egress** 模式下打 `local/*` id ⇒ OpenRouter 服务不了
    #   ⇒ 前置拒(等价于原行为: 本地型号 + claude + 非 local-only 仍被拦, 只是理由变准了)。
    $stPref = [string]$r['station']
    # ★ O-124 候选① (2026-09-30): route 未声明站（`model: claude` 的自然情形）⇒ **回落到请求站**。
    #   ⚠ 次序: route 的站**优先**（卡明写的别名 `claude-a/-b/-c` 更具体）；两者都在时**不**静默改判
    #   —— 不一致会在批报告里显形（`st=<实际>(req=<请求>)`，见 Get-ActualStation 那处）。
    if (-not $stPref) { $stPref = [string]$PreferredStation }
    if ($useStation -and -not $backendLocal -and $id -match '^local/') {
        Write-Host "REJECT claude-station-egress-local-id ($id) (exit 4) - 站上 OpenRouter 模式只能服务云端 id; 本地 id 请用 sensitivity: local-only"
        return 4
    }
    # W3 步 2 (2026-09-22): 原先这里是一道**"站上变体 + 有附件 ⇒ 一律拒绝"**的 fail-closed 闸
    #   （因为附件只到主控本地、站上读不到 ⇒ 会"缺件跑完"= 假绿灯）。**现已被"把能力做出来"取代**：
    #   下面会为本次 run 在站上建专用工作区并**把附件真的 scp 上去**，任一步失败即 `return 5`
    #   ⇒ **安全性质不变**（绝不在缺件下跑完），但**危险形态从"可见拒绝"变成"可用的能力"**。
    #   ⚠ 撤闸的**依据**不是"代码看着对"，而是**实弹**：`local-only` + `-Cli claude` + `-Attach` 在
    #     真实站上跑通、且 agent **读到了附件**（见 REMEDIATION-PLAN §W3 步 2 的完成记录）。
    #   ⚠ 别再"顺手加回"这道闸：它会把已实现的能力重新关掉；要退回到拒绝，请先说明为什么同步不可靠。
    # ⚠ P0 止血 (2026-09-21, 安全策略洞 · 出网路径①) —— **P3 已把它从"一律拒绝"升级为"分流"**：
    #   原语义: `local-only` 一律不进本通道(本函数是**主控本地** spawn claude, 其
    #   ANTHROPIC_BASE_URL = 云端 OpenRouter ⇒ 出网)。该洞此前**惰性**(备路不可用
    #   `Not logged in`), 2026-09-21 备路修通后**变活** ⇒ 破 DESIGN §358。
    #   **P3 (2026-09-21, 用户裁定"按 sensitivity 分流")**:
    #     · `local-only`  ⇒ **站上**跑 claude + **站上本地引擎**(127.0.0.1:8080) ⇒ **物理不出网**;
    #                       站上不可用 ⇒ **fail-closed**(绝不退回主控本地 = 那会出网)
    #     · 其余 + 路由**未声明站**(别名 `claude`/`claude-opus`) ⇒ **主控本地** spawn(现状, 已实弹验证)
    #     · 其余 + 路由**声明了站**(2026-09-25 新增 `claude-a/-b/-c`) ⇒ **站上**跑 claude +
    #                       **站上 OpenRouter**(按站独立 key) ⇒ 出网; 站不可用 ⇒ 拒跑并列出替代站
    #   站上 claude 打本地引擎的能力已实测(2026-09-21): `claude -p` ⇒ `LOCAL-OK`。
    #   `$useStation` 已在**上方**算好(见那条顺序注释 —— 它必须先于 `$stPref`)。
    $stHost = ''; $stUser = ''; $st = ''
    if ($useStation) {
      if ($backendLocal) {
        # ── 模式①: `local-only` ⇒ 站上 claude + **站上本地引擎**(物理不出网)。逻辑**一字未改**。──
        # ⚠ 2026-09-21 复查修正: `$avoid` **必须优先取参数** —— 原版只读 env, 而**没有人在运行时填
        #   env** ⇒ "优先选与死锁站不同的一站"(P3 设计的一条) **实际未生效**: 兜底时会**优先选中
        #   刚 rc=6 的那一站**(它的引擎"在服务" ⇒ 就绪探针通过, 而它可能已被 wedge)。
        #   现在 AUTO_FALLBACK 调用点把主路死锁站 (`$station`) 传进来(`-AvoidStation`)。
        #   env `AGENT_AVOID_STATION` 保留为**手工覆盖**通道(用于运维/探针)。
        $avoid = if ($AvoidStation) { $AvoidStation } elseif ($env:AGENT_AVOID_STATION) { $env:AGENT_AVOID_STATION } else { '' }
        $cands = Resolve-ClaudeStationCandidates -Avoid $avoid -Stations @('A', 'B', 'C') -Preferred $stPref
        Write-Host "P3_CANDIDATES: $(($cands) -join ',') (pref=$stPref avoid=$avoid)"
        foreach ($st in $cands) {
            $h = Get-TargetHost $st
            if (Test-StationEngineReady -hostName $h -remoteUser $Script:REMOTE_USER -alias 'main') {
                $stHost = $h; $stUser = $Script:REMOTE_USER
                Write-Host "P3_STATION_SELECT: station=$st host=$h (local engine ready) avoid=$avoid"
                break
            }
            Write-Host "P3_STATION_SKIP: station=$st 引擎未就绪 ⇒ 试下一候选"
        }
        if (-not $stHost) {
            Write-Host "REJECT local-only-no-station-engine (exit 4) - 无可用的站上本地引擎 ⇒ fail-closed；**绝不**退回主控本地(会出网)"
            return 4
        }
      } else {
        # ── 模式② (2026-09-25): 非 local-only ⇒ 站上 claude + **站上 OpenRouter**(出网, 按站独立 key)──
        #   就绪判据**不是**"引擎在服务" —— 该模式物理上不需要站上引擎(2026-09-25 实测: 站上引擎未加载
        #   (`/props` 000)仍可出网)。判据换成 ssh 可达 + `claude` 可执行 + 站上 `~/.config/rpc/openrouter.key` 存在。
        #   ⚠ **不静默换站**(用户裁定 2026-09-25): 首选站不可用 ⇒ **拒跑**, 并**列出可用替代站**供用户裁定。
        #     理由: 换站会**静默换账户**(每站独立 OpenRouter 账户 ⇒ 限流/配额归属不同) + 让"claude-a 落在 A"
        #     这个调用方预期失真 ⇒ 属"两件事说成一件"。要换站, 请调用方换别名重发。
        if (Test-StationClaudeEgressReady -hostName (Get-TargetHost $stPref) -remoteUser $Script:REMOTE_USER) {
            $st = $stPref; $stHost = Get-TargetHost $stPref; $stUser = $Script:REMOTE_USER
            Write-Host "CLAUDE_EGRESS_STATION_SELECT: station=$st host=$stHost (backend=OpenRouter)"
        } else {
            $alt = @()
            foreach ($c in @('A', 'B', 'C')) {
                if ($c -eq $stPref) { continue }
                if (Test-StationClaudeEgressReady -hostName (Get-TargetHost $c) -remoteUser $Script:REMOTE_USER) { $alt += $c }
            }
            $altTxt = if (@($alt).Count -gt 0) { ($alt -join ',') } else { '无' }
            Write-Host "REJECT claude-station-unavailable=$stPref (exit 4) - 目标站不可用(ssh 不可达 / 缺 claude / 缺站上 openrouter.key)；换站需用户裁定 ⇒ 现可用的替代站: $altTxt"
            return 4
        }
      }
    }
    # ── ★★ X1 甲（2026-10-20 · 用户裁「按建议方案执行 R4 和 X1 的裁定与落地」）──────────────
    #   本路（claude）**选站**的 run 级留痕 —— 与主路 `Invoke-Task` 用**同一形状**（`New-EgressPick`）。
    # ★ 为什么备路必须**自建**而不是共用主路那个：主路的 `$egressPick` 是**函数局部**变量
    #   ⇒ 传不到本函数（`Invoke-Task-Claude` 只收 `-GuardSink`，不收它）。
    # ★ 为什么不复用本路的 `model`（站上分支写 `station:<站>/<别名>`）：那个只答"**哪站**"、答不了
    #   "**凭什么**"（`basis` + 候选序）；且 `exec_host` 只是 `Resolve-D7Hosts` 对 `$st` 的**投影**、
    #   **不是**独立观测（同族：`Get-ActualStation` 正是为"投影报错站"而建的读侧判据）。
    # ★ "跑过才加"：`$useStation` 为假（主控本地 spawn ⇒ **无站可选**）⇒ 保持 `$null` ⇒ 不落空段。
    $egressPick = $null
    if ($useStation) {
        $egressPick = New-EgressPick -Alias $m -RouteStation $stPref -Chosen $st `
                                     -Candidates $(if ($backendLocal) { @($cands) } else { @($stPref) }) `
                                     -Basis $(if ($backendLocal) { 'local-engine-ready' } else { 'openrouter-ready' })
    }
    # 硬闸（P2 的核心: 判据输入从"型号前缀"改为"**后端出网属性**"）。`$backendLocal` ⇒ 不出网(放行 local-only);
    #   否则 ⇒ 出网 ⇒ local-only 必须被拒。**保留本闸是防线**: 若将来有人加了新的云端 claude
    #   后端却忘了同步 `$backendLocal`, 它仍会拦(而不是静默放行)。
    #   ⚠ 2026-09-25: 入参由 `(-not $useStation)` 改为 `(-not $backendLocal)` —— **值等价**(local-only ⟺ 站在站上),
    #     但语义**独立于位置**: 后端属性只由 sensitivity 判, 不再被"跑在哪台机器"污染。
    $rej = Get-SensitivityBackendReject -sensitivity $sens -backendEgress (-not $backendLocal)
    if ($rej) {
        Write-Host "REJECT $rej (claude-direct, $id) exit 4 - no override channel (owner-policy)"
        return 4
    }
    # W4 裁定 B（2026-09-22）: **附件默认不出网**。claude 通道的后端属性同样按**运行时**判
    #   （站上本地 claude ⇒ 不出网 ⇒ 放行; 主控本地 ⇒ OpenRouter 云端 ⇒ 需显式放行）。
    $rejAtt = Get-AttachEgressReject -attachCount @($attach).Count -backendEgress (-not $backendLocal) -declared $fm['attach-egress']
    if ($rejAtt) {
        Write-Host "REJECT $rejAtt (claude-direct, $id) exit 4 - 附件默认不出网; 卡里加 ``attach-egress: ok`` 才放行"
        return 4
    }

    $prof = Resolve-Profile -model $m -complexity $complexity -taskType $taskType
    Write-Host "PROFILE: profile=$($prof.profile) ctx=$($prof.context) max_out=$($prof.max_output) flavor=$($prof.flavor) (claude local)"

    # O-63 (2026-09-25): 与主路**用同一个**原子抢占（唯一性判据同为 `agent-out\<ts>` ⇒ **跨通道**也不会撞）。
    #   由来: O-60 曾给备路补 `Test-Path` 式去重，但实测证明那只是 check-then-act —— 两个并发 claude run
    #   同时通过检查、取到同一 ts（`TS_DEDUP` 一次未打印），共用 scratch **且共用 runDir**（只出一个 runDir，
    #   5 件 vs 正常 9 件，一方 rc=7）。⇒ 换 `Get-UniqueRunStamp` 的 create-or-fail。
    $ts = Get-UniqueRunStamp -ProjOutRoot (Join-Path $projRoot 'agent-out')
    if (-not $ts) { Write-Host "ABORT: 无法取得唯一 run 时间戳(exit 13)"; return 13 }
    $scratch = Join-Path $env:TEMP "agent-cli-claude-$ts"
    New-Item -ItemType Directory -Path $scratch -Force | Out-Null
    $promptIn  = Join-Path $scratch '.claude-prompt.txt'
    $contIn    = Join-Path $scratch '.claude-continue.txt'
    $outTxt    = Join-Path $scratch 'agent-output.txt'
    $errTxt    = Join-Path $scratch 'claude-err.txt'
    $metaTxt   = Join-Path $scratch '.meta'
    $accTxt    = Join-Path $scratch 'accept-output.txt'
    $accGoldTxt= Join-Path $scratch 'accept-golden-output.txt'
    $goldenCmdTxt = Join-Path $scratch '.golden-cmd.txt'

    # ---- prompt assembly (镜像远程分支; claude 本地不需要 base64, 直写 UTF-8 文件喂 stdin) ----
    $promptFull = "[proj:$proj]`n$($fm['task'])"
    if ($fm['body']) { $promptFull += "`n`n" + $fm['body'] }
    # ---- 危险面判据 (O-62/C3, **单一真值**; 本函数两处租约共用) -------------------------------
    # 危险面 = 有附件 ∨ golden active ⇒ 取**排他**; 否则**共享**(rwlock) ⇒ 良性并发不受影响。
    #   ⚠ 回归经过(2026-09-25 实测): 第一版把备路租约写死 `-Exclusive $true` ⇒ 良性跨通道配对
    #     (只读·无附件, 如 6 并发里的 oc+cc 同站对)也被串行化 ⇒ 跨通道对照实验当场 `REJECT claude-station-busy`。
    #     漏掉它的原因: 只复跑了 claude×claude, 没复跑 6 并发。
    #   ⚠ 必须在此处(两处租约**之前**)**单点**计算 —— 原先只在"有附件"块内算 ⇒ **无附件的站上 golden run**
    #     读到 `$null`(=$false=共享), 而 golden 注入是**共享面写入** ⇒ 危险序① 漏挡(同一件事两份判据的经典后果)。
    $g = $fm['accept-golden']
    $goldenActive = [bool]($g.source -and $g.cmd)
    $leaseX = (($attach.Count -gt 0) -or $goldenActive)
    $attachEntries = @()
    if ($attach.Count -gt 0) {
        # O-62/C3 补 (2026-09-25): **本地模式**也有同族共享面 —— 附件被复制到 `<projRoot>\.attach`
        #   （**非 per-run**，见下面两行）⇒ 同 proj 并发**本地** claude run 会互覆（§29.4 边界②）。
        #   租约必须放在**复制之前**才覆盖得住。
        #   ⚠ 模式 `$leaseX`(危险面) 在**本函数开头**单点计算（两处租约共用；含"实测回归"经过，见上）。
        #   ★ 上一条的意思: 本块只在**有附件**时进 ⇒ 无附件就压根不碰 `.attach` ⇒ 良性并发不受影响。
        #   ⚠ key 用 `'local'`: 与站上租约是**两个不同资源**（一个在控制台 `projRoot\.attach`，一个在站上 `WSROOT/<proj>`）。
        # O-62/C3 (2026-09-25, **实测回归修正**): 模式一律由危险面 `$leaseX` 决定 —— 写死 `-Exclusive $true`
        #   会把良性跨通道配对（只读·无附件，如 6 并发里的 oc+cc 同站对）也串行化 ⇒ 对照实验当场
        #   `REJECT claude-station-busy`。漏掉它的原因是**只复跑了 claude×claude，没复跑 6 并发**。
        $leaseLocal = Enter-WorkspaceLease -Key "local/$proj" -Exclusive $leaseX -Why 'claude-local'
        if (-not $leaseLocal) {
            Write-Host "REJECT claude-local-busy (exit 3) - 同 proj($proj) 已有**本地带附件**的 claude 派发在跑 (O-62; DEV-LOG §29.4)"
            return 3
        }
        Write-Host "LEASE_ACQUIRED: claude-local $proj (exclusive; 因有附件 ⇒ 会写 <projRoot>\.attach)"
        # claude cwd=projRoot -> attach 复制到 projRoot\.attach (与远程 workspace 语义一致)
        $attachLocal = Join-Path $projRoot '.attach'
        New-Item -ItemType Directory -Path $attachLocal -Force -EA SilentlyContinue | Out-Null
        $names = @()
        foreach ($a in $attach) {
            if (-not (Test-Path $a)) { Write-Host "attach missing (skip): $a"; continue }
            $name = Split-Path $a -Leaf
            $isDir = Test-Path $a -PathType Container
            $srcAbs = $a
            try { $srcAbs = (Resolve-Path -LiteralPath $a -EA Stop).Path } catch { }
            try { Copy-Item $a (Join-Path $attachLocal $name) -Recurse -Force -EA Stop; $names += $name } catch { Write-Host "ATTACH_WARN: local copy failed: $a ($($_.Exception.Message))"; continue }
            # O-15/AUDIT (2026-09-21): 附件身份 —— 与主路缺口 5 同目标, 但**无远端 attach-manifest**
            #   (claude 本地执行不产该件) ⇒ 摘要取自**本地源文件**哈希(复制到 .attach/ 的注入字节)。
            #   单文件 = 其字节哈希; 目录 = 对 `relpath:sha256` 行整体哈希的**树摘要**(Get-Sha256Lines)。
            $lines = New-Object System.Collections.ArrayList
            if (-not $isDir) {
                [void]$lines.Add("$name`:" + (Get-FileHash -Algorithm SHA256 $srcAbs).Hash.ToLower())
                $files = 1
            } else {
                $files = 0
                foreach ($f in @(Get-ChildItem -LiteralPath $srcAbs -Recurse -File -EA SilentlyContinue)) {
                    $files++
                    $rel = Join-Path $name ($f.FullName.Substring($srcAbs.Length).TrimStart('\','/'))
                    [void]$lines.Add("$rel`:" + (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLower())
                }
            }
            $attachEntries += [ordered]@{ name=$name; src=$srcAbs; kind=$(if($isDir){'dir'}else{'file'}); files=$files; sha256=Get-Sha256Lines $lines }
        }
        if ($names.Count -gt 0) {
            $promptFull += "`n`n[attachments in workspace .attach/]: " + ($names -join ', ')
            $promptFull += "`n(attachments staged under .attach/ - read as needed)"
        }
    }
    # ── W3 步 2 (2026-09-22): **站上变体 = 主路同一套工作区**（附件 + 项目文件都在执行点）──────────
    # 两件事:
    #   ① **同步项目工作区** —— 与主路**同函数、同语义**（`Invoke-Workspace -act sync`）: 站上 claude
    #      若没有项目工作区, 卡里"读 `src/x.py`"这类**项目相对路径一律解析不到**, 而**没有任何判据
    #      会因此报错** ⇒ 属"缺件却跑完"的同一族(假绿灯)。rc 语义也照抄主路(NETFAIL⇒5 / 其它⇒6)
    #      ⇒ **失败即不跑**(fail-closed)。⚠ **刻意不另造"第二套工作区概念"**(如自建 scratch 目录):
    #      两套工作区会让"附件在哪儿/项目文件在哪儿"随路径而异, 而这类分叉正是本仓反复踩的坑。
    #   ② **附件落到同一个工作区的 `.attach/`** —— 与主路**完全同址** ⇒ 两边 prompt 里的相对引用
    #      `.attach/<name>` 语义一致。步骤: 建工作区(若缺) → **只 reset `.attach/`** → 逐件 scp;
    #      **任一步失败 ⇒ `return 5`**(fail-closed: 宁可不跑, 也不在缺件下跑完)。
    # ⚠ **工作区必须"每项目稳定"**(`<WSROOT>/<proj>`), 不能"每次唯一": `claude --continue` 是**按目录**
    #   恢复会话的 ⇒ 每次换新目录会让**续接路径永远找不到上一次会话**(长卡续接静默失效)。同理**不删**
    #   工作区本身, 只清 `.attach/`。
    # ⚠ 撤掉旧闸的依据是**实弹**(见 REMEDIATION-PLAN §W3 步 2): 站上 cwd = 该项目工作区 + 附件唯一
    #   marker 出现在 agent 输出里 ⇒ 附件在站上确实可读; 项目文件面由"该工作区确有项目文件"佐证。
    $stWorkDir = ''
    if ($useStation) {
        # O-62/C3 (2026-09-25): **同站同 proj** 的租约 —— 必须**在 staging 之前**取，否则覆盖不到危险序①
        #   （备路是 `rm -rf $W/.attach` + scp 在锁外 ⇒ 只锁"执行相"等于没锁）。理由/边界见函数内注释。
        #   模式由危险面 `$leaseX` 决定（本函数开头单点算）: 危险面 ⇒ 排他; 否则 ⇒ 共享 ⇒ 良性并发保留。
        $lease = Enter-WorkspaceLease -Key "st-$st/$proj" -Exclusive $leaseX -Why 'claude-station'
        if (-not $lease) {
            Write-Host "REJECT claude-station-busy (exit 3) - 同站($st)同 proj($proj) 已有**排他**备路派发在跑 (O-62/C3; DEV-LOG §28.1)"
            return 3
        }
        Write-Host "LEASE_ACQUIRED: claude-station $st/$proj ($(if ($leaseX) { 'exclusive' } else { 'shared' }); 释放=本进程退出)"
        Write-Host "CLAUDE-STATION: sync 项目工作区 -> $proj (station=$st)"
        try { Invoke-Workspace -proj $proj -act 'sync' -Station $st | Out-Null }
        catch {
            $smsg = $_.Exception.Message
            if ($smsg -like 'NETFAIL*') { Write-Host "CLAUDE-STATION sync network failure: $smsg"; return 5 }
            Write-Host "CLAUDE-STATION sync failed: $smsg"
            Write-Host "  ⇒ 站上工作区可能尚未建立; 先跑: agent workspace $proj --create --station $st"
            return 6
        }
        $stWorkDir = "$Script:WORKSPACE_ROOT/$proj"
        $bodyReset = @"
set -eu
W="$stWorkDir"
mkdir -p "`$W"
# 只清 ``.attach/``(残留件会污染本次); **不删** ``W`` 本身 —— 见上"每项目稳定"那条(``claude --continue``)
rm -rf "`$W/.attach" && mkdir -p "`$W/.attach"
"@
        Invoke-RemoteScript -HostName $stHost -ScriptBody $bodyReset -LocalName "agent-cli-claude-ws-reset.sh" | Out-Null
        foreach ($a in @($attach)) {
            # 与本地支同语义: 源不存在 ⇒ 跳过(上面循环已 `attach missing (skip)` 告警, 且 prompt 未引用它)
            if (-not (Test-Path $a)) { continue }
            $nm2 = Split-Path $a -Leaf
            if (Test-Path $a -PathType Container) {
                $bodyMk = @"
set -eu
mkdir -p "$stWorkDir/.attach/$nm2"
"@
                Invoke-RemoteScript -HostName $stHost -ScriptBody $bodyMk -LocalName "agent-cli-claude-attach-mkdir.sh" | Out-Null
                & scp -q -r -o BatchMode=yes -o ConnectTimeout=8 $a "${stUser}@${stHost}:$stWorkDir/.attach/" 2>&1 | Out-Null
            } else {
                & scp -q -o BatchMode=yes -o ConnectTimeout=8 $a "${stUser}@${stHost}:$stWorkDir/.attach/" 2>&1 | Out-Null
            }
            if ($LASTEXITCODE -ne 0) {
                Write-Host "REJECT claude-station-attach-sync-failed (exit 5) - 附件上站失败: $a ⇒ fail-closed(宁可不跑, 也不在缺件下跑完)"
                return 5
            }
            Write-Host "ATTACH_OK(station): $a -> $stWorkDir/.attach/$nm2"
        }
        Write-Host "P3_CLAUDE_WORKDIR: $stWorkDir (站上 claude 的 cwd; 附件 $(@($attach).Count) 件)"
    }
    if ($prof.thinking -eq 'ON' -and $prof.profile -in @('short','reason')) {
        $promptFull += "`n`n(concise reply expected: minimize thinking, give key steps + final result)"
    }
    if ($sens -eq 'sanitized') {
        # 与主路同一判据(裁定 §5-1): 不可安全抹除 ⇒ 拒发。备路**同规矩**, 免得"主路守、备路漏"。
        $scrubBlock = Get-ScrubBlockReason $promptFull
        if ($scrubBlock) { Write-Host "REJECT $scrubBlock (claude-direct) exit 4 - 卡内含不可安全抹除项 ⇒ fail-closed"; return 4 }
        Write-Host 'SANITIZED gate: scrubbing prompt (P1a)'; $promptFull = Invoke-Scrubber $promptFull
    }
    [IO.File]::WriteAllText($promptIn, $promptFull, $utf8NoBom)
    $promptSha = Get-Sha256Text $promptFull
    Write-Host "PROMPT_SHA=sha256:$promptSha scratch=$scratch"

    # ---- accept criteria ----
    $accept = @($fm['accept'] | Where-Object { $_.Trim() })
    # ---- golden (O-12 M2, 本地注入) ----
    # ⚠ `$g` / `$goldenActive` **不在这里算** —— 已在**本函数开头**(危险面判据处)**单点**计算，
    #   因为**租约模式**依赖它（无附件但 golden ⇒ 排他）。此处再算一份就是"同一件事两份判据"(本仓头号坑)。
    $goldenSha = ''; $goldenBase = ''
    if ($goldenActive) {
        try { $gSrc = Resolve-Path (Join-Path $Script:REPO_ROOT $g.source) -ErrorAction Stop } catch {
            Write-Host "GOLDEN_SOURCE_MISSING: $($g.source)"; return 2 }
        $goldenBase = [IO.Path]::GetFileName($gSrc)
        $goldenSha = (Get-FileHash -Algorithm SHA256 $gSrc).Hash.ToLower()
        # O-166 (2026-10-23): **不在 spawn 前落盘** —— golden 在 agent 结束后注入到
        #   `$judgeRoot/.golden`（见下方 golden gate），避免 agent 读到判据后 gaming。
        Write-Host "GOLDEN_ACTIVE base=$goldenBase sha=$goldenSha"
    }

    # ---- run + continue loop (stopwatch) ----
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $stateFile = Join-Path $scratch '.agent-state.json'
    # B3: 备路也落 P2 词（唯一真值同上）。
    # ⚠⚠ **本行是「角色禁项 PRM」的冲突点**：★ 冲突面 = **【出网档 且 无站路由/pin】** 那一路
    #   —— 它 `$useStation=$false` ⇒ **主控本地 spawn**（本函数上方那段注释 L3709-3710 逐字：
    #   "其余一律 OpenRouter …… 主控本地 或 站上, 由 $useStation 决定在哪台机器"），
    #   而契约 §1.4 写「主控站不执行任务本体」⇒ **冲突成立**。
    #   ⚠⚠ **不是 `local-only` 档**：那档 `$backendLocal=$true` ⇒ `$useStation=$true` ⇒ 跑在**站上**，
    #   **不触** PRM。（B3 首版把冲突面误写成 "local 档在主控本地跑"，已就地更正。）
    #   本批**不擅自裁决**：只如实落词 + 就地标注；裁法见契约 §1.6，台账 `O-136`。
    [IO.File]::WriteAllText($stateFile, '{"state":"' + $Script:STATE_EXECUTING + '","task_id":"' + $ts + '","host":"agent-cli-claude"}', $utf8NoBom)

    # P3: **只换 runner**, 上层编排(归档/accept/golden/usage/证据面/resume)零改动 —— 两者同契约。
    #   站上分支的型号用引擎接受的别名 `main`(站上既有 settings 也是这么做的:
    #   `modelOverrides: claude-opus-4-6 -> main`) ⇒ 与云端分支的 `$id` 语义不同, 故分开传。
    # ── 台账 / run.json 的 `model` 列: **必须写"实际执行身份"**, 不能写路由 id ────────────────
    # 原先两处都写 `$id`(= 路由/别名指向的型号)。站上分支实际跑的是**站上本地引擎**(别名 main)
    #   ⇒ 对一个 `local-only`("物理不出网")的 run, 台账与 .agent-run.json 会**报一个云端型号**
    #   (实测 run `202609221331304084` 写成 `thinkingmachines/inkling:free`)。
    #   ⚠ 为何要紧: 这两件都是**真值源**, 而"按 model 列判该 run 是否出网"是个**看起来能用**的判据
    #   ⇒ 会把不出网的 run 读成出网（方向: 假警报; **同族的反向错误会掩盖真出网**）。
    #   ⇒ 站上分支写 `station:<站>/<实际模型>`(= 位置 + 实际模型); 非站上分支**保持 `$id`**(那时它就是真值)。
    #   ⚠ 信息不丢: 请求的路由 id 仍可从**归档的卡**(`card.md`, run 的证据件之一)+ `ROUTE_TABLE` 复原。
    #   ⚠ 2026-09-25: 站上分支的 `--model` 实参**按后端分**: 本地引擎用引擎别名 `main`(站上 settings 也是
    #     这么映射的); 站上 OpenRouter 则必须用**真 id** —— 给 OpenRouter 发 `main` 会被当成未知模型。
    #     故 `$stModelAlias` 由 `$backendLocal` 决定(单一真值, 回避"两处各写一份而漂移")。
    $stModelAlias = if ($backendLocal) { 'main' } else { $id }
    $execModel = if ($useStation) { "station:$st/$stModelAlias" } else { $id }
    # O-42 (2026-09-24) / O-188 (2027-01-01): claude 通道 `-p` 的权限开关。`settings.json` 的 `defaultMode` 在 `-p` 下**不生效**,
    #   须 CLI 显式传。产物型任务(readonly=$false)需要写 ⇒ `--permission-mode acceptEdits`;
    #   `readonly: true` 的卡**显式**传 `--permission-mode default`(Manual) —— 不依赖 `-p` 的版本默认值
    #   (O-188 U-5: 默认模式随版本/运行方式漂移; 破卡面契约 = D-06/D-07 同级安全面)。
    #   正反注入见 _fm_golden_test.ps1 的 O-42 段。
    $pmArg = if ($readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }
    # 2026-09-25: 站上脚本按后端写**不同的**临时 settings(local = 站上本地引擎 / or = 站上 OpenRouter)。
    #   `-ModelId` 只在 or 模式需要(写进 settings 的 ANTHROPIC_MODEL); local 模式由引擎别名 `main` 管。
    $stMode = if ($backendLocal) { 'local' } else { 'or' }
    $stModelId = if ($backendLocal) { '' } else { $id }
    # ══ O-165/O-166 (2026-10-23): 判定根 = 执行点（**唯一实现点**）══════════════════════
    #   accept / accept-golden / `.run-marker` / state-pull 全部派生自 `$judgeRoot`；
    #   ⚠ 禁止在各处再写 `if ($useStation) { $stWorkDir }`（同一事实两处表达 = 本仓头号形态）。
    $judgeRoot  = if ($useStation) { $stWorkDir } else { $projRoot }
    $judgeWhere = if ($useStation) { "station-bash host=$stHost cwd=$judgeRoot" } else { "bash-local cwd=$judgeRoot" }
    # O-167 (2026-10-23): 卡声明产物路径（陈旧件判据的唯一路径来源；与主路共用 Get-DeclaredProductPaths）。
    $productPaths = @(Get-DeclaredProductPaths $fm['evidence-manifest']['subjects'])
    $productB64 = if ($productPaths.Count -gt 0) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((($productPaths | ForEach-Object { "$([int]$_.glob)`t$($_.src)`t$($_.path)" }) -join "`n"))) } else { '' }
    # ★★ O-29 同族② (2026-10-23): `.run-marker` **窗口起点** —— claude 路此前**从不创建**它
    #   （主路是在 body 里 `: > "$W/.run-marker"`），而产物拉回的 glob 唯一性判据以它为窗口。
    #   不建 ⇒ marker 缺失 ⇒ 窗口==候选：`out/` 是**累积**的，真实工作区几乎必然"候选 >1 ⇒ 拒"
    #   （或退化成旧语义后丢件 —— 实测 run `dogfood/202610081856215133`）。
    #   ⚠ 必须在**首次 spawn 之前**创建；resume 共用同一窗口（与主路同语义）。
    if ($useStation) {
        Invoke-RemoteScript -HostName $stHost -LocalName 'agent-cli-claude-run-marker.sh' `
            -ScriptBody ("set -eu`n: > `"$judgeRoot/.run-marker`"`n") | Out-Null
    } else {
        [IO.File]::WriteAllText((Join-Path $judgeRoot '.run-marker'), '', $utf8NoBom)
    }
    if ($useStation) {
        $rcov = Invoke-ClaudeFly-Station -hostName $stHost -remoteUser $stUser -argStr ('-p "" --model "' + $stModelAlias + '"' + $pmArg) -stdin $promptIn -stdout $outTxt -stderr $errTxt -scratch $scratch -budgetS $timeout -WorkDir $stWorkDir -Mode $stMode -ModelId $stModelId
    } else {
        $rcov = Invoke-ClaudeFly -argStr ('-p "" --model "' + $id + '"' + $pmArg) -stdin $promptIn -stdout $outTxt -stderr $errTxt -scratch $scratch -budgetS $timeout -cwd $projRoot
    }
    $rc = $rcov['code']; $rcMsg = $rcov['msg']; if ($rcMsg) { Write-Host "CLAUDE_RUN_WARN: $rcMsg" }
    Write-Host "claude first rc=$rc"

    # O-24 P0-① resume loop (本地等价): 失败 <=3 次续接, 每次独立预算 continueTimeout; O-46 加退避
    $contAttempt = 0
    $contB64 = "Q29udGludWUgdGhlIHVuZmluaXNoZWQgdGFzayBmcm9tIHdoZXJlIGl0IHN0b3BwZWQuIFJlLXJlYWQgbmVlZGVkIGZpbGVzLCBjb21wbGV0ZSB3aGF0IHdhcyBsZWZ0LCB0aGVuIHZlcmlmeSBwZXIgb3JpZ2luYWwgY3JpdGVyaWEu"
    # O-168 丙 (2026-10-24): rc=14 = 站上本地引擎 ctx 不足的 fail-fast ⇒ 不 resume（重试不会变）。
    while ($rc -ne 0 -and $rc -ne 14 -and $contAttempt -lt 3) {
        $contAttempt++
        # O-46 退避: stderr 命中上游 503/504/过载 → 长退避(30s)尊重 provider 冷却; 否则短退避(5s)
        $errText = if (Test-Path $errTxt) { Get-Content $errTxt -Raw -ErrorAction SilentlyContinue } else { '' }
        if ($errText -match '503|504|provider_overloaded|Service temporarily overloaded|idle timeout') { Start-Sleep -Seconds 30 } else { Start-Sleep -Seconds 5 }
        Add-Content $outTxt "`n=== RESUME[$contAttempt] prev_rc=$rc ==="
        [IO.File]::WriteAllText($contIn, ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($contB64))), $utf8NoBom)
        if ($useStation) {
            $rcov = Invoke-ClaudeFly-Station -hostName $stHost -remoteUser $stUser -argStr ('--continue -p "" --model "' + $stModelAlias + '"' + $pmArg) -stdin $contIn -stdout $outTxt -stderr $errTxt -scratch $scratch -budgetS $continueTimeout -WorkDir $stWorkDir -Mode $stMode -ModelId $stModelId
        } else {
            $rcov = Invoke-ClaudeFly -argStr ('--continue -p "" --model "' + $id + '"' + $pmArg) -stdin $contIn -stdout $outTxt -stderr $errTxt -scratch $scratch -budgetS $continueTimeout -cwd $projRoot
        }
        $rc = $rcov['code']; $rcMsg = $rcov['msg']; if ($rcMsg) { Write-Host "CLAUDE_RESUME_WARN: $rcMsg" }
        Add-Content $outTxt "`n=== RESUME[$contAttempt] rc=$rc ==="
        Write-Host "claude resume[$contAttempt] rc=$rc"
    }
    $sw.Stop()
    $runS = [int]$sw.Elapsed.TotalSeconds
    if ($rc -eq 124 -or $rc -eq 137) { $rc = 6 }   # `timeout` 哨兵 -> 6 (含 `-k` KILL 的 137; 镜像远程 DESIGN §9.5)

    # ---- golden gate (先于 accept, inv 2/5) ----
    # O-165/O-166 (2026-10-23): 注入/判据**同根** = `$judgeRoot`（本地 copy / 站上 scp）；
    #   注入时机 = agent 结束**之后**（防 agent 读 golden）；本地判完清理。
    $acceptGoldenOk = 1
    if ($goldenActive) {
        $gDir = Join-Path $judgeRoot '.golden'
        if (-not $useStation) {
            [IO.File]::WriteAllText($accGoldTxt, "ACCEPT_GOLDEN_MODE=$judgeWhere`nJUDGE_ROOT=$judgeRoot`n", $utf8NoBom)
            try {
                Remove-Item -LiteralPath $gDir -Recurse -Force -ErrorAction SilentlyContinue | Out-Null
                New-Item -ItemType Directory -Path $gDir -Force | Out-Null
                Copy-Item $gSrc (Join-Path $gDir $goldenBase) -Force
                $gFile = Join-Path $gDir $goldenBase
                if (-not (Test-Path -LiteralPath $gFile)) {
                    Write-Host "GOLDEN_MISS"; Add-Content $accGoldTxt "GOLDEN_MISS"; $acceptGoldenOk = 0
                } else {
                    $h = (Get-FileHash -Algorithm SHA256 $gFile).Hash.ToLower()
                    if ($h -ne $goldenSha) {
                        Write-Host "GOLDEN_TAMPERED"; Add-Content $accGoldTxt "GOLDEN_TAMPERED"; $acceptGoldenOk = 0
                    } else {
                        $garc = Invoke-LocalBashCmd -bashPath $bashPath -cmd $g.cmd -cwd $judgeRoot -logFile $accGoldTxt
                        Add-Content $accGoldTxt "--- GOLDEN_RC=$garc"
                        if ($garc -ne 0) {
                            Write-Host "GOLDEN_FAIL rc=$garc"; Add-Content $accGoldTxt "GOLDEN_FAIL rc=$garc"; $acceptGoldenOk = 0
                        }
                    }
                }
            } catch {
                Write-Host "GOLDEN_EXEC_FAIL: $($_.Exception.Message)"
                Add-Content $accGoldTxt "GOLDEN_EXEC_FAIL: $($_.Exception.Message)"; $acceptGoldenOk = 0
            } finally {
                Remove-Item -LiteralPath $gDir -Recurse -Force -ErrorAction SilentlyContinue | Out-Null
            }
        } else {
            $gOutName = ".accept-golden-output.$ts.txt"
            try {
                $prep = "set -eu`nrm -rf `"$judgeRoot/.golden`"`nmkdir -p `"$judgeRoot/.golden`" `"$judgeRoot/out`"`n"
                Invoke-RemoteScript -HostName $stHost -LocalName "agent-cli-claude-golden-prep-$ts.sh" -ScriptBody $prep | Out-Null
                $rtG = if ($stUser) { "$stUser@$stHost" } else { $stHost }
                scp -q -o BatchMode=yes -o ConnectTimeout=10 $gSrc.Path "${rtG}:$judgeRoot/.golden/$goldenBase" 2>$null
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "GOLDEN_PUSH_FAIL"
                    [IO.File]::WriteAllText($accGoldTxt, "ACCEPT_GOLDEN_MODE=$judgeWhere`nGOLDEN_PUSH_FAIL`n", $utf8NoBom)
                    $acceptGoldenOk = 0
                } else {
                    $gScript = New-StationGoldenScript -JudgeRoot $judgeRoot -RunStamp $ts -GoldenSha $goldenSha -GoldenBase $goldenBase `
                                -GoldenCmdB64 ([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($g.cmd)))
                    $grc = Invoke-RemoteScript -HostName $stHost -LocalName "agent-cli-claude-golden-$ts.sh" -ScriptBody $gScript
                    scp -q -o BatchMode=yes -o ConnectTimeout=10 "${rtG}:$judgeRoot/out/$gOutName" $accGoldTxt 2>$null
                    if ($LASTEXITCODE -ne 0) {
                        Write-Host "GOLDEN_OUTPUT_PULL_FAIL"
                        [IO.File]::WriteAllText($accGoldTxt, "ACCEPT_GOLDEN_MODE=$judgeWhere`nGOLDEN_OUTPUT_PULL_FAIL`n", $utf8NoBom)
                        $acceptGoldenOk = 0
                    } else {
                        Add-Content $accGoldTxt "ACCEPT_GOLDEN_MODE=$judgeWhere"
                        if ($grc -ne 0) { $acceptGoldenOk = 0 }
                    }
                }
            } catch {
                Write-Host "GOLDEN_EXEC_FAIL: $($_.Exception.Message)"
                [IO.File]::WriteAllText($accGoldTxt, "ACCEPT_GOLDEN_MODE=$judgeWhere`nGOLDEN_EXEC_FAIL: $($_.Exception.Message)`n", $utf8NoBom)
                $acceptGoldenOk = 0
            }
        }
        if (-not $useStation) { Add-Content $accGoldTxt "ACCEPT_GOLDEN_OK=$acceptGoldenOk" }
        if ($acceptGoldenOk -eq 1) { Write-Host "ACCEPT_GOLDEN_OK=1" } else { Write-Host "ACCEPT_GOLDEN_OK=0" }
    }
    # ---- accept gate (A14) ----
    # O-165 (2026-10-23): 判据根 = `$judgeRoot`（本地 Git Bash / 站上 bash，与执行点同根）。
    #   输出逐行落 `accept-output.txt`(与主路契约一致) —— 备路此前用 `*> $null` **丢弃输出**,
    #   只留 rc, 出 bug 无从复核。
    $acceptOk = 1
    if ($accept.Count -gt 0) {
        if ($useStation) {
            $acceptB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($accept -join "`n")))
            $accScript = New-StationAcceptScript -JudgeRoot $judgeRoot -RunStamp $ts -AcceptB64 $acceptB64 -ProductB64 $productB64
            $aOutName = ".accept-output.$ts.txt"
            try {
                $acrc = Invoke-RemoteScript -HostName $stHost -LocalName "agent-cli-claude-accept-$ts.sh" -ScriptBody $accScript
                $rtA = if ($stUser) { "$stUser@$stHost" } else { $stHost }
                scp -q -o BatchMode=yes -o ConnectTimeout=10 "${rtA}:$judgeRoot/out/$aOutName" $accTxt 2>$null
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "ACCEPT_OUTPUT_PULL_FAIL"
                    [IO.File]::WriteAllText($accTxt, "ACCEPT_MODE=$judgeWhere`nACCEPT_OUTPUT_PULL_FAIL`nACCEPT_OK=0`n", $utf8NoBom)
                    $acceptOk = 0
                } else {
                    Add-Content $accTxt "ACCEPT_MODE=$judgeWhere"
                    if ($acrc -ne 0) { $acceptOk = 0 }
                }
            } catch {
                Write-Host "ACCEPT_EXEC_FAIL: $($_.Exception.Message)"
                [IO.File]::WriteAllText($accTxt, "ACCEPT_MODE=$judgeWhere`nACCEPT_EXEC_FAIL: $($_.Exception.Message)`nACCEPT_OK=0`n", $utf8NoBom)
                $acceptOk = 0
            }
        } else {
            Write-Host "ACCEPT_MODE=$judgeWhere"
            [IO.File]::WriteAllText($accTxt, "ACCEPT_MODE=$judgeWhere`nJUDGE_ROOT=$judgeRoot`n", $utf8NoBom)
            if ($productPaths.Count -gt 0) {
                $mk = Get-Item -LiteralPath (Join-Path $judgeRoot '.run-marker') -ErrorAction SilentlyContinue
                $mkTime = if ($mk) { $mk.LastWriteTime } else { [datetime]::MinValue }
                foreach ($pr in $productPaths) {
                    if ($pr.glob) {
                        $pat = Split-Path $pr.src -Leaf
                        $wp = New-Object System.Management.Automation.WildcardPattern($pat, [System.Management.Automation.WildcardOptions]::None)
                        $n = @(Get-ChildItem -LiteralPath (Join-Path $judgeRoot 'out') -File -ErrorAction SilentlyContinue |
                               Where-Object { -not $_.Name.StartsWith('.') -and $_.LastWriteTime -ge $mkTime -and $wp.IsMatch($_.Name) }).Count
                        if ($n -ne 1) { Add-Content $accTxt "STALE_PRODUCT: $($pr.src) (window count=$n, require 1)"; $acceptOk = 0 }
                    } else {
                        $fp = Join-Path $judgeRoot ($pr.src -replace '/','\')
                        if (-not (Test-Path -LiteralPath $fp)) {
                            Add-Content $accTxt "STALE_PRODUCT: $($pr.src) (missing)"; $acceptOk = 0
                        } elseif ($mk -and ((Get-Item -LiteralPath $fp).LastWriteTime -lt $mk.LastWriteTime)) {
                            Add-Content $accTxt "STALE_PRODUCT: $($pr.src) (older than .run-marker)"; $acceptOk = 0
                        }
                    }
                }
            }
            $i = 0
            foreach ($c in $accept) {
                $i++
                Add-Content $accTxt "=== ACCEPT_CMD[$i] >>> $c"
                $arc = Invoke-LocalBashCmd -bashPath $bashPath -cmd $c -cwd $judgeRoot -logFile $accTxt
                if ($arc -ne 0) { $acceptOk = 0 }
                Add-Content $accTxt "--- ACCEPT_RC[$i]=$arc"
            }
            Add-Content $accTxt "ACCEPT_OK=$acceptOk"
        }
        Write-Host "ACCEPT_OK=$acceptOk"
    }

    $state = if ($rc -eq 0 -and $acceptOk -eq 1 -and $acceptGoldenOk -eq 1) { 'done' } elseif ($rc -eq 6) { 'timeout' } else { 'failed' }
    [IO.File]::WriteAllText($stateFile, ('{"state":"' + $state + '","task_id":"' + $ts + '","host":"agent-cli-claude"}'), $utf8NoBom)
    $outputBytes = if (Test-Path $outTxt) { (Get-Item $outTxt).Length } else { 0 }
    $outputBps = if ($runS -gt 0) { [int]($outputBytes / $runS) } else { 0 }
    $meta = "TASK_ID=$ts`nQUEUE_S=0`nRUN_S=$runS`nTASK_RC=$rc`nACCEPT_OK=$acceptOk`nACCEPT_GOLDEN_OK=$acceptGoldenOk`nREVIEW_NEEDED=0"
    [IO.File]::WriteAllText($metaTxt, $meta, $utf8NoBom)

    # ---- collect (契约与远程一致: ledger 先写(沙箱可写区), 再 .agent-run.json + 产物) ----
    $code = $rc
    if ($code -eq 9) { $code = 1 }   # 兼容: 9 仅本地语义保留, 原生 rc 走下面映射
    $finalCode = if ($rc -eq 0 -and $acceptOk -eq 1 -and $acceptGoldenOk -eq 1) { 0 } elseif ($rc -eq 6) { 6 } else { 1 }
    $ledger = Resolve-LedgerPath -Proj $proj
    $line = "$ts,$proj,$execModel,$sens,$finalCode,0,$runS"
    if (-not (Add-LedgerLine -Path $ledger -Line $line -GuardSink $d7t)) { Write-Host "LEDGER_WARN: append failed after 10 retries (F-4)" }

    $collectOk = $true; $runDir = ''
    try {
        $projOutRoot = Join-Path $projRoot 'agent-out'
        if (-not (Test-Path $projOutRoot)) { New-Item -ItemType Directory -Path $projOutRoot -Force | Out-Null }
        $runDir = Join-Path $projOutRoot $ts
        New-Item -ItemType Directory -Path $runDir -Force | Out-Null
        # ADR-0007 前置: 归档卡字节(与主路同一处置; 卡会改 ⇒ 只记 hash 无法复跑)
        if ($cardId.path -and (Test-Path -LiteralPath $cardId.path)) {
            Copy-Item -LiteralPath $cardId.path -Destination (Join-Path $runDir 'card.md') -Force | Out-Null
        }
    } catch { $collectOk = $false; $runDir = "$projRoot\agent-out\<$ts>"; Write-Host "COLLECT_FAIL: $($_.Exception.Message)" }

    $contentSha = if (Test-Path $outTxt) { Get-Sha256Text ([IO.File]::ReadAllText($outTxt)) } else { '' }
    $run = [ordered]@{
        proj = $proj; task_id = "task-$ts"; cli = 'claude'; model = $execModel; sensitivity = $sens
        readonly = $readonly; session_id = ''; exit_code = $finalCode
        status = if ($finalCode -eq 0) { 'completed' } elseif ($finalCode -eq 6) { 'timeout' } else { 'failed' }
        # 缺口 8 **刻意不做 claude 备路**(与缺口 5/6 同例): 该路的会话不落在 opencode 会话库 ⇒
        #   不猜数, 用 source 显式标注"未采集", 使"0"与"没采集"可区分。
        content_digest = "sha256:$contentSha"
        usage = [ordered]@{ source = 'not-collected-claude-path'; total_tokens = 0; tool_uses = 0 }
        queue_s = 0; run_s = $runS; slot = $null
        output_bytes = $outputBytes; output_bps = $outputBps
        timestamp_start = ''; timestamp_end = ''
        prompt_sha256 = "sha256:$promptSha"; attach = $attachEntries
        # ADR-0007 前置(2026-09-18): 卡身份(与主路同一处置)
        card = $cardId
        profile = [ordered]@{ name=$prof.profile; context=$prof.context; max_output=$prof.max_output;
                              thinking=$prof.thinking; template=$prof.template; reasoning_format=$prof.reasoning_format; flavor=$prof.flavor }
        accept = [ordered]@{ cmd = @($accept); passed = ($acceptOk -eq 1) }
        collect = if ($collectOk) { 'ok' } else { 'failed' }
    }
    if ($goldenActive) {
        $run['accept_golden'] = [ordered]@{ cmd = @($g.cmd); passed = ($acceptGoldenOk -eq 1); source = 'golden'; hidden_from_model = $true
                                            sha256 = $goldenSha; base = $goldenBase }   # ADR-0005 D3: 当次权威 checksum 只记于此
    }
    # O-15/AUDIT (2026-09-21): **claude 备路证据面到齐 → recipe v2**(此前该路 run 恒 v1 = 零声明,
    #   audit 不可判 —— 审查总账"该路 run 恒 v1, 需按路各一份基线, 单独立项"; 本次落地)。
    #   复用主路 Merge-EvidenceSubjects(基线在前、卡声明在前者去重), 但**按本路归档件集**给基线
    #   (Get-ClaudeFrameworkSubjects): 有 stderr.txt、无 judgment-record/accept-cmds/progress-trace/
    #   session-meta/attach-manifest/workspace-diff ⇒ 不能复用 opencode 基线(否则每个 claude run
    #   都假报缺件)。遥测 usage 维持明标 `not-collected-claude-path`(claude 无 opencode 会话库, 不猜数)。
    $evmC = $fm['evidence-manifest']
    $mergedSubjects = @(Merge-EvidenceSubjects @($evmC['subjects']) $accept $goldenActive { param($ac,$ga) Get-ClaudeFrameworkSubjects $ac $ga })
    if ($mergedSubjects.Count -gt 0) {
        $mergedVer = "$($evmC['version'])".Trim()
        if (-not $mergedVer) { $mergedVer = '1' }
        $run['evidence_manifest'] = [ordered]@{ version = $mergedVer; subjects = $mergedSubjects }
    }
    if ($collectOk) {
        try {
            # ── ★★ B3（2026-10-01）：`PRH` 两侧事实随 run 记录落档（与主路**同一实现**）──────────
            # ★ 本路的**执行站字母** = `$st`（`$useStation=$false` 时为空 ⇒ 本地 spawn ⇒ 与裁决同机，
            #   正是 `PRH` 要看见的形态；`O-124` 实测批 `20260930145220`）。
            $d7h = Resolve-D7Hosts -Station $st
            $run['exec_host'] = $d7h.exec_host; $run['arbiter_host'] = $d7h.arbiter_host
            # ── ★★ B 段（2026-10-01）：**P3 回收**（claude 备路同一处置）──────────────────────
            # ★ 与主路**共用同一实现**（`New-RunReport` + 共享汇报壳）⇒ 不复制第二份判据/映射。
            # ★ 顺序承重（同主路）：P3 报数**在写盘之前**，否则 `RUNREPORT.*` 赶不上这次写盘。
            # ★★ 2026-10-23（与 state/glob 同族）：`-Attempt` **必须传** —— 本路的真值 = `$contAttempt + 1`
            #   （`$contAttempt` 计**续跑次数**，首跑 = 0 ⇒ 尝试数 = 1，与契约 §1.6 的映射同义）。
            #   此前漏传 ⇒ `attempt=$null` ⇒ 每次备路 run 都报 `D7_RUNREPORT_GAPS open=[attempt]`
            #   ⇒ RUNREPORT 的 open 桶**按构造永不清空**（D7 #7/#8 的转硬拒门槛）。
            $d7rr = New-RunReport -Run $run -RunDir $runDir -Attempt ($contAttempt + 1)
            Write-D7Report -Kind 'RunReport' -Obj $d7rr['report'] -Gaps $d7rr['gaps'] -Tag 'RUNREPORT' -Card $card `
                           -GuardSink $d7t | Out-Null
            # ★ task 侧报数落点（与主路**同一处置**；备路还带着 P0 传来的 `CONTRACT.*`）
            if ($d7t.Count -gt 0) { $run['d7_guard'] = $d7t }
            # ── ★★ X1 甲（2026-10-20）：本路选站的 run 级留痕（与主路**同一处置**）──────────
            # ★ 同主路：**先注入、后写盘**（下一行 `Set-Content`）；⚠ 同样**不可事后写**
            #   （`.agent-run.json` 的字节被 `review.json.l1.record_sha256` 钉住 ⇒ 当场自伤）。
            if ($egressPick) { $run['egress_pick'] = $egressPick }
            # ★★ 2026-10-13 晚（P0 尾款「另起一件」）：`RUNREPORT` 已转硬拒 —— 信封判据拒 ⇒ **拒收**
            #   （`return 3` = 该 run 记录**不落盘**；落点在下一行写盘**之前** ⇒ 与 VD 同形）。
            #   条件 = 唯一开关点 `Resolve-D7HardReject` ∧ sink 实读（必须在 `Write-D7Report` 之后）。
            if ((Resolve-D7HardReject -Tag 'RUNREPORT') -and ([int]$d7t['RUNREPORT.envelope'] -eq 1)) {
                Write-Host "D7_RUNREPORT_REJECT_HARD: RunReport 信封判据拒 ⇒ **拒收**（裁 A-甲 · P0 尾款 2026-10-13）[exit 3]"
                return 3
            }
            $run | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $runDir '.agent-run.json') -Encoding utf8
            Write-D7GuardSink -Dir $runDir -Sink $d7t   # ★ ADR-0017 P-2：拦截读数落盘（零行为变化）
            # ⚠ 归零纪律(见 Invoke-Task 内注): 本函数返回 `$finalCode`, 故以下副作用一律 `| Out-Null`。
            if (Test-Path $outTxt) { Copy-Item $outTxt (Join-Path $runDir 'agent-output.txt') -Force | Out-Null }
            if (Test-Path $accTxt) { Copy-Item $accTxt (Join-Path $runDir 'accept-output.txt') -Force | Out-Null }
            if ($goldenActive -and (Test-Path $accGoldTxt)) { Copy-Item $accGoldTxt (Join-Path $runDir 'accept-golden-output.txt') -Force | Out-Null }
            # ADR-0005 D1 (2026-09-16) 证据回收闭环(本地备路): prompt 全文 + stderr 归 runDir ——
            #   本路的 prompt/stderr 是主控本地 scratch 里的件, 此前同样不归档(出 bug 时无从复核)。
            if (Test-Path $promptIn) { Copy-Item $promptIn (Join-Path $runDir 'prompt.txt') -Force | Out-Null }
            # O-56 (2026-09-25): `stderr` 在备路基线里是**无条件声明**（Get-ClaudeFrameworkSubjects）⇒
            #   归档侧**必须**保证产出: 站上 runner 走 catch / scp 失败时 `$errTxt` 可能**根本不存在**
            #   （实测 run `202609251257301180` 因此假报一条 `missing-artifact`）。
            #   为什么不改成"条件声明": **失败路径的 stderr 恰是最该留的证据** —— 缺件本身是信号，
            #   把声明改成条件等于把"这次失败没留下 stderr"这件事一起藏掉。
            if (-not (Test-Path $errTxt)) { [IO.File]::WriteAllText($errTxt, '', (New-Object System.Text.UTF8Encoding $false)) }
            if (Test-Path $errTxt) { Copy-Item $errTxt (Join-Path $runDir 'stderr.txt') -Force | Out-Null }
            # ★★ O-29 同族② (2026-10-23): 备路**此前完全不接** `state` 拉回 ⇒ 卡声明 `state: out/*.txt`
            #   的产物**静默丢件**（run `dogfood/202610081856215133`: exit 0 + accept 通过，runDir 仍缺件）。
            #   与主路**共用唯一实现点** `Invoke-EvmStatePull`（不复制枚举/唯一性/拷贝逻辑）。
            #   本路工作根 = 站上工作区（站上变体）或主控 projRoot（本地 spawn = 本卡实测那一路）。
            # O-165/O-166 (2026-10-23): 判据根 = 执行点（唯一实现点 `$judgeRoot`）。
            Invoke-EvmStatePull -Subjects $fm['evidence-manifest']['subjects'] -RunDir $runDir `
                                -WorkRoot $judgeRoot -HostName $stHost -RemoteUser $stUser | Out-Null
        } catch { $collectOk = $false; Write-Host "COLLECT_FAIL: $($_.Exception.Message)" }
    }
    # ADR-0005 D4a/D4c (2026-09-16): **归档成功才清理** scratch(本路原为 Copy-Item, scratch 此前永不
    #   清理); 失败则保留并打印可寻路径 —— 不得"既没归档又被删"。
    if ($collectOk) { try { Remove-Item $scratch -Recurse -Force -ErrorAction SilentlyContinue | Out-Null } catch {} }
    else { Write-Host "EVIDENCE_LEFT_IN_SCRATCH=$scratch" }

    Write-Host "TASK_DONE dir=$runDir exit=$finalCode cli=claude prompt_sha256=sha256:$promptSha"
    Write-Host "ledger+=$line"
    return $finalCode
}

function Resolve-ClaudeSpawn {
    # O-15/AUDIT (2026-09-21): 把 `claude` 解析为"可直接 Start-Process 的原生可执行", 绕开 Windows npm shim。
    # 现象: Get-Command claude 命中 ExternalScript=`...\npm\claude.ps1`; 因 Invoke-ClaudeFly 用了
    #   `-RedirectStandardInput` ⇒ PS 强制 `UseShellExecute=$false` ⇒ Start-Process 走 CreateProcess 直接
    #   把该 .cmd/.ps1 shim 当 Win32 程序加载 ⇒ 报 "%1 不是有效的 Win32 应用程序"(2026-09-21 实测,
    #   rc=7, 备路即便登录也在 exec 级失败)。
    # 处置: 定位 npm 同时生成的**原生二进制** `node_modules\@anthropic-ai\claude-code\bin\claude.exe`
    #   (本环境实测存在; --version headless 正常)。直调该 exe ⇒ 与 shim 等效但可被 CreateProcess 加载,
    #   stdin/stdout/stderr 重定向无碍。纯 JS 部署(无 .exe)则保留原样走 PATH(可能复现旧失败, 少见)。
    $cmd = Get-Command claude -ErrorAction SilentlyContinue
    if (-not $cmd) { return 'claude' }
    $src = "$($cmd.Source)"
    try { $src = (Get-Item -LiteralPath $src -ErrorAction Stop).FullName } catch { }
    $ext = [IO.Path]::GetExtension($src).ToLower()
    if ($ext -eq '.exe') { return $src }                       # 真 exe(PATH 层级已是原生)
    if ($ext -eq '') { return 'claude' }                       # bash shebang / Unix 直 exec
    # Windows npm shim(.ps1/.cmd): 与 shim 同 npmRoot 下的原生 bin
    $base = Split-Path $src -Parent
    $native = Join-Path $base 'node_modules\@anthropic-ai\claude-code\bin\claude.exe'
    if (Test-Path $native) { return $native }
    return $src                                                # 兜底(可能复现旧 exec 失败)
}

function Resolve-LocalBash {
    # O-15/AUDIT (2026-09-21): 本地 **Git Bash** —— 供 claude 本地备路执行卡的判据命令。
    #   语义决定(定案): 卡里的 `accept` / `accept-golden` **一律是 bash 语义** —— 主路在**远端 bash**
    #   跑, 备路在**本地 Git Bash** 跑; 两条路只差**执行机器与 cwd**(远端 Linux 工作区 vs 本地 projRoot),
    #   **不差 shell**。为什么必须统一: 备路原先用 PowerShell `Invoke-Expression` 跑 ⇒ 实测
    #   `ACCEPT_CMD[1] >>> true` 得 `ACCEPT_RC=1`(`true` 不是 PS 命令) ⇒ **即使 claude 成功,
    #   accept 也必判失败** ⇒ 备路等于白修(与"exec 级失败"同族的**判据级失败**)。
    #   ⚠ 刻意**不走 PATH 的 `bash`** —— 本机实测 PATH 命中 `C:\Windows\system32\bash.exe`(**WSL**)。
    #   WSL 在**另一个文件系统 + 另一套 cwd 映射**里执行, 与 Git Bash **不是同一环境**: 拿它跑卡里的
    #   accept 会在错误的目录语义下判 —— "看起来跑了", 判的却不是这里的东西(同"恒真/恒假判据"族)。
    #   Git Bash 本就是**项目硬前提**(S1: `$Script:GNU_TAR` 直接指向 Git 的 tar; 远端脚本全 `.sh`)。
    foreach ($c in @('C:\Program Files\Git\bin\bash.exe',
                     'C:\Program Files\Git\usr\bin\bash.exe',
                     'C:\Program Files (x86)\Git\bin\bash.exe')) {
        if (Test-Path $c) { return $c }
    }
    return ''      # 缺失 ⇒ 调用方必须**显式拒绝**(绝不静默换 WSL/PowerShell)
}

function Invoke-LocalBashCmd {
    # 在本地 Git Bash 里跑**一条**判据命令, cwd = $cwd; 返回其 exit code(= 判据 rc)。
    #   输出(含 stderr)逐行追加到 $logFile ⇒ 与主路 `accept-output.txt` 的契约对齐
    #   (主路是 `>> out/.accept-output.txt 2>&1`; 备路此前**只记 rc 不记输出**, 出 bug 无从复核)。
    param([string]$bashPath, [string]$cmd, [string]$cwd, [string]$logFile)
    $rc = 0
    Push-Location $cwd
    try {
        & $bashPath -c $cmd 2>&1 | Add-Content -Path $logFile -ErrorAction SilentlyContinue
        if ($LASTEXITCODE -ne 0) { $rc = $LASTEXITCODE }
    }
    catch { $rc = 1 }
    finally { Pop-Location }
    return $rc
}

function New-StationAcceptScript {
    # O-165 (2026-10-23): 站上 accept 的**执行体**（纯函数：只产脚本文本，不碰网络）。
    #   ⚠ 单引号 here-string + 占位替换 ⇒ 不让 PS 展开 bash 的 `$`（防双重转义）；唯一调用方 =
    #      Invoke-Task-Claude 的站上 accept 分支。
    [CmdletBinding()]
    param([string]$JudgeRoot, [string]$RunStamp, [string]$AcceptB64, [string]$ProductB64)
    if (-not $ProductB64) { $ProductB64 = '' }
    $tpl = @'
set -u
mkdir -p "__JUDGE_ROOT__/out"
OUT="__JUDGE_ROOT__/out/.accept-output.__RUN__.txt"
: > "$OUT"
cd "__JUDGE_ROOT__" || { echo "JUDGE_ROOT_MISS" >> "$OUT"; echo "ACCEPT_OK=0" >> "$OUT"; exit 90; }
echo "PWD=$(pwd)" >> "$OUT"
echo "=== ACCEPT_BEGIN ===" >> "$OUT"
echo "__ACCEPT_B64__" | base64 -d > "out/.accept-cmds.__RUN__.txt"
ACCEPT_OK=1
if [ -n "__PRODUCTS_B64__" ]; then
  echo "__PRODUCTS_B64__" | base64 -d > "out/.declared-products.__RUN__.txt"
  while IFS=$'\t' read -r g src pp || [ -n "$g" ]; do
    [ -z "$g" ] && continue
    if [ "$g" = "1" ]; then
      n=$(find out -maxdepth 1 -type f -name "$(basename "$src")" ! -name '.*' -newer .run-marker 2>/dev/null | wc -l)
      [ "$n" -eq 1 ] || { echo "STALE_PRODUCT: $src (window count=$n, require 1)" >> "$OUT"; ACCEPT_OK=0; }
    else
      if [ ! -f "$src" ]; then
        echo "STALE_PRODUCT: $src (missing)" >> "$OUT"
        ACCEPT_OK=0
      elif [ "$src" -ot ".run-marker" ]; then
        echo "STALE_PRODUCT: $src (older than .run-marker)" >> "$OUT"
        ACCEPT_OK=0
      fi
    fi
  done < "out/.declared-products.__RUN__.txt"
fi
i=0
while IFS= read -r c || [ -n "$c" ]; do
  [ -z "$c" ] && continue
  i=$((i+1))
  echo "=== ACCEPT_CMD[$i] >>> $c" >> "$OUT"
  ( eval "$c" ) >> "$OUT" 2>&1
  arc=$?
  echo "--- ACCEPT_RC[$i]=$arc" >> "$OUT"
  [ "$arc" -ne 0 ] && ACCEPT_OK=0
done < "out/.accept-cmds.__RUN__.txt"
echo "ACCEPT_OK=$ACCEPT_OK" >> "$OUT"
[ "$ACCEPT_OK" -eq 1 ]
'@
    return $tpl.Replace('__JUDGE_ROOT__', $JudgeRoot).Replace('__RUN__', $RunStamp).
                Replace('__ACCEPT_B64__', $AcceptB64).Replace('__PRODUCTS_B64__', $ProductB64)
}

function New-StationGoldenScript {
    # O-166 (2026-10-23): 站上 golden 的**执行体**（纯函数：只产脚本文本，不碰网络）。
    #   sha256sum -c 复用主路防篡改语义；命令走 base64（避免引号/`$` 注入）。
    [CmdletBinding()]
    param([string]$JudgeRoot, [string]$RunStamp, [string]$GoldenSha, [string]$GoldenBase, [string]$GoldenCmdB64)
    $tpl = @'
set -u
mkdir -p "__JUDGE_ROOT__/out"
OUT="__JUDGE_ROOT__/out/.accept-golden-output.__RUN__.txt"
: > "$OUT"
cd "__JUDGE_ROOT__" || { echo "JUDGE_ROOT_MISS" >> "$OUT"; echo "ACCEPT_GOLDEN_OK=0" >> "$OUT"; exit 90; }
echo "PWD=$(pwd)" >> "$OUT"
[ -f ".golden/__GOLDEN_BASE__" ] || { echo "GOLDEN_MISS" >> "$OUT"; echo "ACCEPT_GOLDEN_OK=0" >> "$OUT"; exit 93; }
echo "__GOLDEN_SHA__  .golden/__GOLDEN_BASE__" | sha256sum -c >/dev/null 2>&1
if [ $? -ne 0 ]; then
  echo "GOLDEN_TAMPERED" >> "$OUT"
  echo "ACCEPT_GOLDEN_OK=0" >> "$OUT"
  exit 91
fi
echo "__GOLDEN_CMD_B64__" | base64 -d > "out/.golden-cmd.__RUN__.txt"
echo "=== GOLDEN_CMD >>> $(cat out/.golden-cmd.__RUN__.txt)" >> "$OUT"
( eval "$(cat out/.golden-cmd.__RUN__.txt)" ) >> "$OUT" 2>&1
GOLDEN_RC=$?
echo "--- GOLDEN_RC=$GOLDEN_RC" >> "$OUT"
if [ "$GOLDEN_RC" -ne 0 ]; then
  echo "GOLDEN_FAIL rc=$GOLDEN_RC" >> "$OUT"
  echo "ACCEPT_GOLDEN_OK=0" >> "$OUT"
  exit 92
fi
echo "ACCEPT_GOLDEN_OK=1" >> "$OUT"
'@
    return $tpl.Replace('__JUDGE_ROOT__', $JudgeRoot).Replace('__RUN__', $RunStamp).
                Replace('__GOLDEN_SHA__', $GoldenSha).Replace('__GOLDEN_BASE__', $GoldenBase).
                Replace('__GOLDEN_CMD_B64__', $GoldenCmdB64)
}

function Invoke-ClaudeFly {
    # 直起 claude headless: stdin 从文件喂, stdout/stderr 落盘; 预算超时则 kill 并返回 124。
    # ⚠ **2026-09-21 实弹实测修正**: 原写法 `Start-Process -NoNewWindow -PassThru -RedirectStandard*`
    #   在本 PS5.1 上 **`$p.ExitCode` 恒为 `$null`**(实测: 加 `-Wait` 才非空, 仅调无参 `WaitForExit()`
    #   或 `Refresh()` 都补不回来) ⇒ `$rc` 变 **空串** ⇒ 两处后果: ①`'' -ne 0` 为真 ⇒ resume 循环空转;
    #   ②`$null -eq 0` 为假 ⇒ **成功的 claude run 也会被判 `failed`**(最终码恒 1) —— 备路等于白修。
    #   改用 .NET `Process`+`ProcessStartInfo`: `WaitForExit(ms)` 语义不变(**保留预算内 kill**),
    #   且 `ExitCode` 真实可读(**实测 `--version` 得 0**)。
    param([string]$argStr, [string]$stdin, [string]$stdout, [string]$stderr, [string]$scratch, [int]$budgetS, [string]$cwd = '')
    if (-not (Test-Path $stdin)) { [IO.File]::WriteAllText($stdin, '', (New-Object System.Text.UTF8Encoding $false)) }
    $fsIn = $null; $fsOut = $null; $fsErr = $null
    try {
        $spawn = Resolve-ClaudeSpawn
        Write-Host "CLAUDE_SPAWN=$spawn"
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $spawn
        $psi.Arguments = $argStr
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        # ⚠ **2026-09-21 实弹发现（P3 首跑 run `202609220005298044`）：必须显式设 cwd。**
        #   不设时子进程**继承控制台的 cwd**（我们的常态是 `d:\RPC`，而非 projRoot）—— 而
        #   ① 卡的 prompt 用**相对路径**引用附件（`.attach/<name>`，见 L2309-2310 的提示行），
        #   ② 附件却被复制到 **`<projRoot>\.attach`**（L2290）⇒ agent 解析成 `<控制台>\.attach\`
        #   （不存在）⇒ **附件在这条路上不可达**。实测证据：claude 自己的会话转录
        #   `~/.claude/projects/D--RPC/<session>.jsonl` 里 `cwd="D:\\RPC"` 且 `tool_use blocks=0`
        #   ⇒ agent 从未打开附件，回 `LINE2=NONE`（**不是**"看到了被抹的形式"）。
        #   ⚠ 同函数里 accept 早已**显式** `-cwd $projRoot`（L2392/2408）⇒ 本改动同时消除
        #   「**agent 的 cwd ≠ accept 的 cwd**」这个此前未被核过的**已存在不一致**。
        #   也顺带让代码注释「claude cwd=projRoot」（L2280）从**假设**变成**事实**。
        #   ⚠ 站上变体（`Invoke-ClaudeFly-Station`）是另一套机制（站上脚本 cd 到**执行点工作区**,
        #      见其 `-WorkDir`）。2026-09-22 W3 步 2 之前它是 `cd "$HOME"` **且附件根本没同步到站上**
        #      ⇒ 二者已一并闭环（`Invoke-Task-Claude` 现为站上建工作区 + scp 附件上去 + fail-closed）。
        #      仍留的**项目文件**层面差异（站上工作区只含附件、不含项目文件）见 §W3 步 2 的"已知边界"。
        if ($cwd) { $psi.WorkingDirectory = $cwd }
        $proc = [System.Diagnostics.Process]::Start($psi)
        # 三路**并发**搬运, 防任一管道写满互锁: stdin 从文件灌入, stdout/stderr 落文件。
        #   必须先起 stdout/stderr 的搬运再去等 stdin —— 否则"子进程猛写 stdout 而我们卡在喂 stdin"会死锁。
        $fsIn  = [IO.File]::OpenRead($stdin)
        $fsOut = [IO.File]::Create($stdout)
        $fsErr = [IO.File]::Create($stderr)
        $tIn  = $fsIn.CopyToAsync($proc.StandardInput.BaseStream)
        $tOut = $proc.StandardOutput.BaseStream.CopyToAsync($fsOut)
        $tErr = $proc.StandardError.BaseStream.CopyToAsync($fsErr)
        $tIn.Wait()                              # 喂完即关 stdin(等价 `< file` 的 EOF 语义)
        try { $proc.StandardInput.Close() } catch { }
        $done = $proc.WaitForExit($budgetS * 1000)
        if (-not $done) { try { $proc.Kill() } catch { }; try { $proc.WaitForExit() } catch { } }
        # 收尾: 等三路搬运收敛(进程已退出 ⇒ 管道关闭 ⇒ 任务立即完成), 再取 rc
        foreach ($t in @($tIn, $tOut, $tErr)) { try { [void]$t.Wait(5000) } catch { } }
        if (-not $done) { return @{ code = 124; msg = "timeout after ${budgetS}s (killed)" } }
        return @{ code = $proc.ExitCode; msg = '' }
    }
    catch { return @{ code = 7; msg = $_.Exception.Message } }
    finally {
        foreach ($fs in @($fsIn, $fsOut, $fsErr)) { if ($fs) { try { $fs.Dispose() } catch { } } }
    }
}

function Resolve-ClaudeStationCandidates {
    # P3 (2026-09-21): 为 `local-only` 的 claude 通道**排候选站**。纯函数 ⇒ 夹具可离线单测。
    # 顺序语义(两条规则, **次序不可交换**):
    #   ① `$Avoid`(通常 = 主路刚 rc=6 的那一站, 引擎可能已 wedge) ⇒ **移到最末**而不是丢掉 ——
    #      若只有它可用, 试一次仍不比"直接失败"差, 且**绝不越界**(仍是站上本地引擎 ⇒ 不出网)。
    #   ② `$Preferred`(卡的 model 指向的站) ⇒ 提前, **但不得覆盖 ①** —— ⚠ 2026-09-21 复查发现的
    #      交互缺陷: 兜底场景下卡的 model 常正指向**刚死锁的那一站** ⇒ 若 pref 无条件提前,
    #      "避免死锁站"就被架空(回到原缺陷)。故 pref == avoid 时它**只能垫底**。
    # 返回空数组 = 无候选 ⇒ 调用方必须 **fail-closed**(绝不退回主控本地 spawn = 那会出网)。
    param([string]$Avoid, [string[]]$Stations, [string]$Preferred = '')
    $all = @($Stations | Where-Object { $_ })
    if ($all.Count -eq 0) { return @() }
    $order = $all
    if ($Avoid -and ($all -contains $Avoid)) {
        $order = @($all | Where-Object { $_ -ne $Avoid }) + @($Avoid)
    }
    if ($Preferred -and ($order -contains $Preferred)) {
        $rest = @($order | Where-Object { $_ -ne $Preferred })
        if ($Avoid -and $Preferred -eq $Avoid) {
            $order = @($rest + @($Preferred))     # 偏好站 = 被 avoid 的那一站 ⇒ 垫底(规则①胜)
        } else {
            $order = @(@($Preferred) + $rest)
        }
    }
    return $order
}

function Get-EgressStationCandidates {
    # O-147 乙+丙 (2026-10-20 · 用户裁「解除暂缓 + 落乙+丙（合并一步）」): 出网档的**候选站排序**。
    #   纯函数（只吃 站池 + 按站计数 + 上次用站）⇒ 夹具可离线单测（`o147-egress①`–`⑦`）。
    #   ★ 依据 = **本地按站计数**（丙）：**用得少的站排前面** ⇒ 默认出网档不再"只吃 B"。
    #   ★ fail-closed（`O-147` 四条代价/风险 ①）：**计数读不到**（缺键 / 非法 / 负值） ⇒ **退回按站轮转**
    #     （从 $LastUsed 之后那站起）—— ★ **绝不**退回"只吃 B"（那正是本项要治的形态）。
    #   ★ 空 $Stations ⇒ @()（无候选 ⇒ **调用方必须 fail-closed**：不得退回主控本地 spawn = 那会出网）。
    #   ⚠ 稳定序自理（**不用** `Sort-Object` —— PS5 的排序**不稳定**，并列时会打乱站池序）。
    #   返回 = 有序站字母数组（首个 = 本次建议站）。
    param(
        [string[]]$Stations,
        [hashtable]$Counts = $null,
        [string]$LastUsed = ''
    )
    $all = @($Stations | Where-Object { $_ })
    if ($all.Count -eq 0) { return @() }

    # 计数可用性：**每站都要有非负整数**（缺一个 ⇒ 判不了 ⇒ fail-closed 退回轮转）
    $usable = [bool]$Counts
    if ($usable) {
        foreach ($s in $all) {
            if (-not $Counts.ContainsKey($s)) { $usable = $false; break }
            $n = 0
            if (-not [int]::TryParse([string]$Counts[$s], [ref]$n)) { $usable = $false; break }
            if ($n -lt 0) { $usable = $false; break }
        }
    }

    if ($usable) {
        # 插入排序（**只**在"严格大于"时后移 ⇒ **稳定**）；并列保持站池原序
        $ord = @($all)
        for ($i = 1; $i -lt $ord.Count; $i++) {
            $cur = $ord[$i]; $cv = [int]$Counts[$cur]; $j = $i - 1
            while ($j -ge 0 -and ([int]$Counts[$ord[$j]] -gt $cv)) { $ord[$j + 1] = $ord[$j]; $j-- }
            $ord[$j + 1] = $cur
        }
        return $ord
    }

    # fail-closed：按站轮转（$LastUsed 之后那站起；$LastUsed 为空/不在池里 ⇒ 按站池原序）
    if ($LastUsed -and ($all -contains $LastUsed)) {
        $i = [array]::IndexOf($all, $LastUsed)
        $rot = @()
        for ($k = 1; $k -le $all.Count; $k++) { $rot += $all[($i + $k) % $all.Count] }
        return $rot
    }
    return $all
}


function New-EgressPick {
    # X1 甲（2026-10-20 · 用户裁「按建议方案执行 R4 和 X1 的裁定与落地」）：
    #   把"**这次派发把哪站选上了、凭什么**"做成**可落 run 记录的段**。
    #   为什么要有它：`EGRESS_PICK` 此前只落**控制台行** + 状态件 `ops/.egress_station.json`
    #     ⇒ **run 级无法复核**"这次派给哪站"；落进 `.agent-run.json` 后该结论**自动被证据链钉住**
    #     （`.agent-run.json` 在件集内 ⇒ 被 `review.json.l1.record_sha256` 的**字节**摘要覆盖）。
    #   ★ 与 `d7_guard` / `d7_verdict` **同址同法**（在**同一次写盘**内注入 ⇒ **绝不**事后写）。
    #   ★ 形状（X1′=甲 · **全量**）：`alias` / `basis` / `candidates` / `chosen` / `route_station`。
    #   ★ **纯函数**（只吃入参、不碰站 / 文件 / 状态件）⇒ 夹具可**离线单测**（`o147-egress⑬–⑯`）。
    param(
        [string]$Alias = '',
        [string]$RouteStation = '',
        [string]$Chosen = '',
        [string[]]$Candidates = @(),
        [string]$Basis = ''
    )
    # ⚠ 键序**刻意写死**（`[ordered]`）：消费者按形状读 ⇒ 键序稳定 = 少一类"看起来一样其实不一样"。
    return [ordered]@{
        alias         = [string]$Alias
        basis         = [string]$Basis
        candidates    = @($Candidates | Where-Object { $_ })
        chosen        = [string]$Chosen
        route_station = [string]$RouteStation
    }
}


function New-EgressDegrade {
    # ★★ R7（2026-10-20 · 用户裁「(a)=(a-1) 端到端连通探针 · (b)=(b-1) 保持人工」）：
    #   把"**这次派发为什么降级到 B**"做成**可落 run 记录的段**（与 `New-EgressPick` **同址同法**）。
    #   为什么要有它：F6-② **逐字**要求「降级**不许静默**」；★ 而只有**可机判的落痕**才算"不静默"
    #     （形状照 `O-140` 裁【甲·可机判版】：纯函数 + fail-closed + 落 run 记录）。
    #   ★ 形状（**六键 · 键序写死**，同 `New-EgressPick` 的理由：消费者按形状读）：
    #     `alias` / `base_basis`（**降级前**的选站依据）/ `from`（原候选站）/ `probe`（**原始读数**）/
    #     `reason`（`probe-failed` 或 `probe-failed-already-B`）/ `to`（**恒 B** —— 边界 (iv)）。
    #   ★★ **`probe` 只记原始读数、不加工成结论**：探针**不区分**"DNS 坏应答 / 连不上 / 超时"
    #     ⇒ 留痕里**绝不**写成"DNS 发作"（那没判出来 —— 本仓头号形态：把"没判"说成"判了"）。
    #   ★ **纯函数**（只吃入参、不碰站 / 文件 / 状态件）⇒ 夹具可**离线单测**（`R7-degrade①–③`）。
    #   ⚠ 边界 (iv) 的"降级目标**固定 B**"落在**调用方**（`Invoke-Task` 传**字面量** `'B'`）——
    #     本函数**不**替调用方兜（一兜就成了"另找候选"的入口；`R7-degrade⑥` 钉在调用方那侧）。
    param(
        [string]$Alias = '',
        [string]$From = '',
        [string]$To = '',
        [string]$BaseBasis = '',
        [string]$Reason = '',
        [string]$Probe = ''
    )
    return [ordered]@{
        alias      = [string]$Alias
        base_basis = [string]$BaseBasis
        from       = [string]$From
        probe      = [string]$Probe
        reason     = [string]$Reason
        to         = [string]$To
    }
}


function Get-EgressStationStateFile {
    # O-147 丙 (2026-10-20): **本地按站出网计数**的唯一状态件（gitignored，同 `.egress_daily.json` 家族）。
    Join-Path $Script:REPO_ROOT 'ops/.egress_station.json'
}

function Read-EgressStationState {
    # O-147 丙: 读 `{date, by_station, last_used}`。
    #   ★ **fail-closed**：缺件 / 坏 JSON / **跨 UTC 日** / 结构不符 / 空 ⇒ 返回 `$null`
    #     ⇒ 调用方**退回按站轮转**（**绝不**退回"只吃 B"）。
    #   ⚠ 服务端 `free_model_daily_requests` **有分钟级延迟**（ADR-0003 点 2 + Stage 1.5 实测 T≈1–5 分钟）
    #     ⇒ **只用于巡检/对账**，**不得**当"派发前实时闸门" ⇒ 本件的**本地计数才是实时依据**。
    param([string]$Path = '')
    if (-not $Path) { $Path = Get-EgressStationStateFile }
    try {
        if (-not (Test-Path $Path)) { return $null }
        $o = Get-Content -Raw -Path $Path | ConvertFrom-Json
        if ($null -eq $o) { return $null }
        $today = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
        if ([string]$o.date -ne $today) { return $null }
        if (-not $o.by_station) { return $null }
        $h = @{}
        foreach ($p in @($o.by_station.PSObject.Properties)) { $h[$p.Name] = $p.Value }
        if ($h.Count -eq 0) { return $null }
        return @{ counts = $h; last_used = [string]$o.last_used }
    } catch { return $null }
}

function Write-EgressStationPick {
    # O-147 丙: 记一次出网派发 ⇒ 该站计数 ++1 且记 `last_used`（**同一次写**，不留半态）。
    #   ★ 站池里**其它站缺键则补 0**（否则"缺键 ⇒ 判不了 ⇒ 退轮转"，本件就永远用不上）。
    #   ★ 跨 UTC 日自动归零（同 `.egress_daily.json` 口径）。
    param([string]$Station, [string]$Path = '')
    if (-not $Path) { $Path = Get-EgressStationStateFile }
    $today = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
    $st = Read-EgressStationState -Path $Path
    $h = if ($st) { $st.counts } else { @{} }
    foreach ($s in @($Script:STATION_POOL)) { if (-not $h.ContainsKey($s)) { $h[$s] = 0 } }
    $n = 0
    if ($h.ContainsKey($Station)) { [void][int]::TryParse([string]$h[$Station], [ref]$n) }
    $h[$Station] = $n + 1
    $obj = [ordered]@{ date = $today; by_station = $h; last_used = $Station }
    try {
        $dir = Split-Path -Parent $Path
        if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        ($obj | ConvertTo-Json -Compress) | Set-Content -Path $Path -Encoding UTF8
        return $true
    } catch { return $false }
}

function Get-ActualStation {
    # O-124 (2026-09-30, 候选② 已落): 批报告必须报【实际执行站】，而不是"请求的站"。
    #   为什么需要: `local-only` 档下 claude **自己按"引擎就绪顺序"选站**（实测三次全落 A 站，
    #     而批报告打的是 A/B/C）⇒ 报告与实况不符（同族 O-116，但错在"**站**"这一维）。
    #   真值来源 = 站级日志里**派发段自己写**的那两行（两条 claude 路径各一行）:
    #     · `P3_STATION_SELECT: station=<A|B|C> host=... (local engine ready)`       ← local 档
    #     · `CLAUDE_EGRESS_STATION_SELECT: station=<A|B|C> host=... (backend=...)`   ← 出网档
    #   取**最后一条**（resume 可能重选）。返回 '' = 这两行都不在日志里 = **不可判**
    #     ⇒ ★ 调用方必须**如实回落**到"请求的站"（**不许假装知道**）。
    #   ⚠ 纯函数（只吃字符串数组）⇒ 夹具可离线单测（见 `o124`）。
    param([string[]]$Lines)
    $last = ''
    foreach ($l in @($Lines)) {
        if ("$l" -match '(P3_STATION_SELECT|CLAUDE_EGRESS_STATION_SELECT): station=([ABC])(\s|$)') {
            $last = $Matches[2]
        }
    }
    return $last
}

function Test-StationEngineReady {
    # P3: 探"某站本地引擎是否在服务"（这是选站的**唯一硬判据** —— 引擎不在 ⇒ 该站不可用）。
    # 复用既有站上件 `_station_ready.sh`（它已能区分 ERR_NO_ENGINE(10) / ERR_CHAT(12) / CHAT_OK）。
    # 归零纪律: 本函数只有 bool 进管道 ⇒ 内部一切输出必须 Write-Host 或 Out-Null。
    param([string]$hostName, [string]$remoteUser, [string]$alias = 'main')
    try {
        $scpArgs = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', "$Script:REPO_ROOT/ops/station-bin/_station_ready.sh", "${remoteUser}@${hostName}:/tmp/_station_ready.sh")
        Start-Process -FilePath 'scp' -ArgumentList $scpArgs -NoNewWindow -Wait -ErrorAction Stop | Out-Null
        # ★ O-75② 收口（2026-09-26）: ssh 改走 `Invoke-CappedSsh`（**整体墙钟**）。
        #   ⚠ 原写法 `& ssh …` **没有时限** ⇒ 解析/建连层停滞会让**整次派发无限挂起**
        #     （O-75 一手实测: `ConnectTimeout` **不覆盖**名字解析；6 并发时 A/B 两条 probe 挂 ~10 分钟）。
        #   ⚠ 该 helper 的参数是**原始字符串**（`ProcessStartInfo.Arguments`）⇒ 本行**刻意让远端命令不含任何引号**
        #     （`bash /tmp/_station_ready.sh main` 全是不含空格的词）⇒ 从根上避开纪律 12 的引号地狱。
        $res = Invoke-CappedSsh -Arguments ("-o ConnectTimeout=8 ${remoteUser}@${hostName} bash /tmp/_station_ready.sh $alias")
        foreach ($x in (("$($res.out)" + "`n" + "$($res.err)") -split "`n")) {
            if ($x) { Write-Host "  [station-ready $hostName] $x" }
        }
        return [bool]$res.ok
        #  ⚠ **未覆盖的残面（如实登记，别当本函数已全覆盖）**: 上面那条 `scp`（`Start-Process -Wait`）**仍无墙钟**。
        #    O-75 的实测卡点是 **ssh 探针**，scp 不在其射程；但它同族（本地解析/建连停滞即无限挂）
        #    ⇒ 真要收口需一个有墙钟的 scp 执行器（与 `Invoke-CappedSsh` 同形）；本批**不做**，登记在此。
    } catch {
        Write-Host "  [station-ready $hostName] EXC: $($_.Exception.Message)"
        return $false
    }
}

function Test-StationClaudeEgressReady {
    # 2026-09-25 (D7): "站上 claude + OpenRouter" 模式的就绪判据。
    # ⚠ **刻意不是** `Test-StationEngineReady` —— 该模式物理上不需要站上推理引擎
    #   (2026-09-25 实测: B 站引擎未加载 `/props`=000 仍可经 OpenRouter 出网)。
    #   三条判据(缺一即不可用 ⇒ 调用方 fail-closed + 列出替代站供裁定):
    #     ① ssh 可达(用 `BatchMode=yes` ⇒ 认证异常**快速失败**而不是弹口令挂住, 见 ssh 纪律块)
    #     ② 站上 `claude` 可执行(claude 通道的前提; 实测三站 2.1.258)
    #     ③ 站上 `~/.config/rpc/openrouter.key` 存在(or 模式的凭据面; 每站独立账户)
    # 归零纪律: 本函数只有 bool 进管道 ⇒ 内部输出一律 Write-Host。
    param([string]$hostName, [string]$remoteUser)
    try {
        # 单引号串 ⇒ `$HOME` 保持字面量交给远端 shell 展开(不在本机展开)。
        # ★ O-75② 收口（2026-09-26）: 原来为 `$HOME` 外层加的那对双引号**已去掉** ——
        #   路径不含空格 ⇒ **不需要引号**，而这正好把 O-75 残面里那句"改道会重开纪律 12 的引号地狱"
        #   **从根上消掉**：远端命令**一个引号都不含** ⇒ 可以安全地直接进 `ProcessStartInfo.Arguments`（原始字符串）。
        #   然后 ssh 改走 `Invoke-CappedSsh`（整体墙钟）—— 与 `Test-StationEngineReady` 同一处收口。
        $probe = 'command -v claude >/dev/null 2>&1 && test -f $HOME/.config/rpc/openrouter.key && echo EGRESS_READY'
        $res = Invoke-CappedSsh -Arguments ("-o ConnectTimeout=8 ${remoteUser}@${hostName} " + $probe)
        foreach ($x in (("$($res.out)" + "`n" + "$($res.err)") -split "`n")) {
            if ($x) { Write-Host "  [station-claude-egress $hostName] $x" }
        }
        return [bool]($res.ok -and ("$($res.out)" -match 'EGRESS_READY'))
    } catch {
        Write-Host "  [station-claude-egress $hostName] EXC: $($_.Exception.Message)"
        return $false
    }
}

function Test-StationOpenRouterEgressReady {
    # ★★ R7（2026-10-20 · 用户裁「(a)=(a-1) 端到端连通探针 · (b)=(b-1) 保持人工」）：
    #   默认出网档的**发作判据** —— ★ **只读**探针：ssh + 站上 `curl` 打 openrouter 端点。
    #   ★ 为什么**不复用**上面那个 `Test-StationClaudeEgressReady`：它三条判据全在**凭据面**
    #     （ssh 可达 / `claude` 可执行 / 站上 `~/.config/rpc/openrouter.key` 存在）
    #     ⇒ ★ **不问"这站到不到得了 `openrouter.ai`"** ⇒ `O-148` 发作时它**照样返回 true**
    #     ⇒ 那**正是**本题要补的缺口（不是"重造一个已有判据"）。
    #   ★ 判据 = **站上拿到一个 HTTP 响应**（curl 的 `%{http_code}` 落 1xx–5xx）——
    #     ★ **不依赖"已知好 IP 段"**（台账 `O-148` [甲2] 被否的脆弱点③：段会变 ⇒ 判据会漂）。
    #   ★★ **诚实边界（写死）**：本函数**不区分**"DNS 坏应答 / 连不上 / 超时 / 站上无 curl" ——
    #     一律"未通过"；★ 且**把原始读数带出**（`read` = `%{http_code}` + curl 的 rc）
    #     ⇒ 留痕里只写"探针未通过 + 原始读数"，**绝不**编造成因。
    #   ★ 端点取**公开**的 `/api/v1/models` ⇒ **不读**站上 key、**不消耗**账户配额（探的是**出网能力**）。
    #   归零纪律：本函数**只回一个 hashtable**（**不是** bool）⇒ 内部一切输出必须 Write-Host。
    param([string]$hostName, [string]$remoteUser)
    try {
        # 单引号串 ⇒ `$C` / `$?` / `%{http_code}` 保持字面量交给远端 shell（**不在本机展开**）。
        # ★ 纪律 12（引号地狱）：远端命令**一个引号都不含** ⇒ 可安全进 `ProcessStartInfo.Arguments`（与上面两条探针同法）。
        # ⚠ `-m 8` = curl 自身的总时限；外层还有 `Invoke-CappedSsh` 的**整体墙钟**（双保险）。
        $orCmd = 'C=$(curl -4 -s -o /dev/null -m 8 -w %{http_code} https://openrouter.ai/api/v1/models 2>/dev/null); echo PROBE_HTTP=$C rc=$?'
        $res = Invoke-CappedSsh -Arguments ("-o ConnectTimeout=8 ${remoteUser}@${hostName} " + $orCmd)
        $orRead = ''
        foreach ($x in (("$($res.out)" + "`n" + "$($res.err)") -split "`n")) {
            if ($x) { Write-Host "  [station-openrouter-egress $hostName] $x" }
            if (-not $orRead -and ("$x" -match 'PROBE_HTTP=(.+)$')) { $orRead = $Matches[1] }
        }
        if (-not $orRead) {
            $orRead = if ("$($res.err)".Trim()) { 'ssh:' + ("$($res.err)".Trim() -split "`n")[0] } else { 'no-output' }
        }
        return @{ ok = [bool]("$orRead" -match '^[1-5][0-9][0-9]'); code = $res.code; read = [string]$orRead }
    } catch {
        Write-Host "  [station-openrouter-egress $hostName] EXC: $($_.Exception.Message)"
        return @{ ok = $false; code = 255; read = ('exc:' + $_.Exception.Message) }
    }
}

function Invoke-ClaudeFly-Station {
    # P3 (2026-09-21): claude 通道的**站上**执行器。与 Invoke-ClaudeFly **严格同契约**
    #   (argStr/stdin/stdout/stderr/scratch/budgetS ⇒ @{code;msg}; 超时 ⇒ 124),
    #   以便上层编排(**归档 / accept / golden / usage / 证据面 / resume 循环**)**零改动** ——
    #   这是本次站上化最省的路径: 换的是**运行位置**, 不是整条链。
    # 为什么必须站上: `local-only` 卡的 claude 通道**不得**在主控本地 spawn —— 主控
    #   ~/.claude/settings.json 指向**云端 OpenRouter** ⇒ 会出网。站上跑 + 指向站上本地引擎
    #   = **物理不出网**(不变式②)。站上 claude 的能力已实测(2026-09-21): `claude -p` ⇒ LOCAL-OK。
    # 2026-09-25 (D7): 本执行器**不再只服务 local-only** —— `-Mode or` 时写的是"站上 OpenRouter"
    #   的临时 settings(出网, 按站独立 key), 服务 `claude-a/-b/-c`。两种模式**只在 settings 上分叉**,
    #   其余(工作区 / 附件 / 档案 / 契约)**完全同一套** ⇒ 上层编排零改动。
    # ⚠ **显式落一份临时 settings, 不依赖站上既有那份** —— 理由有三:
    #   ① 既有那份的 ANTHROPIC_BASE_URL 虽已指向 127.0.0.1:8080, 但**依赖"恰好"不可判**;
    #   ② 既有那份 `CLAUDE_CODE_MAX_CONTEXT_TOKENS = 120000`, 而引擎 ctx 实测 32768
    #      ⇒ claude 会**以为有 120k** 并把超限请求发出去 ⇒ 引擎 400(自造"预算不可信", O-23 同构)。
    #      故本函数**从引擎 /props 现读 n_ctx** 并对齐(留输出余量) ⇒ 自对齐, 不靠外部传参。
    #   ③ (2026-09-25) or 模式必须**与 local 模式的 settings 形状不同** ⇒ 更不能靠站上既有那份。
    param([string]$hostName, [string]$remoteUser, [string]$argStr, [string]$stdin,
          [string]$stdout, [string]$stderr, [string]$scratch, [int]$budgetS,
          # 2026-09-25: `local` = 站上本地引擎(不出网, `local-only` 用); `or` = 站上 OpenRouter(出网)。
          #   `-ModelId` **仅 or 模式**使用(写进临时 settings 的 `ANTHROPIC_MODEL`; local 模式由引擎别名 `main` 管)。
          [ValidateSet('local','or')][string]$Mode = 'local',
          [string]$ModelId = '',
          # W3 步 2 (2026-09-22): **站上 claude 的 cwd**（执行点目录）。空/不存在 ⇒ 站上脚本 fail-closed
          #   退 8 —— 绝不退回 `$HOME`（那正是"卡里相对路径全解析不到却照样跑完"的假绿灯形状）。
          [string]$WorkDir)
    if (-not (Test-Path $stdin)) { [IO.File]::WriteAllText($stdin, '', (New-Object System.Text.UTF8Encoding $false)) }
    $ru = "$remoteUser@$hostName"
    # 2026-09-23 (O-31)：站上临时名**加本次唯一 id** —— 固定名会让**同站两个备路 run 互踩**
    #   （stdin 互相覆盖、stdout/stderr 混写）。用 GUID 前缀而**不依赖上层是否有 `$ts`**。
    #   注：`/tmp/_p3_run.sh`（投递的脚本）**仍用固定名** —— 内容恒定 + scp 幂等覆盖 ⇒ 并发无害。
    $p3id = 'p3_' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
    $rIn = "/tmp/${p3id}_in.txt"; $rOut = "/tmp/${p3id}_out.txt"; $rErr = "/tmp/${p3id}_err.txt"
    try {
        # [1] 落盘站上运行脚本(R14: 远程命令一律脚本落盘, 免引号地狱)
        $runSh = @'
#!/bin/bash
# _p3_claude_run.sh — 站上跑 claude headless。
#   模式 local: 指向**站上本地引擎**(物理不出网)  |  模式 or: 指向**站上 OpenRouter**(出网, 按站独立 key)
# 由 agent-cli.ps1 的 Invoke-ClaudeFly-Station 生成;
#   参数: $1=argStr  $2=budgetS  $3=workdir  $4=pfx(站上临时名前缀, O-31)  $5=mode(local|or)  $6=model-id(or 用)
set -uo pipefail
ARGSTR="$1"; BUDGET="$2"; WORK="$3"; PFX="$4"; MODE="${5:-local}"; MODELID="${6:-}"
SET="/tmp/_p3_settings_$$.json"
if [ "$MODE" = "or" ]; then
  # 站上 OpenRouter: 与 `_env_openrouter.ps1 -ForClaude`(主控侧)同三件套语义 —— key 不落文件,
  #   走 apiKeyHelper 现读站上 `~/.config/rpc/openrouter.key`(每站独立账户)。
  #   ⚠ `ANTHROPIC_API_KEY` **必须显式置空**, 否则 claude 回落官方端点。
  ORKEYF="$HOME/.config/rpc/openrouter.key"
  [ -f "$ORKEYF" ] || { echo "P3_STATION_ERR: 缺 $ORKEYF ⇒ fail-closed(绝不回落站上本地引擎)"; exit 8; }
  cat > "$SET" <<JSON
{"env":{"ANTHROPIC_BASE_URL":"https://openrouter.ai/api","ANTHROPIC_API_KEY":"","ANTHROPIC_MODEL":"$MODELID","DISABLE_AUTOUPDATER":"1"},
 "apiKeyHelper":"/bin/cat $ORKEYF","model":"main","modelOverrides":{"main":"main"}}
JSON
  echo "P3_STATION: mode=or base_url=https://openrouter.ai/api model=$MODELID cwd=$WORK"
else
  KEYF="$HOME/.config/rpc/unsloth.key"
  K=""; [ -f "$KEYF" ] && K=$(tr -d '[:space:]' < "$KEYF")
  # 引擎真实 ctx(自对齐; 取不到则退回保守值)
  CTX=$(curl -s -m 10 -H "Authorization: Bearer $K" http://127.0.0.1:8080/props \
        | grep -oE '"n_ctx":[0-9]+' | head -1 | cut -d: -f2)
  [ -z "$CTX" ] && CTX=32768
  # 留输出余量: claude 的 MAX_CONTEXT_TOKENS 是**输入侧**上限, 而引擎 ctx 含输入+输出
  MAXC=$((CTX - 4096)); [ "$MAXC" -lt 2048 ] && MAXC=2048
  cat > "$SET" <<JSON
{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:8080","CLAUDE_CODE_MAX_CONTEXT_TOKENS":"$MAXC","DISABLE_AUTOUPDATER":"1"},
 "apiKeyHelper":"/bin/cat $KEYF","model":"main","modelOverrides":{"main":"main"}}
JSON
  echo "P3_STATION: mode=local engine_ctx=$CTX max_context_tokens=$MAXC base_url=http://127.0.0.1:8080 cwd=$WORK"
  # O-168 丙 (2026-10-24): claude CLI 的固定请求面 ≈33k ⇒ 引擎 ctx 不足时 **fail-fast**
  #   （原行为: 发 400 后 resume 重试到 300s 才收 124 —— 白等；且 agent-output 为空）。
  #   阈值 49152 = 33k + 余量；64k 引擎（MAXC=61440）可过。引擎侧真正修复见 O-168 甲。
  if [ "$CTX" -lt 49152 ]; then
    rm -f "$SET"
    : > "/tmp/${PFX}_err.txt"
    echo "P3_STATION_ERR: claude-local-ctx-too-small ENGINE_CTX=$CTX < 49152 (raise station engine ctx or use opencode; O-168)" > "/tmp/${PFX}_out.txt"
    echo "P3_STATION_ERR: claude-local-ctx-too-small ENGINE_CTX=$CTX < 49152 (raise station engine ctx or use opencode; O-168)"
    exit 14
  fi
fi
# W3 步 2 (2026-09-22): **不再 `cd "$HOME"`** —— 改到**执行点目录**(站上为该次 run 建的工作区)，
#   否则卡里以相对路径引用的附件(`.attach/<name>`)与项目文件**都解析不到**。
#   **fail-closed**: 目录不可用就当场退 8 —— 绝不在错的 cwd 下跑完(那正是"假绿灯"的形状)。
[ -n "$WORK" ] && [ -d "$WORK" ] || { echo "P3_STATION_ERR: workdir 不可用: '$WORK'"; exit 8; }
cd "$WORK" || exit 8
# O-31: 三个临时名由 $PFX 前缀隔离 —— 固定名会让**同站两个备路 run 互相覆盖/混写**。
# ⚠ 2026-09-25 修(实测): 这三个引用**必须带 `/tmp/`** —— 上面已 `cd "$WORK"`, 而 scp 落点是
#   `/tmp/${p3id}_*`;O-31 把固定名改前缀时丢了 `/tmp/`, 于是相对路径解析到工作区 ⇒ 报
#   "`p3_xxx_in.txt`: 没有那个文件或目录" ⇒ 首跑/续跑**两次**都 rc=7(整条站上 claude 路径不可用)。
#   O-31 自己的注记已承认"站上实机并发复跑未做" —— 这就是那次未复跑漏掉的东西。
timeout -k 10 "$BUDGET" claude --settings "$SET" $ARGSTR < "/tmp/${PFX}_in.txt" \
  > "/tmp/${PFX}_out.txt" 2> "/tmp/${PFX}_err.txt"
RC=$?
rm -f "$SET"
echo "P3_STATION_RC=$RC"
exit $RC
'@
        $localSh = Join-Path $scratch '_p3_claude_run.sh'
        # 站上脚本 CRLF→LF 归一（与 `Invoke-RemoteScript` 的 R9 归一**同一根因**, 2026-09-24）:
        #   Windows checkout 下 here-string 行尾是 CRLF ⇒ 直写 /tmp ⇒ 站上 bash 把 `set -uo pipefail\r`
        #   的 `\r` 当**无效选项** ⇒ 报 `set: pipefail` 并当场退出。
        #   ⚠ 实测 2026-09-25: 两次派发 `claude first rc=7` / `resume[1] rc=7`, 站上 `/tmp/_p3_run.sh`
        #     第 6 行 `cat -A` 显 `^M$`;归一后同卡 rc 恢复。
        #   ⚠ **本函数自写文件**(不走 `Invoke-RemoteScript`) ⇒ 那道归一**保护不到这里** —— 这就是漏网原因。
        #     ⇒ 新增/改动站上脚本体时, 归一**必须在本函数内做**(别再假设上游已归一)。
        $runSh = $runSh -replace "`r`n", "`n"
        [IO.File]::WriteAllText($localSh, $runSh, (New-Object System.Text.UTF8Encoding $false))
        # [2] scp: 运行脚本 + stdin 上站（两次显式调用 —— 多源 scp 在不同版本上语义不一致）
        & scp -q -o BatchMode=yes -o ConnectTimeout=8 $localSh "${ru}:/tmp/_p3_run.sh" 2>&1 | Out-Null
        & scp -q -o BatchMode=yes -o ConnectTimeout=8 $stdin "${ru}:${rIn}" 2>&1 | Out-Null
        # [3] 执行(预算在**站上** timeout 里; ssh 自身不设超时以免掩盖真实 rc)
        $out = & ssh -o BatchMode=yes -o ConnectTimeout=8 $ru "bash /tmp/_p3_run.sh '$argStr' $budgetS '$WorkDir' '$p3id' '$Mode' '$ModelId'" 2>&1
        $rc = $LASTEXITCODE
        foreach ($l in @($out)) { Write-Host "  [station-claude $hostName] $l" }
        # [4] 收 stdout/stderr(上层编排只看这两个文件)
        & scp -q -o BatchMode=yes -o ConnectTimeout=8 "${ru}:${rOut}" $stdout 2>&1 | Out-Null
        & scp -q -o BatchMode=yes -o ConnectTimeout=8 "${ru}:${rErr}" $stderr 2>&1 | Out-Null
        if (-not (Test-Path $stdout)) { [IO.File]::WriteAllText($stdout, '', (New-Object System.Text.UTF8Encoding $false)) }
        if (-not (Test-Path $stderr)) { [IO.File]::WriteAllText($stderr, '', (New-Object System.Text.UTF8Encoding $false)) }
        # [5] rc 语义与本地版一致: timeout ⇒ 124
        if ($null -eq $rc) { $rc = 7 }
        return @{ code = [int]$rc; msg = '' }
    } catch {
        return @{ code = 7; msg = $_.Exception.Message }
    }
}

# ---------------- O-16 review ring (review --peer) ----------------
# Community-grounded LLM-as-judge (ref: .trae/documents/review-subcommand-impl-O16.md):
#  - five-source hetero judge (judge != producing model) to avoid self-certification
#  - deterministic layer (accept/golden, O-12) runs first; review = semantic/advisory layer (L2)
#  - judge call: G-Eval (CoT anchors then level), temperature=0 + seed recorded, pass/fail + 4-level
#  - candidate output treated as untrusted evidence; no verbosity/position reward
# Non-ASCII rubric text is OUTSIDE this file (PS5.1 parse-safety): review/*.txt / *.tmpl (UTF-8).

$Script:REVIEW_DIR = Join-Path $PSScriptRoot 'review'


$Script:REVIEW_PARTIAL_OUT = ''   # (internal) carries error/marker across helpers on failure path

function Resolve-Judge {
    param([string]$alias)
    if (-not $alias) { return $null }
    return $Script:JUDGE_TABLE[$alias.Trim()]
}

function Read-ReviewResource([string]$name) {
    $p = Join-Path $Script:REVIEW_DIR $name
    if (-not (Test-Path $p)) { return 'RUBRIC_UNAVAILABLE: ' + $p }
    return [System.IO.File]::ReadAllText($p, [System.Text.UTF8Encoding]::new($false))
}

function Get-MainOpenCode {
    $c = Get-Command opencode -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    return $null
}

function Get-ReviewRunDir {
    param([string]$projRoot, [string]$runId)
    $root = Join-Path $projRoot 'agent-out'
    if (-not (Test-Path $root)) { return $null }
    if ($runId) {
        $d = Join-Path $root $runId
        if (-not (Test-Path $d)) { return $null }
        return $d
    }
    $newest = Get-ChildItem -Path $root -Directory | Where-Object {
        Test-Path (Join-Path $_.FullName '.agent-run.json') } |
        Sort-Object Name -Descending | Select-Object -First 1
    if (-not $newest) { return $null }
    return $newest.FullName
}

function Resolve-ReviewProduct {
    # ★★ D7-CC **#8**（2026-09-30 裁 / `O-123`）：判官**取哪件产物** = 卡 `evidence-manifest.subjects[].path`
    #   （**相对 `runDir`**）+ **强制回退** ⇒ `agent-output.txt` → `accept-output.txt`（取不到 ⇒ 调用方 exit 3）。
    # 为什么必须带回退：门禁 `evidence` 已**实测**一例"**声明在、runDir 无**"
    #   （`dogfood/202609292038295460` 的 `xrev2.md`）⇒ "已在 runDir"**不是必然**，无回退会平白多一次 exit 3。
    # 为什么"取卡声明"：`agent-output.txt` 是 **opencode 的 stdout+stderr 终端回显**（实测一条 runDir = 235 字节），
    #   而**卡声明的产物就躺在同一 runDir 里** ⇒ 旧实现让判官**看不到被指的那件文件**（对产文件型卡是致命的）。
    # ⚠ **安全边界**：`subjects[].path` 是**卡面作者给的串** ⇒ **只接受相对路径、且不许 `..` 越出 runDir**；
    #   绝对路径 / 含 `..` ⇒ **驳回并如实登记**（不静默忽略、也不拿它去 Join 出仓）。
    # ⚠ `-Exists` 是**可注入的存在性判据**（缺省 = 真 `Test-Path`）⇒ 本函数可在**离线夹具**上真跑（不碰文件系统）。
    param($runDir, $fm, [scriptblock]$Exists)
    if (-not $Exists) { $Exists = { param($p) Test-Path -LiteralPath $p } }
    $tried = @()
    $em = if ($fm) { $fm['evidence-manifest'] } else { $null }
    if ($em) {
        foreach ($s in @($em.subjects)) {
            if (-not $s) { continue }
            $rel = [string]$s.path
            if ([string]::IsNullOrWhiteSpace($rel)) { continue }
            $parts = @($rel -split '[\\/]')
            if ([System.IO.Path]::IsPathRooted($rel) -or ($parts -contains '..')) {
                $tried += ("$rel (驳回: 非相对 / 含 ..)")
                continue
            }
            $tried += $rel
            $p = Join-Path $runDir $rel
            if (& $Exists $p) { return @{ ok = $true; path = $p; name = $rel; source = 'evidence-manifest.subjects'; tried = $tried } }
        }
    }
    foreach ($n in @('agent-output.txt', 'accept-output.txt')) {
        $tried += $n
        $p = Join-Path $runDir $n
        if (& $Exists $p) { return @{ ok = $true; path = $p; name = $n; source = 'fallback'; tried = $tried } }
    }
    return @{ ok = $false; path = ''; name = ''; source = 'none'; tried = $tried }
}


function Build-JudgePrompt {
    param($fm, [string]$product, [string]$runId, [string]$cardPath, [string]$productName,
          [hashtable]$Facts = $null)
    $tmpl = Read-ReviewResource 'judge-prompt.tmpl'
    $rubric = Read-ReviewResource 'rubric-4level.txt'
    $taskLine = if ($fm['task']) { $fm['task'] } else { '' }
    $body = if ($fm['body']) { $fm['body'] } else { '' }
    $goldenMeta = 'none'
    $g = $fm['accept-golden']
    if ($g.source -and $g.cmd) { $goldenMeta = "source=" + (Split-Path $g.source -Leaf) + "; cmd=" + $g.cmd }
    $accept = @($fm['accept'])
    $acceptMeta = if ($accept.Count -gt 0 -and $accept[0]) { ($accept -join ' | ') } else { 'none' }
    $p = $tmpl
    $p = $p.Replace('{{RUBRIC}}', $rubric)
    $p = $p.Replace('{{TASK}}', $taskLine)
    $p = $p.Replace('{{CARD_BODY}}', $body)
    $p = $p.Replace('{{ACCEPT}}', $acceptMeta)
    $p = $p.Replace('{{GOLDEN}}', $goldenMeta)
    $p = $p.Replace('{{RUN_ID}}', $runId)
    # ★★ D7-CC **#3**（2026-09-30 裁 / `O-123`）：**外壳注入**「产物**相对 `runDir` 的名字**」
    #   —— 判官**无从知道**任何根（提示词里原本没有根、`-cardPath` 是死参数）
    #   ⇒ "相对根 = `runDir`" 只能由**外壳把它已经知道的东西**喂进去（**不新造 `root` 字段**）。
    $p = $p.Replace('{{PRODUCT_NAME}}', $productName)
    $p = $p.Replace('{{PRODUCT}}', $product)
    # D7-P3-1 / O-190：回传**实际卡投影串**（供 manifests 实测长度；空段/占位 none 丢弃）
    if ($Facts) {
        $segs = @($taskLine, $body, $acceptMeta, $goldenMeta) |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -ne 'none' }
        $Facts['card_projection'] = ($segs -join "`n")
    }
    return $p
}

# ── O-92（2026-09-26）：**双盲重推导**的判据与装配（纯函数，离线夹具可测） ──────────
# 背景：`judge-prompt.tmpl` 那条路**看得到原产物**（`{{PRODUCT}}`）⇒ 按 FWK-ASSERTION §4.3，
#   "auditor **不得接触原推理文本**，否则**锚定效应会把跳步复制一遍**" ⇒ 形态 III 拦不住。
# 本组只做三件事：① 从产物取**命题** ② 装配**不含产物、不含原链**的盲判提示词 ③ 把两条链**机械对照**。
# ⚠⚠ **机器不产出 `STEP_GAP_CLOSED`** —— "差额步已被一手证据闭合"**无法机器判定** ⇒ 一律 `STEP_GAP_OPEN`，
#   留给人工/第二视角标注（把它悄悄记成 CLOSED = **静默降级**）。
$Script:ASSERT_BLOCK_RE = '(?ms)^```assertions[ \t]*\r?\n(.*?)\r?\n```'
$Script:ASSERT_OPS = @('equivalence', 'existence', 'counting', 'transitivity', 'cross_library', 'causal')


function Get-AssertionBlock {
    # **纯函数**：从产物里取机读「断言登记块」⇒ @{ ok; assertions; reason }
    # 格式（字段名与参考框架 FWK-ASSERTION 对齐，只取够用的子集）：
    #   ```assertions
    #   [ {"id":"B1","conclusion":"一句结论","op":"counting","chain":["步1","步2"],"sources":["源A"]} ]
    #   ```
    # ⚠ `op` 是**封闭枚举**（六项，来自参考框架）—— 凭常识自造 op ⇒ 判不合规（否则枚举形同虚设）。
    param([string]$text)
    if ([string]::IsNullOrWhiteSpace($text)) { return @{ ok = $false; assertions = @(); reason = '产物为空' } }
    $m = [regex]::Match($text, $Script:ASSERT_BLOCK_RE)
    if (-not $m.Success) { return @{ ok = $false; assertions = @(); reason = '产物里没有 ```assertions 机读块' } }
    # ⚠⚠ **PS 5.1 的 `ConvertFrom-Json` 把顶层数组当"一个对象"发出**（`WriteObject(obj,false)` = 不枚举）。
    #   若写成 `@($json | ConvertFrom-Json)`，外层 `@()` 收到的是**那一个对象**（=整个数组）
    #   ⇒ `@($arr).Count` 得 **1**，而循环里 `$a` 就是整个数组 —— 于是 `$a.id` 走**成员枚举**
    #   返回 "B1 B2"、`$a.op` 返回 "counting equivalence" ⇒ **1 条能过、2 条必红**。
    #   （本批实测踩到，是靠断言名里打出 `reason` 才定位的；那次它**fail-closed**，没造成假绿。）
    # ⇒ 用 `-InputObject` 避开管道，再 `@()` 归一。
    try { $parsed = ConvertFrom-Json -InputObject $m.Groups[1].Value }
    catch { return @{ ok = $false; assertions = @(); reason = ("断言块 JSON 解析失败: " + $_.Exception.Message) } }
    $arr = @($parsed)
    if ($arr.Count -eq 0) { return @{ ok = $false; assertions = @(); reason = '断言块是空数组' } }
    $bad = @()
    foreach ($a in @($arr)) {
        if (-not $a.id) { $bad += '缺 id'; continue }
        if (-not $a.conclusion) { $bad += ("$($a.id): 缺 conclusion"); continue }
        if ([string]$a.op -notin $Script:ASSERT_OPS) {
            $bad += ("$($a.id): op='" + [string]$a.op + "' 不在封闭枚举（" + ($Script:ASSERT_OPS -join '|') + "）"); continue
        }
        if (-not $a.chain) { $bad += ("$($a.id): 缺 chain（无法做步数对照）") }
    }
    if ($bad.Count -gt 0) { return @{ ok = $false; assertions = $arr; reason = ('断言块不合规: ' + ($bad -join '; ')) } }
    return @{ ok = $true; assertions = $arr; reason = '' }
}


function Build-BlindPrompt {
    # **纯函数**：装配盲判提示词。★ **刻意不填 `{{PRODUCT}}`** —— 盲判的全部意义就是"不给原推理"。
    # ⚠ 也**不得**把 `chain`（原文声明的推理链）递出去 —— 那等于把原推理换个字段名再给一遍。
    #   夹具有一条断言专钉这个：输出里**不得出现** claimed chain 的任何一步文本。
    param($fm, $assertions, [string]$runId)
    $tmpl = Read-ReviewResource 'judge-prompt-blind.tmpl'
    $taskLine = if ($fm['task']) { $fm['task'] } else { '' }
    $body = if ($fm['body']) { $fm['body'] } else { '' }
    $lines = @()
    foreach ($a in @($assertions)) {
        $src = if ($a.sources) { (@($a.sources) -join ' / ') } else { '(未声明来源)' }
        $lines += ("- id: " + [string]$a.id) + "`n" +
                  ("  conclusion: " + [string]$a.conclusion) + "`n" +
                  ("  op: " + [string]$a.op) + "`n" +
                  ("  sources: " + $src)
    }
    $p = $tmpl
    $p = $p.Replace('{{TASK}}', $taskLine)
    $p = $p.Replace('{{CARD_BODY}}', $body)
    $p = $p.Replace('{{N}}', [string](@($assertions).Count))
    $p = $p.Replace('{{ASSERTIONS}}', ($lines -join "`n"))
    $p = $p.Replace('{{RUN_ID}}', $runId)
    return $p
}


function Compare-AssertionChains {
    # **纯函数**：把「原文声明的链」与「盲判独立重推的链」逐条对照 ⇒ 数组（每项一个状态）。
    # 状态（**两态、禁悬空**；借 FWK-ASSERTION §4.4-3）：
    #   MATCH          盲判 TRUE ∧ **步数相同**（gap = 0）
    #   STEP_GAP_OPEN  盲判 TRUE ∧ 步数不同 ⇒ **一律 OPEN**（⚠ 机器**不**产出 CLOSED，见上方注释）
    #   CONFLICT       盲判 FALSE（结论不一致 ⇒ 必须仲裁）
    #   UNCERTAIN      盲判 UNCERTAIN（依据不足 —— **不算通过**）
    #   NO_PROBE       盲判没返回这条（或缺 id）
    param($claimed, $blind)
    $bv = @{}
    foreach ($b in @($blind)) { if ($b.id) { $bv[[string]$b.id] = $b } }
    $out = @()
    foreach ($a in @($claimed)) {
        $id = [string]$a.id
        $cs = @($a.chain).Count
        $b = $bv[$id]
        if (-not $b) {
            $out += [ordered]@{ id = $id; state = 'NO_PROBE'; claimed_steps = $cs; blind_steps = 0; note = '盲判未返回该条' }
            continue
        }
        $bs = @($b.chain).Count
        $verdict = ([string]$b.verdict).ToUpper()
        $kr = [string]$b.key_reason
        if ($verdict -eq 'FALSE') {
            $out += [ordered]@{ id = $id; state = 'CONFLICT'; claimed_steps = $cs; blind_steps = $bs; note = ('盲判 FALSE: ' + $kr) }
        }
        elseif ($verdict -eq 'UNCERTAIN' -or -not $verdict) {
            $out += [ordered]@{ id = $id; state = 'UNCERTAIN'; claimed_steps = $cs; blind_steps = $bs; note = ('盲判未定: ' + $kr) }
        }
        elseif ($bs -eq $cs) {
            $out += [ordered]@{ id = $id; state = 'MATCH'; claimed_steps = $cs; blind_steps = $bs; note = '结论一致且步数相同' }
        }
        else {
            $out += [ordered]@{ id = $id; state = 'STEP_GAP_OPEN'; claimed_steps = $cs; blind_steps = $bs
                               note = ('步数差 ' + ($cs - $bs) + "（原文 $cs / 盲判 $bs）—— **差额步须人工/第二视角闭合**，机器不闭合") }
        }
    }
    return $out
}

function Invoke-RemoteCapture {
    # review-only ssh helper: like Invoke-RemoteScript but RETURNS remote stdout (string),
    # for capturing the judge's JSON reply (opencode-gateway source ②).
    param([string]$HostName, [string]$ScriptBody, [string]$LocalName)
    if (-not (Test-RemoteReach $HostName)) { throw "NETFAIL: remote unreachable: $HostName (ensure station online)" }
    if (-not $LocalName) { $LocalName = "agent-cli-cap-$([DateTime]::Now.ToString('HHmmss')).sh" }
    $localPath = Join-Path $Script:TMP_ROOT $LocalName
    if (-not (Test-Path $Script:TMP_ROOT)) { New-Item -ItemType Directory -Path $Script:TMP_ROOT -Force | Out-Null }
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    # 站上脚本 CRLF→LF 归一 (R9 /* set: -* / 根因, 2026-09-24): Windows checkout 下 here-string 是 CRLF,
    #   直写 /tmp 脚本 ⇒ 站上 bash 把 `set -eu\r` 的 `\r` 当无效选项 ⇒ 报 `set: -`(实测复现)。
    $ScriptBody = $ScriptBody -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($localPath, $ScriptBody, $utf8NoBom)
    scp -q -o BatchMode=yes -o ConnectTimeout=10 $localPath "${HostName}:/tmp/${LocalName}"
    if ($LASTEXITCODE -ne 0) { throw "NETFAIL: scp failed: $LocalName" }
    try { $sshOut = ssh -o BatchMode=yes -o ConnectTimeout=10 $HostName "bash /tmp/${LocalName}" 2>&1 }
    catch { $sshOut = @("$($_.Exception.Message)"); $LASTEXITCODE = 255 }
    # 同上(归零纪律): 本函数返回**文本**, 故收尾的 Remove-Item 必须 `| Out-Null`。
    Remove-Item $localPath -ErrorAction SilentlyContinue | Out-Null
    return (($sshOut | Out-String).Trim())
}

function Get-MarkerValue {
    param([string]$text, [string]$start, [string]$end)
    if (-not $text) { return $null }
    $i = $text.IndexOf($start); if ($i -lt 0) { return $null }
    $i += $start.Length
    $j = $text.IndexOf($end, $i); if ($j -lt 0) { return $null }
    return $text.Substring($i, $j - $i).Trim()
}

function ConvertFrom-JudgeOutput {
    # strict-ish JSON extraction: grab first '{' .. last '}', ConvertFrom-Json; else $null
    param([string]$raw)
    if (-not $raw) { return $null }
    $s = $raw.IndexOf('{'); if ($s -lt 0) { return $null }
    $e = $raw.LastIndexOf('}'); if ($e -le $s) { return $null }
    try { return ($raw.Substring($s, $e - $s + 1) | ConvertFrom-Json) }
    catch { return $null }
}

function Invoke-JudgeHttp {
    # OpenAI-compatible /v1 chat completion; temperature=0; returns visible message.content
    # 硬限速 (2026-09-16, ADR-0003): OpenRouter free 档 20 请求/分 (RPM; ★ 出处 = 官方文档面, **官方未写 per account**)；配额计入口径 = ★ **429 计入**、**400 类客户端错误实测【不】计**(2026-10-20 收窄 —— 判据见 `ADR-0003` L196 / 裁决分析稿 §10.8(i))。
    #  - RPM gate: 令牌桶=最小 3s 间隔 (20/分), 同进程多次调用限速 (仅本函数=review commercial 单一出口)
    #  - 429 退避: 指数 1s/2s 后重试, 第三次仍 429 才 throw
    # ★ O-203（2026-12-17）：`-ExpectedModel`（可选）—— 给了就校验响应 `model` 与判官 id 同模型；
    #   不符/缺失 ⇒ throw `JUDGE_MODEL_MISMATCH`（fail-closed；防引擎忽略请求 model 字段而静默冒名）。
    #   仅 `http-local` 传它（`commercial` 的 id 是占位串 'commercial'，不可拿它与厂商返回名比）。
    param([string]$base, [string]$key, [string]$model, [string]$prompt, [int]$timeoutS, [int]$maxTokens = 2500,
          [string]$ExpectedModel = '')
    # RPM 20 gate (min 3s between judge http posts)
    if ($null -eq $Script:JudgeHttpLast) { $Script:JudgeHttpLast = [DateTime]::MinValue }
    if ($Script:JudgeHttpLast -ne [DateTime]::MinValue) {
        $elapsed = (Get-Date) - $Script:JudgeHttpLast
        $wait = 3.0 - $elapsed.TotalSeconds
        if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]($wait * 1000)) }
    }
    $Script:JudgeHttpLast = Get-Date

    $headers = @{ 'Content-Type' = 'application/json' }
    if ($key) { $headers['Authorization'] = "Bearer $key" }
    $payload = @{
        model = $model
        messages = @(@{ role = 'user'; content = $prompt })
        temperature = 0.0
        max_tokens = $maxTokens
    } | ConvertTo-Json -Depth 6
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            $r = Invoke-WebRequest -Uri "$base/chat/completions" -Method Post `
                -Headers $headers -Body $payload -TimeoutSec $timeoutS -UseBasicParsing
            $obj = $r.Content | ConvertFrom-Json
        }
        catch {
            $code = 0
            if ($_.Exception.Response) { try { $code = [int]$_.Exception.Response.StatusCode } catch { $code = 0 } }
            if ($code -eq 429 -and $attempt -lt 3) {
                Start-Sleep -Seconds ([math]::Pow(2, $attempt - 1))   # 1s, 2s exponential backoff
                Write-Host "RPM_429_BACKOFF: attempt $attempt (429 rate-limit, backing off)"
                continue
            }
            if ($_.Exception.Message -match 'timed out|could not be resolved|connect|inet') {
                throw "NETFAIL: judge http: $($_.Exception.Message)"
            }
            throw "JUDGE_HTTP_FAIL: $($_.Exception.Message)"
        }
        # ★ O-203（2026-12-17）：响应 model 校验（放在 try 外 ⇒ 不被 catch 包成 JUDGE_HTTP_FAIL）
        if ($ExpectedModel) {
            $respModel = [string]$obj.model
            if (-not (Test-JudgeResponseModelMatch -JudgeId $ExpectedModel -ResponseModel $respModel)) {
                throw ("JUDGE_MODEL_MISMATCH: expected=$ExpectedModel got='$respModel' (base=$base) " +
                       "=> 引擎实际服务的模型与判官 id 不一致（fail-closed，O-203）")
            }
        }
        return [string]$obj.choices[0].message.content
    }
}

# ── ★★ O-151（2026-10-07）：`http-local` 判官的**常规路径 = 站上直发** ─────────────────────────
# 真值源 = `inventory/ports.yaml` 的 `managed/8080`（purpose=本地推理引擎 API(unsloth studio 对外面) ·
#   `bind: 127.0.0.1` · scope=[A,B,C] · mode=on_demand）。
#   ⚠ 本文件是 PS 5.1、**不解析 yaml** ⇒ 只能"具名常量 + 真值源指针"表达；★ 本文件另有**既有**散落字面
#     （站上 claude 的 local-only 段）—— 本轮**不动**（收它们属另一件）。
$Script:STATION_ENGINE_BASE = 'http://127.0.0.1:8080/v1'

function Invoke-JudgeHttpOnStation {
    # ★★ O-151：**站上直发** —— 判官的 HTTP 调用在**站上**发起，打**站上 loopback** 的引擎面
    #   ⇒ ★ **不需要 SSH 隧道、也不需要主控能路由到站上引擎**（引擎 `bind: 127.0.0.1`
    #   ⇒ **主控结构上不可达** —— 那正是过去必须手工开隧道的原因）。
    # ★ 复用**既有**站上执行机制 `Invoke-RemoteCapture`（与 `egress` 分支**同源**，不新造通道）。
    # ★ **鉴权键不出站**：读站上 `~/.config/rpc/unsloth.key`（**与站上 claude local-only 段同一来源**，
    #   见 `_p3_claude_run.sh` 的 `KEYF="$HOME/.config/rpc/unsloth.key"`）⇒ 键**不经过主控**。
    #   ⚠ 缺键 ⇒ 不带 `Authorization`（与既有那段同口径：`[ -f ]` 不成立则 `K` 为空）。
    # ⚠ 与 `Invoke-JudgeHttp` 的**分工**：本函数**不做** RPM/429 处理 —— 那是为**出网**判官
    #   （ADR-0003：OpenRouter free 档 20 分/分）设的；站上本地引擎**没有配额**，套上去只会白等。
    #   ★ 但 `temperature=0` 与 `max_tokens` 两个**语义**参数必须与主控侧逐字一致 —— 否则同一判官的
    #     两条路**结论不可比**（那会让"可复现"变成"看起来可复现"）。
    # ⚠ **站上失败必须 throw**（`set -eu` + `curl -f`）—— **不回落主控侧发**：那会静默把刚拆掉的
    #   "手工隧道"又变成隐式前提（= 把常规路径偷偷降级回非常规）。
    param([string]$Station, [string]$Model, [string]$Prompt, [int]$TimeoutS, [int]$MaxTokens = 8000)
    $hostName = Get-TargetHost $Station
    $base = $Script:STATION_ENGINE_BASE
    $payload = @{
        model = $Model
        messages = @(@{ role = 'user'; content = $Prompt })
        temperature = 0.0
        max_tokens = $MaxTokens
    } | ConvertTo-Json -Depth 6
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($payload))
    # ★ 为什么用**单引号** here-string + `.Replace()`：`egress` 那段用双引号 here-string，于是每个 bash 的
    #   `$` 都得写成 `` `$ ``（免被 PS 插值）—— 下面这段有数组 / 子命令 / 多个变量，手写转义极易错
    #   （本仓 PS 5.1 的坑已吃过多次）。单引号 = **PS 完全不碰**，只替换 3 个占位符。
    $body = @'
set -eu
KEYF="$HOME/.config/rpc/unsloth.key"
K=""
if [ -f "$KEYF" ]; then K=$(tr -d '[:space:]' < "$KEYF"); fi
D=$(mktemp -d)
printf '%s' "__B64__" | base64 -d > "$D/req.json"
H=(-H 'Content-Type: application/json')
if [ -n "$K" ]; then H+=(-H "Authorization: Bearer $K"); fi
curl -fsS -m __TIMEOUT__ "${H[@]}" --data-binary "@$D/req.json" __BASE__/chat/completions > "$D/out.json"
echo "REVIEW_B64_START"
base64 -w0 "$D/out.json" 2>/dev/null || base64 "$D/out.json"
echo ""
echo "REVIEW_B64_END"
'@
    $body = $body.Replace('__B64__', $b64).Replace('__TIMEOUT__', [string]$TimeoutS).Replace('__BASE__', $base)
    $cap = Invoke-RemoteCapture -HostName $hostName -ScriptBody $body -LocalName 'agent-cli-judge-http.sh'
    $b = Get-MarkerValue -text $cap -start 'REVIEW_B64_START' -end 'REVIEW_B64_END'
    if (-not $b) { throw "JUDGE_HTTP_ON_STATION_FAIL: 站上未回传引擎应答（station=$Station · base=$base）: $cap" }
    try { $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) }
    catch { throw "JUDGE_HTTP_ON_STATION_FAIL: 站上应答不是合法 base64（station=$Station）" }
    $obj = $json | ConvertFrom-Json
    # ★ O-203（2026-12-17）：响应 model 必须与判官 id 同模型（halogen 常驻时忽略请求 model 字段
    #   ⇒ 请求 local/m27-q4ks 会拿到 halogen-qwen3.8-flash-next 的 200 应答 ⇒ 必须 fail-closed）。
    $respModel = [string]$obj.model
    if (-not (Test-JudgeResponseModelMatch -JudgeId $Model -ResponseModel $respModel)) {
        throw ("JUDGE_MODEL_MISMATCH: expected=$Model got='$respModel' (station=$Station · base=$base) " +
               "=> 引擎实际服务的模型与判官 id 不一致（fail-closed，O-203）")
    }
    return [string]$obj.choices[0].message.content
}

function Invoke-Judge {
    # dispatch judge call by JUDGE_TABLE type -> raw judge reply text.
    # D7-P3-1 / O-190: -TrimProfile（入，只读配置文本/hash）+ -Facts（出，transport/trimmed/profile_sha256/trim_error）
    param([hashtable]$judge, [string]$prompt, [int]$timeoutS,
          [hashtable]$TrimProfile = $null, [hashtable]$Facts = $null)
    if ($Facts) { $Facts['transport'] = [string]$judge['type'] }
    switch ($judge['type']) {
        'egress' {
            $hostName = if ($judge['station']) { (Get-TargetHost $judge['station']) } else { (Get-TargetHost 'B') }
            $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($prompt))
            $cfgB64 = ''
            if ($TrimProfile -and $TrimProfile['text']) {
                $cfgB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]$TrimProfile['text']))
            }
            $body = @"
set -eu
D=`$(mktemp -d)
trap 'rm -rf "`$D"' EXIT
printf '%s' "$b64" | base64 -d > "`$D/judge-in.txt"
if [ -n "$cfgB64" ]; then printf '%s' "$cfgB64" | base64 -d > "`$D/opencode.json"; export OPENCODE_CONFIG="`$D/opencode.json"; fi
cd "`$D"
# ★ O-205（2027-01-02）：--standalone 必须带 —— 不带时 opencode run 走后台 serve --service，服务不采纳
#   OPENCODE_CONFIG（trim deny-all 不生效，判官以 build 全工具面运行）；--standalone 下 trim 生效（U-6 实测）。
#   timeout -k 10 杀进程组（含 standalone 起的子进程）；trap ... EXIT 清临时目录（含超时/失败路）。
timeout -k 10 $timeoutS opencode run --standalone -m "$($judge['id'])" < "`$D/judge-in.txt" > "`$D/judge-out.txt" 2>&1
echo "REVIEW_B64_START"
base64 -w0 "`$D/judge-out.txt" 2>/dev/null || base64 "`$D/judge-out.txt"
echo ""
echo "REVIEW_B64_END"
"@
            $cap = Invoke-RemoteCapture -HostName $hostName -ScriptBody $body -LocalName "agent-cli-review.sh"
            $b = Get-MarkerValue -text $cap -start 'REVIEW_B64_START' -end 'REVIEW_B64_END'
            if ($b) {
                if ($Facts -and $TrimProfile) {
                    $Facts['trimmed'] = 'true'; $Facts['profile_sha256'] = [string]$TrimProfile['sha256']
                }
                try { return ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b))) }
                catch { return $cap }
            }
            return $cap
        }
        'local' {
            $exe = Get-MainOpenCode
            if (-not $exe) {
                throw "JUDGE_UNREADY: source 5 (main opencode CLI) not installed - run: npm i -g opencode-ai, then: opencode auth login"
            }
            $m = $env:REVIEW_MAIN_MODEL
            # ★ 2027-01-02: 主控 opencode `local` provider 已指回 A 站 halogen Qwen（隧道 18083 → 192.168.10.33:8080）；
            #   `strixfold/dsv41`（18084，StrixFold 1214）留给需要 dsv41 的任务，judge 默认不再占用它。
            #   可用 `REVIEW_MAIN_MODEL` 覆盖（需主控 opencode.jsonc 中存在对应 provider/model）。
            if (-not $m) { $m = 'local/qwen3.8-flash-next' }
            # ★ RULE-5 复审 finding#12（2026-12-12）：临时目录创建/配置写入**纳入 try** ——
            #   此前在 try 外，失败即泄漏 $td 且不走失败路（无 trim_error 记因）。
            # ★ O-205（2027-01-02）：判官隔离三处修正（D7-P3-1/O-190 的 trim 在服务模式不生效 + 无超时）——
            #   ① `--standalone`：`opencode run` 不带它时走后台 `opencode serve --service`，服务不采纳
            #      OPENCODE_CONFIG ⇒ deny-all trim 形同虚设、判官以 build 全工具面运行（O-204 U-6 实测；
            #      服务模式 `debug agents` build 规则 7 条无 deny-all，`--standalone` 下含 deny-all）。
            #   ② 超时清理：原先 local 分支对 `$timeoutS` 无消费（只有 egress 用 `timeout -k 10`）⇒ 判官
            #      工具循环可无限挂（实测 dsv41 判官 639 次工具调用/37.5min；客户端断开后服务端会话仍在跑）。
            #      改为 Start-Process + WaitForExit($timeoutMs) + 超时 taskkill /T /F 进程树（--standalone 下
            #      无服务端残留会话），临时目录仍由 finally 删除。
            #   ③ 文件重定向 stdin/stdout/stderr（judge-in.txt 原字节 → stdin；judge-out.txt ← stdout；judge.err
            #      ← stderr）：不再走 PS 管道 native 调用 ⇒ O-199 的 EAP=Stop 陷阱与 PS 5.1 管道编码坑
            #      （2027-01-01 dsv41 乱码 prompt 事故）一并消失；stdout 用 `-Encoding UTF8` 读回。
            $td = Join-Path $env:TEMP ("agent-judge-" + [guid]::NewGuid().ToString('N'))
            $oldCfg = $env:OPENCODE_CONFIG
            try {
                New-Item -ItemType Directory -Path $td -Force | Out-Null
                $cfgPath = Join-Path $td 'opencode.json'
                if ($TrimProfile -and $TrimProfile['text']) {
                    [IO.File]::WriteAllText($cfgPath, [string]$TrimProfile['text'], (New-Object System.Text.UTF8Encoding $false))
                }
                if (Test-Path -LiteralPath $cfgPath) { $env:OPENCODE_CONFIG = $cfgPath }
                $tf = Join-Path $td 'judge-in.txt'
                [System.IO.File]::WriteAllText($tf, $prompt, (New-Object System.Text.UTF8Encoding $false))
                $outPath = Join-Path $td 'judge-out.txt'
                $errPath = Join-Path $td 'judge.err'
                # 真可执行体：npm shim `opencode.ps1` → node_modules\@opencode\cli\bin\opencode.exe（实测布局）；
                # 找不到真 exe ⇒ 回退 powershell -File 跑 shim（仍走 Start-Process，超时语义不变）。
                $runExe = $exe
                $runArgs = @('run', '--standalone', '-m', $m)
                if ($exe -match '\.ps1$') {
                    $realExe = Join-Path (Split-Path -Parent $exe) 'node_modules\@opencode\cli\bin\opencode.exe'
                    if (Test-Path -LiteralPath $realExe) { $runExe = $realExe }
                    else { $runExe = 'powershell.exe'; $runArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $exe) + $runArgs }
                }
                $argStr = (($runArgs | ForEach-Object { if ([string]$_ -match '\s') { '"' + ([string]$_ -replace '"', '\"') + '"' } else { [string]$_ } }) -join ' ')
                $timeoutMs = if ($timeoutS -gt 0) { $timeoutS * 1000 } else { 600 * 1000 }
                $proc = Start-Process -FilePath $runExe -ArgumentList $argStr -WorkingDirectory $td `
                    -RedirectStandardInput $tf -RedirectStandardOutput $outPath -RedirectStandardError $errPath `
                    -WindowStyle Hidden -PassThru
                if (-not $proc.WaitForExit($timeoutMs)) {
                    # 超时：杀进程树（含 opencode 子进程）；返回不可解析文本（与 egress timeout 同语义，走既有 JSON 重试/失败路）
                    try {
                        Start-Process -FilePath 'taskkill.exe' -ArgumentList @('/PID', [string]$proc.Id, '/T', '/F') `
                            -WindowStyle Hidden -Wait -ErrorAction SilentlyContinue | Out-Null
                    } catch { }
                    try { [void]$proc.WaitForExit(5000) } catch { }
                    if ($Facts) { $Facts['trim_error'] = 'local-timeout' }
                    return ("JUDGE_LOCAL_TIMEOUT: opencode run --standalone 超过 $([int]($timeoutMs / 1000))s 未返回（已 taskkill /T /F 进程树）")
                }
                $raw = ''
                if (Test-Path -LiteralPath $outPath) {
                    $raw = [string](Get-Content -Raw -Encoding UTF8 -Path $outPath)
                }
                if ([string]::IsNullOrWhiteSpace($raw)) {
                    # stdout 空（异常退出）⇒ 回传 stderr 摘要（仍不可解析 ⇒ 触发既有重试/失败路），避免静默空串
                    $errTxt = ''
                    if (Test-Path -LiteralPath $errPath) { $errTxt = [string](Get-Content -Raw -Encoding UTF8 -Path $errPath) }
                    if (-not [string]::IsNullOrWhiteSpace($errTxt)) {
                        return ("JUDGE_LOCAL_FAIL: " + $errTxt.Trim())
                    }
                }
                if ($Facts -and $TrimProfile) {
                    $Facts['trimmed'] = 'true'; $Facts['profile_sha256'] = [string]$TrimProfile['sha256']
                }
                return ($raw.Trim())
            }
            catch {
                if ($Facts) { $Facts['trimmed'] = 'false'; $Facts['trim_error'] = 'local-trim-fail' }
                return ("JUDGE_LOCAL_FAIL: " + $_.Exception.Message)
            }
            finally {
                $env:OPENCODE_CONFIG = $oldCfg
                Remove-Item $td -Recurse -Force -ErrorAction SilentlyContinue | Out-Null
            }
        }
        'http-local' {
            # source ③ rpc / ④ m27: OpenAI-compatible **站上本地引擎**。
            # ★★ O-151（2026-10-07）：**常规路径 = 站上直发**（见 `Invoke-JudgeHttpOnStation`）——
            #   把"手工 SSH 隧道 + 手设 REVIEW_HTTP_BASE"这两个**人工步骤**从默认路径里拿掉。
            # ★ **站号取自 `$judge['station']`** —— 该字段**此前声明了、但 `http-local` 从没读过**
            #   （只看 env）⇒ 与 W1a「`compliance` 声明了没人读 = **假防线**」**同族**；本刀把它接成**承重值**。
            #   ⚠ 由此**新增**一条义务：`station` 的值现在**决定**打到哪一站（改表 = 改行为）。
            # ★ **兼容（纯增量）**：`REVIEW_HTTP_BASE` **仍然优先** —— 给了 env 就走**主控侧 HTTP**
            #   （既有行为**一字不动**，隧道派仍可用）；只有**未给 env** 时才走站上直发
            #   （★ 此前这一路是**直接 throw `JUDGE_UNREADY`**）⇒ **既有调用方零影响**。
            # ⚠ **fail-closed**：`station` 缺 ⇒ **throw**（**不猜站** —— 猜站会把"打错站"变成静默错误）。
            $mt = if ($judge['maxtokens']) { $judge['maxtokens'] } else { 8000 }
            if ($env:REVIEW_HTTP_BASE) {
                Write-Host ("REVIEW_JUDGE_ROUTE: judge=" + $judge['id'] + " via=env base=" + $env:REVIEW_HTTP_BASE +
                            " ⇒ 主控侧 HTTP（隧道派；**不是**站上直发）")
                return (Invoke-JudgeHttp -base $env:REVIEW_HTTP_BASE -key $env:REVIEW_HTTP_KEY `
                    -model $($judge['id']) -prompt $prompt -timeoutS $timeoutS -maxTokens $mt `
                    -ExpectedModel $($judge['id']))
            }
            $st = [string]$judge['station']
            if (-not $st) {
                throw ("JUDGE_UNREADY: local judge '" + $judge['id'] + "' 未声明 station ⇒ 不能站上直发（不猜站）；" +
                       "请补 JUDGE_TABLE.station，或显式给 REVIEW_HTTP_BASE")
            }
            Write-Host ("REVIEW_JUDGE_ROUTE: judge=" + $judge['id'] + " via=station-local station=" + $st +
                        " base=" + $Script:STATION_ENGINE_BASE)
            return (Invoke-JudgeHttpOnStation -Station $st -Model $($judge['id']) -Prompt $prompt `
                -TimeoutS $timeoutS -MaxTokens $mt)
        }
        'http' {
            if (-not $env:REVIEW_COMMERCIAL_BASE -or -not $env:REVIEW_COMMERCIAL_MODEL) {
                throw "JUDGE_UNREADY: commercial judge (source 1) not injected - set REVIEW_COMMERCIAL_BASE/KEY/MODEL (O-16 open item)"
            }
            $m = $env:REVIEW_COMMERCIAL_MODEL
            $mt = if ($judge['maxtokens']) { $judge['maxtokens'] } else { 2500 }
            return (Invoke-JudgeHttp -base $env:REVIEW_COMMERCIAL_BASE -key $env:REVIEW_COMMERCIAL_KEY `
                -model $m -prompt $prompt -timeoutS $timeoutS -maxTokens $mt)
        }
        default { throw "JUDGE_UNKNOWN_TYPE: $($judge['type'])" }
    }
}

function Invoke-JudgeOnce {
    # ── D7-P3-2（2026-12-13）：**单判官的调用闭环**（3 次调用重试 + 1 次 JSON 重试）──────
    # 为什么抽出来：多判官（Council）要**逐判官**跑同一套重试语义 —— 若在循环里复制一遍，
    #   "重试上限 3 + JSON 重试 1" 会冒出第二个定义点（本仓头号失败形态；O-46 的注释漂移即同族）。
    # ★ 行为与抽前的内联代码（L6908-6936）**逐字一致** ⇒ 单判官路径由既有夹具 + 真跑对照兜底。
    # 返回 `facts` 由调用方消费（`Get-JudgeCapability` 读 transport/trimmed/profile_sha256）。
    param([hashtable]$Judge, [string]$Prompt, [int]$TimeoutS, [hashtable]$TrimProfile = $null)
    $t0 = [DateTime]::UtcNow
    $raw = $null; $callCode = 0; $callError = ''; $retries = 0
    $facts = @{}
    # G3: retry<=3 (theneuralbase: timeout+health+fast-degrade on a retry budget)
    for ($try = 1; $try -le 3; $try++) {
        try { $raw = Invoke-Judge -judge $Judge -prompt $Prompt -timeoutS $TimeoutS -TrimProfile $TrimProfile -Facts $facts; break }
        catch {
            $facts['trimmed'] = 'unknown'
            $callError = $_.Exception.Message
            Write-Host "JUDGE_CALL_FAIL(attempt $try/3): $callError"
            if ($callError -like 'NETFAIL*') { $callCode = 5 }
            elseif ($callError -match 'timed out|timeout') { $callCode = 6 }
            else { $callCode = 7 }
            if ($try -lt 3) { Start-Sleep -Seconds 3; $retries++ }   # brief backoff then retry (or JSON retry below)
        }
    }
    # JSON retry: if reply came back but unparseable, one more attempt
    if ($callCode -eq 0 -and -not (ConvertFrom-JudgeOutput -raw $raw)) {
        Write-Host "JUDGE_JSON_RETRY: unparseable reply, retrying once"
        Start-Sleep -Seconds 3
        try { $raw = Invoke-Judge -judge $Judge -prompt $Prompt -timeoutS $TimeoutS -TrimProfile $TrimProfile -Facts $facts; $retries++ }
        catch {
            $facts['trimmed'] = 'unknown'
            $callError = $_.Exception.Message
            if ($callError -like 'NETFAIL*') { $callCode = 5 }
            elseif ($callError -match 'timed out|timeout') { $callCode = 6 }
            else { $callCode = 7 }
        }
    }
    $elapsed = [int]([DateTime]::UtcNow - $t0).TotalSeconds
    return @{ raw = $raw; call_code = $callCode; retries = $retries; elapsed_s = $elapsed
              error = $callError; facts = $facts }
}

function Resolve-L1Gate {
    # ── D7-P2-1（2026-09-26）：**机械门先行 —— L1 全绿才允许进 L2** ──────────────────────
    # L1 = **机械面**（`accept:` 金标 + 判据）；L2 = **语义复核**（`Invoke-Review` 的 judge）。
    # 为什么需要有这条判据：此前 `Invoke-Review` **只看产物、完全不读 run 记录** ⇒ 一个
    #   "accept 红 / 根本没跑"的 run 也能被 judge 打出一个语义结论，并与机械面**并列呈现**
    #   ⇒ 读的人分不清"这个结论有没有机械面支撑"（= 把两件事说成一件）。
    # ★ 判定是**纯函数**（只吃已解析的 run 记录对象）⇒ 可离线单测，不需要真派发。
    # ⚠ **fail-closed**：记录缺失 / `status` 读不出 / `accept.passed` 读不出 ⇒ `unknown` ⇒ **拒**
    #   （与 O-22「stale meta = verdict unknown ⇒ 不信任旧值」同纪律：**读不到 ≠ 已通过**）。
    # ⚠ **显式通道 `-AllowRed`**：放行**不改 verdict**（仍是 `red`）⇒ 调用方必须把事实写进产物，
    #   结论永远带着"L1 是红的"这一标签。**降级 ≠ 隐藏**。
    param(
        [object]$Record,
        [switch]$AllowRed
    )
    $facts = [ordered]@{ status = ''; exit_code = $null; accept_passed = $null;
                         golden_active = $false; golden_passed = $null }
    $unknown = ''
    if ($null -eq $Record) {
        $unknown = 'NO_RECORD'
    } else {
        $facts.status = [string]$Record.status
        $facts.exit_code = $Record.exit_code
        if ($null -ne $Record.accept) { $facts.accept_passed = $Record.accept.passed }
        if ($null -ne $Record.accept_golden) {
            $facts.golden_active = $true
            $facts.golden_passed = $Record.accept_golden.passed
        }
        if (-not $facts.status) { $unknown = 'NO_STATUS' }
        elseif ($null -eq $facts.accept_passed) { $unknown = 'NO_ACCEPT_VERDICT' }
    }
    if ($unknown) { return @{ ok = $false; verdict = 'unknown'; reason = $unknown; facts = $facts } }
    $red = @()
    if ($facts.status -ne 'completed') { $red += "status=$($facts.status)" }
    if (-not $facts.accept_passed) { $red += 'accept=FAIL' }
    # 金标**未启用**（键缺）时**不参与**判定 —— 否则会把"没这道门"读成"这道门红了"（假红）。
    if ($facts.golden_active -and -not $facts.golden_passed) { $red += 'golden=FAIL' }
    if ($red.Count -eq 0) { return @{ ok = $true; verdict = 'green'; reason = ''; facts = $facts } }
    return @{ ok = [bool]$AllowRed; verdict = 'red'; reason = ($red -join ' · '); facts = $facts }
}

function Test-FindingShape {
    # ── D7-P2-2（2026-09-26）：**结论契约**的单条意见校验（纯函数）──────────────
    # 契约本体见 `spec/d6-agent-standard/D7-PROTOCOL-CONCLUSION-CONTRACT.md`。
    # ★ 为什么 `agreement` **必须缺席**：它是**综合阶段**（多判官对齐后）算出来的；
    #   判官自报分类 = **自证**（本仓禁止）⇒ 见到就拒（`AGREEMENT_SELF_REPORTED`）。
    # ★ `hit`（bool）= 该锚点**是否达标**（与既有 rubric 的 `evidence[].hit` 同义，不新造语义）
    #   —— 有它才使"**同一锚点、两个判官结论相反**"可判（= `disagreement`）。
    param([object]$Finding)
    $r = @()
    if ($null -eq $Finding) { return @{ ok = $false; reasons = @('EMPTY_FINDING') } }
    if ([string]::IsNullOrWhiteSpace([string]$Finding.statement)) { $r += 'NO_STATEMENT' }
    if ([string]::IsNullOrWhiteSpace([string]$Finding.path)) { $r += 'NO_PATH' }
    $lr = [string]$Finding.line_range
    # 形态：`L<起>` / `L<起>-L<止>` / `L<起>-`（起点必须有；**不读文件核对行数** —— 见契约 §未实测登记 4）
    if (-not $lr -or $lr -notmatch '^L\d+(-(L\d+)?)?$') { $r += "BAD_LINE_RANGE[$lr]" }
    if ($null -eq $Finding.hit -or $Finding.hit -isnot [bool]) { $r += 'HIT_NOT_BOOL' }
    $pr = $Finding.priority
    if ($null -eq $pr -or ($pr -isnot [int] -and $pr -isnot [long])) { $r += 'PRIORITY_NOT_INT' }
    elseif ([int64]$pr -lt 0) { $r += "PRIORITY_NEGATIVE[$pr]" }
    $cf = $Finding.confidence
    if ($null -eq $cf -or ($cf -isnot [double] -and $cf -isnot [int] -and $cf -isnot [decimal] -and $cf -isnot [single])) {
        $r += 'CONFIDENCE_NOT_NUMBER'
    } else {
        $c = [double]$cf
        # ⚠ `[bool]$true` 在 PS 里能转成 1.0 ⇒ 必须在**类型**上就拒（上面那条），这里再挡越界。
        if ($c -lt 0.0 -or $c -gt 1.0) { $r += "CONFIDENCE_OUT_OF_RANGE[$c]" }
    }
    if ($null -ne $Finding.agreement) { $r += 'AGREEMENT_SELF_REPORTED' }
    return @{ ok = ($r.Count -eq 0); reasons = $r }
}

function Test-ConclusionContract {
    # ── D7-P2-2：整体校验（受限判定枚举 + 逐条 findings）────────────────────
    # ★ **`findings` 允许为空**（没什么可说的合法情形）—— 但"空"必须被**显式报出来**，
    #   见 `Merge-JudgeFindings` 的规模字段（`0/0` 读成"没问题"是本仓已登记的假绿形态）。
    param([string]$Verdict, [object]$Findings)
    $r = @()
    $enum = @('accept', 'revise', 'reject', 'uncertain')
    if ($enum -notcontains ([string]$Verdict)) { $r += "BAD_VERDICT[$Verdict]" }
    $arr = @($Findings)
    $bad = @()
    for ($i = 0; $i -lt $arr.Count; $i++) {
        $one = Test-FindingShape -Finding $arr[$i]
        if (-not $one['ok']) { $bad += ("#{0}:{1}" -f $i, ($one['reasons'] -join ',')) }
    }
    if ($bad.Count -gt 0) { $r += ("BAD_FINDINGS[" + ($bad -join ' | ') + "]") }
    return @{ ok = ($r.Count -eq 0); reasons = $r; count = $arr.Count }
}

function Get-AnchorKey {
    # ── D7-CC #7（2026-10-04 落 · 原为 `O-123` 取证登记）：锚点的**唯一定义点** ──────────
    # 契约 §3 要求以 `path` + `line_range`（**归一化后**、不含 `statement`）对齐成"锚点"；
    # 而 2026-09-30 取证发现【全仓归一化函数 = 0 个】、`Merge-JudgeFindings` **只做了 `.Trim()`**
    #   ⇒ 同一处意见（`./x` vs `x`、`a\b` vs `a/b`、大小写不同）**各自成为不同锚点** ⇒
    #      `consensus` **静默失效**、三分类退化为全 `unique`（★ "静默" = 本仓最防形态）。
    # ★★ 故把归一化收成**一个纯函数**（同 `O-143` 的教训：判据的两半必须**同一处定义**）。
    #
    # 归一化规则（**契约 §3 就地写明 = 本函数的规格**）：
    #   path : ① `\` → `/` ② 去前导 `./`（可多重）③ 折叠连续 `/` ④ 去尾 `/` ⑤ **转小写**
    #          ⚠ ⑤ 的取舍（如实登记）：**仅大小写不同的路径会被并成一个锚点** —— 对"**对齐意见**"
    #            这个用途是对的（契约把"大小写不一致"列为裂锚点的原因）；若将来要判"是不是同一个
    #            文件"，那不是本函数的职责（**不是**存在性检查）。
    #   line_range : 去空白 + 大写 `L`；`L6-L6` ⇒ `L6`（**同行集** = 同位置）
    #   ⚠ **射程（未做，如实）**：**绝对路径**归一化需 `runDir`，而本函数**不吃**该输入
    #     ⇒ 绝对路径与相对路径**仍会裂**（残留见契约 §未实测登记 7）。
    param([object]$Path, [object]$LineRange)
    $p = [string]$Path
    $p = $p -replace '\\', '/'
    while ($p.StartsWith('./')) { $p = $p.Substring(2) }
    $p = $p -replace '/{2,}', '/'
    $p = $p.TrimEnd('/')
    $p = $p.ToLowerInvariant()
    $lr = ([string]$LineRange).Trim().ToUpperInvariant()
    $mm = [regex]::Match($lr, '^L(\d+)-L(\d+)$')
    if ($mm.Success -and $mm.Groups[1].Value -eq $mm.Groups[2].Value) {
        $lr = ('L{0}' -f $mm.Groups[1].Value)
    }
    return ("{0}|{1}" -f $p, $lr)
}

function Merge-JudgeFindings {
    # ── D7-P2-2：**综合阶段**（N 判官 ⇒ consensus / disagreement / unique）────
    # 依据 = Council Mode（合并稿 §406）：**显式分类**而非多数投票。
    # ★★ **锚点 = `path` + `line_range`**（**不含 `statement`**）——
    #   措辞在不同判官间必然不同，用措辞做键会让"共识"**几乎永不出现**（那会把分类变成噪声）。
    #   位置是客观的，措辞不是 ⇒ 用位置对齐。
    # ⚠⚠ **两条硬纪律**（契约 §3）：① 单判官 ⇒ **只可能是 unique**，且**必须**同时报 `judges=1`；
    #   ② 空 findings ⇒ `consensus` 必须为空（`0/0` 不许读成"没问题"）。
    param([object]$Verdicts)
    $judges = @($Verdicts)
    $nj = 0
    foreach ($j in $judges) { if ($null -ne $j) { $nj++ } }
    $map = @{}     # anchor -> @{ hits = @(); statements = @(); sample = <finding> }
    $opinions = 0
    foreach ($j in $judges) {
        if ($null -eq $j) { continue }
        foreach ($f in @($j.findings)) {
            if ($null -eq $f) { continue }
            $opinions++
            # ⚠ 2026-10-04（D7-CC #7）：键**必须**走 `Get-AnchorKey`（归一化的唯一定义点）——
            #   旧实现只做 `.Trim()` ⇒ 变体写法裂成多锚点 ⇒ consensus 静默失效。
            $key = Get-AnchorKey -Path $f.path -LineRange $f.line_range
            if (-not $map.ContainsKey($key)) {
                $map[$key] = @{ hits = @(); statements = @(); sample = $f }
            }
            $map[$key]['hits'] += , ([bool]$f.hit)
            $map[$key]['statements'] += , ([string]$f.statement)
        }
    }
    $out = @()
    foreach ($k in ($map.Keys | Sort-Object)) {
        $e = $map[$k]
        $hits = @($e['hits'])
        $n = $hits.Count
        $agree = if ($n -le 1) { 'unique' } elseif (($hits | Select-Object -Unique).Count -gt 1) { 'disagreement' } else { 'consensus' }
        $f = $e['sample']
        $out += [ordered]@{
            anchor = $k
            agreement = $agree
            judges = $n                 # 提到该锚点的**判官数**（不是总判官数）
            hit = $hits[0]
            priority = $f.priority
            confidence = $f.confidence
            statement = ([string]$f.statement)
        }
    }
    return [ordered]@{
        judges = $nj                    # ★ 输入规模**显式报出**（单判官时分类只能是 unique）
        opinions = $opinions
        # ★★ D7-CC #6（2026-10-04 部分处置）：**锚点数** —— 让"两判官落在**不同锚点**"这件事
        #   在产物里**直接可见**（旧输出要人从 `findings[]` 反推：两行各 `judges=1`）。
        #   它**不含任何语义断言**、不设阈值 ⇒ 不是"识别跨锚点冲突"，只是把该盲区变成**可数**：
        #   `judges=2 / opinions=2 / anchors=2` ⇒ 【共识结构性不可能】，而不是"两个孤例"。
        #   ⚠ 真识别（判"两条意见是否同一事实"）需**语义**判断 ⇒ 见契约 §未实测登记 6（未做，须先裁路径）。
        anchors = @($out).Count
        findings = @($out)
    }
}

function Resolve-CouncilOutcome {
    # ── D7-P3-2（2026-12-13）：**Council 结果三态判定**（纯函数）──────────────────
    # 判什么：`planned`（用户意图的判官数）与每判官 `status` 对照 ⇒ `all` / `partial` / `none`。
    # ★★ 硬纪律（契约 §3 的 N 版对称条款）：`succeeded` = **实际解析成功**的判官数；
    #   `merged.judges` 永远取它 —— 绝不写成 `planned`（"2 个里 1 个失败"不许读成"一致通过"）。
    # status 封闭枚举：`ok`（解析成功）/ `unparseable` / `call_failed` / `gate_rejected`（未参与调用）。
    # ⚠ `gate_rejected` 不计入 `failed` 的"调用失败"语义，但仍列入 `failed`（本轮未贡献判断）。
    param([int]$Planned, [object]$Judges)
    $arr = @(@($Judges) | Where-Object { $null -ne $_ })
    $ok = @($arr | Where-Object { [string]$_['status'] -eq 'ok' })
    $failed = @($arr | Where-Object { [string]$_['status'] -ne 'ok' } | ForEach-Object { [string]$_['alias'] })
    $mode = if ($ok.Count -eq 0) { 'none' } elseif ($failed.Count -eq 0) { 'all' } else { 'partial' }
    return @{
        planned = $Planned
        declared = $arr.Count
        succeeded = $ok.Count
        failed = $failed
        mode = $mode
        partial = ($mode -eq 'partial')
    }
}

function ConvertTo-JudgeRunEntry {
    # ── D7-P3-2（2026-12-13）：`review.json.judges[]` 的**单条投影**（唯一形状定义点）──────
    # 为什么抽：失败路与成功路都要落这一段 —— 两处各写一遍 = 同一 schema 两个定义点。
    # ⚠ `gate_rejected` 条目（未参与调用）缺 verdict/contract_* 键 ⇒ 默认值（空串/0/false），
    #   由 `status` 自证"没跑"，**不假装**它跑过。
    param([object]$Run)
    return [ordered]@{
        alias = [string]$Run['alias']
        id = [string]$Run['id']
        status = [string]$Run['status']
        verdict = [string]$Run['verdict']
        findings_count = [int]$Run['findings_count']
        contract_ok = [bool]$Run['contract_ok']
        contract_reasons = @($Run['contract_reasons'])
        call_code = [int]$Run['call_code']
        retries = [int]$Run['retries']
        elapsed_s = [int]$Run['elapsed_s']
        capability = $Run['capability']
        snapshot_status = [string]$Run['snapshot_status']
        loaded_match = [string]$Run['loaded_match']
    }
}

function Resolve-SelfReviewGuard {
    # ── D7-P3-1（2026-09-26）：**不得自审**（权限模型四要素之一）─────────────────────────
    # 判什么：**产出者与判官不能是同一个模型** —— "让写它的模型审它" 等于**没有审**
    #   （Courtroom-MAD 的实测："homogeneous agents cannot reliably improve over majority voting"）。
    # ★★ **站上只做【粗判】：归一后同名 ⇒ 自审**。**族级细判不在站上** ——
    #   因为**族表（`inventory/model-families.yaml`）在本仓、不在站上** ⇒ 站上**不假装能判族**；
    #   族级判定由本仓消费者 `ops/agent_pair_audit.py` 承担（J-1/J-2）⇒ **两层，各在其位**。
    # ⚠ **fail-closed**：producer 的 model 读不出 ⇒ **拒**（"读不到 ≠ 不同" ⇒ 不许默认放行）。
    # ⚠ 显式通道 `--allow-self-review`：放行**不改 verdict**（仍是 `self`/`unknown`），且**留痕**。
    param(
        [string]$ProducerModel,
        [string]$JudgeId,
        [string]$JudgeAlias,
        [switch]$Allow
    )
    # 归一：与 Python 侧 `rpc_check.normalize_model_id` **同规则**（取末段 → 去 `:xxx` 尾参）
    #   ⚠ 顺序不能反：`station:A/vendor/model:free` 里的 `:` **在前缀中间**（本批实测踩过）。
    $key = {
        param($s)
        $t = [string]$s
        if (-not $t) { return '' }
        $t = ($t -split '/')[-1]
        $t = ($t -split ':')[0]
        return $t.Trim().ToLower()
    }
    $pk = & $key $ProducerModel
    $jk = & $key $JudgeId
    $facts = [ordered]@{ producer_model = [string]$ProducerModel; producer_key = $pk
                         judge_id = [string]$JudgeId; judge_alias = [string]$JudgeAlias; judge_key = $jk }
    if (-not $pk) {
        return @{ ok = [bool]$Allow; verdict = 'unknown'; reason = 'producer 的 model 读不出（run 记录缺 model）'; facts = $facts }
    }
    if (-not $jk) {
        return @{ ok = $false; verdict = 'unknown'; reason = 'judge 的 id 读不出'; facts = $facts }
    }
    if ($pk -eq $jk) {
        return @{ ok = [bool]$Allow; verdict = 'self';
                  reason = "产出者与判官**归一后同名**（$pk）⇒ **自己审自己**"; facts = $facts }
    }
    return @{ ok = $true; verdict = 'ok'; reason = ''; facts = $facts }
}

function Select-Reviewer {
    # ── D7-P3-2（2026-09-26）：**编排层最小可用形态 —— 谁审谁**（自动避让，而非只拒）──────
    # 为什么需要它：`D7-P3-1` 的"不得自审"门会把**同名**判官**拒**掉；但"拒"只是说明
    #   "这一次没审成"，**没有解决"该谁审"** —— 实测 `review` 覆盖率 **2/246**，其中一部分
    #   正是"默认判官可能与产出者同名/同档 ⇒ 干脆没审"。⇒ 编排层的第一件事 = **自动选一个能审的**。
    # ★★ 站上只做**粗筛**（归一不同名 + **跨传输档优先**）；**族级细判在本仓**
    #   （`ops/agent_pair_audit.py` 的 J-1/J-2）—— 族表不在站上 ⇒ **不假装能判族**（同 `D7-P3-1`）。
    # ★ **跨传输档优先的理由**（信息独立的下界）：本机档 vs 出网档 = **不同的权重来源**，
    #   比"同档换个名字"更接近"信息独立"（J-2 要的是输入独立，传输档不同是**必要条件**之一）。
    # ⚠ **fail-closed**：一个候选都选不出 ⇒ `ok=false` + 理由（**不默认放行**）。
    param(
        [string]$ProducerModel,
        [object]$Table,               # $Script:JUDGE_TABLE
        [string]$PreferAlias,         # 原选中（命令行/卡面/默认）的 alias
        [string]$Sensitivity,         # 用于沿用既有的 compliance 语义（此处只记，不判）
        # ── D7-P3-2（2026-12-13）：**多判官**（Council）—— 默认 1 ⇒ 返回值与旧版逐键兼容 ──
        #   Count>1 时额外返回 `picked`（前 N 个候选，已按归一 id 去重）与 `short`
        #   （候选不足 N 时如实报 true，**不**用重复 alias 凑数）。
        #   ★ 去重按**归一 id**（复用本函数既有的 `$key`）：`ultra`/`free-1m` 同 id
        #     ⇒ 只保留排序靠前者 —— 同一模型审两次**不是**两个判官（契约 §3 同源纪律）。
        #   ⚠ 族级去重**不在本层**（族表不在站上，同 `D7-P3-1` 边界）。
        [int]$Count = 1
    )
    if ($Count -lt 1) { $Count = 1 }
    $key = {
        param($s)
        $t = [string]$s
        if (-not $t) { return '' }
        ($t -split '/')[-1] -split ':' | Select-Object -First 1 | ForEach-Object { $_.Trim().ToLower() }
    }
    $pk = & $key $ProducerModel
    $prodEgress = $false
    $prodIsEgress = ($ProducerModel -match '^(openrouter|station:)')
    $rejected = @(); $cands = @()
    foreach ($al in @($Table.Keys)) {
        $j = $Table[$al]
        $jk = & $key ([string]$j['id'])
        if (-not $jk) { $rejected += "$al(judge id 读不出)"; continue }
        # ★ O-203（2026-12-17）：表内 `selectable=false` ⇒ 不进候选池（显式 `-Model` 不受影响；
        #   调用期由 Test-JudgeResponseModelMatch 兜底 fail-closed，防引擎忽略 model 字段而冒名）。
        if ($j.ContainsKey('selectable') -and -not [bool]$j['selectable']) {
            $rejected += "$al(表内标记 selectable=false)"; continue
        }
        if ($pk -and $jk -eq $pk) { $rejected += "$al(与产出者同名)"; continue }
        $je = [bool]$j['egress']
        # ── D7-P3-2（2026-12-13）：**敏感度参与候选筛选**（此前 `-Sensitivity` 只记不判）──────
        # 为什么必须现在改（实测暴露的**既有缺陷**）：
        #   ① 单判官避让步（2026-09-26）在"先换后拒"里换成新判官后**只重过自审门**（`sg2`），
        #      **没有重过敏感度门** ⇒ `local-only` 卡可能被换到**出网判官**上（换=绕过硬门）。
        #   ② 多判官候选池若含必然被门的判官 ⇒ 逐判官剔除后可能全空 ⇒ 无谓 fail-closed。
        # ⇒ 候选池本身必须只含"档位允许"的判官；`compliance` 缺失 ⇒ 拒（同 `Get-JudgeComplianceReject` 的 fail-closed）。
        if ($Sensitivity) {
            $mis = Get-SensitivityBackendReject -sensitivity $Sensitivity -backendEgress $je
            if (-not $mis) { $mis = Get-JudgeComplianceReject -judge $j -sensitivity $Sensitivity }
            if ($mis) { $rejected += "$al(档位不合规: $mis)"; continue }
        }
        # 跨档加分：producer 是出网档 ⇒ 优选本机判官；producer 是本机 ⇒ 优选出网判官
        $crossTier = ($prodIsEgress -and -not $je) -or ((-not $prodIsEgress) -and $je)
        $bk = ([string]$j['backend']).Trim().ToLower()
        if (-not $bk) { $bk = $jk }
        $cands += [pscustomobject]@{ alias = $al; id = [string]$j['id']; egress = $je
                                     cross_tier = $crossTier; prefer = ($al -eq $PreferAlias); backend = $bk }
    }
    if ($cands.Count -eq 0) {
        return @{ ok = $false; alias = ''; id = '';
                  reason = ("无可选判官（全部被排除: " + ($rejected -join ' · ') + ")"); rejected = $rejected }
    }
    # 排序：① 原选中的优先（尊重人/卡的显式选择）· ② 跨档优先 · ③ alias 稳定序（可复现）
    $sorted = @($cands | Sort-Object @{Expression={-1 * [int]$_.prefer}},
                                       @{Expression={-1 * [int]$_.cross_tier}},
                                       @{Expression={$_.alias}})
    # D7-P3-2：**归一 id 去重**（保持排序序）—— 同 id 的第二个 alias 不得当成第二票
    # ★ 2026-12-17（O-197）：**同后端去重** —— 条目可声明 `backend`（同后端标识）；同 backend 的第二个 alias
    #   同样不得当成第二票（`main` 与 `flash-next` 都指 C 站 halogen `qwen3.8-flash-next`，id 串不同 ⇒
    #   归一 id 拦不住）。未声明 backend 的条目回退按归一 id（既有行为不变）。
    $seen = @{}; $uniq = @()
    foreach ($c in $sorted) {
        $dk = if ($c.backend) { [string]$c.backend } else { & $key ([string]$c.id) }
        if ($dk -and $seen.ContainsKey($dk)) { continue }
        if ($dk) { $seen[$dk] = $true }
        $uniq += $c
    }
    $picks = @($uniq | Select-Object -First $Count)
    $pick = $picks[0]
    return @{ ok = $true; alias = $pick.alias; id = $pick.id; cross_tier = $pick.cross_tier
              prefer = $pick.prefer; rejected = $rejected; sensitivity = [string]$Sensitivity
              picked = $picks; short = ($picks.Count -lt $Count) }
}

function Resolve-AdjudicatorTenantGuard {
    # ── ADR-0013 D6⑥⑤（2026-11-02）：**非产出方裁决者** —— 跨租户裁决的租户独立性门 ──────────
    # 判什么：显式声明裁决方租户（env `AGENT_ADJUDICATOR_TENANT`）时，
    #   **裁决方不得等于该 run 的产出方租户**（自产出方不得充当自己 run 的 `P4b`/`P5`）。
    #   ↳ 依据 = ADR-0013 D4 裁定（"内核提供跨租户只读裁决入口；不新增角色类型"）+ ADR-0009 `B-1` 精神。
    # ⚠ **默认关**：env 未设 ⇒ `enabled=false / ok=true` ⇒ `review` 现网行为逐字不变。
    # ⚠ **无 override 通道**：ADR 原文是「不得」，与模型级 `--allow-self-review` **不同层**
    #   （后者是"同一模型自审"，可显式放行；本门是"同一租户自裁"，不允许放行）。
    # ⚠ **fail-closed**：声明了裁决方但产出方读不出 ⇒ 拒（读不到 ≠ 不同）。
    param([string]$ProducerTenant, [string]$AdjudicatorTenant)
    $enabled = -not [string]::IsNullOrWhiteSpace($AdjudicatorTenant)
    $facts = [ordered]@{
        producer_tenant = [string]$ProducerTenant
        adjudicator_tenant = [string]$AdjudicatorTenant
        enabled = $enabled
    }
    if (-not $enabled) {
        return @{ enabled = $false; ok = $true; verdict = 'legacy'; reason = ''; facts = $facts }
    }
    if ([string]::IsNullOrWhiteSpace($ProducerTenant)) {
        return @{ enabled = $true; ok = $false; verdict = 'unknown'
                  reason = '产出方租户读不出（proj 为空）'; facts = $facts }
    }
    # 归一：trim + 小写（租户名不区分大小写；不改原值，只用于比较）
    $p = ([string]$ProducerTenant).Trim().ToLowerInvariant()
    $a = ([string]$AdjudicatorTenant).Trim().ToLowerInvariant()
    if ($p -eq $a) {
        return @{ enabled = $true; ok = $false; verdict = 'self'
                  reason = "裁决方与产出方同一租户（$p）⇒ 自产出方不得充当自己 run 的 P4b/P5"; facts = $facts }
    }
    return @{ enabled = $true; ok = $true; verdict = 'ok'; reason = ''; facts = $facts }
}

function Resolve-ReviewOutputPath {
    # ── ADR-0013 D6⑥⑤（2026-11-02）：**跨租户只读裁决**的写出路径 ──────────────────────────
    # 默认（非跨租户）⇒ 原 `runDir/review.json` 逐字不变。
    # 跨租户 ⇒ **不写目标租户的 runDir**（那是产出方的证据归档；裁决方只读它），
    #   裁决件落**内核区** `ops/station-bin/reviews/<producer>/<runId>.review.json`。
    #   ⇒ "只读"由**写出路径**结构保证，不靠调用方自觉（同 D-48 纪律：隔离靠结构，不靠命名）。
    param([string]$RepoRoot, [string]$RunDir, [string]$RunName, [string]$ProducerTenant, [switch]$CrossTenant)
    if (-not $CrossTenant) { return (Join-Path $RunDir 'review.json') }
    return (Join-Path $RepoRoot ("ops\station-bin\reviews\$ProducerTenant\$RunName.review.json"))
}

function Resolve-D6D7Boundary {
    # ── A1 / ADR-0009 §2（2026-09-29）：**D6 / D7 层级归属的机械求值**（纯函数）──────────────
    # 判什么：一次派发场景该落 **D6**（**这一次派发内部**的质量门）还是 **D7**
    #   （需**非产出方主体**给结论 / 需在**同一产物**上**多轮往返**）。
    # ★ 三条判据**原文照抄** ADR-0009 §1（不改含义）:
    #     B-1 是否需要"**非产出方**"的主体来给结论？  是 ⇒ D7
    #     B-2 是否在同一产物上需要**多轮往返**？      是 ⇒ D7
    #     B-3 是否只是"**这一次派发内部**"的质量门？  是 ⇒ D6
    # ★★ 求值规则 = **三分支，互斥且穷尽**（ADR-0009 §2）:
    #     (1) B-1=是 ∨ B-2=是              ⇒ **D7**（branch='B-1orB-2'）
    #     (2) B-3=是 ∧ ¬B-1 ∧ ¬B-2        ⇒ **D6**（branch='B-3'）
    #     (3) ¬B-3 ∧ ¬B-1 ∧ ¬B-2          ⇒ **D6**（branch='convention'）
    #   ⚠ **第三分支是"约定"不是"推导"**（ADR-0009 §2 明文，2026-09-29 由 O-115 补入）：三判据全否
    #     **本身不指向 D6**；归 D6 是因为受理区状态机 / 验收接入点 / 派发引擎**当前均由 D6 承载**。
    #     删掉它 ⇒ 3 行灰项（受理阶段协商回环 / 需求方验收签收 / 跨站派发，ADR §3 表）**求值落空**
    #     —— `_fm_golden_test.ps1` 有对应**先验红**用例守这条（删分支 ⇒ 该 3 行形态必须红）。
    # ★ **诚实性（fail-soft）**：三键**任一未声明**（空串 / 非 `true|false`）⇒ `resolved=$false`、
    #   `layer` 空 —— **不假装已求值**（"没判" ≠ "判了且归 D6"；与 `Resolve-SelfReviewGuard`
    #   的"读不出 ⇒ 不默认放行"同族）。**存量卡不带这三键 ⇒ 归属不变**（只多一条 `unresolved` 留痕）。
    param($b1, $b2, $b3)
    $tri = {
        param($v)
        $s = "$v".Trim().ToLower()
        if ($s -eq 'true') { return $true }
        if ($s -eq 'false') { return $false }
        return $null
    }
    $v1 = & $tri $b1; $v2 = & $tri $b2; $v3 = & $tri $b3
    $facts = [ordered]@{ needs_non_producer_verdict = $v1
                         needs_multi_round_review = $v2
                         is_intra_dispatch_quality_gate = $v3 }
    if ($null -eq $v1 -or $null -eq $v2 -or $null -eq $v3) {
        return @{ resolved = $false; layer = ''; branch = ''
                  reason = '三判据未声明齐（缺 true/false 取值）⇒ 未求值'; facts = $facts }
    }
    if ($v1 -or $v2) { return @{ resolved = $true; layer = 'D7'; branch = 'B-1orB-2'; reason = ''; facts = $facts } }
    if ($v3)         { return @{ resolved = $true; layer = 'D6'; branch = 'B-3';      reason = ''; facts = $facts } }
    return @{ resolved = $true; layer = 'D6'; branch = 'convention'; reason = ''; facts = $facts }
}

function Resolve-RunChained {
    # ── ★★ O-140（2026-10-01 裁【甲·可机判版】）：**该 run 是否已入证据链** ────────────────────
    # ★ **纯函数**（只吃链件路径 + proj/run_id ⇒ 可离线单测，不必真跑 review）。
    # 为什么需要它（`O-140` 实测）：`review.json` 是证据链**钉住的 subject**，而 `review` **天生可重跑**
    #   ⇒ 对**已入链**的 run 做任何 review 都会让该 run `digest 不符` ⇒ 门禁 `evidence` **FAIL（阻断）**；
    #   而 `cluster.py agent chain`（按 `(proj,run_id)` **幂等去重**）与 `--reanchor`（**只重写锚**）
    #   **都改不了已有条目的摘要** ⇒ 唯一出路是"**恢复归档件字节**"（ADR-0007 历次负向用例的标准收场）。
    #   ⇒ 把它从"要靠人记的纪律"变成**可机判的拦**：链件在仓内（`ops/station-bin/agent-chain.json`）⇒ 直接读。
    # ★★ **三态，不可混**（`chained`）：`$true` = **已在链内** · `$false` = **不在链内** ·
    #   **`$null` = 判不了**（链件缺 / 不可解析 / 无 entries）—— ★ 调用方对 `$null` **fail-closed**
    #   （按"已入链"拦），理由 = 与 `Resolve-L1Gate`「记录读不出 ⇒ `unknown` ⇒ **拒**」**同口径**：
    #   此刻正是最不该埋一个"会让门禁 FAIL 的动作"的时候。
    # ⚠ 本判据**只回事实**（在不在链内），**不决定**拦还是放行 —— 那是调用方的政策（见 `Invoke-Review`）。
    param([string]$ChainPath, [string]$Proj, [string]$RunId)
    if (-not $ChainPath -or -not (Test-Path -LiteralPath $ChainPath)) {
        return @{ chained = $null; reason = "链件不存在（$ChainPath）⇒ **判不了**" }
    }
    try {
        # ⚠ 用 `ReadAllText` + `ConvertFrom-Json`（不是 `Get-Content | ConvertFrom-Json`）：
        #   本仓 PS 5.1 UTF-8 纪律（`Get-Content` 走 ANSI 会把中文 proj 名读坏）。
        $chain = [IO.File]::ReadAllText($ChainPath, [Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
    } catch {
        return @{ chained = $null; reason = "链件不可解析（$($_.Exception.Message)）⇒ **判不了**" }
    }
    # ⚠ `@($chain.entries)` 在 `entries` 缺键时是 `@($null)`（`.Count` = **1**！）⇒ 必须先滤 `$null`
    #   （否则"空链"会被读成"有内容"，是典型的假绿）。
    $ent = @($chain.entries | Where-Object { $null -ne $_ })
    if ($ent.Count -eq 0) { return @{ chained = $null; reason = "链件无 entries ⇒ **判不了**" } }
    $hit = @($ent | Where-Object { [string]$_.proj -eq $Proj -and [string]$_.run_id -eq $RunId })
    if ($hit.Count -gt 0) {
        return @{ chained = $true; reason = "$Proj/$RunId **已在链内**（链 $($ent.Count) 条）" }
    }
    return @{ chained = $false
              reason = "$Proj/$RunId 不在链内（链 $($ent.Count) 条）⇒ 现在 review 是安全时机" }
}

function Invoke-Review {
    param(
        [string]$proj,
        [string]$card,
        [string]$runId,
        [string]$model,
        [switch]$overwrite,
        [switch]$allowL1Red,
        [switch]$allowSelfReview,
        [switch]$allowAfterChain,      # O-140 裁【甲】：显式放行"对已入链 run 的 review"（降级但留痕）
        [string]$sensitive,
        # ── D7-P3-2（2026-12-13）：**多判官数**（Council）—— 0 = 未指定（走卡面或默认 1）──
        #   ★ 默认 1 ⇒ N=1 的全部路径（含 review.json schema）与改动前**逐字相同**。
        [int]$judges = 0
    )
    if (-not $proj) { $proj = $env:AGENT_CLI_PROJ }
    # ★ 2026-10-01 就地更正：参数字面量此前写 `--run-id`，而顶层实参是 **`-RunId`**
    #   （`$Script` 顶部的 param 块；`--run-id` 在 PS 里**绑不到**该参数 ⇒ 照旧串抄会静默取"最新完成 run"）。
    #   ⚠ 同时补上此前漏列的两个既有开关 `--allow-self-review` / `--allow-after-chain` 的说明。
    if (-not $card) { Write-Host 'usage: agent-cli review <proj> -Card <task.md> -RunId <ts> [-Model <judge-alias>] [-Judges <1-3>] [-Overwrite] [-AllowL1Red] [-AllowSelfReview] [-AllowAfterChain]'; return 2 }
    if (-not (Test-Path $card)) { Write-Host "card not found: $card"; return 3 }
    $projRoot = $Script:PROJECTS[$proj]
    if (-not $projRoot -or -not (Test-Path $projRoot)) { Write-Host "unknown/missing project: $proj (registered: $($Script:PROJECTS.Keys -join ','))"; return 2 }

    # ── ADR-0013 D6⑥⑤（2026-11-02）：**非产出方裁决者门**（位置在"读产物/建提示词/发请求"之前）──
    #   为什么这么早：自裁结论一旦产出，就多一份"看起来审过了"的件；且早拦省一次出网。
    #   ⚠ 默认关（env 未设）⇒ legacy 逐字不变；⚠ 无 override（ADR 原文「不得」）。
    $tenantGuard = Resolve-AdjudicatorTenantGuard -ProducerTenant $proj `
        -AdjudicatorTenant ([string]$env:AGENT_ADJUDICATOR_TENANT)
    if ($tenantGuard.enabled -and -not $tenantGuard['ok']) {
        Write-Host ("REJECT SELF_ADJUDICATION_BLOCK (" + $tenantGuard['verdict'] + ": " +
                    $tenantGuard['reason'] + ") exit 8 - " +
                    "自产出方不得充当自己 run 的 P4b/P5（ADR-0013 D6⑥⑤；无 override 通道）")
        return 8
    }
    $tenantSection = if ($tenantGuard.enabled) {
        [ordered]@{
            mode = 'cross-tenant'
            producer_tenant = [string]$proj
            adjudicator_tenant = [string]$tenantGuard['facts']['adjudicator_tenant']
            read_only = $true
            artifact_scope = 'kernel'
        }
    } else { $null }

    $fm = Get-FrontMatter $card
    $sens = if ($sensitive) { $sensitive } else { if ($fm['sensitivity']) { $fm['sensitivity'] } else { 'public' } }

    # judge resolution: --model > front-matter review-model > default
    $judgeAlias = $null
    if ($model) { $judgeAlias = $model }
    elseif ($fm['review-model']) { $judgeAlias = [string]$fm['review-model'] }
    elseif ($sens -eq 'local-only') { $judgeAlias = 'main' }      # src ⑤ self-contained on console
    else { $judgeAlias = 'ultra' }                                 # src ② default machine baseline (proven)
    $judge = Resolve-Judge $judgeAlias
    if (-not $judge) { Write-Host ("REJECT unknown-judge ($judgeAlias) exit 2 - judge aliases: " + ((@($Script:JUDGE_TABLE.Keys) | Sort-Object) -join '|')); return 2 }

    # ── D7-P3-2（2026-12-13）：**判官数解析**（CLI -Judges > 卡面 review-judges > 1）──────────
    # ★ N=1 是默认 ⇒ 本段不改变任何既有行为；N>1 才进 Council 路径（见下方 §编排）。
    # ⚠ 越界 fail-closed：N>3 或 N<1 ⇒ 拒（不静默夹取 —— 静默夹取会让"我要求 5 个"变成"跑了 3 个"而无痕迹）。
    $judgesN = 1
    if ($judges -gt 0) { $judgesN = $judges }
    elseif ($fm['review-judges']) {
        $nv = 0
        if ([int]::TryParse([string]$fm['review-judges'], [ref]$nv)) { $judgesN = $nv }
    }
    if ($judgesN -lt 1 -or $judgesN -gt 3) {
        Write-Host ("REJECT BAD_JUDGES_COUNT (" + $judgesN + "; 有效范围 1-3) exit 2 - " +
                    "多判官上限 3 = 三站各一的意图；越界不静默夹取")
        return 2
    }

    # sensitivity gate (W1a 2026-09-21): **两个真值源，两个都要过**
    #   ① 硬不变式: `local-only × 会出网 ⇒ 拒`（判据 = 表里声明的后端属性 `egress`，不再看 `type` 字符串）
    #   ② 表驱动: `JUDGE_TABLE.compliance`（该 judge 允许承载的 sensitivity 列表）—— 此字段此前
    #      **"声明了但没人读"（假防线）**；`all` = 全放行；**未声明 ⇒ 拒**（fail-closed）。
    #   ⇒ 新增一个 judge 必须**同时**声明 `egress` 与 `compliance`：漏 `egress` 会被 ① 挡，
    #     漏 `compliance` 会被 ② 挡 ⇒ **"再加一个 judge 又漏一次"的结构根因消除**。
    $rejJ = Get-SensitivityBackendReject -sensitivity $sens -backendEgress (Get-JudgeEgress $judge)
    if (-not $rejJ) { $rejJ = Get-JudgeComplianceReject -judge $judge -sensitivity $sens }
    if ($rejJ) {
        Write-Host "REJECT $rejJ (review, $($judge['id'])) exit 4 - no override channel"; return 4
    }

    $runDir = Get-ReviewRunDir -projRoot $projRoot -runId $runId
    if (-not $runDir) { Write-Host "REVIEW_RUNDIR_NOT_FOUND (proj=$proj run-id=$runId) exit 3"; return 3 }
    # ── D7-P2-1（2026-09-26）：机械门先行 —— **L1 全绿才允许进 L2** ──────────────────────
    # 位置刻意在"读产物 / 建提示词 / 发请求"**之前** ⇒ L1 红就不该把产物送出去判（省一次出网 + 少一份
    #   会被误读为"复核通过"的语义结论）。判据本体 = 纯函数 `Resolve-L1Gate`（可离线单测）。
    # ⚠ **L2 无权改写可机判**：本函数**只读** `.agent-run.json`，并把它的**摘要**写进自己的产物
    #   （`review.json.l1.record_sha256`）⇒ 事后 `sha256(.agent-run.json) != 该摘要` 就说明
    #   **L2 之后有人动过 L1 记录**（"不改写"从注释承诺变成可判事实）。
    $l1Record = $null; $l1RecSha = ''
    $l1RecPath = Join-Path $runDir '.agent-run.json'
    if (Test-Path $l1RecPath) {
        try {
            $l1RecText = [IO.File]::ReadAllText($l1RecPath, [System.Text.UTF8Encoding]::new($false))
            $l1RecSha = Get-Sha256Text $l1RecText
            $l1Record = $l1RecText | ConvertFrom-Json
        } catch { $l1Record = $null; $l1RecSha = '' }
    }
    $l1 = Resolve-L1Gate -Record $l1Record -AllowRed:$allowL1Red
    if (-not $l1['ok']) {
        $why = $l1['reason']
        if ($l1['verdict'] -eq 'unknown') {
            Write-Host "REJECT L2_BLOCKED_L1_UNKNOWN ($why) exit 5 - run 记录的 L1 verdict 读不出 ⇒ 不得进 L2（读不到 != 已通过）"
        } else {
            Write-Host "REJECT L2_BLOCKED_L1_RED ($why) exit 5 - L1 全绿才允许进 L2；诊断用可加 --allow-l1-red"
        }
        return 5
    }
    if ($l1['verdict'] -eq 'red') {
        Write-Host "L1_RED_ALLOWED: L1 非全绿（$($l1['reason'])）但显式 --allow-l1-red ⇒ 进 L2；事实将写进 review.json.l1"
    }
    $l1Section = [ordered]@{
        verdict = $l1['verdict']
        status = $l1['facts']['status']
        exit_code = $l1['facts']['exit_code']
        accept_passed = $l1['facts']['accept_passed']
        golden_active = $l1['facts']['golden_active']
        golden_passed = $l1['facts']['golden_passed']
        allowed_red = [bool]$allowL1Red
        record_sha256 = "sha256:$l1RecSha"
    }
    # ── D7-P3-1（2026-09-26）：**不得自审**（权限模型四要素之一）─────────────────────────
    # 位置同样在"读产物 / 建提示词 / 发请求"**之前**（省一次出网 + 不产出"自己审自己"的结论）。
    # ★ 原料复用上面已读的 run 记录（`$l1Record.model` = **产出者模型**），不重复读盘。
    # ★★ 站上**只做粗判（同名 ⇒ 自审）**；**族级细判在本仓**（`ops/agent_pair_audit.py`）——
    #   因为族表不在站上 ⇒ **站上不假装能判族**。
    # ⚠ fail-closed：`model` 读不出 ⇒ 拒（读不到 ≠ 不同）。
    $sg = Resolve-SelfReviewGuard -ProducerModel ([string]$l1Record.model) -JudgeId ([string]$judge['id']) -JudgeAlias ([string]$judgeAlias) -Allow:$allowSelfReview
    # ── D7-P3-2（2026-09-26）：**编排层 —— 先自动避让，再决定拒还是放行** ──────────────
    # 为什么顺序必须是"先换后拒"：只拒 = 说明"这一次没审成"，**没解决"该谁审"**（实测 review 覆盖 2/246）。
    # ★ 只换一次、且只换**确实不同名**的；换不到 ⇒ 保持原样 ⇒ **仍走下面的拒绝**（绝不偷偷放行）。
    $switchedFrom = ''
    if ($sg['verdict'] -eq 'self') {
        $sel = Select-Reviewer -ProducerModel ([string]$l1Record.model) -Table $Script:JUDGE_TABLE `
                               -PreferAlias ([string]$judgeAlias) -Sensitivity $sens
        if ($sel['ok'] -and $sel['alias'] -ne [string]$judgeAlias) {
            $newJudge = Resolve-Judge $sel['alias']
            if ($newJudge) {
                $sg2 = Resolve-SelfReviewGuard -ProducerModel ([string]$l1Record.model) -JudgeId ([string]$newJudge['id']) `
                                               -JudgeAlias ([string]$sel['alias']) -Allow:$allowSelfReview
                if ($sg2['ok']) {
                    Write-Host ("REVIEWER_SWITCHED: 判官 " + [string]$judgeAlias + " 与产出者同名 ⇒ 自动改选 " +
                                [string]$sel['alias'] + " (" + [string]$sel['id'] + ")" +
                                $(if ($sel['cross_tier']) { " [跨传输档]" } else { "" }))
                    $switchedFrom = [string]$judgeAlias
                    $judgeAlias = $sel['alias']; $judge = $newJudge; $sg = $sg2
                } else {
                    Write-Host ("REVIEWER_SWITCH_FAILED: 改选 " + [string]$sel['alias'] + " 仍不可用（" + $sg2['reason'] + "）")
                }
            }
        } elseif (-not $sel['ok']) {
            Write-Host ("REVIEWER_SELECT_NONE: " + $sel['reason'])
        }
    }
    if (-not $sg['ok']) {
        Write-Host ("REJECT SELF_REVIEW_BLOCK (" + $sg['verdict'] + ": " + $sg['reason'] + ") exit 8 - " +
                    "产出者与判官须为不同模型；诊断用可加 --allow-self-review")
        return 8
    }
    if ($sg['verdict'] -ne 'ok') {
        Write-Host ("SELF_REVIEW_ALLOWED: " + $sg['verdict'] + "（" + $sg['reason'] + "）但显式 --allow-self-review ⇒ 进 L2；事实将写进 review.json")
    }
    $sgSection = [ordered]@{
        verdict = $sg['verdict']
        reason = $sg['reason']
        producer_model = $sg['facts']['producer_model']
        judge_id = $sg['facts']['judge_id']
        judge_alias = $sg['facts']['judge_alias']
        allowed = [bool]$allowSelfReview
        switched_from = $switchedFrom        # D7-P3-2：自动避让留痕（空串 = 未换）
    }

    # ── D7-P3-2（2026-12-13）：**Council 判官集**（仅 N>1 构建；N=1 保持原单判官路径）──────
    # 为什么放在自审门**之后**：`Select-Reviewer` 需要 producer model（`$l1Record.model`），
    #   而它只在 L1 段读过一次 —— 在此复用，不重复读盘。
    # ⚠ **逐判官**过敏感度门与自审门：不同判官的 `egress`/`compliance`/同名关系各不相同；
    #   「过一个判官就复制结论」= 把两件事说成一件（本仓头号失败形态）。
    # ⚠ 主判官的敏感度门**已在上面单独过**（不通过即 exit 4，语义不变）—— 本段只剔除其余候选。
    # ⚠ 候选全被剔除 ⇒ **fail-closed 拒**，绝不静默退回单判官（那会让 `planned=2` 被读成"真跑过两个"）。
    $council = @()
    if ($judgesN -gt 1) {
        $selSet = Select-Reviewer -ProducerModel ([string]$l1Record.model) -Table $Script:JUDGE_TABLE `
                                  -PreferAlias ([string]$judgeAlias) -Sensitivity $sens -Count $judgesN
        $pickedNames = @(@($selSet['picked']) | ForEach-Object { [string]$_.alias })
        Write-Host ("COUNCIL: planned=" + $judgesN + " picked=" + ($pickedNames -join ',') +
                    $(if ($selSet['short']) { " short=true（候选不足 N，如实短）" } else { "" }))
        foreach ($c in @($selSet['picked'])) {
            # ⚠ `picked` 元素是 **PSCustomObject** ⇒ 只能**点访问**（`$c['alias']` 返回 $null，
            #   实测表现为 `picked=,` + 全部 gate_rejected ⇒ 误杀所有候选；夹具 cj-3 同族坑）。
            $ca = [string]$c.alias
            $cj = Resolve-Judge $ca
            if (-not $cj) {
                $council += @{ alias = $ca; judge = $null; status = 'gate_rejected'; reason = 'unknown-judge' }; continue
            }
            $rj = Get-SensitivityBackendReject -sensitivity $sens -backendEgress (Get-JudgeEgress $cj)
            if (-not $rj) { $rj = Get-JudgeComplianceReject -judge $cj -sensitivity $sens }
            if ($rj) {
                Write-Host ("COUNCIL_REJECT[" + $ca + "]: " + $rj + " ⇒ 剔除（其余判官继续）")
                $council += @{ alias = $ca; judge = $cj; status = 'gate_rejected'; reason = [string]$rj }; continue
            }
            $cg = Resolve-SelfReviewGuard -ProducerModel ([string]$l1Record.model) -JudgeId ([string]$cj['id']) `
                                          -JudgeAlias $ca -Allow:$allowSelfReview
            if (-not $cg['ok']) {
                Write-Host ("COUNCIL_REJECT[" + $ca + "]: 自审门（" + $cg['reason'] + "）⇒ 剔除")
                $council += @{ alias = $ca; judge = $cj; status = 'gate_rejected'; reason = [string]$cg['reason'] }; continue
            }
            $council += @{ alias = $ca; judge = $cj; status = 'pending'; reason = '' }
        }
        $pend = @($council | Where-Object { [string]$_['status'] -eq 'pending' })
        if ($pend.Count -lt 1) {
            Write-Host ("REJECT COUNCIL_NO_ELIGIBLE_JUDGE (候选 " + @($council).Count + " 全部被门剔除) exit 8 - " +
                        "不静默退回单判官（那会让 planned>1 读成真跑过）")
            return 8
        }
        # 主判官对齐：`output`/`metadata` 段沿用第一个可执行判官（保持下游消费者可读）
        $judgeAlias = [string]$pend[0]['alias']; $judge = $pend[0]['judge']
        $sgSection['judge_id'] = [string]$judge['id']
        $sgSection['judge_alias'] = $judgeAlias
        $sgSection['council_primary'] = $true
    }

    $runName = Split-Path $runDir -Leaf
    # ★★ D7-CC #8（2026-09-30 裁 / O-123）：产物身份 = **卡声明优先 + 强制回退**（旧实现硬编码 agent-output.txt，
    #   而它只是 **opencode 的终端回显** ⇒ 判官**看不到卡声明的那件产物**）。判据本体 = 纯函数 `Resolve-ReviewProduct`。
    $pr = Resolve-ReviewProduct -runDir $runDir -fm $fm
    if (-not $pr['ok']) {
        Write-Host ("REVIEW_PRODUCT_MISSING: 无可用产物（试过: " + ($pr['tried'] -join ' , ') + "）(exit 3)"); return 3
    }
    Write-Host ("REVIEW_PRODUCT: " + $pr['name'] + " (source=" + $pr['source'] + ")")
    $product = $pr['path']
    # D7-P3-1 / O-190：产物写面凭据（PERM-1）；文件哈希统一原始字节口径
    $productBytes = (Get-Item -LiteralPath $product).Length
    $productBefore = "sha256:" + (Get-FileHash -LiteralPath $product -Algorithm SHA256).Hash.ToLower()
    $cardSha = ''
    $cardOriginalChars = 0
    if ($card -and (Test-Path -LiteralPath $card)) {
        $cardSha = "sha256:" + (Get-FileHash -LiteralPath $card -Algorithm SHA256).Hash.ToLower()
        $cardOriginalChars = ([IO.File]::ReadAllText($card, [Text.UTF8Encoding]::new($false))).Length
    }

    # advisory (O-16): review.json is a parallel key; NEVER alters run.json/task accept semantics
    # ADR-0013 D6⑥⑤: 跨租户 ⇒ 裁决件落内核区（**不写目标租户 runDir** ⇒ 只读由路径结构保证）。
    $reviewPath = Resolve-ReviewOutputPath -RepoRoot $Script:REPO_ROOT -RunDir $runDir -RunName $runName `
        -ProducerTenant $proj -CrossTenant:$tenantGuard.enabled
    if ($tenantGuard.enabled) {
        $kernelReviewDir = Split-Path -Parent $reviewPath
        if (-not (Test-Path -LiteralPath $kernelReviewDir)) {
            New-Item -ItemType Directory -Path $kernelReviewDir -Force | Out-Null
        }
        Write-Host ("ADJUDICATOR_CROSS_TENANT: producer=" + $proj + " adjudicator=" +
                    [string]$tenantGuard['facts']['adjudicator_tenant'] +
                    " ⇒ 只读租户产物；裁决件落内核区（不写 runDir）: " + $reviewPath)
    }
    if ((Test-Path $reviewPath) -and -not $overwrite) {
        Write-Host "REVIEW_IDEMPOTENT: $reviewPath exists (use --overwrite to re-review)"
        Get-Content $reviewPath
        return 0
    }
    # ── ★★ O-140（2026-10-01 裁【甲·可机判版】）：**入链后写 review.json 会撞证据链 ⇒ 默认拦** ──────
    # 判据本体 = 纯函数 `Resolve-RunChained`（只回"在不在链内"三态，不决定政策）。
    # ★ **位置 = 幂等守卫【之后】**：上面那个守卫是"无事发生"的早返回（`review.json` 已存在且未
    #   `--overwrite`）⇒ 它**不写盘、不会撞链**，不该被拦；本拦只对"**真要写 `review.json`**"的那条路生效。
    # ★ **fail-closed**：`chained -ne $false`（含 `$null` = 判不了）⇒ 拦（同 `Resolve-L1Gate` 口径）。
    # ★ 显式通道 `--allow-after-chain`：**降级但留痕**（写进 `review.json.after_chain_guard`），
    #   同 `--allow-l1-red` / `--allow-self-review` 的既有形态。
    # ⚠ 退出码 **9**（3 = 卡/runDir 缺 · 4 = 档位 · 5 = L1 拦 · 8 = 自审拦 · 9 = 本拦）。
    $acChk = Resolve-RunChained -ChainPath (Join-Path $Script:REPO_ROOT 'ops/station-bin/agent-chain.json') `
                                 -Proj $proj -RunId $runName
    $acSection = $null
    # ★ 测收益的前置（2026-10-01）：**D7 判据报数收集器** —— 本趟 review 各台判据的三态码。
    #   为什么需要它：`D7_*` 那些行此前**只走 stdout** ⇒ "每千次 review 拦了多少"**算不出来**
    #   （与 `O-139` 的 `Verdict` 只活在 stdout **同病**，只是这次病在**报数面**）。
    #   ⚠ 用**收集器**而非返回值：`Get-D7Adjudication`/`Write-D7Report` 都是被裸调用的
    #     ⇒ 加返回值会往管道吐对象，破本仓**归零纪律**（见 `Write-D7Report` 的参数注释）。
    #   ★ 声明点放在**两条路之前**（失败路 / 正常路都要用）。
    $d7g = [ordered]@{}
    # ADR-0013 D6⑥⑤: 跨租户裁决**不写 runDir** ⇒ 不存在"写 review.json 撞链"的问题，无需挡。
    if (-not $tenantGuard.enabled) {
        if ($acChk['chained'] -ne $false) {
            if (-not $allowAfterChain) {
                Write-Host ("REJECT REVIEW_AFTER_CHAIN (" + $acChk['reason'] + ") exit 9 - " +
                            # ⚠ 本仓老坑（`O-136` 记过）：**回退符紧跟双引号**（`` `" ``）= 转义引号 ⇒ 字符串不终止
                            #   ⇒ 故这里的强调一律用「」，**不在引号前留回退符**（夹具当场抓到过第二次）。
                            "该 run 已被/将会被钉进证据链 ⇒ 此刻写 review.json 会让门禁 evidence 报「digest 不符」" +
                            "（O-140 实测）；★ 正确姿势 = **趁它未入链时先 review**；" +
                            "确要覆盖请显式 --allow-after-chain（会留痕，且事后须按 ADR-0007 恢复该件字节）")
                return 9
            }
            Write-Host ("REVIEW_AFTER_CHAIN_ALLOWED: " + $acChk['reason'] +
                        " ⇒ 显式 --allow-after-chain 放行；⚠ **该 run 的链摘要将与其归档件不符**" +
                        "（事实写进 review.json.after_chain_guard）")
            $acSection = [ordered]@{ chained = $acChk['chained']; reason = $acChk['reason']; allowed = $true }
        }
    }

    $productText = [System.IO.File]::ReadAllText($product, [System.Text.UTF8Encoding]::new($false))
    $productOriginalChars = $productText.Length
    if ($productText.Length -gt 40000) {
        # G4: head+tail truncation - judge needs the conclusion/tail most (agent-tool-use-eval)
        $head = $productText.Substring(0, 20000)
        $tail = $productText.Substring($productText.Length - 20000)
        $productText = $head + '...[TRUNCATED mid (head+tail 40K total)]...' + $tail
    }
    # D7-P3-1 / O-190：判官输入面清单（PERM-3）；product 用**实测**投影长度
    $productJudgeChars = $productText.Length
    $productProjection = if ($productOriginalChars -gt 40000) { 'head+tail:20000' } else { 'full' }
    $promptFacts = @{}
    $prompt = Build-JudgePrompt -fm $fm -product $productText -runId $runName -cardPath $card -productName $pr['name'] -Facts $promptFacts
    $cardProjectionChars = 0
    if ($promptFacts.ContainsKey('card_projection')) { $cardProjectionChars = ([string]$promptFacts['card_projection']).Length }
    $cardBytes = 0
    if ($card -and (Test-Path -LiteralPath $card)) { $cardBytes = (Get-Item -LiteralPath $card).Length }
    $cardEntry = New-ManifestEntry -Role 'card' -Name (Split-Path $card -Leaf) -Sha256 $cardSha -Bytes $cardBytes `
        -OriginalChars $cardOriginalChars -JudgeChars $cardProjectionChars -Projection 'task+body+accept+golden'
    $productEntry = New-ManifestEntry -Role 'product' -Name $pr['name'] -Sha256 $productBefore -Bytes $productBytes `
        -OriginalChars $productOriginalChars -JudgeChars $productJudgeChars -Projection $productProjection
    $inputManifest = @($cardEntry, $productEntry)
    $inputHash = Get-InputHash $inputManifest
    $blindManifest = $null; $blindHash = ''; $assertionText = ''
    Write-Host ("PERM_MANIFEST: state=" + $inputHash.state + " input_hash=" + $inputHash.hash +
                " card_chars=" + $cardOriginalChars + "/" + $cardProjectionChars + " product_chars=" + $productOriginalChars + "/" + $productJudgeChars)
    # W1b 裁定 A（2026-09-22）: **判据提示词出网前也要过 scrub + block**，且位置必须在**发请求之前**。
    #   与派发路径同规矩（同一套 `Get-ScrubRules`）；决策本身是纯函数 `Resolve-ReviewPrompt` ⇒ 可离线单测。
    # ⚠ 打印顺序刻意如此: `SANITIZED gate:` 行**只在真抹了时**才打 —— 实测第一版把它放在判定之前，
    #   于是"拒发"的场合也会先打出"正在抹…"（**误导**：什么都没抹）。SCRUB 明细行由 `Invoke-Scrubber` 内部打印。
    $rp = Resolve-ReviewPrompt -prompt $prompt -sensitivity $sens
    if ($rp['action'] -eq 'reject') {
        Write-Host "REJECT $($rp['reason']) (review, $($judge['id'])) exit 4 - 该卡不该出网(命中即拦截, 不做抹除)"
        return 4
    }
    if ($rp['reason'] -eq 'scrubbed') {
        Write-Host "SANITIZED gate: judge prompt scrubbed before it leaves console (review, $($judge['id']))"
    }
    $prompt = $rp['prompt']
    $rt = 600
    $rtFm = 0
    if ([int]::TryParse([string]$fm['review-timeout-s'], [ref]$rtFm) -and $rtFm -gt 0) { $rt = $rtFm }

    # D7-P3-1 / O-190：trim profile 每次评审只算一次（重试复用）；Facts 由 Invoke-Judge 回传
    # ── D7-P3-2（2026-12-13）：**调用闭环（N 判官）** ────────────────────────────────
    # ★ N=1 走 `$judge`（原单判官路径）—— `Invoke-JudgeOnce` 的函数体就是原内联重试循环的**原样搬迁**
    #   ⇒ 行为逐字一致（既有夹具 + 真跑对照兜底）。
    # ★ N>1 走 `$council` 的 pending 列表；主判官变量（$judgeObj/$judgeAlias/...）取**第一个成功者**，
    #   其余判官的事实逐项进 `$judgeRuns`（写盘时进 `review.json.judges[]`）。
    # ⚠ 串行调用（不并行）：站上并发/锁未验证 —— 并行会把"多判官"变成新的故障面（DESIGN §1.2）。
    $judgeRuns = @()
    if ($judgesN -le 1) {
        $trimProfile = Get-JudgeTrimProfile -Transport ([string]$judge['type'])
        $once = Invoke-JudgeOnce -Judge $judge -Prompt $prompt -TimeoutS $rt -TrimProfile $trimProfile
        $judgeFacts = $once['facts']
        $raw = $once['raw']; $callCode = $once['call_code']; $retries = $once['retries']
        $callError = [string]$once['error']; $elapsed = [int]$once['elapsed_s']
        # D7-P3-1 / O-190：能力档 + 快照（快照仅 http-local 站上直发才探；其余 n/a）
        $capability = Get-JudgeCapability -Judge $judge -Trimmed ([string]$judgeFacts['trimmed']) -ProfileSha ([string]$judgeFacts['profile_sha256'])
        $judgeSnapshot = Get-ReviewLoadedSnapshot -Judge $judge
        # ★ RULE-5 Round4（2026-12-12）：匹配本体抽成纯函数 `Resolve-LoadedMatch`（⇒ 可离线真跑）。
        #   修正：只认 **loaded=true** 的快照条目 —— 此前只按 id 匹配，loaded=false 的条目也被记成
        #   exact ⇒ PERM-4「已加载真值」判据**假绿**（DESIGN §3.4 + U-5 口径）。
        $loadedMatch = 'none'
        if ($judgeSnapshot) { $loadedMatch = Resolve-LoadedMatch -Snapshot $judgeSnapshot -JudgeId ([string]$judge['id']) }
        Write-Host ("PERM_CAPABILITY: transport=" + $capability.transport + " tools=" + $capability.tools +
                    " trimmed=" + $capability.trimmed + " profile_sha256=" + [string]$capability.profile_sha256)
        Write-Host ("PERM_LOADED: snapshot=" + $(if ($judgeSnapshot) { $judgeSnapshot['status'] } else { 'n/a' }) + " match=" + $loadedMatch)
        $judgeObj = ConvertFrom-JudgeOutput -raw $raw
        $runStatus = if ($judgeObj) { 'ok' } elseif ($callCode -ne 0) { 'call_failed' } else { 'unparseable' }
        $judgeRuns += @{ alias = [string]$judgeAlias; id = [string]$judge['id']; status = $runStatus; obj = $judgeObj
                         call_code = $callCode; retries = $retries; elapsed_s = $elapsed
                         capability = $capability
                         snapshot_status = $(if ($judgeSnapshot) { [string]$judgeSnapshot['status'] } else { 'n/a' })
                         loaded_match = $loadedMatch; error = $callError }
    }
    else {
        foreach ($c in @($council | Where-Object { [string]$_['status'] -eq 'pending' })) {
            $ca = [string]$c['alias']; $cj = $c['judge']
            $tp = Get-JudgeTrimProfile -Transport ([string]$cj['type'])
            $once = Invoke-JudgeOnce -Judge $cj -Prompt $prompt -TimeoutS $rt -TrimProfile $tp
            $jf = $once['facts']
            $cap = Get-JudgeCapability -Judge $cj -Trimmed ([string]$jf['trimmed']) -ProfileSha ([string]$jf['profile_sha256'])
            $snap = Get-ReviewLoadedSnapshot -Judge $cj
            $lm = 'none'; if ($snap) { $lm = Resolve-LoadedMatch -Snapshot $snap -JudgeId ([string]$cj['id']) }
            Write-Host ("PERM_CAPABILITY[" + $ca + "]: transport=" + $cap.transport + " tools=" + $cap.tools +
                        " trimmed=" + $cap.trimmed + " profile_sha256=" + [string]$cap.profile_sha256)
            Write-Host ("PERM_LOADED[" + $ca + "]: snapshot=" + $(if ($snap) { $snap['status'] } else { 'n/a' }) + " match=" + $lm)
            $o = ConvertFrom-JudgeOutput -raw $once['raw']
            $st = if ($o) { 'ok' } elseif ([int]$once['call_code'] -ne 0) { 'call_failed' } else { 'unparseable' }
            $judgeRuns += @{ alias = $ca; id = [string]$cj['id']; status = $st; obj = $o
                             call_code = [int]$once['call_code']; retries = [int]$once['retries']; elapsed_s = [int]$once['elapsed_s']
                             capability = $cap
                             snapshot_status = $(if ($snap) { [string]$snap['status'] } else { 'n/a' })
                             loaded_match = $lm; error = [string]$once['error'] }
        }
        $okRuns = @($judgeRuns | Where-Object { [string]$_['status'] -eq 'ok' })
        if ($okRuns.Count -gt 0) {
            # 主判官对齐第一个**成功**者（失败者不占据 output 段 —— 否则下游会读到空结论）
            $judgeAlias = [string]$okRuns[0]['alias']
            $judge = Resolve-Judge $judgeAlias
            $judgeObj = $okRuns[0]['obj']
            $callCode = 0; $callError = ''; $retries = [int]$okRuns[0]['retries']; $elapsed = [int]$okRuns[0]['elapsed_s']
            $capability = $okRuns[0]['capability']; $loadedMatch = [string]$okRuns[0]['loaded_match']
            $judgeSnapshot = $null
            if ([string]$okRuns[0]['snapshot_status'] -ne 'n/a') { $judgeSnapshot = @{ status = [string]$okRuns[0]['snapshot_status'] } }
            $sgSection['judge_id'] = [string]$judge['id']
            $sgSection['judge_alias'] = $judgeAlias
        } else {
            $judgeObj = $null
            # 失败路复用既有字段：把 N 个失败原因汇总成一行（不静默丢任何判官）
            $callError = (@($judgeRuns | ForEach-Object { [string]$_['alias'] + '=' + [string]$_['status'] }) -join '; ')
        }
    }

    # ── D7-P2-2（2026-09-26）：**结论契约**校验 + 综合 ────────────────────────────────
    # 契约本体见 `spec/d6-agent-standard/D7-PROTOCOL-CONCLUSION-CONTRACT.md`（`D7-P2-2` 的 schema 半）。
    # ★★ D7-P3-2（2026-12-13）：站上**不再恒 1 个判官** —— N>1 时 `merged.judges` = **实际成功数**，
    #   逐判官契约校验结果进 `review.json.judges[]`；N=1 时全部路径与改动前**逐字相同**。
    # ⚠ `$judgeObj` 不可解析（$null）⇒ `verdict` 为空 ⇒ `BAD_VERDICT` ⇒ `ok=false`；
    #   综合器此时 `judges=0` ⇒ **分类为空**（不是"全 unique"）—— 空集不许被读成"没问题"。
    $ccFindings = @()
    if ($judgeObj) { $ccFindings = @($judgeObj.findings) }
    $ccCheck = Test-ConclusionContract -Verdict ([string]$judgeObj.verdict) -Findings $ccFindings
    # D7-P3-2：**逐判官**契约校验（N=1 时只有一项，且与上面的 $ccCheck 同值）
    foreach ($r in $judgeRuns) {
        if ([string]$r['status'] -ne 'ok') {
            $r['contract_ok'] = $false; $r['contract_reasons'] = @('NOT_EVALUATED')
            $r['verdict'] = ''; $r['findings_count'] = 0
            continue
        }
        $rf = @($r['obj'].findings)
        $chk = Test-ConclusionContract -Verdict ([string]$r['obj'].verdict) -Findings $rf
        $r['contract_ok'] = [bool]$chk['ok']; $r['contract_reasons'] = @($chk['reasons'])
        $r['verdict'] = [string]$r['obj'].verdict; $r['findings_count'] = $rf.Count
    }
    $mergedVerdicts = @($judgeRuns | Where-Object { [string]$_['status'] -eq 'ok' } | ForEach-Object { $_['obj'] })
    $ccSection = [ordered]@{
        ok = [bool]$ccCheck['ok']
        reasons = @($ccCheck['reasons'])
        verdict = [string]$judgeObj.verdict
        findings_count = $ccFindings.Count
        merged = (Merge-JudgeFindings -Verdicts $mergedVerdicts)
    }
    # D7-P3-2：Council 三态（all / partial / none）—— 只有 N>1 才落（N=1 时 schema 不新增键）
    $councilOutcome = $null; $councilAll = @()
    if ($judgesN -gt 1) {
        $councilAll = @($judgeRuns) + @($council | Where-Object { [string]$_['status'] -eq 'gate_rejected' })
        $councilOutcome = Resolve-CouncilOutcome -Planned $judgesN -Judges $councilAll
        Write-Host ("COUNCIL_RESULT: planned=" + $councilOutcome.planned + " succeeded=" + $councilOutcome.succeeded +
                    " mode=" + $councilOutcome.mode +
                    $(if ($councilOutcome.failed.Count -gt 0) { " failed=" + ($councilOutcome.failed -join ',') } else { "" }))
        if ($councilOutcome.mode -eq 'partial') {
            Write-Host ("COUNCIL_PARTIAL: planned=" + $councilOutcome.planned + " succeeded=" + $councilOutcome.succeeded +
                        " failed=" + ($councilOutcome.failed -join ',') + " - 部分失败**如实报**，不得读成一致通过")
        }
    }
    $seed = (Get-Random -Maximum 2147483647).ToString()   # recorded for reproducibility audit (arXiv 2606.26185)
    $promptHash = Get-Sha256Text $prompt

    if (-not $judgeObj) {
        # advisory: unparseable judge output still records a review_error, never blocks the task
        $review = [ordered]@{
            task = $fm['task']; run_id = $runName; card = $card
            output = [ordered]@{
                score = '不合格'; pass = $false
                evidence = @()
                flags_hit = @('JUDGE_OUTPUT_UNPARSEABLE')
                conclusion = ('judge reply unparseable / call failed' + $(if ($callError) { ': ' + $callError } else { '' }))
            }
            metadata = [ordered]@{
                judge_alias = $judgeAlias; judge_model = $judge['id']; temperature = 0; seed = $seed
                prompt_hash = "sha256:$promptHash"; elapsed_s = $elapsed; review_gate = 'false'
                call_code = $callCode; retries = $retries
            }
            review_error = $callError
        }
        # D7-P2-1: 判官调用失败也**必须**带上 L1 事实（否则这份 review.json 无法自证它是在什么
        #   机械面上写的，而"失败"恰恰是最需要知道 L1 状态的场合）。
        $review['l1'] = $l1Section
        $review['contract'] = $ccSection        # D7-P2-2：判官调用失败也留契约校验结果（多半 ok=false）
        $review['self_review_guard'] = $sgSection   # D7-P3-1：不得自审的事实也留档
        # D7-P3-2（2026-12-13）：N>1 时**失败也留痕**（每判官各自的失败原因）——
        #   否则"planned=2 全失败"在盘上看起来与"单判官失败"一样（静默 = 假绿，O-89 同族）。
        if ($judgesN -gt 1) {
            $review['metadata']['judges_planned'] = $judgesN
            $review['judges'] = @($councilAll | ForEach-Object { ConvertTo-JudgeRunEntry -Run $_ })
        }
        if ($tenantSection) { $review['adjudicator'] = $tenantSection }   # D6⑥⑤：跨租户事实留档
        # O-140 裁【甲】：走显式通道（对已入链 run 的 review）⇒ **留痕**（"降级 ≠ 隐藏"）。
        #   ⚠ 与 `blind` 段同款：**仅在走通道时才加** ⇒ 不走时 `review.json` schema 与本批之前一致。
        if ($acSection) { $review['after_chain_guard'] = $acSection }

        # ── ★★ 甲（2026-10-01）：**P4a/P4b/P5 在【写盘之前】跑**，Verdict 段随本次写盘落地 ──────
        # ⚠ 顺序是**承重的**（`O-139`）：旧实现把它放在 `Set-Content` **之后** ⇒ 判据校验过的那个
        #   `Verdict` **只活在 stdout**、磁盘上找不到 ⇒ P5 叫「裁决**登记**」而**登记面是空的**。
        #   ★ 现改为「先调 → 注入 `$review['d7_verdict']` → **一次写盘**」（不写第二遍文件）。
        # ⚠ 判官调用失败 ⇒ `$judgeObj` 为 null ⇒ **L2 没跑**（只走 P4a→P5）⇒ 如实传 `-L2Ran $false`。
        # ★ B3：`-ExecHost` = run 记录的**产出机**（`exec_host`；`Resolve-D7Hosts` 在写 run 时落的）
        #   ⇒ `PRH` 两侧事实**同源**（不在这里另推一份机器名）。
        # ⚠ 归零纪律：`Get-D7Adjudication` 的返回值就是该段 ⇒ **必须具名赋值**（裸跑会往管道吐对象）。
        $review['d7_verdict'] = Get-D7Adjudication -L1Section $l1Section -CcSection $ccSection `
            -ExitCode $callCode -L2Ran $false -Card $card -ExecHost ([string]$l1Record.exec_host) `
            -GuardSink $d7g
        # ★ ADR-0017 §7.5 P-2：review 路读数落盘（与 Task 路同形）。**只写读数、不写 review.json**
        #   ⇒ 与下面"拒收不写盘"不冲突：裁决记录仍不落，但"为什么拒"可回看。
        Write-D7GuardSink -Dir $runDir -Sink $d7g
        # ★★ 2026-10-13 裁 A-甲（VD 的 `open` 桶已清空 ⇒ **转硬拒**）：信封判据拒 ⇒ **拒收**（`return 3`，**不写盘**）。
        #   条件 = 唯一开关点 `Resolve-D7HardReject` ∧ sink 实读（⚠ 必须在 `Get-D7Adjudication` **之后**读 —— 同 `d7_guard`"跑过才可读"）。
        if ((Resolve-D7HardReject -Tag 'VERDICT') -and ([int]$d7g['VERDICT.envelope'] -eq 1)) {
            Write-Host "D7_VERDICT_REJECT_HARD: Verdict 信封判据拒 ⇒ **拒收**（裁 A-甲 2026-10-13）[exit 3]"
            return 3
        }
        # ★★ 报数落点**必须在【填充它的那次调用之后】**（2026-10-01 真跑当场抓到：首版把这一行写在
        #   `Get-D7Adjudication` **之前** ⇒ 那时 sink 还是空的 ⇒ `Count -gt 0` 为假 ⇒ **什么都没落盘**，
        #   而夹具只**计数不判序** ⇒ **假绿**）。⇒ 同 `O-139` 的"**顺序承重**"家族；与 `blind` /
        #   `after_chain_guard` 同款"跑过才加"（sink 非空即证跑过）。
        if ($d7g.Count -gt 0) { $review['d7_guard'] = $d7g }
        # D7-P3-1 / O-190：写盘前最后一次取产物哈希（含重试/盲判），再注入事实与判据
        $productAfter = Get-OptionalFileSha256 -Path $product
        $permSection = Get-PermissionSection -BeforeSha $productBefore -AfterSha $productAfter `
            -Capability $capability -Manifest $inputManifest -ManifestState $inputHash.state -InputHash $inputHash.hash `
            -BlindManifest $blindManifest -BlindHash $blindHash -AssertionText $assertionText `
            -Snapshot $judgeSnapshot -Match $loadedMatch
        $review['metadata']['input_manifest'] = $inputManifest
        $review['metadata']['manifest_state'] = $inputHash.state
        if ($inputHash.state -eq 'ok') { $review['metadata']['input_hash'] = $inputHash.hash }
        $review['metadata']['capability'] = $capability
        if ($judgeSnapshot) { $review['metadata']['judge_loaded_snapshot'] = $judgeSnapshot }
        $review['permission'] = $permSection
        Write-Host ("PERM_GUARD: PERM-1=" + $permSection.guard['PERM-1'] + " PERM-2=" + $permSection.guard['PERM-2'] +
                    " PERM-3=" + $permSection.guard['PERM-3'] + " PERM-4=" + $permSection.guard['PERM-4'] + "（灰度：不阻断）")
        $review | ConvertTo-Json -Depth 8 | Set-Content $reviewPath -Encoding utf8
        Write-Host "REVIEW_WRITTEN(advisory,error) $reviewPath"
        if ($callCode -ge 5) { return $callCode }   # NETFAIL(5)/timeout(6)/unparseable(7) surfaced, non-blocking
        return 0
    }

    $evidence = @()
    foreach ($ev in @($judgeObj.evidence)) {
        $evidence += [ordered]@{ anchor = [string]$ev.anchor; hit = [bool]$ev.hit; reasoning = [string]$ev.reasoning }
    }
    $flags = @()
    foreach ($f in @($judgeObj.flags_hit)) { $flags += [string]$f }

    # ── O-92（2026-09-26）：**双盲重推导**（仅卡面 `review-blind: true` 才跑；默认关 ⇒ 行为不变）──
    # 为什么：上面那次评审**看得到原产物 + 原卡** ⇒ "原推理里的跳步会被它再走一遍"（锚定效应）
    #   ⇒ 这正是"证据全对、综合推理错"（形态 III）**拦不住**的结构原因。
    # 做什么：只给「源材料（卡正文）+ 命题（产物里的 ```assertions 机读块）」⇒ 让 judge **独立重推**，
    #   再与原文声明的链**机械对照**（结论一致？步数差？）；结果写进 `review.json` 的 `blind` 段。
    # ⚠ 与主判**同规矩**：提示词出网前同样过 `Resolve-ReviewPrompt`（scrub + 拦截），不绕门面。
    # ⚠ 一切"没跑成"的路径都**显式落 SKIPPED / REJECT / UNPARSEABLE**，**不静默跳过**
    #   —— 否则"卡面想盲判、实际没跑"这件事**没人知道**（O-89 同族：静默 = 假绿）。
    $blindSection = $null
    if ([string]$fm['review-blind'] -eq 'true') {
        $ab = Get-AssertionBlock $productText
        if (-not $ab['ok']) {
            Write-Host ("BLIND_SKIPPED: " + [string]$ab['reason'] + "（**不静默**：卡面要求了盲判但没跑成）")
            $blindSection = [ordered]@{ status = 'SKIPPED'; reason = [string]$ab['reason'] }
        }
        else {
            # D7-P3-1 / O-190：盲判行的输入面（断言块文本；PERM-3 规则 6）
            # ★ RULE-5 复审 finding#2（2026-12-12）：此文本是 blindHash 的**哈希输入** ⇒ 与 manifest 同纪律，
            #   **禁用 ConvertTo-Json**（跨 PS 版本转义不同 ⇒ 哈希不可复算，Step 6 F4 同族）。
            # ★★ RULE-5 Round2 复审（2026-12-12）：Round1 的 `[string]$_` 强转修复是**错误修复** ——
            #   Get-AssertionBlock 元素是 ConvertFrom-Json 的 PSCustomObject（非字符串）⇒ 强转产出
            #   PS 内部形态（@{...}、属性顺序不定）⇒ 哈希与断言内容脱钩、跨版本不可复算。
            #   ⇒ 改纯函数 `ConvertTo-AssertionBlockText`（冻结 4 键 id/conclusion/op/sources、
            #   固定顺序、手工 JSON、不含 chain——与 Build-BlindPrompt 判官输入面同源）。
            $assertionText = ConvertTo-AssertionBlockText $ab['assertions']
            $blindEntry = New-ManifestEntry -Role 'assertions' -Name 'assertions' `
                -Sha256 ('sha256:' + (Get-Sha256Text $assertionText)) `
                -Bytes ([Text.Encoding]::UTF8.GetByteCount($assertionText)) `
                -OriginalChars $assertionText.Length -JudgeChars $assertionText.Length -Projection 'assertions-digest'
            $blindManifest = @($blindEntry); $blindHash = $blindEntry.sha256
            $blindPrompt = Build-BlindPrompt -fm $fm -assertions $ab['assertions'] -runId $runName
            $brp = Resolve-ReviewPrompt -prompt $blindPrompt -sensitivity $sens
            if ($brp['action'] -eq 'reject') {
                Write-Host ("BLIND_REJECT: " + [string]$brp['reason'] + "（与主判同规矩：命中即拦截，不做抹除）")
                $blindSection = [ordered]@{ status = 'REJECT'; reason = [string]$brp['reason'] }
            }
            else {
                # ── D7-P3-2（2026-12-13）：盲判**逐判官**（N>1）──────────────────────
                # ★ 输入面（断言块 / blindPrompt / scrub 后文本）与判官无关 ⇒ **构造一次共享**；
                #   每判官只留**回包侧**差异（verdicts / needs_arbitration）。
                #   ⚠ 复制 N 份输入面 = 同一事实 N 个定义点（本仓头号失败形态）。
                $blindTargets = @()
                if ($judgesN -le 1) {
                    $blindTargets = @([pscustomobject]@{ alias = [string]$judgeAlias; judge = $judge; tp = $trimProfile })
                }
                else {
                    foreach ($r in @($judgeRuns | Where-Object { [string]$_['status'] -eq 'ok' })) {
                        $bj = Resolve-Judge ([string]$r['alias'])
                        $blindTargets += [pscustomobject]@{ alias = [string]$r['alias']; judge = $bj
                                                            tp = (Get-JudgeTrimProfile -Transport ([string]$bj['type'])) }
                    }
                }
                $blindStats = @()
                foreach ($bt in $blindTargets) {
                    $braw = $null
                    $blindFacts = @{}
                    try { $braw = Invoke-Judge -judge $bt.judge -prompt $brp['prompt'] -timeoutS $rt -TrimProfile $bt.tp -Facts $blindFacts }
                    catch { $braw = $_.Exception.Message }
                    $bobj = ConvertFrom-JudgeOutput $braw
                    if (-not $bobj) {
                        Write-Host ("BLIND_UNPARSEABLE[" + $bt.alias + "]: 盲判回复不可解析 ⇒ 记 UNPARSEABLE（**不算通过**）")
                        $blindStats += [ordered]@{ alias = $bt.alias; id = [string]$bt.judge['id']; status = 'UNPARSEABLE'
                                                   n = 0; needs_arbitration = 0; verdicts = @() }
                        continue
                    }
                    $cmp = @(Compare-AssertionChains -claimed $ab['assertions'] -blind $bobj.verdicts)
                    $need = @($cmp | Where-Object { $_.state -in @('CONFLICT', 'STEP_GAP_OPEN', 'NO_PROBE', 'UNCERTAIN') }).Count
                    Write-Host ("BLIND_DONE[" + $bt.alias + "]: n=" + @($ab['assertions']).Count + " 需仲裁=" + $need +
                                "（states: " + ((@($cmp | ForEach-Object { $_.state }) | Sort-Object -Unique) -join ',') + "）")
                    $blindStats += [ordered]@{ alias = $bt.alias; id = [string]$bt.judge['id']; status = 'DONE'
                                               n = @($ab['assertions']).Count; needs_arbitration = $need; verdicts = $cmp }
                }
                if ($judgesN -le 1) {
                    # N=1：保持原形状（DONE = status/n/needs_arbitration/verdicts；失败 = status/reason）
                    $one = $blindStats[0]
                    if ([string]$one['status'] -eq 'DONE') {
                        $blindSection = [ordered]@{
                            status = 'DONE'; n = [int]$one['n']
                            needs_arbitration = [int]$one['needs_arbitration']
                            # ⚠ 状态词义见 `Compare-AssertionChains`：**机器不产出 CLOSED**（不静默降级）
                            verdicts = @($one['verdicts'])
                        }
                    } else {
                        $blindSection = [ordered]@{ status = 'UNPARSEABLE'; reason = '盲判回复不可解析' }
                    }
                }
                else {
                    $nDone = @($blindStats | Where-Object { [string]$_['status'] -eq 'DONE' }).Count
                    $top = if ($nDone -eq $blindStats.Count) { 'DONE' } elseif ($nDone -gt 0) { 'PARTIAL' } else { 'UNPARSEABLE' }
                    $sum = 0
                    foreach ($s in $blindStats) { $sum += [int]$s['needs_arbitration'] }
                    $blindSection = [ordered]@{
                        status = $top
                        n = @($ab['assertions']).Count
                        needs_arbitration = $sum          # 各判官之和（总需仲裁面）
                        judges = @($blindStats)
                    }
                    Write-Host ("BLIND_COUNCIL: status=" + $top + " done=" + $nDone + "/" + $blindStats.Count + " 需仲裁合计=" + $sum)
                }
            }
            # ★★ RULE-5 Round3 复审（2026-12-12）：输入面声明完整性 ——
            #   ① 只有"真构造了判官输入面"（$blindManifest 非空）才落 manifest：SKIPPED（没跑）
            #      分支此前也执行本语句，靠 `ConvertTo-Json` 吞 null 兜底（隐式依赖，实测 COUNT=1 但落盘无键）。
            #   ② Build-BlindPrompt 实际喂的是 TASK + CARD_BODY + ASSERTIONS ⇒ 只声明 assertions
            #      会让复算者以为 task/body 不在输入面 ⇒ 补 input_scope 显式声明覆盖面。
            #   ③ 补 prompt_sha256 = 判官**实际收到**的 scrub 后全文哈希（$brp['prompt']；非 $blindPrompt 原串）
            #      ⇒ "判官到底看到了什么"从"靠推"变成"可复算"。
            if ($blindSection -and $blindManifest) {
                $blindSection['input_manifest'] = @($blindEntry)
                $blindSection['input_scope'] = @('assertions', 'card(task,body)')
                # REJECT 表示提示词从未发送 ⇒ 不写「实际收到文本」哈希（Round5 #R15）。
                if ($brp['action'] -eq 'send') { $blindSection['prompt_sha256'] = 'sha256:' + (Get-Sha256Text ([string]$brp['prompt'])) }
            }
        }
    }

    $review = [ordered]@{
        task = $fm['task']; run_id = $runName; card = $card
        output = [ordered]@{
            score = [string]$judgeObj.score
            pass = [bool]$judgeObj.pass
            evidence = $evidence
            flags_hit = $flags
            conclusion = [string]$judgeObj.conclusion
        }
        metadata = [ordered]@{
            judge_alias = $judgeAlias; judge_model = $judge['id']; temperature = 0; seed = $seed
            prompt_hash = "sha256:$promptHash"; elapsed_s = $elapsed; review_gate = 'false'
            call_code = $callCode; retries = $retries
        }
    }
    # O-92: `blind` 段**仅在跑过时才加** ⇒ 关掉开关时 `review.json` 的 schema **与本批之前完全一致**
    #   （存量 review.json 不受影响；也避免给所有卡加一个恒为 null 的字段制造噪音）。
    if ($blindSection) { $review['blind'] = $blindSection }
    # D7-P2-1（2026-09-26）：**L1 事实随 L2 产物留档** —— 让"这个语义结论是在什么机械面上得到的"
    #   可被机器读到（而不是只有 exit code）。`record_sha256` 同时是"L2 未改写 L1 记录"的可判凭据。
    $review['l1'] = $l1Section
    # D7-P2-2（2026-09-26）：**结论契约**随产物留档 —— 让"判官说了什么、是否合契约、意见落在哪一行"
    #   机器可读（`merged.judges` 同时暴露**输入规模** ⇒ 单判官不会被误读成"多家共识"）。
    $review['contract'] = $ccSection
    # D7-P3-2（2026-12-13）：N>1 的 Council 事实（N=1 时**不落**这些键 ⇒ schema 逐字不变）——
    #   `judges[]` = 每判官一行（gate_rejected 的剔除原因由 status 自证）；`judges_partial` 只在部分失败时出现。
    if ($judgesN -gt 1) {
        $review['metadata']['judges_planned'] = $judgesN
        $review['judges'] = @($councilAll | ForEach-Object { ConvertTo-JudgeRunEntry -Run $_ })
        if ($councilOutcome -and $councilOutcome.partial) {
            $review['contract']['judges_partial'] = [ordered]@{
                planned = [int]$councilOutcome.planned
                succeeded = [int]$councilOutcome.succeeded
                failed = @($councilOutcome.failed)
            }
        }
    }
    # D7-P3-1（2026-09-26）：**不得自审**的事实随产物留档（判官/产出者各自的模型 + 是否放行）
    $review['self_review_guard'] = $sgSection
    if ($tenantSection) { $review['adjudicator'] = $tenantSection }   # D6⑥⑤：跨租户事实留档（与失败路同一处置）
    # O-140 裁【甲】：显式通道留痕（与失败路**同一处置**；不走通道时 schema 不变）
    if ($acSection) { $review['after_chain_guard'] = $acSection }

    # ── ★★ 甲（2026-10-01）：**P4a/P4b/P5 在【写盘之前】跑**（与上面那条失败路**同一处置**）───────
    # ★ 只**登记事实**：`review` 仍是 advisory ⇒ 本调用**不改**退出码（下面仍 `return 0`）。
    # ★ B3：`-ExecHost` = run 记录的**产出机**（与失败路**同一来源** ⇒ 两侧事实同源）。
    # ⚠ 归零纪律：返回值即该段 ⇒ **具名赋值**（裸跑会往管道吐对象，污染 `Invoke-Review` 的返回）。
    $review['d7_verdict'] = Get-D7Adjudication -L1Section $l1Section -CcSection $ccSection `
        -ExitCode 0 -L2Ran $true -Card $card -ExecHost ([string]$l1Record.exec_host) `
        -GuardSink $d7g
    # ★★ 2026-10-13 裁 A-甲（VD 的 `open` 桶已清空 ⇒ **转硬拒**）：信封判据拒 ⇒ **拒收**（`return 3`，**不写盘**）。
    #   条件 = 唯一开关点 `Resolve-D7HardReject` ∧ sink 实读（⚠ 必须在 `Get-D7Adjudication` **之后**读 —— 同 `d7_guard`"跑过才可读"）。
    #   ⚠ 本检查放在**写盘行之前** ⇒ "拒收"= **不落盘**（该次产物不被接受）。（夹具 `b3-51` 钉此顺序）
    if ((Resolve-D7HardReject -Tag 'VERDICT') -and ([int]$d7g['VERDICT.envelope'] -eq 1)) {
        Write-Host "D7_VERDICT_REJECT_HARD: Verdict 信封判据拒 ⇒ **拒收**（裁 A-甲 2026-10-13）[exit 3]"
        return 3
    }
    # ★ 报数落点**在填充它的调用之后**（顺序承重，同 `O-139`；与失败路**同一处置**）
    if ($d7g.Count -gt 0) { $review['d7_guard'] = $d7g }
    # D7-P3-1 / O-190：写盘前最后一次取产物哈希（**含盲判**），再注入事实与判据（M2）
    $productAfter = Get-OptionalFileSha256 -Path $product
    $permSection = Get-PermissionSection -BeforeSha $productBefore -AfterSha $productAfter `
        -Capability $capability -Manifest $inputManifest -ManifestState $inputHash.state -InputHash $inputHash.hash `
        -BlindManifest $blindManifest -BlindHash $blindHash -AssertionText $assertionText `
        -Snapshot $judgeSnapshot -Match $loadedMatch
    $review['metadata']['input_manifest'] = $inputManifest
    $review['metadata']['manifest_state'] = $inputHash.state
    if ($inputHash.state -eq 'ok') { $review['metadata']['input_hash'] = $inputHash.hash }
    $review['metadata']['capability'] = $capability
    if ($judgeSnapshot) { $review['metadata']['judge_loaded_snapshot'] = $judgeSnapshot }
    $review['permission'] = $permSection
    Write-Host ("PERM_GUARD: PERM-1=" + $permSection.guard['PERM-1'] + " PERM-2=" + $permSection.guard['PERM-2'] +
                " PERM-3=" + $permSection.guard['PERM-3'] + " PERM-4=" + $permSection.guard['PERM-4'] + "（灰度：不阻断）")
    $review | ConvertTo-Json -Depth 8 | Set-Content $reviewPath -Encoding utf8
    Write-Host "REVIEW_WRITTEN(advisory) $reviewPath"
    Write-Host ("REVIEW score=" + $review.output.score + " pass=" + $review.output.pass + " judge=" + $judge['id'] + " elapsed_s=" + $elapsed)
    return 0   # advisory: score=不合格 does NOT block; exit 0 signals commit (O-16 closed)
}

# ---------------- O-80 batch dispatcher (2026-09-26) ----------------
# 批次派发 = "**多张不同卡并发**"（§40.4 的头号瓶颈；落档见 docs/DEV-LOG-014 §42）。
#
# ⚠⚠ **三条硬约束（写在最前面，防被后人顺手改掉）**:
#   ① **不新增脚本**（ADR-0004「统一管理入口为唯一管理面」；ADR-0006 实施记录同口径:
#      "本 ADR **未新增脚本**, 均为既有资产的改动"）⇒ 本能力做成 agent-cli.ps1 的**新 verb `batch`**,
#      落进既有 `$Command` 派发链, **不建第二个入口脚本**。
#   ② **顶层 param() 块在本环境加不了新参数**（见本文件 `task` 分支里那条实测记录）
#      ⇒ 输入**复用既有 `--card <清单文件>`**；三个开关走 **env 桥**（既有先例: `AGENT_AUTO_FALLBACK`）。
#      ⇒ ⚠ **这是环境限制下的权宜, 不是设计偏好**: 若将来 param 块可扩, 应把三个 env 升为正式参数。
#   ③ **本 verb 刻意简单: 每站内部串行 · 站间并行**（并行度 = 站数 ≤ 3）。
#      为什么: 同站串行 ⇒ **天然零锁冲突、零 `exit 3`**（实测: 排他卡在共享持有者存在时**快速拒**, 见 O-78），
#      而"跨站各 1"正是**实测过的真并行形态**（跨站独立 key）。⇒ 把"锁语义"整个移出 v1 才换得**可验证性**。
#
# ★ **子进程 stdin / 输出（O-79 的教训）**: 本 verb 用 **Start-Job + 原生调用**，**不自己起 `ProcessStartInfo`**
#   ⇒ 站级 job 内的调用是普通 PS 调用；`agent-cli` 内部的 ssh 已由 `Invoke-CappedSsh` 做
#   `RedirectStandardInput` + 立即 `Close()`（O-79 修复）⇒ **不在本层重复造一遍**（重复造 = 两处真值）。
#   真跑判据含 **0 个 `SSH_PROBE_TIMEOUT`**（§42.6 V7）。
#   另: 输出走 **Start-Job 的内存缓冲 + 落日志文件**，**不用 OS 管道收集** ⇒ 不触发"大输出撑爆缓冲 ⇒ 死锁"。
$Script:BATCH_PER_STATION = 1      # 每站最多**并发**几张（v1 只支持 1 = 只跨站并行）
$Script:BATCH_TIMEOUT_S = 2400     # 单卡墙钟上限（超时 ⇒ Stop-Job 并**显式记为未完成**，绝不静默）
function Invoke-BatchTask {
    param([string]$proj, [string]$listFile, [string]$model, [string]$sensitive, [string]$type)
    $perStation = $Script:BATCH_PER_STATION
    if ($env:AGENT_BATCH_PER_STATION) { $perStation = [int]$env:AGENT_BATCH_PER_STATION }
    $capS = $Script:BATCH_TIMEOUT_S
    if ($env:AGENT_BATCH_TIMEOUT_S) { $capS = [int]$env:AGENT_BATCH_TIMEOUT_S }
    $dry = ($env:AGENT_BATCH_DRYRUN -eq '1')
    # v1 边界: 每站串行 ⇒ 每站并发恒为 1。>1 **显式拒绝**（不许静默按 1 跑 —— 那才是"把两件事说成一件"）。
    if ($perStation -ne 1) {
        Write-Host "BATCH_ABORT: AGENT_BATCH_PER_STATION=$perStation —— v1 只支持 1（每站串行）。"
        Write-Host "  同站多卡并发虽已实测可行（见 DEV-LOG-014 §41），但会引入锁语义 ⇒ 属 v2，不在本批范围。"
        return 2
    }
    if (-not $listFile -or -not (Test-Path $listFile)) { Write-Host "BATCH_ABORT: 清单文件不存在(未给 --card 或路径错): $listFile"; return 2 }
    if (-not $Script:PROJECTS.ContainsKey($proj)) { Write-Host "BATCH_ABORT: 未知 proj: $proj"; return 2 }

    # 1) 解析清单（`#` 注释与空行忽略；行内可选 `station=A|B|C` / `model=<别名>`）
    #   ⚠ O-127 (2026-09-30 实测踩到): **必须显式 `-Encoding UTF8`** —— 本仓清单都是
    #     **BOM-less UTF-8**，而 PS 5.1 的裸 `Get-Content` 会按**系统 ANSI(GBK)** 解码
    #     ⇒ 中文注释的某些字节对会把**换行吃掉** ⇒ 相邻两行**并成一行** ⇒ 卡行被并进上一行注释
    #     ⇒ 该行以 `#` 开头 ⇒ 被当注释跳过 ⇒ **清单解析出 0 行** +
    #     `BATCH_ABORT: 清单里没有可解析的行`（错报位置离病因很远）。
    #     ★ 实测（`batches/o124-pref.txt` 首版）: 25 行被读成 **16** 行、kept=**0**。
    #     ⚠ 既有清单"能用"只是**碰巧**（注释里恰好没有那类字节对）—— 不是约定。
    $items = @(); $ln = 0
    foreach ($raw in @(Get-Content -LiteralPath $listFile -Encoding UTF8)) {
        $ln++
        $line = ("$raw").Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        $tok = @($line -split '\s+')
        $card = $tok[0]; $st = ''; $md = ''; $at = ''
        for ($i = 1; $i -lt $tok.Count; $i++) {
            if ($tok[$i] -match '^(?i)station=(A|B|C)$') { $st = $Matches[1].ToUpper() }
            elseif ($tok[$i] -match '^(?i)model=(.+)$') { $md = $Matches[1] }
            elseif ($tok[$i] -match '^(?i)attach=(.+)$') { $at = $Matches[1] }
        }
        $err = ''
        if (-not (Test-Path $card)) { $err = 'CARD_NOT_FOUND' }   # ★ 单项 fail-fast: 该行标错, **不整批崩**
        elseif ($at -and -not (Test-Path $at)) { $err = 'ATTACH_NOT_FOUND' }
        # ★ 解析成**绝对路径**: job（Start-Job）的 cwd **不是**仓库根 ⇒ 相对路径在子进程里解析不到（实测: 子进程零输出）
        $abs = ''; $absAt = ''
        if (-not $err) { $abs = (Resolve-Path -LiteralPath $card).Path }
        if ($at -and (Test-Path $at)) { $absAt = (Resolve-Path -LiteralPath $at).Path }
        # O-90（2026-09-26）**流程前置**（批量侧）：逐卡看它自己的 `require-gate`。
        #   ⚠ 与既有 `CARD_NOT_FOUND` / `ATTACH_NOT_FOUND` 同规矩 = **单项 fail-fast**
        #     （该行标错，**不整批崩**）—— 批量的语义是"能跑的照跑，跑不了的标出来"。
        #   ⚠ 同一进程内**同门禁名只跑一次**（`Invoke-GateCheck` 内置复用表）⇒ N 张卡不会跑 N 次。
        if (-not $err -and $abs) {
            $fmB = Get-FrontMatter $abs
            $rgB = [string]$fmB['require-gate']
            if ($rgB -and -not (Invoke-GateCheck -Name $rgB -Card $abs)) { $err = 'GATE_BLOCK' }
        }
        $items += [pscustomobject]@{ line = $ln; card = $card; cardAbs = $abs; attach = $at; attachAbs = $absAt; station = $st; model = $md; err = $err; station_used = ''; host = '' }
    }
    if ($items.Count -eq 0) { Write-Host "BATCH_ABORT: 清单里没有可解析的行"; return 2 }

    # 2) 分配: 钉站的用它; 未钉站的按"当前最少"轮转（3 张卡 ⇒ A/B/C 各一）
    $counts = @{ A = 0; B = 0; C = 0 }
    foreach ($it in $items) {
        if ($it.err) { continue }
        if ($it.station) { $it.station_used = $it.station }
        else {
            $pick = 'A'; $min = [int]::MaxValue
            foreach ($s in @('A', 'B', 'C')) { if ($counts[$s] -lt $min) { $min = $counts[$s]; $pick = $s } }
            $it.station_used = $pick
        }
        $counts[$it.station_used]++
        # ★ 钉站落地方式 = **既有 `--remotehost`**（接受 host 串）⇒ 这里就用既有 `Get-TargetHost` 把站字母
        #   换成 host 串。**为什么必须真钉**（而不是只做"计划"）: 不钉 ⇒ 每张卡都按默认路由走同一站 ⇒ 计划是
        #   "跨站各 1"、现实是"全挤一站" ⇒ **计划与现实不一致**（本仓最恨的形态）。钉死后 **plan == reality** 可判。
        $it.host = Get-TargetHost $it.station_used
    }

    Write-Host "BATCH_PLAN: 行=$($items.Count) · 可用=$(($items | Where-Object { -not $_.err }).Count) · 站分配 A=$($counts['A']) B=$($counts['B']) C=$($counts['C'])"
    foreach ($it in $items) {
        if ($it.err) { Write-Host ("  L{0}  {1}  <{2}>" -f $it.line, $it.card, $it.err) }
        else { Write-Host ("  L{0}  {1}  -> {2} ({3}){4}" -f $it.line, $it.card, $it.station_used, $it.host, $(if ($it.model) { " model=$($it.model)" } else { '' })) }
    }
    if ($dry) { Write-Host "BATCH_DRYRUN: 已打印分配表，未派发任何任务"; return 0 }

    # 3) 派发: 每站一个 job（站间并行）、站内**串行**
    $exe = Join-Path $Script:REPO_ROOT 'ops\station-bin\agent-cli.ps1'
    $byStation = @{}
    foreach ($it in ($items | Where-Object { -not $_.err })) {
        if (-not $byStation.ContainsKey($it.station_used)) { $byStation[$it.station_used] = @() }
        $byStation[$it.station_used] += , $it
    }
    # 日志目录**先建**：job 内**边跑边追加** ⇒ 站级超时被 Stop-Job 强杀时，已完成卡的部分仍留得下来
    $batchTs = Get-Date -Format 'yyyyMMddHHmmss'
    $logDir = Join-Path (Join-Path $Script:PROJECTS[$proj] 'agent-out') "_batch\$batchTs"
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    Write-Host "BATCH_LOGS: $logDir（本批日志目录；残留位置已登记 §42.6 V8）"
    $jobs = @()
    foreach ($st in @($byStation.Keys)) {
        $logFile = Join-Path $logDir "st-$st.log"
        $jobs += [pscustomobject]@{ station = $st; cards = $byStation[$st]; logFile = $logFile; job = (Start-Job -ScriptBlock {
            param($exe, $proj, $cards, $model, $sensitive, $type, $logFile, $repoRoot)
            Set-Location $repoRoot   # ★ job 的 cwd 不是仓库根 ⇒ 显式设回（否则相对路径/子进程行为都可能偏）
            $out = @()
            foreach ($c in $cards) {
                # ★★ 必须用**哈希表 splat**（按名绑定）而**不是数组 splat**: 数组 splat `& $exe @arr` 只按
                #   **位置**传参 ⇒ 里面的 `-card` 会被当成"位置参数值" ⇒ 实测报
                #   `找不到接受实际参数"-card"的位置形式参数`（子进程秒退、0 个 runDir、日志里只有 marker）。
                #   另一坑（同族，已一并避开）: **`--card` 双横线**也会报同一错 —— PS 把 `--` 当参数解析终止。
                $h = @{ Command = 'task'; Proj = $proj; Card = $c.cardAbs }
                if ($c.host) { $h.RemoteHost = $c.host }   # 钉站（父进程已把站字母换成 host 串）
                if ($c.model) { $h.Model = $c.model } elseif ($model) { $h.Model = $model }
                # 逐卡附件（清单 key `attach=<path>`）—— 传**绝对路径**（同卡路径的理由）
                if ($c.attachAbs) { $h.Attach = @($c.attachAbs) }
                if ($sensitive) { $h.Sensitivity = $sensitive }
                if ($type) { $h.Type = $type }
                # ★★ `*>&1` 而不是 `2>&1`: `agent-cli` 的进度行多数是 **`Write-Host`**（= 信息流 6），
                #    `2>&1` 抓不到它们 ⇒ 实测日志里只有 marker、**一行子进程输出都没有**。
                $o = & $exe @h *>&1
                $rc = $LASTEXITCODE
                if ($null -eq $rc) { $rc = 'NA' }   # 子进程没跑起来 ⇒ **不许当成 0**
                $blk = @("=== CARD $($c.card) rc=$rc ===")
                foreach ($l in @($o)) { $blk += "$l" }
                # ★ 边跑边落盘（不是最后一次性写）: 站级超时会 Stop-Job **强杀** ⇒ 只有已写下的救得回来
                $blk | Add-Content -Path $logFile -Encoding utf8 -ErrorAction SilentlyContinue
                $out += $blk
            }
            $out
        } -ArgumentList $exe, $proj, $byStation[$st], $model, $sensitive, $type, $logFile, $Script:REPO_ROOT) }
    }
    Write-Host "BATCH_DISPATCH: 站数=$($jobs.Count) · 并发度=$($jobs.Count)（每站串行）"
    foreach ($j in $jobs) {
        $cap = $capS * @($j.cards).Count + 120
        if (-not (Wait-Job -Job $j.job -Timeout $cap)) {
            Write-Host "BATCH_STATION_TIMEOUT: 站 $($j.station) 超 $(($cap))s ⇒ Stop-Job（该站未完成的卡将显式标为未完成）"
            Stop-Job -Job $j.job 2>$null
        }
    }
    # 4) 汇总（判据**以 runDir 为真值**；子进程输出只作旁证 —— 与本仓"看件不看日志"一致）
    #   ⚠ 从**日志文件**读，不用 `Receive-Job`：子进程失败会产生 ErrorRecord，而 `Receive-Job` 会把错误流
    #     重新抛出 ⇒ 在 EAP=Stop 下**一次子进程失败就打断整批汇总**（实测踩到）。★ 这正是"单项 fail-fast、
    #     不整批崩"的机制层要求。
    $bad = 0
    foreach ($j in $jobs) {
        $txt = @()
        if (Test-Path $j.logFile) { $txt = @(Get-Content $j.logFile -ErrorAction SilentlyContinue) }
        # ★ O-116（2026-09-29）: 站级日志**一次切成"卡 → 块"**（块首 = 派发段写的 marker `=== CARD <卡> rc=<rc> ===`）。
        #   下面逐卡取值**必须只在本卡的块内** —— 站级日志是"多卡**顺序追加**"（同站串行 ⇒ 一个 log 里 N 张卡首尾相接），
        #   在**整站**日志里取 `TASK_DONE`/`RUNSTAMP` 的末行 ⇒ **每张卡都拿到末卡的值** ⇒ 用**末卡**的 runDir
        #   读 `.agent-run.json` ⇒ 覆盖逐卡 rc ⇒ **判决级假绿**。
        #   一手实证（3 卡同钉 B）：`xrev2` 真 `rc=1` / 站级日志 `TASK_RC=9` / 产物缺失，而官方汇总三行**同一个 runDir**
        #   （末卡 `xrev3` 的）+ `exit=0` + `BATCH_DONE: 失败或未完成=0`。（同族 = O-57 跨 run 证据错配。）
        $blocks = @()
        $curBlk = $null
        foreach ($l in $txt) {
            if ("$l" -match '^=== CARD (.+) rc=.* ===\s*$') {
                $curBlk = [pscustomobject]@{ card = $Matches[1]; lines = @() }
                $blocks += $curBlk
            } elseif ($null -ne $curBlk) { $curBlk.lines += "$l" }
        }
        foreach ($c in @($j.cards)) {
            $mark = $txt | Where-Object { "$_" -like "=== CARD $($c.card) rc=*" } | Select-Object -Last 1
            if (-not $mark) {
                Write-Host ("  [未完成] {0} st={1} ⇒ 站级超时/中止（**不许当作失败或成功**，需人查）" -f $c.card, $j.station)
                $bad++; continue
            }
            # ⚠ rc 解析必须**不崩**且**不许把"没退出码"当 0**: 子进程没跑起来时 marker 里 rc= 是空的（实测踩到，
            #   一次强转 `[int]` 就把整批汇总打断了）⇒ 用 TryParse + 走"未完成"分支。
            $rcTxt = ("$mark" -replace '^.*rc=', '') -replace ' ===\s*$', ''
            $rc = -1
            if (-not [int]::TryParse($rcTxt.Trim(), [ref]$rc)) {
                Write-Host ("  [未完成] {0} st={1} ⇒ 子进程未给出退出码(rc='{2}') —— **不许当作成功**" -f $c.card, $j.station, $rcTxt)
                $bad++; continue
            }
            # ★ O-116: `TASK_DONE`/`RUNSTAMP` **只在本卡的块内**取（见上面切块段）—— 取整站日志的末行
            #   ⇒ 每卡都拿到**末卡**的值（实测：3 卡同 runDir、真失败的卡被判 `exit=0`）。
            $cb = @($blocks | Where-Object { $_.card -eq $c.card } | Select-Object -Last 1)
            $clines = if ($cb.Count -gt 0) { @($cb[0].lines) } else { @() }
            $done = $clines | Where-Object { "$_" -like '*TASK_DONE dir=*' } | Select-Object -Last 1
            $runDir = ''; $exitReal = $rc; $exitSrc = 'log'
            if ($done -and ("$done" -match 'TASK_DONE dir=(\S+)')) {
                $runDir = $Matches[1]
                # ★★ 真值源 = **`.agent-run.json`（有点前缀！）** —— 本轮曾误写成 `run.json` ⇒ 该文件**永不存在**
                #   ⇒ `Test-Path` 恒假 ⇒ **静默回落到日志里的 rc**，而我对外声称"判据以 runDir 为真值"。
                #   实测（2026-09-26 检查时发现）: 三卡 runDir 里都只有 `.agent-run.json`（含 exit_code/status/**accept**）。
                #   ⚠ 回落到日志时**必须显式标 `src=log`** —— 否则就是"看起来更硬的真值源其实没读到"。
                # ★ 2026-09-26 就地补一刀：读的路径修好了，但**对外标签还写着 `run.json`** ⇒
                #   汇总里打 `src=run.json` 而实际读的是 `.agent-run.json` = **标签在说谎**
                #   （O-81 的同族，只差一层：上次错的是"读哪"，这次错的是"说读了哪"）。
                $rj = Join-Path $runDir '.agent-run.json'
                if (Test-Path $rj) {
                    try { $exitReal = [int]((Get-Content $rj -Raw | ConvertFrom-Json).exit_code); $exitSrc = '.agent-run.json' } catch { }
                }
            }
            $stamp = ''
            $s2 = $clines | Where-Object { "$_" -like '*RUNSTAMP:*' } | Select-Object -Last 1
            if ("$s2" -match 'RUNSTAMP: (\d+)') { $stamp = $Matches[1] }
            if ($exitReal -ne 0) { $bad++ }
            # ★ O-124 (2026-09-30): `st=` **必须报实际站** —— `local-only` 档下 claude 会自己按
            #   "引擎就绪顺序"选站（实测三次全落 A 而报告打 A/B/C）⇒ 只报"请求的站"就是**报告在说谎**。
            #   实际站取不到（`Get-ActualStation` 返回 ''）时**如实回落**请求值、**不假装知道**。
            $stActual = Get-ActualStation -Lines $clines
            $stLabel = if ($stActual -and $stActual -ne $j.station) { "$stActual(req=$($j.station))" } else { $j.station }
            Write-Host ("  {0,-52} st={1} ts={2} exit={3} src={5} runDir={4}" -f $c.card, $stLabel, $stamp, $exitReal, $runDir, $exitSrc)
        }
    }
    foreach ($j in $jobs) { Remove-Job -Job $j.job -Force 2>$null }
    $errLines = @($items | Where-Object { $_.err }).Count
    Write-Host "BATCH_DONE: 卡=$($items.Count) · 失败或未完成=$bad · 清单错行=$errLines"
    if ($bad -gt 0 -or $errLines -gt 0) { return 1 }
    return 0
}

# ---------------- entry ----------------
# ⚠ W2 (2026-09-22): 下面**每一处** `exit` 都必须过 `Resolve-ExitCode` —— 被调函数(Invoke-Task/Review/…)
#   的返回值可能是**数组**(体内残留管道输出, 实测过一次), 而 `exit $数组` 会让**进程 rc 恒为 0**
#   ⇒ 自动化会把"策略拒绝/超时"读成"成功"。新增子命令时**照此写**; 夹具对它设了计数断言(防漏)。
try {
    if ($Command -eq 'workspace') {
        $act = if ($Create) { 'create' } elseif ($Sync) { 'sync' } elseif ($Archive) { 'archive' } else { 'create' }
        if (-not $Proj) { $Proj = $env:AGENT_CLI_PROJ }
        Invoke-Workspace -proj $Proj -act $act -type $Type -Station $HostName
        exit 0
    }
    elseif ($Command -eq 'route') {
        # M3 router diagnostic (A8). usage: agent-cli route --model <name> [--sensitivity <x>]
        #   [--complexity <auto|short|standard|long> --task-type <code|reason|concept|numeric|doc>]  # 6.4 profile dry-run
        if (-not $Model) { Write-Host 'usage: agent-cli route --model <alias|full-id> [--sensitivity public|sanitized|local-only] [--complexity <auto|short|standard|long>] [--task-type <code|reason|concept|numeric|doc>]'; exit 2 }
        $code = Invoke-Router -model $Model -sensitivity $Sensitivity
        if ($code -eq 0 -and ($Complexity -or $TaskType)) {
            $prof = Resolve-Profile -model $Model -complexity $Complexity -taskType $TaskType -EngineCtx $EngineCtxHint
        if ($EngineCtxHint -gt 0) { Write-Host "ENGINE_CTX_HINT=$EngineCtxHint (test clamp)" }
            Write-Host "PROFILE: profile=$($prof.profile) ctx=$($prof.context) max_out=$($prof.max_output) thinking=$($prof.thinking) template=$($prof.template) reasoning=$($prof.reasoning_format) flavor=$($prof.flavor) ($($prof.source))"
        }
        exit (Resolve-ExitCode $code)
    }
    elseif ($Command -eq 'lock') {
        # M4 lock/state diagnostic (A9/A10). usage: agent-cli lock <proj> --acquire|--release|--status [--hold <s>]
        if (-not $Act) { Write-Host 'usage: agent-cli lock <proj> --acquire [--hold <s>] | --release | --status'; exit 2 }
        if (-not $Proj) { $Proj = $env:AGENT_CLI_PROJ }
        # D167: env bridge (top-level param block is frozen in PS5.1 - see Invoke-Task note).
        $workerEntry = ($env:AGENT_WORKER_ENTRY -eq '1')
        $stationLock = ($env:AGENT_STATION_LOCK -eq '1')
        $stationMode = [string]$env:AGENT_STATION_LOCK_MODE
        $code = Invoke-LockState -act $Act -proj $Proj -hold $Hold -hostName $RemoteHost -WorkerEntry:$workerEntry -StationLock:$stationLock -Mode $stationMode
        exit (Resolve-ExitCode $code)
    }
    elseif ($Command -eq 'task') {
        # M2 full chain. usage: agent-cli task <proj> --card <task.md> [--model <m>] [--sensitivity <x>] [--complexity <auto|short|standard|long>] [--task-type <code|reason|concept|numeric|doc>]
        # O-15/AUDIT: 自动 fallback 的**显式开关走 env `AGENT_AUTO_FALLBACK=1`**(默认关、显式开启)。
        #   ⚠ 不放顶/函数单项 switch 到脚本 param(): 实测 top-level param 块在此 PS5.1 环境**无法再新增一个
        #   param**(pristine HEAD 单加一行也报 Missing-')') ⇒ 走 Invoke-Task 的**函数级** switch, 由 env 桥接。
        $autoFb = ($env:AGENT_AUTO_FALLBACK -eq '1')
        $code = Invoke-Task -proj $Proj -card $Card -model $Model -sensitive $Sensitivity -type $Type -hostName $RemoteHost -attach $Attach -complexity $Complexity -taskType $TaskType -SlotAllowBusy:$SlotAllowBusy -cli $Cli -AutoFallback:$autoFb
        exit (Resolve-ExitCode $code)
    }
    elseif ($Command -eq 'split') {
        # O-26 Split-Dispatcher. usage: agent-cli split <proj> --card <master.md> [--model <m>] (master card must declare decompose: ordered list)
        $code = Invoke-SplitTask -proj $Proj -card $Card -model $Model -sensitive $Sensitivity -type $Type -complexity $Complexity -taskType $TaskType -SlotAllowBusy:$SlotAllowBusy -cli $Cli -attach $Attach
        exit (Resolve-ExitCode $code)
    }
    elseif ($Command -eq 'review') {
        # O-16 review ring (advisory). usage: agent-cli review <proj> --card <task.md> [--run-id <ts>] [--model <judge-alias>] [--overwrite] [--allow-l1-red] [--allow-self-review] [--allow-after-chain]
        $code = Invoke-Review -proj $Proj -card $Card -runId $RunId -model $Model -overwrite:$Overwrite `
                              -allowL1Red:$AllowL1Red -allowSelfReview:$AllowSelfReview -allowAfterChain:$AllowAfterChain -sensitive $Sensitivity -judges $Judges
        exit (Resolve-ExitCode $code)
    }
    elseif ($Command -eq 'batch') {
        # O-80 batch dispatcher（"多张不同卡并发"）。usage: agent-cli batch <proj> --card <清单文件>
        #   开关走 env 桥（顶层 param 块在本环境加不了新参数）: AGENT_BATCH_DRYRUN / AGENT_BATCH_PER_STATION / AGENT_BATCH_TIMEOUT_S
        $code = Invoke-BatchTask -proj $Proj -listFile $Card -model $Model -sensitive $Sensitivity -type $Type
        exit (Resolve-ExitCode $code)
    }
    else {
        Write-Host "usage:"; Write-Host "  agent-cli workspace <proj> [--create|--sync|--archive] [--type python|cpp|doc|lean4]"
        Write-Host "  agent-cli task <proj> ...  (T3)"
        Write-Host "  agent-cli split <proj> --card <master.md> ...  (O-26 split dispatcher)"
        Write-Host "  agent-cli batch <proj> --card <清单文件>  (O-80 batch dispatcher; 开关走 env AGENT_BATCH_*)"
        exit 2
    }
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    $ii = $_.InvocationInfo
    if ($ii) { Write-Host ("ERROR_AT: {0}:{1} - {2}" -f $ii.ScriptName, $ii.ScriptLineNumber, $ii.Line.Trim()) }
    # P2-2 (D6 audit): terminal network failure (reach/exec after retry) -> DESIGN §8 exit code 5
    if ($_.Exception.Message -like 'NETFAIL*') { exit 5 }
    exit 1
}