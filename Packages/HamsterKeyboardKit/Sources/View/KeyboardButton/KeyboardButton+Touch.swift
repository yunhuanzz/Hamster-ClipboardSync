//
//  KeyboardButton+Touch.swift
//
//
//  Created by morse on 2023/10/10.
//

import HamsterKit
import OSLog
import QuartzCore
import UIKit

public extension KeyboardButton {
  // 系统地球图标添加选择系统输入方案
  @objc func handleInputModeListFromView(from: UIView, with: UIEvent) {
    keyboardContext.handleInputModeListFromView(from: from, with: with)
  }

  func tryHandlePress(_ touch: UITouch, event: UIEvent?) {
    // 打字诊断: 按下时刻先记 (退格 press 即输入, 候选
    // 更新在 pressAction 内同步发生, 记晚了配不上对)。
    TypingDiagnostics.noteTouchDown(at: touch.timestamp)
    guard !isPressed else {
      TypingDiagnostics.notePressDroppedAlreadyPressed()
      return
    }
    isPressed = true
    updateButtonStyle(isPressed: true)
    // 263 按键动画: 按下样式先提交渲染服务器, 后续
    // 同步引擎/候选段堵主线程时动画不跟着迟到。
    CATransaction.flush()
    pressAction()
    if touch.tapCount > 1 {
      doubleTapAction()
    }
    touchBeginTimestamp = touch.timestamp
    dragStartLocation = touch.location(in: self)
    // 触点感知采集 (智能纠错常开): 字母/数字键记下触点
    // 在键面内的归一化偏移, 供纠错候选按邻键方向加权。
    if bounds.width > 0, bounds.height > 0, let point = dragStartLocation {
      let character: String?
      switch item.action {
      case .character(let value), .characterOfDark(let value):
        character = value
      default:
        character = nil
      }
      if let character, character.count == 1 {
        TouchBiasStore.record(
          character: character.lowercased(),
          dx: Double(point.x / bounds.width) - 0.5,
          dy: Double(point.y / bounds.height) - 0.5)
      }
    }
    // 空格语音/移光标判定状态每按一次重置。
    spaceCursorDragClaimed = false
    spaceVoiceClaimed = false
    spaceMaxDisplacement = 0
    clearAllBubbleActive = false
    clearAllBubbleHighlighted = false
    layoutBubbleActive = false
    tryTriggerLongPressAfterDelay()
    tryTriggerRepeatAfterDelay()
    // 空格预录: 按住满 120ms 没移动就提前开麦进环形缓冲,
    // 长按阈值到达时开头音频已在手里。普通点按不触发。
    if item.action == .space {
      let date = longPressDate
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
        guard let self, self.isPressed, self.longPressDate == date,
              !self.spaceVoiceClaimed, !self.spaceCursorDragClaimed,
              self.spaceMaxDisplacement < 10 else { return }
        VoiceDictationController.shared.beginPreRoll()
      }
    }
  }

  func tryHandleRelease(_ touch: UITouch, event: UIEvent?) {
    // 打字诊断: 松手处理开始 (字符键松手才输入, 停留/
    // 处理两段以此为界)。
    TypingDiagnostics.noteReleaseStart()
    guard isPressed else { return }
    isPressed = false
    updateButtonStyle(isPressed: false)
    CATransaction.flush()
    touchBeginTimestamp = nil
    dragStartLocation = nil
    longPressDate = nil
    repeatDate = nil
    repeatTimer.stop()

    defer {
      endAction()

      // action 手势结束后重置空格划动激活状态
      if item.action == .space, let actionHandler = actionHandler as? StandardKeyboardActionHandler, actionHandler.isSpaceDragGestureActive {
        actionHandler.isSpaceDragGestureActive = false
      }
    }

    // 布局气泡接管了本次按压: 滑到另一档松手切换, 原地
    // 松手钉住点选, 滑出松手取消; 不触发中英切换 release。
    if layoutBubbleActive {
      layoutBubbleActive = false
      swipeGestureHandle = nil
      endLayoutBubble(touch: touch)
      return
    }

    // 清空气泡接管了本次按压: 松手在气泡上才整段删除,
    // 滑出气泡/键外松手取消 (不触发 release; 长按连续删掉
    // 的不回滚, 那是用户按住删除的本意)。
    if clearAllBubbleActive {
      let confirmed = (actionHandler as? StandardKeyboardActionHandler)?
        .updateClearAllBubble(fingerInWindow: touch.location(in: nil)) ?? clearAllBubbleHighlighted
      clearAllBubbleActive = false
      clearAllBubbleHighlighted = false
      swipeGestureHandle = nil
      (actionHandler as? StandardKeyboardActionHandler)?.endClearAllBubble(confirmed: confirmed)
      return
    }

    // 预录中松开 (没达长按阈值): 缓冲整段丢弃, 空格照常。
    if item.action == .space, !spaceVoiceClaimed {
      VoiceDictationController.shared.abandonPreRoll()
    }
    // 空格听写接管了本次按压: 松开 = 上屏 (或取消后收尾),
    // 不触发空格 release/上滑 0。
    if item.action == .space, spaceVoiceClaimed {
      spaceVoiceClaimed = false
      swipeGestureHandle = nil
      VoiceDictationController.shared.endDictation()
      return
    }

    // 取消状态不触发 .release
    if touch.phase != .cancelled {
      // 轻扫手势不触发 release
      if let swipeGestureHandle = swipeGestureHandle {
        swipeGestureHandle()
        self.swipeGestureHandle = nil
      } else {
        // 判断手势区域是否超出当前 bounds
        let currentPoint = touch.location(in: self)
        if bounds.contains(currentPoint) {
          handleReleaseInside()
        } else {
          handleReleaseOutside(currentPoint)
        }
      }
    }
  }

  func tryHandleCancel() {
    // 系统取消触摸: 布局气泡直接收掉, 不切换。
    if layoutBubbleActive {
      layoutBubbleActive = false
      layoutBubbleView?.dismiss(animated: false)
      layoutBubbleView = nil
    }
    // 系统取消触摸: 清空气泡直接收掉, 不删除。
    if clearAllBubbleActive {
      clearAllBubbleActive = false
      clearAllBubbleHighlighted = false
      (actionHandler as? StandardKeyboardActionHandler)?.endClearAllBubble(confirmed: false)
    }
    if item.action == .space, !spaceVoiceClaimed {
      VoiceDictationController.shared.abandonPreRoll()
    }
    // 系统取消触摸 (来电/切 App): 听写直接丢弃, 不上屏。
    if item.action == .space, spaceVoiceClaimed {
      spaceVoiceClaimed = false
      VoiceDictationController.shared.handleTouchCancelled()
    }
    isPressed = false
    updateButtonStyle(isPressed: false)
    touchBeginTimestamp = nil
    dragStartLocation = nil
    longPressDate = nil
    repeatDate = nil
    repeatTimer.stop()
    self.swipeGestureHandle = nil
    endAction()

    // action 手势结束后重置空格划动激活状态
    if item.action == .space, let actionHandler = actionHandler as? StandardKeyboardActionHandler, actionHandler.isSpaceDragGestureActive {
      actionHandler.isSpaceDragGestureActive = false
    }
  }

  func tryTriggerLongPressAfterDelay() {
    let date = Date.now
    longPressDate = date
    DispatchQueue.main.asyncAfter(deadline: .now() + longPressDelay) { [weak self] in
      guard let self = self else { return }
      guard self.longPressDate == date else { return }
      self.longPressAction()
    }
  }

  func tryTriggerRepeatAfterDelay() {
    let date = Date.now
    repeatDate = date
    DispatchQueue.main.asyncAfter(deadline: .now() + repeatDelay) { [weak self] in
      guard let self = self else { return }
      guard self.repeatDate == date else { return }
      self.repeatTimer.start(action: self.repeatAction)
    }
  }

  /// 上滑识别窗口: 空格/回退键有真实长按/重复行为, 窗口保持 longPressDelay (默认 0.35s);
  /// 字母/符号键长按无动作 (standardLongPressAction 只对空格返回非空,
  /// repeat 也只对回退键有意义), 放宽到 0.6s——慢速试探的上滑
  /// (窗口内划不满 32pt) 否则会被当成点按, 表现为"上滑没反应"。
  /// 这是英文上滑失效的第二种可能原因 (第一种见 SystemKeyboardLayoutProvider
  /// itemSwipes: 已保存的 alphabetic 配置上滑挡住了默认映射)。
  private var swipeRecognitionWindow: TimeInterval {
    switch item.action {
    case .space, .backspace: return longPressDelay
    default: return max(longPressDelay, 0.6)
    }
  }

  func tryHandleDrag(_ touch: UITouch, event: UIEvent?) {
    // dragStartLocation 在 touchesBegan 阶段设置值，在 touchesEnd/touchesCancel 阶段取消值
    guard let startLocation = dragStartLocation else { return }
    let currentPoint = touch.location(in: self)
    lastDragLocation = currentPoint

    // MARK: 空格长按语音 / 移光标分流
    // 判定规则: 按住达长按阈值且位移 <10pt = 语音听写;
    // 位移先达 10pt (非上滑方向) = 移光标, 本次不再触发语音;
    // 上滑方向留给原有空格上滑 (输入 0), 但同样抑制语音。
    // 听写中: 上滑 ≥60pt 取消; 横向拖 ≥24pt 放弃听写转移光标
    // (阈值比 10pt 大, 免得说话时手指轻微漂移误杀听写)。
    if item.action == .space {
      let dx = currentPoint.x - startLocation.x
      let dy = currentPoint.y - startLocation.y
      let displacement = sqrt(dx * dx + dy * dy)
      spaceMaxDisplacement = max(spaceMaxDisplacement, displacement)

      if spaceVoiceClaimed {
        if VoiceDictationController.shared.isListening {
          if -dy >= 60 {
            VoiceDictationController.shared.cancelDictation()
          } else if abs(dx) >= 24, abs(dx) > abs(dy) {
            VoiceDictationController.shared.abandonDictationForCursorDrag()
            spaceVoiceClaimed = false
            claimSpaceCursorDrag()
            dragAction(start: startLocation, current: currentPoint)
          }
        }
        return
      }

      if spaceCursorDragClaimed {
        // 已认领移光标: 识别窗口内也要立刻跟手移动
        // (原流程窗口内只判轻扫, 光标要等窗口过后才动, 显得迟钝)。
        dragAction(start: startLocation, current: currentPoint)
        return
      }

      let isUpDominant = dy < 0 && abs(dy) > abs(dx)
      if displacement >= 10, !isUpDominant {
        // 移光标认领: 预录整段丢弃关麦, 不陪拖全程。
        VoiceDictationController.shared.abandonPreRoll()
        claimSpaceCursorDrag()
        dragAction(start: startLocation, current: currentPoint)
        return
      }
    }

    // 清空气泡展示中: 只跟踪手指位置更新高亮, 不走划动/拖动判定。
    if clearAllBubbleActive {
      clearAllBubbleHighlighted = (actionHandler as? StandardKeyboardActionHandler)?
        .updateClearAllBubble(fingerInWindow: touch.location(in: nil)) ?? false
      return
    }

    // 布局气泡展示中: 只跟踪手指更新高亮档, 不走划动判定。
    if layoutBubbleActive {
      layoutBubbleView?.updateHighlight(fingerInWindow: touch.location(in: nil))
      return
    }

    // 回退键上滑: 向上分量达 28pt 且方向以向上为主, 立刻弹
    // 「清空内容」气泡 (不等松手、不等划满 48pt——气泡本身就是
    // 确认, 滑出松手即取消, 误触成本只是本次不删)。受
    // enableSwipeUpQuickInput 开关约束 (与旧上滑清空一致);
    // 无内容可清时 begin 返回 nil, 不认领, 照常走下面的判定。
    if item.action == .backspace, keyboardContext.enableSwipeUpQuickInput {
      let dx = currentPoint.x - startLocation.x
      let dy = currentPoint.y - startLocation.y
      if dy <= -28, abs(dx) <= abs(dy) * 0.5, beginClearAllBubble() {
        clearAllBubbleHighlighted = (actionHandler as? StandardKeyboardActionHandler)?
          .updateClearAllBubble(fingerInWindow: touch.location(in: nil)) ?? false
        return
      }
    }

    /// 划动手势应在长按手势之前触发
    if let touchBeginTimestamp = touchBeginTimestamp, touch.timestamp - touchBeginTimestamp < swipeRecognitionWindow {
      let distanceThreshold: CGFloat = keyboardContext.distanceThreshold // 划动距离的阈值
      let tangentThreshold: CGFloat = keyboardContext.tangentThreshold // 划动角度正切阈值

      let distanceY = currentPoint.y - startLocation.y
      let distanceX = currentPoint.x - startLocation.x

      // 两点距离
      let distance = sqrt(pow(distanceY, 2) + pow(distanceX, 2))

      // 轻扫的距离必须符合阈值要求
      if distance >= distanceThreshold {
        // Logger.statistics.debug("current point: \(currentPoint.debugDescription)")
        // Logger.statistics.debug("start point: \(startLocation.debugDescription)")

        // 检测如果当前处在空格划动状态下，则不触发划动手势
        if let actionHandler = actionHandler as? StandardKeyboardActionHandler, !actionHandler.isSpaceDragGestureActive {
          // 获取划动方向
          if let direction = SwipeDirection.direction(distanceX: distanceX, distanceY: distanceY, tangentThreshold: tangentThreshold) {
            // 栖字设置关掉上划快捷输入: 上划不触发 (含空格上划 0、
            // 回退上划清空, 它们都走这条路); 下滑/左滑/右滑不受影响。
            // 与下面上滑距离未达标同款处理: 不设置 handle 直接返回,
            // 等识别窗口过后走 dragAction (空格拖动移光标等照常)。
            if direction == .up, !keyboardContext.enableSwipeUpQuickInput {
              return
            }
            // 上滑另有更大的距离要求 (热修复 2026-11-24): 只看向上分量,
            // 必须划满 swipeUpDistanceThreshold (默认 48pt, 约 0.85 个
            // 键高) 才算上滑; 点按抬手的轻微上飘不再误触。没划满时不设置
            // handle, 等手指继续上划再判; 下滑/左滑/右滑不受影响。
            if direction == .up, -distanceY < keyboardContext.swipeUpDistanceThreshold {
              return
            }
            // 生成划动手势处理函数，函数会在 touch 释放时触发
            swipeGestureHandle = { [weak self] in
              guard let self = self else { return }
              swipeAction(direction: direction)
            }
            // 上滑已触发: 气泡改显示上滑字符 (如九宫格 ABC 上滑的 "2"),
            // 让用户看到松手后会输入什么; 松手/取消时气泡自动收掉。
            if direction == .up {
              showSwipeUpCallout()
            }
            return
          }
        }
      }
      return
    }
    // TODO: 其他划动处理
    swipeGestureHandle = nil
    // 识别窗口已过, 上滑取消: 若上滑气泡还在显示, 收掉它 (否则气泡
    // 显示的字符与松手后实际输入的点按字符不一致)。
    if isShowingSwipeCallout {
      removeInputCallout()
    }
    dragAction(start: startLocation, current: currentPoint)
  }

  func handleReleaseInside() {
    updateShouldApplyReleaseAction()
    guard shouldApplyReleaseAction else { return }
    Logger.statistics.debug("inside release")
    releaseAction()
  }

  func handleReleaseOutside(_ currentPoint: CGPoint) {
    guard shouldApplyReleaseOutsize(for: currentPoint) else { return }
    handleReleaseInside()
  }

  // TODO: 手势结束处理
  func endAction() {
    Logger.statistics.debug("tryHandleRelease endAction()")
    calloutContext.action.endDragGesture()
    calloutContext.input.resetWithDelay()
    calloutContext.action.reset()
    resetGestureState()
  }

  func shouldApplyReleaseOutsize(for currentPoint: CGPoint) -> Bool {
    guard let _ = lastDragLocation else { return false }
    let rect = CGRect.releaseOutsideToleranceArea(for: bounds.size, tolerance: releaseOutsideTolerance)
    let isInsideRect = rect.contains(currentPoint)
    return isInsideRect
  }

  func updateShouldApplyReleaseAction() {
    let context = calloutContext.action
    shouldApplyReleaseAction = shouldApplyReleaseAction && !context.hasSelectedAction
  }

  func resetGestureState() {
    lastDragLocation = nil
    shouldApplyReleaseAction = true
    spaceCursorDragClaimed = false
    spaceMaxDisplacement = 0
    // spaceVoiceClaimed 不在此清: 松开路径先消费它再走 endAction,
    // 顺序上这里清掉也无妨, 但保留到下次按下重置更易推理。
  }

  func pressAction() {
    Logger.statistics.debug("pressAction()")
    actionHandler.handle(.press, on: item.action)
  }

  func doubleTapAction() {
    Logger.statistics.debug("doubleTapAction()")
    actionHandler.handle(.doubleTap, on: item.action)
  }

  /// 认领移光标: 激活空格拖动 (不必等长按), 抑制 release 与轻扫。
  func claimSpaceCursorDrag() {
    spaceCursorDragClaimed = true
    shouldApplyReleaseAction = false
    swipeGestureHandle = nil
    if let actionHandler = actionHandler as? StandardKeyboardActionHandler {
      actionHandler.isSpaceDragGestureActive = true
    }
  }

  /// 弹出清空气泡并认领本次按压, 松手不再触发 release。
  /// 无内容可清返回 false 不认领。
  /// stopRepeat: 上滑触发时停重复删除 (手指在往气泡滑,
  /// 继续删会边瞄边删); 长按触发时不停 (build-109 用户
  /// 明确: 长按退格必须保留连续删除, 气泡只是额外多一个
  /// 清空入口——按住不动连续删, 想整段清就滑到气泡松手,
  /// 滑出松手取消清空、已连续删掉的不回滚)。
  @discardableResult
  func beginClearAllBubble(stopRepeat: Bool = true) -> Bool {
    guard !clearAllBubbleActive else { return true }
    guard let handler = actionHandler as? StandardKeyboardActionHandler,
          handler.beginClearAllBubble() != nil else { return false }
    clearAllBubbleActive = true
    clearAllBubbleHighlighted = false
    shouldApplyReleaseAction = false
    swipeGestureHandle = nil
    longPressDate = nil
    if stopRepeat {
      repeatDate = nil
      repeatTimer.stop()
    }
    return true
  }

  func longPressAction() {
    // 回退键长按: 气泡额外出现, 重复删除照常 (stopRepeat
    // false, repeat 计时在按下时已排好, 0.5s 起连续删);
    // 手指滑到气泡上松手才整段清, 滑出松手取消。
    // 无内容可清时不认领, 回落原长按/重复行为。
    if item.action == .backspace, beginClearAllBubble(stopRepeat: false) {
      return
    }
    // 中英切换键长按: 弹九键/26键布局气泡并认领本次按压
    // (松手不再触发中英切换; 点按仍是原来的中英切换)。
    if isLanguageSwitchKey, beginLayoutBubble() {
      return
    }
    // 数字九宫格返回键长按: 仅从 26键 (中文26/英文26)
    // 进数字页时直达中文九宫格 (短按仍回进来的 26键);
    // 中文九键拼音进来的数字页长按不认领, 走原长按行为
    // (build-121 前), 短按直回九键。认领时松手不再触发
    // 返回 release。
    if item.action == .returnLastKeyboard,
       keyboardContext.keyboardType.isNumberNineGrid,
       keyboardContext.numericNineGridEntrySource == .twentySixKey {
      shouldApplyReleaseAction = false
      swipeGestureHandle = nil
      repeatDate = nil
      repeatTimer.stop()
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
      keyboardContext.setKeyboardType(.chineseNineGrid)
      return
    }
    // 发送键长按换行: 认领本次按压, 松手不再触发发送
    // release (长按默认不抑制 release, 不认领会换行后
    // 松手又把消息发出去)。换行动作与长按震动仍走
    // 下面 actionHandler.handle(.longPress) 统一路径,
    // 震动强度跟用户设置一致。九键/26键/英文/数字/
    // 自定义布局的发送键都是 .primary(.send) 同一
    // action, 一处认领全覆盖。
    if item.action == .primary(.send) {
      shouldApplyReleaseAction = false
      swipeGestureHandle = nil
      repeatDate = nil
      repeatTimer.stop()
    }
    // 空格长按不需要应用 release
    shouldApplyReleaseAction = shouldApplyReleaseAction && item.action != .space
    Logger.statistics.debug("longPressAction()")
    // 空格长按成立且几乎没移动: 先试语音听写。听写不可用
    // (无完全访问/未授权/没填 Key 等, 控制器已提示原因) 时
    // 回落原行为: 激活移光标拖动。此前长按空格只有震动、
    // 无任何可见反馈, 是「长按空格没反应」的根源。
    if item.action == .space,
       !spaceCursorDragClaimed,
       spaceMaxDisplacement < 10,
       VoiceDictationController.shared.beginDictation(spaceButton: self) {
      spaceVoiceClaimed = true
      return
    }
    actionHandler.handle(.longPress, on: item.action)
  }

  // MARK: - 中英键长按布局气泡 (build-114 反馈)

  /// 本键是否为中英切换键 (中文侧切英文 / 英文侧回中文),
  /// 与 KeyboardButtonContent.languageSwitchText 同口径:
  /// 自定义标签键、数字/符号键盘上的返回键不算。
  var isLanguageSwitchKey: Bool {
    guard item.key?.label.text.isEmpty ?? true else { return false }
    guard case .keyboardType(let type) = item.action else { return false }
    let current = keyboardContext.keyboardType
    if current.isChinesePrimaryKeyboard || current.isChineseNineGrid {
      return type.isAlphabetic
    }
    if current.isAlphabetic {
      return type.isChinesePrimaryKeyboard || type.isChineseNineGrid
        || type.isCustom
    }
    return false
  }

  /// 当前中文布局是否为九键: 在中文键盘上以屏幕类型为准,
  /// 在英文键盘上看保存的选择 / 切英文前的布局。
  var currentLayoutIsNineGrid: Bool {
    let current = keyboardContext.keyboardType
    if current.isChinesePrimaryKeyboard || current.isChineseNineGrid {
      return current.isChineseNineGrid
    }
    if let saved = UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid {
      return saved
    }
    return keyboardContext.returnToChineseKeyboardType.isChineseNineGrid
  }

  /// 弹出布局气泡并认领本次按压。气泡在键正上方居中,
  /// 钳制在键盘容器内; 找不到容器返回 false 不认领。
  @discardableResult
  func beginLayoutBubble() -> Bool {
    guard !layoutBubbleActive else { return true }
    var container: UIView = self
    while let superview = container.superview, !(superview is UIWindow) {
      container = superview
    }
    guard container !== self else { return false }
    // 同一容器里旧的钉住气泡先收掉, 不叠两层。
    container.subviews.compactMap { $0 as? LayoutSwitchBubbleView }
      .forEach { $0.dismiss(animated: false) }

    let bubble = LayoutSwitchBubbleView(
      currentIsNineGrid: currentLayoutIsNineGrid)
    let context = keyboardContext
    bubble.onSelect = { [weak bubble] isNineGrid in
      bubble?.dismiss()
      Self.applyLayoutSelection(isNineGrid: isNineGrid, context: context)
    }
    let keyFrame = convert(bounds, to: container)
    let size = LayoutSwitchBubbleView.bubbleSize
    let originX = min(
      max(keyFrame.midX - size.width / 2, 8),
      max(8, container.bounds.width - size.width - 8))
    let originY = max(keyFrame.minY - size.height - 8, 4)
    bubble.frame = CGRect(
      origin: CGPoint(x: originX, y: originY), size: size)
    container.addSubview(bubble)

    layoutBubbleView = bubble
    layoutBubbleActive = true
    shouldApplyReleaseAction = false
    swipeGestureHandle = nil
    repeatDate = nil
    repeatTimer.stop()
    removeInputCallout()

    // 弹出动画: 从键方向弹簧长出; 减弱动态时只淡入。
    if UIAccessibility.isReduceMotionEnabled {
      bubble.alpha = 0
      UIView.animate(withDuration: 0.18) { bubble.alpha = 1 }
    } else {
      bubble.alpha = 0
      bubble.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        .translatedBy(x: 0, y: size.height * 0.18)
      UIView.animate(
        withDuration: 0.22, delay: 0,
        usingSpringWithDamping: 0.78, initialSpringVelocity: 0.6,
        options: [.allowUserInteraction]
      ) {
        bubble.alpha = 1
        bubble.transform = .identity
      }
    }
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    return true
  }

  /// 松手收尾: 滑到气泡另一档 (或英文侧滑到任一档) 切换;
  /// 原地松手钉住供点选; 滑出取消。
  func endLayoutBubble(touch: UITouch) {
    guard let bubble = layoutBubbleView else { return }
    layoutBubbleView = nil
    let finger = touch.location(in: nil)
    if bubble.contains(fingerInWindow: finger) {
      let target = bubble.highlightedIsNineGrid
      let alreadyThere = !keyboardContext.keyboardType.isAlphabetic
        && target == bubble.currentIsNineGrid
      bubble.dismiss()
      if !alreadyThere {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        Self.applyLayoutSelection(
          isNineGrid: target, context: keyboardContext)
      }
      return
    }
    if bounds.contains(touch.location(in: self)),
       let container = bubble.superview {
      // 原地松手: 钉住点选 (点气泡外取消)。
      bubble.pinForTap(in: container)
      return
    }
    bubble.dismiss()
  }

  /// 应用布局选择: 持久化 + 切键盘类型 (方案绑定由
  /// controller 监听 keyboardTypePublished 统一处理)。
  /// 已在目标布局上只持久化, 不重建键盘。
  static func applyLayoutSelection(
    isNineGrid: Bool, context: KeyboardContext
  ) {
    UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid = isNineGrid
    // 不早退: 已在目标布局也要走 setKeyboardType 发通知,
    // controller 订阅里重绑方案+退 asciiMode, 否则切完
    // 九键只出纯数字。设置页读同一覆盖值同步显示。
    context.setKeyboardType(
      isNineGrid ? .chineseNineGrid : .chinese(.lowercased))
  }

  func releaseAction() {
    Logger.statistics.debug("releaseAction()")
    if let key = item.key {
      actionHandler.handle(.release, on: key)
    } else {
      actionHandler.handle(.release, on: item.action)
    }
  }

  func repeatAction() {
    Logger.statistics.debug("repeatAction()")
    actionHandler.handle(.repeatPress, on: item.action)
  }

  func dragAction(start: CGPoint, current: CGPoint) {
    Logger.statistics.debug("dragAction()")
    actionHandler.handleDrag(on: item.action, from: start, to: current)
  }

  func swipeAction(direction: SwipeDirection) {
    Logger.statistics.debug("swipeAction(), direction: \(direction.debugDescription)")
    switch direction {
    case .up:
      if let swipe = item.swipes.first(where: { $0.direction == .up }) {
        actionHandler.handle(.swipeUp(swipe), on: swipe.action)
      }
    case .down:
      if let swipe = item.swipes.first(where: { $0.direction == .down }) {
        actionHandler.handle(.swipeDown(swipe), on: swipe.action)
      }
    case .left:
      if let swipe = item.swipes.first(where: { $0.direction == .left }) {
        actionHandler.handle(.swipeLeft(swipe), on: swipe.action)
      }
    case .right:
      if let swipe = item.swipes.first(where: { $0.direction == .right }) {
        actionHandler.handle(.swipeRight(swipe), on: swipe.action)
      }
    }
  }

  /// 划动方向
  enum SwipeDirection: CustomDebugStringConvertible {
    case up
    case down
    case left
    case right

    public var debugDescription: String {
      switch self {
      case .up:
        return "up"
      case .down:
        return "down"
      case .left:
        return "left"
      case .right:
        return "right"
      }
    }

    /// 根据 x 轴 与 y 轴的划动距离判断划动的方向
    /// distanceX: x 轴划动距离, 用值的正负表划动的方向
    /// distanceY: Y 轴划动距离, 用值的正负表划动的方向
    ///
    ///              垂直向上
    ///                |
    ///          左上角 | 右上角
    ///                |
    ///   水平向左 -----|----- 水平向右
    ///                |
    ///          左下角 | 右下角
    ///                |
    ///              垂直向下
    ///
    /// distanceX == 0 && distanceY < 0 表示垂直向上划动
    /// distanceX == 0 && distanceY > 0 表示垂直向下划动
    /// distanceX > 0 && distanceY == 0 表示水平向右划动
    /// distanceX < 0 && distanceY == 0 表示水平向左划动
    /// distanceX > 0 && distanceY < 0 表示 右上角
    /// distanceX > 0 && distanceY > 0 表示 右下角
    /// distanceX < 0 && distanceY < 0 表示 左上角
    /// distanceX < 0 && distanceY > 0 表示 左下角
    public static func direction(distanceX: CGFloat, distanceY: CGFloat, tangentThreshold: CGFloat) -> SwipeDirection? {
      // 水平方向夹角 tan 值
      let tanHorizontalCorner = distanceX == .zero ? .zero : abs(distanceY) / abs(distanceX)

      // 垂直方向夹角 tan 值
      let tanVerticalCorner = distanceY == .zero ? .zero : abs(distanceX) / abs(distanceY)

      Logger.statistics.debug("tanHorizontalCorner: \(tanHorizontalCorner)")
      Logger.statistics.debug("tanVerticalCorner: \(tanVerticalCorner)")

      switch (distanceX, distanceY) {
      case (let x, let y) where x == 0 && y < 0: return .up
      case (let x, let y) where x == 0 && y > 0: return .down
      case (let x, let y) where x > 0 && y == 0: return .left
      case (let x, let y) where x < 0 && y == 0: return .right
      case (let x, let y) where x > 0 && y < 0: // 右上角
        if tanVerticalCorner <= tangentThreshold {
          return .up
        } else if tanHorizontalCorner <= tangentThreshold {
          return .right
        }
      case (let x, let y) where x > 0 && y > 0: // 右下角
        if tanVerticalCorner <= tangentThreshold {
          return .down
        } else if tanHorizontalCorner <= tangentThreshold {
          return .right
        }
      case (let x, let y) where x < 0 && y > 0: // 左下角
        if tanVerticalCorner <= tangentThreshold {
          return .down
        } else if tanHorizontalCorner <= tangentThreshold {
          return .left
        }
      case (let x, let y) where x < 0 && y < 0: // 左上角
        if tanVerticalCorner <= tangentThreshold {
          return .up
        } else if tanHorizontalCorner <= tangentThreshold {
          return .left
        }
      default:
        break
      }
      return nil
    }
  }
}

private extension CGRect {
  /// 此函数返回一个带填充的矩形，在该矩形中应应用外部释放。
  static func releaseOutsideToleranceArea(
    for size: CGSize,
    tolerance: Double) -> CGRect
  {
    let rect = CGRect(origin: .zero, size: size)
      .insetBy(dx: -size.width * tolerance, dy: -size.height * tolerance)
    return rect
  }
}
