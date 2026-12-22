//
//  PartialWordCandidatesTest.swift
//  HamsterKeyboardKitTests
//
//  分段短词优先 (2026-12-22): 长句选掉一段后剩余
//  组字候选应是 2-3 字短词打头, 不是整句候选。
//

@testable import HamsterKeyboardKit

import XCTest

final class PartialWordCandidatesTest: XCTestCase {
  private func candidate(
    _ text: String, index: Int
  ) -> CandidateSuggestion {
    CandidateSuggestion(index: index, label: "", text: text)
  }

  func testRemainingSegmentsAfterPartialCommit() {
    let (segments, committed) = RimeContext.remainingPreeditSegments(
      "我今天 tian qi zen me yang")
    XCTAssertEqual(segments, ["tian", "qi", "zen", "me", "yang"])
    XCTAssertTrue(committed)
    let (plain, noCommit) = RimeContext.remainingPreeditSegments(
      "tian qi zen me")
    XCTAssertEqual(plain, ["tian", "qi", "zen", "me"])
    XCTAssertFalse(noCommit)
  }

  func testShouldShowAfterPartialCommitLongRemaining() {
    // 已选定前导 + 剩余 5 音节: 即使整句候选里混有
    // 短词也给短词优先 (下一步选的是下一段)。
    XCTAssertTrue(RimeContext.shouldShowPartialWords(
      preedit: "我今天 tian qi zen me yang",
      remainingKeys: "8426749363639264",
      candidates: [candidate("天气怎么样", index: 0),
                   candidate("天气", index: 1)]))
    // 剩余只有 2 音节: 整句候选本身就是短词, 不影子查。
    XCTAssertFalse(RimeContext.shouldShowPartialWords(
      preedit: "我今天 tian qi",
      remainingKeys: "842674",
      candidates: [candidate("天气", index: 0)]))
  }

  func testShouldShowWhenWholeSentenceWeak() {
    // 无分段提交但抓到的全是整句长候选: 给短词。
    XCTAssertTrue(RimeContext.shouldShowPartialWords(
      preedit: "jin tian tian qi zen me yang",
      remainingKeys: "54684268426749363639264",
      candidates: [candidate("今天天气怎么样", index: 0),
                   candidate("今天天气怎么", index: 1)]))
    // 已有短词在前: 不额外影子查询。
    XCTAssertFalse(RimeContext.shouldShowPartialWords(
      preedit: "jin tian tian qi zen me yang",
      remainingKeys: "54684268426749363639264",
      candidates: [candidate("今天", index: 0),
                   candidate("今天天气怎么样", index: 1)]))
    // 统计回归: 11 字整句垃圾居首、我现在排第 6,
    // 首选长整句即弱, 给短词。
    XCTAssertTrue(RimeContext.shouldShowPartialWords(
      preedit: "wo xian zai shi shi da zhang ku la bu la",
      remainingKeys: "969426924744744322426458522852",
      candidates: [candidate("我现在是十大长裤辣不辣", index: 0),
                   candidate("我现在", index: 5)]))
    // 统计回归: 剩余 3 音节时别了... 识别被盖住。
    XCTAssertTrue(RimeContext.shouldShowPartialWords(
      preedit: "shi bie le",
      remainingKeys: "74424353",
      candidates: [candidate("时别了", index: 0),
                   candidate("时撤了", index: 1),
                   candidate("识别", index: 16)]))
    // 剩余 3 音节但已有 2 字候选在前六: 不影子查。
    XCTAssertFalse(RimeContext.shouldShowPartialWords(
      preedit: "tu shu guan",
      remainingKeys: "8887464826",
      candidates: [candidate("图书馆", index: 0),
                   candidate("图书", index: 1)]))
  }

  func testPrefixLengthFirstTwoSyllables() {
    // 九键 tian(8426)+qi(74) = 6 码。
    XCTAssertEqual(
      RimeContext.partialWordPrefixLength(
        segments: ["tian", "qi", "zen", "me", "yang"],
        remainingKeys: "8426749363639264"),
      6)
    // 26 键带分隔符: jin'tian 前缀含分隔符占位。
    XCTAssertEqual(
      RimeContext.partialWordPrefixLength(
        segments: ["jin", "tian", "tian", "qi"],
        remainingKeys: "jin'tian'tian'qi"),
      8)
    // 首音节只读声母 w'tao...: 1+3=4 码。
    XCTAssertEqual(
      RimeContext.partialWordPrefixLength(
        segments: ["w", "tao", "qu", "na"],
        remainingKeys: "98267862"),
      4)
  }

  func testMergeShortWordsFirstExpandedList() {
    let partial = [
      candidate("天气", index: -4),
      candidate("天晴", index: -4),
      candidate("添七", index: -4),
      candidate("天气怎", index: -4),
    ]
    let exact = [
      candidate("天气怎么样", index: 0),
      candidate("天气", index: 1),
      candidate("天气怎么", index: 2),
    ]
    let merged = RimeContext.mergePartialWords(partial, into: exact)
    // 前 3 短词打头 (与整句表重名的天气去重只留短词
    // 版在前), 整句候选随后, 其余短词再跟上。
    XCTAssertEqual(
      merged.map { $0.text },
      ["天气", "天晴", "添七", "天气怎么样", "天气怎么", "天气怎"])
    XCTAssertEqual(merged.first?.index, -4)
    // 弱触发混排: 整词首选保留首位, 短词紧随。
    let weak = RimeContext.mergePartialWords(
      [candidate("识别", index: -4), candidate("时别", index: -4)],
      into: [candidate("时别了", index: 0),
             candidate("时撤了", index: 1)],
      keepWholeFirst: true)
    XCTAssertEqual(
      weak.map { $0.text }, ["时别了", "识别", "时别", "时撤了"])
  }
}
