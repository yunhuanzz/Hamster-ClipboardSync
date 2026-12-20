//
//  LayoutDisplayViewController.swift
//  Hamster
//
//  "布局和显示"页 (首页卡片落地页): 候选栏外观唯一入口 +
//  划动文本 + 空格键文字 + 键盘配色。拼音显示位置在打字与拼音页。
//  行数据在 KeyboardSettingsViewModel.layoutDisplaySettings。
//

import HamsterUIKit
import UIKit

public class LayoutDisplayViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private let spaceSettingsViewController: SpaceSettingsViewController

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel, spaceSettingsViewController: SpaceSettingsViewController) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    self.spaceSettingsViewController = spaceSettingsViewController
    super.init()
  }

  override public func loadView() {
    title = "布局和显示"
    // 空格键文字行跳空格页 (实例归本页持有)。
    keyboardSettingsViewModel.navigateToSpaceSettings = { [weak self] in
      guard let self = self else { return }
      self.navigationController?.pushViewController(self.spaceSettingsViewController, animated: true)
    }
    view = SettingsListRootView(
      reloadPublisher: keyboardSettingsViewModel.reloadSettingsListPublished
    ) { [unowned self] in
      keyboardSettingsViewModel.layoutDisplaySettings
    }
  }
}
