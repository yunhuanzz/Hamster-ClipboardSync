//
//  SystemKeyboardLayoutProvider.swift
//  KeyboardKit
//
//  Created by Daniel Saidi on 2021-02-02.
//  Copyright © 2021-2023 Daniel Saidi. All rights reserved.
//

import CoreGraphics
import UIKit

/**
 This is a base class for any keyboard layout providers that
 need basic functionality for system keyboard layouts.

 该基类适用于任何需要系统键盘布局基本功能的键盘布局 Provider。

 The class is used by the ``iPadKeyboardLayoutProvider`` and
 and the ``iPhoneKeyboardLayoutProvider``, since they aim to
 create platforms-specific system keyboard layouts.

 ``iPadKeyboardLayoutProvider`` 和 ``iPhoneKeyboardLayoutProvider`` 使用该类，
 因为它们旨在创建特定平台的系统键盘布局。

 Since keyboard extensions don't support `dictation` without
 having to jump through hoops (see SwiftKey) the initializer
 has a `dictationReplacement` parameter, that can be used to
 place another action where the dictation key would go.

 由于键盘扩展不支持 `dictation` 听写，因此必须通过重重关卡（参见 SwiftKey），
 因此初始化器有一个 `dictationReplacement` 参数，可用于在听写键的位置放置其他操作。

 If you want to create an entirely custom layout, you should
 just implement `KeyboardLayoutProvider`.

 如果要创建完全自定义的布局，只需实现 `KeyboardLayoutProvider` 即可。
 */
open class SystemKeyboardLayoutProvider: KeyboardLayoutProvider {
  // MARK: - Properties

  /**
   The input set provider to use.

   使用的 InputSetProvider。
   */
  public var inputSetProvider: InputSetProvider

  // MARK: - Initializations

  /**
   Create a system keyboard layout provider.

   - Parameters:
     - inputSetProvider: The input set provider to use.
   */
  public init(inputSetProvider: InputSetProvider) {
    self.inputSetProvider = inputSetProvider
  }

  // MARK: - Functions

  /**
   Get a keyboard layout for a certain keyboard `context`.

   获取特定键盘`context`的键盘布局。
   */
  open func keyboardLayout(for context: KeyboardContext) -> KeyboardLayout {
    let inputs = inputRows(for: context)
    let actions = self.actions(for: inputs, context: context)
    let items = self.items(for: actions, context: context)
    return KeyboardLayout(itemRows: items)
  }

  /**
   Register a new input set provider.

   注册新的 InputSetProvider。
   */
  open func register(inputSetProvider: InputSetProvider) {
    self.inputSetProvider = inputSetProvider
  }

  // MARK: - Overridable helper functions 可重写的辅助函数

  /**
   Get keyboard actions for the `inputs` and `context`.

   获取 `inputs` 和 `context` 对应的键盘行操作。
   */
  open func actions(for rows: InputSetRows, context: KeyboardContext) -> KeyboardActionRows {
    let characters = actionCharacters(for: rows, context: context)
    if context.keyboardType == .chineseNumeric || context.keyboardType == .chineseSymbolic || context.keyboardType == .numeric || context.keyboardType == .symbolic {
      return KeyboardActionRows(symbols: characters)
    }
    return KeyboardActionRows(characters: characters)
  }

  /**
   Get actions characters for the `inputs` and `context`.

   获取 `inputs` 和 `context` 对应的操作字符。
   */
  open func actionCharacters(for rows: InputSetRows, context: KeyboardContext) -> [[String]] {
    switch context.keyboardType {
    case .alphabetic(let casing): return rows.characters(for: casing)
    case .chinese(let casing): return rows.characters(for: casing)
    case .numeric: return rows.characters()
    case .chineseNumeric: return rows.characters()
    case .symbolic: return rows.characters()
    case .chineseSymbolic: return rows.characters()
    default: return []
    }
  }

  /**
   Get input set rows for the provided `context`.

   获取的`context`中对应的 InputSetRows。
   */
  open func inputRows(for context: KeyboardContext) -> InputSetRows {
    switch context.keyboardType {
    case .chinese: return inputSetProvider.alphabeticInputSet.rows
    case .chineseNumeric: return inputSetProvider.numericInputSet.rows
    case .chineseSymbolic: return inputSetProvider.symbolicInputSet.rows
    case .alphabetic: return inputSetProvider.alphabeticInputSet.rows
    case .numeric: return inputSetProvider.numericInputSet.rows
    case .symbolic: return inputSetProvider.symbolicInputSet.rows
    default: return []
    }
  }

  /**
   Get layout item rows for the `actions` and `context`.

   获取对应 `actions` 和 `context` 的 KeyboardLayoutItemRows。
   */
  open func items(for actions: KeyboardActionRows, context: KeyboardContext) -> KeyboardLayoutItemRows {
    actions.enumerated().map { row in
      row.element.enumerated().map { action in
        item(for: action.element, row: row.offset, index: action.offset, context: context, actions: actions)
      }
    }
  }

  /**
   Get a layout item for the provided parameters.

   根据提供的布局参数获取 KeyboardLayoutItem。
   */
  open func item(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext, actions: KeyboardActionRows) -> KeyboardLayoutItem {
    let size = itemSize(for: action, row: row, index: index, context: context, actions: actions)
    let insets = itemInsets(for: action, row: row, index: index, context: context)
    let swipes = itemSwipes(for: action, row: row, index: index, context: context)
    return KeyboardLayoutItem(action: action, size: size, insets: insets, swipes: swipes)
  }

  /**
   Get a layout item size for the provided parameters.

   根据提供的布局参数获取布局项的 KeyboardLayoutItemSize。
   */
  open func itemSize(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext, actions: KeyboardActionRows) -> KeyboardLayoutItemSize {
    let width = itemSizeWidth(for: action, row: row, index: index, context: context, actions: actions)
    let height = itemSizeHeight(for: action, row: row, index: index, context: context)
    return KeyboardLayoutItemSize(width: width, height: height)
  }

  /**
   Get layout item insets for the provided parameters.

   根据提供的布局参数获取布局 item 的内嵌。
   */
  open func itemInsets(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> UIEdgeInsets {
    let config = KeyboardLayoutConfiguration.standard(for: context)
    switch action {
    case .characterMargin, .none: return .zero
    default: return config.buttonInsets
    }
  }

  /**
   根据提供的布局参数获取布局 item 的划动配置。
   */
  open func itemSwipes(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> [KeySwipe] {
    let keyboardTypeKey: KeyboardType = {
      if context.keyboardType.isChinesePrimaryKeyboard {
        return .chinese(.lowercased)
      }
      if context.keyboardType.isAlphabetic {
        return .alphabetic(.lowercased)
      }
      if case .custom(let named, _) = context.keyboardType {
        return .custom(named: named, case: .lowercased)
      }
      return context.keyboardType
    }()

    let actionKey: KeyboardAction = {
      if case .character(let char) = action {
        return .character(char.lowercased())
      }
      if case .symbol(let symbol) = action {
        let lowered = symbol.char.lowercased()
        // 英文 26 键是 .symbol 形式, 但划动配置里字母键一律按 .character 存;
        // 26 键的单个字母统一归一化为 .character 查配置, 其他符号键保持 .symbol。
        if keyboardTypeKey == .chinese(.lowercased) || keyboardTypeKey.isAlphabetic,
           lowered.count == 1,
           lowered.unicodeScalars.first.map(CharacterSet.letters.contains) == true {
          return .character(lowered)
        }
        return .symbol(Symbol(char: lowered))
      }
      return action
    }()

    if let swipe = context.keyboardSwipe[keyboardTypeKey]?[actionKey] {
      // 26 键上滑统一用默认映射 (顶行 1~0, 其余行符号):
      // 英文: YAML 本身没有 alphabetic 段, 配置里的 alphabetic 项只能来自旧的
      //   划动设置编辑; 若它含一条上滑, withDefaultAlphabeticUpSwipe 会以为
      //   已有上滑而不补默认, 导致英文上滑没反应 (build #18-#20 实测问题)。
      //   所以先丢弃配置里的上滑, 再补默认映射。
      // 中文: YAML 给的上滑是另一套符号 (a->`、b->《》...), 第 17 轮第 4 项
      //   起用户要的是中文标点 (，。、；：？！“”''（）《》……), 不再是
      //   英文符号; 同样先丢弃配置上滑, 再补中文默认映射
      //   (withDefaultChineseAlphabeticUpSwipe)。下滑保留 (YAML 的), 只隐藏角标。
      // 九宫格等其他键盘类型不受影响。
      let swipes: [KeySwipe]
      if keyboardTypeKey == .chinese(.lowercased) {
        let withoutUp = swipe.filter { $0.direction != .up }
        swipes = KeySwipe.withDefaultChineseAlphabeticUpSwipe(withoutUp, for: action, englishPunctuation: context.isEnglishPunctuationStyle)
      } else if keyboardTypeKey.isAlphabetic {
        let withoutUp = swipe.filter { $0.direction != .up }
        swipes = KeySwipe.withDefaultAlphabeticUpSwipe(withoutUp, for: action)
      } else {
        swipes = swipe
      }
      // 角标只显示上滑方向 (微信风格: 每键一个 8pt 浅灰上标); 下滑角标一律隐藏。
      // 第 2 轮只留顶行数字是怕乱, 但 8pt 浅灰上标本身不重, 乱的是上下两个
      // 角标全显示 (52 个); 这次把符号上滑恢复显示, 只去掉下滑提示。
      // (配置已缓存到老用户设备, 改 YAML 到不了他那里, 所以这里用代码过滤。)
      let displaySwipes: [KeySwipe]
      if keyboardTypeKey == .chinese(.lowercased) || keyboardTypeKey.isAlphabetic {
        displaySwipes = swipes.map { swipe in
          var swipe = swipe
          if swipe.direction == .down {
            swipe.display = false
          }
          return swipe
        }
      } else {
        displaySwipes = swipes
      }
      // 空格默认上滑 0 (第 8 轮, 与九宫格一致; 中文 26 键 YAML 里空格的
      // “次选上屏”上滑在上面已被归一化丢掉, 这里不会把它顶回来)。
      // 逗号键默认上滑 。(第 17 轮第 4 项, 底行 ， 键)。
      return KeySwipe.withDefaultCommaUpSwipe(KeySwipe.withDefaultSpaceUpSwipe(KeySwipe.withDefaultBackspaceUpSwipe(displaySwipes, for: action), for: action), for: action)
    }
    // 无配置时: 英文 26 键补英文默认上滑, 中文 26 键补中文默认上滑
    // (顶行字母 -> 数字 1~0, 其余行 -> 常用符号/中文标点);
    // 其他类型无上滑。空格同样补默认上滑 0 (第 8 轮)。
    let swipes: [KeySwipe]
    if keyboardTypeKey == .chinese(.lowercased) {
      swipes = KeySwipe.withDefaultChineseAlphabeticUpSwipe([], for: action, englishPunctuation: context.isEnglishPunctuationStyle)
    } else if keyboardTypeKey.isAlphabetic {
      swipes = KeySwipe.withDefaultAlphabeticUpSwipe([], for: action)
    } else {
      swipes = []
    }
    return KeySwipe.withDefaultCommaUpSwipe(KeySwipe.withDefaultSpaceUpSwipe(KeySwipe.withDefaultBackspaceUpSwipe(swipes, for: action), for: action), for: action)
  }

  /**
   Get a layout item height for the provided parameters.

   根据提供的参数获取布局 item 的高度。
   */
  open func itemSizeHeight(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext) -> CGFloat {
    let config = KeyboardLayoutConfiguration.standard(for: context)
    return config.rowHeight
  }

  /**
   Get a layout item width for the provided parameters.

   根据提供的参数获取布局 item 的宽度。
   */
  open func itemSizeWidth(for action: KeyboardAction, row: Int, index: Int, context: KeyboardContext, actions: KeyboardActionRows) -> KeyboardLayoutItemWidth {
    switch action {
    case .character, .symbol: return .input
    default: return .available
    }
  }

  /// 最后面一行（空格所在行）大的按钮(如 `Return` 键)的宽度。
  /// 当系统只有三个按钮时
  open func largeBottomWidth(for context: KeyboardContext) -> KeyboardLayoutItemWidth {
    .percentage(isPortrait(context) ? 0.25 : 0.195)
  }

  /// 最后面一行（空格所在行）小的按钮(如 `Return` 键)的宽度。
  /// 注意：当系统为最后一行添加了更多的按键，则会使用此宽度
  open func smallBottomWidth(for context: KeyboardContext) -> KeyboardLayoutItemWidth {
    .percentage(isPortrait(context) ? 0.19 : 0.135)
  }

  /// 屏幕是否为纵向
  open func isPortrait(_ context: KeyboardContext) -> Bool {
    context.interfaceOrientation.isPortrait
  }

  /**
   The return action to use for the provided `context`.

   根据提供的 `context`, 获取 Return 按键的类型
   */
  open func keyboardReturnAction(for context: KeyboardContext) -> KeyboardAction {
    let proxy = context.textDocumentProxy
    let returnType = proxy.returnKeyType?.keyboardReturnKeyType
    if let returnType { return .primary(returnType) }
    return .primary(.return)
  }

  /**
   The keyboard switch action that should be on the bottom
   input row, which is the row above the bottommost row.

   根据 `context` 当前键盘类型，返回对应的键盘切换操作。
   注意：此操作对应最底行上方的一行，即键盘的倒数第二行。
   */
  open func keyboardSwitchActionForBottomInputRow(for context: KeyboardContext) -> KeyboardAction? {
    switch context.keyboardType {
    case .chinese(let casing): return .shift(currentCasing: casing)
    case .alphabetic(let casing): return .shift(currentCasing: casing)
    case .numeric: return context.enableClassifySymbolicKeyboard ? .keyboardType(.classifySymbolic) : .keyboardType(.symbolic)
    case .chineseNumeric: return context.enableClassifySymbolicKeyboard ? .keyboardType(.classifySymbolic) : .keyboardType(.chineseSymbolic)
    case .symbolic: return context.enableNineGridOfNumericKeyboard ? .keyboardType(.numericNineGrid) : .keyboardType(.numeric)
    case .chineseSymbolic: return context.enableNineGridOfNumericKeyboard ? .keyboardType(.numericNineGrid) : .keyboardType(.chineseNumeric)
    default: return nil
    }
  }

  /**
   The keyboard switch action that should be on the bottom
   keyboard row, which is the row with the space button.

   根据 `context` 当前键盘类型，返回对应的键盘切换操作。
   注意：此操作对应键盘最底行，即键盘的倒数第一行。
   */
  open func keyboardSwitchActionForBottomRow(for context: KeyboardContext) -> KeyboardAction? {
    switch context.keyboardType {
    case .chinese: return context.enableNineGridOfNumericKeyboard ? .keyboardType(.numericNineGrid) : .keyboardType(.chineseNumeric)
    case .alphabetic: return context.enableNineGridOfNumericKeyboard ? .keyboardType(.numericNineGrid) : .keyboardType(.numeric)
    case .numeric: return .keyboardType(.alphabetic(.auto))
    case .chineseNumeric: return .keyboardType(.chinese(.lowercased))
    case .symbolic: return .keyboardType(.alphabetic(.auto))
    case .chineseSymbolic: return .keyboardType(.chinese(.lowercased))
    default: return nil
    }
  }

  /**
   是否需要中英切换按键
   */
  open func needsChineseEnglishSwitchAction(for context: KeyboardContext) -> KeyboardAction? {
    if context.displayChineseEnglishSwitchButton {
      return .keyboardType(.alphabetic(.lowercased))
    }
    return nil
  }

  /// 是否添加分号键
  open func needsSemicolonButton(for context: KeyboardContext) -> KeyboardActions {
    context.displaySemicolonButton ? [.character(";")] : []
  }
}
