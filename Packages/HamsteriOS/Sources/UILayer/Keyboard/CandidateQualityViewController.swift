//
//  CandidateQualityViewController.swift
//  Hamster
//
//  「候选质量」页 (打字与拼音 > 智能输入 > 候选质量):
//  1000 例数据集在本机 librime 上实跑一遍, 给出
//  Top1/5/10、Junk@10、MRR、逐例名次与垃圾嫌疑,
//  并展示本版改动/已验证/未验证。主口径是显示序:
//  原始候选过与真机同序的确定性显示管线 (全拼分区/
//  分级门/准入门/生僻/emoji/终局类分区, 共用
//  RimeContext.displayOrderedCandidatesForEvaluation),
//  原始引擎序作次指标并列。个人状态层 (学习/置顶/
//  上下文/影子短词) 不含, 测冷启动显示序。结果只存本机
//  UserDefaults.hamster, 历史保留最近 50 次指标。
//

import HamsterKeyboardKit
import HamsterKit
import HamsterUIKit
import RimeKit
import UIKit

// MARK: - 数据模型

struct CandidateQualityCase: Codable {
  let id: String
  let category: String
  /// 九键数字串 (exact 拼音已在数据集生成时转好)。
  let input: String
  let pinyin: String
  let expected: String
  /// 不许进前十 (垃圾名单)。
  let forbidden: [String]
  /// 只不许排第 1 (合法词/前缀词沉下去即可, 如
  /// 美容的 的内容、是不是 的是啊)。数据集里为空时
  /// 不写字段, 解码默认 [] 兼容旧集。
  let forbiddenFirst: [String]

  private enum CodingKeys: String, CodingKey {
    case id, category, input, pinyin, expected
    case forbidden, forbiddenFirst
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    category = try container.decode(String.self, forKey: .category)
    input = try container.decode(String.self, forKey: .input)
    pinyin = try container.decode(String.self, forKey: .pinyin)
    expected = try container.decode(String.self, forKey: .expected)
    forbidden = try container.decode([String].self, forKey: .forbidden)
    forbiddenFirst = try container.decodeIfPresent(
      [String].self, forKey: .forbiddenFirst) ?? []
  }
}

private struct CandidateQualityDataset: Codable {
  let version: Int
  let cases: [CandidateQualityCase]
}

struct CandidateQualityCaseResult: Codable {
  let id: String
  let category: String
  let input: String
  let pinyin: String
  let expected: String
  /// 期望词名次 (1 起), nil = 前 48 里没有 (生成失败, 显示层救不回)。
  let rank: Int?
  let topCandidates: [String]
  /// 前十里命中的 forbidden 词 (按出现序)。
  let forbiddenHits: [String]
  /// 首位命中的 forbiddenFirst 词 (至多一个)。
  /// Optional 兼容旧版已存结果的解码 (无此字段)。
  var forbiddenFirstHits: [String]?
  /// 原始引擎序名次/前三 (次指标; 主名次 rank 是
  /// 显示序)。旧结果无此字段解码为 nil。
  var rawRank: Int?
  var rawTopCandidates: [String]?
  /// 前十候选 class/覆盖/index/注释诊断 (导出排查
  /// 窄模式/豁免/生成, 旧结果无此字段)。
  var candidateDiagnostics: [String]?
  /// 通过 = 名次 <= 5 且前十无 forbidden 且首位无
  /// forbiddenFirst。
  var passed: Bool {
    guard let rank else { return false }
    return rank <= 5 && forbiddenHits.isEmpty
      && (forbiddenFirstHits ?? []).isEmpty
  }
}

struct CandidateQualityMetrics: Codable {
  let date: Date
  let caseCount: Int
  let passCount: Int
  let top1: Double
  let top5: Double
  let top10: Double
  /// forbidden 命中数 / 前十槽位总数, 越低越好。
  let junkAt10: Double
  let mrr: Double
  /// quick (1000) / full (5000), 旧记录为 nil。
  var mode: String?
  /// 评测管线版本: nil = 旧原始引擎口径,
  /// "display-v1" = 显示序主口径 (字母段喂分区,
  /// 238 的 .8658 是此口径); "display-v2-device"
  /// = 真机形态 (数字码 + 引擎原始数字段 preedit
  /// + 高亮, build-239 起新基线, 数字预计低于
  /// v1)。历史只比同管线, 换口径不许装进步/退步。
  var evalPipeline: String?
  /// 原始引擎序次指标 (显示序为主指标 top1 等)。
  var rawTop1: Double?
  var rawTop5: Double?
  var rawTop10: Double?
  var rawMrr: Double?
}

/// 引擎诊断: 全零时先看这里, 不许静默显示 0.0%。
struct CandidateQualityDiagnostic: Codable {
  /// 引擎数据目录来源: AppGroup (与键盘全访问一致) / 沙盒 / 已运行会话。
  let directorySource: String
  let schemaId: String
  let prismFound: Bool
  /// 首例探针: 输入数字串 / 引擎回显输入 / 原始前三候选。
  let probeInput: String
  let probeEcho: String
  let probeTopCandidates: [String]
  /// 全程零候选的例数。
  let emptyCandidateCases: Int
  /// 词库分级表在主 App 是否加载到 (瘦身剥资源时
  /// false, 分级门在评测里 fail-open, 明示不装)。
  var tierTableLoaded: Bool?
  /// 全程耗时秒 (慢例排查; 旧结果无此字段)。
  var elapsedSeconds: Double?
}

struct CandidateQualityLastRun: Codable {
  let metrics: CandidateQualityMetrics
  let results: [CandidateQualityCaseResult]
  var diagnostic: CandidateQualityDiagnostic?
}

struct CandidateQualityChangelog: Codable {
  let build: String
  let changed: [String]
  let verified: [String]
  let unverified: [String]

  private enum CodingKeys: String, CodingKey {
    case build, changed, verified, unverified
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    // changelog 里 build 写数字 (228) 或字符串都认,
    // 旧版写数字导致整卡解码失败不显示。
    if let number = try? container.decode(Int.self, forKey: .build) {
      build = String(number)
    } else {
      build = try container.decode(String.self, forKey: .build)
    }
    changed = try container.decode([String].self, forKey: .changed)
    verified = try container.decode([String].self, forKey: .verified)
    unverified = try container.decode(
      [String].self, forKey: .unverified)
  }
}

/// 导出报告: 发给 Muse 分析用, 含指标/诊断/全部逐例
/// 与失败子集 (名次>1 或黑名单命中), 不用再截图逐页翻。
struct CandidateQualityExportReport: Codable {
  let exportedAt: Date
  let build: String?
  /// quick (1000) / full (5000)。
  let mode: String
  let metrics: CandidateQualityMetrics
  let diagnostic: CandidateQualityDiagnostic?
  let failureCount: Int
  let failures: [CandidateQualityCaseResult]
  let results: [CandidateQualityCaseResult]
}

// MARK: - 存储

enum CandidateQualityStore {
  private static let runsKey = "qizi.candidateQuality.runs.v1"
  private static let lastRunKey = "qizi.candidateQuality.lastRun.v1"

  static func loadHistory() -> [CandidateQualityMetrics] {
    guard let data = UserDefaults.hamster.data(forKey: runsKey),
          let runs = try? JSONDecoder().decode(
            [CandidateQualityMetrics].self, from: data)
    else { return [] }
    return runs
  }

  static func loadLastRun() -> CandidateQualityLastRun? {
    guard let data = UserDefaults.hamster.data(forKey: lastRunKey)
    else { return nil }
    return try? JSONDecoder().decode(
      CandidateQualityLastRun.self, from: data)
  }

  /// 追加一次指标 (保留最近 50 次) 并保存逐例明细。
  static func save(_ run: CandidateQualityLastRun)
    -> [CandidateQualityMetrics]
  {
    var history = loadHistory()
    history.append(run.metrics)
    if history.count > 50 {
      history = Array(history.suffix(50))
    }
    if let data = try? JSONEncoder().encode(history) {
      UserDefaults.hamster.set(data, forKey: runsKey)
    }
    if let data = try? JSONEncoder().encode(run) {
      UserDefaults.hamster.set(data, forKey: lastRunKey)
    }
    return history
  }

  static func bundledResource(
    _ name: String, extension ext: String
  ) -> URL? {
    Bundle.module.url(forResource: name, withExtension: ext)
      ?? Bundle.module.url(
        forResource: name, withExtension: ext,
        subdirectory: "Resources")
  }

  static func loadDataset(full: Bool = false)
    -> [CandidateQualityCase]?
  {
    guard let url = bundledResource(
      full
        ? "candidate_quality_dataset_full"
        : "candidate_quality_dataset", extension: "json"),
      let data = try? Data(contentsOf: url),
      let dataset = try? JSONDecoder().decode(
        CandidateQualityDataset.self, from: data),
      !dataset.cases.isEmpty
    else { return nil }
    return dataset.cases
  }

  static func loadChangelog() -> CandidateQualityChangelog? {
    guard let url = bundledResource(
      "candidate_quality_changelog", extension: "json"),
      let data = try? Data(contentsOf: url)
    else { return nil }
    return try? JSONDecoder().decode(
      CandidateQualityChangelog.self, from: data)
  }
}

// MARK: - 真机运行器

enum CandidateQualityRunError: LocalizedError {
  case prismMissing
  case datasetMissing
  case deployRunning
  case schemaFailed
  case cancelled
  case engineNoCandidates(String)

  var errorDescription: String? {
    switch self {
    case .prismMissing:
      return "词库还没部署好 (找不到 t9.prism.bin), 先打开一次键盘打几个字, 再回来跑。没有真数据就不显示指标。"
    case .datasetMissing:
      return "内置数据集读取失败, 本版资源可能损坏。"
    case .deployRunning:
      return "词库部署/同步正在进行, 等它结束再跑, 避免两个任务抢同一个引擎。"
    case .schemaFailed:
      return "切换到九键方案 (t9) 失败, 引擎状态异常, 重开 App 再试。"
    case .cancelled:
      return "已取消, 本次不保存。"
    case .engineNoCandidates(let detail):
      return "引擎没出候选, 本次不显示指标 (全零不是成绩, 是故障)。\(detail)"
    }
  }
}

/// 串行后台队列跑 1000 例: 逐键输入数字 -> 读前 40
/// 候选 -> 清组字。永不选词/提交, 不污染用户词典学习。
/// 引擎已在主 App 里运行时原地跑并恢复原方案; 未运行时
/// 用临时用户目录副本 (排除 *.userdb* 与
/// installation.yaml) 启动, 跑完关引擎删副本, 不动
/// 真实用户数据。部署/同步互斥见 RimeViewModel。
final class CandidateQualityRunner {
  private static let stateLock = NSLock()
  private static var runningFlag = false

  static var isRunning: Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    return runningFlag
  }

  private static func setRunning(_ value: Bool) {
    stateLock.lock()
    runningFlag = value
    stateLock.unlock()
  }

  private let queue = DispatchQueue(
    label: "qizi.candidateQuality", qos: .userInitiated)
  private let cancelLock = NSLock()
  private var cancelRequested = false

  func cancel() {
    cancelLock.lock()
    cancelRequested = true
    cancelLock.unlock()
  }

  private var isCancelled: Bool {
    cancelLock.lock()
    defer { cancelLock.unlock() }
    return cancelRequested
  }

  func run(
    full: Bool = false,
    progress: @escaping (Int, Int) -> Void,
    completion: @escaping (Result<CandidateQualityLastRun, Error>) -> Void
  ) {
    guard !Self.isRunning else {
      completion(.failure(CandidateQualityRunError.deployRunning))
      return
    }
    if HamsterAppDependencyContainer.shared.rimeViewModel
      .isDeployOrSyncRunning {
      completion(.failure(CandidateQualityRunError.deployRunning))
      return
    }
    Self.setRunning(true)
    cancelLock.lock()
    cancelRequested = false
    cancelLock.unlock()
    queue.async { [weak self] in
      guard let self else {
        Self.setRunning(false)
        return
      }
      let result = self.runSynchronously(full: full, progress: progress)
      Self.setRunning(false)
      DispatchQueue.main.async { completion(result) }
    }
  }

  private func runSynchronously(
    full: Bool,
    progress: @escaping (Int, Int) -> Void
  ) -> Result<CandidateQualityLastRun, Error> {
    // 目录必须与键盘扩展全访问时一致: AppGroup 的
    // SharedSupport + userData (RimeContext.startNow)。
    // build-222 全零根因: 这里用了主 App 沙盒目录的临时
    // 副本, 编译产物 (prism/table.bin) 只在 AppGroup 里
    // (键盘部署的), 沙盒副本缺产物且 maintenance:false
    // 不编译, 方案能切、候选全空、还不报错。
    // 选目录对: 哪对有 t9 prism 就用哪对, AppGroup 优先。
    func prismExists(in userDir: URL) -> Bool {
      ["build/t9.prism.bin", "t9.prism.bin"].contains {
        FileManager.default.fileExists(
          atPath: userDir.appendingPathComponent($0).path)
      }
    }
    let appGroupPair = (
      shared: FileManager.appGroupSharedSupportDirectoryURL,
      user: FileManager.appGroupUserDataDirectoryURL,
      source: "AppGroup (与键盘一致)")
    let sandboxPair = (
      shared: FileManager.sandboxSharedSupportDirectory,
      user: FileManager.sandboxUserDataDirectory,
      source: "沙盒")
    let pair = prismExists(in: appGroupPair.user)
      ? appGroupPair
      : (prismExists(in: sandboxPair.user)
        ? sandboxPair : appGroupPair)
    let prismFound = prismExists(in: pair.user)
    guard prismFound || Rime.shared.isRunning() else {
      return .failure(CandidateQualityRunError.prismMissing)
    }
    guard let cases = CandidateQualityStore.loadDataset(full: full)
    else {
      return .failure(CandidateQualityRunError.datasetMissing)
    }

    let wasRunning = Rime.shared.isRunning()
    var previousSchemaId: String?
    var previousAsciiMode = false
    var temporaryUserDirectory: URL?
    if wasRunning {
      previousSchemaId = Rime.shared.currentSchema()?.schemaId
      previousAsciiMode = Rime.shared.isAsciiMode()
    } else {
      temporaryUserDirectory = Self.makeTemporaryUserDirectory(
        source: pair.user)
      // maintenance:true 只在产物缺失/过期时编译 (临时副本
      // 里跑, 不动真实目录); fullCheck:false 不强制全编。
      Rime.shared.start(Rime.createTraits(
        sharedSupportDir: pair.shared.path,
        userDataDir: (temporaryUserDirectory ?? pair.user).path
      ), maintenance: true, fullCheck: false)
    }

    func cleanup() {
      Rime.shared.cleanComposition()
      if wasRunning {
        if let previousSchemaId, previousSchemaId != "t9" {
          _ = Rime.shared.setSchema(previousSchemaId)
        }
        Rime.shared.asciiMode(previousAsciiMode)
      } else {
        // 本次启动的引擎指向临时目录, 必须关掉, 否则
        // 后续部署会误以为引擎已在真实目录运行。
        Rime.shared.shutdown()
        if let temporaryUserDirectory {
          try? FileManager.default.removeItem(
            at: temporaryUserDirectory)
        }
      }
    }

    guard Rime.shared.setSchema("t9") else {
      cleanup()
      return .failure(CandidateQualityRunError.schemaFailed)
    }
    Rime.shared.asciiMode(false)

    // 探针: 先喂首例, 零候选直接报故障带诊断, 不跑
    // 1000 例全零再装作有成绩。回显输入能区分
    // "按键没进引擎" 与 "进了但词典没召回"。
    func probe(_ input: String) -> (echo: String, top: [String]) {
      Rime.shared.cleanComposition()
      for digit in input {
        _ = Rime.shared.inputKey(String(digit))
      }
      let echo = Rime.shared.getInputKeys()
      let top = Rime.shared.candidateListWithIndex(
        index: 0, andCount: 3, deadlineMs: 0
      ).map { $0.text }
      Rime.shared.cleanComposition()
      return (echo, top)
    }
    let probeCase = cases[0]
    var probeResult = probe(probeCase.input)
    if probeResult.top.isEmpty {
      // 兜底探针 de: 任何正常部署都该出 的/地/得。
      let fallback = probe("33")
      if !fallback.top.isEmpty {
        probeResult = fallback
      }
    }
    let schemaId = Rime.shared.currentSchema()?.schemaId ?? "?"
    guard !probeResult.top.isEmpty else {
      cleanup()
      return .failure(CandidateQualityRunError.engineNoCandidates(
        "诊断: 目录=\(wasRunning ? "已运行会话" : pair.source), "
          + "方案=\(schemaId), prism=\(prismFound ? "有" : "无"), "
          + "探针输入 \(probeCase.input) 回显 '\(probeResult.echo)' "
          + "候选为空。先打开键盘打几个字确认能出词, "
          + "再回来跑; 还不行把这行发我。"))
    }

    // 分级表只预载一次 (build-236 卡死根因: 每例
    // preload, 主 App 表被瘦身剥掉时每例睡满 10 秒
    // 等一个永远不来的加载; 现失败缓存+appex 找表,
    // 这里再把预载提到循环外双保险)。
    let runStartedAt = Date()
    let tierPreloaded = RimeContext
      .preloadTierTableForEvaluation()
    var results: [CandidateQualityCaseResult] = []
    results.reserveCapacity(cases.count)
    var forbiddenHitTotal = 0
    var top10SlotTotal = 0
    var emptyCandidateCases = 0
    var tierTableLoaded = tierPreloaded
    for (index, testCase) in cases.enumerated() {
      if isCancelled {
        cleanup()
        return .failure(CandidateQualityRunError.cancelled)
      }
      Rime.shared.cleanComposition()
      for digit in testCase.input {
        _ = Rime.shared.inputKey(String(digit))
      }
      let rawWords = Rime.shared.candidateListWithIndex(
        index: 0, andCount: 48, deadlineMs: 0)
      // 真机形态 (display-v2-device): 清组字前抓引擎
      // 原始 preedit (九键数字码段, 如 "96 32 94") 与
      // 高亮下标, 原样喂显示管线; 旧口径把数据集
      // pinyin 拼字母段喂分区, 真机数字段分区 no-op
      // 时评测照样高分 (238 .8658), 是评测盲区。
      let engineContext = Rime.shared.context()
      let rawPreedit = engineContext.composition.preedit
      let highlightedIndex = engineContext.menu.map {
        Int($0.pageSize * $0.pageNo
          + $0.highlightedCandidateIndex)
      } ?? 0
      Rime.shared.cleanComposition()
      // 显示序主口径: 注释 (comment) 必须保留喂分区,
      // 旧版只取 text 把注释丢了, 分区无从判类; 高亮
      // 标志同真机 (数字段转换源与顶部拼音同源)。
      let rawSuggestions = rawWords.enumerated().map {
        CandidateSuggestion(
          index: $0.offset, label: "\($0.offset + 1)",
          text: $0.element.text, title: $0.element.text,
          isAutocomplete: $0.offset == highlightedIndex,
          subtitle: $0.element.comment)
      }
      let display = RimeContext
        .displayOrderedCandidatesForEvaluation(
          rawSuggestions, inputDigits: testCase.input,
          pinyin: testCase.pinyin, preedit: rawPreedit)
      tierTableLoaded = display.tierTableLoaded
      let candidates = display.candidates.map { $0.text }
      let rawCandidates = rawWords.map { $0.text }

      if candidates.isEmpty { emptyCandidateCases += 1 }
      let rank = candidates.firstIndex(of: testCase.expected)
        .map { $0 + 1 }
      let forbiddenSet = Set(testCase.forbidden)
      let hits = candidates.prefix(10).filter {
        forbiddenSet.contains($0)
      }
      // forbiddenFirst 只查首位: 沉到第 2 位起即合格,
      // 不计入 Junk@10 (那是前十黑名单口径)。
      let firstHits = candidates.prefix(1).filter {
        testCase.forbiddenFirst.contains($0)
      }
      forbiddenHitTotal += hits.count
      top10SlotTotal += min(10, candidates.count)
      results.append(CandidateQualityCaseResult(
        id: testCase.id,
        category: testCase.category,
        input: testCase.input,
        pinyin: testCase.pinyin,
        expected: testCase.expected,
        rank: rank,
        topCandidates: Array(candidates.prefix(3)),
        forbiddenHits: hits,
        forbiddenFirstHits: firstHits,
        rawRank: rawCandidates.firstIndex(of: testCase.expected)
          .map { $0 + 1 },
        rawTopCandidates: Array(rawCandidates.prefix(3)),
        candidateDiagnostics: RimeContext
          .evaluationCandidateDiagnostics(
            display.candidates, preedit: rawPreedit ?? "")))
      if index < 20 || index % 10 == 9
        || index == cases.count - 1 {
        let done = index + 1
        let total = cases.count
        DispatchQueue.main.async { progress(done, total) }
      }
    }
    cleanup()

    let count = Double(results.count)
    func rate(_ predicate: (CandidateQualityCaseResult) -> Bool)
      -> Double
    {
      count == 0
        ? 0
        : Double(results.filter(predicate).count) / count
    }
    let metrics = CandidateQualityMetrics(
      date: Date(),
      caseCount: results.count,
      passCount: results.filter { $0.passed }.count,
      top1: rate { ($0.rank ?? Int.max) <= 1 },
      top5: rate { ($0.rank ?? Int.max) <= 5 },
      top10: rate { ($0.rank ?? Int.max) <= 10 },
      junkAt10: top10SlotTotal == 0
        ? 0
        : Double(forbiddenHitTotal) / Double(top10SlotTotal),
      mrr: count == 0 ? 0 : results.reduce(0.0) { sum, result in
        sum + (result.rank.map { 1.0 / Double($0) } ?? 0)
      } / count,
      mode: full ? "full" : "quick",
      evalPipeline: "display-v2-device",
      rawTop1: rate { ($0.rawRank ?? Int.max) <= 1 },
      rawTop5: rate { ($0.rawRank ?? Int.max) <= 5 },
      rawTop10: rate { ($0.rawRank ?? Int.max) <= 10 },
      rawMrr: count == 0 ? 0 : results.reduce(0.0) { sum, result in
        sum + (result.rawRank.map { 1.0 / Double($0) } ?? 0)
      } / count)
    return .success(CandidateQualityLastRun(
      metrics: metrics, results: results,
      diagnostic: CandidateQualityDiagnostic(
        directorySource: wasRunning ? "已运行会话" : pair.source,
        schemaId: schemaId,
        prismFound: prismFound,
        probeInput: probeCase.input,
        probeEcho: probeResult.echo,
        probeTopCandidates: probeResult.top,
        emptyCandidateCases: emptyCandidateCases,
        tierTableLoaded: tierTableLoaded,
        elapsedSeconds: Date()
          .timeIntervalSince(runStartedAt))))
  }

  /// 临时用户目录: 复制 sandbox 用户数据, 排除
  /// *.userdb* (学习数据) 与 installation.yaml。
  /// 复制失败返回 nil, 调用方回退真实目录 (仍不选词)。
  private static func makeTemporaryUserDirectory(
    source: URL
  ) -> URL? {
    let destination = FileManager.default.temporaryDirectory
      .appendingPathComponent(
        "qizi-candidate-quality-\(UUID().uuidString)",
        isDirectory: true)
    let fileManager = FileManager.default
    guard let enumerator = fileManager.enumerator(
      at: source,
      includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles])
    else { return nil }
    do {
      try fileManager.createDirectory(
        at: destination, withIntermediateDirectories: true)
      for case let url as URL in enumerator {
        let name = url.lastPathComponent
        let isDirectory = (try? url.resourceValues(
          forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        if name.contains(".userdb") || name == "installation.yaml" {
          if isDirectory { enumerator.skipDescendants() }
          continue
        }
        let relative = String(
          url.path.dropFirst(source.path.count + 1))
        let target = destination.appendingPathComponent(relative)
        if isDirectory {
          try fileManager.createDirectory(
            at: target, withIntermediateDirectories: true)
        } else {
          try fileManager.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true)
          try fileManager.copyItem(at: url, to: target)
        }
      }
      return destination
    } catch {
      try? fileManager.removeItem(at: destination)
      return nil
    }
  }
}

// MARK: - 走势小图

private final class CandidateQualitySparklineView: UIView {
  var values: [Double] = [] {
    didSet { setNeedsDisplay() }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isOpaque = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ rect: CGRect) {
    guard values.count >= 2 else { return }
    let inset: CGFloat = 6
    let width = rect.width - inset * 2
    let height = rect.height - inset * 2
    guard width > 0, height > 0 else { return }
    let low = min(values.min() ?? 0, 0)
    let high = max(values.max() ?? 1, low + 0.01)
    func point(_ index: Int) -> CGPoint {
      let x = inset + width * CGFloat(index)
        / CGFloat(values.count - 1)
      let ratio = (values[index] - low) / (high - low)
      return CGPoint(x: x, y: inset + height * CGFloat(1 - ratio))
    }
    let path = UIBezierPath()
    path.move(to: point(0))
    for index in 1..<values.count {
      path.addLine(to: point(index))
    }
    SettingsAppearance.ink.setStroke()
    path.lineWidth = 2
    path.lineJoinStyle = .round
    path.lineCapStyle = .round
    path.stroke()
    SettingsAppearance.ink.setFill()
    for index in values.indices {
      let center = point(index)
      UIBezierPath(ovalIn: CGRect(
        x: center.x - 3, y: center.y - 3,
        width: 6, height: 6)).fill()
    }
  }
}

// MARK: - 页面

final class CandidateQualityViewController: NibLessViewController {
  private let contentStack = UIStackView()
  private let runner = CandidateQualityRunner()
  private var history: [CandidateQualityMetrics] = []
  private var lastRun: CandidateQualityLastRun?
  private var isRunning = false
  private var progressDone = 0
  private var runStartedAt: Date?
  private var progressTotal = 0
  private var errorText: String?
  /// nil = 还没手动展开/收起过, 用默认 (有失败的组展开)。
  private var expandedGroups: Set<String>?
  private var fullMode = false
  private var datasetCounts: [String: Int] = [:]
  private weak var progressView: UIProgressView?
  private weak var progressLabel: UILabel?

  private static let categoryOrder = [
    "short_exact", "sentence_proxy", "t9",
    "professional", "ambiguity_forbidden", "user_stats",
  ]
  private static let categoryTitles = [
    "short_exact": "短词",
    "sentence_proxy": "长句代理",
    "t9": "T9 数字",
    "professional": "专业词",
    "ambiguity_forbidden": "歧义与垃圾名单",
    "user_stats": "你的选词",
  ]

  override func loadView() {
    title = "候选质量"
    let root = UIView()
    root.backgroundColor = SettingsAppearance.pageBackgroundColor

    let scrollView = UIScrollView()
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.showsVerticalScrollIndicator = false
    root.addSubview(scrollView)

    contentStack.axis = .vertical
    contentStack.spacing = 20
    contentStack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(contentStack)

    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: root.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),

      contentStack.topAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
      contentStack.bottomAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
      contentStack.leadingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
      contentStack.trailingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
      contentStack.widthAnchor.constraint(
        equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
    ])
    view = root
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    history = CandidateQualityStore.loadHistory()
    lastRun = CandidateQualityStore.loadLastRun()
    refreshDatasetCounts()
    render()
  }

  // MARK: 动作

  private func refreshDatasetCounts() {
    let cases = CandidateQualityStore.loadDataset(full: fullMode)
      ?? []
    datasetCounts = Dictionary(
      grouping: cases, by: { $0.category }
    ).mapValues { $0.count }
  }

  @objc private func modeChanged(_ sender: UISegmentedControl) {
    fullMode = sender.selectedSegmentIndex == 1
    refreshDatasetCounts()
    render()
  }

  @objc private func runTapped() {
    guard !isRunning else { return }
    isRunning = true
    errorText = nil
    progressDone = 0
    progressTotal = fullMode ? 5000 : 1000
    runStartedAt = Date()
    render()
    runner.run(full: fullMode, progress: { [weak self] done, total in
      guard let self, self.isRunning else { return }
      self.progressDone = done
      self.progressTotal = total
      // 只更新进度控件, 不整页重建 (逐例卡重建会卡)。
      self.progressView?.progress = total > 0
        ? Float(done) / Float(total) : 0
      // ETA 按已跑均速估; 超过 3 分钟明示异常可取消
      // 导出诊断, 不许无声卡着 (build-236 教训)。
      var etaText = ""
      if done > 0, let started = self.runStartedAt {
        let elapsed = Date().timeIntervalSince(started)
        let eta = elapsed / Double(done)
          * Double(max(total - done, 0))
        etaText = " · 已用 \(Int(elapsed)) 秒"
          + " · 预计还需约 \(Int(eta.rounded())) 秒"
        if elapsed > 180, done < total / 2 {
          etaText += " (异常慢, 可取消后把这行发我)"
        }
      }
      self.progressLabel?.text =
        "正在跑 \(done)/\(total) 例\(etaText), 可以取消。"
    }, completion: { [weak self] result in
      guard let self else { return }
      self.isRunning = false
      switch result {
      case .success(let run):
        self.history = CandidateQualityStore.save(run)
        self.lastRun = run
        self.expandedGroups = nil
        self.errorText = nil
      case .failure(let error):
        self.errorText = error.localizedDescription
      }
      self.render()
    })
  }

  @objc private func cancelTapped() {
    runner.cancel()
  }

  /// 导出最近一次评测报告 JSON 走系统分享 (发 Muse
  /// 分析逐例失败)。失败 = 名次不是 1 或黑名单命中。
  @objc private func exportTapped(_ sender: UIButton) {
    guard let lastRun else { return }
    let failures = lastRun.results.filter {
      $0.rank != 1 || !$0.forbiddenHits.isEmpty
        || !($0.forbiddenFirstHits ?? []).isEmpty
    }
    let report = CandidateQualityExportReport(
      exportedAt: Date(),
      build: CandidateQualityStore.loadChangelog()?.build,
      mode: Self.modeKey(lastRun.metrics),
      metrics: lastRun.metrics,
      diagnostic: lastRun.diagnostic,
      failureCount: failures.count,
      failures: failures,
      results: lastRun.results)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(report) else {
      errorText = "报告生成失败, 再跑一次评测后重试导出。"
      render()
      return
    }
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let fileURL = FileManager.default.temporaryDirectory
      .appendingPathComponent(
        "qizi-candidate-quality-\(formatter.string(from: Date())).json")
    do {
      try data.write(to: fileURL, options: .atomic)
    } catch {
      errorText = "报告写文件失败: \(error.localizedDescription)"
      render()
      return
    }
    let activity = UIActivityViewController(
      activityItems: [fileURL], applicationActivities: nil)
    activity.popoverPresentationController?.sourceView = sender
    activity.popoverPresentationController?.sourceRect = sender.bounds
    present(activity, animated: true)
  }

  /// 档位键: mode 缺失的旧记录按例数推断。
  static func modeKey(_ metrics: CandidateQualityMetrics) -> String {
    metrics.mode ?? (metrics.caseCount >= 5000 ? "full" : "quick")
  }

  @objc private func groupHeaderTapped(_ sender: UIControl) {
    let category = Self.categoryOrder[sender.tag]
    var expanded = expandedGroups ?? defaultExpandedGroups()
    if expanded.contains(category) {
      expanded.remove(category)
    } else {
      expanded.insert(category)
    }
    expandedGroups = expanded
    render()
  }

  private func defaultExpandedGroups() -> Set<String> {
    guard let lastRun else { return [] }
    return Set(lastRun.results.filter { !$0.passed }
      .map { $0.category })
  }

  // MARK: 渲染

  private func render() {
    for subview in contentStack.arrangedSubviews {
      contentStack.removeArrangedSubview(subview)
      subview.removeFromSuperview()
    }
    contentStack.addArrangedSubview(makeSummaryCard())
    if let diagnostic = lastRun?.diagnostic {
      contentStack.addArrangedSubview(
        makeDiagnosticCard(diagnostic))
    }
    if let metrics = lastRun?.metrics {
      contentStack.addArrangedSubview(makeMetricGrid(metrics))
    }
    if let changelog = CandidateQualityStore.loadChangelog() {
      contentStack.addArrangedSubview(makeChangelogCard(changelog))
    }
    if let lastRun {
      contentStack.addArrangedSubview(makeJunkCard(lastRun))
      contentStack.addArrangedSubview(makeCasesCard(lastRun))
    }
    contentStack.addArrangedSubview(makeFooterNote())
  }

  private func makeDiagnosticCard(
    _ diagnostic: CandidateQualityDiagnostic
  ) -> UIView {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 6
    stack.addArrangedSubview(makeLabel(
      "引擎诊断", font: SettingsAppearance.sectionFont,
      color: SettingsAppearance.ink3))
    stack.addArrangedSubview(makeLabel(
      "目录 \(diagnostic.directorySource) · 方案 \(diagnostic.schemaId) · prism \(diagnostic.prismFound ? "有" : "无") · 空候选 \(diagnostic.emptyCandidateCases) 例 · 分级表 \(diagnostic.tierTableLoaded == true ? "已加载" : "未加载 (分级门未生效)") · 口径 显示序 · 版本 \(AppInfo.appVersion)",
      font: SettingsAppearance.rowSecondaryFont,
      color: SettingsAppearance.ink2))
    stack.addArrangedSubview(makeLabel(
      "探针输入 \(diagnostic.probeInput), 引擎回显 '\(diagnostic.probeEcho)', 原始前三: \(diagnostic.probeTopCandidates.joined(separator: " / "))",
      font: SettingsAppearance.rowSecondaryFont,
      color: SettingsAppearance.ink2))
    return makeCard(stack, padding: 16)
  }

  /// 只与同档位上一次比 (2026-12-24: 1000 例 56.5%
  /// 与 5000 例 61.6% 跨档比出 +5.1 是假进步, 两档
  /// 用例构成不同不可比)。历史末条即当前 lastRun,
  /// 往前找第一条同档的。
  private var previousMetrics: CandidateQualityMetrics? {
    guard let current = lastRun?.metrics else { return nil }
    let mode = Self.modeKey(current)
    return history.dropLast().last {
      Self.modeKey($0) == mode
        && $0.evalPipeline == current.evalPipeline
    }
  }

  /// 同档位历史 (走势图同口径, 不混档)。
  private var sameModeHistory: [CandidateQualityMetrics] {
    guard let current = lastRun?.metrics else { return history }
    let mode = Self.modeKey(current)
    return history.filter {
      Self.modeKey($0) == mode
        && $0.evalPipeline == current.evalPipeline
    }
  }

  private func makeSummaryCard() -> UIView {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 10

    stack.addArrangedSubview(makeLabel(
      "显示序首选命中率 Top1", font: SettingsAppearance.sectionFont,
      color: SettingsAppearance.ink3))
    if let metrics = lastRun?.metrics {
      stack.addArrangedSubview(makeLabel(
        percentText(metrics.top1),
        font: SettingsAppearance.scaledFont(
          ofSize: 40, textStyle: .largeTitle),
        color: SettingsAppearance.ink))
      stack.addArrangedSubview(makeLabel(
        verdictText(metrics),
        font: SettingsAppearance.rowSecondaryFont,
        color: SettingsAppearance.ink2))
      stack.addArrangedSubview(makeLabel(
        "上次运行 \(dateText(metrics.date)) · \(metrics.caseCount) 例 · 通过 \(metrics.passCount) 例 (名次≤5 且前十无垃圾词)",
        font: SettingsAppearance.sectionFont,
        color: SettingsAppearance.ink3))
    } else {
      stack.addArrangedSubview(makeLabel(
        "还没跑过",
        font: SettingsAppearance.scaledFont(
          ofSize: 28, textStyle: .title1),
        color: SettingsAppearance.ink))
      stack.addArrangedSubview(makeLabel(
        "点下面按钮, 在本机引擎上实测一遍。快速 1000 例日常看, 完整 5000 例含你统计里选过的词。跑的过程中不选词、不上屏, 不影响你的学习数据。",
        font: SettingsAppearance.rowSecondaryFont,
        color: SettingsAppearance.ink2))
    }

    if let errorText {
      stack.addArrangedSubview(makeLabel(
        errorText, font: SettingsAppearance.rowSecondaryFont,
        color: .systemRed))
    }

    if !isRunning {
      let segmented = UISegmentedControl(items: [
        "快速 1000 例", "完整 5000 例",
      ])
      segmented.selectedSegmentIndex = fullMode ? 1 : 0
      segmented.addTarget(
        self, action: #selector(modeChanged(_:)),
        for: .valueChanged)
      stack.addArrangedSubview(segmented)
      let countsText = Self.categoryOrder.compactMap { category in
        datasetCounts[category].map {
          "\(Self.categoryTitles[category] ?? category) \($0)"
        }
      }.joined(separator: " · ")
      if !countsText.isEmpty {
        stack.addArrangedSubview(makeLabel(
          countsText, font: SettingsAppearance.sectionFont,
          color: SettingsAppearance.ink3))
      }
    }

    if isRunning {
      let progressView = UIProgressView(progressViewStyle: .default)
      progressView.progressTintColor = SettingsAppearance.ink
      progressView.trackTintColor =
        SettingsAppearance.capsuleBackgroundColor
      progressView.progress = progressTotal > 0
        ? Float(progressDone) / Float(progressTotal) : 0
      stack.addArrangedSubview(progressView)
      self.progressView = progressView
      let progressLabel = makeLabel(
        "正在跑 \(progressDone)/\(progressTotal) 例…逐键喂引擎, 可能要一会儿, 可以取消。",
        font: SettingsAppearance.sectionFont,
        color: SettingsAppearance.ink3)
      stack.addArrangedSubview(progressLabel)
      self.progressLabel = progressLabel
      stack.addArrangedSubview(makeActionButton(
        title: "取消", filled: false,
        action: #selector(cancelTapped)))
    } else {
      stack.addArrangedSubview(makeActionButton(
        title: lastRun == nil
          ? "开始评测 (\(fullMode ? 5000 : 1000) 例)"
          : "再跑一次 (\(fullMode ? 5000 : 1000) 例)",
        filled: true, action: #selector(runTapped)))
      if lastRun != nil {
        stack.addArrangedSubview(makeActionButton(
          title: "导出报告 (JSON, 发给 Muse 分析)",
          filled: false, action: #selector(exportTapped(_:))))
      }
    }
    return makeCard(stack, padding: 20)
  }

  private func verdictText(
    _ metrics: CandidateQualityMetrics
  ) -> String {
    var text = "显示序 (真机看到的顺序) 第一个就是想要的词占 \(percentText(metrics.top1))"
      + (metrics.rawTop1.map {
        ", 原始引擎序 \(percentText($0))"
      } ?? "")
      + "; "
      + "前十里黑名单垃圾词占 \(percentText(metrics.junkAt10)) (只数标记黑名单, 0% 不代表没垃圾)。"
    if let previous = previousMetrics {
      let delta = (metrics.top1 - previous.top1) * 100
      if abs(delta) < 0.05 {
        text += "首选命中与同档上次基本持平。"
      } else if delta > 0 {
        text += String(
          format: "首选命中比同档上次高 %.1f 个百分点。", delta)
      } else {
        text += String(
          format: "首选命中比同档上次低 %.1f 个百分点, 看下面逐例失败找原因。",
          -delta)
      }
    }
    return text
  }

  private func makeMetricGrid(
    _ metrics: CandidateQualityMetrics
  ) -> UIView {
    let previous = previousMetrics
    let cards: [(String, String, String, String?)] = [
      ("Top1 首选 (显示序)", percentText(metrics.top1),
       "真机候选栏第一个就是想要的词"
         + (metrics.rawTop1.map {
           "; 原始引擎序 \(percentText($0))"
         } ?? ""), previous.map {
         percentTrend(metrics.top1, $0.top1, lowerIsBetter: false)
       }),
      ("Top5 前五", percentText(metrics.top5),
       "想要的词进前五个, 首屏基本能选到", previous.map {
         percentTrend(metrics.top5, $0.top5, lowerIsBetter: false)
       }),
      ("Top10 前十", percentText(metrics.top10),
       "想要的词进前十个, 展开前能找到", previous.map {
         percentTrend(metrics.top10, $0.top10, lowerIsBetter: false)
       }),
      ("Junk@10 黑名单占比", percentText(metrics.junkAt10),
       "只数前十里命中标记黑名单的比例, 越低越好; 0% 不代表没垃圾, 未标记的垃圾看下面嫌疑与逐例", previous.map {
         percentTrend(
           metrics.junkAt10, $0.junkAt10, lowerIsBetter: true)
       }),
    ]
    let grid = UIStackView()
    grid.axis = .vertical
    grid.spacing = 12
    for rowStart in stride(from: 0, to: cards.count, by: 2) {
      let row = UIStackView()
      row.axis = .horizontal
      row.spacing = 12
      row.distribution = .fillEqually
      for index in rowStart..<min(rowStart + 2, cards.count) {
        let card = cards[index]
        row.addArrangedSubview(makeMetricCard(
          title: card.0, value: card.1,
          explanation: card.2, trend: card.3))
      }
      grid.addArrangedSubview(row)
    }
    // MRR 宽卡 + 历次 Top1 走势。
    let mrrStack = UIStackView()
    mrrStack.axis = .vertical
    mrrStack.spacing = 6
    mrrStack.addArrangedSubview(makeLabel(
      "MRR 平均倒数名次", font: SettingsAppearance.sectionFont,
      color: SettingsAppearance.ink3))
    mrrStack.addArrangedSubview(makeLabel(
      String(format: "%.3f", metrics.mrr),
      font: SettingsAppearance.scaledFont(
        ofSize: 28, textStyle: .title1),
      color: SettingsAppearance.ink))
    mrrStack.addArrangedSubview(makeLabel(
      "把每例名次取倒数再平均, 越接近 1 说明想要的词整体排得越靠前。",
      font: SettingsAppearance.sectionFont,
      color: SettingsAppearance.ink3))
    if let previous {
      mrrStack.addArrangedSubview(makeLabel(
        valueTrend(metrics.mrr, previous.mrr),
        font: SettingsAppearance.sectionFont,
        color: SettingsAppearance.ink2))
    }
    if sameModeHistory.count >= 2 {
      let sparkline = CandidateQualitySparklineView()
      sparkline.values = sameModeHistory.map { $0.top1 }
      sparkline.heightAnchor.constraint(
        equalToConstant: 44).isActive = true
      sparkline.accessibilityLabel =
        "同档位历次首选命中率走势, 共 \(sameModeHistory.count) 次"
      mrrStack.addArrangedSubview(sparkline)
      mrrStack.addArrangedSubview(makeLabel(
        "历次 Top1 走势 (同档位最近 \(sameModeHistory.count) 次)",
        font: SettingsAppearance.sectionFont,
        color: SettingsAppearance.ink3))
    } else {
      mrrStack.addArrangedSubview(makeLabel(
        "再跑一次后这里会画历次走势。",
        font: SettingsAppearance.sectionFont,
        color: SettingsAppearance.ink3))
    }
    grid.addArrangedSubview(makeCard(mrrStack, padding: 16))
    return grid
  }

  private func makeMetricCard(
    title: String, value: String,
    explanation: String, trend: String?
  ) -> UIView {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 6
    stack.addArrangedSubview(makeLabel(
      title, font: SettingsAppearance.sectionFont,
      color: SettingsAppearance.ink3))
    stack.addArrangedSubview(makeLabel(
      value,
      font: SettingsAppearance.scaledFont(
        ofSize: 28, textStyle: .title1),
      color: SettingsAppearance.ink))
    stack.addArrangedSubview(makeLabel(
      explanation, font: SettingsAppearance.sectionFont,
      color: SettingsAppearance.ink3))
    if let trend {
      stack.addArrangedSubview(makeLabel(
        trend, font: SettingsAppearance.sectionFont,
        color: SettingsAppearance.ink2))
    }
    return makeCard(stack, padding: 16)
  }

  private func makeChangelogCard(
    _ changelog: CandidateQualityChangelog
  ) -> UIView {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 12
    stack.addArrangedSubview(makeLabel(
      "本版改动 (\(AppInfo.appVersion))",
      font: SettingsAppearance.rowTitleFont,
      color: SettingsAppearance.ink))
    let sections: [(String, [String])] = [
      ("本版改了什么", changelog.changed),
      ("已验证有效", changelog.verified),
      ("未验证", changelog.unverified),
    ]
    for (title, items) in sections where !items.isEmpty {
      stack.addArrangedSubview(makeLabel(
        title, font: SettingsAppearance.sectionFont,
        color: SettingsAppearance.ink3))
      for item in items {
        stack.addArrangedSubview(makeLabel(
          "· \(item)",
          font: SettingsAppearance.rowSecondaryFont,
          color: SettingsAppearance.ink2))
      }
    }
    return makeCard(stack, padding: 20)
  }

  private func makeJunkCard(
    _ run: CandidateQualityLastRun
  ) -> UIView {
    // 本次命中的 forbidden (前十) + forbiddenFirst (首位)
    // 聚合: 词 -> 次数 + 一例。
    var counts: [String: Int] = [:]
    var examples: [String: CandidateQualityCaseResult] = [:]
    for result in run.results {
      for hit in result.forbiddenHits
        + (result.forbiddenFirstHits ?? []) {
        counts[hit, default: 0] += 1
        if examples[hit] == nil { examples[hit] = result }
      }
    }
    let suspects = counts.sorted {
      $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key
    }
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 10
    stack.addArrangedSubview(makeLabel(
      "黑名单垃圾嫌疑 (本次前十命中)",
      font: SettingsAppearance.rowTitleFont,
      color: SettingsAppearance.ink))
    if suspects.isEmpty {
      stack.addArrangedSubview(makeLabel(
        "本次前十里没有命中标记黑名单。这只说明黑名单没被触发, 不代表候选里没垃圾——未标记的垃圾要看逐例失败的前十候选。",
        font: SettingsAppearance.rowSecondaryFont,
        color: SettingsAppearance.ink2))
    } else {
      for (word, count) in suspects.prefix(20) {
        let example = examples[word]
        let detail = example.map {
          "例: \($0.pinyin.isEmpty ? $0.input : $0.pinyin) 想要「\($0.expected)」时混进前十"
        } ?? ""
        stack.addArrangedSubview(makeLabel(
          "✕ \(word) · \(count) 次\(detail.isEmpty ? "" : " · \(detail)")",
          font: SettingsAppearance.rowSecondaryFont,
          color: SettingsAppearance.ink2))
      }
      if suspects.count > 20 {
        stack.addArrangedSubview(makeLabel(
          "另有 \(suspects.count - 20) 个嫌疑词未列出。",
          font: SettingsAppearance.sectionFont,
          color: SettingsAppearance.ink3))
      }
    }
    return makeCard(stack, padding: 20)
  }

  private func makeCasesCard(
    _ run: CandidateQualityLastRun
  ) -> UIView {
    let expanded = expandedGroups ?? defaultExpandedGroups()
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 4
    stack.addArrangedSubview(makeLabel(
      "逐例明细 (失败在前, 每组最多列 50 例失败)",
      font: SettingsAppearance.rowTitleFont,
      color: SettingsAppearance.ink))
    for (index, category) in Self.categoryOrder.enumerated() {
      let group = run.results.filter { $0.category == category }
      guard !group.isEmpty else { continue }
      let passed = group.filter { $0.passed }.count
      let isExpanded = expanded.contains(category)
      let header = UIControl()
      header.tag = index
      header.accessibilityTraits = .button
      header.accessibilityLabel =
        "\(Self.categoryTitles[category] ?? category), 通过 \(passed)/\(group.count), \(isExpanded ? "收起" : "展开")"
      let headerLabel = makeLabel(
        "\(isExpanded ? "▾" : "▸") \(Self.categoryTitles[category] ?? category) · 通过 \(passed)/\(group.count)",
        font: SettingsAppearance.rowSecondaryFont,
        color: SettingsAppearance.ink)
      headerLabel.translatesAutoresizingMaskIntoConstraints = false
      headerLabel.isUserInteractionEnabled = false
      header.addSubview(headerLabel)
      NSLayoutConstraint.activate([
        headerLabel.topAnchor.constraint(
          equalTo: header.topAnchor, constant: 12),
        headerLabel.bottomAnchor.constraint(
          equalTo: header.bottomAnchor, constant: -12),
        headerLabel.leadingAnchor.constraint(
          equalTo: header.leadingAnchor),
        headerLabel.trailingAnchor.constraint(
          lessThanOrEqualTo: header.trailingAnchor),
        header.heightAnchor.constraint(
          greaterThanOrEqualToConstant: 44),
      ])
      header.addTarget(
        self, action: #selector(groupHeaderTapped(_:)),
        for: .touchUpInside)
      stack.addArrangedSubview(header)
      guard isExpanded else { continue }
      let failures = group.filter { !$0.passed }
      if failures.isEmpty {
        stack.addArrangedSubview(makeLabel(
          "本组全部通过。",
          font: SettingsAppearance.sectionFont,
          color: SettingsAppearance.ink3))
      }
      for result in failures.prefix(50) {
        stack.addArrangedSubview(makeCaseRow(result))
      }
      if failures.count > 50 {
        stack.addArrangedSubview(makeLabel(
          "另有 \(failures.count - 50) 例失败未列出 (指标已全量统计)。",
          font: SettingsAppearance.sectionFont,
          color: SettingsAppearance.ink3))
      }
    }
    return makeCard(stack, padding: 20)
  }

  private func makeCaseRow(
    _ result: CandidateQualityCaseResult
  ) -> UIView {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 6
    let inputText = result.pinyin.isEmpty
      ? result.input : "\(result.pinyin) (\(result.input))"
    let rankText = result.rank.map { "第 \($0) 名" } ?? "前 40 没有"
    let titleRow = UIStackView(arrangedSubviews: [
      makeLabel(
        "想要「\(result.expected)」· \(inputText)",
        font: SettingsAppearance.rowSecondaryFont,
        color: SettingsAppearance.ink),
      makeChip(
        rankText,
        danger: !result.passed),
    ])
    titleRow.axis = .horizontal
    titleRow.alignment = .center
    titleRow.spacing = 8
    stack.addArrangedSubview(titleRow)
    if !result.topCandidates.isEmpty {
      let chips = UIStackView()
      chips.axis = .horizontal
      chips.alignment = .center
      chips.spacing = 6
      chips.addArrangedSubview(makeLabel(
        "实际前三", font: SettingsAppearance.sectionFont,
        color: SettingsAppearance.ink3))
      for (offset, candidate) in result.topCandidates.enumerated() {
        chips.addArrangedSubview(makeChip(
          candidate,
          danger: result.forbiddenHits.contains(candidate)
            || (offset == 0
              && (result.forbiddenFirstHits ?? []).contains(candidate))))
      }
      // 尾部弹性占位, chips 靠左不被拉伸。
      let spacer = UIView()
      spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
      chips.addArrangedSubview(spacer)
      stack.addArrangedSubview(chips)
    }
    if !result.forbiddenHits.isEmpty {
      stack.addArrangedSubview(makeLabel(
        "前十混入垃圾词: \(result.forbiddenHits.joined(separator: "、"))",
        font: SettingsAppearance.sectionFont,
        color: .systemRed))
    }
    if let firstHits = result.forbiddenFirstHits, !firstHits.isEmpty {
      stack.addArrangedSubview(makeLabel(
        "首位混入禁首词: \(firstHits.joined(separator: "、")) (应沉到期望词之后)",
        font: SettingsAppearance.sectionFont,
        color: .systemRed))
    }
    let container = UIView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(
        equalTo: container.topAnchor, constant: 8),
      stack.bottomAnchor.constraint(
        equalTo: container.bottomAnchor, constant: -8),
      stack.leadingAnchor.constraint(
        equalTo: container.leadingAnchor),
      stack.trailingAnchor.constraint(
        equalTo: container.trailingAnchor),
    ])
    return container
  }

  private func makeFooterNote() -> UIView {
    makeLabel(
      "口径: 九键方案逐键输入数字串读前 48 个原始候选 (与真机首抓同深) (带注释), 再过与真机同序的确定性显示管线 (全拼分区/词库分级门/准入门/生僻降权/emoji/终局类分区) 得到显示序, 主指标按显示序算, 原始引擎序作次指标并列导出。个人状态层不含 (学习/置顶/上下文/近期/影子短词/常用语), 测的是冷启动显示序; 你打过学过的词真机名次可能更高。分级表在主 App 加载不到时诊断行会明示。Junk@10 = 前十里 forbidden 命中数 / 前十槽位总数; forbiddenFirst 只禁首位; 通过 = 显示序名次≤5 且前十无 forbidden 且首位无 forbiddenFirst。换管线口径的历史不互比。结果只存本机, 历史保留最近 50 次。",
      font: SettingsAppearance.sectionFont,
      color: SettingsAppearance.ink3)
  }

  // MARK: 小部件

  private func makeCard(_ content: UIView, padding: CGFloat) -> UIView {
    let card = UIView()
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
    card.layer.cornerCurve = .continuous
    content.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(content)
    NSLayoutConstraint.activate([
      content.topAnchor.constraint(
        equalTo: card.topAnchor, constant: padding),
      content.bottomAnchor.constraint(
        equalTo: card.bottomAnchor, constant: -padding),
      content.leadingAnchor.constraint(
        equalTo: card.leadingAnchor, constant: padding),
      content.trailingAnchor.constraint(
        equalTo: card.trailingAnchor, constant: -padding),
    ])
    return card
  }

  private func makeLabel(
    _ text: String, font: UIFont, color: UIColor
  ) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = font
    label.adjustsFontForContentSizeCategory = true
    label.textColor = color
    label.numberOfLines = 0
    return label
  }

  private func makeChip(_ text: String, danger: Bool) -> UIView {
    let label = makeLabel(
      danger ? "✕ \(text)" : text,
      font: SettingsAppearance.sectionFont,
      color: danger ? .systemRed : SettingsAppearance.ink2)
    label.numberOfLines = 1
    label.setContentCompressionResistancePriority(
      .required, for: .horizontal)
    let chip = UIView()
    chip.backgroundColor =
      SettingsAppearance.capsuleBackgroundColor
    chip.layer.cornerRadius = 9
    chip.layer.cornerCurve = .continuous
    label.translatesAutoresizingMaskIntoConstraints = false
    chip.addSubview(label)
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(
        equalTo: chip.topAnchor, constant: 4),
      label.bottomAnchor.constraint(
        equalTo: chip.bottomAnchor, constant: -4),
      label.leadingAnchor.constraint(
        equalTo: chip.leadingAnchor, constant: 8),
      label.trailingAnchor.constraint(
        equalTo: chip.trailingAnchor, constant: -8),
      chip.heightAnchor.constraint(
        greaterThanOrEqualToConstant: 26),
    ])
    chip.setContentHuggingPriority(.required, for: .horizontal)
    return chip
  }

  private func makeActionButton(
    title: String, filled: Bool, action: Selector
  ) -> UIButton {
    let button = UIButton(type: .custom)
    var configuration = UIButton.Configuration.plain()
    configuration.title = title
    configuration.baseForegroundColor = filled
      ? SettingsAppearance.onInkTextColor
      : SettingsAppearance.ink
    configuration.background.backgroundColor = filled
      ? SettingsAppearance.ink
      : SettingsAppearance.capsuleBackgroundColor
    configuration.background.cornerRadius = 26
    button.configuration = configuration
    button.titleLabel?.font = SettingsAppearance.rowTitleFont
    button.titleLabel?.adjustsFontForContentSizeCategory = true
    button.heightAnchor.constraint(
      greaterThanOrEqualToConstant: 52).isActive = true
    button.addTarget(self, action: action, for: .touchUpInside)
    return button
  }

  // MARK: 格式化

  private func percentText(_ value: Double) -> String {
    String(format: "%.1f%%", value * 100)
  }

  private func percentTrend(
    _ current: Double, _ previous: Double, lowerIsBetter: Bool
  ) -> String {
    let delta = (current - previous) * 100
    if abs(delta) < 0.05 { return "→ 与上次持平" }
    let improved = lowerIsBetter ? delta < 0 : delta > 0
    let arrow = delta > 0 ? "↑" : "↓"
    return String(
      format: "%@ 比上次 %+.1f 个百分点 (%@)",
      arrow, delta, improved ? "变好" : "变差")
  }

  private func valueTrend(
    _ current: Double, _ previous: Double
  ) -> String {
    let delta = current - previous
    if abs(delta) < 0.0005 { return "→ 与上次持平" }
    return String(
      format: "%@ 比上次 %+.3f (%@)",
      delta > 0 ? "↑" : "↓", delta,
      delta > 0 ? "变好" : "变差")
  }

  private func dateText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_Hans_CN")
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.string(from: date)
  }
}
