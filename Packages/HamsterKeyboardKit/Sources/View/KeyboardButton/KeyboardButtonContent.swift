//
//  KeyboardButtonContent.swift
//
//
//  Created by morse on 2023/8/10.
//

import HamsterKit
import HamsterUIKit
import UIKit

/// 标准按键内容视图
/// 可以继承此类实现不同的按键样式
public class KeyboardButtonContentView: NibLessView {
  private let item: KeyboardLayoutItem
  private let action: KeyboardAction
  private let appearance: KeyboardAppearance
  private var style: KeyboardButtonStyle
  private let keyboardContext: KeyboardContext
  private let rimeContext: RimeContext
  private var oldBounds: CGRect = .zero

  private lazy var spaceContentView: SpaceContentView = {
    let view = SpaceContentView(keyboardContext: keyboardContext, rimeContext: rimeContext, item: item, style: style, spaceText: buttonText)
    return view
  }()

  private lazy var imageContentView: ImageContentView = {
    let view = ImageContentView(style: style, image: appearance.buttonImage(for: action), scaleFactor: appearance.buttonImageScaleFactor(for: action))
    return view
  }()

  private lazy var textContentView: TextContentView = {
    let view = TextContentView(keyboardContext: keyboardContext, item: item, style: style, text: buttonText, isInputAction: action.isInputAction)
    return view
  }()

  /// 中英切换键 (中文侧 .keyboardType(.alphabetic) / 英文侧返回中文键):
  /// 横排「中 ⇄ 英」(当前语言墨色、另一语言次墨, 中间小号
  /// 双向箭头转换标记), 不再用旧的上下错位图片资产。
  /// 数字键盘上的「中文」键是纯文本 (见 standardButtonText)。
  private var languageSwitchText: (current: String, other: String)? {
    guard item.key?.label.text.isEmpty ?? true else { return nil }
    guard !keyboardContext.keyboardType.isNumber, !keyboardContext.keyboardType.isSymbol else { return nil }
    guard case .keyboardType(let type) = action else { return nil }
    switch type {
    case .alphabetic: return ("中", "英")
    case .chinese, .chineseNineGrid, .custom: return ("英", "中")
    default: return nil
    }
  }

  private lazy var contentView: UIView = {
    let view: UIView
    if action == .space {
      view = spaceContentView
    } else if languageSwitchText != nil {
      view = textContentView
      applyLanguageSwitchText()
    } else if let image = appearance.buttonImage(for: action), item.key?.label.text.isEmpty ?? true { // 自定义键盘可以为 backspace/shift 设置文本显示
      view = imageContentView
    } else {
      view = textContentView
    }
    return view
  }()

  private func applyLanguageSwitchText() {
    guard let text = languageSwitchText else { return }
    let dark = keyboardContext.hasDarkColorScheme
    // 字号比功能键 15pt 小一档 (13.5pt): 两字 + 转换标记
    // 横排仍不挤键面 (九键中英键约 51pt 宽), 视觉重量也
    // 退到与符号/123 同级, 不抢空格与发送键。
    let font = UIFont.systemFont(
      ofSize: 13.5, weight: QiziTheme.keyLabelWeight)
    let attributed = NSMutableAttributedString(
      string: text.current,
      attributes: [.font: font, .foregroundColor: QiziTheme.ink(dark: dark)])
    attributed.append(NSAttributedString(
      string: " ", attributes: [.font: font]))
    attributed.append(Self.conversionMark(color: QiziTheme.ink3(dark: dark)))
    attributed.append(NSAttributedString(
      string: " ", attributes: [.font: font]))
    attributed.append(NSAttributedString(
      string: text.other,
      attributes: [.font: font, .foregroundColor: QiziTheme.ink3(dark: dark)]))
    textContentView.label.attributedText = attributed
  }

  /// 小号双向转换标记 (⇄, 自绘双箭头, 不是 emoji/字符):
  /// 上箭头向右、下箭头向左, 圆头细线与图标集同语言。
  /// 以文本附件嵌入, 基线对齐 13.5pt 字的光学中心。
  private static func conversionMark(color: UIColor) -> NSAttributedString {
    let size = CGSize(width: 11, height: 9)
    let renderer = UIGraphicsImageRenderer(size: size)
    let image = renderer.image { ctx in
      let cg = ctx.cgContext
      cg.setStrokeColor(color.cgColor)
      cg.setLineWidth(1.3)
      cg.setLineCap(.round)
      cg.setLineJoin(.round)
      // 上箭头向右
      cg.move(to: CGPoint(x: 1, y: 2.5))
      cg.addLine(to: CGPoint(x: 9.5, y: 2.5))
      cg.move(to: CGPoint(x: 7.2, y: 0.7))
      cg.addLine(to: CGPoint(x: 9.5, y: 2.5))
      cg.addLine(to: CGPoint(x: 7.2, y: 4.3))
      // 下箭头向左
      cg.move(to: CGPoint(x: 10, y: 6.5))
      cg.addLine(to: CGPoint(x: 1.5, y: 6.5))
      cg.move(to: CGPoint(x: 3.8, y: 4.7))
      cg.addLine(to: CGPoint(x: 1.5, y: 6.5))
      cg.addLine(to: CGPoint(x: 3.8, y: 8.3))
      cg.strokePath()
    }
    let attachment = NSTextAttachment()
    attachment.image = image
    attachment.bounds = CGRect(origin: .zero, size: size)
    return NSAttributedString(attachment: attachment)
  }

  /// 上划 Label
  private lazy var upSwipeLabel: UILabel = {
    let label = UILabel(frame: .zero)
    label.numberOfLines = 1
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.5
    return label
  }()

  /// 下划 Label
  private lazy var downSwipeLabel: UILabel = {
    let label = UILabel(frame: .zero)
    label.numberOfLines = 1
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.5
    return label
  }()

  /// 按钮显示文本
  var buttonText: String {
    if keyboardContext.keyboardType.isCustom, let buttonText = item.key?.label.text, !buttonText.isEmpty {
      return buttonText
    }
    return appearance.buttonText(for: action) ?? ""
  }

  init(item: KeyboardLayoutItem, style: KeyboardButtonStyle, appearance: KeyboardAppearance, keyboardContext: KeyboardContext, rimeContext: RimeContext) {
    self.item = item
    self.action = item.action
    self.style = style
    self.appearance = appearance
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext

    super.init(frame: .zero)

    setupContentView()
    setupAppearance()
  }

  // MARK: - Layout

  func setupContentView() {
    constructViewHierarchy()
    upSwipeLabel.font = style.swipeFont
    downSwipeLabel.font = style.swipeFont
  }

  override public func constructViewHierarchy() {
    addSubview(contentView)

    for swipe in item.swipes {
      // 栖字设置关掉上划快捷输入时不显示上划角标 (含空格的 0 上标);
      // 下划角标照常。触发本身在 KeyboardButton+Touch 里另行拦截。
      // 九宫格另: 数字上标 (1-9/0) 不显示, 参考截图九键无上标;
      // 上划输入数字本身不受影响。26 键上划角标照常。
      let isNineGridDigit = keyboardContext.keyboardType == .chineseNineGrid
        && swipe.labelText.count == 1
        && swipe.labelText.first?.isNumber == true
      if swipe.display, swipe.direction == .up, keyboardContext.enableSwipeUpQuickInput, !isNineGridDigit {
        upSwipeLabel.text = swipe.labelText
        addSubview(upSwipeLabel)
      }

      if swipe.display, swipe.direction == .down {
        downSwipeLabel.text = swipe.labelText
        addSubview(downSwipeLabel)
      }
    }
  }

  override public func setupAppearance() {
    upSwipeLabel.textColor = style.swipeForegroundColor
    downSwipeLabel.textColor = style.swipeForegroundColor
  }

  override public func layoutSubviews() {
    super.layoutSubviews()

    guard oldBounds != self.bounds else { return }
    self.oldBounds = self.bounds

    if oldBounds.width == .zero || oldBounds.height == .zero {
      upSwipeLabel.frame = .zero
      downSwipeLabel.frame = .zero
      contentView.frame = .zero
      return
    }

    if keyboardContext.disableSwipeLabel {
      contentView.frame = self.oldBounds
      return
    }

    let showUpSwipeLabel = upSwipeLabel.superview != nil
    let showDownSwipeLabel = downSwipeLabel.superview != nil

    // 划动上下布局
    if keyboardContext.swipeLabelUpAndDownLayout {
      // TODO: 不规则上下布局
      if keyboardContext.swipeLabelUpAndDownIrregularLayout {
        if showUpSwipeLabel {
          upSwipeLabel.frame = CGRect(x: self.oldBounds.width / 3 * 2, y: 2, width: self.oldBounds.width / 3, height: self.oldBounds.height * 0.75 / 2)
          upSwipeLabel.textAlignment = .center
        }

        let contentWidth = self.oldBounds.width / 3 * 2 + 3
        contentView.frame = CGRect(x: 0, y: 0, width: contentWidth, height: self.oldBounds.height * 0.75)
        textContentView.label.adjustsFontSizeToFitWidth = true
        textContentView.label.minimumScaleFactor = 0.88
        if !showUpSwipeLabel {
          textContentView.label.minimumScaleFactor = 0.5
        }

        if showDownSwipeLabel {
          downSwipeLabel.frame = CGRect(x: 0, y: self.oldBounds.height * 0.75 - 2, width: self.oldBounds.width, height: self.oldBounds.height * 0.3)
        }
      } else {
        // 标准上下布局
        let swipeHeight = self.oldBounds.height * 0.18

        if showUpSwipeLabel {
          upSwipeLabel.frame = CGRect(x: 0, y: 0, width: self.oldBounds.width, height: swipeHeight)
        }

        let contentHeight = self.oldBounds.height * 0.66
        contentView.frame = CGRect(x: 0, y: swipeHeight - 1, width: self.oldBounds.width, height: contentHeight)
        textContentView.label.adjustsFontSizeToFitWidth = true
        textContentView.label.minimumScaleFactor = 0.85

        if showDownSwipeLabel {
          downSwipeLabel.frame = CGRect(x: 0, y: swipeHeight + contentHeight - 1, width: self.oldBounds.width, height: swipeHeight)
        }
      }
    } else { // 划动上布局
      let swipeHeight = self.oldBounds.height * 0.3
      let halfWidth = self.oldBounds.width / 2
      let swipeLabelFrame = CGRect(x: 0, y: 0, width: halfWidth, height: swipeHeight)
      let leftFrame = swipeLabelFrame.offsetBy(dx: 0, dy: -1)
      let rightFrame = swipeLabelFrame.offsetBy(dx: halfWidth, dy: -1)
      let middleFrame = CGRect(origin: CGPoint(x: 0, y: -1), size: CGSize(width: self.oldBounds.width, height: swipeHeight))
      let upSwipeLabelIsEmpty = upSwipeLabel.text?.isEmpty ?? true
      let downSwipeLabelIsEmpty = downSwipeLabel.text?.isEmpty ?? true
      let upSwipeOnLeft = keyboardContext.upSwipeOnLeft

      if !upSwipeLabelIsEmpty, !downSwipeLabelIsEmpty {
        if upSwipeOnLeft {
          upSwipeLabel.frame = leftFrame
          downSwipeLabel.frame = rightFrame
        } else {
          upSwipeLabel.frame = rightFrame
          downSwipeLabel.frame = leftFrame
        }
      } else if !upSwipeLabelIsEmpty, downSwipeLabelIsEmpty {
        upSwipeLabel.frame = middleFrame
      } else if upSwipeLabelIsEmpty, !downSwipeLabelIsEmpty {
        downSwipeLabel.frame = middleFrame
      }

      if upSwipeLabelIsEmpty, downSwipeLabelIsEmpty {
        // 无角标 (如九键去掉数字上标后): 内容居中, 不再为角标留偏移。
        contentView.frame = self.oldBounds
      } else {
        contentView.frame = CGRect(x: 0, y: swipeHeight / 2 - 1.5, width: self.oldBounds.width, height: self.oldBounds.height - swipeHeight + 3)
      }
      textContentView.label.adjustsFontSizeToFitWidth = true
      textContentView.label.minimumScaleFactor = 0.85
    }
  }

  func setStyle(_ style: KeyboardButtonStyle) {
    self.style = style
    setupAppearance()
    if action == .space {
      spaceContentView.setStyle(style)
    } else if languageSwitchText != nil {
      textContentView.setStyle(style)
      applyLanguageSwitchText()
    } else if let image = appearance.buttonImage(for: action) {
      spaceContentView.setStyle(style)
      imageContentView.setImage(image)
      imageContentView.setStyle(style)
    } else {
      textContentView.setStyle(style)
    }
  }
}
