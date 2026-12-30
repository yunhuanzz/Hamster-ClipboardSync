//
//  Phase1bIdleShadow281Test.swift
//  HamsterKeyboardKitTests
//
//  281 (1+4): idle 影子延迟常量 + 前排冻结
//  freezeFrontFive 纯逻辑测试。时序 (连打取消/
//  停手建波/展开立即补) 由 harness sim 计数
//  验证, 真机手感需真机验证。
//

@testable import HamsterKeyboardKit

import XCTest

final class Phase1bIdleShadow281Test: XCTestCase {
  private func candidate(
    _ text: String, index: Int = 0, subtitle: String? = nil
  ) -> CandidateSuggestion {
    CandidateSuggestion(
      index: index, label: "", text: text,
      subtitle: subtitle)
  }

  private func freeze(
    old: [CandidateSuggestion],
    new: [CandidateSuggestion], preedit: String
  ) -> [String] {
    RimeContext.freezeFrontFive(
      old: old, new: new, preedit: preedit,
      tierOf: { _ in .a },
      highFreqOf: { _ in false }
    ).map { $0.text }
  }

  /// idle 延迟分档钉死: >=9 码 280ms, 短组字
  /// 150ms (连打间隔内不建波)。
  func testIdleShadowDelayTiers() {
    XCTAssertEqual(RimeContext.idleShadowDelayLong, 0.28)
    XCTAssertEqual(RimeContext.idleShadowDelayShort, 0.15)
  }

  /// 迟到合并整表重排 + 新增两字 exact 词:
  /// 已显示前 5 相对序不变, 新增词进前排之后
  /// (两字词不是整句例外)。
  func testFreezePreservesFrontFiveOrder() {
    let old = ["天气", "天天", "天下", "天空", "天才", "天意"]
      .map { candidate($0, subtitle: "tian'yi") }
    // 新表把前排完全倒序, 天意 (旧第 6) 提到首位。
    let new = Array(old.reversed())
    let result = freeze(old: old, new: new, preedit: "tian'yi")
    XCTAssertEqual(
      Array(result.prefix(5)),
      ["天气", "天天", "天下", "天空", "天才"])
    XCTAssertEqual(result.last, "天意")
  }

  /// 高质量 exact 全覆盖整句迟到: 插入新表序
  /// 落点 (第 2), 旧前 5 相对序不变。
  func testFreezeInsertsHighQualitySentence() {
    let old = ["添", "天气真的", "天启", "田地", "甜美", "填空"]
      .map { candidate($0) }
    let sentence = candidate(
      "天气怎么样", index: -4,
      subtitle: "tian'qi'zen'me'yang")
    let new = [old[0], sentence] + Array(old.dropFirst())
    let result = freeze(
      old: old, new: new,
      preedit: "tian'qi'zen'me'yang")
    XCTAssertEqual(result[0], "添")
    XCTAssertEqual(result[1], "天气怎么样")
    XCTAssertEqual(
      Array(result[2...6]),
      ["天气真的", "天启", "田地", "甜美", "填空"])
  }

  /// 句首助词拼凑整句 (junk) 即使 exact 全覆盖
  /// 也不进前排, 落前 5 之后。
  func testFreezeBlocksJunkSentence() {
    let old = ["卡爆了", "卡住", "卡片", "卡车", "卡通", "卡号"]
      .map { candidate($0) }
    let junk = candidate(
      "啦爆了好吗", index: -4,
      subtitle: "la'bao'le'hao'ma")
    let new = [junk] + old
    let result = freeze(
      old: old, new: new, preedit: "la'bao'le'hao'ma")
    XCTAssertEqual(
      Array(result.prefix(5)),
      ["卡爆了", "卡住", "卡片", "卡车", "卡通"])
    XCTAssertEqual(result[5], "啦爆了好吗")
  }

  /// 智能纠错整句 (index=-3, >=4 字, 注释吃满
  /// 字数, 非 junk): 错码整句例外进前排
  /// (天气怎么样锚点路径)。
  func testFreezeInsertsCorrectionSentence() {
    let old = ["添", "天气真的", "天启", "田地", "甜美", "填空"]
      .map { candidate($0) }
    let correction = candidate(
      "天气怎么样", index: -3,
      subtitle: "tian'qi'zen'me'yang")
    let new = [old[0], correction] + Array(old.dropFirst())
    let result = freeze(
      old: old, new: new, preedit: "842674933639264")
    XCTAssertEqual(result[1], "天气怎么样")
    XCTAssertEqual(
      Array(result[2...6]),
      ["天气真的", "天启", "田地", "甜美", "填空"])
  }

  /// 例外整句至多插入 3 句, 第 4 句落前排之后。
  func testFreezeCapsInsertedSentences() {
    let old = ["甲一", "甲二", "甲三", "甲四", "甲五"]
      .map { candidate($0) }
    // 五字整句同注释五音节构造 exact 全覆盖。
    let fiveCharSentences = [
      "天气怎么样", "明天去学校", "今天吃火锅", "晚上看电影",
    ].map {
      candidate(
        $0, index: -4, subtitle: "tian'qi'zen'me'yang")
    }
    let new = fiveCharSentences + old
    let result = freeze(
      old: old, new: new,
      preedit: "tian'qi'zen'me'yang")
    XCTAssertEqual(
      Array(result.prefix(3)),
      ["天气怎么样", "明天去学校", "今天吃火锅"])
    XCTAssertEqual(
      Array(result[3...7]),
      ["甲一", "甲二", "甲三", "甲四", "甲五"])
    XCTAssertEqual(result.last, "晚上看电影")
  }


  /// 282: 已在前排的高质量句 (首波补位放进
  /// 前排第 3) 在 idle 全读法新表排第 1 时
  /// 上升到正确落点, 不被补位临时序定格。
  func testFreezeRisesHighQualityFrontSentence() {
    let old = [
      candidate("符号看", subtitle: "fu'hao'kan"),
      candidate("服好看", subtitle: "fu'hao'kan"),
      candidate("符号栏", subtitle: "fu'hao'lan"),
      candidate("对波兰", subtitle: "dui'bo'lan"),
      candidate("对波澜", subtitle: "dui'bo'lan"),
    ]
    let new = [old[2], old[0], old[1], old[3], old[4]]
    let result = freeze(
      old: old, new: new, preedit: "fu'hao'lan")
    XCTAssertEqual(
      result,
      ["符号栏", "符号看", "服好看", "对波兰", "对波澜"])
  }

  // MARK: - 282 首波稀疏同步补位计划

  private func fillPlan(
    preedit: String, remaining: String,
    candidates: [CandidateSuggestion],
    tier: RimeContext.DictTier = .low
  ) -> RimeContext.FirstWaveFillPlan? {
    RimeContext.firstWaveFillPlan(
      preedit: preedit, remainingKeys: remaining,
      candidates: candidates,
      tierOf: { _ in tier },
      highFreqOf: { _ in false })
  }

  /// 首波只有 junk exact 全覆盖 (无
  /// A 档词片分解): 触发补位, 前 2 读法
  /// (dui/fu, 符号栏组合素材在 fu) 部分补位。
  func testFirstWaveFillTriggersOnJunkOnlyHead() {
    let plan = fillPlan(
      preedit: "38 426 526", remaining: "38426526",
      candidates: Array(
        repeating: candidate(
          "都调侃", subtitle: "du'diao'kan"),
        count: 5)
        + [candidate("符号栏", subtitle: "fu'hao'lan")])
    XCTAssertEqual(plan?.readingLimit, 2)
    XCTAssertEqual(plan?.totalReadings, 3)
    XCTAssertEqual(plan?.isPartial, true)
  }

  /// 首波已有高质量全覆盖真词 (长句首选类):
  /// 不触发, 正常打字零新增子查询。
  func testFirstWaveFillSkipsHighQualityHead() {
    let plan = fillPlan(
      preedit: "38 426 526", remaining: "38426526",
      candidates: Array(
        repeating: candidate(
          "都调侃", subtitle: "du'diao'kan"),
        count: 5)
        + [candidate("符号栏", subtitle: "fu'hao'lan")],
      tier: .a)
    XCTAssertNil(plan)
  }

  /// 短组字 (剩余 <6 码) 与锁段 (剩余含字母)
  /// 不触发: 短词首波已可见, 锁段不覆盖选择。
  func testFirstWaveFillSkipsShortAndLocked() {
    XCTAssertNil(fillPlan(
      preedit: "38 426", remaining: "38426",
      candidates: [
        candidate("符号", subtitle: "fu'hao"),
      ]))
    XCTAssertNil(fillPlan(
      preedit: "fu 426 526", remaining: "fu426526",
      candidates: Array(
        repeating: candidate(
          "都调侃", subtitle: "du'diao'kan"),
        count: 5)
        + [candidate("符号栏", subtitle: "fu'hao'lan")]))
  }

  /// 旧前排成员被合并摘除不复活, 其余前排
  /// 相对序不变。
  func testFreezeDoesNotResurrectRemovedFront() {
    let old = ["天气", "天天", "天下", "天空", "天才"]
      .map { candidate($0, subtitle: "tian'yi") }
    let new = [old[4], old[2], old[0]]
    let result = freeze(old: old, new: new, preedit: "tian'yi")
    XCTAssertEqual(result, ["天气", "天下", "天才"])
  }
}
