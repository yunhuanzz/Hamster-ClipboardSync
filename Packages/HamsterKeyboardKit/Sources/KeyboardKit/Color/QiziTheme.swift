//
//  QiziTheme.swift
//  栖字 UI v4 设计 token（见仓库外 hamster-redesign/design-spec.md）
//  冷灰扁平画布 + 纯白大圆角键、无阴影；绿色仅表示同步成功。
//

import HamsterKit
import UIKit

public enum QiziTheme {
  private static func rgb(_ hex: UInt32) -> UIColor {
    UIColor(
      red: CGFloat((hex >> 16) & 0xff) / 255,
      green: CGFloat((hex >> 8) & 0xff) / 255,
      blue: CGFloat(hex & 0xff) / 255,
      alpha: 1)
  }

  /// 键盘画布。浅色 #E0E0E8: build-112 反馈截图逐像素采样,
  /// 系统键盘底区 (地球/麦克风一带) 为 #E0E0E8, 旧画布
  /// #E1E2E6 色相偏绿、蓝通道差 2, 与底区之间有一道可见
  /// 色差缝 (面板底边)。改同值后不透明回落也与系统底同色。
  /// 深色对齐系统深色键盘底 #1C1C1E (无深色截图采样, 待真机核)。
  public static func canvas(dark: Bool) -> UIColor { rgb(dark ? 0x1C1C1E : 0xE0E0E8) }

  /// 某背景色是否就是默认画布 (无自定义配色方案): 根视图/
  /// 表情/符号面板据此决定走半透明玻璃底还是尊重配色方案
  /// 的不透明 backColor。按 RGBA 分量容差比较, 不靠对象相等。
  public static func isDefaultCanvas(_ color: UIColor?, dark: Bool) -> Bool {
    guard let color else { return true }
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    guard color.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
          canvas(dark: dark).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    else { return false }
    return abs(r1 - r2) < 0.01 && abs(g1 - g2) < 0.01
      && abs(b1 - b2) < 0.01 && a1 > 0.5
  }
  /// 键帽（功能键同底，靠字色退后）。浅色 #F5F5F7 为参考截图键面
  /// 采样值 (非纯白, 与画布的明度差比纯白柔和); 深色 #2C2C2E。
  public static func key(dark: Bool) -> UIColor { rgb(dark ? 0x2C2C2E : 0xF5F5F7) }
  /// 按下态 (build-109 用户: 按下颜色太不明显, 加深)。
  /// 浅色 #D8D9DE -> #B7B9C1 (明显深于画布 #E1E2E6 一档
  /// 以上, 按下/未按一眼可分); 深色 #3A3A3C -> #55555B
  /// (深色下靠提亮拉开与键帽 #2C2C2E 的差距)。本 token
  /// 同时是 shift 锁定态/工具栏钮按下/设置行按下底色,
  /// 一并变明显, 语义一致。
  public static func keyPressed(dark: Bool) -> UIColor { rgb(dark ? 0x55555B : 0xB7B9C1) }
  /// 主文字
  public static func ink(dark: Bool) -> UIColor { rgb(dark ? 0xF2F2F4 : 0x1A1A1C) }
  /// 次文字（功能键/次选）
  public static func ink2(dark: Bool) -> UIColor { rgb(dark ? 0xC9C9D1 : 0x3C3C42) }
  /// 提示文字（空格键字/设置副标题/分组标题）。HIG 审计 2026-12-20:
  /// 旧值 #8A8A92 在浅色画布上仅 2.65:1、深色卡片上 4.07:1, 均低于
  /// 4.5:1 (accessibility.md › Vision); 改为浅 #5F5F68 (画布 4.88:1 /
  /// 卡片 5.80:1)、深 #A6A6AE (卡片 5.77:1 / 画布 7.04:1), 仍是冷灰。
  public static func ink3(dark: Bool) -> UIColor { rgb(dark ? 0xA6A6AE : 0x5F5F68) }
  /// meta/禁用文字（设置行数值）。旧值浅 #A6A6AE 2.22:1 / 深 #6E6E76
  /// 2.76:1 (卡片底) 不达标; 改浅 #6E6E76 (4.64:1)、深 #9C9CA4 (5.11:1)。
  public static func ink4(dark: Bool) -> UIColor { rgb(dark ? 0x9C9CA4 : 0x6E6E76) }
  /// 强调绿：仅同步成功/剪贴板同步，不作通用强调色。旧浅 #07C160 在
  /// 卡片上 2.19:1、深 #0A9D52 3.95:1; 改浅 #05803D (4.63:1)、
  /// 深 #22B573 (5.26:1), 仍为同一绿色相。
  public static func accent(dark: Bool) -> UIColor { rgb(dark ? 0x22B573 : 0x05803D) }
  /// 选中/已启用/已固定状态 (工具菜单开关、定制工具栏
  /// 已上栏贴纸、设置页已上栏行、档位条选中 pill、布局气泡
  /// 高亮共用): 主题色的浅色调 (light tint) 圆底 + 主题色
  /// 图标, 不再写死冷灰蓝——用户在偏好设置换主题色, 这里
  /// 跟着换。状态不只靠颜色: 菜单另有档位徽标文字、定制池/
  /// 设置行另有 ✓ 徽标 (apple_design color.md)。
  public static func selectedTintBackground(dark: Bool) -> UIColor {
    blend(themeColor(dark: dark), with: key(dark: dark),
          themeWeight: dark ? 0.42 : 0.18)
  }
  /// 浅色调圆底上的图标/选中 pill 字色 = 主题色本身
  /// (深色已提亮一档保证可读)。
  public static func selectedTintIcon(dark: Bool) -> UIColor {
    themeColor(dark: dark)
  }
  /// 状态徽标小药丸底 (圆右上角档位名/✓): 主题色浅调,
  /// 比圆底再浅一档, 压在圆边缘也读得清。
  public static func selectedTintBadgeBackground(dark: Bool) -> UIColor {
    blend(themeColor(dark: dark), with: key(dark: dark),
          themeWeight: dark ? 0.34 : 0.13)
  }
  /// 徽标药丸上的字/✓ 色 = 主题色。
  public static func selectedTintBadgeText(dark: Bool) -> UIColor {
    themeColor(dark: dark)
  }
  /// 发丝分隔线
  public static func hairline(dark: Bool) -> UIColor {
    // 「增强对比度」开启时加深发丝线 (liquid-glass.md › Review checklist 5)。
    let boosted = UIAccessibility.isDarkerSystemColorsEnabled
    return dark
      ? UIColor(red: 1, green: 1, blue: 1, alpha: boosted ? 0.22 : 0.07)
      : UIColor(red: 26 / 255, green: 26 / 255, blue: 28 / 255, alpha: boosted ? 0.18 : 0.06)
  }
  /// 浅灰胶囊/分段控件轨道（候选首位浅色同此，深色见 firstCandidateCapsule）
  public static func capsule(dark: Bool) -> UIColor { rgb(dark ? 0x3A3A3C : 0xEFEFF2) }
  /// 首位候选胶囊（候选栏本身无背景）: 与键帽同色, 在画布上只浮起
  /// 一档, 不再用纯白大胶囊 (用户 2026-12-20: 胶囊不好看)。
  public static func firstCandidateCapsule(dark: Bool) -> UIColor { key(dark: dark) }
  /// 发送/前往键底 = 键盘主题色 (默认墨青; 换行等普通
  /// primary 仍用白键)。深色档主题色已提亮, 字色按亮度
  /// 在白/深墨之间选, 自定义浅色也不会白字看不见。
  public static func sendKey(dark: Bool) -> UIColor { themeColor(dark: dark) }
  public static func sendKeyText(dark: Bool) -> UIColor {
    onColorText(themeColor(dark: dark))
  }
  /// 墨底上的字色 (设置页分段指示/按钮, 与主题色无关):
  /// 浅色墨底白字, 深色浅墨底深字。
  public static func onInkText(dark: Bool) -> UIColor {
    rgb(dark ? 0x1A1A1C : 0xFFFFFF)
  }
  /// 工具栏圆形钮底
  public static func toolCircle(dark: Bool) -> UIColor { key(dark: dark) }
  /// 面板底 (首版安静的墨: 扁平白卡落在冷灰画布上, 无玻璃
  /// 无阴影; 深色抬升一档 #2C2C33 与键帽同级)。工具菜单/
  /// 剪贴板/常用语等整面板共用, 不再各处玻璃平涂。
  public static func panel(dark: Bool) -> UIColor { rgb(dark ? 0x2C2C33 : 0xFFFFFF) }
  /// 开关开态圆底: 墨盘 (与发送键同一最高对比语言, CTA
  /// 靠对比度胜出); 深色反转白盘。关态走 capsule 灰圆。
  public static func toggleOn(dark: Bool) -> UIColor { sendKey(dark: dark) }
  public static func toggleOnIcon(dark: Bool) -> UIColor { sendKeyText(dark: dark) }

  /// 按键字重 token (build-109 反馈: regular 太细、旧 medium
  /// 又太粗): 取两者之间 0.12, 全键盘键面共用; 发送/前往
  /// 强调键再加一档到 semibold 0.30。
  public static let keyLabelWeight = UIFont.Weight(rawValue: 0.12)
  public static let emphasizedKeyLabelWeight = UIFont.Weight(rawValue: 0.30)
  /// 符号字重 (build-114 反馈: 符号要和文字一样粗): 标点
  /// 笔画本来就细, 同字重下比汉字显细一档, 升到 semibold
  /// 档才与键面文字同等墨量。符号列/符号面板/标点键共用。
  public static let symbolWeight = UIFont.Weight(rawValue: 0.30)

  // MARK: - 键盘主题色 / 候选词颜色 (偏好设置)

  /// 8 个默认低饱和色 (名字, hex): 墨青为默认。设置页
  /// 色卡与键盘共用这一份, 不复制色值免得漂移。
  public static let colorPresets: [(name: String, hex: String)] = [
    ("墨青", "#33565E"), ("靛蓝", "#3E5C8A"),
    ("青绿", "#3F7A5E"), ("青碧", "#2F7A78"),
    ("赭橙", "#B06A3B"), ("紫棠", "#6E5A8E"),
    ("粉红", "#B05C7A"), ("墨灰", "#4A4A52"),
  ]
  public static let defaultThemeHex = "#33565E"

  /// "#RRGGBB" / "RRGGBB" -> UIColor, 解析不了返回 nil。
  public static func color(fromHex hex: String?) -> UIColor? {
    guard var text = hex?.trimmingCharacters(in: .whitespaces),
          !text.isEmpty else { return nil }
    if text.hasPrefix("#") { text.removeFirst() }
    guard text.count == 6, let value = UInt32(text, radix: 16)
    else { return nil }
    return rgb(value)
  }

  /// UIColor -> "#RRGGBB" (取 sRGB 分量, alpha 丢弃)。
  public static func hexString(from color: UIColor) -> String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    color.getRed(&r, green: &g, blue: &b, alpha: &a)
    return String(
      format: "#%02X%02X%02X",
      Int((min(1, max(0, r)) * 255).rounded()),
      Int((min(1, max(0, g)) * 255).rounded()),
      Int((min(1, max(0, b)) * 255).rounded()))
  }

  /// 两色混合: themeWeight 为第一色的权重。
  public static func blend(
    _ color: UIColor, with other: UIColor, themeWeight: CGFloat
  ) -> UIColor {
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    guard color.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
          other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    else { return color }
    let w = min(1, max(0, themeWeight))
    return UIColor(
      red: r1 * w + r2 * (1 - w), green: g1 * w + g2 * (1 - w),
      blue: b1 * w + b2 * (1 - w), alpha: 1)
  }

  /// 相对亮度 (WCAG), 选字色/判断深色提亮用。
  public static func luminance(_ color: UIColor) -> CGFloat {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
    func lin(_ v: CGFloat) -> CGFloat {
      v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
  }

  /// 压在某色上的字色: 底够深用白, 底浅用深墨。
  public static func onColorText(_ color: UIColor) -> UIColor {
    luminance(color) > 0.32 ? rgb(0x1A1A1C) : .white
  }

  /// 深色模式把颜色往白提一档 (低饱和深色在深画布上
  /// 会糊); 浅色原样。提亮量随原亮度: 越暗提得越多。
  static func adjusted(_ color: UIColor, dark: Bool) -> UIColor {
    guard dark else { return color }
    let lum = luminance(color)
    let weight: CGFloat = lum < 0.04 ? 0.62 : (lum < 0.12 ? 0.72 : 0.85)
    return blend(color, with: .white, themeWeight: weight)
  }

  /// 旧版 qiziColorTheme 名字 -> 基础色 (没存 hex 时的
  /// 迁移回落; default/未知返回 nil 走墨青)。
  static func legacyThemeColor(_ theme: String?) -> UIColor? {
    switch theme?.lowercased() {
    case "green", "绿", "绿色": return rgb(0x3F7A5E)
    case "blue", "蓝", "蓝色": return rgb(0x3E5C8A)
    case "orange", "橙", "橙色": return rgb(0xB06A3B)
    case "purple", "紫", "紫色": return rgb(0x6E5A8E)
    case "pink", "粉", "粉色": return rgb(0xB05C7A)
    case "teal", "青", "青色": return rgb(0x2F7A78)
    default: return nil
    }
  }

  /// 键盘主题色 (工具面板开关态/徽标/发送键): 存的 hex
  /// 优先, 其次旧主题名, 都没有用默认墨青。每次调用现读
  /// App Group defaults, 设置页改完重开键盘/面板即生效。
  public static func themeColor(
    legacyTheme: String? = nil, dark: Bool
  ) -> UIColor {
    let base = color(fromHex: UserDefaults.hamster.qiziThemeColorHex)
      ?? legacyThemeColor(legacyTheme)
      ?? color(fromHex: defaultThemeHex)!
    return adjusted(base, dark: dark)
  }

  /// 候选词颜色 (首选候选高亮): 跟随主题色开时同主题色;
  /// 关时用单独存的 hex, 没存过回落主题色。
  public static func candidateColor(
    legacyTheme: String? = nil, dark: Bool
  ) -> UIColor {
    if UserDefaults.hamster.qiziCandidateColorFollowsTheme {
      return themeColor(legacyTheme: legacyTheme, dark: dark)
    }
    guard let base = color(
      fromHex: UserDefaults.hamster.qiziCandidateColorHex)
    else { return themeColor(legacyTheme: legacyTheme, dark: dark) }
    return adjusted(base, dark: dark)
  }

  /// 兼容旧调用点: 主题强调色现在恒有值 (默认墨青),
  /// 不再返回 nil 表示无主题。
  public static func themeAccent(_ theme: String?, dark: Bool) -> UIColor? {
    themeColor(legacyTheme: theme, dark: dark)
  }

  /// 主题发送键文字色 (按主题色亮度选白/深墨)。
  public static func themeSendKeyText(dark: Bool) -> UIColor {
    onColorText(themeColor(dark: dark))
  }
}

/// 栖字图标语言: 工具栏/工具菜单 16 枚 B 版圆润填充
/// (用户 2026-12-21 选定), 其余自绘线图标, 共用 QiziIconSet
/// (24 网格, 规范见该文件头), 不再用 SF Symbols 拼凑
/// (同一层级粗细/光学尺寸不一致, 用户: 简陋)。这里的常量是
/// 图标 id (= QiziIconSet 的名字), 设置页 ToolbarSettingsRootView
/// 的映射表与这里一一对应, 改名同步改那边。
public enum QiziIcons {
  public static let clipboard = "clipboard"
  public static let phrases = "phrases"
  public static let switchLayout = "keyboard"
  public static let customize = "customize"
  public static let syncNow = "syncNow"
  public static let settings = "settings"
  public static let dismissKeyboard = "dismissKeyboard"
  public static let collapseUp = "collapseUp"
  public static let back = "back"
  public static let delete = "delete"
  public static let tempCopy = "tempCopy"
  public static let tempImage = "tempImage"
  public static let undoDelete = "undoDelete"
  public static let lock = "lock"
  public static let lockOpen = "lockOpen"
  public static let trash = "trash"
  public static let pin = "pin"
  public static let forget = "forget"
  public static let check = "check"
  public static let xmark = "xmark"
  public static let plus = "plus"
  public static let pencil = "pencil"
  public static let keyboardHeight = "keyboardHeight"
  public static let keySound = "keySound"
  public static let keySoundOff = "keySoundOff"
  public static let vibration = "vibration"
  public static let swipeUp = "swipeUp"
  public static let candidateFont = "candidateFont"
  public static let mic = "mic"
  // 工具面板线图标 (圆泡里用线版, 工具栏仍实心版)。
  public static let clipboardLine = "clipboardLine"
  public static let phrasesLine = "phrasesLine"
  public static let keyboardLine = "keyboardLine"
  public static let customizeLine = "customizeLine"
  public static let settingsLine = "settingsLine"
  public static let keyboardHeightLine = "keyboardHeightLine"
  public static let candidateFontLine = "candidateFontLine"
  public static let keySoundLine = "keySoundLine"
  public static let vibrationLine = "vibrationLine"
  public static let swipeUpLine = "swipeUpLine"

  /// 工具栏圆钮内图标边长 (35pt 圆钮里 23pt, build-118 反馈
  /// 再加大; 图标 24 网格自带内边距, 字形不贴圆边不裁剪)。
  public static let toolbarIconSize: CGFloat = 17
  /// 菜单格子图标边长 (4 列大格圆直径上限 48 时的边长,
  /// 行高不足时格子内同比例缩小)。
  public static let tileIconSize: CGFloat = 34
  /// 底栏 (符号/表情分类) 图标边长。
  public static let bottomBarIconSize: CGFloat = 19

  public static func image(_ name: String, size: CGFloat) -> UIImage? {
    QiziIconSet.image(name, size: size)
  }

  /// SF Symbols 线条图标 (首版规格: 工具图标用系统符号同名
  /// 线条, 21pt 光学尺寸/regular 圆头, 不自绘填充——自绘
  /// 填充版粗细光学尺寸不一致正是观感降级根源)。未知 id
  /// 回落自绘集, 不空白。
  public static func symbolImage(_ name: String, size: CGFloat = 22) -> UIImage? {
    // 收起/展开候选改回旧版 chevron+横线 (2026-12-24 预览 B),
    // SF 无同形符号, 自绘 24 网格与预览同路径。
    if name == dismissKeyboard { return chevronLineImage(down: true, size: size) }
    if name == collapseUp { return chevronLineImage(down: false, size: size) }
    // 2026-12-25 预览定版四枚走自绘线描, 不再借 SF 近似形
    // (list.bullet.clipboard/doc.on.doc/photo/
    // arrow.uturn.backward 与定版几何都不同): 剪贴板 #2
    // 夹板线描 (工具菜单/工具栏/设置/定制/设置预览全表面
    // 都经 symbolImage 或 image 取同一枚), 复制内容 #1
    // 双页叠影, 跨设备图片 #1 山景相框, 撤回回转箭头。
    // template 单色, tint 决定黑/灰/深色反白。
    if [clipboard, clipboardLine, tempCopy, tempImage, undoDelete]
      .contains(name) {
      return image(name, size: size)
    }
    let symbol: String?
    switch name {
    case phrases: symbol = "book"
    case switchLayout: symbol = "keyboard"
    case customize: symbol = "slider.horizontal.3"
    case settings: symbol = "gearshape"
    case keyboardHeight: symbol = "arrow.up.and.down"
    case candidateFont: symbol = "textformat.size"
    case keySound: symbol = "speaker.wave.2"
    case keySoundOff: symbol = "speaker.slash"
    case xmark: symbol = "xmark"
    case vibration: symbol = "waveform"
    case swipeUp: symbol = "arrow.up.to.line"
    case syncNow: symbol = "arrow.triangle.2.circlepath"
    case dismissKeyboard: symbol = "chevron.down"
    case collapseUp: symbol = "chevron.up"
    case back: symbol = "chevron.left"
    case mic: symbol = "mic"
    default: symbol = nil
    }
    guard let symbol else { return image(name, size: size) }
    let config = UIImage.SymbolConfiguration(
      pointSize: size, weight: .regular, scale: .medium)
    return UIImage(systemName: symbol, withConfiguration: config)?
      .withRenderingMode(.alwaysTemplate)
  }

  /// chevron + 横线 (旧版收起/展开图标): 下 = ∨ 上横线在下,
  /// 上 = ∧ 横线在上, 与预览 B 路径一致 (m6 8 6 6 6-6 / M5 19h14)。
  public static func chevronLineImage(down: Bool, size: CGFloat) -> UIImage {
    let scale = size / 24
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
    let image = renderer.image { ctx in
      let cg = ctx.cgContext
      cg.setStrokeColor(UIColor.label.cgColor)
      cg.setLineWidth(1.9 * scale)
      cg.setLineCap(.round); cg.setLineJoin(.round)
      func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x*scale, y: y*scale) }
      if down {
        cg.move(to: pt(6,8)); cg.addLine(to: pt(12,14)); cg.addLine(to: pt(18,8))
        cg.move(to: pt(5,19)); cg.addLine(to: pt(19,19))
      } else {
        cg.move(to: pt(6,16)); cg.addLine(to: pt(12,10)); cg.addLine(to: pt(18,16))
        cg.move(to: pt(5,5)); cg.addLine(to: pt(19,5))
      }
      cg.strokePath()
    }
    return image.withRenderingMode(.alwaysTemplate)
  }

  /// 墨色动态色 (跟随 trait 深浅, 与 QiziTheme.ink 同值):
  /// 符号/表情底栏没有 keyboardContext 深浅时用。
  public static let ink = UIColor { QiziTheme.ink(dark: $0.userInterfaceStyle == .dark) }
  public static let ink2 = UIColor { QiziTheme.ink2(dark: $0.userInterfaceStyle == .dark) }
  public static let ink3 = UIColor { QiziTheme.ink3(dark: $0.userInterfaceStyle == .dark) }
  public static let keyBackground = UIColor { QiziTheme.key(dark: $0.userInterfaceStyle == .dark) }
  public static let capsuleBackground = UIColor { QiziTheme.capsule(dark: $0.userInterfaceStyle == .dark) }
  public static let panelBackground = UIColor { QiziTheme.panel(dark: $0.userInterfaceStyle == .dark) }
  public static let toggleOnBackground = UIColor { QiziTheme.toggleOn(dark: $0.userInterfaceStyle == .dark) }
  public static let toggleOnIcon = UIColor { QiziTheme.toggleOnIcon(dark: $0.userInterfaceStyle == .dark) }
  /// 画布色 (选中分类圆钮里图标的反色)。
  public static let canvas = UIColor { QiziTheme.canvas(dark: $0.userInterfaceStyle == .dark) }
  /// 玻璃面板内的卡片底: 半透明白 (浅) / 半透明白低 alpha (深),
  /// 让玻璃材质透出来, 不再是实心白卡压在玻璃上。
  public static let cardBackground = UIColor { trait in
    trait.userInterfaceStyle == .dark
      ? UIColor.white.withAlphaComponent(0.09)
      : UIColor.white.withAlphaComponent(0.30)
  }
  /// 选中/已启用/已固定 tint 圆底 (动态色版, 见 QiziTheme)。
  public static let selectedTintBackground = UIColor {
    QiziTheme.selectedTintBackground(dark: $0.userInterfaceStyle == .dark)
  }
  /// tint 圆上的图标/徽标字色 (动态色版)。
  public static let selectedTintIcon = UIColor {
    QiziTheme.selectedTintIcon(dark: $0.userInterfaceStyle == .dark)
  }
  /// 状态徽标药丸底 (动态色版)。
  public static let selectedTintBadgeBackground = UIColor {
    QiziTheme.selectedTintBadgeBackground(dark: $0.userInterfaceStyle == .dark)
  }
  /// 徽标药丸字/✓ 色 (动态色版)。
  public static let selectedTintBadgeText = UIColor {
    QiziTheme.selectedTintBadgeText(dark: $0.userInterfaceStyle == .dark)
  }
}

/// 九宫格共享几何 (中文九键与数字九宫格同一套, 按压/上滑
/// 气泡与键面尺寸只从这里取, 两处不许再各写一份):
/// 之前中文键 insets 4pt/边列 17.3%、数字键 insets 3pt/
/// 边列 16.5%, 同宽屏幕上键面 77.7×48 vs 81.8×50 (393pt
/// 宽、行高 56), 气泡头虽同为 80×92, 相对键面的宽窄与
/// 底边锚点 (键面底 = 行底 − insets.bottom) 都不同,
/// 看着就是两个大小。统一后两处键面、气泡、颈、标签
/// 逐项相等。
public enum QiziNineGridGeometry {
  /// 竖屏手机按键 insets (键间隙 8pt); 横屏/iPad 回落
  /// 各 provider 的 3pt (两处同值, 仍相等)。
  public static let portraitKeyInsets = UIEdgeInsets(
    top: 4, left: 4, bottom: 4, right: 4)
  public static let fallbackKeyInsets = UIEdgeInsets(
    top: 3, left: 3, bottom: 3, right: 3)
  /// 边列 (符号列/右列/底行首尾键) 宽度占比 (竖屏)。
  public static let portraitEdgeWidthPercentage: CGFloat = 0.173
  /// 键帽圆角: 中文九键与数字九键共用同一值 (此前中文
  /// 16、数字落 14 分支, 同尺寸键面看着圆角不一样;
  /// 2026-12-28 反馈)。左符号列 (nonStandard) 同引此值。
  public static let keyCornerRadius: CGFloat = 16
  /// 按压/上滑气泡固定尺寸, 与键面无关。
  public static let calloutPopSize = CGSize(width: 80, height: 92)
  /// 气泡颈宽 (固定, 不随键面宽变化)。
  public static let calloutNeckWidth: CGFloat = 56
  /// 气泡头圆角 / 颈底圆角。
  public static let calloutCornerRadius: CGFloat = 16
  public static let calloutNeckCornerRadius: CGFloat = 12
  /// 气泡标签内缩 (左右各 4, 上 2, 高为气泡上半部 −4)。
  public static let calloutLabelHorizontalInset: CGFloat = 4
  public static let calloutLabelTopInset: CGFloat = 2
  /// 气泡大字字号 (字重走 QiziTheme.symbolWeight)。
  public static let calloutFontSize: CGFloat = 30
}

/// 栖字标记：抽象「字」——墨点 + 宝盖弧顶 + 一横 + 中竖钩。
/// 与 App 图标同一几何（24 网格、等粗圆头）。工具栏菜单钮用
/// B 版加粗笔画 (bold, 与填充图标同重量); 品牌头大尺寸用
/// 原细线版, 不显笨重。
public enum QiziMark {
  public static func image(
    size: CGFloat = 21, color: UIColor = .label, bold: Bool = false
  ) -> UIImage {
    let scale = size / 24
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
    let image = renderer.image { ctx in
      let cg = ctx.cgContext
      cg.setStrokeColor(color.cgColor)
      // B 版菜单标记加粗到 2.6/24 (照预览), 品牌头保持 1.55。
      cg.setLineWidth((bold ? 2.6 : 1.55) * scale)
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

/// 液态玻璃 (iOS 26 UIGlassEffect) 小面积适配: 只给工具栏圆钮与
/// 首位候选胶囊用, 不做整面板模糊 (键盘扩展内存上限低)。
/// CI 的 SDK 版本不确定, 故不直接引用 UIGlassEffect 符号 (老 SDK
/// 编译不过), 改运行时按类名查找 + perform 调用; 找不到返回 nil,
/// 调用方回落到原来的不透明底色。
public enum QiziGlass {
  public static func makeEffectView(cornerRadius: CGFloat) -> UIVisualEffectView? {
    // 「降低透明度」开启时不做玻璃, 调用方回落不透明底色
    // (liquid-glass.md › Review checklist 5; materials.md › Liquid Glass)。
    guard !UIAccessibility.isReduceTransparencyEnabled else { return nil }
    guard #available(iOS 26, *) else { return nil }
    guard let glassClass = NSClassFromString("UIGlassEffect") as? NSObject.Type else { return nil }
    // UIGlassEffect(style: .regular) 的 ObjC 入口 initWithStyle:, regular = 0。
    // 参数是 NSInteger 枚举, 不能用 perform(_:with:) 传 NSNumber (会把指针
    // 当枚举值), 故取 IMP 按 C 函数签名直调。
    let allocSelector = NSSelectorFromString("alloc")
    let initSelector = NSSelectorFromString("initWithStyle:")
    guard glassClass.responds(to: allocSelector),
          let allocated = glassClass.perform(allocSelector)?.takeRetainedValue() as? NSObject,
          allocated.responds(to: initSelector)
    else { return nil }
    typealias InitWithStyle = @convention(c) (AnyObject, Selector, Int) -> Unmanaged<AnyObject>?
    let imp = allocated.method(for: initSelector)
    let initWithStyle = unsafeBitCast(imp, to: InitWithStyle.self)
    guard let effect = initWithStyle(allocated, initSelector, 0)?.takeRetainedValue() as? UIVisualEffect
    else { return nil }
    let view = UIVisualEffectView(effect: effect)
    view.isUserInteractionEnabled = false
    view.layer.cornerRadius = cornerRadius
    view.layer.cornerCurve = .continuous
    view.clipsToBounds = true
    return view
  }

  /// 玻璃卡背景 (build-109 反馈 PART C): 所有弹出子菜单/工具菜单/
  /// 语音卡/清空泡共用这一层, 不再各处平涂。
  /// 关键修复: 旧实现把不透明键帽色垫在 UIGlassEffect 下面,
  /// 玻璃折射/采样到的全是那块平色, 看起来就是平涂 (用户:
  /// 「还是不是液态玻璃」)。这里容器背景必须透明, 玻璃直接
  /// 采样下层键盘内容; 无玻璃 (iOS<26) 回落 systemThinMaterial
  /// 模糊 + 顶部高光 + 发丝亮边, 仍是材质感而非平涂;
  /// 「降低透明度」时回落不透明键帽色 (可读性优先)。
  /// 用法: 作为卡片的第一个子视图四边贴齐, 卡片自身 backgroundColor
  /// 设 .clear, 阴影加在卡片 layer 上 (本视图自带圆角裁切)。
  /// 扩展内存: 每面板只建一层模糊, 格子/行内不再叠玻璃。
  public static func makeCardBackground(cornerRadius: CGFloat) -> UIView {
    let container = UIView()
    container.isUserInteractionEnabled = false
    container.backgroundColor = .clear
    container.layer.cornerRadius = cornerRadius
    container.layer.cornerCurve = .continuous
    container.clipsToBounds = true

    if UIAccessibility.isReduceTransparencyEnabled {
      container.backgroundColor = QiziIcons.keyBackground
    } else if let glass = makeEffectView(cornerRadius: cornerRadius) {
      glass.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(glass)
      NSLayoutConstraint.activate([
        glass.topAnchor.constraint(equalTo: container.topAnchor),
        glass.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      ])
    } else {
      // 回落材质: 薄模糊采样下层内容 (键盘按键/候选), 不是平涂。
      let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
      blur.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(blur)
      NSLayoutConstraint.activate([
        blur.topAnchor.constraint(equalTo: container.topAnchor),
        blur.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        blur.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        blur.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      ])
      // 材质上再叠一层极淡的键帽色, 保证文字对比 (liquid-glass.md:
      // 大面积玻璃更不透明, 保证可读)。
      let tint = UIView()
      tint.backgroundColor = UIColor { trait in
        QiziTheme.key(dark: trait.userInterfaceStyle == .dark).withAlphaComponent(0.45)
      }
      tint.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(tint)
      NSLayoutConstraint.activate([
        tint.topAnchor.constraint(equalTo: container.topAnchor),
        tint.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        tint.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        tint.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      ])
    }

    // 顶部高光带: 玻璃的镜面反射 (上缘最亮, 向下 45% 衰减到无)。
    // 真玻璃自带边缘光, 这里只在回落路径需要; 但叠在真玻璃上
    // 也只是极淡一层, 两条路径观感统一, 故都加。
    let sheen = QiziGlassSheenView()
    sheen.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(sheen)
    NSLayoutConstraint.activate([
      sheen.topAnchor.constraint(equalTo: container.topAnchor),
      sheen.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      sheen.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      sheen.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    ])

    // 发丝亮边: 玻璃边缘的折射亮线 (浅色白 0.55 / 深色白 0.22)。
    container.layer.borderWidth = 0.6
    container.layer.borderColor = UIColor { trait in
      trait.userInterfaceStyle == .dark
        ? UIColor.white.withAlphaComponent(0.22)
        : UIColor.white.withAlphaComponent(0.30)
    }.cgColor
    return container
  }

  /// 覆盖面板底: 首版安静的墨扁平白卡 (内缩 8pt、圆角 28、
  /// 发丝边、无阴影无玻璃), 剪贴板/常用语/定制等整面板共用
  /// 同一语言; 玻璃只留给小浮层气泡 (HIG: Liquid Glass 用于
  /// 浮层控件, 不铺满内容面板)。
  @discardableResult
  public static func installPanelBackground(in panel: UIView) -> UIView {
    let background = UIView()
    background.isUserInteractionEnabled = false
    background.backgroundColor = QiziIcons.panelBackground
    background.layer.cornerRadius = 28
    background.layer.cornerCurve = .continuous
    background.layer.borderWidth = 0.5
    background.layer.borderColor = UIColor { trait in
      QiziTheme.hairline(dark: trait.userInterfaceStyle == .dark)
    }.cgColor
    background.translatesAutoresizingMaskIntoConstraints = false
    panel.insertSubview(background, at: 0)
    NSLayoutConstraint.activate([
      background.topAnchor.constraint(equalTo: panel.topAnchor, constant: 8),
      background.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8),
      background.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
      background.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -8),
    ])
    return background
  }

  /// 剪贴板 / 常用语整面板的液态玻璃底 (build190 反馈: 不要
  /// 白底): 面板自身 backgroundColor 仍是调用方给的键盘画布色
  /// (不透明, 按键透不出来), 玻璃片内缩 8pt、圆角 28 浮在
  /// 画布上采样它——iOS 26 真 UIGlassEffect, 旧系统薄材质
  /// 模糊 + 键帽色 tint + 高光, 降低透明度时不透明键帽色。
  /// 与 installPanelBackground 的扁平白卡区别只在材质: 几何
  /// (内缩/圆角) 完全一致, 两类面板并排不跳。边缘靠玻璃
  /// 自带发丝亮边分层, 不加整片阴影 (键盘扩展帧预算)。
  @discardableResult
  public static func installGlassPanelBackground(in panel: UIView) -> UIView {
    let wrapper = UIView()
    wrapper.isUserInteractionEnabled = false
    wrapper.backgroundColor = .clear
    wrapper.layer.cornerRadius = 28
    wrapper.layer.cornerCurve = .continuous
    wrapper.translatesAutoresizingMaskIntoConstraints = false
    panel.insertSubview(wrapper, at: 0)
    NSLayoutConstraint.activate([
      wrapper.topAnchor.constraint(equalTo: panel.topAnchor, constant: 8),
      wrapper.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8),
      wrapper.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
      wrapper.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -8),
    ])
    let glass = makeCardBackground(cornerRadius: 28)
    glass.translatesAutoresizingMaskIntoConstraints = false
    wrapper.addSubview(glass)
    NSLayoutConstraint.activate([
      glass.topAnchor.constraint(equalTo: wrapper.topAnchor),
      glass.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
      glass.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
      glass.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
    ])
    return wrapper
  }

  /// 气泡卡片样式 (剪贴板 / 常用语每条一张): 半透明卡底让
  /// 玻璃透上来 + 发丝亮边 + 极淡投影, 安静的墨, 不用实心白。
  /// 每格不叠真玻璃 (键盘扩展内存), 只靠透底 + 边 + 影分层。
  /// 边框色是动态色的 cgColor 快照, trait 变化时调用方需
  /// 再调一次本方法刷新 (cell 的 traitCollectionDidChange)。
  public static func styleBubbleCard(_ card: UIView, cornerRadius: CGFloat = 20) {
    card.backgroundColor = QiziIcons.cardBackground
    card.layer.cornerRadius = cornerRadius
    card.layer.cornerCurve = .continuous
    card.layer.borderWidth = 0.6
    card.layer.borderColor = UIColor { trait in
      trait.userInterfaceStyle == .dark
        ? UIColor.white.withAlphaComponent(0.14)
        : UIColor.white.withAlphaComponent(0.65)
    }.cgColor
    card.layer.shadowColor = UIColor.black.cgColor
    card.layer.shadowOpacity = 0.05
    card.layer.shadowRadius = 10
    card.layer.shadowOffset = CGSize(width: 0, height: 3)
  }

  /// 把玻璃卡背景装进卡片 (第一个子视图, 四边贴齐), 并把卡片
  /// 自身底色清掉——不透明底色垫在玻璃下正是旧版假玻璃的根源。
  @discardableResult
  public static func installCardBackground(in card: UIView, cornerRadius: CGFloat) -> UIView {
    card.backgroundColor = .clear
    let background = makeCardBackground(cornerRadius: cornerRadius)
    background.translatesAutoresizingMaskIntoConstraints = false
    card.insertSubview(background, at: 0)
    NSLayoutConstraint.activate([
      background.topAnchor.constraint(equalTo: card.topAnchor),
      background.bottomAnchor.constraint(equalTo: card.bottomAnchor),
      background.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      background.trailingAnchor.constraint(equalTo: card.trailingAnchor),
    ])
    return background
  }
}

/// 玻璃顶部高光: 线性渐变白 0.20 -> 0 (上 45%), 深色减半。
/// 用 layer 渐变而非图片, 尺寸变化时在 layoutSubviews 里跟随。
private final class QiziGlassSheenView: UIView {
  private let gradient = CAGradientLayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear
    gradient.startPoint = CGPoint(x: 0.5, y: 0)
    gradient.endPoint = CGPoint(x: 0.5, y: 0.45)
    layer.addSublayer(gradient)
    applyColors()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layoutSubviews() {
    super.layoutSubviews()
    gradient.frame = bounds
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    applyColors()
  }

  private func applyColors() {
    let dark = traitCollection.userInterfaceStyle == .dark
    gradient.colors = [
      UIColor.white.withAlphaComponent(dark ? 0.10 : 0.20).cgColor,
      UIColor.white.withAlphaComponent(0).cgColor,
    ]
  }
}


/// 栖字动效 token (build-109 PART C, 借鉴 transitions.dev /
/// beui.dev / kobra.systems 的动效原则, 翻译成 UIKit):
/// - 开/关不对称 (transitions.dev): 打开是邀请 250ms, 关闭
///   让路 150ms, 关闭永不回弹;
/// - stagger 40ms/项且总时长封顶 (transitions.dev), 格子依次
///   浮现而不是整块砸下来;
/// - 按压反馈 100~160ms 小幅 spring 缩放 (beui press feedback),
///   先回应手指再执行动作;
/// - 高频动作近乎即时 (kobra: 一天重复几百次的动效为反馈而非
///   表演), 每次点按有触感回执 (kobra sound layer 的键盘等价物
///   是 haptic tick);
/// - 减弱动态效果时保留淡入淡出、去掉位移/缩放 (beui reduced
///   motion 是设计态不是事后补丁)。
public enum QiziMotion {
  public static let openDuration: TimeInterval = 0.25
  public static let closeDuration: TimeInterval = 0.15
  public static let pressDuration: TimeInterval = 0.12
  public static let staggerStep: TimeInterval = 0.025

  public static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

  /// 面板/弹窗打开: 淡入 + 8pt 上浮 + 0.96->1 (transitions.dev
  /// modal scale token), smooth-out 曲线近似 (spring 高阻尼)。
  public static func animateIn(_ view: UIView) {
    if reduceMotion {
      view.alpha = 0
      UIView.animate(withDuration: closeDuration) { view.alpha = 1 }
      return
    }
    view.alpha = 0
    view.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
      .translatedBy(x: 0, y: 8)
    UIView.animate(
      withDuration: openDuration, delay: 0,
      usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      view.alpha = 1
      view.transform = .identity
    }
  }

  /// 关闭: 更快更安静, 只淡出微缩, 不回弹, 完成后回调。
  public static func animateOut(_ view: UIView, completion: @escaping () -> Void) {
    UIView.animate(
      withDuration: closeDuration, delay: 0,
      options: [.curveEaseIn, .beginFromCurrentState]
    ) {
      view.alpha = 0
      if !reduceMotion {
        view.transform = CGAffineTransform(scaleX: 0.97, y: 0.97)
      }
    } completion: { _ in completion() }
  }

  /// 格子 stagger 入场: 依次淡入上浮, 总时长封顶 ~250ms。
  public static func staggerIn(_ views: [UIView]) {
    guard !reduceMotion else { return }
    for (index, view) in views.enumerated() {
      view.alpha = 0
      view.transform = CGAffineTransform(translationX: 0, y: 10)
        .scaledBy(x: 0.92, y: 0.92)
      UIView.animate(
        withDuration: openDuration,
        delay: min(Double(index) * staggerStep, 0.2),
        usingSpringWithDamping: 0.82, initialSpringVelocity: 0.5,
        options: [.allowUserInteraction]
      ) {
        view.alpha = 1
        view.transform = .identity
      }
    }
  }
}
