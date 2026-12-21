//
//  SettingsHubViewControllers.swift
//  Hamster
//
//  栖字首页卡里的两个枢纽页: 词库与常用语 / 备份与同步。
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

  override public func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // 回页刷新「已学 N 对」: 在键盘里新学的联想对子要立刻算进来,
    // 不能停在上次进页的缓存行数据上。
    (view as? SettingsListRootView)?.reloadSections()
  }
}

/// 备份与同步 (软件备份 / iCloud)。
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
