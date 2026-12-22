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

  func testSubPhraseBoostedToFront() {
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
    XCTAssertEqual(boosted.map { $0.text }, ["遗忘", "以往", "一望"])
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
