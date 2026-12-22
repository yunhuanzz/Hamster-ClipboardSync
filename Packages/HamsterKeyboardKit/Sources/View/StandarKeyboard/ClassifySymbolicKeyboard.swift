//
//  ClassifySymbolicKeyboard.swift
//
//
//  Created by morse on 2023/9/5.
//

import HamsterUIKit
import UIKit

/// 分类符号键盘 (第 10 轮第 5 条: 仿微信符号菜单重排)。
///
/// 布局 (自上而下, 与微信输入法符号菜单一致):
///   顶部快符条 (SymbolQuickStripView) + 符号网格 (SymbolsView, 全宽)
///   + 底部类别条 (BottomRowView: 绿 ← 返回 + 横向滚动的类别按钮 + 锁定 + ⌫)。
/// 左侧分类栏 ClassifyView 已删: 它复用 SymbolCell 做分类标签,
/// "特殊"一栏在列表 cell 里被缩成约 40% 的部首簇 (乱码观感),
/// 新的底部类别条用 UIButton + 显式 15pt 字体, 不再经过 SymbolCell。
///
/// 背景: 透明, 与键盘根同一块玻璃底 (见 setupAppearance),
/// 子视图一律 .clear, 不再各铺一块深浅不一的底色。
class ClassifySymbolicKeyboard: NibLessView {
  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private let appearance: KeyboardAppearance
  private let layoutProvider: KeyboardLayoutProvider
  private var symbolsViewHeightConstraint: NSLayoutConstraint?
  private var bottomRowViewHeightConstraint: NSLayoutConstraint?

  // 屏幕方向
  private var interfaceOrientation: InterfaceOrientation
  private var userInterfaceStyle: UIUserInterfaceStyle

  private var style: NonStandardKeyboardStyle

  // 键盘是否浮动
  private var isKeyboardFloating: Bool

  /// 上次布局时的键盘高度缩放 (档位调节即时生效)。
  private var lastHeightScale: CGFloat = 0

  private lazy var viewModel: ClassifySymbolicViewModel = {
    let vm = ClassifySymbolicViewModel()
    return vm
  }()

  /// 顶部快符条: 常用符号横向滚动, 点按直接上屏。
  private lazy var quickStripView: SymbolQuickStripView = {
    let view = SymbolQuickStripView(style: style, actionHandler: actionHandler, keyboardContext: keyboardContext)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 符号网格 (全宽, 复用 SymbolsView; 分类切换由 viewModel 驱动)。
  private lazy var symbolsView: SymbolsView = {
    let view = SymbolsView(style: style, keyboardContext: keyboardContext, actionHandler: actionHandler, viewModel: viewModel)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 底部类别条: 绿 ← 返回 + 横向滚动的类别按钮 + 锁定 + ⌫。
  private lazy var bottomRow: BottomRowView = {
    let view = BottomRowView(
      style: style,
      actionHandler: actionHandler,
      keyboardContext: keyboardContext,
      viewModel: viewModel)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  // MARK: - 计算属性

  private var layoutConfig: KeyboardLayoutConfiguration {
    .standard(for: keyboardContext)
  }

  // MARK: - Initailization

  init(actionHandler: KeyboardActionHandler, appearance: KeyboardAppearance, layoutProvider: KeyboardLayoutProvider, keyboardContext: KeyboardContext) {
    self.actionHandler = actionHandler
    self.appearance = appearance
    self.layoutProvider = layoutProvider
    self.keyboardContext = keyboardContext
    self.interfaceOrientation = keyboardContext.interfaceOrientation
    self.isKeyboardFloating = keyboardContext.isKeyboardFloating
    self.userInterfaceStyle = keyboardContext.colorScheme
    self.style = appearance.nonStandardKeyboardStyle

    super.init(frame: .zero)

    setupAppearance()
    constructViewHierarchy()
    activateViewConstraints()
  }

  override func setupAppearance() {
    // 与键盘根同一块玻璃底 (build-112 反馈 1): 旧版整块
    // standardKeyboardBackground (浅色 #D5D6DD) 比系统底区
    // #E0E0E8 深一档, 符号面板上下边缘各一道色差缝; 默认
    // 画布时透明露出根视图半透明纱 + 系统材质, 子视图本就
    // .clear, 整块底色仍只有根视图一处来源。自定义配色
    // 方案才用方案的不透明底色。
    let dark = keyboardContext.hasDarkColorScheme
    let canvas = appearance.backgroundStyle.backgroundColor
    backgroundColor = QiziTheme.isDefaultCanvas(canvas, dark: dark)
      ? .clear : canvas
  }

  // MARK: - Layout

  /// 构建视图层次
  override func constructViewHierarchy() {
    addSubview(quickStripView)
    addSubview(symbolsView)
    addSubview(bottomRow)
    symbolsView.onEditNumericSymbols = { [weak self] in
      self?.showNumericSymbolEditor()
    }
  }

  /// 数字键盘符号编辑面板: 全覆盖符号菜单 (含快符条与
  /// 类别条), 完成即收起回到符号菜单原位置。每次打开
  /// 新建, 读最新配置 (主 App 改过也立刻反映)。
  private func showNumericSymbolEditor() {
    let editor = NumericSymbolEditorView(keyboardContext: keyboardContext)
    editor.translatesAutoresizingMaskIntoConstraints = false
    editor.alpha = 0
    editor.onClose = { [weak editor] in
      guard let editor else { return }
      UIView.animate(withDuration: 0.2, animations: {
        editor.alpha = 0
      }, completion: { _ in
        editor.removeFromSuperview()
      })
    }
    addSubview(editor)
    NSLayoutConstraint.activate([
      editor.topAnchor.constraint(equalTo: topAnchor),
      editor.bottomAnchor.constraint(equalTo: bottomAnchor),
      editor.leadingAnchor.constraint(equalTo: leadingAnchor),
      editor.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
    UIView.animate(withDuration: 0.2) {
      editor.alpha = 1
    }
  }

  /// 激活视图约束
  override func activateViewConstraints() {
    let layoutConfig = layoutConfig
    let symbolViewHeight = layoutConfig.rowHeight * 3

    bottomRowViewHeightConstraint = bottomRow.heightAnchor.constraint(equalToConstant: layoutConfig.rowHeight)
    bottomRowViewHeightConstraint?.priority = .defaultHigh
    symbolsViewHeightConstraint = symbolsView.heightAnchor.constraint(equalToConstant: symbolViewHeight)
    symbolsViewHeightConstraint?.priority = .defaultHigh

    NSLayoutConstraint.activate([
      quickStripView.topAnchor.constraint(equalTo: topAnchor),
      quickStripView.leadingAnchor.constraint(equalTo: leadingAnchor),
      quickStripView.trailingAnchor.constraint(equalTo: trailingAnchor),
      quickStripView.heightAnchor.constraint(equalToConstant: 40),

      symbolsView.topAnchor.constraint(equalTo: quickStripView.bottomAnchor),
      symbolsView.leadingAnchor.constraint(equalTo: leadingAnchor),
      symbolsView.trailingAnchor.constraint(equalTo: trailingAnchor),

      bottomRow.leadingAnchor.constraint(equalTo: leadingAnchor),
      bottomRow.trailingAnchor.constraint(equalTo: trailingAnchor),
      bottomRow.topAnchor.constraint(equalTo: symbolsView.bottomAnchor),
      bottomRow.bottomAnchor.constraint(equalTo: bottomAnchor),

      bottomRowViewHeightConstraint!,
      symbolsViewHeightConstraint!
    ])
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    if userInterfaceStyle != keyboardContext.colorScheme {
      userInterfaceStyle = keyboardContext.colorScheme
      style = appearance.nonStandardKeyboardStyle
      setupAppearance()
      quickStripView.setStyle(style)
      symbolsView.setStyle(style)
      bottomRow.setStyle(style)
    }

    guard interfaceOrientation != keyboardContext.interfaceOrientation
      || isKeyboardFloating != keyboardContext.isKeyboardFloating
      || lastHeightScale != keyboardContext.keyboardHeightScale else { return }
    interfaceOrientation = keyboardContext.interfaceOrientation
    isKeyboardFloating = keyboardContext.isKeyboardFloating
    lastHeightScale = keyboardContext.keyboardHeightScale

    let layoutConfig = layoutConfig
    let symbolViewHeight = layoutConfig.rowHeight * 3
    symbolsViewHeightConstraint?.constant = symbolViewHeight
    bottomRowViewHeightConstraint?.constant = layoutConfig.rowHeight
  }
}
