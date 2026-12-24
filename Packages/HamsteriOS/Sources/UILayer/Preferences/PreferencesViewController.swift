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
  /// 关于入口在偏好底部, 跳转由容器注入 (走主导航)。
  var onOpenAbout: (() -> Void)?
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
    rootView.onOpenAbout = { [weak self] in self?.onOpenAbout?() }
    view = rootView
  }
}

private class PreferencesRootView: NibLessView, UIColorPickerViewControllerDelegate {
  private let viewModel: PreferencesViewModel

  var onOpenToolbarSettings: (() -> Void)?
  var onOpenAbout: (() -> Void)?

  private var themeSwatches: [ColorSwatchButton] = []
  private var candidateSwatches: [ColorSwatchButton] = []
  private var candidateColorRow: UIView?
  private var candidateFollowToggle: QiziToggle?
  private var themeHexLabel: UILabel?
  private var candidateHexLabel: UILabel?
  private var spectrumIsTheme = true
  private let previewCandidate = UILabel()
  private let previewToolBubble = UIView()
  private let previewToolIcon = UIImageView()
  private let previewSend = UILabel()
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
    stack.addArrangedSubview(makeColorSection())
    stack.addArrangedSubview(makeSection(
      title: "关于", footer: "版本、许可证与开源库。",
      rows: [makeAboutRow()]))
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
    let icon = UIImageView(image: QiziIcons.symbolImage(QiziIcons.customize, size: QiziIcons.toolbarIconSize))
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

  /// 触感行 (默认折叠, 点标题展开预设 + 2D 盘)。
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

  // MARK: - 颜色 (主题色 / 候选词颜色分开设置)

  /// 颜色一节: 预览键盘 (键位配色迷你卡) + 键盘主题色
  /// (8 低饱和色 + 彩虹圆环自定义) + 候选词颜色 (跟随主题色
  /// 开关, 关时同样 8 色 + 彩虹圆环)。改完即时刷新预览,
  /// 键盘重开/重开工具面板即生效 (现读 App Group)。
  private func makeColorSection() -> UIView {
    let titleLabel = UILabel()
    titleLabel.text = "颜色"
    titleLabel.font = SettingsAppearance.sectionFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink3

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
    cardStack.addArrangedSubview(makeColorPreviewRow())
    cardStack.addArrangedSubview(makeHairline())
    cardStack.addArrangedSubview(makeColorPickerRow(isTheme: true))
    cardStack.addArrangedSubview(makeHairline())
    cardStack.addArrangedSubview(makeCandidateFollowRow())
    candidateColorRow = makeColorPickerRow(isTheme: false)
    cardStack.addArrangedSubview(candidateColorRow!)

    let footerLabel = UILabel()
    footerLabel.text = "主题色决定工具面板开关态、档位徽标和发送键; 候选词颜色决定首选候选高亮。点彩虹圆环可自定义任意颜色, 深色模式自动提亮一档。"
    footerLabel.font = SettingsAppearance.sectionFont
    footerLabel.adjustsFontForContentSizeCategory = true
    footerLabel.textColor = SettingsAppearance.ink3
    footerLabel.numberOfLines = 0

    let section = UIStackView(arrangedSubviews: [titleLabel, card, footerLabel])
    section.axis = .vertical
    section.spacing = 8
    section.setCustomSpacing(10, after: card)
    refreshColorUI()
    return section
  }

  /// 颜色迷你预览: 只留三样真正受颜色影响的元素——
  /// 首选候选胶囊「栖字输入法」(候选色) + 工具方形泡
  /// (主题浅调 + 线图标, 与工具菜单开关态同款) + 发送键
  /// (主题色)。不再堆次选/档位徽标/键帽行/工具名标签,
  /// 一行看清两种颜色落在哪。
  private func makeColorPreviewRow() -> UIView {
    previewCandidate.text = "栖字输入法"
    previewCandidate.font = .systemFont(ofSize: 15, weight: .semibold)
    previewCandidate.textAlignment = .center
    previewCandidate.layer.cornerRadius = 18
    previewCandidate.layer.cornerCurve = .continuous
    previewCandidate.clipsToBounds = true
    previewCandidate.widthAnchor.constraint(equalToConstant: 104).isActive = true
    previewCandidate.heightAnchor.constraint(equalToConstant: 36).isActive = true

    previewToolBubble.layer.cornerRadius = 12
    previewToolBubble.layer.cornerCurve = .continuous
    previewToolBubble.clipsToBounds = true
    previewToolBubble.widthAnchor.constraint(equalToConstant: 40).isActive = true
    previewToolBubble.heightAnchor.constraint(equalToConstant: 40).isActive = true
    previewToolIcon.image = QiziIcons.symbolImage(QiziIcons.keySound, size: QiziIcons.toolbarIconSize)
    previewToolIcon.contentMode = .scaleAspectFit
    previewToolIcon.translatesAutoresizingMaskIntoConstraints = false
    previewToolBubble.addSubview(previewToolIcon)
    NSLayoutConstraint.activate([
      previewToolIcon.centerXAnchor.constraint(
        equalTo: previewToolBubble.centerXAnchor),
      previewToolIcon.centerYAnchor.constraint(
        equalTo: previewToolBubble.centerYAnchor),
    ])

    previewSend.text = "发送"
    previewSend.font = .systemFont(
      ofSize: 14, weight: QiziTheme.emphasizedKeyLabelWeight)
    previewSend.textAlignment = .center
    previewSend.layer.cornerRadius = 12
    previewSend.layer.cornerCurve = .continuous
    previewSend.clipsToBounds = true
    previewSend.widthAnchor.constraint(equalToConstant: 64).isActive = true
    previewSend.heightAnchor.constraint(equalToConstant: 40).isActive = true

    let row = UIStackView(
      arrangedSubviews: [previewCandidate, UIView(), previewToolBubble, previewSend])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 10
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
    row.accessibilityLabel = "颜色预览: 候选词、工具开关态与发送键"
    return row
  }

  /// 一行色板: 标题 + 当前 hex, 下一行 8 色圆 + 彩虹圆环钮。
  private func makeColorPickerRow(isTheme: Bool) -> UIView {
    let title = makeTitleLabel(isTheme ? "键盘主题色" : "候选词颜色")
    let hexLabel = makeValueLabel()
    if isTheme { themeHexLabel = hexLabel } else { candidateHexLabel = hexLabel }
    let titleRow = UIStackView(arrangedSubviews: [title, hexLabel])
    titleRow.axis = .horizontal
    titleRow.alignment = .center
    titleRow.spacing = 8

    let swatchRow = UIStackView()
    swatchRow.axis = .horizontal
    swatchRow.distribution = .fillEqually
    swatchRow.spacing = 8
    for preset in QiziTheme.colorPresets {
      let button = ColorSwatchButton(hex: preset.hex)
      button.accessibilityLabel =
        "\(isTheme ? "主题色" : "候选词颜色") \(preset.name)"
      button.addAction(UIAction { [weak self] _ in
        guard let self else { return }
        if isTheme {
          viewModel.themeColorHex = preset.hex
        } else {
          viewModel.candidateColorHex = preset.hex
        }
        refreshColorUI()
      }, for: .touchUpInside)
      if isTheme {
        themeSwatches.append(button)
      } else {
        candidateSwatches.append(button)
      }
      swatchRow.addArrangedSubview(button)
    }
    let spectrum = SpectrumButton()
    spectrum.accessibilityLabel = isTheme ? "自定义主题色" : "自定义候选词颜色"
    spectrum.addAction(UIAction { [weak self] _ in
      self?.openSpectrumPicker(isTheme: isTheme)
    }, for: .touchUpInside)
    swatchRow.addArrangedSubview(spectrum)
    swatchRow.heightAnchor.constraint(equalToConstant: 36).isActive = true

    let stack = UIStackView(arrangedSubviews: [titleRow, swatchRow])
    stack.axis = .vertical
    stack.spacing = 10
    stack.isLayoutMarginsRelativeArrangement = true
    stack.layoutMargins = UIEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
    return stack
  }

  private func makeCandidateFollowRow() -> UIView {
    let toggle = QiziToggle()
    toggle.setOn(viewModel.candidateColorFollowsTheme, animated: false)
    toggle.accessibilityLabel = "候选词颜色跟随主题色"
    candidateFollowToggle = toggle
    toggle.addAction(UIAction { [weak self, weak toggle] _ in
      guard let self, let toggle else { return }
      viewModel.candidateColorFollowsTheme = toggle.isOn
      refreshColorUI()
    }, for: .valueChanged)
    let row = UIStackView(
      arrangedSubviews: [makeTitleLabel("候选词颜色跟随主题色"), toggle])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 12
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 16, left: 20, bottom: 8, right: 20)
    return row
  }

  /// 系统选色器 (色相/饱和度/亮度 + hex 输入):
  /// 拖动实时保存并刷新预览, 保存走 defaults 单键写,
  /// 不触发全量配置落盘。
  private func openSpectrumPicker(isTheme: Bool) {
    spectrumIsTheme = isTheme
    let picker = UIColorPickerViewController()
    picker.supportsAlpha = false
    picker.title = isTheme ? "键盘主题色" : "候选词颜色"
    let hex = isTheme ? viewModel.themeColorHex : viewModel.candidateColorHex
    if let color = QiziTheme.color(fromHex: hex) {
      picker.selectedColor = color
    }
    picker.delegate = self
    var responder: UIResponder? = self
    while let current = responder, !(current is UIViewController) {
      responder = current.next
    }
    (responder as? UIViewController)?.present(picker, animated: true)
  }

  func colorPickerViewControllerDidSelectColor(
    _ viewController: UIColorPickerViewController
  ) {
    let hex = QiziTheme.hexString(from: viewController.selectedColor)
    if spectrumIsTheme {
      viewModel.themeColorHex = hex
    } else {
      viewModel.candidateColorHex = hex
    }
    refreshColorUI()
  }

  private func refreshColorUI() {
    let dark = traitCollection.userInterfaceStyle == .dark
    let theme = QiziTheme.themeColor(dark: dark)
    let candidate = QiziTheme.candidateColor(dark: dark)
    previewCandidate.backgroundColor = QiziTheme.firstCandidateCapsule(dark: dark)
    previewCandidate.textColor = candidate
    previewToolBubble.backgroundColor = QiziTheme.selectedTintBackground(dark: dark)
    previewToolIcon.tintColor = theme
    previewSend.backgroundColor = theme
    previewSend.textColor = QiziTheme.onColorText(theme)
    themeHexLabel?.text = viewModel.themeColorHex.uppercased()
    candidateHexLabel?.text = viewModel.candidateColorFollowsTheme
      ? "跟随主题色" : viewModel.candidateColorHex.uppercased()
    for swatch in themeSwatches {
      swatch.applySelected(
        swatch.hex.uppercased() == viewModel.themeColorHex.uppercased())
    }
    for swatch in candidateSwatches {
      swatch.applySelected(
        !viewModel.candidateColorFollowsTheme
          && swatch.hex.uppercased() == viewModel.candidateColorHex.uppercased())
    }
    candidateColorRow?.alpha = viewModel.candidateColorFollowsTheme ? 0.35 : 1
    candidateColorRow?.isUserInteractionEnabled =
      !viewModel.candidateColorFollowsTheme
  }

  override func traitCollectionDidChange(
    _ previousTraitCollection: UITraitCollection?
  ) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(
      comparedTo: previousTraitCollection) {
      refreshColorUI()
    }
  }

  // MARK: - 关于 (偏好底部)

  private func makeAboutRow() -> UIView {
    let row = UIControl()
    row.accessibilityLabel = "关于栖字"
    row.accessibilityTraits = .button
    let label = makeTitleLabel("关于栖字")
    let chevron = UIImageView(image: UIImage(
      systemName: "chevron.right",
      withConfiguration: UIImage.SymbolConfiguration(
        pointSize: 13, weight: .semibold)))
    chevron.tintColor = SettingsAppearance.ink4
    chevron.contentMode = .scaleAspectFit
    let stack = UIStackView(arrangedSubviews: [label, UIView(), chevron])
    stack.axis = .horizontal
    stack.alignment = .center
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: row.topAnchor, constant: 18),
      stack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -18),
      stack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -20),
    ])
    row.addAction(UIAction { [weak self] _ in
      self?.onOpenAbout?()
    }, for: .touchUpInside)
    return row
  }
}

/// 色板圆钮: 单元格由 fillEqually 拉宽, 色点本体是内嵌的
/// 等宽高正圆 (宽=高约束 + 上限 32), 永远不被拉成椭圆。
/// 选中加墨色描边 + 白勾 (不只靠颜色)。
private class ColorSwatchButton: UIControl {
  let hex: String
  private let dot = UIView()
  private let check = UIImageView(image: UIImage(
    systemName: "checkmark",
    withConfiguration: UIImage.SymbolConfiguration(
      pointSize: 12, weight: .bold)))

  init(hex: String) {
    self.hex = hex
    super.init(frame: .zero)
    dot.backgroundColor = QiziTheme.color(fromHex: hex)
    dot.layer.cornerCurve = .continuous
    dot.isUserInteractionEnabled = false
    dot.translatesAutoresizingMaskIntoConstraints = false
    addSubview(dot)
    check.tintColor = .white
    check.contentMode = .scaleAspectFit
    check.isHidden = true
    check.translatesAutoresizingMaskIntoConstraints = false
    dot.addSubview(check)
    // 色点正圆: 宽高相等, 尽量填满单元格但不超过 32pt;
    // 单元格更窄时等比缩小, 仍是圆不是椭圆。
    let fillWidth = dot.widthAnchor.constraint(equalTo: widthAnchor)
    fillWidth.priority = UILayoutPriority(750)
    let fillHeight = dot.heightAnchor.constraint(equalTo: heightAnchor)
    fillHeight.priority = UILayoutPriority(750)
    NSLayoutConstraint.activate([
      dot.centerXAnchor.constraint(equalTo: centerXAnchor),
      dot.centerYAnchor.constraint(equalTo: centerYAnchor),
      dot.widthAnchor.constraint(equalTo: dot.heightAnchor),
      dot.widthAnchor.constraint(lessThanOrEqualToConstant: 32),
      dot.heightAnchor.constraint(lessThanOrEqualToConstant: 32),
      fillWidth, fillHeight,
      check.centerXAnchor.constraint(equalTo: dot.centerXAnchor),
      check.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
    ])
    accessibilityTraits = .button
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func applySelected(_ selected: Bool) {
    check.isHidden = !selected
    dot.layer.borderWidth = selected ? 2.5 : 0
    dot.layer.borderColor = SettingsAppearance.ink.cgColor
    accessibilityTraits = selected ? [.button, .selected] : .button
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    dot.layer.cornerRadius = dot.bounds.width / 2
  }
}

/// 自定义色钮: 彩虹圆环图标 (无文字), 打开系统选色器。
/// 环本体与色点同尺寸的等宽高正圆, 锥形渐变 + 环形遮罩,
/// 中心透出卡面, 一眼是「选任意颜色」而不是又一个色点。
private class SpectrumButton: UIControl {
  private let ring = UIView()
  private let gradient = CAGradientLayer()
  private let ringMask = CAShapeLayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    gradient.type = .conic
    gradient.colors = [
      UIColor.systemRed.cgColor, UIColor.systemOrange.cgColor,
      UIColor.systemYellow.cgColor, UIColor.systemGreen.cgColor,
      UIColor.systemTeal.cgColor, UIColor.systemBlue.cgColor,
      UIColor.systemPurple.cgColor, UIColor.systemRed.cgColor,
    ]
    gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
    gradient.endPoint = CGPoint(x: 0.5, y: 0)
    ring.isUserInteractionEnabled = false
    ring.translatesAutoresizingMaskIntoConstraints = false
    ring.layer.addSublayer(gradient)
    ring.layer.mask = ringMask
    addSubview(ring)
    let fillWidth = ring.widthAnchor.constraint(equalTo: widthAnchor)
    fillWidth.priority = UILayoutPriority(750)
    let fillHeight = ring.heightAnchor.constraint(equalTo: heightAnchor)
    fillHeight.priority = UILayoutPriority(750)
    NSLayoutConstraint.activate([
      ring.centerXAnchor.constraint(equalTo: centerXAnchor),
      ring.centerYAnchor.constraint(equalTo: centerYAnchor),
      ring.widthAnchor.constraint(equalTo: ring.heightAnchor),
      ring.widthAnchor.constraint(lessThanOrEqualToConstant: 32),
      ring.heightAnchor.constraint(lessThanOrEqualToConstant: 32),
      fillWidth, fillHeight,
    ])
    accessibilityTraits = .button
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layoutSubviews() {
    super.layoutSubviews()
    gradient.frame = ring.bounds
    // 环宽约直径 1/6: 与色点同外径, 内圈留白透卡面。
    let lineWidth = max(4, ring.bounds.width / 6)
    ringMask.frame = ring.bounds
    ringMask.path = UIBezierPath(
      ovalIn: ring.bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)).cgPath
    ringMask.fillColor = UIColor.clear.cgColor
    ringMask.strokeColor = UIColor.black.cgColor
    ringMask.lineWidth = lineWidth
  }
}

/// 触感行: 默认折叠, 只显示「触感 + 当前值 + chevron」;
/// 点标题行展开预设分段 + 2D 盘 (横轴柔和→清脆 = 锐度,
/// 纵轴轻→重 = 强度)。选预设/拖动落定即保存并震一下
/// 预览; 未保存过时圆点停在「适中」落点但不生效。
private class HapticDetailRowView: UIView, UIGestureRecognizerDelegate {
  private var profile: QiziHapticProfile
  private var isSaved: Bool

  private let valueLabel = UILabel()
  private let resetButton = UIButton(type: .system)
  private let detailStack = UIStackView()
  private let chevron = UIImageView(image: UIImage(
    systemName: "chevron.down",
    withConfiguration: UIImage.SymbolConfiguration(
      pointSize: 13, weight: .semibold)))
  private var isExpanded = false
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

    chevron.tintColor = SettingsAppearance.ink4
    chevron.contentMode = .scaleAspectFit
    let titleRow = UIStackView(
      arrangedSubviews: [titleLabel, valueLabel, resetButton, chevron])
    titleRow.axis = .horizontal
    titleRow.alignment = .center
    titleRow.spacing = 8
    valueLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
    // 整行标题可点展开/折叠 (恢复档位按钮自己吃触摸)。
    let headerTap = UITapGestureRecognizer(
      target: self, action: #selector(headerTapped))
    headerTap.delegate = self
    titleRow.addGestureRecognizer(headerTap)
    titleRow.isAccessibilityElement = true
    titleRow.accessibilityLabel = "触感"
    titleRow.accessibilityTraits = .button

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

    detailStack.axis = .vertical
    detailStack.spacing = 12
    detailStack.addArrangedSubview(segmentTrack)
    detailStack.addArrangedSubview(padView)
    detailStack.isHidden = true

    let stack = UIStackView(arrangedSubviews: [titleRow, detailStack])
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

  /// 点「恢复档位」不顺带展开/折叠。
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldReceive touch: UITouch
  ) -> Bool {
    touch.view !== resetButton
  }

  @objc private func headerTapped() {
    isExpanded.toggle()
    if isExpanded { detailStack.isHidden = false }
    UIView.animate(withDuration: 0.25) {
      self.detailStack.alpha = self.isExpanded ? 1 : 0
      self.chevron.transform = self.isExpanded
        ? CGAffineTransform(rotationAngle: .pi) : .identity
      self.superview?.layoutIfNeeded()
    } completion: { _ in
      if !self.isExpanded { self.detailStack.isHidden = true }
    }
    if isExpanded { positionDot() }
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
