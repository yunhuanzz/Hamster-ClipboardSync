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
    /// 尾段补全影子 (两段尾段未打全): 合并时插到
    /// class0 精确组之后、既有 class1 之前, 不走
    /// 短词混排/冻结追加 (追加到展开尾等于没补)。
    var tailCompletion: Bool = false
    /// 280 补修: 捕获未查完 (单波预算耗尽 break,
    /// 与 fullParse truncated/tolerance incomplete
    /// 同口径)。合并照常交已抓部分, 但展开填充
    /// 不得把半成品定格/记完成/进预取缓存, 重开
    /// 展开须能补查剩余音节组。
    var incomplete: Bool = false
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

  /// 音节 -> 九键数字码 (每字母一键, 与
  /// rankFullPinyinCandidates 数字分支同表)。
  static func t9DigitCode(_ syllable: String) -> String {
    let map: [Character: Character] = [
      "a": "2", "b": "2", "c": "2", "d": "3", "e": "3",
      "f": "3", "g": "4", "h": "4", "i": "4", "j": "5",
      "k": "5", "l": "5", "m": "6", "n": "6", "o": "6",
      "p": "7", "q": "7", "r": "7", "s": "7", "t": "8",
      "u": "8", "v": "8", "w": "9", "x": "9", "y": "9",
      "z": "9",
    ]
    return String(syllable.compactMap { map[$0] })
  }

  static func isDigitSegment(_ segment: String) -> Bool {
    !segment.isEmpty && segment.allSatisfy {
      $0 >= "2" && $0 <= "9"
    }
  }

  static func isLetterSegment(_ segment: String) -> Bool {
    !segment.isEmpty && segment.allSatisfy {
      $0 >= "a" && $0 <= "z"
    }
  }

  /// 数字码覆盖分级 (275 简拼/尾段准入类修复,
  /// code-audit P0-1): 与段表无关, 只以剩余输入
  /// 数字码为基准, 不随学习锚定的切分漂移。
  /// 0 exact: 注释音节码拼串 == 输入 (946 心 xin、
  ///   96744 我是), >=3 字只判这一档, 其余保持
  ///   既有 class/三字简拼删除口径, 不借本分级
  ///   把压缩简拼/拼凑句提进前排。
  /// 1 B 尾段补全 (<=2 字): 注释码以输入为真前缀
  ///   (967 我是/我去/沃斯码 96744/9678/9674、
  ///   8426 天气码 842674 输入停在首音节边界)。
  ///   2 字尾段简拼是 intended 形态, 只分级不删。
  /// 2 B 切分补全 (<=2 字): 输入可切成每音节一段
  ///   且每段是该音节码前缀, 但首音节只打了声母
  ///   (2948 帮助 bang'zhu 切 2|948、5248 接触
  ///   jie'chu 切 5|248)。排尾段补全之后: 323
  ///   对策 dui'ce 切 3|23 不许压大的 da'de 尾段
  ///   补全, 同桶靠引擎序会把异读切分顶首位。
  /// 3 C 部分覆盖: 输入以注释码为真前缀, 尾数字
  ///   无人消费 (967 哟/握码 96 剩 7)。只沉不删,
  ///   好词之后单字仍可达。
  /// 4 D 异读分叉: 既非补全也非前缀 (967 又/有
  ///   码 968 第 3 位分叉; 977 先生/559 看看/
  ///   879 他是同型, 表内无 B 时本档保原序)。
  /// nil = 不判 (常用语/emoji/纠错 -3/无注释/注释
  /// 音节数与字数不符/>=3 字非 exact), 走既有
  /// class 桶。单字多读音取最优一档。
  static func digitCoverageTier(
    _ candidate: CandidateSuggestion, totalDigits: String
  ) -> Int? {
    guard totalDigits.count >= 2,
          totalDigits.allSatisfy({ $0 >= "2" && $0 <= "9" }),
          candidate.index >= 0 || candidate.index == -4,
          hasHanCandidateText(candidate.text),
          !isEmojiOrSymbolCandidate(candidate.text)
    else { return nil }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard !syllables.isEmpty else { return nil }
    if candidate.text.count == 1 {
      return syllables.map {
        digitCoverageTier(
          syllables: [$0], totalDigits: totalDigits)
      }.min()
    }
    guard syllables.count == candidate.text.count
    else { return nil }
    if candidate.text.count >= 3 {
      return syllables.map({ t9DigitCode($0) }).joined()
        == totalDigits ? 0 : nil
    }
    return digitCoverageTier(
      syllables: syllables, totalDigits: totalDigits)
  }

  static func digitCoverageTier(
    syllables: [String], totalDigits: String
  ) -> Int {
    let codes = syllables.map { t9DigitCode($0) }
    let code = codes.joined()
    if code == totalDigits { return 0 }
    if code.hasPrefix(totalDigits) { return 1 }
    if digitPartitionLengths(
         codes: codes, totalDigits: totalDigits) != nil {
      return 2
    }
    if totalDigits.hasPrefix(code) { return 3 }
    return 4
  }

  /// 输入数字切成每音节一段、每段是对应音节码
  /// 前缀的切分长度表 (967 我是 wo|shi -> [2,1]);
  /// 无此切分返回 nil。优先长段在前 (首音节尽量
  /// 全拼), 供 B 档判定与段表派生共用。
  static func digitPartitionLengths(
    codes: [String], totalDigits: String
  ) -> [Int]? {
    func search(_ index: Int, _ position: Int) -> [Int]? {
      if index == codes.count {
        return position == totalDigits.count ? [] : nil
      }
      let remainingSyllables = codes.count - index - 1
      let maxLength = min(
        codes[index].count,
        totalDigits.count - position - remainingSyllables)
      guard maxLength >= 1 else { return nil }
      for length in stride(
        from: maxLength, through: 1, by: -1) {
        let part = String(
          totalDigits.dropFirst(position).prefix(length))
        guard codes[index].hasPrefix(part) else { continue }
        if let rest = search(index + 1, position + length) {
          return [length] + rest
        }
      }
      return nil
    }
    return search(0, 0)
  }

  /// exact 候选是否与单字母段读法对齐 (943 段表
  /// zhe: 这 zhe 对齐进 exact 桶0, 些/血 xie 同码
  /// 异读不借数字覆盖桶提进前排压这个等 B 词;
  /// 946 xin 的因/音 yin、64 ni 的米/迷 mi 同理;
  /// 8426 tian 的提案 ti'an 是异切分 exact 词,
  /// 不进桶0 压田/甜等对齐 exact 单字)。数字段
  /// 无读法可对齐, 返回 true。
  static func isSegmentAlignedExact(
    _ candidate: CandidateSuggestion, segment: String
  ) -> Bool {
    guard isLetterSegment(segment) else { return true }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    if candidate.text.count == 1 {
      return syllables.contains(segment)
    }
    return syllables == [segment]
  }

  /// 统一显示切分 (build-239 根因修复): 九键真机
  /// preedit 是数字码段 (如 "96 32 94"), 旧终局分区/
  /// 分级/准入/生僻门只认字母段, 数字段整函数
  /// no-op, 评测喂字母段却全过——真机与评测两套
  /// 口径。现所有门共用本函数把数字段转字母段:
  /// 转换源与顶部显示 (t9UserInputKey) 同源——高亮
  /// 候选注释优先, 其次首个精确候选 (注释音节数与
  /// 段数相等且每段是对应音节 T9 码前缀; 或无空格
  /// 数字串与注释码拼串全等按音节长切分), 转换
  /// 规则同 t9pinyinToPinyin (段短于码时取注释
  /// 前缀, 如 "2"->c、"3"->d; 段等于码时取整音节,
  /// 如 "96"->wo)。高亮候选另认整串声母简拼
  /// ("23" 高亮吃的 chi'de -> c'd)。转不出时原样
  /// 返回数字段, candidateClass 走 T9 码类比较
  /// 兜底 (码全等 class0 / 音节边界前缀 class2 /
  /// 不对齐 class3), 不再整表 no-op。
  static func displaySegments(
    preedit: String, candidates: [CandidateSuggestion]
  ) -> (segments: [String], hasCommittedPrefix: Bool) {
    let raw = remainingPreeditSegments(preedit.lowercased())
    let segments = raw.segments
    guard segments.contains(where: isDigitSegment) else {
      return raw
    }
    // 277 两码默认全拼 (22 默认 b'c 纠正): 剩余恰
    // 2 位纯数字且有完整两字母音节 (22 ba/ca、
    // 96 wo/yo、32 da/fa) 时默认切分是整音节,
    // 简拼切分 (b'c/w'o) 只作边栏后备。旧口径靠
    // 前 10 exact 证据定段表, 学习把不错类简拼词
    // 顶满前排时 exact 单字证据出前 10, 高亮简拼
    // 锚定 b'c。读音取全表首个 exact 单字证据
    // (53 了 le 先于 ke、64 你 ni 先于 mi), 无证据
    // 取音节表首项。无完整音节的两码 (59 k'y、
    // 69/79/89/99) 是无歧义简拼, 不在此列, 保持
    // 简拼默认。含字母段 = 边栏已锁, 不覆盖。
    if segments.allSatisfy(isDigitSegment) {
      let joinedDigits = segments.joined()
      let complete = completeSyllables(
        forDigitCode: joinedDigits)
      if joinedDigits.count == 2, !complete.isEmpty {
        let completeSet = Set(complete)
        var reading = complete[0]
        for candidate in candidates
        where candidate.text.count == 1 {
          let syllables = normalizedAnnotationSyllables(
            candidate.subtitle)
          if let match = syllables.first(where: {
            completeSet.contains($0)
          }) {
            reading = match
            break
          }
        }
        return ([reading], raw.hasCommittedPrefix)
      }
    }
    // 候选尝试序: 高亮 (引擎首选, 顶部拼音同源) 在
    // 前, 其余按表序; 常用语/emoji 联想无注释不参与。
    let usable = candidates.filter {
      $0.index != -1 && $0.index != -2
        && !isEmojiOrSymbolCandidate($0.text)
    }
    let highlighted = usable.filter { $0.isAutocomplete }
    let ordered = highlighted
      + usable.filter { !$0.isAutocomplete }
    // 默认切分单一口径 (2026-12-26): 纯数字剩余且前
    // 排有 exact 全覆盖候选 (注释音节码拼串==输入、
    // 音节数==字数) 时, 段表取其读音, 不再让高亮候
    // 选的替代切分 (黛比你好 dai'bi'ni'hao 压大饼干
    // dai'bing'gan、对岸 dui'an 压符号 fu'hao) 决定
    // 段表再反过来压 exact 组头。多个 exact 切分取
    // 音节数少者 (全拼长词优先), 同音节数取引擎序
    // 靠前者 (符号 raw2 先于对岸 raw14); 影子候选
    // (-4) 按其在表内位置排在引擎候选之后, 同为影
    // 子保持影子生成序 (这显然先于谢显然)。含字母
    // 段 (用户已锁) 不走此路, 锁定读音不被默认切
    // 分越过。
    if segments.allSatisfy(isDigitSegment) {
      let inputDigits = segments.joined()
      var best: (syllables: [String], rank: Int, high: Bool)?
      for (position, candidate) in usable.prefix(10).enumerated() {
        guard let syllables = exactFullCoverageSyllables(
          candidate, totalDigits: inputDigits) else { continue }
        let rank = candidate.index >= 0
          ? candidate.index : 1000 + position
        // 常用句保底 (2026-12-27): 高频整词 exact
        // (谢谢你 wt286443) 不被少音节低频词 (血症
        // wt1761, 2 音节) 抢段表——少音节优先只在
        // 同为高频/同非高频时比, 否则段表取高频
        // 常用句读音, 显示切分与首候选一致。音节数
        // 相同时不靠高频抢段表 (都好看 dou'hao'kan
        // 高频抢 fu'hao'lan 段表会把符号栏打进容错
        // 尾 rank6->26, 锚点实测), 仍按引擎序。
        // 高频表缺失时 high 全 false, 退回旧口径。
        let high = DictTierStore.shared.isHighFreq(candidate.text)
        if let current = best {
          if current.high != high,
             current.syllables.count != syllables.count {
            if current.high { continue }
          } else if (current.syllables.count, current.rank)
            <= (syllables.count, rank) {
            continue
          }
        }
        best = (syllables, rank, high)
      }
      if let best {
        return (best.syllables, raw.hasCommittedPrefix)
      }
    }
    // 275 简拼锚定收紧 (code-audit P1-1): 纯数字
    // 段且前 10 有 B 类尾段补全 (967 我是 wo'shi)
    // 时, >=3 字纯声母切分 (y'm's 形, 读音全码比
    // 输入长 >=2) 不得锚定默认段表——无论高亮与
    // 否, 学习顶出的三字简拼读法不许压过更满的
    // 尾段补全读法。无 B 时纯声母切分是唯一证据
    // (977 x's's/559 k'k'z), 保留锚定, 否则顶部
    // 显示退回裸数字段。含字母段 = 用户已锁, 不
    // 在此限 (segments 全数字才判)。
    let pureDigitSegments = segments.allSatisfy(
      isDigitSegment)
    let tierInputDigits = pureDigitSegments
      ? segments.joined() : ""
    let hasTailCompletion = pureDigitSegments
      && ordered.prefix(10).contains {
        let tier = digitCoverageTier(
          $0, totalDigits: tierInputDigits)
        return tier == 1 || tier == 2
      }
    func isPureInitialAnchor(
      _ result: [String], syllables: [String]
    ) -> Bool {
      hasTailCompletion && syllables.count >= 3
        && result.allSatisfy { $0.count == 1 }
        && syllables.joined().count
          >= tierInputDigits.count + 2
    }
    func converted(
      _ candidate: CandidateSuggestion,
      allowAbbreviation: Bool
    ) -> [String]? {
      let syllables = normalizedAnnotationSyllables(
        candidate.subtitle)
      guard !syllables.isEmpty else { return nil }
      // 段数相等逐段对齐: 字母段须是音节前缀, 数字
      // 段须是音节 T9 码前缀 (段长即已打码长)。
      if syllables.count == segments.count {
        var result: [String] = []
        for (segment, syllable) in zip(segments, syllables) {
          if isLetterSegment(segment) {
            guard syllable.hasPrefix(segment) else {
              return nil
            }
            result.append(segment)
          } else if isDigitSegment(segment) {
            guard t9DigitCode(syllable).hasPrefix(segment)
            else { return nil }
            result.append(
              String(syllable.prefix(segment.count)))
          } else {
            return nil
          }
        }
        return isPureInitialAnchor(result, syllables: syllables)
          ? nil : result
      }
      // 无空格数字串: 注释码拼串与输入全等时按音节
      // 切分 (963294 + 我打字 wo'da'zi -> wo/da/zi);
      // 整串声母简拼只认高亮候选 (23 + 吃的 -> c/d,
      // 非高亮简拼候选不许锁定读法, 类比较兜底保序)。
      guard segments.allSatisfy(isDigitSegment) else {
        return nil
      }
      let inputDigits = segments.joined()
      let codes = syllables.map { t9DigitCode($0) }
      if codes.joined() == inputDigits {
        return syllables
      }
      if allowAbbreviation,
         syllables.count == inputDigits.count,
         zip(inputDigits, codes).allSatisfy({
           $1.first == $0
         }) {
        let result = syllables.map { String($0.prefix(1)) }
        return isPureInitialAnchor(result, syllables: syllables)
          ? nil : result
      }
      return nil
    }
    // 锚定证据限前 10 (与 exact 证据同口径): 深位
    // 候选不许定段表, 锚定词随后被终局删除、段表
    // 下一波换锚的显示抖动由此断。
    for candidate in ordered.prefix(10) {
      if let result = converted(
        candidate,
        allowAbbreviation: candidate.isAutocomplete) {
        return (result, raw.hasCommittedPrefix)
      }
    }
    // 锚定被拒/无锚时优先取 B 类补全候选定段表
    // (967 我是切 96|7 -> wo/s, 顶部显 wo's 而非
    // y'm's/yo's); B 无切分形 (8426 天气停在音节
    // 边界) 不派生, 退回数字段走音节 DP 显示。
    if hasTailCompletion {
      for candidate in ordered.prefix(10)
      where [1, 2].contains(digitCoverageTier(
        candidate, totalDigits: tierInputDigits) ?? 0) {
        let syllables = normalizedAnnotationSyllables(
          candidate.subtitle)
        guard syllables.count == candidate.text.count
        else { continue }
        let codes = syllables.map { t9DigitCode($0) }
        if let lengths = digitPartitionLengths(
             codes: codes, totalDigits: tierInputDigits) {
          return (
            zip(syllables, lengths).map {
              String($0.prefix($1))
            },
            raw.hasCommittedPrefix)
        }
      }
    }
    return raw
  }

  /// 已有段表入口 (分级/准入/生僻门): 数字段先按
  /// 同一口径转字母段再判类, 调用方漏转也不再
  /// 数字段 no-op。字母段原样返回零成本。
  static func displaySegments(
    segments: [String], candidates: [CandidateSuggestion]
  ) -> [String] {
    guard segments.contains(where: isDigitSegment) else {
      return segments
    }
    return displaySegments(
      preedit: segments.joined(separator: " "),
      candidates: candidates).segments
  }

  /// 有效剩余段数 (长组字判定口径): 字母段/空格数字
  /// 段的段数即切分段数, 直接采信; 无空格数字串
  /// (真机 preedit 可能整串不切分, 如
  /// wo'gan'jue'...'chang 的 28 位数字一整段) 时
  /// displaySegments 转不出就只剩 1 段, 长组字布局/
  /// 影子/分组整条不触发——展开表整句→单字→整句→
  /// 生僻单字 (2026-12-25 真机)。此时用高亮/首个
  /// 汉字候选的注释音节数 (无注释用字数) 推段数:
  /// 注释码拼串须与输入互为前缀 (同码异读高亮句
  /// 码长相等亦可), 且数字长须够撑音节数 (均码
  /// >=2 位/音节, 防短输入的长补全误判长组字)。
  static func effectiveSegmentCount(
    preedit: String, candidates: [CandidateSuggestion]
  ) -> Int {
    let segments = displaySegments(
      preedit: preedit, candidates: candidates).segments
    if segments.count >= 2 { return segments.count }
    let digits = segments.joined().filter { $0.isNumber }
    guard digits.count >= 10 else { return segments.count }
    let usable = candidates.filter {
      $0.index != -1 && $0.index != -2
        && hasHanCandidateText($0.text)
        && !isEmojiOrSymbolCandidate($0.text)
    }
    let ordered = usable.filter { $0.isAutocomplete }
      + usable.filter { !$0.isAutocomplete }
    for candidate in ordered {
      let syllables = normalizedAnnotationSyllables(
        candidate.subtitle)
      let count = syllables.isEmpty
        ? candidate.text.count : syllables.count
      guard count >= 5, digits.count >= count * 2 - 2
      else { continue }
      if syllables.isEmpty {
        if candidate.isAutocomplete { return count }
        continue
      }
      let codes = syllables.map { t9DigitCode($0) }.joined()
      if digits.hasPrefix(codes) || codes.hasPrefix(digits)
        || (candidate.isAutocomplete
          && codes.count == digits.count) {
        return count
      }
    }
    return segments.count
  }

  /// 影子查询切分段: displaySegments 转出的段表
  /// 够长直接用 (字母段/空格数字段, 段长即码长);
  /// 无空格数字串转不出时, 用候选注释音节码逐个
  /// 对输入数字前缀, 取最长对齐前缀音节表 (高亮
  /// 候选优先, 非高亮须对齐 >=4 音节才采信, 防
  /// 异读候选锁定错切分)。影子前缀码长/核验共用。
  static func shadowSegments(
    preedit: String, candidates: [CandidateSuggestion]
  ) -> [String] {
    let segments = displaySegments(
      preedit: preedit, candidates: candidates).segments
    if segments.count >= 3 { return segments }
    let digits = remainingPreeditSegments(
      preedit.lowercased()).segments.joined()
      .filter { $0.isNumber }
    guard digits.count >= 6 else { return segments }
    let usable = candidates.filter {
      $0.index != -1 && $0.index != -2
        && !isEmojiOrSymbolCandidate($0.text)
    }
    let ordered = usable.filter { $0.isAutocomplete }
      + usable.filter { !$0.isAutocomplete }
    var best: [String] = []
    for candidate in ordered {
      let syllables = normalizedAnnotationSyllables(
        candidate.subtitle)
      guard syllables.count >= 3 else { continue }
      var prefix: [String] = []
      var consumed = 0
      for syllable in syllables {
        let code = t9DigitCode(syllable)
        guard String(digits.dropFirst(consumed))
          .hasPrefix(code) else { break }
        prefix.append(syllable)
        consumed += code.count
      }
      if candidate.isAutocomplete, prefix.count >= 3 {
        return prefix
      }
      if prefix.count > best.count { best = prefix }
    }
    return best.count >= 4 ? best : segments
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
    let (segments, hasCommittedPrefix) = displaySegments(
      preedit: preedit, candidates: candidates)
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
    guard segments.count > syllableCount else { return nil }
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

  /// 已锁段区间 (fullKeys 坐标): 剩余输入前导字母即
  /// 用户边栏锁定的音节串, 段界取当前段表。影子查
  /// 询整串替换输入会让 librime AdjustLockedSpans
  /// 丢弃重叠锁 (2026-12-26 六例: 锁 xian/an 后展
  /// 开影子整串换入换出, an 锁丢失, 再锁 zhe 时 an
  /// 被重切 a'n); 影子恢复完整输入后必须按原区间
  /// 逐段重锁, 已锁段不重切不变式才成立。段表与
  /// 前导字母对不齐时返回空 (不猜段界)。
  static func lockedSegmentSpans(
    preedit: String, fullKeys: String, remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> [(startPos: Int, text: String)] {
    let lockedLetters = remainingKeys.prefix {
      $0 >= "a" && $0 <= "z"
    }.count
    guard lockedLetters > 0,
          fullKeys.hasSuffix(remainingKeys) else { return [] }
    let segments = displaySegments(
      preedit: preedit, candidates: candidates).segments
    let offset = fullKeys.count - remainingKeys.count
    var covered = 0
    var spans: [(startPos: Int, text: String)] = []
    for segment in segments where covered < lockedLetters {
      guard isLetterSegment(segment) else { return [] }
      spans.append((offset + covered, segment))
      covered += segment.count
    }
    guard covered == lockedLetters else { return [] }
    return spans
  }

  /// 影子恢复完整输入后逐段重锁 (仅输入已确认恢复
  /// 为 fullKeys 时调用; 每段一次重译, 只在有已锁
  /// 段时发生)。
  func relockSegmentSpans(
    _ spans: [(startPos: Int, text: String)], fullKeys: String
  ) {
    guard !spans.isEmpty,
          Rime.shared.getInputKeys() == fullKeys else { return }
    for span in spans {
      _ = Rime.shared.lockInputSpan(
        span.text, startPos: span.startPos,
        count: span.text.count)
    }
  }

  /// 短词影子查询 (后台引擎队列段): 换前缀查引擎取
  /// 2-3 字候选, 查完恢复完整输入。调用方保证独占
  /// 引擎且输入仍是 fullKeys。
  func capturePartialWordShadow(
    preedit: String, fullKeys: String, remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> PartialWordShadow? {
    guard !Self.shouldSkipBackgroundShadowReplay(
      preedit: preedit, fullKeys: fullKeys,
      remainingKeys: remainingKeys)
    else { return nil }
    guard Self.shouldShowPartialWords(
      preedit: preedit, remainingKeys: remainingKeys,
      candidates: candidates)
    else { return nil }
    let segments = Self.shadowSegments(
      preedit: preedit, candidates: candidates)
    guard let prefixLength = Self.partialWordPrefixLength(
      segments: segments, remainingKeys: remainingKeys)
    else { return nil }
    let prefixKeys = String(remainingKeys.prefix(prefixLength))
    let tailKeys = String(remainingKeys.dropFirst(prefixLength))
    let committedKeys = String(
      fullKeys.dropLast(remainingKeys.count))
    let prefixFullInput = committedKeys + prefixKeys
    // 279A 增量段缓存: 前缀段 (首 2 音节) 不变时
    // 命中零引擎调用, 只按当前 tailKeys 重建回放
    // 登记; 长句逐键追加尾码不再每键整串换入换出
    // 重译同一前缀。键含段表前缀 (核验口径)。
    let poolKey = "p|" + prefixFullInput + "|"
      + segments.prefix(2).joined(separator: "'")
    if let pool = partialPrefixPool(poolKey) {
      var hitResult: [CandidateSuggestion] = []
      var hitSelections: [UUID: PartialWordSelection] = [:]
      for item in pool.prefix(6) {
        let suggestion = CandidateSuggestion(
          index: -4, label: "", text: item.text,
          title: item.text, isAutocomplete: false,
          subtitle: item.subtitle)
        hitSelections[suggestion.id] = PartialWordSelection(
          prefixFullInput: prefixFullInput,
          engineIndex: item.engineIndex, tailKeys: tailKeys)
        hitResult.append(suggestion)
      }
      guard !hitResult.isEmpty else { return nil }
      return PartialWordShadow(
        candidates: hitResult, selections: hitSelections,
        prefixKeys: prefixKeys, keepWholeFirst: false)
    }
    let lockedSpans = Self.lockedSegmentSpans(
      preedit: preedit, fullKeys: fullKeys,
      remainingKeys: remainingKeys, candidates: candidates)
    // 279 检查点加密: 换入查询前认抢占 (调用方段
    // 检查点之后、真正摸引擎之前新键/点选已到时
    // 整单不查, 不做无谓的换入+抓取+恢复重译)。
    guard !enginePipeline.shouldPreemptShadow else {
      return nil
    }
    guard Rime.shared.replaceInputKeys(
      prefixFullInput, startPos: 0, count: fullKeys.count)
    else { return nil }
    // 270 确定性影子池: minCount == count, 池深
    // 不随 8ms 截止/负载在 3..12 浮动 (stability-268
    // 残余 7 处同改; 耗尽返回更少仍确定)。
    let raw = candidateListLimit(
      index: 0, highlightIndex: -1, count: 12,
      deadlineMs: 0, minCount: 12, trackFetchEnd: false)
    // 恢复完整输入 (不 sync, 显示不变)。
    let current = Rime.shared.getInputKeys()
    if current != fullKeys,
       !Rime.shared.replaceInputKeys(
         fullKeys, startPos: 0, count: current.count) {
      Logger.statistics.error("partial words: failed to restore input \"\(fullKeys)\" after shadow query.")
      return nil
    }
    relockSegmentSpans(lockedSpans, fullKeys: fullKeys)
    // 279A: 核验全集入池缓存 (旧只取前 6, 同一
    // raw 多收零引擎成本), 显示仍取前 6 不变。
    // 279 组装合并: queue 的抓取后抢占检查移到
    // 入池之后 (见下), 已付的引擎抓取不浪费,
    // 下一键同前缀零引擎命中; 加工只是过滤 12 条。
    var pool: [(text: String, subtitle: String?,
                engineIndex: Int)] = []
    var poolSeen = Set<String>()
    for candidate in raw {
      guard candidate.text.count >= 2,
            candidate.text.count <= 3,
            !poolSeen.contains(candidate.text)
      else { continue }
      // 影子来源+字数核验 (注释归一解析, 无注释按
      // 前缀查询来源接受; 任一段注释异读仍拒)。
      guard Self.isShadowPrefixWord(
        candidate, segments: segments,
        syllableCount: candidate.text.count)
      else { continue }
      poolSeen.insert(candidate.text)
      pool.append((
        text: candidate.text, subtitle: candidate.subtitle,
        engineIndex: candidate.index))
    }
    storePartialPrefixPool(poolKey, pool)
    // 279 检查点加密 (queue, 组装合并后移至入池后):
    // 抓取期间已有新键/点选时不再组装注定被发布
    // 守卫丢弃的影子表 (引擎已恢复+重锁, 中止安全;
    // 池已入缓存, 下一键同前缀直接命中)。
    guard !enginePipeline.shouldPreemptShadow else {
      return nil
    }
    var result: [CandidateSuggestion] = []
    var selections: [UUID: PartialWordSelection] = [:]
    for item in pool.prefix(6) {
      let suggestion = CandidateSuggestion(
        index: -4, label: "", text: item.text,
        title: item.text, isAutocomplete: false,
        subtitle: item.subtitle)
      selections[suggestion.id] = PartialWordSelection(
        prefixFullInput: prefixFullInput,
        engineIndex: item.engineIndex, tailKeys: tailKeys)
      result.append(suggestion)
    }
    var seenTexts = Set(result.map { $0.text })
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
          deadlineMs: 0, minCount: 8, trackFetchEnd: false)
        let current = Rime.shared.getInputKeys()
        if current != fullKeys {
          _ = Rime.shared.replaceInputKeys(
            fullKeys, startPos: 0, count: current.count)
        }
        relockSegmentSpans(lockedSpans, fullKeys: fullKeys)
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
          var reordered: [CandidateSuggestion] = []
          reordered.append(contentsOf: result.prefix(2))
          reordered.append(singles[0])
          reordered.append(contentsOf: result.dropFirst(2))
          reordered.append(contentsOf: singles.dropFirst())
          result = reordered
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
    keepWholeFirst: Bool = false,
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    // 与短词重名的整句表项去掉, 短词版 (点选只选
    // 这一段) 占前位, 同名两项并存会选错段。
    // 数字段先转字母段再判类 (调用方传原始段也不
    // 再整表误判异读)。
    let segments = displaySegments(
      segments: segments, candidates: partial + exact)
    let partialTexts = Set(partial.map { $0.text })
    let rest = exact.filter { !partialTexts.contains($0.text) }
    guard !partial.isEmpty else { return exact }
    if keepWholeFirst {
      // 全部 class0/1 整词先行 (旧实现只保首位一个,
      // 其余精确整词被短词压住); 无切分信息时退回
      // 只保首位。分段选词后调用方不传 keepWholeFirst,
      // 短词优先语义不变。
      let wholeHead = segments.isEmpty
        ? Array(rest.prefix(1))
        : rest.filter {
            let cls = candidateClass($0, segments: segments)
            return cls == 0 || cls == 1
          }
      if !wholeHead.isEmpty {
        let headTexts = Set(wholeHead.map { $0.text })
        var merged: [CandidateSuggestion] = []
        merged.append(contentsOf: wholeHead)
        merged.append(contentsOf: partial.prefix(3))
        merged.append(contentsOf: rest.filter {
          !headTexts.contains($0.text)
        })
        merged.append(contentsOf: partial.dropFirst(3))
        return merged
      }
    }
    var merged: [CandidateSuggestion] = []
    merged.append(contentsOf: partial.prefix(3))
    merged.append(contentsOf: rest)
    merged.append(contentsOf: partial.dropFirst(3))
    return merged
  }

  // MARK: - 统一候选分类与终局分区 (2026-12-25 审计)
  //
  // 旧 enforceFullCoverageBeforePrefix 只救"精确前缀压
  // 全覆盖": 是啊 (shi'a) 压是不是 (shi'bu'shi)、内容
  // (nei'rong) 压美容的 (mei'rong'de)、'2'/HCl 压精确
  // 候选都不是精确前缀, 旧函数直接 no-op; 且常用语
  // 前置、冻结合并、续抓追加都能在它之后再重排。
  // 现统一分类, 所有输出路径 (主同步/异步影子/展开
  // 影子/续抓/容错追加) 末尾都过这一道:
  //   class0 精确全覆盖: 注释音节与切分段逐个全等
  //   class1 简拼对齐全覆盖: 音节数吃满段数, 每段是
  //     对应音节的前缀 (含无注释尾助词声母补全, 见下)
  //   class2 精确前缀 / 未核验全长: 注释与段前缀对齐
  //     但没吃满, 或无注释无法核验 (无注释整句从旧
  //     "全覆盖"降到这里, 不再冒充已核验精确)
  //   class3 异读/同码不对齐: 任一段与注释音节既不
  //     全等也不是其前缀 (九键同键撞码、异读词)
  //   class4 非汉字准入尾: 无汉字且含字母/数字/希腊
  //     字母/上下标 (HCl/'2'/CaSO₄); B超/T恤含汉字不算
  // 触发: 任一非精确排在精确之前 (广义类序倒置)。
  // 2-4 段未分段走完整类分区; >=5 段/已分段/单段走
  // 窄分区 (class0/1/2 内部序不动, 保微信分组与分段
  // 短词优先, 只把 class3/4 与未核验全长句沉下去)。
  // 类内相对序稳定: 学习/近期/上下文/触点/词库分级
  // 只能在类内排, 永不越过已核验精确; 学过词豁免只
  // 免摘除不免越级; 显式置顶 (pinnedTexts, 调用方按
  // 码匹配后传入) 是声明优先级, 允许越级打头; 常用
  // 语补全 (-1) 无逐段注释可核验对齐, 有 class0 时
  // 只能排 class0 组之后, 无 class0 才打头; 相关
  // emoji/-2 至少排在一个中文精确候选之后、第一行内。

  /// 注释音节归一解析: 去括号 (［］[]【】())、声调
  /// (带调字母归一基础字母、ü->v、声调数字作分隔)、
  /// 大小写; 其余字符 (空格/'/汉字注释) 都是分隔符。
  static func normalizedAnnotationSyllables(
    _ subtitle: String?
  ) -> [String] {
    guard let subtitle else { return [] }
    var syllables: [String] = []
    var current = ""
    func flush() {
      if !current.isEmpty {
        syllables.append(current)
        current = ""
      }
    }
    for scalar in subtitle.unicodeScalars {
      switch scalar.value {
      case 0x61...0x7A:
        current.unicodeScalars.append(scalar)
      case 0x41...0x5A:
        current.unicodeScalars.append(
          UnicodeScalar(scalar.value + 32)!)
      case 0xE0...0xE5, 0xC0...0xC5, 0x101, 0x100,
           0x1CE, 0x1CD:
        current.append("a")
      case 0xE8...0xEB, 0xC8...0xCB, 0x113, 0x112,
           0x11B, 0x11A:
        current.append("e")
      case 0xEC...0xEF, 0xCC...0xCF, 0x12B, 0x12A,
           0x1D0, 0x1CF:
        current.append("i")
      case 0xF2...0xF6, 0xD2...0xD6, 0x14D, 0x14C,
           0x1D2, 0x1D1:
        current.append("o")
      case 0xF9...0xFB, 0xD9...0xDB, 0x16B, 0x16A,
           0x1D4, 0x1D3:
        current.append("u")
      case 0xFC, 0xDC, 0x1D6, 0x1D8, 0x1DA, 0x1DC:
        current.append("v")
      default:
        flush()
      }
    }
    flush()
    return syllables
  }

  static func hasHanCandidateText(_ text: String) -> Bool {
    text.unicodeScalars.contains {
      (0x4E00...0x9FFF).contains($0.value)
        || (0x3400...0x4DBF).contains($0.value)
        || (0xF900...0xFAFF).contains($0.value)
        || $0.value >= 0x20000
    }
  }

  /// 非汉字准入尾: 无汉字, 且含字母/数字/希腊字母/
  /// 上下标, 或单字标点符号 (·/丶类, 269 审计展开
  /// 尾符号; 常用中文标点，。！？、；：除外保留)。
  /// 纯 emoji 不算 (emoji 语义不变, 见
  /// isEmojiOrSymbolCandidate); 含汉字 (B超/T恤) 不算。
  static func isNonHanAdmissionTail(_ text: String) -> Bool {
    if text.unicodeScalars.contains(where: {
      (0x3040...0x30FF).contains($0.value)
        || (0xAC00...0xD7AF).contains($0.value)
    }) { return true }
    guard !hasHanCandidateText(text) else { return false }
    if text.count == 1, let ch = text.first,
       !"，。！？、；：".contains(ch),
       ch.unicodeScalars.allSatisfy({
         CharacterSet.punctuationCharacters.contains($0)
           || CharacterSet.symbols.contains($0)
       }) {
      return true
    }
    return text.unicodeScalars.contains { scalar in
      let ch = Character(scalar)
      return ch.isLetter || ch.isNumber
        || (0x370...0x3FF).contains(scalar.value)
        || (0x1F00...0x1FFF).contains(scalar.value)
        || (0x2070...0x209F).contains(scalar.value)
        || scalar.value == 0xB2 || scalar.value == 0xB3
        || scalar.value == 0xB9
    }
  }

  /// 尾助词读音表 (助词补全判定共用口径)。
  static let tailParticleReadings: [Character: String] = [
    "的": "de", "了": "le", "吧": "ba", "吗": "ma",
    "呢": "ne", "啊": "a", "呀": "ya", "嘛": "ma",
    "么": "me", "啦": "la",
  ]

  /// 无注释尾助词声母补全: 字数吃满段数、尾字助词、
  /// 末段是助词读音的真前缀 (d<de、b<ba; 末段已是
  /// 全音节 de/ba 不算补全)。视频里的 (shi'pin'jie'd)
  /// 靠这条进 class1; 无注释内容 的 (mei'rong'de 末段
  /// de 全音节) 不进, 只算 class2 未核验, 不越精确。
  static func isUnannotatedParticleAbbreviation(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    guard segments.count >= 2,
          candidate.text.count == segments.count,
          hasHanCandidateText(candidate.text),
          let last = candidate.text.last,
          let reading = tailParticleReadings[last],
          let lastSegment = segments.last
    else { return false }
    return lastSegment != reading
      && reading.hasPrefix(lastSegment)
  }

  /// 2-3 位数字码对应的完整音节表 (22->[ba,ca],
  /// 96->[wo,yo], 946->[xin,yin], 943->[xie,zhe]);
  /// 无完整音节返回空 (59 k'y 类无歧义简拼)。
  /// 277: 由 3 位扩到 2 位, 两码默认全拼与
  /// isDefaultFullSyllableCandidate (b'c 段表下
  /// 吧 ba 仍判 class0) 共用。
  static func completeSyllables(
    forDigitCode code: String
  ) -> [String] {
    guard (2...3).contains(code.count),
          code.allSatisfy({ $0 >= "2" && $0 <= "9" })
    else { return [] }
    return (t9ToPinyinMapping[code] ?? []).filter {
      $0.count >= 2 && $0.allSatisfy { $0.isLowercase }
    }
  }

  /// 默认整音节切分 (build-247 真机: 打 946 想打 xin,
  /// 引擎默认切 zh'm 这么第一、边栏 xin 垫底; 打 943
  /// 想打 zhe, 默认切 z'ge 这个第一、边栏 xie 压 zhe;
  /// 277 打 22 默认 b'c 同类, 两码整音节 ba 默认)。
  /// 根因: zhe->zh/me->m 等 derive 让简拼切分是正常
  /// 拼写路径, 学习/词频把这么/这个顶首位, 整音节
  /// 单字心/这在终局分区按简拼段判 class3 沉底。
  /// 规则按类: 剩余恰 3 位数字码且有完整音节时, 整
  /// 音节是默认切分, 简拼切分只作后备 (仍在表内可
  /// 选, 边栏锁 zh/z 后由调用方关掉本规则)。
  /// 默认读音取候选证据: 表内第一个注释为完整音节
  /// 的单字 (引擎序心>音、这>写), 无证据退回音节表
  /// 首项。剩余码含字母 = 用户已在边栏锁定段, 不
  /// 覆盖其选择, 返回 nil。
  static func defaultFullSyllable(
    remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> String? {
    let complete = completeSyllables(forDigitCode: remainingKeys)
    guard !complete.isEmpty else { return nil }
    let completeSet = Set(complete)
    for candidate in candidates
    where candidate.index >= 0 && candidate.text.count == 1 {
      let syllables = normalizedAnnotationSyllables(
        candidate.subtitle)
      if let match = syllables.first(where: {
        completeSet.contains($0)
      }) {
        return match
      }
    }
    return complete.first
  }

  /// 候选是否默认整音节切分的精确候选: 注释音节码
  /// 拼串与剩余总码全等, 且音节数少于当前切分段数
  /// ——当前切分是把完整音节拆成简拼段 (946 心 xin
  /// 对 zh'm、943 这 zhe 对 z'ge、5483393684 九的
  /// 问题 jiu'de'wen'ti 对 k'hu'de'wen'ti), 整音节
  /// 切分是默认, 简拼对齐词 (这么/这个/客户的问题)
  /// 只作后备。单字多读音任一读音是总码完整音节同
  /// 理。段表已是整音节时音节数不小于段数, 本判定
  /// 不成立, 走原逐段精确 class0 无副作用。
  static func isDefaultFullSyllableCandidate(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    guard segments.count >= 2,
          segments.allSatisfy({
            isDigitSegment($0) || isLetterSegment($0)
          }),
          hasHanCandidateText(candidate.text)
    else { return false }
    let totalDigits = segments.map {
      isDigitSegment($0) ? $0 : t9DigitCode($0)
    }.joined()
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard !syllables.isEmpty else { return false }
    if candidate.text.count == 1 {
      let complete = completeSyllables(
        forDigitCode: totalDigits)
      guard !complete.isEmpty else { return false }
      let completeSet = Set(complete)
      return syllables.contains { completeSet.contains($0) }
    }
    guard syllables.count == candidate.text.count,
          syllables.count < segments.count
    else { return false }
    return syllables.map { t9DigitCode($0) }.joined()
      == totalDigits
  }

  /// exact 全覆盖核验 (默认切分类修复 B 层共用):
  /// 注释音节数 == 字数且逐音节九键码拼串与剩余
  /// 总码全等, 不限首音节码长 (符号 fu'hao 首音节
  /// 2 码、带饼干 dai'bing'gan 首音节 3 码同判)。
  /// 单字多读音任一读音码与总码全等即 exact。
  /// 返回核验通过的音节表 (单字返回命中的读音)。
  static func exactFullCoverageSyllables(
    _ candidate: CandidateSuggestion, totalDigits: String
  ) -> [String]? {
    guard hasHanCandidateText(candidate.text),
          !totalDigits.isEmpty
    else { return nil }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard !syllables.isEmpty else { return nil }
    if candidate.text.count == 1 {
      return syllables.first {
        t9DigitCode($0) == totalDigits
      }.map { [$0] }
    }
    guard syllables.count == candidate.text.count,
          syllables.map({ t9DigitCode($0) }).joined()
            == totalDigits
    else { return nil }
    return syllables
  }

  /// 候选是否 exact 全覆盖剩余段总码 (段表口径:
  /// 数字段原样、字母段转九键码后拼串比对)。
  static func isExactFullCoverageCandidate(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    guard !segments.isEmpty,
          segments.allSatisfy({
            isDigitSegment($0) || isLetterSegment($0)
          })
    else { return false }
    let totalDigits = segments.map {
      isDigitSegment($0) ? $0 : t9DigitCode($0)
    }.joined()
    return exactFullCoverageSyllables(
      candidate, totalDigits: totalDigits) != nil
  }

  /// 默认切分证据 (顶部显示/边栏当前段用, A 层):
  /// 剩余纯数字时, 前排 (前 5 个汉字候选内) 第一个
  /// exact 全覆盖候选的注释即默认切分——证据必须
  /// 在 class0 组头附近, 显示与首候选读音同源。
  /// 旧口径扫全表找首 3 码完整音节证据, 深位证据
  /// (38426 对岸 dui'an 第 27 位) 压过首候选冬天
  /// 定格显示, 三方不一致; 且只认首 3 码完整音节,
  /// 2 码首音节 exact (符号 fu'hao) 永无证据身份。
  /// 证据不在前排返回 nil, 调用方退回段表口径
  /// (与候选分区同源), 不显深位证据切分。剩余含
  /// 字母 = 边栏已锁定, 返回 nil 不覆盖用户选择。
  static func defaultFullParseSyllables(
    remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> [String]? {
    guard remainingKeys.count >= 2,
          remainingKeys.allSatisfy({
            $0 >= "2" && $0 <= "9"
          })
    else { return nil }
    var hanSeen = 0
    for candidate in candidates
    where (candidate.index >= 0 || candidate.index == -4)
      && hasHanCandidateText(candidate.text)
      && !isEmojiOrSymbolCandidate(candidate.text) {
      hanSeen += 1
      if hanSeen > 5 { return nil }
      // -4 整音节影子整句同为证据 (注释码拼串与剩余
      // 全等才过核验, 短词影子码长不足自然落选);
      // 不认它则候选/边栏已 jiu 口径、顶部仍 k'hu。
      if let syllables = exactFullCoverageSyllables(
        candidate, totalDigits: remainingKeys) {
        return syllables
      }
    }
    return nil
  }

  /// 拼音栏末环音节回退 (2026-12-26 324346462):
  /// exact 证据/段表/高亮硬转全落空时, 按音节表
  /// (t9ToPinyinMapping) DP 切剩余数字码显音节,
  /// 拼音栏永不裸显数字段。切分取舍: 前排候选注
  /// 释同位音节证据优先 (首候选读音同源), 其次
  /// 音节数少 (全拼长词), 再首音节码长、音节表
  /// 序。含已锁字母段时字母段原样保留、数字尾整
  /// 串切 (锁定读音不覆盖)。简拼段 (6459 ni'k'z:
  /// 段 5/9 是声母简拼, 整串无全音节切分) DP 落
  /// 空后逐段转: 完整音节段取证据读音, 简拼段取
  /// 同位候选注释音节的同长前缀 (5->k/9->z, 与
  /// displaySegments 转换口径一致)。剩余无合法
  /// 切分 (如 7777)、简拼段无候选证据定声母、或
  /// 单键无候选证据时返回 nil, 调用方保留数字
  /// 段——无证据造读音比显数字更假, 这是唯一例
  /// 外。只供顶部显示, 不进段表/
  /// 分区口径 (displaySegments 数字段类比较兜底
  /// 不变)。
  static func phoneticFallbackSyllables(
    remainingKeys: String, segments: [String],
    candidates: [CandidateSuggestion]
  ) -> [String]? {
    // 证据表: 前 10 个汉字候选注释同位音节权重
    // (名次越前权重越大), DP 按位取证。
    var evidence: [[String: Int]] = []
    var hanSeen = 0
    for candidate in candidates
    where (candidate.index >= 0 || candidate.index == -4)
      && hasHanCandidateText(candidate.text)
      && !isEmojiOrSymbolCandidate(candidate.text) {
      hanSeen += 1
      if hanSeen > 10 { break }
      let weight = 11 - hanSeen
      for (position, syllable) in
        normalizedAnnotationSyllables(candidate.subtitle)
        .enumerated() {
        while evidence.count <= position {
          evidence.append([:])
        }
        evidence[position][syllable] = max(
          evidence[position][syllable] ?? 0, weight)
      }
    }
    func evidenceScore(
      _ syllable: String, at position: Int
    ) -> Int {
      guard position < evidence.count else { return 0 }
      return evidence[position][syllable] ?? 0
    }
    // 简拼逐段转 (6459 段表 64/5/9): 完整音节段
    // 取证据/表序读音, 简拼段 (单码或打字中途前
    // 缀 842->tia) 取同位证据音节同长前缀; 简拼
    // 段无证据定声母整串放弃, 不猜 j/k/l。
    func segmentWiseConversion() -> [String]? {
      guard segments.contains(where: isDigitSegment),
            segments.allSatisfy({
              isDigitSegment($0) || isLetterSegment($0)
            })
      else { return nil }
      var result: [String] = []
      for (position, segment) in segments.enumerated() {
        if isLetterSegment(segment) {
          result.append(segment)
          continue
        }
        let readings = (t9ToPinyinMapping[segment] ?? [])
          .filter {
            $0.count >= 2
              && $0.allSatisfy { $0 >= "a" && $0 <= "z" }
          }
        // 同分取表序首项 (32 -> da 先于 fa)。
        if let best = readings.enumerated().max(by: {
          let scoreA = evidenceScore($0.element, at: position)
          let scoreB = evidenceScore($1.element, at: position)
          return scoreA != scoreB
            ? scoreA < scoreB : $0.offset > $1.offset
        })?.element {
          result.append(best)
          continue
        }
        guard position < evidence.count,
              let best = evidence[position]
                .filter({
                  t9DigitCode($0.key).hasPrefix(segment)
                    && $0.key.count >= segment.count
                })
                .max(by: { $0.value < $1.value })
        else { return nil }
        result.append(String(best.key.prefix(segment.count)))
      }
      return result
    }
    // 纯数字剩余: 整串 DP (引擎段界 3/24346/462
    // 与音节界无关, 不按段切); 简拼串 DP 无全切
    // 分时逐段转 (6459 -> ni'k'z)。
    if remainingKeys.count >= 2,
       remainingKeys.allSatisfy({ $0 >= "2" && $0 <= "9" }) {
      return digitSyllableSegmentation(
        remainingKeys, evidence: evidenceScore)
        ?? segmentWiseConversion()
    }
    // 含已锁字母: 锁定段取段表前导字母段, 剩余
    // 数字尾整串 DP (引擎段界 xian/26/94/32/262/2
    // 与音节界 an/zhe/ban/ba 无关, 逐段切必碎;
    // 94262694322622 逐段锁中途旧口径显数字段)。
    let lockedSegments = Array(
      segments.prefix(while: isLetterSegment))
    let lockedLetters = lockedSegments.joined()
    if !lockedSegments.isEmpty,
       remainingKeys.hasPrefix(lockedLetters) {
      let digitTail = String(
        remainingKeys.dropFirst(lockedLetters.count))
      if digitTail.count >= 2,
         digitTail.allSatisfy({ $0 >= "2" && $0 <= "9" }),
         let syllables = digitSyllableSegmentation(
           digitTail, evidence: { syllable, offset in
             evidenceScore(
               syllable, at: lockedSegments.count + offset)
           }) {
        return lockedSegments + syllables
      }
      // 数字尾含简拼段 DP 落空: 逐段转兜底。
      return segmentWiseConversion()
    }
    return segmentWiseConversion()
  }

  /// 数字码音节 DP: 全串切成音节表内音节 (码长
  /// 2-6, 单码仅 a/e/o 合法单音节且须与他音节
  /// 拼串), 无全切分返回 nil。评分元组逐项比:
  /// 证据分高 > 音节数少 > 首音节码长 > 表序和
  /// 小。状态 (位置, 已切音节数) 供同位证据取证,
  /// 剩余 <=40 码量级零成本级。
  static func digitSyllableSegmentation(
    _ digits: String,
    evidence: (String, Int) -> Int
  ) -> [String]? {
    let chars = Array(digits)
    let count = chars.count
    guard count >= 2 else { return nil }
    struct Scored {
      var score: Int
      var syllables: [String]
      var firstCodeLength: Int
      var orderSum: Int
    }
    func better(_ a: Scored, than b: Scored) -> Bool {
      if a.score != b.score { return a.score > b.score }
      if a.syllables.count != b.syllables.count {
        return a.syllables.count < b.syllables.count
      }
      if a.firstCodeLength != b.firstCodeLength {
        return a.firstCodeLength > b.firstCodeLength
      }
      return a.orderSum < b.orderSum
    }
    // best[position][syllableCount] = 前缀最优切分
    var best: [[Int: Scored]] = Array(
      repeating: [:], count: count + 1)
    best[0][0] = Scored(
      score: 0, syllables: [], firstCodeLength: 0,
      orderSum: 0)
    for position in 0..<count {
      for (syllableCount, current) in best[position] {
        for codeLength in 1...6
        where position + codeLength <= count {
          let code = String(
            chars[position..<(position + codeLength)])
          guard let readings = t9ToPinyinMapping[code]
          else { continue }
          for (order, reading) in readings.enumerated()
          where reading.allSatisfy({ $0 >= "a" && $0 <= "z" })
            && (reading.count >= 2
              || ["a", "e", "o"].contains(reading)) {
            // 单码音节只许拼串中出现, 整串单音节
            // (剩余 1 码) 已在入口排除; 2 码剩余切
            // a+a 类双单音节证据为零时不如显数字。
            if codeLength == 1, count == 2 { continue }
            let next = Scored(
              score: current.score
                + evidence(reading, syllableCount),
              syllables: current.syllables + [reading],
              firstCodeLength: syllableCount == 0
                ? codeLength : current.firstCodeLength,
              orderSum: current.orderSum + order)
            let end = position + codeLength
            if let existing = best[end][syllableCount + 1],
               !better(next, than: existing) {
              continue
            }
            best[end][syllableCount + 1] = next
          }
        }
      }
    }
    if let full = best[count].values.max(by: {
      better($1, than: $0)
    }) {
      return full.syllables
    }
    // 275: 尾段未打完 (986'5462'68'9 截图顶部裸数字
    // 一秒后才变拼音): 全切分不存在时取最长前缀切分
    // + 尾码证据音节前缀, 永不整串退回数字。尾码无
    // 证据时取该键首字母 (wxyz->w) 占位读音段。
    for prefixCount in stride(
      from: count - 1, through: max(2, count - 3), by: -1) {
      guard let prefix = best[prefixCount].values.max(by: {
        better($1, than: $0)
      }), !prefix.syllables.isEmpty else { continue }
      let tail = String(chars[prefixCount..<count])
      let position = prefix.syllables.count
      // 证据音节与尾码对齐取同长前缀; 无证据取尾码
      // 逐键首字母拼段 (仅显示, 不参与候选)。
      var tailSegment = ""
      // evidence 闭包只给分, 无法枚举; 用映射表找
      // 码以 tail 为前缀的音节取最短者前缀。
      var bestTail: String?
      for (code, readings) in t9ToPinyinMapping
      where code.hasPrefix(tail) {
        for reading in readings
        where reading.allSatisfy({ $0 >= "a" && $0 <= "z" })
          && reading.count >= tail.count {
          if bestTail == nil
            || evidence(reading, position)
              > evidence(bestTail!, position) {
            bestTail = reading
          }
        }
      }
      if let bestTail {
        tailSegment = String(bestTail.prefix(tail.count))
      } else {
        let firstLetter: [Character: Character] = [
          "2": "a", "3": "d", "4": "g", "5": "j",
          "6": "m", "7": "p", "8": "t", "9": "w",
        ]
        tailSegment = String(tail.map { firstLetter[$0] ?? $0 })
      }
      return prefix.syllables + [tailSegment]
    }
    return nil
  }

  /// 整音节影子缓存失效: 提交/分段学习改变引擎
  /// 候选序后调用, 防旧序压住学习提升。279A 前缀
  /// 段缓存同失效点 (学习后前缀词序可变)。
  func invalidateFullParseShadowCache() {
    fullParseShadowCacheLock.lock()
    fullParseShadowCache.removeAll()
    fullParseShadowNegativeCache.removeAll()
    fullParseShadowCacheLock.unlock()
    partialPrefixShadowCacheLock.lock()
    partialPrefixShadowCache.removeAll()
    partialPrefixShadowCacheLock.unlock()
  }

  /// 279A 前缀段候选池缓存读写 (后台引擎队列段
  /// 调用, 锁保护同 fullParse)。池为核验后全集
  /// (含空池负缓存), 组装过滤/截取在调用方按
  /// 当前 seen/tail 做, 与现查等价。封顶 256
  /// 整清 (同 tolerance 缓存口径)。
  func partialPrefixPool(
    _ key: String
  ) -> [(text: String, subtitle: String?,
         engineIndex: Int)]? {
    partialPrefixShadowCacheLock.lock()
    defer { partialPrefixShadowCacheLock.unlock() }
    return partialPrefixShadowCache[key]
  }

  func storePartialPrefixPool(
    _ key: String,
    _ pool: [(text: String, subtitle: String?,
              engineIndex: Int)]
  ) {
    partialPrefixShadowCacheLock.lock()
    if partialPrefixShadowCache.count >= 256 {
      partialPrefixShadowCache.removeAll()
    }
    partialPrefixShadowCache[key] = pool
    partialPrefixShadowCacheLock.unlock()
  }

  /// 影子首段读法 (音节 + 吃码长): 边栏前 3 替代
  /// 读法口径——首 3 码完整音节在前、首 2 码完整
  /// 音节随后 (38426526: dui/du/fu; 9439426726:
  /// xie/zhe/xi; 3242464426: dai/da/fa), 锁 span
  /// 码长随读法 (fu/da 吃 2 码, dui/dai 吃 3 码)。
  /// 首音节全拼 4-6 码层 (2026-12-26 942628986
  /// 先不做 xian'bu'zuo): 剩余首 4-6 码本身是完整
  /// 音节码时, 该层读法必须入列——旧口径只查首
  /// 3/2 码, xian 永不生成, xia 读法把第 4 码 6
  /// 碎成 o 拼出 xia'o'bu'zuo exact 领衔, intended
  /// 缺席。同类 chuang'bu'hao (24826428426) 碎成
  /// chu'a'ni'bu'gan、sheng'de'ba 碎成 shen'he'fa'b。
  /// 长层读法按证据序至多查 3 个, 再保底首 3 码/
  /// 首 2 码各 1 个替代切分 (xia 碎裂路与 xi'an
  /// 边界路都可达), 总读法至多 5, deadline 门同旧
  /// (前两读法保底必查, 其余超时弃)。前排已有
  /// exact 全覆盖但其首音节码长短于长层时 (碎裂
  /// exact 领衔或 zi'cong'you 压 zhao'ni'you 类
  /// 边界替代), 只查长层补生成, 不重复查短层;
  /// 前排 exact 首音节已吃满长层码长则不查。
  /// 读法序先按边栏序, 再用表内 exact 前缀词证据
  /// 调整主读法: 某读法有 exact 前缀词候选 (注释
  /// 码是剩余码真前缀、字数 >=2) 在表内靠前, 该
  /// 切分在引擎原始序里证据更强 (9439426726 这招
  /// zhe'zhao raw31 在写照 xie'zhao raw32 前 ->
  /// zhe 为主读法; 5483393684 旧的 jiu'de 在留的
  /// liu'de 前 -> jiu 为主读法)。无证据读法保持
  /// 边栏序排后。触发: 剩余纯数字 >=6 码、段数
  /// >=3、preedit 首段吃码 <=3; 前排已有 exact
  /// 全覆盖候选时不查 (默认切分已 exact 领衔,
  /// 3242464426 带饼干/每次更新/我打字零影子成本,
  /// 替代切分靠边栏锁定, 不为它每键多查 3 次)。
  /// 剩余含字母 = 用户已锁定, 不触发不覆盖选择。
  static func fullParseShadowReadings(
    preedit: String, remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> [(syllable: String, codeLength: Int)]? {
    guard remainingKeys.count >= 6,
          remainingKeys.allSatisfy({ $0 >= "2" && $0 <= "9" }),
          !candidates.isEmpty
    else { return nil }
    let frontExact = defaultFullParseSyllables(
      remainingKeys: remainingKeys,
      candidates: candidates)
    // 首音节全拼长层: 首 6/5/4 码中取最长完整音节
    // 码层 (尾至少留 2 码一个简拼音节)。只取最长
    // 层: 次长层是长层的碎裂/截断路, 由短层保底
    // 名额代表, 不逐层全查拖延迟。
    var longReadings: [(syllable: String, codeLength: Int)] = []
    var longCodeLength = 0
    for codeLength in [6, 5, 4]
    where remainingKeys.count - codeLength >= 2 {
      let code = String(remainingKeys.prefix(codeLength))
      let syllables = (t9ToPinyinMapping[code] ?? []).filter {
        $0.count >= 2 && $0.allSatisfy({ $0.isLowercase })
      }
      if !syllables.isEmpty {
        longCodeLength = codeLength
        longReadings = syllables.map { ($0, codeLength) }
        break
      }
    }
    // 前排 exact 已领衔且首音节吃满长层 (或无长层):
    // 默认切分成立, 不查影子。前排 exact 首音节短
    // 于长层时仍查长层补生成 (见函数头注)。
    if let frontExact {
      guard longCodeLength >= 4,
            let firstSyllable = frontExact.first,
            t9DigitCode(firstSyllable).count < longCodeLength
      else { return nil }
    }
    var shortPool: [(syllable: String, codeLength: Int)] = []
    for codeLength in [3, 2] {
      let code = String(remainingKeys.prefix(codeLength))
      for syllable in (t9ToPinyinMapping[code] ?? [])
      where syllable.count >= 2
        && syllable.allSatisfy({ $0.isLowercase })
        && !shortPool.contains(where: { $0.syllable == syllable }) {
        shortPool.append((syllable, codeLength))
      }
    }
    let readings = Array(shortPool.prefix(3))
    guard !readings.isEmpty || !longReadings.isEmpty
    else { return nil }
    // 首段简拼判定认 preedit 原始段 (63 63 32... 首
    // 段 2 码): displaySegments 会拿深位证据候选注
    // 释把段表转成整音节 (men'de'bian'hua), 但该证
    // 据候选随后被布局/抓取深度丢掉, 显示又退回简
    // 拼 (们的变化 me'me'da'hao'hua 实测)——用转换
    // 后段表判触发会被它骗过。preedit 无空格整串时
    // 原始段只剩一段, 才退回转换段表。
    let rawSegments = remainingPreeditSegments(
      preedit.lowercased()).segments
    let segments = rawSegments.count >= 2
      ? rawSegments
      : displaySegments(
          preedit: preedit, candidates: candidates).segments
    guard segments.count >= 3, let first = segments.first
    else { return nil }
    let firstCodeLength = isDigitSegment(first)
      ? first.count : t9DigitCode(first).count
    // preedit 首段已吃满长层码长 = 引擎已在长层边界
    // 切分, 长层读法靠引擎原始序即可达, 不查影子;
    // 首段短于长层 (942628986 preedit 9 426...、
    // chuang 类 24 8264...) 才需要影子锁长层生成。
    guard firstCodeLength <= 3
            || (longCodeLength >= 4
                && firstCodeLength < longCodeLength)
    else { return nil }
    // exact 前缀词证据序: 读法 -> 表内首个 exact
    // 前缀词候选位置 (无证据 = 大数保边栏序)。
    func evidenceRank(_ syllable: String) -> Int {
      for (offset, candidate) in candidates.enumerated()
      where candidate.index >= 0
        && candidate.text.count >= 2
        && hasHanCandidateText(candidate.text) {
        let annotation = normalizedAnnotationSyllables(
          candidate.subtitle)
        guard annotation.first == syllable,
              annotation.count == candidate.text.count
        else { continue }
        let code = annotation.map { t9DigitCode($0) }.joined()
        // 前缀词证据须留至少一个音节码长的尾 (>=2):
        // 只留 1 码的候选 (942628986 小步舞 xiao'bu'wu
        // 码长 8/9、找不足/占不足同) 是末音节简拼的
        // 竞争整句解析, 不是该读法的前缀词证据; 旧
        // 口径认它会把 xiao/zhao/zhan 证据排在 xian
        // (先不 leaves 3) 前, 长层名额被饿死。
        if code.count + 2 <= remainingKeys.count,
           remainingKeys.hasPrefix(code) {
          return offset
        }
      }
      return Int.max
    }
    // 前缀截断读法 (du 之于 dui、xi 之于 xie、da
    // 之于 dai) 是同一首段的短读, 替代切分价值低
    // 于异首音节读法 (fu 之于 dui): 无证据时排后,
    // 保底名额先给异切分 (38426526 fu 须在 du 前,
    // 否则组合素材读法被 deadline 饿死)。
    func isPrefixTruncation(_ syllable: String) -> Bool {
      (longReadings + shortPool).contains {
        $0.syllable.count > syllable.count
          && $0.syllable.hasPrefix(syllable)
      }
    }
    func orderedByEvidence(
      _ pool: [(syllable: String, codeLength: Int)]
    ) -> [(syllable: String, codeLength: Int)] {
      pool.enumerated().sorted {
        let rankA = evidenceRank($0.element.syllable)
        let rankB = evidenceRank($1.element.syllable)
        if rankA != rankB { return rankA < rankB }
        let truncA = isPrefixTruncation($0.element.syllable)
        let truncB = isPrefixTruncation($1.element.syllable)
        if truncA != truncB { return !truncA }
        return $0.offset < $1.offset
      }.map { $0.element }
    }
    guard longCodeLength >= 4 else {
      return orderedByEvidence(readings)
    }
    // 长层至多 3 个 (证据序; 9426 层 xian/xiao/zhan/
    // zhao 四读法, 证据修正摘掉 xiao/zhan 的假证据
    // 后四读法均无表内真证据 (先不 raw56 在抓取深
    // 度外), 保音节表序 xian 首位, zhao 被名额截
    // 断——其 exact 找不做类替代靠边栏锁定可达)。
    let longOrdered = Array(
      orderedByEvidence(longReadings).prefix(3))
    if frontExact != nil {
      return longOrdered
    }
    // 短层保底: 首 3 码层与首 2 码层各取证据序首个
    // (碎裂路 xia 与边界路 xi 都保留可达), 不让长
    // 层把替代切分整类饿死。
    let shortOrdered = orderedByEvidence(shortPool)
    var shortPicks: [(syllable: String, codeLength: Int)] = []
    for codeLength in [3, 2] {
      if let pick = shortOrdered.first(where: {
        $0.codeLength == codeLength
      }) {
        shortPicks.append(pick)
      }
    }
    return longOrdered + shortPicks
  }

  /// 默认切分影子查询 (后台快照段/同步抓取共用,
  /// 调用方保证独占引擎): 边栏前 3 读法逐个锁首
  /// 段查一次, 只收注释码拼串与剩余全等、首音节
  /// 为该读法的 exact 全覆盖候选。配额: 主读法
  /// (证据序首位) 至多 3 个领衔 (5483393684 酒/
  /// 就/旧的问题保前三), 其余读法各保底 1 个
  /// (9439426726 zhe 主读法后 xie 仍进前列, 不被
  /// 主读法填满封顶饿死——旧总封顶 3 是这显然
  /// 缺席根因), 总数封顶 5。尾段组合至多再补 1
  /// 个 (见下), 总封顶 6。270 审计B 删后台总
  /// deadline 100ms: 旧门第三读法超时弃且截断
  /// 结果不入缓存, 同串 settled 表随负载在"有/
  /// 无第三读法候选"间跳变, 展开冻结还可能定格
  /// 截断版。读法至多 3 个固定量, 全查终点确定;
  /// 按键积压仍整批让行 (truncated 不入缓存)。
  /// 单读法 fetch minCount == count。尾段组合
  /// (2026-12-26 38426526 符号栏组合缺席): 它是
  /// 组合词唯一生成路且只有一次有界查询, 展开
  /// 预取捕获与影子争引擎队列把三读法耗时尾部
  /// 推过 100ms 时 (harness 实测缺席样本 151ms,
  /// 正常 56-96ms), 旧门把组合整条截掉、截断
  /// 结果又入缓存, 符号栏永久缺席; 素材证据已
  /// 成立 (已代表尾读法 >=2) 就必查。deadline
  /// 截断的影子 (第三读法未查) 不入正/负缓存,
  /// 下一版快照重试, 不拿截断结果冒充完整。
  /// 有按键积压时调用方整批跳过影子, 延迟只影响
  /// 停手后的 settled 快照。
  /// 点选复用 -4 回放: 换成锁定输入串按文字核对
  /// 选引擎下标, 尾巴为空。查完恢复原输入, 恢复
  /// 失败整批作废不合并 (宁可维持原表)。
  /// 282 首波稀疏同步补位计划 (纯判定, 可单测):
  /// 281 idle 影子使连打 waves=1, 但首波 exact
  /// 池 (32) 经准入/分区后只剩 1/3/7/1/4 个,
  /// intended (符号栏/先不做/旧的问题) 全在
  /// -4 替代切分影子里, 停手 150/280ms 后才
  /// 可见。加深 exact 抓取救不回: 池内多为同码
  /// 异读/前缀, intended 不在引擎默认切分菜单
  /// 前列。本计划只在首波无高质量全覆盖候选时
  /// 触发 (高质量判据复用冻结例外同层:
  /// commonSentenceQualityKey 非 junk + 注释码
  /// 与剩余全等 + 2-3 字须 A 档整词 (同码异读
  /// 非 A 不算高质量, 与 candidateClassBucket
  /// class3 分档同口径; 快照段表是数字段,
  /// bucket 对数字段恒判异读尾不能用) + 只认
  /// 池前 10 (深位 exact 不算首波已可见);
  /// 长句首选已是真词全覆盖时恒不触发, 正常
  /// 打字零新增成本), 且整音节读法存在 (剩余
  /// 纯数字 >=6 码, 锁段/短组字不触发)。补位
  /// 只查证据序前 2 读法 + 至多 1 次尾段组合
  /// (符号栏 fu 读法居第二, 只查首读法 dui 救
  /// 不回组合素材; 先不做 xian/旧的问题 jiu
  /// 居首), 子查询封顶 3/键, 随首波快照发布
  /// 不建第二波; 剩余读法仍由 idle 单波补全。
  /// 智能纠错 (-3) 不进首波补位: 天气怎么样
  /// 正确变体在 DP 变体表第 7 位 (idx6/24),
  /// 同步查到它需 >=7 次变体子查询, 超出首波
  /// 有界预算, 该类保留 idle 到达 (rank2)。
  struct FirstWaveFillPlan {
    let readingLimit: Int
    let totalReadings: Int
    var isPartial: Bool { totalReadings > readingLimit }
  }

  static func firstWaveFillPlan(
    preedit: String, remainingKeys: String,
    candidates: [CandidateSuggestion],
    tierOf: (String) -> DictTier = {
      DictTierStore.shared.tier(of: $0)
    },
    highFreqOf: (String) -> Bool = {
      DictTierStore.shared.isHighFreq($0)
    }
  ) -> FirstWaveFillPlan? {
    // 剩余 6 码多为组字中途 (三音节全拼通常
    // >=7 码), 不为中途状态付子查询; 锚点
    // 完整码 8-10 码不受影响。
    guard remainingKeys.count >= 7,
          let readings = fullParseShadowReadings(
      preedit: preedit, remainingKeys: remainingKeys,
      candidates: candidates)
    else { return nil }
    var highMemo: [String: Bool] = [:]
    var tierMemo: [String: DictTier] = [:]
    let hasHighQualityFullCoverage = candidates.prefix(10)
      .contains { candidate in
      guard candidate.index >= 0,
            candidate.text.count >= 2,
            hasHanCandidateText(candidate.text),
            !isEmojiOrSymbolCandidate(candidate.text),
            candidate.text.count >= 4
              || tierOf(candidate.text) == .a
      else { return false }
      let annotation = normalizedAnnotationSyllables(
        candidate.subtitle)
      guard annotation.count == candidate.text.count,
            annotation.map({ t9DigitCode($0) }).joined()
              == remainingKeys
      else { return false }
      return commonSentenceQualityKey(
        candidate, tierOf: tierOf, highFreqOf: highFreqOf,
        highMemo: &highMemo, tierMemo: &tierMemo) == [0]
    }
    guard !hasHighQualityFullCoverage else { return nil }
    return FirstWaveFillPlan(
      readingLimit: 2, totalReadings: readings.count)
  }

  func captureFullParseShadow(
    preedit: String, fullKeys: String, remainingKeys: String,
    candidates: [CandidateSuggestion],
    generation: Int? = nil,
    readingLimit: Int = Int.max
  ) -> PartialWordShadow? {
    lastFullParseShadowQueryCount = 0
    guard !Self.shouldSkipBackgroundShadowReplay(
      preedit: preedit, fullKeys: fullKeys,
      remainingKeys: remainingKeys)
    else { return nil }
    fullParseShadowCacheLock.lock()
    let cached = fullParseShadowCache[fullKeys]
    let negative = fullParseShadowNegativeCache.contains(fullKeys)
    fullParseShadowCacheLock.unlock()
    if let cached { return cached }
    if negative { return nil }
    guard let allReadings = Self.fullParseShadowReadings(
      preedit: preedit, remainingKeys: remainingKeys,
      candidates: candidates)
    else {
      // 锁段组合 (2026-12-27 259 verdict3): 剩余含字母
      // = 用户已锁段, 整音节影子不触发是对的 (不覆盖
      // 选择), 但尾段组合词 (符号栏类: 不在词典、尾字
      // 被同音剪枝) 的唯一生成路也随之消失——越往
      // intended 锁越选不到。锁段只补组合生成, 不查
      // 替代读法, 不覆盖用户锁定。
      return captureLockedCompositionShadow(
        preedit: preedit, fullKeys: fullKeys,
        remainingKeys: remainingKeys, candidates: candidates)
    }
    // 282 首波补位 readingLimit=2: 只查证据序前
    // 2 读法, 尾段组合素材在已查读法内成立照查
    // (符号栏 fu 居第二); 部分结果不入正/负
    // 缓存冒充完整影子, idle 单波按全读法补全
    // 并靠合并去重不重复候选。truncated 只认
    // 抢占/预算 (组合随之停), readingLimited
    // 只挡缓存。
    let readings = Array(allReadings.prefix(readingLimit))
    let readingLimited = allReadings.count > readings.count
    let start = ProcessInfo.processInfo.systemUptime
    func elapsedMs() -> Double {
      (ProcessInfo.processInfo.systemUptime - start) * 1000
    }
    var replaceMs = 0.0
    var fetchMs = 0.0
    var restoreMs = 0.0
    let committedKeys = String(
      fullKeys.dropLast(remainingKeys.count))
    var selections: [UUID: PartialWordSelection] = [:]
    var seenTexts = Set(candidates.map { $0.text })
    // 锁首段走边栏点选同款 lockInputSpan (只重译剩
    // 余段, 已选前缀保留); 整串 replaceInput 两次整
    // 句重译是候选滞后大头 (harness 实测 replace 占
    // 影子耗时八成), 只作锁定 API 不可用时回退。恢
    // 复同理区间换回首段数字, 核对不符再整串恢复。
    func replaceWholeInput(_ input: String) -> Bool {
      if Rime.shared.replaceInput(input) { return true }
      let current = Rime.shared.getInputKeys()
      return Rime.shared.replaceInputKeys(
        input, startPos: 0, count: current.count)
    }
    // 单读法查询: 锁首段 -> 抓取 -> 恢复。恢复失败
    // 返回 nil 整批作废; 锁定失败返回空表跳过该读法。
    func queryReading(
      _ syllable: String, codeLength: Int
    ) -> [CandidateSuggestion]? {
      let shadowRemaining = syllable
        + String(remainingKeys.dropFirst(codeLength))
      let shadowFullInput = committedKeys + shadowRemaining
      let replaceStart = ProcessInfo.processInfo.systemUptime
      let locked = Rime.shared.lockInputSpan(
        syllable, startPos: committedKeys.count,
        count: codeLength)
      guard locked || replaceWholeInput(shadowFullInput)
      else { return [] }
      lastFullParseShadowQueryCount += 1
      replaceMs += (ProcessInfo.processInfo.systemUptime
        - replaceStart) * 1000
      let fetchStart = ProcessInfo.processInfo.systemUptime
      let raw = candidateListLimit(
        index: 0, highlightIndex: -1, count: 8,
        deadlineMs: 0, minCount: 8, trackFetchEnd: false)
      fetchMs += (ProcessInfo.processInfo.systemUptime
        - fetchStart) * 1000
      let restoreStart = ProcessInfo.processInfo.systemUptime
      var current = Rime.shared.getInputKeys()
      if locked, current == shadowFullInput {
        _ = Rime.shared.replaceInputSpan(
          String(remainingKeys.prefix(codeLength)),
          startPos: committedKeys.count,
          count: syllable.count)
        current = Rime.shared.getInputKeys()
      }
      if current != fullKeys, !replaceWholeInput(fullKeys) {
        Logger.statistics.error("fullparse shadow: failed to restore input \"\(fullKeys)\" after shadow query.")
        return nil
      }
      restoreMs += (ProcessInfo.processInfo.systemUptime
        - restoreStart) * 1000
      return raw
    }
    // 逐读法收集 exact 候选 (暂不截断, 配额组装时定)。
    var perReading: [[CandidateSuggestion]] = []
    // 尾段组合素材: 首个满足条件的读法 fetch 里
    // exact 前缀词 + 未被 exact 全覆盖代表的尾段
    // 读法 (38426526 fu 读法: 符号 fu'hao exact
    // 前缀、尾段 526 读法 kan/kao 已被符号看/考
    // 代表、lan 未代表 -> 组合符号+栏。符号栏不
    // 在词典且 lan 同音字被 max_homophones 剪出
    // 词图, 锁 fu/hao/lan 深抓 48 仍无, 组合是
    // 唯一生成路)。至多组合 1 个、至多多查 1 次。
    var composition: (
      prefixText: String, prefixSyllables: [String],
      tailReading: String, tailDigits: String,
      reading: String,
      prefixRank: Int, representedCount: Int)? = nil
    var truncated = false
    for (readingIndex, reading) in readings.enumerated() {
      // 270 卡顿+审计B+gate: 每读法查前让行积压
      // 按键 (truncated 不入缓存, 下一版快照重试);
      // 100ms 读法截止已删 (读法至多 3 个固定量全
      // 查, settled 表不随负载在有/无第三读法间跳)。
      // 276: 点选/锁拼音 urgent 同样让行 (旧检查点只
      // 认新键/重输, urgent 点选排在整批影子后)。
      // truncated 不入缓存且合并段认 urgent 不发布,
      // 半批结果永不进表。
      if enginePipeline.hasNewerKeyWork
        || enginePipeline.hasUrgentSelection
        || enginePipeline.hasUrgentClear
        // 280 P0-1 单波预算: 首读法保底查完 (锚点
        // 整句生成路), 后续读法吃扩展额度, 耗尽
        // 停算标 truncated 不入缓存, 展开/预取补。
        || (readingIndex > 0
          && !enginePipeline.consumeShadowUnit())
        || (generation != nil
          && enginePipeline.currentFullParseGeneration
            != generation) {
        truncated = true
        break
      }
      guard let raw = queryReading(
        reading.syllable, codeLength: reading.codeLength)
      else { return nil }
      // 270 审计B: raw.count < 8 不是截断——抓取
      // minCount == count == 8, 截止只在抓满后生效,
      // 返回更少 = 引擎候选耗尽, 是确定性结果。旧
      // 实现误标 fetchTruncated 使结果永不入正/负
      // 缓存, 每版快照重查三读法 (卡顿)。现
      // fetchTruncated 恒 false, 只保留按键让行的
      // truncated 不入缓存口径。
      let shadowFullInput = committedKeys + reading.syllable
        + String(remainingKeys.dropFirst(reading.codeLength))
      var hits: [CandidateSuggestion] = []
      var representedTailReadings = Set<String>()
      var prefixWord: (text: String, syllables: [String],
                       tailDigits: String, rank: Int)? = nil
      var exactHitInfos: [(text: String, annotation: [String],
                           rank: Int)] = []
      for (rawOffset, candidate) in raw.enumerated() {
        guard candidate.text.count >= 2,
              Self.hasHanCandidateText(candidate.text)
        else { continue }
        let annotation = Self.normalizedAnnotationSyllables(
          candidate.subtitle)
        guard annotation.count == candidate.text.count,
              annotation.first == reading.syllable
        else { continue }
        let code = annotation.map {
          Self.t9DigitCode($0)
        }.joined()
        if code == remainingKeys {
          if let last = annotation.last {
            representedTailReadings.insert(last)
          }
          exactHitInfos.append(
            (candidate.text, annotation, rawOffset))
          guard !seenTexts.contains(candidate.text)
          else { continue }
          seenTexts.insert(candidate.text)
          let suggestion = CandidateSuggestion(
            index: -4, label: "", text: candidate.text,
            title: candidate.text, isAutocomplete: false,
            subtitle: candidate.subtitle)
          selections[suggestion.id] = PartialWordSelection(
            prefixFullInput: shadowFullInput,
            engineIndex: candidate.index, tailKeys: "")
          hits.append(suggestion)
        } else if prefixWord == nil,
                  code.count < remainingKeys.count,
                  remainingKeys.hasPrefix(code),
                  code.count * 2 >= remainingKeys.count {
          // exact 前缀词吃掉至少一半剩余码, 尾段只剩
          // 一个音节段时才作组合素材 (防任意拼凑)。
          let tail = String(
            remainingKeys.dropFirst(code.count))
          if (2...4).contains(tail.count),
             t9ToPinyinMapping[tail] != nil {
            prefixWord = (
              candidate.text, annotation, tail, rawOffset)
          }
        }
      }
      perReading.append(hits)
      // 组合素材两路: fetch 内 exact 前缀词本身, 或
      // exact hits 共享同一前缀词+两种尾读法 (符号看/
      // 符号考 -> 前缀符号, 尾读法 kan/kao 已代表,
      // lan 未代表; 前缀词本身常在 fetch 深度外,
      // 符号 raw22 > fetch8)。跨读法比素材位置,
      // 只组合最强一个, 防弱读法抢名额拼垃圾词。
      var materials: [(text: String, syllables: [String],
                       tailDigits: String, rank: Int,
                       represented: Set<String>)] = []
      if let prefixWord {
        materials.append((
          prefixWord.text, prefixWord.syllables,
          prefixWord.tailDigits, prefixWord.rank,
          representedTailReadings))
      }
      var groups: [String: (text: String,
                            syllables: [String],
                            rank: Int,
                            represented: Set<String>)] = [:]
      for info in exactHitInfos
      where info.text.count >= 3
        && info.annotation.count == info.text.count {
        let prefixText = String(info.text.dropLast())
        let prefixSyllables = Array(info.annotation.dropLast())
        let key = prefixText + "|"
          + prefixSyllables.joined(separator: " ")
        var group = groups[key] ?? (
          prefixText, prefixSyllables, info.rank, [])
        group.rank = min(group.rank, info.rank)
        if let last = info.annotation.last {
          group.represented.insert(last)
        }
        groups[key] = group
      }
      for group in groups.values
      where group.represented.count >= 2 {
        let prefixCode = group.syllables.map {
          Self.t9DigitCode($0)
        }.joined()
        guard prefixCode.count < remainingKeys.count,
              remainingKeys.hasPrefix(prefixCode),
              prefixCode.count * 2 >= remainingKeys.count
        else { continue }
        let tail = String(
          remainingKeys.dropFirst(prefixCode.count))
        guard (2...4).contains(tail.count),
              t9ToPinyinMapping[tail] != nil else { continue }
        materials.append((
          group.text, group.syllables, tail, group.rank,
          group.represented))
      }
      // 素材强度: 已代表尾读法越多, 前缀词与尾段
      // 组合证据越强 (符号 kan/kao/lao 三代表胜都好
      // kan/lao 两代表, 缺的 lan 正是被剪掉的读法);
      // 同强度比素材位置。
      for material in materials.sorted(by: {
        if $0.represented.count != $1.represented.count {
          return $0.represented.count > $1.represented.count
        }
        return $0.rank < $1.rank
      }) {
        guard composition == nil
                || material.represented.count
                     > composition!.representedCount
                || (material.represented.count
                      == composition!.representedCount
                    && material.rank < composition!.prefixRank)
        else { continue }
        let tailReadings = (t9ToPinyinMapping[
          material.tailDigits] ?? []).filter {
          $0.count >= 2
            && $0.allSatisfy { $0.isLowercase }
        }
        if tailReadings.count <= 4,
           material.represented.count >= 2,
           let tailReading = tailReadings.first(where: {
             !material.represented.contains($0)
           }) {
          composition = (
            material.text, material.syllables,
            tailReading, material.tailDigits,
            reading.syllable, material.rank,
            material.represented.count)
          break
        }
      }
    }
    // 配额组装: 主读法至多 3, 其余读法各保底 1,
    // 总封顶 5; 主读法不足 3 时余位按读法序补。
    // 长层路径 (首音节 4-6 码全拼) 改按音节数组装:
    // 每读法保底 1 个, 余位按 (音节数, 读法序, 命
    // 中序) 补至封顶 6, 终序同键——全拼长词音节
    // 数少于碎裂拼串 (xian'bu'zuo 3 < xia'o'bu'zuo
    // 4), 与 displaySegments 音节数少者优先同口径,
    // 碎裂 exact 不许靠读法序压全拼 exact; 同音节
    // 数保读法序 (证据序主读法领衔, 显示切分与首
    // 候选读音同源)。
    var result: [CandidateSuggestion] = []
    if readings.contains(where: { $0.codeLength >= 4 }) {
      typealias TaggedHit = (
        hit: CandidateSuggestion, reading: Int,
        order: Int, syllables: Int)
      var tagged: [TaggedHit] = []
      for (readingIndex, hits) in perReading.enumerated() {
        for (hitIndex, hit) in hits.enumerated() {
          let annotationCount = Self
            .normalizedAnnotationSyllables(hit.subtitle).count
          tagged.append((
            hit, readingIndex, hitIndex,
            annotationCount > 0 ? annotationCount : hit.text.count))
        }
      }
      func hitOrder(_ a: TaggedHit, _ b: TaggedHit) -> Bool {
        (a.syllables, a.reading, a.order)
          < (b.syllables, b.reading, b.order)
      }
      var chosen: [TaggedHit] = []
      for readingIndex in perReading.indices {
        if let first = tagged.first(where: {
          $0.reading == readingIndex
        }) {
          chosen.append(first)
        }
      }
      for item in tagged.sorted(by: hitOrder)
      where chosen.count < 6
        && !chosen.contains(where: { $0.hit.id == item.hit.id }) {
        chosen.append(item)
      }
      result = chosen.sorted(by: hitOrder).map { $0.hit }
    } else {
      if let primary = perReading.first {
        result += primary.prefix(3)
      }
      for hits in perReading.dropFirst() {
        if let first = hits.first { result.append(first) }
      }
      // 282 首波补位不补满配额: 全读法组装是
      // 主读法3+其余各1, 补位只查2读法时补满
      // 到5会把全量配额本会排除的次位命中
      // (符号看) 提前进首波并压组合词, idle
      // 冻结再定格临时序 (符号栏 rank3 vs
      // 281 rank1)。补位保持主3+次1, 剩余
      // 名额留 idle 全读法补齐。
      if result.count < 5, !readingLimited {
        for hits in perReading.dropFirst() {
          for hit in hits.dropFirst()
          where result.count < 5
            && !result.contains(where: { $0.id == hit.id }) {
            result.append(hit)
          }
        }
      }
      result = Array(result.prefix(5))
    }
    // 尾段组合: 锁尾段读法查其首选单字, 与 exact
    // 前缀词拼成 exact 全覆盖候选。回放输入为全
    // 锁定音节串, 引擎菜单无此组合词时点选走直
    // 上屏显示文字 (resolveSelectGate 既有路径),
    // 显示什么上屏什么。素材成立必查, 不吃
    // deadline (理由见函数头注)。
    if let composition, !truncated,
       !enginePipeline.hasNewerKeyWork,
       !enginePipeline.hasUrgentSelection,
       !enginePipeline.hasUrgentClear,
       generation == nil
         || enginePipeline.currentFullParseGeneration
           == generation {
      // 区间替换剩余段查尾段读法 (整串替换会丢已选
      // 前缀区间的段锁), 恢复同理区间换回。
      let replaceStart = ProcessInfo.processInfo.systemUptime
      let spanReplaced = Rime.shared.replaceInputKeys(
        composition.tailReading,
        startPos: committedKeys.count,
        count: remainingKeys.count)
      if spanReplaced
           || replaceWholeInput(
             committedKeys + composition.tailReading) {
        lastFullParseShadowQueryCount += 1
        replaceMs += (ProcessInfo.processInfo.systemUptime
          - replaceStart) * 1000
        let fetchStart = ProcessInfo.processInfo.systemUptime
        let raw = candidateListLimit(
          index: 0, highlightIndex: -1, count: 24,
          deadlineMs: 0, minCount: 24, trackFetchEnd: false)
        fetchMs += (ProcessInfo.processInfo.systemUptime
          - fetchStart) * 1000
        let restoreStart = ProcessInfo.processInfo.systemUptime
        var restored = false
        if spanReplaced {
          _ = Rime.shared.replaceInputKeys(
            remainingKeys, startPos: committedKeys.count,
            count: composition.tailReading.count)
          restored = Rime.shared.getInputKeys() == fullKeys
        }
        if !restored {
          restored = replaceWholeInput(fullKeys)
        }
        restoreMs += (ProcessInfo.processInfo.systemUptime
          - restoreStart) * 1000
        guard restored else {
          Logger.statistics.error("fullparse shadow: failed to restore input \"\(fullKeys)\" after composition query.")
          return nil
        }
        // 279 检查点加密: 组合尾字抓取+恢复期间已
        // 有新键/点选时停在加工前 (学习日志扫描+
        // 排序), 标 truncated 不入正/负缓存, 已抓
        // exact 段照常返回由发布守卫裁决。
        if enginePipeline.shouldPreemptShadow {
          truncated = true
        } else {
        // 尾字按学习记忆计数选 (与显示层学习加权同
        // 口径: lan 原始菜单蓝居首, 种子/学习里栏
        // count2 显示居首, 组合须拼符号栏不是符号蓝);
        // 无记忆时保持引擎原始序。
        let tailCodes = Set([
          composition.tailDigits, composition.tailReading,
        ].map { UserDefaults.canonicalCandidateCode($0) })
        var learnedCounts: [String: Int] = [:]
        for entry in LearnedWordJournal.load()
        where entry.word.count == 1
          && tailCodes.contains(
            UserDefaults.canonicalCandidateCode(entry.code)) {
          learnedCounts[entry.word] = max(
            learnedCounts[entry.word] ?? 0, entry.count)
        }
        let tailChar = raw.enumerated()
          .filter {
            $0.element.text.count == 1
              && Self.hasHanCandidateText($0.element.text)
              && Self.normalizedAnnotationSyllables(
                   $0.element.subtitle)
                   .contains(composition.tailReading)
          }
          .sorted {
            let countA = learnedCounts[$0.element.text] ?? 0
            let countB = learnedCounts[$1.element.text] ?? 0
            return countA != countB
              ? countA > countB : $0.offset < $1.offset
          }
          .first?.element
        if let tailChar {
          let text = composition.prefixText + tailChar.text
          if !seenTexts.contains(text) {
            seenTexts.insert(text)
            let syllables = composition.prefixSyllables
              + [composition.tailReading]
            let suggestion = CandidateSuggestion(
              index: -4, label: "", text: text,
              title: text, isAutocomplete: false,
              subtitle: syllables.joined(separator: " "))
            selections[suggestion.id] = PartialWordSelection(
              prefixFullInput: committedKeys
                + syllables.joined(),
              engineIndex: -1, tailKeys: "")
            result.append(suggestion)
          }
        }
        }
      }
    }
    fullParseShadowCacheLock.lock()
    if fullParseShadowCache.count
      + fullParseShadowNegativeCache.count >= 128 {
      fullParseShadowCache.removeAll()
      fullParseShadowNegativeCache.removeAll()
    }
    if result.isEmpty, !truncated, !readingLimited {
      fullParseShadowNegativeCache.insert(fullKeys)
    }
    fullParseShadowCacheLock.unlock()
    guard !result.isEmpty else { return nil }
    Logger.statistics.info("fullparse shadow: remaining=\(remainingKeys) readings=\(readings.map { $0.syllable }) hits=\(result.map { $0.text }) ms=\(elapsedMs()) replaceMs=\(replaceMs) fetchMs=\(fetchMs) restoreMs=\(restoreMs)")
    let shadow = PartialWordShadow(
      candidates: result, selections: selections,
      prefixKeys: remainingKeys, keepWholeFirst: false)
    if !truncated, !readingLimited {
      fullParseShadowCacheLock.lock()
      fullParseShadowCache[fullKeys] = shadow
      fullParseShadowCacheLock.unlock()
    }
    return shadow
  }


  /// 锁定段数: remainingKeys 前导字母与段表前 k 段
  /// 拼串全等时 k 为已锁段数 (fu426526 段表
  /// fu'hao'kan -> 1; fuhao526 -> 2; fuhaolan -> 3)。
  /// 对不上 (简拼锁/段表异切) 返回 0, 不猜。
  static func lockedSegmentCount(
    segments: [String], remainingKeys: String
  ) -> Int {
    let letters = String(remainingKeys.prefix {
      $0 >= "a" && $0 <= "z"
    })
    guard !letters.isEmpty else { return 0 }
    var joined = ""
    for (index, segment) in segments.enumerated() {
      guard isLetterSegment(segment) else { return 0 }
      joined += segment
      if joined == letters { return index + 1 }
      if joined.count > letters.count { return 0 }
    }
    return 0
  }

  /// 锁段尾段组合: 当前表 exact 候选按 (前缀词, 前缀
  /// 音节) 分组, 已代表尾读法 >=2 而尾码还有未代表
  /// 读法时组合前缀+未代表尾读法首选字 (锁 fu /
  /// fu'hao: 符号看/考代表 kan/kao, lan 未代表 ->
  /// 符号栏); 全锁定时尾读法已定, 组合前缀+该读法
  /// 学习首选字 (锁 fu'hao'lan: 符号兰/蓝/懒同组,
  /// 栏学习 count 居首 -> 符号栏), 已在表内则不补。
  /// 只补 1 个、只查 1 次尾字, 与未锁组合同口径;
  /// 失败不入负缓存 (表深/时序变化后可重试)。
  func captureLockedCompositionShadow(
    preedit: String, fullKeys: String, remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> PartialWordShadow? {
    let segments = Self.displaySegments(
      preedit: preedit, candidates: candidates).segments
    let lockedCount = Self.lockedSegmentCount(
      segments: segments, remainingKeys: remainingKeys)
    guard lockedCount >= 1, segments.count >= 3,
          !candidates.isEmpty
    else { return nil }
    let digitTail = String(remainingKeys.drop {
      $0 >= "a" && $0 <= "z"
    })
    guard digitTail.allSatisfy({ $0 >= "2" && $0 <= "9" })
    else { return nil }
    let normalizedCode = segments.prefix(lockedCount)
      .map { Self.t9DigitCode($0) }.joined() + digitTail
    struct Group {
      var prefixText: String
      var prefixSyllables: [String]
      var represented: Set<String> = []
      var members: Int = 0
      var rank: Int
    }
    var groups: [String: Group] = [:]
    for (offset, candidate) in candidates.enumerated() {
      guard candidate.text.count >= 3,
            Self.hasHanCandidateText(candidate.text)
      else { continue }
      let annotation = Self.normalizedAnnotationSyllables(
        candidate.subtitle)
      guard annotation.count == candidate.text.count,
            annotation.prefix(lockedCount)
              .elementsEqual(segments.prefix(lockedCount)),
            annotation.map({ Self.t9DigitCode($0) })
              .joined() == normalizedCode,
            let tail = annotation.last
      else { continue }
      let prefixText = String(candidate.text.dropLast())
      let prefixSyllables = Array(annotation.dropLast())
      let key = prefixText + "|"
        + prefixSyllables.joined(separator: " ")
      var group = groups[key] ?? Group(
        prefixText: prefixText,
        prefixSyllables: prefixSyllables, rank: offset)
      group.represented.insert(tail)
      group.members += 1
      group.rank = min(group.rank, offset)
      groups[key] = group
    }
    // 素材强度同未锁组合: 代表读法多者先, 同强比位置;
    // 全锁定代表恒 1, 改比同组员数 (同前缀同读法
    // 多字在表 = 前缀词证据强)。
    let ordered = groups.values.sorted {
      let strengthA = digitTail.isEmpty
        ? $0.members : $0.represented.count
      let strengthB = digitTail.isEmpty
        ? $1.members : $1.represented.count
      return strengthA != strengthB
        ? strengthA > strengthB : $0.rank < $1.rank
    }
    let committedKeys = String(
      fullKeys.dropLast(remainingKeys.count))
    for group in ordered {
      let prefixCode = group.prefixSyllables.map {
        Self.t9DigitCode($0)
      }.joined()
      guard normalizedCode.hasPrefix(prefixCode),
            prefixCode.count * 2 >= normalizedCode.count
      else { continue }
      let tailDigits = String(
        normalizedCode.dropFirst(prefixCode.count))
      guard (2...4).contains(tailDigits.count)
      else { continue }
      let tailReading: String
      if digitTail.isEmpty {
        guard group.members >= 2,
              let lockedTail = segments.last,
              group.represented == [lockedTail]
        else { continue }
        tailReading = lockedTail
      } else {
        guard group.represented.count >= 2 else { continue }
        let tailReadings = (t9ToPinyinMapping[tailDigits]
          ?? []).filter {
            $0.count >= 2 && $0.allSatisfy { $0.isLowercase }
          }
        guard tailReadings.count <= 4,
              let unrepresented = tailReadings.first(where: {
                !group.represented.contains($0)
              })
        else { continue }
        tailReading = unrepresented
      }
      // 尾字查询同未锁组合: 区间替换剩余段查尾读法,
      // 查完恢复原输入, 恢复失败整批作废。
      func replaceWholeInput(_ input: String) -> Bool {
        if Rime.shared.replaceInput(input) { return true }
        let current = Rime.shared.getInputKeys()
        return Rime.shared.replaceInputKeys(
          input, startPos: 0, count: current.count)
      }
      // 276: 尾字查询前让行新键/点选/重输 (单次查询
      // 块, 不入负缓存, 停顿/展开补齐重试)。
      if enginePipeline.hasNewerKeyWork
        || enginePipeline.hasUrgentSelection
        || enginePipeline.hasUrgentClear {
        return nil
      }
      let spanReplaced = Rime.shared.replaceInputKeys(
        tailReading, startPos: committedKeys.count,
        count: remainingKeys.count)
      guard spanReplaced
              || replaceWholeInput(
                committedKeys + tailReading)
      else { continue }
      let raw = candidateListLimit(
        index: 0, highlightIndex: -1, count: 24,
        deadlineMs: 0, minCount: 24, trackFetchEnd: false)
      var restored = false
      if spanReplaced {
        _ = Rime.shared.replaceInputKeys(
          remainingKeys, startPos: committedKeys.count,
          count: tailReading.count)
        restored = Rime.shared.getInputKeys() == fullKeys
      }
      if !restored {
        restored = replaceWholeInput(fullKeys)
      }
      guard restored else {
        Logger.statistics.error("locked composition: failed to restore input \"\(fullKeys)\" after tail query.")
        return nil
      }
      // 279 检查点加密: 尾字抓取+恢复期间已有新
      // 键/点选时停在学习日志扫描前, 整批作废不
      // 入缓存 (同让行口径, 停顿/展开重试)。
      guard !enginePipeline.shouldPreemptShadow else {
        return nil
      }
      let tailCodes = Set([tailDigits, tailReading].map {
        UserDefaults.canonicalCandidateCode($0)
      })
      var learnedCounts: [String: Int] = [:]
      for entry in LearnedWordJournal.load()
      where entry.word.count == 1
        && tailCodes.contains(
          UserDefaults.canonicalCandidateCode(entry.code)) {
        learnedCounts[entry.word] = max(
          learnedCounts[entry.word] ?? 0, entry.count)
      }
      let tailChar = raw.enumerated()
        .filter {
          $0.element.text.count == 1
            && Self.hasHanCandidateText($0.element.text)
            && Self.normalizedAnnotationSyllables(
                 $0.element.subtitle)
                 .contains(tailReading)
        }
        .sorted {
          let countA = learnedCounts[$0.element.text] ?? 0
          let countB = learnedCounts[$1.element.text] ?? 0
          return countA != countB
            ? countA > countB : $0.offset < $1.offset
        }
        .first?.element
      guard let tailChar else { continue }
      let text = group.prefixText + tailChar.text
      guard !candidates.contains(where: { $0.text == text })
      else { continue }
      let syllables = group.prefixSyllables + [tailReading]
      let suggestion = CandidateSuggestion(
        index: -4, label: "", text: text, title: text,
        isAutocomplete: false,
        subtitle: syllables.joined(separator: " "))
      let shadow = PartialWordShadow(
        candidates: [suggestion],
        selections: [suggestion.id: PartialWordSelection(
          prefixFullInput: committedKeys
            + syllables.joined(),
          engineIndex: -1, tailKeys: "")],
        prefixKeys: remainingKeys, keepWholeFirst: false)
      fullParseShadowCacheLock.lock()
      if fullParseShadowCache.count
        + fullParseShadowNegativeCache.count >= 128 {
        fullParseShadowCache.removeAll()
        fullParseShadowNegativeCache.removeAll()
      }
      fullParseShadowCache[fullKeys] = shadow
      fullParseShadowCacheLock.unlock()
      return shadow
    }
    return nil
  }

  /// 主线程合并整音节影子候选进 exact 表: 登记 -4
  /// 回放, 过滤 permanent 忘记, 与 exact 重名时影
  /// 子版占位 (点选走锁定输入串, 选什么出什么)。
  /// 排序不在此定: 终局分区按 class0/class1 分,
  /// 微信布局整句组认 isDefaultFullSyllableCandidate。
  @MainActor
  func applyFullParseShadow(
    _ shadow: PartialWordShadow,
    into exact: [CandidateSuggestion], fullKeys: String
  ) -> [CandidateSuggestion] {
    // exact 豁免: 整音节影子候选读音 exact 全覆盖剩余
    // 码 (shadow.prefixKeys), 异码抑制不摘 (与首屏同
    // 口径); stored 码等于 exact 码的真忘记照常摘。
    let visible = shadow.candidates.filter {
      !isPermanentlySuppressed(
        candidate: $0, codes: [fullKeys],
        targetCode: shadow.prefixKeys)
    }
    guard !visible.isEmpty else { return exact }
    for candidate in visible {
      if let selection = shadow.selections[candidate.id] {
        partialWordSelections[candidate.id] = selection
      }
    }
    let shadowTexts = Set(visible.map { $0.text })
    var merged = exact.filter { !shadowTexts.contains($0.text) }
    for candidate in visible {
      // 组合候选 (回放 engineIndex=-1) 插到同前缀组
      // 末位之后, 不 append 到全部 exact 之后: 锁满
      // fu'hao'lan 时符号兰/蓝/懒居前三, 符号栏
      // append 落 rank11 (展开第二排尾), 同组后
      // rank4 才是可达前列; 未锁符号看组后 rank6
      // 与原 append 同位。替代读法 exact 影子
      // (engineIndex>=0) 保原 append 序不动。
      let isComposition = shadow.selections[candidate.id]?
        .engineIndex == -1
      if isComposition, candidate.text.count >= 3,
         let groupEnd = merged.lastIndex(where: {
           $0.text.count == candidate.text.count
             && $0.text.dropLast() == candidate.text.dropLast()
         }) {
        merged.insert(candidate, at: groupEnd + 1)
      } else {
        merged.append(candidate)
      }
    }
    return merged
  }

  /// 统一候选分类 (见上)。nil = 特殊项 (常用语 -1 /
  /// emoji 联想 -2 / emoji 符号候选), 由终局分区按
  /// 各自规则安置, 不参与类序。
  /// fullSyllableDefault: 剩余 3 位码整音节默认切分
  /// (见 defaultFullSyllable); 用户边栏锁定简拼段时
  /// 调用方传 false, 不覆盖其选择。
  static func candidateClass(
    _ candidate: CandidateSuggestion, segments: [String],
    fullSyllableDefault: Bool = true,
    remainingKeys: String? = nil
  ) -> Int? {
    if candidate.index == -1 || candidate.index == -2
      || isEmojiOrSymbolCandidate(candidate.text) {
      return nil
    }
    if isNonHanAdmissionTail(candidate.text) { return 4 }
    // 容错变体候选: 对变体码精确、对当前切分不对齐,
    // 沉到精确/前缀之后、准入尾之前。
    if candidate.index == -3 { return 3 }
    guard hasHanCandidateText(candidate.text) else {
      return 3
    }
    // 生僻单字/部首部件 (kan'bu'dao 的凵): 多段组字里
    // 单字只是前缀, 非一级常用字再降一档到异读档,
    // 不许靠注释对齐首段 (kan) 压全覆盖看不到; 与
    // 非汉字准入尾同口径沉底不删。单段输入不适用
    // (精确单字另有前三规则, 生僻靠准入门类内沉)。
    if candidate.text.count == 1, segments.count >= 2,
       let only = candidate.text.first,
       gb2312Level(only) != 1 {
      return 3
    }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    if syllables.isEmpty {
      if isUnannotatedParticleAbbreviation(
        candidate, segments: segments) {
        return 1
      }
      // 数字段无注释尾助词补全: 字数吃满段数、尾字
      // 助词、末数字段是助词读音码的真前缀 (视频里
      // 的 shi'pin'jie'd 数字段末段 "3" < de 码 "33")。
      if segments.count >= 2,
         candidate.text.count == segments.count,
         let last = candidate.text.last,
         let reading = tailParticleReadings[last],
         let lastSegment = segments.last,
         isDigitSegment(lastSegment) {
        let readingCode = t9DigitCode(reading)
        if lastSegment != readingCode,
           readingCode.hasPrefix(lastSegment) {
          return 1
        }
      }
      return 2
    }
    // 默认整音节切分精确单字 class0: 剩余总码 3 位
    // 且注释是完整音节 (946 心 xin 对切分 zh'm、
    // 943 这 zhe 对 z'ge), 压过简拼对齐词这么/这个
    // (class1) 与学习加权——终局分区在学习层之后,
    // 学习词不许借简拼切分占默认首位。用户边栏锁
    // 定简拼段时调用方关掉 (fullSyllableDefault
    // false), 这么/这个恢复简拼对齐领衔。
    if fullSyllableDefault,
       isDefaultFullSyllableCandidate(
         candidate, segments: segments) {
      return 0
    }
    // exact 全覆盖 class0 (B 层): 注释音节码拼串与
    // 剩余总码全等且音节数 == 字数, 不限首音节码
    // 长、不看段表怎么切——符号 fu'hao 对段表
    // d'tian 旧判 class3 沉 25-35 名, 带饼干/这显
    // 然同理。段表只决定同档内序。用户边栏锁定
    // (fullSyllableDefault false) 时不越其选择,
    // 异读 exact 照旧按段表判 class3。
    if fullSyllableDefault,
       candidate.text.count >= 2,
       isExactFullCoverageCandidate(
         candidate, segments: segments) {
      return 0
    }
    // 锁段 exact 全覆盖 class0 (2026-12-27 符号栏锁
    // fu/fu'hao 后段表 fu'hao'kan, 注释 fu'hao'lan
    // 逐段比对末段不对齐判 class3 沉底): 注释前 k
    // 音节与用户锁定段全等、注释码拼串与剩余规范码
    // (锁定段码+数字尾) 全等即 exact, 尾读法是用户
    // 未锁数字段的合法读法, 不因段表默认切分沉底。
    // 锁定段本身异读不豁免 (不覆盖用户选择)。
    if let remainingKeys, candidate.text.count >= 2 {
      let lockedCount = lockedSegmentCount(
        segments: segments, remainingKeys: remainingKeys)
      if lockedCount >= 1,
         syllables.count == candidate.text.count,
         syllables.prefix(lockedCount)
           .elementsEqual(segments.prefix(lockedCount)) {
        let digitTail = String(remainingKeys.drop {
          $0 >= "a" && $0 <= "z"
        })
        let normalizedCode = segments.prefix(lockedCount)
          .map { t9DigitCode($0) }.joined() + digitTail
        if syllables.map({ t9DigitCode($0) }).joined()
             == normalizedCode {
          return 0
        }
      }
    }
    // 尾段未打全补全 class1 (2026-12-27 259 verdict:
    // zhao'pi 照片): 注释音节数吃满段数、每段数字码
    // 是对应音节码前缀、且至少一段未打满——按数字码
    // 判简拼对齐, 不按段表字母读法判异读。旧口径段
    // 表读 qi 时 pian/sheng 补全与 qi 字母不对齐沉
    // class3, qing/qian 补全却因字母前缀进 class1,
    // 同类补全待遇只取决于段表恰好选了哪个读法。
    // 码拼串全等 (同码异读) 不在此列, 仍走原判。
    if segments.count >= 2,
       syllables.count == segments.count,
       candidate.text.count == segments.count {
      let segmentCodes = segments.map {
        isDigitSegment($0) ? $0 : t9DigitCode($0)
      }
      let codes = syllables.map { t9DigitCode($0) }
      if codes.joined() != segmentCodes.joined(),
         zip(segmentCodes, codes).allSatisfy({
           $1.hasPrefix($0)
         }) {
        return 1
      }
    }
    // 数字段兜底类比较 (displaySegments 转不出字母
    // 段时, 如无高亮/无精确候选注释): 注释音节 T9
    // 码与输入数字比——逐段对齐全等 class0、逐段
    // 简拼对齐 class1、码拼串全等 class0、音节边界
    // 前缀 (前缀词吃满整段 / 补全词在音节边界处
    // 吃满输入) class2、其余不对齐 class3 (是啊
    // shi'a 码 7442 切在 shi'bu 段中间)。混合段
    // (部分已转字母) 同理逐段验, 任一段不对齐即
    // class3, 不许数字段整表 no-op。
    if segments.contains(where: isDigitSegment) {
      // 单字多读音注释 (着 zhao zhe 对数字段 943):
      // 任一读音码与段全等/以段为前缀即对齐。
      if candidate.text.count == 1, syllables.count > 1,
         segments.count == 1, let segment = segments.first,
         isDigitSegment(segment) {
        let codes = syllables.map { t9DigitCode($0) }
        if codes.contains(segment) { return 0 }
        return codes.contains { $0.hasPrefix(segment) }
          ? 1 : 3
      }
      if syllables.count == segments.count {
        var allExact = true
        var aligned = true
        for (segment, syllable) in zip(segments, syllables) {
          if isLetterSegment(segment) {
            if syllable == segment { continue }
            if syllable.hasPrefix(segment) {
              allExact = false
            } else {
              aligned = false
            }
          } else if isDigitSegment(segment) {
            let code = t9DigitCode(syllable)
            if code == segment { continue }
            if code.hasPrefix(segment) {
              allExact = false
            } else {
              aligned = false
            }
          } else {
            aligned = false
          }
        }
        if aligned { return allExact ? 0 : 1 }
        // 段不对齐但码拼串全等是同码异读: 有字母段
        // 已锁定读法时沉 class3; 纯数字段无读法可
        // 锁, 码全等即唯一证据按 class0 (见下)。
        if segments.contains(where: isLetterSegment) {
          return 3
        }
      }
      guard segments.allSatisfy(isDigitSegment) else {
        return 3
      }
      let inputDigits = segments.joined()
      let codes = syllables.map { t9DigitCode($0) }
      let code = codes.joined()
      if code == inputDigits { return 0 }
      // 整串声母简拼 (23 的吃的/别的同键): 每位数字
      // 是对应音节码首位即简拼对齐 class1, 同键异母
      // 靠表序/高亮转换分, 不在此误杀。
      if syllables.count == inputDigits.count,
         syllables.count >= 2,
         zip(inputDigits, codes).allSatisfy({
           $1.first == $0
         }) {
        return 1
      }
      // 音节边界前缀: 候选码是输入真前缀且停在输入
      // 段边界上 (我打 9632 停在 96|32|94 的第二
      // 边界), 或输入是候选码真前缀且停在候选音节
      // 边界上 (补全词我们 96636 对输入 96)。
      var segmentBoundaries = Set<Int>()
      var boundaryAcc = 0
      for segment in segments {
        boundaryAcc += segment.count
        segmentBoundaries.insert(boundaryAcc)
      }
      if code.count < inputDigits.count,
         inputDigits.hasPrefix(code),
         segmentBoundaries.contains(code.count) {
        return 2
      }
      var syllableBoundaries = Set<Int>()
      boundaryAcc = 0
      for syllableCode in codes {
        boundaryAcc += syllableCode.count
        syllableBoundaries.insert(boundaryAcc)
      }
      if inputDigits.count < code.count,
         code.hasPrefix(inputDigits),
         syllableBoundaries.contains(inputDigits.count) {
        return 2
      }
      return 3
    }
    // 单字多读音注释 (着 zhao zhe): 任一读音对齐即算。
    if candidate.text.count == 1, syllables.count > 1,
       let first = segments.first {
      if segments.count == 1 {
        if syllables.contains(first) { return 0 }
        return syllables.contains { $0.hasPrefix(first) }
          ? 1 : 3
      }
      return syllables.contains {
        $0 == first || $0.hasPrefix(first)
      } ? 2 : 3
    }
    // 纯简拼输入 (c'd): 每段都是单字母声母, 候选音节
    // 声母须逐段对齐 (吃的 chi'de 对齐; 别的 bie'de
    // 首段 b≠c、吃饭 chi'fan 尾段 f≠d 不对齐)。不对齐
    // 沉绝对尾 class5 (展开尾仍可达), 不许只因同码
    // 占主条前排; 全拼输入的异读仍是 class3 不受影响。
    if segments.count >= 2,
       segments.allSatisfy({ $0.count == 1 }),
       syllables.count == segments.count,
       zip(segments, syllables).contains(where: {
         $1.first.map { String($0) } != $0
       }) {
      return 5
    }
    let paired = min(syllables.count, segments.count)
    for i in 0..<paired {
      let syllable = syllables[i], segment = segments[i]
      if syllable != segment, !syllable.hasPrefix(segment) {
        return 3
      }
    }
    if syllables.count == segments.count {
      return syllables == segments ? 0 : 1
    }
    // 精确/简拼前缀词或补全词 (的都/妈妈): class2。
    return 2
  }

  /// 尾助词类内领衔: 只在同类 (class0/1) 内排前,
  /// 永不越类。条件收紧 (审计 2): 末段须是声母简拼
  /// 对上助词 (视频里的 d->的), 或本身就是精确助词
  /// 词 (少吧 shao'ba class0); 前段异读靠"恰好一段
  /// 不对齐"混进来的 (注释 shi'pin'li'de 对
  /// shi'pin'jie'd) 是 class3, 不在此列。
  static func isTailParticleLead(
    _ candidate: CandidateSuggestion, segments: [String],
    candidateClass: Int?
  ) -> Bool {
    guard segments.count >= 2,
          candidateClass == 0 || candidateClass == 1,
          let last = candidate.text.last,
          let reading = tailParticleReadings[last],
          let lastSegment = segments.last
    else { return false }
    // 数字末段 (转不出字母段时): 助词读音码与末段
    // 全等 (class0 少吧 22|22) 或以末段为真前缀
    // (class1 视频里的末段 3) 同样类内领衔。
    if isDigitSegment(lastSegment) {
      let readingCode = t9DigitCode(reading)
      return candidateClass == 0
        ? readingCode == lastSegment
        : readingCode != lastSegment
          && readingCode.hasPrefix(lastSegment)
    }
    guard lastSegment.first == reading.first else {
      return false
    }
    if candidateClass == 0 { return true }
    if lastSegment != reading,
       reading.hasPrefix(lastSegment) {
      return true
    }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard let lastSyllable = syllables.last else {
      return isUnannotatedParticleAbbreviation(
        candidate, segments: segments)
    }
    return lastSyllable != lastSegment
      && lastSyllable.hasPrefix(lastSegment)
  }

  /// 未核验全长句 (无注释、字数吃满/超过段数、引擎
  /// 原生项): 窄分区里排在已核验词组+单字之后封顶,
  /// 不许一排组字垃圾句占展开前部。影子短词 (-4) 是
  /// 前缀查询来源核验过的, 不算未核验。
  static func isUnverifiedFullLength(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    candidate.index >= 0
      && hasHanCandidateText(candidate.text)
      && candidate.text.count >= segments.count
      && normalizedAnnotationSyllables(candidate.subtitle)
        .isEmpty
      && !isUnannotatedParticleAbbreviation(
        candidate, segments: segments)
  }

  /// 覆盖长度 (2026-12-25 build-230 真机 mei'ci'geng'xin
  /// 每次压每次更新): 同类内覆盖更多段者先。每次更新
  /// 注释可能只标前段 (mei ci) 或无注释/影子来源, 与
  /// 精确前缀每次同落 class2, 旧子序只认 index>=0 的
  /// 无注释全长, 其余同类保原序 -> 学习/引擎序把短
  /// 前缀钉首位且触发判定看不见倒置。覆盖按候选字数
  /// 封顶段数计 (注释音节多于段数是补全词, 不多算);
  /// 非汉字准入尾恒 0, 类内保原序不靠长度抢位。
  static func candidateCoverageLength(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Int {
    guard hasHanCandidateText(candidate.text) else { return 0 }
    // 整音节全覆盖字数少于简拼段数 (men'de'chao'hua
    // 4 字对 me'me'da'hao'hua 5 段) 但吃满全部输入
    // 码, 覆盖按全段计; 按字数计会被简拼逐段全等
    // 5 字句以长覆盖压过, 默认口径与首选不一致。
    if isDefaultFullSyllableCandidate(
      candidate, segments: segments)
      || isExactFullCoverageCandidate(
        candidate, segments: segments) {
      return segments.count
    }
    return min(candidate.text.count, segments.count)
  }

  /// 类内门 (生僻/准入/分级) 共用桶径: 与终局分区
  /// 一致——单段窄桶保既有组内序 (bu 精确单字前三),
  /// >=2 段所有模式完整类序, 不再有窄模式豁免口。
  /// 同码异读全长: 注释音节数吃满段数且音节 T9 码
  /// 拼串与段码拼串全等 (身子 shen'zi 对切分 shen'zh
  /// 码同为 743694)。切分读音取自高亮候选, 同码异读
  /// 不是垃圾: 排精确之后、简拼池之前, 不许被一池
  /// 简拼对齐词沉到 44 位 (build-245 评测 len2 Top5
  /// .527 vs 原始 .773, 1286 例被显示管线排差)。
  /// 没逼格 mei'bi'ge 对 mei'ci'geng'xin 码不等,
  /// 不在此列照沉。
  static func isSameCodeFullLength(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    // 末段单字母简拼 (shi'pin'jie'd) 不算: 尾助词
    // 补全 class1 领衔, 同码食品里的不许抢。
    guard segments.count >= 2,
          segments.allSatisfy({ $0.count >= 2 }),
          syllables.count == segments.count,
          candidate.text.count == segments.count
    else { return false }
    let candidateCode = syllables.map { t9DigitCode($0) }
      .joined()
    let segmentCode = segments.map {
      isDigitSegment($0) ? $0 : t9DigitCode($0)
    }.joined()
    return !candidateCode.isEmpty
      && candidateCode == segmentCode
  }

  /// 码全覆盖 (262 上下文晋升判据): 注释音节数与字数
  /// 都吃满段数、音节 T9 码拼串与段码全等, 含单段
  /// (ping 之于默认段 qing、候选词吧 hou'xuan'ci'ba
  /// 之于 hou'yuan'ai'ba)。九键下默认切分只是同码读法
  /// 之一, 码全覆盖候选与段表对齐 exact 吃的是同一串
  /// 数字; 强上下文只准在这类候选与 exact 之间重排,
  /// 前缀 (class2)/简拼 (class1) 永不越 exact 全覆盖。
  static func isCodeFullCoverage(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard !segments.isEmpty,
          syllables.count == segments.count,
          candidate.text.count == segments.count
    else { return false }
    let candidateCode = syllables.map { t9DigitCode($0) }
      .joined()
    let segmentCode = segments.map {
      isDigitSegment($0) ? $0 : t9DigitCode($0)
    }.joined()
    return !candidateCode.isEmpty
      && candidateCode == segmentCode
  }

  /// 同码替代读法: 注释音节与段表逐段不等, 但音节码
  /// 拼串与段码全等 (捧走 peng'zou 之于 peng'you;
  /// 艺博馆 yi'bo'guan 之于 zhao'huan 切分, 音节数
  /// 可多于段数)。未锁定时这类候选走 exact 全覆盖判
  /// class0, 锁定时判 class3; 两条路都是同码异读, S2
  /// 同口径分档。段表含数字段时读法未定, 不判替代
  /// (分级门处理)。
  static func isSameCodeAlternateReading(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    guard segments.count >= 2,
          segments.allSatisfy({ isLetterSegment($0) })
    else { return false }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard syllables.count == candidate.text.count,
          syllables != segments else { return false }
    let candidateCode = syllables.map { t9DigitCode($0) }
      .joined()
    let segmentCode = segments.map { t9DigitCode($0) }
      .joined()
    return !candidateCode.isEmpty
      && candidateCode == segmentCode
  }

  /// tierOf/exemptWords 供同码异读分档 (候选质量第一批
  /// S2): 同码异读全长只留 A 档 (或学过/置顶豁免) 在
  /// 前排桶 (协议/身子/江西类常用真词, 保 build-245
  /// 修复); 非 A 的 2-3 字异读 (low/C/D) 进容错尾桶4
  /// (class2 前缀之后、准入尾之前), 相对沉底不删除,
  /// 好词不足时尾头部自然可达。>=4 字整句不判常用度
  /// (很多短句类替代切分整句不在词典不等于烂词)。
  /// tier 表未加载/A 表缺失时 tierOf fail-open 全 A,
  /// 行为与旧版一致。
  static func candidateClassBucket(
    _ candidate: CandidateSuggestion, segments: [String],
    exemptWords: Set<String> = [],
    tierOf: (String) -> DictTier = {
      DictTierStore.shared.tier(of: $0)
    }
  ) -> Int {
    guard let cls = candidateClass(candidate, segments: segments)
    else { return 2 }
    // 单段: 精确单字独立首桶保前三 (build-245 评测
    // len1 显示 Top1 .235 vs 原始 .386, da 的代表/
    // 答案 class2 压大 class0; 丢首位 40 例全是单段)。
    // >=2 段所有模式类序生效 (build-236 垃圾后院:
    // 窄模式把 class0/1/2 混桶是覆盖倒挂的豁免口)。
    if segments.count < 2 {
      // 275 数字覆盖桶 (code-audit P0-1): 单段短码
      // (<=6 位) 按 exact0 > B 尾段补全1 > B 切分
      // 补全2 > C 部分覆盖3 > D 异读4 分桶, 与终局
      // 分区同口径; 旧单段桶把 967 我是/哟同放桶2,
      // 准入/分级
      // 门类内保序不纠偏。字母单段转九键码判 (wo
      // -> 96), 长码不判保旧窄桶。
      if let segment = segments.first,
         isDigitSegment(segment) || isLetterSegment(segment) {
        let totalDigits = isDigitSegment(segment)
          ? segment : t9DigitCode(segment)
        if (2...6).contains(totalDigits.count),
           let tier = digitCoverageTier(
             candidate, totalDigits: totalDigits),
           tier >= 1 || isSegmentAlignedExact(
             candidate, segment: segment) {
          return tier
        }
      }
      if cls == 0, candidate.text.count == 1 { return 0 }
      switch cls {
      case 0, 1, 2: return 1
      case 3: return 2
      default: return 3
      }
    }
    switch cls {
    case 0:
      // 未锁定同码替代读法 class0: 非 A 2-3 字异读进
      // 容错尾, 不靠 exact 全覆盖占前排 (捧走)。
      if (2...3).contains(candidate.text.count),
         isSameCodeAlternateReading(
           candidate, segments: segments),
         !exemptWords.contains(candidate.text),
         tierOf(candidate.text) != .a {
        return 4
      }
      return 0
    case 3:
      guard isSameCodeFullLength(
        candidate, segments: segments) else { return 4 }
      if candidate.text.count >= 4 { return 1 }
      return exemptWords.contains(candidate.text)
        || tierOf(candidate.text) == .a ? 1 : 4
    case 1: return 2
    case 2: return 3
    default: return 5
    }
  }

  /// 展开单字封顶 (候选质量第一批 S3): 短组字 (2-4 段)
  /// 展开表单字至多 12 个、GB2312 非一级单字至多 4 个,
  /// 超限摘除深位单字 (展开续抓深页单字整段填尾)。
  /// 精确单字 (class0) 前 3 优先保留, 其次豁免单字、
  /// 一级单字, 非一级最后; 保留项相对序不变。单段
  /// 输入不封顶 (精确单字是主候选, 找字靠展开深页);
  /// 长组字布局已有单字封顶 12, 不在此重复。
  static func capExpandedSingles(
    _ candidates: [CandidateSuggestion], segments: [String],
    exemptWords: Set<String> = []
  ) -> [CandidateSuggestion] {
    guard (2...4).contains(segments.count) else {
      return candidates
    }
    func isSingle(_ candidate: CandidateSuggestion) -> Bool {
      candidate.text.count == 1
        && candidate.index != -1 && candidate.index != -2
        && hasHanCandidateText(candidate.text)
        && !isEmojiOrSymbolCandidate(candidate.text)
    }
    func isNonLevel1(_ candidate: CandidateSuggestion) -> Bool {
      guard let character = candidate.text.first else {
        return false
      }
      return gb2312Level(character) != 1
    }
    let singleOffsets = candidates.indices.filter {
      isSingle(candidates[$0])
    }
    let nonLevel1Count = singleOffsets.filter {
      isNonLevel1(candidates[$0])
    }.count
    _ = nonLevel1Count
    var kept = Set<Int>()
    var keptNonLevel1 = 0
    func keep(_ offset: Int) {
      // 候选不限制数量 (用户 2026-12-28): 单字不封顶,
      // 没有好词单字补位; 性能靠展开分页懒加载,
      // 不靠删候选。生僻单字仍在好单字之后 (keep 序)。
      guard !kept.contains(offset) else { return }
      if isNonLevel1(candidates[offset]) {
        keptNonLevel1 += 1
      }
      kept.insert(offset)
    }
    // 精确单字前 3 优先 (946 心/943 这类默认整音节
    // 精确单字不被封顶摘掉)。
    for offset in singleOffsets.filter({
      candidateClass(candidates[$0], segments: segments) == 0
    }).prefix(3) {
      keep(offset)
    }
    var firstSegmentKept = 0
    for offset in singleOffsets where firstSegmentKept < 8 {
      let candidate = candidates[offset]
      let isFirstSegmentExact = candidate.index == -4
        || normalizedAnnotationSyllables(candidate.subtitle)
          == Array(segments.prefix(1))
      if isFirstSegmentExact {
        keep(offset)
        firstSegmentKept += 1
      }
    }
    for offset in singleOffsets
    where exemptWords.contains(candidates[offset].text) {
      keep(offset)
    }
    for offset in singleOffsets
    where !isNonLevel1(candidates[offset]) {
      keep(offset)
    }
    for offset in singleOffsets {
      keep(offset)
    }
    let singleSet = Set(singleOffsets)
    var result = candidates.enumerated().filter {
      !singleSet.contains($0.offset) || kept.contains($0.offset)
    }.map { $0.element }
    // 首段影子/同码单字提进展开前 48 (suo'pin'yin 锁
    // 原在 52 位, 封顶保住也看不见): 抽出后插到 24 位,
    // 长句/词组前排不动, 单字仍在词后。
    if segments.count >= 2, result.count > 24 {
      func isPrioritySingle(_ candidate: CandidateSuggestion) -> Bool {
        guard isSingle(candidate) else { return false }
        if candidate.index == -4 { return true }
        let syllables = normalizedAnnotationSyllables(candidate.subtitle)
        return syllables.contains {
          $0 == segments[0] || t9DigitCode($0) == t9DigitCode(segments[0])
        }
      }
      let priority = result.filter(isPrioritySingle)
      if !priority.isEmpty {
        result.removeAll(where: isPrioritySingle)
        result.insert(contentsOf: priority, at: min(20, result.count))
      }
    }
    return result
  }

  /// emoji/-2 至少排在一个汉字候选之后 (数字段等无
  /// 字母切分时的兜底安置; 字母段走终局分区插入)。
  static func ensureEmojiAfterChinese(
    _ candidates: [CandidateSuggestion]
  ) -> [CandidateSuggestion] {
    let emoji = candidates.filter {
      $0.index == -2 || isEmojiOrSymbolCandidate($0.text)
    }
    guard !emoji.isEmpty,
          let firstHan = candidates.firstIndex(where: {
            hasHanCandidateText($0.text) && $0.index != -1
          }),
          candidates[..<firstHan].contains(where: {
            $0.index == -2 || isEmojiOrSymbolCandidate($0.text)
          })
    else { return candidates }
    var body = candidates.filter {
      !($0.index == -2 || isEmojiOrSymbolCandidate($0.text))
    }
    guard let hanIndex = body.firstIndex(where: {
      hasHanCandidateText($0.text) && $0.index != -1
    }) else { return candidates }
    body.insert(contentsOf: emoji, at: hanIndex + 1)
    return body
  }

  /// 常用句质量键 (2026-12-27 烂词压常用句类修复):
  /// 全覆盖候选同桶同覆盖内, 低频对齐词 (血症) 靠段
  /// 表对齐子序压常用句 (谢谢你), 句首助词拼凑
  /// (啦爆了) 靠引擎序压卡爆了。整句 tier 二值分不
  /// 开谢谢你/血症 (同 A)。质量键只做保守保底, 不
  /// 逐句种子, 也不按分解高频片全面重排——147 例
  /// 评测实测分解覆盖排序会把蜜蜂我吗/你那么好友
  /// 类含高频片的拼凑顶到你等我吗/你慢点走前
  /// (Top1 85.7->83.0), 引擎 gram 序在同类拼凑间
  /// 更可信。键只判拼凑沉底: 句首尾助词 (啦/啊/呢/吧/嘛/呀
  ///    打头且非高频整词), 或 >=3 字且无任一 >=2
  ///    字 A 档词片分解 (拉斯克类音译名拼凑);
  /// 高频整词保底走默认切分 (displaySegments 高频
  /// 整词不被少音节低频词抢段表, 谢谢你 seg 修回
  /// xie'xie'ni 后自然领衔), 不进本键: 整词高频
  /// 推广会把容错尾里一排高频异读词顶到符号栏前
  /// (锚点 rank6->缺席实测); 整词 tier 同理不入键
  /// (你早点说 A 档压你早点睡 composed, 评测变差)。
  /// 本键只沉拼凑, 其余保引擎序。
  /// 键越小越靠前; 同键保原序 (引擎序/学习序)。
  /// memo 为单次分区调用内的子串判定缓存, 防同表
  /// 候选重复查 hash。学过/置顶豁免由调用方处理。
  static func commonSentenceQualityKey(
    _ candidate: CandidateSuggestion,
    tierOf: (String) -> DictTier,
    highFreqOf: (String) -> Bool,
    highMemo: inout [String: Bool],
    tierMemo: inout [String: DictTier]
  ) -> [Int] {
    let text = candidate.text
    let chars = Array(text)
    func isHigh(_ word: String) -> Bool {
      if let cached = highMemo[word] { return cached }
      let value = highFreqOf(word)
      highMemo[word] = value
      return value
    }
    func tier(_ word: String) -> DictTier {
      if let cached = tierMemo[word] { return cached }
      let value = tierOf(word)
      tierMemo[word] = value
      return value
    }
    // A 档词片分解存在性: 任一 >=2 字子串 (含整词)
    // 是 A 档词即有分解; 单字不计 (啦/卡单字频次不
    // 作信号)。词片上限 6 字, 长句成本有界, 命中
    // 即停。
    func hasAPiece() -> Bool {
      for start in chars.indices {
        let maxLength = min(6, chars.count - start)
        guard maxLength >= 2 else { continue }
        for length in 2...maxLength {
          let piece = String(chars[start..<(start + length)])
          if tier(piece) == .a { return true }
        }
      }
      return false
    }
    let wholeHigh = isHigh(text)
    let headParticles: Set<Character> = ["啦", "啊", "呢", "吧", "嘛", "呀"]
    let junk = !wholeHigh && chars.count >= 3
      && (headParticles.contains(chars[0]) || !hasAPiece())
    return [junk ? 1 : 0]
  }

  /// 终局类分区 (所有输出路径最后一道, 见分类注释)。
  /// 保留旧名供既有调用点/单测; pinnedTexts 为调用方
  /// 按当前码匹配出的显式置顶词 (声明优先级可越级)。
  /// remainingKeys: 剩余输入码, 含字母 = 用户已在边
  /// 栏锁定段 (如锁 zh 后 "zh6"), 此时关掉 3 位码
  /// 整音节默认切分, 不覆盖用户选择; 纯数字/未传
  /// (评测/影子路径) 按默认切分。
  static func enforceFullCoverageBeforePrefix(
    _ candidates: [CandidateSuggestion], preedit: String,
    pinnedTexts: Set<String> = [],
    remainingKeys: String? = nil,
    exemptTexts: Set<String> = [],
    contextStrongTexts: Set<String> = [],
    learnedStrongCounts: [String: Int] = [:],
    tierOf: (String) -> DictTier = {
      DictTierStore.shared.tier(of: $0)
    },
    highFreqOf: (String) -> Bool = {
      DictTierStore.shared.isHighFreq($0)
    },
    extremeSingleOf: (String) -> Bool = {
      DictTierStore.shared.isExtremeSingle($0)
    },
    extremeTableLoaded: Bool =
      DictTierStore.shared.hasExtremeSingleTable
  ) -> [CandidateSuggestion] {
    let fullSyllableDefault = remainingKeys.map {
      !$0.contains(where: { $0.isLetter })
    } ?? true
    guard candidates.count > 1 else { return candidates }
    // 准入尾/无关 emoji 排除 (build-245 真机:
    // wo'shi'yi'xia 我试一下后🅿️🅱️占 2-3 位, 展开
    // P/6/8/S/G/e/D/H/I/F/B/o 整排在单字前; 269 审计:
    // 展开前 20 仍见 e/E/o/a/7/Q/T/9/4、🅰️🅱️🅿️、
    // 无关😍)。旧口径只抽绝对尾不删: 展开表总量
    // 24-48 时绝对尾就在展开第一屏, 沉尾=整排垃圾;
    // sinkEmoji 删无关 emoji 后, 影子合并/冻结合并/
    // 续抓又把首屏既有尾带回来, 终局分区是最后一道
    // 却只沉不删, 等于没门。现终局入口直接排除:
    // 无关 emoji (含字母/键帽方块, 无关键词永不相关)
    // 与非汉字准入尾 (单字母/数字/拼音碎片/英文名)
    // 有汉字候选时不进显示表; 字母数字本意走英文/
    // 数字键盘。相关性只认前 3 个汉字候选 (旧口径认
    // 整表 48 个, 深位候选含关键词就判相关, 评测 77
    // 例 emoji 被插到第 2 位); 相关 emoji 至多 1 个
    // 留表内走第一行非首位, -2 联想 emoji 同样过
    // 相关性 (生成时首选已变则不硬留)。置顶/学过
    // 豁免; 无汉字候选 (英文组字) 不抽。
    if candidates.contains(where: {
      hasHanCandidateText($0.text) && $0.index >= 0
    }) {
      // 274: 前 3 改前 8——分区前表序是引擎/学习序
      // 不是显示序, ha'ha 的哈哈在分区前不在前 3,
      // 😂 被判无关摘除 (273 无 emoji 根因之一);
      // 仍有界, 深位关键词不招 emoji。
      let frontTexts = candidates.filter {
        hasHanCandidateText($0.text) && $0.index >= 0
      }.prefix(8).map { $0.text }
      var relevantKept = 0
      var droppedHardJunk = false
      var core: [CandidateSuggestion] = []
      // 274: 相关 emoji 只有一个名额, 联想 emoji (-2,
      // 哈哈->😂) 优先于引擎 emoji (😄 同样命中哈哈
      // 关键词先占名额, 😂 被摘, 随后 😄 又在影子波
      // 被 sink, 结果一个 emoji 都没有)。
      let associationEmojiKept = candidates.contains {
        $0.index == -2
          && isRelevantEmoji($0, chineseTexts: frontTexts)
      }
      for candidate in candidates {
        let isEmoji = candidate.index == -2
          || isEmojiOrSymbolCandidate(candidate.text)
        let exempt = pinnedTexts.contains(candidate.text)
          || exemptTexts.contains(candidate.text)
        if isEmoji, !exempt {
          if isRelevantEmoji(
               candidate, chineseTexts: frontTexts),
             relevantKept < 1,
             candidate.index == -2 || !associationEmojiKept {
            relevantKept += 1
            core.append(candidate)
          } else {
            droppedHardJunk = true
          }
        } else if isNonHanAdmissionTail(candidate.text),
                  !exempt {
          droppedHardJunk = true
        } else {
          core.append(candidate)
        }
      }
      if droppedHardJunk {
        return enforceFullCoverageBeforePrefix(
          core, preedit: preedit, pinnedTexts: pinnedTexts,
          remainingKeys: remainingKeys,
          exemptTexts: exemptTexts,
          contextStrongTexts: contextStrongTexts,
          learnedStrongCounts: learnedStrongCounts, tierOf: tierOf,
          highFreqOf: highFreqOf,
          extremeSingleOf: extremeSingleOf,
          extremeTableLoaded: extremeTableLoaded)
      }
    }
    // 统一显示切分: 数字段先转字母段 (高亮/首个精确
    // 候选注释, 与顶部拼音同源), 转不出走 candidate
    // Class 的 T9 码类比较兜底。数字段不再整函数
    // no-op (build-239: 真机 96 32 94 分区失效、
    // 评测字母段全过是本版根因)。只有无切分段, 或
    // 数字段且无汉字候选 (英文/纯数字组字) 时才退回
    // 准入尾沉底 + emoji 不打头的旧兜底。
    let (segments, hasCommittedPrefix) = displaySegments(
      preedit: preedit, candidates: candidates)
    let partitionable = !segments.isEmpty
      && segments.allSatisfy {
        isLetterSegment($0) || isDigitSegment($0)
      }
      && !(segments.contains(where: isDigitSegment)
        && !candidates.contains(where: {
          hasHanCandidateText($0.text) && $0.index >= 0
        }))
    guard partitionable else {
      guard candidates.contains(where: {
        hasHanCandidateText($0.text) && $0.index >= 0
      }) else { return candidates }
      let tailOffsets = Set(candidates.enumerated().filter {
        isNonHanAdmissionTail($0.element.text)
          && !pinnedTexts.contains($0.element.text)
      }.map { $0.offset })
      let body = candidates.enumerated()
        .filter { !tailOffsets.contains($0.offset) }
        .map { $0.element }
      let tail = candidates.enumerated()
        .filter { tailOffsets.contains($0.offset) }
        .map { $0.element }
      let placed = ensureEmojiAfterChinese(body)
      return placed == body && tail.isEmpty
        ? candidates : placed + tail
    }
    let classes = candidates.map {
      candidateClass(
        $0, segments: segments,
        fullSyllableDefault: fullSyllableDefault,
        remainingKeys: remainingKeys)
    }
    let hasClass0 = classes.contains(0)
    // 已核验中文 (class0 精确或 class1 简拼对齐全覆盖,
    // 如 wan'quan'mei'y 的完全没有) 在场时准入尾沉底。
    let hasVerifiedChinese = hasClass0 || classes.contains(1)
    func effectiveClass(_ offset: Int) -> Int? {
      guard let cls = classes[offset] else { return nil }
      // 无已核验中文时准入尾不沉绝对尾 (可能是英文
      // 组字本意), 只按未核验档参与分区。
      return cls == 4 && !hasVerifiedChinese ? 2 : cls
    }
    // 有 A 段表对齐 exact 好词时, 非 A 同码替代读法才
    // 进容错尾; 无好词时替代读法保底留在 exact 组
    // (符号栏 fu'hao'lan 之于 dui'bo'lan 无 A 对齐
    // exact, 不沉没 intended)。
    let hasAAlignedExact = candidates.indices.contains {
      effectiveClass($0) == 0
        && normalizedAnnotationSyllables(
          candidates[$0].subtitle) == segments
        && (pinnedTexts.contains(candidates[$0].text)
          || exemptTexts.contains(candidates[$0].text)
          || tierOf(candidates[$0].text) == .a)
    }
    let fullMode = !hasCommittedPrefix
      && (2...4).contains(segments.count)
    let unverifiedSink = segments.count >= 5
      || (hasCommittedPrefix && segments.count >= 3)
    // 274: 码全覆盖 exact 集 (注释音节数==字数>=2 且
    // 音节九键码拼串==剩余总码)。273 真机: ka'dun'ha
    // 展开切分被句生成拉夫你啊 (la'fu'ni'a) 抢走,
    // 卡顿哈成异读 class3 非 A 桶4 rank21; la'ji'ci
    // 垃圾词同理被 2/4 字垃圾与 -3 纠错压前。切分
    // 只是同码读法之一, 码全覆盖本身才是 exact 证据,
    // 不许因默认切分选了拼句读法就把真词沉底。
    // 音节经济: 同码 exact 里音节数最少者每字全拼
    // 最满 (卡顿哈 3 音节 vs 拉夫你啊 4 音节同吃
    // 5238642); 音节更多且整词非高频、无高频分解的
    // 是句生成拼凑, 降桶2+软垃圾, 不抢 exact 组。
    let totalDigitCode = segments.map {
      isDigitSegment($0) ? $0 : t9DigitCode($0)
    }.joined()
    var exactCodeSyllables: [Int: Int] = [:]
    for offset in candidates.indices {
      let candidate = candidates[offset]
      guard candidate.index >= 0 || candidate.index == -4,
            candidate.text.count >= 2,
            hasHanCandidateText(candidate.text)
      else { continue }
      let syllables = normalizedAnnotationSyllables(
        candidate.subtitle)
      guard syllables.count == candidate.text.count,
            syllables.map({ t9DigitCode($0) }).joined()
              == totalDigitCode
      else { continue }
      exactCodeSyllables[offset] = syllables.count
    }
    let minExactSyllables = exactCodeSyllables.values.min()
    let hasExactCode = !exactCodeSyllables.isEmpty
    func hasHighDecomposition274(_ text: String) -> Bool {
      let chars = Array(text)
      var covered = [Bool](repeating: false,
                           count: chars.count + 1)
      covered[0] = true
      for start in chars.indices
      where covered[start] && start + 2 <= chars.count {
        for length in 2...(chars.count - start)
        where highFreqOf(
          String(chars[start..<(start + length)])) {
          covered[start + length] = true
        }
      }
      return covered[chars.count]
    }
    func isSentenceEconomyJunk(_ offset: Int) -> Bool {
      let candidate = candidates[offset]
      guard let syllableCount = exactCodeSyllables[offset],
            let minCount = minExactSyllables,
            syllableCount > minCount,
            candidate.text.count >= 3,
            !pinnedTexts.contains(candidate.text),
            !exemptTexts.contains(candidate.text),
            !contextStrongTexts.contains(candidate.text),
            !highFreqOf(candidate.text),
            !hasHighDecomposition274(candidate.text)
      else { return false }
      return true
    }
    // -3 纠错组内名次 (原序即容错分序): 前 4 保桶2,
    // 其余桶4。旧桶1+封顶10 让纠错整排占前 2-11 位
    // (la'ji'ci 垃圾不/哈利哎/开盖/看海…), 精确
    // 全拼在场时纠错只是近失变体, 不许填充前排。
    var correctionRank: [Int: Int] = [:]
    var correctionSeen = 0
    for offset in candidates.indices
    where candidates[offset].index == -3 {
      correctionRank[offset] = correctionSeen
      correctionSeen += 1
    }
    // 三字及以上压缩简拼判据 (bucket 与展开前 20
    // 质量门共用): 字数>=3、非置顶/学过, 且读音
    // 全码比段表字母长至少2码; 无注释或注释音节数
    // 与字数不符时, 纯声母段表 (每段单字母) 且字数
    // 吃满段数同判 (w'm'y 无注释候选旧口径不判)。
    func isAbbreviation3Plus(_ offset: Int) -> Bool {
      let candidate = candidates[offset]
      // 智能纠错候选 (-3) 同判: 996 纠错变体发明
      // 谢谢你/因为你三字简拼占 rank1-4, 旧简拼门
      // 只挂引擎候选全漏。影子短词 (-4, 分段选词
      // 下一步) 与常用语/emoji (-1/-2) 豁免。
      guard candidate.text.count >= 3,
            candidate.index >= 0 || candidate.index == -3,
            hasHanCandidateText(candidate.text),
            !pinnedTexts.contains(candidate.text),
            !exemptTexts.contains(candidate.text),
            !contextStrongTexts.contains(candidate.text)
      else { return false }
      let syllables = normalizedAnnotationSyllables(
        candidate.subtitle)
      // 全拼前缀/尾段半拼豁免: 前段逐音节全等、末段
      // 是对应音节前缀 (照片子之于 zhao'pian、我们也
      // 之于 wo'men'y) 是正常补全, 不是压缩简拼;
      // 谢谢你之于 z'wo、我们也之于 w'm'y 无一音节
      // 全等, 照判。
      if syllables.count >= segments.count,
         Array(syllables.prefix(segments.count)) == segments {
        return false
      }
      if segments.count >= 2,
         syllables.count >= segments.count,
         Array(syllables.prefix(segments.count - 1))
           == Array(segments.dropLast()),
         syllables[segments.count - 1].hasPrefix(
           segments[segments.count - 1]) {
        return false
      }
      if syllables.count == candidate.text.count {
        let codeLength = syllables.reduce(0) { $0 + $1.count }
        let segmentLength = segments.reduce(0) {
          $0 + $1.count
        }
        return codeLength >= segmentLength + 2
      }
      // 无注释: 段表总长不超过字数 (每字至多一键,
      // z'wo/la'j/w'm'y 式) 即压缩简拼; 全拼段表
      // (zhao'pian 长8>字数3) 不判。
      let segmentLength = segments.reduce(0) { $0 + $1.count }
      return segmentLength <= candidate.text.count
        && segments.count <= candidate.text.count
    }
    // 277 两码短码分区 (96/wo、22/ba、32/da、53/le、
    // 64/ni、33/de): 剩余恰 2 位未锁数字且有完整
    // 音节时, 输入在整音节与两字简拼间歧义, 序为
    // 桶0 极常用 exact 单字 (8105 wt>=50万 109 字:
    // 我/你/了/吧把/大发/的得地) + 引擎首个 exact
    // 单字 (默认全拼首选, 32 打 wt44万未入极常用
    // 仍保前排) + 强上下文/强学习; 桶1 准入简拼
    // 少数 (2 字: 尾段补全 tier1 至多 2 个 我们/
    // 我没, 纯声母简拼 tier2 至多 5 个, 按传入序
    // 即学习/引擎序取, 不凑数; 准入不认 A 档/高
    // 频表——两表懒加载, 启动后第一串 96 时未就
    // 绪会整组不准入 (sim 首例实测), 且笑尿/自瞄
    // 类口语简拼本就不在高频表); 桶2 其余
    // exact 单字 (窝沃握卧/哟 yo 同码异读); 桶3
    // 未准入补全/简拼/部分覆盖 (我能我妈/在哪一年
    // 超额/笑尿非 A 档); 桶4 异读 (育 yu) 与其余。
    // 旧口径桶序 exact 单字整排 > tier1 补全无限
    // (我能我妈我吗我呢) > tier2 简拼, 简拼埋在
    // 单字+补全之后。无完整音节两码 (59 k'y) 不
    // 启用, 无歧义简拼保持原序; 极常用表缺失
    // fail-closed 不启用 (269 缺表教训); >=3 码
    // (946 xin 一年已在 exact 单字后) 不动。
    let shortCodeMode = fullSyllableDefault
      && extremeTableLoaded
      && totalDigitCode.count == 2
      && segments.count == 1
      && segments.first.map(isLetterSegment) == true
      && !completeSyllables(
        forDigitCode: totalDigitCode).isEmpty
    var shortFrontWordOffsets = Set<Int>()
    var firstExactSingleOffset: Int? = nil
    if shortCodeMode {
      var tier1Admitted: [Int] = []
      var tier2Admitted: [Int] = []
      for offset in candidates.indices {
        let candidate = candidates[offset]
        guard candidate.index >= 0
          || candidate.index == -4 else { continue }
        let tier = digitCoverageTier(
          candidate, totalDigits: totalDigitCode)
        if firstExactSingleOffset == nil,
           candidate.text.count == 1, tier == 0,
           isSegmentAlignedExact(
             candidate, segment: segments[0]) {
          firstExactSingleOffset = offset
        }
        guard candidate.text.count == 2,
              tier == 1 || tier == 2,
              !isAbbreviation3Plus(offset)
        else { continue }
        if tier == 1 {
          tier1Admitted.append(offset)
        } else {
          tier2Admitted.append(offset)
        }
      }
      shortFrontWordOffsets.formUnion(tier1Admitted.prefix(2))
      shortFrontWordOffsets.formUnion(tier2Admitted.prefix(5))
    }
    func bucket(_ offset: Int) -> Int {
      guard let cls = effectiveClass(offset) else { return 0 }
      if shortCodeMode {
        // 三字压缩简拼仍桶5 删除口径 (下方质量门),
        // 短码下 3 字候选不借新桶进前排。
        if isAbbreviation3Plus(offset) { return 5 }
        let candidate = candidates[offset]
        let tier = digitCoverageTier(
          candidate, totalDigits: totalDigitCode)
        let strong = contextStrongTexts.contains(candidate.text)
          || (learnedStrongCounts[candidate.text] ?? 0) >= 3
        if strong, let tier, tier <= 2 { return 0 }
        if candidate.text.count == 1,
           extremeSingleOf(candidate.text) {
          // 极常用例外: exact (我 wo) / 尾段补全
          // (这 zhe 之于 94) / 同声母异读 (呢 ne
          // 之于 64 ni, 旧序第二不沉底); 部分覆盖
          // tier3 不例外 (啊 a 之于 22 不越 ba 组)。
          if tier == 0 || tier == 1 { return 0 }
          if tier == 4 {
            let syllables = normalizedAnnotationSyllables(
              candidate.subtitle)
            if syllables.contains(where: {
              $0.first == segments[0].first
            }) { return 0 }
          }
        }
        if offset == firstExactSingleOffset { return 0 }
        if shortFrontWordOffsets.contains(offset) { return 1 }
        switch tier {
        case 0: return 2
        case 1, 2, 3: return 3
        case 4: return 4
        default: return cls >= 4 ? 5 : 3
        }
      }
      // 三字压缩简拼不论 class 一律桶5 (269 实测:
      // 996 段表 z'wo, 谢谢你/因为你/我怎么/小仙女
      // 注释与段表不对齐判 class3, 旧简拼门只挂
      // class1, 它们走 class3 同码全长桶1 占 rank1-4;
      // 525 看不见/零部件/警察局同理)。exact 全拼
      // 候选全码与段表等长, 判据天然不命中。
      if isAbbreviation3Plus(offset) { return 5 }
      // 274 句生成拼凑 (音节经济差) 降桶2, 不进
      // exact 组抢位 (拉夫你啊/力度你啊类)。
      if isSentenceEconomyJunk(offset) { return 2 }
      // 275 数字覆盖桶 (code-audit P0-1, 终局最后一
      // 道覆盖所有波次): 未锁定短码 (<=6 位) 按
      // exact > B 尾段补全 (桶1) > B 切分补全 (桶2)
      // > C 部分覆盖单字 (桶3) > D 异读 (桶4) 分桶,
      // 与段表形态无关
      // ——段表 [967]/[9,6,7]/[y,m,s] 三种波次下
      // 我是/我去/沃斯整体在哟/握 (C) 与又/有 (D)
      // 之前, 组内保学习序; 2 字尾段简拼只分级不
      // 删除。exact 多段保既有桶 (非 A 异读容错尾
      // 等质量门不被本档越过), 单段 exact 词进桶0
      // 在 B 之前。置顶在 body 外先行; 强上下文/
      // 同码强学习 (>=3 次) 的 C/D 保位桶1 (个人化
      // 本意, 不越 exact 桶0); 种子/前缀码学习豁免
      // (exemptTexts) 不免本档——借等档保序占位
      // 正是 967 单字首位的漏检形。用户锁定字母段
      // (fullSyllableDefault 关) 不判, 不覆盖选择。
      if fullSyllableDefault,
         (2...6).contains(totalDigitCode.count),
         let tier = digitCoverageTier(
           candidates[offset], totalDigits: totalDigitCode),
         tier >= 1 || (segments.count < 2
           && isSegmentAlignedExact(
                candidates[offset],
                segment: segments.first ?? "")) {
        if tier >= 3,
           contextStrongTexts.contains(
             candidates[offset].text)
             || (learnedStrongCounts[
                   candidates[offset].text] ?? 0) >= 3 {
          return 1
        }
        // 尾段补全与已锚定字母段表读法不对齐时降到
        // C 档: 5248 段表 j'chu (接触锚定), 开通
        // kai'tong 虽码以输入为前缀, 末段 chu 码
        // 248 不是 tong 码 8664 的前缀, 是异读补全,
        // 不许借 B 档压段表对齐的接触 (显示切分=
        // 首候选读音不变量)。967 段表 wo/s 下我去
        // wo'qu 逐段码对齐 (96/7 均为音节码前缀),
        // 不受影响。段数与音节数不等不判 (8426
        // 段表 tian 下天气)。
        if tier == 1, segments.count >= 2,
           segments.allSatisfy(isLetterSegment) {
          let syllables = normalizedAnnotationSyllables(
            candidates[offset].subtitle)
          if syllables.count == segments.count,
             !zip(segments, syllables).allSatisfy({
               t9DigitCode($1).hasPrefix(t9DigitCode($0))
             }) {
            return 3
          }
        }
        return tier
      }
      // 274 码全覆盖 exact 进桶0, 不因默认切分异读
      // 沉桶4 (卡顿哈/垃圾词); 非 A 两字异读保旧
      // 容错尾 (捧走类, 两字异读真词靠 A 档保底),
      // 单段保旧窄桶 (精确单字首桶规则在下)。
      if segments.count >= 2,
         exactCodeSyllables[offset] != nil {
        let candidate = candidates[offset]
        if candidate.text.count == 2,
           isSameCodeAlternateReading(
             candidate, segments: segments),
           !pinnedTexts.contains(candidate.text),
           !exemptTexts.contains(candidate.text),
           tierOf(candidate.text) != .a {
          return 4
        }
        return 0
      }
      // 强上下文晋升 (262): 码全覆盖的同码异读候选
      // (class0/3, 吃满全部数字码) 进 exact 桶0 与段表
      // 对齐 exact 同覆盖重排——帮我优化->候选词吧、
      // 买了三->瓶 的 intended 与默认切分 exact 不在同
      // 桶, 旧同桶重排永远升不了位。前缀/简拼 (class
      // 1/2) 不在此列, 永不越 exact 全覆盖。
      if (cls == 0 || cls == 3),
         contextStrongTexts.contains(candidates[offset].text)
           || (learnedStrongCounts[candidates[offset].text] ?? 0) >= 3,
         isCodeFullCoverage(candidates[offset], segments: segments) {
        // 强上下文 (262) 与 journal 强信号 (270, 同码选 >=3 次)
        // 同通道晋升 exact 桶0: 只认码全覆盖 (exact 内),
        // 前缀/简拼 (class1/2) 永不越 exact; 置顶在 body 外
        // 先行、抑制词由 learnedStrongCounts 构造侧剔除,
        // 学习不越用户 pin/抑制。
        return 0
      }
      // 单段保旧窄桶; >=2 段取消窄模式覆盖豁免
      // (build-236 la'ji'hou'yuan 垃圾压垃圾后院:
      // 已分段/>=5 段时 class0/1/2 混桶且不比覆盖,
      // 短前缀靠旧序留在首位)。长组字微信分组靠
      // 桶序+类内覆盖降序实现 (整句>5/4/3/2>单字),
      // 不靠混桶。已分段影子短词 (-4) 是用户分段
      // 选词的下一步, <=4 段时与整句同桶且排序优先
      // (见 sortedBody), 普通前缀词不享此待遇。
      if segments.count < 2 {
        // 精确单字独立首桶 (da 大不被代表/答案压,
        // de 的/地/得前三); 其余合规词次桶。
        if cls == 0, candidates[offset].text.count == 1 {
          return 0
        }
        switch cls {
        case 0, 1, 2: return 1
        case 3: return 2
        default: return 3
        }
      }
      switch cls {
      case 0:
        // 有 A 对齐 exact 好词时: 非 A 2-3 字同码替代
        // 读法 (捧走/艺博馆) 进容错尾桶4; 非 A 2-3 字
        // 对齐 exact (起获 qi'huo) 沉到 A exact 组后
        // 桶2 (与简拼对齐同桶, 分级门序保序), 不靠段表
        // 对齐子序压 A 替代真词 (死活)。无 A 对齐好词
        // 保底不沉 (符号栏/先不做)。
        if hasAAlignedExact,
           (2...3).contains(candidates[offset].text.count),
           !pinnedTexts.contains(candidates[offset].text),
           !exemptTexts.contains(candidates[offset].text),
           tierOf(candidates[offset].text) != .a {
          return isSameCodeAlternateReading(
            candidates[offset], segments: segments) ? 4 : 2
        }
        return 0
      case 3:
        // 智能纠错候选 (index=-3): 触发前提是精确可疑
        // (前 10 无真全覆盖), 纠错整句排精确组后、
        // 简拼/前缀单字前——旧容错尾桶 4 把纠错句压到
        // 单字之后, 打错一位时等于没有。
        if candidates[offset].index == -3 {
          // 274: 纠错排 exact 组后桶2, 且只前 4 个;
          // 其余桶4 不填充前排 (天气怎么样无 exact
          // 时仍在桶2 前部可达)。
          return (correctionRank[offset] ?? 0) < 4 ? 2 : 4
        }
        // 同码异读全长只留 A 档排精确后、简拼池前 (身子/
        // 江西/协议不被 shen'zh/liang'zh 简拼池沉底);
        // 非 A 2-3 字异读进容错尾桶4, 相对沉底不删除。
        // >=4 字整句不判常用度。学过/置顶豁免。
        guard isSameCodeFullLength(
          candidates[offset], segments: segments)
        else { return 4 }
        if candidates[offset].text.count >= 4 { return 1 }
        return pinnedTexts.contains(candidates[offset].text)
          || exemptTexts.contains(candidates[offset].text)
          || tierOf(candidates[offset].text) == .a ? 1 : 4
      case 1:
        // 九键简拼口径 (2026-12-28, 269 审计加强):
        // 3字及以上纯声母/压缩简拼 (w'm'y/l'b'j 式)
        // 九键没人这样写, 降到未核验/前缀/单字之后
        // (桶5, 旧桶4 与容错尾同桶仍填展开前 20);
        // 2字无歧义简拼 (k'y) 保桶2。判据: 读音全码
        // 比段表字母长至少2码 (旧+3 漏 wo'men'y 式
        // 两段压缩: 段表 w'm'y 长3、全码长7 本已命中,
        // 漏的是无注释/注释音节数不符时不判——纯声母
        // 段表且字数吃满段数时无注释同判简拼)。
        // 学过/置顶豁免; 尾段半拼长句 (段表含全音节,
        // 全码差<2) 不误伤。
        if isAbbreviation3Plus(offset) { return 5 }
        return 2
      case 2:
        if hasCommittedPrefix, segments.count <= 4,
           candidates[offset].index == -4 {
          return 0
        }
        // 无注释三字简拼走未核验 class2 的同口径沉桶5,
        // 不许借无注释绕过简拼门进展开前排。
        if isAbbreviation3Plus(offset) { return 5 }
        return unverifiedSink
          && isUnverifiedFullLength(
            candidates[offset], segments: segments) ? 4 : 3
      default: return 5
      }
    }
    func isPinned(_ offset: Int) -> Bool {
      pinnedTexts.contains(candidates[offset].text)
        && candidates[offset].index != -1
        && candidates[offset].index != -2
        && !isEmojiOrSymbolCandidate(candidates[offset].text)
    }
    func isEmoji(_ offset: Int) -> Bool {
      candidates[offset].index == -2
        || isEmojiOrSymbolCandidate(candidates[offset].text)
    }
    let pinnedOffsets = candidates.indices.filter(isPinned)
    let phraseOffsets = candidates.indices.filter {
      candidates[$0].index == -1 && !isPinned($0)
    }
    // 相关 emoji 全模式抽出重插第一行非首位 (无关已
    // 在入口抽绝对尾)。旧窄模式 emoji 留 body 且
    // bucket nil=0, 长组字展开 emoji 压词组/单字前。
    let emojiOffsets = candidates.indices.filter {
      isEmoji($0) && !isPinned($0)
    }
    var specialOffsets = Set<Int>(pinnedOffsets)
    specialOffsets.formUnion(phraseOffsets)
    specialOffsets.formUnion(emojiOffsets)
    let bodyOffsets = candidates.indices.filter {
      !specialOffsets.contains($0)
    }
    // 常用句质量键预计算 (同桶同覆盖全覆盖组内保底,
    // 见 commonSentenceQualityKey): 只算 class0/1 且
    // 覆盖吃满段数的 >=2 字汉字候选, 上限前 40 个
    // (展开深位拼凑不靠质量键捞回, 成本有界); 学过
    // 豁免不算键、不参与质量比较。子串判定单次调用
    // 内 memo, 同表候选共享分解子串。
    var qualityKeys: [Int: [Int]] = [:]
    if segments.count >= 2 {
      var highMemo: [String: Bool] = [:]
      var tierMemo: [String: DictTier] = [:]
      var eligible = 0
      for offset in bodyOffsets where eligible < 40 {
        let candidate = candidates[offset]
        guard let cls = effectiveClass(offset), cls <= 1,
              candidate.index >= 0 || candidate.index == -4,
              candidate.text.count >= 2,
              hasHanCandidateText(candidate.text),
              !exemptTexts.contains(candidate.text),
              candidateCoverageLength(
                candidate, segments: segments) == segments.count
        else { continue }
        qualityKeys[offset] = commonSentenceQualityKey(
          candidate, tierOf: tierOf, highFreqOf: highFreqOf,
          highMemo: &highMemo, tierMemo: &tierMemo)
        eligible += 1
      }
    }
    // 展开前 20 质量门 (269 审计): 旧准入/分区只做
    // 相对沉底——拼凑 (普通级/树皮统计/大一罐)、人名
    // (雷阿伦/陈浩德)、三字简拼沉到 A exact/对齐组后
    // 仍在展开第一屏 (表总量 24-48, 沉底=可见)。
    // 且 tier A/high 表未随包 (资源只有 C/D/例外),
    // low/highFreq 在真机与 sim 恒 fail-open: 分级门
    // low 分支、质量键 A 片分解、高频保底全失效,
    // 拼凑整词判 A。门只认现可用信号 + A 表补齐后
    // 自动生效的 low 信号, 不靠不存在的表:
    // 软垃圾 = 三字压缩简拼 / C·D 档>=3字 / low 档
    // 3-4字全覆盖拼凑 (段数=字数, >=5字整句不判,
    // 先不做式字数<段数不判) / 质量键拼凑 (句首
    // 助词或无 A 片分解) / 姓氏打头 3字非 A 档人名。
    // 处置: 前 20 内的软垃圾与 20 名后好候选换位,
    // 沉到第 21 位起仍可达不删; 好候选不足 20 时
    // 软垃圾排全部好候选之后 (不留空白, 残余可见
    // 是表本身没好词, 不是门放行)。置顶/学过/常用
    // 语/相关 emoji/强上下文豁免。硬垃圾 (非汉字
    // 准入尾/无关 emoji) 已在入口排除, 不进本门。
    let offsetById = Dictionary(
      uniqueKeysWithValues: candidates.enumerated().map {
        ($0.element.id, $0.offset)
      })
    let commonSurnames: Set<Character> = Set(
      "王李张刘陈杨黄周吴徐孙胡朱高林何郭马罗梁宋郑谢韩唐冯于董萧程曹袁邓许傅沈曾彭吕苏卢蒋蔡贾丁魏薛叶阎余潘杜戴夏钟汪田任姜范方石姚谭廖邹熊金陆郝孔白崔康毛邱秦江史顾侯邵孟龙万段雷钱汤尹黎易常武莫贺赖龚文")
    func isSoftJunk(_ candidate: CandidateSuggestion) -> Bool {
      // 影子组合/短词 (-4, 符号栏类不在词典的组合
      // exact) 不判软垃圾: 与普通级同形靠来源区分,
      // 组合候选是分段选词路径的下一步。
      guard candidate.index >= 0 || candidate.index == -3,
            hasHanCandidateText(candidate.text),
            !pinnedTexts.contains(candidate.text),
            !exemptTexts.contains(candidate.text),
            !contextStrongTexts.contains(candidate.text),
            let offset = offsetById[candidate.id],
            let cls = effectiveClass(offset)
      else { return false }
      if isAbbreviation3Plus(offset) { return true }
      // 274 三类旧门全漏的填充垃圾:
      // (a) 句生成拼凑 (音节经济差, 拉夫你啊类):
      //     >=4 字旧口径不判常用度/字数!=段数不判
      //     low/有 A 片 (你啊) 质量键放行。
      // (b) -3 纠错变体: cls3 旧门 guard cls<=2 直接
      //     放行; 有码全覆盖 exact 在场时纠错是近失
      //     变体, 非高频整词沉出前 20 (无 exact 时
      //     天气怎么样类保底不判)。
      // (c) 两字异读补全填充 (ha'ha 的还不/害处/
      //     海潮/改变): 旧门只判 >=3 字, 两字永不判;
      //     有 exact 在场且本词非码全覆盖、cls3 时
      //     沉到 exact/emoji/单字之后, 不填充前排。
      //     无 exact 时不判 (补全可能是本意)。
      if isSentenceEconomyJunk(offset) { return true }
      if candidate.index == -3, hasExactCode,
         !highFreqOf(candidate.text) { return true }
      if candidate.text.count == 2, segments.count >= 2,
         hasExactCode, exactCodeSyllables[offset] == nil,
         cls == 3, candidate.index >= 0 { return true }
      // (d) >=3 字非码全覆盖异读拼句 (拉夫你不/
      //     卡弗马/垃圾粗类): 字数!=段数或 cls3 旧门
      //     全漏; 有 exact 在场时沉出前排, 高频整词
      //     豁免 (真词异读靠高频保底)。
      if candidate.text.count >= 3, segments.count >= 2,
         hasExactCode, exactCodeSyllables[offset] == nil,
         cls == 3, candidate.index >= 0,
         !highFreqOf(candidate.text) { return true }
      // 外文音译人名 (雷·阿伦式含间隔号) 降级: 日常
      // 组字极少打间隔号人名, 学过/置顶豁免在上。
      if candidate.text.contains("·") { return true }
      if (2...3).contains(candidate.text.count),
         !highFreqOf(candidate.text),
         let first = candidate.text.first,
         commonSurnames.contains(first) { return true }
      guard cls <= 2 else { return false }
      let tier = tierOf(candidate.text)
      if candidate.text.count >= 3, tier == .c || tier == .d {
        return true
      }
      // 高频词片全覆盖分解豁免 low (每次更新=每次+
      // 更新, 整词低频但拼句合理; 种子/学过另有豁免)。
      // 树皮统计 (树皮非高频) 不豁免。
      func hasHighDecomposition() -> Bool {
        let chars = Array(candidate.text)
        var covered = [Bool](repeating: false,
                               count: chars.count + 1)
        covered[0] = true
        for start in chars.indices
        where covered[start] && start + 2 <= chars.count {
          for length in 2...(chars.count - start)
          where highFreqOf(
            String(chars[start..<(start + length)])) {
            covered[start + length] = true
          }
        }
        return covered[chars.count]
      }
      if (3...4).contains(candidate.text.count),
         segments.count == candidate.text.count,
         cls <= 1, tier == .low,
         !highFreqOf(candidate.text),
         !hasHighDecomposition() {
        return true
      }
      // A 档拼凑 (普通级: 整词 A 档低权重、高频片
      // 普通+单字尾级, 旧质量键认 A 片即放行 rank1):
      // 3字全覆盖、整词非高频、高频二字片+单字剩尾
      // 即拼凑降级。整词高频 (谢谢你/候选词) 不判;
      // 符号栏冷启动同形会被降, 学过豁免保住。
      if candidate.text.count == 3,
         segments.count == 3, cls <= 1,
         !highFreqOf(candidate.text) {
        let chars = Array(candidate.text)
        if highFreqOf(String(chars[0..<2]))
          || highFreqOf(String(chars[1..<3])) {
          return true
        }
      }
      if (2...3).contains(candidate.text.count),
         !highFreqOf(candidate.text),
         let first = candidate.text.first,
         commonSurnames.contains(first) {
        return true
      }
      if candidate.text.count >= 3,
         qualityKeys[offset]?.first == 1 {
        return true
      }
      return false
    }
    func applyExpandedFrontQualityGate(
      _ table: [CandidateSuggestion]
    ) -> [CandidateSuggestion] {
      // 三字及以上压缩简拼直接删除 (用户 2026-12-28
      // 定口径: 短表也删, 生成不足就短表; 旧沉桶5/
      // 沉21位在短表仍进前20)。置顶/学过/强上下文
      // 豁免在 isAbbreviation3Plus 内。终局分区是
      // 全部候选波次收口, 在此删覆盖引擎/纠错/影子。
      let table = table.filter { candidate in
        guard let offset = offsetById[candidate.id]
        else { return true }
        if isAbbreviation3Plus(offset) { return false }
        // 274: 姓氏打头非 exact 候选 (赖着你/武松类
        // 人名代理) 有 exact 在场时直接删, 不沉尾
        // 填充短表前 20; exact 人名 (打全拼本意) 与
        // 学过/置顶 (isSoftJunk 豁免口径) 不删。
        if hasExactCode, exactCodeSyllables[offset] == nil,
           (2...3).contains(candidate.text.count),
           !highFreqOf(candidate.text),
           !pinnedTexts.contains(candidate.text),
           !exemptTexts.contains(candidate.text),
           let first = candidate.text.first,
           commonSurnames.contains(first) {
          return false
        }
        return true
      }
      guard table.count > 1 else { return table }
      let front = Array(table.prefix(20))
      let junkFront = front.filter(isSoftJunk)
      guard !junkFront.isEmpty else { return table }
      let goodFront = front.filter { !isSoftJunk($0) }
      // 274: 软垃圾分两层处置。码全覆盖且音节最经济
      // 的 exact 拼凑 (垃圾词/卡顿哈/普通级) 仍沉到
      // 好候选+补位之后 (保 270 审核口径), 但排在
      // 其它垃圾 (2 字填充/-3 变体/4 字拼句) 之前——
      // 273 投诉正是后者抢在 intended 前。补位只替
      // 其它垃圾计数, exact 层不被深位好词挤出前 20。
      func isExactLayerJunk(_ candidate: CandidateSuggestion)
        -> Bool {
        guard let offset = offsetById[candidate.id],
              let syllables = exactCodeSyllables[offset],
              let minCount = minExactSyllables
        else { return false }
        return syllables == minCount
      }
      let exactJunk = junkFront.filter(isExactLayerJunk)
      let otherJunk = junkFront.filter {
        !isExactLayerJunk($0)
      }
      let rest = Array(table.dropFirst(20))
      let fillers = Array(
        rest.filter { !isSoftJunk($0) }
          .prefix(otherJunk.count))
      let fillerIds = Set(fillers.map { $0.id })
      let remainder = rest.filter { !fillerIds.contains($0.id) }
      // 274: exact 层排在好 exact (桶<=1) 之后、影子
      // 短词/单字/前缀词 (桶>=2 的 goodRest) 之前——
      // 三字全拼 intended 不被两字影子/前缀抢前位
      // (273 item2); 其它垃圾仍沉到补位之后。
      func isGoodExact(_ candidate: CandidateSuggestion)
        -> Bool {
        guard let offset = offsetById[candidate.id]
        else { return false }
        return bucket(offset) <= 1
      }
      let goodExact = goodFront.filter(isGoodExact)
      let goodRest = goodFront.filter { !isGoodExact($0) }
      // 274: 其它垃圾沉到整表尾 (不填充前 20; 补位
      // 不足时旧口径仍滑回前排, 人名代理 赖着你/
      // 武松进前 20)。生成不足就短表, 展开滚动仍可达。
      return goodExact + exactJunk + goodRest + fillers
        + remainder + otherJunk
    }
    // 277 分区序 (用户 2026-12-30 shu'fu/96 截图):
    // exact 全覆盖对齐 (0) > 对齐简拼/尾段补全 (1) >
    // 单字 (2) > 部分覆盖 (3) > 异读/无关/非汉字尾
    // (4)。旧 bucket 把同码异读 A 档 (熟读/球服) 与
    // 对齐 exact 同放桶0、非 A 对齐 exact (疏附) 沉
    // 桶2, 尾部必然异读混在 exact 中间; 96 的桶序
    // 本就单调 (我/喔桶0、我们桶1) 不触发重排, 单字
    // 喔/哟永远插在简拼前。分区 rank 作终局排序主
    // 键, 学习/上下文/分级只在分区内排: 强上下文/
    // 强学习/学过的同码异读 exact 只进简拼分区头
    // (不越对齐 exact), 显式置顶仍在 body 外先行。
    // 无对齐 exact 时同码 exact 保底进 0 (符号栏类
    // 段表恰为异读时 intended 不沉尾)。
    func isAlignedExact(_ offset: Int) -> Bool {
      let candidate = candidates[offset]
      guard candidate.text.count >= 2,
            exactCodeSyllables[offset] != nil
      else { return false }
      let syllables = normalizedAnnotationSyllables(
        candidate.subtitle)
      guard syllables.count == segments.count else {
        return false
      }
      return zip(segments, syllables).allSatisfy {
        segment, syllable in
        segment == syllable
          || (isDigitSegment(segment)
            && t9DigitCode(syllable) == segment)
      }
    }
    let alignedExactExists = candidates.indices.contains {
      isAlignedExact($0)
    }
    func partitionRank(_ offset: Int) -> Int {
      let candidate = candidates[offset]
      if isAbbreviation3Plus(offset) { return 4 }
      // 软垃圾 (质量门 otherJunk) 恒尾分区, 门后稳定
      // 再分区不许把它拉回 exact/简拼组; exact 层
      // 拼凑 (普通级) 留 exact 分区, 门内序在好
      // exact 之后由稳定序保留。
      if isSoftJunk(candidate) {
        let exactLayer = exactCodeSyllables[offset] != nil
          && exactCodeSyllables[offset] == minExactSyllables
          && isAlignedExact(offset)
        if !exactLayer { return 4 }
      }
      if isSentenceEconomyJunk(offset) { return 4 }
      // 277 合并收口: 两码短码 (96/22) 的桶序即分区序
      // (极常用单字0 > 准入简拼封顶1 > 其余单字2 >
      // 超额补全/部分3 > 异读4), 分区 rank 必须认桶,
      // 否则通用分区把超额简拼全拉回 rank1 越过单字,
      // 96 封顶失效。软垃圾/句拼凑已在上先沉尾。
      if shortCodeMode {
        switch bucket(offset) {
        case 0: return 0
        case 1: return 1
        case 2: return 2
        case 3: return 3
        default: return 4
        }
      }
      // 单字分区: 极常用 exact 单字 (我/的/大: exact
      // + 一级常用 + 入表前三, 或强学习 exact 单字)
      // 进 exact 分区; 其余单字 (喔/哟/书/服) 一律
      // 简拼之后、部分覆盖之前, 生僻在分区内沉底
      // (排序子键), 不与异读词混尾。
      if candidate.text.count == 1 {
        guard hasHanCandidateText(candidate.text),
              candidate.index >= -4
        else { return 4 }
        let syllables = normalizedAnnotationSyllables(
          candidate.subtitle)
        let exactSingle = syllables.contains {
          t9DigitCode($0) == totalDigitCode
            || (segments.count == 1 && $0 == segments[0])
        }
        let level1 = candidate.text.first.map {
          gb2312Level($0) == 1
        } ?? false
        let strongLearned = (learnedStrongCounts[
          candidate.text] ?? 0) >= 3
        if exactSingle, strongLearned
          || (level1 && offset < 3
            && tierOf(candidate.text) != .c
            && tierOf(candidate.text) != .d) {
          return 0
        }
        return 2
      }
      guard hasHanCandidateText(candidate.text),
            !isNonHanAdmissionTail(candidate.text)
      else { return 4 }
      if candidate.index == -3 {
        return (correctionRank[offset] ?? 0) < 4 ? 1 : 4
      }
      if isAlignedExact(offset) { return 0 }
      // 同码异读 exact: 有对齐 exact 时是异读尾,
      // 强上下文/强学习/学过只升到简拼分区头;
      // 无对齐 exact 时保底 exact 分区。
      if exactCodeSyllables[offset] != nil {
        if !alignedExactExists { return 0 }
        if contextStrongTexts.contains(candidate.text)
          || (learnedStrongCounts[candidate.text] ?? 0) >= 3
          || exemptTexts.contains(candidate.text) {
          return 1
        }
        return 4
      }
      let cls = effectiveClass(offset)
      // 对齐简拼/尾段补全: class1, 或数字覆盖 B 档
      // 且读音与段表对齐——逐段字母对齐 (我们/书堆
      // 首段全等+尾段码前缀), 或每音节只取声母级
      // 前缀的纯简拼 (这么 z'm 对 96)。球队 qiu'dui
      // 对 shu'fu 首段整音节异读, 数字码再对齐也
      // 是异读尾, 不借 B 档进简拼分区。
      // class1 同样过字母对齐: candidateClass 的尾段
      // 补全判据只验数字码前缀, 球队 qiu'dui 对
      // shu'fu 也是 class1, 不许借此进简拼分区。
      if cls == 1 || digitCoverageTier(
           candidate, totalDigits: totalDigitCode) == 1
        || digitCoverageTier(
           candidate, totalDigits: totalDigitCode) == 2 {
        let syllables = normalizedAnnotationSyllables(
          candidate.subtitle)
        if syllables.count == candidate.text.count {
          let codes = syllables.map { t9DigitCode($0) }
          if let lengths = digitPartitionLengths(
               codes: codes, totalDigits: totalDigitCode),
             zip(lengths, codes).allSatisfy({
               $0 < $1.count
             }) {
            return 1
          }
          if syllables.count >= segments.count,
             zip(segments, syllables).enumerated()
               .allSatisfy({ index, pair in
                 let (segment, syllable) = pair
                 if segment == syllable
                   || syllable.hasPrefix(segment) {
                   return true
                 }
                 // 尾段补全: 前段全等, 末段只验码前缀
                 // (书堆 dui 码 384 吃满尾段 fu 码 38)。
                 return index == segments.count - 1
                   && t9DigitCode(syllable)
                     .hasPrefix(t9DigitCode(segment))
                   && zip(segments.dropLast(),
                          syllables.dropLast())
                     .allSatisfy { $0 == $1 }
               }) {
            return 1
          }
          // 单段尾段补全 (我们 wo'men 对段表 wo):
          // 首音节与段表全等即对齐。
          if segments.count == 1,
             syllables.first == segments.first {
            return 1
          }
        }
        return 4
      }
      // 长组字未核验全长句 (无注释组句) 不沉到单字
      // 后: 微信布局整句组在短词/单字前, 分区不拆。
      if segments.count >= 5, cls == 2,
         candidate.text.count >= segments.count {
        return 0
      }
      // 影子短词 (分段选词下一步, 长组字微信布局
      // 2-3 字组) 是对齐前缀词, 进简拼分区排单字
      // 前; 球队 qiu'dui 对 shu'fu 影子核验不过
      // (首音节异读), 不在此列照沉尾。
      if candidate.index == -4, candidate.text.count >= 2,
         isShadowPrefixWord(
           candidate, segments: segments,
           syllableCount: candidate.text.count) {
        return 1
      }
      // 部分覆盖: 精确/简拼前缀词、数字覆盖 C 档
      // 多字词。异读/未对齐 (class3/4/5) 一律尾分区。
      if cls == 2 { return 3 }
      if let tier = digitCoverageTier(
           candidate, totalDigits: totalDigitCode),
         tier == 3 {
        return 3
      }
      if candidate.index == -4,
         isShadowPrefixWord(
           candidate, segments: segments,
           syllableCount: candidate.text.count) {
        return 3
      }
      return 4
    }
    let partitionRanks = candidates.indices.map(partitionRank)
    // 门后稳定再分区 (277): 质量门 fillers/remainder
    // 重排与未触发直通都可能把分区打乱, 终局返回前
    // 按 rank 稳定重排 body; 置顶/常用语/相关 emoji
    // 特殊位原地不动 (气泡第一行非首位不被分区拆),
    // body 项填其余位置, 分区内保门后相对序。
    func partitionFinal(
      _ table: [CandidateSuggestion]
    ) -> [CandidateSuggestion] {
      func isSpecial(_ candidate: CandidateSuggestion) -> Bool {
        candidate.index == -1 || candidate.index == -2
          || isEmojiOrSymbolCandidate(candidate.text)
          || pinnedTexts.contains(candidate.text)
      }
      let body = table.enumerated().filter {
        !isSpecial($0.element)
      }
      let sortedBody = body.sorted {
        let rankA = offsetById[$0.element.id]
          .map { partitionRanks[$0] } ?? 4
        let rankB = offsetById[$1.element.id]
          .map { partitionRanks[$0] } ?? 4
        return rankA != rankB
          ? rankA < rankB : $0.offset < $1.offset
      }.map { $0.element }
      var result = table
      var bodyIndex = 0
      for index in result.indices
      where !isSpecial(result[index]) {
        result[index] = sortedBody[bodyIndex]
        bodyIndex += 1
      }
      return result
    }
    // 触发判定: 类序/桶序倒置、尾助词类内倒置、常用
    // 语压 class0、emoji 压中文精确、置顶不在头。
    var triggered = shortCodeMode
    // 强上下文码全覆盖候选不在 body 首位也触发 (262):
    // 上下文重排在管线前段, 后段学习/近期层可能把
    // intended 又压回去 (早上->好 被种子学习序压住),
    // 终局分区是最后一道, 在此按强上下文优先收口。
    if !contextStrongTexts.isEmpty,
       let firstBody = bodyOffsets.first,
       !contextStrongTexts.contains(candidates[firstBody].text),
       bodyOffsets.contains(where: {
         contextStrongTexts.contains(candidates[$0].text)
           && isCodeFullCoverage(candidates[$0], segments: segments)
       }) {
      triggered = true
    }
    // journal 强信号同理触发 (270): 强学习码全覆盖候选
    // 不在 body 首位 (被分级门/质量键/对齐子序压住) 也
    // 要终局收口, 否则同桶内序倒置无人触发重排。
    if !learnedStrongCounts.isEmpty,
       let firstBody = bodyOffsets.first,
       (learnedStrongCounts[candidates[firstBody].text] ?? 0) < 3,
       bodyOffsets.contains(where: {
         (learnedStrongCounts[candidates[$0].text] ?? 0) >= 3
           && isCodeFullCoverage(candidates[$0], segments: segments)
       }) {
      triggered = true
    }
    // 分区倒置必触发 (96 桶序单调但单字插简拼前)。
    if !triggered {
      var maxRank = -1
      for offset in bodyOffsets {
        if partitionRanks[offset] < maxRank {
          triggered = true
          break
        }
        maxRank = max(maxRank, partitionRanks[offset])
      }
    }
    let bodyBuckets = bodyOffsets.map(bucket)
    for i in bodyBuckets.indices where !triggered {
      for j in (i + 1)..<bodyBuckets.count
      where bodyBuckets[i] > bodyBuckets[j] {
        triggered = true
        break
      }
    }
    if !triggered, segments.count >= 2 {
      // 同桶覆盖倒置也触发 (所有模式, 窄模式同理): (每次 2 段压每次更新 4 段):
      // 前面出现短覆盖、后面有同桶长覆盖即倒置。尾助词
      // 领衔项覆盖吃满段数, 不会被这条误触发打乱。
      var minCoverageByBucket: [Int: Int] = [:]
      for offset in bodyOffsets {
        let b = bucket(offset)
        let coverage = candidateCoverageLength(
          candidates[offset], segments: segments)
        if let seen = minCoverageByBucket[b], coverage > seen {
          triggered = true
          break
        }
        minCoverageByBucket[b] = min(
          minCoverageByBucket[b] ?? coverage, coverage)
      }
    }
    if !triggered, !qualityKeys.isEmpty {
      // 常用句质量倒置也触发: 同桶内靠前候选质量键
      // 差于靠后候选 (血症压谢谢你/经三排第三压竟然
      // 排第三), 不靠其他倒置顺带重排。
      var worstKeyByBucket: [Int: [Int]] = [:]
      for offset in bodyOffsets {
        guard let key = qualityKeys[offset] else { continue }
        let b = bucket(offset)
        if let worst = worstKeyByBucket[b],
           key.lexicographicallyPrecedes(worst) {
          triggered = true
          break
        }
        if let worst = worstKeyByBucket[b] {
          if worst.lexicographicallyPrecedes(key) {
            worstKeyByBucket[b] = key
          }
        } else {
          worstKeyByBucket[b] = key
        }
      }
    }
    if !triggered, segments.count >= 2 {
      // 类内子序倒置也触发 (所有模式):: 尾助词领衔 (勺把在少吧
      // 前), 以及 class2 内未核验全长句须在精确前缀
      // 前 (只有截图>只有、拼音兰>拼音, 旧终局不变量;
      // 未核验全长仍在 class0/1 已核验之后)。
      var seenNonLeadClass: Set<Int> = []
      var seenNonDefaultClass0 = false
      var seenClass2Prefix = false
      for offset in bodyOffsets {
        guard let cls = effectiveClass(offset) else { continue }
        if cls == 2 {
          if isUnverifiedFullLength(
            candidates[offset], segments: segments) {
            if seenClass2Prefix {
              triggered = true
              break
            }
          } else {
            seenClass2Prefix = true
          }
          continue
        }
        guard cls == 0 || cls == 1 else { continue }
        if fullSyllableDefault, cls == 0 {
          // 与段表 (默认切分) 逐音节全等的 exact 须在
          // class0 组头: 显示切分=首候选读音不变量。
          // 替代切分 exact 只进组不领衔 (黛比你好之于
          // dai'bing'gan、对岸之于 fu'hao)。
          if normalizedAnnotationSyllables(
               candidates[offset].subtitle) == segments,
             isExactFullCoverageCandidate(
               candidates[offset], segments: segments) {
            if seenNonDefaultClass0 {
              triggered = true
              break
            }
          } else {
            seenNonDefaultClass0 = true
          }
        }
        if isTailParticleLead(
          candidates[offset], segments: segments,
          candidateClass: cls) {
          if seenNonLeadClass.contains(cls) {
            triggered = true
            break
          }
        } else {
          seenNonLeadClass.insert(cls)
        }
      }
    }
    if !triggered, hasClass0,
       let firstClass0 = classes.firstIndex(of: 0) {
      if phraseOffsets.contains(where: { $0 < firstClass0 })
        || candidates.indices.contains(where: {
          isEmoji($0) && $0 < firstClass0
        }) {
        triggered = true
      }
    }
    if !triggered, !pinnedOffsets.isEmpty,
       pinnedOffsets.first != 0 {
      triggered = true
    }
    if !triggered, !emojiOffsets.isEmpty {
      // emoji 不在第一行非首位 (打头或沉在词组后)
      // 都触发重插; 已在 2-4 位不扰动冻结序。
      let emojiPositions = emojiOffsets
      if emojiPositions.contains(where: { $0 == 0 || $0 > 3 }) {
        triggered = true
      }
    }
    if !triggered, !fullMode {
      // 窄模式 emoji 打头 (在首个汉字候选之前) 纠正。
      if let firstHan = candidates.firstIndex(where: {
        hasHanCandidateText($0.text) && $0.index != -1
      }), candidates[..<firstHan].contains(where: {
        $0.index == -2 || isEmojiOrSymbolCandidate($0.text)
      }) {
        triggered = true
      }
    }
    guard triggered else {
      return partitionFinal(
        applyExpandedFrontQualityGate(candidates))
    }
    let sortedBody = bodyOffsets.sorted {
      // 分区 rank 主键 (277), bucket 只作分区内序。
      let rankA = partitionRanks[$0], rankB = partitionRanks[$1]
      if rankA != rankB { return rankA < rankB }
      let a = bucket($0), b = bucket($1)
      if a != b { return a < b }
      // 单字分区内: 首段对齐单字 (书 shu) 在同码
      // 异读单字 (求 qiu) 前, 再生僻沉底。
      if rankA == 2 {
        func singleAligned(_ offset: Int) -> Bool {
          let syllables = normalizedAnnotationSyllables(
            candidates[offset].subtitle)
          return syllables.contains {
            $0 == segments.first
              || t9DigitCode($0) == totalDigitCode
          }
        }
        let alignedA = singleAligned($0)
        let alignedB = singleAligned($1)
        if alignedA != alignedB { return alignedA }
        func singleLevel(_ offset: Int) -> Int {
          guard let character = candidates[offset].text.first
          else { return 3 }
          switch gb2312Level(character) {
          case 1: return 0
          case 2: return 1
          case 0: return 2
          default: return 3
          }
        }
        let levelA = singleLevel($0), levelB = singleLevel($1)
        if levelA != levelB { return levelA < levelB }
      }
      // 强上下文码全覆盖候选同桶优先 (262, 见 bucket
      // 晋升注): 只在同桶内排, 覆盖不同时仍先比覆盖
      // 的口径由晋升判据保证 (晋升者必吃满段数)。
      if a == 0 {
        let strongA = contextStrongTexts.contains(candidates[$0].text)
        let strongB = contextStrongTexts.contains(candidates[$1].text)
        if strongA != strongB { return strongA }
        // journal 强信号同桶优先 (270): 同码选 >=3 次的码
        // 全覆盖候选排 exact 桶头 (按 count 降序), 不被
        // 质量键/段表对齐子序压回; 强上下文仍在它之前。
        let learnedA = isCodeFullCoverage(
          candidates[$0], segments: segments)
          ? (learnedStrongCounts[candidates[$0].text] ?? 0) : 0
        let learnedB = isCodeFullCoverage(
          candidates[$1], segments: segments)
          ? (learnedStrongCounts[candidates[$1].text] ?? 0) : 0
        let learnedStrongA = learnedA >= 3
        let learnedStrongB = learnedB >= 3
        if learnedStrongA != learnedStrongB { return learnedStrongA }
        if learnedStrongA, learnedA != learnedB {
          return learnedA > learnedB
        }
      }
      // 已分段影子短词优先于同桶整句 (分段选词的
      // 下一步是选下一段短词); 仅 -4 影子来源, 普通
      // 前缀词 (垃圾) 不在此列, 照覆盖降序沉到整句后。
      if hasCommittedPrefix, segments.count <= 4 {
        let shadowA = candidates[$0].index == -4
        let shadowB = candidates[$1].index == -4
        if shadowA != shadowB { return shadowA }
      }
      if segments.count >= 2 {
        // 类内先比覆盖长度 (长覆盖先, 覆盖单调: 任一类
        // 内短前缀不许压长全长, 学习/近期/上下文只能在
        // 同覆盖内排), 再比子序: class0/1 尾助词领衔;
        // class2 未核验全长句在精确前缀前。其余类内稳定
        // 保原序 (学习/分级等同覆盖序不被终局打乱)。
        let coverageA = candidateCoverageLength(
          candidates[$0], segments: segments)
        let coverageB = candidateCoverageLength(
          candidates[$1], segments: segments)
        if coverageA != coverageB { return coverageA > coverageB }
        // 常用句保底: 同桶同覆盖全覆盖组内先比质量键
        // (高频分解/句首助词拼凑), 再比段表对齐子序
        // ——对齐本身不是常用度证据, 血症对齐 xie'zheng
        // 不压谢谢你, 经三排第三对齐不压竟然排第三。
        // 学过豁免无键, 与有键者比较时不靠质量挪位。
        if let keyA = qualityKeys[$0], let keyB = qualityKeys[$1],
           keyA != keyB {
          return keyA.lexicographicallyPrecedes(keyB)
        }
        func subrank(_ offset: Int) -> Int {
          let cls = effectiveClass(offset) ?? 2
          if cls <= 1 {
            // 整音节全覆盖 (men'de'chao'hua) 压简拼切
            // 分逐段全等 (me'me'da'hao'hua 么么哒好
            // 话): 同 class0 同覆盖时完整匹配优先,
            // 否则简拼变体靠引擎序/分级占首位、默认
            // 口径与首选不一致。用户锁定简拼段时
            // fullSyllableDefault 关, 不越其选择。
            if fullSyllableDefault, cls == 0 {
              // 段表对齐 exact 组头 (显示=首候选读音),
              // 替代切分 exact/default 随后, 尾助词再后。
              // 非 A 对齐 exact 不占组头 (起获不压死活),
              // 与替代 exact 同子序靠分级门序保序。
              if normalizedAnnotationSyllables(
                   candidates[offset].subtitle) == segments,
                 isExactFullCoverageCandidate(
                   candidates[offset], segments: segments),
                 pinnedTexts.contains(candidates[offset].text)
                   || exemptTexts.contains(
                     candidates[offset].text)
                   || tierOf(candidates[offset].text) == .a
                   || !(2...3).contains(
                     candidates[offset].text.count) {
                return 0
              }
              if isDefaultFullSyllableCandidate(
                   candidates[offset], segments: segments)
                   || isExactFullCoverageCandidate(
                     candidates[offset], segments: segments) {
                return 1
              }
            }
            return isTailParticleLead(
              candidates[offset], segments: segments,
              candidateClass: cls) ? 2 : 3
          }
          if cls == 2 {
            return isUnverifiedFullLength(
              candidates[offset], segments: segments) ? 0 : 1
          }
          return 0
        }
        let subA = subrank($0), subB = subrank($1)
        if subA != subB { return subA < subB }
      }
      if shortCodeMode, a == 0 {
        let extremeA = candidates[$0].text.count == 1
          && extremeSingleOf(candidates[$0].text)
        let extremeB = candidates[$1].text.count == 1
          && extremeSingleOf(candidates[$1].text)
        if extremeA != extremeB { return extremeA }
      }
      return $0 < $1
    }.map { candidates[$0] }
    var result: [CandidateSuggestion] = []
    result += pinnedOffsets.map { candidates[$0] }
    let phrase = phraseOffsets.map { candidates[$0] }
    if !hasClass0 { result += phrase }
    var assembled = sortedBody
    if !emojiOffsets.isEmpty {
      let class0Count = bodyOffsets.filter {
        effectiveClass($0) == 0
      }.count
      // 相关 emoji 第一行非首位: class0 组内至多排在
      // 第 3 个精确之后; 无 class0 时排在至多 3 个
      // 最优中文候选之后, 永不首位 (有中文时)。
      let insertAt = hasClass0
        ? min(3, class0Count)
        : min(3, assembled.count)
      assembled.insert(
        contentsOf: emojiOffsets.map { candidates[$0] },
        at: min(max(insertAt, assembled.isEmpty ? 0 : 1),
                assembled.count))
    }
    if hasClass0, !phrase.isEmpty {
      // 常用语排 class0 组之后 (emoji 插在组内时跟在
      // 最后一个 class0 之后)。
      if let lastClass0 = assembled.lastIndex(where: {
        candidateClass(
          $0, segments: segments,
          fullSyllableDefault: fullSyllableDefault,
          remainingKeys: remainingKeys) == 0
      }) {
        assembled.insert(
          contentsOf: phrase, at: lastClass0 + 1)
      } else {
        assembled = phrase + assembled
      }
    }
    result += assembled
    if !fullMode {
      result = ensureEmojiAfterChinese(result)
    }
    return partitionFinal(
      applyExpandedFrontQualityGate(result))
  }

  /// 显示序评测入口 (2026-12-25 评测盲区: 质量页只读
  /// librime 原始序, 显示层分区修得再多指标纹丝不动,
  /// 230 与 229 原始 Top1 只差数据集换例)。与真机
  /// syncContext 同序的确定性层: 全拼分区 -> 词库
  /// 分级门 -> 准入门 -> 生僻降权 -> emoji 沉底 ->
  /// 终局类分区。个人状态层不含 (学习/置顶/上下文/
  /// 近期/触点/常用语/影子短词/emoji 联想): 评测测
  /// 冷启动显示序, 豁免名单为空, 与真机差异只剩
  /// 个人状态, 锚点例 (每次更新/是不是/美容的等)
  /// 必须与真机一致。设置 App 与键盘扩展共用此函数,
  /// 不许评测侧另写一份分区逻辑。
  /// build-239 口径修正 (display-v2-device): 评测喂
  /// 真机形态——数字码 + 引擎原始 preedit (数字码
  /// 段), 不再把数据集 pinyin 拼成字母 preedit 喂
  /// 分区 (字母路径 238 的 .8658 是评测特供口径,
  /// 真机数字段分区当时是 no-op; 新口径数字会降,
  /// 是新基线, 不与 display-v1 历史比)。调用方传
  /// 引擎实测 preedit + 高亮标志; 没传时按 pinyin
  /// 音节码长把 inputDigits 切成数字段模拟真机段
  /// 形态 (单测/无引擎路径), 仍不喂字母段。
  /// 返回 (显示序候选, 分级表是否加载到)。
  /// 评测导出诊断: 前十候选逐个 class/覆盖/index/
  /// 注释, 真机再现时一份导出分清窄模式/豁免/旧版,
  /// 不用猜 (build-236 垃圾后院排查教训)。诊断的
  /// 切分与分区同源 (displaySegments 转数字段),
  /// 不再按数据集 pinyin 判类装精确。
  public static func evaluationCandidateDiagnostics(
    _ candidates: [CandidateSuggestion], preedit: String
  ) -> [String] {
    let segments = displaySegments(
      preedit: preedit, candidates: candidates).segments
    return candidates.prefix(10).map { candidate in
      let cls = candidateClass(candidate, segments: segments)
        .map { String($0) } ?? "special"
      let coverage = candidateCoverageLength(
        candidate, segments: segments)
      return "\(candidate.text):class\(cls)"
        + "/cov\(coverage)/idx\(candidate.index)"
        + "/sub=\(candidate.subtitle ?? "")"
        + "/seg=\(segments.joined(separator: "'"))"
    }
  }

  /// 无引擎实测 preedit 时的真机形态模拟: 按数据集
  /// pinyin 音节的 T9 码长切 inputDigits 成数字段
  /// (mei ci geng xin -> 634 24 4364 946; c d -> 2 3)。
  /// 码长对不上 (简拼例 input 短于全拼码) 时退回整串
  /// 数字, 分区走无空格精确切分/码类比较兜底。
  static func deviceDigitPreedit(
    inputDigits: String, pinyin: String
  ) -> String {
    let syllables = pinyin.split(separator: " ")
      .map { String($0) }.filter { !$0.isEmpty }
    guard !syllables.isEmpty else { return inputDigits }
    var segments: [String] = []
    var rest = inputDigits[...]
    for syllable in syllables {
      let length = min(syllable.count, rest.count)
      guard length > 0 else { return inputDigits }
      segments.append(String(rest.prefix(length)))
      rest = rest.dropFirst(length)
    }
    return rest.isEmpty
      ? segments.joined(separator: " ") : inputDigits
  }

  /// 评测开始前预载分级表一次 (循环内每例调用靠
  /// 失败缓存兜底, 这里显式一次更清楚)。
  @discardableResult
  public static func preloadTierTableForEvaluation() -> Bool {
    DictTierStore.shared.preloadSynchronouslyForEvaluation()
  }

  public static func displayOrderedCandidatesForEvaluation(
    _ raw: [CandidateSuggestion], inputDigits: String,
    pinyin: String, preedit: String? = nil
  ) -> (candidates: [CandidateSuggestion], tierTableLoaded: Bool) {
    let devicePreedit = preedit.flatMap {
      $0.isEmpty ? nil : $0
    } ?? deviceDigitPreedit(
      inputDigits: inputDigits, pinyin: pinyin)
    let segments = displaySegments(
      preedit: devicePreedit, candidates: raw).segments
    let tierLoaded = DictTierStore.shared
      .preloadSynchronouslyForEvaluation()
    var ordered = rankFullPinyinCandidates(
      raw, remainingInput: inputDigits,
      preedit: devicePreedit.isEmpty ? nil : devicePreedit,
      exemptWords: { [] })
    ordered = applyDictTierGate(
      ordered, remainingInput: inputDigits, expanded: false,
      exemptWords: [],
      tierOf: { DictTierStore.shared.tier(of: $0) },
      segments: segments)
    ordered = applyAdmissionGate(
      ordered, exemptWords: [],
      level: { gb2312Level($0) }, segments: segments)
    ordered = demoteRareCandidates(
      ordered, exemptWords: [],
      level: { gb2312Level($0) }, segments: segments)
    ordered = sinkEmojiCandidates(ordered)
    if !devicePreedit.isEmpty {
      ordered = enforceFullCoverageBeforePrefix(
        ordered, preedit: devicePreedit)
    }
    return (ordered, tierLoaded)
  }

  /// 终局类分区别名 (语义同上, 新调用点用此名)。
  static func finalCandidateClassPartition(
    _ candidates: [CandidateSuggestion], preedit: String,
    pinnedTexts: Set<String> = [],
    remainingKeys: String? = nil,
    exemptTexts: Set<String> = []
  ) -> [CandidateSuggestion] {
    enforceFullCoverageBeforePrefix(
      candidates, preedit: preedit, pinnedTexts: pinnedTexts,
      remainingKeys: remainingKeys, exemptTexts: exemptTexts)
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
          segments.count >= candidate.text.count
            || (segments.count == 1
              && segments.first.map(isDigitSegment) == true)
    else { return false }
    // 注释归一解析 (去括号/声调/大小写): ［da］qing1
    // 与 da qing 同判; 无注释仍不算已核验全拼。
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard syllables.count == candidate.text.count
    else { return false }
    // 无空格数字串: 注释码拼串是输入数字前缀即
    // 精确前缀 (我感觉 wo'gan'jue 码 96426583 是
    // 28 位输入前缀); 码拼串与输入全等是整段词。
    if segments.count == 1, let only = segments.first,
       isDigitSegment(only) {
      let codes = syllables.map { t9DigitCode($0) }.joined()
      return only.hasPrefix(codes)
    }
    guard segments.count >= candidate.text.count
    else { return false }
    // 数字段比 T9 码、字母段比音节, 同一核验口径
    // (旧口径数字段比音节全灭, 前缀词组整组进
    // 未核验沉单字后)。
    return zip(segments, syllables).allSatisfy { segment, syllable in
      isDigitSegment(segment)
        ? t9DigitCode(syllable) == segment
        : syllable == segment
    }
  }

  /// 影子短词收集核验 (展开填充放宽, 审计 6): 候选
  /// 来自"前 N 段前缀"的影子查询, 来源本身即核验;
  /// 字数须等于查询音节数。注释归一后任一段异读仍
  /// 拒 (我说 wo'shuo 不进 wo'shi); 注释缺失/只注
  /// 部分音节时按来源+字数接受, 不再因无注释把
  /// 打/打清单/打清单给这类起始段词全滤掉。
  static func isShadowPrefixWord(
    _ candidate: CandidateSuggestion, segments: [String],
    syllableCount: Int
  ) -> Bool {
    guard candidate.text.count == syllableCount,
          segments.count >= syllableCount,
          hasHanCandidateText(candidate.text),
          !isNonHanAdmissionTail(candidate.text)
    else { return false }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    let paired = min(syllables.count, syllableCount)
    for i in 0..<paired {
      let segment = segments[i]
      let syllable = syllables[i]
      // 数字段比码 (段是码前缀=简拼段对齐), 字母段
      // 音节须以段为前缀 (c->chi 对齐, wo'shuo 对
      // wo'shi 的 shuo 不以 shi 为前缀仍拒)。
      // 九键同码异读单字: 默认段 ruo 与 intended suo
      // 同码 786, 影子前缀查询本就按码查, 单字核验
      // 认同码不认选定读法 (suo'pin'yin 无锁根因)。
      let aligned = isDigitSegment(segment)
        ? t9DigitCode(syllable).hasPrefix(segment)
        : syllable.hasPrefix(segment)
          || (syllableCount == 1
            && t9DigitCode(syllable) == t9DigitCode(segment))
      if !aligned { return false }
    }
    return true
  }

  /// 简拼段对齐前缀词: 每段是对应注释音节的前缀
  /// (声母或部分拼音), 且至少一段非全等 (全等走
  /// isExactPrefixWord)。通用类, 不限某个切分。
  static func isAbbreviationAlignedPrefixWord(
    _ candidate: CandidateSuggestion, segments: [String]
  ) -> Bool {
    guard candidate.text.count >= 2, candidate.text.count <= 5,
          segments.count >= candidate.text.count
            || (segments.count == 1
              && segments.first.map(isDigitSegment) == true)
    else { return false }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard syllables.count == candidate.text.count else { return false }
    // 无空格数字串简拼对齐: 输入前 N 位数字逐个是
    // 对应音节码首位 (声母键), 且输入长于词长。
    if segments.count == 1, let only = segments.first,
       isDigitSegment(only) {
      guard only.count > candidate.text.count else {
        return false
      }
      return zip(only, syllables).allSatisfy { digit, syllable in
        t9DigitCode(syllable).first == digit
      }
    }
    guard segments.count >= candidate.text.count
    else { return false }
    return zip(segments, syllables).allSatisfy { segment, syllable in
      isDigitSegment(segment)
        ? t9DigitCode(syllable).hasPrefix(segment)
        : syllable.hasPrefix(segment)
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
    old: [CandidateSuggestion], new: [CandidateSuggestion],
    preedit: String? = nil,
    pinnedTexts: Set<String> = [],
    exemptTexts: Set<String> = []
  ) -> [CandidateSuggestion] {
    guard !old.isEmpty else {
      return preedit.map {
        enforceFullCoverageBeforePrefix(
          new, preedit: $0, pinnedTexts: pinnedTexts,
          exemptTexts: exemptTexts)
      } ?? new
    }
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
    let merged = kept + additions
    // 冻结只保类内序: 迟到的精确候选经终局分区插回
    // 精确组, 不许被旧表前缀词冻结压在尾部; 类内
    // 相对序仍是已显示序, 不跳动。
    return preedit.map {
      enforceFullCoverageBeforePrefix(
        merged, preedit: $0, pinnedTexts: pinnedTexts,
        exemptTexts: exemptTexts)
    } ?? merged
  }

  /// 281 前排冻结 (1+4 之 4): 迟到影子/纠错/
  /// 续抓合并不得改变已显示前 5 的相对序, 新增
  /// 项只能进前排之后 (展开尾部可补充); 例外:
  /// 真正高质量完整拼音整句可插入正确前排。
  /// 现有 stabilizedMerge 只保类内序、终局分区
  /// 跨类搬动前排, freezeVisibleFront(8) 后又过
  /// 分区同样搬动——本函数是合并终局最后一道,
  /// 只重排已过分区/准入的成员, 冻结后不再分区。
  /// 高质量整句判据复用现有层, 不新造排序规则:
  /// >=3 字汉字 + candidateClassBucket<=1 (class0
  /// exact 全覆盖, 或 class3 >=4 字同码全长纠错
  /// 句组, 与终局分区前排桶同口径) 或智能纠错
  /// 整句 (index=-3 且 >=4 字且注释音节吃满字数:
  /// 纠错候选捕获时已验全覆盖一位编辑变体码,
  /// 天气怎么样类错码整句靠它进前排, bucket 对
  /// 变体码恒判异读尾不能用), 且
  /// commonSentenceQualityKey 非 junk。插入位置
  /// 认新表序相对前排成员的落点 (新表排第几就
  /// 插第几), 前排成员相对序恒旧序; 282 例外
  /// 扩到已在前排的高质量句: 首波补位先把
  /// 符号栏放进前排第 3, idle 全读法新表把它
  /// 排第 1, 旧冻结只认新增句会把补位时的
  /// 临时序定格、idle 反比 281 回退 (rank3
  /// vs 1)。已显示高质量句可按新表序上升到
  /// 正确落点, 非高质量前排相对序不变。例外
  /// 至多 3 句 (整句组封顶同布局口径), 其余新增项
  /// 按新表序排前排之后。旧前排成员被合并摘除
  /// 时不复活 (准入/抑制结果不回滚)。
  static func freezeFrontFive(
    old: [CandidateSuggestion], new: [CandidateSuggestion],
    preedit: String, remainingKeys: String? = nil,
    exemptTexts: Set<String> = [],
    tierOf: (String) -> DictTier = {
      DictTierStore.shared.tier(of: $0)
    },
    highFreqOf: (String) -> Bool = {
      DictTierStore.shared.isHighFreq($0)
    }
  ) -> [CandidateSuggestion] {
    guard old.count > 1, !new.isEmpty else { return new }
    let newByText = Dictionary(
      new.map { ($0.text, $0) },
      uniquingKeysWith: { first, _ in first })
    var oldFront: [CandidateSuggestion] = []
    var oldFrontTexts = Set<String>()
    for candidate in old.prefix(5) {
      if let fresh = newByText[candidate.text],
         oldFrontTexts.insert(candidate.text).inserted {
        oldFront.append(fresh)
      }
    }
    guard !oldFront.isEmpty else { return new }
    let segments = displaySegments(
      preedit: preedit, candidates: new).segments
    var highMemo: [String: Bool] = [:]
    var tierMemo: [String: DictTier] = [:]
    func isHighQualitySentence(
      _ candidate: CandidateSuggestion
    ) -> Bool {
      guard candidate.text.count >= 3,
            candidate.index != -1, candidate.index != -2,
            hasHanCandidateText(candidate.text),
            !isEmojiOrSymbolCandidate(candidate.text)
      else { return false }
      let bucket = candidateClassBucket(
        candidate, segments: segments,
        exemptWords: exemptTexts, tierOf: tierOf)
      let correctionSentence = candidate.index == -3
        && candidate.text.count >= 4
        && normalizedAnnotationSyllables(
          candidate.subtitle).count == candidate.text.count
      guard bucket <= 1 || correctionSentence else {
        return false
      }
      return commonSentenceQualityKey(
        candidate, tierOf: tierOf, highFreqOf: highFreqOf,
        highMemo: &highMemo, tierMemo: &tierMemo) == [0]
    }
    var front: [CandidateSuggestion] = []
    var frontTexts = Set<String>()
    var oldFrontQueue = oldFront
    var insertedSentences = 0
    for candidate in new {
      if oldFrontTexts.contains(candidate.text) {
        // 282: 已在前排的高质量句在新表里上升
        // (不是队首) 时按新表落点先行, 不被
        // 首波补位的临时序定格; 其余前排成员
        // 按旧序逐个落位 (新表只定落点槽位,
        // 不定成员相对序)。
        if insertedSentences < 3,
           oldFrontQueue.first?.text != candidate.text,
           !frontTexts.contains(candidate.text),
           isHighQualitySentence(candidate),
           frontTexts.insert(candidate.text).inserted {
          oldFrontQueue.removeAll {
            $0.text == candidate.text
          }
          front.append(candidate)
          insertedSentences += 1
        } else if !oldFrontQueue.isEmpty {
          let member = oldFrontQueue.removeFirst()
          if frontTexts.insert(member.text).inserted {
            front.append(member)
          }
        }
      } else if insertedSentences < 3,
                isHighQualitySentence(candidate),
                frontTexts.insert(candidate.text).inserted {
        front.append(candidate)
        insertedSentences += 1
      }
    }
    // 旧前排成员在新表全缺席时 front 只剩例外
    // 句: 仍按上法拼 (成员摘除不复活)。
    return front + new.filter {
      !frontTexts.contains($0.text)
    }
  }

  /// 分组插入合并 (主条, 2026-12-24 微信规格): 已显示
  /// 项相对序冻结, 异步影子词按组 (5/4/3/2 字) 插入
  /// 单字/emoji 组之前, 不许整句→单字→我希望的/我希望
  /// 这种倒置; emoji 永远绝对尾。展开态另有快照冻结,
  /// 不受插入影响。
  static func groupedInsertMerge(
    old: [CandidateSuggestion], new: [CandidateSuggestion],
    preedit: String? = nil,
    pinnedTexts: Set<String> = [],
    exemptTexts: Set<String> = []
  ) -> [CandidateSuggestion] {
    guard !old.isEmpty else {
      return preedit.map {
        enforceFullCoverageBeforePrefix(
          new, preedit: $0, pinnedTexts: pinnedTexts,
          exemptTexts: exemptTexts)
      } ?? new
    }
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
    // 按组稳定合并: 已显示项组内相对序不变, 新增项
    // 进所属组尾 (整句新增不许落在 2 字组后、单字
    // 新增进单字组尾)。已显示表本身分组倒置时
    // (整句在单字后/生僻单字在常用单字前, 真机
    // 展开表) 同步修复组序并按上限封顶——封顶是
    // 最大值不是配额, 不为凑数填垃圾; 分组正常时
    // 不删已显示项、不挪位置。相关 emoji 已显示项
    // 沿用前项组别不被沉尾, 新增 emoji 绝对尾。
    func singleRank(_ candidate: CandidateSuggestion) -> Int {
      guard candidate.text.count == 1,
            let character = candidate.text.first,
            let level = gb2312Level(character)
      else { return 0 }
      return level == 1 ? 0 : (level == 2 ? 1 : 2)
    }
    var keptRanks: [Int] = []
    var lastRank = 0
    for candidate in kept {
      if isEmojiOrSymbolCandidate(candidate.text) {
        keptRanks.append(lastRank)
      } else {
        lastRank = groupRank(candidate)
        keptRanks.append(lastRank)
      }
    }
    let keptSingles = kept.filter { groupRank($0) == 5 }
    let repair = zip(keptRanks, keptRanks.dropFirst())
      .contains { $0 > $1 }
      || zip(keptSingles, keptSingles.dropFirst()).contains {
        singleRank($0) > singleRank($1)
      }
    struct MergeItem {
      let candidate: CandidateSuggestion
      let rank: Int
      let single: Int
      let isAddition: Bool
      let offset: Int
    }
    var items: [MergeItem] = kept.enumerated().map {
      MergeItem(
        candidate: $0.element, rank: keptRanks[$0.offset],
        single: singleRank($0.element),
        isAddition: false, offset: $0.offset)
    }
    for (offset, candidate) in new.enumerated()
    where !keptTexts.contains(candidate.text) {
      items.append(MergeItem(
        candidate: candidate, rank: groupRank(candidate),
        single: singleRank(candidate),
        isAddition: true, offset: offset))
    }
    items.sort {
      if $0.rank != $1.rank { return $0.rank < $1.rank }
      if $0.single != $1.single { return $0.single < $1.single }
      if $0.isAddition != $1.isAddition {
        return !$0.isAddition
      }
      return $0.offset < $1.offset
    }
    if repair {
      // 上限封顶 (最大值): 整句<=3、5字<=2、4字<=4、
      // 3字<=12、2字<=12、单字<=12, 超出的是倒置表
      // 尾部多余整句/垃圾组, 摘除不沉单字后。
      let caps = [0: 3, 1: 2, 2: 4, 3: 12, 4: 12, 5: 12]
      var counts: [Int: Int] = [:]
      items = items.filter { item in
        guard let cap = caps[item.rank] else { return true }
        let count = (counts[item.rank] ?? 0) + 1
        counts[item.rank] = count
        return count <= cap
      }
    }
    let merged = items.map { $0.candidate }
    // 分组插入后过终局窄分区: class3/4 新增词沉尾,
    // 微信分组 (桶0) 内部序不动。
    return preedit.map {
      enforceFullCoverageBeforePrefix(
        merged, preedit: $0, pinnedTexts: pinnedTexts,
        exemptTexts: exemptTexts)
    } ?? merged
  }

  static func subtitleSyllableCount(_ subtitle: String?) -> Int? {
    let count = normalizedAnnotationSyllables(subtitle).count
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
    // 数字段转字母段: 整句对齐/短词核验/分级分区
    // 共用同一口径, 不再拿数字段比注释音节全灭。
    let segments = displaySegments(
      segments: segments, candidates: exact + prefixWords)
    // 段表够长 (>=5) 时段数权威; 无空格数字串转
    // 不出只剩 1 段时不许把调用方有效段数压回 1
    // (长组字判定/整句全覆盖全灭的真机根因)。
    let remainingSegments = segments.count >= 5
      ? segments.count
      : max(remainingSegments, segments.count)
    guard isLongComposition(remainingSegments: remainingSegments)
    else { return exact }
    // 准入尾沉底 (审计 3, 旧展开垃圾过滤改沉不删):
    // 有汉字候选时非汉字准入尾 (CaSO₄·2H₂O/8/HCl)
    // 不进整句/词组/单字任何一组, 沉展开绝对尾,
    // 主条同样沉尾不删 (仍可达)。B超/T恤含汉字不沉。
    let hasHanCandidate = (exact + prefixWords).contains {
      hasHanCandidateText($0.text)
    }
    var admissionTail: [CandidateSuggestion] = []
    if hasHanCandidate {
      var tailSeen = Set<String>()
      for candidate in exact + prefixWords
      where isNonHanAdmissionTail(candidate.text)
        && tailSeen.insert(candidate.text).inserted {
        admissionTail.append(candidate)
      }
    }
    var exact = hasHanCandidate
      ? exact.filter { !isNonHanAdmissionTail($0.text) } : exact
    var prefixWords = hasHanCandidate
      ? prefixWords.filter { !isNonHanAdmissionTail($0.text) }
      : prefixWords
    // 词库分级分区 (2026-12-24): A/B -> C -> D 稳定
    // 分区后再进长度分组封顶, C 词组内沉底、D 主条
    // 摘除/展开沉尾; 学过词豁免, 组内相对序不变。
    exact = dictTierPartitionForLayout(
      exact, expanded: expanded, exemptWords: exemptWords,
      segments: segments)
    prefixWords = dictTierPartitionForLayout(
      prefixWords, expanded: expanded, exemptWords: exemptWords,
      segments: segments)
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
    // 整音节影子整句 (jiu'de'wen'ti 4 音节对简拼切分
    // 5 段) 音节数少于段数, isFullCoverage 按段数判
    // 会漏掉它、words 组又当未核验摘除; 默认整音节
    // 全覆盖候选同属整句组。
    let fulls = exact.filter {
      isFullCoverageCandidate($0, remainingSegments: remainingSegments)
        || isDefaultFullSyllableCandidate($0, segments: segments)
        || isExactFullCoverageCandidate($0, segments: segments)
    }
    func annotationSyllables(_ candidate: CandidateSuggestion) -> [String] {
      normalizedAnnotationSyllables(candidate.subtitle)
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
      // 默认整音节全覆盖 (注释码拼串与输入全等、音节
      // 数少于简拼段数) 是精确对齐且精确段数按段数
      // +1 计, 压过简拼对齐整句 (客户的问题 k 段简
      // 拼、其余 4 段精确) 与简拼切分逐段全等整句
      // (me'me'da'hao'hua 么么哒好话逐段全等记 5,
      // 整音节句记 6): 完整匹配优先于简拼, 否则整句
      // 组封顶 3 被简拼变体填满、整音节句被词组核验
      // 当异读丢弃 (们的变化实测)。
      if isDefaultFullSyllableCandidate(
        candidate, segments: segments)
        || isExactFullCoverageCandidate(
          candidate, segments: segments) {
        return (true, segments.count + 1)
      }
      guard !segments.isEmpty else { return (false, 0) }
      // 无空格数字串: 注释码拼串与输入全等/互为
      // 前缀即对齐整句, 精确段数按音节数计。
      if segments.count == 1, let only = segments.first,
         isDigitSegment(only) {
        let codes = syllables.map { t9DigitCode($0) }.joined()
        guard !codes.isEmpty,
              codes == only || only.hasPrefix(codes)
                || codes.hasPrefix(only)
        else { return (false, 0) }
        return (true, syllables.count)
      }
      guard syllables.count >= segments.count else {
        return (false, 0)
      }
      var exact = 0
      for (segment, syllable) in zip(segments, syllables) {
        if isDigitSegment(segment) {
          let code = t9DigitCode(syllable)
          if code == segment {
            exact += 1
          } else if !code.hasPrefix(segment) {
            return (false, exact)
          }
        } else if syllable == segment {
          exact += 1
        } else if !syllable.hasPrefix(segment) {
          return (false, exact)
        }
      }
      return (true, exact)
    }
    // 常用句保底 (2026-12-27): 整句组封顶 3 的入选
    // 先比对齐分, 同分再比常用句质量键, 最后引擎序
    // ——经三排第三对齐段表不该把竟然排第三挤出整句
    // 组后被布局摘除 (展开深页也找不到)。学过豁免
    // 质量键置最前, 不被拼凑句挤出。质量键只算对齐
    // 整句 (通常 <=20 句), 子串判定 memo 共享。
    var layoutHighMemo: [String: Bool] = [:]
    var layoutTierMemo: [String: DictTier] = [:]
    let alignedSentences = fulls.enumerated()
      .map { (offset: $0.offset, candidate: $0.element,
              score: sentenceScore($0.element)) }
      .filter { $0.score.aligned }
      .map { item in
        (offset: item.offset, candidate: item.candidate,
         score: item.score,
         quality: exemptWords.contains(item.candidate.text)
           ? [Int.min]
           : commonSentenceQualityKey(
             item.candidate,
             tierOf: { DictTierStore.shared.tier(of: $0) },
             highFreqOf: { DictTierStore.shared.isHighFreq($0) },
             highMemo: &layoutHighMemo,
             tierMemo: &layoutTierMemo))
      }
      .sorted {
        if $0.score.exact != $1.score.exact {
          return $0.score.exact > $1.score.exact
        }
        if $0.quality != $1.quality {
          return $0.quality.lexicographicallyPrecedes($1.quality)
        }
        return $0.offset < $1.offset
      }.map { $0.candidate }
    for candidate in alignedSentences where sentences.count < 3 {
      if claim(candidate) { sentences.append(candidate) }
    }
    if sentences.count < 3,
       let highlighted = fulls.first(where: { $0.isAutocomplete }),
       claim(highlighted) {
      sentences.append(highlighted)
    }
    // 整句组上限 3 是最大值不是配额 (微信参照:
    // 好整句 1-3 句, 没有就不填)。对齐/高亮之外
    // 只收引擎管线前列 (exact 前 12) 的全覆盖句
    // 补到至多 3 句——真机展开表第 2/3 句是好句
    // 却被旧序沉到单字后; 深位未对齐组字垃圾
    // (不远的呢亲信式撞码句) 与 D 级句不进整句组,
    // 也不再沉单字后冒充尾部整句, 直接摘除。
    if sentences.count < 3 {
      for (offset, candidate) in exact.enumerated()
      where sentences.count < 3 && offset < 12
        && isFullCoverageCandidate(
          candidate, remainingSegments: remainingSegments)
        && (exemptWords.contains(candidate.text)
          || DictTierStore.shared.tier(of: candidate.text) != .d) {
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
      // 全拼核验: 注释音节须与剩余段前缀逐个全等
      // (数字段比码/无空格比码前缀); 简拼段对齐进
      // 同字数组后半; 异读未核验。影子词 (index=-4)
      // 来源即核验: 段表转不出/注释缺失时按来源+
      // 字数收, 注释可比且异读仍拒。质量门槛按字数:
      // 5/4 字少用, 只收精确对齐且非 D 级 (影子词
      // 来源豁免分级), 不为凑组数填简拼/垃圾;
      // 3/2 字最常用, 精确+简拼对齐都收 (D 级引擎
      // 词不进组, 学过豁免)。
      let isShadow = candidate.index == -4
      let isDTier = !isShadow
        && !exemptWords.contains(candidate.text)
        && DictTierStore.shared.tier(of: candidate.text) == .d
      if isShadow,
         segments.count < candidate.text.count
           || isShadowPrefixWord(
             candidate, segments: segments,
             syllableCount: candidate.text.count) {
        if claim(candidate) { words.append(candidate) }
      } else if !isDTier,
                segments.isEmpty
                  || isExactPrefixWord(
                    candidate, segments: segments) {
        if claim(candidate) { words.append(candidate) }
      } else if !isDTier, candidate.text.count <= 3,
                isAbbreviationAlignedPrefixWord(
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
    // 微信参照分组 (2026-12-25 用户纠正): 上限是
    // 最大值不是配额, 不填组——整句<=3、5字<=2
    // (少用, 不填满)、4字<=4 (成语勉强)、3字<=12、
    // 2字<=12 (3/2 字最常用占大头), 单字最后。
    // 某输入没有 4 字/只有 1 个 3 字就空着/只放 1 个,
    // 其余位置让给后面的好 2 字与单字。主条同优先级
    // 封顶更小: 5字<=2、4字<=2、3字<=6、2字<=6。
    // 封顶值提为变量: 268 展开尾溢出组要按同一封顶
    // 切分 (封顶内进已核验组、封顶外进单字后尾巴),
    // 两处不许各写一份数字漂移。
    let fiveCap = 2
    let fourCap = expanded ? 4 : 2
    let threeCap = expanded ? 12 : 6
    let twoCap = expanded ? 12 : 6
    let fiveChar = groupedWords(5, cap: fiveCap)
    let fourChar = groupedWords(4, cap: fourCap)
    let threeChar = groupedWords(3, cap: threeCap)
    let twoChar = groupedWords(2, cap: twoCap)
    // 单字垫底: 影子单字在前, 引擎单字随后; 组内
    // 生僻沉底 (GB2312 一级→二级→集外, 学过豁免,
    // 同档保传入序), 封顶展开<=12/主条<=6, 生僻
    // 先被封顶摘掉。emoji 不进单字组, 单独安置。
    var singles: [CandidateSuggestion] = []
    var emojiTail: [CandidateSuggestion] = []
    for candidate in prefixWords + exact {
      if isEmojiOrSymbolCandidate(candidate.text) {
        if claim(candidate) { emojiTail.append(candidate) }
      } else if candidate.text.count == 1 {
        if claim(candidate) { singles.append(candidate) }
      }
    }
    func singleRank(_ candidate: CandidateSuggestion) -> Int {
      if exemptWords.contains(candidate.text) { return 0 }
      guard let character = candidate.text.first,
            let level = gb2312Level(character)
      else { return 0 }
      return level == 1 ? 0 : (level == 2 ? 1 : 2)
    }
    singles = Array(singles.enumerated().sorted {
      let a = singleRank($0.element)
      let b = singleRank($1.element)
      return a != b ? a < b : $0.offset < $1.offset
    }.map { $0.element }.prefix(expanded ? 12 : 6))
    // 未核验词 (异读/5-4字简拼/D级) 有已核验词组时
    // 直接摘除, 不为凑展开数量填垃圾行 (旧序展开
    // 补 12 个未核验排单字后, 整句/垃圾词全在单字
    // 后冒头)。一组已核验词都没有时才留至多 6 个
    // 2-5 字未核验按字数降序排单字前兜底; 超 5 字
    // 未核验长句永不保留 (整句组已封顶 3)。
    var verified: [CandidateSuggestion] = []
    verified.append(contentsOf: fiveChar)
    verified.append(contentsOf: fourChar)
    verified.append(contentsOf: threeChar)
    verified.append(contentsOf: twoChar)
    // 263 展开缺失修复曾保留至多 24 个未核验排单字
    // 之后防整屏空白; 268 尾准入收紧 (见下方
    // expandedTail): 未核验池含 D 级/异读/4-5 字简拼,
    // 旧口径只按字数降序取 24, 5/4 字垃圾打头排满
    // 单字后整段 (真机截图单字后垃圾尾)。同时已核验
    // 词封顶外溢出 (3/2 字第 13 个起的好词) 反被整批
    // 摘除——深找入口先放好词溢出、再放准入未核验。
    // unverifiedKept 只剩无已核验词兜底 (至多 6 个
    // 按字数降序排单字前, 主条/展开同口径不变)。
    let unverifiedSorted = unverified
      .filter { $0.text.count <= 5 }
      .enumerated().sorted {
        $0.element.text.count != $1.element.text.count
          ? $0.element.text.count > $1.element.text.count
          : $0.offset < $1.offset
      }.map { $0.element }
    let unverifiedKept: [CandidateSuggestion] = verified.isEmpty
      ? Array(unverifiedSorted.prefix(6)) : []
    // 相关 emoji 进第一行: 整句组之后、词组之前
    // (不在首位); 无关 emoji 摘除, 不进展开任何位置。
    // 相关性只认整句+前排已核验词, 不认整表 (深位
    // 单字/词组含关键词误判相关, 🅿️🅱️ 进展开前排)。
    let chineseTexts = (sentences + verified).prefix(3)
      .map { $0.text }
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
          segment, syllable in
          isDigitSegment(segment)
            ? t9DigitCode(syllable) == segment
            : segment == syllable
        }
      if relevantEmoji.count < 2,
         candidate.index == -2 || syllableRelevant
          || isRelevantEmoji(candidate, chineseTexts: chineseTexts) {
        relevantEmoji.append(candidate)
      } else {
        irrelevantEmoji.append(candidate)
      }
    }
    // 268 展开尾准入 (单字之后, 仅展开且有已核验词;
    // 主条尾巴不变): 三段依次——
    // (1) 已核验溢出: 5/4/3/2 字组封顶外的已核验词
    //     (组内精确在前、简拼对齐在后, 同 groupedWords
    //     序) 至多 24 个。旧口径这批好词被封顶摘除,
    //     尾巴却填未核验垃圾, 顺序倒置。
    // (2) 准入未核验至多 12 个, 保池内原序 (影子/
    //     引擎管线序, 不再字数降序让 5 字垃圾打头):
    //     只收学过豁免、智能纠错 (-3)、或简拼对齐
    //     (含精确对齐, 即 4-5 字简拼成语类) 且非 D 级
    //     (影子 -4 不判 D, 与词组核验同口径)。D 级与
    //     异读未核验不进尾巴。
    // (3) 不满屏补位: 整表 (整句+emoji+已核验+单字+
    //     尾巴) 不足 24 个时, 才从剩余未核验按
    //     非D> D、简拼对齐>异读 分级补到 24——保 263
    //     防整屏空白, 但垃圾只在无更好候选且屏幕
    //     本就空着时出现, 不再常驻单字后。
    // 超 5 字未核验长句永不进尾 (整句组已封顶 3)。
    var expandedTail: [CandidateSuggestion] = []
    if expanded, !verified.isEmpty {
      let overflowGroups: [(count: Int, cap: Int)] = [
        (5, fiveCap), (4, fourCap),
        (3, threeCap), (2, twoCap),
      ]
      for group in overflowGroups {
        let all = groupedWords(group.count, cap: Int.max)
        if all.count > group.cap {
          expandedTail.append(
            contentsOf: all.dropFirst(group.cap))
        }
      }
      expandedTail = Array(expandedTail.prefix(24))
      let overflowCount = expandedTail.count
      var tailSeen = Set(expandedTail.map { $0.text })
      func tailAdmits(_ candidate: CandidateSuggestion) -> Bool {
        if exemptWords.contains(candidate.text)
          || candidate.index == -3 {
          return true
        }
        if candidate.index != -4,
           DictTierStore.shared.tier(of: candidate.text) == .d {
          return false
        }
        return isAbbreviationAlignedPrefixWord(
          candidate, segments: segments)
      }
      for candidate in unverified
      where candidate.text.count <= 5
        && tailAdmits(candidate)
        && tailSeen.insert(candidate.text).inserted {
        expandedTail.append(candidate)
        if expandedTail.count >= overflowCount + 12 { break }
      }
      let headCount = sentences.count + relevantEmoji.count
        + verified.count + singles.count
      if headCount + expandedTail.count < 24 {
        func fillRank(_ candidate: CandidateSuggestion) -> Int {
          let isD = candidate.index != -4
            && !exemptWords.contains(candidate.text)
            && DictTierStore.shared.tier(
              of: candidate.text) == .d
          let aligned = isAbbreviationAlignedPrefixWord(
            candidate, segments: segments)
          if !isD, aligned { return 0 }
          if !isD { return 1 }
          return aligned ? 2 : 3
        }
        // rank 预先算好再排序: 比较器里反复查分级/
        // 对齐既慢又可能让排序口径漂移。
        var fillRanked: [(rank: Int, offset: Int,
                          candidate: CandidateSuggestion)] = []
        for (offset, candidate) in unverified.enumerated()
        where candidate.text.count <= 5
          && !tailSeen.contains(candidate.text) {
          fillRanked.append(
            (fillRank(candidate), offset, candidate))
        }
        // 269 同类扫: 三元排序改 if, 序不变。
        fillRanked.sort {
          if $0.rank != $1.rank { return $0.rank < $1.rank }
          return $0.offset < $1.offset
        }
        let fill = fillRanked.map { $0.candidate }
        for candidate in fill {
          if headCount + expandedTail.count >= 24 { break }
          expandedTail.append(candidate)
        }
      }
    }
    // 顺序不变量: 好整句 1-3 → 5/4/3/2 字已核验组
    // (上限封顶不填组) → 单字 (生僻沉底) → 展开尾
    // (溢出/准入未核验) → 准入尾。未核验兜底只在
    // 无已核验词时排单字前。
    // 266 编译修复: 原 7 段 + 拼接含 3 个三元空数组,
    // Swift 类型推断在 CI 超时 (3994)。逐段 append
    // + 显式类型, 顺序与原表达式逐项一致。
    var laid: [CandidateSuggestion] = []
    laid.append(contentsOf: sentences)
    laid.append(contentsOf: relevantEmoji)
    laid.append(contentsOf: verified)
    if verified.isEmpty {
      laid.append(contentsOf: unverifiedKept)
    }
    laid.append(contentsOf: singles)
    // 268: 单字后只接展开尾 (主条 expandedTail 恒空,
    // unverifiedKept 已只剩无已核验兜底排单字前)。
    laid.append(contentsOf: expandedTail)
    if chineseTexts.isEmpty {
      laid.append(contentsOf: irrelevantEmoji)
    }
    // 非汉字准入尾展开封顶 6 (268): 旧口径无上限,
    // 单字后整排 CaSO₄/HCl 类; 主条沉尾可达不变。
    var admissionKept = admissionTail.filter {
      !seen.contains($0.text)
    }
    if expanded {
      admissionKept = Array(admissionKept.prefix(6))
    }
    laid.append(contentsOf: admissionKept)
    // 兜底: 布局把候选摘空时 (全是长残段且无整句)
    // 退回原表, 不能让候选条空白; 仍过 emoji 过滤,
    // 兜底不许把无关 emoji 带回来, 准入尾仍沉尾。
    if laid.isEmpty {
      var fallback = sinkEmojiCandidates(exact.filter {
        !isNonHanAdmissionTail($0.text)
      })
      fallback.append(contentsOf: admissionTail)
      return fallback
    }
    return laid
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
    // exact 豁免: 短词影子候选读音 exact 全覆盖前缀码
    // 时异码抑制不摘 (长组字里的大作前缀词, 不被
    // (dai, 大) 连带过滤); 逐条判, exact 码真忘记
    // 记录仍摘。前缀码与完整码两路匹配合并一查。
    let filtered = shadow.candidates.filter {
      !isPermanentlySuppressed(
        candidate: $0, codes: [shadow.prefixKeys, fullKeys],
        targetCode: shadow.prefixKeys)
    }
    guard !filtered.isEmpty else { return exact }
    // 短词组内先按会话近期加权 (刚打过的短词打头),
    // 再按上文上下文重排 (智能候选排序开时)。
    // 前文时效与主重排一致 (120s): 陈旧上一段不参与
    // 影子表上下文重排 (262 同类扫: 此调用点原先无时效)。
    let contextPrefix = freshRecentContextText() + committedPrefixText()
    // 270 影子加权统一: partial 短词组此前只有近期+上下文,
    // journal 学习不进组 (符号栏类断点在 partial 路复发)。
    // 组内同字数按 journal 剂量重跑 (applyLearnedShadowBoost,
    // 码=影子前缀码), 与主表/fullParse 同口径; 长组字布局
    // 封顶取组头时学过短词不被未学短词挤出名额。
    let visible = applyLearnedShadowBoost(
      applyContextRerank(
        applySessionRecencyBoost(filtered), prefix: contextPrefix),
      prefixKeys: shadow.prefixKeys)
    for candidate in visible {
      if let selection = shadow.selections[candidate.id] {
        partialWordSelections[candidate.id] = selection
      }
    }
    // 长组字走微信式布局: 长句 <=3 + 2-3 字词 + 单字。
    if let preedit {
      let segmentList = Self.displaySegments(
        preedit: preedit, candidates: exact + visible).segments
      // 有效段数判长组字: 无空格数字串转不出时段表
      // 只剩 1 段, 用候选注释/字数推段数, 分组不失效。
      let segments = Self.effectiveSegmentCount(
        preedit: preedit, candidates: exact + visible)
      if Self.isLongComposition(remainingSegments: segments) {
        return Self.weChatCandidateLayout(
          exact: exact, prefixWords: visible,
          remainingSegments: segments, segments: segmentList,
          expanded: expanded,
          exemptWords: learnedExemptWords(matchingCodes: [fullKeys]))
      }
    }
    // 全覆盖精确 > 前缀短词 (pin'yin'lan 的拼音兰 vs
    // 拼音): exact 里有字数吃满剩余段的候选时整词
    // 领衔, 短词随后; 学过短词已在 visible 组内加权,
    // 不越过全覆盖首位。
    let segmentList = preedit.map {
      Self.displaySegments(
        preedit: $0, candidates: exact + visible).segments
    } ?? []
    let segmentCount = segmentList.count
    let visibleTexts = Set(visible.map { $0.text })
    let hasFullCoverage = segmentCount >= 2 && exact.contains {
      $0.text.count >= segmentCount
        && !visibleTexts.contains($0.text)
    }
    let merged = Self.mergePartialWords(
      visible, into: exact,
      keepWholeFirst: shadow.keepWholeFirst || hasFullCoverage,
      segments: segmentList)
    return preedit.map {
      Self.enforceFullCoverageBeforePrefix(
        merged, preedit: $0,
        pinnedTexts: pinnedCandidateTexts(
          matchingCodes: [fullKeys]),
        remainingKeys: sidebarRemainder(
          fullKeys: fullKeys).remainingKeys,
        exemptTexts: learnedExemptWords(
          matchingCodes: [fullKeys]),
        learnedStrongCounts: learnedStrongCounts(
          matchingCodes: [fullKeys,
                          sidebarRemainder(
                            fullKeys: fullKeys).remainingKeys]))
    } ?? merged
  }

  /// 278 P0: 短词影子合并抽出 (主线程纯数组), 旧
  /// schedulePartialWordCandidates 与单波发布共用
  /// 同一份合并/分区/尾表保留逻辑, 合并序不变。
  /// 调用方负责代数/输入/urgent/冻结守卫与
  /// noteExpandedFillSettled 收尾。
  @MainActor
  func mergePartialShadowIntoSuggestions(
    _ shadow: PartialWordShadow, fullKeys: String,
    preedit: String, isLong: Bool
  ) {
    // 281 前排冻结: 合并前已显示表为冻结基准。
    let displayedBeforeMerge = suggestions
    // 常用语补全项 (-1) 不再无条件打头: 留在表里
    // 由终局分区安置 (有 class0 时排其组后)。
    var base = suggestions
    var phraseHead: [CandidateSuggestion] = []
    if let first = base.first, first.index == -1 {
      phraseHead = [first]
      base = Array(base.dropFirst())
    }
    let merged = applyPartialWordShadow(
      shadow, into: base, fullKeys: fullKeys, preedit: preedit)
    // 同输入冻结只保类内序: 已显示项类内位置不动,
    // 迟到精确插回精确组 (终局分区)。
    let pinned = pinnedCandidateTexts(
      matchingCodes: [fullKeys])
    let exempt = learnedExemptWords(
      matchingCodes: [fullKeys])
    // 276: 短词影子恒异步后冻结前排会把短词 intended
    // 埋在首波前排之后 (天气真的 rank1->7 实测),
    // settled 质量优先: 单波合并认 stabilized/
    // grouped+终局分区定序 (与整音节合并同权衡,
    // 打字中/点选排队时合并守卫不发布)。
    let mergedTable = Self.normalizedHighlight(
      Self.enforceFullCoverageBeforePrefix(
          phraseHead + (isLong
            ? Self.groupedInsertMerge(
                old: base, new: Self.sinkEmojiCandidates(merged),
                preedit: preedit, pinnedTexts: pinned,
                exemptTexts: exempt)
            : Self.stabilizedMerge(
                old: base, new: Self.sinkEmojiCandidates(merged),
                preedit: preedit, pinnedTexts: pinned,
                exemptTexts: exempt)),
          preedit: preedit, pinnedTexts: pinned,
          remainingKeys: sidebarRemainder(
            fullKeys: fullKeys).remainingKeys,
          exemptTexts: exempt,
          learnedStrongCounts: learnedStrongCounts(
            matchingCodes: [fullKeys])))
    // 276: enforce 质量门只定前 20, 会截掉预取
    // 已追加的尾表 (folded 24->8 实测); 合并保留
    // 尾部成员追加在后, 前 20 口径不变、总量不丢。
    let mergedTexts = Set(mergedTable.map { $0.text })
    // 277 分区最后: 尾表成员追加后整表再过终局
    // 分区, 不许 exact/单字成员被追加序埋到尾部、
    // 异读尾成员借追加序留在前排。
    let tableWithTail = Self.normalizedHighlight(
      Self.enforceFullCoverageBeforePrefix(
        mergedTable + base.filter {
          !mergedTexts.contains($0.text)
        },
        preedit: preedit, pinnedTexts: pinned,
        remainingKeys: sidebarRemainder(
          fullKeys: fullKeys).remainingKeys,
        exemptTexts: exempt,
        learnedStrongCounts: learnedStrongCounts(
          matchingCodes: [fullKeys])))
    // 281: 终局前排冻结 (高质量整句例外见
    // freezeFrontFive), 冻结后不再分区。
    let frozenTable = Self.normalizedHighlight(
      Self.freezeFrontFive(
        old: displayedBeforeMerge, new: tableWithTail,
        preedit: preedit,
        remainingKeys: sidebarRemainder(
          fullKeys: fullKeys).remainingKeys,
        exemptTexts: exempt))
    if !Self.sameCandidateTable(frozenTable, suggestions) {
      suggestions = frozenTable
    }
    alignEngineHighlightToDisplayFirst()
  }

  /// 同步路径 (选词后 syncContext 在主线程) 的短词
  /// 调度: 影子查询进后台队列, 结果回来再混排到
  /// 当前候选表前面; 代数过期/有积压直接跳过。
  @MainActor
  func schedulePartialWordCandidates(
    exact: [CandidateSuggestion], fullKeys: String,
    remainingKeys: String, preedit: String
  ) {
    guard !shouldSkipBackgroundShadowReplay(
      preedit: preedit, fullKeys: fullKeys,
      remainingKeys: remainingKeys)
    else { return }
    partialWordGeneration += 1
    enginePipeline.setPartialGeneration(partialWordGeneration)
    let generation = partialWordGeneration
    let segments = Self.effectiveSegmentCount(
      preedit: preedit, candidates: exact)
    let isLong = Self.isLongComposition(
      remainingSegments: segments)
    guard isLong || Self.shouldShowPartialWords(
      preedit: preedit, remainingKeys: remainingKeys,
      candidates: exact)
    else { return }
    // 276 停顿补齐去重: 带尾巴的短词登记已在显示
    // 表 = 短词已合并, 不重查重合并 (sync 首调表内
    // 无此类项不受影响; 整音节影子 -4 尾巴为空,
    // 不误挡短词补齐)。
    if exact.contains(where: {
      $0.index == -4
        && !(partialWordSelections[$0.id]?.tailKeys
          .isEmpty ?? true)
    }) {
      return
    }
    // 276: 短词影子恒异步后, 在飞登记进展开冻结
    // 判定 (expandedFillInFlight), 展开定格等它排空
    // 或被跳过记 incomplete, 不定格缺短词的半成品。
    partialShadowInFlightInput = fullKeys
    enqueueEngineOperation(
      droppable: true,
      onSkipped: { [weak self] in
        guard let self else { return }
        if self.partialShadowInFlightInput == fullKeys {
          self.partialShadowInFlightInput = ""
        }
        if self.expandedAttemptedInput == fullKeys {
          self.expandedFillIncompleteInput = fullKeys
        }
        self.noteExpandedFillSettled()
      },
      background: { [weak self] in
      // 268 确定性合并: 删 pendingOperationCount<=1 守卫。
      // 旧守卫在预取/纠错 op 在队时整单丢弃影子且无人
      // 重排——同串慢打影子进首表、快打影子被丢, 最终
      // 表取决于打字速度 (长句短词组在/不在两截图)。
      // 队列本就串行, 合并段有代数+输入守卫, 排队等
      // 前面 op 跑完再合并是安全的; 真过期靠代数丢。
      guard let self,
            self.enginePipeline.currentPartialGeneration == generation,
            !self.enginePipeline.hasNewerKeyWork,
            !self.enginePipeline.hasUrgentSelection,
            !self.enginePipeline.hasUrgentClear,
            Rime.shared.getInputKeys() == fullKeys
      else {
        // 276: 让行/过期销 in-flight (展开冻结判定
        // 不被陈旧登记永久挡住), incomplete 记账
        // 同合并段口径。
        self?.dispatchMainAndWait { [weak self] in
          guard let self else { return }
          if self.partialShadowInFlightInput == fullKeys {
            self.partialShadowInFlightInput = ""
          }
          if self.expandedAttemptedInput == fullKeys,
             self.enginePipeline.appliedInputKeys == fullKeys {
            self.expandedFillIncompleteInput = fullKeys
          }
          self.noteExpandedFillSettled()
        }
        return
      }
      let shadow = isLong
        ? self.captureExpandedShortWordShadow(
            preedit: preedit, fullKeys: fullKeys,
            remainingKeys: remainingKeys, forMainBar: true,
            candidates: exact)
        : self.capturePartialWordShadow(
            preedit: preedit, fullKeys: fullKeys,
            remainingKeys: remainingKeys, candidates: exact)
      guard let shadow else {
        self.dispatchMainAndWait { [weak self] in
          guard let self else { return }
          if self.partialShadowInFlightInput == fullKeys {
            self.partialShadowInFlightInput = ""
          }
          self.noteExpandedFillSettled()
        }
        return
      }
      // 276: dispatchMainAndWait 合并绕过 droppable
      // 发布守卫, 合并段自认 urgent/新键: 点选已排队
      // 时不发布, 前排在手指下不动 (旧合并可抢在
      // 点选落定前重排)。
      self.dispatchMainAndWait { [weak self] in
        guard let self else { return }
        if self.partialShadowInFlightInput == fullKeys {
          self.partialShadowInFlightInput = ""
        }
        guard self.partialWordGeneration == generation,
              self.enginePipeline.appliedInputKeys == fullKeys,
              !self.enginePipeline.hasUrgentSelection,
              !self.enginePipeline.hasUrgentClear,
              self.enginePipeline.bufferedKeyCount == 0,
              self.expandedFrozenRestoredInput != fullKeys,
              self.externalSuggestionsKind == .none,
              !self.suggestions.isEmpty
        else {
          if self.expandedAttemptedInput == fullKeys,
             self.enginePipeline.appliedInputKeys == fullKeys {
            self.expandedFillIncompleteInput = fullKeys
          }
          self.noteExpandedFillSettled()
          return
        }
        if !shadow.candidates.isEmpty {
          self.mergePartialShadowIntoSuggestions(
            shadow, fullKeys: fullKeys, preedit: preedit,
            isLong: isLong)
        }
        // 280 补修: 预算截断半成品不定格。
        if shadow.incomplete,
           self.expandedAttemptedInput == fullKeys {
          self.expandedFillIncompleteInput = fullKeys
        }
        self.noteExpandedFillSettled()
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
    forMainBar: Bool = false,
    candidates: [CandidateSuggestion] = []
  ) -> PartialWordShadow? {
    guard !Self.shouldSkipBackgroundShadowReplay(
      preedit: preedit, fullKeys: fullKeys,
      remainingKeys: remainingKeys)
    else { return nil }
    // 影子切分段: 数字段转字母段/空格数字段直接用,
    // 无空格数字串用注释码对齐前缀音节表; 旧口径
    // 拿数字段比注释音节, 影子短词真机被整批滤掉,
    // 无空格时段数=1 影子整条不查。
    let segments = Self.shadowSegments(
      preedit: preedit, candidates: candidates)
    // 两段尾段未打全 (zhao'pi 类) 走尾段补全影子:
    // 短词影子只管 >=3 段, 两段展开此前无影子填充,
    // 补全词埋在引擎深页进不了展开表 (评测 T1 组
    // intended 展开缺席 93%, 锁首段后 53/57 可达)。
    // 277: 尾段补全影子不再整单返回——shu'fu 尾段
    // 补全 (书堆/球队) 命中后通用首音节单字影子
    // 永不跑, 展开表一个单字都没有, 单字页只能空
    // 表/深抓。尾段补全与单字同批合并, 终局分区
    // 定序 (简拼分区 > 单字分区)。
    var tailShadow: PartialWordShadow?
    if segments.count == 2 {
      if let tail = captureTailCompletionShadow(
        segments: segments, fullKeys: fullKeys,
        remainingKeys: remainingKeys, candidates: candidates) {
        tailShadow = tail
      }
      // 274: 两段全拼 (ha'ha) 尾段补全影子被
      // remaining>=5/首段>=3 码挡住, 展开表无单字、
      // 全是两字异读补全填充 (还不/害处/海潮)。
      // 落空时走下面通用影子只查首音节单字组:
      // 没有好词就出单字, 不拿填充词凑表。
    }
    // 剩余码>=3 即查 (用户 2026-12-28: 简拼删后
    // 没有好词后面放单字; 旧>=6 把 977/559 三字
    // 简拼短串挡在影子外, 删简拼后只剩短表)。
    guard segments.count >= 2, remainingKeys.count >= 3 else { return nil }
    let committedKeys = String(fullKeys.dropLast(remainingKeys.count))
    // 整串换入换出会丢已锁段 (六例 an 被重切 a'n),
    // 循环结束后按原区间重锁。
    let lockedSpans = Self.lockedSegmentSpans(
      preedit: preedit, fullKeys: fullKeys,
      remainingKeys: remainingKeys, candidates: candidates)
    var byLength: [Int: [CandidateSuggestion]] = [:]
    var selections: [UUID: PartialWordSelection] =
      tailShadow?.selections ?? [:]
    var seenTexts = Set(
      (tailShadow?.candidates ?? []).map { $0.text })
    // 主条长组字也含 1 音节起始段 (da'qing'dan'gei'wo
    // 的打与打清单/打清单给同批影子查, 起始段可达;
    // 内部段清单/给我不在此保证, 部分回放只有前缀+尾)。
    // 查询序按使用率 3/2/1/4 (3/2 字最常用, 4 字
    // 成语勉强): 影子查询占串行引擎队列, 后续按键
    // 排队等 (统计 asyncQueueWait p95 150ms, 而
    // syncContext p95 20ms/rerank p95 8ms, 队列等待
    // 不是分区/门成本是影子深度); 有按键积压时
    // 中途放弃剩余音节查询先交已抓到的, 4 字组
    // 最先被放弃, 不让整批影子堵下一键。
    // 280 P0-1 预算: 首个真实子查询保底, 后续
    // 音节组缓存未命中吃扩展额度 (命中零引擎
    // 调用不吃), 耗尽交已抓组, 展开打开补齐。
    var shadowQueriesDone = 0
    var budgetTruncated = false
    for syllableCount in (segments.count == 2 ? [1] : [3, 2, 1, 4])
    where segments.count > syllableCount {
      guard let prefixLength = Self.partialWordPrefixLength(
        segments: segments, remainingKeys: remainingKeys,
        syllableCount: syllableCount) else { continue }
      let prefixKeys = String(remainingKeys.prefix(prefixLength))
      let tailKeys = String(remainingKeys.dropFirst(prefixLength))
      let prefixFullInput = committedKeys + prefixKeys
      // 抓取上限即分组上限 (最大值不填组): 4字展开
      // <=4/主条<=2, 3/2字展开<=12/主条<=6, 单字
      // 展开<=12/主条<=6; 不查 5 音节影子 (5字少用
      // 不填组, 只收引擎精确 5 字至多 2 个)。
      let takeLimit = forMainBar
        ? (syllableCount == 4 ? 2 : syllableCount == 3 ? 6 : syllableCount == 2 ? 6 : 6)
        : (syllableCount == 4 ? 4 : syllableCount == 3 ? 12 : syllableCount == 2 ? 12 : 12)
      // 279A 增量段缓存: 本组前缀段不变即命中池,
      // 零引擎调用组装 (按当前 seen 过滤+takeLimit
      // 截取+当前 tailKeys 登记, 与现查等价); 有
      // 按键/点选积压时只走缓存组, 未缓存组才让行
      // (旧整批在积压下缺组, 现快打表与慢打同组)。
      // 键含抓取档 (主条 8/展开 30-60 池深不同)。
      let poolKey = "e|" + (forMainBar ? "1" : "0")
        + "|" + String(syllableCount) + "|"
        + prefixFullInput + "|"
        + segments.prefix(syllableCount)
          .joined(separator: "'")
      var pool = partialPrefixPool(poolKey)
      if pool == nil {
        if shadowQueriesDone > 0,
           !enginePipeline.consumeShadowUnit() {
          // 280 补修: 预算耗尽交已抓组但记
          // incomplete, 调用方据此不定格半成品
          // (旧 break 无标记, 展开填充把缺组表
          // 当完整定格, 重开不再补)。
          budgetTruncated = true
          break
        }
        shadowQueriesDone += 1
        // 263 点选优先: 影子查询逐音节让行 (此时输入已
        // 恢复完整串, 中途放弃安全), 点选不等影子查完。
        if enginePipeline.hasUrgentSelection
          || enginePipeline.hasUrgentClear {
          break
        }
        // 270 卡顿+确定性: 按键积压时逐音节让行。
        // 主条返回已抓部分 (下一版快照补); 展开/
        // 预取整批作废返回 nil 不入缓存、不定格
        // 半成品影子 (旧只跳 4 字组, 其余音节组
        // 随积压时机缺席, 尾部组别每开不同)。
        if enginePipeline.hasNewerKeyWork
          || enginePipeline.hasUrgentClear {
          if forMainBar {
            break
          }
          relockSegmentSpans(lockedSpans, fullKeys: fullKeys)
          return nil
        }
        guard Rime.shared.replaceInputKeys(
          prefixFullInput, startPos: 0, count: fullKeys.count)
        else { continue }
        // 主候选条影子查询要快 (候选滞后零容忍): 抓取
        // 量/截止都收紧, 只取够填一排的短词; 展开时
        // 放宽补满。影子在后台队列, 有按键积压时调用
        // 方已跳过, 不拖下一键。
        // 270: minCount == count, 展开短词池深恒定
        // (旧 16ms/min4 时单字组在 4..60 浮动, 封顶
        // 后幸存单字随负载变, 即尾部单字行差异)。
        let shadowFetchCount =
          forMainBar ? 8 : (syllableCount == 1 ? 60 : 30)
        let raw = candidateListLimit(
          index: 0, highlightIndex: -1,
          count: shadowFetchCount,
          deadlineMs: 0,
          minCount: shadowFetchCount, trackFetchEnd: false)
        let current = Rime.shared.getInputKeys()
        if current != fullKeys,
           !Rime.shared.replaceInputKeys(
             fullKeys, startPos: 0, count: current.count) {
          Logger.statistics.error("expanded short words: failed to restore input \"\(fullKeys)\"")
          relockSegmentSpans(lockedSpans, fullKeys: fullKeys)
          return nil
        }
        // 279A: 核验全集入池 (不按当时 seen/takeLimit
        // 截断, 同一 raw 多收零引擎成本), 后续命中
        // 按当时 seen 过滤仍可回填至 takeLimit。
        var freshPool: [(text: String, subtitle: String?,
                         engineIndex: Int)] = []
        var poolSeen = Set<String>()
        for candidate in raw {
          // 来源+字数核验, 注释归一解析; 无注释按来源
          // 接受, 注释异读仍拒 (见 isShadowPrefixWord)。
          guard Self.isShadowPrefixWord(
                  candidate, segments: segments,
                  syllableCount: syllableCount),
                !poolSeen.contains(candidate.text)
          else { continue }
          poolSeen.insert(candidate.text)
          freshPool.append((
            text: candidate.text,
            subtitle: candidate.subtitle,
            engineIndex: candidate.index))
        }
        storePartialPrefixPool(poolKey, freshPool)
        pool = freshPool
        // 279 检查点加密 (queue, 组装合并移植进缓存
        // 未命中路径): 本组抓取+恢复期间已有新键/
        // 点选时不再组装本组、也不查下一音节组
        // (旧检查点只在组首, 一组深抓 60 + 恢复重译
        // 整段堵 tap)。语义同组首: 新键时展开整批
        // 作废、主条交已抓部分; 点选时交已抓部分由
        // 发布守卫裁决。与 queue 原版差异: 确定性
        // 核验池已入前缀缓存 (非展开冻结表), 下一
        // 键/重开同前缀零引擎命中, 不定格半成品表。
        if enginePipeline.hasNewerKeyWork, !forMainBar {
          relockSegmentSpans(lockedSpans, fullKeys: fullKeys)
          return nil
        }
        if enginePipeline.shouldPreemptShadow {
          break
        }
      }
      var collected: [CandidateSuggestion] = []
      for item in pool ?? [] where collected.count < takeLimit {
        guard !seenTexts.contains(item.text) else { continue }
        seenTexts.insert(item.text)
        let suggestion = CandidateSuggestion(
          index: -4, label: "", text: item.text,
          title: item.text, isAutocomplete: false,
          subtitle: item.subtitle)
        selections[suggestion.id] = PartialWordSelection(
          prefixFullInput: prefixFullInput,
          engineIndex: item.engineIndex, tailKeys: tailKeys)
        collected.append(suggestion)
      }
      byLength[syllableCount] = collected
    }
    relockSegmentSpans(lockedSpans, fullKeys: fullKeys)
    // 按字数从多到少: 4 字、3 字、2 字、单字。
    var result: [CandidateSuggestion] = []
    result.append(contentsOf: byLength[4] ?? [])
    result.append(contentsOf: byLength[3] ?? [])
    result.append(contentsOf: byLength[2] ?? [])
    result.append(contentsOf: byLength[1] ?? [])
    if let tailShadow {
      // 尾段补全 + 首音节单字同批: 单字回放登记
      // (selections 已合并) 与尾段补全同走
      // tailCompletion 合并路, 分区定序。
      let merged = tailShadow.candidates + result
      guard !merged.isEmpty else { return nil }
      return PartialWordShadow(
        candidates: merged, selections: selections,
        prefixKeys: tailShadow.prefixKeys,
        keepWholeFirst: false, tailCompletion: true,
        incomplete: budgetTruncated)
    }
    // 预算截断且一组未抓到时也返回空影子带
    // incomplete: 返回 nil 调用方无从区分
    // 「查完无词」与「没查完」, 前者可定格,
    // 后者重开须补查。
    guard !result.isEmpty || budgetTruncated else {
      return nil
    }
    return PartialWordShadow(
      candidates: result, selections: selections,
      prefixKeys: String(remainingKeys.prefix(
        Self.partialWordPrefixLength(
          segments: segments, remainingKeys: remainingKeys) ?? 0)),
      keepWholeFirst: false, incomplete: budgetTruncated)
  }

  /// 尾段补全影子 (2026-12-27): 两段组字、尾段只打
  /// 了 2 码 (zhao'pi/pen'yo 类) 时, 逐个锁首段边栏
  /// 读法 (至多 4 个) 深抓, 只收 A 档常用补全词
  /// (注释两音节、首音节=锁定读法、尾音节码以尾段
  /// 数字为真前缀)。引擎原始表里这类词是短跨度前
  /// 缀桶候选, 排在整段精确桶之后进不了抓取深度;
  /// 锁首段后同词进展开深页可达 (评测锁首段中位
  /// rank11)。点选回放换全音节输入按文字核对选词
  /// (组合候选同款), 显示什么上屏什么。只在展开/
  /// 预取影子路径跑, 主条零成本; 恢复失败整批作废。
  func captureTailCompletionShadow(
    segments: [String], fullKeys: String,
    remainingKeys: String,
    candidates: [CandidateSuggestion]
  ) -> PartialWordShadow? {
    guard remainingKeys.count >= 5, remainingKeys.count <= 8,
          remainingKeys.allSatisfy({ $0 >= "2" && $0 <= "9" }),
          segments.allSatisfy({ Self.isLetterSegment($0) }),
          let firstSegment = segments.first,
          let lastSegment = segments.last
    else { return nil }
    let firstCode = Self.t9DigitCode(firstSegment)
    let tailDigits = Self.t9DigitCode(lastSegment)
    guard firstCode.count >= 3, tailDigits.count == 2,
          firstCode.count + tailDigits.count == remainingKeys.count,
          remainingKeys.hasPrefix(firstCode)
    else { return nil }
    // A 档过滤是本影子的准入门: 分级表未加载完时
    // tier() fail-open 全按 A, 名额被生僻补全填满
    // (照片被昭示/赵姝等挤出 cap)。展开路径同步
    // 预载一次 (进程内只等首载, 失败记死立即返回)。
    _ = DictTierStore.shared.preloadSynchronouslyForEvaluation()
    let readings = Array(
      (t9ToPinyinMapping[firstCode] ?? []).filter {
        $0.count >= 2 && $0.allSatisfy { $0.isLowercase }
      }.prefix(4))
    guard !readings.isEmpty else { return nil }
    let committedKeys = String(
      fullKeys.dropLast(remainingKeys.count))
    var result: [CandidateSuggestion] = []
    var resultRanks: [Int] = []
    var selections: [UUID: PartialWordSelection] = [:]
    var seenTexts = Set(candidates.map { $0.text })
    for reading in readings {
      if result.count >= 80 { break }
      // 270: 积压让行整批作废不入缓存/不定格
      // 半成品 (同展开影子口径), 重开重试。
      if enginePipeline.hasNewerKeyWork
        || enginePipeline.hasUrgentSelection
        || enginePipeline.hasUrgentClear {
        return nil
      }
      let locked = Rime.shared.lockInputSpan(
        reading, startPos: committedKeys.count,
        count: firstCode.count)
      guard locked else { continue }
      let raw = candidateListLimit(
        index: 0, highlightIndex: -1, count: 72,
        deadlineMs: 0, minCount: 72, trackFetchEnd: false)
      // 恢复未锁定数字输入, 核对不符整批作废。
      _ = Rime.shared.replaceInputSpan(
        firstCode, startPos: committedKeys.count,
        count: reading.count)
      guard Rime.shared.getInputKeys() == fullKeys else {
        Logger.statistics.error(
          "tail completion shadow: failed to restore input \"\(fullKeys)\"")
        return nil
      }
      // 279 检查点加密: 本读法深抓 72 + 恢复期间
      // 已有新键/点选时整批作废 (同读法首让行口
      // 径), 不加工本读法也不查下一读法。
      guard !enginePipeline.shouldPreemptShadow else {
        return nil
      }
      var taken = 0
      for candidate in raw where taken < 20 && result.count < 80 {
        guard candidate.text.count == 2,
              !seenTexts.contains(candidate.text),
              DictTierStore.shared.tier(of: candidate.text) == .a
        else { continue }
        let syllables = Self.normalizedAnnotationSyllables(
          candidate.subtitle)
        guard syllables.count == 2,
              syllables.first == reading,
              let tailSyllable = syllables.last
        else { continue }
        let tailCode = Self.t9DigitCode(tailSyllable)
        guard tailCode.count > tailDigits.count,
              tailCode.hasPrefix(tailDigits)
        else { continue }
        seenTexts.insert(candidate.text)
        let suggestion = CandidateSuggestion(
          index: -4, label: "", text: candidate.text,
          title: candidate.text, isAutocomplete: false,
          subtitle: candidate.subtitle)
        selections[suggestion.id] = PartialWordSelection(
          prefixFullInput: committedKeys + syllables.joined(),
          engineIndex: -1, tailKeys: "")
        result.append(suggestion)
        resultRanks.append(taken)
        taken += 1
      }
    }
    guard !result.isEmpty else { return nil }
    // 按读法内名次轮转: 首读法不许填满名额饿死后
    // 读法 (942674 xian/xiao 先占 6 个, zhao 的照片
    // 进不来); 同名次保读法序。
    let interleaved = zip(resultRanks, result).enumerated()
      .sorted {
        $0.element.0 != $1.element.0
          ? $0.element.0 < $1.element.0
          : $0.offset < $1.offset
      }.prefix(32).map { $0.element.1 }
    return PartialWordShadow(
      candidates: interleaved, selections: selections,
      prefixKeys: remainingKeys, keepWholeFirst: false,
      tailCompletion: true)
  }

  /// 把展开短词影子合并进当前候选表 (纯数组运算,
  /// 零引擎调用): 异步影子回来与预取缓存影子在展开
  /// 首帧同步合并共用同一份。成功才记
  /// expandedShortWordsInput (完成)。
  @MainActor
  func applyExpandedShortWordShadow(
    _ shadow: PartialWordShadow, fullKeys: String, preedit: String,
    freezeFront: Bool = false
  ) {
    guard !suggestions.isEmpty else { return }
    var base = suggestions
    var phraseHead: [CandidateSuggestion] = []
    if let first = base.first, first.index == -1 {
      phraseHead = [first]
      base = Array(base.dropFirst())
    }
    // 尾段补全影子: A 档补全词插到 class0 精确组
    // 之后 (展开首屏可达), 既有项相对序不动; 走
    // 短词混排/冻结追加会沉到展开尾 (rank46+),
    // 等于没补。登记回放与去重同 applyPartialWordShadow。
    if shadow.tailCompletion {
      let segmentList = Self.displaySegments(
        preedit: preedit, candidates: base + shadow.candidates)
        .segments
      var additions: [CandidateSuggestion] = []
      for candidate in shadow.candidates
      where !base.contains(where: { $0.text == candidate.text })
        && !isPermanentlySuppressed(
          candidate: candidate, codes: [fullKeys],
          targetCode: shadow.prefixKeys) {
        if let selection = shadow.selections[candidate.id] {
          partialWordSelections[candidate.id] = selection
        }
        additions.append(candidate)
      }
      guard !additions.isEmpty else {
        expandedShortWordsInput = fullKeys
        return
      }
      let insertAt = base.firstIndex {
        Self.candidateClass($0, segments: segmentList) != 0
      } ?? base.count
      var mergedTail = base
      mergedTail.insert(contentsOf: additions, at: insertAt)
      let pinnedTail = pinnedCandidateTexts(
        matchingCodes: [fullKeys])
      let exemptTail = learnedExemptWords(
        matchingCodes: [fullKeys])
      let tailTable = Self.normalizedHighlight(
        Self.enforceFullCoverageBeforePrefix(
          phraseHead + Self.sinkEmojiCandidates(mergedTail),
          preedit: preedit, pinnedTexts: pinnedTail,
          exemptTexts: exemptTail,
          learnedStrongCounts: learnedStrongCounts(
            matchingCodes: [fullKeys])))
      // 281: 异步波前排冻结前 5 (高质量整句例
      // 外), 冻结为终局不再分区; 预取缓存打开
      // 首帧同步合并 (freezeFront=false) 不冻,
      // 那是展开首帧不是迟到波。
      let publishedTail = freezeFront
        ? Self.normalizedHighlight(
            Self.freezeFrontFive(
              old: phraseHead + base, new: tailTable,
              preedit: preedit,
              remainingKeys: sidebarRemainder(
                fullKeys: fullKeys).remainingKeys,
              exemptTexts: exemptTail))
        : tailTable
      if !Self.sameCandidateTable(publishedTail, suggestions) {
        suggestions = publishedTail
      }
      expandedShortWordsInput = fullKeys
      if candidateFetchExhausted || suggestions.count >= 48 {
        expandedListCompleteInput = fullKeys
      }
      alignEngineHighlightToDisplayFirst()
      captureExpandedFrozenTableIfSettled()
      return
    }
    // 展开列表与主条同一微信式布局 (长句 <=3 +
    // 2-3 字词 + 单字); 非长组字保持短词填充混排。
    let merged = applyPartialWordShadow(
      shadow, into: base, fullKeys: fullKeys, preedit: preedit,
      expanded: true)
    let segments = Self.effectiveSegmentCount(
      preedit: preedit, candidates: merged)
    // 冻结只保类内序, 终局分区沉 class3/4。
    let pinned = pinnedCandidateTexts(matchingCodes: [fullKeys])
    let exempt = learnedExemptWords(matchingCodes: [fullKeys])
    // 268 单波发布: 合并+封顶全算本地表, 末尾赋值
    // 一次 (旧实现合并一波、封顶再一波)。
    var mergedTable = Self.normalizedHighlight(
      Self.enforceFullCoverageBeforePrefix(
        phraseHead + (Self.isLongComposition(remainingSegments: segments)
          ? Self.groupedInsertMerge(
              old: base, new: Self.sinkEmojiCandidates(merged),
              preedit: preedit, pinnedTexts: pinned,
              exemptTexts: exempt)
          : Self.stabilizedMerge(
              old: base, new: Self.sinkEmojiCandidates(merged),
              preedit: preedit, pinnedTexts: pinned,
              exemptTexts: exempt)),
        preedit: preedit, pinnedTexts: pinned,
        remainingKeys: sidebarRemainder(
          fullKeys: fullKeys).remainingKeys,
          exemptTexts: exempt,
          learnedStrongCounts: learnedStrongCounts(
            matchingCodes: [fullKeys])))
    // 展开单字封顶 (S3): 影子合并后同样封, 不让影子
    // 单字与续抓单字叠加越过 12/非一级 4。
    if !Self.isLongComposition(remainingSegments: segments) {
      let segmentList = Self.displaySegments(
        preedit: preedit, candidates: mergedTable).segments
      mergedTable = Self.normalizedHighlight(
        Self.capExpandedSingles(
          mergedTable, segments: segmentList,
          exemptWords: exempt.union(pinned)))
      // 单字封顶删单字后软垃圾会滑回展开前 20,
      // 终局门再收口 (269 审计)。274 修: 旧代码对
      // 旧 suggestions 过门并赋值, 随后被 mergedTable
      // 覆盖, 门等于没跑 (展开垃圾滑回前排一源)。
      mergedTable = Self.normalizedHighlight(
        Self.enforceFullCoverageBeforePrefix(
          mergedTable, preedit: preedit, pinnedTexts: pinned,
          remainingKeys: sidebarRemainder(
            fullKeys: fullKeys).remainingKeys,
          exemptTexts: exempt))
    }
    if freezeFront {
      // 281: 同尾段补全支, 前排冻结前 5 为终局。
      mergedTable = Self.normalizedHighlight(
        Self.freezeFrontFive(
          old: phraseHead + base, new: mergedTable,
          preedit: preedit,
          remainingKeys: sidebarRemainder(
            fullKeys: fullKeys).remainingKeys,
          exemptTexts: exempt))
    }
    if !Self.sameCandidateTable(mergedTable, suggestions) {
      suggestions = mergedTable
    }
    expandedShortWordsInput = fullKeys
    // 短词补齐后若续抓已耗尽/已满展开目标, 展开表才
    // 算完整 (预取未合并短词时不提前标记, 见续抓)。
    if candidateFetchExhausted || suggestions.count >= 48 {
      expandedListCompleteInput = fullKeys
    }
    alignEngineHighlightToDisplayFirst()
    // 270: 影子是最后一波时在此定格冻结表。
    captureExpandedFrozenTableIfSettled()
  }


  /// 276 整音节影子异步调度: 首波 exact 发布后以
  /// droppable op 后台查影子, 完成且输入未变/无
  /// urgent/无新键时单波合并。合并认终局分区把
  /// exact 全覆盖影子插回 exact 组 (符号栏/先不做
  /// 锚点不埋前排冻结之后), 代价是停手后一波可见
  /// 重排; 打字中影子在读法检查点让行新键、点选
  /// urgent 让行合并, 显示表在手指下不动, 被让行
  /// 的锚点靠停顿预取/展开补齐 (同入口重调度,
  /// in-flight 去重, 缓存/负缓存命中零成本)。
  /// exact 传原始抓取表 (读法证据序与 275 快照内
  /// 同口径), 合并进当前显示表。
  @MainActor
  func scheduleFullParseShadow(
    exact: [CandidateSuggestion], fullKeys: String,
    remainingKeys: String, preedit: String
  ) {
    guard !exact.isEmpty, !fullKeys.isEmpty,
          externalSuggestionsKind == .none,
          expandedFrozenRestoredInput != fullKeys,
          !shouldSkipBackgroundShadowReplay(
            preedit: preedit, fullKeys: fullKeys,
            remainingKeys: remainingKeys)
    else { return }
    // 触发预检与 capture 内同口径: 纯数字剩余须有
    // 整音节读法; 含字母 = 已锁段, 只补尾段组合。
    let hasLockedLetters = remainingKeys.contains {
      $0 >= "a" && $0 <= "z"
    }
    guard hasLockedLetters
      || Self.fullParseShadowReadings(
        preedit: preedit, remainingKeys: remainingKeys,
        candidates: exact) != nil
    else { return }
    fullParseShadowCacheLock.lock()
    let cached = fullParseShadowCache[fullKeys]
    let negative = fullParseShadowNegativeCache
      .contains(fullKeys)
    fullParseShadowCacheLock.unlock()
    if let cached, cached.prefixKeys == remainingKeys {
      mergeFullParseShadow(
        cached, fullKeys: fullKeys,
        remainingKeys: remainingKeys, preedit: preedit)
      return
    }
    if negative { return }
    guard fullParseShadowInFlightInput != fullKeys
    else { return }
    fullParseGeneration += 1
    enginePipeline.setFullParseGeneration(fullParseGeneration)
    let generation = fullParseGeneration
    fullParseShadowInFlightInput = fullKeys
    enqueueEngineOperation(
      droppable: true,
      onSkipped: { [weak self] in
        guard let self else { return }
        if self.fullParseShadowInFlightInput == fullKeys {
          self.fullParseShadowInFlightInput = ""
        }
        if self.expandedAttemptedInput == fullKeys {
          self.expandedFillIncompleteInput = fullKeys
        }
        self.noteExpandedFillSettled()
      },
      background: { [weak self] in
        guard let self,
              self.enginePipeline.currentFullParseGeneration
                == generation,
              !self.enginePipeline.hasNewerKeyWork,
              !self.enginePipeline.hasUrgentSelection,
              !self.enginePipeline.hasUrgentClear,
              Rime.shared.getInputKeys() == fullKeys
        else {
          // 让行/过期: 销 in-flight, 停顿/展开重调度。
          self?.dispatchMainAndWait { [weak self] in
            guard let self else { return }
            if self.fullParseShadowInFlightInput == fullKeys {
              self.fullParseShadowInFlightInput = ""
            }
            if self.expandedAttemptedInput == fullKeys,
               self.enginePipeline.appliedInputKeys
                 == fullKeys {
              self.expandedFillIncompleteInput = fullKeys
            }
            self.noteExpandedFillSettled()
          }
          return
        }
        let shadow = self.captureFullParseShadow(
          preedit: preedit, fullKeys: fullKeys,
          remainingKeys: remainingKeys, candidates: exact,
          generation: generation)
        self.dispatchMainAndWait { [weak self] in
          guard let self else { return }
          if self.fullParseShadowInFlightInput == fullKeys {
            self.fullParseShadowInFlightInput = ""
          }
          guard let shadow,
                self.fullParseGeneration == generation,
                self.enginePipeline.appliedInputKeys
                  == fullKeys,
                !self.enginePipeline.hasUrgentSelection,
                !self.enginePipeline.hasUrgentClear,
                self.enginePipeline.bufferedKeyCount == 0,
                self.expandedFrozenRestoredInput != fullKeys,
                self.externalSuggestionsKind == .none,
                !self.suggestions.isEmpty
          else {
            if self.expandedAttemptedInput == fullKeys,
               self.enginePipeline.appliedInputKeys
                 == fullKeys {
              self.expandedFillIncompleteInput = fullKeys
            }
            self.noteExpandedFillSettled()
            return
          }
          self.mergeFullParseShadow(
            shadow, fullKeys: fullKeys,
            remainingKeys: remainingKeys, preedit: preedit)
          self.noteExpandedFillSettled()
        }
      }, main: {})
  }

  /// 整音节影子单波合并 (主线程纯数组): 与 275
  /// 快照内路径同序——applyFullParseShadow 后同
  /// 口径学习/近期加权, 终局分区收口, 同表不发。
  @MainActor
  func mergeFullParseShadow(
    _ shadow: PartialWordShadow, fullKeys: String,
    remainingKeys: String, preedit: String
  ) {
    guard !suggestions.isEmpty,
          enginePipeline.appliedInputKeys == fullKeys
    else { return }
    // 276: 停顿/展开补齐重复调度时影子已在表内
    // 整单 no-op, 不再重跑加权/分区制造一波跳变。
    let presentTexts = Set(suggestions.map { $0.text })
    if shadow.candidates.allSatisfy({
      presentTexts.contains($0.text)
    }) { return }
    // 281 前排冻结基准 (同 partial 合并)。
    let displayedBeforeMerge = suggestions
    var base = suggestions
    var phraseHead: [CandidateSuggestion] = []
    if let first = base.first, first.index == -1 {
      phraseHead = [first]
      base = Array(base.dropFirst())
    }
    let merged = applyFullParseShadow(
      shadow, into: base, fullKeys: fullKeys)
    let segments = Self.effectiveSegmentCount(
      preedit: preedit, candidates: merged)
    let boosted = applyLearnedSelectionBoost(
      applySessionRecencyBoost(
        merged, remainingSegments: segments),
      code: fullKeys, remainingKeys: remainingKeys,
      remainingSegments: segments)
    let pinned = pinnedCandidateTexts(
      matchingCodes: [fullKeys, remainingKeys])
    let exempt = learnedExemptWords(
      matchingCodes: [fullKeys, remainingKeys])
    let table = Self.normalizedHighlight(
      Self.enforceFullCoverageBeforePrefix(
        phraseHead + boosted, preedit: preedit,
        pinnedTexts: pinned,
        remainingKeys: remainingKeys,
        exemptTexts: exempt,
        learnedStrongCounts: learnedStrongCounts(
          matchingCodes: [fullKeys, remainingKeys])))
    // 276: 同 partial 合并, enforce 截尾时保留尾表。
    let tableTexts = Set(table.map { $0.text })
    // 277 分区最后: 同上, 尾表追加后整表再分区。
    let tableWithTail = Self.normalizedHighlight(
      Self.enforceFullCoverageBeforePrefix(
        table + base.filter {
          !tableTexts.contains($0.text)
        },
        preedit: preedit, pinnedTexts: pinned,
        remainingKeys: remainingKeys,
        exemptTexts: exempt,
        learnedStrongCounts: learnedStrongCounts(
          matchingCodes: [fullKeys, remainingKeys])))
    // 281: 终局前排冻结, 同 partial 合并。
    let frozenTable = Self.normalizedHighlight(
      Self.freezeFrontFive(
        old: displayedBeforeMerge, new: tableWithTail,
        preedit: preedit, remainingKeys: remainingKeys,
        exemptTexts: exempt))
    if !Self.sameCandidateTable(frozenTable, suggestions) {
      suggestions = frozenTable
    }
    alignEngineHighlightToDisplayFirst()
  }

  /// 停顿预取只捕获展开短词影子进缓存, 不合并
  /// (2026-12-26 展开后约 1 秒追加): 旧设计影子只在
  /// 真打开展开时现查 (至多 4 个音节长 x 前缀/恢复
  /// 两次整串重翻译 + 深抓, 串行引擎队列里排在续抓
  /// 前面), 预取补得再满展开首帧也缺短词, 影子波次
  /// 迟到追加。捕获在停顿期后台跑 (按键积压即放弃,
  /// 与展开影子同守卫), 合并推迟到展开首帧同步做,
  /// 主条停顿时不被分组插入顶移。捕获期间用户已展
  /// 开 (attempted) 则回来直接合并, 不进缓存等下次。
  @MainActor
  func scheduleExpandedShortWordsCaptureOnly(
    fullKeys: String, remainingKeys: String, preedit: String
  ) {
    guard expandedShortWordsInput != fullKeys,
          expandedShortWordsInFlightInput != fullKeys,
          expandedShadowCacheInput != fullKeys,
          !shouldSkipBackgroundShadowReplay(
            preedit: preedit, fullKeys: fullKeys,
            remainingKeys: remainingKeys)
    else { return }
    expandedShortWordsInFlightInput = fullKeys
    let snapshotCandidates = suggestions
    // 不 bump partialWordGeneration: 那会作废在飞的
    // 主条短词影子合并 (harness 长句主条 8->4)。捕获
    // 有效性靠 appliedInputKeys + 缓存 preedit 对键守。
    // 268: 预取捕获改 droppable, 按键/点选在队时整单
    // 跳过不堵队列; 跳过销 in-flight 并放行展开视图。
    enqueueEngineOperation(
      droppable: true,
      onSkipped: { [weak self] in
        guard let self else { return }
        if self.expandedShortWordsInFlightInput == fullKeys {
          self.expandedShortWordsInFlightInput = ""
        }
        // 预取跳过不记 incomplete (还没打开, 打开
        // 时现调度); 已打开时跳过才挡定格。
        if self.expandedAttemptedInput == fullKeys {
          self.expandedFillIncompleteInput = fullKeys
        }
        self.noteExpandedFillSettled()
      },
      background: { [weak self] in
      guard let self else { return }
      var shadow: PartialWordShadow?
      if !self.enginePipeline.hasNewerKeyWork,
            !self.enginePipeline.hasUrgentSelection,
            !self.enginePipeline.hasUrgentClear,
         Rime.shared.getInputKeys() == fullKeys {
        shadow = self.captureExpandedShortWordShadow(
          preedit: preedit, fullKeys: fullKeys,
          remainingKeys: remainingKeys,
          candidates: snapshotCandidates)
      }
      self.dispatchMainAndWait { [weak self] in
        guard let self else { return }
        if self.expandedShortWordsInFlightInput == fullKeys {
          self.expandedShortWordsInFlightInput = ""
        }
        guard let shadow,
              self.enginePipeline.appliedInputKeys == fullKeys,
              self.externalSuggestionsKind == .none,
              !self.suggestions.isEmpty
        else {
          // 270: 已打开时影子未捕获不记定格挡
          // incomplete, 重开重试; 预取未捕获不记
          // (打开时现调度, 不挡同步定格路径)。
          if self.expandedAttemptedInput == fullKeys,
             self.enginePipeline.appliedInputKeys == fullKeys {
            self.expandedFillIncompleteInput = fullKeys
          }
          self.noteExpandedFillSettled()
          return
        }
        // 280 补修: 预算截断半成品不进预取缓存
        // (打开首帧同步合并会把它当完整定格),
        // 也不清 incomplete 标记; 已打开则照常
        // 合并已抓部分并记 incomplete 待重开补。
        if shadow.incomplete {
          if self.expandedAttemptedInput == fullKeys {
            self.expandedFillIncompleteInput = fullKeys
            if self.expandedFrozenRestoredInput != fullKeys,
               !self.enginePipeline.hasUrgentSelection,
               !self.enginePipeline.hasUrgentClear,
               !shadow.candidates.isEmpty {
              self.applyExpandedShortWordShadow(
                shadow, fullKeys: fullKeys, preedit: preedit,
                freezeFront: true)
              // apply 内记的完成标记对半成品不成立,
              // 清掉使重开重新调度补查。
              if self.expandedShortWordsInput == fullKeys {
                self.expandedShortWordsInput = ""
              }
            }
          }
          self.noteExpandedFillSettled()
          return
        }
        if self.expandedFillIncompleteInput == fullKeys {
          self.expandedFillIncompleteInput = ""
        }
        // gate270: 冻结恢复锁定后影子不再合并进表
        // (恢复后零追加); 首填期照常合并定格。
        if self.expandedAttemptedInput == fullKeys,
           self.expandedFrozenRestoredInput != fullKeys,
           !self.enginePipeline.hasUrgentSelection,
           !self.enginePipeline.hasUrgentClear {
          self.applyExpandedShortWordShadow(
            shadow, fullKeys: fullKeys, preedit: preedit,
            freezeFront: true)
        } else {
          self.expandedShadowCache = shadow
          self.expandedShadowCacheInput = fullKeys
          self.expandedShadowCachePreedit = preedit
        }
      }
    }, main: {})
  }

  /// 展开时调度短词填充: 后台影子查询, 回来混排进
  /// 当前候选表 (短词前三打头, 其余在整句候选之后、
  /// 后台续抓批次之前)。预取缓存命中时不走这里
  /// (loadMoreCandidatesForExpandedView 同步合并)。
  @MainActor
  func scheduleExpandedShortWords(
    fullKeys: String, remainingKeys: String, preedit: String
  ) {
    // 已成功填充同输入不重复; 失败不标记完成, 重开
    // 展开可重试 (旧实现调度即标记, 影子失败/过期后
    // 同输入永远只有垃圾整句, da'qing'dan'gei'wo)。
    guard expandedShortWordsInput != fullKeys,
          expandedShortWordsInFlightInput != fullKeys,
          !shouldSkipBackgroundShadowReplay(
            preedit: preedit, fullKeys: fullKeys,
            remainingKeys: remainingKeys)
    else { return }
    expandedShortWordsInFlightInput = fullKeys
    if expandedFillIncompleteInput == fullKeys {
      expandedFillIncompleteInput = ""
    }
    let snapshotCandidates = suggestions
    partialWordGeneration += 1
    enginePipeline.setPartialGeneration(partialWordGeneration)
    let generation = partialWordGeneration
    // 268: 展开影子改 droppable (同预取捕获), 跳过销
    // in-flight, 重开可重试; 不再排在点选前面跑完整
    // 影子查询。
    enqueueEngineOperation(
      droppable: true,
      onSkipped: { [weak self] in
        guard let self else { return }
        if self.expandedShortWordsInFlightInput == fullKeys {
          self.expandedShortWordsInFlightInput = ""
        }
        self.expandedFillIncompleteInput = fullKeys
        self.noteExpandedFillSettled()
      },
      background: { [weak self] in
      guard let self else { return }
      var shadow: PartialWordShadow?
      if self.enginePipeline.currentPartialGeneration == generation,
         !self.enginePipeline.hasNewerKeyWork,
            !self.enginePipeline.hasUrgentSelection,
            !self.enginePipeline.hasUrgentClear,
         Rime.shared.getInputKeys() == fullKeys {
        shadow = self.captureExpandedShortWordShadow(
          preedit: preedit, fullKeys: fullKeys,
          remainingKeys: remainingKeys,
          candidates: snapshotCandidates)
      }
      // 成败都回主线程清 in-flight; 只有成功合并才记
      // expandedShortWordsInput (完成), 失败留待重开重试。
      self.dispatchMainAndWait { [weak self] in
        guard let self else { return }
        if self.expandedShortWordsInFlightInput == fullKeys {
          self.expandedShortWordsInFlightInput = ""
        }
        guard let shadow,
              self.partialWordGeneration == generation,
              self.enginePipeline.appliedInputKeys == fullKeys,
              self.externalSuggestionsKind == .none,
              !self.enginePipeline.hasUrgentSelection,
              !self.enginePipeline.hasUrgentClear,
              !self.suggestions.isEmpty
        else {
          // 影子失败无发布: 展开补满排空时通知视图放
          // 行扣住的续抓追加, 不等下一次发布。
          // 270: 失败记 incomplete 不定格, 重开重试。
          if self.enginePipeline.appliedInputKeys == fullKeys {
            self.expandedFillIncompleteInput = fullKeys
          }
          self.noteExpandedFillSettled()
          return
        }
        if !shadow.candidates.isEmpty {
          self.applyExpandedShortWordShadow(
            shadow, fullKeys: fullKeys, preedit: preedit,
            freezeFront: true)
        }
        // 280 补修: 预算截断半成品不定格——apply
        // 记的完成标记清掉, 记 incomplete, 重开
        // 展开重新调度补查剩余音节组。
        if shadow.incomplete {
          if self.expandedShortWordsInput == fullKeys {
            self.expandedShortWordsInput = ""
          }
          self.expandedFillIncompleteInput = fullKeys
          self.noteExpandedFillSettled()
        }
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
