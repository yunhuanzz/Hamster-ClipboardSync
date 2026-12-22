//
//  RareCharFilterTest.swift
//  HamsterKeyboardKitTests
//
//  生僻字/豆腐块降权 (2026-12-22): san'ge'ke 候选
//  鑫/龘压常用词; 学过/置顶豁免 (置顶层后置重排)。
//

@testable import HamsterKeyboardKit

import XCTest

final class RareCharFilterTest: XCTestCase {
  private func candidate(_ text: String, index: Int) -> CandidateSuggestion {
    CandidateSuggestion(index: index, label: "", text: text)
  }

  @MainActor
  func testGB2312Levels() {
    XCTAssertEqual(RimeContext.gb2312Level("三"), 1)
    XCTAssertEqual(RimeContext.gb2312Level("鑫"), 2)
    XCTAssertEqual(RimeContext.gb2312Level("龘"), 0)
    XCTAssertNil(RimeContext.gb2312Level("a"))
  }

  func testRareSingleDemotedBelowCommonWords() {
    let levels: [Character: Int] = [
      "三": 1, "个": 1, "客": 1, "鑫": 2, "龘": 0, "啰": 0, "嗦": 2,
    ]
    let demoted = RimeContext.demoteRareCandidates(
      [
        candidate("鑫", index: 0),
        candidate("三个", index: 1),
        candidate("龘", index: 2),
        candidate("三个客", index: 3),
        candidate("啰嗦", index: 4),
      ],
      exemptWords: [],
      level: { levels[$0] })
    // 常用词在前; 含集外字的多字词降一档; 生僻单字
    // 沉底。啰嗦含集外字降档但仍在生僻单字之前。
    XCTAssertEqual(
      demoted.map { $0.text }, ["三个", "三个客", "啰嗦", "鑫", "龘"])
  }

  func testLearnedExemptStays() {
    let demoted = RimeContext.demoteRareCandidates(
      [candidate("鑫", index: 0), candidate("三个", index: 1)],
      exemptWords: ["鑫"],
      level: { $0 == "鑫" ? 2 : 1 })
    XCTAssertEqual(demoted.map { $0.text }, ["鑫", "三个"])
  }

  func testLevel2WordNotDemoted() {
    // 二级字常用词 (蟑螂) 不降。
    let levels: [Character: Int] = ["蟑": 2, "螂": 2, "章": 1, "狼": 1]
    let demoted = RimeContext.demoteRareCandidates(
      [candidate("蟑螂", index: 0), candidate("章狼", index: 1)],
      exemptWords: [],
      level: { levels[$0] })
    XCTAssertEqual(demoted.map { $0.text }, ["蟑螂", "章狼"])
  }
}
