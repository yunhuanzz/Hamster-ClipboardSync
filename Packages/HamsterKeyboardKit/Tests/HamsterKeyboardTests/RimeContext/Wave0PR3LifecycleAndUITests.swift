//
//  Wave0PR3LifecycleAndUITests.swift
//  HamsterKeyboardKitTests
//
//  Wave 0 / PR-3 (P1-A + P2-A) 回归单测:
//  - P1-2: 全字母锁定态 (如 "an") 追加数字 (如 "2") 不走 replaceInput 清锁;
//  - P1-4: 非语音场景初始化键盘与语音控制器不会提前实例化 WKWebView;
//  - P1-8: DictTierStore 在 .userInteractive 队列不阻塞/无 sleep 轮询, 异步预加载完成即生效;
//  - P2-3: 展开左栏重复音节 (如 74428744 是不是) 锁首段 shi 后, 第 3 段 shi 不被误标已锁定;
//  - P2-1: 键盘 VC 重建新 RimeContext 时世代号单调对齐, 不低于单例残留世代。
//

@testable import HamsterKeyboardKit

import UIKit
import WebKit
import XCTest

final class Wave0PR3LifecycleAndUITests: XCTestCase {
  // MARK: - P1-2: 全字母锁定态追加数字不走 replaceInput 清锁

  func testFullLockedLettersAppendingDigitSkipsReplaceInput() {
    let plan = RimeContext.planPlainKeyRun(
      current: "an",
      run: [.text("2")])
    XCTAssertEqual(plan.edited, "an2")
    XCTAssertFalse(plan.coalescible)

    var replaceInputCalls: [String] = []
    var inputTextCalls: [String] = []
    var inputCodeCalls: [(Int32, Int32)] = []

    let handled = RimeContext.executePlainKeyRun(
      [.text("2")],
      currentInput: { "an" },
      preedit: { "an" },
      replaceInput: { value in
        replaceInputCalls.append(value)
        return true
      },
      inputText: { text in
        inputTextCalls.append(text)
        return true
      },
      inputKeyCode: { code, modifier in
        inputCodeCalls.append((code, modifier))
        return true
      })

    XCTAssertTrue(handled)
    XCTAssertTrue(
      replaceInputCalls.isEmpty,
      "全字母锁定态追加数字严禁走 replaceInput 清空 locked_spans_")
    XCTAssertEqual(inputTextCalls, ["2"])
    XCTAssertTrue(inputCodeCalls.isEmpty)
  }

  func testFullLockedLettersAppendingMultipleDigitsOrDigitThenBackspaceSkipsReplaceInput() {
    var replaceCount = 0
    var fedTexts: [String] = []

    _ = RimeContext.executePlainKeyRun(
      [.text("2"), .text("6")],
      currentInput: { "an" },
      preedit: { "an" },
      replaceInput: { _ in
        replaceCount += 1
        return true
      },
      inputText: { text in
        fedTexts.append(text)
        return true
      },
      inputKeyCode: { _, _ in true })

    XCTAssertEqual(replaceCount, 0)
    XCTAssertEqual(fedTexts, ["2", "6"])

    let digitThenBackspace = RimeContext.planPlainKeyRun(
      current: "an",
      run: [.text("2"), .backspace])
    XCTAssertFalse(digitThenBackspace.coalescible)
  }

  func testPlain26KeyAndUnlocked9KeyStillCoalesceWithReplaceInput() {
    var twentySixReplaceCalls: [String] = []
    _ = RimeContext.executePlainKeyRun(
      [.text("h")],
      currentInput: { "ni" },
      preedit: { "ni" },
      replaceInput: { value in
        twentySixReplaceCalls.append(value)
        return true
      },
      inputText: { _ in XCTFail("纯 26 键应走 replaceInput 合并"); return true },
      inputKeyCode: { _, _ in XCTFail("纯 26 键不应回退 keyCode"); return true })
    XCTAssertEqual(twentySixReplaceCalls, ["nih"])

    var nineKeyReplaceCalls: [String] = []
    _ = RimeContext.executePlainKeyRun(
      [.text("2")],
      currentInput: { "26" },
      preedit: { "26" },
      replaceInput: { value in
        nineKeyReplaceCalls.append(value)
        return true
      },
      inputText: { _ in XCTFail("无锁纯数字应走 replaceInput 合并"); return true },
      inputKeyCode: { _, _ in XCTFail("无锁纯数字不应回退 keyCode"); return true })
    XCTAssertEqual(nineKeyReplaceCalls, ["262"])
  }

  // MARK: - P1-4: 非语音场景初始化键盘后不会提前实例化 WKWebView

  private func containsWKWebView(in view: UIView) -> Bool {
    if view is WKWebView {
      return true
    }
    return view.subviews.contains { containsWKWebView(in: $0) }
  }

  @MainActor
  func testNonVoiceKeyboardInitDoesNotInstantiateWKWebView() {
    let wasSharedInitializedBefore = VoiceDictationController.isSharedInitialized

    let vc = KeyboardInputViewController()
    vc.loadViewIfNeeded()
    VoiceDictationController.detachIfInitialized()

    XCTAssertFalse(
      containsWKWebView(in: vc.view),
      "非语音场景初始化键盘视图树不应提前挂入 WKWebView")
    if !wasSharedInitializedBefore {
      XCTAssertFalse(
        VoiceDictationController.isSharedInitialized,
        "非语音场景初始化与收起键盘不应提前触发 VoiceDictationController.shared")
    }

    // 即使实例化语音控制器并执行非听写生命周期/预录检查, lazy WebAudioCapture 也不应提前初始化。
    let voiceController = VoiceDictationController()
    voiceController.attach(to: vc)
    voiceController.beginPreRoll()
    voiceController.abandonPreRoll()
    voiceController.detach()
    XCTAssertFalse(
      voiceController.isCaptureInitialized,
      "未真实触发语音听写前 WebAudioCapture (WKWebView) 必须保持未初始化")
    XCTAssertFalse(containsWKWebView(in: vc.view))
  }

  // MARK: - P2-3: 展开左栏重复音节按段序号判锁定, 锁首段 shi 后第 3 段 shi 不误亮

  func testExpandedRailRepeatedSyllableShiBuShiDoesNotMarkThirdSegmentLocked() {
    let phonetic = "shi'bu'shi"
    let railCandidatesFor744 = ["shi", "sha", "she", "si"]
    let railCandidatesFor28 = ["bu", "cu", "au"]

    // 初始未锁: 第 0 段 744, 全部未锁定。
    let initial = RimeContext.t9SegmentLockState(
      in: phonetic,
      remainingKeys: "74428744")
    XCTAssertEqual(initial.lockedBySegmentIndex, [:])
    XCTAssertEqual(initial.activeRailSegmentIndex, 0)
    XCTAssertEqual(
      CandidateBarView.railItemLockStates(
        syllables: railCandidatesFor744, lockState: initial),
      [false, false, false, false])

    // 锁首段 shi (remainingKeys = "shi28744"): 左栏推进至第 1 段 (28), shi 绝不能误标已锁。
    let afterLockFirstShi = RimeContext.t9SegmentLockState(
      in: phonetic,
      remainingKeys: "shi28744")
    XCTAssertEqual(afterLockFirstShi.lockedBySegmentIndex, [0: "shi"])
    XCTAssertEqual(afterLockFirstShi.activeRailSegmentIndex, 1)
    XCTAssertFalse(afterLockFirstShi.isRailSyllableLocked("shi"))
    XCTAssertEqual(
      CandidateBarView.railItemLockStates(
        syllables: railCandidatesFor28, lockState: afterLockFirstShi),
      [false, false, false])

    // 继续锁第 2 段 bu (remainingKeys = "shibu744"): 左栏推进至第 3 段 (段序号 2, 744),
    // 候选列表再次出现 "shi", 因段序号 2 尚未锁定, 不得被段 0 的 "shi" 误标为已锁定。
    let atThirdSegment = RimeContext.t9SegmentLockState(
      in: phonetic,
      remainingKeys: "shibu744")
    XCTAssertEqual(atThirdSegment.lockedBySegmentIndex, [0: "shi", 1: "bu"])
    XCTAssertEqual(atThirdSegment.activeRailSegmentIndex, 2)
    XCTAssertFalse(
      atThirdSegment.isRailSyllableLocked("shi"),
      "第 3 段 shi 尚未锁定, 不应因首段 shi 已锁而被误标为已锁定")
    XCTAssertEqual(
      CandidateBarView.railItemLockStates(
        syllables: railCandidatesFor744, lockState: atThirdSegment),
      [false, false, false, false])

    // 相邻重复音节 (744744 试试): 锁首段 shi 后推进至第 2 段 (段序号 1),
    // 候选音节列表相同, 但段序号变化导致签名变化且第 2 段 shi 不误亮。
    let shiShiBefore = RimeContext.t9SegmentLockState(
      in: "shi'shi", remainingKeys: "744744")
    let shiShiAfter = RimeContext.t9SegmentLockState(
      in: "shi'shi", remainingKeys: "shi744")
    XCTAssertEqual(shiShiAfter.lockedBySegmentIndex, [0: "shi"])
    XCTAssertEqual(shiShiAfter.activeRailSegmentIndex, 1)
    XCTAssertFalse(shiShiAfter.isRailSyllableLocked("shi"))
    XCTAssertNotEqual(
      CandidateBarView.railSignature(
        syllables: railCandidatesFor744, lockState: shiShiBefore),
      CandidateBarView.railSignature(
        syllables: railCandidatesFor744, lockState: shiShiAfter))

    // 正向校验: 仅当当前段序号自身处于 lockedBySegmentIndex 且音节匹配时才标为已锁定。
    let activeSegmentLocked = RimeContext.T9SegmentLockState(
      lockedBySegmentIndex: [0: "shi", 2: "shi"],
      activeRailSegmentIndex: 2)
    XCTAssertEqual(
      CandidateBarView.railItemLockStates(
        syllables: railCandidatesFor744, lockState: activeSegmentLocked),
      [true, false, false, false])
  }

  // MARK: - P1-8: DictTierStore 不在 .userInteractive 队列阻塞等待, 异步预加载完成即生效

  func testDictTierStoreDoesNotBlockUserInteractiveAndAppliesWhenAsyncLoadCompletes() {
    let gate = DispatchSemaphore(value: 0)
    let loadFinished = expectation(description: "async tier table load completes")
    let wordC = "测试冷僻词"
    let hashC = RimeContext.DictTierIndex.fnv1a32(wordC)

    let store = RimeContext.DictTierStore(loader: {
      _ = gate.wait(timeout: .now() + 2.0)
      defer { loadFinished.fulfill() }
      return RimeContext.DictTierIndex(
        aHashes: [],
        aShift: 0,
        cHashes: [hashC],
        cShift: 0,
        dHashes: [],
        exceptions: [:],
        highHashes: [],
        extremeSingleHashes: [])
    })

    // 在 .userInteractive 队列上调用 preloadSynchronouslyForEvaluation 不得阻塞或休眠。
    let interactiveDone = expectation(description: "userInteractive call returns immediately")
    var returnedImmediately = false
    var elapsed: TimeInterval = .infinity
    DispatchQueue.global(qos: .userInteractive).async {
      let start = CFAbsoluteTimeGetCurrent()
      let ready = store.preloadSynchronouslyForEvaluation()
      elapsed = CFAbsoluteTimeGetCurrent() - start
      returnedImmediately = !ready
      interactiveDone.fulfill()
    }
    wait(for: [interactiveDone], timeout: 1.0)
    XCTAssertTrue(returnedImmediately)
    XCTAssertLessThan(
      elapsed, 0.05,
      ".userInteractive 队列不得 sleep 轮询阻塞等待分级表解码")

    // 放行 .userInitiated 后台解码后, 无需休眠轮询, 解码落位即生效。
    gate.signal()
    wait(for: [loadFinished], timeout: 2.0)
    // 与 loadQueue 建立 happens-before 同步点, 确保 index 写入已对当前线程可见。
    XCTAssertTrue(store.preloadSynchronouslyForEvaluation())
    XCTAssertTrue(store.isTierTableLoaded)
    XCTAssertEqual(store.tier(of: wordC), .c)
  }

  // MARK: - P2-1: VC 重建新 RimeContext 时世代号单调对齐, 不低于单例残留世代

  @MainActor
  func testRecreatedRimeContextAlignsGenerationsMonotonicallyWithSingletonPipeline() {
    let oldContext = RimeContext()
    oldContext.alignGenerationsWithPipeline()
    _ = oldContext.beginInputIntent()
    _ = oldContext.beginInputIntent()
    let oldGeneration = oldContext.inputState.generation
    EnginePipelineState.shared.setAppliedInputKeys("74428744")

    let newContext = RimeContext()
    newContext.alignGenerationsWithPipeline()

    XCTAssertGreaterThan(
      newContext.inputState.generation, oldGeneration,
      "VC 重建后的新 RimeContext 世代号必须高于旧实例与单例残留值")
    XCTAssertEqual(
      EnginePipelineState.shared.currentInputGeneration,
      newContext.inputState.generation)
    XCTAssertEqual(EnginePipelineState.shared.appliedInputKeys, "")

    // 旧实例若延迟写入低世代号, 单例不得倒退。
    EnginePipelineState.shared.setInputGeneration(1)
    XCTAssertEqual(
      EnginePipelineState.shared.currentInputGeneration,
      newContext.inputState.generation)
  }
}
