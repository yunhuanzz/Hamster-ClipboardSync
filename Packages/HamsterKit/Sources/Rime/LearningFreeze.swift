//
//  LearningFreeze.swift
//  HamsterKit
//
//  双端一致性测试记录器 (临时功能) 的学习冻结开关。
//  用户确认口径: 开记录自动冻结学习写入 (已有记忆照常
//  参与排序, 只是不新增记忆/不更新频次), 关记录自动
//  恢复, 学习设置本身不动、已有记忆不丢。
//
//  冻结覆盖的写入路径 (ARCHITECTURE §9.3 全清单, 每处
//  入口首行 guard LearningFreeze.isFrozen):
//   1. 引擎 userdb: RimeContext.startNow 临时副本目录 +
//      flushUserDictionary 短路 (见 RimeContext)
//   2. LearnedWordJournal.record / undo
//   3. AssociationStore.recordLearnedPair
//   4. ContextFreqStore.learn / delete / undoLast
//   5. SessionRecency.recordSessionRecency
//   6. PersonalDictionaryStore.saveOverlays
//   7. RimeContext.forgetCandidateAt / pin / unpin
//   8. TouchBiasStore.record
//   9. InputStatisticsStore 全部 record 入口
//  10. CustomPhraseStore / 常用语: 用户显式编辑, 不冻
//  读取路径 (loadOverlays / learnedExemptWords /
//  applyLearnedSelectionBoost / AssociationStore.suggestions /
//  ContextFreqStore 查询) 全部不动。
//
//  开关本体存共享 defaults (设置 App 写、键盘进程读),
//  默认关。isFrozen 每次读 defaults: 写入路径都在
//  上屏/点选频率, 不在每键热路径 (TouchBias 除外,
//  它本就先读 typoCorrectionEnabled 同款 defaults)。
//  删除记录器时整文件删除 + 各入口 guard 一并摘除。
//

import Foundation

public enum LearningFreeze {
  /// 一致性测试记录开启中 = 学习写入冻结中。
  public static var isFrozen: Bool {
    UserDefaults.hamster.consistencyRecorderEnabled
  }
}
