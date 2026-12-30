//
//  NineKeyTolerance.swift
//  HamsterKeyboardKit
//
//  智能纠错 (2026-12-27 去容错开关常开; 前身九键自研有界
//  容错 2026-12-22): librime corrector 在九键上
//  组合爆炸 (syncContext avg 588ms/max 16s, watchdog 杀进程),
//  已剥掉只留 26 键; 用户主用九键, 不能没有容错。改走显示层
//  有界方案, 不碰引擎纠错:
//  - 触发: 精确候选弱 (无全覆盖候选/候选太少) 或某键触点
//    明显偏向邻键 (手指够向隔壁, 可能按错一位)。
//  - 变体 (2026-12-27 扩全位置): 任意位邻键替换 (含斜邻)
//    + 任意位删除 + 任意位全数字插入, 约 200-400 个,
//    按音节 unigram 频率 DP (SmartCorrectionData 码桶
//    log 概率) 排序, 只影子查头部 24 个; 强触点方向
//    变体加分。简拼 (声母码) 走常用句表保底注入
//    (SmartCorrectionData.phraseTable), 不靠编辑变体。
//  - 预算: 总耗时 8ms 截止, 变体之间查表停; 单次影子查询
//    与正常按键翻译同量级 (无 corrector 展开)。结果缓存
//    (变体全码 -> 候选), 同串重复组字零查询。
//  - 展示: 追加在精确候选之后 (index=-3), 不越精确候选,
//    与精确同词去重, 最多 4 条。点选时把引擎输入换成变体
//    码再按变体菜单下标选 (与前缀候选同款回放), 学习记在
//    正确码上。
//  局限: 只改一位; 精确候选强且触点不偏时不触发 (正常打字
//  零成本零污染); 缓存不感知 userdb 变化, 进程内有效。
//

import Foundation
import HamsterKit
import OSLog
import RimeKit

extension RimeContext {
  /// 容错候选点选回放信息 (index=-3 候选的 id -> 变体全码/
  /// 变体菜单下标/变体剩余码)。每次 sync 重建, reset 清空。
  struct ToleranceSelection {
    let variantFullInput: String
    let engineIndex: Int
    let variantRemaining: String
    /// 纠错组内排序分: 变体 DP 分 - 影子名次罚;
    /// 简拼表候选固定高分 (声母码命中即强信号)。
    var score: Double = 0
  }

  /// 九键网格坐标 (行, 列): 2/3 在顶行, 1 是符号键不参与。
  private static let nineGridPosition: [Character: (Int, Int)] = [
    "2": (0, 0), "3": (0, 1),
    "4": (1, 0), "5": (1, 1), "6": (1, 2),
    "7": (2, 0), "8": (2, 1), "9": (2, 2),
  ]

  private static func nineGridDigit(row: Int, col: Int) -> Character? {
    nineGridPosition.first { $0.value.0 == row && $0.value.1 == col }?.key
  }

  /// 注释拼音 -> 九键数字串 (字母逐个映射, 非字母丢弃)。
  private static func subtitleDigits(_ subtitle: String?) -> String? {
    guard let subtitle, !subtitle.isEmpty else { return nil }
    let map: [Character: Character] = [
      "a": "2", "b": "2", "c": "2", "d": "3", "e": "3", "f": "3",
      "g": "4", "h": "4", "i": "4", "j": "5", "k": "5", "l": "5",
      "m": "6", "n": "6", "o": "6", "p": "7", "q": "7", "r": "7", "s": "7",
      "t": "8", "u": "8", "v": "8", "w": "9", "x": "9", "y": "9", "z": "9",
    ]
    var digits = ""
    for ch in subtitle.lowercased() where ch.isLetter {
      guard let digit = map[ch] else { return nil }
      digits.append(digit)
    }
    return digits.isEmpty ? nil : digits
  }

  /// 音节码桶 log 概率表 (懒解析 SmartCorrectionData)。
  private static let syllableCodeLogProb: [String: Double] = {
    var table: [String: Double] = [:]
    for pair in SmartCorrectionData.syllableCodeLogProbText
      .split(separator: " ") {
      let parts = pair.split(separator: ":")
      if parts.count == 2, let value = Double(parts[1]) {
        table[String(parts[0])] = value
      }
    }
    return table
  }()

  /// 变体码的音节频率 DP 分: 全覆盖切分的最大
  /// sum log P(音节码桶); 无完整切分时逐位跳过罚
  /// -15/位 (沉底但保持可比)。O(码长 x 6)。
  static func smartCorrectionScore(_ code: String) -> Double {
    let chars = Array(code)
    let n = chars.count
    var best = [Double](repeating: -1e18, count: n + 1)
    best[0] = 0
    for i in 0..<n where best[i] > -1e17 {
      // 跳过一位 (切不出音节的残码)。
      best[i + 1] = max(best[i + 1], best[i] - 15)
      var segment = ""
      for length in 1...6 where i + length <= n {
        segment.append(chars[i + length - 1])
        if let logProb = syllableCodeLogProb[segment] {
          best[i + length] = max(best[i + length], best[i] + logProb)
        }
      }
    }
    return best[n]
  }

  /// 智能纠错变体 (剩余码): 全位置一位编辑——邻键替换
  /// (含斜邻, 错码) / 删除 (多码) / 全数字插入 (漏码,
  /// 插入位只取邻键时正确码常缺席, 必须全数字 2-9)。
  /// 近音 (zh/z、n/ng 等) 在数字码上同为一位编辑
  /// (删/插一位), 由同一变体集覆盖。DP 排序后只取
  /// 头部 24 个影子查询 (停顿轮次封顶, 按键即取消)。
  /// 强触点位朝触点方向的替换变体加分 (手指够向邻键
  /// 的先验), 无触点信号时纯 DP 序。
  static func nineKeyToleranceVariants(
    remaining: String,
    touches: [TouchBiasStore.Touch],
    exactWeak: Bool
  ) -> [String] {
    let chars = Array(remaining)
    guard chars.count >= 3, exactWeak else { return [] }
    var variantSet: Set<String> = []
    var touchBonus: [String: Double] = [:]
    let aligned = touches.count == chars.count
      && zip(touches, chars).allSatisfy { $0.character == String($1) }
    for i in chars.indices {
      // 邻键替换 (八邻域)。
      if let pos = nineGridPosition[chars[i]] {
        for dr in -1...1 {
          for dc in -1...1 where dr != 0 || dc != 0 {
            guard let neighbor = nineGridDigit(
              row: pos.0 + dr, col: pos.1 + dc) else { continue }
            var variant = chars
            variant[i] = neighbor
            let text = String(variant)
            variantSet.insert(text)
            if aligned {
              let dx = touches[i].dx, dy = touches[i].dy
              if max(abs(dx), abs(dy)) > 0.30 {
                let colStep = dx > 0.18 ? 1 : (dx < -0.18 ? -1 : 0)
                let rowStep = dy > 0.18 ? 1 : (dy < -0.18 ? -1 : 0)
                if (dr, dc) == (rowStep, colStep) {
                  touchBonus[text] = 2.0
                } else if dr == 0 && dc == colStep
                            || dc == 0 && dr == rowStep {
                  touchBonus[text] = 1.0
                }
              }
            }
          }
        }
      }
      // 删除一位 (多按)。
      if chars.count >= 4 {
        var variant = chars
        variant.remove(at: i)
        variantSet.insert(String(variant))
      }
    }
    // 插入一位全数字 (漏按)。
    for i in 0...chars.count {
      for digit in "23456789" where !(i < chars.count && chars[i] == digit) {
        var variant = chars
        variant.insert(digit, at: i)
        variantSet.insert(String(variant))
      }
    }
    variantSet.remove(remaining)
    let scored = variantSet.map {
      (code: $0, score: smartCorrectionScore($0) + (touchBonus[$0] ?? 0))
    }
    return scored
      .sorted { $0.score != $1.score ? $0.score > $1.score : $0.code < $1.code }
      .prefix(24)
      .map { $0.code }
  }

  /// 纠错候选常用度加分: A 档真词/句压拼凑垃圾句
  /// (变体 DP 只看音节频率, 分不清天气怎么样与
  /// 天气也德阳这类同码桶拼凑)。
  static func correctionTierBonus(_ text: String) -> Double {
    switch DictTierStore.shared.tier(of: text) {
    case .a: return 2
    case .low: return 0
    case .c: return -2
    case .d: return -4
    }
  }

  /// 简拼常用句表索引: 声母码 -> [(词, 音节串, 全码)],
  /// 表内权重降序即桶内序。懒解析一次 (6091 条)。
  private static let jianpinPhraseIndex:
    [String: [(text: String, subtitle: String, fullCode: String)]] = {
    let digitOf: [Character: Character] = [
      "a": "2", "b": "2", "c": "2", "d": "3", "e": "3", "f": "3",
      "g": "4", "h": "4", "i": "4", "j": "5", "k": "5", "l": "5",
      "m": "6", "n": "6", "o": "6", "p": "7", "q": "7", "r": "7", "s": "7",
      "t": "8", "u": "8", "v": "8", "w": "9", "x": "9", "y": "9", "z": "9",
    ]
    var index: [String: [(text: String, subtitle: String, fullCode: String)]] = [:]
    for line in SmartCorrectionData.phraseTableText.split(separator: "\n") {
      let parts = line.split(separator: "\t")
      guard parts.count == 2 else { continue }
      let syllables = parts[1].split(separator: " ").map(String.init)
      guard syllables.count >= 3,
            syllables.allSatisfy({ !$0.isEmpty }) else { continue }
      var initialCode = ""
      var fullCode = ""
      var valid = true
      for syllable in syllables {
        guard let first = syllable.first, let digit = digitOf[first]
        else { valid = false; break }
        initialCode.append(digit)
        for ch in syllable {
          guard let d = digitOf[ch] else { valid = false; break }
          fullCode.append(d)
        }
        if !valid { break }
      }
      guard valid else { continue }
      index[initialCode, default: []].append(
        (text: String(parts[0]),
         subtitle: syllables.joined(separator: "'"),
         fullCode: fullCode))
    }
    return index
  }()

  /// 简拼保底候选: 剩余码恰为某常用句声母码时注入
  /// 头部至多 4 条 (index=-3 同款, 不越精确)。点选
  /// 回放全码, 验证门按文字核对菜单, 找不到直上屏
  /// 显示文字 (不乱选)。声母码与全码编辑距离大,
  /// 一位编辑变体救不了, 必须走表。
  static func jianpinPhraseCandidates(
    remaining: String
  ) -> [(text: String, subtitle: String, fullCode: String)] {
    // 三字及以上纯声母简拼不注入 (用户 2026-12-28:
    // 九键没人这样写, 短表也删); 两字无歧义简拼
    // 不走本表 (remaining>=3 必为三字以上短语)。
    guard remaining.count >= 3, remaining.count <= 8 else { return [] }
    return Array((jianpinPhraseIndex[remaining] ?? [])
      .filter { $0.text.count < 3 }.prefix(4))
  }

  /// QWERTY 坐标 (行, 列), 26 键邻键判定用。
  private static let qwertyPosition: [Character: (Int, Int)] = {
    var map: [Character: (Int, Int)] = [:]
    for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
      for (col, ch) in letters.enumerated() { map[ch] = (row, col) }
    }
    return map
  }()

  private static func qwertyLetter(row: Int, col: Int) -> Character? {
    qwertyPosition.first { $0.value.0 == row && $0.value.1 == col }?.key
  }

  /// 26 键一位编辑变体 (自研有界, 与九键同预算同触发):
  /// 强触点位邻键替换优先, 其次末两位换位 (打反)、删重复/
  /// 删末位 (多打)、末位邻键替换兜底。最多 6 个。
  static func letterToleranceVariants(
    remaining: String,
    touches: [TouchBiasStore.Touch],
    exactWeak: Bool
  ) -> [String] {
    let chars = Array(remaining)
    guard chars.count >= 4 else { return [] }
    var variants: [String] = []
    var seen: Set<String> = [remaining]
    func add(_ variant: [Character]) {
      guard variants.count < 6 else { return }
      let text = String(variant)
      guard !seen.contains(text), text.count >= 3 else { return }
      seen.insert(text)
      variants.append(text)
    }
    let aligned = touches.count == chars.count
      && zip(touches, chars).allSatisfy { $0.character == String($1) }
    if aligned {
      // 269 编译修复: enumerated/map/filter/sorted 链
      // + 元组推断在 278 行 type-check 超时; 拆显式
      // 类型循环 + if 排序, 序与 268 一致。
      var strong: [(offset: Int, touch: TouchBiasStore.Touch,
                    strength: Double)] = []
      for (offset, touch) in touches.enumerated() {
        let strength: Double = max(abs(touch.dx), abs(touch.dy))
        if strength > 0.30 {
          strong.append((offset: offset, touch: touch,
                         strength: strength))
        }
      }
      strong.sort {
        if $0.strength != $1.strength {
          return $0.strength > $1.strength
        }
        return $0.offset < $1.offset
      }
      for item in strong {
        guard let pos = qwertyPosition[chars[item.offset]] else { continue }
        let colStep = item.touch.dx > 0.18 ? 1 : (item.touch.dx < -0.18 ? -1 : 0)
        let rowStep = item.touch.dy > 0.18 ? 1 : (item.touch.dy < -0.18 ? -1 : 0)
        let steps = abs(item.touch.dx) >= abs(item.touch.dy)
          ? [(0, colStep), (rowStep, colStep)]
          : [(rowStep, 0), (rowStep, colStep)]
        for (dr, dc) in steps where dr != 0 || dc != 0 {
          guard let neighbor = qwertyLetter(row: pos.0 + dr, col: pos.1 + dc)
          else { continue }
          var variant = chars
          variant[item.offset] = neighbor
          add(variant)
        }
      }
    }
    guard exactWeak else { return variants }
    // 末两位换位 (顺序打反)。
    if chars.count >= 4, chars[chars.count - 1] != chars[chars.count - 2] {
      var variant = chars
      variant.swapAt(chars.count - 1, chars.count - 2)
      add(variant)
    }
    // 多打: 删相邻重复位 / 删末位。
    for i in stride(from: chars.count - 1, through: 1, by: -1)
    where chars[i] == chars[i - 1] {
      var variant = chars
      variant.remove(at: i)
      add(variant)
      break
    }
    add(Array(chars.dropLast()))
    // 末位邻键替换兜底。
    if let pos = qwertyPosition[chars[chars.count - 1]] {
      for (dr, dc) in [(0, -1), (0, 1), (-1, 0), (1, 0)] {
        guard let neighbor = qwertyLetter(row: pos.0 + dr, col: pos.1 + dc)
        else { continue }
        var variant = chars
        variant[chars.count - 1] = neighbor
        add(variant)
      }
    }
    return variants
  }

  /// 候选是否全覆盖剩余码: 九键比注释拼音数字串, 26 键
  /// 比注释拼音字母串 (去空格)。
  private static func coversRemaining(subtitle: String?, remaining: String, isNineKey: Bool) -> Bool {
    if isNineKey { return subtitleDigits(subtitle) == remaining }
    guard let subtitle else { return false }
    let letters = subtitle.lowercased().filter { $0.isLetter }
    return letters == remaining
  }

  /// 智能纠错触发判定 (精确可疑): 候选太少/前 10 无
  /// 真全覆盖固然触发; 错码也常恰好切成另一拼凑句
  /// 假全覆盖 (我很忙错码出我和我昂, 注释数字串与
  /// 输入全等)——长码 (>=9) 一律触发 (纠错组排精确
  /// 组后, 真精确首选不被越), 中码 (>=6) 全覆盖候选
  /// 全非 A 档 (拼凑句) 触发。短码精确强零成本。
  /// 279A 强 exact 头: 前 headCount 内有 >=3 字
  /// A 档全覆盖真词 (分级表真加载才认, fail-open
  /// 全 A 时恒 false 不封顶)。长码封顶触发共用:
  /// 纠错组/整音节影子都排 exact 组后或只补替代
  /// 读法, 首选已是真词全覆盖时每键重查不改前排。
  static func hasStrongExactHead(
    exact: [CandidateSuggestion], remaining: String,
    isNineKey: Bool, headCount: Int
  ) -> Bool {
    guard DictTierStore.shared.isTierTableLoaded
    else { return false }
    return exact.prefix(headCount).contains(where: {
      $0.text.count >= 3
        && coversRemaining(
          subtitle: $0.subtitle, remaining: remaining,
          isNineKey: isNineKey)
        && DictTierStore.shared.tier(of: $0.text) == .a
    })
  }

  static func smartCorrectionTriggered(
    exact: [CandidateSuggestion], remaining: String, isNineKey: Bool
  ) -> Bool {
    if exact.count < 5 { return true }
    let covers = exact.prefix(10).filter {
      coversRemaining(
        subtitle: $0.subtitle, remaining: remaining,
        isNineKey: isNineKey)
    }
    if covers.isEmpty { return true }
    // 274: 中码 (<=8) 前 24 有 <=3 字全拼码全覆盖
    // exact (卡顿哈/垃圾词, 垃圾词引擎 rank11 旧
    // prefix10 看不见) 即用户打对了全拼, 不触发
    // 纠错——旧口径 exact 全非 A 档就触发, -3 变体
    // 整排填充前位。>=4 字拼句 exact (喇叭摸了类)
    // 不在此列, 卡爆了类错码纠错照常触发; 长码
    // >=9 照常触发 (假全覆盖拼凑句救援)。
    if remaining.count <= 8,
       exact.prefix(24).contains(where: {
         $0.text.count <= 3
           && coversRemaining(
             subtitle: $0.subtitle, remaining: remaining,
             isNineKey: isNineKey)
       }) {
      return false
    }
    // 279A 长码封顶: 旧 >=9 一律触发, 长句逐键每键
    // 全变体影子查询 (至多 24 变体 x 换入/抓取/恢复),
    // exact 首选已是真词时纠错组只在 exact 后追加
    // 尾部, 不改前排。前 5 有 >=3 字 A 档全覆盖即
    // 不触发 (旧的问题类 intended 已在 exact 前排
    // 不受影响); 天气怎么样类 exact 全覆盖皆拼凑
    // 非 A, 照常触发救援; 错码假全覆盖拼凑句同理。
    if remaining.count >= 9 {
      return !hasStrongExactHead(
        exact: exact, remaining: remaining,
        isNineKey: isNineKey, headCount: 5)
    }
    if remaining.count >= 6,
       covers.allSatisfy({
         DictTierStore.shared.tier(of: $0.text) != .a
       }) {
      return true
    }
    return false
  }

  /// 容错调度 (引擎流水线版): 精确候选已即时上屏,
  /// 影子查询进串行后台引擎队列增量算 (每轮 2 变体),
  /// 主线程只追加结果——单次影子翻译再贵也不掉帧。
  /// 下一键使 generation 过期, 或队列后面已有按键
  /// 积压时, 剩余轮次直接丢弃: 容错永远让位于按键。
  @MainActor
  func scheduleNineKeyTolerance(
    exact: [CandidateSuggestion],
    fullKeys: String,
    remaining: String
  ) {
    toleranceWorkItem?.cancel()
    toleranceWorkItem = nil
    toleranceGeneration += 1
    enginePipeline.setToleranceGeneration(toleranceGeneration)
    let generation = toleranceGeneration
    // 智能纠错常开 (2026-12-27 去容错开关), 触发只由
    // 下面的精确可疑判定把关, 正常打字零成本。
    guard remaining.count >= 3, remaining.count <= 32,
          remaining.allSatisfy({ ($0 >= "2" && $0 <= "9") || ($0 >= "a" && $0 <= "z") })
    else { return }
    // 精确不弱不入队: 容错 op 的 pending 本身会把
    // 下一键拖进异步队列, 强精确时零成本零干扰。
    let isNineKey = remaining.allSatisfy { $0 >= "2" && $0 <= "9" }
    guard Self.smartCorrectionTriggered(
      exact: exact, remaining: remaining, isNineKey: isNineKey)
    else { return }
    toleranceSelections = [:]
    let cache = toleranceCandidateCache
    // 279: epoch 认调度时代数, 让行续排继承同一
    // epoch, 新意图后真取消不冒充新输入纠错。
    let epoch = enginePipeline.currentInputGeneration
    enqueueEngineOperation(
      droppable: true, epoch: epoch,
      background: { [weak self] in
      guard let self else { return }
      self.runSmartCorrectionRounds(
        exact: exact, fullKeys: fullKeys, remaining: remaining,
        generation: generation, variantOffset: 0, cache: cache,
        epoch: epoch)
    }, main: {})
  }

  /// 纠错轮次 (后台引擎队列段): 每轮 2 变体增量追加。
  /// 队列里有展开/续抓等用户 op 时让行续排到队尾,
  /// 不丢弃剩余轮次 (旧实现 pendingOperationCount>1
  /// 直接 return, 长码时 idle prefetch 恒占一位,
  /// 纠错轮次全被丢弃——容错展示命中率低的根因之一);
  /// 按键积压或代数过期才真正放弃 (纠错让位于按键)。
  func runSmartCorrectionRounds(
    exact: [CandidateSuggestion],
    fullKeys: String,
    remaining: String,
    generation: Int,
    variantOffset: Int,
    cache: [String: [(text: String, subtitle: String?, engineIndex: Int)]],
    carriedFresh: [CandidateSuggestion] = [],
    carriedSelections: [UUID: ToleranceSelection] = [:],
    carriedUpdates: [String: [(text: String, subtitle: String?, engineIndex: Int)]] = [:],
    epoch: Int? = nil
  ) {
    var cache = cache
    var variantOffset = variantOffset
    // 263 候选稳定: 纠错轮次先攒后合并, 全部变体
    // 算完才发布一波, 不再每 2 变体一波重排候选栏
    // (打完拼音半秒才稳定的一波来源)。270 审计B:
    // 让行续排时已攒部分随续排携带, 不先发半波。
    var pendingFresh = carriedFresh
    var pendingSelections = carriedSelections
    var pendingUpdates = carriedUpdates
    while true {
      guard enginePipeline.currentToleranceGeneration == generation,
            !enginePipeline.hasNewerKeyWork,
            !enginePipeline.hasUrgentSelection,
            !enginePipeline.hasUrgentClear
      else { return }
      // 本 op + idle prefetch = 2 是常态; 更多说明有
      // 用户 op (展开/续抓) 排队, 续排队尾让行。
      // 270 审计B: 旧实现让行前先 flush 已攒半波、
      // 续排后再发一波, 同输入纠错波数/前排插入
      // 时机随队列状态浮动 (候选跳变一源)。现已攒
      // 部分随续排携带, 全程恒一波发布。
      if enginePipeline.pendingOperationCount > 2 {
        let offset = variantOffset
        let cacheSnapshot = cache
        let freshSnapshot = pendingFresh
        let selectionsSnapshot = pendingSelections
        let updatesSnapshot = pendingUpdates
        enqueueEngineOperation(
          droppable: true, epoch: epoch,
          background: { [weak self] in
          guard let self else { return }
          self.runSmartCorrectionRounds(
            exact: exact, fullKeys: fullKeys, remaining: remaining,
            generation: generation, variantOffset: offset,
            cache: cacheSnapshot,
            carriedFresh: freshSnapshot,
            carriedSelections: selectionsSnapshot,
            carriedUpdates: updatesSnapshot,
            epoch: epoch)
        }, main: {})
        return
      }
      let result = computeToleranceCandidates(
        exact: exact, fullKeys: fullKeys, remaining: remaining,
        variantOffset: variantOffset, variantLimit: 2, cache: cache)
      cache.merge(result.cacheUpdates) { _, new in new }
      pendingFresh.append(contentsOf: result.candidates)
      for (key, value) in result.selections {
        pendingSelections[key] = value
      }
      for (key, value) in result.cacheUpdates {
        pendingUpdates[key] = value
      }
      variantOffset += 2
      let exhausted = variantOffset >= result.totalVariants
      // 270 审计B: 删 200ms 总预算截断。旧预算到点
      // 发已攒部分并丢弃剩余变体, 同输入纠错集随
      // 变体耗时/负载浮动 (慢时 intended 变体没查到、
      // 快时在表内, 两次打开前排不同)。变体表本身
      // 有界 (九键头部 24 / 26 键 6, 每轮 2 个、每轮
      // 影子查询封顶 2), 终点只由变体表决定; 按键
      // 积压仍在轮间整单放弃让位于按键 (下一版快照
      // 重算), 单轮阻塞至多 2 变体。代价: 极端慢
      // 变体时纠错波到达更晚, 看 toleranceShown 与
      // settle 波次统计, 不以截断换确定性。
      if exhausted {
        flushSmartCorrectionAccumulated(
          fresh: pendingFresh, selections: pendingSelections,
          updates: pendingUpdates, generation: generation,
          fullKeys: fullKeys)
        return
      }
    }
  }

  /// 攒批后的纠错合并 (后台段调, 主段一次发布一波)。
  func flushSmartCorrectionAccumulated(
    fresh: [CandidateSuggestion],
    selections: [UUID: ToleranceSelection],
    updates: [String: [(text: String, subtitle: String?, engineIndex: Int)]],
    generation: Int, fullKeys: String
  ) {
    guard !fresh.isEmpty || !updates.isEmpty else { return }
    dispatchMainAndWait { [weak self] in
      self?.applySmartCorrectionAccumulatedMain(
        fresh: fresh, selections: selections,
        updates: updates, generation: generation,
        fullKeys: fullKeys)
    }
  }

  /// 278 P0: 纠错缓存落点 (主线程)。单波发布在
  /// 总守卫前先写缓存 (与旧 flush 先写缓存后认
  /// 守卫同语义: 本波不发布, 变体结果仍进缓存,
  /// 同串重打零查询), 再调 apply 时传
  /// cacheAlreadyWritten 防重复写。
  @MainActor
  func writeToleranceCandidateCache(
    _ updates: [String: [(text: String, subtitle: String?, engineIndex: Int)]]
  ) {
    for (key, value) in updates {
      if toleranceCandidateCache.count >= 256 {
        toleranceCandidateCache.removeAll()
      }
      toleranceCandidateCache[key] = value
    }
  }

  /// 278 P0: 纠错合并主线程本体抽出, 旧 flush
  /// (dispatchMainAndWait) 与单波发布 (已在主段)
  /// 共用; 合并/组内序/分区逻辑不变。
  @MainActor
  func applySmartCorrectionAccumulatedMain(
    fresh: [CandidateSuggestion],
    selections: [UUID: ToleranceSelection],
    updates: [String: [(text: String, subtitle: String?, engineIndex: Int)]],
    generation: Int, fullKeys: String,
    cacheAlreadyWritten: Bool = false
  ) {
    if !cacheAlreadyWritten {
      writeToleranceCandidateCache(updates)
    }
    // 276: dispatchMainAndWait 合并绕过 droppable
    // 发布守卫, 自认 urgent/新键/冻结恢复。
    guard toleranceGeneration == generation,
          enginePipeline.appliedInputKeys == fullKeys,
          !enginePipeline.hasUrgentSelection,
          !enginePipeline.hasUrgentClear,
          enginePipeline.bufferedKeyCount == 0,
          expandedFrozenRestoredInput != fullKeys,
          !suggestions.isEmpty
    else { return }
    // 281 前排冻结基准: 纠错迟到合并同样不许
    // 搬动已显示前 5 相对序 (高质量纠错整句
    // 例外插入, 见 freezeFrontFive)。
    let displayedBeforeMerge = suggestions
    let existing = Set(suggestions.map { $0.text })
    var seenFresh = Set<String>()
    let toAppend = fresh.filter {
      !existing.contains($0.text)
        && seenFresh.insert($0.text).inserted
    }
    guard !toAppend.isEmpty else { return }
    for candidate in toAppend {
      if let selection = selections[candidate.id] {
        toleranceSelections[candidate.id] = selection
      }
    }
    // 269 同类扫: 拼接/filter/enumerated/sorted/map
    // 长链拆显式类型循环, 序与 268 一致。
    var correctionIndexed: [(offset: Int,
                             element: CandidateSuggestion)] = []
    var correctionOffset = 0
    for candidate in suggestions + toAppend
    where candidate.index == -3 {
      correctionIndexed.append(
        (offset: correctionOffset, element: candidate))
      correctionOffset += 1
    }
    // 270 影子加权统一 (容错路): 组内序此前只按容错
    // 分, journal 学习不进组——选过多次的纠正词重打
    // 错码仍排容错组尾。强学习 (>=3) 领组、学过
    // (>=1) 次之, 组内再按容错分; 组整体仍排 exact
    // 组后 (终局分区 class3 桶1), 不越 exact。
    let learnedCounts = correctionIndexed.map {
      learnedJournalCountByWord($0.element.text)
    }
    func learnedTier(_ offset: Int) -> Int {
      let count = learnedCounts[offset]
      return count >= 3 ? 0 : (count >= 1 ? 1 : 2)
    }
    correctionIndexed.sort {
      let tierA = learnedTier($0.offset)
      let tierB = learnedTier($1.offset)
      if tierA != tierB { return tierA < tierB }
      if learnedCounts[$0.offset] != learnedCounts[$1.offset] {
        return learnedCounts[$0.offset] > learnedCounts[$1.offset]
      }
      let scoreA: Double =
        toleranceSelections[$0.element.id]?.score ?? 0
      let scoreB: Double =
        toleranceSelections[$1.element.id]?.score ?? 0
      if scoreA != scoreB { return scoreA > scoreB }
      if $0.element.text != $1.element.text {
        return $0.element.text < $1.element.text
      }
      return $0.offset < $1.offset
    }
    var correctionGroup: [CandidateSuggestion] = []
    for item in correctionIndexed {
      correctionGroup.append(item.element)
    }
    let keptCorrection = Array(correctionGroup.prefix(10))
    let keptIDs = Set(keptCorrection.map { $0.id })
    for candidate in correctionGroup
    where !keptIDs.contains(candidate.id) {
      toleranceSelections[candidate.id] = nil
    }
    let baseSuggestions = suggestions.filter {
      $0.index != -3
    }
    let correctionTable = Self.normalizedHighlight(
      Self.enforceFullCoverageBeforePrefix(
        baseSuggestions + keptCorrection,
        preedit: rimeContext?.composition.preedit ?? "",
        pinnedTexts: pinnedCandidateTexts(
          matchingCodes: [fullKeys]),
        remainingKeys: sidebarRemainder(
          fullKeys: fullKeys).remainingKeys,
        exemptTexts: learnedExemptWords(
          matchingCodes: [fullKeys]),
        learnedStrongCounts: learnedStrongCounts(
          matchingCodes: [fullKeys])))
    // 276: enforce 截尾时保留已追加尾表 (同影子合并)。
    let correctionTexts = Set(correctionTable.map { $0.text })
    // 277 分区最后: 纠错尾表追加后整表再过终局
    // 分区, 追加序不许成为显示序。
    let mergedTable = Self.normalizedHighlight(
      Self.enforceFullCoverageBeforePrefix(
        correctionTable + baseSuggestions.filter {
          !correctionTexts.contains($0.text)
        },
        preedit: rimeContext?.composition.preedit ?? "",
        pinnedTexts: pinnedCandidateTexts(
          matchingCodes: [fullKeys]),
        remainingKeys: sidebarRemainder(
          fullKeys: fullKeys).remainingKeys,
        exemptTexts: learnedExemptWords(
          matchingCodes: [fullKeys]),
        learnedStrongCounts: learnedStrongCounts(
          matchingCodes: [fullKeys])))
    // 281: 前排冻结为终局; 同表不发 (旧无条件
    // 赋值多一轮 reload)。
    let frozenTable = Self.normalizedHighlight(
      Self.freezeFrontFive(
        old: displayedBeforeMerge, new: mergedTable,
        preedit: rimeContext?.composition.preedit ?? "",
        remainingKeys: sidebarRemainder(
          fullKeys: fullKeys).remainingKeys,
        exemptTexts: learnedExemptWords(
          matchingCodes: [fullKeys])))
    if !Self.sameCandidateTable(frozenTable, suggestions) {
      suggestions = frozenTable
    }
    alignEngineHighlightToDisplayFirst()
    TypingDiagnostics.noteToleranceShown(count: toAppend.count)
  }

  /// 容错候选计算 (后台引擎队列段, 不碰 MainActor
  /// 状态): 触发判定 + 变体影子查询 (8ms 预算 + 缓存
  /// 快照传入, 新增缓存与回放登记随结果回主线程合并)。
  /// 279A 变体表生成抽出: 整波/整轮只生成一次,
  /// 轮间携带 (旧 compute 每轮重枚举全位置编辑+
  /// DP 评分)。>16 长码分隔符救援变体同旧口径。
  static func smartCorrectionVariants(
    remaining: String, isNineKey: Bool
  ) -> [String] {
    let touches = TouchBiasStore.recent(remaining.count)
    if isNineKey, remaining.count > 16 {
      var variants = nineKeyToleranceVariants(
        remaining: remaining, touches: touches,
        exactWeak: true)
      var rescue = Array(remaining)
      rescue.insert("'", at: rescue.count - 3)
      let rescueText = String(rescue)
      if !variants.contains(rescueText) {
        variants.insert(
          rescueText, at: min(4, variants.count))
      }
      return variants
    }
    return isNineKey
      ? nineKeyToleranceVariants(
          remaining: remaining, touches: touches,
          exactWeak: true)
      : letterToleranceVariants(
          remaining: remaining, touches: touches,
          exactWeak: true)
  }

  func computeToleranceCandidates(
    exact: [CandidateSuggestion],
    fullKeys: String,
    remaining: String,
    variantOffset: Int = 0,
    variantLimit: Int = Int.max,
    cache: [String: [(text: String, subtitle: String?, engineIndex: Int)]],
    precomputedVariants: [String]? = nil
  ) -> (candidates: [CandidateSuggestion], totalVariants: Int,
        selections: [UUID: ToleranceSelection],
        cacheUpdates: [String: [(text: String, subtitle: String?, engineIndex: Int)]]) {
    let isNineKey = remaining.allSatisfy { $0 >= "2" && $0 <= "9" }
    // 智能纠错常开 (2026-12-27 去容错开关), 触发只由
    // 下面的精确可疑判定把关, 正常打字零成本。
    guard remaining.count >= 3, remaining.count <= 32,
          isNineKey || remaining.allSatisfy({ $0 >= "a" && $0 <= "z" }),
          fullKeys.hasSuffix(remaining)
    else { return ([], 0, [:], [:]) }
    // 精确弱: 候选太少, 或前 10 无全覆盖 (注释拼音数字串
    // 恰好吃满剩余码)——打错一位时精确候选多是假完整/部分。
    let exactWeak = Self.smartCorrectionTriggered(
      exact: exact, remaining: remaining, isNineKey: isNineKey)
    guard exactWeak else { return ([], 0, [:], [:]) }
    // 长码 (>16) 同走全位置一位编辑 + DP 排序 (旧版
    // 只查分隔符救援/删除/首邻键共 12 个, 中间位错码
    // 常救不回); 末三码前插分隔符的切分救援保留为
    // 额外变体 (末音节被拆 ba'n 类), 排在 DP 头部之后。
    // 279A: 变体表由调用方整波生成一次携带, 无携带
    // 时在此生成 (旧调度路兼容), 内容/序不变。
    let variants = precomputedVariants
      ?? Self.smartCorrectionVariants(
        remaining: remaining, isNineKey: isNineKey)
    guard !variants.isEmpty else { return ([], 0, [:], [:]) }
    let slice = Array(variants.dropFirst(variantOffset).prefix(variantLimit))
    let shadow = toleranceShadowCandidates(
      variants: slice, exact: exact, fullKeys: fullKeys,
      remaining: remaining, isNineKey: isNineKey,
      maxShadowQueries: 2, cache: cache)
    var candidates = shadow.candidates
    var selections = shadow.selections
    // 简拼保底只在首轮注入 (声母码命中常用句表),
    // 与编辑变体候选同为 index=-3, 同词去重。
    if isNineKey, variantOffset == 0 {
      let committedPrefix = String(fullKeys.dropLast(remaining.count))
      let existing = Set(exact.map { $0.text })
        .union(candidates.map { $0.text })
      for (phraseRank, phrase) in Self.jianpinPhraseCandidates(
        remaining: remaining).enumerated()
      where !existing.contains(phrase.text) {
        let suggestion = CandidateSuggestion(
          index: -3, label: "", text: phrase.text,
          title: phrase.text, isAutocomplete: false,
          subtitle: phrase.subtitle)
        selections[suggestion.id] = ToleranceSelection(
          variantFullInput: committedPrefix + phrase.fullCode,
          engineIndex: 0,
          variantRemaining: phrase.fullCode,
          score: 50 - Double(phraseRank))
        candidates.append(suggestion)
      }
    }
    return (candidates, variants.count,
            selections, shadow.cacheUpdates)
  }

  private func toleranceShadowCandidates(
    variants: [String], exact: [CandidateSuggestion],
    fullKeys: String, remaining: String, isNineKey: Bool,
    maxShadowQueries: Int = 3,
    cache: [String: [(text: String, subtitle: String?, engineIndex: Int)]]
  ) -> (candidates: [CandidateSuggestion],
        selections: [UUID: ToleranceSelection],
        cacheUpdates: [String: [(text: String, subtitle: String?, engineIndex: Int)]]) {
    var selections: [UUID: ToleranceSelection] = [:]
    var cacheUpdates: [String: [(text: String, subtitle: String?, engineIndex: Int)]] = [:]
    let committedPrefix = String(fullKeys.dropLast(remaining.count))
    let exactTexts = Set(exact.map { $0.text })
    var result: [CandidateSuggestion] = []
    var resultTexts: Set<String> = []
    // 270 确定性变体影子: 旧 8ms 预算在变体之间
    // 截断, 查几个变体随负载浮动且部分结果入
    // toleranceCandidateCache 成"确定"结果。终点
    // 只由固定量决定: 结果封顶 4 / 影子查询封顶
    // maxShadowQueries / 变体表本身。每查池深
    // minCount == count 恒定 (下)。
    var queriedEngine = false
    var shadowQueries = 0
    for variant in variants {
      if result.count >= 4 { break }
      // 276: 变体间检查点认新键/点选/重输 (旧只在
      // 轮间查, 一轮 2 变体整段挡 urgent)。中途
      // 放弃的半轮结果由轮间守卫整单丢弃不发布。
      if enginePipeline.hasNewerKeyWork
        || enginePipeline.hasUrgentSelection
        || enginePipeline.hasUrgentClear {
        break
      }
      // 热修复: 影子查询封顶 3 次 (缓存命中不计)。
      if cache[committedPrefix + variant] == nil,
         cacheUpdates[committedPrefix + variant] == nil,
         shadowQueries >= maxShadowQueries { break }
      let variantFull = committedPrefix + variant
      let cached = cacheUpdates[variantFull] ?? cache[variantFull]
      let shadow: [(text: String, subtitle: String?, engineIndex: Int)]
      if let cached {
        shadow = cached
      } else {
        guard Rime.shared.replaceInputKeys(
          variantFull, startPos: 0, count: fullKeys.count) else { break }
        queriedEngine = true
        // 279 检查点加密: 变体换入期间已有新键/点
        // 选时不再抓取本变体 (queriedEngine 已置,
        // 函数尾恢复完整输入后返回, 半轮结果由轮
        // 间守卫整单丢弃不发布、不入缓存)。
        if enginePipeline.shouldPreemptShadow {
          break
        }
        shadowQueries += 1
        let raw = candidateListLimit(index: 0, highlightIndex: -1, count: 6, deadlineMs: 0, minCount: 6, trackFetchEnd: false)
        shadow = raw.prefix(3).map {
          (text: $0.text, subtitle: $0.subtitle, engineIndex: $0.index)
        }
        cacheUpdates[variantFull] = shadow
      }
      for (shadowRank, item) in shadow.enumerated() {
        guard result.count < 4,
              !exactTexts.contains(item.text),
              !resultTexts.contains(item.text),
              // 变体候选也要全覆盖变体码, 否则又是假完整垃圾。
              Self.coversRemaining(subtitle: item.subtitle, remaining: variant.filter { $0 != "'" }, isNineKey: isNineKey)
        else { continue }
        resultTexts.insert(item.text)
        let suggestion = CandidateSuggestion(
          index: -3,
          label: "",
          text: item.text,
          title: item.text,
          isAutocomplete: false,
          subtitle: item.subtitle)
        selections[suggestion.id] = ToleranceSelection(
          variantFullInput: variantFull,
          engineIndex: item.engineIndex,
          variantRemaining: variant,
          score: Self.smartCorrectionScore(
            variant.filter { $0 != "'" })
            - 0.5 * Double(shadowRank)
            + Self.correctionTierBonus(item.text))
        result.append(suggestion)
      }
    }
    if queriedEngine {
      // 恢复精确输入 (不 sync, 显示不变); 恢复失败记日志,
      // 下次 syncContext 按引擎实际输入自我纠正。
      let current = Rime.shared.getInputKeys()
      if current != fullKeys,
         !Rime.shared.replaceInputKeys(fullKeys, startPos: 0, count: current.count) {
        Logger.statistics.error("nine-key tolerance: failed to restore input \"\(fullKeys)\" after shadow query.")
      }
      // 输入已恢复完整串, 主线程缓存的 context 本就是
      // 完整串的, 无需刷新 (后台段不写 MainActor 状态)。
    }
    return (result, selections, cacheUpdates)
  }
}
