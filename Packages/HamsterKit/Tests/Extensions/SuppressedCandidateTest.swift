//
//  SuppressedCandidateTest.swift
//  HamsterKitTests
//
//  忘记记忆永久抑制 (SuppressionMode.permanent) 纯逻辑测试:
//  码归一化/九键规范形、跨布局命中范围、旧 JSON 兼容。
//  UserDefaults 副作用不在这里测 (需真机 App Group)。
//

@testable import HamsterKit

import XCTest

final class SuppressedCandidateTest: XCTestCase {
  func testNormalizedCandidateCode() {
    XCTAssertEqual(UserDefaults.normalizedCandidateCode("Ni'Hao"), "nihao")
    XCTAssertEqual(UserDefaults.normalizedCandidateCode("64 26"), "6426")
    XCTAssertEqual(UserDefaults.normalizedCandidateCode(""), "")
  }

  func testCanonicalCandidateCodeCrossLayout() {
    // 26 键码与九键码折成同一规范形。
    XCTAssertEqual(UserDefaults.canonicalCandidateCode("nihao"), "64426")
    XCTAssertEqual(UserDefaults.canonicalCandidateCode("64426"), "64426")
    XCTAssertEqual(UserDefaults.canonicalCandidateCode("ni'hao"), "64426")
    // 多音字异读音规范形不同, 不互相误伤。
    XCTAssertNotEqual(
      UserDefaults.canonicalCandidateCode("xing"),
      UserDefaults.canonicalCandidateCode("hang"))
  }

  func testPermanentMatchesAcrossLayouts() {
    // 26 键忘掉, 九键打同读音命中; 反之亦然。
    XCTAssertTrue(UserDefaults.suppressionCodeMatches(
      storedCode: "nihao", matchCodes: ["64426"], mode: .permanent))
    XCTAssertTrue(UserDefaults.suppressionCodeMatches(
      storedCode: "64426", matchCodes: ["nihao"], mode: .permanent))
    // 部分码忘记 (只打 ni 就长按忘掉), 完整码仍命中。
    XCTAssertTrue(UserDefaults.suppressionCodeMatches(
      storedCode: "ni", matchCodes: ["nihao"], mode: .permanent))
    XCTAssertTrue(UserDefaults.suppressionCodeMatches(
      storedCode: "64", matchCodes: ["64426"], mode: .permanent))
    // 简拼码忘记, 完整码命中 (规范形前缀)。
    XCTAssertTrue(UserDefaults.suppressionCodeMatches(
      storedCode: "nh", matchCodes: ["nihao"], mode: .permanent))
  }

  func testPermanentDoesNotMatchDifferentReading() {
    // 行: xing 忘掉不影响 hang。
    XCTAssertFalse(UserDefaults.suppressionCodeMatches(
      storedCode: "xing", matchCodes: ["hang"], mode: .permanent))
    XCTAssertFalse(UserDefaults.suppressionCodeMatches(
      storedCode: "9464", matchCodes: ["4264"], mode: .permanent))
    // 单字母码不做前缀匹配 (至少 2 位), 避免 n 误伤一切。
    XCTAssertFalse(UserDefaults.suppressionCodeMatches(
      storedCode: "n", matchCodes: ["nihao"], mode: .permanent))
  }

  func testHiddenDemotedDoNotMatchAcrossLayouts() {
    // 降权/删除保持既有语义: 不跨布局 (个人词库双码各记)。
    XCTAssertFalse(UserDefaults.suppressionCodeMatches(
      storedCode: "nihao", matchCodes: ["64426"], mode: .hidden))
    XCTAssertFalse(UserDefaults.suppressionCodeMatches(
      storedCode: "64426", matchCodes: ["nihao"], mode: .demoted))
    // 同布局前缀仍命中 (build-109 口径)。
    XCTAssertTrue(UserDefaults.suppressionCodeMatches(
      storedCode: "nihao", matchCodes: ["ni"], mode: .hidden))
    XCTAssertTrue(UserDefaults.suppressionCodeMatches(
      storedCode: "ni'hao", matchCodes: ["nihao"], mode: .demoted))
  }

  func testSuppressedCandidateDecodesLegacyJSON() throws {
    // 旧版本记录没有 updatedAt, 解码为 nil 不整表失败。
    let legacy = #"[{"code":"nihao","text":"你好","mode":"hidden"}]"#
    let decoded = try JSONDecoder().decode(
      [UserDefaults.SuppressedCandidate].self, from: Data(legacy.utf8))
    XCTAssertEqual(decoded.count, 1)
    XCTAssertEqual(decoded.first?.mode, .hidden)
    XCTAssertNil(decoded.first?.updatedAt)
  }

  func testExactExemptDifferentStoredCode() {
    // (dai, 大): da exact 全覆盖, stored 324 != 32, 豁免。
    XCTAssertTrue(UserDefaults.suppressionExactExempt(
      storedCode: "dai", exactReadingCode: "da"))
    // (33, 得到): de dao exact, stored 33 != 33326, 豁免。
    XCTAssertTrue(UserDefaults.suppressionExactExempt(
      storedCode: "33", exactReadingCode: "dedao"))
    // 简拼记录 (nh, 你好) 在 nihao exact 下同样豁免:
    // 抑制只管部分/简拼覆盖, 打全读音是明确要它。
    XCTAssertTrue(UserDefaults.suppressionExactExempt(
      storedCode: "nh", exactReadingCode: "nihao"))
  }

  func testExactExemptSameStoredCodeStillSuppresses() {
    // exact 输入下真忘记: stored 码等于 exact 码不豁免,
    // 记在任一布局都一样 (规范形比较)。
    XCTAssertFalse(UserDefaults.suppressionExactExempt(
      storedCode: "da", exactReadingCode: "da"))
    XCTAssertFalse(UserDefaults.suppressionExactExempt(
      storedCode: "32", exactReadingCode: "da"))
    XCTAssertFalse(UserDefaults.suppressionExactExempt(
      storedCode: "64426", exactReadingCode: "nihao"))
    XCTAssertFalse(UserDefaults.suppressionExactExempt(
      storedCode: "ni'hao", exactReadingCode: "nihao"))
    // exact 读音为空不豁免 (调用方核验失败的兜底)。
    XCTAssertFalse(UserDefaults.suppressionExactExempt(
      storedCode: "dai", exactReadingCode: ""))
  }

  func testPermanentModeRawValueForExport() {
    // 统计导出 suppressedWords 的 mode 直接取 rawValue。
    XCTAssertEqual(UserDefaults.SuppressionMode.permanent.rawValue, "permanent")
  }
}
