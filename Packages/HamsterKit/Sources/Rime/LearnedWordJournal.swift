//
//  LearnedWordJournal.swift
//  HamsterKit
//
//  栖字记忆词日志 (build-100 反馈 PART C 第 3 项)。
//
//  为什么需要它: 个人词库以前只读 Rime 同步导出的 userdb 文本
//  快照 (*.userdb.txt)。那条链太长——键盘在 App Group 写
//  LevelDB, 主 App 刷新时把 userdb 拷回沙盒、在沙盒起引擎
//  syncUserData 导出快照、再读快照解析——任何一环没对上
//  (方案没切对时九宫格根本没学到词、快照没导出、导出位置
//  与读取位置不一致), 页面就一直是 0, 手动刷新也救不回来。
//  而且快照里只有 librime 内部 tick, 换算不出「3 小时前」。
//
//  现在键盘每次上屏直接记一条日志 (词 + 原始输入码 + 候选
//  注释里的拼音 + 次数 + 真实时间), 主 App 读日志与快照
//  合并展示 (次数取两者较大, 时间用日志的)。日志只是展示层
//  镜像, 不参与候选排序——排序仍是 userdb 学习 + 显示层
//  置顶/抑制, 删日志不影响打字。
//
//  存储: App Group 容器根目录 learned-words.json (不在
//  InputSchema 镜像同步目录内, 部署不会把它当陈旧文件删掉,
//  与 context-freq.json 同款)。本地 only, 不上云。
//  写入后发 Darwin 通知, 主 App 记忆词页收到就自动刷新,
//  不需要手动刷新按钮。
//
//  build-109 反馈 (记忆词又 0 条) 补强:
//  - 记录入口不再只有「整段提交」一处: 分段选词由
//    RimeContext 在每次点选候选时逐段记 (见 selectCandidate),
//    整句提交 >8 字被拒时, 段词已经进日志, 页面不会是 0。
//  - 码/词先归一化再判: 26 键分隔符 (xi'an)、尾随标点
//    (你好。) 以前会让 shouldRecord 直接拒绝/记成脏词。
//  - 容器写失败不再静默: 落共享 UserDefaults 兜底 (主 App
//    读时与文件合并), 失败原因与最近上屏/写入时间记进
//    共享 defaults, 记忆词页脚诊断行直接可见, 不用猜是
//    键盘没调、被拒、还是容器不可达。
//

import Foundation
import os

/// 一条记忆词日志。
public struct LearnedWordJournalEntry: Codable, Equatable {
  /// 上屏的词。
  public var word: String
  /// 原始输入码: 九宫格数字串或 26 键字母串 (与 userdb 学习键一致)。
  public var code: String
  /// 空格分隔拼音 (候选注释里带的时候记下; 没有为 nil)。
  public var pinyin: String?
  /// 上屏次数 (已打 N 次)。
  public var count: Int
  /// 最近一次上屏时间。
  public var lastUsedAt: Date

  public init(word: String, code: String, pinyin: String?, count: Int, lastUsedAt: Date) {
    self.word = word
    self.code = code
    self.pinyin = pinyin
    self.count = count
    self.lastUsedAt = lastUsedAt
  }
}

public enum LearnedWordJournal {
  /// Darwin 通知名: 键盘写日志后发出, 主 App 记忆词页监听自动刷新。
  public static let didChangeNotificationName = "com.ihsiao.apps.Hamster.learnedWordsDidChange"

  /// 最多保留条数, 超出按 lastUsedAt 淘汰最旧的。
  static let maxEntries = 2000
  /// 只记词, 不记整句: 超过这个字数的上屏不进记忆词
  /// (整句学习仍在 userdb 里, 只是不在记忆词页逐条展示)。
  static let maxWordLength = 8

  /// App Group 容器根目录下的日志文件。
  public static var fileURL: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName)?
      .appendingPathComponent("learned-words.json")
  }

  private static let lock = NSLock()

  // 兜底存储与诊断的共享 defaults 键 (键盘写、主 App 读)。
  private static let fallbackDataKey = "com.ihsiao.apps.Hamster.learnedWordsJournalFallback"
  private static let fallbackDateKey = "com.ihsiao.apps.Hamster.learnedWordsJournalFallbackDate"
  private static let lastSeenKey = "com.ihsiao.apps.Hamster.learnedWordsJournalLastCommitSeen"
  private static let lastErrorKey = "com.ihsiao.apps.Hamster.learnedWordsJournalLastError"

  // MARK: - 纯逻辑 (可测)

  /// 归一化输入码: 只留 ASCII 字母/数字并小写。26 键分隔符
  /// (xi'an 的撇号)、方案带出的空格都不是码的一部分, 以前
  /// 带分隔符的码被 shouldRecord 整条拒绝。
  public static func normalizedCode(_ code: String) -> String {
    String(code.lowercased().filter { $0.isNumber || ($0.isASCII && $0.isLetter) })
  }

  /// 清洗上屏文字: 去首尾空白与尾随标点 (引擎把标点并进
  /// commit 时词面是「你好。」, 记忆词应记「你好」)。
  public static func cleanedWord(_ word: String) -> String {
    var result = word.trimmingCharacters(in: .whitespacesAndNewlines)
    let trailingPunctuation = CharacterSet(charactersIn: "，。！？；：、,.!?;:…·~～\"'”’）)】」")
    while let last = result.unicodeScalars.last, trailingPunctuation.contains(last) {
      result.removeLast()
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 这次上屏该不该记: 有输入码、词含汉字、长度在词的量级。
  /// 英文/数字/标点直输不记 (不是拼音学习)。判定走归一化后
  /// 的码/词, 与 recording 实际存的一致。
  public static func shouldRecord(word: String, code: String) -> Bool {
    let cleaned = cleanedWord(word)
    guard !normalizedCode(code).isEmpty, !cleaned.isEmpty,
          cleaned.count <= maxWordLength else { return false }
    return cleaned.containsChineseCharacters
  }

  /// 把一次上屏并进日志数组 (同词同码计数 +1, 拼音有则更新)。
  public static func recording(
    word: String, code: String, pinyin: String?, at date: Date,
    into entries: [LearnedWordJournalEntry]
  ) -> [LearnedWordJournalEntry] {
    let word = cleanedWord(word)
    let code = normalizedCode(code)
    var result = entries
    if let index = result.firstIndex(where: { $0.word == word && $0.code == code }) {
      result[index].count += 1
      result[index].lastUsedAt = date
      if let pinyin, !pinyin.isEmpty {
        result[index].pinyin = pinyin
      }
    } else {
      result.append(LearnedWordJournalEntry(
        word: word, code: code, pinyin: pinyin, count: 1, lastUsedAt: date))
    }
    if result.count > maxEntries {
      result.sort { $0.lastUsedAt > $1.lastUsedAt }
      result = Array(result.prefix(maxEntries))
    }
    return result
  }

  /// 撤销一次上屏 (退格删掉刚上屏的词时): 计数 -1, 到 0 整条删。
  public static func undoing(
    word: String, code: String,
    in entries: [LearnedWordJournalEntry]
  ) -> [LearnedWordJournalEntry] {
    var result = entries
    let word = cleanedWord(word)
    let code = normalizedCode(code)
    guard let index = result.firstIndex(where: { $0.word == word && $0.code == code }) else {
      return result
    }
    result[index].count -= 1
    if result[index].count <= 0 {
      result.remove(at: index)
    }
    return result
  }

  /// 合并两路日志 (容器文件 + defaults 兜底): 同 (词, 码)
  /// 次数/时间取较大, 拼音取有的一边。纯逻辑可测。
  public static func merging(
    _ lhs: [LearnedWordJournalEntry], _ rhs: [LearnedWordJournalEntry]
  ) -> [LearnedWordJournalEntry] {
    var byKey: [String: LearnedWordJournalEntry] = [:]
    for entry in lhs + rhs {
      let key = "\(entry.word)|\(entry.code)"
      guard var existing = byKey[key] else {
        byKey[key] = entry
        continue
      }
      existing.count = max(existing.count, entry.count)
      if entry.lastUsedAt > existing.lastUsedAt {
        existing.lastUsedAt = entry.lastUsedAt
        if let pinyin = entry.pinyin, !pinyin.isEmpty {
          existing.pinyin = pinyin
        }
      } else if existing.pinyin == nil {
        existing.pinyin = entry.pinyin
      }
      byKey[key] = existing
    }
    return Array(byKey.values)
  }

  // MARK: - 读写

  private static func loadFileEntries() -> [LearnedWordJournalEntry] {
    guard let url = fileURL, let data = try? Data(contentsOf: url) else { return [] }
    guard let entries = try? JSONDecoder().decode([LearnedWordJournalEntry].self, from: data) else {
      // 文件在但解不开: 以前 load 返回 [] 后下一次 save 就把
      // 旧日志整份盖掉。记下错误供诊断行显示, save 前会先
      // 把坏文件改名留底 (见 save)。
      Logger.statistics.error("learned word journal decode failed, keeping file for backup")
      return []
    }
    return entries
  }

  private static func loadFallbackEntries() -> [LearnedWordJournalEntry] {
    guard let data = UserDefaults.hamster.data(forKey: fallbackDataKey),
          let entries = try? JSONDecoder().decode([LearnedWordJournalEntry].self, from: data)
    else { return [] }
    return entries
  }

  public static func load() -> [LearnedWordJournalEntry] {
    merging(loadFileEntries(), loadFallbackEntries())
  }

  /// 落盘: 优先 App Group 容器文件; 容器不可达/写失败时落
  /// 共享 UserDefaults 兜底并记错误 (主 App load 时合并两路,
  /// 页面照样看得到)。文件写成功则清兜底, 免得已删条目从
  /// 兜底里复活。返回是否写进了容器文件。
  @discardableResult
  private static func save(_ entries: [LearnedWordJournalEntry]) -> Bool {
    guard let data = try? JSONEncoder().encode(entries) else { return false }
    if let url = fileURL {
      do {
        // 坏文件留底: 存在但解不开时先改名, 不直接覆盖。
        if let existing = try? Data(contentsOf: url), !existing.isEmpty,
           (try? JSONDecoder().decode([LearnedWordJournalEntry].self, from: existing)) == nil {
          let backup = url.deletingLastPathComponent()
            .appendingPathComponent("learned-words.corrupt-\(Int(Date().timeIntervalSince1970)).json")
          try? FileManager.default.moveItem(at: url, to: backup)
        }
        try data.write(to: url, options: .atomic)
        UserDefaults.hamster.removeObject(forKey: fallbackDataKey)
        UserDefaults.hamster.removeObject(forKey: fallbackDateKey)
        UserDefaults.hamster.removeObject(forKey: lastErrorKey)
        return true
      } catch {
        Logger.statistics.error("learned word journal save error: \(error.localizedDescription)")
        UserDefaults.hamster.set(error.localizedDescription, forKey: lastErrorKey)
      }
    } else {
      Logger.statistics.error("learned word journal: app group container unreachable")
      UserDefaults.hamster.set("App Group 容器不可达", forKey: lastErrorKey)
    }
    UserDefaults.hamster.set(data, forKey: fallbackDataKey)
    UserDefaults.hamster.set(Date().timeIntervalSince1970, forKey: fallbackDateKey)
    return false
  }

  /// 键盘上屏时记一条。同步小文件读写 (千级条目 JSON),
  /// 与 ContextFreqStore 的落盘量级一致, 不卡打字。
  /// 每次调用先打「最近上屏」诊断戳 (60 秒节流): 页面 0 条时
  /// 能分清是键盘根本没调到这里, 还是调了但被拒/写不进。
  public static func record(word: String, code: String, pinyin: String?) {
    noteCommitSeen()
    guard shouldRecord(word: word, code: code) else { return }
    lock.lock()
    let entries = recording(word: word, code: code, pinyin: pinyin, at: Date(), into: load())
    save(entries)
    lock.unlock()
    postDidChange()
  }

  private static func noteCommitSeen() {
    let now = Date().timeIntervalSince1970
    let last = UserDefaults.hamster.double(forKey: lastSeenKey)
    if now - last >= 60 {
      UserDefaults.hamster.set(now, forKey: lastSeenKey)
    }
  }

  // MARK: - 诊断 (记忆词页脚)

  public struct Diagnostics {
    /// 日志条目数 (文件 + 兜底合并后)。
    public let entryCount: Int
    /// 最近一次成功写入 (容器文件 mtime 与兜底写入取新)。
    public let lastWriteAt: Date?
    /// 键盘最近一次走到 record 的时间 (节流戳)。
    public let lastCommitSeenAt: Date?
    /// 本进程看 App Group 容器是否可达且可写。
    public let containerReachable: Bool
    /// 当前是否在靠 defaults 兜底 (容器写失败过)。
    public let usingFallback: Bool
    /// 最近一次写失败原因; 成功后清掉。
    public let lastError: String?
  }

  public static func diagnostics() -> Diagnostics {
    var lastWrite: Date?
    var reachable = false
    if let url = fileURL {
      let container = url.deletingLastPathComponent()
      reachable = FileManager.default.fileExists(atPath: container.path)
        && FileManager.default.isWritableFile(atPath: container.path)
      if let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate {
        lastWrite = modified
      }
    }
    let fallbackDate = UserDefaults.hamster.double(forKey: fallbackDateKey)
    if fallbackDate > 0 {
      lastWrite = max(lastWrite ?? .distantPast, Date(timeIntervalSince1970: fallbackDate))
    }
    let lastSeen = UserDefaults.hamster.double(forKey: lastSeenKey)
    return Diagnostics(
      entryCount: load().count,
      lastWriteAt: lastWrite,
      lastCommitSeenAt: lastSeen > 0 ? Date(timeIntervalSince1970: lastSeen) : nil,
      containerReachable: reachable,
      usingFallback: UserDefaults.hamster.data(forKey: fallbackDataKey) != nil,
      lastError: UserDefaults.hamster.string(forKey: lastErrorKey))
  }

  /// 退格撤销学习时同步撤销日志计数。
  public static func undo(word: String, code: String) {
    lock.lock()
    let before = load()
    let after = undoing(word: word, code: code, in: before)
    if after != before {
      save(after)
    }
    lock.unlock()
    if after != before {
      postDidChange()
    }
  }

  /// 删除记忆词时清掉它的日志条目 (按词 + 任一原始码匹配)。
  public static func remove(word: String, codes: [String]) {
    lock.lock()
    let before = load()
    let normalizedCodes = Set(codes.map { normalizedCode($0) })
    let after = before.filter { !($0.word == cleanedWord(word) && normalizedCodes.contains($0.code)) }
    if after.count != before.count {
      save(after)
    }
    lock.unlock()
    if after.count != before.count {
      postDidChange()
    }
  }

  private static func postDidChange() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(didChangeNotificationName as CFString),
      nil, nil, true)
  }
}
