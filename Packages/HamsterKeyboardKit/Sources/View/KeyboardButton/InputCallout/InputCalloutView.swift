//
//  InputCalloutView.swift
//
//
//  Created by morse on 2023/8/17.
//

import UIKit

public class InputCalloutView: ShapeView {
  private var calloutContext: InputCalloutContext
  private var keyboardContext: KeyboardContext
  private let style: KeyboardInputCalloutStyle
  private var popBounds: CGRect = .zero
  private var originButtonBounds: CGRect = .zero
  private var oldFrame: CGRect = .zero

  private let label: UILabel = {
    let label = UILabel()
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.5
    label.numberOfLines = 1
    return label
  }()

  ///  用来做 callout 按钮的 mask
  public lazy var maskShapeLayer: CAShapeLayer = {
    let maskShapeLayer = CAShapeLayer()
    return maskShapeLayer
  }()

  /// 用来做 callout 按钮 board 样式
  public lazy var boardLayer: CAShapeLayer = {
    let boardLayer = CAShapeLayer()
    boardLayer.fillColor = UIColor.clear.cgColor
    boardLayer.strokeColor = style.callout.borderColor.cgColor
    boardLayer.borderWidth = 1
    boardLayer.opacity = 0.5
    return boardLayer
  }()

  /// 气泡固定尺寸 (build-105 反馈): 九键拼音键面宽、数字键面窄,
  /// 旧实现按键面 1.6x/2x 放大, 两处气泡大小不一。现统一
  /// 80x92pt, 与键面无关; 颈部宽度取键面与 56pt 的较小值,
  /// 颈中心对准按键中心 (贴边时气泡钳制在键盘内、颈部偏移)。
  static let popSize = CGSize(width: 80, height: 92)
  private var neckWidth: CGFloat = 56
  private var neckCenterX: CGFloat = 40

  public var calloutPath: UIBezierPath {
    CAShapeLayer.inputCalloutPath(
      popSize: Self.popSize,
      neckWidth: neckWidth,
      neckCenterX: neckCenterX,
      cornerRadius: 16,
      buttonCornerRadius: 12)
  }

  init(calloutContext: InputCalloutContext, keyboardContext: KeyboardContext, style: KeyboardInputCalloutStyle) {
    self.calloutContext = calloutContext
    self.keyboardContext = keyboardContext
    self.style = style

    super.init(frame: .zero)

    setupView()
  }

  func setupView() {
    addSubview(label)
    shapeLayer.mask = maskShapeLayer
    shapeLayer.insertSublayer(boardLayer, at: 0)
  }

  func setText(_ text: String) {
    label.text = text
  }

  override public func layoutSubviews() {
    super.layoutSubviews()

    guard let superview = self.superview else { return }
    guard self.frame != .zero, oldFrame != self.frame else { return }

    // 入口 frame = 键面 frame (KeyboardButton 传入 frame.inset(insets))。
    originButtonBounds = self.bounds
    popBounds = CGRect(origin: .zero, size: Self.popSize)

    // 气泡水平居中于键面, 底边与键面底边对齐; 左右钳制在
    // 父视图内, 颈部中心随之偏移对准按键中心。
    let keyCenterX = self.frame.midX
    var originX = keyCenterX - Self.popSize.width / 2
    originX = min(max(originX, 2), max(2, superview.bounds.width - Self.popSize.width - 2))
    var originY = self.frame.maxY - Self.popSize.height
    // 无工具栏时首行气泡会探出键盘顶: 下移贴住根视图顶边,
    // 标签仍在气泡上半部可见 (旧实现靠压缩高度, 尺寸又不统一)。
    if let rootView = superview.superview {
      let topInRoot = superview.convert(CGPoint(x: 0, y: originY), to: rootView).y
      if topInRoot < 2 { originY += 2 - topInRoot }
    }
    neckWidth = min(originButtonBounds.width, 56)
    neckCenterX = keyCenterX - originX
    self.frame = CGRect(x: originX, y: originY, width: Self.popSize.width, height: Self.popSize.height)
    self.oldFrame = self.frame

    // 标签占气泡上半部 (颈部以上), 居中。
    label.frame = CGRect(x: 4, y: 2, width: Self.popSize.width - 8, height: Self.popSize.height / 2 - 4)

    let calloutPath = calloutPath
    maskShapeLayer.path = calloutPath.cgPath
    boardLayer.path = calloutPath.cgPath

    setupAppearance()
  }

  func setupAppearance() {
    self.shapeLayer.zPosition = 1000
    // 统一美术: 键帽底 + 墨字 + 发丝描边 (旧 standardButtonBackground
    // 与画布/键帽不是同一套色)。
    let dark = keyboardContext.hasDarkColorScheme
    backgroundColor = QiziTheme.key(dark: dark)
    boardLayer.strokeColor = QiziTheme.hairline(dark: dark).cgColor
    boardLayer.opacity = 1
    label.textColor = QiziTheme.ink(dark: dark)
    // 按压气泡大字与键面同粗细语言, 符号不显细 (build-114)。
    label.font = .systemFont(ofSize: 30, weight: QiziTheme.symbolWeight)
  }
}
