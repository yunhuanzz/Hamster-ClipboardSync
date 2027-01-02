//
//  TypingDiagnosticsTest.swift
//  HamsterKitTests
//
//  打字卡顿诊断纯逻辑测试: 直方图 avg/p95/max、
//  聚合摘要、导出 JSON 带 typingDiagnostics。
//

@testable import HamsterKit

import XCTest

final class TypingDiagnosticsTest: XCTestCase {
  func testHistogramAverageP95Max() {
    var histogram = TypingLatencyHistogram()
    XCTAssertNil(histogram.averageMs)
    XCTAssertNil(histogram.p95Ms)
    for _ in 0..<95 { histogram.record(ms: 4) }
    for _ in 0..<5 { histogram.record(ms: 40) }
    XCTAssertEqual(histogram.count, 100)
    XCTAssertEqual(histogram.averageMs ?? 0, 5.8, accuracy: 0.001)
    // p95 落在 <=4ms 桶 (95/100 恰达 95%), 报桶上界。
    XCTAssertEqual(histogram.p95Ms, 4)
    XCTAssertEqual(histogram.maxMs, 40)
    let summary = histogram.summary
    XCTAssertEqual(summary.count, 100)
    XCTAssertEqual(summary.avgMs, 5.8)
    XCTAssertEqual(summary.maxMs, 40)
  }

  func testHistogramOverflowBucketP95ReportsMax() {
    var histogram = TypingLatencyHistogram()
    for _ in 0..<10 { histogram.record(ms: 900) }
    XCTAssertEqual(histogram.p95Ms, 900)
    histogram.record(ms: -1)
    histogram.record(ms: .infinity)
    XCTAssertEqual(histogram.count, 10)
  }

  func testAggregateSummaryAndExportJSON() throws {
    var aggregate = TypingDiagnosticsAggregate(clearEpoch: 1)
    aggregate.touchToCandidate.record(ms: 80)
    aggregate.dwell.record(ms: 60)
    aggregate.releaseToCandidate.record(ms: 20)
    aggregate.engineInput.record(ms: 12)
    aggregate.engineByLength[3].record(ms: 90)
    aggregate.engineByLength[0].record(ms: 3)
    aggregate.asyncEngineOps = 7
    aggregate.asyncQueueWait.record(ms: 25)
    aggregate.frameCount = 120
    aggregate.frameHitchesOver25Ms = 3
    aggregate.frameHitchesOver50Ms = 1
    aggregate.worstFrameMs = 66.7
    aggregate.nominalFrameSumMs = 8.33 * 120
    aggregate.nominalFrameCount = 120
    aggregate.visibleMs = 1000
    aggregate.touchDowns = 10
    aggregate.candidateUpdates = 9
    aggregate.keysWithoutCandidateUpdate = 1

    let summary = aggregate.summary
    XCTAssertEqual(summary.touchToCandidateMs.count, 1)
    XCTAssertEqual(summary.touchToCandidateMs.maxMs, 80)
    XCTAssertEqual(summary.frameHitchesOver25Ms, 3)
    XCTAssertEqual(summary.nominalFrameMs ?? 0, 8.33, accuracy: 0.01)
    XCTAssertEqual(summary.keyboardVisibleSeconds, 1)

    let data = try XCTUnwrap(InputStatisticsStore.exportJSON(
      events: [], suppressedWords: [], flaggedCandidates: [],
      typingDiagnostics: summary))
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(object["schemaVersion"] as? Int, 6)
    let diagnostics = try XCTUnwrap(
      object["typingDiagnostics"] as? [String: Any])
    XCTAssertEqual(diagnostics["frameCount"] as? Int, 120)
    XCTAssertEqual(diagnostics["frameHitchesOver50Ms"] as? Int, 1)
    let engine = try XCTUnwrap(diagnostics["engineInputMs"] as? [String: Any])
    XCTAssertEqual(engine["count"] as? Int, 1)
    XCTAssertEqual(engine["maxMs"] as? Double, 12)
    // engineInput 按组字长度分桶 + 异步流水线计数。
    let buckets = try XCTUnwrap(
      diagnostics["byInputLength"] as? [[String: Any]])
    XCTAssertEqual(buckets.count, 4)
    XCTAssertEqual(buckets[3]["bucket"] as? String, "25+")
    let longEngine = try XCTUnwrap(
      buckets[3]["engineInputMs"] as? [String: Any])
    XCTAssertEqual(longEngine["maxMs"] as? Double, 90)
    XCTAssertEqual(diagnostics["asyncEngineOps"] as? Int, 7)
  }

  func testAggregateCodableRoundTrip() throws {
    var aggregate = TypingDiagnosticsAggregate(clearEpoch: 7)
    aggregate.syncContext.record(ms: 3)
    aggregate.coalescedMovedSamples = 42
    let data = try JSONEncoder().encode(aggregate)
    let decoded = try JSONDecoder().decode(
      TypingDiagnosticsAggregate.self, from: data)
    XCTAssertEqual(decoded, aggregate)
  }
}

extension TypingDiagnosticsTest {
  func testAggregateDecodesOldFormatWithoutNewFields() throws {
    // 旧版聚合 JSON 没有 engineByLength/async 字段,
    // 解码按默认值补齐, 不整份丢弃。
    var aggregate = TypingDiagnosticsAggregate(clearEpoch: 3)
    aggregate.engineInput.record(ms: 18)
    let data = try JSONEncoder().encode(aggregate)
    var object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: Any])
    object.removeValue(forKey: "engineByLength")
    object.removeValue(forKey: "asyncEngineOps")
    object.removeValue(forKey: "asyncQueueWait")
    let oldData = try JSONSerialization.data(withJSONObject: object)
    let decoded = try JSONDecoder().decode(
      TypingDiagnosticsAggregate.self, from: oldData)
    XCTAssertEqual(decoded.engineInput.count, 1)
    XCTAssertEqual(decoded.asyncEngineOps, 0)
    XCTAssertEqual(decoded.summary.byInputLength?.count, 4)
    // 279: 旧聚合无 buildVersion/previousBuilds, 解码为 nil/[]。
    XCTAssertNil(decoded.buildVersion)
    XCTAssertTrue(decoded.previousBuilds.isEmpty)
    XCTAssertNil(decoded.summary.buildVersion)
    XCTAssertNil(decoded.summary.previousBuilds)
  }

  // 279: 换版归档旧段、新段从零; 同版/无版号不分段;
  // 空聚合换版只换标不归档; 归档封顶 5 段。
  func testSegmentedForBuild279() {
    var old = TypingDiagnosticsAggregate(clearEpoch: 1)
    old.buildVersion = "1.0.278(1)"
    old.touchDowns = 100
    old.releaseToCandidate.record(ms: 20)
    old.recentKeys = [TypingKeyTimelineSummary(
      at: "2026-12-30T00:00:00Z", inputLength: 6, dwellMs: 1,
      queueWaitMs: 1, engineMs: 1, syncMs: 1,
      releaseToCandidateMs: 20, candidatePoolSize: 10, memoryWords: 5)]

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let segmented = old.segmentedForBuild(
      "1.0.279(1)", clearEpoch: 1, now: now)
    XCTAssertEqual(segmented.buildVersion, "1.0.279(1)")
    XCTAssertEqual(segmented.since, now)
    XCTAssertEqual(segmented.touchDowns, 0)
    XCTAssertEqual(segmented.previousBuilds.count, 1)
    XCTAssertEqual(segmented.previousBuilds.first?.buildVersion, "1.0.278(1)")
    XCTAssertEqual(segmented.previousBuilds.first?.touchDowns, 100)
    XCTAssertEqual(
      segmented.previousBuilds.first?.releaseToCandidateMs.count, 1)
    // 归档段剥掉只看当版的字段。
    XCTAssertNil(segmented.previousBuilds.first?.recentKeys)
    XCTAssertTrue(segmented.previousBuilds.first?.notes.isEmpty ?? false)
    XCTAssertEqual(segmented.summary.buildVersion, "1.0.279(1)")
    XCTAssertEqual(segmented.summary.previousBuilds?.count, 1)

    // 同版 / 无版号: 原样返回, 不归档不重置。
    XCTAssertEqual(
      old.segmentedForBuild("1.0.278(1)", clearEpoch: 1), old)
    XCTAssertEqual(old.segmentedForBuild(nil, clearEpoch: 1), old)

    // 旧文件无版号但有数据: 归档为 nil 段, 不冒充新版。
    var legacy = TypingDiagnosticsAggregate(clearEpoch: 1)
    legacy.touchDowns = 7
    let fromLegacy = legacy.segmentedForBuild(
      "1.0.279(1)", clearEpoch: 1, now: now)
    XCTAssertEqual(fromLegacy.previousBuilds.count, 1)
    XCTAssertNil(fromLegacy.previousBuilds.first?.buildVersion)
    XCTAssertEqual(fromLegacy.previousBuilds.first?.touchDowns, 7)

    // 空聚合换版只换标。
    let empty = TypingDiagnosticsAggregate(clearEpoch: 1)
    let relabeled = empty.segmentedForBuild(
      "1.0.279(1)", clearEpoch: 1, now: now)
    XCTAssertEqual(relabeled.buildVersion, "1.0.279(1)")
    XCTAssertTrue(relabeled.previousBuilds.isEmpty)

    // 归档封顶 5: 连续换 7 版只留最近 5 段。
    var current = old
    for build in 280...286 {
      current.touchDowns = build
      current = current.segmentedForBuild(
        "1.0.\(build)(1)", clearEpoch: 1, now: now)
    }
    XCTAssertEqual(current.previousBuilds.count, 5)
    XCTAssertEqual(current.previousBuilds.last?.buildVersion, "1.0.285(1)")
  }
}
