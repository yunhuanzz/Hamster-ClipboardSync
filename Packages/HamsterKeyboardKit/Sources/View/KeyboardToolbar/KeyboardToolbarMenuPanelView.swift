//
//  KeyboardToolbarMenuPanelView.swift
//
//  键盘内工具菜单 (build-109 反馈 PART C 大改):
//  一整块液态玻璃卡 (QiziGlass.makeCardBackground, 内缩 10pt、
//  圆角 26 与键盘顶角同语言; 格子圆角 = 外圆角 - 间距的同心
//  规则, beui.dev radius 原则) + 5 列 × 2 行格子:
//  图标在柔色圆里 + 标题 + 状态副标题 (开关开/关、档位名)。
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

/// 工具菜单格子。subtitle 为状态行 (nil 时不占位但保持等高);
/// isOn 非 nil 时圆底走墨色实心 (开) / 柔色 (关)。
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

class KeyboardToolbarMenuPanelView: NibLessView {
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

  private lazy var gridStack: UIStackView = {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 6
    stack.distribution = .fillEqually
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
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

  /// 每行格子数 (10 格 = 5×2, 一屏全显, 不分页)。
  private static let columns = 5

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
    cardView.addSubview(gridStack)
    cardView.addSubview(adjustmentView)
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      cardView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      cardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      cardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      cardView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),

      collapseButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 6),
      collapseButton.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 10),
      collapseButton.widthAnchor.constraint(equalToConstant: 32),
      collapseButton.heightAnchor.constraint(equalToConstant: 28),

      titleLabel.centerYAnchor.constraint(equalTo: collapseButton.centerYAnchor),
      titleLabel.leadingAnchor.constraint(equalTo: collapseButton.trailingAnchor, constant: 2),

      gridStack.topAnchor.constraint(equalTo: collapseButton.bottomAnchor, constant: 4),
      gridStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
      gridStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
      gridStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -12),

      adjustmentView.topAnchor.constraint(equalTo: gridStack.topAnchor),
      adjustmentView.leadingAnchor.constraint(
        equalTo: cardView.leadingAnchor, constant: 20),
      adjustmentView.trailingAnchor.constraint(
        equalTo: cardView.trailingAnchor, constant: -20),
      adjustmentView.bottomAnchor.constraint(equalTo: gridStack.bottomAnchor),
    ])
  }

  override func setupAppearance() {
    // 面板透明: 玻璃卡采样下层画布; 卡外露出键盘根底色。
    backgroundColor = .clear
  }

  /// 刷新格子并播放入场 stagger。
  func reload(with tiles: [QiziToolTile]) {
    self.tiles = tiles
    gridStack.arrangedSubviews.forEach {
      gridStack.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    tileButtons = []
    var rowTiles: [QiziToolTile] = []
    for tile in tiles {
      rowTiles.append(tile)
      if rowTiles.count == Self.columns {
        gridStack.addArrangedSubview(makeRow(with: rowTiles))
        rowTiles = []
      }
    }
    if !rowTiles.isEmpty {
      gridStack.addArrangedSubview(makeRow(with: rowTiles))
    }
    QiziMotion.staggerIn(tileButtons)
  }

  /// 原地刷新单个格子的状态 (开关/档位点按后, 不重建网格)。
  func updateTile(_ tile: QiziToolTile) {
    guard let index = tiles.firstIndex(where: { $0.id == tile.id }),
          index < tileButtons.count else { return }
    tiles[index] = tile
    tileButtons[index].configure(with: tile, animated: true)
  }

  private func makeRow(with tiles: [QiziToolTile]) -> UIStackView {
    let row = UIStackView()
    row.axis = .horizontal
    row.distribution = .fillEqually
    row.spacing = 6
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
    if QiziMotion.reduceMotion {
      adjustmentView.alpha = 0
      UIView.animate(withDuration: QiziMotion.closeDuration) {
        self.adjustmentView.alpha = 1
        self.gridStack.alpha = 0
      } completion: { _ in self.gridStack.isHidden = true }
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
        self.gridStack.alpha = 0
        self.gridStack.transform = CGAffineTransform(translationX: -24, y: 0)
      } completion: { _ in
        self.gridStack.isHidden = true
        self.gridStack.transform = .identity
      }
    }
  }

  /// 返回格子网格 (档位已即时生效, 格子副标题由调用方刷新)。
  func hideAdjustment() {
    adjustment = nil
    titleLabel.text = "工具"
    collapseButton.setImage(
      QiziIcons.image(QiziIcons.collapseUp, size: 18), for: .normal)
    gridStack.isHidden = false
    if QiziMotion.reduceMotion {
      gridStack.alpha = 0
      UIView.animate(withDuration: QiziMotion.closeDuration) {
        self.gridStack.alpha = 1
        self.adjustmentView.alpha = 0
      } completion: { _ in self.adjustmentView.isHidden = true }
    } else {
      gridStack.alpha = 0
      gridStack.transform = CGAffineTransform(translationX: -24, y: 0)
      UIView.animate(
        withDuration: 0.22, delay: 0,
        usingSpringWithDamping: 0.9, initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.gridStack.alpha = 1
        self.gridStack.transform = .identity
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

/// 具名档位条: 一条胶囊轨道等分档位, 选中档墨色实心 pill
/// + 画布色字, 其余次墨字; 点选与横拖都按 x 落到最近档,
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
    pillView.backgroundColor = QiziIcons.ink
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
        ? QiziIcons.canvas : QiziIcons.ink2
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

/// 菜单格子: 柔色圆图标 + 标题 + 状态副标题。
/// 开关开: 圆底墨色实心 + 画布色图标 (与 emoji 选中圆同一语言);
/// 关/动作: 胶囊柔色圆 + 墨色图标。按压 spring 缩放 (beui)。
private class MenuTileButton: UIControl {
  var tileID: String = ""

  private let circleView = UIView()
  private let iconImageView = UIImageView()
  private let titleLabel = UILabel()
  private let subtitleLabel = UILabel()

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

    titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
    titleLabel.textColor = QiziIcons.ink
    titleLabel.textAlignment = .center
    titleLabel.adjustsFontSizeToFitWidth = true
    titleLabel.minimumScaleFactor = 0.8
    titleLabel.isUserInteractionEnabled = false
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(titleLabel)

    subtitleLabel.font = .systemFont(ofSize: 10.5)
    subtitleLabel.textColor = QiziIcons.ink3
    subtitleLabel.textAlignment = .center
    subtitleLabel.isUserInteractionEnabled = false
    subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(subtitleLabel)

    NSLayoutConstraint.activate([
      circleView.topAnchor.constraint(equalTo: topAnchor, constant: 4),
      circleView.centerXAnchor.constraint(equalTo: centerXAnchor),
      circleView.widthAnchor.constraint(equalToConstant: 38),
      circleView.heightAnchor.constraint(equalToConstant: 38),

      iconImageView.centerXAnchor.constraint(equalTo: circleView.centerXAnchor),
      iconImageView.centerYAnchor.constraint(equalTo: circleView.centerYAnchor),
      iconImageView.widthAnchor.constraint(equalToConstant: QiziIcons.tileIconSize),
      iconImageView.heightAnchor.constraint(equalToConstant: QiziIcons.tileIconSize),

      titleLabel.topAnchor.constraint(equalTo: circleView.bottomAnchor, constant: 5),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
      titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),

      subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
      subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
      subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
      subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -2),
    ])
    circleView.layer.cornerRadius = 19
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(with tile: QiziToolTile, animated: Bool) {
    titleLabel.text = tile.title
    subtitleLabel.text = tile.subtitle ?? " "
    iconImageView.image = QiziIcons.image(tile.icon, size: QiziIcons.tileIconSize)
    let apply = {
      if tile.isOn == true {
        self.circleView.backgroundColor = QiziIcons.ink
        self.iconImageView.tintColor = QiziIcons.canvas
        self.subtitleLabel.textColor = QiziIcons.ink
      } else {
        self.circleView.backgroundColor = QiziIcons.capsuleBackground
        self.iconImageView.tintColor = QiziIcons.ink
        self.subtitleLabel.textColor = QiziIcons.ink3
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

  override var isHighlighted: Bool {
    didSet {
      guard isHighlighted != oldValue else { return }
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
