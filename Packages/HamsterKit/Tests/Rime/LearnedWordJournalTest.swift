//
//  LearnedWordJournalTest.swift
//  HamsterKitTests
//
//  栖字记忆词日志 + 布局方案绑定纯逻辑测试。
//

@testable import HamsterKit

import XCTest

final class LearnedWordJournalTest: XCTestCase {
  func testShouldRecord() {
    XCTAssertTrue(LearnedWordJournal.shouldRecord(word: "你好", code: "64426"))
    XCTAssertTrue(LearnedWordJournal.shouldRecord(word: "你好", code: "nihao"))
    XCTAssertFalse(LearnedWordJournal.shouldRecord(word: "hello", code: "hello"))
    XCTAssertFalse(LearnedWordJournal.shouldRecord(word: "你好", code: ""))
    XCTAssertFalse(LearnedWordJournal.shouldRecord(word: "这是一个很长的整句上屏文字", code: "zhe"))
  }

  func testRecordingCountsAndUpdates() {
    let t0 = Date(timeIntervalSince1970: 1000)
    let t1 = Date(timeIntervalSince1970: 2000)
    var entries = LearnedWordJournal.recording(
      word: "可以", code: "539", pinyin: "ke yi", at: t0, into: [])
    entries = LearnedWordJournal.recording(
      word: "可以", code: "539", pinyin: nil, at: t1, into: entries)
    XCTAssertEqual(entries.count, 1)
    XCTAssertEqual(entries[0].count, 2)
    XCTAssertEqual(entries[0].pinyin, "ke yi")
    XCTAssertEqual(entries[0].lastUsedAt, t1)
  }

  func testUndoing() {
    let t0 = Date(timeIntervalSince1970: 1000)
    var entries = LearnedWordJournal.recording(
      word: "可以", code: "539", pinyin: nil, at: t0, into: [])
    entries = LearnedWordJournal.undoing(word: "可以", code: "539", in: entries)
    XCTAssertTrue(entries.isEmpty)
    // 撤销不存在的条目无副作用。
    XCTAssertTrue(LearnedWordJournal.undoing(word: "没有", code: "66", in: entries).isEmpty)
  }

  func testLayoutSchemaBinding() {
    XCTAssertEqual(QiziLayoutSchema.schema(isNineGrid: true).schemaId, "t9")
    XCTAssertEqual(QiziLayoutSchema.schema(isNineGrid: false).schemaId, "rime_ice")
    XCTAssertTrue(QiziLayoutSchema.isNineGrid(useKeyboardType: "chineseNineGrid"))
    XCTAssertFalse(QiziLayoutSchema.isNineGrid(useKeyboardType: "chinese"))
    XCTAssertFalse(QiziLayoutSchema.isNineGrid(useKeyboardType: nil))
    XCTAssertEqual(QiziLayoutSchema.bundled.map { $0.schemaId }, ["rime_ice", "t9"])
  }
}
