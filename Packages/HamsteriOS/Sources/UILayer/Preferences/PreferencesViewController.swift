//
//  PreferencesViewController.swift
//  Hamster
//
//  「偏好设置」页 (build-100 反馈 PART B, 首页卡片落地页):
//  键盘高度 / 候选词字体大小 / 定制工具栏入口 / 按键声音 /
//  震动反馈+强度 / 键盘配色主题。定制工具栏原是首页大卡,
//  build-114 反馈并入本页 (工具栏是偏好, 不占首页宫格);
//  配色改横滑色卡 (迷你键盘预览), 不再一行一方案占满整屏。
//  美术与全设置页统一: 冷灰画布、白卡大圆角、宽松行距
//  (settings.md › 一页只放常用项; sliders.md/toggles.md 的
//  自绘控件 QiziSteppedSlider/QiziToggle)。滑杆全部离散档位:
//  刻度下带档位词 (标准/适中…), 右侧也显示档位词, 不显示数字;
//  候选字号滑杆的档位词与右侧值本身随字号变大变小作预览,
//  不再另放预览候选词行 (build-114 反馈)。
//  行数据与配置写入在 PreferencesViewModel。
//

import HamsterKeyboardKit
import HamsterUIKit
import UIKit

public class PreferencesViewController: NibLessViewController {
  private let preferencesViewModel: PreferencesViewModel
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  private lazy var toolbarSettingsViewController =
    ToolbarSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)

  init(
    preferencesViewModel: PreferencesViewModel,
    keyboardSettingsViewModel: KeyboardSettingsViewModel
  ) {
    self.preferencesViewModel = preferencesViewModel
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }

  override public func loadView() {
    title = "偏好设置"
    let rootView = PreferencesRootView(preferencesViewModel: preferencesViewModel)
    rootView.onOpenToolbarSettings = { [weak self] in
      guard let self else { return }
      navigationController?.pushViewController(toolbarSettingsViewController, animated: true)
    }
    view = rootView
  }
}

private class PreferencesRootView: NibLessView {
  private let viewModel: PreferencesViewModel

  var onOpenToolbarSettings: (() -> Void)?

  private var themeCards: [QiziColorTheme: ThemeCardView] = [:]
  private var hapticSliderRow: UIView?
  private var hapticDetailRow: UIView?
  private var lastHapticIntensity: Int

  init(frame: CGRect = .zero, preferencesViewModel: PreferencesViewModel) {
    self.viewModel = preferencesViewModel
    self.lastHapticIntensity = preferencesViewModel.hapticFeedbackIntensity
    super.init(frame: frame)
    setupView()
  }

  private func setupView() {
    backgroundColor = SettingsAppearance.pageBackgroundColor
    let backdrop = QiziGlassBackdropView()
    backdrop.translatesAutoresizingMaskIntoConstraints = false
    addSubview(backdrop)
    NSLayoutConstraint.activate([
      backdrop.topAnchor.constraint(equalTo: topAnchor),
      backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
      backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
      backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])

    let scrollView = UIScrollView()
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.showsVerticalScrollIndicator = false
    addSubview(scrollView)

    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 28
    stack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(stack)

    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

      stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
      stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
      stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
      stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
    ])

    stack.addArrangedSubview(makeSection(
      title: "键盘",
      footer: "键盘高度只缩放按键行高, 候选栏不变。候选词字体大小默认「标准」, 键盘高度默认「适中」。",
      rows: [makeKeyboardHeightRow(), makeCandidateFontSizeRow()]))
    stack.addArrangedSubview(makeSection(
      title: "工具栏",
      footer: "工具也可以在键盘里长按直接拖动排序、换左右侧。",
      rows: [makeToolbarSettingsRow()]))
    stack.addArrangedSubview(makeSection(
      title: "按键效果",
      footer: "开启震动需要为键盘开启「完全访问权限」。",
      rows: [makeKeySoundsRow(), makeHapticRow(), makeHapticIntensityRow(),
             makeHapticDetailRow()]))
    stack.addArrangedSubview(makeThemeSection())

    refreshThemeSelection()
    refreshHapticIntensityEnabled()
  }

  // MARK: - 分组卡

  private func makeSection(title: String, footer: String, rows: [UIView]) -> UIView {
    let titleLabel = UILabel()
    titleLabel.text = title
    titleLabel.font = SettingsAppearance.sectionFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink3

    // 卡片底用普通 UIView (UIStackView 本身不保证绘制背景)。
    let card = UIView()
    SettingsAppearance.installGlassBackground(in: card, cornerRadius: 24)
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

    let footerLabel = UILabel()
    footerLabel.text = footer
    footerLabel.font = SettingsAppearance.sectionFont
    footerLabel.adjustsFontForContentSizeCategory = true
    footerLabel.textColor = SettingsAppearance.ink3
    footerLabel.numberOfLines = 0

    let section = UIStackView(arrangedSubviews: [titleLabel, card, footerLabel])
    section.axis = .vertical
    section.spacing = 8
    section.setCustomSpacing(10, after: card)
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

  // MARK: - 行构造

  private func makeTitleLabel(_ text: String) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = SettingsAppearance.rowTitleFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink
    label.numberOfLines = 0
    return label
  }

  private func makeValueLabel() -> UILabel {
    let label = UILabel()
    label.font = SettingsAppearance.rowSecondaryFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink4
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    return label
  }

  /// 右侧档位词字号 (候选字号滑杆的预览: 词本身就是样字)。
  /// 弹簧过渡到新字号, 与滑块吸附同一节奏 (motion.md)。
  private func applyValueFont(_ label: UILabel, pointSize: CGFloat) {
    let font = UIFont.systemFont(ofSize: pointSize, weight: .semibold)
    guard label.font.pointSize != pointSize else {
      label.font = font
      label.textColor = SettingsAppearance.ink
      return
    }
    UIView.transition(
      with: label, duration: 0.18,
      options: [.transitionCrossDissolve, .allowUserInteraction]
    ) {
      label.font = font
      label.textColor = SettingsAppearance.ink
    }
  }

  /// 档位滑块行: 标题+当前档位词一行, 全宽档位滑块一行
  /// (刻度下自带每档标签)。已存数值吸附到
  /// 最近档显示, 用户变档才按档位值回调写回。
  private func makeSteppedSliderRow(
    title: String,
    steps: [QiziSliderStep],
    currentValue: Double,
    tickLabelPointSizes: [CGFloat]? = nil,
    valueFontSize: ((QiziSliderStep) -> CGFloat)? = nil,
    onChange: @escaping (QiziSliderStep, UILabel) -> Void
  ) -> UIView {
    let valueLabel = makeValueLabel()
    let titleRow = UIStackView(arrangedSubviews: [makeTitleLabel(title), valueLabel])
    titleRow.axis = .horizontal
    titleRow.alignment = .center
    titleRow.spacing = 8

    let slider = QiziSteppedSlider()
    slider.steps = steps
    slider.tickLabelPointSizes = tickLabelPointSizes
    slider.selectNearestValue(currentValue)
    valueLabel.text = slider.selectedStep?.label
    if let valueFontSize, let step = slider.selectedStep {
      applyValueFont(valueLabel, pointSize: valueFontSize(step))
    }
    slider.accessibilityLabel = title
    slider.heightAnchor.constraint(equalToConstant: 52).isActive = true
    slider.addAction(UIAction { [weak self, weak slider] _ in
      guard let slider, let step = slider.selectedStep else { return }
      valueLabel.text = step.label
      if let valueFontSize {
        self?.applyValueFont(valueLabel, pointSize: valueFontSize(step))
      }
      onChange(step, valueLabel)
    }, for: .valueChanged)

    let row = UIStackView(arrangedSubviews: [titleRow, slider])
    row.axis = .vertical
    row.spacing = 4
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 16, left: 20, bottom: 14, right: 20)
    return row
  }

  private func makeToggleRow(
    title: String,
    isOn: Bool,
    onChange: @escaping (Bool) -> Void
  ) -> UIView {
    let toggle = QiziToggle()
    toggle.setOn(isOn, animated: false)
    toggle.accessibilityLabel = title
    toggle.addAction(UIAction { [weak toggle] _ in
      guard let toggle else { return }
      onChange(toggle.isOn)
    }, for: .valueChanged)

    let row = UIStackView(arrangedSubviews: [makeTitleLabel(title), toggle])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 12
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
    return row
  }

  // MARK: - 键盘

  private func makeKeyboardHeightRow() -> UIView {
    // 档位值是 keyboardHeightScale (适中 = 1.0 默认,
    // 低/高对齐量程两端 0.85/1.20)。
    makeSteppedSliderRow(
      title: "键盘高度",
      steps: [
        .init(value: 0.85, label: "低"),
        .init(value: 0.95, label: "较低"),
        .init(value: 1.00, label: "适中"),
        .init(value: 1.10, label: "较高"),
        .init(value: 1.20, label: "高"),
      ],
      currentValue: viewModel.keyboardHeightScale
    ) { [weak self] step, _ in
      self?.viewModel.keyboardHeightScale = step.value
    }
  }

  private func makeCandidateFontSizeRow() -> UIView {
    // 档位值是候选字号 (标准 = 20 默认, 两端对齐量程 16/24)。
    // 预览不再另放候选词行: 刻度档位词按字号等比缩放
    // (16->10pt … 24->15pt), 右侧档位词直接用候选字号本身,
    // 拖到哪档就看到哪档的实际大小 (build-114 反馈)。
    let steps: [QiziSliderStep] = [
      .init(value: 16, label: "小"),
      .init(value: 18, label: "较小"),
      .init(value: 20, label: "标准"),
      .init(value: 22, label: "较大"),
      .init(value: 24, label: "大"),
    ]
    return makeSteppedSliderRow(
      title: "候选词字体大小",
      steps: steps,
      currentValue: viewModel.candidateFontSize,
      tickLabelPointSizes: steps.map { CGFloat($0.value) * 0.62 },
      valueFontSize: { CGFloat($0.value) }
    ) { [weak self] step, _ in
      self?.viewModel.candidateFontSize = step.value
    }
  }

  // MARK: - 定制工具栏入口

  /// 定制工具栏入口行: 图标圆 + 标题/副标题 + chevron,
  /// 整行可点 (44pt+ 命中, accessibility.md › Mobility)。
  private func makeToolbarSettingsRow() -> UIView {
    let row = UIControl()
    row.accessibilityLabel = "定制工具栏, 工具显示、顺序与左右摆放"
    row.accessibilityTraits = .button

    let iconCircle = UIView()
    iconCircle.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    iconCircle.layer.cornerRadius = 18
    iconCircle.clipsToBounds = true
    iconCircle.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.widthAnchor.constraint(equalToConstant: 36).isActive = true
    iconCircle.heightAnchor.constraint(equalToConstant: 36).isActive = true
    let icon = UIImageView(image: QiziIcons.image(QiziIcons.customize, size: 19))
    icon.tintColor = SettingsAppearance.ink
    icon.contentMode = .scaleAspectFit
    icon.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.addSubview(icon)
    NSLayoutConstraint.activate([
      icon.centerXAnchor.constraint(equalTo: iconCircle.centerXAnchor),
      icon.centerYAnchor.constraint(equalTo: iconCircle.centerYAnchor),
    ])

    let titleLabel = makeTitleLabel("定制工具栏")
    let subtitleLabel = UILabel()
    subtitleLabel.text = "工具显示、顺序与左右摆放"
    subtitleLabel.font = SettingsAppearance.sectionFont
    subtitleLabel.adjustsFontForContentSizeCategory = true
    subtitleLabel.textColor = SettingsAppearance.ink3
    let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    textStack.axis = .vertical
    textStack.spacing = 2

    let chevron = UIImageView(image: UIImage(
      systemName: "chevron.right",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
    chevron.tintColor = SettingsAppearance.ink4
    chevron.contentMode = .scaleAspectFit
    chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

    let stack = UIStackView(arrangedSubviews: [iconCircle, textStack, chevron])
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 12
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: row.topAnchor, constant: 14),
      stack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -14),
      stack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -20),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 64),
    ])
    row.addAction(UIAction { [weak self, weak row] _ in
      if let row { QiziMotion.pressBounce(row) }
      self?.onOpenToolbarSettings?()
    }, for: .touchUpInside)
    return row
  }

  // MARK: - 按键效果

  private func makeKeySoundsRow() -> UIView {
    makeToggleRow(title: "按键声音", isOn: viewModel.enableKeySounds) { [weak self] isOn in
      self?.viewModel.enableKeySounds = isOn
    }
  }

  private func makeHapticRow() -> UIView {
    makeToggleRow(title: "震动反馈", isOn: viewModel.enableHapticFeedback) { [weak self] isOn in
      guard let self else { return }
      viewModel.enableHapticFeedback = isOn
      refreshHapticIntensityEnabled()
      if isOn {
        viewModel.previewHapticFeedback()
      }
    }
  }

  private func makeHapticIntensityRow() -> UIView {
    // 档位与 HapticIntensity 一一对应 (默认 = rigidImpact)。
    let row = makeSteppedSliderRow(
      title: "震动强度",
      steps: HapticIntensity.allCases.map {
        QiziSliderStep(value: Double($0.rawValue), label: $0.text)
      },
      currentValue: Double(viewModel.hapticFeedbackIntensity)
    ) { [weak self] step, _ in
      guard let self else { return }
      let intensity = Int(step.value)
      viewModel.hapticFeedbackIntensity = intensity
      if intensity != lastHapticIntensity {
        lastHapticIntensity = intensity
        viewModel.previewHapticFeedback()
      }
    }
    hapticSliderRow = row
    return row
  }

  /// 触感详细设置: 预设 + 2D 盘 (轻-重 × 柔和-清脆) +
  /// 测试按钮。保存后键盘按键走 CoreHaptics 档案, 上方
  /// 强度档位作回落 (见 QiziHapticProfile)。
  private func makeHapticDetailRow() -> UIView {
    let row = HapticDetailRowView()
    hapticDetailRow = row
    return row
  }

  private func refreshHapticIntensityEnabled() {
    let enabled = viewModel.enableHapticFeedback
    hapticSliderRow?.alpha = enabled ? 1 : 0.4
    hapticSliderRow?.isUserInteractionEnabled = enabled
    hapticDetailRow?.alpha = enabled ? 1 : 0.4
    hapticDetailRow?.isUserInteractionEnabled = enabled
  }

  // MARK: - 键盘配色 (横滑色卡)

  /// 配色一节: 标题 + 横滑色卡 + 页脚, 不套大白卡
  /// (色卡本身就是键盘画布色, 再套卡是卡中卡)。
  /// 横滑让 7 个方案只占一行高, 下一张露边提示可滑
  /// (collections.md › 横向滚动要有可发现性)。
  private func makeThemeSection() -> UIView {
    let titleLabel = UILabel()
    titleLabel.text = "键盘配色"
    titleLabel.font = SettingsAppearance.sectionFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink3

    let scrollView = UIScrollView()
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.decelerationRate = .fast
    scrollView.clipsToBounds = false

    let cardStack = UIStackView()
    cardStack.axis = .horizontal
    cardStack.spacing = 12
    cardStack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(cardStack)
    NSLayoutConstraint.activate([
      cardStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 2),
      cardStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -2),
      cardStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 2),
      cardStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -2),
      cardStack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor, constant: -4),
      scrollView.heightAnchor.constraint(equalToConstant: 156),
    ])
    for theme in QiziColorTheme.allCases {
      let card = ThemeCardView(theme: theme)
      card.onTap = { [weak self] in
        guard let self else { return }
        viewModel.qiziColorTheme = theme
        refreshThemeSelection()
      }
      themeCards[theme] = card
      cardStack.addArrangedSubview(card)
    }

    let footerLabel = UILabel()
    footerLabel.text = "主题决定首选候选词颜色和发送键颜色, 预览跟随当前深浅模式, 深色模式自动换一档。"
    footerLabel.font = SettingsAppearance.sectionFont
    footerLabel.adjustsFontForContentSizeCategory = true
    footerLabel.textColor = SettingsAppearance.ink3
    footerLabel.numberOfLines = 0

    let section = UIStackView(arrangedSubviews: [titleLabel, scrollView, footerLabel])
    section.axis = .vertical
    section.spacing = 8
    section.setCustomSpacing(10, after: scrollView)
    return section
  }

  private func refreshThemeSelection() {
    let selected = viewModel.qiziColorTheme
    let dark = traitCollection.userInterfaceStyle == .dark
    for (theme, card) in themeCards {
      card.apply(dark: dark, selected: theme == selected)
    }
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    // 色卡是静态色值 (浅/深各一档), 系统深浅切换时重刷预览,
    // 让它永远预览「现在这个模式下键盘长什么样」。
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      refreshThemeSelection()
    }
  }
}

/// 配色色卡 (build-114 反馈重做): 一张迷你键盘——画布底、
/// 首选候选胶囊 (主题色字) + 次选、键帽行、空格 + 发送键
/// (主题色底), 名字在卡底。选中 = 主题色描边 + 右上角勾徽,
/// 不只靠颜色 (accessibility.md › Vision)。卡宽 140, 横滑
/// 一屏露 2 张半, 7 个方案不再占满整屏行高。
private class ThemeCardView: UIControl {
  var onTap: (() -> Void)?

  private let theme: QiziColorTheme
  private var isSelectedCard = false
  private var isDark = false

  private let candidateCapsule = UILabel()
  private let candidateSecondary = UILabel()
  private var keyLabels: [UILabel] = []
  private let spaceLabel = UILabel()
  private let sendLabel = UILabel()
  private let nameLabel = UILabel()
  private let checkBadge = UIView()
  private let checkImage = UIImageView(image: UIImage(
    systemName: "checkmark",
    withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)))

  init(theme: QiziColorTheme) {
    self.theme = theme
    super.init(frame: .zero)
    layer.cornerRadius = 20
    layer.cornerCurve = .continuous
    clipsToBounds = true
    widthAnchor.constraint(equalToConstant: 140).isActive = true

    // 候选行: 首选胶囊 + 次选纯文字 (与键盘候选栏一致)。
    candidateCapsule.text = "生效吧"
    candidateCapsule.font = .systemFont(ofSize: 13, weight: .semibold)
    candidateCapsule.textAlignment = .center
    candidateCapsule.layer.cornerRadius = 13
    candidateCapsule.layer.cornerCurve = .continuous
    candidateCapsule.clipsToBounds = true
    candidateCapsule.heightAnchor.constraint(equalToConstant: 26).isActive = true
    candidateCapsule.widthAnchor.constraint(equalToConstant: 56).isActive = true

    candidateSecondary.text = "生效"
    candidateSecondary.font = .systemFont(ofSize: 13)

    let candidateRow = UIStackView(arrangedSubviews: [candidateCapsule, candidateSecondary])
    candidateRow.axis = .horizontal
    candidateRow.alignment = .center
    candidateRow.spacing = 8

    // 键帽行
    let keyRow = UIStackView()
    keyRow.axis = .horizontal
    keyRow.spacing = 5
    keyRow.distribution = .fillEqually
    for text in ["ABC", "DEF", "GHI"] {
      let key = makeMiniKey(text: text, fontSize: 11, weight: QiziTheme.keyLabelWeight)
      keyLabels.append(key)
      keyRow.addArrangedSubview(key)
    }
    keyRow.heightAnchor.constraint(equalToConstant: 28).isActive = true

    // 底行: 空格 + 发送 (主题色)
    spaceLabel.text = "空格"
    spaceLabel.font = .systemFont(ofSize: 11)
    spaceLabel.textAlignment = .center
    spaceLabel.layer.cornerRadius = 8
    spaceLabel.layer.cornerCurve = .continuous
    spaceLabel.clipsToBounds = true

    sendLabel.text = "发送"
    sendLabel.font = .systemFont(ofSize: 12, weight: QiziTheme.emphasizedKeyLabelWeight)
    sendLabel.textAlignment = .center
    sendLabel.layer.cornerRadius = 8
    sendLabel.layer.cornerCurve = .continuous
    sendLabel.clipsToBounds = true
    sendLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true

    let bottomRow = UIStackView(arrangedSubviews: [spaceLabel, sendLabel])
    bottomRow.axis = .horizontal
    bottomRow.spacing = 5
    bottomRow.heightAnchor.constraint(equalToConstant: 28).isActive = true

    // 名字行: 主题名 + 强调色点 (个性化识别, 不只靠预览色)
    nameLabel.text = theme.displayName
    nameLabel.font = SettingsAppearance.scaledFont(ofSize: 15, weight: .medium)
    nameLabel.adjustsFontForContentSizeCategory = true
    let nameRow = UIStackView(arrangedSubviews: [nameLabel])
    nameRow.axis = .horizontal
    nameRow.alignment = .center

    let stack = UIStackView(arrangedSubviews: [candidateRow, keyRow, bottomRow, nameRow])
    stack.axis = .vertical
    stack.spacing = 7
    stack.setCustomSpacing(10, after: bottomRow)
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
    ])

    // 勾徽: 选中才显, 固定右上角不占布局。
    checkBadge.layer.cornerRadius = 11
    checkBadge.clipsToBounds = true
    checkBadge.isUserInteractionEnabled = false
    checkBadge.translatesAutoresizingMaskIntoConstraints = false
    checkImage.contentMode = .scaleAspectFit
    checkImage.translatesAutoresizingMaskIntoConstraints = false
    checkBadge.addSubview(checkImage)
    addSubview(checkBadge)
    NSLayoutConstraint.activate([
      checkBadge.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      checkBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      checkBadge.widthAnchor.constraint(equalToConstant: 22),
      checkBadge.heightAnchor.constraint(equalToConstant: 22),
      checkImage.centerXAnchor.constraint(equalTo: checkBadge.centerXAnchor),
      checkImage.centerYAnchor.constraint(equalTo: checkBadge.centerYAnchor),
    ])

    accessibilityLabel = "键盘配色 \(theme.displayName)"
    accessibilityTraits = .button
    addTarget(self, action: #selector(tapped), for: .touchUpInside)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func makeMiniKey(text: String, fontSize: CGFloat, weight: UIFont.Weight) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .systemFont(ofSize: fontSize, weight: weight)
    label.textAlignment = .center
    label.layer.cornerRadius = 8
    label.layer.cornerCurve = .continuous
    label.clipsToBounds = true
    return label
  }

  /// 按当前深浅 + 选中态刷全部色值 (静态色, trait 变化时重刷)。
  func apply(dark: Bool, selected: Bool) {
    isDark = dark
    isSelectedCard = selected
    let accent = theme.accentColor(dark: dark)
    backgroundColor = QiziTheme.canvas(dark: dark)
    candidateCapsule.backgroundColor = QiziTheme.firstCandidateCapsule(dark: dark)
    candidateCapsule.textColor = accent
    candidateSecondary.textColor = QiziTheme.ink2(dark: dark)
    for key in keyLabels {
      key.backgroundColor = QiziTheme.key(dark: dark)
      key.textColor = QiziTheme.ink(dark: dark)
    }
    spaceLabel.backgroundColor = QiziTheme.key(dark: dark)
    spaceLabel.textColor = QiziTheme.ink3(dark: dark)
    sendLabel.backgroundColor = accent
    sendLabel.textColor = theme.sendKeyTextColor(dark: dark)
    nameLabel.textColor = QiziTheme.ink(dark: dark)
    nameLabel.font = SettingsAppearance.scaledFont(
      ofSize: 15, weight: selected ? .semibold : .medium)
    checkBadge.backgroundColor = accent
    checkImage.tintColor = theme.sendKeyTextColor(dark: dark)
    checkBadge.isHidden = !selected
    layer.borderWidth = selected ? 2.5 : 1
    layer.borderColor = (selected ? accent : QiziTheme.hairline(dark: dark)).cgColor
    accessibilityTraits = selected ? [.button, .selected] : .button
    accessibilityValue = selected ? "已选" : nil
  }

  @objc private func tapped() {
    QiziMotion.pressBounce(self)
    onTap?()
  }

  override var isHighlighted: Bool {
    didSet {
      alpha = isHighlighted ? 0.85 : 1
    }
  }
}

/// 触感详细设置行 (栖字自有排版): 标题行 (触感 + 当前
/// 档位词 + 低调的「恢复档位」), 预设分段 (弱/适中/强/
/// 自定义), 2D 盘 (横轴柔和→清脆 = 锐度, 纵轴轻→重 =
/// 强度, 圆点可拖可点), 测试按钮。选预设/拖动落定即
/// 保存档案并震一下预览; 未保存过时圆点停在「适中」
/// 落点但不生效, 键盘仍用上方强度档位。
private class HapticDetailRowView: UIView {
  private var profile: QiziHapticProfile
  private var isSaved: Bool

  private let valueLabel = UILabel()
  private let resetButton = UIButton(type: .system)
  private let hintLabel = UILabel()
  private var presetButtons: [QiziHapticPreset: UIButton] = [:]
  private let padView = UIView()
  private let dotView = UIView()
  private var dotCenterX: NSLayoutConstraint?
  private var dotCenterY: NSLayoutConstraint?
  private var lastPreviewAt: TimeInterval = 0

  override init(frame: CGRect) {
    if let current = QiziHapticProfile.current {
      profile = current
      isSaved = true
    } else {
      let point = QiziHapticPreset.medium.point!
      profile = QiziHapticProfile(
        intensity: point.intensity, sharpness: point.sharpness, preset: .medium)
      isSaved = false
    }
    super.init(frame: frame)
    setupView()
    refresh()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupView() {
    let titleLabel = UILabel()
    titleLabel.text = "触感"
    titleLabel.font = SettingsAppearance.rowTitleFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink

    valueLabel.font = SettingsAppearance.rowSecondaryFont
    valueLabel.adjustsFontForContentSizeCategory = true
    valueLabel.textColor = SettingsAppearance.ink4

    resetButton.setTitle("恢复档位", for: .normal)
    resetButton.titleLabel?.font = SettingsAppearance.sectionFont
    resetButton.setTitleColor(SettingsAppearance.ink3, for: .normal)
    resetButton.accessibilityLabel = "清除触感档案, 恢复使用震动强度档位"
    resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)

    let titleRow = UIStackView(arrangedSubviews: [titleLabel, valueLabel, resetButton])
    titleRow.axis = .horizontal
    titleRow.alignment = .center
    titleRow.spacing = 8
    valueLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

    // 预设分段: 胶囊轨道 + 选中墨盘 (与全设置页同一语言)。
    let segmentTrack = UIView()
    segmentTrack.backgroundColor = SettingsAppearance.glassCapsuleColor
    segmentTrack.layer.borderWidth = 1
    segmentTrack.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
    segmentTrack.layer.cornerRadius = 14
    segmentTrack.layer.cornerCurve = .continuous
    let segmentStack = UIStackView()
    segmentStack.axis = .horizontal
    segmentStack.distribution = .fillEqually
    segmentStack.spacing = 3
    segmentStack.translatesAutoresizingMaskIntoConstraints = false
    segmentTrack.addSubview(segmentStack)
    NSLayoutConstraint.activate([
      segmentStack.topAnchor.constraint(equalTo: segmentTrack.topAnchor, constant: 3),
      segmentStack.bottomAnchor.constraint(equalTo: segmentTrack.bottomAnchor, constant: -3),
      segmentStack.leadingAnchor.constraint(equalTo: segmentTrack.leadingAnchor, constant: 3),
      segmentStack.trailingAnchor.constraint(equalTo: segmentTrack.trailingAnchor, constant: -3),
      segmentTrack.heightAnchor.constraint(equalToConstant: 40),
    ])
    for preset in QiziHapticPreset.allCases {
      let button = UIButton(type: .system)
      button.setTitle(preset.title, for: .normal)
      button.titleLabel?.font = SettingsAppearance.scaledFont(ofSize: 14, weight: .medium)
      button.layer.cornerRadius = 11
      button.layer.cornerCurve = .continuous
      button.accessibilityLabel = "触感预设 \(preset.title)"
      button.addAction(UIAction { [weak self] _ in
        self?.presetTapped(preset)
      }, for: .touchUpInside)
      presetButtons[preset] = button
      segmentStack.addArrangedSubview(button)
    }

    setupPad()

    hintLabel.font = SettingsAppearance.sectionFont
    hintLabel.adjustsFontForContentSizeCategory = true
    hintLabel.textColor = SettingsAppearance.ink3
    hintLabel.numberOfLines = 0

    var testConfiguration = UIButton.Configuration.plain()
    testConfiguration.title = "点击测试震动"
    testConfiguration.baseForegroundColor = SettingsAppearance.ink
    testConfiguration.titleTextAttributesTransformer =
      UIConfigurationTextAttributesTransformer { attributes in
        var attributes = attributes
        attributes.font = SettingsAppearance.rowTitleFont
        return attributes
      }
    let testButton = UIButton(configuration: testConfiguration)
    testButton.backgroundColor = SettingsAppearance.glassCapsuleColor
    testButton.layer.borderWidth = 1
    testButton.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
    testButton.layer.cornerRadius = 14
    testButton.layer.cornerCurve = .continuous
    testButton.clipsToBounds = true
    testButton.heightAnchor.constraint(equalToConstant: 46).isActive = true
    testButton.addTarget(self, action: #selector(testTapped), for: .touchUpInside)

    let stack = UIStackView(arrangedSubviews: [
      titleRow, segmentTrack, padView, hintLabel, testButton,
    ])
    stack.axis = .vertical
    stack.spacing = 12
    stack.isLayoutMarginsRelativeArrangement = true
    stack.layoutMargins = UIEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
  }

  /// 2D 盘: 胶囊底 + 十字发丝线 + 四边轴标签 + 墨色圆点。
  /// 圆点位置即档案 (x = 锐度, y 反向 = 强度)。
  private func setupPad() {
    // 触感盘是本页的玻璃面: 半透明胶囊底 + 高光描边,
    // 圆点墨盘压在上面 (与分段选中态同一语言)。
    padView.backgroundColor = SettingsAppearance.glassCapsuleColor
    padView.layer.borderWidth = 1
    padView.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
    padView.layer.cornerRadius = 20
    padView.layer.cornerCurve = .continuous
    padView.clipsToBounds = true
    padView.heightAnchor.constraint(equalToConstant: 176).isActive = true
    padView.isAccessibilityElement = true
    padView.accessibilityLabel = "触感盘, 横轴柔和到清脆, 纵轴轻到重"

    let verticalLine = UIView()
    verticalLine.backgroundColor = SettingsAppearance.hairline
    let horizontalLine = UIView()
    horizontalLine.backgroundColor = SettingsAppearance.hairline
    for line in [verticalLine, horizontalLine] {
      line.translatesAutoresizingMaskIntoConstraints = false
      padView.addSubview(line)
    }
    NSLayoutConstraint.activate([
      verticalLine.centerXAnchor.constraint(equalTo: padView.centerXAnchor),
      verticalLine.topAnchor.constraint(equalTo: padView.topAnchor, constant: 18),
      verticalLine.bottomAnchor.constraint(equalTo: padView.bottomAnchor, constant: -18),
      verticalLine.widthAnchor.constraint(equalToConstant: 1),
      horizontalLine.centerYAnchor.constraint(equalTo: padView.centerYAnchor),
      horizontalLine.leadingAnchor.constraint(equalTo: padView.leadingAnchor, constant: 18),
      horizontalLine.trailingAnchor.constraint(equalTo: padView.trailingAnchor, constant: -18),
      horizontalLine.heightAnchor.constraint(equalToConstant: 1),
    ])

    func axisLabel(_ text: String) -> UILabel {
      let label = UILabel()
      label.text = text
      label.font = SettingsAppearance.sectionFont
      label.adjustsFontForContentSizeCategory = true
      label.textColor = SettingsAppearance.ink3
      label.translatesAutoresizingMaskIntoConstraints = false
      padView.addSubview(label)
      return label
    }
    let heavy = axisLabel("重")
    let light = axisLabel("轻")
    let soft = axisLabel("柔和")
    let crisp = axisLabel("清脆")
    NSLayoutConstraint.activate([
      heavy.topAnchor.constraint(equalTo: padView.topAnchor, constant: 8),
      heavy.centerXAnchor.constraint(equalTo: padView.centerXAnchor),
      light.bottomAnchor.constraint(equalTo: padView.bottomAnchor, constant: -8),
      light.centerXAnchor.constraint(equalTo: padView.centerXAnchor),
      soft.leadingAnchor.constraint(equalTo: padView.leadingAnchor, constant: 12),
      soft.centerYAnchor.constraint(equalTo: padView.centerYAnchor),
      crisp.trailingAnchor.constraint(equalTo: padView.trailingAnchor, constant: -12),
      crisp.centerYAnchor.constraint(equalTo: padView.centerYAnchor),
    ])

    dotView.backgroundColor = SettingsAppearance.ink
    dotView.layer.cornerRadius = 15
    dotView.layer.borderWidth = 3
    dotView.layer.borderColor = SettingsAppearance.cardBackgroundColor.cgColor
    dotView.layer.shadowColor = UIColor.black.cgColor
    dotView.layer.shadowOpacity = 0.18
    dotView.layer.shadowRadius = 6
    dotView.layer.shadowOffset = CGSize(width: 0, height: 2)
    dotView.translatesAutoresizingMaskIntoConstraints = false
    dotView.isUserInteractionEnabled = false
    padView.addSubview(dotView)
    dotCenterX = dotView.centerXAnchor.constraint(equalTo: padView.leadingAnchor)
    dotCenterY = dotView.centerYAnchor.constraint(equalTo: padView.topAnchor)
    NSLayoutConstraint.activate([
      dotView.widthAnchor.constraint(equalToConstant: 30),
      dotView.heightAnchor.constraint(equalToConstant: 30),
      dotCenterX!, dotCenterY!,
    ])

    let pan = UIPanGestureRecognizer(target: self, action: #selector(padPanned(_:)))
    padView.addGestureRecognizer(pan)
    let tap = UITapGestureRecognizer(target: self, action: #selector(padTapped(_:)))
    padView.addGestureRecognizer(tap)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    positionDot()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      dotView.layer.borderColor = SettingsAppearance.cardBackgroundColor.cgColor
      refresh()
    }
  }

  /// 圆点可达区内缩 26pt, 不压轴标签; 档案值与位置线性对应。
  private func positionDot() {
    let inset: CGFloat = 26
    let width = max(1, padView.bounds.width - inset * 2)
    let height = max(1, padView.bounds.height - inset * 2)
    dotCenterX?.constant = inset + width * CGFloat(profile.sharpness)
    dotCenterY?.constant = inset + height * CGFloat(1 - profile.intensity)
  }

  private func updateProfile(from location: CGPoint) {
    let inset: CGFloat = 26
    let width = max(1, padView.bounds.width - inset * 2)
    let height = max(1, padView.bounds.height - inset * 2)
    let sharpness = min(1, max(0, Double((location.x - inset) / width)))
    let intensity = min(1, max(0, Double(1 - (location.y - inset) / height)))
    profile = QiziHapticProfile(
      intensity: intensity, sharpness: sharpness, preset: .custom)
    positionDot()
    refresh()
  }

  @objc private func padPanned(_ gesture: UIPanGestureRecognizer) {
    updateProfile(from: gesture.location(in: padView))
    switch gesture.state {
    case .changed:
      // 拖动中节流预览 (约 6 次/秒), 手感跟着圆点走,
      // 不每帧打一发震动把引擎打满。
      let now = CACurrentMediaTime()
      if now - lastPreviewAt > 0.16 {
        lastPreviewAt = now
        profile.play()
      }
    case .ended, .cancelled:
      commit()
    default:
      break
    }
  }

  @objc private func padTapped(_ gesture: UITapGestureRecognizer) {
    updateProfile(from: gesture.location(in: padView))
    commit()
  }

  private func presetTapped(_ preset: QiziHapticPreset) {
    if let point = preset.point {
      profile = QiziHapticProfile(
        intensity: point.intensity, sharpness: point.sharpness, preset: preset)
      positionDot()
    } else {
      // 自定义: 保留当前圆点位置, 只改归属。
      profile.preset = .custom
    }
    commit()
  }

  /// 保存 + 预览震一下 + 刷新选中态。
  private func commit() {
    profile.save()
    isSaved = true
    profile.play()
    refresh()
  }

  @objc private func testTapped() {
    // 测试震当前圆点位置; 还没保存过时先落盘,
    // 免得测完离开页面档案没生效。
    if !isSaved {
      profile.save()
      isSaved = true
      refresh()
    }
    profile.play()
  }

  @objc private func resetTapped() {
    QiziHapticProfile.clear()
    isSaved = false
    let point = QiziHapticPreset.medium.point!
    profile = QiziHapticProfile(
      intensity: point.intensity, sharpness: point.sharpness, preset: .medium)
    positionDot()
    refresh()
  }

  private func refresh() {
    valueLabel.text = isSaved ? profile.preset.title : "未设置"
    resetButton.isHidden = !isSaved
    hintLabel.text = isSaved
      ? "键盘按键按圆点位置震动: 越靠上越重, 越靠右越清脆。上方强度档位作回落。"
      : "选预设或拖动圆点后生效; 未设置时键盘用上方震动强度档位。"
    for (preset, button) in presetButtons {
      let selected = isSaved && profile.preset == preset
      button.backgroundColor = selected
        ? SettingsAppearance.selectedTintBackgroundColor : .clear
      button.setTitleColor(
        selected ? SettingsAppearance.selectedTintIconColor : SettingsAppearance.ink2,
        for: .normal)
      button.accessibilityTraits = selected ? [.button, .selected] : .button
    }
    padView.accessibilityValue =
      "强度 \(Int((profile.intensity * 100).rounded()))%, 锐度 \(Int((profile.sharpness * 100).rounded()))%"
  }

  // VoiceOver 上下调节改强度 (锐度保持), 与拖动同一落盘路径。
  override func accessibilityIncrement() {
    profile.intensity = min(1, profile.intensity + 0.1)
    profile.preset = .custom
    positionDot()
    commit()
  }

  override func accessibilityDecrement() {
    profile.intensity = max(0, profile.intensity - 0.1)
    profile.preset = .custom
    positionDot()
    commit()
  }
}
