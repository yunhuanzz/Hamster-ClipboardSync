//
//  FinderViewCell.swift
//
//
//  Created by morse on 2023/7/7.
//

import HamsterKit
import HamsterUIKit
import UIKit

private extension UIConfigurationStateCustomKey {
  static let fileInfo = UIConfigurationStateCustomKey("com.ihsiao.apps.hamster.keyboard.settings.FileInfo")
}

private extension UICellConfigurationState {
  var fileInfo: FileInfo? {
    set { self[.fileInfo] = newValue }
    get { return self[.fileInfo] as? FileInfo }
  }
}

class FinderViewCell: NibLessTableViewCell {
  static let identifier = "FinderViewCell"

  private var fileInfo: FileInfo?

  override var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.fileInfo = self.fileInfo
    return state
  }

  override init(style: UITableViewCell.CellStyle = .default, reuseIdentifier: String? = FinderViewCell.identifier) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    applyQiziSettingsCellStyle()
  }

  func updateWithFileInfo(_ fileInfo: FileInfo) {
    guard self.fileInfo != fileInfo else { return }
    self.fileInfo = fileInfo
    setNeedsUpdateConfiguration()
  }

  override func updateConfiguration(using state: UICellConfigurationState) {
    var cellConfig = UIListContentConfiguration.subtitleCell()
    cellConfig.text = state.fileInfo?.url.lastPathComponent
    cellConfig.textProperties.font = SettingsAppearance.rowTitleFont
    cellConfig.textProperties.color = SettingsAppearance.ink
    cellConfig.secondaryTextProperties.font = SettingsAppearance.rowSecondaryFont
    cellConfig.secondaryTextProperties.color = SettingsAppearance.ink4
    cellConfig.imageProperties.tintColor = SettingsAppearance.ink3
    cellConfig.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)

    if let type = state.fileInfo?.fileResourceType {
      switch type {
      case .directory:
        cellConfig.image = UIImage(systemName: "folder")?
          .withConfiguration(UIImage.SymbolConfiguration(scale: .large))
      case .regular:
        cellConfig.image = UIImage(systemName: "doc")?
          .withConfiguration(UIImage.SymbolConfiguration(scale: .large))
      default:
        break
      }
    }

    if let modifiedDate = state.fileInfo?.fileModifiedDate {
      cellConfig.secondaryText = DateFormatter.longTimeFormatStyle.string(from: modifiedDate)
    }

    self.contentConfiguration = cellConfig
  }
}
