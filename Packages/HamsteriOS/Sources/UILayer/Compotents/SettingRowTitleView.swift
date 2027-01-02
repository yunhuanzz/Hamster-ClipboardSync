//
//  SettingRowTitleView.swift
//  Hamster
//
//  设置行左侧的「图标 + 标题 + 灰色副标题」组合 (GistFlow 式行结构,
//  颜色/字号走 QiziTheme): SettingItemModel.icon / .text /
//  .secondaryText。无图标时不占位, 无副标题时只显示一行标题,
//  旧页面不带这两项的行外观不变。
//

import UIKit

final class SettingRowTitleView: UIView {
  private let iconView: UIImageView = {
    let imageView = UIImageView()
    imageView.contentMode = .scaleAspectFit
    imageView.tintColor = SettingsAppearance.ink
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.setContentHuggingPriority(.required, for: .horizontal)
    imageView.setContentCompressionResistancePriority(.required, for: .horizontal)
    return imageView
  }()

  private let titleLabel: UILabel = {
    let label = UILabel()
    label.font = SettingsAppearance.rowTitleFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink
    label.numberOfLines = 0
    // 标题优先保完整: 右侧数值/控件先让宽 (build-109 反馈:
    // 「清空学习数据」被右侧长文案挤成两行)。
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    return label
  }()

  private let subtitleLabel: UILabel = {
    let label = UILabel()
    label.font = SettingsAppearance.sectionFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink3
    label.numberOfLines = 0
    return label
  }()

  private lazy var textStack: UIStackView = {
    let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    stack.axis = .vertical
    stack.alignment = .leading
    stack.spacing = 2
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  private lazy var rowStack: UIStackView = {
    let stack = UIStackView(arrangedSubviews: [iconView, textStack])
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    addSubview(rowStack)
    NSLayoutConstraint.activate([
      rowStack.topAnchor.constraint(equalTo: topAnchor),
      rowStack.bottomAnchor.constraint(equalTo: bottomAnchor),
      rowStack.leadingAnchor.constraint(equalTo: leadingAnchor),
      rowStack.trailingAnchor.constraint(equalTo: trailingAnchor),
      iconView.widthAnchor.constraint(equalToConstant: 24),
      iconView.heightAnchor.constraint(equalToConstant: 24),
    ])
    setContentHuggingPriority(.defaultLow, for: .horizontal)
    setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// subtitle 传 nil 时只显示标题 (导航行的 secondaryText 是右侧
  /// 数值而非副标题时由调用方决定传不传)。
  func configure(icon: UIImage?, iconTintColor: UIColor? = nil, title: String?, subtitle: String?, titleColor: UIColor? = nil) {
    // 行图标统一光学尺寸/线宽: 各页传进来的 SF 符号默认
    // 大小不一, 在这里归一到 19pt regular 墨色线条,
    // 全设置页同一套 (icons.md › 一套视觉语言)。
    iconView.image = icon?.applyingSymbolConfiguration(
      UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)) ?? icon
    iconView.isHidden = icon == nil
    // 行图标是装饰, 标题已表达含义, 不让 VoiceOver 单独朗读。
    iconView.isAccessibilityElement = false
    iconView.tintColor = iconTintColor ?? SettingsAppearance.ink
    titleLabel.text = title
    titleLabel.textColor = titleColor ?? SettingsAppearance.ink
    subtitleLabel.text = subtitle
    subtitleLabel.isHidden = subtitle?.isEmpty ?? true
  }
}
