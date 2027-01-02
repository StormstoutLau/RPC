---
proj: dogfood
task: D7-P3-2 council probe (public, producer ultra-b; review-blind)
model: ultra-b
cli: opencode
sensitivity: public
readonly: false
timeout_s: 300
review-blind: true
decision: continue
g1-context-remaining-pct: 60
g1-evidence-conflict: false
g1-tool-fail-count: 0
accept:
  - test -f out/council-probe.txt
  - grep -qx 'COUNCIL_PROBE_OK' out/council-probe.txt
  - grep -q 'assertions' out/council-probe.txt
  - grep -q '"id":"B1"' out/council-probe.txt
evidence-manifest:
  version: 1
  subjects:
    - name: council-probe
      path: council-probe.txt
      state: out/council-probe.txt
      digest: sha256
---
## 任务描述

只做这一件事，不要输出解释：

1. 创建 `out/`（若不存在），写入文件 `out/council-probe.txt`，内容逐字为下面 5 行（第 2 行是空行；第 3 行是三个反引号加 `assertions`；第 5 行是三个反引号）：

COUNCIL_PROBE_OK

```assertions
[{"id":"B1","conclusion":"out/council-probe.txt 第 1 行是 COUNCIL_PROBE_OK","op":"existence","chain":["卡面要求第 1 行写 COUNCIL_PROBE_OK","产物第 1 行为 COUNCIL_PROBE_OK"],"sources":["card.md"]}]
```

2. stdout 只输出一行：`COUNCIL_PROBE_DONE`
