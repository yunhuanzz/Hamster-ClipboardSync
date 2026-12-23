//
//  PreferencesViewModel.swift
//  Hamster
//
//  「偏好设置」页 (build-100 反馈 PART B): 原「布局和显示」只留
//  候选字号, 原「按键效果」并入这里, 再加键盘高度与键盘配色。
//  配置单一数据源 = HamsterConfiguration (configuration +
//  applicationConfiguration 双层同写, 与全设置页同一模式;
//  configuration 的 didSet 落 UserDefaults + App Group plist,
//  键盘进程读 plist)。新键由键盘侧加在 KeyboardConfiguration:
//  keyboardHeightScale / candidateFontSize / qiziColorTheme,
//  本页只读写, 不另存一份。
//

import Foundation
import HamsterKeyboardKit
import HamsterKit
import UIKit

/// 键盘配色主题: rawValue 即写入 qiziColorTheme 的值, 与键盘侧
/// QiziTheme.themeAccent 的规范取值一致。主题只定义强调色:
/// 首选候选字色 + 发送键底色, 浅/深各一档 (色值在 QiziTheme,
/// 本页预览直接读它, 不复制色值免得两边漂移)。
public enum QiziColorTheme: String, CaseIterable {
  case `default`
  case green
  case blue
  case orange
  case purple
  case pink
  case teal

  public var displayName: String {
    switch self {
    case .default: return "冷灰"
    case .green: return "青绿"
    case .blue: return "靛蓝"
    case .orange: return "赭橙"
    case .purple: return "紫棠"
    case .pink: return "粉红"
    case .teal: return "青碧"
    }
  }

  /// 候选字色 / 发送键底色 (同一强调色)。默认主题回落墨色/黑白反转。
  public func accentColor(dark: Bool) -> UIColor {
    if let accent = QiziTheme.themeAccent(rawValue, dark: dark) {
      return accent
    }
    return QiziTheme.sendKey(dark: dark)
  }

  /// 发送键文字色: 主题浅色档白字、深色档深墨字; 默认同键盘现行规则。
  public func sendKeyTextColor(dark: Bool) -> UIColor {
    if QiziTheme.themeAccent(rawValue, dark: dark) != nil {
      return QiziTheme.themeSendKeyText(dark: dark)
    }
    return QiziTheme.sendKeyText(dark: dark)
  }
}

public class PreferencesViewModel {
  init() {}

  private var container: HamsterAppDependencyContainer { .shared }

  // MARK: - 键盘高度 (keyboard.keyboardHeightScale, nil = 1.0)

  /// 滑块量程与键盘侧钳制一致: 0.85~1.20, 步进 0.05。
  public static let keyboardHeightScaleRange: ClosedRange<Double> = 0.85...1.20

  public var keyboardHeightScale: Double {
    get {
      let scale = container.configuration.keyboard?.keyboardHeightScale ?? 1.0
      return min(max(scale, Self.keyboardHeightScaleRange.lowerBound),
                 Self.keyboardHeightScaleRange.upperBound)
    }
    set {
      let scale = min(max(newValue, Self.keyboardHeightScaleRange.lowerBound),
                      Self.keyboardHeightScaleRange.upperBound)
      container.configuration.keyboard?.keyboardHeightScale = scale
      container.applicationConfiguration.keyboard?.keyboardHeightScale = scale
    }
  }

  // MARK: - 候选词字体大小 (keyboard.candidateFontSize, nil = 20)

  /// 小到大 16~24, 默认 20 居中。旧 toolbar.candidateWordFontSize
  /// 同步同写: 键盘优先读新键, 旧键保留给未升级的读取方,
  /// 两处永远同值, 不是两个数据源。
  public static let candidateFontSizeRange: ClosedRange<Double> = 16...24
  public static let defaultCandidateFontSize: Double = 20

  public var candidateFontSize: Double {
    get {
      if let size = container.configuration.keyboard?.candidateFontSize {
        return min(max(size, Self.candidateFontSizeRange.lowerBound),
                   Self.candidateFontSizeRange.upperBound)
      }
      if let legacy = container.configuration.toolbar?.candidateWordFontSize {
        return min(max(Double(legacy), Self.candidateFontSizeRange.lowerBound),
                   Self.candidateFontSizeRange.upperBound)
      }
      return Self.defaultCandidateFontSize
    }
    set {
      let size = min(max(newValue, Self.candidateFontSizeRange.lowerBound),
                     Self.candidateFontSizeRange.upperBound)
      container.configuration.keyboard?.candidateFontSize = size
      container.applicationConfiguration.keyboard?.candidateFontSize = size
      container.configuration.toolbar?.candidateWordFontSize = Int(size.rounded())
      container.applicationConfiguration.toolbar?.candidateWordFontSize = Int(size.rounded())
    }
  }

  // MARK: - 按键声音 / 震动 (原按键效果页, 键不变)

  public var enableKeySounds: Bool {
    get { container.configuration.keyboard?.enableKeySounds ?? false }
    set {
      container.configuration.keyboard?.enableKeySounds = newValue
      container.applicationConfiguration.keyboard?.enableKeySounds = newValue
    }
  }

  public var enableHapticFeedback: Bool {
    get { container.configuration.keyboard?.enableHapticFeedback ?? true }
    set {
      container.configuration.keyboard?.enableHapticFeedback = newValue
      container.applicationConfiguration.keyboard?.enableHapticFeedback = newValue
    }
  }

  /// 震动强度 0~4 (HapticIntensity), 默认 1 (轻)。读时也钳制:
  /// 老配置/手改 plist 存了越界值时, 页面与滑块不拿它当下标。
  public var hapticFeedbackIntensity: Int {
    get {
      let stored = container.configuration.keyboard?.hapticFeedbackIntensity ?? 1
      return min(max(stored, 0), HapticIntensity.allCases.count - 1)
    }
    set {
      let intensity = min(max(newValue, 0), HapticIntensity.allCases.count - 1)
      container.configuration.keyboard?.hapticFeedbackIntensity = intensity
      container.applicationConfiguration.keyboard?.hapticFeedbackIntensity = intensity
    }
  }

  public var hapticFeedbackIntensityText: String {
    HapticIntensity(rawValue: hapticFeedbackIntensity)?.text ?? ""
  }

  /// 强度滑块停稳时按新强度震一下预览 (关震动时不震)。
  public func previewHapticFeedback() {
    guard enableHapticFeedback,
          let intensity = HapticIntensity(rawValue: hapticFeedbackIntensity)
    else { return }
    StandardHapticFeedbackEngine.shared.trigger(intensity.hapticFeedback())
  }

  // MARK: - 键盘配色 (keyboard.qiziColorTheme)

  // MARK: - 主题色 / 候选词颜色 (App Group defaults, 键盘现读)

  /// 键盘主题色 hex; 没存过时按旧主题名映射, 都没有是墨青。
  public var themeColorHex: String {
    get {
      if let hex = UserDefaults.hamster.qiziThemeColorHex { return hex }
      switch qiziColorTheme {
      case .green: return "#3F7A5E"
      case .blue: return "#3E5C8A"
      case .orange: return "#B06A3B"
      case .purple: return "#6E5A8E"
      case .pink: return "#B05C7A"
      case .teal: return "#2F7A78"
      case .default: return QiziTheme.defaultThemeHex
      }
    }
    set {
      UserDefaults.hamster.qiziThemeColorHex = newValue
      // 新颜色体系接管后旧主题名清掉, 免得两边打架;
      // 旧配色方案开关一并关 (同 qiziColorTheme setter)。
      if qiziColorTheme != .default { qiziColorTheme = .default }
      if container.configuration.keyboard?.enableColorSchema != false {
        container.configuration.keyboard?.enableColorSchema = false
        container.applicationConfiguration.keyboard?.enableColorSchema = false
      }
    }
  }

  /// 候选词颜色 hex (跟随主题色关时用); 没存过回主题色。
  public var candidateColorHex: String {
    get { UserDefaults.hamster.qiziCandidateColorHex ?? themeColorHex }
    set { UserDefaults.hamster.qiziCandidateColorHex = newValue }
  }

  public var candidateColorFollowsTheme: Bool {
    get { UserDefaults.hamster.qiziCandidateColorFollowsTheme }
    set { UserDefaults.hamster.qiziCandidateColorFollowsTheme = newValue }
  }

  public var qiziColorTheme: QiziColorTheme {
    get {
      let raw = container.configuration.keyboard?.qiziColorTheme
      return QiziColorTheme(rawValue: raw?.lowercased() ?? "") ?? .default
    }
    set {
      container.configuration.keyboard?.qiziColorTheme = newValue.rawValue
      container.applicationConfiguration.keyboard?.qiziColorTheme = newValue.rawValue
      // 旧 colorSchemas 配色开启时键盘优先用它、主题会被盖住;
      // 配色入口已收敛到本页主题, 选主题即关旧配色开关。
      // colorSchemas 本身不删 (老配置数据保留, 只是不再生效)。
      container.configuration.keyboard?.enableColorSchema = false
      container.applicationConfiguration.keyboard?.enableColorSchema = false
    }
  }
}
