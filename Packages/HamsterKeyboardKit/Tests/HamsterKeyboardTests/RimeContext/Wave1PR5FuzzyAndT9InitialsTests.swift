//
//  Wave1PR5FuzzyAndT9InitialsTests.swift
//  HamsterKeyboardKitTests
//
//  Wave 1 / PR-5（任务 B）CI 回归单测（随 HamsterKeyboardKitTests 在 build-ipa.yml 自动执行）：
//  1. 验证 FuzzyPinyin 8 组 16 条规则全部使用带惩罚的 fuzz/ 而非 derive/；
//  2. 验证 T9SyllableInitials 已彻底移除 8 条默认常开模糊声母 derive（68 条精确规则）。
//

import HamsterKit
import XCTest

final class Wave1PR5FuzzyAndT9InitialsTests: XCTestCase {
  func testFuzzyPinyinAllGroupsUseFuzzRulesOnly() {
    XCTAssertEqual(FuzzyPinyin.allGroups.count, 8)
    let allGroupRules = FuzzyPinyin.allGroups.flatMap { FuzzyPinyin.groupRules[$0] ?? [] }
    XCTAssertEqual(allGroupRules.count, 16)
    XCTAssertTrue(allGroupRules.allSatisfy { $0.hasPrefix("fuzz/") })
    XCTAssertFalse(allGroupRules.contains { $0.hasPrefix("derive/") })
    XCTAssertTrue(FuzzyPinyin.rules.allSatisfy { $0.hasPrefix("fuzz/") })
  }

  func testT9SyllableInitialsContainsNoImplicitFuzzyRules() {
    XCTAssertEqual(T9SyllableInitials.rules.count, 68)
    let forbiddenFuzzyDerives: Set<String> = [
      "derive/^hu$/f/",
      "derive/^he$/f/",
      "derive/^ni$/l/",
      "derive/^san$/sh/",
      "derive/^sun$/sh/",
      "derive/^sou$/sh/",
      "derive/^sui$/sh/",
      "derive/^lu$/n/",
    ]
    for rule in T9SyllableInitials.rules {
      XCTAssertFalse(
        forbiddenFuzzyDerives.contains(rule),
        "T9SyllableInitials 不得注入默认常开模糊规则: \(rule)")
    }
    // 确认核心精确首字母规则与 sh 系 4 条精确 2 字母规则完整保留
    XCTAssertTrue(T9SyllableInitials.rules.contains("derive/^([a-z]).{2,}$/$1/"))
    XCTAssertTrue(T9SyllableInitials.rules.contains("derive/^de$/d/"))
    XCTAssertTrue(T9SyllableInitials.rules.contains("derive/^shang$/sh/"))
    XCTAssertTrue(T9SyllableInitials.rules.contains("derive/^shuang$/sh/"))
    XCTAssertTrue(T9SyllableInitials.rules.contains("derive/^shou$/sh/"))
    XCTAssertTrue(T9SyllableInitials.rules.contains("derive/^shui$/sh/"))
  }
}
