//
//  ToolbarSettingsRootView.swift
//  Hamster
//
//  "定制工具栏"页 (build-114 反馈重做, 入口在偏好设置):
//  顶部是工具栏实景预览 (菜单钮/左右工具/收起键与键盘一致),
//  下面点按行开关固定 (已上栏墨盘 + 反白图标、未上栏
//  灰圆墨图标, 与键盘工具池/工具菜单同一语言, 无删除/添加
//  徽标)、点侧别丸换左右、拖手柄排序。数据与键盘共用
//  同一份 UserDefaults (toolbarToolsOrder 是成员的唯一事实
//  来源), 增删语义与键盘定制面板一致 (见 KeyboardToolbarView
//  的 onAddTool / removeToolbarToolFromBar), 改完下次弹出
//  键盘生效。也可以在键盘里长按工具直接拖动。
//  美术与全设置页统一: 冷灰画布、白卡大圆角、35pt 圆钮
//  (小而美)、墨色线图标 (apple_design lists-and-tables /
//  toolbars; ui_ux_pro_max 触控目标 >=44)。
//

import HamsterKeyboardKit
import HamsterKit
import HamsterUIKit
import UIKit

class ToolbarSettingsRootView: NibLessView {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  /// 全部可上工具栏的工具 (与 KeyboardToolbarView.toolbarToolDefinitions
  /// 及 UserDefaults.toolbarToolAllIDs 一一对应, 改一处记得同步三处)。
  /// 图标 id 与键盘侧 QiziIcons 一一对应 (自绘线图标集,
  /// build-109 PART C; 改名同步改那边)。
  private static let toolDefinitions: [(id: String, title: String, systemImage: String)] = [
    (id: "clipboard", title: "剪贴板", systemImage: QiziIcons.clipboard),
    (id: "phrases", title: "常用语", systemImage: QiziIcons.phrases),
    (id: "switchLayout", title: "切换九宫格/26键", systemImage: QiziIcons.switchLayout),
    (id: "syncNow", title: "立即同步剪贴板", systemImage: QiziIcons.syncNow),
    (id: "settings", title: "设置", systemImage: QiziIcons.settings),
  ]

  private let scrollView = UIScrollView()
  private let contentStack = UIStackView()
  /// 已上栏行 (拖动排序时按下标换算目标位)。
  private var onBarRowViews: [UIView] = []

  init(frame: CGRect = .zero, keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init(frame: frame)
    backgroundColor = SettingsAppearance.pageBackgroundColor

    scrollView.showsVerticalScrollIndicator = false
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(scrollView)
    contentStack.axis = .vertical
    contentStack.spacing = 28
    contentStack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(contentStack)
    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
      contentStack.topAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
      contentStack.bottomAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
      contentStack.leadingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
      contentStack.trailingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
      contentStack.widthAnchor.constraint(
        equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
    ])
    rebuild()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    // 从键盘回来/再次进页时与键盘侧的增删拖动同步。
    if window != nil {
      rebuild()
    }
  }

  // MARK: - 数据 (与键盘共用 UserDefaults)

  private var onBarTools: [(id: String, title: String, systemImage: String)] {
    UserDefaults.hamster.toolbarToolsOrder.compactMap { id in
      Self.toolDefinitions.first { $0.id == id }
    }
  }

  private var poolTools: [(id: String, title: String, systemImage: String)] {
    let onBar = Set(UserDefaults.hamster.toolbarToolsOrder)
    return Self.toolDefinitions.filter { !onBar.contains($0.id) }
  }

  // MARK: - 操作 (语义与键盘定制面板一致)

  private func addTool(_ toolID: String) {
    var order = UserDefaults.hamster.toolbarToolsOrder
    if !order.contains(toolID) {
      order.append(toolID)
      UserDefaults.hamster.toolbarToolsOrder = order
    }
    // 从池里加入默认放左侧 (与键盘定制面板一致)。
    UserDefaults.hamster.setToolbarToolSide(toolID, side: .left)
    UserDefaults.hamster.setToolbarToolVisible(toolID, visible: true)
    UserDefaults.hamster.markToolbarToolUserAdded(toolID)
    rebuild()
  }

  private func removeTool(_ toolID: String) {
    var order = UserDefaults.hamster.toolbarToolsOrder
    order.removeAll { $0 == toolID }
    UserDefaults.hamster.toolbarToolsOrder = order
    UserDefaults.hamster.setToolbarToolVisible(toolID, visible: false)
    UserDefaults.hamster.unmarkToolbarToolUserAdded(toolID)
    rebuild()
  }

  private func toggleSide(_ toolID: String) {
    let side = UserDefaults.hamster.toolbarToolSide(for: toolID)
    UserDefaults.hamster.setToolbarToolSide(toolID, side: side == .left ? .right : .left)
    rebuild()
  }

  private func moveTool(from source: Int, to destination: Int) {
    var order = UserDefaults.hamster.toolbarToolsOrder
    guard order.indices.contains(source), order.indices.contains(destination),
          source != destination else { return }
    let toolID = order.remove(at: source)
    order.insert(toolID, at: destination)
    UserDefaults.hamster.toolbarToolsOrder = order
    rebuild()
  }

  // MARK: - 构建

  private func rebuild() {
    for view in contentStack.arrangedSubviews {
      contentStack.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    onBarRowViews = []
    contentStack.addArrangedSubview(makePreviewSection())
    contentStack.addArrangedSubview(makeOnBarSection())
    if !poolTools.isEmpty {
      contentStack.addArrangedSubview(makePoolSection())
    }
    contentStack.addArrangedSubview(makeResetButton())
  }

  /// 分组: 标题 + 白卡 + 页脚 (与偏好设置同一套)。
  private func makeSection(title: String, footer: String?, rows: [UIView]) -> UIView {
    let titleLabel = UILabel()
    titleLabel.text = title
    titleLabel.font = SettingsAppearance.sectionFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink3

    let card = UIView()
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
    card.layer.cornerCurve = .continuous
    card.clipsToBounds = true
    let cardStack = UIStackView()
    cardStack.axis = .vertical
    cardStack.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(cardStack)
    NSLayoutConstraint.activate([
      cardStack.topAnchor.constraint(equalTo: card.topAnchor),
      cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
      cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
    ])
    for (index, row) in rows.enumerated() {
      if index > 0 {
        cardStack.addArrangedSubview(makeHairline())
      }
      cardStack.addArrangedSubview(row)
    }

    var arranged: [UIView] = [titleLabel, card]
    if let footer {
      let footerLabel = UILabel()
      footerLabel.text = footer
      footerLabel.font = SettingsAppearance.sectionFont
      footerLabel.adjustsFontForContentSizeCategory = true
      footerLabel.textColor = SettingsAppearance.ink3
      footerLabel.numberOfLines = 0
      arranged.append(footerLabel)
    }
    let section = UIStackView(arrangedSubviews: arranged)
    section.axis = .vertical
    section.spacing = 8
    if footer != nil {
      section.setCustomSpacing(10, after: card)
    }
    return section
  }

  private func makeHairline() -> UIView {
    let line = UIView()
    line.backgroundColor = SettingsAppearance.hairline
    line.heightAnchor.constraint(equalToConstant: 1).isActive = true
    let container = UIView()
    container.addSubview(line)
    line.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      line.topAnchor.constraint(equalTo: container.topAnchor),
      line.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
      line.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    ])
    return container
  }

  // MARK: 预览 + 菜单开关

  private func makePreviewSection() -> UIView {
    makeSection(
      title: "工具栏预览",
      footer: "收起键固定在最右侧, 不参与定制。改完下次弹出键盘生效。",
      rows: [makePreviewBar(), makeMenuToggleRow()])
  }

  /// 工具栏实景: 画布底圆角条, 左菜单钮+左侧工具,
  /// 右右侧工具+收起键, 35pt 白圆钮与键盘现行一致。
  private func makePreviewBar() -> UIView {
    let bar = UIView()
    bar.backgroundColor = SettingsAppearance.pageBackgroundColor
    bar.layer.cornerRadius = 20
    bar.layer.cornerCurve = .continuous
    bar.clipsToBounds = true

    let leftTools = onBarTools.filter {
      UserDefaults.hamster.toolbarToolSide(for: $0.id) == .left
    }
    let rightTools = onBarTools.filter {
      UserDefaults.hamster.toolbarToolSide(for: $0.id) == .right
    }

    var arranged: [UIView] = []
    if keyboardSettingsViewModel.displayAppIconButton {
      arranged.append(makeCircleButton(icon: QiziMark.image(size: QiziIcons.toolbarIconSize, bold: true), label: "菜单"))
    }
    arranged.append(contentsOf: leftTools.map {
      makeCircleButton(icon: QiziIcons.symbolImage($0.systemImage, size: QiziIcons.toolbarIconSize), label: $0.title)
    })
    arranged.append(UIView()) // 中间留空, 左右分组
    arranged.append(contentsOf: rightTools.map {
      makeCircleButton(icon: QiziIcons.symbolImage($0.systemImage, size: QiziIcons.toolbarIconSize), label: $0.title)
    })
    arranged.append(makeCircleButton(
      icon: QiziIcons.symbolImage(QiziIcons.dismissKeyboard, size: QiziIcons.toolbarIconSize), label: "收起键盘"))

    let row = UIStackView(arrangedSubviews: arranged)
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 8
    row.translatesAutoresizingMaskIntoConstraints = false
    bar.addSubview(row)
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: bar.topAnchor, constant: 12),
      row.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -12),
      row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
      row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
    ])

    let container = UIView()
    bar.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(bar)
    NSLayoutConstraint.activate([
      bar.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
      bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
      bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
      bar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
    ])
    return container
  }

  private func makeCircleButton(icon: UIImage?, label: String) -> UIView {
    let circle = UIView()
    circle.backgroundColor = SettingsAppearance.cardBackgroundColor
    circle.layer.cornerRadius = 17.5
    circle.clipsToBounds = true
    circle.translatesAutoresizingMaskIntoConstraints = false
    circle.widthAnchor.constraint(equalToConstant: 35).isActive = true
    circle.heightAnchor.constraint(equalToConstant: 35).isActive = true
    circle.accessibilityLabel = label
    let imageView = UIImageView(image: icon?.withRenderingMode(.alwaysTemplate))
    imageView.tintColor = SettingsAppearance.ink
    imageView.contentMode = .scaleAspectFit
    imageView.translatesAutoresizingMaskIntoConstraints = false
    circle.addSubview(imageView)
    NSLayoutConstraint.activate([
      imageView.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
      imageView.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
      imageView.widthAnchor.constraint(
        equalToConstant: QiziIcons.toolbarIconSize),
      imageView.heightAnchor.constraint(
        equalToConstant: QiziIcons.toolbarIconSize),
    ])
    return circle
  }

  private func makeMenuToggleRow() -> UIView {
    let titleLabel = UILabel()
    titleLabel.text = "显示菜单按钮"
    titleLabel.font = SettingsAppearance.rowTitleFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink
    let subtitleLabel = UILabel()
    subtitleLabel.text = "最左侧的栖字标记, 点开是工具菜单"
    subtitleLabel.font = SettingsAppearance.sectionFont
    subtitleLabel.adjustsFontForContentSizeCategory = true
    subtitleLabel.textColor = SettingsAppearance.ink3
    subtitleLabel.numberOfLines = 0
    let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    textStack.axis = .vertical
    textStack.spacing = 2

    let toggle = QiziToggle()
    toggle.setOn(keyboardSettingsViewModel.displayAppIconButton, animated: false)
    toggle.accessibilityLabel = "显示菜单按钮"
    toggle.addAction(UIAction { [weak self, weak toggle] _ in
      guard let self, let toggle else { return }
      keyboardSettingsViewModel.displayAppIconButton = toggle.isOn
      rebuild()
    }, for: .valueChanged)

    let row = UIStackView(arrangedSubviews: [textStack, toggle])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 12
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 14, left: 20, bottom: 14, right: 20)
    return row
  }

  // MARK: 已上栏 (拖动排序)

  private func makeOnBarSection() -> UIView {
    let tools = onBarTools
    let rows: [UIView]
    if tools.isEmpty {
      let empty = UILabel()
      empty.text = "工具栏上还没有工具, 从下面点按添加。"
      empty.font = SettingsAppearance.rowSecondaryFont
      empty.adjustsFontForContentSizeCategory = true
      empty.textColor = SettingsAppearance.ink3
      empty.numberOfLines = 0
      let container = UIView()
      empty.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(empty)
      NSLayoutConstraint.activate([
        empty.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
        empty.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -18),
        empty.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
        empty.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
      ])
      rows = [container]
    } else {
      rows = tools.enumerated().map { makeOnBarRow(tool: $0.element, index: $0.offset) }
      onBarRowViews = rows
    }
    return makeSection(
      title: "工具栏上的工具",
      footer: "点按工具取消固定, 拖右侧手柄排序, 点「左侧/右侧」换边。也可以在键盘里长按工具直接拖动。",
      rows: rows)
  }

  private func makeOnBarRow(
    tool: (id: String, title: String, systemImage: String), index: Int
  ) -> UIView {
    let side = UserDefaults.hamster.toolbarToolSide(for: tool.id)

    // 已固定: 墨盘 + 反白图标 + ✓ 徽标 (与键盘工具池
    // 已上栏贴纸一致); 点按图标/标题即取消固定, 无删除徽标。
    let iconCircle = UIView()
    iconCircle.backgroundColor = SettingsAppearance.selectedTintBackgroundColor
    // 与工具菜单格子同款圆角方形泡 (36pt 按比例 r11), 不再是圆形。
    iconCircle.layer.cornerRadius = 11
    iconCircle.layer.cornerCurve = .continuous
    // 不裁切: ✓ 徽标要探出泡右上角。
    iconCircle.clipsToBounds = false
    iconCircle.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.widthAnchor.constraint(equalToConstant: 36).isActive = true
    iconCircle.heightAnchor.constraint(equalToConstant: 36).isActive = true
    let icon = UIImageView(image: QiziIcons.symbolImage(tool.systemImage, size: QiziIcons.toolbarIconSize))
    icon.tintColor = SettingsAppearance.selectedTintIconColor
    icon.contentMode = .scaleAspectFit
    icon.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.addSubview(icon)
    NSLayoutConstraint.activate([
      icon.centerXAnchor.constraint(equalTo: iconCircle.centerXAnchor),
      icon.centerYAnchor.constraint(equalTo: iconCircle.centerYAnchor),
    ])
    let checkBadge = UIView()
    checkBadge.backgroundColor = SettingsAppearance.selectedTintBadgeBackgroundColor
    checkBadge.layer.cornerRadius = 7
    checkBadge.layer.cornerCurve = .continuous
    checkBadge.layer.shadowColor = UIColor.black.cgColor
    checkBadge.layer.shadowOpacity = 0.12
    checkBadge.layer.shadowRadius = 3
    checkBadge.layer.shadowOffset = CGSize(width: 0, height: 1)
    checkBadge.isUserInteractionEnabled = false
    checkBadge.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.addSubview(checkBadge)
    let checkIcon = UIImageView(
      image: QiziIcons.image(QiziIcons.check, size: 9))
    checkIcon.tintColor = SettingsAppearance.selectedTintBadgeTextColor
    checkIcon.contentMode = .scaleAspectFit
    checkIcon.isUserInteractionEnabled = false
    checkIcon.translatesAutoresizingMaskIntoConstraints = false
    checkBadge.addSubview(checkIcon)
    NSLayoutConstraint.activate([
      checkBadge.widthAnchor.constraint(equalToConstant: 14),
      checkBadge.heightAnchor.constraint(equalToConstant: 14),
      checkBadge.topAnchor.constraint(equalTo: iconCircle.topAnchor, constant: -2),
      checkBadge.trailingAnchor.constraint(equalTo: iconCircle.trailingAnchor, constant: 2),
      checkIcon.centerXAnchor.constraint(equalTo: checkBadge.centerXAnchor),
      checkIcon.centerYAnchor.constraint(equalTo: checkBadge.centerYAnchor),
      checkIcon.widthAnchor.constraint(equalToConstant: 9),
      checkIcon.heightAnchor.constraint(equalToConstant: 9),
    ])

    let titleLabel = UILabel()
    titleLabel.text = tool.title
    titleLabel.font = SettingsAppearance.rowTitleFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink
    titleLabel.numberOfLines = 0

    // 侧别丸: 点按换边, 状态写在丸上不只靠位置。
    let sideButton = UIButton(type: .custom)
    var sideConfig = UIButton.Configuration.filled()
    sideConfig.title = side == .left ? "左侧" : "右侧"
    sideConfig.baseBackgroundColor = SettingsAppearance.capsuleBackgroundColor
    sideConfig.baseForegroundColor = SettingsAppearance.ink2
    sideConfig.cornerStyle = .capsule
    sideConfig.contentInsets = NSDirectionalEdgeInsets(
      top: 6, leading: 12, bottom: 6, trailing: 12)
    sideButton.configuration = sideConfig
    sideButton.titleLabel?.font = SettingsAppearance.sectionFont
    sideButton.accessibilityLabel = "\(tool.title)在\(side == .left ? "左侧" : "右侧"), 点按换边"
    sideButton.addAction(UIAction { [weak self] _ in
      self?.toggleSide(tool.id)
    }, for: .touchUpInside)
    sideButton.setContentCompressionResistancePriority(.required, for: .horizontal)

    let handle = UIImageView(image: UIImage(
      systemName: "line.3.horizontal",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)))
    handle.tintColor = SettingsAppearance.ink4
    handle.contentMode = .scaleAspectFit
    handle.isUserInteractionEnabled = true
    handle.accessibilityLabel = "拖动\(tool.title)排序"
    handle.translatesAutoresizingMaskIntoConstraints = false
    handle.widthAnchor.constraint(equalToConstant: 44).isActive = true
    handle.heightAnchor.constraint(equalToConstant: 44).isActive = true

    // 图标 + 标题合成一个点按区 (取消固定), 侧别丸/手柄
    // 各自独立, 互不抢触摸。
    let toggleArea = UIControl()
    toggleArea.accessibilityLabel = "\(tool.title)已固定在工具栏, 点按取消固定"
    toggleArea.accessibilityTraits = .button
    let toggleStack = UIStackView(arrangedSubviews: [iconCircle, titleLabel])
    toggleStack.axis = .horizontal
    toggleStack.alignment = .center
    toggleStack.spacing = 10
    toggleStack.isUserInteractionEnabled = false
    toggleStack.translatesAutoresizingMaskIntoConstraints = false
    toggleArea.addSubview(toggleStack)
    NSLayoutConstraint.activate([
      toggleStack.topAnchor.constraint(equalTo: toggleArea.topAnchor),
      toggleStack.bottomAnchor.constraint(equalTo: toggleArea.bottomAnchor),
      toggleStack.leadingAnchor.constraint(equalTo: toggleArea.leadingAnchor),
      toggleStack.trailingAnchor.constraint(equalTo: toggleArea.trailingAnchor),
    ])
    toggleArea.addAction(UIAction { [weak self] _ in
      self?.removeTool(tool.id)
    }, for: .touchUpInside)

    let row = UIStackView(arrangedSubviews: [
      toggleArea, sideButton, handle,
    ])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 10
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 10, left: 20, bottom: 10, right: 8)
    row.backgroundColor = SettingsAppearance.cardBackgroundColor
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
    row.tag = index

    // 拖手柄排序: 行跟手指走, 松手按位移落到目标下标。
    let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
    handle.addGestureRecognizer(pan)

    row.accessibilityCustomActions = [
      UIAccessibilityCustomAction(name: "上移") { [weak self] _ in
        self?.moveTool(from: index, to: index - 1)
        return true
      },
      UIAccessibilityCustomAction(name: "下移") { [weak self] _ in
        self?.moveTool(from: index, to: index + 1)
        return true
      },
    ]
    return row
  }

  @objc private func handleDrag(_ gesture: UIPanGestureRecognizer) {
    guard let handle = gesture.view,
          let row = handle.superview as? UIStackView else { return }
    let translation = gesture.translation(in: self)
    switch gesture.state {
    case .began:
      row.superview?.bringSubviewToFront(row)
      QiziMotion.spring(duration: 0.2, damping: 0.8) {
        row.transform = CGAffineTransform(scaleX: 1.02, y: 1.02)
        row.alpha = 0.92
      }
      UISelectionFeedbackGenerator().selectionChanged()
    case .changed:
      row.transform = CGAffineTransform(translationX: 0, y: translation.y)
        .scaledBy(x: 1.02, y: 1.02)
    case .ended, .cancelled, .failed:
      let rowHeight = max(row.bounds.height, 1)
      let offset = Int((translation.y / rowHeight).rounded())
      let destination = min(max(row.tag + offset, 0), max(onBarRowViews.count - 1, 0))
      if gesture.state == .ended, destination != row.tag {
        moveTool(from: row.tag, to: destination)
      } else {
        QiziMotion.spring(duration: 0.28, damping: 0.85) {
          row.transform = .identity
          row.alpha = 1
        }
      }
    default:
      break
    }
  }

  // MARK: 未上栏 (点按添加)

  private func makePoolSection() -> UIView {
    makeSection(
      title: "未上栏的工具",
      footer: "点按把工具固定到工具栏左侧。",
      rows: poolTools.map { makePoolRow(tool: $0) })
  }

  private func makePoolRow(
    tool: (id: String, title: String, systemImage: String)
  ) -> UIView {
    let row = UIControl()
    row.accessibilityLabel = "把\(tool.title)固定到工具栏"
    row.accessibilityTraits = .button

    // 未固定: 灰圆 + 墨图标 (与已上栏 tint 圆对照),
    // 点按整行固定, 无添加徽标。
    let iconCircle = UIView()
    iconCircle.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    // 与工具菜单格子同款圆角方形泡 (36pt 按比例 r11)。
    iconCircle.layer.cornerRadius = 11
    iconCircle.layer.cornerCurve = .continuous
    iconCircle.clipsToBounds = true
    iconCircle.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.widthAnchor.constraint(equalToConstant: 36).isActive = true
    iconCircle.heightAnchor.constraint(equalToConstant: 36).isActive = true
    let icon = UIImageView(image: QiziIcons.symbolImage(tool.systemImage, size: QiziIcons.toolbarIconSize))
    icon.tintColor = SettingsAppearance.ink
    icon.contentMode = .scaleAspectFit
    icon.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.addSubview(icon)
    NSLayoutConstraint.activate([
      icon.centerXAnchor.constraint(equalTo: iconCircle.centerXAnchor),
      icon.centerYAnchor.constraint(equalTo: iconCircle.centerYAnchor),
    ])

    let titleLabel = UILabel()
    titleLabel.text = tool.title
    titleLabel.font = SettingsAppearance.rowTitleFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink2
    titleLabel.numberOfLines = 0

    let stack = UIStackView(arrangedSubviews: [iconCircle, titleLabel])
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 10
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: row.topAnchor, constant: 12),
      stack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -12),
      stack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -20),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
    ])
    row.addAction(UIAction { [weak self] _ in
      self?.addTool(tool.id)
    }, for: .touchUpInside)
    return row
  }

  // MARK: 恢复默认

  private func makeResetButton() -> UIView {
    let button = UIButton(type: .custom)
    var config = UIButton.Configuration.filled()
    config.title = "恢复默认工具栏"
    config.baseBackgroundColor = SettingsAppearance.cardBackgroundColor
    config.baseForegroundColor = SettingsAppearance.ink
    config.cornerStyle = .capsule
    config.contentInsets = NSDirectionalEdgeInsets(
      top: 16, leading: 20, bottom: 16, trailing: 20)
    button.configuration = config
    button.titleLabel?.font = SettingsAppearance.rowTitleFont
    button.addAction(UIAction { [weak self] _ in
      UserDefaults.hamster.resetToolbarToolsOrder()
      self?.rebuild()
    }, for: .touchUpInside)
    return button
  }
}
