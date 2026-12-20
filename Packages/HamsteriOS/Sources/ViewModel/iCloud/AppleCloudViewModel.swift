//
//  File.swift
//
//
//  Created by morse on 2023/7/6.
//

import Foundation
import HamsterKit
import OSLog
import ProgressHUD
import UIKit

public class AppleCloudViewModel: ObservableObject {
  public let settingsViewModel: SettingsViewModel

  public var regexOnCopyFile: String {
    get {
      HamsterAppDependencyContainer.shared.configuration.general?.regexOnCopyFile?.joined(separator: ",") ?? ""
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.general?.regexOnCopyFile = (newValue.split(separator: ",").map { String($0) })
      HamsterAppDependencyContainer.shared.applicationConfiguration.general?.regexOnCopyFile = (newValue.split(separator: ",").map { String($0) })
    }
  }

  /// iCloud 页: 开关 + 拷贝动作。正则是过滤表达式文本框已删
  /// (普通用户改错即同步失效; 配置键 general.regexOnCopyFile 保留,
  /// 拷贝时仍按已存的表达式过滤)。
  lazy var settings: [SettingSectionModel] = [
    .init(
      footer: "可选功能, 默认关闭。启用后,「重新部署」会复制 iCloud 中栖字 RIME 文件夹下全部文件, 差异文件会被覆盖。打字与词库本身全本地, 不开也不影响使用。",
      items: [
        .init(
          text: "iCloud同步",
          type: .toggle,
          toggleValue: { [unowned self] in settingsViewModel.enableAppleCloud },
          toggleHandled: { [unowned self] in
            settingsViewModel.enableAppleCloud = $0
          }
        ),
      ]
    ),
    .init(
      footer: "把应用文件全量拷贝到 iCloud (按已存的过滤表达式排除学习词库等文件)。",
      items: [
        .init(
          text: "拷贝应用文件至iCloud",
          type: .button,
          buttonAction: { [unowned self] in
            Task {
              await copyFileToiCloud()
            }
          }
        ),
      ]
    ),
  ]

  init(settingsViewModel: SettingsViewModel) {
    self.settingsViewModel = settingsViewModel
  }

  func copyFileToiCloud() async {
    do {
      await ProgressHUD.animate("拷贝中……", interaction: false)
      let regexList = regexOnCopyFile.split(separator: ",").map { String($0) }
      try FileManager.copySandboxSharedSupportDirectoryToAppleCloud(regexList)
      try FileManager.copySandboxUserDataDirectoryToAppleCloud(regexList)
      await ProgressHUD.success("拷贝成功", interaction: false, delay: 1.5)
    } catch {
      Logger.statistics.error("apple cloud copy to iCloud error: \(error)")
      await ProgressHUD.failed("拷贝失败: \(error.localizedDescription)", interaction: false, delay: 1.5)
    }
  }
}
