//
//  SymbolsVerticalView.swift
//
//
//  Created by morse on 2023/9/6.
//

import HamsterUIKit
import UIKit

/// 垂直划动符号列表
class SymbolsVerticalView: NibLessView {
  typealias InitDataBuilder = (UICollectionViewDiffableDataSource<Int, String>) -> Void

  // MARK: - Properties

  override class var layerClass: AnyClass {
    CAShapeLayer.self
  }

  private var shapeLayer: CAShapeLayer!
  private var style: NonStandardKeyboardStyle
  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private let dataBuilder: InitDataBuilder
  private var oldFrame: CGRect!

  public var diffalbeDataSource: UICollectionViewDiffableDataSource<Int, String> {
    symbolsVerticalListView.diffalbeDataSource
  }

  private var collectionDelegateBuilder: () -> UICollectionViewDelegate

  /// 符号列表视图
  private lazy var symbolsVerticalListView: SymbolsVerticalListView = {
    let view = SymbolsVerticalListView(style: style, keyboardContext: keyboardContext, actionHandler: actionHandler, dataBuilder: dataBuilder)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.delegate = collectionDelegateBuilder()
    return view
  }()

  // MARK: - Initialization

  init(
    style: NonStandardKeyboardStyle,
    keyboardContext: KeyboardContext,
    actionHandler: KeyboardActionHandler,
    dataBuilder: @escaping InitDataBuilder,
    collectionDelegateBuilder: @escaping () -> UICollectionViewDelegate
  ) {
    self.style = style
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    self.dataBuilder = dataBuilder
    self.collectionDelegateBuilder = collectionDelegateBuilder

    super.init(frame: .zero)

    self.shapeLayer = layer as? CAShapeLayer

    self.oldFrame = self.frame

    setupView()
    setupAppearance()
  }

  override func constructViewHierarchy() {
    addSubview(symbolsVerticalListView)
  }

  override func activateViewConstraints() {
    symbolsVerticalListView.fillSuperview()
  }

  func setupView() {
    constructViewHierarchy()
    activateViewConstraints()
  }

  override func setupAppearance() {
    if self.oldFrame != self.frame, self.frame != .zero {
      self.oldFrame = self.frame

      // 底部阴影边框
      self.shapeLayer.fillColor = style.shadowColor.cgColor
      self.shapeLayer.path = underPath.cgPath
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    setupAppearance()
  }

  func setStyle(_ style: NonStandardKeyboardStyle) {
    self.style = style
    self.symbolsVerticalListView.setStyle(style)

    setupAppearance()
  }

  /// 内容是否超出列高可滚动 (恰好 4 格时不可滚, 点选意图无歧义)。
  var isContentScrollable: Bool {
    symbolsVerticalListView.contentSize.height > symbolsVerticalListView.bounds.height + 0.5
  }

  /// 选完拼音后把列表滚回顶部: 下一个音节的列表从头看, 不用用户自己滑回去。
  /// 立即复位 (不动画): 列表重建后立刻在顶部, 快速连续点选也不会停在半路。
  /// 先 layoutIfNeeded() 保证新内容尺寸已算好, 再置 contentOffset。
  /// 当前段读音高亮: 拼音栏首项选中态 (按下底色),
  /// 默认符号栏取消。程序选中不触发 didSelect。
  func setCurrentItemHighlighted(_ highlighted: Bool) {
    let list = symbolsVerticalListView
    let first = IndexPath(item: 0, section: 0)
    if highlighted,
       list.numberOfItems(inSection: 0) > 0 {
      if list.indexPathsForSelectedItems != [first] {
        list.selectItem(
          at: first, animated: false, scrollPosition: [])
      }
    } else {
      list.indexPathsForSelectedItems?.forEach {
        list.deselectItem(at: $0, animated: false)
      }
    }
  }

  func resetScrollToTop() {
    // 已在顶部 (绝大多数点选) 直接返回: layoutIfNeeded 是同步强制
    // 布局, 每次刷新都跑会把点选后的同帧更新拖慢。
    guard symbolsVerticalListView.contentOffset != .zero else { return }
    symbolsVerticalListView.layoutIfNeeded()
    symbolsVerticalListView.setContentOffset(.zero, animated: false)
  }

  /// 底部深色样式路径
  var underPath: UIBezierPath {
    CAShapeLayer.underPath(size: CGSize(width: frame.size.width, height: frame.size.height + 1), cornerRadius: style.cornerRadius)
  }
}

private class SymbolsVerticalListView: UICollectionView {
  typealias InitDataBuilder = (UICollectionViewDiffableDataSource<Int, String>) -> Void

  // MARK: - Properties

  private var style: NonStandardKeyboardStyle
  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private let dataBuilder: InitDataBuilder

  public var diffalbeDataSource: UICollectionViewDiffableDataSource<Int, String>!

  // MARK: - Initialization

  init(style: NonStandardKeyboardStyle, keyboardContext: KeyboardContext, actionHandler: KeyboardActionHandler, dataBuilder: @escaping InitDataBuilder) {
    self.style = style
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    // 恰好 4 格填满列高 (build-112 反馈: 旧 list 布局按内容
    // 高排, 一屏挤 5 个符号含「…」, 每格太矮): 每格高恒为
    // 列高 1/4, 与三行按键区等分对齐; 超出 4 个的符号/拼音
    // 音节纵向滚动看, 格高不随个数变化。分隔线由 cell 自绘
    // 发丝线 (见 SymbolCell.showsSeparator), 不再用 list 配置。
    let layout = UICollectionViewCompositionalLayout(sectionProvider: { _, _ in
      let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
        widthDimension: .fractionalWidth(1),
        heightDimension: .fractionalHeight(0.25)))
      let group = NSCollectionLayoutGroup.vertical(
        layoutSize: NSCollectionLayoutSize(
          widthDimension: .fractionalWidth(1),
          heightDimension: .fractionalHeight(1)),
        subitems: [item])
      let section = NSCollectionLayoutSection(group: group)
      section.contentInsets = .zero
      section.interGroupSpacing = .zero
      return section
    })
    self.dataBuilder = dataBuilder

    super.init(frame: .zero, collectionViewLayout: layout)

    self.diffalbeDataSource = makeDataSource()
    self.showsVerticalScrollIndicator = false
    self.alwaysBounceVertical = false
    // 左栏点选即时响应 (build-124 反馈: 点拼音慢半拍): 本列是
    // UIScrollView, delaysContentTouches 默认 true 会先扣住触摸等
    // 滚动判定, 按下高亮/反馈被拖后, 与按键 touchesBegan 即触发
    // 形成落差。关掉延迟按下即高亮; canCancelContentTouches 保持
    // true, 真拖动时滚动仍能取消这次点选 (列表超 4 格可滚)。
    self.delaysContentTouches = false
    self.canCancelContentTouches = true

    setupAppearance()

    // 圆角与键帽一致 (连续圆角), 裁掉格子底色溢出
    self.layer.cornerRadius = style.cornerRadius
    self.layer.cornerCurve = .continuous
    self.clipsToBounds = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setupAppearance() {
    self.backgroundColor = style.backgroundColor
    if let color = style.borderColor {
      self.layer.borderColor = color.cgColor
      self.layer.borderWidth = 1
    }

    dataBuilder(self.diffalbeDataSource)
  }

  func setStyle(_ style: NonStandardKeyboardStyle) {
    self.style = style
    self.layer.cornerRadius = style.cornerRadius

    setupAppearance()
  }

  // MARK: - Functional

  func symbolCellRegistration() -> UICollectionView.CellRegistration<SymbolCell, String> {
    UICollectionView.CellRegistration { [unowned self] cell, indexPath, item in
      // 发丝分隔线只画在格与格之间: 每屏第 4 格与列表末格
      // 底边不画, 免得贴着列底圆角多一条线。
      let count = diffalbeDataSource.snapshot().numberOfItems
      let showsSeparator = indexPath.item % 4 != 3 && indexPath.item != count - 1
      cell.updateWithSymbol(item, style: style, showsSeparator: showsSeparator)
    }
  }

  func makeDataSource() -> UICollectionViewDiffableDataSource<Int, String> {
    let cellRegistration = symbolCellRegistration()
    return UICollectionViewDiffableDataSource(collectionView: self) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: item)
    }
  }
}
