//
//  ToolbarSettingsViewController.swift
//  Hamster
//
//  "定制工具栏"页 (偏好设置入口, build-114 反馈):
//  预览 + 菜单开关 + 点按增删/拖手柄排序, 无编辑模式。
//

import HamsterUIKit
import UIKit

public class ToolbarSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }

  override public func loadView() {
    title = "定制工具栏"
    view = ToolbarSettingsRootView(keyboardSettingsViewModel: keyboardSettingsViewModel)
  }
}
