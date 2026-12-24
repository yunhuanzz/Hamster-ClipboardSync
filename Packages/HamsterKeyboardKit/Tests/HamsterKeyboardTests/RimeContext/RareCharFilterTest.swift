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

  // 分级门类内 (审计 4): 数字同码异读 sameCode 不与
  // 精确同组; D 精确不直接摘除; 非汉字准入尾判
  // rare 沉尾, B超不误伤。
  func testTierExactnessSameCodeAndDExactKept() {
    func c(_ t: String, _ sub: String, _ i: Int)
      -> CandidateSuggestion {
      CandidateSuggestion(
        index: i, label: "", text: t, subtitle: sub)
    }
    let segments = ["mei", "rong", "de"]
    XCTAssertEqual(
      RimeContext.tierExactness(
        c("内容的", "nei rong de", 0),
        remainingInput: "634766433", segments: segments),
      .sameCode)
    XCTAssertEqual(
      RimeContext.tierExactness(
        c("美容的", "mei rong de", 1),
        remainingInput: "634766433", segments: segments),
      .exact)
    let gated = RimeContext.applyDictTierGate(
      [c("内容的", "nei rong de", 0),
       c("美容的", "mei rong de", 1),
       c("美容地", "mei rong de", 2)],
      remainingInput: "634766433", expanded: false,
      exemptWords: [],
      tierOf: { $0 == "美容地" ? .d : .a },
      segments: segments)
    // D 精确美容地保留排 A 精确之后; A 同码异读
    // 内容 的不算 A exact, 终局分区再沉 class3。
    XCTAssertTrue(gated.map { $0.text }.contains("美容地"))
    let partitioned = RimeContext
      .enforceFullCoverageBeforePrefix(
        gated, preedit: "mei'rong'de")
    XCTAssertEqual(partitioned.map { $0.text },
                   ["美容的", "美容地", "内容的"])
    XCTAssertEqual(
      RimeContext.admissionTier(
        candidate("HCl", index: 0), exemptWords: [],
        level: { _ in nil }),
      .rare)
    XCTAssertEqual(
      RimeContext.admissionTier(
        candidate("B超", index: 1), exemptWords: [],
        level: { $0 == "超" ? 1 : nil }),
      .common)
  }
}
