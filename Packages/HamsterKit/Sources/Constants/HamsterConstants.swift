//
//  HamsterConstants.swift
//
//
//  Created by morse on 2023/7/3.
//

import Foundation

/// Hamster 应用常量
public enum HamsterConstants {
  /// AppGroup ID
  public static let appGroupName = "group.com.SideStore.SideStore.FXSHN6DRCU"

  /// iCloud ID
  public static let iCloudID = "iCloud.dev.fuxiao.app.hamsterapp"

  /// keyboard Bundle ID
  public static let keyboardBundleID = "com.keys.LiveContainer.HamsterKeyboard"

  /// 跳转至系统添加键盘URL
  public static let addKeyboardPath = "app-settings:root=General&path=Keyboard/KEYBOARDS"

  // MARK: 与Squirrel.app保持一致

  /// RIME 预先构建的数据目录中
  public static let rimeSharedSupportPathName = "SharedSupport"

  /// RIME UserData目录
  public static let rimeUserPathName = "Rime"

  /// RIME 内置输入方案及配置zip包
  public static let inputSchemaZipFile = "SharedSupport.zip"

  /// 仓内置方案 zip 包
  public static let userDataZipFile = "rime-ice.zip"

  /// CI 预部署的用户数据 zip 包 (InputSchemaBuild.sh 用 macOS
  /// librime deployer 预编译全部方案: build/*.yaml + prism/
  /// table/reverse bin + 补丁后的 custom.yaml + 空 custom_phrase)。
  /// 首次启动直接解压到沙盒 + App Group, 不再现场编译等待
  /// (build-100 反馈: 去掉首次部署等待)。缺失/损坏时回退
  /// 后台部署, 见 SettingsViewModel.loadAppData。
  public static let prebuiltUserDataZipFile = "PrebuiltUserData.zip"

  /// APP URL
  /// 注意: 此值需要与info.plist中的参数保持一致
  public static let appURL = "hamster://dev.fuxiao.app.hamster"
}
