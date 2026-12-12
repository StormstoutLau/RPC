# 实施计划：D7-P3-1 权限模型（PERM-1..4 + 真值面）

---
id: d7-p3-1-permissions-IMPLEMENTATION
type: implementation
version: 1.12
status: verified
date: 2026-12-12
depends: [d7-p3-1-permissions-DESIGN, d7-p3-1-permissions-RESEARCH]
upstream: null
---

> **Feature**: O-190 · D7-P3-1 权限模型
> **Spec 步骤**: Step 5 产物；Step 6 三轮审查通过；Step 7 CHECKLIST 已落；**Step 8 一致性审查已完成**；Step 9 待实施
> **设计基线**: [DESIGN.md](./DESIGN.md) v1.6 `verified`
> **实施基线**: `agent-cli.ps1` + `agent-cli-lib/30-d7.ps1` 现行工作树（2026-12-12）
> **⚠ 行号口径**: 文内行号 = 2026-12-12 基线，**实施时以函数名为锚**；行号漂移不算偏离。

## 1. 范围与前置

### 1.1 本批交付

| # | 交付 | 落点 |
|---|---|---|
| 1 | 判官输入面清单 + 可复算 `input_hash` | `review.json.metadata.input_manifest/input_hash`；盲判 `review.json.blind.input_manifest` |
| 2 | 产物未改写判据（PERM-1） | `review.json.permission.product` + `guard.PERM-1` |
| 3 | 能力裁剪事实 + CLI trim（PERM-2） | `metadata.capability` + `guard.PERM-2` |
| 4 | 站 ↔ 已加载运行时快照（PERM-4） | `run.json.loaded_snapshot` / `metadata.judge_loaded_snapshot` |
| 5 | 四要素映射（PERM-0 引用既有自审门） | `permission.guard` 段说明 + 测试断言 |
| 6 | 灰度报数（只打印 + 落盘，不改退出码） | `PERM_*` stdout + `review.json.permission.guard` |

### 1.2 明确不做 / 例外登记

- 物理隔离（容器/只读挂载/namespace）—— DESIGN D7 后置，触发条件未出现。
- 卡面 `role` 字段 —— DESIGN D1 已拒；角色由执行路径结构推导。
- J-1/J-2 评审前硬阻断 —— 仍由 `agent_pair_audit.py` 事后判；本批只补事实。
- 修改 `Verdict` / `l2_marks` / `d7_guard` 语义；不新增退出码。
- **例外登记（Step 6 F8）**：`30-d7.ps1` 头注明「判据本体一律在 `ops/rpc_check.py`，外壳不重写判据」。本批 PERM-1..4 **无 Python 消费面**，且要求离线真跑 ⇒ 判据落在该文件的 PS 纯函数；这是**已登记例外**，不是第二份真值（无 Python 副本）。

## 2. 版本、依赖与环境

| 项 | 约束 | 说明 |
|---|---|---|
| PowerShell | 5.1（最低）+ 7.x | 沿用现仓；**不得**用 PS7-only 语法（`??`、三元） |
| .NET API | `System.Security.Cryptography.SHA256` / `Get-FileHash` | 与既有 L1376/L1395 同族，不引新依赖 |
| JSON | **手工 canonical 序列化**（固定键序 + 固定转义表） | 不用 `ConvertTo-Json` 做哈希输入（F4：5.1 会 `\uXXXX`、7.x 不会，跨版本不一致） |
| 远端 | bash 4 + curl + python3 | 复用 `_slot_gate.sh` 的形态（ASCII-only、`set -uo pipefail`） |
| Python | 无新增依赖 | 仅跑既有 `tests/test_agent_cli_libs.py` 与 `ops/rpc_check.py` |
| 文件编码 | `agent-cli-lib/*.ps1` 必须 UTF-8 **BOM** | 门禁 `ps1-bom` + `test_agent_cli_libs.py` ③ |
| 库清单 | **不改** `$Script:AGENT_CLI_LIBS`（仍 3 个 lib） | 新函数进 `30-d7.ps1`，避免改三处清单 |

## 3. 文件级改动清单

| 文件 | 区段 / 函数 | 改动 | 批次 |
|---|---|---|---|
| `ops/station-bin/agent-cli-lib/30-d7.ps1` | 末尾追加纯函数组（§4） | 新增 | B1/B2/B3 |
| `ops/station-bin/agent-cli.ps1` | `Invoke-Judge` L6034-6116 | **签名加 `[hashtable]$TrimProfile`（入）+ `[hashtable]$Facts`（出）**；`egress`/`local` 注入只读 trim | B3 |
| 同上 | `Invoke-Review` L6509-6965 | 采集 manifest/hash/能力/快照；注入 `permission`；打印 `PERM_*` | B4 |
| 同上 | `Invoke-Task` opencode 路 L2533-2548 / L3609-3646 | 本地引擎派发后采快照，写 `run.loaded_snapshot` | B1 |
| 同上 | claude 路 L4934-4952 | **不写** `loaded_snapshot`（非引擎派发） | B1 |
| 同上 | 新函数 `Get-LoadedSnapshot`（复用 `Invoke-SlotGate` 的 SSH 探测形态，**不复跑** slot gate） | 站上探测，返回快照 | B1 |
| 同上 | 新函数 `Get-ReviewLoadedSnapshot`（靠 `Invoke-Judge` 的 judge 档） | review 侧快照选择 | B4 |
| 同上 | `Build-JudgePrompt` L5749-5773 | **签名加 `[hashtable]$Facts`**（回传 `card_projection` 实际串） | B4 |
| 同上 | 盲判段（`Build-BlindPrompt` 调用点） | 追加 `blind.input_manifest` | B4 |
| `ops/station-bin/_models_snapshot.sh` | 新建 | 站上 `/v1/models` + 槽位面探测 | B1 |
| `ops/station-bin/_fm_golden_test.ps1` | 提取清单 + 用例区 | 追加新函数名 + **`Get-Sha256Text`**（L1376）+ ≥30 断言 | B1/B2 |
| `spec/d6-agent-standard/ARCHITECTURE.md` | 运行记录字段表 | 追加 `run.json.loaded_snapshot` **与 review.json 全部新段** | B4 |
| `tests/test_agent_cli_libs.py` | 不改 | 跑一遍确认函数数守恒 | B4 |

## 4. 新增函数（纯函数进 `30-d7.ps1`；有副作用的留在 `agent-cli.ps1`）

### 4.1 签名与职责

```powershell
# —— 30-d7.ps1（纯函数；可被夹具 AST 提取）——
function ConvertTo-CanonicalJson {
    # 固定 8 键升序 + 固定转义表（§4.2），输出单行字符串
    param($Entry)
}

function New-ManifestEntry {
    # 纯函数：给定已算好的哈希/体积/原始与投影字符数，产出 manifest 条目
    param([string]$Role, [string]$Name, [string]$Sha256, [long]$Bytes,
          [int]$OriginalChars, [int]$JudgeChars, [string]$Projection)
    # 4 种 projection 的 judge_chars 口径见 §4.2；本函数只做**记录**，不做判据
}

function Get-InputHash {
    # 纯函数：返回 @{ state = 'ok'|'empty'; hash = 'sha256:...'|'' }
    param($Manifest)
}

function Get-JudgeCapability {
    # 纯函数：按 judge['type'] 映射 transport/tools/trimmed/profile_sha256
    # trimmed 缺失：tools=none ⇒ 'na'；tools=cli ⇒ 'unknown'（不静默当 false，P3-c）
    param($Judge, [string]$Trimmed = '', [string]$ProfileSha = '')
}

function Get-NormalizedModelId {
    # 纯函数：小写 + 取最后一个 '/' 与 ':' 之后的子串
    param([string]$Id)
}

function Get-JudgeTrimProfile {
    # 纯函数：返回 @{ text = <config JSON>; sha256 = 'sha256:...' }；不落盘
    param([string]$Transport)
}

function Test-Perm1Product { param([string]$BeforeSha, [string]$AfterSha) }   # pass|fail|unknown
function Test-Perm2Capability { param($Capability) }                          # pass|fail|unknown
function Test-Perm3Input {
    param($Manifest, [string]$ManifestState, [string]$InputHash,           # 记录值（M1）
          $BlindManifest, [string]$BlindHash, [string]$AssertionText)       # 盲判文本（M1）
}
function Test-Perm4Loaded { param($Snapshot, [string]$Match) }                # pass|fail|unknown|n/a
function Resolve-LoadedMatch { param($Snapshot, [string]$JudgeId) }           # exact|suffix|none（Round4：只认 loaded=true）
function Get-PermissionSection {
    param([string]$BeforeSha, [string]$AfterSha, $Capability, $Manifest,
          [string]$ManifestState, [string]$InputHash, $BlindManifest,
          [string]$BlindHash, [string]$AssertionText, $Snapshot, [string]$Match)
}

# —— agent-cli.ps1（有副作用；不进离线夹具，用真跑/桩验）——
function Invoke-Judge {
    param($judge, [string]$prompt, [int]$timeoutS,
          [hashtable]$TrimProfile, [hashtable]$Facts)   # Facts 出参：transport/trimmed/profile_sha256/trim_error
}
function Build-JudgePrompt {
    param($fm, [string]$product, [string]$runId, [string]$cardPath, [string]$productName,
          [hashtable]$Facts)                            # Facts 出参：card_projection 实际串（M3）
}
function Get-LoadedSnapshot { param([string]$Station, [string]$HostName, [int]$Port) }
function Get-ReviewLoadedSnapshot { param($Judge) }
```

### 4.2 口径冻结（Step 6 F1/F4/F6/F7 回写）

| projection | `truncated` | `judge_chars` | 适用 |
|---|---|---|---|
| `full` | `false` | `== original_chars`（实测） | 未截断的 product |
| `head+tail:20000` | `original_chars > 40000` | **实测投影长度**（≈ 40040，含标记串） | 截断后的 product |
| `task+body+accept+golden` | `false` | 投影实测字符数（**≤ original_chars**；卡文件含 front-matter） | card |
| `assertions-digest` | `false` | `== original_chars`（断言块文本） | 盲判 |

- **card 投影冻结式（N6/M3）**：`$taskLine + "\n" + $body + "\n" + $acceptMeta + "\n" + $goldenMeta`，**空段丢弃**（仅非空段用 `\n` 连接，P3-a）；`$taskLine`/`$body` 取 front-matter **值**（不含键名/`---`，P3-b），`acceptMeta` 无 accept ⇒ `none`，`goldenMeta` 无 golden ⇒ `none`。实现上由 `Build-JudgePrompt -Facts` 回传**实际拼接串** `card_projection`（不是平行重建，M3）；`JudgeChars` = 该串 `.Length`；`OriginalChars` = 卡文件全文 `.Length`。

- **canonical 行**：固定键序 `bytes, judge_chars, name, original_chars, projection, role, sha256, truncated`；手工拼 JSON：数字裸写、布尔 `true/false`、字符串仅转义 `\` `"` 与 `<0x20`（`\u00XX`），**非 ASCII 原样输出**。
- `input_hash = "sha256:" + Get-Sha256Text(join("\n", canonical_lines))`；空 manifest ⇒ `state='empty'`、`hash=''`。
- **文件工件**（product/card）的 `sha256` 一律 `Get-FileHash` **原始字节**口径（F7）；**断言行**用 `Get-Sha256Text(断言块文本)`。
- **断言块文本构造**（★ RULE-5 **Round2** 冻结，2026-12-12；取代 Round1 的过渡口径）：`assertionText = ConvertTo-AssertionBlockText($ab['assertions'])`——新纯函数（30-d7.ps1）：每条断言取 **id/conclusion/op/sources 四键、固定顺序**，手工 JSON 数组（复用 `ConvertTo-JsonEscapedString`，非 ASCII 原样、仅转义 `\` `"` 控制符）；**刻意不含 chain**（盲判 prompt 不给原推理 ⇒ 哈希覆盖面 = 判官输入面，`Build-BlindPrompt` 同源）；sources 缺失 ⇒ `[]`。
  - 为何取代：Round1 #2 的修复（逐条 `[string]$_` 强转拼 JSON 数组）是**错误修复**——`Get-AssertionBlock` 元素是 `ConvertFrom-Json` 的 **PSCustomObject**（非字符串），强转产出 PS 内部形态（`@{...}`、属性顺序不定）⇒ 哈希与断言内容脱钩、跨版本不可复算。夹具未红的原因：PERM-3 盲判断言全用手造字符串，接线层无内容形态钉——Round2 补 6 条行为钉（输出形态/属性顺序无关/忽略 chain/转义/空输入/复算稳定）。**禁用 `ConvertTo-Json`** 纪律不变。
- 夹具钉一条**含中文 `name` 的期望哈希字面量** ⇒ PS5.1/7.x 必须同值。

### 4.3 四要素 → 判据（实现层）

| 判据 | 输入 | pass 条件 | fail 条件 | unknown/n/a |
|---|---|---|---|---|
| PERM-1 | 产物文件哈希 before/after | 相等 | 不等 | 任一为空 ⇒ unknown |
| PERM-2 | `capability` | `tools=none∧trimmed=na` 或 `tools=cli∧trimmed=true∧profile_sha256` | `tools=cli∧trimmed=false` | 其余组合（含 `tools` 不在 `{none,cli}`）|
| PERM-3 | manifest + state + blind | 6 条全满足（§4.4） | 任一违反 | 读不到 ⇒ unknown |
| PERM-4 | snapshot + match | `ok ∧ exact/suffix` | `ok ∧ none` | `unknown`；未写快照 ⇒ `n/a` |
| PERM-0 | 既有 `self_review_guard` | 仅**引用**，不新增判定 | — | — |

### 4.4 PERM-3 六条

1. `hash` 可复算：`Get-InputHash($Manifest).hash == $InputHash`（记录值入参，M1）。
2. `role` 集合 ⊆ `{card, product, assertions}`；出现 `producer_prompt/run_log/workspace_file` ⇒ fail。
3. 截断/投影自洽：`truncated=true ⇒ original_chars>40000 ∧ judge_chars≥40000`；`projection ∈ {full, assertions-digest} ∧ truncated=false ⇒ judge_chars==original_chars`；`projection=task+body+accept+golden ⇒ judge_chars≤original_chars`（N1）；`head+tail:20000` 必须 `truncated=true`，`full` 必须 `false`。
4. `projection` ∈ `{full, head+tail:20000, task+body+accept+golden, assertions-digest}`；`role=assertions ⇒ assertions-digest`。
5. `state=empty ⇒ $InputHash==''`；`state=ok ⇒ $InputHash 非空 ∧ manifest 非空`。
6. **盲判行**：若 `$BlindManifest` 非空 ⇒ 恰好 1 条 `role=assertions`、`projection=assertions-digest`，且 `$BlindHash == Get-Sha256Text($AssertionText)`；为空 ⇒ 跳过（不判 fail）。

## 5. 数据结构契约（写盘形状）

### 5.1 `run.json.loaded_snapshot`（仅 opencode 本地引擎路）

```json
"loaded_snapshot": {
  "captured_at": "2026-12-12T00:00:00Z",
  "station": "B",
  "endpoint": "http://127.0.0.1:8080",
  "status": "ok",
  "models": [{"id":"halogen-qwen3.8-flash-next","loaded":true,"context_length":1048576}],
  "slots": {"total":4,"busy":0,"queue":0},
  "source": "/v1/models+active-generations"
}
```

- 槽位面：studio 用 `/api/inference/active-generations`（`_slot_gate.sh` L18）；llama-server 回退 `/slots`，`source` 记实际端点。
- 探测失败 ⇒ `status=unknown`、`models=[]`、`source` 带错误 token（不省略字段）。
- claude 路 / egress 不写该键（DESIGN A6）。
- ⚠ 新 run 的 `.agent-run.json` 摘要会因此变化（新事实入链）；`§12` 的「无链重建」只对存量成立。

### 5.2 `review.json.metadata` 增量

```json
"input_manifest": [ { "...": "见 §4.2" } ],
"input_hash": "sha256:...",
"manifest_state": "ok",
"capability": {"transport":"http-local","tools":"none","trimmed":"na","profile_sha256":null},
"judge_loaded_snapshot": { "...": "同 5.1 形状" }
```

- `manifest_state ∈ {ok, empty}`；`empty` 时**不得**有 `input_hash`。
- `judge_loaded_snapshot` 仅对 `http-local ∧ 未设 $env:REVIEW_HTTP_BASE`（站上直发路由）出现；`REVIEW_HTTP_BASE` 优先（主控侧隧道）⇒ 不写（n/a，N5）；`local`/`http`/`egress` ⇒ 不写（n/a）。

### 5.3 `review.json.permission`

```json
"permission": {
  "product": {"before":"sha256:...","after":"sha256:...","mutated":false},
  "guard": {"PERM-1":"pass","PERM-2":"pass","PERM-3":"pass","PERM-4":"n/a"},
  "checked_at": "2026-12-12T00:00:00Z"
}
```

- `guard` **跑过才加键**；失败路 / 正常路两条写盘路都出现。
- **拒收路不写**（L6847/L6956 的 `return 3` 在写盘前，保持现状）。
- 失败路：`PERM-1..3` 可判；判官失败**不**使 PERM-1 fail。

## 6. 批次拆分（TDD：先红后绿）

> **RED 可观测性（F11）**：每条先验红必须能在**函数尚未实现**时被夹具记为 FAIL（而非抛终止错误中断）。所有纯函数用例前置 `Get-Command <name> -ErrorAction SilentlyContinue`，缺失 ⇒ `Assert-True "<name> 存在" $false` 后 `continue`；反例用**手造 hashtable** 喂 `Test-Perm*`，不依赖实现内部派生。用例统一包在 `foreach ($case in $cases) { … }` 循环内（`continue` 才能跳到下一条，N7）。

### B1 事实落点（零判据）

| 任务 | 文件 | 先验红（RED） | 绿灯 |
|---|---|---|---|
| B1-1 纯函数骨架 + 夹具 | `30-d7.ps1` / `_fm_golden_test.ps1` | `Get-Command New-ManifestEntry` 为空 ⇒ 记 FAIL，不中断 | 4 种 projection 共 10 条断言绿 |
| B1-2 `input_hash` | 同上 | `Get-Command Get-InputHash` 为空 ⇒ FAIL | 同 manifest 同值 / 改 1 字节不同 / 中文钉值 |
| B1-3 快照脚本 + 采集 | `_models_snapshot.sh` / `agent-cli.ps1` / `Get-LoadedSnapshot` | 脚本/函数不存在 ⇒ 采集返回 `status=unknown` | 站上真跑 1 次 `status=ok` |
| B1-4 写 `run.json` | `agent-cli.ps1` L2533-2548/L3609-3646 | run.json 无 `loaded_snapshot` | 真跑 opencode 本地路，键存在且可复算 |

**B1 不写判据、不改 review 结论。**

### B2 判据本体（纯函数）

| 任务 | 先验红（手造反例） | 绿灯 |
|---|---|---|
| B2-1 PERM-1 | `before!=after` 判 pass | 4 条（含空值 unknown） |
| B2-2 PERM-2 | `tools=cli,trimmed=false` 判 pass | 6 条枚举断言 |
| B2-3 PERM-3 | 非法 projection / 截断不自洽 / 盲判双条 / **卡 `judge_chars>original_chars`** 判 pass；卡 1500/1100 应判 pass（N1 反例） | 11 条断言 |
| B2-4 PERM-4 | `ok+none` 判 pass / 无快照判 fail | 5 条断言 |

### B3 能力裁剪（probe 门先行）

| 任务 | 内容 | 门 |
|---|---|---|
| B3-1 probe | 在 C 站用临时 `OPENCODE_CONFIG` 验证 `permission: edit/bash/webfetch deny` 键名与优先级 | 探针输出存档；不过 ⇒ 仍保留注入分支，但记 `trimmed=false` + `trim_error=probe-failed`（N4） |
| B3-2 注入 | `Invoke-Judge` 的 `egress`/`local` 分支：统一临时 cwd + `OPENCODE_CONFIG` + 结束后清理；**`Get-JudgeTrimProfile` 每次评审只算一次**，`$Facts` 回传 | `profile_sha256` 可复算；失败 ⇒ `trimmed=false` + `trim_error` |
| B3-3 记录 | `capability` 段（传输/工具/trimmed/hash） | 4 条断言 + 1 次真跑读数 |

**B3 不改变 `http*` 判官路径**（`tools=none/trimmed=na`）。

### B4 接线、灰度报数与文档

| 任务 | 内容 |
|---|---|
| B4-1 review 接线 | 采 manifest（product+card）/before-after 哈希/能力/快照；两条写盘路注入 `metadata.*` 与 `permission`；打印 `PERM_*` |
| B4-2 盲判 | `review-blind=true` 时追加 `blind.input_manifest`（`role=assertions`，口径见 §4.2） |
| B4-3 文档 | `ARCHITECTURE.md` 同时登记 `run.json.loaded_snapshot` **与 review.json 新段**（`input_manifest/input_hash/manifest_state/capability/judge_loaded_snapshot/permission/blind.input_manifest`） |
| B4-4 全量门禁 | `_fm_golden_test.ps1`、`test_agent_cli_libs.py`、`rpc_check --quick` 三绿 |

## 7. 接线细节（精确位置）

### 7.1 `Invoke-Task`（opencode 本地引擎）

- L2533-2548 已有 `$sg = Invoke-SlotGate -HostName $hostName -Port $port`；同作用域已有站字母 `$station`（L2497 反查后）。
- 紧随其后：`$loadedSnapshot = Get-LoadedSnapshot -Station $station -HostName $hostName -Port $port`（仅 `$id -like 'local/*'` 且 `$port -gt 0`）。
- L3609-3646 的 `$run` 里追加：`if ($loadedSnapshot) { $run['loaded_snapshot'] = $loadedSnapshot }`。
- claude 路（L4934）**不加**；`slot=$null` 的语义不变。

### 7.2 `Invoke-Review`

| 位置 | 动作 |
|---|---|
| L6668 `$pr = Resolve-ReviewProduct …` 之后 | `$productBefore = "sha256:" + (Get-FileHash -LiteralPath $product -Algorithm SHA256).Hash.ToLower()`；卡同法算 `$cardSha` |
| L6731 读 `$productText` 之后 | `$productOriginalChars = $productText.Length`（截断前） |
| L6731-6737 截断后 | `$productJudgeChars = $productText.Length`（**实测**，含标记）；`New-ManifestEntry -OriginalChars $productOriginalChars -JudgeChars $productJudgeChars -Projection ('full' 或 'head+tail:20000')` |
| L6738 `Build-JudgePrompt` | `$promptFacts = @{}`；`Build-JudgePrompt … -Facts $promptFacts`；卡条目的 `JudgeChars = $promptFacts['card_projection'].Length`（M3） |
| 判官调用前 | `$judgeFacts = @{}`；`$trimProfile = Get-JudgeTrimProfile -Transport <按 judge.type>`（**只算一次**，含 config 文本与 hash） |
| L6759-6781 调用/重试 | `Invoke-Judge … -TrimProfile $trimProfile -Facts $judgeFacts`；**不**在每次重试内重算 profile/hash |
| 循环结束后 | `$capability = Get-JudgeCapability -Judge $judge -Trimmed $judgeFacts['trimmed'] -ProfileSha $judgeFacts['profile_sha256']`；`$snap = Get-ReviewLoadedSnapshot -Judge $judge` |
| **每条写盘路 `Set-Content` 之前（硬拒之后）** | 重算 `$productAfter = Get-FileHash …`（**M2**：此刻已含盲判，覆盖盲判对产物的改写）；再注入 `metadata.input_manifest/input_hash/manifest_state/capability/judge_loaded_snapshot` 与 `permission` |
| 注入 `permission` | `Get-PermissionSection -InputHash $inputHash -BlindManifest $blindManifest -BlindHash $blindHash -AssertionText $assertionText …`（M1 入参齐） |
| L6807-6830（失败路）与 L6914-6960（正常路） | 写盘前注入 `metadata.input_manifest/input_hash/manifest_state/capability/judge_loaded_snapshot` 与 `permission` |
| 盲判调用（L6891） | 用**独立** `$blindFacts = @{}`，不覆盖主调 `$judgeFacts` |
| 写盘前 | `PERM_1..4` 行打印（`pass/fail/unknown/n/a`） |

- `Get-ReviewLoadedSnapshot`：`http-local ∧ 未设 $env:REVIEW_HTTP_BASE` ⇒ 站上探测（`$judge['station']` 为空 ⇒ 不猜，记 `unknown`）；`REVIEW_HTTP_BASE` 优先（主控侧隧道）⇒ `$null`（n/a，N5）；`local`/`http`/`egress` ⇒ `$null`（n/a）。
- 快照匹配用 `Get-NormalizedModelId` + 双向后缀，`match` 入 `guard`。
- 卡条目（N6/M3）：`OriginalChars` = 卡文件全文 `.Length`；`JudgeChars` = `$promptFacts['card_projection'].Length`（**Build-JudgePrompt 实际拼接串**，非平行重建），满足 `≤ OriginalChars`。

### 7.3 能力裁剪注入（`Invoke-Judge`）

- `egress`：远端脚本 `export OPENCODE_CONFIG="$D/opencode.json"`，先写配置再 `cd "$D"` 执行；配置文本取 `$TrimProfile.text`（**不重算**）。
- `local`：`Push-Location` 临时目录，`$env:OPENCODE_CONFIG` 指向 `$TrimProfile.text` 落盘文件，`finally` 恢复 env/cwd 并删除临时目录。
- 失败（写配置/切目录异常）：`$Facts['trimmed']='false'`、`$Facts['trim_error']=<token>`、`Write-Host "PERM_TRIM_FAIL: <token>"`，**继续**判官调用（灰度）。
- 成功：`$Facts['trimmed']='true'`、`$Facts['profile_sha256']=$profile.sha256`。
- 非 CLI 档：`$Facts['trimmed']='na'`、`$Facts['profile_sha256']=$null`。

## 8. 兼容与失败模式

| 场景 | 行为 | 退出码 |
|---|---|---|
| 存量 run.json 无 `loaded_snapshot` | 消费者忽略；PERM-4 不判 | 不变 |
| 新 run 带 `loaded_snapshot` | `.agent-run.json` 摘要变化（新事实入链）；不是链重建 | 不变 |
| 产物缺失 | 既有 exit 3 | 3 |
| 产物哈希读失败 | `permission.product` 记 `unknown`，PERM-1 unknown | 不变 |
| 快照探测超时 / 无 `/v1/models` | `status=unknown`，PERM-4 unknown | 不变 |
| CLI trim 配置不支持 | `trimmed=false` + `trim_error`，PERM-2 fail | 不变 |
| 判官调用失败 | 失败路也写 `permission`（PERM-1/3 可判） | 5/6/7 既有 |
| 硬拒（Verdict 信封） | **不写** `review.json`（含 permission） | 3 |
| 跨租户评审 | 仍写内核区；产物只读；`permission` 同形 | 不变 |
| `--overwrite` | `permission` 整段覆盖（非追加） | 不变 |
| 盲判未跑 | 无 `blind.input_manifest`/`input_scope`/`prompt_sha256`（Round3 起显式守卫，不依赖 JSON 吞 null）；PERM-3 规则 6 跳过 | 不变 |
| 产物在判官调用后消失/不可读 | after 哈希采集返回空串；PERM-1 记 `unknown`，review 仍落盘 | 不变（Round5 #R14） |
| 盲判提示词被拒 | `blind.status=REJECT`；保留输入面清单/scope，**不写** `prompt_sha256`（从未发送） | 不变（Round5 #R15） |

> **Round3 增量（v1.6）**：盲判段在 `status ∈ {DONE, UNPARSEABLE, REJECT}`（真构造了输入面）时落三键——
> `input_manifest`（1 条 assertions，判据不变）· `input_scope`（`['assertions','card(task,body)']`，
> 显式声明覆盖面：`Build-BlindPrompt` 实喂 TASK + CARD_BODY + ASSERTIONS，此前只声明 assertions
> ⇒ 复算者误以为 task/body 不在输入面）· `prompt_sha256`（`sha256($brp['prompt'])` = **scrub 后**
> 实际发出文本 ⇒ 判官输入**全文可复算**）。三者皆 additive，不改 PERM-3 判据与冻结的「1 条」口径。

## 9. 性能约束

| 操作 | 频次 | 成本上限 |
|---|---|---|
| 产物 SHA-256 before/after | 2 次/评审 | 40 KB 级文件 < 2 ms |
| 卡 SHA-256 | 1 次/评审 | < 1 ms（原始字节口径） |
| trim profile 生成/哈希 | **1 次/评审**（重试与盲判复用，F2/性能） | < 1 ms |
| 站上快照 | ≤1 次 SSH/评审（仅 http-local） | 8 s 超时，失败不重试 |
| `input_hash` | 1 次/评审 | 与 manifest 条数线性（≤3） |
| 判官调用 | **0 新增** | 不重复发请求 |

禁止：为取字符数二次读产物；为快照重跑 slot gate；在重试循环内重算 before/profile。

## 10. 验收映射（Step 7 CHECKLIST 的输入）

| 验收 | 实施项 | 机判方式 |
|---|---|---|
| A1 快照可复算 | B1-3/B1-4 | 真跑 1 次，`status=ok` 且 `models[].loaded` 与即时探测一致 |
| A2 `input_hash` 稳定 | B1-2/B4-1 | 同产物两次评审同值；改 1 字节 ⇒ `input_hash` **变化**（不是 PERM-3 报红，P3-d）；中文钉值跨 PS 版本一致 |
| A3 判据可打红 | B2-1..4 | 每条用手造反例打红（不依赖实现派生） |
| A4 存量零行为变化 | B1/B4 | `rpc_check --quick` + 现有 golden 677 断言全绿 |
| A5 物理隔离未做 | — | 文档显式登记（DESIGN §3.7） |
| A6 不写无关快照 | B1-4/7.1 | egress/claude 路无 `loaded_snapshot` |
| A7 四要素映射完整 | B2/B4 | `guard` 键含 PERM-1..4；PERM-0 引用 `self_review_guard` |

## 11. 未实测 / 待裁决

| # | 项 | 门 / 处置 |
|---|---|---|
| U-3 | opencode permission 键名与 `OPENCODE_CONFIG` 优先级 | B3-1 probe；不过 ⇒ 保留注入分支但记 `trimmed=false` + `trim_error=probe-failed`（PERM-2 fail，不静默降级；N4） |
| U-5 | llama-server 形态无 `/v1/models.loaded` | `status=unknown`；PERM-4 unknown（不猜） |
| U-7 | runDir 其他件目录级写面 | 本批不判；登记后续 |
| U-8 | 别名归一误配 | 只做 exact/双向后缀；`none` ⇒ fail |
| U-9 | claude 路是否需快照 | 本批判定 n/a（非引擎派发）；若后续要求，另立 |
| U-10 | `local` 档无站上端点事实 | 本批 `n/a`；若后续接入本地端点，另立 |
| U-11 | task 端到端真跑（C 站当前 8742，agent-cli 契约 8080） | 函数级真跑已过；task 端到端待引擎回 8080 或 B 站载模型（清单 C-55 记 `—`） |
| U-12 | `local` CLI 判官在本机无 opencode | 失败路已真跑（trimmed=unknown）；成功路待装 opencode 或站上跑（C-60 记 `—`） |

## 12. 回滚

- 删除新函数组 + `_models_snapshot.sh` + 三个写入点 ⇒ 回到 v1.3 行为；**存量无需迁移**。
- 已产出的 `permission`/`loaded_snapshot` 为 additive，旧消费者忽略。
- **新 run** 的 `.agent-run.json` 因 `loaded_snapshot` 改变摘要面——不是链重建；存量 run 不受影响。
- trim 可通过不再写 `OPENCODE_CONFIG` 立即停用（`profile_sha256` 保留为证据）。
- 不改证据链 recipe、不改 `Verdict`、不新增退出码 ⇒ 无链重建。

## 13. 幻觉抑制

### 13.1 E1 事实核对（函数名锚定）

| 声明 | 证据 |
|---|---|
| `Invoke-Judge` 四档分流（http/http-local/local/egress） | `agent-cli.ps1` L6034-6116 |
| `egress` 在 `mktemp -d` 内跑、`local` 无目录隔离 | L6038-6076 |
| 产物读取/截断 40000（head+tail 20000，标记串另计） | L6731-6737 |
| `prompt_hash` = 提示词哈希 | L6803/L6817 |
| review 两条写盘路（失败路/正常路）+ 硬拒在写盘前 | L6854 / L6960；L6847/L6956 |
| `self_review_guard` 已接线 | L6615-6664 / L6826 |
| run 记录字段与 `inputs_digest=card.sha256` | L1598-1604；L3609-3646 |
| slot gate 复用点与站字母 `$station` | L2533-2548；L2497 |
| 文件哈希既有口径 | `Get-FileHash` L1395 |
| 夹具断言器只判条件 | `_fm_golden_test.ps1` L158-161 |

### 13.2 Step 5 自检结论

- 全部改动 additive；PERM 判据为纯函数，可离线真跑。
- 未把「无法验证的 opencode 键名」写成已支持（U-3 probe 门）。
- 未把「物理隔离」写成已具备（§1.2 / DESIGN §3.7）。
- 未改 `Verdict`/`l2_marks`/`d7_guard`/退出码（§8）。
- 行号漂移风险已在文首声明，实施以函数名为锚。

### 13.3 Step 6 审查回写（F1-F11）

审查者：`halogen-qwen4-35b-a3b`（C 站 1M ctx，独立基座）；首轮 **FAIL**（2×P1 + 5×P2 + 4×P3）；报告 [2026-12-12_step6.md](../_review/2026-12-12_step6.md)。

| # | 严重度 | 回写 |
|---|---|---|
| F1 | P1 | §4.1 加 `$JudgeChars` 入参 + 4 种 projection 口径；§7.2 用**实测**投影长度；§4.4 规则 3 改 `judge_chars≥40000` 并可用手造反例打红；DESIGN 升 v1.3 |
| F2 | P1 | `Invoke-Judge` 加 `[hashtable]$Facts` 回传；§3 撤回「无签名变更」；盲判用独立 `$blindFacts` |
| F3 | P2 | §5.2 增 `manifest_state ∈ {ok, empty}`，B4-1 两条写盘路注入 |
| F4 | P2 | §4.2 弃用 `ConvertTo-Json`，改手工固定键序 + 固定转义；中文钉值夹具 |
| F5 | P2 | §3/§4 补 `Get-LoadedSnapshot`/`Get-ReviewLoadedSnapshot`/`Get-NormalizedModelId`/`Get-JudgeTrimProfile` 归属与签名；B1-3/B3-2 补任务 |
| F6 | P2 | §4.2 定义 assertions 条目口径；§4.4 增规则 6；盲判 manifest 参与判定 |
| F7 | P3 | §4.2/§9 统一文件工件为 `Get-FileHash` 原始字节；断言行用文本哈希并注明差异 |
| F8 | P3 | §1.2 登记「PERM 判据落 PS 纯函数」例外及理由 |
| F9 | P3 | §5.2/§7.2 `local` 改 `n/a`（`REVIEW_HTTP_BASE` 与 `local` 分支无关） |
| F10 | P3 | B4-3 扩为 review.json 全部新段 + run.json 新键 |
| F11 | P3 | §6 统一 RED 可观测性：`Get-Command` 存在性前置 + 手造反例；夹具补 `Get-Sha256Text` 提取 |

### 13.4 Step 6 复审回写（N1-N7）

复审者：同一独立基座；结论 **FAIL**（1×P1 + 4×P2 + 2×P3）；报告同 [2026-12-12_step6.md](../_review/2026-12-12_step6.md) §4。

| # | 严重度 | 回写（v1.2） |
|---|---|---|
| N1 | P1 | §4.4 规则 3 增 card 例外（`judge_chars≤original_chars`）；§4.2 冻结 card 投影式；B2-3 补 1500/1100 真卡反例；DESIGN 升 v1.4 |
| N2 | P2 | §5.2 示例 `tools:"none"`；§4.3 非法 `tools` ⇒ unknown |
| N3 | P2 | `Invoke-Judge` 增 `[hashtable]$TrimProfile` 入参；§3/§4.1/§7.2/§7.3 同步冻结 |
| N4 | P2 | probe 失败仍保留注入分支，记 `trimmed=false`+`trim_error=probe-failed`；U-3 同步 |
| N5 | P2 | `REVIEW_HTTP_BASE` 优先时 `judge_loaded_snapshot` 不写（n/a）；站为空 ⇒ unknown（不猜） |
| N6 | P3 | §4.2/§7.2 冻结 card 投影拼接式与分隔符 |
| N7 | P3 | §6 夹具统一 `foreach` 循环；§3 改述「复用 SSH 探测形态，不复跑 slot gate」 |

### 13.5 Step 6 第三轮复审回写（M1-M3 + P3）

复审者：同一独立基座；结论 **PASS-WITH-ISSUES**（0×P1 + 3×P2）；无 P1 ⇒ Step 6 收口，可进 Step 7。

| # | 严重度 | 回写（v1.3） |
|---|---|---|
| M1 | P2 | `Test-Perm3Input` / `Get-PermissionSection` 增 `$InputHash` / `$BlindHash` / `$AssertionText`；§4.4 规则 1/5/6 改为可复算；§7.2 注入传参 |
| M2 | P2 | `$productAfter` 移到**每条写盘路 `Set-Content` 之前**（硬拒之后）⇒ 盲判对产物的改写纳入 PERM-1 |
| M3 | P2 | `Build-JudgePrompt` 加 `-Facts` 回传 `card_projection` 实际串；卡 `JudgeChars` 取其长度（不再平行重建） |
| P3-a | P3 | card 投影**空段丢弃**（仅非空段 `\n` 连接） |
| P3-b | P3 | `$taskLine`/`$body` 取 front-matter **值**（不含键名/`---`） |

### 13.6 RULE-5 异构第二会话复审回写（2026-12-12，v1.4）

复审者：`halogen-qwen3.8-flash-next`（C 站 8743，独立会话/异构基座，与实施者不同模型家族）；报告 [rule5](../_review/2026-12-12_rule5.md)。结论**有条件通过**（7×P2 + 7×P3；4 项阻塞条件全部修复）。

| # | 级别 | 回写（v1.4 + 代码） |
|---|---|---|
| #1 | P2 | CHECKLIST C-71 漏回填 ☐ ⇒ 按 `git show 354bd806` 零触及 self_review_guard 的证据回填 ☑；计数 68 ☑ 复真；脚注 C-01..C-71 |
| #2 | P2 | 盲判 `assertionText` 弃 `ConvertTo-Json -Compress` ⇒ 手工 JSON 数组（`ConvertTo-JsonEscapedString`）；§4.2 冻结构造式 |
| #3 | P2 | `Test-Perm3Input` 补 product 路定义式反向机判（超 40000 未截断 ⇒ fail）；夹具反例红（731/1）→ 绿（732/0）；DESIGN v1.7 规则 ③ |
| #4 | P2 | `Get-ReviewLoadedSnapshot` 站空/站不可解析 ⇒ `unknown` 快照（原 `$null` 落 n/a 违背本文件 §7.2 冻结口径）；C-44 证据订正 |
| #5 | P2 | `_models_snapshot.sh` 补 llama-server `/slots` 回退；`source` 如实记录实际端点（DESIGN §3.5 v1.2 冻结口径落地）；C 站 8743 真跑验证 |
| #6 | P2 | 「新增 11 纯函数」为漏计 ⇒ **12**（`ConvertTo-JsonEscapedString`）；C-09/Step 9 报告同步订正 |
| #7 | P2 | 夹具 perm 12 函数提取改**容错**（缺失 ⇒ 跳过 + 提示，走「函数缺失」FAIL 分支）；其余函数保持 throw |
| #8 | P3 | ARCHITECTURE §3.1 `loaded_snapshot` 字段行补 `station/endpoint`（与实现 7 键一致） |
| #9 | P3 | **不采纳**：盲判 entry.sha256 与 BlindHash 同源同语句派生（同一字符串两次哈希），交叉校验不增独立证据 |
| #10 | P3 | **复核不成立**：代码用 `[DateTime]::UtcNow.ToString('o')`，Kind=Utc 的 round-trip 以 `Z` 结尾，与文档示例一致 |
| #11 | P3 | `_models_snapshot.sh` 临时件 trap EXIT 清理（C 站真跑验证 `/tmp/_models_snapshot_*.json` 零残留） |
| #12 | P3 | `Invoke-Judge` local 分支：临时目录创建/配置写入纳入 try（失败走 JUDGE_LOCAL_FAIL 记因，不再泄漏 `$td`） |
| #13 | P3 | C-42 补后续动作（随下次跨租户 e2e 批次真跑） |
| #14 | P3 | C-27 反例计数订正：8 条（原写 9 漏准）+ #3 补 1 ⇒ 复跑后如实 9 条 |

### 13.7 RULE-5 第二轮复审（本会话重放）回写（2026-12-12，v1.5）

复审者：**实施者本会话**（用户裁定「使用本会话进行，不调用 C 站模型」；异构性由第一轮 qwen3.8-flash-next 承担，本轮为**独立取证重放**——所有 verdict 磁盘重取，不采信第一轮报告声称值）；报告 [rule5-round2](../_review/2026-12-12_rule5_round2.md)。

| # | 级别 | 内容与回写 |
|---|---|---|
| #R0 | — | 第一轮 4 项阻塞修复全部复核到位（#1 C-71 回填 ✓ / #3 product 反向机判 ✓ / #4 unknown 快照 ✓ / #5 /slots 回退 ✓）；68 ☑ 独立复真 |
| #R1 | **P1** | **Round1 #2 是错误修复**：盲判 `assertionText` 用 `[string]$_` 强转 PSCustomObject（`Get-AssertionBlock` 元素为 `ConvertFrom-Json` 对象）⇒ PS 内部形态、哈希与断言内容脱钩、不可复算；夹具未红因盲判断言全用手造字符串（接线层无内容形态钉）。回写：新纯函数 `ConvertTo-AssertionBlockText`（冻结 id/conclusion/op/sources 四键固定顺序手工 JSON，不含 chain = 判官输入面同源）；TDD 红 732/1 → 绿 **739/0**（+7 断言）；§4.2 冻结式订正 |
| #R2 | P3 | 夹具提取清单与 `$permFns` 名单 12→13（新函数在册）；纯函数总数 12→13（C-09 同步） |

### 13.8 RULE-5 第三轮复审（DeepSeek 基座 · 本会话）回写（2026-12-12，v1.6）

复审者：**DeepSeek-V4.1-Flash**（第三模型家族，非 Qwen / 非前两轮基座；用户裁定本会话执行、不调 C 站模型）。报告 [rule5-round3](../_review/2026-12-12_rule5_round3.md)。

**本轮最有价值的取证 = 跨语言复算实测**：按 DESIGN/IMPL 冻结口径用 Python **从零重实现** canonical JSON + input_hash（不 import 仓库代码），与 PS 侧 `Get-InputHash` 读数**逐行比对 7 行全等**（含中文原样、`\"`/`\\`、`\u0009` 小写控制符、int64 边界 9223372036854775807、8 键升序、`truncated` 小写布尔、LF 连接）。⇒「第三方可复算」由文档断言变为实测结论。

| # | 级别 | 内容与回写 |
|---|---|---|
| #R5 | **P2** | **盲判输入面声明不完整**：`Build-BlindPrompt` 实喂 TASK + CARD_BODY + ASSERTIONS，而 `blind.input_manifest` 只声明 1 条 assertions ⇒ 复算者从 `review.json` **无从得知** task/body 也在判官输入面。修复：补 `input_scope`（显式覆盖面）+ `prompt_sha256`（scrub 后实际发出全文哈希 ⇒ 输入面完整可复算）；判据与「1 条」冻结口径不变 |
| #R6 | P3 | SKIPPED（未跑盲判）分支也执行落盘语句，实测 `@($null).Count=1` 而 `ConvertTo-Json` 吞 null ⇒ **靠隐式行为兜底**。修复：落盘加 `-and $blindManifest` 守卫（显式），不再依赖序列化副作用 |
| #R7 | P3 | 主判 prompt 无全文哈希（模板 + runId 未入 manifest）：**不改**——`input_manifest` 语义是**工件清单**（DESIGN 冻结），模板非工件；如未来需要"全文可复算"再对称补 |
| #R8 | P3 | `original_chars` 取 PS `.Length`（UTF-16 码元），非 BMP 外字符（emoji）与 Python `len()`（码点）差 1。**不改**：DESIGN 未规定"字符"口径，卡/产物实际以 BMP 为主；记为口径澄清项 |
| #R9 | — | 补证 Round1「无法核验」项：硬拒 `return 3`（L7010/L7160）**在写盘（L7031/L7178）之前** ⇒ 拒收不落盘 ✓；正常路 `productAfter`（L7165）在盲判（L7052-7104）**之后** ⇒ PERM-1 覆盖盲判写产物 ✓（M2 修复到位） |

夹具：+6 条源文本形态钉（Invoke-Review 定位 / 守卫条件 / input_scope / prompt_sha256 / 取自 `$brp['prompt']` / 旧写法清零）⇒ **745/0**（红 740/5 先验）。

### 13.9 RULE-5 第四轮复审（MiniMax 基座 · 本会话）回写（2026-12-12，v1.7）

复审者：**MiniMax-M3**（第四模型家族：实施者 GLM / R1 Qwen3.8 / R2 GLM / R3 DeepSeek / R4 MiniMax）。本轮专攻前三轮未触及的角度：**判据真值来源是否可能是「假绿」**。报告 [rule5-round4](../_review/2026-12-12_rule5_round4.md)。

| # | 级别 | 内容与回写 |
|---|---|---|
| #R10 | **P2** | **PERM-4 假绿**：接线层匹配只看 **id**、**不看 `loaded` 字段** ⇒ 引擎报告「该 id 存在但未加载」（`loaded=false`）的条目也会被记成 `exact` ⇒ PERM-4 = pass = **判据声称"已加载"而实际未加载**（违背 DESIGN §3.4「PERM-4（**已加载真值**）」+ §3.5 快照形状 `models[].loaded` + U-5「仅 studio 有 loaded ⇒ 不猜」）。回写：抽纯函数 `Resolve-LoadedMatch`（只认 `loaded=true`；缺字段 ⇒ 不算已加载 ⇒ `none` ⇒ 判据 fail）；接线改调用；夹具 +1 存在性 +8 行为断言（含 `loaded=false` / 缺字段 / 混合列表 / 空 id / 无快照）——**红 745/1 → 绿 754/0** |
| #R11 | P3 | `Get-NormalizedModelId` 取**最后一段**（'/' 或 ':' 之后）⇒ ollama 形态 `'model:latest'` 归一为 `'latest'` ⇒ 与判官 id 不匹配 ⇒ **假红**（PERM-4 fail 而模型其实在位）。**不改**（现行 studio/halogen 形态不带 `:tag`，实测 `'halogen-qwen3.8-flash-next'` 命中 `suffix` ⇒ pass）；登记为已知边界 |
| #R12 | P3 | `Get-JudgeTrimProfile` 的配置文本是**硬编码常量**（注释称"只读 permission 配置"与实现不符）⇒ `profile_sha256` 的语义是「**注入配置文本**的哈希」，**不是**「裁剪实际生效的证明」（键名有效性靠 U-3 探针背书）。**不改**（U-3 已验键名）；口径在 ARCHITECTURE §3.1 澄清 |
| #R13 | — | **判据三态枚举真跑**（找恒真/恒红区间）：PERM-2 24 组 = pass 4 / fail 2 / unknown 18、PERM-4 12 组 = pass 2 / fail 1 / unknown 5 / n/a 4 ⇒ **无恒真、无恒红区间**，四态语义齐全 |

### 13.10 RULE-5 第五轮复审（退出码与灰度阻断语义）回写（2026-12-12，v1.8）

复审范围：PERM 四态是否参与退出码、失败路/正常路/硬拒路的返回与写盘顺序、灰度字段采集异常是否反向改变进程行为。报告 [rule5-round5](../_review/2026-12-12_rule5_round5.md)。

| # | 级别 | 内容与回写 |
|---|---|---|
| #R14 | **P2** | **产物消失会击穿灰度语义**：两条写盘路均裸调 `Get-FileHash`；判官删除产物 ⇒ 抛 `RuntimeException` ⇒ review 不落盘、进程异常退出，PERM-1 的 `unknown` 形态不可达（违背 DESIGN §3.8「只报数、不阻断/不改退出码」）。修复：`Get-OptionalFileSha256`（捕获采集异常返回空串）⇒ after 缺 ⇒ PERM-1 unknown；两条路共用。TDD 红 754/4 → 绿 **759/0** |
| #R15 | **P2** | 盲判 `REJECT`（提示词从未发送）仍写 `prompt_sha256` ⇒ 把拟发送文本冒充实际收到文本。修复：仅 `action=send` 写该字段；REJECT 保留 manifest/scope，不写 hash |
| #R16 | — | 正面核验：PERM guard 只打印/落盘，不参与任何 `return`；失败路仅 `callCode>=5` 返回 5/6/7，正常路仍 0；VD 硬拒仍在写盘前返回 3。**无新增退出码** |

### 13.11 RULE-5 第六轮复审（幂等与 --overwrite）回写（2026-12-12，v1.9）

复审范围：幂等守卫（`review.json` 存在 ∧ 无 `--overwrite` ⇒ 原样输出 + 0）、`--overwrite` 覆盖语义（permission/盲判/d7_verdict 是否累积）、与跨租户/入链守卫的组合。报告 [rule5-round6](../_review/2026-12-12_rule5_round6.md)。

| # | 级别 | 内容与回写 |
|---|---|---|
| #R17 | P3（加固） | **C-41 无夹具回归钉**（证据只有 Step 9 一次真跑）⇒ 补 4 条源文本断言：`Get-Content $reviewPath` 全函数恰一处（仅幂等分支 ⇒ 写盘路物理上不可能读旧文件拼接）；两条写盘路 `$review` 均全新 `[ordered]` 构造（覆盖 = 整段替换）；`Set-Content` 恰两处（幂等分支零写盘）；幂等守卫先于入链守卫。夹具 759→**763** |
| #R18 | P3（登记不改） | **损坏件也会被幂等返回**：写盘中断（进程被杀）残留的截断 `review.json` 满足"存在" ⇒ 幂等守卫原样输出损坏 JSON 并 return 0。修复需把幂等条件从"存在"改为"存在且完整可解析"——**改变 O-16 幂等语义**，另立登记，不在复审批内改 |
| #R19 | P3（登记不改） | **`--overwrite` 失败路覆盖旧成功评审**：第二次跑判官 NETFAIL ⇒ advisory,error 覆盖旧 verdict。用户显式要求覆盖 ⇒ 语义自然结果；如实登记 |
| #R20 | — | 正面核验：Round2 确定性序列化 ⇒ **幂等重跑后盲判证据同值**（同产物 ⇒ 同 assertionText/blindHash，#R6 钉复算稳定）；`checked_at`/`seed`/`prompt_hash` 每次重算 = 新评审事实；跨租户幂等检查内核区路径一致 |

### 13.12 RULE-5 第七轮复审（legacy 兼容路径）回写（2026-12-12，v1.10）

复审范围：判据函数对缺键/null 输入的行为（DESIGN §3.8「缺字段 ⇒ 不判，不报红」口径的实现面）、Python 侧既有消费者对新增键的容忍性。报告 [rule5-round7](../_review/2026-12-12_rule5_round7.md)。

| # | 级别 | 内容与回写 |
|---|---|---|
| #R21 | **P2** | **PERM-2 对 $null Capability 抛异常**（索引 null 数组；agent-cli 宿主 `$ErrorActionPreference='Stop'` ⇒ RuntimeException 击穿判据面），违背 §3.8「缺 ⇒ unknown 而非异常」。修复：函数头 null 防御 ⇒ unknown；夹具 +2（Stop 块真跑 null/空表）——**红 764/1 → 绿 765/0** |
| #R22 | P3（登记） | **`30-d7.ps1` 非自包含**：`Test-Perm3Input` 依赖 agent-cli.ps1 的 `Get-Sha256Text`（盲判 hash 校验）——`AGENT_CLI_LIBS` dot-source 顺序下可用；**独立加载 30-d7** 时该检查会异常（本轮枚举脚本实测伪影）。夹具拼接两文件 ⇒ 无此问题。登记为 lib 自包含性观察 |
| #R23 | P3（登记） | `Get-InputHash`/`Test-Perm3Input` 对 null manifest 条目走异常路径（非 Stop 宿主下结果方向正确但依赖宿主偏好）。接线面 manifest 恒为 `New-ManifestEntry` 产物 ⇒ 无实害；判据库 null 防御统一列为后续待办（本轮只修有真实场景的 #R21） |
| #R24 | — | **正面核验（Python 消费者零影响）**：`agent_pair_audit.py` 全 `get` 容忍缺键、不读 permission/input_manifest/capability/blind 新键；`rpc_docs.py` J-2（`cross_input_verdict`）只吃 sha 参数。真跑枚举：PERM-1/3/4 缺键 ⇒ unknown/n/a；全 legacy 输入下 `Get-PermissionSection` 返回四 unknown/n/a + checked_at；盲判 hash 四场景（ok/empty/wrong/no-text）= pass/fail/fail/fail 全对 |

### 13.13 RULE-5 第八轮复审（跨站一致性）回写（2026-12-12，v1.11）

复审范围：PERM 体系跨 A/B/C 三站的行为一致性——判据本体执行位置、快照采集脚本跨站环境差异、8080 契约端口、模型 id 形态跨站匹配。报告 [rule5-round8](../_review/2026-12-12_rule5_round8.md)。

| # | 级别 | 内容与结论 |
|---|---|---|
| #R25 | — | **判据本体无跨站差异（结构事实）**：PERM-1..4 全部在**主控站进程**内执行（agent-cli.ps1 单文件 wrapper，判据函数不推站）⇒ 判据语义天然跨站一致；跨站差异只在**运行时输入面**（快照采集/判官调用） |
| #R26 | — | **三站快照真跑实测（本轮核心）**：`_models_snapshot.sh`（当前版本）推 A/B/C 三站各跑一次（各自 8080）——A（scott-lau-NEX）/B（scott-lau-GTR-Pro）**输出完全一致**（status=ok、`models=[{id: halogen-qwen3.8-flash-next, loaded: true, ctx: 1048576}]`、source=`/v1/models+active-generations`，两站同加载同模型）；C（seaviv）8080 无引擎 ⇒ **status=unknown、source=/v1/models**（fail-closed 不猜 ✓）。三站 python3/curl 环境齐备 |
| #R27 | — | **PERM-4 跨站匹配一致**：A/B 站 id（`halogen-` 前缀）归一后与判官 id 互为后缀 ⇒ suffix ⇒ pass；C 站 unknown ⇒ PERM-4 unknown——三站行为符合各自事实、口径统一（R4 `MATCH_HALOGEN=suffix` 实测 + 本轮三站实测互证）。脚本输出的空 `station` 字段被 `Get-LoadedSnapshot` 的 `station = $Station` 覆盖 ⇒ 落盘值正确（中间态无实害） |
| #R28 | — | **8080 契约端口复核**：`Get-ReviewLoadedSnapshot` 硬编码 `-Port 8080` 与 `inventory/ports.yaml`（8080 = 本地推理引擎 API 面，scope [A,B,C]，三站一致）真值一致 ✓；C 站 8742/8743 是**测试容器临时端口**（非契约），U-11 登记不变 |
| #R29 | P3（登记） | **llama-server 形态跨站未实测**：当前 A/B/C 的 8080 后端均为 halogen 形态（studio 端点族）；`/slots` 回退路径（R1 #5）只有静态审查 + C 站无引擎时的部分验证，**无 llama-server 在位的三站真跑**。触发条件：任一站以 llama-single/llama-server 形态加载时补测（同 O-146 形态族登记口径） |
| #R30 | P3（登记） | **egress 判官跨站 opencode 版本差异未实测**：`Invoke-Judge egress` 推远端脚本跑站上 opencode——三站 opencode 版本/配置差异属 U-12 同族边界，本轮无 opencode 在位的站可实测。与 U-3 probe（键名/优先级）互补，登记待办 |

### 13.14 RULE-5 第九轮复审（llama-server 形态实测 · 中断收尾）记录（2026-12-12，v1.12）

执行 Round8 #R29 登记的 llama 形态实测——**未完成**：A 站实测中起临时 llama-server（Vulkan 构建默认 GPU 分层）与 halogen 同抢 GTT 触发**A 站失联**（登记 **O-195**，用户裁定放弃实测收尾）。已得证据：两站 llama.cpp 二进制/GGUF 在位、llama-server 可启动至 503 加载态、C 站 GTT 紧张时 radv 分配失败实测、`GGML_VK_DISABLE=1` 对该二进制无效。事故根因与操作失误自省、恢复清单见 O-195 与 [round9 报告](../_review/2026-12-12_rule5_round9.md)。**代码零变更**（golden 765/0、CHECKLIST 计数不变）；#R29 保持登记，恢复后按 O-195 清单补测。
| P3-c | P3 | `Get-JudgeCapability`：`trimmed` 缺失时 `tools=none⇒na`、`tools=cli⇒unknown`（不静默当 false） |
| P3-d | P3 | A2 措辞改为「改 1 字节 ⇒ `input_hash` 变化」，不写成判据报红 |
| P3-e | P3 | DESIGN 升 v1.5：`truncated` 仅 product 路按 40000，card/assertions 恒 false |
