//
//  ShapeView.swift
//
//
//  Created by morse on 2023/8/17.
//

import UIKit

/// layer 层为 CAShapeLayer 的 UIView
public class ShapeView: UIView {
  public var shapeLayer: CAShapeLayer!

  override public class var layerClass: AnyClass {
    return CAShapeLayer.self
  }

  override public init(frame: CGRect = .zero) {
    super.init(frame: frame)

    self.shapeLayer = layer as? CAShapeLayer
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

public extension CAShapeLayer {
  /// 按钮底部深色样式路径
  ///
  /// @Parameter size: 图形 Size
  /// @parameter cornerRadius: 圆角半径
  static func underPath(size: CGSize, cornerRadius: CGFloat) -> UIBezierPath {
    let offset: CGFloat = 1
    let maxX: CGFloat = size.width
    let maxY: CGFloat = size.height

    let underPath: UIBezierPath = {
      let path = UIBezierPath()

      // 右下底部圆角起始点
      var point = CGPoint(x: maxX, y: maxY - cornerRadius)
      path.move(to: point)

      // 右下圆角（从 0 度到 90度，顺时针）
      path.addArc(
        withCenter: CGPoint(x: maxX - cornerRadius, y: maxY - cornerRadius),
        radius: cornerRadius,
        startAngle: 0,
        endAngle: CGFloat.pi / 2,
        clockwise: true)

      // 左下圆角起始点
      point = CGPoint(x: cornerRadius, y: maxY)
      path.addLine(to: point)

      // 左下圆角（从 90 度到 180 度，顺时针）
      path.addArc(
        withCenter: CGPoint(x: cornerRadius, y: maxY - cornerRadius),
        radius: cornerRadius,
        startAngle: CGFloat.pi / 2,
        endAngle: CGFloat.pi,
        clockwise: true)

      // 左下偏移点
      point = CGPoint(x: 0, y: maxY - cornerRadius - offset)
      path.addLine(to: point)

      // 左下偏移圆角（从 180 度到 90 度，逆时针）
      path.addArc(
        withCenter: CGPoint(x: cornerRadius, y: maxY - cornerRadius - offset),
        radius: cornerRadius,
        startAngle: CGFloat.pi,
        endAngle: CGFloat.pi / 2,
        clockwise: false)

      // 右下偏移点
      point = CGPoint(x: maxX - cornerRadius, y: maxY - offset)
      path.addLine(to: point)

      // 右下偏移圆角（从 90 度到 0 度，逆时针）
      path.addArc(
        withCenter: CGPoint(x: maxX - cornerRadius, y: maxY - cornerRadius - offset),
        radius: cornerRadius,
        startAngle: CGFloat.pi / 2,
        endAngle: 0,
        clockwise: false)

      path.close()

      return path
    }()
    return underPath
  }

  /// 按键气泡路径 (build-105: 固定气泡尺寸, 颈宽/颈中心独立于
  /// 气泡宽——九键宽键面时气泡比键面窄, 旧公式 diffWidth 为负
  /// 会画出反折路径)。上半部是圆角气泡头, 下半部收窄成颈,
  /// 颈底与键面底边对齐、颈中心对准按键中心。
  static func inputCalloutPath(popSize: CGSize, neckWidth: CGFloat, neckCenterX: CGFloat, cornerRadius: CGFloat, buttonCornerRadius: CGFloat) -> UIBezierPath {
    let path = UIBezierPath()
    let w = popSize.width
    let h = popSize.height
    let headBottom = h / 2
    let neckHalf = neckWidth / 2
    // 颈中心钳制: 颈两侧至少留 8pt 给收窄曲线。
    let cx = min(max(neckCenterX, neckHalf + 8), w - neckHalf - 8)
    let neckLeft = cx - neckHalf
    let neckRight = cx + neckHalf
    let r = cornerRadius
    let br = min(buttonCornerRadius, neckHalf)

    // 颈底右下圆角起, 逆时针画一圈。
    path.move(to: CGPoint(x: neckRight, y: h - br))
    path.addArc(withCenter: CGPoint(x: neckRight - br, y: h - br), radius: br,
                startAngle: 0, endAngle: CGFloat.pi / 2, clockwise: true)
    path.addLine(to: CGPoint(x: neckLeft + br, y: h))
    path.addArc(withCenter: CGPoint(x: neckLeft + br, y: h - br), radius: br,
                startAngle: CGFloat.pi / 2, endAngle: CGFloat.pi, clockwise: true)
    // 左侧收窄曲线: 颈左缘 -> 气泡头左缘。
    path.addLine(to: CGPoint(x: neckLeft, y: headBottom + 14))
    path.addCurve(to: CGPoint(x: 0, y: headBottom),
                  controlPoint1: CGPoint(x: neckLeft, y: headBottom + 4),
                  controlPoint2: CGPoint(x: 0, y: headBottom + 10))
    path.addLine(to: CGPoint(x: 0, y: r))
    path.addArc(withCenter: CGPoint(x: r, y: r), radius: r,
                startAngle: CGFloat.pi, endAngle: CGFloat.pi * 3 / 2, clockwise: true)
    path.addLine(to: CGPoint(x: w - r, y: 0))
    path.addArc(withCenter: CGPoint(x: w - r, y: r), radius: r,
                startAngle: CGFloat.pi * 3 / 2, endAngle: 0, clockwise: true)
    path.addLine(to: CGPoint(x: w, y: headBottom))
    // 右侧收窄曲线: 气泡头右缘 -> 颈右缘。
    path.addCurve(to: CGPoint(x: neckRight, y: headBottom + 14),
                  controlPoint1: CGPoint(x: w, y: headBottom + 10),
                  controlPoint2: CGPoint(x: neckRight, y: headBottom + 4))
    path.close()
    return path
  }
}
