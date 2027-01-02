//
//  ToggleTableViewCell.swift
//  Hamster
//
//  开关行: 左侧图标 + 标题 + 灰色副标题, 右侧墨色开关。
//

import HamsterUIKit
import UIKit

class ToggleTableViewCell: NibLessTableViewCell {
  static let identifier = "ToggleTableViewCell"

  override var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.settingItemModel = self.settingItem
    return state
  }

  private lazy var titleView = SettingRowTitleView()

  /// 自绘墨色开关 (QiziToggle, 全设置页统一; 绿色只表示同步成功)。
  lazy var switchView: QiziToggle = {
    let switchView = QiziToggle(frame: .zero)
    switchView.addTarget(self, action: #selector(toggleAction), for: .valueChanged)
    switchView.translatesAutoresizingMaskIntoConstraints = false
    switchView.setContentHuggingPriority(.required, for: .horizontal)
    return switchView
  }()

  public var settingItem: SettingItemModel? = nil

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    // 开关行点按无跳转, 不显示选中高亮。
    selectionStyle = .none
    applyQiziSettingsCellStyle()

    titleView.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(titleView)
    contentView.addSubview(switchView)
    NSLayoutConstraint.activate([
      titleView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      contentView.bottomAnchor.constraint(equalTo: titleView.bottomAnchor, constant: 12),
      titleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),

      switchView.leadingAnchor.constraint(greaterThanOrEqualTo: titleView.trailingAnchor, constant: 12),
      switchView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      contentView.trailingAnchor.constraint(equalTo: switchView.trailingAnchor, constant: 20),
    ])
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    titleView.configure(icon: nil, title: nil, subtitle: nil)
  }

  func updateWithSettingItem(_ item: SettingItemModel) {
    self.settingItem = item
    setNeedsUpdateConfiguration()
  }

  @objc func toggleAction(_ sender: QiziToggle) {
    settingItem?.toggleHandled?(sender.isOn)
  }

  override func updateConfiguration(using state: UICellConfigurationState) {
    super.updateConfiguration(using: state)
    guard let item = state.settingItemModel else { return }
    titleView.configure(
      icon: item.icon,
      iconTintColor: item.iconBackgroundColor,
      title: item.text,
      subtitle: item.secondaryText)
    // VoiceOver: 开关本身要报出它控制的设置名
    // (accessibility.md › Vision; toggles.md › Best practices)。
    switchView.accessibilityLabel = item.text
    if let toggleValue = item.toggleValue {
      switchView.setOn(toggleValue(), animated: false)
    }
  }
}
