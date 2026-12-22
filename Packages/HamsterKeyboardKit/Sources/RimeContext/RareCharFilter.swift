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
