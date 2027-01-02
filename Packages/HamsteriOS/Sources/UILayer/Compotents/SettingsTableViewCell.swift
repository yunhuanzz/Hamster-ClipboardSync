//
//  SettingCellTableViewCell.swift
//  Hamster
//
//  导航/数值行: 左侧图标 + 标题 + 灰色副标题, 右侧数值 + 箭头。
//  数值取 navigationLinkLabel, 副标题取 secondaryText; 只有
//  .settings 且没给 navigationLinkLabel 时 (关于页版本/许可证)
//  secondaryText 才兼作右侧数值。build-109 反馈: 清空学习数据
//  两处都给了, 旧逻辑把长副标题塞右侧挤爆标题、已学对数反而不显示。
//

import HamsterUIKit
import UIKit

public class SettingTableViewCell: NibLessTableViewCell {
  static let identifier = "SettingTableViewCell"

  private var setting: SettingItemModel?

  override public var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.settingItemModel = self.setting
    return state
  }

  private lazy var titleView = SettingRowTitleView()

  private lazy var valueLabel: UILabel = {
    let label = UILabel()
    label.font = SettingsAppearance.rowSecondaryFont
    label.textColor = SettingsAppearance.ink4
    label.textAlignment = .right
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    // 数值先让宽、可换行, 不挤标题 (标题侧 resistance required)。
    label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
  }()

  override public init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    applyQiziSettingsCellStyle()

    titleView.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(titleView)
    contentView.addSubview(valueLabel)
    NSLayoutConstraint.activate([
      titleView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      contentView.bottomAnchor.constraint(equalTo: titleView.bottomAnchor, constant: 12),
      titleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),

      valueLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleView.trailingAnchor, constant: 12),
      // 长数值最多占行宽 45%, 超出换行而不是压扁标题。
      valueLabel.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.45),
      valueLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      // 无箭头时贴右边距 20, 有箭头时系统会把 contentView 收窄,
      // 这里的 20 变成与箭头的间距, 与旧 valueCell 观感接近。
      contentView.trailingAnchor.constraint(equalTo: valueLabel.trailingAnchor, constant: 20),
    ])
  }

  func updateWithSettingItem(_ item: SettingItemModel) {
    self.setting = item
    setNeedsUpdateConfiguration()
  }

  override public func prepareForReuse() {
    super.prepareForReuse()
    titleView.configure(icon: nil, title: nil, subtitle: nil)
    valueLabel.text = nil
  }

  override public func updateConfiguration(using state: UICellConfigurationState) {
    super.updateConfiguration(using: state)
    guard let item = state.settingItemModel else { return }

    let navigationValue = item.navigationLinkLabel()
    let secondaryAsValue = item.type == .settings
      && navigationValue.isEmpty
    titleView.configure(
      icon: item.icon,
      iconTintColor: item.iconBackgroundColor,
      title: item.text,
      subtitle: secondaryAsValue ? nil : item.secondaryText,
      titleColor: item.textTintColor)
    valueLabel.text = secondaryAsValue ? item.secondaryText : navigationValue
    accessoryType = item.accessoryType
  }
}
