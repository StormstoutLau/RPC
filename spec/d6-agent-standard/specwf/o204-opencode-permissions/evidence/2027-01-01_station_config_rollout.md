# O-204 站上配置铺开记录（2027-01-01）

> 证据分级：E1（本会话 ssh 实测；可重放命令见下）

## 1. 配置改动（只增两键：`permissions` + `agents.readonly`）

| 站 | 改前 sha256（16 hex） | 改后 sha256（完整） | 备份 | `jq empty` 改前/改后 |
|---|---|---|---|---|
| A | `e1458abb509ac7be` | `62413fd990a95afab6849909fe8a7f44eb059b5691c078d6ac286ce52746b97b` | `~/.config/opencode/opencode.jsonc.bak-pre-o204-20270101` | OK / OK |
| B | `68c1784056cc17d5` | `1c52906b2a0fc460c36b6ba00869333f15c6882b05374c0f52254df107dea9a0` | 同 | OK / OK |
| C | `68c1784056cc17d5` | `1c52906b2a0fc460c36b6ba00869333f15c6882b05374c0f52254df107dea9a0` | 同 | OK / OK |

- 写入脚本：站上 `python3 /tmp/o204_apply_station.py`（`json.loads` → 顶层按 `$schema, model, permissions, agents, …` 重排 → `json.loads` 校验 → `mkstemp` + `os.chmod(原权限位)` + `os.replace`；备份 `[ -e bak ] || cp -a` 不覆盖）。
- 改后 `inventory/agent-runtime.yaml` 的 `opencode.sha256.{A,B,C}` 同步为上述完整值。

## 2. 生效方式（U-1 结论）

- 三站均 `opencode reload` ⇒ `Configuration reloaded`（rc=0）；随后 `opencode debug agents`（**经后台服务**）均出现 `readonly`（14 个 agent：4 ARS 子代理 + build/compaction/explore/general/memorize/memorize-extract/plan/**readonly**/summary/title）⇒ **`opencode reload` 足够，无需 `service restart`**。
- 默认 `build` agent 规则序列未变（base → `question allow` → 全局 `*/* allow` + `.env` 三条 + `external_directory deny` → 内置 `browser deny`/`skill browser deny`）。
- `readonly` agent 规则序列（经服务实读）：base → 全局（`*/* allow` → `.env` 三条 → `external_directory deny`）→ **agent rules**（`*/* deny` → `read * allow` → `glob * allow` → `grep * allow` → `.env` 三条）→ 内置 `browser deny`/`skill browser deny`。

## 3. `stations` 门禁读数（`py ops/rpc_check.py --only stations`，2027-01-01）

```
与 inventory 期望一致: ~/.config/opencode/opencode.jsonc  A=62413fd990a95afa B=1c52906b2a0fc460 C=1c52906b2a0fc460
A 站 opencode 权限面与基线一致（permissions 5 条 · agents.readonly 7 条）
B 站 opencode 权限面与基线一致（permissions 5 条 · agents.readonly 7 条）
C 站 opencode 权限面与基线一致（permissions 5 条 · agents.readonly 7 条）
note: … /mcp6/perm3/ocperm3/bridge1/orphxstale0
结论: PASS · 绿灯 0 · 黄灯 1 · 红灯 0（黄灯为既有 WARN：conf 未登记条目 / claude.mkt known_drift / B·C 长龄 opencode 服务进程）
```

## 4. U-3 项目级配置核查

- 三站 `find /home/scott-lau/agent-workspaces -maxdepth 4 \( -name 'opencode.json' -o -name 'opencode.jsonc' -o -name '.opencode' \)` ⇒ **0 命中**（无项目级 opencode 配置合并）。
