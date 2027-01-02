//
//  SymbolCell.swift
//
//
//  Created by morse on 2023/9/7.
//

import UIKit

/// 扩展 UIConfigurationStateCustomKey，用来表示 state 中自定义的数据
private extension UIConfigurationStateCustomKey {
  static let classifySymbolCellText = UIConfigurationStateCustomKey("com.ihsiao.apps.hamster.keyboard.ClassifyKeyboardCell.text")
}

/// 扩展 UICellConfigurationState，添加自定义数据属性
private extension UICellConfigurationState {
  var symbol: String? {
    get {
      self[.classifySymbolCellText] as? String
    }
    set {
      self[.classifySymbolCellText] = newValue
    }
  }
}

/// 符号单元格
class SymbolCell: UICollectionViewListCell {
  /// 默认字号 (九宫格左侧符号栏); 符号菜单传更大的 fontSize。
  static let defaultFontSize: CGFloat = 15

  public var symbol: String? = nil
  private var style: NonStandardKeyboardStyle? = nil

  /// 白色圆角键底 (第 11 轮第 3 条: 微信符号菜单的键是白色圆角键,
  /// 不是扁平文字)。键底内缩 2pt, 圆角与按键一致。
  /// 第 12 轮第 2 条: 白键只属于符号菜单 (SymbolsView); 九宫格左侧
  /// 符号栏 (SymbolsVerticalView) 复用本 cell, 默认不画白键, 保持
  /// 第 11 轮之前的透明扁平样式 (底色由列表背景透出来)。
  private let keyBackgroundView: UIView = {
    let view = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.isHidden = true
    return view
  }()

  /// 是否画白色圆角键底。默认 false (第 11 轮之前的外观); 符号菜单
  /// 经 updateWithSymbol(_:style:showsKeyBackground:) 显式传 true。
  private var showsKeyBackground = false {
    didSet {
      keyBackgroundView.isHidden = !showsKeyBackground
    }
  }

  /// 格间发丝分隔线 (九宫格符号列自绘, 左右内缩 12pt;
  /// 符号菜单白键模式不用, 默认隐藏)。
  private let separatorView: UIView = {
    let view = UIView()
    view.isHidden = true
    view.isUserInteractionEnabled = false
    view.backgroundColor = UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 1, blue: 1, alpha: 0.07)
        : UIColor(red: 26 / 255, green: 26 / 255, blue: 28 / 255, alpha: 0.08)
    }
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  var symbolLabel: UILabel = {
    let label = UILabel()
    label.textAlignment = .center
    label.lineBreakMode = .byTruncatingTail
    label.numberOfLines = 1
    // 多字符符号 (sin/mol/……) 在大字号下自动缩到格宽内, 不截断;
    // 单字符符号不受影响。
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.55
    // 默认 15pt 与键面功能字同档 (build-105 字号统一);
    // 符号菜单经 updateWithSymbol 传 20pt 大字号。
    // 符号字重与文字同粗 (build-114 反馈)。
    label.font = UIFont.systemFont(ofSize: SymbolCell.defaultFontSize, weight: QiziTheme.symbolWeight)
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  override var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.symbol = symbol
    return state
  }

  override init(frame: CGRect = .zero) {
    super.init(frame: frame)

    constructViewHierarchy()
    activateViewConstraints()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func constructViewHierarchy() {
    contentView.addSubview(keyBackgroundView)
    contentView.addSubview(symbolLabel)
    contentView.addSubview(separatorView)
  }

  private var keyFaceTopConstraint: NSLayoutConstraint!
  private var keyFaceBottomConstraint: NSLayoutConstraint!
  private var keyFaceLeadingConstraint: NSLayoutConstraint!
  private var keyFaceTrailingConstraint: NSLayoutConstraint!

  func activateViewConstraints() {
    keyFaceTopConstraint = keyBackgroundView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2)
    keyFaceBottomConstraint = keyBackgroundView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2)
    keyFaceLeadingConstraint = keyBackgroundView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2)
    keyFaceTrailingConstraint = keyBackgroundView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2)
    NSLayoutConstraint.activate([
      keyFaceTopConstraint!, keyFaceBottomConstraint!,
      keyFaceLeadingConstraint!, keyFaceTrailingConstraint!,

      symbolLabel.topAnchor.constraint(equalToSystemSpacingBelow: contentView.topAnchor, multiplier: 1.0),
      contentView.bottomAnchor.constraint(equalToSystemSpacingBelow: symbolLabel.bottomAnchor, multiplier: 1.0),
      symbolLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      symbolLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      // 分隔线左右内缩 12pt, 不顶到列边缘 (参考截图)
      separatorLayoutGuide.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      separatorLayoutGuide.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

      separatorView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
      separatorView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
      separatorView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
      separatorView.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale)
    ])
  }

  func updateWithSymbol(
    _ symbol: String,
    style: NonStandardKeyboardStyle,
    showsKeyBackground: Bool = false,
    showsSeparator: Bool = false,
    fontSize: CGFloat = SymbolCell.defaultFontSize,
    keyFaceInsets: UIEdgeInsets = UIEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
  ) {
    // 符号栏独立键格: 纵向内缩 3.5pt 形成 7pt 格间间隔
    // (同预览/按键间隙), 横向贴列边 (容器已有按键 insets)。
    keyFaceTopConstraint.constant = keyFaceInsets.top
    keyFaceBottomConstraint.constant = -keyFaceInsets.bottom
    keyFaceLeadingConstraint.constant = keyFaceInsets.left
    keyFaceTrailingConstraint.constant = -keyFaceInsets.right
    self.symbol = symbol
    self.style = style
    self.showsKeyBackground = showsKeyBackground
    symbolLabel.font = UIFont.systemFont(ofSize: fontSize, weight: QiziTheme.symbolWeight)
    separatorView.isHidden = !showsSeparator || showsKeyBackground
    // 键底圆角与键盘按键一致; 圆角只裁自己的底色, 不裁子视图。
    keyBackgroundView.layer.cornerRadius = style.cornerRadius

    setNeedsUpdateConfiguration()
  }

  override func updateConfiguration(using state: UICellConfigurationState) {
    super.updateConfiguration(using: state)

    symbolLabel.text = state.symbol
    // symbolLabel.font = UIFont.systemFont(ofSize: UIFont.labelFontSize)
    // symbolLabel.textAlignment = .center
    // symbolLabel.adjustsFontSizeToFitWidth = true

    if showsKeyBackground {
      // 符号菜单: 格子本身透明, 白色圆角键底由 keyBackgroundView 画。
      var backgroundConfig = UIBackgroundConfiguration.clear()
      backgroundConfig.backgroundColor = .clear
      self.backgroundConfiguration = backgroundConfig

      if state.isHighlighted || state.isSelected {
        keyBackgroundView.backgroundColor = style?.keyPressedBackgroundColor ?? style?.pressedBackgroundColor
        symbolLabel.textColor = style?.pressedForegroundColor
      } else {
        keyBackgroundView.backgroundColor = style?.keyBackgroundColor ?? style?.backgroundColor
        symbolLabel.textColor = style?.foregroundColor
      }
    } else {
      // 九宫格左侧符号栏: 格子透明, 底色由列表背景
      // 透出来。不要画 keyBackgroundView, 否则侧栏
      // 会被漂白 (第 12 轮第 2 条回归)。
      keyBackgroundView.backgroundColor = .clear

      var backgroundConfig = UIBackgroundConfiguration.clear()

      // 边栏不做任何高亮 (用户纠正: 从没要过边栏
      // 高亮): 无灰底、无加粗、无主题字色, 选中/
      // 按下与普通格完全同貌, 素边栏。
      backgroundConfig.backgroundColor = .clear
      symbolLabel.textColor = style?.foregroundColor
      symbolLabel.font = UIFont.systemFont(
        ofSize: symbolLabel.font.pointSize,
        weight: QiziTheme.symbolWeight)

      self.backgroundConfiguration = backgroundConfig
    }
  }

  override func prepareForReuse() {
    symbolLabel.text = ""
    symbolLabel.font = UIFont.systemFont(ofSize: Self.defaultFontSize, weight: QiziTheme.symbolWeight)
    showsKeyBackground = false
    separatorView.isHidden = true
  }
}
