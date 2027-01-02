//
//  Wave2PR10QiziT9IntegrationTests.swift
//  HamsterKeyboardKitTests
//
//  Wave 2 / PR-10 iOS 接入与状态机关键单测:
//  1. 内嵌编码模式下九键重输清空 markedText（直接消费 C++ PreeditView UTF-16 偏移与 clearMarkedText），
//     绝不误删宿主正文或残留拼音;
//  2. 九键选短词后立即退格，从已锁定段回退到拼音并完整保留尾部待输入数字;
//  3. 九键上屏后立即退格触发 ActionEffect.undoCommitted，按 undo_delete_utf16_len 精确回删宿主已上屏字符
//     （含代理对 Emoji），恢复组字区与候选列表；光标移动/清历史后退格透传给宿主;
//  4. 展开分页 FetchCandidates 严格校验 revision_id，过期响应直接丢弃且零 Swift 侧二次重排;
//  5. 双引擎二选一路由、模糊音位掩码映射、UserDB 沙盒自动降级与 0xdead10cc 生命周期落盘。
//

@testable import HamsterKeyboardKit

import Foundation
import QiziT9Bridge
import UIKit
import XCTest

private final class RecordingPR10TextProxy: NSObject, UITextDocumentProxy {
  enum Event: Equatable {
    case setMarkedText(String, Int, Int)
    case unmarkText
    case insertText(String)
    case deleteBackward
  }

  var committedText: String
  var activeMarkedText: String = ""
  var events: [Event] = []

  var documentContextBeforeInput: String? { committedText + activeMarkedText }
  var documentContextAfterInput: String? = nil
  var selectedText: String? = nil
  var documentInputMode: UITextInputMode? = nil
  var documentIdentifier: UUID = UUID()
  var hasText: Bool { !(committedText.isEmpty && activeMarkedText.isEmpty) }

  init(initialCommittedText: String = "") {
    self.committedText = initialCommittedText
    super.init()
  }

  func adjustTextPosition(byCharacterOffset offset: Int) {}

  func setMarkedText(_ markedText: String, selectedRange: NSRange) {
    events.append(.setMarkedText(markedText, selectedRange.location, selectedRange.length))
    activeMarkedText = markedText
  }

  func unmarkText() {
    events.append(.unmarkText)
    if !activeMarkedText.isEmpty {
      committedText += activeMarkedText
      activeMarkedText = ""
    }
  }

  func insertText(_ text: String) {
    events.append(.insertText(text))
    activeMarkedText = ""
    committedText += text
  }

  func deleteBackward() {
    events.append(.deleteBackward)
    if !activeMarkedText.isEmpty {
      activeMarkedText.removeLast()
    } else if !committedText.isEmpty {
      committedText.removeLast()
    }
  }
}

/// Deterministic `@MainActor` fake implementing `QiziT9EngineDriving` for PR-10 iOS integration tests.
@MainActor
private final class FakeQiziT9Adapter: QiziT9EngineDriving {
  var isReady: Bool = true
  var revision: UInt64 = 0
  var rawDigits: String = ""
  var lockedPrefix: String = ""
  var undoRecord: (commitText: String, rawDigits: String, preedit: String, candidates: [QiziT9CandidateData])?

  var flushCount = 0
  var trimCount = 0
  var clearUndoCount = 0
  var fetchCalls: [(revisionId: UInt64, offset: UInt32, limit: UInt32)] = []
  var pagedCandidatesByRevision: [UInt64: [QiziT9CandidateData]] = [:]
  var onBeforeFetch: (() -> Void)?

  func refreshSettingsFromDefaults() {}
  func setExternalContext(_ utf8LeftContext: String) {}

  func clearUndoHistory() {
    clearUndoCount += 1
    undoRecord = nil
  }

  func canUndoLastCommit() -> Bool {
    undoRecord != nil
  }

  func pushDigit(_ asciiDigit: UInt8) -> QiziT9SnapshotData? {
    undoRecord = nil
    rawDigits.append(Character(UnicodeScalar(asciiDigit)))
    revision += 1
    return makeComposingSnapshot()
  }

  func pushLiteralChar(_ asciiChar: UInt8) -> QiziT9SnapshotData? {
    undoRecord = nil
    rawDigits.append(Character(UnicodeScalar(asciiChar)))
    revision += 1
    return makeComposingSnapshot()
  }

  func pushSeparator() -> QiziT9SnapshotData? {
    revision += 1
    return makeComposingSnapshot()
  }

  func selectCandidate(candId: UInt32, revisionId: UInt64) -> QiziT9SnapshotData? {
    guard revisionId == revision else {
      return makeComposingSnapshot()
    }
    // candId == 2 simulates selecting a 2-char partial short word ("今天") while keeping tail ("tian'qi").
    if candId == 2 {
      lockedPrefix = "今天"
      revision += 1
      let fullText = "今天tian'qi"
      let segs = [
        QiziT9PreeditSegmentData(
          text: "今天", digitStart: 0, digitEnd: 7,
          utf16Offset: 0, utf16Length: 2,
          isLiteralPrefix: false, isConfirmedHanzi: true),
        QiziT9PreeditSegmentData(
          text: "tian", digitStart: 7, digitEnd: 11,
          utf16Offset: 2, utf16Length: 4,
          isLiteralPrefix: false, isConfirmedHanzi: false),
        QiziT9PreeditSegmentData(
          text: "qi", digitStart: 11, digitEnd: 13,
          utf16Offset: 7, utf16Length: 2,
          isLiteralPrefix: false, isConfirmedHanzi: false),
      ]
      return QiziT9SnapshotData(
        revisionId: revision,
        effect: .updated,
        stateRaw: 1,
        preedit: QiziT9PreeditViewData(
          fullText: fullText,
          fullUtf16Len: UInt32(fullText.utf16.count),
          caretUtf16Pos: UInt32(fullText.utf16.count),
          segments: segs,
          clearMarkedText: false),
        leftSyllables: [
          QiziT9SyllableChipData(syllableId: 10, text: "tian", digitStart: 7, digitEnd: 11, isLocked: false),
        ],
        topCandidates: [
          QiziT9CandidateData(candId: 11, text: "天气", displayPinyin: "tian qi", isFullCover: true),
          QiziT9CandidateData(candId: 12, text: "天", displayPinyin: "tian", isFullCover: false),
        ],
        totalCandidates: 2
      )
    }

    // candId == 100 simulates full commit with emoji surrogate pair ("你好😀") to verify UTF-16 rollback.
    let commit = (candId == 100) ? "你好😀" : "今天天气"
    let savedDigits = rawDigits
    let savedPreedit = makePreeditString()
    let savedCands = makeDefaultCandidates()
    undoRecord = (commit, savedDigits, savedPreedit, savedCands)
    rawDigits = ""
    lockedPrefix = ""
    revision += 1
    return QiziT9SnapshotData(
      revisionId: revision,
      effect: .committed,
      stateRaw: 0,
      preedit: .empty,
      commitText: commit,
      leftSyllables: [],
      topCandidates: [],
      totalCandidates: 0
    )
  }

  func toggleSyllableLock(digitStart: UInt16, syllableId: UInt16) -> QiziT9SnapshotData? {
    revision += 1
    return makeComposingSnapshot()
  }

  func backspace() -> QiziT9SnapshotData? {
    // Branch 1: unlock confirmed partial short word back to pinyin while preserving tail digits.
    if !lockedPrefix.isEmpty {
      lockedPrefix = ""
      revision += 1
      return makeComposingSnapshot()
    }
    // Branch 2: delete trailing raw key.
    if !rawDigits.isEmpty {
      rawDigits.removeLast()
      revision += 1
      if rawDigits.isEmpty {
        return QiziT9SnapshotData(
          revisionId: revision,
          effect: .updated,
          stateRaw: 0,
          preedit: .empty
        )
      }
      return makeComposingSnapshot()
    }
    // Branch 3: single-step undo of immediately preceding commit.
    if let record = undoRecord {
      undoRecord = nil
      rawDigits = record.rawDigits
      revision += 1
      return QiziT9SnapshotData(
        revisionId: revision,
        effect: .undoCommitted,
        stateRaw: 1,
        preedit: QiziT9PreeditViewData(
          fullText: record.preedit,
          fullUtf16Len: UInt32(record.preedit.utf16.count),
          caretUtf16Pos: UInt32(record.preedit.utf16.count),
          segments: [],
          clearMarkedText: false),
        commitText: "",
        undoDeleteUtf16Len: UInt32(record.commitText.utf16.count),
        userdbRolledBack: true,
        leftSyllables: [
          QiziT9SyllableChipData(syllableId: 1, text: "jin", digitStart: 0, digitEnd: 3, isLocked: false),
        ],
        topCandidates: record.candidates,
        totalCandidates: UInt32(record.candidates.count)
      )
    }
    // Branch 4: idle pass-through backspace.
    return QiziT9SnapshotData(
      revisionId: revision,
      effect: .passThroughBackspace,
      stateRaw: 0,
      preedit: .empty
    )
  }

  func undoLastCommit() -> QiziT9SnapshotData? {
    backspace()
  }

  func reset() -> QiziT9SnapshotData? {
    rawDigits = ""
    lockedPrefix = ""
    undoRecord = nil
    revision += 1
    return QiziT9SnapshotData(
      revisionId: revision,
      effect: .none,
      stateRaw: 0,
      preedit: .empty
    )
  }

  func forceCommit() -> QiziT9SnapshotData? {
    let commit = lockedPrefix + "今天"
    rawDigits = ""
    lockedPrefix = ""
    revision += 1
    return QiziT9SnapshotData(
      revisionId: revision,
      effect: .committed,
      stateRaw: 0,
      preedit: .empty,
      commitText: commit
    )
  }

  func fetchCandidates(revisionId: UInt64, offset: UInt32, limit: UInt32) -> [QiziT9CandidateData] {
    fetchCalls.append((revisionId, offset, limit))
    onBeforeFetch?()
    guard revisionId == revision else { return [] }
    return pagedCandidatesByRevision[revisionId] ?? []
  }

  func flushAndCloseUserDB() {
    flushCount += 1
  }

  func trimMemory() {
    trimCount += 1
  }

  private func makePreeditString() -> String {
    rawDigits.count >= 4 ? "jin'tian'tian'qi" : rawDigits
  }

  private func makeDefaultCandidates() -> [QiziT9CandidateData] {
    [
      QiziT9CandidateData(candId: 1, text: "今天天气", displayPinyin: "jin tian tian qi", isFullCover: true),
      QiziT9CandidateData(candId: 2, text: "今天", displayPinyin: "jin tian", isFullCover: false),
      QiziT9CandidateData(candId: 100, text: "你好😀", displayPinyin: "ni hao", isFullCover: true),
    ]
  }

  private func makeComposingSnapshot() -> QiziT9SnapshotData {
    let fullText = makePreeditString()
    let cands = makeDefaultCandidates()
    return QiziT9SnapshotData(
      revisionId: revision,
      effect: .updated,
      stateRaw: 1,
      preedit: QiziT9PreeditViewData(
        fullText: fullText,
        fullUtf16Len: UInt32(fullText.utf16.count),
        caretUtf16Pos: UInt32(fullText.utf16.count),
        segments: [
          QiziT9PreeditSegmentData(
            text: fullText, digitStart: 0, digitEnd: UInt16(rawDigits.count),
            utf16Offset: 0, utf16Length: UInt16(fullText.utf16.count),
            isLiteralPrefix: false, isConfirmedHanzi: false),
        ],
        clearMarkedText: false),
      leftSyllables: [
        QiziT9SyllableChipData(syllableId: 1, text: "jin", digitStart: 0, digitEnd: 3, isLocked: false),
        QiziT9SyllableChipData(syllableId: 2, text: "lin", digitStart: 0, digitEnd: 3, isLocked: false),
      ],
      topCandidates: cands,
      totalCandidates: 5
    )
  }
}

final class Wave2PR10QiziT9IntegrationTests: XCTestCase {

  // MARK: - 1. 内嵌模式重输清空 markedText（消费 C++ UTF-16 PreeditView）

  @MainActor
  func testEmbeddedModeResetClearsMarkedTextUsingQiziPreeditViewWithoutDeletingHostText() {
    let proxy = RecordingPR10TextProxy(initialCommittedText: "已有正文")
    let context = RimeContext()
    let adapter = FakeQiziT9Adapter()
    context.setQiziT9AdapterForTesting(adapter)
    context.setActiveInputEngine(isNineGrid: true)

    // 1. 输入九键数字，直接按 C++ PreeditView 同步内嵌 markedText
    XCTAssertTrue(context.tryHandleInputText("5"))
    XCTAssertTrue(context.tryHandleInputText("4"))
    XCTAssertTrue(context.tryHandleInputText("6"))
    XCTAssertTrue(context.tryHandleInputText("8"))
    KeyboardInputViewController.syncEmbeddedMarkedText(
      qiziPreedit: context.qiziPreeditView,
      on: proxy)

    XCTAssertEqual(proxy.activeMarkedText, "jin'tian'tian'qi")
    XCTAssertEqual(
      proxy.events.last,
      .setMarkedText("jin'tian'tian'qi", "jin'tian'tian'qi".utf16.count, 0))

    // 2. 点击重输 -> QiziT9Core 返回 clearMarkedText == true，宿主 markedText 被干净清空
    proxy.events.removeAll()
    context.reset()
    XCTAssertTrue(context.qiziPreeditView.clearMarkedText)
    XCTAssertEqual(context.userInputKey, "")
    XCTAssertTrue(context.suggestions.isEmpty)

    KeyboardInputViewController.syncEmbeddedMarkedText(
      qiziPreedit: context.qiziPreeditView,
      on: proxy)

    XCTAssertEqual(proxy.activeMarkedText, "", "重输后宿主 markedText 必须完全清空")
    XCTAssertEqual(proxy.committedText, "已有正文", "重输绝不得误删宿主原有正文或提交残留拼音")
    XCTAssertEqual(proxy.events, [.setMarkedText("", 0, 0), .unmarkText])
  }

  // MARK: - 2. 选短词后退格回拼音并保留尾部数字

  @MainActor
  func testPartialShortWordSelectionThenBackspaceRestoresPinyinWithTailIntact() {
    let context = RimeContext()
    let adapter = FakeQiziT9Adapter()
    context.setQiziT9AdapterForTesting(adapter)
    context.setActiveInputEngine(isNineGrid: true)

    for ch in ["5", "4", "6", "8"] {
      XCTAssertTrue(context.tryHandleInputText(ch))
    }
    XCTAssertEqual(context.userInputKey, "jin'tian'tian'qi")
    XCTAssertEqual(context.suggestions.map(\.text), ["今天天气", "今天", "你好😀"])

    // 选中第 2 个短词「今天」(candId == 2) -> 前段确认汉字、尾部保留拼音
    context.selectCandidate(index: 1)
    XCTAssertEqual(context.userInputKey, "今天tian'qi")
    XCTAssertEqual(context.suggestions.map(\.text), ["天气", "天"])
    XCTAssertTrue(context.qiziPreeditView.segments.first?.isConfirmedHanzi ?? false)

    // 立即退格 -> 回退「今天」到完整拼音，不丢尾部待输入码
    let effect = context.handleQiziT9Backspace()
    XCTAssertEqual(effect, .updated)
    XCTAssertEqual(context.userInputKey, "jin'tian'tian'qi")
    XCTAssertEqual(context.suggestions.first?.text, "今天天气")
  }

  // MARK: - 3. 上屏后退格触发 kUndoCommitted 精确回删 UTF-16 字符并恢复组字区

  @MainActor
  func testCommitThenImmediateBackspaceTriggersUndoCommittedAndDeletesExactUTF16FromHost() {
    let proxy = RecordingPR10TextProxy(initialCommittedText: "前言：")
    let context = RimeContext()
    let adapter = FakeQiziT9Adapter()
    context.setQiziT9AdapterForTesting(adapter)
    context.setActiveInputEngine(isNineGrid: true)
    context.onQiziUndoCommitted = { utf16Len in
      KeyboardInputViewController.deleteUTF16Backward(utf16Len, on: proxy)
    }

    for ch in ["6", "4", "4", "2"] {
      XCTAssertTrue(context.tryHandleInputText(ch))
    }

    // 选中含 Emoji 代理对的候选「你好😀」(UTF-16 长度为 4，Character 数为 3)
    context.selectCandidate(index: 2)
    XCTAssertEqual(context.commitText, "你好😀")
    XCTAssertEqual(context.userInputKey, "")
    proxy.insertText(context.commitText)
    context.resetCommitText()
    XCTAssertEqual(proxy.committedText, "前言：你好😀")
    XCTAssertTrue(context.canUndoLastQiziCommit())

    // 立即退格 -> ActionEffect.undoCommitted，按 UTF-16 长度 4 精确回删「你好😀」(3 个 Character)，保留「前言：」
    let undoEffect = context.handleQiziT9Backspace()
    XCTAssertEqual(undoEffect, .undoCommitted)
    XCTAssertEqual(proxy.committedText, "前言：", "上屏退格撤销必须精确回删已上屏字符且不伤及前文")
    XCTAssertEqual(context.userInputKey, "jin'tian'tian'qi", "撤销后必须恢复组字区")
    XCTAssertEqual(context.suggestions.first?.text, "今天天气", "撤销后必须恢复候选列表")
    XCTAssertFalse(context.canUndoLastQiziCommit(), "单步撤销消费后不可重复撤销")

    // 光标移动/清历史后退格应透传给宿主
    context.selectCandidate(index: 0)
    proxy.insertText(context.commitText)
    context.resetCommitText()
    context.clearQiziT9UndoHistory()
    XCTAssertFalse(context.canUndoLastQiziCommit())
    XCTAssertEqual(context.handleQiziT9Backspace(), .passThroughBackspace)
  }

  // MARK: - 4. 展开分页严格携带 revision_id 并丢弃过期响应

  @MainActor
  func testFetchNextPageCarriesRevisionIdAndDiscardsStaleResponses() {
    let context = RimeContext()
    let adapter = FakeQiziT9Adapter()
    context.setQiziT9AdapterForTesting(adapter)
    context.setActiveInputEngine(isNineGrid: true)

    for ch in ["5", "4", "6", "8"] {
      XCTAssertTrue(context.tryHandleInputText(ch))
    }
    let currentRev = context.qiziSnapshot.revisionId
    adapter.pagedCandidatesByRevision[currentRev] = [
      QiziT9CandidateData(candId: 20, text: "分页词一", displayPinyin: "fen ye", isFullCover: false),
      QiziT9CandidateData(candId: 21, text: "分页词二", displayPinyin: "fen ye", isFullCover: false),
    ]

    context.handleQiziT9FetchNextPage(pageSize: 24)
    XCTAssertEqual(adapter.fetchCalls.count, 1)
    XCTAssertEqual(adapter.fetchCalls[0].revisionId, currentRev)
    XCTAssertEqual(adapter.fetchCalls[0].offset, 3)
    // 严格保持 C++ 返回顺序，零二次重排
    XCTAssertEqual(
      context.suggestions.map(\.text),
      ["今天天气", "今天", "你好😀", "分页词一", "分页词二"])

    // 模拟分页期间 revision 变更：过期页必须被丢弃
    adapter.pagedCandidatesByRevision[currentRev] = [
      QiziT9CandidateData(candId: 99, text: "过期脏候选", displayPinyin: "", isFullCover: false),
    ]
    adapter.onBeforeFetch = {
      adapter.revision += 1
    }
    context.qiziLoadedCandidateCount = 3
    context.handleQiziT9FetchNextPage(pageSize: 24)
    XCTAssertFalse(
      context.suggestions.map(\.text).contains("过期脏候选"),
      "revision_id 过期时分页响应必须直接丢弃")
  }

  // MARK: - 5. 模糊音映射、UserDB 路径降级与生命周期 0xdead10cc 落盘

  @MainActor
  func testFuzzyOptionsMappingAndUserDBPathFallbackAndLifecycleFlush() throws {
    let flags = QiziT9EngineAdapter.fuzzyOptions(
      fromGroups: ["z_zh", "c_ch", "s_sh", "n_l", "f_h", "an_ang", "en_eng", "in_ing", "r_l"])
    XCTAssertTrue(flags.contains(.zZh))
    XCTAssertTrue(flags.contains(.cCh))
    XCTAssertTrue(flags.contains(.sSh))
    XCTAssertTrue(flags.contains(.nL))
    XCTAssertTrue(flags.contains(.fH))
    XCTAssertTrue(flags.contains(.anAng))
    XCTAssertTrue(flags.contains(.enEng))
    XCTAssertTrue(flags.contains(.inIng))
    XCTAssertTrue(flags.contains(.rL))

    // UserDB 路径降级：App Group 不可写 -> 自动降级至 Application Support -> 均不可写则纯内存 nil
    let tmpBase = FileManager.default.temporaryDirectory
      .appendingPathComponent("QiziT9UserDBFallbackTest_\(UUID().uuidString)", isDirectory: true)
    let appGroupDir = tmpBase.appendingPathComponent("AppGroup", isDirectory: true)
    let appSupportDir = tmpBase.appendingPathComponent("AppSupport", isDirectory: true)
    try FileManager.default.createDirectory(at: appGroupDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpBase) }

    // 1) App Group 可写时优先用 App Group
    let resolvedAppGroup = QiziT9EngineAdapter.resolveWritableUserDBPath(
      appGroupURL: appGroupDir,
      appSupportURL: appSupportDir)
    XCTAssertEqual(
      resolvedAppGroup,
      appGroupDir.appendingPathComponent("QiziT9/userdb.qbin").path)

    // 2) 未开完全访问（App Group 为 nil）自动降级到扩展本地 Application Support
    let resolvedLocal = QiziT9EngineAdapter.resolveWritableUserDBPath(
      appGroupURL: nil,
      appSupportURL: appSupportDir)
    XCTAssertEqual(
      resolvedLocal,
      appSupportDir.appendingPathComponent("QiziT9/userdb.qbin").path)

    // 3) 两者均为空时安全降级为纯内存（nil）
    let resolvedMemoryOnly = QiziT9EngineAdapter.resolveWritableUserDBPath(
      appGroupURL: nil,
      appSupportURL: nil)
    XCTAssertNil(resolvedMemoryOnly)

    // 4) flushUserDictionary(deferred: false) 必须无条件触发 QiziT9Core FlushAndCloseUserDB（防 0xdead10cc）
    let context = RimeContext()
    let adapter = FakeQiziT9Adapter()
    context.setQiziT9AdapterForTesting(adapter)
    context.flushUserDictionary(deferred: false)
    XCTAssertEqual(adapter.flushCount, 1)
  }
}
