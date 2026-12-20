//
//  HamsterAppDependencyContainer.swift
//
//
//  Created by morse on 2023/7/5.
//

import Foundation
import HamsterKeyboardKit
import HamsterKit
import OSLog
import UIKit

/// Hamster 应用依赖注入容器
/// 通过此容器，为对象注入依赖
open class HamsterAppDependencyContainer {
  /// 单例
  public static let shared = HamsterAppDependencyContainer()

  // MARK: Long-lived 依赖属性

  public let rimeContext: RimeContext
  public let mainViewModel: MainViewModel

  public lazy var settingsViewModel: SettingsViewModel = {
    let vm = SettingsViewModel(
      mainViewModel: mainViewModel,
      rimeViewModel: rimeViewModel
    )
    return vm
  }()

  public lazy var rimeViewModel: RimeViewModel = {
    let vm = RimeViewModel(rimeContext: rimeContext)
    return vm
  }()

  public lazy var backupViewModel: BackupViewModel = {
    let vm = BackupViewModel(fileBrowserViewModel: makeFileBrowserViewModel(rootURL: FileManager.sandboxBackupDirectory))
    return vm
  }()

  public lazy var preferencesViewModel: PreferencesViewModel = {
    PreferencesViewModel()
  }()

  public lazy var keyboardSettingsViewModel: KeyboardSettingsViewModel = {
    let vm = KeyboardSettingsViewModel()
    // 打字与拼音页里跳顶层子页的通道。
    vm.navigateToSettingsSubView = { [weak self] subView in
      self?.mainViewModel.subViewSubject.send(subView)
    }
    return vm
  }()

  /// 应用配置
  public var configuration: HamsterConfiguration {
    didSet {
      Task {
        do {
          Logger.statistics.debug("hamster configuration didSet")
          try HamsterConfigurationRepositories.shared.saveToUserDefaults(configuration)
          // try HamsterConfigurationRepositories.shared.saveToYAML(config: configuration, path: FileManager.hamsterConfigFileOnBuild)
//          try HamsterConfigurationRepositories.shared.saveToJSON(
//            config: configuration,
//            path: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.json")
//          )
          try HamsterConfigurationRepositories.shared.saveToPropertyList(
            config: configuration,
            path: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.plist")
          )
        } catch {
          Logger.statistics.error("hamster configuration didSet error: \(error.localizedDescription)")
        }
      }
    }
  }

  /// 在 app 内设置的的配置项
  /// 用于在重新部署时，覆盖 hamster.custom.yaml 配置
  /// 配置优先级：应用UI操作配置（存储在 UserDefaults 中） > Rime/hamster.custom.yaml > Rime/hamster.yaml > 默认配置(SharedSupport/hamster.yaml)
  public var applicationConfiguration: HamsterConfiguration = {
    if let config = try? HamsterConfigurationRepositories.shared.loadAppConfigurationFromUserDefaults() {
      return config
    }
    return HamsterConfiguration(
      general: GeneralConfiguration(),
      toolbar: KeyboardToolbarConfiguration(),
      keyboard: KeyboardConfiguration(),
      rime: RimeConfiguration(),
      swipe: KeyboardSwipeConfiguration(),
      keyboards: nil
    )
  }() {
    didSet {
      do {
        try HamsterConfigurationRepositories.shared.saveAppConfigurationToUserDefaults(applicationConfiguration)
      } catch {
        Logger.statistics.error("hamster app configuration set error: \(error.localizedDescription)")
      }
    }
  }

  // 应用默认配置（计算属性）
  // 注意：此配置用于还原系统默认配置
  public var defaultConfiguration: HamsterConfiguration? {
    do {
      return try HamsterConfigurationRepositories.shared.loadFromUserDefaultsOnDefault()
    } catch {
      Logger.statistics.error("loadFromUserDefaultsOnDefault() error: \(error)")
      return nil
    }
  }

  private init() {
    // (第 14 轮第 7 项) App 启动先跑一次性迁移: 存着旧 BWG 同步地址的
    // 设备换成本地局域网值, 保证设置页在同步跑起来之前就显示本地值。
    // 幂等, 存的不是旧 BWG 地址时什么都不做。
    UserDefaults.hamster.migrateClipboardSyncServerFromBWGToLAN()

    // (2026-11-24 B2) App 启动先跑一次性迁移: 已存常用语里混有的
    // 旧内置 10 条默认短语删掉, 用户自己加的短语保留; 幂等。
    UserDefaults.hamster.migrateCommonPhrasesRemoveBuiltinsIfNeeded()

    // 创建 long-lived 属性
    self.rimeContext = RimeContext()
    self.mainViewModel = MainViewModel()

    // 判断应用是否首次运行
    // 注意: 首次运行标志（UserDefaults.standard.isFirstRunning）在 SettingsViewModel 的 loadAppData() 方法内重置
    if UserDefaults.standard.isFirstRunning {
      do {
        // 首次运行解压 zip 文件（包含应用内置输入方案及配置文件）
        try FileManager.initSandboxSharedSupportDirectory(override: true)

        // 读取 SharedSupport/hamster.yaml, 生成默认应用配置
        let hamsterConfiguration = try HamsterConfigurationRepositories.shared.loadFromYAML(FileManager.hamsterConfigFileOnSandboxSharedSupport)

        // 作为应用的默认配置，可从默认值中恢复
        try HamsterConfigurationRepositories.shared.saveToUserDefaultsOnDefault(hamsterConfiguration)

        self.configuration = hamsterConfiguration

      } catch {
        self.configuration = HamsterConfiguration()
        Logger.statistics.error("init SharedSupport error: \(error.localizedDescription)")
      }
      return
    }

    // 非首次启动从 UserDefault 文件中加载
    do {
      self.configuration = try HamsterConfigurationRepositories.shared.loadFromUserDefaults()

      // PATCH
      if !FileManager.default.fileExists(atPath: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.plist").path) {
        try HamsterConfigurationRepositories.shared.saveToPropertyList(
          config: configuration,
          path: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.plist")
        )
      }
    } catch {
      Logger.statistics.error("load configuration from UserDefault error: \(error.localizedDescription)")
      // 如果从 UserDefaults 加载失败，则尝试从配置文件中加载一次
      if let hamsterConfiguration = try? HamsterConfigurationRepositories.shared.loadFromYAML(FileManager.hamsterConfigFileOnSandboxSharedSupport) {
        self.configuration = hamsterConfiguration
      } else {
        self.configuration = HamsterConfiguration()
      }
    }

    // 已删设置项的强制值 (见 normalizeRemovedSettings; 首次运行分支
    // 已提前 return, 到不了这里, 首次运行读的是内置 yaml 默认值)。
    normalizeRemovedSettings()

    // 布局 -> 方案绑定自愈 (栖字): 旧版本选了九键布局但方案
    // 还停在雾凇拼音的设备, 启动即纠正, 不等部署/开键盘。
    rimeContext.applyLayoutSchema(
      isNineGrid: QiziLayoutSchema.effectiveIsNineGrid(
        useKeyboardType: configuration.keyboard?.useKeyboardType))

    // 上游示例词清理 (build-100 默认词): 删了条目就后台静默
    // 部署一次, 把已编进 custom_phrase.userdb 的示例词清掉;
    // 全新安装 zip 里已是空表头, 这里删不到东西、零开销。
    if UserDefaults.hamster.migrateCustomPhrasesRemoveUpstreamSamplesIfNeeded() > 0 {
      Task.detached(priority: .utility) { [weak self] in
        await self?.rimeViewModel.rimeDeploy(silent: true)
      }
    }
  }

  /// 已删除设置项的强制值: 这些开关的 UI 已从设置页移除, 但老用户
  /// 已存配置里可能留着危险/失效的值, 启动时统一纠正并显式持久化
  /// (init 内赋值不触发 didSet, 必须手动保存, 含键盘读的 plist):
  /// - rime.overrideDictFiles 恒 false (第 5 轮: 部署覆盖会清空学习词;
  ///   内置 yaml 早已改 false, 但 App 只在首次运行读一次 YAML);
  /// - toolbar.enableToolbar 恒 true (关掉候选栏+工具栏整体消失);
  /// - toolbar.displayKeyboardDismissButton 恒 true (收起键恒定最右);
  /// - toolbar.displayIndexOfCandidateWord 恒 false (候选无序号);
  /// - keyboard.swipeLabelUpAndDownIrregularLayout 恒 false;
  /// - 「布局和显示」已删项回内置 yaml 默认 (build-100 PART B,
  ///   候选字号除外, 它去了偏好设置): Comment 关/字号 12、
  ///   候选上限 100、候选栏高 50、编码区高 10/字号 12、
  ///   按键底部边框关、划动文本左右、空格键文字清空、
  ///   旧配色方案关 (配色改走偏好设置的 qiziColorTheme)。
  /// 配置键本身保留在模型里, decode 不受影响。
  private func normalizeRemovedSettings() {
    if Self.applyRemovedSettingDefaults(to: &configuration) {
      do {
        try HamsterConfigurationRepositories.shared.saveToUserDefaults(configuration)
        try HamsterConfigurationRepositories.shared.saveToPropertyList(
          config: configuration,
          path: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.plist")
        )
      } catch {
        Logger.statistics.error("normalizeRemovedSettings save configuration error: \(error.localizedDescription)")
      }
    }

    // UI 配置层同理, 免得内部合并时把旧值带回来。
    if Self.applyRemovedSettingDefaults(to: &applicationConfiguration) {
      do {
        try HamsterConfigurationRepositories.shared.saveAppConfigurationToUserDefaults(applicationConfiguration)
      } catch {
        Logger.statistics.error("normalizeRemovedSettings save applicationConfiguration error: \(error.localizedDescription)")
      }
    }
  }

  /// 把已删设置项写回强制值, 有改动返回 true。
  private static func applyRemovedSettingDefaults(to configuration: inout HamsterConfiguration) -> Bool {
    func force<T: Equatable>(_ value: inout T?, _ target: T) {
      if value != target { value = target }
    }

    var rime = configuration.rime ?? RimeConfiguration()
    force(&rime.overrideDictFiles, false)
    force(&rime.maximumNumberOfCandidateWords, 100)

    var toolbar = configuration.toolbar ?? KeyboardToolbarConfiguration()
    force(&toolbar.enableToolbar, true)
    force(&toolbar.displayKeyboardDismissButton, true)
    force(&toolbar.displayIndexOfCandidateWord, false)
    force(&toolbar.displayCommentOfCandidateWord, false)
    force(&toolbar.candidateCommentFontSize, 12)
    force(&toolbar.heightOfToolbar, 50)
    force(&toolbar.heightOfCodingArea, 10)
    force(&toolbar.codingAreaFontSize, 12)

    var keyboard = configuration.keyboard ?? KeyboardConfiguration()
    force(&keyboard.swipeLabelUpAndDownIrregularLayout, false)
    force(&keyboard.disableSwipeLabel, false)
    force(&keyboard.swipeLabelUpAndDownLayout, false)
    force(&keyboard.enableButtonUnderBorder, false)
    force(&keyboard.enableColorSchema, false)
    force(&keyboard.labelTextForSpaceButton, "")
    force(&keyboard.loadingTextForSpaceButton, "")
    force(&keyboard.enableLoadingTextForSpaceButton, true)
    force(&keyboard.showCurrentInputSchemaNameForSpaceButton, false)
    force(&keyboard.showCurrentInputSchemaNameOnLoadingTextForSpaceButton, false)

    var changed = false
    if configuration.rime != rime { configuration.rime = rime; changed = true }
    if configuration.toolbar != toolbar { configuration.toolbar = toolbar; changed = true }
    if configuration.keyboard != keyboard { configuration.keyboard = keyboard; changed = true }
    return changed
  }

  /// 重置应用配置
  public func resetAppConfiguration() {
    HamsterConfigurationRepositories.shared.resetAppConfiguration()
    HamsterAppDependencyContainer.shared.applicationConfiguration = HamsterConfiguration(
      general: GeneralConfiguration(),
      toolbar: KeyboardToolbarConfiguration(),
      keyboard: KeyboardConfiguration(),
      rime: RimeConfiguration(),
      swipe: KeyboardSwipeConfiguration(),
      keyboards: nil
    )

    // 删除 UserDefaults 中的 UI 操作配置
    if let configuration = try? HamsterConfigurationRepositories.shared.loadConfiguration() {
      HamsterAppDependencyContainer.shared.configuration = configuration
    }
  }

  /// 重置应用配置
  public func resetHamsterConfiguration() {
    HamsterConfigurationRepositories.shared.resetConfiguration()
  }
}

extension HamsterAppDependencyContainer: FinderViewModelFactory {
  func makeFinderViewModel() -> FinderViewModel {
    return FinderViewModel()
  }
}

extension HamsterAppDependencyContainer: KeyboardSettingsSubViewControllerFactory {
  func makeNumberNineGridSettingsViewController() -> NumberNineGridSettingsViewController {
    NumberNineGridSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  }

  func makeSymbolSettingsViewController() -> SymbolSettingsViewController {
    SymbolSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  }

  func makeSymbolKeyboardSettingsViewController() -> SymbolKeyboardSettingsViewController {
    SymbolKeyboardSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  }

  func makeToolbarSettingsViewController() -> ToolbarSettingsViewController {
    ToolbarSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  }

  func makeKeyboardLayoutViewController() -> KeyboardLayoutViewController {
    KeyboardLayoutViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  }

}

extension HamsterAppDependencyContainer: FileBrowserViewModelFactory {
  func makeFileBrowserViewModel(rootURL: URL) -> FileBrowserViewModel {
    let fileBrowserViewModel = FileBrowserViewModel(rootURL: rootURL)
    return fileBrowserViewModel
  }
}

extension HamsterAppDependencyContainer: AppleCloudViewModelFactory {
  func makeAppleCloudViewModel() -> AppleCloudViewModel {
    return AppleCloudViewModel(settingsViewModel: settingsViewModel)
  }
}

extension HamsterAppDependencyContainer: AboutViewModelFactory {
  func makeAboutViewModel() -> AboutViewModel {
    return AboutViewModel()
  }
}

extension HamsterAppDependencyContainer: OpenSourceViewControllerFactory {
  func makeOpenSourceViewController() -> OpenSourceViewController {
    return OpenSourceViewController(openSourceViewModelFactory: self)
  }
}

extension HamsterAppDependencyContainer: OpenSourceViewModelFactory {
  func makeOpenSourceViewModel() -> OpenSourceViewModel {
    return OpenSourceViewModel()
  }
}

extension HamsterAppDependencyContainer: SubViewControllerFactory {
  public func makeRootController() -> MainViewController {
    let navigationController = MainViewController(mainViewModel: mainViewModel, subViewControllerFactory: self)
    return navigationController
  }

  public func makeSettingsViewController() -> SettingsViewController {
    let settingViewController = SettingsViewController(settingsViewModel: settingsViewModel)
    return settingViewController
  }

  func makeFinderViewController() -> FinderViewController {
    let finderViewController = FinderViewController(finderViewModelFactory: self, fileBrowserViewModelFactory: self)
    return finderViewController
  }

  func makeKeyboardSettingsViewController() -> KeyboardSettingsViewController {
    let keyboardSettingsViewController = KeyboardSettingsViewController(
      keyboardSettingsViewModel: keyboardSettingsViewModel,
      keyboardSettingsSubViewControllerFactory: self
    )
    return keyboardSettingsViewController
  }

  func makePreferencesViewController() -> PreferencesViewController {
    PreferencesViewController(preferencesViewModel: preferencesViewModel)
  }

  func makeAppleCloudViewController() -> AppleCloudViewController {
    let iCloudViewController = AppleCloudViewController(appleCloudViewModelFactory: self)
    return iCloudViewController
  }

  func makeBackupViewController() -> BackupViewController {
    let backupViewController = BackupViewController(backupViewModel: backupViewModel)
    return backupViewController
  }

  func makeAboutViewController() -> AboutViewController {
    let aboutViewController = AboutViewController(
      aboutViewModelFactory: self,
      openSourceViewControllerFactory: self
    )
    return aboutViewController
  }

  func makeCommonPhrasesViewController() -> CommonPhrasesViewController {
    CommonPhrasesViewController()
  }

  func makeCustomPhrasesViewController() -> CustomPhrasesViewController {
    CustomPhrasesViewController()
  }

  func makeClipboardSyncSettingsViewController() -> ClipboardSyncSettingsViewController {
    ClipboardSyncSettingsViewController(settingsViewModel: settingsViewModel)
  }

  func makePhrasesHubViewController() -> PhrasesHubViewController {
    PhrasesHubViewController(settingsViewModel: settingsViewModel)
  }

  func makePersonalDictionaryViewController() -> PersonalDictionaryViewController {
    PersonalDictionaryViewController()
  }

  func makeClipboardHistoryViewController() -> ClipboardHistoryViewController {
    ClipboardHistoryViewController()
  }

  func makeBackupHubViewController() -> BackupHubViewController {
    BackupHubViewController(settingsViewModel: settingsViewModel)
  }

  func makeVoiceSettingsViewController() -> VoiceSettingsViewController {
    VoiceSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  }
}
