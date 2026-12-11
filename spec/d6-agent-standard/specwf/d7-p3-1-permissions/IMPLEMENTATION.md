# 实施计划：D7-P3-1 权限模型（PERM-1..4 + 真值面）

---
id: d7-p3-1-permissions-IMPLEMENTATION
type: implementation
version: 1.0
status: draft
date: 2026-12-11
depends: [d7-p3-1-permissions-DESIGN, d7-p3-1-permissions-RESEARCH]
upstream: null
---

> **Feature**: O-190 · D7-P3-1 权限模型
> **Spec 步骤**: Step 5（实施计划；Step 6 独立审查待做）
> **设计基线**: [DESIGN.md](./DESIGN.md) v1.2 `verified`（Step 4 PASS-WITH-ISSUES 全回写；v1.2 为槽位端点事实澄清）
> **实施基线**: `agent-cli.ps1` + `agent-cli-lib/30-d7.ps1` 现行工作树（2026-12-11）
> **⚠ 行号口径**: 文内行号 = 2026-12-11 基线，**实施时以函数名为锚**；行号漂移不算偏离。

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

### 1.2 明确不做

- 物理隔离（容器/只读挂载/namespace）—— DESIGN D7 后置，触发条件未出现。
- 卡面 `role` 字段 —— DESIGN D1 已拒；角色由执行路径结构推导。
- J-1/J-2 评审前硬阻断 —— 仍由 `agent_pair_audit.py` 事后判；本批只补事实。
- 修改 `Verdict` / `l2_marks` / `d7_guard` 语义；不新增退出码。
- 新增 Python 判据 / 新门禁；PERM 判据本体在 PowerShell 纯函数内，离线夹具覆盖。

## 2. 版本、依赖与环境

| 项 | 约束 | 说明 |
|---|---|---|
| PowerShell | 5.1（最低）+ 7.x | 沿用现仓；**不得**用 PS7-only 语法（`??`、三元） |
| .NET API | `System.Security.Cryptography.SHA256` / `Get-FileHash` | 与既有 L1376/L1395 同族，不引新依赖 |
| JSON | `ConvertTo-Json -Compress -Depth 3` | PS5.1 保序；canonical = 键名升序（见 §4.2） |
| 远端 | bash 4 + curl + python3 | 复用 `_slot_gate.sh` 的形态（ASCII-only、`set -uo pipefail`） |
| Python | 无新增依赖 | 仅跑既有 `tests/test_agent_cli_libs.py` 与 `ops/rpc_check.py` |
| 文件编码 | `agent-cli-lib/*.ps1` 必须 UTF-8 **BOM** | 门禁 `ps1-bom` + `test_agent_cli_libs.py` ③ |
| 库清单 | **不改** `$Script:AGENT_CLI_LIBS`（仍 3 个 lib） | 新函数进 `30-d7.ps1`，避免改三处清单 |

## 3. 文件级改动清单

| 文件 | 区段 / 函数 | 改动 | 批次 |
|---|---|---|---|
| `ops/station-bin/agent-cli-lib/30-d7.ps1` | 末尾追加纯函数组（§4） | 新增 | B1/B2 |
| `ops/station-bin/agent-cli.ps1` | `Invoke-Judge` L6034-6116 | `egress`/`local` 注入只读 trim；无签名变更 | B3 |
| 同上 | `Invoke-Review` L6509-6965 | 采集 manifest/hash/能力/快照；注入 `permission`；打印 `PERM_*` | B4 |
| 同上 | `Invoke-Task` opencode 路 L2533-2548 / L3609-3646 | 本地引擎派发后采快照，写 `run.loaded_snapshot` | B1 |
| 同上 | claude 路 L4934-4952 | **不写** `loaded_snapshot`（非引擎派发） | B1 |
| 同上 | 盲判段（`Build-BlindPrompt` 调用点） | 追加 `blind.input_manifest` | B4 |
| `ops/station-bin/_models_snapshot.sh` | 新建 | SSH 侧 `/v1/models` + `/slots` 探测 | B1 |
| `ops/station-bin/_fm_golden_test.ps1` | 提取清单 + 用例区 | 追加函数名 + ≥24 断言 | B1/B2 |
| `spec/d6-agent-standard/ARCHITECTURE.md` | 运行记录字段表 | 追加 `loaded_snapshot` 一行 | B4 |
| `tests/test_agent_cli_libs.py` | 不改 | 跑一遍确认函数数守恒 | B4 |

## 4. 新增纯函数（`30-d7.ps1`，全部可离线提取）

### 4.1 函数签名与职责

```powershell
function ConvertTo-CanonicalJson {
    # 扁平对象：键名升序 → ConvertTo-Json -Compress；UTF-8 无 BOM 由调用方保证
    param($Obj)
}

function New-ManifestEntry {
    # 纯函数：给定已算好的哈希/体积/原始字符数，产出 manifest 条目
    param([string]$Role, [string]$Name, [string]$Sha256, [long]$Bytes,
          [int]$OriginalChars, [string]$Projection)
    # judge_chars: full ⇒ OriginalChars；head+tail:20000 ⇒ [Math]::Min(OriginalChars,40000)
    # truncated  : OriginalChars -gt 40000
}

function Get-InputHash {
    # 纯函数：返回 @{ state = 'ok'|'empty'; hash = 'sha256:...'|'' }
    param($Manifest)
}

function Get-JudgeCapability {
    # 纯函数：按 judge['type'] 映射 transport/tools/trimmed/profile_sha256
    param($Judge, [bool]$Trimmed = $false, [string]$ProfileSha = '')
}

function Test-Perm1Product {
    param([string]$BeforeSha, [string]$AfterSha)          # pass|fail|unknown
}
function Test-Perm2Capability {
    param($Capability)                                    # pass|fail|unknown
}
function Test-Perm3Input {
    param($Manifest, [string]$ManifestState, $BlindManifest)   # pass|fail|unknown
}
function Test-Perm4Loaded {
    param($Snapshot, [string]$Match)                      # pass|fail|unknown|n/a
}

function Get-PermissionSection {
    # 聚合：@ { product = @{before;after;mutated}; guard = [ordered]@{ 'PERM-1'='pass'; ... } }
    param([string]$BeforeSha, [string]$AfterSha, $Capability, $Manifest,
          [string]$ManifestState, $BlindManifest, $Snapshot, [string]$Match)
}
```

### 4.2 canonical JSON 规则（冻结）

- 条目键固定 8 个：`role, name, sha256, bytes, original_chars, judge_chars, projection, truncated`。
- `ConvertTo-CanonicalJson`：按键名 **升序** 构造 `[ordered]@{}` → `ConvertTo-Json -Compress -Depth 3`。
- `Get-InputHash`：每条一行，按 manifest 顺序用 `` `n `` 连接，UTF-8 字节 → `"sha256:" + (Get-Sha256Text …)`。
- 空 manifest ⇒ `state='empty'`、`hash=''`；调用方**不得**写 `input_hash`。
- 断言（夹具）：同一 manifest 两次同值；改 1 字节变红；中文内容按 UTF-8 计。

### 4.3 四要素 → 判据（实现层）

| 判据 | 输入 | pass 条件 | fail 条件 | unknown/n/a |
|---|---|---|---|---|
| PERM-1 | 产物文件哈希 before/after | 相等 | 不等 | 任一为空 ⇒ unknown |
| PERM-2 | `capability` | `tools=none∧trimmed=na` 或 `tools=cli∧trimmed=true∧profile_sha256` | `tools=cli∧trimmed=false` | 其余组合 |
| PERM-3 | manifest + state + blind | 5 条全满足（§4.4） | 任一违反 | 读不到 ⇒ unknown |
| PERM-4 | snapshot + match | `ok ∧ exact/suffix` | `ok ∧ none` | `unknown`；未写快照 ⇒ `n/a` |
| PERM-0 | 既有 `self_review_guard` | 仅**引用**，不新增判定 | — | — |

### 4.4 PERM-3 五条（与 DESIGN §3.4 逐条对应）

1. `hash` 可复算（`Get-InputHash(manifest).hash == 记录值`）。
2. `role` 集合 ⊆ `{card, product, assertions}`；出现 `producer_prompt/run_log/workspace_file` ⇒ fail。
3. 截断自洽：`truncated=true ⇒ original_chars>40000 ∧ judge_chars==40000`；`false ⇒ judge_chars==original_chars`。
4. `projection` ∈ `{full, head+tail:20000, task+body+accept+golden, assertions-digest}`；`role=assertions ⇒ assertions-digest`。
5. `state=empty` ⇒ 不得有 `hash`；`state=ok` ⇒ 必须有 `hash` 且 manifest 非空。

## 5. 数据结构契约（写盘形状）

### 5.1 `run.json.loaded_snapshot`（仅 opencode 本地引擎路）

```json
"loaded_snapshot": {
  "captured_at": "2026-12-11T08:00:00Z",
  "station": "B",
  "endpoint": "http://127.0.0.1:8080",
  "status": "ok",
  "models": [{"id":"halogen-qwen3.8-flash-next","loaded":true,"context_length":1048576}],
  "slots": {"total":4,"busy":0,"queue":0},
  "source": "/v1/models+active-generations"
}
```

- 槽位面：studio 用 `/api/inference/active-generations`（`_slot_gate.sh` L18，`parallel_slots/count`）；llama-server 回退 `/slots`，`source` 记实际端点。

- 探测失败 ⇒ `status=unknown`、`models=[]`、`source` 带错误 token（不省略字段）。
- claude 路 / egress 不写该键（DESIGN A6）。

### 5.2 `review.json.metadata` 增量

```json
"input_manifest": [ { "...": "见 §4.2" } ],
"input_hash": "sha256:...",
"capability": {"transport":"http-local","tools":"none","trimmed":"na","profile_sha256":null},
"judge_loaded_snapshot": { "...": "同 5.1 形状" }
```

`input_hash` 仅在 `state=ok` 时出现；`judge_loaded_snapshot` 仅对 `http-local`、以及声明了本地端点的 `local` 出现。

### 5.3 `review.json.permission`

```json
"permission": {
  "product": {"before":"sha256:...","after":"sha256:...","mutated":false},
  "guard": {"PERM-1":"pass","PERM-2":"pass","PERM-3":"pass","PERM-4":"n/a"},
  "checked_at": "2026-12-11T08:00:00Z"
}
```

- `guard` **跑过才加键**；`permission` 段在两条写盘路（判官失败路 / 正常路）都要出现。
- 失败路：`PERM-1..3` 可判（产物与输入仍存在），`PERM-4` 视快照；判官失败**不**使 PERM-1 fail。

## 6. 批次拆分（TDD：先红后绿）

### B1 事实落点（零判据）

| 任务 | 文件 | 先验红（RED） | 绿灯 |
|---|---|---|---|
| B1-1 纯函数骨架 + 夹具 | `30-d7.ps1` / `_fm_golden_test.ps1` | `New-ManifestEntry` 不存在 ⇒ 夹具报 fail | 8 条 manifest 断言绿 |
| B1-2 `input_hash` | 同上 | 同 manifest 两次不同 / 空 manifest 有 hash | 5 条哈希断言绿 |
| B1-3 快照脚本 + 采集 | `_models_snapshot.sh` / `agent-cli.ps1` | 脚本不存在 ⇒ 调用回落 unknown | 站上真跑 1 次 `status=ok` |
| B1-4 写 `run.json` | `agent-cli.ps1` L2533-2548/L3609-3646 | run.json 无 `loaded_snapshot` | 真跑 opencode 本地路，键存在且可复算 |

**B1 不写判据、不改 review 结论。**

### B2 判据本体（纯函数）

| 任务 | 先验红 | 绿灯 |
|---|---|---|
| B2-1 PERM-1 | 同哈希判 fail / 异哈希判 pass | 4 条断言（含空值 unknown） |
| B2-2 PERM-2 | `cli/false` 判 pass | 5 条枚举断言 |
| B2-3 PERM-3 | 非法 projection / 截断不自洽判 pass | 7 条断言 |
| B2-4 PERM-4 | `match=none` 判 pass / 无快照判 fail | 5 条断言 |

### B3 能力裁剪（probe 门先行）

| 任务 | 内容 | 门 |
|---|---|---|
| B3-1 probe | 在 C 站用临时 `OPENCODE_CONFIG` 验证 `permission: edit/bash/webfetch deny` 键名与优先级 | 探针输出存档；**不过 ⇒ B3-2 不做** |
| B3-2 注入 | `Invoke-Judge` 的 `egress`/`local` 分支：统一临时 cwd + `OPENCODE_CONFIG` + 结束后清理 | `profile_sha256` 可复算；失败 ⇒ `trimmed=false` + `trim_error` |
| B3-3 记录 | `capability` 段（传输/工具/trimmed/hash） | 4 条断言 + 1 次真跑读数 |

**B3 不改变 `http*` 判官路径**（`tools=none/trimmed=na`）。

### B4 接线、灰度报数与文档

| 任务 | 内容 |
|---|---|
| B4-1 review 接线 | 采 manifest（product+card）/before-after 哈希/能力/快照；两条写盘路注入 `permission`；打印 `PERM_*` |
| B4-2 盲判 | `review-blind=true` 时追加 `blind.input_manifest`（`role=assertions`） |
| B4-3 文档 | `ARCHITECTURE.md` 运行记录字段表追加 `loaded_snapshot` |
| B4-4 全量门禁 | `_fm_golden_test.ps1`、`test_agent_cli_libs.py`、`rpc_check --quick` 三绿 |

## 7. 接线细节（精确位置）

### 7.1 `Invoke-Task`（opencode 本地引擎）

- L2533-2548 已有 `$sg = Invoke-SlotGate -HostName $hostName -Port $port`。
- 紧随其后：`$loadedSnapshot = Get-LoadedSnapshot -Station $st -HostName $hostName -Port $port`（仅 `$id -like 'local/*'`）。
- L3609-3646 的 `$run` 里追加：`if ($loadedSnapshot) { $run['loaded_snapshot'] = $loadedSnapshot }`。
- claude 路（L4934）**不加**；`slot=$null` 的语义不变。

### 7.2 `Invoke-Review`

| 位置 | 动作 |
|---|---|
| L6668 `$pr = Resolve-ReviewProduct …` 之后 | `$productBefore = "sha256:" + (Get-FileHash -LiteralPath $product -Algorithm SHA256).Hash.ToLower()` |
| L6731 读 `$productText` 之后 | `$productChars = $productText.Length`（截断前）；`$cardChars`（读卡原文一次） |
| L6731-6737 截断后 | `$judgeChars = $productText.Length`；`New-ManifestEntry -Projection 'head+tail:20000'`（未截断则 `full`） |
| L6759-6781 判官调用前后 | 调用前 `$before`；循环结束再算 `$after`（重试只影响 after，不影响 before） |
| L6784 之后 | `$capability = Get-JudgeCapability -Judge $judge -Trimmed $trimmedFact -ProfileSha $profileSha`；`$snap = Get-ReviewLoadedSnapshot -Judge $judge` |
| L6807-6830（失败路）与 L6900-6960（正常路） | 写盘前注入 `$review['metadata']['input_manifest']` 等与 `$review['permission']` |
| 写盘前 | `PERM_1..4` 行打印（`pass/fail/unknown/n/a`） |

- `Get-ReviewLoadedSnapshot`：`http-local` ⇒ 站上探测；`local` ∧ `REVIEW_HTTP_BASE` 为回环 ⇒ 主控 GET；其余 ⇒ `$null`。
- 快照匹配用 `Get-NormalizedModelId` + 双向后缀（纯函数），`match` 入 `guard`。

### 7.3 能力裁剪注入（`Invoke-Judge`）

- `egress`：在远端脚本里 `export OPENCODE_CONFIG="$D/opencode.json"`，先写配置再 `cd "$D"` 执行；配置内容由 `Get-JudgeTrimProfile` 生成。
- `local`：`Push-Location` 到临时目录（`New-Item` 临时目录），`$env:OPENCODE_CONFIG` 指向临时配置，`finally` 恢复 env/cwd 并删除临时目录。
- 失败（写配置/切目录异常）：`$trimmedFact = $false`，`Write-Host "PERM_TRIM_FAIL: <token>"`，**继续**判官调用（灰度）。
- `profile_sha256` = 配置文本 UTF-8 的 `sha256:`（与 `Get-Sha256Text` 同口径）。

## 8. 兼容与失败模式

| 场景 | 行为 | 退出码 |
|---|---|---|
| 存量 run.json 无 `loaded_snapshot` | 消费者忽略；PERM-4 不判 | 不变 |
| 产物缺失 | 既有 exit 3 | 3 |
| 产物哈希读失败 | `permission.product` 记 `unknown`，PERM-1 unknown | 不变 |
| 快照探测超时 / 无 `/v1/models` | `status=unknown`，PERM-4 unknown | 不变 |
| CLI trim 配置不支持 | `trimmed=false` + `trim_error`，PERM-2 fail | 不变 |
| 判官调用失败 | 失败路也写 `permission`（PERM-1/3 可判） | 5/6/7 既有 |
| 跨租户评审 | 仍写内核区；产物只读；`permission` 同形 | 不变 |
| `--overwrite` | `permission` 整段覆盖（非追加） | 不变 |
| 盲判未跑 | 无 `blind.input_manifest`；PERM-3 只看主 manifest | 不变 |

## 9. 性能约束

| 操作 | 频次 | 成本上限 |
|---|---|---|
| 产物 SHA-256 before/after | 2 次/评审 | 40 KB 级文件 < 2 ms |
| 卡 SHA-256 | 1 次/评审 | < 1 ms（复用一次读取的字符数） |
| 站上快照 | ≤1 次 SSH/评审（仅 http-local / local-回环） | 8 s 超时，失败不重试 |
| `input_hash` | 1 次/评审 | 与 manifest 条数线性（≤3） |
| 判官调用 | **0 新增** | 不重复发请求 |

禁止：为了取字符数二次读产物；为快照重跑 slot gate；在重试循环内重复算 before。

## 10. 验收映射（Step 7 CHECKLIST 的输入）

| 验收 | 实施项 | 机判方式 |
|---|---|---|
| A1 快照可复算 | B1-3/B1-4 | 真跑 1 次，`status=ok` 且 `models[].loaded` 与即时探测一致 |
| A2 `input_hash` 稳定 | B1-2/B4-1 | 同产物两次评审同值；改 1 字节变红 |
| A3 判据可打红 | B2-1..4 | 每条 1 个反例夹具 |
| A4 存量零行为变化 | B1/B4 | `rpc_check --quick` + 现有 golden 677 断言全绿 |
| A5 物理隔离未做 | — | 文档显式登记（DESIGN §3.7） |
| A6 不写无关快照 | B1-4/7.1 | egress/claude 路无 `loaded_snapshot` |
| A7 四要素映射完整 | B2/B4 | `guard` 键含 PERM-1..4；PERM-0 引用 `self_review_guard` |

## 11. 未实测 / 待裁决（进入实施前必须保留）

| # | 项 | 门 / 处置 |
|---|---|---|
| U-3 | opencode permission 键名与 `OPENCODE_CONFIG` 优先级 | B3-1 probe；不过 ⇒ 不注入，`trimmed=false`（不静默降级） |
| U-5 | llama-server 形态无 `/v1/models.loaded` | `status=unknown`；PERM-4 unknown（不猜） |
| U-7 | runDir 其他件目录级写面 | 本批不判；登记后续 |
| U-8 | 别名归一误配 | 只做 exact/双向后缀；`none` ⇒ fail |
| U-9 | claude 路是否需快照 | 本批判定 n/a（非引擎派发）；若后续要求，另立 |

## 12. 回滚

- 删除新函数组 + `_models_snapshot.sh` + 三个写入点 ⇒ 回到 v1.1 行为；**无需迁移**。
- 已产出的 `permission`/`loaded_snapshot` 为 additive，旧消费者忽略。
- trim 可通过不再写 `OPENCODE_CONFIG` 立即停用（`profile_sha256` 保留为证据）。
- 不改证据链 recipe、不改 `Verdict`、不新增退出码 ⇒ 无链重建。

## 13. 幻觉抑制（Step 5 自检）

### 13.1 E1 事实核对（函数名锚定）

| 声明 | 证据 |
|---|---|
| `Invoke-Judge` 四档分流（http/http-local/local/egress） | `agent-cli.ps1` L6034-6116 |
| `egress` 在 `mktemp -d` 内跑、`local` 无目录隔离 | L6038-6076 |
| 产物读取/截断 40000（head+tail 20000） | L6731-6737 |
| `prompt_hash` = 提示词哈希 | L6803/L6817 |
| review 两条写盘路（失败路/正常路） | L6854 / L6960 |
| `self_review_guard` 已接线 | L6615-6664 / L6826 |
| run 记录字段与 `inputs_digest=card.sha256` | L1598-1604；L3609-3646 |
| slot gate 复用点 | L2533-2548；`_slot_gate.sh` L14-20 |
| 文件哈希既有口径 | `Get-FileHash` L1395 |

### 13.2 自检结论

- 全部改动 additive；PERM 判据为**纯函数**，可在 `_fm_golden_test.ps1` 离线真跑。
- 未把「无法验证的 opencode 键名」写成已支持（U-3 保留 probe 门）。
- 未把「物理隔离」写成已具备（§1.2 / DESIGN §3.7）。
- 未改 `Verdict`/`l2_marks`/`d7_guard`/退出码（§8）。
- 行号漂移风险已在文首声明，实施以函数名为锚。
