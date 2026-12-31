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
//  - 279 真取消: 串行 DispatchQueue FIFO 无法移除/
//    重排未执行操作, 旧实现 droppable 只能排到队首
//    再整单跳过 (统计 skippedStale 83%, tap 排队
//    25ms 里大半是逐个唤醒陈旧影子 op 销账)。现
//    操作先进自有调度队列 (EnginePipelineState.
//    operationQueue), 单 worker 在原串行队列上逐个
//    取; 未执行的 droppable 在新意图入队当刻被真
//    移除 (不占 worker、不跑后台段), 只销 in-flight
//    登记与 pending 计数。非 droppable (按键排水/
//    点选/锁拼音/reset/有序操作) 之间仍严格 FIFO,
//    代数只进不退, 主段应用序不变。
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
  /// 276 整音节影子代数镜像: 影子移出按键快照后
  /// 独立 droppable op 跑, 检查点/合并靠它作废旧波。
  private var fullParseGeneration = 0
  /// 278 P0 统一输入代数镜像: RimeContext.InputState
  /// .generation 的后台可读副本。用户意图入口
  /// (按键/退格/点选/锁拼音/reset) 在主线程先 bump
  /// 再入队, 单波影子在段间检查点认它作废陈旧段,
  /// 不再只靠三套影子代数各自作废。只进不退。
  private var inputGeneration = 0
  /// 263 点选优先: 有点选排队时影子/纠错整单跳过或
  /// 中途放弃, 不让预取/影子堵在点选前面 (用户:
  /// 点候选词没反应)。
  private var urgentSelections = 0
  /// 274 重输优先: 有清组字排队时, 前面的影子/纠错/
  /// 预取/续抓 (droppable) 整单跳过, 按键排水不再抓
  /// 影子也不再发布陈旧快照。旧实现 reset 只是普通
  /// 有序操作排在全部积压之后, 长组字一轮影子+
  /// 纠错+预取 (deadlineMs=0) 要跑 1 秒以上, 重输
  /// 点了像没反应 (273 视频: 连点两次高亮无变化,
  /// 约 1.5 秒后才清)。
  private var urgentClears = 0
  private var startupClaimed = false

  /// 279 真取消调度队列: 操作描述符先入此队列,
  /// 单 worker (runWorkerLoop, 跑在原串行 queue 上)
  /// 逐个取走执行。epoch = 入队时 inputGeneration
  /// (续排 op 传原波代数); droppable 的 epoch 小于
  /// 当前 inputGeneration 即陈旧, 入队/取队当刻真
  /// 移除。execute 跑完整后台段+主段信号量等待;
  /// cancel 只销账 (onSkipped 回主线程 + pending
  /// 计数), 两者恰一执行, 计数不重不漏。
  struct QueuedOperation {
    let generation: Int
    let isKey: Bool
    let droppable: Bool
    let epoch: Int
    let execute: () -> Void
    let cancel: () -> Void
  }
  private var operationQueue: [QueuedOperation] = []
  private var workerRunning = false

  /// 已应用组字达到此码长后按键走后台队列。
  /// 263: 4->2。261 段 1-8 码同步段 engine avg14.4ms
  /// + syncContext avg15.5ms, 整段堵主线程近两帧,
  /// 按键动画/候选点选全排在后面; 第 2 码起转后台,
  /// 主线程只应用快照。首键仍同步 (单码引擎便宜且
  /// 空格门/短词判定读即时状态)。
  // 270 卡顿: 2->1, 每段组字只有首键同步, 第 2
  // 码起走后台 (旧阈值使前两键恒在主线程抓取+重排)。
  static let asyncCompositionLengthThreshold = 1
  /// 同步引擎耗时超过此值, 本段组字余下按键走后台。
  /// 263: 12->8ms (半帧@60Hz, 一帧@120Hz)。
  static let stickyEngineMs = 8.0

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

  /// 275 锚点回归根因: 排水 op 本身 isKey 登记,
  /// 其后台段抓快照时 pendingKeyCount 恒 >=1 (含
  /// 自身), 影子守卫 pendingKeyCount==0 在按键
  /// 路径永不成立——整音节影子 (符号栏/先不做/
  /// 旧的问题生成路) 与长组字短词影子在 settled
  /// 快照里整类缺席, 只剩句生成拼凑表。守卫本意
  /// 是"后面还有更新的键, 本版已陈旧", 应排除
  /// 正在执行的排水自身: 缓冲有新键, 或另有排水
  /// op 排队, 才算有更新按键工作。非排水 op 里
  /// keyDrainExecuting 恒 false (队列串行), 与旧
  /// pendingKeyCount>0 等价。
  private var keyDrainExecuting = false

  var hasNewerKeyWork: Bool {
    lock.lock(); defer { lock.unlock() }
    return !keyBuffer.isEmpty
      || pendingKeyOperations > (keyDrainExecuting ? 1 : 0)
  }

  /// 279 影子抢占检查点统一口径: 新键缓冲/排水
  /// 排队/点选/重输任一在队, 正在跑的影子应在下
  /// 一个子查询边界停算 (引擎输入已恢复完整串的
  /// 位置), 不等整批读法/音节组查完。exact 快照
  /// 抓取永不认此口径 (首波完整度优先)。
  var shouldPreemptShadow: Bool {
    lock.lock(); defer { lock.unlock() }
    return urgentSelections > 0 || urgentClears > 0
      || !keyBuffer.isEmpty
      || pendingKeyOperations > (keyDrainExecuting ? 1 : 0)
  }

  /// 280 P0-1 单波影子计算预算 (子查询计数, 非墙
  /// 钟): 单波后台段开始时由 scheduleSingleShadow
  /// Wave 设置扩展子查询额度 (整波共用, tolerance
  /// 续排携带剩余不重置)。首段/首读法/首组/首轮
  /// 与尾段组合词不吃额度 (完整度保底, 符号栏
  /// 锚点生成路), 后续读法/音节组/纠错轮次每
  /// 次真实引擎子查询吃 1 额度, 耗尽停算剩余扩
  /// 展, 已捕获段照常发布, 未完成记 incomplete
  /// 由展开打开/停顿预取按需补齐。计数预算而非
  /// 墙钟: 单段重译真机 40-110ms、sim 慢一个量
  /// 级, 墙钟预算在 sim 直接截断锚点 (fuhaolan
  /// rank9->缺席实测), 且同输入结果随负载变违
  /// 确定性; 计数封顶的是 30+ 次重译的尾部放
  /// 大, iOS/Linux 同口径。展开打开的按需捕获
  /// 不设预算 (nil=不限), 只认新键/urgent 抢占。
  /// worker 串行, 同一时刻至多一波在跑。
  private var shadowUnitsRemaining: Int?

  func beginShadowBudget(units: Int) {
    lock.lock(); shadowUnitsRemaining = units; lock.unlock()
  }

  var shadowBudgetRemaining: Int? {
    lock.lock(); defer { lock.unlock() }
    return shadowUnitsRemaining
  }

  /// 吃 1 扩展额度: 不限预算恒 true, 耗尽 false。
  func consumeShadowUnit() -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard let remaining = shadowUnitsRemaining else {
      return true
    }
    guard remaining > 0 else { return false }
    shadowUnitsRemaining = remaining - 1
    return true
  }

  func endShadowBudget() {
    lock.lock(); shadowUnitsRemaining = nil; lock.unlock()
  }

  /// 279 入队 + 真取消 (锁内改队列, 锁外销账):
  /// - 非 droppable 入队 (按键排水/点选/锁拼音/
  ///   reset/有序操作): 未执行的 droppable 全部
  ///   移除。它们捕获的是本操作之前的组字状态,
  ///   本操作执行后其发布守卫 (代数/urgent/缓冲/
  ///   appliedInput) 本就会整单丢弃, 留在队列只
  ///   是逐个唤醒销账堵 tap。移除当刻 onSkipped
  ///   回主线程销 in-flight/incomplete 登记 (与旧
  ///   队首跳过同口径), 不等 worker 轮到它。
  /// - droppable 入队: epoch 更旧的未执行
  ///   droppable 移除 (最新输入的影子胜出); 同
  ///   epoch 不互杀 (同输入不同段/同串重调度靠
  ///   各段代数守卫收口, 且旧 onSkipped 按
  ///   fullKeys 销登记, 同串互杀会误清新登记)。
  /// 取消销账在 worker 启动前发出, onSkipped 的
  /// 主线程投递序先于新操作的主段, 与旧 FIFO
  /// 跳过序一致。入队可来自主线程/后台段 (续排),
  /// 全程不持锁等任何东西, 无死锁面。
  func enqueueOperation(_ operation: QueuedOperation) {
    lock.lock()
    let cancelled: [QueuedOperation]
    if operation.droppable {
      cancelled = operationQueue.filter {
        $0.droppable && $0.epoch < operation.epoch
      }
    } else {
      cancelled = operationQueue.filter { $0.droppable }
    }
    if !cancelled.isEmpty {
      let cancelledGenerations =
        Set(cancelled.map { $0.generation })
      operationQueue.removeAll {
        cancelledGenerations.contains($0.generation)
      }
    }
    operationQueue.append(operation)
    let shouldStartWorker = !workerRunning
    if shouldStartWorker { workerRunning = true }
    lock.unlock()
    for cancelledOperation in cancelled {
      cancelledOperation.cancel()
    }
    if shouldStartWorker {
      queue.async { self.runWorkerLoop() }
    }
  }

  /// 单 worker 循环 (原串行 queue 上): 取队前先
  /// 扫除 epoch 已陈旧的 droppable (续排 op 在
  /// 新意图入队之后才入队、没被入队取消覆盖的
  /// 竞态; epoch < inputGeneration 的影子捕获的
  /// 必是上一意图的组字, 发布守卫同样会丢)。
  /// 其余严格 FIFO: 非 droppable 保序, droppable
  /// 与同 epoch 操作保序, 主段代数只进不退。
  private func runWorkerLoop() {
    while true {
      lock.lock()
      let cancelled = operationQueue.filter {
        $0.droppable && $0.epoch < inputGeneration
      }
      if !cancelled.isEmpty {
        let cancelledGenerations =
          Set(cancelled.map { $0.generation })
        operationQueue.removeAll {
          cancelledGenerations.contains($0.generation)
        }
      }
      guard !operationQueue.isEmpty else {
        workerRunning = false
        lock.unlock()
        for cancelledOperation in cancelled {
          cancelledOperation.cancel()
        }
        return
      }
      let next = operationQueue.removeFirst()
      lock.unlock()
      for cancelledOperation in cancelled {
        cancelledOperation.cancel()
      }
      next.execute()
    }
  }

  func beginKeyDrainExecution() {
    lock.lock(); keyDrainExecuting = true; lock.unlock()
  }

  func endKeyDrainExecution() {
    lock.lock(); keyDrainExecuting = false; lock.unlock()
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

  var currentFullParseGeneration: Int {
    lock.lock(); defer { lock.unlock() }
    return fullParseGeneration
  }

  var currentInputGeneration: Int {
    lock.lock(); defer { lock.unlock() }
    return inputGeneration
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

  struct AlignedGenerations: Equatable {
    let inputGeneration: Int
    let partialGeneration: Int
    let fullParseGeneration: Int
    let toleranceGeneration: Int
  }

  /// P2-1: 键盘 VC 重建创建新 RimeContext 时对齐进程级单例世代号并单调推进 +1,
  /// 防止新实例从 0 重计把单例世代写回退、让旧实例残留 droppable 影子绕过过期判定;
  /// 同时清空跨会话残留的 appliedInputKeys/stickyAsync 并真取消旧世代 droppable 影子。
  func alignForNewContext(
    minInput: Int = 0,
    minPartial: Int = 0,
    minFullParse: Int = 0,
    minTolerance: Int = 0
  ) -> AlignedGenerations {
    let cancelled: [QueuedOperation]
    let aligned: AlignedGenerations
    lock.lock()
    inputGeneration = max(inputGeneration, minInput) + 1
    partialGeneration = max(partialGeneration, minPartial) + 1
    fullParseGeneration = max(fullParseGeneration, minFullParse) + 1
    toleranceGeneration = max(toleranceGeneration, minTolerance) + 1
    stickyAsync = false
    lastAppliedInputKeys = ""
    let currentEpoch = inputGeneration
    var kept: [QueuedOperation] = []
    var dropped: [QueuedOperation] = []
    kept.reserveCapacity(operationQueue.count)
    for op in operationQueue {
      if op.droppable && op.epoch < currentEpoch {
        dropped.append(op)
      } else {
        kept.append(op)
      }
    }
    operationQueue = kept
    cancelled = dropped
    aligned = AlignedGenerations(
      inputGeneration: inputGeneration,
      partialGeneration: partialGeneration,
      fullParseGeneration: fullParseGeneration,
      toleranceGeneration: toleranceGeneration)
    lock.unlock()
    for op in cancelled {
      op.cancel()
    }
    return aligned
  }

  func setPartialGeneration(_ value: Int) {
    lock.lock()
    if value > partialGeneration {
      partialGeneration = value
    }
    lock.unlock()
  }

  func setToleranceGeneration(_ value: Int) {
    lock.lock()
    if value > toleranceGeneration {
      toleranceGeneration = value
    }
    lock.unlock()
  }

  func setFullParseGeneration(_ value: Int) {
    lock.lock()
    if value > fullParseGeneration {
      fullParseGeneration = value
    }
    lock.unlock()
  }

  func setInputGeneration(_ value: Int) {
    lock.lock()
    if value > inputGeneration {
      inputGeneration = value
    }
    lock.unlock()
  }

  var hasUrgentSelection: Bool {
    lock.lock(); defer { lock.unlock() }
    return urgentSelections > 0
  }

  func beginUrgentSelection() {
    lock.lock(); urgentSelections += 1; lock.unlock()
  }

  func endUrgentSelection() {
    lock.lock()
    urgentSelections = max(0, urgentSelections - 1)
    lock.unlock()
  }

  var hasUrgentClear: Bool {
    lock.lock(); defer { lock.unlock() }
    return urgentClears > 0
  }

  func beginUrgentClear() {
    lock.lock(); urgentClears += 1; lock.unlock()
  }

  func endUrgentClear() {
    lock.lock()
    urgentClears = max(0, urgentClears - 1)
    lock.unlock()
  }

  /// 重输点下时丢弃尚未排水的按键缓冲: 它们是清
  /// 组字之前的键, 排水若在 reset 前把它们应用,
  /// 组字会先闪回再清; 若排水在 reset 后取走,
  /// 又会把已清的组字打回来。重输之后新打的键
  /// 重新进缓冲, finishKeyDrain 会再调度排水,
  /// 且排在 reset 操作之后, 不受影响。
  func discardBufferedKeys() {
    lock.lock(); keyBuffer = []; lock.unlock()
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
  /// 默认整音节影子整句 (首段简拼而首 3 位有完整音
  /// 节、表内无整音节证据时锁首音节查全覆盖候选)。
  let fullParseShadow: RimeContext.PartialWordShadow?
  /// 282 首波稀疏同步补位: 本快照是否触发补位
  /// (前 2 读法+组合, 随首波发布)、新增子查询
  /// 数、补位是否只查了部分读法 (true 时 idle
  /// 单波仍须补全剩余读法, 不因首波已有影子
  /// 候选就跳过整音节段)。
  var firstWaveFillTriggered: Bool = false
  var firstWaveFillSubqueries: Int = 0
  var firstWaveFillPartial: Bool = false
  /// 282 诊断计数 (不改行为): 本快照补位应触发
  /// (plan 非空且缓存未命中) / 因积压或主线程
  /// 跳过。测积压跳过率用。
  var firstWaveFillEligible: Bool = false
  var firstWaveFillSkippedBacklog: Bool = false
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
    droppable: Bool = false,
    epoch: Int? = nil,
    onSkipped: (@MainActor () -> Void)? = nil,
    background: @escaping () -> Void,
    main: @escaping @MainActor () -> Void
  ) {
    // 262 队列去陈旧: droppable=纯影子/容错查询, 开始
    // 执行时后面已有按键积压则整单跳过 (不跑后台段、
    // 不占主线程应用段), 下一版快照自然重查。选词/
    // 提交等有序操作永不 droppable。
    // 279 真取消: 操作先入调度队列, 未执行的
    // droppable 被更新意图入队当刻真移除 (见
    // EnginePipelineState.enqueueOperation), 不再
    // 排到队首逐个唤醒跳过。epoch 默认取入队时
    // inputGeneration; 续排 op (单波 tolerance
    // 续排/纠错让行) 传原波代数, 新意图已发生时
    // 取队扫描即取消, 不冒充新输入的影子跑一轮。
    let generation = enginePipeline.beginOperation(isKey: isKey)
    // 一致性测试记录器钩子 7/9: 异步任务创建时捕获
    // operationId, 主线程段恢复归属 (v1.1 事件关联)。
    let recorderOperationId = TestRecorder.shared.capturedOperationId
    let enqueuedAt = ProcessInfo.processInfo.systemUptime
    let operationEpoch =
      epoch ?? enginePipeline.currentInputGeneration
    let pipeline = enginePipeline
    let execute = { [weak self] in
      guard let self else {
        // 实例已释放也要销账, 否则 pending 永远 >0。
        pipeline.endOperation(isKey: isKey)
        return
      }
      if isKey {
        TypingDiagnostics.noteAsyncEngineOp(
          queueWaitMs:
            (ProcessInfo.processInfo.systemUptime - enqueuedAt) * 1000)
      }
      // 279: 真取消覆盖绝大多数陈旧 droppable, 此
      // 守卫只剩竞态 (worker 已取走本 op 后 urgent/
      // 按键才登记, 或入队后意图才 bump): 整单
      // 跳过不跑后台段, 口径同旧队首跳过。
      if droppable,
         pipeline.pendingKeyCount > 0
           || pipeline.hasUrgentSelection
           || pipeline.hasUrgentClear
           || pipeline.currentInputGeneration > operationEpoch {
        TypingDiagnostics.noteSkippedStaleOp()
        // 268: 跳过必须销调用方的 in-flight 登记
        // (续抓 token/展开影子 in-flight), 否则该
        // 输入的补满永久卡死。回调回主线程执行,
        // 且在 endOperation 前排队, 调用方看到的
        // pending 口径与正常完成一致。
        if let onSkipped {
          DispatchQueue.main.async { onSkipped() }
        }
        pipeline.endOperation(isKey: isKey)
        return
      }
      background()
      let semaphore = DispatchSemaphore(value: 0)
      DispatchQueue.main.async { [weak self] in
        defer { semaphore.signal() }
        guard let self,
              self.enginePipeline.beginMainPhase(generation: generation)
        else { return }
        // 274 卡顿/重输: droppable 波次 (影子/纠错/
        // 预取/续抓合并) 后台算完时若已有新键缓冲
        // 或重输排队, 本波已陈旧——发布只会多一轮
        // syncContext 合并+候选渲染, 下一键快照会
        // 重新调度影子并发布最新表。跳过发布, 走
        // onSkipped 销 in-flight 登记 (与后台段跳过
        // 同口径), 不留卡死登记。统计: 候选波次
        // avg3.17/组字、settle avg238ms, 每波主线
        // 程合并+渲染是卡顿尖峰的组成部分。
        // 275 点选优先补齐: 点选已排队时 droppable
        // 波次同样不发布 (旧只认新键缓冲/重输, 影子/
        // 续抓波会在点选落定前再合并重排一波, 前排
        // 在手指下跳变)。跳过走 onSkipped 销登记,
        // 点选按波次前表身份落定。
        if droppable,
           self.enginePipeline.bufferedKeyCount > 0
             || self.enginePipeline.hasUrgentSelection
             || self.enginePipeline.hasUrgentClear {
          TypingDiagnostics.noteSkippedStaleOp()
          onSkipped?()
          self.enginePipeline.endMainPhase()
          return
        }
        let mainPhaseStart = ProcessInfo.processInfo.systemUptime
        TestRecorder.shared.withOperation(recorderOperationId) {
          main()
        }
        TypingDiagnostics.noteMainPhase(
          ms: (ProcessInfo.processInfo.systemUptime
            - mainPhaseStart) * 1000)
        self.enginePipeline.endMainPhase()
      }
      semaphore.wait()
      pipeline.endOperation(isKey: isKey)
    }
    // 279 真取消销账: 与 execute 恰一执行。计数
    // 在移除当刻销 (pending 立即反映真实积压,
    // tolerance 让行判定不再被陈旧 op 撑大),
    // onSkipped 仍回主线程且先于 endOperation
    // 投递 (同旧跳过口径)。不强引用 RimeContext,
    // 实例已释放时 onSkipped 自行 no-op、计数照销。
    let cancel = {
      TypingDiagnostics.noteSkippedStaleOp()
      if let onSkipped {
        DispatchQueue.main.async { onSkipped() }
      }
      pipeline.endOperation(isKey: isKey)
    }
    pipeline.enqueueOperation(
      EnginePipelineState.QueuedOperation(
        generation: generation, isKey: isKey,
        droppable: droppable, epoch: operationEpoch,
        execute: execute, cancel: cancel))
  }

  /// 后台段中途需要主线程段 (容错分段追加): 同步等
  /// 主线程执行完, 与流水线主段同款串行保证。
  func dispatchMainAndWait(_ main: @escaping @MainActor () -> Void) {
    let semaphore = DispatchSemaphore(value: 0)
    DispatchQueue.main.async { [weak self] in
      defer { semaphore.signal() }
      guard let self else { return }
      self.enginePipeline.beginAuxiliaryMainPhase()
      let mainPhaseStart = ProcessInfo.processInfo.systemUptime
      main()
      TypingDiagnostics.noteMainPhase(
        ms: (ProcessInfo.processInfo.systemUptime
          - mainPhaseStart) * 1000)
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
  func captureEngineSnapshot() -> EngineSnapshot {
    let context = Rime.shared.context()
    let preedit = context.composition?.preedit ?? ""
    let commitText = Rime.shared.getCommitText()
    let status = Rime.shared.status()
    let inputKeys = Rime.shared.getInputKeys()
    var candidates: [CandidateSuggestion] = []
    // 分页模式同样抓候选走重排管线 (2026-12-24 de:
    // 分页直显引擎原始页, 精确单字被简拼压没)。
    if true {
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
      // 首抓必须够深 (2026-12-24 de/稍微大了点):
      // 旧截止+minCount 太浅, de 只抓到 7 个简拼词
      // (点的/的都/呵呵...), 精确单字 的/地/得 在抓
      // 取范围外根本没进表, 分区再对也排不出来; 长句
      // 同理整句没进首表, 前卫队这类残段占首位。
      // candidateFetch p95 1ms, 加深成本远小于选错。
      // 268 确定性首抓池: minCount == fetchCount, 池深
      // 不再随截止时间/机器负载在 min..count 间浮动
      // (旧 15-24 码池深 10..48, 同串两次打开候选池
      // 不同 -> 重排层扫到的名单不同 -> 前排整表不同,
      // wo shi yi xia la bu la 两截图)。引擎候选耗尽
      // 时返回更少仍是确定性的。截止只在抓满后生效
      // 的语义假设须真机核 candidateFetch p95/max:
      // 若长句抓满 48 显著变慢, 回退为固定截断池深
      // 而不是恢复浮动池深。
      switch inputKeys.count {
      case ...4:
        fetchCount = 40
        fetchDeadlineMs = 20
        fetchMinCount = 40
      case 5...8:
        // 274 卡顿: 40->32, 与 9-14 码同池深
        // (minCount==fetchCount 确定性不变)。
        // 统计 1-8 码 syncContext avg13.9ms 为各
        // 桶最高、占抓取量 74%, 每键强制生成+
        // 重排扫描 40 个候选; 展开深度靠预取/
        // 续抓补到 48/96, 主条前排不受影响。
        // <=4 码保留 40 (单音节单字深度)。
        fetchCount = 32
        fetchDeadlineMs = 18
        fetchMinCount = 32
      case 9...14:
        // 270 卡顿: 固定截断池 48->32 (minCount==
        // fetchCount 确定性不变)。269 统计引擎
        // 15-24 码 avg43.8ms/p95 150ms, 每键强制
        // 生成 48 个长句候选 + 主线程重排全扫 48;
        // 展开深度靠预取/loadMore 续抓到 48/96。
        // 代价: 引擎 rank>32 的学习/上下文词不进
        // 首表 (看低位点选/记忆词统计)。
        fetchCount = 32
        fetchDeadlineMs = 14
        fetchMinCount = 32
      case 15...24:
        fetchCount = 24
        fetchDeadlineMs = 14
        fetchMinCount = 24
      default:
        fetchCount = 12
        fetchDeadlineMs = 12
        fetchMinCount = 12
      }
      let fetchStart = ProcessInfo.processInfo.systemUptime
      candidates = candidateListLimit(
        index: 0, highlightIndex: highlightIndex,
        count: fetchCount, deadlineMs: 0,
        minCount: fetchMinCount,
        trackFetchEnd: false)
      TypingDiagnostics.noteCandidateFetch(
        ms: (ProcessInfo.processInfo.systemUptime - fetchStart) * 1000,
        inputLength: inputKeys.count)
    }
    // 前缀候选影子查询 (引擎零候选时换前缀查再恢复)
    // 是两次整串翻译, 必须在后台段做, 不能留主线程。
    var prefixShadow: PrefixCandidateShadow?
    var finalContext = context
    if candidates.isEmpty, status.isComposing {
      prefixShadow = capturePrefixCandidateShadow(preedit: preedit)
      if let prefixShadow {
        finalContext = prefixShadow.restoredContext ?? context
      }
    }
    // 276 卡拼音根因修复: 整音节影子 (至多 5 读法 x
    // 锁段+抓取+恢复两次重译, 外加尾段组合一次) 与
    // 分段短词影子 (长组字至多 4 音节组 x 换入+恢复)
    // 原在快照内同步跑完才发布首波——exact 候选早已
    // 抓齐, 拼音行/候选却等影子; 同步路径 (点选/锁
    // 拼音/退格后 syncContext) 更是在主线程跑整批
    // 影子。现快照只带缓存命中的整音节影子 (零引擎
    // 调用, 同串重打首波即含锚点不跳变), 未命中由
    // syncContext 发布后调度 droppable 影子 op 异步
    // 合并 (scheduleFullParseShadow), 短词影子同理
    // 恒走 schedulePartialWordCandidates。影子 op 在
    // 读法/音节组检查点认新键/点选/重输让行, 点选
    // 至多等一个检查点块, 不等整批影子。
    var fullParseShadow: PartialWordShadow?
    var firstWaveFillTriggered = false
    var firstWaveFillSubqueries = 0
    var firstWaveFillPartial = false
    var firstWaveFillEligible = false
    var firstWaveFillSkippedBacklog = false
    if status.isComposing, prefixShadow == nil,
       !candidates.isEmpty {
      let remainingKeys = remainingKeysForSnapshot(
        preedit: preedit, fullKeys: inputKeys)
      fullParseShadowCacheLock.lock()
      let cached = fullParseShadowCache[inputKeys]
      let negative = fullParseShadowNegativeCache
        .contains(inputKeys)
      fullParseShadowCacheLock.unlock()
      if let cached, cached.prefixKeys == remainingKeys {
        fullParseShadow = cached
      } else if cached == nil, !negative,
                let plan = Self.firstWaveFillPlan(
                  preedit: preedit,
                  remainingKeys: remainingKeys,
                  candidates: candidates) {
        firstWaveFillEligible = true
        if Thread.isMainThread
          || enginePipeline.hasNewerKeyWork
          || enginePipeline.hasUrgentSelection
          || enginePipeline.hasUrgentClear {
          firstWaveFillSkippedBacklog = true
        } else {
        // 282 首波稀疏同步补位 (见 firstWaveFill
        // Plan): 只在后台快照段跑, 主线程同步
        // 路径 (点选/锁拼音短组字) 不补, 仍走
        // idle; 有新键/urgent 积压时本快照已
        // 陈旧, 不为它付子查询。补位结果随首波
        // 发布 (waves 恒 1), 部分读法不入缓存,
        // idle 单波补全剩余读法靠合并去重。
        firstWaveFillTriggered = true
        firstWaveFillPartial = plan.isPartial
        fullParseShadow = captureFullParseShadow(
          preedit: preedit, fullKeys: inputKeys,
          remainingKeys: remainingKeys,
          candidates: candidates,
          readingLimit: plan.readingLimit)
        firstWaveFillSubqueries =
          lastFullParseShadowQueryCount
        }
      }
    }
    let partialShadow: PartialWordShadow? = nil
    return EngineSnapshot(
      context: finalContext,
      commitText: commitText,
      isComposing: status.isComposing,
      inputKeys: inputKeys,
      candidates: candidates,
      prefixShadow: prefixShadow,
      partialShadow: partialShadow,
      fullParseShadow: fullParseShadow,
      firstWaveFillTriggered: firstWaveFillTriggered,
      firstWaveFillSubqueries: firstWaveFillSubqueries,
      firstWaveFillPartial: firstWaveFillPartial,
      firstWaveFillEligible: firstWaveFillEligible,
      firstWaveFillSkippedBacklog:
        firstWaveFillSkippedBacklog)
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
    // 270: minCount == count, 前缀影子池深恒定
    // (stability-268 残余 7 处之一)。
    let shadowCandidates = candidateListLimit(
      index: 0, highlightIndex: shadowHighlightIndex, count: 12,
      deadlineMs: 0, minCount: 12, trackFetchEnd: false)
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
      self.enginePipeline.beginKeyDrainExecution()
      defer { self.enginePipeline.endKeyDrainExecution() }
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
            box.snapshot = self.captureEngineSnapshot()
          }
          break
        }
        // 无屏障且缓冲又有新键: 当前状态已过期, 跳过
        // 快照直接合并下一批, 只算最新。
        if self.enginePipeline.bufferedKeyCount > 0 {
          continue
        }
        box.snapshot = self.captureEngineSnapshot()
        // 270 卡顿: 抓取期间又有新键入缓冲时本快照
        // 已陈旧一音节, 旧实现仍发布 + 整轮
        // syncContext 波次。组字中且无提交时丢弃
        // 陈旧快照, 合并下一批只算最新; 有提交
        // (commitText 非空) 不丢, 提交顺序优先。
        if self.enginePipeline.bufferedKeyCount > 0,
           let snapshot = box.snapshot,
           snapshot.isComposing,
           snapshot.commitText.isEmpty {
          box.snapshot = nil
          continue
        }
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
      // 274 重输: 清组字已排队时本排水快照已陈旧,
      // 不发布 (显示已由 reset 乐观清空), 免组字
      // 闪回一帧再被清; defer 的 finishKeyDrain
      // 照常再调度重输之后的新键。提交快照例外:
      // commitText 非空必须上屏, 不能吞。
      if self.enginePipeline.hasUrgentClear,
         box.snapshot?.commitText.isEmpty ?? true {
        return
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

  /// 纯决策逻辑: 判断一组连续按键是否可安全合并为一次 replaceInput。
  /// 与 applyPlainKeyRun 共用, 便于单测直接覆盖 P1-2 全锁态追加数字场景。
  static func planPlainKeyRun(
    current: String,
    run: [EngineKeyInput]
  ) -> (edited: String, coalescible: Bool) {
    var edited = current
    var coalescible = !run.isEmpty
    var appendedDigit = false
    for key in run {
      switch key {
      case .text(let text):
        if text.contains(where: { $0.isNumber }) {
          appendedDigit = true
        }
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
    // 当前输入含字母 (边栏已锁段, 含全字母全锁态如 "an") 且已有数字或本次追加数字时,
    // 整串 replaceInput 会调 ctx->Clear() 清空 locked_spans_ (例如已锁 "an" 追加 "2"
    // 被重切为 a'n), 必须回退逐键喂以保留段锁 (P1-2)。
    // 纯 26 键 (字母+字母, 无数字) 与无锁纯九键 (纯数字) 仍可安全合并。
    if current.contains(where: { $0.isLowercase }),
       current.contains(where: { $0.isNumber })
         || appendedDigit
         || edited.contains(where: { $0.isNumber }) {
      coalescible = false
    }
    return (edited, coalescible)
  }

  static func executePlainKeyRun(
    _ run: [EngineKeyInput],
    currentInput: () -> String,
    preedit: () -> String,
    replaceInput: (String) -> Bool,
    inputText: (String) -> Bool,
    inputKeyCode: (Int32, Int32) -> Bool
  ) -> Bool {
    let current = currentInput()
    let (edited, coalescible) = planPlainKeyRun(current: current, run: run)
    if coalescible, edited == current {
      return true
    }
    let currentPreedit = preedit()
    let hasSelectedSegment = currentPreedit.unicodeScalars.contains {
      (0x4E00...0x9FFF).contains($0.value)
        || (0x3400...0x4DBF).contains($0.value)
    }
    if coalescible, !edited.isEmpty, !hasSelectedSegment,
       replaceInput(edited) {
      return true
    }
    var handled = true
    for key in run {
      switch key {
      case .text(let text):
        handled = inputText(text)
      case .backspace:
        handled = inputKeyCode(XK_BackSpace, 0)
      case .code(let code, let modifier, _):
        handled = inputKeyCode(code, modifier)
      }
    }
    return handled
  }

  /// 纯组字键段合并应用 (后台段): 把整段键的净效果
  /// (追加字符/退格删尾) 算到当前输入串上, 一次
  /// replaceInput 只翻译一次。已有选定分段 (preedit
  /// 含汉字) 或净效果越界/清空时回退逐键喂, 语义
  /// 与旧逐键路径一致。返回最后键是否被处理。
  func applyPlainKeyRun(_ run: [EngineKeyInput]) -> Bool {
    Self.executePlainKeyRun(
      run,
      currentInput: { Rime.shared.getInputKeys() },
      preedit: { Rime.shared.context().composition?.preedit ?? "" },
      replaceInput: { Rime.shared.replaceInput($0) },
      inputText: { Rime.shared.inputKey($0) },
      inputKeyCode: { code, modifier in
        Rime.shared.inputKeyCode(code, modifier: modifier)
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
