//
//  File.swift
//
//
//  Created by morse on 2023/7/7.
//

import Foundation

/// 主页设置子页面
/// (build-100 反馈 PART B: 输入方案/上传方案/RIME/布局和显示/
/// 键盘配色/按键效果 路由已删, 无死路由; 配色与按键效果并入偏好设置)
public enum SettingsSubView: String {
  /// 打字与拼音枢纽页 (键盘布局/符号/数字)
  case keyboardSettings

  /// 偏好设置页面 (键盘高度/候选字号/按键声音/震动/键盘配色/定制工具栏)
  case preferences

  /// iCloud页面
  case iCloud

  /// 备份页面
  case backup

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

  /// 剪贴板与跨设备页面 (剪贴板同步设置)
  case clipboardSync

  /// 备份与同步枢纽页 (软件备份/iCloud)
  case backupHub

  /// 语音输入页面 (长按空格听写: 引擎/权限/豆包 Key/长按时长)
  case voiceInput

  /// 符号栏页面 (258 B: 键盘符号列末格跳转, URL 带
  /// source=chinese|numeric 默认分段跟来源)
  case symbolBar

  /// 关于页面
  case about

  /// 主页面
  case main

  /// 空页面
  case none
}
