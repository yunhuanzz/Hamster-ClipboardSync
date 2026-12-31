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

  // MARK: - 展开页改版 (270, 用户确认预览 2026-12-28)

  /// 展开顶行高 (分段胶囊行): 拼音行下 38pt, 胶囊
  /// 208x34 居中。274 由 40 收 2pt, 与气泡 36 高
  /// 一起保证键盘原高内候选区放满 5 行。
  static let expandedTopRowHeight: CGFloat = 38
  static let segmentedWidth: CGFloat = 208
  static let segmentedHeight: CGFloat = 34
  /// 左拼音栏宽 64, 与候选区间隙 8, 左缘 inset 10。
  static let railWidth: CGFloat = 64
  /// 删除键 62x40 右下悬浮 (274: 不再预留删除行,
  /// 旧版候选区底让 52pt 是展开页底部大空白主因;
  /// 悬浮压住右下约一格候选, 与 GistFlow 截图同
  /// 形态, 滚动到底靠 section 底内缩 52 躲开)。
  static let deleteKeySize = CGSize(width: 62, height: 40)

  /// 278 P0: 展开排法单一事实源在
  /// rimeContext.expandedModeRaw (0=词频,
  /// 1=单字), 本视图不再存副本 (双副本脱同步
  /// 是单字页出词语的显示侧根因)。
  private var expandedMode: ExpandedCandidateMode {
    get {
      rimeContext.expandedModeRaw == 1
        ? .singleCharacter : .frequency
    }
    set {
      rimeContext.expandedModeRaw =
        newValue == .singleCharacter ? 1 : 0
    }
  }
  private var railSyllables: [String] = []
  /// 左栏当前是否有音节可显示 (275 空栏修复):
  /// 全段锁定/无 preedit 时 getPinyinCandidates
  /// 合法返回空, 旧 chrome 只看展开+九键就显示
  /// 左栏并让候选区让出 64+8, 屏上是一整列空白
  /// 白 panel。空时整栏隐藏、候选区回收宽度。
  private var railHasSyllables = false
  private var deleteRepeatWorkItem: DispatchWorkItem?

  /// 词频/单字分段胶囊: 轨道 capsule 灰, 选中白盘
  /// (panel) + semibold 墨字, 与预览一致; 深色走 token。
  lazy var segmentedView: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = UIColor {
      QiziTheme.capsule(dark: $0.userInterfaceStyle == .dark)
    }
    view.layer.cornerRadius = Self.segmentedHeight / 2
    view.layer.cornerCurve = .continuous
    view.isHidden = true
    view.addSubview(frequencyButton)
    view.addSubview(singleCharacterButton)
    NSLayoutConstraint.activate([
      frequencyButton.topAnchor.constraint(
        equalTo: view.topAnchor, constant: 3),
      frequencyButton.bottomAnchor.constraint(
        equalTo: view.bottomAnchor, constant: -3),
      frequencyButton.leadingAnchor.constraint(
        equalTo: view.leadingAnchor, constant: 3),
      frequencyButton.widthAnchor.constraint(
        equalTo: singleCharacterButton.widthAnchor),
      singleCharacterButton.topAnchor.constraint(
        equalTo: frequencyButton.topAnchor),
      singleCharacterButton.bottomAnchor.constraint(
        equalTo: frequencyButton.bottomAnchor),
      singleCharacterButton.leadingAnchor.constraint(
        equalTo: frequencyButton.trailingAnchor),
      singleCharacterButton.trailingAnchor.constraint(
        equalTo: view.trailingAnchor, constant: -3),
    ])
    return view
  }()

  private lazy var frequencyButton: UIButton = {
    makeSegmentButton(title: "词频", mode: .frequency)
  }()

  private lazy var singleCharacterButton: UIButton = {
    makeSegmentButton(title: "单字", mode: .singleCharacter)
  }()

  private func makeSegmentButton(
    title: String, mode: ExpandedCandidateMode
  ) -> UIButton {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 16)
    button.layer.cornerRadius = (Self.segmentedHeight - 6) / 2
    button.layer.cornerCurve = .continuous
    button.accessibilityLabel = title
    button.addAction(
      UIAction { [weak self] _ in self?.selectExpandedMode(mode) },
      for: .touchUpInside)
    return button
  }

  /// 左拼音栏: 白 panel 整列圆角 16, 音节间发丝线;
  /// 长按 0.45s 锁定该音节 (走九键边栏同一锁定路径),
  /// 锁定项主题色 semibold + 圆点。音节多于一屏时
  /// 纵向滚动, 少时均分整列高 (预览 4 项填满)。
  lazy var pinyinRailView: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = QiziIcons.panelBackground
    view.layer.cornerRadius = 16
    view.layer.cornerCurve = .continuous
    view.clipsToBounds = true
    view.isHidden = true
    view.accessibilityLabel = "拼音栏，长按标记锁定"
    let scrollView = UIScrollView(frame: .zero)
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.showsVerticalScrollIndicator = false
    scrollView.alwaysBounceVertical = false
    scrollView.delaysContentTouches = false
    view.addSubview(scrollView)
    scrollView.addSubview(railStackView)
    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: view.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      railStackView.topAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.topAnchor),
      railStackView.bottomAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      railStackView.leadingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.leadingAnchor),
      railStackView.trailingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.trailingAnchor),
      railStackView.widthAnchor.constraint(
        equalTo: scrollView.frameLayoutGuide.widthAnchor),
    ])
    return view
  }()

  private lazy var railStackView: UIStackView = {
    let stack = UIStackView(frame: .zero)
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .vertical
    stack.distribution = .fill
    stack.alignment = .fill
    return stack
  }()

  /// 展开页删除键: 右下白盘圆角 12, 点按删一码,
  /// 长按连删 (与退格键同动作通道, 反馈/统计一致)。
  lazy var expandedDeleteButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.backgroundColor = QiziIcons.panelBackground
    button.tintColor = QiziIcons.ink
    button.layer.cornerRadius = 12
    button.layer.cornerCurve = .continuous
    // 悬浮在候选气泡之上: 发丝边+轻影定界, 免得与
    // 同为白盘的气泡糊成一片。
    button.layer.borderWidth = 0.5
    button.layer.borderColor = UIColor {
      QiziTheme.hairline(dark: $0.userInterfaceStyle == .dark)
    }.cgColor
    button.layer.shadowColor = UIColor.black.cgColor
    button.layer.shadowOpacity = 0.14
    button.layer.shadowRadius = 6
    button.layer.shadowOffset = CGSize(width: 0, height: 2)
    button.setImage(
      QiziIcons.image(QiziIcons.delete, size: 24), for: .normal)
    button.accessibilityLabel = "删除"
    button.isHidden = true
    button.addTarget(
      self, action: #selector(expandedDeleteTouchDown),
      for: .touchDown)
    button.addTarget(
      self, action: #selector(expandedDeleteTouchEnd),
      for: [.touchUpInside, .touchUpOutside, .touchCancel])
    return button
  }()

  /// 候选区可调约束 (收起/展开两套几何共用一份,
  /// 状态切换只改 constant/激活, 不重建约束)。
  private var candidatesLeadingConstraint: NSLayoutConstraint?
  private var candidatesTopConstraint: NSLayoutConstraint?
  private var candidatesBottomConstraint: NSLayoutConstraint?
  private var candidatesTrailingCollapseConstraint: NSLayoutConstraint?
  private var candidatesTrailingExpandConstraint: NSLayoutConstraint?
  private var controlTopConstraint: NSLayoutConstraint?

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
    refreshSegmentedSelection()
    applyExpandedChrome()
    // 坏候选标记入口: 长按拼音行 (候选栏顶部编码区;
    // 270 改版展开页旗帜钮已撤, 长按入口保留)。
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
        self?.applyExpandedChrome()
      }
      .store(in: &cancellables)
    keyboardContext.$candidatesViewState
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.applyExpandedChrome()
      }
      .store(in: &cancellables)
    // 展开左栏音节随组字/候选刷新 (锁定后推进到下一段,
    // 顶部拼音锁定段由工具栏 sink 同步加深)。
    rimeContext.$suggestions
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.refreshPinyinRailIfExpanded()
      }
      .store(in: &cancellables)
    // 275 左栏空白: 音节表还随输入码/preedit 变,
    // 只听 suggestions 时, 输入变了但候选没重发
    // (或展开瞬间候选已定格) 左栏停在旧/空表。
    // 输入码与键盘类型变化都补刷 (签名守卫防重建)。
    rimeContext.userInputKeyPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.refreshPinyinRailIfExpanded()
      }
      .store(in: &cancellables)
    keyboardContext.keyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.applyExpandedChrome()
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
      addSubview(pinyinRailView)
      addSubview(segmentedView)
      addSubview(expandedDeleteButton)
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
    let embedded = keyboardContext.enableEmbeddedInputMode
    let candidatesTopAnchor = embedded
      ? topAnchor : phoneticLabel.bottomAnchor

    if !embedded {
      NSLayoutConstraint.activate([
        phoneticLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: phoneticLeadingInset),
        // 右侧留热区+内缩给展开圆钮, 拼音不钻到图标下。
        phoneticLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(Self.controlHitWidth + Self.controlTrailingInset)),
        phoneticLabel.topAnchor.constraint(equalTo: topAnchor, constant: phoneticTopInset),
        phoneticLabel.heightAnchor.constraint(equalToConstant: codingAreaHeight),
      ])
    }

    guard keyboardContext.swipePaging else {
      NSLayoutConstraint.activate([
        candidatesView.topAnchor.constraint(equalTo: candidatesTopAnchor),
        candidatesView.bottomAnchor.constraint(equalTo: bottomAnchor),
        candidatesView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: candidatesLeadingInset),
        candidatesView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -buttonInsets.right)
      ])
      return
    }

    // 收起几何为初值; 展开几何由 applyExpandedChrome
    // 改 constant/切换 trailing 约束 (左栏 64+间隙 8、
    // 顶行 38、底 4、右缘 10, 删除键悬浮)。
    let leading = candidatesView.leadingAnchor.constraint(
      equalTo: leadingAnchor, constant: candidatesLeadingInset)
    let top = candidatesView.topAnchor.constraint(
      equalTo: candidatesTopAnchor)
    let bottom = candidatesView.bottomAnchor.constraint(
      equalTo: bottomAnchor)
    let trailingCollapse = candidatesView.trailingAnchor.constraint(
      equalTo: controlStateView.leadingAnchor)
    let trailingExpand = candidatesView.trailingAnchor.constraint(
      equalTo: trailingAnchor, constant: -10)
    candidatesLeadingConstraint = leading
    candidatesTopConstraint = top
    candidatesBottomConstraint = bottom
    candidatesTrailingCollapseConstraint = trailingCollapse
    candidatesTrailingExpandConstraint = trailingExpand

    let controlTop = controlStateView.topAnchor.constraint(
      equalTo: candidatesTopAnchor)
    controlTopConstraint = controlTop
    NSLayoutConstraint.activate([
      leading, top, bottom, trailingCollapse, controlTop,

      controlStateView.widthAnchor.constraint(equalToConstant: Self.controlHitWidth),
      controlStateView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.controlTrailingInset),
      controlStateView.heightAnchor.constraint(equalToConstant: controlStateHeight),

      // 分段胶囊 208x34 居中于展开顶行 (拼音行下 40 内)。
      segmentedView.widthAnchor.constraint(
        equalToConstant: Self.segmentedWidth),
      segmentedView.heightAnchor.constraint(
        equalToConstant: Self.segmentedHeight),
      segmentedView.centerXAnchor.constraint(equalTo: centerXAnchor),
      segmentedView.topAnchor.constraint(
        equalTo: candidatesTopAnchor,
        constant: (Self.expandedTopRowHeight - Self.segmentedHeight) / 2),

      // 左拼音栏 64: 与候选区同高 (顶行下至底边上 4)。
      pinyinRailView.leadingAnchor.constraint(
        equalTo: leadingAnchor, constant: candidatesLeadingInset),
      pinyinRailView.widthAnchor.constraint(
        equalToConstant: Self.railWidth),
      pinyinRailView.topAnchor.constraint(
        equalTo: candidatesView.topAnchor),
      pinyinRailView.bottomAnchor.constraint(
        equalTo: candidatesView.bottomAnchor),

      // 删除键右下 62x40, 底/右 inset 6/10。
      expandedDeleteButton.widthAnchor.constraint(
        equalToConstant: Self.deleteKeySize.width),
      expandedDeleteButton.heightAnchor.constraint(
        equalToConstant: Self.deleteKeySize.height),
      expandedDeleteButton.trailingAnchor.constraint(
        equalTo: trailingAnchor, constant: -10),
      expandedDeleteButton.bottomAnchor.constraint(
        equalTo: bottomAnchor, constant: -6),
    ])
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

  // MARK: - 展开页 chrome (270 改版)

  /// 展开/收起几何与 chrome 显隐: 展开 = 拼音行 +
  /// 分段顶行 38 + 左栏 64/候选流 + 右下悬浮删除键;
  /// 收起恢复候选横滑条原几何。联想/纠错态不展开,
  /// chrome 全藏。左栏只在中文九键出现 (音节锁定是
  /// 九键边栏语义), 26 键展开候选区占满左栏位。
  private func applyExpandedChrome() {
    guard keyboardContext.swipePaging else { return }
    // 275: 展开点选后中间 terminal 波次 defer
    // 收起期间 chrome 保持展开形态, 不许分段/
    // 左栏/删除键先藏、几何先缩 (视觉回键盘)。
    let deferring = candidatesArea.isDeferringExpandedCollapse
    let expanded = !keyboardContext.candidatesViewState.isCollapse()
      && (rimeContext.externalSuggestionsKind == .none || deferring)
    // 先刷音节表再定左栏显隐: 展开瞬间以当前
    // 组字为准, 不拿上一串的 railHasSyllables
    // 决定这一串的几何。defer 期间冻结不刷。
    if expanded, !deferring {
      refreshPinyinRailIfExpanded(force: true)
    }
    let showRail = expanded
      && keyboardContext.keyboardType.isChineseNineGrid
      && railHasSyllables
    segmentedView.isHidden = !expanded
    if expanded, !deferring {
      // 278 P0: 模式单一事实源在 rimeContext,
      // chrome 落定时仍转发一次让网格同模式
      // 重刷对齐 cell (277 语义保留)。
      candidatesArea.setExpandedMode(expandedMode)
    }
    pinyinRailView.isHidden = !showRail
    expandedDeleteButton.isHidden = !expanded
    let collapseLeading = max(layoutConfig.buttonInsets.left, 10)
    candidatesLeadingConstraint?.constant = showRail
      ? collapseLeading + Self.railWidth + 8 : collapseLeading
    candidatesTopConstraint?.constant = expanded
      ? Self.expandedTopRowHeight : 0
    // 274: 候选区直达底边上 4pt, 删除键悬浮其上,
    // 不再整行让位。
    candidatesBottomConstraint?.constant = expanded ? -4 : 0
    // 收起圆钮与分段胶囊同行居中 (顶行 38, 钮高 36)。
    controlTopConstraint?.constant = expanded ? 1 : 0
    // 276: 先关旧的再开新的, 与 KeyboardRootView
    // 展开/收起同口径。旧序收起时先激活 collapse
    // trailing 再关 expand, 两条 trailing 约束同活
    // 一瞬过约束, AutoLayout 随机断一条并刷日志。
    if expanded {
      candidatesTrailingCollapseConstraint?.isActive = false
      candidatesTrailingExpandConstraint?.isActive = true
    } else {
      candidatesTrailingExpandConstraint?.isActive = false
      candidatesTrailingCollapseConstraint?.isActive = true
    }
    if !expanded {
      expandedDeleteTouchEnd()
    }
  }

  /// 左栏显隐/候选区左缘同步 (275): 音节表由空
  /// 变有/由有变空时, 不等下一次展开才改几何——
  /// 空栏立刻隐藏回收 64+8, 音节回来立刻占回。
  /// defer 收起期间冻结, 防中间波次闪烁移位。
  private func updateRailVisibility() {
    guard keyboardContext.swipePaging,
          !candidatesArea.isDeferringExpandedCollapse
    else { return }
    let expanded = !keyboardContext.candidatesViewState.isCollapse()
      && rimeContext.externalSuggestionsKind == .none
    let showRail = expanded
      && keyboardContext.keyboardType.isChineseNineGrid
      && railHasSyllables
    pinyinRailView.isHidden = !showRail
    let collapseLeading = max(layoutConfig.buttonInsets.left, 10)
    candidatesLeadingConstraint?.constant = showRail
      ? collapseLeading + Self.railWidth + 8 : collapseLeading
  }

  private func selectExpandedMode(_ mode: ExpandedCandidateMode) {
    // 278 P0: 写单一事实源后每次点选都转发,
    // 网格侧同模式重刷对齐 (277 语义保留,
    // 不以任何副本 guard 吞点选)。
    expandedMode = mode
    refreshSegmentedSelection()
    candidatesArea.setExpandedMode(mode)
  }

  private func refreshSegmentedSelection() {
    for (button, mode) in [
      (frequencyButton, ExpandedCandidateMode.frequency),
      (singleCharacterButton, .singleCharacter),
    ] {
      let selected = expandedMode == mode
      button.backgroundColor = selected
        ? QiziIcons.panelBackground : .clear
      button.setTitleColor(QiziIcons.ink, for: .normal)
      button.titleLabel?.font = .systemFont(
        ofSize: 16, weight: selected ? .semibold : .regular)
      button.layer.shadowColor = UIColor.black.cgColor
      button.layer.shadowOpacity = selected ? 0.12 : 0
      button.layer.shadowRadius = 3
      button.layer.shadowOffset = CGSize(width: 0, height: 1)
      button.accessibilityTraits = selected
        ? [.button, .selected] : .button
    }
  }

  /// 左栏每个音节的锁定态（按段序号判定，杜绝重复音节跨段误亮，P2-3）。
  static func railItemLockStates(
    syllables: [String],
    lockState: RimeContext.T9SegmentLockState
  ) -> [Bool] {
    syllables.map { lockState.isRailSyllableLocked($0) }
  }

  /// 左栏刷新签名: 同时编码待选音节、当前段序号与按段序号对齐的锁定态。
  static func railSignature(
    syllables: [String],
    lockState: RimeContext.T9SegmentLockState
  ) -> [String] {
    let activeSegmentTag = lockState.activeRailSegmentIndex.map(String.init) ?? "-"
    let activeLocked = lockState.activeRailSegmentIndex
      .flatMap { lockState.lockedBySegmentIndex[$0] } ?? ""
    let lockedEntries = lockState.lockedBySegmentIndex
      .sorted { $0.key < $1.key }
      .map { "\($0.key):\($0.value)" }
    return syllables + ["|", activeSegmentTag, activeLocked, "|"] + lockedEntries
  }

  /// 左栏音节刷新: 与九键边栏同一数据源
  /// (getPinyinCandidates, 长度降序+字母序), 列表或
  /// 锁定态没变不重建按钮 (候选每波发布都触发本
  /// sink, 重建会打断长按)。
  private func refreshPinyinRailIfExpanded(force: Bool = false) {
    guard keyboardContext.swipePaging,
          !keyboardContext.candidatesViewState.isCollapse(),
          keyboardContext.keyboardType.isChineseNineGrid,
          // 275: defer 收起中间波次音节表短暂为空,
          // 冻结左栏不重建, 组字恢复后由
          // suggestions/输入码 sink 补刷到新段。
          !candidatesArea.isDeferringExpandedCollapse
    else { return }
    let syllables = rimeContext.getPinyinCandidates()
    let lockState = rimeContext.t9SegmentLockState
    let lockedStates = Self.railItemLockStates(
      syllables: syllables, lockState: lockState)
    let signature = Self.railSignature(
      syllables: syllables, lockState: lockState)
    railHasSyllables = !syllables.isEmpty
    if !force, signature == railSyllables {
      updateRailVisibility()
      return
    }
    railSyllables = signature
    railStackView.arrangedSubviews.forEach {
      railStackView.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    for (index, syllable) in syllables.enumerated() {
      let railButton = makeRailButton(
        syllable: syllable,
        locked: lockedStates[index],
        showHairline: index < syllables.count - 1)
      railStackView.addArrangedSubview(railButton)
      // 276 展开闪退根因: 275 在 makeRailButton 里
      // 容器尚未入层级就激活参照 pinyinRailView 的
      // 高度约束, 两视图无共同祖先, NSLayoutConstraint
      // 激活即抛 NSException (275 真机日志栈
      // makeRailButton -> refreshPinyinRailIfExpanded
      // -> applyExpandedChrome, SIGABRT)。恒 4 栏高
      // 约束必须等 addArrangedSubview 入层级后激活;
      // makeRailButton 内部只激活容器子树内部约束。
      railButton.heightAnchor.constraint(
        equalTo: pinyinRailView.heightAnchor,
        multiplier: 0.25).isActive = true
    }
    // 275: 空表隐藏整栏回收宽度, 有表占回左栏位。
    updateRailVisibility()
  }

  private func makeRailButton(
    syllable: String, locked: Bool, showHairline: Bool
  ) -> UIView {
    let container = UIView(frame: .zero)
    container.translatesAutoresizingMaskIntoConstraints = false
    // 275 恒 4 栏高 (栏高/4) 约束不在这里激活:
    // container 此刻是孤儿视图, 参照 pinyinRailView
    // 无共同祖先, 激活必抛异常 (276 展开闪退)。
    // 调用方 addArrangedSubview 后再激活, 见
    // refreshPinyinRailIfExpanded。
    let label = UILabel(frame: .zero)
    label.translatesAutoresizingMaskIntoConstraints = false
    label.text = syllable
    label.textAlignment = .center
    label.font = .systemFont(
      ofSize: 19, weight: locked ? .semibold : .regular)
    label.textColor = locked
      ? UIColor {
          QiziTheme.themeColor(dark: $0.userInterfaceStyle == .dark)
        }
      : QiziIcons.ink
    container.addSubview(label)
    let dot = UIView(frame: .zero)
    dot.translatesAutoresizingMaskIntoConstraints = false
    dot.backgroundColor = UIColor {
      QiziTheme.themeColor(dark: $0.userInterfaceStyle == .dark)
    }
    dot.layer.cornerRadius = 3.5
    dot.isHidden = !locked
    container.addSubview(dot)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(
        equalTo: container.centerXAnchor, constant: locked ? -6 : 0),
      label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
      dot.widthAnchor.constraint(equalToConstant: 7),
      dot.heightAnchor.constraint(equalToConstant: 7),
      dot.leadingAnchor.constraint(
        equalTo: label.trailingAnchor, constant: 5),
      dot.centerYAnchor.constraint(equalTo: container.centerYAnchor),
    ])
    if showHairline {
      let hairline = UIView(frame: .zero)
      hairline.translatesAutoresizingMaskIntoConstraints = false
      hairline.backgroundColor = UIColor {
        QiziTheme.hairline(dark: $0.userInterfaceStyle == .dark)
      }
      container.addSubview(hairline)
      NSLayoutConstraint.activate([
        hairline.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        hairline.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        hairline.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        hairline.heightAnchor.constraint(equalToConstant: 1),
      ])
    }
    container.accessibilityLabel = locked
      ? "\(syllable)，已锁定" : syllable
    container.accessibilityHint = "长按锁定这个拼音"
    container.accessibilityTraits = .button
    let longPress = UILongPressGestureRecognizer(
      target: self, action: #selector(railSyllableLongPressed(_:)))
    longPress.minimumPressDuration = 0.45
    container.addGestureRecognizer(longPress)
    // 275: 点按即锁定 (274 只有长按, 用户点不了);
    // 长按保留同义。scrollView 需 cancelsTouches=false
    // 才不吞点按, 见 pinyinRailView。
    let tap = UITapGestureRecognizer(
      target: self, action: #selector(railSyllableTapped(_:)))
    container.addGestureRecognizer(tap)
    // 音节存 accessibilityIdentifier, 长按时取回。
    container.accessibilityIdentifier = syllable
    return container
  }

  /// 长按左栏音节 = 锁定: 与九键边栏点选同一路径
  /// (sidebarTapTarget 定位第一个未锁定段 +
  /// tryHandleReplaceRemainingInputTexts 锁 span),
  /// 锁定后左栏推进下一段、顶部拼音锁定段加深
  /// (工具栏 sink 读 t9LockedSyllables)。列表过期
  /// 时拒绝并刷新左栏, 不乱锁错段。
  @objc private func railSyllableTapped(
    _ gesture: UITapGestureRecognizer
  ) {
    guard let syllable = gesture.view?.accessibilityIdentifier
    else { return }
    lockRailSyllable(syllable)
  }

  @objc private func railSyllableLongPressed(
    _ gesture: UILongPressGestureRecognizer
  ) {
    guard gesture.state == .began,
          let syllable = gesture.view?.accessibilityIdentifier
    else { return }
    lockRailSyllable(syllable)
  }

  private func lockRailSyllable(_ syllable: String) {
    let (_, remainingKeys) = rimeContext.sidebarRemainder()
    let segments = RimeContext.displaySegments(
      preedit: rimeContext.rimeContext?.composition.preedit ?? "",
      candidates: rimeContext.suggestions).segments
    guard let target = RimeContext.sidebarTapTarget(
      symbol: syllable, remainingKeys: remainingKeys,
      segments: segments)
    else {
      refreshPinyinRailIfExpanded(force: true)
      return
    }
    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    if !rimeContext.tryHandleReplaceRemainingInputTexts(
      syllable, startPos: target.startPos, count: target.count) {
      refreshPinyinRailIfExpanded(force: true)
    }
  }

  // MARK: - 展开页删除键

  @objc private func expandedDeleteTouchDown() {
    expandedDeleteButton.backgroundColor = UIColor {
      QiziTheme.selectedTintBackground(
        dark: $0.userInterfaceStyle == .dark)
    }
    actionHandler.handle(.press, on: .backspace)
    scheduleDeleteRepeat(delay: 0.45)
  }

  private func scheduleDeleteRepeat(delay: TimeInterval) {
    deleteRepeatWorkItem?.cancel()
    let workItem = DispatchWorkItem { [weak self] in
      guard let self = self,
            !self.expandedDeleteButton.isHidden else { return }
      self.actionHandler.handle(.press, on: .backspace)
      self.scheduleDeleteRepeat(delay: 0.08)
    }
    deleteRepeatWorkItem = workItem
    DispatchQueue.main.asyncAfter(
      deadline: .now() + delay, execute: workItem)
  }

  @objc private func expandedDeleteTouchEnd() {
    deleteRepeatWorkItem?.cancel()
    deleteRepeatWorkItem = nil
    expandedDeleteButton.backgroundColor = QiziIcons.panelBackground
  }

  // MARK: - 坏候选标记 (长按拼音行, 旗帜钮已撤)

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
