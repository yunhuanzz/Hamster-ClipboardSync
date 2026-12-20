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

  // MARK: - 纯逻辑 (可测)

  /// 这次上屏该不该记: 有输入码、词含汉字、长度在词的量级。
  /// 英文/数字/标点直输不记 (不是拼音学习)。
  public static func shouldRecord(word: String, code: String) -> Bool {
    guard !code.isEmpty, !word.isEmpty, word.count <= maxWordLength else { return false }
    guard code.allSatisfy({ $0.isNumber || ($0.isASCII && $0.isLetter) }) else { return false }
    return word.containsChineseCharacters
  }

  /// 把一次上屏并进日志数组 (同词同码计数 +1, 拼音有则更新)。
  public static func recording(
    word: String, code: String, pinyin: String?, at date: Date,
    into entries: [LearnedWordJournalEntry]
  ) -> [LearnedWordJournalEntry] {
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
    guard let index = result.firstIndex(where: { $0.word == word && $0.code == code }) else {
      return result
    }
    result[index].count -= 1
    if result[index].count <= 0 {
      result.remove(at: index)
    }
    return result
  }

  // MARK: - 读写

  public static func load() -> [LearnedWordJournalEntry] {
    guard let url = fileURL, let data = try? Data(contentsOf: url),
          let entries = try? JSONDecoder().decode([LearnedWordJournalEntry].self, from: data)
    else { return [] }
    return entries
  }

  private static func save(_ entries: [LearnedWordJournalEntry]) {
    guard let url = fileURL,
          let data = try? JSONEncoder().encode(entries) else { return }
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      Logger.statistics.error("learned word journal save error: \(error.localizedDescription)")
    }
  }

  /// 键盘上屏时记一条。同步小文件读写 (千级条目 JSON),
  /// 与 ContextFreqStore 的落盘量级一致, 不卡打字。
  public static func record(word: String, code: String, pinyin: String?) {
    guard shouldRecord(word: word, code: code) else { return }
    lock.lock()
    let entries = recording(word: word, code: code, pinyin: pinyin, at: Date(), into: load())
    save(entries)
    lock.unlock()
    postDidChange()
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
    let after = before.filter { !($0.word == word && codes.contains($0.code)) }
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
