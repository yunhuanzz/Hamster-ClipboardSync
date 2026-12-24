//
//  QiziIconSet.swift
//  栖字自绘图标集。
//
//  工具栏/工具菜单 16 枚 (菜单栖字标记在 QiziTheme.QiziMark)
//  为 B 版「圆润填充」(用户 2026-12-21 选定): 实心填充 +
//  反白细节 + 灰色双色调点缀。其余图标 (表情分类/底栏/长按
//  菜单等) 保持原线图标语言, 规范见下。
//
//  B 版实现要点 (template 图, 颜色由 tintColor 决定, 浅色
//  墨/深色白/选中反色都自动跟随):
//  - 填充 = alpha 1, 随 tint;
//  - 反白细节 = 挖空 (blendMode .clear 擦 alpha), 透出按钮
//    底色, 深浅/选中态都成立, 不写死背景色;
//  - 灰色点缀 = alpha 0.4 的 tint (次级灰): 浅色下是灰,
//    深色下是暗白, 与预览双色调一致; 点缀压在填充上时先
//    挖空同形再填灰, 避免灰下透出墨色变脏;
//  - 填充形比线版内收一圈 (活区约 4...20), 小尺寸不显笨重,
//    反白线宽 1.9/24, 17pt 下仍读得清。
//
//  线图标规范 (build-109 反馈 PART C, 几何全自绘):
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
    // B 版圆润填充元素 (见文件头):
    /// 实心填充路径; 第二参为圆角描边宽 (网格单位, 0=不描),
    /// 填充+同色描边把尖角磨圆 (箭头/喇叭/铅笔)。
    case fillPath([Cmd], CGFloat)
    case fillRect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    /// 灰色点缀 (alpha 0.4 的 tint)。
    case greyPath([Cmd], CGFloat)
    case greyRect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    case greyDot(CGFloat, CGFloat, CGFloat)
    /// 粗描边 (B 版箭头/滑杆/弧线, 线宽网格单位)。
    case thickPath([Cmd], CGFloat)
    case thickArc(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    /// 反白挖空 (擦 alpha 透出底色)。
    case knockPath([Cmd], CGFloat)
    /// 反白挖空填充 (灰点缀压填充时先挖内芯, 如铅笔压文档)。
    case knockFillPath([Cmd])
    case knockRect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    case knockDot(CGFloat, CGFloat, CGFloat)
    case knockArc(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    /// 实心齿轮: 圆心 + 齿尖半径 (8 齿, 渲染时按极坐标生成)。
    case gear(CGFloat, CGFloat, CGFloat)
  }

  private static let glyphs: [String: [El]] = [
    // 剪贴板工具图标 (2026-12-25 预览 #2 夹板线描, 全表面
    // 同一枚): 板身顶边在夹子 (x 9.2...14.8) 处断开, 夹子
    // 圆角矩形 9.2,2.8,5.6x4 r2, 两条横线 y12/15.5。
    // clipboard 与 clipboardLine 必须逐字同几何 (工具栏/
    // 菜单/设置走前者, 面板空态/卡片走后者), 改一处同步另一处。
    "clipboard": [.path([.move(9.2, 5), .line(8, 5), .quad(5.5, 5, 5.5, 7.5), .line(5.5, 18), .quad(5.5, 20.5, 8, 20.5), .line(16, 20.5), .quad(18.5, 20.5, 18.5, 18), .line(18.5, 7.5), .quad(18.5, 5, 16, 5), .line(14.8, 5)]), .rect(9.2, 2.8, 5.6, 4, 2), .path([.move(8.8, 12), .line(15.2, 12)]), .path([.move(8.8, 15.5), .line(13, 15.5)])],
    "phrases": [.fillPath([.move(6.4, 4.8), .line(17.6, 4.8), .quad(20, 4.8, 20, 7.2), .line(20, 13.4), .quad(20, 15.8, 17.6, 15.8), .line(11.2, 15.8), .line(6.4, 19.6), .line(6.4, 15.8), .quad(4, 15.8, 4, 13.4), .line(4, 7.2), .quad(4, 4.8, 6.4, 4.8), .close], 0), .knockPath([.move(7.2, 8.8), .line(16.8, 8.8)], 1.9), .knockPath([.move(7.2, 12.2), .line(13.6, 12.2)], 1.9)],
    "keyboard": [.fillRect(3.2, 6.4, 17.6, 11.2, 3), .knockDot(6.6, 10.1, 1.05), .knockDot(10.2, 10.1, 1.05), .knockDot(13.8, 10.1, 1.05), .knockDot(17.4, 10.1, 1.05), .knockPath([.move(7.6, 14.3), .line(16.4, 14.3)], 1.9)],
    "customize": [.thickPath([.move(4.2, 7), .line(19.8, 7)], 2.4), .thickPath([.move(4.2, 12), .line(19.8, 12)], 2.4), .thickPath([.move(4.2, 17), .line(19.8, 17)], 2.4), .knockDot(16.2, 7, 2.2), .greyDot(16.2, 7, 1.95), .knockDot(8.2, 12, 2.2), .greyDot(8.2, 12, 1.95), .knockDot(16.2, 17, 2.2), .greyDot(16.2, 17, 1.95)],
    "syncNow": [.thickArc(12, 12, 6.8, -168, -38, 2.5), .fillPath([.move(19.8, 4.4), .line(20.1, 9.8), .line(15, 7.4), .close], 1.2), .thickArc(12, 12, 6.8, 12, 142, 2.5), .fillPath([.move(4.2, 19.6), .line(3.9, 14.2), .line(9, 16.6), .close], 1.2)],
    "settings": [.gear(12, 12, 7.7), .knockDot(12, 12, 2.35)],
    // 复制内容小图标 (2026-12-25 预览 #1 双页叠影): 后页
    // 只露上/右轮廓 (8.5,8 起至 15.5,16.5), 前页矩形
    // 4,8,11.5x12 r2.2 + 两条横线。粘贴提示行文字图标与
    // 折叠临时复制钮共用这一枚, 与剪贴板工具图标 (#2) 区分。
    "tempCopy": [.path([.move(8.5, 8), .line(8.5, 6.2), .quad(8.5, 4, 10.7, 4), .line(16.8, 4), .quad(19, 4, 19, 6.2), .line(19, 14.3), .quad(19, 16.5, 16.8, 16.5), .line(15.5, 16.5)]), .rect(4, 8, 11.5, 12, 2.2), .path([.move(7.3, 12.4), .line(12.3, 12.4)]), .path([.move(7.3, 15.7), .line(10.7, 15.7)])],
    // 跨设备图片 (2026-12-25 预览 #1 山景相框): 相框
    // 3.4,5,17.2x14 r2.4 + 太阳圆 (8.6,10,r1.9) + 山形折线。
    // 工具栏圆形气泡与左侧「拷贝的图片」提示行共用此几何
    // (提示行不改); 预览绿圈只是标注, 不进图标。
    "tempImage": [.rect(3.4, 5, 17.2, 14, 2.4), .circle(8.6, 10, 1.9), .path([.move(4.6, 17.6), .line(10, 12.4), .line(13.4, 15.4), .line(16, 13), .line(19.4, 16.2)])],
    "undoDelete": [.path([.move(8.6, 5.4), .line(4.6, 9.4), .line(8.6, 13.4)]), .path([.move(4.6, 9.4), .line(14, 9.4), .quad(19.4, 9.4, 19.4, 14.8), .quad(19.4, 19.6, 14.6, 19.6), .line(10, 19.6)])],
    "dismissKeyboard": [.thickPath([.move(5.6, 8), .line(12, 14.4), .line(18.4, 8)], 2.6), .thickPath([.move(7.4, 18.8), .line(16.6, 18.8)], 2.4)],
    "collapseUp": [.path([.move(6, 16), .line(12, 10), .line(18, 16)]), .path([.move(5, 5), .line(19, 5)])],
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
    "keyboardHeight": [.thickPath([.move(5.2, 4.6), .line(18.8, 4.6)], 2.4), .thickPath([.move(5.2, 19.4), .line(18.8, 19.4)], 2.4), .fillPath([.move(12, 6.9), .line(15.8, 11), .line(13.4, 11), .line(13.4, 13), .line(15.8, 13), .line(12, 17.1), .line(8.2, 13), .line(10.6, 13), .line(10.6, 11), .line(8.2, 11), .close], 1)],
    "keySound": [.fillPath([.move(4.2, 9.8), .line(8, 9.8), .line(13.6, 5), .line(13.6, 19), .line(8, 14.2), .line(4.2, 14.2), .close], 1.3), .thickArc(14.6, 12, 3.7, -52, 52, 2.3), .thickArc(14.6, 12, 6.5, -52, 52, 2.3)],
    "vibration": [.fillRect(8.5, 3.6, 7, 16.8, 2.4), .knockPath([.move(10.8, 17.6), .line(13.2, 17.6)], 1.15), .thickArc(6.4, 12, 2.8, 125, 235, 2.3), .thickArc(17.6, 12, 2.8, -55, 55, 2.3)],
    "swipeUp": [.fillPath([.move(12, 4.8), .line(17.6, 11), .line(13.9, 11), .line(13.9, 18.2), .line(10.1, 18.2), .line(10.1, 11), .line(6.4, 11), .close], 1.2), .thickPath([.move(5, 20.4), .line(19, 20.4)], 2.4)],
    "candidateFont": [.thickPath([.move(4.4, 18.6), .line(10.2, 5.4), .line(16, 18.6)], 2.6), .thickPath([.move(6.4, 14.4), .line(14, 14.4)], 2.3), .thickPath([.move(17, 18.6), .line(19.4, 13.2), .line(21.6, 18.6)], 2.2)],
    // 键盘上的表情键: 线版圆脸 (描边圆 + 点眼 + 弧嘴),
    // 与分类栏 catSmileys 同几何、略放大光学尺寸。旧 B 版
    // 实心圆脸在键帽上是一块重墨盘, 与冷灰键面不合
    // (用户反馈太深太重); 线版配 ink2 前景色 (系统键档)
    // 与其余功能键同重量。工具栏/菜单的 B 版填充图标不变。
    "emojiKey": [.circle(12, 12, 8.6), .dot(8.9, 10.2, 1.15), .dot(15.1, 10.2, 1.15), .path([.move(8.2, 14.2), .quad(12, 17.4, 15.8, 14.2)])],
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
    // 工具面板线图标 (用户批准的截图逻辑: 圆泡里线图标,
    // 不是实心): clipboard-list / book / keyboard / sliders /
    // gear / unfold-vertical / AA / volume / vibration / swipe。
    // 与实心版同 id 加 Line 后缀, 工具栏仍用实心版。
    "clipboardLine": [.path([.move(9.2, 5), .line(8, 5), .quad(5.5, 5, 5.5, 7.5), .line(5.5, 18), .quad(5.5, 20.5, 8, 20.5), .line(16, 20.5), .quad(18.5, 20.5, 18.5, 18), .line(18.5, 7.5), .quad(18.5, 5, 16, 5), .line(14.8, 5)]), .rect(9.2, 2.8, 5.6, 4, 2), .path([.move(8.8, 12), .line(15.2, 12)]), .path([.move(8.8, 15.5), .line(13, 15.5)])],
    "phrasesLine": [.path([.move(6.4, 3.8), .line(17.8, 3.8), .quad(19.6, 3.8, 19.6, 5.6), .line(19.6, 18.6), .quad(19.6, 20.2, 18, 20.2), .line(6.4, 20.2), .close]), .path([.move(6.4, 3.8), .line(6.4, 20.2)]), .path([.move(9.6, 8.2), .line(16.4, 8.2)]), .path([.move(9.6, 11.8), .line(14.6, 11.8)])],
    "keyboardLine": [.rect(3.2, 6.2, 17.6, 11.6, 2.8), .dot(6.8, 10, 0.95), .dot(10.4, 10, 0.95), .dot(14, 10, 0.95), .dot(17.4, 10, 0.95), .path([.move(7.8, 14.4), .line(16.2, 14.4)])],
    "customizeLine": [.path([.move(4, 7), .line(20, 7)]), .path([.move(4, 12), .line(20, 12)]), .path([.move(4, 17), .line(20, 17)]), .circle(16, 7, 2.1), .circle(8, 12, 2.1), .circle(16, 17, 2.1)],
    "settingsLine": [.circle(12, 12, 3.1), .path([.move(12, 3.4), .line(12, 6)]), .path([.move(12, 18), .line(12, 20.6)]), .path([.move(3.4, 12), .line(6, 12)]), .path([.move(18, 12), .line(20.6, 12)]), .path([.move(5.9, 5.9), .line(7.8, 7.8)]), .path([.move(16.2, 16.2), .line(18.1, 18.1)]), .path([.move(18.1, 5.9), .line(16.2, 7.8)]), .path([.move(7.8, 16.2), .line(5.9, 18.1)])],
    "keyboardHeightLine": [.path([.move(7.4, 8.6), .line(12, 4.2), .line(16.6, 8.6)]), .path([.move(7.4, 15.4), .line(12, 19.8), .line(16.6, 15.4)]), .path([.move(5, 12), .line(19, 12)])],
    "candidateFontLine": [.path([.move(3.6, 19), .line(8.6, 5.6), .line(13.6, 19)]), .path([.move(5.4, 14.6), .line(11.8, 14.6)]), .path([.move(15.4, 19), .line(18.2, 11.4), .line(21, 19)]), .path([.move(16.4, 16.4), .line(20, 16.4)])],
    "keySoundLine": [.path([.move(4, 9.8), .line(8, 9.8), .line(13.4, 5.2), .line(13.4, 18.8), .line(8, 14.2), .line(4, 14.2), .close]), .arc(14.8, 12, 3.6, -52, 52), .arc(14.8, 12, 6.4, -52, 52)],
    "vibrationLine": [.rect(8.6, 3.8, 6.8, 16.4, 2.2), .path([.move(10.9, 17.4), .line(13.1, 17.4)]), .arc(6.2, 12, 2.8, 125, 235), .arc(17.8, 12, 2.8, -55, 55)],
    "swipeUpLine": [.path([.move(12, 4.6), .line(17.2, 10.4), .line(13.8, 10.4), .line(13.8, 17.6), .line(10.2, 17.6), .line(10.2, 10.4), .line(6.8, 10.4), .close]), .path([.move(5, 20.6), .line(19, 20.6)])],
    "mic": [.greyRect(9.3, 3.2, 5.4, 10.8, 2.7), .thickPath([.move(5.6, 10.6), .quad(5.6, 17.4, 12, 17.4), .quad(18.4, 17.4, 18.4, 10.6)], 2.3), .thickPath([.move(12, 17.4), .line(12, 20.3)], 2.3), .thickPath([.move(8.8, 20.7), .line(15.2, 20.7)], 2.3)],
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
      cg.setLineCap(.round)
      cg.setLineJoin(.round)
      func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
      func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGRect {
        CGRect(x: (cx - r) * scale, y: (cy - r) * scale,
               width: r * 2 * scale, height: r * 2 * scale)
      }
      func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
        let rect = CGRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale)
        cg.addPath(UIBezierPath(roundedRect: rect, cornerRadius: r * scale).cgPath)
      }
      func build(_ commands: [Cmd]) {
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
      }
      func arc(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ a0: CGFloat, _ a1: CGFloat) {
        cg.addArc(center: pt(cx, cy), radius: r * scale,
                  startAngle: a0 * .pi / 180, endAngle: a1 * .pi / 180,
                  clockwise: false)
      }
      // 灰色点缀: alpha 0.4 的 tint (template 下 alpha 保留,
      // 深浅/选中反色自动成立, 见文件头)。
      let grey = UIColor.black.withAlphaComponent(0.4).cgColor
      for element in elements {
        // 每元素重置状态, 粗/灰/挖空不串到后面的线元素。
        cg.setBlendMode(.normal)
        cg.setStrokeColor(UIColor.black.cgColor)
        cg.setFillColor(UIColor.black.cgColor)
        cg.setLineWidth(lineWidth)
        switch element {
        case .circle(let cx, let cy, let r):
          cg.strokeEllipse(in: ellipse(cx, cy, r))
        case .rect(let x, let y, let w, let h, let r):
          rounded(x, y, w, h, r)
          cg.strokePath()
        case .dot(let cx, let cy, let r):
          cg.fillEllipse(in: ellipse(cx, cy, r))
        case .arc(let cx, let cy, let r, let a0, let a1):
          arc(cx, cy, r, a0, a1)
          cg.strokePath()
        case .path(let commands):
          build(commands)
          cg.strokePath()
        case .fillPath(let commands, let smooth):
          cg.setLineWidth(smooth * scale)
          build(commands)
          cg.drawPath(using: smooth > 0 ? .fillStroke : .fill)
        case .fillRect(let x, let y, let w, let h, let r):
          rounded(x, y, w, h, r)
          cg.fillPath()
        case .greyPath(let commands, let smooth):
          cg.setFillColor(grey)
          cg.setStrokeColor(grey)
          cg.setLineWidth(smooth * scale)
          build(commands)
          cg.drawPath(using: smooth > 0 ? .fillStroke : .fill)
        case .greyRect(let x, let y, let w, let h, let r):
          cg.setFillColor(grey)
          rounded(x, y, w, h, r)
          cg.fillPath()
        case .greyDot(let cx, let cy, let r):
          cg.setFillColor(grey)
          cg.fillEllipse(in: ellipse(cx, cy, r))
        case .thickPath(let commands, let width):
          cg.setLineWidth(width * scale)
          build(commands)
          cg.strokePath()
        case .thickArc(let cx, let cy, let r, let a0, let a1, let width):
          cg.setLineWidth(width * scale)
          arc(cx, cy, r, a0, a1)
          cg.strokePath()
        case .knockPath(let commands, let width):
          cg.setBlendMode(.clear)
          cg.setLineWidth(width * scale)
          build(commands)
          cg.strokePath()
        case .knockFillPath(let commands):
          cg.setBlendMode(.clear)
          build(commands)
          cg.fillPath()
        case .knockRect(let x, let y, let w, let h, let r):
          cg.setBlendMode(.clear)
          rounded(x, y, w, h, r)
          cg.fillPath()
        case .knockDot(let cx, let cy, let r):
          cg.setBlendMode(.clear)
          cg.fillEllipse(in: ellipse(cx, cy, r))
        case .knockArc(let cx, let cy, let r, let a0, let a1, let width):
          cg.setBlendMode(.clear)
          cg.setLineWidth(width * scale)
          arc(cx, cy, r, a0, a1)
          cg.strokePath()
        case .gear(let cx, let cy, let tip):
          // 8 齿实心齿轮: 齿根半径 0.8*齿尖, 齿顶/齿根半角
          // 10°/16°, 齿间补根圆中点; 填充+同色描边磨圆齿角。
          let root = tip * 0.8
          let offsets: [(Double, CGFloat)] = [(-16, root), (-10, tip), (10, tip), (16, root)]
          for tooth in 0..<8 {
            let center = Double(tooth) * 45 - 90
            for (offset, radius) in offsets {
              let angle = (center + offset) * Double.pi / 180
              let point = pt(cx + radius * CGFloat(cos(angle)),
                             cy + radius * CGFloat(sin(angle)))
              if tooth == 0 && offset == -16 { cg.move(to: point) } else { cg.addLine(to: point) }
            }
            let mid = (center + 22.5) * Double.pi / 180
            cg.addLine(to: pt(cx + root * CGFloat(cos(mid)),
                              cy + root * CGFloat(sin(mid))))
          }
          cg.closePath()
          cg.setLineWidth(1.5 * scale)
          cg.drawPath(using: .fillStroke)
        }
      }
    }.withRenderingMode(.alwaysTemplate)
    cache.setObject(image, forKey: key)
    return image
  }
}
