//
//  SegmentedTableViewCell.swift
//  Hamster
//
//  分段选择行: 左标题 + 右分段控件 (墨底选中段)。
//  用于把一组互斥开关合并成一个三段选择 (如划动文本 关闭/上下/左右),
//  写入的仍是原来的配置键, 由 SettingItemModel.segmentedHandled 负责映射。
//

import HamsterUIKit
import UIKit

class SegmentedTableViewCell: NibLessTableViewCell {
  static let identifier = "SegmentedTableViewCell"

  override var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.settingItemModel = self.settingItem
    return state
  }

  public var settingItem: SettingItemModel? = nil

  private lazy var titleView: SettingRowTitleView = {
    let view = SettingRowTitleView()
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 自绘胶囊分段 (QiziSegmentedControl: 墨色指示块弹簧滑动)。
  private lazy var segmentedControl: QiziSegmentedControl = {
    let control = QiziSegmentedControl()
    control.translatesAutoresizingMaskIntoConstraints = false
    control.addTarget(self, action: #selector(segmentChanged(_:)), for: .valueChanged)
    return control
  }()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none
    applyQiziSettingsCellStyle()
    contentView.addSubview(titleView)
    contentView.addSubview(segmentedControl)
    let proportionalWidth = segmentedControl.widthAnchor
      .constraint(equalTo: contentView.widthAnchor, multiplier: 0.52)
    proportionalWidth.priority = .defaultHigh
    proportionalWidth.isActive = true
    NSLayoutConstraint.activate([
      titleView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      contentView.bottomAnchor.constraint(equalTo: titleView.bottomAnchor, constant: 12),
      titleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
      segmentedControl.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      segmentedControl.leadingAnchor.constraint(greaterThanOrEqualTo: titleView.trailingAnchor, constant: 12),
      contentView.trailingAnchor.constraint(equalTo: segmentedControl.trailingAnchor, constant: 20),
      // 窄屏/大字号时分段先让宽, 不挤标题 (旧固定 196)。
      segmentedControl.widthAnchor.constraint(lessThanOrEqualToConstant: 196),
      segmentedControl.heightAnchor.constraint(equalToConstant: 44),
    ])
  }

  @objc func segmentChanged(_ sender: QiziSegmentedControl) {
    settingItem?.segmentedHandled?(sender.selectedIndex)
  }

  func updateWithSettingItem(_ item: SettingItemModel) {
    self.settingItem = item
    setNeedsUpdateConfiguration()
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    titleView.configure(icon: nil, title: nil, subtitle: nil)
  }

  override func updateConfiguration(using state: UICellConfigurationState) {
    super.updateConfiguration(using: state)
    guard let item = state.settingItemModel else { return }
    titleView.configure(
      icon: item.icon,
      iconTintColor: item.iconBackgroundColor,
      title: item.text,
      subtitle: item.secondaryText)
    segmentedControl.accessibilityLabel = item.text
    // 段标题不变时 setTitles 内部直接返回, 不打断滑动动画。
    segmentedControl.setTitles(item.segmentedTitles)
    if let index = item.segmentedIndex?(), item.segmentedTitles.indices.contains(index),
       index != segmentedControl.selectedIndex {
      segmentedControl.setSelectedIndex(index, animated: false)
    }
  }
}
