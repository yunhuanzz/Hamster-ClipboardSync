//
//  FullPinyinRankingTest.swift
//  HamsterKeyboardKitTests
//
//  全拼优先回归 (2026-12-22 截图): 九键 w'tao 候选
//  一套 (yi'tao) / 再谈 (zai'tan) 靠词频居首, 非末
//  音节只读声母且声母与切分段 w 不一致; 声母对齐的
//  我套 (wo'tao) 必须排在它们前面。只有末音节可
//  只读声母; 有全覆盖替代且合规充足时非末简拼摘掉,
//  学过词豁免。
//

@testable import HamsterKeyboardKit

import XCTest

final class FullPinyinRankingTest: XCTestCase {
  private func candidate(
    _ text: String, _ subtitle: String, index: Int
  ) -> CandidateSuggestion {
    CandidateSuggestion(
      index: index, label: "", text: text, subtitle: subtitle)
  }

  func testWTaoInitialMismatchDemotedBelowAligned() {
    // 九键 9826, preedit 切分 w'tao: 三个候选都是
    // 非末音节只读声母 (无合规候选), 靠声母是否与
    // 切分段 w 一致分序, 一套/再谈不能靠词频居首。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("一套", "yi tao", index: 0),
        candidate("再谈", "zai tan", index: 1),
        candidate("我套", "wo tao", index: 2),
      ],
      remainingInput: "9826", preedit: "w'tao",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["我套", "一套", "再谈"])
  }

  func testWTaoLearnedExemptStays() {
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("一套", "yi tao", index: 0),
        candidate("我套", "wo tao", index: 1),
      ],
      remainingInput: "9826", preedit: "w'tao",
      exemptWords: { ["一套"] })
    XCTAssertEqual(ranked.map { $0.text }, ["一套", "我套"])
  }

  func testNonFinalInitialOnlyRemovedWhenFullCoveragePlenty() {
    // 26 键 nihao: 三个全覆盖候选在场, 非末简拼
    // 哪好 (na hao 只读 n) 直接摘掉。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("哪好", "na hao", index: 0),
        candidate("你好", "ni hao", index: 1),
        candidate("拟好", "ni hao", index: 2),
        candidate("你号", "ni hao", index: 3),
      ],
      remainingInput: "nihao", preedit: "ni hao",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["你好", "拟好", "你号"])
  }

  func testNonFinalInitialOnlyKeptWhenAlternativesScarce() {
    // 合规不足 3 个时只降不摘, 仍可手动选。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("哪好", "na hao", index: 0),
        candidate("你好", "ni hao", index: 1),
      ],
      remainingInput: "nihao", preedit: "ni hao",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["你好", "哪好"])
  }

  func testLastSyllableInitialOnlyIsCompliant() {
    // zhongg 中国: 末音节只读声母合规, 不降不摘。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("中国", "zhong guo", index: 0),
        candidate("中过", "zhong guo", index: 1),
      ],
      remainingInput: "zhongg", preedit: "zhong g",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["中国", "中过"])
  }

  func testAllInitialAbbreviationIsCompliant() {
    // 整串声母简拼例外: 59 可以 (ke yi) 不降。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("可以", "ke yi", index: 0),
        candidate("可以", "ke yi", index: 1),
      ],
      remainingInput: "59", preedit: "k y",
      exemptWords: { [] })
    XCTAssertEqual(ranked.count, 2)
    XCTAssertEqual(ranked.first?.index, 0)
  }

  func testAbbreviationInitialsMustMatchExactly() {
    // w'm (九键 96): 我们 wo'men 声母全对保留;
    // 这么 zhe'me / 一年 yi'nian 九键同键但声母不对,
    // 一路 yi'lu 同理, 全部摘掉。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("我们", "wo men", index: 0),
        candidate("这么", "zhe me", index: 1),
        candidate("一年", "yi nian", index: 2),
        candidate("一路", "yi lu", index: 3),
        candidate("文明", "wen ming", index: 4),
      ],
      remainingInput: "96", preedit: "w'm",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["我们", "文明"])
  }

  func testSingleSyllableWoExactSingleFirst() {
    // wo 全拼: 我第一, 我们类简拼词在精确单字之后。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("我们", "wo men", index: 0),
       candidate("我", "［wo］", index: 1),
       candidate("窝", "wo", index: 2)],
      remainingInput: "96", preedit: "wo", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["我", "窝", "我们"])
  }

  func testThreeSyllableFullCoverageBeforePrefixWord() {
    // jiao'pan'ji: 全覆盖三字词在前, 两字前缀绞盘
    // 随后, 音节不对齐的键盘沉后。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("绞盘", "jiao pan", index: 0),
       candidate("绞盘机", "jiao pan ji", index: 1),
       candidate("键盘机", "jian pan ji", index: 2),
       candidate("键盘", "jian pan", index: 3)],
      remainingInput: "5426726454", preedit: "jiao pan ji",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["绞盘机", "绞盘", "键盘机", "键盘"])
  }

  func testSingleSyllableDeExactSingleFirst() {
    // de: 的领衔, 的都类简拼保留其后, 呵呵无关沉尾。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("的都", "de dou", index: 0),
       candidate("呵呵", "he he", index: 1),
       candidate("嗯嗯", "en en", index: 2),
       candidate("的", "de", index: 3),
       candidate("大", "da", index: 4)],
      remainingInput: "33", preedit: "de", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["的", "的都", "大", "呵呵", "嗯嗯"])
  }
}
