# 证明状态图（P3）—— AND-OR 超图领域语义与最小闭环设计

> id: d6-agent-proof-state-graph
> type: design
> version: 1.0
> status: draft
> date: 2026-10-08
> depends: [OPEN-ISSUES.md（O-141）, ../../adr/ADR-0013-跨仓库使用本框架的准入与派发分界.md, ../../docs/research/2026-10-01_图结构编排升级潜力与机群算力利用调研.md（§2.3.1 / §4）]
> upstream: [OPEN-ISSUES.md]

---

## 1. 背景与目标

`O-141` 把「编排该不该升级为【图结构】」拆成 **P1 → P2 → P3 → P4** 阶梯（`OPEN-ISSUES.md` O-141 · 调研 §4）：

| 级 | 内容 | 现状 |
|---|---|---|
| P1 | 补 `split` 的**汇聚语义**（先定义归并/冲突/责任） | **已落**（`D7-PROTOCOL-CONCLUSION-CONTRACT.md` §6，只定义、零实现） |
| P2 | `G1` 决策表 + `multi-round.yaml` 的轮数上限变**可机判** | **已落**（`doc_caps` 口径） |
| **P3（本件）** | **证明状态图最小闭环** = AND-OR 超图 + 依赖聚合 + verifier 闭环 + 最简搜索策略 | **本文档 = 设计段**；★ **2026-12-11 回写：实施段已在 `F:\Auto_Prover` 落地（T12 `proof_graph.py` + 31 tests passed）** |
| P4 | 把**执行外壳**换成图引擎（须另立 ADR） | 未开始（前置未满足） |

**本文档只做 P3 的「设计段」，零实现** —— 与 P1 的同款姿势（`D7-PROTOCOL-CONCLUSION-CONTRACT.md` §6 逐字写着「只定义、零实现」）。

**要解决的问题**：本仓现役的编排缺「图」的三样（`O-141` 逐字列出）—— ① 汇聚/join；② 片间依赖边；③ 迭代/搜索。
其中与**证明**直接相关的是「**迭代/搜索**」：证明搜索的运行形态**本身就是一张图**（HTPS，arXiv:2205.11491：

> "The automated prover builds a **hypergraph** with the theorem to be proved as the **root node**,
> **tactics as edges** and **subgoals as nodes**."
> "…the formal system returns **two subgoals** … that can be **solved independently**."

）⇒ **goal/subgoal 是节点 · tactic 是边 · 独立子目标 = 天然并行分支**（调研 §2.3.1 L169-175）。

**目标产出**：一份能直接交给 P3「实施段」评审的**领域语义 + 接缝契约**。
实施落在 `F:\Auto_Prover` 自研侧（`ADR-0013` L217：「**它自研侧**把 **AND-OR 超图 + verifier 闭环**跑通，**不引框架**」）。

---

## 2. 前置与射程

### 2.1 前置（如实：**未满足**）

- **P3 的输入前置 = 形式化证明输入样本**（调研 §4 L312）；`inventory/untested-index.yaml` 的 `U5-TRUST-BASIS #1`
  逐字记「四条判据从未被真实对象驱动（**无真实输入**；与 Textbook / Auto_Prover **从未对接**）」，`state: todo` · `blocker: external`。
- ★ 但**这不构成「先不谈拓扑」的理由** —— 调研 §2.3.1 L207-210 已就地更正：
  「这条**不再是**『所以不该谈拓扑』的理由 —— 它是 **P3 的输入需求**，而 **P3 的形态现在已明确（AND-OR 超图），不是『先跑通再说』**」。
- ★ **`U5#1` 该登记是否过时 = 已核（2026-10-10 · 双向实测）** —— 结论 = 「**从未对接**」**口径收窄**为
  「**对接面 = 仅引擎调用 · 未走 D6 受理/派发/证据链**」：对方一手实测（`F:\Auto_Prover` `CHANGELOG` v2.46-d060 / 提交 `f5b21ab`）
  ＋ 本仓独立复算（`agent-chain.json` **315 条 · proj ⊂ {Cpp_Hub, dogfood, paper} 无该仓** · `agent-runs.log` **0 命中** · 其两处 `agent-out/` **不存在**）。
  ⇒ ★ **不解除前置**（真实形式化证明输入经 D6 面进入本仓仍 **0**；§9.2 不变）· ⚠ **不得读成「它侧无真实负载」**（其 D060 自证 D024–D059 有大量真机实测）。

### 2.2 射程（本文档**不**做什么）

- **零实现**：本文档不写一行代码、不改 `F:\Auto_Prover` 任何文件、不新建门禁、不改任何真值表。
- **不引框架**：不涉 LangGraph / CrewAI / MAF / ADK（那是 P4，且须先过 ADR）。
- **不定义拓扑的内部真值**：本文档定义的是**领域语义**（供它侧实施）与**接缝契约**；
  ★ **本仓内核不解析图拓扑**（`ADR-0013` 护栏①，「卡 = 唯一接口」，L210）。

### 2.3 ★ 射程缺口（如实登记：本文档**逃逸**两道判据）

本文件名 `P3`/`PROOF-STATE-GRAPH` **不含** `U\d-` 前缀 ⇒ **不进** `spec-untested` 的射程，也**不进**
`tests/test_untested_index_sync.py` 的对账：

- 射程写死为 `SPEC_UNTESTED_GLOBS = ("U[0-9]-*.md", "D7-PROTOCOL-*.md")`（`ops/rpc_check.py` L3518 · 测试 L29）。
- 本仓**已自认**这条逃逸：「新规范若取名不带 `U\d-` 前缀，**本判据看不到它**」（`ops/rpc_check.py` L3512 / L8988）。

⇒ 因此本文档的 `## 未实测登记`（§9）是**自愿声明、无门禁背书**。
★ **不为此扩 glob** —— 扩门禁射程属**判据变更**，须**先验红 + 独立裁定**（同 `O-143` 两步走），本步**不做**，仅登记为待议项。

---

## 3. AND-OR 超图 领域语义

### 3.1 节点（goal）

- **节点身份 = 规范化后的 goal**。规范化函数 `norm(·)` 把 Lean 目标串归一（去无关空白 / 归一绑定名），
  取 `norm(goal)` 或其哈希作为**节点 id**；同一 `norm` 结果 ⇒ **同一节点**（可去重、可复用）。
- **根节点** = 待证定理的初始 goal。
- ⚠ 规范化**必须确定**：`norm` 不同 ⇒ 同一目标被当作两节点（图膨胀）；`norm` 过粗 ⇒ 不同目标被合并（**假证**）。
  ⇒ `norm` 的实现属**它侧**（`F:\Auto_Prover`），本文档只要求「确定 + 可复算」并**禁止**用 LLM 做规范化。

### 3.2 超边（tactic）

- **一条超边 = 一条 tactic 作用于某 goal**，产出 **k ≥ 0 个子目标**：
  - `k = 0` ⇒ **闭叶**：该 tactic 直接把该 goal 证成（如 `rfl` / `by decide` / 精确引理闭合）。
  - `k ≥ 1` ⇒ 该 tactic 把该 goal **归约**为 k 个待证子目标。
- 一条超边携带：`tactic 文本` + `产出子目标列表（有序）` + `verifier 判决（见 §5）`。

### 3.3 AND 与 OR（本件的**核心**，必须分清）

- **AND = 同一条超边产出的 k 个子目标之间**：**全部**子目标被证 ⇒ **该超边证成其父 goal**。
- **OR = 同一 goal 上的多条超边之间**：**任一**超边证成 ⇒ **该 goal 被证**（多条超边互为**替代路径**）。

### 3.4 唯一判据（写死，可机判）

```
proved(g)  ⟺  ∃ e ∈ out(g) :  ∀ c ∈ sub(e) : proved(c)
```

其中 `out(g)` = 以 g 为父的超边集合，`sub(e)` = 超边 e 产出的子目标集合。
**「被证」只有这一个定义**；任何"看起来像证完了"的启发式（近闭叶、模型自报、部分子目标已证）**一律不得**替代它。

### 3.5 一个最小例子（形态示意，非实现）

```
root: ⊢ a + b = b + a                      (goal: G0)
  OR  e1: rw [Nat.add_comm]                  → k=0  ⇒ 闭叶 ⇒ proved(G0)
  OR  e2: induction a with
          | zero  => ⊢ 0 + b = b + 0          (AND: sub1 of e2 = G1)
          | succ a ih => ⊢ succ a + b = b + succ a   (AND: sub2 of e2 = G2)
                                              ⇒ proved(G0) 仅当 proved(G1) ∧ proved(G2)
```

⇒ `e1` 与 `e2` 是 **OR**（任一即成）；`e2` 的两个子目标是 **AND**（缺一不可）。
★ **把 e2 的两个子目标误当成 OR = 允许「只证一半就宣称证明」** —— 这是本件最要防的**语义级**错误（§8②）。

---

## 4. 依赖聚合与传播

### 4.1 节点状态（**封闭集**）

| 状态 | 含义 |
|---|---|
| `open` | 尚无已判决的超边，或尚有子目标未判决 |
| `proved` | 按 §3.4 判据**已证**（存在一条超边，其全部子目标 `proved`） |
| `failed` | **所有**超边都被 verifier 判为失败（该 goal 在此搜索空间内证不出来） |
| `blocked` | 被**预算 / 超时 / 不可判**挡住（`unknown` 侧，见 §5） |

★ **封闭集**：不得出现「部分证成」「大概证了」等**第五态**；`partial` 一律映射为 `open`（或 `blocked`），
因为它是**过程量**、不是结局。

### 4.2 传播规则（**纯函数 `图 → 状态`**）

- **自底向上**：子目标状态先动，父状态由 §3.4 重算。
- **单调**：状态只允许 `open → {proved, failed, blocked}`，**不得回退**（除非图被显式重建，见 §8④）。
- **确定 + 可复算**：**同一张图重放 ⇒ 同一组状态**（无时间/随机/执行器内部状态依赖）。
- **与搜索分离**：聚合**不**决定"下一个展开谁"（那是 §6）；搜索**不**改聚合规则。

### 4.3 `sorry` 与部分证明（**红线**）

- 任何子目标以 `sorry`（或等价占位）闭合 ⇒ **该子目标不得为 `proved`**（顶多 `blocked`）。
- ⇒ 由 §3.4，**父不得为 `proved`**。★ **「`sorry` 当已证」是本件最要防的失效形态之一**（§8⑤）——它会让整张图「全绿」而其实没证成。

---

## 5. verifier 闭环

### 5.1 oracle = Lean（唯一）

- **唯一 oracle = Lean**：`compile_check`（`lake build` 级）与 **REPL 逐步执行**（`F:\Auto_Prover\proof_pipeline` 既有 `LeanSimRuntime` / `Lean4ReplRuntime`）。
- **状态迁移只在 oracle 判决之后发生**：一次超边展开，先由 oracle 给出「该 tactic 在此 goal 上成功 / 失败 / 不可判」，
  **再**据此更新节点状态。**不得**先改状态再补验证。

### 5.2 no-silent-success（**写死**）

- 超时 / 异常 / 空输出 / **响应不可解析** ⇒ 判 **`unknown`**（**判不了 ≠ 通过**）。
- `unknown` 在聚合层映射为 **`blocked`**（§4.1），**不得**映射为 `proved`。
- ★ **执行器（LLM/agent）自报一律不可信**：任何"我证明了"的自述**不**构成 `proved` 的理由；
  `proved` 的**唯一**来源是 oracle 判决。这是本仓头号失效形态（「同一事实两处表达 / 自报代替实测」）在证明域的对应物。

### 5.3 判决的记录

- 每条超边的判决须**留档**（tactic + 子目标 + oracle 原始输出 + 类别），以便：
  (a) 图可复算；(b) 失败可归因（对齐既有 `ErrorClassifier` 的 5 类）。

---

## 6. 最简搜索策略（**best-first**）

### 6.1 选型

- **选 best-first（优先队列）**。理由：**没有学习价值函数**（HTPS 的贡献是「搜索算法 **+ 学到的 value function**」，
  我们没有后者）⇒ 只能用**非学习型启发式**；而**纯贪心**在 AND-OR + 部分证明场景下**易烧穿死分支**（一条注定失败的路径会吃光预算）。
- **回退**：首条端到端跑通可先用**贪心**（最简单、可解释）；一旦出现"死分支吃预算"即切 best-first。二者共用同一聚合层（§4）。

### 6.2 启发式（**必须非学习型**，且**不得**用 LLM 打分）

组合以下可复算项（权重是**待校准参数**，非本件裁定值）：

- **深度惩罚**：越深的节点越贵。
- **子目标数惩戒**：一条超边一次性产出过多子目标 ⇒ 降权（AND 面变宽，风险大）。
- 复用既有 **`ErrorClassifier`** 的**错误类别**权重（如 `missing_lemma` 比 `timeout` 更值得重试）。
- **是否近闭叶**（有 `k=0` 候选边 ⇒ 优先）。

### 6.3 预算（**显式上界**，红线）

- 沿用它侧既有上界：**beam 宽 = 4 · 深度 = 10**，外加**最大扩展次数**上限。
- ★ **预算必须显式**（不得"跑到不行为止"）：长搜索 + 崩溃重放 = **重算 LLM 调用**，是真代价（§8④）；
  预算耗尽 ⇒ 相关节点置 `blocked`，**不静默**。

---

## 7. 与 `ProofNode` / `ProofTree` 的接缝契约（**只许附加式**）

### 7.1 现状（它侧，读码事实）

- `F:\Auto_Prover\proof_pipeline\datatypes.py` L590-655 已有 `NodeStatus / ProofNode / ProofTree / BeamCandidate / BeamSearchState`；
  **节点只有 `children: list`** ⇒ **无显式 AND/OR 超边**。
- `F:\Auto_Prover\proof_pipeline\stages\stage3_proving.py` 的 `AgenticProver.prove()`（L664-694）只建**一个根 `ProofNode` + 一棵 `ProofTree`**，
  `_beam_search_prove()`（L696-751）从**线性 `goal_queue`** 里弹出目标、把子目标**追加进 `children`**（⇒ 现状 = **树**，不是超图）。

### 7.2 契约（**附加式**，不得改既有字段语义）

1. **增设显式超边结构**：一条 edge 携带 `tactic` + 其（有序）子节点引用 + 判决；`children: list` **保留不动**（向后兼容）。
2. **增设 OR 组**：同一 goal 上的多条 edge 显式成组（现状靠"隐式多次展开"，会**丢掉 OR 结构**）。
3. **既有字段零语义变更**：`NodeStatus` 需**恰好对齐** §4.1 的封闭集（若现名不同，**映射**而非改名 —— 改名等于第二定义点）。
4. ★ **本仓内核不解析拓扑**（`ADR-0013` 护栏①）：本仓**只**在#卡（TaskContract）里**附加式**带上必要的**指针/摘要**，**不**复刻拓扑。
5. **判据归属**：★ **证明图语义的判据属于 `F:\Auto_Prover` 的 `tests/`**，**不**属于本仓门禁
   （本仓将来最多有一条**接缝**判据，见 §8 末尾）。

---

## 8. 漂移陷阱与「不做什么」

逐条点名（前六条是**语义/工程**陷阱，第七条是**治理**陷阱）：

1. **第二真值源** —— 拓扑在本文档写一份、在 `F:\Auto_Prover` 代码里再写一份 ⇒ 分叉（本仓头号失效形态）。
   ⇒ 本文档**只定义语义**，**不复刻**拓扑；两侧一致靠**接缝契约**（§7）而非"各写一遍"。
2. **AND/OR 混淆** —— 把「同 goal 多条 tactic」误当 AND（或反之：把一条 edge 的多个子目标误当 OR）。
   ⇒ **允许「只证一半就宣称证明」**（§3.5）⇒ 必须由 §3.4 的唯一判据机械判定。
3. **verifier 信任执行器自报** —— 拿 LLM 的"已证明"当 `proved` 依据（§5.2 红线）。
4. **搜索预算无界** —— 长搜索 + 崩溃重放（`SIGKILL` 重跑已记录工作，独立实测 **at-least-once**）⇒ **重算 LLM 调用**（§6.3）。
   ⇒ 预算显式 + 重放**不得**重写已判决的 edge 判决（否则 `digest 不符`，本仓已有实测先例 `O-140`）。
5. **`sorry` 当已证** —— §4.3 红线。
6. **对空气设计外壳** —— 真实输入 **0 条**（§2.1）⇒ 本文档刻意**只定义领域语义**、**不**设计执行外壳（外壳是 P4，且"越晚绑越好"）。
7. **治理陷阱** —— 本文档若被读成「本仓内核判据」即**违反 `ADR-0013` 护栏①**（内核不解析拓扑）。

### 不做什么（不做也是一种结论）
- ❌ 不引图框架；❌ 不建 `inventory/proof-graph.yaml`；❌ 不改门禁；❌ 不改 `F:\Auto_Prover`。
- ★ **将来**（本步不做，仅点名）：若要在本仓**接缝层**加一条判据，形态照 `multi-round.yaml` + `check_multi_round`
  —— **逐处显式登记 + 唯一锚 + `expect`**，锚到本文件的语义条（如「`proved(父) ⇒ 全子 proved`」）。

---

## 9. 未实测登记

> ★ **2026-12-11 回写**：实施段已在 `F:\Auto_Prover` 落地 —— `proof_pipeline/proof_graph.py`（`norm_goal` / `HyperEdge` / `ProofGraph` / `aggregate` / `coerce_verdict` / `best_first_search`）+ `tests/test_t12_proof_graph_semantics.py` / `test_t12_proof_graph_aggregation.py` **31 passed**；配套 `case_sanitizer.py`（输入净化）、`heuristic_calibration.py`（D070 启发式校准）、`t12_input.py`（D071 输入池）。本文档的设计语义未改；**图语义判据仍归 `F:\Auto_Prover\tests/`，不进本仓门禁**（§10.5 约定）。

> ⚠ 本节是**自愿声明**：本文件逃逸 `spec-untested` / index-sync（见 §2.3），**无门禁背书**。

1. **本仓零实现** —— 本文档只出设计；**未写一行代码、未改任何配置、未动 `F:\Auto_Prover`**。
2. **真实形式化证明输入仍 0 条** —— P3 的输入前置**未满足**（`O-141` · `untested-index.yaml` `U5-TRUST-BASIS #1`）；
   ⇒ 本文档**未端到端跑通**任何一条真实证明。
3. ★ **`U5#1`「与 `Auto_Prover` 从未对接」是否过时 = 已核（2026-10-10 · 双向实测）** —— 结论 = 「从未对接」收窄为
   「**对接面 = 仅引擎调用 · 未走 D6 链**」（对方 D060/`f5b21ab` + 本仓复算：chain **315 条无该仓 proj** · `runs.log` **0** · 其 `agent-out/` 不存在）；
   ★ **前置不解除**（见 §2.1）· ⚠ 不得读成「它侧无真实负载」。
4. ★ **`norm(goal)` 规范化函数未定** —— §3.1 只写要求（确定 + 可复算 + 禁 LLM），**未**给出实现或判据。
5. ★ **启发式权值未校准** —— §6.2 的权重是**待校准参数**，本件**不给数**（否则即「用凭空数值满足可机判」，`O-126`）。
6. ★ **接缝契约未在它侧验证** —— §7 的"附加式"是**读码推断**，**未**在 `F:\Auto_Prover` 上试改一行。

---

## 10. 交叉引用

- **台账**：[OPEN-ISSUES.md](./OPEN-ISSUES.md) 的 **O-141**（P3 收窄与前置）。
- **跨仓治理**：[ADR-0013](../../adr/ADR-0013-跨仓库使用本框架的准入与派发分界.md) L191-225（护栏① / P1→P4 顺序 / `U5#1` 过时未核）。
- **调研**：[2026-10-01_图结构编排升级潜力与机群算力利用调研.md](../../docs/research/2026-10-01_图结构编排升级潜力与机群算力利用调研.md) 的 §2.3.1（HTPS 更正）· §4（P1-P5 表）。
- **前置登记**：[untested-index.yaml](../../inventory/untested-index.yaml) 的 `U5-TRUST-BASIS` `#1`。
- **接缝对象（它侧，只读引用）**：`F:\Auto_Prover\proof_pipeline\datatypes.py`（`ProofNode`/`ProofTree`）·
  `F:\Auto_Prover\proof_pipeline\stages\stage3_proving.py`（`AgenticProver`）。
- **P1 先例**：[D7-PROTOCOL-CONCLUSION-CONTRACT.md](./D7-PROTOCOL-CONCLUSION-CONTRACT.md) §6（只定义、零实现）。