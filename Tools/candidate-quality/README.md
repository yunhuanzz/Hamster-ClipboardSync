# CandidateQuality

顺序铁律: 先建评测工具并冻结数据集 → 跑 baseline (未分级)
→ 再做分级干预 → 同一工具、同一数据集复跑。工具是评测,
分级是干预, 两者不混。

## 文件

- `candidate_quality.py` 评测工具 (gen-dataset / eval):
  exact 全拼池 + T9 数字池的 dict-layer 模拟, 指标
  Top1/5/10、Junk@3/5/10、MRR、forbidden 违规。
  **不是 librime**: 无句子 LM/学习/简拼, 测词典层召回
  与垃圾尾巴; 真机数字看 App 内「候选质量」页。
- `dataset.jsonl` 1000 例冻结数据集 (seed=20261224):
  短词 exact 300 / 长句代理 300 / T9 200 / 专业词 100 /
  歧义 forbidden 100。App 内嵌版在
  `Packages/HamsteriOS/Sources/Resources/candidate_quality_dataset.json`
  (exact 拼音已转九键数字串, 真机以 t9 原始候选评测)。
- `dataset.json` 21 例手写真机例子 (短词/整句/T9/专业/
  emoji + forbidden), 保留作回归种子, 不再是内嵌集。
- `tier_dicts.py` 词库全量分级生成器: A 正常 / B 降权 /
  C exact-only 沉底 / D 默认抑制。运行时只带 C/D hash
  表 + 碰撞例外 (Packages/HamsterKeyboardKit/Sources/
  Resources/tier_*.txt, 2.76MB); B 表 1.4MB 不带,
  B 词按正常权重排。格式见 `tier_format.md`。
- `dict-tier-report-20261224.md` 本轮报告: baseline →
  分级 → after 全数字与诚实标注 (dict-layer 模拟,
  非 librime; Junk 改善部分构造性)。
- Swift 侧同口径单测: FullPinyinRankingTest.testCandidateQualityMetrics。

## 读数要点 (2026-12-24)

总体 baseline→tiered: Top1/5/10/MRR 零变化 (无回归),
Junk@3 0.009→0.004, Junk@10 0.136→0.115,
forbidden hits 45→38。C 沉底只在同一 exact 程度内
比较, 不沉到前缀/部分候选之下 (prefix 池长句略降的
教训); 真机 librime 效果以 App 内评测页为准。
