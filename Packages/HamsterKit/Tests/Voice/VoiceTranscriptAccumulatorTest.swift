//
//  VoiceTranscriptAccumulatorTest.swift
//  HamsterKitTests
//
//  停顿翻段丢字回归 (build-120 用户视频): Apple 离线识别
//  停顿后 partial 重置为新一段, 前一段必须保留。
//

@testable import HamsterKit

import XCTest

final class VoiceTranscriptAccumulatorTest: XCTestCase {
  /// 视频原样序列: 第一句说完停顿, partial 重置为第二句。
  func testPartialResetKeepsEarlierSegment() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.updatePartial("我们的语音输入法有一")
    accumulator.updatePartial("我们的语音输入法有一个问题")
    XCTAssertEqual(accumulator.displayText, "我们的语音输入法有一个问题")
    // 停顿后识别器翻段: partial 只剩新一句。
    accumulator.updatePartial("就是我一会儿")
    accumulator.updatePartial("就是我一会儿不说话，他也不输出文字，然后我说的话就")
    XCTAssertEqual(
      accumulator.displayText,
      "我们的语音输入法有一个问题，就是我一会儿不说话，他也不输出文字，然后我说的话就")
  }

  /// 明确的定稿信号后新一段照常累积。
  func testExplicitFinalizeThenNextSegment() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.updatePartial("第一句说完了。")
    accumulator.finalizeCurrentSegment()
    accumulator.updatePartial("第二句")
    XCTAssertEqual(accumulator.displayText, "第一句说完了。第二句")
  }

  /// 累积式返回 (新 partial 包含已定稿整段) 不重复。
  func testCumulativePartialStripsCommittedPrefix() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.finalizeSegment("第一句。")
    accumulator.updatePartial("第一句。第二句")
    XCTAssertEqual(accumulator.displayText, "第一句。第二句")
    // 回退重报已定稿文本: 当前段落不被清掉。
    accumulator.updatePartial("第一句。")
    XCTAssertEqual(accumulator.displayText, "第一句。第二句")
  }

  /// 句首同音字修订是延续, 不是翻段 (不能把旧版也留下)。
  func testHomophoneRevisionIsContinuation() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.updatePartial("他说他明天来")
    accumulator.updatePartial("她说他明天来")
    XCTAssertEqual(accumulator.displayText, "她说他明天来")
  }

  /// 空 partial (翻段瞬间) 不清掉已说的话。
  func testEmptyPartialIgnored() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.updatePartial("已经说完的话")
    accumulator.updatePartial("")
    accumulator.updatePartial("   ")
    XCTAssertEqual(accumulator.displayText, "已经说完的话")
  }

  /// 新段重报上一段结尾几个字: 拼接去重叠。
  func testJoinDedupesTailOverlap() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.finalizeSegment("我喜欢北京")
    accumulator.updatePartial("北京的天气很好")
    XCTAssertEqual(accumulator.displayText, "我喜欢北京的天气很好")
  }

  /// 用户真的把同一句说两遍 (明确的定稿分段): 两遍都留。
  func testGenuineRepeatKept() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.finalizeSegment("好的")
    accumulator.finalizeSegment("好的")
    XCTAssertEqual(accumulator.displayText, "好的，好的")
  }

  /// 无标点的英文段落用空格拼接。
  func testEnglishSegmentsJoinWithSpace() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.finalizeSegment("hello world")
    accumulator.updatePartial("how are you")
    XCTAssertEqual(accumulator.displayText, "hello world how are you")
  }

  func testResetClearsEverything() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.finalizeSegment("第一句。")
    accumulator.updatePartial("第二句")
    accumulator.reset()
    XCTAssertTrue(accumulator.isEmpty)
    XCTAssertEqual(accumulator.displayText, "")
  }

  /// 重启任务重报上一句 (partial 只剩已定稿尾部): 不重复。
  func testRestartReReportDeduped() {
    var accumulator = VoiceTranscriptAccumulator()
    accumulator.finalizeSegment("今天天气不错，我们出去走走")
    accumulator.updatePartial("我们出去走走")
    XCTAssertEqual(accumulator.displayText, "今天天气不错，我们出去走走")
    accumulator.updatePartial("明天再去爬山")
    XCTAssertEqual(accumulator.displayText, "今天天气不错，我们出去走走，明天再去爬山")
  }

  func testFillerDedup() {
    XCTAssertEqual(VoiceFillerDedup.deduplicate("就是就是我想说"), "就是我想说")
    XCTAssertEqual(VoiceFillerDedup.deduplicate("然后，然后我们走"), "然后我们走")
    XCTAssertEqual(VoiceFillerDedup.deduplicate("谢谢谢谢"), "谢谢谢谢")
    XCTAssertEqual(VoiceFillerDedup.deduplicate("哈哈看看"), "哈哈看看")
  }
}
