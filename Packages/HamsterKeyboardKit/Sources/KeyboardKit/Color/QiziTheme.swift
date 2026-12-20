//
//  QiziTheme.swift
//  栖字 UI v4 设计 token（见仓库外 hamster-redesign/design-spec.md）
//  冷灰扁平画布 + 纯白大圆角键、无阴影；绿色仅表示同步成功。
//

import UIKit

public enum QiziTheme {
  private static func rgb(_ hex: UInt32) -> UIColor {
    UIColor(
      red: CGFloat((hex >> 16) & 0xff) / 255,
      green: CGFloat((hex >> 8) & 0xff) / 255,
      blue: CGFloat(hex & 0xff) / 255,
      alpha: 1)
  }

  /// 键盘画布
  public static func canvas(dark: Bool) -> UIColor { rgb(dark ? 0x1C1C21 : 0xE9E9EC) }
  /// 键帽（功能键同底，靠字色退后）
  public static func key(dark: Bool) -> UIColor { rgb(dark ? 0x2C2C33 : 0xFFFFFF) }
  /// 按下态
  public static func keyPressed(dark: Bool) -> UIColor { rgb(dark ? 0x45454F : 0xD8D8DE) }
  /// 主文字
  public static func ink(dark: Bool) -> UIColor { rgb(dark ? 0xF2F2F4 : 0x1A1A1C) }
  /// 次文字（功能键/次选）
  public static func ink2(dark: Bool) -> UIColor { rgb(dark ? 0xC9C9D1 : 0x3C3C42) }
  /// 首位候选胶囊（候选栏本身无背景）
  public static func firstCandidateCapsule(dark: Bool) -> UIColor { rgb(dark ? 0x3A3A42 : 0xFFFFFF) }
  /// 发送/换行键底（黑底白字，深色反转）
  public static func sendKey(dark: Bool) -> UIColor { rgb(dark ? 0xF2F2F4 : 0x1A1A1C) }
  public static func sendKeyText(dark: Bool) -> UIColor { rgb(dark ? 0x1A1A1C : 0xFFFFFF) }
  /// 工具栏圆形钮底
  public static func toolCircle(dark: Bool) -> UIColor { key(dark: dark) }
}

/// 栖字标记：抽象「字」——墨点 + 宝盖弧顶 + 一横 + 中竖钩。
/// 与 App 图标同一几何（24 网格、等粗圆头），工具栏菜单钮用线条版。
public enum QiziMark {
  public static func image(size: CGFloat = 21, color: UIColor = .label) -> UIImage {
    let scale = size / 24
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
    let image = renderer.image { ctx in
      let cg = ctx.cgContext
      cg.setStrokeColor(color.cgColor)
      cg.setLineWidth(1.9 * scale)
      cg.setLineCap(.round)
      cg.setLineJoin(.round)
      func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
      // 墨点
      cg.move(to: pt(12, 2.8))
      cg.addLine(to: pt(12.01, 2.8))
      cg.strokePath()
      // 宝盖弧顶
      cg.move(to: pt(4.5, 9.2))
      cg.addQuadCurve(to: pt(12, 5), control: pt(7.8, 6.2))
      cg.addQuadCurve(to: pt(19.5, 9.2), control: pt(16.2, 6.2))
      cg.strokePath()
      // 一横
      cg.move(to: pt(6, 12.6))
      cg.addLine(to: pt(18, 12.6))
      cg.strokePath()
      // 中竖钩
      cg.move(to: pt(12, 12.6))
      cg.addLine(to: pt(12, 18.8))
      cg.addQuadCurve(to: pt(15, 21.2), control: pt(12, 21.2))
      cg.strokePath()
    }
    return image.withRenderingMode(.alwaysTemplate)
  }
}
