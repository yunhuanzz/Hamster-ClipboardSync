//
//  NineKeyTolerance.swift
//  HamsterKeyboardKit
//
//  九键自研有界容错 (2026-12-22): librime corrector 在九键上
//  组合爆炸 (syncContext avg 588ms/max 16s, watchdog 杀进程),
//  已剥掉只留 26 键; 用户主用九键, 不能没有容错。改走显示层
//  有界方案, 不碰引擎纠错:
//  - 触发: 精确候选弱 (无全覆盖候选/候选太少) 或某键触点
//    明显偏向邻键 (手指够向隔壁, 可能按错一位)。
//  - 变体: 最多 6 个一位编辑变体——触点方向邻键替换优先,
//    其次删重复位/删末位 (多按), 弱精确时末位邻键替换与
//    触点方向插入 (漏按)。每个变体影子查引擎取前 3。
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

  /// 生成有界一位编辑变体 (剩余码), 按可信度排序, 最多 6 个。
  /// touches 与 remaining 等长对齐时才用触点方向, 否则只走
  /// 弱精确的通用变体。
  static func nineKeyToleranceVariants(
    remaining: String,
    touches: [TouchBiasStore.Touch],
    exactWeak: Bool
  ) -> [String] {
    let chars = Array(remaining)
    guard chars.count >= 3 else { return [] }
    var variants: [String] = []
    var seen: Set<String> = [remaining]
    func add(_ variant: [Character]) {
      guard variants.count < 6 else { return }
      let text = String(variant)
      guard !seen.contains(text), text.count >= 2 else { return }
      seen.insert(text)
      variants.append(text)
    }
    let aligned = touches.count == chars.count
      && zip(touches, chars).allSatisfy { $0.character == String($1) }
    // 1) 强触点位邻键替换: 偏移主轴方向的邻键最可信,
    //    双轴都强时斜邻键次之。按偏移强度降序。
    if aligned {
      let strong = touches.enumerated()
        .map { (offset: $0.offset, touch: $0.element,
                strength: max(abs($0.element.dx), abs($0.element.dy))) }
        .filter { $0.strength > 0.30 }
        .sorted { $0.strength > $1.strength }
      for item in strong {
        guard let pos = nineGridPosition[chars[item.offset]] else { continue }
        let dx = item.touch.dx, dy = item.touch.dy
        let colStep = dx > 0.18 ? 1 : (dx < -0.18 ? -1 : 0)
        let rowStep = dy > 0.18 ? 1 : (dy < -0.18 ? -1 : 0)
        // 主轴邻键先, 斜邻键后。
        let steps = abs(dx) >= abs(dy)
          ? [(0, colStep), (rowStep, colStep)]
          : [(rowStep, 0), (rowStep, colStep)]
        for (dr, dc) in steps where dr != 0 || dc != 0 {
          guard let neighbor = nineGridDigit(row: pos.0 + dr, col: pos.1 + dc)
          else { continue }
          var variant = chars
          variant[item.offset] = neighbor
          add(variant)
        }
      }
      // 漏按: 强触点位后插入触点方向邻键 (手指落在两键之间,
      // 一次按下可能吞了邻键)。只取最强一位, 防变体膨胀。
      if exactWeak, let item = strong.first,
         let pos = nineGridPosition[chars[item.offset]] {
        let colStep = item.touch.dx > 0.18 ? 1 : (item.touch.dx < -0.18 ? -1 : 0)
        let rowStep = item.touch.dy > 0.18 ? 1 : (item.touch.dy < -0.18 ? -1 : 0)
        if let neighbor = nineGridDigit(row: pos.0 + rowStep, col: pos.1 + colStep),
           rowStep != 0 || colStep != 0 {
          var variant = chars
          variant.insert(neighbor, at: item.offset + 1)
          add(variant)
        }
      }
    }
    guard exactWeak else { return variants }
    // 2) 多按: 删相邻重复位 (连打误触), 从尾部找最近一处。
    if chars.count >= 4 {
      for i in stride(from: chars.count - 1, through: 1, by: -1)
      where chars[i] == chars[i - 1] {
        var variant = chars
        variant.remove(at: i)
        add(variant)
        break
      }
      // 删末位 (尾巴多按一下)。
      add(Array(chars.dropLast()))
    }
    // 3) 末位邻键替换 (最近一次按错最常见, 无触点信号时兜底)。
    if let pos = nineGridPosition[chars[chars.count - 1]] {
      for (dr, dc) in [(0, -1), (0, 1), (-1, 0), (1, 0)] {
        guard let neighbor = nineGridDigit(row: pos.0 + dr, col: pos.1 + dc)
        else { continue }
        var variant = chars
        variant[chars.count - 1] = neighbor
        add(variant)
      }
    }
    return variants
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
      let strong = touches.enumerated()
        .map { (offset: $0.offset, touch: $0.element,
                strength: max(abs($0.element.dx), abs($0.element.dy))) }
        .filter { $0.strength > 0.30 }
        .sorted { $0.strength > $1.strength }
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
    guard UserDefaults.hamster.typoCorrectionEnabled,
          remaining.count >= 3, remaining.count <= 32,
          remaining.allSatisfy({ ($0 >= "2" && $0 <= "9") || ($0 >= "a" && $0 <= "z") })
    else { return }
    // 精确不弱不入队: 容错 op 的 pending 本身会把
    // 下一键拖进异步队列, 强精确时零成本零干扰。
    let isNineKey = remaining.allSatisfy { $0 >= "2" && $0 <= "9" }
    let hasFullCover = exact.prefix(10).contains {
      Self.coversRemaining(
        subtitle: $0.subtitle, remaining: remaining, isNineKey: isNineKey)
    }
    guard exact.count < 5 || !hasFullCover else { return }
    toleranceSelections = [:]
    var cache = toleranceCandidateCache
    enqueueEngineOperation(background: { [weak self] in
      guard let self else { return }
      var variantOffset = 0
      while true {
        // 过期或有按键排在后面: 丢弃剩余容错轮次,
        // 不让影子查询拖住下一键的候选。
        guard self.enginePipeline.currentToleranceGeneration == generation,
              self.enginePipeline.pendingKeyCount == 0,
              self.enginePipeline.pendingOperationCount <= 1
        else { return }
        let result = self.computeToleranceCandidates(
          exact: exact, fullKeys: fullKeys, remaining: remaining,
          variantOffset: variantOffset, variantLimit: 2, cache: cache)
        cache.merge(result.cacheUpdates) { _, new in new }
        let fresh = result.candidates
        let selections = result.selections
        let updates = result.cacheUpdates
        if !fresh.isEmpty || !updates.isEmpty {
          self.dispatchMainAndWait { [weak self] in
            guard let self else { return }
            // 缓存与输入无关, 过期也合并; 候选追加只在
            // 代数仍当前且显示的仍是这段组字时做。
            for (key, value) in updates {
              if self.toleranceCandidateCache.count >= 256 {
                self.toleranceCandidateCache.removeAll()
              }
              self.toleranceCandidateCache[key] = value
            }
            guard self.toleranceGeneration == generation,
                  self.enginePipeline.appliedInputKeys == fullKeys,
                  !self.suggestions.isEmpty
            else { return }
            let existing = Set(self.suggestions.map { $0.text })
            let toAppend = fresh.filter { !existing.contains($0.text) }
            guard !toAppend.isEmpty else { return }
            for candidate in toAppend {
              if let selection = selections[candidate.id] {
                self.toleranceSelections[candidate.id] = selection
              }
            }
            // 容错追加过终局类分区: 容错候选 class3,
            // 不越已核验精确, 也不被准入尾/异读压住;
            // 常用语/置顶按终局规则安置。
            self.suggestions = Self.normalizedHighlight(
              Self.enforceFullCoverageBeforePrefix(
                self.suggestions + toAppend,
                preedit: self.rimeContext?.composition.preedit
                  ?? "",
                pinnedTexts: self.pinnedCandidateTexts(
                  matchingCodes: [fullKeys]),
                remainingKeys: self.sidebarRemainder(
                  fullKeys: fullKeys).remainingKeys,
                exemptTexts: self.learnedExemptWords(
                  matchingCodes: [fullKeys])))
            self.alignEngineHighlightToDisplayFirst()
            TypingDiagnostics.noteToleranceShown(count: toAppend.count)
          }
        }
        variantOffset += 2
        guard variantOffset < result.totalVariants else { return }
      }
    }, main: {})
  }

  /// 容错候选计算 (后台引擎队列段, 不碰 MainActor
  /// 状态): 触发判定 + 变体影子查询 (8ms 预算 + 缓存
  /// 快照传入, 新增缓存与回放登记随结果回主线程合并)。
  func computeToleranceCandidates(
    exact: [CandidateSuggestion],
    fullKeys: String,
    remaining: String,
    variantOffset: Int = 0,
    variantLimit: Int = Int.max,
    cache: [String: [(text: String, subtitle: String?, engineIndex: Int)]]
  ) -> (candidates: [CandidateSuggestion], totalVariants: Int,
        selections: [UUID: ToleranceSelection],
        cacheUpdates: [String: [(text: String, subtitle: String?, engineIndex: Int)]]) {
    let isNineKey = remaining.allSatisfy { $0 >= "2" && $0 <= "9" }
    guard UserDefaults.hamster.typoCorrectionEnabled,
          remaining.count >= 3, remaining.count <= 32,
          isNineKey || remaining.allSatisfy({ $0 >= "a" && $0 <= "z" }),
          fullKeys.hasSuffix(remaining)
    else { return ([], 0, [:], [:]) }
    // 精确弱: 候选太少, 或前 10 无全覆盖 (注释拼音数字串
    // 恰好吃满剩余码)——打错一位时精确候选多是假完整/部分。
    let hasFullCover = exact.prefix(10).contains {
      Self.coversRemaining(subtitle: $0.subtitle, remaining: remaining, isNineKey: isNineKey)
    }
    let exactWeak = exact.count < 5 || !hasFullCover
    // 热修复: 精确不弱直接不跑 (强触点只决定变体顺序,
    // 不再单独触发)——正常打字零容错成本, 边界与用户
    // 拍板的「不卡最重要」一致。
    guard exactWeak else { return ([], 0, [:], [:]) }
    let touches = TouchBiasStore.recent(remaining.count)
    // 长组字末音节被拆 (wo'ye'bu'zhi'dao'zen'me'ba'n,
    // 想打办却切成 ba'n 给把你): 一位编辑变体对长串太贵
    // 且救不了切分, 改影子查询时在末三码前插分隔符,
    // 强制末段按完整音节 (ban) 切, 整句候选随之回来。
    // 变体串含分隔符, coversRemaining 按去分隔符比对。
    if remaining.count > 16 {
      // 长码全位置一位编辑 (微信式容错, 用户例
      // 96932894432693663226 中间一位按错/漏按仍认):
      // 分隔符救援 + 全位置删除 + 全位置邻键替换,
      // 触点强的位置优先, 其余靠后位置优先 (最近按错
      // 最常见), 总变体封顶 12, 影子查询封顶 12 次,
      // 只在停顿 150ms 后跑, 按键路径零成本。
      var variants: [String] = []
      var seen: Set<String> = [remaining]
      func addVariant(_ chars: [Character]) {
        guard variants.count < 12 else { return }
        let text = String(chars)
        guard !seen.contains(text) else { return }
        seen.insert(text)
        variants.append(text)
      }
      var rescue = Array(remaining)
      rescue.insert("'", at: rescue.count - 3)
      addVariant(rescue)
      let chars = Array(remaining)
      let aligned = touches.count == chars.count
        && zip(touches, chars).allSatisfy { $0.character == String($1) }
      var positions = Array(chars.indices.reversed())
      if aligned {
        positions.sort {
          max(abs(touches[$0].dx), abs(touches[$0].dy))
            > max(abs(touches[$1].dx), abs(touches[$1].dy))
        }
      }
      // 删除一位 (多按) 全位置。
      for pos in positions {
        var variant = chars
        variant.remove(at: pos)
        addVariant(variant)
      }
      // 邻键替换一位 (按错邻键) 全位置, 每位取触点方向
      // 邻键或网格邻键首个。
      for pos in positions {
        guard variants.count < 12,
              let grid = Self.nineGridPosition[chars[pos]] else { continue }
        for (dr, dc) in [(0, -1), (0, 1), (-1, 0), (1, 0)] {
          guard let neighbor = Self.nineGridDigit(
            row: grid.0 + dr, col: grid.1 + dc) else { continue }
          var variant = chars
          variant[pos] = neighbor
          addVariant(variant)
          break
        }
      }
      let slice = Array(variants.dropFirst(variantOffset).prefix(variantLimit))
      let shadow = toleranceShadowCandidates(
        variants: slice, exact: exact,
        fullKeys: fullKeys, remaining: remaining, isNineKey: isNineKey,
        maxShadowQueries: 2, budgetMs: 8, cache: cache)
      return (shadow.candidates, variants.count,
              shadow.selections, shadow.cacheUpdates)
    }
    let variants = isNineKey
      ? Self.nineKeyToleranceVariants(
          remaining: remaining, touches: touches, exactWeak: exactWeak)
      : Self.letterToleranceVariants(
          remaining: remaining, touches: touches, exactWeak: exactWeak)
    guard !variants.isEmpty else { return ([], 0, [:], [:]) }
    let slice = Array(variants.dropFirst(variantOffset).prefix(variantLimit))
    let shadow = toleranceShadowCandidates(
      variants: slice, exact: exact, fullKeys: fullKeys,
      remaining: remaining, isNineKey: isNineKey,
      maxShadowQueries: 2, budgetMs: 8, cache: cache)
    return (shadow.candidates, variants.count,
            shadow.selections, shadow.cacheUpdates)
  }

  private func toleranceShadowCandidates(
    variants: [String], exact: [CandidateSuggestion],
    fullKeys: String, remaining: String, isNineKey: Bool,
    maxShadowQueries: Int = 3, budgetMs: Double = 8,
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
    let deadline = Date().addingTimeInterval(budgetMs / 1000)
    var queriedEngine = false
    var shadowQueries = 0
    for variant in variants {
      if result.count >= 4 { break }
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
        // 预算: 变体之间查表, 超 8ms 不再开新影子查询
        // (已查到的照常展示, 按键路径不被拖住)。
        guard Date() < deadline else { break }
        guard Rime.shared.replaceInputKeys(
          variantFull, startPos: 0, count: fullKeys.count) else { break }
        queriedEngine = true
        shadowQueries += 1
        let raw = candidateListLimit(index: 0, highlightIndex: -1, count: 6, deadlineMs: 8, minCount: 3, trackFetchEnd: false)
        shadow = raw.prefix(3).map {
          (text: $0.text, subtitle: $0.subtitle, engineIndex: $0.index)
        }
        cacheUpdates[variantFull] = shadow
      }
      for item in shadow {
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
          variantRemaining: variant)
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
