//
//  PartialWordCandidates.swift
//  HamsterKeyboardKit
//
//  分段选词后的短词优先 (2026-12-22): 长句选掉一段
//  2-3 字词后, 剩余组字的候选不该还是整句候选打头,
//  用户下一步要选的是下一段 2-3 字常用词。做法:
//  对剩余输入的前两个音节做影子查询 (换前缀查引擎
//  再恢复, 与前缀候选/容错同款), 取 2-3 字短词候选
//  (index=-4) 混到候选表最前面, 整句候选随后,
//  展开/翻页列表同样短词在前。点选短词时把引擎
//  输入换成前缀、按下标选词、再把尾巴按键按序入队
//  后台重敲 (不堵主线程), 学习/统计记在段码上。
//
//  触发: 已有分段提交 (preedit 带已选定前导文字) 或
//  整句候选弱 (抓到的候选没有 2-3 字短词), 且剩余
//  至少 4 个音节 / 8 码。影子查询只在后台引擎队列
//  跑 (按键快照抓取或独立有序操作), 主线程零影子
//  成本; 后面有按键积压时直接跳过, 不拖下一键。
//

import Foundation
import HamsterKit
import OSLog
import RimeKit

extension RimeContext {
  /// 短词候选点选回放信息 (index=-4 候选 id -> 前缀
  /// 全量输入 / 前缀菜单下标 / 尾巴输入码)。
  struct PartialWordSelection {
    let prefixFullInput: String
    let engineIndex: Int
    let tailKeys: String
  }

  /// 短词影子查询结果 (后台算好, 主线程合并展示)。
  struct PartialWordShadow {
    let candidates: [CandidateSuggestion]
    let selections: [UUID: PartialWordSelection]
    let prefixKeys: String
    /// 弱触发 (剩余 3 音节、无分段提交): 整词首选保留
    /// 首位, 短词紧随其后混排, 不把正常三字词顶掉。
    let keepWholeFirst: Bool
  }

  /// preedit 剩余段的音节切分: 取尾部连续输入码段
  /// (数字/小写字母/空格/分隔符), 已选定的中文前导
  /// 不在其中。返回 (音节段, 是否有已选定前导)。
  static func remainingPreeditSegments(
    _ preedit: String
  ) -> (segments: [String], hasCommittedPrefix: Bool) {
    var start = preedit.endIndex
    while start > preedit.startIndex {
      let prev = preedit.index(before: start)
      let ch = preedit[prev]
      if ch.isNumber || ch.isLowercase || ch == " " || ch == "'" {
        start = prev
      } else {
        break
      }
    }
    let tail = String(preedit[start...])
    let segments = tail
      .split(whereSeparator: { $0 == " " || $0 == "'" })
      .map { String($0) }
      .filter { !$0.isEmpty }
    return (segments, start > preedit.startIndex)
  }

  /// 是否该给短词优先: 分段提交后或整句候选弱时,
  /// 剩余还够长 (至少 4 音节) 才需要分段短词;
  /// 剩余本身就是短词时整句候选即短词, 不影子查询。
  static func shouldShowPartialWords(
    preedit: String, remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> Bool {
    // 主候选条只在分段选词后给短词优先 (2026-12-23
    // build-167 回归: fa'xie'fa'xie'you'qian'tui'le
    // 未分段时短词打折/发泄/打着占满首屏, 整句被挤
    // 到后面)。未分段的整句弱/3 音节弱触发全部取消,
    // 短词只进展开列表 (scheduleExpandedShortWords)。
    guard remainingKeys.count >= 6, !candidates.isEmpty else {
      return false
    }
    let (segments, hasCommittedPrefix) =
      remainingPreeditSegments(preedit)
    return hasCommittedPrefix && segments.count >= 3
  }

  /// 前两个音节对应的剩余输入码长度 (影子查询前缀):
  /// 音节字母数即码长 (九键全拼 yi=94 两码、tao=826
  /// 三码; 26 键同理), 输入中的分隔符不计音节长但
  /// 占位。返回 nil 表示切不出合法前缀。
  static func partialWordPrefixLength(
    segments: [String], remainingKeys: String,
    syllableCount: Int = 2
  ) -> Int? {
    guard segments.count >= 3 else { return nil }
    let syllableCodeLength = segments.prefix(syllableCount)
      .reduce(0) { $0 + $1.count }
    guard syllableCodeLength >= (syllableCount == 1 ? 2 : 3) else { return nil }
    var consumed = 0
    var length = 0
    for ch in remainingKeys {
      if consumed >= syllableCodeLength { break }
      length += 1
      if ch != "'" { consumed += 1 }
    }
    guard consumed == syllableCodeLength,
          length < remainingKeys.count else { return nil }
    return length
  }

  /// 短词影子查询 (后台引擎队列段): 换前缀查引擎取
  /// 2-3 字候选, 查完恢复完整输入。调用方保证独占
  /// 引擎且输入仍是 fullKeys。
  func capturePartialWordShadow(
    preedit: String, fullKeys: String, remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> PartialWordShadow? {
    guard Self.shouldShowPartialWords(
      preedit: preedit, remainingKeys: remainingKeys,
      candidates: candidates)
    else { return nil }
    let (segments, _) = Self.remainingPreeditSegments(preedit)
    guard let prefixLength = Self.partialWordPrefixLength(
      segments: segments, remainingKeys: remainingKeys)
    else { return nil }
    let prefixKeys = String(remainingKeys.prefix(prefixLength))
    let tailKeys = String(remainingKeys.dropFirst(prefixLength))
    let committedKeys = String(
      fullKeys.dropLast(remainingKeys.count))
    let prefixFullInput = committedKeys + prefixKeys
    guard Rime.shared.replaceInputKeys(
      prefixFullInput, startPos: 0, count: fullKeys.count)
    else { return nil }
    let raw = candidateListLimit(
      index: 0, highlightIndex: -1, count: 12,
      deadlineMs: 8, minCount: 3, trackFetchEnd: false)
    // 恢复完整输入 (不 sync, 显示不变)。
    let current = Rime.shared.getInputKeys()
    if current != fullKeys,
       !Rime.shared.replaceInputKeys(
         fullKeys, startPos: 0, count: current.count) {
      Logger.statistics.error("partial words: failed to restore input \"\(fullKeys)\" after shadow query.")
      return nil
    }
    var result: [CandidateSuggestion] = []
    var selections: [UUID: PartialWordSelection] = [:]
    var seenTexts = Set<String>()
    for candidate in raw {
      guard result.count < 6,
            candidate.text.count >= 2, candidate.text.count <= 3,
            !seenTexts.contains(candidate.text)
      else { continue }
      // 注释音节数须与字数一致 (2-3 音节短词), 假完整
      // 的整句残段不混进来。
      guard Self.isExactPrefixWord(candidate, segments: segments)
      else { continue }
      seenTexts.insert(candidate.text)
      let suggestion = CandidateSuggestion(
        index: -4, label: "", text: candidate.text,
        title: candidate.text, isAutocomplete: false,
        subtitle: candidate.subtitle)
      selections[suggestion.id] = PartialWordSelection(
        prefixFullInput: prefixFullInput,
        engineIndex: candidate.index, tailKeys: tailKeys)
      result.append(suggestion)
    }
    // 剩余 3 音节时再查首音节单字 (先理解... 里用户
    // 要的是单字「先」排 29): 取前 2 个单字候选,
    // 混排顺序 2 字前二 + 单字首选 + 其余。
    let (_, hasCommittedPrefix) = Self.remainingPreeditSegments(preedit)
    let keepWholeFirst = false // 弱触发已取消, 分段后短词打头
    _ = hasCommittedPrefix
    if keepWholeFirst,
       let singleLength = Self.partialWordPrefixLength(
         segments: segments, remainingKeys: remainingKeys,
         syllableCount: 1) {
      let singlePrefix = String(remainingKeys.prefix(singleLength))
      let singleTail = String(remainingKeys.dropFirst(singleLength))
      let singleFull = committedKeys + singlePrefix
      if Rime.shared.replaceInputKeys(
        singleFull, startPos: 0, count: fullKeys.count) {
        let rawSingle = candidateListLimit(
          index: 0, highlightIndex: -1, count: 8,
          deadlineMs: 8, minCount: 2, trackFetchEnd: false)
        let current = Rime.shared.getInputKeys()
        if current != fullKeys {
          _ = Rime.shared.replaceInputKeys(
            fullKeys, startPos: 0, count: current.count)
        }
        var singles: [CandidateSuggestion] = []
        for candidate in rawSingle where singles.count < 2 {
          guard candidate.text.count == 1,
                !seenTexts.contains(candidate.text) else { continue }
          seenTexts.insert(candidate.text)
          let suggestion = CandidateSuggestion(
            index: -4, label: "", text: candidate.text,
            title: candidate.text, isAutocomplete: false,
            subtitle: candidate.subtitle)
          selections[suggestion.id] = PartialWordSelection(
            prefixFullInput: singleFull,
            engineIndex: candidate.index, tailKeys: singleTail)
          singles.append(suggestion)
        }
        if !singles.isEmpty {
          result = Array(result.prefix(2)) + [singles[0]]
            + Array(result.dropFirst(2)) + Array(singles.dropFirst())
        }
      }
    }
    guard !result.isEmpty else { return nil }
    return PartialWordShadow(
      candidates: result, selections: selections,
      prefixKeys: prefixKeys, keepWholeFirst: keepWholeFirst)
  }

  /// 短词混排 (纯函数, 可单测): 前 3 个短词打头,
  /// 整句/精确候选随后 (去重), 其余短词再跟上;
  /// 展开列表同样短词在前。
  static func mergePartialWords(
    _ partial: [CandidateSuggestion],
    into exact: [CandidateSuggestion],
    keepWholeFirst: Bool = false
  ) -> [CandidateSuggestion] {
    // 与短词重名的整句表项去掉, 短词版 (点选只选
    // 这一段) 占前位, 同名两项并存会选错段。
    let partialTexts = Set(partial.map { $0.text })
    let rest = exact.filter { !partialTexts.contains($0.text) }
    guard !partial.isEmpty else { return exact }
    if keepWholeFirst, let whole = rest.first {
      return [whole] + Array(partial.prefix(3))
        + Array(rest.dropFirst()) + Array(partial.dropFirst(3))
    }
    return Array(partial.prefix(3)) + rest
      + Array(partial.dropFirst(3))
  }

  /// 全覆盖终局不变量 (2026-12-24 zhi'you'jie'tu:
  /// 只有 压 只有截图; 同类 pin'yin'lan 拼音 压
  /// 拼音兰): 分区/学习/近期/置顶/影子混排/续抓冻结
  /// 每条路径都可能把前缀词顶到全覆盖候选前面, 单修
  /// 一条路径治不完。所有路径末尾统一过这一道:
  /// 无已选定前导、剩余 2-4 段时, 全覆盖候选 (注释
  /// 音节与段逐个全等, 或无注释整句字数吃满段数)
  /// 必须排在一切精确前缀词 (注释音节=段前缀) 之前。
  /// 已分段选词 (有前导) 时短词优先是用户要的, 不动;
  /// 常用语补全项 (index=-1) 保持首位。
  static func enforceFullCoverageBeforePrefix(
    _ candidates: [CandidateSuggestion], preedit: String
  ) -> [CandidateSuggestion] {
    let (segments, hasCommittedPrefix) =
      remainingPreeditSegments(preedit.lowercased())
    guard !hasCommittedPrefix,
          (2...4).contains(segments.count),
          segments.allSatisfy({ segment in
            !segment.isEmpty && segment.allSatisfy {
              $0 >= "a" && $0 <= "z"
            }
          }),
          candidates.count > 1
    else { return candidates }
    func syllables(_ candidate: CandidateSuggestion) -> [String] {
      (candidate.subtitle ?? "")
        .split(whereSeparator: {
          $0 == " " || $0 == "'" || $0 == "［" || $0 == "］"
        })
        .map { String($0).lowercased().filter { $0.isLetter } }
        .filter { !$0.isEmpty }
    }
    func isFullCoverage(_ candidate: CandidateSuggestion) -> Bool {
      guard candidate.index >= 0 || candidate.index == -4,
            !isEmojiOrSymbolCandidate(candidate.text)
      else { return false }
      let syllables = syllables(candidate)
      if syllables == segments { return true }
      // 无注释整句组字 (只有截图/拼音兰): 字数吃满段数。
      return syllables.isEmpty
        && candidate.text.count == segments.count
    }
    func isExactPrefix(_ candidate: CandidateSuggestion) -> Bool {
      let syllables = syllables(candidate)
      return !syllables.isEmpty
        && syllables.count < segments.count
        && syllables == Array(segments.prefix(syllables.count))
    }
    var head: [CandidateSuggestion] = []
    var body = candidates
    if let first = body.first, first.index == -1 {
      head = [first]
      body = Array(body.dropFirst())
    }
    guard let firstFull = body.firstIndex(where: isFullCoverage),
          body[..<firstFull].contains(where: isExactPrefix)
    else { return candidates }
    let fulls = body.filter(isFullCoverage)
    let rest = body.filter { !isFullCoverage($0) }
    return head + fulls + rest
  }

  // MARK: - 微信式长句候选布局 (2026-12-23 用户拍板)
  //
  // 长组字 (剩余 >=5 音节) 不再一排整句候选: 只推
  // 1-3 句全覆盖长句 (高亮整句领衔, 空格上屏不变),
  // 后面全是 2-3 字前缀词 (影子查询 + 引擎自带短词,
  // 会话近期/上下文加权在组内排), 单字垫底; 其余
  // 长句与 4 字以上残段摘除。主候选条与展开列表
  // 同一布局; 分段选词后剩余仍长时同样适用, 短词
  // 点选回放 (index=-4) 不变。剩余 <5 音节不启用,
  // 短词/成语的正常排序不动。

  static func isLongComposition(remainingSegments: Int) -> Bool {
    remainingSegments >= 5
  }

  /// 注释音节与剩余段前缀逐个全等才算全拼短词
  /// (2026-12-23: wo'shi 影子里我说 wo'shuo/我上
  /// wo'shang 只验音节数就混进来, 全是垃圾词)。
  /// 无注释无法核验, 不算全拼。
  static func isExactPrefixWord(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    guard candidate.text.count >= 1, candidate.text.count <= 5,
          segments.count >= candidate.text.count,
          let subtitle = candidate.subtitle, !subtitle.isEmpty
    else { return false }
    let syllables = subtitle
      .split(whereSeparator: { $0 == " " || $0 == "'" })
      .map(String.init)
    return syllables == Array(segments.prefix(candidate.text.count))
  }

  /// 简拼段对齐前缀词: 每段是对应注释音节的前缀
  /// (声母或部分拼音), 且至少一段非全等 (全等走
  /// isExactPrefixWord)。通用类, 不限某个切分。
  static func isAbbreviationAlignedPrefixWord(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    guard candidate.text.count >= 2, candidate.text.count <= 5,
          segments.count >= candidate.text.count,
          let subtitle = candidate.subtitle, !subtitle.isEmpty
    else { return false }
    let syllables = subtitle
      .split(whereSeparator: { $0 == " " || $0 == "'" })
      .map { String($0).lowercased().filter { $0.isLetter } }
    guard syllables.count == candidate.text.count else { return false }
    return zip(segments, syllables).allSatisfy {
      $1.hasPrefix($0)
    }
  }

  /// 异步合并冻结 (2026-12-24 候选跳动): 同一输入下
  /// 已显示候选位置冻结, 新结果只追加到尾部, 不因
  /// 影子/续抓晚到把整表重排一遍。分组/精确序只在
  /// 输入变化的首表 (syncContext) 生效; 同输入异步
  /// 到达的新候选宁可排尾, 不许顶掉用户正看着的位置。
  /// 新表中已消失的旧项随之移除 (抑制/布局封顶),
  /// 其余旧项相对位置不变。
  static func stabilizedMerge(
    old: [CandidateSuggestion], new: [CandidateSuggestion]
  ) -> [CandidateSuggestion] {
    guard !old.isEmpty else { return new }
    let newByText = Dictionary(
      new.map { ($0.text, $0) }, uniquingKeysWith: { first, _ in first })
    var kept: [CandidateSuggestion] = []
    var keptTexts = Set<String>()
    for candidate in old {
      if let fresh = newByText[candidate.text],
         keptTexts.insert(candidate.text).inserted {
        kept.append(fresh)
      }
    }
    let additions = new.filter { !keptTexts.contains($0.text) }
    return kept + additions
  }

  /// 分组插入合并 (主条, 2026-12-24 微信规格): 已显示
  /// 项相对序冻结, 异步影子词按组 (5/4/3/2 字) 插入
  /// 单字/emoji 组之前, 不许整句→单字→我希望的/我希望
  /// 这种倒置; emoji 永远绝对尾。展开态另有快照冻结,
  /// 不受插入影响。
  static func groupedInsertMerge(
    old: [CandidateSuggestion], new: [CandidateSuggestion]
  ) -> [CandidateSuggestion] {
    guard !old.isEmpty else { return new }
    let newByText = Dictionary(
      new.map { ($0.text, $0) }, uniquingKeysWith: { first, _ in first })
    var kept: [CandidateSuggestion] = []
    var keptTexts = Set<String>()
    for candidate in old {
      if let fresh = newByText[candidate.text],
         keptTexts.insert(candidate.text).inserted {
        kept.append(fresh)
      }
    }
    func groupRank(_ candidate: CandidateSuggestion) -> Int {
      if isEmojiOrSymbolCandidate(candidate.text) { return 99 }
      switch candidate.text.count {
      case 6...: return 0
      case 5: return 1
      case 4: return 2
      case 3: return 3
      case 2: return 4
      default: return 5
      }
    }
    let additions = new.enumerated()
      .filter { !keptTexts.contains($0.element.text) }
      .sorted {
        let a = groupRank($0.element), b = groupRank($1.element)
        return a != b ? a < b : $0.offset < $1.offset
      }.map { $0.element }
    let wordAdditions = additions.filter { groupRank($0) <= 4 }
    let tailAdditions = additions.filter { groupRank($0) > 4 }
    let insertAt = kept.firstIndex {
      $0.text.count == 1 || isEmojiOrSymbolCandidate($0.text)
    } ?? kept.count
    return Array(kept[..<insertAt]) + wordAdditions
      + Array(kept[insertAt...]) + tailAdditions
  }

  static func subtitleSyllableCount(_ subtitle: String?) -> Int? {
    guard let subtitle, !subtitle.isEmpty else { return nil }
    let count = subtitle
      .split(whereSeparator: { $0 == " " || $0 == "'" }).count
    return count > 0 ? count : nil
  }

  /// 全覆盖候选: 注释音节数吃满剩余段, 或无注释时
  /// 字数不少于剩余段 (整句/整段)。
  static func isFullCoverageCandidate(
    _ candidate: CandidateSuggestion, remainingSegments: Int
  ) -> Bool {
    if let syllables = subtitleSyllableCount(candidate.subtitle) {
      return syllables >= remainingSegments
    }
    return candidate.text.count >= remainingSegments
  }

  /// 微信式布局 (纯函数, 可单测): 长句 <=3 在前
  /// (引擎高亮整句领衔), 2 字词组、3 字词组随后
  /// (组内保持传入序 = 加权后序), 单字垫底。
  /// prefixWords 为影子短词 (index=-4), 与引擎短词
  /// 重名时保留影子版 (点选只选这一段)。
  static func weChatCandidateLayout(
    exact: [CandidateSuggestion],
    prefixWords: [CandidateSuggestion],
    remainingSegments: Int,
    segments: [String] = [],
    expanded: Bool = false,
    exemptWords: Set<String> = []
  ) -> [CandidateSuggestion] {
    guard isLongComposition(remainingSegments: remainingSegments)
    else { return exact }
    // 展开垃圾过滤 (2026-12-24 shao'wei'da'le'dian
    // 展开混 CaSO4·2H2O/8/6/9): 有汉字候选时, 含
    // 字母+数字混排 (化学式) 与纯数字/符号候选直接
    // 摘掉, 不进整句/词组/单字任何一组。纯字母词
    // (B超类单字母+汉字) 不误伤。
    func isGarbageCandidate(_ text: String) -> Bool {
      let hasLetter = text.contains { $0.isLetter && $0.isASCII }
      let hasDigit = text.contains { $0.isNumber }
      let hasHan = text.unicodeScalars.contains {
        (0x4E00...0x9FFF).contains($0.value)
          || (0x3400...0x4DBF).contains($0.value)
      }
      if hasLetter && hasDigit { return true }
      if !hasHan && (hasDigit || hasLetter) { return true }
      return false
    }
    let hasHanCandidate = (exact + prefixWords).contains {
      $0.text.unicodeScalars.contains {
        (0x4E00...0x9FFF).contains($0.value)
      }
    }
    var exact = hasHanCandidate
      ? exact.filter { !isGarbageCandidate($0.text) } : exact
    var prefixWords = hasHanCandidate
      ? prefixWords.filter { !isGarbageCandidate($0.text) }
      : prefixWords
    // 词库分级分区 (2026-12-24): A/B -> C -> D 稳定
    // 分区后再进长度分组封顶, C 词组内沉底、D 主条
    // 摘除/展开沉尾; 学过词豁免, 组内相对序不变。
    exact = dictTierPartitionForLayout(
      exact, expanded: expanded, exemptWords: exemptWords)
    prefixWords = dictTierPartitionForLayout(
      prefixWords, expanded: expanded, exemptWords: exemptWords)
    var seen = Set<String>()
    func claim(_ candidate: CandidateSuggestion) -> Bool {
      seen.insert(candidate.text).inserted
    }
    // 长句组: 注释音节与切分段逐个全等的整句领衔
    // (shao'wei'da'le'dian 的稍微大了点), 其次引擎
    // 高亮整句, 再按管线序补到 3 句。旧序只认高亮,
    // 引擎高亮是残段/错分段整句时精确整句被压后面,
    // 主条甚至只剩前卫队占首位 (2026-12-24)。
    var sentences: [CandidateSuggestion] = []
    let fulls = exact.filter {
      isFullCoverageCandidate($0, remainingSegments: remainingSegments)
    }
    func annotationSyllables(_ candidate: CandidateSuggestion) -> [String] {
      (candidate.subtitle ?? "")
        .split(whereSeparator: { $0 == " " || $0 == "'" })
        .map { String($0).lowercased().filter { $0.isLetter } }
        .filter { !$0.isEmpty }
    }
    // 整句对齐评分 (通用类): 每段与注释音节全等记
    // 精确, 段是音节声母/前缀 (简拼段 s->shao) 记
    // 对齐; 全段对齐的整句按精确段数降序领衔, 不限
    // 全拼切分——s'gao'wei'da'le'dian 的稍微大了点
    // 同样领衔, 残段/错分段整句沉后。
    func sentenceScore(
      _ candidate: CandidateSuggestion
    ) -> (aligned: Bool, exact: Int) {
      let syllables = annotationSyllables(candidate)
      guard !segments.isEmpty,
            syllables.count >= segments.count else {
        return (false, 0)
      }
      var exact = 0
      for (segment, syllable) in zip(segments, syllables) {
        if syllable == segment {
          exact += 1
        } else if !syllable.hasPrefix(segment) {
          return (false, exact)
        }
      }
      return (true, exact)
    }
    let alignedSentences = fulls.enumerated()
      .map { (offset: $0.offset, candidate: $0.element,
              score: sentenceScore($0.element)) }
      .filter { $0.score.aligned }
      .sorted {
        $0.score.exact != $1.score.exact
          ? $0.score.exact > $1.score.exact
          : $0.offset < $1.offset
      }.map { $0.candidate }
    for candidate in alignedSentences where sentences.count < 3 {
      if claim(candidate) { sentences.append(candidate) }
    }
    if sentences.isEmpty,
       let highlighted = fulls.first(where: { $0.isAutocomplete }),
       claim(highlighted) {
      sentences.append(highlighted)
    }
    // 未对齐整句 (不远的呢亲信: de/ne 与切分 di/ni
    // 九键同键撞码组字垃圾) 不许补满整句组进前排;
    // 只在无对齐整句时留 1 句兜底, 其余进展开尾部
    // 未核验组。组字垃圾与词典生僻分开治 (审计 D)。
    if sentences.isEmpty {
      for candidate in fulls where sentences.count < 1 {
        if claim(candidate) { sentences.append(candidate) }
      }
    }
    // 前缀词组 (2026-12-23 用户: 按字数从多到少拆):
    // 4 字组、3 字组、2 字组依次, 每组 2-4 个常用
    // 全拼词 (影子已加权序), 单字垫底。
    var words: [CandidateSuggestion] = []
    var abbrevWords: [CandidateSuggestion] = []
    var unverified: [CandidateSuggestion] = []
    for candidate in prefixWords + exact
    where candidate.text.count >= 2 && candidate.text.count <= 5
      && !isEmojiOrSymbolCandidate(candidate.text) {
      // 全拼核验: 注释音节须与剩余段前缀逐个全等;
      // 简拼段对齐 (段是音节前缀, s'gao 的稍高) 进
      // 同字数组的后半; 异读 (我说混进 wo'shi) 未核验。
      if segments.isEmpty
        || isExactPrefixWord(candidate, segments: segments) {
        if claim(candidate) { words.append(candidate) }
      } else if isAbbreviationAlignedPrefixWord(
                  candidate, segments: segments) {
        if claim(candidate) { abbrevWords.append(candidate) }
      } else if claim(candidate) {
        unverified.append(candidate)
      }
    }
    for candidate in fulls where candidate.text.count > 5 {
      if claim(candidate) { unverified.append(candidate) }
    }
    // 组内精确在前、简拼对齐在后 (长度分组不变)。
    func groupedWords(_ count: Int, cap: Int) -> [CandidateSuggestion] {
      Array((words.filter { $0.text.count == count }
        + abbrevWords.filter { $0.text.count == count }).prefix(cap))
    }
    // 微信规格分组: 整句 2-3 → 5/4/3/2 字前缀组 →
    // 单字 → emoji 绝对尾 (2026-12-24 截图规格)。
    // 每组封顶, 多的进展开续抓尾部不占首屏。
    // 展开态封顶放宽到填满约 48 (2026-12-24 长句展开
    // 只有 9 个: 主条封顶 3+4+4+4+6+单字, 展开沿用
    // 同封顶把续抓全滤掉)。主条封顶不变。
    let fiveChar = groupedWords(5, cap: expanded ? 8 : 4)
    let fourChar = groupedWords(4, cap: expanded ? 10 : 4)
    let threeChar = groupedWords(3, cap: expanded ? 12 : 4)
    let twoChar = groupedWords(2, cap: expanded ? 12 : 6)
    // 单字垫底: 影子单字在前, 引擎单字随后; emoji
    // 不进单字组, 单独绝对尾。
    var singles: [CandidateSuggestion] = []
    var emojiTail: [CandidateSuggestion] = []
    for candidate in prefixWords + exact {
      if isEmojiOrSymbolCandidate(candidate.text) {
        if claim(candidate) { emojiTail.append(candidate) }
      } else if candidate.text.count == 1 {
        if claim(candidate) { singles.append(candidate) }
      }
    }
    // 未核验词 (简拼/异读, 如 wo'shi'yi 里的我是在
    // wo'shi'zai) 有全拼词组时直接摘除, 不许一排排
    // 垃圾 3 字词占展开列表 (build-174 真机: 3 字垃圾
    // 行占满、2 字组沉底)。一组全拼词都没有时才留
    // 最多 6 个垫底, 免得候选只剩整句。
    let verified = fiveChar + fourChar + threeChar + twoChar
    // 展开态未核验词排 verified 之后补量 (不占前排),
    // 主条仍摘除防垃圾行。
    let unverifiedKept = verified.isEmpty
      ? Array(unverified.prefix(6))
      : (expanded ? Array(unverified.prefix(12)) : [])
    // 相关 emoji 进第一行: 整句组之后、词组之前
    // (不在首位); 无关 emoji 摘除, 不进展开任何位置。
    let chineseTexts = (sentences + verified + singles).map { $0.text }
    var relevantEmoji: [CandidateSuggestion] = []
    var irrelevantEmoji: [CandidateSuggestion] = []
    for candidate in emojiTail {
      // 相关判定强证据 (2026-12-24): 关键词/注释汉字
      // 命中中文候选 (isRelevantEmoji), 或 emoji 注释
      // 音节与全部切分段逐个全等且至少 2 段 (xiao'ku/
      // zu'qiu 式整词对齐)。旧"音节数<=段数+前缀对齐"
      // 下单音节注释 yi 就能对上 yi'yang'ye'ying'shi
      // 首段, 随机 emoji 被判相关; 无关 emoji 不再
      // 沉尾进展开, 直接摘除 (无中文可判时保留)。
      let subtitleSyllables = annotationSyllables(candidate)
      let syllableRelevant = segments.count >= 2
        && subtitleSyllables.count == segments.count
        && zip(segments, subtitleSyllables).allSatisfy {
          $0 == $1
        }
      if relevantEmoji.count < 2,
         candidate.index == -2 || syllableRelevant
          || isRelevantEmoji(candidate, chineseTexts: chineseTexts) {
        relevantEmoji.append(candidate)
      } else {
        irrelevantEmoji.append(candidate)
      }
    }
    let laid = sentences + relevantEmoji + verified + singles
      + unverifiedKept
      + (chineseTexts.isEmpty ? irrelevantEmoji : [])
    // 兜底: 布局把候选摘空时 (全是长残段且无整句)
    // 退回原表, 不能让候选条空白; 仍过 emoji 过滤,
    // 兜底不许把无关 emoji 带回来。
    return laid.isEmpty ? sinkEmojiCandidates(exact) : laid
  }

  /// 主线程合并短词影子结果: 过滤 permanent 忘记的
  /// 短词, 登记回放信息, 返回混排后的候选表。
  @MainActor
  func applyPartialWordShadow(
    _ shadow: PartialWordShadow,
    into exact: [CandidateSuggestion],
    fullKeys: String,
    preedit: String? = nil,
    expanded: Bool = false
  ) -> [CandidateSuggestion] {
    let filtered = shadow.candidates.filter {
      !isPermanentlySuppressed(text: $0.text, code: shadow.prefixKeys)
        && !isPermanentlySuppressed(text: $0.text, code: fullKeys)
    }
    guard !filtered.isEmpty else { return exact }
    // 短词组内先按会话近期加权 (刚打过的短词打头),
    // 再按上文上下文重排 (智能候选排序开时)。
    let contextPrefix = (previousCommitText ?? "")
      + committedPrefixText()
    let visible = applyContextRerank(
      applySessionRecencyBoost(filtered), prefix: contextPrefix)
    for candidate in visible {
      if let selection = shadow.selections[candidate.id] {
        partialWordSelections[candidate.id] = selection
      }
    }
    // 长组字走微信式布局: 长句 <=3 + 2-3 字词 + 单字。
    if let preedit {
      let segments = Self.remainingPreeditSegments(preedit)
        .segments.count
      if Self.isLongComposition(remainingSegments: segments) {
        let segmentList = Self.remainingPreeditSegments(preedit).segments
        return Self.weChatCandidateLayout(
          exact: exact, prefixWords: visible,
          remainingSegments: segments, segments: segmentList,
          expanded: expanded, exemptWords: learnedExemptWords())
      }
    }
    // 全覆盖精确 > 前缀短词 (pin'yin'lan 的拼音兰 vs
    // 拼音): exact 里有字数吃满剩余段的候选时整词
    // 领衔, 短词随后; 学过短词已在 visible 组内加权,
    // 不越过全覆盖首位。
    let segmentCount = preedit.map {
      Self.remainingPreeditSegments($0).segments.count
    } ?? 0
    let visibleTexts = Set(visible.map { $0.text })
    let hasFullCoverage = segmentCount >= 2 && exact.contains {
      $0.text.count >= segmentCount
        && !visibleTexts.contains($0.text)
    }
    let merged = Self.mergePartialWords(
      visible, into: exact,
      keepWholeFirst: shadow.keepWholeFirst || hasFullCoverage)
    return preedit.map {
      Self.enforceFullCoverageBeforePrefix(merged, preedit: $0)
    } ?? merged
  }

  /// 同步路径 (选词后 syncContext 在主线程) 的短词
  /// 调度: 影子查询进后台队列, 结果回来再混排到
  /// 当前候选表前面; 代数过期/有积压直接跳过。
  @MainActor
  func schedulePartialWordCandidates(
    exact: [CandidateSuggestion], fullKeys: String,
    remainingKeys: String, preedit: String
  ) {
    partialWordGeneration += 1
    enginePipeline.setPartialGeneration(partialWordGeneration)
    let generation = partialWordGeneration
    let segments = Self.remainingPreeditSegments(preedit)
      .segments.count
    let isLong = Self.isLongComposition(
      remainingSegments: segments)
    guard isLong || Self.shouldShowPartialWords(
      preedit: preedit, remainingKeys: remainingKeys,
      candidates: exact)
    else { return }
    enqueueEngineOperation(background: { [weak self] in
      guard let self,
            self.enginePipeline.currentPartialGeneration == generation,
            self.enginePipeline.pendingKeyCount == 0,
            self.enginePipeline.pendingOperationCount <= 1,
            Rime.shared.getInputKeys() == fullKeys,
            let shadow = isLong
              ? self.captureExpandedShortWordShadow(
                  preedit: preedit, fullKeys: fullKeys,
                  remainingKeys: remainingKeys, forMainBar: true)
              : self.capturePartialWordShadow(
                  preedit: preedit, fullKeys: fullKeys,
                  remainingKeys: remainingKeys, candidates: exact)
      else { return }
      self.dispatchMainAndWait { [weak self] in
        guard let self,
              self.partialWordGeneration == generation,
              self.enginePipeline.appliedInputKeys == fullKeys,
              self.externalSuggestionsKind == .none,
              !self.suggestions.isEmpty
        else { return }
        // 常用语补全项 (index=-1) 保持首位, 短词插其后。
        var base = self.suggestions
        var phraseHead: [CandidateSuggestion] = []
        if let first = base.first, first.index == -1 {
          phraseHead = [first]
          base = Array(base.dropFirst())
        }
        let merged = self.applyPartialWordShadow(
          shadow, into: base, fullKeys: fullKeys, preedit: preedit)
        // 同输入冻结: 已显示项位置不动, 影子短词只
        // 追加 (2026-12-24 候选跳动; 分组序只管首表)。
        self.suggestions = Self.normalizedHighlight(
          Self.enforceFullCoverageBeforePrefix(
            phraseHead + (isLong
              ? Self.groupedInsertMerge(
                  old: base, new: Self.sinkEmojiCandidates(merged))
              : Self.stabilizedMerge(
                  old: base, new: Self.sinkEmojiCandidates(merged))),
            preedit: preedit))
        self.alignEngineHighlightToDisplayFirst()
      }
    }, main: {})
  }


  /// 展开候选短词填充 (2026-12-22 za'liu'le'zhe'me'duo
  /// 展开只有整句+尾部单字): 不受弱触发门槛限制, 对
  /// 剩余输入前 1/2/3 音节分别影子查询, 取字数与音节数
  /// 一致的单字/两字/三字词 (咋/咋留/咋留了) 填进展开
  /// 列表。点选走既有 partial 回放 (选段+尾巴重敲)。
  func captureExpandedShortWordShadow(
    preedit: String, fullKeys: String, remainingKeys: String,
    forMainBar: Bool = false
  ) -> PartialWordShadow? {
    let (segments, _) = Self.remainingPreeditSegments(preedit)
    guard segments.count >= 3, remainingKeys.count >= 6 else { return nil }
    let committedKeys = String(fullKeys.dropLast(remainingKeys.count))
    var byLength: [Int: [CandidateSuggestion]] = [:]
    var selections: [UUID: PartialWordSelection] = [:]
    var seenTexts = Set<String>()
    for syllableCount in (forMainBar ? [4, 3, 2] : [4, 3, 2, 1]) where segments.count > syllableCount {
      guard let prefixLength = Self.partialWordPrefixLength(
        segments: segments, remainingKeys: remainingKeys,
        syllableCount: syllableCount) else { continue }
      let prefixKeys = String(remainingKeys.prefix(prefixLength))
      let tailKeys = String(remainingKeys.dropFirst(prefixLength))
      let prefixFullInput = committedKeys + prefixKeys
      guard Rime.shared.replaceInputKeys(
        prefixFullInput, startPos: 0, count: fullKeys.count)
      else { continue }
      // 主候选条影子查询要快 (候选滞后零容忍): 抓取
      // 量/截止都收紧, 只取够填一排的短词; 展开时
      // 放宽补满。影子在后台队列, 有按键积压时调用
      // 方已跳过, 不拖下一键。
      let raw = candidateListLimit(
        index: 0, highlightIndex: -1,
        count: forMainBar ? 8 : 30,
        deadlineMs: forMainBar ? 8 : 16,
        minCount: 4, trackFetchEnd: false)
      let current = Rime.shared.getInputKeys()
      if current != fullKeys,
         !Rime.shared.replaceInputKeys(
           fullKeys, startPos: 0, count: current.count) {
        Logger.statistics.error("expanded short words: failed to restore input \"\(fullKeys)\"")
        return nil
      }
      let takeLimit = forMainBar
        ? (syllableCount == 4 ? 4 : syllableCount == 3 ? 4 : syllableCount == 2 ? 6 : 3)
        : (syllableCount == 4 ? 10 : syllableCount == 3 ? 12 : syllableCount == 2 ? 12 : 8)
      var collected: [CandidateSuggestion] = []
      for candidate in raw where collected.count < takeLimit {
        // 全拼精确: 注释音节与段前缀逐个全等才收,
        // 简拼/异读/无注释一律不进短词组。
        guard candidate.text.count == syllableCount,
              Self.isExactPrefixWord(candidate, segments: segments),
              !seenTexts.contains(candidate.text) else { continue }
        seenTexts.insert(candidate.text)
        let suggestion = CandidateSuggestion(
          index: -4, label: "", text: candidate.text,
          title: candidate.text, isAutocomplete: false,
          subtitle: candidate.subtitle)
        selections[suggestion.id] = PartialWordSelection(
          prefixFullInput: prefixFullInput,
          engineIndex: candidate.index, tailKeys: tailKeys)
        collected.append(suggestion)
      }
      byLength[syllableCount] = collected
    }
    // 按字数从多到少: 4 字、3 字、2 字、单字。
    let result = (byLength[4] ?? []) + (byLength[3] ?? [])
      + (byLength[2] ?? []) + (byLength[1] ?? [])
    guard !result.isEmpty else { return nil }
    return PartialWordShadow(
      candidates: result, selections: selections,
      prefixKeys: String(remainingKeys.prefix(
        Self.partialWordPrefixLength(
          segments: segments, remainingKeys: remainingKeys) ?? 0)),
      keepWholeFirst: false)
  }

  /// 展开时调度短词填充: 后台影子查询, 回来混排进
  /// 当前候选表 (短词前三打头, 其余在整句候选之后、
  /// 后台续抓批次之前)。
  @MainActor
  func scheduleExpandedShortWords(
    fullKeys: String, remainingKeys: String, preedit: String
  ) {
    expandedShortWordsInput = fullKeys
    partialWordGeneration += 1
    enginePipeline.setPartialGeneration(partialWordGeneration)
    let generation = partialWordGeneration
    enqueueEngineOperation(background: { [weak self] in
      guard let self,
            self.enginePipeline.currentPartialGeneration == generation,
            self.enginePipeline.pendingKeyCount == 0,
            Rime.shared.getInputKeys() == fullKeys,
            let shadow = self.captureExpandedShortWordShadow(
              preedit: preedit, fullKeys: fullKeys,
              remainingKeys: remainingKeys)
      else { return }
      self.dispatchMainAndWait { [weak self] in
        guard let self,
              self.partialWordGeneration == generation,
              self.enginePipeline.appliedInputKeys == fullKeys,
              self.externalSuggestionsKind == .none,
              !self.suggestions.isEmpty
        else { return }
        var base = self.suggestions
        var phraseHead: [CandidateSuggestion] = []
        if let first = base.first, first.index == -1 {
          phraseHead = [first]
          base = Array(base.dropFirst())
        }
        // 展开列表与主条同一微信式布局 (长句 <=3 +
        // 2-3 字词 + 单字); 非长组字保持短词填充混排。
        let merged = self.applyPartialWordShadow(
          shadow, into: base, fullKeys: fullKeys, preedit: preedit,
          expanded: true)
        let segments = Self.remainingPreeditSegments(preedit)
          .segments.count
        // 同输入冻结: 展开填充只追加, 已显示项不重排
        // (2026-12-24 候选跳动)。
        self.suggestions = Self.normalizedHighlight(
          Self.enforceFullCoverageBeforePrefix(
            phraseHead + (Self.isLongComposition(remainingSegments: segments)
              ? Self.groupedInsertMerge(
                  old: base, new: Self.sinkEmojiCandidates(merged))
              : Self.stabilizedMerge(
                  old: base, new: Self.sinkEmojiCandidates(merged))),
            preedit: preedit))
        self.alignEngineHighlightToDisplayFirst()
      }
    }, main: {})
  }

  /// 尾巴按键按序入队后台重敲, 排空后记分段学习:
  /// 点选短词/前缀词后剩余输入不能在主线程逐键重敲
  /// (整句重翻译堵帧), 入队与用户后续按键保序。
  @MainActor
  func enqueueTailKeysAndRecordSegment(
    tailKeys: String,
    segment: (text: String, subtitle: String?,
              remainingBefore: String, previousText: String?)?
  ) {
    for key in tailKeys {
      enqueueEngineKey(.text(String(key)))
    }
    enqueueEngineOperation(background: {}, main: { [weak self] in
      guard let self else { return }
      if let segment {
        self.recordSegmentSelection(segment)
      }
      self.pendingSegmentSelection = nil
    })
  }
}
