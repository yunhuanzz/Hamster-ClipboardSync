//
//  CandidateLongPressMenuView.swift
//
//  长按候选词弹出的菜单 (build-114 反馈重做):
//  液态玻璃卡 (QiziGlass) + 整句备选整行列表 + 底部紧凑
//  操作胶囊 (忘记记忆 / 置顶 / 取消)。
//  旧版备选行被卡高钳制压缩、文字上下被切 (用户截图):
//  根源是滚动区与行一起被 stack 压缩。 新版行高由多行
//  换行标签的内在高度决定且抗压缩 (required), 卡高不够
//  时只收缩滚动区, 行永不被压扁; 每行整句完整换行显示,
//  左排名号、当前候选高亮 + 「当前」徽标, 点按即替换。
//  打开 250ms / 关闭 150ms (QiziMotion)。
//
//  注意 (热修复 2026-11-24): UIAlertController 在键盘扩展进程
//  里不可用 (创建即抛异常闪退), 菜单必须是键盘内自定义
//  UIView, 绝不能再用 UIAlertController / present。
//

import UIKit

/// 长按候选词的自定义菜单: 遮罩 + 居中玻璃卡。
/// 有整句备选时列表含当前候选 (高亮, 点按只收菜单);
/// 点其它备选先收菜单再替换; 点遮罩或取消收掉。
final class CandidateLongPressMenuView: UIView {
  private let onForget: () -> Void
  private let onTogglePin: () -> Void
  private let alternatives: [(displayIndex: Int, text: String)]
  private let currentIndex: Int?
  private let currentText: String
  private let onSelectAlternative: ((Int) -> Void)?

  private let dimView = UIButton(type: .custom)
  private let cardView = UIView()

  static func show(
    from sourceView: UIView,
    text: String,
    pinned: Bool,
    currentIndex: Int? = nil,
    alternatives: [(displayIndex: Int, text: String)] = [],
    onForget: @escaping () -> Void,
    onTogglePin: @escaping () -> Void,
    onSelectAlternative: ((Int) -> Void)? = nil
  ) {
    var container: UIView = sourceView
    while let superview = container.superview, !(superview is UIWindow) {
      container = superview
    }
    container.subviews.compactMap { $0 as? CandidateLongPressMenuView }.forEach { $0.dismiss() }
    let menu = CandidateLongPressMenuView(
      text: text, pinned: pinned, currentIndex: currentIndex,
      alternatives: alternatives,
      onForget: onForget, onTogglePin: onTogglePin,
      onSelectAlternative: onSelectAlternative)
    menu.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(menu)
    NSLayoutConstraint.activate([
      menu.topAnchor.constraint(equalTo: container.topAnchor),
      menu.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      menu.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      menu.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    menu.animateIn()
  }

  init(text: String, pinned: Bool, currentIndex: Int?, alternatives: [(displayIndex: Int, text: String)], onForget: @escaping () -> Void, onTogglePin: @escaping () -> Void, onSelectAlternative: ((Int) -> Void)?) {
    self.onForget = onForget
    self.onTogglePin = onTogglePin
    self.alternatives = alternatives
    self.currentIndex = currentIndex
    self.currentText = text
    self.onSelectAlternative = onSelectAlternative
    super.init(frame: .zero)
    setup(pinned: pinned)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setup(pinned: Bool) {
    backgroundColor = .clear

    dimView.backgroundColor = UIColor.black.withAlphaComponent(0.28)
    dimView.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
    dimView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(dimView)
    NSLayoutConstraint.activate([
      dimView.topAnchor.constraint(equalTo: topAnchor),
      dimView.leadingAnchor.constraint(equalTo: leadingAnchor),
      dimView.trailingAnchor.constraint(equalTo: trailingAnchor),
      dimView.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])

    cardView.layer.cornerRadius = 24
    cardView.layer.cornerCurve = .continuous
    cardView.layer.shadowColor = UIColor.black.cgColor
    cardView.layer.shadowOpacity = 0.18
    cardView.layer.shadowRadius = 20
    cardView.layer.shadowOffset = CGSize(width: 0, height: 8)
    cardView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(cardView)
    QiziGlass.installCardBackground(in: cardView, cornerRadius: 24)
    NSLayoutConstraint.activate([
      cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
      cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
      cardView.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
      // 卡高钳制在键盘内; 不够时只收缩备选滚动区 (见下)。
      cardView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 10),
      cardView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10),
    ])
    let preferredWidth = cardView.widthAnchor.constraint(equalToConstant: 344)
    preferredWidth.priority = .defaultHigh
    preferredWidth.isActive = true

    var sections: [UIView] = []
    if alternatives.isEmpty {
      sections.append(makeTitleLabel())
    } else {
      sections.append(makeAlternativesSection())
    }
    sections.append(makeSeparator())
    sections.append(makeActionBar(pinned: pinned))

    let stack = UIStackView(arrangedSubviews: sections)
    stack.axis = .vertical
    stack.spacing = 10
    stack.isLayoutMarginsRelativeArrangement = true
    stack.layoutMargins = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
    stack.translatesAutoresizingMaskIntoConstraints = false
    cardView.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: cardView.topAnchor),
      stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
      stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
    ])
  }

  /// 无备选时标题 = 候选词本身, 多行换行不截断。
  private func makeTitleLabel() -> UILabel {
    let label = UILabel()
    label.text = currentText
    label.font = .systemFont(ofSize: 17, weight: .semibold)
    label.textColor = QiziIcons.ink
    label.textAlignment = .center
    label.numberOfLines = 0
    label.lineBreakMode = .byWordWrapping
    label.setContentCompressionResistancePriority(.required, for: .vertical)
    // 横向可压缩: 在卡宽内换行, 不把卡撑宽。
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }

  /// 整句备选区: 小标题 + 可滚动整行列表。当前候选并入
  /// 列表按排名排序并高亮 (已在备选里则就地高亮, 不重复)。
  private func makeAlternativesSection() -> UIView {
    let header = UILabel()
    header.text = "整句备选"
    header.font = .systemFont(ofSize: 12, weight: .medium)
    header.textColor = QiziIcons.ink3
    header.setContentCompressionResistancePriority(.required, for: .vertical)
    header.translatesAutoresizingMaskIntoConstraints = false

    var rows = alternatives
    if let currentIndex,
       !rows.contains(where: { $0.displayIndex == currentIndex }) {
      rows.append((displayIndex: currentIndex, text: currentText))
      rows.sort { $0.displayIndex < $1.displayIndex }
    }

    let listStack = UIStackView()
    listStack.axis = .vertical
    listStack.spacing = 4
    listStack.translatesAutoresizingMaskIntoConstraints = false
    for row in rows {
      let isCurrent = currentIndex != nil && row.displayIndex == currentIndex
      let rowView = AlternativeRowView(
        rank: row.displayIndex + 1, text: row.text, isCurrent: isCurrent)
      rowView.tag = row.displayIndex
      rowView.addTarget(
        self, action: #selector(alternativeTapped(_:)), for: .touchUpInside)
      listStack.addArrangedSubview(rowView)
    }

    let scrollView = UIScrollView()
    scrollView.showsVerticalScrollIndicator = false
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    // 卡高不够时只收缩滚动区; 行在内容区内保持完整高度滚动。
    scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    scrollView.addSubview(listStack)
    NSLayoutConstraint.activate([
      listStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      listStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      listStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
      listStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
      listStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
      scrollView.heightAnchor.constraint(lessThanOrEqualToConstant: 208),
    ])
    // 期望高 = 内容高 (封顶由上面的 <=208 与卡高钳制共同决定)。
    let fitHeight = scrollView.heightAnchor.constraint(
      equalTo: listStack.heightAnchor)
    fitHeight.priority = .defaultHigh
    fitHeight.isActive = true

    let section = UIStackView(arrangedSubviews: [header, scrollView])
    section.axis = .vertical
    section.spacing = 6
    section.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    return section
  }

  /// 底部紧凑操作行: 三枚等宽胶囊, 不再占三整行高度。
  private func makeActionBar(pinned: Bool) -> UIView {
    let forget = makeActionPill(
      title: "忘记记忆", icon: QiziIcons.forget, color: .systemRed,
      background: UIColor.systemRed.withAlphaComponent(0.12),
      action: #selector(forgetTapped))
    let pin = makeActionPill(
      title: pinned ? "取消置顶" : "置顶", icon: QiziIcons.pin,
      color: QiziIcons.ink, background: QiziIcons.capsuleBackground,
      action: #selector(pinTapped))
    let cancel = makeActionPill(
      title: "取消", icon: QiziIcons.xmark, color: QiziIcons.ink2,
      background: QiziIcons.capsuleBackground,
      action: #selector(dismissTapped))
    let bar = UIStackView(arrangedSubviews: [forget, pin, cancel])
    bar.axis = .horizontal
    bar.spacing = 8
    bar.distribution = .fillEqually
    bar.setContentCompressionResistancePriority(.required, for: .vertical)
    return bar
  }

  private func makeActionPill(
    title: String, icon: String, color: UIColor,
    background: UIColor, action: Selector
  ) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.setTitleColor(color, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
    button.titleLabel?.adjustsFontSizeToFitWidth = true
    button.titleLabel?.minimumScaleFactor = 0.8
    button.setImage(QiziIcons.image(icon, size: 15), for: .normal)
    button.tintColor = color
    button.backgroundColor = background
    button.layer.cornerRadius = 20
    button.layer.cornerCurve = .continuous
    button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
    button.titleEdgeInsets = UIEdgeInsets(top: 0, left: 5, bottom: 0, right: 0)
    button.addTarget(self, action: action, for: .touchUpInside)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.heightAnchor.constraint(equalToConstant: 40).isActive = true
    button.setContentCompressionResistancePriority(.required, for: .vertical)
    return button
  }

  private func makeSeparator() -> UIView {
    let view = UIView()
    view.backgroundColor = UIColor { trait in
      QiziTheme.hairline(dark: trait.userInterfaceStyle == .dark)
    }
    view.translatesAutoresizingMaskIntoConstraints = false
    view.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
    view.setContentCompressionResistancePriority(.required, for: .vertical)
    return view
  }

  @objc private func alternativeTapped(_ sender: UIControl) {
    let displayIndex = sender.tag
    dismiss()
    // 点当前候选 = 不替换, 只收菜单。
    guard displayIndex != currentIndex else { return }
    onSelectAlternative?(displayIndex)
  }

  private func animateIn() {
    dimView.alpha = 0
    UIView.animate(withDuration: QiziMotion.openDuration) { self.dimView.alpha = 1 }
    QiziMotion.animateIn(cardView)
  }

  func dismiss() {
    isUserInteractionEnabled = false
    QiziMotion.animateOut(self) { [weak self] in
      self?.removeFromSuperview()
    }
  }

  @objc private func dismissTapped() {
    dismiss()
  }

  @objc private func forgetTapped() {
    dismiss()
    onForget()
  }

  @objc private func pinTapped() {
    dismiss()
    onTogglePin()
  }
}

/// 整句备选行: 排名号 + 整句 (多行换行, 永不截断/压扁) +
/// 当前徽标。当前行胶囊底高亮; 按下态整行微暗。
private final class AlternativeRowView: UIControl {
  init(rank: Int, text: String, isCurrent: Bool) {
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    setContentCompressionResistancePriority(.required, for: .vertical)
    backgroundColor = isCurrent ? QiziIcons.capsuleBackground : .clear
    layer.cornerRadius = 14
    layer.cornerCurve = .continuous
    accessibilityLabel = isCurrent ? "当前候选 \(text)" : "备选 \(rank) \(text)"

    let rankLabel = UILabel()
    rankLabel.text = "\(rank)"
    rankLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    rankLabel.textColor = isCurrent ? QiziIcons.ink : QiziIcons.ink3
    rankLabel.textAlignment = .center
    rankLabel.translatesAutoresizingMaskIntoConstraints = false

    let textLabel = UILabel()
    textLabel.text = text
    textLabel.font = .systemFont(
      ofSize: 16, weight: isCurrent ? .semibold : .regular)
    textLabel.textColor = QiziIcons.ink
    textLabel.numberOfLines = 0
    textLabel.lineBreakMode = .byWordWrapping
    textLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    textLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    textLabel.translatesAutoresizingMaskIntoConstraints = false

    var arranged: [UIView] = [rankLabel, textLabel]
    if isCurrent {
      let badge = UILabel()
      badge.text = "当前"
      badge.font = .systemFont(ofSize: 11, weight: .semibold)
      badge.textColor = QiziIcons.canvas
      badge.backgroundColor = QiziIcons.ink
      badge.textAlignment = .center
      badge.layer.cornerRadius = 9
      badge.layer.cornerCurve = .continuous
      badge.clipsToBounds = true
      badge.translatesAutoresizingMaskIntoConstraints = false
      badge.widthAnchor.constraint(equalToConstant: 36).isActive = true
      badge.heightAnchor.constraint(equalToConstant: 18).isActive = true
      badge.setContentCompressionResistancePriority(.required, for: .horizontal)
      arranged.append(badge)
    }

    let stack = UIStackView(arrangedSubviews: arranged)
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 10
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      rankLabel.widthAnchor.constraint(equalToConstant: 20),
      heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet { alpha = isHighlighted ? 0.55 : 1 }
  }
}
