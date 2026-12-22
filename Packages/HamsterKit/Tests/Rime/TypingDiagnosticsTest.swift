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
    XCTAssertEqual(object["schemaVersion"] as? Int, 4)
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
  }
}
