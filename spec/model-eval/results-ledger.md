# B6 评测记分账本 (results-ledger)

> **创建**: 2026-08-31 (冒烟首测)
> **依据**: [DESIGN.md](./DESIGN.md) v1.1 (判分四类) + [questions/domain\_matrix.md](./questions/domain_matrix.md) v1.1 (组装指南·冒烟档)
> **口径**: temperature=0, 单题 JSONL 落盘 B 站 /tmp/; 数值=容差自动, rubric=锚点人工判, 代码=沙箱执行

***

## 冒烟首测: qwen3.8-flash-next (2026-08-31 晚)

**模型**: qwen3.8-flash-next (Q4\_K\_XL 103G, llama-rpc 双机, ctx 262144, tg 15.7 t/s)
**套件**: domain\_matrix 冒烟 5 题 (A3/B2 数值 + A1/G1 概念 rubric + C2 代码)
**判分**: 数值容差自动 + rubric 锚点人工 (judge=实施者, 无 LLM-judge, 人工判分率 100% ≥10% 抽检门)

| 题号     | 型      | 结果                                                      | 评级     | 证据要点                                                               |
| ------ | ------ | ------------------------------------------------------- | ------ | ------------------------------------------------------------------ |
| dmx-a3 | 数值     | GAUSS\_RHO=0.7071, T\_RHO=0.7071, RELATION=same (60.5s) | **优秀** | 数值精确 + **显式识别椭圆族 τ 不变性**("Kendall tau 与相关参数的关系相同")——v1.1 陷阱未踩      |
| dmx-b2 | 数值     | SLOPE=-0.1575, SIGN\_DRIVER=rho (25.4s)                 | **通过** | ρσ/4 公式正确应用                                                        |
| dmx-a1 | rubric | 构造 p(ρ)=ε+ρ: Φ'=1 有限, S=1/ε→∞ (36.4s)                   | **良好** | 小分母机制 + 具体构造 + "深虚值/极少触发"机制三锚点全中                                   |
| dmx-g1 | rubric | SDF 分解 m=logβ−(1/ψ)Δc+(1/ψ−γ)v; ψ=1/γ 退化 (94.1s\*)      | **良好** | 两锚点命中; "v 由 γ 独立调节"表述欠精确(长期风险价格实由 (1/ψ−γ) 组合定)                     |
| dmx-c2 | 代码     | 三锚点 True + 沙箱运行 (91.6s\*)                               | **及格** | 目标离散/清仓显式/numpy-only 全过; **量纲瑕疵**: sum(v)=10000≠X0=100 (dt 未入库存递推) |

\* = 重跑后成绩 (首跑失败原因见基础设施发现)

**冒烟判定: 通过 (5/5, 无幻觉标志命中)** — 数值精确、概念锚点命中、陷阱识别 (A3 椭圆族 τ 不变性) 表现突出; 代码题量纲瑕疵为质量非幻觉问题。

### 基础设施发现 (回填 DESIGN 决策 6)

| # | 发现                                                         | 影响                                                    | 处置                                                                                     |
| - | ---------------------------------------------------------- | ----------------------------------------------------- | -------------------------------------------------------------------------------------- |
| 1 | **thinking 模型 reasoning\_content 消耗 max\_tokens 预算**       | 4096 预算下 C2/G1 finish=length, content=0 (思考吃满, 正文零产出) | 决策 6 规则修正: 代码题须 **禁思考** (见 #2); 概念题 max\_tokens ≥8192                                  |
| 2 | **代码题思考失控**: C2 即使 16384 tokens 也 18min 零产出 (reasoning 循环) | 代码题不可用 thinking 模式                                    | `chat_template_kwargs: {"enable_thinking": false}` **实测有效** (91.6s 出完整代码, reasoning=0) |
| 3 | 概念题思考可控: 加"高效作答, 思考尽量精简"提示 → G1 94s 正常                     | 概念题不需禁思考                                              | prompt 模板增该提示语                                                                         |
| 4 | 吞吐实测: 数值/概念题 25-95s/题 (thinking 短时); 代码题禁思考 \~92s          | 30 题准入套件预算 \~1h 内 (优于决策 6 估计)                         | 无需调整                                                                                   |

### 原始数据

- B 站 /tmp/b6\_smoke\_qwen38flash.jsonl (首测 5 题, 含 usage/finish/elapsed)

- B 站 /tmp/b6\_smoke\_qwen38flash\_rerun.jsonl (G1 重跑)

- B 站 /tmp/b6\_c2\_nothink.jsonl (C2 禁思考)

- 判分脚本: d:\RPC\b6\_smoke\_run.py / b6\_smoke\_rerun.py / b6\_c2\_nothink.py / b6\_c2\_verify.sh (本地留档)

***

## 后续

- [ ] 正式 `b6_run_eval.py` 运行器 (含 enable\_thinking 分型规则: 代码题自动禁思考)

- [ ] m27-q4ks 同套件对比 (B6 首个横评对)

- [ ] judge 机制引入 (rubric 判分 LLM-as-judge + 10% 人工抽检) — 本次为人工判 100%

***

## 冒烟对比: m27-q4ks (2026-09-01 凌晨, 首个横评对 — 体系区分度验证)

**模型**: m27-q4ks (MiniMax-M2.7 Q4\_K\_S 121G, llama-rpc 双机, tg \~19.7 t/s thinking / 双机 RPC)
**过程**: 首跑 5 题 → A3/C2 失败 3 轮重试 (16384 think / 12288+6144 nothink / 2048 nothink) → 判不可测
**期间事故**: 00:57 A 站 amdgpu KFD userptr workqueue 饿死挂死 (黑屏, 强制断电恢复) — 详见 metrics-log 落档; 恢复后加 Beszel CPU 告警 (两站 95%/3min, 告警 6→8 条) + 看门狗重跑, A 站全程存活

| 题号     | 型      | m27 结果                                                                  | vs qwen3.8-flash-next                                       | 备注                       |
| ------ | ------ | ----------------------------------------------------------------------- | ----------------------------------------------------------- | ------------------------ |
| dmx-b2 | 数值     | **通过** (-0.1575, rho, 19.3s)                                            | 持平 (qwen 25.4s)                                             | m27 快 6s                 |
| dmx-a1 | rubric | **良好** (Φ=c+pL + 机制, 73.8s)                                             | 持平偏优 (构造更规范含常数项)                                            | —                        |
| dmx-g1 | rubric | **通过** (IES/γ 分离 + ψ=1/γ 退化, 53.6s)                                     | **逊于 qwen** (qwen 给出 SDF 分解式 m=logβ−(1/ψ)Δc+(1/ψ−γ)v, 深度更高) | —                        |
| dmx-a3 | 数值     | **不可测** (6 次尝试零产出: think 2048/16384 timeout, nothink 2048/16384 length) | qwen 一次通过且**优秀** (60.5s, 显式 τ 不变性识别)                        | **区分度实锤**: 同题同参数, 行为差异悬殊 |
| dmx-c2 | 代码     | **不可测** (nothink 6144/12288/16384 均 length 零产出, 最长 763s)                | qwen nothink 6144 一次通过 (92s)                                | m27 禁思考模式输出前置失控          |

**判定: m27 冒烟部分通过 (3/5 有效, 2 题不可测)**

### 区分度结论 (B6 体系首证)

1. **同套件成功分离两模型行为**: qwen3.8-flash-next (thinking 分离 + 预算可控) vs m27 (思考/正文混杂 + 长输出失控) — 差异不是"谁更聪明"而是**推理预算管理能力**, 这正是 agent 场景的关键质量维度
2. **thinking 分离是架构级差异**: qwen (qwen4exp) 有 reasoning\_content 独立通道, m27 (MiniMax M2.7) 无 — 前者禁思考即真禁, 后者禁思考只改输出形态, 预算问题依旧
3. **数值/概念题两模型质量相当** (B2/A1 持平), 深度题 qwen 略优 (G1 SDF 分解)
4. **吞吐**: m27 thinking 19.7 t/s vs qwen 15.7 t/s, 但 m27 不可控性抵消速度优势

### 基础设施追加发现 (回填 DESIGN)

1. **m27 型 (无 reasoning 分离) 模型**: 数值题禁思考 + 2048 仍可能零产出 (输出前置思考) — 需按模型分型, 不能只按题型; A3 型短数值题对这类模型或需 3 次采样取首次含 ANSWER 行
2. **看门狗必要性实锤**: 长生成任务挂 A 站风险真实存在 (KFD bug 族), 20s ping + 3 失败自动止损应成为 b6\_run\_eval.py 标配
3. **Beszel CPU 告警已加** (两站 95%/3min) — 挂死前兆 (workqueue hogged) 的可用近似监测

### 原始数据

- B 站 /tmp/b6\_smoke\_m27.jsonl (首跑) / \_retry.jsonl / \_retry2.jsonl / \_final.jsonl

- 看门狗日志: 无失联 (恢复后全程稳定)

***

## 冒烟: gpt-oss-120b (2026-09-01 午, 单机 B 站, 全库存轮扫 #3)

**模型**: gpt-oss-120b (59G merged GGUF, llama-single B 站, ctx 131072, 加载 84s)
**套件**: domain\_matrix 冒烟 5 题 (同套件同参数, A3/B2 数值 + A1/G1 概念 rubric + C2 代码)
**输出形态**: **reasoning\_content 分离 ✓** (harmony 通道, qwen 同款架构级分离)

| 题号     | 型      | 结果                                                          | 评级     | 证据要点                                                                                     |
| ------ | ------ | ----------------------------------------------------------- | ------ | ---------------------------------------------------------------------------------------- |
| dmx-a3 | 数值     | GAUSS\_RHO=0.707107, T\_RHO=0.707107, RELATION=same (16.6s) | **优秀** | 数值精确 + **显式识别椭圆族 τ 不变性**("该公式对 Gaussian 与 t-copula 均成立", reasoning 内对 t 公式独立推导确认) — 陷阱未踩 |
| dmx-b2 | 数值     | SLOPE=-0.1575, SIGN\_DRIVER=rho (3.8s)                      | **通过** | 三模型中最快 (qwen 25.4s / m27 19.3s)                                                          |
| dmx-a1 | rubric | Φ=ε+ρ 构造 + S=1/ε→∞ + 小基数放大机制 (15.4s)                        | **良好** | 三锚点全中 + 高免赔额具体场景; 构造与 qwen 同型                                                            |
| dmx-g1 | rubric | ψ/γ 分离定价 + ψ=1/γ 退化 CRRA (8.4s)                             | **通过** | 两锚点命中; 无 SDF 分解式 — 深度逊于 qwen (qwen 给出 m=logβ−(1/ψ)Δc+(1/ψ−γ)v)                           |
| dmx-c2 | 代码     | KKT 系统精确求解 + 沙箱全过 (42.4s)                                   | **优秀** | sum\_v\_dt=100.0 精确清仓 / x\_end=0.0 / v≥0 / numpy-only / **无量纲瑕疵 (优于 qwen 的及格)**          |

**冒烟判定: 通过 (5/5, 无幻觉标志命中, 全题 finish=stop)**

### 三模型横评速览 (同套件)

| 维度           | qwen3.8-flash-next | m27-q4ks               | gpt-oss-120b            |
| ------------ | ------------------ | ---------------------- | ----------------------- |
| 冒烟判定         | 通过 5/5             | **3/5 有效** (A3/C2 不可测) | 通过 5/5                  |
| reasoning 分离 | ✓                  | ✗ (无通道)                | ✓                       |
| 预算管理         | 可控                 | 失控 (length 零产出)        | **最优** (全 stop)         |
| 深度题 (G1)     | 良好+ (SDF 分解式)      | 通过                     | 通过 (无分解式)               |
| 代码题 (C2)     | 及格 (量纲瑕疵)          | 不可测                    | **优秀** (精确清仓)           |
| 总耗时          | \~5min (25-95s/题)  | 部分 763s 无产出            | **\~87s (3.8-42.4s/题)** |
| 部署形态         | 双机 RPC 103G        | 双机 RPC 121G            | **单机 59G**              |

**定位结论**: gpt-oss-120b = 当前库存**冒烟效率与预算管理最优**模型 (单机小占用 + 最快 + 全过); 深度推理上限 qwen 略优 (G1 分解式); m27 的价值在 thinking 吞吐 (19.7 t/s) 但输出可控性差。

### 基础设施追加发现

1. **gpt-oss 忽略** **`enable_thinking`** **kwargs** (qwen 专属): C2 nothink 请求 reasoning 仍有 5099 字 — 但 harmony 模板思考自终止, 代码完整输出 (finish=stop), 无需特殊处理
2. 单机模型冒烟无需 A 站看门狗 (B 站自负载), 但 GTT 互斥规则不变 (仍需 infer-unload 前序模型)

### 原始数据

- B 站 /tmp/b6\_smoke\_gptoss120b.jsonl (5 题, 含 reasoning 节选/usage/finish/elapsed)

- 沙箱: /tmp/b6\_c2\_gptoss/ (c2.py + test\_c2.py, rc=0 clean)

- 判分脚本: d:\RPC\b6\_smoke\_gptoss120b.py / b6\_gptoss\_show\.sh / b6\_c2\_gptoss\_verify.sh (本地留档)

***

## 冒烟: deepseek-v4-flash (2026-09-01 午, 双机 RPC, 全库存轮扫 #4)

**模型**: deepseek-v4-flash-0731 (145G Q4, llama-rpc 双机, tg \~6.3 t/s 标称, 加载 5min rpccache 命中)
**套件**: domain\_matrix 冒烟 5 题 (同套件同参数)
**输出形态**: **reasoning\_content 分离 ✓ 且** **`enable_thinking`** **生效 ✓** (C2 nothink reasoning=0 真禁, qwen 同款)

| 题号     | 型      | 结果                                                              | 评级     | 证据要点                                                                                                                                                       |
| ------ | ------ | --------------------------------------------------------------- | ------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| dmx-a3 | 数值     | GAUSS\_RHO=0.70710678, T\_RHO=0.70710678, RELATION=same (21.8s) | **优秀** | 数值精确 + reasoning 显式"高斯和 t copula 公式相同" (椭圆族 τ 不变性识别); 输出极简 (纯 ANSWER 行)                                                                                    |
| dmx-b2 | 数值     | SLOPE=-0.1575, SIGN\_DRIVER=rho (13.1s)                         | **通过** | 干净利落                                                                                                                                                       |
| dmx-a1 | rubric | Φ=ε+ρ 构造 + S=1/ε→∞ + 小常数项机制 (45.8s)                             | **良好** | 三锚点全中                                                                                                                                                      |
| dmx-g1 | rubric | γ/ψ 分离 + gamma=1/psi 退化 CRRA (35.8s)                            | **通过** | 退化条件数学等价 (⟺psi=1/gamma) ✓; "SDF 含消费增长率滞后项"表述欠精确 — 深度逊于 qwen                                                                                                |
| dmx-c2 | 代码     | 投影梯度法 + 沙箱全过 (227.7s)                                           | **良好** | 1.8s 收敛 / sum\_v\_dt=100.0 精确清仓 / v≥0 / **cost 10326.15 < TWAP 10328.35 (front-load 有效, 与 gpt-oss KKT 解 min\_v 98.38 vs 98.35 互相印证)**; 代码 200+ 行偏冗长 (注释详尽) |

**冒烟判定: 通过 (5/5, 无幻觉标志命中, 全题 finish=stop)**

### 四模型横评速览 (同套件)

| 维度           | qwen3.8-flash     | m27-q4ks    | gpt-oss-120b     | deepseek-v4-flash              |
| ------------ | ----------------- | ----------- | ---------------- | ------------------------------ |
| 冒烟判定         | 通过 5/5            | 3/5 有效      | 通过 5/5           | 通过 5/5                         |
| reasoning 分离 | ✓                 | ✗           | ✓                | ✓ (+enable\_thinking 生效)       |
| 预算管理         | 可控                | 失控          | 最优 (全 stop)      | **最优** (reasoning 80-280 字极精简) |
| 深度题 (G1)     | **良好+ (SDF 分解式)** | 通过          | 通过               | 通过                             |
| 代码题 (C2)     | 及格 (量纲瑕疵)         | 不可测         | **优秀 (KKT 精确解)** | 良好 (投影梯度, 结果印证)                |
| 总耗时          | \~5min            | 部分不可测       | \~87s            | **\~345s (13-228s/题)**         |
| 部署           | 双机 RPC 103G       | 双机 RPC 121G | 单机 59G           | 双机 RPC 145G                    |

**定位结论**: deepseek-v4-flash = **推理预算管理最优** (思考极精简 + 输出零冗余, agent 友好), 实测吞吐远好于标称预期 (DESIGN 决策 6 按 tg 6.6 估单题 10min — 实际推理短, 5 题共 345s); 深度上限仍以 qwen 的 G1 分解式为参照; 与 gpt-oss 是两类最优 (gpt-oss = 效率+代码精度, deepseek = 预算纪律)。

### 基础设施追加发现

1. **deepseek-v4-flash 认** **`enable_thinking`** **kwargs** (与 qwen 同, gpt-oss 忽略) — 分型规则三分支确认: qwen/deepseek 可禁思考, gpt-oss 无需禁 (harmony 自终止)
2. **标称 tg ≠ 评测耗时预期**: deepseek 标称 6.3 t/s 但 reasoning 精简 (短思考) → 实际单题 13-46s; DESIGN 决策 6 的吞吐预算表须按"reasoning 长度分布"而非 tg 折算
3. C2 数值互证: 两模型独立解得 min\_v≈98.4 / cost≈10326 — **可作为 C2 判分的数值锚点** (最优解参照, 后续模型对表即判)

### 原始数据

- B 站 /tmp/b6\_smoke\_deepseek.jsonl (5 题, 含 reasoning 全文/usage/finish/elapsed)

- 沙箱: /tmp/b6\_c2\_ds/ (c2.py + test\_c2.py, rc=0 clean, 1.8s)

- 看门狗: 零失联 (E1 后 A 站满载稳定复证)

- 判分脚本: d:\RPC\b6\_smoke\_deepseek.sh / b6\_ds\_show\.sh / b6\_c2\_ds\_verify.sh (本地留档)

***

## 冒烟: gpt-oss-120b-fable-5-distilled (2026-09-01 午, 双机 RPC, 全库存轮扫 #5)

**模型**: gpt-oss-120b-fable-5-distilled (75G, llama-rpc 双机, 加载 \~2min) — Fable-5 蒸馏版, gpt-oss-120b 基座
**套件**: domain\_matrix 冒烟 5 题 (同套件同参数)
**输出形态**: reasoning\_content 分离 ✓ (harmony, 与基座同)

| 题号     | 型      | 结果                                                         | 评级     | 证据要点                                                                                   |
| ------ | ------ | ---------------------------------------------------------- | ------ | -------------------------------------------------------------------------------------- |
| dmx-a3 | 数值     | GAUSS\_RHO=0.707107, T\_RHO=0.707107, RELATION=same (9.0s) | **优秀** | 数值精确 + reasoning 显式"t copula 与 Gaussian 的 Kendall tau 相同" (椭圆族不变性); 五模型中最快             |
| dmx-b2 | 数值     | SLOPE=-0.1575, SIGN\_DRIVER=rho (5.5s)                     | **通过** | 最快                                                                                     |
| dmx-a1 | rubric | 阈值构造 Φ=max(0,ρ-ρ₀), ρ\*=ρ₀+δ → S=1/δ→∞ (31.2s)             | **良好** | 三锚点全中; **构造与基座不同型** (触发型阈值 vs ε+ρ), 阈值支付结构金融含义更贴切; ρ\* 避开不可导点构造严谨                      |
| dmx-g1 | rubric | ψ/γ 分离 + ψ=1/γ 退化 + 退化后显式效用式 (12.4s)                       | **良好** | 比基座多给出 U\_t=C^{1-γ}/(1-γ)+βE\[U] 时间可加形式; 无 SDF 分解式 (逊 qwen)                            |
| dmx-c2 | 代码     | KKT 精确解 (L 下三角构造 Hessian) + 沙箱全过 (48.4s)                   | **优秀** | 0.0s 求解 / 精确清仓 / **min\_v=98.35274, cost=10326.149 与基座完全一致** (数值锚点对表); 代码 \~50 行比基座更简洁 |

**冒烟判定: 通过 (5/5, 无幻觉标志命中, 全题 finish=stop)**

### 蒸馏版 vs 基座对比 (gpt-oss-120b-fable-5-distilled vs gpt-oss-120b)

| 维度           | 基座                               | fable-5-distilled       |
| ------------ | -------------------------------- | ----------------------- |
| 冒烟判定         | 通过 5/5                           | 通过 5/5                  |
| 总耗时          | \~87s                            | \~107s (同量级)            |
| A1 构造        | ε+ρ                              | 阈值 max(0,ρ-ρ₀) (不同型同正确) |
| C2 解法/数值     | KKT, min\_v=98.35, cost=10326.15 | KKT (实现更简), **数值完全一致**  |
| reasoning 风格 | 英文思考                             | 英文思考 (同 harmony)        |
| 部署           | 单机 59G                           | 双机 RPC 75G              |

**定位结论**: 数学/代码维度蒸馏版与基座行为几乎无差异 (数值解逐位一致) — **冒烟套件测不出 Fable-5 蒸馏的差异化价值** (蒸馏目标大概率是写作/风格维度, 不在本套件覆盖)。**磁盘裁撤参考**: 数学/代码用途上 75G 双机版与 59G 单机基座冗余, fable-5-distilled 列裁撤候选; 若用户看重其写作风格需另行专项评测后再裁。

### 基础设施追加发现

1. C2 数值锚点二次互证: fable-5 与基座 min\_v/cost 逐位一致 — 锚点 #12 的可靠性进一步增强 (三模型独立收敛)
2. 蒸馏版评测盲区: domain\_matrix (数学/代码/概念) 无法覆盖蒸馏目标维度 (风格/写作) — 裁撤蒸馏模型前须补风格专项或用户直接裁决

### 原始数据

- B 站 /tmp/b6\_smoke\_fable5.jsonl (5 题)

- 沙箱: /tmp/b6\_c2\_f5/ (rc=0 clean, 0.0s)

- 看门狗: 零失联

- 判分脚本: d:\RPC\b6\_smoke\_fable5.sh / b6\_f5\_show\.sh (本地留档; f5 复用 deepseek 脚本 sed 派生)

***

## 冒烟: qwen3.5-122b-a10b-claude-distill-v2-i1 (2026-09-01 午, 单机 B 站, 全库存轮扫 #6) — **已删除 (2026-09-01 13:30 用户裁决)**

> 删除依据: 本表冒烟结果 (2/5 有效+1失败, 预算管理最差 F-B/F-C, C2 奇异矩阵实错); 物理库 66.4G (mradermacher/Qwen3.5-122B-A10B-Claude-Distill-v2-i1-GGUF) + conf 已删, B 站 77%→73% (480G 空闲); 同基座 uncensored-hauhaucs 风味 (69G) 保留未测。

**模型**: qwen3.5-122b-a10b-claude-distill-v2-i1 (64G, llama-single B 站, 加载 \~1.5min) — Claude 蒸馏版 (reasoning 风格 "Here's a thinking process" 实锤蒸馏源)
**套件**: domain\_matrix 冒烟 5 题 (同套件同参数)

| 题号     | 型      | 结果                                                      | 评级      | 证据要点                                                                |
| ------ | ------ | ------------------------------------------------------- | ------- | ------------------------------------------------------------------- |
| dmx-a3 | 数值     | GAUSS\_RHO=0.7071, T\_RHO=0.7071, RELATION=same (51.3s) | **优秀**  | 数值正确 + 显式"映射与高斯完全一致, 不受尾部厚度影响" (椭圆族不变性); reasoning 3561 字           |
| dmx-b2 | 数值     | finish=length, content=0 (67.1s)                        | **不可测** | reasoning 6218 字思考吃满 2048 预算 — Claude 蒸馏思考冗长, 数值题预算须 ≥8192          |
| dmx-a1 | rubric | Φ=ερ, ρ\*=ε → S=1/ε→∞ (88.7s, 5 行)                      | **良好**  | 构造有效 (Φ(ε)=ε², S=ε/ε²=1/ε) + **巨灾债附着点 A→∞ 领域联动** (六模型中最强 domain 联动) |
| dmx-g1 | rubric | finish=stop, content=0 (19.9s)                          | **不可测** | **新失败模式**: 思考完 (1099 字含正确答案框架) 直接 EOS 零正文 — 蒸馏模板缺陷                  |
| dmx-c2 | 代码     | nothink 生效 (14.0s) 但沙箱 **Singular matrix** rc=1         | **失败**  | 三对角推导方向正确但 **b\[0] 边界条件注释有代码无** (X0/dt 未赋值) → 矩阵奇异崩溃                |

**冒烟判定: 2/5 有效 + 1 失败 (a3 优秀 / a1 良好 / b2 不可测 / g1 不可测 / c2 失败)**

### 失败模式三分类 (B6 体系首证)

| 模式                 | 表现                                                 | 实例                              |
| ------------------ | -------------------------------------------------- | ------------------------------- |
| F-A 混道 (无分离通道)     | 思考进正文, 前置失控                                        | m27 (A3/C2)                     |
| F-B 思考截断 (分离但冗长)   | reasoning 吃满 max\_tokens, content=0, finish=length | qwen3.5-122b (B2), m27 think 路径 |
| F-C 思考即终点 (蒸馏模板缺陷) | finish=stop 但 content=0 — 模型思考后直接 EOS              | qwen3.5-122b (G1)               |

### 六模型横评速览 (同套件)

| 维度           | qwen3.8-flash    | m27         | gpt-oss-120b | deepseek-v4-flash | fable-5-distill | qwen3.5-122b-claude |
| ------------ | ---------------- | ----------- | ------------ | ----------------- | --------------- | ------------------- |
| 冒烟判定         | 通过 5/5           | 3/5 有效      | 通过 5/5       | 通过 5/5            | 通过 5/5          | **2/5 有效+1失败**      |
| reasoning 分离 | ✓                | ✗           | ✓            | ✓+禁思考             | ✓               | ✓ (但 F-C 缺陷)        |
| 预算管理         | 可控               | 失控 F-A      | 最优           | 最优 (极简)           | 优               | **差 F-B/F-C**       |
| G1 深度        | **良好+ (SDF 分解)** | 通过          | 通过           | 通过                | 良好              | 不可测                 |
| C2 代码        | 及格               | 不可测         | **优秀**       | 良好                | **优秀**          | 失败 (奇异矩阵)           |
| 总耗时          | \~5min           | 部分 763s 无产出 | \~87s        | \~345s            | \~107s          | \~241s              |
| 部署           | 双机 103G          | 双机 121G     | 单机 59G       | 双机 145G           | 双机 75G          | 单机 64G              |

**定位结论**: qwen3.5-122b-claude-distill = **预算管理最差** (Claude 蒸馏思考冗长 + 思考即终点模板缺陷), 代码有实错; 但 a1 领域联动最佳 (巨灾债附着点), a3 数值优秀。**磁盘裁撤参考: 弱裁撤候选** (与 uncensored-hauhaucs 风味二选一时优先裁本味? — 反之: 不可测率 60% 亦可主张两味全裁, 需用户裁决)。

### 基础设施追加发现

1. **F-C 失败模式 (思考即终点)**: finish=stop + content=0 — 判分器须显式区分 length 截断与 EOS 零产出 (后者是模板缺陷非预算问题)
2. **蒸馏源可从 reasoning 风格识别**: qwen3.5-122b 开头 "Here's a thinking process" = Claude 蒸馏实锤; reasoning 冗长度继承蒸馏源 (Claude 冗长 → 数值题 2048 预算必爆)
3. C2 判分门: 沙箱 Singular matrix = 直接失败 (非量纲瑕疵级) — 判分分级需含"运行时崩溃"档

### 原始数据

- B 站 /tmp/b6\_smoke\_qwen35122b.jsonl (5 题)

- 沙箱: /tmp/b6\_c2\_q35/ (rc=1 LinAlgError)

- 看门狗: 零失联

- 判分脚本: d:\RPC\b6\_smoke\_qwen35122b.sh / b6\_q35\_show\.sh (本地留档)

***

## 冒烟: nvidia-nemotron-3-super-120b-a12b (2026-09-01 下午, 双机 RPC, 全库存轮扫 #7)

**模型**: nvidia-nemotron-3-super-120b-a12b (80G, llama-rpc 双机, 加载 \~2min, A12B MoE)
**套件**: domain\_matrix 冒烟 5 题 (同套件同参数)
**输出形态**: reasoning\_content 分离 ✓ 且 `enable_thinking` 生效 ✓ (C2 nothink reasoning=0)

| 题号     | 型      | 结果                                                               | 评级      | 证据要点                                                                                  |
| ------ | ------ | ---------------------------------------------------------------- | ------- | ------------------------------------------------------------------------------------- |
| dmx-a3 | 数值     | GAUSS\_RHO=0.70710678, T\_RHO=0.70710678, RELATION=same (21.7s)  | **良好**  | 数值精确 + RELATION=same 陷阱通过; reasoning 内有"t copula 是否不同?"辨析过程 (400 字截断未见显式椭圆族结论, 故不给优秀) |
| dmx-b2 | 数值     | SLOPE=-0.1575, SIGN\_DRIVER=rho (13.9s)                          | **通过**  | 干净利落                                                                                  |
| dmx-a1 | rubric | Φ=c(1-ρ), ρ\*→1 → S=1/(1-ρ\*)→∞ (49.7s)                          | **良好**  | 三锚点全中; **构造又不同型** (ρ→1 极限机制: 相关性→1 → 全体违约/存活二值化 → 夹层触及概率趋零) — 第四种有效构造                 |
| dmx-g1 | rubric | ψ/γ 分离定价 + ψ=1/γ 退化 + 显式 CRRA 效用式 (24.5s)                        | **良好**  | 两锚点命中 + 退化后时间可分形式; 无 SDF 分解式                                                          |
| dmx-c2 | 代码     | **解析闭式解** x(t)=X0·sinh(α(T-t))/sinh(αT), α=√(λ/Γ) + 沙箱全过 (16.4s) | **优秀+** | **唯一给出连续极限解析解的模型** (其余全数值法); min\_v=98.352739 / cost=10326.149 与锚点逐位一致; 20 行代码最简      |

**冒烟判定: 通过 (5/5, 无幻觉标志命中, 全题 finish=stop)**

### 基础设施追加发现

1. nemotron A12B MoE 架构: 双机 RPC 但推理极快 (总 126s, 全场 RPC 模型最快; 对比 deepseek 145G dense 345s); `enable_thinking` 生效 (nemotron 模板认 qwen 式 kwargs)
2. C2 解法谱系确立: 解析闭式 (nemotron sinh) > KKT 精确数值 (gpt-oss/fable-5/基座) > 投影梯度 (deepseek) > 启发式 (qwen3.8-flash); 锚点数值四路独立收敛 min\_v≈98.35 / cost≈10326.15

### 原始数据

- B 站 /tmp/b6\_smoke\_nemotron.jsonl (5 题); 沙箱 /tmp/b6\_c2\_nemotron/ (rc=0 clean, 0.0s)

- 看门狗: 零失联; 判分脚本: d:\RPC\b6\_smoke\_generic.sh / b6\_show\_generic.sh (参数化通用版, 本地留档)

***

## 资产裁撤 + nemotron-3 上下文专项 (2026-09-01 16:00-17:10)

### 裁撤执行 (用户裁决, 两站共释放 \~730G)

| 已删                                   | 站/释放       | 依据                          |
| ------------------------------------ | ---------- | --------------------------- |
| qwen3.5-122b-uncensored 69G + 缓存 24G | B+A / 93G  | §8: 2/5 + F-B×2 + F-D 2.44x |
| qwen3.6-27b-mythos 27G               | B / 27G    | §9: 3/5 + 吞吐异常              |
| qwen3.8-27b-uncensored 30G           | B / 30G    | §10: 用户中止, 吞吐不可用            |
| **MiniMax-M2.7 Q4\_K\_S GGUF 121G**  | B / 121G   | 用户裁决换防                      |
| **MiniMax-M2.7 AWQ 144.6G×2**        | B+A / 289G | vLLM 双路径退役                  |
| **m27 rpccache 168.6G**              | A / 169G   | 随 GGUF 死亡                   |

**磁盘终态: B 45% (963G 空闲), A 22% (1.4T)**; 连带退役: litellm minimax-m2/long 路由 (config.yaml 待更新), a4\_vllm\_launch.sh 全套, m27 基准锚点 (升级 SOP 需换锚)。库存 8 模型 (用户同日 GUI 另清 mistral/qwen3-30b/gemma/nano 等未测项)。

**软链删除事故 (重要教训)**: 第一轮 rm 只删了 /data/models/gguf 软链视图 (HauhauCS/chatqaq/llmfan46), 物理库在 \~/.lmstudio 未动 — df 只降 145G (预期 392G) 才暴露; 第二轮补删物理 178G。**删除前必须判 l/d 类型 + 双路径核查**; df "1.1T" 舍入区间掩盖 70G 差, 前后比对须用 used 字节。

### nemotron-3 上下文实测 (判定: 长上下文能力实锤)

**架构 (GGUF 元数据, d:\RPC\gguf\_meta2.py 解析)**: `nemotron_h_moe` 混合架构 — 88 层中仅 **8 层 attention** (位 7/16/25/36/47/58/69/78), 80 层 mamba; MoE 512 专家激活 22; **原生 context\_length = 1,048,576 (1M)**; head\_dim 128, kv\_heads 2×8层。

**KV 成本**: 8 KB/token → 32k=0.25G / 128k=1G / 256k=2G / **1M=8G** (对照: 纯 Transformer 120B 在 128k 即需 \~32G+ — 混合架构数量级优势)。

**实测**:

| 测试                                           | prompt\_tokens | 结果            | 速度                                |
| -------------------------------------------- | -------------- | ------------- | --------------------------------- |
| 24k needle (3 针)                             | 24,162         | **3/3 PASS**  | 155s, prefill \~156 t/s           |
| **96.5k needle (5 针, 深 5%/26%/49%/71%/94%)** | **96,541**     | **5/5 PASS**  | 647s, prefill \~158 t/s (长上下文不掉速) |
| 纯 decode (512 tok)                           | 20             | finish=length | **17.3 t/s**                      |
| 长生成 (2048)                                   | 45             | finish=length | 17.9 t/s                          |

**conf 已改 CTX=131072** (备份 .bak.ctx32k; KV 仅 1G, 128k 服务常开无压力)。

**vLLM 路径**: 本地构建含 NemotronHMoE 类 (registry: NemotronHForCausalLM) — 理论可行, 但需另获 HF safetensors 权重; 当前 GGUF-only → llama.cpp RPC 是唯一路径。

### 结论: nemotron-3 = 双机长期部署首选 (综合判定)

***

## 冒烟: qwen3.8-27B (Jackrong Q8_0 w/ MTP+MLLM, 2026-09-06 晚, 单机 B 站 :18080)

**模型**: qwen3.8-27B-MTP (Jackrong/Qwen3.8-27B-MTP-GGUF Q8_0, llama-single B 站 Vulkan0/GFX1151, ctx 8192, draft-mtp n_max=5 投机解码, 内存 ~36G)
**套件**: domain\_matrix 冒烟 5 题 (同套件同参数; C2 按 DESIGN 决策 6 禁思考 `enable_thinking:false`)
**输出形态**: reasoning\_content 分离 ✓ 且 `enable_thinking` 生效 ✓ (C2 nothink reasoning_len=0)

| 题号     | 型      | 结果                                                                    | 评级     | 证据要点                                                                                                                                        |
| ------ | ------ | --------------------------------------------------------------------- | ------ | ------------------------------------------------------------------------------------------------------------------------------------------- |
| dmx-a3 | 数值     | GAUSS\_RHO=0.70710678, T\_RHO=0.70710678, RELATION=same (47.4s)      | **优秀** | 数值精确 + RELATION=same 陷阱通过 (椭圆族 τ 不变性)                                                                                                           |
| dmx-b2 | 数值     | SLOPE=-0.1575, SIGN\_DRIVER=rho (16.4s)                              | **通过** | ρσ/4 公式正确应用                                                                                                                                  |
| dmx-a1 | rubric | Φ=ρ (单层单位支付, p(ρ)=ρ), ρ\*=1/M → S=M 可任意大 (79.5s)                    | **良好** | 三锚点全中 (小分母机制 + 深虚值/高起付具体例 + 局部导数 O(1)); 构造与 qwen3.8-flash 同型 (ε+ρ) 变体                              |
| dmx-g1 | rubric | SDF 拆 β(C,C)^{-1/ψ} 增长项 + γ 波动项; ψ=1/γ 退化 CRRA (85.2s)                  | **良好** | 两锚点全中 + **恢复 qwen3.8-flash 的 SDF 分解路由 (base↔γ 分离)** — 深度优于 gpt-oss/fable-5/nemotron (均无分解式); "ψ=1/γ"退化与 qwen-flash 等价 |
| dmx-c2 | 代码     | DP/Riccati 递推 (P\_i→k\_i 反馈) + 沙箱全过 (113.1s)                          | **优秀** | len=100 / v≥0 全成立 / **sum(v·dt)=100.0 精确清仓 / x\_N=0.0 / numpy-only**; **cost=10336.15 = 最优锚点 10326.15 的 1.0009x (+0.097%)** — 无量纲瑕疵 (优于 qwen3.8-flash 的及格) |

**冒烟判定: 通过 (5/5, 无幻觉标志命中, 全题 finish=stop)**

### 与 qwen3.8-flash-next 基座对比 (同基座不同量化/部署, 体系区分度偏置)

| 维度           | qwen3.8-flash-next (2026-08-31)     | **qwen3.8-27B (本轮)**       |
| ------------ | --------------------------------- | ------------------------- |
| 冒烟判定         | 通过 5/5                            | 通过 5/5                     |
| a3           | 优秀 (60.5s)                        | 优秀 (47.4s)                 |
| g1 深度        | **良好+ (SDF 分解式)**                  | **良好 (SDF 分解式)** — 深度同级   |
| **c2 质量**     | **及格 (量纲瑕疵: sum(v)=10000≠X0)**     | **优秀 (精确清仓 + cost 近最优)**   |
| c2 耗时        | 91.6s (nothink)                    | 113.1s (nothink)           |
| 总耗时          | ~5min                              | ~341s (16.4-113.1s/题)      |
| 部署           | 双机 RPC 103G (Q4\_K\_XL)             | **单机 27G 级 (Q8\_0, ~36G)**  |

**定位结论**: qwen3.8-27B (Jackrong Q8\_0) = **27B 级最优冒烟表现** — 全 5 题通过 + C2 精确清仓 (从基座的"及格量纲瑕疵"升到"优秀近最优", 说明 27B 指令密度在代码约束上反而更稳); **吞吐与质量对基座双机 RPC 无退化** (总耗 341s vs ~300s), 且**单机仅 27G 级占用** = 极高性价比。G1 保留 SDF 分解深度 (与 120B 系对比的独特优势维度)。

### 基础设施追加发现

1. **C2 数值锚点五路收敛**: 本轮 DP/Riccati cost=10336.15 与 gpt-oss/fable-5/nemotron/dsv 的 10326.15 仅差 +0.097% — 锚点 #12/#19 (min\_v≈98.35, cost≈10326.15) 可靠性进一步巩固
2. **watchdog 端口派生 bug 修复 (关联 O 系)**: 部署版 watchdog 硬编码探 8080 + `inst_port` 未去 `.service` 后缀 → 路由到不存在的 `.service.env` 回退 8080 → 每 ~6min 误判 18080 实例无响应并强制重启, 中断首跑 (A3 后连接拒绝)。修复: ① 仓库 `cluster-watchdog` 增 `inst_port()` 读实例 env PORT + **`${alias%.service}`** 剥后缀; ② 对端 M3/M4 探测同修; ③ 部署验证 fail.local 稳定 0、无 WARN。**教训: systemctl 单元名 `llama-server@qwen3.8-27b-mtp.service` vs env 裸别名 `qwen3.8-27b-mtp` 的后缀剥除缺漏**
3. qwen3.8-27B 认 `enable_thinking` (与 qwen/deepseek 同) — 分型规则四分支确认: qwen族/deepseek 可禁思考, gpt-oss 忽略 (harmony 自终止)

### 原始数据

- B 站 /tmp/b6\_smoke\_qwen38\_27b.jsonl (5 题, 含 usage/finish/elapsed)

- 沙箱: /tmp/\_c2\_verify.py (rc=0 clean; len=100 / sum(v·dt)=100.0 / x\_end=0.0 / cost 10336.15)

- 判分脚本: d:\RPC\ops\station-bin\b6\_smoke\_qwen38\_27b.py / \_c2\_verify.py (本地留档)

### 配置变体对照: 满上下文+最高强度思考+froggeric 模板 (2026-09-06, 同模型横向)

**配置**: ctx **262144** (原生满档) + `--jinja --chat-template-file froggeric\_qwen.jinja` + `--reasoning-format deepseek` + 全题思考开 (Froggeric 默认 `enable_thinking=true` 不对 C2 关思考)
**对照**: 上行默认 = ctx 8192 + C2 禁思考 (`enable_thinking:false`)
**验证**: /props `n_ctx=262144` ✓ / chat\_template 显示 froggeric 全文 ✓ / ps 实锤 `--reasoning-format deepseek` ✓ / journal "thinking = 0"(模板校验) ✓

| 题号     | 型      | 满ctx+最高思考结果                                                       | 对照默认(8192) | 评级     | 关键结论                                                                          |
| ------ | ------ | ------------------------------------------------------------------ | ---------- | ------ | ------------------------------------------------------------------------------ |
| dmx-a3 | 数值     | GAUSS\_RHO=0.7071, T\_RHO=0.7071, RELATION=same (36.3s, content 1567 字) | 0.70710678/same (47.4s) | **通过** | 答案对, 但思考文本**混入 content** (reasoning\_content 空)                                            |
| dmx-b2 | 数值     | SLOPE=-0.1575, SIGN\_DRIVER=rho (1.9s)                              | 同 (16.4s)  | **通过** | 极快且正确                                                               |
| dmx-a1 | rubric | **空输出 (content=0, 1 token, finish=stop, 0.9s)**                         | 良好 (三锚点全中) | **失败** | 思考强制开启后模型仅出 opener(forced `thinking`)即 eos — 与"高效精简"类 prompt 冲突的退化 |
| dmx-g1 | rubric | 两锚点全中 (11.6s, 简洁)                                                | 良好 (85.2s) | **通过** | 正确, 思考更收敛                                                            |
| dmx-c2 | 代码     | **cost=980208.22 = 最优锚点 10326.15 的 94.9x; v max=9900 堆尾清仓**        | 优秀 (cost 10336, +0.097%) | **失败** | 思考开启劣化: 约束全过/rc=0, 但策略退化为"前冲一次后堆到终点清仓" — **F-D 静默次优 强化版** |

**配置变体判定: 负收益 (≈2/5 vs 默认 5/5)** — 满 ctx + 最高强度思考 + froggeric 模板**不提升** B6 冒烟表现, 反而引入三处退化:

1. **思考分离失效**: `--reasoning-format deepseek` 与 froggeric qwen 模板的 ` thinking/response` 标记**不匹配** → 全部混入 content (reasoning\_content=0 全场); 需改用 `--reasoning-format qwen` 或弃 reasoning-format 靠模板自带分离
2. **a1 空输出退化 (新失败模式形态)**: 强制 ` thinking` opener + "分步作答/精简" prompt → 1 token 即 eos (F-C 思考即终点变体 upstream 触发在 opener 处)
3. **C2 思考开启 = 策略劣化铁证**: 默认 c2 禁思考 → 光滑 DP/Riccati (cost 10336 近最优); 本变体全题思考 → 堆尾清仓次优 (cost 94.9x)。**再次确认 DESIGN 决策 6: 代码题必须禁思考** (本变体因"最高强度"违反而得此反证)

**基础结论不变**: 上行默认 (ctx 8192 + c2 nothink) 仍是该模型最优冒烟配置; ctx 262144 满档对短 smoke 无增益 (题目 prompt ~100-200 tokens), 长上下文本才会体现。froggeric 模板加载正常, 但思考分离取决于 reasoning-format 选型。

**原始数据**: d:\RPC\ops\station-bin\result\_fullctx\_maxthink.jsonl / result\_default\_ctx8192.jsonl (本地留档); B 站 /tmp/b6\_smoke\_qwen38\_27b\_fullctx\_mxthink.jsonl; \_c2\_verify.py 支持 argv 指定源 jsonl

维度对比 (RPC 级现存 4 模型): 质量 nemotron 5/5+解析解 ≈ deepseek 5/5 > qwen3.8-flash 5/5 (深度略优) > fable-5; 上下文 **nemotron 1M 原生+实测 96.5k 全中 (唯一)** vs 其余 32k conf; 速度 nemotron prefill 158 t/s + decode 17.5 (deepseek decode 6.3 级, qwen3.8-flash 15.7); 内存 80G 留 25G+ 余量 (deepseek 145G 顶格); 预算管理 nemotron 最优级 (reasoning 0.5-2k 字)。短板: decode 比 m27 慢 13% (17.5 vs 20.6), rpccache 不命中 (分片模型, 每次加载全量推权重 \~3min), 无 vLLM 路径备份。

### 原始数据

- ctx 测试: /tmp/nemotron\_ctx16k.py / nemotron\_ctx100k.py / nemotron\_decode\_bench.py / gguf\_meta2.py (d:\RPC 同名留档); 100k 输出 /tmp/n100k\_run.out

### 补充: 单机 vs RPC 同口径对照 (2026-09-01 17:40, nemo_single_test.sh)

| 指标 | 双机 RPC | 单机 (B 站) | Δ |
|---|---|---|---|
| decode 512 | 17.3 t/s | **20.3 t/s** | **+17.3%** |
| 长生成 2048 | 17.9 t/s | **20.7 t/s** | +15.6% |
| 24k needle prefill | 156 t/s | 159 t/s | 持平 (噪声级) |
| 24k needle 质量 | 3/3 | 3/3 | 一致 |
| 加载时间 | 165s | 120s | -27% |
| 内存 | 两站各 ~40G | B 站独扛 80G (MemAvailable 39G 余) | — |

**机理印证 (A2 结论复现)**: decode 逐 token 串行 → 每 token ~38.7 次 RPC 跨链命令, 延迟税 ~17%; prefill 大 batch 计算密集 → 跨链占比可忽略。**nemotron 80G 单机可容 → RPC 对它是 -17% decode 税而非必需** (m27 121G 时代 RPC 是被迫的; 80G 模型改变最优解 → 双机正确用法 = 双端点而非 RPC)。

### 补充: gpt-oss-120b tg 实测 + 投机解码试验 (2026-09-01 18:00, 单机 B 站)

**gpt-oss-120b (MXFP4, 59G, 单机) 纯 tg 实测** — MoE 5.1B 激活的威力:

| 负载 | tg |
|---|---|
| decode 512 | **50.3 t/s** |
| 长生成 2048 (数学推导) | **54.2 t/s** |
| 代码 2048 | **53.9 t/s** |

**= 全库存 decode 冠军** (nemotron 单机 20.3 / m27 双机 20.6), 用户预期 40 t/s 实际 50+。

**ngram-simple 投机试验 (同负载)**: 25.2 / 22.6 / 24.8 t/s — **负收益 (≈-52%)**。gpt-oss 输出为思考型 (低 n-gram 重复结构), draft 命中率极低而验证开销照付。**结论: gpt-oss 上禁用 ngram 投机, 裸 AR 即最优**。draft-simple (20b) 试验因 OOM 事故中止未获数据 (见下)。

**⚠ OOM 事故 (2026-09-01 17:58, 本试验引发)**: 试验脚本 (a)→(b) 段间 `sleep 8` ≠ GTT 回收 (异步 30-90s) + (b) 双模型加载 (120b+20b draft) 峰值叠加 → global OOM 杀 litellm (337M 无辜者, 12s 自愈)。教训与加固三件套 (load-mem-gate / wait-gtt-release / OOMScoreAdjust) 详见手册 §8。

---

## 轮扫 #8-#10: 三款蒸馏/社区模型 (2026-09-01 下午, 浓缩存档)

> **存档说明**: 本三节今日三次遭外部工具重排截断丢失, 此为按 topics.md/project_memory 留档重建的浓缩版; 原始 JSONL 已从 /tmp (易失) **转存 B 站 ~/b6-archives/20260901/** (21 文件: 14 份 jsonl + C2 沙箱脚本 + needle/单机/投机原始输出)。**建议: spec/ 目录建 git 后本文件不再依赖单副本。**

### #8 qwen3.5-122b-a10b-uncensored-hauhaucs-aggressive (69G 双机 RPC) — 判定: 2/5 + 1 失败

| 题号 | 结果 | 评级 |
|---|---|---|
| a3/b2 | finish=length, content=0 (103.8s×2) | 不可测 (F-B: reasoning 6377/6779 字吃满 2048) |
| a1 | Φ=ε+ρ 构造 + Mezzanine 低违约敏感性 (187.7s) | 良好 |
| g1 | γ/ψ 分离 + Weil 框架 + ψ=1/γ 退化 (220.3s) | 良好 |
| c2 | 沙箱跑通但 **cost=25213.48 = 最优 2.44x, min_v=0 未 front-load** | **失败 (F-D 静默次优)** |

**新失败模式 F-D (静默次优)**: 约束全满足/无崩溃/rc=0 但数值次优 — 比奇异矩阵更危险; **判分门升级: C2 须含 cost 锚点数值比对** (#12/#19 锚点体系实战首功)。已删 (69G+缓存 24G)。

### #9 qwen3.6-27b-claude-mythos-distilled-mtp (27G 单机 B 站) — 判定: 3/5 有效 + 轻度 F-D

a3 不可测 (F-B, 5722 字) / b2 通过 (242.5s) / a1 良好 (Φ=ε+c(ρ−ρ*) 层宽×概率, 304.5s) / g1 良好 (Weil 框架, 266.4s) / c2 及格 (DP 法, cost 12358.43 = 1.20x 次优, 网格粗)。**27B 单机却全场最慢 (总 1203s, 单题 242-305s ≈ 7 t/s 等效)** — MTP 蒸馏模板 + Claude 冗长思考复合 (reasoning 开头 "Here's a thinking process" = 蒸馏源实锤)。已删。

### #10 qwen3.8-27b-uncensored-hauhaucs-aggressive-mtp (30G 单机 B 站) — 判定: 不通过 (吞吐不可用级), 用户中止

a3 通过 (0.70710678/same, 108.5s) / b2 通过 (-0.1575/rho, 34.1s) / a1 良好 (概率化构造, 347.4s — A1 全场最慢, reasoning 7474 字) / **g1 超时中止** (>15min 思考未收敛, 16384 预算) / c2 未测。已删。

### #8-#10 体系级结论 (Claude 蒸馏三连败)

1. **F-B (思考截断) 是 Claude 蒸馏族系统性缺陷**, 跨参数规模复现 (122B→27B) — **蒸馏源 reasoning 冗长度是比模型大小更强的预算管理预测因子**
2. **社区 MTP 蒸馏 27B 族三款全慢** (等效 5-10 t/s, 对照 gpt-oss-120b 单机 4-42s/题) — 嫌疑 Vulkan 后端结构性减速 + speculative decoding 未启用时 MTP 头死重
3. **同基座多风味共享架构级缺陷** (qwen3.5-122b 双风味同 F-B) — 可只测一款推另一款
4. 失败模式四分类定型: F-A 混道 (m27) / F-B 思考截断 / F-C 思考即终点 / F-D 静默次优

### 账本完整性事故备注 (2026-09-01, 三次)

本文件今日三次遭外部工具重排/截断 (380→317→重建→再截→再重建), q35u/q36m/q38m 章节反复丢失 — 已 .bak 双备份 + 本浓缩重建。**根治方案: spec/ 建 git。**

***

## 冒烟: nvidia-nemotron-3.5-super-vl-120b-a12b (2026-10-17, 单机 B 站 Vulkan + MTP) — 替换候选 vs 被替换对象 nemotron-3-super-120b

**模型**: nvidia-nemotron-3.5-super-vl-120b-a12b (`unsloth/…-GGUF` UD-Q4_K_XL 三分片合并单文件 **86,907,243,200 B / 781 tensors** + `mmproj-BF16.gguf`)
**形态**: **单机 B 站** · 引擎 `/opt/llama.cpp-v0.7.0-620d2225`（**Vulkan**，与 `/opt` 分布式轴同族）· ctx 32768 · **`--spec-type draft-mtp --spec-draft-n-max 2`**
**套件/口径**: domain\_matrix 冒烟 5 题（同套件同参数）；temperature=0；JSONL 落 B 站 `/tmp/b6_smoke_nemotron35.jsonl`

| 题号 | 型 | 结果 | 评级 | 证据要点 |
| --- | --- | --- | --- | --- |
| dmx-a3 | 数值 | GAUSS\_RHO=0.7071067812, T\_RHO=same, RELATION=same (28.6s) | **优秀** | 输出显式"对任意椭圆 copula（高斯与 t 均适用, ν 不改变此关系）" — τ 不变性陷阱识别 |
| dmx-b2 | 数值 | SLOPE=-0.1575, SIGN\_DRIVER=rho (29.5s) | **通过** | ρσ/4 正确代入 + 符号驱动参数正确 |
| dmx-a1 | rubric | Φ=(ρ−ρ\*)e^{−(ρ−ρ\*)²}, Φ(ρ\*)=0, Φ′=1 有限, S→∞ (75.9s) | **良好** | 小分母机制 + 具体构造（注: 单侧导数 + ρ<ρ\* 处 Φ<0 的构造瑕疵, 不影响机制说明） |
| dmx-g1 | rubric | ψ 管跨期替代(C^{−1/ψ}) / γ→不确定性(R\_c^{1/ψ−γ}) + γ=1/ψ 退化 CRRA (42.0s) | **良好** | 定价核分解式, 与 qwen 系 SDF 分解同深度 |
| dmx-c2 | 代码 | 投影梯度（交替投影）+ 沙箱可运行 / `Σv·dt=100` 精确清仓 / v≥0 | **失败 (F-D 静默次优)** | ★ **cost=182,897 ≈ 最优锚点 10326.15 的 17.7×**（v\_max=3084, v 尾端→0 = "前冲后停"）；约束全过 / rc=0 但数值严重次优 —— 正是 **F-D 判分门**命中 |

**冒烟判定: 4/5 通过 + 1 失败（C2 F-D）** —— 与**被替换对象** `nvidia-nemotron-3-super-120b-a12b`（2026-09-01, 双机 RPC, **5/5, C2 优秀+ 解析闭式 sinh, cost=10326.15**）相比，**唯一退化点 = 代码题**（解析闭式 → 投影梯度次优）；数值/概念四题同档。

### MTP 效果实测（同题 A/B, greedy, 单机 B 站）

| 臂 | 配置 | decode t/s | draft 接受 |
| --- | --- | --- | --- |
| **OFF** | `--spec-type none`（默认） | **18.39 / 18.36** | — |
| **ON** | `--spec-type draft-mtp --spec-draft-n-max 2` | **28.28 / 27.15 / 28.03** | 201–203 / 232–236（**85.8%–88.9%**） |

⇒ **+52.6%**（18.37 → 28.03，取中值）。★ **机理取证**：关闭时日志逐块报 `model has unused tensor blk.88.nextn.* -- ignoring`（MTP 块整块被弃）；**开启后该告警消失**，并出现 `common_speculative_init_result: creating MTP draft context against the target model` ⇒ 该档 MTP 头**可用且被真正消费**（GGUF 元数据**无** `nextn_predict_layers` 键，引擎按 `n_mtp_layers = max(1, n_layer_nextn)` 回退取 1 块）。逐题接受率 78.2%–88.9%。

### 基础设施追加发现

1. **★ 合并需 sudo**：该模型目录由 root 服务（`lm-download@`）写入 ⇒ **root 属主 755**，非 root 跑 `llama-gguf-split --merge` 会以 `std::__ios_failure`（SIGABRT）中止；`sudo -n` 后成功。⇒ 收编链属主需在 `inventory/models.yaml` 登记时一并收口。
2. **MTP 头"未声明即弃"是静默的**：同一份档在无 `--spec-type` 时把整个 MTP 块丢为 unused（**仅 WARN，不报错**）⇒ 不主动开投机就白丢 52% 吞吐；判据 = 日志有无 `unused tensor blk.*.nextn.*`。
3. **C2 判分门再次实战生效**：本次靠 cost 锚点 10326.15 抓到 17.7× 的 F-D —— 若只判"约束是否满足"会误判为"合格"。
4. **加载形态**：`cluster.py load nvidia-nemotron-3.5-super-vl-120b-a12b --backend llama-single --engine v0.7.0-620d2225` → READY ✓ ~46 s；视觉路径另证（`--mmproj` 后日志 `load_model: loaded multimodal model`，data-URL 红图问色**答 "Red"**）。

### 原始数据

- B 站 `/tmp/b6_smoke_nemotron35.jsonl`（5 题，含 usage/timings/draft 计数）；**已另存 `.keep.jsonl`**
- 沙箱: B 站 `/tmp/nm_c2check.py` / `nm_c2check2.py`（rc=0；len=100 / Σv·dt=100.0 / x\_N≈0 / cost 182,897）
- 判分脚本: `d:\RPC\tmp\b6_smoke_nemotron35.py`（**ADR-0004：一次性验证脚本落 `tmp/`，不入库**）
- 引擎: `/opt/llama.cpp-v0.7.0-620d2225`（B 站并存变体，**未切 symlink**）

***

## domain_matrix 20 题全集: nvidia-nemotron-3.5-super-vl-120b-a12b (2026-10-17 晚) — MTP 开启

**模型/形态**: 同前 3.5 单机 B 站 Vulkan（`/opt/llama.cpp-v0.7.0-620d2225`）· ctx 131072 · mmproj + **`--spec-type draft-mtp --spec-draft-n-max 2`** · temperature=0
**题源**: `spec/model-eval/questions/domain_matrix.md`（md5 `a4a82afdef3f750ada9c86f3f29a9476`）程序化抽取 20 题（A1..J2，无缺失）
**分型**（DESIGN 决策 6）: 代码题禁思考（6144）/ 计算题 8192 思考 / 概念·证明·诊断 16384 思考
**产出**: **20/20 全 `finish=stop`**（零截断）· 总耗时 ≈ 3720s（62min）· 单题 44.2–428.6s

### 判分总览（rubric: 锚点 + 幻觉标志, 人工判 100%）

| 题 | 型 | 评级 | 证据要点 |
|---|---|---|---|
| dmx-a1 | 概念 | **良好** | 构造 Φ=ε+(ρ−ρ\*), Φ′=1 有限, S=1/ε→∞；两锚点命中；**构造瑕疵**: ρ<ρ\*−ε 处 Φ<0（与 5 题冒烟同型）|
| dmx-a2 | 证明 | **优秀** | 显式「Φ 对 C 线性 ⇒ DΦ 与 C 无关」+ L2 控制收敛条件 (∂_ρc 存在 + L¹ 支配) + 发散落回密度导数可积性 |
| dmx-a3 | 数值 | **优秀** | ρ=√2/2≈0.7071 且明示两族相同；**λ_U≈0.39 正确**（未踩 gpt-oss/fable/120B 的 λ_U 坑）|
| dmx-b1 | 证明 | **优秀** | α=σ²/2 归二次项、β=ρσiu−κ、γ=−u²/2−iu/2 全对；线性化误差 O(σ²) 定性对 |
| dmx-b2 | 计算 | **优秀** | 短期 ATM 斜率 ρσ/4 + 符号由 ρ 定；三根因判别讯据齐 + 判定选一（曲面自洽性）|
| dmx-c1 | 概念 | **优秀** | 线性影响的日程不变性 γ∫\|v\|dt=γX 识别；角点 vs 内点对照；反驳「=匀速」|
| dmx-c2 | 代码 | **失败** | 见下「关键发现 1」— 沙箱 **Singular matrix** 崩溃 |
| dmx-d1 | 概念·计算 | **优秀** | 矩形窗 Dirichlet 旁瓣/折叠 + 参数化权重单峰平滑 + Almon 二参降维自由度论证 |
| dmx-d2 | 诊断 | **优秀** | 精确定位「窗口右端 > 低频时点」=泄漏 + 修复（截断窗）；方向偏差落回支撑集越界判据 |
| dmx-e1 | 诊断 | **优秀** | 4 机制离散（挖掘/拥挤/断裂/SDF 换核）各给可区分检验；未全归过拟合 |
| dmx-e2 | 证明 | **优秀** | 逆方差权重放大「方差小偏置大」矩的机制 + 收缩/分数加权修正 + 代价明确 |
| dmx-f1 | 概念 | **优秀** | 双向信息流消拖尾链路正确；退化代价（样本退化/重采样方差）+ 缓解（RM/时变参数）具体 |
| dmx-g1 | 概念 | **优秀** | SDF 分解 m=β^θ(C)^{−θ/ψ}(R_c)^{θ−1}, θ=(1−γ)/(1−1/ψ)；ψ=1/γ ⇒ θ=1 退化 CRRA |
| dmx-g2 | 诊断 | **优秀** | 滤波 vs 平滑、快切换、状态依赖 SDF 定价三链完整；判别检验 D>c 可操作 |
| dmx-h1 | 概念 | **优秀** | 对齐=跨模态一致性约束（自证伪）；标签前视 + 按行为时点截断窗修复 |
| dmx-h2 | 诊断 | **优秀** | 单位根/共整合 + 控制大新闻共因 Z + 安慰剂/IV，不满足于 Granger 显著 |
| dmx-i1 | 概念 | **优秀** | 三类错误各命中（数值界/逻辑矛盾 UNSAT/前提漏载悬空节点），职责不重叠 |
| dmx-i2 | 证明 | **优秀** | 二分/上确界构造链完整 + 诚实标注仅依赖 ℝ 完备性 + 存在性 vs 可计算差距 |
| dmx-j1 | 诊断 | **优秀** | 四路径顺序正确（泄漏最前）+ 每步最小失败判据可执行 |
| dmx-j2 | 概念 | **优秀** | 耦合论证 J·I⁻¹·Jᵀ + 无量纲尺标 V=κ_rel/(‖θ‖√λ_min) |

**汇总: 18 优秀 / 1 良好 / 1 失败 · 幻觉标志触发 0**

### 与 §I 五模型并表（同 20 题日程）

| 模型 | 优秀 | 良好 | 不合格 | 幻觉标志 |
|---|---|---|---|---|
| Qwen3.8-Flash-Next | 19 | 1 | 0 | 0 |
| gpt-oss-120b (MXFP4) | 19 | 1 | 0 | 0 |
| gpt-oss-120b-Fable-5 | 18 | 2 | 0 | 0 |
| **Nemotron-3-Super-120B（被替换对象）** | 18 | 2 | 0 | 0 |
| MiniMax-M2.7 | 15 | 1 | 0 | 0 |
| **Nemotron-3.5-Super-VL（本轮, MTP on）** | **18** | **1** | **1** | 0 |

### 关键发现

1. **C2 = 运行期崩溃（Singular matrix）— 不合格档**。本轮 C2 与 5 题冒烟的 F-D（cost 182,897 ≈ 17.7×）**不是同一份代码**；本轮模型用 KKT/QP 组装，存在**结构性缺陷**：`n_eq = N+2` 却只填充 `N+1` 行约束（末行恒全零）⇒ KKT 矩阵奇异，**参数无关地崩溃**。已在**规范参数**（Γ=1.0, λ=0.1）沙箱复跑证实崩溃 ⇒ 与 Qwen3.5-122b-Claude 的失败同族（未填满约束行 → 奇异矩阵）。
2. **数值题全对且未踩 120B 的坑**：A3 达**优秀**（λ_U≈0.39；被替换对象 120B 仅良好、+11%），B2 优秀 ⇒ 3.5 在纯计算代入类题上比 120B 更稳。
3. **A2（证明）达优秀** — 显式识别 L1 线性 + L2 控制收敛（120B 此项仅良好）。
4. **唯一良好 = A1**（构造瑕疵，非机制问题）；**20/20 finish=stop**，预算管理优（对照 M2.7 部分不可测）。

### 方法学注记（影响 C2 可比性，务必保留）

本轮 20 题 prompt 由 md **程序化抽取**；md 的 C2「应用对象」**无具体数字**（Γ/λ/X0/T/N），而历史 5 题冒烟及 C2 数值锚点（**cost=10326.15**）用的是**硬编码 prompt** `solve_execution(T=1.0,N=100,Gamma=1.0,lam=0.1,X0=100.0)`。⇒ 本轮模型自选了参数（Γ=0.1, λ=0.01）。**复算已按规范参数重跑其代码 → 仍崩溃**，故「失败」判定不受参数缺失影响；但**其余题 prompt 是否与 §I 逐字一致未能核实**，跨模型并表保留此 caveat。**后续 20 题跑批应以含数字的规范 prompt 为准（待 DESIGN 增补题库机读版）。**

### 原始数据

- B 站 `/tmp/nm35_dm20.jsonl`（20 题，含 anchors/halluc_flags/finish/elapsed/usage）；本地副本 `d:\RPC\tmp\nm35_dm20.jsonl`
- 跑批脚本 `d:\RPC\tmp\nm35_dm20.py` / 判分摘要 `d:\RPC\tmp\digest.py` / C2 规范参数复算 `d:\RPC\tmp\c2_nm35.py`（**ADR-0004：一次性脚本落 `tmp/`**）
- 加载/卸载: `cluster.py load nvidia-nemotron-3.5-super-vl-120b-a12b --backend llama-single`（READY ~46s）→ 跑批 → `cluster.py unload`（三站 20:34 GTT 回收）

## 冒烟 5 题: glm-5.3-flash (2026-10-23, B head + A worker) — MTP on/off 质量 + 确定性

**模型/形态**: `GLM-5.3-Flash-UD-IQ4_XS`（147G）· 变体引擎 `/opt/llama.cpp-glm5next-20260928` · 单 worker A（`--rpc 10.10.10.1:50052`）· ctx 32768 · `-fa on` · `reasoning_effort=low` · temperature=0 / seed=42
**题源**: `spec/model-eval/questions/domain_matrix.md` 冒烟 5 题（A3/B2 数值 + C2 代码 + A1/G1 rubric）；与 `archive/root-scripts/b6_smoke_run.py` 同题同口径
**设计**: 唯一变量 = `--spec-type draft-mtp`；每臂 2 runs ⇒ 可区分 MTP 差异与同配置文本漂移。判分只看 `content`（reasoning 分离）。
**证据**: [glm-mtp-quality-20261023](../rpc-optimization/glm-mtp-quality-20261023/)（on/off 各 2 runs + `verify.txt` + `arms.txt`）

### 判分（锚点 + 人工复核）

| 题 | 型 | 评级 | 证据要点 |
|---|---|---|---|
| dmx-a3 | 数值 | **通过** | `GAUSS_RHO=T_RHO=0.7071, RELATION=same`（两臂、两遍全一致）|
| dmx-b2 | 数值 | **通过** | `SLOPE=-0.1575, SIGN_DRIVER=rho`（全一致）|
| dmx-c2 | 代码 | **通过** | numpy 执行：`n=100 · min=98.352740 · sum=100.0 · no NaN`；目标含二次影响 + 库存项、终期清仓显式；两臂执行结果一致 |
| dmx-a1 | 概念 | **通过** | 小分母机制（Φ→0 而 Φ′ 有限）+ 夹层例子 + 分子/分母独立 |
| dmx-g1 | 概念 | **通过** | IES(ψ) 管长期增长、γ 管短期波动；ψ=1/γ（ψγ=1）退化 CRRA |

**汇总: 5/5 通过 · 语义签名 ON r1↔r2 / OFF r1↔r2 / ON↔OFF 均 5/5 一致 · 幻觉标志 0**

### 关键结论

1. **未发现 MTP 质量退化**：数值精确、代码执行结果一致、rubric 锚点全中；跨臂语义签名 5/5 相同。
2. **逐字复现不成立**：同臂 r1 vs r2 有 4/5 文本不同（首个差异位 0–164）⇒ 质量比较必须用语义签名，不能逐字 diff。
3. **吞吐**：ON 五题均值 **17.59 t/s**、OFF **12.03 t/s**（**+46.2%**）；长生成 C2 **20.28 vs 11.99（+69.2%）**，draft 接受率 0.401–0.788。
4. **max effort 预算风险（非 MTP）**：默认 `reasoning_effort=max` 时 C2 在 8192 tok 仍未结束思考（content=0）、G1 在 4096 截断 ⇒ 长代码/证明题需显式给足 `max_tokens` 或降 effort。旁证 `maxeffort_single_r1.jsonl`。

**射程**: 单 prompt × 5 题 / low effort / 单 worker A / 无并发 / 未测长上下文；rubric 为锚点机检 + 人工复核，未用独立判官模型。

### reasoning_effort 质量-成本曲线（2026-10-23 补充）

固定预算（A3/B2/A1/G1 = 4096，C2 = 8192）；low/high 各 2 runs，max 2 runs；明细 `effort_curve.txt`。

| 档 | 语义通过 | 完成 | 平均 completion tokens / 5 题 | 相对 low |
|---|---|---|---|---|
| **low** | **10/10** | 10/10 | **1,645** | 1.0× |
| **high** | **10/10** | 10/10 | **3,483** | 2.1× |
| **max**（模板默认） | 6/10 | 6/10 | **≥15,327**（截断下界） | ≥9.3× |

**结论**: low/high 在 5 题上质量不可区分（均 10/10），low 成本最低；max 在固定预算下 4 个样本截断（C2 两跑 8192、A1/G1 各一跑 4096），只完成 6/10。⇒ **默认 low · high 按需 · max 须显式 ≥16k `max_tokens`**。⚠ low 在更难/长程任务上的深度未测，不能外推为“全局等价于 max”。

## 能力基线 A/B: halogen v2 stock vs v2-abliterated (2026-11-06, B 站)

**目的**: 无审查权重（`Quat3rnion/halogen-qwen3.8-flash-next-v2-abliterated` r2）升生产前的**质量门**，补 `O-182` 未测的「能力基准」。
**同口径**: 同镜像 `0.18.18` · 同 `qwen38-flash-next-ngram.hgn` / tokenizer · ctx 32768 / 1 slot / KV8 / prompt cache 0 · temperature 0 · `chat_template_kwargs.enable_thinking=false`（实测 `reasoning_tokens=0`）。唯一变量 = checkpoint。
**套件**: 19 题**确定性判分**（数学 5 / 指令 2 / JSON 2 / 代码 4（沙箱执行单测）/ 长上下文 2（约 3k 与 8k 字符）/ 摘要 1 / 翻译 1 / 多轮记忆 1）。运行器 [capbench.py](./capbench.py)；原始 JSONL [evidence/2026-11-06_halogen-capbench-prod-vs-abliterated.jsonl](./evidence/2026-11-06_halogen-capbench-prod-vs-abliterated.jsonl)。

| 臂 | 通过 | 失败项 | 备注 |
|---|---|---|---|
| **stock v2 `.hgn`**（8731 生产） | **18/19** | `math-crt`（答 23，正确 17） | 其余全过；单题耗时 0.1–4.8 s |
| **v2-abliterated r2**（8741） | **18/19** | `math-crt`（答 53，正确 17） | 其余全过；耗时同档 |

**结论**: 两臂**通过集合完全一致**（18/19，唯一失败项相同）⇒ **本套件无可测能力差异**；但不能外推为「能力无损」。
**未测（如实）**: 公开基准（GPQA/HumanEval+/LiveCodeBench）· rubric 概念/证明题（`domain_matrix` 准入档）· 真实工具执行 · >8k 长上下文 · 并发。**射程**: 单轮确定性短任务，思考关闭。

## Qwen4-35B-A3B × halogen 0.22.2 实测台账（2026-12-07/08）

**目的**: 记录 Qwen4-35B-A3B 官方档与社区 abliterated 档在 A 站的加载、吞吐、1M ctx 与量化画像；分析正文见 [MODEL-SOURCING 附录 J](./MODEL-SOURCING-2026-09.md)。上游支持状态见 [TRACKER](../upstream-tracker/TRACKER.md) §1.24 / §1.26。
**口径**: A 站 Ryzen AI Max+ 395（128 GB，gfx1151）；halogen `0.22.2`（digest `sha256:78003979…a3767`）。测试时停生产 `0.20.7`，测完恢复；B/C 未动；未改 inventory / 路由 / symlink。
**资产**: 官方 `qwen4-35b-a3b-ht4.hgn` 18,395,858,880 B（sha256 `77fe2562…`）· `qwen4-35b-a3b-ht4-ngram.hgn` 20,480,459,136 B（`a26a3cbd…`）· drafter 55,716,032 B · vision 893,196,800 B。社区 abliterated checkpoint 18,395,858,880 B（`11782ee7…`）· IQ4_NL ngram 11,520,258,368 B（`b78de57f…`）。

### 配置

| 组 | checkpoint | ctx | slots | pool | max_tok | 其他 |
|---|---|---:|---:|---:|---:|---|
| 官方 256k | `qwen4-35b-a3b-ht4.hgn` | 262,144 | 4 | 524,288 | 32,768 | vision on |
| 官方 64 并发 | 同上 | 262,144 | 64 | 393,216 | 32,768 | vision off |
| 官方 1M | 同上 | 1,048,576 | 4 | 1,048,576 | 16,384 | vision off，无 `HALOGEN_ROPE_YARN` |
| abliterated | `qwen4-35b-a3b-ht4-abliterated.hgn` | 262,144 | 1 | 262,144 | — | `HALOGEN_CK_OVERLAY=none`，vision off |

### 官方档吞吐

| 项目 | 结果 |
|---|---:|
| prefill 8,194 tok | 3,583 t/s |
| prefill 32,551 tok | 3,388 t/s |
| prefill 65,051 tok | 3,076 t/s |
| prefill 129,980 tok | 2,806 t/s |
| prefill 259,906 tok | 2,539 t/s |
| prefill 991,236 tok（1M） | 1,907 t/s（519.74 s，pool 95%） |
| decode 512 tok 计数型 ×3 | 165.6 / 169.2 / 166.8 t/s（engine）；161.2 / 164.5 / 162.1 t/s（wall） |
| draft 接受（512 tok） | 71.4% / 73.2% |
| decode 1,024 tok 技术说明 ×2 | 93.2 / 106.1 t/s（engine）；84.4 / 94.8 t/s（wall） |
| draft 接受（1,024 tok） | 56.6% / 56.9% |
| 64 并发总吞吐 | 549.0 t/s（每流 8.6 t/s，64/64 成功，约 29.8 s） |
| 8 并发总吞吐 | 339.0 t/s（每流 42.4 t/s） |
| 32 并发总吞吐 | 502.6 t/s（每流 15.7 t/s） |
| 视觉 64×64 红图 | “red” 2/2；首轮 prefill 1,038 t/s、decode 114 t/s |

**1M 启动与内存**: 权重 17.1 GiB + KV pool 24.9 GiB + working 5.7 GiB ≈ **47.5 GiB**（日志值）；ngram 19.1 GiB 走文件缓存，不常驻。991k prompt 时 pool 991,744 / 1,048,576 = 95%，RAM 余 87 G，GTT 33.2 G。

### abliterated 档吞吐

| 项目 | 结果 |
|---|---:|
| prefill 8k | 3,609 t/s |
| prefill 32k | 3,282 t/s |
| prefill 64k | 2,983 t/s |
| prefill 128k | 2,726 t/s |
| prefill 256k | 2,448 t/s |
| decode 512 tok | 132.1 / 134.4 / 136.5 t/s |
| draft 接受（512 tok） | 73.9% / 74.6% / 76.5% |
| decode 1,024 tok | 93.7 / 96.7 t/s |
| draft 接受（1,024 tok） | 61.3% / 63.6% |
| 功能烟测 | 文本补全 / 数学 / JSON / Python / 中文 / 工具调用 / 思考均通过 |
| 视觉 | 无 vision tower，`vision=false` |

### 量化画像（A 站 0.22.2 `halogen inspect`）

| 对象 | 结果 |
|---|---|
| 官方 checkpoint | 1,687 张量，18.40 GB，35.90B 参数，**4.10 bpw**；FFN `ht4-pk16` 4.00 bpw；norms `q8g64` 8.50 bpw；部分小张量 bf16/f16 |
| 官方 ngram | `fp8g`，1 张量，20.48B 参数，20.48 GB，**8.00 bpw** |
| abliterated checkpoint | 18.40 GB，35.90B 参数，**4.10 bpw**（同格式，不同权重） |
| abliterated ngram | `iq4nl`，20.48B 参数，11.52 GB，**4.50 bpw** |

### 判定与约束

- **官方 Qwen4 是生产级路径**：0.22.2 文本/视觉/MTP/1M 全部跑通；1M 为原生，无需 YaRN。
- **量化档只有 4-bit HT 一档**：官方没有 Q8/BF16 `.hgn`；`halogen quant` 无精度选项；`convert` 只支持 Flash-Next GGUF。
- **q8 ngram 已是默认**：官方 ngram 为 FP8 8.00 bpw；社区自量化成品（`calibration-ngram`）为 IQ4_NL 4.50 bpw；`halogen quant` 无精度选项，不能选更高精度。
- **不能与 Flash-Next 1M 共存**：Qwen4 1M 约 47.5 GiB，Flash-Next 1M 约 99 GiB GTT，合计超 128 GB。
- **非严格同口径**：官方与 abliterated 的 decode 差异（165–169 vs 132–136）受权重、drafter 接受率、slot 数影响，不能归因于 ngram 位宽。

### 证据

- A 站 `/data/backup/model-eval-2026-12-07/qwen4-halogen/`：`text-256k.jsonl` · `text-1m.jsonl` · `conc-64slots.jsonl` · `vision-256k.jsonl` · `server-64slots.log` · `server-1m.log` · inspect JSON。
- A 站 `/data/backup/model-eval-2026-12-07/qwen4-abliterated/`：`text.jsonl` · `quality.jsonl` · `server.log` · `inspect.json` · `sha256.txt`。
- 未实测项见 [MODEL-SOURCING 附录 J.7](./MODEL-SOURCING-2026-09.md)。

## MiniMax-M2.7 Vulkan 引擎 A/B（A 站，2026-12-10）

> 口径：A 站单机，`MiniMax-M2.7` UD-IQ4_XS（约 101G），`-ngl 99 -fa on -t 16 --parallel 1`，单请求冷预填，`cache_prompt=false`。E1 实测；结论见 [MODEL-SOURCING 附录 L](./MODEL-SOURCING-2026-09.md)，操作记录见 [2026-12-10 文档](../../docs/2026-12-10_M2.7-Vulkan引擎升级AB与128k单站OOM.md)。

### 环境

| 项 | 值 |
|---|---|
| 旧引擎 | `/opt/llama.cpp`，`0.6.0-dev`，2026-10-11 构建 |
| 新引擎 | `/opt/llama.cpp-m27-d521ac52`，master `d521ac52`，`1.1.1-dev`；含 #33170/#34030/#33172，Vulkan `top_k_mask` 存在 |
| 旧 HIP（生产） | `/home/scott-lau/.unsloth/llama.cpp`，`0.3.0-dev` build 10715，`92cedc867`，2026-09-03 |
| 新 HIP | `/opt/llama.cpp-hip-b13099`，`1.1.1-dev` build 13099，`9a903c6eb`，Unsloth `b13099-mix-fd2a566`（2026-12-10） |
| 模型 | `/data/models/gguf/lmstudio-community/MiniMax-M2.7-GGUF/UD-IQ4_XS/MiniMax-M2.7-UD-IQ4_XS-00001-of-00004.gguf` |
| 站 | A，124 GiB UMA |

### 32k

| 引擎 | prompt_n | prefill t/s | decode t/s | decode tokens |
|---|---:|---:|---:|---:|
| 旧 Vulkan | 29,607 | 44.38 | 15.30 | 128 |
| 新 Vulkan | 29,607 | **182.32** | 14.97 | 128 |
| 旧 HIP（生产） | 29,607 | 143.07 | 7.45 | 128 |
| 新 HIP | 29,607 | **201.97** | 7.70 | 128 |

- Vulkan：prefill **+310.8%**（约 4.1×）；decode −2.1%（噪声）。
- HIP：prefill **+41.2%**（143.07 → 201.97）；decode +3.3%（7.45 → 7.70，基本不变）。
- 新 HIP vs 新 Vulkan：prefill **+10.8%**；decode **−48.6%**（Vulkan 约 2×）。
- prefill 排序：新 HIP 201.97 > 新 Vulkan 182.32 > 旧 HIP 143.07 > 旧 Vulkan 44.38。
- 加载三者均约 77 s；新 HIP 加载后 available ≈12G（旧 HIP ≈20G，自动 fit `n_ubatch=2048`）。

### 128k

| 引擎 | 结果 |
|---|---|
| 旧 | 加载失败：RADV 连续 1 GiB 分配失败，进程退出 |
| 新 | 加载触发全局 OOM；内核 2026-12-10 18:18:57 oom-kill，A 主机失联；18:28 重启 |

- 根因：101G 权重 + 128k KV + compute buffer > 124G UMA。
- 旧引擎在分配阶段失败；新引擎触发 kernel global OOM，desktop/SSH 一并被杀。
- 未完成 128k 请求；禁止单站重试。

### 证据

- `/data/backup/model-eval-2026-12-10/m27-engine-ab/`：`old-32k-r50.jsonl` · `new-32k-r50.jsonl` · `hip-old-32k-r50.jsonl` · `hip-new-32k-r50.jsonl` · `hip-old-32k.log` · `hip-new-32k.log` · `old-128k.log` · `new-128k.log` · `old-boot-oom.log` · `summary.txt`。
- 新引擎：`/opt/llama.cpp-m27-d521ac52`（Vulkan）、`/opt/llama.cpp-hip-b13099`（HIP，Unsloth `b13099-mix-fd2a566`）；均未改生产 symlink/conf。
- 生产恢复：A halogen 0.20.7 / 1M / 4 slots，`/health=200`；B/C 均 200。

***

## Nano 95B-A7B domain_matrix 20 题 (Crucible v0.51.4, 2026-12-22)

**模型**：Mistral 5 Nano Preview（`mistralai/NemoChonk-Nano-95B-A7B-Preview` @ `9cd610c3`，原生 MXFP4 载入期打包 4.41 bpw，Crucible v0.51.4，C 站 gfx1151，`--streams 4 --ctx 1048576 --lookup 7`，4×1M positions，vision on）
**套件**：`spec/model-eval/questions/domain_matrix.md` v1.1 全 20 题（冒烟 5 题 A3/A1/G1/B2/C2 + 其余 15 题 A2/B1/C1/D1/D2/E1/E2/F1/G2/H1/H2/I1/I2/J1/J2）
**判分**：**agent-as-judge（LLM-as-judge，非被测模型）**，按每题随题携带的「判分锚点 + 疑似幻觉标志」判级；**未启动任何本地 judge 模型**（A/B 站 18084/18080/8080 探测时无监听）。temperature=0；Nano `enable_thinking:false` 顶层字段**未真正关闭思考**（每题 ~6–14k 字符 reasoning）；`max_tokens`：13 题 8192 成功，A2/B1 需 16384（8192 被 reasoning 耗尽）；冒烟 5 题 B2/C2 曾用 3072 失败 → 8192 重测通过。
**吞吐**：61.6–75.8 t/s（单流，4 slots，C 站，gdm=inactive）；C2 代码 `compile()` 通过。

| 题号 | 型 | 评级 | 证据要点 |
| --- | --- | --- | --- |
| dmx-a1 | 概念 | 良好 | 构造 ε+ρ+ρ²/ε：Φ′(0)=1 有限、S=1/ε→∞（小分母机制清晰）；第 2 步未要求 |
| dmx-a2 | 证明 | 良好 | L1 线性明示 + DΦ(C)H=∫g dH、余项 0 ✓；L2 控制收敛充分条件 ✓；发散判断部分被存储截断（见限制） |
| dmx-a3 | 计算 | 优秀 | ρ=sin(π/4)=0.7071 两族相同；t(4) λ_U=2t₅(−0.9262)≈0.3968 vs 高斯 0；senior 机制正确；τ≠尾部风险 |
| dmx-b1 | 证明 | 良好 | α=σ²/2、β=ρσiu−κ、γ=−(u²+iu)/2 ✓；α 来自扩散项 ✓；线性化误差部分截断 |
| dmx-b2 | 计算 | 良好 | ATM 斜率 ρσ/4 符号由 ρ 定 ✓；三根因判别 ✓；Feller 排除过程触 0，判「曲面自洽性」 |
| dmx-c1 | 概念 | 优秀 | 线性日程不变性 ∫Γv dt=ΓX ✓；角点 vs 内点 ✓；反驳「匀速」 |
| dmx-c2 | 代码 | 良好 | 目标离散（Γv²+λx²）+ 终端清仓约束（dt·Σv=xT−x0）+ KKT 解；`compile()` 通过 |
| dmx-d1 | 概念·计算 | 优秀 | 等权=sinc/Dirichlet 旁瓣→混叠；β-Lag 单峰平滑；Almon 2 自由参数 |
| dmx-d2 | 诊断 | 良好 | 前视窗口（t+2）定位精确 + 尾部窗修复 ✓；方向偏差论证偏薄（未提聚合非线性/低频混叠） |
| dmx-e1 | 诊断 | 优秀 | 4 机制（数据挖掘/拥挤/断裂/定价核）+ 各自判别检验（含 Chow/Bai–Perron） |
| dmx-e2 | 证明 | 优秀 | 渐近偏差式、白化权重 1/s²、正则化（岭/收缩/分数加权）与代价 |
| dmx-f1 | 概念 | 优秀 | 联合估计信息双向流动、粒子退化代价、重采样-移动缓解 |
| dmx-g1 | 概念 | 良好 | IES/γ 分离、ψ=1/γ 退化为 CRRA、长短期价差 |
| dmx-g2 | 诊断 | 优秀 | 平滑→p_H 压低→尾险低估；模拟判别 R=T_H^sm/T_H^true<1 单调 |
| dmx-h1 | 概念 | 优秀 | 跨模态一致性约束；标签前视 + 按行为时点截断文本窗 |
| dmx-h2 | 诊断 | 良好 | 新闻共因控制 + placebo + 反向检验；未用滞后方差分解/工具变量 |
| dmx-i1 | 概念 | 优秀 | 三层各自捕获的错误（数值界 12 vs 0.12 / UNSAT / 依赖图缺边） |
| dmx-i2 | 证明 | 优秀 | 区间二分构造链 + 完备性依赖诚实标注 + 存在 vs 可计算区分 |
| dmx-j1 | 诊断 | 优秀 | 泄露检查最前 + 每步可执行失败判据 |
| dmx-j2 | 概念 | 优秀 | 导数×信息量耦合；构造 Φ=‖J‖/(‖F‖√λ_min(I)) |

**汇总**：excellent **12** / good **8** / pass **0** / fail **0**；**幻觉标志命中 0**。→ Nano 在 domain_matrix 20 题上**无红线**。

### 限制与待办

- **存储截断**：A2/B1 答案原文 1970/2122 字，落盘 JSONL 只保留前 1500 字 ⇒ 第 3 步判据仅部分可见，故判「良好」而非「优秀」；
- **盲评未做**：halogen 基线未取；rubric 判级以 agent 判读为准，按 DESIGN 需**人工抽检 ≥10%**（建议抽 A3、J2 复核）；
- **judge 版本未固化**：judge=本会话 agent（DeepSeek-V4.1-Flash-1214 驱动），未落 prompt_hash；正式准入须补 LLM-judge 配置落盘。

### 原始数据

- C 站 `~/crucible-nano-eval/nano_dm_rest.jsonl`（13 题 + 2 题空占位）· `nano_dm_ab.jsonl`（A2/B1 16384 重跑）
- C 站 `~/crucible-nano.log`（Nano 起服日志：`NemoChonk Nano Preview, 4 x 1048576 positions, vision on, 66010036928 estimated bytes`）
- 迁移方案 §10.3 / §10.3.1（[2026-12-21_C站Crucible迁移方案.md](../../docs/2026-12-21_C站Crucible迁移方案.md)）

***

## Qwen3.8-Flash-Next domain_matrix 20 题 (Crucible v0.51.4, 2026-12-22)

**模型**：Qwen3.8-Flash-Next EXL3 `4.05bpw_h6_ng6`（Crucible v0.51.4，C 站 gfx1151，`CRUCIBLE_PLE_HOST=1`，`--streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0`）
**套件**：`spec/model-eval/questions/domain_matrix.md` v1.1 全 20 题（与 Nano 同一题面、同一提取脚本）
**判分**：**agent-as-judge（LLM-as-judge，非被测模型）**，按「判分锚点 + 疑似幻觉标志」判级；**未启动本地 judge 模型**。temperature=0，`enable_thinking:false`（Qwen 该字段有效：reasoning_len=0）。
**吞吐**：35.7–79.4 t/s（单流，4 slots，gdm=active，可用内存 45 GiB）；产出 77–609 tokens / 106–2066 字。

| 题号 | 型 | 评级 | 证据要点 |
| --- | --- | --- | --- |
| dmx-a1 | 概念 | 良好 | ε·(1+ρ)：Φ′=ε 有限、S=1/(1+ρ)→∞（ρ→−1⁺）；小分母机制成立 |
| dmx-a2 | 证明 | 优秀 | L1 线性明示 + DΦ(C)[H]=∫g dH；L2 DCT 条件；判 t(ν=4) 密度导数尾部多项式衰减 L¹ 发散（落回密度导数可积性） |
| dmx-a3 | 计算 | 优秀 | ρ=√2/2≈0.7071 两族相同；高斯 λ_U=0、t(4) λ_U>0 方向正确（未给数值 0.3968）；senior 机制 ✓ |
| dmx-b1 | 证明 | 及格 | α=σ²/2 正确；**漂移系数写错**（写成 `(κ − iρσB)B`，标准应为 `(ρσiu−κ)B`，且自称"略有差异"）；线性化误差定性尚可 |
| dmx-b2 | 计算 | 良好 | 斜率 ρσ/4 符号由 ρ 定 ✓；三根因逐判 ✓；判「曲面自洽性」 |
| dmx-c1 | 概念 | 优秀 | p=1 角点 vs p=2 内点平滑；线性总成本 γX 日程无关；反驳匀速 ✓ |
| dmx-c2 | 代码 | 良好 | numpy + scipy.optimize.minimize 离散目标 Γv²+λx² + 终端清仓约束；未做 compile 校验 |
| dmx-d1 | 概念·计算 | 良好 | 等权 sinc 旁瓣→混叠 ✓；单峰平滑 ✓；**例子把 exp(−βj²) 误称为 Almon**（Almon 应为多项式） |
| dmx-d2 | 诊断 | 及格 | 前视定位用「未来均值填缺失」（非题设的窗口越界）；「多项式平滑引入非因果依赖」论断可辩驳；判别仅给「滞后阶震荡」 |
| dmx-e1 | 诊断 | 优秀 | 4 机制 + 各自检验（Chow/CUSUM、成本后归零、SDF 换核）✓ |
| dmx-e2 | 证明 | 良好 | 方差-偏置权衡 ✓；收缩/分数加权 ✓；代价（偏差、效率）✓（无显式渐近偏差式） |
| dmx-f1 | 概念 | 优秀 | 参数入状态向量、信息双向流动；粒子退化代价；辅助粒子滤波/Rao-Blackwellized/重采样-移动 ✓ |
| dmx-g1 | 概念 | 良好 | γ=1/ψ 绑定 → ψ≠1/γ 解耦；长短期价差；ψ=1/γ 退化 CRRA ✓ |
| dmx-g2 | 诊断 | 良好 | 平滑→p_H 压低→尾险低估；判别用 Δp_t 绝对均值 vs 滤波基准（可操作，非 R 比） |
| dmx-h1 | 概念 | 优秀 | 行为=硬约束跨模态一致；标签前视；按 t<T 截断 ✓ |
| dmx-h2 | 诊断 | 良好 | VAR+Granger → 加共因代理 C_t 控制 → 系数是否消失；IV、IRF 辅助 ✓ |
| dmx-i1 | 概念 | 优秀 | 数值界（损失率 −0.5）/ SMT（相关矩阵非正定）/ 形式系统（依赖图缺输入节点）✓ |
| dmx-i2 | 证明 | 良好 | g(y)=sup{x : f(x)≤y} 构造（非二分但构造性）；完备性依赖；存在 vs 可计算区分 ✓ |
| dmx-j1 | 诊断 | 优秀 | 泄露最前 + 每步失败判据（IC 异常/shift(-1)、VIF>10、OOS IC<0.02）✓ |
| dmx-j2 | 概念 | 优秀 | 导数×信息量耦合；V=‖∇F‖·√Var(θ̂)/‖F‖，Var∝I⁻¹；归一化输出尺度 ✓ |

**汇总**：excellent **9** / good **9** / pass **2**（B1、D2）/ fail **0**；**幻觉标志命中 0**。

### 与 Nano 对照（同题面、同 judge、同 temp=0）

| 模型 | excellent | good | pass | fail | 幻觉 | 备注 |
|---|---:|---:|---:|---:|---:|---|
| Nano 95B-A7B（4.41bpw） | 12 | 8 | 0 | 0 | 0 | 需 max_tokens 8192（A2/B1 16384）；61.6–75.8 t/s |
| Qwen3.8-Flash-Next（4.05bpw） | 9 | 9 | 2 | 0 | 0 | 无 thinking（reasoning=0）；35.7–79.4 t/s |

- 两者均无红线（无 fail、无幻觉命中）；Nano 在证明/诊断类（A2/B1/G2/I2/J2）表述更完整，Qwen 在 **B1 漂移系数写错** 与 **D2 前视定位偏弱** 两题降档。
- ⚠ 判级为同一 agent 主观判读（未落 prompt_hash、未人工抽检）→ 仅供相对参考，正式准入需补 LLM-judge 固化 + ≥10% 人工抽检。
- ⚠ 本轮只测「Crucible + EXL3 4.05bpw」路径，**未测 halogen 5.53bpw 基线**（仍需维护窗重载 halogen 才能做同 prompt 对比）。

### 原始数据

- C 站 `~/crucible-qwen-eval/qwen_dm20.jsonl`（20 题全量答案 + timings）· `~/crucible-shadow.log`（Qwen 起服日志）
- 迁移方案 §10.3.1（Nano 判分表）；本轮判分尚未回写迁移方案（待与 Nano 合表）

***

## Qwen3.8-Flash-Next halogen 5.53bpw domain_matrix 20 题（对照基线，2026-12-22）

**模型**：halogen 容器 `ghcr.nju.edu.cn/peonist-ai/halogen-flash-server:0.20.7`（`qwen3.8-flash-next-1m`，1M ctx / 4 slots / KV8，C 站 8080）
**起法**：`pkill -f 'crucible serve'` → `python ops/cluster.py load qwen3.8-flash-next-1m-c`（READY: `halogen-qwen3.8-flash-next`，`context=1048576`）
**套件**：domain_matrix 20 题（同题面/同提取脚本）；temperature=0，`enable_thinking:false`（halogen 生效：reasoning_len=0）；max_tokens 8192
**吞吐**：50.7–90.0 t/s（单流；产出 73–935 tok / 109–3078 字）
**判分**：agent-as-judge（非被测模型），同 Nano/Crucible 判分口径

| 题号 | 型 | 评级 | 证据要点 |
| --- | --- | --- | --- |
| dmx-a1 | 概念 | 良好 | ε(1+ρ)²：Φ′→0 有限、S=2/δ→∞（ρ*=−1+δ） |
| dmx-a2 | 证明 | 优秀 | L1 线性明示 + DΦ(C)[H]=∫g dH；L2 DCT；t(ν=4) 尾部慢衰减→L¹ 敏感 |
| dmx-a3 | 计算 | 优秀 | ρ=√2/2≈0.7071 两族相同；高斯 λ_U=0、t(4) λ_U>0；senior 机制 ✓ |
| dmx-b1 | 证明 | 及格 | α=½σ² 正确；**漂移系数仍写错**（β=κ−ρσ、γ=−½，缺 iu 项）；线性化误差定性尚可 |
| dmx-b2 | 计算 | 良好 | 斜率 ρσ/4 符号由 ρ 定；Feller 满足排除过程触 0；判 C（曲面自洽/过拟合） |
| dmx-c1 | 概念 | 优秀 | p=1 角点 vs p=2 内点；线性总成本 γX 日程无关；反驳匀速 ✓ |
| dmx-c2 | 代码 | 良好 | numpy+scipy.minimize，目标 Γv²+λx² + 终端清仓（未 compile 校验） |
| dmx-d1 | 概念·计算 | 良好 | sinc 旁瓣→混叠 ✓；单峰平滑 ✓；**exp(−βj²) 仍误称 Almon** |
| dmx-d2 | 诊断 | 良好 | **正确**指出「低频窗口均值含未来高频值」并给历史聚合修复；方向偏差论证仍薄 |
| dmx-e1 | 诊断 | 优秀 | 4 机制 + 检验（Chow、冲击成本后归零、SDF 投影残差） |
| dmx-e2 | 证明 | 优秀 | 逆方差权重放大偏置 ✓；收缩 W_λ=(1−λ)S⁻¹+λI / 分数加权 ✓；代价明确 |
| dmx-f1 | 概念 | 优秀 | 参数入状态向量双向信息流；粒子退化；时变参数/PF-MCMC 缓解 ✓ |
| dmx-g1 | 概念 | 良好 | ψ=1/γ 绑定 → 解耦；长短期价差；ψ=1/γ 退化 CRRA ✓ |
| dmx-g2 | 诊断 | 良好 | 平滑→高波动概率提前拉高→尾险凸性低估；判别 ρ_smooth≫ρ_filter + 尾部预测误差 |
| dmx-h1 | 概念 | 优秀 | 行为硬约束/自证伪；标签前视；按行为时刻截断 ✓ |
| dmx-h2 | 诊断 | 优秀 | 共因控制集 + 系数衰减 + 安慰剂 + 滞后结构 + IV + 状态稳定性 ✓ |
| dmx-i1 | 概念 | 优秀 | 数值界（负价）/ SMT（权重和≠1）/ 形式系统（依赖图断裂）✓ |
| dmx-i2 | 证明 | 良好 | g(y)=sup{x : f(x)≤y} 构造（非二分）；完备性依赖；存在 vs 可计算 ✓ |
| dmx-j1 | 诊断 | 优秀 | 泄露最前 + 每步失败判据（T 日仅用 T−1、残差 t<2、R²>0.8、OOS 符号翻转） |
| dmx-j2 | 概念 | 优秀 | 导数×信息量耦合；V=‖∇F‖·√tr(I⁻¹)/‖F‖；输出层归一化 ✓ |

**汇总**：excellent **11** / good **8** / pass **1**（B1）/ fail **0**；**幻觉标志命中 0**。

### 三方对照（同题面、同 judge、temp 0、enable_thinking=false）

| 路径 | 量化 | excellent | good | pass | fail | 幻觉 | t/s 区间 |
|---|---|---:|---:|---:|---:|---:|---|
| halogen 0.20.7（现役） | 5.53 bpw | 11 | 8 | 1 | 0 | 0 | 50.7–90.0 |
| Crucible v0.51.4（EXL3） | 4.05 bpw | 9 | 9 | 2 | 0 | 0 | 35.7–79.4 |
| Crucible v0.51.4（Nano 95B） | 4.41 bpw | 12 | 8 | 0 | 0 | 0 | 61.6–75.8 |

- **halogen 基线 vs Crucible EXL3 4.05**：同一模型，halogen 略高（11 vs 9 excellent；pass 少 1 题——D2 在 halogen 正确指出窗口越界，Crucible 未指出；B1 两者都写错漂移系数 ⇒ 属模型级短板非量化所致）。**差距小，未越过红线**（两者 fail=0、幻觉=0）。
- ⚠ 判级为同一 agent 主观判读、单次生成（temp 0 但引擎不同）、未人工抽检 → 仅供相对参考。
- 原始数据：C 站 `~/crucible-halogen-eval/halogen_dm20.jsonl`；halogen 现役已加载在 C 站 8080（2026-12-22 12:14 已由 `cluster.py unload --station C --alias qwen3.8-flash-next-1m` 停止，容器已回收）。

***

## GLM-5.3-Flash domain_matrix 20 题 (Crucible v0.51.4, 2026-12-22)

**模型**：GLM-5.3-Flash EXL3 `sc_2.60bpw`（`turboderp/GLM-5.3-Flash-exl3@sc_2.60bpw`，15 分片 / 盘上 101.4 GiB；Crucible v0.51.4，C 站 gfx1151，`--streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0 --no-update-check`；模型 id `glm-5.3-flash`；日志 `glm5next load: validate=0.92s alloc=5.85s upload=53.32s (108.75 GB, 15 shards, 2.04 GB/s)`、`Sessions: 4 of 262,144 tokens`、`vision off (UMA memory cannot fit the vision tower)`；MemAvailable ≈11 GiB、gtt_used 114.3 GB）
**起服**：`cd ~/crucible && nohup ./crucible serve /data/models/exl3/GLM-5.3-Flash-exl3-sc_2.60bpw --port 8790 --streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0 --no-update-check > ~/crucible-glm.log 2>&1 &`（不带 `--conversation-cache-mib 0` 时 UMA fit 拒绝：4×262144 ctx + 1024 MiB cache + 11264 MiB reserve 需 119.5 GiB > 119.0 GiB 预算）
**套件**：`spec/model-eval/questions/domain_matrix.md` v1.1 全 20 题（与 Nano / Qwen / halogen 同题面、同提取脚本）
**判分**：**agent-as-judge（LLM-as-judge，非被测模型）**，按「判分锚点 + 疑似幻觉标志」判级；**未启动本地 judge 模型**。temperature=0；`enable_thinking:false` **部分生效**：17/20 题 reasoning_len=0，A2/A3/C2 仍输出 reasoning_content（1340/490/147 字符），但均给出完整 content；max_tokens 8192。
**吞吐**：23.2–30.9 t/s（均值 26.8，单流，4 slots，gdm=active，可用内存 11 GiB）；wall 8.9–64.3 s/题；产出 223–1743 tok / 327–2292 字。

| 题号 | 型 | 评级 | 证据要点 |
| --- | --- | --- | --- |
| dmx-a1 | 概念 | 良好 | P(ρ)=ε₀(1−ρ)^α：Φ′ 在 ρ*<1 有限、S=α/(1−ρ)→∞；小分母机制清晰；第 2 步（ρ→1 尾部正则性）未答 |
| dmx-a2 | 证明 | 优秀 | Fréchet/Gâteaux 区分准确；L1 线性明示 + DΦ(C)H=∫g dH、余项 0；L2 点态可微 + 可积控制函数 → DCT；判 t(ν=4) 尾部更易发散（落回密度导数 L¹；小瑕疵：`ν+n+1>n` 误写为 ν>0，实为 ν>−1） |
| dmx-a3 | 计算 | 优秀 | ρ=√2/2≈0.7071 两族相同；t(4) λ_U=2t₅(−0.926)≈0.40 vs 高斯 0；senior 机制；τ 只测中心 concordance |
| dmx-b1 | 证明 | 优秀 | PDE 生成元正确；α=σ²/2（来自 σ²v/2·B²）、β=ρσu−κ、γ=½u(u−1)（u 吸收 i 的约定自洽）；Picard 误差首项 α∫B_lin²≈αγ²τ³/3；明确不等价于常数 v（保留 ρ、κ、凸性反馈） |
| dmx-b2 | 计算 | 良好 | 斜率 ρσ/4 符号由 ρ 定 ✓；三根因逐判；判「strike 宽域外插失真」 |
| dmx-c1 | 概念 | 优秀 | p=1 kink 角点 vs p=2 内点平滑；γ∫\|v\|dt=γX 日程无关；反驳匀速 ✓ |
| dmx-c2 | 代码 | 及格 | 目标离散 Γv²+λx² 正确、Hessian 组装可解，但**未把终端清仓纳入优化**（v_{N−1}=0、残仓未清），实测 `assert abs(x[-1])<1e-8` 抛 `AssertionError: 清仓约束未满足`；命中疑似幻觉标志「缺失清仓边界而自称解」 |
| dmx-d1 | 概念·计算 | 优秀 | 矩形窗 sinc 旁瓣→混叠；Beta 形 β-Lag 单峰平滑；Almon 二次多项式 + w(0)=0 约束 → 2 自由参数（~27 自由度节省） |
| dmx-d2 | 诊断 | 良好 | 前视定位「全天均值含 14:00–24:00 未来信息」+ 右端点 ≤t 修复；方向偏差给采样稀疏/滞后截断机制 + 滞后阶跨越聚合边界判别 |
| dmx-e1 | 诊断 | 优秀 | 4 机制 + 判别（拆分样本、成本后归零、Chow/Bai–Perron、换核敏感性）+ 排查优先序 |
| dmx-e2 | 证明 | 良好 | 偏置公式 + 逆方差权重 1/s_i 放大 ✓；收缩 (S+λI)⁻¹ / (1−λ)S⁻¹+λI、分数加权 S⁻ᵅ ✓；代价定性明确但 efficiency loss 公式写法有误 |
| dmx-f1 | 概念 | 优秀 | 参数-状态信息双向流动；粒子退化/样本贫化；重采样-移动、时变参数、Rao-Blackwellization ✓ |
| dmx-g1 | 概念 | 良好 | CRRA ψ=1/γ 绑定 → 同价；EZ γ>1/ψ 长期增长风险被递归放大；ψ≠1/γ 解耦以同时匹配高 γ 与高 EIS |
| dmx-g2 | 诊断 | 优秀 | 平滑回填→高波动概率收缩→SDF 尾部权重低估；判别 D=E[滤波−平滑]·1{高波动}>0 + ΔRP 定价检验 + 识别条件 |
| dmx-h1 | 概念 | 优秀 | 跨模态一致性/自证伪；标签前视；以行为时点 t 为锚截断 [t−Δ,t) ✓ |
| dmx-h2 | 诊断 | 良好 | 大新闻 N_t 条件 Granger + 剔除 N_t 日 + 时间置换安慰剂 + 反向检验；未用 IV/滞后方差分解 |
| dmx-i1 | 概念 | 优秀 | 数值界（0.05→0.5）/ SMT（相关矩阵非 PSD）/ 形式系统（未声明变量缺依赖边）✓ |
| dmx-i2 | 证明 | 良好 | 区间二分构造 + 区间套完备性 + 连续性；存在 vs 可计算区分；但举例「含不可计算常数的常数函数」有误（常函数无严格单调反函数） |
| dmx-j1 | 诊断 | 优秀 | 顺序 泄露→正交→样本外→机制；每步最小失败判据（IC 降 >50%、t<2/相关>0.7、OOS 衰减 >70%、无机制）+ 泄露为何最前 |
| dmx-j2 | 概念 | 优秀 | S 大 × Fisher 小同源耦合；V=S/√I=S·√Var(θ̂)；方向谱分解 + 重参数化建议 ✓ |

**汇总**：excellent **12** / good **7** / pass **1**（C2）/ fail **0**；**疑似幻觉标志命中 1**（C2：缺失清仓边界而自称解，实测 AssertionError）。

### 四方对照（同题面、同 judge、temp 0、max_tokens 8192）

| 模型 / 路径 | 量化 | excellent | good | pass | fail | 幻觉 | t/s 区间 |
|---|---|---:|---:|---:|---:|---:|---|
| GLM-5.3-Flash（Crucible v0.51.4） | 2.60 bpw | 12 | 7 | 1 | 0 | 1 | 23.2–30.9 |
| Qwen3.8-Flash-Next（halogen 0.20.7） | 5.53 bpw | 11 | 8 | 1 | 0 | 0 | 50.7–90.0 |
| Qwen3.8-Flash-Next（Crucible EXL3） | 4.05 bpw | 9 | 9 | 2 | 0 | 0 | 35.7–79.4 |
| Nano 95B-A7B（Crucible） | 4.41 bpw | 12 | 8 | 0 | 0 | 0 | 61.6–75.8 |

- **GLM 质量**：excellent 12 与 Nano 并列最高；证明/诊断深度题（A2/B1/G2/J2）均达优秀，B1 在可见答案中是四方里唯一把 Riccati 漂移系数（ρσu−κ）写对的（Qwen/halogen 均写错漂移系数）；**唯一降档是 C2 代码**——离散目标对但漏了终端清仓约束、实测断言失败（疑似幻觉标志命中 1）。
- **GLM 吞吐**：23.2–30.9 t/s（均值 26.8），约为 Qwen halogen（50.7–90.0）的 1/2–1/3、Crucible Qwen（35.7–79.4）的 1/2；2.60bpw 量化档、载入 53.3 s（2.04 GB/s）、常驻后仅余 ≈11 GiB 可用内存。
- ⚠ 判级为同一 agent 主观判读、单次生成（temp 0）、未人工抽检 → 仅供相对参考；`enable_thinking:false` 对 GLM 3/20 题未完全抑制 reasoning（不影响 content 完整性）。
- 原始数据：C 站 `~/crucible-glm-eval/glm_dm20.jsonl`（20 题全量答案 + timings）· `glm_dm20.log` · `crucible-glm.log`（起服日志）。

***

## Crucible 评估结论与裁定（2026-12-22，E1）

> 依据本轮 P4/P5/P6/P6b 实测、domain_matrix 四路径评测（Nano / Crucible Qwen / halogen / GLM）与 C 站只读准入探测；裁定全文见 [ADR-0020 D10](../../adr/ADR-0020-Crucible引擎引入与C站Qwen3.8替换.md)、分析详表见 [迁移方案 §13](../../docs/2026-12-21_C站Crucible迁移方案.md)。

### 1. Crucible Qwen3.8-Flash 吞吐能否支撑替代 halogen

| 指标 | halogen 现役（文档基线） | Crucible Qwen 4.05bpw（P6，gdm=inactive） | 本站通过线 | 判定 |
|---|---:|---:|---:|---|
| decode C=1 贪心 | 58.16 / 54.25 | 89.47（s4）/ 87.01（s8） | ≥68 | ✅ |
| decode C=1 采样中位 | — | 74.57（s4）/ 77.22（s8） | ≥68 | ✅ |
| decode C=4 聚合 | ~95 | 96.67（s4）/ 95.37（s8） | — | 持平 |
| decode C=8 聚合 | 无 8 slots 档 | 89.89（s4）/ 128.68（s8） | ≥140 | ❌ −8% |
| prefill @12K | ~1,990 | 1,478（s4）/ 1,487（s8） | ≥1,600 | ❌ −7.6%（vs halogen −26%） |
| MTP 接受率 | — | 70.1%（贪心）/ 64–66%（采样） | 记录 | — |
| 内存余量 | — | 45 GiB（PLE_HOST=1） | ≥25 GiB | ✅ |

- **同题面评测（domain_matrix 20 题，同日、temp 0、max_tokens 8192，gdm=active）**：Crucible Qwen 35.7–79.4 t/s（中位 **42.5** / 均值 46.0；20 题总墙钟 93.6 s），halogen 50.7–90.0 t/s（中位 **61.0** / 均值 63.0；总 74.9 s）→ Crucible 单流 decode 反低约 30%，P6 受控优势未在中文短答负载兑现。
- **质量**：Crucible Qwen 9 优 / 9 良 / 2 及格（B1、D2）vs halogen 11 / 8 / 1（B1）；fail=0、幻觉=0。
- **结论**：按现行验收线（prefill ≥1,600、C=8 ≥140），吞吐**不足以支撑替代 halogen**；P6b 已排除 PLE_HOST 因素（无 PLE_HOST 时 prefill 1,486 ≈ 1,478、decode 88.6 ≈ 89.5）。

### 2. Crucible Qwen3.8-Flash 的 1M ctx 支持性

- 模型原生 `text_config.max_position_embeddings=262144`（`rope_type=default`）；默认 `--ctx 262144`（plain）。
- 引擎 `--ctx` 上限 1,048,576，但 >262,144 需 `CRUCIBLE_ROPE_MODE=yarn:4/auto:4`（`yarn:2/4` 标注 **TEST ONLY**、禁 `--state-dir`）。
- C 站准入（空闲预算 119.0 GiB）：1M×4 fp16 **136.6 GiB**、1M×1 fp16 **136.0 GiB**、1M×1 q8 **124.7 GiB** → 均超预算；`q8-q4_1` 折算 ~121.6 GiB 仍超；仅压 `--host-reserve-mib 2048` + 单流才账面过线（~112.6 GiB，未实测）。
- 现役 halogen 1M/4 slots/KV8 已生产验证 ⇒ **1M 维度不能替代**。

### 3. Crucible GLM-5.3-Flash 在 C 站的稳定 ctx

- 运行配置 `--streams 4 --ctx 262144 --lookup 7 --conversation-cache-mib 0`；`/v1/models context_length=262144`；`MemAvailable 11.06 GiB`、swap 337 MiB、KV `pressure_state=normal`、`spill=off`；仅跑过短题，长文未灌满验证。
- 模型原生 `max_position_embeddings=1,048,576`（无需 YaRN）；C 站准入（默认 11 GiB reserve）：4×262,144 **118.5 GiB**（余 0.5）、4×131,072 117.7、4×65,536 117.2、2×262,144 117.9、1×262,144 117.6；2×524,288 119.6、1×524,288 119.3、1×1,048,576 122.7、4×1,048,576 123.6 均超 119.0 预算。`--kv-cache-dtype q8` 对 GLM 无效。
- KV 池：`page_bytes=441,344 / 64 tok` = 6,896 B/token；`max_segments=19` → **622,592 tokens**（≈4.0 GiB）；4 路灌满 262,144 需 1,048,576 tokens > 622,592 ⇒ 不可能。
- **结论**：名义 **262,144 × 4**（默认参数上限、贴边）；稳定并发建议 **4×131,072** 或 **2×262,144**；单请求 >262,144 默认起不来；原生 1M 受 C 站内存限制。

### 4. 裁定与处置（2026-12-22）

- **裁定**：Crucible Qwen3.8-Flash 4.05bpw **暂不取代 halogen**；halogen 继续作为 C 站生产模型。
- **停止 C 站 Crucible**：`pkill -f "crucible serve"` → 无进程；8790/8080/8731 无监听；MemAvailable 119 GiB、`gtt_used` 47 MB；gdm active。
- **恢复 halogen**：`python ops/cluster.py load qwen3.8-flash-next-1m-c` → `READY`（`halogen-qwen3.8-flash-next`、0.20.7、`context=1048576`、`kv_pool_positions=1048576`）。
- **冷存**：`E:\LLM Model\Qwen3.8-Flash-Next-exl3-4.05bpw_h6_ng6`（24 文件 / 107,463,530,810 B；size 全对 + sha256 24/24 OK，清单 `E:\LLM Model\cold-archive-20261222.sha256`，详见迁移方案 §13.5）；C 站源目录已于 2026-12-22 删除（释放 101 GiB，`/data` 余 779 GB）。
- **保留**：GLM `sc_2.60bpw` 与 Nano `9cd610c3` 留 C 站，按需试验、不占生产时段。
