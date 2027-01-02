//
//  InputStatisticsStore.swift
//  HamsterKit
//
//  栖字输入统计 (本地 only, 不上云、不进同步/备份):
//  每次选词/上屏记一条事件, 用来回答「首选命中率多少、
//  哪些高频词总是排在后面、联想到底有没有用」, 给后续
//  排序调参提供真实数据, 而不是凭感觉。
//
//  开关: UserDefaults.hamster.inputStatisticsEnabled,
//  默认开, 设置「打字与拼音 > 智能输入」可关; 关 = 停记,
//  已记数据保留, 统计页可一键清空。记录入口在
//  RimeContext (分段选词/整段上屏/联想点选/常用语/直上屏),
//  与记忆词日志 (LearnedWordJournal) 同一口径防重复:
//  分段选词逐段记, 整段提交被分段覆盖时不再整段记。
//
//  口径 (导出与统计页共用, 改口径要同步改这里):
//  - rank: 1-based 显示名次 (1 = 首选)。引擎候选按显示序
//    数 (常用语/emoji 不占名次); 整段上屏 (空格/回车) 记
//    本次组字选中过的最差名次, 没选过按首选 1; 联想点选
//    记它在联想列表
//    里的位置, 但 source=association 不进首选命中率/平均
//    名次 (那是联想命中率的地盘, 混进来会虚高)。
//    常用语/emoji 上屏 rank=nil, 同样不进名次统计。
//  - pageFlips: 本次组字里展开候选网格的次数 + 候选横滑
//    到底加载下一批 (nextPage) 的次数。分段选词时归到
//    下一个选中的段并清零, 不跨段重复计。
//  - backspaceCorrections: 上屏后 30 秒内退格删掉这段
//    上屏文字的字符数 (逐字核对文档光标前文本, 删的不是
//    这段就不计)。组字中退格删拼音不计——那是改输入,
//    不是上屏后纠错。
//  - predictionShown/Hit: 上一次上屏后联想列表展示过,
//    且这条事件是紧接着的下一次上屏时 shown=true;
//    这次上屏正是点选联想时 hit=true。联想命中率 =
//    hit 数 / shown 数。展示后一直没上屏的不计入分母。
//  - category: 自动检测的异常类别, 目前只有
//    "initial-only" (首音节只读声母): 候选注释拼音 >=2 音节,
//    首音节只消耗声母 (1 字母/数字, zh/ch/sh 可 2 字母)、
//    其余音节全拼恰好吃满实际消耗的输入码, 且首音节全拼
//    对不齐同一串码 (对得齐是正常全拼读法, 不标)。其余
//    音节要求全拼是为了区分整句简拼 (nh/64 那种用户主动
//    缩写不标); 首音节简拼+其余全拼的主动混打也会被标,
//    这是口径定义本身 (量的是「首音节简拼读法」出现率)。
//    判定用实际消耗码 (分段选词用选词前后剩余输入差分,
//    不是按注释拼音反推的段码——反推码恒为全拼, 永远
//    检不出)。坏候选标记同口径标首选候选。旧数据无此
//    字段解码为 nil。
//  - shownCandidates/selectedCandidate (263, schemaVersion 5):
//    选词/上屏当刻显示序前 10 名候选 (引擎候选含分段短词/
//    容错候选, 联想为联想列表; 常用语/emoji 为 nil) 与实际
//    选中的候选文字。shown 只是「当时展示过什么」的快照:
//    没被选中的候选不标负样本 (用户可能没看见/翻页/改主意/
//    本来就想打别的词), 评测侧不得把未选当负例训练。
//    点选在点按当刻捕获 (排队执行后候选表已换), 空格/顶字
//    整段上屏在上屏当刻捕获。旧数据无此字段解码为 nil。
//  - compositionBackspaceCount/retypedInComposition (263):
//    本次组字 (分段选词为本段之前) 组字中退格删拼音的次数,
//    与退格后又敲了新码重打 (retypedInComposition)。与
//    backspaceCorrections (上屏后删已上屏文字) 分开: 前者
//    量「候选不对被迫改码」, 后者量「上屏后纠错」。
//    retypedAfterCorrection: 上屏后退格纠错后 120 秒内紧接
//    的下一次上屏 (删掉重打的落点)。
//  - lockedSyllables (263): 本次组字里边栏锁拼音锁过的
//    音节 (按锁定顺序, 如 ["fu", "hao"]); 没锁为 nil。
//    锁得越多说明默认切分/候选越不合意, 与 shown 一起看。
//  - buildVersion (279, schemaVersion 6): 记录当刻的
//    AppInfo.appVersion (如 "1.0.279(1)", 与关于页同串),
//    事件/标记 init 默认填当前版, 记录入口不用改。旧数据
//    无此字段为 nil = 279 前未知版 (多版混合, 不可再拆)。
//    导出顶层 exportedByBuildVersion 是导出当刻的版,
//    buildSegments 按 buildVersion 分段计数 (含 nil 段),
//    增量分析先按段切, 不要再拿累计数跨版比。
//  - layout: "9" 九宫格 / "26" 全键盘 (按当前方案 t9 与否)。
//  - day: 上屏当天的本地日期 (yyyy-MM-dd), 导出按天分桶
//    用它, 不受事后改时区影响。
//
//  存储: App Group 容器根目录 input-statistics.jsonl
//  (不在 InputSchema 镜像同步目录内, 部署不会删它,
//  与 learned-words.json / context-freq.json 同款)。
//  JSON Lines 追加写: 键盘侧只把事件丢进后台串行队列,
//  编码+落盘都在队列上 (主线程零 IO 零编码, 每键零开销,
//  只在上屏时记)。落盘 0.3 秒攒批合并 (不跟手复查: 旧实现
//  每条事件立刻 open/seek/write/close 一次文件, 快速分段
//  选词时后台队列被文件操作塞满与主线程抢 CPU; 攒批窗口
//  只有 0.3 秒, 切回主 App 看统计时 load() 先同步刷掉
//  未落盘的, 不会看到旧数据; 键盘恰在窗口内被杀最多丢
//  最近几条统计, 可接受)。坏候选标记是用户显式动作,
//  仍入队即刷盘不攒批。退格纠错是上屏之后才
//  发生的事, 以 correction 记录追加, 读取时折叠回目标
//  事件, 不回写改旧行。最多保留最近 20000 条上屏事件,
//  文件涨过阈值时在后台队列压缩重写。清空走代次
//  (inputStatisticsClearEpoch): 主 App 清空时 +1 并删文件,
//  键盘进程刷盘前发现代次变了就丢弃内存里未刷的旧事件,
//  防止已清数据被写回。
//
//  坏候选标记 (FlaggedCandidate): 用户在候选栏点旗帜钮
//  (展开候选时) 或长按拼音行, 把当前这组候选快照下来
//  (输入码/前 10 名/布局/上一段上屏词), 随后从这次组字
//  选词上屏时把选中词与名次补进快照, 取消组字则记
//  cancelled。标记是用户显式动作, 不受输入统计开关
//  控制 (关统计停的是自动记录; 主动标记还被开关吞掉
//  只会让人以为标记成功了却没数据), 但存储/清空/导出
//  与统计共用同一文件与代次, 最多保留最近 500 条。
//  快照标记当刻即落盘 (outcome=pending), 定稿以
//  flagResolution 行追加折叠 (同 correction 口径):
//  键盘进程被杀时快照不丢, 只是 outcome 停在 pending。
//

import Foundation
import os

/// 一条输入统计事件 (一次选词/上屏)。
public struct InputStatisticsEvent: Codable, Equatable, Identifiable {
  public var id: String
  /// 上屏时刻。
  public var timestamp: Date
  /// 上屏当天的本地日期 yyyy-MM-dd (导出分桶)。
  public var day: String
  /// 原始输入码: 九宫格数字串 / 26 键字母串; 联想点选为空串。
  public var code: String
  /// 空格分隔拼音 (候选注释可信时记下; 没有为 nil)。
  public var pinyin: String?
  /// 上屏的词。
  public var word: String
  /// 1-based 显示名次 (1 = 首选); 常用语/emoji 为 nil。
  public var rank: Int?
  /// 本次组字翻页/展开候选次数 (口径见文件头)。
  public var pageFlips: Int
  /// 上屏后 30 秒内退格删掉这段文字的字符数。
  public var backspaceCorrections: Int
  /// 这次上屏前联想列表展示过 (口径见文件头)。
  public var predictionShown: Bool
  /// 这次上屏是点选联想。
  public var predictionHit: Bool
  /// "9" 九宫格 / "26" 全键盘。
  public var layout: String
  /// candidate 分段选词 / whole 整段上屏 / association 联想点选 /
  /// phrase 常用语补全 / emoji Emoji 联想 / direct 顶字直上屏。
  public var source: String
  /// 自动检测类别: "initial-only" 首音节只读声母 (口径见
  /// 文件头); 无异常为 nil。旧数据无此字段解码为 nil。
  public var category: String?
  /// 选词/上屏当刻显示序前 10 名候选 (263, 口径见文件头);
  /// 常用语/emoji 与旧数据为 nil。未选不标负。
  public var shownCandidates: [String]?
  /// 实际选中的候选文字 (263); 旧数据为 nil。
  public var selectedCandidate: String?
  /// 本次组字中退格删拼音次数 (263); 旧数据为 nil。
  public var compositionBackspaceCount: Int?
  /// 组字退格后又敲新码重打 (263); 旧数据为 nil。
  public var retypedInComposition: Bool?
  /// 上屏后退格纠错后紧接的下一次上屏 (263); 旧数据为 nil。
  public var retypedAfterCorrection: Bool?
  /// 本次组字边栏锁过的拼音音节 (263); 没锁/旧数据为 nil。
  public var lockedSyllables: [String]?
  /// 记录当刻的 build 版 (279, 口径见文件头); 旧数据为 nil。
  public var buildVersion: String?

  public init(
    id: String = UUID().uuidString,
    timestamp: Date = Date(),
    day: String? = nil,
    code: String,
    pinyin: String? = nil,
    word: String,
    rank: Int? = nil,
    pageFlips: Int = 0,
    backspaceCorrections: Int = 0,
    predictionShown: Bool = false,
    predictionHit: Bool = false,
    layout: String,
    source: String,
    category: String? = nil,
    shownCandidates: [String]? = nil,
    selectedCandidate: String? = nil,
    compositionBackspaceCount: Int? = nil,
    retypedInComposition: Bool? = nil,
    retypedAfterCorrection: Bool? = nil,
    lockedSyllables: [String]? = nil,
    buildVersion: String? = InputStatisticsStore.currentBuildVersion
  ) {
    self.id = id
    self.timestamp = timestamp
    self.day = day ?? InputStatisticsStore.dayString(for: timestamp)
    self.code = code
    self.pinyin = pinyin
    self.word = word
    self.rank = rank
    self.pageFlips = pageFlips
    self.backspaceCorrections = backspaceCorrections
    self.predictionShown = predictionShown
    self.predictionHit = predictionHit
    self.layout = layout
    self.source = source
    self.category = category
    self.shownCandidates = shownCandidates
    self.selectedCandidate = selectedCandidate
    self.compositionBackspaceCount = compositionBackspaceCount
    self.retypedInComposition = retypedInComposition
    self.retypedAfterCorrection = retypedAfterCorrection
    self.lockedSyllables = lockedSyllables
    self.buildVersion = buildVersion
  }
}

/// 一条坏候选标记快照 (用户主动标记, 见文件头)。
public struct FlaggedCandidate: Codable, Equatable, Identifiable {
  public var id: String
  /// 标记时刻。
  public var timestamp: Date
  /// 标记当天的本地日期 yyyy-MM-dd (导出分桶)。
  public var day: String
  /// 标记时的原始输入码: 九宫格数字串 / 26 键字母串
  /// (前缀候选模式为前缀码, 与候选实际对应的码一致)。
  public var code: String
  /// 标记时显示序前 10 名引擎候选 (常用语/emoji 不入列)。
  public var candidates: [String]
  /// "9" 九宫格 / "26" 全键盘。
  public var layout: String
  /// 上一段上屏词 (组字内已选定前缀优先, 否则联想链上一段);
  /// 没有为 nil。调排序时看上下文用。
  public var previousWord: String?
  /// 最终从这次组字选中的词; 未定稿/取消为 nil。
  public var chosenWord: String?
  /// 选中词名次: 在快照前 10 名里就记快照名次, 不在
  /// (翻页/续打后选的) 记选词时的显示名次; 取消为 nil。
  public var chosenRank: Int?
  /// pending 未定稿 / committed 已选词 / cancelled 取消组字。
  public var outcome: String
  /// 定稿时刻; pending 为 nil。
  public var resolvedAt: Date?
  /// 自动检测类别: 标记时首选候选是 "initial-only"
  /// (首音节只读声母, 口径见文件头) 时记下; 否则 nil。
  public var category: String?
  /// 标记当刻的 build 版 (279, 同事件口径); 旧数据为 nil。
  public var buildVersion: String?

  public init(
    id: String = UUID().uuidString,
    timestamp: Date = Date(),
    day: String? = nil,
    code: String,
    candidates: [String],
    layout: String,
    previousWord: String? = nil,
    chosenWord: String? = nil,
    chosenRank: Int? = nil,
    outcome: String = "pending",
    resolvedAt: Date? = nil,
    category: String? = nil,
    buildVersion: String? = InputStatisticsStore.currentBuildVersion
  ) {
    self.id = id
    self.timestamp = timestamp
    self.day = day ?? InputStatisticsStore.dayString(for: timestamp)
    self.code = code
    self.candidates = candidates
    self.layout = layout
    self.previousWord = previousWord
    self.chosenWord = chosenWord
    self.chosenRank = chosenRank
    self.outcome = outcome
    self.resolvedAt = resolvedAt
    self.category = category
    self.buildVersion = buildVersion
  }
}

/// 聚合统计 (统计页展示口径, 见文件头)。
public struct InputStatisticsSummary: Equatable {
  /// 总上屏事件数。
  public var totalCommits: Int = 0
  /// 进名次统计的事件数 (candidate/whole/direct 且 rank 非 nil)。
  public var rankedCommits: Int = 0
  /// 首选命中率: rank == 1 占 rankedCommits; 无数据为 nil。
  public var firstChoiceRate: Double?
  /// 平均选词名次 (1-based); 无数据为 nil。
  public var averageRank: Double?
  /// 翻页率: pageFlips > 0 占总上屏; 无数据为 nil。
  public var pageFlipRate: Double?
  /// 翻页/展开总次数。
  public var totalPageFlips: Int = 0
  /// 退格率: backspaceCorrections > 0 占总上屏; 无数据为 nil。
  public var backspaceRate: Double?
  /// 退格纠错总字符数。
  public var totalBackspaceCorrections: Int = 0
  /// 联想展示后有下一次上屏的次数 (命中率分母)。
  public var predictionShownCount: Int = 0
  /// 联想点选次数。
  public var predictionHitCount: Int = 0
  /// 联想命中率; 无展示为 nil。
  public var predictionHitRate: Double?
  /// 首音节只读声母 (category=initial-only) 的上屏次数。
  public var initialOnlyCount: Int = 0
  /// 锁过拼音的上屏次数 (263; 旧数据无字段不计)。
  public var lockedCommitCount: Int = 0
  /// 锁拼音总音节数 (263)。
  public var totalLockedSyllables: Int = 0
  /// 组字中退格删拼音总次数 (263; 与上屏后纠错分开)。
  public var totalCompositionBackspaces: Int = 0
  /// 组字退格后重打的上屏次数 (263)。
  public var retypedInCompositionCount: Int = 0
  /// 上屏后退格纠错后重打落点的上屏次数 (263)。
  public var retypedAfterCorrectionCount: Int = 0
}

/// 高频低排名词一行: 同 (词, 码) 聚合, 只收平均名次 > 1 的。
public struct InputStatisticsLowRankWord: Equatable, Identifiable {
  public var word: String
  public var code: String
  public var pinyin: String?
  /// 选中次数。
  public var count: Int
  /// 平均名次 (1-based)。
  public var averageRank: Double
  /// 最差一次名次。
  public var worstRank: Int

  public var id: String { "\(word)|\(code)" }
}

public enum InputStatisticsStore {
  /// 当前 build 版标记 (279): 与关于页同串的
  /// AppInfo.appVersion (CFBundleShortVersionString +
  /// "(" + CFBundleVersion + ")", 如 "1.0.279(1)")。
  /// 键盘进程读的是 appex 的 Info.plist, 与主 App 同
  /// MARKETING_VERSION 设置; 无版本信息 (测试/sim 的
  /// "()" 空壳) 时为 nil, 不拿假版号分段。
  public static let currentBuildVersion: String? = {
    let version = AppInfo.appVersion
    return version.isEmpty || version == "()" ? nil : version
  }()

  /// 导出顶层 buildSegments 一段 (279): 同一
  /// buildVersion 的事件/标记计数与事件时间跨度。
  /// buildVersion=nil 是 279 前旧数据段 (多版混合)。
  public struct BuildSegment: Codable, Equatable {
    public var buildVersion: String?
    public var eventCount: Int
    public var flaggedCount: Int
    /// 本段首/末条事件时刻 (ISO8601); 本段无事件为 nil。
    public var firstEventAt: String?
    public var lastEventAt: String?
  }

  /// 按 buildVersion 分段计数 (导出与测试共用纯逻辑):
  /// nil 段 (旧数据) 恒在最前, 其余按首条事件时刻升序
  /// (无事件只有标记的段按首条标记时刻)。
  static func buildSegments(
    events: [InputStatisticsEvent],
    flaggedCandidates: [FlaggedCandidate]
  ) -> [BuildSegment] {
    let iso = ISO8601DateFormatter()
    var order: [String?] = []
    var eventCounts: [String?: Int] = [:]
    var flaggedCounts: [String?: Int] = [:]
    var firstAt: [String?: Date] = [:]
    var firstEventAt: [String?: Date] = [:]
    var lastEventAt: [String?: Date] = [:]
    func note(_ build: String?, at date: Date, isEvent: Bool) {
      if firstAt[build] == nil { order.append(build) }
      firstAt[build] = min(firstAt[build] ?? date, date)
      if isEvent {
        eventCounts[build, default: 0] += 1
        firstEventAt[build] = min(firstEventAt[build] ?? date, date)
        lastEventAt[build] = max(lastEventAt[build] ?? date, date)
      } else {
        flaggedCounts[build, default: 0] += 1
      }
    }
    for event in events { note(event.buildVersion, at: event.timestamp, isEvent: true) }
    for flagged in flaggedCandidates {
      note(flagged.buildVersion, at: flagged.timestamp, isEvent: false)
    }
    return order
      .sorted {
        if ($0 == nil) != ($1 == nil) { return $0 == nil }
        return (firstAt[$0] ?? .distantPast) < (firstAt[$1] ?? .distantPast)
      }
      .map {
        BuildSegment(
          buildVersion: $0,
          eventCount: eventCounts[$0] ?? 0,
          flaggedCount: flaggedCounts[$0] ?? 0,
          firstEventAt: firstEventAt[$0].map { iso.string(from: $0) },
          lastEventAt: lastEventAt[$0].map { iso.string(from: $0) })
      }
  }

  /// 最多保留的上屏事件数 (超出丢最旧的)。
  public static let maxEvents = 20_000
  /// 最多保留的坏候选标记数 (超出丢最旧的)。
  public static let maxFlaggedCandidates = 500
  /// 攒批刷盘 (见文件头): 攒满 flushBatchSize 条或首条入队
  /// 后 flushDelay 秒, 先到者触发一次追加; 标记行入队即刷。
  static let flushBatchSize = 20
  static let flushDelay: TimeInterval = 0.3
  /// 文件超过这个大小时压缩 (只留最近 maxEvents 条)。
  /// 阈值必须显著高于压缩后体积: 一条事件约 310B
  /// (263 起带 shownCandidates 前 10 名约 450B),
  /// 20000 条压缩后约 5.9MiB, 旧阈值 5MiB 低于压缩后
  /// 体积, 统计攒到约 1.7 万条后每次刷盘 (攒批 20 条/
  /// 0.3 秒) 都触发全量 parse+重写 6MB, utility 队列
  /// 持续抢 CPU/IO, 是「刚装流畅过段时间不跟手」的
  /// 累积型主因之一。10MiB 给约 1.3 万条事件的滞回,
  /// 两次压缩间隔从每刷盘一次降到约每 1.3 万次上屏
  /// 一次; 文件上限约 10MiB, 本地可接受。
  static let compactionThresholdBytes = 10 * 1024 * 1024

  /// App Group 容器根目录下的事件文件 (JSON Lines)。
  public static var fileURL: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName)?
      .appendingPathComponent("input-statistics.jsonl")
  }

  // MARK: - 纯逻辑 (可测)

  /// day 格式化器缓存 (不跟手): 每条事件 init 都新建
  /// DateFormatter 是已知的主线程耗时大户 (locale/格式解析),
  /// 上屏路径每段一次。DateFormatter 的 string(from:) 线程
  /// 安全 (iOS 7+), 全局共用一份; 时区取系统默认, 与旧
  /// 实现每次新建的口径一致 (用户改时区后进程重启自然生效,
  /// 键盘进程存活期间改时区 day 可能差一天, 仅影响导出分桶)。
  private static let dayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
  }()

  public static func dayString(for date: Date) -> String {
    dayFormatter.string(from: date)
  }

  /// 这次上屏该不该记: 词含汉字才记 (英文/数字/标点直输
  /// 不是拼音选词, 记进来只会稀释名次统计)。
  public static func shouldRecord(word: String) -> Bool {
    let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    return trimmed.unicodeScalars.contains {
      (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
    }
  }

  /// 进名次统计的来源 (联想/常用语/emoji 不进, 见文件头)。
  static func isRankedSource(_ source: String) -> Bool {
    source == "candidate" || source == "whole" || source == "direct"
  }

  /// 首音节只读声母的类别名 (事件/标记 category 值)。
  public static let initialOnlyCategory = "initial-only"

  /// 检测「首音节只读声母」: code 是候选实际消耗的输入码
  /// (九键数字串 / 26 键字母串), pinyin 是候选注释的空格
  /// 分隔拼音。口径见文件头: 首音节只消耗声母、其余音节
  /// 全拼恰好吃满 code, 且首音节全拼对不齐同一串码。
  /// code 长度 <4 不标 (太短分不清主动简拼与引擎偷读)。
  public static func isInitialOnlyFirstSyllable(
    code: String, pinyin: String?
  ) -> Bool {
    guard let pinyin else { return false }
    let syllables = pinyin.lowercased()
      .replacingOccurrences(of: "ü", with: "v")
      .split(whereSeparator: { $0 == " " || $0 == "'" })
      .map(String.init)
    guard syllables.count >= 2,
          syllables.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isLetter } }),
          let first = syllables.first, first.count >= 2 else { return false }
    let normalizedCode = String(
      code.lowercased().filter { $0.isNumber || ($0.isASCII && $0.isLetter) })
    guard normalizedCode.count >= 4 else { return false }
    let isDigits = normalizedCode.allSatisfy { $0.isNumber }
    guard isDigits || normalizedCode.allSatisfy({ $0.isASCII && $0.isLetter })
    else { return false }
    // 音节在当前码制下的全拼形式 (九键转数字串)。
    func form(_ letters: String) -> String {
      guard isDigits else { return letters }
      let digitOf: [Character: Character] = [
        "a": "2", "b": "2", "c": "2", "d": "3", "e": "3", "f": "3",
        "g": "4", "h": "4", "i": "4", "j": "5", "k": "5", "l": "5",
        "m": "6", "n": "6", "o": "6", "p": "7", "q": "7", "r": "7", "s": "7",
        "t": "8", "u": "8", "v": "8", "w": "9", "x": "9", "y": "9", "z": "9",
      ]
      return String(letters.compactMap { digitOf[$0] })
    }
    let restFull = syllables.dropFirst().map(form).joined()
    // 首音节全拼也对得齐 = 正常读法 (或两种读法都成立的
    // 歧义切分), 不标, 宁可漏检不误报。
    guard normalizedCode != form(first) + restFull else { return false }
    var initials = [String(first.prefix(1))]
    if first.hasPrefix("zh") || first.hasPrefix("ch") || first.hasPrefix("sh") {
      initials.append(String(first.prefix(2)))
    }
    return initials.contains { initial in
      initial.count < first.count
        && normalizedCode == form(initial) + restFull
    }
  }

  /// 同上, 直接给 category 值 (检出为 initialOnlyCategory)。
  public static func category(code: String, pinyin: String?) -> String? {
    isInitialOnlyFirstSyllable(code: code, pinyin: pinyin)
      ? initialOnlyCategory : nil
  }

  public static func summary(of events: [InputStatisticsEvent]) -> InputStatisticsSummary {
    var result = InputStatisticsSummary()
    result.totalCommits = events.count
    guard !events.isEmpty else { return result }
    let ranked = events.filter { isRankedSource($0.source) && $0.rank != nil }
    result.rankedCommits = ranked.count
    if !ranked.isEmpty {
      result.firstChoiceRate =
        Double(ranked.filter { $0.rank == 1 }.count) / Double(ranked.count)
      result.averageRank =
        Double(ranked.reduce(0) { $0 + ($1.rank ?? 0) }) / Double(ranked.count)
    }
    result.totalPageFlips = events.reduce(0) { $0 + $1.pageFlips }
    result.pageFlipRate =
      Double(events.filter { $0.pageFlips > 0 }.count) / Double(events.count)
    result.totalBackspaceCorrections = events.reduce(0) { $0 + $1.backspaceCorrections }
    result.backspaceRate =
      Double(events.filter { $0.backspaceCorrections > 0 }.count) / Double(events.count)
    result.initialOnlyCount =
      events.filter { $0.category == initialOnlyCategory }.count
    result.lockedCommitCount =
      events.filter { !($0.lockedSyllables ?? []).isEmpty }.count
    result.totalLockedSyllables =
      events.reduce(0) { $0 + ($1.lockedSyllables?.count ?? 0) }
    result.totalCompositionBackspaces =
      events.reduce(0) { $0 + ($1.compositionBackspaceCount ?? 0) }
    result.retypedInCompositionCount =
      events.filter { $0.retypedInComposition == true }.count
    result.retypedAfterCorrectionCount =
      events.filter { $0.retypedAfterCorrection == true }.count
    result.predictionShownCount = events.filter { $0.predictionShown }.count
    result.predictionHitCount = events.filter { $0.predictionHit }.count
    if result.predictionShownCount > 0 {
      result.predictionHitRate =
        Double(result.predictionHitCount) / Double(result.predictionShownCount)
    }
    return result
  }

  /// 高频低排名词 Top: 同 (词, 码) 选中 >= minCount 次且
  /// 平均名次 > 1, 按次数倒序 (同次按平均名次倒序)。
  public static func topLowRankWords(
    in events: [InputStatisticsEvent], limit: Int = 20, minCount: Int = 2
  ) -> [InputStatisticsLowRankWord] {
    struct Draft {
      var word: String
      var code: String
      var pinyin: String?
      var count = 0
      var rankSum = 0
      var worstRank = 0
    }
    var drafts: [String: Draft] = [:]
    for event in events where isRankedSource(event.source) {
      guard let rank = event.rank else { continue }
      let key = "\(event.word)|\(event.code)"
      var draft = drafts[key] ?? Draft(word: event.word, code: event.code, pinyin: event.pinyin)
      if draft.pinyin == nil { draft.pinyin = event.pinyin }
      draft.count += 1
      draft.rankSum += rank
      draft.worstRank = max(draft.worstRank, rank)
      drafts[key] = draft
    }
    return drafts.values
      .filter { $0.count >= minCount && Double($0.rankSum) / Double($0.count) > 1 }
      .map {
        InputStatisticsLowRankWord(
          word: $0.word, code: $0.code, pinyin: $0.pinyin, count: $0.count,
          averageRank: Double($0.rankSum) / Double($0.count), worstRank: $0.worstRank)
      }
      .sorted {
        $0.count != $1.count ? $0.count > $1.count : $0.averageRank > $1.averageRank
      }
      .prefix(limit)
      .map { $0 }
  }

  // MARK: - 导出

  /// 导出 JSON 里的抑制词一条 (suppressedWords)。
  /// mode: "hidden" 删除隐藏 / "demoted" 降权沉底 /
  /// "permanent" 长按忘记记忆的永久抑制。
  public struct SuppressedWord: Codable, Equatable {
    public var word: String
    /// 原始输入码 (九宫格数字串 / 26 键字母串)。
    public var code: String
    public var mode: String

    public init(word: String, code: String, mode: String) {
      self.word = word
      self.code = code
      self.mode = mode
    }
  }

  /// 当前抑制列表 (导出用): 直接映射 suppressedCandidates,
  /// permanent 忘记条目同表存储、mode="permanent" 自然并入,
  /// 无需另行合并去重 (同归一化码+词在表内唯一; 个人词库
  /// 降权/删除双码各一条的既有口径不变)。
  public static func currentSuppressedWords() -> [SuppressedWord] {
    UserDefaults.hamster.suppressedCandidates.map {
      SuppressedWord(word: $0.text, code: $0.code, mode: $0.mode.rawValue)
    }
  }

  private struct ExportFile: Codable {
    var schemaVersion: Int
    var exportedAt: String
    var rankBasis: String
    var eventCount: Int
    var events: [ExportEvent]
    var suppressedWords: [SuppressedWord]
    var flaggedCount: Int
    var flaggedCandidates: [ExportFlaggedCandidate]
    /// 打字卡顿诊断聚合 (schemaVersion 4 起, 见
    /// TypingDiagnostics): 按键延迟分段/帧卡顿/触摸丢失。
    var typingDiagnostics: TypingDiagnosticsSummary?
    /// shownCandidates 口径声明 (schemaVersion 5 起):
    /// 未选候选不是负样本, 评测侧不得当负例。
    var shownCandidatesBasis: String?
    /// 剪贴板复制气泡忽略列表当前条数 (schemaVersion 5 起,
    /// 263 复制气泡复活修复的证据字段: 满 20 条即旧截断
    /// 失效点)。只记条数, 不记内容/哈希。
    var clipboardDismissedCount: Int?
    /// 导出当刻的 build 版 (schemaVersion 6 起, 279);
    /// 与事件 buildVersion 分开: 旧事件不会因为在新版
    /// 导出就变成新版数据。
    var exportedByBuildVersion: String?
    /// 按 buildVersion 分段计数 (schemaVersion 6 起);
    /// nil 段 = 279 前旧数据。增量分析先切段再比。
    var buildSegments: [BuildSegment]?
  }

  private struct ExportFlaggedCandidate: Codable {
    var id: String
    var timestamp: String
    var day: String
    var code: String
    var candidates: [String]
    var layout: String
    var previousWord: String?
    var chosenWord: String?
    var chosenRank: Int?
    var outcome: String
    var resolvedAt: String?
    var category: String?
    var buildVersion: String?
  }

  private struct ExportEvent: Codable {
    var id: String
    var timestamp: String
    var day: String
    var code: String
    var pinyin: String?
    var word: String
    var rank: Int?
    var pageFlips: Int
    var backspaceCorrections: Int
    var predictionShown: Bool
    var predictionHit: Bool
    var layout: String
    var source: String
    var category: String?
    var shownCandidates: [String]?
    var selectedCandidate: String?
    var compositionBackspaceCount: Int?
    var retypedInComposition: Bool?
    var retypedAfterCorrection: Bool?
    var lockedSyllables: [String]?
    var buildVersion: String?
  }

  /// 导出 JSON: 带 schemaVersion 与名次口径说明, 时间 ISO8601,
  /// day 为上屏当天本地日期 (按天分桶), suppressedWords 为
  /// 当前抑制列表 (含 permanent 忘记条目), flaggedCandidates
  /// 为坏候选标记快照 (schemaVersion 2 起; chosenRank 口径
  /// 见 FlaggedCandidate); category (initial-only 首音节
  /// 只读声母) schemaVersion 3 起, 事件与标记都有;
  /// typingDiagnostics (打字卡顿诊断聚合, 见
  /// TypingDiagnostics) schemaVersion 4 起, 缺省自动读
  /// 键盘侧聚合文件, 无数据为 null。schemaVersion 5 起
  /// (263) 事件带 shownCandidates/selectedCandidate/
  /// compositionBackspaceCount/retypedInComposition/
  /// retypedAfterCorrection/lockedSyllables (口径见文件头,
  /// 未选不标负), 顶层带 shownCandidatesBasis 声明与
  /// clipboardDismissedCount。schemaVersion 6 起 (279)
  /// 事件/标记带 buildVersion (记录当刻版, 旧数据 null),
  /// 顶层带 exportedByBuildVersion (导出当刻版) 与
  /// buildSegments 分段计数 (nil 段 = 279 前混合旧数据);
  /// typingDiagnostics 带 buildVersion + previousBuilds
  /// 分段 (见 TypingDiagnostics)。新字段全可选: 旧事件
  /// 导出为 null, 旧解析器忽略未知字段即可读 v6 文件。
  public static func exportJSON(
    events: [InputStatisticsEvent],
    suppressedWords: [SuppressedWord] = currentSuppressedWords(),
    flaggedCandidates: [FlaggedCandidate] = [],
    typingDiagnostics: TypingDiagnosticsSummary? = TypingDiagnostics.loadSummary(),
    clipboardDismissedCount: Int =
      UserDefaults.hamster.clipboardChipDismissedHashes.count,
    exportedByBuildVersion: String? = currentBuildVersion,
    exportedAt: Date = Date()
  ) -> Data? {
    let iso = ISO8601DateFormatter()
    let file = ExportFile(
      schemaVersion: 6,
      exportedAt: iso.string(from: exportedAt),
      rankBasis: "1-based display rank; 1 = first candidate",
      eventCount: events.count,
      events: events.map {
        ExportEvent(
          id: $0.id, timestamp: iso.string(from: $0.timestamp), day: $0.day,
          code: $0.code, pinyin: $0.pinyin, word: $0.word, rank: $0.rank,
          pageFlips: $0.pageFlips, backspaceCorrections: $0.backspaceCorrections,
          predictionShown: $0.predictionShown, predictionHit: $0.predictionHit,
          layout: $0.layout, source: $0.source, category: $0.category,
          shownCandidates: $0.shownCandidates,
          selectedCandidate: $0.selectedCandidate,
          compositionBackspaceCount: $0.compositionBackspaceCount,
          retypedInComposition: $0.retypedInComposition,
          retypedAfterCorrection: $0.retypedAfterCorrection,
          lockedSyllables: $0.lockedSyllables,
          buildVersion: $0.buildVersion)
      },
      suppressedWords: suppressedWords,
      flaggedCount: flaggedCandidates.count,
      flaggedCandidates: flaggedCandidates.map {
        ExportFlaggedCandidate(
          id: $0.id, timestamp: iso.string(from: $0.timestamp), day: $0.day,
          code: $0.code, candidates: $0.candidates, layout: $0.layout,
          previousWord: $0.previousWord, chosenWord: $0.chosenWord,
          chosenRank: $0.chosenRank, outcome: $0.outcome,
          resolvedAt: $0.resolvedAt.map { iso.string(from: $0) }, category: $0.category,
          buildVersion: $0.buildVersion)
      },
      typingDiagnostics: typingDiagnostics,
      shownCandidatesBasis:
        "shownCandidates is the top-10 display snapshot at selection; "
        + "unselected candidates are NOT negative labels",
      clipboardDismissedCount: clipboardDismissedCount,
      exportedByBuildVersion: exportedByBuildVersion,
      buildSegments: buildSegments(
        events: events, flaggedCandidates: flaggedCandidates))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    // 导出不能静默失败 (用户反馈统计没法发): 诊断聚合里
    // 若混进 NaN/Inf (文件损坏/旧版本写入), 整份 encode
    // 会抛错、旧实现 try? 吞掉后点导出毫无反应。先全量,
    // 失败就去掉 typingDiagnostics 再编, 还失败编最小
    // 空壳——无论如何产出一份可发的文件。
    if let data = try? encoder.encode(file) { return data }
    var withoutDiagnostics = file
    withoutDiagnostics.typingDiagnostics = nil
    if let data = try? encoder.encode(withoutDiagnostics) {
      Logger.statistics.error(
        "input statistics export: diagnostics dropped, encode failed with them")
      return data
    }
    Logger.statistics.error("input statistics export: full encode failed")
    let minimal = ExportFile(
      schemaVersion: 6, exportedAt: file.exportedAt,
      rankBasis: file.rankBasis, eventCount: 0, events: [],
      suppressedWords: [], flaggedCount: 0, flaggedCandidates: [],
      typingDiagnostics: nil,
      shownCandidatesBasis: file.shownCandidatesBasis,
      clipboardDismissedCount: file.clipboardDismissedCount,
      exportedByBuildVersion: file.exportedByBuildVersion,
      buildSegments: [])
    return try? encoder.encode(minimal)
  }

  /// 导出 CSV: 第一节一行一事件, 列与 JSON 一致 (263/279
  /// 新列追加在节尾, 旧列序不变, buildVersion 为两节末列;
  /// shownCandidates/lockedSyllables
  /// 以 "|" 连接保序); 空行后
  /// 第二节 flaggedCandidates 一行一标记 (candidates 以
  /// "|" 连接保序), 与 JSON 同名字段。两节各有表头,
  /// 按节拆开即可分别读表。
  public static func exportCSV(
    events: [InputStatisticsEvent],
    flaggedCandidates: [FlaggedCandidate] = []
  ) -> String {
    let iso = ISO8601DateFormatter()
    var lines = [
      "id,timestamp,day,code,pinyin,word,rank,pageFlips,backspaceCorrections,predictionShown,predictionHit,layout,source,category,shownCandidates,selectedCandidate,compositionBackspaceCount,retypedInComposition,retypedAfterCorrection,lockedSyllables,buildVersion",
    ]
    for event in events {
      // 264: 逐个 append 并显式 [String], 不写 20 元素混合
      // 数组字面量——263 CI 在此 type-check 超时
      // (InputStatisticsStore.swift:689)。列序/取值不变。
      var fields: [String] = []
      fields.reserveCapacity(21)
      fields.append(event.id)
      fields.append(iso.string(from: event.timestamp))
      fields.append(event.day)
      fields.append(event.code)
      fields.append(event.pinyin ?? "")
      fields.append(event.word)
      fields.append(event.rank.map { String($0) } ?? "")
      fields.append(String(event.pageFlips))
      fields.append(String(event.backspaceCorrections))
      fields.append(event.predictionShown ? "true" : "false")
      fields.append(event.predictionHit ? "true" : "false")
      fields.append(event.layout)
      fields.append(event.source)
      fields.append(event.category ?? "")
      fields.append((event.shownCandidates ?? []).joined(separator: "|"))
      fields.append(event.selectedCandidate ?? "")
      fields.append(event.compositionBackspaceCount.map { String($0) } ?? "")
      fields.append(event.retypedInComposition.map { $0 ? "true" : "false" } ?? "")
      fields.append(event.retypedAfterCorrection.map { $0 ? "true" : "false" } ?? "")
      fields.append((event.lockedSyllables ?? []).joined(separator: "|"))
      fields.append(event.buildVersion ?? "")
      lines.append(fields.map(csvEscaped).joined(separator: ","))
    }
    lines.append("")
    lines.append("flaggedCandidates")
    lines.append(
      "id,timestamp,day,code,layout,previousWord,candidates,chosenWord,chosenRank,outcome,resolvedAt,category,buildVersion")
    for flagged in flaggedCandidates {
      let fields: [String] = [
        flagged.id,
        iso.string(from: flagged.timestamp),
        flagged.day,
        flagged.code,
        flagged.layout,
        flagged.previousWord ?? "",
        flagged.candidates.joined(separator: "|"),
        flagged.chosenWord ?? "",
        flagged.chosenRank.map(String.init) ?? "",
        flagged.outcome,
        flagged.resolvedAt.map { iso.string(from: $0) } ?? "",
        flagged.category ?? "",
        flagged.buildVersion ?? "",
      ]
      lines.append(fields.map(csvEscaped).joined(separator: ","))
    }
    return lines.joined(separator: "\n") + "\n"
  }

  static func csvEscaped(_ field: String) -> String {
    guard field.contains(",") || field.contains("\"") || field.contains("\n") else {
      return field
    }
    return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }

  // MARK: - 文件行格式 (JSON Lines, correction 折叠)

  private struct StoredLine: Codable {
    var recordType: String
    var event: InputStatisticsEvent?
    var targetId: String?
    var at: Date?
    /// flag 行的快照 (旧文件无此字段, 解码为 nil)。
    var flagged: FlaggedCandidate? = nil
    /// flagResolution 行的选中词/名次/是否取消。
    var chosenWord: String? = nil
    var chosenRank: Int? = nil
    var cancelled: Bool? = nil
  }

  /// 解析 JSONL 文本: commit 行成事件, correction 行折叠进
  /// 目标事件的 backspaceCorrections; 坏行跳过 (一行坏不毁全表)。
  /// 只留最近 maxEvents 条。
  static func parseLines(_ content: String) -> [InputStatisticsEvent] {
    parseAllLines(content).events
  }

  /// 同 parseLines, 一并解析坏候选标记: flag 行成快照,
  /// flagResolution 行折叠定稿 (目标不存在的孤儿定稿行
  /// 跳过, 如清空后键盘补写的定稿); 只留最近
  /// maxFlaggedCandidates 条标记。
  static func parseAllLines(
    _ content: String
  ) -> (events: [InputStatisticsEvent], flaggedCandidates: [FlaggedCandidate]) {
    let decoder = JSONDecoder()
    var events: [InputStatisticsEvent] = []
    var indexById: [String: Int] = [:]
    var flaggedCandidates: [FlaggedCandidate] = []
    var flaggedIndexById: [String: Int] = [:]
    for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
      guard let data = line.data(using: .utf8),
            let stored = try? decoder.decode(StoredLine.self, from: data) else { continue }
      switch stored.recordType {
      case "commit":
        guard let event = stored.event else { continue }
        indexById[event.id] = events.count
        events.append(event)
      case "correction":
        guard let targetId = stored.targetId, let index = indexById[targetId] else { continue }
        events[index].backspaceCorrections += 1
      case "flag":
        guard let flagged = stored.flagged else { continue }
        flaggedIndexById[flagged.id] = flaggedCandidates.count
        flaggedCandidates.append(flagged)
      case "flagResolution":
        guard let targetId = stored.targetId,
              let index = flaggedIndexById[targetId] else { continue }
        if stored.cancelled == true {
          flaggedCandidates[index].outcome = "cancelled"
          flaggedCandidates[index].chosenWord = nil
          flaggedCandidates[index].chosenRank = nil
        } else {
          flaggedCandidates[index].outcome = "committed"
          flaggedCandidates[index].chosenWord = stored.chosenWord
          flaggedCandidates[index].chosenRank = stored.chosenRank
        }
        flaggedCandidates[index].resolvedAt = stored.at
      default:
        continue
      }
    }
    if events.count > maxEvents {
      events = Array(events.suffix(maxEvents))
    }
    if flaggedCandidates.count > maxFlaggedCandidates {
      flaggedCandidates = Array(flaggedCandidates.suffix(maxFlaggedCandidates))
    }
    return (events, flaggedCandidates)
  }

  private static func encodeLine(_ stored: StoredLine) -> Data? {
    guard var data = try? JSONEncoder().encode(stored) else { return nil }
    data.append(0x0A)
    return data
  }

  // MARK: - 写入 (后台队列合并落盘)

  private static let queue = DispatchQueue(label: "qizi.input-statistics", qos: .utility)
  /// 以下状态只在 queue 上访问。
  private static var pendingLines: [Data] = []
  private static var pendingFlushWorkItem: DispatchWorkItem?
  private static var knownClearEpoch: Int?
  /// 本进程已追加的标记行数 (只在 queue 上访问): 每满
  /// 50 行触发一次压缩, 把标记数压回上限内——统计关时
  /// 文件涨不到大小阈值, 只靠大小阈值标记会无限追加。
  private static var flagLinesAppended = 0

  /// 记一条上屏事件。开关关时直接丢弃; 主线程只做一次
  /// UserDefaults 读 + 入队, JSON 编码与 IO 都在后台队列
  /// (旧实现 encodeLine 在主线程每段选词跑一次)。
  public static func record(_ event: InputStatisticsEvent) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    guard UserDefaults.hamster.inputStatisticsEnabled else { return }
    enqueue(StoredLine(recordType: "commit", event: event, targetId: nil, at: nil))
  }

  /// 记一次上屏后退格纠错 (折叠进目标事件, 见文件头)。
  public static func recordBackspaceCorrection(eventId: String) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    guard UserDefaults.hamster.inputStatisticsEnabled else { return }
    enqueue(StoredLine(recordType: "correction", event: nil, targetId: eventId, at: Date()))
  }

  /// 记一条坏候选标记快照 (outcome=pending, 定稿另追加)。
  /// 用户显式动作, 不受输入统计开关控制 (见文件头)。
  public static func recordFlaggedCandidate(_ flagged: FlaggedCandidate) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    enqueue(
      StoredLine(recordType: "flag", event: nil, targetId: nil, at: nil, flagged: flagged),
      isFlagLine: true)
  }

  /// 标记定稿: 从这次组字选了词 (chosenWord/chosenRank)
  /// 或取消组字 (cancelled=true, chosen 置空)。同样不受
  /// 统计开关控制; 目标快照已被清空时定稿行成孤儿,
  /// 解析时跳过。
  public static func resolveFlaggedCandidate(
    id: String, chosenWord: String?, chosenRank: Int?, cancelled: Bool
  ) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    enqueue(
      StoredLine(
        recordType: "flagResolution", event: nil, targetId: id, at: Date(),
        chosenWord: cancelled ? nil : chosenWord,
        chosenRank: cancelled ? nil : chosenRank,
        cancelled: cancelled),
      isFlagLine: true)
  }

  private static func enqueue(_ stored: StoredLine, isFlagLine: Bool = false) {
    queue.async {
      dropPendingIfCleared()
      // 编码在队列上做, 主线程不碰 JSONEncoder。
      guard let line = encodeLine(stored) else { return }
      if isFlagLine { flagLinesAppended += 1 }
      pendingLines.append(line)
      // 标记行入队即刷 (快照当刻落盘的承诺, 见文件头);
      // 普通事件攒批: 满批或 flushDelay 到期先到者刷。
      if isFlagLine || pendingLines.count >= flushBatchSize {
        flushPending()
      } else {
        scheduleFlush()
      }
    }
  }

  private static func scheduleFlush() {
    guard pendingFlushWorkItem == nil else { return }
    let workItem = DispatchWorkItem { flushPending() }
    pendingFlushWorkItem = workItem
    queue.asyncAfter(deadline: .now() + flushDelay, execute: workItem)
  }

  /// 主 App 清空过 (代次变化) 时丢弃未刷的旧事件。
  /// 只在 queue 上调。
  private static func dropPendingIfCleared() {
    let epoch = UserDefaults.hamster.inputStatisticsClearEpoch
    if let known = knownClearEpoch, known != epoch {
      pendingLines.removeAll()
      pendingFlushWorkItem?.cancel()
      pendingFlushWorkItem = nil
    }
    knownClearEpoch = epoch
  }

  /// 追加落盘。只在 queue 上调。
  private static func flushPending() {
    pendingFlushWorkItem?.cancel()
    pendingFlushWorkItem = nil
    dropPendingIfCleared()
    guard !pendingLines.isEmpty else { return }
    let lines = pendingLines
    pendingLines.removeAll()
    guard let url = fileURL else {
      Logger.statistics.error("input statistics: app group container unreachable")
      return
    }
    do {
      if !FileManager.default.fileExists(atPath: url.path) {
        try Data().write(to: url)
      }
      let handle = try FileHandle(forWritingTo: url)
      defer { try? handle.close() }
      _ = try handle.seekToEnd()
      for line in lines {
        try handle.write(contentsOf: line)
      }
    } catch {
      Logger.statistics.error("input statistics append failed: \(error.localizedDescription)")
      return
    }
    // 标记行攒满 50 只在文件已涨到 1MiB 时才强制压缩:
    // 小文件时标记数靠 load 截断即可, 不值得全量重写。
    let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    compactIfNeeded(
      at: url,
      force: flagLinesAppended > 0 && flagLinesAppended % 50 == 0
        && fileSize > 1024 * 1024)
  }

  /// 文件涨过阈值 (或标记行攒满 50) 时只留最近 maxEvents
  /// 条事件 + maxFlaggedCandidates 条标记重写 (correction/
  /// flagResolution 已折叠, 重写后全是 commit/flag 行,
  /// 标记行带折叠后的 outcome)。只在 queue 上调。
  private static func compactIfNeeded(at url: URL, force: Bool = false) {
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard force || size > compactionThresholdBytes else { return }
    let loaded = loadAll(from: url)
    var data = Data()
    for event in loaded.events {
      if let line = encodeLine(
        StoredLine(recordType: "commit", event: event, targetId: nil, at: nil)) {
        data.append(line)
      }
    }
    for flagged in loaded.flaggedCandidates {
      if let line = encodeLine(
        StoredLine(recordType: "flag", event: nil, targetId: nil, at: nil, flagged: flagged)) {
        data.append(line)
      }
    }
    do {
      try data.write(to: url, options: .atomic)
      Logger.statistics.info(
        "input statistics compacted to \(loaded.events.count) events, \(loaded.flaggedCandidates.count) flagged")
    } catch {
      Logger.statistics.error("input statistics compaction failed: \(error.localizedDescription)")
    }
  }

  // MARK: - 读取 / 清空

  private static func loadAll(
    from url: URL
  ) -> (events: [InputStatisticsEvent], flaggedCandidates: [FlaggedCandidate]) {
    guard let content = try? String(contentsOf: url, encoding: .utf8) else { return ([], []) }
    return parseAllLines(content)
  }

  /// 读全部事件 (最近 maxEvents 条, correction 已折叠)。
  /// 文件 IO, 调用方放后台队列; 键盘打字路径不读。
  public static func load() -> [InputStatisticsEvent] {
    loadAll().events
  }

  /// 读全部事件 + 坏候选标记 (标记最近
  /// maxFlaggedCandidates 条, 定稿已折叠)。同 load 口径。
  public static func loadAll(
  ) -> (events: [InputStatisticsEvent], flaggedCandidates: [FlaggedCandidate]) {
    // 本进程未刷的事件先刷掉, 统计页看到的是全的
    // (主 App 里通常为空, 键盘进程不调 load)。
    queue.sync { flushPending() }
    guard let url = fileURL else { return ([], []) }
    return loadAll(from: url)
  }

  /// 清空全部统计: 代次 +1 (键盘进程丢弃未刷旧事件) + 删文件。
  /// 打字诊断聚合一并清 (删文件 + 代次重置键盘侧内存聚合)。
  public static func clearAll() {
    UserDefaults.hamster.inputStatisticsClearEpoch += 1
    TypingDiagnostics.clearPersisted()
    queue.async {
      pendingLines.removeAll()
      pendingFlushWorkItem?.cancel()
      pendingFlushWorkItem = nil
      knownClearEpoch = UserDefaults.hamster.inputStatisticsClearEpoch
      if let url = fileURL {
        try? FileManager.default.removeItem(at: url)
      }
    }
  }
}
