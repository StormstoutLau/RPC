# 2026-11-18 cc-switch 连接 C 站 halogen 不可用排查与 1M 配方落档

> **范围**：主控 Claude Code CLI → cc-switch 本地代理 → C 站 halogen 的故障排查、恢复过程与 1M 正式配方落地。
> **结论**：不可用的直接原因是**主控 `127.0.0.1:18082` SSH 隧道未启动**；C 站 halogen 本身正常。
> 恢复隧道后链路全通，并把 C 站 stock 1M 从「运行时手工档」升级为**正式容器配方** `qwen3.8-flash-next-1m`。

---

## 1. 现象

- 主控 Claude Code CLI 选择 cc-switch 的 `Halogen Qwen3.8 1M (C)` provider 后请求失败。
- cc-switch 返回 `502`，错误为 `tcp connect error 10061（目标计算机积极拒绝）`。
- C 站 halogen 容器本身 `Up`，站内 `127.0.0.1:8080/health` 正常。

## 2. 根因

链路：Claude Code → `127.0.0.1:15721`（cc-switch 代理）→ C provider 上游 `127.0.0.1:18082` → SSH 隧道 → C 站 `127.0.0.1:8080`。

断点在 **18082 隧道**：

| 检查项 | 实测 |
|---|---|
| cc-switch 代理监听 | `127.0.0.1:15721`（PID 38436，正常运行） |
| 当前 provider | `c02af644-8f0a-40ae-8235-79ad3bcdf1fa` = `Halogen Qwen3.8 1M (C)` |
| provider 上游 | `http://127.0.0.1:18082` |
| 主控 18082 监听 | **无** |
| provider 健康记录 | **18 次连续失败**，最后错误 `10061` |
| 最近请求日志 | `502`，`request_model=claude-opus-5/claude-haiku-5-5`，`model=qwen3.8-flash-next` |
| C 站 8080/8731 直连 | 主控直连均失败（容器只绑定站内 loopback） |

启动脚本 `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\cc-switch-tunnels.cmd` 本身包含三条隧道；实测只有 **18083（A 站）** 存活（PID 37448，2026-11-06 启动），18081（B）与 18082（C）缺失 ⇒ 登录自启未完整拉起。

## 3. 处置

### 3.1 恢复隧道

首次用 `Start-Process` 启动 18082，健康检查可通过，但**命令结束后进程被回收**（当前工具 shell 的作业清理）。
改用 WMI 创建独立进程后存活：

```powershell
$exe='C:\Windows\System32\OpenSSH\ssh.exe'
$a='-N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -L 127.0.0.1:18082:127.0.0.1:8080 scott-lau@192.168.10.37'
Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{CommandLine="$exe $a"}
```

| 隧道 | 目标 | 结果 |
|---|---|---|
| `127.0.0.1:18082` | C 站 `127.0.0.1:8080` | 已起（PID 16688） |
| `127.0.0.1:18081` | B 站 `127.0.0.1:8080` | 顺带恢复（PID 45080） |
| `127.0.0.1:18083` | A 站 `127.0.0.1:8080` | 原有存活（PID 37448） |

### 3.2 C 站重启为 stock 1M

先停旧 262k 容器，再用统一 `containers` 入口按 1M 参数启动：

```powershell
py ops\cluster.py containers down --station C --name halogen --go
py ops\cluster.py containers up --station C --image "<halogen 0.19.1 digest>" --name halogen `
  --publish 127.0.0.1:8080:8731 --publish 127.0.0.1:8731:8731 `
  --group-add 44 --group-add 992 --device /dev/kfd --device /dev/dri `
  --volume /data/models/hgn/peonist-ai/halogen-qwen3.8-flash-next:/hgn `
  --volume /data/models/hgn/peonist-ai/qwen38-flash-next-tokenizer:/tokenizer:ro `
  --env HALOGEN_CHECKPOINT=/hgn/qwen38-flash-next-v2.hgn --env HALOGEN_TOKENIZER=/tokenizer `
  --env HALOGEN_KV_SLOTS=4 --env HALOGEN_CTX=1048576 --env HALOGEN_ROPE_YARN=4 --env HALOGEN_KV8=1 `
  --ipc host --ulimit memlock=-1:-1 --go
```

### 3.3 升为正式配方

手工 `containers up` 只解决当次运行；随后补齐正式配方，后续统一用 `load`：

- [cluster_const.py](../ops/cluster_const.py)：新增 `CONTAINER_MODELS["qwen3.8-flash-next-1m"]`，并新增路由
  `qwen3.8-flash-next-1m` / `qwen3.8-flash-next-1m-c` → C。
- [models.yaml](../inventory/models.yaml)：新增 alias 条目（`stations: [C]`、`conf: []`、`route: C`）。
- [model-families.yaml](../inventory/model-families.yaml)：归入 qwen 族。
- [2026-10-27 文档](2026-10-27_GLM1M_Qwen1M_启动与cc-switch接入.md)：更新「C 站 1M 只是运行时档」的过期表述。
- [DEVELOPMENT-LOG.md](../spec/d6-agent-standard/DEVELOPMENT-LOG.md)：记录本次变更与验证。

标准载入命令：

```powershell
py ops\cluster.py load qwen3.8-flash-next-1m-c
```

## 4. 验证

| 层级 | 命令/检查 | 结果 |
|---|---|---|
| C 站 health | `curl 127.0.0.1:8080/health` | `ok`，`context=1048576`，`kv_pool=1048576` |
| C 站 env | `docker inspect halogen` | `HALOGEN_CTX=1048576`、`ROPE_YARN=4`、`KV8=1`、`KV_SLOTS=4`、`MAX_TOK=16384` |
| 主控 18082 | `POST /v1/messages` | `C_TUNNEL_OK` / `C_1M_OK` |
| cc-switch 15721 | `POST /v1/messages` | `CC_PROXY_OK` / `CC_1M_OK` |
| Claude Code CLI | `claude -p "Reply exactly: ..."` | `CC_CLI_OK` / `CC_CLI_1M_RECIPE_OK` |
| 资源 | `free -g` / GTT | 可用约 91 GB，GTT 约 27 GB，无 `LOWERING THE POOL` |
| 门禁 | `syntax` / `aliases` / `model-families` / `inventory` / `models` / `halogen-assets` | 全 PASS |

## 5. 当前状态

| 项 | 状态 |
|---|---|
| B 站 halogen | 无审查 abliterated 1M，`context=1048576` |
| C 站 halogen | stock 1M（正式配方），`context=1048576`，`MAX_TOK=16384` |
| 主控隧道 | 18081 → B、18082 → C、18083 → A |
| cc-switch provider C | 上游 `127.0.0.1:18082`，已恢复 |

## 6. 复盘与纪律

1. **`Start-Process` 启的隧道活不过命令结束**：工具 shell 的作业对象会回收子进程。需要常驻时用 WMI `Win32_Process.Create`，或走登录启动脚本。
2. **登录自启可能只拉起部分隧道**：本次只有 18083 存活。重启/重新登录后应检查三条端口；缺失时重跑 `cc-switch-tunnels.cmd`。
3. **C 站只绑 loopback**：主控不能直连 C:8080/8731，隧道是硬前提。
4. **1M 的代价**：`HALOGEN_MAX_TOK` 降到 16384（1M KV 预留），属预期；262k 档仍保留为默认配方。
5. **同站互斥**：stock 262k、stock 1M、abliterated 共用容器名 `halogen` 与 8080/8731，同一站同时只能跑一个；跨站可并存（当前 B 无审查 + C stock）。
6. **不要把 `containers up` 当长期入口**：它只解决当次运行；长期用 `load qwen3.8-flash-next-1m-c`，配方单一真值在 `cluster_const.py`。

## 7. 参考

- [主控 SSH 通道与命令清单](2026-11-17_主控SSH通道与命令清单.md)
- [2026-10-27 GLM1M/Qwen1M 启动与 cc-switch 接入](2026-10-27_GLM1M_Qwen1M_启动与cc-switch接入.md)
- [三机推理集群使用手册](三机推理集群使用手册.md)
- [cluster_const.py](../ops/cluster_const.py)
- [models.yaml](../inventory/models.yaml)
- [model-families.yaml](../inventory/model-families.yaml)
