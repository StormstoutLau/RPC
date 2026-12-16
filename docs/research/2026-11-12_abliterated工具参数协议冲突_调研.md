# abliterated 权重写含 `</parameter>` 的文件时参数丢失 —— 根因与解决方案调研

---

id: research-abliterated-tool-param-2026-11-12
type: research
version: 1.0
status: done（结论已出；**只做只读探针，未改任何生产配置**）
date: 2026-11-12
depends: \[DEV-LOG-016-halogen-0191-shadow, research-2026-11-05-halogen-uncensored]
upstream: \[O-182, O-181]
------------------------------------------------------------------

> **触发**：[DEV-LOG-016](../DEV-LOG-016-halogen-0191-shadow.md) §2.4 发现「0.19.1 + abliterated 写含 `</parameter>` 的内容时丢字符」，当时归因为「权重行为」。用户要求进一步调研是否有解决方案。
> **射程**：定位「是模型还是 parser」→ 给出可落地绕过 → 判断是否需要上游。**不含代码改动、不含上游提单**。
> **方法**：E1 站上探针（B 站 0.19.1 + abliterated、C 站 0.19.1 + stock，同题同参数）× 上游文档（FLAGS.md / api.md / issue #253）。

---

## 0. 结论前置（五句）

1. **根因是协议层的歧义，不是 0.19.1 的 parser 回归**：halogen 的 qwen-xml 协议用 `<parameter=...>` / `</parameter>` 作分隔符，参数内容里出现同一标记时会被当控制符。
2. **abliterated 更容易撞上**：非 strict 下，同题 **stock 3/3 完整、abliterated 7 次里 5 次吞行/丢字符、2 次完整**；表现是**整行消失且无残余泄漏**（`content=None`）⇒ 更像模型生成时没写出，而非 parser 截断（#227 的症状是残余漏进正文）。
3. **strict 模式下两臂都失败**（内容被截到第一行）——halogen 文档逐字写明「A string argument cannot contain the line `</parameter>`」⇒ 这是**协议限制**，与权重无关。
4. **可用的绕过**：base64（完整）· `<\/parameter>` 字面量（完整，但客户端 JSON 解码后仍是 `<\/parameter>`，需再还原）· **bash heredoc（A/B 两站各 4/4 完整，实写文件 3 行正确）**。**不可用**：指望 strict、指望零宽字符。
5. **建议**：短期 = 在 `CLAUDE.md` 里约束「写含协议标记的文件用 `<\/parameter>` 或 bash heredoc」+ 双实例路由（写代码走 stock）；长期 = 上游 parser 做嵌套容错或提供 JSON wire format。

---

## 1. 复现矩阵（E1，2026-11-12）

**方法**：`/v1/chat/completions` + 单个 `write_file` 工具（非 strict），内容三行，第二行是关键标记；`temperature=0`、`enable_thinking=false`；检查返回 `tool_calls[0].function.arguments` 经 `json.loads` 后的 `content` 是否含原文。

| 内容第二行 | abliterated（B，0.19.1） | stock（C，0.19.1） |
|---|---|---|
| `</parameter>`（无「标记」提示） | **吞整行** 3/3 | 完整 3/3 |
| `</parameter>`（prompt 里注明「第二行是字面量标记」） | 输出 `</parameter`（**丢 `>`**，首轮 DEV-LOG-016 观测） | 完整 |
| `<parameter=content>` | **吞整行** 3/3 | 完整 3/3 |
| `</function>` / `</tool_call>` | 完整 | 完整 |
| `</parameter>` + **strict: true** | **只剩「第一行」** | **只剩「第一行」** |
| base64 字符串 | 完整 | 完整 |
| 全角 `＜/parameter＞` | 完整 | 完整 |

补充：同一 `</parameter>` 题在 abliterated 上**并非 100% 吞**（6 次里 1 次完整）⇒ 是**高概率但不稳定**的行为，更像「模型偶发原样输出控制标记」，而不是确定性截断。

## 2. 根因

**协议层**：qwen-xml 用

```
<tool_call><function=NAME><parameter=KEY>VALUE</parameter></function></tool_call>
```

`VALUE` 里若出现 `<parameter=` 或 `</parameter>`，解析器无法区分「内容」与「下一个参数/调用结束」。strict 模式把这条写成了硬规则（`docs/FLAGS.md`：*A string argument cannot contain the line `</parameter>`*），所以 strict 下两臂都截断。

**权重层**：stock 在非 strict 下会把内容里的协议标记处理成不触发解析的形式（返回给客户端的 `content` 仍是原文），abliterated 丢掉了这层「协议感知改写」的倾向，直接原样输出 ⇒ 触发解析歧义。这与 abliteration 削弱对齐行为的既有观察一致（`O-182`：能力基准 18/19 同档，但格式遵循更脆）。

## 3. 方案对比

| 方案 | 做法 | 可行性 | 代价 | 适用 |
|---|---|---|---|---|
| **A. `<\/parameter>` 字面量** | 让模型把内容里的 `<` 后加反斜杠 | ✅ 实测完整（模型原样复制） | 客户端需把 `<\/` 还原成 `</`（JSON 解码**不会**自动做） | 有客户端后处理时 |
| **B. base64 传内容** | 工具参数改为 `content_b64`，写端解码 | ✅ 实测完整 | 需改工具 schema（claude code 的 Write 不可改） | 自研工具 / 脚本 |
| **C. bash heredoc 写文件** | 用 Bash 工具 `cat > file <<'EOF'`，内容不经 write_file 的 content 参数 | ✅ **已验证**：A/B 两站各 4/4 的 `command` 参数完整，实写文件 3 行正确（2026-11-12） | 长文件/含单引号需小心；多一轮工具调用 | **claude code 短期最实用** |
| **D. 双实例路由** | 写代码/工具密集走 stock，闲聊/创作用 abliterated | ✅ 零改动 | 需要两套 provider（cc-switch 已有 18081 stock、18083 abliterated） | 立即可用 |
| **E. strict tools** | 给工具加 `strict: true` | ❌ **更糟**：两臂都截断（文档明示禁止该字符串） | — | 不适用 |
| **F. 零宽/全角替换** | 插入零宽字符或换全角括号 | ⚠️ 内容语义被改，写入文件后不是原文 | 文件内容被污染 | 不推荐 |
| **G. cc-switch 代理转义** | 请求侧转义协议标记、响应侧还原 | ⚠️ 理论可行，但要做边界识别（多处消息、历史回显） | 中；且改的是所有客户端路径 | 中期 |
| **H. 上游修 parser** | 嵌套感知（`<parameter=` 只在顶层生效）或提供 JSON wire format | ⏳ 需提 issue | 时间未知；strict 文档规则也要同步放宽 | 长期 |
| **I. `HALOGEN_CLIENT_MARKERS=text`** | 把客户端文本里的模板标记按字面读 | 仅影响**前端**（客户端消息渲染），不改变模型输出 | — | **不适用**（已核） |

### 3.1 heredoc 实测（2026-11-12，A/B 两站）

| 项 | 结果 |
|---|---|
| 工具 | `Bash(command)`，`tool_choice=auto`，temp 0，thinking off |
| 样本 | A/B 各 4 次（首轮 + 3 轮重复） |
| `command` 参数含完整 `</parameter>` | **8/8** |
| 实际执行 heredoc 后的文件 | 两站均 3 行，`grep -c '^</parameter>$'` = 1 |
| 对照：`printf '%s\n%s\n%s\n' ...` | 同样 8/8 完整 |
| 对照：base64 | 完整（命令里本就不含标记） |

★ **机理说明（避免过度承诺）**：heredoc 的 `command` 参数**同样走 `<parameter=command>`**，并不是协议层绕过；实测完整的原因是模型在 shell 上下文里把该行当命令文本原样复制（E3 推断）。所以它仍是「依赖模型行为」的方案，只是在 A/B 两站样本里稳定；换档、换 prompt 风格需重测。

★ **claude code 真实链路补充（2026-11-12）**：A/B 两站各跑 5 轮 Write 含 `</parameter>`（明确三行表述），**10/10 通过**（3 行、`</parameter>` 行完整、第三行正确）；加首测共 **12/12**。与裸 API 探针的 5/7 失败形成对比 ⇒ claude code 的 system prompt/工具描述显著降低触发率。**但不能据此关闭风险**：裸 API 仍概率性失败、strict 模式文档明令禁止，heredoc 兜底保留。

## 4. 建议

1. **立即（零改动）**：B 站 `CLAUDE.md`/项目约定里加一句——「写文件时若内容含 `</parameter>` 或 `<parameter=`，改用 Bash heredoc 或先写 `<\/parameter>` 再替换」。这只影响无审查档，不动引擎。
2. **路由**：代码/工具密集任务切到 stock（cc-switch 18081），abliterated（18083）留给对话与创作。
3. **中期**：若必须单实例，再评估 cc-switch 代理层转义（G）；先做「只处理 user/tool_result 消息里的协议标记」的小射程版本，避免动 assistant 历史。
4. **上游：不重复提 bug**（同族 #209/#216/#221/#227 已全闭环，见 §5）。**若将来要提，只提功能请求** = 「提供不走 XML 分隔符的 JSON wire format」，诉求是让参数内容里的标记不再有歧义；不要以「abliterated 丢字符」提单——strict 下 stock 同样失败，问题在协议不在某档权重。

## 5. 上游检索（2026-11-12）—— **无同类可提，不要重复**

`gh issue list --repo peonist-ai/halogen-flash-server --state all --search parameter` 与 `search/issues` 交叉检索：

| # | 状态 | 与本问题的关系 |
|---|---|---|
| #209 | CLOSED | 0.18.15：含 `</function>` / `<tool_call>` / 重复 `<parameter=>` 的字符串参数被截断或改写 |
| #216 | CLOSED | 0.18.17：字面 `</tool_call>` 跟在 `</function>`/`</parameter>`/`<function=NAME>` 后时截断 |
| #221 | CLOSED | 0.18.18：含字面 `<tool_call>` 示例被改写；以 markup 开头的参数 502 |
| #227 | CLOSED（0.18.23 修） | 参数含 `</parameter>` 行 + 后续 prose ⇒ 被截断、残余漏进正文；维护者确认修复规则「narrower」 |
| #228 / #243 | CLOSED | 代码块里的调用被当真 / `parameters` 为字符串导致崩溃 |
| #147 | CLOSED | strict tools 的实现 —— 正是「string 参数不能含 `</parameter>` 行」的来源 |
| #253 | **OPEN** | 「XML spit-out in openweb-ui」：工具输出 XML 漏进正文/界面，**不同问题** |
| #169 | CLOSED | 「原生支持无审查模型」的功能请求，不涉及工具参数 |

**判定：不提 bug。** 理由：① 同族截断问题已全部闭环，0.19.1 上 stock 正确；② 我方现象**无残余泄漏**（`content=None`）⇒ 属模型生成缺失，引擎无法强制模型写全；③ strict 下的限制是文档明示设计（#147），不是回归。
**若将来要提，只应提功能请求**：提供不走 XML 分隔符的 JSON wire format（让参数内容里的标记不再有歧义）；提之前仍需再检索一次是否已有同类。

## 6. 未测（如实）

- 其他 abliterated 档（huihui v1 / 其他社区版）是否同样触发。
- 长文件（数千行）中的触发率；`</parameter>` 之外，`<|im_start|>` / `<|im_end|>` 在参数内容里的表现（`HALOGEN_CLIENT_MARKERS` 只作用前端）。
- cc-switch 代理层转义的实现成本（未做原型）。
- 上游是否已有相关 issue（#253 是「XML 泄漏到正文」，不是本问题；未搜到专门条目）。
