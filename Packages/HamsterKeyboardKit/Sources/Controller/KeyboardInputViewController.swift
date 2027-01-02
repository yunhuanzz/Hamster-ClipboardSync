//
//  KeyboardViewController.swift
//  KeyboardKit
//
//  Created by Daniel Saidi on 2018-03-13.
//  Copyright © 2018-2023 Daniel Saidi. All rights reserved.
//

import Combine
import HamsterKit
import OSLog
import QiziT9Bridge
import UIKit

/// 常用语面板内编辑的输入路由 (2026-12-24): 编辑态开启时,
/// 本键盘全部上屏汇合点 (候选提交 insertTextPatch / 英文直输 /
/// 符号顶字 / 空格回车 / emoji / 语音 / 粘贴) 与无组字退格
/// 改写进编辑框, 不写宿主文档; 关闭即恢复。owner 令牌防
/// 面板已关、路由残留把正常打字写错地方: 只有持有令牌的
/// 面板能关自己的路由, 面板 deinit/关闭/切段都必须关。
enum QiziPhraseEditorRouter {
  private(set) static var owner: UUID?
  private static var insertSink: ((String) -> Void)?
  private static var deleteSink: (() -> Void)?
  private static var replaceWordSink: ((String) -> Void)?
  static var isActive: Bool { insertSink != nil }
  static func begin(owner: UUID, insert: @escaping (String) -> Void,
                    delete: @escaping () -> Void,
                    replaceWord: ((String) -> Void)? = nil) {
    self.owner = owner; insertSink = insert; deleteSink = delete
    replaceWordSink = replaceWord
  }
  static func end(owner: UUID) {
    guard self.owner == owner else { return }
    self.owner = nil; insertSink = nil; deleteSink = nil
    replaceWordSink = nil
  }
  /// true = 已路由进编辑框, 调用方不要再写文档。
  static func routeInsert(_ text: String) -> Bool {
    guard let insertSink, !text.isEmpty else { return false }
    insertSink(text); return true
  }
  /// 英文纠错点选: 替换编辑框尾部当前词 (已打前缀在编辑框里)。
  static func routeReplaceWord(_ text: String) -> Bool {
    guard let replaceWordSink else { return false }
    replaceWordSink(text); return true
  }
  static func routeDelete() -> Bool {
    guard let deleteSink else { return false }
    deleteSink(); return true
  }
}

/**
 This class extends `UIInputViewController` with KeyboardKit
 specific functionality.

 该类扩展了 `UIInputViewController` 的 KeyboardKit 特定功能。

 When you use KeyboardKit, simply inherit this class instead
 of `UIInputViewController` to extend your controller with a
 set of additional lifecycle functions, properties, services
 etc. such as ``viewWillSetupKeyboard()``, ``keyboardContext``
 and ``keyboardActionHandler``.

 当您使用 KeyboardKit 时，只需继承该类而非 `UIInputViewController` 类，
 即可使用一组附加的生命周期函数、属性、服务等来扩展您的控制器，
 例如 `viewWillSetupKeyboard()``、`keyboardContext`` 和 `keyboardActionHandler``。

 You may notice that KeyboardKit's own views use initializer
 parameters instead of environment objects. It's intentional,
 to better communicate the dependencies of each view.

 您可能会注意到，KeyboardKit 自己的视图使用初始化器参数而非环境对象。这是有意为之，以便更好地传达每个视图的依赖关系。
 */
open class KeyboardInputViewController: UIInputViewController, KeyboardController {
  /// 常用语补全点选上屏后, 文档变化会再触发一次 textDidChange:
  /// 那一次不重算补全 (否则刚插的短语尾巴, 如邮箱的 com, 可能
  /// 立刻又挂出另一条补全)。点选回调里置 true, 下次触发时消费掉。
  private var phraseCompletionSuppressNextTextChange = false

  // MARK: - View Controller Lifecycle ViewController 生命周期

  override open func viewDidLoad() {
    super.viewDidLoad()
    setupCombineRIMEInput()
    NotificationCenter.default.addObserver(
      forName: KeyboardToolbarView.didChangeToolSettingsNotification,
      object: nil, queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      self.refreshKeyboardFeedbackSettings()
      self.view.setNeedsLayout()
      self.view.layoutIfNeeded()
    }
    // PR-10 防 0xdead10cc: 扩展退后台立即落盘并关闭 QiziT9Core UserDB 文件句柄。
    NotificationCenter.default.addObserver(
      forName: NSNotification.Name.NSExtensionHostDidEnterBackground,
      object: nil, queue: .main
    ) { [weak self] _ in
      self?.rimeContext.flushUserDictionary()
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil, queue: .main
    ) { [weak self] _ in
      self?.rimeContext.flushUserDictionary()
    }
  }

  override open func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    TypingDiagnostics.startFrameMonitor()
    // PR-10: 弹出即对齐当前布局的引擎路由与模糊音/冻结设置，无需等 librime 异步启动完成。
    rimeContext.setActiveInputEngine(
      isNineGrid: keyboardContext.keyboardType.isChineseNineGrid)
    rimeContext.refreshQiziT9Settings()
    setupRIME()
    keyboardContext.reloadHamsterConfigurationIfChanged()
    refreshKeyboardFeedbackSettings()
    viewWillSetupKeyboard()
    viewWillSyncWithContext()

    ClipboardSyncService.shared.syncOnKeyboardAppear()

    view.window?.gestureRecognizers?.forEach {
      $0.delaysTouchesBegan = false
    }
  }

  override open func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
  }

  override open func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    TypingDiagnostics.stopFrameMonitor()
    VoiceDictationController.detachIfInitialized()
    dismissClearAllConfirmation(animated: false)
    keyboardContext.resetKeyboardNavigationStack()
    TestRecorder.shared.recordOp(
      ["type": "keyboardDismiss"],
      call: "viewWillDisappear", context: rimeContext) {}
    TestRecorder.shared.flush()
    // 键盘收起立即落盘用户词典 (P1-3 & PR-10): 防止挂起期间持有文件锁触发 0xdead10cc。
    rimeContext.flushUserDictionary()
  }

  open func commitVoiceText(_ text: String) {
    guard !text.isEmpty else { return }
    rimeContext.performOrderedMainOperation { [weak self] in
      self?.commitVoiceTextNow(text)
    }
  }

  private func commitVoiceTextNow(_ text: String) {
    invalidateUndoDeleteSnapshot()
    if rimeContext.isQiziT9Active {
      if !rimeContext.userInputKey.isEmpty {
        if keyboardContext.enableEmbeddedInputMode {
          Self.clearEmbeddedMarkedText(on: textDocumentProxy)
        }
        if let toppedText = rimeContext.handleQiziT9ForceCommit() {
          rimeContext.resetCommitText()
          if !QiziPhraseEditorRouter.routeInsert(toppedText) {
            textDocumentProxy.insertText(toppedText)
          }
        }
      }
      rimeContext.clearQiziT9UndoHistory()
      if QiziPhraseEditorRouter.routeInsert(text) { return }
      textDocumentProxy.insertText(text)
      performTextContextSync()
      return
    }
    if !rimeContext.userInputKey.isEmpty {
      if keyboardContext.enableEmbeddedInputMode {
        textDocumentProxy.setMarkedText("", selectedRange: NSMakeRange(0, 0))
      }
      let toppedText = keyboardContext.swipePaging
        ? rimeContext.firstEngineSuggestion?.text
        : rimeContext.rimeContext?.commitTextPreview
      if let toppedText {
        rimeContext.recordDirectCommit(text: toppedText)
        if !QiziPhraseEditorRouter.routeInsert(toppedText) {
          textDocumentProxy.insertText(toppedText)
        }
        TestRecorder.shared.noteCommitted(toppedText)
      }
      TestRecorder.shared.recordOp(
        ["type": "commit", "source": "voice", "text": text],
        call: "commitVoiceTextNow", context: rimeContext) {
        rimeContext.reset()
      }
    }
    if QiziPhraseEditorRouter.routeInsert(text) { return }
    TestRecorder.shared.noteCommitted(text)
    textDocumentProxy.insertText(text)
    performTextContextSync()
  }

  override open func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // Logger.statistics.debug("KeyboardInputViewController: viewDidLayoutSubviews()")
    keyboardContext.syncAfterLayout(with: self)
  }

  override open func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    // Logger.statistics.info("controller traitCollectionDidChange()")
    super.traitCollectionDidChange(previousTraitCollection)
    viewWillSyncWithContext()
  }

  /// 内存回收（Wave 0 / P0-3）：清理可重算的 Swift 影子/容错/豁免/常用语缓存，
  /// 并通知 C++ librime 释放词典查询状态缓存；不重启 RIME，不丢失学习数据。
  override open func didReceiveMemoryWarning() {
    super.didReceiveMemoryWarning()
    rimeContext.clearTransientCachesForMemoryWarning()
  }

  // MARK: - Keyboard View Controller Lifecycle

  /**
   This function is called whenever the keyboard view must
   be created or updated.

   每当必须创建或更新键盘视图时，都会调用该函数。

   This will by default set up a ``KeyboardRootView`` as the
   main view, but you can override it to use a custom view.

   默认情况下，这将设置一个 "KeyboardRootView"（系统键盘）作为主视图，但你可以覆盖它以使用自定义视图。
   */

  open func viewWillSetupKeyboard() {
    // 底行按宿主字段排 (@/. 只在邮箱框): 建视图前先把
    // context 的 proxy 指到当前宿主, 否则 layout provider
    // 读到的是旧字段/预览 proxy 的 keyboardType。
    keyboardContext.textDocumentProxy = textDocumentProxy
    // 每次弹出都新建根视图, 旧根视图不摘会叠在下面继续
    // 订阅字段变化并重建隐藏键盘, 还占内存: 只留最新一个。
    view.subviews.compactMap { $0 as? KeyboardRootView }.forEach { $0.removeFromSuperview() }
    let keyboardRootView = KeyboardRootView(
      keyboardLayoutProvider: keyboardLayoutProvider,
      appearance: keyboardAppearance,
      actionHandler: keyboardActionHandler,
      keyboardContext: keyboardContext,
      calloutContext: calloutContext,
      rimeContext: rimeContext
    )

    // 设置键盘的View
    keyboardRootView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(keyboardRootView)
    NSLayoutConstraint.activate([
      keyboardRootView.topAnchor.constraint(equalTo: view.topAnchor),
      keyboardRootView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      keyboardRootView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      keyboardRootView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])
    // 新根视图已按当前字段排好底行: 记基线, 之后签名
    // 再变才是真切换, 必须重排。
    keyboardContext.noteHostFieldType(
      keyboardType: textDocumentProxy.keyboardType,
      returnKeyType: textDocumentProxy.returnKeyType,
      isBaseline: true)
  }

  deinit {
    view.subviews.forEach { $0.removeFromSuperview() }
  }

  /**
   This function is called whenever the controller must be
   synced with its ``keyboardContext``.

   每当 controller 必须与其 ``keyboardContext`` 同步时，就会调用此函数。

   This will by default sync with keyboard contexts if the
   ``isContextSyncEnabled`` is `true`. You can override it
   to customize syncing or sync with more contexts.

   如果 ``isContextSyncEnabled`` 为 `true`，默认情况下将与 KeyboardContext 同步。
   你可以覆盖它以自定义同步或与更多上下文同步。
   */
  open func viewWillSyncWithContext() {
    keyboardContext.sync(with: self)
    keyboardTextContext.sync(with: self)
  }

  // MARK: - Combine

  var cancellables = Set<AnyCancellable>()

  // MARK: - Properties

  /**
   The original text document proxy that was used to start
   the keyboard extension.

   用于启动键盘扩展程序的原生文本文档代理。

   This stays the same even if a ``textInputProxy`` is set,
   which makes ``textDocumentProxy`` return the custom one
   instead of the original one.

   即使设置了 ``textInputProxy`` 也不会改变，这将使 ``textDocumentProxy`` 返回自定义的文档，而不是原始文档。
   */
  open var mainTextDocumentProxy: UITextDocumentProxy {
    super.textDocumentProxy
  }

  /**
   The text document proxy to use, which can either be the
   original text input proxy or the ``textInputProxy``, if
   it is set to a custom value.

   要使用的 document proxy，可以是原生的文本输入代理，也可以是 ``textInputProxy``（如果设置为自定义值）。
   */
  override open var textDocumentProxy: UITextDocumentProxy {
//    textInputProxy ?? mainTextDocumentProxy
    mainTextDocumentProxy
  }

  /**
   A custom text input proxy to which text can be routed.

   自定义文本输入代理，可将文本传送到该代理。

   Setting the property makes ``textDocumentProxy`` return
   the custom proxy instead of the original one.

   设置该属性可使 ``textDocumentProxy`` 返回自定义代理，而不是原始代理。
   */
//  public var textInputProxy: TextInputProxy? {
//    didSet { viewWillSyncWithContext() }
//  }

  // MARK: - Observables

  /**
   The default, observable autocomplete context.

   默认的、可观察的自动完成上下文。

   This context is used as global state for the keyboard's
   autocomplete, e.g. the current suggestions.

   该上下文用作键盘自动完成的全局状态，例如当前建议。
   */
  public lazy var autocompleteContext = AutocompleteContext()

  /**
   The default, observable callout context.

   默认的可观察呼出上下文。

   This is used as global state for the callouts that show
   the currently typed character.

   这将作为显示当前键入字符的呼出的全局状态。
   */
  public lazy var calloutContext = KeyboardCalloutContext(
    action: ActionCalloutContext(
      actionHandler: keyboardActionHandler,
      actionProvider: calloutActionProvider
    ),
    input: InputCalloutContext(
      isEnabled: UIDevice.current.userInterfaceIdiom == .phone)
  )

  /**
   The default, observable dictation context.

   默认的, 可观测听写上下文。

   This is used as global dictation state and will be used
   to communicate between an app and its keyboard.

   这是全局听写状态，将用于应用程序与其键盘之间的通信。
   */
  // public lazy var dictationContext = DictationContext()

  /**
   The default, observable keyboard context.

   默认的, 可观察键盘上下文。

   This is used as global state for the keyboard's overall
   state and configuration like locale, device, screen etc.

   这是键盘整体状态和配置（如本地、设备、屏幕等）的全局状态。
   */
  public lazy var keyboardContext = KeyboardContext(controller: self)

  /**
   The default, observable feedback settings.

   默认的，可观察的反馈设置。

   This property is used as a global configuration for the
   keyboard's feedback, e.g. audio and haptic feedback.

   该属性用作键盘反馈（如音频和触觉反馈）的全局配置。
   */
  public lazy var keyboardFeedbackSettings: KeyboardFeedbackSettings = buildKeyboardFeedbackSettings()

  /// 按当前 hamsterConfiguration 算出震动/声音设置 (与旧 lazy 闭包同一算法)。
  /// (第 14 轮第 2 项: 抽出来, 供 viewWillAppear 的刷新复用, 并打日志;
  /// 震动失效时, 下次出现可从日志直接看出是配置没读到、开关关了、还是
  /// 开着却不震。)
  func buildKeyboardFeedbackSettings() -> KeyboardFeedbackSettings {
    let configMissing = keyboardContext.hamsterConfiguration == nil
    let enableAudio = keyboardContext.hamsterConfiguration?.keyboard?.enableKeySounds ?? false
    let enableHaptic = keyboardContext.hamsterConfiguration?.keyboard?.enableHapticFeedback ?? true
    let hapticFeedbackIntensity = keyboardContext.hamsterConfiguration?.keyboard?.hapticFeedbackIntensity ?? 1
    let hapticFeedback = HapticIntensity(rawValue: hapticFeedbackIntensity)?.hapticFeedback() ?? .mediumImpact
    Logger.statistics.info("keyboard feedback settings: configMissing \(configMissing), enableAudio \(enableAudio), enableHaptic \(enableHaptic), intensity \(hapticFeedbackIntensity)")
    return KeyboardFeedbackSettings(
      audioConfiguration: enableAudio ? .enabled : .noFeedback,
      hapticConfiguration: enableHaptic ? .init(
        tap: hapticFeedback,
        doubleTap: hapticFeedback,
        longPress: hapticFeedback,
        longPressOnSpace: hapticFeedback,
        repeat: .selectionChanged
      ) : .noFeedback
    )
  }

  /// 每次键盘出现时刷新震动/声音设置 (第 14 轮第 2 项)。
  /// 机制: keyboardFeedbackSettings 是 class (ObservableObject), 反馈
  /// handler 持有同一对象, 原地改 @Published 配置立即生效, 不用重建
  /// handler。只在配置确实变了时才写, 平时零影响。
  /// 触发场景: 扩展进程启动瞬间 plist 还没就位 (部署换文件窗口期) 时
  /// 配置读不到, 设置被缓存为 .noFeedback 且永不重试——这次刷新会先
  /// 重读 plist, 再把算出来的设置写回去, 震动随键盘下次弹出恢复。
  func refreshKeyboardFeedbackSettings() {
    if keyboardContext.hamsterConfiguration == nil {
      keyboardContext.reloadHamsterConfiguration()
    }
    let fresh = buildKeyboardFeedbackSettings()
    if keyboardFeedbackSettings.hapticConfiguration != fresh.hapticConfiguration
      || keyboardFeedbackSettings.audioConfiguration != fresh.audioConfiguration {
      Logger.statistics.info("keyboard feedback settings changed, refreshing in place")
      keyboardFeedbackSettings.hapticConfiguration = fresh.hapticConfiguration
      keyboardFeedbackSettings.audioConfiguration = fresh.audioConfiguration
    }
    // 开关切换/键盘弹出立刻清触感档案失败退避 + 档案缓存
    // (270): 切换当场生效, 不被上一次 CoreHaptics 失败的
    // 5 秒退避或 2 秒档案缓存延迟; 本函数两个入口
    // (viewWillAppear、工具栏 didChangeToolSettings 通知)
    // 都覆盖, handler 持有同一 settings 对象原地刷新。
    QiziHapticProfile.resetBackoff()
    // 键盘出现时预热按键震动 generator, 第一键就不迟到
    // (之后每键 trigger 都会再 prepare 下一键)。
    keyboardFeedbackSettings.hapticConfiguration.tap.prepare()
  }

  /**
   The default, observable keyboard text context.

   默认的、可观察到的键盘文本上下文。

   This is used as global state to let you observe text in
   the ``textDocumentProxy``.

   这将作为全局状态，让您观察 ``textDocumentProxy`` 中的文本。
   */
  public lazy var keyboardTextContext = KeyboardTextContext()

  // MARK: - Services

  /**
   The autocomplete provider that is used to provide users
   with autocomplete suggestions.

   用于向用户提供自动完成建议的自动完成 provider。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var autocompleteProvider: AutocompleteProvider = EnglishSpellcheckAutocompleteProvider()

  /**
   The callout action provider that is used to provide the
   keyboard with secondary callout actions.

   用于为键盘提供辅助呼出操作的呼出操作 provider。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var calloutActionProvider: CalloutActionProvider = StandardCalloutActionProvider(
    keyboardContext: keyboardContext
  ) {
    didSet { refreshProperties() }
  }

  /**
   The input set provider that is used to define the input
   keys of the keyboard.

   输入集提供程序，用于定义键盘的输入键。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var inputSetProvider: InputSetProvider = StandardInputSetProvider(
    keyboardContext: keyboardContext
  ) {
    didSet { refreshProperties() }
  }

  /**
   The action handler that will be used by the keyboard to
   handle keyboard actions.

   用于处理按键 action 的 action 处理程序。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardActionHandler: KeyboardActionHandler = StandardKeyboardActionHandler(
    controller: self,
    keyboardContext: keyboardContext,
    rimeContext: rimeContext,
    keyboardBehavior: keyboardBehavior,
    autocompleteContext: autocompleteContext,
    keyboardFeedbackHandler: keyboardFeedbackHandler,
    spaceDragGestureHandler: SpaceCursorDragGestureHandler(
      feedbackHandler: keyboardFeedbackHandler,
      sensitivity: .custom(points: keyboardContext.hamsterConfiguration?.swipe?.spaceDragSensitivity ?? 5),
      action: { [weak self] in
        guard let self = self else { return }
        let offset = self.textDocumentProxy.spaceDragOffset(for: $0)
        self.adjustTextPosition(byCharacterOffset: offset ?? $0)
      }
    )
  ) {
    didSet { refreshProperties() }
  }

  /**
   The appearance that is used to customize the keyboard's
   design, such as its colors, fonts etc.

   用于自定义键盘的外观，如颜色、字体等。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardAppearance: KeyboardAppearance = StandardKeyboardAppearance(keyboardContext: keyboardContext)

  /**
   The behavior that is used to determine how the keyboard
   should behave when certain things happen.

   用于确定在某些事情发生时键盘应表现的行为。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardBehavior: KeyboardBehavior = StandardKeyboardBehavior(keyboardContext: keyboardContext)

  /**
   The feedback handler that is used to trigger haptic and
   audio feedback.

   用于触发触觉和音频反馈的反馈处理程序。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardFeedbackHandler: KeyboardFeedbackHandler = StandardKeyboardFeedbackHandler(settings: keyboardFeedbackSettings)

  /**
   This keyboard layout provider that is used to setup the
   complete set of keys and their layout.

   此键盘布局 provider 用于设置整套键盘按键及其布局。

   You can replace this with a custom implementation.

   您可以用自定义实现来替代它。
   */
  public lazy var keyboardLayoutProvider: KeyboardLayoutProvider = StandardKeyboardLayoutProvider(
    keyboardContext: keyboardContext,
    inputSetProvider: inputSetProvider
  )

  /**
   RIME 引擎上下文
   */
  public lazy var rimeContext: RimeContext = {
    let context = RimeContext()
    context.alignGenerationsWithPipeline()
    return context
  }()

  // MARK: - Text And Selection, Implementations UITextInputDelegate

  /// PR-10: 自身提交/撤销回声保护窗，防止刚上屏瞬间系统回声清空单步撤销历史。
  private var qiziCommitEchoGraceUntil: TimeInterval = 0
  private var lastQiziDocumentIdentifier: UUID?

  private func clearQiziUndoHistoryIfExternalChange() {
    guard let currentDocId = QiziT9SafeDocumentIdentifier(textDocumentProxy) else {
      return
    }
    if let lastId = lastQiziDocumentIdentifier, lastId != currentDocId {
      lastQiziDocumentIdentifier = currentDocId
      qiziCommitEchoGraceUntil = 0
      rimeContext.clearQiziT9UndoHistory()
      return
    }
    lastQiziDocumentIdentifier = currentDocId
    if ProcessInfo.processInfo.systemUptime > qiziCommitEchoGraceUntil {
      rimeContext.clearQiziT9UndoHistory()
    }
  }

  /// 当文档中的选择即将发生变化时，通知输入委托。
  override open func selectionWillChange(_ textInput: UITextInput?) {
    super.selectionWillChange(textInput)
    clearQiziUndoHistoryIfExternalChange()
    resetAutocomplete()
    keyboardContext.noteHostFieldType(
      keyboardType: textDocumentProxy.keyboardType,
      returnKeyType: textDocumentProxy.returnKeyType)
  }

  /// 当文档中的选择发生变化时，通知输入委托。
  override open func selectionDidChange(_ textInput: UITextInput?) {
    super.selectionDidChange(textInput)
    clearQiziUndoHistoryIfExternalChange()
    resetAutocomplete()
    keyboardContext.noteHostFieldType(
      keyboardType: textDocumentProxy.keyboardType,
      returnKeyType: textDocumentProxy.returnKeyType)
  }

  /// 当 Document 中的 text 即将发生变化时，通知输入委托。
  /// - parameters:
  ///   * textInput: 采用 UITextInput 协议的文档实例。
  override open func textWillChange(_ textInput: UITextInput?) {
    super.textWillChange(textInput)
    clearQiziUndoHistoryIfExternalChange()

    // fix: 键盘跟随环境显示数字键盘
    if let keyboardType = textDocumentProxy.keyboardType, keyboardType.isNumberType {
      keyboardContext.setKeyboardType(.numericNineGrid)
    }

    keyboardContext.noteHostFieldType(
      keyboardType: textDocumentProxy.keyboardType,
      returnKeyType: textDocumentProxy.returnKeyType)
    if keyboardContext.textDocumentProxy === textDocumentProxy { return }
    keyboardContext.textDocumentProxy = textDocumentProxy
  }

  /// 当 Document 中的 text 发生变化时，通知输入委托。
  /// - parameters:
  ///   * textInput: 采用 UITextInput 协议的文档实例。
  override open func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    keyboardContext.noteHostFieldType(
      keyboardType: textDocumentProxy.keyboardType,
      returnKeyType: textDocumentProxy.returnKeyType)
//    performAutocomplete()
//    performTextContextSync()
//    tryChangeToPreferredKeyboardTypeAfterTextDidChange()

    // fix: 输出栏点击右侧x形按钮后, 输入法候选栏内容没有跟随输入栏一同清空
    if !self.textDocumentProxy.hasText {
      // 记录器钩子 11/12: 文档被清空连带清组字, 记 clear
      // (无组字时 recordOp 仍记步, 对比器按 op 序列对齐;
      // 频繁空文档回调由 hasText 守卫天然限频)。
      if !self.rimeContext.userInputKey.isEmpty {
        TestRecorder.shared.recordOp(
          ["type": "clear", "source": "documentEmpty"],
          call: "textDidChange", context: rimeContext) {
          self.rimeContext.reset()
        }
      } else {
        self.rimeContext.reset()
      }
    }

    // 常用语补全 (英文/数字键盘): 打字不走 RIME, userInputKey 为空,
    // 按光标前连续的字母/数字串查常用语前缀, 挂进候选栏。
    updatePhraseCompletionForDirectInput()

    // 英文纠错 (第 15 轮第 2 项 b): 只在英文 26 键下跑 UITextChecker;
    // 中文键盘走 RIME, 绝不进这里——中文词一旦当成英文查, 会被当成错词,
    // 下一个空格就会把中文词换成英文 guess。放 textDidChange 而不是按键
    // 处理, 是因为删字/粘贴也走这里, 一处覆盖全部。
    if keyboardContext.keyboardType.isAlphabetic {
      performAutocomplete()
    }

    // 撤回快照的兜底失效 (选词/粘贴/外部改动后文档变了, 各入口的
    // 直接失效没覆盖到的情况): 删除刚完成时光标前是空的; 若光标前
    // 出现了与快照不同的文字, 说明是删除之后的改动, 快照作废。
    // 进行中标志 + 0.3s 宽限期挡住删除批次自己的回声 (回声到达时
    // 光标前仍是空的, 本来也不会误判, 标志是双保险)。
    if !isPerformingSwipeDelete, let snapshot = undoDeleteSnapshot, !snapshot.isEmpty {
      let before = textDocumentProxy.documentContextBeforeInput ?? ""
      if !before.isEmpty && before != snapshot {
        invalidateUndoDeleteSnapshot()
      }
    }
  }

  /// 直输键盘判定: 字母/数字不进 RIME 组字、直接上屏的键盘,
  /// 常用语补全只能走 textDidChange 直输路 (不走 syncContext)。
  /// 补全触发与切键盘清理共用同一判定, 否则两边口径不一。
  /// 覆盖三种情况:
  /// - .alphabetic 英文键盘 (字母直接上屏);
  /// - 数字键盘 (type.isNumber: .numeric / .chineseNumeric /
  ///   .numericNineGrid; 123 页是 .chineseNumeric, 不是 .numeric);
  /// - 中/英切换后的 asciiMode: hamster.yaml 里
  ///   displayChineseEnglishSwitchButton: false, layout 的中英切换键
  ///   是关的, 中英切换是空格上滑 shortcut (#中英切换), 只切
  ///   asciiMode 不切键盘类型 (类型仍是 .chinese / .chineseNineGrid),
  ///   字母经 RIME 直接上屏、不组字。#43 只认 .alphabetic/.numeric,
  ///   所以英文直输完全没进过补全, 这就是 Bug B 英文不触发的原因。
  private func isDirectInputKeyboard(_ type: KeyboardType) -> Bool {
    type.isAlphabetic || type.isNumber || rimeContext.asciiMode
  }

  /// 英文/数字键盘的常用语补全触发。调用点有四处, 互为备份 (幂等):
  /// textDidChange、insertTextPatch 末尾 (数字键 insertSymbol 与
  /// 英文 asciiMode 提交都走这里)、insertText 的 .alphabetic 分支、
  /// deleteBackward 无组字分支。只靠 textDidChange 在真机上不触发
  /// (build #44 回归: 类型判定修对了, 但补全始终出不来; 九宫格拼音
  /// 走 RIME syncContext 不受影响), 所以插入/删除后同步触发一次,
  /// 直接读刚写完的文档, 不依赖 textDidChange 是否回调。
  /// 数字键盘 (123 页 = .chineseNumeric / .numericNineGrid, 不是
  /// .numeric) 按光标前连续数字查; 英文直输 (.alphabetic, 或中文键盘
  /// 中/英切换后的 asciiMode) 按光标前连续字母查 (字面或拼音前缀)。
  /// 中文键盘走 RIME syncContext, 不进这里。输入为空或无匹配时清掉
  /// 之前挂的补全 (退格删回前缀内仍会继续显示)。
  private func updatePhraseCompletionForDirectInput() {
    if phraseCompletionSuppressNextTextChange {
      phraseCompletionSuppressNextTextChange = false
      return
    }
    // 有中文组字进行时候选栏归 syncContext 管, 这里不碰
    // (如 26 键组字中切到 123 页又敲数字, 拼音候选不能丢)。
    // 有引擎积压时 userInputKey 是旧值, 同样不碰,
    // 排空后的 syncContext 会重算补全。
    guard rimeContext.userInputKey.isEmpty,
          !rimeContext.hasPendingEngineWork else { return }
    let type = keyboardContext.keyboardType
    if type.isNumber {
      let typed = PhraseAutocomplete.trailingDigits(in: textDocumentProxy.documentContextBeforeInput ?? "")
      rimeContext.updatePhraseCompletionForDirectInput(typedInput: typed, kind: .digits)
    } else if isDirectInputKeyboard(type) {
      let typed = PhraseAutocomplete.trailingLetters(in: textDocumentProxy.documentContextBeforeInput ?? "")
      rimeContext.updatePhraseCompletionForDirectInput(typedInput: typed, kind: .latin)
    }
  }

  // MARK: - Implementations KeyboardController

  open func adjustTextPosition(byCharacterOffset offset: Int) {
    rimeContext.clearQiziT9UndoHistory()
    textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
  }

  open func deleteBackward() {
    // 一致性测试记录器钩子 8/9: 退格 op 在 VC 入口记
    // (删文档分支不经 RimeContext.deleteBackward)。
    TestRecorder.shared.beginOp(
      ["type": "backspace"],
      call: "KeyboardInputViewController.deleteBackward",
      args: [:], context: rimeContext)
    defer { TestRecorder.shared.endOp() }
    // 有引擎积压时整个退格决策排到按键之后: 删组字
    // 还是删文档以排空后的真实状态判定 (如空格刚
    // 提交完的退格应删文档字, 不是对空组字退格)。
    rimeContext.performOrderedMainOperation { [weak self] in
      self?.deleteBackwardNow()
    }
  }

  private func deleteBackwardNow() {
    invalidateUndoDeleteSnapshot()
    // PR-10: 九键完全路由至 QiziT9Core 退格状态机（选短词退格回拼音、删键、上屏退格撤销）。
    if rimeContext.isQiziT9Active {
      if !rimeContext.userInputKey.isEmpty || rimeContext.canUndoLastQiziCommit() {
        let effect = rimeContext.handleQiziT9Backspace()
        if effect != .passThroughBackspace {
          return
        }
      }
      rimeContext.clearQiziT9UndoHistory()
    }
    guard !rimeContext.userInputKey.isEmpty else {
      if QiziPhraseEditorRouter.routeDelete() { return }
      let beforeInput = self.textDocumentProxy.documentContextBeforeInput ?? ""
      rimeContext.noteBackspaceBeforeDelete(beforeInput: beforeInput)
      let afterInput = self.textDocumentProxy.documentContextAfterInput ?? ""
      let deletedLastCommit = rimeContext.lastCommit.map { beforeInput.hasSuffix($0.text) } ?? false
      TestRecorder.shared.noteDocumentDeleteBackward()
      let text = String(beforeInput.suffix(1) + afterInput.prefix(1))
      if keyboardContext.cursorBackOfSymbols(key: text) {
        self.textDocumentProxy.adjustTextPosition(byCharacterOffset: 1)
        self.textDocumentProxy.deleteBackward(times: 2)
      } else {
        textDocumentProxy.deleteBackward(range: keyboardBehavior.backspaceRange)
      }
      if deletedLastCommit {
        _ = rimeContext.undoLastCommit()
      }
      updatePhraseCompletionForDirectInput()
      return
    }

    // 26 键 librime 退格处理
    rimeContext.deleteBackward()
  }

  open func deleteBackward(times: Int) {
    textDocumentProxy.deleteBackward(times: times)
  }

  /// 上滑回退整段删除的撤回快照 (单级、仅内存、键盘会话内有效)。
  /// 删除前取光标前文本; 上限 undoDeleteSnapshotMaxCharacters 字,
  /// 超了截断存最后这么多字, 恢复时照样插回截断后的内容。
  /// 只在上滑整段删除后出现; 普通点按退格不触发 (deleteBackward
  /// 不写它)。新的上滑整段删除替换旧快照。
  /// 与 round 14 的 undoLastCommit (RIME 学习层: 退格删掉刚上屏的
  /// 词时取消学习) 互不干扰: 恢复走 insertPastedText 直接写文档,
  /// 不经过 RIME, 也不读写 lastCommit; 全删完后光标前是空的,
  /// deleteBackward 的 hasSuffix(lastCommit) 判定也不会误触。
  static let undoDeleteSnapshotMaxCharacters = 10000

  /// 撤回快照变化通知 (userInfo["text"]: 快照文本; 无快照时无该键)。
  /// 工具栏据此展示/收掉临时撤回图标。
  static let didChangeUndoDeleteSnapshotNotification = Notification.Name("KeyboardInputViewController.didChangeUndoDeleteSnapshotNotification")

  /// 当前撤回快照 (nil 表示没有可撤回的删除)。
  private(set) var undoDeleteSnapshot: String?

  /// 整段删除的代数: 新的上滑删除 / 恢复操作使旧批次停下来
  /// (deleteTextBeforeCursorBatch 每次进入都比对, 不一致即返回)。
  private var undoDeleteGeneration = 0

  /// 整段删除进行中 (批次串行删除时为 true, 删完后 0.3s 宽限期
  /// 内也为 true): textDidChange 兜底在此期间不失效快照,
  /// 避免删除批次自己的回声把快照清掉。
  private var isPerformingSwipeDelete = false

  /// 「清空内容」气泡 (上滑/长按回退键, build-105 反馈):
  /// 手指未抬起时展示, 不拦截触摸 (手指由按键触摸层跟踪),
  /// 滑到气泡上高亮、松手确认, 滑出松手取消。无超时/点按逻辑。
  private var clearAllBubbleView: UIView?
  private var clearAllBubbleGlass: UIView?
  private var clearAllBubbleIcon: UIImageView?
  private var clearAllBubbleLabel: UILabel?
  private var clearAllBubbleHighlighted = false

  /// 删除前取快照并发布 (有文本才换快照; 光标前已空时不碰旧快照,
  /// 新的删除什么都没删, 旧的撤回仍有效)。
  private func takeUndoDeleteSnapshot() {
    undoDeleteGeneration += 1
    let before = textDocumentProxy.documentContextBeforeInput ?? ""
    guard !before.isEmpty else { return }
    undoDeleteSnapshot = String(before.suffix(Self.undoDeleteSnapshotMaxCharacters))
    isPerformingSwipeDelete = true
    postUndoDeleteSnapshotChanged()
  }

  /// 清掉快照并发布 (恢复 / 失效入口共用; 已空时不发通知)。
  open func invalidateUndoDeleteSnapshot() {
    guard undoDeleteSnapshot != nil else { return }
    undoDeleteSnapshot = nil
    postUndoDeleteSnapshotChanged()
  }

  /// 把快照文本原样插回光标处 (走 insertPastedText, 不经过 RIME),
  /// 然后清掉快照。恢复操作使进行中的旧删除批次停下来 (代数+1)。
  open func restoreDeletedTextBeforeCursor() {
    guard let snapshot = undoDeleteSnapshot, !snapshot.isEmpty else { return }
    undoDeleteGeneration += 1
    undoDeleteSnapshot = nil
    postUndoDeleteSnapshotChanged()
    insertPastedText(snapshot)
  }

  /// 发布快照变化通知 (工具栏的临时撤回图标据此显隐)。
  private func postUndoDeleteSnapshotChanged() {
    let userInfo: [AnyHashable: Any] = undoDeleteSnapshot.map { ["text": $0] } ?? [:]
    NotificationCenter.default.post(
      name: Self.didChangeUndoDeleteSnapshotNotification,
      object: self, userInfo: userInfo)
  }

  /// 整段删除收尾: 0.3s 宽限期后把进行中标志清掉, 期间
  /// textDidChange 的回声不失效快照。宽限期按代数认领,
  /// 新的删除开始后旧定时器不再清标志。
  private func finishSwipeDelete() {
    let generation = undoDeleteGeneration
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
      guard let self = self, self.undoDeleteGeneration == generation else { return }
      self.isPerformingSwipeDelete = false
    }
  }

  /// 上滑回退键: 删除光标前的全部文字, 光标后的文字保留,
  /// 光标停在剩余文字的开头 (被删与保留的分界处)。
  /// 先重置 RIME (清空候选/输入状态), 再分批删光标前的文字,
  /// 每批最多 100 字, 用 main.async 串行, 避免一次删除过长阻塞键盘。
  /// 光标在文末时等同于清空全部; 光标在文首时不删除任何文字。
  open func deleteTextBeforeCursor() {
    rimeContext.performOrderedMainOperation { [weak self] in
      self?.deleteTextBeforeCursorNow()
    }
  }

  private func deleteTextBeforeCursorNow() {
    takeUndoDeleteSnapshot()
    TestRecorder.shared.recordOp(
      ["type": "clear", "source": "deleteTextBeforeCursor"],
      call: "deleteTextBeforeCursorNow", context: rimeContext) {
      rimeContext.reset()
    }
    deleteTextBeforeCursorBatch(remainingAttempts: 100, generation: undoDeleteGeneration)
  }


  // MARK: - 上滑/长按回退「清空内容」气泡 (build-105 反馈)

  /// 手指未抬起时弹气泡: 红色 trash + 「清空内容」真胶囊,
  /// 真液态玻璃 (build-109 PART C: 旧版不透明键帽色垫在玻璃
  /// 下, 玻璃采不到下层内容, 看着是平涂——用户明确指出;
  /// 新版气泡透明, 玻璃直接采样按键, 无玻璃回落薄材质)。
  /// 气泡不接收触摸——手指跟踪在按键层, 这里只管展示/高亮/收尾。
  /// 光标前确知为空且无组字时不弹 (返回 nil, 按键层不认领手势)。
  open func beginClearAllBubble() -> CGRect? {
    if let before = textDocumentProxy.documentContextBeforeInput,
       before.isEmpty, rimeContext.userInputKey.isEmpty,
       !rimeContext.hasPendingEngineWork {
      return nil
    }
    dismissClearAllConfirmation(animated: false)
    let dark = keyboardContext.hasDarkColorScheme

    let bubble = UIView()
    bubble.isUserInteractionEnabled = false
    bubble.accessibilityLabel = "清空内容"
    bubble.backgroundColor = .clear
    bubble.layer.cornerCurve = .continuous
    bubble.layer.shadowColor = UIColor.black.cgColor
    bubble.layer.shadowOpacity = dark ? 0.35 : 0.14
    bubble.layer.shadowRadius = 10
    bubble.layer.shadowOffset = CGSize(width: 0, height: 3)

    let bubbleSize = CGSize(width: 132, height: 44)
    bubble.layer.cornerRadius = bubbleSize.height / 2

    // 玻璃卡背景 (真玻璃/材质回落/高光边, QiziGlass 统一)。
    clearAllBubbleGlass = QiziGlass.installCardBackground(
      in: bubble, cornerRadius: bubbleSize.height / 2)

    let icon = UIImageView(image: QiziIcons.image(QiziIcons.trash, size: 18))
    icon.tintColor = .systemRed
    let label = UILabel()
    label.text = "清空内容"
    label.font = .systemFont(ofSize: 16)
    label.textColor = .systemRed
    let stack = UIStackView(arrangedSubviews: [icon, label])
    stack.axis = .horizontal
    stack.spacing = 6
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    bubble.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: bubble.centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: bubble.centerYAnchor),
    ])

    // 定位: 回退键正上方 6pt, 右缘与回退键对齐并钳制在键盘内;
    // 找不到回退键 (符号键盘底栏等) 时贴右上角工具栏下方。
    var origin = CGPoint(x: view.bounds.width - bubbleSize.width - 12, y: 6)
    if let backspace = findBackspaceButton(in: view) {
      let keyFrame = backspace.convert(backspace.bounds, to: view)
      origin.x = min(max(keyFrame.maxX - bubbleSize.width, 8),
                     view.bounds.width - bubbleSize.width - 8)
      origin.y = max(keyFrame.minY - bubbleSize.height - 6, 4)
    }
    bubble.frame = CGRect(origin: origin, size: bubbleSize)
    view.addSubview(bubble)
    clearAllBubbleView = bubble
    clearAllBubbleIcon = icon
    clearAllBubbleLabel = label
    clearAllBubbleHighlighted = false

    // 弹出动画: 弹簧 0.22s, 锚点在气泡下缘 (从回退键方向
    // 长出来); 减弱动态效果时只淡入。
    if UIAccessibility.isReduceMotionEnabled {
      bubble.alpha = 0
      UIView.animate(withDuration: 0.18) { bubble.alpha = 1 }
    } else {
      bubble.alpha = 0
      bubble.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        .translatedBy(x: 0, y: bubbleSize.height * 0.18)
      UIView.animate(withDuration: 0.22, delay: 0,
                     usingSpringWithDamping: 0.78, initialSpringVelocity: 0.6,
                     options: [.allowUserInteraction]) {
        bubble.alpha = 1
        bubble.transform = .identity
      }
    }
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    return view.convert(bubble.frame, to: nil)
  }

  /// 手指位置 (窗口坐标) 更新高亮: 在气泡上 (含 8pt 容差)
  /// 气泡变红底白字并微放大, 滑出恢复。返回是否在气泡上。
  open func updateClearAllBubble(fingerInWindow point: CGPoint) -> Bool {
    guard let bubble = clearAllBubbleView else { return false }
    let frameInWindow = view.convert(bubble.frame, to: nil)
    let highlighted = frameInWindow.insetBy(dx: -8, dy: -8).contains(point)
    guard highlighted != clearAllBubbleHighlighted else { return highlighted }
    clearAllBubbleHighlighted = highlighted
    UIView.animate(withDuration: 0.15) {
      // 高亮: 玻璃淡出, 红底实心 (危险确认态要一眼分明);
      // 滑出恢复玻璃 (底色回透明, 玻璃重新采样下层)。
      self.clearAllBubbleGlass?.alpha = highlighted ? 0 : 1
      bubble.backgroundColor = highlighted ? .systemRed : .clear
      self.clearAllBubbleIcon?.tintColor = highlighted ? .white : .systemRed
      self.clearAllBubbleLabel?.textColor = highlighted ? .white : .systemRed
      bubble.transform = highlighted && !UIAccessibility.isReduceMotionEnabled
        ? CGAffineTransform(scaleX: 1.05, y: 1.05)
        : .identity
    }
    UISelectionFeedbackGenerator().selectionChanged()
    return highlighted
  }

  /// 松手收尾: 在气泡上松手 (confirmed) 才整段删除,
  /// 滑出气泡/键外松手只收气泡, 不删。
  open func endClearAllBubble(confirmed: Bool) {
    let wasShowing = clearAllBubbleView != nil
    dismissClearAllConfirmation(animated: true)
    if confirmed, wasShowing {
      deleteTextBeforeCursor()
    }
  }

  /// 在键盘视图树里找回退键 (item.action == .backspace 的
  /// KeyboardButton; 九宫格/26 键/数字键盘都是它)。
  private func findBackspaceButton(in root: UIView) -> KeyboardButton? {
    if let button = root as? KeyboardButton, button.item.action == .backspace {
      return button
    }
    for subview in root.subviews {
      if let found = findBackspaceButton(in: subview) { return found }
    }
    return nil
  }

  /// 收掉气泡 (松手/键盘收起/再次触发时调用), 不删除。
  private func dismissClearAllConfirmation(animated: Bool) {
    guard let bubble = clearAllBubbleView else { return }
    clearAllBubbleView = nil
    clearAllBubbleGlass = nil
    clearAllBubbleIcon = nil
    clearAllBubbleLabel = nil
    clearAllBubbleHighlighted = false
    guard animated, !UIAccessibility.isReduceMotionEnabled else {
      bubble.removeFromSuperview()
      return
    }
    UIView.animate(withDuration: 0.16, animations: {
      bubble.alpha = 0
      bubble.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
    }) { _ in
      bubble.removeFromSuperview()
    }
  }

  private func deleteTextBeforeCursorBatch(remainingAttempts: Int, nilFallbackUsed: Bool = false, generation: Int) {
    // 旧删除的批次: 新的删除/恢复开始后停下来 (代数不一致即返回,
    // 不调 finishSwipeDelete——进行中标志归新操作管)。
    guard generation == undoDeleteGeneration else { return }
    guard remainingAttempts > 0 else {
      finishSwipeDelete()
      return
    }
    if let before = textDocumentProxy.documentContextBeforeInput {
      // 只以光标前是否还有文字为准: 光标后还有文字时 hasText 仍为
      // true, 不能用它做停止条件 (否则光标后有字就一直删到 cap)。
      guard !before.isEmpty else {
        finishSwipeDelete()
        return
      }
      let batch = min(100, before.count)
      textDocumentProxy.deleteBackward(times: batch)
      DispatchQueue.main.async { [weak self] in
        self?.deleteTextBeforeCursorBatch(remainingAttempts: remainingAttempts - 1, generation: generation)
      }
    } else if !nilFallbackUsed {
      // 拿不到前文长度: 删一批尽力而为 (无前文时 deleteBackward 是
      // 空操作); 若下一轮仍拿不到, 停止, 不空转。
      textDocumentProxy.deleteBackward(times: 100)
      DispatchQueue.main.async { [weak self] in
        self?.deleteTextBeforeCursorBatch(remainingAttempts: remainingAttempts - 1, nilFallbackUsed: true, generation: generation)
      }
    } else {
      // 两轮都拿不到前文: 停止, 不空转。
      finishSwipeDelete()
    }
  }

  open func insertSymbol(_ symbol: Symbol) {
    // 有引擎积压时排到按键之后再顶字, 顶的是排空后
    // 的首选; 顶字+符号同步插入 (原 1ms asyncAfter
    // 会让后续按键/提交越过符号插入, 顺序不可控)。
    rimeContext.performOrderedMainOperation { [weak self] in
      self?.insertSymbolNow(symbol)
    }
  }

  private func insertSymbolNow(_ symbol: Symbol) {
    // PR-10: 标点/符号输入后不可再撤销上一次提交。
    if rimeContext.isQiziT9Active {
      if !rimeContext.userInputKey.isEmpty {
        if keyboardContext.enableEmbeddedInputMode {
          Self.clearEmbeddedMarkedText(on: textDocumentProxy)
        }
        if let toppedText = rimeContext.handleQiziT9ForceCommit() {
          rimeContext.resetCommitText()
          if !QiziPhraseEditorRouter.routeInsert(toppedText) {
            self.textDocumentProxy.insertText(toppedText)
          }
        }
        rimeContext.clearQiziT9UndoHistory()
        self.insertTextPatch(symbol.char)
        return
      }
      rimeContext.clearQiziT9UndoHistory()
      self.insertTextPatch(symbol.char)
      return
    }
    // 检测是否需要顶字上屏
    if !rimeContext.userInputKey.isEmpty {
      // 内嵌模式需要先清空
      if keyboardContext.enableEmbeddedInputMode {
        self.textDocumentProxy.setMarkedText("", selectedRange: NSMakeRange(0, 0))
      }
      let toppedText = self.keyboardContext.swipePaging
        ? self.rimeContext.firstEngineSuggestion?.text
        : self.rimeContext.rimeContext?.commitTextPreview
      if let toppedText {
        self.rimeContext.recordDirectCommit(text: toppedText)
        if !QiziPhraseEditorRouter.routeInsert(toppedText) {
          self.textDocumentProxy.insertText(toppedText)
        }
        TestRecorder.shared.noteCommitted(toppedText)
        TestRecorder.shared.recordOp(
          ["type": "commit", "source": "symbolTop",
           "text": toppedText],
          call: "insertSymbolNow", context: rimeContext) {}
      }
      self.rimeContext.reset()
      self.insertTextPatch(symbol.char)
      if let toppedText {
        self.rimeContext.showAssociationSuggestions(
          afterCommit: LearnedWordJournal.cleanedWord(toppedText))
      }
      return
    }

    self.insertTextPatch(symbol.char)
  }

  open func insertText(_ text: String) {
    // 输入任何字符, 撤回快照作废 (上滑整段删除的临时撤回图标随之消失)。
    // 放在分支前: 英文/数字直输与中文 RIME 路都覆盖。
    invalidateUndoDeleteSnapshot()
    if keyboardContext.keyboardType.isAlphabetic {
      rimeContext.clearQiziT9UndoHistory()
      if QiziPhraseEditorRouter.routeInsert(text) { return }
      // 中英文/中文数字自动空格 (栖字设置): 英文直输不走
      // insertTextPatch, 这里单独补一次 (粘贴路径不走这里)。
      maybeInsertAutoSpace(beforeInserting: text)
      textDocumentProxy.insertText(text)
      updatePhraseCompletionForDirectInput()
      return
    }

    // rime / QiziT9 引擎处理
    let handled = rimeContext.tryHandleInputText(text)
    if !handled {
      rimeContext.clearQiziT9UndoHistory()
      Logger.statistics.error("try handle input text: \(text), handle false")
      insertTextPatch(text)
      return
    }
  }

  open func insertPastedText(_ text: String) {
    guard !text.isEmpty else { return }
    // 有引擎积压时排到按键之后, 粘贴不越过未上屏提交。
    rimeContext.performOrderedMainOperation { [weak self] in
      self?.insertPastedTextNow(text)
    }
  }

  private func insertPastedTextNow(_ text: String) {
    invalidateUndoDeleteSnapshot()
    rimeContext.clearQiziT9UndoHistory()
    if !rimeContext.userInputKey.isEmpty {
      Self.clearEmbeddedMarkedText(on: textDocumentProxy)
      TestRecorder.shared.recordOp(
        ["type": "clear", "source": "paste"],
        call: "insertPastedTextNow", context: rimeContext) {
        rimeContext.reset()
      }
    }
    if QiziPhraseEditorRouter.routeInsert(text) { return }
    textDocumentProxy.insertText(text)
  }

  open func selectNextKeyboard() {
    // advanceToNextInputMode()
  }

  open func selectNextLocale() {
//    keyboardContext.selectNextLocale()
  }

  open func setKeyboardType(_ type: KeyboardType) {
    // TODO: 键盘切换
//    if !rimeContext.userInputKey.isEmpty, type.isCustom || type.isChinesePrimaryKeyboard || type.isChineseNineGrid || type.isAlphabetic {
//      textDocumentProxy.insertText(rimeContext.userInputKey)
//      rimeContext.reset()
//    }
    keyboardContext.setKeyboardType(type)
  }

  open func setKeyboardCase(_ casing: KeyboardCase) {
    // 276: 九宫格没有大小写档。旧实现九键落到最后
    // 的 alphabetic 分支, 任何误触发的 shift/自动
    // 大写回落都会把九键踢成英文 26 键。九键直接
    // 不动 (中英切换走中英键/空格上滑, 不走这里)。
    if keyboardContext.keyboardType.isChineseNineGrid {
      return
    }
    if keyboardContext.keyboardType.isChinesePrimaryKeyboard {
      keyboardContext.setKeyboardType(.chinese(casing))
      return
    }

    if case .custom(let name, _) = keyboardContext.keyboardType {
      keyboardContext.setKeyboardType(.custom(named: name, case: casing))
      return
    }

    keyboardContext.setKeyboardType(.alphabetic(casing))
  }

  /// 打开 URL (如点"设置"格子跳回主 App)。
  /// 键盘扩展里没有 UIApplication, 不能走 UIApplication.shared.open:
  /// 优先用扩展上下文打开 (系统给扩展的开 URL 入口); 扩展上下文为空
  /// 或系统拒绝再回退到响应链上的 UIApplication.open (现代 API)。
  /// 根因 (第 16 轮, build #45 仍失败): 第 14 轮的两路都是死路——
  /// (1) NSExtensionContext.open 只被 Today / iMessage 扩展点支持,
  /// 在键盘扩展里直接返回 false / 什么都不做; (2) 响应链回退调的是
  /// 已废弃的 -[UIApplication openURL:], iOS 18+ 对它强制返回 false
  /// ("BUG IN CLIENT OF UIKIT ... Force returning false (NO)")。
  /// 所以点设置格子时两路都静默失败, 只剩日志。修法: 响应链回退改
  /// 走现代的 open(_:options:completionHandler:)——沿响应链找到
  /// UIApplication 实例直接调它 (不碰扩展里禁用的 UIApplication.shared),
  /// 这是键盘扩展里已知可行的路子。scheme 本身没问题:
  /// Hamster/Info.plist 注册了 hamster, HamsterConstants.appURL 一致,
  /// SceneDelegate.openURLContexts 接住 "main" 后 navigation(.main)。
  open func openUrl(_ url: URL?) {
    guard let url else { return }
    if let extensionContext {
      extensionContext.open(url) { [weak self] success in
        if success {
          Logger.statistics.info("openUrl: extensionContext 打开成功: \(url.absoluteString)")
        } else {
          Logger.statistics.error("openUrl: extensionContext 打开失败, 回退响应链: \(url.absoluteString)")
          self?.openURLViaResponderChain(url)
        }
      }
      return
    }
    Logger.statistics.error("openUrl: extensionContext 为空, 走响应链: \(url.absoluteString)")
    openURLViaResponderChain(url)
  }

  /// 响应链打开 URL: 沿 next 找到 UIApplication 实例, 调现代的
  /// open(_:options:completionHandler:) (不要用已废弃的 openURL:,
  /// iOS 18+ 对它强制返回 false)。UIApplication.shared 在扩展里
  /// 不可用, 但响应链末尾的 UIApplication 实例本身可以直接调。
  /// 找不到 UIApplication 时记日志, 不静默失败。
  private func openURLViaResponderChain(_ url: URL) {
    var responder = self as UIResponder?
    while let r = responder {
      if let app = r as? UIApplication {
        app.open(url, options: [:]) { success in
          if success {
            Logger.statistics.info("openUrl: 响应链 UIApplication.open 打开成功: \(url.absoluteString)")
          } else {
            Logger.statistics.error("openUrl: 响应链 UIApplication.open 打开失败: \(url.absoluteString)")
          }
        }
        return
      }
      responder = r.next
    }
    Logger.statistics.error("openUrl: 响应链上没有 UIApplication: \(url.absoluteString)")
  }

  open func resetInputEngine() {
    // 内嵌编码模式下点「重输」须立即清空宿主 markedText（不误删宿主原有正文），
    // 避免依赖异步 Combine 回调或残留 IRimeContext.preedit 写回旧拼音。
    if keyboardContext.enableEmbeddedInputMode {
      Self.clearEmbeddedMarkedText(on: textDocumentProxy)
    }
    // 记录器钩子 11/12: 重输键 (cleanSpellingArea) 入口。
    // 真机 trace 第24-25步组字无声重置即缺此 op。
    TestRecorder.shared.recordOp(
      ["type": "clear", "source": "resetInputEngine"],
      call: "resetInputEngine", context: rimeContext) {
      rimeContext.reset()
    }
  }

  open func insertRimeKeyCode(_ keyCode: Int32) {
    guard rimeContext.tryHandleInputCode(keyCode) else {
      rimeContext.clearQiziT9UndoHistory()
      tryHandleSpecificCode(keyCode)
      return
    }
  }

  open func returnLastKeyboard() {
    // 返回键短按: 回导航栈上一键盘 (从哪来回哪去)。
    keyboardContext.navigateBack()
  }

  // MARK: - Syncing

  /**
   Perform a text context sync.

   执行文本上下文同步。

   This is performed anytime the text is changed to ensure
   that ``keyboardTextContext`` is synced with the current
   text document context content.

   在更改文本时执行此操作，以确保 ``keyboardTextContext`` 与当前文本文档上下文内容同步。
   */
  open func performTextContextSync() {
    keyboardTextContext.sync(with: self)
  }

  // MARK: - Autocomplete

  /**
   The text that is provided to the ``autocompleteProvider``
   when ``performAutocomplete()`` is called.

   调用 ``performAutocomplete()`` 时提供给 ``autocompleteProvider`` 的文本。

   By default, the text document proxy's current word will
   be used. You can override this property to change that.

   默认情况下，将使用文本文档代理的当前单词。
   您可以覆盖此属性来更改。
   */
  open var autocompleteText: String? {
    textDocumentProxy.currentWord
  }

  /**
   Insert an autocomplete suggestion into the document.

   在文档中插入自动完成建议。

   By default, this call the `insertAutocompleteSuggestion`
   in the text document proxy, and then triggers a release
   in the keyboard action handler.

   默认情况下，这会调用文本文档代理中的 `insertAutocompleteSuggestion`，
   然后在键盘操作 handler 中触发 .release 操作。
   */
  open func insertAutocompleteSuggestion(_ suggestion: AutocompleteSuggestion) {
    if QiziPhraseEditorRouter.routeReplaceWord(suggestion.text + " ") { return }
    textDocumentProxy.insertAutocompleteSuggestion(suggestion)
    keyboardActionHandler.handle(.release, on: .character(""))
  }

  /**
   Whether or not autocomplete is enabled.

   是否启用自动完成功能。

   By default, autocomplete is enabled as long as
   ``AutocompleteContext/isEnabled`` is `true`.

   默认情况下，只要 ``AutocompleteContext/isEnabled`` 为 `true`，自动完成功能就会启用。
   */
  open var isAutocompleteEnabled: Bool {
    autocompleteContext.isEnabled
  }

  /**
   Perform an autocomplete operation.

   执行自动完成操作。

   You can override this function to extend or replace the
   default logic. By default, it uses the `currentWord` of
   the ``textDocumentProxy`` to perform autocomplete using
   the current ``autocompleteProvider``.

   您可以重载此函数来扩展或替换默认逻辑。
   默认情况下，它会使用 ``textDocumentProxy`` 的 `currentWord`
   来使用当前的 ``autocompleteProvider`` 执行自动完成。
   */
  open func performAutocomplete() {
    guard isAutocompleteEnabled else { return }
    guard let text = autocompleteText else { return resetAutocomplete() }
    autocompleteProvider.autocompleteSuggestions(for: text) { [weak self] result in
      self?.updateAutocompleteContext(with: result)
    }
  }

  /**
   Reset the current autocomplete state.

   重置当前的自动完成状态。

   You can override this function to extend or replace the
   default logic. By default, it resets the suggestions in
   the ``autocompleteContext``.

   您可以重载此函数来扩展或替换默认逻辑。
   默认情况下，它会重置 ``autocompleteContext`` 中的 suggestion。
   */
  open func resetAutocomplete() {
    autocompleteContext.reset()
  }

  // MARK: - Dictation 听写

  /**
   The configuration to use when performing dictation from
   the keyboard extension.

   使用键盘扩展功能进行听写时要使用的配置。

   By default, this uses the `appGroupId` and `appDeepLink`
   properties from ``dictationContext``, so make sure that
   you call ``DictationContext/setup(with:)`` before using
   the dictation features in your keyboard extension.

   默认情况下，它会使用 ``dictationContext`` 中的 `appGroupId` 和 `appDeepLink` 属性，
   因此请确保在键盘扩展中使用听写功能前调用 ``DictationContext/setup(with:)` 。
   */
//  public var dictationConfig: KeyboardDictationConfiguration {
//    .init(
//      appGroupId: dictationContext.appGroupId ?? "",
//      appDeepLink: dictationContext.appDeepLink ?? ""
//    )
//  }

  /**
   Perform a keyboard-initiated dictation operation.

   执行键盘启动的听写操作。

   > Important: ``DictationContext/appDeepLink`` must have
   been set before this is called. The link must open your
   app and start dictation. See the docs for more info.

   > 重要：必须在调用此链接之前设置``DictationContext/appDeepLink``。
   > 链接必须打开主应用程序并开始听写。更多信息请参阅文档。
   */
//  public func performDictation() {
//    Task {
//      do {
//        try await dictationService.startDictationFromKeyboard(with: dictationConfig)
//      } catch {
//        await MainActor.run {
//          dictationContext.lastError = error
//        }
//      }
//    }
//  }
}

// MARK: - Private Functions

private extension KeyboardInputViewController {
  /// 刷新属性
  func refreshProperties() {
    refreshLayoutProvider()
    refreshCalloutActionContext()
  }

  /// 刷新呼出操作上下文
  func refreshCalloutActionContext() {
    calloutContext.action = ActionCalloutContext(
      actionHandler: keyboardActionHandler,
      actionProvider: calloutActionProvider
    )
  }

  /// 刷新布局 Provider
  func refreshLayoutProvider() {
    keyboardLayoutProvider.register(
      inputSetProvider: inputSetProvider
    )
  }

  /**
   Set up an initial width to avoid broken SwiftUI layouts.

   设置键盘初始宽度，以避免 SwiftUI 布局被破坏。
   */
  func setupInitialWidth() {
    view.frame.size.width = UIScreen.main.bounds.width
    Logger.statistics.debug("view frame width: \(UIScreen.main.bounds.width)")
  }

  /**
   Setup locale observation to handle locale-based changes.

   设置本地化观测，以处理基于本地化的更改。
   */
  func setupLocaleObservation() {
//    keyboardContext.$locale.sink { [weak self] in
//      guard let self = self else { return }
//      let locale = $0
//      self.primaryLanguage = locale.identifier
//      self.autocompleteProvider.locale = locale
//    }.store(in: &cancellables)
  }

  /**
   Set up the standard next keyboard button behavior.

   设置标准的下一个键盘按钮行为。
   */
  func setupNextKeyboardBehavior() {
    NextKeyboardController.shared = self
  }

  var needNumberKeyboard: Bool {
    switch textDocumentProxy.keyboardType {
    case .numbersAndPunctuation, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad: return true
    default: return false
    }
  }

  /**
   RIME 引擎设置
   */
  func setupRIME() {
    // 启动进引擎流水线串行 (2026-12-23 闪退修复): 旧路径
    // Task.detached 与主线程翻译并发碰同一 session 致
    // SIGSEGV。配置在主线程同步读完, 启动本身排队执行,
    // 启动期间按键自动排队, 不堵打开键盘的帧。
    if rimeContext.isRunning {
      // P2-1: irime_api.m 的 notificationDelegate 已改为 __weak,
      // VC 重建且引擎复用时须重新绑定当前 rimeContext 为通知弱代理。
      rimeContext.attachNotificationDelegate()
      // 记录开关边沿对齐引擎 userDataDir: 收起再弹出
      // 不重启引擎, 关记录后学习仍写临时副本/开记录
      // 仍写真库 (2026-12-27)。不一致才重启, 一致
      // 零成本。参数口径与下方 startOrdered 一致。
      let initialType = keyboardContext.keyboardType
      let initialIsNineGrid: Bool? = (initialType.isChineseNineGrid || initialType.isChinesePrimaryKeyboard)
        ? initialType.isChineseNineGrid : nil
      rimeContext.reconcileRecorderUserDataDirectory(
        hasFullAccess: true, isNineGrid: initialIsNineGrid,
        simplifiedModeKey: keyboardContext.hamsterConfiguration?.rime?.keyValueOfSwitchSimplifiedAndTraditional ?? "")
      // 276: 引擎常驻跨收起/弹出, 上次会话或设置
      // App 部署留下的方案失同步不会有 keyboardType
      // 变化通知来修 (类型没变 sink 不发), 九键停在
      // rime_ice 上就是纯数字直到再切一轮。每次弹出
      // 按当前中文布局对账一次 (已对齐零成本, 不清
      // ascii 英文态)。
      if let initialIsNineGrid {
        rimeContext.reconcileChineseLayoutEngineState(
          isNineGrid: initialIsNineGrid, clearAsciiMode: false)
      }
      return
    }
    if let maximumNumberOfCandidateWords = keyboardContext.hamsterConfiguration?.rime?.maximumNumberOfCandidateWords {
      rimeContext.setMaximumNumberOfCandidateWords(maximumNumberOfCandidateWords)
    }
    if let swipePaging = keyboardContext.hamsterConfiguration?.toolbar?.swipePaging {
      rimeContext.setUseContextPaging(swipePaging == false)
    }
    // 英文标点必须在引擎启动前写入, 切初始方案后重打。
    rimeContext.setAsciiPunct(keyboardContext.isEnglishPunctuationStyle)
    let initialType = keyboardContext.keyboardType
    let initialIsNineGrid: Bool? = (initialType.isChineseNineGrid || initialType.isChinesePrimaryKeyboard)
      ? initialType.isChineseNineGrid : nil
    let simplifiedModeKey = keyboardContext.hamsterConfiguration?.rime?.keyValueOfSwitchSimplifiedAndTraditional ?? ""
    rimeContext.startOrdered(
      hasFullAccess: true, isNineGrid: initialIsNineGrid,
      simplifiedModeKey: simplifiedModeKey)
    // 276: 启动是对有序操作排队执行的, initialIsNineGrid
    // 是弹出瞬间捕获的; 启动期间用户切布局的 sink
    // 对账排在后面以最新布局为准, 这里再排一次弹出
    // 布局对账兜住"启动完成时引擎方案与当前布局
    // 不一致且再无类型变化通知"的残留 (已对齐零成本)。
    if let initialIsNineGrid {
      rimeContext.reconcileChineseLayoutEngineState(
        isNineGrid: initialIsNineGrid, clearAsciiMode: false)
    }
  }

  func shutdownRIME() {
    /// 停止引擎，触发自造词等数据落盘
    rimeContext.shutdown()

    /// 重新启动引擎
    /// rimeContext.start(hasFullAccess: hasFullAccess)
  }

  /// Combine 观测 RIME 引擎中的用户输入及上屏文字
  func setupCombineRIMEInput() {
    // 异步按键未被引擎处理: 在流水线主线程段按序
    // 回退直输 (与同步路径 handled=false 等价)。
    rimeContext.onUnhandledInputText = { [weak self] text in
      self?.insertTextPatch(text)
    }
    rimeContext.onUnhandledInputCode = { [weak self] code in
      self?.tryHandleSpecificCode(code)
    }
    rimeContext.leftContextProvider = { [weak self] in
      self?.textDocumentProxy.documentContextBeforeInput ?? ""
    }
    rimeContext.onQiziUndoCommitted = { [weak self] utf16Len in
      guard let self = self else { return }
      self.qiziCommitEchoGraceUntil = ProcessInfo.processInfo.systemUptime + 0.25
      self.lastQiziDocumentIdentifier = QiziT9SafeDocumentIdentifier(self.textDocumentProxy)
      Self.deleteUTF16Backward(utf16Len, on: self.textDocumentProxy)
    }
    rimeContext.userInputKeyPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] inputText in
        guard let self = self else { return }

        // 获取与清空在一起，防止重复上屏
        var commitText = self.rimeContext.commitText
        self.rimeContext.resetCommitText()

        let isQiziT9 = self.rimeContext.isQiziT9Active

        // 写入上屏文字
        if !commitText.isEmpty {
          // 九宫格编码转换：仅旧 librime 路径需要；QiziT9Core 直接输出最终 UTF-8 上屏文本。
          if !isQiziT9, self.keyboardContext.keyboardType.isChineseNineGrid {
            commitText = commitText.replaceT9pinyin
          }

          self.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))

          if isQiziT9 {
            // 保护单步撤销历史不被自身上屏触发的 iOS selectionDidChange/textDidChange 回声清空。
            self.qiziCommitEchoGraceUntil = ProcessInfo.processInfo.systemUptime + 0.25
            self.lastQiziDocumentIdentifier = QiziT9SafeDocumentIdentifier(self.textDocumentProxy)
          }

          self.insertTextPatch(commitText)
        }

        // 非嵌入模式在 CandidateWordsView.swift 中处理，直接输入 Label 中
        guard self.keyboardContext.enableEmbeddedInputMode else { return }

        if isQiziT9 {
          Self.syncEmbeddedMarkedText(
            qiziPreedit: self.rimeContext.qiziPreeditView,
            on: self.textDocumentProxy
          )
        } else {
          // 写入或清空 userInputKey (同步, 与提交插入同序)
          Self.syncEmbeddedMarkedText(
            inputText: inputText,
            isChineseNineGrid: self.keyboardContext.keyboardType.isChineseNineGrid,
            t9UserInputKey: self.rimeContext.t9UserInputKey,
            on: self.textDocumentProxy
          )
        }
      }
      .store(in: &cancellables)

    // 常用语补全点选上屏: RimeContext 只决定“点了哪个”, 真正写文档走这里
    // (它持有 textDocumentProxy)。
    // 中文组字时输入还在 marked 区 (deleteCount == 0): 先清 marked 再插
    // 整条短语; 英文/数字键盘输入已在文档里: 先删已输入的前缀再插。
    // 点选瞬间光标可能已移走: 只有光标前尾巴确为当初匹配的输入时才删,
    // 否则放弃上屏 (只清补全, 不插错地方)。
    rimeContext.onApplyPhraseCompletion = { [weak self] phrase, deleteCount, typedInput in
      guard let self = self else { return }
      // 编辑态补全点选整条进编辑框 (已打前缀也在编辑框里,
      // 不能按文档 deleteCount 删宿主文字)。
      if QiziPhraseEditorRouter.isActive {
        _ = QiziPhraseEditorRouter.routeInsert(phrase)
        return
      }
      self.phraseCompletionSuppressNextTextChange = true
      if deleteCount > 0 {
        let before = self.textDocumentProxy.documentContextBeforeInput ?? ""
        let tail = String(before.suffix(typedInput.count))
        guard tail.count == typedInput.count,
              tail.lowercased() == typedInput.lowercased() else {
          self.rimeContext.clearPhraseCompletion()
          return
        }
        self.textDocumentProxy.deleteBackward(times: deleteCount)
      } else {
        self.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
      }
      // 直接插原文 (不走 insertTextPatch, 避免成对符号逻辑改写用户短语)。
      self.textDocumentProxy.insertText(phrase)
    }

    // 边栏点选替换前落盘已选文字 (Bug A): 部分选词不产生引擎 commit,
    // 选定的词只在 preedit 里, 边栏替换的 reset() 会把它清掉; 替换前
    // 先把这段文字插进文档。同步执行 (RimeContext 在 reset() 前回调,
    // 插完才清组字)。与上屏 commit 同款: 先清 marked (内嵌模式下
    // preedit 正在 field 里), 再直接插原文 (不走 insertTextPatch,
    // 避免成对符号逻辑改写中文)。
    rimeContext.onFlushCommittedTextBeforeSidebarReplace = { [weak self] text in
      guard let self = self else { return }
      self.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
      if !QiziPhraseEditorRouter.routeInsert(text) {
        self.textDocumentProxy.insertText(text)
      }
    }

    // 切出直输键盘 (英文/数字, 含 asciiMode 英文与 123 页
    // .chineseNumeric) 时清掉可能残留的补全 (中文键盘的 syncContext
    // 会在下次打字时重算, 但切键盘本身不打字, 不清会留一条 stale 的在栏里)。
    // 判定与补全触发共用 isDirectInputKeyboard, 口径必须一致。
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] type in
        guard let self = self else { return }
        guard self.isDirectInputKeyboard(type) else {
          self.rimeContext.clearPhraseCompletion()
          return
        }
      }
      .store(in: &cancellables)

    // 切入中文主键盘 (26 键/九宫格/自定义) 时强制退出 asciiMode:
    // asciiMode 是 RIME 引擎级状态, 只在 switchEnglishChinese() 里翻转,
    // 切布局 (工具栏 26/9 切换直接调 keyboardContext.setKeyboardType、
    // 表情返回、大小写回落) 完全不碰它; 残留的 asciiMode 会让九宫格数字键
    // 直出数字、不组拼音。26 键中/英键已改回布局切换 (不再开 asciiMode),
    // 这里是兜底: 任何路子 (如空格上滑 #中英切换) 开的 asciiMode, 进中文
    // 主键盘即清掉, 九宫格拼音永不被 stale asciiMode 卡住。
    // 订阅 keyboardTypePublished 而不是只改 setKeyboardType: 所有切布局
    // 的路子都经过 KeyboardContext.setKeyboardType 发这个 subject, 一个
    // 点全覆盖。注意只认中文主键盘, 不含 123/符号页——英文时进 123 再回来
    // 不应丢英文态; 回中文主键盘那一下才会清。
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] type in
        guard let self = self else { return }
        guard type.isChinesePrimaryKeyboard || type.isChineseNineGrid || type.isCustom else { return }
        // 布局决定方案 (栖字): 切到九宫格绑中文九键、切到 26 键
        // 绑雾凇拼音, 所有切布局路子一个点全覆盖 (工具栏切换/
        // 长按中英气泡/123 返回/表情返回/大小写回落)。
        // 276: 切方案+退 ascii 合并为单个有序对账操作
        // (旧两步各自排队、各自读缓存判重, 缓存/引擎
        // 失同步后切回九键不补切 t9, 纯数字)。自定义
        // 布局不绑方案, 只退 ascii。
        if type.isChineseNineGrid || type.isChinesePrimaryKeyboard {
          self.rimeContext.reconcileChineseLayoutEngineState(
            isNineGrid: type.isChineseNineGrid)
        } else {
          self.rimeContext.exitAsciiMode()
        }
      }
      .store(in: &cancellables)

    // 英文纠错候选 -> RIME 候选栏 (第 15 轮第 2 项 b): 把 KeyboardKit 的
    // autocomplete 建议映射进候选栏 (复用同一套 cell/样式/点选)。
    // 只在英文键盘下生效; 中文键盘的建议永远走 RIME 引擎。
    autocompleteContext.$suggestions
      .receive(on: DispatchQueue.main)
      .sink { [weak self] suggestions in
        guard let self = self else { return }
        guard self.keyboardContext.keyboardType.isAlphabetic else {
          if self.rimeContext.externalSuggestionsKind == .englishCorrection {
            self.rimeContext.clearExternalSuggestions()
          }
          return
        }
        let items = suggestions.prefix(5).map { suggestion in
          CandidateSuggestion(index: -1, label: "", text: suggestion.text, title: suggestion.title, isAutocomplete: suggestion.isAutocomplete)
        }
        if items.isEmpty {
          if self.rimeContext.externalSuggestionsKind == .englishCorrection {
            self.rimeContext.clearExternalSuggestions()
          }
        } else {
          self.rimeContext.showExternalSuggestions(items, kind: .englishCorrection)
        }
      }
      .store(in: &cancellables)

    // 切出英文键盘时清掉可能残留的英文纠错 (第 15 轮第 2 项 b):
    // 不清的话, stale 的纠错会在中文键盘的下一个空格被
    // tryApplyAutocompleteSuggestion 误应用到中文词上。
    // 光标移动时 resetAutocomplete 本来就会清 (selectionWillChange/
    // selectionDidChange), 这里补的是“键盘类型变了”那一路。
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] type in
        guard let self = self else { return }
        guard !type.isAlphabetic else { return }
        self.resetAutocomplete()
        if self.rimeContext.externalSuggestionsKind == .englishCorrection {
          self.rimeContext.clearExternalSuggestions()
        }
      }
      .store(in: &cancellables)

    // 联想词点选上屏 (第 15 轮第 2 项 a) / 英文纠错点选上屏 (b):
    // RimeContext 只决定“点了哪个”, 真正写文档走这里 (它持有 proxy)。
    // 联想词原文上屏 (insertTextPatch, 不补空格, 中文没有空格);
    // 英文纠错走 insertAutocompleteSuggestion (替换当前词 + 补空格)。
    rimeContext.onApplyAssociationText = { [weak self] text in
      self?.insertTextPatch(text)
    }
    rimeContext.onApplyEnglishCorrection = { [weak self] suggestion in
      self?.insertAutocompleteSuggestion(suggestion)
    }
//    rimeContext.registryHandleUserInputKeyChanged { [weak self] inputText in
//      guard let self = self else { return }
//
//      // 获取与清空在一起，防止重复上屏
//      let commitText = self.rimeContext.commitText
//      self.rimeContext.resetCommitText()
//
//      // 写入上屏文字
//      if !commitText.isEmpty {
//        self.textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
//
//        // 写入 userInputKey
//        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) {
//          self.insertTextPatch(commitText)
//        }
//      }
//
//      // 非嵌入模式在 CandidateWordsView.swift 中处理，直接输入 Label 中
//      guard self.keyboardContext.enableEmbeddedInputMode else { return }
//
//      // 写入 userInputKey
//      DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) {
//        if self.keyboardContext.keyboardType.isChineseNineGrid {
//          let t9UserInputKey = self.rimeContext.t9UserInputKey
//          self.textDocumentProxy.setMarkedText(t9UserInputKey, selectedRange: NSMakeRange(t9UserInputKey.utf8.count, 0))
//          return
//        }
//        self.textDocumentProxy.setMarkedText(inputText, selectedRange: NSMakeRange(inputText.utf8.count, 0))
//      }
//    }
  }

  /// 在 ``textDocumentProxy`` 的文本发生变化后，尝试更改为首选键盘类型
  func tryChangeToPreferredKeyboardTypeAfterTextDidChange() {
    let context = keyboardContext
    let shouldSwitch = keyboardBehavior.shouldSwitchToPreferredKeyboardTypeAfterTextDidChange()
    guard shouldSwitch else { return }
    setKeyboardType(context.preferredKeyboardType)
  }

  /**
   Update the autocomplete context with a certain result.

   根据特定结果更新自动完成的上下文。

   This is performed async to avoid that any network-based
   operations update the context from a background thread.

   这是同步执行的，需要避免任何基于网络的操作从后台线程更新上下文。
   */
  func updateAutocompleteContext(with result: AutocompleteResult) {
    DispatchQueue.main.async { [weak self] in
      guard let context = self?.autocompleteContext else { return }
      switch result {
      case .failure(let error): context.lastError = error
      case .success(let result): context.suggestions = result
      }
    }
  }

  /// 中英文/中文数字之间自动加空格 (栖字设置: 键盘页, 默认关)。
  /// 规则: 看光标前最后一个字符与将插入文本的第一个字符——
  /// 中文 <-> ASCII 字母 (autoSpaceBetweenChineseAndEnglish)、
  /// 中文 <-> ASCII 数字 (autoSpaceBetweenChineseAndNumber)
  /// 时先补一个空格。光标前无字、已是空白、或任一侧是符号/
  /// 表情/标点时不补。只挂在 insertTextPatch 入口与英文直输
  /// 路径上, 粘贴 (insertPastedText) 不触发。
  func maybeInsertAutoSpace(beforeInserting text: String) {
    let spaceWithEnglish = keyboardContext.autoSpaceBetweenChineseAndEnglish
    let spaceWithNumber = keyboardContext.autoSpaceBetweenChineseAndNumber
    guard spaceWithEnglish || spaceWithNumber else { return }
    guard let first = text.first else { return }
    guard let before = textDocumentProxy.documentContextBeforeInput,
          let prev = before.last, !prev.isWhitespace else { return }

    func isChinese(_ char: Character) -> Bool {
      char.unicodeScalars.contains {
        (0x4E00 ... 0x9FFF).contains($0.value) // CJK 统一汉字
          || (0x3400 ... 0x4DBF).contains($0.value) // 扩展 A
          || (0xF900 ... 0xFAFF).contains($0.value) // 兼容汉字
      }
    }
    func isASCIILetter(_ char: Character) -> Bool {
      char.unicodeScalars.count == 1
        && char.unicodeScalars.first.map { (0x41 ... 0x5A).contains($0.value) || (0x61 ... 0x7A).contains($0.value) } == true
    }
    func isASCIIDigit(_ char: Character) -> Bool {
      char.unicodeScalars.count == 1
        && char.unicodeScalars.first.map { (0x30 ... 0x39).contains($0.value) } == true
    }

    let prevChinese = isChinese(prev)
    let firstChinese = isChinese(first)
    let needsSpace =
      (spaceWithEnglish && ((prevChinese && isASCIILetter(first)) || (isASCIILetter(prev) && firstChinese)))
      || (spaceWithNumber && ((prevChinese && isASCIIDigit(first)) || (isASCIIDigit(prev) && firstChinese)))
    if needsSpace {
      textDocumentProxy.insertText(" ")
    }
  }

  /// 上屏补丁：增加了成对符号/光标回退/返回主键盘的支持
  func insertTextPatch(_ insertText: String) {
    // 常用语编辑态: 候选提交/符号/空格类上屏进编辑框, 不写文档。
    if QiziPhraseEditorRouter.routeInsert(insertText) { return }
    // 一致性测试记录器钩子 8/9: 全部上屏的唯一漏斗,
    // commitSeq 在此分配, 多次候选发布不重复计数。
    TestRecorder.shared.noteCommitted(insertText)
    // 输入任何字符 (成对符号、选词上屏都走这里), 撤回快照作废。
    invalidateUndoDeleteSnapshot()
    // 中英文/中文数字自动空格 (栖字设置): 选词上屏、符号/数字
    // 直输都走这里; 成对符号首字符是符号, 不会误触发。
    maybeInsertAutoSpace(beforeInserting: insertText)
    // 成对符号 (第 17 轮反馈): 开括号/开引号按一下时,
    // 光标后面没字 → 打一对, 光标移到中间; 光标后面有字 → 只打一边。
    // 闭符号 + 后面正好是它 → 直接越过, 不重复打。
    // 有选区时开符号包住选区 (沿用老逻辑)。
    let afterText = textDocumentProxy.documentContextAfterInput ?? ""
    let isTypeOver =
      insertText.count == 1
      && keyboardContext.isPairedSymbolCloser(insertText)
      && afterText.first.map(String.init) == insertText
    if isTypeOver {
      // 闭符号越过: 后面正好是同一个闭符号, 光标右移一位, 不插入。
      adjustTextPosition(byCharacterOffset: 1)
    } else {
      // 开符号配对: 有选区 → 包住选区; 后面没字 → 打一对; 后面有字 → 只打一边。
      let pair = keyboardContext.getPairSymbols(insertText)
      let isOpener = insertText.count == 1 && pair != insertText
      let selectedText = textDocumentProxy.selectedText ?? ""
      let text: String
      if isOpener, (!selectedText.isEmpty || afterText.isEmpty) {
        text = pair
      } else {
        text = insertText
      }

      // 检测光标是否需要回退
      if keyboardContext.cursorBackOfSymbols(key: text) {
        // 检测是否有选中的文字，可以居中的光标将自动包裹选中的文本
        if text.count > 0, text.count % 2 == 0 {
          let selectText = textDocumentProxy.selectedText ?? ""
          let halfLength = text.count / 2
          let firstHalf = String(text.prefix(halfLength))
          let secondHalf = String(text.suffix(halfLength))
          textDocumentProxy.insertText("\(firstHalf)\(selectText)\(secondHalf)")
          // 如果选中的文字为空，将光标挪到中间，否则不用移动
          let offset = selectText.count == 0 ? halfLength : 0
          self.adjustTextPosition(byCharacterOffset: -offset)
        } else {
          textDocumentProxy.insertText(text)
          self.adjustTextPosition(byCharacterOffset: -1)
        }
      } else {
        textDocumentProxy.insertText(text)
      }
    }

    // 检测是否需要返回主键盘 (沿导航栈回最近的主键盘)
    let returnToPrimaryKeyboard = keyboardContext.returnToPrimaryKeyboardOfSymbols(key: insertText)
    if returnToPrimaryKeyboard {
      keyboardContext.returnToPrimaryKeyboard()
    }

    // 直输补全同步触发 (build #44 回归): 数字键 (insertSymbol) 与
    // 英文 asciiMode 提交 (commit sink) 都走这里直接写文档, 只靠
    // textDidChange 的话真机上不触发; 插入后立即按当前文档重算一次
    // 补全 (与 textDidChange 互为备份, 幂等)。中文组字时 userInputKey
    // 非空, 触发里的 guard 会直接返回, 不干扰 syncContext 的补全;
    // 中文选词提交后类型是 .chinese 且 asciiMode 关, 类型判定不命中,
    // 也不产生补全。
    updatePhraseCompletionForDirectInput()
  }
}

extension KeyboardInputViewController {
  /// 内嵌编码模式 `setMarkedText(_:selectedRange:)` 光标偏移（Wave 0 / P0-5）：
  /// `UITextDocumentProxy.setMarkedText` 的 `NSRange` 按 UTF-16 码元计（与 `NSString.length` 一致）；
  /// 原先用 `.utf8.count` 在含中文/Emoji 时会越界触发 `NSRangeException` 崩溃。
  static func embeddedMarkedTextSelectedRange(for text: String) -> NSRange {
    NSRange(location: text.utf16.count, length: 0)
  }

  /// 内嵌编码模式清空宿主输入框中的 `markedText`（Wave 1 / PR-4）：
  /// 先用 `setMarkedText("", selectedRange: NSRange(location: 0, length: 0))` 替换掉正在组字的内嵌拼音，
  /// 再调用 `unmarkText()` 干净退出 marked 态——不单独调用 `unmarkText()`（避免把拼音提交成正文），
  /// 也不调用 `deleteBackward()`（避免误删宿主输入框原有正文）。
  static func clearEmbeddedMarkedText(on proxy: UITextDocumentProxy) {
    proxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
    proxy.unmarkText()
  }

  /// 内嵌编码模式同步宿主 `markedText`（`inputText` 为空时直接清 markedText，绝不回读旧 `t9UserInputKey`）。
  static func syncEmbeddedMarkedText(
    inputText: String,
    isChineseNineGrid: Bool,
    t9UserInputKey: @autoclosure () -> String,
    on proxy: UITextDocumentProxy
  ) {
    let marked: String
    if inputText.isEmpty {
      marked = ""
    } else if isChineseNineGrid {
      marked = t9UserInputKey()
    } else {
      marked = inputText
    }
    if marked.isEmpty {
      clearEmbeddedMarkedText(on: proxy)
    } else {
      proxy.setMarkedText(
        marked,
        selectedRange: embeddedMarkedTextSelectedRange(for: marked)
      )
    }
  }

  /// PR-10: 内嵌编码模式直接消费 QiziT9Core C++ 预计算的 UTF-16 偏移与 clearMarkedText 标志。
  static func syncEmbeddedMarkedText(
    qiziPreedit: QiziT9PreeditViewData,
    on proxy: UITextDocumentProxy
  ) {
    if qiziPreedit.clearMarkedText || qiziPreedit.fullText.isEmpty {
      clearEmbeddedMarkedText(on: proxy)
    } else {
      let maxUtf16 = qiziPreedit.fullText.utf16.count
      let caret = min(Int(qiziPreedit.caretUtf16Pos), maxUtf16)
      proxy.setMarkedText(
        qiziPreedit.fullText,
        selectedRange: NSRange(location: caret, length: 0)
      )
    }
  }

  /// PR-10: 按 C++ 返回的 `undo_delete_utf16_len` 精确回删宿主已上屏字符（兼容代理对/CJK扩展字）。
  static func deleteUTF16Backward(_ utf16Len: UInt32, on proxy: UITextDocumentProxy) {
    let targetUnits = Int(utf16Len)
    guard targetUnits > 0 else { return }
    if let before = proxy.documentContextBeforeInput, !before.isEmpty {
      var remaining = targetUnits
      var charCount = 0
      for ch in before.reversed() {
        if remaining <= 0 { break }
        charCount += 1
        remaining -= ch.utf16.count
      }
      if charCount > 0 {
        proxy.deleteBackward(times: charCount)
        return
      }
    }
    proxy.deleteBackward(times: targetUnits)
  }
}

extension UIKeyboardType {
  var isNumberType: Bool {
    switch self {
    // 数字键盘
    case .numberPad, .numbersAndPunctuation, .phonePad, .decimalPad, .asciiCapableNumberPad: return true
    default: return false
    }
  }
}
