//
//  CandidateWordsCollectionView.swift
//
//
//  Created by morse on 2023/8/19.
//

import Combine
import HamsterKit
import OSLog
import QuartzCore
import UIKit

/// 展开页候选排法 (270 改版顶部分段): 词频 = 冻结表
/// 原序; 单字 = 冻结表中单字候选 (保原相对序, 滚动
/// 续抓深页单字同样尾部追加)。两页共用同一冻结表,
/// 切页不重抓、不重排。
public enum ExpandedCandidateMode {
  case frequency
  case singleCharacter
}

/**
 候选文字集合视图
 */
public class CandidateWordsCollectionView: UICollectionView {
  var style: CandidateBarStyle

  /// RIME 上下文
  let rimeContext: RimeContext

  let keyboardContext: KeyboardContext

  let actionHandler: KeyboardActionHandler

  /// 水平滚动方向布局
  let horizontalLayout: UICollectionViewLayout

  /// 垂直滚动方向布局
  let verticalLayout: UICollectionViewLayout

  /// Combine
  var subscriptions = Set<AnyCancellable>()

  /// 候选栏状态
  var candidatesViewState: CandidateBarView.State

  /// 当前用户输入，用来判断滚动候选栏是否滚动到首个首选字
  var currentUserInputKey: String = ""

  /// 工具栏候选显示开关的缓存: cellForItemAt/sizeForItemAt
  /// 每键对全部候选逐个问, 不再每次都走 hamsterConfiguration
  /// 配置链; 每轮 reload 前刷新一次 (配置中途重载也能跟上)。
  private var cachedShowIndex: Bool?
  private var cachedShowComment: Bool?

  /// 展开快照冻结 (2026-12-24): 打开展开时定格当前
  /// 候选表, 续抓/影子回来只在下方追加新项, 已显示
  /// 与上方行永不重排/消失——下滑找词时列表在变是
  /// 旧病。输入变化 (新组字) 才重置快照。收起态不用。
  private var expandedSnapshot: [CandidateSuggestion] = [] {
    didSet { recomputeSingleCharacterCandidates() }
  }
  private var expandedSnapshotInput: String = ""
  /// 280 补修 P0-3: 快照定格当刻的候选发布
  /// 版本, 点选时传给 selectDisplayedCandidate
  /// 与当前发布版本比对 (同串重打时 preedit
  /// 字符串区分不了新旧意图, 版本可以)。
  private var expandedSnapshotPublication:
    RimeContext.CandidatePublicationVersion?
  private var expandedSnapshotQiziRevision: UInt64 = 0

  /// 单字页显示表 (275): 快照每次定格/追加时重算
  /// 一次, 数据源回调只读。旧实现每次
  /// fullExpandedCandidates() 现过滤 title.count==1:
  /// title 与 text 不一致的候选 (显示单字、上屏
  /// 多字) 能漏进单字页, 且生僻字按冻结表原序混
  /// 在常用字前。现口径见 recompute 函数。
  private var singleCharacterCandidates: [CandidateSuggestion] = []

  /// 纯读: 展开态只认快照, 不在数据源回调里偷偷
  /// 追加 (旧实现 numberOfItems/cellForItem 调用中途
  /// 改表, 布局轮次内 count 变化 = 底部行刷新跳动)。
  /// 快照只在 changeLayout 打开时定格、applyReload
  /// 输入变化时重置、续抓到达时 insertItems 纯追加。
  /// 当前展开排法 (分段控件驱动, 收起态不用)。
  /// 278 P0: 展开排法单一事实源在
  /// rimeContext.expandedModeRaw, 本视图只读
  /// 派生, 不再存副本与分段控件脱同步。
  var expandedMode: ExpandedCandidateMode {
    rimeContext.expandedModeRaw == 1
      ? .singleCharacter : .frequency
  }

  /// 显示懒载: 首屏 36 个, 滚动近底每批 +18; 冻结
  /// 表本身照旧定格 (补满/短词/确定性不变)。274:
  /// 旧首屏 16 在 44 高气泡下一行 4 个正好 4 行、
  /// 下方整片空白且不满屏自动续载没触发 (273
  /// ha'ha 截图), 气泡收窄后一行 6~8 个, 16 只够
  /// 2~3 行。36 保证首屏至少 5 行量级, 不足视口
  /// 再由视口补满循环放行/深抓 (见
  /// fillExpandedViewportIfNeeded), 首屏永不留
  /// 大空白。已载量按 composition+排法记住, 同串
  /// 收起重开恢复原样, 输入变化才重置回首屏 36。
  private var expandedVisibleLimit: [ExpandedCandidateMode: Int] = [:]
  private var expandedLimitInput: String = ""
  static let expandedFirstScreenCount = 36
  static let expandedBatchCount = 18

  /// 视口补满深抓轮次 (按 composition+排法封顶,
  /// 防引擎耗尽/单字真没有时 nextPage 空转; 输入
  /// 变化重置)。每轮 nextPage +24, 4 轮足够单字
  /// 页从冻结表 24 深挖到单字成行。
  private var expandedFillAttempts: [ExpandedCandidateMode: Int] = [:]
  private var isViewportFillScheduled = false
  private var lastExpandedBoundsHeight: CGFloat = 0

  /// 展开点选不回键盘 (275): 分段点选后组字还剩
  /// 一段时, 中间波次会短暂出现 userInputKey 空 /
  /// 外部联想 / suggestions 空 (先上屏一段、再把
  /// 剩余码重新喂引擎), 旧 applyReload 见 terminal
  /// 态立刻收起, 剩余组字回来时已经回到键盘。
  /// 修: 展开态点选后 terminal 态先 defer——点选
  /// 后 0.45s 宽限内、或引擎流水线还有积压时
  /// (封顶 2s) 冻结展开网格不收起, 每 0.12s
  /// 复查; 组字恢复 (非 terminal) 立刻取消 defer
  /// 继续展开渲染, 真结束 (联想/清空且积压排空)
  /// 才收起。非点选触发的 terminal (删除删空/
  /// 手动收起) 不 defer, 照旧即时收起。
  private var expandedSelectionTapTime: Date?
  private var expandedCollapseWorkItem: DispatchWorkItem?

  /// 当前是否 terminal 态 (展开无意义的中间/终局)。
  private var isExpandedTerminalState: Bool {
    rimeContext.externalSuggestionsKind != .none
      || rimeContext.userInputKey.isEmpty
      || rimeContext.suggestions.isEmpty
  }

  /// 是否正 defer 收起 (CandidateBarView chrome
  /// 同步读: defer 期间分段/左栏/删除键不许先
  /// 藏, 否则视觉上已经回键盘)。组字一恢复
  /// terminal 消失, 本值同步变 false, 不等
  /// applyReload 的异步波次。
  var isDeferringExpandedCollapse: Bool {
    expandedCollapseWorkItem != nil
      && !candidatesViewState.isCollapse()
      && isExpandedTerminalState
  }

  private var shouldDeferExpandedCollapse: Bool {
    guard let tapTime = expandedSelectionTapTime else {
      return false
    }
    let elapsed = Date().timeIntervalSince(tapTime)
    if elapsed < 0.45 { return true }
    return elapsed < 2.0 && rimeContext.enginePipeline.hasPendingWork
  }

  private func scheduleExpandedCollapseCheck() {
    expandedCollapseWorkItem?.cancel()
    let workItem = DispatchWorkItem { [weak self] in
      guard let self = self,
            !self.candidatesViewState.isCollapse() else { return }
      if !self.isExpandedTerminalState {
        self.cancelExpandedCollapseDefer()
        self.scheduleReload()
        return
      }
      if self.shouldDeferExpandedCollapse {
        self.scheduleExpandedCollapseCheck()
        return
      }
      self.collapseExpandedToKeyboard()
      self.reloadData()
    }
    expandedCollapseWorkItem = workItem
    DispatchQueue.main.asyncAfter(
      deadline: .now() + 0.12, execute: workItem)
  }

  /// 只取消复查不清除点选时刻: 中间波次顺序不
  /// 定, 先来一波非 terminal 再来 terminal 时
  /// 仍须 defer。点选时刻只在真收起/换布局时清。
  private func cancelExpandedCollapseDefer() {
    expandedCollapseWorkItem?.cancel()
    expandedCollapseWorkItem = nil
  }

  /// 展开收起唯一入口 (applyReload terminal/空表
  /// 与 defer 复查共用, 状态三处同步不许各写)。
  private func collapseExpandedToKeyboard() {
    cancelExpandedCollapseDefer()
    expandedSelectionTapTime = nil
    candidatesViewState = .collapse
    keyboardContext.candidatesViewState = .collapse
    changeLayout(.collapse)
  }

  private func visibleLimit() -> Int {
    expandedVisibleLimit[expandedMode]
      ?? Self.expandedFirstScreenCount
  }

  /// 单字页重算 (275): 只留真单字——text 与 title
  /// 必须同时单字 (老乡类多字词 title 再怎么伪装
  /// 也进不来), emoji 不是单字一并排除; 同字多读
  /// 只留冻结表中最靠前一条 (点选上屏同字, 重复
  /// 气泡无意义)。生僻沉底: GB2312 一级常用在
  /// 前、二级次之、集外再后、非汉字单字 (字母/
  /// 符号) 最后, 档内保冻结表原相对序 (稳定
  /// 分区, 不动词频页/主条排序)。首选/常用语
  /// 豁免沉底; 表内无首选时首项补首选高亮 (首选
  /// 是多字词被过滤后单字页不能没有主题气泡)。
  private func recomputeSingleCharacterCandidates() {
    var seen = Set<String>()
    var singles: [CandidateSuggestion] = []
    for candidate in expandedSnapshot
    where candidate.text.count == 1
      && candidate.title.count == 1
      && candidate.subtitle != "Emoji"
      // 277: 单字页只出汉字单字, 字母/数字/符号单字
      // 是准入尾不是单字候选, 不进单字页。
      && candidate.text.unicodeScalars.allSatisfy({
        (0x3400...0x9FFF).contains($0.value)
          || $0.value >= 0x20000
      }) {
      guard seen.insert(candidate.text).inserted else { continue }
      singles.append(candidate)
    }
    if rimeContext.isQiziT9Active {
      if !singles.isEmpty, !singles.contains(where: { $0.isAutocomplete }) {
        singles[0].isAutocomplete = true
      }
      singleCharacterCandidates = singles
      return
    }
    func rank(_ candidate: CandidateSuggestion) -> Int {
      if candidate.isAutocomplete || candidate.index == -1 {
        return 0
      }
      guard let character = candidate.text.first else { return 3 }
      switch RimeContext.gb2312Level(character) {
      case 1: return 0
      case 2: return 1
      case 0: return 2
      default: return 3
      }
    }
    var partitioned = [0, 1, 2, 3].flatMap { group in
      singles.filter { rank($0) == group }
    }
    if !partitioned.isEmpty,
       !partitioned.contains(where: { $0.isAutocomplete }) {
      partitioned[0].isAutocomplete = true
    }
    singleCharacterCandidates = partitioned
  }

  /// 冻结表按当前排法过滤后的全表 (未截断)。
  private func fullExpandedCandidates() -> [CandidateSuggestion] {
    switch expandedMode {
    case .frequency:
      return expandedSnapshot
    case .singleCharacter:
      // 277 单字页硬过滤 (显示层最后一道): 缓存表
      // 重算漏了哪条路径, 显示时再滤一次——text 与
      // title 必须同时单字汉字, 两字词 (舒服/束缚)
      // 在任何快照/追加/恢复路径下都进不了单字页。
      return singleCharacterCandidates.filter {
        $0.text.count == 1 && $0.title.count == 1
          && $0.subtitle != "Emoji"
          && $0.text.unicodeScalars.allSatisfy {
            (0x3400...0x9FFF).contains($0.value)
              || $0.value >= 0x20000
          }
      }
    }
  }

  private func displayedCandidates() -> [CandidateSuggestion] {
    guard !candidatesViewState.isCollapse() else {
      return rimeContext.suggestions
    }
    return Array(fullExpandedCandidates().prefix(visibleLimit()))
  }

  /// 分段切换: 只换显示过滤, 回到顶部, 已载量各记各的
  /// (切回词频仍是离开时的已载量)。展开态外调用只记
  /// 状态, 下次展开生效。
  func setExpandedMode(_ mode: ExpandedCandidateMode) {
    // 278 P0: 写单一事实源 rimeContext
    // .expandedModeRaw; 同模式也重刷 (277
    // 语义保留: 调用方已先写事实源时此处
    // modeChanged=false, 只 reload 对齐 cell,
    // 不动已载量; 真切换才回顶+视口补满)。
    let modeChanged = expandedMode != mode
    rimeContext.expandedModeRaw =
      mode == .singleCharacter ? 1 : 0
    guard !candidatesViewState.isCollapse() else { return }
    if !modeChanged {
      reloadData()
      layoutIfNeeded()
      return
    }
    // 274 闪退修复 (273 切词频->单字 abort, 栈在
    // applyReload performBatchUpdates invalid number
    // of items): reloadData 只标记待重载, 内部 item
    // 计数要到下一轮布局才更新; 切页后补满波次在
    // 布局前到达, applyReload 按单字显示数算
    // insert 区间, 内部计数却还是词频的 16, 校验
    // 必崩。修: 切页 reload 后立刻 layoutIfNeeded
    // 同步落计数, 回顶用 contentOffset 不用
    // scrollToItem (后者同样读旧计数有越界风险);
    // insert 侧再加计数守卫兜底 (见
    // insertExpandedItems), 两道一起封死同类。
    reloadData()
    layoutIfNeeded()
    contentOffset = .zero
    // 单字页可能整页空白: 冻结表前 24 全是两字词
    // 时过滤结果为 0 (273 ha'ha), 必须深抓补单字,
    // 不能只过滤现表干等。视口补满统一处理。
    scheduleExpandedViewportFill()
  }

  /// 展开尾部追加唯一入口: insert 前先核内部计数
  /// 与数据源旧显示数一致, 不一致说明有 reloadData
  /// 还没落布局 (切页/换布局/样式刷新), 此时整表
  /// reload+layout 同步计数, 绝不带旧计数进
  /// performBatchUpdates (273 invalid number of
  /// items 闪退同类全封)。
  private func insertExpandedItems(
    from oldCount: Int, to newCount: Int
  ) {
    guard newCount > oldCount else { return }
    guard numberOfItems(inSection: 0) == oldCount else {
      reloadData()
      layoutIfNeeded()
      return
    }
    let offset = contentOffset
    performBatchUpdates {
      insertItems(at: (oldCount..<newCount).map {
        IndexPath(item: $0, section: 0)
      })
    }
    if contentOffset != offset {
      setContentOffset(offset, animated: false)
    }
  }

  /// 视口补满调度 (合并多次触发, 下一轮 runloop
  /// 执行, 等本轮 reload/布局落定再量几何)。
  private func scheduleExpandedViewportFill() {
    guard !candidatesViewState.isCollapse(),
          !isViewportFillScheduled else { return }
    isViewportFillScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.isViewportFillScheduled = false
      self.fillExpandedViewportIfNeeded()
    }
  }

  /// 展开首屏不满视口 (内容高不含底内缩 <= 视口
  /// 高, 没有下一行露头) 时补满: 显示未追上冻结
  /// 表先放行一批; 已追上仍不满 (含单字页过滤
  /// 为 0/太少) 就 nextPage 深抓, 回来经
  /// applyReload 追加后再次调度本检查, 直到填满
  /// 或轮次封顶/引擎耗尽。补满在飞时不重复抓,
  /// 排空波次的 applyReload 会重新调度。已填满
  /// (含同串重开恢复的冻结表) 零动作, 不破坏
  /// 重开原样。
  private func fillExpandedViewportIfNeeded() {
    guard !candidatesViewState.isCollapse(),
          bounds.height > 0, bounds.width > 0,
          rimeContext.externalSuggestionsKind == .none,
          !rimeContext.userInputKey.isEmpty,
          !rimeContext.suggestions.isEmpty
    else { return }
    // 量几何前先落布局: contentSize/bounds 可能是
    // 换高/切页前的旧值 (273 不满屏续载没触发的
    // 一半原因就是 willDisplay 时几何还没定)。
    layoutIfNeeded()
    let contentHeight = contentSize.height
      - ExpandedCandidateBubble.sectionInsets.bottom
    guard contentHeight <= bounds.height + 1 else { return }
    let fullCount = fullExpandedCandidates().count
    if displayedCandidates().count < fullCount {
      growExpandedDisplayIfNeeded()
      scheduleExpandedViewportFill()
      return
    }
    guard !rimeContext.expandedFillInFlight else { return }
    let attempts = expandedFillAttempts[expandedMode] ?? 0
    guard attempts < 4 else { return }
    expandedFillAttempts[expandedMode] = attempts + 1
    rimeContext.nextPage()
  }

  /// 展开几何变化 (键盘高/顶行约束落定) 后补查
  /// 视口: willDisplay 可能在最终 bounds 前触发,
  /// 只靠它会漏补 (273 只有 4 行+空白)。
  override public func layoutSubviews() {
    super.layoutSubviews()
    if !candidatesViewState.isCollapse(),
       abs(bounds.height - lastExpandedBoundsHeight) > 0.5 {
      lastExpandedBoundsHeight = bounds.height
      scheduleExpandedViewportFill()
    }
  }

  /// 近底续载一批显示: 只 insertItems 尾部追加, 已显
  /// 行与 offset 不动; 显示已追上冻结表时改走深页
  /// nextPage (续抓回来经 applyReload 追加路径进表,
  /// 显示上限同步放行同批)。
  private func growExpandedDisplayIfNeeded() {
    guard !candidatesViewState.isCollapse() else { return }
    let fullCount = fullExpandedCandidates().count
    let shown = min(visibleLimit(), fullCount)
    if shown < fullCount {
      let newLimit = visibleLimit() + Self.expandedBatchCount
      expandedVisibleLimit[expandedMode] = newLimit
      let newShown = min(newLimit, fullCount)
      guard newShown > shown else { return }
      insertExpandedItems(from: shown, to: newShown)
    } else if fullCount > 0 {
      rimeContext.nextPage()
    }
  }

  /// 显示项 -> suggestions 下标 (快照项可能已不在
  /// suggestions 同位, 按文字映射, 点选验证门再兜底)。
  private func suggestionIndex(forDisplayed item: Int) -> Int? {
    let displayed = displayedCandidates()
    guard item < displayed.count else { return nil }
    let candidate = displayed[item]
    // 280 P0-3 身份恢复不许只靠 text: 同文异读/
    // 异源 (影子 -4 与引擎同文) 只靠文字会恢复到
    // 错误候选。id 优先, 次选 text+index+subtitle
    // (读音) 三者全等; 都不中返回 nil, didSelect
    // 走 selectDisplayedCandidate 带 displayedInput
    // 校验的直上屏/丢弃路径。
    return rimeContext.suggestions.firstIndex {
      $0.id == candidate.id
    } ?? rimeContext.suggestions.firstIndex {
      $0.text == candidate.text && $0.index == candidate.index
        && $0.subtitle == candidate.subtitle
    }
  }

  /// 263 候选稳定: 收起态同输入、可见前排签名未变
  /// (预取/续抓只往深处追加) 时跳过整条 reloadData+
  /// layoutIfNeeded, 主条不被 220ms 预取波惊动。
  private var lastCollapseSignature: [String] = []

  private func refreshCachedToolbarFlags() {
    let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar
    cachedShowIndex = toolbarConfig?.displayIndexOfCandidateWord
    cachedShowComment = toolbarConfig?.displayCommentOfCandidateWord
  }

  init(
    style: CandidateBarStyle,
    keyboardContext: KeyboardContext,
    actionHandler: KeyboardActionHandler,
    rimeContext: RimeContext
  ) {
    self.style = style
    self.keyboardContext = keyboardContext
    self.actionHandler = actionHandler
    self.rimeContext = rimeContext
    self.candidatesViewState = keyboardContext.candidatesViewState

    self.horizontalLayout = {
      let layout = AlignedCollectionViewFlowLayout(horizontalAlignment: .justified, verticalAlignment: .center)
      layout.scrollDirection = .horizontal
      return layout
    }()

    self.verticalLayout = {
      // 262 A 白气泡: 行间分隔线与气泡冲突, 展开改纯
      // flow 左排 (自然流式, 尾部追加永不移动已有
      // cell, 冻结/追加语义与 Separator 版一致)。
      // 268 间距修复: 普通 UICollectionViewFlowLayout
      // 默认 justified——minimumInteritemSpacing 只是
      // 下限, 行内剩余宽被摊进气泡间隙 (一行 2-3 个
      // 短气泡间隙几十 pt), 且单项行 (长句独占一行)
      // 被居中。真机截图大间隙/长句居中即此, 与 token
      // 8/2 无关。改用仓库现成 Aligned 布局左对齐:
      // 每行首项贴左 inset, 后项恒 token 间隙, 单项行
      // 贴左不居中; 尾部追加仍不移动已有 cell。
      // Aligned 的对齐计算读 layout 自身属性而非
      // delegate (alignToPrecedingItem 用
      // minimumInteritemSpacing, 对齐轴用
      // sectionInset.left, 行宽判定用 sectionInset),
      // 三者必须与 delegate 返回的 token 同值落到
      // layout 上, 否则默认 10/0 会顶掉 token。
      let layout = AlignedCollectionViewFlowLayout(
        horizontalAlignment: .left, verticalAlignment: .center)
      layout.scrollDirection = .vertical
      layout.minimumInteritemSpacing =
        ExpandedCandidateBubble.interitemSpacing
      layout.minimumLineSpacing =
        ExpandedCandidateBubble.lineSpacing
      layout.sectionInset = ExpandedCandidateBubble.sectionInsets
      return layout
    }()

    super.init(frame: .zero, collectionViewLayout: horizontalLayout)

    self.delegate = self
    self.dataSource = self
    self.register(CandidateWordCell.self, forCellWithReuseIdentifier: CandidateWordCell.identifier)

    self.backgroundColor = UIColor.clear
    // 水平划动状态下不允许垂直划动
    self.showsHorizontalScrollIndicator = false
    // 展开网格滚动不显滚动条 (气泡流本身即位置感)。
    self.showsVerticalScrollIndicator = false
    self.alwaysBounceHorizontal = true
    self.alwaysBounceVertical = false

    // 长按候选词: 忘掉记忆 / 置顶 (第 14 轮第 5 项 b/c)。
    let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleCandidateLongPress(_:)))
    longPress.minimumPressDuration = 0.5
    self.addGestureRecognizer(longPress)

    let gesture = UISwipeGestureRecognizer(target: self, action: #selector(downSwipeGesture(_:)))
    gesture.direction = .down
    self.addGestureRecognizer(gesture)

    combine()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  @objc func downSwipeGesture(_ sender: CandidateWordsCollectionView) {
    if candidatesViewState.isCollapse() {
      keyboardContext.candidatesViewState = .expand
      // 输入统计: 下滑展开候选网格找词算一次翻页。
      rimeContext.noteCandidatePageFlip()
    }
  }

  func setupStyle(_ style: CandidateBarStyle) {
    self.style = style
    refreshCachedToolbarFlags()
    self.reloadData()
  }

  /// 待执行的合并 reload (latest-wins)。快速打字时主线程一旦
  /// 跟不上, 旧实现把每键的 reloadData 都排队逐个执行, 候选
  /// 逐帧重放过期状态 (不跟手 + 重叠乱码感); 合并后同一轮
  /// runloop 内的多次候选变化只 reload 一次, 数据源读的也
  /// 永远是最新 suggestions, 过期中间态直接跳过不渲染。
  private var isReloadScheduled = false

  private func scheduleReload() {
    guard !isReloadScheduled else { return }
    isReloadScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.isReloadScheduled = false
      self.applyReload()
    }
  }

  private func applyReload() {
    // 本轮落定后补查展开视口 (追加/深抓回来/切页
    // 后都靠它续补; 已填满时零动作)。
    scheduleExpandedViewportFill()
    refreshCachedToolbarFlags()
    let suggestions = rimeContext.suggestions
    // 展开态选完词触发下文联想时必须收起 (2026-12-23):
    // 联想只有一两条, 还留在展开网格里就是整屏空白。
    // 组字已结束 (userInputKey 空) 或当前是外部建议
    // (联想/纠错) 时, 展开无意义, 先收起再渲染。
    // 275 例外: 刚在展开页点选且可能还有剩余组字
    // 时 terminal 只是中间波次, defer 复查不收起
    // (见 expandedSelectionTapTime), 网格冻结在
    // 点选前一帧, 组字恢复后本函数走 inputChanged
    // 换新快照继续展开。suggestions 单独为空只
    // defer 不直接收起, 终局仍由文末空表分支收。
    if candidatesViewState != .collapse {
      if isExpandedTerminalState {
        if shouldDeferExpandedCollapse {
          scheduleExpandedCollapseCheck()
          return
        }
        if rimeContext.externalSuggestionsKind != .none
          || rimeContext.userInputKey.isEmpty {
          collapseExpandedToKeyboard()
        }
      } else {
        cancelExpandedCollapseDefer()
      }
    }
    let qiziRevChanged = rimeContext.isQiziT9Active
      && expandedSnapshotQiziRevision != rimeContext.qiziSnapshot.revisionId
    let inputChanged = currentUserInputKey != rimeContext.userInputKey || qiziRevChanged
    if inputChanged {
      currentUserInputKey = rimeContext.userInputKey
      if expandedLimitInput != rimeContext.userInputKey || qiziRevChanged {
        expandedLimitInput = rimeContext.userInputKey
        expandedVisibleLimit = [:]
        expandedFillAttempts = [:]
      }
    }
    if candidatesViewState.isCollapse(), !inputChanged {
      let signature = suggestions.prefix(16).map {
        "\($0.text)|\($0.index)|\($0.isAutocomplete)"
      }
      if signature == lastCollapseSignature,
         contentOffset.x <= 1,
         numberOfItems(inSection: 0) >= signature.count {
        return
      }
      lastCollapseSignature = signature
    } else if inputChanged {
      lastCollapseSignature = suggestions.prefix(16).map {
        "\($0.text)|\($0.index)|\($0.isAutocomplete)"
      }
    }
    if !candidatesViewState.isCollapse(), !inputChanged,
       !suggestions.isEmpty,
       expandedSnapshotInput == rimeContext.userInputKey {
      if rimeContext.isQiziT9Active {
        guard suggestions.count > expandedSnapshot.count else { return }
        let shownBeforeAdditions = displayedCandidates().count
        let additions = Array(suggestions.dropFirst(expandedSnapshot.count))
        expandedSnapshot.append(contentsOf: additions)
        if contentOffset.y > 1,
           visibleLimit() <= shownBeforeAdditions {
          expandedVisibleLimit[expandedMode] =
            visibleLimit() + Self.expandedBatchCount
        }
        let shownAfterAdditions = displayedCandidates().count
        insertExpandedItems(
          from: shownBeforeAdditions, to: shownAfterAdditions)
        return
      }
      let frozenTexts: Set<String> =
        rimeContext.expandedFrozenForCurrentInput
          ? Set(rimeContext.expandedFrozenTable.map { $0.text })
          : []
      let suggestionTexts = Set(suggestions.map { $0.text })
      if expandedSnapshot.contains(where: {
        !suggestionTexts.contains($0.text)
          && !frozenTexts.contains($0.text)
      }) {
        expandedSnapshot = suggestions
        collectionViewLayout.invalidateLayout()
        reloadData()
        return
      }
      let shownTexts = Set(expandedSnapshot.map { $0.text })
      var seen = shownTexts
      let additions = suggestions.filter {
        seen.insert($0.text).inserted
          && (frozenTexts.isEmpty
            || frozenTexts.contains($0.text))
      }
      guard !additions.isEmpty else { return }
      let shownBeforeAdditions = displayedCandidates().count
      if rimeContext.expandedFillInFlight, contentOffset.y <= 1 {
        return
      }
      let mergedTexts = Set(
        expandedSnapshot.map { $0.text })
        .union(additions.map { $0.text })
      let partitionedSnapshot = suggestions.filter {
        mergedTexts.contains($0.text)
      }
      let snapshotOrderChanged =
        partitionedSnapshot.map { $0.text }
          != (expandedSnapshot + additions).map { $0.text }
      expandedSnapshot = partitionedSnapshot.isEmpty
        ? expandedSnapshot + additions
        : partitionedSnapshot
      if snapshotOrderChanged {
        collectionViewLayout.invalidateLayout()
        reloadData()
        layoutIfNeeded()
        rimeContext.noteExpandedDisplayedSnapshot(
          expandedSnapshot, preedit: expandedSnapshotInput)
        return
      }
      if contentOffset.y > 1,
         visibleLimit() <= shownBeforeAdditions {
        expandedVisibleLimit[expandedMode] =
          visibleLimit() + Self.expandedBatchCount
      }
      let shownAfterAdditions = displayedCandidates().count
      insertExpandedItems(
        from: shownBeforeAdditions, to: shownAfterAdditions)
      rimeContext.noteExpandedDisplayedSnapshot(
        expandedSnapshot, preedit: expandedSnapshotInput)
      return
    }
    if !candidatesViewState.isCollapse(), inputChanged {
      expandedSnapshotInput = rimeContext.userInputKey
      expandedSnapshotPublication =
        rimeContext.candidatePublicationVersion
      expandedSnapshotQiziRevision = rimeContext.qiziSnapshot.revisionId
      expandedSnapshot = suggestions
    }
    reloadData()
    if !suggestions.isEmpty {
      if candidatesViewState.isCollapse() {
        ensureSelectedCandidateFullyVisible(resetToStart: inputChanged)
      } else if inputChanged {
        // 回顶不用 scrollToItem: reloadData 后内部
        // 计数未落布局时它读旧计数 (同 273 闪退类)。
        contentOffset = .zero
      }
      if inputChanged {
        return
      }
    }

    if suggestions.isEmpty, candidatesViewState != .collapse {
      // 275: 点选后中间空表已在函数头 defer, 走到
      // 这里是真空表, 收起入口统一。
      collapseExpandedToKeyboard()
    }
  }

  /// 收起态横滑条: 高亮胶囊必须完整可见, 不许被候选
  /// 区右缘 (展开圆钮一侧) 裁掉一半。输入变化时先回
  /// 到起点再确保胶囊露出 (胶囊恒在首位/空格目标,
  /// 正常零滚动); 异步续抓/影子合并同输入重排后胶囊
  /// 若被边缘裁切, 最小滚动把它完整露出并留 8pt
  /// padding。用户已横滑浏览、胶囊完全在视口外时不
  /// 抢滚动。旧实现 scrollToItem(item0, at: .right)
  /// 把首位往右缘对齐, 与胶囊位置无关。
  private func ensureSelectedCandidateFullyVisible(resetToStart: Bool) {
    layoutIfNeeded()
    guard bounds.width > 0, numberOfItems(inSection: 0) > 0 else {
      return
    }
    let targetItem = rimeContext.suggestions
      .firstIndex(where: { $0.isAutocomplete }) ?? 0
    guard targetItem < numberOfItems(inSection: 0),
          let frame = collectionViewLayout.layoutAttributesForItem(
            at: IndexPath(item: targetItem, section: 0))?.frame
    else { return }
    let padding: CGFloat = 8
    var offsetX = resetToStart ? -contentInset.left : contentOffset.x
    let visibleMinX = offsetX + contentInset.left
    let visibleMaxX = offsetX + bounds.width - contentInset.right
    if frame.minX < visibleMinX + padding {
      // 左缘裁切才修正; 完全滑出视口左侧是用户在浏览。
      guard resetToStart || frame.maxX > visibleMinX else { return }
      offsetX = frame.minX - padding - contentInset.left
    } else if frame.maxX > visibleMaxX - padding {
      // 右缘裁切才修正; 完全在视口右侧同理不抢滚动,
      // 输入变化时胶囊必须露出则例外。
      guard resetToStart || frame.minX < visibleMaxX else { return }
      offsetX = frame.maxX + padding + contentInset.right - bounds.width
    }
    let maxOffsetX = max(
      -contentInset.left,
      contentSize.width - bounds.width + contentInset.right)
    offsetX = min(max(offsetX, -contentInset.left), maxOffsetX)
    // 纵向偏移恒钉 0: 收起态单行, 内容高与容器等高,
    // 任何 y 漂移都是上下抖 (2026-12-24)。
    if abs(offsetX - contentOffset.x) > 0.5
      || abs(contentOffset.y) > 0.5 {
      setContentOffset(
        CGPoint(x: offsetX, y: 0), animated: false)
    }
  }

  func combine() {
    self.rimeContext.$suggestions
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.scheduleReload()
      }
      .store(in: &subscriptions)

    keyboardContext.$candidatesViewState
      .receive(on: DispatchQueue.main)
      .sink { [weak self] state in
        guard let self = self else { return }
        guard self.candidatesViewState != state else { return }
        self.candidatesViewState = state
        changeLayout(state)
      }
      .store(in: &subscriptions)
  }

  func changeLayout(_ state: CandidateBarView.State) {
    // 257 闪退修复 (NSRangeException index 3 beyond
    // [0..2], FlowLayout frameForItemAtIndexPath):
    // candidatesViewState 在 combine 里先于本函数切换,
    // displayedCandidates() 的条数随之变 (展开快照 ->
    // 收起 suggestions, 联想/清空时常只剩 2-3 条), 但
    // collectionView 内部缓存的 item 数还是旧表条数。
    // 收起路径旧实现不 reloadData 就 setCollectionViewLayout,
    // 布局过渡按旧 indexPath (如 item 3) 向新 section
    // 数组 (只有 3 条) 要 frame, 直接越界 abort。
    // 修法: 换布局前先同步状态 + invalidate + reloadData,
    // 让内部 item 数与数据源一致, 再换布局; 展开路径
    // 原本 reload 在前, 一并统一。reloadData 是同步
    // 更新缓存计数的, 之后过渡查询的 indexPath 必在界内。
    // (258 手工套 crash-257 patch: 256 展开注释使
    // patch 上下文漂移 apply 失败, 内容等价。)
    candidatesViewState = state
    // 275: 换布局 (手动收起/重新展开) 后旧点选
    // 时刻作废, 不许 defer 下一轮 terminal。
    // collapseExpandedToKeyboard 先清再调本函数,
    // 重复清无副作用。
    cancelExpandedCollapseDefer()
    expandedSelectionTapTime = nil
    if state.isCollapse() {
      // 270: 收起时回存实际显示序为冻结表, 重开
      // 原样恢复 (含滚动追加; 在飞/输入已变时
      // context 侧守卫跳过不定格半成品)。
      if expandedSnapshotInput == rimeContext.userInputKey {
        rimeContext.noteExpandedDisplayedSnapshot(
          expandedSnapshot, preedit: expandedSnapshotInput)
      }
      collectionViewLayout.invalidateLayout()
      reloadData()
      layoutIfNeeded()
      setCollectionViewLayout(self.horizontalLayout, animated: false) { [weak self] _ in
        guard let self else { return }
        self.alwaysBounceHorizontal = true
        self.alwaysBounceVertical = false
        self.contentOffset = .zero
      }
    } else {
      // 先补满入口再定格 (2026-12-26 展开后约 1 秒追
      // 加): 预取缓存的短词影子在 loadMore 内同步合
      // 并进 suggestions, 定格在其后展开首帧即含短
      // 词; 异步续抓仍在后台, 回来只尾部 insertItems。
      rimeContext.loadMoreCandidatesForExpandedView()
      expandedSnapshotInput = rimeContext.userInputKey
      expandedSnapshotPublication =
        rimeContext.candidatePublicationVersion
      expandedSnapshotQiziRevision = rimeContext.qiziSnapshot.revisionId
      expandedSnapshot = rimeContext.suggestions
      // 同串重开保留已载量 (冻结恢复原样); 新串回 36。
      if expandedLimitInput != rimeContext.userInputKey {
        expandedLimitInput = rimeContext.userInputKey
        expandedVisibleLimit = [:]
        expandedFillAttempts = [:]
      }
      collectionViewLayout.invalidateLayout()
      reloadData()
      // 计数同步落布局再换布局 (257 同类 + 273
      // 切页计数类一并封)。
      layoutIfNeeded()
      scheduleExpandedViewportFill()
      setCollectionViewLayout(self.verticalLayout, animated: false) { [weak self] _ in
        guard let self else { return }
        self.alwaysBounceHorizontal = false
        self.alwaysBounceVertical = true
        self.contentOffset = .zero
      }
    }
  }
}

// MARK: - UICollectionViewDataSource

extension CandidateWordsCollectionView: UICollectionViewDataSource {
  public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    displayedCandidates().count
  }

  public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CandidateWordCell.identifier, for: indexPath)
    let displayed = displayedCandidates()
    if let cell = cell as? CandidateWordCell, indexPath.item < displayed.count {
      let candidate = displayed[indexPath.item]
      cell.updateWithCandidateSuggestion(
        candidate, style: style, showIndex: cachedShowIndex,
        showComment: cachedShowComment,
        expandedBubble: !candidatesViewState.isCollapse())
    }
    return cell
  }
}

// MAKE: - UICollectionViewDelegate

extension CandidateWordsCollectionView: UICollectionViewDelegate {
  /// 向下划动到达阈值时获取下一页数据
//  public func scrollViewDidScroll(_ scrollView: UIScrollView) {
//    let threshold: CGFloat = 50.0
//    let contentOffset = scrollView.contentOffset.y
//    let maximumOffset = scrollView.contentSize.height - scrollView.frame.size.height
//    if (maximumOffset - contentOffset <= threshold) && (maximumOffset - contentOffset != -5.0) {
//      rimeContext.nextPage()
//    }
//  }
  public func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
    // 只在用户真下滑接近底部时续抓下一页; 打开展开
    // 首屏 willDisplay 到尾部项不触发 (补满靠预取/
    // 打开时 loadMoreCandidatesForExpandedView), 免得
    // 静止看着时底部自行长出新行。追加走 insertItems
    // 纯尾部插入, 可见行与 offset 不动。
    // 263 展开缺失修复: 内容不满一屏时 contentOffset
    // 永远到不了 >1 (无可滚动溢出), 旧守卫使 nextPage
    // 永不触发, 32/19 个候选整屏空白无从补。不满屏
    // 时尾部项 willDisplay 即续抓一页 (token 去重,
    // 封顶 96), 补到可滚动后恢复下滑触发。
    let underfilledViewport =
      contentSize.height
        - ExpandedCandidateBubble.sectionInsets.bottom
        <= bounds.height + 1
    // 内容不满一屏: 交视口补满统一处理 (放行显示
    // 批次或深抓, 含单字页为空)。旧实现只在
    // visibleLimit<全表时放行, 全表本身不满屏
    // (冻结 24/单字过滤 0) 时什么都不做, 首屏
    // 留大空白 (273)。满屏后只认滚动近底。
    if underfilledViewport,
       indexPath.item + 1 >= displayedCandidates().count {
      scheduleExpandedViewportFill()
      return
    }
    // 270: 冻结后不满屏不再自动 nextPage (旧
    // 263 不满屏自动续抓在每次重开都会再抓更深
    // 页追加, 尾部每开一次变一次); 首填未定格
    // 时不满屏续抓照旧, 排空定格含追加。用户
    // 真下滑 (offset>1) 显式深抓不受冻结挡,
    // 排空后更新冻结表。
    if (contentOffset.y > 1
          || (underfilledViewport
            && !rimeContext.expandedFrozenForCurrentInput)),
       visibleLimit() >= fullExpandedCandidates().count,
       indexPath.item + 8 >= displayedCandidates().count {
      rimeContext.nextPage()
    }
  }

  /// 滚动近底 (<60pt, 预览值) 续载下一批显示/深页;
  /// 只认用户真滚动 (拖动/惯性), 程序 offset 复位不触发。
  public func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard !candidatesViewState.isCollapse(),
          scrollView.isDragging || scrollView.isDecelerating
    else { return }
    let remain = scrollView.contentSize.height
      - scrollView.contentOffset.y - scrollView.bounds.height
    if remain < 60 {
      growExpandedDisplayIfNeeded()
    }
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    guard let _ = collectionView.cellForItem(at: indexPath) else { return }
    // 275: 展开态点选先记时刻再选词, 中间
    // terminal 波次靠它 defer 收起 (组字还剩时
    // 不回键盘)。收起态点选不记, 联想照旧即时。
    if !candidatesViewState.isCollapse() {
      expandedSelectionTapTime = Date()
    }
    // 用于触发反馈
    actionHandler.handle(.press, on: .character(""))
    if rimeContext.isQiziT9Active {
      let displayed = displayedCandidates()
      if indexPath.item < displayed.count {
        rimeContext.selectDisplayedCandidate(
          displayed[indexPath.item],
          displayedInput: rimeContext.userInputKey
        )
      }
      return
    }
    if let index = suggestionIndex(forDisplayed: indexPath.item) {
      self.rimeContext.selectCandidate(index: index)
    } else {
      let displayed = displayedCandidates()
      if indexPath.item < displayed.count {
        rimeContext.selectDisplayedCandidate(
          displayed[indexPath.item],
          displayedInput: candidatesViewState.isCollapse()
            ? rimeContext.userInputKey : expandedSnapshotInput,
          displayedPublication:
            candidatesViewState.isCollapse()
              ? nil : expandedSnapshotPublication)
      } else {
        TypingDiagnostics.noteCandidateTapDropped()
      }
    }
  }

  public func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
    if let cell = collectionView.cellForItem(at: indexPath) {
      cell.isHighlighted = true
      // 263: 高亮先提交渲染, 不等后续主线程段跑完。
      CATransaction.flush()
    }
  }
}

// MAKE: - UICollectionViewDelegateFlowLayout

extension CandidateWordsCollectionView: UICollectionViewDelegateFlowLayout {
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, insetForSectionAt section: Int) -> UIEdgeInsets {
    // 收起顶 inset 1: 拼音行紧贴候选上方 (编码区 17 后
    // 候选行 31), 右 inset 8 末位胶囊与展开圆钮留距。
    // 展开走气泡 token 内缩 (只底 52, 躲悬浮删除键)。
    if candidatesViewState.isCollapse() {
      return UIEdgeInsets(top: 1, left: 0, bottom: 0, right: 8)
    }
    return ExpandedCandidateBubble.sectionInsets
  }

  // 询问委托一个部分连续的行或列之间的间距。
  // 对于一个垂直滚动的网格，这个值表示连续的行之间的最小间距。
  // 对于一个水平滚动的网格，这个值代表连续的列之间的最小间距。
  // 这个间距不应用于标题和第一行之间的空间或最后一行和页脚之间的空间。
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumLineSpacingForSectionAt section: Int) -> CGFloat {
    // 展开气泡行距 token (气泡间恒 6);
    // 收起单行恒 3 不动。
    return candidatesViewState.isCollapse()
      ? 3 : ExpandedCandidateBubble.lineSpacing
  }

  // 向委托询问某部分的行或列中连续项目之间的间距。
  // 你对这个方法的实现可以返回一个固定的值或者为每个部分返回不同的间距值。
  // 对于一个垂直滚动的网格，这个值代表了同一行中项目之间的最小间距。
  // 对于一个水平滚动的网格，这个值代表同一列中项目之间的最小间距。
  // 这个间距是用来计算单行可以容纳多少个项目的，但是在确定了项目的数量之后，实际的间距可能会被向上调整。
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumInteritemSpacingForSectionAt section: Int) -> CGFloat {
    let isVerticalLayout: Bool = !self.candidatesViewState.isCollapse()
    if isVerticalLayout {
      return ExpandedCandidateBubble.interitemSpacing
    }
    return 5
  }

  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
    let isVerticalLayout: Bool = !self.candidatesViewState.isCollapse()
    // cell 高恒等于候选区高减 top inset 1: 候选区 =
    // 工具栏 48 - 拼音顶留白 2 - 编码区 17 = 29, cell
    // 须 28。旧公式 48-17-1=30, 内容比容器高 2pt,
    // 布局在上下找平间漂移 = 候选条上下抖 (2026-12-24)。
    let heightOfCodingArea: CGFloat = keyboardContext.enableEmbeddedInputMode ? 0 : keyboardContext.heightOfCodingArea + 2
    let heightOfToolbar: CGFloat = keyboardContext.heightOfToolbar - heightOfCodingArea - 1

    let displayed = displayedCandidates()
    guard indexPath.item < displayed.count else { return .zero }
    let candidate = displayed[indexPath.item]
    let showComment = cachedShowComment ?? false

    if isVerticalLayout {
      // 气泡尺寸: 高恒 token cellHeight (36), 宽 =
      // 测宽 + 左右留白 16 (两字 52, GistFlow 同宽),
      // 上限展开区实际宽减 section 内缩 (左拼音栏
      // 在候选区外)。测宽缓存与收起共用。
      let insets = ExpandedCandidateBubble.sectionInsets
      let availableWidth = bounds.width > 0
        ? bounds.width - insets.left - insets.right
        : UIScreen.main.bounds.width - 60
      let padding = ExpandedCandidateBubble.horizontalTextPadding
      var bubbleLabelWidth = CandidateWidthCache.labelWidth(
        candidate: candidate, style: style,
        showComment: showComment,
        targetWidth: max(0, availableWidth - padding),
        fontSizeOverride: ExpandedCandidateBubble.fontSize)
      if candidate.title.count == 1,
         !(showComment && candidate.subtitle != nil) {
        // 单汉字气泡钳 36 宽 (GistFlow 35): 测宽
        // 18+留白 16=34, 取 token 宽; emoji 等非
        // 汉字单字不钳, 按测宽防截字。
        let isHan = candidate.title.unicodeScalars
          .allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
        if isHan {
          bubbleLabelWidth =
            ExpandedCandidateBubble.singleCharacterBubbleWidth
            - padding
        } else if let minWidth =
          UILabel.fontSizeAndMinWidthMapping[
            ExpandedCandidateBubble.fontSize] {
          bubbleLabelWidth = max(bubbleLabelWidth, minWidth)
        }
      }
      return CGSize(
        width: min(bubbleLabelWidth + padding, availableWidth),
        height: ExpandedCandidateBubble.cellHeight)
    }

    // 为 cell 内容增加左右间距, 对应 cell 的 leading, trailing 的约束
    let intrinsicHorizontalMargin: CGFloat = 14

    // 60 为下拉状态按钮宽度, 220 是 横屏时需要减去全面屏两侧的宽度(注意：这里忽略的非全面屏)
    let maxWidth: CGFloat = UIScreen.main.bounds.width - ((self.window?.screen.interfaceOrientation == .portrait) ? 60 : 220)

    // 60 是下拉箭头按键的宽度，垂直滑动的 label 在超出宽度时，文字折叠
    let targetWidth: CGFloat = maxWidth - (isVerticalLayout ? 60 : 0)

    // 测宽走缓存 (attributeString 内部已无视 showIndex, 序号
    // 不显示; 单字最小宽的判定与旧 attributeString.string
    // 长度等价: 标题单字且没挂注释)。
    var labelWidth = CandidateWidthCache.labelWidth(
      candidate: candidate, style: style, showComment: showComment, targetWidth: targetWidth)

    if candidate.title.count == 1, !(showComment && candidate.subtitle != nil),
       let minWidth = UILabel.fontSizeAndMinWidthMapping[style.candidateTextFont.pointSize] {
      labelWidth = minWidth
    }

    let width = labelWidth + intrinsicHorizontalMargin
    return CGSize(
      // 垂直布局下，cell 宽度不能大于屏幕宽度
      width: isVerticalLayout ? min(width, maxWidth) : width,
      height: heightOfToolbar
    )
  }
}

public extension UILabel {
  /// 字体大小与最小宽度映射
  /// 最小宽度是由单个 emoji 表情计算得出, 比如：🉐，
  /// 因为单个 emoji 表情的宽度比单个汉字的宽度大，所以使用 emoji 作为最小宽度
  /// key: 字体大小
  /// value: 最小宽度
  static let fontSizeAndMinWidthMapping: [CGFloat: CGFloat] = [
    10: 14,
    11: 16,
    12: 17,
    13: 19,
    14: 20,
    15: 21,
    16: 23,
    17: 23,
    18: 24,
    19: 24,
    20: 25,
    21: 26,
    22: 26,
    23: 27,
    24: 27,
    25: 28,
    26: 30,
    27: 31,
    28: 32,
    29: 33,
    30: 34,
  ]

  static var tempLabelForCalc: UILabel = {
    let label = UILabel()
    label.numberOfLines = 1
    return label
  }()

  static func estimatedSize(_ text: String, targetSize: CGSize = .zero, font: UIFont? = nil) -> CGSize {
    tempLabelForCalc.attributedText = nil
    tempLabelForCalc.text = text
    if let font = font {
      tempLabelForCalc.font = font
    }
    return tempLabelForCalc.sizeThatFits(targetSize)
  }

  static func estimatedAttributeSize(_ text: NSAttributedString, targetSize: CGSize = .zero) -> CGSize {
    tempLabelForCalc.text = nil
    tempLabelForCalc.attributedText = text
    return tempLabelForCalc.sizeThatFits(targetSize)
  }
}

// MARK: - 长按候选词 (第 14 轮第 5 项 b/c)
extension CandidateWordsCollectionView {
  @objc private func handleCandidateLongPress(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began else { return }
    // 外部建议 (第 15 轮: 联想词 / 英文纠错) 没有引擎菜单, 忘掉/置顶无意义。
    guard rimeContext.externalSuggestionsKind == .none else { return }
    let point = gesture.location(in: self)
    guard let indexPath = self.indexPathForItem(at: point),
          let index = suggestionIndex(forDisplayed: indexPath.item)
    else { return }
    // 常用语补全项不在引擎菜单里, 长按不提供忘词/置顶 (那是引擎候选的操作)。
    guard rimeContext.suggestions[index].index >= 0 else { return }
    let text = rimeContext.suggestions[index].text
    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    // 注意 (热修复 2026-11-24): UIAlertController 在键盘扩展进程里不可用,
    // 创建即抛异常闪退, 改用键盘内的自定义菜单 (见 CandidateLongPressMenuView)。
    let pinned = rimeContext.isCandidatePinnedAt(index: index)
    CandidateLongPressMenuView.show(
      from: self,
      text: text,
      pinned: pinned,
      currentIndex: index,
      alternatives: rimeContext.correctionAlternatives(),
      onForget: { [weak self] in _ = self?.rimeContext.forgetCandidateAt(index: index) },
      onTogglePin: { [weak self] in
        guard let self = self else { return }
        if pinned {
          _ = self.rimeContext.unpinCandidateAt(index: index)
        } else {
          _ = self.rimeContext.pinCandidateAt(index: index)
        }
      },
      onSelectAlternative: { [weak self] displayIndex in
        guard let self = self else { return }
        if !self.candidatesViewState.isCollapse() {
          self.expandedSelectionTapTime = Date()
        }
        self.rimeContext.selectCandidate(index: displayIndex)
      })
  }
}
