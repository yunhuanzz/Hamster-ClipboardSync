//
//  PersonalDictionaryStore.swift
//  HamsterKit
//
//  栖字个人词库 (记忆词管理) 数据层。本地 only, 不上云。
//
//  为什么是三层拼起来的 (Rime 的格式限制, 不是偷懒):
//  1. 记忆词只读镜像 (双路): userdb 是 LevelDB 二进制, librime
//     没有逐条读/改权重的 API。已学词条一路来自 Rime 同步导出
//     的文本快照 (*.userdb.txt, 行格式: 编码<TAB>词<TAB>c=次数
//     d=衰减 t=tick), 本文件只解析快照展示, 绝不直接改 userdb;
//     另一路是键盘上屏日志 LearnedWordJournal (每次上屏记词/
//     次数/真实时间)。build-100 时只有快照一路, 链上任一环
//     没对上页面就一直是 0 且手动刷新救不回来; 现在日志保证
//     打过的词立刻可见, 快照补日志上线前的旧学习, 次数取
//     两者较大。页面自动刷新 (出现时 + 日志变更通知 + 后台
//     静默重新导出快照), 没有手动刷新按钮。
//  2. 可写覆盖层: 置顶/提升/手动加词写进既有 custom_phrase.txt
//     (table_translator@custom_phrase, initial_quality 99, 权重
//     可控, 九宫格数字码文件由 CustomPhraseStore 同步生成),
//     重新部署后编进词库生效。置顶另走既有显示层置顶
//     (UserDefaults.pinnedCandidates), 立即排到候选首位, 不等部署。
//     覆盖元数据 (来源/等级/原权重) 存共享 UserDefaults
//     (personalWordOverlays; 不存 App Group 文件——部署的镜像
//     同步会删掉只在 App Group 的文件), 这样取消置顶时能还原
//     用户原本在「我的词组」里的条目, 不误删。
//  3. 降权/删除/忘记: custom_phrase 做不到降权——initial_quality 99
//     意味着任何覆盖条目都会压过学习词, 写低权重只会更靠前。
//     所以降权/删除/忘记走显示层 (UserDefaults.suppressedCandidates:
//     降权=沉到候选末尾, 删除=隐藏, 键盘长按「忘记记忆」=
//     permanent 永久隐藏且跨九键/26 键, 本页「已忘记」区
//     恢复) 立即生效; 删除另排进
//     forget 队列 (UserDefaults.pendingForgetCandidates), 由键盘
//     扩展在下次启动时用既有 delete_candidate 通道清掉 userdb
//     里的学习记录——主 App 不能动 App Group 的 userdb (键盘进程
//     可能正开着 LevelDB, 拷回替换会让学习写进已删除 inode,
//     见 FileManager.syncSandboxUserDataDirectoryToAppGroup 注释),
//     所以 forget 必须在键盘进程里做。
//
//  tick 说明: 快照里的 t= 是 librime 内部计数器, 不是日期,
//  换算不出真实「最后使用时间」, 只用作「最近」排序的相对序。
//

import Foundation
import os

// MARK: - 模型

/// 快照里的一条已学词 (只读镜像)。
public struct LearnedWord: Equatable {
  /// 词面
  public let word: String
  /// 快照里的原始编码: rime_ice 是空格分隔拼音 (如 "ni hao"),
  /// t9 是数字码 (可能空格分隔, 如 "64 26")。
  public let code: String
  /// 来源 userdb 名 (如 rime_ice / t9)
  public let database: String
  /// 学习次数 c= (选过几次; 可能为 0, 表示只造词未加权)
  public let count: Int
  /// 衰减 d= (librime 内部权重衰减, 仅展示参考, 不参与排序承诺)
  public let decay: Double
  /// 内部 tick t= (相对新旧, 不是日期)
  public let tick: Int

  public init(word: String, code: String, database: String, count: Int, decay: Double, tick: Int) {
    self.word = word
    self.code = code
    self.database = database
    self.count = count
    self.decay = decay
    self.tick = tick
  }
}

/// 覆盖层等级。权重写进 custom_phrase.txt 的第三列。
public enum PersonalWordLevel: String, Codable, Equatable {
  /// 手动添加 (与「我的词组」默认权重一致)
  case manual
  /// 提升
  case boosted
  /// 置顶 (覆盖层高权重 + 显示层立即排首)
  case pinned

  public var overlayWeight: Int {
    switch self {
    case .manual: return CustomPhraseStore.defaultWeight
    case .boosted: return 1000
    case .pinned: return 10000
    }
  }

  public var displayName: String {
    switch self {
    case .manual: return "手动添加"
    case .boosted: return "已提升"
    case .pinned: return "已置顶"
    }
  }
}

/// 一条覆盖层元数据 (存共享 UserDefaults.personalWordOverlays)。
public struct PersonalWordOverlay: Codable, Equatable {
  public var word: String
  /// 空格分隔拼音, 如 "ni hao"
  public var pinyin: String
  public var level: PersonalWordLevel
  /// 覆盖前 custom_phrase.txt 里同 (词, 码) 条目的原权重;
  /// nil 表示覆盖前不存在该条目, 取消覆盖时整条删除。
  public var previousWeight: Int?
  public var updatedAt: Date

  public init(word: String, pinyin: String, level: PersonalWordLevel, previousWeight: Int?, updatedAt: Date) {
    self.word = word
    self.pinyin = pinyin
    self.level = level
    self.previousWeight = previousWeight
    self.updatedAt = updatedAt
  }
}

/// 个人词库列表的一行: 记忆词镜像 + 覆盖层 + 显示层状态合并后的视图。
public struct PersonalWordRow: Equatable, Identifiable {
  public let word: String
  /// 空格分隔拼音; 只有九宫格数字码的记忆词为 nil (快照里没有拼音)。
  public let pinyin: String?
  /// 26 键原始输入码 (拼音去空格); 无拼音时 nil。
  public let code26: String?
  /// 九宫格数字码; 转不出时 nil。
  public let codeT9: String?
  /// 学习次数: 快照 c= 与键盘上屏日志 (LearnedWordJournal)
  /// 取较大; 非记忆词为 nil。
  public let learnedCount: Int?
  /// 快照 tick (相对新旧); 非记忆词为 nil。
  public let tick: Int?
  /// 最近一次上屏的真实时间 (日志记的; 只有快照、没日志的
  /// 旧记忆词为 nil, 页面退回显示快照时间)。
  public let lastUsedAt: Date?
  /// 覆盖层等级; 无覆盖为 nil。
  public let level: PersonalWordLevel?
  /// 覆盖层最后修改时间 (「最近」排序用)。
  public let overlayUpdatedAt: Date?
  /// 显示层置顶 (含键盘里长按置顶的; 覆盖层置顶也会同步置上)。
  public let isDisplayPinned: Bool
  /// 显示层抑制: .demoted 沉底 / .hidden 隐藏 (删除) /
  /// .permanent 已忘记 (键盘长按忘记记忆, 本页「已忘记」区)。
  public let suppression: UserDefaults.SuppressionMode?
  /// 抑制记录时间 (「已忘记」区排序/展示用); 旧记录为 nil。
  public let suppressionUpdatedAt: Date?

  public var id: String { "\(word)|\(pinyin ?? codeT9 ?? code26 ?? "")" }

  /// 全部原始输入码 (26 键 + 九宫格), 显示层状态都按这些码记。
  public var rawCodes: [String] {
    [code26, codeT9].compactMap { $0 }.filter { !$0.isEmpty }
  }

  public var isLearned: Bool { learnedCount != nil }
}

/// 快照读取结果。
public struct LearnedWordsSnapshot {
  public let words: [LearnedWord]
  /// 参与解析的快照文件里最新修改时间; nil 表示还没导出过快照。
  public let snapshotDate: Date?
  /// 实际解析到的快照文件名 (排障用)。
  public let fileNames: [String]
}

public enum PersonalDictionaryError: LocalizedError {
  case emptyWord
  case wordTooLong
  case wordContainsSeparator
  case emptyPinyin
  case invalidSyllable(String)
  case duplicate(word: String, pinyin: String)
  case missingPinyin

  public var errorDescription: String? {
    switch self {
    case .emptyWord: return "词不能为空"
    case .wordTooLong: return "词太长了 (最多 32 个字)"
    case .wordContainsSeparator: return "词里不能有制表符或换行"
    case .emptyPinyin: return "拼音不能为空, 音节用空格分隔, 如 ni hao"
    case let .invalidSyllable(syllable): return "拼音音节不认识: \(syllable) (音节用空格分隔, 如 ni hao)"
    case let .duplicate(word, pinyin): return "「\(word)」(\(pinyin)) 已经在词库里了"
    case .missingPinyin: return "这条只有九宫格数字码, 先补上拼音才能置顶/提升"
    }
  }
}

// MARK: - Store

public enum PersonalDictionaryStore {

  // MARK: 拼音校验 / 归一化

  /// 归一化拼音: 小写、ü->v、分隔符 (空格/撇号) 统一成单空格。
  /// 返回 nil 表示为空或含非法字符 (非 a-z/空格/撇号)。
  public static func normalizedPinyin(_ raw: String) -> String? {
    let lowered = raw.lowercased().replacingOccurrences(of: "ü", with: "v")
    guard lowered.allSatisfy({ ($0.isASCII && $0.isLetter) || $0 == " " || $0 == "'" }) else {
      return nil
    }
    let syllables = lowered.split(whereSeparator: { $0 == " " || $0 == "'" }).map(String.init)
    guard !syllables.isEmpty else { return nil }
    return syllables.joined(separator: " ")
  }

  /// 校验手动输入的词 + 拼音, 返回归一化拼音。
  /// 音节必须在拼音表里 (pinyinToT9Mapping 是全量音节表),
  /// 否则 26 键打不出来、九宫格也转不出数字码, 加了也是死词。
  public static func validate(word rawWord: String, pinyin rawPinyin: String) throws -> (word: String, pinyin: String) {
    let word = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !word.isEmpty else { throw PersonalDictionaryError.emptyWord }
    guard word.count <= 32 else { throw PersonalDictionaryError.wordTooLong }
    guard !word.contains("\t"), !word.contains("\n") else { throw PersonalDictionaryError.wordContainsSeparator }
    guard let pinyin = normalizedPinyin(rawPinyin) else { throw PersonalDictionaryError.emptyPinyin }
    for syllable in pinyin.split(separator: " ") {
      guard pinyinToT9Mapping[String(syllable)] != nil else {
        throw PersonalDictionaryError.invalidSyllable(String(syllable))
      }
    }
    return (word, pinyin)
  }

  // MARK: 快照解析 (纯函数, 可测)

  /// 解析一份 *.userdb.txt 快照文本。
  /// 行格式: 编码<TAB>词<TAB>c=次数 d=衰减 t=tick; # 开头是表头。
  /// 容错: 元数据列可缺省/乱序; c<0 的是已删除标记, 跳过;
  /// 词为 "-" 或编码带 ";" 的是联想类 userdb (predict), 不是记忆词, 跳过。
  public static func parseUserDBSnapshot(_ content: String, database: String) -> [LearnedWord] {
    var words: [LearnedWord] = []
    for rawLine in content.components(separatedBy: .newlines) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty, !line.hasPrefix("#") else { continue }
      let fields = rawLine.components(separatedBy: "\t")
      guard fields.count >= 2 else { continue }
      let code = fields[0].trimmingCharacters(in: .whitespaces)
      let word = fields[1].trimmingCharacters(in: .whitespaces)
      guard !code.isEmpty, !word.isEmpty, word != "-", !code.contains(";") else { continue }
      var count = 0
      var decay = 0.0
      var tick = 0
      if fields.count >= 3 {
        for token in fields[2].split(separator: " ") {
          let pair = token.split(separator: "=", maxSplits: 1)
          guard pair.count == 2 else { continue }
          switch pair[0] {
          case "c": count = Int(pair[1]) ?? 0
          case "d": decay = Double(pair[1]) ?? 0
          case "t": tick = Int(pair[1]) ?? 0
          default: break
          }
        }
      }
      guard count >= 0 else { continue }
      words.append(LearnedWord(word: word, code: code, database: database, count: count, decay: decay, tick: tick))
    }
    return words
  }

  /// 快照文件是否该进记忆词列表: custom_phrase 是覆盖层自己编的库,
  /// 它的条目已由覆盖层/我的词组展示, 不重复进记忆词。
  static func isLearnedDatabase(_ name: String) -> Bool {
    !name.hasPrefix("custom_phrase")
  }

  // MARK: 快照发现

  /// 找并解析全部 *.userdb.txt 快照。
  /// 搜索位置: 沙盒/App Group 用户数据目录的 sync/ 子目录 (含
  /// installation_id 一级子目录) 与根目录, 以及 installation.yaml
  /// 里 sync_dir 指向的位置 (用户配了 iCloud 同步时快照在那)。
  /// 同一 (库, 编码, 词) 多份快照取 tick 最大的一条。
  public static func loadLearnedWords() -> LearnedWordsSnapshot {
    var roots: [URL] = []
    for base in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
      roots.append(base.appendingPathComponent("sync", isDirectory: true))
      roots.append(base)
      if let syncDir = syncDirectory(fromInstallationYamlIn: base) {
        roots.append(URL(fileURLWithPath: syncDir, isDirectory: true))
      }
    }

    var files: [URL] = []
    var seenPaths = Set<String>()
    for root in roots {
      for file in userDBSnapshotFiles(under: root) where seenPaths.insert(file.path).inserted {
        files.append(file)
      }
    }

    var byKey: [String: LearnedWord] = [:]
    var newestDate: Date?
    var parsedNames: [String] = []
    for file in files {
      let database = file.lastPathComponent
        .replacingOccurrences(of: ".userdb.txt", with: "")
      guard isLearnedDatabase(database) else { continue }
      guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
      parsedNames.append(file.lastPathComponent)
      if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
        newestDate = max(newestDate ?? modified, modified)
      }
      for word in parseUserDBSnapshot(content, database: database) {
        let key = "\(word.database)|\(word.code)|\(word.word)"
        if let existing = byKey[key], existing.tick >= word.tick { continue }
        byKey[key] = word
      }
    }
    return LearnedWordsSnapshot(
      words: Array(byKey.values),
      snapshotDate: newestDate,
      fileNames: parsedNames.sorted())
  }

  /// root 下两层内的 *.userdb.txt (sync/<installation_id>/*.userdb.txt)。
  private static func userDBSnapshotFiles(under root: URL) -> [URL] {
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(
      at: root,
      includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles, .skipsPackageDescendants])
    else { return [] }
    var result: [URL] = []
    let rootDepth = root.pathComponents.count
    for case let file as URL in enumerator {
      // 只下钻两层: root 本身 + installation_id 子目录。
      // 用户数据根目录下有 build/ 等大目录, 不深挖。
      if file.pathComponents.count - rootDepth > 2 {
        enumerator.skipDescendants()
        continue
      }
      if file.lastPathComponent.hasSuffix(".userdb.txt") {
        result.append(file)
      }
    }
    return result
  }

  /// 从 installation.yaml 里粗读 sync_dir (一行一个键, 不引 YAML 解析:
  /// 这里只找路径, 读不到就当没有, 不阻断列表)。
  private static func syncDirectory(fromInstallationYamlIn directory: URL) -> String? {
    let file = directory.appendingPathComponent("installation.yaml")
    guard let content = try? String(contentsOf: file, encoding: .utf8) else { return nil }
    for line in content.components(separatedBy: .newlines) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix("sync_dir:") else { continue }
      var value = String(trimmed.dropFirst("sync_dir:".count))
        .trimmingCharacters(in: .whitespaces)
      if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
        value = String(value.dropFirst().dropLast())
      }
      return value.isEmpty ? nil : value
    }
    return nil
  }

  // MARK: 覆盖层元数据

  public static func loadOverlays() -> [PersonalWordOverlay] {
    UserDefaults.hamster.personalWordOverlays
  }

  private static func saveOverlays(_ overlays: [PersonalWordOverlay]) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    // 记录期间个人词库增删不落盘 (开关文案明示)。
    guard !LearningFreeze.isFrozen else { return }
    UserDefaults.hamster.personalWordOverlays = overlays
  }

  /// 与 custom_phrase.txt 对账: 用户在「我的词组」页删掉的覆盖条目,
  /// 元数据一并清掉 (文件是真相), 显示层置顶也随之取消。
  /// 返回对账后的覆盖列表。只在个人词库页加载时调。
  @discardableResult
  public static func reconcileOverlaysWithCustomPhrases() -> [PersonalWordOverlay] {
    let overlays = loadOverlays()
    guard !overlays.isEmpty else { return overlays }
    let phrases = CustomPhraseStore.load()
    let kept = overlays.filter { overlay in
      phrases.contains { $0.word == overlay.word && $0.code == overlay.pinyin }
    }
    if kept.count != overlays.count {
      for removed in overlays where !kept.contains(removed) {
        for code in rawCodes(pinyin: removed.pinyin) {
          UserDefaults.hamster.unpinCandidate(code: code, text: removed.word)
        }
      }
      saveOverlays(kept)
      Logger.statistics.info("personal dictionary: reconciled overlays \(overlays.count) -> \(kept.count)")
    }
    return kept
  }

  // MARK: 合并列表

  /// 拼音 -> (26 键码, 九宫格码)。键盘分段记录段码也用
  /// 同一口径, 保证记忆词页置顶的码与键盘记录的码一致。
  public static func rawCodes(pinyin: String) -> [String] {
    var codes = [pinyin.replacingOccurrences(of: " ", with: "")]
    if let digits = CustomPhraseStore.pinyinCodeToT9Digits(pinyin) {
      codes.append(digits)
    }
    return codes
  }

  /// 合并记忆词镜像 + 覆盖层 + 显示层状态成列表行 (未排序/未过滤)。
  public static func loadRows() -> (rows: [PersonalWordRow], snapshot: LearnedWordsSnapshot) {
    // 上游示例词残留先清掉再读 (全新安装 zip 里已是空表头,
    // 这里覆盖已装设备; 部署/同步路径也会调, 幂等)。
    UserDefaults.hamster.migrateCustomPhrasesRemoveUpstreamSamplesIfNeeded()
    let snapshot = loadLearnedWords()
    let overlays = reconcileOverlaysWithCustomPhrases()
    let pinned = UserDefaults.hamster.pinnedCandidates
    let suppressed = UserDefaults.hamster.suppressedCandidates

    // 中间态, 按 (词, 拼音或数字码) 聚合。
    struct Draft {
      var word: String
      var pinyin: String?
      var codeT9: String?
      /// 日志条目的 26 键原始码 (无拼音时靠它, 以前合并时
      /// 被丢掉, 行的 rawCodes 为空、置顶/删除都动不了)。
      var code26: String? = nil
      var learnedCount: Int? = nil
      var tick: Int? = nil
      var lastUsedAt: Date? = nil
      var level: PersonalWordLevel? = nil
      var overlayUpdatedAt: Date? = nil
    }
    var drafts: [String: Draft] = [:]
    func key(word: String, pinyin: String?, codeT9: String?) -> String {
      "\(word)|\(pinyin ?? codeT9 ?? "")"
    }

    for learned in snapshot.words {
      let isDigitCode = learned.code.allSatisfy { $0.isNumber || $0 == " " }
      if isDigitCode {
        let digits = learned.code.replacingOccurrences(of: " ", with: "")
        // 先找同词且九宫格码相同的拼音行合并 (rime_ice + t9 两库同词)。
        if let existingKey = drafts.first(where: { $0.value.word == learned.word && $0.value.codeT9 == digits })?.key {
          var draft = drafts[existingKey]!
          draft.learnedCount = max(draft.learnedCount ?? 0, learned.count)
          draft.tick = max(draft.tick ?? 0, learned.tick)
          drafts[existingKey] = draft
        } else {
          let k = key(word: learned.word, pinyin: nil, codeT9: digits)
          var draft = drafts[k] ?? Draft(word: learned.word, pinyin: nil, codeT9: digits)
          draft.learnedCount = max(draft.learnedCount ?? 0, learned.count)
          draft.tick = max(draft.tick ?? 0, learned.tick)
          drafts[k] = draft
        }
      } else if let pinyin = normalizedPinyin(learned.code) {
        let digits = CustomPhraseStore.pinyinCodeToT9Digits(pinyin)
        let k = key(word: learned.word, pinyin: pinyin, codeT9: digits)
        // 可能先有同词的纯数字行: 并进来后删掉数字行。
        if let digits, let digitKey = drafts.first(where: {
          $0.value.word == learned.word && $0.value.pinyin == nil && $0.value.codeT9 == digits
        })?.key, digitKey != k {
          let digitDraft = drafts.removeValue(forKey: digitKey)
          var draft = drafts[k] ?? Draft(word: learned.word, pinyin: pinyin, codeT9: digits)
          draft.learnedCount = max(draft.learnedCount ?? 0, digitDraft?.learnedCount ?? 0, learned.count)
          draft.tick = max(draft.tick ?? 0, digitDraft?.tick ?? 0, learned.tick)
          drafts[k] = draft
        } else {
          var draft = drafts[k] ?? Draft(word: learned.word, pinyin: pinyin, codeT9: digits)
          draft.learnedCount = max(draft.learnedCount ?? 0, learned.count)
          draft.tick = max(draft.tick ?? 0, learned.tick)
          drafts[k] = draft
        }
      }
      // 编码既不是数字也不是合法拼音的条目 (导入方案的异类编码) 不展示:
      // 管理动作 (置顶/降权) 都需要能算出原始输入码, 展示了也动不了。
    }

    // 键盘上屏日志 (LearnedWordJournal): 快照还没导出/导出失败
    // 时记忆词也立刻可见, 次数与快照取较大, 时间用日志的真实
    // 上屏时间。日志是展示镜像, 不参与排序 (见日志文件头)。
    for entry in LearnedWordJournal.load() {
      let isDigitCode = entry.code.allSatisfy { $0.isNumber }
      let pinyin = entry.pinyin.flatMap { normalizedPinyin($0) }
      let codeT9 = isDigitCode ? entry.code : pinyin.flatMap { CustomPhraseStore.pinyinCodeToT9Digits($0) }
      let code26 = isDigitCode ? pinyin?.replacingOccurrences(of: " ", with: "") : entry.code
      // 先找同词且任一原始码相同的已有行合并 (快照行/另一布局日志行)。
      let existingKey = drafts.first { _, draft in
        guard draft.word == entry.word else { return false }
        let draftCode26 = draft.code26 ?? draft.pinyin?.replacingOccurrences(of: " ", with: "")
        return (codeT9 != nil && draft.codeT9 == codeT9)
          || (code26 != nil && draftCode26 == code26)
          || (pinyin != nil && draft.pinyin == pinyin)
      }?.key
      let k = existingKey ?? key(word: entry.word, pinyin: pinyin, codeT9: codeT9 ?? code26)
      var draft = drafts[k] ?? Draft(word: entry.word, pinyin: pinyin, codeT9: codeT9)
      if draft.pinyin == nil { draft.pinyin = pinyin }
      if draft.codeT9 == nil { draft.codeT9 = codeT9 }
      if draft.code26 == nil { draft.code26 = code26 }
      draft.learnedCount = max(draft.learnedCount ?? 0, entry.count)
      draft.lastUsedAt = max(draft.lastUsedAt ?? .distantPast, entry.lastUsedAt)
      drafts[k] = draft
    }

    for overlay in overlays {
      let digits = CustomPhraseStore.pinyinCodeToT9Digits(overlay.pinyin)
      let k = key(word: overlay.word, pinyin: overlay.pinyin, codeT9: digits)
      var draft = drafts[k] ?? Draft(word: overlay.word, pinyin: overlay.pinyin, codeT9: digits)
      draft.level = overlay.level
      draft.overlayUpdatedAt = overlay.updatedAt
      drafts[k] = draft
    }

    // 「我的词组」里手动加的、没走个人词库的条目也算手动词展示
    // (同一份 custom_phrase.txt, 两边看到的应该一致)。
    for phrase in CustomPhraseStore.load() {
      guard let pinyin = normalizedPinyin(phrase.code) else { continue }
      let digits = CustomPhraseStore.pinyinCodeToT9Digits(pinyin)
      let k = key(word: phrase.word, pinyin: pinyin, codeT9: digits)
      if drafts[k] == nil {
        drafts[k] = Draft(word: phrase.word, pinyin: pinyin, codeT9: digits, level: .manual)
      } else if drafts[k]?.level == nil, drafts[k]?.learnedCount == nil {
        drafts[k]?.level = .manual
      }
    }

    var rows: [PersonalWordRow] = drafts.values.map { draft in
      let code26 = draft.code26 ?? draft.pinyin?.replacingOccurrences(of: " ", with: "")
      let codes = [code26, draft.codeT9].compactMap { $0 }
      let isPinned = pinned.contains { $0.text == draft.word && codes.contains($0.code) }
      // 抑制按命中范围归到行上 (不能只认码精确相等):
      // permanent 可能记在部分码 (ni) 或另一布局码上,
      // 精确匹配会让这行看起来没被抑制、另起一行重复展示。
      // 多条命中按 permanent > hidden > demoted 取 (与
      // 显示层过滤优先级一致)。
      let matchedSuppressions = suppressed.filter {
        $0.text == draft.word
          && UserDefaults.suppressionCodeMatches(
            storedCode: $0.code, matchCodes: codes, mode: $0.mode)
      }
      let suppressionEntry = matchedSuppressions.first { $0.mode == .permanent }
        ?? matchedSuppressions.first { $0.mode == .hidden }
        ?? matchedSuppressions.first
      let suppression = suppressionEntry?.mode
      return PersonalWordRow(
        word: draft.word,
        pinyin: draft.pinyin,
        code26: code26,
        codeT9: draft.codeT9,
        learnedCount: draft.learnedCount,
        tick: draft.tick,
        lastUsedAt: draft.lastUsedAt,
        level: draft.level,
        overlayUpdatedAt: draft.overlayUpdatedAt,
        isDisplayPinned: isPinned,
        suppression: suppression,
        suppressionUpdatedAt: suppressionEntry?.updatedAt)
    }

    // 只剩显示层状态的行 (键盘里置顶/设置里删除后快照已无此词):
    // 仍要展示, 否则用户没法取消置顶/恢复删除。
    let represented = Set(rows.map { "\($0.word)|\($0.code26 ?? "")|\($0.codeT9 ?? "")" })
    func appendDisplayOnlyRow(
      word: String, code: String, isPinned: Bool,
      suppression: UserDefaults.SuppressionMode?, suppressionUpdatedAt: Date? = nil
    ) {
      let isDigits = code.allSatisfy { $0.isNumber }
      let row = PersonalWordRow(
        word: word,
        pinyin: nil,
        code26: isDigits ? nil : code,
        codeT9: isDigits ? code : nil,
        learnedCount: nil,
        tick: nil,
        lastUsedAt: nil,
        level: nil,
        overlayUpdatedAt: nil,
        isDisplayPinned: isPinned,
        suppression: suppression,
        suppressionUpdatedAt: suppressionUpdatedAt)
      let marker = "\(row.word)|\(row.code26 ?? "")|\(row.codeT9 ?? "")"
      // 已有同词行且其码与本记录命中同一抑制范围时不重复
      // 起行 (合并行上面已按命中范围标了抑制状态)。
      let alreadyRepresented = rows.contains { existing in
        existing.word == word
          && (existing.rawCodes.contains(code)
            || (suppression.map {
              UserDefaults.suppressionCodeMatches(
                storedCode: code, matchCodes: existing.rawCodes, mode: $0)
            } ?? false))
      }
      if !represented.contains(marker), !alreadyRepresented {
        rows.append(row)
      }
    }
    for pin in pinned {
      appendDisplayOnlyRow(word: pin.text, code: pin.code, isPinned: true, suppression: nil)
    }
    for item in suppressed {
      appendDisplayOnlyRow(
        word: item.text, code: item.code, isPinned: false,
        suppression: item.mode, suppressionUpdatedAt: item.updatedAt)
    }

    return (rows, snapshot)
  }

  // MARK: 动作

  /// 手动加词 (或给已有记忆词补拼音并设等级)。
  /// 写覆盖层 + 元数据; 置顶时同步显示层置顶; 清除同码抑制。
  @discardableResult
  public static func addOrUpdate(word rawWord: String, pinyin rawPinyin: String, level: PersonalWordLevel) throws -> PersonalWordOverlay {
    let (word, pinyin) = try validate(word: rawWord, pinyin: rawPinyin)
    var overlays = loadOverlays()
    var phrases = CustomPhraseStore.load()
    let existingOverlay = overlays.first { $0.word == word && $0.pinyin == pinyin }
    let existingPhrase = phrases.first { $0.word == word && $0.code == pinyin }
    if level == .manual, existingOverlay == nil, existingPhrase != nil {
      throw PersonalDictionaryError.duplicate(word: word, pinyin: pinyin)
    }
    let overlay = PersonalWordOverlay(
      word: word,
      pinyin: pinyin,
      level: level,
      previousWeight: existingOverlay?.previousWeight ?? existingPhrase?.weight,
      updatedAt: Date())
    phrases.removeAll { $0.word == word && $0.code == pinyin }
    phrases.append(CustomPhrase(word: word, code: pinyin, weight: level.overlayWeight))
    try CustomPhraseStore.save(phrases)
    overlays.removeAll { $0.word == word && $0.pinyin == pinyin }
    overlays.append(overlay)
    saveOverlays(overlays)

    let codes = rawCodes(pinyin: pinyin)
    for code in codes {
      UserDefaults.hamster.unsuppressCandidate(code: code, text: word)
      if level == .pinned {
        UserDefaults.hamster.pinCandidate(code: code, text: word)
      }
    }
    Logger.statistics.info("personal dictionary: overlay \(level.rawValue) '\(word)' (\(pinyin))")
    return overlay
  }

  /// 置顶/提升一行。无拼音的行 (纯九宫格记忆词) 抛 missingPinyin,
  /// UI 引导补拼音后再调 addOrUpdate。
  public static func setLevel(_ level: PersonalWordLevel, for row: PersonalWordRow) throws {
    guard let pinyin = row.pinyin else { throw PersonalDictionaryError.missingPinyin }
    try addOrUpdate(word: row.word, pinyin: pinyin, level: level)
  }

  /// 取消覆盖 (取消置顶/提升/删手动词): 还原覆盖前权重,
  /// 覆盖前不存在则整条删; 显示层置顶一并取消。
  public static func removeOverlay(for row: PersonalWordRow) throws {
    guard let pinyin = row.pinyin else {
      // 纯显示层置顶的行: 只取消置顶。
      for code in row.rawCodes {
        UserDefaults.hamster.unpinCandidate(code: code, text: row.word)
      }
      return
    }
    var overlays = loadOverlays()
    let overlay = overlays.first { $0.word == row.word && $0.pinyin == pinyin }
    var phrases = CustomPhraseStore.load()
    phrases.removeAll { $0.word == row.word && $0.code == pinyin }
    if let previousWeight = overlay?.previousWeight {
      phrases.append(CustomPhrase(word: row.word, code: pinyin, weight: previousWeight))
    }
    try CustomPhraseStore.save(phrases)
    overlays.removeAll { $0.word == row.word && $0.pinyin == pinyin }
    saveOverlays(overlays)
    for code in rawCodes(pinyin: pinyin) {
      UserDefaults.hamster.unpinCandidate(code: code, text: row.word)
    }
    Logger.statistics.info("personal dictionary: overlay removed '\(row.word)' (\(pinyin))")
  }

  /// 降权: 撤覆盖 + 取消置顶 + 显示层沉底。学习记录保留,
  /// 恢复后回到原排序。custom_phrase 写不了降权 (见文件头)。
  public static func demote(_ row: PersonalWordRow) throws {
    if row.level != nil {
      try removeOverlay(for: row)
    }
    // 先清同词相关抑制 (含部分码/异布局记的 permanent),
    // 否则旧 permanent 还在, 降权了也照样不出现。
    for code in row.rawCodes {
      UserDefaults.hamster.unsuppressCandidate(code: code, text: row.word)
    }
    for code in row.rawCodes {
      UserDefaults.hamster.unpinCandidate(code: code, text: row.word)
      UserDefaults.hamster.suppressCandidate(code: code, text: row.word, mode: .demoted)
    }
    Logger.statistics.info("personal dictionary: demoted '\(row.word)' codes=\(row.rawCodes)")
  }

  /// 删除: 撤覆盖 + 取消置顶 + 显示层隐藏 (立即不再出现) +
  /// 排进 forget 队列, 键盘下次启动时清 userdb 学习记录。
  /// 词典原词不受影响 (forget 只删学习分), 再选一次会重新学回来——
  /// 但隐藏状态还在, 候选里仍不出现, 直到用户在词库页恢复。
  public static func delete(_ row: PersonalWordRow) throws {
    if row.level != nil {
      try removeOverlay(for: row)
    }
    // 同 demote: 先清相关抑制 (含 permanent), 再记 hidden。
    for code in row.rawCodes {
      UserDefaults.hamster.unsuppressCandidate(code: code, text: row.word)
    }
    for code in row.rawCodes {
      UserDefaults.hamster.unpinCandidate(code: code, text: row.word)
      UserDefaults.hamster.suppressCandidate(code: code, text: row.word, mode: .hidden)
      UserDefaults.hamster.enqueuePendingForget(code: code, text: row.word)
    }
    // 上屏日志一并清掉, 否则删掉的词还靠日志留在列表里
    // (恢复时次数从 0 重新记, 学习分本身不受影响)。
    LearnedWordJournal.remove(word: row.word, codes: row.rawCodes)
    Logger.statistics.info("personal dictionary: deleted '\(row.word)' codes=\(row.rawCodes), forget queued")
  }

  /// 恢复: 清抑制 (含 permanent 忘记; unsuppress 按命中
  /// 范围清, 部分码/异布局记的记录也清得掉) + 撤 forget
  /// 队列 (还没被键盘处理的话)。学习记录在忘记/删除时已
  /// 清, 恢复后词重新出现、学习从零开始。
  public static func restore(_ row: PersonalWordRow) {
    for code in row.rawCodes {
      UserDefaults.hamster.unsuppressCandidate(code: code, text: row.word)
      UserDefaults.hamster.dequeuePendingForget(code: code, text: row.word)
    }
    Logger.statistics.info("personal dictionary: restored '\(row.word)'")
  }

  /// 编辑手动词的词面/拼音 (覆盖层条目改名)。
  public static func editOverlay(for row: PersonalWordRow, newWord: String, newPinyin: String) throws {
    let level = row.level ?? .manual
    let (word, pinyin) = try validate(word: newWord, pinyin: newPinyin)
    if word == row.word, pinyin == row.pinyin { return }
    // 先删旧条目 (含显示层状态), 再按原等级加新条目。
    let wasSuppressed = row.suppression
    try removeOverlay(for: row)
    for code in row.rawCodes {
      UserDefaults.hamster.unsuppressCandidate(code: code, text: row.word)
    }
    try addOrUpdate(word: word, pinyin: pinyin, level: level)
    if let wasSuppressed {
      for code in rawCodes(pinyin: pinyin) {
        UserDefaults.hamster.suppressCandidate(code: code, text: word, mode: wasSuppressed)
      }
    }
  }
}
