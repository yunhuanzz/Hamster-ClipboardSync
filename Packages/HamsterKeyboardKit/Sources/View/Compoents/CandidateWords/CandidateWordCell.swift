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
    // 样式变了 (主题色/字号) 即使候选没变也要重绘, 否则改设置不生效。
    let styleChanged = self.style != style
    self.style = style
    guard candidateSuggestion != suggestion || styleChanged else { return }
    candidateSuggestion = suggestion

    // 调用此方法后，下面重载的属性 configurationState 就会包含新的 candidateSuggestion
    setNeedsUpdateConfiguration()
  }

  override func updateConfiguration(using state: UICellConfigurationState) {
    if let style = style, let attributeText = state.candidateSuggestion?.attributeString(showIndex: showIndex, showComment: showComment, style: style) {
      candidateLabel.attributedText = attributeText
    }

    let backgroundConfiguration = UIBackgroundConfiguration.clear()
    let isPreferred = (state.candidateSuggestion?.isAutocomplete ?? false) || state.isSelected || state.isHighlighted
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

    self.backgroundConfiguration = backgroundConfiguration
  }

  /// 为 UICellConfigurationState 添加自定义属性 candidateSuggestion
  override var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.candidateSuggestion = candidateSuggestion
    return state
  }

  override func prepareForReuse() {
    super.prepareForReuse()

    capsuleView.isHidden = true
    candidateLabel.attributedText = nil
    contentConfiguration = nil
    backgroundConfiguration = nil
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
    let textAttributeString = NSAttributedString(string: (showIndex && !label.isEmpty) ? " \(title)" : title, attributes: [.foregroundColor: textColor, .font: textFont])
    result.append(textAttributeString)

    if showComment, let comment = subtitle {
      let commentColor = isAutocomplete ? style.preferredCandidateCommentTextColor : style.candidateCommentTextColor
      let commentAttributeString = NSAttributedString(string: " \(comment)", attributes: [.foregroundColor: commentColor, .font: style.candidateCommentFont])
      result.append(commentAttributeString)
    }

    return result
  }
}
