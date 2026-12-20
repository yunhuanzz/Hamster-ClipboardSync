//
//  PersonalDictionaryStoreTest.swift
//  HamsterKitTests
//
//  栖字个人词库数据层纯函数测试: 快照解析 / 拼音归一化与校验。
//  文件与 UserDefaults 副作用不在这里测 (需真机 App Group)。
//

@testable import HamsterKit

import XCTest

final class PersonalDictionaryStoreTest: XCTestCase {
  func testParseUserDBSnapshot() {
    let content = """
    # Rime user dictionary
    #@/db_name\trime_ice
    #@/db_type\tuserdb
    #@/tick\t12345
    ni hao\t你好\tc=3 d=0.99 t=120
    sheng xiao ba\t生效吧\tc=1 d=1 t=12345
    ni hao\t拟好\tc=-1 d=0 t=99
    S;床前明月光\t疑是地上霜\tc=1 d=0 t=0
    huai ci\t-\tc=1 d=0 t=1
    wu yuan\t无元数据
    """
    let words = PersonalDictionaryStore.parseUserDBSnapshot(content, database: "rime_ice")
    XCTAssertEqual(words.count, 3)
    XCTAssertEqual(words[0].word, "你好")
    XCTAssertEqual(words[0].code, "ni hao")
    XCTAssertEqual(words[0].count, 3)
    XCTAssertEqual(words[0].tick, 120)
    XCTAssertEqual(words[1].word, "生效吧")
    XCTAssertEqual(words[2].word, "无元数据")
    XCTAssertEqual(words[2].count, 0)
  }

  func testParseT9Snapshot() {
    let content = "64 26\t你好\tc=5 d=0.5 t=200\n"
    let words = PersonalDictionaryStore.parseUserDBSnapshot(content, database: "t9")
    XCTAssertEqual(words.count, 1)
    XCTAssertEqual(words[0].code, "64 26")
    XCTAssertEqual(words[0].count, 5)
  }

  func testNormalizedPinyin() {
    XCTAssertEqual(PersonalDictionaryStore.normalizedPinyin("Ni Hao"), "ni hao")
    XCTAssertEqual(PersonalDictionaryStore.normalizedPinyin("ni'hao"), "ni hao")
    XCTAssertEqual(PersonalDictionaryStore.normalizedPinyin("  ni   hao  "), "ni hao")
    XCTAssertEqual(PersonalDictionaryStore.normalizedPinyin("lü"), "lv")
    XCTAssertNil(PersonalDictionaryStore.normalizedPinyin(""))
    XCTAssertNil(PersonalDictionaryStore.normalizedPinyin("ni3 hao"))
    XCTAssertNil(PersonalDictionaryStore.normalizedPinyin("你好"))
  }

  func testValidate() throws {
    let result = try PersonalDictionaryStore.validate(word: " 栖字 ", pinyin: "Qi Zi")
    XCTAssertEqual(result.word, "栖字")
    XCTAssertEqual(result.pinyin, "qi zi")

    XCTAssertThrowsError(try PersonalDictionaryStore.validate(word: "", pinyin: "qi zi"))
    XCTAssertThrowsError(try PersonalDictionaryStore.validate(word: "栖字", pinyin: ""))
    XCTAssertThrowsError(try PersonalDictionaryStore.validate(word: "栖字", pinyin: "qi zzz"))
    XCTAssertThrowsError(try PersonalDictionaryStore.validate(word: "栖\t字", pinyin: "qi zi"))
  }

  func testOverlayWeights() {
    XCTAssertEqual(PersonalWordLevel.manual.overlayWeight, CustomPhraseStore.defaultWeight)
    XCTAssertLessThan(PersonalWordLevel.manual.overlayWeight, PersonalWordLevel.boosted.overlayWeight)
    XCTAssertLessThan(PersonalWordLevel.boosted.overlayWeight, PersonalWordLevel.pinned.overlayWeight)
  }
}
