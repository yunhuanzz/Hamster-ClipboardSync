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

  /// 首位候选液态玻璃底 (iOS 26, 按需创建; 无玻璃时用背景配置的浅灰胶囊)
  private var glassView: UIVisualEffectView?

  override init(frame: CGRect) {
    super.init(frame: frame)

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
    self.style = style
    if let showIndex = showIndex {
      self.showIndex = showIndex
    }
    if let showComment = showComment {
      self.showComment = showComment
    }
    guard candidateSuggestion != suggestion else { return }
    candidateSuggestion = suggestion

    // 调用此方法后，下面重载的属性 configurationState 就会包含新的 candidateSuggestion
    setNeedsUpdateConfiguration()
  }

  override func updateConfiguration(using state: UICellConfigurationState) {
    if let style = style, let attributeText = state.candidateSuggestion?.attributeString(showIndex: showIndex, showComment: showComment, style: style) {
      candidateLabel.attributedText = attributeText
    }

    var backgroundConfiguration = UIBackgroundConfiguration.clear()
    let isPreferred = (state.candidateSuggestion?.isAutocomplete ?? false) || state.isSelected || state.isHighlighted
    if isPreferred {
      // 首位候选胶囊收紧 (2026-12-20 用户: 胶囊不好看): 不再占满
      // 整格高度的纯白大胶囊, 上下内缩 5pt、左右 1pt, 圆角 11,
      // 底色与键帽同档浅灰 (见 QiziTheme.firstCandidateCapsule)。
      // iOS 26 有液态玻璃时改用玻璃底, 背景配置保持透明。
      if glassView == nil {
        glassView = QiziGlass.makeEffectView(cornerRadius: 11)
        if let glassView {
          contentView.insertSubview(glassView, belowSubview: candidateLabel)
          glassView.translatesAutoresizingMaskIntoConstraints = false
          NSLayoutConstraint.activate([
            glassView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            glassView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
            glassView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 1),
            glassView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -1),
          ])
        }
      }
      if glassView == nil {
        backgroundConfiguration.cornerRadius = 11
        backgroundConfiguration.backgroundInsets = NSDirectionalEdgeInsets(top: 5, leading: 1, bottom: 5, trailing: 1)
        backgroundConfiguration.backgroundColor = style?.preferredCandidateBackgroundColor
      }
    }
    glassView?.isHidden = !isPreferred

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

    glassView?.isHidden = true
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
    // 栖字 v4: 首选 semibold, 其余 regular; 无序号由配置 displayIndexOfCandidateWord=false 控制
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
