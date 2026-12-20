//
//  SettingsAppearance.swift
//  Hamster
//
//  栖字设置页统一外观: 全部 token 转指 QiziTheme (与键盘同一套语言)。
//  冷灰画布 + 白卡片 (深色 #1C1C21 / #2C2C33), 墨色强调,
//  绿色只表示同步成功/剪贴板同步, 不再作开关/滑块/按钮的通用强调色。
//  行高约 56, 分组标题 13 ink3, 行标题 16 regular, 数值 15 ink4, 无 bold。
//

import HamsterKeyboardKit
import UIKit

/// App 设置页外观 token (QiziTheme 的动态色版本, 跟随系统深浅)。
public enum SettingsAppearance {
  private static func dynamic(_ color: @escaping (Bool) -> UIColor) -> UIColor {
    UIColor { trait in color(trait.userInterfaceStyle == .dark) }
  }

  /// 页面底色 = 键盘画布。
  public static let pageBackgroundColor = dynamic { QiziTheme.canvas(dark: $0) }
  /// 卡片/分组底色 = 键帽色。
  public static let cardBackgroundColor = dynamic { QiziTheme.key(dark: $0) }
  /// 按下/选中底色。
  public static let pressedBackgroundColor = dynamic { QiziTheme.keyPressed(dark: $0) }
  /// 主文字。
  public static let ink = dynamic { QiziTheme.ink(dark: $0) }
  /// 次文字。
  public static let ink2 = dynamic { QiziTheme.ink2(dark: $0) }
  /// 提示文字 (副标题/分组标题)。
  public static let ink3 = dynamic { QiziTheme.ink3(dark: $0) }
  /// 数值/meta 文字。
  public static let ink4 = dynamic { QiziTheme.ink4(dark: $0) }
  /// 强调绿: 仅同步成功/剪贴板同步。
  public static let accent = dynamic { QiziTheme.accent(dark: $0) }
  /// 发丝分隔线。
  public static let hairline = dynamic { QiziTheme.hairline(dark: $0) }
  /// 浅灰胶囊/分段控件轨道。
  public static let capsuleBackgroundColor = dynamic { QiziTheme.capsule(dark: $0) }
  /// 墨底上的反白字 (分段指示块/发送键同款, 深色随墨色翻转)。
  public static let onInkTextColor = dynamic { QiziTheme.sendKeyText(dark: $0) }
  /// 开关开启色: 墨色 (深色用 ink2, 免得近白轨道吞掉白色滑块)。
  public static let switchOnColor = dynamic { $0 ? QiziTheme.ink2(dark: true) : QiziTheme.ink(dark: false) }

  /// Dynamic Type 缩放字体: 保持既定字阶 (16/15/13), 随系统字号缩放
  /// (typography.md › Supporting Dynamic Type)。使用处需同时设
  /// adjustsFontForContentSizeCategory = true 才会随设置变化刷新。
  public static func scaledFont(
    ofSize size: CGFloat,
    weight: UIFont.Weight = .regular,
    textStyle: UIFont.TextStyle = .body
  ) -> UIFont {
    UIFontMetrics(forTextStyle: textStyle)
      .scaledFont(for: .systemFont(ofSize: size, weight: weight))
  }

  /// 行主标题: 16 regular。
  public static var rowTitleFont: UIFont { scaledFont(ofSize: 16) }
  /// 行数值/副标题: 15 regular。
  public static var rowSecondaryFont: UIFont { scaledFont(ofSize: 15, textStyle: .subheadline) }
  /// 分组标题/页脚: 13 regular。
  public static var sectionFont: UIFont { scaledFont(ofSize: 13, textStyle: .footnote) }

  /// 设置列表统一样式: 冷灰底 + 发丝线 + 自动行高 (普通行约 56)。
  public static func apply(to tableView: UITableView) {
    tableView.backgroundColor = pageBackgroundColor
    tableView.separatorStyle = .singleLine
    tableView.separatorColor = hairline
    tableView.separatorInset = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
    tableView.rowHeight = UITableView.automaticDimension
    tableView.estimatedRowHeight = 56
    tableView.sectionHeaderTopPadding = 16
    tableView.tintColor = ink
  }

  /// 分组标题视图: 13 ink3, 与卡片内容左对齐, 底部贴近卡片。
  public static func headerView(title: String) -> UIView {
    sectionLabelView(text: title, topInset: 10, bottomInset: 8)
  }

  /// 分组页脚视图: 13 ink3 说明文字。
  public static func footerView(text: String) -> UIView {
    sectionLabelView(text: text, topInset: 8, bottomInset: 6)
  }

  private static func sectionLabelView(text: String, topInset: CGFloat, bottomInset: CGFloat) -> UIView {
    let container = UIView()
    let label = UILabel()
    label.text = text
    label.font = sectionFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = ink3
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(label)
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: container.topAnchor, constant: topInset),
      label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -bottomInset),
      label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
      label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
    ])
    return container
  }
}

public extension UITableViewCell {
  /// 设置行卡片样式: 白卡底 (深色 #2C2C33) + 按下态 + 最小行高 56。
  func applyQiziSettingsCellStyle() {
    backgroundColor = SettingsAppearance.cardBackgroundColor
    tintColor = SettingsAppearance.ink
    if selectedBackgroundView == nil {
      let selected = UIView()
      selected.backgroundColor = SettingsAppearance.pressedBackgroundColor
      selectedBackgroundView = selected
    }
    // 只加一次: contentView 已有同类约束时跳过 (cell 复用/重复调用)。
    let alreadyInstalled = contentView.constraints.contains {
      $0.firstAttribute == .height && $0.relation == .greaterThanOrEqual && $0.constant == 56
    }
    if !alreadyInstalled {
      contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
    }
  }
}
