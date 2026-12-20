//
//  KeyboardSettingsViewModel.swift
//
//
//  Created by morse on 2023/7/12.
//

import Combine
import HamsterKeyboardKit
import HamsterKit
import OSLog
import ProgressHUD
import UIKit

public enum KeyboardSettingsSubView {
  case numberNineGrid
  case symbols
  case symbolKeyboard
  case keyboardLayout
  /// 长按空格键 (灵敏度 + 长按触发时长)。
  case spaceLongPress
  /// 模糊拼音 (8 组开关 + 重新部署)。
  case fuzzyPinyin
  /// 符号配置 (9 键左侧符号列编辑)。
  case symbolConfig
  /// 26 键按键设置 (原键盘布局列表左滑入口)。
  case chinese26Keys
  /// 预览键盘 (试打输入框)。
  case keyboardPreview
}

public enum NumberNineGridTabView {
  case settings
  case symbols
}

public enum KeyboardLayoutSegmentAction {
  case chineseLayoutSettings
  case chineseLayoutSwipeSettings
}

public class KeyboardSettingsViewModel: ObservableObject, Hashable, Identifiable {
  // MARK: - properties

  public var id = UUID()

  public var displayButtonBubbles: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displayButtonBubbles ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displayButtonBubbles = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.displayButtonBubbles = newValue
    }
  }

  // MARK: - 打字与拼音新键 (键盘侧接线见 KeyboardConfiguration 同名字段)

  /// 显示表情按钮 (默认开)。
  public var displayEmojiButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displayEmojiButton ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displayEmojiButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.displayEmojiButton = newValue
    }
  }

  /// 上拨快捷输入 (默认开): 向上轻扫按键快速输入数字或符号。
  public var enableSwipeUpQuickInput: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableSwipeUpQuickInput ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableSwipeUpQuickInput = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.enableSwipeUpQuickInput = newValue
    }
  }

  /// 标点样式: "chinese" 中文标点 / "english" 英文标点 (默认中文)。
  public var punctuationStyle: String {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.punctuationStyle ?? "chinese"
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.punctuationStyle = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.punctuationStyle = newValue
    }
  }

  /// 中文与英文间自动添加空格 (默认关)。
  public var autoSpaceBetweenChineseAndEnglish: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.autoSpaceBetweenChineseAndEnglish ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.autoSpaceBetweenChineseAndEnglish = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.autoSpaceBetweenChineseAndEnglish = newValue
    }
  }

  /// 中文与数字间自动添加空格 (默认关)。
  public var autoSpaceBetweenChineseAndNumber: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.autoSpaceBetweenChineseAndNumber ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.autoSpaceBetweenChineseAndNumber = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.autoSpaceBetweenChineseAndNumber = newValue
    }
  }

  /// 长按触发时长 (毫秒, 250-600): 写 swipe.longPressDelay (秒)。
  /// 配置里没写时按默认 0.35 秒显示 (与键盘侧兜底一致)。
  /// 语音页的滑杆与这里共用同一配置。
  public var spaceLongPressDelayMs: Int {
    get {
      let seconds = HamsterAppDependencyContainer.shared.configuration.swipe?.longPressDelay ?? 0.35
      return min(600, max(250, Int((seconds * 1000).rounded())))
    }
    set {
      let seconds = Double(min(600, max(250, newValue))) / 1000
      HamsterAppDependencyContainer.shared.configuration.swipe?.longPressDelay = seconds
      HamsterAppDependencyContainer.shared.applicationConfiguration.swipe?.longPressDelay = seconds
    }
  }

  public var upSwipeOnLeft: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.upSwipeOnLeft ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.upSwipeOnLeft = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.upSwipeOnLeft = newValue
    }
  }

  public var disableSwipeLabel: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.disableSwipeLabel ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.disableSwipeLabel = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.disableSwipeLabel = newValue
    }
  }

  public var swipeLabelUpAndDownIrregularLayout: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.swipeLabelUpAndDownIrregularLayout ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.swipeLabelUpAndDownIrregularLayout = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.swipeLabelUpAndDownIrregularLayout = newValue
    }
  }

  public var swipeLabelUpAndDownLayout: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.swipeLabelUpAndDownLayout ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.swipeLabelUpAndDownLayout = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.swipeLabelUpAndDownLayout = newValue
    }
  }

  public var enableEmbeddedInputMode: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableEmbeddedInputMode ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableEmbeddedInputMode = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.enableEmbeddedInputMode = newValue
    }
  }

  public var lockShiftState: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.lockShiftState ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.lockShiftState = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.lockShiftState = newValue
    }
  }

  public var displaySpaceLeftButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displaySpaceLeftButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displaySpaceLeftButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.displaySpaceLeftButton = newValue
    }
  }

  public var spaceLeftButtonProcessByRIME: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.spaceLeftButtonProcessByRIME ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.spaceLeftButtonProcessByRIME = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.spaceLeftButtonProcessByRIME = newValue
    }
  }

  public var keyValueOfSpaceLeftButton: String {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.keyValueOfSpaceLeftButton ?? ""
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.keyValueOfSpaceLeftButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.keyValueOfSpaceLeftButton = newValue
    }
  }

  public var displaySpaceRightButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displaySpaceRightButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displaySpaceRightButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.displaySpaceRightButton = newValue
    }
  }

  public var spaceRightButtonProcessByRIME: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.spaceRightButtonProcessByRIME ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.spaceRightButtonProcessByRIME = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.spaceRightButtonProcessByRIME = newValue
    }
  }

  public var keyValueOfSpaceRightButton: String {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.keyValueOfSpaceRightButton ?? ""
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.keyValueOfSpaceRightButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.keyValueOfSpaceRightButton = newValue
    }
  }

  public var displayChineseEnglishSwitchButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displayChineseEnglishSwitchButton ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displayChineseEnglishSwitchButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.displayChineseEnglishSwitchButton = newValue
    }
  }

  public var chineseEnglishSwitchButtonIsOnLeftOfSpaceButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.chineseEnglishSwitchButtonIsOnLeftOfSpaceButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.chineseEnglishSwitchButtonIsOnLeftOfSpaceButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.chineseEnglishSwitchButtonIsOnLeftOfSpaceButton = newValue
    }
  }

  public var enableToolbar: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.enableToolbar ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.enableToolbar = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.enableToolbar = newValue
    }
  }

  public var showUppercasedCharacterOnChineseKeyboard: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.showUppercasedCharacterOnChineseKeyboard ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.showUppercasedCharacterOnChineseKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.showUppercasedCharacterOnChineseKeyboard = newValue
    }
  }

  public var enableButtonUnderBorder: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableButtonUnderBorder ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableButtonUnderBorder = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.enableButtonUnderBorder = newValue
    }
  }

  public var displaySemicolonButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displaySemicolonButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displaySemicolonButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.displaySemicolonButton = newValue
    }
  }

  public var displayClassifySymbolButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displayClassifySymbolButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.displayClassifySymbolButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.displayClassifySymbolButton = newValue
    }
  }

  public var enableNineGridOfNumericKeyboard: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableNineGridOfNumericKeyboard ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableNineGridOfNumericKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.enableNineGridOfNumericKeyboard = newValue
    }
  }

  public var numberKeyProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.numberKeyProcessByRimeOnNineGridOfNumericKeyboard ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.numberKeyProcessByRimeOnNineGridOfNumericKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.numberKeyProcessByRimeOnNineGridOfNumericKeyboard = newValue
    }
  }

  public var leftSymbolProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.leftSymbolProcessByRimeOnNineGridOfNumericKeyboard ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.leftSymbolProcessByRimeOnNineGridOfNumericKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.leftSymbolProcessByRimeOnNineGridOfNumericKeyboard = newValue
    }
  }

  public var rightSymbolProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.rightSymbolProcessByRimeOnNineGridOfNumericKeyboard ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.rightSymbolProcessByRimeOnNineGridOfNumericKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.rightSymbolProcessByRimeOnNineGridOfNumericKeyboard = newValue
    }
  }

  public var enableSymbolKeyboard: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableSymbolKeyboard ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableSymbolKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.enableSymbolKeyboard = newValue
    }
  }

  public var candidateLabelFontSize: Int {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.candidateLabelFontSize ?? 12
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.candidateLabelFontSize = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.candidateLabelFontSize = newValue
    }
  }

  public var candidateWordFontSize: Int {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.candidateWordFontSize ?? 20
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.candidateWordFontSize = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.candidateWordFontSize = newValue
    }
  }

  public var heightOfToolbar: Int {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.heightOfToolbar ?? 50
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.heightOfToolbar = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.heightOfToolbar = newValue
    }
  }

  public var heightOfCodingArea: Int {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.heightOfCodingArea ?? 10
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.heightOfCodingArea = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.heightOfCodingArea = newValue
    }
  }

  public var codingAreaFontSize: Int {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.codingAreaFontSize ?? 12
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.codingAreaFontSize = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.codingAreaFontSize = newValue
    }
  }

  public var candidateCommentFontSize: Int {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.candidateCommentFontSize ?? 12
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.candidateCommentFontSize = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.candidateCommentFontSize = newValue
    }
  }

  public var displayAppIconButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.displayAppIconButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.displayAppIconButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.displayAppIconButton = newValue
    }
  }

  public var displayKeyboardDismissButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.displayKeyboardDismissButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.displayKeyboardDismissButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.displayKeyboardDismissButton = newValue
    }
  }

  public var displayIndexOfCandidateWord: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.displayIndexOfCandidateWord ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.displayIndexOfCandidateWord = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.displayIndexOfCandidateWord = newValue
    }
  }

  public var displayCommentOfCandidateWord: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.displayCommentOfCandidateWord ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.displayCommentOfCandidateWord = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.displayCommentOfCandidateWord = newValue
    }
  }

  public var swipePaging: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.swipePaging ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.toolbar?.swipePaging = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.toolbar?.swipePaging = newValue
    }
  }

  public var spaceDragSensitivity: Int {
    get {
      HamsterAppDependencyContainer.shared.configuration.swipe?.spaceDragSensitivity ?? 5
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.swipe?.spaceDragSensitivity = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.swipe?.spaceDragSensitivity = newValue
    }
  }

  public var maximumNumberOfCandidateWords: Int {
    get {
      HamsterAppDependencyContainer.shared.configuration.rime?.maximumNumberOfCandidateWords ?? 100
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.rime?.maximumNumberOfCandidateWords = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.rime?.maximumNumberOfCandidateWords = newValue
    }
  }

  public var symbolsOfGridOfNumericKeyboard: [String] {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.symbolsOfGridOfNumericKeyboard ?? []
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.symbolsOfGridOfNumericKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.symbolsOfGridOfNumericKeyboard = newValue
    }
  }

  public var pairsOfSymbols: [String] {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.pairsOfSymbols ?? []
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.pairsOfSymbols = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.pairsOfSymbols = newValue
    }
  }

  public var symbolsOfCursorBack: [String] {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.symbolsOfCursorBack ?? []
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.symbolsOfCursorBack = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.symbolsOfCursorBack = newValue
    }
  }

  public var symbolsOfReturnToMainKeyboard: [String] {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.symbolsOfReturnToMainKeyboard ?? []
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.symbolsOfReturnToMainKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.symbolsOfReturnToMainKeyboard = newValue
    }
  }

  public var symbolsOfChineseNineGridKeyboard: [String] {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.symbolsOfChineseNineGridKeyboard ?? []
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.symbolsOfChineseNineGridKeyboard = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.symbolsOfChineseNineGridKeyboard = newValue
    }
  }

  // 是否启用空格加载文本
  public var enableLoadingTextForSpaceButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableLoadingTextForSpaceButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableLoadingTextForSpaceButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.enableLoadingTextForSpaceButton = newValue
    }
  }

  // 空格按钮加载文本
  public var loadingTextForSpaceButton: String {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.loadingTextForSpaceButton ?? ""
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.loadingTextForSpaceButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.loadingTextForSpaceButton = newValue
    }
  }

  // 空格按钮长显文本
  public var labelTextForSpaceButton: String {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.labelTextForSpaceButton ?? ""
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.labelTextForSpaceButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.labelTextForSpaceButton = newValue
    }
  }

  // 空格按钮长显为当前输入方案
  // 当开启此选项后，labelForSpaceButton 设置的值无效
  public var showCurrentInputSchemaNameForSpaceButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.showCurrentInputSchemaNameForSpaceButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.showCurrentInputSchemaNameForSpaceButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.showCurrentInputSchemaNameForSpaceButton = newValue
    }
  }

  // 空格按钮加载文字显示当前输入方案
  // 当开启此选项后， loadingTextForSpaceButton 设置的值无效
  public var showCurrentInputSchemaNameOnLoadingTextForSpaceButton: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.showCurrentInputSchemaNameOnLoadingTextForSpaceButton ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.showCurrentInputSchemaNameOnLoadingTextForSpaceButton = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.showCurrentInputSchemaNameOnLoadingTextForSpaceButton = newValue
    }
  }

  /// 中文标准键盘默认划动选项
  public var chineseStanderSystemKeyboardSwipeList: [Key] {
    get {
      HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe?
        .first(where: { $0.keyboardType?.isChinesePrimaryKeyboard ?? false })?
        .keys ?? []
    }
    set {
      if let index = HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe?.firstIndex(where: { $0.keyboardType?.isChinesePrimaryKeyboard ?? false }) {
        HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe![index] = .init(keyboardType: .chinese(.lowercased), keys: newValue)
        HamsterAppDependencyContainer.shared.applicationConfiguration.swipe?.keyboardSwipe = HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe
      } else {
        if var keyboardSwipe = HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe {
          keyboardSwipe.append(.init(keyboardType: .chinese(.lowercased), keys: newValue))
          HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe = keyboardSwipe
          HamsterAppDependencyContainer.shared.applicationConfiguration.swipe?.keyboardSwipe = keyboardSwipe
        } else {
          HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe = [.init(keyboardType: .chinese(.lowercased), keys: newValue)]
          HamsterAppDependencyContainer.shared.applicationConfiguration.swipe?.keyboardSwipe = [.init(keyboardType: .chinese(.lowercased), keys: newValue)]
        }
      }
    }
  }

  /// 选择键盘类型
  public var useKeyboardType: KeyboardType? {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.useKeyboardType?.keyboardType
    }
    set {
      guard let keyboardType = newValue else { return }
      // App 内勾选主键盘必须生效: 清掉键盘内菜单切换留下的
      // UserDefaults 覆盖值 (启动时它优先于配置, 不清则勾选静默失效)。
      UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid = nil
      if case .custom(let named, _) = keyboardType {
        if !named.isEmpty {
          HamsterAppDependencyContainer.shared.configuration.keyboard?.useKeyboardType = keyboardType.yamlString
          HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.useKeyboardType = keyboardType.yamlString
        }
        return
      }
      HamsterAppDependencyContainer.shared.configuration.keyboard?.useKeyboardType = keyboardType.yamlString
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.useKeyboardType = keyboardType.yamlString
    }
  }

  /// 键盘布局用户选择设置键盘类型
  public var settingsKeyboardType: KeyboardType? = nil

  /// 键盘布局列表只列内置拼音布局: 导入的自定义布局不再出现在 UI 里, 底层配置原样保留。
  public var keyboardLayoutList: [KeyboardType] {
    [
      .chineseNineGrid,
      .chinese(.lowercased),
    ]
  }

  // MARK: - 每布局词库 (第 10 轮第 7 条, 九宫格页用)

  /// 九宫格可选词库: 只列拼音词库 (数字要先拼出拼音音节才能出候选,
  /// 纯字母词库绑上去也没候选)。
  public var nineGridDictionaryOptions: [LayoutDictionary.DictionaryOption] {
    LayoutDictionary.availableDictionaries(pinyinCapableOnly: true)
  }

  /// 九宫格当前生效的词库 id。
  public var nineGridDictionaryId: String {
    LayoutDictionary.effectiveBinding(for: .t9)
  }

  /// 九宫格当前生效的词库显示名。
  public var nineGridDictionaryDisplayName: String {
    LayoutDictionary.displayName(for: nineGridDictionaryId)
  }

  /// 改九宫格词库: 存绑定 + 立刻写补丁, 仍要点「重新部署」才生效。
  public func setNineGridDictionary(_ dictionaryId: String) {
    LayoutDictionary.setBinding(dictionaryId, for: .t9)
  }

  // MARK: - combine

  // 中文九宫格符号列表编辑状态
  @Published
  public var symbolsOfChineseNineGridIsEditing: Bool = false

  @Published
  public var symbolTableIsEditing: Bool = false

  /// 键盘类型
  /// 注意：没有为属性 useKeyboardType 加 @Published 是因为不想进入键盘布局页面解决跳转
  public var useKeyboardTypeSubject = PassthroughSubject<KeyboardType, Never>()
  public var useKeyboardTypePublished: AnyPublisher<KeyboardType, Never> {
    useKeyboardTypeSubject.eraseToAnyPublisher()
  }

  /// 重置信号，当需要 table/collection 重新加载时使用
  public var resetSignSubject = PassthroughSubject<Bool, Never>()
  public var resetSignPublished: AnyPublisher<Bool, Never> {
    resetSignSubject.eraseToAnyPublisher()
  }

  /// navigation 转 subview
  private let subViewSubject = PassthroughSubject<KeyboardSettingsSubView, Never>()
  public var subViewPublished: AnyPublisher<KeyboardSettingsSubView, Never> {
    subViewSubject.eraseToAnyPublisher()
  }

  /// 数字九宫格页面切换
  private let numberNineGridSubviewSwitchSubject = CurrentValueSubject<NumberNineGridTabView, Never>(.settings)
  public var numberNineGridSubviewSwitchPublished: AnyPublisher<NumberNineGridTabView, Never> {
    numberNineGridSubviewSwitchSubject.eraseToAnyPublisher()
  }

  /// 符号设置页面切换
  private let symbolSettingsSubviewSwitchSubject = CurrentValueSubject<Int, Never>(0)
  public var symbolSettingsSubviewPublished: AnyPublisher<Int, Never> {
    symbolSettingsSubviewSwitchSubject.eraseToAnyPublisher()
  }

  /// 键盘布局 segment 切换
  private var segmentActionSubject = PassthroughSubject<KeyboardLayoutSegmentAction, Never>()
  public var segmentActionPublished: AnyPublisher<KeyboardLayoutSegmentAction, Never> {
    segmentActionSubject.eraseToAnyPublisher()
  }

  /// 按键划动设置页面
  public var keySwipeSettingsActionSubject = PassthroughSubject<(Key, KeyboardType), Never>()
  public var keySwipeSettingsActionPublished: AnyPublisher<(Key, KeyboardType), Never> {
    keySwipeSettingsActionSubject.eraseToAnyPublisher()
  }

  /// 打开文档页面
  public var openDocumentPickerSubject = PassthroughSubject<Bool, Never>()
  public var openDocumentPickerPublished: AnyPublisher<Bool, Never> {
    openDocumentPickerSubject.eraseToAnyPublisher()
  }

  /// keyboardLayout Root View Reload
  public var reloadRootViewSubject = PassthroughSubject<Bool, Never>()
  public var reloadRootViewPublished: AnyPublisher<Bool, Never> {
    reloadRootViewSubject.eraseToAnyPublisher()
  }

  /// 划动设置页面重新加载
  public var reloadKeySwipeSettingViewSubject = PassthroughSubject<(Key, KeyboardType), Never>()
  public var reloadKeySwipeSettingViewPublished: AnyPublisher<(Key, KeyboardType), Never> {
    reloadKeySwipeSettingViewSubject.eraseToAnyPublisher()
  }

  /// 划动设置页面选项弹出框
  public var alertSwipeSettingSubject = PassthroughSubject<(KeyboardActionOption, KeySwipe, Key, KeyboardType), Never>()
  public var alertSwipeSettingPublished: AnyPublisher<(KeyboardActionOption, KeySwipe, Key, KeyboardType), Never> {
    alertSwipeSettingSubject.eraseToAnyPublisher()
  }

  /// 划动设置页面删除对话框
  public var alertSwipeSettingDeleteConfirmSubject = PassthroughSubject<() -> Void, Never>()
  public var alertSwipeSettingDeleteConfirmPublished: AnyPublisher<() -> Void, Never> {
    alertSwipeSettingDeleteConfirmSubject.eraseToAnyPublisher()
  }

  /// 新增划动设置页面弹出框
  public var addAlertSwipeSettingSubject = PassthroughSubject<(KeyboardActionOption, (KeyboardAction) -> Void), Never>()
  public var addAlertSwipeSettingPublished: AnyPublisher<(KeyboardActionOption, (KeyboardAction) -> Void), Never> {
    addAlertSwipeSettingSubject.eraseToAnyPublisher()
  }

  /// 新增划动设置页面 dismiss
  public var addAlertSwipeSettingDismissSubject = PassthroughSubject<(Key, KeyboardType), Never>()
  public var addAlertSwipeSettingDismissPublished: AnyPublisher<(Key, KeyboardType), Never> {
    addAlertSwipeSettingDismissSubject.eraseToAnyPublisher()
  }

  /// 中文26键划动列表重新加载
  public var chineseStanderSystemKeyboardSwipeListReloadSubject = PassthroughSubject<Bool, Never>()
  public var chineseStanderSystemKeyboardSwipeListReloadPublished: AnyPublisher<Bool, Never> {
    chineseStanderSystemKeyboardSwipeListReloadSubject.eraseToAnyPublisher()
  }

  /// 设置列表重新加载信号: 折叠显隐变化 (空格两侧键/Comment 字号/
  /// 编码区/加载文字) 与换词库后刷新下拉行显示值时发送,
  /// 当前列表页收到后 reloadData 重新取行数据。
  public var reloadSettingsListSubject = PassthroughSubject<Bool, Never>()
  public var reloadSettingsListPublished: AnyPublisher<Bool, Never> {
    reloadSettingsListSubject.eraseToAnyPublisher()
  }

  /// 跳到顶层设置子页 (输入方案/键盘配色): 由依赖容器注入,
  /// 转发到 MainViewModel 的导航 subject。
  public var navigateToSettingsSubView: ((SettingsSubView) -> Void)?

  /// 从布局和显示页跳空格键文字页: 由 LayoutDisplayViewController 注入
  /// (空格页实例归它持有)。
  public var navigateToSpaceSettings: (() -> Void)?

  // MARK: - 设置项 (栖字 8 卡归组, 见 settings-audit)

  /// "打字与拼音"枢纽页 (首页卡片落地页), 按 GistFlow 的功能
  /// 分组重做: 表头是拼音键盘布局选择器 (PinyinLayoutPickerView),
  /// 下面依次是拼音 / 按键与显示 / 符号与数字 / 自动空格 / 高级,
  /// 表尾是预览键盘按钮。每项只出现一次: 按键气泡从按键效果页
  /// 移到这里, 拼音显示位置从布局和显示页移到这里, 数字9键
  /// 开关只在这里 (高级 RIME 行在数字九宫格设置子页)。
  var keyboardSettingsItems: [SettingSectionModel] {
    [
      .init(
        title: "拼音",
        items: [
          .init(
            icon: UIImage(systemName: "hand.tap"),
            text: "长按空格键",
            secondaryText: "拖动移动光标, 长按不放语音听写",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationLinkLabel: { "光标 / 语音" },
            navigationAction: { [unowned self] in
              self.subViewSubject.send(.spaceLongPress)
            }),
          .init(
            icon: UIImage(systemName: "book.closed"),
            text: "拼音词库",
            secondaryText: "9 键与 26 键共用, 改完需重新部署",
            type: .pullDown,
            textValue: { LayoutDictionary.displayName(for: LayoutDictionary.effectiveBinding(for: .rimeIce)) },
            pullDownMenuActionsBuilder: { [unowned self] in
              // 两布局共用一个词库, 只列拼音词库 (9 键数字要先
              // 拼出拼音音节, 纯字母词库绑上去没候选)。
              LayoutDictionary.availableDictionaries(pinyinCapableOnly: true)
                .map { option in
                  UIAction(
                    title: option.displayName,
                    state: LayoutDictionary.effectiveBinding(for: .rimeIce) == option.id ? .on : .off
                  ) { _ in
                    LayoutDictionary.setBinding(option.id, for: .rimeIce)
                    LayoutDictionary.setBinding(option.id, for: .t9)
                    self.reloadSettingsListSubject.send(true)
                  }
                }
            }),
          .init(
            icon: UIImage(systemName: "text.cursor"),
            text: "拼音显示位置",
            secondaryText: "打字时拼音显示在哪里",
            type: .segmented,
            segmentedTitles: ["候选栏", "输入框"],
            segmentedIndex: { [unowned self] in enableEmbeddedInputMode ? 1 : 0 },
            segmentedHandled: { [unowned self] in
              // 不发 reload: 免得打断分段指示块的滑动动画;
              // 布局和显示页进页面时会按新值折叠编码区。
              enableEmbeddedInputMode = $0 == 1
            }),
          .init(
            icon: UIImage(systemName: "character.book.closed"),
            text: "模糊拼音",
            secondaryText: "z/zh、n/l、an/ang 等发音相近时也能出候选",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationLinkLabel: { [unowned self] in
              let count = fuzzyPinyinSelectedGroups.count
              return count == 0 ? "已关闭" : "已开启 \(count) 组"
            },
            navigationAction: { [unowned self] in
              self.subViewSubject.send(.fuzzyPinyin)
            }),
        ]),
      .init(
        title: "智能输入",
        footer: "智能候选排序根据你打过的搭配调整候选顺序, 纯本地学习, 不上云、不进备份; 关掉停学停排, 已学数据保留, 点「清空学习数据」彻底删掉。拼音词库为雾凇拼音 (万象整栈评测未过门, 不提供切换)。",
        items: [
          .init(
            icon: UIImage(systemName: "wand.and.stars"),
            text: "智能候选排序",
            secondaryText: "纠正选中一次, 下次同搭配直接排前面 (默认关)",
            type: .toggle,
            toggleValue: { UserDefaults.hamster.smartCandidateRankingEnabled },
            toggleHandled: { UserDefaults.hamster.smartCandidateRankingEnabled = $0 }),
          .init(
            icon: UIImage(systemName: "arrow.turn.down.right"),
            text: "下文联想",
            secondaryText: "上屏后在候选栏给出下一段联想",
            type: .toggle,
            toggleValue: { UserDefaults.hamster.associationSuggestionsEnabled },
            toggleHandled: { UserDefaults.hamster.associationSuggestionsEnabled = $0 }),
          .init(
            icon: UIImage(systemName: "checkmark.bubble"),
            text: "智能纠错",
            secondaryText: "组字时长按候选, 查看整句备选 (不改已上屏文字)",
            type: .toggle,
            toggleValue: { UserDefaults.hamster.smartCorrectionEnabled },
            toggleHandled: { UserDefaults.hamster.smartCorrectionEnabled = $0 }),
          .init(
            icon: UIImage(systemName: "face.smiling"),
            text: "Emoji 联想",
            secondaryText: "首选含开心/谢谢等词时, 候选末尾追加 emoji (默认关)",
            type: .toggle,
            toggleValue: { UserDefaults.hamster.emojiAssociationEnabled },
            toggleHandled: { UserDefaults.hamster.emojiAssociationEnabled = $0 }),
          .init(
            icon: UIImage(systemName: "trash"),
            text: "清空学习数据",
            secondaryText: "删掉智能候选排序学到的全部搭配",
            type: .settings,
            navigationLinkLabel: { "已学 \(ContextFreqStore.shared.pairCount) 对" },
            buttonAction: { [unowned self] in
              ContextFreqStore.shared.clearAll()
              self.reloadSettingsListSubject.send(true)
            }),
        ]),
      .init(
        title: "按键与显示",
        footer: Self.enableKeyboardAutomaticallyLowercaseRemark,
        items: [
          .init(
            icon: UIImage(systemName: "face.smiling"),
            text: "显示表情按钮",
            secondaryText: "键盘上显示表情入口",
            type: .toggle,
            toggleValue: { [unowned self] in displayEmojiButton },
            toggleHandled: { [unowned self] in
              displayEmojiButton = $0
            }),
          .init(
            icon: UIImage(systemName: "text.bubble"),
            text: "26 键位气泡",
            secondaryText: "按下 26 键时在按键上方显示放大气泡",
            type: .toggle,
            toggleValue: { [unowned self] in displayButtonBubbles },
            toggleHandled: { [unowned self] in
              displayButtonBubbles = $0
            }),
          .init(
            icon: UIImage(systemName: "arrow.up.circle"),
            text: "上拨快捷输入",
            secondaryText: "向上轻扫按键快速输入数字或符号",
            type: .toggle,
            toggleValue: { [unowned self] in enableSwipeUpQuickInput },
            toggleHandled: { [unowned self] in
              enableSwipeUpQuickInput = $0
            }),
          .init(
            icon: UIImage(systemName: "shift"),
            text: "Shift 状态锁定",
            secondaryText: "双击 Shift 锁定大写",
            type: .toggle,
            toggleValue: { [unowned self] in lockShiftState },
            toggleHandled: { [unowned self] in
              lockShiftState = $0
            }),
          .init(
            icon: UIImage(systemName: "hand.draw"),
            text: "划动分页",
            secondaryText: "在候选栏左右划动翻页",
            type: .toggle,
            toggleValue: { [unowned self] in swipePaging },
            toggleHandled: { [unowned self] in
              swipePaging = $0
            }),
          .init(
            icon: UIImage(systemName: "keyboard"),
            text: "26 键按键",
            secondaryText: "大写字母、分号键、符号键、中英切换与空格两侧键",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationAction: { [unowned self] in
              self.subViewSubject.send(.chinese26Keys)
            }),
        ]),
      .init(
        title: "符号与数字",
        items: [
          .init(
            icon: UIImage(systemName: "text.quote"),
            text: "标点样式",
            secondaryText: "中文标点，。？！ / 英文标点 , . ? !",
            type: .segmented,
            segmentedTitles: ["中文标点", "英文标点"],
            segmentedIndex: { [unowned self] in punctuationStyle == "english" ? 1 : 0 },
            segmentedHandled: { [unowned self] in
              punctuationStyle = $0 == 1 ? "english" : "chinese"
            }),
          .init(
            icon: UIImage(systemName: "sidebar.left"),
            text: "符号配置",
            secondaryText: "9 键左侧符号列",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationLinkLabel: { [unowned self] in
              symbolsOfChineseNineGridKeyboard.joined()
            },
            navigationAction: { [unowned self] in
              self.subViewSubject.send(.symbolConfig)
            }),
          .init(
            icon: UIImage(systemName: "textformat.abc"),
            text: "符号设置",
            secondaryText: "符号键盘的符号列表与配对符号",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationAction: { [unowned self] in
              self.subViewSubject.send(.symbols)
            }),
          .init(
            icon: UIImage(systemName: "square.grid.3x3"),
            text: "分类符号键盘",
            secondaryText: "按分类整页浏览符号",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationLinkLabel: { [unowned self] in enableSymbolKeyboard ? "启用" : "禁用" },
            navigationAction: { [unowned self] in
              self.subViewSubject.send(.symbolKeyboard)
            }),
          .init(
            icon: UIImage(systemName: "number.square"),
            text: "数字 9 键",
            secondaryText: "点 123 进入九宫格数字键盘",
            type: .toggle,
            toggleValue: { [unowned self] in enableNineGridOfNumericKeyboard },
            toggleHandled: { [unowned self] in
              enableNineGridOfNumericKeyboard = $0
            }),
          .init(
            icon: UIImage(systemName: "gearshape"),
            text: "数字九宫格设置",
            secondaryText: "数字与符号是否经 RIME 处理等高级选项",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationAction: { [unowned self] in
              self.subViewSubject.send(.numberNineGrid)
            }),
        ]),
      .init(
        title: "自动空格",
        items: [
          .init(
            icon: UIImage(systemName: "arrow.left.and.right"),
            text: "中文与英文间自动添加空格",
            type: .toggle,
            toggleValue: { [unowned self] in autoSpaceBetweenChineseAndEnglish },
            toggleHandled: { [unowned self] in
              autoSpaceBetweenChineseAndEnglish = $0
            }),
          .init(
            icon: UIImage(systemName: "number"),
            text: "中文与数字间自动添加空格",
            type: .toggle,
            toggleValue: { [unowned self] in autoSpaceBetweenChineseAndNumber },
            toggleHandled: { [unowned self] in
              autoSpaceBetweenChineseAndNumber = $0
            }),
        ]),
      .init(
        title: "高级",
        footer: "勾选要在键盘内切换的输入方案, 或导入方案 zip。云端方案下载/上传已移除, 方案只从本机导入。",
        items: [
          .init(
            icon: UIImage(systemName: "highlighter"),
            text: "输入方案设置",
            secondaryText: "切换与导入 RIME 输入方案",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationAction: { [unowned self] in
              navigateToSettingsSubView?(.inputSchema)
            }),
        ]),
    ]
  }

  /// 长按空格键子页: 移动光标灵敏度 + 长按触发时长。
  /// 长按不移动触发语音听写 (设置在首页「语音输入」卡)。
  var spaceLongPressSettings: [SettingSectionModel] {
    [
      .init(
        title: "移动光标",
        footer: "按下空格就横向拖动即可移动光标; 按住不放则进入语音听写 (引擎与权限在首页「语音输入」里设置)。灵敏度数值越小, 滑动同样距离光标移动越多。",
        items: [
          .init(
            text: "灵敏度",
            secondaryText: "空格滑动时光标移动的快慢",
            type: .step,
            textValue: { [unowned self] in String(spaceDragSensitivity) },
            minValue: 1,
            maxValue: 100,
            stepValue: 1,
            valueChangeHandled: { [unowned self] in
              spaceDragSensitivity = Int($0)
            }),
          .init(
            text: "长按触发时长",
            secondaryText: "按住空格多久后进入语音听写",
            type: .step,
            textValue: { [unowned self] in "\(spaceLongPressDelayMs) ms" },
            minValue: 250,
            maxValue: 600,
            stepValue: 10,
            valueChangeHandled: { [unowned self] in
              spaceLongPressDelayMs = Int($0)
            }),
        ]),
    ]
  }

  // MARK: - 模糊拼音 (HamsterKit FuzzyPinyin, 8 组)

  /// 模糊拼音 8 组: (组 id, 显示名)。id 与 FuzzyPinyin 的组定义一致。
  static let fuzzyPinyinGroups: [(id: String, title: String)] = [
    ("z_zh", "z = zh"),
    ("c_ch", "c = ch"),
    ("s_sh", "s = sh"),
    ("n_l", "n = l"),
    ("f_h", "f = h"),
    ("an_ang", "an = ang"),
    ("en_eng", "en = eng"),
    ("in_ing", "in = ing"),
  ]

  /// 当前开启的模糊拼音组 (默认全关)。
  var fuzzyPinyinSelectedGroups: [String] {
    FuzzyPinyin.selectedGroups
  }

  func setFuzzyPinyinGroup(_ groupId: String, enabled: Bool) {
    var groups = FuzzyPinyin.selectedGroups
    if enabled {
      if !groups.contains(groupId) { groups.append(groupId) }
    } else {
      groups.removeAll { $0 == groupId }
    }
    // 按固定组序存, 免得补丁顺序随点选顺序漂移。
    let ordered = Self.fuzzyPinyinGroups.map(\.id).filter { groups.contains($0) }
    FuzzyPinyin.setSelectedGroups(ordered)
    FuzzyPinyin.applySelected()
    // 不发 reload: 免得打断开关动画; 枢纽页返回时 viewWillAppear 刷新组数。
  }

  /// 模糊拼音子页: 8 组开关 + 重新部署。
  var fuzzyPinyinSettings: [SettingSectionModel] {
    [
      .init(
        title: "模糊音组",
        footer: "开启会影响候选排序, 需重新部署生效, 效果待评测验证。只开自己分不清的组即可, 开得越多候选越杂。",
        items: Self.fuzzyPinyinGroups.map { group in
          SettingItemModel(
            text: group.title,
            type: .toggle,
            toggleValue: { [unowned self] in fuzzyPinyinSelectedGroups.contains(group.id) },
            toggleHandled: { [unowned self] in
              setFuzzyPinyinGroup(group.id, enabled: $0)
            })
        }),
      .init(
        items: [
          .init(
            text: "重新部署",
            type: .button,
            buttonAction: {
              await HamsterAppDependencyContainer.shared.rimeViewModel.rimeDeploy()
            }),
        ]),
    ]
  }

  /// 当前实际生效的主键盘名 (键盘内菜单切过布局时以 UserDefaults 为准,
  /// 与 KeyboardContext 启动逻辑一致)。
  var effectiveKeyboardTypeName: String {
    if let isNineGrid = UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid {
      return isNineGrid ? "中文九宫格" : "中文26键"
    }
    guard let keyboardType = useKeyboardType else { return "" }
    switch keyboardType {
    case .chineseNineGrid:
      return "中文九宫格"
    case .chinese:
      return "中文26键"
    case .custom(let name, _):
      return name
    default:
      return ""
    }
  }

  /// 当前实际生效的是否为 9 键 (布局选择器选中态用,
  /// 与 effectiveKeyboardTypeName 同一判定)。
  var isNineGridEffective: Bool {
    if let isNineGrid = UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid {
      return isNineGrid
    }
    return useKeyboardType == .chineseNineGrid
  }

  /// 中文 26 键按键设置 (打字与拼音页「26 键按键」进入,
  /// 键盘布局列表左滑也能进)。词库在枢纽页统一设置, 这里不再重复。
  /// 空格两侧自定义键的子项随开关折叠显隐, 中英切换键位置同理。
  var chineseStanderSystemKeyboardSettingsItems: [SettingSectionModel] {
    var keyItems: [SettingItemModel] = [
      .init(
        text: "显示大写字母",
        type: .toggle,
        toggleValue: { [unowned self] in showUppercasedCharacterOnChineseKeyboard },
        toggleHandled: { [unowned self] in
          showUppercasedCharacterOnChineseKeyboard = $0
        }),
      .init(
        text: "启用分号按键",
        type: .toggle,
        toggleValue: { [unowned self] in displaySemicolonButton },
        toggleHandled: { [unowned self] in
          displaySemicolonButton = $0
        }),
      .init(
        text: "显示符号分类键",
        type: .toggle,
        toggleValue: { [unowned self] in displayClassifySymbolButton },
        toggleHandled: { [unowned self] in
          displayClassifySymbolButton = $0
        }),
      .init(
        text: "启用中英切换按键",
        type: .toggle,
        toggleValue: { [unowned self] in displayChineseEnglishSwitchButton },
        toggleHandled: { [unowned self] in
          displayChineseEnglishSwitchButton = $0
          reloadSettingsListSubject.send(true)
        }),
    ]
    if displayChineseEnglishSwitchButton {
      keyItems.append(
        .init(
          text: "中英切换键位于空格左侧",
          type: .toggle,
          toggleValue: { [unowned self] in chineseEnglishSwitchButtonIsOnLeftOfSpaceButton },
          toggleHandled: { [unowned self] in
            chineseEnglishSwitchButtonIsOnLeftOfSpaceButton = $0
          }))
    }

    var spaceSideItems: [SettingItemModel] = [
      .init(
        text: "启用空格左侧按键",
        type: .toggle,
        toggleValue: { [unowned self] in displaySpaceLeftButton },
        toggleHandled: { [unowned self] in
          displaySpaceLeftButton = $0
          reloadSettingsListSubject.send(true)
        }),
    ]
    if displaySpaceLeftButton {
      spaceSideItems.append(contentsOf: [
        .init(
          text: "左侧按键由RIME处理",
          type: .toggle,
          toggleValue: { [unowned self] in spaceLeftButtonProcessByRIME },
          toggleHandled: { [unowned self] in
            spaceLeftButtonProcessByRIME = $0
          }),
        .init(
          icon: UIImage(systemName: "square.and.pencil"),
          placeholder: "左侧按键键值",
          type: .textField,
          textValue: { [unowned self] in keyValueOfSpaceLeftButton },
          textHandled: { [unowned self] in
            keyValueOfSpaceLeftButton = $0
          }),
      ])
    }
    spaceSideItems.append(
      .init(
        text: "启用空格右侧按键",
        type: .toggle,
        toggleValue: { [unowned self] in displaySpaceRightButton },
        toggleHandled: { [unowned self] in
          displaySpaceRightButton = $0
          reloadSettingsListSubject.send(true)
        }))
    if displaySpaceRightButton {
      spaceSideItems.append(contentsOf: [
        .init(
          text: "右侧按键由RIME处理",
          type: .toggle,
          toggleValue: { [unowned self] in spaceRightButtonProcessByRIME },
          toggleHandled: { [unowned self] in
            spaceRightButtonProcessByRIME = $0
          }),
        .init(
          icon: UIImage(systemName: "square.and.pencil"),
          placeholder: "右侧按键键值",
          type: .textField,
          textValue: { [unowned self] in keyValueOfSpaceRightButton },
          textHandled: { [unowned self] in
            keyValueOfSpaceRightButton = $0
          }),
      ])
    }

    return [
      .init(
        title: "按键",
        footer: "“显示符号分类键”是键盘上的符号入口键位; 分类符号键盘本身的开关在打字与拼音页。拼音词库也在打字与拼音页统一设置 (9 键与 26 键共用)。",
        items: keyItems),
      .init(
        title: "空格两侧自定义键",
        footer: "在空格左右各加一个自定义键 (默认左 \",\"、右 \".\")。由 RIME 处理时键值交给输入方案, 否则直接上屏。",
        items: spaceSideItems),
    ]
  }

  /// "定制工具栏"页的菜单开关一节 (工具镜像列表由 ToolbarSettingsRootView
  /// 直接读 UserDefaults 工具栏数据渲染)。
  /// 原候选栏设置页的其余项已拆走: 候选字号/高度等去布局和显示,
  /// 划动分页去打字与拼音; 启用候选工具栏/收起图标/候选项序号已删除
  /// (恒开/恒显/恒隐藏, 见容器里的 normalizeRemovedSettings)。
  var toolbarMenuSettings: [SettingSectionModel] {
    [
      .init(
        title: "菜单按钮",
        footer: "工具栏最左侧的栖字标记按钮, 点开是工具菜单 (剪贴板、常用语、切换布局、定制工具栏等)。关掉后工具栏只剩下面的工具与最右侧的收起键。",
        items: [
          .init(
            text: "显示菜单按钮",
            type: .toggle,
            toggleValue: { [unowned self] in displayAppIconButton },
            toggleHandled: { [unowned self] in
              displayAppIconButton = $0
            }),
        ]),
    ]
  }

  /// "布局和显示"页: 候选栏外观的唯一入口 (原候选栏设置页与本页
  /// 重复的 7 项只留这里)。拼音显示位置已移到打字与拼音页,
  /// 这里只按它折叠编码区行。Comment 字号随 Comment 开关折叠。
  var layoutDisplaySettings: [SettingSectionModel] {
    var candidateItems: [SettingItemModel] = [
      .init(
        text: "候选字体大小",
        type: .step,
        textValue: { [unowned self] in String(candidateWordFontSize) },
        minValue: 10,
        maxValue: 30,
        stepValue: 1,
        valueChangeHandled: { [unowned self] in
          candidateWordFontSize = Int($0)
        }),
      .init(
        text: "显示候选 Comment",
        type: .toggle,
        toggleValue: { [unowned self] in displayCommentOfCandidateWord },
        toggleHandled: { [unowned self] in
          displayCommentOfCandidateWord = $0
          reloadSettingsListSubject.send(true)
        }),
    ]
    if displayCommentOfCandidateWord {
      candidateItems.append(
        .init(
          text: "候选 Comment 字体大小",
          type: .step,
          textValue: { [unowned self] in String(candidateCommentFontSize) },
          minValue: 5,
          maxValue: 30,
          stepValue: 1,
          valueChangeHandled: { [unowned self] in
            candidateCommentFontSize = Int($0)
          }))
    }
    candidateItems.append(contentsOf: [
      .init(
        text: "候选字最大数量",
        type: .step,
        textValue: { [unowned self] in String(maximumNumberOfCandidateWords) },
        minValue: 50,
        maxValue: 500,
        stepValue: 50,
        valueChangeHandled: { [unowned self] in
          maximumNumberOfCandidateWords = Int($0)
        }),
      .init(
        text: "候选栏高度",
        type: .step,
        textValue: { [unowned self] in String(heightOfToolbar) },
        minValue: 30,
        maxValue: 80,
        stepValue: 1,
        valueChangeHandled: { [unowned self] in
          heightOfToolbar = Int($0)
        }),
    ])
    if !enableEmbeddedInputMode {
      candidateItems.append(contentsOf: [
        .init(
          text: "编码区高度",
          type: .step,
          textValue: { [unowned self] in String(heightOfCodingArea) },
          minValue: 5,
          maxValue: 20,
          stepValue: 1,
          valueChangeHandled: { [unowned self] in
            heightOfCodingArea = Int($0)
          }),
        .init(
          text: "编码区字体大小",
          type: .step,
          textValue: { [unowned self] in String(codingAreaFontSize) },
          minValue: 5,
          maxValue: 20,
          stepValue: 1,
          valueChangeHandled: { [unowned self] in
            codingAreaFontSize = Int($0)
          }),
      ])
    }

    return [
      .init(
        title: "候选栏",
        footer: enableEmbeddedInputMode
          ? "拼音显示在输入框时没有编码区, 编码区高度/字号已折叠。拼音显示位置在打字与拼音页设置。"
          : "拼音显示位置在打字与拼音页设置。",
        items: candidateItems),
      .init(
        title: "按键",
        footer: "划动文本是按键角上的上划/下划小字。",
        items: [
          .init(
            text: "显示按键底部边框",
            type: .toggle,
            toggleValue: { [unowned self] in enableButtonUnderBorder },
            toggleHandled: { [unowned self] in
              enableButtonUnderBorder = $0
            }),
          .init(
            text: "划动文本",
            type: .segmented,
            segmentedTitles: ["关闭", "上下", "左右"],
            segmentedIndex: { [unowned self] in swipeLabelSegmentIndex },
            segmentedHandled: { [unowned self] in
              setSwipeLabelSegment($0)
            }),
          .init(
            icon: UIImage(systemName: "space"),
            text: "空格键文字",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationAction: { [unowned self] in
              navigateToSpaceSettings?()
            }),
          .init(
            icon: UIImage(systemName: "paintpalette"),
            text: "键盘配色",
            accessoryType: .disclosureIndicator,
            type: .navigation,
            navigationLinkLabel: { [unowned self] in enableColorSchema ? "启用" : "禁用" },
            navigationAction: { [unowned self] in
              navigateToSettingsSubView?(.colorSchema)
            }),
        ]),
    ]
  }

  /// 键盘配色是否启用 (布局和显示页的数值展示; 配色页本身在 .colorSchema)。
  var enableColorSchema: Bool {
    HamsterAppDependencyContainer.shared.configuration.keyboard?.enableColorSchema ?? false
  }

  /// 划动文本三段选择与原 4 个开关的映射:
  /// 0 关闭 = disableSwipeLabel; 1 上下 = swipeLabelUpAndDownLayout;
  /// 2 左右 = 两者都关 (上划位置左右由 upSwipeOnLeft 旧值决定, 不再单独暴露)。
  /// 不规则上下布局恒关 (语义无人懂, 已删)。
  var swipeLabelSegmentIndex: Int {
    if disableSwipeLabel { return 0 }
    return swipeLabelUpAndDownLayout ? 1 : 2
  }

  func setSwipeLabelSegment(_ index: Int) {
    swipeLabelUpAndDownIrregularLayout = false
    switch index {
    case 0:
      disableSwipeLabel = true
    case 1:
      disableSwipeLabel = false
      swipeLabelUpAndDownLayout = true
    default:
      disableSwipeLabel = false
      swipeLabelUpAndDownLayout = false
    }
  }

  /// 数字九宫格设置页 (高级 RIME 行 + 符号列表重置)。
  /// 启用开关只在打字与拼音页「数字 9 键」一行, 这里不重复。
  var numberNineGridSettings: [SettingSectionModel] {
    [
      .init(
        title: "高级",
        footer: "由 RIME 处理时, 数字/符号先交给输入方案再上屏; 一般保持关闭, 符号直接上屏。",
        items: [
          .init(
            text: "数字键由 RIME 处理",
            type: .toggle,
            toggleValue: { [unowned self] in numberKeyProcessByRimeOnNineGridOfNumericKeyboard },
            toggleHandled: { [unowned self] in
              numberKeyProcessByRimeOnNineGridOfNumericKeyboard = $0
            }),
          .init(
            text: "左侧符号列表由 RIME 处理",
            type: .toggle,
            toggleValue: { [unowned self] in leftSymbolProcessByRimeOnNineGridOfNumericKeyboard },
            toggleHandled: { [unowned self] in
              leftSymbolProcessByRimeOnNineGridOfNumericKeyboard = $0
            }),
          .init(
            text: "右侧符号由 RIME 处理",
            type: .toggle,
            toggleValue: { [unowned self] in rightSymbolProcessByRimeOnNineGridOfNumericKeyboard },
            toggleHandled: { [unowned self] in
              rightSymbolProcessByRimeOnNineGridOfNumericKeyboard = $0
            }),
        ]),
      .init(
        items: [
          .init(
            text: "符号列表 - 恢复默认值",
            textTintColor: .systemRed,
            type: .button,
            buttonAction: { [unowned self] in
              Task {
                guard let defaultConfiguration = HamsterAppDependencyContainer.shared.defaultConfiguration else {
                  throw "获取系统默认配置失败"
                }
                if let defaultSymbolsOfGridOfNumericKeyboard = defaultConfiguration.keyboard?.symbolsOfGridOfNumericKeyboard {
                  self.symbolsOfGridOfNumericKeyboard = defaultSymbolsOfGridOfNumericKeyboard
                  resetSignSubject.send(true)
                  await ProgressHUD.success("重置成功")
                }
              }
            }),
        ]),
    ]
  }

  var symbolKeyboardSettings: [SettingSectionModel] {
    [
      .init(
        footer: "分类符号键盘是符号键打开的整页符号键盘; 键盘上的符号入口键位在 26 键设置里。",
        items: [
          .init(
            text: "启用分类符号键盘",
            type: .toggle,
            toggleValue: { [unowned self] in enableSymbolKeyboard },
            toggleHandled: { [unowned self] in
              enableSymbolKeyboard = $0
            }),
        ]),
      .init(
        items: [
          .init(
            text: "常用符号 - 恢复默认值",
            textTintColor: .systemRed,
            type: .button,
            buttonAction: {
              MostRecentSymbolProvider().reset()
              await ProgressHUD.success("重置成功", interaction: false, delay: 1.5)
            }),
        ]),
    ]
  }

  /// 空格键文字页 (从布局和显示进入): 长显与加载文字折叠成一组,
  /// 加载文字的子项随开关显隐。移光标灵敏度已去打字与拼音枢纽页。
  var spaceSettings: [SettingSectionModel] {
    var items: [SettingItemModel] = [
      .init(
        icon: UIImage(systemName: "square.and.pencil"),
        placeholder: "长显文字 (空格键上常显)",
        type: .textField,
        textValue: { [unowned self] in labelTextForSpaceButton },
        textHandled: { [unowned self] in
          labelTextForSpaceButton = $0
        }),
      .init(
        text: "长显显示输入方案名",
        type: .toggle,
        toggleValue: { [unowned self] in showCurrentInputSchemaNameForSpaceButton },
        toggleHandled: { [unowned self] in
          showCurrentInputSchemaNameForSpaceButton = $0
        }),
      .init(
        text: "启用加载文字",
        type: .toggle,
        toggleValue: { [unowned self] in enableLoadingTextForSpaceButton },
        toggleHandled: { [unowned self] in
          enableLoadingTextForSpaceButton = $0
          reloadSettingsListSubject.send(true)
        }),
    ]
    if enableLoadingTextForSpaceButton {
      items.append(contentsOf: [
        .init(
          icon: UIImage(systemName: "square.and.pencil"),
          placeholder: "加载文字 (键盘启动瞬间显示)",
          type: .textField,
          textValue: { [unowned self] in loadingTextForSpaceButton },
          textHandled: { [unowned self] in
            loadingTextForSpaceButton = $0
          }),
        .init(
          text: "加载文字显示输入方案名",
          type: .toggle,
          toggleValue: { [unowned self] in showCurrentInputSchemaNameOnLoadingTextForSpaceButton },
          toggleHandled: { [unowned self] in
            showCurrentInputSchemaNameOnLoadingTextForSpaceButton = $0
          }),
      ])
    }
    return [
      .init(
        title: "空格键文字",
        footer: "显示输入方案名开启时, 方案名会覆盖手写文字。长显/加载文字仅对内置键盘有效, 自定义键盘在配置文件中设置。",
        items: items),
    ]
  }

  // MARK: - Initialization

  public init() {}

  public func hash(into hasher: inout Hasher) {
    hasher.combine(id)
  }

  public static func == (lhs: KeyboardSettingsViewModel, rhs: KeyboardSettingsViewModel) -> Bool {
    lhs.id == rhs.id
  }
}

// MARK: - target-action

extension KeyboardSettingsViewModel {
  @objc func numberNineGridSegmentedControlChange(_ sender: QiziSegmentedControl) {
    if sender.selectedIndex == 0 {
      numberNineGridSubviewSwitchSubject.send(.settings)
      return
    }
    numberNineGridSubviewSwitchSubject.send(.symbols)
  }

  @objc func changeTableEditModel() {
    symbolTableIsEditing.toggle()
  }

  @objc func changeSymbolsOfChineseNineGridEditorState() {
    symbolsOfChineseNineGridIsEditing.toggle()
  }

  @objc func symbolsSegmentedControlChange(_ sender: QiziSegmentedControl) {
    symbolSettingsSubviewSwitchSubject.send(sender.selectedIndex)
  }

  @objc func chineseLayoutSegmentChangeAction(_ sender: QiziSegmentedControl) {
    switch sender.selectedIndex {
    case 0:
      segmentActionSubject.send(.chineseLayoutSettings)
    case 1:
      segmentActionSubject.send(.chineseLayoutSwipeSettings)
    default:
      return
    }
  }

  /// 导入自定义键盘布局
  @objc func importCustomizeKeyboardLayout() {
    openDocumentPickerSubject.send(true)
  }

  /// 导出自定义键盘布局
  @objc func exportCustomizeKeyboardLayout() {}
}

// MARK: - KeyboardLayout 键盘布局相关

extension KeyboardSettingsViewModel {
  public struct KeyboardLayoutItem: Hashable {
    let id = UUID()
    public var keyboardType: KeyboardType
    public var checkState: Bool
    private let viewModel: KeyboardSettingsViewModel

    init(keyboardType: KeyboardType, checkState: Bool, viewModel: KeyboardSettingsViewModel) {
      self.keyboardType = keyboardType
      self.checkState = checkState
      self.viewModel = viewModel
    }

    public func setChecked() {
      viewModel.useKeyboardType = keyboardType
      viewModel.reloadRootViewSubject.send(true)
    }

    public func settings() {
      viewModel.settingsKeyboardType = keyboardType
      viewModel.useKeyboardTypeSubject.send(keyboardType)
    }

    public static func == (lhs: KeyboardSettingsViewModel.KeyboardLayoutItem, rhs: KeyboardSettingsViewModel.KeyboardLayoutItem) -> Bool {
      lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(id)
    }
  }

  /// 键盘布局总列表 DataSource
  func initKeyboardLayoutDataSource() -> NSDiffableDataSourceSnapshot<Int, KeyboardSettingsViewModel.KeyboardLayoutItem> {
    var snapshot = NSDiffableDataSourceSnapshot<Int, KeyboardSettingsViewModel.KeyboardLayoutItem>()
    snapshot.appendSections([0])

    // 勾选态显示实际生效的布局: 键盘内菜单切过时以 UserDefaults 为准。
    let effectiveType: KeyboardType?
    if let isNineGrid = UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid {
      effectiveType = isNineGrid ? .chineseNineGrid : .chinese(.lowercased)
    } else {
      effectiveType = useKeyboardType
    }
    let item = keyboardLayoutList.map {
      KeyboardSettingsViewModel.KeyboardLayoutItem(keyboardType: $0, checkState: $0 == effectiveType, viewModel: self)
    }
    snapshot.appendItems(item, toSection: 0)
    return snapshot
  }

  /// 自定义键盘列表 DataSource
//  func initCustomizerKeyboardLayoutDataSource() -> NSDiffableDataSourceSnapshot<Int, KeyboardType> {
//    var snapshot = NSDiffableDataSourceSnapshot<Int, KeyboardType>()
//    snapshot.appendSections([0])
//    snapshot.appendItems(customizeKeyboardLayoutList, toSection: 0)
//    return snapshot
//  }

  /// 中文26键盘布局 DataSource
  func initChineseStanderSystemKeyboardDataSource() -> NSDiffableDataSourceSnapshot<SettingSectionModel, SettingItemModel> {
    var snapshot = NSDiffableDataSourceSnapshot<SettingSectionModel, SettingItemModel>()
    snapshot.appendSections(chineseStanderSystemKeyboardSettingsItems)
    chineseStanderSystemKeyboardSettingsItems.forEach { item in
      snapshot.appendItems(item.items, toSection: item)
    }
    return snapshot
  }

  /// 中文26键盘划动 DataSource
  func initChineseStanderSystemKeyboardSwipeDataSource() -> NSDiffableDataSourceSnapshot<Int, Key> {
    var snapshot = NSDiffableDataSourceSnapshot<Int, Key>()
    snapshot.appendSections([0])
    snapshot.appendItems(chineseStanderSystemKeyboardSwipeList, toSection: 0)
    return snapshot
  }

  /// 导入自定义键盘布局
  public func importCustomizeKeyboardLayout(fileURL: URL) async {
    Logger.statistics.debug("importCustomizeKeyboardLayout fileName: \(fileURL.path)")
    await ProgressHUD.animate("导入中……", interaction: false)
    // 检测是否为iCloudURL, 需要特殊处理
    var needAccessingSecurity = false
    if fileURL.path.contains("com~apple~CloudDocs") || fileURL.path.contains("iCloud~dev~fuxiao~app~hamsterapp") {
      needAccessingSecurity = true
      // iCloud中的URL须添加安全访问资源语句，否则会异常：Operation not permitted
      // startAccessingSecurityScopedResource与stopAccessingSecurityScopedResource必须成对出现
      if !fileURL.startAccessingSecurityScopedResource() {
        await ProgressHUD.failed("导入文件读取受限，无法加载文件", interaction: false, delay: 1.5)
        return
      }
    }

    // 加载自定义键盘配置文件
    do {
      let keyboards = try HamsterConfigurationRepositories.shared.loadCustomizerKeyboardLayoutYAML(fileURL)

      // 停止读取url文件
      if needAccessingSecurity { fileURL.stopAccessingSecurityScopedResource() }

      // 内置键盘
      // 注意：.filter 会过滤掉与导入键盘名称相同的键盘
      let originalKeyboards = (HamsterAppDependencyContainer.shared.configuration.keyboards ?? [])
        .filter {
          for importKeyboard in keyboards.keyboards {
            if importKeyboard.type == $0.type {
              return false
            }
          }
          return true
        }

      HamsterAppDependencyContainer.shared.configuration.keyboards = originalKeyboards + keyboards.keyboards
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboards = originalKeyboards + keyboards.keyboards

      await ProgressHUD.success("导入成功", interaction: false, delay: 1.5)
      reloadRootViewSubject.send(true)
    } catch {
      Logger.statistics.error("importCustomizeKeyboardLayout error: \(error)")
      await ProgressHUD.failed("自定义键盘配置文件加载失败", interaction: false, delay: 1.5)
      return
    }
  }

  /// 删除自定义键盘布局
  func deleteCustomizeKeyboardLayout(_ keyboardType: KeyboardType) {
    var keyboards = HamsterAppDependencyContainer.shared.configuration.keyboards ?? []
    if let index = keyboards.firstIndex(where: { $0.type == keyboardType }) {
      keyboards.remove(at: index)
      HamsterAppDependencyContainer.shared.configuration.keyboards = keyboards
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboards = keyboards
      ProgressHUD.success("删除成功", interaction: false, delay: 1.5)
      reloadRootViewSubject.send(true)
    } else {
      ProgressHUD.failed("未找到此键盘", interaction: false, delay: 1.5)
    }
  }
}

// MARK: - Swipe Settings

extension KeyboardSettingsViewModel {
  /// App中可以用来下拉选择的 KeyboardAction
  /// 注意：需要与 Customize/Yaml/Models.swift 中扩展的 String 方法内 var keyboardAction: KeyboardAction 的选项对应, 否则无法序列化
  public enum KeyboardActionOption: CaseIterable, Comparable {
    case character
    case symbol
    case shortCommand
    case keyboardType

    var option: String {
      switch self {
      case .character: "字符"
      case .symbol: "符号"
      case .shortCommand: "快捷指令"
      case .keyboardType: "切换键盘"
      }
    }
  }

  /// App中可以用来下拉选择的 KeyboardAction
  /// 注意：需要与 Customize/Yaml/Models.swift 中扩展的 String 方法内  var keyboardType: KeyboardType 的选项对应, 否则无法序列化
  public enum KeyboardTypeOption: CaseIterable {
    case alphabetic
    case chinese
    case classifySymbolic
    case chineseNineGrid
    case numericNineGrid
    case custom
//    case emojis

    var option: String {
      switch self {
      case .alphabetic: "英文键盘"
      case .chinese: "中文26键键盘"
      case .classifySymbolic: "分类符号键盘"
      case .chineseNineGrid: "中文九宫格键盘"
      case .numericNineGrid: "数字九宫格键盘"
      case .custom: "自定义键盘"
//      case .emojis: "Emojis键盘"
      }
    }

    var keyboardType: KeyboardType? {
      switch self {
      case .alphabetic: return .alphabetic(.lowercased)
      case .chinese: return .chinese(.lowercased)
      case .classifySymbolic: return .classifySymbolic
      case .chineseNineGrid: return .chineseNumeric
      case .numericNineGrid: return .numericNineGrid
//      case .emojis: return .emojis
      default:
        return nil
      }
    }
  }

  /// 获取新增 Swipe 设置项
  func addKeySwipeSettingItems(
    _ key: Key,
    keySwipe: KeySwipe,
    setDirection: @escaping (KeySwipe.Direction) -> Void,
    setActionOption: @escaping (KeyboardActionOption) -> Void,
    setLabelText: @escaping (String) -> Void,
    setShowLabel: @escaping (Bool) -> Void,
    setProcessByRIME: @escaping (Bool) -> Void,
    saveHandle: @escaping () -> Void) -> [SettingSectionModel]
  {
    let swipeSettingItems = [
      SettingSectionModel(
        items: [
          .init(
            text: "按键操作",
            type: .textField,
            textValue: { key.action.yamlString },
            textFieldShouldBeginEditing: false)
        ]),
      SettingSectionModel(items: [
        .init(
          text: "划动方向",
          type: .pullDown,
          textValue: { keySwipe.direction.labelText },
          pullDownMenuActionsBuilder: {
            KeySwipe.Direction.allCases
              .map { direction in
                UIAction(title: direction.labelText) { _ in
                  if let _ = key.swipe.first(where: { swipe in swipe.direction == direction }) {
                    ProgressHUD.failed("划动方向:\(direction.labelText) 配置已存在")
                    return
                  }
                  setDirection(direction)
                }
              }
          }),
        .init(
          text: "划动操作",
          type: .pullDown,
          textValue: { keySwipe.action.yamlString },
          pullDownMenuActionsBuilder: {
            KeyboardActionOption.allCases
              .map { action in
                UIAction(title: action.option) { _ in
                  setActionOption(action)
                }
              }
          }),
        .init(
          text: "是否经过 RIME 处理",
          type: .toggle,
          toggleValue: { keySwipe.processByRIME },
          toggleHandled: { display in
            setProcessByRIME(display)
          }),
        .init(
          text: "键盘显示文本",
          placeholder: "显示文本",
          type: .textField,
          textValue: { keySwipe.label.text },
          textHandled: { labelText in
            setLabelText(labelText)
          }),
        .init(
          text: "是否显示文本",
          type: .toggle,
          toggleValue: { keySwipe.display },
          toggleHandled: { display in
            setShowLabel(display)
          }),
        .init(
          text: "保存",
          type: .button,
          buttonAction: {
            saveHandle()
          })
      ])
    ]

    return swipeSettingItems
  }

  /// 将 key 变为设置属性, 方便 Tabel 展示
  func getSettingsItems(_ key: Key, keyboardType: KeyboardType) -> [SettingSectionModel] {
    var swipeSettingsItem: [SettingSectionModel] = [
      .init(
        items: [
          .init(
            text: "按键操作",
            type: .textField,
            textValue: { key.action.yamlString },
            textFieldShouldBeginEditing: false)

        ])
    ]

    for swipe in key.swipe.sorted(by: { $0.direction > $1.direction }) {
      swipeSettingsItem.append(SettingSectionModel(
        items: [
          .init(
            text: "划动方向",
            type: .pullDown,
            textValue: { swipe.direction.labelText },
            pullDownMenuActionsBuilder: {
              let setupDirection = { [unowned self] (direction: KeySwipe.Direction) in
                var key = key
                var swipe = swipe
                // 删除原先的滑动方向配置
                key.swipe.removeAll(where: { $0.direction == swipe.direction })
                guard !key.swipe.contains(where: { $0.direction == direction }) else {
                  ProgressHUD.failed("划动方向：\(direction.labelText) 已存在。")
                  return
                }
                swipe.direction = direction
                key.swipe.append(swipe)
                key.swipe.sort(by: { $0.direction > $1.direction })
                self.saveKeySwipe(key, keyboardType: keyboardType)
                // 添加刷新表格操作
                self.reloadKeySwipeSettingViewSubject.send((key, keyboardType))
              }

              return KeySwipe.Direction.allCases
                .map { direction in
                  UIAction(title: direction.labelText) { _ in
                    setupDirection(direction)
                  }
                }
            }),
          .init(
            text: "划动操作",
            type: .pullDown,
            textValue: { swipe.action.yamlString },
            pullDownMenuActionsBuilder: {
              let setupAction = { [unowned self] (option: KeyboardActionOption) in
                // 通知划动设置 controller 弹出设置对话框
                self.alertSwipeSettingSubject.send((option, swipe, key, keyboardType))
              }

              return KeyboardActionOption.allCases
                .map { action in
                  UIAction(title: action.option) { _ in
                    setupAction(action)
                  }
                }
            }),
          .init(
            text: "是否经过 RIME 处理",
            type: .toggle,
            toggleValue: { swipe.processByRIME },
            toggleHandled: { [unowned self] value in
              var key = key
              var swipe = swipe
              swipe.processByRIME = value
              key.swipe.removeAll(where: { $0.direction == swipe.direction })
              key.swipe.append(swipe)
              self.saveKeySwipe(key, keyboardType: keyboardType)
              // 添加刷新表格操作
              self.reloadKeySwipeSettingViewSubject.send((key, keyboardType))
            }),
          .init(
            text: "键盘显示文本",
            placeholder: "显示文本",
            type: .textField,
            textValue: { swipe.label.text },
            textHandled: { [unowned self] labelText in
              var key = key
              var swipe = swipe
              swipe.label = KeyLabel(loadingText: "", text: labelText)
              key.swipe.removeAll(where: { $0.direction == swipe.direction })
              key.swipe.append(swipe)
              self.saveKeySwipe(key, keyboardType: keyboardType)
              // 添加刷新表格操作
              self.reloadKeySwipeSettingViewSubject.send((key, keyboardType))

            }),
          .init(
            text: "是否显示文本",
            type: .toggle,
            toggleValue: { swipe.display },
            toggleHandled: { [unowned self] display in
              var key = key
              var swipe = swipe
              swipe.display = display
              key.swipe.removeAll(where: { $0.direction == swipe.direction })
              key.swipe.append(swipe)
              self.saveKeySwipe(key, keyboardType: keyboardType)
              // 添加刷新表格操作
              self.reloadKeySwipeSettingViewSubject.send((key, keyboardType))
            }),
          .init(
            text: "删除",
            textTintColor: .systemRed,
            type: .button,
            buttonAction: { [unowned self] in
              alertSwipeSettingDeleteConfirmSubject.send {
                var key = key
                key.swipe.removeAll(where: { $0.direction == swipe.direction })
                self.saveKeySwipe(key, keyboardType: keyboardType)
                self.reloadKeySwipeSettingViewSubject.send((key, keyboardType))
              }
            })
        ]
      ))
    }

    return swipeSettingsItem
  }

  func saveKeySwipe(_ key: Key, keyboardType: KeyboardType) {
    if var keyboardSwipe = HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe,
       var keyboard = keyboardSwipe.first(where: { $0.keyboardType == keyboardType })
    {
      if let keyIndex = keyboard.keys?.firstIndex(where: { $0.action == key.action }) {
        keyboard.keys?[keyIndex] = key
      } else {
        keyboard.keys?.append(key)
      }

      keyboardSwipe.removeAll(where: { $0.keyboardType == keyboardType })
      keyboardSwipe.append(keyboard)
      HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe = keyboardSwipe
      HamsterAppDependencyContainer.shared.applicationConfiguration.swipe?.keyboardSwipe = keyboardSwipe
    }
  }

  func deleteKeySwipe(_ key: Key, swipe: KeySwipe, keyboardType: KeyboardType) {
    if var keyboardSwipe = HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe,
       var keyboard = keyboardSwipe.first(where: { $0.keyboardType == keyboardType })
    {
      if let keyIndex = keyboard.keys?.firstIndex(where: { $0.action == key.action }) {
        keyboard.keys?[keyIndex] = key
      } else {
        keyboard.keys?.append(key)
      }

      keyboardSwipe.removeAll(where: { $0.keyboardType == keyboardType })
      keyboardSwipe.append(keyboard)
      HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe = keyboardSwipe
      HamsterAppDependencyContainer.shared.applicationConfiguration.swipe?.keyboardSwipe = keyboardSwipe
    }
  }

  /// 判断划动的 Key 是否存在
  func swipeKeyExists(_ key: Key, keyboardType: KeyboardType) -> Bool {
    if let keyboardSwipe = HamsterAppDependencyContainer.shared.configuration.swipe?.keyboardSwipe,
       let keyboard = keyboardSwipe.first(where: { $0.keyboardType == keyboardType })
    {
      return keyboard.keys?.contains(where: { $0.action == key.action }) ?? false
    }
    return false
  }
}

// MARK: - Constants

public extension KeyboardSettingsViewModel {
  static let symbolKeyboardRemark = "启用后，常规符号键盘将被替换为符号键盘。常规符号键盘布局类似系统自带键盘符号布局。"
  static let enableKeyboardAutomaticallyLowercaseRemark = "关闭后，Shift状态随当前输入状态变化。注意: 双击Shift会保持锁定"
}

extension KeyboardType {
  var label: String {
    switch self {
    case .chinese: return "中文26键"
    case .chineseNineGrid: return "中文9键"
    case .custom(let name, _): return name.isEmpty ? "自定义键盘" : "自定义-\(name)"
    case .numericNineGrid: return "数字九宫格"
    default: return ""
    }
  }

  var yamlString: String {
    switch self {
    case .chinese: return "chinese"
    case .chineseNineGrid: return "chineseNineGrid"
    case .custom(let name, _): return "custom(\(name))"
    default: return ""
    }
  }
}
