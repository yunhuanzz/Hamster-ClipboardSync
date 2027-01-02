//
//  RimeContext+QiziT9.swift
//  HamsterKeyboardKit
//
//  Strict dual-engine routing extension on RimeContext:
//  - Nine-key (t9) routes 100% to QiziT9Core via MainActor-serialized
//    QiziT9EngineAdapter, consuming immutable SessionSnapshot directly with
//    zero shadow state and zero Swift-side candidate reranking.
//  - 26-key pinyin (rime_ice) and OpenCC simplified/traditional switching
//    remain completely untouched on librime.
//

import Foundation
import HamsterKit
import OSLog

public extension RimeContext {
  /// Active decoding engine chosen strictly by keyboard layout.
  enum ActiveInputEngine: Equatable {
    case rime
    case qiziT9
  }

  /// True when nine-key QiziT9Core owns input handling (Chinese nine-grid, non-ASCII mode).
  @MainActor
  var isQiziT9Active: Bool {
    activeInputEngine == .qiziT9 && !asciiMode
  }

  /// Left-column syllable chips directly from QiziT9Core's latest SessionSnapshot.
  @MainActor
  var qiziLeftSyllableChips: [QiziT9SyllableChipData] {
    guard isQiziT9Active else { return [] }
    return qiziSnapshot.leftSyllables
  }

  /// Preedit view (including C++ precomputed UTF-16 offsets) from QiziT9Core's latest snapshot.
  @MainActor
  var qiziPreeditView: QiziT9PreeditViewData {
    qiziSnapshot.preedit
  }

  /// Switches routing strictly between nine-key QiziT9Core and 26-key librime.
  @MainActor
  func setActiveInputEngine(isNineGrid: Bool) {
    let target: ActiveInputEngine = isNineGrid ? .qiziT9 : .rime
    if activeInputEngine != target {
      if activeInputEngine == .qiziT9 {
        handleQiziT9Reset()
      }
      activeInputEngine = target
    }
    if target == .qiziT9 {
      qiziT9Adapter.refreshSettingsFromDefaults()
    }
  }

  /// Refreshes runtime QiziT9Core config (e.g., FuzzyPinyin switches, LearningFreeze).
  @MainActor
  func refreshQiziT9Settings() {
    qiziT9Adapter.refreshSettingsFromDefaults()
  }

  /// Clears single-step commit undo history (called on cursor move / field switch / punctuation).
  @MainActor
  func clearQiziT9UndoHistory() {
    qiziT9Adapter.clearUndoHistory()
  }

  /// Whether pressing Backspace right now will undo the immediately preceding T9 commit.
  @MainActor
  func canUndoLastQiziCommit() -> Bool {
    guard isQiziT9Active else { return false }
    return qiziT9Adapter.canUndoLastCommit()
  }

  /// Flushes memory-resident UserDB atomically via rename and immediately closes all fds (0xdead10cc safe).
  @MainActor
  func flushQiziT9UserDB() {
    qiziT9Adapter.flushAndCloseUserDB()
  }

  /// Trims transient QiziT9Core caches on didReceiveMemoryWarning() while preserving read-only mmap.
  @MainActor
  func trimQiziT9Memory() {
    qiziT9Adapter.trimMemory()
  }

  /// Injects a custom QiziT9EngineDriving implementation for unit tests.
  @MainActor
  func setQiziT9AdapterForTesting(_ adapter: QiziT9EngineDriving) {
    qiziT9Adapter = adapter
  }

  // MARK: - Input Routing (T9 -> QiziT9Core)

  @MainActor
  func handleQiziT9InputText(_ text: String) -> Bool {
    guard isQiziT9Active else { return false }
    guard text.count == 1, let ch = text.first else { return false }

    let isComposing = !qiziSnapshot.preedit.fullText.isEmpty
    if !isComposing {
      syncQiziExternalContextFromHost()
    }

    if ch >= "2" && ch <= "9", let ascii = ch.asciiValue {
      guard let snapshot = qiziT9Adapter.pushDigit(ascii) else { return false }
      applyQiziSnapshot(snapshot)
      return true
    }

    if ch == "'" {
      guard isComposing else { return false }
      guard let snapshot = qiziT9Adapter.pushSeparator() else { return false }
      applyQiziSnapshot(snapshot)
      return true
    }

    if ch == "@" {
      guard isComposing else { return false }
      guard let snapshot = qiziT9Adapter.pushSeparator() else { return false }
      applyQiziSnapshot(snapshot)
      return true
    }

    if ch == " " {
      guard isComposing else { return false }
      if let top = qiziSnapshot.topCandidates.first {
        guard let snapshot = qiziT9Adapter.selectCandidate(
          candId: top.candId, revisionId: qiziSnapshot.revisionId) else { return false }
        applyQiziSnapshot(snapshot)
        return true
      }
      guard let snapshot = qiziT9Adapter.forceCommit() else { return false }
      applyQiziSnapshot(snapshot)
      return true
    }

    if ch == "\n" || ch == "\r" {
      guard isComposing else { return false }
      guard let snapshot = qiziT9Adapter.forceCommit() else { return false }
      applyQiziSnapshot(snapshot)
      return true
    }

    // Mixed ASCII literal prefix (e.g. "v1" + T9 digits -> literal_prefix_ isolation, F111).
    if let ascii = ch.asciiValue,
       (ascii >= 0x41 && ascii <= 0x5A)
       || (ascii >= 0x61 && ascii <= 0x7A)
       || (isComposing && (ascii == 0x30 || ascii == 0x31)) {
      guard let snapshot = qiziT9Adapter.pushLiteralChar(ascii) else { return false }
      applyQiziSnapshot(snapshot)
      return true
    }

    return false
  }

  @MainActor
  func handleQiziT9InputCode(_ code: Int32) -> Bool {
    guard isQiziT9Active else { return false }
    let isComposing = !qiziSnapshot.preedit.fullText.isEmpty

    switch code {
    case XK_space:
      guard isComposing else { return false }
      if let top = qiziSnapshot.topCandidates.first {
        guard let snapshot = qiziT9Adapter.selectCandidate(
          candId: top.candId, revisionId: qiziSnapshot.revisionId) else { return false }
        applyQiziSnapshot(snapshot)
        return true
      }
      guard let snapshot = qiziT9Adapter.forceCommit() else { return false }
      applyQiziSnapshot(snapshot)
      return true

    case XK_Return:
      guard isComposing else { return false }
      guard let snapshot = qiziT9Adapter.forceCommit() else { return false }
      applyQiziSnapshot(snapshot)
      return true

    case XK_BackSpace:
      let effect = handleQiziT9Backspace()
      return effect != .passThroughBackspace && effect != .none

    default:
      if code >= 0x20 && code < 0x7F, let scalar = UnicodeScalar(Int(code)) {
        return handleQiziT9InputText(String(scalar))
      }
      return false
    }
  }

  /// Selects a QiziT9Core candidate at displayed index (strictly carrying candId + revisionId).
  @MainActor
  func handleQiziT9SelectCandidate(index: Int) {
    guard isQiziT9Active else { return }
    guard index >= 0, index < suggestions.count else { return }
    handleQiziT9SelectDisplayedCandidate(suggestions[index])
  }

  /// Selects a displayed CandidateSuggestion directly by its C++ candId and revisionId.
  @MainActor
  func handleQiziT9SelectDisplayedCandidate(_ suggestion: CandidateSuggestion) {
    guard isQiziT9Active else { return }
    // Handle external suggestions (associations / phrase completion) via existing UI callbacks.
    if externalSuggestionsKind != .none {
      let text = suggestion.text
      let kind = externalSuggestionsKind
      clearExternalSuggestions()
      if kind == .association {
        if let prev = previousCommitText, prev != text {
          AssociationStore.recordLearnedPair(previous: prev, next: text)
        }
        previousCommitText = text
        previousCommitAt = Date()
        onApplyAssociationText?(text)
        showAssociationSuggestions(afterCommit: text)
      }
      return
    }
    guard let candId = suggestion.qiziCandidateId,
          let revId = suggestion.qiziRevisionId else { return }
    guard revId == qiziSnapshot.revisionId else {
      // Stale snapshot tap: discard safely.
      return
    }
    guard let snapshot = qiziT9Adapter.selectCandidate(candId: candId, revisionId: revId) else {
      return
    }
    applyQiziSnapshot(snapshot)
  }

  /// Toggles a left-rail syllable lock directly via C++ (digit_start, syllable_id).
  @MainActor
  func handleQiziT9ToggleSyllableLock(digitStart: UInt16, syllableId: UInt16) {
    guard isQiziT9Active else { return }
    guard let snapshot = qiziT9Adapter.toggleSyllableLock(
      digitStart: digitStart, syllableId: syllableId) else { return }
    applyQiziSnapshot(snapshot)
  }

  /// Convenience lookup when a UI rail item only passes its syllable text.
  @MainActor
  @discardableResult
  func handleQiziT9ToggleSyllableByText(_ text: String) -> Bool {
    guard isQiziT9Active else { return false }
    guard let chip = qiziSnapshot.leftSyllables.first(where: { $0.text == text }) else {
      return false
    }
    handleQiziT9ToggleSyllableLock(digitStart: chip.digitStart, syllableId: chip.syllableId)
    return true
  }

  /// Handles Backspace via QiziT9Core state machine:
  /// - Branch 1: pops locked_segments_ back to pinyin (preserving tail raw_keys_)
  /// - Branch 2: deletes trailing raw key
  /// - Branch 3: triggers UndoLastCommit (ActionEffect.undoCommitted + undoDeleteUtf16Len)
  /// - Branch 4: pops literal_prefix_ or returns .passThroughBackspace
  @MainActor
  @discardableResult
  func handleQiziT9Backspace() -> QiziT9EffectKind {
    guard isQiziT9Active else { return .passThroughBackspace }
    guard let snapshot = qiziT9Adapter.backspace() else { return .passThroughBackspace }
    if snapshot.effect == .passThroughBackspace {
      return .passThroughBackspace
    }
    applyQiziSnapshot(snapshot)
    return snapshot.effect
  }

  /// Resets QiziT9Core session cleanly (clears all 7 state fields & sets clearMarkedText = true).
  @MainActor
  func handleQiziT9Reset() {
    if let snapshot = qiziT9Adapter.reset() {
      applyQiziSnapshot(snapshot)
    } else {
      qiziSnapshot = .empty
      qiziLoadedCandidateCount = 0
      suggestions = []
      commitText = ""
      userInputKey = ""
    }
  }

  /// Force-commits current QiziT9Core composition (e.g. punctuation / voice / return).
  @MainActor
  @discardableResult
  func handleQiziT9ForceCommit() -> String? {
    guard isQiziT9Active, !qiziSnapshot.preedit.fullText.isEmpty else { return nil }
    guard let snapshot = qiziT9Adapter.forceCommit() else { return nil }
    let committed = snapshot.commitText
    applyQiziSnapshot(snapshot)
    return committed.isEmpty ? nil : committed
  }

  /// Revision-locked pagination for expanded candidate grid.
  /// Strictly passes current `revisionId`; discards any empty/stale response.
  @MainActor
  func handleQiziT9FetchNextPage(pageSize: UInt32 = 24) {
    guard isQiziT9Active, externalSuggestionsKind == .none else { return }
    let currentRev = qiziSnapshot.revisionId
    guard currentRev > 0 else { return }
    let offset = qiziLoadedCandidateCount
    guard offset < qiziSnapshot.totalCandidates else { return }

    let more = qiziT9Adapter.fetchCandidates(
      revisionId: currentRev, offset: offset, limit: pageSize)
    // Re-verify revision_id hasn't moved and drop stale/empty pages.
    guard qiziSnapshot.revisionId == currentRev, !more.isEmpty else { return }

    let startIdx = suggestions.count
    let mapped = Self.mapQiziCandidates(
      more, revisionId: currentRev, startIndex: startIdx, markFirstAutocomplete: false)
    qiziLoadedCandidateCount = offset + UInt32(more.count)
    suggestions.append(contentsOf: mapped)
  }

  // MARK: - Snapshot Application (Single Source of Truth)

  @MainActor
  internal func applyQiziSnapshot(_ snapshot: QiziT9SnapshotData) {
    qiziSnapshot = snapshot
    qiziLoadedCandidateCount = UInt32(snapshot.topCandidates.count)
    setExternalSuggestionsKindIfChanged(.none)

    switch snapshot.effect {
    case .committed:
      commitText = snapshot.commitText
      suggestions = []
      if !snapshot.commitText.isEmpty {
        previousCommitText = snapshot.commitText
        previousCommitAt = Date()
      }
      userInputKey = ""
      if !snapshot.commitText.isEmpty {
        showAssociationSuggestions(afterCommit: snapshot.commitText)
      }

    case .undoCommitted:
      commitText = ""
      if snapshot.undoDeleteUtf16Len > 0 {
        onQiziUndoCommitted?(snapshot.undoDeleteUtf16Len)
      }
      suggestions = Self.mapQiziCandidates(
        snapshot.topCandidates,
        revisionId: snapshot.revisionId,
        startIndex: 0,
        markFirstAutocomplete: true)
      userInputKey = snapshot.preedit.fullText

    case .updated:
      commitText = ""
      suggestions = Self.mapQiziCandidates(
        snapshot.topCandidates,
        revisionId: snapshot.revisionId,
        startIndex: 0,
        markFirstAutocomplete: true)
      userInputKey = snapshot.preedit.fullText

    case .none, .passThroughBackspace:
      commitText = ""
      if snapshot.preedit.clearMarkedText || snapshot.preedit.fullText.isEmpty {
        suggestions = []
        userInputKey = ""
      } else {
        suggestions = Self.mapQiziCandidates(
          snapshot.topCandidates,
          revisionId: snapshot.revisionId,
          startIndex: 0,
          markFirstAutocomplete: true)
        userInputKey = snapshot.preedit.fullText
      }
    }
  }

  /// Direct 1:1 mapping from C++ `UnifiedRanker` candidates to UI `CandidateSuggestion`.
  /// Strictly preserves C++ ordering — zero Swift-side reranking or filtering.
  private static func mapQiziCandidates(
    _ candidates: [QiziT9CandidateData],
    revisionId: UInt64,
    startIndex: Int,
    markFirstAutocomplete: Bool
  ) -> [CandidateSuggestion] {
    candidates.enumerated().map { offset, cand in
      let idx = startIndex + offset
      return CandidateSuggestion(
        index: idx,
        label: "\(idx + 1)",
        text: cand.text,
        title: cand.text,
        isAutocomplete: markFirstAutocomplete && idx == 0,
        subtitle: cand.displayPinyin.isEmpty ? nil : cand.displayPinyin,
        qiziCandidateId: cand.candId,
        qiziRevisionId: revisionId
      )
    }
  }

  @MainActor
  private func syncQiziExternalContextFromHost() {
    if let ctx = leftContextProvider?(), !ctx.isEmpty {
      qiziT9Adapter.setExternalContext(String(ctx.suffix(16)))
    } else if let prev = previousCommitText, !prev.isEmpty {
      qiziT9Adapter.setExternalContext(String(prev.suffix(16)))
    }
  }
}
