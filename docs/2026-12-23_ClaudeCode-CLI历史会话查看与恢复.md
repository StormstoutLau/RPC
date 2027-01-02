---
id: ops-claude-code-session-resume-2026-12-23
type: assessment
version: 1.0
status: done（2026-12-23 主控 Claude Code CLI 2.1.348 实测 help 与当前会话核对；仅文档归档，未改配置）
date: 2026-12-23
related: [research-strixfold-prompt-cache-2026-12-23]
---

# Claude Code CLI 历史会话查看与恢复

> **一句话**：交互式用 `/resume`（当前项目目录的选择器）或直接 `/resume <session-id>`；命令行用 `claude --resume` / `claude -r`、`claude -c`（最近一次）或 `claude --resume <session-id>`；会话文件在 `C:\Users\Peng\.claude\projects\<项目路径编码>\<session-id>.jsonl`，恢复时必须在同一项目目录启动。
>
> **关联**：[StrixFold prompt cache 调研](./research/2026-12-23_StrixFold-prompt-cache评估与上游社区调研.md) · [StrixFold 1214 Runbook](./2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md)

---

## 1. 交互式查看与恢复

在 Claude Code 里直接输入：

```text
/resume
```

- 打开**当前项目目录**的会话选择器，列出历史会话（可选中查看/恢复）。
- 直接指定会话：

```text
/resume 48eeb935-b68b-4d48-b12b-f6eeee354636
```

- `/resume` 按当前工作目录过滤；需先 `cd` 到对应项目目录再启动 `claude`。
- 会话可用 `-n/--name` 命名，之后可按名称 `/resume <name>` 或 `claude --resume "<name>"` 恢复。

## 2. 命令行恢复方式（2.1.348 实测 help）

| 命令 | 作用 |
|---|---|
| `claude --resume` / `claude -r` | 打开当前目录历史会话选择器（不指定值时） |
| `claude --resume <session-id>` | 按 session ID 直接恢复 |
| `claude --resume <name>` | 按会话名称恢复 |
| `claude --continue` / `claude -c` | 恢复当前目录最近一次会话，不弹选择器 |
| `claude --resume <id> --fork-session` | 恢复但创建新 session ID（复制会话，保留原会话） |
| `claude --session-id <uuid>` | 新建会话时指定固定 ID（不是恢复旧会话） |
| `claude -p --resume <id> "..."` | 非交互/脚本方式恢复并继续 |
| `claude --from-pr [number 或 URL]` | 恢复与 PR 关联的会话 |
| `claude --no-session-persistence` | 不持久化会话（之后无法恢复，仅 `--print` 可用） |
| `claude --bg --resume <id>` | 后台恢复/继续（同 ID 或复制），`claude attach ID或NAME` 可打开 |

本集群当前示例：

```powershell
cd F:\Fin_Agent\blogger_distillation

# 选择器
claude --resume

# 直接恢复当前长会话
claude --resume 48eeb935-b68b-4d48-b12b-f6eeee354636

# 不改变原会话，复制一份继续
claude --resume 48eeb935-b68b-4d48-b12b-f6eeee354636 --fork-session
```

## 3. 查看历史会话文件与 ID

会话记录位于：

```text
C:\Users\Peng\.claude\projects\<项目路径编码>\<session-id>.jsonl
```

当前示例：

```text
C:\Users\Peng\.claude\projects\F--Fin-Agent-blogger-distillation\48eeb935-b68b-4d48-b12b-f6eeee354636.jsonl
```

列出最近会话（只读查看，不要手改 jsonl）：

```powershell
Get-ChildItem "$env:USERPROFILE\.claude\projects" -Recurse -Filter *.jsonl |
  Sort-Object LastWriteTime -Descending |
  Select-Object -First 10 FullName, LastWriteTime, Length
```

只看某个项目：

```powershell
Get-ChildItem "$env:USERPROFILE\.claude\projects\F--Fin-Agent-blogger-distillation" |
  Sort-Object LastWriteTime -Descending
```

## 4. 容易混淆的命令

| 命令 | 作用 |
|---|---|
| `/resume` | 切换到另一个历史会话 |
| `/rewind` | 仍在当前会话内，回退到之前的对话/代码检查点（不是切换会话） |
| `/clear` | 清空当前上下文，不等于恢复历史 |
| `claude -c` | 直接继续当前目录最近会话 |
| `--fork-session` | 恢复时复制成新会话，避免与原会话并发冲突 |

## 5. 本集群注意事项

- **目录作用域**：会话按项目路径隔离；从其他目录启动 `claude` 看不到目标会话。先 `cd` 到项目目录。
- **并发恢复**：同一 session ID 被两个终端同时恢复可能冲突；需要并行时用 `--fork-session`。
- **长上下文恢复**：恢复旧长会话后首轮可能仍需冷读（本集群 320k 约 5 分钟；已配置 30 分钟看门狗与 450k 自动压缩）；命中内存/磁盘 prompt cache 后后续轮次只读少量后缀，详见 [prompt cache 调研](./research/2026-12-23_StrixFold-prompt-cache评估与上游社区调研.md)。
- **磁盘/缓存**：恢复/重载不会清空 sf-disk 磁盘缓存（同配置 identity 下可复用）；清理与回滚见 [Runbook §2.8](./2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md#28-prompt-cache-运行管理清理与回滚矩阵2026-12-23)。
- **无法找到会话**：确认项目目录一致、`.jsonl` 存在、未被 `--no-session-persistence` 禁用；若会话正在其他终端运行，改用 `--fork-session`。
