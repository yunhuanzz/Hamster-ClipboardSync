//
//  StandardKeyboardAppearance.swift
//  KeyboardKit
//
//  Created by Daniel Saidi on 2021-01-10.
//  Copyright © 2021-2023 Daniel Saidi. All rights reserved.
//

import CoreGraphics
import UIKit

/**
 This standard appearance returns styles that replicates the
 look of a native system keyboard.

 该标准外观返回的样式与本地系统键盘的外观相同。

 You can inherit this class and override any open properties
 and functions to customize the appearance. For instance, to
 change the background color of inpout keys only, you can do
 it like this:

 您可以继承该类，并覆盖任何 open 的属性和函数来定制外观。例如，如果只想更改按键的背景颜色，可以这样做：

 ```swift
 class MyAppearance: StandardKeyboardAppearance {

     override func buttonStyle(
         for action: KeyboardAction,
         isPressed: Bool
     ) -> KeyboardButtonStyle {
         let style = super.buttonStyle(for: action, isPressed: isPressed)
         if !action.isInputAction { return style }
         style.backgroundColor = .red
         return style
     }
 }
 ```

 All buttons will be affected if you only return a new style.
 Sometimes that is what you want, but most often perhaps not.

 如果只返回新样式，所有按钮都会受到影响。有时这是你想要的，但大多数情况下可能不是。
 */
open class StandardKeyboardAppearance: KeyboardAppearance {
  private lazy var hamsterUIColor = HamsterUIColor.shared
  private lazy var hamsterUIImage = HamsterUIImage.shared

  /// 输入法配色方案缓存
  private var cacheHamsterKeyboardColor: [UIUserInterfaceStyle: HamsterKeyboardColor?] = [:]

  /// The keyboard context to use.
  ///
  /// 要使用的键盘上下文。
  public let keyboardContext: KeyboardContext

  // MARK: - Keyboard 键盘样式

  /// The background style to apply to the entire keyboard.
  ///
  /// 应用于整个键盘的背景样式。
  open var backgroundStyle: KeyboardBackgroundStyle {
    var style = KeyboardBackgroundStyle.standard
    // 栖字 v4: 冷灰扁平画布 (深色跟随系统)
    style.backgroundColor = QiziTheme.canvas(dark: keyboardContext.hasDarkColorScheme)

    // 开启键盘配色
    if let hamsterColor = hamsterColor() {
      style.backgroundColor = hamsterColor.backColor
    }

    return style
  }

  /// 非标准键盘样式
  open var nonStandardKeyboardStyle: NonStandardKeyboardStyle {
    let pressedBackgroundColor: UIColor = keyboardContext.hasDarkColorScheme ? hamsterUIColor.standardButtonBackground(for: keyboardContext) : .white
    let foregroundColor = hamsterUIColor.standardButtonForeground(for: keyboardContext)

    // 开启键盘配色
    if let hamsterColor = hamsterColor() {
      return NonStandardKeyboardStyle(
        backgroundColor: hamsterColor.buttonBackColor,
        pressedBackgroundColor: pressedBackgroundColor,
        foregroundColor: hamsterColor.buttonFrontColor,
        pressedForegroundColor: foregroundColor,
        borderColor: hamsterColor.borderColor,
        shadowColor: .clear, // 栖字 v4 扁平无阴影
        cornerRadius: hamsterColor.cornerRadius,
        // 符号格白键: 自定义配色用方案自己的按键底色/按下底色。
        keyBackgroundColor: hamsterColor.buttonBackColor,
        keyPressedBackgroundColor: hamsterColor.buttonPressedBackColor
      )
    }

    // 栖字 v4: 左标点整列与键帽同为白底大圆角无阴影
    let dark = keyboardContext.hasDarkColorScheme
    return NonStandardKeyboardStyle(
      backgroundColor: QiziTheme.key(dark: dark),
      pressedBackgroundColor: QiziTheme.keyPressed(dark: dark),
      foregroundColor: QiziTheme.ink(dark: dark),
      pressedForegroundColor: QiziTheme.ink(dark: dark),
      borderColor: .clear,
      shadowColor: .clear,
      cornerRadius: QiziNineGridGeometry.keyCornerRadius,
      keyBackgroundColor: QiziTheme.key(dark: dark),
      keyPressedBackgroundColor: QiziTheme.keyPressed(dark: dark)
    )
  }

  /// The foreground color to apply to the entire keyboard.
  ///
  /// 应用于整个键盘的前景色。
  open var foregroundColor: UIColor? {
    nil
  }

  /// The edge insets to apply to the entire keyboard.
  ///
  /// 应用于整个键盘的边缘嵌入。
  open var keyboardEdgeInsets: UIEdgeInsets {
    switch keyboardContext.deviceType {
    case .pad: return UIEdgeInsets(top: 0, left: 0, bottom: 4, right: 0)
    case .phone:
      if keyboardContext.screenSize.isIPhoneProMaxScreen(withTolerance: 10) {
        return UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
      } else {
        return UIEdgeInsets(top: 0, left: 0, bottom: -2, right: 0)
      }
    default: return UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    }
  }

  /// The keyboard layout configuration to use.
  ///
  /// 要使用的键盘布局配置。
  open var keyboardLayoutConfiguration: KeyboardLayoutConfiguration {
    .standard(for: keyboardContext)
  }

  // MARK: - Buttons

  /// The button image to use for a certain action, if any.
  ///
  /// 用于特定操作的按钮图像（如果有）。
  open func buttonImage(for action: KeyboardAction) -> UIImage? {
    action.standardButtonImage(for: keyboardContext)
  }

  /// The content scale factor to use for a certain action.
  ///
  /// 用于特定操作的图像比例因子。
  open func buttonImageScaleFactor(for action: KeyboardAction) -> CGFloat {
    switch keyboardContext.deviceType {
    case .pad: return 1.2
    default: return 1
    }
  }

  /// 仓输入法配色
  open func hamsterColor() -> HamsterKeyboardColor? {
    guard keyboardContext.hamsterConfiguration?.keyboard?.enableColorSchema ?? false else { return nil }

    // 配色缓存
    if let cacheHamsterKeyboardColor = cacheHamsterKeyboardColor[keyboardContext.traitCollection.userInterfaceStyle] {
      return cacheHamsterKeyboardColor
    }

    var schemaName: String? = nil
    if keyboardContext.hasDarkColorScheme {
      schemaName = keyboardContext.hamsterConfiguration?.keyboard?.useColorSchemaForDark
    } else {
      schemaName = keyboardContext.hamsterConfiguration?.keyboard?.useColorSchemaForLight
    }

    guard let schema = keyboardContext.hamsterConfiguration?.keyboard?.colorSchemas?.first(where: { $0.schemaName == schemaName }) else { return nil }

    let hamsterColor = HamsterKeyboardColor(colorSchema: schema, userInterfaceStyle: keyboardContext.colorScheme)
    self.cacheHamsterKeyboardColor[keyboardContext.traitCollection.userInterfaceStyle] = hamsterColor
    return hamsterColor
  }

  /// 键盘背景色
  open func keyboardBackgroundColor() -> UIColor {
    // 开启键盘配色
    if let hamsterColor = hamsterColor() {
      return hamsterColor.backColor
    }

    return QiziTheme.canvas(dark: keyboardContext.hasDarkColorScheme)
  }

  /// 默认拼写区 (拼音行) 文字大小: 14pt (build-109 反馈:
  /// 12pt 太小且被 10pt 编码区裁顶; 编码区已固定 17pt)。
  open var phoneticTextFontSize: CGFloat {
    14
  }

  /// 候选栏样式
  open var candidateBarStyle: CandidateBarStyle {
    var phoneticTextFontSize: CGFloat = phoneticTextFontSize
    if let size = keyboardContext.hamsterConfiguration?.toolbar?.codingAreaFontSize {
      // 存量配置 12 不再采信下限: 钳到 14~15 (编码区高
      // 17pt, 16pt 字行高超区会裁顶, build-112), 免得
      // 拼音又变小或裁字。
      phoneticTextFontSize = min(15, max(14, CGFloat(size)))
    }
    // semibold: 玻璃底上拼音是当前输入的唯一回显, 字重
    // 加一档保可读, 字号不放大免得挤编码区。
    let phoneticTextFont = UIFont.systemFont(ofSize: phoneticTextFontSize, weight: .semibold)

    // 候选字号 (build-100 反馈): 默认 20pt; 偏好设置
    // candidateFontSize 优先, 其次旧 toolbar.candidateWordFontSize。
    var candidateTextFont: UIFont = UIFont.systemFont(ofSize: 20)
    var candidateCommentFont: UIFont = KeyboardFont.caption2.font
    var candidateLabelFont: UIFont = KeyboardFont.caption2.font
    if let candidateFontSize = keyboardContext.candidateFontSize {
      candidateTextFont = UIFont.systemFont(ofSize: candidateFontSize)
    } else if let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar {
      if let candidateTextFontSize = toolbarConfig.candidateWordFontSize {
        candidateTextFont = UIFont.systemFont(ofSize: CGFloat(candidateTextFontSize))
      }
    }
    if let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar {
      if let candidateCommentFontSize = toolbarConfig.candidateCommentFontSize {
        candidateCommentFont = UIFont.systemFont(ofSize: CGFloat(candidateCommentFontSize))
      }

      if let candidateLabelFontSize = toolbarConfig.candidateLabelFontSize {
        candidateLabelFont = UIFont.systemFont(ofSize: CGFloat(candidateLabelFontSize))
      }
    }

    // 开启键盘配色
    if let hamsterColor = hamsterColor() {
      return CandidateBarStyle(
        phoneticTextColor: hamsterColor.textColor,
        phoneticTextFont: phoneticTextFont,
        preferredCandidateTextColor: hamsterColor.hilitedCandidateTextColor,
        preferredCandidateCommentTextColor: hamsterColor.hilitedCommentTextColor,
        preferredCandidateBackgroundColor: hamsterColor.hilitedCandidateBackColor,
        preferredCandidateLabelColor: hamsterColor.hilitedCandidateLabelColor,
        candidateTextColor: hamsterColor.candidateTextColor,
        candidateCommentTextColor: hamsterColor.commentTextColor,
        candidateLabelColor: hamsterColor.labelColor,
        candidateLabelFont: candidateLabelFont,
        candidateTextFont: candidateTextFont,
        candidateCommentFont: candidateCommentFont,
        // 工具栏图标统一 .label (build #51 反馈: 新图标 doc.on.doc /
        // arrow.uturn.backward 是 .label 黑色, 旧图标走配色方案的
        // buttonFrontColor 是灰色, 同一行深浅不一; 改这里一处,
        // 工具栏 8 个按钮 + setupAppearance 里重设的 4 个全跟着变)。
        // 注意: 只改工具栏图标色, 按键本身的前景仍用 buttonFrontColor。
        toolbarButtonFrontColor: .label,
        toolbarButtonBackgroundColor: .clear,
        toolbarButtonPressedBackgroundColor: hamsterColor.buttonPressedBackColor
      )
    }

    let dark = keyboardContext.hasDarkColorScheme
    let foregroundColor = QiziTheme.ink(dark: dark)
    // 候选词颜色与键盘主题色分开设置: 首选候选走候选色
    // (默认跟随主题色), 次选保持墨色不整栏染色; 发送键
    // 走主题色见下方 button 颜色。
    let themeAccent = QiziTheme.candidateColor(
      legacyTheme: keyboardContext.qiziColorTheme, dark: dark)
    return CandidateBarStyle(
      phoneticTextColor: QiziTheme.ink2(dark: dark),
      phoneticTextFont: phoneticTextFont,
      preferredCandidateTextColor: themeAccent,
      preferredCandidateCommentTextColor: QiziTheme.ink2(dark: dark),
      // 栖字 v4: 候选栏无背景, 仅首位白色胶囊 (深色深灰胶囊)
      preferredCandidateBackgroundColor: QiziTheme.firstCandidateCapsule(dark: dark),
      preferredCandidateLabelColor: themeAccent,
      candidateTextColor: foregroundColor,
      candidateCommentTextColor: foregroundColor,
      candidateLabelColor: foregroundColor,
      candidateLabelFont: candidateLabelFont,
      candidateTextFont: candidateTextFont,
      candidateCommentFont: candidateCommentFont,
      // 无配色方案时工具栏图标也是 .label (与上面配色方案分支一致,
      // build #51 反馈: 全栏图标统一黑色, 对比度高一点)。
      toolbarButtonFrontColor: .label,
      // 栖字 v4: 工具栏白色圆形钮
      toolbarButtonBackgroundColor: QiziTheme.toolCircle(dark: dark),
      toolbarButtonPressedBackgroundColor: QiziTheme.keyPressed(dark: dark)
    )
  }

  /// The button style to use for a certain action.
  ///
  /// 在给定的 `isPressed` 状态下，用于特定 `action` 的按键样式。
  open func buttonStyle(for action: KeyboardAction, isPressed: Bool) -> KeyboardButtonStyle {
    // 上滑角标多为符号/数字, 与符号键同字重 (build-114)。
    let swipeFont = UIFont.systemFont(ofSize: 8, weight: QiziTheme.symbolWeight)

    // 开启键盘配色
    if let hamsterColor = hamsterColor() {
      return KeyboardButtonStyle(
        backgroundColor: buttonBackgroundColor(for: action, isPressed: isPressed, hamsterColor: hamsterColor),
        foregroundColor: buttonForegroundColor(for: action, isPressed: isPressed, hamsterColor: hamsterColor),
        swipeForegroundColor: buttonSwipeForegroundColor(for: action, hamsterColor: hamsterColor),
        font: buttonFont(for: action, hamsterColor: hamsterColor),
        swipeFont: swipeFont,
        cornerRadius: buttonCornerRadius(for: action, hamsterColor: hamsterColor),
        border: buttonBorderStyle(for: action, hamsterColor: hamsterColor),
        shadow: buttonShadowStyle(for: action, hamsterColor: hamsterColor)
      )
    }

    return KeyboardButtonStyle(
      backgroundColor: buttonBackgroundColor(for: action, isPressed: isPressed),
      foregroundColor: buttonForegroundColor(for: action, isPressed: isPressed),
      swipeForegroundColor: UIColor.secondaryLabel,
      font: buttonFont(for: action),
      swipeFont: swipeFont,
      // 圆角与 KeyboardLayoutConfiguration 的配置保持一致 (微信风格: 8pt 圆角)
      cornerRadius: buttonCornerRadius(for: action),
      border: buttonBorderStyle(for: action),
      shadow: buttonShadowStyle(for: action)
    )
  }

  open func buttonStyle(for key: Key, isPressed: Bool) -> KeyboardButtonStyle {
    // 上滑角标多为符号/数字, 与符号键同字重 (build-114)。
    let swipeFont = UIFont.systemFont(ofSize: 8, weight: QiziTheme.symbolWeight)
    let action = key.action

    // 开启键盘配色
    if let hamsterColor = hamsterColor() {
      return KeyboardButtonStyle(
        backgroundColor: buttonBackgroundColor(for: action, isPressed: isPressed, hamsterColor: hamsterColor),
        foregroundColor: buttonForegroundColor(for: action, isPressed: isPressed, hamsterColor: hamsterColor),
        swipeForegroundColor: buttonSwipeForegroundColor(for: action, hamsterColor: hamsterColor),
        font: buttonFont(for: key, hamsterColor: hamsterColor),
        swipeFont: swipeFont,
        cornerRadius: buttonCornerRadius(for: action, hamsterColor: hamsterColor),
        border: buttonBorderStyle(for: action, hamsterColor: hamsterColor),
        shadow: buttonShadowStyle(for: action, hamsterColor: hamsterColor)
      )
    }

    return KeyboardButtonStyle(
      backgroundColor: buttonBackgroundColor(for: action, isPressed: isPressed),
      foregroundColor: buttonForegroundColor(for: action, isPressed: isPressed),
      swipeForegroundColor: UIColor.secondaryLabel,
      font: buttonFont(for: key),
      swipeFont: swipeFont,
      cornerRadius: buttonCornerRadius(for: action),
      border: buttonBorderStyle(for: action),
      shadow: buttonShadowStyle(for: action)
    )
  }

  /// The button text to use for a certain action, if any.
  ///
  /// 用于特定操作的按钮文本（如果有）。
  open func buttonText(for action: KeyboardAction) -> String? {
    action.standardButtonText(for: keyboardContext)
  }

  // MARK: - Callouts

  /**
   The callout style to apply to action and input callouts.

   应用于操作和输入呼出的呼出样式。
   */
  open var calloutStyle: KeyboardCalloutStyle {
    KeyboardCalloutStyle.standard
  }

  /// The style to apply to ``ActionCallout`` views.
  ///
  /// 应用于 ``ActionCallout`` 视图的样式。
  open var actionCalloutStyle: KeyboardActionCalloutStyle {
    var style = KeyboardActionCalloutStyle.standard
    style.callout = calloutStyle
    return style
  }

  /// The style to apply to ``InputCallout`` views.
  ///
  /// 应用于 ``InputCallout`` 视图的样式。
  open var inputCalloutStyle: KeyboardInputCalloutStyle {
    var style = KeyboardInputCalloutStyle.standard
    style.callout = calloutStyle
    return style
  }

  // MARK: - Autocomplete

  /// The style to apply to ``AutocompleteToolbar`` views.
  ///
  /// 应用于 ``AutocompleteToolbar`` 视图的样式。
  public var autocompleteToolbarStyle: AutocompleteToolbarStyle {
    return .standard
  }

  // MARK: - initialisation

  /**
   Create a standard keyboard appearance intance.

   - Parameters:
     - keyboardContext: The keyboard context to use.
   */
  public init(keyboardContext: KeyboardContext) {
    self.keyboardContext = keyboardContext
  }

  // MARK: - Overridable Button Style Components 可覆盖的按钮样式组件

  /// The background color to use for a certain action.
  ///
  /// 根据给定 `isPressed` 状态， 用于特定操作的背景颜色。
  open func buttonBackgroundColor(for action: KeyboardAction, isPressed: Bool) -> UIColor {
    return action.buttonBackgroundColor(for: keyboardContext, isPressed: isPressed)
  }

  open func buttonBackgroundColor(for action: KeyboardAction, isPressed: Bool, hamsterColor: HamsterKeyboardColor) -> UIColor {
    return action.buttonBackgroundColor(for: keyboardContext, isPressed: isPressed, hamsterColor: hamsterColor)
  }

  /// The border style to use for a certain action.
  ///
  /// 用于特定操作的边框样式。
  open func buttonBorderStyle(for action: KeyboardAction) -> KeyboardButtonBorderStyle {
    // 栖字 v4: 扁平无边框
    .noBorder
  }

  open func buttonBorderStyle(for action: KeyboardAction, hamsterColor: HamsterKeyboardColor) -> KeyboardButtonBorderStyle {
    switch action {
    case .emoji, .emojiCategory, .none: return .noBorder
    default: return KeyboardButtonBorderStyle(color: hamsterColor.borderColor, size: 1)
    }
  }

  /// The corner radius to use for a certain action.
  ///
  /// 用于特定操作的圆角半径。
  open func buttonCornerRadius(for action: KeyboardAction) -> CGFloat {
    // 栖字 v4: 九键 (中文+数字) 共用 keyCornerRadius /
    // 26键 14pt 大圆角 (iPad 保持原配置)。数字九键此前
    // 落 14 分支, 与中文九键同尺寸键面圆角不一致
    // (2026-12-28 反馈), 现同引一处常量防再分叉。
    if keyboardContext.deviceType == .pad { return keyboardLayoutConfiguration.buttonCornerRadius }
    switch keyboardContext.keyboardType {
    case .chineseNineGrid, .numericNineGrid:
      return QiziNineGridGeometry.keyCornerRadius
    default:
      return 14
    }
  }

  open func buttonCornerRadius(for action: KeyboardAction, hamsterColor: HamsterKeyboardColor) -> CGFloat {
    hamsterColor.cornerRadius
  }

  /// The font to use for a certain action.
  ///
  /// 用于特定操作的字体。
  open func buttonFont(for action: KeyboardAction) -> UIFont {
    let size = buttonFontSize(for: action)
    guard let weight = buttonFontWeight(for: action) else { return getCacheFont(size: size, weight: nil) }
    return getCacheFont(size: size, weight: weight)
  }

  open func buttonFont(for key: Key) -> UIFont {
    let size = buttonFontSize(for: key)
    guard let weight = buttonFontWeight(for: key) else { return UIFont.systemFont(ofSize: size) }
    return UIFont.systemFont(ofSize: size, weight: weight)
  }

  // TODO: 暂不支持自定义字体
  var cacheFont = [String: UIFont]()
  func getCacheFont(size: CGFloat, weight: UIFont.Weight?) -> UIFont {
    let key = "size:\(size),weight:\(weight?.rawValue ?? 0)"
    if let value = cacheFont[key] {
      return value
    }
    if let weight = weight {
      let font = UIFont.systemFont(ofSize: size, weight: weight)
      cacheFont[key] = font
      return font
    }
    let font = UIFont.systemFont(ofSize: size)
    cacheFont[key] = font
    return font
  }

  open func buttonFont(for action: KeyboardAction, hamsterColor: HamsterKeyboardColor) -> UIFont {
    let size = buttonFontSize(for: action)
    guard let weight = buttonFontWeight(for: action) else { return getCacheFont(size: size, weight: nil) }
    return getCacheFont(size: size, weight: weight)
  }

  open func buttonFont(for key: Key, hamsterColor: HamsterKeyboardColor) -> UIFont {
    let size = buttonFontSize(for: key)
    guard let weight = buttonFontWeight(for: key) else { return getCacheFont(size: size, weight: nil) }
    return getCacheFont(size: size, weight: weight)
  }

  /// The font size to use for a certain action.
  ///
  /// 用于特定操作的字体大小。
  open func buttonFontSize(for action: KeyboardAction) -> CGFloat {
    if action.isShortCommand {
      return 15
    }
    if let override = buttonFontSizePadOverride(for: action) { return override }
    if let override = buttonFontSizeActionOverride(for: action) { return override }
    if action == .returnLastKeyboard || action == .cleanSpellingArea {
      return 15
    }
    // 九宫格字母 (ABC/DEF…): 15.5pt regular (build-105 对
    // GistFlow 截图实测 ABC 字高 10.7pt ≈ 15pt 字号; 我们
    // 19pt 字高 13.7pt, 明显偏大)。
    if case .chineseNineGrid = action { return 15.5 }
    let text = buttonText(for: action) ?? ""
    // 26 键小写字母: 18pt regular, 与九键同一字号语言。
    if action.isInputAction && text.isLowercased { return 18 }
    if action.isSystemAction || action.isPrimaryAction { return 15 }
    return 19
  }

  open func buttonFontSize(for key: Key) -> CGFloat {
    let action = key.action

    if action.isShortCommand {
      return 15
    }

    // patch: 自定义键盘中 symbol 类型且 char 非单个字母的情况，比如 .com / http 等
    if action.isSymbol && key.labelText.count > 1 {
      return 14
    }

    if let override = buttonFontSizePadOverride(for: action) { return override }
    if let override = buttonFontSizeActionOverride(for: action) { return override }
    if action == .returnLastKeyboard || action == .cleanSpellingArea {
      return 15
    }
    // 九宫格字母 (ABC/DEF…): 15.5pt regular, 同上。
    if case .chineseNineGrid = action { return 15.5 }
    let text = key.labelText
    if action.isInputAction && text.isLowercased {
      // 26 键字母 18pt regular, 与九键同一字号语言。
      return 18
    }
    if action.isSystemAction || action.isPrimaryAction { return 15 }
    return 19
  }

  /// The font size to override for a certain action.
  ///
  /// 用于特定操作需要覆盖的字体大小。
  func buttonFontSizeActionOverride(for action: KeyboardAction) -> CGFloat? {
    switch action {
    case .keyboardType(let type): return buttonFontSize(for: type)
    case .space: return 15
    default: return nil
    }
  }

  /// The font size to override for a certain iPad action.
  ///
  /// 在 iPad 上执行特定操作时需要覆盖的字体大小。
  func buttonFontSizePadOverride(for action: KeyboardAction) -> CGFloat? {
    guard keyboardContext.deviceType == .pad else { return nil }
    let isLandscape = keyboardContext.interfaceOrientation.isLandscape
    guard isLandscape else { return nil }
    if action.isAlphabeticKeyboardTypeAction { return 22 }
    if action.isKeyboardTypeAction(.numeric) { return 22 }
    if action.isKeyboardTypeAction(.symbolic) { return 20 }
    return nil
  }

  /// The font size to use for a certain keyboard type.
  ///
  /// 用于特定键盘类型的字体大小。
  open func buttonFontSize(for keyboardType: KeyboardType) -> CGFloat {
    switch keyboardType {
    // 中英切换键横排「中英」/符号/123 与功能键同档 15pt
    // (build-105 对参考截图实测「符号」字高 13pt ≈ 15pt 字号)。
    case .alphabetic, .chinese, .chineseNineGrid, .custom: return 15
    case .numeric, .numericNineGrid, .chineseNumeric: return 15
    case .classifySymbolic, .classifySymbolicOfLight: return 15
    case .symbolic: return 14
    default: return 14
    }
  }

  /// The font weight to use for a certain action.
  ///
  /// 用于特定操作的字体粗细。
  open func buttonFontWeight(for action: KeyboardAction) -> UIFont.Weight? {
    // 键面字重走 QiziTheme token: regular 太细、medium 太粗,
    // 取中间档; 发送/前往键再加一档强调 (build-109 反馈)。
    // 符号/标点键升 symbolWeight, 与文字同等粗细
    // (build-114 反馈: 所有符号和文字一样粗)。
    if action.isEmphasizedPrimaryAction { return QiziTheme.emphasizedKeyLabelWeight }
    if isSymbolAction(action, text: buttonText(for: action) ?? "") {
      return QiziTheme.symbolWeight
    }
    return QiziTheme.keyLabelWeight
  }

  open func buttonFontWeight(for key: Key) -> UIFont.Weight? {
    let action = key.action
    if action.isEmphasizedPrimaryAction { return QiziTheme.emphasizedKeyLabelWeight }
    if isSymbolAction(action, text: key.labelText) {
      return QiziTheme.symbolWeight
    }
    return QiziTheme.keyLabelWeight
  }

  /// 是否符号键: .symbol 族 (标点键/123 页符号)、九键左列
  /// 符号 (同 action 族里 ABC 等字母键靠文本区分)、纯标点
  /// .character (英文 ; . @ 等)、#+ = 符号页入口。
  /// 文本含字母/数字/CJK 的不算 (那是文字键, 走键面字重)。
  private func isSymbolAction(_ action: KeyboardAction, text: String) -> Bool {
    switch action {
    case .symbol, .symbolOfDark:
      return true
    case .keyboardType(.symbolic), .keyboardType(.chineseSymbolic):
      return true
    case .chineseNineGrid, .character, .characterOfDark:
      guard !text.isEmpty else { return false }
      return text.unicodeScalars.allSatisfy {
        !CharacterSet.alphanumerics.contains($0)
      }
    default:
      return false
    }
  }

  /// The foreground color to use for a certain action.
  ///
  /// 用于特定操作的按键前景色。
  open func buttonForegroundColor(for action: KeyboardAction, isPressed: Bool) -> UIColor {
    action.buttonForegroundColor(for: keyboardContext, isPressed: isPressed)
  }

  open func buttonForegroundColor(for action: KeyboardAction, isPressed: Bool, hamsterColor: HamsterKeyboardColor) -> UIColor {
    action.buttonForegroundColor(for: keyboardContext, isPressed: isPressed, hamsterColor: hamsterColor)
  }

  open func buttonSwipeForegroundColor(for action: KeyboardAction, hamsterColor: HamsterKeyboardColor) -> UIColor {
    action.buttonSwipeForegroundColor(for: keyboardContext, hamsterColor: hamsterColor)
  }

  /// The shadow style to use for a certain action.
  ///
  /// 用于特定操作的按键阴影样式。
  open func buttonShadowStyle(for action: KeyboardAction) -> KeyboardButtonShadowStyle {
    // 栖字 v4: 扁平无阴影
    .noShadow
  }

  // TODO: 自定义阴影配色
  open func buttonShadowStyle(for action: KeyboardAction, hamsterColor: HamsterKeyboardColor) -> KeyboardButtonShadowStyle {
    switch action {
    case .characterMargin: return .noShadow
    case .emoji, .emojiCategory: return .noShadow
    case .none: return .noShadow
    default: return .standard
    }
  }
}

extension KeyboardAction {
  /// 是否为强调型 primary (发送/前往): 黑底白字 medium;
  /// 换行/完成/搜索等其余 primary 走普通白键。
  var isEmphasizedPrimaryAction: Bool {
    if case .primary(let type) = self {
      return type == .send || type == .go
    }
    return false
  }

  /// 所有状态的按键背景颜色
  var buttonBackgroundColorForAllStates: UIColor? {
    switch self {
    case .none: return .clear
    case .characterMargin: return HamsterUIColor.shared.clearInteractable
    case .emoji: return HamsterUIColor.shared.clearInteractable
    case .emojiCategory: return HamsterUIColor.shared.clearInteractable
    default: return nil
    }
  }

  /// 给定 `isPressed` 状态下，根据 `context`，获取按键背景色
  func buttonBackgroundColor(for context: KeyboardContext, isPressed: Bool = false) -> UIColor {
    if let color = buttonBackgroundColorForAllStates { return color }
    return isPressed ?
      buttonBackgroundColorForPressedState(for: context) :
      buttonBackgroundColorForIdleState(for: context)
  }

  func buttonBackgroundColor(for context: KeyboardContext, isPressed: Bool = false, hamsterColor: HamsterKeyboardColor) -> UIColor {
    if let color = buttonBackgroundColorForAllStates { return color }
    return isPressed ? hamsterColor.buttonPressedBackColor : hamsterColor.buttonBackColor
  }

  /// 按键空闲状态的背景颜色
  func buttonBackgroundColorForIdleState(for context: KeyboardContext) -> UIColor {
    let dark = context.hasDarkColorScheme
    // 仅发送/前往黑底 (深色反转); 换行等普通 primary 与参考截图一致
    // 用白键 (2026-12-20: 聊天框换行黑键太跳), 其余全部白键。
    if isEmphasizedPrimaryAction {
      // 偏好设置颜色主题: 发送/前往键底走主题强调色 (深浅各一档);
      // 无主题回落默认黑/白反转。
      return QiziTheme.themeColor(
        legacyTheme: context.qiziColorTheme, dark: dark)
    }
    if isUppercasedShiftAction { return QiziTheme.keyPressed(dark: dark) }
    return QiziTheme.key(dark: dark)
  }

  /// 按键按下状态的背景颜色
  func buttonBackgroundColorForPressedState(for context: KeyboardContext) -> UIColor {
    let dark = context.hasDarkColorScheme
    // 主题发送键按下态: 同色压暗一档, 不跳回灰键。
    if isEmphasizedPrimaryAction {
      return QiziTheme.themeColor(
        legacyTheme: context.qiziColorTheme, dark: dark)
        .withAlphaComponent(0.82)
    }
    return QiziTheme.keyPressed(dark: dark)
  }

  /// 全部状态下按键的前景色
  var buttonForegroundColorForAllStates: UIColor? {
    switch self {
    case .none: return .clear
    case .characterMargin: return HamsterUIColor.shared.clearInteractable
    default: return nil
    }
  }

  /// 根据 `isPressed` 状态，`context` 获取按键前景色
  func buttonForegroundColor(for context: KeyboardContext, isPressed: Bool = false) -> UIColor {
    if let color = buttonForegroundColorForAllStates { return color }
    return isPressed ?
      buttonForegroundColorForPressedState(for: context) :
      buttonForegroundColorForIdleState(for: context)
  }

  func buttonForegroundColor(for context: KeyboardContext, isPressed: Bool = false, hamsterColor: HamsterKeyboardColor) -> UIColor {
    if let color = buttonForegroundColorForAllStates { return color }
    return isPressed ? hamsterColor.buttonPressedFrontColor : hamsterColor.buttonFrontColor
  }

  func buttonSwipeForegroundColor(for context: KeyboardContext, hamsterColor: HamsterKeyboardColor) -> UIColor {
    if let color = buttonForegroundColorForAllStates { return color }
    return hamsterColor.buttonSwipeFrontColor
  }

  /// 空闲状态下按键的前景色
  func buttonForegroundColorForIdleState(for context: KeyboardContext) -> UIColor {
    let dark = context.hasDarkColorScheme
    if isEmphasizedPrimaryAction {
      return QiziTheme.onColorText(QiziTheme.themeColor(
        legacyTheme: context.qiziColorTheme, dark: dark))
    }
    if isSystemAction || isCleanSpellingArea { return QiziTheme.ink2(dark: dark) }
    return QiziTheme.ink(dark: dark)
  }

  /// 按下状态下按键的前景色
  func buttonForegroundColorForPressedState(for context: KeyboardContext) -> UIColor {
    let dark = context.hasDarkColorScheme
    // 发送键按下时底色仍是黑/主题色, 字色须与空闲态一致,
    // 不能回落墨色 (黑底墨字看不见)。
    if isEmphasizedPrimaryAction {
      return QiziTheme.onColorText(QiziTheme.themeColor(
        legacyTheme: context.qiziColorTheme, dark: dark))
    }
    return QiziTheme.ink(dark: dark)
  }
}
