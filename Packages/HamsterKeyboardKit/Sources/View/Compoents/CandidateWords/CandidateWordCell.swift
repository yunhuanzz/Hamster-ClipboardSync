//
//  CandidateWordCell.swift
//
//
//  Created by morse on 2023/8/19.
//

import UIKit

/// 展开候选气泡 (274 按 273 真机截图 ha'ha 对标
/// GistFlow 实测收窄): GistFlow 440pt 宽截图量得
/// 两字气泡宽 51.7、单字 35.0、4 字 85.7、间隙
/// 6.3、字约 18; 栖字旧值两字 66.7、单字 56.7,
/// 一行只放 4 个、右缘空 51pt。274: 气泡高 36、
/// 圆角 10、字 18、左右内边距各 8 (两字 52、
/// 3 字 70、4 字 88, 与 GistFlow 同宽), 单汉字
/// 气泡宽钳 36; 高比 GistFlow 的 43.7 矮一截是
/// 为在键盘原高内放满 5 行 (5*36+4*6=204, 见
/// KeyboardRootView 展开高不再长高)。
/// 首选不再墨盘黑底: 主题色浅底 + 主题色 semibold +
/// 1.5pt 内描边 (与候选栏首选同一套主题语言, 深色走
/// token)。几何只此一份, cell 与
/// CandidateWordsCollectionView 的 size/spacing/inset
/// 共用, 两处不许各写一份。收起态不走这套。
enum ExpandedCandidateBubble {
  static let cornerRadius: CGFloat = 10
  static let bubbleHeight: CGFloat = 36
  /// cell 即气泡本体 (无上下内缩), 行间隙由 lineSpacing
  /// 给 6, 气泡纵向间隙恒 6。
  static let cellVerticalInset: CGFloat = 0
  static let cellHeight: CGFloat = bubbleHeight
  /// 气泡内文字左右总留白 (各 8, GistFlow 实测)。
  static let horizontalTextPadding: CGFloat = 16
  /// 单汉字气泡宽 (GistFlow 实测 35, 取 36 与高
  /// 等边; emoji/注释单字不钳, 按测宽走)。
  static let singleCharacterBubbleWidth: CGFloat = 36
  static let interitemSpacing: CGFloat = 6
  static let lineSpacing: CGFloat = 6
  /// 展开网格 section 内缩: 删除键 274 改悬浮右下
  /// (不再预留整行), 底内缩 52 只作滚动到底时
  /// 末行躲开删除键的余量, 不占首屏高度。
  static let sectionInsets = UIEdgeInsets(
    top: 0, left: 0, bottom: 52, right: 0)
  /// 展开气泡字号 (18pt, GistFlow 实测; 不随候选栏
  /// 字号设置漂移, 免得 5 行几何被大字号撑破)。
  static let fontSize: CGFloat = 18
  /// 白气泡底: panel token (浅纯白 / 深 #2C2C33)。
  static var bubbleBackground: UIColor { QiziIcons.panelBackground }
  /// 首选主题浅底 (selectedTintBackground: 主题色浅调,
  /// 换主题色跟着换, 深色自动提亮档)。
  static var preferredBackground: UIColor {
    UIColor {
      QiziTheme.selectedTintBackground(
        dark: $0.userInterfaceStyle == .dark)
    }
  }
  /// 首选内描边: 主题色 45% (预览 inset 1.5pt)。
  static func preferredBorderColor(dark: Bool) -> UIColor {
    QiziTheme.themeColor(dark: dark).withAlphaComponent(0.45)
  }
  /// 首选注释色: 主题色降一档。
  static var preferredCommentText: UIColor {
    UIColor {
      QiziTheme.candidateColor(dark: $0.userInterfaceStyle == .dark)
        .withAlphaComponent(0.75)
    }
  }
  /// 按下态气泡底: keyPressed token, 与键帽按下同语言。
  static var pressedBackground: UIColor {
    UIColor { QiziTheme.keyPressed(dark: $0.userInterfaceStyle == .dark) }
  }
}

/**
 候选文字单元格
 */
class CandidateWordCell: UICollectionViewCell {
  public static let identifier = "CandidateWordCell"
  private var candidateSuggestion: CandidateSuggestion? = nil
  private var showIndex: Bool = false
  private var showComment: Bool = false
  private var style: CandidateBarStyle? = nil
  /// 展开气泡模式 (262 A): 每个候选一张白气泡, 首选墨底
  /// 反白; 收起态恒 false, 旧胶囊逻辑原样。
  private var isExpandedBubble: Bool = false
  private var capsuleTopConstraint: NSLayoutConstraint?
  private var capsuleBottomConstraint: NSLayoutConstraint?
  private var capsuleLeadingConstraint: NSLayoutConstraint?
  private var capsuleTrailingConstraint: NSLayoutConstraint?

  /// 首位候选胶囊底: 真胶囊 (圆角半径恒 = 胶囊高/2, 两端全圆,
  /// build-100 反馈), 上下内缩 4pt、左右 2pt, 底色与键帽同档
  /// 浅灰 (style.preferredCandidateBackgroundColor), 不抢眼。
  /// iOS 26 时胶囊内垫一层液态玻璃 (QiziGlass), 半径同步。
  private lazy var capsuleView: UIView = {
    let view = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.isUserInteractionEnabled = false
    view.clipsToBounds = true
    view.layer.cornerCurve = .continuous
    view.isHidden = true
    return view
  }()
  private var glassView: UIVisualEffectView?

  override init(frame: CGRect) {
    super.init(frame: frame)

    contentView.addSubview(capsuleView)
    capsuleTopConstraint = capsuleView.topAnchor.constraint(
      equalTo: contentView.topAnchor, constant: 3)
    capsuleBottomConstraint = capsuleView.bottomAnchor.constraint(
      equalTo: contentView.bottomAnchor, constant: -3)
    capsuleLeadingConstraint = capsuleView.leadingAnchor.constraint(
      equalTo: contentView.leadingAnchor, constant: 2)
    capsuleTrailingConstraint = capsuleView.trailingAnchor.constraint(
      equalTo: contentView.trailingAnchor, constant: -2)
    NSLayoutConstraint.activate([
      capsuleTopConstraint!, capsuleBottomConstraint!,
      capsuleLeadingConstraint!, capsuleTrailingConstraint!,
    ])
    contentView.addSubview(candidateLabel)
    NSLayoutConstraint.activate([
      candidateLabel.topAnchor.constraint(equalTo: contentView.topAnchor),
      candidateLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
      candidateLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      candidateLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
    ])
  }

  private var candidateLabel: UILabel = {
    let label = UILabel(frame: .zero)
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    // Round 19: clip glyphs to the cell so fallback-font text wider
    // than the measured cell width cannot paint into the next cell.
    label.clipsToBounds = true
    label.lineBreakMode = .byClipping
    return label
  }()

  /// 胶囊/气泡圆角统一落点 (264 方块气泡修复)。
  /// 旧实现只在 layoutSubviews 里按 capsuleView.bounds.height/2
  /// 写半径: cell 首次布局/复用换模式时 bounds 可能还是 0 或
  /// 上一任尺寸, 写下 0/旧半径后, 若 cell frame 不再变化
  /// (同尺寸复用、收起<->展开只改内缩约束), layoutSubviews
  /// 不再触发, 首选胶囊就以方块上屏 (用户截图 o 首选)。
  /// 修: 半径按几何算 (展开恒 12; 收起 = (cell高-上下内缩6)/2,
  /// cell 高未定用栏高几何兜底 28 -> 11), 永不写 0; 且
  /// applyContent / prepareForReuse / 入窗都重刷, 不单靠
  /// layoutSubviews。玻璃层同步半径 + masksToBounds, 防
  /// UIGlassEffect 形状在零尺寸创建时定格成方块。
  private func applyCapsuleCornerRadius() {
    let radius: CGFloat
    if isExpandedBubble {
      radius = ExpandedCandidateBubble.cornerRadius
    } else {
      let cellHeight = bounds.height > 0 ? bounds.height : 28
      radius = max(1, (cellHeight - 6) / 2)
    }
    capsuleView.layer.cornerRadius = radius
    capsuleView.layer.cornerCurve = .continuous
    capsuleView.clipsToBounds = true
    capsuleView.layer.masksToBounds = true
    if let glassView = glassView {
      glassView.layer.cornerRadius = radius
      glassView.layer.cornerCurve = .continuous
      glassView.clipsToBounds = true
      glassView.layer.masksToBounds = true
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    applyCapsuleCornerRadius()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    // 入窗时几何已定: 再刷一次半径并请求重排, 兜住
    // 出窗期间零尺寸布局写下的旧值。
    if window != nil {
      applyCapsuleCornerRadius()
      setNeedsLayout()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// 当每次 CandidateSuggestion 发生变化时调用此方法，来更新 UI
  func updateWithCandidateSuggestion(
    _ suggestion: CandidateSuggestion,
    style: CandidateBarStyle? = nil,
    showIndex: Bool? = nil,
    showComment: Bool? = nil,
    expandedBubble: Bool = false
  ) {
    isExpandedBubble = expandedBubble
    if let showIndex = showIndex {
      self.showIndex = showIndex
    }
    if let showComment = showComment {
      self.showComment = showComment
    }
    self.style = style
    candidateSuggestion = suggestion

    // 同步落字, 不等 setNeedsUpdateConfiguration 的下一轮:
    // 快速打字时 reloadData 一键一次, 延迟更新会让复用 cell
    // 先以旧字/空字参与布局与绘制, 再被新字覆盖, 看起来就是
    // 候选重叠/乱码一闪 (build-112 反馈)。updateConfiguration
    // 只保留给 highlighted/selected 状态变化时重算胶囊。
    applyContent(isHighlighted: isHighlighted, isSelected: isSelected)
  }

  /// 按当前 candidateSuggestion/style 同步刷新 label 与胶囊。
  private func applyContent(isHighlighted: Bool, isSelected: Bool) {
    // 气泡几何: 展开上下内缩 4、左右贴 cell 边 (间隙由
    // layout interitem 给); 收起旧值 3/2 不动。
    let verticalInset = isExpandedBubble
      ? ExpandedCandidateBubble.cellVerticalInset : 2
    capsuleTopConstraint?.constant = verticalInset
    capsuleBottomConstraint?.constant = -verticalInset
    capsuleLeadingConstraint?.constant = isExpandedBubble ? 0 : 2
    capsuleTrailingConstraint?.constant = isExpandedBubble ? 0 : -2
    // 模式/内缩刚变就同步刷半径并请求重排 (264 方块修复):
    // 收起分支旧实现不 setNeedsLayout, 同尺寸复用换模式时
    // 半径停在上一任 (含零尺寸布局的 0)。
    applyCapsuleCornerRadius()
    setNeedsLayout()
    // 系统背景恒 clear: prepareForReuse 旧实现置 nil 后,
    // 高亮/选中时系统默认背景可能以方块垫在胶囊下。
    backgroundConfiguration = UIBackgroundConfiguration.clear()

    let isPreferred = candidateSuggestion?.isAutocomplete ?? false
    if let style = style, let suggestion = candidateSuggestion {
      // 展开气泡字色: 首选主题色字 (style 首选色即候选
      // 主题色) 压主题浅底, 其余墨字压白气泡, 注释
      // ink3 降档; 字号恒 20 (预览几何)。
      candidateLabel.attributedText = suggestion.attributeString(
        showIndex: showIndex, showComment: showComment, style: style,
        textColorOverride: isExpandedBubble
          ? (isPreferred
            ? style.preferredCandidateTextColor : QiziIcons.ink)
          : nil,
        commentColorOverride: isExpandedBubble
          ? (isPreferred
            ? ExpandedCandidateBubble.preferredCommentText
            : QiziIcons.ink3)
          : nil,
        fontSizeOverride: isExpandedBubble
          ? ExpandedCandidateBubble.fontSize : nil)
    } else {
      // 无候选/无样式时清掉旧字, 绝不留上一任的文字。
      candidateLabel.attributedText = nil
    }

    if isExpandedBubble {
      // 每候选一张气泡: 首选主题浅底+内描边, 其余白
      // 气泡 (深色 panel 抬升档); 按下/高亮换
      // keyPressed 底给回执, 首选按下仍主题浅底。
      capsuleView.isHidden = candidateSuggestion == nil
      capsuleView.backgroundColor = isPreferred
        ? ExpandedCandidateBubble.preferredBackground
        : (isHighlighted || isSelected)
          ? ExpandedCandidateBubble.pressedBackground
          : ExpandedCandidateBubble.bubbleBackground
      // 发丝边给白气泡在画布上定界 (深色同理); cgColor
      // 是快照, trait 变化在 traitCollectionDidChange 重刷。
      let dark = traitCollection.userInterfaceStyle == .dark
      capsuleView.layer.borderWidth = isPreferred ? 1.5 : 0.5
      capsuleView.layer.borderColor = isPreferred
        ? ExpandedCandidateBubble.preferredBorderColor(
          dark: dark).cgColor
        : QiziTheme.hairline(dark: dark).cgColor
      // 气泡不叠玻璃: 展开一屏几十格, 每格一层玻璃超
      // 键盘扩展内存/帧预算 (QiziGlass 小面积原则)。
      glassView?.isHidden = true
      setNeedsLayout()
      return
    }

    capsuleView.layer.borderWidth = 0
    glassView?.isHidden = false
    let showCapsule = isPreferred || isSelected || isHighlighted
    capsuleView.isHidden = !showCapsule
    if showCapsule {
      capsuleView.backgroundColor = style?.preferredCandidateBackgroundColor
      if glassView == nil, let glass = QiziGlass.makeEffectView(cornerRadius: 13) {
        glassView = glass
        glass.translatesAutoresizingMaskIntoConstraints = false
        capsuleView.addSubview(glass)
        NSLayoutConstraint.activate([
          glass.topAnchor.constraint(equalTo: capsuleView.topAnchor),
          glass.bottomAnchor.constraint(equalTo: capsuleView.bottomAnchor),
          glass.leadingAnchor.constraint(equalTo: capsuleView.leadingAnchor),
          glass.trailingAnchor.constraint(equalTo: capsuleView.trailingAnchor),
        ])
        // 玻璃在零尺寸时创建: 立刻按几何刷半径+裁切,
        // 不等 layoutSubviews (264 方块修复)。
        applyCapsuleCornerRadius()
        setNeedsLayout()
      }
    }
  }

  override func traitCollectionDidChange(
    _ previousTraitCollection: UITraitCollection?
  ) {
    super.traitCollectionDidChange(previousTraitCollection)
    // 深浅切换: 动态色底/字自动跟随, 只发丝边 cgColor
    // 快照需重刷; 顺带整格按当前状态重算一遍保一致。
    if previousTraitCollection?.userInterfaceStyle
      != traitCollection.userInterfaceStyle {
      applyContent(isHighlighted: isHighlighted, isSelected: isSelected)
    }
  }

  override func updateConfiguration(using state: UICellConfigurationState) {
    applyContent(isHighlighted: state.isHighlighted, isSelected: state.isSelected)
    self.backgroundConfiguration = UIBackgroundConfiguration.clear()
  }

  /// 为 UICellConfigurationState 添加自定义属性 candidateSuggestion
  override var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.candidateSuggestion = candidateSuggestion
    return state
  }

  override func prepareForReuse() {
    super.prepareForReuse()

    // 状态全清: 旧实现只清 label 不清 candidateSuggestion/style,
    // 复用后 updateConfiguration 仍能按旧候选把字画回来, 与新
    // 候选叠在一起 (build-112 重叠乱码的复用侧根源)。
    candidateSuggestion = nil
    style = nil
    isExpandedBubble = false
    capsuleView.layer.borderWidth = 0
    glassView?.isHidden = false
    showIndex = false
    showComment = false
    capsuleView.isHidden = true
    capsuleView.backgroundColor = nil
    candidateLabel.attributedText = nil
    contentConfiguration = nil
    // 不置 nil (264 方块修复): nil 时系统默认背景可能在
    // 高亮/选中时以方块出现; 恒 clear, 胶囊是唯一底。
    backgroundConfiguration = UIBackgroundConfiguration.clear()
    layer.removeAllAnimations()
    contentView.layer.removeAllAnimations()
    capsuleView.layer.removeAllAnimations()
    glassView?.layer.removeAllAnimations()
    // 半径回几何兜底值, 不把上一任的 0/旧半径带给下一任。
    applyCapsuleCornerRadius()
  }
}

/// 扩展 UIConfigurationStateCustomKey，用来表示 state 中自定义的数据
private extension UIConfigurationStateCustomKey {
  static let candidateSuggestionItem = UIConfigurationStateCustomKey("com.ihsiao.apps.hamster.keyboard.CandidateSuggestionCell.item")
}

/// 扩展 UICellConfigurationState，添加自定义数据属性
private extension UICellConfigurationState {
  var candidateSuggestion: CandidateSuggestion? {
    get {
      self[.candidateSuggestionItem] as? CandidateSuggestion
    }
    set {
      self[.candidateSuggestionItem] = newValue
    }
  }
}

public extension CandidateSuggestion {
  func attributeString(
    showIndex: Bool, showComment: Bool, style: CandidateBarStyle,
    textColorOverride: UIColor? = nil,
    commentColorOverride: UIColor? = nil,
    fontSizeOverride: CGFloat? = nil
  ) -> NSAttributedString {
    let result = NSMutableAttributedString()

    let label = label.trimmingCharacters(in: .whitespaces)
    // 栖字 v4: 候选不要序号 (用户已定), 无视旧配置 displayIndexOfCandidateWord
    let showIndex = false
    if showIndex, !label.isEmpty {
      let labelColor = isAutocomplete ? style.preferredCandidateLabelColor : style.candidateLabelColor
      let labelAttributeString = NSAttributedString(string: label, attributes: [.foregroundColor: labelColor, .font: style.candidateLabelFont])
      result.append(labelAttributeString)
    }

    let textColor = textColorOverride
      ?? (isAutocomplete ? style.preferredCandidateTextColor : style.candidateTextColor)
    // 首选加粗 (build-109 反馈): semibold + 胶囊底 + 主题字色;
    // 次选保持 regular。测宽走同一 attributeString, 不截字。
    let textPointSize = fontSizeOverride
      ?? style.candidateTextFont.pointSize
    let textFont = isAutocomplete
      ? UIFont.systemFont(ofSize: textPointSize, weight: .semibold)
      : (fontSizeOverride != nil
        ? UIFont.systemFont(ofSize: textPointSize)
        : style.candidateTextFont)
    // 固定行高 = 候选字字体行高: 注释小字/emoji 混排
    // 不改变行高, label 整行居中时主字基线恒定,
    // 高亮加粗与注释有无都不上下漂 (2026-12-24 抖动)。
    let paragraph = NSMutableParagraphStyle()
    let lineHeight = fontSizeOverride != nil
      ? textFont.lineHeight : style.candidateTextFont.lineHeight
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    paragraph.alignment = .center
    let textAttributeString = NSAttributedString(string: (showIndex && !label.isEmpty) ? " \(title)" : title, attributes: [.foregroundColor: textColor, .font: textFont, .paragraphStyle: paragraph])
    result.append(textAttributeString)

    if showComment, let comment = subtitle {
      let commentColor = commentColorOverride
        ?? (isAutocomplete ? style.preferredCandidateCommentTextColor : style.candidateCommentTextColor)
      let commentAttributeString = NSAttributedString(string: " \(comment)", attributes: [.foregroundColor: commentColor, .font: style.candidateCommentFont, .paragraphStyle: paragraph])
      result.append(commentAttributeString)
    }

    return result
  }
}

// MARK: - 候选测宽缓存 (build-112 不跟手)

/// sizeForItemAt 的测宽结果缓存。flow layout 每键 reloadData
/// 后会对全部候选 (上限 100) 逐个问尺寸, 旧实现每个都拼
/// attributeString + UILabel.sizeThatFits; 同一词在相邻按键的
/// 候选里反复出现 (我也X 前缀族), 缓存后只测第一次。
/// 键含全部影响宽度的输入 (标题/注释/首选加粗/注释开关/
/// 两种字体/测宽上限), 命中即与现测完全一致, 不改布局结果。
/// 只在主线程用 (collection view 布局), 无需加锁。
enum CandidateWidthCache {
  private struct Key: Hashable {
    let title: String
    let subtitle: String?
    let isAutocomplete: Bool
    let showComment: Bool
    let textFontName: String
    let textFontSize: CGFloat
    let commentFontName: String
    let commentFontSize: CGFloat
    let targetWidth: CGFloat
  }

  private static var cache: [Key: CGFloat] = [:]
  private static let capacity = 1024

  /// 返回与旧 sizeForItemAt 相同的 label 宽度 (不含左右边距,
  /// 不含单字最小宽修正, 那两步仍在调用方)。
  static func labelWidth(
    candidate: CandidateSuggestion,
    style: CandidateBarStyle,
    showComment: Bool,
    targetWidth: CGFloat,
    fontSizeOverride: CGFloat? = nil
  ) -> CGFloat {
    let key = Key(
      title: candidate.title,
      subtitle: showComment ? candidate.subtitle : nil,
      isAutocomplete: candidate.isAutocomplete,
      showComment: showComment,
      textFontName: style.candidateTextFont.fontName,
      textFontSize: fontSizeOverride
        ?? style.candidateTextFont.pointSize,
      commentFontName: style.candidateCommentFont.fontName,
      commentFontSize: style.candidateCommentFont.pointSize,
      targetWidth: targetWidth)
    if let cached = cache[key] {
      return cached
    }
    let attributeString = candidate.attributeString(
      showIndex: false, showComment: showComment, style: style,
      fontSizeOverride: fontSizeOverride)
    let width = UILabel.estimatedAttributeSize(
      attributeString,
      targetSize: CGSize(width: targetWidth, height: 0)).width
    if cache.count >= capacity {
      cache.removeAll(keepingCapacity: true)
    }
    cache[key] = width
    return width
  }
}
