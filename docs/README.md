# docs/ — 操作记录与手册

> **定位**：本目录放**操作记录、手册、排查与决策落档**（多按日期命名）；**规范/判据**在 [spec/](../spec/README.md)，**裁定**在 [adr/](../adr/README.md)。
> **索引**：全仓有元数据的文档见 [INDEX.md](./INDEX.md) —— 由 `py -3 ops/rpc_doc_index.py --write` 生成，**禁止手工编辑**；门禁 `doc-index` 会校验其新鲜度。

## 先看哪一篇

| 你要做什么 | 读哪一篇 |
|---|---|
| 起停引擎、跑模型、查端口与三站状态 | [三机推理集群使用手册](./三机推理集群使用手册.md) |
| StrixFold 1214 运维/升级/回滚/故障演练/监控 | [StrixFold 1214 运行手册](./2026-12-16_StrixFold-1214运维升级与故障演练Runbook.md) |
| 翻旧账（已退役模型/旧网关/旧引擎/历史性能；非真值） | 冷档纯文字参见 `archive/docs-history/2026-12-16_三机推理集群使用手册-v2.1-cold.md` |
| 看某个决策为什么这么定 | [决策代志 DEV-LOG-014](./DEV-LOG-014-decision-refinement.md) |
| 找某主题的调研结论 | [research/README.md](./research/README.md)（主题路由；每个主题只有一个承载文档） |
| 找未决问题 / 待办 | [OPEN-ISSUES](../spec/d6-agent-standard/OPEN-ISSUES.md)（唯一真值台账） |
| 找上游 PR / 引擎基线 | [TRACKER](../spec/upstream-tracker/TRACKER.md)（活数据唯一真值） |

## 目录分类（按文件名形态）

| 形态 | 例子 | 说明 |
|---|---|---|
| 手册 | `三机推理集群使用手册.md` | **活文档**，随站上实况更新；改配置后必须回写 |
| 决策代志 | `DEV-LOG-*.md` | 按编号追加（§NNN），**只追加不改写** |
| 日期落档 | `YYYY-MM-DD_<主题>.md` | 一次操作/排查/方案的快照；结论进 spec 或台账 |
| 调研 | `research/` | 主题级承载文档，入口见其 README |
| 生成索引 | `INDEX.md` | **生成物**，禁止手工编辑 |

## 冷热分离（手册 = 热，历史 = 冷）

- **热（活文档）**：`三机推理集群使用手册.md` 只保留**当前可操作事实**（拓扑/端点/主力模型/当前命令/当前限制）。改端口/模型/链路/站上配置后必须回写；单一真值以 `inventory/*.yaml`、`ops/cluster_const.py`、`adr/` 为准，手册不复制第二份真值。
- **冷（历史归档）**：已退役模型、旧网关/旧引擎、历史性能读数、旧排查长文与旧版本变更日志迁入 `archive/docs-history/<YYYY-MM-DD>_<主题>-cold.md`（**只追加不改写**，非真值，不被门禁索引）。手册中的冷档引用只写**纯文字路径**，不写 markdown 链接（`archive/` 不参与 `doclinks`）。
- **轮转纪律**：手册更新时同步做冷热分流 —— 新增当前事实进热文档；被替代/退役的旧段落到冷档后从热文档删除；冷档保留完整旧版快照以便溯源（例：`archive/docs-history/2026-12-16_三机推理集群使用手册-v2.1-cold.md`）。
- **规范**：活文档必须带五键 front-matter；记录按日期命名；跨主题建链接不复制；门禁 `doclinks/doc-index/doc-frontmatter/md-tables/doc-status/mirror/inventory` 必须通过。

## 检索纪律（零成本，先立规矩）

1. **找事实/命令** ⇒ `Grep` 全文（全仓 8.8 MB，毫秒级）。
2. **找某主题的权威文档** ⇒ [research/README.md](./research/README.md)。
3. **找"谁引用了这篇"** ⇒ 门禁 `doclinks`（已被全量算过，失效 0）。
4. **按 type/status 筛** ⇒ `py -3 ops/rpc_doc_index.py --type research` / `--status todo`。
5. **不要**在本目录手写"全量清单" —— 那份清单是 [INDEX.md](./INDEX.md)。

## 新增文档规则

- 带 YAML front-matter（`id/type/version/status/date` **五键齐全**）的文档会自动进 INDEX；写完跑 `--write` 重生成。
- **记录**（一次操作/排查/方案的快照）可无 front-matter，但必须按以下任一命名：
  `YYYY-MM-DD_主题.md` · `DEV-LOG-NNN-*.md` · `*_YYYYMMDD.md`。
- **活文档**（手册、长期方案等非记录命名）**必须**带五键 front-matter。
- 门禁 `doc-frontmatter` 校验以上三条；存量活文档在 `inventory/doc-frontmatter.yaml: legacy_living` 显式登记（只告警，补完即删行）。
- **一个主题只放一篇承载文档**；跨主题建链接，不复制内容（否则同一事实两处维护）。
- `research/` 下新增文档**必须**在 [research/README.md](./research/README.md) 对应分区登记一行；门禁 `research-index` 会逐篇核对（漏登即 FAIL 并点名）。
