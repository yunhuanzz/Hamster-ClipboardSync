//
//  SymbolsVerticalView.swift
//
//
//  Created by morse on 2023/9/6.
//

import HamsterUIKit
import UIKit

/// 垂直划动符号列表。两种形态共用一列:
/// - symbols: 默认符号态, 独立白键格有间隔, 底部一格是
///   自定义入口 (虚线圈+, 用户选定 A), 符号区只占上 3/4
///   滚动, 滚到底以最后一个符号为底, 无空白可拖;
/// - pinyin: 中文组字拼音边栏, 素面整列, 不出现自定义格,
///   不抢音节位 (边栏不高亮的旧口径不变)。
class SymbolsVerticalView: NibLessView {
  enum Mode { case symbols, pinyin }

  private(set) var mode: Mode = .symbols
  /// 底格自定义入口点击 (宿主打开符号栏编辑面板)。
  var onCustomTap: (() -> Void)?

  private let modeBox = SymbolColumnModeBox()

  /// 底格: 白键面与符号格同宽同高 (列高 1/4), 图标
  /// 虚线圈+ 自绘, 按下换按下底色, 无文字。
  private lazy var customButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.accessibilityLabel = "自定义符号栏"
    button.layer.cornerRadius = style.cornerRadius
    button.layer.cornerCurve = .continuous
    button.setImage(Self.dashedPlusImage(color: style.foregroundColor ?? .label), for: .normal)
    button.addAction(UIAction { [weak self] _ in self?.onCustomTap?() }, for: .touchUpInside)
    return button
  }()

  private var listBottomToCustom: NSLayoutConstraint!
  private var listBottomToSelf: NSLayoutConstraint!

  static func dashedPlusImage(color: UIColor) -> UIImage {
    let size = CGSize(width: 30, height: 30)
    return UIGraphicsImageRenderer(size: size).image { ctx in
      let cg = ctx.cgContext
      cg.setStrokeColor(color.withAlphaComponent(0.65).cgColor)
      cg.setLineWidth(1.7)
      cg.setLineCap(.round)
      cg.setLineDash(phase: 0, lengths: [3.6, 3.4])
      cg.strokeEllipse(in: CGRect(x: 3.5, y: 3.5, width: 23, height: 23))
      cg.setLineDash(phase: 0, lengths: [])
      cg.move(to: CGPoint(x: 15, y: 10)); cg.addLine(to: CGPoint(x: 15, y: 20))
      cg.move(to: CGPoint(x: 10, y: 15)); cg.addLine(to: CGPoint(x: 20, y: 15))
      cg.strokePath()
    }.withRenderingMode(.alwaysOriginal)
  }

  func setMode(_ newMode: Mode) {
    guard mode != newMode else { return }
    mode = newMode
    modeBox.showsCustomCell = newMode == .symbols
    customButton.isHidden = newMode != .symbols
    listBottomToCustom.isActive = newMode == .symbols
    listBottomToSelf.isActive = newMode != .symbols
    symbolsVerticalListView.applyMode(newMode)
    setNeedsLayout()
  }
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
    let view = SymbolsVerticalListView(style: style, keyboardContext: keyboardContext, actionHandler: actionHandler, dataBuilder: dataBuilder, modeBox: modeBox)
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
    addSubview(customButton)
    // 键面上下内缩 3.5 与符号格间隔一致: 按钮本体
    // 缩进, 外层 1/4 格区透明露画布。
  }

  override func activateViewConstraints() {
    // 符号格纵向内缩 3.5, 底格键面同样上下内缩 3.5
    // 才能与符号格间隔一致: 按钮本体占列高 1/4,
    // 键面由按钮背景画在内缩区 (见 layoutSubviews)。
    listBottomToCustom = symbolsVerticalListView.bottomAnchor.constraint(equalTo: customButton.topAnchor, constant: -3.5)
    listBottomToSelf = symbolsVerticalListView.bottomAnchor.constraint(equalTo: bottomAnchor)
    NSLayoutConstraint.activate([
      symbolsVerticalListView.topAnchor.constraint(equalTo: topAnchor),
      symbolsVerticalListView.leadingAnchor.constraint(equalTo: leadingAnchor),
      symbolsVerticalListView.trailingAnchor.constraint(equalTo: trailingAnchor),
      listBottomToCustom,
      customButton.leadingAnchor.constraint(equalTo: leadingAnchor),
      customButton.trailingAnchor.constraint(equalTo: trailingAnchor),
      // 键面上下各内缩 3.5: 与符号格 7pt 间隔一致,
      // 底边不贴列底 (容器 insets 之外再留半个间隔)。
      customButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3.5),
      customButton.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.25, constant: -7),
    ])
  }

  func setupView() {
    constructViewHierarchy()
    activateViewConstraints()
  }

  override func setupAppearance() {
    // 符号态每格自带白键面+间隔, 整列底影会把间隔填成
    // 整块 (旧「挤在一整块白格」观感), 只在拼音素面态画。
    shapeLayer.fillColor = mode == .pinyin ? style.shadowColor.cgColor : UIColor.clear.cgColor
    if self.oldFrame != self.frame, self.frame != .zero {
      self.oldFrame = self.frame
      self.shapeLayer.path = underPath.cgPath
    }
    customButton.backgroundColor = style.keyBackgroundColor ?? style.backgroundColor
    customButton.layer.cornerRadius = style.cornerRadius
    customButton.setImage(
      Self.dashedPlusImage(color: style.foregroundColor ?? .label), for: .normal)
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    setupAppearance()
  }

  func setStyle(_ style: NonStandardKeyboardStyle) {
    self.style = style
    self.symbolsVerticalListView.setStyle(style)
    oldFrame = .zero
    setupAppearance()
  }

  /// 内容是否超出列高可滚动 (恰好 4 格时不可滚, 点选意图无歧义)。
  var isContentScrollable: Bool {
    symbolsVerticalListView.contentSize.height > symbolsVerticalListView.bounds.height + 0.5
  }

  /// 选完拼音后把列表滚回顶部: 下一个音节的列表从头看, 不用用户自己滑回去。
  /// 立即复位 (不动画): 列表重建后立刻在顶部, 快速连续点选也不会停在半路。
  /// 先 layoutIfNeeded() 保证新内容尺寸已算好, 再置 contentOffset。
  /// 边栏不做高亮 (用户纠正: 从没要过): 永不程序
  /// 选中首项, 只清掉可能残留的选中态。参数保留
  /// 兼容调用点, 恒按不高亮处理。
  func setCurrentItemHighlighted(_ highlighted: Bool) {
    symbolsVerticalListView.indexPathsForSelectedItems?
      .forEach {
        symbolsVerticalListView.deselectItem(
          at: $0, animated: false)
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

/// 布局闭包与外层模式共享的盒子: sectionProvider 在
/// init 里建, 读不到 self, 靠盒子传当前形态。
final class SymbolColumnModeBox {
  var showsCustomCell = true
}

private class SymbolsVerticalListView: UICollectionView {
  typealias InitDataBuilder = (UICollectionViewDiffableDataSource<Int, String>) -> Void

  // MARK: - Properties

  private var style: NonStandardKeyboardStyle
  private let keyboardContext: KeyboardContext
  private let actionHandler: KeyboardActionHandler
  private let dataBuilder: InitDataBuilder
  private let modeBox: SymbolColumnModeBox
  private(set) var mode: SymbolsVerticalView.Mode = .symbols

  public var diffalbeDataSource: UICollectionViewDiffableDataSource<Int, String>!

  // MARK: - Initialization

  init(style: NonStandardKeyboardStyle, keyboardContext: KeyboardContext, actionHandler: KeyboardActionHandler, dataBuilder: @escaping InitDataBuilder, modeBox: SymbolColumnModeBox) {
    self.modeBox = modeBox
    self.style = style
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    // 恰好 4 格填满列高 (build-112 反馈: 旧 list 布局按内容
    // 高排, 一屏挤 5 个符号含「…」, 每格太矮): 每格高恒为
    // 列高 1/4, 与三行按键区等分对齐; 超出 4 个的符号/拼音
    // 音节纵向滚动看, 格高不随个数变化。分隔线由 cell 自绘
    // 发丝线 (见 SymbolCell.showsSeparator), 不再用 list 配置。
    let layout = UICollectionViewCompositionalLayout(sectionProvider: { [modeBox] _, _ in
      // 符号态列表只占上 3/4 (底 1/4 是自定义格), 格高
      // 仍是列高 1/4 = 列表高 1/3; 拼音态整列 1/4。
      // 内容高 = 符号数×格高, ≤3 个恰好填满不可滚,
      // >3 个滚到底末符号贴自定义格上沿, 无空白。
      let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
        widthDimension: .fractionalWidth(1),
        heightDimension: .fractionalHeight(modeBox.showsCustomCell ? 1.0 / 3.0 : 0.25)))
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
    // 符号态格间间隔要露出画布, 不能裁成整块圆角白底;
    // 拼音态整列素面才裁圆角。applyMode 里切换。
    self.clipsToBounds = false
  }

  func applyMode(_ newMode: SymbolsVerticalView.Mode) {
    mode = newMode
    clipsToBounds = newMode == .pinyin
    backgroundColor = newMode == .pinyin ? style.backgroundColor : .clear
    layer.borderWidth = newMode == .pinyin && style.borderColor != nil ? 1 : 0
    collectionViewLayout.invalidateLayout()
    // 格面形态 (白键/素面) 在 cell 配置里按 mode 分,
    // 已显示的格子要重配。
    diffalbeDataSource.apply(diffalbeDataSource.snapshot(), animatingDifferences: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setupAppearance() {
    self.backgroundColor = mode == .pinyin ? style.backgroundColor : .clear
    if let color = style.borderColor {
      self.layer.borderColor = color.cgColor
      self.layer.borderWidth = mode == .pinyin ? 1 : 0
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
      if mode == .symbols {
        // 独立白键格: 纵向内缩 3.5 形成 7pt 间隔, 字号
        // 与键面符号同档 20 (旧 15 在整块底上显小)。
        cell.updateWithSymbol(
          item, style: style, showsKeyBackground: true,
          fontSize: 20,
          keyFaceInsets: UIEdgeInsets(top: 3.5, left: 0, bottom: 3.5, right: 0))
      } else {
        let count = diffalbeDataSource.snapshot().numberOfItems
        let showsSeparator = indexPath.item % 4 != 3 && indexPath.item != count - 1
        cell.updateWithSymbol(item, style: style, showsSeparator: showsSeparator)
      }
    }
  }

  func makeDataSource() -> UICollectionViewDiffableDataSource<Int, String> {
    let cellRegistration = symbolCellRegistration()
    return UICollectionViewDiffableDataSource(collectionView: self) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: item)
    }
  }
}
