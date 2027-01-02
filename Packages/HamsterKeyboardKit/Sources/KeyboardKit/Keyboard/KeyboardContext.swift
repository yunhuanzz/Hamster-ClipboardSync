//
//  KeyboardContext.swift
//  KeyboardKit
//
//  Created by Daniel Saidi on 2020-06-15.
//  Copyright © 2020-2023 Daniel Saidi. All rights reserved.
//

import Combine
import Foundation
import HamsterKit
import OSLog
import UIKit
// import ZippyJSON

/**
 This class provides keyboard extensions with contextual and
 observable information about the keyboard extension itself.

 该类为键盘扩展提供有关键盘扩展本身的上下文和可观测信息。

 You can use ``locale`` to get and set the raw locale of the
 keyboard or use the various `setLocale(...)` functions that
 support using both `Locale` and ``KeyboardLocale``. You can
 use ``locales`` to set all the available locales, then call
 ``selectNextLocale()`` to select the next available locale.

 您可以使用 ``locale`` 获取和设置键盘的本地化信息， 或者使用各种同时支持使用 `Locale` 和 `KeyboardLocale` 的 `setLocale(...)` 函数。
 可以使用 ``locales`` 设置所有可用的本地化语言，然后调用 ``selectNextLocale()`` 选择下一个可用的本地化语言。

 KeyboardKit automatically creates an instance of this class
 and binds the created instance to the keyboard controller's
 ``KeyboardInputViewController/keyboardContext``.

 KeyboardKit 会自动创建该类的实例，并将创建的实例绑定到 Keyboard Controller 的 ``KeyboardInputViewController/keyboardContext`` 中。
 */
public class KeyboardContext: ObservableObject {
  /**
   The property can be set to override auto-capitalization
   information provided by ``autocapitalizationType``.

   设置该属性可覆盖 ``autocapitalizationType`` 提供的自动大写信息。
   */
  @Published
  public var autocapitalizationTypeOverride: KeyboardAutocapitalizationType?

  /**
   The device type that is currently used.

   当前使用的设备类型。

   By default, this is ``DeviceType/current``, but you can
   change it to anything you like.

   默认情况下，这是 ``DeviceType/current``'，但您可以随意更改。
   */
  @Published
  public var deviceType: DeviceType = .current

  /**
   Whether or not the input controller has a dictation key.

   是否有听写按键。
   */
  @Published
  public var hasDictationKey: Bool = false

  /**
   Whether or not the extension has been given full access.

   扩展程序是否已被授予完全访问权限。
   */
  @Published
  public var hasFullAccess: Bool = false

  /**
   The current interface orientation.

   当前界面的方向。
   */
  @Published
  public var interfaceOrientation: InterfaceOrientation = .portrait

  /**
   Whether or not auto-capitalization is enabled.

   是否启用自动大写。

   You can set this to `false` to override the behavior of
   the text document proxy.

   您可以将其设置为 "false"，以覆盖 text document proxy 的行为。
   */
  @Published
  public var isAutoCapitalizationEnabled = true

  /**
   Whether or not the keyboard is in floating mode.

   键盘是否处于浮动模式。
   */
  @Published
  public var isKeyboardFloating = false

  /**
   An optional dictation replacement action, which will be
   used by some ``KeyboardLayoutProvider`` implementations.

   可选的听写替换操作，某些 ``KeyboardLayoutProvider`` 实现将使用该操作。

   > Warning: This will be deprecated and not used anymore
   in KeyboardKit 7.9.9, then eventually removed in 8.0. A
   replacement is to use a custom ``KeyboardLayoutProvider``
   instead, which allows greater configuration options.

   > 警告：在 KeyboardKit 7.9.9 中将被废弃并不再使用，最终将在 8.0 中移除。
   > 取而代之的是使用自定义的 ``KeyboardLayoutProvider`` ，它允许更多的配置选项。
   */
  @Published
  public var keyboardDictationReplacement: KeyboardAction?

  /**
   The keyboard type that is currently used.

   当前使用的键盘类型。默认中文26键
   */
  public private(set) lazy var keyboardType = KeyboardType.chinese(.lowercased)

  /// 键盘导航栈: 记录"从哪个键盘来", 返回键短按回上一键盘
  /// (英文26 -> 数字 -> 返回回英文26; 中文九键 -> 数字 ->
  /// 返回回九键; 数字 -> 符号 -> 返回回数字)。旧实现只记
  /// 主键盘, 嵌套次级键盘 (数字->符号/表情) 返回会跳过
  /// 中间层直达主键盘。维护规则见 setKeyboardType:
  /// 同族 (大小写) 不入栈、显式切回栈顶即弹出 (往返不
  /// 增长)、深度封顶、键盘收起时清空。只在内存里记。
  private var keyboardNavigationStack = [KeyboardType]()

  /// 导航栈深度上限: 超出丢最旧的, 防长时间往返堆积。
  private static let keyboardNavigationStackLimit = 8

  /// 数字九宫格的入口来源: 决定数字页返回键行为。
  /// - chineseNineGrid: 中文九键拼音进来——build-121 前
  ///   行为, 进数字页不压导航栈, 返回短按直回中文九键,
  ///   长按返回不做任何事;
  /// - twentySixKey: 中文26键/英文26键进来——短按回
  ///   进来的 26键, 长按返回直达中文九键 (唯一保留的
  ///   build-121 数字页改动);
  /// - other: 符号/表情等次级键盘进来——短按走导航栈,
  ///   长按不做任何事。
  /// 从数字页去符号/表情再回来时来源保留; 回到主键盘
  /// 或键盘收起时清空。只在内存里记。
  enum NumericNineGridEntrySource {
    case chineseNineGrid
    case twentySixKey
    case other
  }

  private(set) var numericNineGridEntrySource: NumericNineGridEntrySource?

  /// 切英文前所在的中文布局 (26 键/九宫格): 英文键盘“中”键要回到的地方。
  /// 只在内存里记 (扩展进程重建后键盘回到主键盘, 无记录时回配置主键盘)。
  /// setKeyboardType 里维护: 进英文时记下当前中文布局, 进中文布局时清掉。
  private(set) var lastChineseKeyboardType: KeyboardType?

  /// 英文键盘“中”键要回到的中文布局: 切英文前所在的中文布局,
  /// 没记录 (如刚启动、或从非中文布局进英文) 时回配置主键盘。
  var returnToChineseKeyboardType: KeyboardType {
    lastChineseKeyboardType ?? selectKeyboard
  }

  private lazy var keyboardTypeSubject = PassthroughSubject<KeyboardType, Never>()
  public var keyboardTypePublished: AnyPublisher<KeyboardType, Never> {
    keyboardTypeSubject.eraseToAnyPublisher()
  }

  /// 宿主字段类型 (邮箱 @/. 底行、returnKey 文案) 变化
  /// 通知: 键盘不收起、从普通框点进邮箱框时内部布局
  /// 类型没变, keyboardTypePublished 不发, 底行停在旧
  /// 字段形态 (@ 不出现/残留挤空格, 偶发难复现)。
  /// controller 在 textWillChange/textDidChange 喂当前
  /// proxy 的 keyboardType+returnKeyType, 变了才发;
  /// RootView 收到后同类型也重建键盘视图。
  private lazy var hostFieldTypeSubject = PassthroughSubject<Void, Never>()
  public var hostFieldTypePublished: AnyPublisher<Void, Never> {
    hostFieldTypeSubject.eraseToAnyPublisher()
  }
  private var lastHostFieldSignature: String?

  /// isBaseline=true 只记签名不发通知: 键盘视图刚按当前
  /// 字段建好时调用。真实字段变化一律发——旧版把「第一次
  /// 记录」当基线吞掉, 若首次回调恰好发生在切进邮箱框后,
  /// 那次切换就永远不重排 (邮箱界面没修好的主因之一)。
  func noteHostFieldType(keyboardType: UIKeyboardType?, returnKeyType: UIReturnKeyType?, isBaseline: Bool = false) {
    let signature = "\(keyboardType?.rawValue ?? -1)/\(returnKeyType?.rawValue ?? -1)"
    guard signature != lastHostFieldSignature else { return }
    lastHostFieldSignature = signature
    if !isBaseline { hostFieldTypeSubject.send(()) }
  }

  /**
   The locale that is currently being used.

   当前使用的本地语言。

   This uses `Locale` instead of ``KeyboardLocale``, since
   keyboards can use locales that are not in that enum.

   这将使用 `Locale` 而不是 `KeyboardLocale``，因为键盘可以使用不在该枚举中的本地语言。
   */
//  @Published
//  public var locale = Locale.current

  /**
   The locales that are currently enabled for the keyboard.

   键盘当前启用的本地语言列表。
   */
//  @Published
//  public var locales: [Locale] = [.current]

  /**
   An custom locale to use when displaying other locales.

   自定义本地语言，用于显示其他本地语言。

   If no locale is specified, the ``locale`` will be used.

   如果未指定 locale，则将使用 ``locale``。
   */
//  @Published
//  public var localePresentationLocale: Locale?

  /**
   Whether or not the keyboard should (must) have a switch
   key for selecting the next keyboard.

   键盘是否应该（必须）有用于选择下一个键盘的切换键。
   */
  @Published
  public var needsInputModeSwitchKey = false

  /**
   Whether or not the context prefers autocomplete.

   上下文是否偏好自动完成。

   The property is set every time the proxy syncs with the
   controller. You can ignore it if you want.

   proxy 每次与 controller 同步时都会设置该属性。如果需要，可以忽略它。
   */
  @Published
  public var prefersAutocomplete = true

  /**
   The primary language that is currently being used.

   目前使用的主要语言。
   */
  @Published
  public var primaryLanguage: String?

  /**
   The screen size, which is used by some library features.

   屏幕尺寸，用于某些 Library 功能。
   */
  @Published
  public var screenSize = CGSize.zero

  /**
   The space long press behavior to use.

   空格长按的行为。
   */
  @Published
  public var spaceLongPressBehavior = SpaceLongPressBehavior.moveInputCursor

  /**
   The main text document proxy.
   */
  @Published
  public var mainTextDocumentProxy: UITextDocumentProxy = PreviewTextDocumentProxy()

  /**
   The text document proxy that is currently active.

   当前激活的 text document proxy。
   */
  @Published
  public var textDocumentProxy: UITextDocumentProxy = PreviewTextDocumentProxy()

  /**
   The text input mode of the input controller.

   controler 的文本输入模式。
   */
  @Published
  public var textInputMode: UITextInputMode?

  /**
   The input controller's current trait collection.

   controller 的当前特质集合。
   */
  @Published
  public var traitCollection = UITraitCollection()

  /// 候选区域状态
  @Published
  public var candidatesViewState: CandidateBarView.State = .collapse

  /**
   Hamster 应用配置
   */
  public var hamsterConfiguration: HamsterConfiguration?

  /// 上次读 build/hamster.plist 时的文件修改时间 (258:
  /// 符号栏编辑搬到设置 App 后, 键盘下次弹出要读新表;
  /// 只在 mtime 变了才重读解码, 平时弹出零开销——plist
  /// 全量解码约 28ms, 不能每次弹出都付)。
  private var hamsterConfigurationPlistMtime: Date?

  /**
   Create a context instance.

   创建 context 实例
   */
  public init() {}

  /**
   Create a context instance that is initially synced with
   the provided `controller` and that sets `screenSize` to
   the main screen size.

   创建一个 context 实例，初始时与提供的 `controller` 同步，并将 `screenSize` 设置为主屏幕尺寸。

   - Parameters:
   - controller: The controller with which the context should sync, if any.
   Context 应与之同步的 controller（如果有）。
   */
  public convenience init(
    controller: KeyboardInputViewController?
  ) {
    self.init()

    guard let controller = controller else { return }

    do {
      // 虽然通过 test performance 测试，ZippyJSONDecoder 比 plist 快一些，但通过 Instruments 工具观测，Plist 性能会更好一些
      // yaml 格式大约 122 ms
      // self.hamsterConfiguration = try HamsterConfigurationRepositories.shared.loadFromYAML(FileManager.hamsterConfigFileOnAppGroupBuild)
      // json 格式 40.96 ms/ 35 ms/ 41.76 ms
//      let data = try Data(contentsOf: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.json"))
//      self.hamsterConfiguration = try ZippyJSONDecoder().decode(HamsterConfiguration.self, from: data)
      // plist 格式大约 28.48 ms/ 27.59 ms
      let data = try Data(contentsOf: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.plist"))
      self.hamsterConfiguration = try PropertyListDecoder().decode(HamsterConfiguration.self, from: data)
      self.hamsterConfigurationPlistMtime = Self.hamsterPlistMtime()
    } catch {
      Logger.statistics.error("load build/hamster.yaml error: \(error.localizedDescription)")
    }

    // 初始键盘类型
    self.keyboardType = selectKeyboard

    // 用户通过键盘内菜单切换过九宫格/26键后, 以保存的选择为准 (持久化, 下次打开键盘保持)。
    // 仅当配置的主键盘本身就是中文主键盘 (26键/九宫格) 时才覆盖, 自定义键盘等不受影响。
    if let isNineGrid = UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid,
      selectKeyboard.isChinesePrimaryKeyboard || selectKeyboard.isChineseNineGrid
    {
      self.keyboardType = isNineGrid ? .chineseNineGrid : .chinese(.lowercased)
    }

    self.handleInputModeBuilder = { [unowned controller] from, with in
      controller.handleInputModeList(from: from, with: with)
    }

    sync(with: controller)
  }

  /// 重新读取 App Group 里 build/hamster.plist 的配置 (与 init 同一路)。
  /// 用途 (第 14 轮第 2 项): hamsterConfiguration 只在 init 时读一次;
  /// 若键盘在部署换 plist 的瞬间启动、读失败, 它会一直是 nil, 震动
  /// 设置就被永久缓存为 .noFeedback, 直到扩展进程被杀掉重起。返回
  /// 是否读成功; 失败时保留旧值 (不把已有的配置清掉)。
  @discardableResult
  func reloadHamsterConfiguration() -> Bool {
    do {
      let data = try Data(contentsOf: FileManager.appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.plist"))
      self.hamsterConfiguration = try PropertyListDecoder().decode(HamsterConfiguration.self, from: data)
      hamsterConfigurationPlistMtime = Self.hamsterPlistMtime()
      return true
    } catch {
      Logger.statistics.error("reload build/hamster.plist error: \(error.localizedDescription)")
      return false
    }
  }

  private static func hamsterPlistMtime() -> Date? {
    let path = FileManager.appGroupUserDataDirectoryURL
      .appendingPathComponent("/build/hamster.plist").path
    return (try? FileManager.default.attributesOfItem(atPath: path))?[
      .modificationDate] as? Date
  }

  /// plist 被外部 (设置 App 保存符号栏/其它设置, 或部署)
  /// 改过才重读 (258 B: 符号列下次弹出读新表)。键盘内
  /// 工具菜单改设置是同步写同一 plist 的, 重读到的与
  /// 内存一致, 不覆盖新值; mtime 没变直接返回, 弹出
  /// 路径只多一次 stat。配置为 nil 时走原 reload 路。
  func reloadHamsterConfigurationIfChanged() {
    guard hamsterConfiguration != nil else {
      reloadHamsterConfiguration()
      return
    }
    guard let mtime = Self.hamsterPlistMtime(),
          mtime != hamsterConfigurationPlistMtime else { return }
    reloadHamsterConfiguration()
  }

  /// 键盘内自己写了 hamster.plist 后登记新 mtime (270):
  /// 下次弹出 reloadHamsterConfigurationIfChanged 不把
  /// 自己刚写的值当外部改动重读/回滚; 外部 (设置 App)
  /// 再写仍按 mtime 变化重读。
  func noteHamsterPlistWritten() {
    hamsterConfigurationPlistMtime = Self.hamsterPlistMtime()
  }

  var handleInputModeBuilder: ((_ from: UIView, _ with: UIEvent) -> Void)?
  @objc func handleInputModeListFromView(from: UIView, with: UIEvent) {
    handleInputModeBuilder?(from, with)
  }

  // MARK: - Hamster Configuration

  /// 用户设置的键盘类型
  lazy var selectKeyboard: KeyboardType = {
    let defaultKeyboard: KeyboardType = .chinese(.lowercased)
    return hamsterConfiguration?.keyboard?.useKeyboardType?.keyboardType ?? defaultKeyboard
  }()

  /// 是否启用分号键
  lazy var displaySemicolonButton: Bool = hamsterConfiguration?.keyboard?.displaySemicolonButton ?? false

  /// 是否启用分类符号按键
  var displayClassifySymbolButton: Bool {
    hamsterConfiguration?.keyboard?.displayClassifySymbolButton ?? true
  }

  /// 是否启用中英切换键
  var displayChineseEnglishSwitchButton: Bool {
    hamsterConfiguration?.keyboard?.displayChineseEnglishSwitchButton ?? true
  }

  /// 空格左侧自定义按键
  var displaySpaceLeftButton: Bool {
    hamsterConfiguration?.keyboard?.displaySpaceLeftButton ?? false
  }

  var spaceLeftButtonProcessByRIME: Bool {
    hamsterConfiguration?.keyboard?.spaceLeftButtonProcessByRIME ?? true
  }

  /// 空格左侧按键键值
  var keyValueOfSpaceLeftButton: String {
    hamsterConfiguration?.keyboard?.keyValueOfSpaceLeftButton ?? ""
  }

  /// 空格右侧自定义按键
  var displaySpaceRightButton: Bool {
    hamsterConfiguration?.keyboard?.displaySpaceRightButton ?? false
  }

  var spaceRightButtonProcessByRIME: Bool {
    hamsterConfiguration?.keyboard?.spaceRightButtonProcessByRIME ?? true
  }

  /// 空格右侧按键键值
  var keyValueOfSpaceRightButton: String {
    hamsterConfiguration?.keyboard?.keyValueOfSpaceRightButton ?? ""
  }

  /// 中英切换键是否位于空格左侧
  var chineseEnglishSwitchButtonIsOnLeftOfSpaceButton: Bool {
    hamsterConfiguration?.keyboard?.chineseEnglishSwitchButtonIsOnLeftOfSpaceButton ?? true
  }

  /// 是否开启工具栏
  var enableToolbar: Bool {
    hamsterConfiguration?.toolbar?.enableToolbar ?? true
  }

  /// 是否开启按键气泡
  var displayButtonBubbles: Bool {
    (hamsterConfiguration?.keyboard?.displayButtonBubbles ?? false) && keyboardType.displayButtonBubbles
  }

  /// 工具栏应用图标按钮
  var displayAppIconButton: Bool {
    hamsterConfiguration?.toolbar?.displayAppIconButton ?? false
  }

  /// 工具栏键盘 dismiss 按键
  var displayKeyboardDismissButton: Bool {
    hamsterConfiguration?.toolbar?.displayKeyboardDismissButton ?? false
  }

  /// 数字九宫格符号列表
  var symbolsOfNumericNineGridKeyboard: [String] {
    hamsterConfiguration?.keyboard?.symbolsOfGridOfNumericKeyboard ?? []
  }

  /// 中文九宫格符号 (左侧标点边栏)。
  /// 显示前按标点样式转换 (栖字设置): english 时 ，。？！、；：
  /// 显示为 ,.?!\\;:; chinese 时反向转换。边栏点选直接上屏显示的
  /// 字符串 (见 ChineseNineGridKeyboard.didSelectItemAt), 所以这里
  /// 转换显示即转换上屏, 配置里存的原值不动。
  var symbolsOfChineseNineGridKeyboard: [String] {
    // 转换后去重 (保序): 配置里同时存了 ，和 , 时 english 下都会变
    // 成 ,, 边栏是 diffable snapshot, 重复 identifier 会崩。
    var seen = Set<String>()
    return (hamsterConfiguration?.keyboard?.symbolsOfChineseNineGridKeyboard ?? [])
      .map { punctuationStyledSymbol($0) }
      .filter { seen.insert($0).inserted }
  }

  /// 工具栏高度: 固定 48pt (build-105 反馈, 对 GistFlow 截图
  /// 实测: 工具行 48 + 首行键 inset 4 = 首行键面顶 52pt;
  /// 两边行距同为 58pt, 键盘偏高全在工具栏区——旧配置里存的
  /// 大值 (候选栏高设置已删, App 侧 normalize 写 50, 但键盘
  /// 扩展读到的是旧存量) 不再采信, 键盘侧直接钳制, 免得
  /// 没打开过新版 App 的存量配置把键盘撑高一截)。
  /// 候选态同高: 编码区 17 + 候选行 31, 候选字号 20~24 放得下。
  var heightOfToolbar: CGFloat {
    // 276: 59->58, 与 GistFlow 工具栏区实测一致
    // (首行键面顶距键盘顶 62 = 58+键 inset 4);
    // 配合行高 base-1 总高 286 = GistFlow。候选
    // cell 高 = 58-19-1 = 38 (275 为 39), 胶囊
    // 仍约 36, 不回退 275 的气泡加大。
    58
  }

  /// 工具栏编码区 (拼音行) 高度: 固定 17pt, 不采信存量配置
  /// (build-109 反馈: 旧值 10 把 12pt 拼音字挤在顶边裁掉;
  /// 17pt 放 14pt medium 拼音, 紧贴候选行上方不裁字)。
  var heightOfCodingArea: CGFloat {
    17
  }

  /// 键盘高度缩放 (偏好设置 keyboardHeightScale): 默认 1.0,
  /// 钳制 0.85~1.20 防设置页滑杆/手改配置把键盘撑爆或压扁;
  /// 只缩放按键行高 (KeyboardLayoutConfiguration.standard),
  /// 工具栏/候选栏高度不变。
  var keyboardHeightScale: CGFloat {
    let scale = hamsterConfiguration?.keyboard?.keyboardHeightScale ?? 1.0
    return CGFloat(min(1.20, max(0.85, scale)))
  }

  /// 候选字号 (偏好设置 candidateFontSize): 默认 20pt,
  /// 钳制 14~28。nil 时回落旧 toolbar.candidateWordFontSize,
  /// 再没有才用 20 (见 StandardKeyboardAppearance.candidateBarStyle)。
  var candidateFontSize: CGFloat? {
    guard let size = hamsterConfiguration?.keyboard?.candidateFontSize else { return nil }
    return CGFloat(min(28, max(14, size)))
  }

  /// 键盘颜色主题 (偏好设置 qiziColorTheme), 原样透传给 QiziTheme。
  var qiziColorTheme: String? {
    hamsterConfiguration?.keyboard?.qiziColorTheme
  }

  var numberKeyProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    hamsterConfiguration?.keyboard?.numberKeyProcessByRimeOnNineGridOfNumericKeyboard ?? false
  }

  var leftSymbolProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    hamsterConfiguration?.keyboard?.leftSymbolProcessByRimeOnNineGridOfNumericKeyboard ?? false
  }

  var rightSymbolProcessByRimeOnNineGridOfNumericKeyboard: Bool {
    hamsterConfiguration?.keyboard?.rightSymbolProcessByRimeOnNineGridOfNumericKeyboard ?? false
  }

  /// 分类符号键盘状态
  var classifySymbolKeyboardLockState: Bool {
    get {
      UserDefaults.standard.bool(forKey: "com.ihsiao.apps.hamster.keyboard.classifySymbolKeyboard.lockState")
    }
    set {
      UserDefaults.standard.set(newValue, forKey: "com.ihsiao.apps.hamster.keyboard.classifySymbolKeyboard.lockState")
    }
  }

  /// 内置键盘划动配置
  var keyboardSwipe: [KeyboardType: [KeyboardAction: [KeySwipe]]] {
    hamsterConfiguration?.swipe?.keyboardSwipeMapping ?? [:]
  }

  /// 关闭划动显示文本
  var disableSwipeLabel: Bool {
    hamsterConfiguration?.keyboard?.disableSwipeLabel ?? false
  }

  /// 上划显示在左侧
  var upSwipeOnLeft: Bool {
    hamsterConfiguration?.keyboard?.upSwipeOnLeft ?? true
  }

  /// 划动上下布局
  var swipeLabelUpAndDownLayout: Bool {
    hamsterConfiguration?.keyboard?.swipeLabelUpAndDownLayout ?? false
  }

  /// 划动上下不规则布局
  var swipeLabelUpAndDownIrregularLayout: Bool {
    hamsterConfiguration?.keyboard?.swipeLabelUpAndDownIrregularLayout ?? false
  }

  /// 自定义键盘
  var keyboards: [Keyboard] {
    hamsterConfiguration?.keyboards ?? []
  }

  /// 是否启用内嵌输入模式
  var enableEmbeddedInputMode: Bool {
    hamsterConfiguration?.keyboard?.enableEmbeddedInputMode ?? false
  }

  /// 是否开启划动分页
  var swipePaging: Bool {
    hamsterConfiguration?.toolbar?.swipePaging ?? true
  }

  /// Shift 状态锁定
  var lockShiftState: Bool {
    hamsterConfiguration?.keyboard?.lockShiftState ?? false
  }

  /// 成对符号全表 (烘进代码, 符号设置页已删): 成对上屏与
  /// 光标居中共用这一张表——输入开符号自动带上闭符号,
  /// 光标回到中间。旧配置 (hamster.yaml) 里的
  /// pairsOfSymbols / symbolsOfCursorBack 自定义值不再读取,
  /// 解码时未知键自动忽略, 无需迁移。
  /// ASCII 单引号 '' 不在表里: 英文里它是缩写撇 (don't), 配对会打坏单词;
  /// 中文单引号 ‘’ 是独立开闭符, 可以配对。
  static let builtinPairSymbols: [String] = [
    "[]", "()", "{}", "（）", "【】", "「」", "『』",
    "《》", "〈〉", "〔〕", "［］", "\"\"", "“”", "‘’",
  ]

  /// 返回主键盘: 在符号键盘输入这些符号后自动返回主键盘。
  /// 同样烘进代码, 旧配置 symbolsOfReturnToMainKeyboard 不再读取。
  static let builtinReturnToMainSymbols: [String] = ["，", "。", "！"]

  /// 光标回退: 成对符号上屏后光标回到中间。
  func cursorBackOfSymbols(key: String) -> Bool {
    Self.builtinPairSymbols.contains(key)
  }

  /// 成对上屏符号: 输入是某对符号的开符号时返回整对, 否则原样返回。
  /// 空键直接原样返回 (空串是所有串的前缀, 不守住会误配成第一对)。
  func getPairSymbols(_ key: String) -> String {
    guard !key.isEmpty else { return key }
    if let pairValue = Self.builtinPairSymbols.first(where: { $0.hasPrefix(key) }) {
      return pairValue
    }
    return key
  }

  /// 该键是不是某个成对符号的闭符号 (按到闭符号时越过用)。
  func isPairedSymbolCloser(_ key: String) -> Bool {
    guard key.count == 1 else { return false }
    return Self.builtinPairSymbols.contains(where: { $0.hasSuffix(key) && $0.count == 2 })
  }

  /// 返回主键盘
  func returnToPrimaryKeyboardOfSymbols(key: String) -> Bool {
    Self.builtinReturnToMainSymbols.contains(key)
  }

  /// 划动阈值
  var distanceThreshold: CGFloat {
    // 最小划动距离下限 32pt (2026-11-23): 旧默认值 20pt 时, 点按时手指轻微上飘
    // 就会误触上滑 (误输数字); 32pt 约为 3/4 个键高, 需有意的上滑才触发。
    // 配置中设了更大的值时以配置为准; 配置值小于 32 时按 32 执行。
    // 注意: 应用只在首次运行时从 hamster.yaml 读配置, 老用户配置里的旧值 20
    // 不会自动更新, 所以下限必须在代码里 enforced, 只改 YAML 不够。
    max(32, CGFloat(hamsterConfiguration?.swipe?.distanceThreshold ?? 32))
  }

  /// 上滑专用的向上距离阈值 (热修复 2026-11-24): 只看向上分量
  /// (-distanceY)。32pt 时点按抬手的轻微上飘仍会误触上滑, 所以上滑
  /// 另要一个更大的值: 默认 48pt, 约 0.85 个键高 (键高 56pt), 需要
  /// 有意地向上划满将近一个键高才触发。下限 32pt, 与 distanceThreshold
  /// 同理在代码里 enforced (老用户配置不自动更新)。
  var swipeUpDistanceThreshold: CGFloat {
    max(32, CGFloat(hamsterConfiguration?.swipe?.swipeUpDistanceThreshold ?? 48))
  }

  /// 滑动角度正切阈值
  var tangentThreshold: CGFloat {
    hamsterConfiguration?.swipe?.tangentThreshold ?? 0.268
  }

  /// 长按延迟时间
  var longPressDelay: Double? {
    hamsterConfiguration?.swipe?.longPressDelay
  }

  // 是否启用空格加载文本
  var enableLoadingTextForSpaceButton: Bool {
    hamsterConfiguration?.keyboard?.enableLoadingTextForSpaceButton ?? false
  }

  // 空格按钮加载文本
  var loadingTextForSpaceButton: String {
    hamsterConfiguration?.keyboard?.loadingTextForSpaceButton ?? ""
  }

  // 空格按钮长显文本
  var labelTextForSpaceButton: String {
    hamsterConfiguration?.keyboard?.labelTextForSpaceButton ?? ""
  }

  // 空格按钮长显为当前输入方案
  // 当开启此选项后，labelForSpaceButton 设置的值无效
  var showCurrentInputSchemaNameForSpaceButton: Bool {
    hamsterConfiguration?.keyboard?.showCurrentInputSchemaNameForSpaceButton ?? false
  }

  // 空格按钮加载文字显示当前输入方案
  // 当开启此选项后， loadingTextForSpaceButton 设置的值无效
  var showCurrentInputSchemaNameOnLoadingTextForSpaceButton: Bool {
    hamsterConfiguration?.keyboard?.showCurrentInputSchemaNameOnLoadingTextForSpaceButton ?? false
  }

  var showUppercasedCharacterOnChineseKeyboard: Bool {
    hamsterConfiguration?.keyboard?.showUppercasedCharacterOnChineseKeyboard ?? true
  }

  var enableNineGridOfNumericKeyboard: Bool {
    hamsterConfiguration?.keyboard?.enableNineGridOfNumericKeyboard ?? false
  }

  var enableClassifySymbolicKeyboard: Bool {
    hamsterConfiguration?.keyboard?.enableSymbolKeyboard ?? false
  }

  var enableButtonUnderBorder: Bool {
    hamsterConfiguration?.keyboard?.enableButtonUnderBorder ?? false // 栖字 v4 默认扁平
  }

  /// 显示表情按键 (栖字设置: 键盘页, 默认显示)。
  /// 关掉后九宫格右列第三行留空位 (.none)、26 键底行去掉表情键。
  var displayEmojiButton: Bool {
    hamsterConfiguration?.keyboard?.displayEmojiButton ?? true
  }

  /// 上划快捷输入 (栖字设置: 键盘页, 默认开)。
  /// 关掉后上划不触发 (含空格上划 0、回退上划清空), 角标也不显示;
  /// 下滑/左滑/右滑不受影响。
  var enableSwipeUpQuickInput: Bool {
    hamsterConfiguration?.keyboard?.enableSwipeUpQuickInput ?? true
  }

  /// 标点样式 (栖字设置: 键盘页): "chinese" 中文标点 (默认) /
  /// "english" 英文标点。配置里写了别的值时按 chinese 处理
  /// (只有精确等于 "english" 才算英文, 见 isEnglishPunctuationStyle)。
  var punctuationStyle: String {
    hamsterConfiguration?.keyboard?.punctuationStyle ?? "chinese"
  }

  var isEnglishPunctuationStyle: Bool {
    punctuationStyle == "english"
  }

  /// 中英文之间自动加空格 (栖字设置: 键盘页, 默认关)。
  var autoSpaceBetweenChineseAndEnglish: Bool {
    hamsterConfiguration?.keyboard?.autoSpaceBetweenChineseAndEnglish ?? false
  }

  /// 中文与数字之间自动加空格 (栖字设置: 键盘页, 默认关)。
  var autoSpaceBetweenChineseAndNumber: Bool {
    hamsterConfiguration?.keyboard?.autoSpaceBetweenChineseAndNumber ?? false
  }

  /// 中英文标点对照 (栖字标点样式): 只映射这 7 对已知标点,
  /// 其余符号 (… ~ ' 等) 原样保留。
  private static let chineseToEnglishPunctuation: [String: String] = [
    "，": ",", "。": ".", "？": "?", "！": "!",
    "、": "\\", "；": ";", "：": ":",
  ]

  /// 按当前标点样式转换单个符号: english 时中文标点换英文,
  /// chinese 时反过来 (配置里存的是英文标点也换回中文)。
  /// 多字符符号与不在对照表里的符号原样返回。
  func punctuationStyledSymbol(_ symbol: String) -> String {
    guard symbol.count == 1 else { return symbol }
    if isEnglishPunctuationStyle {
      return Self.chineseToEnglishPunctuation[symbol] ?? symbol
    }
    return Self.chineseToEnglishPunctuation.first(where: { $0.value == symbol })?.key ?? symbol
  }
}

// MARK: - Public iOS/tvOS Properties

public extension KeyboardContext {
  /**
   The current trait collection's color scheme.

   当前特征集合中的配色方案。
   */
  var colorScheme: UIUserInterfaceStyle {
    traitCollection.userInterfaceStyle
  }

  /**
   The current keyboard appearance, with `.light` fallback.

   当前键盘外观，使用 `.light` 后备。
   */
  var keyboardAppearance: UIKeyboardAppearance {
    textDocumentProxy.keyboardAppearance ?? .default
  }
}

// MARK: - Public Properties

public extension KeyboardContext {
  /**
   The standard auto-capitalization type that will be used
   by the keyboard.

   键盘将使用的标准自动大写类型。

   This is by default fetched from the text document proxy
   for iOS and tvOS and is `.none` for all other platforms.
   You can set ``autocapitalizationTypeOverride`` to set a
   custom value that overrides the default one.

   默认情况下，iOS 和 tvOS 会从 documentProxy 获取该值，所有其他平台则为 `.none`。
   你可以设置 ``autocapitalizationTypeOverride`` 来设置一个覆盖默认值的自定义值。
   */
  var autocapitalizationType: KeyboardAutocapitalizationType? {
    autocapitalizationTypeOverride ?? textDocumentProxy.autocapitalizationType?.keyboardType
  }

  /**
   Whether or not the context specifies that we should use
   a dark color scheme.
   */
  var hasDarkColorScheme: Bool {
    colorScheme == .dark
  }

  /**
   Try to map the current ``locale`` to a keyboard locale.

   尝试将当前的 ``locale`` 映射到键盘的 locale。
   */
//  var keyboardLocale: KeyboardLocale? {
//    KeyboardLocale.allCases.first { $0.localeIdentifier == locale.identifier }
//  }
}

// MARK: - Public Functions

public extension KeyboardContext {
  /**
   Whether or not the context has multiple locales.

   上下文是否有多个本地语言。
   */
//  var hasMultipleLocales: Bool {
//    locales.count > 1
//  }

  /**
   Whether or not the context has a certain locale.

   上下文是否具有特定的语言。
   */
//  func hasKeyboardLocale(_ locale: KeyboardLocale) -> Bool {
//    self.locale.identifier == locale.localeIdentifier
//  }

  /**
   Whether or not the context has a certain keyboard type.

   是否有特定的键盘类型。
   */
  func hasKeyboardType(_ type: KeyboardType) -> Bool {
    keyboardType == type
  }

  /**
   Select the next locale in ``locales``, depending on the
   ``locale``. If ``locale`` is last in ``locales`` or not
   in the list, the first list locale is selected.

   根据 ``locale`` 选择 ``locales`` 中的下一个本地语言。如果 ``locale`` 是 ``locales`` 中的最后一个或不在列表中，则选择列表中的第一个 locale。
   */
//  func selectNextLocale() {
//    let fallback = locales.first ?? locale
//    guard let currentIndex = locales.firstIndex(of: locale) else { return locale = fallback }
//    let nextIndex = currentIndex.advanced(by: 1)
//    guard locales.count > nextIndex else { return locale = fallback }
//    locale = locales[nextIndex]
//  }

  /**
   Set ``keyboardType`` to the provided `type`.

   设置键盘类型
   */
  func setKeyboardType(_ type: KeyboardType) {
    // 中/英往返 (build #53 反馈第 4 项): 进英文时记下当前中文布局,
    // 英文侧“中”键按它回去 (见 returnToChineseKeyboardType); 进中文
    // 布局时清掉 (记录已消费, 下次进英文再记)。只记 26 键/九宫格——
    // 只有这两个布局有中/英键; 123/符号页不记不清除。空格上滑
    // #中英切换不走这里 (它只切 asciiMode、不切布局, 见 switchEnglishChinese)。
    if type.isAlphabetic && (keyboardType.isChinesePrimaryKeyboard || keyboardType.isChineseNineGrid) {
      lastChineseKeyboardType = keyboardType
    } else if type.isChinesePrimaryKeyboard || type.isChineseNineGrid {
      lastChineseKeyboardType = nil
    }
    // 进数字九宫格先记入口来源 (返回键行为按来源分,
    // 见 numericNineGridEntrySource)。从符号/表情等次级
    // 键盘回数字页时保留原来源 (那是同一趟数字页往返,
    // 不是新入口); 其余入口按进来时的键盘重新记。
    if type.isNumberNineGrid, !keyboardType.isNumberNineGrid {
      switch keyboardType {
      case .chineseNineGrid:
        numericNineGridEntrySource = .chineseNineGrid
      case .chinese, .alphabetic, .custom:
        numericNineGridEntrySource = .twentySixKey
      default:
        if numericNineGridEntrySource == nil {
          numericNineGridEntrySource = .other
        }
      }
    }
    // 中文九键进数字页不压导航栈 (build-121 前行为:
    // 数字页不在返回栈里, 返回直回九键, 见 navigateBack)。
    if type.isNumberNineGrid, keyboardType.isChineseNineGrid {
      keyboardType = type
      keyboardTypeSubject.send(type)
      return
    }
    // 26键进数字页长按返回直达中文九键是"回家"语义,
    // 不是普通前进一层: 清空导航栈再切, 否则离开数字页
    // 时把数字页压栈, 之后九键 -> 123 -> 返回会被回退
    // 检测误判成"回数字页的上一层" (如英文来源时返回
    // 英文而不是刚离开的中文九键)。
    if type.isChineseNineGrid, keyboardType.isNumberNineGrid {
      keyboardNavigationStack.removeAll()
      numericNineGridEntrySource = nil
      lastChineseKeyboardType = nil
      keyboardType = type
      keyboardTypeSubject.send(type)
      return
    }
    // 回到主键盘 (中文26/九键/英文/自定义) 即离开数字页
    // 这一趟, 入口来源清空; 去符号/表情等次级键盘保留,
    // 回数字页时返回键行为不变。
    if type.isPrimaryKeyboard(keyboards) {
      numericNineGridEntrySource = nil
    }
    // 导航栈维护 (返回键回上一键盘):
    // - 同族切换 (shift 大小写/重复设同一类型) 不是导航, 不入栈;
    // - 显式切回栈顶 (数字页「中文」键回九键、英文侧「中」键
    //   回中文、工具栏九键/26键往返) 视为后退一步, 弹出栈顶
    //   而不是把当前键盘再压回去, 往返不增长、不成环;
    // - 其余切换把离开的键盘压栈 (大小写归一到小写, 返回
    //   不带 caps 状态), 深度封顶丢最旧。
    if Self.keyboardFamily(of: type) == Self.keyboardFamily(of: keyboardType) {
      // 同族: 栈不动。
    } else if let top = keyboardNavigationStack.last,
              Self.keyboardFamily(of: top) == Self.keyboardFamily(of: type) {
      keyboardNavigationStack.removeLast()
    } else {
      keyboardNavigationStack.append(Self.normalizedForNavigationStack(keyboardType))
      if keyboardNavigationStack.count > Self.keyboardNavigationStackLimit {
        keyboardNavigationStack.removeFirst(
          keyboardNavigationStack.count - Self.keyboardNavigationStackLimit)
      }
    }
    keyboardType = type
    keyboardTypeSubject.send(type)
  }

  /// 键盘族标识: 大小写变体同族 (chinese/alphabetic/custom
  /// 按名字), 其余类型各自成族。用 id 归一: chinese 的 id
  /// 带 casing, 这里单独映射。
  private static func keyboardFamily(of type: KeyboardType) -> String {
    switch type {
    case .chinese: return "chinese"
    case .alphabetic: return "alphabetic"
    case .custom(let name, _): return "custom_\(name)"
    default: return type.id
    }
  }

  /// 入栈归一: 大小写变体存小写档, 返回时不恢复 caps。
  private static func normalizedForNavigationStack(_ type: KeyboardType) -> KeyboardType {
    switch type {
    case .chinese: return .chinese(.lowercased)
    case .alphabetic: return .alphabetic(.lowercased)
    case .custom(let name, _): return .custom(named: name, case: .lowercased)
    default: return type
    }
  }

  /// 返回上一键盘 (返回键短按/表情面板返回): 弹出栈顶并
  /// 切过去, 不把当前键盘压回去。栈空 (刚弹出键盘/已收起
  /// 重置过) 回配置主键盘。返回实际切到的类型。
  @discardableResult
  func navigateBack() -> KeyboardType {
    // 中文九键进来的数字页: build-121 前行为, 返回直回
    // 中文九键, 不读不写导航栈 (进数字页时也没压栈)。
    if keyboardType.isNumberNineGrid,
       numericNineGridEntrySource == .chineseNineGrid {
      numericNineGridEntrySource = nil
      lastChineseKeyboardType = nil
      keyboardType = .chineseNineGrid
      keyboardTypeSubject.send(.chineseNineGrid)
      return .chineseNineGrid
    }
    // 跳过与当前同族的残留项 (理论上维护规则已避免, 兜底)。
    while let top = keyboardNavigationStack.last,
          Self.keyboardFamily(of: top) == Self.keyboardFamily(of: keyboardType) {
      keyboardNavigationStack.removeLast()
    }
    let target = keyboardNavigationStack.popLast() ?? selectKeyboard
    // 直接赋值 + 发通知, 不走 setKeyboardType 的入栈逻辑;
    // 回中文布局清 lastChineseKeyboardType 记录 (已消费),
    // 回英文时原记录仍在, 英文侧「中」键照常回中文布局。
    // 回主键盘清数字页入口来源; 回数字页 (符号/表情返回)
    // 保留来源, 数字页返回键行为不变。
    if target.isPrimaryKeyboard(keyboards) {
      numericNineGridEntrySource = nil
    }
    if target.isChinesePrimaryKeyboard || target.isChineseNineGrid {
      lastChineseKeyboardType = nil
    }
    keyboardType = target
    keyboardTypeSubject.send(target)
    return target
  }

  /// 回主键盘 (符号上屏自动返回等"回主键盘"语义): 沿栈
  /// 弹出直到主键盘 (中文26/九键/英文/自定义主键盘),
  /// 中间次级键盘一并丢弃; 栈里没有主键盘回配置主键盘。
  @discardableResult
  func returnToPrimaryKeyboard() -> KeyboardType {
    while let top = keyboardNavigationStack.last {
      keyboardNavigationStack.removeLast()
      if top.isPrimaryKeyboard(keyboards),
         Self.keyboardFamily(of: top) != Self.keyboardFamily(of: keyboardType) {
        numericNineGridEntrySource = nil
        if top.isChinesePrimaryKeyboard || top.isChineseNineGrid {
          lastChineseKeyboardType = nil
        }
        keyboardType = top
        keyboardTypeSubject.send(top)
        return top
      }
    }
    let target = selectKeyboard
    numericNineGridEntrySource = nil
    keyboardType = target
    keyboardTypeSubject.send(target)
    return target
  }

  /// 清空导航栈 (键盘收起时): 下次弹出若停在次级键盘,
  /// 返回键回配置主键盘, 不回上次会话的来源。
  func resetKeyboardNavigationStack() {
    keyboardNavigationStack.removeAll()
    numericNineGridEntrySource = nil
  }

  /**
   Set ``locale`` to the provided `locale`.

   设置当前语言
   */
//  func setLocale(_ locale: Locale) {
//    self.locale = locale
//  }

  /**
   Set ``locale`` to the provided keyboard `locale`.

   根据 KeyboardLocale 类型设置当前语言
   */
//  func setLocale(_ locale: KeyboardLocale) {
//    self.locale = locale.locale
//  }

  /**
   Set ``locales`` to the provided `locales`.
   */
//  func setLocales(_ locales: [Locale]) {
//    self.locales = locales
//  }

  /**
   Set ``locales`` to the provided keyboard `locales`.
   */
//  func setLocales(_ locales: [KeyboardLocale]) {
//    self.locales = locales.map { $0.locale }
//  }
}

// MARK: - iOS/tvOS syncing

extension KeyboardContext {
  /**
   Sync the context with the current state of the keyboard
   input view controller.

   将上下文与键盘输入视图控制器的当前状态同步。
   */
  func sync(with controller: KeyboardInputViewController) {
    DispatchQueue.main.async {
      self.syncAfterAsync(with: controller)
    }
  }

  /**
   Perform this after an async delay, to make sure that we
   have the latest information.

   将上下文与键盘输入视图控制器的当前状态同步。
   */
  func syncAfterAsync(with controller: KeyboardInputViewController) {
//    if hasDictationKey != controller.hasDictationKey {
//      hasDictationKey = controller.hasDictationKey
//    }
    if hasFullAccess != controller.hasFullAccess {
      hasFullAccess = controller.hasFullAccess
    }
    if needsInputModeSwitchKey != controller.needsInputModeSwitchKey {
      needsInputModeSwitchKey = controller.needsInputModeSwitchKey
    }
    if primaryLanguage != controller.primaryLanguage {
      primaryLanguage = controller.primaryLanguage
    }
    if interfaceOrientation != controller.orientation {
      interfaceOrientation = controller.orientation
    }

    let newPrefersAutocomplete = keyboardType.prefersAutocomplete && (textDocumentProxy.keyboardType?.prefersAutocomplete ?? true)
    if prefersAutocomplete != newPrefersAutocomplete {
      prefersAutocomplete = newPrefersAutocomplete
    }

    if screenSize != controller.screenSize {
      screenSize = controller.screenSize
    }

    if mainTextDocumentProxy === controller.mainTextDocumentProxy {} else {
      mainTextDocumentProxy = controller.mainTextDocumentProxy
    }
    if textDocumentProxy === controller.textDocumentProxy {} else {
      textDocumentProxy = controller.textDocumentProxy
    }
    if textInputMode != controller.textInputMode {
      textInputMode = controller.textInputMode
    }
    if traitCollection != controller.traitCollection {
      traitCollection = controller.traitCollection
    }
  }

  func syncAfterLayout(with controller: KeyboardInputViewController) {
    syncIsFloating(with: controller)
    if controller.orientation == interfaceOrientation { return }
    sync(with: controller)
  }

  /**
   Perform a sync to check if the keyboard is floating.
   */
  func syncIsFloating(with controller: KeyboardInputViewController) {
    let isFloating = controller.view.frame.width < screenSize.width / 2
    if isKeyboardFloating == isFloating { return }
    isKeyboardFloating = isFloating
  }
}

private extension UIInputViewController {
  var orientation: InterfaceOrientation {
    view.window?.screen.interfaceOrientation ?? .portrait
  }

  var screenSize: CGSize {
    view.window?.screen.bounds.size ?? .zero
  }
}

private extension KeyboardType {
  /// 检测键盘是否为主键盘类型，用于点击符号返回主键盘
  func isPrimaryKeyboard(_ customKeyboards: [Keyboard]) -> Bool {
    switch self {
    case .chinese, .alphabetic, .chineseNineGrid: return true
    case .custom(let name, _):
      if let keyboard = customKeyboards.first(where: { $0.name == name }) {
        return keyboard.isPrimary
      }
      return false
    default:
      return false
    }
  }
}
