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
//  - QiziToggle / QiziSegmentedControl / QiziSteppedSlider: 替代
//    系统 UISwitch / UISegmentedControl / UISlider 的自绘控件。
//    设置滑杆全部是离散档位 (刻度点 + 每档标签, 弹簧吸附),
//    不再有连续数值滑杆 (sliders.md › Desktop: tick marks
//    帮人定位具体值, 标签可用词不用数字);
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
    layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
    clipsToBounds = true
    isUserInteractionEnabled = false

    effectView.frame = bounds
    effectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    // 栖字玻璃色调层: 材质之上压一层半透明白/深灰,
    // 让玻璃在冷灰画布上仍有卡片的明度层级。
    effectView.contentView.backgroundColor = SettingsAppearance.glassCardColor
    addSubview(effectView)
    applyEffect(interactive: interactive)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    layer.borderColor = SettingsAppearance.glassBorderColor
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
    view.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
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
    // 深浅切换后按当前开/关重设轨道色与描边。
    refresh(animated: false)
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
    // 给 shadowPath 免得滚动时每帧离屏渲染阴影。
    thumbView.layer.shadowPath =
      UIBezierPath(roundedRect: thumbView.bounds, cornerRadius: thumbSize / 2).cgPath
  }

  private func refresh(animated: Bool) {
    accessibilityValue = isOn ? "开启" : "关闭"
    accessibilityTraits = isOn ? [.button, .selected] : .button
    let apply = { [self] in
      trackView.backgroundColor = isOn
        ? SettingsAppearance.switchOnColor
        : SettingsAppearance.switchOffColor
      // 开态轨道自带颜色对比, 描边退场; 关态靠描边+亮两档底色辨界。
      trackView.layer.borderColor = (isOn
        ? UIColor.clear
        : SettingsAppearance.hairline).resolvedColor(with: traitCollection).cgColor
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
    backgroundColor = SettingsAppearance.glassCapsuleColor
    layer.cornerRadius = 22
    layer.borderWidth = 1
    layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
    addSubview(indicatorView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    layer.borderColor = SettingsAppearance.glassBorderColor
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

/// 墨色连续滑块: 已无调用方 (设置滑杆全部改离散档位
/// QiziSteppedSlider), 保留仅防其它分支引用, 新滑杆不要用它。
final class QiziSlider: UIControl {
  var minimumValue: Float = 0
  var maximumValue: Float = 1
  private(set) var value: Float = 0

  private let trackView: UIView = {
    let view = UIView()
    view.backgroundColor = SettingsAppearance.glassCapsuleColor
    view.layer.cornerRadius = 4
    view.layer.borderWidth = 1
    view.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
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
    view.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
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
    thumbView.layer.shadowPath =
      UIBezierPath(roundedRect: thumbView.bounds, cornerRadius: thumbSize / 2).cgPath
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

// MARK: - 离散档位滑块

/// 一个档位: 实际写入配置的数值 + 刻度下显示的词
/// (如候选字号「标准」= 20, 用户只看词不看数字)。
public struct QiziSliderStep: Hashable {
  public let value: Double
  public let label: String

  public init(value: Double, label: String) {
    self.value = value
    self.label = label
  }
}

/// 离散档位滑块: 浅灰轨道 + 墨色已填充段 + 每档一个刻度点,
/// 刻度正下方是档位标签 (选中档墨色 medium, 其余 ink3)。
/// 拖动/点按吸附到最近档, 滑块弹簧滑过去并给一记选择触感;
/// 只在档位真正变化时发 .valueChanged, 拖动中不连发,
/// 免得配置 didSet 反复落盘。命中高含标签行共 52
/// (accessibility.md › Mobility 默认 44)。
/// 档位标签全部显示不省略 (sliders.md › Desktop: tick 标签
/// 可用词; 这里档位本身就是语义, 省了反而要猜)。
final class QiziSteppedSlider: UIControl {
  var steps: [QiziSliderStep] = [] {
    didSet {
      guard steps != oldValue else { return }
      rebuildTicks()
      selectedIndex = min(selectedIndex, max(0, steps.count - 1))
      refresh(animated: false)
    }
  }

  private(set) var selectedIndex: Int = 0

  /// 每档刻度标签的字号 (与 steps 等长才生效)。候选字号滑杆
  /// 用它让档位词本身随字号档位变大变小, 不再另放预览词行
  /// (build-114 反馈)。nil = 全部 12pt 统一字阶。
  var tickLabelPointSizes: [CGFloat]? {
    didSet { refresh(animated: false); setNeedsLayout() }
  }

  var selectedStep: QiziSliderStep? {
    steps.indices.contains(selectedIndex) ? steps[selectedIndex] : nil
  }

  private let trackView: UIView = {
    let view = UIView()
    view.backgroundColor = SettingsAppearance.glassCapsuleColor
    view.layer.cornerRadius = 4
    view.layer.borderWidth = 1
    view.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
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
    view.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowOpacity = 0.12
    view.layer.shadowRadius = 4
    view.layer.shadowOffset = CGSize(width: 0, height: 1)
    view.isUserInteractionEnabled = false
    return view
  }()

  private var tickViews: [UIView] = []
  private var tickLabels: [UILabel] = []

  /// 轨道中心线距顶部的距离 (滑块 26 高, 上下各留 3 命中余量)。
  private let trackCenterY: CGFloat = 16
  private let thumbSize: CGFloat = 26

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

  override var intrinsicContentSize: CGSize {
    // 轨道区 32 + 标签行 20。
    CGSize(width: UIView.noIntrinsicMetric, height: 52)
  }

  /// 选到指定档 (不发事件; 用户操作才发 .valueChanged)。
  func setSelectedIndex(_ index: Int, animated: Bool) {
    guard steps.indices.contains(index) else { return }
    selectedIndex = index
    refresh(animated: animated)
  }

  /// 按已存数值选最近档 (旧连续滑杆存的值如字号 19 落到「标准」;
  /// 等距时取较大档, 与旧取整方向一致)。不发事件、不改配置,
  /// 用户动了滑杆才按档位值写回。
  func selectNearestValue(_ value: Double, animated: Bool = false) {
    guard !steps.isEmpty else { return }
    var best = 0
    var bestDistance = Double.greatestFiniteMagnitude
    for (index, step) in steps.enumerated() {
      let distance = abs(step.value - value)
      if distance <= bestDistance {
        bestDistance = distance
        best = index
      }
    }
    setSelectedIndex(best, animated: animated)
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

  // MARK: - 刻度与标签

  private func rebuildTicks() {
    tickViews.forEach { $0.removeFromSuperview() }
    tickLabels.forEach { $0.removeFromSuperview() }
    tickViews = steps.map { _ in
      let dot = UIView()
      dot.layer.cornerRadius = 2.5
      dot.isUserInteractionEnabled = false
      // 刻度点在轨道之上、滑块之下。
      insertSubview(dot, belowSubview: thumbView)
      return dot
    }
    tickLabels = steps.map { step in
      let label = UILabel()
      label.text = step.label
      label.textAlignment = .center
      label.adjustsFontForContentSizeCategory = true
      label.isUserInteractionEnabled = false
      addSubview(label)
      return label
    }
    setNeedsLayout()
  }

  private func fraction(for index: Int) -> CGFloat {
    guard steps.count > 1 else { return 0 }
    return CGFloat(index) / CGFloat(steps.count - 1)
  }

  private func centerX(for index: Int) -> CGFloat {
    let usableWidth = max(0, bounds.width - thumbSize)
    return thumbSize / 2 + usableWidth * fraction(for: index)
  }

  private func layoutTrack() {
    let trackHeight: CGFloat = 8
    let thumbCenterX = centerX(for: selectedIndex)
    trackView.frame = CGRect(
      x: 0, y: trackCenterY - trackHeight / 2,
      width: bounds.width, height: trackHeight)
    fillView.frame = CGRect(
      x: 0, y: trackCenterY - trackHeight / 2,
      width: thumbCenterX, height: trackHeight)
    thumbView.frame = CGRect(
      x: thumbCenterX - thumbSize / 2,
      y: trackCenterY - thumbSize / 2,
      width: thumbSize, height: thumbSize)
    thumbView.layer.shadowPath =
      UIBezierPath(roundedRect: thumbView.bounds, cornerRadius: thumbSize / 2).cgPath

    for (index, dot) in tickViews.enumerated() {
      dot.frame = CGRect(
        x: centerX(for: index) - 2.5, y: trackCenterY - 2.5,
        width: 5, height: 5)
    }
    // 标签以刻度为中心, 首尾两档夹回 bounds 内不裁字。
    // 自定义字号时标签行按最大档字号留高, 大档不裁字。
    let labelHeight: CGFloat = max(18, (tickLabelPointSizes?.max() ?? 12) + 6)
    for (index, label) in tickLabels.enumerated() {
      let width = max(36, label.intrinsicContentSize.width + 8)
      let x = min(max(centerX(for: index) - width / 2, 0), max(0, bounds.width - width))
      label.frame = CGRect(
        x: x, y: bounds.height - labelHeight,
        width: width, height: labelHeight)
    }
  }

  private func refresh(animated: Bool) {
    accessibilityValue = selectedStep?.label
    for (index, dot) in tickViews.enumerated() {
      // 已填充段上的刻度点反白, 未填充段上用 ink4,
      // 不只靠颜色: 选中档还有滑块位置与标签字重区分。
      dot.backgroundColor = index <= selectedIndex
        ? SettingsAppearance.onInkTextColor
        : SettingsAppearance.ink4
    }
    for (index, label) in tickLabels.enumerated() {
      let isSelected = index == selectedIndex
      let pointSize = (tickLabelPointSizes?.count == steps.count)
        ? tickLabelPointSizes![index] : 12
      label.font = SettingsAppearance.scaledFont(
        ofSize: pointSize, weight: isSelected ? .semibold : .regular, textStyle: .footnote)
      label.textColor = isSelected ? SettingsAppearance.ink : SettingsAppearance.ink3
    }
    if animated {
      QiziMotion.spring(duration: 0.32, damping: 0.82) { [self] in
        layoutTrack()
      }
    } else {
      layoutTrack()
    }
  }

  // MARK: - 手势

  private func index(at locationX: CGFloat) -> Int {
    guard steps.count > 1 else { return 0 }
    let usableWidth = max(1, bounds.width - thumbSize)
    let fraction = min(1, max(0, (locationX - thumbSize / 2) / usableWidth))
    return Int((fraction * CGFloat(steps.count - 1)).rounded())
  }

  /// 用户选档: 变档才弹簧吸附 + 触感 + 发事件。
  private func userSelect(index: Int) {
    guard steps.indices.contains(index), index != selectedIndex else { return }
    selectedIndex = index
    UISelectionFeedbackGenerator().selectionChanged()
    refresh(animated: true)
    sendActions(for: .valueChanged)
  }

  @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
    switch gesture.state {
    case .began:
      QiziMotion.spring(duration: 0.24, damping: 0.75) { [self] in
        thumbView.transform = CGAffineTransform(scaleX: 1.18, y: 1.18)
      }
      userSelect(index: index(at: gesture.location(in: self).x))
    case .changed:
      userSelect(index: index(at: gesture.location(in: self).x))
    case .ended, .cancelled, .failed:
      QiziMotion.spring(duration: 0.28, damping: 0.78) { [self] in
        thumbView.transform = .identity
      }
    default:
      break
    }
  }

  @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
    userSelect(index: index(at: gesture.location(in: self).x))
  }

  // 无障碍: 上下滑动逐档移动。
  override func accessibilityIncrement() {
    userSelect(index: min(selectedIndex + 1, steps.count - 1))
  }

  override func accessibilityDecrement() {
    userSelect(index: max(selectedIndex - 1, 0))
  }
}
