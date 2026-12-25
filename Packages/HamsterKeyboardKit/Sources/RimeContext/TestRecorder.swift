//
//  TestRecorder.swift
//  HamsterKeyboardKit
//
//  双端一致性测试记录器 (临时功能, 默认关)。
//  设计: qizi-harness/CONSISTENCY-RECORDER.md schema v1.1。
//  开关: 设置「输入统计」页「一致性测试记录」
//  (UserDefaults.hamster.consistencyRecorderEnabled)。
//  开启期间: 记录每步操作 + 操作后内部状态到内存环形
//  缓冲 (上限 5000 步), 学习写入冻结 (LearningFreeze);
//  键盘收起 / 每 500 步 / 关开关被观测到时, 后台编码
//  写 App Group 容器根 qizi-consistency-trace.json,
//  设置页导出按钮分享为 qizi-consistency-<时间>.json。
//  仅本机、无网络。记录含真实输入内容, 开关文案明示。
//
//  钩子清单 (删除记录器时逐处摘除, 共 9 处):
//   1. RimeContext.suggestions didSet -> candidatePublished
//   2. tryHandleInputText 入口 beginOp/endOp
//   3. selectCandidate 入口 beginOp/endOp
//   4. deleteBackward 入口 beginOp/endOp
//   5. tryHandleReplaceRemainingInputTexts 入口 beginOp/endOp
//   6. loadMoreCandidatesForExpandedView 入口 beginOp/endOp
//   7. EnginePipeline.enqueueEngineOperation 捕获/恢复
//      operationId (异步事件关联, v1.1)
//   8. VC.insertTextPatch -> noteCommitted (提交去重)
//      VC.deleteBackwardNow 文档删除 -> noteDocumentDelete
//      VC.viewWillDisappear -> flush
//   9. RimeContext.startNow userdb 临时副本 +
//      flushUserDictionary 冻结短路
//  热路径 (关开关时): 每钩子一次 defaults Bool 读 +
//  guard 返回; 开开关时只 append 结构体, 无磁盘/编码/
//  日志 (编码落盘在后台队列, 键盘收起或攒满 500 步)。
//
//  已知近似 (对比器侧已标注): uiCandidates 取显示候选
//  前 6 (候选栏实际可见数随宽度变, RimeContext 层拿
//  不到); rawCandidates 为引擎当前页 (与 Linux 模拟器
//  同口径); committedTotal 为 insertTextPatch 累积减
//  文档退格, 成对符号等特殊删除可能差一两字。
//

import Foundation
import HamsterKit
import RimeKit

// MARK: - PURE-CORE-BEGIN (仅 Foundation, Linux 可 typecheck/单测)

/// trace schema v1.1 类型。字段口径见设计文件, 改字段
/// 必须同步 Linux 对比器 (consistency/compare.py)。
public enum TestRecorderSchema {
  public struct Candidate: Codable {
    public var displayIndex: Int
    public var rawIndex: Int
    public var text: String
    public var title: String
    public var comment: String
  }

  public struct Segment: Codable {
    public var syllable: String
    public var digitSpan: [Int]
    public var locked: Bool
  }

  public struct State: Codable {
    public var inputDigits: String
    public var preedit: String
    public var t9UserInputKey: String
    public var segments: [Segment]
    public var selectedSyllables: [String]
    public var committedDelta: String
    public var committedTotal: String
    public var remainingDigits: String
    public var remainingPinyin: String
    public var sidebar: [String]
    public var sidebarTargetSegment: Int
    public var candidates: [Candidate]
    public var rawCandidates: [Candidate]
    public var uiCandidates: [Candidate]
    public var composing: Bool
    public var cursorOffset: Int
    public var generation: Int
    public var lastCommitSeq: Int
  }

  public struct ExecutedCall: Codable {
    public var call: String
    public var args: [String: String]
    public var result: String
  }

  public struct Event: Codable {
    public var type: String
    public var generation: Int
    public var phase: String  // synchronous / asynchronous
  }

  public struct Step: Codable {
    public var operationId: Int
    public var tMs: Int
    public var op: [String: String]
    public var executedCalls: [ExecutedCall]
    public var events: [Event]
    public var settled: Bool
    public var finalState: State
  }

  public struct LearningSummary: Codable {
    public var frozenDuringRecording: Bool
    public var memoryWords: Int
    public var suppressions: Int
    public var seedVersion: String
    public var snapshotHash: String?
    public var snapshotIncluded: Bool
  }

  public struct Header: Codable {
    public var appVersion: String
    public var build: String
    public var gitCommit: String
    public var recordedAt: String
    public var deviceModel: String
    public var iosVersion: String
    public var layout: String
    public var rimeSchema: String
    public var librimeVersion: String
    public var settings: [String: Bool]
    public var learning: LearningSummary
    /// 设备实际资源文件 sha256, 算不到为 nil (对比器报缺失)。
    public var resources: [String: String?]
    public var truncated: Bool
    public var notes: [String]
  }

  public struct Trace: Codable {
    public var schemaVersion: Int
    public var kind: String
    public var header: Header
    public var initialState: State
    public var steps: [Step]
  }

  /// 段表 -> digitSpan/locked/target 推导 (纯函数)。
  /// locked 口径与 sidebarTapTarget/模拟器一致: remainingKeys
  /// 前导字母覆盖的段为已锁定; 全字母剩余 = 未锁定
  /// (26 键形态)。digitSpan 按音节 T9 码长累加,
  /// 数字段按段长。
  public static func segmentStates(
    segments: [String], remainingKeys: String,
    t9DigitCount: (String) -> Int
  ) -> (segments: [Segment], targetIndex: Int) {
    let leadingLetters = remainingKeys.prefix {
      $0 >= "a" && $0 <= "z"
    }.count
    let lockedCount = leadingLetters < remainingKeys.count
      ? leadingLetters : 0
    var covered = 0
    var spanStart = 0
    var result: [Segment] = []
    var targetIndex = -1
    for (i, seg) in segments.enumerated() {
      let isDigit = !seg.isEmpty && seg.allSatisfy { $0.isNumber }
      let spanLen = isDigit ? seg.count : t9DigitCount(seg)
      let locked = covered < lockedCount
      if !locked && targetIndex < 0 { targetIndex = i }
      result.append(Segment(
        syllable: seg, digitSpan: [spanStart, spanStart + spanLen],
        locked: locked))
      covered += seg.count
      spanStart += spanLen
    }
    return (result, targetIndex)
  }
}

/// 环形缓冲: 超上限丢最旧并置 truncated。
public struct TestRecorderRingBuffer<Element> {
  public let capacity: Int
  public private(set) var elements: [Element] = []
  public private(set) var truncated = false

  public init(capacity: Int) { self.capacity = capacity }

  public mutating func append(_ element: Element) {
    elements.append(element)
    if elements.count > capacity {
      elements.removeFirst(elements.count - capacity)
      truncated = true
    }
  }

  public mutating func removeAll() {
    elements.removeAll()
    truncated = false
  }
}

/// 提交累积与去重: 每次真实上屏 (insertTextPatch) 分配
/// 递增 commitSeq; 同一次提交伴随多次候选发布不会重复
/// 计数, 因为发布路径不经过这里。delta 按步起始快照算。
public struct TestRecorderCommitTracker {
  public private(set) var total = ""
  public private(set) var seq = 0

  public init() {}

  public mutating func noteCommitted(_ text: String) {
    guard !text.isEmpty else { return }
    total += text
    seq += 1
  }

  public mutating func noteDocumentDeleteBackward() {
    if !total.isEmpty { total.removeLast() }
  }

  public func delta(since snapshot: String) -> String {
    total.hasPrefix(snapshot)
      ? String(total.dropFirst(snapshot.count)) : total
  }

  public mutating func reset() {
    total = ""
    seq = 0
  }
}

// MARK: - PURE-CORE-END

/// 记录器本体。所有入口先查开关, 关时零成本返回。
/// 线程: 钩子都在主线程 (op 入口/发布/VC), 内部仍用
/// 锁保护, flush 编码在后台队列拿快照副本。
public final class TestRecorder {
  public static let shared = TestRecorder()

  public static let maxSteps = 5000
  public static let maxEventsPerStep = 20
  public static let candidateCap = 30
  public static let uiCandidateCap = 6
  public static let flushEverySteps = 500
  public static let traceFileName = "qizi-consistency-trace.json"

  private let lock = NSLock()
  private var sessionActive = false
  private var sessionStartedAt = Date()
  private var nextOperationId = 0
  private var currentOperationId: Int?
  private var executingOperationId: Int?
  private var opCallDepth = 0
  private var steps = TestRecorderRingBuffer<TestRecorderSchema.Step>(
    capacity: TestRecorder.maxSteps)
  private var initialState: TestRecorderSchema.State?
  private var pendingStep: PendingStep?
  private var commits = TestRecorderCommitTracker()
  private weak var context: RimeContext?
  private var stepsSinceFlush = 0

  private struct PendingStep {
    var operationId: Int
    var tMs: Int
    var op: [String: String]
    var executedCalls: [TestRecorderSchema.ExecutedCall]
    var events: [TestRecorderSchema.Event] = []
    var lastState: TestRecorderSchema.State?
    var committedTotalAtStart: String
  }

  private init() {}

  public var isEnabled: Bool {
    UserDefaults.hamster.consistencyRecorderEnabled
  }

  // MARK: 会话

  /// 开关边沿处理: 关->开起新会话 (清缓冲/提交累积),
  /// 开->关 flush 并停。每个钩子入口先调。
  private func syncSessionLocked() {
    if isEnabled && !sessionActive {
      sessionActive = true
      sessionStartedAt = Date()
      nextOperationId = 0
      currentOperationId = nil
      executingOperationId = nil
      steps.removeAll()
      initialState = nil
      pendingStep = nil
      commits.reset()
      stepsSinceFlush = 0
    } else if !isEnabled && sessionActive {
      sessionActive = false
      flushLocked(final: true)
    }
  }

  // MARK: op 生命周期

  /// op 入口调用 (主线程)。返回 operationId (关时 nil)。
  /// op 字典值统一 String, 与 Linux 模拟器 JSONL 同口径;
  /// 数字字段对比器侧转 Int。
  @MainActor
  @discardableResult
  public func beginOp(
    _ op: [String: String],
    call: String, args: [String: String],
    context: RimeContext
  ) -> Int? {
    lock.lock()
    defer { lock.unlock() }
    syncSessionLocked()
    guard sessionActive else { return nil }
    self.context = context
    if opCallDepth > 0, var pending = pendingStep {
      // 嵌套调用 (如空格路径内调 selectCandidate):
      // 不新建步, 内部调用记进当前步 executedCalls。
      pending.executedCalls.append(
        .init(call: call, args: args, result: "nested"))
      pendingStep = pending
      opCallDepth += 1
      return pending.operationId
    }
    finalizePendingLocked()
    if initialState == nil {
      initialState = captureStateLocked(context)
    }
    nextOperationId += 1
    let id = nextOperationId
    currentOperationId = id
    opCallDepth += 1
    pendingStep = PendingStep(
      operationId: id,
      tMs: Int(Date().timeIntervalSince(sessionStartedAt) * 1000),
      op: op,
      executedCalls: [.init(call: call, args: args, result: "")],
      committedTotalAtStart: commits.total)
    return id
  }

  public func endOp() {
    lock.lock()
    defer { lock.unlock() }
    if opCallDepth > 0 { opCallDepth -= 1 }
    // 不在这里 finalize: 异步发布可能随后到达, 归到本步
    // events; 下一个 beginOp 或 flush 时才定稿 finalState。
  }

  /// 异步任务创建时捕获的 operationId (enqueue 钩子读)。
  public var capturedOperationId: Int? {
    lock.lock()
    defer { lock.unlock() }
    return sessionActive ? currentOperationId : nil
  }

  /// 异步主线程段执行期间恢复归属 (enqueue 钩子包 main)。
  public func withOperation<T>(_ id: Int?, _ body: () -> T) -> T {
    lock.lock()
    let previous = executingOperationId
    if sessionActive { executingOperationId = id }
    lock.unlock()
    defer {
      lock.lock()
      executingOperationId = previous
      lock.unlock()
    }
    return body()
  }

  // MARK: 候选发布 (suggestions didSet)

  @MainActor
  public func candidatePublished(context: RimeContext) {
    lock.lock()
    defer { lock.unlock() }
    syncSessionLocked()
    guard sessionActive else { return }
    self.context = context
    let state = captureStateLocked(context)
    if initialState == nil { initialState = state }
    guard var pending = pendingStep else {
      // 无 op 归属的发布 (启动/联想刷新): 只更新
      // initialState 候选, 不造步。
      return
    }
    let owner = executingOperationId ?? currentOperationId
    guard owner == pending.operationId else {
      // 过期异步发布 (属于更早 op): 记到当前步 events
      // 并标注 phase, 对比器靠 generation 识别错位;
      // 不覆盖 finalState 候选以外的状态字段由定稿决定。
      if pending.events.count < Self.maxEventsPerStep {
        pending.events.append(.init(
          type: "candidate_update_stale",
          generation: state.generation, phase: "asynchronous"))
      }
      pendingStep = pending
      return
    }
    if pending.events.count < Self.maxEventsPerStep {
      pending.events.append(.init(
        type: "candidate_update",
        generation: state.generation,
        phase: opCallDepth > 0 ? "synchronous" : "asynchronous"))
    }
    pending.lastState = state
    pendingStep = pending
  }

  // MARK: 提交 (VC insertTextPatch / 文档退格)

  public func noteCommitted(_ text: String) {
    lock.lock()
    defer { lock.unlock() }
    syncSessionLocked()
    guard sessionActive else { return }
    commits.noteCommitted(text)
  }

  public func noteDocumentDeleteBackward() {
    lock.lock()
    defer { lock.unlock() }
    guard sessionActive else { return }
    commits.noteDocumentDeleteBackward()
  }

  // MARK: 定稿与落盘

  @MainActor
  private func finalizePendingLocked() {
    guard let pending = pendingStep else { return }
    pendingStep = nil
    let state = pending.lastState
      ?? context.map { captureStateLocked($0) }
      ?? initialState
    guard var finalState = state else { return }
    finalState.committedTotal = commits.total
    finalState.committedDelta = commits.delta(
      since: pending.committedTotalAtStart)
    finalState.lastCommitSeq = commits.seq
    let settled = context.map {
      $0.candidateFetchInFlightToken == nil && !$0.hasPendingEngineWork
    } ?? true
    steps.append(.init(
      operationId: pending.operationId, tMs: pending.tMs,
      op: pending.op, executedCalls: pending.executedCalls,
      events: pending.events, settled: settled,
      finalState: finalState))
    stepsSinceFlush += 1
    if stepsSinceFlush >= Self.flushEverySteps {
      stepsSinceFlush = 0
      flushLocked(final: false)
    }
  }

  /// 键盘收起 / 设置导出前调用: 定稿当前步并落盘。
  @MainActor
  public func flush() {
    lock.lock()
    defer { lock.unlock() }
    syncSessionLocked()
    guard sessionActive else { return }
    finalizePendingLocked()
    flushLocked(final: false)
  }

  private func flushLocked(final: Bool) {
    guard let initialState, !steps.elements.isEmpty else { return }
    let snapshotSteps = steps.elements
    let truncated = steps.truncated
    let startedAt = sessionStartedAt
    let schemaId = context?.currentSchema?.schemaId ?? "unknown"
    DispatchQueue.global(qos: .utility).async {
      let trace = TestRecorderSchema.Trace(
        schemaVersion: 1,
        kind: "qizi-consistency-trace",
        header: Self.makeHeader(
          startedAt: startedAt, schemaId: schemaId,
          truncated: truncated),
        initialState: initialState,
        steps: snapshotSteps)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      guard let data = try? encoder.encode(trace),
            let url = Self.traceFileURL else { return }
      try? data.write(to: url, options: .atomic)
    }
    _ = final
  }

  public static var traceFileURL: URL? {
    FileManager.default
      .containerURL(
        forSecurityApplicationGroupIdentifier:
          HamsterConstants.appGroupName)?
      .appendingPathComponent(traceFileName)
  }

  // MARK: 状态捕获 (与 Linux 模拟器 captureState 同口径)

  @MainActor
  private func captureStateLocked(
    _ ctx: RimeContext
  ) -> TestRecorderSchema.State {
    // 边栏列表现算 (与 UI 刷新同口径, 会更新点选快照)。
    let sidebar = ctx.getPinyinCandidates()
    let preedit = ctx.rimeContext?.composition.preedit ?? ""
    let segments = RimeContext.displaySegments(
      preedit: preedit, candidates: ctx.suggestions).segments
    let (_, remainingKeys) = ctx.sidebarRemainder()
    let derived = TestRecorderSchema.segmentStates(
      segments: segments, remainingKeys: remainingKeys,
      t9DigitCount: { RimeContext.t9DigitCode($0).count })
    let remainingPinyin = derived.targetIndex >= 0
      ? segments[derived.targetIndex...].joined(separator: "'") : ""
    let candidates = ctx.suggestions.prefix(Self.candidateCap)
      .enumerated().map { i, s in
        TestRecorderSchema.Candidate(
          displayIndex: i, rawIndex: s.index, text: s.text,
          title: s.title, comment: s.subtitle ?? "")
      }
    var rawCandidates: [TestRecorderSchema.Candidate] = []
    if let menu = ctx.rimeContext?.menu {
      let base = Int(menu.pageSize * menu.pageNo)
      rawCandidates = menu.candidates.prefix(Self.candidateCap)
        .enumerated().map { i, c in
          TestRecorderSchema.Candidate(
            displayIndex: i, rawIndex: base + i,
            text: c.text ?? "", title: c.text ?? "",
            comment: c.comment ?? "")
        }
    }
    return TestRecorderSchema.State(
      inputDigits: ctx.getInputKeys(),
      preedit: preedit,
      t9UserInputKey: ctx.t9UserInputKey,
      segments: derived.segments,
      selectedSyllables: derived.segments
        .filter { $0.locked }.map { $0.syllable },
      committedDelta: "",
      committedTotal: commits.total,
      remainingDigits: remainingKeys,
      remainingPinyin: remainingPinyin,
      sidebar: sidebar,
      sidebarTargetSegment: derived.targetIndex,
      candidates: candidates,
      rawCandidates: rawCandidates,
      uiCandidates: Array(candidates.prefix(Self.uiCandidateCap)),
      composing: Rime.shared.status().isComposing,
      cursorOffset: ctx.getCaretPosition(),
      generation: ctx.candidateFetchToken,
      lastCommitSeq: commits.seq)
  }

  // MARK: 导出头 (flush 后台队列算, 不进热路径)

  private static func makeHeader(
    startedAt: Date, schemaId: String, truncated: Bool
  ) -> TestRecorderSchema.Header {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    let info = Bundle.main.infoDictionary ?? [:]
    let journalHash = LearnedWordJournal.fileURL.flatMap {
      FileManager.default.sha256(filePath: $0.path)
    }
    return .init(
      appVersion: AppInfo.appVersion,
      build: info["CFBundleVersion"] as? String ?? "unknown",
      // 包内无 commit 注入时如实 unknown, 不编造。
      gitCommit: info["QiziGitCommit"] as? String ?? "unknown",
      recordedAt: formatter.string(from: startedAt),
      deviceModel: deviceModelIdentifier(),
      iosVersion: ProcessInfo.processInfo.operatingSystemVersionString,
      layout: schemaId == "t9" ? "nine-key" : schemaId,
      rimeSchema: schemaId,
      librimeVersion: AppInfo.rimeVersion.isEmpty
        ? "unknown" : AppInfo.rimeVersion,
      settings: [
        "tolerance": UserDefaults.hamster.typoCorrectionEnabled,
        "smartRanking": UserDefaults.hamster.smartCandidateRankingEnabled,
        "association": UserDefaults.hamster.associationSuggestionsEnabled,
        "inputStatistics": UserDefaults.hamster.inputStatisticsEnabled,
      ],
      learning: .init(
        frozenDuringRecording: true,
        memoryWords: LearnedWordJournal.diagnostics().entryCount,
        suppressions: InputStatisticsStore.currentSuppressedWords().count,
        // 种子标记 qiziSeedMemoryAppliedV4, 升版同步改这里。
        seedVersion: "V4",
        snapshotHash: (journalHash?.isEmpty == false) ? journalHash : nil,
        snapshotIncluded: false),
      resources: resourceHashes(),
      truncated: truncated,
      notes: [
        "uiCandidates=显示候选前6近似",
        "rawCandidates=引擎当前页",
        "userdb 临时副本自键盘下次启动生效",
      ])
  }

  private static func deviceModelIdentifier() -> String {
    var systemInfo = utsname()
    uname(&systemInfo)
    let mirror = Mirror(reflecting: systemInfo.machine)
    return String(mirror.children.compactMap {
      ($0.value as? Int8).flatMap {
        $0 == 0 ? nil : Character(UnicodeScalar(UInt8($0)))
      }
    })
  }

  /// 设备实际运行资源哈希: 在 userData/sharedSupport
  /// 目录递归按文件名找 (userData 优先), 算不到 nil。
  private static func resourceHashes() -> [String: String?] {
    let names = [
      "t9.schema.yaml", "t9.custom.yaml",
      "rime_ice.schema.yaml", "rime_ice.custom.yaml",
      "base.dict.yaml", "ext.dict.yaml", "8105.dict.yaml",
      "tencent.dict.yaml", "others.dict.yaml",
      "hamster_supplemental.dict.yaml",
      "hamster-chat-zh-hans.gram", "default.custom.yaml",
    ]
    let roots = [
      FileManager.appGroupUserDataDirectoryURL,
      FileManager.sandboxUserDataDirectory,
      FileManager.appGroupSharedSupportDirectoryURL,
    ]
    var found: [String: URL] = [:]
    for root in roots {
      guard let enumerator = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: nil) else { continue }
      for case let url as URL in enumerator
      where names.contains(url.lastPathComponent)
        && found[url.lastPathComponent] == nil {
        found[url.lastPathComponent] = url
      }
    }
    var result: [String: String?] = [:]
    for name in names {
      if let url = found[name] {
        let hash = FileManager.default.sha256(filePath: url.path)
        result[name] = hash.isEmpty ? nil : hash
      } else {
        result[name] = nil
      }
    }
    return result
  }

  // MARK: 引擎 userdb 临时副本 (startNow 调用)

  /// 记录开启时引擎 userDataDir 改指临时副本: 首次把
  /// 真目录整份复制过去 (APFS clone, 失败回退真目录),
  /// 之后复用同一副本 (跨键盘重启保持同一基线);
  /// 关开关后设置页导出时清理副本 (见设置页)。
  /// 已有记忆照常参与 (副本含 userdb 快照), 记录期间
  /// 引擎学习只写副本, 真 userdb 不动。
  public static func recorderUserDataDirectory(
    realDirectory: URL
  ) -> URL {
    guard LearningFreeze.isFrozen else { return realDirectory }
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier:
        HamsterConstants.appGroupName) else { return realDirectory }
    let copy = container.appendingPathComponent(
      "consistency-recorder-userdata", isDirectory: true)
    if FileManager.default.fileExists(atPath: copy.path) {
      return copy
    }
    do {
      try FileManager.default.copyItem(at: realDirectory, to: copy)
      return copy
    } catch {
      return realDirectory
    }
  }

  public static func removeRecorderUserDataCopy() {
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier:
        HamsterConstants.appGroupName) else { return }
    try? FileManager.default.removeItem(
      at: container.appendingPathComponent(
        "consistency-recorder-userdata", isDirectory: true))
  }
}
