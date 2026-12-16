# donsetch 工作站 agent CLI 评估：值不值得装

---
id: research-donsetch-agent-cli-2026-11-04
type: research
version: 1.0
status: done（结论已出；**主控已试点安装并验证 MCP**，三站未装）
date: 2026-11-04
depends: \[d6-agent-standard-OPEN-ISSUES]
upstream: \[ADR-0004]
------------------------------------------------------------------

> **触发**：`github.com/dondai44423/donsetch` —— 一个 Rust 写的本地 MCP/CLI「web for agents」，宣称 fetch / search / crawl / screenshot 四工具、零 API key。需要判断是否值得装到本集群工作站（A/B/C）的 agent CLI 上。
> **射程**：仅评估「装不装、装哪、怎么装、何时退」；**不含实际安装**，也不含把 MCP 真值纳入门禁（那属 ADR-0004 管理面改动）。
> **方法**：E1 仓库/源码审计（GitHub API + 浅克隆读 `npm/install.js`、`SECURITY.md`、`src/config.rs`）· E2 三站运行时盘点（SSH 实读 OS/glibc/Node/Chrome/MCP 清单）· E3 推断（明确标注）。

---

## 0. 结论前置（五句）

1. ★★ **主控已完成单点试点（§8），但仍不值得直接铺成三站基线**：功能上它补的是本集群**真实存在**的缺口，工程信号也强于同星数项目；但 3 个月仓库龄 + 单人维护 + V5 私有重写，够不上「基础设施」的稳定性门槛。
2. ★★ **缺口是真的**：claude 后端走 halogen（Anthropic 兼容网关）后，内置 `WebSearch` 不可用（E3 推断）；现有 MCP 只有 `fetch`（单 URL，不搜）与 `paper-search`（学术库）⇒ **通用 web 搜索 / 爬站 / PDF OCR / 截图四项全缺**。
3. ★ **工程质量高于预期**：1,300+ tests、`fuzz/`、`deny.toml`、`SECURITY.md`（72 h 响应 / 30 d 修复承诺）、353 KB CHANGELOG；`npm/install.js` 有 HTTPS-only + 拒降级重定向 + SHA256 校验 + 原子 rename。
4. ★ **三条硬约束**：**AGPL-3.0**（内部用无碍，一旦入镜像**分发**或对外提供网络服务即触发源码义务）· **keyless search 会把查询发给第三方搜索引擎**（`sensitivity.yaml` 的 `local-only` 内容不得当 query）· **反爬/Chrome TLS 隐身属合规灰区**（站点 ToS 由使用者承担）。
5. ★ **两条治理盲区已补（2026-11-04）**：MCP 清单、`settings.json` 的 `permissions`、桥接 `work_dir/mode/白名单` 提为真值 `inventory/agent-runtime.yaml`，`stations` 的 (j)/(k)/(l) 段逐站对账；桥接 MCP 策略明示 **deny** 且由 `disallowed_tools` 显式覆盖（详见 §4）。

---

## 1. 它是什么（E1：仓库事实，2026-11-04 读数）

| 项 | 读数 |
|---|---|
| 仓库 | `dondai44423/donsetch`（Rust，edition 2024） |
| 建仓 / 最后推送 | **2026-08-07** / **2026-11-03**（约 3 个月） |
| 星标 / fork / 开 issue | **969** / 64 / **1**（issue 编号已到 #316 ⇒ 绝大多数已关） |
| 许可 | **AGPL-3.0-only**（README 与 npm 元数据一致） |
| 发布物 | `v4.10.5`（2026-11-03）：linux-x64 **18.7 MiB** · linux-arm64 7.1 MiB（**core-only**）· darwin-arm64 18.9 MiB · darwin-x64 21.3 MiB · win32-x64 16.8 MiB，各带 `.sha256` |
| npm | `donsetch@4.10.5`，`engines: node>=18`，`postinstall: node install.js`，包体 99,884 B |
| 维护者 | 单人（npm maintainer `dondai1234` / 作者 Bishesh Bhandari） |

四个 MCP 工具（README §The 4 tools）：

| 工具 | 能力 |
|---|---|
| `web_fetch` | URL → 干净 markdown；HTTP 优先，遇 JS 壳/墙自动升级到无头浏览器；PDF + OCR；`focus` / `toc` / `section` / 分页 |
| `web_search` | **keyless** 多引擎（10+）并行 + 交叉共识 + 本地语义重排；BYOK 可选 |
| `web_crawl` | 同域 best-first 爬取，sitemap + frontier，`focus` 排序，**resume token**，**`respect_robots=true`** |
| `web_screenshot` | 同一条 tier-2 浏览器渲染 PNG |

**作者自己写明的边界**（比营销话术可信）：交互式 captcha（hCaptcha/reCAPTCHA/Turnstile）**本地不解**（需 unlocker key）；`fetch` **不查 robots**（只有 crawl 查）；纯文本/markdown/JSON 响应**不做结构化筛选**；keyless search 从**本机 IP** 打引擎，重载会限流。

---

## 2. 与本集群现状的对照（E2：三站实读）

### 2.1 运行时盘点（SSH，2026-11-04）

| 站 | OS | glibc | Node | npm | Chrome | 现有 MCP（`~/.claude.json`） |
|---|---|---|---|---|---|---|
| A 192.168.10.33 | Ubuntu 24.04.4 LTS | 2.39 | v20.20.2 | 10.8.2 | `/usr/bin/google-chrome`（157） | `MCP_DOCKER` · `fetch` |
| B 192.168.10.32 | Ubuntu 24.04.5 LTS | 2.39 | v20.20.2 | 10.8.2 | `/usr/bin/google-chrome`（157） | `fetch` · `paper-search` |
| C 192.168.10.37 | Ubuntu 24.04.5 LTS | 2.39 | v20.20.2 | 10.8.2 | `/usr/bin/google-chrome`（157，**2026-11-04 补装**） | `fetch` · `paper-search` |

三站均满足 linux-x64 预编译的 **glibc ≥ 2.35**；**Node/npm 已对齐**（`node v20.20.2` + `npm 10.8.2`，A 站 2026-11-04 由 Ubuntu 18.19.1 换到 NodeSource 20.x）；**Chrome 已对齐**（三站均 `157.0.8103.38`，A 由 156 / B 由 155 升级）。三站 `docker ps` 均**无 searxng**（此前只做过共驻实测，未常驻）。

### 2.2 能力缺口对账

| 能力 | 现状 | 缺口 | donsetch 是否补 |
|---|---|---|---|
| 通用 web 搜索 | `paper-search` 仅 arXiv/PubMed 等学术源 | **是**（halogen 后端下 Anthropic 内置 `WebSearch` 不可用，E3） | ✓ keyless 多引擎 |
| URL → markdown | `fetch` MCP（单 URL、无 JS、遇墙即失败） | 部分 | ✓ 含浏览器升级 |
| 站点爬取 | 无 | **是** | ✓ crawl + resume |
| PDF / 扫描件 OCR | 无 | **是** | ✓ PDFium + OCR |
| 截图 | 无 | **是** | ✓ |
| 反爬 / Chrome TLS | 无（WebFetch 还要 `skipWebFetchPreflight`） | 是（但属灰区） | ✓ |

> **判据说明**：E3 推断依据 = 本仓 2026-10-30 调研已确认 claude 走 halogen 的 `/v1/messages`；`WebSearch` 是 Anthropic 服务端工具，网关不实现即不存在。**未发请求实测**，见 §7。

---

## 3. 安全与供应链（源码级取证）

### 3.1 安装器（`npm/install.js`，逐条读过）

| 检查项 | 读数 |
|---|---|
| 下载协议 | **仅 HTTPS**；重定向若降到 HTTP 直接拒绝 |
| 完整性 | 下载同名 `.sha256` 并**逐字节比对**；不一致即失败 |
| 签名 | ✗ 无 GPG/sigstore —— **哈希与二进制同源**（GitHub Release 同时被改则可同时改），强度低于 SLSA |
| 落盘 | 先解到 `extract.tmp-<pid>`，再**原子 rename**；失败的 tarball/校验文件进 `finally` 清理 |
| 代理 | 支持 `HTTPS_PROXY` / `NO_PROXY`（CONNECT 隧道） |
| 失败回退 | 目录不可写时**优先复用已在 PATH/`~/.cargo/bin` 的二进制**，不把可用环境弄坏 |

### 3.2 运行时默认值（`src/` 与 `SECURITY.md`）

| 项 | 默认 | 对本集群的意义 |
|---|---|---|
| SSRF 防护 | `fetch.allow_private_egress = false`（`src/config.rs:108`） | **默认拒绝私网/loopback/元数据地址** ⇒ 不会把 192.168.10.x 内网当抓取目标；**不要打开** |
| 遥测 | **无**（`SECURITY.md` 明示；源码未见 analytics SDK） | 可接受 |
| 版本检查 | 默认有（3 s 超时）；`DONSETCH_NO_UPDATE_CHECK` 或 `CI` 可关（`src/cli/version.rs:60`） | 建议试点时**关掉**，出网面收窄 |
| MCP 传输 | 默认 **stdio**；HTTP 需显式开启 + bearer token + loopback Host 校验 | 保持 stdio，不开端口 |
| 凭据 / Cookie | 本地 state 目录，Unix `owner-only` 权限 | 与 `sensitivity.yaml` 的 `local-only` 同机落盘一致 |
| 页面 JS | tier-2 在 Chromium 内执行**抓来的页面脚本** | 与「用浏览器打开不可信站点」同风险；建议不给该二进制额外权限 |

### 3.3 风险清单

| 风险 | 等级 | 处置 |
|---|---|---|
| AGPL-3.0 传染 | 中 | 只在**站上用户目录**直装；**不进 ghcr 镜像**、不对外提供服务 ⇒ 不触发分发义务 |
| 单人维护 + 3 个月 + V5 私有重写 | 中 | 试点期锁版本（`4.10.5`），不自动更新；出问题直接删目录回退 |
| keyless search 出站 | 中 | 查询内容先过 `sensitivity.yaml`；`local-only` 资产**不得**作为 query |
| 反爬 / Chrome TLS 隐身 | 中 | 只用于公开文档/论文/Issue；不用于登录态站点批量抓取 |
| 供应链（哈希同源） | 低-中 | 试点可接受；若转正，改用**自建 Release mirror**（`DONSETCH_RELEASES_BASE`）并本地留档哈希 |

---

## 4. 集成成本与治理

| 成本项 | 读数 / 说明 |
|---|---|
| 安装 | 三站均 `node v20.20.2` + `npm 10.8.2`，可 `npm i -g`；仍**建议统一走 tarball** 以保证同形，且避开 postinstall |
| 磁盘 | 二进制 18.7 MiB；首次 OCR/rerank 再拉 **~61 MiB** 模型（用不到可不触发） |
| 上下文 | 工具 schema **2,369 tokens**（作者实测）；相对 1,048,576 上下文可忽略，但每轮都在 |
| 配置点 | `~/.claude.json` 的 `mcpServers` —— 真值 = [inventory/agent-runtime.yaml](../../inventory/agent-runtime.yaml)，`stations` (j) 段逐站比对 name/type/command |
| 飞书通道 | 桥接 `allowedTools` = `Read/Grep/Glob/Bash/Write/Edit`，**无 `mcp__*`** ⇒ 手机端看不到这四个工具（策略 = deny；settings 层的 `mcp__*` 放行已由 `disallowed_tools` 显式覆盖，同文件 `bridge` 段，(l) 段对账） |
| C 站 | Chrome **已装并与 A/B 对齐**（三站均 157.0.8103.38，2026-11-04）⇒ tier-2 具备；实际反爬行为仍未实测 |

> **治理含义（2026-11-04 已补）**：① MCP 清单、`settings.json` 的 `permissions`（allow/deny/defaultMode）、桥接 `work_dir/mode/白名单` 已提为真值 [inventory/agent-runtime.yaml](../../inventory/agent-runtime.yaml)，`stations` 的 (j)/(k)/(l) 段逐站对账（note 报 `mcp6/perm3/bridge1`；新增 server 或改权限不入表 ⇒ 全量门禁红）；② 桥接 MCP 策略明示为 **deny**，且 `disallowed_tools` 已覆盖 `mcp__fetch` / `mcp__paper-search`（只允许按 `mcp__server__tool` 具体名追加，并同步 ADR-0015）。**未做**：donsetch 本身未安装（§6.1 待批）。C 站 Chrome 与 A 站 npm **已补**（2026-11-04）。

---

## 5. 替代方案对照

| 方案 | 通用搜索 | 爬取 | PDF/OCR | 反爬 | 本地/无账号 | 许可 | 维护方 | 判定 |
|---|---|---|---|---|---|---|---|---|
| **现状**（`fetch` + `paper-search`） | ✗ | ✗ | ✗ | ✗ | ✓ | MIT/Apache | 多 | 保留为基线 |
| **donsetch** | ✓ | ✓ | ✓ | ✓（灰区） | ✓ | **AGPL-3.0** | **单人** | **试点** |
| **SearXNG + MCP 壳** | ✓（元搜索） | ✗ | ✗ | ✗ | ✓ | AGPL-3.0 | 社区 | 只补搜索；需常驻容器（实测 144 MiB） |
| **Crawl4AI** | ✗ | ✓ | 部分 | ✓（Playwright） | ✓ | Apache-2.0 | 社区 | 只补爬取；Python 重依赖 |
| **Firecrawl / Jina Reader** | ✓ | ✓ | ✓ | 云端代劳 | ✗（出网到厂商） | MIT / 私有 | 商业 | **违 local-only** |

---

## 6. 建议

**甲案（不装）**：维持 `fetch` + `paper-search`。代价 = 通用搜索/爬站继续靠人肉浏览器，agent 自主调研能力受限。
**乙案（推荐）**：**单点试点 2 周**（主控 Windows 或 B 站），验证「搜索质量 / 上下文 / 稳定性 / 合规」四项，再决定是否升级为丙。
**丙案（三站铺开）**：需先完成 §4 的两件治理动作 + C 站补 Chrome；**本次不建议**。

### 6.1 乙案执行清单（**主控已执行**；三站待批）

```bash
V=4.10.5
cd /tmp
curl -fsSLO "https://github.com/dondai44423/donsetch/releases/download/v${V}/donsetch-linux-x64.tar.gz"
curl -fsSLO "https://github.com/dondai44423/donsetch/releases/download/v${V}/donsetch-linux-x64.tar.gz.sha256"
sha256sum -c donsetch-linux-x64.tar.gz.sha256
mkdir -p ~/.local/bin && tar xzf donsetch-linux-x64.tar.gz -C ~/.local/bin donsetch
chmod +x ~/.local/bin/donsetch && ~/.local/bin/donsetch doctor
```

`~/.claude.json` 加一条（**保持 stdio、关更新检查、不碰 `allow_private_egress`**）：

```json
"donsetch": {
  "command": "/home/scott-lau/.local/bin/donsetch",
  "args": ["mcp", "--supervised"],
  "env": { "DONSETCH_NO_UPDATE_CHECK": "1" }
}
```

回退 = 删该 JSON 块 + `rm ~/.local/bin/donsetch`（state/cache 在 `~/.config/donsetch`，可一并删）；**不进镜像、不改 settings.json** ⇒ 不回写门禁。

### 6.2 升级 / 退出判据

1. **搜索可用性**：20 次真实查询成功 ≥ 16 次（80%），429/空结果 ≤ 10%。
2. **上下文成本**：单次结果 ≤ 50 KB（Claude Code 落盘阈值），不出现「每次调用都灌满预览」。
3. **稳定性**：试点期**零崩溃**、无 orphan 进程；`--supervised` 重启不超过 1 次。
4. **使用频率**：一周内 ≥ 3 次「现有工具做不到」的真实场景（crawl / PDF / 被墙站点）⇒ 才谈丙案；否则停在乙案或退回甲案。

---

## 7. 未实测登记

1. **主控已装 4.10.5 并验证**（§8：fetch / search / MCP 握手）；**三站仍未装**。
2. **keyless search 质量与限流未测**：10+ 引擎的实际命中率、429 率、中文查询表现均未知。
3. **C 站 Chrome 已装（157.0.8103.38），但 tier-2 行为仍未实测**：JS 壳/墙站点的升级、solve-and-bounce 均未跑。
4. **halogen 下 `WebSearch` 不可用属 E3 推断**：未发一次真实请求验证（若可用，缺口①要下调）。
5. **AGPL 入镜像分发的法务边界未确认**：本文按「不进镜像即不触发」处理，属工程口径而非法律意见。
6. **与现有 `fetch` MCP 的共存未测**：两者工具名前缀不同（`mcp__fetch__*` / `mcp__donsetch__*`），但模型选谁、是否重复调用未观测。

---

## 8. 主控试点与 Trae 集成（2026-11-04）

### 8.1 安装（直装 tarball，不走 npm postinstall）

| 项 | 读数 |
|---|---|
| 下载路径 | 主控**无法直连 GitHub HTTPS** ⇒ 由 B 站经 GitHub API 资产接口下载并 `sha256sum -c`，再 scp 回主控 |
| 校验 | 主控 `Get-FileHash` = `437876243936063c2f9148cb842073b531469787ee0f344da35d3646fa9a7df8`，与 `.sha256` 逐字一致 |
| 落点 | `C:\Users\Peng\Tools\donsetch\`（**不在仓库、不在 Trae 镜像**） |
| 组成 | `donsetch.exe` 20.6 MB + `onnxruntime.dll` 14.1 MB + `pdfium.dll` 7.2 MB |
| 版本 | `4.10.5` · `x86_64-pc-windows-msvc` · features `http,ocr,rerank` · profile `chrome-156` |

### 8.2 实测（主控网络条件下）

| 项 | 结果 |
|---|---|
| `fetch https://example.com` | **PASS**：tier 1 · 195 chars · 约 49 tokens |
| `search "rust async patterns" --intent code` | **部分**：7 条结果 / 8.9 s，但 **3/9 后端可用**（`bing blocked`×3、`ddg/mojeek/yahoo/brave/google` timeout） |
| rerank 模型 | **已解决（§8.5）**：原从 `huggingface.co` 下载失败 ⇒ 改用 `hf-mirror.com` 预置缓存，SHA256 与二进制内 pin 逐字一致（`e9d8…` / `d241…`）；复测 `[rerank] ONNX intra-op threads` 正常加载 |
| MCP 握手（stdio） | **PASS**：`serverInfo donsetch 4.10.5`；`tools/list` = `web_fetch` / `web_search` / `web_crawl` / `web_screenshot`；RC 0 |

> **结论**：主控的 donsetch **fetch / PDF / 爬取可用**；**search 是降级态**（可用但少、慢）。根因是主控出网限制（GitHub / HuggingFace / 多数搜索引擎被挡），不是 donsetch 缺陷。要完整搜索质量，应在站上跑（B/C 的 GitHub 可达）或给主控配可达代理/镜像。
>
> ★ **Desktop 环境差异（2026-11-04）**：桌面版内嵌 `claude.exe` 启动时会建本地代理/mTLS（`cli-diagnostics.jsonl` 的 `init_proxy_configured` / `init_mtls_configured`），donsetch 子进程继承该环境 ⇒ HTTP 层报 TLS 拦截证书、浏览器层 `ghost: no devtools ws line`；同一二进制在普通 shell 下 `fetch` 正常、`doctor` Browser launch=**pass**。已在 MCP `env` 加 `NO_PROXY=*` / `no_proxy=*` / `SSL_CERT_FILE`（Anaconda 合并 144 系统根），并实测「坏代理 + NO_PROXY=*」仍能直连成功；待桌面重启复测。

### 8.3 集成到主控 Trae 编程 agent（三案）

| 方案 | 做法 | 生效 | 评价 |
|---|---|---|---|
| **甲 MCP 注册（推荐）** | 在 `%APPDATA%\Trae CN\User\mcp.json` 的 `mcpServers` 加一条 | 需重载 MCP / 重启 Trae 窗口 | 4 个工具成为一等工具；schema 约 2.4k tokens |
| 乙 CLI（零配置） | 本 agent 通过 Shell 调绝对路径 | **立即可用**（本轮已实测） | 无工具 schema；结果需自行解析；不动全局配置 |
| 丙 HTTP MCP | `donsetch mcp --http --port 8765` | 需改 Trae 连接方式 | 多客户端共享；但新增常驻监听 ⇒ **不建议** |

MCP 配置块（stdio、关更新检查、保持 SSRF 默认）：

```json
"donsetch": {
  "command": "C:\\Users\\Peng\\Tools\\donsetch\\donsetch.exe",
  "args": ["mcp", "--supervised"],
  "env": { "DONSETCH_NO_UPDATE_CHECK": "1" }
}
```

要点：

- **绝对路径**：Trae 不保证继承 PowerShell 的 `PATH`。
- **不设** `DONSETCH_ALLOW_PRIVATE_EGRESS`（默认挡私网/loopback/元数据地址）。
- **不开** HTTP transport；`mcp.json` 只注册 stdio。
- 主控下 `search` 会带 `Degraded retrieval` 提示；属已知网络限制，不是故障。
- 生效：保存 `mcp.json` → 在 Trae MCP 面板刷新（或重启窗口）→ 应看到 4 个工具。回退 = 删该块 + 结束 `donsetch.exe` 进程。

**已落地（2026-11-04）—— Claude CLI + Claude Desktop**：

| 客户端 | 配置文件 | 状态 |
|---|---|---|
| Claude CLI 2.1.312 | `C:\Users\Peng\.claude.json` 的 `mcpServers` | **✔ Connected**（`claude mcp get donsetch`：Scope=User，stdio，`mcp --supervised`） |
| Claude Desktop（3p 构建） | 内嵌 `claude.exe` 读取 `C:\Users\Peng\.claude.json` 的 `mcpServers`；`%APPDATA%\Claude\claude_desktop_config.json` 也写了同一条（旧路径，兼容保留） | **定为静态 HTTP only（2026-11-04）**：已移除 `DONSETCH_BROWSER_BACKEND=headless`（实验证明无效）；使用规则写入 `~/.claude/CLAUDE.md`（Desktop 会话 `web_fetch` 一律 `tier:"1"`、禁用 `web_screenshot`）；JS 渲染任务转主机 CLI / Trae |

> **Desktop 验证方法**：① 进程树 `claude.exe → donsetch.exe → donsetch.exe`（已实测）；② 设置 → Connectors/MCP 应列出 `donsetch` 与 4 个工具；③ 直接在对话里说「用 donsetch 的 `web_fetch` 抓取 https://example.com，只回答标题和第一段首句」——预期回答 `Example Domain`。若看不到，重开窗口或检查 Connectors 里的开关。
>
> ★ **2026-11-04 复测提醒**：**新开 chat ≠ 重启应用**。实测主进程 `claude.exe`（pid 5080，14:47 启动）仍存活、旧 donsetch 守护（14:47/14:57）未换；配置是 15:06 才改的 ⇒ **headless env 还没被加载**。必须从托盘 **Quit** 或任务管理器结束 Claude，确认 `claude.exe` 全部退出后再打开。`donsetch doctor` 在桌面版 shell 里报 `command not found` 是因为**没加 PATH**，用绝对路径：`& "C:\Users\Peng\Tools\donsetch\donsetch.exe" doctor`。

两份配置均备份为 `*.bak-20261104`。回退 = 删对应 JSON 块（CLI 亦可 `claude mcp remove donsetch -s user`）。

### 8.4 与三站铺开的差异

- **主控**：MCP 给 Trae 用；search 降级；不产生产仓库文件。
- **三站**：claude code 读 `~/.claude.json` 的 `mcpServers`，新增 server **必须先登记** [agent-runtime.yaml](../../inventory/agent-runtime.yaml)，否则 `stations` (j) 会红；且桥接 MCP 策略 = deny，手机端仍不可用。
- **建议**：先按 §6.2 的四条判据跑满 2 周；三站铺开另走一次「先登记、再安装」，不直接复制主控做法。

### 8.5 模型下载镜像（rerank / OCR）

**donsetch 不支持 `HF_ENDPOINT`**：rerank 的两个 URL 在编译期硬编码（`src/search/rerank.rs:37-42`），所以「设环境变量换镜像」不成立。可行路径是**预置缓存**（二进制仍会校验 pin 死的 SHA256，镜像改包也过不了）：

| 项 | 值 |
|---|---|
| 缓存根 | `%LOCALAPPDATA%\donsetch`（`dirs::cache_dir()/donsetch`；可用 `DONSETCH_CACHE_DIR` 整体重定向） |
| rerank 目录 | `…\donsetch\rerank\`，文件名 `model_quantized.onnx` + `tokenizer.json` |
| 模型 SHA256 | `e9d8ebf845c413e981c175bfe49a3bfa9b3dcce2a3ba54875ee5df5a58639fbe` |
| 分词器 SHA256 | `d241a60d5e8f04cc1b2b3e9ef7a4921b27bf526d9f6050ab90f9267a1f9e5c66` |
| 镜像 | `https://hf-mirror.com/Xenova/ms-marco-MiniLM-L-6-v2/resolve/main/…`（主控实测 200） |

```powershell
$cache = "$env:LOCALAPPDATA\donsetch\rerank"
curl.exe -fL -o "$cache\model_quantized.onnx" `
  "https://hf-mirror.com/Xenova/ms-marco-MiniLM-L-6-v2/resolve/main/onnx/model_quantized.onnx"
curl.exe -fL -o "$cache\tokenizer.json" `
  "https://hf-mirror.com/Xenova/ms-marco-MiniLM-L-6-v2/resolve/main/tokenizer.json"
# 必须核对：与上表两个 SHA256 逐字一致
```

**OCR** 不需要镜像：源码的模型源本来就是 `https://www.modelscope.cn/models/greatv/oar-ocr/resolve/master`（`src/pdf/ocr.rs:24`），主控可达（实测 200）。

> ⚠ **镜像只解决模型下载，不解决搜索降级**：search 走的是各家搜索引擎，不是 HuggingFace。主控要提升搜索质量得配可达代理（`DONSEEK_PROXIES`）或在站上跑；HF 镜像对此无帮助。

### 8.6 JS 渲染页实证：example.com 的六种语言（2026-11-04）

| 视角 | 看到的内容 |
|---|---|
| 静态 HTML（HTTP 层，`tier auto` 未升级） | 只有 `<html lang="en">` + 一段英文；`lang_source: html_lang` |
| `/s.js` | `insertAdjacentHTML` 注入 `ar` / `zh` / `fr` / `ru` / `es`，再按 `navigator.languages` 把偏好语言置顶 |
| **主机 `--tier 2`** | **六种语言齐全**（本机 `zh-CN`，中文排第一）；`ghost-state.json` 的 render 缓存含 6 个 `<p lang=...>` |
| **Desktop 沙箱内 `tier: 2`** | `browser launch failed: ghost: no devtools ws line`；同机 shell 的 `screenshot` 成功、`doctor` Browser launch=**pass** |

> **判定**：这不是「配置无效」——同一二进制、同一配置在主机 shell 下 tier 2 正常；Desktop 的 donsetch 进程读环境返回 `AccessDenied`，且 `cli-diagnostics` 有 `init_proxy_configured` / `init_mtls_configured` ⇒ 限制在 Desktop 宿主（沙箱/代理），不在 MCP 注册。
> **两个操作口径**：① `auto` **不会**为「普通 HTML 里 JS 注入内容」升级浏览器（它只对 JS 壳/墙升级）⇒ 要看渲染后内容必须显式 `tier: "2"`；② Desktop 拿不到浏览器层时，语言/渲染类问题应回退主机 CLI（或 Trae）并注明「静态视图 vs 渲染视图」，不能把静态结果当成页面全貌。
>
> ★ **归因更正（2026-11-04 二次复测）**：Desktop 侧给出的「Chrome 156 GUI 子系统不写 stdout ⇒ donsetch 不兼容」**不成立**。读源码：donsetch 启动 Chrome 时 `stdout(Stdio::null())`、**`stderr(Stdio::piped())`**（`src/ghost/mod.rs:1355-1357`），扫描的是 **stderr** 的 ws 行（`scan_for_ws_url`，同文件 3074）；手工用临时 profile 启动 Chrome 156，ws 行确实在 **stderr**、stdout 为空、`DevToolsActivePort` 正常写出 —— 两者本来兼容。真实差异是 **Desktop 宿主下 Chrome 的 stderr 管道为空**（`launch_failure_detail` 的 `browser said nothing`），而主机 shell 下同二进制 tier 2 / `screenshot` 均正常。另：npm 最新版仍 **4.10.5**（`npm view donsetch version`），「升级 donsetch」当前无版可升。
>
> ★ **落地决策（2026-11-04）**：Desktop **只保留静态 HTTP 抓取**。已从 MCP `env` 移除 `DONSETCH_BROWSER_BACKEND=headless`（headless 实验无改善）；在 `~/.claude/CLAUDE.md` 增加使用规则：Desktop 会话 `web_fetch` 一律 `tier:"1"`、不调用 `web_screenshot`、JS 渲染任务转主机 CLI / Trae。`NO_PROXY` / `SSL_CERT_FILE` 保留（HTTP 层需要）。

---

## 9. 来源

- [github.com/dondai44423/donsetch](https://github.com/dondai44423/donsetch)（README / `SECURITY.md` / `npm/install.js` / `src/config.rs` / `src/cli/version.rs`；本地浅克隆 2026-11-04）
- [GitHub REST API: repos/dondai44423/donsetch](https://api.github.com/repos/dondai44423/donsetch)（建仓时间、星标、issue 数、许可）
- [GitHub Releases v4.10.5](https://github.com/dondai44423/donsetch/releases/tag/v4.10.5)（资产清单与体积）
- [npm registry: donsetch](https://registry.npmjs.org/donsetch/latest)（版本、`postinstall`、engines、maintainer）
- 三站 SSH 实读（2026-11-04）：OS / glibc / Node / npm / Chrome / `~/.claude.json` 的 `mcpServers`
- 本仓：[ADR-0004](../../adr/ADR-0004-统一管理入口为唯一管理面.md) · [ADR-0015](../../adr/ADR-0015-飞书远程操作桥接引入.md) · [sensitivity.yaml](../../inventory/sensitivity.yaml) · [OPEN-ISSUES `O-188`/`O-189`](../../spec/d6-agent-standard/OPEN-ISSUES.md)
