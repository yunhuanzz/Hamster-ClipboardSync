//
//  Wave0PR1MemoryAndCrashTests.swift
//  HamsterKeyboardKitTests
//
//  Wave 0 / PR-1 (P0-A) 回归单测:
//  - P0-5: 内嵌编码模式 setMarkedText(_:selectedRange:) 对中文/中英混合/Emoji 使用 utf16.count（与 NSString.length 一致），消除光标越界崩溃;
//  - P0-4: 展开分页 loadMoreCandidates 后台批次抓取仅消费主线程值拷贝（currentCount / startFetchEndIndex），
//          并发修改 @MainActor suggestions 与 fetchedCandidateEndIndex 时无 Data Race（供 TSan 校验）;
//  - P0-3: didReceiveMemoryWarning() 触发 Swift 瞬态缓存清理并调用 C++ 词典查询缓存清理接口，且不破坏当前组字。
//

@testable import HamsterKeyboardKit

import Foundation
import UIKit
import XCTest

final class Wave0PR1MemoryAndCrashTests: XCTestCase {
  // MARK: - P0-5: 内嵌编码模式中文/Emoji 光标偏移使用 utf16.count

  func testEmbeddedMarkedTextSelectedRangeUsesUTF16ForChineseAndEmoji() {
    let cases: [(text: String, expectedUTF16: Int, utf8Count: Int)] = [
      ("", 0, 0),
      ("nihao", 5, 5),
      ("今天", 2, 6),
      ("今天tianqi", 8, 12),
      ("我在挑wai mai", 10, 16),
      ("你好😀世界", 6, 16), // 😀 为 UTF-16 代理对（2 code units, 4 UTF-8 bytes）
    ]

    for sample in cases {
      let range = KeyboardInputViewController.embeddedMarkedTextSelectedRange(for: sample.text)
      let nsLength = (sample.text as NSString).length

      XCTAssertEqual(
        range.location, sample.expectedUTF16,
        "内嵌模式光标偏移必须使用 utf16.count（样例: \(sample.text)）")
      XCTAssertEqual(
        range.location, nsLength,
        "NSRange.location 必须与 NSString.length 一致（样例: \(sample.text)）")
      XCTAssertEqual(range.length, 0)
      XCTAssertLessThanOrEqual(
        range.location, nsLength,
        "光标位置不得越过 NSString.length，否则 UIKit setMarkedText 越界崩溃")
      if sample.utf8Count > sample.expectedUTF16 {
        XCTAssertNotEqual(
          range.location, sample.utf8Count,
          "含非 ASCII 字符时不得使用 utf8.count 作为 NSRange.location")
      }
    }
  }

  // MARK: - P0-4: 展开分页后台抓取仅消费主线程值拷贝，消除 Data Race

  @MainActor
  func testFetchMoreCandidateBatchesUsesValueSnapshotConcurrentlyWithoutDataRace() {
    let context = RimeContext()
    context.suggestions = (0..<10).map { i in
      CandidateSuggestion(index: i, label: "\(i + 1)", text: "词\(i)")
    }
    context.fetchedCandidateEndIndex = 10

    // 在主线程先拍值拷贝传入后台队列（与 loadMoreCandidates 路径完全一致）
    let currentCount = context.suggestions.count
    let startFetchEndIndex = context.fetchedCandidateEndIndex
    let maxTotal = 48
    let targetAdditional = 24

    let bgStarted = DispatchSemaphore(value: 0)
    let allowBatch2 = DispatchSemaphore(value: 0)
    let bgFinished = expectation(description: "background paging fetch completes")

    var capturedResult: RimeContext.LoadMoreBatchResult?
    var requestedRanges: [(Int, Int)] = []

    DispatchQueue.global(qos: .userInitiated).async {
      let result = RimeContext.fetchMoreCandidateBatches(
        currentCount: currentCount,
        startFetchEndIndex: startFetchEndIndex,
        targetAdditional: targetAdditional,
        maxTotal: maxTotal,
        shouldPreempt: { false },
        fetchBatch: { cursor, requested in
          requestedRanges.append((cursor, requested))
          if requestedRanges.count == 1 {
            bgStarted.signal()
            _ = allowBatch2.wait(timeout: .now() + 2.0)
          }
          // 模拟总池 50 个候选（从 index 10 开始最多还能抓 40 个）
          let available = max(0, 50 - cursor)
          let count = min(requested, available)
          return (0..<count).map { offset in
            let idx = cursor + offset
            return CandidateSuggestion(index: idx, label: "\(idx + 1)", text: "深页\(idx)")
          }
        })
      capturedResult = result
      bgFinished.fulfill()
    }

    // 后台抓取进行期间，主线程并发频繁改写 @MainActor suggestions 与 fetchedCandidateEndIndex；
    // 若后台闭包仍无锁读取 self.suggestions 或读写 self.fetchedCandidateEndIndex，TSan 会立刻报警。
    XCTAssertEqual(bgStarted.wait(timeout: .now() + 2.0), .success)
    for round in 0..<200 {
      context.suggestions = (0..<(round % 12)).map { i in
        CandidateSuggestion(index: i, label: "\(i + 1)", text: "主线程更新\(round)_\(i)")
      }
      context.fetchedCandidateEndIndex = round
    }
    allowBatch2.signal()

    wait(for: [bgFinished], timeout: 3.0)

    guard let result = capturedResult else {
      XCTFail("后台分页批次抓取应产出结果")
      return
    }
    // room = 48 - 10 = 38, want = min(24, 38) + 10 = 34 -> 2 批: [10, +30) 与 [40, +4)
    XCTAssertFalse(result.aborted)
    XCTAssertFalse(result.exhausted)
    XCTAssertEqual(result.raw.count, 34)
    XCTAssertEqual(result.endIndex, 44)
    XCTAssertEqual(requestedRanges.count, 2)
    XCTAssertEqual(requestedRanges[0].0, 10)
    XCTAssertEqual(requestedRanges[0].1, 30)
    XCTAssertEqual(requestedRanges[1].0, 40)
    XCTAssertEqual(requestedRanges[1].1, 4)

    // 回到 @MainActor 后再提交游标
    context.fetchedCandidateEndIndex = result.endIndex
    XCTAssertEqual(context.fetchedCandidateEndIndex, 44)
  }

  @MainActor
  func testFetchMoreCandidateBatchesAbortsOnPreemptionAndHandlesExhaustion() {
    let context = RimeContext()
    context.fetchedCandidateEndIndex = 12

    // 1. 抢占中止: 第 2 批前触发 shouldPreempt，立刻停抓并标记 aborted，不修改主线程游标。
    var calls = 0
    let abortedResult = RimeContext.fetchMoreCandidateBatches(
      currentCount: 12,
      startFetchEndIndex: context.fetchedCandidateEndIndex,
      targetAdditional: 36,
      maxTotal: 96,
      shouldPreempt: { calls >= 1 },
      fetchBatch: { cursor, requested in
        calls += 1
        return (0..<requested).map { offset in
          CandidateSuggestion(index: cursor + offset, label: "\(cursor + offset + 1)", text: "候\(cursor + offset)")
        }
      })
    XCTAssertTrue(abortedResult.aborted)
    XCTAssertEqual(calls, 1)
    XCTAssertEqual(context.fetchedCandidateEndIndex, 12, "后台中止不得改写主线程游标")

    // 2. 引擎耗尽: 返回少于请求量时标记 exhausted，游标推进到实际末尾。
    let exhaustedResult = RimeContext.fetchMoreCandidateBatches(
      currentCount: 12,
      startFetchEndIndex: 12,
      targetAdditional: 24,
      maxTotal: 48,
      shouldPreempt: { false },
      fetchBatch: { cursor, _ in
        (0..<5).map { offset in
          CandidateSuggestion(index: cursor + offset, label: "\(cursor + offset + 1)", text: "尾\(offset)")
        }
      })
    XCTAssertFalse(exhaustedResult.aborted)
    XCTAssertTrue(exhaustedResult.exhausted)
    XCTAssertEqual(exhaustedResult.raw.count, 5)
    XCTAssertEqual(exhaustedResult.endIndex, 17)
  }

  // MARK: - P0-3: didReceiveMemoryWarning 清理 Swift 瞬态缓存与 C++ 引擎缓存

  @MainActor
  func testClearTransientCachesForMemoryWarningReleasesSwiftCachesAndInvokesEngineHook() {
    let context = RimeContext()
    let dummyShadow = RimeContext.PartialWordShadow(
      candidates: [CandidateSuggestion(index: -4, label: "1", text: "测试")],
      selections: [:],
      prefixKeys: "2374",
      keepWholeFirst: false)

    context.fullParseShadowCache["2374"] = dummyShadow
    context.fullParseShadowNegativeCache.insert("9999")
    context.storePartialPrefixPool("23", [(text: "测", subtitle: "ce", engineIndex: 0)])
    context.toleranceCandidateCache["2374"] = [(text: "测试", subtitle: "ce shi", engineIndex: 0)]
    context.expandedShadowCache = dummyShadow
    context.expandedShadowCacheInput = "2374"
    context.expandedShadowCachePreedit = "ce shi"
    context.userInputKey = "2374"

    var engineCacheClearedCount = 0
    context.clearTransientCachesForMemoryWarning(clearEngineCache: {
      engineCacheClearedCount += 1
    })

    XCTAssertTrue(context.fullParseShadowCache.isEmpty)
    XCTAssertTrue(context.fullParseShadowNegativeCache.isEmpty)
    XCTAssertNil(context.partialPrefixPool("23"))
    XCTAssertTrue(context.toleranceCandidateCache.isEmpty)
    XCTAssertNil(context.expandedShadowCache)
    XCTAssertEqual(context.expandedShadowCacheInput, "")
    XCTAssertEqual(context.expandedShadowCachePreedit, "")
    XCTAssertEqual(engineCacheClearedCount, 1, "内存告警应触发 C++ 词典查询缓存清理接口")
    XCTAssertEqual(context.userInputKey, "2374", "清理瞬态缓存不得破坏当前正在输入的组字状态")
  }

  @MainActor
  func testDidReceiveMemoryWarningClearsTransientCachesWithoutRestartingRime() {
    let vc = KeyboardInputViewController()
    let dummyShadow = RimeContext.PartialWordShadow(
      candidates: [CandidateSuggestion(index: -4, label: "1", text: "内存")],
      selections: [:],
      prefixKeys: "634286",
      keepWholeFirst: false)

    vc.rimeContext.fullParseShadowCache["634286"] = dummyShadow
    vc.rimeContext.toleranceCandidateCache["634286"] = [(text: "内存", subtitle: "nei cun", engineIndex: 0)]
    vc.rimeContext.storePartialPrefixPool("634", [(text: "内", subtitle: "nei", engineIndex: 0)])
    vc.rimeContext.expandedShadowCache = dummyShadow
    vc.rimeContext.expandedShadowCacheInput = "634286"
    vc.rimeContext.userInputKey = "634286"

    vc.didReceiveMemoryWarning()

    XCTAssertTrue(vc.rimeContext.fullParseShadowCache.isEmpty)
    XCTAssertTrue(vc.rimeContext.toleranceCandidateCache.isEmpty)
    XCTAssertNil(vc.rimeContext.partialPrefixPool("634"))
    XCTAssertNil(vc.rimeContext.expandedShadowCache)
    XCTAssertEqual(vc.rimeContext.userInputKey, "634286", "didReceiveMemoryWarning 不应重启引擎或清空当前组字")
  }
}
