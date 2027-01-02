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
    shown: Bool = false, hit: Bool = false, category: String? = nil
  ) -> InputStatisticsEvent {
    InputStatisticsEvent(
      timestamp: Date(timeIntervalSince1970: 1_700_000_000),
      code: code, word: word, rank: rank, pageFlips: pageFlips,
      backspaceCorrections: corrections,
      predictionShown: shown, predictionHit: hit,
      layout: "9", source: source, category: category)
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

  func testInitialOnlyFirstSyllableDetection() {
    func detect(code: String, pinyin: String?) -> Bool {
      InputStatisticsStore.isInitialOnlyFirstSyllable(code: code, pinyin: pinyin)
    }
    // 九键: 怎么了 zen me le 只消耗 9|63|53 (首音节只读 z)。
    XCTAssertTrue(detect(code: "96353", pinyin: "zen me le"))
    // 26 键: 你好 ni hao 只消耗 n|hao。
    XCTAssertTrue(detect(code: "nhao", pinyin: "ni hao"))
    // zh 声母 2 字母: 这是 zhe shi 只消耗 zh|shi。
    XCTAssertTrue(detect(code: "zhshi", pinyin: "zhe shi"))
    XCTAssertTrue(detect(code: "zshi", pinyin: "zhe shi"))
    // 正常全拼不标。
    XCTAssertFalse(detect(code: "nihao", pinyin: "ni hao"))
    XCTAssertFalse(detect(code: "64426", pinyin: "ni hao"))
    // 整句简拼 (用户主动缩写) 不标: 其余音节不是全拼。
    XCTAssertFalse(detect(code: "nh", pinyin: "ni hao"))
    XCTAssertFalse(detect(code: "64", pinyin: "ni hao"))
    // 首音节全拼也对得齐的歧义切分不标 (ba|ang 与 b|aang
    // 都对不齐 baang 以外; 这里 zhang an 全拼对齐)。
    XCTAssertFalse(detect(code: "zhangan", pinyin: "zhang an"))
    // 太短 / 单音节 / 无拼音 / 码与拼音对不齐不标。
    XCTAssertFalse(detect(code: "nha", pinyin: "ni ha"))
    XCTAssertFalse(detect(code: "nhao", pinyin: "ni"))
    XCTAssertFalse(detect(code: "nhao", pinyin: nil))
    XCTAssertFalse(detect(code: "nhaox", pinyin: "ni hao"))
    XCTAssertEqual(
      InputStatisticsStore.category(code: "96353", pinyin: "zen me le"),
      "initial-only")
    XCTAssertNil(InputStatisticsStore.category(code: "64426", pinyin: "ni hao"))
  }

  func testSummaryCountsInitialOnly() {
    let events = [
      event(word: "怎么了", code: "96353", rank: 1, category: "initial-only"),
      event(word: "你好", code: "64426", rank: 1),
      event(word: "你好", code: "nhao", rank: 2, category: "initial-only"),
    ]
    XCTAssertEqual(InputStatisticsStore.summary(of: events).initialOnlyCount, 2)
    XCTAssertEqual(InputStatisticsStore.summary(of: []).initialOnlyCount, 0)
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
    let lines = csv.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    XCTAssertTrue(lines[0].hasPrefix("id,timestamp,day,code,pinyin,word,rank,"))
    XCTAssertTrue(lines[1].contains("\"你,好\""))
    XCTAssertTrue(lines[1].contains(",candidate"))
    // 第二节 flaggedCandidates 表头恒在 (无标记时只有表头)。
    XCTAssertTrue(lines.contains("flaggedCandidates"))
    XCTAssertTrue(lines.contains(
      "id,timestamp,day,code,layout,previousWord,candidates,chosenWord,chosenRank,outcome,resolvedAt,category,buildVersion"))
  }

  private func flagged(
    code: String = "64426", chosen: String? = nil, rank: Int? = nil,
    outcome: String = "pending", category: String? = nil
  ) -> FlaggedCandidate {
    FlaggedCandidate(
      timestamp: Date(timeIntervalSince1970: 1_700_000_000),
      code: code, candidates: ["你好", "你号", "拟好"], layout: "9",
      previousWord: "福建省", chosenWord: chosen, chosenRank: rank,
      outcome: outcome,
      resolvedAt: outcome == "pending"
        ? nil : Date(timeIntervalSince1970: 1_700_000_060),
      category: category)
  }

  func testParseLinesFoldsFlagResolution() throws {
    let snapshot = flagged()
    let encoder = JSONEncoder()
    struct Line: Codable {
      var recordType: String
      var targetId: String?
      var at: Date?
      var flagged: FlaggedCandidate?
      var chosenWord: String?
      var chosenRank: Int?
      var cancelled: Bool?
    }
    let lines = try [
      String(data: encoder.encode(Line(
        recordType: "flag", targetId: nil, at: nil, flagged: snapshot,
        chosenWord: nil, chosenRank: nil, cancelled: nil)), encoding: .utf8)!,
      String(data: encoder.encode(Line(
        recordType: "flagResolution", targetId: snapshot.id, at: Date(),
        flagged: nil, chosenWord: "你号", chosenRank: 2, cancelled: false)),
        encoding: .utf8)!,
      // 孤儿定稿 (目标已被清空) 跳过, 不崩不造假行。
      String(data: encoder.encode(Line(
        recordType: "flagResolution", targetId: "missing", at: Date(),
        flagged: nil, chosenWord: "x", chosenRank: 1, cancelled: false)),
        encoding: .utf8)!,
    ]
    let parsed = InputStatisticsStore.parseAllLines(lines.joined(separator: "\n"))
    XCTAssertEqual(parsed.flaggedCandidates.count, 1)
    XCTAssertEqual(parsed.flaggedCandidates.first?.outcome, "committed")
    XCTAssertEqual(parsed.flaggedCandidates.first?.chosenWord, "你号")
    XCTAssertEqual(parsed.flaggedCandidates.first?.chosenRank, 2)
    XCTAssertEqual(parsed.flaggedCandidates.first?.candidates, ["你好", "你号", "拟好"])
    XCTAssertEqual(parsed.flaggedCandidates.first?.previousWord, "福建省")
  }

  func testParseLinesFlagCancelledAndCap() throws {
    let encoder = JSONEncoder()
    struct Line: Codable {
      var recordType: String
      var targetId: String?
      var at: Date?
      var flagged: FlaggedCandidate?
      var chosenWord: String?
      var chosenRank: Int?
      var cancelled: Bool?
    }
    var lines: [String] = []
    for index in 0..<(InputStatisticsStore.maxFlaggedCandidates + 5) {
      let snapshot = flagged(code: "code\(index)")
      lines.append(String(data: try encoder.encode(Line(
        recordType: "flag", targetId: nil, at: nil, flagged: snapshot,
        chosenWord: nil, chosenRank: nil, cancelled: nil)), encoding: .utf8)!)
      if index == InputStatisticsStore.maxFlaggedCandidates + 4 {
        lines.append(String(data: try encoder.encode(Line(
          recordType: "flagResolution", targetId: snapshot.id, at: Date(),
          flagged: nil, chosenWord: nil, chosenRank: nil, cancelled: true)),
          encoding: .utf8)!)
      }
    }
    let parsed = InputStatisticsStore.parseAllLines(lines.joined(separator: "\n"))
    XCTAssertEqual(
      parsed.flaggedCandidates.count, InputStatisticsStore.maxFlaggedCandidates)
    XCTAssertEqual(parsed.flaggedCandidates.first?.code, "code5")
    XCTAssertEqual(parsed.flaggedCandidates.last?.outcome, "cancelled")
    XCTAssertNil(parsed.flaggedCandidates.last?.chosenWord)
  }

  func testExportFlaggedCandidatesJSONAndCSV() throws {
    let item = flagged(chosen: "你号", rank: 2, outcome: "committed", category: "initial-only")
    let data = try XCTUnwrap(InputStatisticsStore.exportJSON(
      events: [], suppressedWords: [], flaggedCandidates: [item]))
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(object["flaggedCount"] as? Int, 1)
    let flaggedList = try XCTUnwrap(object["flaggedCandidates"] as? [[String: Any]])
    XCTAssertEqual(flaggedList.first?["code"] as? String, "64426")
    XCTAssertEqual(flaggedList.first?["candidates"] as? [String], ["你好", "你号", "拟好"])
    XCTAssertEqual(flaggedList.first?["chosenWord"] as? String, "你号")
    XCTAssertEqual(flaggedList.first?["chosenRank"] as? Int, 2)
    XCTAssertEqual(flaggedList.first?["outcome"] as? String, "committed")
    XCTAssertEqual(flaggedList.first?["previousWord"] as? String, "福建省")
    XCTAssertEqual(flaggedList.first?["layout"] as? String, "9")
    XCTAssertEqual(flaggedList.first?["category"] as? String, "initial-only")

    let csv = InputStatisticsStore.exportCSV(events: [], flaggedCandidates: [item])
    XCTAssertTrue(csv.contains("你好|你号|拟好"))
    XCTAssertTrue(csv.contains(",你号,2,committed,"))
    XCTAssertTrue(csv.contains("initial-only"))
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
    XCTAssertEqual(object["schemaVersion"] as? Int, 6)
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

  // 263: shown/选中/退格重打/锁拼音字段导出与聚合,
  // 未选候选不标负 (basis 声明在顶层)。
  func testExportAndSummaryNewFields263() throws {
    let item = InputStatisticsEvent(
      timestamp: Date(timeIntervalSince1970: 1_700_000_000),
      code: "38426526", pinyin: "fu hao lan", word: "符号栏", rank: 6,
      layout: "9", source: "candidate",
      shownCandidates: ["第一", "第二", "符号栏"],
      selectedCandidate: "符号栏",
      compositionBackspaceCount: 2,
      retypedInComposition: true,
      retypedAfterCorrection: false,
      lockedSyllables: ["fu", "hao"])
    let data = try XCTUnwrap(InputStatisticsStore.exportJSON(
      events: [item], suppressedWords: [], flaggedCandidates: [],
      typingDiagnostics: nil, clipboardDismissedCount: 20))
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(object["schemaVersion"] as? Int, 6)
    XCTAssertEqual(object["clipboardDismissedCount"] as? Int, 20)
    XCTAssertTrue(
      (object["shownCandidatesBasis"] as? String ?? "")
        .contains("NOT negative"))
    let events = try XCTUnwrap(object["events"] as? [[String: Any]])
    XCTAssertEqual(
      events.first?["shownCandidates"] as? [String],
      ["第一", "第二", "符号栏"])
    XCTAssertEqual(events.first?["selectedCandidate"] as? String, "符号栏")
    XCTAssertEqual(events.first?["compositionBackspaceCount"] as? Int, 2)
    XCTAssertEqual(events.first?["retypedInComposition"] as? Bool, true)
    XCTAssertEqual(events.first?["retypedAfterCorrection"] as? Bool, false)
    XCTAssertEqual(
      events.first?["lockedSyllables"] as? [String], ["fu", "hao"])

    let csv = InputStatisticsStore.exportCSV(events: [item])
    XCTAssertTrue(csv.contains("shownCandidates,selectedCandidate"))
    XCTAssertTrue(csv.contains("第一|第二|符号栏,符号栏,2,true,false,fu|hao"))

    let summary = InputStatisticsStore.summary(of: [item])
    XCTAssertEqual(summary.lockedCommitCount, 1)
    XCTAssertEqual(summary.totalLockedSyllables, 2)
    XCTAssertEqual(summary.totalCompositionBackspaces, 2)
    XCTAssertEqual(summary.retypedInCompositionCount, 1)
    XCTAssertEqual(summary.retypedAfterCorrectionCount, 0)
  }

  // 263 向后兼容: 旧版 JSONL 事件 (无新字段) 照常解码,
  // 新字段为 nil; 旧事件导出新字段为 null 不崩。
  func testOldEventJSONDecodesWithoutNewFields() throws {
    let oldLine = "{\"recordType\":\"commit\",\"event\":{"
      + "\"id\":\"old-1\",\"timestamp\":700000000,"
      + "\"day\":\"2026-12-27\",\"code\":\"64426\","
      + "\"word\":\"你好\",\"rank\":1,\"pageFlips\":0,"
      + "\"backspaceCorrections\":0,\"predictionShown\":false,"
      + "\"predictionHit\":false,\"layout\":\"9\","
      + "\"source\":\"candidate\"}}"
    let parsed = InputStatisticsStore.parseLines(oldLine)
    XCTAssertEqual(parsed.count, 1)
    XCTAssertEqual(parsed.first?.word, "你好")
    XCTAssertNil(parsed.first?.shownCandidates)
    XCTAssertNil(parsed.first?.selectedCandidate)
    XCTAssertNil(parsed.first?.compositionBackspaceCount)
    XCTAssertNil(parsed.first?.lockedSyllables)
    let data = try XCTUnwrap(InputStatisticsStore.exportJSON(
      events: parsed, suppressedWords: [], flaggedCandidates: [],
      typingDiagnostics: nil, clipboardDismissedCount: 0))
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: Any])
    let events = try XCTUnwrap(object["events"] as? [[String: Any]])
    let firstEvent = try XCTUnwrap(events.first)
    XCTAssertTrue(firstEvent["shownCandidates"].map { $0 is NSNull } ?? true)
    // 279: 旧事件 buildVersion 为 null/省略, 分段落 nil 段。
    XCTAssertTrue(firstEvent["buildVersion"].map { $0 is NSNull } ?? true)
    XCTAssertNil(parsed.first?.buildVersion)
    let segments = try XCTUnwrap(object["buildSegments"] as? [[String: Any]])
    XCTAssertEqual(segments.count, 1)
    let firstSegment = try XCTUnwrap(segments.first)
    XCTAssertTrue(firstSegment["buildVersion"].map { $0 is NSNull } ?? true)
    XCTAssertEqual(firstSegment["eventCount"] as? Int, 1)
  }

  // 279: 事件/标记 buildVersion 导出 + 顶层分段计数,
  // nil 旧段在前, exportedBy 与记录版分开。
  func testExportBuildVersionSegments279() throws {
    func taggedEvent(_ build: String?, _ offset: TimeInterval) -> InputStatisticsEvent {
      InputStatisticsEvent(
        timestamp: Date(timeIntervalSince1970: 1_700_000_000 + offset),
        code: "64426", word: "你好", rank: 1,
        layout: "9", source: "candidate", buildVersion: build)
    }
    let old = taggedEvent(nil, 0)
    let a1 = taggedEvent("1.0.278(1)", 100)
    let a2 = taggedEvent("1.0.278(1)", 200)
    let b1 = taggedEvent("1.0.279(1)", 300)
    let flag = FlaggedCandidate(
      timestamp: Date(timeIntervalSince1970: 1_700_000_400),
      code: "64426", candidates: ["你好"], layout: "9",
      buildVersion: "1.0.279(1)")
    let data = try XCTUnwrap(InputStatisticsStore.exportJSON(
      events: [old, a1, a2, b1], suppressedWords: [],
      flaggedCandidates: [flag], typingDiagnostics: nil,
      clipboardDismissedCount: 0,
      exportedByBuildVersion: "1.0.279(1)"))
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(object["schemaVersion"] as? Int, 6)
    XCTAssertEqual(object["exportedByBuildVersion"] as? String, "1.0.279(1)")
    let events = try XCTUnwrap(object["events"] as? [[String: Any]])
    XCTAssertTrue(events[0]["buildVersion"].map { $0 is NSNull } ?? true)
    XCTAssertEqual(events[1]["buildVersion"] as? String, "1.0.278(1)")
    XCTAssertEqual(events[3]["buildVersion"] as? String, "1.0.279(1)")
    let flaggedList = try XCTUnwrap(object["flaggedCandidates"] as? [[String: Any]])
    XCTAssertEqual(flaggedList.first?["buildVersion"] as? String, "1.0.279(1)")
    let segments = try XCTUnwrap(object["buildSegments"] as? [[String: Any]])
    XCTAssertEqual(segments.count, 3)
    XCTAssertTrue(segments[0]["buildVersion"].map { $0 is NSNull } ?? true)
    XCTAssertEqual(segments[0]["eventCount"] as? Int, 1)
    XCTAssertEqual(segments[1]["buildVersion"] as? String, "1.0.278(1)")
    XCTAssertEqual(segments[1]["eventCount"] as? Int, 2)
    XCTAssertEqual(segments[1]["flaggedCount"] as? Int, 0)
    XCTAssertNotNil(segments[1]["firstEventAt"])
    XCTAssertNotNil(segments[1]["lastEventAt"])
    XCTAssertEqual(segments[2]["buildVersion"] as? String, "1.0.279(1)")
    XCTAssertEqual(segments[2]["eventCount"] as? Int, 1)
    XCTAssertEqual(segments[2]["flaggedCount"] as? Int, 1)

    let csv = InputStatisticsStore.exportCSV(events: [b1], flaggedCandidates: [flag])
    XCTAssertTrue(csv.contains("lockedSyllables,buildVersion"))
    XCTAssertTrue(csv.contains(",1.0.279(1)"))
  }
}
