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

  /// 菜单缓存: 同一行 (item.id 不变) 只构建一次。
  /// pullDownMenuActionsBuilder 可能很贵 (拼音词库行要扫
  /// 词库目录), 而 updateConfiguration 在 cell 复用与
  /// 状态变化时反复触发, 滚动期不能每次都重建菜单。
  /// 选项变化时行数据会重建 (新 id), 缓存自然失效。
  private var menuBuiltForItemID: UUID?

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
    valueButton.titleLabel?.numberOfLines = 2
    valueButton.titleLabel?.lineBreakMode = .byTruncatingTail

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
      valueButton.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.5),
      contentView.trailingAnchor.constraint(equalTo: valueButton.trailingAnchor, constant: 20),

    ])
  }

  func updateWithSettingItem(_ item: SettingItemModel) {
    self.settingItem = item
    setNeedsUpdateConfiguration()
  }

  override public func updateConfiguration(using state: UICellConfigurationState) {
    guard let item = state.settingItemModel else { return }
    titleView.configure(
      icon: item.icon,
      iconTintColor: item.iconBackgroundColor,
      title: item.text,
      subtitle: item.secondaryText)
    // textValue 只求值一次 (词库行求值曾触发全目录扫描)。
    let value = item.textValue?()
    valueButton.setTitle(value, for: .normal)
    // VoiceOver 把设置名与当前值一起报 (按钮标题只有值)。
    valueButton.accessibilityLabel = item.text
    valueButton.accessibilityValue = value
    if menuBuiltForItemID != item.id,
       let actions = item.pullDownMenuActionsBuilder?() {
      menuBuiltForItemID = item.id
      valueButton.menu = UIMenu(title: "", children: actions)
      valueButton.showsMenuAsPrimaryAction = true
    }
  }
}
