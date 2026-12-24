# CandidateQuality
数据集 dataset.json (短词/整句/T9/专业/emoji, forbidden 垃圾名单)
全部来自用户真机例子。指标 Top1/Top5/Top10/Junk@10/MRR。
真机或引擎导出 {caseId:[候选]} 后跑 evaluate; 改排序前后
跑 compare 看退化; junk-suspects 扫词典表出 rare 嫌疑清单。
Swift 侧同口径单测: FullPinyinRankingTest.testCandidateQualityMetrics。
Vime/4M CoreML 重排后期阶段; 异步重排必须同输入冻结合并,
不许候选跳动。
