//
//  CandidateWordCell.swift
//
//
//  Created by morse on 2023/8/19.
//

import UIKit

/**
 候选文字单元格
 */
class CandidateWordCell: UICollectionViewCell {
  public static let identifier = "CandidateWordCell"
  private var candidateSuggestion: CandidateSuggestion? = nil
  private var showIndex: Bool = false
  private var showComment: Bool = false
  private var style: CandidateBarStyle? = nil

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
    NSLayoutConstraint.activate([
      capsuleView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
      capsuleView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3),
      capsuleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
      capsuleView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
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

  override func layoutSubviews() {
    super.layoutSubviews()
    // 真胶囊: 半径随实际高度走 (字号/栏高变化时两端始终全圆),
    // 不再写死 11pt (旧值在 24pt 高的底上两端没圆满)。
    let radius = capsuleView.bounds.height / 2
    capsuleView.layer.cornerRadius = radius
    glassView?.layer.cornerRadius = radius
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
    showComment: Bool? = nil
  ) {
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
    if let style = style, let suggestion = candidateSuggestion {
      candidateLabel.attributedText = suggestion.attributeString(showIndex: showIndex, showComment: showComment, style: style)
    } else {
      // 无候选/无样式时清掉旧字, 绝不留上一任的文字。
      candidateLabel.attributedText = nil
    }

    let isPreferred = (candidateSuggestion?.isAutocomplete ?? false) || isSelected || isHighlighted
    capsuleView.isHidden = !isPreferred
    if isPreferred {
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
        setNeedsLayout()
      }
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
    showIndex = false
    showComment = false
    capsuleView.isHidden = true
    candidateLabel.attributedText = nil
    contentConfiguration = nil
    backgroundConfiguration = nil
    layer.removeAllAnimations()
    contentView.layer.removeAllAnimations()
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
  func attributeString(showIndex: Bool, showComment: Bool, style: CandidateBarStyle) -> NSAttributedString {
    let result = NSMutableAttributedString()

    let label = label.trimmingCharacters(in: .whitespaces)
    // 栖字 v4: 候选不要序号 (用户已定), 无视旧配置 displayIndexOfCandidateWord
    let showIndex = false
    if showIndex, !label.isEmpty {
      let labelColor = isAutocomplete ? style.preferredCandidateLabelColor : style.candidateLabelColor
      let labelAttributeString = NSAttributedString(string: label, attributes: [.foregroundColor: labelColor, .font: style.candidateLabelFont])
      result.append(labelAttributeString)
    }

    let textColor = isAutocomplete ? style.preferredCandidateTextColor : style.candidateTextColor
    // 首选加粗 (build-109 反馈): semibold + 胶囊底 + 主题字色;
    // 次选保持 regular。测宽走同一 attributeString, 不截字。
    let textFont = isAutocomplete
      ? UIFont.systemFont(ofSize: style.candidateTextFont.pointSize, weight: .semibold)
      : style.candidateTextFont
    // 固定行高 = 候选字字体行高: 注释小字/emoji 混排
    // 不改变行高, label 整行居中时主字基线恒定,
    // 高亮加粗与注释有无都不上下漂 (2026-12-24 抖动)。
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = style.candidateTextFont.lineHeight
    paragraph.maximumLineHeight = style.candidateTextFont.lineHeight
    paragraph.alignment = .center
    let textAttributeString = NSAttributedString(string: (showIndex && !label.isEmpty) ? " \(title)" : title, attributes: [.foregroundColor: textColor, .font: textFont, .paragraphStyle: paragraph])
    result.append(textAttributeString)

    if showComment, let comment = subtitle {
      let commentColor = isAutocomplete ? style.preferredCandidateCommentTextColor : style.candidateCommentTextColor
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
    targetWidth: CGFloat
  ) -> CGFloat {
    let key = Key(
      title: candidate.title,
      subtitle: showComment ? candidate.subtitle : nil,
      isAutocomplete: candidate.isAutocomplete,
      showComment: showComment,
      textFontName: style.candidateTextFont.fontName,
      textFontSize: style.candidateTextFont.pointSize,
      commentFontName: style.candidateCommentFont.fontName,
      commentFontSize: style.candidateCommentFont.pointSize,
      targetWidth: targetWidth)
    if let cached = cache[key] {
      return cached
    }
    let attributeString = candidate.attributeString(showIndex: false, showComment: showComment, style: style)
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
