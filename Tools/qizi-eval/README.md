# qizi-eval：真实九键逐键自动化评估闭环与 CI 回归门禁

`Tools/qizi-eval/` 是栖字输入法（Wave 1 / PR-4）建立的**真实解码引擎逐键评估闭环**，彻底取代旧 `Tools/candidate-quality/` 的“无引擎查表模拟”。

- **当前引擎（Wave 1 过渡期）**：原生 Linux 编译的 `librime` **`v0.5.6-octagram`**（完整包含 `LibrimeKit` 全部补丁、`octagram-step3/step4`、`hamster-chat-zh-hans.gram`、`t9.schema.yaml` 与当前仓库词库）。
- **Wave 2 无缝切换**：所有引擎调用统一收敛在 [`adapters/base.py`](adapters/base.py) 的 `EngineAdapter` 抽象接口下，Wave 2 上线 `QiziT9Core` 只需实现 `QiziT9CoreAdapter` 并注册到 `adapters/__init__.py`，无需改动仿真器、指标或门禁代码。

---

## 目录结构

```text
Tools/qizi-eval/
├── build_librime_linux.sh     # 在 Linux 编译 librime v0.5.6-octagram + qizi_rime_bridge 并预部署 t9 方案
├── cpp/
│   └── qizi_rime_bridge.cc    # 直连 librime C API 的持久化 JSONL 桥接进程（C++ 微秒级计时）
├── adapters/
│   ├── __init__.py            # EngineAdapter 工厂注册表（librime / 预留 qizi-t9-core）
│   ├── base.py                # 统一 EngineAdapter 接口定义
│   └── librime_adapter.py     # librime v0.5.6-octagram 适配器（独立 userdb 隔离）
├── generate_corpus.py         # 2,000 例黄金语料确定性生成器与多音字/Rime 词典强校验器
├── corpus_v1.jsonl            # 冻结 2,000 例分层黄金语料（A:200 / B:500 / C:600 / D:300 / E:200 / F:200）
├── simulator.py               # 策略 1（整句直打）+ 策略 2（贪心分段选词）+ F 组状态机脚本执行器
├── metrics.py                 # 10 项核心指标 + Junk+Dup@5 + 5 类失败归因 + 回归门禁比对器
├── qizi_eval.py               # CLI 主入口（run / compare --gate）
├── baseline_v0.json           # v0.5.6-octagram 首份 2,000 例全量基线 JSON
├── baseline_v0_report.md      # v0.5.6-octagram 首份可读基线成绩单
└── README.md
```

---

## 分层黄金语料库（`corpus_v1.jsonl`，冻结 2,000 例）

| 分组 | 例数 | 覆盖内容 |
|---|---:|---|
| **A. 短码高频** | 200 | 1–2 键高歧义码（单键 `2`–`9` + `96`/`22`/`33`/`53`/`74`/`64`/`42`/`94` 等高频单字与二字简拼） |
| **B. 日常双字/三字词** | 500 | 口语 / 职场 / 生活 / 数码 4 领域各 125 例（人工精选真实高频词，非按词库权重采样） |
| **C. 日常中短整句** | 600 | 4–8 字真实聊天口语句 |
| **D. 长对话整句** | 300 | 含 5 个历史回归锚点（`脑子里全是你`、`我在挑外卖中`、`分别什么时候`、`都是湿的好不好`、`现在我试一下卡不卡`）+ 295 句 9–18 字对话长句 |
| **E. 容错与模糊音** | 200 | 邻键误触 (50)、漏打 1 键 (40)、多打 1 键 (40)、平翘舌模糊 (35)、前后鼻音/n-l/f-h 模糊 (35) |
| **F. 交互状态机脚本** | 200 | 选前段保尾段 (40)、选前段退格撤销 (35)、连续锁 2 段退格不复活 (35)、中英/数字混合前段选词 (30)、上屏后退格原子撤销学习 (30)、重输全清空 (30) |

---

## 评估策略与 10 项核心指标

1. **策略 1（整句直打）**：逐键喂入数字串，记录每键 Top-20 候选与原生 C++ 解码耗时（μs），统计终帧 `Top-1`、`Top-3`、`Top-5`、`MRR`、`首选完整句命中率`（≥4 字句）、`Recall@20`、`Junk+Dup@5`（垃圾率 + 共享 ≥60% 前缀且编辑距离 ≤1 的近似重复率）及 `P50/P95/P99/Max` 单键延迟。
2. **策略 2（贪心分段选词仿真）**：模拟人类首屏（Top-5）直选、前段最长前缀分段选词、翻页（每页 5 词）与重输/修改恢复，统计 `平均选词次数` 与 `平均翻页与修改次数`。
3. **F 组交互状态机**：严格按目标 UX 不变量逐条执行，**如实记录当前基线通过率**（绝不伪造通过）。
4. **5 类自动失败归因**：
   - `RECALL_MISS_DICT`：目标不在词典表内；
   - `RECALL_MISS_BEAM`：词在词典内但未进入 Top-20（Beam 剪枝或无容错召回）；
   - `RANK_INVERSION_LM`：目标在 Top-2..20，被 LM/词频排序压制；
   - `DUPLICATE_FLOOD`：首屏被近似重复变体占槽；
   - `STATE_MACHINE_BUG`：F 组状态机断言失败。

---

## 本地运行与 CI 门禁命令

```bash
# 1. 构建 Linux 原生 librime v0.5.6-octagram + 部署 t9 方案与 .gram（默认缓存于 .tmp/qizi-eval-env）
bash Tools/qizi-eval/build_librime_linux.sh

# 2. 运行全量 2,000 例评估
python3 Tools/qizi-eval/qizi_eval.py run \
  --corpus Tools/qizi-eval/corpus_v1.jsonl \
  --output /tmp/qizi_current.json \
  --report /tmp/qizi_current_report.md

# 3. 与基线对比并执行回归门禁（SevereBroke > 0 或净 ΔMRR < 0 返回非零退出码）
python3 Tools/qizi-eval/qizi_eval.py compare \
  --baseline Tools/qizi-eval/baseline_v0.json \
  --current /tmp/qizi_current.json \
  --diff-report /tmp/report_diff.md \
  --gate
```
