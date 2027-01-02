//
//  ChineseNineGrid.swift
//
//
//  Created by morse on 2023/9/5.
//

import Combine
import HamsterKit
import HamsterUIKit
import OSLog
import UIKit

/// 中文九宫格键盘
public class ChineseNineGridKeyboard: KeyboardTouchView, UICollectionViewDelegate {
  // MARK: - Properties

  private let keyboardLayoutProvider: ChineseNineGridLayoutProvider
  private let actionHandler: KeyboardActionHandler
  private let appearance: KeyboardAppearance
  private var keyboardContext: KeyboardContext
  private var calloutContext: KeyboardCalloutContext
  private var rimeContext: RimeContext
  private var nonStanderStyle: NonStandardKeyboardStyle

  // 屏幕方向
  private var interfaceOrientation: InterfaceOrientation

  private var userInterfaceStyle: UIUserInterfaceStyle

  // 键盘是否浮动
  private var isKeyboardFloating: Bool

  /// 上次布局时的键盘高度缩放 (工具菜单档位调节即时生效:
  /// scale 变了就要重算行高约束, 不能等下次打开键盘)。
  private var lastHeightScale: CGFloat = 0

  /// 符号列表视图

  private lazy var symbolsListView: SymbolsVerticalView = {
    let view = SymbolsVerticalView(
      style: nonStanderStyle,
      keyboardContext: keyboardContext,
      actionHandler: actionHandler,
      dataBuilder: { [weak self] dataSource in
        guard let self else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(self.keyboardContext.symbolsOfChineseNineGridKeyboard, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
      },
      collectionDelegateBuilder: { [weak self] in self }
    )
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 符号列表容器视图，为了添加 insets
  private lazy var symbolsListContainerView: UIView = {
    // 与按键同一套 insets, 符号列面与底行「符号」键面、右列严格对齐
    let insets = keyInsets

    let container = UIView(frame: .zero)
    container.backgroundColor = .clear
    container.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(symbolsListView)
    NSLayoutConstraint.activate([
      symbolsListView.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
      symbolsListView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
      symbolsListView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
      symbolsListView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
    ])
    return container
  }()

  // combine
  private var subscriptions = Set<AnyCancellable>()

  /// 缓存所有按键视图
  private var keyboardRows: [[KeyboardButton]] = []

  /// 静态视图约束，视图创建完毕后不在发生变化
  private var staticConstraints: [NSLayoutConstraint] = []

  private var dynamicHeightConstraints: [NSLayoutConstraint] = []

  // MARK: - 计算属性

  private var layout: KeyboardLayout {
    keyboardLayoutProvider.keyboardLayout(for: keyboardContext)
  }

  private var layoutConfig: KeyboardLayoutConfiguration {
    .standard(for: keyboardContext)
  }

  /// 按键 insets: 竖屏 4pt (2026-12-20 对参考截图实测: 键高 50、
  /// 行距 58、键间隙约 8、左右边距约 5; provider 原 3pt 使间隙偏窄、
  /// 边列显宽)。横屏保持 provider 的 3pt。provider 本身不改,
  /// 在视图层覆盖 item.insets (符号列容器共用同一值)。
  private var keyInsets: UIEdgeInsets {
    if keyboardContext.interfaceOrientation.isPortrait, keyboardContext.deviceType != .pad {
      return QiziNineGridGeometry.portraitKeyInsets
    }
    return QiziNineGridGeometry.fallbackKeyInsets
  }

  /// 边列 (符号列/右列/底行符号/换行) 宽度占比: 竖屏 17.3%
  /// (参考截图边列键面 68pt/440; provider 18% 键面 73pt 偏宽,
  /// 中间三键被挤窄)。横屏保持 provider 值。
  private func edgeWidthPercentage(providerValue: CGFloat) -> CGFloat {
    if keyboardContext.interfaceOrientation.isPortrait, keyboardContext.deviceType != .pad {
      return QiziNineGridGeometry.portraitEdgeWidthPercentage
    }
    return providerValue
  }

  // MARK: - Initialization

  public init(
    keyboardLayoutProvider: KeyboardLayoutProvider,
    actionHandler: KeyboardActionHandler,
    appearance: KeyboardAppearance,
    keyboardContext: KeyboardContext,
    calloutContext: KeyboardCalloutContext,
    rimeContext: RimeContext
  ) {
    if let keyboardLayoutProvider = keyboardLayoutProvider as? StandardKeyboardLayoutProvider {
      self.keyboardLayoutProvider = keyboardLayoutProvider.chineseNineGridLayoutProvider
    } else {
      self.keyboardLayoutProvider = ChineseNineGridLayoutProvider()
    }
    self.actionHandler = actionHandler
    self.appearance = appearance
    self.keyboardContext = keyboardContext
    self.calloutContext = calloutContext
    self.rimeContext = rimeContext
    self.interfaceOrientation = keyboardContext.interfaceOrientation
    self.isKeyboardFloating = keyboardContext.isKeyboardFloating
    self.nonStanderStyle = appearance.nonStandardKeyboardStyle
    self.userInterfaceStyle = keyboardContext.colorScheme

    super.init(frame: .zero)

    setupKeyboardView()

    // 符号列末格自定义入口 (258 B 方案): 默认符号态才
    // 出现, 组字拼音边栏态隐藏 (refreshSidebarSymbols
    // 切 mode)。点按不再开键盘内面板, 跳设置 App 符号
    // 栏页 (hamster:// scheme + source=chinese 默认中文
    // 段; 与工具栏「设置」格同一 openUrl 通道)。保存后
    // 符号列下次弹出读新表 (viewWillAppear 按 plist
    // mtime 重读配置)。
    symbolsListView.onCustomTap = { [weak self] in
      guard let self else { return }
      actionHandler.handle(
        .release,
        on: .url(
          URL(string: HamsterConstants.appURL + "/symbolBar?source=chinese"),
          id: "openSymbolBarSettings"))
    }

    combine()
  }

  func combine() {
    // 屏幕方向改变重新计算动态高度
    keyboardContext.$interfaceOrientation
      .receive(on: DispatchQueue.main)
      .sink { [weak self] orientation in
        guard let self else { return }
        guard self.interfaceOrientation != orientation else { return }
        self.setNeedsUpdateConstraints()
      }
      .store(in: &subscriptions)

    // 左侧候选拼音边栏: 输入变化 + 候选应用后各刷一次。
    // 只订输入变化不够: 引擎异步翻译没追上时
    // getPinyinCandidates 为空, 边栏会留着上一串的音节
    // (我试一下 后打 da'chang'ku, 边栏还是 wo/yo/w/x);
    // suggestions 应用时再刷, 引擎追上即自愈。
    rimeContext.userInputKeyPublished
      .receive(on: DispatchQueue.main)
      .sink { [weak self] userInputKey in
        self?.refreshSidebarSymbols(userInputKey: userInputKey)
      }
      .store(in: &subscriptions)
    rimeContext.$suggestions
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self else { return }
        self.refreshSidebarSymbols(
          userInputKey: self.rimeContext.userInputKey)
      }
      .store(in: &subscriptions)
  }

  /// 按当前输入重算边栏列表并应用 (组字中途列表为空时保留当前边栏,
  /// 不回落到标点; 组字结束时回落到默认符号)。
  /// 点选被拒绝时也直接调它自愈: 列表可能是旧的 (快照过期), 同步重算
  /// 一次, 免得用户对着一个点不动的旧音节反复点 (Bug A: 点 天气 后
  /// 边栏仍显示 tian)。逻辑与原来 sink 里的一致, 只是抽出来复用。
  /// 上次边栏对应的输入串: 判断还是不是同一串组字。
  private var sidebarInputKey = ""

  private func refreshSidebarSymbols(userInputKey: String) {
    // 同一串组字 = 新输入是旧输入的延伸或回退 (前缀关系)。
    // 换了一串 (上串已提交/清空后新打, 中间空串通知可能
    // 被合并掉) 时旧音节一律不许保留。
    let sameComposition = !sidebarInputKey.isEmpty
      && (userInputKey.hasPrefix(sidebarInputKey)
        || sidebarInputKey.hasPrefix(userInputKey))
    var pinyinList = keyboardContext.symbolsOfChineseNineGridKeyboard
    var isPinyinRail = false
    if !userInputKey.isEmpty {
      let candidatePinyinList = rimeContext.getPinyinCandidates()
      if !candidatePinyinList.isEmpty {
        pinyinList = candidatePinyinList
        isPinyinRail = true
      } else if sameComposition
        && !rimeContext.isRailFullyLocked() {
        // (2026-11-27 拼音栏变空) 同一串组字中途列表为空
        // (引擎异步没追上) 时保留当前边栏, 让用户还能点选;
        // suggestions 应用后会再刷自愈。换串时不保留——
        // 那是上一串的残留 (wo/yo/w/x 挂在新组字边上)。
        return
      }
      // 换串且新列表还没算出来: 先回默认符号, 不挂旧音节。
    }
    sidebarInputKey = userInputKey
    // 拼音边栏态整列素面无自定义格; 默认符号态独立
    // 合并长条+末格入口。mode 没变时 setMode 直接返回。
    symbolsListView.setMode(isPinyinRail ? .pinyin : .symbols)
    // 去重保序: diffable snapshot item 标识重复会
    // 渲染重复/重叠行 (ai/ai bi/bi ci/ci 真机), 入口
    // 统一去重, 不靠上游每个来源都记得。
    var seenSymbols = Set<String>()
    pinyinList = pinyinList.filter {
      seenSymbols.insert($0).inserted
    }
    // 列表没变就不重刷不滚顶: 点选后同步刷新+Combine
    // 异步 sink 双来, 旧实现每次都 resetScrollToTop,
    // 列表同帧重排重叠。变化才 apply+滚顶。
    if symbolsListView.diffalbeDataSource.snapshot().itemIdentifiers != pinyinList {
      var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
      snapshot.appendSections([0])
      snapshot.appendItems(pinyinList, toSection: 0)
      symbolsListView.diffalbeDataSource.apply(snapshot, animatingDifferences: false)
      symbolsListView.resetScrollToTop()
    }
    // 边栏不高亮 (用户纠正: 从没要过): 只清残留
    // 选中态, 当前段仅靠置顶顺序, 无灰底/加粗。
    symbolsListView.setCurrentItemHighlighted(false)
  }

  // MARK: - Layout

  func setupKeyboardView() {
    backgroundColor = .clear

    constructViewHierarchy()
    activateViewConstraints()
  }

  override public func constructViewHierarchy() {
    // 添加右侧符号划动列表
    addSubview(symbolsListContainerView)

    // 添加按键
    for (rowIndex, row) in layout.itemRows.enumerated() {
      var tempRow = [KeyboardButton]()
      for (itemIndex, layoutItem) in row.enumerated() {
        var item = layoutItem
        item.insets = keyInsets
        let buttonItem = KeyboardButton(
          row: rowIndex,
          column: itemIndex,
          item: item,
          actionHandler: actionHandler,
          keyboardContext: keyboardContext,
          rimeContext: rimeContext,
          calloutContext: calloutContext,
          appearance: appearance
        )
        buttonItem.translatesAutoresizingMaskIntoConstraints = false
        addSubview(buttonItem)
        tempRow.append(buttonItem)
      }
      keyboardRows.append(tempRow)
    }
  }

  override public func activateViewConstraints() {
    // 根据 keyboardContext 获取当前布局配置
    // 注意：临时变量缓存计算属性的值，避免重复计算
    let layoutConfig = layoutConfig

    // 键盘两侧按键宽度,其余按键平分剩余宽度
    let edgeButtonWidth = keyboardLayoutProvider.smallBottomWidth(for: keyboardContext)

    // 最后一行小的系统按键宽度
    let lowerSystemButtonWidth = keyboardLayoutProvider.lowerSystemButtonWidth(for: keyboardContext)

    // 最后一行换行键 (前往, .primary) 的宽度 (第 10 轮: 与 123/中/英
    // 分开, 微信换行比 123 宽 71px, 不能同宽)。
    let lowerReturnButtonWidth = keyboardLayoutProvider.lowerReturnButtonWidth(for: keyboardContext)

    // 暂存中间部分按键，用于平分剩余宽度
    var availableItems = [KeyboardButton]()

    // 左侧符号栏约束
    staticConstraints.append(symbolsListContainerView.topAnchor.constraint(equalTo: topAnchor))
    staticConstraints.append(symbolsListContainerView.leadingAnchor.constraint(equalTo: leadingAnchor))

    for row in keyboardRows {
      for button in row {
        // 按键高度约束（高度包含 insets 部分）
        // 仿微信: 第 3 行右列是表情键 (单行高度), 换行在底行右下角,
        // 不再有跨两行的回车键, 所以每个键都加普通高度约束。
        let heightConstant = layoutConfig.rowHeight
        let buttonHeightConstraint = button.heightAnchor.constraint(equalToConstant: heightConstant)
        buttonHeightConstraint.identifier = "\(button.row)-\(button.column)-button-height"
        // 注意：必须设置高度约束的优先级，Autolayout 会根据此约束自动更新根视图的高度，否则会与系统自动添加的约束冲突，会有错误日志输出。
        buttonHeightConstraint.priority = .defaultHigh
        dynamicHeightConstraints.append(buttonHeightConstraint)

        // 按键宽度约束
        // 注意：最后一行的第一个按钮和每行最后一个按键(除最后一行)的宽度是固定的，其他按键的宽度是平分的
        if (button.column == 0 && button.row + 1 == keyboardRows.endIndex) || (button.column + 1 == row.endIndex && button.row + 1 != keyboardRows.endIndex) {
          staticConstraints.append(button.widthAnchor.constraint(equalTo: widthAnchor, multiplier: edgeWidthPercentage(providerValue: edgeButtonWidth.percentageValue!)))
        } else {
          if button.row + 1 == keyboardRows.endIndex {
            // 底行: 空格键不设宽度约束 (自适应剩余宽度); 其余系统键
            // 按 action 分宽度 (第 10 轮): 换行 (.primary) 用
            // lowerReturnButtonWidth (18%), 123/中/英用
            // lowerSystemButtonWidth (13%)。
            // 第 1 列 (符号) 在上面已拿到 edge 宽度, 不会走到这里。
            // 注意: 第 7 轮底行恢复成 5 键后, 中/英在第 3 列——
            // 旧条件 (column == 1 || 是最后一列) 只覆盖 123 和前往,
            // 中/英会没有任何宽度约束 (只剩 intrinsic 宽度, 布局不稳定),
            // 所以这里按 action 判断, 不按列号。
            if button.item.action != .space {
              let width = button.item.action.isPrimaryAction ? lowerReturnButtonWidth : lowerSystemButtonWidth
              let multiplier = button.item.action.isPrimaryAction
                ? edgeWidthPercentage(providerValue: width.percentageValue!)
                : width.percentageValue!
              staticConstraints.append(button.widthAnchor.constraint(equalTo: widthAnchor, multiplier: multiplier))
            }
          } else {
            availableItems.append(button)
          }
        }

        if button.row == 0 {
          // 首行添加按键相对视图的 top 约束
          staticConstraints.append(button.topAnchor.constraint(equalTo: topAnchor))
        } else {
          // 其他列添加相对上一行的符号约束
          // 其他行添加按键相对上一行按键的 top 约束
          let prevRowItem = keyboardRows[button.row - 1][0]
          staticConstraints.append(button.topAnchor.constraint(equalTo: prevRowItem.bottomAnchor))

          // 最后一行的第一列添加相对划动符号列的 top 约束
          if button.column == 0, button.row + 1 == keyboardRows.endIndex {
            staticConstraints.append(button.topAnchor.constraint(equalTo: symbolsListContainerView.bottomAnchor))
            staticConstraints.append(symbolsListContainerView.widthAnchor.constraint(equalTo: button.widthAnchor))
          }

          // 最后一行添加按键相对视图的 bottom 约束
          if button.row + 1 == keyboardRows.endIndex {
            staticConstraints.append(button.bottomAnchor.constraint(equalTo: bottomAnchor))
          }
        }

        // 首列按键添加相对划动符号视图的 leading 约束
        if button.column == 0, button.row + 1 == keyboardRows.endIndex {
          staticConstraints.append(button.leadingAnchor.constraint(equalTo: leadingAnchor))
        } else if button.column == 0 {
          staticConstraints.append(button.leadingAnchor.constraint(equalTo: symbolsListContainerView.trailingAnchor))
        } else {
          // 其他列按键添加相对与前一个按键的 leading 约束
          let prevItem = keyboardRows[button.row][button.column - 1]
          staticConstraints.append(button.leadingAnchor.constraint(equalTo: prevItem.trailingAnchor))

          // 最后一列按键添加相对行的 trailing 约束
          if button.column + 1 == row.endIndex {
            staticConstraints.append(button.trailingAnchor.constraint(equalTo: trailingAnchor))
          }
        }
      }
    }

    if let firstItem = availableItems.first {
      for item in availableItems.dropFirst() {
        staticConstraints.append(item.widthAnchor.constraint(equalTo: firstItem.widthAnchor))
      }
    }

    NSLayoutConstraint.activate(staticConstraints + dynamicHeightConstraints)
  }

  override public func layoutSubviews() {
    super.layoutSubviews()

    // 样式调整
    if userInterfaceStyle != keyboardContext.colorScheme {
      userInterfaceStyle = keyboardContext.colorScheme
      nonStanderStyle = appearance.nonStandardKeyboardStyle
      symbolsListView.setStyle(nonStanderStyle)
      keyboardRows.forEach { $0.forEach { $0.setNeedsLayout() }}
    }

    // 行高调整 (方向/浮动/高度档位任一变化)
    guard interfaceOrientation != keyboardContext.interfaceOrientation
      || isKeyboardFloating != keyboardContext.isKeyboardFloating
      || lastHeightScale != keyboardContext.keyboardHeightScale else { return }
    interfaceOrientation = keyboardContext.interfaceOrientation
    isKeyboardFloating = keyboardContext.isKeyboardFloating
    lastHeightScale = keyboardContext.keyboardHeightScale

    // 根据 keyboardContext 获取当前布局配置
    // 注意：临时变量缓存计算属性的值，避免重复计算
    let layoutConfig = layoutConfig
    dynamicHeightConstraints.forEach {
      $0.constant = layoutConfig.rowHeight
    }
  }
}

public extension ChineseNineGridKeyboard {
  /// 按下即反馈 (与按键 touchesBegan 同步): 列表不可滚时点选
  /// 意图无歧义, 音效/震动在按下瞬间给, 不等抬手; 可滚时按下
  /// 可能只是滚动起点, 反馈留到抬手确认选中 (shouldSelect),
  /// 免得每次滚左栏都震一下。选中动作本身仍在抬手 (didSelect):
  /// 若按下即换拼音, 滚列表的起始格会被误选且列表当场重建,
  /// 超 4 格的拼音就再也滚不到了。
  func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
    guard !symbolsListView.isContentScrollable else { return }
    let symbol = symbolsListView.diffalbeDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    actionHandler.handle(.press, on: .symbol(.init(char: symbol)))
  }

  func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
    // 不可滚时反馈已在按下 (didHighlight) 给过, 这里不重复。
    if symbolsListView.isContentScrollable {
      let symbol = symbolsListView.diffalbeDataSource.snapshot(for: indexPath.section).items[indexPath.item]
      actionHandler.handle(.press, on: .symbol(.init(char: symbol)))
    }
    return true
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: false)
    // 有引擎积压时边栏点选排到按键之后, 坐标/顶字
    // 以排空后的组字为准; 符号身份在点按当刻捕获。
    let symbol = symbolsListView.diffalbeDataSource.snapshot(for: indexPath.section).items[indexPath.item]
    rimeContext.performOrderedMainOperation { [weak self] in
      self?.sidebarDidSelect(symbol: symbol)
    }
  }

  private func sidebarDidSelect(symbol: String) {


    // 点选后左栏同帧刷新到下一音节/默认符号, 不等 userInputKey
    // 经 Combine receive(on: .main) 的异步跳 (那会晚一轮 runloop
    // 才换列表, 是抬手后慢半拍的一部分); 异步 sink 随后到达时
    // 列表相同, refreshSidebarSymbols 里直接跳过。
    defer { refreshSidebarSymbols(userInputKey: rimeContext.userInputKey) }

    // PR-10: 九键完全路由至 QiziT9Core，左栏点选直接调用 ToggleSyllableLock。
    if rimeContext.isQiziT9Active {
      if !symbol.isMatch(regex: "\\w.*") {
        if let toppedText = rimeContext.handleQiziT9ForceCommit() {
          rimeContext.resetCommitText()
          if !QiziPhraseEditorRouter.routeInsert(toppedText) {
            keyboardContext.textDocumentProxy.insertText(toppedText)
          }
        }
        rimeContext.clearQiziT9UndoHistory()
        if !QiziPhraseEditorRouter.routeInsert(symbol) {
          keyboardContext.textDocumentProxy.insertText(symbol)
        }
        return
      }

      if Int(symbol) != nil {
        rimeContext.clearQiziT9UndoHistory()
        if !QiziPhraseEditorRouter.routeInsert(symbol) {
          keyboardContext.textDocumentProxy.insertText(symbol)
        }
        rimeContext.reset()
        return
      }

      if !rimeContext.handleQiziT9ToggleSyllableByText(symbol) {
        refreshSidebarSymbols(userInputKey: rimeContext.userInputKey)
      }
      return
    }

    // 符号处理
    // 当 symbol 非字母数字，顶码上屏 (只顶引擎候选的首选; 常用语补全项只能点选, 不顶)
    if !symbol.isMatch(regex: "\\w.*") {
      if let first = rimeContext.firstEngineSuggestion {
        if !QiziPhraseEditorRouter.routeInsert(first.title) {
          keyboardContext.textDocumentProxy.insertText(first.title)
        }
        // 坏候选标记: 顶字上屏算选中首选, reset 前先定稿。
        rimeContext.noteFlaggedCandidateCommitted(word: first.title)
        // 记录器钩子 12/12: 直插文档绕过 insertTextPatch,
        // 提交账本与 commit op 在此补记。
        TestRecorder.shared.noteCommitted(first.title)
        TestRecorder.shared.recordOp(
          ["type": "commit", "source": "sidebarSymbolTop",
           "text": first.title],
          call: "sidebarDidSelect.symbolTop",
          context: rimeContext) {
          rimeContext.reset()
        }
      }
      if !QiziPhraseEditorRouter.routeInsert(symbol) {
        keyboardContext.textDocumentProxy.insertText(symbol)
      }
      return
    }

    // 数字候选字直接上屏
    if Int(symbol) != nil {
      if !QiziPhraseEditorRouter.routeInsert(symbol) {
        keyboardContext.textDocumentProxy.insertText(symbol)
      }
      TestRecorder.shared.noteCommitted(symbol)
      TestRecorder.shared.recordOp(
        ["type": "commit", "source": "sidebarDigit", "text": symbol],
        call: "sidebarDidSelect.digit",
        context: rimeContext) {
        rimeContext.reset()
      }
      return
    }

    let (offset, remainingKeys) = rimeContext.sidebarRemainder()
    let segments = RimeContext.displaySegments(
      preedit: rimeContext.rimeContext?.composition.preedit ?? "",
      candidates: rimeContext.suggestions).segments
    guard let target = RimeContext.sidebarTapTarget(
      symbol: symbol, remainingKeys: remainingKeys,
      segments: segments)
    else {
      Logger.statistics.warning("sidebar tap refused stale symbol=\(symbol) offset=\(offset) remaining='\(remainingKeys)' segments=\(segments)")
      refreshSidebarSymbols(userInputKey: rimeContext.userInputKey)
      return
    }
    let startPos = target.startPos
    let replaceCount = target.count
    Logger.statistics.warning("sidebar tap symbol=\(symbol) offset=\(offset) remaining='\(remainingKeys)' startPos=\(startPos) count=\(replaceCount)")
    let handle = rimeContext.tryHandleReplaceRemainingInputTexts(symbol, startPos: startPos, count: replaceCount)
    Logger.statistics.warning("change input text handle = \(handle)")
    if !handle {
      refreshSidebarSymbols(userInputKey: rimeContext.userInputKey)
    }
  }
}
