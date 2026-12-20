//
//  PinyinLayoutPickerView.swift
//  Hamster
//
//  「打字与拼音」表头的拼音键盘布局选择器: 两张缩略图卡片
//  (拼音9键 / 拼音26键), 迷你键格全部代码绘制, 不用图片资源。
//  选中态 = 墨色描边 + 右上角墨色对勾徽标; 点选回调由
//  KeyboardSettingsViewController 接到 useKeyboardType
//  (其 setter 会清掉键盘内菜单留下的 UserDefaults 覆盖值)。
//

import UIKit

final class PinyinLayoutPickerView: UIView {
  /// 点选回调: true = 拼音9键, false = 拼音26键。
  var onSelect: ((Bool) -> Void)?

  private let nineGridCard = PinyinLayoutCardView(
    title: "拼音9键",
    rows: [
      ["，", "ABC", "DEF", "GHI"],
      ["。", "JKL", "MNO", "PQRS"],
      ["？", "TUV", "WXYZ", "⌫"],
      ["！", "123", "空格", "发送"],
    ],
    firstColumnNarrow: true)
  private let fullKeyboardCard = PinyinLayoutCardView(
    title: "拼音26键",
    rows: [
      ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
      ["A", "S", "D", "F", "G", "H", "J", "K", "L"],
      ["⇧", "Z", "X", "C", "V", "B", "N", "M", "⌫"],
      ["123", "，", "空格", "。", "发送"],
    ],
    firstColumnNarrow: false)

  override init(frame: CGRect) {
    super.init(frame: frame)

    let titleLabel = UILabel()
    titleLabel.text = "拼音键盘布局"
    titleLabel.font = SettingsAppearance.sectionFont
    titleLabel.textColor = SettingsAppearance.ink3
    titleLabel.translatesAutoresizingMaskIntoConstraints = false

    let cardsStack = UIStackView(arrangedSubviews: [nineGridCard, fullKeyboardCard])
    cardsStack.axis = .horizontal
    cardsStack.distribution = .fillEqually
    cardsStack.spacing = 12
    cardsStack.translatesAutoresizingMaskIntoConstraints = false

    addSubview(titleLabel)
    addSubview(cardsStack)
    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 14),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
      titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -36),

      cardsStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
      cardsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      cardsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      cardsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
    ])

    nineGridCard.onTap = { [weak self] in self?.onSelect?(true) }
    fullKeyboardCard.onTap = { [weak self] in self?.onSelect?(false) }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// 刷新选中态 (进页面/点选后调用; 点选时带弹簧动画)。
  func setSelected(isNineGrid: Bool, animated: Bool = false) {
    nineGridCard.setSelectedLayout(isNineGrid, animated: animated)
    fullKeyboardCard.setSelectedLayout(!isNineGrid, animated: animated)
  }
}

/// 一张布局缩略图卡片: 白卡底 + 迷你键格 + 底部名称。
/// 选中时: 液态玻璃底 (旧系统材质模糊) + 墨色描边 + 对勾徽标,
/// 切换带弹簧动画, 与设置页其它控件同一套动效。
private final class PinyinLayoutCardView: UIView {
  var onTap: (() -> Void)?

  private(set) var isSelectedLayout: Bool = false

  /// 未选中时的实心白卡底。
  private let solidBackgroundView: UIView = {
    let view = UIView()
    view.backgroundColor = SettingsAppearance.cardBackgroundColor
    view.layer.cornerRadius = 20
    view.isUserInteractionEnabled = false
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 选中时的玻璃底 (液态玻璃/材质回退)。
  private let glassBackgroundView: QiziGlassBackgroundView = {
    let view = QiziGlassBackgroundView(cornerRadius: 20, interactive: true)
    view.alpha = 0
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  private let checkBadge: UIImageView = {
    let imageView = UIImageView(
      image: UIImage(systemName: "checkmark.circle.fill"))
    imageView.tintColor = SettingsAppearance.ink
    imageView.backgroundColor = SettingsAppearance.cardBackgroundColor
    imageView.layer.cornerRadius = 11
    imageView.translatesAutoresizingMaskIntoConstraints = false
    return imageView
  }()

  init(title: String, rows: [[String]], firstColumnNarrow: Bool) {
    super.init(frame: .zero)

    backgroundColor = .clear
    layer.cornerRadius = 20
    layer.borderWidth = 1
    layer.borderColor = SettingsAppearance.hairline.cgColor
    isAccessibilityElement = true
    accessibilityLabel = title
    accessibilityTraits = .button

    let rowsStack = UIStackView()
    rowsStack.axis = .vertical
    rowsStack.distribution = .fillEqually
    rowsStack.spacing = 4
    rowsStack.translatesAutoresizingMaskIntoConstraints = false
    for row in rows {
      rowsStack.addArrangedSubview(Self.keyRow(labels: row, firstColumnNarrow: firstColumnNarrow))
    }

    let titleLabel = UILabel()
    titleLabel.text = title
    titleLabel.font = SettingsAppearance.rowTitleFont
    titleLabel.textColor = SettingsAppearance.ink
    titleLabel.textAlignment = .center
    titleLabel.translatesAutoresizingMaskIntoConstraints = false

    addSubview(solidBackgroundView)
    addSubview(glassBackgroundView)
    addSubview(rowsStack)
    addSubview(titleLabel)
    addSubview(checkBadge)
    NSLayoutConstraint.activate([
      solidBackgroundView.topAnchor.constraint(equalTo: topAnchor),
      solidBackgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
      solidBackgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
      solidBackgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),
      glassBackgroundView.topAnchor.constraint(equalTo: topAnchor),
      glassBackgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
      glassBackgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
      glassBackgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),
      rowsStack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
      rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      rowsStack.heightAnchor.constraint(equalToConstant: 92),

      titleLabel.topAnchor.constraint(equalTo: rowsStack.bottomAnchor, constant: 10),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),

      checkBadge.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      checkBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      checkBadge.widthAnchor.constraint(equalToConstant: 22),
      checkBadge.heightAnchor.constraint(equalToConstant: 22),
    ])

    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap)))
    refreshSelectionStyle(animated: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    // 描边是 CGColor, 深浅切换时要按当前 trait 重取动态色。
    refreshSelectionStyle(animated: false)
  }

  @objc private func handleTap() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    QiziMotion.pressBounce(self)
    onTap?()
  }

  func setSelectedLayout(_ selected: Bool, animated: Bool) {
    isSelectedLayout = selected
    refreshSelectionStyle(animated: animated)
  }

  private func refreshSelectionStyle(animated: Bool) {
    layer.borderWidth = isSelectedLayout ? 2 : 1
    layer.borderColor = (isSelectedLayout ? SettingsAppearance.ink : SettingsAppearance.hairline)
      .resolvedColor(with: traitCollection).cgColor
    accessibilityTraits = isSelectedLayout ? [.button, .selected] : .button

    let apply = { [self] in
      // 选中: 玻璃底显现, 实心底退到半透明给玻璃透出画布色;
      // 未选中: 回到实心白卡。
      glassBackgroundView.alpha = isSelectedLayout ? 1 : 0
      solidBackgroundView.alpha = isSelectedLayout ? 0.45 : 1
      checkBadge.alpha = isSelectedLayout ? 1 : 0
      checkBadge.transform = isSelectedLayout
        ? .identity
        : CGAffineTransform(scaleX: 0.4, y: 0.4)
    }
    if animated {
      QiziMotion.spring(duration: 0.42, damping: 0.72, animations: apply)
    } else {
      apply()
    }
  }

  /// 一行迷你键: 冷灰画布色小圆角格 + 居中字母。
  /// 九宫格首列是符号窄列, 宽度约为其它键的 0.55 倍。
  private static func keyRow(labels: [String], firstColumnNarrow: Bool) -> UIStackView {
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.distribution = .fill
    stack.spacing = 4
    var referenceKey: UIView?
    for (index, text) in labels.enumerated() {
      let key = UIView()
      key.backgroundColor = SettingsAppearance.pageBackgroundColor
      key.layer.cornerRadius = 5
      key.translatesAutoresizingMaskIntoConstraints = false

      let label = UILabel()
      label.text = text
      label.font = .systemFont(ofSize: text.count > 2 ? 7 : 8)
      label.textColor = SettingsAppearance.ink2
      label.textAlignment = .center
      label.adjustsFontSizeToFitWidth = true
      label.minimumScaleFactor = 0.6
      label.translatesAutoresizingMaskIntoConstraints = false
      key.addSubview(label)
      NSLayoutConstraint.activate([
        label.centerXAnchor.constraint(equalTo: key.centerXAnchor),
        label.centerYAnchor.constraint(equalTo: key.centerYAnchor),
        label.leadingAnchor.constraint(greaterThanOrEqualTo: key.leadingAnchor, constant: 1),
        key.trailingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 1),
      ])

      stack.addArrangedSubview(key)
      if index == 0 {
        referenceKey = key
      } else if let referenceKey {
        // 首列窄时其余键等宽且约为首列 1/0.55 倍; 否则全行等宽。
        let multiplier: CGFloat = firstColumnNarrow ? 1 / 0.55 : 1
        key.widthAnchor.constraint(equalTo: referenceKey.widthAnchor, multiplier: multiplier).isActive = true
      }
    }
    return stack
  }
}
