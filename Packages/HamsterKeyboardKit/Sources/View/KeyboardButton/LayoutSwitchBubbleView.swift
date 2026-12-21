//
//  LayoutSwitchBubbleView.swift
//
//  中英切换键长按弹出的布局气泡 (build-114 反馈):
//  液态玻璃分段胶囊「九键 | 26键」, 当前布局带圆点标记,
//  高亮胶囊随手指滑动 (跨档 selection 震动), 松手落在
//  另一档即切换; 原地松手气泡钉住可点选 (点气泡外取消);
//  滑出气泡松手取消。触摸跟踪在按键层 (同清空气泡模式),
//  本视图只管展示/高亮/钉住后的点按。
//  玻璃只用在浮层控件 (apple_design liquid-glass.md ›
//  The two layers), 高亮用浅绿 tint + 绿字, 与工具菜单
//  已启用格同一选中语言 (不再墨色实心反转)。
//

import UIKit

final class LayoutSwitchBubbleView: UIView {
  static let bubbleSize = CGSize(width: 176, height: 52)

  /// 当前中文布局是否为九键 (圆点标记 + 初始高亮)。
  let currentIsNineGrid: Bool
  /// 高亮档 (true = 九键); 变化时高亮胶囊滑动 + 震动。
  private(set) var highlightedIsNineGrid: Bool {
    didSet {
      guard highlightedIsNineGrid != oldValue else { return }
      UISelectionFeedbackGenerator().selectionChanged()
      updateHighlight(animated: true)
    }
  }
  /// 点选回调 (钉住后点按选项); 滑动松手的选择走按键层。
  var onSelect: ((Bool) -> Void)?
  private weak var backdrop: UIView?

  private let highlightView = UIView()
  private var optionButtons: [UIButton] = []
  private var dotViews: [UIView] = []

  init(currentIsNineGrid: Bool) {
    self.currentIsNineGrid = currentIsNineGrid
    self.highlightedIsNineGrid = currentIsNineGrid
    super.init(frame: CGRect(origin: .zero, size: Self.bubbleSize))
    setup()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setup() {
    // 滑动跟踪期间不接触摸 (手指在按键层); 钉住后打开。
    isUserInteractionEnabled = false
    backgroundColor = .clear
    layer.cornerRadius = Self.bubbleSize.height / 2
    layer.cornerCurve = .continuous
    layer.shadowColor = UIColor.black.cgColor
    layer.shadowOpacity = 0.16
    layer.shadowRadius = 12
    layer.shadowOffset = CGSize(width: 0, height: 4)
    QiziGlass.installCardBackground(
      in: self, cornerRadius: Self.bubbleSize.height / 2)
    accessibilityLabel = "切换键盘布局"

    highlightView.backgroundColor = QiziIcons.selectedTintBackground
    highlightView.layer.cornerRadius = 22
    highlightView.layer.cornerCurve = .continuous
    highlightView.isUserInteractionEnabled = false
    addSubview(highlightView)

    for (index, title) in ["九键", "26键"].enumerated() {
      let isNineGrid = index == 0
      let button = UIButton(type: .system)
      button.setTitle(title, for: .normal)
      button.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
      button.tag = index
      button.addTarget(
        self, action: #selector(optionTapped(_:)), for: .touchUpInside)
      button.translatesAutoresizingMaskIntoConstraints = false
      addSubview(button)
      optionButtons.append(button)

      // 当前布局圆点 (高亮滑走后仍能看出原来在哪一档)。
      let dot = UIView()
      dot.backgroundColor = QiziIcons.ink3
      dot.layer.cornerRadius = 2
      dot.isUserInteractionEnabled = false
      dot.isHidden = isNineGrid != currentIsNineGrid
      dot.translatesAutoresizingMaskIntoConstraints = false
      addSubview(dot)
      dotViews.append(dot)
    }

    let width = Self.bubbleSize.width
    let height = Self.bubbleSize.height
    NSLayoutConstraint.activate([
      optionButtons[0].leadingAnchor.constraint(equalTo: leadingAnchor),
      optionButtons[0].topAnchor.constraint(equalTo: topAnchor),
      optionButtons[0].widthAnchor.constraint(equalToConstant: width / 2),
      optionButtons[0].heightAnchor.constraint(equalToConstant: height),
      optionButtons[1].leadingAnchor.constraint(
        equalTo: optionButtons[0].trailingAnchor),
      optionButtons[1].topAnchor.constraint(equalTo: topAnchor),
      optionButtons[1].widthAnchor.constraint(equalToConstant: width / 2),
      optionButtons[1].heightAnchor.constraint(equalToConstant: height),
      dotViews[0].centerXAnchor.constraint(
        equalTo: optionButtons[0].centerXAnchor),
      dotViews[0].bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
      dotViews[0].widthAnchor.constraint(equalToConstant: 4),
      dotViews[0].heightAnchor.constraint(equalToConstant: 4),
      dotViews[1].centerXAnchor.constraint(
        equalTo: optionButtons[1].centerXAnchor),
      dotViews[1].bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
      dotViews[1].widthAnchor.constraint(equalToConstant: 4),
      dotViews[1].heightAnchor.constraint(equalToConstant: 4),
    ])
    updateHighlight(animated: false)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    updateHighlight(animated: false)
  }

  private func updateHighlight(animated: Bool) {
    let segmentWidth = bounds.width / 2
    let frame = CGRect(
      x: (highlightedIsNineGrid ? 0 : segmentWidth) + 4,
      y: 4, width: segmentWidth - 8, height: bounds.height - 8)
    let apply = {
      self.highlightView.frame = frame
      for (index, button) in self.optionButtons.enumerated() {
        let highlighted = (index == 0) == self.highlightedIsNineGrid
        button.setTitleColor(
          highlighted ? QiziIcons.selectedTintIcon : QiziIcons.ink, for: .normal)
      }
      for (index, dot) in self.dotViews.enumerated() {
        let highlighted = (index == 0) == self.highlightedIsNineGrid
        dot.backgroundColor = highlighted ? QiziIcons.selectedTintIcon : QiziIcons.ink3
      }
    }
    if animated, !UIAccessibility.isReduceMotionEnabled {
      UIView.animate(
        withDuration: 0.2, delay: 0,
        usingSpringWithDamping: 0.85, initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState],
        animations: apply)
    } else {
      apply()
    }
  }

  /// 手指 (窗口坐标) 更新高亮: 在气泡内 (含 10pt 容差)
  /// 按左右半区高亮; 返回手指是否在气泡上。
  @discardableResult
  func updateHighlight(fingerInWindow point: CGPoint) -> Bool {
    guard let window else { return false }
    let frameInWindow = convert(bounds, to: window)
    guard frameInWindow.insetBy(dx: -10, dy: -10).contains(point) else {
      return false
    }
    highlightedIsNineGrid = point.x < frameInWindow.midX
    return true
  }

  /// 手指是否在气泡上 (含容差), 不改高亮。
  func contains(fingerInWindow point: CGPoint) -> Bool {
    guard let window else { return false }
    return convert(bounds, to: window)
      .insetBy(dx: -10, dy: -10).contains(point)
  }

  /// 原地松手: 钉住气泡供点选, 气泡外加透明遮罩点按取消。
  func pinForTap(in container: UIView) {
    let backdrop = UIButton(type: .custom)
    backdrop.backgroundColor = .clear
    backdrop.frame = container.bounds
    backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    backdrop.addTarget(
      self, action: #selector(backdropTapped), for: .touchUpInside)
    container.insertSubview(backdrop, belowSubview: self)
    self.backdrop = backdrop
    isUserInteractionEnabled = true
  }

  func dismiss(animated: Bool = true) {
    backdrop?.removeFromSuperview()
    backdrop = nil
    guard animated, !UIAccessibility.isReduceMotionEnabled else {
      removeFromSuperview()
      return
    }
    UIView.animate(withDuration: 0.16, animations: {
      self.alpha = 0
      self.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
    }) { _ in
      self.removeFromSuperview()
    }
  }

  @objc private func backdropTapped() {
    dismiss()
  }

  @objc private func optionTapped(_ sender: UIButton) {
    onSelect?(sender.tag == 0)
  }
}
