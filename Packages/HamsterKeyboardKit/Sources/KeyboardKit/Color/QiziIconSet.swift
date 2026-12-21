//
//  QiziIconSet.swift
//  栖字自绘线图标集 (build-109 反馈 PART C)。
//
//  设计规范 (研究 SF Symbols / Lucide 网格原则后自定, 几何全自绘):
//  - 24 网格, 活区约 3.4...20.6 (四周留白一致, 图标不贴边也不漂);
//  - 全集单一线宽 1.7/24 (17pt 渲染 ≈1.2pt, 与 SF light 同档),
//    圆头 + 圆角连接 (SF Symbols 系统惯例), 居中描边;
//  - 拐角半径按形状大小分档 (大形 2.2~2.6, 小形 1.8), 与键盘
//    大圆角语言一致; 相邻元素间距 ≥2 网格单位, 小尺寸不糊成团;
//  - 光学校正: 圆类图标直径 17.2 大于方类边长 ~17 (圆同尺寸显小,
//    放大 ~3%); 非对称图标 (飞机/纸飞机/橡皮) 按重心而非几何
//    中心落位; 横线不额外加粗 (细线集靠统一线宽读作一家人);
//  - 小尺寸光学补偿: <18pt 时线宽升到 1.85/24 (SF 三档 scale
//    的同一思路: 小图相对更粗、细节不丢), ≥18pt 用 1.7。
//  渲染为 template 图, 颜色由 tintColor 决定 (玻璃上单色,
//  apple_design liquid-glass.md › Color on glass)。
//

import UIKit

public enum QiziIconSet {
  private enum Cmd {
    case move(CGFloat, CGFloat)
    case line(CGFloat, CGFloat)
    case quad(CGFloat, CGFloat, CGFloat, CGFloat)
    case cubic(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    case close
  }

  private enum El {
    case path([Cmd])
    case circle(CGFloat, CGFloat, CGFloat)
    case rect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    case dot(CGFloat, CGFloat, CGFloat)
    /// 圆弧: 圆心, 半径, 起止角 (度, 0=右, 顺时针, y 向下)
    case arc(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
  }

  private static let glyphs: [String: [El]] = [
    "clipboard": [.rect(5.5, 4.5, 13, 16, 2.4), .rect(9, 2.8, 6, 3.6, 1.8), .path([.move(9, 11), .line(15, 11)]), .path([.move(9, 14.8), .line(13.4, 14.8)])],
    "phrases": [.path([.move(4, 5.2), .line(20, 5.2), .quad(21.2, 5.2, 21.2, 6.4), .line(21.2, 14.6), .quad(21.2, 15.8, 20, 15.8), .line(10.5, 15.8), .line(5.6, 19.6), .line(5.6, 15.8), .line(4, 15.8), .quad(2.8, 15.8, 2.8, 14.6), .line(2.8, 6.4), .quad(2.8, 5.2, 4, 5.2), .close]), .path([.move(6.8, 9), .line(17.2, 9)]), .path([.move(6.8, 12.4), .line(13.6, 12.4)])],
    "keyboard": [.rect(2.8, 6, 18.4, 12, 2.6), .dot(6.4, 10, 1.05), .dot(10, 10, 1.05), .dot(13.6, 10, 1.05), .dot(17.2, 10, 1.05), .path([.move(7.4, 14.6), .line(16.6, 14.6)])],
    "customize": [.path([.move(4, 7), .line(20, 7)]), .path([.move(4, 12), .line(20, 12)]), .path([.move(4, 17), .line(20, 17)]), .circle(15.5, 7, 2.3), .circle(8.5, 12, 2.3), .circle(16.5, 17, 2.3)],
    "syncNow": [.arc(12, 12, 7.4, -168, -24), .path([.move(15.05, 7.02), .line(18.76, 8.99), .line(19.78, 4.91)]), .arc(12, 12, 7.4, 12, 156), .path([.move(8.95, 16.98), .line(5.24, 15.01), .line(4.22, 19.09)])],
    "settings": [.circle(12, 12, 5.6), .circle(12, 12, 2.1), .path([.move(17.2, 12.18), .line(20.67, 12.76), .line(19.88, 15.68), .line(16.59, 14.44), .close]), .path([.move(14.44, 16.59), .line(15.68, 19.88), .line(12.76, 20.67), .line(12.18, 17.2), .close]), .path([.move(9.24, 16.41), .line(7.01, 19.13), .line(4.87, 16.99), .line(7.59, 14.76), .close]), .path([.move(6.8, 11.82), .line(3.33, 11.24), .line(4.12, 8.32), .line(7.41, 9.56), .close]), .path([.move(9.56, 7.41), .line(8.32, 4.12), .line(11.24, 3.33), .line(11.82, 6.8), .close]), .path([.move(14.76, 7.59), .line(16.99, 4.87), .line(19.13, 7.01), .line(16.41, 9.24), .close])],
    "managePhrases": [.rect(3.8, 6.4, 13.4, 13.4, 2.2), .path([.move(15.4, 4.6), .line(19.4, 8.6), .quad(20, 9.2, 19.4, 9.8), .line(12.6, 16.6), .line(9.2, 17.4), .line(10, 14), .line(16.8, 7.2), .quad(17.4, 6.6, 16.8, 6), .line(15.4, 4.6), .close]), .path([.move(13.8, 8.2), .line(17.2, 11.6)])],
    "tempCopy": [.rect(8.6, 8.6, 11.4, 11.4, 2.2), .path([.move(15.4, 5.4), .line(6.2, 5.4), .quad(4, 5.4, 4, 7.6), .line(4, 15.4)])],
    "tempImage": [.rect(3.4, 5, 17.2, 14, 2.4), .circle(8.6, 10, 1.9), .path([.move(4.6, 17.6), .line(10, 12.4), .line(13.4, 15.4), .line(16, 13), .line(19.4, 16.2)])],
    "undoDelete": [.path([.move(8.6, 5.4), .line(4.6, 9.4), .line(8.6, 13.4)]), .path([.move(4.6, 9.4), .line(14, 9.4), .quad(19.4, 9.4, 19.4, 14.8), .quad(19.4, 19.6, 14.6, 19.6), .line(10, 19.6)])],
    "dismissKeyboard": [.path([.move(5.5, 9), .line(12, 15.5), .line(18.5, 9)])],
    "collapseUp": [.path([.move(5.5, 15), .line(12, 8.5), .line(18.5, 15)])],
    "back": [.path([.move(15, 5.5), .line(8.5, 12), .line(15, 18.5)])],
    "delete": [.path([.move(20.4, 6.2), .line(9.6, 6.2), .line(3.8, 12), .line(9.6, 17.8), .line(20.4, 17.8), .quad(21.4, 17.8, 21.4, 16.8), .line(21.4, 7.2), .quad(21.4, 6.2, 20.4, 6.2), .close]), .path([.move(12.2, 9.8), .line(16.6, 14.2)]), .path([.move(16.6, 9.8), .line(12.2, 14.2)])],
    "lock": [.rect(5.4, 10.6, 13.2, 9.6, 2.2), .path([.move(8.4, 10.6), .line(8.4, 7.6), .quad(8.4, 4, 12, 4), .quad(15.6, 4, 15.6, 7.6), .line(15.6, 10.6)]), .dot(12, 15.4, 1.15)],
    "lockOpen": [.rect(5.4, 10.6, 13.2, 9.6, 2.2), .path([.move(8.4, 10.6), .line(8.4, 7.6), .quad(8.4, 4, 12, 4), .quad(15.6, 4, 15.6, 7.2)]), .dot(12, 15.4, 1.15)],
    "trash": [.path([.move(4.4, 6.4), .line(19.6, 6.4)]), .path([.move(9.4, 6.4), .line(9.4, 4.4), .quad(9.4, 3.4, 10.4, 3.4), .line(13.6, 3.4), .quad(14.6, 3.4, 14.6, 4.4), .line(14.6, 6.4)]), .path([.move(6.2, 6.4), .line(7.2, 19), .quad(7.3, 20.2, 8.5, 20.2), .line(15.5, 20.2), .quad(16.7, 20.2, 16.8, 19), .line(17.8, 6.4)]), .path([.move(10, 10.2), .line(10.3, 16.6)]), .path([.move(14, 10.2), .line(13.7, 16.6)])],
    "pin": [.path([.move(9.2, 3.6), .line(14.8, 3.6), .line(14, 9.2), .line(17.6, 12.8), .line(13.2, 12.8), .line(13.2, 17.6), .line(12, 20.4), .line(10.8, 17.6), .line(10.8, 12.8), .line(6.4, 12.8), .line(10, 9.2), .close])],
    "forget": [.path([.move(13.8, 4.6), .line(19.6, 10.4), .quad(20.3, 11.1, 19.6, 11.8), .line(13.4, 18), .quad(12.7, 18.7, 11.9, 18.7), .line(6.2, 18.7), .quad(5.2, 18.7, 4.6, 17.9), .line(3.9, 16.9), .quad(3.5, 16.3, 4, 15.7), .line(12.4, 4.6), .quad(13.1, 3.9, 13.8, 4.6), .close]), .path([.move(7.6, 18.7), .line(20.4, 18.7)]), .path([.move(9.8, 9.2), .line(15.4, 14.8)])],
    "check": [.path([.move(4.8, 12.8), .line(9.8, 17.6), .line(19.2, 6.6)])],
    "xmark": [.path([.move(6.2, 6.2), .line(17.8, 17.8)]), .path([.move(17.8, 6.2), .line(6.2, 17.8)])],
    "plus": [.path([.move(12, 5), .line(12, 19)]), .path([.move(5, 12), .line(19, 12)])],
    "pencil": [.path([.move(15.9, 4.9), .line(19.1, 8.1), .quad(19.8, 8.8, 19.1, 9.5), .line(9.5, 19.1), .line(5.2, 20.2), .line(6.3, 15.9), .line(15.9, 6.3), .quad(16.6, 5.6, 15.9, 4.9), .close]), .path([.move(13.8, 8.4), .line(17, 11.6)])],
    "keyboardHeight": [.path([.move(12, 4.4), .line(12, 19.6)]), .path([.move(8, 8), .line(12, 4.4), .line(16, 8)]), .path([.move(8, 16), .line(12, 19.6), .line(16, 16)]), .path([.move(5.4, 4.4), .line(18.6, 4.4)]), .path([.move(5.4, 19.6), .line(18.6, 19.6)])],
    "keySound": [.path([.move(4.2, 9.6), .line(8, 9.6), .line(13.4, 5.2), .line(13.4, 18.8), .line(8, 14.4), .line(4.2, 14.4), .close]), .arc(15.6, 12, 3.4, -52, 52), .arc(15.6, 12, 6.2, -52, 52)],
    "vibration": [.rect(8.6, 3.8, 6.8, 16.4, 1.8), .path([.move(10.8, 17.8), .line(13.2, 17.8)]), .arc(5.6, 12, 3.2, 125, 235), .arc(18.4, 12, 3.2, -55, 55)],
    "swipeUp": [.path([.move(12, 19.6), .line(12, 7)]), .path([.move(6.8, 11.8), .line(12, 6.4), .line(17.2, 11.8)]), .path([.move(5, 20.6), .line(19, 20.6)])],
    "candidateFont": [.path([.move(4.6, 18.4), .line(10.4, 5.6), .line(16.2, 18.4)]), .path([.move(6.8, 14.2), .line(14, 14.2)]), .path([.move(16.8, 18.4), .line(18.9, 13.6), .line(21, 18.4)])],
    // 键盘上的表情键 (build-114 反馈重做): 比分类栏 catSmileys
    // 大一圈光学直径 (键面单独一枚, 不是一排小图标), 眼睛
    // 实心点略放大, 笑弧用真圆弧收尾, 与全集同一线宽语言。
    "emojiKey": [.circle(12, 12, 9.1), .dot(8.7, 10, 1.25), .dot(15.3, 10, 1.25), .arc(12, 11.4, 5.6, 24, 156)],
    "catFrequent": [.circle(12, 12, 8.6), .path([.move(12, 7.4), .line(12, 12.2), .line(15.6, 14)])],
    "catSmileys": [.circle(12, 12, 8.6), .dot(8.9, 10.2, 1.1), .dot(15.1, 10.2, 1.1), .path([.move(8.2, 14.2), .quad(12, 17.4, 15.8, 14.2)])],
    "catPeople": [.circle(9.4, 8.6, 3.6), .path([.move(3.8, 20.2), .quad(3.8, 14.8, 9.4, 14.8), .quad(15, 14.8, 15, 20.2)]), .path([.move(15.8, 5.6), .quad(19.4, 6.4, 19.4, 10), .quad(19.4, 12.6, 17.6, 13.8)]), .path([.move(16.6, 15.4), .quad(20.4, 16.2, 20.4, 20.2)])],
    "catAnimals": [.path([.move(19.6, 4.4), .quad(9.6, 4.6, 5.8, 10.4), .quad(3.6, 13.8, 4.4, 19.6), .quad(10.2, 20.4, 13.6, 18.2), .quad(19.4, 14.4, 19.6, 4.4), .close]), .path([.move(4.4, 19.6), .quad(9, 13.4, 15.4, 8.6)])],
    "catFoods": [.path([.move(6.2, 3.6), .line(6.2, 9.4), .quad(6.2, 11.4, 8.4, 11.4), .quad(10.6, 11.4, 10.6, 9.4), .line(10.6, 3.6)]), .path([.move(8.4, 3.6), .line(8.4, 11.4)]), .path([.move(8.4, 11.4), .line(8.4, 20.4)]), .path([.move(16.6, 3.6), .quad(14.2, 7.6, 14.4, 11.6), .quad(14.5, 13.6, 16.6, 13.6), .line(16.6, 20.4)]), .path([.move(16.6, 3.6), .line(16.6, 13.6)])],
    "catActivities": [.path([.move(6.4, 20.4), .line(15.2, 11.6), .line(11, 7.4), .line(3.6, 18.6), .close]), .path([.move(13.2, 5.2), .line(13.6, 7.6)]), .path([.move(17.4, 3.8), .line(16.8, 6.2)]), .path([.move(20.6, 7.6), .line(18.2, 8.2)]), .dot(17.8, 12.4, 1), .dot(12.4, 3.4, 1)],
    "catTravel": [.path([.move(12, 3.2), .quad(13.6, 3.2, 13.6, 6.2), .line(13.6, 9.4), .line(20.2, 13.6), .line(20.2, 16), .line(13.6, 13.8), .line(13.6, 17.2), .line(16.2, 19.4), .line(16.2, 20.8), .line(12, 19.8), .line(7.8, 20.8), .line(7.8, 19.4), .line(10.4, 17.2), .line(10.4, 13.8), .line(3.8, 16), .line(3.8, 13.6), .line(10.4, 9.4), .line(10.4, 6.2), .quad(10.4, 3.2, 12, 3.2), .close])],
    "catObjects": [.path([.move(9.4, 17.6), .quad(5.8, 15, 5.8, 10.6), .quad(5.8, 5.4, 12, 5.4), .quad(18.2, 5.4, 18.2, 10.6), .quad(18.2, 15, 14.6, 17.6)]), .path([.move(9.4, 17.6), .line(9.4, 19.4), .quad(9.4, 20.4, 10.4, 20.4), .line(13.6, 20.4), .quad(14.6, 20.4, 14.6, 19.4), .line(14.6, 17.6)]), .path([.move(10, 14.6), .quad(12, 11.8, 14, 14.6)])],
    "catSymbols": [.path([.move(12, 20), .quad(4.6, 14.6, 4.6, 9.2), .quad(4.6, 5.4, 8.2, 5.4), .quad(10.6, 5.4, 12, 7.6), .quad(13.4, 5.4, 15.8, 5.4), .quad(19.4, 5.4, 19.4, 9.2), .quad(19.4, 14.6, 12, 20), .close])],
    "catFlags": [.path([.move(6, 3.8), .line(6, 20.4)]), .path([.move(6, 4.6), .quad(10.4, 2.8, 14.2, 4.6), .quad(16.6, 5.7, 18.6, 5), .line(18.6, 11.6), .quad(16.6, 12.3, 14.2, 11.2), .quad(10.4, 9.4, 6, 11.2)])],
    "hash": [.path([.move(9.4, 4.4), .line(7.8, 19.6)]), .path([.move(16.2, 4.4), .line(14.6, 19.6)]), .path([.move(4.6, 9.2), .line(20, 9.2)]), .path([.move(4, 14.8), .line(19.4, 14.8)])],
    "link": [.arc(9.2, 14.8, 4.6, 55, 235), .arc(14.8, 9.2, 4.6, -125, 55), .path([.move(9.8, 14.2), .line(14.2, 9.8)])],
    "key": [.circle(8.2, 15.8, 4.4), .path([.move(11.4, 12.6), .line(19.6, 4.4)]), .path([.move(16.4, 7.6), .line(19.2, 10.4)]), .path([.move(13.8, 10.2), .line(16, 12.4)])],
    "minusCircle": [.circle(12, 12, 8.6), .path([.move(7.6, 12), .line(16.4, 12)])],
    "mic": [.rect(9.2, 3.4, 5.6, 11, 2.8), .path([.move(5.8, 11), .quad(5.8, 17.2, 12, 17.2), .quad(18.2, 17.2, 18.2, 11)]), .path([.move(12, 17.2), .line(12, 20.6)]), .path([.move(8.6, 20.6), .line(15.4, 20.6)])],
  ]

  private static let cache = NSCache<NSString, UIImage>()

  /// 按名字取图标 (template)。size 为渲染边长 pt。
  public static func image(_ name: String, size: CGFloat) -> UIImage? {
    guard let elements = glyphs[name] else { return nil }
    let key = "\(name)@\(Int(size * 2))" as NSString
    if let cached = cache.object(forKey: key) { return cached }
    let scale = size / 24
    // 小尺寸光学补偿 (见文件头): 工具栏 17pt 用 1.85, 格子 22pt+ 用 1.7。
    let lineWidth = (size < 18 ? 1.85 : 1.7) * scale
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
    let image = renderer.image { ctx in
      let cg = ctx.cgContext
      cg.setStrokeColor(UIColor.black.cgColor)
      cg.setFillColor(UIColor.black.cgColor)
      cg.setLineWidth(lineWidth)
      cg.setLineCap(.round)
      cg.setLineJoin(.round)
      func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
      for element in elements {
        switch element {
        case .circle(let cx, let cy, let r):
          cg.strokeEllipse(in: CGRect(x: (cx - r) * scale, y: (cy - r) * scale,
                                      width: r * 2 * scale, height: r * 2 * scale))
        case .rect(let x, let y, let w, let h, let r):
          let rect = CGRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale)
          cg.addPath(UIBezierPath(roundedRect: rect, cornerRadius: r * scale).cgPath)
          cg.strokePath()
        case .dot(let cx, let cy, let r):
          cg.fillEllipse(in: CGRect(x: (cx - r) * scale, y: (cy - r) * scale,
                                    width: r * 2 * scale, height: r * 2 * scale))
        case .arc(let cx, let cy, let r, let a0, let a1):
          cg.addArc(center: pt(cx, cy), radius: r * scale,
                    startAngle: a0 * .pi / 180, endAngle: a1 * .pi / 180,
                    clockwise: false)
          cg.strokePath()
        case .path(let commands):
          for command in commands {
            switch command {
            case .move(let x, let y): cg.move(to: pt(x, y))
            case .line(let x, let y): cg.addLine(to: pt(x, y))
            case .quad(let cx, let cy, let x, let y):
              cg.addQuadCurve(to: pt(x, y), control: pt(cx, cy))
            case .cubic(let a, let b, let c, let d, let x, let y):
              cg.addCurve(to: pt(x, y), control1: pt(a, b), control2: pt(c, d))
            case .close: cg.closePath()
            }
          }
          cg.strokePath()
        }
      }
    }.withRenderingMode(.alwaysTemplate)
    cache.setObject(image, forKey: key)
    return image
  }
}
