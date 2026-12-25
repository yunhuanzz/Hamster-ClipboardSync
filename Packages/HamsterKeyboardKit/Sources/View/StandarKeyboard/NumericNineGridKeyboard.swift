//
//  NumericNineGridKeyboard.swift
//
//
//  Created by morse on 2023/9/5.
//

import HamsterKit
import HamsterUIKit
import UIKit

/// 数字九宫格键盘
public class NumericNineGridKeyboard: KeyboardTouchView, UICollectionViewDelegate {
  // MARK: - Properties

  private let keyboardLayoutProvider: NumericNineGridKeyboardLayoutProvider
  private let actionHandler: KeyboardActionHandler
  private let appearance: KeyboardAppearance
  private var keyboardContext: KeyboardContext
  private var calloutContext: KeyboardCalloutContext
  private var rimeContext: RimeContext
  private var nonStandardStyle: NonStandardKeyboardStyle

  // 屏幕方向
  private var interfaceOrientation: InterfaceOrientation

  private var userInterfaceStyle: UIUserInterfaceStyle

  // 键盘是否浮动
  private var isKeyboardFloating: Bool

  /// 上次布局时的键盘高度缩放 (档位调节即时生效)。
  private var lastHeightScale: CGFloat = 0

  /// 符号列表视图
  private lazy var symbolsListView: SymbolsVerticalView = {
    let view = SymbolsVerticalView(
      style: nonStandardStyle,
      keyboardContext: keyboardContext,
      actionHandler: actionHandler,
      dataBuilder: { [unowned self] in
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(keyboardContext.symbolsOfNumericNineGridKeyboard, toSection: 0)
        $0.apply(snapshot, animatingDifferences: false)
      },
      collectionDelegateBuilder: { [unowned self] in self }
    )
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 按键 insets: 与中文九宫格同一份共享几何
  /// (QiziNineGridGeometry, 竖屏 4pt/其余 3pt), 键面与
  /// 按压气泡锚点两处逐项相等, 不再各写一份。
  private var keyInsets: UIEdgeInsets {
    if keyboardContext.interfaceOrientation.isPortrait, keyboardContext.deviceType != .pad {
      return QiziNineGridGeometry.portraitKeyInsets
    }
    return QiziNineGridGeometry.fallbackKeyInsets
  }

  /// 边列宽度占比: 与中文九宫格同一份共享几何 (竖屏
  /// 17.3%); 横屏保持 provider 值 (16.5% 一带)。
  private func edgeWidthPercentage(providerValue: CGFloat) -> CGFloat {
    if keyboardContext.interfaceOrientation.isPortrait, keyboardContext.deviceType != .pad {
      return QiziNineGridGeometry.portraitEdgeWidthPercentage
    }
    return providerValue
  }

  /// 符号列表容器视图
  private lazy var symbolsListContainerView: UIView = {
    // 与按键同一套 insets, 符号列面与底行「符号」键面严格对齐
    let insets = keyInsets

    let container = UIView(frame: .zero)
    container.translatesAutoresizingMaskIntoConstraints = false
    container.backgroundColor = .clear

    container.addSubview(symbolsListView)
    NSLayoutConstraint.activate([
      symbolsListView.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
      symbolsListView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
      symbolsListView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
      symbolsListView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
    ])
    return container
  }()

  /// 缓存所有按键视图
  private var keyboardRows: [[KeyboardButton]] = []

  /// 静态约束
  private var staticConstraints: [NSLayoutConstraint] = []
  /// 动态约束
  private var dynamicConstraints: [NSLayoutConstraint] = []

  // MARK: - 计算属性

  private var layout: KeyboardLayout {
    keyboardLayoutProvider.keyboardLayout(for: keyboardContext)
  }

  private var layoutConfig: KeyboardLayoutConfiguration {
    .standard(for: keyboardContext)
  }

  // MARK: - Initialization

  init(
    actionHandler: KeyboardActionHandler,
    appearance: KeyboardAppearance,
    keyboardContext: KeyboardContext,
    calloutContext: KeyboardCalloutContext,
    rimeContext: RimeContext
  ) {
    self.keyboardLayoutProvider = NumericNineGridKeyboardLayoutProvider(keyboardContext: keyboardContext)
    self.actionHandler = actionHandler
    self.appearance = appearance
    self.keyboardContext = keyboardContext
    self.calloutContext = calloutContext
    self.rimeContext = rimeContext
    self.interfaceOrientation = keyboardContext.interfaceOrientation
    self.isKeyboardFloating = keyboardContext.isKeyboardFloating
    self.userInterfaceStyle = keyboardContext.colorScheme
    self.nonStandardStyle = appearance.nonStandardKeyboardStyle

    super.init(frame: .zero)

    setupKeyboardView()

    // 符号列末格自定义入口 (A+P2), 默认选中数字段;
    // 保存后重刷符号列快照即时生效。
    symbolsListView.onCustomTap = { [weak self] in
      guard let self else { return }
      SymbolBarEditorView.present(
        in: self, keyboardContext: keyboardContext, source: .numeric
      ) { [weak self] in
        guard let self else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(
          keyboardContext.symbolsOfNumericNineGridKeyboard, toSection: 0)
        symbolsListView.diffalbeDataSource.apply(
          snapshot, animatingDifferences: false)
      }
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: - Layout

  func setupKeyboardView() {
    backgroundColor = .clear

    constructViewHierarchy()
    activateViewConstraints()
  }

  override public func constructViewHierarchy() {
    // 添加右侧符号划动列表
    addSubview(symbolsListContainerView)

    // 添加按键
    for (rowIndex, row) in layout.itemRows.enumerated() {
      var tempRow = [KeyboardButton]()
      for (itemIndex, item) in row.enumerated() {
        var item = item
        item.insets = keyInsets
        let buttonItem = KeyboardButton(
          row: rowIndex,
          column: itemIndex,
          item: item,
          actionHandler: actionHandler,
          keyboardContext: keyboardContext,
          rimeContext: rimeContext,
          calloutContext: calloutContext,
          appearance: appearance
        )
        buttonItem.translatesAutoresizingMaskIntoConstraints = false
        // 需要将按键添加至 touchView, 统一处理
        addSubview(buttonItem)
        tempRow.append(buttonItem)
      }
      keyboardRows.append(tempRow)
    }
  }

  override public func activateViewConstraints() {
    // 根据 keyboardContext 获取当前布局配置
    // 注意：临时变量缓存计算属性的值，避免重复计算
    let layoutConfig = layoutConfig

    // 键盘两侧按键宽度,其余按键平分剩余宽度
    let edgeButtonWidth = keyboardLayoutProvider.smallBottomWidth(for: keyboardContext)

    // 暂存中间部分按键，用于平分剩余宽度
    var availableItems = [KeyboardButton]()

    // 左侧符号栏约束
    staticConstraints.append(symbolsListContainerView.topAnchor.constraint(equalTo: topAnchor))
    staticConstraints.append(symbolsListContainerView.leadingAnchor.constraint(equalTo: leadingAnchor))

    for row in keyboardRows {
      for button in row {
        // 按键高度约束（高度包含 insets 部分）
        let buttonHeightConstraint = button.heightAnchor.constraint(equalToConstant: layoutConfig.rowHeight)
        buttonHeightConstraint.identifier = "\(button.row)-\(button.column)-button-height"
        // 注意：必须设置高度约束的优先级，Autolayout 会根据此约束自动更新根视图的高度，否则会与系统自动添加的约束冲突，会有错误日志输出。
        buttonHeightConstraint.priority = .defaultHigh
        dynamicConstraints.append(buttonHeightConstraint)

        // 按键宽度约束 (build-121 前的底行布局): 底行首键
        // (符号, 与左侧符号列同宽) 与每行末键 (右列/发送)
        // 固定边宽——边宽取共享几何 17.3%, 与中文九宫格
        // 边列逐项相等; 其余键 (数字/返回/0/空格) 全局等宽
        // 平分剩余, 与中文九宫格中间三键同一套算法。
        if (button.column == 0 && button.row + 1 == keyboardRows.endIndex) || button.column + 1 == row.endIndex {
          staticConstraints.append(button.widthAnchor.constraint(
            equalTo: widthAnchor,
            multiplier: edgeWidthPercentage(providerValue: edgeButtonWidth.percentageValue!)))
        } else {
          availableItems.append(button)
        }

        if button.row == 0 {
          // 首行添加按键相对视图的 top 约束
          staticConstraints.append(button.topAnchor.constraint(equalTo: topAnchor))
        } else {
          // 其他列添加相对上一行的符号约束
          // 其他行添加按键相对上一行按键的 top 约束
          let prevRowItem = keyboardRows[button.row - 1][0]
          staticConstraints.append(button.topAnchor.constraint(equalTo: prevRowItem.bottomAnchor))

          // 最后一行的第一列添加相对划动符号列的 top 约束
          if button.column == 0, button.row + 1 == keyboardRows.endIndex {
            staticConstraints.append(button.topAnchor.constraint(equalTo: symbolsListContainerView.bottomAnchor))
            staticConstraints.append(symbolsListContainerView.widthAnchor.constraint(equalTo: button.widthAnchor))
          }

          // 最后一行底边与视图底边等高钉死 (与中文九宫格同一条
          // equal 约束): 旧版 lessThanOrEqual 让数字键盘总高不由
          // 4×rowHeight 决定、靠系统给高, 与中文九键来回切换时
          // 键面/气泡锚点 visibly 跳变 (用户 2026-12-21 仍报
          // 气泡大小不一致, 常量统一后剩的就是这条)。
          // 布局数学 (竖屏 393pt/行高 56/缩放 1): 两键盘均
          // 工具栏 48 + 4 行×56 = 272pt 总高; 中键宽
          // (1−0.173×2)/3×393 = 85.7, 键面 77.7×48 (insets 4),
          // 气泡 80×92 颈 56, 逐项相等。
          if button.row + 1 == keyboardRows.endIndex {
            staticConstraints.append(button.bottomAnchor.constraint(equalTo: bottomAnchor))
          }
        }

        // 首列按键添加相对划动符号视图的 leading 约束
        if button.column == 0, button.row + 1 == keyboardRows.endIndex {
          staticConstraints.append(button.leadingAnchor.constraint(equalTo: leadingAnchor))
        } else if button.column == 0 {
          staticConstraints.append(button.leadingAnchor.constraint(equalTo: symbolsListContainerView.trailingAnchor))
        } else {
          // 其他列按键添加相对与前一个按键的 leading 约束
          let prevItem = keyboardRows[button.row][button.column - 1]
          staticConstraints.append(button.leadingAnchor.constraint(equalTo: prevItem.trailingAnchor))

          if button.column + 1 == row.endIndex {
            // 最后一列按键添加相对行的 trailing 约束
            staticConstraints.append(button.trailingAnchor.constraint(equalTo: trailingAnchor))
          }
        }
      }
    }

    if let firstItem = availableItems.first {
      for item in availableItems.dropFirst() {
        staticConstraints.append(item.widthAnchor.constraint(equalTo: firstItem.widthAnchor))
      }
    }

    NSLayoutConstraint.activate(staticConstraints + dynamicConstraints)
  }

  override public func layoutSubviews() {
    super.layoutSubviews()

    if userInterfaceStyle != keyboardContext.colorScheme {
      userInterfaceStyle = keyboardContext.colorScheme
      nonStandardStyle = appearance.nonStandardKeyboardStyle
      symbolsListView.setStyle(nonStandardStyle)
      keyboardRows.forEach { $0.forEach { $0.setNeedsLayout() }}
    }

    guard interfaceOrientation != keyboardContext.interfaceOrientation
      || isKeyboardFloating != keyboardContext.isKeyboardFloating
      || lastHeightScale != keyboardContext.keyboardHeightScale else { return }
    interfaceOrientation = keyboardContext.interfaceOrientation
    isKeyboardFloating = keyboardContext.isKeyboardFloating
    lastHeightScale = keyboardContext.keyboardHeightScale

    // 根据 keyboardContext 获取当前布局配置
    // 注意：临时变量缓存计算属性的值，避免重复计算
    let layoutConfig = layoutConfig
    dynamicConstraints.forEach {
      $0.constant = layoutConfig.rowHeight
    }
  }
}

public extension NumericNineGridKeyboard {
  func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
    let char = symbolsListView.diffalbeDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    if keyboardContext.leftSymbolProcessByRimeOnNineGridOfNumericKeyboard {
      actionHandler.handle(.press, on: .character(char))
    } else {
      actionHandler.handle(.press, on: .symbol(.init(char: char)))
    }
    return true
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    guard let _ = collectionView.cellForItem(at: indexPath) else { return }
    let char = symbolsListView.diffalbeDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    if keyboardContext.leftSymbolProcessByRimeOnNineGridOfNumericKeyboard {
      actionHandler.handle(.release, on: .character(char))
    } else {
      actionHandler.handle(.release, on: .symbol(.init(char: char)))
    }
    collectionView.deselectItem(at: indexPath, animated: true)
  }
}
