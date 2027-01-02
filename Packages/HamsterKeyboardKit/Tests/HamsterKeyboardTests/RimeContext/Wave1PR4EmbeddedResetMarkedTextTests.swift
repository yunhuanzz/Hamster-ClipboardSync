//
//  Wave1PR4EmbeddedResetMarkedTextTests.swift
//  HamsterKeyboardKitTests
//
//  Wave 1 / PR-4（任务 C）回归单测：
//  内嵌编码（inline preedit）模式下，输入九键后点击「重输」（reset/clear）时：
//  1. 宿主输入框的 markedText 必须被清空（先 setMarkedText("", (0, 0)) 再 unmarkText()），
//     绝不误删宿主原有正文，也不把残留拼音提交成正文；
//  2. RimeContext.reset() / resetNow() 必须在发布空 userInputKey 前清空残留 IRimeContext 快照，
//     且 t9UserInputKey 在 userInputKey 为空时返回 ""，防止异步 Combine sink 把旧拼音重新写回 markedText。
//

@testable import HamsterKeyboardKit

import Combine
import Foundation
import RimeKit
import UIKit
import XCTest

private final class RecordingEmbeddedTextProxy: NSObject, UITextDocumentProxy {
  enum Event: Equatable {
    case setMarkedText(String, Int, Int)
    case unmarkText
    case insertText(String)
    case deleteBackward
  }

  var committedText: String
  var activeMarkedText: String = ""
  var events: [Event] = []

  var documentContextBeforeInput: String? { committedText + activeMarkedText }
  var documentContextAfterInput: String? = nil
  var selectedText: String? = nil
  var documentInputMode: UITextInputMode? = nil
  var documentIdentifier: UUID = UUID()
  var hasText: Bool { !(committedText.isEmpty && activeMarkedText.isEmpty) }

  init(initialCommittedText: String = "") {
    self.committedText = initialCommittedText
    super.init()
  }

  func adjustTextPosition(byCharacterOffset offset: Int) {}

  func setMarkedText(_ markedText: String, selectedRange: NSRange) {
    events.append(.setMarkedText(markedText, selectedRange.location, selectedRange.length))
    activeMarkedText = markedText
  }

  func unmarkText() {
    events.append(.unmarkText)
    // 模拟真实 UIKit 行为：unmarkText 会把当前非空 markedText 提交为宿主正文！
    if !activeMarkedText.isEmpty {
      committedText += activeMarkedText
      activeMarkedText = ""
    }
  }

  func insertText(_ text: String) {
    events.append(.insertText(text))
    activeMarkedText = ""
    committedText += text
  }

  func deleteBackward() {
    events.append(.deleteBackward)
    if !activeMarkedText.isEmpty {
      activeMarkedText.removeLast()
    } else if !committedText.isEmpty {
      committedText.removeLast()
    }
  }
}

final class Wave1PR4EmbeddedResetMarkedTextTests: XCTestCase {
  @MainActor
  func testClearEmbeddedMarkedTextClearsMarkedRegionWithoutDeletingCommittedHostText() {
    let proxy = RecordingEmbeddedTextProxy(initialCommittedText: "已有正文")
    proxy.setMarkedText("ni'hao", selectedRange: NSRange(location: 6, length: 0))
    proxy.events.removeAll()

    KeyboardInputViewController.clearEmbeddedMarkedText(on: proxy)

    XCTAssertEqual(proxy.activeMarkedText, "", "清空 markedText 后不应残留内嵌拼音")
    XCTAssertEqual(
      proxy.committedText, "已有正文",
      "清空 markedText 不得误删宿主原有正文，也不得把残留拼音提交成正文")
    XCTAssertEqual(
      proxy.events,
      [.setMarkedText("", 0, 0), .unmarkText],
      "必须先 setMarkedText(\"\", (0, 0)) 再 unmarkText()，且不得调用 deleteBackward")
  }

  @MainActor
  func testSyncEmbeddedMarkedTextWithEmptyInputClearsMarkedTextWithoutEvaluatingStaleT9() {
    let proxy = RecordingEmbeddedTextProxy(initialCommittedText: "前言")
    proxy.setMarkedText("wo'men", selectedRange: NSRange(location: 6, length: 0))
    proxy.events.removeAll()

    var evaluatedT9 = false
    func readStaleT9() -> String {
      evaluatedT9 = true
      return "wo'men"
    }
    KeyboardInputViewController.syncEmbeddedMarkedText(
      inputText: "",
      isChineseNineGrid: true,
      t9UserInputKey: readStaleT9(),
      on: proxy)

    XCTAssertFalse(evaluatedT9, "inputText 为空时不得回读旧 t9UserInputKey")
    XCTAssertEqual(proxy.activeMarkedText, "")
    XCTAssertEqual(proxy.committedText, "前言")
    XCTAssertEqual(proxy.events, [.setMarkedText("", 0, 0), .unmarkText])
  }

  @MainActor
  func testSyncEmbeddedMarkedTextWithNonEmptyChineseT9UsesUTF16SelectedRange() {
    let proxy = RecordingEmbeddedTextProxy(initialCommittedText: "前文")
    KeyboardInputViewController.syncEmbeddedMarkedText(
      inputText: "今天426",
      isChineseNineGrid: true,
      t9UserInputKey: "今天hao",
      on: proxy)

    XCTAssertEqual(proxy.activeMarkedText, "今天hao")
    XCTAssertEqual(proxy.committedText, "前文")
    XCTAssertEqual(proxy.events, [.setMarkedText("今天hao", 5, 0)])
  }

  @MainActor
  func testRimeContextResetNowClearsIRimeContextBeforePublishingEmptyUserInputKey() {
    let context = RimeContext()
    let staleComposition = IRimeComposition()
    staleComposition.preedit = "ni hao"
    let staleRimeCtx = IRimeContext()
    staleRimeCtx.composition = staleComposition

    context.rimeContext = staleRimeCtx
    context.suggestions = [
      CandidateSuggestion(index: 0, label: "1", text: "你好", subtitle: "ni hao"),
    ]
    context.userInputKey = "64426"
    XCTAssertFalse(context.t9UserInputKey.isEmpty, "重置前应存在非空九键内嵌拼音")

    var observedT9KeysDuringPublish: [String] = []
    var observedRimeContextNilDuringPublish: [Bool] = []
    var cancellables = Set<AnyCancellable>()
    context.userInputKeyPublished
      .sink { published in
        if published.isEmpty {
          observedT9KeysDuringPublish.append(context.t9UserInputKey)
          observedRimeContextNilDuringPublish.append(context.rimeContext == nil)
        }
      }
      .store(in: &cancellables)

    context.resetNow()

    XCTAssertNil(context.rimeContext, "resetNow() 必须清空残留 IRimeContext 快照")
    XCTAssertEqual(context.userInputKey, "")
    XCTAssertTrue(context.suggestions.isEmpty)
    XCTAssertEqual(context.t9UserInputKey, "", "resetNow() 后 t9UserInputKey 必须为空")
    XCTAssertEqual(
      observedT9KeysDuringPublish, [""],
      "userInputKeyPublished 发送空串瞬间，订阅者读取到的 t9UserInputKey 必须已为空")
    XCTAssertEqual(
      observedRimeContextNilDuringPublish, [true],
      "userInputKeyPublished 发送空串瞬间，IRimeContext 快照必须已清空")
  }

  @MainActor
  func testEmbeddedNineKeyResetEndToEndLeavesHostMarkedTextEmptyAndPreservesHostBody() {
    let proxy = RecordingEmbeddedTextProxy(initialCommittedText: "你好世界")
    let context = RimeContext()

    let comp = IRimeComposition()
    comp.preedit = "wo men"
    let rimeCtx = IRimeContext()
    rimeCtx.composition = comp
    context.rimeContext = rimeCtx
    context.suggestions = [
      CandidateSuggestion(index: 0, label: "1", text: "我们", subtitle: "wo men"),
    ]
    context.userInputKey = "96636"

    // 1. 模拟内嵌模式下已将九键拼音写入宿主 markedText
    KeyboardInputViewController.syncEmbeddedMarkedText(
      inputText: context.userInputKey,
      isChineseNineGrid: true,
      t9UserInputKey: context.t9UserInputKey,
      on: proxy)
    XCTAssertFalse(proxy.activeMarkedText.isEmpty)

    // 2. 模拟用户点击「重输」：先同步清 markedText，再重置 RimeContext，最后 sink 同步空 inputText
    KeyboardInputViewController.clearEmbeddedMarkedText(on: proxy)
    context.resetNow()
    KeyboardInputViewController.syncEmbeddedMarkedText(
      inputText: context.userInputKey,
      isChineseNineGrid: true,
      t9UserInputKey: context.t9UserInputKey,
      on: proxy)

    XCTAssertEqual(proxy.activeMarkedText, "", "点重输后宿主输入框 markedText 必须完全清空")
    XCTAssertEqual(proxy.committedText, "你好世界", "宿主原有正文必须完好保留")
  }
}
