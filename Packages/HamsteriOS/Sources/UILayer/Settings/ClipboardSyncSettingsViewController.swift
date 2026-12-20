//
//  ClipboardSyncSettingsViewController.swift
//  Hamster
//
//  "剪贴板与跨设备"页 (首页卡片落地页): 剪贴板同步的全部设置。
//  同步 URL/账号/密码原样保留, 不做数据迁移。
//

import Combine
import HamsterKit
import HamsterUIKit
import UIKit

public class ClipboardSyncSettingsViewController: NibLessViewController {
  private let settingsViewModel: SettingsViewModel

  init(settingsViewModel: SettingsViewModel) {
    self.settingsViewModel = settingsViewModel
    super.init()
  }

  override public func loadView() {
    title = "剪贴板与跨设备"
    // 同步完成后刷新"上次同步"状态行。
    let reloadPublisher = NotificationCenter.default
      .publisher(for: ClipboardSyncService.didFinishNotification)
      .map { _ in true }
      .eraseToAnyPublisher()
    view = SettingsListRootView(reloadPublisher: reloadPublisher) { [unowned self] in
      settingsViewModel.clipboardSyncSettings
    }
  }
}
