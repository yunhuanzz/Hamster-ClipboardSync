//
//  InputStatisticsStoreTest.swift
//  HamsterKitTests
//
//  栖字输入统计纯逻辑测试: 聚合口径 / 高频低排名 /
//  JSONL 解析与 correction 折叠 / CSV 转义。
//

@testable import HamsterKit

import XCTest

final class InputStatisticsStoreTest: XCTestCase {
  private func event(
    word: String, code: String, rank: Int?, source: String = "candidate",
    pageFlips: Int = 0, corrections: Int = 0,
    shown: Bool = false, hit: Bool = false
  ) -> InputStatisticsEvent {
    InputStatisticsEvent(
      timestamp: Date(timeIntervalSince1970: 1_700_000_000),
      code: code, word: word, rank: rank, pageFlips: pageFlips,
      backspaceCorrections: corrections,
      predictionShown: shown, predictionHit: hit,
      layout: "9", source: source)
  }

  func testShouldRecordOnlyChinese() {
    XCTAssertTrue(InputStatisticsStore.shouldRecord(word: "你好"))
    XCTAssertTrue(InputStatisticsStore.shouldRecord(word: "你好。"))
    XCTAssertFalse(InputStatisticsStore.shouldRecord(word: "hello"))
    XCTAssertFalse(InputStatisticsStore.shouldRecord(word: "123"))
    XCTAssertFalse(InputStatisticsStore.shouldRecord(word: ""))
  }

  func testSummaryRates() {
    let events = [
      event(word: "你好", code: "64426", rank: 1, shown: true),
      event(word: "厦门市", code: "383626744", rank: 3, pageFlips: 1, shown: true),
      event(word: "福建省", code: "383542674", rank: 2, corrections: 2),
      // 联想点选不进名次统计, 只进联想命中。
      event(word: "厦门市", code: "", rank: 1, source: "association", shown: true, hit: true),
      // 常用语 rank=nil 不进名次统计。
      event(word: "谢谢", code: "xiexie", rank: nil, source: "phrase"),
    ]
    let summary = InputStatisticsStore.summary(of: events)
    XCTAssertEqual(summary.totalCommits, 5)
    XCTAssertEqual(summary.rankedCommits, 3)
    XCTAssertEqual(summary.firstChoiceRate ?? 0, 1.0 / 3.0, accuracy: 0.0001)
    XCTAssertEqual(summary.averageRank ?? 0, 2.0, accuracy: 0.0001)
    XCTAssertEqual(summary.pageFlipRate ?? 0, 0.2, accuracy: 0.0001)
    XCTAssertEqual(summary.totalPageFlips, 1)
    XCTAssertEqual(summary.backspaceRate ?? 0, 0.2, accuracy: 0.0001)
    XCTAssertEqual(summary.totalBackspaceCorrections, 2)
    XCTAssertEqual(summary.predictionShownCount, 3)
    XCTAssertEqual(summary.predictionHitCount, 1)
    XCTAssertEqual(summary.predictionHitRate ?? 0, 1.0 / 3.0, accuracy: 0.0001)
  }

  func testSummaryEmpty() {
    let summary = InputStatisticsStore.summary(of: [])
    XCTAssertEqual(summary.totalCommits, 0)
    XCTAssertNil(summary.firstChoiceRate)
    XCTAssertNil(summary.predictionHitRate)
  }

  func testTopLowRankWords() {
    let events = [
      event(word: "厦门市", code: "383626744", rank: 3),
      event(word: "厦门市", code: "383626744", rank: 2),
      event(word: "厦门市", code: "383626744", rank: 4),
      event(word: "你好", code: "64426", rank: 1),
      event(word: "你好", code: "64426", rank: 1),
      // 只出现一次不进 Top (minCount=2)。
      event(word: "福建省", code: "383542674", rank: 5),
    ]
    let top = InputStatisticsStore.topLowRankWords(in: events)
    XCTAssertEqual(top.count, 1)
    XCTAssertEqual(top.first?.word, "厦门市")
    XCTAssertEqual(top.first?.count, 3)
    XCTAssertEqual(top.first?.averageRank ?? 0, 3.0, accuracy: 0.0001)
    XCTAssertEqual(top.first?.worstRank, 4)
  }

  func testParseLinesFoldsCorrectionsAndSkipsBadLines() throws {
    let target = event(word: "你好", code: "64426", rank: 2)
    let encoder = JSONEncoder()
    // 与存储同款行格式 (StoredLine 是 private, 这里按字段拼)。
    struct Line: Codable {
      var recordType: String
      var event: InputStatisticsEvent?
      var targetId: String?
      var at: Date?
    }
    let lines = try [
      String(data: encoder.encode(
        Line(recordType: "commit", event: target, targetId: nil, at: nil)), encoding: .utf8)!,
      String(data: encoder.encode(
        Line(recordType: "correction", event: nil, targetId: target.id, at: Date())),
        encoding: .utf8)!,
      String(data: encoder.encode(
        Line(recordType: "correction", event: nil, targetId: target.id, at: Date())),
        encoding: .utf8)!,
      "not json at all",
      String(data: encoder.encode(
        Line(recordType: "correction", event: nil, targetId: "missing", at: Date())),
        encoding: .utf8)!,
    ]
    let parsed = InputStatisticsStore.parseLines(lines.joined(separator: "\n"))
    XCTAssertEqual(parsed.count, 1)
    XCTAssertEqual(parsed.first?.word, "你好")
    XCTAssertEqual(parsed.first?.backspaceCorrections, 2)
  }

  func testExportCSVHeaderAndEscaping() {
    let csv = InputStatisticsStore.exportCSV(events: [
      event(word: "你,好", code: "64426", rank: 1),
    ])
    let lines = csv.split(separator: "\n").map(String.init)
    XCTAssertEqual(lines.count, 2)
    XCTAssertTrue(lines[0].hasPrefix("id,timestamp,day,code,pinyin,word,rank,"))
    XCTAssertTrue(lines[1].contains("\"你,好\""))
    XCTAssertTrue(lines[1].contains(",candidate"))
  }

  func testExportJSONContainsRankBasisAndDay() throws {
    let data = try XCTUnwrap(InputStatisticsStore.exportJSON(
      events: [event(word: "你好", code: "64426", rank: 1)],
      suppressedWords: [
        .init(word: "错词", code: "cuoci", mode: "hidden"),
        .init(word: "降权词", code: "jiangquanci", mode: "demoted"),
        .init(word: "忘掉词", code: "wangdiaoci", mode: "permanent"),
      ]))
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(object["schemaVersion"] as? Int, 1)
    XCTAssertEqual(object["eventCount"] as? Int, 1)
    let events = try XCTUnwrap(object["events"] as? [[String: Any]])
    XCTAssertEqual(events.first?["word"] as? String, "你好")
    XCTAssertEqual(events.first?["rank"] as? Int, 1)
    XCTAssertNotNil(events.first?["day"])
    let suppressed = try XCTUnwrap(object["suppressedWords"] as? [[String: Any]])
    XCTAssertEqual(suppressed.count, 3)
    XCTAssertEqual(suppressed.last?["word"] as? String, "忘掉词")
    XCTAssertEqual(suppressed.last?["mode"] as? String, "permanent")
    XCTAssertEqual(suppressed.first?["word"] as? String, "错词")
    XCTAssertEqual(suppressed.first?["code"] as? String, "cuoci")
    XCTAssertEqual(suppressed.first?["mode"] as? String, "hidden")
  }
}
