//
//  RareCharFilterTest.swift
//  HamsterKeyboardKitTests
//
//  生僻字/豆腐块降权 (2026-12-22): san'ge'ke 候选
//  鑫/龘压常用词; 学过/置顶豁免 (置顶层后置重排)。
//

@testable import HamsterKeyboardKit

import XCTest

final class RareCharFilterTest: XCTestCase {
  private func candidate(_ text: String, index: Int) -> CandidateSuggestion {
    CandidateSuggestion(index: index, label: "", text: text)
  }

  @MainActor
  func testGB2312Levels() {
    XCTAssertEqual(RimeContext.gb2312Level("三"), 1)
    XCTAssertEqual(RimeContext.gb2312Level("鑫"), 2)
    XCTAssertEqual(RimeContext.gb2312Level("龘"), 0)
    XCTAssertNil(RimeContext.gb2312Level("a"))
  }

  func testRareSingleDemotedBelowCommonWords() {
    let levels: [Character: Int] = [
      "三": 1, "个": 1, "客": 1, "鑫": 2, "龘": 0, "啰": 0, "嗦": 2,
    ]
    let demoted = RimeContext.demoteRareCandidates(
      [
        candidate("鑫", index: 0),
        candidate("三个", index: 1),
        candidate("龘", index: 2),
        candidate("三个客", index: 3),
        candidate("啰嗦", index: 4),
      ],
      exemptWords: [],
      level: { levels[$0] })
    // 常用词在前; 含集外字的多字词降一档; 生僻单字
    // 沉底。啰嗦含集外字降档但仍在生僻单字之前。
    XCTAssertEqual(
      demoted.map { $0.text }, ["三个", "三个客", "啰嗦", "鑫", "龘"])
  }

  func testLearnedExemptStays() {
    let demoted = RimeContext.demoteRareCandidates(
      [candidate("鑫", index: 0), candidate("三个", index: 1)],
      exemptWords: ["鑫"],
      level: { $0 == "鑫" ? 2 : 1 })
    XCTAssertEqual(demoted.map { $0.text }, ["鑫", "三个"])
  }

  func testLevel2WordNotDemoted() {
    // 二级字常用词 (蟑螂) 不降。
    let levels: [Character: Int] = ["蟑": 2, "螂": 2, "章": 1, "狼": 1]
    let demoted = RimeContext.demoteRareCandidates(
      [candidate("蟑螂", index: 0), candidate("章狼", index: 1)],
      exemptWords: [],
      level: { levels[$0] })
    XCTAssertEqual(demoted.map { $0.text }, ["蟑螂", "章狼"])
  }

  // 分级门类内 (审计 4): 数字同码异读 sameCode 不与
  // 精确同组; D 精确不直接摘除; 非汉字准入尾判
  // rare 沉尾, B超不误伤。
  func testTierExactnessSameCodeAndDExactKept() {
    func c(_ t: String, _ sub: String, _ i: Int)
      -> CandidateSuggestion {
      CandidateSuggestion(
        index: i, label: "", text: t, subtitle: sub)
    }
    let segments = ["mei", "rong", "de"]
    XCTAssertEqual(
      RimeContext.tierExactness(
        c("内容的", "nei rong de", 0),
        remainingInput: "634766433", segments: segments),
      .sameCode)
    XCTAssertEqual(
      RimeContext.tierExactness(
        c("美容的", "mei rong de", 1),
        remainingInput: "634766433", segments: segments),
      .exact)
    let gated = RimeContext.applyDictTierGate(
      [c("内容的", "nei rong de", 0),
       c("美容的", "mei rong de", 1),
       c("美容地", "mei rong de", 2)],
      remainingInput: "634766433", expanded: false,
      exemptWords: [],
      tierOf: { $0 == "美容地" ? .d : .a },
      segments: segments)
    // D 精确美容地保留排 A 精确之后; A 同码异读
    // 内容 的不算 A exact, 终局分区再沉 class3。
    XCTAssertTrue(gated.map { $0.text }.contains("美容地"))
    let partitioned = RimeContext
      .enforceFullCoverageBeforePrefix(
        gated, preedit: "mei'rong'de")
    XCTAssertEqual(partitioned.map { $0.text },
                   ["美容的", "美容地", "内容的"])
    XCTAssertEqual(
      RimeContext.admissionTier(
        candidate("HCl", index: 0), exemptWords: [],
        level: { _ in nil }),
      .rare)
    XCTAssertEqual(
      RimeContext.admissionTier(
        candidate("B超", index: 1), exemptWords: [],
        level: { $0 == "超" ? 1 : nil }),
      .common)
  }

  /// 按 Tools/slim_ipa_payload.py::rice_encode 同一位流格式编码
  /// (count u32le + k u8 + shift u8 + MSB-first 商一元码 + k 位余数),
  /// 用于端到端验证 tier_c_hashes.rice (shift=4) 解码与分级查表。
  private func encodeRiceHashes(
    _ rawHashes: [UInt32], k: Int = 14, shift: Int = 4
  ) -> Data {
    let shifted = Array(
      Set(rawHashes.map { $0 >> UInt32(shift) })).sorted()
    var bytes: [UInt8] = [
      UInt8(shifted.count & 0xFF),
      UInt8((shifted.count >> 8) & 0xFF),
      UInt8((shifted.count >> 16) & 0xFF),
      UInt8((shifted.count >> 24) & 0xFF),
      UInt8(k),
      UInt8(shift),
    ]
    var acc: UInt32 = 0
    var accBits = 0
    func push(_ value: UInt32, bits: Int) {
      acc = (acc << UInt32(bits)) | value
      accBits += bits
      while accBits >= 8 {
        accBits -= 8
        bytes.append(UInt8((acc >> UInt32(accBits)) & 0xFF))
      }
      acc &= accBits > 0 ? ((UInt32(1) << UInt32(accBits)) - 1) : 0
    }
    var prev: UInt32 = 0
    let remMask: UInt32 = (UInt32(1) << UInt32(k)) - 1
    for hash in shifted {
      let delta = hash - prev
      prev = hash
      var q = Int(delta >> UInt32(k))
      while q >= 16 {
        push(0xFFFF, bits: 16)
        q -= 16
      }
      if q > 0 {
        push((UInt32(1) << UInt32(q)) - 1, bits: q)
      }
      push(0, bits: 1)
      push(delta & remMask, bits: k)
    }
    if accBits > 0 {
      bytes.append(UInt8((acc << UInt32(8 - accBits)) & 0xFF))
    }
    return Data(bytes)
  }

  /// Wave 0 / PR-2: 正式包 tier_c_hashes.rice 使用 shift=4
  /// (28 位截断), 查序改为 dHashes -> aHashes -> cHashes 后,
  /// 与 C 表高 28 位碰撞的 Tier A 常用词不再误判为 Tier C,
  /// 同时 D 表与例外表优先级及真 C / low 判定保持不变。
  func testDictTierIndexRiceShift4DoesNotMisclassifyTierA() {
    let wordA = "天气"
    let wordC = "冷僻词样例"
    let wordD = "脏词样例"
    let wordLow = "未知拼凑词样例"
    let wordExceptionC = "例外词样例"

    let hA = RimeContext.DictTierIndex.fnv1a32(wordA)
    let hC = RimeContext.DictTierIndex.fnv1a32(wordC)
    let hD = RimeContext.DictTierIndex.fnv1a32(wordD)
    let hExc = RimeContext.DictTierIndex.fnv1a32(wordExceptionC)
    // 构造一个 32 位不等但右移 4 位后与 wordA 完全碰撞的 C 词 hash,
    // 复现正式包 tier_c_hashes.rice (shift=4) 0.38% 常用词误杀。
    let collidingCHash = hA ^ 0x1
    XCTAssertNotEqual(collidingCHash, hA)
    XCTAssertEqual(collidingCHash >> 4, hA >> 4)

    let riceData = encodeRiceHashes(
      [collidingCHash, hC], k: 14, shift: 4)
    let decodedC = RimeContext.DictTierIndex.decodeRiceHashes(
      riceData)
    XCTAssertEqual(decodedC.shift, 4)
    XCTAssertTrue(decodedC.hashes.contains(hA >> 4))
    XCTAssertTrue(decodedC.hashes.contains(hC >> 4))

    let index = RimeContext.DictTierIndex(
      aHashes: [hA, hD, hExc].sorted(),
      aShift: 0,
      cHashes: decodedC.hashes,
      cShift: decodedC.shift,
      dHashes: [hD],
      exceptions: [wordExceptionC: .c],
      highHashes: [],
      extremeSingleHashes: [])

    XCTAssertEqual(index.tier(of: wordA), .a)
    XCTAssertEqual(index.tier(of: wordD), .d)
    XCTAssertEqual(index.tier(of: wordExceptionC), .c)
    XCTAssertEqual(index.tier(of: wordC), .c)
    XCTAssertEqual(index.tier(of: wordLow), .low)
  }

  /// Wave 0 / PR-2 全量回归: 加载包内真实 tier_a_hashes /
  /// tier_c_hashes / tier_d_hashes, 将 C 表编码为正式包同款
  /// tier_c_hashes.rice (shift=4) 并解码, 遍历全部 Tier A hash
  /// (排除与 D 表 32 位重合项) 验证旧查序会有 >1,000 条误判、
  /// 新查序 (dHashes -> aHashes -> cHashes) 误判为 Tier C 数为 0。
  func testBundledTierAHaveZeroRiceShift4FalsePositives() throws {
    let bundleIndex = try XCTUnwrap(
      RimeContext.DictTierIndex.loadFromBundle(),
      "Expected bundled tier hash tables in HamsterKeyboardKit resources")
    XCTAssertGreaterThan(bundleIndex.aHashes.count, 300_000)
    XCTAssertGreaterThan(bundleIndex.cHashes.count, 900_000)

    let riceData = encodeRiceHashes(
      bundleIndex.cHashes, k: 8, shift: 4)
    let decodedC = RimeContext.DictTierIndex.decodeRiceHashes(
      riceData)
    XCTAssertEqual(decodedC.shift, 4)
    XCTAssertFalse(decodedC.hashes.isEmpty)

    let riceIndex = RimeContext.DictTierIndex(
      aHashes: bundleIndex.aHashes,
      aShift: 0,
      cHashes: decodedC.hashes,
      cShift: decodedC.shift,
      dHashes: bundleIndex.dHashes,
      exceptions: bundleIndex.exceptions,
      highHashes: [],
      extremeSingleHashes: [])

    let dSet = Set(bundleIndex.dHashes)
    let cShift4Set = Set(decodedC.hashes)
    var oldOrderFalsePositives = 0
    var newOrderFalsePositives = 0
    for hash in bundleIndex.aHashes where !dSet.contains(hash) {
      if cShift4Set.contains(hash >> 4) {
        oldOrderFalsePositives += 1
      }
      if riceIndex.tier(forHash: hash) == .c {
        newOrderFalsePositives += 1
      }
    }
    XCTAssertGreaterThan(oldOrderFalsePositives, 1_000)
    XCTAssertEqual(newOrderFalsePositives, 0)
  }
}
