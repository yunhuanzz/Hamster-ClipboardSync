//
//  EnginePipeline.swift
//  HamsterKeyboardKit
//
//  长组字引擎流水线 (2026-12-22 长句不跟手):
//  诊断导出 engineInput avg18.15ms/p95 75ms/max128.55ms,
//  syncContext 只有 avg1.65ms、候选抓取 avg0.35ms——掉帧
//  全部来自 librime inputKey 在主线程同步翻译整句。
//
//  设计 (短组字保持原同步路径, 长组字走流水线):
//  - 串行后台队列 (userInteractive) 独占引擎按键翻译与
//    候选抓取, 按键按入队顺序逐个处理, 永不丢键/重排;
//    主线程入队后立刻返回, 触摸与帧渲染不被翻译堵住。
//  - 每个操作带 generation 代数; 后台算完把快照
//    (context/commit/候选/前缀影子) 交主线程应用
//    (syncContext 的显示层重排/学习/统计/联想原样跑),
//    代数只进不退, 陈旧快照永不覆盖新状态。应用完成前
//    后台队列不跑下一个操作, 所以应用期主线程的少量
//    引擎调用 (高亮对齐/F24 落盘/cleanComposition) 与
//    后台翻译永不并发, 提交上屏顺序与按键顺序一致。
//  - 选词/退格决策/符号顶字/切方案/reset 等依赖当前
//    状态的操作, 有积压时作为有序操作排在按键之后
//    执行 (performOrderedMainOperation), 决策时看到的
//    是积压排空后的真实状态, 不读陈旧 userInputKey。
//  - 容错影子查询也进同一队列 (见 NineKeyTolerance),
//    代数过期或后面还有按键积压时直接跳过, 容错永远
//    让位于按键与帧预算。
//
//  (CI: macos-15 队列取消了 build-151/152 的排队 job,
//  本提交仅重触发构建, 无代码变更。)
//   engagement 条件: 已应用组字 >= 4 码, 或本段组字里
//  同步引擎耗时曾 >12ms (sticky, 提交/reset 清除),
//  或流水线已有积压 (后续键必须排队保序)。短词打字
//  行为与改版前完全一致。
//

import Foundation
import HamsterKit
import OSLog
import RimeKit

/// 流水线共享状态: 后台队列与主线程都读, 全部经锁。
/// MainActor 状态 (suggestions 等) 不放这里, 只放
/// 后台决策需要的镜像与计数。
final class EnginePipelineState {
  /// 进程级共享 (2026-12-23 build-167 闪退): 键盘 VC
  /// 重建时旧 RimeContext 的后台影子查询还在跑, 新实例
  /// pending=0 走主线程同步键, 两边并发摸同一 librime
  /// session SIGSEGV (主线程 align NextCandidate × 引擎
  /// 队列 tolerance replaceInputKeys)。队列/计数/代数
  /// 必须进程唯一, 所有实例串行同一条流水线。
  static let shared = EnginePipelineState()

  let queue = DispatchQueue(
    label: "qizi.rime-engine", qos: .userInteractive)

  private let lock = NSLock()
  private var pendingOperations = 0
  private var pendingKeyOperations = 0
  private var nextGeneration = 0
  private var lastAppliedGeneration = 0
  private var executingMainPhase = false
  private var stickyAsync = false
  private var lastAppliedInputKeys = ""
  private var allCandidatesSuppressed = false
  private var externalSuggestionsAreNone = true
  private var keyBuffer: [EngineKeyInput] = []
  private var keyDrainScheduled = false
  private var toleranceGeneration = 0
  private var partialGeneration = 0
  private var startupClaimed = false

  /// 已应用组字达到此码长后按键走后台队列。
  static let asyncCompositionLengthThreshold = 4
  /// 同步引擎耗时超过此值, 本段组字余下按键走后台。
  static let stickyEngineMs = 12.0

  var hasPendingWork: Bool {
    lock.lock(); defer { lock.unlock() }
    return pendingOperations > 0
  }

  var pendingOperationCount: Int {
    lock.lock(); defer { lock.unlock() }
    return pendingOperations
  }

  var pendingKeyCount: Int {
    lock.lock(); defer { lock.unlock() }
    return pendingKeyOperations + keyBuffer.count
  }

  /// 按键合并缓冲 (2026-12-23 候选滞后): 快速打字时
  /// 后续键只进缓冲, 排水操作一次取走全部积压键合并
  /// 翻译, 不再逐键排队逐键翻译逐键抓候选。
  /// 返回 true 表示调用方需调度排水操作。
  func appendKey(_ key: EngineKeyInput) -> Bool {
    lock.lock(); defer { lock.unlock() }
    keyBuffer.append(key)
    if keyDrainScheduled { return false }
    keyDrainScheduled = true
    return true
  }

  func takeBufferedKeys() -> [EngineKeyInput] {
    lock.lock(); defer { lock.unlock() }
    let keys = keyBuffer
    keyBuffer = []
    return keys
  }

  func prependBufferedKeys(_ keys: [EngineKeyInput]) {
    lock.lock(); defer { lock.unlock() }
    keyBuffer = keys + keyBuffer
  }

  var bufferedKeyCount: Int {
    lock.lock(); defer { lock.unlock() }
    return keyBuffer.count
  }

  /// 排水主段结束: 缓冲还有键 (屏障键后剩余) 返回
  /// true 需再调度一轮排水, 否则释放调度标志。
  func finishKeyDrain() -> Bool {
    lock.lock(); defer { lock.unlock() }
    if keyBuffer.isEmpty {
      keyDrainScheduled = false
      return false
    }
    return true
  }

  var isExecutingMainPhase: Bool {
    lock.lock(); defer { lock.unlock() }
    return executingMainPhase
  }

  var shouldUseAsyncKey: Bool {
    lock.lock(); defer { lock.unlock() }
    return pendingOperations > 0 || stickyAsync
      || lastAppliedInputKeys.count
        >= Self.asyncCompositionLengthThreshold
  }

  var appliedInputKeys: String {
    lock.lock(); defer { lock.unlock() }
    return lastAppliedInputKeys
  }

  var spaceShouldBeSwallowed: Bool {
    lock.lock(); defer { lock.unlock() }
    return allCandidatesSuppressed && externalSuggestionsAreNone
  }

  var currentPartialGeneration: Int {
    lock.lock(); defer { lock.unlock() }
    return partialGeneration
  }

  var currentToleranceGeneration: Int {
    lock.lock(); defer { lock.unlock() }
    return toleranceGeneration
  }

  func setStickyAsync() {
    lock.lock(); stickyAsync = true; lock.unlock()
  }

  func clearStickyAsync() {
    lock.lock(); stickyAsync = false; lock.unlock()
  }

  func setAppliedInputKeys(_ keys: String) {
    lock.lock(); lastAppliedInputKeys = keys; lock.unlock()
  }

  func setAllCandidatesSuppressed(_ value: Bool) {
    lock.lock(); allCandidatesSuppressed = value; lock.unlock()
  }

  func setExternalSuggestionsAreNone(_ value: Bool) {
    lock.lock(); externalSuggestionsAreNone = value; lock.unlock()
  }

  /// 引擎启动去重: viewWillAppear 每次打开都会调 setupRIME,
  /// 只允许一轮启动进流水线, 其余直接返回。
  func claimStartup() -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard !startupClaimed else { return false }
    startupClaimed = true
    return true
  }

  func releaseStartup() {
    lock.lock(); startupClaimed = false; lock.unlock()
  }

  func setPartialGeneration(_ value: Int) {
    lock.lock(); partialGeneration = value; lock.unlock()
  }

  func setToleranceGeneration(_ value: Int) {
    lock.lock(); toleranceGeneration = value; lock.unlock()
  }

  /// 入队登记: 返回本操作的代数。
  func beginOperation(isKey: Bool) -> Int {
    lock.lock(); defer { lock.unlock() }
    pendingOperations += 1
    if isKey { pendingKeyOperations += 1 }
    nextGeneration += 1
    return nextGeneration
  }

  func endOperation(isKey: Bool) {
    lock.lock()
    pendingOperations = max(0, pendingOperations - 1)
    if isKey {
      pendingKeyOperations = max(0, pendingKeyOperations - 1)
    }
    lock.unlock()
  }

  /// 主线程应用开始: 代数不前进的陈旧快照拒绝应用。
  func beginMainPhase(generation: Int) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard generation > lastAppliedGeneration else { return false }
    lastAppliedGeneration = generation
    executingMainPhase = true
    return true
  }

  func endMainPhase() {
    lock.lock(); executingMainPhase = false; lock.unlock()
  }

  /// 容错分段追加等非代数主线程段: 只置执行标志,
  /// 让嵌套的有序操作走内联而不是再排队。
  func beginAuxiliaryMainPhase() {
    lock.lock(); executingMainPhase = true; lock.unlock()
  }

  func endAuxiliaryMainPhase() {
    lock.lock(); executingMainPhase = false; lock.unlock()
  }
}

/// 引擎按键输入 (流水线缓冲合并用)。
enum EngineKeyInput {
  case text(String)
  case code(Int32, Int32, Bool)
  case backspace

  /// 纯组字键: 可与相邻组字键/退格合并成一次整串
  /// 输入替换翻译。空格/回车/编码键是屏障, 单独处理
  /// (提交语义不能合并)。
  var isPlainCompositionKey: Bool {
    switch self {
    case .backspace:
      return true
    case .text(let text):
      guard text.count == 1, let ch = text.first else { return false }
      return ch.isNumber || (ch >= "a" && ch <= "z") || ch == "'"
    case .code:
      return false
    }
  }
}

/// 前缀候选影子查询结果 (后台算好, 主线程只落状态)。
struct PrefixCandidateShadow {
  let prefix: String
  let tail: String
  let fullInput: String
  let candidates: [CandidateSuggestion]
  let restoredContext: IRimeContext?
}

/// 一次引擎按键后的完整快照: syncContext 应用所需的
/// 全部引擎读数, 后台一次抓齐, 主线程不再逐项读引擎。
struct EngineSnapshot {
  let context: IRimeContext?
  let commitText: String
  let isComposing: Bool
  let inputKeys: String
  let candidates: [CandidateSuggestion]
  let prefixShadow: PrefixCandidateShadow?
  let partialShadow: RimeContext.PartialWordShadow?
}

extension RimeContext {
  /// 是否有引擎积压 (后台翻译/待应用快照/有序操作)。
  public var hasPendingEngineWork: Bool {
    enginePipeline.hasPendingWork
  }

  // MARK: - 有序操作队列

  /// 把一个操作排进引擎流水线: 后台段在串行队列跑,
  /// 主线程段随后应用且应用完才放行下一个操作。
  /// 后台段绝不能等主线程之外的东西; 主线程段绝不能
  /// 同步等后台 (嵌套调用靠 executing 标志走内联)。
  func enqueueEngineOperation(
    isKey: Bool = false,
    background: @escaping () -> Void,
    main: @escaping @MainActor () -> Void
  ) {
    let generation = enginePipeline.beginOperation(isKey: isKey)
    let enqueuedAt = ProcessInfo.processInfo.systemUptime
    enginePipeline.queue.async { [weak self] in
      guard let self else { return }
      if isKey {
        TypingDiagnostics.noteAsyncEngineOp(
          queueWaitMs:
            (ProcessInfo.processInfo.systemUptime - enqueuedAt) * 1000)
      }
      background()
      let semaphore = DispatchSemaphore(value: 0)
      DispatchQueue.main.async { [weak self] in
        defer { semaphore.signal() }
        guard let self,
              self.enginePipeline.beginMainPhase(generation: generation)
        else { return }
        main()
        self.enginePipeline.endMainPhase()
      }
      semaphore.wait()
      self.enginePipeline.endOperation(isKey: isKey)
    }
  }

  /// 后台段中途需要主线程段 (容错分段追加): 同步等
  /// 主线程执行完, 与流水线主段同款串行保证。
  func dispatchMainAndWait(_ main: @escaping @MainActor () -> Void) {
    let semaphore = DispatchSemaphore(value: 0)
    DispatchQueue.main.async { [weak self] in
      defer { semaphore.signal() }
      guard let self else { return }
      self.enginePipeline.beginAuxiliaryMainPhase()
      main()
      self.enginePipeline.endAuxiliaryMainPhase()
    }
    semaphore.wait()
  }

  /// 依赖当前组字状态的操作入口: 无积压或正处于
  /// 应用段内时立即内联执行 (与改版前一致); 有积压
  /// 时排到按键之后, 执行时状态已是排空后的真实值。
  /// 返回 true 表示已排队 (调用方不能再读即时结果)。
  @MainActor
  @discardableResult
  public func performOrderedMainOperation(
    _ operation: @escaping @MainActor () -> Void
  ) -> Bool {
    if enginePipeline.isExecutingMainPhase
      || !enginePipeline.hasPendingWork {
      operation()
      return false
    }
    enqueueEngineOperation(background: {}, main: operation)
    return true
  }

  // MARK: - 引擎快照抓取 (后台/同步共用)

  /// 抓取 syncContext 需要的全部引擎读数。调用方须
  /// 保证独占引擎: 后台队列段内, 或无积压的主线程。
  func captureEngineSnapshot(
    includePartialShadow: Bool = false
  ) -> EngineSnapshot {
    let context = Rime.shared.context()
    let preedit = context.composition?.preedit ?? ""
    let commitText = Rime.shared.getCommitText()
    let status = Rime.shared.status()
    let inputKeys = Rime.shared.getInputKeys()
    var candidates: [CandidateSuggestion] = []
    if !useContextPaging {
      var highlightIndex = 0
      if let menu = context.menu {
        highlightIndex = Int(
          menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
      }
      // 抓取分档与原 syncContext 一致 (长组字首屏只抓
      // 一排, 翻页续抓): <=8 码 20/16ms, 9-14 码
      // 10/12ms, 15-24 码 6/8ms, >24 码 5/8ms。
      let fetchCount: Int
      let fetchDeadlineMs: Double
      let fetchMinCount: Int
      switch inputKeys.count {
      case ...8:
        fetchCount = maximumNumberOfCandidateWords
        fetchDeadlineMs = 16
        fetchMinCount = 6
      case 9...14:
        fetchCount = 10
        fetchDeadlineMs = 12
        fetchMinCount = 5
      case 15...24:
        fetchCount = 6
        fetchDeadlineMs = 8
        fetchMinCount = 4
      default:
        fetchCount = 5
        fetchDeadlineMs = 8
        fetchMinCount = 3
      }
      let fetchStart = ProcessInfo.processInfo.systemUptime
      candidates = candidateListLimit(
        index: 0, highlightIndex: highlightIndex,
        count: fetchCount, deadlineMs: fetchDeadlineMs,
        minCount: fetchMinCount)
      TypingDiagnostics.noteCandidateFetch(
        ms: (ProcessInfo.processInfo.systemUptime - fetchStart) * 1000,
        inputLength: inputKeys.count)
    }
    // 前缀候选影子查询 (引擎零候选时换前缀查再恢复)
    // 是两次整串翻译, 必须在后台段做, 不能留主线程。
    var prefixShadow: PrefixCandidateShadow?
    var finalContext = context
    if !useContextPaging, candidates.isEmpty, status.isComposing {
      prefixShadow = capturePrefixCandidateShadow(preedit: preedit)
      if let prefixShadow {
        finalContext = prefixShadow.restoredContext ?? context
      }
    }
    // 分段短词影子只在后台抓取时做 (按键路径);
    // 主线程同步抓取走 schedulePartialWordCandidates
    // 异步合并, 选词当刻不堵帧。
    var partialShadow: PartialWordShadow?
    if includePartialShadow, status.isComposing,
       prefixShadow == nil, !candidates.isEmpty {
      let remainingKeys = remainingKeysForSnapshot(
        preedit: preedit, fullKeys: inputKeys)
      partialShadow = capturePartialWordShadow(
        preedit: preedit, fullKeys: inputKeys,
        remainingKeys: remainingKeys, candidates: candidates)
    }
    return EngineSnapshot(
      context: finalContext,
      commitText: commitText,
      isComposing: status.isComposing,
      inputKeys: inputKeys,
      candidates: candidates,
      prefixShadow: prefixShadow,
      partialShadow: partialShadow)
  }

  /// 前缀影子查询的纯引擎部分 (状态落点在 syncContext
  /// 主线程段): 逻辑与原 prefixCandidatesForUnsegmentable
  /// T9Input 一致, 只是不碰 MainActor 状态。
  func capturePrefixCandidateShadow(
    preedit: String
  ) -> PrefixCandidateShadow? {
    guard preedit.count >= 2,
          preedit.allSatisfy({ $0.isNumber }) else { return nil }
    let prefixLength = Self.longestValidT9PrefixLength(preedit)
    guard prefixLength >= 2, prefixLength < preedit.count else {
      if prefixLength == preedit.count {
        Logger.statistics.error("t9 translation dead: fully segmentable input \"\(preedit)\" yields zero candidates; redeploy RIME in the app.")
      }
      return nil
    }
    let prefix = String(preedit.prefix(prefixLength))
    let tail = String(preedit.dropFirst(prefixLength))
    guard Rime.shared.replaceInputKeys(
      prefix, startPos: 0, count: preedit.count) else { return nil }
    let shadowContext = Rime.shared.context()
    var shadowHighlightIndex = 0
    if let menu = shadowContext.menu {
      shadowHighlightIndex = Int(
        menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
    }
    let shadowCandidates = candidateListLimit(
      index: 0, highlightIndex: shadowHighlightIndex, count: 12,
      deadlineMs: 16, minCount: 6, trackFetchEnd: false)
    guard Rime.shared.replaceInputKeys(
      preedit, startPos: 0, count: prefix.count) else {
      Logger.statistics.error("t9 prefix candidates: failed to restore full input \"\(preedit)\" after shadow query for prefix \"\(prefix)\".")
      return nil
    }
    let restoredContext = Rime.shared.context()
    guard !shadowCandidates.isEmpty else {
      Logger.statistics.error("t9 translation dead: longest valid prefix \"\(prefix)\" of \"\(preedit)\" yields zero candidates; redeploy RIME in the app.")
      return nil
    }
    Logger.statistics.info("t9 prefix candidates: input \"\(preedit)\" has no candidates, showing \(shadowCandidates.count) candidates for prefix \"\(prefix)\", tail \"\(tail)\" kept.")
    return PrefixCandidateShadow(
      prefix: prefix, tail: tail, fullInput: preedit,
      candidates: shadowCandidates, restoredContext: restoredContext)
  }

  // MARK: - 按键入队

  /// 按键走后台队列 + 合并排水 (2026-12-23 候选滞后
  /// 修复): 旧实现逐键入队逐键翻译, 打字快于引擎时
  /// 积压一键一键累加, 候选/上屏滞后无上限。现按键
  /// 只进缓冲; 排水操作一次取走全部积压: 纯组字键段
  /// 合并成一次整串输入替换 (replaceInput 只翻译一
  /// 次), 中间状态不抓快照不应用, 只算最新一版候选。
  /// 空格/回车等屏障键单独处理并立即出快照 (提交
  /// 顺序不变), 其后按键下一轮排水。候选滞后上限 =
  /// 一次整串翻译 + 一次抓取, 不随积压键数增长。
  @MainActor
  func enqueueEngineKey(_ key: EngineKeyInput) {
    if enginePipeline.appendKey(key) {
      scheduleKeyDrain()
    }
  }

  @MainActor
  private func scheduleKeyDrain() {
    final class ResultBox {
      var preInputKeys = ""
      var handled = true
      var swallowed = false
      var snapshot: EngineSnapshot?
      var barrierKey: EngineKeyInput?
      var onlyBackspaces = false
    }
    let box = ResultBox()
    enqueueEngineOperation(isKey: true, background: { [weak self] in
      guard let self else { return }
      let drainStart = ProcessInfo.processInfo.systemUptime
      var firstBatch = true
      while true {
        let keys = self.enginePipeline.takeBufferedKeys()
        if keys.isEmpty { break }
        if firstBatch {
          box.preInputKeys = Rime.shared.getInputKeys()
          firstBatch = false
        }
        box.onlyBackspaces = keys.allSatisfy {
          if case .backspace = $0 { return true }
          return false
        }
        var index = 0
        var hitBarrier = false
        while index < keys.count {
          if keys[index].isPlainCompositionKey {
            var run: [EngineKeyInput] = []
            while index < keys.count,
                  keys[index].isPlainCompositionKey {
              run.append(keys[index])
              index += 1
            }
            if !self.applyPlainKeyRun(run) {
              box.handled = false
            }
          } else {
            let key = keys[index]
            index += 1
            hitBarrier = true
            box.barrierKey = key
            box.onlyBackspaces = false
            if case .code(let code, _, _) = key, code == XK_space,
               self.enginePipeline.spaceShouldBeSwallowed {
              box.swallowed = true
              Logger.statistics.info("space swallowed: all candidates permanently suppressed")
            } else {
              switch key {
              case .text(let text):
                box.handled = Rime.shared.inputKey(text)
              case .code(let code, let modifier, _):
                box.handled = Rime.shared.inputKeyCode(
                  code, modifier: modifier)
              case .backspace:
                box.handled = Rime.shared.inputKeyCode(XK_BackSpace)
              }
            }
            // 屏障后剩余键回缓冲, 下一轮排水处理,
            // 提交与后续组字不混进同一快照。
            if index < keys.count {
              self.enginePipeline.prependBufferedKeys(
                Array(keys[index...]))
            }
            break
          }
        }
        if hitBarrier {
          if box.handled, !box.swallowed {
            box.snapshot = self.captureEngineSnapshot(
              includePartialShadow: true)
          }
          break
        }
        // 无屏障且缓冲又有新键: 当前状态已过期, 跳过
        // 快照直接合并下一批, 只算最新。
        if self.enginePipeline.bufferedKeyCount > 0 {
          continue
        }
        box.snapshot = self.captureEngineSnapshot(
          includePartialShadow: true)
        break
      }
      let engineMs =
        (ProcessInfo.processInfo.systemUptime - drainStart) * 1000
      if engineMs > EnginePipelineState.stickyEngineMs {
        self.enginePipeline.setStickyAsync()
      }
      TypingDiagnostics.noteEngineInput(
        ms: engineMs,
        inputLength: box.snapshot?.inputKeys.count
          ?? box.preInputKeys.count)
    }, main: { [weak self] in
      guard let self else { return }
      defer {
        if self.enginePipeline.finishKeyDrain() {
          self.scheduleKeyDrain()
        }
      }
      if box.swallowed { return }
      if box.onlyBackspaces, box.barrierKey == nil {
        if let snapshot = box.snapshot {
          self.syncContext(snapshot: snapshot)
        }
        return
      }
      self.pendingCommitCode = box.preInputKeys
      self.lastCommit = nil
      switch box.barrierKey {
      case .text(let text) where text == " " || text == "\n" || text == "\r":
        self.recordHighlightedSelectionRank()
      case .code(let code, _, _) where code == XK_space || code == XK_Return:
        self.recordHighlightedSelectionRank()
      default:
        break
      }
      // 纯组字段个别键未处理也应用快照 (显示不能陈旧);
      // 只有屏障键未处理才走回退直输。
      guard let snapshot = box.snapshot,
            box.handled || box.barrierKey == nil else {
        switch box.barrierKey {
        case .text(let text):
          self.onUnhandledInputText?(text)
        case .code(let code, _, let fallback):
          if fallback { self.onUnhandledInputCode?(code) }
        default:
          break
        }
        return
      }
      self.syncContext(snapshot: snapshot)
    })
  }

  /// 纯组字键段合并应用 (后台段): 把整段键的净效果
  /// (追加字符/退格删尾) 算到当前输入串上, 一次
  /// replaceInput 只翻译一次。已有选定分段 (preedit
  /// 含汉字) 或净效果越界/清空时回退逐键喂, 语义
  /// 与旧逐键路径一致。返回最后键是否被处理。
  func applyPlainKeyRun(_ run: [EngineKeyInput]) -> Bool {
    let current = Rime.shared.getInputKeys()
    var edited = current
    var coalescible = !run.isEmpty
    for key in run {
      switch key {
      case .text(let text):
        edited += text
      case .backspace:
        if edited.isEmpty {
          coalescible = false
        } else {
          edited.removeLast()
        }
      case .code:
        coalescible = false
      }
    }
    if coalescible, edited == current {
      return true
    }
    let preedit = Rime.shared.context().composition?.preedit ?? ""
    let hasSelectedSegment = preedit.unicodeScalars.contains {
      (0x4E00...0x9FFF).contains($0.value)
        || (0x3400...0x4DBF).contains($0.value)
    }
    if coalescible, !edited.isEmpty, !hasSelectedSegment,
       Rime.shared.replaceInput(edited) {
      return true
    }
    var handled = true
    for key in run {
      switch key {
      case .text(let text):
        handled = Rime.shared.inputKey(text)
      case .backspace:
        handled = Rime.shared.inputKeyCode(XK_BackSpace)
      case .code(let code, let modifier, _):
        handled = Rime.shared.inputKeyCode(code, modifier: modifier)
      }
    }
    return handled
  }

}

extension RimeContext {
  /// 是否有引擎积压 (后台翻译/待应用快照/有序操作)。
  public var hasPendingEngineWork: Bool {
    enginePipeline.hasPendingWork
  }

  // MARK: - 有序操作队列

  /// 把一个操作排进引擎流水线: 后台段在串行队列跑,
  /// 主线程段随后应用且应用完才放行下一个操作。
  /// 后台段绝不能等主线程之外的东西; 主线程段绝不能
  /// 同步等后台 (嵌套调用靠 executing 标志走内联)。
  func enqueueEngineOperation(
    isKey: Bool = false,
    background: @escaping () -> Void,
    main: @escaping @MainActor () -> Void
  ) {
    let generation = enginePipeline.beginOperation(isKey: isKey)
    let enqueuedAt = ProcessInfo.processInfo.systemUptime
    enginePipeline.queue.async { [weak self] in
      guard let self else { return }
      if isKey {
        TypingDiagnostics.noteAsyncEngineOp(
          queueWaitMs:
            (ProcessInfo.processInfo.systemUptime - enqueuedAt) * 1000)
      }
      background()
      let semaphore = DispatchSemaphore(value: 0)
      DispatchQueue.main.async { [weak self] in
        defer { semaphore.signal() }
        guard let self,
              self.enginePipeline.beginMainPhase(generation: generation)
        else { return }
        main()
        self.enginePipeline.endMainPhase()
      }
      semaphore.wait()
      self.enginePipeline.endOperation(isKey: isKey)
    }
  }

  /// 后台段中途需要主线程段 (容错分段追加): 同步等
  /// 主线程执行完, 与流水线主段同款串行保证。
  func dispatchMainAndWait(_ main: @escaping @MainActor () -> Void) {
    let semaphore = DispatchSemaphore(value: 0)
    DispatchQueue.main.async { [weak self] in
      defer { semaphore.signal() }
      guard let self else { return }
      self.enginePipeline.beginAuxiliaryMainPhase()
      main()
      self.enginePipeline.endAuxiliaryMainPhase()
    }
    semaphore.wait()
  }

  /// 依赖当前组字状态的操作入口: 无积压或正处于
  /// 应用段内时立即内联执行 (与改版前一致); 有积压
  /// 时排到按键之后, 执行时状态已是排空后的真实值。
  /// 返回 true 表示已排队 (调用方不能再读即时结果)。
  @MainActor
  @discardableResult
  public func performOrderedMainOperation(
    _ operation: @escaping @MainActor () -> Void
  ) -> Bool {
    if enginePipeline.isExecutingMainPhase
      || !enginePipeline.hasPendingWork {
      operation()
      return false
    }
    enqueueEngineOperation(background: {}, main: operation)
    return true
  }

  // MARK: - 引擎快照抓取 (后台/同步共用)

  /// 抓取 syncContext 需要的全部引擎读数。调用方须
  /// 保证独占引擎: 后台队列段内, 或无积压的主线程。
  func captureEngineSnapshot(
    includePartialShadow: Bool = false
  ) -> EngineSnapshot {
    let context = Rime.shared.context()
    let preedit = context.composition?.preedit ?? ""
    let commitText = Rime.shared.getCommitText()
    let status = Rime.shared.status()
    let inputKeys = Rime.shared.getInputKeys()
    var candidates: [CandidateSuggestion] = []
    if !useContextPaging {
      var highlightIndex = 0
      if let menu = context.menu {
        highlightIndex = Int(
          menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
      }
      // 抓取分档与原 syncContext 一致 (长组字首屏只抓
      // 一排, 翻页续抓): <=8 码 20/16ms, 9-14 码
      // 10/12ms, 15-24 码 6/8ms, >24 码 5/8ms。
      let fetchCount: Int
      let fetchDeadlineMs: Double
      let fetchMinCount: Int
      switch inputKeys.count {
      case ...8:
        fetchCount = maximumNumberOfCandidateWords
        fetchDeadlineMs = 16
        fetchMinCount = 6
      case 9...14:
        fetchCount = 10
        fetchDeadlineMs = 12
        fetchMinCount = 5
      case 15...24:
        fetchCount = 6
        fetchDeadlineMs = 8
        fetchMinCount = 4
      default:
        fetchCount = 5
        fetchDeadlineMs = 8
        fetchMinCount = 3
      }
      let fetchStart = ProcessInfo.processInfo.systemUptime
      candidates = candidateListLimit(
        index: 0, highlightIndex: highlightIndex,
        count: fetchCount, deadlineMs: fetchDeadlineMs,
        minCount: fetchMinCount)
      TypingDiagnostics.noteCandidateFetch(
        ms: (ProcessInfo.processInfo.systemUptime - fetchStart) * 1000,
        inputLength: inputKeys.count)
    }
    // 前缀候选影子查询 (引擎零候选时换前缀查再恢复)
    // 是两次整串翻译, 必须在后台段做, 不能留主线程。
    var prefixShadow: PrefixCandidateShadow?
    var finalContext = context
    if !useContextPaging, candidates.isEmpty, status.isComposing {
      prefixShadow = capturePrefixCandidateShadow(preedit: preedit)
      if let prefixShadow {
        finalContext = prefixShadow.restoredContext ?? context
      }
    }
    // 分段短词影子只在后台抓取时做 (按键路径);
    // 主线程同步抓取走 schedulePartialWordCandidates
    // 异步合并, 选词当刻不堵帧。
    var partialShadow: PartialWordShadow?
    if includePartialShadow, status.isComposing,
       prefixShadow == nil, !candidates.isEmpty {
      let remainingKeys = remainingKeysForSnapshot(
        preedit: preedit, fullKeys: inputKeys)
      partialShadow = capturePartialWordShadow(
        preedit: preedit, fullKeys: inputKeys,
        remainingKeys: remainingKeys, candidates: candidates)
    }
    return EngineSnapshot(
      context: finalContext,
      commitText: commitText,
      isComposing: status.isComposing,
      inputKeys: inputKeys,
      candidates: candidates,
      prefixShadow: prefixShadow,
      partialShadow: partialShadow)
  }

  /// 前缀影子查询的纯引擎部分 (状态落点在 syncContext
  /// 主线程段): 逻辑与原 prefixCandidatesForUnsegmentable
  /// T9Input 一致, 只是不碰 MainActor 状态。
  func capturePrefixCandidateShadow(
    preedit: String
  ) -> PrefixCandidateShadow? {
    guard preedit.count >= 2,
          preedit.allSatisfy({ $0.isNumber }) else { return nil }
    let prefixLength = Self.longestValidT9PrefixLength(preedit)
    guard prefixLength >= 2, prefixLength < preedit.count else {
      if prefixLength == preedit.count {
        Logger.statistics.error("t9 translation dead: fully segmentable input \"\(preedit)\" yields zero candidates; redeploy RIME in the app.")
      }
      return nil
    }
    let prefix = String(preedit.prefix(prefixLength))
    let tail = String(preedit.dropFirst(prefixLength))
    guard Rime.shared.replaceInputKeys(
      prefix, startPos: 0, count: preedit.count) else { return nil }
    let shadowContext = Rime.shared.context()
    var shadowHighlightIndex = 0
    if let menu = shadowContext.menu {
      shadowHighlightIndex = Int(
        menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
    }
    let shadowCandidates = candidateListLimit(
      index: 0, highlightIndex: shadowHighlightIndex, count: 12,
      deadlineMs: 16, minCount: 6, trackFetchEnd: false)
    guard Rime.shared.replaceInputKeys(
      preedit, startPos: 0, count: prefix.count) else {
      Logger.statistics.error("t9 prefix candidates: failed to restore full input \"\(preedit)\" after shadow query for prefix \"\(prefix)\".")
      return nil
    }
    let restoredContext = Rime.shared.context()
    guard !shadowCandidates.isEmpty else {
      Logger.statistics.error("t9 translation dead: longest valid prefix \"\(prefix)\" of \"\(preedit)\" yields zero candidates; redeploy RIME in the app.")
      return nil
    }
    Logger.statistics.info("t9 prefix candidates: input \"\(preedit)\" has no candidates, showing \(shadowCandidates.count) candidates for prefix \"\(prefix)\", tail \"\(tail)\" kept.")
    return PrefixCandidateShadow(
      prefix: prefix, tail: tail, fullInput: preedit,
      candidates: shadowCandidates, restoredContext: restoredContext)
  }

  // MARK: - 按键入队

  /// 按键走后台队列: 翻译+抓快照在后台, 状态落点
  /// (pendingCommitCode/名次/学习/上屏) 在主线程段
  /// 按序执行, 与同步路径逐项一致。未处理按键经
  /// onUnhandled 回调在主线程段按序回退直输。
  @MainActor
  func enqueueEngineKey(_ key: EngineKeyInput) {
    // 结果盒: 后台段写, 主线程段读, 两段由信号量串行。
    final class ResultBox {
      var preInputKeys = ""
      var handled = false
      var swallowed = false
      var snapshot: EngineSnapshot?
    }
    let box = ResultBox()
    enqueueEngineOperation(isKey: true, background: { [weak self] in
      guard let self else { return }
      box.preInputKeys = Rime.shared.getInputKeys()
      // 全候选被 permanent 忘记摘光时吞空格: 判定读
      // 镜像, 此刻镜像正是上一操作应用后的真实状态
      // (流水线串行), 与同步路径判定等价。
      if case .code(let code, _, _) = key, code == XK_space,
         self.enginePipeline.spaceShouldBeSwallowed {
        box.swallowed = true
        Logger.statistics.info("space swallowed: all candidates permanently suppressed")
        return
      }
      let engineStart = ProcessInfo.processInfo.systemUptime
      switch key {
      case .text(let text):
        box.handled = Rime.shared.inputKey(text)
      case .code(let code, let modifier, _):
        box.handled = Rime.shared.inputKeyCode(code, modifier: modifier)
      case .backspace:
        box.handled = Rime.shared.inputKeyCode(XK_BackSpace)
      }
      let engineMs =
        (ProcessInfo.processInfo.systemUptime - engineStart) * 1000
      if engineMs > EnginePipelineState.stickyEngineMs {
        self.enginePipeline.setStickyAsync()
      }
      // 退格原路径不看 handled 恒 sync; 文本/编码键
      // 未处理时不 sync, 回退直输。
      let shouldSync: Bool
      if case .backspace = key {
        shouldSync = true
      } else {
        shouldSync = box.handled
      }
      if shouldSync {
        box.snapshot = self.captureEngineSnapshot(includePartialShadow: true)
      }
      let lengthForBucket = box.snapshot.map {
        $0.isComposing ? $0.inputKeys.count : box.preInputKeys.count
      } ?? box.preInputKeys.count
      TypingDiagnostics.noteEngineInput(
        ms: engineMs, inputLength: lengthForBucket)
    }, main: { [weak self] in
      guard let self else { return }
      if box.swallowed { return }
      if case .backspace = key {
        if let snapshot = box.snapshot {
          self.syncContext(snapshot: snapshot)
        }
        return
      }
      // 与同步路径一致的序幕: 提交归属快照 + 清旧
      // lastCommit + 空格/回车记高亮名次。suggestions
      // 此刻是本键之前的已应用状态, 名次判定准确。
      self.pendingCommitCode = box.preInputKeys
      self.lastCommit = nil
      switch key {
      case .text(let text) where text == " " || text == "\n" || text == "\r":
        self.recordHighlightedSelectionRank()
      case .code(let code, _, _) where code == XK_space || code == XK_Return:
        self.recordHighlightedSelectionRank()
      default:
        break
      }
      // 纯组字段个别键未处理也应用快照 (显示不能陈旧);
      // 只有屏障键未处理才走回退直输。
      guard let snapshot = box.snapshot,
            box.handled || box.barrierKey == nil else {
        switch key {
        case .text(let text):
          self.onUnhandledInputText?(text)
        case .code(let code, _, let fallback):
          if fallback { self.onUnhandledInputCode?(code) }
        case .backspace:
          break
        }
        return
      }
      self.syncContext(snapshot: snapshot)
    })
  }
}

extension RimeContext {
  /// 快照抓取用的剩余输入码: preedit 尾部输入码段
  /// 长度推剩余码长 (与 remainingInputOffset 同口径,
  /// 纯字符串计算, 后台可跑)。
  func remainingKeysForSnapshot(
    preedit: String, fullKeys: String
  ) -> String {
    var start = preedit.endIndex
    while start > preedit.startIndex {
      let prev = preedit.index(before: start)
      let ch = preedit[prev]
      if ch.isNumber || ch.isLowercase || ch == " " {
        start = prev
      } else {
        break
      }
    }
    if !preedit.isEmpty, start == preedit.startIndex {
      return fullKeys
    }
    let remainingLength = preedit[start...]
      .replacingOccurrences(of: " ", with: "").count
    return String(fullKeys.suffix(min(remainingLength, fullKeys.count)))
  }
}
