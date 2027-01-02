//
//  VoiceTranscriptionEngine.swift
//  HamsterKit
//
//  语音转写引擎的统一接口: 采集层只产出 16kHz/16bit/单声道 PCM,
//  引擎负责把 PCM 变成文本。Apple 离线引擎在 HamsterKeyboardKit
//  (依赖 Speech 框架), 豆包流式客户端在本目录 (只依赖 Foundation,
//  设置页的「测试连接」也要用)。
//

import Foundation

/// 引擎回调。全部在主线程调用 (实现方负责切回主线程)。
public struct VoiceEngineCallbacks {
  /// 实时转写预览 (本次听写至今的整段文本: 已定稿段落 +
  /// 当前段落, 不是增量, 也不是只有当前段落)。
  public var onPartial: (String) -> Void
  /// 引擎出错 (建连失败/鉴权失败/识别中断)。调用后引擎停止。
  public var onError: (String) -> Void

  public init(onPartial: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
    self.onPartial = onPartial
    self.onError = onError
  }
}

/// 一次听写的转写引擎。生命周期: start → appendPCM* → finish/cancel。
public protocol VoiceTranscriptionEngine: AnyObject {
  /// 开始一次听写。失败通过 callbacks.onError 报告, 不抛错。
  func start(callbacks: VoiceEngineCallbacks)
  /// 喂入一块 16kHz/16bit/单声道 PCM (小端)。
  func appendPCM(_ data: Data)
  /// 结束并等待最终文本。completion 在主线程调用, 参数为最终转写
  /// (可能为空串 = 没识别到内容)。实现方必须保证 completion 一定
  /// 被调用 (含超时兜底), 键盘不能卡在听写态。
  func finish(completion: @escaping (String) -> Void)
  /// 取消本次听写, 丢弃结果, 不回调 completion。
  func cancel()
}

/// 一次听写的文本累积器: 已定稿段落 + 当前段落。
///
/// 为什么需要它 (build-120 用户视频实证): Apple 离线识别在
/// 停顿后会把 bestTranscription 重置为新一段的文本, 前一段
/// 直接消失; 豆包流式在 definite 分句后 result.text 也可能
/// 只剩当前句。引擎若只是「latestText = 最新 partial」,
/// 松手上屏的就只有最后一句, 前面的话全丢。
///
/// 用法: 引擎把每次 partial 喂 updatePartial, 明确的定稿
/// 信号 (Apple isFinal/任务结束、豆包 definite utterance)
/// 喂 finalizeCurrentSegment / finalizeSegment。displayText
/// 永远是「已定稿 + 当前」的拼接, 预览与上屏都用它。
///
/// updatePartial 还要自己识别「partial 重置」: 新 partial
/// 若不是旧 partial 的延续/修订 (见 isContinuation), 说明
/// 识别器已翻到新一段, 旧段落先定稿再接新段落。反过来,
/// 新 partial 若把已定稿文本整段包含在开头 (累积式返回),
/// 先剥掉那截前缀再接, 避免重复。
public struct VoiceTranscriptAccumulator {
  private var committedSegments: [String] = []
  private var currentSegment = ""

  public init() {}

  /// 本次听写至今的整段文本 (预览/上屏用)。
  public var displayText: String {
    Self.joinSegments(committedSegments + [currentSegment])
  }

  public var isEmpty: Bool {
    committedSegments.allSatisfy { Self.coreCharacters(of: $0).isEmpty }
      && Self.coreCharacters(of: currentSegment).isEmpty
  }

  /// 喂入当前段落的最新 partial (整段当前文本, 不是增量)。
  /// 空 partial 直接忽略: 识别器翻段时可能先给空串, 不能
  /// 因此把已说的话清掉。
  public mutating func updatePartial(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let stripped = strippingCommittedPrefix(from: trimmed)
    // 新 partial 恰好等于已定稿文本 (识别器回退重报): 当前
    // 段落保持不动, 等它继续长。
    guard !stripped.isEmpty else { return }
    if currentSegment.isEmpty {
      currentSegment = stripped
    } else if Self.isContinuation(from: currentSegment, to: stripped) {
      currentSegment = stripped
    } else {
      // partial 重置 = 识别器翻到新一段: 旧段落定稿, 新
      // 段落从 stripped 开始 (已剥掉累积式返回的定稿前缀)。
      finalizeCurrentSegment()
      currentSegment = stripped
    }
  }

  /// 明确的定稿信号: 当前段落封存, 下一段重新开始。
  public mutating func finalizeCurrentSegment() {
    let segment = currentSegment.trimmingCharacters(in: .whitespacesAndNewlines)
    currentSegment = ""
    guard !segment.isEmpty else { return }
    committedSegments.append(segment)
  }

  /// 定稿信号自带最终文本时用 (如豆包 definite utterance)。
  /// text 必须是这一段自己的文本, 不是累积整段。当前段落
  /// 为空时直接封存 (与已定稿相同也照封: 那是用户真的把
  /// 同一句说了两遍, 不能当累积重报剥掉); 当前段落非空
  /// 时先按 partial 规则并入再封存。
  public mutating func finalizeSegment(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      finalizeCurrentSegment()
      return
    }
    if currentSegment.isEmpty {
      committedSegments.append(trimmed)
    } else {
      updatePartial(trimmed)
      finalizeCurrentSegment()
    }
  }

  public mutating func reset() {
    committedSegments = []
    currentSegment = ""
  }

  // MARK: - 拼接

  /// 段落拼接: 去重叠、补标点。段落本身不被改写, 纯函数。
  public static func joinSegments(_ segments: [String]) -> String {
    var result = ""
    for segment in segments {
      let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      result = result.isEmpty ? trimmed : joinPair(result, trimmed)
    }
    return result
  }

  private static func joinPair(_ previous: String, _ next: String) -> String {
    // 尾-首重叠去重: 重启的识别任务/新一句可能把上一段
    // 结尾几个字重报一遍 (「…我喜欢北京」+「北京的天气
    // 很好」)。重叠至少 2 个实字、且不能吞掉整段 next
    // (整段相同是用户真的重复说, 保留)。
    let previousCore = coreCharacters(of: previous)
    let nextCore = coreCharacters(of: next)
    // 整段 next 恰是 previous 的尾巴 (重启任务把上一段结尾
    // 整句重报): 直接丢弃, 不再拼一遍。next 与 previous
    // 全等时不走这条 (可能是用户真重复说, 保留)。
    if nextCore.count >= 3, previousCore.count > nextCore.count,
       Array(previousCore.suffix(nextCore.count)) == nextCore {
      return previous
    }
    let maxOverlap = min(previousCore.count, nextCore.count - 1)
    if maxOverlap >= 2 {
      var overlap = maxOverlap
      while overlap >= 2 {
        if Array(previousCore.suffix(overlap)) == Array(nextCore.prefix(overlap)) {
          let remainder = droppingCoreCharacters(overlap, from: next)
          return previous + remainder
        }
        overlap -= 1
      }
    }
    let previousLast = previous.last
    let nextFirst = next.first
    if let previousLast, isPunctuation(previousLast) {
      // 上一段已有标点收尾: 丢掉下一段开头的弱标点再直连。
      return previous + String(next.drop(while: { isWeakLeadingPunctuation($0) }))
    }
    if let nextFirst, isPunctuation(nextFirst) {
      return previous + next
    }
    // 两段都无标点: 英文词间补空格, 中文补逗号 (停顿分段
    // 多为句中停顿, 逗号比句号稳妥)。
    if let previousLast, let nextFirst,
       previousLast.isASCII, nextFirst.isASCII,
       previousLast.isLetter || previousLast.isNumber,
       nextFirst.isLetter || nextFirst.isNumber {
      return previous + " " + next
    }
    return previous + "，" + next
  }

  // MARK: - 重置/延续判定

  /// 新 partial 是不是旧 partial 的延续或修订。
  /// 延续: 一方是另一方的前缀 (长大/尾部修订), 或两者有
  /// 足够长的公共子串 (句首同音字修订如「他说…」→「她
  /// 说…」公共前缀为 0 但后文全同)。重置: 新段与旧段
  /// 基本无关, 或新段骤然缩短到旧段一半以下且非前缀关系
  /// (翻段后新句刚开头)。宁可误判重置 (多留一段、可能
  /// 有重复) 也不能误判延续 (前一段被覆盖丢失)。
  private static func isContinuation(from old: String, to new: String) -> Bool {
    let oldCore = coreCharacters(of: old)
    let newCore = coreCharacters(of: new)
    if oldCore.isEmpty || newCore.isEmpty { return true }
    if newCore.starts(with: oldCore) || oldCore.starts(with: newCore) { return true }
    if newCore.count * 2 < oldCore.count { return false }
    let threshold = max(2, (min(oldCore.count, newCore.count) * 2 + 2) / 3)
    return longestCommonSubstringLength(oldCore, newCore) >= threshold
  }

  private static func longestCommonSubstringLength(_ a: [Character], _ b: [Character]) -> Int {
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    var previousRow = [Int](repeating: 0, count: b.count + 1)
    var best = 0
    for i in 1...a.count {
      var currentRow = [Int](repeating: 0, count: b.count + 1)
      for j in 1...b.count where a[i - 1] == b[j - 1] {
        currentRow[j] = previousRow[j - 1] + 1
        if currentRow[j] > best { best = currentRow[j] }
      }
      previousRow = currentRow
    }
    return best
  }

  /// 累积式返回剥前缀: 新 partial 若以已定稿整段文本开头,
  /// 只保留其后新增部分; 恰好等于已定稿时返回空串。
  private func strippingCommittedPrefix(from text: String) -> String {
    guard !committedSegments.isEmpty else { return text }
    let committedCore = Self.coreCharacters(of: Self.joinSegments(committedSegments))
    let textCore = Self.coreCharacters(of: text)
    guard !committedCore.isEmpty else { return text }
    // 重报已定稿尾部 (重启任务把上一句又识别一遍, partial
    // 只剩那一句): 是已定稿后缀就整段丢弃, 免得重复上屏。
    if textCore.count >= 3, textCore.count < committedCore.count,
       Array(committedCore.suffix(textCore.count)) == textCore {
      return ""
    }
    guard textCore.count >= committedCore.count,
          textCore.starts(with: committedCore)
    else { return text }
    if textCore.count == committedCore.count { return "" }
    // 余下部分开头若带定稿段尾的标点 (如句号), 一并丢掉,
    // 拼接时由已定稿段自己的标点收尾, 免得双句号。
    let remainder = Self.droppingCoreCharacters(committedCore.count, from: text)
    return String(remainder.drop(while: { Self.isPunctuation($0) || $0 == " " }))
  }

  // MARK: - 字符工具

  /// 实字 = 字母/数字/CJK (标点、空格、表情不算), 比较与
  /// 去重都只看实字, 标点差异不影响判定。
  private static func coreCharacters(of text: String) -> [Character] {
    text.filter { character in
      guard let scalar = character.unicodeScalars.first else { return false }
      return CharacterSet.alphanumerics.contains(scalar)
    }
  }

  /// 从字符串头部丢掉 count 个实字, 并连带丢掉其后紧跟的
  /// 弱标点/空格 (累积式文本里定稿段尾的句号等)。
  private static func droppingCoreCharacters(_ count: Int, from text: String) -> String {
    var remaining = count
    var index = text.startIndex
    while index < text.endIndex, remaining > 0 {
      let character = text[index]
      if let scalar = character.unicodeScalars.first,
         CharacterSet.alphanumerics.contains(scalar) {
        remaining -= 1
      }
      index = text.index(after: index)
    }
    let rest = text[index...]
    return String(rest.drop(while: { isWeakLeadingPunctuation($0) || $0 == " " }))
  }

  private static func isPunctuation(_ character: Character) -> Bool {
    "，。！？；：、…,.!?;:".contains(character)
  }

  private static func isWeakLeadingPunctuation(_ character: Character) -> Bool {
    "，；：、,;:".contains(character)
  }
}

/// 语音最终文本口头禅去重 (2026-12-23 用户: 思考时说
/// 「就是就是」上屏只留一个)。只折叠相邻重复的填充词,
/// 真重复 (谢谢谢谢/哈哈/看看/妈妈) 不在名单内不动;
/// 只在最终上屏前跑, 预览不改。
public enum VoiceFillerDedup {
  static let fillers = [
    "就是说", "怎么说呢", "就是", "然后", "那个", "这个",
    "嗯", "啊", "呃", "额",
  ]

  public static func deduplicate(_ text: String) -> String {
    var result = text
    for filler in fillers {
      // 相邻重复 (中间可带弱标点/空格) 折叠为一个, 反复
      // 到不再变化 (就是就是就是 -> 就是)。
      var changed = true
      while changed {
        changed = false
        for separator in ["", "，", ",", "、", " "] {
          let doubled = filler + separator + filler
          if result.contains(doubled) {
            result = result.replacingOccurrences(
              of: doubled, with: filler)
            changed = true
          }
        }
      }
    }
    return result
  }
}
