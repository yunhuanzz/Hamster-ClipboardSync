//
//  Phase1PerfStateTest.swift
//  HamsterKeyboardKitTests
//
//  280 第一阶段性能与状态止血: 锁拼音排队重定位
//  (sidebarTapTarget 对齐)、影子单波预算、候选
//  发布版本结构的纯逻辑测试。真机时序 (排队执行
//  当刻状态) 需真机验证, 这里只钉纯函数语义。
//

@testable import HamsterKeyboardKit

import XCTest

final class Phase1PerfStateTest: XCTestCase {
  /// 连选三拼音后选第四个: 每锁一段, 下一段目标
  /// 坐标按最新剩余串重定位, 不漂移不回跳。
  /// yin'bi'xing'dong 逐段锁 (历史真机序列)。
  func testRelocalizeFourthSyllableAfterThreeLocks() {
    // 锁 yin 后剩余 yin + bi'xing'dong 码。
    let afterYin = RimeContext.sidebarTapTarget(
      symbol: "bi", remainingKeys: "yin2494643664",
      segments: ["yin", "bi", "xing", "dong"])
    XCTAssertEqual(afterYin?.startPos, 3)
    XCTAssertEqual(afterYin?.count, 2)
    // 锁 bi 后剩余 yinbi + xing'dong 码, 点 xing。
    let afterBi = RimeContext.sidebarTapTarget(
      symbol: "xing", remainingKeys: "yinbi94643664",
      segments: ["yin", "bi", "xing", "dong"])
    XCTAssertEqual(afterBi?.startPos, 5)
    XCTAssertEqual(afterBi?.count, 4)
    // 锁 xing 后点第四段 dong。
    let afterXing = RimeContext.sidebarTapTarget(
      symbol: "dong", remainingKeys: "yinbixing3664",
      segments: ["yin", "bi", "xing", "dong"])
    XCTAssertEqual(afterXing?.startPos, 9)
    XCTAssertEqual(afterXing?.count, 4)
  }

  /// 排队期间输入已变、被点音节与最新目标段码
  /// 对不齐: 重定位返回 nil, 调用方明确取消,
  /// 不许用旧坐标锁错段。
  func testRelocalizeStaleSymbolCancels() {
    // tap 时想锁 tai, 排队期间剩余已变成 man 组。
    let stale = RimeContext.sidebarTapTarget(
      symbol: "tai", remainingKeys: "62622653",
      segments: ["626", "226", "53"])
    XCTAssertNil(stale)
    // 同段异读 (同码) 仍可重定位: 点 nan 锁 626。
    let sameCode = RimeContext.sidebarTapTarget(
      symbol: "nan", remainingKeys: "62622653",
      segments: ["626", "226", "53"])
    XCTAssertEqual(sameCode?.startPos, 0)
    XCTAssertEqual(sameCode?.count, 3)
  }

  /// 单波预算 (计数): 额度内可吃, 耗尽拒绝;
  /// 不设预算 (展开按需) 不限。
  func testShadowBudgetUnits() {
    let pipeline = EnginePipelineState.shared
    pipeline.endShadowBudget()
    XCTAssertTrue(pipeline.consumeShadowUnit())
    pipeline.beginShadowBudget(units: 2)
    XCTAssertTrue(pipeline.consumeShadowUnit())
    XCTAssertTrue(pipeline.consumeShadowUnit())
    XCTAssertFalse(pipeline.consumeShadowUnit())
    XCTAssertEqual(pipeline.shadowBudgetRemaining, 0)
    pipeline.endShadowBudget()
    XCTAssertNil(pipeline.shadowBudgetRemaining)
    XCTAssertTrue(pipeline.consumeShadowUnit())
  }

  /// 发布版本结构: 同版本相等、wave 变化不等。
  func testCandidatePublicationVersionEquality() {
    var version = RimeContext.CandidatePublicationVersion(
      compositionID: 3, generation: 7, wave: 1,
      snapshotVersion: 42)
    let same = version
    XCTAssertEqual(version, same)
    version.wave = 2
    XCTAssertNotEqual(version, same)
  }

  /// 280 补修发布版本读者: 同 composition 同
  /// 输入可 text 找回; composition 已换或输入
  /// 已变禁止找回 (走 tapInput 校验); tapInput
  /// 为空保持放行; generation 单独变化 (点选
  /// 自身 bump 后同输入波次) 不否决。
  func testPublicationAllowsTextRecovery() {
    let tap = RimeContext.CandidatePublicationVersion(
      compositionID: 3, generation: 7, wave: 1,
      snapshotVersion: 42)
    var current = tap
    current.wave = 2
    current.snapshotVersion = 43
    XCTAssertTrue(
      RimeContext.publicationAllowsTextRecovery(
        tap: tap, current: current,
        tapInput: "9426", appliedInput: "9426"))
    current.generation = 8
    XCTAssertTrue(
      RimeContext.publicationAllowsTextRecovery(
        tap: tap, current: current,
        tapInput: "9426", appliedInput: "9426"))
    XCTAssertFalse(
      RimeContext.publicationAllowsTextRecovery(
        tap: tap, current: current,
        tapInput: "9426", appliedInput: "94268"))
    current.compositionID = 4
    XCTAssertFalse(
      RimeContext.publicationAllowsTextRecovery(
        tap: tap, current: current,
        tapInput: "9426", appliedInput: "9426"))
    XCTAssertTrue(
      RimeContext.publicationAllowsTextRecovery(
        tap: tap, current: tap,
        tapInput: "", appliedInput: "94268"))
  }
}
