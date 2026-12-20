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

    cardView.layer.cornerRadius = 24
    cardView.layer.cornerCurve = .continuous
    cardView.clipsToBounds = true
    cardView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(cardView)

    // 玻璃层 (iOS 26) 垫在卡片内容下; 没有就用键帽色实底。
    if let glass = QiziGlass.makeEffectView(cornerRadius: 24) {
      glass.translatesAutoresizingMaskIntoConstraints = false
      cardView.addSubview(glass)
      NSLayoutConstraint.activate([
        glass.topAnchor.constraint(equalTo: cardView.topAnchor),
        glass.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
        glass.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
        glass.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
      ])
    }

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
    previewLabel.numberOfLines = 2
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
    cardView.backgroundColor = QiziTheme.key(dark: dark)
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
    UIView.animate(withDuration: 0.18) { self.alpha = 1 }
    startDotPulse()
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      self?.updateTime()
    }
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

  /// 实时转写预览 (空时保留占位, 免得卡片高度跳)。
  func updatePreview(_ text: String) {
    previewLabel.text = text.isEmpty ? " " : text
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
