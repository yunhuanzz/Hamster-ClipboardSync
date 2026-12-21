//
//  CandidateWordsView.swift
//
//
//  Created by morse on 2023/8/19.
//

import Combine
import HamsterKit
import HamsterUIKit
import UIKit

/**
 候选栏视图
 */
public class CandidateBarView: NibLessView {
  /// 候选区状态
  public enum State {
    /// 展开
    case expand
    /// 收起
    case collapse

    func isCollapse() -> Bool {
      return self == .collapse
    }
  }

  private var style: CandidateBarStyle
  private var actionHandler: KeyboardActionHandler
  private var keyboardContext: KeyboardContext
  private var rimeContext: RimeContext
  private var userInterfaceStyle: UIUserInterfaceStyle
  private var cancellables = Set<AnyCancellable>()

  /// 拼音Label
  lazy var phoneticLabel: UILabel = {
    let label = UILabel(frame: .zero)
    label.textAlignment = .left
    label.numberOfLines = 1
    label.adjustsFontSizeToFitWidth = true
    // 长拼音最多缩到 0.7, 再长截尾, 不缩成看不清的小字。
    label.minimumScaleFactor = 0.7
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 划动分页的候选文字区域
  lazy var candidatesArea: CandidateWordsCollectionView = {
    let view = CandidateWordsCollectionView(
      style: style,
      keyboardContext: keyboardContext,
      actionHandler: actionHandler,
      rimeContext: rimeContext)
    view.backgroundColor = .clear
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 手动分页的候选文字区域
  lazy var candidatesPagingArea: CandidatesPagingCollectionView = {
    let view = CandidatesPagingCollectionView(
      style: style,
      keyboardContext: keyboardContext,
      actionHandler: actionHandler,
      rimeContext: rimeContext)
    view.backgroundColor = .clear
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 展开/收起圆钮直径: 候选行高约 29pt, 28pt 正圆与工具栏
  /// 35pt 圆钮同语言 (小而美), 玻璃底 + 细线 chevron。
  static let controlCircleDiameter: CGFloat = 28
  /// 圆钮距键盘右缘内缩 (build-113 反馈: 下箭头贴边易误触),
  /// 与候选区左 inset 对称留白, 不再顶到屏幕边缘。
  static let controlTrailingInset: CGFloat = 12
  /// 热区宽: 视觉圆 28, 命中区扩到 HIG 最小 44 (含内缩区)。
  static let controlHitWidth: CGFloat = 44

  /// 候选区展开或收起控制按钮: 容器即热区 (44 宽), 内含
  /// 28pt 玻璃圆钮右对齐内缩; 联想态同钮换 ✕。
  lazy var controlStateView: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .clear
    view.addSubview(controlCircleButton)

    NSLayoutConstraint.activate([
      controlCircleButton.widthAnchor.constraint(equalToConstant: Self.controlCircleDiameter),
      controlCircleButton.heightAnchor.constraint(equalToConstant: Self.controlCircleDiameter),
      controlCircleButton.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      controlCircleButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])

    view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(changeState)))
    return view
  }()

  lazy var controlCircleButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.tintColor = style.candidateTextColor
    button.layer.cornerRadius = Self.controlCircleDiameter / 2
    button.layer.cornerCurve = .continuous
    button.clipsToBounds = true
    button.setImage(stateImage(.collapse), for: .normal)
    button.isUserInteractionEnabled = false
    if let glassView = QiziGlass.makeEffectView(cornerRadius: Self.controlCircleDiameter / 2) {
      glassView.translatesAutoresizingMaskIntoConstraints = false
      button.insertSubview(glassView, at: 0)
      NSLayoutConstraint.activate([
        glassView.topAnchor.constraint(equalTo: button.topAnchor),
        glassView.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        glassView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
        glassView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
      ])
    }
    return button
  }()

  // MARK: - 计算属性

  /// 布局配置
  private var layoutConfig: KeyboardLayoutConfiguration {
    .standard(for: keyboardContext)
  }

  init(style: CandidateBarStyle, actionHandler: KeyboardActionHandler, keyboardContext: KeyboardContext, rimeContext: RimeContext) {
    self.style = style
    self.actionHandler = actionHandler
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext
    self.userInterfaceStyle = keyboardContext.colorScheme

    super.init(frame: .zero)

    setupContentView()
  }

  func setupContentView() {
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
    // 下文联想/英文纠错展示时, 右侧展开箭头变 ✕ (点按关掉
    // 本次联想, 候选栏收起回工具栏); 引擎候选时恢复箭头。
    // 联想只有几条, 展开分页对它没有意义, ✕ 是唯一需要的动作。
    rimeContext.$externalSuggestionsKind
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.refreshStateImage()
      }
      .store(in: &cancellables)
  }

  /// 构建视图层次
  override public func constructViewHierarchy() {
    // 非内嵌模式添加拼写区域
    if !keyboardContext.enableEmbeddedInputMode {
      addSubview(phoneticLabel)
    }
    if keyboardContext.swipePaging {
      addSubview(candidatesArea)
      addSubview(controlStateView)
    } else {
      addSubview(candidatesPagingArea)
    }
  }

  /// 激活视图约束
  override public func activateViewConstraints() {
    let buttonInsets = layoutConfig.buttonInsets
    let codingAreaHeight: CGFloat = keyboardContext.heightOfCodingArea
    // 编码区顶部留白 (build-112 截图: 拼音贴顶边、左上角被
    // 面板 26pt 圆角裁掉首字母): 拼音行下移 2pt、左 inset
    // 16pt 躲开圆角弧线; 候选区左 inset 10pt, 首位胶囊不
    // 再贴边被裁, 候选字与拼音左缘大致对齐 (10 + cell 内
    // 边距 7 ≈ 16)。工具栏总高不变, 候选区让出这 2pt。
    let phoneticTopInset: CGFloat = 2
    let phoneticLeadingInset: CGFloat = 16
    let candidatesLeadingInset = max(buttonInsets.left, 10)
    let controlStateHeight: CGFloat = keyboardContext.heightOfToolbar
      - (keyboardContext.enableEmbeddedInputMode ? 0 : codingAreaHeight + phoneticTopInset)
    let candidatesView = keyboardContext.swipePaging ? candidatesArea : candidatesPagingArea

    /// 内嵌模式
    if keyboardContext.enableEmbeddedInputMode {
      if keyboardContext.swipePaging {
        NSLayoutConstraint.activate([
          candidatesView.topAnchor.constraint(equalTo: topAnchor),
          candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
          candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: candidatesLeadingInset),
          candidatesView.trailingAnchor.constraint(equalTo: controlStateView.leadingAnchor),

          controlStateView.widthAnchor.constraint(equalToConstant: Self.controlHitWidth),
          controlStateView.topAnchor.constraint(equalTo: topAnchor),
          controlStateView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.controlTrailingInset),
          controlStateView.heightAnchor.constraint(equalToConstant: controlStateHeight)
        ])
      } else {
        NSLayoutConstraint.activate([
          candidatesView.topAnchor.constraint(equalTo: topAnchor),
          candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
          candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: candidatesLeadingInset),
          candidatesView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -buttonInsets.right)
        ])
      }
    } else {
      if keyboardContext.swipePaging {
        NSLayoutConstraint.activate([
          phoneticLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: phoneticLeadingInset),
          // 右侧留热区+内缩给展开圆钮, 拼音不钻到图标下。
          phoneticLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(Self.controlHitWidth + Self.controlTrailingInset)),
          phoneticLabel.topAnchor.constraint(equalTo: topAnchor, constant: phoneticTopInset),
          phoneticLabel.heightAnchor.constraint(equalToConstant: codingAreaHeight),

          candidatesView.topAnchor.constraint(equalTo: phoneticLabel.bottomAnchor),
          candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
          candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: candidatesLeadingInset),
          candidatesView.trailingAnchor.constraint(equalTo: controlStateView.leadingAnchor),

          controlStateView.widthAnchor.constraint(equalToConstant: Self.controlHitWidth),
          controlStateView.topAnchor.constraint(equalTo: phoneticLabel.bottomAnchor),
          controlStateView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.controlTrailingInset),
          controlStateView.heightAnchor.constraint(equalToConstant: controlStateHeight)
        ])
      } else {
        NSLayoutConstraint.activate([
          phoneticLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: phoneticLeadingInset),
          // 右侧留热区+内缩给展开圆钮, 拼音不钻到图标下。
          phoneticLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(Self.controlHitWidth + Self.controlTrailingInset)),
          phoneticLabel.topAnchor.constraint(equalTo: topAnchor, constant: phoneticTopInset),
          phoneticLabel.heightAnchor.constraint(equalToConstant: codingAreaHeight),

          candidatesView.topAnchor.constraint(equalTo: phoneticLabel.bottomAnchor),
          candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
          candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: candidatesLeadingInset),
          candidatesView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -buttonInsets.right)
        ])
      }
    }
  }

  override public func setupAppearance() {
    phoneticLabel.font = style.phoneticTextFont
    phoneticLabel.textColor = style.phoneticTextColor
    controlCircleButton.tintColor = style.candidateTextColor
    controlCircleButton.backgroundColor = style.toolbarButtonBackgroundColor

    if keyboardContext.swipePaging {
      candidatesArea.setupStyle(style)
    } else {
      candidatesPagingArea.setupStyle(style)
    }
  }

  func setStyle(_ style: CandidateBarStyle) {
    self.style = style
    setupAppearance()
  }

  @objc func changeState() {
    // 联想/纠错展示中: 右侧是 ✕, 点按关掉本次外部建议
    // (不打断联想链学习, 下次上屏照常给联想)。
    if rimeContext.externalSuggestionsKind != .none {
      rimeContext.clearExternalSuggestions()
      if !keyboardContext.candidatesViewState.isCollapse() {
        keyboardContext.candidatesViewState = .collapse
      }
      refreshStateImage()
      return
    }
    let state: State = keyboardContext.candidatesViewState.isCollapse() ? .expand : .collapse
    keyboardContext.candidatesViewState = state
    // 输入统计: 展开候选网格找词算一次翻页。
    if state == .expand {
      rimeContext.noteCandidatePageFlip()
    }
    refreshStateImage()
  }

  private func refreshStateImage() {
    if rimeContext.externalSuggestionsKind != .none {
      let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold, scale: .default)
      controlCircleButton.setImage(UIImage(systemName: "xmark", withConfiguration: config), for: .normal)
      controlStateView.accessibilityLabel = "关闭联想"
      return
    }
    let state = keyboardContext.candidatesViewState
    controlCircleButton.setImage(stateImage(state), for: .normal)
    controlStateView.accessibilityLabel = state.isCollapse() ? "展开候选" : "收起候选"
  }

  // 状态图片
  func stateImage(_ state: State) -> UIImage? {
    let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold, scale: .default)
    return state == .collapse
      ? UIImage(systemName: "chevron.down", withConfiguration: config)
      : UIImage(systemName: "chevron.up", withConfiguration: config)
  }
}
