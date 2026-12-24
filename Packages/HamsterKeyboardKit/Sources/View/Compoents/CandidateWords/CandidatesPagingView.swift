//
//  CadidatesPagingView.swift
//
//
//  Created by morse on 2023/11/18.
//

import Combine
import HamsterKit
import OSLog
import RimeKit
import UIKit

/// 候选栏手动分页视图
/// 固定每页最多10个候选字，具体数量由 default.yaml 中 menu -> page_size 控制
class CandidatesPagingCollectionView: UICollectionView {
  var style: CandidateBarStyle

  /// RIME 上下文
  let rimeContext: RimeContext

  let keyboardContext: KeyboardContext

  let actionHandler: KeyboardActionHandler

  var subscriptions = Set<AnyCancellable>()

  /// 水平滚动方向布局
  let horizontalLayout: UICollectionViewLayout

  /// 候选栏状态
  var candidatesViewState: CandidateBarView.State

  /// 当前用户输入，用来判断滚动候选栏是否滚动到首个首选字
  var currentUserInputKey: String = ""

  private var diffableDataSource: UICollectionViewDiffableDataSource<Int, CandidateSuggestion>! = nil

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

    super.init(frame: .zero, collectionViewLayout: horizontalLayout)

    self.delegate = self
    self.diffableDataSource = makeDataSource()

    // init data
    var snapshot = NSDiffableDataSourceSnapshot<Int, CandidateSuggestion>()
    snapshot.appendSections([0])
    snapshot.appendItems([], toSection: 0)
    diffableDataSource.apply(snapshot, animatingDifferences: false)

    self.backgroundColor = UIColor.clear
    // 水平划动状态下不允许垂直划动
    self.showsHorizontalScrollIndicator = false
    self.alwaysBounceHorizontal = false
    self.alwaysBounceVertical = false

    // 长按候选词: 忘掉记忆 / 置顶 (第 14 轮第 5 项 b/c)。
    let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleCandidateLongPress(_:)))
    longPress.minimumPressDuration = 0.5
    self.addGestureRecognizer(longPress)

    combine()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setupStyle(_ style: CandidateBarStyle) {
    self.style = style

    // 重新加载数据
    reloadDiffableDataSource()
  }

  /// 构建数据源
  func makeDataSource() -> UICollectionViewDiffableDataSource<Int, CandidateSuggestion> {
    let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar
    let showIndex = toolbarConfig?.displayIndexOfCandidateWord
    let showComment = toolbarConfig?.displayCommentOfCandidateWord

    let candidateWordCellRegistration = UICollectionView.CellRegistration<CandidateWordCell, CandidateSuggestion>
    { [unowned self] cell, _, candidateSuggestion in
      cell.updateWithCandidateSuggestion(
        candidateSuggestion,
        style: style,
        showIndex: showIndex,
        showComment: showComment
      )
    }

    let dataSource = UICollectionViewDiffableDataSource<Int, CandidateSuggestion>(collectionView: self) { collectionView, indexPath, candidateSuggestion in
      collectionView.dequeueConfiguredReusableCell(using: candidateWordCellRegistration, for: indexPath, item: candidateSuggestion)
    }

    return dataSource
  }

  /// 外部建议快照是否正显示在 diffable 数据源里 (第 15 轮)。
  /// 只在外部 -> 引擎的切换瞬间用来重出一次引擎快照, 正常打字时
  /// $rimeContext 的订阅本来就会出快照, 这里不重复出。
  private var isShowingExternalSnapshot = false

  func combine() {
    rimeContext.$rimeContext
      .receive(on: DispatchQueue.main)
      .sink { [weak self] context in
        guard let self = self else { return }
        // 外部建议显示期间引擎菜单没变, 不用它覆盖联想词/英文纠错。
        guard self.rimeContext.externalSuggestionsKind == .none else { return }
        guard let context = context else { return }
        self.applyEngineSnapshot(context)
      }
      .store(in: &subscriptions)

    // 外部建议 (第 15 轮: 联想词 / 英文纠错) 不走引擎菜单, 直接按
    // rimeContext.suggestions 出快照; 清掉时 (kind 回 .none) 若当前
    // 正显示外部快照, 按当前引擎 context 重新出一次, 不留 stale 项。
    rimeContext.$suggestions
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self = self else { return }
        if self.rimeContext.externalSuggestionsKind != .none {
          var snapshot = NSDiffableDataSourceSnapshot<Int, CandidateSuggestion>()
          snapshot.appendSections([0])
          snapshot.appendItems(self.rimeContext.suggestions, toSection: 0)
          self.diffableDataSource.applySnapshotUsingReloadData(snapshot)
          self.isShowingExternalSnapshot = true
        } else if self.isShowingExternalSnapshot {
          self.isShowingExternalSnapshot = false
          if let context = self.rimeContext.rimeContext {
            self.applyEngineSnapshot(context)
          }
        }
      }
      .store(in: &subscriptions)
  }

  /// 按当前引擎 context 出候选快照 (原 combine() 里 $rimeContext 订阅的本体)。
  private func applyEngineSnapshot(_ context: IRimeContext) {
    guard let highlightedIndex = context.menu?.highlightedCandidateIndex else { return }
    guard let pageCandidates = context.menu?.candidates else { return }
    let labels = context.labels ?? [String]()
    let selectKeys = (context.menu?.selectKeys ?? "").map { String($0) }
    var candidates = [CandidateSuggestion]()
    for (index, candidate) in pageCandidates.enumerated() {
      let suggestion = CandidateSuggestion(
        index: index,
        label: indexLabel(index, labels: labels, selectKeys: selectKeys),
        text: candidate.text,
        title: candidate.text,
        isAutocomplete: index == highlightedIndex,
        subtitle: candidate.comment
      )
      candidates.append(suggestion)
    }

    var snapshot = NSDiffableDataSourceSnapshot<Int, CandidateSuggestion>()
    snapshot.appendSections([0])
    snapshot.appendItems(candidates, toSection: 0)
    diffableDataSource.applySnapshotUsingReloadData(snapshot)
  }

  /// 显示 index 对应的 label
  /// 优先级：labels > selectKeys > index
  func indexLabel(_ index: Int, labels: [String], selectKeys: [String]) -> String {
    if index < labels.count, !labels[index].isEmpty {
      return labels[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if index < selectKeys.count, !selectKeys[index].isEmpty {
      return selectKeys[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return "\(index + 1)"
  }

  func reloadDiffableDataSource() {
    var snapshot = self.diffableDataSource.snapshot()
    snapshot.reloadSections([0])
    self.diffableDataSource.apply(snapshot, animatingDifferences: false)
  }
}

// MAKE: - UICollectionViewDelegate

extension CandidatesPagingCollectionView: UICollectionViewDelegate {
  public func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
    let count = diffableDataSource.snapshot(for: indexPath.section).items.count
    if indexPath.item + 1 == count {
      rimeContext.nextPage()
    }
  }

  public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    guard let _ = collectionView.cellForItem(at: indexPath) else { return }
    // 用于触发反馈
    actionHandler.handle(.press, on: .character(""))
    self.rimeContext.selectCandidate(index: indexPath.item)
  }

  public func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
    if let cell = collectionView.cellForItem(at: indexPath) {
      cell.isHighlighted = true
    }
  }
}

// MAKE: - UICollectionViewDelegateFlowLayout

extension CandidatesPagingCollectionView: UICollectionViewDelegateFlowLayout {
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, insetForSectionAt section: Int) -> UIEdgeInsets {
    // 顶 inset 1: 拼音行紧贴候选上方 (编码区 17 后候选行 31)。
    return UIEdgeInsets(top: 1, left: 0, bottom: 0, right: 0)
  }

  // 询问委托一个部分连续的行或列之间的间距。
  // 对于一个垂直滚动的网格，这个值表示连续的行之间的最小间距。
  // 对于一个水平滚动的网格，这个值代表连续的列之间的最小间距。
  // 这个间距不应用于标题和第一行之间的空间或最后一行和页脚之间的空间。
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumLineSpacingForSectionAt section: Int) -> CGFloat {
    return 3
  }

  // 向委托询问某部分的行或列中连续项目之间的间距。
  // 你对这个方法的实现可以返回一个固定的值或者为每个部分返回不同的间距值。
  // 对于一个垂直滚动的网格，这个值代表了同一行中项目之间的最小间距。
  // 对于一个水平滚动的网格，这个值代表同一列中项目之间的最小间距。
  // 这个间距是用来计算单行可以容纳多少个项目的，但是在确定了项目的数量之后，实际的间距可能会被向上调整。
  public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumInteritemSpacingForSectionAt section: Int) -> CGFloat {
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

    let candidate = diffableDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    let toolbarConfig = keyboardContext.hamsterConfiguration?.toolbar

    let showComment = toolbarConfig?.displayCommentOfCandidateWord ?? false

    // 为 cell 内容增加左右间距, 对应 cell 的 leading, trailing 的约束
    let intrinsicHorizontalMargin: CGFloat = 14

    // 60 为下拉状态按钮宽度, 220 是 横屏时需要减去全面屏两侧的宽度(注意：这里忽略的非全面屏)
    let maxWidth: CGFloat = UIScreen.main.bounds.width - ((self.window?.screen.interfaceOrientation == .portrait) ? 60 : 220)

    // 60 是下拉箭头按键的宽度，垂直滑动的 label 在超出宽度时，文字折叠
    let targetWidth: CGFloat = maxWidth - (isVerticalLayout ? 60 : 0)

    // 测宽走与滑动分页共用的缓存 (build-112 不跟手)。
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

// MARK: - 长按候选词 (第 14 轮第 5 项 b/c)
extension CandidatesPagingCollectionView {
  @objc private func handleCandidateLongPress(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began else { return }
    // 外部建议 (第 15 轮: 联想词 / 英文纠错) 没有引擎菜单, 忘掉/置顶无意义。
    guard rimeContext.externalSuggestionsKind == .none else { return }
    let point = gesture.location(in: self)
    guard let indexPath = self.indexPathForItem(at: point),
          indexPath.item < rimeContext.suggestions.count else { return }
    let index = indexPath.item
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
        self?.rimeContext.selectCandidate(index: displayIndex)
      })
  }
}
