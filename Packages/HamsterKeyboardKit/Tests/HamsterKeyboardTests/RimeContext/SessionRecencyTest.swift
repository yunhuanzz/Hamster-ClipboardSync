//
//  SessionRecencyTest.swift
//  HamsterKeyboardKitTests
//
//  会话近期加权 (2026-12-22): 刚打过遗忘掉后半段,
//  稍后遗忘不能还排很靠后; 整句垃圾不借近期上位。
//

@testable import HamsterKeyboardKit

import XCTest

final class SessionRecencyTest: XCTestCase {
  private func candidate(
    _ text: String, _ subtitle: String, index: Int
  ) -> CandidateSuggestion {
    CandidateSuggestion(
      index: index, label: "", text: text, subtitle: subtitle)
  }

  func testSubPhraseBoostedCappedBehindEngineFirst() {
    let now = Date()
    let recent = [RimeContext.SessionRecentCommit(
      text: "遗忘掉后半段", commitIndex: 10, at: now)]
    let boosted = RimeContext.boostSessionRecency(
      [
        candidate("以往", "yi wang", index: 0),
        candidate("一望", "yi wang", index: 1),
        candidate("遗忘", "yi wang", index: 2),
      ],
      recent: recent, currentCommitIndex: 12, now: now)
    // 封顶: 不压引擎首选以往, 遗忘提到第 2 位。
    XCTAssertEqual(boosted.map { $0.text }, ["以往", "遗忘", "一望"])
  }

  func testLongerSubPhraseBeatsShorter() {
    let now = Date()
    let recent = [RimeContext.SessionRecentCommit(
      text: "遗忘掉后半段", commitIndex: 10, at: now)]
    let boosted = RimeContext.boostSessionRecency(
      [
        candidate("遗忘", "yi wang", index: 0),
        candidate("遗忘掉", "yi wang diao", index: 1),
      ],
      recent: recent, currentCommitIndex: 11, now: now)
    XCTAssertEqual(boosted.first?.text, "遗忘掉")
  }

  func testWholeSentenceGarbageNotBoosted() {
    let now = Date()
    let recent = [RimeContext.SessionRecentCommit(
      text: "遗忘", commitIndex: 10, at: now)]
    // 包含近期词的整句垃圾不加权; 注释音节不一致不提。
    let boosted = RimeContext.boostSessionRecency(
      [
        candidate("以往", "yi wang", index: 0),
        candidate("遗忘掉后半段了", "yi wang diao hou ban duan le", index: 1),
        candidate("遗忘", "yi", index: 2),
      ],
      recent: recent, currentCommitIndex: 11, now: now)
    XCTAssertEqual(boosted.first?.text, "以往")
  }

  func testSyllableMismatchNotBoosted() {
    // bei (1 段) 不许 2 音节近期词彻底劫持。
    let now = Date()
    let recent = [RimeContext.SessionRecentCommit(
      text: "彻底", commitIndex: 10, at: now)]
    let boosted = RimeContext.boostSessionRecency(
      [
        candidate("被", "bei", index: 0),
        candidate("彻底", "che di", index: 1),
      ],
      recent: recent, currentCommitIndex: 11, now: now,
      remainingSegments: 1)
    XCTAssertEqual(boosted.map { $0.text }, ["被", "彻底"])
  }

  func testEmojiSunkBehindExact() {
    let sunk = RimeContext.sinkEmojiCandidates([
      candidate("☝️", "", index: 0),
      candidate("这个", "zhe ge", index: 1),
      candidate("🩸", "", index: 2),
      candidate("知道", "zhi dao", index: 3),
    ])
    XCTAssertEqual(sunk.map { $0.text }, ["这个", "知道", "☝️", "🩸"])
  }

  func testKeycapEmojiSunkBehindExact() {
    // jiu 首选 6️⃣9️⃣ 键帽 emoji 带 ASCII 数字,
    // 旧判定放行不沉底。
    let sunk = RimeContext.sinkEmojiCandidates([
      candidate("6️⃣9️⃣", "", index: 0),
      candidate("就", "jiu", index: 1),
      candidate("九", "jiu", index: 2),
    ])
    XCTAssertEqual(sunk.map { $0.text }, ["就", "九", "6️⃣9️⃣"])
  }

  func testDecayByCommitsAndTime() {
    let now = Date()
    let recent = [RimeContext.SessionRecentCommit(
      text: "遗忘掉后半段", commitIndex: 0,
      at: now.addingTimeInterval(-3600))]
    let score = RimeContext.sessionRecencyScore(
      candidateText: "遗忘", recent: recent,
      currentCommitIndex: 40, now: now)
    XCTAssertEqual(score, 0)
    // 刚提交: 子短语分数过阈值。
    let fresh = RimeContext.sessionRecencyScore(
      candidateText: "遗忘",
      recent: [RimeContext.SessionRecentCommit(
        text: "遗忘掉后半段", commitIndex: 10, at: now)],
      currentCommitIndex: 11, now: now)
    XCTAssertGreaterThan(fresh, 0.35)
  }
}
