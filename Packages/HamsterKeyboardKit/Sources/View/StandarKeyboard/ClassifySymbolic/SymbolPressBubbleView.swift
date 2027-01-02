//
//  SymbolPressBubbleView.swift
//
//  符号按压气泡 (用户 2026-12-21: 符号气泡太小, 加大美化):
//  符号网格 / 顶部快符条按下时, 在被按格子上方浮出一枚
//  放大的玻璃键帽预览 (76x84, 符号 36pt), 松手/取消/滚动
//  即收。旧版网格只有格子变色、快符条只有按钮底色, 手指
//  盖住符号时看不清按的是哪个。
//  玻璃只用在浮层控件 (apple_design liquid-glass.md ›
//  The two layers), 与布局气泡/清空气泡同一套
//  QiziGlass 卡背景 + 软阴影; 圆角 18 与键帽语言一致。
//

import UIKit

final class SymbolPressBubbleView: UIView {
  static let bubbleSize = CGSize(width: 76, height: 84)
  private static let cornerRadius: CGFloat = 18
  /// 气泡与被按格子 / 容器边缘的间隙。
  private static let gap: CGFloat = 6
  private static let edgeInset: CGFloat = 4

  private let symbolLabel: UILabel = {
    let label = UILabel()
    label.textAlignment = .center
    label.numberOfLines = 1
    // 多字符符号 (··· / —— / sin 等) 缩字号塞进气泡, 不截断。
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.45
    label.font = UIFont.systemFont(ofSize: 36, weight: QiziTheme.symbolWeight)
    label.textColor = QiziIcons.ink
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 当前锚定的被按视图 (弱引用): 拖动换格时旧格子的
  /// unhighlight 可能晚于新格子的 highlight 到达, 靠它
  /// 挡掉过期 hide, 免得新气泡刚出就被旧事件收掉。
  private weak var anchorView: UIView?
  /// show/hide 代次: hide 动画完成回调只收自己那一代,
  /// 期间又 show 过的气泡不被误摘。
  private var generation = 0

  init() {
    super.init(frame: CGRect(origin: .zero, size: Self.bubbleSize))
    isUserInteractionEnabled = false
    backgroundColor = .clear
    layer.cornerRadius = Self.cornerRadius
    layer.cornerCurve = .continuous
    layer.shadowColor = UIColor.black.cgColor
    layer.shadowOpacity = 0.18
    layer.shadowRadius = 14
    layer.shadowOffset = CGSize(width: 0, height: 5)
    QiziGlass.installCardBackground(in: self, cornerRadius: Self.cornerRadius)
    addSubview(symbolLabel)
    NSLayoutConstraint.activate([
      symbolLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      symbolLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      symbolLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// 在 anchor 上方显示放大预览。加到 container (符号面板
  /// 本身) 而非网格/快符条内部: 两者都是 scroll view,
  /// 气泡放进去会被裁剪且随内容滚动。
  /// 水平居中对齐格子并钳在容器内; 上方放不下 (顶行 /
  /// 快符条) 时翻到格子下方, 再放不下才钳到容器顶边。
  func show(symbol: String, anchoredTo anchor: UIView, in container: UIView) {
    generation += 1
    anchorView = anchor
    symbolLabel.text = symbol
    layer.removeAllAnimations()

    let anchorFrame = container.convert(anchor.bounds, from: anchor)
    let size = Self.bubbleSize
    var originX = anchorFrame.midX - size.width / 2
    originX = min(max(originX, Self.edgeInset),
                  max(Self.edgeInset, container.bounds.width - Self.edgeInset - size.width))
    var originY = anchorFrame.minY - Self.gap - size.height
    if originY < Self.edgeInset {
      let belowY = anchorFrame.maxY + Self.gap
      originY = belowY + size.height <= container.bounds.height - Self.edgeInset
        ? belowY
        : Self.edgeInset
    }
    frame = CGRect(x: originX, y: originY, width: size.width, height: size.height)

    let isNewAppearance = superview !== container
    if isNewAppearance {
      container.addSubview(self)
    } else {
      container.bringSubviewToFront(self)
    }

    // 换格拖动时气泡已在场: 只换字/位置, 不重播入场动画
    // (跟手优先, 高频反馈不表演); 首次出现才 spring 浮现。
    guard isNewAppearance || alpha < 1 else {
      alpha = 1
      transform = .identity
      return
    }
    if UIAccessibility.isReduceMotionEnabled {
      alpha = 0
      transform = .identity
      UIView.animate(withDuration: 0.12) { self.alpha = 1 }
    } else {
      // 收起动画中途被重新按下时从当前状态接续, 不跳回起点。
      if alpha == 0 {
        transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
      }
      UIView.animate(
        withDuration: 0.22, delay: 0,
        usingSpringWithDamping: 0.78, initialSpringVelocity: 0.6,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.alpha = 1
        self.transform = .identity
      }
    }
  }

  /// 收起气泡。传 anchor 时只收锚定在该视图上的气泡
  /// (挡过期 unhighlight); 不传则无条件收 (选中/滚动/离场)。
  func hide(anchoredTo anchor: UIView? = nil, animated: Bool = true) {
    if let anchor, anchorView !== anchor { return }
    anchorView = nil
    guard superview != nil else { return }
    generation += 1
    let currentGeneration = generation
    layer.removeAllAnimations()
    guard animated, !UIAccessibility.isReduceMotionEnabled else {
      alpha = 0
      transform = .identity
      removeFromSuperview()
      return
    }
    UIView.animate(
      withDuration: 0.12, delay: 0,
      options: [.curveEaseIn, .beginFromCurrentState]
    ) {
      self.alpha = 0
      self.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
    } completion: { _ in
      guard self.generation == currentGeneration else { return }
      self.transform = .identity
      self.removeFromSuperview()
    }
  }
}
