## §A 正面清单（核实为正确的关键声明）

| 设计/交付声明 | 取证（文件:行号 或 逐条计数） |
|---|---|
| canonical manifest 固定 8 键且升序：`bytes, judge_chars, name, original_chars, projection, role, sha256, truncated` | `40-code-30-d7.ps1` `ConvertTo-CanonicalJson`：`$order = @('bytes','judge_chars','name','original_chars','projection','role','sha256','truncated')`；按该数组顺序拼接，未加入其他键。 |
| canonical 哈希输入未使用 `ConvertTo-Json` | `40-code-30-d7.ps1` `Get-InputHash` 仅调用 `ConvertTo-CanonicalJson` 与 `Get-Sha256Text`；`ConvertTo-CanonicalJson` 手工拼 `{...}`，无 `ConvertTo-Json`。 |
| JSON 字符串转义为手工实现，非 ASCII 原样，仅转义 `\`、`"`、控制符 | `40-code-30-d7.ps1` `ConvertTo-JsonEscapedString`：仅对 `0x22`、`0x5C`、`code -lt 0x20` 转义，其余字符原样 append。 |
| 4 种 projection 枚举与 DESIGN/IMPL 一致 | `40-code-30-d7.ps1` `Test-Perm3Input` 枚举 `@('full','head+tail:20000','task+body+accept+golden','assertions-digest')`；`41-agent-cli.patch` 主判使用 `full`/`head+tail:20000`/`task+body+accept+golden`，盲判使用 `assertions-digest`。 |
| PERM-1 判据与 DESIGN 一致：相等 pass、不等 fail、空值 unknown | `40-code-30-d7.ps1` `Test-Perm1Product`：空/空白返回 `unknown`；相等返回 `pass`；否则 `fail`。 |
| PERM-2 冻结枚举与四态判定与 DESIGN 一致 | `40-code-30-d7.ps1` `Get-JudgeCapability` 对 `http/http-local` 返回 `none/na`，对 `local/egress` 返回 `cli`，未知 transport 返回 unknown；`Test-Perm2Capability` 对 `none+na`、`cli+true+profile` pass，`cli+false` fail，其余 unknown。 |
| PERM-3 六条规则在纯函数中均有对应实现 | `40-code-30-d7.ps1` `Test-Perm3Input`：state/empty/hash 复算、role/projection 枚举、截断/投影自洽、assertions 角色约束、empty/ok 约束、盲判单条与 hash 校验均存在。 |
| PERM-4 四态与 DESIGN 一致 | `40-code-30-d7.ps1` `Test-Perm4Loaded`：无快照 `n/a`；status 非 ok `unknown`；`exact/suffix` pass；`none` fail；其余 unknown。 |
| review 失败路与正常路均在写盘前注入 `metadata.input_manifest/input_hash/manifest_state/capability/judge_loaded_snapshot` 与 `permission` | `41-agent-cli.patch` 失败路 hunk `@@ -6851,6 +7001,20` 与正常路 hunk `@@ -6957,6 +7130,20` 均在 `$review | ConvertTo-Json ... | Set-Content` 前执行 `$review['metadata']...` 与 `$review['permission'] = $permSection`。 |
| task 路本地引擎派发前采集 `loaded_snapshot` 并写入 `run.json` | `41-agent-cli.patch` hunk `@@ -2569,6 +2621,14`：`if ($id -like 'local/*' -and $port -gt 0) { $loadedSnapshot = Get-LoadedSnapshot ... }`；hunk `@@ -3644,6 +3704,8`：`if ($loadedSnapshot) { $run['loaded_snapshot'] = $loadedSnapshot }`。 |
| `_models_snapshot.sh` 输出 7 键，与 `Get-LoadedSnapshot` 解析形状一致 | `43-models-snapshot.sh` Python `out` 含 `captured_at, station, endpoint, status, models, slots, source`；`41-agent-cli.patch` `Get-LoadedSnapshot` 返回同名 7 键，并对 `models` 做 `Where-Object { $_ }` 空值防护。 |
| TDD perm 断言运行时总数可复算为 54 | `42-golden-test.patch`：函数存在性 12；`New-ManifestEntry` 4；`Get-InputHash` 3；PERM-1 4；PERM-2 6；PERM-3 12；PERM-4 5；归一 2；capability 3；trim profile 1；section 2。合计 54。 |
| Step 9 RED 22 的构成与夹具结构可对应 | `42-golden-test.patch`：12 个 `Get-Command` 存在性断言 + 10 个 `if (Get-Command ...) { ... } else { Assert-True ... }` 行为组，合计 22。 |
| Step 10 ADD 审计正文确为 0×P1 / 0×P2 / 3×P3 | `32-step10.md` Phase 4 表仅列 `P3-1`、`P3-2`、`P3-3`，无 P1/P2 行。 |
| 版本号在 DESIGN/IMPL/CHECKLIST/Step8/Step10 间一致 | `20-DESIGN-v16.md` frontmatter `version: 1.6`；`21-IMPLEMENTATION-v13.md` `version: 1.3`；`22-CHECKLIST-v10.md` `version: 1.0` / `status: accepted`；`30-step8.md`、`32-step10.md` 均引用 v1.6/v1.3/v1.0。 |
| PS 5.1 兼容：新增 `Remove-Item` 均接 `| Out-Null` | `41-agent-cli.patch` local 分支 `Remove-Item $td -Recurse -Force -ErrorAction SilentlyContinue | Out-Null`；材料内未见其他新增裸 `Remove-Item`。 |
| PS 5.1 兼容：新增 `continue` 位于 `foreach` 内 | `41-agent-cli.patch` 快照匹配段：`foreach ($mm in @($judgeSnapshot['models'])) { ... if (-not $nid -or -not $normJudge) { continue } ... }`。 |

## §B 计数断言重验表

| 断言 | 声称值 | 你的复验值 | verdict |
|---|---:|---:|---|
| perm 断言总数 | 54 | 54（12 存在性 + 42 行为） | 属实 |
| CHECKLIST 总数 | 71 | 71（C-01..C-71，含 C-71） | 属实 |
| CHECKLIST ☑ | 68 | 67（C-71 为 `☐`） | 不属实 |
| CHECKLIST `—` | 3 | 3（C-42、C-55、C-60） | 属实 |
| CHECKLIST ✗ | 0 | 0 | 属实 |
| CHECKLIST 未勾 `☐` | 0（隐含） | 1（C-71） | 不属实 |
| ADD 审计 P1 | 0 | 0 | 属实 |
| ADD 审计 P2 | 0 | 0 | 属实 |
| ADD 审计 P3 | 3 | 3（P3-1/P3-2/P3-3） | 属实 |
| canonical 8 键 | 8 键 | 8 键 | 属实 |
| canonical 8 键升序 | 升序 | 升序 | 属实 |
| canonical 哈希输入无 `ConvertTo-Json` | 无 | `input_hash` 路径无；但盲判 `assertionText` 使用 `ConvertTo-Json` 后参与 blind hash | 不属实 |
| projection 枚举 | 4 种 | 4 种 | 属实 |
| card 路 `judge_chars ≤ original_chars` | 是 | `Test-Perm3Input` 对 `task+body+accept+golden` 仅在 `judge_chars > original_chars` 时 fail | 属实 |
| product 截断路 `judge_chars ≥ 40000` | 是 | `Test-Perm3Input` 对 `truncated=true` 要求 `original_chars > 40000` 且 `judge_chars ≥ 40000` | 属实 |
| product `original_chars > 40000` 必须截断 | DESIGN §3.4 语义 | PERM-3 未强制 `role=product ∧ original_chars>40000 ⇒ truncated=true/head+tail`；仅强制 `head+tail ⇒ truncated`、`full ⇒ not truncated` | 不属实 |
| review 双写盘路均注入 metadata/permission | 是 | 失败路与正常路均在 `Set-Content` 前注入 | 属实 |
| 硬拒 `return 3` 在写盘前 | 是 | 提供的 `41-agent-cli.patch` 未包含硬拒 `return 3` 上下文，无法定位其相对写盘位置 | 无法核验 |
| 盲判使用独立 manifest | 是 | `41-agent-cli.patch` 盲判段生成 `$blindManifest`、`$blindHash`，并写入 `$blindSection['input_manifest']` | 属实 |
| 盲判输入面口径与主判一致 | 是 | 盲判条目使用同一 `New-ManifestEntry` 形状；但断言文本由 `ConvertTo-Json -Compress` 生成，存在跨版本序列化风险 | 部分属实（按三值 verdict：不属实） |
| task 快照接线真实存在 | 是 | `41-agent-cli.patch` 可在 `Invoke-Task` 与 `$run` 构造处定位 | 属实 |
| `_models_snapshot.sh` 7 键 JSON | 7 | 7 | 属实 |
| `Get-LoadedSnapshot` models 空值防护 | 有 | `models = @($obj.models | Where-Object { $_ })` | 属实 |
| 新增纯函数数量 | 11 | 12（含 `ConvertTo-JsonEscapedString`） | 不属实 |
| 每条 perm 断言均有 `Get-Command` 存在性前置 | 是 | 存在性检查为组级 `if (Get-Command ...)`，不是每条 `Assert-True` 行级前置；且夹具顶部提取清单对缺失函数仍 `throw` | 不属实 |
| ARCHITECTURE §3.1 与 DESIGN/实现字段同键同名 | 是 | review 侧一致；`run.json.loaded_snapshot` 表仅列 `status/models/slots/source/captured_at`，未列 `station/endpoint` | 不属实 |
| 台账 O-190 边界与 Step9 一致 | U-3/U-11/U-12 | Step9 与台账均登记 U-3/U-11/U-12 | 属实 |
| PS 5.1：`Remove-Item` 接 `Out-Null` | 是 | 新增 local 临时目录清理已接 | 属实 |
| PS 5.1：`continue` 只在 foreach 内 | 是 | 新增 `continue` 位于 `foreach ($mm in ...)` 内 | 属实 |
| PS 5.1：无跨版本不确定序列化参与哈希 | 是 | 盲判 `assertionText = ConvertTo-Json -Compress` 后参与 blind hash | 不属实 |

## §C findings

| # | 级别 | 位置 | 问题 | 修复方向（一句话） |
|---|---|---|---|---|
| 1 | P2 | `22-CHECKLIST-v10.md` §4 C-71；§0/头部 | CHECKLIST 声称 68 ☑ / 3 — / 0 ✗，但 C-71 实际为 `☐`，复验为 67 ☑ / 3 — / 1 ☐ / 0 ✗。 | 将 C-71 按证据回填为 ☑ 或 —，并同步总计数。 |
| 2 | P2 | `41-agent-cli.patch` 盲判段 `@@ -6880,6 +7044,13` | 盲判断言文本用 `ConvertTo-Json -Compress` 生成后参与 `blindHash`，与“哈希输入无 ConvertTo-Json / 跨 PS 版本一致”的纪律冲突。 | 盲判断言文本也改用固定手工序列化或冻结跨版本一致文本口径。 |
| 3 | P2 | `40-code-30-d7.ps1` `Test-Perm3Input`；DESIGN §3.4 | PERM-3 未强制 product 路 `original_chars > 40000 ⇒ truncated=true/head+tail`，可构造 large product + `full` 仍 pass。 | 增加 product 路 original>40000 必须 truncated/head+tail 的机判，或在 DESIGN 明确该规则不属于 PERM-3。 |
| 4 | P2 | `41-agent-cli.patch` `Get-ReviewLoadedSnapshot`；IMPL §7.2/N5 | `http-local` 且无 `REVIEW_HTTP_BASE` 但 `$judge['station']` 为空时返回 `$null`，导致 PERM-4 `n/a`；IMPL 要求“站为空 ⇒ unknown”。 | 站为空应返回 `status=unknown` 快照或等价 unknown 事实，而不是 n/a。 |
| 5 | P2 | `43-models-snapshot.sh`；DESIGN §3.5；IMPL §5.1 | 脚本只探测 `/api/inference/active-generations`，未实现 llama-server `/slots` 回退，且 `source` 固定为 active-generations。 | 补 `/slots` 回退并让 `source` 记录实际端点，或同步文档取消回退声称。 |
| 6 | P2 | `31-step9.md` §1；`22-CHECKLIST-v10.md` C-09；`40-code-30-d7.ps1` | 声称新增 11 个纯函数，但代码实际新增 12 个（含 `ConvertTo-JsonEscapedString`），夹具也提取 12 个。 | 将“11 个”更正为 12，或明确排除辅助函数并同步夹具计数。 |
| 7 | P2 | `42-golden-test.patch` 顶部提取清单 | 新增函数名被加入仍会 `throw` 的 AST 提取清单；若函数缺失，夹具会在 perm `Get-Command` 断言前中断，与“函数缺失只记 FAIL 不中断”的 RED 可观测性声称不完全一致。 | 将 perm 函数提取改为容错/跳过，或证明 RED 时已有可提取桩函数。 |
| 8 | P3 | `50-ARCHITECTURE-31.md` §3.1 | `run.json.loaded_snapshot` 字段表只列 `status/models/slots/source/captured_at`，未列实现写入的 `station/endpoint`。 | 补齐 ARCHITECTURE 字段表，使其与 DESIGN §5.1 和实现写盘键一致。 |
| 9 | P3 | `40-code-30-d7.ps1` `Test-Perm3Input` 盲判规则 | 盲判规则只校验 `BlindHash == sha256(AssertionText)`，未校验盲判 manifest 条目自身 `sha256` 是否等于 `BlindHash`。 | 增加 blind entry.sha256 与 BlindHash 一致性校验。 |
| 10 | P3 | `41-agent-cli.patch` `Get-LoadedSnapshot` / `Get-PermissionSection` | 时间戳使用 `.ToString('o')`，输出 `+00:00` 形式；DESIGN/IMPL 示例为 `Z` 形式。 | 统一时间戳格式或在文档声明接受 ISO offset 形式。 |
| 11 | P3 | `43-models-snapshot.sh` | 写入 `/tmp/_models_snapshot_models.json` 与 `/tmp/_models_snapshot_slots.json` 后未清理。 | 在脚本末尾删除临时 JSON 或使用临时目录清理。 |
| 12 | P3 | `41-agent-cli.patch` `Invoke-Judge` local 分支 | `New-Item` / `WriteAllText` 在 `try` 前执行，若失败不会进入 `finally` 清理临时目录。 | 将临时目录创建与配置写入纳入 try/finally 清理范围。 |
| 13 | P3 | `22-CHECKLIST-v10.md` C-42 | C-42 为 `—`，有原因但未见明确后续动作；Step10 边界表也未覆盖 C-42。 | 为 C-42 补后续动作或改为不适用并说明不纳入本批边界。 |
| 14 | P3 | `22-CHECKLIST-v10.md` C-27 | C-27 证据称 PERM-3 反例 9 条，但夹具 PERM-3 fail 断言复验为 8 条。 | 校正 C-27 反例计数或补足缺失反例。 |

## §D 复审结论

**有条件通过**。

主要阻塞条件是：CHECKLIST 计数与状态不一致（C-71 未回填导致 68 ☑ 声称不成立）、盲判 hash 输入仍使用 `ConvertTo-Json` 带来跨 PS 版本不确定性、PERM-3 对 product 截断规则存在可绕过缺口、`Get-ReviewLoadedSnapshot` 站为空时 n/a 与 IMPL unknown 口径漂移。上述问题不改变 PERM-1/2/4 主体判据和双写盘路接线的基本有效性，但在“最终交付批次”口径下应先修正或明确登记为已接受边界。