//
//  PreferencesViewController.swift
//  Hamster
//
//  「偏好设置」页 (build-100 反馈 PART B, 首页卡片落地页):
//  键盘高度 / 候选词字体大小 / 按键声音 / 震动反馈+强度 /
//  键盘配色主题。原「布局和显示」其余项与原「按键效果」页已删,
//  只留这里这一处。美术与全设置页统一: 冷灰画布、白卡大圆角、
//  宽松行距 (settings.md › 一页只放常用项; sliders.md/toggles.md
//  的自绘控件 QiziSlider/QiziToggle, 命中高 44)。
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
      footer: "键盘高度只缩放按键行高, 候选栏不变。候选词字体大小默认 20。",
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

  /// 滑块行: 标题+数值一行, 全宽滑块一行, 可选预览一行。
  private func makeSliderRow(
    title: String,
    valueText: String,
    minimum: Float,
    maximum: Float,
    value: Float,
    preview: UIView? = nil,
    onChange: @escaping (Float, UILabel) -> Void
  ) -> UIView {
    let valueLabel = makeValueLabel()
    valueLabel.text = valueText
    let titleRow = UIStackView(arrangedSubviews: [makeTitleLabel(title), valueLabel])
    titleRow.axis = .horizontal
    titleRow.alignment = .center
    titleRow.spacing = 8

    let slider = QiziSlider()
    slider.minimumValue = minimum
    slider.maximumValue = maximum
    slider.setValue(value, animated: false)
    slider.accessibilityLabel = title
    slider.heightAnchor.constraint(equalToConstant: 44).isActive = true
    slider.addAction(UIAction { [weak slider] _ in
      guard let slider else { return }
      onChange(slider.value, valueLabel)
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
    makeSliderRow(
      title: "键盘高度",
      valueText: "\(Int((viewModel.keyboardHeightScale * 100).rounded()))%",
      minimum: Float(PreferencesViewModel.keyboardHeightScaleRange.lowerBound),
      maximum: Float(PreferencesViewModel.keyboardHeightScaleRange.upperBound),
      value: Float(viewModel.keyboardHeightScale)
    ) { [weak self] rawValue, valueLabel in
      guard let self else { return }
      // 步进 5%: 85/90/…/120, 默认 100%。
      let snapped = (Double(rawValue) / 0.05).rounded() * 0.05
      viewModel.keyboardHeightScale = snapped
      valueLabel.text = "\(Int((viewModel.keyboardHeightScale * 100).rounded()))%"
    }
  }

  private func makeCandidateFontSizeRow() -> UIView {
    let preview = UILabel()
    preview.text = "生效吧  生效  升效"
    preview.textColor = SettingsAppearance.ink
    preview.font = .systemFont(ofSize: CGFloat(viewModel.candidateFontSize))
    preview.adjustsFontSizeToFitWidth = true
    preview.minimumScaleFactor = 0.7
    candidatePreviewLabel = preview

    return makeSliderRow(
      title: "候选词字体大小",
      valueText: "\(Int(viewModel.candidateFontSize.rounded()))",
      minimum: Float(PreferencesViewModel.candidateFontSizeRange.lowerBound),
      maximum: Float(PreferencesViewModel.candidateFontSizeRange.upperBound),
      value: Float(viewModel.candidateFontSize),
      preview: preview
    ) { [weak self] rawValue, valueLabel in
      guard let self else { return }
      let snapped = Double(rawValue).rounded()
      viewModel.candidateFontSize = snapped
      valueLabel.text = "\(Int(viewModel.candidateFontSize.rounded()))"
      candidatePreviewLabel?.font = .systemFont(ofSize: CGFloat(viewModel.candidateFontSize))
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
    let row = makeSliderRow(
      title: "震动强度",
      valueText: viewModel.hapticFeedbackIntensityText,
      minimum: 0,
      maximum: Float(HapticIntensity.allCases.count - 1),
      value: Float(viewModel.hapticFeedbackIntensity)
    ) { [weak self] rawValue, valueLabel in
      guard let self else { return }
      let snapped = Int(Double(rawValue).rounded())
      viewModel.hapticFeedbackIntensity = snapped
      valueLabel.text = viewModel.hapticFeedbackIntensityText
      if snapped != lastHapticIntensity {
        lastHapticIntensity = snapped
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

/// 主题行: 名称 + 浅/深两档预览 (候选字色样字 + 发送键样丸) + 勾选。
private class ThemeRowView: UIControl {
  var onTap: (() -> Void)?

  private let theme: QiziColorTheme
  private let checkmarkView: UIImageView = {
    let imageView = UIImageView(image: UIImage(systemName: "checkmark"))
    imageView.tintColor = SettingsAppearance.ink
    imageView.contentMode = .scaleAspectFit
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.widthAnchor.constraint(equalToConstant: 20).isActive = true
    imageView.heightAnchor.constraint(equalToConstant: 20).isActive = true
    return imageView
  }()

  init(theme: QiziColorTheme) {
    self.theme = theme
    super.init(frame: .zero)

    let nameLabel = UILabel()
    nameLabel.text = theme.displayName
    nameLabel.font = SettingsAppearance.rowTitleFont
    nameLabel.adjustsFontForContentSizeCategory = true
    nameLabel.textColor = SettingsAppearance.ink

    let row = UIStackView(arrangedSubviews: [
      nameLabel,
      makePreview(dark: false),
      makePreview(dark: true),
      checkmarkView,
    ])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 12
    row.isUserInteractionEnabled = false
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: topAnchor, constant: 16),
      row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
      heightAnchor.constraint(greaterThanOrEqualToConstant: 68),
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
    checkmarkView.isHidden = !selected
    accessibilityTraits = selected ? [.button, .selected] : .button
    accessibilityValue = selected ? "已选" : nil
  }

  @objc private func tapped() {
    QiziMotion.pressBounce(self)
    onTap?()
  }

  override var isHighlighted: Bool {
    didSet {
      backgroundColor = isHighlighted ? SettingsAppearance.pressedBackgroundColor : .clear
    }
  }

  /// 一档预览: 画布底小丸, 左候选样字 (主题色), 右发送样丸 (主题底)。
  private func makePreview(dark: Bool) -> UIView {
    let candidateLabel = UILabel()
    candidateLabel.text = "候选"
    candidateLabel.font = .systemFont(ofSize: 15, weight: .medium)
    candidateLabel.textColor = theme.accentColor(dark: dark)

    let sendLabel = UILabel()
    sendLabel.text = " 发送 "
    sendLabel.font = .systemFont(ofSize: 13, weight: .medium)
    sendLabel.textColor = theme.sendKeyTextColor(dark: dark)
    sendLabel.backgroundColor = theme.accentColor(dark: dark)
    sendLabel.layer.cornerRadius = 10
    sendLabel.clipsToBounds = true
    sendLabel.textAlignment = .center
    sendLabel.heightAnchor.constraint(equalToConstant: 28).isActive = true

    let stack = UIStackView(arrangedSubviews: [candidateLabel, sendLabel])
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = 8
    stack.isLayoutMarginsRelativeArrangement = true
    stack.layoutMargins = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
    let container = UIView()
    container.backgroundColor = QiziTheme.canvas(dark: dark)
    container.layer.cornerRadius = 14
    container.clipsToBounds = true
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
