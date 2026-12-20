//
//  ToolbarSettingsViewController.swift
//  Hamster
//
//  "定制工具栏"页 (首页卡片落地页): 菜单按钮开关 + 工具镜像。
//  右上角「编辑」进入拖动排序。
//

import HamsterUIKit
import UIKit

public class ToolbarSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private var rootView: ToolbarSettingsRootView?

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }

  override public func loadView() {
    title = "定制工具栏"
    let rootView = ToolbarSettingsRootView(keyboardSettingsViewModel: keyboardSettingsViewModel)
    self.rootView = rootView
    view = rootView
    navigationItem.rightBarButtonItem = editButtonItem
  }

  override public func setEditing(_ editing: Bool, animated: Bool) {
    super.setEditing(editing, animated: animated)
    rootView?.tableView.setEditing(editing, animated: animated)
  }
}
