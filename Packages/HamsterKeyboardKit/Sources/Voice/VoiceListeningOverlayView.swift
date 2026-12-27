//
//  VoiceListeningOverlayView.swift
//  HamsterKeyboardKit
//
//  长按空格听写态 UI (mockup ⑥): 覆盖键盘上部 (底行保留,
//  空格键显示「听写中」), 冷灰画布压暗一档 + 中央白卡:
//  红点呼吸 + 「正在听 · Apple 离线/豆包」+ 计时, 波形条随
//  音量跳动, 实时转写预览, 底部「松开上屏 · 上滑取消」。
//  深色跟随系统 (QiziTheme token), 绿色不出现 (只表示同步),
//  录音点用系统红——这是录音指示的通用语义, 非装饰色。
//  本视图不拦截触摸: 手指还在空格键上, 拖动/松开必须继续
//  送到空格键处理取消/上屏。
//

import UIKit

final class VoiceListeningOverlayView: UIView {
  private let cardView = UIView()
  private let dotView = UIView()
  private let titleLabel = UILabel()
  private let timeLabel = UILabel()
  private let waveformView = VoiceWaveformView()
  private let previewLabel = UILabel()
  private let hintLabel = UILabel()
  private let dimView = UIView()

  private var startDate: Date?
  private var timer: Timer?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear

    dimView.backgroundColor = UIColor.black.withAlphaComponent(0.08)
    dimView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(dimView)

    cardView.layer.cornerRadius = 26
    cardView.layer.cornerCurve = .continuous
    cardView.layer.shadowColor = UIColor.black.cgColor
    cardView.layer.shadowOpacity = 0.16
    cardView.layer.shadowRadius = 20
    cardView.layer.shadowOffset = CGSize(width: 0, height: 8)
    cardView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(cardView)

    // 真液态玻璃背景 (build-109 PART C): 卡片自身透明, 玻璃
    // 直接采样下层键盘; 旧版不透明键帽色垫在玻璃下 = 平涂。
    // 无玻璃回落薄材质模糊 + 高光边 (QiziGlass 统一处理)。
    QiziGlass.installCardBackground(in: cardView, cornerRadius: 26)

    dotView.backgroundColor = .systemRed
    dotView.layer.cornerRadius = 4
    dotView.translatesAutoresizingMaskIntoConstraints = false
    dotView.widthAnchor.constraint(equalToConstant: 8).isActive = true
    dotView.heightAnchor.constraint(equalToConstant: 8).isActive = true

    titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
    timeLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
    timeLabel.text = "0:00"

    let headerRow = UIStackView(arrangedSubviews: [dotView, titleLabel, UIView(), timeLabel])
    headerRow.axis = .horizontal
    headerRow.alignment = .center
    headerRow.spacing = 8

    waveformView.translatesAutoresizingMaskIntoConstraints = false
    waveformView.heightAnchor.constraint(equalToConstant: 44).isActive = true

    previewLabel.font = .systemFont(ofSize: 17)
    // 预览是已定稿 + 当前段的整段文本, 停顿分段后会变长:
    // 3 行, 超出时截头部 (见 updatePreview), 最新说的话
    // 永远可见。
    previewLabel.numberOfLines = 3
    previewLabel.textAlignment = .center
    previewLabel.text = " "

    hintLabel.font = .systemFont(ofSize: 13)
    hintLabel.textAlignment = .center
    hintLabel.text = "松开上屏 · 上滑取消"

    let stack = UIStackView(arrangedSubviews: [headerRow, waveformView, previewLabel, hintLabel])
    stack.axis = .vertical
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    cardView.addSubview(stack)

    NSLayoutConstraint.activate([
      dimView.topAnchor.constraint(equalTo: topAnchor),
      dimView.bottomAnchor.constraint(equalTo: bottomAnchor),
      dimView.leadingAnchor.constraint(equalTo: leadingAnchor),
      dimView.trailingAnchor.constraint(equalTo: trailingAnchor),

      cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
      cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
      cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
      cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
      cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 340),

      stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 18),
      stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -16),
      stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -20),
    ])

    applyTheme()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    applyTheme()
  }

  private func applyTheme() {
    let dark = traitCollection.userInterfaceStyle == .dark
    // 卡片底色保持透明 (玻璃采样下层), 不要在这里写回平色。
    titleLabel.textColor = QiziTheme.ink(dark: dark)
    timeLabel.textColor = QiziTheme.ink3(dark: dark)
    previewLabel.textColor = QiziTheme.ink(dark: dark)
    hintLabel.textColor = QiziTheme.ink3(dark: dark)
    waveformView.barColor = QiziTheme.ink(dark: dark)
  }

  /// 显示听写态。engineName 明示音频去向 (Apple 离线/豆包)。
  func show(engineName: String) {
    titleLabel.text = "正在听 · \(engineName)"
    previewLabel.text = " "
    timeLabel.text = "0:00"
    startDate = Date()
    waveformView.reset()
    alpha = 0
    isHidden = false
    QiziMotion.animateIn(cardView)
    UIView.animate(withDuration: QiziMotion.openDuration) { self.alpha = 1 }
    startDotPulse()
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      self?.updateTime()
    }
  }

  /// 麦还没真正出声: 明说准备中, 不假装在听 (旧流程 overlay
  /// 立刻显「正在听」+震动, 用户开口时麦还没开, 头 1-2 秒白说)。
  func showPreparing(engineName: String) {
    show(engineName: engineName)
    titleLabel.text = "准备中…"
    hintLabel.text = "麦克风打开后震动提示"
  }

  func hide() {
    timer?.invalidate()
    timer = nil
    dotView.layer.removeAllAnimations()
    UIView.animate(withDuration: 0.15) {
      self.alpha = 0
    } completion: { _ in
      self.isHidden = true
    }
  }

  /// 实时转写预览 (空时保留占位, 免得卡片高度跳)。文本是
  /// 已定稿段落 + 当前段落的整段; 太长时只显示尾部约
  /// 54 字并加省略号, 保证刚说的话不被截掉 (上屏仍是
  /// 完整文本, 这里只是预览窗口)。
  func updatePreview(_ text: String) {
    if text.isEmpty {
      previewLabel.text = " "
    } else if text.count > 54 {
      previewLabel.text = "…" + String(text.suffix(54))
    } else {
      previewLabel.text = text
    }
  }

  /// 音量电平 (RMS 0~1) 驱动波形。
  func updateLevel(_ rms: Float) {
    waveformView.push(level: rms)
  }

  /// 松手后等最终结果的短暂状态。
  func showFinishing() {
    titleLabel.text = "识别中…"
    hintLabel.text = " "
    timer?.invalidate()
    timer = nil
  }

  /// 上滑取消的即时反馈。
  func showCancelled() {
    titleLabel.text = "已取消"
    hintLabel.text = "松开手指即可"
    previewLabel.text = " "
    timer?.invalidate()
    timer = nil
    dotView.layer.removeAllAnimations()
    dotView.alpha = 0.25
  }

  private func updateTime() {
    guard let startDate else { return }
    let elapsed = Int(Date().timeIntervalSince(startDate))
    timeLabel.text = String(format: "%d:%02d", elapsed / 60, elapsed % 60)
  }

  private func startDotPulse() {
    dotView.alpha = 1
    guard !UIAccessibility.isReduceMotionEnabled else { return }
    UIView.animate(
      withDuration: 0.7,
      delay: 0,
      options: [.autoreverse, .repeat, .allowUserInteraction],
      animations: { self.dotView.alpha = 0.25 })
  }
}

/// 波形条: 一排圆头竖条, 新电平从右侧推入, 高度弹簧跟随。
/// 只在听写期间由音频回调驱动, 无常驻动画定时器。
private final class VoiceWaveformView: UIView {
  var barColor: UIColor = .label {
    didSet { setNeedsDisplay() }
  }

  private var levels: [CGFloat] = []
  private let barCount = 27
  private let barWidth: CGFloat = 3
  private let barSpacing: CGFloat = 5

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    reset()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func reset() {
    levels = Array(repeating: 0.06, count: barCount)
    setNeedsDisplay()
  }

  func push(level rms: Float) {
    // RMS 语音典型 0.02~0.3, 非线性放大后钳制。
    let amplified = min(1, pow(CGFloat(max(0, rms)), 0.6) * 1.6)
    levels.removeFirst()
    levels.append(max(0.06, amplified))
    setNeedsDisplay()
  }

  override func draw(_ rect: CGRect) {
    let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barSpacing
    var x = (rect.width - totalWidth) / 2
    barColor.setFill()
    for level in levels {
      let height = max(4, level * rect.height)
      let barRect = CGRect(
        x: x,
        y: (rect.height - height) / 2,
        width: barWidth,
        height: height)
      UIBezierPath(roundedRect: barRect, cornerRadius: barWidth / 2).fill()
      x += barWidth + barSpacing
    }
  }
}
