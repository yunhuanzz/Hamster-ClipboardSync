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
//  - layout: "9" 九宫格 / "26" 全键盘 (按当前方案 t9 与否)。
//  - day: 上屏当天的本地日期 (yyyy-MM-dd), 导出按天分桶
//    用它, 不受事后改时区影响。
//
//  存储: App Group 容器根目录 input-statistics.jsonl
//  (不在 InputSchema 镜像同步目录内, 部署不会删它,
//  与 learned-words.json / context-freq.json 同款)。
//  JSON Lines 追加写: 键盘侧只把事件丢进后台串行队列
//  落盘 (主线程零 IO, 每键零开销, 只在上屏时记; 单条
//  追加只是几百字节, 不攒批——攒批的话键盘被挂起时
//  最近几条会迟迟不落盘, 切回主 App 看统计是旧的)。退格纠错是上屏之后才
//  发生的事, 以 correction 记录追加, 读取时折叠回目标
//  事件, 不回写改旧行。最多保留最近 20000 条上屏事件,
//  文件涨过阈值时在后台队列压缩重写。清空走代次
//  (inputStatisticsClearEpoch): 主 App 清空时 +1 并删文件,
//  键盘进程刷盘前发现代次变了就丢弃内存里未刷的旧事件,
//  防止已清数据被写回。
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
    source: String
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
  /// 最多保留的上屏事件数 (超出丢最旧的)。
  public static let maxEvents = 20_000
  /// 入队即刷盘 (见文件头: 不攒批); 队列忙时多条自然合并
  /// 成一次追加。flushDelay 是兜底路径, 正常走不到。
  static let flushBatchSize = 1
  static let flushDelay: TimeInterval = 4
  /// 文件超过这个大小时压缩 (只留最近 maxEvents 条)。
  static let compactionThresholdBytes = 5 * 1024 * 1024

  /// App Group 容器根目录下的事件文件 (JSON Lines)。
  public static var fileURL: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName)?
      .appendingPathComponent("input-statistics.jsonl")
  }

  // MARK: - 纯逻辑 (可测)

  public static func dayString(for date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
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
  /// mode: "hidden" 删除隐藏 / "demoted" 降权沉底 (现有
  /// 个人词库显示层抑制); 忘记记忆的永久抑制落地后以
  /// mode="permanent" 并入同一字段, 导出 schema 不用再变。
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

  /// 当前抑制列表 (导出用)。
  /// TODO(忘记记忆永久抑制): 永久抑制存储落地后, 把它的
  /// 条目以 mode="permanent" 合并进这里返回 (与现有
  /// suppressedCandidates 去重), 导出字段 suppressedWords
  /// 已就位, 调用方与 schema 都不用改。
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
  }

  /// 导出 JSON: 带 schemaVersion 与名次口径说明, 时间 ISO8601,
  /// day 为上屏当天本地日期 (按天分桶), suppressedWords 为
  /// 当前抑制列表 (见 currentSuppressedWords 的 TODO)。
  public static func exportJSON(
    events: [InputStatisticsEvent],
    suppressedWords: [SuppressedWord] = currentSuppressedWords(),
    exportedAt: Date = Date()
  ) -> Data? {
    let iso = ISO8601DateFormatter()
    let file = ExportFile(
      schemaVersion: 1,
      exportedAt: iso.string(from: exportedAt),
      rankBasis: "1-based display rank; 1 = first candidate",
      eventCount: events.count,
      events: events.map {
        ExportEvent(
          id: $0.id, timestamp: iso.string(from: $0.timestamp), day: $0.day,
          code: $0.code, pinyin: $0.pinyin, word: $0.word, rank: $0.rank,
          pageFlips: $0.pageFlips, backspaceCorrections: $0.backspaceCorrections,
          predictionShown: $0.predictionShown, predictionHit: $0.predictionHit,
          layout: $0.layout, source: $0.source)
      },
      suppressedWords: suppressedWords)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try? encoder.encode(file)
  }

  /// 导出 CSV: 一行一事件, 列与 JSON 一致。
  public static func exportCSV(events: [InputStatisticsEvent]) -> String {
    let iso = ISO8601DateFormatter()
    var lines = [
      "id,timestamp,day,code,pinyin,word,rank,pageFlips,backspaceCorrections,predictionShown,predictionHit,layout,source",
    ]
    for event in events {
      let fields = [
        event.id,
        iso.string(from: event.timestamp),
        event.day,
        event.code,
        event.pinyin ?? "",
        event.word,
        event.rank.map(String.init) ?? "",
        String(event.pageFlips),
        String(event.backspaceCorrections),
        event.predictionShown ? "true" : "false",
        event.predictionHit ? "true" : "false",
        event.layout,
        event.source,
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
  }

  /// 解析 JSONL 文本: commit 行成事件, correction 行折叠进
  /// 目标事件的 backspaceCorrections; 坏行跳过 (一行坏不毁全表)。
  /// 只留最近 maxEvents 条。
  static func parseLines(_ content: String) -> [InputStatisticsEvent] {
    let decoder = JSONDecoder()
    var events: [InputStatisticsEvent] = []
    var indexById: [String: Int] = [:]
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
      default:
        continue
      }
    }
    if events.count > maxEvents {
      events = Array(events.suffix(maxEvents))
    }
    return events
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

  /// 记一条上屏事件。开关关时直接丢弃; 主线程只做一次
  /// UserDefaults 读 + 入队, IO 在后台队列合并刷盘。
  public static func record(_ event: InputStatisticsEvent) {
    guard UserDefaults.hamster.inputStatisticsEnabled else { return }
    guard let line = encodeLine(StoredLine(recordType: "commit", event: event, targetId: nil, at: nil))
    else { return }
    enqueue(line)
  }

  /// 记一次上屏后退格纠错 (折叠进目标事件, 见文件头)。
  public static func recordBackspaceCorrection(eventId: String) {
    guard UserDefaults.hamster.inputStatisticsEnabled else { return }
    guard let line = encodeLine(
      StoredLine(recordType: "correction", event: nil, targetId: eventId, at: Date()))
    else { return }
    enqueue(line)
  }

  private static func enqueue(_ line: Data) {
    queue.async {
      dropPendingIfCleared()
      pendingLines.append(line)
      if pendingLines.count >= flushBatchSize {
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
    compactIfNeeded(at: url)
  }

  /// 文件涨过阈值时只留最近 maxEvents 条重写 (correction
  /// 已折叠, 重写后全是 commit 行)。只在 queue 上调。
  private static func compactIfNeeded(at url: URL) {
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard size > compactionThresholdBytes else { return }
    let events = loadEvents(from: url)
    var data = Data()
    for event in events {
      if let line = encodeLine(
        StoredLine(recordType: "commit", event: event, targetId: nil, at: nil)) {
        data.append(line)
      }
    }
    do {
      try data.write(to: url, options: .atomic)
      Logger.statistics.info("input statistics compacted to \(events.count) events")
    } catch {
      Logger.statistics.error("input statistics compaction failed: \(error.localizedDescription)")
    }
  }

  // MARK: - 读取 / 清空

  private static func loadEvents(from url: URL) -> [InputStatisticsEvent] {
    guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    return parseLines(content)
  }

  /// 读全部事件 (最近 maxEvents 条, correction 已折叠)。
  /// 文件 IO, 调用方放后台队列; 键盘打字路径不读。
  public static func load() -> [InputStatisticsEvent] {
    // 本进程未刷的事件先刷掉, 统计页看到的是全的
    // (主 App 里通常为空, 键盘进程不调 load)。
    queue.sync { flushPending() }
    guard let url = fileURL else { return [] }
    return loadEvents(from: url)
  }

  /// 清空全部统计: 代次 +1 (键盘进程丢弃未刷旧事件) + 删文件。
  public static func clearAll() {
    UserDefaults.hamster.inputStatisticsClearEpoch += 1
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
