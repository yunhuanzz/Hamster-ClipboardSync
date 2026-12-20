//
//  QiziSettingsControls.swift
//  Hamster
//
//  栖字设置页统一控件与动效 (美术统一, 与键盘同一套 QiziTheme 语言):
//  - QiziMotion: 全设置页共用的弹簧动画参数, 尊重系统「减弱动态效果」。
//  - QiziGlassBackgroundView: 液态玻璃背景。iOS 26 + Xcode 26 SDK
//    编译时用 UIGlassEffect (interactive 时带弹性反馈), 旧系统/
//    旧 SDK 回退到系统材质模糊 + 发丝描边。只用在少数重点表面
//    (预览键盘按钮、布局选择器选中态), 不进列表 cell, 免得
//    大量 effect view 拖慢滚动。
//  - QiziToggle / QiziSegmentedControl / QiziSlider: 替代系统
//    UISwitch / UISegmentedControl / UISlider 的自绘控件,
//    墨色强调 + 弹簧滑动指示, 全设置页共用, 不再各页各样。
//  动画只发生在交互瞬间, 无常驻动画, 性能开销可忽略。
//

import UIKit

// MARK: - 动效

enum QiziMotion {
  /// 标准弹簧: 指示器滑动/开关拨动。
  // 时长收紧 (motion.md › Best practices: 反馈动画简短精确;
  // pro-max style minimal: 200-250ms 微交互): 默认 0.32s。
  static func spring(
    duration: TimeInterval = 0.32,
    damping: CGFloat = 0.86,
    animations: @escaping () -> Void,
    completion: ((Bool) -> Void)? = nil
  ) {
    if UIAccessibility.isReduceMotionEnabled {
      animations()
      completion?(true)
      return
    }
    UIView.animate(
      withDuration: duration,
      delay: 0,
      usingSpringWithDamping: damping,
      initialSpringVelocity: 0,
      options: [.allowUserInteraction, .beginFromCurrentState],
      animations: animations,
      completion: completion)
  }

  /// 按压反馈: 轻微缩小再弹回 (卡片/按钮点按)。
  static func pressBounce(_ view: UIView) {
    guard !UIAccessibility.isReduceMotionEnabled else { return }
    UIView.animate(
      withDuration: 0.10,
      delay: 0,
      options: [.allowUserInteraction, .beginFromCurrentState],
      animations: { view.transform = CGAffineTransform(scaleX: 0.97, y: 0.97) }
    ) { _ in
      spring(duration: 0.32, damping: 0.72) {
        view.transform = .identity
      }
    }
  }
}

// MARK: - 液态玻璃 / 材质回退

/// 玻璃背景层: 铺在内容下面, 自带圆角裁剪。
/// iOS 26 用 UIGlassEffect, 否则系统材质模糊。
final class QiziGlassBackgroundView: UIView {
  private let effectView = UIVisualEffectView(effect: nil)
  private var isInteractiveGlass = false

  init(cornerRadius: CGFloat, interactive: Bool = false) {
    super.init(frame: .zero)
    isInteractiveGlass = interactive
    // 「降低透明度」变化时即时切换玻璃/不透明底
    // (liquid-glass.md › Review checklist 5)。
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(reduceTransparencyChanged),
      name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
      object: nil)
    layer.cornerRadius = cornerRadius
    layer.borderWidth = 1
    layer.borderColor = SettingsAppearance.hairline.cgColor
    clipsToBounds = true
    isUserInteractionEnabled = false

    effectView.frame = bounds
    effectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(effectView)
    applyEffect(interactive: interactive)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    layer.borderColor = SettingsAppearance.hairline
      .resolvedColor(with: traitCollection).cgColor
  }

  @objc private func reduceTransparencyChanged() {
    applyEffect(interactive: isInteractiveGlass)
  }

  private func applyEffect(interactive: Bool) {
    if UIAccessibility.isReduceTransparencyEnabled {
      // 不透明回退: 与设置卡片同色, 不再透出下层内容。
      effectView.effect = nil
      backgroundColor = SettingsAppearance.cardBackgroundColor
      return
    }
    backgroundColor = .clear
    #if compiler(>=6.2)
      if #available(iOS 26.0, *) {
        // 液态玻璃: interactive 时点按有弹性形变与高光。
        let glassEffect = UIGlassEffect()
        glassEffect.isInteractive = interactive
        effectView.effect = glassEffect
        return
      }
    #endif
    // 回退: 系统材质模糊 (深浅自动跟随), 观感接近玻璃的雾面层。
    effectView.effect = UIBlurEffect(style: .systemMaterial)
  }
}

// MARK: - 开关

/// 墨色开关: 胶囊轨道 (开 = 墨色, 关 = 浅灰胶囊) + 白色滑块弹簧滑动。
final class QiziToggle: UIControl {
  private(set) var isOn: Bool = false

  private let trackView: UIView = {
    let view = UIView()
    view.layer.cornerRadius = 16
    // 关态轨道与卡片底对比仅约 1.05:1, 加发丝描边让轨道边界可辨
    // (状态本身靠滑块位置区分, 不只靠颜色: toggles.md › Best practices)。
    view.layer.borderWidth = 1
    view.layer.borderColor = SettingsAppearance.hairline.cgColor
    view.isUserInteractionEnabled = false
    return view
  }()

  private let thumbView: UIView = {
    let view = UIView()
    view.backgroundColor = .white
    view.layer.cornerRadius = 13
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowOpacity = 0.12
    view.layer.shadowRadius = 3
    view.layer.shadowOffset = CGSize(width: 0, height: 1)
    view.isUserInteractionEnabled = false
    return view
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    addSubview(trackView)
    addSubview(thumbView)
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap)))
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
    accessibilityTraits = .button
    refresh(animated: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var intrinsicContentSize: CGSize {
    CGSize(width: 52, height: 32)
  }

  // 视觉 52x32 不变, 命中区扩到 60x44 (accessibility.md › Mobility:
  // 默认 44x44pt); 扩出的部分落在行内边距上, 不与相邻控件重叠。
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    bounds.insetBy(dx: -4, dy: -6).contains(point)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    trackView.frame = bounds
    layoutThumb()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    trackView.layer.borderColor = SettingsAppearance.hairline
      .resolvedColor(with: traitCollection).cgColor
  }

  func setOn(_ on: Bool, animated: Bool) {
    isOn = on
    refresh(animated: animated)
  }

  @objc private func handleTap() {
    isOn.toggle()
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    refresh(animated: true)
    sendActions(for: .valueChanged)
  }

  private func layoutThumb() {
    let thumbSize: CGFloat = 26
    let inset: CGFloat = 3
    let x = isOn ? bounds.width - inset - thumbSize : inset
    thumbView.frame = CGRect(
      x: x,
      y: (bounds.height - thumbSize) / 2,
      width: thumbSize,
      height: thumbSize)
  }

  private func refresh(animated: Bool) {
    accessibilityValue = isOn ? "开启" : "关闭"
    accessibilityTraits = isOn ? [.button, .selected] : .button
    let apply = { [self] in
      trackView.backgroundColor = isOn
        ? SettingsAppearance.switchOnColor
        : SettingsAppearance.capsuleBackgroundColor
      layoutThumb()
    }
    if animated {
      QiziMotion.spring(duration: 0.28, damping: 0.82, animations: apply)
    } else {
      apply()
    }
  }
}

// MARK: - 分段选择

/// 胶囊分段: 浅灰轨道 + 墨色指示块弹簧滑动, 选中段反白字。
final class QiziSegmentedControl: UIControl {
  private(set) var titles: [String] = []
  private(set) var selectedIndex: Int = 0

  private let indicatorView: UIView = {
    let view = UIView()
    view.backgroundColor = SettingsAppearance.ink
    view.layer.cornerRadius = 19
    view.isUserInteractionEnabled = false
    return view
  }()

  private var segmentButtons: [UIButton] = []

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = SettingsAppearance.capsuleBackgroundColor
    layer.cornerRadius = 22
    layer.borderWidth = 1
    layer.borderColor = SettingsAppearance.hairline.cgColor
    addSubview(indicatorView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    layer.borderColor = SettingsAppearance.hairline
      .resolvedColor(with: traitCollection).cgColor
  }

  convenience init(titles: [String]) {
    self.init(frame: .zero)
    setTitles(titles)
  }

  override var intrinsicContentSize: CGSize {
    // 导航栏 titleView 等无显式宽度的场景按标题估宽。
    let titleWidth = titles.reduce(CGFloat(0)) {
      $0 + ($1 as NSString).size(withAttributes: [.font: SettingsAppearance.rowSecondaryFont]).width + 36
    }
    // 高 44 满足默认触控目标 (accessibility.md › Mobility)。
    return CGSize(width: max(120, titleWidth), height: 44)
  }

  func setTitles(_ newTitles: [String]) {
    guard newTitles != titles else { return }
    titles = newTitles
    segmentButtons.forEach { $0.removeFromSuperview() }
    segmentButtons = titles.enumerated().map { index, title in
      let button = UIButton(type: .custom)
      button.setTitle(title, for: .normal)
      button.titleLabel?.font = SettingsAppearance.rowSecondaryFont
      button.titleLabel?.adjustsFontForContentSizeCategory = true
      button.accessibilityLabel = title
      button.tag = index
      button.addTarget(self, action: #selector(segmentTapped(_:)), for: .touchUpInside)
      addSubview(button)
      return button
    }
    selectedIndex = min(selectedIndex, max(0, titles.count - 1))
    setNeedsLayout()
    refreshTitleColors()
  }

  func setSelectedIndex(_ index: Int, animated: Bool) {
    guard titles.indices.contains(index) else { return }
    selectedIndex = index
    refreshTitleColors()
    if animated {
      QiziMotion.spring(duration: 0.32, damping: 0.85) { [self] in
        layoutIndicator()
      }
    } else {
      layoutIndicator()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layoutIndicator()
    guard !segmentButtons.isEmpty else { return }
    let segmentWidth = bounds.width / CGFloat(segmentButtons.count)
    for (index, button) in segmentButtons.enumerated() {
      button.frame = CGRect(
        x: segmentWidth * CGFloat(index), y: 0,
        width: segmentWidth, height: bounds.height)
    }
  }

  @objc private func segmentTapped(_ sender: UIButton) {
    guard sender.tag != selectedIndex else { return }
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    setSelectedIndex(sender.tag, animated: true)
    sendActions(for: .valueChanged)
  }

  private func layoutIndicator() {
    guard !titles.isEmpty, bounds.width > 0 else { return }
    let inset: CGFloat = 3
    let segmentWidth = bounds.width / CGFloat(titles.count)
    indicatorView.frame = CGRect(
      x: segmentWidth * CGFloat(selectedIndex) + inset,
      y: inset,
      width: segmentWidth - inset * 2,
      height: bounds.height - inset * 2)
  }

  private func refreshTitleColors() {
    for (index, button) in segmentButtons.enumerated() {
      let isSelected = index == selectedIndex
      button.setTitleColor(
        isSelected ? SettingsAppearance.onInkTextColor : SettingsAppearance.ink2,
        for: .normal)
      button.titleLabel?.font = SettingsAppearance.scaledFont(
        ofSize: 15, weight: isSelected ? .medium : .regular, textStyle: .subheadline)
      button.accessibilityTraits = isSelected ? [.button, .selected] : .button
    }
  }

}

// MARK: - 滑块

/// 墨色滑块: 浅灰轨道 + 墨色已填充段 + 白色滑块,
/// 拖动时滑块弹簧放大, 点按轨道滑块弹簧滑到点按处。
final class QiziSlider: UIControl {
  var minimumValue: Float = 0
  var maximumValue: Float = 1
  private(set) var value: Float = 0

  private let trackView: UIView = {
    let view = UIView()
    view.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    view.layer.cornerRadius = 4
    view.layer.borderWidth = 1
    view.layer.borderColor = SettingsAppearance.hairline.cgColor
    view.isUserInteractionEnabled = false
    return view
  }()

  private let fillView: UIView = {
    let view = UIView()
    view.backgroundColor = SettingsAppearance.ink
    view.layer.cornerRadius = 4
    view.isUserInteractionEnabled = false
    return view
  }()

  private let thumbView: UIView = {
    let view = UIView()
    view.backgroundColor = .white
    view.layer.cornerRadius = 13
    view.layer.borderWidth = 1
    view.layer.borderColor = SettingsAppearance.hairline.cgColor
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowOpacity = 0.12
    view.layer.shadowRadius = 4
    view.layer.shadowOffset = CGSize(width: 0, height: 1)
    view.isUserInteractionEnabled = false
    return view
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    addSubview(trackView)
    addSubview(fillView)
    addSubview(thumbView)
    let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
    addGestureRecognizer(pan)
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
    accessibilityTraits = .adjustable
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setValue(_ newValue: Float, animated: Bool) {
    value = min(max(newValue, minimumValue), maximumValue)
    accessibilityValue = "\(Int(value.rounded()))"
    if animated {
      QiziMotion.spring(duration: 0.32, damping: 0.88) { [self] in
        layoutTrack()
      }
    } else {
      layoutTrack()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layoutTrack()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    let border = SettingsAppearance.hairline.resolvedColor(with: traitCollection).cgColor
    thumbView.layer.borderColor = border
    trackView.layer.borderColor = border
  }

  private var fraction: CGFloat {
    guard maximumValue > minimumValue else { return 0 }
    return CGFloat((value - minimumValue) / (maximumValue - minimumValue))
  }

  private func layoutTrack() {
    let trackHeight: CGFloat = 8
    let thumbSize: CGFloat = 26
    let usableWidth = max(0, bounds.width - thumbSize)
    let centerX = thumbSize / 2 + usableWidth * fraction
    trackView.frame = CGRect(
      x: 0, y: (bounds.height - trackHeight) / 2,
      width: bounds.width, height: trackHeight)
    fillView.frame = CGRect(
      x: 0, y: (bounds.height - trackHeight) / 2,
      width: centerX, height: trackHeight)
    thumbView.frame = CGRect(
      x: centerX - thumbSize / 2,
      y: (bounds.height - thumbSize) / 2,
      width: thumbSize, height: thumbSize)
  }

  private func value(at locationX: CGFloat) -> Float {
    let thumbSize: CGFloat = 26
    let usableWidth = max(1, bounds.width - thumbSize)
    let fraction = min(1, max(0, (locationX - thumbSize / 2) / usableWidth))
    return minimumValue + Float(fraction) * (maximumValue - minimumValue)
  }

  @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
    switch gesture.state {
    case .began:
      QiziMotion.spring(duration: 0.24, damping: 0.75) { [self] in
        thumbView.transform = CGAffineTransform(scaleX: 1.18, y: 1.18)
      }
      updateValue(from: gesture)
    case .changed:
      updateValue(from: gesture)
    case .ended, .cancelled, .failed:
      QiziMotion.spring(duration: 0.28, damping: 0.78) { [self] in
        thumbView.transform = .identity
      }
    default:
      break
    }
  }

  @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
    let newValue = value(at: gesture.location(in: self).x)
    setValue(newValue, animated: true)
    sendActions(for: .valueChanged)
  }

  private func updateValue(from gesture: UIGestureRecognizer) {
    value = value(at: gesture.location(in: self).x)
    accessibilityValue = "\(Int(value.rounded()))"
    layoutTrack()
    sendActions(for: .valueChanged)
  }

  // 无障碍: 上下滑动按量程 5% 步进 (cell 侧再按 step 取整)。
  override func accessibilityIncrement() {
    setValue(value + (maximumValue - minimumValue) / 20, animated: true)
    sendActions(for: .valueChanged)
  }

  override func accessibilityDecrement() {
    setValue(value - (maximumValue - minimumValue) / 20, animated: true)
    sendActions(for: .valueChanged)
  }
}
