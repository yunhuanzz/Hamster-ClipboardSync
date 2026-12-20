//
//  ButtonTableViewCell.swift
//  Hamster
//
//  Created by morse on 2023/6/14.
//

import HamsterKit
import HamsterUIKit
import OSLog
import ProgressHUD
import UIKit

public class ButtonTableViewCell: NibLessTableViewCell {
  static let identifier = "ButtonTableCell"

  // MARK: - properties

  override public var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.settingItemModel = self.settingItem
    return state
  }

  lazy var buttonView: UIButton = {
    let button = UIButton(type: .system)
    return button
  }()

  private var settingItem: SettingItemModel

  // MARK: - initialization

  override public init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    self.settingItem = SettingItemModel()

    super.init(style: style, reuseIdentifier: reuseIdentifier)

    applyQiziSettingsCellStyle()
    setupButtonView()
  }

  // MARK: - methods

  override public func prepareForReuse() {
    super.prepareForReuse()

    buttonView.setTitleColor(nil, for: .normal)
  }

  func updateWithSettingItem(_ item: SettingItemModel) {
    guard settingItem != item else { return }
    self.settingItem = item
    setNeedsUpdateConfiguration()
  }

  override public func updateConfiguration(using state: UICellConfigurationState) {
    buttonView.setTitle(state.settingItemModel?.text, for: .normal)
    buttonView.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
    // 操作按钮默认墨色; 带 textTintColor 的 (如红色"恢复默认值") 保持原色。
    if let textTintColor = state.settingItemModel?.textTintColor {
      buttonView.setTitleColor(textTintColor, for: .normal)
    } else {
      buttonView.setTitleColor(SettingsAppearance.ink, for: .normal)
    }
    buttonView.addTarget(self, action: #selector(buttonHandled), for: .touchUpInside)
  }

  func setupButtonView() {
    contentView.addSubview(buttonView)
    buttonView.fillSuperview()
    // 自动行高下按钮自身高度决定行高: 保底 56, 与其它设置行一致。
    buttonView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
//    buttonView.translatesAutoresizingMaskIntoConstraints = false
//    NSLayoutConstraint.activate([
//      buttonView.topAnchor.constraint(equalToSystemSpacingBelow: contentView.topAnchor, multiplier: 1.0),
//      contentView.bottomAnchor.constraint(equalToSystemSpacingBelow: buttonView.bottomAnchor, multiplier: 1.0),
//      buttonView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
//      buttonView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
//    ])
  }

  @objc func buttonHandled() {
    Task {
      do {
        try await settingItem.buttonAction?()
      } catch {
        Logger.statistics.error("\(#file) error: \(error)")
        ProgressHUD.failed("操作异常：\(error.localizedDescription)", delay: 1.5)
      }
    }
  }
}

