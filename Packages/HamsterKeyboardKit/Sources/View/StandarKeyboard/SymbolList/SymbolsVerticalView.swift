//
//  SymbolsVerticalView.swift
//
//
//  Created by morse on 2023/9/6.
//

import HamsterUIKit
import UIKit

/// 垂直划动符号列表。两种形态共用一列, 都是整列合并
/// 白底长条+格间发丝线 (254 独立气泡格用户否决, 恢复
/// 之前样子):
/// - symbols: 默认符号态, 自定义入口 (虚线圈+ 黑色) 是
///   列表最后一格随滚动, 滑到底才见 (3 个符号时恰为
///   第 4 格可见), 不固定钉底;
/// - pinyin: 中文组字拼音边栏, 不出现自定义格, 不抢
///   音节位 (边栏不高亮的旧口径不变)。
class SymbolsVerticalView: NibLessView {
  enum Mode { case symbols, pinyin }

  private(set) var mode: Mode = .symbols
  /// 末格自定义入口点击 (258 B: 宿主跳设置 App 符号栏页)。
  var onCustomTap: (() -> Void)? {
    didSet { symbolsVerticalListView.onCustomTap = onCustomTap }
  }

  private let modeBox = SymbolColumnModeBox()


  /// 自定义入口图标 (258 B 方案黑/白确认): 19pt 细虚线
  /// 圈+ (旧 30pt/线宽 1.7 太大, 与符号字号约 17pt
  /// 不成比例)。整格仍可点, 只是图标缩小。
  static func dashedPlusImage(color: UIColor) -> UIImage {
    let size = CGSize(width: 19, height: 19)
    return UIGraphicsImageRenderer(size: size).image { ctx in
      let cg = ctx.cgContext
      cg.setStrokeColor(color.cgColor) // 黑色虚线圈 (用户: 不要灰色); 深色下 foreground 为白
      cg.setLineWidth(1.2)
      cg.setLineCap(.round)
      cg.setLineDash(phase: 0, lengths: [2.6, 2.4])
      cg.strokeEllipse(in: CGRect(x: 1.1, y: 1.1, width: 16.8, height: 16.8))
      cg.setLineDash(phase: 0, lengths: [])
      cg.move(to: CGPoint(x: 9.5, y: 6.2)); cg.addLine(to: CGPoint(x: 9.5, y: 12.8))
      cg.move(to: CGPoint(x: 6.2, y: 9.5)); cg.addLine(to: CGPoint(x: 12.8, y: 9.5))
      cg.strokePath()
    }.withRenderingMode(.alwaysOriginal)
  }

  func setMode(_ newMode: Mode) {
    guard mode != newMode else { return }
    mode = newMode
    modeBox.showsCustomCell = newMode == .symbols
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
  var onCustomTap: (() -> Void)?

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
    let layout = UICollectionViewCompositionalLayout(sectionProvider: { [modeBox] _, env in
      // 每格高恒为列高 1/4 (绝对值, 免 group 相对换算):
      // 一格一组纵向排, 内容高=(符号数+自定义格)×格高,
      // 3 符号+自定义恰填满, 多了滚动滑到底见自定义格,
      // 末格为底无空白。拼音态无自定义格。
      // 257: 格高改相对比例绑定容器实际高度。256 用
      // effectiveContentSize 绝对值, 首次布局容器高未定型
      // 时算死错误格高, 符号隔好几格/自定义上方留空,
      // 切模式或滑动才恢复。fractional 随 bounds 走。
      _ = env
      let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
        widthDimension: .fractionalWidth(1),
        heightDimension: .fractionalHeight(1)))
      let group = NSCollectionLayoutGroup.vertical(
        layoutSize: NSCollectionLayoutSize(
          widthDimension: .fractionalWidth(1),
          heightDimension: .fractionalHeight(0.25)),
        subitems: [item])
      let section = NSCollectionLayoutSection(group: group)
      section.contentInsets = .zero
      section.interGroupSpacing = .zero
      if modeBox.showsCustomCell {
        // 自定义格 = section footer 随内容滚动 (不 pin),
        // 永远是列表最后一格。
        let footer = NSCollectionLayoutBoundarySupplementaryItem(
          layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1),
            heightDimension: .fractionalHeight(0.25)),
          elementKind: UICollectionView.elementKindSectionFooter,
          alignment: .bottom)
        section.boundarySupplementaryItems = [footer]
      }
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

    // 圆角与键帽一致 (连续圆角), 裁掉格子底色溢出:
    // 整列合并白底长条, 两态都裁。
    self.layer.cornerRadius = style.cornerRadius
    self.layer.cornerCurve = .continuous
    self.clipsToBounds = true
  }

  private var lastBoundsSize: CGSize = .zero
  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.size != lastBoundsSize {
      lastBoundsSize = bounds.size
      collectionViewLayout.invalidateLayout()
    }
  }

  private var lastBoundsSize: CGSize = .zero
  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.size != lastBoundsSize {
      lastBoundsSize = bounds.size
      collectionViewLayout.invalidateLayout()
    }
  }

  func applyMode(_ newMode: SymbolsVerticalView.Mode) {
    mode = newMode
    backgroundColor = style.backgroundColor
    layer.borderWidth = style.borderColor != nil ? 1 : 0
    collectionViewLayout.invalidateLayout()
    diffalbeDataSource.apply(diffalbeDataSource.snapshot(), animatingDifferences: false)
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
    // 自定义格图标色随 style: 失效布局+重套快照触发
    // supplementary 重配。
    collectionViewLayout.invalidateLayout()
    diffalbeDataSource.apply(diffalbeDataSource.snapshot(), animatingDifferences: false)
  }

  // MARK: - Functional

  func symbolCellRegistration() -> UICollectionView.CellRegistration<SymbolCell, String> {
    UICollectionView.CellRegistration { [unowned self] cell, indexPath, item in
      // 合并长条: 格透明透白底, 格间发丝线。符号态底线
      // 全画 (下方不是符号就是自定义格); 拼音态旧口径:
      // 每屏第 4 格与末格不画, 免贴列底圆角多一条。
      let count = diffalbeDataSource.snapshot().numberOfItems
      let showsSeparator = mode == .symbols
        || (indexPath.item % 4 != 3 && indexPath.item != count - 1)
      cell.updateWithSymbol(item, style: style, showsSeparator: showsSeparator)
    }
  }

  func makeDataSource() -> UICollectionViewDiffableDataSource<Int, String> {
    let cellRegistration = symbolCellRegistration()
    let footerRegistration = UICollectionView.SupplementaryRegistration<CustomSymbolFooterView>(
      elementKind: UICollectionView.elementKindSectionFooter
    ) { [unowned self] view, _, _ in
      view.configure(
        image: SymbolsVerticalView.dashedPlusImage(
          color: style.foregroundColor ?? .label)
      ) { [weak self] in self?.onCustomTap?() }
    }
    let dataSource = UICollectionViewDiffableDataSource<Int, String>(
      collectionView: self
    ) { collectionView, indexPath, item in
      collectionView.dequeueConfiguredReusableCell(
        using: cellRegistration, for: indexPath, item: item)
    }
    dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
      collectionView.dequeueConfiguredReusableSupplementary(
        using: footerRegistration, for: indexPath)
    }
    return dataSource
  }
}

/// 列表最后一格: 虚线圈+ 黑色图标, 整格可点, 无分隔线
/// (上方符号格的发丝线即与它的分界)。
private final class CustomSymbolFooterView: UICollectionReusableView {
  private let button = UIButton(type: .custom)
  private var onTap: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.accessibilityLabel = "自定义符号栏"
    button.addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    addSubview(button)
    NSLayoutConstraint.activate([
      button.topAnchor.constraint(equalTo: topAnchor),
      button.bottomAnchor.constraint(equalTo: bottomAnchor),
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(image: UIImage, onTap: @escaping () -> Void) {
    button.setImage(image, for: .normal)
    self.onTap = onTap
  }
}
