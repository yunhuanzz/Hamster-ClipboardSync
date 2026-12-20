//
//  SymbolKeyboardSettingViewController.swift
//  Hamster
//
//  分类符号键盘页 (从打字与拼音进入)。
//

import HamsterUIKit
import UIKit

class SymbolKeyboardSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }
}

extension SymbolKeyboardSettingsViewController {
  override func loadView() {
    title = "分类符号键盘"
    view = SettingsListRootView { [unowned self] in
      keyboardSettingsViewModel.symbolKeyboardSettings
    }
  }
}
