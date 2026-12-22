//
//  SymbolsView.swift
//
//
//  Created by morse on 2023/9/5.
//

import Combine
import UIKit

/// 符号显示视图
class SymbolsView: UICollectionView {
  var style: NonStandardKeyboardStyle
  let keyboardContext: KeyboardContext
  let actionHandler: KeyboardActionHandler
  let viewModel: ClassifySymbolicViewModel
  var subscriptions = Set<AnyCancellable>()
  private var diffableDataSource: UICollectionViewDiffableDataSource<Int, Symbol>!
  /// 按压放大气泡 (加到父视图符号面板上, 见 SymbolPressBubbleView)。
  private let pressBubble = SymbolPressBubbleView()
  /// 滚到底「编辑符号」入口点击 (宿主打开数字键盘符号编辑面板)。
  var onEditNumericSymbols: (() -> Void)?

  init(style: NonStandardKeyboardStyle, keyboardContext: KeyboardContext, actionHandler: KeyboardActionHandler, viewModel: ClassifySymbolicViewModel) {
    self.style = style
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    self.viewModel = viewModel

    let layout = {
      // 普通 flow layout: 白键网格不要行分隔线 (微信符号菜单也没有),
      // 旧 SeparatorCollectionViewFlowLayout 会在每行下面画一条横线。
      let layout = UICollectionViewFlowLayout()
      layout.scrollDirection = .vertical
      // 滚到底的「编辑符号」页脚 (数字键盘左侧符号列编辑入口)。
      layout.footerReferenceSize = CGSize(width: 0, height: 60)
      return layout
    }()

    super.init(frame: .zero, collectionViewLayout: layout)

    self.alwaysBounceVertical = true
    self.delegate = self
    self.register(
      EditSymbolsFooterView.self,
      forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
      withReuseIdentifier: EditSymbolsFooterView.identifier)
    self.diffableDataSource = makeDataSource()

    setupAppearance()

    // init data
    diffableDataSource.apply(makeSnapshot(symbols: viewModel.currentCategory.symbols), animatingDifferences: false)
    scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: false)

    combine()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    // 面板离场 (切回主键盘/收起键盘) 时气泡一并收掉,
    // 它挂在父视图上, 不随本视图自动消失。
    if newWindow == nil {
      pressBubble.hide(animated: false)
    }
  }

  func setupAppearance() {
    // 背景透明, 由 ClassifySymbolicKeyboard 提供整块不透明底色
    // (第 10 轮第 5 条: 旧 style.backgroundColor 与键盘根底色深浅不一,
    // 侧栏 / 网格 / 底行渲染成三块不同深浅)。
    self.backgroundColor = .clear
  }

  func reloadDiffableData() {
    var snapshot = diffableDataSource.snapshot()
    snapshot.reloadSections([0])
    diffableDataSource.apply(snapshot)
  }

  func setStyle(_ style: NonStandardKeyboardStyle) {
    self.style = style
    setupAppearance()
    reloadDiffableData()
  }

  func combine() {
    viewModel.$currentCategory
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] in
        pressBubble.hide(animated: false)
        diffableDataSource.apply(makeSnapshot(symbols: $0.symbols), animatingDifferences: false)
        self.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: false)
      }
      .store(in: &subscriptions)
  }

  func makeDataSource() -> UICollectionViewDiffableDataSource<Int, Symbol> {
    let symbolCellRegistration = UICollectionView.CellRegistration<SymbolCell, Symbol> { [unowned self] cell, _, symbol in
      // TODO: 符号分类国际化
      // cell.text = KKL10n.text(forKey: symbol.rawValue, locale: keyboardContext.locale)
      cell.updateWithSymbol(
        symbol.char,
        style: style,
        // 第 12 轮第 2 条: 白键只属于符号菜单; 侧栏复用 SymbolCell 时
        // 不传此参数 (默认 false), 保持第 11 轮之前的灰底扁平样式。
        showsKeyBackground: true,
        // 符号菜单大字号 (格子放大到 8 列后同步放大字形, 少误触;
        // 九宫格左侧符号栏不传, 保持默认 15pt)。
        fontSize: SymbolGridLayout.glyphFontSize
      )
    }

    let dataSource = UICollectionViewDiffableDataSource<Int, Symbol>(collectionView: self) { collectionView, indexPath, symbol in
      collectionView.dequeueConfiguredReusableCell(using: symbolCellRegistration, for: indexPath, item: symbol)
    }
    dataSource.supplementaryViewProvider = { [unowned self] collectionView, kind, indexPath in
      let footer = collectionView.dequeueReusableSupplementaryView(
        ofKind: kind,
        withReuseIdentifier: EditSymbolsFooterView.identifier,
        for: indexPath)
      (footer as? EditSymbolsFooterView)?.configure(
        dark: keyboardContext.hasDarkColorScheme) { [weak self] in
        self?.onEditNumericSymbols?()
      }
      return footer
    }
    return dataSource
  }

  func makeSnapshot(symbols: [Symbol]) -> NSDiffableDataSourceSnapshot<Int, Symbol> {
    var snapshot = NSDiffableDataSourceSnapshot<Int, Symbol>()
    snapshot.appendSections([0])
    snapshot.appendItems(symbols, toSection: 0)
    return snapshot
  }
}

extension SymbolsView: UICollectionViewDelegate {
  /// 按下高亮即浮出放大气泡; 拖动换格时 highlight 跟着换,
  /// 气泡换字换位不重播动画 (见 SymbolPressBubbleView.show)。
  func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
    guard let cell = collectionView.cellForItem(at: indexPath),
          let container = superview else { return }
    let item = diffableDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    pressBubble.show(symbol: item.char, anchoredTo: cell, in: container)
  }

  func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
    // 格子已滚出/被复用时拿不到 cell, 无条件收, 免得气泡悬空。
    guard let cell = collectionView.cellForItem(at: indexPath) else {
      pressBubble.hide()
      return
    }
    pressBubble.hide(anchoredTo: cell)
  }

  /// 开始滚动即收气泡 (按下拖动滚动时 highlight 也会取消,
  /// 这里兜底, 不让气泡跟着内容飘)。
  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    pressBubble.hide()
  }

  func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
    let item = diffableDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    actionHandler.handle(.press, on: .symbol(item))
    return true
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    // 选中即收 (未锁定时马上回主键盘, 不留气泡残影)。
    pressBubble.hide(animated: false)
    guard let _ = collectionView.cellForItem(at: indexPath) else { return }
    let item = diffableDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    collectionView.deselectItem(at: indexPath, animated: true)
    if !keyboardContext.classifySymbolKeyboardLockState {
      actionHandler.handle(.release, on: .returnLastKeyboard)
    }
    actionHandler.handle(.release, on: .symbol(item))
  }
}

extension SymbolsView: UICollectionViewDelegateFlowLayout {
  /// 网格布局: 8 列大格 (用户 2026-12-21: 符号太小易误触,
  /// 格子与字形一起放大, 一行 10 列改 8 列)。格子宽由实测
  /// 宽度反推, 行/列间距 4pt, 边距 8pt; 白键 = 格子内缩 2pt
  /// (SymbolCell), 白键间隙 = 4 + 4 = 8pt。393pt 宽时格子
  /// 43.6pt、白键 39.6pt (旧 10 列为 36.3/32.3pt, 点按面积
  /// +44%); 440pt 宽时格子 49.5pt、白键 45.5pt。字形 15->20pt。
  fileprivate enum SymbolGridLayout {
    static let columns: CGFloat = 8
    static let interitemSpacing: CGFloat = 4
    static let lineSpacing: CGFloat = 4
    static let horizontalInset: CGFloat = 8
    static let verticalInset: CGFloat = 8
    static let glyphFontSize: CGFloat = 20
    static let fallbackItemSize = CGSize(width: 48, height: 48)
  }

  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, insetForSectionAt section: Int) -> UIEdgeInsets {
    .horizontal(SymbolGridLayout.horizontalInset, vertical: SymbolGridLayout.verticalInset)
  }

  // 询问委托一个部分连续的行或列之间的间距。
  // 对于一个垂直滚动的网格，这个值表示连续的行之间的最小间距。
  // 对于一个水平滚动的网格，这个值代表连续的列之间的最小间距。
  // 这个间距不应用于标题和第一行之间的空间或最后一行和页脚之间的空间。
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumLineSpacingForSectionAt section: Int) -> CGFloat {
    return SymbolGridLayout.lineSpacing
  }

  // 向委托询问某部分的行或列中连续项目之间的间距。
  // 你对这个方法的实现可以返回一个固定的值或者为每个部分返回不同的间距值。
  // 对于一个垂直滚动的网格，这个值代表了同一行中项目之间的最小间距。
  // 对于一个水平滚动的网格，这个值代表同一列中项目之间的最小间距。
  // 这个间距是用来计算单行可以容纳多少个项目的，但是在确定了项目的数量之后，实际的间距可能会被向上调整。
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumInteritemSpacingForSectionAt section: Int) -> CGFloat {
    return SymbolGridLayout.interitemSpacing
  }

  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
    // 格子宽按实测宽度反推, 保证恰好 8 列 (不 floor: 余量不足 1pt,
    // 向下取整会在行尾攒出不对称空隙); 布局未就绪时回退到 48x48。
    let availableWidth = collectionView.bounds.width - SymbolGridLayout.horizontalInset * 2
    guard availableWidth > 0 else { return SymbolGridLayout.fallbackItemSize }
    let width = (availableWidth - SymbolGridLayout.interitemSpacing * (SymbolGridLayout.columns - 1)) / SymbolGridLayout.columns
    guard width > 0 else { return SymbolGridLayout.fallbackItemSize }
    return CGSize(width: width, height: width)
  }
}


/// 符号网格页脚: 滚到底出现的「编辑符号」入口, 打开
/// 数字键盘左侧符号列编辑面板。整宽胶囊按钮, 墨色字,
/// 与符号菜单同一套键帽语言, 不抢符号格子的视觉。
private final class EditSymbolsFooterView: UICollectionReusableView {
  static let identifier = "EditSymbolsFooterView"
  private let button = UIButton(type: .system)
  private var onTap: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    button.layer.cornerRadius = 16
    button.layer.cornerCurve = .continuous
    button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
    button.accessibilityLabel = "编辑符号, 数字键盘左侧符号列"
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addAction(UIAction { [weak self] _ in self?.onTap?() },
                     for: .touchUpInside)
    addSubview(button)
    NSLayoutConstraint.activate([
      button.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
      button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(dark: Bool, onTap: @escaping () -> Void) {
    self.onTap = onTap
    button.setTitle("编辑符号 · 数字键盘左侧列", for: .normal)
    button.setTitleColor(QiziTheme.ink(dark: dark), for: .normal)
    button.backgroundColor = QiziTheme.key(dark: dark)
  }
}
