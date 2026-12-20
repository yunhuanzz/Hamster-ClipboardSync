//
//  SettingCellTableViewCell.swift
//  Hamster
//
//  导航/数值行: 左侧图标 + 标题 + 灰色副标题, 右侧数值 + 箭头。
//  .navigation 的数值取 navigationLinkLabel, 副标题取 secondaryText;
//  .settings (关于页版本/许可证) 的 secondaryText 是右侧数值本身,
//  不再重复显示为副标题。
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
    label.translatesAutoresizingMaskIntoConstraints = false
    label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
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

    let isSettingsValueRow = item.type == .settings
    titleView.configure(
      icon: item.icon,
      iconTintColor: item.iconBackgroundColor,
      title: item.text,
      subtitle: isSettingsValueRow ? nil : item.secondaryText,
      titleColor: item.textTintColor)
    valueLabel.text = isSettingsValueRow ? item.secondaryText : item.navigationLinkLabel()
    accessoryType = item.accessoryType
  }
}
