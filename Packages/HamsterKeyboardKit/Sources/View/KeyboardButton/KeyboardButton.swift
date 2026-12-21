//
//  KeyboardButton.swift
//
//
//  Created by morse on 2023/8/6.
//

import HamsterKit
import OSLog
import UIKit

/// 键盘键盘
public class KeyboardButton: UIControl {
  typealias ButtonBounds = CGSize

  // MARK: - Properties

  /// 布局中所处行，从 0 开始
  let row: Int

  /// 布局中所处列，从 0 开始
  let column: Int

  /// 是否用来填充空白
  /// 如: 标准键盘第二行 A 键的右边, L 键的左边等
  let isSpacer: Bool

  /// 对应布局的 item，存储按键的 action 信息
  /// 注意：item中尺寸信息在自动布局中不在使用了，这些信息在 SwiftUI 布局中使用
  var item: KeyboardLayoutItem

  /// 按键对应操作的处理类
  let actionHandler: KeyboardActionHandler

  /// 键盘上下文
  let keyboardContext: KeyboardContext

  let rimeContext: RimeContext

  /// 键盘外观
  let appearance: KeyboardAppearance

  /// 呼出的上下文
  let calloutContext: KeyboardCalloutContext

  /// 设备方向
  var interfaceOrientation: InterfaceOrientation

  /// iPad 浮动模式
  var isKeyboardFloating: Bool

  /// 用来缓存是否需要重新计算 UnderShape
  var oldUnderShapeFrame: CGRect

  var oldBounds: CGRect = .zero

  // MARK: - touch state

  // 按钮按下状态
  var isPressed = false

  /// 按钮长按开始时间
  var longPressDate: Date? = nil

  /// 按钮重复开始时间
  var repeatDate: Date? = nil

  /// 手势开始时间戳
  var touchBeginTimestamp: TimeInterval? = nil

  /// 轻扫手势处理
  var swipeGestureHandle: (() -> Void)?

  /// 是否正在显示上滑气泡 (上滑触发时气泡显示上滑字符, 与点按气泡不同)。
  /// 识别窗口过期导致上滑取消时靠它收掉气泡; 松手/取消时 removeInputCallout
  /// 会一并把它清掉。
  var isShowingSwipeCallout = false

  /// 拖动开始位置
  var dragStartLocation: CGPoint? = nil

  /// 最后一次拖拽的位置
  var lastDragLocation: CGPoint? = nil

  /// 是否触发 .release 操作
  /// 注意：
  /// 1. 长按空格状态下不应该触发 release
  /// 2. 在 calloutContext 呼出开始显示的时候，不应触发 release
  var shouldApplyReleaseAction = true

  /// 在按钮 bounds 外，仍然可以触发 .release 操作的区域大小的百分比
  /// 默认为 `0.75`，即把按钮 bounds 的 size 在扩大这个值
  /// 注意：这个值需要与划动的阈值相配合
  let releaseOutsideTolerance: Double = 0.75

  let repeatTimer: RepeatGestureTimer = .shared

  /// 长按触发时长: 每次按下现读配置 (旧实现是 lazy var, 按键实例
  /// 首次使用时捕获一次, 设置里改了长按时长要等键盘重建才生效,
  /// 表现为「改了没反应」)。默认 350ms, 钳制在设置滑杆的
  /// 250~600ms 范围内 (老配置里写了范围外的值也不越界)。
  var longPressDelay: TimeInterval {
    let configured = keyboardContext.longPressDelay ?? 0.35
    return min(0.6, max(0.25, configured))
  }

  // MARK: - 空格长按语音/移光标状态 (仅空格键用, 见 KeyboardButton+Touch)

  /// 本次按压是否已判定为移光标 (位移先达 10pt): 不再触发语音。
  var spaceCursorDragClaimed = false

  /// 本次按压是否已被语音听写接管 (含已取消等松开)。
  var spaceVoiceClaimed = false

  /// 本次按压至今的最大位移 (pt): 长按成立时 <10 才触发语音,
  /// 否则视为移光标/上滑意图, 本次不触发语音。
  var spaceMaxDisplacement: CGFloat = 0

  // MARK: - 回退键「清空内容」气泡状态 (仅回退键用, 见 KeyboardButton+Touch)

  /// 本次按压已弹出清空气泡: 手指跟踪中, 松手位置决定删/取消,
  /// 不再触发 release/重复删除。
  var clearAllBubbleActive = false

  /// 手指当前是否在气泡上 (高亮态, 松手即确认)。
  var clearAllBubbleHighlighted = false

  // MARK: - 中英键长按布局气泡状态 (仅中英切换键用)

  /// 本次按压已弹出九键/26键气泡: 手指跟踪中, 松手位置
  /// 决定切换/钉住点选/取消, 不再触发 release (中英切换)。
  var layoutBubbleActive = false

  /// 展示中的布局气泡 (钉住点选后所有权转给遮罩层, 这里清空)。
  var layoutBubbleView: LayoutSwitchBubbleView?

  let repeatDelay: TimeInterval = GestureButtonDefaults.repeatDelay

  var userInterfaceStyle: UIUserInterfaceStyle
  private var enableButtonUnderBorder: Bool

  // MARK: - subview

  /// 按键内容视图
  lazy var buttonContentView: KeyboardButtonContentView = {
    let contentView = KeyboardButtonContentView(
      item: item,
      style: normalButtonStyle,
      appearance: appearance,
      keyboardContext: keyboardContext,
      rimeContext: rimeContext)
    return contentView
  }()

  // 按钮底部立体阴影
  lazy var underShadowShape: CAShapeLayer = {
    let layer = CAShapeLayer()
    return layer
  }()

  // 输入按键气泡
  lazy var inputCalloutView: InputCalloutView = {
    let view = InputCalloutView(
      calloutContext: calloutContext.input,
      keyboardContext: keyboardContext,
      style: inputCalloutStyle)
    return view
  }()

  // MARK: - 计算属性

  /// 按钮样式
  /// 注意：action 与 是否按下的状态 isPressed 决定按钮样式
  lazy var normalButtonStyle: KeyboardButtonStyle = self.getButtonStyle(isPressed: false)
  lazy var pressedButtonStyle: KeyboardButtonStyle = self.getButtonStyle(isPressed: true)

  /// 布局配置
  var layoutConfig: KeyboardLayoutConfiguration {
    return .standard(for: keyboardContext)
  }

  /// input呼出样式
  var inputCalloutStyle: KeyboardInputCalloutStyle {
    var style = appearance.inputCalloutStyle
    let insets = item.insets
    style.callout.buttonInset = insets
    return style
  }

  /// 长按呼出样式
  var actionCalloutStyle: KeyboardActionCalloutStyle {
    var style = appearance.actionCalloutStyle
    let insets = item.insets
    style.callout.buttonInset = insets
    return style
  }

//  override public var isHighlighted: Bool {
//    didSet {
//      updateButtonStyle(isPressed: isHighlighted)
//    }
//  }

  // MARK: - Initializations

  init(
    row: Int,
    column: Int,
    item: KeyboardLayoutItem,
    actionHandler: KeyboardActionHandler,
    keyboardContext: KeyboardContext,
    rimeContext: RimeContext,
    calloutContext: KeyboardCalloutContext,
    appearance: KeyboardAppearance)
  {
    self.row = row
    self.column = column
    self.item = item
    self.isSpacer = item.action.isSpacer
    self.actionHandler = actionHandler
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext
    self.calloutContext = calloutContext
    self.appearance = appearance
    self.interfaceOrientation = keyboardContext.interfaceOrientation
    self.userInterfaceStyle = keyboardContext.colorScheme
    self.isKeyboardFloating = keyboardContext.isKeyboardFloating
    self.oldUnderShapeFrame = .zero
    self.enableButtonUnderBorder = keyboardContext.enableButtonUnderBorder

    super.init(frame: .zero)

    self.isHidden = isSpacer ? true : false
    if item.action == .nextKeyboard {
      self.addTarget(self, action: #selector(handleInputModeListFromView(from: with:)), for: .allEvents)
    }

    setupButtonContentView()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    RepeatGestureTimer.shared.stop()
  }

  // MARK: - Layout Functions

  /// 设置按钮内容视图
  func setupButtonContentView() {
    addSubview(buttonContentView)

    // 初始状态样式
    let style = normalButtonStyle

    // 按钮样式
    buttonContentView.backgroundColor = style.backgroundColor
    if let color = style.border?.color {
      buttonContentView.layer.borderColor = color.cgColor
      buttonContentView.layer.borderWidth = style.border?.size ?? 1
    }
  }

  override public func layoutSubviews() {
    super.layoutSubviews()
    guard isHidden == false else { return }

    if oldBounds != self.bounds {
      oldBounds = self.bounds

      // 宽度为 0 时，不在计算 frame
      if oldBounds.width == .zero || oldBounds.height == .zero {
        if enableButtonUnderBorder {
          underShadowShape.path = .none
        }
        buttonContentView.frame = .zero
        return
      }

      CATransaction.begin()
      CATransaction.setDisableActions(true)

      let insets = item.insets
      // Logger.statistics.debug("button layoutSubviews(): row: \(self.row), column: \(self.column), rowHeight: \(insets.yamlString)")

      let bounds = oldBounds.inset(by: insets)
      buttonContentView.frame = bounds
      // Logger.statistics.debug("button content row: \(self.row), column: \(self.column), frame: \(bounds.width) \(bounds.height)")
      if let cornerRadius = normalButtonStyle.cornerRadius {
        buttonContentView.layer.cornerRadius = cornerRadius
        if enableButtonUnderBorder {
          buttonContentView.layer.addSublayer(underShadowShape)
          underShadowShape.path = calculatorUnderPath(bounds: CGSize(width: bounds.width, height: bounds.height + 1), cornerRadius: cornerRadius).cgPath
          underShadowShape.fillColor = normalButtonStyle.shadow?.color.cgColor
        }
      }
      CATransaction.commit()
    }

    if userInterfaceStyle != keyboardContext.colorScheme {
      userInterfaceStyle = keyboardContext.colorScheme
      // 系统颜色发生变化，重新获取按键样式
      normalButtonStyle = getButtonStyle(isPressed: false)
      pressedButtonStyle = getButtonStyle(isPressed: true)
      updateButtonStyle(isPressed: isHighlighted)
    }
  }

  /// 根据按下状态更新当前按钮样式
  func updateButtonStyle(isPressed: Bool) {
    // Logger.statistics.debug("updateButtonStyle(), isPressed: \(isPressed), isHighlighted: \(self.isHighlighted)")
    let style = isPressed ? pressedButtonStyle : normalButtonStyle

    // 更新按钮内容的样式
    buttonContentView.setStyle(style)

    // 按钮样式
    buttonContentView.backgroundColor = style.backgroundColor
    if let color = style.border?.color {
      buttonContentView.layer.borderColor = color.cgColor
      buttonContentView.layer.borderWidth = style.border?.size ?? 1
    }

    if isPressed {
      if enableButtonUnderBorder {
        underShadowShape.opacity = 0
      }
      addInputCallout()
    } else {
      if enableButtonUnderBorder {
        underShadowShape.opacity = 1
      }
      removeInputCallout()
    }
  }

  func getButtonStyle(isPressed: Bool) -> KeyboardButtonStyle {
    if keyboardContext.keyboardType.isCustom, let key = item.key {
      return appearance.buttonStyle(for: key, isPressed: isPressed)
    }
    return appearance.buttonStyle(for: item.action, isPressed: isPressed)
  }

  // MARK: debuger

  override public var debugDescription: String {
    let description = super.debugDescription
    return "\(row)-\(column) button: \(description)"
  }
}

// MARK: - Input Callout

extension KeyboardButton {
  var buttonText: String {
    if keyboardContext.keyboardType.isCustom, let buttonText = item.key?.label.text, !buttonText.isEmpty {
      return buttonText
    }
    return appearance.buttonText(for: item.action) ?? ""
  }

  /// 添加 input 按键气泡
  func addInputCallout() {
    guard keyboardContext.displayButtonBubbles else { return }
    // 屏幕横向无按键气泡
    guard keyboardContext.interfaceOrientation.isPortrait else { return }
    guard item.action.showKeyBubble else { return }
    guard inputCalloutView.superview == nil else { return }

    inputCalloutView.setText(buttonText)

    let insets = item.insets
    inputCalloutView.frame = self.frame.inset(by: insets)
    self.superview?.addSubview(inputCalloutView)
    inputCalloutView.setNeedsLayout()
  }

  /// 上滑已触发时, 把按键气泡换成上滑字符 (如九宫格 ABC 上滑的 "2"), 让用户
  /// 看到松手后会输入什么。九宫格默认不显示点按气泡 (displayButtonBubbles
  /// 在九宫格上是 false, 且九宫格按键的 showKeyBubble 也是 false), 所以
  /// 这里不走点按气泡的开关——上滑触发时一定显示; 松手/取消时由
  /// updateButtonStyle(isPressed: false) 里的 removeInputCallout 收掉。
  /// 无字符可显示的上滑 (如回退键上滑) 不弹气泡。
  func showSwipeUpCallout() {
    guard keyboardContext.interfaceOrientation.isPortrait else { return }
    guard let swipe = item.swipes.first(where: { $0.direction == .up }) else { return }
    let text = swipe.action.inputCalloutText ?? appearance.buttonText(for: swipe.action) ?? ""
    guard !text.isEmpty else { return }
    if inputCalloutView.superview == nil {
      let insets = item.insets
      inputCalloutView.frame = self.frame.inset(by: insets)
      self.superview?.addSubview(inputCalloutView)
      inputCalloutView.setNeedsLayout()
    }
    inputCalloutView.setText(text)
    isShowingSwipeCallout = true
  }

  /// 删除 input 按键气泡
  func removeInputCallout() {
    isShowingSwipeCallout = false
    if inputCalloutView.superview != nil {
      inputCalloutView.removeFromSuperview()
    }
  }
}

// MARK: - background view style

extension KeyboardButton {
  /// 按键 underPath 缓存
  static var underPathCache = [ButtonBounds: UIBezierPath]()

  /// 按钮底部深色样式路径
  func calculatorUnderPath(bounds: CGSize, cornerRadius: CGFloat) -> UIBezierPath {
    let key = add(bounds: bounds, cornerRadius: cornerRadius)
    // 缓存 PATH
    if let path = Self.underPathCache[key] {
      return path
    }
    let underPath = CAShapeLayer.underPath(size: bounds, cornerRadius: cornerRadius)
    Self.underPathCache[key] = underPath
    return underPath
  }

  func add(bounds: CGSize, cornerRadius: CGFloat) -> CGSize {
    CGSize(width: bounds.width + cornerRadius, height: bounds.height + cornerRadius)
  }
}

extension CGSize: Hashable {
  public func hash(into hasher: inout Hasher) {
    hasher.combine(width)
    hasher.combine(height)
  }
}
