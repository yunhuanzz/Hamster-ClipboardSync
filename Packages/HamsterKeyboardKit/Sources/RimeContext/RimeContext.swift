//
//  RimeContext.swift
//
//
//  Created by morse on 2023/6/30.
//

import Foundation
import Combine
import HamsterKit
import OSLog
import RimeKit

/// RIME 运行时上下文
public class RimeContext {
  /// 拼音首字母 -> 九键数字 (overlayMatches 简拼匹配用)。
  private static let pinyinInitialDigitMap: [Character: Character] = [
    "a": "2", "b": "2", "c": "2", "d": "3", "e": "3", "f": "3",
    "g": "4", "h": "4", "i": "4", "j": "5", "k": "5", "l": "5",
    "m": "6", "n": "6", "o": "6", "p": "7", "q": "7", "r": "7", "s": "7",
    "t": "8", "u": "8", "v": "8", "w": "9", "x": "9", "y": "9", "z": "9",
  ]

  /// 最大候选词数量
  public private(set) lazy var maximumNumberOfCandidateWords: Int = 20

  /// 是否使用 IRimeContext 中分页信息
  public private(set) lazy var useContextPaging = false

  /// rime 输入方案列表
  public private(set) lazy var schemas: [RimeSchema] = UserDefaults.hamster.schemas {
    didSet {
      UserDefaults.hamster.schemas = self.schemas
    }
  }

  /// rime 用户选择方案列表
  public lazy var selectSchemas: [RimeSchema] = UserDefaults.hamster.selectSchemas {
    didSet {
      UserDefaults.hamster.selectSchemas = self.selectSchemas.sorted()
    }
  }

  /// 当前输入方案
  public lazy var currentSchema: RimeSchema? = UserDefaults.hamster.currentSchema {
    didSet {
      // 注意：如果没有完全访问权限，UserDefaults.hamster 会保存失败
      UserDefaults.hamster.currentSchema = currentSchema
    }
  }

  /// 上次使用输入方案
  public lazy var latestSchema: RimeSchema? = UserDefaults.hamster.latestSchema {
    didSet {
      UserDefaults.hamster.currentSchema = currentSchema
    }
  }

  /// 用户输入键值
  public var userInputKey: String = "" {
    didSet {
      userInputKeySubject.send(userInputKey)
    }
  }

  private let userInputKeySubject = PassthroughSubject<String, Never>()
  public var userInputKeyPublished: AnyPublisher<String, Never> {
    userInputKeySubject.eraseToAnyPublisher()
  }

  /// 待上屏文字
  public private(set) lazy var commitText: String = ""

  /// 长组字引擎流水线状态 (见 EnginePipeline.swift):
  /// 后台串行队列独占引擎翻译, 主线程只应用快照。
  let enginePipeline = EnginePipelineState.shared

  /// 278 P0 统一输入状态 (单一事实源): 此前
  /// userInputKey/appliedInputKeys/展开模式/三套
  /// 影子代数分散各处, 异步波次靠各自代数+输入串
  /// 对键作废, expandedMode 更在两个视图各存一份
  /// 脱同步 (单字页出词语)。现输入意图统一在此:
  /// - generation: 每次用户意图入口 (按键/退格/
  ///   点选/锁拼音/reset) 在主线程、入队前 bump,
  ///   镜像进 EnginePipelineState 供后台检查点读;
  ///   单波影子段间认它, 陈旧段不再消费引擎队列。
  /// - compositionID: 空组字 -> 非空时递增, 区分
  ///   同串清掉重打的新旧 composition。
  /// - fullKeys/preedit: syncContext 应用快照时
  ///   与 appliedInputKeys/userInputKey 同步写入。
  /// - expandedModeRaw: 展开排法唯一存储
  ///   (0=词频, 1=单字), 视图只读写
  ///   expandedModeRaw 发布属性, 不再各存副本。
  struct InputState {
    var generation = 0
    var compositionID = 0
    var fullKeys = ""
    var preedit = ""
    var expandedModeRaw = 0
  }

  @MainActor
  var inputState = InputState()

  /// 展开排法发布口 (0=词频, 1=单字): 存储在此
  /// 一份, didSet 同步进 inputState; CandidateBar
  /// 分段控件与 CandidateWords 网格都只经它读写。
  @MainActor @Published
  public var expandedModeRaw: Int = 0 {
    didSet { inputState.expandedModeRaw = expandedModeRaw }
  }

  /// P2-1: 键盘 VC 重建或新 RimeContext 接入进程级 EnginePipelineState.shared 时,
  /// 将实例级世代号对齐并单调推进至高于单例当前值, 清空旧会话残留的 appliedInputKeys
  /// 并作废旧世代 droppable 影子, 防止新实例从 0 重计导致世代倒退与撕裂。
  @MainActor
  func alignGenerationsWithPipeline() {
    let aligned = enginePipeline.alignForNewContext(
      minInput: inputState.generation,
      minPartial: partialWordGeneration,
      minFullParse: fullParseGeneration,
      minTolerance: toleranceGeneration)
    inputState.generation = aligned.inputGeneration
    partialWordGeneration = aligned.partialGeneration
    fullParseGeneration = aligned.fullParseGeneration
    toleranceGeneration = aligned.toleranceGeneration
  }

  /// P2-1: 重新绑定当前 RimeContext 为 Rime 通知弱代理 (VC 重建且引擎常驻时调用)。
  func attachNotificationDelegate() {
    Rime.shared.setNotificationDelegate(self)
  }

  /// 278 P0 输入意图入口: 主线程、任何入队之前
  /// 调用。bump 代数并镜像后台, 取消上一意图的
  /// 延迟影子/展开预取定时器 (新意图的
  /// syncContext 会按新输入重调度)。返回新代数。
  /// 同一意图多入口重复 bump 无害 (只进不退,
  /// 单波在 syncContext 调度时认当刻代数)。
  @MainActor
  @discardableResult
  func beginInputIntent() -> Int {
    let nextGeneration = max(
      inputState.generation,
      enginePipeline.currentInputGeneration) + 1
    inputState.generation = nextGeneration
    enginePipeline.setInputGeneration(nextGeneration)
    // 281 idle 影子: 新意图 (新键/锁拼音/点选/
    // 回退/reset, 入口见各 beginInputIntent 调用
    // 点) 取消待发影子并清待发参数, 计时由新
    // 意图 syncContext 尾部 scheduleShadowWaves
    // 重新起算。连打期间影子永不建波占串行队列。
    if pendingShadowSchedule != nil {
      idleShadowCancelledCount += 1
    }
    pendingShadowSchedule = nil
    deferredShadowWorkItem?.cancel()
    deferredShadowWorkItem = nil
    expandedPrefetchWorkItem?.cancel()
    expandedPrefetchWorkItem = nil
    return inputState.generation
  }

  /// 异步按键未被引擎处理时的回退直输回调 (VC 接):
  /// 在流水线主线程段按按键顺序调用, 与同步路径
  /// tryHandle 返回 false 后 insertTextPatch 等价。
  public var onUnhandledInputText: ((String) -> Void)?
  public var onUnhandledInputCode: ((Int32) -> Void)?

  /// T9拼音，将用户T9拼音输入还原为正常的拼音
  @MainActor
  public var t9UserInputKey: String {
    // 组字已清空（例如点击「重输」/ reset）时直接返回空串，避免读取尚未刷新的引擎快照残留 preedit。
    guard !userInputKey.isEmpty else { return "" }
    // 默认切分单一事实源 (A 层): 顶部显示与候选
    // 分区/段表同源派生, 不再各选各的切分。
    // 1) 前排 exact 全覆盖证据 (符号 fu'hao/各自
    //    ge'zi/带饼干 dai'bing'gan): 显示 = 首候选
    //    读音, 逐音节码拼串 == 剩余输入。
    // 2) 3 位码整音节默认 (946 xin / 943 zhe): 引擎
    //    preedit 是简拼切分 zh'm/z'ge, 整音节单字
    //    证据定默认读音。
    // 3) 段表口径 (displaySegments, 与分区/边栏
    //    remainingPinyin 同源): 段表全字母才显,
    //    含锁定读法 (剩余含字母 = 边栏已锁定, 显
    //    用户选择不覆盖)。
    // 4) 硬转回退须码对齐校验 (t9pinyinToPinyin
    //    内验): 4394 旧口径拿引擎高亮各种 ge zhong
    //    硬截断出 ge'zh 残段, 与段表 ge'zi/首候选
    //    各自脱钩; 校验不过不显码不对齐的碎裂拼音。
    // 5) 末环音节回退 (2026-12-26 324346462 真机
    //    拼音栏 3'24346'462): 前四环全落空时按音节
    //    表 DP 切剩余数字码显音节, 永不裸显数字段;
    //    读音取舍认前排候选注释证据。仅剩余码无合
    //    法音节切分 (或单键无候选) 时保留数字段——
    //    无切分证据造读音比显数字更假。
    let remaining = sidebarRemainder().remainingKeys
    if let syllables = Self.defaultFullParseSyllables(
      remainingKeys: remaining, candidates: suggestions) {
      return committedPrefixText()
        + syllables.joined(separator: "'")
    }
    if let syllable = Self.defaultFullSyllable(
      remainingKeys: remaining, candidates: suggestions) {
      return committedPrefixText() + syllable
    }
    let preedit = rimeContext?.composition.preedit ?? ""
    let segments = Self.displaySegments(
      preedit: preedit, candidates: suggestions).segments
    if !segments.isEmpty,
       segments.allSatisfy({ Self.isLetterSegment($0) }) {
      return committedPrefixText()
        + segments.joined(separator: "'")
    }
    var preview = preedit
    // 275 硬转旁路同口径 (code-audit P1-2): preedit
    // 全单数字段 (>=3 段) 且前 10 有 B 类尾段补全
    // 时不拿引擎高亮注释硬转——967 高亮三字简拼
    // 注释硬转出 y'm's, 完全不经段表口径, 修好
    // displaySegments 也会被旁路锚回。跳过硬转后
    // preview 含数字, 落 phoneticFallback 尾段回退
    // 显 wo's。无 B 时硬转是纯声母显示的唯一证据
    // (977 x's's/559 k'k'z), 保留, 不裸显数字。
    let preeditDigitSegments = Self.remainingPreeditSegments(
      preedit.lowercased()).segments
    let pureInitialPreedit = preeditDigitSegments.count >= 3
      && preeditDigitSegments.allSatisfy {
        Self.isDigitSegment($0) && $0.count == 1
      }
    let hasTailCompletion = remaining.count >= 2
      && remaining.allSatisfy { $0 >= "2" && $0 <= "9" }
      && suggestions.prefix(10).contains {
        let tier = Self.digitCoverageTier(
          $0, totalDigits: remaining)
        return tier == 1 || tier == 2
      }
    if !(pureInitialPreedit && hasTailCompletion),
       let highlightIndex = rimeContext?.menu.highlightedCandidateIndex,
       let candidates = rimeContext?.menu.candidates,
       highlightIndex < candidates.count
    {
      let candidate = candidates[Int(highlightIndex)]
      preview = preview.t9pinyinToPinyin(comment: candidate.comment ?? "")
    }
    // 硬转结果仍含数字段 (校验不过退回数字) 时走
    // 末环音节回退, 不再 replaceT9pinyin 把数字逐
    // 位映射成假拼音, 也不裸显数字段 (324346462
    // 旧口径在此显 3'24346'462 定格)。回退切不出
    // 合法音节才显段表数字段 (无证据不造读音)。
    if preview.contains(where: { $0.isNumber }) {
      if let syllables = Self.phoneticFallbackSyllables(
        remainingKeys: remaining, segments: segments,
        candidates: suggestions) {
        return committedPrefixText()
          + syllables.joined(separator: "'")
      }
      if !segments.isEmpty {
        return committedPrefixText()
          + segments.joined(separator: "'")
      }
    }
    return preview.replaceT9pinyin
  }

  /// 九键拼音段锁定状态（按段序号对齐，消除展开左栏重复音节字面误亮，见 P2-3）。
  public struct T9SegmentLockState: Equatable {
    /// 每个已锁定段的 `(段序号 -> 锁定音节)`。
    public let lockedBySegmentIndex: [Int: String]
    /// 当前左栏对应的首个未锁定段序号（全锁或无有效段时为 nil）。
    public let activeRailSegmentIndex: Int?

    public init(
      lockedBySegmentIndex: [Int: String],
      activeRailSegmentIndex: Int?
    ) {
      self.lockedBySegmentIndex = lockedBySegmentIndex
      self.activeRailSegmentIndex = activeRailSegmentIndex
    }

    /// 按段序号判断当前左栏待选音节是否已锁定（不拿前序已锁段的字面字符串匹配当前段）。
    public func isRailSyllableLocked(_ syllable: String) -> Bool {
      guard let activeRailSegmentIndex else { return false }
      return lockedBySegmentIndex[activeRailSegmentIndex] == syllable
    }
  }

  /// 顶部拼音锁定段 (270, 274 修多段锁定变浅):
  /// 剩余码里字母即边栏锁定的音节, 但连续锁两段
  /// 后剩余码是字母连写 (houxuan+数字, 无分隔),
  /// 旧实现按非字母切分得到单个 "houxuan", 在
  /// 显示拼音 "hou'xuan'..." 里搜不到, 于是锁第
  /// 二段后第一段也变浅、后续全不深。现按显示
  /// 拼音逐段与剩余码对齐: 段与剩余码当前位置
  /// 的字母逐字相等 = 已锁定段; 剩余码当前位置
  /// 是数字 = 未锁定段, 按段长消费数字 (显示段
  /// 长与已打码长同口径: 全拼段长=码长, 简拼/
  /// 前缀段长=已打位数)。对齐失败即停, 不猜。
  public static func t9SegmentLockState(
    in phonetic: String,
    remainingKeys: String
  ) -> T9SegmentLockState {
    let remaining = Array(remainingKeys)
    var lockedBySegmentIndex: [Int: String] = [:]
    var activeRailSegmentIndex: Int?
    var pos = 0
    var segmentIndex = 0
    for rawSegment in phonetic.split(separator: "'") {
      // 首段可能带已提交中文前缀, 只取尾部字母段对齐。
      let segment = String(rawSegment.filter {
        ($0 >= "a" && $0 <= "z") || $0.isNumber
      })
      guard !segment.isEmpty, pos < remaining.count else { break }
      if remaining[pos].isNumber {
        if activeRailSegmentIndex == nil {
          activeRailSegmentIndex = segmentIndex
        }
        // 未锁定段: 消费同长数字 (不足则消费到尾)。
        var consumed = 0
        while consumed < segment.count,
              pos < remaining.count,
              remaining[pos].isNumber {
          pos += 1
          consumed += 1
        }
        if consumed == 0 { break }
      } else {
        let letters = Array(segment)
        guard segment.allSatisfy({ $0 >= "a" && $0 <= "z" }),
              pos + letters.count <= remaining.count,
              Array(remaining[pos..<(pos + letters.count)])
                == letters
        else { break }
        lockedBySegmentIndex[segmentIndex] = segment
        pos += letters.count
      }
      segmentIndex += 1
    }
    return T9SegmentLockState(
      lockedBySegmentIndex: lockedBySegmentIndex,
      activeRailSegmentIndex: activeRailSegmentIndex)
  }

  @MainActor
  public func t9LockedSyllables(in phonetic: String) -> [String] {
    let state = Self.t9SegmentLockState(
      in: phonetic,
      remainingKeys: sidebarRemainder().remainingKeys)
    return state.lockedBySegmentIndex
      .sorted { $0.key < $1.key }
      .map { $0.value }
  }

  /// 展开页左栏锁定态（按段序号）: 与顶部显示拼音同源对齐，防止重复音节跨段误亮 (P2-3)。
  @MainActor
  public var t9SegmentLockState: T9SegmentLockState {
    Self.t9SegmentLockState(
      in: t9UserInputKey,
      remainingKeys: sidebarRemainder().remainingKeys)
  }

  /// 顶部拼音栏锁定段列表: 与顶部显示拼音同源对齐。
  @MainActor
  public var t9LockedSyllables: [String] {
    t9LockedSyllables(in: t9UserInputKey)
  }

  /// rime option 选项对应的值的缓存
  private var optionValueCache: [String: [Bool: String]] = [:]

  /// RIME 通知延迟队列 (build-105 切 26 键冻结修复)。
  ///
  /// 根因: librime 的 Service::Notify 在持有 Service::mutex_
  /// (非递归) 时同步回调 notification handler (service.cc:
  /// lock_guard 后直接调 handler)。旧实现 onChangeMode /
  /// onLoadingSchema 标了 @MainActor 却被 ObjC 在调用方线程
  /// (切方案的 cooperative 线程) 同步执行, 里面又同步调
  /// Rime API (onLoadingSchema -> applyAsciiPunctOption ->
  /// setOption -> OnOptionUpdate -> Notify), 同一线程二次抢
  /// 同一把锁自死锁, 键盘被 RunningBoard 以 0xdead10cc 杀掉。
  ///
  /// 修复: handler 本体只入队 (任意线程可调, 不碰 Rime API、
  /// 不碰 @MainActor 状态), 真正处理延迟到主队列 flush,
  /// 那时 Notify 已返回、锁已释放。flush 里调 setOption 触发
  /// 的新通知也只是入队, 由同一 flush 循环排空, 不递归。
  /// 同类通知 latest-wins 合并 (option 按选项名合并, 免得
  /// ascii_mode 的变化被别的选项顶掉; schema 只留最新),
  /// 合并后保留最新一次的位置, 先后顺序语义不变。
  private enum PendingRimeNotification {
    case option(String)
    case loadedSchema(String)

    /// 合并键: 同键只留最新一条。
    var coalesceKey: String {
      switch self {
      case .option(let option):
        let name = option.hasPrefix("!") ? String(option.dropFirst()) : option
        return "option:" + name
      case .loadedSchema:
        return "schema"
      }
    }
  }

  private let rimeNotificationLock = NSLock()
  private var pendingRimeNotifications: [PendingRimeNotification] = []
  private var isRimeNotificationFlushScheduled = false
  private var isFlushingRimeNotifications = false

  /// flushUserDictionary() 的重入守卫 (落盘键本身不触发 syncContext,
  /// 这里只是防御未来 processor 变化导致递归)。
  private var isFlushingUserDictionary = false

  /// 262 上屏尖峰修复的延迟合并落盘计时 (见
  /// scheduleDeferredUserDictionaryFlush)。存储属性必须放类本体,
  /// extension 里不允许 (263 修 262 编译错)。
  private var deferredFlushWorkItem: DispatchWorkItem?

  /// 用户选择的候选拼音
  /// 注意：只保存最近一次选择的拼音和拼音开始位置及长度
  public lazy var selectCandidatePinyin: (String, Int, Int)? = nil

  /// 边栏点选用剩余输入快照 (offset, 剩余输入码): 在边栏列表生成时
  /// (getPinyinCandidates, 唯一调用点是边栏刷新) 捕获, 因为那一刻的
  /// preedit 是已知好的 (列表就是从它推导出来的)。点选时用这个快照,
  /// 不再在点选时刻重读可能已失效的 cached preedit —— #42 回归就是
  /// 点选时刻 preedit 变成 "" 或只剩已提交词, offset 算成全长、剩余
  /// 为空, 重敲只剩被点音节, 天气整个丢了。仅当列表非空时更新。
  var lastSidebarRemainder: (offset: Int, remainingKeys: String)?

  /// commitFinishedCompositionIfNeeded 兜底提交的连续失败计数,
  /// 满 3 次自禁用 (见该函数注释)。存储属性必须放类本体,
  /// extension 里不允许。
  private var commitFallbackFailures = 0

  /// 字母模式
  @MainActor
  public lazy var asciiMode: Bool = false

  /// 英文标点 (ascii_punct, 栖字标点样式 english 时 true)。
  /// 键盘启动前由 VC 按配置写入 (setAsciiPunct), 之后每次切方案
  /// 重打到引擎 (方案加载会把 switch 选项重置回方案默认值,
  /// 见 setupRimeInputSchema / switchLatestInputSchema /
  /// onLoadingSchema 里的 applyAsciiPunctOption)。
  public var asciiPunct: Bool = false

  /// 280 P0-3 候选发布版本: 每次 suggestions 表
  /// 签名变化的发布都携带 (compositionID,
  /// generation, wave, snapshotVersion)。wave =
  /// 同一 generation 内第几波表签名变化 (首波=1,
  /// 影子合并/纠错第二发布递增), snapshotVersion
  /// 进程内单调。点选/展开快照捕获本版本, 执行
  /// 时与当前版本比对: generation 已变说明显示表
  /// 已属旧意图, 身份恢复必须走 displayedInput
  /// 校验, 不许只靠 text 在新表里找回。
  public struct CandidatePublicationVersion: Equatable {
    var compositionID = 0
    var generation = 0
    var wave = 0
    var snapshotVersion = 0
  }

  @MainActor
  var candidatePublicationVersion =
    CandidatePublicationVersion()

  /// 280 补修 P0-3 读者: 点选捕获的发布版本与
  /// 执行时当前发布版本比对, 决定能否在当前表
  /// 里按 text+index+subtitle 找回身份。composition
  /// 已换 = 新组字表, 禁止找回 (走 displayedInput/
  /// tapInput 直上屏校验)。generation 单独变化
  /// 不否决排队点选: 点选自身 bump 后同输入的
  /// 下一波发布本就携带新 generation, 输入未变
  /// 时找回仍是同一意图的候选; generation 的
  /// 否决作用在展开快照路径 (displayedInput 是
  /// preedit 字符串, 同串重打时只有 generation
  /// 能区分, 见 selectDisplayedCandidate)。
  /// tapInput 为空保持旧放行口径 (displayedInput
  /// 为空不误丢)。
  static func publicationAllowsTextRecovery(
    tap: CandidatePublicationVersion,
    current: CandidatePublicationVersion,
    tapInput: String, appliedInput: String
  ) -> Bool {
    guard tap.compositionID == current.compositionID
    else { return false }
    return tapInput.isEmpty || appliedInput == tapInput
  }
  @MainActor
  private var lastPublishedSignature = 0

  /// 候选字
  @MainActor @Published
  public var suggestions: [CandidateSuggestion] = [] {
    didSet {
      // 一致性测试记录器钩子 1/9: 全部候选发布落点。
      TestRecorder.shared.candidatePublished(context: self)
      // 263 候选稳定检测: 同输入多波发布 (首表/影子/
      // 纠错/预取续抓) 的波次与首末间隔, 只传哈希。
      var hasher = Hasher()
      // 280: 全表哈希 (旧只 prefix(12), 展开续抓
      // 尾部变化不算新波、发布版本不递增); 表长
      // ≤96, 每波 O(n) 可接受。subtitle 入哈希,
      // 同文异读换位也算新波。
      for candidate in suggestions {
        hasher.combine(candidate.text)
        hasher.combine(candidate.index)
        hasher.combine(candidate.subtitle)
        hasher.combine(candidate.isAutocomplete)
      }
      hasher.combine(suggestions.count)
      // 280 P0-3 发布版本落账 (签名变化才算新波,
      // 原样重发不递增): generation 变化重置 wave。
      let signature = hasher.finalize()
      if signature != lastPublishedSignature {
        lastPublishedSignature = signature
        if candidatePublicationVersion.generation
          != inputState.generation
          || candidatePublicationVersion.compositionID
            != inputState.compositionID {
          candidatePublicationVersion.wave = 1
        } else {
          candidatePublicationVersion.wave += 1
        }
        candidatePublicationVersion.compositionID =
          inputState.compositionID
        candidatePublicationVersion.generation =
          inputState.generation
        candidatePublicationVersion.snapshotVersion += 1
      }
      TypingDiagnostics.noteCandidateWave(
        inputHash: suggestions.isEmpty
          ? 0 : enginePipeline.appliedInputKeys.hashValue,
        signature: signature)
      // gate270 S1/S2 适配 stage270 冻结表: 展开期
      // 波次 (影子单字/纠错) 在定格后落地时, 新成员
      // 按 append-only 追加冻结表尾 (保定格/显示序),
      // 重开不丢单字/纠错; 恢复锁定后不再更新
      // (重开恒同表)。gate 的 expandedTableCache
      // 字典与 stage270 expandedFrozenTable 同义,
      // 合并只保留后者 (带 preedit/incomplete/显示序)。
      if expandedFrozenForCurrentInput,
         expandedFrozenRestoredInput != expandedAttemptedInput,
         !expandedAttemptedInput.isEmpty,
         expandedAttemptedInput
           == enginePipeline.appliedInputKeys,
         suggestions.count > 3 {
        // 275: 旧 append-only 只追加新成员、保定格序,
        // 迟到波次 (纠错/影子) 已把可见表重排后,
        // 重开恢复却回退到定格序——用户看到的表与
        // 重开表不同 (gate repeat-expand e1!=e2,
        // e2==e3)。恢复锁定前冻结表跟踪最新发布表
        // (成员+序), 重开=上次所见; 锁定后不再更新。
        expandedFrozenTable =
          Self.normalizedHighlight(suggestions)
      }
    }
  }

  /// 常用语补全当前匹配到的输入 (字母/数字), 空 = 没有补全在展示。
  /// 驱动候选栏显隐: 英文/数字键盘打字不走 RIME, userInputKey 为空,
  /// 候选栏只认这个值才会在 123/英文键盘上出现
  /// (见 KeyboardToolbarView.combine)。
  public var phraseCompletionInput: String = "" {
    didSet {
      // 同值不发: syncContext 每键都赋值 (多数是 "" 或同一前缀),
      // 旧实现每键都触发工具栏 updateCandidateBar 一整轮
      // (约束切换/显隐/拼音行), 与 userInputKey 那轮重复。
      guard oldValue != phraseCompletionInput else { return }
      phraseCompletionInputSubject.send(phraseCompletionInput)
    }
  }

  private let phraseCompletionInputSubject = PassthroughSubject<String, Never>()
  public var phraseCompletionPublished: AnyPublisher<String, Never> {
    phraseCompletionInputSubject.eraseToAnyPublisher()
  }

  /// 当前展示的常用语补全: 短语原文 + 已输入长度 + 点选时要删的
  /// 文档前缀长度。中文组字时 deletePrefixCount = 0 (输入在组字区,
  /// 不在文档里, 点选只清 marked 再插短语)。
  public var phraseCompletion: (phrase: String, typedLength: Int, deletePrefixCount: Int)? = nil

  /// 点选常用语补全后真正写文档的回调 (VC 接, 它持有 textDocumentProxy)。
  /// 参数: 短语原文, 要删的文档前缀长度, 当初匹配的输入 (VC 校验用)。
  public var onApplyPhraseCompletion: ((String, Int, String) -> Void)?

  /// 边栏点选替换前, 把已选定的词先写入文档的回调 (VC 接, 它持有
  /// textDocumentProxy)。参数: preedit 里已选定的前导文字。
  /// 部分选词不产生引擎 commit: librime 的 OnSelect 只 Close 段,
  /// 不调 CommitText, 所以 selectCandidate 后 getCommitText() 为空,
  /// 选定的词只存在于 composition preedit 里, 从未进文档; 边栏替换
  /// 的 reset()+重敲剩余输入会把这段 preedit 一起销毁, 点一次边栏
  /// 就丢一段已选的词 (Bug A: 点 今天 再点边栏 tian, 今天就没了)。
  /// 替换真正执行前 (守卫通过后、reset() 前) 调一次, 把这段文字落
  /// 到文档里; 重敲的剩余输入只补后面的词, 整句才完整。无已选文字
  /// 时不调用 (空串不回调)。
  public var onFlushCommittedTextBeforeSidebarReplace: ((String) -> Void)?

  /// 首个引擎候选 (跳过常用语补全项): 顶字上屏/首选上屏用的都是
  /// 引擎候选, 补全短语只能点选上屏, 不能被空格/符号/emoji 顶上去。
  @MainActor
  public var firstEngineSuggestion: CandidateSuggestion? {
    suggestions.first(where: { $0.index >= 0 })
  }

  /// 第 n (0-based) 个引擎候选的显示下标, 供首选/次选/三选快捷指令用
  /// (补全项占了首位时, 快捷指令仍要选中第 n 个引擎候选, 不能错位)。
  @MainActor
  public func displayIndexOfEngineCandidate(at enginePosition: Int) -> Int? {
    var position = -1
    for (index, suggestion) in suggestions.enumerated() where suggestion.index >= 0 {
      position += 1
      if position == enginePosition { return index }
    }
    return nil
  }

  /// 候选栏当前显示的是不是引擎建议之外的东西 (第 15 轮: 联想词 /
  /// 英文纠错)。共用 suggestions 一个数组 (候选栏只认这一个数据源),
  /// 靠这个 kind 区分; 引擎建议每次写入都走 setEngineSuggestions()
  /// 把 kind 置回 .none, 所以中文一打字联想/纠错就消失, 不会串台。
  @MainActor @Published
  public var externalSuggestionsKind: ExternalSuggestionKind = .none

  /// 联想词点选后真正写文档的回调 (第 15 轮): RimeContext 只决定“点了哪个”,
  /// 写文档由持有 textDocumentProxy 的 VC 接 (见 KeyboardInputViewController)。
  public var onApplyAssociationText: ((String) -> Void)?

  /// 英文纠错点选后换词的回调 (第 15 轮): 同上, VC 里走
  /// insertAutocompleteSuggestion (替换当前词 + 补空格)。
  public var onApplyEnglishCorrection: ((AutocompleteSuggestion) -> Void)?

  /// 前缀候选模式: 引擎对完整九宫格输入给不出候选时, 展示最长合法前缀的候选。
  /// (用户乱按的长串常常整体切不全, 但前半段是合法音节; 微信会给前缀候选,
  /// 我们之前只显示一串字母。) 引擎输入始终保持完整串, 只有候选列表来自前缀;
  /// 选词时先把引擎换回前缀再选, 选完把尾巴数字重新敲回去。
  /// 为 true 时, suggestions 属于 prefixCandidateInput, 不是完整输入。
  @MainActor
  var isShowingPrefixCandidates = false

  /// 前缀候选对应的输入 (最长合法前缀, 全数字串)。
  @MainActor
  private var prefixCandidateInput = ""

  /// 前缀之后的尾巴数字 (选词后要重新敲回引擎的新输入)。
  @MainActor
  private var prefixCandidateTail = ""

  /// 展示前缀候选时引擎里实际的完整输入 (全数字串)。
  @MainActor
  private var prefixCandidateFullInput = ""

  /// 九键容错候选 (index=-3) 点选回放登记, 见 NineKeyTolerance。
  @MainActor
  var toleranceSelections: [UUID: ToleranceSelection] = [:]

  /// 九键容错影子查询缓存 (变体全码 -> 前 3 候选), 进程内。
  @MainActor
  var toleranceCandidateCache: [String: [(text: String, subtitle: String?, engineIndex: Int)]] = [:]

  /// 九键容错防抖任务: 停顿后才算, 按键路径零影子查询
  /// (热修复 2026-12-22, 见 NineKeyTolerance.schedule)。
  /// 分段短词候选 (index=-4) 点选回放登记与代数,
  /// 见 PartialWordCandidates。
  @MainActor
  var partialWordSelections: [UUID: PartialWordSelection] = [:]
  /// 默认整音节影子结果缓存 (fullKeys -> 影子候选,
  /// 含无命中负缓存): 同串退格重打/重复输入不再付
  /// 两次整句重译。提交/分段学习时失效, 学习后的
  /// 新序不被旧缓存压住; 普通 reset 不清。后台抓
  /// 取与主线程失效共用,
  /// 锁保护。
  var fullParseShadowCache: [String: PartialWordShadow] = [:]
  var fullParseShadowNegativeCache: Set<String> = []
  /// 282 诊断: 最近一次 captureFullParseShadow
  /// 真实引擎子查询数 (读法锁段查询 + 尾段组合
  /// 查询; 缓存命中/负缓存为 0)。后台串行队列
  /// 写、快照段同队列读, 首波补位成本量化用。
  var lastFullParseShadowQueryCount = 0
  let fullParseShadowCacheLock = NSLock()
  /// 279A 增量段缓存: 短词/展开影子按前缀段
  /// (prefixFullInput+段表前缀+音节组+抓取档) 缓存
  /// 核验后候选池。长句逐键追加尾码时首 1-4 音节
  /// 前缀不变, 旧实现每键对同一前缀整串换入重译+
  /// 抓取+恢复重译 (展开影子至多 4 组 x2 次重译),
  /// 是单波合并发布后仍 waves/queue 不降的主因之一。
  /// 命中只按当前 tailKeys 重建回放登记, 零引擎调用;
  /// 池存核验全集 (不按当时 seen 截断), 组装时再
  /// 按当前 seen 过滤+原 takeLimit 截取, 与现查等价。
  /// 提交/分段学习失效同 fullParse (见
  /// invalidateFullParseShadowCache), reset 不清。
  var partialPrefixShadowCache:
    [String: [(text: String, subtitle: String?,
               engineIndex: Int)]] = [:]
  let partialPrefixShadowCacheLock = NSLock()
  @MainActor
  var partialWordGeneration = 0
  /// 276 整音节/短词影子异步化登记: 代数作废旧波,
  /// in-flight 输入进展开冻结判定 (定格等影子排空)。
  @MainActor
  var fullParseGeneration = 0
  @MainActor
  var fullParseShadowInFlightInput = ""
  @MainActor
  var partialShadowInFlightInput = ""

  @MainActor
  var toleranceWorkItem: DispatchWorkItem?
  @MainActor
  var toleranceGeneration = 0

  /// 最近一次提交 (第 14 轮第 5 项 a): (提交时的原始输入码, 提交的文字)。
  /// 仅在“刚提交、还没输别的”期间有效; 退格删掉这段文字时用来撤销学习。
  @MainActor
  public var lastCommit: (code: String, text: String)?

  /// 上一段提交的文字 (第 15 轮联想词): 用来记“上一段 -> 这段”的学习联想
  /// 对子, 以及点选联想后继续链。空提交 / 撤销学习时清掉, 联想链随之断开。
  @MainActor
  public var previousCommitText: String? {
    didSet {
      // 会话近期加权统一记录点 (见 SessionRecency):
      // 整段/分段/联想/常用语提交都落到这里。
      if let previousCommitText {
        recordSessionRecency(previousCommitText)
        // 上下文窗口累积 (262): previousCommitText 只留
        // 最后一段, 分段提交「帮我优化+一下」后前文只剩
        // 一下, 搭配键优化整类丢失。累积最近 16 字作
        // 上下文重排前文; 整段提交已含旧窗口时不重复拼。
        if recentContextText.isEmpty
          || previousCommitText.hasPrefix(recentContextText) {
          recentContextText = previousCommitText
        } else if !recentContextText.hasSuffix(previousCommitText) {
          recentContextText = String(
            (recentContextText + previousCommitText).suffix(16))
        }
      } else {
        recentContextText = ""
      }
    }
  }

  /// 最近提交累积窗口 (<=16 字, 上下文重排前文用)。
  @MainActor
  var recentContextText = ""

  /// 会话近期提交表与提交计数 (见 SessionRecency)。
  @MainActor
  var sessionRecentCommits: [SessionRecentCommit] = []
  @MainActor
  var sessionCommitCounter = 0

  /// 本次引擎操作开始前的原始输入码 (提交归属用): tryHandleInputText /
  /// tryHandleInputCode / selectCandidate 在调引擎前快照, syncContext 在
  /// 出现 commitText 时把它和文字一起记进 lastCommit。
  @MainActor
  var pendingCommitCode = ""

  /// 本次点选开始时组字里已选定的前段 (如先选「添加」再选
  /// 「常用语」时的「添加」)。只活在 preedit 里、还没进文档:
  /// 直上屏/补全/emoji 等 reset+只插段文字的旁路必须把它
  /// 前置, 引擎提交若没带它必须落盘补回, 否则前段消失
  /// (2026-12-24: 添加常用语分两段选, 只剩常用语)。
  @MainActor
  var selectionCommittedPrefix = ""

  /// 引擎选词后核对: commitText 非空却不以已选前段开头 =
  /// 前段被提交链丢了, 同步落盘补回 (VC 的 commit 插入在
  /// userInputKey sink 里异步排队, 这里同步插必在它之前,
  /// 顺序为前段 -> 本段)。commitText 已带前段则什么都不做,
  /// 不重复。commitText 空 = 还在组字, 前段仍在 preedit,
  /// 下次点选重新捕获, 这里不动。
  @MainActor
  func flushSelectionPrefixIfCommitDroppedIt() {
    let prefix = selectionCommittedPrefix
    guard !prefix.isEmpty, !commitText.isEmpty,
          !commitText.hasPrefix(prefix) else { return }
    Logger.statistics.warning(
      "partial chain: commit '\(self.commitText)' dropped prefix '\(prefix)', flushing prefix first")
    selectionCommittedPrefix = ""
    onFlushCommittedTextBeforeSidebarReplace?(prefix)
  }

  /// 本次组字里已逐段记进记忆词日志的选词 (码, 词), 按选中
  /// 顺序。build-109 根因修复: 记忆词以前只在整段提交时记,
  /// 分段选词不产生 commit、整句提交又 >8 字被拒, 正常打字
  /// 页面恒为 0。现在每次点选候选即逐段记 (recordSegmentSelection),
  /// 整段提交时若 commitText 正好是这些段的拼接, 不再整段
  /// 重记一遍。reset() 清空。
  @MainActor
  var recordedSegmentsThisComposition: [(code: String, text: String)] = []

  /// 正在执行的点选 (引擎 select 前记下, syncContext 提交
  /// 分支靠它判断本次 commit 是否已被分段记录覆盖, 免得
  /// 单段词点选上屏被记两次)。previousText 是点选前的
  /// 上一段, 联想对子按它记 (提交分支会改 previousCommitText
  /// 为整段, 不能等选完再读)。
  @MainActor
  var pendingSegmentSelection: (text: String, subtitle: String?, remainingBefore: String, previousText: String?)?

  /// 上一段提交的时刻 (联想链时效): 空提交/标点不再断链
  /// (以前提交福建省后按一下空格, 链就断了, 厦门市永远
  /// 学不到), 改为超过 2 分钟没接续才断, 免得隔很久的
  /// 两句不相干的话被记成对子。
  @MainActor
  var previousCommitAt: Date?

  /// 最近一次整段提交的分段记录 (退格撤销时逐段撤销日志
  /// 计数; 空格整段上屏时为空, 撤销走整段码)。
  @MainActor
  var lastCommitSegments: [(code: String, text: String)] = []

  /// 本次组字期间选中过的最差显示名次 (1-based, 栖字上下文学习
  /// 闸①): selectCandidate 按显示序记, 空格/回车上屏按高亮
  /// 名次记; 分段选词时任一段选了非首选, 整句上屏都算纠正
  /// 选中、要学习。syncContext 上屏分支消费后清掉; nil = 本次
  /// 组字没选过候选 (标点顶字等), 按名次 1 处理不学习。
  @MainActor
  private var pendingSelectionRank: Int?

  /// 输入统计 (InputStatisticsStore, 本地 only): 本次组字
  /// 翻页/展开候选次数, 下一次选词/上屏事件消费后清零。
  @MainActor
  private var statsPageFlipsThisComposition = 0

  /// 输入统计: 本次点选候选的显示名次 (1-based), 供
  /// recordSegmentSelection 记事件; selectCandidate 在
  /// 选词前写入 (与 pendingSelectionRank 的最差名次不同,
  /// 统计要的是每段各自的名次)。
  @MainActor
  private var statsPendingSegmentRank: Int?

  /// 输入统计: 上一次上屏后联想列表展示过的时刻。紧接着
  /// 的下一次上屏事件记 predictionShown 并消费; 超过
  /// 120 秒没接续视为过期 (与联想链时效一致), 不计分母。
  @MainActor
  private var statsPredictionShownAt: Date?

  /// 输入统计: 最近一次已记事件 (id, 上屏文字剩余部分,
  /// 时刻), 供上屏后退格纠错逐字核对归属 (30 秒窗口,
  /// 见 noteBackspaceBeforeDelete)。
  @MainActor
  private var statsLastCommit: (id: String, remainingText: String, at: Date)?

  /// 输入统计 (263): 点按当刻捕获的显示序前 10 名候选,
  /// 下一次 recordStatsEvent 消费。点选有积压排队执行时
  /// 候选表已换, 必须在点按入口抓, 不能等选词落定再读
  /// suggestions (那已是下一段/联想的表)。未选不标负,
  /// 口径见 InputStatisticsStore 文件头。
  @MainActor
  private var statsPendingShownCandidates: [String]?

  /// 输入统计 (263): 本次组字中退格删拼音次数与退格后
  /// 重打标记, 下一次选词/上屏事件消费清零 (分段选词
  /// 归到下一个选中的段, 与 statsPageFlips 同口径)。
  @MainActor
  private var statsCompositionBackspaces = 0
  @MainActor
  private var statsRetypedInComposition = false

  /// 输入统计 (263): 上屏后退格纠错发生的时刻, 紧接的
  /// 下一次上屏记 retypedAfterCorrection 并消费;
  /// 超过 120 秒过期不记 (与联想链时效一致)。
  @MainActor
  private var statsCorrectionRetypeAt: Date?

  /// 输入统计 (263): 本次组字边栏锁拼音锁过的音节
  /// (锁定顺序), 下一次选词/上屏事件消费清零。
  @MainActor
  private var statsLockedSyllables: [String] = []

  /// 坏候选标记: 当前组字里标记过、还没定稿的快照。
  /// 标记当刻已落盘 (pending), 从这次组字选词上屏时
  /// recordStatsEvent 补 chosen 定稿, 组字被取消 (reset)
  /// 时记 cancelled; 同时只挂一条, 再标记先把旧的记
  /// cancelled。内部 reset+重敲 (忘记记忆 restoreInput、
  /// 边栏替换旧路径) 不算取消, 靠
  /// suppressFlagCancelOnReset 放行。
  @MainActor
  private var pendingFlaggedCandidate: FlaggedCandidate?

  /// 全拼优先降权的学过词豁免缓存 (记忆词日志 + 个人词库
  /// 覆盖层词面): 每键读日志文件/队列同步会拖慢打字,
  /// 60 秒或上屏后刷新一次 (上屏置 stale, 下次组字首键
  /// 刷新, 手动选过的简拼词下次不再被降)。
  @MainActor
  private var learnedExemptCache: (at: Date, words: Set<String>)?
  /// 按码绑定的学过豁免缓存 (matchCodes 键 -> 词集),
  /// 随 learnedExemptCache 刷新一并失效。
  @MainActor
  private var learnedExemptBoundCache: [String: Set<String>] = [:]
  @MainActor
  private var learnedJournalCache: [LearnedWordJournalEntry] = []

  /// 引擎当前 userDataDir 是否记录器临时副本, 与
  /// 最近一次启动参数 (记录开关边沿重启引擎用)。
  var engineUsesRecorderCopy = false
  var lastStartHasFullAccess = true
  var lastStartIsNineGrid: Bool?
  var lastStartSimplifiedModeKey = ""
  /// 记忆词日志按规范码索引 (流畅衰减修复): 豁免/提权
  /// 以前每键全表扫描日志 (真机 1148 条、封顶 2000 条,
  /// 每条两次 canonicalCandidateCode 字符串分配, 且
  /// 异步影子合并每键重复扫)。索引随日志刷新重建
  /// (60 秒/上屏后), 查询只碰命中条目: anyIndex 含
  /// code+pinyin 两路规范码 (豁免), codeIndex 只含
  /// code (提权), anyKeys 排序供前缀区间二分。
  @MainActor
  private var learnedJournalAnyIndex: [String: [Int]] = [:]
  @MainActor
  private var learnedJournalCodeIndex: [String: [Int]] = [:]
  @MainActor
  private var learnedJournalAnyKeys: [String] = []
  @MainActor
  private var learnedOverlayCache: [PersonalWordOverlay] = []
  @MainActor
  private var learnedExemptStale = true

  /// 内部 reset+重敲期间为 true: reset() 不把待定稿
  /// 标记记 cancelled (组字马上原样/换音节恢复)。
  @MainActor
  private var suppressFlagCancelOnReset = false

  /// 引擎有候选、但显示层全摘光了 (permanent 忘记摘掉唯一/
  /// 全部候选)。此时引擎高亮还停在被忘词上, 空格送进引擎
  /// 会把它 commit 上屏并重新学习, 所以 tryHandleInputCode
  /// 在此状态吞掉空格。applyPinnedCandidates 每次同步重算,
  /// reset 清除, nextPage 追加到可见候选时清除。
  @MainActor
  var allDisplayCandidatesSuppressed = false

  @MainActor @Published
  public var rimeContext: IRimeContext? = nil

  /// rime option
  @MainActor @Published
  public var optionState: String? = nil

  /// 划动分页模式下，当前页码，从 0 开始
  public lazy var pageIndex: Int = 0

  /// 根据页码计算首个候选文字索引
  public var candidateIndex: Int {
    pageIndex * maximumNumberOfCandidateWords
  }

  /// 已从引擎抓到的候选末尾下标 (不含): 抓取带截止时间/
  /// 按组字长度封顶后, 首屏可能只抓到 6~12 个, 翻页必须从
  /// 这里续抓, 不能按页码*20 跳过中间候选。
  /// 严格归属 @MainActor（P0-4），后台续抓只读入口值拷贝，回主线程后提交。
  @MainActor
  var fetchedCandidateEndIndex: Int = 0

  /// 展开候选后台续抓状态: 长组字首屏只抓 5~6 个保帧,
  /// 展开/滚到底时在引擎队列批量续抓, 主线程只过滤追加。
  var candidateFetchToken: Int = 0
  var candidateFetchInFlightToken: Int? = nil
  var candidateFetchExhausted: Bool = false

  /// 展开列表预取 (2026-12-24): 组字停顿后后台补满到
  /// 展开量, 打开展开即完整分组表, 不再打开后才续抓、
  /// 底部行延迟刷新。每键取消重排 (防抖), 按键路径零
  /// 成本; expandedListCompleteInput 按 fullKeys 缓存
  /// "已补满", 同输入重开展开不再重复续抓。
  @MainActor
  var expandedPrefetchWorkItem: DispatchWorkItem?

  /// 281 idle 影子 (1+4 之 1): 280 真机 waves
  /// 2.43/queueWait avg54/tapQueue avg106, 选拼音
  /// 要点两三下、回退卡、打完候选还在变。根因每
  /// 键调度影子波占串行队列 (277 只延迟 urgent 后
  /// >=9 码 150ms, 打字路径每键直发单波)。现全部
  /// 码长统一 idle: 打字期间只发布首波 exact,
  /// 无新意图停顿后才建单波 (partial/fullParse/
  /// tolerance 能力不删, 只改时机)。延迟分档:
  /// >=9 码 280ms (长句影子重译贵, 停手确认再跑),
  /// 1-8 码 150ms (短组字影子子查询少成本低, 且
  /// 短词停手即选, 晚到跳变更伤; 连打间隔通常
  /// <150ms 仍不建波)。新键/锁拼音/点选/回退/
  /// reset 经 beginInputIntent 取消待发并重置计时
  /// (入口全覆盖核对: tryHandleInputText/
  /// tryHandleInputCode/deleteBackward/
  /// tryHandleReplaceInputTexts 解锁/
  /// tryHandleReplaceRemainingInputTexts 锁拼音/
  /// selectTappedCandidate 点选双入口/reset)。
  /// 展开打开立即按需补影子 (firePendingShadow
  /// WavesNow, 不等 idle); 展开预取同 idle 口径
  /// (idle 到期建波后零延迟排预取, 不再每键排
  /// 220ms 防抖)。缓存命中的整音节影子零引擎
  /// 调用: 快照路径本就随首波合并 (captureEngine
  /// Snapshot 只带缓存命中), 调度尾部再查一次
  /// 缓存同步合并 (快照后刚被预取/展开填入的),
  /// 不为它单独建波。
  static let idleShadowDelayLong: TimeInterval = 0.28
  static let idleShadowDelayShort: TimeInterval = 0.15
  @MainActor
  var deferredShadowWorkItem: DispatchWorkItem?
  /// 281 待发影子参数: idle 到期/展开立即补齐
  /// 共用; beginInputIntent 清除。exact 三表按
  /// 280 直发口径原样保存 (partial wanted 判定/
  /// 整音节读法证据/纠错触发证据不因延迟漂移
  /// 成显示表口径), 只改建波时机不改判定证据。
  struct PendingShadowSchedule {
    var exact: [CandidateSuggestion]
    var fullParseExact: [CandidateSuggestion]?
    var toleranceExact: [CandidateSuggestion]
    var fullKeys: String
    var preedit: String
    var includePartial: Bool
    var includeFullParse: Bool
    var scheduleKey: String
  }
  @MainActor
  var pendingShadowSchedule: PendingShadowSchedule?
  /// 281 调度计数 (harness/诊断读): 待发登记/
  /// 到期或展开建波/被新意图取消/单波真入队。
  /// 连打期 fired/built 应为 0, 停手后各 +1。
  @MainActor
  var idleShadowScheduledCount = 0
  @MainActor
  var idleShadowFiredCount = 0
  @MainActor
  var idleShadowCancelledCount = 0
  @MainActor
  var singleShadowWaveBuiltCount = 0
  /// 282 首波稀疏同步补位计数 (harness/诊断
  /// 读): 触发快照数/新增引擎子查询总数。连打
  /// 期补位随首波发布, 不建波; 子查询封顶
  /// 3/触发键 (2 读法 + 1 组合)。
  @MainActor
  var firstWaveFillCount = 0
  @MainActor
  var firstWaveFillSubqueryCount = 0
  @MainActor
  var firstWaveFillEligibleCount = 0
  @MainActor
  var firstWaveFillSkippedBacklogCount = 0
  /// 280 P0-1 影子调度去重键: 同一 compositionID+
  /// generation+输入+段开关只调度一次。syncContext
  /// 同一意图可被多入口重复调用 (点选多分支/合并
  /// 波收尾), 旧实现每波尾部无条件再调度单波+
  /// 预取, 新波 bump 三套影子代数作废在飞旧波,
  /// 389/425 异步 op 过期大半是生产端自造。意图
  /// 变化 generation 必变, 去重不挡新输入影子;
  /// 延迟路径携带同键, 到期时键已被更新的
  /// 调度覆盖则整单放弃 (见 scheduleDeferred
  /// ShadowWaves), 不与直发波重复建波。
  @MainActor
  var lastShadowScheduleKey: String = ""

  /// P0-1 最小安全护栏: 检测当前是否存在原生已选前段
  /// 或已锁音节。后台影子/容错任务内部会调用
  /// `replaceInputKeys` (底层 `RimeClearComposition` +
  /// 重放整串), 若此时存在原生已选前段或已锁音节,
  /// 重放会直接冲毁已选前段与锁段, 必须直接跳过。
  static func shouldSkipBackgroundShadowReplay(
    preedit: String,
    fullKeys: String,
    remainingKeys: String,
    selStart: Int = 0,
    isNineKeySchema: Bool = false
  ) -> Bool {
    if selStart > 0 { return true }
    if remainingPreeditSegments(preedit).hasCommittedPrefix { return true }
    if !fullKeys.isEmpty, remainingKeys.count < fullKeys.count { return true }
    let hasLetters = remainingKeys.contains { $0 >= "a" && $0 <= "z" }
    if hasLetters {
      if isNineKeySchema { return true }
      if remainingKeys.contains(where: { $0 >= "2" && $0 <= "9" }) {
        return true
      }
    }
    return false
  }

  @MainActor
  func shouldSkipBackgroundShadowReplay(
    preedit: String,
    fullKeys: String,
    remainingKeys: String
  ) -> Bool {
    let livePreedit = rimeContext?.composition.preedit ?? ""
    let effectivePreedit = livePreedit.isEmpty ? preedit : livePreedit
    return Self.shouldSkipBackgroundShadowReplay(
      preedit: effectivePreedit,
      fullKeys: fullKeys,
      remainingKeys: remainingKeys,
      selStart: Int(rimeContext?.composition.selStart ?? 0),
      isNineKeySchema: currentSchema?.schemaId == "t9")
  }

  /// syncContext 尾部影子调度统一入口 (281):
  /// 全部码长只登记待发 + idle 定时, 不再每键
  /// 建波。延迟到期时输入已变则丢弃 (新输入的
  /// syncContext 已自调度); 仍有 urgent/按键积压
  /// 则再等 120ms, 至多 8 次后保留待发参数供
  /// 展开立即补齐 + 排预取补齐, 不靠旧项续命。
  @MainActor
  func scheduleShadowWaves(
    exact: [CandidateSuggestion],
    fullParseExact: [CandidateSuggestion]? = nil,
    fullKeys: String,
    remainingKeys: String, preedit: String,
    includePartial: Bool, includeFullParse: Bool,
    toleranceExact: [CandidateSuggestion]
  ) {
    // P0-1 最小安全护栏: 存在原生已选前段或已锁音节时,
    // 跳过所有会调用 replaceInputKeys 的后台影子/容错任务。
    if shouldSkipBackgroundShadowReplay(
      preedit: preedit, fullKeys: fullKeys,
      remainingKeys: remainingKeys) {
      deferredShadowWorkItem?.cancel()
      deferredShadowWorkItem = nil
      pendingShadowSchedule = nil
      return
    }
    // 280 P0-1 生产端收敛: 同版本同输入重复调度
    // 直接返回 (见 lastShadowScheduleKey)。影子
    // 合并波不走 syncContext 尾部, 本键主要挡
    // 同意图多次 syncContext 的链式重调度。
    let scheduleKey = "\(inputState.compositionID)|"
      + "\(inputState.generation)|\(fullKeys)|"
      + "\(remainingKeys)|\(includePartial)|"
      + "\(includeFullParse)"
    guard scheduleKey != lastShadowScheduleKey else {
      return
    }
    lastShadowScheduleKey = scheduleKey
    var includeFullParse = includeFullParse
    // 281 缓存命中整音节影子同步合并 (零引擎
    // 调用, 同首波一帧): 快照未命中但调度当刻
    // 缓存已填 (预取/展开刚捕获) 时不再等 idle
    // 单独一波。合并自带去重 no-op 与前排冻结。
    if includeFullParse,
       externalSuggestionsKind == .none,
       expandedFrozenRestoredInput != fullKeys,
       enginePipeline.appliedInputKeys == fullKeys {
      fullParseShadowCacheLock.lock()
      let cached = fullParseShadowCache[fullKeys]
      fullParseShadowCacheLock.unlock()
      if let cached, cached.prefixKeys == remainingKeys {
        mergeFullParseShadow(
          cached, fullKeys: fullKeys,
          remainingKeys: remainingKeys, preedit: preedit)
        includeFullParse = false
      }
    }
    pendingShadowSchedule = PendingShadowSchedule(
      exact: exact, fullParseExact: fullParseExact,
      toleranceExact: toleranceExact,
      fullKeys: fullKeys, preedit: preedit,
      includePartial: includePartial,
      includeFullParse: includeFullParse,
      scheduleKey: scheduleKey)
    idleShadowScheduledCount += 1
    deferredShadowWorkItem?.cancel()
    scheduleDeferredShadowWaves(
      fullKeys: fullKeys, preedit: preedit, attemptsLeft: 8,
      includePartial: includePartial,
      includeFullParse: includeFullParse,
      scheduleKey: scheduleKey,
      delay: fullKeys.count >= 9
        ? Self.idleShadowDelayLong
        : Self.idleShadowDelayShort)
  }

  /// 281 展开立即补影子: 打开展开不等 idle,
  /// 待发影子当刻建单波 (partial/fullParse/
  /// tolerance 全段, 与 idle 到期同计划); 无待发
  /// 或待发属旧输入则无操作 (展开自有整音节/
  /// 短词/续抓调度照常)。建波后清待发, idle
  /// 定时器取消, 不重复建波。
  @MainActor
  func firePendingShadowWavesNow() {
    guard let pending = pendingShadowSchedule,
          pending.fullKeys
            == enginePipeline.appliedInputKeys,
          lastShadowScheduleKey == pending.scheduleKey,
          externalSuggestionsKind == .none,
          pending.includePartial || pending.includeFullParse
            ? !isShowingPrefixCandidates : true
    else { return }
    deferredShadowWorkItem?.cancel()
    deferredShadowWorkItem = nil
    pendingShadowSchedule = nil
    let remainingKeys =
      sidebarRemainder(fullKeys: pending.fullKeys)
        .remainingKeys
    guard !shouldSkipBackgroundShadowReplay(
      preedit: pending.preedit, fullKeys: pending.fullKeys,
      remainingKeys: remainingKeys)
    else { return }
    idleShadowFiredCount += 1
    scheduleSingleShadowWave(
      exact: pending.exact,
      fullParseExact: pending.fullParseExact,
      fullKeys: pending.fullKeys,
      remainingKeys: remainingKeys,
      preedit: pending.preedit,
      includePartial: pending.includePartial,
      includeFullParse: pending.includeFullParse,
      toleranceExact: pending.toleranceExact)
  }

  /// 278 P0 单波影子 (见 scheduleShadowWaves):
  /// 调度时在主线程预计算各段 wanted (复刻旧三
  /// 调度器守卫) 与调度副作用 (旧代数 bump/
  /// in-flight 登记/toleranceSelections 清空),
  /// 捕获 distinct exact 快照 (partial exact /
  /// fullParseExact / toleranceExact 口径不变);
  /// 整音节缓存命中也进波合并, 不再同步抢先
  /// 合并一波。后台一段一个检查点: 代数过期/
  /// 新键/点选/重输/引擎输入已变即停, 后段不
  /// 再消费串行队列 (旧三波各自排队跑到各自
  /// 检查点, skippedStale 占 async 增量 69%)。
  /// 主段一次发布: 缓存先写 (纠错耗尽时, 同旧
  /// flush), 总守卫后按旧入队序 partial ->
  /// fullParse -> tolerance 顺序合并, 收尾
  /// noteExpandedFillSettled 一次。无段 wanted
  /// 时不入队 (与旧三调度器守卫返回等价, 不
  /// 多发一波空发布)。
  @MainActor
  private func scheduleSingleShadowWave(
    exact: [CandidateSuggestion],
    fullParseExact: [CandidateSuggestion]? = nil,
    fullKeys: String,
    remainingKeys: String, preedit: String,
    includePartial: Bool, includeFullParse: Bool,
    toleranceExact: [CandidateSuggestion]
  ) {
    guard !shouldSkipBackgroundShadowReplay(
      preedit: preedit, fullKeys: fullKeys,
      remainingKeys: remainingKeys)
    else { return }
    let generation = inputState.generation
    // 旧调度副作用复刻: partial 调度器先 bump
    // 再认守卫; tolerance 调度器恒 bump + 取消
    // 防抖项; fullParse 只在真入队捕获时 bump
    // (缓存命中/负缓存/in-flight 不 bump, 不作废
    // 预取/展开打开已在飞的整音节恢复 op)。
    if includePartial {
      partialWordGeneration += 1
      enginePipeline.setPartialGeneration(partialWordGeneration)
    }
    toleranceWorkItem?.cancel()
    toleranceWorkItem = nil
    toleranceGeneration += 1
    enginePipeline.setToleranceGeneration(toleranceGeneration)
    let partialGeneration = partialWordGeneration
    let toleranceGen = toleranceGeneration

    let segments = Self.effectiveSegmentCount(
      preedit: preedit, candidates: exact)
    let isLong = Self.isLongComposition(
      remainingSegments: segments)
    let partialAlreadyMerged = exact.contains(where: {
      $0.index == -4
        && !(partialWordSelections[$0.id]?.tailKeys
          .isEmpty ?? true)
    })
    let partialWanted = includePartial
      && (isLong || Self.shouldShowPartialWords(
        preedit: preedit, remainingKeys: remainingKeys,
        candidates: exact))
      && !partialAlreadyMerged

    let fullParseExactList = fullParseExact ?? exact
    var fullParseCached: PartialWordShadow?
    var fullParseWanted = false
    if includeFullParse, !fullParseExactList.isEmpty,
       !fullKeys.isEmpty,
       externalSuggestionsKind == .none,
       expandedFrozenRestoredInput != fullKeys {
      let hasLockedLetters = remainingKeys.contains {
        $0 >= "a" && $0 <= "z"
      }
      if hasLockedLetters
        || Self.fullParseShadowReadings(
          preedit: preedit, remainingKeys: remainingKeys,
          candidates: fullParseExactList) != nil {
        fullParseShadowCacheLock.lock()
        let cached = fullParseShadowCache[fullKeys]
        let negative = fullParseShadowNegativeCache
          .contains(fullKeys)
        fullParseShadowCacheLock.unlock()
        if let cached, cached.prefixKeys == remainingKeys {
          fullParseCached = cached
        } else if !negative,
                  fullParseShadowInFlightInput != fullKeys {
          // 279A 长句封顶触发: 剩余 >=9 码且首选已是
          // A 档全覆盖真词时, 整音节影子只补替代读法
          // 尾部候选, 不改首选/前排, 每键付至多 3 读法
          // 锁段重译+组合查询不值; 本波跳过, 停顿预取/
          // 展开打开仍走 scheduleFullParseShadow 补齐
          // (锚点不永久缺席)。符号栏 8 码/先不做首选
          // 非 A 全覆盖/旧的问题首选非 A 时不封顶。
          let strongHead = remainingKeys.count >= 9
            && Self.hasStrongExactHead(
              exact: fullParseExactList,
              remaining: remainingKeys,
              isNineKey: remainingKeys.allSatisfy {
                $0 >= "2" && $0 <= "9"
              }, headCount: 1)
          fullParseWanted = !strongHead
        }
      }
    }
    if fullParseWanted {
      fullParseGeneration += 1
      enginePipeline.setFullParseGeneration(fullParseGeneration)
    }
    let fullParseGen = fullParseGeneration

    let toleranceIsNineKey = remainingKeys.allSatisfy {
      $0 >= "2" && $0 <= "9"
    }
    let toleranceWanted = remainingKeys.count >= 3
      && remainingKeys.count <= 32
      && remainingKeys.allSatisfy({
        ($0 >= "2" && $0 <= "9") || ($0 >= "a" && $0 <= "z")
      })
      && Self.smartCorrectionTriggered(
        exact: toleranceExact, remaining: remainingKeys,
        isNineKey: toleranceIsNineKey)

    if partialWanted {
      partialShadowInFlightInput = fullKeys
    }
    if fullParseWanted {
      fullParseShadowInFlightInput = fullKeys
    }
    if toleranceWanted {
      toleranceSelections = [:]
    }
    let toleranceCache = toleranceCandidateCache
    let attempted = partialWanted || fullParseWanted
      || fullParseCached != nil
    guard attempted || toleranceWanted else { return }

    final class WaveBox {
      var partialShadow: PartialWordShadow?
      var fullParseShadow: PartialWordShadow?
      var toleranceFresh: [CandidateSuggestion] = []
      var toleranceSelections: [UUID: ToleranceSelection] = [:]
      var toleranceUpdates:
        [String: [(text: String, subtitle: String?,
                   engineIndex: Int)]] = [:]
      var toleranceExhausted = false
      // 278 long15 修复: 段级未完成标记, 不再整波
      // 连坐。旧三波各自发布, 一段让行不丢已发布
      // 段; 单波全有全无时 tolerance 轮间一中止,
      // 已捕获 partial/fullParse 全丢 (long15 首选
      // 天气/天气真的 -> 天/田)。现已捕获段照常
      // 一次发布 (主段陈旧守卫仍认代数/输入/urgent/
      // 缓冲), 未完成段只记 incomplete 供展开重试。
      var incompleteSegments = false
      // tolerance 让行续排携带状态 (见下): 已攒 fresh/
      // selections/updates 直接累积进 tolerance* 字段,
      // 耗尽才置 toleranceExhausted; waveFinished 前
      // 中间 op 的主段不发布, 全程恒一次发布。
      var toleranceCacheState:
        [String: [(text: String, subtitle: String?,
                   engineIndex: Int)]]? = nil
      // 279A: 变体表整波只生成一次 (旧每轮 2 变体
      // 重跑全位置编辑枚举+DP 评分, 长码 24 变体=
      // 12 轮重复生成), 轮间/让行续排携带。
      var toleranceVariants: [String]? = nil
      var toleranceVariantOffset = 0
      var toleranceYieldCount = 0
      var waveFinished = false
      var partialDone = false
      var fullParseDone = false
      var tolerancePhaseStarted = false
      var publishedPartial = false
      var publishedFullParse = false
      var publishArm = 0
      var publishedArm = -1
      // 280 P0-1 整波扩展子查询预算 (计数, 见
      // EnginePipelineState.consumeShadowUnit):
      // 8 额度封顶长句单波尾部放大 (读法/音节组/
      // 纠错轮次), 首段保底不吃额度; tolerance
      // 让行续排携带剩余不重置。
      var budgetUnits = 8
    }
    let box = WaveBox()
    box.fullParseShadow = fullParseCached

    // 278 long15 修复二: tolerance 恢复旧 pending>2
    // 让行续排, 但携带已捕获段/已攒纠错, 终局才
    // 一次发布。删让行后单波 tolerance 全变体整段
    // 霸占串行队列, 后续键排水与新波 partial 合并
    // 被堵, 快打表塌到 exact 单字 (天/田); 旧三波
    // 靠让行让 partial 先合并。续排上限 3 次防
    // 自填队列 (P0), 超限放弃纠错段先发布。
    func enqueueWave() {
    let arm = box.publishArm
    enqueueEngineOperation(
      droppable: true,
      // 279: epoch 认本波代数而非入队当刻代数——
      // tolerance 续排在后台入队时用户可能已打
      // 下一键/点选, 续排冒充新代数会躲过真取消
      // 再跑一轮陈旧纠错堵 tap; 认原代数则入队/
      // 取队当刻被真移除, onSkipped 销登记同旧跳过。
      epoch: generation,
      onSkipped: { [weak self] in
        guard let self else { return }
        if partialWanted,
           self.partialShadowInFlightInput == fullKeys {
          self.partialShadowInFlightInput = ""
        }
        if fullParseWanted,
           self.fullParseShadowInFlightInput == fullKeys {
          self.fullParseShadowInFlightInput = ""
        }
        if attempted,
           self.expandedAttemptedInput == fullKeys {
          self.expandedFillIncompleteInput = fullKeys
        }
        self.noteExpandedFillSettled()
      },
      background: { [weak self] in
        guard let self else { return }
        self.enginePipeline.beginShadowBudget(
          units: box.budgetUnits)
        defer {
          box.budgetUnits =
            self.enginePipeline.shadowBudgetRemaining
            ?? box.budgetUnits
          self.enginePipeline.endShadowBudget()
        }
        // 陈旧判定只认代数/新键/urgent。引擎输入漂移
        // (前段影子恢复失败/锁段残留) 不是陈旧: 旧
        // partial/fullParse 各自守卫 getInputKeys, 一段
        // 漂移只丢自己; 单波把漂移扩到 tolerance 轮间
        // 且连坐整波是 long15 丢段路径之一。现段前先
        // 恢复引擎输入到 fullKeys, 恢复失败只跳本段。
        func checkpoint() -> Bool {
          self.enginePipeline.currentInputGeneration
              == generation
            && !self.enginePipeline.hasNewerKeyWork
            && !self.enginePipeline.hasUrgentSelection
            && !self.enginePipeline.hasUrgentClear
        }
        func restoreEngineInput() -> Bool {
          let current = Rime.shared.getInputKeys()
          if current == fullKeys { return true }
          return Rime.shared.replaceInputKeys(
            fullKeys, startPos: 0, count: current.count)
            && Rime.shared.getInputKeys() == fullKeys
        }
        if partialWanted, !box.partialDone {
          box.partialDone = true
          guard checkpoint() else {
            box.incompleteSegments = true
            box.waveFinished = true
            return
          }
          if restoreEngineInput() {
          box.partialShadow = isLong
            ? self.captureExpandedShortWordShadow(
                preedit: preedit, fullKeys: fullKeys,
                remainingKeys: remainingKeys,
                forMainBar: true, candidates: exact)
            : self.capturePartialWordShadow(
                preedit: preedit, fullKeys: fullKeys,
                remainingKeys: remainingKeys,
                candidates: exact)
          // 280 补修: 展开短词预算截断记段级
          // incomplete (同 fullParse truncated/
          // tolerance), 主段据此记 expandedFill
          // Incomplete, 展开不定格半成品。
          if box.partialShadow?.incomplete == true {
            box.incompleteSegments = true
          }
          } else {
            box.incompleteSegments = true
          }
        }
        if fullParseWanted, !box.fullParseDone {
          box.fullParseDone = true
          guard checkpoint() else {
            box.incompleteSegments = true
            box.waveFinished = true
            return
          }
          if restoreEngineInput() {
            box.fullParseShadow = self.captureFullParseShadow(
              preedit: preedit, fullKeys: fullKeys,
              remainingKeys: remainingKeys,
              candidates: fullParseExactList,
              generation: fullParseGen)
          } else {
            box.incompleteSegments = true
          }
        }
        if toleranceWanted, !box.tolerancePhaseStarted {
          // 两阶段单波: partial/fullParse 先发布, 纠错
          // 续排后到才第二发布 (仅纠错真追加时表变)。
          // 纠错全变体时长拖住 partial 合并是 long15
          // step13 表塌单字根因; 旧三波 partial 本就
          // 先合并。调度仍单波一计划、代数守卫不变。
          // 279 检查点加密: partial/fullParse 捕获
          // 期间已有新键/点选/重输时不再续排纠错
          // op (旧实现无条件续排, 续排 op 排在 tap
          // 前面靠队首跳过销账); 已捕获段照常走
          // 主段发布守卫, 纠错段记 incomplete。
          box.tolerancePhaseStarted = true
          guard checkpoint() else {
            box.incompleteSegments = true
            box.waveFinished = true
            return
          }
          box.publishArm += 1
          enqueueWave()
          box.waveFinished = true
          return
        }
        if toleranceWanted {
          box.waveFinished = false
          var cache = box.toleranceCacheState ?? toleranceCache
          var variantOffset = box.toleranceVariantOffset
          var fresh = box.toleranceFresh
          var selections = box.toleranceSelections
          var updates = box.toleranceUpdates
          while true {
            // 轮间检查点: 陈旧中止整段丢弃已攒 fresh
            // (旧语义); 队列有用户 op (pending>2:
            // 本 op+预取=2 为常态) 时让行续排携带
            // 已攒部分, 不发半波。
            guard checkpoint() else {
              // 纠错段整单放弃已攒 fresh (旧语义), 但
              // 已捕获 partial/fullParse 不连坐, 主段
              // 仍一次发布。
              box.incompleteSegments = true
              box.waveFinished = true
              return
            }
            guard restoreEngineInput() else {
              box.incompleteSegments = true
              box.waveFinished = true
              return
            }
            if self.enginePipeline.pendingOperationCount > 2 {
              // 让行上限 3: 超限放弃纠错段先发布已捕获
              // partial/fullParse。发布被 tolerance 拖住
              // 时快打表塌到 exact 单字 (long15 step13
              // 天/田), 前排完整度优先于本串纠错补齐;
              // 下一键/停顿重调度纠错。
              guard box.toleranceYieldCount < 3 else {
                box.incompleteSegments = true
                box.waveFinished = true
                return
              }
              box.toleranceCacheState = cache
              box.toleranceVariantOffset = variantOffset
              box.toleranceFresh = fresh
              box.toleranceSelections = selections
              box.toleranceUpdates = updates
              box.toleranceYieldCount += 1
              box.publishArm += 1
              enqueueWave()
              return
            }
            // 280 P0-1 预算: 纠错首轮保底, 后续轮次
            // 吃扩展额度; 耗尽用已攒 fresh 发布
            // (exhausted 口径), 不整单丢弃纠错段。
            if variantOffset > 0,
               !self.enginePipeline.consumeShadowUnit() {
              box.toleranceFresh = fresh
              box.toleranceSelections = selections
              box.toleranceUpdates = updates
              box.toleranceExhausted = true
              box.incompleteSegments = true
              break
            }
            if box.toleranceVariants == nil {
              box.toleranceVariants =
                Self.smartCorrectionVariants(
                  remaining: remainingKeys,
                  isNineKey: toleranceIsNineKey)
            }
            let result = self.computeToleranceCandidates(
              exact: toleranceExact, fullKeys: fullKeys,
              remaining: remainingKeys,
              variantOffset: variantOffset, variantLimit: 2,
              cache: cache,
              precomputedVariants: box.toleranceVariants)
            cache.merge(result.cacheUpdates) { _, new in new }
            fresh.append(contentsOf: result.candidates)
            for (key, value) in result.selections {
              selections[key] = value
            }
            for (key, value) in result.cacheUpdates {
              updates[key] = value
            }
            variantOffset += 2
            if variantOffset >= result.totalVariants {
              box.toleranceFresh = fresh
              box.toleranceSelections = selections
              box.toleranceUpdates = updates
              box.toleranceExhausted = true
              break
            }
          }
        }
        box.waveFinished = true
      },
      main: { [weak self] in
        // tolerance 让行续排的中间 op 主段不发布:
        // 已捕获段与已攒纠错随续排携带, 终局 op
        // 才一次发布 (单波发布口径不变)。
        guard box.waveFinished, arm > box.publishedArm
        else { return }
        box.publishedArm = arm
        guard let self else { return }
        // 纠错缓存先于发布守卫写 (旧 flush 语义):
        // 本波因 urgent/冻结/外部态不发布时, 已
        // 耗尽变体的结果仍进缓存。
        if box.toleranceExhausted {
          self.writeToleranceCandidateCache(
            box.toleranceUpdates)
        }
        if partialWanted,
           self.partialShadowInFlightInput == fullKeys {
          self.partialShadowInFlightInput = ""
        }
        if fullParseWanted,
           self.fullParseShadowInFlightInput == fullKeys {
          self.fullParseShadowInFlightInput = ""
        }
        guard self.inputState.generation == generation,
              self.enginePipeline.appliedInputKeys == fullKeys,
              !self.enginePipeline.hasUrgentSelection,
              !self.enginePipeline.hasUrgentClear,
              self.enginePipeline.bufferedKeyCount == 0,
              self.expandedFrozenRestoredInput != fullKeys,
              self.externalSuggestionsKind == .none,
              !self.suggestions.isEmpty
        else {
          if attempted,
             self.expandedAttemptedInput == fullKeys,
             self.enginePipeline.appliedInputKeys == fullKeys {
            self.expandedFillIncompleteInput = fullKeys
          }
          self.noteExpandedFillSettled()
          return
        }
        var incomplete = box.incompleteSegments
        if partialWanted, !box.publishedPartial,
           let shadow = box.partialShadow {
          box.publishedPartial = true
          if self.partialWordGeneration == partialGeneration {
            // 空影子 (预算截断一组未抓到) 只记
            // incomplete, 不空合并重跑分区造波。
            if !shadow.candidates.isEmpty {
              self.mergePartialShadowIntoSuggestions(
                shadow, fullKeys: fullKeys, preedit: preedit,
                isLong: isLong)
            }
          } else {
            incomplete = true
          }
        }
        if !box.publishedFullParse,
           let shadow = box.fullParseShadow {
          box.publishedFullParse = true
          // 缓存命中段同 fullKeys 且合并自带去重 no-op:
          // 预取同输入重调度 bump 代数不该把它丢掉
          // (旧路径缓存命中在调度时同步合并, 无此丢失)。
          if fullParseCached != nil
            || self.fullParseGeneration == fullParseGen {
            self.mergeFullParseShadow(
              shadow, fullKeys: fullKeys,
              remainingKeys: remainingKeys, preedit: preedit)
          } else {
            incomplete = true
          }
        } else if fullParseWanted {
          // 整音节捕获落空记 incomplete (旧合并
          // 守卫口径), 展开重开重试不定格半成品。
          incomplete = true
        }
        if toleranceWanted, box.toleranceExhausted {
          self.applySmartCorrectionAccumulatedMain(
            fresh: box.toleranceFresh,
            selections: box.toleranceSelections,
            updates: box.toleranceUpdates,
            generation: toleranceGen, fullKeys: fullKeys,
            cacheAlreadyWritten: true)
        }
        if incomplete,
           self.expandedAttemptedInput == fullKeys {
          self.expandedFillIncompleteInput = fullKeys
        }
        self.noteExpandedFillSettled()
      })
    }
    // 281 计数: 单波真入队 (wanted 守卫已过)。
    singleShadowWaveBuiltCount += 1
    enqueueWave()
  }

  @MainActor
  private func scheduleDeferredShadowWaves(
    fullKeys: String, preedit: String, attemptsLeft: Int,
    includePartial: Bool, includeFullParse: Bool,
    scheduleKey: String, delay: TimeInterval
  ) {
    let workItem = DispatchWorkItem { [weak self] in
      // 280 补修同键去重: 调度键已被更新的
      // scheduleShadowWaves 覆盖 (新待发项) 时
      // 本项整单放弃, 不重复建波。重试链携带
      // 同键不自挡。
      guard let self,
            self.lastShadowScheduleKey == scheduleKey
      else { return }
      guard self.enginePipeline.appliedInputKeys == fullKeys,
            self.externalSuggestionsKind == .none,
            includePartial || includeFullParse
              ? !self.isShowingPrefixCandidates : true
      else {
        // 输入已变/外部态/前缀态: 待发作废 (新
        // 输入 syncContext 已自登记; 前缀态纠错
        // 段 includePartial/FullParse=false 不进
        // 此支)。清待发防展开误补旧输入影子。
        if self.pendingShadowSchedule?.scheduleKey
          == scheduleKey {
          self.pendingShadowSchedule = nil
        }
        return
      }
      if self.enginePipeline.hasUrgentSelection
        || self.enginePipeline.hasUrgentClear
        || self.enginePipeline.pendingKeyCount > 0 {
        if attemptsLeft > 0 {
          self.scheduleDeferredShadowWaves(
            fullKeys: fullKeys, preedit: preedit,
            attemptsLeft: attemptsLeft - 1,
            includePartial: includePartial,
            includeFullParse: includeFullParse,
            scheduleKey: scheduleKey, delay: 0.12)
        } else {
          // 281: 积压持续约 1s 仍未排空 (无新意
          // 图却队列忙): 保留待发参数供展开立即
          // 补齐, 另排展开预取补整音节/续抓, 不
          // 让锚点永久缺席; 主条影子等展开或下
          // 一次停顿 sync 重登记。
          self.scheduleExpandedCandidatePrefetch(
            fullKeys: fullKeys, preedit: preedit)
        }
        return
      }
      // 281 idle 到期建单波: exact 三表认待发
      // 保存的 280 直发口径, 代数认当刻
      // inputState (延迟期间无新意图, 否则本项
      // 已被 beginInputIntent 取消)。展开预取同
      // idle 口径零延迟排程 (预取自身 guard 认
      // 积压重试), 不再叠 220ms 防抖。
      let pending = self.pendingShadowSchedule
      self.pendingShadowSchedule = nil
      let remainingKeys =
        self.sidebarRemainder(fullKeys: fullKeys).remainingKeys
      guard !self.shouldSkipBackgroundShadowReplay(
        preedit: preedit, fullKeys: fullKeys,
        remainingKeys: remainingKeys)
      else { return }
      self.idleShadowFiredCount += 1
      self.scheduleSingleShadowWave(
        exact: pending?.exact ?? self.suggestions,
        fullParseExact: pending?.fullParseExact
          ?? self.suggestions,
        fullKeys: fullKeys, remainingKeys: remainingKeys,
        preedit: preedit, includePartial: includePartial,
        includeFullParse: includeFullParse,
        toleranceExact: pending?.toleranceExact
          ?? self.suggestions)
      self.scheduleExpandedCandidatePrefetch(
        fullKeys: fullKeys, preedit: preedit, delay: 0)
    }
    deferredShadowWorkItem = workItem
    DispatchQueue.main.asyncAfter(
      deadline: .now() + delay, execute: workItem)
  }
  @MainActor
  var expandedListCompleteInput: String = ""
  /// 同一 composition 已真打开展开补满过 (2026-12-26
  /// 真机: 展开收起反复打开每次新增候选+垃圾尾)。
  /// 补满只做一次: 续抓轮次用完/过滤后补不够时旧
  /// 完成标记永不落, 重开就从分页游标再抓下一批深
  /// 页垃圾追加。attempted 与 complete 分开: 预取不
  /// 算 attempted (打开还要补短词影子), 真打开一次
  /// 后同输入重开零续抓零新增, 列表快照冻结; 真正
  /// loadMore 只剩滚动到底 nextPage (有总上限)。
  @MainActor
  var expandedAttemptedInput: String = ""
  /// gate270 恢复锁定: 冻结表恢复后置位, 之后
  /// 波次/影子不再更新冻结表 (重开恒同表);
  /// clearExpandedFrozenTable 一并清。gate 的
  /// expandedTableCache 字典已并入下方
  /// expandedFrozenTable, 不双轨。
  @MainActor
  var expandedFrozenRestoredInput: String = ""
  /// 展开短词影子已为哪个输入调度过 (预取不跑短词
  /// 影子, 免得停顿时主条被分组插入顶移; 打开展开
  /// 时补跑一次, 结果尾部 insertItems 追加)。
  @MainActor
  var expandedShortWordsInput: String = ""
  /// 展开短词影子进行中的输入 (成功才写
  /// expandedShortWordsInput; 失败清 in-flight,
  /// 重开可重试, 不标记完成)。
  @MainActor
  var expandedShortWordsInFlightInput: String = ""
  /// 展开短词影子预取缓存 (2026-12-26 展开后约 1 秒
  /// 才追加额外候选): 停顿预取只在后台捕获影子存
  /// 这里, 不合并进 suggestions (停顿时主条不被分组
  /// 插入顶移); 真打开展开时同步合并 (纯数组运算,
  /// 零引擎调用), 首帧即含短词。按 fullKeys+preedit
  /// 对键, 输入已变自然不命中。捕获完成时用户已展开
  /// (attempted) 则直接合并, 不进缓存。
  @MainActor
  var expandedShadowCacheInput: String = ""
  @MainActor
  var expandedShadowCachePreedit: String = ""
  @MainActor
  var expandedShadowCache: PartialWordShadow?
  /// 270 展开表按 composition 冻结 (269 verdict:
  /// ka'dun'hai'shi'you 两次打开尾部序/内容不同)。
  /// attempted 只记"打开过", 不是冻结: 263 为补缺失
  /// 在 suggestions<48 时重开清 attempted 再续抓,
  /// 长组字几乎恒 <48, 于是每次重开都从分页游标抓
  /// 更深一层、整表重布局, 尾部 (单字封顶/准入尾/
  /// 短词位置) 每开一次变一次。冻结表在展开补满
  /// 排空 (settle) 时定格整表 (成员+序), 同
  /// composition (fullKeys+preedit) 重开原样恢复、
  /// 零续抓零影子; 输入变化/reset/pin/forget 清除,
  /// 退格改串再打回同串是新 composition 不误命中。
  /// 滚动 nextPage 是用户显式深抓, 排空后更新冻结
  /// 表, 重开含已滚到的追加。补满被跳过/中止/影子
  /// 失败记 incomplete, 不定格半成品, 重开重试
  /// 确定性补满 (见 loadMoreCandidates)。
  @MainActor
  var expandedFrozenInput: String = ""
  @MainActor
  var expandedFrozenPreedit: String = ""
  @MainActor
  var expandedFrozenTable: [CandidateSuggestion] = []
  @MainActor
  var expandedFillIncompleteInput: String = ""
  @MainActor
  var expandedFrozenForCurrentInput: Bool {
    !expandedFrozenTable.isEmpty
      && expandedFrozenInput == enginePipeline.appliedInputKeys
      && expandedFrozenPreedit
        == (rimeContext?.composition.preedit ?? "")
  }
  @MainActor
  func clearExpandedFrozenTable() {
    expandedFrozenInput = ""
    expandedFrozenPreedit = ""
    expandedFrozenTable = []
    expandedFrozenRestoredInput = ""
  }
  /// 275 重打不稳定根因: attempted/complete/
  /// shortWords/shadowCache 只按 fullKeys 对键,
  /// reset 与输入变化都不清——同串清掉重打 (或退格
  /// 改串再打回) 时 loadMore 误认"本 composition
  /// 已展开补满"整单返回, 展开表=折叠表、预取也
  /// 被挡, 与首打的补满表必然不同 (gate 同串重打
  /// 前5不一致/重复展开差异一源)。这些状态只对
  /// 当前 composition 的当前输入有效: reset 全清,
  /// syncContext 里输入与对键不符即清该项。
  @MainActor
  func clearExpandedFillState() {
    expandedAttemptedInput = ""
    expandedListCompleteInput = ""
    expandedShortWordsInput = ""
    expandedShortWordsInFlightInput = ""
    expandedShadowCacheInput = ""
    expandedShadowCachePreedit = ""
    expandedShadowCache = nil
    expandedFillIncompleteInput = ""
    fullParseShadowInFlightInput = ""
    partialShadowInFlightInput = ""
  }
  @MainActor
  func pruneExpandedFillState(forInput input: String) {
    if expandedAttemptedInput != input {
      expandedAttemptedInput = ""
    }
    if expandedListCompleteInput != input {
      expandedListCompleteInput = ""
    }
    if expandedShortWordsInput != input {
      expandedShortWordsInput = ""
    }
    if expandedShadowCacheInput != input {
      expandedShadowCacheInput = ""
      expandedShadowCachePreedit = ""
      expandedShadowCache = nil
    }
    if expandedFillIncompleteInput != input {
      expandedFillIncompleteInput = ""
    }
    if fullParseShadowInFlightInput != input {
      fullParseShadowInFlightInput = ""
    }
    if partialShadowInFlightInput != input {
      partialShadowInFlightInput = ""
    }
  }
  /// 补满排空时定格冻结表。只在真打开过
  /// (attempted) 且无在飞补满、无 incomplete 时
  /// 定格; 预取排空不算 (用户还没打开, 首帧合并
  /// 短词影子后才定格)。纠错/主条影子等晚到波次
  /// 在定格后改 suggestions 不更新冻结表, 展开
  /// 视图只认冻结表内追加 (见
  /// CandidateWordsCollectionView), 重开恢复冻结
  /// 表——晚到波次进不了展开表, 换 composition
  /// 后自然重算。
  @MainActor
  func captureExpandedFrozenTableIfSettled() {
    guard !expandedFillInFlight,
          !expandedAttemptedInput.isEmpty,
          expandedAttemptedInput
            == enginePipeline.appliedInputKeys,
          expandedFillIncompleteInput
            != expandedAttemptedInput,
          externalSuggestionsKind == .none,
          !isShowingPrefixCandidates,
          !suggestions.isEmpty
    else { return }
    expandedFrozenInput = expandedAttemptedInput
    expandedFrozenPreedit =
      rimeContext?.composition.preedit ?? ""
    expandedFrozenTable =
      Self.normalizedHighlight(suggestions)
  }
  /// 270: 冻结表以展开视图实际显示序为准。
  /// 续抓/影子合并在 suggestions 里整表重布局
  /// (分组/终局分区/单字封顶) 会搬动尾部, 展开
  /// 快照是 append-only 显示序; 只定格 suggestions
  /// 时首开看到的是快照序、重开看到的是重布局序
  /// (剪成从尾部跳到第二位即此类), 冻结了也对
  /// 不上。视图在补满排空追加放行后/收起时把
  /// 显示快照回存为冻结表, 重开原样恢复显示序。
  /// 在飞/incomplete/输入不符不定格半成品。
  @MainActor
  func noteExpandedDisplayedSnapshot(
    _ snapshot: [CandidateSuggestion], preedit: String
  ) {
    guard !expandedFillInFlight,
          !expandedAttemptedInput.isEmpty,
          expandedAttemptedInput
            == enginePipeline.appliedInputKeys,
          expandedFillIncompleteInput
            != expandedAttemptedInput,
          preedit == (rimeContext?.composition.preedit ?? ""),
          externalSuggestionsKind == .none,
          !isShowingPrefixCandidates,
          !snapshot.isEmpty
    else { return }
    // 快照追加还没放行完 (收起抢在异步 reload
    // 前) 时快照是子集, 不覆盖已定格的完整表。
    if expandedFrozenForCurrentInput {
      let snapshotTexts = Set(snapshot.map { $0.text })
      guard expandedFrozenTable.allSatisfy({
        snapshotTexts.contains($0.text)
      }) else { return }
    }
    expandedFrozenInput = expandedAttemptedInput
    expandedFrozenPreedit = preedit
    // 277 分区最后: 视图快照已按 suggestions 分区序
    // 合并 (见 CandidateWordsCollectionView), 与
    // suggestions 同序时原样定格——分区函数分区内
    // 保输入序, 对已分区表再跑一遍会因质量门前 20
    // 成员变化翻动尾部分区内序, 重开与首开不一致
    // (gate repeat-expand)。只有快照序与
    // suggestions 脱节 (旧追加序) 时才整表分区。
    let snapshotTexts = snapshot.map { $0.text }
    let suggestionOrder = suggestions
      .filter { snapshotTexts.contains($0.text) }
      .map { $0.text }
    expandedFrozenTable = Self.normalizedHighlight(
      snapshotTexts == suggestionOrder
        ? snapshot
        : Self.enforceFullCoverageBeforePrefix(
            snapshot, preedit: preedit,
            pinnedTexts: pinnedCandidateTexts(
              matchingCodes: [expandedAttemptedInput]),
            remainingKeys: sidebarRemainder(
              fullKeys: expandedAttemptedInput).remainingKeys,
            exemptTexts: learnedExemptWords(
              matchingCodes: [expandedAttemptedInput]),
            learnedStrongCounts: learnedStrongCounts(
              matchingCodes: [expandedAttemptedInput])))
  }
  /// 展开补满是否还在飞 (续抓或短词影子): 展开视图
  /// 据此把追加合并成一波 insert, 不逐波在可见区
  /// 长出新行 (见 CandidateWordsCollectionView)。
  @MainActor
  var expandedFillInFlight: Bool {
    candidateFetchInFlightToken != nil
      || !expandedShortWordsInFlightInput.isEmpty
      // 276: 整音节/短词影子在飞时展开不定格,
      // 否则冻结表缺锚点/短词且重开恢复旧表。
      || (!expandedAttemptedInput.isEmpty
        && (fullParseShadowInFlightInput
              == expandedAttemptedInput
          || partialShadowInFlightInput
              == expandedAttemptedInput))
  }
  /// 展开补满收尾通知: 最后一波没有新候选可合并时
  /// suggestions 不会发布, 展开视图扣住的追加就没人
  /// 放行。补满全部排空时原样重发一次触发放行;
  /// 还有在飞的波次时什么都不做 (那波发布会放行)。
  @MainActor
  func noteExpandedFillSettled() {
    guard !expandedFillInFlight else { return }
    captureExpandedFrozenTableIfSettled()
    // 280 P0-4: 原样重发只为放行展开视图扣住的
    // 追加; 非展开态 (expandedAttemptedInput 与
    // 当前输入不符) 重发只多一轮 UI sink/reload,
    // 每波都付。展开态口径不变。
    if !expandedAttemptedInput.isEmpty,
       expandedAttemptedInput
         == enginePipeline.appliedInputKeys {
      suggestions = suggestions
    }
  }

  /// switcher hotkeys
  /// 默认值为 F4，但 RIME 重新部署时会根据当前配置加载此值
  public lazy var hotKeys = UserDefaults.hamster.hotKeys {
    didSet {
      UserDefaults.hamster.hotKeys = hotKeys
    }
  }

  public init() {}

  func setMaximumNumberOfCandidateWords(_ count: Int) {
    // 热修复 (2026-12-22): 已存配置默认 100 会把候选抓取
    // 上限覆盖回 100, 每键全名单多层扫描; 封顶 40,
    // 配置里存多少都不再放大按键路径成本。
    self.maximumNumberOfCandidateWords = min(max(count, 10), 20)
  }

  func setUseContextPaging(_ state: Bool) {
    self.useContextPaging = state
  }
}

// MARK: methods

public extension RimeContext {
  /// RIME Context 状态重置。有引擎积压时排到按键
  /// 之后执行 (清组字不能越过还没翻译的按键, 否则
  /// 按键会在 reset 后把组字又打回来); 应用段内
  /// 的内部 reset 走内联。
  @MainActor
  func reset() {
    // 278 P0: reset 是输入意图, 先 bump 代数作废
    // 在飞单波/延迟影子/预取, 再走原有序清组字。
    beginInputIntent()
    // 274 重输无反应 (273 视频长组字连点重输约
    // 1.5 秒才清): 有积压时旧实现只是把 reset
    // 排到全部影子/纠错/预取/续抓之后逐个跑完。
    // 现登记 urgentClear: 前面的 droppable 整单
    // 跳过、按键排水不抓影子不发布陈旧快照、未
    // 排水按键缓冲丢弃; 同时乐观清空显示 (候选+
    // 拼音行立即消失 = 点下即有反应), 引擎侧
    // resetNow 仍按序在积压后执行, 不并发摸引擎。
    // 内联路径 (无积压/应用段内, 含提交后清组字)
    // 行为不变。
    if enginePipeline.isExecutingMainPhase
      || !enginePipeline.hasPendingWork {
      resetNow()
      return
    }
    enginePipeline.beginUrgentClear()
    enginePipeline.discardBufferedKeys()
    expandedPrefetchWorkItem?.cancel()
    expandedPrefetchWorkItem = nil
    toleranceWorkItem?.cancel()
    self.rimeContext = nil
    self.selectCandidatePinyin = nil
    self.lastSidebarRemainder = nil
    self.inputState.fullKeys = ""
    self.inputState.preedit = ""
    suggestions = []
    userInputKey = ""
    enqueueEngineOperation(background: {}, main: { [weak self] in
      guard let self else {
        EnginePipelineState.shared.endUrgentClear()
        return
      }
      defer { self.enginePipeline.endUrgentClear() }
      self.resetNow()
    })
  }

  @MainActor
  func resetNow() {
    // 坏候选标记定稿判定用 (见函数尾): 本次 reset 是否
    // 发生在末段点选的提交分支里。
    let inFlightSegmentSelection = pendingSegmentSelection != nil
    self.pageIndex = 0
    self.candidateFetchToken += 1
    self.candidateFetchInFlightToken = nil
    self.candidateFetchExhausted = false
    self.fetchedCandidateEndIndex = 0
    // 270: composition 结束, 展开冻结表失效。
    clearExpandedFrozenTable()
    clearExpandedFillState()
    // 必须在发布 userInputKey = "" 前清空 IRimeContext / suggestions / 剩余快照：
    // 内嵌编码模式的 Combine sink 收到空串时若读到旧 IRimeContext.composition.preedit，
    // 会把残留拼音重新 setMarkedText 写回宿主输入框。
    self.rimeContext = nil
    self.selectCandidatePinyin = nil
    // 组字没了, 边栏快照也随之失效 (下次列表生成时重捕); 不清会留一
    // 个过期快照, 点选校验只看 get_input 后缀 (提交后仍返回完整原始
    // 串), 拦不住它 (Bug A 的另一半)。
    self.lastSidebarRemainder = nil
    self.allDisplayCandidatesSuppressed = false
    self.suggestions.removeAll(keepingCapacity: false)
    self.phraseCompletion = nil
    self.phraseCompletionInput = ""
    // 外部建议 (第 15 轮) 不跨 reset 残留: 切输入法/切中英/切方案、
    // 提交后清组字都走这里。注意 syncContext 的提交分支在 reset()
    // 之后才挂新联想 (见 showAssociationSuggestions), 顺序别反。
    setExternalSuggestionsKindIfChanged(.none)
    self.isShowingPrefixCandidates = false
    self.prefixCandidateInput = ""
    self.prefixCandidateTail = ""
    self.prefixCandidateFullInput = ""
    self.toleranceSelections = [:]
    self.partialWordSelections = [:]
    self.partialWordGeneration += 1
    enginePipeline.setPartialGeneration(partialWordGeneration)
    self.fullParseGeneration += 1
    enginePipeline.setFullParseGeneration(fullParseGeneration)
    self.toleranceWorkItem?.cancel()
    self.toleranceGeneration += 1
    enginePipeline.setToleranceGeneration(toleranceGeneration)
    // 组字没了, 本次组字的选中名次随之失效 (上屏分支在 reset
    // 之前已消费它学习, 见 syncContext)。
    self.pendingSelectionRank = nil
    // 分段记录随组字结束清掉 (段词已即时进日志, 这里只是
    // 防整段提交重复记的账本; 提交分支在 reset 前已消费)。
    self.recordedSegmentsThisComposition = []
    self.pendingSegmentSelection = nil
    // 坏候选标记: 组字没了还没选词 = 取消定稿。例外:
    // 末段点选的提交分支先 reset、随后 recordSegmentSelection
    // 才记选词事件 (pendingSegmentSelection 在场, 但上面
    // 刚被清掉, 故用 inFlightSegmentSelection 在清之前判),
    // 与内部 reset+重敲 (suppressFlagCancelOnReset)。
    if !suppressFlagCancelOnReset, !inFlightSegmentSelection {
      resolvePendingFlaggedCandidate(chosenWord: nil, chosenRank: nil, cancelled: true)
    }
    enginePipeline.setAppliedInputKeys("")
    inputState.fullKeys = ""
    inputState.preedit = ""
    enginePipeline.clearStickyAsync()
    enginePipeline.setAllCandidatesSuppressed(false)
    Rime.shared.cleanComposition()
    // 全部内部组字状态与引擎 composition 清空后再发布空 userInputKey，确保订阅者看到一致的空态。
    self.userInputKey = ""
  }

  func resetCommitText() {
    self.commitText = ""
  }

  /// 选择输入方案后重置当前输入方案
  /// 注意：仅限内部调用
  private func resetCurrentSchema() {
    // 默认当前方案为输入方案中的第一个输入方案
    // 注意：当前方案可能为空，所以不能用 contains() 判断
    let firstInputSchema = selectSchemas.first { self.currentSchema == $0 }
    if firstInputSchema == nil, !selectSchemas.isEmpty {
      self.currentSchema = selectSchemas[0]
    }
    Logger.statistics.debug("current schema: \(self.currentSchema?.schemaId ?? "") \(self.currentSchema?.schemaName ?? "")")
  }

  /// 选择输入方案后重置
  /// 注意：仅限内部调用
  private func resetLatestSchema() {
    // 默认最近一个输入方案为方案输入列表中的第二位
    let schemas = selectSchemas
      .filter { $0.schemaId != self.currentSchema?.schemaId }

    if self.latestSchema == nil, !schemas.isEmpty {
      self.latestSchema = schemas[0]
    } else if let latestSchema = self.latestSchema, !schemas.contains(latestSchema) {
      self.latestSchema = schemas.isEmpty ? nil : schemas[0]
    }
    Logger.statistics.debug("latest schema: \(self.latestSchema?.schemaId ?? "") \(self.latestSchema?.schemaName ?? "")")
  }

  func appendSelectSchema(_ schema: RimeSchema) {
    self.selectSchemas.append(schema)
    self.selectSchemas.sort()
    resetCurrentSchema()
    resetLatestSchema()
  }

  func removeSelectSchema(_ schema: RimeSchema) {
    self.selectSchemas.removeAll(where: { $0 == schema })
    self.selectSchemas.sort()
    resetCurrentSchema()
    resetLatestSchema()
  }

  func setCurrentSchema(_ schema: RimeSchema?) {
    self.latestSchema = self.currentSchema
    self.currentSchema = schema
  }

  @MainActor
  func setAsciiMode(_ model: Bool) {
    self.asciiMode = model
  }

  /// 设置可用方案列表 (首次启动预部署路径用: 没跑部署器,
  /// 列表直接给两套内置拼音方案; 之后任一部署会重算全量)。
  public func setAvailableSchemas(_ schemas: [RimeSchema]) {
    self.schemas = schemas
  }

  /// 布局 -> 方案绑定 (栖字, 见 QiziLayoutSchema): 九宫格用
  /// 中文九键 (t9), 26 键用雾凇拼音 (rime_ice)。写共享
  /// defaults 并同步本进程的 selectSchemas/currentSchema;
  /// 引擎已启动且方案真的变了才 setSchema。已经是目标方案时
  /// 只补齐 selectSchemas, 不打扰组字。
  func applyLayoutSchema(isNineGrid: Bool) {
    // 切方案不能与后台翻译并发, 有积压排队执行;
    // 无积压 (启动/主 App 设置) 原地执行不变。
    if enginePipeline.hasPendingWork,
       !enginePipeline.isExecutingMainPhase {
      enqueueEngineOperation(background: {}, main: { [weak self] in
        self?.applyLayoutSchemaNow(isNineGrid: isNineGrid)
      })
      return
    }
    applyLayoutSchemaNow(isNineGrid: isNineGrid)
  }

  private func applyLayoutSchemaNow(isNineGrid: Bool) {
    let target = QiziLayoutSchema.applyToSharedDefaults(isNineGrid: isNineGrid)
    // 本进程的 lazy 缓存与 defaults 对齐 (didSet 会再写一遍, 无害)。
    selectSchemas = UserDefaults.hamster.selectSchemas
    let cachedSchemaId = currentSchema?.schemaId
    latestSchema = QiziLayoutSchema.schema(isNineGrid: !isNineGrid)
    currentSchema = target
    // 276 切回九键纯数字根因类: 旧门只看缓存
    // currentSchema 变没变。缓存与引擎一旦失同步
    // (工具栏保险路径先写缓存后排队 setSchema、
    // 引擎未启动时跳过 setSchema 却更新缓存、
    // 陈旧 schema 通知回写缓存, 任一即可), 缓存
    // 已是 t9 而引擎仍是 rime_ice 时 changed=false,
    // 永不补切, 九键数字喂给 26 键方案只能直出
    // 数字, 直到再切一轮缓存先变走才恢复。是否
    // 切引擎只认引擎实际方案 (status.schemaId),
    // 缓存只作日志对账; 引擎已是目标方案时不
    // setSchema, 不清组字 (shift 大小写等同布局
    // 通知频繁走这里)。
    guard isRunning else { return }
    let engineSchemaId = Rime.shared.currentSchema()?.schemaId
    guard engineSchemaId != target.schemaId else { return }
    let handle = Rime.shared.setSchema(target.schemaId)
    Logger.statistics.info(
      "layout schema binding: engine \(engineSchemaId ?? "nil") -> \(target.schemaId), cached was \(cachedSchemaId ?? "nil"), handle = \(handle)")
    if !handle {
      Logger.statistics.error(
        "layout schema binding: setSchema \(target.schemaId) failed, engine still \(Rime.shared.currentSchema()?.schemaId ?? "nil")")
    }
    applyAsciiPunctOption()
  }

  /// 布局 -> 引擎状态单操作对账 (276): 切方案与
  /// 退 asciiMode 必须在同一个有序操作里按序做完。
  /// 旧实现 controller sink 里 exitAsciiMode 与
  /// applyLayoutSchema 是两个独立排队操作, 中间可
  /// 插入按键/通知 flush/下一次切换的操作, 且各自
  /// 读缓存判重, 失同步后无一处以引擎实际状态
  /// 为准补切。clearAsciiMode=true 用于真实切入
  /// 中文主键盘 (方案切完再清 ascii, 顺序恒定);
  /// 键盘弹出对账传 false, 只修方案失同步并把
  /// ascii 缓存与引擎对齐, 不擅自取消用户上次
  /// 会话的英文态。已对齐时零 setSchema/零 defaults
  /// 写 (弹出路径每回都走, 不能给弹出加成本)。
  @MainActor
  func reconcileChineseLayoutEngineState(
    isNineGrid: Bool, clearAsciiMode: Bool = true
  ) {
    if performOrderedMainOperation({ [weak self] in
      self?.reconcileChineseLayoutEngineStateNow(
        isNineGrid: isNineGrid, clearAsciiMode: clearAsciiMode)
    }) { return }
  }

  @MainActor
  private func reconcileChineseLayoutEngineStateNow(
    isNineGrid: Bool, clearAsciiMode: Bool
  ) {
    let target = QiziLayoutSchema.schema(isNineGrid: isNineGrid)
    let engineAligned = isRunning
      && Rime.shared.currentSchema()?.schemaId == target.schemaId
    let cacheAligned = currentSchema?.schemaId == target.schemaId
      && QiziLayoutSchema.bundled.allSatisfy {
        selectSchemas.contains($0)
      }
    if !engineAligned || !cacheAligned {
      applyLayoutSchemaNow(isNineGrid: isNineGrid)
    }
    if clearAsciiMode {
      exitAsciiModeNow()
    } else if isRunning {
      setAsciiMode(Rime.shared.isAsciiMode())
    }
  }

  /// RIME 启动
  /// 注意：仅用于键盘扩展调用
  /// isNineGrid: 当前中文主布局是不是九宫格 (nil = 自定义/英文
  /// 等不参与绑定的布局, 按已存 currentSchema 启动)。
  /// 引擎启动必须进流水线串行 (2026-12-23 闪退修复):
  /// 旧路径 Task.detached 在 cooperative 线程跑 start ->
  /// setupRimeInputSchema -> setOption, 与主线程正在翻译的
  /// 按键并发碰同一 librime session, ClearNonConfirmedComposition
  /// SIGSEGV (主线程 TranslateSegments)。现在启动是流水线
  /// 第一个有序操作: 已排队的按键先跑完, 启动期间新按键
  /// 因 hasPendingWork 自动排队, 引擎永远单线程独占。
  /// 记录开关边沿对齐引擎 userDataDir (2026-12-27):
  /// recorderUserDataDirectory 只在 startNow 选目录,
  /// setupRIME 对已运行引擎直接 return, 收起再弹出
  /// 不重启——关记录后引擎仍写临时副本 (学习落副本、
  /// 清理副本即丢), 开记录时引擎仍写真 userdb
  /// (冻结漏)。键盘每次弹出调用: 开关与引擎目录
  /// 不一致就排队重启引擎切目录, 一致零成本。
  @MainActor
  func reconcileRecorderUserDataDirectory(
    hasFullAccess: Bool, isNineGrid: Bool?,
    simplifiedModeKey: String
  ) {
    guard isRunning,
          LearningFreeze.isFrozen != engineUsesRecorderCopy
    else { return }
    startOrdered(
      hasFullAccess: hasFullAccess, isNineGrid: isNineGrid,
      simplifiedModeKey: simplifiedModeKey,
      restartForRecorderToggle: true)
  }

  @MainActor
  func startOrdered(
    hasFullAccess: Bool, isNineGrid: Bool? = nil,
    simplifiedModeKey: String,
    restartForRecorderToggle: Bool = false
  ) {
    lastStartHasFullAccess = hasFullAccess
    lastStartIsNineGrid = isNineGrid
    lastStartSimplifiedModeKey = simplifiedModeKey
    guard restartForRecorderToggle || !isRunning,
          enginePipeline.claimStartup() else { return }
    final class ResultBox { var asciiMode = false }
    let box = ResultBox()
    enqueueEngineOperation(background: { [weak self] in
      guard let self else { return }
      if restartForRecorderToggle, self.isRunning {
        // 切目录前把待提交学习落进当前目录 (开记录:
        // 落真库再冻结; 关记录: 落副本保完整, 副本
        // 随后由设置页清理)。本操作独占引擎, 直发
        // F24 不走 flushUserDictionary 的排队/冻结门。
        _ = Rime.shared.inputKeyCode(XK_F24)
        self.shutdownNow()
      }
      self.startNow(hasFullAccess: hasFullAccess, isNineGrid: isNineGrid)
      // startNow 里 applyLayoutSchema/setupRimeInputSchema/
      // applyAsciiPunctOption 因本操作在队而各自排队; 收尾
      // 操作排在它们之后, 那时 session 已建好。
      self.enqueueEngineOperation(background: { [weak self] in
        guard let self, self.isRunning else { return }
        self.syncTraditionalSimplifiedChineseMode(
          simplifiedModeKey: simplifiedModeKey)
        box.asciiMode = Rime.shared.isAsciiMode()
      }, main: { [weak self] in
        guard let self else { return }
        self.setAsciiMode(box.asciiMode)
        if self.isRunning { self.processPendingForgetCandidates() }
        self.enginePipeline.releaseStartup()
      })
    }, main: {})
  }

  private func startNow(hasFullAccess: Bool, isNineGrid: Bool? = nil) {
    Rime.shared.setNotificationDelegate(self)

    // 热修复 (2026-12-22): 键盘启动前先按开关重打容错补丁
    // (含剥掉旧版九键纠错块), 并带 maintenance+fullCheck
    // 启动——旧路径不部署不 fullCheck, 已编译方案里的
    // enable_correction 关开关也不生效, 九键纠错组合爆炸
    // 卡到 watchdog 杀进程。fullCheck 只在 custom.yaml
    // 时间戳变化时重编, 无变化零成本。
    let patchChanged = (try? TypoCorrection.apply()) ?? false
    // 热修复 (2026-12-22 二): 每唤起都带 maintenance+
    // fullCheck, 若随包源文件时间戳恒新于编译产物, 每次
    // 唤起都重编方案抢 CPU。改只在补丁真改动时 fullCheck;
    // 另加一次性标记强制本版重编一次, 清掉旧编译方案里
    // 可能残留的九键 enable_correction (139/140 若重编
    // 没跑完就被杀, 纠错一直在编译产物里卡)。
    let forceKey = "qizi.forceFullCheck.20261222c"
    let forceFullCheck = !UserDefaults.hamster.bool(forKey: forceKey)
    if forceFullCheck {
      UserDefaults.hamster.set(true, forKey: forceKey)
    }
    // 设置里拨容错开关改的文件, 这里 apply 比对无改动,
    // 靠待重编标记触发 fullCheck (见 TypoCorrection)。
    let pendingRecompile = TypoCorrection.consumePendingRecompile()
    let needFullCheck = patchChanged || pendingRecompile || forceFullCheck

    // 0xdead10cc 防护: userdb LevelDB 锁常驻, 启动前把
    // user/shared 目录树保护等级降到首次解锁后可用,
    // 锁屏挂起不再被 RunningBoard 杀 (见 FileManager+)。
    FileManager.applyUntilFirstUserAuthenticationProtection(roots: [
      FileManager.appGroupUserDataDirectoryURL,
      FileManager.appGroupSharedSupportDirectoryURL,
      FileManager.sandboxUserDataDirectory,
      FileManager.sandboxSharedSupportDirectory,
    ])

    // 启动
    let userDataDirectory = TestRecorder
      .recorderUserDataDirectory(
        realDirectory: hasFullAccess
          ? FileManager.appGroupUserDataDirectoryURL
          : FileManager.sandboxUserDataDirectory)
    engineUsesRecorderCopy = userDataDirectory
      .lastPathComponent == "consistency-recorder-userdata"
    Rime.shared.start(Rime.createTraits(
      sharedSupportDir: FileManager.appGroupSharedSupportDirectoryURL.path,
      // 一致性测试记录器钩子 9/9: 记录开启时引擎指
      // 向 userdb 临时副本, 学习只写副本 (见 TestRecorder)。
      userDataDir: userDataDirectory.path
    ), maintenance: needFullCheck, fullCheck: needFullCheck)

    // 布局决定方案: 启动先绑定再设初始方案, 九宫格开箱就是
    // 中文九键, 不依赖用户去输入方案页勾选 (build-100 根因)。
    if let isNineGrid {
      applyLayoutSchema(isNineGrid: isNineGrid)
    }

    // 设置初始输入方案
    setupRimeInputSchema()

    // 英文标点 (栖字标点样式): setupRimeInputSchema 里已打过一次,
    // 这里兜底 (方案列表为空时它提前返回, 没打上)。
    applyAsciiPunctOption()

    // 中英状态同步与 forget 队列在 startOrdered 收尾操作里做。
  }

  /// RIME 关闭
  /// 注意：仅用于键盘扩展调用
  func shutdown() {
    if enginePipeline.hasPendingWork,
       !enginePipeline.isExecutingMainPhase {
      enqueueEngineOperation(background: {}, main: { [weak self] in
        self?.shutdownNow()
      })
      return
    }
    shutdownNow()
  }

  private func shutdownNow() {
    // 先落盘: 否则最后一次提交的学习还只在内存事务里, 随 session 一起丢掉
    // (第 12 轮第 1 项)。
    flushUserDictionary()
    Rime.shared.shutdown()
  }

  /// 把待提交的用户词典学习落盘 (第 12 轮第 1 项)。
  ///
  /// 根因 (librime 1.8.5 源码 + 活验证):
  /// 选词提交只把学习写进一个打开的 LevelDB 事务 (内存里的 WriteBatch),
  /// 真正写盘要等下一次翻译 Query 开头的 Memory::FinishSession()
  /// (script_translator.cc:184) 或一个未处理按键的 OnUnhandledKey。
  /// iOS 键盘扩展随时会被系统杀掉; 如果提交是被杀前的最后一个引擎动作,
  /// 这次学习就全丢——实测: 无后续按键直接退出进程, 再打同一串数字,
  /// 首选仍是旧句子, 磁盘上的 rime_ice.userdb 里没有新词条;
  /// 而提交后多按一次键再退出, 新进程里该词组直接排第一。
  /// 所以每次观测到提交就立刻发一个引擎不认的键 (F24, 没有任何
  /// processor/key_binder 认领它, 也不像裸 Shift 那样会留一个 500ms
  /// 的中英切换窗口), 让它走到 OnUnhandledKey → FinishSession →
  /// CommitTransaction, 学习当场写盘。无待提交事务时
  /// CommitPendingTransaction 直接返回 false, 开销可忽略。
  /// 注意: 不能用 RimeSyncUserData() 来落盘——它先 CleanupAllSessions
  /// 销毁 session/引擎, 待提交事务随引擎一起丢掉, 反而丢学习。
  /// 262 上屏尖峰修复: 提交后延迟合并落盘。每次提交
  /// 重置 2 秒空闲计时, 停手后才 F24; 键盘收起走
  /// shutdown 立即 flush, 忘词立即 flush 不变。风险:
  /// 延迟窗内进程被杀, 最后几词 userdb 学习可能丢,
  /// 记忆词日志 (异步已落) 种子恢复兜底。
  /// (deferredFlushWorkItem 在类本体里声明。)
  func scheduleDeferredUserDictionaryFlush() {
    deferredFlushWorkItem?.cancel()
    let item = DispatchWorkItem { [weak self] in
      self?.flushUserDictionary(deferred: true)
    }
    deferredFlushWorkItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
  }

  func flushUserDictionary(deferred: Bool = false) {
    deferredFlushWorkItem?.cancel()
    deferredFlushWorkItem = nil
    // 276: 空闲落盘计时到点时若已在打新组字/有点选
    // 排队, F24 不进串行队列挡按键点选, 顺延重试;
    // shutdown/忘词直调 (deferred=false) 照常立即落。
    if deferred,
       !enginePipeline.appliedInputKeys.isEmpty
         || enginePipeline.hasUrgentSelection
         || enginePipeline.hasUrgentClear {
      scheduleDeferredUserDictionaryFlush()
      return
    }
    // 一致性测试记录期间不触发 userdb 落盘 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    // 有积压且不在应用段内时排队, F24 不能与后台
    // 翻译并发进同一 session。
    if enginePipeline.hasPendingWork,
       !enginePipeline.isExecutingMainPhase {
      enqueueEngineOperation(background: {}, main: { [weak self] in
        self?.flushUserDictionary()
      })
      return
    }
    guard isRunning, !isFlushingUserDictionary else { return }
    isFlushingUserDictionary = true
    _ = Rime.shared.inputKeyCode(XK_F24)
    isFlushingUserDictionary = false
  }

  /// (Round 20) 组字已全部选定但引擎没有自动提交时, 兜底调一次
  /// 引擎 Commit (RimeCommitComposition)。
  ///
  /// express_editor 下选词即自动提交, 这里恒为无操作; 不自动提交
  /// 的方案 (fluid_editor 等) 下选词只关闭段、不触发 Commit,
  /// 用户词典学不到拼好的整句, 后续组字也拿不到上文。判定条件
  /// 全部满足才提交: 引擎仍在组字、没有待上屏的 commitText、
  /// 候选已空、commitTextPreview 非空 (组字已全部选定)。任何
  /// 一条不满足就直接返回, 不碰引擎。提交失败只计数, 连续失败
  /// 3 次后自禁用——兜底绝不能影响打字本身。
  /// (失败计数 commitFallbackFailures 在类本体里声明。)

  @MainActor
  func commitFinishedCompositionIfNeeded() {
    guard isRunning, commitFallbackFailures < 3 else { return }
    guard commitText.isEmpty else { return }
    guard Rime.shared.status().isComposing else { return }
    guard suggestions.isEmpty else { return }
    guard let preview = rimeContext?.commitTextPreview, !preview.isEmpty else { return }
    if Rime.shared.commitComposition() {
      commitFallbackFailures = 0
      syncContext()
    } else {
      commitFallbackFailures += 1
      Logger.statistics.warning("commit fallback failed (\(self.commitFallbackFailures)/3)")
    }
  }

  /// RIME 部署
  /// 注意：仅可用于主 App 调用
  func deployment(configuration: inout HamsterConfiguration) throws {
    // 如果开启 iCloud，则先将 iCloud 下文件增量复制到 Sandbox
    if let enableAppleCloud = configuration.general?.enableAppleCloud, enableAppleCloud == true {
      let regex = configuration.general?.regexOnCopyFile ?? []
      do {
        try FileManager.copyAppleCloudSharedSupportDirectoryToSandbox(regex)
        try FileManager.copyAppleCloudUserDataDirectoryToSandbox(regex)
      } catch {
        Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
        throw error
      }
    }

    // 自定义词组 (custom_phrase.txt / custom_phrase_t9.txt) 永远保留:
    // 部署前先从 App Group 拷回沙盒, 不受 overrideDictFiles 影响,
    // 否则用户在"我的词组"里加的词会被部署覆盖。
    // 文件不存在时 copyAppGroupUserDict 是空操作, 不会抛错。
    do {
      try FileManager.copyAppGroupUserDict(["custom_phrase[.]txt$", "custom_phrase_t9[.]txt$"])
    } catch {
      Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
      throw error
    }

    // 用户词典学习成果 (*.userdb) 永远保留, 不受 overrideDictFiles 影响:
    // userdb 是运行时学出来的数据 (选词加权、造词), 不是随方案下发的词库文件,
    // 部署时拿沙盒里的空库把它盖掉, 就是“越用越准”失效的根因。
    // (之前只在 overrideDictFiles == false 时拷回; 已装配置里的这个值
    // 是旧默认值 true, 所以学习成果每次部署都被清空。)
    do {
      try FileManager.copyAppGroupUserDict(["^.*[.]userdb.*$"])
    } catch {
      Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
      throw error
    }

    // 补丁文件 (rime_ice.custom.yaml / t9.custom.yaml) 永远保留,
    // 不受 overrideDictFiles 影响 (不然下次部署就把补丁丢了)。
    do {
      try FileManager.copyAppGroupUserDict(["rime_ice[.]custom[.]yaml$", "t9[.]custom[.]yaml$"])
    } catch {
      Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
      throw error
    }

    // 判断是否需要覆盖键盘词库文件，如果为否，则先copy键盘词库文件至应用目录
    // 注意: 这里只管用户导入的 .txt 词库文件, userdb 与“我的词组”
    // 已在上面无条件拷回, 不再受这个开关影响。
    if let overrideDictFiles = configuration.rime?.overrideDictFiles, overrideDictFiles == false {
      let regex = configuration.rime?.regexOnOverrideDictFiles ?? []
      do {
        try FileManager.copyAppGroupUserDict(regex)
      } catch {
        Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
        throw error
      }
    }

    // 检测文件目录是否存在不存在，新建
    try FileManager.createDirectory(override: false, dst: FileManager.sandboxSharedSupportDirectory)
    try FileManager.createDirectory(override: false, dst: FileManager.sandboxUserDataDirectory)

    // 模糊音 (栖字按组 opt-in): 不在这里写——LayoutDictionary /
    // T9SyllableInitials 写补丁时会先删模糊音块, 必须等它们写完
    // 再按选中组重打, 见下面 LanguageModel 之后。

    // t9 两条缩短音节 derive 规则清理 (2026-11-29, 方向 3): 删掉已部署的
    // t9.schema.yaml 里的 hou→ho / ong→on 两行 (沙盒 + App Group),
    // 变了就删 t9.prism.bin 强制重编。构建脚本里同款删除已覆盖新包,
    // 这里覆盖已装设备的旧文件 (zip 只在首次运行/重置时才解压, 老用户
    // 升级收不到新 zip)。失败不阻断部署, 只记日志, 下次部署再试。
    do {
      try T9DeriveRulesCleanup.apply()
    } catch {
      Logger.statistics.error("RIME deploy t9 derive rules cleanup error \(error.localizedDescription)")
    }

    // Step 3 词典权重重校准迁移: 把 cn_dicts 五张表换成按语料词频
    // 全局重算的版本 (沙盒 + App Group), 拷过就删 table.bin 强制
    // 重编。构建脚本里同款覆盖已覆盖新包, 这里覆盖已装设备的旧
    // 文件 (zip 只在首次运行/重置时才解压, 老用户升级收不到)。
    // 失败不阻断部署, 只记日志, 下次部署再试。
    do {
      try DictRecalibrationCleanup.apply()
    } catch {
      Logger.statistics.error("RIME deploy dict recalibration cleanup error \(error.localizedDescription)")
    }

    // 每布局词库 (第 10 轮第 7 条): 按绑定把 translator/dictionary
    // 补丁打进 rime_ice.custom.yaml / t9.custom.yaml (部署时重打,
    // 文件丢了也能恢复)。
    // 绑定变了就删对应方案的 prism, 强制重建——librime 的
    // dict_file_checksum 本来也会因词库文件集变化而触发重建,
    // 这里是双保险, 与下面新补方案删 prism 的做法一致;
    // 没变时不删, 避免每次部署都重编大词库。
    // 注意 prism 文件名按方案 id 取 <schemaId>.prism.bin
    // (t9 的 translator/prism: t9; rime_ice 默认用词库名,
    // 绑默认 rime_ice 时就是 rime_ice.prism.bin);
    // 绑到 cn_dicts/* 时新词库的 prism 文件本来就不存在,
    // checksum 重建路径会编它, 这里删旧文件只是顺手清理。
    do {
      try LayoutDictionary.apply()
      for layout in LayoutDictionary.Layout.allCases {
        let current = LayoutDictionary.effectiveBinding(for: layout)
        if let deployed = LayoutDictionary.deployedBinding(for: layout) {
          if deployed != current {
            for dir in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
              let prism = dir.appendingPathComponent("\(layout.rawValue).prism.bin")
              if FileManager.default.fileExists(atPath: prism.path) {
                try? FileManager.default.removeItem(at: prism)
                Logger.statistics.info("rime deploy: 词库绑定变化 (\(layout.rawValue): \(deployed) -> \(current)), 删除残留 prism \(prism.path), 强制重建")
              }
            }
            LayoutDictionary.recordDeployedBinding(current, for: layout)
          }
        } else {
          LayoutDictionary.recordDeployedBinding(current, for: layout)
        }
      }
    } catch {
      Logger.statistics.error("RIME deploy layout dictionary patch error \(error.localizedDescription)")
    }

    // 九宫格首字母拼写 (第 13 轮第 3 项 a 小点): 把 11 个常用音节的
    // 首字母形式以 derive 规则打进 t9.custom.yaml (常开, 只写 t9)。
    // 不写成 abbrev——abbrev 派生是 kAbbreviation 类型, 查询时
    // syllabifier 只要见到全普通拼写的切分就把它剪掉, 4263 就永远
    // 出不了“好的”; derive 保持普通类型, 活验证 4263 好的 #1。
    // 失败不阻断部署, 只记日志, 下次部署再试。
    do {
      try T9SyllableInitials.apply()
    } catch {
      Logger.statistics.error("RIME deploy t9 syllable initials patch error \(error.localizedDescription)")
    }

    // 内置种子词清理 (build #53 回归修复): #53 播进 custom_phrase.txt
    // 的 22 个内置词以 quality 99 压过了词典词和用户学习 (96 在哪盖住
    // “我”), 播种已下线; 这里一次性清掉残留 (只删与种子 (词, 码) 完全
    // 一致的条目, 用户自己的短语保留)。位置跟 T9SyllableInitials.apply()
    // 同一处, 部署/同步/重置都跑; 清完要点「重新部署」才生效。
    UserDefaults.hamster.migrateCustomPhrasesRemoveSeededBuiltinsIfNeeded()
    // 上游示例词清理 (build-100: 全新安装默认词, 理由同上)。
    UserDefaults.hamster.migrateCustomPhrasesRemoveUpstreamSamplesIfNeeded()

    // 补充词典 (build #53 回归修复第 3 项: QQ 走正经词典机制):
    // 把安装包里的 hamster_supplemental.dict.yaml/.schema.yaml 拷进
    // 两个用户数据目录, 再把翻译器补丁打进 rime_ice.custom.yaml /
    // t9.custom.yaml (翻译器排在列表最前, 见 SupplementalDictionary)。
    // 位置跟 T9SyllableInitials.apply() 同一处, 部署/同步/重置都跑。
    // 失败不阻断部署, 只记日志, 下次部署再试。
    do {
      try SupplementalDictionary.ensureFiles()
      try SupplementalDictionary.apply()
    } catch {
      Logger.statistics.error("RIME deploy supplemental dictionary error \(error.localizedDescription)")
    }

    // 本地语言模型 (第 15 轮第 1 项): 把 grammar 补丁打进 rime_ice.custom.yaml /
    // t9.custom.yaml (常开, 两边都写; 部署时重打, 文件丢了也能恢复)。
    // 失败不阻断部署, 只记日志, 下次部署再试。
    do {
      try LanguageModel.apply()
    } catch {
      Logger.statistics.error("RIME deploy language model patch error \(error.localizedDescription)")
    }

    // 本地语言模型 .gram 文件: 安装包里的散文件拷进沙盒 SharedSupport
    // (首次运行/重置外的升级收不到 SharedSupport.zip 的新内容, 所以不走 zip)。
    // 部署末尾 syncSandboxSharedSupportDirectoryToAppGroup() 再同步到 App Group。
    // 失败不阻断部署, 只记日志, 下次部署再试。
    do {
      try LanguageModel.ensureGramFile()
    } catch {
      Logger.statistics.error("RIME deploy language model gram file error \(error.localizedDescription)")
    }

    // 模糊音 (栖字按组 opt-in, 默认全关): 按选中组把规则打进
    // rime_ice.custom.yaml / t9.custom.yaml。必须在
    // LayoutDictionary/T9SyllableInitials 之后——它们写补丁时会先
    // 删模糊音块 (removingStaleBlock), 放前面会被它们删掉;
    // 放这里是最后一个补丁写入者, 且在引擎启动编译之前。
    // 一组没选时只清残留块 (与旧版一次性清理行为一致)。
    // 失败不阻断部署, 只记日志, 下次部署再试。
    do {
      try FuzzyPinyin.apply(groups: FuzzyPinyin.selectedGroups)
    } catch {
      Logger.statistics.error("RIME deploy fuzzy pinyin patch error \(error.localizedDescription)")
    }

    // librime corrector 残留清理 (智能纠错常开走自研,
    // 引擎永不展开纠错): 恒剥旧 enable_correction 块。
    do {
      try TypoCorrection.apply()
    } catch {
      Logger.statistics.error("RIME deploy typo correction patch error \(error.localizedDescription)")
    }

    if !isRunning {
      Rime.shared.start(Rime.createTraits(
        sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
        userDataDir: FileManager.sandboxUserDataDirectory.path
      ), maintenance: true, fullCheck: true)
    }
    // 此 API 根据用户配置的 scheme_list 参数获取列表，当方案不提供 schema_list 参数时，获取为空
    var schemas = Rime.shared.getSchemas().sorted()
    if schemas.isEmpty {
      // 检测 default.custom.yaml 文件是否存在，后面解析 schema_list 需要存在此文件
      let defaultCustomFilePath = FileManager.sandboxUserDataDefaultCustomYaml.path
      var createDefaultCustomFileHandle = false
      if !FileManager.default.fileExists(atPath: defaultCustomFilePath) {
        let handled = FileManager.default.createFile(atPath: defaultCustomFilePath, contents: nil)
        Logger.statistics.debug("create file \(defaultCustomFilePath), handled: \(handled)")
        createDefaultCustomFileHandle = handled
      }

      // 此 API 可获取全部方案列表，不经过 schema_list 参数
      schemas = Rime.shared.getAvailableRimeSchemas().sorted()
      // 只有新建 default.custom.yaml 文件才会写 schema_list 参数，方案如果已存在则不写，因为复写文件会导致文件中的注释信息丢失。
      if createDefaultCustomFileHandle {
        let result = Rime.shared.selectRimeSchemas(schemas.map { $0.schemaId })
        if !result {
          Logger.statistics.warning("rime set select rime schemas false")
        } else {
          // 写完 schema_list 参数后需要重新编译方案词库文件
          Rime.shared.shutdown()
          Rime.shared.start(Rime.createTraits(
            sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
            userDataDir: FileManager.sandboxUserDataDirectory.path
          ), maintenance: true, fullCheck: true)
        }
      }
    }

    // 九宫格修复 (第 10 轮, 补第 9 轮的漏洞): 部署器 (librime UpdateSchemas)
    // 只给 schema_list (default.custom.yaml) 里的方案编译词库/prism,
    // 而 App 里的方案勾选 (selectSchemas) 从不写 schema_list。
    // 第 9 轮只把"已选且存在"的方案并进 schema_list, 但 selectSchemas
    // 默认只有 rime_ice (首次启动写死, SettingsViewModel), 用户只有在
    // 输入方案页亲手勾了 t9 才会进 selectSchemas; 他若从未勾过, t9
    // 就进不了 schema_list, t9.prism.bin 仍不编译 → 数字继续零候选
    // (build #28 现状: 词库"编出来了"只是 rime_ice 的, 手动选边栏
    // 音节走字母能出字, 数字直输仍为空)。
    // 改成: 把"全部存在"的方案并进 schema_list (只加不减) —— 键盘
    // 运行时能切到任一存在方案 (setSchema 不查 schema_list), 所以
    // 每个存在方案都必须编好 prism; 这也是首次部署本来的行为。
    // 另外: 新补进来的方案先删掉可能残留的旧 prism (librime 的
    // checksum 机制会复用"看起来没变"的旧文件, 坏的 prism 会被一直
    // 沿用), 强制干净重建; 部署后逐个核对 prism 是否存在并记日志
    // (下次出问题先看这行日志, 不用再猜)。
    // 注意: prism 文件名按 bundled 方案取 <schemaId>.prism.bin
    // (t9 的 translator/prism: t9, rime_ice 默认用词库名, 都与
    // schemaId 一致); 自定义方案若在 translator 里另设 prism 名,
    // 这里删不到它, 但 checksum 重建路径仍对它生效。
    do {
      let availableIDs = Set(Rime.shared.getAvailableRimeSchemas().map { $0.schemaId })
      let listedIDs = Set(schemas.map { $0.schemaId })
      let missingIDs = availableIDs.subtracting(listedIDs)
      if !missingIDs.isEmpty {
        let mergedIDs = listedIDs.union(availableIDs).sorted()
        if Rime.shared.selectRimeSchemas(mergedIDs) {
          Logger.statistics.info("rime deploy: scheme_list 缺方案 \(missingIDs), 已补齐并重新编译")
          for schemaId in missingIDs {
            for dir in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
              let prism = dir.appendingPathComponent("\(schemaId).prism.bin")
              if FileManager.default.fileExists(atPath: prism.path) {
                try? FileManager.default.removeItem(at: prism)
                Logger.statistics.info("rime deploy: 删除残留 prism \(prism.path), 强制重建")
              }
            }
          }
          Rime.shared.shutdown()
          Rime.shared.start(Rime.createTraits(
            sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
            userDataDir: FileManager.sandboxUserDataDirectory.path
          ), maintenance: true, fullCheck: true)
          schemas = Rime.shared.getSchemas().sorted()
        } else {
          Logger.statistics.warning("rime deploy: scheme_list 补齐失败: \(missingIDs)")
        }
      }
      for schema in schemas {
        let prism = FileManager.sandboxUserDataDirectory.appendingPathComponent("\(schema.schemaId).prism.bin")
        Logger.statistics.info("rime deploy: prism \(schema.schemaId): \(FileManager.default.fileExists(atPath: prism.path) ? "存在" : "缺失")")
      }
    }

    // 提前在部署阶段加载 RimeSwitch hotKey, 此步骤放在键盘启动阶段会减慢启动速度
    // 加载Switcher切换键
    let hotKeys = Rime.shared.getHotkeys()
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    if !hotKeys.isEmpty {
      self.hotKeys = hotKeys
    }
    Logger.statistics.info("rime switcher hotkeys: \(hotKeys)")

    Rime.shared.shutdown()

    // 当用户选择输入方案如果不为空时，则取与输入方案列表的交集
    var selectSchemas = self.selectSchemas
    if !selectSchemas.isEmpty {
      // 取交集
      let intersection = Set(schemas).intersection(selectSchemas)
      if !intersection.isEmpty {
        selectSchemas = Array(intersection).sorted()
      } else {
        if !schemas.isEmpty {
          selectSchemas = [schemas[0]]
        }
      }
    } else {
      if !schemas.isEmpty {
        selectSchemas = [schemas[0]]
      }
    }

    self.schemas = schemas
    self.selectSchemas = selectSchemas
    resetCurrentSchema()
    resetLatestSchema()

    // 布局 -> 方案绑定自愈 (栖字): 两套内置拼音方案永远可选,
    // currentSchema 跟当前布局走。旧版本写死的 [雾凇拼音] /
    // 用户没在输入方案页勾过中文九键, 都在这里纠正——部署后
    // 九宫格开箱出拼音, 不再依赖输入方案 UI。
    let isNineGrid = QiziLayoutSchema.effectiveIsNineGrid(
      useKeyboardType: configuration.keyboard?.useKeyboardType)
    if schemas.contains(QiziLayoutSchema.schema(isNineGrid: isNineGrid)) {
      applyLayoutSchema(isNineGrid: isNineGrid)
    }

    configuration = try HamsterConfigurationRepositories.shared.loadConfiguration()

    // 键盘重新同步文件标志
    UserDefaults.hamster.overrideRimeDirectory = true

    // 保存配置至 build/hamster.yaml
    // try? HamsterConfigurationRepositories.shared.saveToYAML(config: configuration, path: FileManager.hamsterConfigFileOnBuild)
//    try? HamsterConfigurationRepositories.shared.saveToJSON(
//      config: configuration,
//      path: FileManager.sandboxUserDataDirectory.appendingPathComponent("/build/hamster.json")
//    )
    try? HamsterConfigurationRepositories.shared.saveToPropertyList(
      config: configuration,
      path: FileManager.sandboxUserDataDirectory.appendingPathComponent("/build/hamster.plist")
    )

    // 将 Sandbox 目录下方案复制到AppGroup下
    try FileManager.syncSandboxSharedSupportDirectoryToAppGroup()
    try FileManager.syncSandboxUserDataDirectoryToAppGroup()
  }

  /// RIME 同步
  /// 注意：仅可用于主 App 调用
  func syncRime(configuration: HamsterConfiguration) throws {
    // 检测文件目录是否存在不存在，新建
    try FileManager.createDirectory(override: false, dst: FileManager.sandboxSharedSupportDirectory)
    try FileManager.createDirectory(override: false, dst: FileManager.sandboxUserDataDirectory)

    // 自定义词组 (custom_phrase.txt / custom_phrase_t9.txt) 永远保留,
    // 不受 overrideDictFiles 影响。
    // 文件不存在时 copyAppGroupUserDict 是空操作, 不会抛错。
    do {
      try FileManager.copyAppGroupUserDict(["custom_phrase[.]txt$", "custom_phrase_t9[.]txt$"])
    } catch {
      Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
      throw error
    }

    // 用户词典学习成果 (*.userdb) 永远保留, 不受 overrideDictFiles 影响
    // (理由同 deployment: userdb 是学出来的数据, 不是下发的词库文件)。
    do {
      try FileManager.copyAppGroupUserDict(["^.*[.]userdb.*$"])
    } catch {
      Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
      throw error
    }

    // 补丁文件 (rime_ice.custom.yaml / t9.custom.yaml) 永远保留,
    // 不受 overrideDictFiles 影响。
    do {
      try FileManager.copyAppGroupUserDict(["rime_ice[.]custom[.]yaml$", "t9[.]custom[.]yaml$"])
    } catch {
      Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
      throw error
    }

    // 判断是否需要覆盖键盘词库文件，如果为否，则先copy键盘词库文件至应用目录
    // 注意: 这里只管用户导入的 .txt 词库文件, userdb 与“我的词组”
    // 已在上面无条件拷回, 不再受这个开关影响。
    if let overrideDictFiles = configuration.rime?.overrideDictFiles, overrideDictFiles == false {
      let regex = configuration.rime?.regexOnOverrideDictFiles ?? []
      do {
        try FileManager.copyAppGroupUserDict(regex)
      } catch {
        Logger.statistics.error("RIME deploy error \(error.localizedDescription)")
        throw error
      }
    }

    // 模糊音 (栖字按组 opt-in): 位置理由同 deployment,
    // 在 LanguageModel 之后按选中组重打。

    // t9 两条缩短音节 derive 规则清理 (2026-11-29, 方向 3, 理由同
    // deployment)。同步本身不编译词库, 改动到下次「重新部署」才生效。
    // 失败不阻断同步, 只记日志, 下次部署再试。
    do {
      try T9DeriveRulesCleanup.apply()
    } catch {
      Logger.statistics.error("RIME sync t9 derive rules cleanup error \(error.localizedDescription)")
    }

    // Step 3 词典权重重校准迁移 (理由同 deployment)。
    do {
      try DictRecalibrationCleanup.apply()
    } catch {
      Logger.statistics.error("RIME sync dict recalibration cleanup error \(error.localizedDescription)")
    }

    // 每布局词库 (第 10 轮第 7 条): 按绑定重打补丁 (部署时重打)。
    // 同步本身不编译词库, 换词库仍要点「重新部署」才生效。
    do {
      try LayoutDictionary.apply()
    } catch {
      Logger.statistics.error("RIME sync layout dictionary patch error \(error.localizedDescription)")
    }

    // 九宫格首字母拼写 (第 13 轮第 3 项 a 小点, 理由同 deployment)。
    // 失败不阻断同步, 只记日志, 下次部署再试。
    do {
      try T9SyllableInitials.apply()
    } catch {
      Logger.statistics.error("RIME sync t9 syllable initials patch error \(error.localizedDescription)")
    }

    // 内置种子词清理 (build #53 回归修复): #53 播进 custom_phrase.txt
    // 的 22 个内置词以 quality 99 压过了词典词和用户学习 (96 在哪盖住
    // “我”), 播种已下线; 这里一次性清掉残留 (只删与种子 (词, 码) 完全
    // 一致的条目, 用户自己的短语保留)。位置跟 T9SyllableInitials.apply()
    // 同一处, 部署/同步/重置都跑; 清完要点「重新部署」才生效。
    UserDefaults.hamster.migrateCustomPhrasesRemoveSeededBuiltinsIfNeeded()
    // 上游示例词清理 (build-100: 全新安装默认词, 理由同上)。
    UserDefaults.hamster.migrateCustomPhrasesRemoveUpstreamSamplesIfNeeded()

    // 补充词典 (build #53 回归修复第 3 项: QQ 走正经词典机制, 理由同 deployment)。
    // 失败不阻断同步, 只记日志, 下次部署再试。
    do {
      try SupplementalDictionary.ensureFiles()
      try SupplementalDictionary.apply()
    } catch {
      Logger.statistics.error("RIME sync supplemental dictionary error \(error.localizedDescription)")
    }

    // 本地语言模型 (第 15 轮第 1 项, 理由同 deployment)。
    // 失败不阻断同步, 只记日志, 下次部署再试。
    do {
      try LanguageModel.apply()
    } catch {
      Logger.statistics.error("RIME sync language model patch error \(error.localizedDescription)")
    }

    // 本地语言模型 .gram 文件 (理由同 deployment)。
    // 失败不阻断同步, 只记日志, 下次部署再试。
    do {
      try LanguageModel.ensureGramFile()
    } catch {
      Logger.statistics.error("RIME sync language model gram file error \(error.localizedDescription)")
    }

    // 模糊音 (栖字按组 opt-in, 理由同 deployment): 在
    // LayoutDictionary/T9SyllableInitials 之后按选中组重打。
    // 同步本身不编译词库, 改动到下次「重新部署」才生效。
    // 失败不阻断同步, 只记日志, 下次部署再试。
    do {
      try FuzzyPinyin.apply(groups: FuzzyPinyin.selectedGroups)
    } catch {
      Logger.statistics.error("RIME sync fuzzy pinyin patch error \(error.localizedDescription)")
    }

    // librime corrector 残留清理 (理由同 deployment): 恒剥旧块。
    do {
      try TypoCorrection.apply()
    } catch {
      Logger.statistics.error("RIME sync typo correction patch error \(error.localizedDescription)")
    }

    if !isRunning {
      Rime.shared.start(Rime.createTraits(
        sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
        userDataDir: FileManager.sandboxUserDataDirectory.path
      ), maintenance: true, fullCheck: true)
    }
    let handled = Rime.shared.API().syncUserData()
    Logger.statistics.info("RIME sync userData handled: \(handled)")
    Rime.shared.shutdown()

    // 键盘重新同步文件标志
    UserDefaults.hamster.overrideRimeDirectory = true

    // 保存配置至 build/hamster.yaml
    // try? HamsterConfigurationRepositories.shared.saveToYAML(config: configuration, path: FileManager.hamsterConfigFileOnBuild)
//    try? HamsterConfigurationRepositories.shared.saveToJSON(
//      config: configuration,
//      path: FileManager.sandboxUserDataDirectory.appendingPathComponent("/build/hamster.json")
//    )
    try? HamsterConfigurationRepositories.shared.saveToPropertyList(
      config: configuration,
      path: FileManager.sandboxUserDataDirectory.appendingPathComponent("/build/hamster.plist")
    )

    // 将 Sandbox 目录下方案复制到AppGroup下
    try FileManager.syncSandboxSharedSupportDirectoryToAppGroup()
    try FileManager.syncSandboxUserDataDirectoryToAppGroup()
  }

  /// RIME 重置
  /// 注意：仅可用于主 App 调用
  func restRime() throws {
    // 重置输入方案目录
    do {
      try FileManager.initSandboxSharedSupportDirectory(override: true)
      try FileManager.initSandboxUserDataDirectory(override: true, unzip: true)
    } catch {
      Logger.statistics.error("rime init file directory error: \(error.localizedDescription)")
      throw error
    }

    // t9 两条缩短音节 derive 规则清理 (2026-11-29, 方向 3): 位置必须在
    // 引擎启动之前——重置刚解压了新的 t9.schema.yaml (上游原样, 带两条
    // 规则), 要在本次编译前删掉, 否则本次编译仍用旧 algebra, 改动要等
    // 下次部署才生效。App Group 那份也在这里一起删 (下面沙盒 -> App
    // Group 的同步会把它带过去)。失败不阻断重置, 只记日志。
    do {
      try T9DeriveRulesCleanup.apply()
    } catch {
      Logger.statistics.error("RIME reset t9 derive rules cleanup error \(error.localizedDescription)")
    }

    // Step 3 词典权重重校准迁移 (理由同 deployment)。
    do {
      try DictRecalibrationCleanup.apply()
    } catch {
      Logger.statistics.error("RIME reset dict recalibration cleanup error \(error.localizedDescription)")
    }

    Rime.shared.shutdown()
    Rime.shared.start(Rime.createTraits(
      sharedSupportDir: FileManager.sandboxSharedSupportDirectory.path,
      userDataDir: FileManager.sandboxUserDataDirectory.path
    ), maintenance: true, fullCheck: true)

    let schemas = Rime.shared.getSchemas().sorted()

    Rime.shared.shutdown()

    // 当用户选择输入方案如果不为空时，则取与输入方案列表的交集
    var selectSchemas = self.selectSchemas
    if !selectSchemas.isEmpty {
      // 取交集
      let intersection = Set(schemas).intersection(selectSchemas)
      if !intersection.isEmpty {
        selectSchemas = Array(intersection).sorted()
      } else {
        if !schemas.isEmpty {
          selectSchemas = [schemas[0]]
        }
      }
    } else {
      if !schemas.isEmpty {
        selectSchemas = [schemas[0]]
      }
    }

    /// 切换 Main 线程 修改 @MainActor 标记的属性值
    if !schemas.isEmpty {
      self.schemas = schemas
      self.selectSchemas = selectSchemas
      resetCurrentSchema()
      resetLatestSchema()
    }

    // 键盘重新同步文件标志
    UserDefaults.hamster.overrideRimeDirectory = true

    // 模糊音 (栖字按组 opt-in): 位置理由同 deployment,
    // 在 SupplementalDictionary 之后、同步到 App Group 之前
    // 按选中组重打 (选中组存在 UserDefaults, 重置丢不掉;
    // 一组没选时只清残留块)。
    // (重置本身是有意的: 用户词典学习成果这次会被清空, 从下次部署起重新学习。)

    // 每布局词库 (第 10 轮第 7 条): 重置清空了沙盒用户数据目录,
    // 按绑定把补丁打回来 (绑定存在 UserDefaults, 重置丢不掉),
    // 否则下面沙盒 -> App Group 的同步会把 App Group 里的补丁也删掉。
    do {
      try LayoutDictionary.apply()
    } catch {
      Logger.statistics.error("RIME reset layout dictionary patch error \(error.localizedDescription)")
    }

    // 九宫格首字母拼写 (第 13 轮第 3 项 a 小点): 重置清空了沙盒用户
    // 数据目录, 把补丁打回来 (常开, 不跟开关走), 否则下面沙盒 ->
    // App Group 的同步会把 App Group 里的补丁也删掉。
    do {
      try T9SyllableInitials.apply()
    } catch {
      Logger.statistics.error("RIME reset t9 syllable initials patch error \(error.localizedDescription)")
    }

    // 内置种子词清理 (build #53 回归修复): #53 播进 custom_phrase.txt
    // 的 22 个内置词以 quality 99 压过了词典词和用户学习 (96 在哪盖住
    // “我”), 播种已下线; 这里一次性清掉残留 (只删与种子 (词, 码) 完全
    // 一致的条目, 用户自己的短语保留)。位置跟 T9SyllableInitials.apply()
    // 同一处, 部署/同步/重置都跑; 清完要点「重新部署」才生效。
    UserDefaults.hamster.migrateCustomPhrasesRemoveSeededBuiltinsIfNeeded()
    // 上游示例词清理 (build-100: 全新安装默认词, 理由同上)。
    UserDefaults.hamster.migrateCustomPhrasesRemoveUpstreamSamplesIfNeeded()

    // 补充词典 (build #53 回归修复第 3 项: QQ 走正经词典机制, 理由同 deployment;
    // 重置清空了沙盒用户数据目录, 这里把文件和补丁打回来, 否则下面沙盒 ->
    // App Group 的同步会把 App Group 里的文件和补丁也删掉)。
    // 失败不阻断重置, 只记日志, 下次部署再试。
    do {
      try SupplementalDictionary.ensureFiles()
      try SupplementalDictionary.apply()
    } catch {
      Logger.statistics.error("RIME reset supplemental dictionary error \(error.localizedDescription)")
    }

    // 模糊音 (栖字按组 opt-in, 理由同 deployment): 重置清空了
    // 沙盒用户数据目录, 在 LayoutDictionary/T9SyllableInitials
    // 之后、同步到 App Group 之前按选中组把补丁打回来,
    // 否则同步会把 App Group 里的补丁也删掉。
    // 失败不阻断重置, 只记日志, 下次部署再试。
    do {
      try FuzzyPinyin.apply(groups: FuzzyPinyin.selectedGroups)
    } catch {
      Logger.statistics.error("RIME reset fuzzy pinyin patch error \(error.localizedDescription)")
    }

    // librime corrector 残留清理 (理由同 deployment): 恒剥旧块。
    do {
      try TypoCorrection.apply()
    } catch {
      Logger.statistics.error("RIME reset typo correction patch error \(error.localizedDescription)")
    }

    // 部署后将方案copy至AppGroup下供keyboard使用
    // (第 14 轮第 1 项: 重置是显式清空学习的操作, 传 includeUserDB: true
    // 保留“重置清空学习”的语义; deployment/syncRime 走默认 false。)
    try FileManager.syncSandboxSharedSupportDirectoryToAppGroup()
    try FileManager.syncSandboxUserDataDirectoryToAppGroup(includeUserDB: true)
  }

  var isRunning: Bool {
    Rime.shared.isRunning()
  }
}

// MARK: - RIME 引擎相关操作

public extension RimeContext {
  /// 设置用户输入方案 (有积压排队, 见 reset)
  func setupRimeInputSchema() {
    if enginePipeline.hasPendingWork,
       !enginePipeline.isExecutingMainPhase {
      enqueueEngineOperation(background: {}, main: { [weak self] in
        self?.setupRimeInputSchemaNow()
      })
      return
    }
    setupRimeInputSchemaNow()
  }

  private func setupRimeInputSchemaNow() {
    let schema: RimeSchema
    if let currentSchema = currentSchema {
      schema = currentSchema
    } else {
      guard let currentSchema = selectSchemas.first else {
        Logger.statistics.error("rime select schemas is empty.")
        return
      }
      schema = currentSchema
    }
    let handle = Rime.shared.setSchema(schema.schemaId)
    Logger.statistics.info("self.rimeEngine set schema: \(schema.schemaName), handle = \(handle)")
    // 切方案后重打英文标点 (方案加载重置 switch 选项, 见 asciiPunct)。
    applyAsciiPunctOption()
  }

  /// 切换最近一次输入方案 (有积压排队, 见 reset)
  @MainActor
  func switchLatestInputSchema() {
    performOrderedMainOperation { [weak self] in
      self?.switchLatestInputSchemaNow()
    }
  }

  @MainActor
  private func switchLatestInputSchemaNow() {
    let latestSchema: RimeSchema
    if let schema = self.latestSchema {
      latestSchema = schema
    } else {
      // 过滤掉当前输入方案，取第一个方案为上个方案
      let selectSchemas = selectSchemas.filter { $0.schemaId != self.currentSchema?.schemaId }
      guard selectSchemas.count > 0 else {
        Logger.statistics.error("rime select schemas count less than 1.")
        return
      }
      latestSchema = selectSchemas[0]
    }
    let handle = Rime.shared.setSchema(latestSchema.schemaId)
    Logger.statistics.info("self.rimeEngine set latest schema: \(latestSchema.schemaName), handle = \(handle)")
    // 切方案后重打英文标点 (方案加载重置 switch 选项, 见 asciiPunct)。
    applyAsciiPunctOption()
    if handle {
      self.latestSchema = self.currentSchema
      self.currentSchema = latestSchema
    }
    self.reset()
  }

  /// 触发 RIME 的 switcher (有积压排队, 见 reset)
  @MainActor
  func switcher() {
    performOrderedMainOperation { [weak self] in
      self?.switcherNow()
    }
  }

  @MainActor
  private func switcherNow() {
    guard !hotKeys.isEmpty else { return }
    let hotkey = hotKeys[0] // 取第一个
    let hotKeyCode = RimeContext.hotKeyCodeMapping[hotkey, default: XK_F4]
    let hotKeyModifier = RimeContext.hotKeyCodeModifiersMapping[hotkey, default: Int32(0)]
    Logger.statistics.info("rimeSwitcher hotkey = \(hotkey), hotkeyCode = \(hotKeyCode), modifier = \(hotKeyModifier)")
    _ = Rime.shared.inputKeyCode(hotKeyCode, modifier: hotKeyModifier)
    syncContext()
  }

  /// 根据索引选择候选字。有引擎积压时排到按键之后:
  /// 点选绑定点按当刻的候选身份 (id/文字/引擎下标),
  /// 执行时在新候选表里按身份找回才选, 找不到就丢弃
  /// 这次点选——绝不按旧显示下标选到另一个词。
  @MainActor
  func selectCandidate(index: Int) {
    // 一致性测试记录器钩子 3/9: 记点按当刻候选身份。
    if TestRecorder.shared.isEnabled {
      let tapped = (index >= 0 && index < suggestions.count)
        ? suggestions[index] : nil
      TestRecorder.shared.beginOp(
        ["type": "selectCandidate", "displayIndex": "\(index)",
         "rawIndex": "\(tapped?.index ?? -999)",
         "text": tapped?.text ?? ""],
        call: "selectCandidate", args: ["index": "\(index)"],
        context: self)
    }
    defer { TestRecorder.shared.endOp() }
    // 输入统计 (263): 点按当刻抓 shown 前 10 (排队执行
    // 后表已换, 见 statsPendingShownCandidates)。
    captureStatsShownCandidates()
    let tapped = (index >= 0 && index < suggestions.count)
      ? suggestions[index] : nil
    selectTappedCandidate(tapped, displayIndex: index,
                          tapInput: enginePipeline.appliedInputKeys)
  }

  /// 展开快照点选入口: 显示项可能已不在 suggestions
  /// (续抓/影子波次换表), 旧 didSelect 按文字找不到就
  /// 静默无反应。按身份找回走正常点选; 找不到且输入
  /// 未变时直上屏显示文字 (显示什么上屏什么)。
  @MainActor
  func selectDisplayedCandidate(
    _ candidate: CandidateSuggestion, displayedInput: String,
    displayedPublication: CandidatePublicationVersion? = nil
  ) {
    // 输入统计 (263): 展开快照点按当刻抓 shown 前 10
    // (展开表与主条同源, 主条前 10 即展示口径)。
    captureStatsShownCandidates()
    // 280 P0-3: displayedInput 与当前已应用输入
    // 不符时不许在新表里按 text+index 找回 (那是
    // 新 composition 的候选); id 找回恒安全 (同
    // 一发布对象)。不符走 selectTappedCandidate
    // 的 tapInput 校验直上屏/丢弃。
    // displayedInput 是 preedit 口径 (userInputKey/
    // expandedSnapshotInput), 与 appliedInputKeys
    // (fullKeys) 不同口径, 两边都认才不误判已变。
    // 280 补修 P0-3 读者: 展开快照捕获的发布
    // 版本与当前发布版本比对。composition 或
    // generation 已变说明快照属旧意图 (同串删后
    // 重打时 displayedInput 字符串可与新 preedit
    // 恰好相等, 只有版本能区分), 不许按 text
    // 找回, 走下方 displayedInput 校验路径。
    // displayedInput 为空保持旧放行口径。
    let publicationStale = displayedPublication.map {
      $0.compositionID
        != candidatePublicationVersion.compositionID
        || $0.generation
          != candidatePublicationVersion.generation
    } ?? false
    let inputUnchanged = displayedInput.isEmpty
      || (!publicationStale
        && (displayedInput == userInputKey
          || displayedInput
            == enginePipeline.appliedInputKeys))
    if let current = suggestions.firstIndex(
      where: { $0.id == candidate.id })
      ?? (inputUnchanged
        ? suggestions.firstIndex(
          where: { $0.text == candidate.text
            && $0.index == candidate.index
            && $0.subtitle == candidate.subtitle })
        : nil) {
      selectCandidate(index: current)
      return
    }
    // tapInput 须与直上屏守卫同口径 (fullKeys):
    // 输入未变时传 appliedInputKeys, 旧实现传
    // preedit 使守卫恒假、展开点选找回失败即丢弃。
    selectTappedCandidate(
      candidate, displayIndex: -1,
      tapInput: inputUnchanged
        ? enginePipeline.appliedInputKeys : displayedInput)
  }

  @MainActor
  private func selectTappedCandidate(
    _ tapped: CandidateSuggestion?, displayIndex index: Int,
    tapInput: String
  ) {
    let tapStart = ProcessInfo.processInfo.systemUptime
    // 280 补修 P0-3: 点按当刻捕获发布版本 (bump
    // 前), 排队执行时与当前发布版本比对决定
    // text 找回是否合法 (见 publicationAllows
    // TextRecovery)。
    let tapPublication = candidatePublicationVersion
    // 278 P0: 点选意图单点 bump (selectCandidate/
    // selectDisplayedCandidate 都经此), 入队前
    // 作废上一输入的单波段。
    beginInputIntent()
    // 281: 点选后影子走统一 idle 延迟 (见
    // scheduleShadowWaves), 连锁点选不被影子挡。
    if enginePipeline.hasPendingWork,
       !enginePipeline.isExecutingMainPhase {
      // 263 点选优先: 取消停顿预取, 影子/纠错见
      // urgent 标志整单跳过/中途放弃, 点选只等按键
      // 排水, 不等预取补满 (220ms 防抖+300ms 预算)。
      expandedPrefetchWorkItem?.cancel()
      expandedPrefetchWorkItem = nil
      // 268: 作废在飞影子/纠错的合并代数。它们排在
      // 点选前面时旧实现先合并重排前排、点选再按 id
      // 找回 (找回失败走直上屏/丢弃); 作废后前排在
      // 点选落定前不动, 后台段本身仍串行跑完 (引擎
      // 独占不可抢占), 省的是合并波与错位风险。分段
      // 选词续组字时下一 syncContext 会重新调度。
      partialWordGeneration += 1
      enginePipeline.setPartialGeneration(partialWordGeneration)
      fullParseGeneration += 1
      enginePipeline.setFullParseGeneration(fullParseGeneration)
      toleranceGeneration += 1
      enginePipeline.setToleranceGeneration(toleranceGeneration)
      enginePipeline.beginUrgentSelection()
      enqueueEngineOperation(background: {}, main: { [weak self] in
        guard let self else {
          EnginePipelineState.shared.endUrgentSelection()
          return
        }
        // 277: queueMs 口径修正——旧实现把点按到执行完
        // 的全程记成 queueMs (与 ms 同值), 排队/执行
        // 分不开, 上屏卡定位被误导。现 queueMs = 点按
        // 到主段开始, ms = 点按到执行完。
        let tapExecStart = ProcessInfo.processInfo.systemUptime
        defer {
          self.enginePipeline.endUrgentSelection()
          TypingDiagnostics.noteCandidateTap(
            ms: (ProcessInfo.processInfo.systemUptime
              - tapStart) * 1000,
            queueMs: (tapExecStart - tapStart) * 1000)
        }
        guard let tapped else {
          self.selectCandidateNow(index: index)
          return
        }
        if let current = self.suggestions.firstIndex(
          where: { $0.id == tapped.id }) {
          self.selectCandidateNow(index: current)
        } else if Self.publicationAllowsTextRecovery(
                    tap: tapPublication,
                    current: self.candidatePublicationVersion,
                    tapInput: tapInput,
                    appliedInput:
                      self.enginePipeline.appliedInputKeys),
                  let current = self.suggestions.firstIndex(
                    where: { $0.text == tapped.text
                      && $0.index == tapped.index
                      && $0.subtitle == tapped.subtitle }) {
          // 280 P0-3: 排队找回须 text+index+subtitle
          // 三者全等, 同文异读不误认; 发布版本已
          // 属新 composition 或输入已变时不找回,
          // 落到下方 tapInput 直上屏校验/丢弃。
          self.selectCandidateNow(index: current)
        } else if tapped.index >= 0,
                  self.externalSuggestionsKind == .none,
                  !tapInput.isEmpty,
                  self.enginePipeline.appliedInputKeys == tapInput {
          // 输入没变只是波次换表把点选项挤出表: 直上屏
          // 显示文字, 不再静默丢弃 (点候选没反应)。
          TypingDiagnostics.noteCandidateTapDirectCommit()
          self.selectionCommittedPrefix = self.committedPrefixText()
          self.directCommitDisplayedCandidate(
            tapped, rank: index >= 0 ? index + 1 : nil)
        } else {
          TypingDiagnostics.noteCandidateTapDropped()
          Logger.statistics.info("selectCandidate dropped: tapped candidate '\(tapped.text)' no longer in list after engine queue drained")
        }
      })
      return
    }
    if let tapped, index < 0 {
      // 展开快照项且无积压: 表里没有、输入未变才直上屏。
      if tapped.index >= 0, externalSuggestionsKind == .none,
         !tapInput.isEmpty,
         enginePipeline.appliedInputKeys == tapInput {
        TypingDiagnostics.noteCandidateTapDirectCommit()
        selectionCommittedPrefix = committedPrefixText()
        directCommitDisplayedCandidate(tapped, rank: nil)
      } else {
        TypingDiagnostics.noteCandidateTapDropped()
      }
    } else {
      selectCandidateNow(index: index)
    }
    TypingDiagnostics.noteCandidateTap(
      ms: (ProcessInfo.processInfo.systemUptime - tapStart) * 1000,
      queueMs: 0)
  }

  @MainActor
  private func selectCandidateNow(index: Int) {
    selectionCommittedPrefix = committedPrefixText()
    // 输入统计段名次只认本次点选, 先清掉上次残留。
    statsPendingSegmentRank = nil
    // 外部建议 (第 15 轮: 联想词 / 英文纠错) 不在引擎菜单里, 不能按引擎
    // 下标选: 联想词点选 = 原文上屏 + 链到下一句; 英文纠错点选 = 回调给
    // VC 换词。必须在算 engineIndexForDisplayIndex 之前先分支——外部项
    // 的 index 是 -1, 拿去选引擎是错的。
    if externalSuggestionsKind != .none {
      guard index >= 0, index < suggestions.count else { return }
      let text = suggestions[index].text
      let isAutocomplete = suggestions[index].isAutocomplete
      let kind = externalSuggestionsKind
      clearExternalSuggestions()
      if kind == .association {
        // 输入统计: 联想点选记命中, 名次是它在联想列表里的位置。
        recordStatsEvent(
          word: text, code: "", pinyin: nil, rank: index + 1,
          source: "association", predictionHit: true)
        // 点选联想 = 确认这条接续: 强化对子计数 (以前只上屏
        // 不记, 联想越用越弱、最后掉出展示), 再链到下一句。
        if let prev = previousCommitText, prev != text {
          AssociationStore.recordLearnedPair(previous: prev, next: text)
        }
        // 270 记录入口补齐: 联想点选此前不学 ContextFreq
        // (被帮到的选择不强化)。名次=联想列表位置, 首位
        // 低权重、非首位全权重, 与候选点选同剂量口径。
        if UserDefaults.hamster.smartCandidateRankingEnabled {
          ContextFreqStore.shared.learn(
            commitText: text, rank: index + 1,
            previousText: previousCommitText)
        }
        previousCommitText = text
        previousCommitAt = Date()
        onApplyAssociationText?(text)
        showAssociationSuggestions(afterCommit: text)
      } else if kind == .englishCorrection {
        onApplyEnglishCorrection?(AutocompleteSuggestion(text: text, isAutocomplete: isAutocomplete))
      }
      return
    }
    // Emoji 联想 (index == -2, 不在引擎菜单里): 点选只上屏
    // emoji 本身并清组字 (2026-12-26 用户决定, 原「首选 +
    // emoji」改掉: 显示什么上屏什么), 不经引擎 commit (不进
    // userdb 学习, 与常用语补全点选同理)。组字里已有选定
    // 前段时, 前段是用户已选文字、还没进文档, 必须前置一起
    // 上屏, reset 不能吞掉; 剩余段首选词不带。只能点选
    // 触发, 空格/顶字走 firstEngineSuggestion 不碰它。
    if index >= 0, index < suggestions.count, suggestions[index].index == -2 {
      let emoji = suggestions[index].text
      // 输入统计: emoji 上屏不进名次统计 (rank=nil); word 只记
      // emoji 本身 (无汉字被 shouldRecord 过滤, 不产生事件),
      // 不拿未上屏的首选词冒充选词污染词频统计。
      recordStatsEvent(
        word: emoji, code: Rime.shared.getInputKeys(), pinyin: nil,
        rank: nil, source: "emoji")
      let prefix = selectionCommittedPrefix
      let finalText = prefix + emoji
      selectionCommittedPrefix = ""
      reset()
      // 联想链上一段只认中文段: 有前段记前段, 纯 emoji 不含
      // 汉字, recordLearnedPair/sessionRecency/ContextFreq
      // 守卫自然不学, 不把「前段 + emoji」拼成联想 key 污染。
      previousCommitText = prefix.isEmpty ? emoji : prefix
      previousCommitAt = Date()
      onApplyAssociationText?(finalText)
      return
    }
    // 分段短词候选 (index == -4, 不在当前引擎菜单里):
    // 引擎输入换成已选定段+前两音节前缀, 按前缀菜单
    // 下标选短词, 尾巴按键按序入队后台重敲 (主线程
    // 逐键重翻译整句会堵帧), 学习/统计在尾巴排空后
    // 按段码记。登记丢失 (陈旧显示) 只同步不乱选。
    if index >= 0, index < suggestions.count,
       suggestions[index].index == -4 {
      let suggestion = suggestions[index]
      guard let replay = partialWordSelections[suggestion.id] else {
        syncContext()
        return
      }
      let rank = index + 1
      pendingSelectionRank = max(pendingSelectionRank ?? rank, rank)
      statsPendingSegmentRank = rank
      let segment: (text: String, subtitle: String?, remainingBefore: String, previousText: String?) =
        (text: suggestion.text, subtitle: suggestion.subtitle,
         remainingBefore: sidebarRemainder().remainingKeys,
         previousText: freshPreviousCommitText())
      pendingSegmentSelection = segment
      isShowingPrefixCandidates = false
      prefixCandidateInput = ""
      prefixCandidateTail = ""
      prefixCandidateFullInput = ""
      partialWordSelections = [:]
      partialWordGeneration += 1
      enginePipeline.setPartialGeneration(partialWordGeneration)
      let currentFull = Rime.shared.getInputKeys()
      guard Rime.shared.replaceInputKeys(
        replay.prefixFullInput, startPos: 0, count: currentFull.count)
      else {
        pendingSegmentSelection = nil
        syncContext()
        return
      }
      syncContext()
      pendingCommitCode = Rime.shared.getInputKeys()
      lastCommit = nil
      selectCandidatePinyin = nil
      pendingSegmentSelection = segment
      // 验证门: 前缀菜单里核对显示文字, 找不到绝不按
      // 回放下标乱选 (旧 fallback 正是选错词的来源),
      // 改直上屏显示短词 + 尾巴重敲, 上屏文字恒等于
      // 用户点选的文字。
      let claimed = suggestions.first {
        $0.index >= 0 && $0.text == suggestion.text
      }?.index ?? replay.engineIndex
      switch Self.resolveSelectGate(
        displayedText: suggestion.text, claimedIndex: claimed,
        engineMenuTexts: engineMenuTextsForGate(
          displayedText: suggestion.text, claimedIndex: claimed),
        isFullCoverage: true) {
      case .selectEngineIndex(let engineIndex):
        let selected = Rime.shared.selectCandidate(index: engineIndex)
        syncContext()
        commitFinishedCompositionIfNeeded()
        flushSelectionPrefixIfCommitDroppedIt()
        enqueueTailKeysAndRecordSegment(
          tailKeys: replay.tailKeys,
          segment: selected ? segment : nil)
      case .directCommitDisplayed, .abortAndRefresh:
        directCommitDisplayedCandidate(
          suggestion, rank: rank, recordLearning: false)
        enqueueTailKeysAndRecordSegment(
          tailKeys: replay.tailKeys, segment: segment)
      }
      return
    }
    // 九键容错候选 (index == -3, 不在当前引擎菜单里): 把引擎
    // 输入换成变体码, 再按变体菜单下标选词 (前缀候选同款
    // 回放); 学习/统计记在正确码上。回放登记丢失 (陈旧显示)
    // 时只同步恢复, 不乱选。
    if index >= 0, index < suggestions.count,
       suggestions[index].index == -3 {
      let suggestion = suggestions[index]
      guard let replay = toleranceSelections[suggestion.id] else {
        syncContext()
        return
      }
      TypingDiagnostics.noteToleranceHit()
      let segment: (text: String, subtitle: String?, remainingBefore: String, previousText: String?) =
        (text: suggestion.text, subtitle: suggestion.subtitle,
         remainingBefore: replay.variantRemaining,
         previousText: freshPreviousCommitText())
      pendingSegmentSelection = segment
      isShowingPrefixCandidates = false
      prefixCandidateInput = ""
      prefixCandidateTail = ""
      prefixCandidateFullInput = ""
      toleranceSelections = [:]
      let currentFull = Rime.shared.getInputKeys()
      guard Rime.shared.replaceInputKeys(
        replay.variantFullInput, startPos: 0, count: currentFull.count)
      else {
        pendingSegmentSelection = nil
        syncContext()
        return
      }
      syncContext()
      pendingCommitCode = Rime.shared.getInputKeys()
      lastCommit = nil
      selectCandidatePinyin = nil
      pendingSegmentSelection = segment
      // 验证门: 变体菜单可能与影子查询时不同序/不同
      // 分段, 按文字核对当前菜单; 找不到绝不按回放
      // 下标乱选, 直上屏用户点选的显示文字。
      let claimed = suggestions.first {
        $0.index >= 0 && $0.text == suggestion.text
      }?.index ?? replay.engineIndex
      switch Self.resolveSelectGate(
        displayedText: suggestion.text, claimedIndex: claimed,
        engineMenuTexts: engineMenuTextsForGate(
          displayedText: suggestion.text, claimedIndex: claimed),
        isFullCoverage: true) {
      case .selectEngineIndex(let engineIndex):
        let selected = Rime.shared.selectCandidate(index: engineIndex)
        syncContext()
        commitFinishedCompositionIfNeeded()
        flushSelectionPrefixIfCommitDroppedIt()
        if selected {
          recordSegmentSelection(segment)
        }
        pendingSegmentSelection = nil
      case .directCommitDisplayed, .abortAndRefresh:
        pendingSegmentSelection = nil
        directCommitDisplayedCandidate(suggestion, rank: index + 1)
      }
      return
    }
    // 记选中名次 (上下文学习闸①): 显示序里引擎候选的序位
    // (常用语补全/emoji 不占名次)。分段选词保留最差名次。
    if index >= 0, index < suggestions.count, suggestions[index].index >= 0 {
      let rank = suggestions[..<index].filter { $0.index >= 0 }.count + 1
      pendingSelectionRank = max(pendingSelectionRank ?? rank, rank)
      statsPendingSegmentRank = rank
    }
    // 常用语补全 (index == -1, 不在引擎菜单里): 不能按引擎下标选。
    // 先清状态 (reset 会清掉组字/候选/补全记录), 再回调给 VC 写文档
    // (中文: 清 marked 再插整条短语; 英文/数字: 先删已输入的前缀再插)。
    // 只能点选触发; 空格/符号/emoji 顶字与首选快捷指令走
    // firstEngineSuggestion / displayIndexOfEngineCandidate, 不进这里。
    if index >= 0, index < suggestions.count,
       suggestions[index].index == -1, let completion = phraseCompletion {
      let phrase = completion.phrase
      let deleteCount = completion.deletePrefixCount
      let typedInput = phraseCompletionInput
      // 输入统计: 常用语上屏不进名次统计 (rank=nil)。
      recordStatsEvent(
        word: phrase, code: typedInput, pinyin: nil, rank: nil, source: "phrase")
      // 组字里已有选定前段时整条短语只覆盖剩余段, 前段
      // 必须前置一起上屏, reset 不能把它吞掉。
      let prefix = selectionCommittedPrefix
      let finalPhrase = (!prefix.isEmpty && deleteCount == 0
        && !phrase.hasPrefix(prefix)) ? prefix + phrase : phrase
      selectionCommittedPrefix = ""
      reset()
      // 常用语上屏也接联想链: 下一段与它成对学习, 并立刻
      // 给它的下文联想 (与普通提交同一待遇)。
      if let prev = previousCommitText, prev != phrase {
        AssociationStore.recordLearnedPair(previous: prev, next: phrase)
      }
      // 270 记录入口补齐: 常用语点选此前不学 ContextFreq。
      // rank=1 低权重 (补全是展示首选, 防自我强化);
      // journal 不记 (typedInput 是前缀码, 记了会污染
      // 同码提权匹配)。
      if UserDefaults.hamster.smartCandidateRankingEnabled {
        ContextFreqStore.shared.learn(
          commitText: phrase, rank: 1,
          previousText: previousCommitText)
      }
      previousCommitText = finalPhrase
      previousCommitAt = Date()
      onApplyPhraseCompletion?(finalPhrase, deleteCount, typedInput)
      showAssociationSuggestions(afterCommit: phrase)
      return
    }
    // 候选栏可能因置顶重排过显示顺序: 显示下标 -> 引擎下标 (见
    // applyPinnedCandidates; 未置顶时两者相同)。必须在序幕前算好,
    // 序幕会刷新 suggestions。
    let engineIndex = engineIndexForDisplayIndex(index)
    // 分段记录账本 (build-109): 选词前记下候选文字/注释/剩余
    // 输入/上一段, 选成功后逐段进记忆词日志 + 联想对子。
    // 前缀模式下剩余输入就是前缀码本身。
    let segment: (text: String, subtitle: String?, remainingBefore: String, previousText: String?)? =
      (index >= 0 && index < suggestions.count && suggestions[index].index >= 0)
        ? (text: suggestions[index].text,
           subtitle: suggestions[index].subtitle,
           remainingBefore: isShowingPrefixCandidates ? prefixCandidateInput : sidebarRemainder().remainingKeys,
           previousText: freshPreviousCommitText())
        : nil
    pendingSegmentSelection = segment
    // 刚提交的归属: 选词前快照输入码并清掉旧的 lastCommit (新操作开始)。
    // 前缀模式下快照的是前缀码 (序幕换回前缀之后, 见下)。
    if !isShowingPrefixCandidates {
      pendingCommitCode = Rime.shared.getInputKeys()
      lastCommit = nil
      // (2026-11-24 边栏 jin 重现) 之前边栏点选留下的记录, 其坐标是提交前
      // 的全量输入里的; 部分提交后引擎输入变了, 旧记录会被退格路径和边栏
      // 点选的 fallback 误读, 选词时就清掉。整句提交走 reset() 本来就会清。
      selectCandidatePinyin = nil
    }
    // 前缀候选模式: 屏幕上显示的是最长合法前缀的候选, 引擎里却是完整输入
    // (菜单为空)。先把引擎换回前缀, 选词上屏, 再把尾巴数字重新敲回去当新输入
    // (微信行为: 选了前缀词, 剩下的数字继续拼)。
    if isShowingPrefixCandidates {
      let prefix = prefixCandidateInput
      let tail = prefixCandidateTail
      let fullLength = prefixCandidateFullInput.count
      isShowingPrefixCandidates = false
      prefixCandidateInput = ""
      prefixCandidateTail = ""
      prefixCandidateFullInput = ""
      guard Rime.shared.replaceInputKeys(prefix, startPos: 0, count: fullLength) else {
        // 换不回去就照常同步一次: syncContext 会重新算前缀候选并恢复状态,
        // 显示不变, 只是这次选词没生效。
        pendingSegmentSelection = nil
        syncContext()
        return
      }
      syncContext()
      pendingCommitCode = Rime.shared.getInputKeys()
      lastCommit = nil
      // 同上: 清掉提交前的边栏点选记录 (见 selectCandidate 开头)。
      selectCandidatePinyin = nil
      // syncContext 刚刷新过 suggestions, 但 pendingSegmentSelection
      // 还在 (reset 才清); 提交分支靠它防重复记, 这里补回保险。
      pendingSegmentSelection = segment
      // 验证门: 换回前缀后菜单可能重新分段, 显示文字
      // 在菜单里核对不到就直上屏显示词 + 尾巴重敲,
      // 绝不按旧下标选到另一个词。
      if let segment {
        let gate = Self.resolveSelectGate(
          displayedText: segment.text, claimedIndex: engineIndex,
          engineMenuTexts: engineMenuTextsForGate(
            displayedText: segment.text, claimedIndex: engineIndex),
          isFullCoverage: true)
        if case .selectEngineIndex = gate {
          // 落到下面正常选词 (下标已核对/修正)。
          let verifiedIndex: Int
          if case .selectEngineIndex(let found) = gate {
            verifiedIndex = found
          } else {
            verifiedIndex = engineIndex
          }
          let selected = Rime.shared.selectCandidate(index: verifiedIndex)
          syncContext()
          commitFinishedCompositionIfNeeded()
          flushSelectionPrefixIfCommitDroppedIt()
          enqueueTailKeysAndRecordSegment(
            tailKeys: tail, segment: selected ? segment : nil)
          return
        }
        let displayed = CandidateSuggestion(
          index: engineIndex, label: "", text: segment.text,
          subtitle: segment.subtitle)
        directCommitDisplayedCandidate(
          displayed, rank: index + 1, recordLearning: false)
        enqueueTailKeysAndRecordSegment(
          tailKeys: tail, segment: segment)
        return
      }
      let selected = Rime.shared.selectCandidate(index: engineIndex)
      syncContext()
      // (Round 20) 不自动提交的方案下前缀选词只关闭段不提交:
      // 先兜底提交前缀 (与 express_editor 的自动提交等价, 提交
      // 历史记下前缀, 后面尾巴组字才有上文、整句才学得回来),
      // 再敲尾巴。自动提交的方案下这是无操作。
      commitFinishedCompositionIfNeeded()
      flushSelectionPrefixIfCommitDroppedIt()
      // 尾巴入队后台重敲 (与短词点选同款), 不在主
      // 线程逐键重翻译; 段学习在尾巴排空后记。
      enqueueTailKeysAndRecordSegment(
        tailKeys: tail, segment: selected ? segment : nil)
      return
    }
    // 277 长句上屏: 普通引擎候选且全码 >=12 时, 验证
    // 门抓取 + 引擎 select (剩余长句重译) + 快照抓取
    // 移到 urgent op 后台段, 主线程只应用快照
    // (syncContext 重排) 与记账。旧实现三段全在主线程
    // 同步跑, commitMs 诊断只覆盖提交分支 1.23ms,
    // 门抓取/select/抓取不在任何分段内, 长句越长越卡
    // 且统计看不见。顺序不变: 本 op 在串行队列中排在
    // 已积压按键之后、后续按键/点选之前; urgent 标志
    // 挡 droppable 影子插队。短组字保持同步 (零延迟)。
    if pendingCommitCode.count >= 12,
       index >= 0, index < suggestions.count,
       suggestions[index].index >= 0 {
      let displayed = suggestions[index]
      let fullCoverage = isFullCoverageDisplayed(displayed)
      let rank = index + 1
      final class SelectBox {
        var gate: SelectGateAction?
        var selected = false
        var snapshot: EngineSnapshot?
      }
      let box = SelectBox()
      enginePipeline.beginUrgentSelection()
      enqueueEngineOperation(background: { [weak self] in
        guard let self else { return }
        let gate = Self.resolveSelectGate(
          displayedText: displayed.text,
          claimedIndex: engineIndex,
          engineMenuTexts: self.engineMenuTextsForGate(
            displayedText: displayed.text,
            claimedIndex: engineIndex),
          isFullCoverage: fullCoverage)
        box.gate = gate
        if case .selectEngineIndex(let found) = gate {
          box.selected =
            Rime.shared.selectCandidate(index: found)
          box.snapshot = self.captureEngineSnapshot()
        }
      }, main: { [weak self] in
        guard let self else {
          EnginePipelineState.shared.endUrgentSelection()
          return
        }
        defer { self.enginePipeline.endUrgentSelection() }
        switch box.gate {
        case .selectEngineIndex:
          if let snapshot = box.snapshot {
            self.syncContext(snapshot: snapshot)
          } else {
            self.syncContext()
          }
          self.commitFinishedCompositionIfNeeded()
          self.flushSelectionPrefixIfCommitDroppedIt()
          if box.selected, let segment {
            self.recordSegmentSelection(segment)
          }
          self.pendingSegmentSelection = nil
        case .directCommitDisplayed:
          self.pendingSegmentSelection = nil
          self.directCommitDisplayedCandidate(
            displayed, rank: rank)
        case .abortAndRefresh, nil:
          self.pendingSegmentSelection = nil
          Logger.statistics.info("select gate: displayed '\(displayed.text)' not in engine menu, abort tap and refresh")
          self.syncContext()
        }
      })
      return
    }
    // 验证门 (普通引擎候选): 显示文字与当前菜单核对
    // 后才按下标选; 菜单已换分段时按文字找真实下标,
    // 找不到则全覆盖直上屏显示文字、部分候选中止刷新,
    // 任何情况不选到用户没点过的词。
    var verifiedEngineIndex = engineIndex
    if index >= 0, index < suggestions.count,
       suggestions[index].index >= 0 {
      let displayed = suggestions[index]
      switch Self.resolveSelectGate(
        displayedText: displayed.text, claimedIndex: engineIndex,
        engineMenuTexts: engineMenuTextsForGate(
          displayedText: displayed.text, claimedIndex: engineIndex),
        isFullCoverage: isFullCoverageDisplayed(displayed)) {
      case .selectEngineIndex(let found):
        verifiedEngineIndex = found
      case .directCommitDisplayed:
        pendingSegmentSelection = nil
        directCommitDisplayedCandidate(displayed, rank: index + 1)
        return
      case .abortAndRefresh:
        pendingSegmentSelection = nil
        Logger.statistics.info("select gate: displayed '\(displayed.text)' not in engine menu, abort tap and refresh")
        syncContext()
        return
      }
    }
    let selected = Rime.shared.selectCandidate(index: verifiedEngineIndex)
    syncContext()
    // (Round 20) 组字已全部选定但引擎未自动提交时兜底提交,
    // 让用户词典学到整句 (自动提交的方案下恒为无操作)。
    commitFinishedCompositionIfNeeded()
    flushSelectionPrefixIfCommitDroppedIt()
    if selected, let segment {
      recordSegmentSelection(segment)
    }
    pendingSegmentSelection = nil
  }

  /// 联想链的上一段 (过期返回 nil 并断链): 2 分钟内接续才
  /// 算同一串话。空提交/标点不主动断链, 靠时效收口。
  @MainActor
  func freshPreviousCommitText() -> String? {
    guard let previousCommitText else { return nil }
    if let previousCommitAt, Date().timeIntervalSince(previousCommitAt) > 120 {
      self.previousCommitText = nil
      self.previousCommitAt = nil
      return nil
    }
    return previousCommitText
  }

  /// 上下文重排前文窗口 (262): 累积窗口 + 同 120s 时效。
  @MainActor
  func freshRecentContextText() -> String {
    guard freshPreviousCommitText() != nil else { return "" }
    return recentContextText
  }

  /// 逐段记一次点选 (build-109 记忆词/联想根因修复):
  /// 段词进记忆词日志 (带段码与拼音), 与上一段成联想对子,
  /// 并把上一段推进到本段。整段提交分支已靠
  /// pendingSegmentSelection 跳过整段重记, 这里是段词的
  /// 唯一记录点 (空格整段上屏不走这里, 走提交分支)。
  @MainActor
  func recordSegmentSelection(
    _ segment: (text: String, subtitle: String?, remainingBefore: String, previousText: String?)
  ) {
    invalidateFullParseShadowCache()
    let composing = Rime.shared.status().isComposing
    let remainingAfter = composing ? sidebarRemainder().remainingKeys : ""
    let pinyin = validatedSegmentPinyin(subtitle: segment.subtitle, text: segment.text)
    let code = segmentCode(
      pinyin: pinyin,
      remainingBefore: segment.remainingBefore,
      remainingAfter: remainingAfter)
    if !code.isEmpty {
      LearnedWordJournal.record(word: segment.text, code: code, pinyin: pinyin)
    }
    // 输入统计: 每段选词一条事件, 名次是本段点选时的显示名次。
    // consumedCode 是本段实际消耗的输入 (选词前后剩余差分),
    // 供首音节只读声母检测——段码 code 按注释拼音反推恒为
    // 全拼, 拿它检测永远检不出。差分不成立 (剩余不是后缀)
    // 时传空串禁用检测, 不拿反推码冒充。
    let consumedCode: String
    if remainingAfter.isEmpty {
      consumedCode = segment.remainingBefore
    } else if segment.remainingBefore.hasSuffix(remainingAfter),
              segment.remainingBefore.count > remainingAfter.count {
      consumedCode = String(
        segment.remainingBefore.dropLast(remainingAfter.count))
    } else {
      consumedCode = ""
    }
    recordStatsEvent(
      word: segment.text, code: code, pinyin: pinyin,
      rank: statsPendingSegmentRank, source: "candidate",
      consumedCode: consumedCode)
    let segmentRank = statsPendingSegmentRank
    statsPendingSegmentRank = nil
    if let prev = segment.previousText, prev != segment.text {
      AssociationStore.recordLearnedPair(previous: prev, next: segment.text)
    }
    // 上下文学习分段也学 (以前只整段提交学, 日常分段选词
    // 对子恒少/为 0); 名次用本段点选名次, 首选低权重。
    if UserDefaults.hamster.smartCandidateRankingEnabled {
      ContextFreqStore.shared.learn(
        commitText: segment.text,
        rank: segmentRank ?? 1,
        previousText: segment.previousText)
    }
    previousCommitText = segment.text
    previousCommitAt = Date()
    if composing {
      recordedSegmentsThisComposition.append((code: code, text: segment.text))
    } else {
      // 本段收尾了整段提交: 账本转 lastCommitSegments 供
      // 退格撤销逐段回滚, 本次组字账本清掉。提交分支已把
      // 先前段转存进 lastCommitSegments (reset 清了原账本),
      // 只在它与末段正好拼成本次 commit 时才接上, 防陈旧账本。
      let priorSegments = recordedSegmentsThisComposition.isEmpty
        && (lastCommitSegments.map { $0.text }.joined() + segment.text
            == LearnedWordJournal.cleanedWord(lastCommit?.text ?? ""))
        ? lastCommitSegments
        : recordedSegmentsThisComposition
      lastCommitSegments = priorSegments + [(code: code, text: segment.text)]
      recordedSegmentsThisComposition = []
    }
  }

  /// 候选注释里的拼音是否可信: 音节数与词字数一致且每个
  /// 音节都在拼音表里 (九宫格注释是拼音; 26 键注释可能是
  /// 声调/释义, 校验不过返回 nil, 段码走输入码差分)。
  @MainActor
  private func validatedSegmentPinyin(subtitle: String?, text: String) -> String? {
    guard let subtitle,
          let pinyin = PersonalDictionaryStore.normalizedPinyin(subtitle) else { return nil }
    let syllables = pinyin.split(separator: " ")
    guard syllables.count == text.count,
          syllables.allSatisfy({ pinyinToT9Mapping[String($0)] != nil }) else { return nil }
    return pinyin
  }

  /// 段词的原始输入码: 有可信拼音时按当前方案取字母码/
  /// 九键数字码 (与记忆词页 rawCodes 同口径, 置顶匹配得上);
  /// 没有时用选词前后剩余输入的差分 (剩余段被本段吃掉的
  /// 前缀); 差分不成立就用选词前剩余输入整段。
  @MainActor
  private func segmentCode(pinyin: String?, remainingBefore: String, remainingAfter: String) -> String {
    if let pinyin {
      let codes = PersonalDictionaryStore.rawCodes(pinyin: pinyin)
      if currentSchema?.schemaId == "t9", codes.count > 1 {
        return codes[1]
      }
      return codes.first ?? ""
    }
    if !remainingAfter.isEmpty, remainingBefore.hasSuffix(remainingAfter),
       remainingBefore.count > remainingAfter.count {
      return String(remainingBefore.dropLast(remainingAfter.count))
    }
    return remainingBefore
  }

  /// 标点/语音顶字上屏的直接提交记录 (VC insertSymbol /
  /// commitVoiceText 绕过引擎 commit 直接插首选/预览时调):
  /// 以前这条路不记记忆词、不学联想、不接链。code 用当前
  /// 剩余输入, 词面/拼音取首选候选; 没有候选时只接链。
  @MainActor
  public func recordDirectCommit(text: String) {
    let cleaned = LearnedWordJournal.cleanedWord(text)
    guard !cleaned.isEmpty else { return }
    let first = firstEngineSuggestion
    let pinyin = validatedSegmentPinyin(subtitle: first?.subtitle, text: cleaned)
    let remainingBefore = sidebarRemainder().remainingKeys
    let code = segmentCode(
      pinyin: pinyin,
      remainingBefore: remainingBefore,
      remainingAfter: "")
    if !code.isEmpty {
      LearnedWordJournal.record(word: cleaned, code: code, pinyin: pinyin)
    }
    if let prev = freshPreviousCommitText(), prev != cleaned {
      AssociationStore.recordLearnedPair(previous: prev, next: cleaned)
    }
    // 270 记录入口补齐: 标点/语音顶字此前不学
    // ContextFreq。顶的是首选, rank=1 低权重。
    if UserDefaults.hamster.smartCandidateRankingEnabled {
      ContextFreqStore.shared.learn(
        commitText: cleaned, rank: 1,
        previousText: freshPreviousCommitText())
    }
    previousCommitText = cleaned
    previousCommitAt = Date()
    recordedSegmentsThisComposition = []
    lastCommitSegments = code.isEmpty ? [] : [(code: code, text: cleaned)]
    // 输入统计: 顶字上屏的是首选, 名次记 1。consumedCode
    // 同分段选词: 实际剩余输入, 供首音节只读声母检测。
    recordStatsEvent(
      word: cleaned, code: code, pinyin: pinyin, rank: 1, source: "direct",
      consumedCode: remainingBefore)
  }

  // MARK: - 输入统计记录 (本地 only, 口径见 InputStatisticsStore)

  /// 输入统计 (263): 点按当刻抓显示序前 10 名候选。
  /// 引擎候选含分段短词 (-4)/容错 (-3) 候选 (它们占
  /// 显示名次), 常用语 (-1)/emoji (-2) 不入列; 联想
  /// 列表整表即展示。只抓文字不抓注释, 每键零开销,
  /// 只在点选时跑一次 prefix(10)。
  @MainActor
  private func captureStatsShownCandidates() {
    if externalSuggestionsKind == .association {
      statsPendingShownCandidates =
        Array(suggestions.prefix(10).map { $0.text })
      return
    }
    guard externalSuggestionsKind == .none else {
      statsPendingShownCandidates = nil
      return
    }
    let shown = suggestions
      .filter { $0.index >= 0 || $0.index == -3 || $0.index == -4 }
      .prefix(10)
      .map { $0.text }
    statsPendingShownCandidates = shown.isEmpty ? nil : Array(shown)
  }

  /// 输入统计 (263): 新组字首键清掉上一组字取消后残留
  /// 的退格/重打/锁拼音/shown 计数 (与 statsPageFlips
  /// 同为消费清零, 但取消组字没有事件消费, 不清会串到
  /// 下一组字头上)。组字为空且不在联想展示时才清:
  /// 分段选词后剩余段非空不清, 联想点选不经按键不清
  /// retypedAfterCorrection 的消费机会。
  @MainActor
  private func clearStaleStatsCompositionIfFresh() {
    guard externalSuggestionsKind == .none,
          enginePipeline.appliedInputKeys.isEmpty,
          suggestions.isEmpty else { return }
    statsCompositionBackspaces = 0
    statsRetypedInComposition = false
    statsLockedSyllables = []
    statsPendingShownCandidates = nil
  }

  /// 记一条输入统计事件并消费本次组字的翻页数与联想展示
  /// 标记。开关关时 store 直接丢弃, 这里仍消费标记免得
  /// 开关重开后把旧标记算到新事件头上。
  @MainActor
  func recordStatsEvent(
    word: String, code: String, pinyin: String?, rank: Int?, source: String,
    predictionHit: Bool = false, consumedCode: String? = nil
  ) {
    // 坏候选标记定稿: 从标记的组字选词上屏 (分段点选/
    // 整段/顶字) 补 chosen; 常用语/emoji/联想上屏说明
    // 这次组字被别的路收尾, 记 cancelled。放在
    // shouldRecord 守卫之前: 选中英文候选也算选中。
    // 标记不受统计开关控制, 这里也不看开关。
    if pendingFlaggedCandidate != nil {
      if source == "candidate" || source == "whole" || source == "direct" {
        let cleaned = LearnedWordJournal.cleanedWord(word)
        resolvePendingFlaggedCandidate(
          chosenWord: cleaned.isEmpty ? word : cleaned,
          chosenRank: rank, cancelled: false)
      } else {
        resolvePendingFlaggedCandidate(chosenWord: nil, chosenRank: nil, cancelled: true)
      }
    }
    let pageFlips = statsPageFlipsThisComposition
    statsPageFlipsThisComposition = 0
    var predictionShown = predictionHit
    if let shownAt = statsPredictionShownAt {
      statsPredictionShownAt = nil
      if Date().timeIntervalSince(shownAt) <= 120 {
        predictionShown = true
      }
    }
    if source == "candidate" || source == "whole" || source == "direct" {
      learnedExemptStale = true
    }
    // 输入统计 (263) 新字段消费: 无论 shouldRecord 是否
    // 过滤 (emoji 等) 都消费清零, 免得串到下一事件。
    // shown 只给候选/整段/顶字/联想: 点选吃点按当刻的
    // 捕获, 空格/顶字整段上屏没点选捕获时现抓当刻表
    // (reset 前 suggestions 仍是上屏前那张); 常用语/
    // emoji 不记 shown (不进候选评测, 免得污染)。
    var shownCandidates = statsPendingShownCandidates
    statsPendingShownCandidates = nil
    if shownCandidates == nil,
       source == "whole" || source == "direct" {
      captureStatsShownCandidates()
      shownCandidates = statsPendingShownCandidates
      statsPendingShownCandidates = nil
    }
    if source == "phrase" || source == "emoji" {
      shownCandidates = nil
    }
    let compositionBackspaces = statsCompositionBackspaces
    statsCompositionBackspaces = 0
    let retypedInComposition = statsRetypedInComposition
    statsRetypedInComposition = false
    let lockedSyllables = statsLockedSyllables
    statsLockedSyllables = []
    var retypedAfterCorrection = false
    if let correctionAt = statsCorrectionRetypeAt {
      statsCorrectionRetypeAt = nil
      retypedAfterCorrection =
        Date().timeIntervalSince(correctionAt) <= 120
    }
    guard InputStatisticsStore.shouldRecord(word: word) else { return }
    // 首音节只读声母自动检测 (口径见 InputStatisticsStore):
    // 只对引擎候选上屏判, 用实际消耗码 (分段/顶字传入的
    // consumedCode; 整段上屏 code 本身就是全量输入)。
    let category = (source == "candidate" || source == "whole"
      || source == "direct")
      ? InputStatisticsStore.category(code: consumedCode ?? code, pinyin: pinyin)
      : nil
    let event = InputStatisticsEvent(
      code: LearnedWordJournal.normalizedCode(code),
      pinyin: pinyin,
      word: LearnedWordJournal.cleanedWord(word),
      rank: rank,
      pageFlips: pageFlips,
      predictionShown: predictionShown,
      predictionHit: predictionHit,
      layout: currentSchema?.schemaId == "t9" ? "9" : "26",
      source: source,
      category: category,
      shownCandidates: shownCandidates,
      selectedCandidate: LearnedWordJournal.cleanedWord(word),
      compositionBackspaceCount: compositionBackspaces,
      retypedInComposition: retypedInComposition,
      retypedAfterCorrection: retypedAfterCorrection,
      lockedSyllables: lockedSyllables.isEmpty ? nil : lockedSyllables)
    InputStatisticsStore.record(event)
    if UserDefaults.hamster.inputStatisticsEnabled {
      statsLastCommit = (id: event.id, remainingText: event.word, at: event.timestamp)
    }
  }

  /// 候选翻页/展开一次 (展开候选网格、横滑到底加载下一批
  /// 时由候选栏调): 记进本次组字, 下一次选词/上屏消费。
  @MainActor
  public func noteCandidatePageFlip() {
    statsPageFlipsThisComposition += 1
  }

  /// 标记当前这组候选有问题 (候选栏展开态旗帜钮/长按
  /// 拼音行调): 快照输入码 + 显示序前 10 名引擎候选 +
  /// 布局 + 上一段上屏词, 当刻落盘 (pending), 随后选词/
  /// 取消时定稿 (见 pendingFlaggedCandidate)。外部建议
  /// (联想/纠错) 与无引擎候选时不标记, 返回 false 让
  /// 调用方不弹 toast 假装成功。同时只挂一条待定稿:
  /// 已有未定稿的先记 cancelled 再挂新的。
  @MainActor
  public func flagCurrentCandidates() -> Bool {
    if hasPendingEngineWork, !enginePipeline.isExecutingMainPhase {
      // 标记绑定点按当刻的输入码, 排空后码变了就丢弃,
      // 不把新候选误标。返回 true 让 toast 照常提示
      // (标记意图已接管, 与选词排队同口径)。
      let tappedCode = effectiveCandidateCode
      enqueueEngineOperation(background: {}, main: { [weak self] in
        guard let self, self.effectiveCandidateCode == tappedCode
        else { return }
        _ = self.flagCurrentCandidatesNow()
      })
      return true
    }
    return flagCurrentCandidatesNow()
  }

  @MainActor
  private func flagCurrentCandidatesNow() -> Bool {
    guard externalSuggestionsKind == .none else { return false }
    let engineCandidates = suggestions.filter { $0.index >= 0 }
    let code = effectiveCandidateCode
    guard !engineCandidates.isEmpty, !code.isEmpty else { return false }
    resolvePendingFlaggedCandidate(chosenWord: nil, chosenRank: nil, cancelled: true)
    let committedPrefix = committedPrefixText()
    // 首音节只读声母自动检测: 标首选候选 (用户标记多半
    // 就是首选读错了声母)。判定码用候选实际对应的剩余
    // 输入 (已选过段时 getInputKeys 仍是全量原文, 对不齐
    // 候选注释); 前缀模式 code 本身就是前缀码。
    let firstCandidate = engineCandidates[0]
    let candidateCode = isShowingPrefixCandidates
      ? code : sidebarRemainder().remainingKeys
    let category = InputStatisticsStore.category(
      code: candidateCode.isEmpty ? code : candidateCode,
      pinyin: validatedSegmentPinyin(
        subtitle: firstCandidate.subtitle, text: firstCandidate.text))
    let flagged = FlaggedCandidate(
      code: LearnedWordJournal.normalizedCode(code),
      candidates: engineCandidates.prefix(10).map { $0.text },
      layout: currentSchema?.schemaId == "t9" ? "9" : "26",
      previousWord: !committedPrefix.isEmpty
        ? committedPrefix : freshPreviousCommitText(),
      category: category)
    pendingFlaggedCandidate = flagged
    InputStatisticsStore.recordFlaggedCandidate(flagged)
    return true
  }

  /// 顶字上屏但不走 recordStatsEvent 的路 (九键符号顶
  /// 首选/emoji 顶首选) 在 reset 前调: 把待定稿标记按
  /// 选中该词定稿, 免得 reset 误记 cancelled。无待定稿
  /// 时无操作。
  @MainActor
  public func noteFlaggedCandidateCommitted(word: String) {
    guard pendingFlaggedCandidate != nil else { return }
    let cleaned = LearnedWordJournal.cleanedWord(word)
    resolvePendingFlaggedCandidate(
      chosenWord: cleaned.isEmpty ? word : cleaned,
      chosenRank: 1, cancelled: false)
  }

  /// 待定稿标记落定稿行并清掉。选中词在快照前 10 名里
  /// 时名次记快照名次 (反馈要的是「标记时它排第几」),
  /// 不在才用传入的选词显示名次。标记超过 10 分钟才
  /// 定稿视为组字早已换了 (键盘收起又打开之类), 记
  /// cancelled 不乱挂 chosen。
  @MainActor
  private func resolvePendingFlaggedCandidate(
    chosenWord: String?, chosenRank: Int?, cancelled: Bool
  ) {
    guard let pending = pendingFlaggedCandidate else { return }
    pendingFlaggedCandidate = nil
    let stale = Date().timeIntervalSince(pending.timestamp) > 600
    if cancelled || stale || chosenWord == nil {
      InputStatisticsStore.resolveFlaggedCandidate(
        id: pending.id, chosenWord: nil, chosenRank: nil, cancelled: true)
      return
    }
    let snapshotRank = pending.candidates.firstIndex(of: chosenWord ?? "")
      .map { $0 + 1 }
    InputStatisticsStore.resolveFlaggedCandidate(
      id: pending.id, chosenWord: chosenWord,
      chosenRank: snapshotRank ?? chosenRank, cancelled: false)
  }

  /// 无组字退格前调 (VC deleteBackward): 30 秒内退格删的
  /// 正是最近一次上屏文字的尾字时, 记一次退格纠错到那条
  /// 事件; 删的不是它 (光标移走、删旧文) 不计, 并断开
  /// 归属免得后面误删。组字中退格删拼音不走这里。
  @MainActor
  public func noteBackspaceBeforeDelete(beforeInput: String) {
    guard var last = statsLastCommit else { return }
    guard Date().timeIntervalSince(last.at) <= 30, !last.remainingText.isEmpty else {
      statsLastCommit = nil
      return
    }
    guard beforeInput.hasSuffix(last.remainingText) else {
      statsLastCommit = nil
      return
    }
    InputStatisticsStore.recordBackspaceCorrection(eventId: last.id)
    // 输入统计 (263): 删掉刚上屏的文字后紧接的上屏是
    // 「退格重打」的落点, 记时刻供下一事件消费。
    statsCorrectionRetypeAt = Date()
    last.remainingText = String(last.remainingText.dropLast())
    statsLastCommit = last.remainingText.isEmpty ? nil : last
  }

  // 同步中文简繁状态
  func syncTraditionalSimplifiedChineseMode(simplifiedModeKey: String) {
    // 获取运行时状态
    let simplifiedModeValue = Rime.shared.simplifiedChineseMode(key: simplifiedModeKey)

    // 获取文件中保存状态
    let value = Rime.shared.API().getCustomize("patch/\(simplifiedModeKey)") ?? ""
    if value.isEmpty {
      // 首次加载保存简繁状态
      let handled = Rime.shared.API().customize(simplifiedModeKey, stringValue: String(simplifiedModeValue))
      Logger.statistics.info("syncTraditionalSimplifiedChineseMode() first save. key: \(simplifiedModeKey), value: \(simplifiedModeValue), handled: \(handled)")
    } else {
//      let handled = Rime.shared.setSimplifiedChineseMode(key: simplifiedModeKey, value: (value as NSString).boolValue)
//      Logger.statistics.info("syncTraditionalSimplifiedChineseMode() set runtime state. key: \(simplifiedModeKey), value: \(value), handled: \(handled)")
    }
  }

  /// rime 中文简繁状态切换 (有积压排队, 见 reset)
  func switchTraditionalSimplifiedChinese(_ simplifiedModeKey: String) {
    if enginePipeline.hasPendingWork,
       !enginePipeline.isExecutingMainPhase {
      enqueueEngineOperation(background: {}, main: { [weak self] in
        self?.switchTraditionalSimplifiedChineseNow(simplifiedModeKey)
      })
      return
    }
    switchTraditionalSimplifiedChineseNow(simplifiedModeKey)
  }

  private func switchTraditionalSimplifiedChineseNow(_ simplifiedModeKey: String) {
    let simplifiedModeValue = Rime.shared.simplifiedChineseMode(key: simplifiedModeKey)

    // 设置运行时状态
    Rime.shared.setSimplifiedChineseMode(key: simplifiedModeKey, value: !simplifiedModeValue)
    Logger.statistics.info("switchTraditionalSimplifiedChinese key: \(simplifiedModeKey), value: \(!simplifiedModeValue)")

    // 保存运行时状态
    let handled = Rime.shared.API().customize(simplifiedModeKey, stringValue: String(!simplifiedModeValue))
    Logger.statistics.info("switchTraditionalSimplifiedChinese save file state. key: \(simplifiedModeKey), value: \(!simplifiedModeValue), handled: \(handled)")
  }

  /// 中英切换 (有积压排队, 见 reset)
  @MainActor
  func switchEnglishChinese() {
    if performOrderedMainOperation({ [weak self] in
      self?.switchEnglishChineseNow()
    }) { return }
  }

  @MainActor
  private func switchEnglishChineseNow() {
    self.reset()
    self.asciiMode.toggle()
    Rime.shared.asciiMode(asciiMode)
  }

  /// 退出字母模式 (asciiMode), 回到中文输入。
  /// 注意 setAsciiMode(_:) 只改本地标志、不碰引擎, 这里必须两者一起改
  /// (与 switchEnglishChinese 同款: 标志 + Rime.shared.asciiMode)。
  /// 调用点: 切入中文主键盘时 (见 KeyboardInputViewController 对
  /// keyboardTypePublished 的订阅)——asciiMode 是引擎级状态, 切布局不
  /// 自动清它, 残留会让九宫格数字键直出数字、不组拼音。
  @MainActor
  func exitAsciiMode() {
    if performOrderedMainOperation({ [weak self] in
      self?.exitAsciiModeNow()
    }) { return }
  }

  @MainActor
  private func exitAsciiModeNow() {
    // 不看缓存标志: 切方案/长按切布局后引擎 asciiMode
    // 可能与缓存不一致, 缓存 false 时旧实现直接 return,
    // 九键数字直出不变拼音 (纯数字)。无条件打到引擎。
    asciiMode = false
    Rime.shared.asciiMode(false)
  }

  /// 写入英文标点设置并立即打到引擎 (引擎没启动时只记值,
  /// start() 里 setupRimeInputSchema 后会重打)。
  func setAsciiPunct(_ value: Bool) {
    asciiPunct = value
    applyAsciiPunctOption()
  }

  /// 把 asciiPunct 打到引擎的 ascii_punct 选项。
  /// 切方案后必须重打: 方案加载会把 switch 选项重置回方案
  /// 默认值 (ascii_punct 默认关), 不重打英文标点就悄悄失效。
  func applyAsciiPunctOption() {
    if enginePipeline.hasPendingWork,
       !enginePipeline.isExecutingMainPhase {
      enqueueEngineOperation(background: {}, main: { [weak self] in
        self?.applyAsciiPunctOption()
      })
      return
    }
    guard isRunning else { return }
    Rime.shared.asciiPunct(asciiPunct)
  }
}

// MARK: implementation IRimeNotificationDelegate

extension RimeContext: IRimeNotificationDelegate {
  // 注意: 以下 handler 都在 librime Service::Notify 持锁时被
  // 同步回调 (见 pendingRimeNotifications 注释), 本体绝不能
  // 同步调任何 Rime API, 也不能碰 @MainActor 状态。
  // deploy 三个只打日志 (Logger 线程安全), 可以同步;
  // option/schema 只入队, 延迟到主队列处理。

  public func onDeployStart() {
    Logger.statistics.info("HamsterRimeNotification: onDeployStart")
  }

  public func onDeploySuccess() {
    Logger.statistics.info("HamsterRimeNotification: onDeploySuccess")
  }

  public func onDeployFailure() {
    Logger.statistics.info("HamsterRimeNotification: onDeployFailure")
  }

  public func onChangeMode(_ option: String) {
    enqueueRimeNotification(.option(option))
  }

  public func onLoadingSchema(_ loadSchema: String) {
    enqueueRimeNotification(.loadedSchema(loadSchema))
  }

  /// 入队并在需要时安排一次主队列 flush。任意线程可调:
  /// 只动锁保护的队列, 立即返回, Notify 的锁随即释放。
  private func enqueueRimeNotification(_ notification: PendingRimeNotification) {
    rimeNotificationLock.lock()
    // latest-wins: 删掉同键旧条目, 新条目落在最新位置。
    pendingRimeNotifications.removeAll { $0.coalesceKey == notification.coalesceKey }
    pendingRimeNotifications.append(notification)
    let shouldSchedule = !isRimeNotificationFlushScheduled
    if shouldSchedule {
      isRimeNotificationFlushScheduled = true
    }
    rimeNotificationLock.unlock()

    if shouldSchedule {
      Task { [weak self] in
        await self?.flushRimeNotificationsOrdered()
      }
    }
  }

  /// 主队列排空通知队列。这里调 Rime API (getStateLabel /
  /// setOption) 是安全的: Notify 早已返回; 处理中触发的新
  /// 通知只入队, 由本循环下一轮排空, 不递归进 flush。
  /// 切方案若发生在后台线程, flush 可能在 ApplySchema 还没
  /// 完全返回时跑到 setOption, 那也只是短暂等引擎锁释放
  /// (不同线程), 不会自死锁; 切方案发生在主线程时 flush
  /// 排在当前调用之后, 锁必然已释放。
  /// 通知 flush 的有序入口: 后台翻译期间通知可能
  /// 到达 (ascii_mode/schema 变化), flush 里要读/写
  /// 引擎选项, 不能与后台 processKey 并发; 有积压
  /// 时排到按键之后。flush 触发的新通知只入队,
  /// 由同一机制再排一轮, 不递归。
  @MainActor
  private func flushRimeNotificationsOrdered() {
    // 先放行调度标志: 本次 flush 若被排队, 排队期间
    // 新通知要能再安排自己的 flush, 不能被旧标志吞掉。
    // 队列内容本身由 flushRimeNotifications 排空,
    // 多安排一轮只是空转。
    rimeNotificationLock.lock()
    isRimeNotificationFlushScheduled = false
    rimeNotificationLock.unlock()
    performOrderedMainOperation { [weak self] in
      self?.flushRimeNotifications()
    }
  }

  @MainActor
  private func flushRimeNotifications() {
    // 重入守卫: 正常只有主队列串行调到这里; 万一处理中
    // pump 了 runloop 导致重入, 直接返回, 外层循环会排空。
    guard !isFlushingRimeNotifications else { return }
    isFlushingRimeNotifications = true
    defer { isFlushingRimeNotifications = false }

    while true {
      rimeNotificationLock.lock()
      if pendingRimeNotifications.isEmpty {
        // 与入队共用同一把锁: 这里置 false 后入队的通知
        // 会自己再安排一次 flush, 不会丢。
        isRimeNotificationFlushScheduled = false
        rimeNotificationLock.unlock()
        return
      }
      let batch = pendingRimeNotifications
      pendingRimeNotifications.removeAll()
      rimeNotificationLock.unlock()

      for notification in batch {
        switch notification {
        case .option(let option):
          handleChangeMode(option)
        case .loadedSchema(let loadSchema):
          handleLoadingSchema(loadSchema)
        }
      }
    }
  }

  @MainActor
  private func handleChangeMode(_ option: String) {
    Logger.statistics.info("HamsterRimeNotification: onChangeMode, mode: \(option)")

    let optionState = !option.hasPrefix("!")
    let optionName = optionState ? option : String(option.dropFirst())

    if optionValueCache[optionName] == nil {
      optionValueCache[optionName] = [
        true: Rime.shared.getStateLabel(option: optionName, state: true, abbreviated: true),
        false: Rime.shared.getStateLabel(option: optionName, state: false, abbreviated: true),
      ]
    }

    // 中英模式: 缓存只认引擎实际值 (276)。通知
    // flush 是排队异步的, 陈旧 ascii_mode 通知
    // (切布局清 ascii 前排队的) 若按通知值回写
    // 缓存, isDirectInputKeyboard 等读缓存处会
    // 与引擎反着判。引擎没启动时才用通知值。
    if option.hasSuffix("ascii_mode") {
      self.setAsciiMode(
        isRunning ? Rime.shared.isAsciiMode() : optionState)
    }

    // 设置 rime option 对应的值
    self.optionState = optionValueCache[optionName]?[optionState]
  }

  @MainActor
  private func handleLoadingSchema(_ loadSchema: String) {
    Logger.statistics.info("HamsterRimeNotification: onLoadingSchema, schema: \(loadSchema)")
    guard let schemaID = loadSchema.split(separator: "/").first.map(String.init),
          !schemaID.isEmpty else { return }
    // 276: 陈旧 schema 通知不许回写缓存。flush
    // 排队期间用户已切回另一布局并切完引擎时,
    // 先前方案的通知才到达, 旧实现照单把
    // currentSchema 写回旧方案, 缓存/引擎失同步
    // (applyLayoutSchemaNow 旧缓存门随即误判)。
    // 通知与引擎实际方案对不上即丢弃; switcher
    // 热键等引擎内部切方案时两者一致, 照常收。
    // 引擎未运行 (主 App 部署收尾) 无实际值可比,
    // 保持旧行为。
    if isRunning,
       let engineSchemaId = Rime.shared.currentSchema()?.schemaId,
       engineSchemaId != schemaID {
      Logger.statistics.info(
        "HamsterRimeNotification: stale schema \(schemaID) ignored, engine is \(engineSchemaId)")
      return
    }
    // 引擎内部切方案 (switcher 热键等) 同样重置 switch 选项,
    // 英文标点重打一次 (见 asciiPunct)。这一步的 setOption
    // 正是旧实现自死锁的那一调, 现在在 Notify 之外执行。
    applyAsciiPunctOption()
    let currentSchema = self.currentSchema
    guard currentSchema?.schemaId != schemaID else { return }
    // 从当前全部方案列表中获取
    guard let changeSchema = self.schemas.first(where: { $0.schemaId == schemaID }) else { return }
    self.setCurrentSchema(changeSchema)
    self.optionState = changeSchema.schemaName
    Logger.statistics.info("loading schema callback: currentSchema = \(changeSchema.schemaName), latestSchema = \(currentSchema?.schemaName)")
  }
}

// MARK: - 文字输入处理

public extension RimeContext {
  /**
   RIME引擎尝试处理输入文字
   */
  @MainActor
  func tryHandleInputText(_ text: String) -> Bool {
    // 一致性测试记录器钩子 2/9。
    TestRecorder.shared.beginOp(
      ["type": text == " " ? "space"
        : (text.count == 1 && text.first?.isNumber == true
           ? "keyDigit" : "keyText"),
       "digit": text, "text": text],
      call: "tryHandleInputText", args: ["text": text],
      context: self)
    defer { TestRecorder.shared.endOp() }
    // 278 P0: 按键意图 bump (含空格/回车上屏),
    // 入队/同步翻译前作废上一输入的单波段。
    beginInputIntent()
    // 输入统计 (263): 新组字首键清残留; 组字退格后敲
    // 新码 = 重打。空格/回车是上屏不是重打, 不标。
    if text != " ", text != "\n", text != "\r" {
      clearStaleStatsCompositionIfFresh()
      if statsCompositionBackspaces > 0 {
        statsRetypedInComposition = true
      }
    }
    // 短词打头时空格选短词 (与点选一致): 无积压才
    // 拦截, 有积压时显示已陈旧, 空格照常入队提交
    // 引擎高亮项。常用语补全在首位时短词居次, 同选。
    if text == " ", externalSuggestionsKind == .none,
       !hasPendingEngineWork,
       let partialIndex = suggestions.prefix(2)
         .firstIndex(where: { $0.index == -4 }),
       partialIndex == 0 || suggestions.first?.index == -1 {
      selectCandidate(index: partialIndex)
      return true
    }
    // 空格验证门 (无积压时主线程可摸引擎): 高亮文字
    // 与显示首位核对后再放行空格入队/同步提交。
    if text == " ", !hasPendingEngineWork, spaceGateHandled() {
      return true
    }
    // 长组字/有积压: 入队后台翻译, 主线程立刻返回
    // (未处理时经 onUnhandledInputText 按序回退)。
    // 返回 true 表示已接管, 不是已处理完。
    if enginePipeline.shouldUseAsyncKey {
      enqueueEngineKey(.text(text))
      return true
    }
    // 263 主线程阻塞量: 同步段整段计时 (动画帧被堵量)。
    let mainBlockStart = ProcessInfo.processInfo.systemUptime
    defer {
      TypingDiagnostics.noteMainBlock(
        ms: (ProcessInfo.processInfo.systemUptime
          - mainBlockStart) * 1000)
    }
    // 刚提交的归属 (第 14 轮第 5 项 a): 先快照输入码、清掉旧的 lastCommit,
    // 再让引擎处理; 这次按键若提交, syncContext 会用快照记下 (码, 词)。
    pendingCommitCode = Rime.shared.getInputKeys()
    lastCommit = nil
    // 空格/回车上屏 = 选中高亮候选, 记其显示名次 (上下文
    // 学习闸①; 高亮被置顶/上下文重排移过时名次仍是显示序)。
    if text == " " || text == "\n" || text == "\r" {
      recordHighlightedSelectionRank()
      selectionCommittedPrefix = committedPrefixText()
    }
    // 由rime处理全部符号 (诊断分段: 引擎本体耗时 +
    // 按组字长度分桶; 同步耗时超阈值则本段余下按键
    // 转后台, 见 EnginePipeline)
    let engineStart = ProcessInfo.processInfo.systemUptime
    let handled = Rime.shared.inputKey(text)
    let engineMs = (ProcessInfo.processInfo.systemUptime - engineStart) * 1000
    if engineMs > EnginePipelineState.stickyEngineMs {
      enginePipeline.setStickyAsync()
    }
    TypingDiagnostics.noteEngineInput(
      ms: engineMs,
      inputLength: max(pendingCommitCode.count, Rime.shared.getInputKeys().count))

    // 处理失败则返回 inputText
    guard handled else { return false }

    self.syncContext()
    if text == " " || text == "\n" || text == "\r" {
      flushSelectionPrefixIfCommitDroppedIt()
    }

    return true
  }

  @MainActor
  func tryHandleReplaceInputTexts(_ text: String, startPos: Int, count: Int) -> Bool {
    // 278 P0: 退格解锁同属输入意图, 入队前 bump。
    beginInputIntent()
    // 输入统计 (263): 唯一调用方是九键锁拼音后退格解锁
    // (KIVC deleteBackward), 同样计一次组字退格——不计
    // 的话锁过拼音的组字退格恒少一次。
    statsCompositionBackspaces += 1
    // 有积压排队执行, 返回 true 表示已接管 (坐标以
    // 排空后的组字为准, 与边栏点选同口径)。
    if hasPendingEngineWork, !enginePipeline.isExecutingMainPhase {
      enqueueEngineOperation(background: {}, main: { [weak self] in
        _ = self?.tryHandleReplaceInputTextsNow(text, startPos: startPos, count: count)
      })
      return true
    }
    return tryHandleReplaceInputTextsNow(text, startPos: startPos, count: count)
  }

  @MainActor
  private func tryHandleReplaceInputTextsNow(_ text: String, startPos: Int, count: Int) -> Bool {
    // 坐标统一: selectCandidatePinyin 存剩余段相对坐标
    // (边栏点选 tryHandleReplaceRemainingInputTextsNow 写入),
    // replaceInputKeys 吃全量输入绝对坐标。退格解锁路径
    // (KIVC deleteBackward) 传相对坐标进来, 这里加剩余段
    // 偏移换算; 无已提交前缀时偏移 0, 行为不变。
    let absoluteStartPos = sidebarRemainder().offset + startPos
    guard Rime.shared.replaceInputKeys(text, startPos: absoluteStartPos, count: count) else { return false }
    self.selectCandidatePinyin = (text, startPos, count)
    self.syncContext()
    return true
  }

  /// 边栏点选目标段 (纯函数, 可单测): 边栏列表永远
  /// 对应剩余输入里第一个未锁定段 (数字段, 或字母
  /// 形态 preedit 的首段/缩写段), 点选只重切分这一
  /// 段。旧实现拿被点音节的 T9 码在剩余输入里逐位
  /// 滑动找子串: 部分选词后 (que'shi'tai'nan'ban'le
  /// 选确实, 剩余 tai'nan'ban'le) 点 tai 同读锁定
  /// 候选不变、边栏却推进到 626 的 man/mao/nan/nao,
  /// 看起来点选没生效; 列表过期时子串还会在后面段
  /// 误命中 (点 man 锁到第二段) 或找不到整表拒绝。
  /// 现按段表算坐标: 目标段前各段长即 startPos
  /// (字母锁定段/数字段长都等于码长)。替换长 =
  /// 被点完整音节的 T9 码长, 吃满其码 span: 旧口径
  /// min(音节长, 目标段长) 把整音节截成简拼段长
  /// (946 点 xin 只换 94 留 6 -> xin'n 多一段;
  /// 5483393684 点 jiu 只换 5 留 48 -> jiu'hu'de'
  /// wen'ti span 全错, build-247 真机)。唯一例外
  /// 纯声母简拼补全: 段表全是单字母声母段 (c'd) 或
  /// 只剩一段缩写 (zh) 时点 ce/zhe 是补全目标段
  /// 读音, 只换目标段长, 后面声母段保留 (ce'd)。
  /// 锁 ta (完整音节) 吃 82 两键, 824 尾巴 4 重
  /// 切分, 与码长口径一致。全段已锁定 (剩余全字母
  /// 且段表全完整音节, gao'liang/xin 锁完) 返回
  /// nil: 边栏应回默认符号, 不许再锁回首段 gao。
  /// 被点音节与目标段码/读音对不上 (过期列表) 返回
  /// nil, 调用方刷新边栏不动引擎, 不乱锁错段。
  static func sidebarTapTarget(
    symbol: String, remainingKeys: String,
    segments: [String]
  ) -> (startPos: Int, count: Int)? {
    guard !symbol.isEmpty, !remainingKeys.isEmpty,
          !segments.isEmpty,
          symbol.allSatisfy({ $0 >= "a" && $0 <= "z" })
    else { return nil }
    // 全段已锁定: 没有未锁定段可点, 拒绝 (边栏回
    // 默认符号由 getPinyinCandidates/刷新层处理)。
    if isFullyLockedRail(
      remainingKeys: remainingKeys, segments: segments) {
      return nil
    }
    // 目标段: 第一个未锁定段。锁过首段后剩余码是
    // 字母+数字混合 (yin'bi'xing'dong 锁 yin 后
    // yin2494643664, 段表 yin/bi/xing/dong 全字母):
    // 旧口径全字母段取首段 yin, 点 bi/ai/ci 与 yin
    // 对齐校验失败整表拒绝, 锁一段后后续段全点不动
    // (build-245 真机)。剩余码前导字母即已锁定段
    // 总长, 跳过被它覆盖的段, 目标是其后第一段;
    // 全字母剩余码 (26 键) 不算锁定, 仍取首段。
    let lockedCount: Int = {
      let letters = remainingKeys.prefix {
        $0 >= "a" && $0 <= "z"
      }.count
      return letters < remainingKeys.count ? letters : 0
    }()
    var covered = 0
    var targetIndex = segments.count - 1
    for (index, segment) in segments.enumerated() {
      if covered >= lockedCount {
        targetIndex = index
        break
      }
      covered += segment.count
    }
    // 数字段优先口径保留: 目标段之后若有更靠前的
    // 数字段不可能 (锁定段都在前面), 无锁定且段表
    // 含数字段时仍取第一个数字段 (tai626... 形态)。
    if lockedCount == 0,
       let digitIndex = segments.firstIndex(where: {
         isDigitSegment($0)
       }) {
      targetIndex = digitIndex
    }
    let target = segments[targetIndex]
    let startPos = segments[..<targetIndex]
      .reduce(0) { $0 + $1.count }
    guard startPos < remainingKeys.count else { return nil }
    let symbolCode = t9DigitCode(symbol)
    // 对齐按 T9 码比, 不按字母比: 目标段读音取自
    // 高亮候选 (ci 段高亮翻成 bi), 点 ci/ai 与 bi
    // 字母对不上但同码 24, 是同段异读不是过期列表;
    // 过期列表 (man 对 tai 626≠824) 码对不上照拒。
    let targetAlignCode = isDigitSegment(target)
      ? target : t9DigitCode(target)
    let aligned = symbolCode.hasPrefix(targetAlignCode)
      || targetAlignCode.hasPrefix(symbolCode)
    guard aligned else { return nil }
    // 替换长: 完整音节吃满其 T9 码长 (xin 吃 946
    // 三键、jiu 吃 548 三键、liang 吃 54264 五键),
    // 不再截成简拼目标段长留尾巴多出一段。纯声母
    // 简拼补全例外: 目标段是缩写、被点音节以它为
    // 前缀, 且段表全单字母声母段 (c'd 点 ce) 或只
    // 剩一段缩写 (zh 点 zhe) 时只换目标段长, 后面
    // 声母段保留重切分 (ce'd), 不吃掉下一段的码。
    let isAbbreviationCompletion =
      isLetterSegment(target)
      && pinyinToT9Mapping[target] == nil
      && symbol.hasPrefix(target) && symbol != target
      && (segments.count == 1
        || segments.allSatisfy { $0.count == 1 })
    let count = isAbbreviationCompletion
      ? target.count : symbolCode.count
    guard count > 0, startPos + count <= remainingKeys.count
    else { return nil }
    // 坐标校验: 剩余码在 startPos 处 count 长的 span
    // 须与被点音节码对账 (补全时对前缀), 段表与剩
    // 余码对不上 (快照过期) 时拒绝, 不按错坐标替换。
    let span = String(
      remainingKeys.dropFirst(startPos).prefix(count))
    let spanCode = span.allSatisfy({ $0.isNumber })
      ? span : t9DigitCode(span)
    guard spanCode == String(symbolCode.prefix(count))
    else { return nil }
    return (startPos, count)
  }

  /// 边栏全段已锁定 (纯函数, 可单测): 剩余全字母
  /// 且段表每段都是完整音节、拼串与剩余全等
  /// (gao'liang 锁完 remaining=gaoliang、xin 锁完
  /// remaining=xin、yin'bi'xing'dong 锁完)。此时没
  /// 有未锁定段, 边栏回默认符号, 不许回首段 gao
  /// 再锁一遍。剩余含数字 (还有未锁段) 或段含缩写
  /// (zh 待补全) 都不是全锁定。
  static func isFullyLockedRail(
    remainingKeys: String, segments: [String]
  ) -> Bool {
    guard !remainingKeys.isEmpty, !segments.isEmpty,
          remainingKeys.allSatisfy({
            $0 >= "a" && $0 <= "z"
          }),
          segments.joined() == remainingKeys
    else { return false }
    return segments.allSatisfy {
      pinyinToT9Mapping[$0] != nil
    }
  }

  /// 当前边栏是否全段已锁定 (刷新层用: 全锁定时
  /// getPinyinCandidates 返回空是终态, 边栏回默认
  /// 符号, 不许按同串组字保留旧音节表回首段)。
  @MainActor
  func isRailFullyLocked() -> Bool {
    let remaining = sidebarRemainder().remainingKeys
    guard remaining.allSatisfy({
      $0 >= "a" && $0 <= "z"
    }), !remaining.isEmpty else { return false }
    let segments = Self.displaySegments(
      preedit: rimeContext?.composition.preedit ?? "",
      candidates: suggestions).segments
    return Self.isFullyLockedRail(
      remainingKeys: remaining, segments: segments)
  }

  /// 未提交的剩余输入在全量输入码中的起始偏移 (已提交部分的码长)。
  /// 提交后 getInputKeys() 仍含已提交前缀 (librime 行为: input 只增不减,
  /// 提交的词只进 preedit), 边栏点选必须从剩余输入开始算, 否则会在已提交
  /// 的词里命中 (2026-11-24 边栏 jin 重现: 8426 在 546|8426 里命中)。
  /// 算法: preedit 末尾连续的“输入码”部分 (数字/小写字母/空格分隔的音节)
  /// 就是剩余输入, 已提交的中文在它前面; 倒着找, 遇到中文/大写/标点就停。
  /// 倒着找 (而不是找首个数字) 是因为之前被固定成拼音字母的音节也属于
  /// 剩余输入, 用首个数字算会把它错当成已提交丢掉 (链式点选第二下就丢词)。
  /// 无提交时为 0。
  @MainActor
  func remainingInputOffset(fullKeys knownFullKeys: String? = nil) -> Int {
    // 有积压时不能读引擎 (后台翻译中), 用已应用快照
    // 的输入码, 与当前显示的 preedit 同一时刻。
    let fullKeys = knownFullKeys
      ?? (hasPendingEngineWork && !enginePipeline.isExecutingMainPhase
        ? enginePipeline.appliedInputKeys
        : Rime.shared.getInputKeys())
    let preedit = rimeContext?.composition.preedit ?? ""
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
    // (2026-11-27 拼音栏变空) preedit 里没有已提交的中文时, 整个输入码
    // 都是剩余输入, 偏移就是 0 —— 不要用 preedit 长度去推: preedit 显
    // 示的可能是读音 (如 pg/co/w), 长度与输入码 (数字/已点字母) 不一
    // 致, 长度推断会算出一个错误的偏移, 把剩余输入的前几位切掉
    // (设备上 26 码输入对 18 字读音 preedit, 偏移被算成 8)。
    if !preedit.isEmpty, start == preedit.startIndex {
      return 0
    }
    let remainingLen = preedit[start...].replacingOccurrences(of: " ", with: "").count
    return max(0, fullKeys.count - remainingLen)
  }

  /// 边栏剩余输入对账 (纯函数, 可单测): 快照 offset
  /// 必须与当前 preedit 推出的已提交前缀偏移一致才
  /// 采信。旧校验只看后缀: 部分选词前后引擎输入码
  /// 不变 (que'shi'tai'nan'ban'le 选确实后 input 仍
  /// 是整串数字), 选词前的快照 (offset=0, 剩余=整串)
  /// 后缀校验照样通过, 点 tai 时按整串重放, 已提交
  /// 的确实被吞、边栏回退 que; 再选确实时 tai 已被
  /// 上次重放锁成字母, 边栏跳到 626 的 man 组,
  /// offset 每重放一次漂一段。preedit 有效时以现算
  /// offset 为准; preedit 失效 (空) 时才用快照兜底
  /// (#43 旧语义)。
  static func reconciledSidebarRemainder(
    fullKeys: String,
    snapshot: (offset: Int, remainingKeys: String)?,
    currentOffset: Int,
    hasPreedit: Bool
  ) -> (offset: Int, remainingKeys: String) {
    if hasPreedit, currentOffset <= fullKeys.count {
      return (currentOffset,
              String(fullKeys.dropFirst(currentOffset)))
    }
    if let snapshot,
       snapshot.offset <= fullKeys.count,
       !snapshot.remainingKeys.isEmpty,
       fullKeys.hasSuffix(snapshot.remainingKeys) {
      return snapshot
    }
    let offset = min(currentOffset, fullKeys.count)
    return (offset, String(fullKeys.dropFirst(offset)))
  }

  /// 边栏点选用的剩余输入: 与当前 preedit 对账后
  /// 的剩余段 (见 reconciledSidebarRemainder), 点选
  /// 定位与替换共用, 已提交前缀永不进重放串。
  @MainActor
  func sidebarRemainder(
    fullKeys knownFullKeys: String? = nil
  ) -> (offset: Int, remainingKeys: String) {
    let fullKeys = knownFullKeys
      ?? (hasPendingEngineWork && !enginePipeline.isExecutingMainPhase
        ? enginePipeline.appliedInputKeys
        : Rime.shared.getInputKeys())
    let preedit = rimeContext?.composition.preedit ?? ""
    return Self.reconciledSidebarRemainder(
      fullKeys: fullKeys,
      snapshot: lastSidebarRemainder,
      currentOffset: remainingInputOffset(fullKeys: fullKeys),
      hasPreedit: !preedit.isEmpty)
  }

  /// 当前 preedit 里已选定的前导文字 (closed 段的中文), 没有返回 ""。
  /// 算法与 remainingInputOffset() 同款: 从末尾往前找连续的输入码
  /// (数字/小写字母/空格), 它前面的就是已选定的文字。
  /// 例: "今天天气9436 426" -> "今天天气"; "tian 74 9436 426" -> ""。
  @MainActor
  func committedPrefixText() -> String {
    let preedit = rimeContext?.composition.preedit ?? ""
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
    return String(preedit[..<start])
  }

  /// 在剩余输入里替换一段 (边栏点选音节用, 替代 tryHandleReplaceInputTexts)。
  /// 旧方法对全量输入码做 clear + 重敲, 会把已提交的前缀也重敲回去, 提交
  /// 状态就丢了 (候选栏回到整句)。这里只重敲剩余部分: 已提交的词已经在
  /// 文档里了, 不需要、也不应该再进引擎。startPos/count 与
  /// tryHandleReplaceInputTexts 同单位, 但以剩余输入的开头为 0。
  @MainActor
  func tryHandleReplaceRemainingInputTexts(_ text: String, startPos: Int, count: Int) -> Bool {
    // 一致性测试记录器钩子 5/9: 边栏位置+音节都记,
    // 位置/内容两种重放寻址都能用。
    if TestRecorder.shared.isEnabled {
      let sidebarIndex = getPinyinCandidates().firstIndex(of: text) ?? -1
      TestRecorder.shared.beginOp(
        ["type": "selectSidebar", "index": "\(sidebarIndex)",
         "syllable": text],
        call: "tryHandleReplaceRemainingInputTexts",
        args: ["text": text, "startPos": "\(startPos)",
               "count": "\(count)"],
        context: self)
    }
    defer { TestRecorder.shared.endOp() }
    // 280 P0-2 点击快照: 捕获点选时刻的
    // compositionID/generation/已应用输入。排队
    // 执行时输入已变 (前面按键排水/选词提交改变
    // 剩余串) 不许再用 tap 时刻坐标硬锁, 必须按
    // 最新剩余段重跑 sidebarTapTarget 对齐重定位,
    // 对不齐明确取消 (见排队 main 段)。
    let tapCompositionID = inputState.compositionID
    let tapSnapshotKeys = enginePipeline.appliedInputKeys
    // 278 P0: 锁拼音意图 bump, 入队前作废上一
    // 输入的单波段 (连锁锁下一段不被旧波挡)。
    beginInputIntent()
    // 281: 锁拼音后影子走统一 idle 延迟, 连锁锁
    // 下一段不被本次锁触发的影子组挡住。
    // 边栏点选有积压时排到按键之后再算坐标, 返回
    // true 表示已接管; 执行时守卫不通过则无操作,
    // 左栏随下一次 sync 刷新自愈。
    if hasPendingEngineWork, !enginePipeline.isExecutingMainPhase {
      // 263 锁拼音同点选优先 (人工集打清单给我锁 da
      // 后 rail 不前进): 取消预取 + urgent, 影子/纠错
      // 让行, 锁只等按键排水不等补满, 否则锁迟迟不
      // 落、下一段无处可锁。
      expandedPrefetchWorkItem?.cancel()
      expandedPrefetchWorkItem = nil
      // 268: 作废在飞影子/纠错的合并代数。它们排在
      // 点选前面时旧实现先合并重排前排、点选再按 id
      // 找回 (找回失败走直上屏/丢弃); 作废后前排在
      // 点选落定前不动, 后台段本身仍串行跑完 (引擎
      // 独占不可抢占), 省的是合并波与错位风险。分段
      // 选词续组字时下一 syncContext 会重新调度。
      partialWordGeneration += 1
      enginePipeline.setPartialGeneration(partialWordGeneration)
      fullParseGeneration += 1
      enginePipeline.setFullParseGeneration(fullParseGeneration)
      toleranceGeneration += 1
      enginePipeline.setToleranceGeneration(toleranceGeneration)
      enginePipeline.beginUrgentSelection()
      enqueueEngineOperation(background: {}, main: { [weak self] in
        guard let self else {
          EnginePipelineState.shared.endUrgentSelection()
          return
        }
        defer { self.enginePipeline.endUrgentSelection() }
        // 280 P0-2 排队重定位: 输入未变走原坐标
        // (快路径语义不变); 已变则按最新剩余段
        // 重跑对齐校验定位被点音节, 对不齐/段已
        // 消失明确取消, 不锁错段、不假装成功。
        // compositionID 已换且新输入与快照无前缀
        // 关系 = 点选属旧 composition, 同样取消。
        let currentKeys = self.enginePipeline.appliedInputKeys
        if currentKeys == tapSnapshotKeys {
          _ = self.tryHandleReplaceRemainingInputTextsNow(
            text, startPos: startPos, count: count)
          return
        }
        let sameComposition =
          self.inputState.compositionID == tapCompositionID
          || currentKeys.hasPrefix(tapSnapshotKeys)
          || tapSnapshotKeys.hasPrefix(currentKeys)
        // 280 补修: 原 generation>=tapGeneration
        // 恒真 (generation 只进不退, tap 值又是
        // 本次 bump 后捕获) 已删; 真校验是上面
        // sameComposition + 下面 sidebarTapTarget
        // 按最新剩余段对齐, 对不齐取消。
        guard sameComposition else { return }
        let remainder = self.sidebarRemainder()
        let segments = Self.displaySegments(
          preedit: self.rimeContext?.composition.preedit ?? "",
          candidates: self.suggestions).segments
        guard let target = Self.sidebarTapTarget(
          symbol: text,
          remainingKeys: remainder.remainingKeys,
          segments: segments)
        else { return }
        _ = self.tryHandleReplaceRemainingInputTextsNow(
          text, startPos: target.startPos, count: target.count)
      })
      return true
    }
    return tryHandleReplaceRemainingInputTextsNow(
      text, startPos: startPos, count: count)
  }

  @MainActor
  private func tryHandleReplaceRemainingInputTextsNow(_ text: String, startPos: Int, count: Int) -> Bool {
    // 剩余输入与当前 preedit 对账 (sidebarRemainder):
    // 已提交前缀的码永不进重放串, 否则区间替换失败
    // 走旧路径整串重敲会把已选的确实吞掉、边栏回
    // que (真机序列)。startPos 是剩余段相对坐标。
    let remainderInfo = sidebarRemainder()
    var startPos = startPos
    var remaining = remainderInfo.remainingKeys
    var remainderOffset = remainderInfo.offset
    // 防御层: preedit 有已提交中文而剩余偏移仍是 0
    // (快照/对账都漏了), 现算偏移切掉已提交码段,
    // startPos 同步左移; 切完坐标为负说明点的是
    // 已提交段, 拒绝不动引擎。
    if remainderOffset == 0, !committedPrefixText().isEmpty {
      let fullKeys = getInputKeys()
      let offset = remainingInputOffset(fullKeys: fullKeys)
      if offset > 0, offset <= fullKeys.count {
        remaining = String(fullKeys.dropFirst(offset))
        remainderOffset = offset
        startPos -= offset
        guard startPos >= 0 else {
          Logger.statistics.warning("sidebar tap refused: target inside committed prefix (text='\(text)', offset=\(offset))")
          return false
        }
      }
    }
    guard startPos >= 0, startPos <= remaining.count else { return false }
    let end = min(startPos + count, remaining.count)
    var newRemaining = remaining
    let startIdx = newRemaining.index(newRemaining.startIndex, offsetBy: startPos)
    let endIdx = newRemaining.index(startIdx, offsetBy: end - startPos)
    newRemaining.replaceSubrange(startIdx..<endIdx, with: text)
    // 守卫 (#43): 点选必须替换一段已有的输入码。剩余输入为空、替换的段
    // 为空 (end == startPos)、或替换后只剩被点音节而原来还有更多音节,
    // 都说明剩余输入已丢 (陈旧快照 / 失效 preedit) —— 拒绝这次点选,
    // 不动引擎, 把“悄悄丢词”变成一次无操作。
    guard !remaining.isEmpty, end > startPos else {
      Logger.statistics.warning("sidebar tap refused: empty remainder or empty span (remaining='\(remaining)', text='\(text)', startPos=\(startPos), count=\(count))")
      return false
    }
    if newRemaining == text, remaining.count > count {
      Logger.statistics.warning("sidebar tap refused: would drop tail (remaining='\(remaining)', text='\(text)')")
      return false
    }
    Logger.statistics.warning("sidebar tap replace remaining='\(remaining)' -> '\(newRemaining)' (text='\(text)', startPos=\(startPos), count=\(count))")
    // (Round 20) 先试保组字的区间替换: 已选前缀留在引擎组字里,
    // 只换剩余段的一段输入码。旧路径先落盘再清组字, 前缀不经引擎
    // 提交, 用户词典学不到它, 拼好的整句也学不回来 (rig 实测:
    // 清组字拼句后重打整句仍找不到; 保组字拼句后重打直接第一)。
    // 坐标: 剩余段在全量输入码中的偏移 + 段内 startPos。替换后
    // 剩余段坐标不变, selectCandidatePinyin 仍按剩余段相对坐标记。
    let spanPos = remainderOffset + startPos
    // 277 长句选拼音: 全码 >=12 时锁段重译 + 快照抓取
    // 移 urgent op 后台段, 主线程只应用快照。旧实现
    // lockInputSpan (整句重译) + syncContext() 无快照
    // 抓取 (主线程抓 24 候选) + ~15 层重排全在主线程
    // 同步跑, 且锁拼音无任何诊断分段, 统计看不见。
    // 坐标/守卫已在上面按当前状态算完; 本 op 排在已
    // 积压工作之后、后续操作之前, 引擎状态与算坐标
    // 时一致 (droppable 影子被 urgent 挡住不插队)。
    // 锁/区间替换都失败时回主线程走旧路径 (与旧实现
    // 同假设: 失败不改引擎状态)。短组字保持同步。
    if remainderOffset + remaining.count >= 12 {
      final class LockBox {
        var locked = false
        var snapshot: EngineSnapshot?
      }
      let box = LockBox()
      enginePipeline.beginUrgentSelection()
      enqueueEngineOperation(background: { [weak self] in
        guard let self else { return }
        box.locked = Rime.shared.lockInputSpan(
          text, startPos: spanPos, count: count)
          || Rime.shared.replaceInputSpan(
            text, startPos: spanPos, count: count)
        if box.locked {
          box.snapshot = self.captureEngineSnapshot()
        }
      }, main: { [weak self] in
        guard let self else {
          EnginePipelineState.shared.endUrgentSelection()
          return
        }
        defer { self.enginePipeline.endUrgentSelection() }
        if box.locked {
          self.statsLockedSyllables.append(text)
          self.selectCandidatePinyin = (text, startPos, count)
          if let snapshot = box.snapshot {
            self.syncContext(snapshot: snapshot)
          } else {
            self.syncContext()
          }
        } else {
          self.legacySidebarReplace(
            text: text, startPos: startPos, count: count,
            newRemaining: newRemaining)
        }
      })
      return true
    }
    // (Round 20 分段锁定) 边栏点选 = 锁定这个音节: 用带锁定的区间
    // 替换, 把换上的字母钉成一个确切音节。只换字母不锁定会被引擎
    // 按缩写重新切分 (锁 ba 后字母 "ba" 被切成 b+a, 也不高吧被
    // 也不高不矮顶掉, 设备实测)。旧框架没有锁定 API 时退到普通
    // 区间替换 (保组字但不钉音节), 再不行走下面的旧路径。
    if Rime.shared.lockInputSpan(text, startPos: spanPos, count: count) {
      Logger.statistics.warning("sidebar tap lock-span pos=\(spanPos) count=\(count) text='\(text)'")
      // 输入统计 (263): 记锁过的音节, 下一事件消费。
      statsLockedSyllables.append(text)
      self.selectCandidatePinyin = (text, startPos, count)
      self.syncContext()
      return true
    }
    if Rime.shared.replaceInputSpan(text, startPos: spanPos, count: count) {
      Logger.statistics.warning("sidebar tap span-replace pos=\(spanPos) count=\(count) text='\(text)'")
      statsLockedSyllables.append(text)
      self.selectCandidatePinyin = (text, startPos, count)
      self.syncContext()
      return true
    }
    // 旧框架没有区间替换 API 或替换失败: 回退旧路径。
    legacySidebarReplace(
      text: text, startPos: startPos, count: count,
      newRemaining: newRemaining)
    return true
  }

  /// 边栏点选旧路径 (无区间替换 API/替换失败): 落盘
  /// 已选前缀 + reset + 整串替换剩余输入。277 抽出供
  /// 同步路与长句后台锁失败回退共用, 行为不变。
  @MainActor
  private func legacySidebarReplace(
    text: String, startPos: Int, count: Int,
    newRemaining: String
  ) {
    // (Bug A) 先把已选定的词落到文档里, 再 reset: 部分选词不产生引擎
    // commit, 选定的词只在 preedit 里, reset() 会把它和组字一起清掉,
    // 而重敲的只是剩余输入 —— 不先落盘, 点一次边栏就丢一段已选的词
    // (今天 -> 点边栏 tian, 今天就是这么没的; 旧注释“已提交的词已在
    // 文档里了”是错的, 只有整句提交时 getCommitText() 才非空)。
    // 回调同步插文档 (VC 直接 insertText), 插完再清组字, 顺序不能反。
    let committedPrefix = committedPrefixText()
    if !committedPrefix.isEmpty {
      Logger.statistics.warning("sidebar tap flush committed prefix='\(committedPrefix)' to document before replace")
      onFlushCommittedTextBeforeSidebarReplace?(committedPrefix)
    }
    // 边栏替换后重敲剩余输入, 组字延续: 待定稿坏候选标记不算取消。
    suppressFlagCancelOnReset = true
    reset()  // 清掉组字与 selectCandidatePinyin; 已选的词上面已落盘
    suppressFlagCancelOnReset = false
    // (Round 18c) 一次性替换: 新 API 一次设进整串输入、只跑一次翻译,
    // 不再逐键重敲 (9 键 10 音节 rig 4030ms -> 360ms)。
    // 不可用时 (旧框架) 回退到逐键重敲, 行为与原来一致。
    if !Rime.shared.replaceInput(newRemaining) {
      for key in newRemaining {
        _ = Rime.shared.inputKey(String(key))
      }
    }
    self.selectCandidatePinyin = (text, startPos, count)  // 剩余输入内的相对坐标, reset 之后再记
    statsLockedSyllables.append(text)
    self.syncContext()
  }

  func getInputKeys() -> String {
    // 有积压时返回已应用快照的输入码, 不与后台翻译
    // 并发读 session (显示层读数与 preedit 同刻)。
    if hasPendingEngineWork, !enginePipeline.isExecutingMainPhase {
      return enginePipeline.appliedInputKeys
    }
    return Rime.shared.getInputKeys()
  }

  /**
   RIME引擎尝试处理输入编码
   */
  @MainActor
  func tryHandleInputCode(
    _ code: Int32, modifier: Int32 = 0,
    fallbackToSpecificCode: Bool = true
  ) -> Bool {
    // 278 P0: 编码键意图 bump (26 键/空格/退格码
    // 入口), 入队/同步前作废上一输入的单波段。
    beginInputIntent()
    // 输入统计 (263): 同 tryHandleInputText 口径; 退格码
    // 走这里时同样计组字退格 (deleteBackward 是主路,
    // 两路只会走一条, 不重复计)。
    if code == XK_BackSpace {
      statsCompositionBackspaces += 1
    } else if code > 0x20, code < 0x7f {
      clearStaleStatsCompositionIfFresh()
      if statsCompositionBackspaces > 0 {
        statsRetypedInComposition = true
      }
    }
    if code == 0x20, externalSuggestionsKind == .none,
       !hasPendingEngineWork,
       let partialIndex = suggestions.prefix(2)
         .firstIndex(where: { $0.index == -4 }),
       partialIndex == 0 || suggestions.first?.index == -1 {
      selectCandidate(index: partialIndex)
      return true
    }
    if code == XK_space, !hasPendingEngineWork, spaceGateHandled() {
      return true
    }
    // 长组字/有积压入队后台 (空格吞判定在后台段按
    // 镜像做, 见 EnginePipeline.enqueueEngineKey)。
    if enginePipeline.shouldUseAsyncKey {
      enqueueEngineKey(.code(code, modifier, fallbackToSpecificCode))
      return true
    }
    // 候选被 permanent 忘记摘光时吞掉空格: 引擎高亮还停在
    // 被忘词上, 空格送进引擎会把它 commit 上屏并重新学习,
    // 「忘记」就白忘了。组字保留, 用户退格改码或继续打字
    // (码变了同步会重算标记) 即可; 回车不拦 (引擎回车提交
    // 的是组字原文, 不是候选, 是合法逃生口)。
    if code == XK_space, allDisplayCandidatesSuppressed,
       externalSuggestionsKind == .none {
      Logger.statistics.info("space swallowed: all candidates permanently suppressed")
      return true
    }
    let mainBlockStart = ProcessInfo.processInfo.systemUptime
    defer {
      TypingDiagnostics.noteMainBlock(
        ms: (ProcessInfo.processInfo.systemUptime
          - mainBlockStart) * 1000)
    }
    pendingCommitCode = Rime.shared.getInputKeys()
    lastCommit = nil
    if code == XK_space || code == XK_Return {
      recordHighlightedSelectionRank()
      selectionCommittedPrefix = committedPrefixText()
    }
    // 由rime处理全部符号 (诊断分段同 tryHandleInputText)
    let engineStart = ProcessInfo.processInfo.systemUptime
    let handled = Rime.shared.inputKeyCode(code, modifier: modifier)
    let engineMs = (ProcessInfo.processInfo.systemUptime - engineStart) * 1000
    if engineMs > EnginePipelineState.stickyEngineMs {
      enginePipeline.setStickyAsync()
    }
    TypingDiagnostics.noteEngineInput(
      ms: engineMs,
      inputLength: max(pendingCommitCode.count, Rime.shared.getInputKeys().count))
    // 处理失败则返回 inputText
    guard handled else { return false }

    self.syncContext()
    if code == XK_space || code == XK_Return {
      flushSelectionPrefixIfCommitDroppedIt()
    }

    return true
  }

  /// 同步context: 主要是获取当前引擎提供的候选文字, 同时更新rime published属性 userInputKey。
  /// snapshot 非空时引擎读数已在后台抓齐 (长组字流水线),
  /// 主线程只做显示层重排/学习/统计; 为空时原地抓取
  /// (短组字同步路径, 抓取逻辑同一份 captureEngineSnapshot)。
  @MainActor
  internal func syncContext(snapshot providedSnapshot: EngineSnapshot? = nil) {
    let diagnosticsStart = ProcessInfo.processInfo.systemUptime
    self.pageIndex = 0
    self.candidateFetchToken += 1
    self.candidateFetchInFlightToken = nil
    self.candidateFetchExhausted = false
    let snapshot = providedSnapshot ?? captureEngineSnapshot()
    // 严格在 @MainActor 更新分页游标（P0-4），避免后台抓快照与主线程并发读写。
    self.fetchedCandidateEndIndex = snapshot.isComposing ? snapshot.candidates.count : 0
    if snapshot.firstWaveFillTriggered {
      firstWaveFillCount += 1
      firstWaveFillSubqueryCount +=
        snapshot.firstWaveFillSubqueries
    }
    if snapshot.firstWaveFillEligible {
      firstWaveFillEligibleCount += 1
    }
    if snapshot.firstWaveFillSkippedBacklog {
      firstWaveFillSkippedBacklogCount += 1
    }
    let diagnosticsInputLength = snapshot.inputKeys.count
    defer {
      TypingDiagnostics.noteSyncContext(
        ms: (ProcessInfo.processInfo.systemUptime - diagnosticsStart) * 1000,
        inputLength: diagnosticsInputLength,
        candidatePoolSize: snapshot.candidates.count,
        memoryWords: LearnedWordJournal.cachedCount)
      TypingDiagnostics.noteCandidateUpdate()
    }
    self.rimeContext = snapshot.context
    let userInputText = rimeContext?.composition?.preedit ?? ""
    let commitText = snapshot.commitText
    let candidates = snapshot.candidates
    // 已应用输入码镜像: 有积压时显示层读它, 不碰引擎。
    enginePipeline.setAppliedInputKeys(
      snapshot.isComposing ? snapshot.inputKeys : "")
    // 278 P0: InputState 与已应用快照同刻同步
    // (fullKeys/preedit 单一事实源); 空 -> 非空
    // 是新 composition (同串重打不认旧冻结/缓存
    // 对键之外的状态)。
    if inputState.fullKeys.isEmpty,
       !enginePipeline.appliedInputKeys.isEmpty {
      inputState.compositionID += 1
    }
    inputState.fullKeys = enginePipeline.appliedInputKeys
    inputState.preedit = userInputText
    // 270: 输入已变 (打字/退格/选段续组字) =
    // 新 composition, 旧冻结表失效; 同输入同步
    // (pin/forget 刷新已在入口清冻结) 不动。
    if enginePipeline.appliedInputKeys != expandedFrozenInput {
      clearExpandedFrozenTable()
    }
    pruneExpandedFillState(
      forInput: enginePipeline.appliedInputKeys)

    // 注意：commitText 值的修改需要在修改 userInputKey 之前，
    // 因为 userInputKey 是 @Published，观测其值时会用到 commitText，所以如果 commitText 值修改滞后，会造成读取 commitText 不正确

    // 如果输入状态不是待组字阶段, 则重置输入法
    if !snapshot.isComposing {
      self.commitText = commitText
      // 刚提交了一次选词: 立刻把用户词典学习落盘, 否则这次学习只在
      // 内存事务里, 键盘进程被系统杀掉就丢了 (第 12 轮第 1 项)。
      // 注意 getCommitText() 读一次就清 (RimeGetCommit 会 ResetCommitText),
      // 所以 commitText 非空只会在刚提交的这一次同步里出现, 不会重复落盘。
      if !commitText.isEmpty {
        // 262 上屏段计时三分段: flush/learn/assoc,
        // 尖峰定位到段 (用户: 上屏卡顿是主问题)。
        let commitDiagnosticsStart =
          ProcessInfo.processInfo.systemUptime
        var commitFlushMs: Double = 0
        var commitLearnStart = commitDiagnosticsStart
        var commitAssocStart = commitDiagnosticsStart
        defer {
          let now = ProcessInfo.processInfo.systemUptime
          TypingDiagnostics.noteCommit(
            ms: (now - commitDiagnosticsStart) * 1000)
          TypingDiagnostics.noteCommitBreakdown(
            flushMs: commitFlushMs,
            learnMs: max(0, (commitAssocStart - commitLearnStart) * 1000),
            assocMs: max(0, (now - commitAssocStart) * 1000))
        }
        // (第 14 轮第 5 项 a) 记下这次提交的 (输入码, 文字), 供退格撤销学习用。
        if !pendingCommitCode.isEmpty {
          lastCommit = (pendingCommitCode, commitText)
        }
        // 262: 提交时不再同步 F24 落盘 (LevelDB commit
        // 是上屏尖峰头号嫌疑), 改空闲合并落盘; shutdown/
        // 忘词仍立即 flush。flushMs 记调度本身耗时。
        scheduleDeferredUserDictionaryFlush()
        commitFlushMs =
          (ProcessInfo.processInfo.systemUptime - commitDiagnosticsStart) * 1000
        commitLearnStart = ProcessInfo.processInfo.systemUptime
        // 学习口径用清洗后的文字 (尾随标点去掉; 纯标点提交
        // 清洗后为空, 不记词、不成对、不断联想链)。文档插入
        // 仍用原始 commitText, 不受影响。
        let cleanedCommit = LearnedWordJournal.cleanedWord(commitText)
        // 本次 commit 是否已被分段记录覆盖 (点选逐段记过):
        // 是则整段不再重记记忆词/联想对子 (段与段的对子已记,
        // 整句进联想表只会污染预测)。空格/回车整段上屏没有
        // 分段账本, 走整段记录 (<=8 字才进日志)。
        let segmentTexts = recordedSegmentsThisComposition.map { $0.text }
          + (pendingSegmentSelection.map { [$0.text] } ?? [])
        let coveredBySegments = !segmentTexts.isEmpty
          && segmentTexts.joined() == cleanedCommit
        if coveredBySegments {
          // 先把已记的段账本转存 (reset 会清 recordedSegments),
          // 末段由 recordSegmentSelection 随后补上, 供退格撤销。
          lastCommitSegments = recordedSegmentsThisComposition
        } else {
          lastCommitSegments = []
          // 记忆词日志 (栖字个人词库): 上屏即记词/次数/真实时间。
          // 拼音取提交前候选注释 (九宫格注释是拼音), 校验不过就
          // 只记码。reset() 会清 suggestions, 必须在它之前取。
          if !pendingCommitCode.isEmpty, !cleanedCommit.isEmpty {
            let comment = suggestions.first { $0.text == commitText }?.subtitle
            LearnedWordJournal.record(
              word: cleanedCommit,
              code: pendingCommitCode,
              pinyin: comment.flatMap { PersonalDictionaryStore.normalizedPinyin($0) })
          }
          // 输入统计: 整段上屏一条事件 (分段覆盖时段事件已记,
          // 不走这里防重复)。名次取本次组字选中过的最差显示
          // 名次 (空格/回车上屏记的是高亮名次), 没选过按首选 1。
          if !cleanedCommit.isEmpty {
            let comment = suggestions.first { $0.text == commitText }?.subtitle
            recordStatsEvent(
              word: cleanedCommit,
              code: pendingCommitCode,
              pinyin: comment.flatMap { PersonalDictionaryStore.normalizedPinyin($0) },
              rank: pendingSelectionRank ?? 1,
              source: "whole")
          }
        }
        // (第 15 轮联想词) 记一对学习联想 (上一段 -> 这段), 再算本次提交
        // 的联想。顺序: 先记 previousCommitText, 再 reset() (它清掉旧的
        // 联想显示), 最后挂新联想——reset 里也清 kind, 所以新联想必须在
        // reset 之后挂。分段覆盖时对子已逐段记过, 这里只推进
        // 上一段 (recordSegmentSelection 随后会把它收敛到末段)。
        commitAssocStart = ProcessInfo.processInfo.systemUptime
        let prevCommit = freshPreviousCommitText()
        if !cleanedCommit.isEmpty {
          previousCommitText = cleanedCommit
          previousCommitAt = Date()
          if !coveredBySegments, let prev = prevCommit, prev != cleanedCommit {
            AssociationStore.recordLearnedPair(previous: prev, next: cleanedCommit)
          }
        }
        // 栖字上下文学习 (智能候选排序开时才学; 关 = 停学停排):
        // 名次取本次组字选中过的最差显示名次, 没选过按 1。
        // 必须在 reset() 之前消费, reset 会清
        // pendingSelectionRank。
        // 270 去双学: 分段选词已逐段 learn (recordSegment
        // Selection), 整段再 learn 一遍使内部对子双计、
        // 剂量与"选了几次"对不上。剂量口径定为: 分段
        // 上屏只学段 (每段一次), 整段/空格上屏只学整段
        // (一次), 二选一不叠加。
        if UserDefaults.hamster.smartCandidateRankingEnabled,
           !cleanedCommit.isEmpty, !coveredBySegments {
          ContextFreqStore.shared.learn(
            commitText: cleanedCommit,
            rank: pendingSelectionRank ?? 1,
            previousText: prevCommit)
        }
        pendingSelectionRank = nil
        invalidateFullParseShadowCache()
        self.reset()
        if !cleanedCommit.isEmpty {
          self.showAssociationSuggestions(afterCommit: cleanedCommit)
        }
        return
      }
      // 空提交 (只清组字、没有文字上屏): 不断联想链。以前
      // 这里清 previousCommitText, 提交福建省后按空格/标点
      // 再打厦门市就永远学不到对子; 链的时效由
      // freshPreviousCommitText 的 2 分钟窗口收口。
      self.reset()
      return
    }

    // userInputKey 发布推迟到 suggestions 落定后
    // (2026-12-26 324346462 拼音栏数字段定格根因):
    // 工具栏 sink 同步读 t9UserInputKey 派生拼音行,
    // 旧序先发 userInputKey 时 suggestions 还是上
    // 一键的表、preedit/剩余已是新串, 派生拿旧候
    // 选转新数字段全落空回退 3'24346'462, 之后
    // suggestions 更新不再触发拼音行重读, 数字段
    // 定格 (定格态派生本身正确 da'gei'ni'ma)。
    // commitText 仍须在 userInputKey 发布前赋值
    // (VC sink 读它), 故此处先落 commitText, 两条
    // 组字路径都在 setEngineSuggestions 后发布。
    self.commitText = commitText
    // 边栏快照保鲜 (Bug A 的另一半): 每次同步都用刚读的 preedit 重算
    // 剩余输入。只在列表生成时捕获 (#43) 不够: 两次点选之间的一次选词
    // 提交会让快照过期, 而 get_input 仍返回完整原始串,
    // sidebarRemainder() 的后缀校验拦不住过期快照, 边栏点选就会把
    // 已提交的音节当成剩余输入重敲。剩余为空时不覆盖 (保留 #43 的
    // 失效恢复: preedit 失效时仍可用旧快照重敲)。
    let sidebarFullKeys = snapshot.inputKeys
    let sidebarOffset = remainingInputOffset(fullKeys: sidebarFullKeys)
    if sidebarOffset <= sidebarFullKeys.count {
      let sidebarRemaining = String(sidebarFullKeys.dropFirst(sidebarOffset))
      if !sidebarRemaining.isEmpty {
        lastSidebarRemainder = (sidebarOffset, sidebarRemaining)
      }
    }
    // 常用语补全: 当前输入是某条常用语的前缀 (字母/拼音/九宫格数字码)
    // 时, 把整条短语挂在候选栏首位 (高亮 + “常用语”角标), 与引擎
    // 候选并列, 不替换它们。分页模式 (useContextPaging) 下候选栏
    // 不走 suggestions, 这里也不挂。preedit 是刚读的, 不是缓存。
    // 分页模式与滑动模式同一候选管线 (2026-12-24)。
    let phraseCandidate = self.phraseCompletionCandidate(preedit: userInputText)
    // 九宫格前缀候选 (第 8 轮): 引擎对完整输入一个候选都不给时,
    // 试试最长合法前缀 (影子查询在 captureEngineSnapshot)。
    // 正常有候选时不走这条路; 任何没拿到前缀候选的情况都清掉旧的前缀状态。
    // useContextPaging 模式下候选栏不走 suggestions, 这里也不跑。
    if candidates.isEmpty {
      partialWordSelections = [:]
      partialWordGeneration += 1
      enginePipeline.setPartialGeneration(partialWordGeneration)
      if let shadow = snapshot.prefixShadow {
        // 前缀影子已在抓快照时查好 (后台/同步同路),
        // 这里只落显示状态。
        isShowingPrefixCandidates = true
        prefixCandidateInput = shadow.prefix
        prefixCandidateTail = shadow.tail
        prefixCandidateFullInput = shadow.fullInput
        if let restored = shadow.restoredContext {
          self.rimeContext = restored
        }
        let prefixCandidates = shadow.candidates
        // 270 影子加权统一 (前缀路): 此前只有 demote+置顶,
        // 上下文/近期/journal 全缺。按主表序重跑: 上下文
        // 重排 -> 近期 -> 置顶/抑制 -> journal 组内加权
        // (码=前缀码); 只重排显示, 不动引擎高亮。
        let prefixContext = freshRecentContextText()
          + committedPrefixText()
        let boostedPrefix = applySessionRecencyBoost(
          applyContextRerank(
            prefixCandidates, prefix: prefixContext))
        // 前缀候选也走置顶显示重排 (只重排显示; 引擎里是完整输入、菜单为
        // 空, 高亮无处可移, 不动引擎)。
        let pinnedPrefix = applyLearnedShadowBoost(
          applyPinnedCandidates(demoteNonFullPinyinAndEmoji(boostedPrefix, remainingInput: prefixCandidateInput), code: prefixCandidateInput, moveHighlight: false, preedit: userInputText),
          prefixKeys: prefixCandidateInput)
        // 精确候选为空正是打错一位的典型现场: 九键容错变体
        // 候选追加在前缀候选之后 (见 NineKeyTolerance)。
        // 281: 前缀路纠错同样走统一 idle 延迟
        // (includePartial/FullParse=false, 只调度纠错;
        // 预取在前缀态自 guard 跳过)。
        scheduleShadowWaves(
          exact: pinnedPrefix, fullKeys: sidebarFullKeys,
          remainingKeys: sidebarRemainder(
            fullKeys: sidebarFullKeys).remainingKeys,
          preedit: userInputText,
          includePartial: false, includeFullParse: false,
          toleranceExact: pinnedPrefix)
        // 前缀候选也过终局分区 (按完整切分判类: 精确
        // 前缀在异读/准入尾前; 无 class0 时常用语可
        // 打头, 有 class0 时排其后)。
        let pinnedTexts = pinnedCandidateTexts(
          matchingCodes: [prefixCandidateInput])
        let exemptTexts = learnedExemptWords(
          matchingCodes: [prefixCandidateInput, sidebarFullKeys])
        self.setEngineSuggestions(
          Self.enforceFullCoverageBeforePrefix(
            self.withPhraseCandidate(
              phraseCandidate, prependedTo: pinnedPrefix),
            preedit: userInputText, pinnedTexts: pinnedTexts,
            remainingKeys: prefixCandidateInput,
            exemptTexts: exemptTexts,
            learnedStrongCounts: learnedStrongCounts(
              matchingCodes: [prefixCandidateInput, sidebarFullKeys])),
          preedit: userInputText, pinnedTexts: pinnedTexts,
          remainingKeys: prefixCandidateInput,
          exemptTexts: exemptTexts)
        // suggestions 落定后才发布 userInputKey, 拼音
        // 行同步派生读到同帧候选 (见上方赋值顺序注)。
        self.userInputKey = userInputText
        return
      }
    }
    self.isShowingPrefixCandidates = false
    self.prefixCandidateInput = ""
    self.prefixCandidateTail = ""
    self.prefixCandidateFullInput = ""
    // 候选管线顺序: 上下文重排 (智能候选排序) -> 置顶/降权/
    // 删除 (置顶优先于上下文) -> Emoji 联想追加 -> 常用语
    // 补全挂最前。显示与引擎下标靠 CandidateSuggestion.index
    // 映射, 点选/忘词/置顶都已按 index 走, 重排不串位。
    let prefix = freshRecentContextText() + committedPrefixText()
    let rerankSegments = Self.displaySegments(
      preedit: userInputText, candidates: candidates).segments
    // 假完整候选跳过 (2026-12-22 用户拍板): 九键末音节只对首字母
    // 键、尾巴没吃完的候选 (zuo'bu'wan -> 坐不住), 有全覆盖候选
    // 时从显示名单摘掉。引擎侧同规则补丁已进 LibrimeKit main,
    // 待下次打 tag 后本层自动冗余无害。rig 813: 失败 30->30,
    // broke 0, top5 假槽 213->45。
    let remainingKeys = sidebarRemainder(fullKeys: sidebarFullKeys).remainingKeys
    // 诊断分段: 四层显示重排 (假完整/触点/上下文/全拼
    // 沉底) 与置顶层分别计时, 候选上限 100 时每层都
    // 全名单扫一遍, 是 syncContext 的主要自有成本。
    let reranked = TypingDiagnostics.measure(TypingDiagnostics.noteRerankPipeline) {
      demoteNonFullPinyinAndEmoji(
        applyContextRerank(
          applyTouchBiasRerank(
            filterFakeCompleteCandidates(candidates, remainingInput: remainingKeys),
            input: sidebarFullKeys),
          prefix: prefix, segments: rerankSegments),
        remainingInput: remainingKeys, preedit: userInputText)
    }
    // 输入码复用上面边栏快照刚读的 sidebarFullKeys (中间没动
    // 引擎, 值相同), 每键少一次 getInputKeys; remainingKeys
    // 同理传入置顶层, 不在里面再读一次 sidebarRemainder。
    // 会话近期加权 (遗忘 ⊂ 遗忘掉后半段): 在置顶层
    // 之前, 用户显式置顶仍优先; 高亮随后对齐首位。
    // 生僻字/豆腐块降权在近期加权之后 (近期词里的
    // 生僻字不借加权上位), 置顶层之前 (置顶豁免)。
    // 统一显示切分: 数字码段转字母段后喂生僻/分级/
    // 准入门与段数判定, 不再把原始数字段切片喂门
    // (真机分区/门 no-op 而评测字母段全过的根因)。
    // 270 卡顿: 与上方 rerankSegments 同参同果,
    // 复用不重算 displaySegments。
    let segmentList = rerankSegments
    // 有效段数判长/短组字: 无空格数字串段表只剩
    // 1 段时用候选推段数, 否则长句走短组字分区、
    // 微信分组整条不触发 (整句→单字→整句真机表)。
    let effectiveSegments = Self.effectiveSegmentCount(
      preedit: userInputText, candidates: candidates)
    let recencyBoosted = applyRareCharDemotion(
      applySessionRecencyBoost(
        reranked, remainingSegments: effectiveSegments),
      matchingCodes: [sidebarFullKeys, remainingKeys],
      segments: segmentList)
    let pinned = TypingDiagnostics.measure(TypingDiagnostics.notePinnedLayer) {
      applyPinnedCandidates(
        recencyBoosted, code: sidebarFullKeys, moveHighlight: true,
        remainingKeys: remainingKeys, preedit: userInputText)
    }
    // 276: 容错调度推迟到发布后、整音节/短词影子
    // 之后入队 (见 syncContext 末尾), settled 合并序
    // 与 275 快照内影子先行一致, 纠错波最后。
    let learnedBoosted = applyLearnedSelectionBoost(
      pinned, code: sidebarFullKeys, remainingKeys: remainingKeys,
      remainingSegments: effectiveSegments)
    // 精确全拼必须领衔 (wo/de 单音节、y'ge/r'guo 两段
    // 同理): 近期/学习/置顶层在全拼分区之后跑, 可能把
    // 简拼词 (我们/说过) 顶到精确候选 (我/如果) 前面,
    // 末尾再过一遍全拼分区兜底。长组字 (>=5 段) 走
    // 微信式布局, 不在此重排。
    // 末尾全拼分区后再过一遍生僻降权: 分区会把生僻
    // 精确单字 (que'shi 的湸) 提回首位, 之前的降权
    // 等于白做。常用精确单字 tier0 不受影响, 学过豁免。
    let boostedPinned = (1...4).contains(effectiveSegments)
      ? applyAdmissionGate(
          applyDictTierGate(
            demoteNonFullPinyinAndEmoji(
              learnedBoosted, remainingInput: remainingKeys,
              preedit: userInputText,
              matchCodes: [sidebarFullKeys, remainingKeys]),
            remainingInput: remainingKeys,
            matchingCodes: [sidebarFullKeys, remainingKeys],
            segments: segmentList),
          matchingCodes: [sidebarFullKeys, remainingKeys],
          segments: segmentList)
      : learnedBoosted
    // 分段短词优先 (见 PartialWordCandidates): 后台
    // 快照已带影子结果就当场混排; 同步路径 (选词后)
    // 调度后台影子合并, 主线程不查引擎。
    partialWordSelections = [:]
    // 默认整音节影子整句并入 exact (登记 -4 回放):
    // 终局分区 class0 压简拼对齐 class1, 边栏/顶部
    // 随 suggestions 里的整音节证据改 jiu 口径。短
    // 词影子混排/微信布局在此之后, 整句组认它。
    let exactWithFullParse = snapshot.fullParseShadow.map {
      applyFullParseShadow(
        $0, into: boostedPinned, fullKeys: sidebarFullKeys)
    } ?? boostedPinned
    // 影子候选学习/近期加权 (2026-12-27 符号栏选 6 次
    // rank 恒 6): 学习日志写入正常 (count 6 双码),
    // 但 applyLearnedSelectionBoost/近期加权都在影子
    // 合并之前跑, 影子独有候选 (组合词/替代读法
    // exact, index=-4) 后到合并、终局分区类内保序,
    // 永远吃不到加权; 引擎词靠 userdb 还能升, 组合词
    // 直上屏不经 userdb, 两条学习路全断。合并后同
    // 口径再过一遍 (对已加权 exact 幂等: 强学习已
    // 领衔/一次学习已第 2 位时重跑不变)。
    let shadowBoosted = snapshot.fullParseShadow == nil
      ? exactWithFullParse
      : applyLearnedSelectionBoost(
          applySessionRecencyBoost(
            exactWithFullParse,
            remainingSegments: effectiveSegments),
          code: sidebarFullKeys, remainingKeys: remainingKeys,
          remainingSegments: effectiveSegments)
    let withPartial: [CandidateSuggestion]
    if let partialShadow = snapshot.partialShadow {
      partialWordGeneration += 1
      enginePipeline.setPartialGeneration(partialWordGeneration)
      withPartial = applyPartialWordShadow(
        partialShadow, into: shadowBoosted,
        fullKeys: sidebarFullKeys, preedit: userInputText)
    } else {
      // 277: 短词影子调度移至 syncContext 尾部统一入口
      // (urgent 后合并延迟, 见 scheduleShadowWaves)。
      // 长组字即使影子还没回来 (积压跳过/同步路径),
      // 先按微信式布局封顶长句, 短词随后异步混入,
      // 不闪一排整句再重排。
      let segments = effectiveSegments
      withPartial = Self.isLongComposition(
        remainingSegments: segments)
        ? Self.weChatCandidateLayout(
            exact: shadowBoosted, prefixWords: [],
            remainingSegments: segments,
            segments: segmentList,
            exemptWords: learnedExemptWords(
              matchingCodes: [sidebarFullKeys, remainingKeys]))
        : shadowBoosted
    }
    let withEmoji = appendingEmojiAssociation(to: withPartial)
    // 终局类分区: 所有重排层 (学习/近期/上下文/触点/
    // 分级/影子/emoji 联想) 之后最后一道; 常用语补全
    // 一并进分区安置 (有 class0 不打头), 不再分区后
    // 前置重排。置顶按码匹配后声明越级。
    let pinnedTexts = pinnedCandidateTexts(
      matchingCodes: [sidebarFullKeys, remainingKeys])
    let exemptTexts = learnedExemptWords(
      matchingCodes: [sidebarFullKeys, remainingKeys])
    let enforced = Self.enforceFullCoverageBeforePrefix(
      self.withPhraseCandidate(
        phraseCandidate, prependedTo: withEmoji),
      preedit: userInputText, pinnedTexts: pinnedTexts,
      remainingKeys: remainingKeys, exemptTexts: exemptTexts,
      learnedStrongCounts: learnedStrongCounts(
        matchingCodes: [sidebarFullKeys, remainingKeys]))
    self.setEngineSuggestions(
      enforced, preedit: userInputText,
      pinnedTexts: pinnedTexts, remainingKeys: remainingKeys,
      exemptTexts: exemptTexts)
    // 重排/置顶后显示首位可能不是引擎 #1: 把引擎高亮对齐到
    // 显示首位, 空格上屏的才是用户看到的首选 (只改高亮,
    // 不提交不学习; 已对齐时无操作)。
    TypingDiagnostics.measure(TypingDiagnostics.noteAlignHighlight) {
      alignEngineHighlightToDisplayFirst()
    }
    // suggestions/高亮落定后才发布 userInputKey:
    // 工具栏/展开面板 sink 同步读 t9UserInputKey,
    // 必须与本帧候选同源 (324346462 数字段定格)。
    self.userInputKey = userInputText
    // 281: 影子/纠错统一 idle 调度入口 (预取随
    // idle 到期)。首波 exact 已发布, 影子停顿后
    // 才建单波; 合并守卫认代数/urgent 不变。
    scheduleShadowWaves(
      exact: shadowBoosted, fullParseExact: candidates,
      fullKeys: sidebarFullKeys,
      remainingKeys: remainingKeys, preedit: userInputText,
      includePartial: snapshot.partialShadow == nil,
      // 282: 首波补位只查了前 2 读法时 idle 单波
      // 仍补全剩余读法 (部分结果未入缓存, 合并
      // 去重不重复候选); 补位查全/缓存命中才跳过。
      includeFullParse: snapshot.fullParseShadow == nil
        || snapshot.firstWaveFillPartial,
      toleranceExact: pinned)
  }

  /// 记高亮候选的显示名次 (空格/回车上屏用)。高亮标志是
  /// candidateListLimit 按菜单高亮算的 isAutocomplete, 置顶/
  /// 重排移动高亮后 applyPinnedCandidates/align 会重算它。
  @MainActor
  func recordHighlightedSelectionRank() {
    var rank = 0
    for suggestion in suggestions where suggestion.index >= 0 {
      rank += 1
      if suggestion.isAutocomplete {
        pendingSelectionRank = max(pendingSelectionRank ?? rank, rank)
        return
      }
    }
  }

  /// 假完整候选过滤 (九键): 候选注释音节 >=2, 最优匹配路径里
  /// 末音节只用了首字母键且消耗 < 剩余输入全长, 且名单里存在
  /// 全覆盖候选 (音节全拼/简拼混合吃满剩余输入) 时摘掉。
  /// 置顶/提升词豁免 (学习词不跳)。26 键输入非纯数字直接放行。
  @MainActor
  private func filterFakeCompleteCandidates(_ candidates: [CandidateSuggestion], remainingInput: String) -> [CandidateSuggestion] {
    let input = Array(remainingInput)
    guard input.count >= 4, input.allSatisfy({ $0 >= "2" && $0 <= "9" }),
          candidates.count > 1 else { return candidates }
    // 音节 -> 九键数字串; 注释无拼音/含非字母时返回 nil (不判)。
    // 不跟手优化: 旧实现每候选新建 26 项字母->数字字典 +
    // lowercased/split/filter 三轮字符串分配, 候选上限 100
    // 时每键上百次。现单趟标量扫描直接出数字串, 字典用
    // 类级静态表。语义与旧实现一致: 大写转小写, 空格/\'
    // 分隔音节, 其余字符丢弃, 滤空的音节段使整条不判。
    func syllableDigits(_ subtitle: String?) -> [[Character]]? {
      guard let subtitle, !subtitle.isEmpty else { return nil }
      var syllables: [[Character]] = []
      var current: [Character] = []
      var segmentHasNonLetter = false
      func endSegment() -> Bool {
        if current.isEmpty {
          // 段里只有非字母字符 (如 ［) 滤空 -> 不判;
          // 纯分隔符产生的空段与旧 split 一样跳过。
          return !segmentHasNonLetter
        }
        syllables.append(current)
        current = []
        segmentHasNonLetter = false
        return true
      }
      for scalar in subtitle.unicodeScalars {
        switch scalar.value {
        case 0x20, 0x27: // 空格 / '
          guard endSegment() else { return nil }
        case 0x41...0x5A, 0x61...0x7A: // A-Z a-z
          let lower = Character(UnicodeScalar(
            scalar.value >= 0x61 ? scalar.value : scalar.value + 32)!)
          guard let digit = Self.pinyinInitialDigitMap[lower] else { return nil }
          current.append(digit)
        default:
          segmentHasNonLetter = true
        }
      }
      guard endSegment(), syllables.count >= 2 else { return nil }
      return syllables
    }
    // DP: 每音节取全拼数字或首字母数字, 顺序匹配输入前缀,
    // 返回 (最大消耗, 该路径末音节是否简拼, 是否全覆盖)。
    // 状态用定长数组 (消耗 0...input.count) 代替字典。
    func coverage(_ syllables: [[Character]]) -> (consumed: Int, lastShortened: Bool, full: Bool) {
      // states[pos]: -1 不可达, 0 末音节全拼, 1 末音节简拼
      // (非末音节恒记 0, 与旧实现一致)。
      var states = [Int8](repeating: -1, count: input.count + 1)
      states[0] = 0
      for (i, syl) in syllables.enumerated() {
        var next = [Int8](repeating: -1, count: input.count + 1)
        let isLast = i == syllables.count - 1
        for pos in 0...input.count where states[pos] >= 0 {
          // 全拼选项
          let fullEnd = pos + syl.count
          if fullEnd <= input.count,
             zip(syl, input[pos..<fullEnd]).allSatisfy({ $0 == $1 }) {
            // 同消耗全拼优先于简拼 (旧实现同口径)。
            next[fullEnd] = 0
          }
          // 首字母简拼选项 (音节长 >1 时)
          if syl.count > 1 {
            let shortEnd = pos + 1
            if shortEnd <= input.count, input[pos] == syl[0],
               next[shortEnd] < 0 {
              next[shortEnd] = isLast ? 1 : 0
            }
          }
        }
        if next.allSatisfy({ $0 < 0 }) { return (0, false, false) }
        states = next
      }
      // 末简拼最佳消耗 vs 末全拼最佳消耗: 假完整是前者不输后者
      // (正在查 两条路都吃 9 位); 诚实部分 (左部 全拼吃 5 >
      // 简拼吃 4) 不误伤。
      var bestShortened = 0
      var bestFullLast = 0
      var best = 0
      for pos in 0...input.count where states[pos] >= 0 {
        best = max(best, pos)
        if states[pos] == 1 {
          bestShortened = max(bestShortened, pos)
        } else {
          bestFullLast = max(bestFullLast, pos)
        }
      }
      return (bestShortened, bestShortened > 0 && bestShortened >= bestFullLast, best == input.count)
    }
    let coverages = candidates.map { syllableDigits($0.subtitle).map(coverage) }
    guard coverages.contains(where: { $0?.full == true }) else { return candidates }
    // 置顶/提升豁免名单只在真有假完整候选时才读
    // (旧实现每键都读一遍覆盖层 UserDefaults+解码缓存校验)。
    let hasFake = coverages.contains {
      guard let cov = $0 else { return false }
      return !cov.full && cov.lastShortened && cov.consumed > 0
        && cov.consumed < input.count
    }
    guard hasFake else { return candidates }
    let exempt = Set(PersonalDictionaryStore.loadOverlays()
      .filter { $0.level == .pinned || $0.level == .boosted }
      .map { $0.word })
    let filtered = zip(candidates, coverages).filter { candidate, cov in
      guard let cov, !cov.full, cov.lastShortened, cov.consumed > 0,
            cov.consumed < input.count else { return true }
      return exempt.contains(candidate.text)
    }.map { $0.0 }
    // 全摘光不成立 (全覆盖候选必留), 兜底防注释异常。
    return filtered.isEmpty ? candidates : filtered
  }

  /// 全拼优先 + emoji 沉底 (显示层稳定分区):
  /// 用户口径——只有末音节可只读声母, 非末音节只读
  /// 声母的候选 (一套 yi'tao 之于 w'tao) 不该靠词频
  /// 压在前面。判定与分区在纯函数
  /// rankFullPinyinCandidates, 这里只供学过词豁免名单。
  @MainActor
  private func demoteNonFullPinyinAndEmoji(
    _ candidates: [CandidateSuggestion], remainingInput: String,
    preedit: String? = nil, matchCodes: [String] = []
  ) -> [CandidateSuggestion] {
    // 学过豁免绑 (词, 码): 只对当前输入码学过的词免
    // 摘除, 同词在别的码下出现不借豁免 (审计 5)。
    let codes = matchCodes.isEmpty ? [remainingInput] : matchCodes
    return Self.rankFullPinyinCandidates(
      candidates, remainingInput: remainingInput, preedit: preedit,
      exemptWords: { learnedExemptWords(matchingCodes: codes) })
  }

  /// 全拼优先分区 (纯函数, 可单测):
  /// - 全覆盖 (每音节全拼吃满输入) / 合规 (仅末音节
  ///   简拼、整串声母简拼、分段候选) / 不判 / 学过词
  ///   豁免: 第一组, 相对序不变。
  /// - 非末音节只读声母: 降到第一组之后; 其中声母
  ///   字母与 preedit 切分段不一致的 (w'tao 里的
  ///   yi'tao 一套、zai'tan 再谈, 九键同键异母) 再降
  ///   一档, 排在声母对齐的 wo'tao 我套之后——整表都
  ///   是非末简拼时 (w'tao 无合规候选) 靠这一档分序,
  ///   旧实现无合规候选就整表不降, 一套靠词频居首。
  /// - 有全覆盖候选且合规候选 >=3 时, 非末简拼候选
  ///   直接摘掉 (学过词豁免): 首屏已有足够全拼选择,
  ///   不让简拼混打候选占位; 合规不足时只降不摘,
  ///   仍可手动选并学习豁免。
  /// - 纯 emoji/符号候选沉底 (原口径不变)。
  static func rankFullPinyinCandidates(
    _ candidates: [CandidateSuggestion], remainingInput: String,
    preedit: String?, exemptWords: () -> Set<String>
  ) -> [CandidateSuggestion] {
    guard candidates.count > 1 else { return candidates }
    let input = Array(remainingInput.lowercased().filter { $0 != "'" })
    let isDigits = !input.isEmpty && input.allSatisfy { $0 >= "2" && $0 <= "9" }
    let isLetters = !input.isEmpty && input.allSatisfy { $0 >= "a" && $0 <= "z" }
    // preedit 剩余切分段 (w'tao -> ["w", "tao"]): 单字母段
    // 是引擎选定的声母读法, 候选该音节声母须与它一致。
    // 只取尾部剩余段, 已选定的中文前导 (我ma) 不进切分,
    // 否则整串被当成一个段, 精确单字永远判不出来。
    // 九键真机 preedit 是数字码段 (96 32 94): 先经
    // displaySegments 转字母段 (高亮/首个精确候选注释,
    // 与顶部拼音同源) 再逐段对齐, 否则数字段下
    // segmentAligned 恒假, 精确全覆盖词被打进 rest、
    // 前缀补全词反居首 (我打压我打字, build-239 根因)。
    // 无 preedit 时拿剩余数字码当无空格数字段切分。
    let segmentPreedit = (preedit?.isEmpty == false)
      ? (preedit ?? "") : remainingInput
    let segments = Self.displaySegments(
      preedit: segmentPreedit, candidates: candidates).segments
    // tier: 0 合规组, 1 非末简拼声母对齐,
    // 2 非末简拼声母不对齐, 3 emoji/符号。
    var tiers: [Int] = []
    tiers.reserveCapacity(candidates.count)
    var initialMismatches: [Bool] = []
    var fullCoverageCount = 0
    var compliantCount = 0
    var exempt: Set<String>?
    for candidate in candidates {
      if Self.isEmojiOrSymbolCandidate(candidate.text) {
        tiers.append(3)
        initialMismatches.append(false)
        continue
      }
      let verdict = (isDigits || isLetters)
        ? Self.fullPinyinVerdict(
            subtitle: candidate.subtitle, text: candidate.text,
            input: input, isDigits: isDigits, segments: segments)
        : FullPinyinVerdict(kind: .unjudged, initialMismatch: false)
      // 声母与切分段不对齐 (w'm 的这么/一年): 不管
      // DP 判合规还是不判, 都降到 tier2; 学过词豁免。
      // 纯简拼输入时有声母全对候选则直接摘 (见下)。
      if verdict.initialMismatch {
        if exempt == nil { exempt = exemptWords() }
        if exempt?.contains(candidate.text) == true {
          initialMismatches.append(false)
        } else {
          initialMismatches.append(true)
          tiers.append(2)
          continue
        }
      } else {
        initialMismatches.append(false)
      }
      switch verdict.kind {
      case .fullCoverage:
        fullCoverageCount += 1
        compliantCount += 1
        tiers.append(0)
      case .compliant:
        compliantCount += 1
        tiers.append(0)
      case .unjudged:
        tiers.append(0)
      case .nonFinalInitialOnly:
        if exempt == nil { exempt = exemptWords() }
        if exempt?.contains(candidate.text) == true {
          tiers.append(0)
        } else {
          tiers.append(verdict.initialMismatch ? 2 : 1)
        }
      }
    }
    // 数字段切分 (九键未选定拼音段, preedit 是数字):
    // 通用类规则——注释音节的 T9 码拼起来与输入数字
    // 全等 = 精确全覆盖 (33 的 de=的/地/得), 精确单字
    // 领衔、精确词随后; 码以输入为前缀的补全词再后;
    // 其余 (只对声母键的简拼/异读) 沉后。字母段对齐
    // 分区覆盖不到数字段时靠这条兜底, 不限某个音节。
    if isDigits {
      let digits = String(input)
      func t9Code(_ syllable: String) -> String {
        let map: [Character: Character] = [
          "a": "2", "b": "2", "c": "2", "d": "3", "e": "3",
          "f": "3", "g": "4", "h": "4", "i": "4", "j": "5",
          "k": "5", "l": "5", "m": "6", "n": "6", "o": "6",
          "p": "7", "q": "7", "r": "7", "s": "7", "t": "8",
          "u": "8", "v": "8", "w": "9", "x": "9", "y": "9",
          "z": "9",
        ]
        return String(syllable.compactMap { map[$0] })
      }
      func codeOf(_ candidate: CandidateSuggestion) -> String {
        Self.normalizedAnnotationSyllables(candidate.subtitle)
          .map { t9Code($0) }
          .joined()
      }
      func syllablesOf(
        _ candidate: CandidateSuggestion
      ) -> [String] {
        Self.normalizedAnnotationSyllables(candidate.subtitle)
      }
      // 注释音节与切分段逐个对齐 (全等或段为音节前缀);
      // 数字同码但段不对齐 (内容 的/美容的) 不对齐。
      func segmentAligned(
        _ candidate: CandidateSuggestion
      ) -> Bool {
        let syllables = syllablesOf(candidate)
        guard syllables.count == segments.count,
              !segments.isEmpty,
              segments.allSatisfy({ segment in
                segment.allSatisfy { $0 >= "a" && $0 <= "z" }
              })
        else { return false }
        return zip(segments, syllables).allSatisfy {
          $1 == $0 || $1.hasPrefix($0)
        }
      }
      // 尾助词补全收紧 (审计 2): 只有末段是声母简拼
      // 对上助词时才可领衔 (shi'pin'jie'd 的视频里的
      // d->的), 或本身是逐段精确的助词词 (shao'ba
      // 少吧)。数字段必须逐段验读音: 内容 的
      // (nei'rong'de) 与美容的 (mei'rong'de) 九键同码
      // 但首段不对齐, 不进同一助词组。无注释助词补全
      // 单列, 排已核验精确之后, 不越 verified exact。
      // 返回 1=已核验助词, 2=无注释声母补全, 0=否。
      func particleKind(
        _ candidate: CandidateSuggestion
      ) -> Int {
        guard segments.count >= 2,
              candidate.text.count == segments.count,
              let last = candidate.text.last,
              let reading = Self.tailParticleReadings[last],
              let lastSegment = segments.last
        else { return 0 }
        let syllables = syllablesOf(candidate)
        if syllables.isEmpty {
          return Self.isUnannotatedParticleAbbreviation(
            candidate, segments: segments) ? 2 : 0
        }
        guard syllables.count == segments.count,
              segmentAligned(candidate),
              let lastSyllable = syllables.last
        else { return 0 }
        let exactParticle = syllables == segments
        let finalAbbreviation = lastSyllable != lastSegment
          && lastSyllable.hasPrefix(lastSegment)
          && lastSegment.first == reading.first
        return exactParticle || finalAbbreviation ? 1 : 0
      }
      var exactSingles: [CandidateSuggestion] = []
      var particleWords: [CandidateSuggestion] = []
      var unannotatedParticleWords: [CandidateSuggestion] = []
      var exactWords: [CandidateSuggestion] = []
      var completions: [CandidateSuggestion] = []
      var rest: [CandidateSuggestion] = []
      var emoji: [CandidateSuggestion] = []
      // 音节边界集: 段长累积 (hou3+xuan4+ci2 -> 3/7/9)。
      // 注释码是输入真前缀但切在音节中间的候选 (购物啊
      // 码长 6 切在 xuan 中间) 是九键撞码垃圾: 点选会留
      // 幻影残段。有精确全覆盖候选时直接摘除, 学过豁免。
      var segmentBoundaries = Set<Int>()
      var boundaryAcc = 0
      for segment in segments {
        boundaryAcc += segment.count
        segmentBoundaries.insert(boundaryAcc)
      }
      let hasExactWord = candidates.contains {
        $0.text.count >= 2 && codeOf($0) == digits
      }
      for candidate in candidates {
        if Self.isEmojiOrSymbolCandidate(candidate.text) {
          emoji.append(candidate)
          continue
        }
        let code = codeOf(candidate)
        if hasExactWord, !code.isEmpty, code.count < digits.count,
           digits.hasPrefix(code),
           !segmentBoundaries.contains(code.count) {
          if exempt == nil { exempt = exemptWords() }
          if exempt?.contains(candidate.text) != true {
            continue
          }
        }
        if particleKind(candidate) == 1 {
          particleWords.append(candidate)
        } else if particleKind(candidate) == 2 {
          unannotatedParticleWords.append(candidate)
        } else if code.isEmpty, segments.count >= 2,
                  candidate.text.count == segments.count {
          // 无注释全覆盖 (拼音兰 pin'yin'lan 整句组字常无
          // 注释): 字数吃满段数即全覆盖精确, 必须压过
          // 前缀词 (拼音 只吃两段)。旧口径 code 空进 rest,
          // 前缀词靠引擎序占首位 (2026-12-24)。
          exactWords.append(candidate)
        } else if code == digits, !code.isEmpty {
          if candidate.text.count == 1 {
            exactSingles.append(candidate)
          } else if segments.count >= 2,
                    segments.allSatisfy({
                      pinyinToT9Mapping[$0] != nil
                    }),
                    syllablesOf(candidate) != segments {
            // 段表已是完整音节切分 (dai'bing'gan/
            // mei'rong'de) 时, exact 异切分候选
            // (黛比你好 dai'bi'ni'hao/内容 的) 不是
            // 默认切分: 不进精确词组领衔, 沉 rest
            // 排在段表对齐 exact 之后 (终局分区 B 层
            // 仍判 class0 进前组, 只不在组头)。段表
            // 含简拼段 (d'tian) 时默认切分未定, 各
            // exact 切分同进精确词组按引擎序排
            // (符号 fu'hao raw2 领衔, 不被段对齐
            // 评分把 dui/du 切分顶到前面)。
            rest.append(candidate)
          } else {
            exactWords.append(candidate)
          }
        } else if !code.isEmpty, code.hasPrefix(digits) {
          completions.append(candidate)
        } else {
          rest.append(candidate)
        }
      }
      if !exactSingles.isEmpty || !exactWords.isEmpty
        || !particleWords.isEmpty
        || !unannotatedParticleWords.isEmpty {
        // 单音节精确单字仍占前 3 (de/bu/shao); 多段或
        // 长数字串时全覆盖精确词领衔, 部分覆盖单字随后
        // (2026-12-24 que'shi: 生僻单字湸靠精确单字
        // 身份压在确实前面)。助词补全仍最前。
        if segments.count <= 1 && digits.count < 5 {
          return Array(exactSingles.prefix(3)) + particleWords
            + exactWords + completions
            + Array(exactSingles.dropFirst(3)) + rest + emoji
        }
        // 已核验助词/精确在前, 无注释助词补全随后
        // (不越 verified exact), 再单字/补全/其余。
        return particleWords + exactWords
          + unannotatedParticleWords + exactSingles
          + completions + rest + emoji
      }
      // 275 (code-audit P0-2): exact/助词全空但有 B
      // 类尾段补全时返回 completions + rest, 不再
      // 整组丢弃落穿——967 无 exact, 我是/我去本已
      // 算进 completions, 旧返回条件全空把它丢掉,
      // 后面字母段分区因段表数字单段不触发, 学习序
      // 的哟原样首位。无注释全长候选已在上进
      // exactWords (字数吃满段数), 不在 rest 里被
      // 误沉; 长码 (>6 位) 保旧落穿, 纠错/长句
      // 分区口径不变。C/D 次序由终局数字覆盖桶收口。
      if digits.count <= 6, !completions.isEmpty {
        return completions + rest + emoji
      }
    }
    // 逐段对齐分区 (1-4 段字母切分, 通用口径): 旧 tier
    // 只看剩余码的 DP 对齐, 不看切分段——ma 的没错
    // (mei'cuo 声母 m/c 对九键 62) 被判整串简拼合规、
    // y'ge 的这个 (zhe 吃满 943) 被判补全合规、一点/
    // 知道无 DP 路径被判不判 tier0, 全部压在精确候选
    // (吗/一个) 前面。现按注释音节与切分段逐个比:
    // 精确 (音节==段) > 简拼/前缀 (音节以段开头, 如
    // y->yi、zh->zhe、ma->mai) > 只对声母 (ma 的
    // mei、de 的 da) > 不对齐 (y'ge 的 zhe、ma 的 na)。
    // 全段对齐组领衔 (组内全覆盖 > 前缀词 > 补全词,
    // 精确段多者先); 单音节精确单字占前 3 位, 简拼/
    // 补全词随后, 其余精确单字再跟上 (既有口径)。
    // 无注释/注释音节数与字数对不上的候选不判: 排在
    // 对齐组之后、不对齐组之前, 不许靠不判占首位;
    // 单音节全拼时无注释单字 (注释为空的吗/这) 排在
    // 精确单字之后、补全词之前——已证伪的简拼词
    // (没错) 不能压过它。学过词豁免只升到对齐组尾,
    // 永不越过精确/对齐候选。emoji 沉底不变。
    if (1...4).contains(segments.count),
       segments.allSatisfy({ segment in
         !segment.isEmpty && segment.allSatisfy {
           $0 >= "a" && $0 <= "z"
         }
       }) {
      // 注释音节解析: 只留拼音字母 (带调字母归一到
      // 基础字母, ü->v), 其余字符 (［］空格'声调数字)
      // 都是分隔符; 空注释/纯中文注释解析为空 = 不判。
      func annotationSyllables(_ subtitle: String?) -> [String] {
        guard let subtitle else { return [] }
        var syllables: [String] = []
        var current = ""
        func flush() {
          if !current.isEmpty {
            syllables.append(current)
            current = ""
          }
        }
        for scalar in subtitle.unicodeScalars {
          switch scalar.value {
          case 0x61...0x7A:
            current.unicodeScalars.append(scalar)
          case 0x41...0x5A:
            current.unicodeScalars.append(
              UnicodeScalar(scalar.value + 32)!)
          case 0xE0...0xE5, 0xC0...0xC5: // à-å À-Å
            current.append("a")
          case 0xE8...0xEB, 0xC8...0xCB:
            current.append("e")
          case 0xEC...0xEF, 0xCC...0xCF:
            current.append("i")
          case 0xF2...0xF6, 0xD2...0xD6:
            current.append("o")
          case 0xF9...0xFB, 0xD9...0xDB:
            current.append("u")
          case 0x101, 0x100, 0x1CE, 0x1CD:
            current.append("a")
          case 0x113, 0x112, 0x11B, 0x11A:
            current.append("e")
          case 0x12B, 0x12A, 0x1D0, 0x1CF:
            current.append("i")
          case 0x14D, 0x14C, 0x1D2, 0x1D1:
            current.append("o")
          case 0x16B, 0x16A, 0x1D4, 0x1D3:
            current.append("u")
          case 0xFC, 0xDC, 0x1D6, 0x1D8, 0x1DA, 0x1DC:
            current.append("v")
          default:
            flush()
          }
        }
        flush()
        return syllables
      }
      func initialOf(_ syllable: String) -> String {
        for digraph in ["zh", "ch", "sh"]
        where syllable.hasPrefix(digraph) {
          return digraph
        }
        return String(syllable.prefix(1))
      }
      // 段-音节匹配档: 3 精确, 2 简拼/前缀,
      // 1 只对声母, 0 不对齐。
      func matchClass(segment: String, syllable: String) -> Int {
        if syllable == segment { return 3 }
        if syllable.hasPrefix(segment) { return 2 }
        if segment.count >= 2,
           initialOf(syllable) == initialOf(segment) {
          return 1
        }
        return 0
      }
      // group: 0 全段对齐, 1 不判, 2 有段不对齐/只对
      // 声母, 3 emoji/符号。coverageRank: 0 全覆盖,
      // 1 前缀词 (音节少于段数), 2 补全词 (音节多于
      // 段数)。lengthRank 只给不判组分序。
      struct AlignmentInfo {
        var group = 1
        var exactSingle = false
        var unjudgedSingle = false
        var coverageRank = 0
        var exactCount = 0
        var particleCompletion = false
        var totalScore = 0
        var firstClass = 0
        var hasMismatch = false
        var lengthRank = 0
        // 九键简拼口径 (2026-12-28): 3字及以上纯声母
        // 简拼 (t'q'z'm'y 式) 九键没人这样写, 降级到
        // 对齐/不判之后; 2字无歧义简拼 (k'y) 保留。
        var abbrev3Plus = false
      }
      var infos: [AlignmentInfo] = []
      infos.reserveCapacity(candidates.count)
      for candidate in candidates {
        var info = AlignmentInfo()
        info.lengthRank = candidate.text.count == segments.count
          ? 0 : (candidate.text.count < segments.count ? 1 : 2)
        if Self.isEmojiOrSymbolCandidate(candidate.text) {
          info.group = 3
          infos.append(info)
          continue
        }
        let syllables = annotationSyllables(candidate.subtitle)
        if candidate.text.count == 1 {
          // 单字注释可能是多读音列表 (着 zhao zhe):
          // 任一读音对齐即算对齐, 取最好一档。
          if syllables.isEmpty {
            info.unjudgedSingle = segments.count == 1
              && segments[0].count >= 2
          } else {
            let best = syllables.map {
              matchClass(segment: segments[0], syllable: $0)
            }.max() ?? 0
            info.group = best >= 2 ? 0 : 2
            info.exactSingle = segments.count == 1 && best == 3
            info.coverageRank = segments.count == 1 ? 0 : 1
            info.exactCount = best == 3 ? 1 : 0
            info.totalScore = best
            info.firstClass = best
            info.hasMismatch = best == 0
          }
        } else if syllables.isEmpty, segments.count >= 2,
                  candidate.text.count == segments.count {
          // 无注释全覆盖同数字段口径: 进对齐组 coverage0,
          // 排在已核验全覆盖之后、前缀词 (coverage1) 之前。
          info.group = 0
          info.coverageRank = 0
        } else if syllables.count == candidate.text.count,
                  !syllables.isEmpty {
          let paired = min(syllables.count, segments.count)
          let classes = (0..<paired).map {
            matchClass(segment: segments[$0], syllable: syllables[$0])
          }
          info.group = classes.allSatisfy { $0 >= 2 } ? 0 : 2
          // 尾助词补全收紧 (审计 2): 前段必须全部对齐
          // (删旧"恰好一段异读" allowance, shi'pin'li'de
          // 对 shi'pin'jie'd 不再混入), 且末段是声母简拼
          // 对上助词 (d->的), 或整词逐段精确 (少吧)。
          if segments.count >= 2,
             syllables.count == segments.count,
             let lastChar = candidate.text.last,
             let reading = Self.tailParticleReadings[lastChar],
             classes.dropLast().allSatisfy({ $0 >= 2 }),
             classes.allSatisfy({ $0 == 3 })
               || (syllables[syllables.count - 1]
                     != segments[segments.count - 1]
                   && syllables[syllables.count - 1].hasPrefix(
                     segments[segments.count - 1])
                   && segments[segments.count - 1].first
                     == reading.first) {
            info.particleCompletion = true
            info.group = 0
          }
          info.coverageRank = syllables.count == segments.count
            ? 0 : (syllables.count < segments.count ? 1 : 2)
          info.exactCount = classes.filter { $0 == 3 }.count
          // 简拼判定: >=3字且读音全码比输入数字长
          // 至少2码 (269 审计: 旧+3 漏两段压缩三字
          // 简拼), 即靠声母/半拼压缩凑出的长词; 全拼
          // 输入码长相等不误伤, 尾段半拼长句
          // exactCount 接近字数亦豁免。
          if candidate.text.count >= 3, isDigits,
             info.exactCount < candidate.text.count - 1 {
            let digitMap: [Character: Character] = [
              "a": "2", "b": "2", "c": "2", "d": "3", "e": "3",
              "f": "3", "g": "4", "h": "4", "i": "4", "j": "5",
              "k": "5", "l": "5", "m": "6", "n": "6", "o": "6",
              "p": "7", "q": "7", "r": "7", "s": "7", "t": "8",
              "u": "8", "v": "8", "w": "9", "x": "9", "y": "9",
              "z": "9",
            ]
            let codeLength = syllables.reduce(0) {
              $0 + $1.filter { digitMap[$0] != nil }.count
            }
            if codeLength >= input.count + 2 {
              info.abbrev3Plus = true
            }
          }
          info.totalScore = classes.reduce(0, +)
          info.firstClass = classes.first ?? 0
          info.hasMismatch = classes.contains(0)
        }
        infos.append(info)
      }
      if exempt == nil { exempt = exemptWords() }
      let exemptSet = exempt ?? []
      // 摘除口径与旧 tier 一致, 但只摘已证伪组:
      // 纯简拼 (w'm) 有全对齐候选时声母不对齐的摘掉;
      // 全覆盖充足时非末简拼摘掉 (nihao 的哪好)。
      // 对齐组 (y'ge 的一个, DP 判非末简拼) 永不摘。
      let pureAbbreviation = segments.count >= 2
        && segments.allSatisfy { $0.count == 1 }
      let hasAligned = infos.contains { $0.group == 0 }
      let removeTier = fullCoverageCount >= 1 && compliantCount >= 3
      typealias Indexed = (Int, CandidateSuggestion)
      var exactSingles: [Indexed] = []
      var unjudgedSingles: [Indexed] = []
      var aligned: [Indexed] = []
      var exemptPromoted: [Indexed] = []
      var unjudged: [Indexed] = []
      var misaligned: [Indexed] = []
      var emoji: [Indexed] = []
      for (index, candidate) in candidates.enumerated() {
        let info = infos[index]
        let isExempt = exemptSet.contains(candidate.text)
        // 声母段严格对齐 (2026-12-24 que'shi'k'y 出
        // 确实你要/却是你要: k 段被 ni 顶替, 声母根本
        // 对不上, 简拼段不许发明词): >=3 段且有全对齐
        // 候选时, 任一段不对齐 (class 0) 的等字数候选
        // 直接摘除, 不只是纯简拼输入。学过词豁免。
        let strictInitialMismatch = segments.count >= 3
          && hasAligned && info.hasMismatch
          && candidate.text.count == segments.count
        if !isExempt, info.group == 2,
           strictInitialMismatch
            || (pureAbbreviation && hasAligned && info.hasMismatch)
            || (removeTier && (tiers[index] == 1 || tiers[index] == 2)) {
          continue
        }
        let item = (index, candidate)
        if info.group == 3 {
          emoji.append(item)
        } else if info.exactSingle {
          exactSingles.append(item)
        } else if info.unjudgedSingle {
          unjudgedSingles.append(item)
        } else if info.group == 0 {
          aligned.append(item)
        } else if isExempt {
          exemptPromoted.append(item)
        } else if info.group == 1 {
          unjudged.append(item)
        } else {
          misaligned.append(item)
        }
      }
      aligned.sort {
        let a = infos[$0.0], b = infos[$1.0]
        if a.particleCompletion != b.particleCompletion {
          return a.particleCompletion
        }
        if a.coverageRank != b.coverageRank {
          return a.coverageRank < b.coverageRank
        }
        if a.exactCount != b.exactCount {
          return a.exactCount > b.exactCount
        }
        if a.totalScore != b.totalScore {
          return a.totalScore > b.totalScore
        }
        return $0.0 < $1.0
      }
      unjudged.sort {
        let a = infos[$0.0], b = infos[$1.0]
        if a.lengthRank != b.lengthRank {
          return a.lengthRank < b.lengthRank
        }
        return $0.0 < $1.0
      }
      misaligned.sort {
        let a = infos[$0.0], b = infos[$1.0]
        if a.exactCount != b.exactCount {
          return a.exactCount > b.exactCount
        }
        if a.totalScore != b.totalScore {
          return a.totalScore > b.totalScore
        }
        if a.firstClass != b.firstClass {
          return a.firstClass > b.firstClass
        }
        return $0.0 < $1.0
      }
      // 3+字纯声母简拼降级: 排在对齐/不判之后、
      // 不对齐之前; 学过词豁免不降。全部候选都是
      // 简拼时相对序不变 (纯声母输入仍可达)。
      // (263 合并: 组序以 262 为准, 只把 aligned
      // 拆 main/abbrev, abbrev 沉到 unjudged 后。)
      let alignedMain = aligned.filter {
        !infos[$0.0].abbrev3Plus
          || exemptSet.contains($0.1.text)
      }
      let alignedAbbrev = aligned.filter {
        infos[$0.0].abbrev3Plus
          && !exemptSet.contains($0.1.text)
      }
      let ranked: [Indexed]
      if segments.count == 1 {
        // 前 3 位只给全拼精确单字, 简拼/补全词从
        // 第 4 位起 (bu: 不/步/部 -> 不同 -> 拜托)。
        ranked = Array(exactSingles.prefix(3)) + unjudgedSingles
          + alignedMain + Array(exactSingles.dropFirst(3))
          + exemptPromoted + unjudged + alignedAbbrev
          + misaligned + emoji
      } else {
        ranked = alignedMain + exemptPromoted + unjudgedSingles
          + unjudged + alignedAbbrev + misaligned + emoji
      }
      let result = ranked.map { $0.1 }
      return result.isEmpty ? candidates : result
    }
    // 单音节输入 (de): 精确单字 (的) 领衔; 首音节全拼
    // 对齐的多字词 (的都/得到) 是可接受简拼, 保留在
    // 精确单字之后; 首音节无关的多字词 (呵呵 he'he,
    // 只对声母键) 沉尾部。学过词豁免。2026-12-23 截图。
    if segments.count == 1, segments[0].count >= 2 {
      if exempt == nil { exempt = exemptWords() }
      func firstSyllable(_ candidate: CandidateSuggestion) -> String? {
        // 注释可能带 ［］括号 (［wo］), 只留字母再比,
        // 否则 wo 的我判不成精确单字、被我们压住。
        candidate.subtitle?
          .split(whereSeparator: { $0 == " " || $0 == "'" })
          .first.map {
            String($0.lowercased().filter { $0.isLetter })
          }
      }
      var exactSingles: [CandidateSuggestion] = []
      var related: [CandidateSuggestion] = []
      var otherSingles: [CandidateSuggestion] = []
      var unrelated: [CandidateSuggestion] = []
      var emoji: [CandidateSuggestion] = []
      for candidate in candidates {
        if Self.isEmojiOrSymbolCandidate(candidate.text) {
          emoji.append(candidate)
        } else if candidate.text.count == 1,
                  firstSyllable(candidate) == segments[0] {
          exactSingles.append(candidate)
        } else if candidate.text.count >= 2,
                  firstSyllable(candidate) == segments[0]
                    || exempt?.contains(candidate.text) == true {
          related.append(candidate)
        } else if candidate.text.count == 1 {
          otherSingles.append(candidate)
        } else {
          unrelated.append(candidate)
        }
      }
      if !exactSingles.isEmpty {
        // 前 2-3 位只给全拼精确单字, 简拼词从第 4 位起。
        return Array(exactSingles.prefix(3)) + related
          + Array(exactSingles.dropFirst(3))
          + otherSingles + unrelated + emoji
      }
    }
    // 三音节以上全拼输入 (jiao'pan'ji): 全覆盖精确
    // 三字词 (绞盘机/键盘机) 必须在两字前缀词 (绞盘)
    // 之前, 音节不对齐的 (键盘 jian'pan) 沉后。引擎
    // 序把绞盘放首、键盘压尾都不可靠, 按注释音节与
    // 切分段逐个全等分区: 全覆盖 → 精确前缀 (长到
    // 短) → 其余 (tier 序)。学过词进全覆盖组尾。
    if segments.count >= 3,
       segments.allSatisfy({ $0.count >= 2 }) {
      func syllablesOf(
        _ candidate: CandidateSuggestion
      ) -> [String] {
        (candidate.subtitle ?? "")
          .split(whereSeparator: {
            $0 == " " || $0 == "'" || $0 == "［" || $0 == "］"
          })
          .map { String($0).lowercased().filter { $0.isLetter } }
          .filter { !$0.isEmpty }
      }
      var exactFull: [CandidateSuggestion] = []
      var exactPrefix: [(Int, Int, CandidateSuggestion)] = []
      var restIndexes: [Int] = []
      for (index, candidate) in candidates.enumerated() {
        if Self.isEmojiOrSymbolCandidate(candidate.text) {
          restIndexes.append(index)
          continue
        }
        let syllables = syllablesOf(candidate)
        if syllables == segments {
          exactFull.append(candidate)
        } else if !syllables.isEmpty,
                  syllables.count < segments.count,
                  syllables == Array(segments.prefix(syllables.count)) {
          exactPrefix.append((syllables.count, index, candidate))
        } else {
          if exempt == nil { exempt = exemptWords() }
          if exempt?.contains(candidate.text) == true,
             !exactFull.isEmpty {
            exactFull.append(candidate)
          } else {
            restIndexes.append(index)
          }
        }
      }
      if !exactFull.isEmpty {
        let prefixSorted = exactPrefix.sorted {
          $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1
        }.map { $0.2 }
        // 其余按 tier 稳定分区 (emoji 沉底)。
        var restGroups: [[CandidateSuggestion]] = [[], [], [], []]
        for index in restIndexes {
          restGroups[tiers[index]].append(candidates[index])
        }
        return exactFull + prefixSorted + restGroups.flatMap { $0 }
      }
    }
    // 全覆盖替代充足时摘掉非末简拼 (见函数头口径);
    // 否则只分区降序, 不摘。
    let removeNonFinalInitialOnly =
      fullCoverageCount >= 1 && compliantCount >= 3
    // 纯简拼输入 (w'm 每段单字母): 声母必须逐个对齐,
    // 有全对候选 (我们) 时不对齐的 (这么/一年/一路)
    // 直接摘掉, 不留尾部占位。
    let pureAbbreviation = segments.count >= 2
      && segments.allSatisfy { $0.count == 1 }
    let removeInitialMismatch = pureAbbreviation
      && zip(tiers, initialMismatches).contains {
        $0.0 == 0 && !$0.1
      }
    guard tiers.contains(where: { $0 > 0 }) else { return candidates }
    var groups: [[CandidateSuggestion]] = [[], [], [], []]
    for (index, candidate) in candidates.enumerated() {
      let tier = tiers[index]
      if removeNonFinalInitialOnly, tier == 1 || tier == 2 {
        continue
      }
      if removeInitialMismatch, initialMismatches[index] {
        continue
      }
      groups[tier].append(candidate)
    }
    let ranked = groups.flatMap { $0 }
    // 摘完不能空表 (合规 >=3 时本不会空, 兜底防注释异常)。
    return ranked.isEmpty ? candidates : ranked
  }

  /// 内存警告时清进程内瞬态缓存 (影子/容错/展开影子/豁免绑定/
  /// 常用语匹配键 + C++ librime 词典查询缓存): 键盘扩展内存上限紧,
  /// 缓存填满后内存压力本身就是不跟手与 Jetsam 来源。只清可重算缓存,
  /// 不动任何学习数据。调用方: 键盘 VC didReceiveMemoryWarning 转发。
  @MainActor
  func clearTransientCachesForMemoryWarning() {
    clearTransientCachesForMemoryWarning(clearEngineCache: {
      _ = Rime.shared.clearQueryStateCache()
    })
  }

  @MainActor
  internal func clearTransientCachesForMemoryWarning(
    clearEngineCache: () -> Void
  ) {
    invalidateFullParseShadowCache()
    toleranceCandidateCache.removeAll()
    expandedShadowCache = nil
    expandedShadowCacheInput = ""
    expandedShadowCachePreedit = ""
    learnedExemptBoundCache.removeAll()
    learnedExemptCache = nil
    learnedExemptStale = true
    PhraseAutocomplete.clearKeysCache()
    clearEngineCache()
  }

  /// 学过词豁免名单 (记忆词日志词面 + 个人词库覆盖层,
  /// 含手动/提升/置顶): 缓存 60 秒, 上屏后失效。
  @MainActor
  func learnedExemptWords() -> Set<String> {
    if !learnedExemptStale, let cache = learnedExemptCache,
       Date().timeIntervalSince(cache.at) < 60 {
      return cache.words
    }
    learnedJournalCache = LearnedWordJournal.load()
    rebuildLearnedJournalIndex()
    learnedOverlayCache = PersonalDictionaryStore.loadOverlays()
    var words = Set(learnedJournalCache.map { $0.word })
    words.formUnion(learnedOverlayCache.map { $0.word })
    learnedExemptCache = (at: Date(), words: words)
    learnedExemptBoundCache = [:]
    learnedExemptStale = false
    return words
  }

  /// 重建记忆词日志规范码索引 (只在日志刷新时跑,
  /// O(条数), 不进每键路径)。
  @MainActor
  private func rebuildLearnedJournalIndex() {
    var anyIndex: [String: [Int]] = [:]
    var codeIndex: [String: [Int]] = [:]
    for (index, entry) in learnedJournalCache.enumerated() {
      let code = UserDefaults.canonicalCandidateCode(entry.code)
      if !code.isEmpty {
        anyIndex[code, default: []].append(index)
        codeIndex[code, default: []].append(index)
      }
      if let pinyin = entry.pinyin {
        let canonicalPinyin = UserDefaults.canonicalCandidateCode(pinyin)
        if !canonicalPinyin.isEmpty, canonicalPinyin != code {
          anyIndex[canonicalPinyin, default: []].append(index)
        }
      }
    }
    learnedJournalAnyIndex = anyIndex
    learnedJournalCodeIndex = codeIndex
    learnedJournalAnyKeys = anyIndex.keys.sorted()
  }

  /// 索引查询: 规范码与任一 match 相等或互为前缀
  /// (短边 >= 3) 的日志条目下标。与旧全表 codeBound
  /// 扫描同口径, 只碰命中区间。
  @MainActor
  private func learnedJournalIndices(
    matchingCanonicalCodes matches: [String]
  ) -> Set<Int> {
    var result = Set<Int>()
    for match in matches {
      if let hit = learnedJournalAnyIndex[match] {
        result.formUnion(hit)
      }
      guard match.count >= 3 else { continue }
      // stored 是 match 的前缀 (分段段码)。
      for length in 3..<match.count {
        let prefix = String(match.prefix(length))
        if let hit = learnedJournalAnyIndex[prefix] {
          result.formUnion(hit)
        }
      }
      // stored 以 match 为前缀: 排序键二分找区间起点。
      var low = 0
      var high = learnedJournalAnyKeys.count
      while low < high {
        let mid = (low + high) / 2
        if learnedJournalAnyKeys[mid] < match {
          low = mid + 1
        } else {
          high = mid
        }
      }
      var cursor = low
      while cursor < learnedJournalAnyKeys.count,
            learnedJournalAnyKeys[cursor].hasPrefix(match) {
        if let hit = learnedJournalAnyIndex[learnedJournalAnyKeys[cursor]] {
          result.formUnion(hit)
        }
        cursor += 1
      }
    }
    return result
  }

  /// 学过词豁免绑 (词, 码) (审计 5): 只豁免在当前
  /// 输入码下学过的词免于摘除/沉底门, 同词在别的码
  /// 下出现 (异读同码垃圾借学过词面) 不借豁免; 且
  /// 豁免只免摘除, 终局分区里仍不越 class0。码比对
  /// 折九键规范形, 相等或互为前缀 (分段学过的段码
  /// 是整串前缀; 短边至少 3 码防泛匹配)。覆盖层按
  /// 拼音码/首字母码匹配 (overlayMatches 同口径)。
  @MainActor
  func learnedExemptWords(matchingCodes: [String]) -> Set<String> {
    let codes = matchingCodes.filter { !$0.isEmpty }
    guard !codes.isEmpty else { return learnedExemptWords() }
    _ = learnedExemptWords()
    let key = codes.joined(separator: "|")
    if let cached = learnedExemptBoundCache[key] {
      return cached
    }
    let canonicalMatches = codes.map {
      UserDefaults.canonicalCandidateCode($0)
    }.filter { !$0.isEmpty }
    var words = Set<String>()
    for index in learnedJournalIndices(
      matchingCanonicalCodes: canonicalMatches) {
      words.insert(learnedJournalCache[index].word)
    }
    for overlay in learnedOverlayCache
    where overlayMatches(overlay, matchCodes: codes) {
      words.insert(overlay.word)
    }
    if learnedExemptBoundCache.count >= 64 {
      learnedExemptBoundCache = [:]
    }
    learnedExemptBoundCache[key] = words
    return words
  }

  /// 当前码下显式置顶词集 (终局分区声明优先级):
  /// 显示层置顶按 (码, 词) 匹配, 覆盖层置顶按拼音
  /// 码匹配; 只有这些词允许越过 class0 打头, 学习/
  /// 近期/上下文/触点一律不越已核验精确。
  @MainActor
  func pinnedCandidateTexts(
    matchingCodes: [String]
  ) -> Set<String> {
    let codes = matchingCodes.filter { !$0.isEmpty }
    guard !codes.isEmpty else { return [] }
    // 置顶越级只认码相等或置顶词比当前输入长 (打前缀
    // 时提前露出); 输入已长过置顶码 (每次 mei'ci 置顶,
    // 继续打 geng'xin) 时置顶只是前缀词, 不许靠置顶
    // 豁免劫持全覆盖每次更新 (build-230 真机同类)。
    // 与 applyPinnedCandidates / overlay 提升共用
    // pinnedCodeMatches 同一口径, 不再各写一份。
    func pinCodeMatches(_ storedCode: String) -> Bool {
      Self.pinnedCodeMatches(
        storedCode: storedCode, matchCodes: codes)
    }
    // 只认用户显式置顶 (长按置顶写入 pinnedCandidates)
    // 且码相等/长于当前输入, 才许越全覆盖。覆盖层
    // overlay 的 pinned 级 (种子/学习/个人词库导入)
    // 降为类内加权 (applyPinnedCandidates 的 boosted
    // 组), 不再进终局分区豁免名单——build-236 垃圾
    // 后院排查: overlay pinned 与显式置顶同权是
    // 豁免口之一, 种子词不许压全覆盖整句。
    return Set(
      UserDefaults.hamster.pinnedCandidates
        .filter { pinCodeMatches($0.code) }
        .map { $0.text })
  }

  /// 同码记忆提权 (2026-12-23 统计: 简介/简洁同码两次
  /// rank4 没被学习顶上, 不只是 rank12): 记忆词日志里
  /// 同码 (或同拼音) 选过的候选提到引擎首选之后的前排
  /// (按次数降序), 不越首选防劫持; 置顶/抑制层已先行,
  /// 这里只动显示序, 高亮随后对齐。长组字整句不提
  /// (字数须与剩余音节对齐, 防短词劫持整句)。
  @MainActor
  func applyLearnedSelectionBoost(
    _ candidates: [CandidateSuggestion], code: String,
    remainingKeys: String, remainingSegments: Int
  ) -> [CandidateSuggestion] {
    guard candidates.count > 2, remainingSegments >= 1,
          remainingSegments <= 4 else { return candidates }
    _ = learnedExemptWords()
    // 码跨布局对齐: 记忆记九键数字码, 26 键剩余输入是
    // 字母码, 旧实现直接比 normalizedCode 永远对不上——
    // 换布局记忆等于失效。两边都折九键规范形再比 (与
    // permanent 抑制同口径, 词面相等兜底误伤)。
    let codes = Set([code, remainingKeys].map {
      UserDefaults.canonicalCandidateCode($0)
    }.filter { !$0.isEmpty })
    guard !codes.isEmpty else { return candidates }
    var counts: [String: Int] = [:]
    // 分段选词只记段词 (识别+成): 整词候选 (识别成)
    // 靠段词前缀命中——学过段词是候选前缀且段码是
    // 输入码前缀时同等计入 (2026-12-24 识别 rank8,
    // 统计码 74424324364, 段码 744243)。
    var prefixCounts: [(word: String, count: Int)] = []
    // 索引查询替代全表扫描 (同口径): 精确码命中 +
    // 输入码的 >=4 长前缀命中 (段词前缀), 条目去重。
    var seenIndices = Set<Int>()
    for code in codes {
      for index in learnedJournalCodeIndex[code] ?? []
      where seenIndices.insert(index).inserted {
        let entry = learnedJournalCache[index]
        counts[entry.word] = max(counts[entry.word] ?? 0, entry.count)
      }
    }
    for code in codes where code.count > 4 {
      for length in 4..<code.count {
        let prefix = String(code.prefix(length))
        for index in learnedJournalCodeIndex[prefix] ?? []
        where seenIndices.insert(index).inserted {
          let entry = learnedJournalCache[index]
          if entry.word.count >= 2 {
            prefixCounts.append((entry.word, entry.count))
          }
        }
      }
    }
    func learnedCount(_ text: String) -> Int {
      var best = counts[text] ?? 0
      for prefix in prefixCounts where text.hasPrefix(prefix.word) {
        best = max(best, prefix.count)
      }
      return best
    }
    guard !counts.isEmpty || !prefixCounts.isEmpty else {
      return candidates
    }
    // 275 学习领衔覆盖门 (code-audit P1-3): 表内有
    // B 类尾段补全时, C/D 部分覆盖候选不得借学习
    // 领衔/升位——单段形态 remainingSegments=1,
    // 单字哟只要学过就合法领衔, 后续分区等档保序
    // 打不回去。同码学过 (counts 精确码命中) 豁免:
    // 用户在 967 下反复选哟仍可领衔, 是个人化本意;
    // 段词前缀学习 (prefixCounts) 不是同码整词学习,
    // 不豁免。锁定字母输入不判。
    let digitRemaining = remainingKeys.count >= 2
      && remainingKeys.allSatisfy { $0 >= "2" && $0 <= "9" }
      ? remainingKeys : nil
    let hasTailCompletion = digitRemaining.map { digits in
      candidates.contains {
        let tier = Self.digitCoverageTier(
          $0, totalDigits: digits)
        return tier == 1 || tier == 2
      }
    } ?? false
    func coverageGated(_ candidate: CandidateSuggestion) -> Bool {
      guard hasTailCompletion, let digits = digitRemaining,
            let tier = Self.digitCoverageTier(
              candidate, totalDigits: digits),
            tier >= 3
      else { return false }
      return counts[candidate.text] == nil
    }
    // 反复选过 (>=2 次) 必须能升到首位 (2026-12-24
    // 识别成第三次仍 rank2: 旧实现 head 永远钉死,
    // 学过词最多 rank2, 选多少次都上不去)。选 1 次
    // 只升到第 2 位防误学劫持; >=2 次按次数领衔。
    // 后续全拼分区对等档候选保序, 不会把领衔打回去。
    // 269 同类扫: enumerated/filter/sorted/map 长链
    // 拆显式类型循环 + if 排序, 序与 268 一致。
    var strongIndexed: [(offset: Int,
                         element: CandidateSuggestion)] = []
    for (offset, candidate) in candidates.enumerated()
    where learnedCount(candidate.text) >= 2
      && candidate.text.count == remainingSegments
      && !coverageGated(candidate) {
      strongIndexed.append((offset: offset, element: candidate))
    }
    strongIndexed.sort {
      let countA: Int = learnedCount($0.element.text)
      let countB: Int = learnedCount($1.element.text)
      if countA != countB { return countA > countB }
      return $0.offset < $1.offset
    }
    var strong: [CandidateSuggestion] = []
    for item in strongIndexed { strong.append(item.element) }
    let strongTexts = Set(strong.map { $0.text })
    let remaining = candidates.filter { !strongTexts.contains($0.text) }
    guard let head = remaining.first else { return strong }
    let rest = Array(remaining.dropFirst())
    var boostedIndexed: [(offset: Int,
                          element: CandidateSuggestion)] = []
    for (offset, candidate) in rest.enumerated()
    where learnedCount(candidate.text) > 0
      && candidate.text.count == remainingSegments
      && !coverageGated(candidate) {
      boostedIndexed.append((offset: offset, element: candidate))
    }
    boostedIndexed.sort {
      let countA: Int = learnedCount($0.element.text)
      let countB: Int = learnedCount($1.element.text)
      if countA != countB { return countA > countB }
      return $0.offset < $1.offset
    }
    var boosted: [CandidateSuggestion] = []
    for item in boostedIndexed { boosted.append(item.element) }
    let boostedTexts = Set(boosted.map { $0.text })
    return strong + [head] + boosted
      + rest.filter { !boostedTexts.contains($0.text) }
  }


  /// journal 强信号名单 (270 个人化 P0): 当前码下同码选
  /// >=3 次的词 -> count, 喂终局分区晋升通道
  /// (enforceFullCoverageBeforePrefix learnedStrongCounts,
  /// 与 contextStrongTexts 同级)。只认码规范形全等
  /// (段词前缀条目不冒充整词强信号), 抑制词 (任一 mode,
  /// 当前码匹配) 剔除——学习不越用户抑制; 置顶在分区
  /// body 外先行, 学习不越用户 pin。exact 内限定由分区
  /// 侧 isCodeFullCoverage 把关, 这里只出名单。
  @MainActor
  func learnedStrongCounts(
    matchingCodes: [String]
  ) -> [String: Int] {
    let codes = Set(matchingCodes.map {
      UserDefaults.canonicalCandidateCode($0)
    }.filter { !$0.isEmpty })
    guard !codes.isEmpty else { return [:] }
    _ = learnedExemptWords()
    var counts: [String: Int] = [:]
    for code in codes {
      for index in learnedJournalCodeIndex[code] ?? [] {
        let entry = learnedJournalCache[index]
        if entry.count >= 3 {
          counts[entry.word] = max(counts[entry.word] ?? 0, entry.count)
        }
      }
    }
    guard !counts.isEmpty else { return [:] }
    let suppressedTexts = Set(
      suppressedEntries(matchCodes: Array(codes)).map { $0.text })
    if !suppressedTexts.isEmpty {
      counts = counts.filter { !suppressedTexts.contains($0.key) }
    }
    return counts
  }

  /// 单词 journal 计数 (当前码全等): 影子组内加权用。
  @MainActor
  func learnedJournalCount(
    word: String, matchingCodes: [String]
  ) -> Int {
    _ = learnedExemptWords()
    var best = 0
    for code in Set(matchingCodes.map {
      UserDefaults.canonicalCandidateCode($0)
    }.filter { !$0.isEmpty }) {
      for index in learnedJournalCodeIndex[code] ?? []
      where learnedJournalCache[index].word == word {
        best = max(best, learnedJournalCache[index].count)
      }
    }
    return best
  }

  /// 单词 journal 计数 (不限码): 容错组内次序键用——
  /// 容错点选记在正确读音码下, 重打错码时按错码查不到,
  /// 组内候选已是纠错门筛过的同串候选, 按词面认剂量
  /// 不越 exact (容错组整体排 exact 组后, 分区把关)。
  @MainActor
  func learnedJournalCountByWord(_ word: String) -> Int {
    _ = learnedExemptWords()
    var best = 0
    for entry in learnedJournalCache where entry.word == word {
      best = max(best, entry.count)
    }
    return best
  }

  /// 影子组内 journal 加权 (270 影子四路统一): partial
  /// 短词/前缀候选组此前不吃 journal (主表/fullParse
  /// 已补, partial/前缀/容错/展开续抓同类断点)。同字数
  /// 组内稳定重排: 强学习 (>=2) 领组、学过 1 次次之、
  /// 未学保原序; 字数分组序不动 (微信布局/混排靠它),
  /// 不越全覆盖整词 (组外安置由合并/分区决定)。
  @MainActor
  func applyLearnedShadowBoost(
    _ candidates: [CandidateSuggestion], prefixKeys: String
  ) -> [CandidateSuggestion] {
    guard candidates.count > 1, !prefixKeys.isEmpty else {
      return candidates
    }
    let counts = candidates.map {
      learnedJournalCount(word: $0.text, matchingCodes: [prefixKeys])
    }
    guard counts.contains(where: { $0 > 0 }) else { return candidates }
    func tier(_ count: Int) -> Int {
      count >= 2 ? 0 : (count == 1 ? 1 : 2)
    }
    // 字数分组序 = 该字数在原表首次出现序 (预计算键,
    // 比较器传递; 混字数表不靠 offset 拼凑)。
    var groupRank: [Int: Int] = [:]
    for candidate in candidates
    where groupRank[candidate.text.count] == nil {
      groupRank[candidate.text.count] = groupRank.count
    }
    return candidates.enumerated().sorted {
      let groupA = groupRank[$0.element.text.count] ?? 0
      let groupB = groupRank[$1.element.text.count] ?? 0
      if groupA != groupB { return groupA < groupB }
      let tierA = tier(counts[$0.offset])
      let tierB = tier(counts[$1.offset])
      if tierA != tierB { return tierA < tierB }
      if counts[$0.offset] != counts[$1.offset] {
        return counts[$0.offset] > counts[$1.offset]
      }
      return $0.offset < $1.offset
    }.map { $0.element }
  }

  /// 纯 emoji/符号候选: 无汉字无 ASCII 字母数字, 且含
  /// >= U+2000 的符号/emoji 标量 (🙂/🍬/∀/🉐)。中文词
  /// 带 emoji 的混合候选不算, 不误伤。
  static func isEmojiOrSymbolCandidate(_ text: String) -> Bool {
    // 键帽 emoji (6️⃣9️⃣: 数字+FE0F+20E3) 带 ASCII
    // 数字, 旧判定直接放行, jiu 首选被它占 (2026-12-23)。
    if text.unicodeScalars.contains(where: {
      $0.value == 0x20E3 || $0.value == 0xFE0F
    }) {
      return true
    }
    var hasSymbol = false
    for scalar in text.unicodeScalars {
      if (0x4E00...0x9FFF).contains(scalar.value)
        || (0x3400...0x4DBF).contains(scalar.value)
        || (scalar.isASCII && Character(scalar).isLetter)
        || (scalar.isASCII && Character(scalar).isNumber) {
        return false
      }
      if scalar.value >= 0x2000 { hasSymbol = true }
    }
    return hasSymbol
  }

  /// 相关 emoji 关键词表 (2026-12-24 纠正: emoji 不是
  /// 一律沉底——笑哭/哈哈的😂、足球的⚽要在第一行,
  /// 但不在首位; 无关 emoji 才沉尾/不进展开前部)。
  /// 相关判定: 关键词或 emoji 注释里的汉字词与候选表
  /// 中文候选相等/互含 (笑哭候选在表里 => 😂相关)。
  static let emojiKeywords: [String: [String]] = [
    "😂": ["笑哭", "哈哈", "笑死", "大笑"], "🤣": ["笑哭", "哈哈", "笑死"],
    "😄": ["开心", "高兴", "哈哈", "笑"], "😁": ["开心", "高兴", "笑"],
    "😆": ["哈哈", "大笑", "开心"], "😊": ["开心", "微笑", "高兴"],
    "🙂": ["微笑", "呵呵"], "😍": ["喜欢", "爱", "花痴"],
    "🥰": ["喜欢", "爱", "幸福"], "😘": ["亲亲", "爱你", "么么"],
    "😎": ["酷", "墨镜", "帅"], "😭": ["哭", "大哭", "难过", "伤心"],
    "😢": ["哭", "难过", "伤心", "流泪"], "😡": ["生气", "愤怒", "气死"],
    "🤔": ["想想", "思考", "疑问"], "😳": ["害羞", "脸红", "尴尬"],
    "😴": ["睡觉", "困", "晚安"], "😱": ["害怕", "吓", "尖叫"],
    "😋": ["好吃", "馋", "美味"], "🤤": ["好吃", "馋", "流口水"],
    "👍": ["赞", "好", "棒", "点赞", "可以"], "👏": ["鼓掌", "好", "棒"],
    "🙏": ["谢谢", "拜托", "祈祷", "求求"], "💪": ["加油", "强", "努力"],
    "👌": ["好的", "可以", "没问题"], "✌️": ["胜利", "耶", "比耶"],
    "❤️": ["爱", "喜欢", "爱心", "心"], "🔥": ["火", "热门", "厉害"],
    "⚽": ["足球"], "🏀": ["篮球"], "🎂": ["生日", "蛋糕"],
    "🍺": ["啤酒", "喝酒", "干杯"], "☕": ["咖啡"],
    "🐶": ["狗", "小狗"], "🐱": ["猫", "小猫"],
    "🌹": ["玫瑰", "花"], "🎉": ["庆祝", "恭喜", "派对"],
    "💯": ["满分", "完美", "一百"], "💩": ["屎", "便便"],
    "🎁": ["礼物"], "🚗": ["车", "汽车", "开车"],
    "✈️": ["飞机", "飞行", "旅行"], "🏠": ["家", "房子", "回家"],
    "💰": ["钱", "赚钱", "发财"], "📱": ["手机", "电话"],
    "💻": ["电脑"], "🎵": ["音乐", "歌"], "🎮": ["游戏"],
    "⚡": ["闪电", "快"], "☀️": ["太阳", "晴天", "阳光"],
    "🌧️": ["下雨", "雨"], "❄️": ["雪", "下雪", "冷"],
    "🍎": ["苹果"], "🍉": ["西瓜"], "🍓": ["草莓"],
    "🥟": ["饺子"], "🍜": ["面条", "拉面"], "🍚": ["米饭", "吃饭"],
    "🫶": ["爱", "比心", "喜欢"], "👻": ["鬼", "幽灵"],
  ]

  /// emoji 是否与当前候选表中文相关: 内置关键词或
  /// 注释汉字词命中任一中文候选 (相等或互含)。
  static func isRelevantEmoji(
    _ candidate: CandidateSuggestion,
    chineseTexts: [String]
  ) -> Bool {
    guard isEmojiOrSymbolCandidate(candidate.text) else { return false }
    let normalizedEmoji = candidate.text
      .replacingOccurrences(of: "\u{FE0F}", with: "")
    var keywords = emojiKeywords[candidate.text]
      ?? emojiKeywords[normalizedEmoji]
      ?? emojiKeywords[normalizedEmoji + "\u{FE0F}"] ?? []
    // 联想映射关键词并入相关性口径 (269 审计): -2
    // 联想 emoji 不再无条件相关, 与引擎 emoji 同过
    // 本判定; 映射词 (吃->🍚/喜欢->😍) 是构造证据,
    // 不并入则 🍚/😍 在首选已变时仍硬留、或在首选
    // 未变时被误摘。字母/键帽方块 (🅰️🅱️🅿️/9️⃣) 两表
    // 皆无关键词, 永不相关, 入口排除。
    keywords += EmojiAssociation.mapping
      .filter { $0.emoji == candidate.text }
      .map { $0.keyword }
    if let subtitle = candidate.subtitle {
      let han = subtitle.filter {
        $0.unicodeScalars.contains {
          (0x4E00...0x9FFF).contains($0.value)
        }
      }
      if han.count >= 2 { keywords.append(han) }
    }
    guard !keywords.isEmpty else { return false }
    // 强证据才算相关 (2026-12-24 yi'yang'ye'ying'shi
    // 展开一排随机 emoji): 单字关键词 (爱/笑/好/车…)
    // 认全等或候选以它打头 (爱你/吃饭/笑哭), 不许
    // 长候选中间含这个字就命中 (喜爱不招😍/❤️);
    // 多字关键词 (笑哭/足球) 认全等或候选包含它
    // (足球场); 反向包含 (关键词含候选) 一律不算。
    return chineseTexts.contains { text in
      keywords.contains { keyword in
        text == keyword
          || (keyword.count == 1 && text.hasPrefix(keyword))
          || (keyword.count >= 2 && text.contains(keyword))
      }
    }
  }

  /// emoji 位置规则 (2026-12-24, 269 审计收紧):
  /// 相关 emoji 放在精确中文候选之后的第一行内
  /// (前 3 个中文之后, 永不首位, 最多 1 个); 无关
  /// emoji 直接摘除, 不再沉尾——展开列表会把尾部
  /// 整排露出来, 沉尾等于展开里一排随机 emoji
  /// (yi'yang'ye'ying'shi 真机)。-2 联想 emoji 同过
  /// 相关性 (首选已变时不硬留无关😍)。无中文候选
  /// 可判相关时 (纯符号组字) 保留原表。单字母/单
  /// 数字准入尾有汉字时直接排除 (旧沉绝对尾在展开
  /// 第一屏整排可见 e/E/o/a/7/Q/T/9/4)。
  static func sinkEmojiCandidates(
    _ candidates: [CandidateSuggestion]
  ) -> [CandidateSuggestion] {
    var candidates = candidates
    // 单字母/单数字准入尾有汉字时排除 (269 审计:
    // 旧沉绝对尾不删, 展开表 24-48 时尾部就在展开
    // 第一屏)。多字准入尾由终局分区入口同口径排除,
    // 这里只清单字防 sink 后路径带回; B超含汉字不判。
    if candidates.contains(where: {
      hasHanCandidateText($0.text)
    }) {
      candidates = candidates.filter {
        // 274: 单字 emoji (😂/🙏) 的 Unicode 类别是
        // Symbol, isNonHanAdmissionTail 判真, 旧过滤
        // 在 emoji 相关性判定之前就把联想 emoji 摘掉
        // (ha'ha 无 😂 真根因)。emoji 走下面相关性
        // 名额判定, 不进单字准入尾过滤。
        !($0.text.count == 1
          && $0.index != -2
          && !isEmojiOrSymbolCandidate($0.text)
          && isNonHanAdmissionTail($0.text))
      }
    }
    guard candidates.count > 1,
          candidates.contains(where: { isEmojiOrSymbolCandidate($0.text) })
    else { return candidates }
    let chinese = candidates.filter {
      !isEmojiOrSymbolCandidate($0.text)
    }
    guard !chinese.isEmpty else {
      return candidates
    }
    // 相关性只认前 8 个中文候选, 不认整表深位命中。
    // 274: 代码旧为 prefix(3) 与注释不符, 分区前表序
    // 下哈哈不在前 3 时 😂 在影子合并被摘除。
    let chineseTexts = chinese.prefix(8).map { $0.text }
    var relevant: [CandidateSuggestion] = []
    // 274: 联想 emoji (-2) 优先占唯一相关名额 (同终局分区)。
    let associationKept = candidates.contains {
      $0.index == -2
        && isRelevantEmoji($0, chineseTexts: chineseTexts)
    }
    for candidate in candidates
    where isEmojiOrSymbolCandidate(candidate.text) {
      // -2 联想 emoji 同过相关性: 生成后首选可能已
      // 被学习/上下文层换掉, 无条件保留会把无关
      // emoji 硬留在第一行。
      if relevant.count < 1,
         candidate.index == -2 || !associationKept,
         isRelevantEmoji(candidate, chineseTexts: chineseTexts) {
        relevant.append(candidate)
      }
      // 无关 emoji 丢弃, 不进主条尾部/展开任何位置。
    }
    guard !relevant.isEmpty else {
      return chinese
    }
    let insertAt = min(3, chinese.count)
    return Array(chinese[..<insertAt]) + relevant
      + Array(chinese[insertAt...])
  }

  /// 全拼判定结果: kind 分全覆盖/合规/非末简拼/不判,
  /// initialMismatch 标非末简拼音节的声母字母与
  /// preedit 切分段不一致 (九键同键异母, w'tao 的 yi)。
  struct FullPinyinVerdict {
    enum Kind {
      case fullCoverage
      case compliant
      case nonFinalInitialOnly
      case unjudged
    }
    let kind: Kind
    let initialMismatch: Bool
  }

  /// 全拼判定: 候选注释拼音与剩余输入对齐 DP。
  /// 对齐允许候选只吃输入前缀 (分段候选) 或输入先
  /// 吃完 (补全候选, 剩余音节未打); 全音节简拼恰好
  /// 吃满输入算合规 (整串声母例外, 59=可以)。
  static func fullPinyinVerdict(
    subtitle: String?, text: String, input: [Character],
    isDigits: Bool, segments: [String] = []
  ) -> FullPinyinVerdict {
    let unjudged = FullPinyinVerdict(kind: .unjudged, initialMismatch: false)
    guard let subtitle else { return unjudged }
    // 单趟标量扫描切音节并直接转当前码制形式 (不跟手:
    // 旧实现每候选 lowercased + 两次 replacingOccurrences
    // + split + 新建 26 项字典, 100 候选每键全跑)。
    // 语义与旧实现一致: ［］/空格/' 是分隔符, 大写转
    // 小写, 其余非 a-z 字符使整条不判。
    var syllables: [[Character]] = []
    var syllableHeads: [String?] = []
    var syllableInitials: [Character] = []
    var current: [Character] = []
    var currentHead: [Character] = []
    var currentInitial: Character = " "
    func endSyllable() {
      guard !current.isEmpty else { return }
      syllables.append(current)
      syllableHeads.append(
        currentHead.count == 2 ? String(currentHead) : nil)
      syllableInitials.append(currentInitial)
      current = []
      currentHead = []
    }
    for scalar in subtitle.unicodeScalars {
      switch scalar.value {
      case 0x20, 0x27, 0xFF3B, 0xFF3D: // 空格 ' ［ ］
        endSyllable()
      case 0x41...0x5A, 0x61...0x7A: // A-Z a-z
        let lower = Character(UnicodeScalar(
          scalar.value >= 0x61 ? scalar.value : scalar.value + 32)!)
        if current.isEmpty { currentInitial = lower }
        if currentHead.count < 2 { currentHead.append(lower) }
        if isDigits {
          guard let digit = pinyinInitialDigitMap[lower] else {
            return unjudged
          }
          current.append(digit)
        } else {
          current.append(lower)
        }
      default:
        return unjudged
      }
    }
    endSyllable()
    // syllableHeads 记每音节前两字母: zh/ch/sh 双字母
    // 声母简拼选项靠它判定 (数字形式丢了字母信息)。
    guard syllables.count >= 2, syllables.count == text.count else {
      return unjudged
    }
    // 声母不对齐: preedit 段数与音节数一致时, 单字母
    // 段的字母须等于该音节声母 (w'tao: 一套 yi 的
    // y != w; w'm: 这么 zhe'me 九键同键 96 但 z != w,
    // 一年 yi'nian 同理, 只有我们 wo'men 声母全对)。
    // 末段也查: 整串简拼每段都是单字母。
    var initialMismatch = false
    if segments.count == syllables.count {
      for index in 0..<syllables.count {
        let segment = segments[index]
        if segment.count == 1, let letter = segment.first,
           letter.isLetter, letter != syllableInitials[index] {
          initialMismatch = true
        }
      }
    }
    // DP 状态编码: pos<<3 | nonFinalInitial<<2 |
    // allInitial<<1 | anyInitial, 定长布尔数组代替 Set。
    var states = [Bool](repeating: false, count: (input.count + 1) * 8)
    states[0b010] = true // pos0, 全简拼至今, 未用简拼
    var best: FullPinyinVerdict.Kind?
    func consider(_ kind: FullPinyinVerdict.Kind) {
      // 优先级: 全覆盖 > 合规 > 非末简拼。
      let rank: (FullPinyinVerdict.Kind) -> Int = {
        switch $0 {
        case .fullCoverage: return 0
        case .compliant: return 1
        case .nonFinalInitialOnly: return 2
        case .unjudged: return 3
        }
      }
      if best == nil || rank(kind) < rank(best!) { best = kind }
    }
    for (index, full) in syllables.enumerated() {
      let isLast = index == syllables.count - 1
      // 简拼选项: 首字母一位; zh/ch/sh 双字母 (九键两位
      // 数字 / 26 键两位字母), 且须短于全拼。
      var initials: [[Character]] = []
      if full.count >= 2 {
        initials.append(Array(full.prefix(1)))
        if let head = syllableHeads[index], head == "zh" || head == "ch"
          || head == "sh" {
          initials.append(Array(full.prefix(2)))
        }
        initials = initials.filter { $0.count < full.count }
      }
      var next = [Bool](repeating: false, count: (input.count + 1) * 8)
      var anyNext = false
      for state in states.indices where states[state] {
        let pos = state >> 3
        let nonFinalInitial = (state >> 2) & 1 == 1
        let allInitial = (state >> 1) & 1 == 1
        let anyInitial = state & 1 == 1
        if pos == input.count {
          // 输入已吃完, 剩余音节未打 (补全候选)。
          consider(nonFinalInitial && !allInitial
            ? .nonFinalInitialOnly : .compliant)
          continue
        }
        if pos + full.count <= input.count,
           zip(full, input[pos..<(pos + full.count)]).allSatisfy({ $0 == $1 }) {
          let nextState = ((pos + full.count) << 3)
            | (nonFinalInitial ? 0b100 : 0)
            | (anyInitial ? 0b001 : 0)
          next[nextState] = true
          anyNext = true
        }
        for initial in initials
        where pos + initial.count <= input.count
          && zip(initial, input[pos..<(pos + initial.count)])
            .allSatisfy({ $0 == $1 }) {
          let nextState = ((pos + initial.count) << 3)
            | ((nonFinalInitial || !isLast) ? 0b100 : 0)
            | (allInitial ? 0b010 : 0)
            | 0b001
          next[nextState] = true
          anyNext = true
        }
      }
      states = next
      if !anyNext { break }
    }
    for state in states.indices where states[state] {
      let pos = state >> 3
      let nonFinalInitial = (state >> 2) & 1 == 1
      let allInitial = (state >> 1) & 1 == 1
      let anyInitial = state & 1 == 1
      if pos == input.count, !anyInitial {
        consider(.fullCoverage)
      } else if allInitial && pos == input.count {
        consider(.compliant) // 整串声母简拼例外
      } else if nonFinalInitial {
        consider(.nonFinalInitialOnly)
      } else {
        consider(.compliant)
      }
    }
    guard let best else {
      // DP 无对齐路径 (26 键 w'm 的这么 zhe'me) 也要
      // 带出声母不对齐, 否则不判候选留在首组占位。
      return FullPinyinVerdict(
        kind: .unjudged, initialMismatch: initialMismatch)
    }
    return FullPinyinVerdict(
      kind: best, initialMismatch: initialMismatch)
  }

  /// QWERTY 行列坐标 (行, 列), 触点重排邻键判定用。
  /// 静态表: 旧实现每键重建 26 项字典。
  private static let qwertyPosition: [Character: (Int, Int)] = {
    var position: [Character: (Int, Int)] = [:]
    for (r, row) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
      for (c, ch) in row.enumerated() { position[ch] = (r, c) }
    }
    return position
  }()

  /// 触点感知纠错重排 (智能纠错常开): 纠错候选 (注释拼音与
  /// 输入等长、恰差一位、且差位是邻键替换) 按该位触点偏移
  /// 方向加权——触点偏右且纠正字母在右邻键, 说明手指够向
  /// 右边, 该候选更可信。只在纠错候选之间稳定重排, 不越过
  /// 精确候选 (注释拼音 == 输入或为其前缀)。触点序列与输入
  /// 对不齐 (退格/选词后) 时整体跳过, 不猜。
  @MainActor
  private func applyTouchBiasRerank(_ candidates: [CandidateSuggestion], input: String) -> [CandidateSuggestion] {
    // 智能纠错常开 (2026-12-27 去容错开关): 触点重排常开,
    // 仍只在纠错候选间重排、不越精确。
    guard candidates.count > 1 else { return candidates }
    // 输入码先验纯字母再分配数组 (九键数字码在此直接
    // 返回, 不做 lowercased/Array 分配; 大写与旧实现
    // 一样转小写后参与判定)。
    guard input.count >= 2,
          input.unicodeScalars.allSatisfy({
            (0x61...0x7A).contains($0.value) || (0x41...0x5A).contains($0.value)
          })
    else { return candidates }
    let inputChars = Array(input.lowercased())
    let touches = TouchBiasStore.recent(inputChars.count)
    guard touches.count == inputChars.count,
          zip(touches, inputChars).allSatisfy({ $0.character == String($1) }) else { return candidates }
    let position = Self.qwertyPosition
    func score(_ candidate: CandidateSuggestion) -> Double? {
      guard let subtitle = candidate.subtitle else { return nil }
      // 单趟标量扫描找唯一差异位 (旧实现每候选
      // lowercased+filter 分配字母数组再 enumerated/filter
      // 分配差异数组, 100 候选每键全跑)。语义一致:
      // 只取 a-z 字母 (大写转小写), 字母数须与输入等长,
      // 恰差一位且差位是邻键替换。
      var letterIndex = 0
      var diffOffset = -1
      var diffFrom: Character = " "
      var diffTo: Character = " "
      for scalar in subtitle.unicodeScalars {
        let value: UInt32
        switch scalar.value {
        case 0x61...0x7A: value = scalar.value
        case 0x41...0x5A: value = scalar.value + 32
        default: continue
        }
        guard letterIndex < inputChars.count else { return nil }
        let letter = Character(UnicodeScalar(value)!)
        if letter != inputChars[letterIndex] {
          guard diffOffset < 0 else { return nil }
          diffOffset = letterIndex
          diffFrom = inputChars[letterIndex]
          diffTo = letter
        }
        letterIndex += 1
      }
      guard letterIndex == inputChars.count, diffOffset >= 0,
            let from = position[diffFrom],
            let to = position[diffTo] else { return nil }
      let dRow = to.0 - from.0, dCol = to.1 - from.1
      guard abs(dRow) <= 1, abs(dCol) <= 1, dRow != 0 || dCol != 0 else { return nil }
      let touch = touches[diffOffset]
      // 偏移方向与邻键方向一致程度: 同向为正。
      return Double(dCol) * touch.dx + Double(dRow) * touch.dy
    }
    let scores = candidates.map(score)
    guard scores.contains(where: { ($0 ?? 0) > 0.12 }) else { return candidates }
    // 稳定重排: 精确候选 (score nil 且注释匹配输入) 保持原位序
    // 在前段; 纠错候选按 score 降序; 其余保持原序殿后。
    // 269 同类扫: filter/sorted 三元链拆显式类型。
    var indexed: [(offset: Int,
                   element: CandidateSuggestion)] = []
    for (offset, candidate) in candidates.enumerated() {
      indexed.append((offset: offset, element: candidate))
    }
    var corrected: [(offset: Int,
                     element: CandidateSuggestion)] = []
    var others: [(offset: Int,
                  element: CandidateSuggestion)] = []
    for item in indexed {
      if scores[item.offset] != nil {
        corrected.append(item)
      } else {
        others.append(item)
      }
    }
    corrected.sort {
      let scoreA: Double = scores[$0.offset] ?? 0
      let scoreB: Double = scores[$1.offset] ?? 0
      if scoreA != scoreB { return scoreA > scoreB }
      return $0.offset < $1.offset
    }
    // 纠错候选不越过第一个精确候选之前的位置: 拼回时把纠错组
    // 放在 others 的原首个纠错位置处。
    guard let firstCorrected = indexed.firstIndex(where: { scores[$0.offset] != nil }) else { return candidates }
    var result = others.map { $0.element }
    result.insert(contentsOf: corrected.map { $0.element },
                  at: min(firstCorrected, result.count))
    return result
  }

  /// 同桶内上下文重排: 前 10 名内任意非零分可动 (step7
  /// 规格); 11-30 名只准强信号进入 (262 上下文实测:
  /// 买了三->瓶 rank20, 旧 head=10 把 intended 挡在重排
  /// 外, 前文再对也升不了位)。强信号门槛 0.65 ≈ 一次
  /// 纠错学习 log1p(1)=0.69 或内置搭配保底 1.4+, 首选
  /// 低权重学习 (0.3 -> 0.26) 不够格从深位跳前排, 防
  /// 弱信号误升。重排只在 candidateClassBucket 同桶内
  /// 换槽位: exact 全覆盖桶0 内部可重排, 桶外候选永不
  /// 越过桶0 (不变量写在函数内, 不靠后置分区兜底)。
  /// 智能候选排序关时原样返回。
  @MainActor
  func applyContextRerank(
    _ candidates: [CandidateSuggestion], prefix: String,
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    guard UserDefaults.hamster.smartCandidateRankingEnabled, candidates.count > 1 else {
      return candidates
    }
    let headCount = min(30, candidates.count)
    let head = Array(candidates[..<headCount])
    let store = ContextFreqStore.shared
    // 批量打分: 一次加锁/代次检查给前 30 名 (不跟手)。
    // score 含候选内部对子 (同桶排序用); contextScore
    // 只含前文->候选跨段信号 (深位准入/晋升判据用)。
    let batchScores = store.scoresWithContext(
      candidates: head.map { $0.text }, prefix: prefix)
    let scored = head.enumerated().map { offset, candidate in
      (offset: offset, candidate: candidate, score: batchScores[offset].total,
       contextScore: batchScores[offset].context)
    }
    guard scored.contains(where: { $0.score != 0 }) else { return candidates }
    // 前 10 名全部作槽位 (含未打分单字: 旧口径单字未
    // 打分钉死槽位, 强上下文单字 intended 只能在自己
    // 槽位里转, 瓶升不了位); 11-30 名只准强信号进。
    // 常用语/emoji 特殊候选不参与, 槽位固定。
    let eligible = scored.filter {
      $0.candidate.index >= 0
        && ($0.offset < 10 || $0.contextScore >= 0.65)
    }
    var result = candidates
    if segments.isEmpty {
      let slots = eligible.map { $0.offset }
      let sorted = eligible.sorted {
        $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset
      }
      for (slot, item) in zip(slots, sorted) { result[slot] = item.candidate }
    } else {
      // 强上下文晋升 (262; 270 剂量门 1.4->1.1): 内置
      // 搭配保底 1.6 照晋升; 个人学习首选权重 0.5 后
      // 首选 3 次跨段分 1.37 过门、2 次 1.04 只深位
      // 准入, 纠错选 2 次过门。码全覆盖的同码异读
      // 候选按 exact 桶0 参与重排, 与终局分区
      // contextStrongTexts 同口径; 前缀/简拼永不晋升,
      // 不越 exact 全覆盖。
      let byBucket = Dictionary(grouping: eligible) { item in
        if item.contextScore >= 1.1,
           Self.isCodeFullCoverage(item.candidate, segments: segments) {
          return 0
        }
        return Self.candidateClassBucket(item.candidate, segments: segments)
      }
      for (_, group) in byBucket where group.count > 1 {
        let slots = group.map { $0.offset }.sorted()
        let sorted = group.sorted {
          $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset
        }
        for (slot, item) in zip(slots, sorted) { result[slot] = item.candidate }
      }
    }
    return result
  }

  /// Emoji 联想追加 (默认关): 首选含关键词时把 emoji 追加在
  /// 前 10 名之后 (候选不足 10 时追加末尾), 不动引擎候选
  /// 相对顺序。index = -2 标记, 点选走 selectCandidate 的
  /// emoji 分支。
  @MainActor
  private func appendingEmojiAssociation(to candidates: [CandidateSuggestion]) -> [CandidateSuggestion] {
    // 274: 只认首个引擎候选时, 首选在分区前是填充词
    // (ha'ha 分区前还不领衔) 就永不生成 😂; 认前 8
    // 个汉字候选任一命中联想表 (与终局相关性口径
    // frontTexts 前 8 一致), 分区再安置到第一行非首位。
    guard UserDefaults.hamster.emojiAssociationEnabled,
          !candidates.contains(where: { $0.index == -2 }),
          let emoji = candidates
            .filter({ $0.index >= 0 })
            .prefix(8)
            .compactMap({
              EmojiAssociation.emoji(forCandidateText: $0.text)
            })
            .first else {
      return candidates
    }
    var result = candidates
    let insertAt = min(10, result.count)
    result.insert(
      CandidateSuggestion(index: -2, label: "", text: emoji, isAutocomplete: false, subtitle: "Emoji"),
      at: insertAt)
    return result
  }

  /// 高亮胶囊归一 (270 审计B): 全表只留一个胶囊,
  /// 且恒在显示首位, 显示首位恒为空格上屏目标。
  /// 空格目标 = 分段短词 (index=-4, 在首位或常用语
  /// 之后时空格走短词分支) 或首个引擎候选
  /// (index>=0); 无引擎候选 (联想/常用语单挂) 时
  /// 即首位本身。旧实现只把胶囊标志移到空格目标
  /// 身上、不动序: 常用语 (-1) 前置、智能纠错 (-3)
  /// 桶1 压简拼引擎词、相关 emoji (-2) 插前排时,
  /// 非空格目标排在空格目标之前, 胶囊落在第二/三
  /// 位 (269 w'm'y 我们气泡第二、l'b'j 雷阿伦气泡
  /// 第三), 首位看着像首选、空格却上屏第二/三位。
  /// 现把空格目标稳定提到首位 (其余相对序不变),
  /// 非目标负下标项退到其后仍在前排可达; 空格
  /// 语义不变 (仍选原空格目标), 只是显示不再撒谎。
  /// 所有写 suggestions 的入口都过一遍这里。
  static func normalizedHighlight(
    _ candidates: [CandidateSuggestion]
  ) -> [CandidateSuggestion] {
    guard !candidates.isEmpty else { return candidates }
    var target = candidates.firstIndex { $0.index >= 0 } ?? 0
    if candidates[0].index == -4 {
      target = 0
    } else if candidates.count > 1,
              candidates[0].index == -1,
              candidates[1].index == -4 {
      target = 1
    }
    // 已归一 (目标已在首位且只有首位带胶囊) 时不
    // 重建数组, 免得每键多发一轮 @Published。
    let alreadyNormalized = target == 0
      && candidates.enumerated().allSatisfy {
        $0.element.isAutocomplete == ($0.offset == 0)
      }
    guard !alreadyNormalized else { return candidates }
    var ordered = candidates
    if target > 0 {
      let head = ordered.remove(at: target)
      ordered.insert(head, at: 0)
    }
    return ordered.enumerated().map { offset, suggestion in
      var s = suggestion
      s.isAutocomplete = offset == 0
      return s
    }
  }

  /// 把引擎高亮对齐到显示首位引擎候选 (空格上屏一致性):
  /// 引擎高亮不在显示首位时移过去 (含首位就是引擎
  /// #0、但高亮停在后面候选上的情况——旧实现以
  /// first.index == 0 早退, 胶囊/空格目标留在第 4 位
  /// 如果上, 首位却是说过)。胶囊标志随后归一到空格
  /// 目标, 移高亮失败也归一并记日志, 不让胶囊游荡。
  @MainActor
  func alignEngineHighlightToDisplayFirst() {
    // 有后台积压且不在流水线主段内时绝不摸引擎
    // (2026-12-23 闪退: 与后台影子查询并发 SIGSEGV)。
    guard externalSuggestionsKind == .none,
          enginePipeline.isExecutingMainPhase
            || !enginePipeline.hasPendingWork,
          let firstPos = suggestions.firstIndex(where: { $0.index >= 0 })
    else { return }
    var first = suggestions[firstPos]
    // 验证门 (空格路径): 显示首位的 engine index 可能
    // 已被影子恢复的重新分段作废, 先核对菜单该下标
    // 的文字; 不对就按文字找真实下标并修正显示表,
    // 找不到则不动高亮 (空格当刻还有 spaceGate 兜底
    // 直上屏/吞键, 不会提交没显示过的词)。
    let atClaimed = Rime.shared.candidateListWithIndex(
      index: first.index, andCount: 1).first?.text
    if atClaimed != first.text {
      if let found = engineMenuTextsForGate(
        displayedText: first.text, claimedIndex: first.index
      ).firstIndex(of: first.text) {
        first.index = found
        suggestions[firstPos] = first
      } else {
        Logger.statistics.info("align highlight: displayed first '\(first.text)' not in engine menu")
        suggestions = Self.normalizedHighlight(suggestions)
        return
      }
    }
    let menu = Rime.shared.context().menu
    let current = menu.map { Int($0.pageSize * $0.pageNo + $0.highlightedCandidateIndex) } ?? -1
    if current != first.index {
      let landed = moveEngineHighlightTo(first.index)
      if landed != first.index {
        Logger.statistics.info("context rerank: highlight align to \(first.index) failed (landed \(landed)), display reordered only")
      }
    }
    suggestions = Self.normalizedHighlight(suggestions)
  }

  /// 智能纠错整句备选 (长按候选菜单用): 当前显示序第 2-10
  /// 名引擎候选 (整句备选), 返回 (显示下标, 文字)。开关关
  /// 或外部建议时为空。点选走 selectCandidate(显示下标),
  /// 只换当前组字, 绝不改已上屏文字。
  @MainActor
  public func correctionAlternatives() -> [(displayIndex: Int, text: String)] {
    guard UserDefaults.hamster.smartCorrectionEnabled,
          externalSuggestionsKind == .none else { return [] }
    let engine = suggestions.enumerated().filter { $0.element.index >= 0 }
    guard engine.count > 1 else { return [] }
    return engine.dropFirst().prefix(9).map { (displayIndex: $0.offset, text: $0.element.text) }
  }

  /// 把常用语补全项挂到引擎候选前面 (没有时原样返回)。
  /// 补全记录 (phraseCompletion / phraseCompletionInput) 由
  /// phraseCompletionCandidate() 在算出匹配时同步, 这里只拼数组。
  @MainActor
  private func withPhraseCandidate(_ candidate: CandidateSuggestion?, prependedTo engineCandidates: [CandidateSuggestion]) -> [CandidateSuggestion] {
    guard let candidate = candidate else { return engineCandidates }
    return [candidate] + engineCandidates
  }

  /// 按当前 preedit 算常用语补全项 (中文组字用)。
  /// 输入取 preedit 末尾的字母/数字串 (已提交的中文不在其中);
  /// 含数字按九宫格数字码匹配, 纯字母按字面/拼音前缀匹配。
  /// 有匹配时同步 phraseCompletion / phraseCompletionInput 记录,
  /// 无匹配时清掉旧记录。中文组字时 deletePrefixCount = 0。
  @MainActor
  private func phraseCompletionCandidate(preedit: String) -> CandidateSuggestion? {
    let typed = PhraseAutocomplete.currentTypedInput(fromPreedit: preedit)
    guard !typed.isEmpty else {
      self.phraseCompletion = nil
      self.phraseCompletionInput = ""
      return nil
    }
    let kind: PhraseAutocomplete.Kind = typed.contains(where: { $0.isNumber }) ? .t9Digits : .latin
    guard let phrase = PhraseAutocomplete.completion(
      forTypedInput: typed, kind: kind, phrases: UserDefaults.hamster.commonPhrases
    ) else {
      self.phraseCompletion = nil
      self.phraseCompletionInput = ""
      return nil
    }
    // 常用语补全不走候选显示过滤: 同词已被 permanent 忘记
    // 时不从补全旁路顶回来 (按当前输入码命中范围判)。
    guard !isPermanentlySuppressed(text: phrase, code: typed) else {
      self.phraseCompletion = nil
      self.phraseCompletionInput = ""
      return nil
    }
    self.phraseCompletion = (phrase: phrase, typedLength: typed.count, deletePrefixCount: 0)
    self.phraseCompletionInput = typed
    return CandidateSuggestion(index: -1, label: "", text: phrase, isAutocomplete: true, subtitle: "常用语")
  }

  /// 英文/数字键盘的常用语补全 (VC 在 textDidChange 里驱动):
  /// 打字不走 RIME, 按文档光标前连续的字母/数字串查常用语前缀。
  /// 有匹配时 suggestions 只有补全项 (英文/数字键盘没有引擎候选);
  /// 无匹配或输入为空时只清自己挂的补全项, 不动引擎候选。
  /// 点选时 deletePrefixCount = 已输入长度 (输入已在文档里, 要先删掉)。
  @MainActor
  func updatePhraseCompletionForDirectInput(typedInput: String, kind: PhraseAutocomplete.Kind) {
    guard !typedInput.isEmpty,
          let phrase = PhraseAutocomplete.completion(
            forTypedInput: typedInput, kind: kind, phrases: UserDefaults.hamster.commonPhrases
          ),
          !isPermanentlySuppressed(text: phrase, code: typedInput) else {
      clearPhraseCompletion()
      return
    }
    self.phraseCompletion = (phrase: phrase, typedLength: typedInput.count, deletePrefixCount: typedInput.count)
    self.phraseCompletionInput = typedInput
    self.suggestions = [CandidateSuggestion(index: -1, label: "", text: phrase, isAutocomplete: true, subtitle: "常用语")]
  }

  /// 清掉当前展示的常用语补全 (只摘掉补全项, 引擎候选保留)。
  /// 当前没有补全在展示时什么都不做 (不动引擎候选)。
  @MainActor
  func clearPhraseCompletion() {
    guard phraseCompletion != nil else { return }
    phraseCompletion = nil
    phraseCompletionInput = ""
    if let index = suggestions.firstIndex(where: { $0.index == -1 }) {
      suggestions.remove(at: index)
      // 摘掉常用语后首位/胶囊重新归一 (270 审计B:
      // 变异型写入同样不许绕过归一)。
      suggestions = Self.normalizedHighlight(suggestions)
    }
  }

  /// 分页：下一页。抓取在后台引擎队列批量进行 (长组字
  /// 首屏封顶 5~6 个保帧, 展开后不能只有这么点), 主线程
  /// 只做抑制过滤与追加; 一批被过滤得太少且引擎还有候选
  /// 时自动续抓下一批, 滚动分页不中断。
  @MainActor
  func nextPage() {
    loadMoreCandidates(targetAdditional: 24, autoRoundsLeft: 2, maxTotal: Int.max / 2)
  }

  /// 组字停顿预取展开列表 (2026-12-24): 281 起
  /// 只在 idle 影子到期后零延迟排程 (同 idle 口
  /// 径, 打字中不排), 停顿后后台续抓补满 + 捕获短词影子
  /// 进缓存 (不合并, 见 expandedShadowCache), 用户点
  /// 展开时首帧即完整分组表。2026-12-26 修三处预取
  /// 失效: (a) 触发时按键流水线还没排空旧实现直接
  /// 丢弃且无人重排, 长句停顿后展开仍要现抓——现在
  /// 同输入还有按键积压时 150ms 后重试 (至多 3 次);
  /// (b) 候选已 >=48/续抓已耗尽时旧 guard 整条跳过,
  /// 短词影子永远没预取, 展开后影子波次约 1 秒才
  /// 追加——现在只挡已完整/已展开, 影子捕获照跑;
  /// (c) 输入已变仍直接放弃 (新输入的 syncContext
  /// 会重排)。
  @MainActor
  func scheduleExpandedCandidatePrefetch(
    fullKeys: String, preedit: String, attemptsLeft: Int = 3,
    delay: TimeInterval = 0.22
  ) {
    expandedPrefetchWorkItem?.cancel()
    guard !fullKeys.isEmpty,
          externalSuggestionsKind == .none,
          !isShowingPrefixCandidates
    else { return }
    let initialRemainingKeys = sidebarRemainder(
      fullKeys: fullKeys).remainingKeys
    guard !shouldSkipBackgroundShadowReplay(
            preedit: preedit, fullKeys: fullKeys,
            remainingKeys: initialRemainingKeys),
          expandedAttemptedInput != fullKeys,
          !(expandedFrozenInput == fullKeys
            && expandedFrozenPreedit == preedit
            && !expandedFrozenTable.isEmpty),
          Self.effectiveSegmentCount(
            preedit: preedit, candidates: suggestions) >= 1,
          expandedListCompleteInput != fullKeys
            || (expandedShortWordsInput != fullKeys
              && expandedShadowCacheInput != fullKeys)
    else { return }
    let workItem = DispatchWorkItem { [weak self] in
      guard let self,
            self.enginePipeline.appliedInputKeys == fullKeys,
            self.externalSuggestionsKind == .none,
            !self.enginePipeline.hasUrgentClear
      else { return }
      if self.enginePipeline.pendingKeyCount > 0 {
        if attemptsLeft > 0 {
          self.scheduleExpandedCandidatePrefetch(
            fullKeys: fullKeys, preedit: preedit,
            attemptsLeft: attemptsLeft - 1, delay: 0.15)
        }
        return
      }
      // 276 停顿补齐: 打字中被新键让行的整音节/
      // 短词影子在此重调度 (in-flight/缓存去重),
      // 锚点不因快打永久缺席; 合并仍认 urgent。
      // 278 P0: 这是 idle 阶段同代数恢复路径
      // (220ms 防抖停顿后才跑), 不是每键波;
      // 单波整音节段被检查点中止时靠它补齐,
      // 故保留 scheduleFullParseShadow 不并入
      // 每键单波 (展开捕获/续抓同时机与 CPU
      // 风险, 不折进单波)。
      let remainingKeys =
        self.sidebarRemainder(fullKeys: fullKeys).remainingKeys
      guard !self.shouldSkipBackgroundShadowReplay(
        preedit: preedit, fullKeys: fullKeys,
        remainingKeys: remainingKeys)
      else { return }
      self.scheduleFullParseShadow(
        exact: self.suggestions, fullKeys: fullKeys,
        remainingKeys: remainingKeys, preedit: preedit)
      // 短词影子不于此补齐: sync 已调度, 被让行后
      // 展开影子补; 预取队列先给展开捕获/续抓,
      // 首帧完整优先于主条短词二次合并。
      self.loadMoreCandidatesForExpandedView(prefetchOnly: true)
    }
    expandedPrefetchWorkItem = workItem
    // 281: 预取同 idle 口径——idle 影子到期时
    // delay=0 立即排 (停顿已确认), 其余调用方
    // (积压耗尽补齐) 保留 220ms 防抖; 积压重试
    // 150ms。打字中预取不再每键排程。
    DispatchQueue.main.asyncAfter(
      deadline: .now() + delay, execute: workItem)
  }

  /// 展开候选网格时主动补满: 后台续抓到约 48 个可见
  /// 候选, 并补分段短词 (整句候选弱时短词打头填充)。
  /// 预取已补满同输入时直接返回, 打开展开零续抓。
  @MainActor
  func loadMoreCandidatesForExpandedView(
    prefetchOnly: Bool = false
  ) {
    guard externalSuggestionsKind == .none,
          !isShowingPrefixCandidates else { return }
    let fullKeys = enginePipeline.appliedInputKeys
    guard !fullKeys.isEmpty else { return }
    // 一致性测试记录器钩子 6/9: 预取不是用户操作不记。
    if !prefetchOnly {
      TestRecorder.shared.beginOp(
        ["type": "expandCandidates"],
        call: "loadMoreCandidatesForExpandedView",
        args: [:], context: self)
    }
    defer { if !prefetchOnly { TestRecorder.shared.endOp() } }
    // 预取续抓候选 (append-only 合并, 主条可见项不
    // 动) + 捕获短词影子进缓存 (不合并, 主条不被顶
    // 移); 真打开展开时缓存影子同步合并进首帧, 没
    // 缓存才现调度影子 (旧路径, 结果异步追加一波)。
    // 预取未含短词合并时不标记完整 (审计 6): 打开展
    // 开仍会补短词, 不会因预取"补满"只剩垃圾整句。
    let preedit = rimeContext?.composition.preedit ?? ""
    // 270 冻结命中: 同 composition 重开原样恢复
    // 定格表, 零续抓零影子 (旧 263 在 <48 时清
    // attempted 重开续抓更深页, 是 269 两次打开
    // 尾部不同的主因; 补满终点已改确定性, 见
    // loadMoreCandidates, 首填不再被时间预算截断,
    // 不需要靠重开续补缺失)。预取命中冻结同样
    // 直接返回, 不在收起态偷偷续抓改表。
    if expandedFrozenInput == fullKeys,
       expandedFrozenPreedit == preedit,
       !expandedFrozenTable.isEmpty {
      if !prefetchOnly {
        // gate270 C09: 恢复时作废全部在飞异步波
        // (影子/续抓波恢复后仍追加 64->65):
        // partial/tolerance 代数同步管线、续抓
        // token、短词影子 in-flight、预取 workItem
        // 一并失效, 并置恢复锁定, 恢复后零追加。
        partialWordGeneration += 1
        enginePipeline.setPartialGeneration(
          partialWordGeneration)
        toleranceGeneration += 1
        enginePipeline.setToleranceGeneration(
          toleranceGeneration)
        candidateFetchToken += 1
        candidateFetchInFlightToken = nil
        expandedShortWordsInFlightInput = ""
        expandedPrefetchWorkItem?.cancel()
        expandedPrefetchWorkItem = nil
        expandedFrozenRestoredInput = fullKeys
        expandedAttemptedInput = fullKeys
        // 277: 冻结表定格时已是分区序 (发布路分区 +
        // 快照按分区序合并), 恢复原样发布不再分区——
        // 再跑一遍分区会翻动尾部分区内序, 重复展开
        // 与首开不一致 (gate repeat-expand C04/C16)。
        if !Self.sameCandidateTable(
          expandedFrozenTable, suggestions) {
          suggestions =
            Self.normalizedHighlight(expandedFrozenTable)
        }
      }
      return
    }
    // 281 展开立即补影子: 待发 idle 影子当刻
    // 建单波 (partial/tolerance 段展开自有调度
    // 不覆盖), 不等停顿; 无待发无操作。预取
    // 定时器一并取消 (展开自有续抓/短词调度,
    // 预取 guard 认 attempted 也会自退)。
    if !prefetchOnly {
      expandedPrefetchWorkItem?.cancel()
      expandedPrefetchWorkItem = nil
      firePendingShadowWavesNow()
    }
    // 276 展开补齐: 整音节影子被打字/点选让行后
    // 打开展开在此重调度 (缓存命中同步合并进首帧,
    // 在飞登记挡冻结定格), 锚点展开可达不丢。
    scheduleFullParseShadow(
      exact: suggestions, fullKeys: fullKeys,
      remainingKeys: sidebarRemainder(
        fullKeys: fullKeys).remainingKeys,
      preedit: preedit)
    if !prefetchOnly {
      // 首填还在飞时重开: 不再启动第二轮续抓/
      // 影子, 展开视图 append-only 等在飞波次
      // 排空后定格。attempted 已落但未定格且无
      // 在飞 = 上次补满被跳过/中止/影子失败,
      // 落到下面重试确定性补满 (不靠 <48 判)。
      // gate270 的跨 composition 缓存恢复 (J08
      // 同串重打恒同表) 未合并: stage270 口径
      // 退格改串再打回是新 composition 重算,
      // 且缓存只按 fullKeys 不带 preedit/学习态,
      // 有复活旧表风险; 同 composition 重开一致
      // 由上方冻结命中 + 恢复作废在飞波保证。
      if expandedAttemptedInput == fullKeys,
         expandedFillInFlight {
        return
      }
      // 276: incomplete (续抓被在飞 token/影子让行
      // 挡住) 时重开重试补满, 不被 attempted 永久挡。
      if expandedAttemptedInput == fullKeys,
         expandedFillIncompleteInput != fullKeys { return }
      expandedAttemptedInput = fullKeys
    } else if expandedAttemptedInput == fullKeys {
      return
    }
    if expandedShortWordsInput != fullKeys,
       Self.effectiveSegmentCount(
         preedit: preedit, candidates: suggestions) >= 2 {
      let remainingKeys =
        sidebarRemainder(fullKeys: fullKeys).remainingKeys
      if !prefetchOnly,
         expandedShadowCacheInput == fullKeys,
         expandedShadowCachePreedit == preedit,
         let cachedShadow = expandedShadowCache {
        expandedShadowCache = nil
        expandedShadowCacheInput = ""
        expandedShadowCachePreedit = ""
        applyExpandedShortWordShadow(
          cachedShadow, fullKeys: fullKeys, preedit: preedit)
      } else if prefetchOnly {
        scheduleExpandedShortWordsCaptureOnly(
          fullKeys: fullKeys, remainingKeys: remainingKeys,
          preedit: preedit)
      } else {
        scheduleExpandedShortWords(
          fullKeys: fullKeys, remainingKeys: remainingKeys,
          preedit: preedit)
      }
    }
    guard expandedListCompleteInput != fullKeys else {
      captureExpandedFrozenTableIfSettled()
      return
    }
    // 展开目标按段数分档 (2026-12-26 长句展开约 1 秒
    // 追加): 长组字 (>=5 段) 引擎深页几乎全是整句
    // 变体/垃圾, 为凑 48 自动续抓至多 7 轮 (harness
    // 长句 29 码: 8->12 个用了 1192ms, 截图串 17->23
    // 用了 1316ms), 收益全在前一两轮。长组字目标 24
    // (够填满展开视口, 再深靠滚动 nextPage 到 96);
    // 短组字保持 48 (候选词 9 码 19->48 仅 134ms)。
    let segments = Self.effectiveSegmentCount(
      preedit: preedit, candidates: suggestions)
    // 263: 长组字目标 24 实测只剩约 19 且不满屏 (分组
    // 封顶/未核验摘除再砍一截), 用户判缺失严重。目标
    // 统一 48; 300ms 预算 + 低收益止损仍封单轮耗时,
    // 深页靠滚动 nextPage 到 96。
    // 展开分页懒加载 (用户 2026-12-28): 首屏只抓
    // 一页 (24), 滑动再 nextPage 续抓, 候选总量
    // 不封顶; 省性能不靠删候选靠分页。
    let expandTarget = 24
    let missing = expandTarget - suggestions.count
    if missing > 0 {
      loadMoreCandidates(
        targetAdditional: missing, autoRoundsLeft: 3,
        maxTotal: expandTarget)
    } else if expandedShortWordsInput == fullKeys
      || segments < 3 {
      expandedListCompleteInput = fullKeys
    }
    // 同步路径已齐 (缓存影子已合并/无需续抓) 时
    // 在此定格; 异步补满在飞时守卫自动跳过,
    // 排空落点再定格。
    captureExpandedFrozenTableIfSettled()
  }

  /// 268 可见前排冻结: 同输入异步波次 (影子/续抓/
  /// 预取) 合并后, 已显示前 `count` 项的成员与相对
  /// 序不变, 新增项只能进前排之后。旧 stabilizedMerge
  /// 只保类内序、终局分区仍跨类搬动前排, groupedInsert
  /// 把新增短词插进前排组——用户正看着的前排被晚到
  /// 波次重排 (闪动/点错位)。纠错波次 (-3) 不走这里:
  /// 精确弱时前排本是垃圾, 纠错必须能进前排, 靠单波
  /// 发布收口。首抓池确定性加深后, 续抓才到的精确
  /// 候选极少, 冻结不再系统性压住精确单字。
  static func freezeVisibleFront(
    old: [CandidateSuggestion], new: [CandidateSuggestion],
    count: Int = 8
  ) -> [CandidateSuggestion] {
    guard !old.isEmpty, !new.isEmpty else { return new }
    let newByText = Dictionary(
      new.map { ($0.text, $0) }, uniquingKeysWith: { first, _ in first })
    var front: [CandidateSuggestion] = []
    var frontTexts = Set<String>()
    for candidate in old.prefix(count) {
      if let fresh = newByText[candidate.text],
         frontTexts.insert(candidate.text).inserted {
        front.append(fresh)
      }
    }
    guard !front.isEmpty else { return new }
    return front + new.filter { !frontTexts.contains($0.text) }
  }

  /// 发布签名比较 (text/index/高亮): 同表不重复赋值,
  /// @Published 同值也发、每发一轮候选栏 reload。
  static func sameCandidateTable(
    _ a: [CandidateSuggestion], _ b: [CandidateSuggestion]
  ) -> Bool {
    guard a.count == b.count else { return false }
    for (x, y) in zip(a, b)
    where x.text != y.text || x.index != y.index
      || x.isAutocomplete != y.isAutocomplete {
      return false
    }
    return true
  }

  /// 展开分页续抓后台批次结果（Wave 0 / P0-4）：纯值类型，后台队列只推进本地游标，
  /// 回到 `@MainActor` 后再提交 `fetchedCandidateEndIndex`。
  internal struct LoadMoreBatchResult {
    var raw: [CandidateSuggestion]
    var endIndex: Int
    var exhausted: Bool
    var aborted: Bool
  }

  /// 纯值隔离的分页抓取循环（Wave 0 / P0-4）：只接收主线程拍下的 `currentCount` 与
  /// `startFetchEndIndex` 值拷贝，不直接读写 `@MainActor` `suggestions` 或
  /// `fetchedCandidateEndIndex`，从类型与作用域上根除跨线程数据竞争。
  internal static func fetchMoreCandidateBatches(
    currentCount: Int,
    startFetchEndIndex: Int,
    targetAdditional: Int,
    maxTotal: Int,
    shouldPreempt: () -> Bool,
    fetchBatch: (_ startIndex: Int, _ requested: Int) -> [CandidateSuggestion]
  ) -> LoadMoreBatchResult {
    let room = max(0, maxTotal - currentCount)
    let want = min(targetAdditional, room) + 10
    var raw: [CandidateSuggestion] = []
    var cursor = startFetchEndIndex
    var exhausted = false
    var aborted = false
    var batches = 0
    while raw.count < want, batches < 4 {
      if shouldPreempt() {
        aborted = true
        break
      }
      batches += 1
      let requested = min(30, want - raw.count)
      let batch = fetchBatch(cursor, requested)
      if batch.isEmpty {
        exhausted = true
        break
      }
      cursor += batch.count
      raw.append(contentsOf: batch)
      if batch.count < requested {
        exhausted = true
        break
      }
    }
    return LoadMoreBatchResult(
      raw: raw,
      endIndex: cursor,
      exhausted: exhausted,
      aborted: aborted
    )
  }

  @MainActor
  private func loadMoreCandidates(
    targetAdditional: Int, autoRoundsLeft: Int, maxTotal: Int = 96
  ) {
    // 270 确定性续抓终点: 旧 300ms 总预算 + 每批
    // 80ms 截止/minCount 6 使同一 composition 补满
    // 深度随机器负载浮动, 263 又靠重开续补, 两次
    // 打开尾部必然不同。终点只由确定性量决定:
    // 目标量 (48/滚动 96) / 引擎耗尽 / 固定自动
    // 轮次 (展开 6) / 低收益止损 (新增数与目标的
    // 纯函数, 非时间)。每批 minCount == 请求量,
    // 池深恒定 (同 268 首抓口径, 耗尽返回更少仍
    // 确定)。代价: 慢深页单批等满, 不再被截止
    // 截断; 批数有界 (want<=58, 每批 30), 点选
    // 优先靠 droppable + 批间 urgent 让行 (中止
    // 记 incomplete 不定格半成品, 见下)。
    guard externalSuggestionsKind == .none,
          !isShowingPrefixCandidates,
          !candidateFetchExhausted else { return }
    let fullKeys = enginePipeline.appliedInputKeys
    // 276: 预取续抓在飞时展开续抓被 token 挡住,
    // 记 incomplete 待重开重试, 不定格半成品表。
    guard candidateFetchInFlightToken == nil else {
      if expandedAttemptedInput == fullKeys {
        expandedFillIncompleteInput = fullKeys
      }
      return
    }
    guard !fullKeys.isEmpty else { return }
    // 总量硬上限 (2026-12-26: 旧续抓只有下限没有上限,
    // 一批 30 全追加, 展开表 18->112、滚动分页 117->
    // 403 无限长, 深页全是垃圾)。展开补满封顶 48,
    // 滚动 loadMore 封顶 96; 已达上限直接标记完成。
    // Wave 0 / P0-4: 在主线程先拍值拷贝传入后台队列，
    // 消除跨线程无锁读取 @MainActor suggestions 的 Data Race。
    let currentCount = suggestions.count
    guard currentCount < maxTotal else {
      if maxTotal <= 48 { expandedListCompleteInput = fullKeys }
      return
    }
    candidateFetchToken += 1
    let token = candidateFetchToken
    candidateFetchInFlightToken = token
    // 270: 中止回滚分页游标, 重试从同一深度抓
    // 同一池, 不跳过中止批次的候选。
    // Wave 0 / P0-4: 主线程先拍游标值拷贝，后台只推进本地 cursor，
    // 回到主线程后再写回 fetchedCandidateEndIndex。
    let startFetchEndIndex = fetchedCandidateEndIndex
    if expandedFillIncompleteInput == fullKeys {
      expandedFillIncompleteInput = ""
    }
    var highlightIndex = 0
    if let menu = rimeContext?.menu {
      highlightIndex = Int(menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
    }
    final class FetchBox {
      var raw: [CandidateSuggestion] = []
      var endIndex = 0
      var exhausted = false
      var valid = false
      var aborted = false
    }
    let box = FetchBox()
    box.endIndex = startFetchEndIndex
    // 268 点选/按键优先: 续抓是纯补满, 改 droppable——
    // 旧实现非 droppable, 预取续抓排在点选前面整段
    // 跑完 (至多 4 批 x 80ms + 主段合并) 点选才执行
    // (tap queue 均值 24.6ms/峰值 211ms 的来源之一)。
    // 跳过时销 in-flight token 并通知展开视图放行。
    enqueueEngineOperation(
      droppable: true,
      onSkipped: { [weak self] in
        guard let self else { return }
        if self.candidateFetchInFlightToken == token {
          self.candidateFetchInFlightToken = nil
        }
        // 270: 被点选/按键跳过 = 补满未完成, 不
        // 定格; 重开 (或滚动) 重试确定性补满。
        self.expandedFillIncompleteInput = fullKeys
        self.noteExpandedFillSettled()
      },
      background: { [weak self] in
      guard let self, Rime.shared.getInputKeys() == fullKeys else { return }
      box.valid = true
      // 每批至多 30 个 (后台不堵帧); 抓到目标量 + 过滤余量为止,
      // 最多 4 批防引擎候选无限生成; 批间认 shouldPreemptShadow 让行。
      // Wave 0 / P0-4: 只消费主线程值拷贝 currentCount / startFetchEndIndex，
      // 严禁在后台线程读写 @MainActor suggestions 或 fetchedCandidateEndIndex。
      let result = Self.fetchMoreCandidateBatches(
        currentCount: currentCount,
        startFetchEndIndex: startFetchEndIndex,
        targetAdditional: targetAdditional,
        maxTotal: maxTotal,
        shouldPreempt: { self.enginePipeline.shouldPreemptShadow },
        fetchBatch: { cursor, requested in
          // 270: minCount == 请求量, 批深恒定不随
          // 80ms 截止浮动; 返回少于请求 = 引擎耗尽。
          self.candidateListLimit(
            index: cursor,
            highlightIndex: highlightIndex,
            count: requested,
            deadlineMs: 0, minCount: requested,
            trackFetchEnd: false)
        })
      box.raw = result.raw
      box.endIndex = result.endIndex
      box.exhausted = result.exhausted
      box.aborted = result.aborted
    }, main: { [weak self] in
      guard let self, self.candidateFetchInFlightToken == token else { return }
      self.candidateFetchInFlightToken = nil
      guard box.valid, token == self.candidateFetchToken,
            self.enginePipeline.appliedInputKeys == fullKeys,
            self.externalSuggestionsKind == .none else { return }
      if box.aborted {
        self.fetchedCandidateEndIndex = startFetchEndIndex
        self.expandedFillIncompleteInput = fullKeys
        self.noteExpandedFillSettled()
        return
      }
      self.fetchedCandidateEndIndex = box.endIndex
      if box.exhausted { self.candidateFetchExhausted = true }
      var matchCodes = [fullKeys]
      let remainingKeys = self.sidebarRemainder(fullKeys: fullKeys).remainingKeys
      if !remainingKeys.isEmpty, remainingKeys != fullKeys {
        matchCodes.append(remainingKeys)
      }
      let suppressed = self.suppressedEntries(matchCodes: matchCodes)
      // 续抓抑制逐候选判 exact 豁免 (与首屏
      // applyPinnedCandidates 同口径: 深页里的 exact
      // 候选不被异码抑制摘掉, da 展开里的大)。
      let suppressedByText = Dictionary(
        grouping: suppressed.filter {
          $0.mode == .permanent || $0.mode == .hidden
        }, by: { $0.text })
      let exactTargetCode = remainingKeys.isEmpty
        ? fullKeys : remainingKeys
      func refillSuppressed(_ candidate: CandidateSuggestion) -> Bool {
        guard let entries = suppressedByText[candidate.text] else {
          return false
        }
        return entries.contains {
          Self.suppressionApplies(
            entry: $0, candidate: candidate,
            targetCode: exactTargetCode)
        }
      }
      let existingIndexes = Set(self.suggestions.map { $0.index })
      let existingTexts = Set(self.suggestions.map { $0.text })
      // 续抓准入 (2026-12-26 真机展开整排 wa/li/ba/
      // Phoebe/单字母/数字/🅱️🅾️): 深页引擎原始候选
      // 里的非汉字准入尾与 emoji/符号不进表, 不再只
      // 沉绝对尾——展开网格会把尾部整排露出来, 沉尾
      // 等于展开里一排垃圾 (与 sinkEmoji 无关 emoji
      // 摘除同口径)。首屏表内既有准入尾/相关 emoji
      // 不动 (仍可达); 置顶豁免; 无汉字候选 (英文
      // 组字) 不过滤。
      let refillPinned = self.pinnedCandidateTexts(
        matchingCodes: matchCodes)
      let refillHasHan = self.suggestions.contains {
        Self.hasHanCandidateText($0.text)
      }
      let visibleCandidates = box.raw.filter {
        !refillSuppressed($0)
          && !existingIndexes.contains($0.index)
          && !existingTexts.contains($0.text)
          && !(refillHasHan
            && !refillPinned.contains($0.text)
            && (Self.isNonHanAdmissionTail($0.text)
              || Self.isEmojiOrSymbolCandidate($0.text)))
      }
      let refillSegments = Self.displaySegments(
        preedit: self.rimeContext?.composition.preedit ?? "",
        candidates: self.suggestions + visibleCandidates)
        .segments
      var candidates = self.applyRareCharDemotion(
        self.applyDictTierGate(
          self.demoteNonFullPinyinAndEmoji(
            visibleCandidates,
            remainingInput: remainingKeys.isEmpty ? fullKeys : remainingKeys,
            preedit: self.rimeContext?.composition.preedit,
            matchCodes: matchCodes),
          remainingInput: remainingKeys.isEmpty ? fullKeys : remainingKeys,
          expanded: true, matchingCodes: matchCodes,
          segments: refillSegments),
        matchingCodes: matchCodes, segments: refillSegments)
      // 270 影子加权统一 (展开续抓路): 深页新候选此前
      // 只有 demote/分级/生僻, 上下文/近期/journal 全缺,
      // 学过词在深页永远排在未学垃圾后。合并前同口径
      // 重跑三层 (段数=有效段数, journal 码=剩余码);
      // 已显示前排仍由 freezeVisibleFront 保序, 本层只
      // 定深页组内序 + 终局强信号晋升 (见下 enforce)。
      let refillPrefix = self.freshRecentContextText()
        + self.committedPrefixText()
      let refillSegmentsCount = Self.effectiveSegmentCount(
        preedit: self.rimeContext?.composition.preedit ?? "",
        candidates: self.suggestions + candidates)
      candidates = self.applyLearnedSelectionBoost(
        self.applySessionRecencyBoost(
          self.applyContextRerank(
            candidates, prefix: refillPrefix,
            segments: refillSegments),
          remainingSegments: refillSegmentsCount),
        code: fullKeys,
        remainingKeys: remainingKeys.isEmpty
          ? fullKeys : remainingKeys,
        remainingSegments: refillSegmentsCount)
      // 合并前按剩余房间截断, 总量不越 maxTotal。
      let mergeRoom = max(0, maxTotal - self.suggestions.count)
      if candidates.count > mergeRoom {
        candidates = Array(candidates.prefix(mergeRoom))
      }
      if !candidates.isEmpty {
        if self.allDisplayCandidatesSuppressed, let first = candidates.first,
           self.moveEngineHighlightTo(first.index) == first.index {
          self.allDisplayCandidatesSuppressed = false
          self.enginePipeline.setAllCandidatesSuppressed(false)
        }
        self.pageIndex += 1
        // 268 单波发布: 合并全程只算本地表, 末尾冻结
        // 前排后赋值一次。旧实现一轮续抓主段内最多
        // 赋值 5 次 (布局/冻结/分区/封顶各一波), 每波
        // @Published 触发候选栏 reload + 诊断哈希,
        // 是闪动与 mainBlock 的直接来源。
        var mergedTable = self.suggestions
        // 同输入冻结 (2026-12-24 候选跳动): 续抓回来
        // 先算新表, 再与已显示表做 append-only 合并,
        // 已显示项位置永不动, 新候选只追加尾部。
        let displayedBeforeRefill = self.suggestions
        let refillPinnedTexts = self.pinnedCandidateTexts(
          matchingCodes: matchCodes)
        // 微信式布局续抓: 长组字展开/翻页续抓回来整表
        // 重新布局 (整句<=3→4/3/2 字全拼组封顶→单字),
        // 不许尾部无上限追加——旧做法把引擎 3 字垃圾
        // 行一排排塞进展开列表、2 字组沉底 (build-174
        // 真机展开与上一版没变化)。影子短词 (index=-4)
        // 作为 prefixWords 保留点选回放语义。
        let segmentList = Self.displaySegments(
          preedit: self.rimeContext?.composition.preedit ?? "",
          candidates: self.suggestions + candidates).segments
        let effectiveSegments = Self.effectiveSegmentCount(
          preedit: self.rimeContext?.composition.preedit ?? "",
          candidates: self.suggestions + candidates)
        if Self.isLongComposition(
          remainingSegments: effectiveSegments) {
          var base = self.suggestions
          var phraseHead: [CandidateSuggestion] = []
          if let first = base.first, first.index == -1 {
            phraseHead = [first]
            base = Array(base.dropFirst())
          }
          let prefixWords = base.filter { $0.index == -4 }
          // 智能纠错候选 (index=-3) 参与长组字布局保留,
          // 终局分区按 class3 安置; 旧过滤只留精确/-4,
          // 续抓一到纠错候选整批被丢弃。
          let exact = base.filter { $0.index >= 0 || $0.index == -3 }
            + candidates
          // 续抓纯追加 (2026-12-24 展开下滑时列表在变):
          // 新表先按微信分组布局, 再与已显示表 append-
          // only 合并——已显示/上方行永不动, 新增按分组
          // 序 (整句→5/4/3/2→单字→emoji) 追加在下方。
          // emoji 沉底只作用于新表, 不挪已显示项。
          let laidOut = Self.sinkEmojiCandidates(
            Self.weChatCandidateLayout(
              exact: exact, prefixWords: prefixWords,
              remainingSegments: effectiveSegments,
              segments: segmentList, expanded: true,
              exemptWords: self.learnedExemptWords(
                matchingCodes: matchCodes)))
          mergedTable = Self.normalizedHighlight(
            phraseHead + Self.stabilizedMerge(
              old: base, new: laidOut,
              preedit: self.rimeContext?.composition.preedit,
              pinnedTexts: refillPinnedTexts,
              exemptTexts: self.learnedExemptWords(
                matchingCodes: matchCodes)))
        } else if (1...4).contains(effectiveSegments),
                  !self.suggestions.contains(where: { $0.index == -4 }) {
          // 数字段已转字母段 (转不出走码类比较), 短组字
          // 续抓整表重排不再只认字母段真机失效。
          // 短组字续抓整表重排: 首屏抓取有截止/上限,
          // 精确候选 (zhe 的这) 可能在续抓批次才到,
          // 只尾部追加它永远领不了衔。整表过一遍逐段
          // 对齐分区, 精确/对齐候选回到首位, 高亮与
          // 胶囊随之对齐空格目标。分段短词在场时不走
          // 这里 (短词回放序不动), 仍尾部追加。
          var base = self.suggestions
          var phraseHead: [CandidateSuggestion] = []
          if let first = base.first, first.index == -1 {
            phraseHead = [first]
            base = Array(base.dropFirst())
          }
          mergedTable = Self.normalizedHighlight(
            Self.sinkEmojiCandidates(
              phraseHead + self.applyDictTierGate(
                self.demoteNonFullPinyinAndEmoji(
                  base + candidates,
                  remainingInput: remainingKeys.isEmpty
                    ? fullKeys : remainingKeys,
                  preedit: self.rimeContext?.composition.preedit,
                  matchCodes: matchCodes),
                remainingInput: remainingKeys.isEmpty
                  ? fullKeys : remainingKeys,
                expanded: true, matchingCodes: matchCodes,
                segments: segmentList)))
        } else {
          mergedTable = Self.normalizedHighlight(
            Self.sinkEmojiCandidates(
              self.suggestions + candidates))
        }
        // 短组字 (1-4 段) 上面刚整表重排把续抓才到的
        // 精确单字 (少 shao/了 le) 提到前 3, 这里再与
        // 续抓前显示表做冻结合并会把重排整个撤销——
        // 统计里少 rank8/了 rank6 正是这一行。冻结只
        // 保长组字/其它路径的已显示序; 短组字以重排
        // 结果为准 (精确前 3 保证覆盖续抓路径)。
        let isShortComposition = (1...4).contains(effectiveSegments)
          && !displayedBeforeRefill.contains(where: { $0.index == -4 })
        if !isShortComposition {
          mergedTable = Self.normalizedHighlight(
            Self.stabilizedMerge(
              old: displayedBeforeRefill, new: mergedTable,
              preedit: self.rimeContext?.composition.preedit,
              pinnedTexts: refillPinnedTexts,
              exemptTexts: self.learnedExemptWords(
                matchingCodes: matchCodes)))
        }
        // 续抓终局类分区: 迟到精确插回精确组, 冻结只
        // 保类内序; 常用语/准入尾/emoji 一并安置。
        mergedTable = Self.normalizedHighlight(
          Self.enforceFullCoverageBeforePrefix(
            mergedTable,
            preedit: self.rimeContext?.composition.preedit ?? "",
            pinnedTexts: refillPinnedTexts,
            remainingKeys: remainingKeys,
            exemptTexts: self.learnedExemptWords(
              matchingCodes: matchCodes),
            learnedStrongCounts: self.learnedStrongCounts(
              matchingCodes: matchCodes)))
        // 展开单字封顶 (候选质量第一批 S3): 短组字展开
        // 单字<=12、非一级<=4, 精确单字前3优先保留。
        // 合并段统一封, 续抓深页单字不整段填尾。
        mergedTable = Self.normalizedHighlight(
          Self.capExpandedSingles(
            mergedTable, segments: segmentList,
            exemptWords: self.learnedExemptWords(
              matchingCodes: matchCodes)
              .union(refillPinnedTexts)))
        // 单字封顶后展开前 20 质量门再收口 (269
        // 审计: 门在续抓分区内过一次, 封顶删单字后
        // 软垃圾又滑回前 20); gate 原作用于
        // self.suggestions (其流程已先赋值), stage270
        // 流程 mergedTable 未发布, 改作用于
        // mergedTable 并补强学习透传, 再冻结可见
        // 前排单次发布, 同表不发。
        mergedTable = Self.normalizedHighlight(
          Self.enforceFullCoverageBeforePrefix(
            mergedTable,
            preedit: self.rimeContext?.composition.preedit ?? "",
            pinnedTexts: refillPinnedTexts,
            remainingKeys: remainingKeys,
            exemptTexts: self.learnedExemptWords(
              matchingCodes: matchCodes),
            learnedStrongCounts: self.learnedStrongCounts(
              matchingCodes: matchCodes)))
        // 281 前排冻结: 长组字/其它续抓 (含停顿
        // 预取) 迟到合并冻结已显示前 5 相对序为
        // 终局, 高质量整句例外插入, 尾部照常补充。
        // 短组字保留 277 口径 (冻结 8 后再分区):
        // 续抓才到的精确单字 (少/了) 须能进前 3,
        // 那是首抓池浅的补位不是影子跳变。
        let frozenTable = isShortComposition
          ? Self.normalizedHighlight(
              Self.enforceFullCoverageBeforePrefix(
                Self.freezeVisibleFront(
                  old: displayedBeforeRefill,
                  new: mergedTable),
                preedit: self.rimeContext?.composition
                  .preedit ?? "",
                pinnedTexts: refillPinnedTexts,
                remainingKeys: remainingKeys,
                exemptTexts: self.learnedExemptWords(
                  matchingCodes: matchCodes),
                learnedStrongCounts:
                  self.learnedStrongCounts(
                    matchingCodes: matchCodes)))
          : Self.normalizedHighlight(
              Self.freezeFrontFive(
                old: displayedBeforeRefill,
                new: mergedTable,
                preedit: self.rimeContext?.composition
                  .preedit ?? "",
                remainingKeys: remainingKeys,
                exemptTexts: self.learnedExemptWords(
                  matchingCodes: matchCodes)))
        if !Self.sameCandidateTable(frozenTable, self.suggestions) {
          self.suggestions = frozenTable
        }
        self.alignEngineHighlightToDisplayFirst()
        self.noteCandidatePageFlip()
      } else {
        // 本轮无新候选合并 (引擎耗尽/全被过滤) 时展开
        // 表同样封顶单字, 不让首屏单字排原样进展开。
        let segmentList = Self.displaySegments(
          preedit: self.rimeContext?.composition.preedit ?? "",
          candidates: self.suggestions).segments
        let cappedTable = Self.normalizedHighlight(
          Self.capExpandedSingles(
            self.suggestions, segments: segmentList,
            exemptWords: self.learnedExemptWords(
              matchingCodes: matchCodes)
              .union(refillPinned)))
        // 同上: 封顶后质量门再收口作用于
        // cappedTable (gate 原作用于已赋值的
        // self.suggestions), 补强学习透传, 同表不发。
        let gatedTable = Self.normalizedHighlight(
          Self.enforceFullCoverageBeforePrefix(
            cappedTable,
            preedit: self.rimeContext?.composition.preedit ?? "",
            pinnedTexts: refillPinned,
            remainingKeys: remainingKeys,
            exemptTexts: self.learnedExemptWords(
              matchingCodes: matchCodes),
            learnedStrongCounts: self.learnedStrongCounts(
              matchingCodes: matchCodes)))
        // 281: 无新候选的封顶/门收口同样冻结前 5,
        // 不许迟到续抓波只靠重分区搬动前排。
        let frozenGatedTable = Self.normalizedHighlight(
          Self.freezeFrontFive(
            old: self.suggestions, new: gatedTable,
            preedit: self.rimeContext?.composition
              .preedit ?? "",
            remainingKeys: remainingKeys,
            exemptTexts: self.learnedExemptWords(
              matchingCodes: matchCodes)))
        if !Self.sameCandidateTable(
          frozenGatedTable, self.suggestions) {
          self.suggestions = frozenGatedTable
        }
      }
      // 过滤后没补够且引擎还有: 自动续抓, 不等用户滚到底
      // 再触发 (展开列表一次补满)。270 止损只剩
      // 确定性两道: 固定轮次 + 低收益 (本轮新增
      // <6 且 <目标 1/6, 深页已全是过滤垃圾/重复);
      // 旧 300ms 总预算到点停轮使终点随负载浮动,
      // 已删。轮次/低收益用完即终点, 定格冻结,
      // 不再靠重开续补 (263 缺失口径由此退役:
      // 首填终点确定, <48 是确定结果不是截断)。
      let lowYield = candidates.count < 6
        && candidates.count * 6 < targetAdditional
      if candidates.count < targetAdditional,
         self.suggestions.count < maxTotal,
         !self.candidateFetchExhausted, autoRoundsLeft > 0,
         !box.raw.isEmpty, !lowYield {
        self.loadMoreCandidates(
          targetAdditional: targetAdditional - candidates.count,
          autoRoundsLeft: autoRoundsLeft - 1, maxTotal: maxTotal)
      } else if maxTotal <= 48,
                self.candidateFetchExhausted
                  || self.suggestions.count >= maxTotal {
        // complete 只在真补满/引擎耗尽时落 (口径
        // 不变); 低收益/轮次用完的终点靠冻结表
        // 定格, 重开不续补, 滚动 nextPage 仍可
        // 显式深抓并更新冻结表。
        self.expandedListCompleteInput = fullKeys
      }
      // 270: 本轮合并后若无自动续轮/影子在飞,
      // 定格冻结表 (有续轮时 in-flight 守卫跳过,
      // 最后一轮定格)。不额外赋值发布, 无新波次。
      self.captureExpandedFrozenTableIfSettled()
      // 本轮无新候选合并时 suggestions 没发布: 展开补
      // 满排空后通知视图放行扣住的追加 (有新候选时合
      // 并发布已触发, 这里 expandedFillInFlight 判定
      // 会因影子在飞而跳过, 影子收尾再通知)。
      if candidates.isEmpty {
        self.noteExpandedFillSettled()
      }
    })
  }

  /// 获取候选列表（纯读取，不在后台线程修改 @MainActor `fetchedCandidateEndIndex`；
  /// 分页游标统一由 `syncContext` / `loadMoreCandidates` 主线程段更新，消除 P0-4 Data Race）。
  func candidateListLimit(index: Int, highlightIndex: Int, count: Int, deadlineMs: Double = 0, minCount: Int = 0, trackFetchEnd: Bool = false) -> [CandidateSuggestion] {
    _ = trackFetchEnd
    let candidates = Rime.shared.candidateListWithIndex(index: index, andCount: count, deadlineMs: deadlineMs, minCount: minCount)
    var result: [CandidateSuggestion] = []
    for (offset, candidate) in candidates.enumerated() {
      let index = index + offset
      let suggestion = CandidateSuggestion(
        index: index,
        label: "\(index + 1)",
        text: candidate.text,
        title: candidate.text,
        isAutocomplete: index == highlightIndex,
        subtitle: candidate.comment
      )
      result.append(suggestion)
    }
    return result
  }

  @MainActor
  func deleteBackward() {
    // 278 P0: 退格意图 bump, 入队/同步前作废
    // 上一输入的单波段。
    beginInputIntent()
    // 输入统计 (263): 组字中退格删拼音计数 (VC 只在
    // 组字时走这里, 无组字删文档走 noteBackspaceBeforeDelete)。
    statsCompositionBackspaces += 1
    // 一致性测试记录器钩子 4/9 (VC 入口已记时嵌套合并)。
    TestRecorder.shared.beginOp(
      ["type": "backspace"], call: "deleteBackward",
      args: [:], context: self)
    defer { TestRecorder.shared.endOp() }
    // 长组字退格同样是整句重翻译, 走后台队列;
    // 短组字同步不变。VC 层决策 (删组字还是删文档)
    // 已在 deleteBackward 入口按序排队, 这里只管引擎。
    if enginePipeline.shouldUseAsyncKey {
      enqueueEngineKey(.backspace)
      return
    }
    let mainBlockStart = ProcessInfo.processInfo.systemUptime
    defer {
      TypingDiagnostics.noteMainBlock(
        ms: (ProcessInfo.processInfo.systemUptime
          - mainBlockStart) * 1000)
    }
    let engineStart = ProcessInfo.processInfo.systemUptime
    _ = Rime.shared.inputKeyCode(XK_BackSpace)
    let engineMs = (ProcessInfo.processInfo.systemUptime - engineStart) * 1000
    if engineMs > EnginePipelineState.stickyEngineMs {
      enginePipeline.setStickyAsync()
    }
    TypingDiagnostics.noteEngineInput(
      ms: engineMs, inputLength: Rime.shared.getInputKeys().count)
    self.syncContext()
  }

  /// 删除用户输入，且不需要同步 RIME 上下文
  /// 注意：此方法是 T9 拼音用来做删除操作的
  @MainActor
  func deleteBackwardNotSync() {
    _ = Rime.shared.inputKeyCode(XK_BackSpace)
  }

  @MainActor
  func inputKeyNotSync(_ text: String) -> Bool {
    Rime.shared.inputKey(text)
  }

  @MainActor
  func getCaretPosition() -> Int {
    Rime.shared.getCaretPosition()
  }

  @MainActor
  func setCaretPosition(_ position: Int) {
    Rime.shared.setCaretPosition(position)
  }

  @MainActor
  func getContext() -> IRimeContext {
    Rime.shared.context()
  }
}

// MARK: - 记忆管理 (第 14 轮第 5 项)

public extension RimeContext {
  /// 当前显示的候选对应的原始输入码: 前缀候选模式用 prefixCandidateInput,
  /// 否则用引擎当前输入键 (原始键串, 不是分段后的 preedit)。
  @MainActor
  var effectiveCandidateCode: String {
    if isShowingPrefixCandidates { return prefixCandidateInput }
    return getInputKeys()
  }

  /// 显示下标 -> 引擎下标: 候选栏可能因置顶重排过显示顺序, 点选时必须用
  /// 每个候选自带的 engine index (CandidateSuggestion.index) 去选引擎,
  /// 否则点到的是另一个词。未置顶时两者相同。
  @MainActor
  func engineIndexForDisplayIndex(_ displayIndex: Int) -> Int {
    guard displayIndex >= 0, displayIndex < suggestions.count else { return displayIndex }
    return suggestions[displayIndex].index
  }

  /// 选词验证门 (2026-12-24 真机: 选「杏林北二路」上屏
  /// 「行李拿第二局」): 影子查询 (短词/容错/前缀) 把引擎
  /// 输入换成前缀再按原始码恢复, 九键恢复时重新分段
  /// (xing'lin'bei'er'lu 与 xing'li'na'di'er'ju 同码),
  /// 引擎菜单已换了一套, 显示表里候选自带的 engine index
  /// 指向另一个词。重排/合并/续抓/分页任何路径都可能让
  /// 显示与菜单脱节, 所以不变量在选词当刻守: 按文字核对
  /// 当前引擎菜单, 对得上才按下标选; 下标处文字不对就
  /// 在菜单里按文字找真实下标; 菜单里根本没有这个词时
  /// 绝不按旧下标乱选——全覆盖候选直接上屏显示文字,
  /// 部分候选中止本次点选并刷新显示到真实菜单。
  enum SelectGateAction: Equatable {
    case selectEngineIndex(Int)
    case directCommitDisplayed
    case abortAndRefresh
  }

  /// 分段链合并 (纯函数, 可单测): 已选前段 + 本段显示文字。
  /// 本段已带前段 (整句候选) 不重复; 无前段原样。
  /// 回归: tian'jia'chang'yong'yu 先选「添加」再选
  /// 「常用语」(直上屏), 结果必须是「添加常用语」。
  static func mergedSegmentCommitText(
    committedPrefix: String, displayedText: String
  ) -> String {
    if committedPrefix.isEmpty
      || displayedText.hasPrefix(committedPrefix) {
      return displayedText
    }
    return committedPrefix + displayedText
  }

  static func resolveSelectGate(
    displayedText: String, claimedIndex: Int,
    engineMenuTexts: [String], isFullCoverage: Bool
  ) -> SelectGateAction {
    if claimedIndex >= 0, claimedIndex < engineMenuTexts.count,
       engineMenuTexts[claimedIndex] == displayedText {
      return .selectEngineIndex(claimedIndex)
    }
    if let found = engineMenuTexts.firstIndex(of: displayedText) {
      return .selectEngineIndex(found)
    }
    return isFullCoverage ? .directCommitDisplayed : .abortAndRefresh
  }

  /// 当前引擎菜单前 80 个候选文字 (选词当刻核对用;
  /// 点选是用户动作, 一次抓取成本可接受)。
  /// 270 审计B: minCount == limit, 池深恒定——旧
  /// 24ms/min12 使核对池随负载在 12..80 浮动, 显示
  /// 词在池外时验证门误判"不在菜单"走直上屏/吞键,
  /// 同一显示表点选结果随当刻负载变。
  func currentEngineMenuTexts(limit: Int = 80) -> [String] {
    Rime.shared.candidateListWithIndex(
      index: 0, andCount: limit, deadlineMs: 0,
      minCount: limit
    ).map { $0.text }
  }

  /// 277 验证门增量抓取: 旧实现每次点选在主线程抓满
  /// 80 个菜单候选 (deadlineMs=0/minCount=80, 长句
  /// 生成 80 个整句变体) 只为核对一个显示词, 且不在
  /// 任何诊断分段内 (candidateFetch 只记快照抓取)——
  /// 上屏卡的隐藏主线程成本。现分批 16/32/80 抓取,
  /// 显示词在已抓前缀内 (含 claimed 下标命中) 即停;
  /// 抓满/耗尽才与旧全量同结果。候选生成是前缀确定
  /// 的 (同输入同序), 分批结果与一次抓 80 的前缀一致,
  /// 验证门判定不变。
  func engineMenuTextsForGate(
    displayedText: String, claimedIndex: Int, limit: Int = 80
  ) -> [String] {
    var texts: [String] = []
    for batchEnd in [16, 32, limit] where batchEnd > texts.count {
      let want = min(batchEnd, limit) - texts.count
      guard want > 0 else { break }
      let batch = Rime.shared.candidateListWithIndex(
        index: texts.count, andCount: want, deadlineMs: 0,
        minCount: want)
      texts.append(contentsOf: batch.map { $0.text })
      if claimedIndex >= 0, claimedIndex < texts.count,
         texts[claimedIndex] == displayedText {
        return texts
      }
      if texts.contains(displayedText) { return texts }
      if batch.count < want { break }
    }
    return texts
  }

  /// 显示候选是否吃满剩余组字 (直上屏不丢尾巴的判据):
  /// 注释音节数 >= 剩余段数, 或字数 >= 剩余段数。
  @MainActor
  func isFullCoverageDisplayed(_ suggestion: CandidateSuggestion) -> Bool {
    // 有效段数: 无空格数字串段表=1 时 2 字前缀词
    // 会被误判全覆盖直上屏丢尾巴, 用候选推段数。
    let segments = Self.effectiveSegmentCount(
      preedit: rimeContext?.composition.preedit ?? "",
      candidates: suggestions)
    guard segments > 0 else { return true }
    return Self.isFullCoverageCandidate(
      suggestion, remainingSegments: segments)
  }

  /// 验证门判定菜单里没有显示词时的直上屏: 上屏的
  /// 必须是用户看到并点选的文字本身。学习/统计/联想
  /// 与普通整段提交同待遇 (不经引擎 userdb, 与常用语
  /// 补全点选同理)。
  @MainActor
  func directCommitDisplayedCandidate(
    _ suggestion: CandidateSuggestion, rank: Int?,
    recordLearning: Bool = true
  ) {
    // recordLearning=false: 调用方随后逐段记录
    // (partial/前缀回放的 enqueueTailKeysAndRecord
    // Segment), 本函数只上屏不记——此前两路都记,
    // journal/ContextFreq/统计双计 (统计双记 37 条
    // 同类), 剂量与选词次数对不上。
    // 已选前段只在 preedit 里, reset 会吞掉: 直上屏文字
    // 必须前置前段 (点选捕获的与当前 preedit 的取较长者,
    // 回放路径换过输入后当前 preedit 可能已没前段)。
    let currentPrefix = committedPrefixText()
    let capturedPrefix = selectionCommittedPrefix
    let prefix = currentPrefix.count >= capturedPrefix.count
      ? currentPrefix : capturedPrefix
    selectionCommittedPrefix = ""
    let text = Self.mergedSegmentCommitText(
      committedPrefix: prefix, displayedText: suggestion.text)
    let code = pendingCommitCode.isEmpty
      ? Rime.shared.getInputKeys() : pendingCommitCode
    if recordLearning {
      recordStatsEvent(
        word: text, code: code,
        pinyin: suggestion.subtitle.flatMap {
          PersonalDictionaryStore.normalizedPinyin($0)
        },
        rank: rank, source: "direct")
      if !code.isEmpty {
        LearnedWordJournal.record(
          word: text, code: code,
          pinyin: suggestion.subtitle.flatMap {
            PersonalDictionaryStore.normalizedPinyin($0)
          })
      }
      if let prev = freshPreviousCommitText(), prev != text {
        AssociationStore.recordLearnedPair(previous: prev, next: text)
      }
      // 270 记录入口补齐: 直上屏此前不学 ContextFreq
      // (长句/影子组合词主要上屏路, 符号栏类)。名次
      // 用显示名次, 无名次按首选低权重。
      if UserDefaults.hamster.smartCandidateRankingEnabled {
        ContextFreqStore.shared.learn(
          commitText: text, rank: rank ?? 1,
          previousText: freshPreviousCommitText())
      }
    }
    Logger.statistics.info("select gate: displayed '\(text)' not in engine menu, direct commit")
    reset()
    previousCommitText = text
    previousCommitAt = Date()
    onApplyAssociationText?(text)
    showAssociationSuggestions(afterCommit: text)
  }

  /// 空格验证门: 空格提交的是引擎高亮, 高亮文字必须
  /// 等于显示首位引擎候选。返回 true 表示已处理
  /// (直上屏显示首位或吞键刷新), 调用方不要再把
  /// 空格送进引擎; 返回 false 表示高亮已核对/修正,
  /// 空格照常送引擎提交显示首位。
  @MainActor
  func spaceGateHandled() -> Bool {
    guard externalSuggestionsKind == .none,
          !isShowingPrefixCandidates,
          !hasPendingEngineWork || enginePipeline.isExecutingMainPhase,
          let first = suggestions.first(where: { $0.index >= 0 }),
          !Rime.shared.getInputKeys().isEmpty,
          let menu = Rime.shared.context().menu,
          menu.numCandidates > 0
    else { return false }
    let highlighted = Int(
      menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
    let highlightedText = Rime.shared.candidateListWithIndex(
      index: highlighted, andCount: 1).first?.text
    if highlightedText == first.text { return false }
    switch Self.resolveSelectGate(
      displayedText: first.text, claimedIndex: first.index,
      engineMenuTexts: engineMenuTextsForGate(
        displayedText: first.text, claimedIndex: first.index),
      isFullCoverage: isFullCoverageDisplayed(first)) {
    case .selectEngineIndex(let found):
      _ = moveEngineHighlightTo(found)
      return false
    case .directCommitDisplayed:
      pendingCommitCode = Rime.shared.getInputKeys()
      directCommitDisplayedCandidate(first, rank: 1)
      return true
    case .abortAndRefresh:
      Logger.statistics.info("space gate: displayed first '\(first.text)' not in engine menu, swallow space and refresh")
      syncContext()
      return true
    }
  }

  /// 长按候选词 -> 忘记记忆 (b): 永久抑制 + 删学习记录。
  /// index 是当前 suggestions 里的显示下标。成功返回 true。
  /// permanent=true (长按菜单默认): 先把 (归一化输入码, 词)
  /// 记进显示层永久抑制 (UserDefaults.suppressedCandidates
  /// .permanent, App Group 持久化, 升级不丢, 跨九键/26 键),
  /// 候选立刻消失且以后同码不再出现——词典原词也一样, 这是
  /// delete_candidate 做不到的 (它只删 userdb 学习分, 词典
  /// 词如 好的 的 #1 来自词典 + derive 规则, 删完还会回来)。
  /// 恢复入口在个人词库「已忘记」区, 恢复后学习从零开始。
  /// permanent=false 只清学习记录、不记抑制: 个人词库删除的
  /// forget 队列走这条 (隐藏状态由队列流程自己保存/恢复)。
  /// 退格撤销上次提交 (undoLastCommit) 更不能记抑制——删错
  /// 一次就把词永久拉黑是灾难, 它直接调核心流程默认 false。
  /// delete_candidate 语义 (librime 源码 + 活验证): 删的是
  /// 当前高亮 (selected_index) 的候选, 不是 index 参数本身
  /// ——所以先用 Down 键把高亮移到目标上 (Down 只改
  /// selected_index, 不提交、不学习), 再双重核对 (绝对下标
  /// + 文字) 无误后才删; 删完 F24 落盘, 再 reset + 重输原
  /// 输入码恢复打字状态。
  @MainActor
  func forgetCandidateAt(index: Int, permanent: Bool = true) -> Bool {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return false }
    if hasPendingEngineWork, !enginePipeline.isExecutingMainPhase {
      let tappedText = (index >= 0 && index < suggestions.count)
        ? suggestions[index].text : nil
      enqueueEngineOperation(background: {}, main: { [weak self] in
        guard let self, let tappedText,
              let current = self.suggestions.firstIndex(
                where: { $0.text == tappedText && $0.index >= 0 })
        else { return }
        _ = self.forgetCandidateAtNow(index: current, permanent: permanent)
      })
      return true
    }
    return forgetCandidateAtNow(index: index, permanent: permanent)
  }

  @MainActor
  private func forgetCandidateAtNow(index: Int, permanent: Bool = true) -> Bool {
    // 外部建议 (第 15 轮) 没有引擎菜单/userdb 学习可忘。
    guard externalSuggestionsKind == .none else { return false }
    // 270: 忘词改表, 冻结表失效防重开复活被忘词。
    clearExpandedFrozenTable()
    guard index >= 0, index < suggestions.count,
          suggestions[index].index >= 0 else { return false }
    let text = suggestions[index].text
    let code = effectiveCandidateCode
    let fullInput = isShowingPrefixCandidates ? prefixCandidateFullInput : Rime.shared.getInputKeys()
    // 前缀候选模式: 屏幕上的候选属于前缀, 引擎里却是完整输入 (菜单为空)。
    // 先把引擎换回前缀 (与 selectCandidate 同款序幕), 再在前缀菜单里忘。
    if isShowingPrefixCandidates {
      let prefix = prefixCandidateInput
      let fullLength = prefixCandidateFullInput.count
      isShowingPrefixCandidates = false
      prefixCandidateInput = ""
      prefixCandidateTail = ""
      prefixCandidateFullInput = ""
      guard Rime.shared.replaceInputKeys(prefix, startPos: 0, count: fullLength) else {
        syncContext()
        return false
      }
      syncContext()
    }
    return forgetCandidateInCurrentMenu(
      text: text, code: code, fullInput: fullInput, permanent: permanent)
  }

  /// 退格撤销上次提交的学习 (a): 刚提交的词又被退格删掉时调用。
  /// 把提交时的输入码重新敲进引擎, 找到刚提交的文字, 走忘掉流程。
  /// 找不到 (如多段提交拼不出单条候选) 就只清记录, 不报错。成功返回 true。
  /// 注意: 调用方 (退格键) 须先确认文档里刚删掉的正是 lastCommit.text,
  /// 这里只负责引擎侧的撤销。
  @MainActor
  func undoLastCommit() -> Bool {
    // 永远进有序队列 (2026-12-23 build-170 闪退):
    // hasPendingWork 检查与后台翻译启动之间有竞态窗口,
    // 主线程重敲 commit.code + moveHighlight 与后台
    // 线程释放翻译图并发, Menu::Prepare 空指针。
    // 排队后主段在积压排空后跑, 引擎独占。
    if enginePipeline.isExecutingMainPhase {
      return undoLastCommitNow()
    }
    enqueueEngineOperation(background: {}, main: { [weak self] in
      _ = self?.undoLastCommitNow()
    })
    return true
  }

  @MainActor
  private func undoLastCommitNow() -> Bool {
    guard let commit = lastCommit else { return false }
    lastCommit = nil
    // 上下文学习闸③: 退格删掉刚上屏的词, 撤销它那次学习
    // 事件 (智能候选排序关时停学, 不写)。
    if UserDefaults.hamster.smartCandidateRankingEnabled {
      ContextFreqStore.shared.undoLast()
    }
    // 记忆词日志同步撤销这次计数: 分段提交逐段撤销 (段码
    // 与整段码不同, 只撤整段会撤不到), 整段上屏撤整段。
    if lastCommitSegments.isEmpty {
      LearnedWordJournal.undo(word: commit.text, code: commit.code)
    } else {
      for segment in lastCommitSegments {
        LearnedWordJournal.undo(word: segment.text, code: segment.code)
      }
      lastCommitSegments = []
    }
    // (第 15 轮) 刚提交的词被删了, 联想链也断开。
    previousCommitText = nil
    previousCommitAt = nil
    reset()
    for key in commit.code {
      _ = Rime.shared.inputKey(String(key))
    }
    syncContext()
    guard suggestions.contains(where: { $0.text == commit.text }) else {
      Logger.statistics.info("undoLastCommit: '\(commit.text)' not in menu for code '\(commit.code)', only cleared record")
      reset()
      syncContext()
      return false
    }
    // 忘掉成功后必须清掉为找词而重敲的输入码: forget 内部的 restoreInput
    // 会把原输入码敲回去 (长按忘词时需要, 用户还在打字); 但退格删词后
    // 键盘应回到无组字状态, 否则候选栏又弹出来, 再按退格就只能一个一个
    // 拼音往回删 (热修复 2026-11-24)。reset 会清掉输入码、候选与组字。
    let forgot = forgetCandidateInCurrentMenu(text: commit.text, code: commit.code, fullInput: commit.code)
    reset()
    syncContext()
    return forgot
  }

  /// 长按候选词 -> 置顶 (c): 把 (当前输入码, 该候选) 记进置顶列表
  /// (最近置顶在前), 下次同步时它排到候选最前面。只影响显示, 不动
  /// userdb、不写学习。成功返回 true。
  @MainActor
  func pinCandidateAt(index: Int) -> Bool {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return false }
    if hasPendingEngineWork, !enginePipeline.isExecutingMainPhase {
      let tappedText = (index >= 0 && index < suggestions.count)
        ? suggestions[index].text : nil
      enqueueEngineOperation(background: {}, main: { [weak self] in
        guard let self, let tappedText,
              let current = self.suggestions.firstIndex(
                where: { $0.text == tappedText && $0.index >= 0 })
        else { return }
        _ = self.pinCandidateAtNow(index: current)
      })
      return true
    }
    return pinCandidateAtNow(index: index)
  }

  @MainActor
  private func pinCandidateAtNow(index: Int) -> Bool {
    // 外部建议 (第 15 轮) 不进置顶 (置顶只对同一输入码的引擎候选有意义)。
    guard externalSuggestionsKind == .none else { return false }
    guard index >= 0, index < suggestions.count,
          suggestions[index].index >= 0 else { return false }
    let text = suggestions[index].text
    // 270: 置顶改序, 冻结表失效, 重开按新序补满定格。
    clearExpandedFrozenTable()
    // 置顶与降权/删除/忘记互斥: 键盘里重新置顶 = 撤销抑制
    // (含 permanent; unsuppress 按命中范围清, 部分码/异
    // 布局记的忘记记录也清得掉)。被忘记的词在候选里看不见,
    // 实际走不到这里置顶, 这是数据一致性双保险。
    UserDefaults.hamster.unsuppressCandidate(code: effectiveCandidateCode, text: text)
    UserDefaults.hamster.pinCandidate(code: effectiveCandidateCode, text: text)
    syncContext()
    return true
  }

  /// 取消置顶 (c): 把 (当前输入码, 该候选) 从置顶列表去掉, 候选恢复
  /// 引擎原顺序。成功返回 true。
  @MainActor
  func unpinCandidateAt(index: Int) -> Bool {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return false }
    if hasPendingEngineWork, !enginePipeline.isExecutingMainPhase {
      let tappedText = (index >= 0 && index < suggestions.count)
        ? suggestions[index].text : nil
      enqueueEngineOperation(background: {}, main: { [weak self] in
        guard let self, let tappedText,
              let current = self.suggestions.firstIndex(
                where: { $0.text == tappedText && $0.index >= 0 })
        else { return }
        _ = self.unpinCandidateAtNow(index: current)
      })
      return true
    }
    return unpinCandidateAtNow(index: index)
  }

  @MainActor
  private func unpinCandidateAtNow(index: Int) -> Bool {
    guard externalSuggestionsKind == .none else { return false }
    guard index >= 0, index < suggestions.count,
          suggestions[index].index >= 0 else { return false }
    let text = suggestions[index].text
    clearExpandedFrozenTable()
    UserDefaults.hamster.unpinCandidate(code: effectiveCandidateCode, text: text)
    syncContext()
    return true
  }

  /// 该显示下标的候选当前是否已置顶 (供长按菜单显示“置顶/取消置顶”)。
  @MainActor
  func isCandidatePinnedAt(index: Int) -> Bool {
    guard externalSuggestionsKind == .none else { return false }
    guard index >= 0, index < suggestions.count,
          suggestions[index].index >= 0 else { return false }
    return UserDefaults.hamster.isCandidatePinned(code: effectiveCandidateCode, text: suggestions[index].text)
  }

  /// 在当前菜单里忘掉 text (核心流程, 调用前引擎须已显示
  /// 该 text 所在的菜单)。fullInput 是忘完后要重输恢复的
  /// 完整输入码。
  /// permanent=true 时永久抑制先落盘、且不依赖
  /// delete_candidate 成败: 词典原词在 userdb 里可能根本
  /// 没有学习记录可删, delete 失败/高亮对不上都不能让
  /// 「忘记记忆」落空——抑制按 (码, 词) 精确记, 没有删错
  /// 词的风险。delete 仍尽力做, 清掉已有学习分, 这样将来
  /// 恢复时学习从零开始。返回 true 表示抑制已记下。
  /// permanent=false 保持旧语义: delete 成功才算忘掉。
  @MainActor
  private func forgetCandidateInCurrentMenu(
    text: String, code: String, fullInput: String, permanent: Bool = false
  ) -> Bool {
    if permanent {
      UserDefaults.hamster.suppressCandidate(code: code, text: text, mode: .permanent)
      // 忘掉的词不应还置顶 (同码置顶清掉; 异布局码的置顶
      // 在显示过滤里输给 permanent, 不会把它顶回来)。
      UserDefaults.hamster.unpinCandidate(code: code, text: text)
      // 上屏日志一并清 (本码 + 九键规范形码, 覆盖另一布局
      // 记的日志), 个人词库次数随之归零, 恢复后从零记。
      // 部分码忘记 (ni) 时日志的完整码对不上, 清不掉也无妨:
      // 日志只是展示镜像, 抑制状态以 suppressedCandidates
      // 为准, 「已忘记」区照样列得出、恢复得了。
      LearnedWordJournal.remove(
        word: text,
        codes: [code, UserDefaults.canonicalCandidateCode(code)])
      // 上下文学习闸②: 忘掉的词负计数 (智能候选排序关时
      // 停学, 不写)。
      if UserDefaults.hamster.smartCandidateRankingEnabled {
        ContextFreqStore.shared.delete(text: text)
      }
    }
    // 在当前菜单里找到 text 的下标 (前缀序幕后菜单变了, 下标可能变)。
    guard let displayIndex = suggestions.firstIndex(where: { $0.text == text }) else {
      Logger.statistics.info("forgetCandidate: '\(text)' not in current menu, nothing to forget")
      restoreInput(fullInput)
      return permanent
    }
    // delete_candidate 删的是高亮候选: 把高亮绝对移到目标的引擎下标上。
    // 注意显示下标 ≠ 引擎下标 (置顶会重排显示), 目标用候选自带的 engine index。
    let targetEngineIndex = suggestions[displayIndex].index
    let landed = moveEngineHighlightTo(targetEngineIndex)
    // 双重核对: 高亮绝对下标 + 高亮文字都对得上才删, 绝不删错词。
    let highlightedText: String? = landed >= 0 ? Rime.shared.candidateListWithIndex(index: landed, andCount: 1).first?.text : nil
    guard landed == targetEngineIndex, highlightedText == text else {
      Logger.statistics.info("forgetCandidate: highlight mismatch (want \(targetEngineIndex) '\(text)', got \(landed) '\(highlightedText ?? "")'), abort")
      restoreInput(fullInput)
      return permanent
    }
    guard Rime.shared.deleteCandidate(index: targetEngineIndex) else {
      Logger.statistics.info("forgetCandidate: delete_candidate unavailable or failed for '\(text)'")
      restoreInput(fullInput)
      return permanent
    }
    // 删除写进同一批事务, 不 F24 会被下一批吞掉/丢掉; 同 (code, text)
    // 的置顶一并清除 (忘掉的词不应还置顶)。
    flushUserDictionary()
    UserDefaults.hamster.unpinCandidate(code: code, text: text)
    // 上下文学习闸②: 忘掉的词负计数, 之后重排时沉底
    // (智能候选排序关时停学, 不写)。permanent 时上面已记过,
    // 这里不重复负计数。
    if !permanent, UserDefaults.hamster.smartCandidateRankingEnabled {
      ContextFreqStore.shared.delete(text: text)
    }
    restoreInput(fullInput)
    Logger.statistics.info(
      "forgetCandidate: forgot '\(text)' for code '\(code)' permanent=\(permanent)")
    return true
  }

  /// 忘/删操作后恢复打字状态: 清掉当前组字, 把原输入码重新敲回去, 同步一次。
  @MainActor
  private func restoreInput(_ fullInput: String) {
    // 忘记记忆后原样重敲恢复组字: 待定稿坏候选标记不算取消。
    suppressFlagCancelOnReset = true
    reset()
    suppressFlagCancelOnReset = false
    for key in fullInput {
      _ = Rime.shared.inputKey(String(key))
    }
    syncContext()
  }

  /// 置顶/降权/删除/忘记只在显示层生效 (栖字个人词库):
  /// - 置顶: 属于同一输入码的置顶词按最近置顶在前挪到最前面;
  /// - 降权 (demoted): 沉到候选末尾;
  /// - 删除 (hidden): 从候选里摘掉, 除非它是唯一候选 (免得无词可选);
  /// - 忘记 (permanent): 无条件摘掉, 唯一候选也摘 (用户长按
  ///   明确忘掉的词不能因为没别的候选就又冒出来; 组字还在,
  ///   退格改码即可), 且跨九键/26 键 (规范形匹配, 见
  ///   UserDefaults.suppressionCodeMatches)。
  /// moveHighlight 为 true 时 (正常候选栏), 还会把引擎高亮绝对移到
  /// 显示首位上 (Home 回 0 再 Down, 见 moveEngineHighlightTo), 这样
  /// 空格上屏的也是显示首位 (只改高亮, 不提交、不学习)。三者都没
  /// 命中时原样返回, 不碰引擎。
  /// 前缀候选模式传 moveHighlight: false: 引擎里是完整输入、菜单为空,
  /// 高亮无处可移。
  /// 显示层状态的码匹配 (build-109): 以前只认与完整输入码
  /// 精确相等, 简拼 (nh 打你好)、只打了前缀 (ni)、组字里已
  /// 选定前段 (完整码含已选段的码) 时置顶/提升/降权全部
  /// 静默失效。现在匹配码集合 = 完整码 + 剩余输入码, 关系
  /// 放宽到互为前缀 (至少 2 位, 且候选文字还须相等才生效,
  /// 误伤面很小)。overlay 另认拼音首字母码 (nh / 64)。
  /// 置顶/提升统一码匹配: 存码与当前码相等, 或存码
  /// 长于当前输入且以当前码为前缀 (打前缀提前露出)。
  /// 输入已长过存码时不命中——存词只是前缀词, 不许
  /// 靠置顶/提升劫持全覆盖 (我打 overlay 对 wo'da'zi
  /// 输入、垃圾对 la'ji'hou'yuan 同类)。显式置顶
  /// (pinnedCandidateTexts/applyPinnedCandidates) 与
  /// overlay 提升 (overlayBoostMatches) 共用此口径;
  /// 抑制/学过豁免仍用宽松互为前缀 (忘掉的词要沉
  /// 得住, 豁免只免摘除不越级)。
  static func pinnedCodeMatches(
    storedCode: String, matchCodes: [String]
  ) -> Bool {
    matchCodes.contains {
      !$0.isEmpty
        && (storedCode == $0 || storedCode.hasPrefix($0))
    }
  }

  /// overlay 提升类内加权 (纯函数可测): 提升词只在
  /// 同类桶 + 同覆盖长度内排前, 永不挪到全覆盖精确
  /// 词之前 (旧实现 pinned+boosted+rest 把种子/学习
  /// 词直接顶首位, 终局分区在数字段 no-op 时就压住
  /// 我打字/垃圾后院)。类桶/覆盖与终局分区同口径,
  /// 组内其余相对序稳定。无提升词命中原样返回。
  static func boostedWithinClass(
    _ candidates: [CandidateSuggestion],
    boostedTexts: Set<String>, segments: [String]
  ) -> [CandidateSuggestion] {
    guard candidates.contains(where: {
      boostedTexts.contains($0.text)
    }) else { return candidates }
    let segments = displaySegments(
      segments: segments, candidates: candidates)
    return candidates.enumerated().sorted {
      let bucketA = candidateClassBucket(
        $0.element, segments: segments,
        exemptWords: boostedTexts)
      let bucketB = candidateClassBucket(
        $1.element, segments: segments,
        exemptWords: boostedTexts)
      if bucketA != bucketB { return bucketA < bucketB }
      let coverageA = candidateCoverageLength(
        $0.element, segments: segments)
      let coverageB = candidateCoverageLength(
        $1.element, segments: segments)
      if coverageA != coverageB {
        return coverageA > coverageB
      }
      let boostedA = boostedTexts.contains($0.element.text)
      let boostedB = boostedTexts.contains($1.element.text)
      if boostedA != boostedB { return boostedA }
      return $0.offset < $1.offset
    }.map { $0.element }
  }

  @MainActor
  private func displayStateCodeMatches(storedCode: String, matchCodes: [String]) -> Bool {
    matchCodes.contains { matchCode in
      storedCode == matchCode
        || (matchCode.count >= 2 && storedCode.hasPrefix(matchCode))
        || (storedCode.count >= 2 && matchCode.hasPrefix(storedCode))
    }
  }

  @MainActor
  private func overlayMatches(_ overlay: PersonalWordOverlay, matchCodes: [String]) -> Bool {
    let rawCodes = PersonalDictionaryStore.rawCodes(pinyin: overlay.pinyin)
    if rawCodes.contains(where: { displayStateCodeMatches(storedCode: $0, matchCodes: matchCodes) }) {
      return true
    }
    // 首字母简拼: 你好 ni hao -> nh (26 键) / 64 (九键)。
    let initials = overlay.pinyin.split(separator: " ").compactMap { $0.first }
    guard initials.count >= 2 else { return false }
    let letterInitials = String(initials)
    // digitMap 是静态表 (不跟手): 旧实现每条 overlay 每键
    // 现建一个 26 项字典。
    let digitInitials = String(initials.compactMap { Self.pinyinInitialDigitMap[$0] })
    return matchCodes.contains(letterInitials) || matchCodes.contains(digitInitials)
  }

  /// overlay 提升专用匹配 (与显式置顶同口径): 原始码
  /// 相等/长于输入, 或首字母简拼与当前码全等。旧
  /// overlayMatches 互为前缀让输入长过 overlay 码时
  /// 前缀词 (我打/垃圾) 也命中提升并顶首位; 豁免
  /// 名单仍用 overlayMatches 宽松口径 (只免摘除)。
  @MainActor
  private func overlayBoostMatches(
    _ overlay: PersonalWordOverlay, matchCodes: [String]
  ) -> Bool {
    let rawCodes = PersonalDictionaryStore.rawCodes(
      pinyin: overlay.pinyin)
    if rawCodes.contains(where: {
      Self.pinnedCodeMatches(
        storedCode: $0, matchCodes: matchCodes)
    }) {
      return true
    }
    let initials = overlay.pinyin.split(separator: " ")
      .compactMap { $0.first }
    guard initials.count >= 2 else { return false }
    let letterInitials = String(initials)
    let digitInitials = String(
      initials.compactMap { Self.pinyinInitialDigitMap[$0] })
    return matchCodes.contains(letterInitials)
      || matchCodes.contains(digitInitials)
  }

  /// 命中当前输入码集合的抑制记录。抑制按方式分开匹配:
  /// demoted/hidden 归一化码 (不跨布局, 既有语义),
  /// permanent 九键规范形 (跨布局)。
  @MainActor
  private func suppressedEntries(
    matchCodes: [String]
  ) -> [UserDefaults.SuppressedCandidate] {
    let all = UserDefaults.hamster.suppressedCandidates
    guard !all.isEmpty else { return [] }
    // 匹配码归一化/规范形只算一次, 不随表长逐条重算 (不跟手)。
    let prepared = UserDefaults.SuppressionMatchCodes(matchCodes: matchCodes)
    return all.filter {
      UserDefaults.suppressionCodeMatches(
        storedCode: $0.code, mode: $0.mode, prepared: prepared)
    }
  }

  /// (码, 词) 是否被 permanent 忘记抑制 (常用语补全等旁路
  /// 展示用: 它们不走 applyPinnedCandidates, 不查就会把
  /// 忘掉的词从旁路顶回来)。
  @MainActor
  func isPermanentlySuppressed(text: String, code: String) -> Bool {
    guard !code.isEmpty else { return false }
    return suppressedEntries(matchCodes: [code])
      .contains { $0.mode == .permanent && $0.text == text }
  }

  /// 候选自身读音 exact 全覆盖目标输入时返回读音字母串,
  /// 否则 nil。读音取候选注释音节 (subtitle), 音节数须
  /// 与字数相等才可核验 (无注释/注释含英文 gloss/非汉字
  /// 候选一律 nil, 抑制照常, 不猜读音)。目标纯字母时
  /// 读音须逐字相等 (mihao 不冒充 nihao 的 exact);
  /// 目标含数字 (九键码/锁定段混合) 时比九键规范形
  /// (da 对 32、de dao 对 33326)。部分/简拼覆盖
  /// (dai 下的大 da、nh 下的你好 nihao) 读音与目标
  /// 不等, 返回 nil。
  static func exactReadingCode(
    candidate: CandidateSuggestion, targetCode: String
  ) -> String? {
    guard Self.hasHanCandidateText(candidate.text) else { return nil }
    let syllables = Self.normalizedAnnotationSyllables(candidate.subtitle)
    guard syllables.count == candidate.text.count else { return nil }
    let reading = syllables.joined()
    let target = UserDefaults.normalizedCandidateCode(targetCode)
    guard !target.isEmpty else { return nil }
    if target.allSatisfy({ $0.isLetter }) {
      return reading == target ? reading : nil
    }
    return UserDefaults.canonicalCandidateCode(reading)
      == UserDefaults.canonicalCandidateCode(target) ? reading : nil
  }

  /// 一条已命中码匹配的抑制记录是否对该候选生效:
  /// exact 全覆盖且 stored 码不等于 exact 码时豁免
  /// (见 UserDefaults.suppressionExactExempt, da 的大
  /// 不被 (dai, 大) 摘、33326 的得到不被 (33, 得到)
  /// 摘); 其余照常生效。逐条判: 同词另有 exact 码
  /// 记录 (真忘记) 时那条不豁免, 候选仍被摘。
  static func suppressionApplies(
    entry: UserDefaults.SuppressedCandidate,
    candidate: CandidateSuggestion, targetCode: String
  ) -> Bool {
    guard let reading = exactReadingCode(
      candidate: candidate, targetCode: targetCode)
    else { return true }
    return !UserDefaults.suppressionExactExempt(
      storedCode: entry.code, exactReadingCode: reading)
  }

  /// 候选版 permanent 查询 (影子合并用): codes 是抑制
  /// 码匹配集合 (前缀码+完整码), targetCode 是候选
  /// 读音须 exact 全覆盖的输入 (影子前缀码/剩余码)。
  /// 常用语补全无候选读音可核验, 仍走 text/code 版:
  /// 补全本身是部分输入的旁路展示, exact 输入的同词
  /// 由引擎候选路给出并在此豁免, 不靠补全顶回。
  @MainActor
  func isPermanentlySuppressed(
    candidate: CandidateSuggestion, codes: [String], targetCode: String
  ) -> Bool {
    suppressedEntries(matchCodes: codes).contains {
      $0.mode == .permanent && $0.text == candidate.text
        && Self.suppressionApplies(
          entry: $0, candidate: candidate, targetCode: targetCode)
    }
  }

  @MainActor
  private func applyPinnedCandidates(
    _ candidates: [CandidateSuggestion], code: String, moveHighlight: Bool,
    remainingKeys: String? = nil, preedit: String? = nil
  ) -> [CandidateSuggestion] {
    allDisplayCandidatesSuppressed = false
    defer {
      enginePipeline.setAllCandidatesSuppressed(
        allDisplayCandidatesSuppressed)
    }
    guard !code.isEmpty, !candidates.isEmpty else { return candidates }
    var matchCodes = [code]
    // exact 豁免的目标输入: 候选对应的是剩余输入 (已选
    // 前段后) 或前缀候选码, 不是含已选段的完整码。
    var exactTargetCode = code
    if !isShowingPrefixCandidates {
      // 调用方已算过剩余输入时直接复用 (不跟手: 旧实现
      // 每键在这里再读一次 getInputKeys + 后缀校验)。
      let remaining = remainingKeys ?? sidebarRemainder().remainingKeys
      if !remaining.isEmpty {
        exactTargetCode = remaining
        if remaining != code {
          matchCodes.append(remaining)
        }
      }
    }
    // 显式置顶严格口径与终局分区 pinnedCandidateTexts
    // 统一: 码相等或置顶码长于当前输入才挪首位; 输入
    // 已长过置顶码 (la'ji 置顶后继续打 hou'yuan) 不
    // 再互为前缀命中劫持全覆盖 (旧 displayStateCode
    // Matches 互为前缀与分区口径不对称, build-236)。
    // 抑制/降权仍用宽松匹配 (忘掉的词要沉得住)。
    let pinnedTexts = UserDefaults.hamster.pinnedCandidates
      .filter { entry in
        Self.pinnedCodeMatches(
          storedCode: entry.code, matchCodes: matchCodes)
      }
      .map { $0.text }
    let suppressed = suppressedEntries(matchCodes: matchCodes)
    // 覆盖层置顶/提升也在显示层立即生效 (不只靠
    // custom_phrase 部署后的引擎权重), 但只作类内
    // 加权: overlay pinned 与 boosted 同组, 匹配与
    // 显式置顶同口径 (码相等/长于输入/简拼全等),
    // 排序只在同类桶同覆盖内排前, 永不顶到全覆盖
    // 精确词之前 (种子/学习不越 class0, build-239)。
    let overlays = PersonalDictionaryStore.loadOverlays()
      .filter { $0.level == .pinned || $0.level == .boosted }
      .filter { overlayBoostMatches($0, matchCodes: matchCodes) }
    let overlayBoostedTexts = Set(overlays.map { $0.word })
    guard !pinnedTexts.isEmpty || !suppressed.isEmpty
      || !overlayBoostedTexts.isEmpty else { return candidates }

    var rest = candidates
    // 抑制逐候选判 (exact 豁免, 2026-12-26 da 无大):
    // 只对词面命中抑制表的候选算读音核验, 其余候选
    // 零成本; 同词多条记录逐条判, 任一条生效即抑制。
    let suppressedByText = Dictionary(
      grouping: suppressed, by: { $0.text })
    func suppressionApplies(
      _ candidate: CandidateSuggestion,
      mode: UserDefaults.SuppressionMode
    ) -> Bool {
      guard let entries = suppressedByText[candidate.text] else {
        return false
      }
      return entries.contains {
        $0.mode == mode
          && Self.suppressionApplies(
            entry: $0, candidate: candidate,
            targetCode: exactTargetCode)
      }
    }
    // 忘记 (permanent) 最先摘: 与置顶/提升同词时忘记
    // 赢 (forget/pin 入口已互清, 这里是双保险, 防旧数据
    // 两边都有); exact 全覆盖且 stored 码不等于 exact
    // 码的候选豁免不摘 (da 的大)。摘完可能一个候选都
    // 不剩: 此时引擎高亮还停在被忘词上, 空格送进引擎
    // 会把它 commit 上屏并重新学习——
    // allDisplayCandidatesSuppressed 标记此状态,
    // tryHandleInputCode 吞掉空格 (见该处)。
    if suppressed.contains(where: { $0.mode == .permanent }) {
      rest = rest.filter { !suppressionApplies($0, mode: .permanent) }
    }
    // 删除 (hidden) 再摘: 与置顶同词时删除赢。唯一候选
    // 保留规则在 permanent 摘完之后评估 (剩一个 hidden
    // 候选时仍给用户留词可选)。
    if rest.count > 1,
       suppressed.contains(where: { $0.mode == .hidden }) {
      let visible = rest.filter { !suppressionApplies($0, mode: .hidden) }
      if !visible.isEmpty { rest = visible }
    }
    // 降权 (demoted) 沉底, 相对顺序保持引擎原序。
    var demoted: [CandidateSuggestion] = []
    if suppressed.contains(where: { $0.mode == .demoted }) {
      demoted = rest.filter { suppressionApplies($0, mode: .demoted) }
      rest = rest.filter { !suppressionApplies($0, mode: .demoted) }
    }
    // 显式置顶挪到最前 (去重; 已删除/已降权的词不在
    // rest 里, 自然不会被置顶); overlay 提升只在
    // rest 内类内加权, 不再整组顶到全覆盖词之前。
    var pinned: [CandidateSuggestion] = []
    var pinnedSeen = Set<String>()
    for text in pinnedTexts where pinnedSeen.insert(text).inserted {
      if let i = rest.firstIndex(where: { $0.text == text }) {
        pinned.append(rest.remove(at: i))
      }
    }
    let segments = Self.displaySegments(
      preedit: (preedit?.isEmpty == false) ? (preedit ?? "") : code,
      candidates: rest).segments
    let boostedRest = Self.boostedWithinClass(
      rest, boostedTexts: overlayBoostedTexts,
      segments: segments)
    let ordered = pinned + boostedRest + demoted
    // 引擎候选被显示层摘光 (permanent): 标记空格拦截状态。
    allDisplayCandidatesSuppressed = ordered.isEmpty
    guard ordered.map({ $0.index }) != candidates.map({ $0.index }) else { return candidates }
    if moveHighlight, let first = ordered.first {
      let target = first.index
      if target != 0 {
        let landed = moveEngineHighlightTo(target)
        if landed == target {
          // 高亮标志按移动后的结果重算 (原来按旧高亮算的已经过期)。
          return ordered.map { suggestion in
            var s = suggestion
            s.isAutocomplete = (s.index == target)
            return s
          }
        }
        Logger.statistics.info("pin: highlight move to \(target) failed (landed \(landed)), display reordered only")
      }
    }
    return ordered
  }

  /// 处理主 App 个人词库删除排的 forget 队列 (栖字个人词库):
  /// 逐条把输入码敲进引擎、找到候选、走既有 forget 流程清
  /// userdb 学习记录, 再清组字恢复无输入状态。
  /// - 只处理与当前方案匹配的码: 数字码要 t9 方案, 字母码要
  ///   非 t9 方案; 不匹配的留队, 等切到对应键盘再处理。
  /// - 删除的词在显示层是 hidden, 先临时解除抑制才找得到候选,
  ///   处理完恢复抑制 (forget 只清学习分, 隐藏状态由用户恢复)。
  /// - 找不到候选/forget 失败: attempts+1, 满 3 次放弃出队
  ///   (词可能已被忘掉或只在简拼码下出现; 隐藏仍生效)。
  /// - 分页模式 (useContextPaging) 下 suggestions 不走引擎菜单,
  ///   本流程无从下手, 整队留待非分页时处理, 不烧 attempts。
  /// 每次启动最多处理 10 条, 免得拖慢键盘弹出。
  @MainActor
  func processPendingForgetCandidates() {
    guard isRunning, !asciiMode else { return }
    let queue = UserDefaults.hamster.pendingForgetCandidates
    guard !queue.isEmpty else { return }
    let schemaId = currentSchema?.schemaId ?? ""
    var processed = 0
    for item in queue {
      guard processed < 10 else { break }
      let isDigitCode = item.code.allSatisfy { $0.isNumber }
      if isDigitCode != (schemaId == "t9") { continue }
      processed += 1

      let suppression = UserDefaults.hamster.suppressionMode(code: item.code, text: item.text)
      if suppression != nil {
        UserDefaults.hamster.unsuppressCandidate(code: item.code, text: item.text)
      }
      reset()
      for key in item.code {
        _ = Rime.shared.inputKey(String(key))
      }
      syncContext()
      var forgot = false
      if let index = suggestions.firstIndex(where: { $0.text == item.text && $0.index >= 0 }) {
        // 队列只清学习记录, 不记 permanent: 抑制状态 (hidden
        // 或用户后来长按忘记的 permanent) 由下面保存/恢复。
        forgot = forgetCandidateAt(index: index, permanent: false)
      }
      reset()
      syncContext()
      if let suppression {
        UserDefaults.hamster.suppressCandidate(code: item.code, text: item.text, mode: suppression)
      }
      if forgot {
        UserDefaults.hamster.dequeuePendingForget(code: item.code, text: item.text)
        Logger.statistics.info("pendingForget: forgot '\(item.text)' for code '\(item.code)'")
      } else {
        var updated = UserDefaults.hamster.pendingForgetCandidates
        if let i = updated.firstIndex(where: { $0.code == item.code && $0.text == item.text }) {
          updated[i].attempts += 1
          if updated[i].attempts >= 3 {
            updated.remove(at: i)
            Logger.statistics.info("pendingForget: giving up '\(item.text)' for code '\(item.code)' after 3 attempts (hidden state kept)")
          }
          UserDefaults.hamster.pendingForgetCandidates = updated
        }
      }
    }
  }

  /// 把引擎高亮绝对移到 target (只改高亮, 不提交、不学习):
  /// 高亮不在 0 时先按 Home 回 0 (Home 在高亮已是 0 时会落到导航器去动
  /// 光标, 所以高亮已是 0 时不按), 再按 Down×target。
  /// 返回移动后的高亮绝对下标 (读不到菜单时 -1)。
  @MainActor
  private func moveEngineHighlightTo(_ target: Int) -> Int {
    // 菜单为空/无候选时 NextCandidate 会空指针
    // (Menu::Prepare 0x18, build-167 崩溃栈), 直接放弃。
    guard target >= 0,
          let menu = Rime.shared.context().menu,
          menu.numCandidates > 0 else { return -1 }
    let current = Int(menu.pageSize * menu.pageNo + menu.highlightedCandidateIndex)
    if current != 0, current >= 0 {
      _ = Rime.shared.inputKeyCode(XK_Home)
    }
    for _ in 0..<target {
      _ = Rime.shared.inputKeyCode(XK_Down)
    }
    let landedMenu = Rime.shared.context().menu
    return landedMenu.map { Int($0.pageSize * $0.pageNo + $0.highlightedCandidateIndex) } ?? -1
  }
}

// MARK: - 外部建议 (第 15 轮: 联想词 + 英文纠错)

public extension RimeContext {
  /// kind 同值不重复赋值: @Published 同值也发, 旧实现
  /// setEngineSuggestions 每键都发一次, 工具栏/CandidateBar
  /// 的 sink 每键多跑一整轮显隐与约束切换 (build-112 不跟手)。
  @MainActor
  fileprivate func setExternalSuggestionsKindIfChanged(_ kind: ExternalSuggestionKind) {
    enginePipeline.setExternalSuggestionsAreNone(kind == .none)
    guard externalSuggestionsKind != kind else { return }
    externalSuggestionsKind = kind
  }

  /// 引擎建议写入候选栏的唯一入口: 写建议的同时把 kind 置回 .none,
  /// 中文一打字联想/纠错就消失, 不会串台。
  @MainActor
  private func setEngineSuggestions(
    _ candidates: [CandidateSuggestion],
    preedit: String? = nil,
    pinnedTexts: Set<String> = [],
    remainingKeys: String? = nil,
    exemptTexts: Set<String> = []
  ) {
    // sinkEmoji (无关 emoji 摘除/单字准入尾沉底) 之后
    // 再过终局分区, 防 emoji 重插越过中文精确或常用
    // 语/准入尾被 sink 挪回前排——终局必须是最后一道。
    // remainingKeys 透传锁定态: 边栏锁简拼段时终局
    // 不许把 3 位码整音节默认切分又顶回来。
    let sunk = Self.sinkEmojiCandidates(candidates)
    // 强上下文名单 (262; 270 门 1.4->1.1): 与
    // applyContextRerank 同口径 (前文 120s 时效 +
    // 已选前缀, 前 30 名 score>=1.1),
    // 终局分区据此晋升码全覆盖同码异读候选进 exact 桶,
    // 不把上下文重排的结果又按桶序打回去。
    var contextStrongTexts: Set<String> = []
    if preedit != nil,
       UserDefaults.hamster.smartCandidateRankingEnabled {
      let prefix = freshRecentContextText() + committedPrefixText()
      if !prefix.isEmpty {
        let head = Array(sunk.prefix(30))
        let scores = ContextFreqStore.shared.contextScores(
          candidates: head.map { $0.text }, prefix: prefix)
        for (candidate, score) in zip(head, scores)
        where score >= 1.1 && candidate.index >= 0 {
          contextStrongTexts.insert(candidate.text)
        }
      }
    }
    // journal 强信号名单 (270): 剩余码全等选 >=3 次,
    // 与强上下文同通道晋升 exact 桶 (分区侧 exact 内
    // 把关, 构造侧剔抑制, 置顶先行不越 pin)。
    let learnedStrong = remainingKeys.map {
      learnedStrongCounts(matchingCodes: [$0])
    } ?? [:]
    let table = Self.normalizedHighlight(
      preedit.map {
        Self.enforceFullCoverageBeforePrefix(
          sunk, preedit: $0, pinnedTexts: pinnedTexts,
          remainingKeys: remainingKeys,
          exemptTexts: exemptTexts,
          contextStrongTexts: contextStrongTexts,
          learnedStrongCounts: learnedStrong)
      } ?? sunk)
    // 276: 同表不重发 (每发一轮候选栏 reload+拼音
    // 行派生; userInputKey 随后照常发布驱动拼音行)。
    if !Self.sameCandidateTable(table, self.suggestions)
      || externalSuggestionsKind != .none {
      self.suggestions = table
    }
    setExternalSuggestionsKindIfChanged(.none)
  }

  /// 把外部建议挂进候选栏 (联想词 / 英文纠错共用)。
  /// 空列表或 kind == .none 时等于清掉。
  @MainActor
  func showExternalSuggestions(_ items: [CandidateSuggestion], kind: ExternalSuggestionKind) {
    guard kind != .none, !items.isEmpty else {
      clearExternalSuggestions()
      return
    }
    self.suggestions = Self.normalizedHighlight(items)
    setExternalSuggestionsKindIfChanged(kind)
  }

  /// 清掉外部建议: 只有当前显示的确实是外部建议时才动 suggestions
  /// (kind == .none 时 suggestions 是引擎的, 不能清);
  /// kind 本身永远置回 .none。
  @MainActor
  func clearExternalSuggestions() {
    if externalSuggestionsKind != .none {
      self.suggestions.removeAll(keepingCapacity: false)
    }
    setExternalSuggestionsKindIfChanged(.none)
  }

  /// 刚提交了一段, 按它查联想挂进候选栏; 没有下一句就不挂
  /// (栏保持清空收起)。首个标 isAutocomplete, 与现有候选栏
  /// “首选高亮”的视觉一致。
  @MainActor
  func showAssociationSuggestions(afterCommit text: String) {
    // 下文联想开关 (默认开): 关 = 上屏后不挂联想, 候选栏
    // 保持清空。与智能候选排序独立。
    guard UserDefaults.hamster.associationSuggestionsEnabled else { return }
    var nexts = AssociationStore.suggestions(after: text)
    // 上下文续接预测: 按刚上屏文字尾2字查 ContextFreqStore
    // 续接, 补在联想对子之后去重。展示只受下文联想开关管
    // (build-109: 以前还被智能候选排序门控, 那个开关默认关,
    // 联想因此更少出现; 学习仍受智能排序门控, 没学过的数据
    // 这里自然为空)。
    for prediction in ContextFreqStore.shared.predictions(after: text)
    where !nexts.contains(prediction) {
      nexts.append(prediction)
    }
    // 联想没有输入码上下文, permanent 只能按词面判: 用户
    // 明确忘记过的词不再以联想形式冒出来 (候选抑制本身
    // 仍是按码的, 这里只是不主动推荐)。
    let forgottenTexts = Set(
      UserDefaults.hamster.permanentlySuppressedCandidates.map { $0.text })
    if !forgottenTexts.isEmpty {
      nexts = nexts.filter { !forgottenTexts.contains($0) }
    }
    nexts = Array(nexts.prefix(AssociationStore.maxSuggestions))
    guard !nexts.isEmpty else { return }
    // 输入统计: 联想展示过, 下一次上屏记 predictionShown。
    statsPredictionShownAt = Date()
    let items = nexts.enumerated().map { offset, next in
      CandidateSuggestion(index: -1, label: "", text: next, isAutocomplete: offset == 0)
    }
    showExternalSuggestions(items, kind: .association)
  }
}

// MARK: - static properties

public extension RimeContext {
  /// switcher hotkeys 键值映射
  static let hotKeyCodeMapping = [
    "f4": XK_F4,
    "control+grave": Int32("`".utf8.first!),
    "control+shift+grave": Int32("`".utf8.first!),
  ]

  static let hotKeyCodeModifiersMapping = [
    "f4": Int32(0),
    "control+grave": RimeModifier.kControlMask,
    "control+shift+grave": RimeModifier.kControlMask | RimeModifier.kShiftMask,
  ]

  static let keyCodeMapping: [String: Int32] = [
    "0": XK_0,
    "1": XK_1,
    "2": XK_2,
    "3": XK_3,
    "4": XK_4,
    "5": XK_5,
    "6": XK_6,
    "7": XK_7,
    "8": XK_8,
    "9": XK_9,

    "A": XK_A,
    "B": XK_B,
    "C": XK_C,
    "D": XK_D,
    "E": XK_E,
    "F": XK_F,
    "J": XK_J,
    "H": XK_H,
    "I": XK_I,
    "G": XK_G,
    "K": XK_K,
    "L": XK_L,
    "M": XK_M,
    "N": XK_N,
    "O": XK_O,
    "P": XK_P,
    "Q": XK_Q,
    "R": XK_R,
    "S": XK_S,
    "T": XK_T,
    "U": XK_U,
    "V": XK_V,
    "W": XK_W,
    "X": XK_X,
    "Y": XK_Y,
    "Z": XK_Z,

    "a": XK_a,
    "b": XK_b,
    "c": XK_c,
    "d": XK_d,
    "e": XK_e,
    "f": XK_f,
    "j": XK_j,
    "h": XK_h,
    "i": XK_i,
    "g": XK_g,
    "k": XK_k,
    "l": XK_l,
    "m": XK_m,
    "n": XK_n,
    "o": XK_o,
    "p": XK_p,
    "q": XK_q,
    "r": XK_r,
    "s": XK_s,
    "t": XK_t,
    "u": XK_u,
    "v": XK_v,
    "w": XK_w,
    "x": XK_x,
    "y": XK_y,
    "z": XK_z,

    "f1": XK_F1,
    "F1": XK_F1,
    "f2": XK_F2,
    "F2": XK_F2,
    "f3": XK_F3,
    "F3": XK_F3,
    "f4": XK_F4,
    "F4": XK_F4,
    "f5": XK_F5,
    "F5": XK_F5,
    "f6": XK_F6,
    "F6": XK_F6,
    "f7": XK_F7,
    "F7": XK_F7,
    "f8": XK_F8,
    "F8": XK_F8,
    "f9": XK_F9,
    "F9": XK_F9,
    "f10": XK_F10,
    "F10": XK_F10,
    "f11": XK_F11,
    "F11": XK_F11,
    "f12": XK_F12,
    "F12": XK_F12,
    "f13": XK_F13,
    "F13": XK_F13,
    "f14": XK_F14,
    "F14": XK_F14,

    "home": XK_Home,
    "Home": XK_Home,
    "pageup": XK_Page_Up,
    "page_up": XK_Page_Up,
    "pagedown": XK_Page_Down,
    "page_down": XK_Page_Down,
    "begin": XK_Begin,
    "Begin": XK_Begin,
    "end": XK_End,
    "End": XK_End,
    "left": XK_Left,
    "Left": XK_Left,
    "right": XK_Right,
    "Right": XK_Right,
    "Prior": XK_Prior,
    "prior": XK_Prior,
    "Next": XK_Next,
    "next": XK_Next,
    "up": XK_Up,
    "Up": XK_Up,
    "down": XK_Down,
    "Down": XK_Down,
    "tab": XK_Tab,
    "Tab": XK_Tab,
    "space": XK_space,
    "Space": XK_space,
    "return": XK_Return,
    "Return": XK_Return,
    "delete": XK_Delete,
    "Delete": XK_Delete,
    "backspace": XK_BackSpace,
    "Backspace": XK_BackSpace,
    "esc": XK_Escape,
    "Esc": XK_Escape,
    "ESC": XK_Escape,
    "shift_l": XK_Shift_L,
    "shift_r": XK_Shift_R,
    // "enter": XK_KP_Enter, // 小键盘的 enter 键
    "minus": XK_minus, // 减号 -
    "-": XK_minus, // 减号 -
    "equal": XK_equal, // 等号 =
    "=": XK_equal, // 等号 =
    "comma": XK_comma, // 逗号 ,
    ",": XK_comma, // 逗号 ,
    "period": XK_period, // 句号 .
    ".": XK_period, // 句号 .
    "semicolon": XK_semicolon, // 分号 ;
    ";": XK_semicolon,

    "grave": XK_grave, // 反引号 backtick quotes
    "`": XK_grave,

    "backslash": XK_backslash, // \
    "\\": XK_backslash,

    "bracketleft": XK_bracketleft, // [
    "[": XK_bracketleft,

    "bracketright": XK_bracketright, // ]
    "]": XK_bracketright,

    "apostrophe": XK_apostrophe, // ' 所有格符号, 单词内部的省略
    "'": XK_apostrophe,
  ]

  static let modifierMapping: [String: Int32] = [
    "shift": RimeModifier.kShiftMask,
    "Shift": RimeModifier.kShiftMask,
    "Control": RimeModifier.kControlMask,
    "control": RimeModifier.kControlMask,
    "ctrl": RimeModifier.kControlMask,
    "alt": RimeModifier.kAltMask,
    "Alt": RimeModifier.kAltMask,
    "command": RimeModifier.kSuperMask,
    "cmd": RimeModifier.kSuperMask,
    "capslock": RimeModifier.kLockMask,
    "cap": RimeModifier.kLockMask,
  ]
}

// MARK: - T9 拼音处理

public extension RimeContext {
  /// 九宫格 t9 输入的最长合法拼音前缀长度 (动态规划)。
  /// 一段数字是合法音节, 当且仅当它在 t9ToPinyinMapping 里对应至少一个
  /// 真实拼音音节: 长度 >= 2 的字母串, 或单字母 a/e/o (o/e/a 是合法单音节;
  /// j/w/p/m 等单个字母不是拼音音节, 不能算, 否则任意数字串都能“切全”)。
  /// 返回 0 表示没有任何合法前缀。已用 Python 在同一张映射表上验证:
  /// 664646468686868353558686866868646497979 -> 18,
  /// 44476766383835295 -> 0, 64426/9264/42/66 -> 全串。
  static func longestValidT9PrefixLength(_ digits: String) -> Int {
    let chars = Array(digits)
    let count = chars.count
    guard count > 0 else { return 0 }
    var reachable = [Bool](repeating: false, count: count + 1)
    reachable[0] = true
    for end in 1 ... count {
      for start in 0 ..< end where reachable[start] {
        let span = String(chars[start ..< end])
        guard let values = t9ToPinyinMapping[span] else { continue }
        let isSyllable = values.contains { value in
          value == "a" || value == "e" || value == "o"
            || (value.count >= 2 && value.allSatisfy { $0.isLetter })
        }
        if isSyllable {
          reachable[end] = true
          break
        }
      }
    }
    return (0 ... count).reversed().first { reachable[$0] } ?? 0
  }

  /// 左栏拼音表整理 (纯函数可测): 去重/去纯数字;
  /// 当前段是缩写 (c) 时只留以缩写开头的整音节;
  /// 有整音节可选时滤掉单字母 w/x/y/z (九键 9 键的
  /// 声母残项, 不是音节, 占边栏首屏), a/e/o 是合法
  /// 单音节保留。排序用户确认版 (2026-12-26): 一律
  /// 音节长度降序、同长度字母序 (326: dan/dao/fan,
  /// da/fa, d/e/f), 当前段读音不再置顶、缩写补全
  /// 不再短的先, 不加频率/常用词权重 (后续再考虑)。
  /// 过滤滤空时回退未过滤表, 组字中边栏永不因过滤
  /// 变空。
  static func sidebarPinyinList(
    _ pinyinList: [String], currentReading: String?
  ) -> [String] {
    var seenPinyin = Set<String>()
    let dedupedPinyinList = pinyinList.filter {
      !$0.allSatisfy { $0.isNumber }
        && seenPinyin.insert($0).inserted
    }
    let isAbbreviationSegment = currentReading.map {
      !$0.isEmpty
        && $0.allSatisfy { $0.isLowercase && $0.isLetter }
        && pinyinToT9Mapping[$0] == nil
    } ?? false
    let abbreviationList = isAbbreviationSegment
      ? dedupedPinyinList.filter {
          $0.count > (currentReading?.count ?? 0)
            && $0.hasPrefix(currentReading ?? "")
        }
      : []
    var sidebarList = abbreviationList.isEmpty
      ? dedupedPinyinList : abbreviationList
    if sidebarList.contains(where: { $0.count >= 2 }) {
      let filtered = sidebarList.filter {
        !($0.count == 1 && ["w", "x", "y", "z"].contains($0))
      }
      if !filtered.isEmpty {
        sidebarList = filtered
      }
    }
    return sidebarList.sorted(by: {
      if $0.count != $1.count {
        return $0.count > $1.count
      }
      return $0 < $1
    })
  }

  /// 获取拼音候选列表
  @MainActor
  func getPinyinCandidates() -> [String] {
    var pinyinList = [String]()
    guard let preedit = rimeContext?.composition.preedit, !preedit.isEmpty else { return pinyinList }

    // 剩余输入码 (一次算出, 列表推导与快照共用, 保持一致 #43)。
    // 注意: 不用 sidebarRemainder() 的旧快照推导列表 —— 快照是上
    // 一次列表生成时的, 点选改过输入后可能已失效; 这里用当前 preedit
    // 与输入码现算, 快照块也捕获同一份。
    // 有积压时用已应用快照的输入码 (与 preedit 同刻),
    // 不与后台翻译并发读 session; 边栏列表随下一次
    // 应用刷新到最新。
    let fullKeys = getInputKeys()
    let remainderOffset = remainingInputOffset(fullKeys: fullKeys)
    let remainderKeys = remainderOffset <= fullKeys.count ? String(fullKeys.dropFirst(remainderOffset)) : ""

    // 全段已锁定 (gao'liang/xin 锁完, 剩余全字母):
    // 没有未锁定段, 边栏回默认符号。旧推导拿首段
    // gao 生成备选表, 锁完 liang 边栏又回 gao
    // (build-247 真机)。返回空 + 刷新层 isRail
    // FullyLocked 不保留旧表, 落默认符号。
    if Self.isFullyLockedRail(
      remainingKeys: remainderKeys,
      segments: Self.displaySegments(
        preedit: preedit, candidates: suggestions).segments) {
      return []
    }

    // 删除音节
    var prePinypin = preedit.replacingOccurrences(of: " ", with: "")
    guard !prePinypin.isEmpty else { return pinyinList }

    // 删除开头非数字字符
    while !prePinypin.isEmpty {
      if let firstCharacter = prePinypin.first, firstCharacter.isNumber {
        break
      }
      prePinypin.removeFirst()
    }

    // (2026-11-27 拼音栏变空) preedit 可能已变成全字母 (设备上点选后
    // preedit 显示读音而非数字码, 如 pg/co/w/.../zh), 这时上面剥出来
    // 的数字串是空的。用剩余输入码 (原始输入, 未固定音节仍是数字)
    // 推导数字串, 不要只认 preedit。
    if prePinypin.isEmpty {
      var digitKeys = remainderKeys
      while !digitKeys.isEmpty {
        if let first = digitKeys.first, first.isNumber {
          break
        }
        digitKeys.removeFirst()
      }
      prePinypin = digitKeys
    }

    // 拼写区非数字情况: 边栏列表由剩余首段推导
    // (审计 7: 旧实现取末段 wo、列表却按首段生成,
    // 首尾不一致; 现统一首段推导, 排序见
    // sidebarPinyinList 长度降序+字母序)。
    if prePinypin.isEmpty {
      if var firstPinyin = Self.displaySegments(
        preedit: preedit, candidates: suggestions)
        .segments.first {
        while !firstPinyin.isEmpty {
          if let first = firstPinyin.first, first.isLowercase {
            break
          }
          _ = firstPinyin.removeFirst()
        }

        if var firstT9Pinyin = pinyinToT9Mapping[firstPinyin] {
          /// 遍历包含的全部拼音子串
          while !firstT9Pinyin.isEmpty {
            if let list = t9ToPinyinMapping[firstT9Pinyin] {
              pinyinList.append(contentsOf: list)
            }
            _ = firstT9Pinyin.popLast()
          }
        } else if !firstPinyin.isEmpty {
          // 缩写 (如 c/zh) 不是整音节: 边栏只列以缩写
          // 开头的整音节供选定首段 (c -> chi/cha/ce...),
          // 旧实现走 T9 公共前缀 trie, 列出 2/a/b/ce
          // 这种与首段无关的项 (c'd 真机边栏 2/ce/a/b)。
          let abbrev = firstPinyin
          pinyinList.append(contentsOf: pinyinToT9Mapping.keys
            .filter { $0.hasPrefix(abbrev) && $0 != abbrev }
            .sorted {
              // 与边栏排序同规则: 长度降序+字母序
              // (用户确认版 2026-12-26, 不再短补全先)。
              $0.count != $1.count
                ? $0.count > $1.count : $0 < $1
            })
        }
      }
    } else {
      // 使用 trie 结构判断 pre 的字符: 逐位加长前缀, 只要还是某个音节编码的
      // 前缀就继续, 是完整音节编码就把它的拼音列出来。
      // 注意 (第 13 轮): 这里必须用 hasPrefix 判断“还能不能继续”, 不能用
      // contains——contains 要求整串是一个完整 key, 而 "782"/"982" 这类中间
      // 前缀本身不是 key (只是 "7826"/"9826" 的前缀), contains 会在第 3 位
      // 就 break, 导致 7826→quan/ruan/suan、9826→xuan/yuan/zuan 永远列不
      // 出来 (用户实测: 9826 边栏只有 xu, 手动点 xu 再点 'an 才能拼出 xuan)。
      for count in 1 ... prePinypin.count {
        let sub = String(prePinypin.prefix(count))
        if !t9PinyinTrie.hasPrefix(sub) {
          break
        }
        if let subList = t9ToPinyinMapping[sub] {
          pinyinList.append(contentsOf: subList)
        }
      }
    }

    // 捕获边栏点选用快照 (#43): 列表是从当前 preedit 推导出来的, 这一刻
    // preedit 是已知好的; 点选时用这个快照, 不要在点选时刻重读可能已
    // 失效的 preedit。只在列表非空时更新: 空列表时不更新, 边栏组字中
    // 途会保留上一次的列表 (不会悄悄回落到标点), 点选走快照校验,
    // 失效会拒绝, 不会用过期快照乱换。
    // (2026-11-27) 捕获上面推导列表用的同一份剩余输入, 列表与快照保
    // 持一致: 列表必须能从这份剩余输入码推导出来。
    if !pinyinList.isEmpty, remainderOffset <= fullKeys.count {
      lastSidebarRemainder = (remainderOffset, remainderKeys)
    }

    // currentReading = 第一个未锁定段的转换后读音
    // (与顶部拼音/分区同源), 只供 sidebarPinyinList
    // 判缩写段过滤, 不再置顶排序 (用户确认版
    // 2026-12-26: 长度降序+字母序)。整理/过滤/排序
    // 在 sidebarPinyinList 纯函数 (含 w/x/y/z 单字母
    // 过滤、a/e/o 保留)。剩余码前导字母覆盖的段已
    // 锁定: 锁 yin 后边栏是 bi 段备选 ai/bi/ci/a。
    let railSegments = Self.displaySegments(
      preedit: preedit, candidates: suggestions).segments
    let lockedLetters = remainderKeys.prefix {
      $0 >= "a" && $0 <= "z"
    }.count
    let lockedCount = lockedLetters < remainderKeys.count
      ? lockedLetters : 0
    var coveredCount = 0
    var currentReading = railSegments.first
    for segment in railSegments {
      if coveredCount >= lockedCount {
        currentReading = segment
        break
      }
      coveredCount += segment.count
    }
    if let reading = currentReading,
       reading.allSatisfy({ $0.isNumber }) {
      currentReading = nil
    }
    // 默认整音节切分 (946 xin / 943 zhe /
    // 5483393684 jiu): 证据候选注释首音节即当前段,
    // 首 3 位完整音节确保在表内 (集合完整, 排序仍
    // 长度降序+字母序, 当前段不置顶)。剩余含字母 =
    // 已锁定, 两函数都返回 nil 不覆盖。无高亮/灰底/
    // 加粗 (用户纠正)。
    if let syllables = Self.defaultFullParseSyllables(
      remainingKeys: remainderKeys, candidates: suggestions),
       let first = syllables.first {
      currentReading = first
      for complete in Self.completeSyllables(
        forDigitCode: String(remainderKeys.prefix(3)))
      where !pinyinList.contains(complete) {
        pinyinList.append(complete)
      }
    } else if let syllable = Self.defaultFullSyllable(
      remainingKeys: remainderKeys, candidates: suggestions) {
      currentReading = syllable
      for complete in Self.completeSyllables(
        forDigitCode: remainderKeys)
      where !pinyinList.contains(complete) {
        pinyinList.append(complete)
      }
    }
    return Self.sidebarPinyinList(
      pinyinList, currentReading: currentReading)
  }
}
