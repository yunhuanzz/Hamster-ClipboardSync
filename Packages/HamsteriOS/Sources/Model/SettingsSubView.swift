//
//  File.swift
//
//
//  Created by morse on 2023/7/7.
//

import Foundation

/// 主页设置子页面
public enum SettingsSubView: String {
  /// 输入方案页面
  case inputSchema
  
  /// 输入方案上传页面
  case uploadInputSchema
  
  /// 文件管理页面
  case finder
  
  /// 打字与拼音枢纽页 (键盘布局/符号/数字/输入方案)
  case keyboardSettings
  
  /// 键盘配色页面
  case colorSchema
  
  /// 反馈设置页面
  case feedback
  
  /// iCloud页面
  case iCloud
  
  /// 备份页面
  case backup
  
  /// RIME 页面
  case rime
  
  /// 常用语页面
  case commonPhrases

  /// 我的词组页面
  case customPhrases

  /// 词库与常用语枢纽页 (个人词库 + 我的词组 + 常用语 + 剪贴板历史)
  case phrases

  /// 个人词库页面 (记忆词管理)
  case personalDictionary

  /// 剪贴板历史页面
  case clipboardHistory

  /// 布局和显示页面 (候选栏外观、拼音显示位置、键盘配色等)
  case layoutDisplay

  /// 剪贴板与跨设备页面 (剪贴板同步设置)
  case clipboardSync

  /// 定制工具栏页面 (菜单按钮 + 工具镜像)
  case toolbarSettings

  /// 备份与同步枢纽页 (软件备份/iCloud/Wi-Fi上传/文件管理/RIME)
  case backupHub

  /// 语音输入页面 (长按空格听写: 引擎/权限/豆包 Key/长按时长)
  case voiceInput

  /// 关于页面
  case about

  /// 主页面
  case main


  /// 空页面
  case none
}
