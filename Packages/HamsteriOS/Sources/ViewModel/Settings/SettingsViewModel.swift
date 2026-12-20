//
//  SettingViewModel.swift
//  Hamster
//
//  Created by morse on 2023/6/13.
//

import Combine
import HamsterKeyboardKit
import HamsterKit
import OSLog
import ProgressHUD
import UIKit

public class SettingsViewModel: ObservableObject {
  private var cancelable = Set<AnyCancellable>()
  private unowned let mainViewModel: MainViewModel
  private let rimeViewModel: RimeViewModel

  init(mainViewModel: MainViewModel, rimeViewModel: RimeViewModel) {
    self.mainViewModel = mainViewModel
    self.rimeViewModel = rimeViewModel
  }

  public var enableColorSchema: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableColorSchema ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.keyboard?.enableColorSchema = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.keyboard?.enableColorSchema = newValue
    }
  }

  public var enableAppleCloud: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.general?.enableAppleCloud ?? false
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.general?.enableAppleCloud = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.general?.enableAppleCloud = newValue
    }
  }

  // MARK: - 剪贴板同步 (ClipboardSync)

  /// 是否启用剪贴板同步
  public var clipboardSyncEnabled: Bool {
    get { UserDefaults.hamster.clipboardSyncEnabled }
    set { UserDefaults.hamster.clipboardSyncEnabled = newValue }
  }

  /// 剪贴板同步服务器地址
  public var clipboardSyncServerURL: String {
    get { UserDefaults.hamster.clipboardSyncServerURL }
    set { UserDefaults.hamster.clipboardSyncServerURL = newValue }
  }

  /// 剪贴板同步用户名
  public var clipboardSyncUsername: String {
    get { UserDefaults.hamster.clipboardSyncUsername }
    set { UserDefaults.hamster.clipboardSyncUsername = newValue }
  }

  /// 剪贴板同步密码
  public var clipboardSyncPassword: String {
    get { UserDefaults.hamster.clipboardSyncPassword }
    set { UserDefaults.hamster.clipboardSyncPassword = newValue }
  }

  /// 剪贴板同步设置 (首页"剪贴板与跨设备"卡的子页)。
  /// 同步 URL/账号/密码原样保留, 不迁移。
  public lazy var clipboardSyncSettings: [SettingSectionModel] = [
    SettingSectionModel(
      footer: "键盘每次弹出时同步一次: 上传本机剪贴板, 再下载服务器最新内容。需在系统设置中为栖字开启「允许完全访问」, 否则无法读取剪贴板与联网。注意: iOS 14 起每次读取剪贴板都会在屏幕顶部弹出提示横幅, 这是系统行为。",
      items: [
        .init(
          icon: UIImage(systemName: "doc.on.clipboard")!,
          text: "启用剪贴板同步",
          type: .toggle,
          toggleValue: { [unowned self] in clipboardSyncEnabled },
          toggleHandled: { [unowned self] in
            clipboardSyncEnabled = $0
          }
        ),
        .init(
          icon: UIImage(systemName: "server.rack")!,
          placeholder: "服务器地址, 如 https://example.com:8444",
          type: .textField,
          textValue: { [unowned self] in clipboardSyncServerURL },
          textHandled: { [unowned self] in
            clipboardSyncServerURL = $0
          }
        ),
        .init(
          icon: UIImage(systemName: "person")!,
          placeholder: "用户名 (可空)",
          type: .textField,
          textValue: { [unowned self] in clipboardSyncUsername },
          textHandled: { [unowned self] in
            clipboardSyncUsername = $0
          }
        ),
        .init(
          icon: UIImage(systemName: "lock")!,
          placeholder: "密码 (可空)",
          type: .textField,
          textValue: { [unowned self] in clipboardSyncPassword },
          textHandled: { [unowned self] in
            clipboardSyncPassword = $0
          }
        ),
        .init(
          icon: UIImage(systemName: "info.circle")!,
          text: "上次同步",
          navigationLinkLabel: { UserDefaults.hamster.clipboardSyncLastStatusText ?? "尚未同步" }
        ),
        .init(
          text: "立即同步",
          type: .button,
          buttonAction: {
            ClipboardSyncService.shared.syncNow()
            // 同步完成后子页收到通知会刷新状态行
          }
        ),
      ]
    ),
  ]

  /// 词库枢纽页刷新信号 (清空学习数据后更新已学对数)。
  public var reloadPhrasesHubSubject = PassthroughSubject<Bool, Never>()
  public var reloadPhrasesHubPublished: AnyPublisher<Bool, Never> {
    reloadPhrasesHubSubject.eraseToAnyPublisher()
  }

  /// 首页卡片/枢纽页导航入口 (mainViewModel 是 private, 通过这里跳转子页)。
  func navigate(to subView: SettingsSubView) {
    mainViewModel.subViewSubject.send(subView)
  }

  /// "词库与常用语"枢纽页: 个人词库 (记忆词管理) + 我的词组 +
  /// 常用语 + 剪贴板历史, 全部本地。
  var phrasesHubSections: [SettingSectionModel] {
    [
      SettingSectionModel(
        title: "词库",
        footer: "个人词库管学习到的记忆词 (置顶/提升/降权/删除); 我的词组是手动短语, 与个人词库覆盖层同一份文件, 改完要点\"重新部署\"才生效。",
        items: [
          .init(
            icon: UIImage(systemName: "character.book.closed"),
            text: "个人词库",
            accessoryType: .disclosureIndicator,
            navigationAction: { [unowned self] in navigate(to: .personalDictionary) }
          ),
          .init(
            icon: UIImage(systemName: "book"),
            text: "我的词组",
            accessoryType: .disclosureIndicator,
            navigationAction: { [unowned self] in navigate(to: .customPhrases) }
          ),
          .init(
            icon: UIImage(systemName: "trash"),
            text: "清空学习数据",
            secondaryText: "智能候选排序学到的搭配, 纯本地",
            type: .settings,
            navigationLinkLabel: { "已学 \(ContextFreqStore.shared.pairCount) 对" },
            buttonAction: { [unowned self] in
              ContextFreqStore.shared.clearAll()
              self.reloadPhrasesHubSubject.send(true)
            }
          ),
        ]
      ),
      SettingSectionModel(
        title: "常用语与剪贴板",
        footer: "常用语保存后即时生效, 在键盘工具栏的常用语面板里使用; 剪贴板历史只存本机最近 20 条。",
        items: [
          .init(
            icon: UIImage(systemName: "text.bubble"),
            text: "常用语",
            accessoryType: .disclosureIndicator,
            navigationAction: { [unowned self] in navigate(to: .commonPhrases) }
          ),
          .init(
            icon: UIImage(systemName: "list.bullet.clipboard"),
            text: "剪贴板历史",
            accessoryType: .disclosureIndicator,
            navigationAction: { [unowned self] in navigate(to: .clipboardHistory) }
          ),
        ]
      ),
    ]
  }

  /// "备份与同步"枢纽页: 原"更多"页里属于备份/同步/文件/RIME 的入口
  /// 全部收进这里, 不再有单独的"更多"页。
  var backupHubSections: [SettingSectionModel] {
    [
      SettingSectionModel(
        title: "备份与换机",
        items: [
          .init(
            icon: UIImage(systemName: "externaldrive.badge.timemachine"),
            text: "软件备份",
            accessoryType: .disclosureIndicator,
            navigationAction: { [unowned self] in navigate(to: .backup) }
          ),
          .init(
            icon: UIImage(systemName: "externaldrive.badge.icloud"),
            text: "iCloud同步",
            accessoryType: .disclosureIndicator,
            navigationLinkLabel: { [unowned self] in enableAppleCloud ? "启用" : "禁用" },
            navigationAction: { [unowned self] in navigate(to: .iCloud) }
          ),
        ]
      ),
      SettingSectionModel(
        title: "导入与文件",
        footer: "Wi-Fi 上传和文件管理都是局域网/本机通道, 不经过云端。",
        items: [
          .init(
            icon: UIImage(systemName: "wifi"),
            text: "Wi-Fi上传方案",
            accessoryType: .disclosureIndicator,
            navigationAction: { [unowned self] in navigate(to: .uploadInputSchema) }
          ),
          .init(
            icon: UIImage(systemName: "folder"),
            text: "文件管理",
            accessoryType: .disclosureIndicator,
            navigationAction: { [unowned self] in navigate(to: .finder) }
          ),
        ]
      ),
      SettingSectionModel(
        title: "高级",
        items: [
          .init(
            icon: UIImage(systemName: "r.square"),
            text: "RIME",
            accessoryType: .disclosureIndicator,
            navigationLinkLabel: { "重新部署 / 日志 / 重置" },
            navigationAction: { [unowned self] in navigate(to: .rime) }
          ),
        ]
      ),
    ]
  }
}
extension SettingsViewModel {
  /// 启动加载数据
  func loadAppData() async throws {
    // PATCH: 仓1.0版本处理
    if let v1FirstRunning = UserDefaults.hamster._firstRunningForV1, v1FirstRunning == false {
      await ProgressHUD.animate("迁移 1.0 配置中……", interaction: false)

      var appConfig = HamsterAppDependencyContainer.shared.applicationConfiguration

      // 读取 1.0 配置参数
      _setupConfigurationForV1Update(configuration: &appConfig)

      // merge 1.0 配置参数
      var configuration = HamsterAppDependencyContainer.shared.configuration
      configuration = try configuration.merge(with: appConfig, uniquingKeysWith: { _, appConfig in appConfig })

      // 部署 RIME
      try rimeViewModel.rimeContext.deployment(configuration: &configuration)

      // 修改应用首次运行标志
      UserDefaults.standard.isFirstRunning = false

      /// 删除 V1 标识
      UserDefaults.hamster._removeFirstRunningForV1()

      HamsterAppDependencyContainer.shared.configuration = configuration
      HamsterAppDependencyContainer.shared.applicationConfiguration = appConfig

      await ProgressHUD.success("迁移完成", interaction: false, delay: 1.5)
      return
    }

    // 判断应用是否首次运行
    guard UserDefaults.standard.isFirstRunning else { return }

    // 判断是否首次运行
    await ProgressHUD.animate("初次启动，需要编译输入方案，请耐心等待……", interaction: false)

    // 首次启动始化输入方案目录
    do {
      try FileManager.initSandboxUserDataDirectory(override: true, unzip: true)
      try FileManager.initSandboxBackupDirectory(override: true)
    } catch {
      Logger.statistics.error("rime init file directory error: \(error.localizedDescription)")
      throw error
    }

    var configuration = HamsterAppDependencyContainer.shared.configuration

    // 部署 RIME
    try rimeViewModel.rimeContext.deployment(configuration: &configuration)

    // TODO: 内置雾凇方案，将默认选择方案改为雾凇拼音
    let rimeSchema = RimeSchema(schemaId: "rime_ice", schemaName: "雾凇拼音")
    rimeViewModel.rimeContext.selectSchemas = [rimeSchema]
    rimeViewModel.rimeContext.currentSchema = rimeSchema

    // 修改应用首次运行标志
    UserDefaults.standard.isFirstRunning = false

    HamsterAppDependencyContainer.shared.configuration = configuration

    await ProgressHUD.success("部署完成", interaction: false, delay: 1.5)
  }

  /// 仓1.0迁移配置参数
  private func _setupConfigurationForV1Update(configuration: inout HamsterConfiguration) {
    if let _showKeyPressBubble = UserDefaults.hamster._showKeyPressBubble {
      configuration.keyboard?.displayButtonBubbles = _showKeyPressBubble
    }

    if let _enableKeyboardFeedbackSound = UserDefaults.hamster._enableKeyboardFeedbackSound {
      configuration.keyboard?.enableKeySounds = _enableKeyboardFeedbackSound
    }

    if let _enableKeyboardFeedbackHaptic = UserDefaults.hamster._enableKeyboardFeedbackHaptic {
      configuration.keyboard?.enableHapticFeedback = _enableKeyboardFeedbackHaptic
    }

    if let _showKeyboardDismissButton = UserDefaults.hamster._showKeyboardDismissButton {
      configuration.toolbar?.displayKeyboardDismissButton = _showKeyboardDismissButton
    }

    if let _showSemicolonButton = UserDefaults.hamster._showSemicolonButton {
      configuration.keyboard?.displaySemicolonButton = _showSemicolonButton
    }

    if let _showSpaceLeftButton = UserDefaults.hamster._showSpaceLeftButton {
      configuration.keyboard?.displaySpaceLeftButton = _showSpaceLeftButton
    }

    if let _spaceLeftButtonValue = UserDefaults.hamster._spaceLeftButtonValue {
      configuration.keyboard?.keyValueOfSpaceLeftButton = _spaceLeftButtonValue
    }

    if let _showSpaceRightButton = UserDefaults.hamster._showSpaceRightButton {
      configuration.keyboard?.displaySpaceRightButton = _showSpaceRightButton
    }

    if let _spaceRightButtonValue = UserDefaults.hamster._spaceRightButtonValue {
      configuration.keyboard?.keyValueOfSpaceRightButton = _spaceRightButtonValue
    }

    if let _showSpaceRightSwitchLanguageButton = UserDefaults.hamster._showSpaceRightSwitchLanguageButton {
      configuration.keyboard?.displayChineseEnglishSwitchButton = _showSpaceRightSwitchLanguageButton
    }

    if let _switchLanguageButtonInSpaceLeft = UserDefaults.hamster._switchLanguageButtonInSpaceLeft {
      configuration.keyboard?.chineseEnglishSwitchButtonIsOnLeftOfSpaceButton = _switchLanguageButtonInSpaceLeft
    }

    if let _rimeMaxCandidateSize = UserDefaults.hamster._rimeMaxCandidateSize {
      configuration.rime?.maximumNumberOfCandidateWords = _rimeMaxCandidateSize
    }

    if let _rimeCandidateTitleFontSize = UserDefaults.hamster._rimeCandidateTitleFontSize {
      configuration.toolbar?.candidateWordFontSize = _rimeCandidateTitleFontSize
    }

    if let _rimeCandidateCommentFontSize = UserDefaults.hamster._rimeCandidateCommentFontSize {
      configuration.toolbar?.candidateCommentFontSize = _rimeCandidateCommentFontSize
    }

    if let _candidateBarHeight = UserDefaults.hamster._candidateBarHeight {
      configuration.toolbar?.heightOfToolbar = _candidateBarHeight
    }

    if let _rimeSimplifiedAndTraditionalSwitcherKey = UserDefaults.hamster._rimeSimplifiedAndTraditionalSwitcherKey {
      configuration.rime?.keyValueOfSwitchSimplifiedAndTraditional = _rimeSimplifiedAndTraditionalSwitcherKey
    }

    if let _enableInputEmbeddedMode = UserDefaults.hamster._enableInputEmbeddedMode {
      configuration.keyboard?.enableEmbeddedInputMode = _enableInputEmbeddedMode
    }

    if let _enableKeyboardAutomaticallyLowercase = UserDefaults.hamster._enableKeyboardAutomaticallyLowercase {
      configuration.keyboard?.lockShiftState = !_enableKeyboardAutomaticallyLowercase
    }

    if let _rimeSimplifiedAndTraditionalSwitcherKey = UserDefaults.hamster._rimeSimplifiedAndTraditionalSwitcherKey {
      configuration.rime?.keyValueOfSwitchSimplifiedAndTraditional = _rimeSimplifiedAndTraditionalSwitcherKey
    }

    if let _keyboardSwipeGestureSymbol = UserDefaults.hamster._keyboardSwipeGestureSymbol {
      let translateShortCommand = { (name: String) -> ShortcutCommand? in
        if name.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#") {
          return ShortcutCommand(rawValue: name)
        }
        return nil
      }

      var keySwipeMap = [KeyboardAction: [KeySwipe]]()
      for (fullKey, fullValue) in _keyboardSwipeGestureSymbol {
        let value = fullValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { continue }

        var key = fullKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = String(key.removeLast())
        let action: KeyboardAction = .character(key.lowercased())

        var direction: KeySwipe.Direction
        switch suffix {
        case Self._SlideUp:
          direction = .up
        case Self._SlideDown:
          direction = .down
        case Self._SlideLeft:
          direction = .left
        case Self._SlideRight:
          direction = .right
        default: continue
        }

        var keySwipe: KeySwipe
        if let command = translateShortCommand(value) {
          keySwipe = KeySwipe(direction: direction, action: .shortCommand(command), label: .empty)
        } else {
          keySwipe = KeySwipe(direction: direction, action: .character(value), label: .empty)
        }

        if var value = keySwipeMap[action] {
          value.append(keySwipe)
          keySwipeMap[action] = value
        } else {
          keySwipeMap[action] = [keySwipe]
        }
      }

      let keys = keySwipeMap.map { key, value in Key(action: key, swipe: value) }
      if let index = configuration.swipe?.keyboardSwipe?.firstIndex(where: { $0.keyboardType?.isChinese ?? false }) {
        configuration.swipe?.keyboardSwipe?[index] = KeyboardSwipe(keyboardType: .chinese(.lowercased), keys: keys)
      } else {
        configuration.swipe?.keyboardSwipe?.append(KeyboardSwipe(keyboardType: .chinese(.lowercased), keys: keys))
      }
    }
  }
}

extension SettingsViewModel {
  static let _SlideUp = "↑" // 表示上滑 Upwards Arrow: https://www.compart.com/en/unicode/U+2191
  static let _SlideDown = "↓" // 表示下滑 Downwards Arrow: https://www.compart.com/en/unicode/U+2193
  static let _SlideLeft = "←" // 表示左滑 Leftwards Arrow: https://www.compart.com/en/unicode/U+2190
  static let _SlideRight = "→" // 表示右滑 Rightwards Arrow: https://www.compart.com/en/unicode/U+2192
}
