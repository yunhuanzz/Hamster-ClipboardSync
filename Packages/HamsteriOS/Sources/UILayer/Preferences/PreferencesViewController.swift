//
//  PreferencesViewController.swift
//  Hamster
//
//  「偏好设置」页 (build-100 反馈 PART B, 首页卡片落地页):
//  键盘高度 / 候选词字体大小 / 按键声音 / 震动反馈+强度 /
//  键盘配色主题。原「布局和显示」其余项与原「按键效果」页已删,
//  只留这里这一处。美术与全设置页统一: 冷灰画布、白卡大圆角、
//  宽松行距 (settings.md › 一页只放常用项; sliders.md/toggles.md
//  的自绘控件 QiziSteppedSlider/QiziToggle)。滑杆全部离散
//  档位: 刻度下带档位词 (标准/适中…), 右侧也显示档位词,
//  不再显示 20 / 100% 这类数字。
//  行数据与配置写入在 PreferencesViewModel。
//

import HamsterKeyboardKit
import HamsterUIKit
import UIKit

public class PreferencesViewController: NibLessViewController {
  private let preferencesViewModel: PreferencesViewModel

  init(preferencesViewModel: PreferencesViewModel) {
    self.preferencesViewModel = preferencesViewModel
    super.init()
  }

  override public func loadView() {
    title = "偏好设置"
    view = PreferencesRootView(preferencesViewModel: preferencesViewModel)
  }
}

private class PreferencesRootView: NibLessView {
  private let viewModel: PreferencesViewModel

  private var themeRows: [QiziColorTheme: ThemeRowView] = [:]
  private var candidatePreviewLabel: UILabel?
  private var hapticSliderRow: UIView?
  private var lastHapticIntensity: Int

  init(frame: CGRect = .zero, preferencesViewModel: PreferencesViewModel) {
    self.viewModel = preferencesViewModel
    self.lastHapticIntensity = preferencesViewModel.hapticFeedbackIntensity
    super.init(frame: frame)
    setupView()
  }

  private func setupView() {
    backgroundColor = SettingsAppearance.pageBackgroundColor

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
      title: "按键效果",
      footer: "开启震动需要为键盘开启「完全访问权限」。",
      rows: [makeKeySoundsRow(), makeHapticRow(), makeHapticIntensityRow()]))
    stack.addArrangedSubview(makeSection(
      title: "键盘配色",
      footer: "主题决定首选候选词颜色和发送键颜色, 深色模式自动换一档。",
      rows: QiziColorTheme.allCases.map { makeThemeRow($0) }))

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
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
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

  /// 档位滑块行: 标题+当前档位词一行, 全宽档位滑块一行
  /// (刻度下自带每档标签), 可选预览一行。已存数值吸附到
  /// 最近档显示, 用户变档才按档位值回调写回。
  private func makeSteppedSliderRow(
    title: String,
    steps: [QiziSliderStep],
    currentValue: Double,
    preview: UIView? = nil,
    onChange: @escaping (QiziSliderStep, UILabel) -> Void
  ) -> UIView {
    let valueLabel = makeValueLabel()
    let titleRow = UIStackView(arrangedSubviews: [makeTitleLabel(title), valueLabel])
    titleRow.axis = .horizontal
    titleRow.alignment = .center
    titleRow.spacing = 8

    let slider = QiziSteppedSlider()
    slider.steps = steps
    slider.selectNearestValue(currentValue)
    valueLabel.text = slider.selectedStep?.label
    slider.accessibilityLabel = title
    slider.heightAnchor.constraint(equalToConstant: 52).isActive = true
    slider.addAction(UIAction { [weak slider] _ in
      guard let slider, let step = slider.selectedStep else { return }
      valueLabel.text = step.label
      onChange(step, valueLabel)
    }, for: .valueChanged)

    var arranged: [UIView] = [titleRow, slider]
    if let preview {
      arranged.append(preview)
    }
    let row = UIStackView(arrangedSubviews: arranged)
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
    // 预览字号与吸附后的档位一致 (旧存值 19 显示「标准」20)。
    let steps: [QiziSliderStep] = [
      .init(value: 16, label: "小"),
      .init(value: 18, label: "较小"),
      .init(value: 20, label: "标准"),
      .init(value: 22, label: "较大"),
      .init(value: 24, label: "大"),
    ]
    // 与 QiziSteppedSlider.selectNearestValue 同规则: 等距取较大档。
    var snappedSize = steps[0].value
    for step in steps where abs(step.value - viewModel.candidateFontSize)
      <= abs(snappedSize - viewModel.candidateFontSize) {
      snappedSize = step.value
    }
    let preview = UILabel()
    preview.text = "生效吧  生效  升效"
    preview.textColor = SettingsAppearance.ink
    preview.font = .systemFont(ofSize: CGFloat(snappedSize))
    preview.adjustsFontSizeToFitWidth = true
    preview.minimumScaleFactor = 0.7
    candidatePreviewLabel = preview

    // 档位值是候选字号 (标准 = 20 默认, 两端对齐量程 16/24)。
    return makeSteppedSliderRow(
      title: "候选词字体大小",
      steps: steps,
      currentValue: viewModel.candidateFontSize,
      preview: preview
    ) { [weak self] step, _ in
      guard let self else { return }
      viewModel.candidateFontSize = step.value
      candidatePreviewLabel?.font = .systemFont(ofSize: CGFloat(step.value))
    }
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

  private func refreshHapticIntensityEnabled() {
    let enabled = viewModel.enableHapticFeedback
    hapticSliderRow?.alpha = enabled ? 1 : 0.4
    hapticSliderRow?.isUserInteractionEnabled = enabled
  }

  // MARK: - 键盘配色

  private func makeThemeRow(_ theme: QiziColorTheme) -> UIView {
    let row = ThemeRowView(theme: theme)
    row.onTap = { [weak self] in
      guard let self else { return }
      viewModel.qiziColorTheme = theme
      refreshThemeSelection()
    }
    themeRows[theme] = row
    return row
  }

  private func refreshThemeSelection() {
    let selected = viewModel.qiziColorTheme
    for (theme, row) in themeRows {
      row.setSelected(theme == selected)
    }
  }
}

/// 主题行 (build-109 反馈重做, 紧凑一行一方案): 名称 +
/// 浅/深两枚预览 chip + 勾选位 (常驻占位, 选中不跳版)。
/// chip 内左「候选」样字 (候选字色) 右「发送」样丸 (发送键
/// 底/字色), 底是该档键盘画布色, 一眼看清两档实际效果。
/// 行高 52 (旧 68), 7 个方案一屏看全大半。
private class ThemeRowView: UIControl {
  var onTap: (() -> Void)?

  private let theme: QiziColorTheme
  private var isSelectedRow = false
  private let nameLabel = UILabel()
  private let checkmarkView: UIImageView = {
    let imageView = UIImageView(image: UIImage(systemName: "checkmark"))
    imageView.tintColor = SettingsAppearance.ink
    imageView.contentMode = .scaleAspectFit
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.widthAnchor.constraint(equalToConstant: 18).isActive = true
    imageView.heightAnchor.constraint(equalToConstant: 18).isActive = true
    return imageView
  }()

  init(theme: QiziColorTheme) {
    self.theme = theme
    super.init(frame: .zero)

    nameLabel.text = theme.displayName
    nameLabel.font = SettingsAppearance.rowTitleFont
    nameLabel.adjustsFontForContentSizeCategory = true
    nameLabel.textColor = SettingsAppearance.ink
    nameLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    let lightPreview = makePreview(dark: false)
    let darkPreview = makePreview(dark: true)

    let row = UIStackView(arrangedSubviews: [
      nameLabel, lightPreview, darkPreview, checkmarkView,
    ])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 10
    row.isUserInteractionEnabled = false
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    // 两枚 chip 等宽平分剩余空间, 名称与勾选位先占位。
    // 约束必须在两枚 chip 进了同一层级之后再激活: 在
    // addSubview 之前激活, UIKit 因无共同祖先抛
    // NSInternalInconsistencyException, 打开偏好设置即闪退
    // (build-109 主题行重做引入, build-112 用户实测)。
    lightPreview.widthAnchor.constraint(equalTo: darkPreview.widthAnchor).isActive = true
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
    ])

    accessibilityLabel = "键盘配色 \(theme.displayName)"
    accessibilityTraits = .button
    addTarget(self, action: #selector(tapped), for: .touchUpInside)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setSelected(_ selected: Bool) {
    isSelectedRow = selected
    // 勾选位常驻: 只切透明度, 选中/取消不引起 chip 宽度跳动。
    checkmarkView.alpha = selected ? 1 : 0
    nameLabel.font = SettingsAppearance.scaledFont(
      ofSize: 16, weight: selected ? .semibold : .regular)
    backgroundColor = selected
      ? SettingsAppearance.capsuleBackgroundColor
      : .clear
    accessibilityTraits = selected ? [.button, .selected] : .button
    accessibilityValue = selected ? "已选" : nil
  }

  @objc private func tapped() {
    QiziMotion.pressBounce(self)
    onTap?()
  }

  override var isHighlighted: Bool {
    didSet {
      if isHighlighted {
        backgroundColor = SettingsAppearance.pressedBackgroundColor
      } else {
        setSelected(isSelectedRow)
      }
    }
  }

  /// 一档预览 chip: 画布底, 左候选样字 (主题色 semibold,
  /// 与键盘首选加粗一致), 右发送样丸 (主题底)。
  private func makePreview(dark: Bool) -> UIView {
    let candidateLabel = UILabel()
    candidateLabel.text = "候选"
    candidateLabel.font = .systemFont(ofSize: 13, weight: .semibold)
    candidateLabel.textColor = theme.accentColor(dark: dark)
    candidateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    let sendLabel = UILabel()
    sendLabel.text = "发送"
    sendLabel.font = .systemFont(ofSize: 11, weight: .medium)
    sendLabel.textColor = theme.sendKeyTextColor(dark: dark)
    sendLabel.backgroundColor = theme.accentColor(dark: dark)
    sendLabel.layer.cornerRadius = 8
    sendLabel.clipsToBounds = true
    sendLabel.textAlignment = .center
    sendLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    NSLayoutConstraint.activate([
      sendLabel.heightAnchor.constraint(equalToConstant: 22),
      sendLabel.widthAnchor.constraint(equalToConstant: 38),
    ])

    let stack = UIStackView(arrangedSubviews: [candidateLabel, sendLabel])
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 6
    stack.isLayoutMarginsRelativeArrangement = true
    stack.layoutMargins = UIEdgeInsets(top: 5, left: 9, bottom: 5, right: 7)
    let container = UIView()
    container.backgroundColor = QiziTheme.canvas(dark: dark)
    container.layer.cornerRadius = 12
    container.layer.cornerCurve = .continuous
    container.clipsToBounds = true
    // 深色 chip 在深色卡片上靠发丝描边辨界, 浅色 chip 同理。
    container.layer.borderWidth = 1
    container.layer.borderColor = QiziTheme.hairline(dark: dark).cgColor
    stack.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: container.topAnchor),
      stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    ])
    return container
  }
}
