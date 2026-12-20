//
//  PullDownMenuCell.swift
//
//
//  Created by morse on 2023/10/18.
//

import HamsterUIKit
import UIKit

/// 下拉选择按钮
public class PullDownMenuCell: NibLessTableViewCell {
  static let identifier = "PullDownMenuCell"

  var settingItem: SettingItemModel?

  override public var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.settingItemModel = self.settingItem
    return state
  }

  lazy var titleView: SettingRowTitleView = {
    let view = SettingRowTitleView()
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  lazy var valueButton: UIButton = {
    let valueButton = UIButton(type: .custom)
    valueButton.setTitleColor(SettingsAppearance.ink4, for: .normal)
    valueButton.titleLabel?.font = SettingsAppearance.rowSecondaryFont
    valueButton.titleLabel?.adjustsFontForContentSizeCategory = true
    valueButton.contentHorizontalAlignment = .trailing
    valueButton.translatesAutoresizingMaskIntoConstraints = false
    valueButton.tintColor = SettingsAppearance.ink4

    valueButton.configuration = UIButton.Configuration.plain()
    valueButton.configuration?.image = UIImage(systemName: "chevron.down")
    valueButton.configuration?.imagePlacement = .trailing

    valueButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    return valueButton
  }()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)

    // 下拉行点按弹出菜单, 不显示选中高亮。
    selectionStyle = .none
    applyQiziSettingsCellStyle()
    setupContentView()
  }

  func setupContentView() {
    contentView.addSubview(titleView)
    contentView.addSubview(valueButton)

    NSLayoutConstraint.activate([
      titleView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      contentView.bottomAnchor.constraint(equalTo: titleView.bottomAnchor, constant: 12),
      titleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),

      valueButton.topAnchor.constraint(equalToSystemSpacingBelow: contentView.topAnchor, multiplier: 1),
      contentView.bottomAnchor.constraint(equalToSystemSpacingBelow: valueButton.bottomAnchor, multiplier: 1),
      valueButton.leadingAnchor.constraint(greaterThanOrEqualTo: titleView.trailingAnchor, constant: 12),
      contentView.trailingAnchor.constraint(equalTo: valueButton.trailingAnchor, constant: 20),

    ])
  }

  func updateWithSettingItem(_ item: SettingItemModel) {
    self.settingItem = item
    setNeedsUpdateConfiguration()
  }

  override public func updateConfiguration(using state: UICellConfigurationState) {
    if let item = state.settingItemModel {
      titleView.configure(
        icon: item.icon,
        iconTintColor: item.iconBackgroundColor,
        title: item.text,
        subtitle: item.secondaryText)
    }
    valueButton.setTitle(state.settingItemModel?.textValue?(), for: .normal)
    // VoiceOver 把设置名与当前值一起报 (按钮标题只有值)。
    if let item = state.settingItemModel {
      valueButton.accessibilityLabel = item.text
      valueButton.accessibilityValue = item.textValue?()
    }
    if let actions = state.settingItemModel?.pullDownMenuActionsBuilder?() {
      valueButton.menu = UIMenu(title: "", children: actions)
      valueButton.showsMenuAsPrimaryAction = true
    }
  }
}
