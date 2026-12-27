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
//  不跟手复查 (build-12x): record/undo/remove 以前全在主线程
//  同步做「读整文件+解码+兜底解码+合并, save 再读整文件+
//  解码查坏+全量编码+原子写整文件」——上限 2000 条约
//  250KB, 每段选词/每次上屏都来一遍, 是上屏瞬间卡顿的
//  头号嫌疑。现在全部丢后台串行队列: 内存缓存条目 (不再
//  每记一条重读重解), 落盘 0.2 秒攒批合并 (快速分段选词
//  多段只写一次), 主线程零 IO。跨进程一致性靠文件戳
//  (mtime+size+兜底戳): 主 App 删词改了文件, 键盘队列下
//  一次操作前发现戳变了就重读, 不会用旧缓存把删掉的词
//  写回去。load() 走队列同步取缓存 (先排队等未落盘的
//  修改应用完), 主 App 读到的仍是最新合并结果。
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

  /// 全部读写串行队列 (见文件头不跟手复查)。以下缓存状态
  /// 只在 queue 上访问。
  private static let queue = DispatchQueue(label: "qizi.learned-words", qos: .utility)
  /// 落盘专用串行队列: 全量 JSON 编码+原子写 (2000 条
  /// 约 190KB) 不再占状态队列, load() 的 queue.sync
  /// (打字路径 learnedExemptWords 刷新) 不会排在一次
  /// 编码/写盘后面阻塞主线程。状态队列只做内存合并。
  private static let saveQueue = DispatchQueue(label: "qizi.learned-words.save", qos: .utility)
  private static var cachedEntries: [LearnedWordJournalEntry]?
  /// 262 诊断采样用: 队列上更新的条数镜像, 读方不走
  /// queue.sync (打字路径零阻塞; Int 读写竞态无害)。
  public private(set) static var cachedCount: Int = 0
  /// 缓存对应的文件戳: (mtime, size, 兜底写入戳)。戳变 =
  /// 另一进程改过, 重读; 自己写完更新戳, 不误判。
  private static var cachedStamp: (modified: Date?, size: Int, fallbackDate: Double)?
  /// 已排了攒批保存 (窗口内不重复排)。
  private static var saveScheduled = false
  /// 缓存有未落盘修改 (flush 后攒批定时器再触发时靠它空转)。
  private static var hasUnsavedChanges = false
  /// 落盘攒批窗口: 快速分段选词多段合并成一次全量写。
  private static let saveCoalesceDelay: TimeInterval = 0.2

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
      // 淘汰保留高频+近期: 纯 lastUsed 会把打过几十次
      // 但一阵没用的词挤掉, 留一堆一次性的新词。保留分
      // = 最近使用时刻 + 高频奖励 (次数每翻倍约值 14 天),
      // 只淘汰低频且久未用的; 不删高频学习。
      func retention(_ entry: LearnedWordJournalEntry) -> Double {
        entry.lastUsedAt.timeIntervalSince1970
          + 14 * 86400 * log2(Double(max(entry.count, 1)))
      }
      result.sort { retention($0) > retention($1) }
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

  /// 当前文件戳 (只在 queue 上调): stat 一次, 比整文件
  /// 读+解码便宜几个数量级。
  private static func currentStamp() -> (modified: Date?, size: Int, fallbackDate: Double) {
    var modified: Date?
    var size = 0
    if let url = fileURL,
       let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) {
      modified = values.contentModificationDate
      size = values.fileSize ?? 0
    }
    return (modified, size, UserDefaults.hamster.double(forKey: fallbackDateKey))
  }

  /// 缓存保鲜 (只在 queue 上调): 首次或文件戳变了 (另一
  /// 进程改过) 才整文件重读合并; 戳没变直接用缓存。
  /// 有未落盘修改时缓存比文件新, 不能被重读盖掉——此时
  /// 戳变化只可能是自己上次落盘或外部写入与未落盘修改
  /// 撞车, 保本地修改优先 (外部删词会在下一次落盘后
  /// 由戳对齐, 最坏一条已删词多活一轮, 与旧实现竞态
  /// 窗口同量级)。
  private static func refreshCacheLocked() {
    let stamp = currentStamp()
    if cachedEntries != nil, hasUnsavedChanges {
      return
    }
    if cachedEntries != nil,
       let cached = cachedStamp,
       cached.modified == stamp.modified, cached.size == stamp.size,
       cached.fallbackDate == stamp.fallbackDate {
      return
    }
    cachedEntries = merging(loadFileEntries(), loadFallbackEntries())
    cachedCount = cachedEntries?.count ?? 0
    cachedStamp = stamp
    applySeedIfNeededLocked()
  }

  /// 个人种子记忆合并 (2026-12-24 记忆跨版本重置审计):
  /// 记忆只存 App Group 容器文件+共享 defaults, LiveContainer
  /// 重装/换签名容器即清空, 代码里没有任何恢复源——这是
  /// 「下一版记忆重置」的根因。种子 (用户统计提取的选词)
  /// 在标记缺失或日志为空时合并一次并落盘; 标记在且日志
  /// 非空时不合并, 用户删掉的词不复活。次数取 max 幂等。
  private static let seedAppliedKey =
    "com.ihsiao.apps.Hamster.qiziSeedMemoryAppliedV6"
  private static func applySeedIfNeededLocked() {
    let applied = UserDefaults.hamster.bool(forKey: seedAppliedKey)
    let current = cachedEntries ?? []
    guard !applied || current.isEmpty else { return }
    let seed = QiziSeedMemory.learned.map {
      LearnedWordJournalEntry(
        word: $0.word, code: $0.code, pinyin: $0.pinyin,
        count: $0.count, lastUsedAt: Date(timeIntervalSince1970: 1766534400))
    }
    let merged = merging(current, seed)
    UserDefaults.hamster.set(true, forKey: seedAppliedKey)
    if merged.count != current.count
      || zip(merged, current).contains(where: { $0.count != $1.count }) {
      cachedEntries = merged
      scheduleSaveLocked()
    }
  }

  /// 读全部条目 (文件 + 兜底合并)。走队列同步: 排在未
  /// 落盘修改之后执行, 读到的含刚记的词; 调用方是主 App
  /// 页面/诊断, 不在打字路径上。
  public static func load() -> [LearnedWordJournalEntry] {
    queue.sync {
      refreshCacheLocked()
      return cachedEntries ?? []
    }
  }

  /// 落盘: 优先 App Group 容器文件; 容器不可达/写失败时落
  /// 共享 UserDefaults 兜底并记错误 (主 App load 时合并两路,
  /// 页面照样看得到)。文件写成功则清兜底, 免得已删条目从
  /// 兜底里复活。返回是否写进了容器文件。只在 queue 上调。
  /// checkCorrupt: 文件自上次读/写后被外部改过时才重读查坏
  /// (旧实现每次 save 都整文件读+解码一遍查坏, 纯浪费)。
  @discardableResult
  private static func save(_ entries: [LearnedWordJournalEntry], checkCorrupt: Bool) -> Bool {
    guard let data = try? JSONEncoder().encode(entries) else { return false }
    if let url = fileURL {
      do {
        // 坏文件留底: 存在但解不开时先改名, 不直接覆盖。
        if checkCorrupt,
           let existing = try? Data(contentsOf: url), !existing.isEmpty,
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

  /// 排一次攒批落盘 (只在 queue 上调): 窗口内多次修改
  /// 只写一次, 写的是最新缓存; 写完发 Darwin 通知刷主 App。
  private static func scheduleSaveLocked() {
    hasUnsavedChanges = true
    guard !saveScheduled else { return }
    saveScheduled = true
    queue.asyncAfter(deadline: .now() + saveCoalesceDelay) {
      performSaveLocked()
    }
  }

  private static func performSaveLocked(sync: Bool = false) {
    saveScheduled = false
    guard hasUnsavedChanges, let entries = cachedEntries else { return }
    hasUnsavedChanges = false
    // 文件在缓存之后被外部改过 (戳对不上) 才查坏留底。
    let stamp = currentStamp()
    let externallyChanged = cachedStamp.map {
      $0.modified != stamp.modified || $0.size != stamp.size
    } ?? true
    // 编码+写盘移 saveQueue (串行保序); 写完回状态队列
    // 对齐文件戳并发通知。期间新 record 已置
    // hasUnsavedChanges, refreshCacheLocked 不会用旧文件
    // 盖新缓存 (见该函数), 后续攒批保存排在本次之后。
    let work = {
      save(entries, checkCorrupt: externallyChanged)
      queue.async {
        cachedStamp = currentStamp()
        postDidChange()
      }
    }
    if sync {
      saveQueue.sync(execute: work)
    } else {
      saveQueue.async(execute: work)
    }
  }

  /// 立刻刷掉未落盘修改 (键盘收起/进程将挂起时可调;
  /// 不调也只是晚 saveCoalesceDelay 秒落盘)。
  public static func flushPendingWrites() {
    queue.sync {
      if hasUnsavedChanges { performSaveLocked(sync: true) }
    }
  }

  /// 键盘上屏时记一条。主线程只入队 (见文件头不跟手复查);
  /// 诊断戳与 shouldRecord 判定也在队列上, 语义不变:
  /// 每次调用先打「最近上屏」诊断戳 (60 秒节流), 页面 0 条
  /// 时能分清是键盘根本没调到这里, 还是调了但被拒/写不进。
  public static func record(word: String, code: String, pinyin: String?) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    let at = Date()
    queue.async {
      noteCommitSeen()
      guard shouldRecord(word: word, code: code) else { return }
      refreshCacheLocked()
      cachedEntries = recording(
        word: word, code: code, pinyin: pinyin, at: at, into: cachedEntries ?? [])
      scheduleSaveLocked()
    }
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

  /// 退格撤销学习时撤销日志计数 (队列上做, 与 record 同序:
  /// 刚记的词立刻退格撤销, 队列串行保证先记后撤)。
  public static func undo(word: String, code: String) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    queue.async {
      refreshCacheLocked()
      let before = cachedEntries ?? []
      let after = undoing(word: word, code: code, in: before)
      guard after != before else { return }
      cachedEntries = after
      scheduleSaveLocked()
    }
  }

  /// 删除记忆词时清掉它的日志条目 (按词 + 任一原始码匹配)。
  /// 队列上做; 主 App 删完立刻 load() 会排在删除之后,
  /// 读到的已不含该词。
  public static func remove(word: String, codes: [String]) {
    queue.async {
      refreshCacheLocked()
      let before = cachedEntries ?? []
      let normalizedCodes = Set(codes.map { normalizedCode($0) })
      let after = before.filter { !($0.word == cleanedWord(word) && normalizedCodes.contains($0.code)) }
      guard after.count != before.count else { return }
      cachedEntries = after
      scheduleSaveLocked()
    }
  }

  private static func postDidChange() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(didChangeNotificationName as CFString),
      nil, nil, true)
  }
}
