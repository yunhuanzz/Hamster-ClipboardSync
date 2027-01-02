//
//  AssociationStoreTest.swift
//  HamsterKeyboardKitTests
//
//  栖字下文联想学习对子 (build-109: 出现 1 次就展示、学到
//  的排内置表前面、整句不进表)。
//

@testable import HamsterKeyboardKit

import HamsterKit
import XCTest

final class AssociationStoreTest: XCTestCase {
  private var savedAssociations: [UserDefaults.LearnedAssociation] = []

  override func setUp() {
    super.setUp()
    savedAssociations = UserDefaults.hamster.learnedAssociations
    UserDefaults.hamster.learnedAssociations = []
  }

  override func tearDown() {
    UserDefaults.hamster.learnedAssociations = savedAssociations
    super.tearDown()
  }

  func testLearnedPairShowsAfterOneOccurrenceAndRanksFirst() {
    // 反复打 福建省厦门市: 记一对后, 提交福建省时厦门市第一。
    AssociationStore.recordLearnedPair(previous: "福建省", next: "厦门市")
    XCTAssertEqual(AssociationStore.suggestions(after: "福建省").first, "厦门市")
    AssociationStore.recordLearnedPair(previous: "福建省", next: "厦门市")
    XCTAssertEqual(AssociationStore.suggestions(after: "福建省").first, "厦门市")
  }

  func testLearnedPairBeatsBundled() {
    // 内置表: 床前明月光 -> 疑是地上霜; 自己学到的接续优先。
    AssociationStore.recordLearnedPair(previous: "床前明月光", next: "厦门市")
    XCTAssertEqual(AssociationStore.suggestions(after: "床前明月光").first, "厦门市")
  }

  func testSingleCharSegmentPairLearnedAndShown() {
    // 单字段也学也展示 (的->都); 两段都单字不记 (太泛)。
    AssociationStore.recordLearnedPair(previous: "的", next: "都还")
    XCTAssertEqual(AssociationStore.suggestions(after: "的").first, "都还")
    XCTAssertEqual(AssociationStore.suggestions(after: "真的").first, "都还")
    AssociationStore.recordLearnedPair(previous: "了", next: "吗")
    XCTAssertFalse(
      UserDefaults.hamster.learnedAssociations.contains { $0.prev == "了" })
  }

  func testLongSentencePairNotRecorded() {
    AssociationStore.recordLearnedPair(
      previous: "这是一个很长的整句提交文字啊", next: "厦门市")
    XCTAssertTrue(UserDefaults.hamster.learnedAssociations.isEmpty)
  }
}
