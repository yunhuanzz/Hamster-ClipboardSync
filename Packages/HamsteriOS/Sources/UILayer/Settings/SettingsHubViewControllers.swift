//
//  SettingsHubViewControllers.swift
//  Hamster
//
//  栖字 8 卡里的两个枢纽页: 词库与常用语 / 备份与同步。
//  行数据在 SettingsViewModel, 渲染走通用 SettingsListRootView。
//

import HamsterUIKit
import UIKit

/// 词库与常用语 (我的词组 + 常用语)。
public class PhrasesHubViewController: NibLessViewController {
  private let settingsViewModel: SettingsViewModel

  init(settingsViewModel: SettingsViewModel) {
    self.settingsViewModel = settingsViewModel
    super.init()
  }

  override public func loadView() {
    title = "词库与常用语"
    view = SettingsListRootView(reloadPublisher: settingsViewModel.reloadPhrasesHubPublished) { [unowned self] in
      settingsViewModel.phrasesHubSections
    }
  }
}

/// 备份与同步 (软件备份 / iCloud / Wi-Fi 上传 / 文件管理 / RIME)。
public class BackupHubViewController: NibLessViewController {
  private let settingsViewModel: SettingsViewModel

  init(settingsViewModel: SettingsViewModel) {
    self.settingsViewModel = settingsViewModel
    super.init()
  }

  override public func loadView() {
    title = "备份与同步"
    view = SettingsListRootView { [unowned self] in
      settingsViewModel.backupHubSections
    }
  }
}
