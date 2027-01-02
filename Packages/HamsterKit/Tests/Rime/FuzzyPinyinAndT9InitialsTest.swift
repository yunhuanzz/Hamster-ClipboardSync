//
//  FuzzyPinyinAndT9InitialsTest.swift
//  HamsterKitTests
//
//  Wave 1 / PR-5 单元测试：
//  1. FuzzyPinyin 全部 8 组（16 条）及旧版 12 条参考规则均使用带惩罚的 fuzz/，绝不使用 derive/；
//  2. FuzzyPinyin 补丁块生成使用标量 @before 00..NN（零填充），支持嵌套写入与干净移除；
//  3. T9SyllableInitials 已移除 8 条常开硬编码模糊声母 derive（剩余 68 条精确首字母规则，@before 12..79）。
//

@testable import HamsterKit

import XCTest

final class FuzzyPinyinAndT9InitialsTest: XCTestCase {
  func testFuzzyPinyinGroupRulesUseFuzzInsteadOfDerive() {
    XCTAssertEqual(FuzzyPinyin.allGroups.count, 8)
    let flattened = FuzzyPinyin.allGroups.flatMap { FuzzyPinyin.groupRules[$0] ?? [] }
    XCTAssertEqual(flattened.count, 16, "8 组模糊音应生成 16 条双向规则")
    for group in FuzzyPinyin.allGroups {
      let rules = FuzzyPinyin.groupRules[group] ?? []
      XCTAssertEqual(rules.count, 2, "模糊音组 \(group) 应包含双向 2 条规则")
      for rule in rules {
        XCTAssertTrue(rule.hasPrefix("fuzz/"), "模糊音规则必须以 fuzz/ 开头: \(rule)")
        XCTAssertFalse(rule.hasPrefix("derive/"), "禁止在模糊音中使用无惩罚的 derive/: \(rule)")
      }
    }
    for legacyRule in FuzzyPinyin.rules {
      XCTAssertTrue(legacyRule.hasPrefix("fuzz/"), "备查规则同步改为 fuzz/: \(legacyRule)")
    }
  }

  func testFuzzyPinyinAlgebraPatchLinesAndBlockInsertion() {
    let selected = ["z_zh", "n_l"].flatMap { FuzzyPinyin.groupRules[$0] ?? [] }
    let lines = FuzzyPinyin.algebraPatchLines(for: selected)
    XCTAssertEqual(
      lines,
      [
        "speller/algebra/@before 00: fuzz/^zh/z/",
        "speller/algebra/@before 01: fuzz/^z([^h])/zh$1/",
        "speller/algebra/@before 02: fuzz/^l/n/",
        "speller/algebra/@before 03: fuzz/^n/l/",
      ])

    let base = """
      patch:
        translator/word_penalty: 7
      """
    let patched = FuzzyPinyin.insertingFuzzyBlock(into: base, rules: selected)
    XCTAssertTrue(patched.contains("speller/algebra/@before 00: fuzz/^zh/z/"))
    XCTAssertFalse(patched.contains("derive/^zh/z/"))
    let removed = FuzzyPinyin.removingFuzzyBlock(from: patched)
    XCTAssertEqual(removed, base)
  }

  func testT9SyllableInitialsRemovedHardcodedFuzzyDerives() {
    XCTAssertEqual(T9SyllableInitials.rules.count, 68, "移除 8 条常开模糊声母后应为 68 条")
    let removedFuzzyRules: [String] = [
      "derive/^hu$/f/",
      "derive/^he$/f/",
      "derive/^ni$/l/",
      "derive/^san$/sh/",
      "derive/^sun$/sh/",
      "derive/^sou$/sh/",
      "derive/^sui$/sh/",
      "derive/^lu$/n/",
    ]
    for rule in removedFuzzyRules {
      XCTAssertFalse(
        T9SyllableInitials.rules.contains(rule),
        "T9SyllableInitials 不得再包含常开模糊声母规则: \(rule)")
    }

    // 保留的精确 2 字母 sh 规则与核心首字母规则仍在
    for expected in [
      "derive/^([a-z]).{2,}$/$1/",
      "derive/^de$/d/",
      "derive/^shang$/sh/",
      "derive/^shuang$/sh/",
      "derive/^shou$/sh/",
      "derive/^shui$/sh/",
    ] {
      XCTAssertTrue(T9SyllableInitials.rules.contains(expected), "缺少精确首字母规则: \(expected)")
    }

    let patchLines = T9SyllableInitials.algebraPatchLines
    XCTAssertEqual(patchLines.count, 68)
    XCTAssertEqual(patchLines.first, "speller/algebra/@before 12: derive/^([a-z]).{2,}$/$1/")
    XCTAssertEqual(patchLines.last, "speller/algebra/@before 79: derive/^shui$/sh/")
  }
}
