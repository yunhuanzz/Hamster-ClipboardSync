//
//  KeyboardToolbarMenuPanelView.swift
//
//  键盘内工具菜单 (build-109 反馈 PART C 大改):
//  一整块液态玻璃卡 (QiziGlass.makeCardBackground, 内缩 10pt、
//  圆角 26 与键盘顶角同语言; 格子圆角 = 外圆角 - 间距的同心
//  规则, beui.dev radius 原则) + 每页 4 列 × 2 行共 8 格
//  (build-118 反馈: 格子加大, 超出横滑分页 + 页点指示):
//  图标在圆里 + 标题 + 圆右上角状态徽标 (档位名/开关); 已启用墨盘 + 反白图标, 关/动作灰圆墨图标。
//  动作格点按执行并关菜单; 开关/档位格点按原地生效不关菜单
//  (状态即时刷新 + haptic tick, kobra「每次点按有回执」)。
//  入场: 玻璃卡淡入上浮 + 格子 stagger (transitions.dev:
//  打开 250ms / 关闭 150ms 不对称, stagger 封顶)。
//  由 KeyboardToolbarView 以覆盖层方式展示 (工具栏下方, 按键
//  区被调用方隐藏, 玻璃采样的是键盘画布)。
//

import HamsterKit
import HamsterUIKit
import UIKit

/// 工具菜单格子。subtitle 为状态徽标文字 (圆右上角小药丸,
/// 如档位「适中/轻」或开关「开/关」, nil 时无徽标);
/// isOn 为 true 时圆底走墨盘 + 反白图标 (已启用),
/// 关/动作格走灰圆 + 墨图标, 不再黑圆反白。
struct QiziToolTile {
  let id: String
  let title: String
  let icon: String
  var subtitle: String?
  var isOn: Bool?
}

/// 菜单内档位调节 (键盘高度/候选字号/震动反馈): 点格子不
/// 再循环切换, 而是在同一张玻璃卡里打开档位条, 具名档位
/// 直接点选/横拖, 每一档即时生效 (回调 onAdjustmentChange)。
struct QiziToolAdjustment {
  let title: String
  let stops: [String]
  var selectedIndex: Int
}

class KeyboardToolbarMenuPanelView: NibLessView, UIScrollViewDelegate {
  /// 点格子回调 (格子 id)。关不关菜单由调用方决定
  /// (动作格关, 开关/档位格不关)。
  var onSelect: ((String) -> Void)?
  var onClose: (() -> Void)?
  /// 档位变化回调 (新档位下标), 调用方即时应用 + 持久化。
  var onAdjustmentChange: ((Int) -> Void)?

  private var tiles: [QiziToolTile] = []
  private var tileButtons: [MenuTileButton] = []
  private var adjustment: QiziToolAdjustment?

  private let cardView = UIView()

  private lazy var collapseButton: UIButton = {
    let button = UIButton(type: .system)
    button.setImage(QiziIcons.image(QiziIcons.collapseUp, size: 18), for: .normal)
    button.tintColor = QiziIcons.ink2
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
    return button
  }()

  private lazy var titleLabel: UILabel = {
    let label = UILabel()
    label.text = "工具"
    label.font = .systemFont(ofSize: 15, weight: .semibold)
    label.textColor = QiziIcons.ink
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 网格区容器: 横滑分页 scrollView, 与档位调节层同区
  /// 切换 (动画/隐藏都作用在容器上)。页点在标题行右侧,
  /// 不占网格纵向空间 (键盘区只有四行键高, 纵向最紧)。
  private let gridContainer = UIView()

  private lazy var pageScrollView: UIScrollView = {
    let scrollView = UIScrollView()
    scrollView.isPagingEnabled = true
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.showsVerticalScrollIndicator = false
    // 点按高亮不等滚动判定 (delays 关), 横滑时取消格子触摸
    // (canCancel 开): 点按即时回执与横滑翻页互不打架。
    scrollView.delaysContentTouches = false
    scrollView.canCancelContentTouches = true
    scrollView.delegate = self
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    return scrollView
  }()

  private lazy var pageControl: UIPageControl = {
    let control = UIPageControl()
    control.currentPageIndicatorTintColor = QiziIcons.ink
    control.pageIndicatorTintColor = UIColor { trait in
      QiziTheme.ink3(dark: trait.userInterfaceStyle == .dark)
        .withAlphaComponent(0.35)
    }
    control.hidesForSinglePage = true
    control.translatesAutoresizingMaskIntoConstraints = false
    control.addTarget(
      self, action: #selector(pageControlChanged), for: .valueChanged)
    return control
  }()

  /// 档位调节层: 当前档位大字 + 具名档位条, 与网格同区切换。
  private lazy var adjustmentValueLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 22, weight: .semibold)
    label.textColor = QiziIcons.ink
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var stopSlider: QiziStopSlider = {
    let slider = QiziStopSlider()
    slider.translatesAutoresizingMaskIntoConstraints = false
    slider.onChange = { [weak self] index in
      guard let self, var adjustment = self.adjustment,
            adjustment.selectedIndex != index else { return }
      adjustment.selectedIndex = index
      self.adjustment = adjustment
      self.adjustmentValueLabel.text = adjustment.stops[index]
      self.onAdjustmentChange?(index)
    }
    return slider
  }()

  private lazy var adjustmentView: UIView = {
    let view = UIView()
    view.isHidden = true
    view.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(adjustmentValueLabel)
    view.addSubview(stopSlider)
    NSLayoutConstraint.activate([
      adjustmentValueLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      adjustmentValueLabel.bottomAnchor.constraint(
        equalTo: stopSlider.topAnchor, constant: -18),
      stopSlider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      stopSlider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      stopSlider.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 16),
      stopSlider.heightAnchor.constraint(equalToConstant: 46),
    ])
    return view
  }()

  /// 每页 4 列 × 2 行 = 8 格, 超出横滑翻页 (现 10 格 = 8+2)。
  private static let columns = 4
  private static let rowsPerPage = 2
  private static var tilesPerPage: Int { columns * rowsPerPage }

  init() {
    super.init(frame: .zero)
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
  }

  override func constructViewHierarchy() {
    cardView.translatesAutoresizingMaskIntoConstraints = false
    cardView.layer.cornerRadius = 26
    cardView.layer.cornerCurve = .continuous
    cardView.layer.shadowColor = UIColor.black.cgColor
    cardView.layer.shadowOpacity = 0.12
    cardView.layer.shadowRadius = 16
    cardView.layer.shadowOffset = CGSize(width: 0, height: 6)
    addSubview(cardView)
    QiziGlass.installCardBackground(in: cardView, cornerRadius: 26)

    cardView.addSubview(collapseButton)
    cardView.addSubview(titleLabel)
    gridContainer.translatesAutoresizingMaskIntoConstraints = false
    gridContainer.addSubview(pageScrollView)
    cardView.addSubview(gridContainer)
    cardView.addSubview(pageControl)
    cardView.addSubview(adjustmentView)
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      cardView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      cardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      cardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      cardView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),

      collapseButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 4),
      collapseButton.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 10),
      collapseButton.widthAnchor.constraint(equalToConstant: 32),
      collapseButton.heightAnchor.constraint(equalToConstant: 24),

      titleLabel.centerYAnchor.constraint(equalTo: collapseButton.centerYAnchor),
      titleLabel.leadingAnchor.constraint(equalTo: collapseButton.trailingAnchor, constant: 2),

      gridContainer.topAnchor.constraint(
        equalTo: collapseButton.bottomAnchor, constant: 2),
      gridContainer.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
      gridContainer.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
      gridContainer.bottomAnchor.constraint(
        equalTo: cardView.bottomAnchor, constant: -8),

      // 分页区贴卡全宽 (页内再内缩 12), 翻页滑动不露邻页格子边。
      pageScrollView.topAnchor.constraint(equalTo: gridContainer.topAnchor),
      pageScrollView.leadingAnchor.constraint(equalTo: gridContainer.leadingAnchor),
      pageScrollView.trailingAnchor.constraint(equalTo: gridContainer.trailingAnchor),
      pageScrollView.bottomAnchor.constraint(equalTo: gridContainer.bottomAnchor),

      pageControl.centerYAnchor.constraint(equalTo: collapseButton.centerYAnchor),
      pageControl.trailingAnchor.constraint(
        equalTo: cardView.trailingAnchor, constant: -14),
      pageControl.heightAnchor.constraint(equalToConstant: 16),

      adjustmentView.topAnchor.constraint(equalTo: gridContainer.topAnchor),
      adjustmentView.leadingAnchor.constraint(
        equalTo: cardView.leadingAnchor, constant: 20),
      adjustmentView.trailingAnchor.constraint(
        equalTo: cardView.trailingAnchor, constant: -20),
      adjustmentView.bottomAnchor.constraint(equalTo: gridContainer.bottomAnchor),
    ])
  }

  override func setupAppearance() {
    // 面板透明: 玻璃卡采样下层画布; 卡外露出键盘根底色。
    backgroundColor = .clear
  }

  /// 刷新格子并播放入场 stagger (只 stagger 第一页, 翻到
  /// 第二页时格子已就位, 不在滑动途中半透明)。
  func reload(with tiles: [QiziToolTile]) {
    self.tiles = tiles
    pageScrollView.subviews.forEach { $0.removeFromSuperview() }
    tileButtons = []
    let pages = stride(from: 0, to: tiles.count, by: Self.tilesPerPage).map {
      Array(tiles[$0..<min($0 + Self.tilesPerPage, tiles.count)])
    }
    var previousPage: UIView?
    for pageTiles in pages {
      let page = makePage(with: pageTiles)
      pageScrollView.addSubview(page)
      NSLayoutConstraint.activate([
        page.topAnchor.constraint(
          equalTo: pageScrollView.contentLayoutGuide.topAnchor),
        page.bottomAnchor.constraint(
          equalTo: pageScrollView.contentLayoutGuide.bottomAnchor),
        page.widthAnchor.constraint(
          equalTo: pageScrollView.frameLayoutGuide.widthAnchor),
        page.heightAnchor.constraint(
          equalTo: pageScrollView.frameLayoutGuide.heightAnchor),
      ])
      if let previousPage {
        page.leadingAnchor.constraint(
          equalTo: previousPage.trailingAnchor).isActive = true
      } else {
        page.leadingAnchor.constraint(
          equalTo: pageScrollView.contentLayoutGuide.leadingAnchor).isActive = true
      }
      previousPage = page
    }
    if let previousPage {
      previousPage.trailingAnchor.constraint(
        equalTo: pageScrollView.contentLayoutGuide.trailingAnchor).isActive = true
    }
    pageControl.numberOfPages = pages.count
    pageControl.currentPage = 0
    pageScrollView.setContentOffset(.zero, animated: false)
    QiziMotion.staggerIn(Array(tileButtons.prefix(Self.tilesPerPage)))
  }

  /// 原地刷新单个格子的状态 (开关/档位点按后, 不重建网格)。
  func updateTile(_ tile: QiziToolTile) {
    guard let index = tiles.firstIndex(where: { $0.id == tile.id }),
          index < tileButtons.count else { return }
    tiles[index] = tile
    tileButtons[index].configure(with: tile, animated: true)
  }

  /// 一页 = 2 行 × 4 列, 行高均分分页区; 不足一页补等宽
  /// 空位, 格子不被拉宽 (第二页 2 格仍与第一页同宽)。
  private func makePage(with tiles: [QiziToolTile]) -> UIView {
    let page = UIView()
    page.translatesAutoresizingMaskIntoConstraints = false
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 8
    stack.distribution = .fillEqually
    stack.translatesAutoresizingMaskIntoConstraints = false
    page.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: page.topAnchor),
      stack.bottomAnchor.constraint(equalTo: page.bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -12),
    ])
    var rowTiles: [QiziToolTile] = []
    for tile in tiles {
      rowTiles.append(tile)
      if rowTiles.count == Self.columns {
        stack.addArrangedSubview(makeRow(with: rowTiles))
        rowTiles = []
      }
    }
    if !rowTiles.isEmpty {
      stack.addArrangedSubview(makeRow(with: rowTiles))
    }
    while stack.arrangedSubviews.count < Self.rowsPerPage {
      let spacer = UIView()
      spacer.translatesAutoresizingMaskIntoConstraints = false
      stack.addArrangedSubview(spacer)
    }
    return page
  }

  private func makeRow(with tiles: [QiziToolTile]) -> UIStackView {
    let row = UIStackView()
    row.axis = .horizontal
    row.distribution = .fillEqually
    row.spacing = 8
    for tile in tiles {
      let button = MenuTileButton()
      button.tileID = tile.id
      button.configure(with: tile, animated: false)
      button.addTarget(self, action: #selector(tileTapped(_:)), for: .touchUpInside)
      tileButtons.append(button)
      row.addArrangedSubview(button)
    }
    while row.arrangedSubviews.count < Self.columns {
      let spacer = UIView()
      spacer.translatesAutoresizingMaskIntoConstraints = false
      row.addArrangedSubview(spacer)
    }
    return row
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    let width = scrollView.bounds.width
    guard width > 0, pageControl.numberOfPages > 0 else { return }
    let page = Int((scrollView.contentOffset.x / width).rounded())
    pageControl.currentPage = min(
      max(0, page), pageControl.numberOfPages - 1)
  }

  @objc private func pageControlChanged() {
    let width = pageScrollView.bounds.width
    guard width > 0 else { return }
    pageScrollView.setContentOffset(
      CGPoint(x: width * CGFloat(pageControl.currentPage), y: 0),
      animated: !QiziMotion.reduceMotion)
  }

  @objc private func tileTapped(_ sender: MenuTileButton) {
    onSelect?(sender.tileID)
  }

  /// 打开档位调节层: 标题换成调节项, 左上按钮变返回,
  /// 网格左移淡出、档位条右入 (减弱动态时只淡入淡出)。
  func showAdjustment(_ adjustment: QiziToolAdjustment) {
    self.adjustment = adjustment
    titleLabel.text = adjustment.title
    collapseButton.setImage(
      QiziIcons.image(QiziIcons.back, size: 18), for: .normal)
    adjustmentValueLabel.text = adjustment.stops[adjustment.selectedIndex]
    stopSlider.configure(
      stops: adjustment.stops, selectedIndex: adjustment.selectedIndex)
    adjustmentView.isHidden = false
    pageControl.isUserInteractionEnabled = false
    if QiziMotion.reduceMotion {
      adjustmentView.alpha = 0
      UIView.animate(withDuration: QiziMotion.closeDuration) {
        self.adjustmentView.alpha = 1
        self.gridContainer.alpha = 0
        self.pageControl.alpha = 0
      } completion: { _ in self.gridContainer.isHidden = true }
    } else {
      adjustmentView.alpha = 0
      adjustmentView.transform = CGAffineTransform(translationX: 24, y: 0)
      UIView.animate(
        withDuration: 0.22, delay: 0,
        usingSpringWithDamping: 0.9, initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.adjustmentView.alpha = 1
        self.adjustmentView.transform = .identity
        self.gridContainer.alpha = 0
        self.pageControl.alpha = 0
        self.gridContainer.transform = CGAffineTransform(translationX: -24, y: 0)
      } completion: { _ in
        self.gridContainer.isHidden = true
        self.gridContainer.transform = .identity
      }
    }
  }

  /// 返回格子网格 (档位已即时生效, 格子徽标由调用方刷新)。
  func hideAdjustment() {
    adjustment = nil
    titleLabel.text = "工具"
    collapseButton.setImage(
      QiziIcons.image(QiziIcons.collapseUp, size: 18), for: .normal)
    gridContainer.isHidden = false
    pageControl.isUserInteractionEnabled = true
    if QiziMotion.reduceMotion {
      gridContainer.alpha = 0
      UIView.animate(withDuration: QiziMotion.closeDuration) {
        self.gridContainer.alpha = 1
        self.pageControl.alpha = 1
        self.adjustmentView.alpha = 0
      } completion: { _ in self.adjustmentView.isHidden = true }
    } else {
      gridContainer.alpha = 0
      gridContainer.transform = CGAffineTransform(translationX: -24, y: 0)
      UIView.animate(
        withDuration: 0.22, delay: 0,
        usingSpringWithDamping: 0.9, initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.gridContainer.alpha = 1
        self.gridContainer.transform = .identity
        self.pageControl.alpha = 1
        self.adjustmentView.alpha = 0
        self.adjustmentView.transform = CGAffineTransform(translationX: 24, y: 0)
      } completion: { _ in
        self.adjustmentView.isHidden = true
        self.adjustmentView.transform = .identity
        self.adjustmentView.alpha = 1
      }
    }
  }

  @objc private func closeTapped() {
    // 调节层里左上是返回网格, 不是关菜单。
    if adjustment != nil {
      hideAdjustment()
    } else {
      onClose?()
    }
  }
}

/// 具名档位条: 一条胶囊轨道等分档位, 选中档墨 pill
/// + 反白字 (与格子已启用态同一语言), 其余次墨字; 点选与横拖都按 x 落到最近档,
/// 跨档即回调 (拖动中实时生效, 不等松手)。档位名直接写在
/// 轨道里, 不用记数字 (与偏好设置页同名同序)。
private class QiziStopSlider: UIControl {
  var onChange: ((Int) -> Void)?

  private var stops: [String] = []
  private var selectedIndex = 0
  private let pillView = UIView()
  private var labels: [UILabel] = []

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = QiziIcons.capsuleBackground
    layer.cornerCurve = .continuous
    pillView.backgroundColor = QiziIcons.selectedTintBackground
    pillView.layer.cornerCurve = .continuous
    pillView.isUserInteractionEnabled = false
    addSubview(pillView)
    accessibilityTraits = .adjustable
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(stops: [String], selectedIndex: Int) {
    self.stops = stops
    self.selectedIndex = min(max(0, selectedIndex), max(0, stops.count - 1))
    labels.forEach { $0.removeFromSuperview() }
    labels = stops.map { stop in
      let label = UILabel()
      label.text = stop
      label.font = .systemFont(ofSize: 14, weight: .medium)
      label.textAlignment = .center
      label.isUserInteractionEnabled = false
      addSubview(label)
      return label
    }
    setNeedsLayout()
    updateAccessibility()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layer.cornerRadius = bounds.height / 2
    guard !stops.isEmpty else { return }
    let segmentWidth = bounds.width / CGFloat(stops.count)
    // pill 内缩 3pt, 圆角同心 (轨道半径 - 内缩)。
    pillView.frame = CGRect(
      x: CGFloat(selectedIndex) * segmentWidth + 3, y: 3,
      width: segmentWidth - 6, height: bounds.height - 6)
    pillView.layer.cornerRadius = pillView.bounds.height / 2
    for (index, label) in labels.enumerated() {
      label.frame = CGRect(
        x: CGFloat(index) * segmentWidth, y: 0,
        width: segmentWidth, height: bounds.height)
      label.textColor = index == selectedIndex
        ? QiziIcons.selectedTintIcon : QiziIcons.ink2
    }
  }

  private func select(atX x: CGFloat) {
    guard !stops.isEmpty, bounds.width > 0 else { return }
    let index = min(stops.count - 1, max(
      0, Int(x / bounds.width * CGFloat(stops.count))))
    guard index != selectedIndex else { return }
    selectedIndex = index
    if QiziMotion.reduceMotion {
      setNeedsLayout()
      layoutIfNeeded()
    } else {
      UIView.animate(
        withDuration: 0.2, delay: 0,
        usingSpringWithDamping: 0.85, initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.setNeedsLayout()
        self.layoutIfNeeded()
      }
    }
    updateAccessibility()
    onChange?(index)
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    if let touch = touches.first { select(atX: touch.location(in: self).x) }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesMoved(touches, with: event)
    if let touch = touches.first { select(atX: touch.location(in: self).x) }
  }

  override func accessibilityIncrement() {
    select(atX: bounds.width * (CGFloat(selectedIndex + 1) + 0.5)
      / CGFloat(max(1, stops.count)))
  }

  override func accessibilityDecrement() {
    select(atX: bounds.width * (CGFloat(selectedIndex - 1) + 0.5)
      / CGFloat(max(1, stops.count)))
  }

  private func updateAccessibility() {
    accessibilityValue = stops.indices.contains(selectedIndex)
      ? stops[selectedIndex] : nil
  }
}

/// 菜单格子: 圆图标 + 标题 + 圆右上角状态徽标药丸
/// (4 列大格: 圆直径上限 48、图标 tileIconSize; 键盘高度
/// 调低时圆按行高收缩, 标题不被挤出格子)。
/// 已启用: 墨盘 + 反白图标 (参考竞品工具菜单,
/// 色相压冷合冷灰主题); 关/动作: 灰圆 + 墨图标。
/// 徽标: 白底墨字小药丸写档位/开关状态 (「关」用次墨字,
/// 免得误读成已启用), 状态不只靠圆底颜色。
/// 按压 spring 缩放 (beui)。
private class MenuTileButton: UIControl {
  var tileID: String = ""
  private var currentTile: QiziToolTile?
  private var pressBubble: UIView?

  private let circleView = UIView()
  private let iconImageView = UIImageView()
  private var circleSizeConstraint: NSLayoutConstraint?
  private var iconSizeConstraint: NSLayoutConstraint?
  private let titleLabel = UILabel()
  /// 状态徽标药丸 (圆右上角): 底色 + 档位/开关文字。
  private let badgeView = UIView()
  private let badgeLabel = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    circleView.translatesAutoresizingMaskIntoConstraints = false
    circleView.layer.cornerCurve = .continuous
    circleView.isUserInteractionEnabled = false
    addSubview(circleView)

    iconImageView.translatesAutoresizingMaskIntoConstraints = false
    iconImageView.contentMode = .scaleAspectFit
    iconImageView.isUserInteractionEnabled = false
    circleView.addSubview(iconImageView)

    titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
    titleLabel.textColor = QiziIcons.ink
    titleLabel.textAlignment = .center
    titleLabel.adjustsFontSizeToFitWidth = true
    titleLabel.minimumScaleFactor = 0.8
    titleLabel.isUserInteractionEnabled = false
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(titleLabel)

    badgeView.backgroundColor = QiziIcons.selectedTintBadgeBackground
    badgeView.layer.cornerRadius = 9
    badgeView.layer.cornerCurve = .continuous
    badgeView.isUserInteractionEnabled = false
    badgeView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(badgeView)
    badgeLabel.font = .systemFont(ofSize: 11, weight: .medium)
    badgeLabel.textColor = QiziIcons.selectedTintBadgeText
    badgeLabel.textAlignment = .center
    badgeLabel.isUserInteractionEnabled = false
    badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
    badgeLabel.translatesAutoresizingMaskIntoConstraints = false
    badgeView.addSubview(badgeLabel)

    let circleSize = circleView.widthAnchor.constraint(
      equalToConstant: Self.maxCircleDiameter)
    let iconSize = iconImageView.widthAnchor.constraint(
      equalToConstant: QiziIcons.tileIconSize)
    circleSizeConstraint = circleSize
    iconSizeConstraint = iconSize
    NSLayoutConstraint.activate([
      circleView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 2),
      circleView.centerXAnchor.constraint(equalTo: centerXAnchor),
      circleSize,
      circleView.heightAnchor.constraint(equalTo: circleView.widthAnchor),

      iconImageView.centerXAnchor.constraint(equalTo: circleView.centerXAnchor),
      iconImageView.centerYAnchor.constraint(equalTo: circleView.centerYAnchor),
      iconSize,
      iconImageView.heightAnchor.constraint(equalTo: iconImageView.widthAnchor),

      titleLabel.topAnchor.constraint(equalTo: circleView.bottomAnchor, constant: 5),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
      titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
      titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -2),

      // 徽标压在圆右上角外侧 (参考图同位): 药丸宽随文字
      // (两侧各 6pt 内边距), 高 18pt; 不裁切, 格子间 8pt
      // 间距足够容纳探出的 4pt。
      badgeView.topAnchor.constraint(equalTo: circleView.topAnchor, constant: -4),
      badgeView.trailingAnchor.constraint(equalTo: circleView.trailingAnchor, constant: 4),
      badgeView.heightAnchor.constraint(equalToConstant: 18),
      badgeLabel.topAnchor.constraint(equalTo: badgeView.topAnchor),
      badgeLabel.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor),
      badgeLabel.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 6),
      badgeLabel.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -6),
    ])
    circleView.layer.cornerRadius = Self.maxCircleDiameter / 2
    // 内容组纵向居中: 圆心上移标题块一半 (约 10pt, 状态
    // 已移进徽标不再占副标题行); 行高不足时 top>=/bottom<=
    // 两条硬约束优先, 居中让位。
    let centering = circleView.centerYAnchor.constraint(
      equalTo: centerYAnchor, constant: -10)
    centering.priority = UILayoutPriority(900)
    centering.isActive = true
  }

  /// 圆直径上限 (4 列大格); 行高不足时按行高收缩:
  /// 预留标题+间距约 30pt, 下限 32 不至于太小。
  /// 标准高度 (行高 56×4) 下行约 82pt, 圆到上限 48pt。
  private static let maxCircleDiameter: CGFloat = 48

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.height > 0 else { return }
    let diameter = min(
      Self.maxCircleDiameter, max(32, bounds.height - 30))
    guard let circleSizeConstraint,
          abs(circleSizeConstraint.constant - diameter) > 0.5 else { return }
    circleSizeConstraint.constant = diameter
    // 图标与圆同比例 (上限时正好 tileIconSize), 不贴圆边。
    iconSizeConstraint?.constant =
      QiziIcons.tileIconSize * diameter / Self.maxCircleDiameter
    circleView.layer.cornerRadius = diameter / 2
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(with tile: QiziToolTile, animated: Bool) {
    currentTile = tile
    titleLabel.text = tile.title
    badgeLabel.text = tile.subtitle
    badgeView.isHidden = tile.subtitle == nil
    // 「关」徽标用次墨字: 墨字徽标只表示已启用/当前档位。
    badgeLabel.textColor = tile.subtitle == "关"
      ? QiziIcons.ink3 : QiziIcons.selectedTintBadgeText
    iconImageView.image = QiziIcons.image(tile.icon, size: QiziIcons.tileIconSize)
    let apply = {
      if tile.isOn == true {
        self.circleView.backgroundColor = QiziIcons.selectedTintBackground
        self.iconImageView.tintColor = QiziIcons.selectedTintIcon
      } else {
        self.circleView.backgroundColor = QiziIcons.capsuleBackground
        self.iconImageView.tintColor = QiziIcons.ink
      }
    }
    if animated && !QiziMotion.reduceMotion {
      // 状态切换: 圆底颜色交叉淡化 + 图标小幅 pop (beui content
      // swap: 旧状态先退、新状态再进, 这里压缩成一次 pop)。
      UIView.transition(with: circleView, duration: 0.18,
                        options: [.transitionCrossDissolve]) { apply() }
      iconImageView.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
      UIView.animate(
        withDuration: 0.28, delay: 0,
        usingSpringWithDamping: 0.55, initialSpringVelocity: 0.6,
        options: [.allowUserInteraction]
      ) {
        self.iconImageView.transform = .identity
      }
    } else {
      apply()
    }
    accessibilityLabel = tile.subtitle.map { "\(tile.title)，\($0)" } ?? tile.title
  }

  /// 按压气泡 (用户 2026-12-21: 工具菜单工具加气泡, 与按键
  /// 气泡同语言): 按住时在圆上方浮出玻璃胶囊 (图标+工具名
  /// +档位), 松手消失。挂到键盘根视图上 (格子在横滑
  /// scrollView 里, 挂格子内会被裁), 位置按圆心换算并
  /// 钳制在根视图内。
  private func showPressBubble() {
    guard pressBubble == nil, let tile = currentTile else { return }
    var root: UIView = self
    while let parent = root.superview { root = parent }
    let bubble = UIView()
    bubble.isUserInteractionEnabled = false
    bubble.layer.cornerRadius = 16
    bubble.layer.cornerCurve = .continuous
    bubble.layer.shadowColor = UIColor.black.cgColor
    bubble.layer.shadowOpacity = 0.18
    bubble.layer.shadowRadius = 10
    bubble.layer.shadowOffset = CGSize(width: 0, height: 4)
    QiziGlass.installCardBackground(in: bubble, cornerRadius: 16)
    let icon = UIImageView(image: QiziIcons.image(tile.icon, size: 22))
    icon.tintColor = QiziIcons.ink
    icon.contentMode = .scaleAspectFit
    let label = UILabel()
    label.text = tile.subtitle.map { "\(tile.title) · \($0)" } ?? tile.title
    label.font = .systemFont(ofSize: 14, weight: .semibold)
    label.textColor = QiziIcons.ink
    let stack = UIStackView(arrangedSubviews: [icon, label])
    stack.axis = .horizontal
    stack.spacing = 6
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    bubble.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9),
      stack.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -9),
      stack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -14),
      icon.widthAnchor.constraint(equalToConstant: 22),
      icon.heightAnchor.constraint(equalToConstant: 22),
    ])
    root.addSubview(bubble)
    bubble.translatesAutoresizingMaskIntoConstraints = false
    let circleCenter = circleView.convert(
      CGPoint(x: circleView.bounds.midX, y: circleView.bounds.minY), to: root)
    NSLayoutConstraint.activate([
      bubble.centerXAnchor.constraint(
        equalTo: root.leadingAnchor,
        constant: min(max(circleCenter.x, 70), max(70, root.bounds.width - 70))),
      bubble.bottomAnchor.constraint(
        equalTo: root.topAnchor, constant: max(8, circleCenter.y - 10)),
    ])
    pressBubble = bubble
    if QiziMotion.reduceMotion {
      bubble.alpha = 0
      UIView.animate(withDuration: 0.12) { bubble.alpha = 1 }
    } else {
      bubble.alpha = 0
      bubble.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
        .translatedBy(x: 0, y: 6)
      UIView.animate(
        withDuration: 0.22, delay: 0,
        usingSpringWithDamping: 0.7, initialSpringVelocity: 0.6,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        bubble.alpha = 1
        bubble.transform = .identity
      }
    }
  }

  private func hidePressBubble() {
    guard let bubble = pressBubble else { return }
    pressBubble = nil
    UIView.animate(withDuration: 0.12, animations: {
      bubble.alpha = 0
    }, completion: { _ in bubble.removeFromSuperview() })
  }

  override var isHighlighted: Bool {
    didSet {
      guard isHighlighted != oldValue else { return }
      if isHighlighted { showPressBubble() } else { hidePressBubble() }
      // 按压反馈 (beui: 100~160ms, 小幅缩放, 先回应手指)。
      let scale: CGFloat = isHighlighted && !QiziMotion.reduceMotion ? 0.93 : 1
      UIView.animate(
        withDuration: QiziMotion.pressDuration, delay: 0,
        usingSpringWithDamping: 0.7, initialSpringVelocity: 0.5,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.circleView.transform = CGAffineTransform(scaleX: scale, y: scale)
      }
    }
  }
}
