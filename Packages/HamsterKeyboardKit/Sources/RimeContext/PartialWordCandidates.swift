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
    guard remainingKeys.count >= 8, !candidates.isEmpty else {
      return false
    }
    let (segments, hasCommittedPrefix) =
      remainingPreeditSegments(preedit)
    if hasCommittedPrefix { return segments.count >= 4 }
    if segments.count >= 4 {
      // 整句候选弱 (统计回归: 我现在是十大长裤辣不辣
      // 11 字垃圾居首、我现在排第 6; 一个圣母... 一个
      // 排 106): 首选是长整句, 或前三没有 2-3 字短词。
      if let first = candidates.first, first.text.count >= 6 {
        return true
      }
      return !candidates.prefix(3).contains {
        $0.index >= 0 && $0.text.count >= 2 && $0.text.count <= 3
      }
    }
    if segments.count == 3 {
      // 剩余 3 音节整词垃圾盖住分段短词 (统计回归:
      // 时别了... 识别排 17、手动炫... 手动排 7、
      // 先理解... 先排 29): 前六没有 2 字以内候选时
      // 给短词混排 (整词首选保留首位)。
      return !candidates.prefix(6).contains {
        $0.index >= 0 && $0.text.count <= 2
      }
    }
    return false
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
      if let subtitle = candidate.subtitle {
        let syllableCount = subtitle
          .split(whereSeparator: { $0 == " " || $0 == "'" })
          .count
        guard syllableCount == candidate.text.count else { continue }
      }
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
    let keepWholeFirst = segments.count == 3 && !hasCommittedPrefix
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

  /// 主线程合并短词影子结果: 过滤 permanent 忘记的
  /// 短词, 登记回放信息, 返回混排后的候选表。
  @MainActor
  func applyPartialWordShadow(
    _ shadow: PartialWordShadow,
    into exact: [CandidateSuggestion],
    fullKeys: String
  ) -> [CandidateSuggestion] {
    let filtered = shadow.candidates.filter {
      !isPermanentlySuppressed(text: $0.text, code: shadow.prefixKeys)
        && !isPermanentlySuppressed(text: $0.text, code: fullKeys)
    }
    guard !filtered.isEmpty else { return exact }
    // 短词组内先按会话近期加权 (刚打过的短词打头)。
    let visible = applySessionRecencyBoost(filtered)
    for candidate in visible {
      if let selection = shadow.selections[candidate.id] {
        partialWordSelections[candidate.id] = selection
      }
    }
    return Self.mergePartialWords(
      visible, into: exact, keepWholeFirst: shadow.keepWholeFirst)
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
    guard Self.shouldShowPartialWords(
      preedit: preedit, remainingKeys: remainingKeys,
      candidates: exact)
    else { return }
    enqueueEngineOperation(background: { [weak self] in
      guard let self,
            self.enginePipeline.currentPartialGeneration == generation,
            self.enginePipeline.pendingKeyCount == 0,
            self.enginePipeline.pendingOperationCount <= 1,
            Rime.shared.getInputKeys() == fullKeys,
            let shadow = self.capturePartialWordShadow(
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
          shadow, into: base, fullKeys: fullKeys)
        self.suggestions = phraseHead + merged
      }
    }, main: {})
  }


  /// 展开候选短词填充 (2026-12-22 za'liu'le'zhe'me'duo
  /// 展开只有整句+尾部单字): 不受弱触发门槛限制, 对
  /// 剩余输入前 1/2/3 音节分别影子查询, 取字数与音节数
  /// 一致的单字/两字/三字词 (咋/咋留/咋留了) 填进展开
  /// 列表。点选走既有 partial 回放 (选段+尾巴重敲)。
  func captureExpandedShortWordShadow(
    preedit: String, fullKeys: String, remainingKeys: String
  ) -> PartialWordShadow? {
    let (segments, _) = Self.remainingPreeditSegments(preedit)
    guard segments.count >= 3, remainingKeys.count >= 6 else { return nil }
    let committedKeys = String(fullKeys.dropLast(remainingKeys.count))
    var byLength: [Int: [CandidateSuggestion]] = [:]
    var selections: [UUID: PartialWordSelection] = [:]
    var seenTexts = Set<String>()
    for syllableCount in [2, 3, 1] where segments.count > syllableCount {
      guard let prefixLength = Self.partialWordPrefixLength(
        segments: segments, remainingKeys: remainingKeys,
        syllableCount: syllableCount) else { continue }
      let prefixKeys = String(remainingKeys.prefix(prefixLength))
      let tailKeys = String(remainingKeys.dropFirst(prefixLength))
      let prefixFullInput = committedKeys + prefixKeys
      guard Rime.shared.replaceInputKeys(
        prefixFullInput, startPos: 0, count: fullKeys.count)
      else { continue }
      let raw = candidateListLimit(
        index: 0, highlightIndex: -1, count: 16,
        deadlineMs: 16, minCount: 4, trackFetchEnd: false)
      let current = Rime.shared.getInputKeys()
      if current != fullKeys,
         !Rime.shared.replaceInputKeys(
           fullKeys, startPos: 0, count: current.count) {
        Logger.statistics.error("expanded short words: failed to restore input \"\(fullKeys)\"")
        return nil
      }
      var collected: [CandidateSuggestion] = []
      for candidate in raw where collected.count < 5 {
        guard candidate.text.count == syllableCount,
              !seenTexts.contains(candidate.text) else { continue }
        if let subtitle = candidate.subtitle, !subtitle.isEmpty {
          let subtitleSyllables = subtitle
            .split(whereSeparator: { $0 == " " || $0 == "'" }).count
          guard subtitleSyllables == syllableCount else { continue }
        }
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
    // 两字词最常用打头, 三字随后, 单字补尾。
    let result = (byLength[2] ?? []) + (byLength[3] ?? [])
      + (byLength[1] ?? [])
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
        let merged = self.applyPartialWordShadow(
          shadow, into: base, fullKeys: fullKeys)
        // 展开列表短词要看得见: 前 8 个短词打头, 整句
        // 候选随后, 其余短词再跟上。
        let shorts = merged.filter { $0.index == -4 }
        let rest = merged.filter { $0.index != -4 }
        self.suggestions = phraseHead + Array(shorts.prefix(8))
          + rest + Array(shorts.dropFirst(8))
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
