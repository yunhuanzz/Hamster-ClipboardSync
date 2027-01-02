//
//  File.swift
//
//
//  Created by morse on 2023/9/8.
//

import UIKit

/// 中文九宫格布局 (仿微信输入法九宫格):
/// 第 1 行: @/. ABC DEF + 删除
/// 第 2 行: GHI JKL MNO + 清除拼音区
/// 第 3 行: PQRS TUV WXYZ + 表情键 (右列第三行是 😊, 换行不在这里)
/// 底行: 符号 123 空格 中/英 换行 (与微信一致, 5 键)。
/// 中/英键是第 5 轮 (95e015e) 误删的: 那轮把底行从
/// [符号][123][空格][中/英] (第 4 行跨两行的换行键在右列)
/// 改成 [符号][123][空格][换行], 注释写"中/英切换不在九宫格底行"——
/// 这是错的: 微信底行有中/英, 且九宫格上没有别的切英文入口
/// (26 键的中/英键在另一个键盘类型上)。第 7 轮恢复, 用的就是
/// 第 5 轮之前同一位置的 action (.keyboardType(.alphabetic)),
/// 与 26 键中文键盘的中/英键完全相同 (同一张 chineseState 图标,
/// 同一切换机制: 切到英文 26 键, 那边的"中"键按 selectKeyboard
/// 切回九宫格)。
/// 左侧另有一条标点边栏 (， 。 ? ! …, 见 ChineseNineGridKeyboard 的
/// symbolsListView, 默认符号在 hamster.yaml 的
/// symbolsOfChineseNineGridKeyboard 里)。
public class ChineseNineGridLayoutProvider: KeyboardLayoutProvider {
  static let actionRows: KeyboardActionRows = [
    [.chineseNineGrid(Symbol(char: "@/.")), .chineseNineGrid(Symbol(char: "ABC")), .chineseNineGrid(Symbol(char: "DEF")), .backspace],
    // TODO: 分词
//    [.delimiter, .chineseNineGrid(Symbol(char: "ABC")), .chineseNineGrid(Symbol(char: "DEF")), .backspace],
    [.chineseNineGrid(Symbol(char: "GHI")), .chineseNineGrid(Symbol(char: "JKL")), .chineseNineGrid(Symbol(char: "MNO")), .cleanSpellingArea],
    [.chineseNineGrid(Symbol(char: "PQRS")), .chineseNineGrid(Symbol(char: "TUV")), .chineseNineGrid(Symbol(char: "WXYZ"))],
  ]

  static let insets = UIEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)

  public var insets: UIEdgeInsets {
    Self.insets
  }

  public func keyboardLayout(for context: KeyboardContext) -> KeyboardLayout {
    let actions = actions(context: context)
    // TODO: 这里添加 swipe 属性
    let items = self.items(for: actions, context: context)
    return KeyboardLayout(itemRows: items)
  }

  public func register(inputSetProvider: InputSetProvider) {
    // TODO: 不需要实现此方法
  }

  open func actions(context: KeyboardContext) -> KeyboardActionRows {
    let inputActions = Self.actionRows
    var result = KeyboardActionRows()
    result.append(inputActions[0])
    result.append(inputActions[1])
    result.append(inputActions[2] + lowerTrailingActions(for: inputActions, context: context))
    // 底行: 符号 / 123 / 空格 / 中/英 / 换行 (仿微信, 5 键; 换行在右下角)。
    // 中/英键 (第 7 轮恢复, 见文件头注释): 与 26 键中文键盘的中/英键
    // 同一个 action (.keyboardType(.alphabetic(.lowercased))),
    // 点按切到英文 26 键, 那边的"中"键切回九宫格。
    result.append([.keyboardType(.classifySymbolic), .keyboardType(.numericNineGrid), .space, .keyboardType(.alphabetic(.lowercased)), keyboardReturnAction(for: context)])
    return result
  }

  open func items(for actions: KeyboardActionRows, context: KeyboardContext) -> KeyboardLayoutItemRows {
    actions.enumerated().map { row in
      row.element.enumerated().map { action in
        // TODO: 这里添加 swipe 属性
        item(for: action.element, row: row.offset, index: action.offset, context: context)
      }
    }
  }

  open func item(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> KeyboardLayoutItem {
    let size = itemSize(for: action, row: row, index: index, context: context)
    let insets = Self.insets
    let swipes = itemSwipes(for: action, row: row, index: index, context: context)
    return KeyboardLayoutItem(action: action, size: size, insets: insets, swipes: swipes)
  }

  open func itemSize(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> KeyboardLayoutItemSize {
    let width = itemSizeWidth(for: action, row: row, index: index, context: context)
    let height = itemSizeHeight(for: action, row: row, index: index, context: context)
    return KeyboardLayoutItemSize(width: width, height: height)
  }

  open func itemSizeWidth(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> KeyboardLayoutItemWidth {
    switch action {
    case .character: return .input
    default: return .available
    }
  }

  open func itemSizeHeight(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> CGFloat {
    let config = KeyboardLayoutConfiguration.standard(for: context)
    return config.rowHeight
  }

  open func itemInsets(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> UIEdgeInsets {
    let config = KeyboardLayoutConfiguration.standard(for: context)
    switch action {
    case .characterMargin, .none: return .zero
    default: return config.buttonInsets
    }
  }

  open func itemSwipes(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> [KeySwipe] {
    let configured = context.keyboardSwipe[context.keyboardType]?[action] ?? []
    let swipes = KeySwipe.withDefaultBackspaceUpSwipe(configured, for: action)
    // 空格默认上滑 0 (第 8 轮, 微信空格键有 0 上标)。
    return KeySwipe.withDefaultSpaceUpSwipe(swipes, for: action)
  }

  open func keyboardReturnAction(for context: KeyboardContext) -> KeyboardAction {
    let proxy = context.textDocumentProxy
    let returnType = proxy.returnKeyType?.keyboardReturnKeyType
    if let returnType { return .primary(returnType) }
    return .primary(.return)
  }

  /**
   应用于下一行(相对与 middle 行)的附加 trailing 操作。
   */
  open func lowerTrailingActions(
    for actions: KeyboardActionRows,
    context: KeyboardContext
  ) -> KeyboardActions {
    // 第 3 行右列: 表情键 (仿微信, 😊 图标, 点开表情面板;
    // 换行已移到右下角, 不再跨行占位)。
    // 栖字设置关掉表情键时留 .none 空位: 右列宽度不变、其余键不
    // 移位 (换成符号/删除都会与底行或右列其他键重复, 空位最诚实);
    // .none 样式是 clear/noShadow/noBorder, 视觉上就是一块空白。
    guard context.displayEmojiButton else { return [.none] }
    return [.keyboardType(.emojis)]
  }

  /// 最后面一行（空格所在行）小的按钮(如 `Return` 键)的宽度。
  /// 注意：当系统为最后一行添加了更多的按键，则会使用此宽度。
  /// 第 7 轮量出来的数 (1320px 截图, 微信九宫格底行):
  /// 边键 (符号/换行) 键面约 240px ≈ 18.2%, 内侧系统键
  /// (123/中/英) 键面约 148px ≈ 11.2%, 空格约 475px ≈ 36%。
  /// 之前是 16.5% / 13%, 底行 4 键时空格被撑到 56%。
  /// 注意这个 override 只影响九宫格 (26 键走
  /// iPhoneKeyboardLayoutProvider 的同名方法, 不动)。
  open func smallBottomWidth(for context: KeyboardContext) -> KeyboardLayoutItemWidth {
    .percentage(context.interfaceOrientation.isPortrait ? 0.18 : 0.15)
  }

  /// 底行内侧系统键 (123 / 中/英) 的宽度: 13% (第 10 轮, 实测 msg2-4
  /// 对比图底行键面, 1320px 宽: 微信 符号 221 / 123 150 / 空格 477 /
  /// 中英 150 / 换行 221; 我们 符号 220 / 123 180 / 空格 470 /
  /// 中英 180 / 换行 180——123 与中/英比微信宽 30px、换行窄 41px)。
  /// 第 8 轮的 15% 是三键统一值, 换行被迫与 123 同宽; 这轮把换行
  /// 拆出去 (见 lowerReturnButtonWidth), 123/中/英降到 13%。
  /// 只影响九宫格 (见 smallBottomWidth 注释)。
  open func lowerSystemButtonWidth(for context: KeyboardContext) -> KeyboardLayoutItemWidth {
    return .percentage(0.13)
  }

  /// 底行换行键 (前往, .primary) 的宽度: 18% (第 10 轮, 与微信
  /// 换行键面 221px ≈ 18.2% 对齐)。与 lowerSystemButtonWidth
  /// 分开, 否则 123/中/英与换行只能同宽。
  /// 按钮宽度 = 键面 + 两侧 insets 约 18px, 所以 18% 按钮的键面
  /// 约 221px、13% 按钮的键面约 150px, 与微信实测一致; 符号仍为
  /// smallBottomWidth 的 18%, 空格吃剩下的约 37% (微信 36%)。
  /// 只影响九宫格。
  open func lowerReturnButtonWidth(for context: KeyboardContext) -> KeyboardLayoutItemWidth {
    return .percentage(0.18)
  }
}
