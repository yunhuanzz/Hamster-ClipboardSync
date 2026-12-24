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
  /// 首次启动/迁移是否正在后台跑 (viewDidAppear 会重复调
  /// loadAppData, 防重入)。
  private static var isPreparingFirstLaunch = false
  private unowned let mainViewModel: MainViewModel
  private let rimeViewModel: RimeViewModel

  init(mainViewModel: MainViewModel, rimeViewModel: RimeViewModel) {
    self.mainViewModel = mainViewModel
    self.rimeViewModel = rimeViewModel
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

  /// "剪贴板与同步"一页装满: 跨设备同步 + 本机 + 备份与换机
  /// (原剪贴板页/备份枢纽页三页并一页, 设置一个不少, 数据不迁移)。
  public var clipboardSyncSettings: [SettingSectionModel] {
    [
    SettingSectionModel(
      title: "跨设备同步",
      footer: "键盘每次弹出时同步一次: 上传本机剪贴板, 再下载服务器最新内容。需在系统设置中为栖字开启「允许完全访问」, 否则无法读取剪贴板与联网。注意: iOS 14 起每次读取剪贴板都会在屏幕顶部弹出提示横幅, 这是系统行为。",
      items: [
        .init(
          icon: QiziIcons.image(QiziIcons.clipboard, size: 20),
          text: "启用剪贴板同步",
          type: .toggle,
          toggleValue: { [unowned self] in clipboardSyncEnabled },
          toggleHandled: { [unowned self] in
            clipboardSyncEnabled = $0
          }
        ),
        .init(
          icon: UIImage(systemName: "server.rack"),
          placeholder: "服务器地址, 如 https://example.com:8444",
          type: .textField,
          textValue: { [unowned self] in clipboardSyncServerURL },
          textHandled: { [unowned self] in
            clipboardSyncServerURL = $0
          }
        ),
        .init(
          icon: UIImage(systemName: "person"),
          placeholder: "用户名 (可空)",
          type: .textField,
          textValue: { [unowned self] in clipboardSyncUsername },
          textHandled: { [unowned self] in
            clipboardSyncUsername = $0
          }
        ),
        .init(
          icon: UIImage(systemName: "lock"),
          placeholder: "密码 (可空)",
          type: .textField,
          textValue: { [unowned self] in clipboardSyncPassword },
          textHandled: { [unowned self] in
            clipboardSyncPassword = $0
          }
        ),
        .init(
          icon: UIImage(systemName: "info.circle"),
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
    SettingSectionModel(
      title: "本机",
      footer: "常用语保存后即时生效; 剪贴板历史只存本机最近 20 条。",
      items: [
        .init(
          icon: QiziIcons.image(QiziIcons.phrases, size: 20),
          text: "常用语",
          accessoryType: .disclosureIndicator,
          navigationLinkLabel: { "\(UserDefaults.hamster.commonPhrases.count) 条" },
          navigationAction: { [unowned self] in navigate(to: .commonPhrases) }
        ),
        .init(
          icon: QiziIcons.image(QiziIcons.clipboard, size: 20),
          text: "剪贴板历史",
          accessoryType: .disclosureIndicator,
          navigationLinkLabel: { "\(UserDefaults.hamster.clipboardHistory.count) 条" },
          navigationAction: { [unowned self] in navigate(to: .clipboardHistory) }
        ),
      ]
    ),
    ] + backupHubSections
  }

  /// 词库枢纽页刷新信号 (清空学习数据后更新已学对数)。
  public var reloadPhrasesHubSubject = PassthroughSubject<Bool, Never>()
  public var reloadPhrasesHubPublished: AnyPublisher<Bool, Never> {
    reloadPhrasesHubSubject.eraseToAnyPublisher()
  }

  /// 首页卡片/枢纽页导航入口 (mainViewModel 是 private, 通过这里跳转子页)。
  func navigate(to subView: SettingsSubView) {
    mainViewModel.subViewSubject.send(subView)
  }

  /// 词库行计数缓存 (个人词库/我的词组要读文件, 后台算,
  /// 变了发 reloadPhrasesHubSubject 刷新行)。
  private var cachedPersonalWordCount: Int?
  private var cachedCustomPhraseCount: Int?
  private var lastCountsRefreshAt: Date?

  private func refreshDictionaryCountsIfNeeded() {
    if let last = lastCountsRefreshAt,
       Date().timeIntervalSince(last) < 2 { return }
    lastCountsRefreshAt = Date()
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let personal = LearnedWordJournal.load().count
      let custom = CustomPhraseStore.load().count
      DispatchQueue.main.async {
        guard let self else { return }
        if self.cachedPersonalWordCount != personal
          || self.cachedCustomPhraseCount != custom {
          self.cachedPersonalWordCount = personal
          self.cachedCustomPhraseCount = custom
          self.reloadPhrasesHubSubject.send(true)
        }
      }
    }
  }

  /// "词库与常用语"枢纽页: 个人词库 (记忆词管理) + 我的词组 +
  /// 常用语 + 剪贴板历史, 全部本地。每行带计数。
  var phrasesHubSections: [SettingSectionModel] {
    refreshDictionaryCountsIfNeeded()
    return [
      SettingSectionModel(
        title: "词库",
        footer: "个人词库管学习到的记忆词 (置顶/提升/降权/删除); 我的词组是手动短语, 改完自动生效。",
        items: [
          .init(
            icon: UIImage(systemName: "character.book.closed"),
            text: "个人词库",
            accessoryType: .disclosureIndicator,
            navigationLinkLabel: { [unowned self] in
              cachedPersonalWordCount.map { "\($0) 词" } ?? "…"
            },
            navigationAction: { [unowned self] in navigate(to: .personalDictionary) }
          ),
          .init(
            icon: UIImage(systemName: "book"),
            text: "我的词组",
            accessoryType: .disclosureIndicator,
            navigationLinkLabel: { [unowned self] in
              cachedCustomPhraseCount.map { "\($0) 条" } ?? "…"
            },
            navigationAction: { [unowned self] in navigate(to: .customPhrases) }
          ),
          .init(
            icon: UIImage(systemName: "trash"),
            text: "清空学习数据",
            secondaryText: "智能候选排序与下文联想学到的搭配, 纯本地",
            type: .settings,
            // 与打字与拼音页同一计数: 上下文对子 + 联想对子,
            // 只算前者恒为 0 (见 KeyboardSettingsViewModel)。
            navigationLinkLabel: {
              "已学 \(ContextFreqStore.shared.pairCount + UserDefaults.hamster.learnedAssociations.count) 对"
            },
            buttonAction: { [unowned self] in
              ContextFreqStore.shared.clearAll()
              UserDefaults.hamster.learnedAssociations = []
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
            icon: QiziIcons.image(QiziIcons.phrases, size: 20),
            text: "常用语",
            accessoryType: .disclosureIndicator,
            navigationLinkLabel: { "\(UserDefaults.hamster.commonPhrases.count) 条" },
            navigationAction: { [unowned self] in navigate(to: .commonPhrases) }
          ),
          .init(
            icon: QiziIcons.image(QiziIcons.clipboard, size: 20),
            text: "剪贴板历史",
            accessoryType: .disclosureIndicator,
            navigationLinkLabel: { "\(UserDefaults.hamster.clipboardHistory.count) 条" },
            navigationAction: { [unowned self] in navigate(to: .clipboardHistory) }
          ),
        ]
      ),
    ]
  }

  /// "备份与同步"枢纽页: 软件备份 / iCloud。
  /// 文件管理入口已删 (build-114 反馈: 无意义), 本地文件不经设置页浏览。
  /// (Wi-Fi 上传方案与 RIME 入口已删, build-100 反馈 PART B。)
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
    ]
  }
}
extension SettingsViewModel {
  /// 启动加载数据。首次启动不再阻塞 UI 等编译 (build-100 反馈):
  /// CI 预部署包 (PrebuiltUserData.zip) 直接解压到沙盒 + App
  /// Group, 键盘立刻可用; 预部署包缺失/损坏才回退后台部署,
  /// 全程无「部署中」阻塞屏, 设置页照常操作。完成前 isFirstRunning
  /// 不清, 中途杀 App 下次启动会重跑 (解压/部署都幂等)。
  func loadAppData() async throws {
    let isV1Migration = UserDefaults.hamster._firstRunningForV1 == false
    guard isV1Migration || UserDefaults.standard.isFirstRunning else { return }
    guard !Self.isPreparingFirstLaunch else { return }
    Self.isPreparingFirstLaunch = true
    Task.detached(priority: .userInitiated) { [weak self] in
      defer { Self.isPreparingFirstLaunch = false }
      guard let self else { return }
      do {
        if isV1Migration {
          try self.migrateFromV1()
        } else {
          try self.prepareFirstLaunch()
        }
      } catch {
        Logger.statistics.error("load app data error: \(error.localizedDescription)")
      }
    }
  }

  /// 仓 1.0 迁移 (后台, 无阻塞 HUD)。
  private func migrateFromV1() throws {
    var appConfig = HamsterAppDependencyContainer.shared.applicationConfiguration
    _setupConfigurationForV1Update(configuration: &appConfig)
    var configuration = HamsterAppDependencyContainer.shared.configuration
    configuration = try configuration.merge(with: appConfig, uniquingKeysWith: { _, appConfig in appConfig })
    try rimeViewModel.rimeContext.deployment(configuration: &configuration)
    UserDefaults.standard.isFirstRunning = false
    UserDefaults.hamster._removeFirstRunningForV1()
    HamsterAppDependencyContainer.shared.configuration = configuration
    HamsterAppDependencyContainer.shared.applicationConfiguration = appConfig
    Logger.statistics.info("v1 migration finished in background")
  }

  /// 首次启动准备: 预部署解压优先, 回退后台部署。
  private func prepareFirstLaunch() throws {
    try FileManager.initSandboxBackupDirectory(override: true)
    var configuration = HamsterAppDependencyContainer.shared.configuration

    if FileManager.installPrebuiltUserData() {
      // SharedSupport (含 .gram) 同步到 App Group 供键盘读;
      // 容器 init 已把 SharedSupport.zip 解压到沙盒。
      try FileManager.initSandboxSharedSupportDirectory(override: false)
      try LanguageModel.ensureGramFile()
      try FileManager.syncSandboxSharedSupportDirectoryToAppGroup()
      // 两套拼音方案开箱可选, current 跟布局走 (默认 26 键雾凇)。
      rimeViewModel.rimeContext.setAvailableSchemas(QiziLayoutSchema.bundled.sorted())
      rimeViewModel.rimeContext.applyLayoutSchema(
        isNineGrid: QiziLayoutSchema.effectiveIsNineGrid(
          useKeyboardType: configuration.keyboard?.useKeyboardType))
      // 键盘读的配置 plist 两处都写 (部署路径本来会写)。
      try? HamsterConfigurationRepositories.shared.saveToPropertyList(
        config: configuration,
        path: FileManager.sandboxUserDataDirectory.appendingPathComponent("/build/hamster.plist"))
      try? HamsterConfigurationRepositories.shared.saveToPropertyList(
        config: configuration,
        path: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.plist"))
      UserDefaults.hamster.overrideRimeDirectory = true
      UserDefaults.standard.isFirstRunning = false
      HamsterAppDependencyContainer.shared.configuration = configuration
      Logger.statistics.info("first launch prepared from prebuilt user data, no deployment wait")
      return
    }

    // 回退: 预部署包不可用时后台部署 (仍不阻塞 UI)。
    Logger.statistics.warning("prebuilt user data unavailable, deploying in background")
    try FileManager.initSandboxUserDataDirectory(override: true, unzip: true)
    try rimeViewModel.rimeContext.deployment(configuration: &configuration)
    UserDefaults.standard.isFirstRunning = false
    HamsterAppDependencyContainer.shared.configuration = configuration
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
        // 存量字典里可能有空键, removeLast 对空串直接崩。
        guard !key.isEmpty else { continue }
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
