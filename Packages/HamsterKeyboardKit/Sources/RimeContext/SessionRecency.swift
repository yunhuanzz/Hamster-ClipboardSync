//
//  SessionRecency.swift
//  HamsterKeyboardKit
//
//  会话近期词加权 (2026-12-22): 刚打过「遗忘掉后半段」,
//  稍后打「遗忘」仍排很靠后——上下文重排默认关、只动
//  前 10 且长度代理把 2 字词排除在外。这里做独立的
//  会话级近期加权, 不依赖智能候选排序开关:
//  - 记录本会话每次提交文字 (previousCommitText 落点
//    统一记, 整段/分段/联想/常用语全覆盖), 带提交
//    序号与时刻, 上限 40 条。
//  - 候选与近期文字完全相等最强; 候选是近期长词的
//    子短语 (遗忘 ⊂ 遗忘掉后半段) 次之, 匹配越长
//    越强。候选包含近期词的整句垃圾不加权 (防垃圾
//    借近期词上位)。
//  - 衰减: 按提交间隔 exp(-age/8) 与时间 exp(-秒/600)
//    双衰减, 超过 30 次提交或 30 分钟不再加权。
//  - 只提 2-6 字、注释音节数与字数一致的合规候选,
//    最多提 3 个到前组, 其余保持原序; 分数不够阈值
//    不动 (可见重排但不乱序)。
//

import Foundation
import HamsterKit

extension RimeContext {
  struct SessionRecentCommit {
    let text: String
    let commitIndex: Int
    let at: Date
  }

  /// 记录一次提交到会话近期表 (previousCommitText
  /// didSet 统一调用)。同文刷新位置, 纯标点/单字
  /// 不记 (子短语匹配至少 2 字)。
  @MainActor
  func recordSessionRecency(_ text: String) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    let cleaned = LearnedWordJournal.cleanedWord(text)
    guard cleaned.count >= 2 else { return }
    sessionCommitCounter += 1
    sessionRecentCommits.removeAll { $0.text == cleaned }
    sessionRecentCommits.append(SessionRecentCommit(
      text: cleaned, commitIndex: sessionCommitCounter, at: Date()))
    if sessionRecentCommits.count > 40 {
      sessionRecentCommits.removeFirst(
        sessionRecentCommits.count - 40)
    }
  }

  /// 近期加权分数 (纯函数): 0 表示不加权。
  static func sessionRecencyScore(
    candidateText: String,
    recent: [SessionRecentCommit],
    currentCommitIndex: Int,
    now: Date
  ) -> Double {
    guard candidateText.count >= 2, candidateText.count <= 6 else {
      return 0
    }
    var best = 0.0
    for entry in recent {
      let ageCommits = currentCommitIndex - entry.commitIndex
      let ageSeconds = now.timeIntervalSince(entry.at)
      guard ageCommits >= 0, ageCommits <= 30,
            ageSeconds >= 0, ageSeconds <= 1800 else { continue }
      let base: Double
      if candidateText == entry.text {
        base = 1.0
      } else if entry.text.contains(candidateText) {
        // 子短语: 匹配占比越高越强 (遗忘掉 > 遗忘)。
        base = 0.55 + 0.35
          * Double(candidateText.count) / Double(entry.text.count)
      } else {
        continue
      }
      let decay = exp(-Double(ageCommits) / 8.0)
        * exp(-ageSeconds / 600.0)
      best = max(best, base * decay)
    }
    return best
  }

  /// 近期加权重排 (纯函数): 分数达阈值的合规候选
  /// (最多 3 个, 按分数降序) 提至前组, 其余原序。
  /// 引擎候选与分段短词 (index=-4) 可提; 常用语/
  /// emoji/容错不提。注释音节数与字数不一致的
  /// 假完整/整句残段不提, 防垃圾借近期上位。
  static func boostSessionRecency(
    _ candidates: [CandidateSuggestion],
    recent: [SessionRecentCommit],
    currentCommitIndex: Int,
    now: Date = Date(),
    remainingSegments: Int? = nil
  ) -> [CandidateSuggestion] {
    guard !recent.isEmpty, candidates.count > 1 else {
      return candidates
    }
    let scored = candidates.enumerated().map { offset, candidate in
      (offset: offset, candidate: candidate,
       score: sessionRecencyScore(
         candidateText: candidate.text, recent: recent,
         currentCommitIndex: currentCommitIndex, now: now))
    }
    let boosted = scored.filter { item in
      guard item.score >= 0.35,
            item.candidate.index >= 0 || item.candidate.index == -4
      else { return false }
      if let subtitle = item.candidate.subtitle {
        let syllables = subtitle
          .split(whereSeparator: { $0 == " " || $0 == "'" }).count
        if syllables != item.candidate.text.count { return false }
        // 音节数须与剩余输入段对齐 (2026-12-23 bei ->
        // 彻底劫持首位: 1 段输入不许 2 音节近期词上位;
        // 遗忘 yi'wang 2 段对 2 音节正常提)。
        if let remainingSegments, remainingSegments > 0,
           syllables != remainingSegments { return false }
      } else if remainingSegments != nil {
        return false
      }
      return true
    }.sorted {
      $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset
    }.prefix(3)
    guard !boosted.isEmpty else { return candidates }
    let boostedOffsets = Set(boosted.map { $0.offset })
    // 已在前组且顺序一致时不动, 免无谓重排闪烁。
    if boostedOffsets == Set(0..<boosted.count),
       boosted.map({ $0.offset }) == Array(0..<boosted.count) {
      return candidates
    }
    if boostedOffsets == Set(1...boosted.count),
       boosted.map({ $0.offset }) == Array(1...boosted.count) {
      return candidates
    }
    let rest = scored.filter { !boostedOffsets.contains($0.offset) }
      .map { $0.candidate }
    // 封顶 (2026-12-23): 近期加权不许压过引擎精确
    // 首选, 最多排到第 2 位起 (遗忘可见靠前即可,
    // 主候选条首位永远是引擎序)。首位本身是被提词
    // 或非引擎项时不额外保留。
    if let head = rest.first, head.index >= 0,
       candidates.first?.index == head.index {
      return [head] + boosted.map { $0.candidate }
        + Array(rest.dropFirst())
    }
    return boosted.map { $0.candidate } + rest
  }

  /// 当前会话近期加权 (主线程): syncContext 候选管线
  /// 与分段短词合并共用。
  @MainActor
  func applySessionRecencyBoost(
    _ candidates: [CandidateSuggestion],
    remainingSegments: Int? = nil
  ) -> [CandidateSuggestion] {
    Self.boostSessionRecency(
      candidates, recent: sessionRecentCommits,
      currentCommitIndex: sessionCommitCounter,
      remainingSegments: remainingSegments)
  }
}
