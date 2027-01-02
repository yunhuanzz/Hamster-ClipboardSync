//
//  QiziT9EngineAdapter.swift
//  HamsterKeyboardKit
//
//  MainActor-serialized thin Swift facade over QiziT9Bridge (QiziT9Core C++17).
//  - Single-thread isolation: every call into QiziT9EngineResources and
//    QiziT9CompositionSession is strictly @MainActor (zero concurrent access
//    to lock-free QiziT9Core).
//  - Read-only mmap assets are loaded directly from Keyboard Extension (.appex)
//    Bundle (`QiziT9Assets/`), never requiring the host app to launch first.
//  - Writable UserDB prefers App Group shared container, automatically degrading
//    to extension-local `Library/Application Support/QiziT9/userdb.qbin`, and
//    finally pure in-memory when neither is writable.
//  - Zero shadow state and zero candidate reranking.
//

import Foundation
import HamsterKit
import OSLog
import QiziT9Bridge

// MARK: - Immutable Swift Snapshot Value Types

public enum QiziT9EffectKind: UInt8, Equatable {
  case none = 0
  case updated = 1
  case committed = 2
  case undoCommitted = 3
  case passThroughBackspace = 4

  init(bridge: QiziT9ActionEffect) {
    switch bridge {
    case .none: self = .none
    case .updated: self = .updated
    case .committed: self = .committed
    case .undoCommitted: self = .undoCommitted
    case .passThroughBackspace: self = .passThroughBackspace
    @unknown default: self = .none
    }
  }
}

public struct QiziT9PreeditSegmentData: Equatable {
  public let text: String
  public let digitStart: UInt16
  public let digitEnd: UInt16
  public let utf16Offset: UInt16
  public let utf16Length: UInt16
  public let isLiteralPrefix: Bool
  public let isConfirmedHanzi: Bool

  public init(
    text: String,
    digitStart: UInt16,
    digitEnd: UInt16,
    utf16Offset: UInt16,
    utf16Length: UInt16,
    isLiteralPrefix: Bool,
    isConfirmedHanzi: Bool
  ) {
    self.text = text
    self.digitStart = digitStart
    self.digitEnd = digitEnd
    self.utf16Offset = utf16Offset
    self.utf16Length = utf16Length
    self.isLiteralPrefix = isLiteralPrefix
    self.isConfirmedHanzi = isConfirmedHanzi
  }

  init(bridge: QiziT9PreeditSegment) {
    self.text = bridge.text
    self.digitStart = bridge.digitStart
    self.digitEnd = bridge.digitEnd
    self.utf16Offset = bridge.utf16Offset
    self.utf16Length = bridge.utf16Length
    self.isLiteralPrefix = bridge.isLiteralPrefix
    self.isConfirmedHanzi = bridge.isConfirmedHanzi
  }
}

public struct QiziT9PreeditViewData: Equatable {
  public let fullText: String
  public let fullUtf16Len: UInt32
  public let caretUtf16Pos: UInt32
  public let segments: [QiziT9PreeditSegmentData]
  public let clearMarkedText: Bool

  public static let empty = QiziT9PreeditViewData(
    fullText: "",
    fullUtf16Len: 0,
    caretUtf16Pos: 0,
    segments: [],
    clearMarkedText: true
  )

  public init(
    fullText: String,
    fullUtf16Len: UInt32,
    caretUtf16Pos: UInt32,
    segments: [QiziT9PreeditSegmentData],
    clearMarkedText: Bool
  ) {
    self.fullText = fullText
    self.fullUtf16Len = fullUtf16Len
    self.caretUtf16Pos = caretUtf16Pos
    self.segments = segments
    self.clearMarkedText = clearMarkedText
  }

  init(bridge: QiziT9PreeditView) {
    self.fullText = bridge.fullText
    self.fullUtf16Len = bridge.fullUtf16Len
    self.caretUtf16Pos = bridge.caretUtf16Pos
    self.segments = bridge.segments.map { QiziT9PreeditSegmentData(bridge: $0) }
    self.clearMarkedText = bridge.clearMarkedText
  }
}

public struct QiziT9SyllableChipData: Equatable {
  public let syllableId: UInt16
  public let text: String
  public let digitStart: UInt16
  public let digitEnd: UInt16
  public let isLocked: Bool

  public init(
    syllableId: UInt16,
    text: String,
    digitStart: UInt16,
    digitEnd: UInt16,
    isLocked: Bool
  ) {
    self.syllableId = syllableId
    self.text = text
    self.digitStart = digitStart
    self.digitEnd = digitEnd
    self.isLocked = isLocked
  }

  init(bridge: QiziT9SyllableChip) {
    self.syllableId = bridge.syllableId
    self.text = bridge.text
    self.digitStart = bridge.digitStart
    self.digitEnd = bridge.digitEnd
    self.isLocked = bridge.isLocked
  }
}

public struct QiziT9CandidateData: Equatable {
  public let candId: UInt32
  public let text: String
  public let displayPinyin: String
  public let digitStart: UInt16
  public let digitEnd: UInt16
  public let charCount: UInt16
  public let bucketRaw: UInt8
  public let totalScore: Float
  public let isFullCover: Bool
  public let isFallback: Bool
  public let usedFuzzy: Bool
  public let used1Edit: Bool
  public let isPrefixGuaranteed: Bool

  public init(
    candId: UInt32,
    text: String,
    displayPinyin: String = "",
    digitStart: UInt16 = 0,
    digitEnd: UInt16 = 0,
    charCount: UInt16 = 0,
    bucketRaw: UInt8 = 0,
    totalScore: Float = 0,
    isFullCover: Bool = true,
    isFallback: Bool = false,
    usedFuzzy: Bool = false,
    used1Edit: Bool = false,
    isPrefixGuaranteed: Bool = false
  ) {
    self.candId = candId
    self.text = text
    self.displayPinyin = displayPinyin
    self.digitStart = digitStart
    self.digitEnd = digitEnd
    self.charCount = charCount
    self.bucketRaw = bucketRaw
    self.totalScore = totalScore
    self.isFullCover = isFullCover
    self.isFallback = isFallback
    self.usedFuzzy = usedFuzzy
    self.used1Edit = used1Edit
    self.isPrefixGuaranteed = isPrefixGuaranteed
  }

  init(bridge: QiziT9Candidate) {
    self.candId = bridge.candId
    self.text = bridge.text
    self.displayPinyin = bridge.displayPinyin
    self.digitStart = bridge.digitStart
    self.digitEnd = bridge.digitEnd
    self.charCount = bridge.charCount
    self.bucketRaw = bridge.bucket.rawValue
    self.totalScore = bridge.totalScore
    self.isFullCover = bridge.isFullCover
    self.isFallback = bridge.isFallback
    self.usedFuzzy = bridge.usedFuzzy
    self.used1Edit = bridge.used1Edit
    self.isPrefixGuaranteed = bridge.isPrefixGuaranteed
  }
}

public struct QiziT9SnapshotData: Equatable {
  public let revisionId: UInt64
  public let effect: QiziT9EffectKind
  public let stateRaw: UInt8
  public let preedit: QiziT9PreeditViewData
  public let commitText: String
  public let undoDeleteUtf16Len: UInt32
  public let userdbRolledBack: Bool
  public let leftSyllables: [QiziT9SyllableChipData]
  public let topCandidates: [QiziT9CandidateData]
  public let totalCandidates: UInt32
  public let decodeCostUs: UInt32
  public let hitSoftBudget: Bool
  public let hitHardCutoff: Bool

  public static let empty = QiziT9SnapshotData(
    revisionId: 0,
    effect: .none,
    stateRaw: 0,
    preedit: .empty,
    commitText: "",
    undoDeleteUtf16Len: 0,
    userdbRolledBack: false,
    leftSyllables: [],
    topCandidates: [],
    totalCandidates: 0,
    decodeCostUs: 0,
    hitSoftBudget: false,
    hitHardCutoff: false
  )

  public init(
    revisionId: UInt64,
    effect: QiziT9EffectKind,
    stateRaw: UInt8 = 0,
    preedit: QiziT9PreeditViewData,
    commitText: String = "",
    undoDeleteUtf16Len: UInt32 = 0,
    userdbRolledBack: Bool = false,
    leftSyllables: [QiziT9SyllableChipData] = [],
    topCandidates: [QiziT9CandidateData] = [],
    totalCandidates: UInt32 = 0,
    decodeCostUs: UInt32 = 0,
    hitSoftBudget: Bool = false,
    hitHardCutoff: Bool = false
  ) {
    self.revisionId = revisionId
    self.effect = effect
    self.stateRaw = stateRaw
    self.preedit = preedit
    self.commitText = commitText
    self.undoDeleteUtf16Len = undoDeleteUtf16Len
    self.userdbRolledBack = userdbRolledBack
    self.leftSyllables = leftSyllables
    self.topCandidates = topCandidates
    self.totalCandidates = totalCandidates
    self.decodeCostUs = decodeCostUs
    self.hitSoftBudget = hitSoftBudget
    self.hitHardCutoff = hitHardCutoff
  }

  init(bridge: QiziT9SessionSnapshot) {
    self.revisionId = bridge.revisionId
    self.effect = QiziT9EffectKind(bridge: bridge.effect)
    self.stateRaw = bridge.state.rawValue
    self.preedit = QiziT9PreeditViewData(bridge: bridge.preedit)
    self.commitText = bridge.commitText
    self.undoDeleteUtf16Len = bridge.undoDeleteUtf16Len
    self.userdbRolledBack = bridge.userdbRolledBack
    self.leftSyllables = bridge.leftSyllables.map { QiziT9SyllableChipData(bridge: $0) }
    self.topCandidates = bridge.topCandidates.map { QiziT9CandidateData(bridge: $0) }
    self.totalCandidates = bridge.totalCandidates
    self.decodeCostUs = bridge.decodeCostUs
    self.hitSoftBudget = bridge.hitSoftBudget
    self.hitHardCutoff = bridge.hitHardCutoff
  }
}

// MARK: - Protocol for MainActor QiziT9 Session Driving & Unit Testing

@MainActor
public protocol QiziT9EngineDriving: AnyObject {
  var isReady: Bool { get }
  func refreshSettingsFromDefaults()
  func setExternalContext(_ utf8LeftContext: String)
  func clearUndoHistory()
  func canUndoLastCommit() -> Bool
  func pushDigit(_ asciiDigit: UInt8) -> QiziT9SnapshotData?
  func pushLiteralChar(_ asciiChar: UInt8) -> QiziT9SnapshotData?
  func pushSeparator() -> QiziT9SnapshotData?
  func selectCandidate(candId: UInt32, revisionId: UInt64) -> QiziT9SnapshotData?
  func toggleSyllableLock(digitStart: UInt16, syllableId: UInt16) -> QiziT9SnapshotData?
  func backspace() -> QiziT9SnapshotData?
  func undoLastCommit() -> QiziT9SnapshotData?
  func reset() -> QiziT9SnapshotData?
  func forceCommit() -> QiziT9SnapshotData?
  func fetchCandidates(revisionId: UInt64, offset: UInt32, limit: UInt32) -> [QiziT9CandidateData]
  func flushAndCloseUserDB()
  func trimMemory()
}

// MARK: - MainActor QiziT9EngineAdapter

/// Strictly `@MainActor` adapter owning the process-wide read-only `QiziT9EngineResources`
/// (mmap'd once from `.appex`) and per-context `QiziT9CompositionSession`.
/// Never calls `fatalError` when assets are absent; logs and degrades safely.
@MainActor
public final class QiziT9EngineAdapter: QiziT9EngineDriving {
  public static let assetsSubdirectory = "QiziT9Assets"
  public static let coreDictFileName = "qizi_core.qdict"
  public static let fallbackDictFileName = "qizi_fallback.qdict"
  public static let kenlmFileName = "qizi_chat.klm"
  public static let userDBFileName = "userdb.qbin"

  /// Process-wide immutable mmap resources shared across keyboard VC rebuilds
  /// on `@MainActor`.
  private static var sharedResources: QiziT9EngineResources?
  private static var didAttemptLoad = false

  private var resources: QiziT9EngineResources?
  private var session: QiziT9CompositionSession?

  public var isReady: Bool {
    session != nil
  }

  public init() {
    ensureLoaded()
  }

  // MARK: - Fuzzy Settings Mapping

  public static func fuzzyOptions(fromGroups groups: [String]) -> QiziT9FuzzyOptions {
    var flags: QiziT9FuzzyOptions = []
    for group in groups {
      switch group {
      case "z_zh": flags.insert(.zZh)
      case "c_ch": flags.insert(.cCh)
      case "s_sh": flags.insert(.sSh)
      case "n_l": flags.insert(.nL)
      case "f_h": flags.insert(.fH)
      case "an_ang": flags.insert(.anAng)
      case "en_eng": flags.insert(.enEng)
      case "in_ing": flags.insert(.inIng)
      case "r_l": flags.insert(.rL)
      default: break
      }
    }
    return flags
  }

  private static func buildCurrentConfig() -> QiziT9EngineConfig {
    let config = QiziT9EngineConfig()
    config.fuzzyFlags = fuzzyOptions(fromGroups: FuzzyPinyin.selectedGroups)
    config.readOnlyIsolated = false
    config.enableContextBias = true
    config.enableUserLearning = !LearningFreeze.isFrozen
    config.enable1EditAdjSub = true
    config.enable1EditOmission = true
    return config
  }

  // MARK: - Read-Only Asset & Writable UserDB Path Resolution

  public struct ResolvedAssetPaths: Equatable {
    public let coreDictPath: String
    public let fallbackDictPath: String
    public let kenlmPath: String
  }

  /// Locates read-only mmap assets bundled inside Keyboard Extension (`.appex`).
  /// Does not rely on the host app having launched first.
  public static func resolveReadOnlyAssetPaths(
    bundle: Bundle = .main,
    fileManager: FileManager = .default
  ) -> ResolvedAssetPaths? {
    var candidateDirs: [URL] = [
      bundle.bundleURL.appendingPathComponent(assetsSubdirectory, isDirectory: true),
      bundle.bundleURL,
    ]
    if let resourceURL = bundle.resourceURL {
      candidateDirs.append(resourceURL.appendingPathComponent(assetsSubdirectory, isDirectory: true))
      candidateDirs.append(resourceURL)
    }
    if let plugInsURL = bundle.builtInPlugInsURL {
      candidateDirs.append(
        plugInsURL
          .appendingPathComponent("HamsterKeyboard.appex", isDirectory: true)
          .appendingPathComponent(assetsSubdirectory, isDirectory: true)
      )
    }

    for dir in candidateDirs {
      let coreURL = dir.appendingPathComponent(coreDictFileName)
      let fallbackURL = dir.appendingPathComponent(fallbackDictFileName)
      let kenlmURL = dir.appendingPathComponent(kenlmFileName)
      if fileManager.fileExists(atPath: coreURL.path),
         fileManager.fileExists(atPath: fallbackURL.path),
         fileManager.fileExists(atPath: kenlmURL.path) {
        return ResolvedAssetPaths(
          coreDictPath: coreURL.path,
          fallbackDictPath: fallbackURL.path,
          kenlmPath: kenlmURL.path
        )
      }
    }
    return nil
  }

  /// Resolves writable `userdb.qbin` path:
  /// 1) App Group shared container (`<appGroup>/QiziT9/userdb.qbin`) when writable;
  /// 2) Extension-local `Library/Application Support/QiziT9/userdb.qbin` when App Group
  ///    is unavailable or read-only (e.g. "Allow Full Access" disabled);
  /// 3) `nil` (pure in-memory UserDB) when neither directory is writable.
  public static func resolveWritableUserDBPath(
    appGroupURL: URL? = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName),
    appSupportURL: URL? = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask).first,
    fileManager: FileManager = .default
  ) -> String? {
    let candidates: [(label: String, baseDir: URL)] = [
      appGroupURL.map { ("AppGroup", $0.appendingPathComponent("QiziT9", isDirectory: true)) },
      appSupportURL.map { ("ApplicationSupport", $0.appendingPathComponent("QiziT9", isDirectory: true)) },
    ].compactMap { $0 }

    for candidate in candidates {
      if ensureDirectoryWritable(candidate.baseDir, fileManager: fileManager) {
        let path = candidate.baseDir.appendingPathComponent(userDBFileName).path
        Logger.statistics.info("QiziT9 UserDB path resolved (\(candidate.label)): \(path)")
        return path
      }
      Logger.statistics.warning(
        "QiziT9 UserDB candidate (\(candidate.label)) not writable: \(candidate.baseDir.path)")
    }

    Logger.statistics.warning("QiziT9 UserDB falling back to pure in-memory mode (no writable dir)")
    return nil
  }

  private static func ensureDirectoryWritable(_ dir: URL, fileManager: FileManager) -> Bool {
    do {
      if !fileManager.fileExists(atPath: dir.path) {
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
      }
      let probe = dir.appendingPathComponent(".qizi_write_probe_\(UUID().uuidString)")
      try Data([0x51]).write(to: probe, options: .atomic)
      try? fileManager.removeItem(at: probe)
      return true
    } catch {
      return false
    }
  }

  // MARK: - Initialization & Lifecycle

  @discardableResult
  public func ensureLoaded() -> Bool {
    if session != nil {
      return true
    }
    if let existing = Self.sharedResources {
      resources = existing
      session = QiziT9CompositionSession(resources: existing, config: Self.buildCurrentConfig())
      return true
    }
    guard !Self.didAttemptLoad else {
      return false
    }
    Self.didAttemptLoad = true

    guard let assetPaths = Self.resolveReadOnlyAssetPaths() else {
      Logger.statistics.error(
        "QiziT9Core read-only assets missing in bundle (\(Self.assetsSubdirectory)); T9 engine degraded safely")
      return false
    }

    let userDBPath = Self.resolveWritableUserDBPath()
    do {
      let loaded = try QiziT9EngineResources.load(
        coreDictPath: assetPaths.coreDictPath,
        fallbackDictPath: assetPaths.fallbackDictPath,
        kenlmPath: assetPaths.kenlmPath,
        userDbPath: userDBPath
      )
      Self.sharedResources = loaded
      resources = loaded
      session = QiziT9CompositionSession(resources: loaded, config: Self.buildCurrentConfig())
      Logger.statistics.info("QiziT9Core loaded successfully (mmap read-only assets)")
      return true
    } catch {
      Logger.statistics.error(
        "QiziT9Core EngineResources.load failed: \(error.localizedDescription); degraded safely")
      return false
    }
  }

  public func refreshSettingsFromDefaults() {
    guard ensureLoaded(), let session else { return }
    session.updateConfig(Self.buildCurrentConfig())
  }

  public func setExternalContext(_ utf8LeftContext: String) {
    guard let session else { return }
    session.setExternalContext(utf8LeftContext)
  }

  public func clearUndoHistory() {
    session?.clearUndoHistory()
  }

  public func canUndoLastCommit() -> Bool {
    session?.canUndoLastCommit() ?? false
  }

  public func pushDigit(_ asciiDigit: UInt8) -> QiziT9SnapshotData? {
    guard ensureLoaded(), let session else { return nil }
    return QiziT9SnapshotData(bridge: session.pushDigit(asciiDigit))
  }

  public func pushLiteralChar(_ asciiChar: UInt8) -> QiziT9SnapshotData? {
    guard ensureLoaded(), let session else { return nil }
    return QiziT9SnapshotData(bridge: session.pushLiteralChar(asciiChar))
  }

  public func pushSeparator() -> QiziT9SnapshotData? {
    guard ensureLoaded(), let session else { return nil }
    return QiziT9SnapshotData(bridge: session.pushSeparator())
  }

  public func selectCandidate(candId: UInt32, revisionId: UInt64) -> QiziT9SnapshotData? {
    guard let session else { return nil }
    return QiziT9SnapshotData(
      bridge: session.selectCandidate(candId: candId, revisionId: revisionId)
    )
  }

  public func toggleSyllableLock(digitStart: UInt16, syllableId: UInt16) -> QiziT9SnapshotData? {
    guard let session else { return nil }
    return QiziT9SnapshotData(
      bridge: session.toggleSyllableLock(digitStart: digitStart, syllableId: syllableId)
    )
  }

  public func backspace() -> QiziT9SnapshotData? {
    guard let session else { return nil }
    return QiziT9SnapshotData(bridge: session.backspace())
  }

  public func undoLastCommit() -> QiziT9SnapshotData? {
    guard let session else { return nil }
    return QiziT9SnapshotData(bridge: session.undoLastCommit())
  }

  public func reset() -> QiziT9SnapshotData? {
    guard let session else { return nil }
    return QiziT9SnapshotData(bridge: session.reset())
  }

  public func forceCommit() -> QiziT9SnapshotData? {
    guard let session else { return nil }
    return QiziT9SnapshotData(bridge: session.forceCommit())
  }

  public func fetchCandidates(
    revisionId: UInt64,
    offset: UInt32,
    limit: UInt32
  ) -> [QiziT9CandidateData] {
    guard let session else { return [] }
    return session
      .fetchCandidates(revisionId: revisionId, offset: offset, limit: limit)
      .map { QiziT9CandidateData(bridge: $0) }
  }

  public func flushAndCloseUserDB() {
    guard let res = resources ?? Self.sharedResources else { return }
    do {
      try res.flushAndCloseUserDB()
    } catch {
      Logger.statistics.error("QiziT9Core flushAndCloseUserDB failed: \(error.localizedDescription)")
    }
  }

  public func trimMemory() {
    (resources ?? Self.sharedResources)?.trimMemory()
  }
}
