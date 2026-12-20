//
//  SpaceSettingsViewController.swift
//  Hamster
//
//  空格键文字页 (从布局和显示进入): 长显/加载文字折叠组。
//

import HamsterUIKit
import UIKit

public class SpaceSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }

  override public func loadView() {
    title = "空格键文字"
    view = SettingsListRootView(
      reloadPublisher: keyboardSettingsViewModel.reloadSettingsListPublished
    ) { [unowned self] in
      keyboardSettingsViewModel.spaceSettings
    }
  }
}
