//
//  OpenSourceTableViewCell.swift
//
//
//  Created by morse on 2023/7/7.
//
import HamsterUIKit
import UIKit

class OpenSourceTableViewCell: NibLessTableViewCell {
  static let identifier = "OpenSourceTableViewCell"

  override public init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    self.openSourceInfo = .init(name: "", projectURL: "")
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    applyQiziSettingsCellStyle()
    accessoryType = .disclosureIndicator
  }

  var openSourceInfo: OpenSourceInfo

  override func updateConfiguration(using state: UICellConfigurationState) {
    super.updateConfiguration(using: state)

    var config = UIListContentConfiguration.subtitleCell()
    config.text = openSourceInfo.name
    config.textProperties.font = SettingsAppearance.rowTitleFont
    config.textProperties.color = SettingsAppearance.ink
    config.secondaryText = openSourceInfo.projectURL
    config.secondaryTextProperties.font = SettingsAppearance.rowSecondaryFont
    config.secondaryTextProperties.color = SettingsAppearance.ink4
    config.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
    contentConfiguration = config
  }
}
