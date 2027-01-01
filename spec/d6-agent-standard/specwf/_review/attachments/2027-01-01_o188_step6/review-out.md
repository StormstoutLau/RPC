## 1. 结论
**PASS-WITH-ISSUES**

## 2. Findings 表
| # | 严重度 | 位置 | 问题 | 建议 |
|---|---|---|---|---|
| 1 | P2 | §4.2 / §8.1 U20 | `_dis_matches` 不允许 argv 通配项（如 `mcp__*`）匹配基线项，导致 U20 期望“detail 空”与实现/DESIGN 多出项语义冲突，必然红。 | 明确通配项是否算“多出”；若允许通配覆盖，则 `_dis_matches` 需同步允许 `a=="mcp__*"` 且 `b.startswith("mcp__")`，或修改 U20 期望。 |
| 2 | P2 | §5.1 | 声称兼容 Python 3.8+，但接口签名使用 `dict \| None`、`list[str]` 等 3.10/3.9 语法；无 `from __future__ import annotations` 说明。 | 将兼容下限改为 3.10+，或补 future import 并验证 3.8/3.9。 |
| 3 | P3 | §4.3 | `validate_bridge_truth` 在 argv 校验产生 detail 后仍追加“argv 已复核”info，可能红绿并存、语义误导。 | 仅在三项均通过时追加 info；或改文案为“已尝试复核”。 |
| 4 | P3 | §4.2 | `_argv_tools` 对空逗号项、`--flag=`、值以 `-` 开头等返回编码未登记为派生需求。 | 补入 DR-1 或单测说明，避免实现层隐性契约未登记。 |
| 5 | P3 | §8.2 | golden 断言数“+4”与 §4.5 实际新增断言（含可解析断言）可能不一致。 | 核对基线 pass 数，修正增量。 |

## 3. 重点检查
a) **模块与接口**：DESIGN §3.2/§4 模块均有实施；probe、`_parse_bridge_facts`、(k)、(l)、wrapper、golden、tests、OPEN-ISSUES 对应完整。`_argv_tools` 正则基本可实现 DESIGN 契约，但返回值编码与空值/空逗号项需登记。`_dis_covers` 覆盖语义正确；`_dis_matches` 多出项语义与 U20 冲突。`validate_bridge_truth` 四态分支顺序正确：failed→inactive类→未知warn→active；warn 返回已启用。probe shell 引号与 `|| true` 可避免非 active 退出码截断。

b) **依赖与版本**：无新增第三方依赖；stdlib API 选择基本可信。但 Python 3.8+ 兼容声明不可信，因类型注解语法需 3.9/3.10+。

c) **测试策略**：§8 基本覆盖 DESIGN §7 与不变式 1-7；先验红可在不改站上配置下稳定复现。主要缺口是 U20 与 `_dis_matches` 冲突，导致测试策略不可全绿。

d) **派生需求**：DR-1..DR-3 合理；但 `_argv_tools` 空值/空逗号/负值处理、info 追加条件等实现层契约未登记。

e) **实施步骤与回退**：Step 0-6 可执行，TDD 顺序合理；三站 settings 备份、jq 校验、sha 同步、门禁复核足够。回退点完整。

f) **范围一致性**：未发现偷渡 U-2/U-4/O-204 强约束改动；未改桥接 config、opencode.jsonc、plugins 数据；符合 DESIGN“不做”清单。

g) **事实/幻觉**：未发现明显虚构库/函数；行号口径已声明以函数锚为准。主要事实风险是 Python 兼容下限与测试期望不一致。
---
归档说明：原始输出仅将表格第 2 条单元格内裸竖线转义（dict \| None），内容未改（满足 md-tables 门禁）。
