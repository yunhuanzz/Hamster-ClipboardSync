//
//  RareCharFilter.swift
//  HamsterKeyboardKit
//
//  生僻字/豆腐块降权 (2026-12-22): san'ge'ke 候选里
//  混着鑫/龘等生僻单字甚至无字形方框, 压在常用词
//  前面。常用字集口径用 GB2312 分级 (系统编码转换
//  判定, 不内嵌字表):
//  - 单字候选: 不在一级常用字集 (二级生僻或 GB2312
//    外) 降到常用词之后 (鑫是二级、龘在集外)。
//  - 多字候选: 含 GB2312 外字符 (扩展区/无字形概率
//    高) 降一档; 二级字组成的常用词 (啰嗦/蟑螂等)
//    不降, 避免误伤。
//  - 学过词豁免; 置顶层在本层之后重排, 置顶天然
//    豁免。非汉字 (字母/数字/标点/emoji) 不判。
//

import Foundation

extension RimeContext {
  /// GB2312 编码 (系统转换判定字集分级)。
  private static let gb2312Encoding = String.Encoding(
    rawValue: CFStringConvertEncodingToNSStringEncoding(
      CFStringEncoding(CFStringEncodings.GB_2312_80.rawValue)))

  @MainActor
  private static var gb2312LevelCache: [Character: Int] = [:]

  /// 汉字 GB2312 分级: 1=一级常用, 2=二级, 0=集外,
  /// nil=非汉字不判。区位码首字节 B0-D7 为一级。
  @MainActor
  static func gb2312Level(_ character: Character) -> Int? {
    guard let scalar = character.unicodeScalars.first,
          character.unicodeScalars.count == 1,
          (0x3400...0x9FFF).contains(scalar.value)
            || scalar.value >= 0x20000
            || (0xF900...0xFAFF).contains(scalar.value)
    else { return nil }
    if let cached = gb2312LevelCache[character] { return cached }
    let level: Int
    if let data = String(character).data(
      using: gb2312Encoding, allowLossyConversion: false),
      data.count == 2, let first = data.first {
      level = first <= 0xD7 ? 1 : 2
    } else {
      level = 0
    }
    gb2312LevelCache[character] = level
    return level
  }

  /// 生僻降权分区 (纯函数, 分级判定可注入单测):
  /// 0=常用/豁免/不判, 1=多字含集外字, 2=生僻单字。
  /// 稳定分区, 组内相对序不变; 全表生僻时只按档排。
  static func demoteRareCandidates(
    _ candidates: [CandidateSuggestion],
    exemptWords: Set<String>,
    level: (Character) -> Int?
  ) -> [CandidateSuggestion] {
    guard candidates.count > 1 else { return candidates }
    func tier(_ candidate: CandidateSuggestion) -> Int {
      guard candidate.index >= 0 || candidate.index == -4,
            !exemptWords.contains(candidate.text) else { return 0 }
      let levels = candidate.text.compactMap { level($0) }
      guard !levels.isEmpty else { return 0 }
      if candidate.text.count == 1 {
        return levels[0] == 1 ? 0 : 2
      }
      return levels.contains(0) ? 1 : 0
    }
    let tiers = candidates.map(tier)
    guard tiers.contains(where: { $0 > 0 }) else { return candidates }
    return [0, 1, 2].flatMap { group in
      candidates.enumerated()
        .filter { tiers[$0.offset] == group }
        .map { $0.element }
    }
  }

  /// 当前候选生僻降权 (主线程): 学过词豁免。
  @MainActor
  func applyRareCharDemotion(
    _ candidates: [CandidateSuggestion]
  ) -> [CandidateSuggestion] {
    Self.demoteRareCandidates(
      candidates, exemptWords: learnedExemptWords(),
      level: { Self.gb2312Level($0) })
  }
}

extension RimeContext {
  /// 词典准入分级 (2026-12-24 词典质量审计 D 案):
  /// 区分两类垃圾——词典条目垃圾 (湸: 8105 字表生僻字
  /// 靠字频地板分进前排) 与组字垃圾 (购物啊/不远的呢
  /// 亲信: 常用字拼的假句, 靠对齐/边界规则治, 不靠
  /// 本分级)。分级口径 GB2312:
  /// - common 常用: 全一级字, 可进前排;
  /// - professional 专名/专业: 多字含二级字无集外字
  ///   (啰嗦/蟑螂/地名), 可进前排但不越常用精确词
  ///   (由对齐分区保序, 本层不打乱);
  /// - rare 生僻: 单字非一级或多字含集外字, 只许
  ///   展开尾部, 永不进前排 (有非生僻候选时)。
  /// 学过/置顶豁免。完整词典来源分级 (base/ext/
  /// tencent/8105 逐表准入) 见 Docs/qizi-dict-audit,
  /// 显示层拿不到来源表, 先用字集分级做准入门。
  enum AdmissionTier: Int {
    case common = 0
    case professional = 1
    case rare = 2
  }

  static func admissionTier(
    _ candidate: CandidateSuggestion,
    exemptWords: Set<String>,
    level: (Character) -> Int?
  ) -> AdmissionTier {
    guard candidate.index >= 0 || candidate.index == -4,
          !exemptWords.contains(candidate.text) else { return .common }
    let levels = candidate.text.compactMap { level($0) }
    guard !levels.isEmpty else { return .common }
    if candidate.text.count == 1 {
      return levels[0] == 1 ? .common : .rare
    }
    if levels.contains(0) { return .rare }
    return levels.contains(2) ? .professional : .common
  }

  /// 准入门 (纯函数可测): rare 稳定沉到全部非 rare
  /// 之后 (展开尾部), common/professional 相对序不变
  /// (不靠本层重排词频, 防专业词被常用组字垃圾压)。
  /// 全表 rare 时原样返回, 不让候选条空白。
  static func applyAdmissionGate(
    _ candidates: [CandidateSuggestion],
    exemptWords: Set<String>,
    level: (Character) -> Int?
  ) -> [CandidateSuggestion] {
    guard candidates.count > 1 else { return candidates }
    let tiers = candidates.map {
      admissionTier($0, exemptWords: exemptWords, level: level)
    }
    guard tiers.contains(.rare),
          tiers.contains(where: { $0 != .rare }) else {
      return candidates
    }
    return candidates.enumerated()
      .filter { tiers[$0.offset] != .rare }.map { $0.element }
      + candidates.enumerated()
        .filter { tiers[$0.offset] == .rare }.map { $0.element }
  }

  @MainActor
  func applyAdmissionGate(
    _ candidates: [CandidateSuggestion]
  ) -> [CandidateSuggestion] {
    Self.applyAdmissionGate(
      candidates, exemptWords: learnedExemptWords(),
      level: { Self.gb2312Level($0) })
  }

  /// 候选质量指标 (自动化测试集口径): 前 N 位生僻
  /// 垃圾率。top1/名次指标在单测里对固定用例集算。
  static func rareGarbageRate(
    _ candidates: [CandidateSuggestion], frontCount: Int,
    level: (Character) -> Int?
  ) -> Double {
    let front = Array(candidates.prefix(frontCount))
    guard !front.isEmpty else { return 0 }
    let rare = front.filter {
      admissionTier($0, exemptWords: [], level: level) == .rare
    }.count
    return Double(rare) / Double(front.count)
  }
}
