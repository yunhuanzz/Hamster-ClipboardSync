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

  /// 坏候选标记旗帜钮 (展开候选时出现, 收起时宽 0 不占
  /// 候选区): 与展开/收起圆钮同语言 (28pt 玻璃圆), 位于
  /// 其左侧。展开找词正是候选有问题的时候, 旗帜在这里
  /// 最顺手; 收起态不常驻, 免得挤候选宽度。点按标记
  /// 当前这组候选 (快照进输入统计导出), 不打断组字。
  lazy var flagStateView: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .clear
    view.isHidden = true
    view.accessibilityLabel = "标记这组候选有问题"
    view.accessibilityTraits = .button
    view.addSubview(flagCircleButton)

    NSLayoutConstraint.activate([
      flagCircleButton.widthAnchor.constraint(equalToConstant: Self.controlCircleDiameter),
      flagCircleButton.heightAnchor.constraint(equalToConstant: Self.controlCircleDiameter),
      flagCircleButton.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      flagCircleButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])

    view.addGestureRecognizer(
      UITapGestureRecognizer(target: self, action: #selector(flagCandidatesTapped)))
    return view
  }()

  lazy var flagCircleButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.tintColor = style.candidateTextColor
    button.layer.cornerRadius = Self.controlCircleDiameter / 2
    button.layer.cornerCurve = .continuous
    button.clipsToBounds = true
    let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold, scale: .default)
    button.setImage(UIImage(systemName: "flag", withConfiguration: config), for: .normal)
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

  /// 旗帜钮容器宽约束: 展开 44 (热区), 收起 0。
  private var flagStateWidthConstraint: NSLayoutConstraint?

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
    if keyboardContext.swipePaging {
      // 旗帜钮宽约束单独持有, 展开/收起时切 44/0。
      let width = flagStateView.widthAnchor.constraint(equalToConstant: 0)
      width.isActive = true
      flagStateWidthConstraint = width
    }
    setupAppearance()
    // 坏候选标记第二入口: 长按拼音行 (候选栏顶部编码区)。
    // 手势挂在候选栏本体, delegate 只放行拼音行高度带内
    // 的触摸, 与候选长按菜单 (候选行内) / 横滑翻页 /
    // 下滑展开互不重叠; 内嵌模式无拼音行, 永不放行。
    let flagLongPress = UILongPressGestureRecognizer(
      target: self, action: #selector(flagCandidatesLongPressed(_:)))
    flagLongPress.minimumPressDuration = 0.5
    flagLongPress.delegate = self
    addGestureRecognizer(flagLongPress)
    // 下文联想/英文纠错展示时, 右侧展开箭头变 ✕ (点按关掉
    // 本次联想, 候选栏收起回工具栏); 引擎候选时恢复箭头。
    // 联想只有几条, 展开分页对它没有意义, ✕ 是唯一需要的动作。
    rimeContext.$externalSuggestionsKind
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.refreshStateImage()
        self?.refreshFlagButtonVisibility()
      }
      .store(in: &cancellables)
    keyboardContext.$candidatesViewState
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.refreshFlagButtonVisibility()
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
      addSubview(flagStateView)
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
          candidatesView.trailingAnchor.constraint(equalTo: flagStateView.leadingAnchor),

          flagStateView.trailingAnchor.constraint(equalTo: controlStateView.leadingAnchor),
          flagStateView.topAnchor.constraint(equalTo: topAnchor),
          flagStateView.heightAnchor.constraint(equalToConstant: controlStateHeight),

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
          candidatesView.trailingAnchor.constraint(equalTo: flagStateView.leadingAnchor),

          flagStateView.trailingAnchor.constraint(equalTo: controlStateView.leadingAnchor),
          flagStateView.topAnchor.constraint(equalTo: phoneticLabel.bottomAnchor),
          flagStateView.heightAnchor.constraint(equalToConstant: controlStateHeight),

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
    flagCircleButton.tintColor = style.candidateTextColor
    flagCircleButton.backgroundColor = style.toolbarButtonBackgroundColor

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
    // 一致性记录器钩子 10/12: 展开 op 在 UI 入口记
    // (loadMore 被前置 guard 挡下时步也不丢), 收起记
    // 瞬时 op 定稿展开步。begin/end 必须配对: 旧实现
    // 展开只 begin 不 end, opCallDepth 永久 >=1, 之后
    // 所有 op (清屏/按键/选词/收起) 全被判嵌套吞进展
    // 开步 (254 trace 末步 159 个 executedCalls、20 个
    // events 顶满上限、finalState 变成几分钟后的候选
    // 词)。loadMore 经 Combine 主队列异步到达, 与本步
    // 的合并由 TestRecorder.beginOp 同型 expand 去重做。
    if state == .expand {
      TestRecorder.shared.beginOp(
        ["type": "expandCandidates"],
        call: "CandidateBarView.changeState",
        args: [:], context: rimeContext)
    }
    keyboardContext.candidatesViewState = state
    if state == .expand {
      TestRecorder.shared.endOp()
    }
    if state == .collapse {
      TestRecorder.shared.recordOp(
        ["type": "collapseCandidates"],
        call: "CandidateBarView.changeState",
        context: rimeContext) {}
    }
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
    // 旧版 chevron+横线 (预览 B): 收起态显示 ∨+线 (点按展开),
    // 展开态 ∧+线 (点按收起)。
    return QiziIcons.chevronLineImage(down: state == .collapse, size: 16)
  }

  // MARK: - 坏候选标记

  /// 旗帜钮只在展开候选且引擎候选展示时出现 (联想/纠错
  /// 态标记无意义); 收起时宽 0, 候选区恢复全宽。
  private func refreshFlagButtonVisibility() {
    guard keyboardContext.swipePaging else { return }
    let visible = !keyboardContext.candidatesViewState.isCollapse()
      && rimeContext.externalSuggestionsKind == .none
    flagStateView.isHidden = !visible
    flagStateWidthConstraint?.constant = visible ? Self.controlHitWidth : 0
  }

  @objc private func flagCandidatesTapped() {
    flagCurrentCandidates()
  }

  @objc private func flagCandidatesLongPressed(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began else { return }
    flagCurrentCandidates()
  }

  /// 标记当前这组候选: 成功才震动 + toast, 无候选/外部
  /// 建议时静默无操作 (不假装标记成功)。组字不中断,
  /// 随后选词或取消时快照自动定稿。
  private func flagCurrentCandidates() {
    guard rimeContext.flagCurrentCandidates() else { return }
    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    showFlagToast()
  }

  /// 标记确认 toast: 键盘顶部居中胶囊, 不拦截触摸,
  /// 2 秒淡出; 新标记顶掉旧 toast。
  private func showFlagToast() {
    var container: UIView = self
    while let superview = container.superview, !(superview is UIWindow) {
      container = superview
    }
    container.subviews
      .compactMap { $0 as? FlaggedCandidateToastView }
      .forEach { $0.removeFromSuperview() }
    let toast = FlaggedCandidateToastView()
    toast.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(toast)
    NSLayoutConstraint.activate([
      toast.centerXAnchor.constraint(equalTo: container.centerXAnchor),
      toast.topAnchor.constraint(equalTo: container.topAnchor, constant: 56),
      toast.leadingAnchor.constraint(
        greaterThanOrEqualTo: container.leadingAnchor, constant: 16),
      toast.trailingAnchor.constraint(
        lessThanOrEqualTo: container.trailingAnchor, constant: -16),
    ])
    toast.alpha = 0
    UIView.animate(withDuration: 0.18) { toast.alpha = 1 }
    UIView.animate(
      withDuration: 0.25, delay: 2.0, options: [.beginFromCurrentState]
    ) {
      toast.alpha = 0
    } completion: { _ in
      toast.removeFromSuperview()
    }
  }
}

extension CandidateBarView: UIGestureRecognizerDelegate {
  /// 拼音行长按只认编码区高度带内的触摸: 候选行内的
  /// 长按归候选菜单, 展开圆钮/旗帜钮的点按不受影响。
  public func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
  ) -> Bool {
    // 内嵌模式无拼音行, 长按入口关闭 (展开态旗帜钮仍在)。
    guard !keyboardContext.enableEmbeddedInputMode else { return false }
    let location = touch.location(in: self)
    return location.y <= phoneticLabel.frame.maxY
  }
}

/// 坏候选标记确认胶囊 (已标记, 导出统计时带上)。
private final class FlaggedCandidateToastView: UIView {
  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    backgroundColor = QiziIcons.ink
    layer.cornerRadius = 18
    layer.cornerCurve = .continuous
    clipsToBounds = true
    accessibilityLabel = "已标记，导出统计时带上"

    let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold, scale: .default)
    let icon = UIImageView(image: UIImage(systemName: "flag.fill", withConfiguration: config))
    icon.tintColor = QiziIcons.canvas
    icon.contentMode = .scaleAspectFit
    let label = UILabel()
    label.text = "已标记，导出统计时带上"
    label.font = .systemFont(ofSize: 14, weight: .medium)
    label.textColor = QiziIcons.canvas
    let row = UIStackView(arrangedSubviews: [icon, label])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 6
    row.isUserInteractionEnabled = false
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}
