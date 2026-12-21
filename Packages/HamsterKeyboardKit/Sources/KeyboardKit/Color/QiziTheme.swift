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

  /// 键盘画布。浅色 #E1E2E6: 2026-12-20 对 GistFlow 截图与系统键盘
  /// 底区 (地球/麦克风一带) 逐像素采样, 两处同为 #E1E2E6; 旧值
  /// #E9E9EC 比系统底区浅一档, 面板上下边缘有一道可见色差缝。
  /// 深色对齐系统深色键盘底 #1C1C1E。
  public static func canvas(dark: Bool) -> UIColor { rgb(dark ? 0x1C1C1E : 0xE1E2E6) }
  /// 键帽（功能键同底，靠字色退后）。浅色 #F5F5F7 为参考截图键面
  /// 采样值 (非纯白, 与画布的明度差比纯白柔和); 深色 #2C2C2E。
  public static func key(dark: Bool) -> UIColor { rgb(dark ? 0x2C2C2E : 0xF5F5F7) }
  /// 按下态
  public static func keyPressed(dark: Bool) -> UIColor { rgb(dark ? 0x3A3A3C : 0xD8D9DE) }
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
  /// 发送/前往键底（黑底白字，深色反转; 换行等普通 primary 用白键）
  public static func sendKey(dark: Bool) -> UIColor { rgb(dark ? 0xF2F2F4 : 0x1A1A1C) }
  public static func sendKeyText(dark: Bool) -> UIColor { rgb(dark ? 0x1A1A1C : 0xFFFFFF) }
  /// 工具栏圆形钮底
  public static func toolCircle(dark: Bool) -> UIColor { key(dark: dark) }

  /// 偏好设置颜色主题 (qiziColorTheme) 的强调色: 首选候选字色 +
  /// 发送/前往键底色。nil/"default"/未知值返回 nil, 调用方回落
  /// 冷灰默认 (墨色候选 + 黑/白发送键)。深色档比浅色档亮一阶,
  /// 保证在深色画布/键帽上仍可读; 发送键文字色见 themeSendKeyText。
  /// 规范取值 (设置页写这些): green/blue/orange/purple/pink/teal;
  /// 中文别名一并认, 免得设置页写中文时静默失效。
  public static func themeAccent(_ theme: String?, dark: Bool) -> UIColor? {
    switch theme?.lowercased() {
    case "green", "绿", "绿色": return rgb(dark ? 0x22B573 : 0x05803D)
    case "blue", "蓝", "蓝色": return rgb(dark ? 0x4C9AFF : 0x0B5BD3)
    case "orange", "橙", "橙色": return rgb(dark ? 0xFF9F45 : 0xC75B00)
    case "purple", "紫", "紫色": return rgb(dark ? 0xB18CFF : 0x6D3BD1)
    case "pink", "粉", "粉色": return rgb(dark ? 0xFF7EB6 : 0xC2185B)
    case "teal", "青", "青色": return rgb(dark ? 0x2DD4BF : 0x0F766E)
    default: return nil
    }
  }

  /// 主题发送键文字色: 浅色档强调色够深用白字; 深色档强调色偏亮,
  /// 白字对比不足, 改用深墨字 (与默认发送键深色反转同一逻辑)。
  public static func themeSendKeyText(dark: Bool) -> UIColor {
    dark ? rgb(0x1A1A1C) : rgb(0xFFFFFF)
  }
}

/// 栖字图标语言 (build-105 反馈, 小而美): 全部工具/菜单/设置镜像
/// 共用这一套 SF Symbols 名 + 细线配置, 不再各处写死名字导致
/// 同一工具两个图标 (常用语 text.bubble vs quote.bubble、设置
/// gearshape vs gear)。线条细 (light)、尺寸小, 墨色单色
/// (apple_design sf-symbols.md: 同一层级图标同字重同尺寸;
/// liquid-glass.md: 玻璃上符号单色)。设置页 ToolbarSettingsRootView
/// 的工具表与这里一一对应, 改名同步改那边。
public enum QiziIcons {
  public static let clipboard = "clipboard"
  public static let phrases = "text.bubble"
  public static let switchLayout = "keyboard"
  public static let customize = "slider.horizontal.3"
  public static let syncNow = "arrow.triangle.2.circlepath"
  public static let settings = "gearshape"
  public static let managePhrases = "square.and.pencil"
  public static let dismissKeyboard = "chevron.down"
  public static let back = "chevron.left"
  public static let delete = "delete.left"
  public static let tempCopy = "doc.on.doc"
  public static let tempImage = "photo"
  public static let undoDelete = "arrow.uturn.backward"

  /// 工具栏圆钮内图标: 15.5pt light (原 17pt regular 显粗大)。
  public static func toolbarConfiguration() -> UIImage.SymbolConfiguration {
    UIImage.SymbolConfiguration(font: .systemFont(ofSize: 15.5, weight: .light), scale: .default)
  }

  /// 菜单宫格/定制池图标: 同一细线, 按格子放大一档。
  public static func tileConfiguration(size: CGFloat = 22) -> UIImage.SymbolConfiguration {
    UIImage.SymbolConfiguration(font: .systemFont(ofSize: size, weight: .light), scale: .default)
  }

  /// 底栏 (符号/表情) 图标: 16pt light。
  public static func bottomBarConfiguration() -> UIImage.SymbolConfiguration {
    UIImage.SymbolConfiguration(font: .systemFont(ofSize: 16, weight: .light), scale: .default)
  }

  public static func image(_ name: String, configuration: UIImage.SymbolConfiguration) -> UIImage? {
    UIImage(systemName: name, withConfiguration: configuration)
  }

  /// 墨色动态色 (跟随 trait 深浅, 与 QiziTheme.ink 同值):
  /// 符号/表情底栏没有 keyboardContext 深浅时用。
  public static let ink = UIColor { QiziTheme.ink(dark: $0.userInterfaceStyle == .dark) }
  public static let ink2 = UIColor { QiziTheme.ink2(dark: $0.userInterfaceStyle == .dark) }
  public static let ink3 = UIColor { QiziTheme.ink3(dark: $0.userInterfaceStyle == .dark) }
  public static let keyBackground = UIColor { QiziTheme.key(dark: $0.userInterfaceStyle == .dark) }
  public static let capsuleBackground = UIColor { QiziTheme.capsule(dark: $0.userInterfaceStyle == .dark) }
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
      // 细线版 (build-105: 与工具栏 light 图标同一线宽语言)
      cg.setLineWidth(1.55 * scale)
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
}
