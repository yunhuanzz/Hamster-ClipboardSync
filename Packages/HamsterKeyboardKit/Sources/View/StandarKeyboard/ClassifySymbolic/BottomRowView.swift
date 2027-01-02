//
//  BottomRowView.swift
//
//
//  Created by morse on 2023/9/5.
//

import Combine
import HamsterKit
import HamsterUIKit
import OSLog
import UIKit

/// 底部类别条 (第 10 轮第 5 条: 仿微信符号菜单底部栏重排)。
///
/// 自左而右: 墨色 ← 返回圆钮 | 横向滚动的类别按钮 (全部 16 个分类) | 锁定 | ⌫。
/// 类别按钮是 UIButton + 显式 15pt 字体, 不再复用 SymbolCell 做分类标签
/// —— 旧左侧栏 ClassifyView 里 "特殊"一栏在列表 cell 中被缩成约 40%
/// 的部首簇 (乱码观感) 的根因就是列表 cell 的渲染, 新按钮与之无关。
/// 第 5 个分类 (特殊) 仍在类别条里, 横向滚动可达。
///
/// 返回 / 锁定 / 退格 (含上滑清全部) 的动作与原来一致;
/// build-105: 返回由绿色块改统一墨色圆钮 (与表情面板/工具栏同款)。
class BottomRowView: NibLessView {
  private var style: NonStandardKeyboardStyle
  private let actionHandler: KeyboardActionHandler
  private let keyboardContext: KeyboardContext
  private let viewModel: ClassifySymbolicViewModel
  private var subscriptions = Set<AnyCancellable>()

  /// 类别按钮显式字体: 写死 15pt, 不经过 SymbolCell / 列表 cell 的
  /// 自动字号, 杜绝 "特殊"一栏那种缩小渲染再次出现。
  private static let categoryFont = UIFont.systemFont(ofSize: 14)

  /// ← 返回圆钮: 键帽底圆 + 墨色细线箭头 (与 EmojisKeyboard 同款)。
  lazy var returnButton: UIButton = {
    let button = UIButton(type: .system)
    button.setImage(QiziIcons.image(QiziIcons.back, size: QiziIcons.bottomBarIconSize), for: .normal)
    button.tintColor = QiziIcons.ink
    button.backgroundColor = QiziIcons.keyBackground
    button.layer.cornerRadius = 18
    button.layer.cornerCurve = .continuous
    button.addTarget(self, action: #selector(returnKeyboardPressHandled(_:)), for: .touchDown)
    button.addTarget(self, action: #selector(returnKeyboardReleaseHandled(_:)), for: .touchUpInside)
    button.addTarget(self, action: #selector(returnKeyboardCancelled(_:)), for: [.touchUpOutside, .touchCancel])
    button.translatesAutoresizingMaskIntoConstraints = false
    return button
  }()

  /// 类别横向滚动条 (16 个分类放不下时可左右滑, 仿微信底部类别条)。
  private lazy var categoryScrollView: UIScrollView = {
    let scrollView = UIScrollView()
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    return scrollView
  }()

  private lazy var categoryStackView: UIStackView = {
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 4
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  /// 类别按钮 (与 SymbolCategory.all 一一对应, 顺序与旧左侧栏一致)。
  private var categoryButtons: [UIButton] = []

  /// 清空内容气泡状态 (退格上滑/长按, 见文件末尾手势处理)。
  var clearAllBubbleActive = false
  var clearAllBubbleConsumedRelease = false

  // 锁定状态
  lazy var lockStateButton: UIButton = {
    let button = UIButton(type: .custom)
    button.setImage(QiziIcons.image(keyboardContext.classifySymbolKeyboardLockState ? QiziIcons.lock : QiziIcons.lockOpen, size: QiziIcons.bottomBarIconSize), for: .normal)
    button.tintColor = QiziIcons.ink2
    button.addTarget(self, action: #selector(lockStatePressHandled(_:)), for: .touchDown)
    button.addTarget(self, action: #selector(lockStateReleaseHandled(_:)), for: .touchUpInside)
    button.translatesAutoresizingMaskIntoConstraints = false
    return button
  }()

  lazy var backspaceButton: UIButton = {
    let button = UIButton(type: .custom)
    button.setImage(QiziIcons.image(QiziIcons.delete, size: QiziIcons.bottomBarIconSize), for: .normal)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.tintColor = QiziIcons.ink2
    button.addTarget(self, action: #selector(backspacePressHandled(_:)), for: .touchDown)
    button.addTarget(self, action: #selector(backspaceReleaseHandled(_:)), for: .touchUpInside)
    // 上滑/长按回退键弹「清空内容」气泡 (与主键盘同一套交互:
    // 手指滑到气泡上松手才删, 滑出松手取消)。符号键盘的回退键
    // 是独立 UIButton, 不走 KeyboardButton 触摸层, 这里用
    // pan + longPress 手势跟踪手指; 不取消按钮自身的触摸事件,
    // 松手 release 由 clearAllBubbleConsumedRelease 吞掉。
    let pan = UIPanGestureRecognizer(target: self, action: #selector(backspacePanHandled(_:)))
    pan.cancelsTouchesInView = false
    button.addGestureRecognizer(pan)
    let longPress = UILongPressGestureRecognizer(target: self, action: #selector(backspaceLongPressHandled(_:)))
    longPress.minimumPressDuration = 0.35
    longPress.cancelsTouchesInView = false
    button.addGestureRecognizer(longPress)
    return button
  }()

  init(
    style: NonStandardKeyboardStyle,
    actionHandler: KeyboardActionHandler,
    keyboardContext: KeyboardContext,
    viewModel: ClassifySymbolicViewModel
  ) {
    self.style = style
    self.actionHandler = actionHandler
    self.keyboardContext = keyboardContext
    self.viewModel = viewModel

    super.init(frame: .zero)

    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
    setInitialCategory()
    combine()
  }

  /// 初始分类: 点符号默认进“常用”, 不再按中文/英文区分。
  private func setInitialCategory() {
    viewModel.currentCategory = .frequent
    updateCategorySelection()
    scrollSelectedCategoryIntoView(animated: false)
  }

  func combine() {
    // 分类可能从别处被改 (目前只有本栏改), 跟随 viewModel 刷新高亮。
    viewModel.$currentCategory
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.updateCategorySelection()
      }
      .store(in: &subscriptions)
  }

  /// 构建视图层次
  override func constructViewHierarchy() {
    addSubview(returnButton)
    addSubview(categoryScrollView)
    categoryScrollView.addSubview(categoryStackView)
    addSubview(lockStateButton)
    addSubview(backspaceButton)

    for category in SymbolCategory.all {
      let button = UIButton(type: .system)
      button.setTitle(category.string, for: .normal)
      // 显式字体 (见 categoryFont 注释): 分类标签不再走 SymbolCell。
      button.titleLabel?.font = Self.categoryFont
      button.setTitleColor(QiziIcons.ink3, for: .normal)
      button.translatesAutoresizingMaskIntoConstraints = false
      button.tag = SymbolCategory.all.firstIndex(of: category) ?? 0
      button.addTarget(self, action: #selector(categoryTapped(_:)), for: .touchUpInside)
      // 按钮宽 = 文字实测宽 + 两侧各 8pt 内边距 (不用 contentEdgeInsets,
      // 该 API 已废弃; 也不依赖 intrinsicContentSize 猜宽度)。
      let textWidth = (category.string as NSString).size(withAttributes: [.font: Self.categoryFont]).width
      button.widthAnchor.constraint(equalToConstant: ceil(textWidth) + 16).isActive = true
      button.heightAnchor.constraint(equalToConstant: 34).isActive = true
      categoryButtons.append(button)
      categoryStackView.addArrangedSubview(button)
    }
  }

  /// 激活视图约束
  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      returnButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
      returnButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      returnButton.widthAnchor.constraint(equalToConstant: 36),
      returnButton.heightAnchor.constraint(equalToConstant: 36),

      categoryScrollView.leadingAnchor.constraint(equalTo: returnButton.trailingAnchor, constant: 8),
      categoryScrollView.trailingAnchor.constraint(equalTo: lockStateButton.leadingAnchor, constant: -8),
      categoryScrollView.centerYAnchor.constraint(equalTo: centerYAnchor),
      categoryScrollView.heightAnchor.constraint(equalToConstant: 36),

      categoryStackView.topAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.topAnchor),
      categoryStackView.bottomAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.bottomAnchor),
      categoryStackView.leadingAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.leadingAnchor),
      categoryStackView.trailingAnchor.constraint(equalTo: categoryScrollView.contentLayoutGuide.trailingAnchor),
      categoryStackView.heightAnchor.constraint(equalTo: categoryScrollView.frameLayoutGuide.heightAnchor),

      lockStateButton.trailingAnchor.constraint(equalTo: backspaceButton.leadingAnchor, constant: -4),
      lockStateButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      lockStateButton.widthAnchor.constraint(equalToConstant: 36),
      lockStateButton.heightAnchor.constraint(equalToConstant: 36),

      backspaceButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      backspaceButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      backspaceButton.widthAnchor.constraint(equalToConstant: 36),
      backspaceButton.heightAnchor.constraint(equalToConstant: 36),
    ])
  }

  override func setupAppearance() {
    // 本栏背景透明, 由 ClassifySymbolicKeyboard 提供整块不透明底色。
    backgroundColor = .clear
    lockStateButton.tintColor = QiziIcons.ink2
    backspaceButton.tintColor = QiziIcons.ink2
  }

  func setStyle(_ style: NonStandardKeyboardStyle) {
    self.style = style
    setupAppearance()
  }

  // MARK: - 分类切换

  private func updateCategorySelection() {
    for (index, button) in categoryButtons.enumerated() {
      let selected = SymbolCategory.all[index] == viewModel.currentCategory
      button.backgroundColor = selected ? QiziIcons.capsuleBackground : .clear
      button.setTitleColor(selected ? QiziIcons.ink : QiziIcons.ink3, for: .normal)
      button.layer.cornerRadius = 15
      button.layer.cornerCurve = .continuous
    }
  }

  private func scrollSelectedCategoryIntoView(animated: Bool) {
    guard let index = SymbolCategory.all.firstIndex(of: viewModel.currentCategory),
          categoryButtons.indices.contains(index) else { return }
    let button = categoryButtons[index]
    // 按钮 frame 在 stackView 坐标系下即 scrollView 的 content 坐标系
    // (stackView 原点就是 content 原点), 可直接用于 scrollRectToVisible。
    categoryScrollView.scrollRectToVisible(button.frame.insetBy(dx: -8, dy: 0), animated: animated)
  }

  @objc private func categoryTapped(_ sender: UIButton) {
    let category = SymbolCategory.all[sender.tag]
    guard category != viewModel.currentCategory else { return }
    viewModel.currentCategory = category
    updateCategorySelection()
    scrollSelectedCategoryIntoView(animated: true)
    // 与 emoji 分类栏同一反馈语言: selection tick + 选中胶囊 pop。
    UISelectionFeedbackGenerator().selectionChanged()
    if !QiziMotion.reduceMotion {
      sender.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
      UIView.animate(
        withDuration: 0.3, delay: 0,
        usingSpringWithDamping: 0.55, initialSpringVelocity: 0.6,
        options: [.allowUserInteraction]
      ) {
        sender.transform = .identity
      }
    }
  }
}

extension BottomRowView {
  @objc func returnKeyboardPressHandled(_ button: UIButton) {
    // 按下时半透明反馈。
    button.alpha = 0.6
    actionHandler.handle(.press, on: .returnLastKeyboard)
  }

  @objc func returnKeyboardReleaseHandled(_ button: UIButton) {
    button.alpha = 1.0
    actionHandler.handle(.release, on: .returnLastKeyboard)
  }

  @objc func returnKeyboardCancelled(_ button: UIButton) {
    button.alpha = 1.0
  }

  @objc func lockStatePressHandled(_ button: UIButton) {
    actionHandler.handle(.press, on: .none)
  }

  @objc func lockStateReleaseHandled(_ button: UIButton) {
    let state = keyboardContext.classifySymbolKeyboardLockState
    button.setImage(QiziIcons.image(state ? QiziIcons.lockOpen : QiziIcons.lock, size: QiziIcons.bottomBarIconSize), for: .normal)
    keyboardContext.classifySymbolKeyboardLockState = !state
  }

  @objc func backspacePressHandled(_ button: UIButton) {
    button.backgroundColor = style.pressedBackgroundColor
    actionHandler.handle(.press, on: .backspace)
  }

  @objc func backspaceReleaseHandled(_ button: UIButton) {
    button.backgroundColor = .clear
    // 气泡接管过本次按压: 松手已由手势收尾 (删/取消), 不再发 release。
    if clearAllBubbleConsumedRelease {
      clearAllBubbleConsumedRelease = false
      return
    }
    actionHandler.handle(.release, on: .backspace)
  }

  // MARK: - 清空内容气泡 (上滑/长按, 与主键盘 KeyboardButton 同款)

  private func beginClearAllBubbleIfNeeded() {
    guard !clearAllBubbleActive,
          let handler = actionHandler as? StandardKeyboardActionHandler,
          handler.beginClearAllBubble() != nil else { return }
    clearAllBubbleActive = true
    clearAllBubbleConsumedRelease = true
  }

  private func updateClearAllBubble(_ gesture: UIGestureRecognizer) {
    guard clearAllBubbleActive, let window = backspaceButton.window else { return }
    _ = (actionHandler as? StandardKeyboardActionHandler)?
      .updateClearAllBubble(fingerInWindow: gesture.location(in: window))
  }

  private func endClearAllBubble(_ gesture: UIGestureRecognizer) {
    guard clearAllBubbleActive else { return }
    clearAllBubbleActive = false
    backspaceButton.backgroundColor = .clear
    guard let handler = actionHandler as? StandardKeyboardActionHandler,
          let window = backspaceButton.window else { return }
    let confirmed = gesture.state == .ended
      && handler.updateClearAllBubble(fingerInWindow: gesture.location(in: window))
    handler.endClearAllBubble(confirmed: confirmed)
  }

  @objc func backspacePanHandled(_ gesture: UIPanGestureRecognizer) {
    switch gesture.state {
    case .changed:
      if !clearAllBubbleActive {
        let translation = gesture.translation(in: backspaceButton)
        if translation.y <= -28, abs(translation.x) <= abs(translation.y) * 0.5 {
          beginClearAllBubbleIfNeeded()
        }
      }
      updateClearAllBubble(gesture)
    case .ended, .cancelled, .failed:
      endClearAllBubble(gesture)
    default:
      break
    }
  }

  @objc func backspaceLongPressHandled(_ gesture: UILongPressGestureRecognizer) {
    switch gesture.state {
    case .began:
      beginClearAllBubbleIfNeeded()
      updateClearAllBubble(gesture)
    case .changed:
      updateClearAllBubble(gesture)
    case .ended, .cancelled, .failed:
      endClearAllBubble(gesture)
    default:
      break
    }
  }
}
