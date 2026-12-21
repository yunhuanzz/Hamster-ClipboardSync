//
//  CandidateLongPressMenuView.swift
//
//  长按候选词弹出的菜单 (build-109 反馈 PART C 重做):
//  液态玻璃卡 (QiziGlass) + 整句备选列表 + 忘记记忆/置顶行
//  (自绘细线图标)。旧版白方块卡在整句备选多时高过键盘被
//  上下截断 (用户截图), 新版卡高钳制在键盘内, 备选列表
//  滚动收缩。打开 250ms / 关闭 150ms (QiziMotion)。
//
//  注意 (热修复 2026-11-24): UIAlertController 在键盘扩展进程
//  里不可用 (创建即抛异常闪退), 菜单必须是键盘内自定义
//  UIView, 绝不能再用 UIAlertController / present。
//

import UIKit

/// 长按候选词的自定义菜单: 遮罩 + 居中玻璃卡 (标题 = 候选词;
/// 整句备选可选; 忘记记忆 / 置顶或取消置顶 / 取消)。
/// 点遮罩或取消收掉; 点功能行先收菜单再执行操作。
final class CandidateLongPressMenuView: UIView {
  private let onForget: () -> Void
  private let onTogglePin: () -> Void
  private let alternatives: [(displayIndex: Int, text: String)]
  private let onSelectAlternative: ((Int) -> Void)?

  private let dimView = UIButton(type: .custom)
  private let cardView = UIView()

  static func show(
    from sourceView: UIView,
    text: String,
    pinned: Bool,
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
      text: text, pinned: pinned, alternatives: alternatives,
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

  init(text: String, pinned: Bool, alternatives: [(displayIndex: Int, text: String)], onForget: @escaping () -> Void, onTogglePin: @escaping () -> Void, onSelectAlternative: ((Int) -> Void)?) {
    self.onForget = onForget
    self.onTogglePin = onTogglePin
    self.alternatives = alternatives
    self.onSelectAlternative = onSelectAlternative
    super.init(frame: .zero)
    setup(text: text, pinned: pinned)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setup(text: String, pinned: Bool) {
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
      cardView.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
      // 卡高钳制在键盘内 (旧版整句备选多时上下截断的根源)。
      cardView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 12),
      cardView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -12),
    ])
    let preferredWidth = cardView.widthAnchor.constraint(equalToConstant: 320)
    preferredWidth.priority = .defaultHigh
    preferredWidth.isActive = true

    let titleLabel = UILabel()
    titleLabel.text = text
    titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
    titleLabel.textColor = QiziIcons.ink
    titleLabel.textAlignment = .center
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.heightAnchor.constraint(equalToConstant: 48).isActive = true

    let forgetRow = makeActionRow(
      title: "忘记记忆", icon: QiziIcons.forget,
      color: .systemRed, action: #selector(forgetTapped))
    let pinRow = makeActionRow(
      title: pinned ? "取消置顶" : "置顶", icon: QiziIcons.pin,
      color: QiziIcons.ink, action: #selector(pinTapped))
    let cancelRow = makeActionRow(
      title: "取消", icon: QiziIcons.xmark,
      color: QiziIcons.ink2, action: #selector(dismissTapped))

    var rows: [UIView] = [titleLabel]
    if !alternatives.isEmpty {
      rows.append(makeSeparator())
      rows.append(makeAlternativesSection())
    }
    rows += [makeSeparator(), forgetRow, makeSeparator(), pinRow,
             makeSeparator(), cancelRow]
    let stack = UIStackView(arrangedSubviews: rows)
    stack.axis = .vertical
    stack.translatesAutoresizingMaskIntoConstraints = false
    cardView.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: cardView.topAnchor),
      stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
      stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
    ])
  }

  /// 整句备选区: 小标题 + 可滚动备选行 (左对齐, 与候选阅读
  /// 方向一致)。高度期望值封顶 176, 卡高不够时先收缩滚动区
  /// (压缩阻力最低), 标题/功能行永不被截。
  private func makeAlternativesSection() -> UIView {
    let header = UILabel()
    header.text = "整句备选"
    header.font = .systemFont(ofSize: 12, weight: .medium)
    header.textColor = QiziIcons.ink3
    header.translatesAutoresizingMaskIntoConstraints = false
    header.heightAnchor.constraint(equalToConstant: 26).isActive = true

    let headerRow = UIStackView(arrangedSubviews: [header])
    headerRow.axis = .horizontal
    headerRow.isLayoutMarginsRelativeArrangement = true
    headerRow.layoutMargins = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)

    let listStack = UIStackView()
    listStack.axis = .vertical
    listStack.translatesAutoresizingMaskIntoConstraints = false
    for (row, alternative) in alternatives.enumerated() {
      let button = UIButton(type: .system)
      button.setTitle(alternative.text, for: .normal)
      button.setTitleColor(QiziIcons.ink, for: .normal)
      button.titleLabel?.font = .systemFont(ofSize: 16)
      button.titleLabel?.lineBreakMode = .byTruncatingTail
      button.contentHorizontalAlignment = .left
      button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)
      button.tag = row
      button.addTarget(self, action: #selector(alternativeTapped(_:)), for: .touchUpInside)
      button.translatesAutoresizingMaskIntoConstraints = false
      button.heightAnchor.constraint(equalToConstant: 42).isActive = true
      listStack.addArrangedSubview(button)
    }

    let scrollView = UIScrollView()
    scrollView.showsVerticalScrollIndicator = false
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    scrollView.addSubview(listStack)
    NSLayoutConstraint.activate([
      listStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      listStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      listStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
      listStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
      listStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
    ])
    let scrollHeight = scrollView.heightAnchor.constraint(
      equalToConstant: min(176, CGFloat(alternatives.count) * 42))
    scrollHeight.priority = .defaultHigh
    scrollHeight.isActive = true

    let section = UIStackView(arrangedSubviews: [headerRow, scrollView])
    section.axis = .vertical
    return section
  }

  /// 功能行: 左图标 + 左标题 (与系统菜单行同构), 高 48。
  private func makeActionRow(title: String, icon: String, color: UIColor, action: Selector) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.setTitleColor(color, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 16)
    button.setImage(QiziIcons.image(icon, size: 19), for: .normal)
    button.tintColor = color
    button.contentHorizontalAlignment = .left
    button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)
    button.titleEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 0)
    button.addTarget(self, action: action, for: .touchUpInside)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.heightAnchor.constraint(equalToConstant: 48).isActive = true
    return button
  }

  private func makeSeparator() -> UIView {
    let view = UIView()
    view.backgroundColor = UIColor { trait in
      QiziTheme.hairline(dark: trait.userInterfaceStyle == .dark)
    }
    view.translatesAutoresizingMaskIntoConstraints = false
    view.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
    // 分隔线左右内缩与文字对齐 (系统菜单同款), 不通栏。
    let wrapper = UIView()
    wrapper.translatesAutoresizingMaskIntoConstraints = false
    wrapper.addSubview(view)
    NSLayoutConstraint.activate([
      view.topAnchor.constraint(equalTo: wrapper.topAnchor),
      view.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
      view.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 18),
      view.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -18),
    ])
    return wrapper
  }

  @objc private func alternativeTapped(_ sender: UIButton) {
    guard sender.tag >= 0, sender.tag < alternatives.count else { return }
    let displayIndex = alternatives[sender.tag].displayIndex
    dismiss()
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
