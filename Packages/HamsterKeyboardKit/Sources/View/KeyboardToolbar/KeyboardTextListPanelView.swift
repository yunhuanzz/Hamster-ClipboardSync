//
//  KeyboardTextListPanelView.swift
//
//  键盘内剪贴板 / 常用语二合一面板 (仿微信输入法剪贴板工具, 第 13 轮重做)。
//  顶部是 [剪贴板 | 常用语] 分段胶囊, 两页共用一个面板:
//  底是液态玻璃片浮在键盘画布上 (build190: 不要白底), 每条内容
//  一张半透明气泡卡 (透玻璃 + 发丝亮边 + 淡影, 安静的墨),
//  每条右上角 ⋮ 菜单 (剪贴板页: + 常用语 / 删除; 常用语页: 编辑 / 删除;
//  自定义弹出菜单, 字号 14——系统 UIMenu 字号改不了, 且挂在 cell 上会被
//  同步每秒一拍的 reloadData() 杀掉, 点开就自动关闭, 见 showMoreMenu)。
//  点卡片把文本输入到当前输入框 (并关闭面板); 剪贴板页保留同步状态行
//  ("11:03 同步成功" + "立即同步"药丸按钮, 不再是两行裸链接); 常用语页
//  的操作行是"+ 新增"药丸; 新增/编辑就在面板内打字 (路由见
//  QiziPhraseEditorRouter), 不再有独立管理面板。
//  第 15 轮删掉了常用语页底部的添加行 (输入框 + 粘贴 + 添加):
//  面板是盖住按键区的全屏覆盖层, 键盘按键够不着面板内的输入框
//  (按键输入只会写到宿主 App 的输入框), 输入框里根本打不出字,
//  粘贴添加也不好用, 不如不要; 添加常用语走键盘内常用语管理面板
//  或主 App 设置页 (同一条 commonPhrases 保存路径)。
//  长按剪贴板条目展开全文 (第 17 轮第 6 项, 可长按拖选一段粘贴);
//  长按常用语条目仍是删除。删除剪贴板条目走卡片右上角 ⋮ 菜单。
//  两个页面各接自己的数据与回调, 互不串味: 剪贴板页读写 clipboardHistory,
//  常用语页读写 commonPhrases; 切段只换数据源, 不重建面板。
//  所有失败静默处理, 不弹框、不阻塞打字。
//  由 KeyboardToolbarView 以覆盖层方式展示在键盘根视图上。
//

import Combine
import HamsterKit
import HamsterUIKit
import UIKit

/// 键盘内剪贴板 / 常用语面板: 分段切换 + 卡片列表 + 操作行。
class KeyboardTextListPanelView: NibLessView {
  /// 面板内的两个分段页。
  enum Page {
    case clipboard
    case phrases
  }

  /// 选中剪贴板页的一条时的回调 (由调用方把文本输入到输入框并关闭面板)。
  var onSelectClipboardText: ((String) -> Void)?
  /// 点剪贴板卡片内的提取条目 (链接 / 验证码) 时的回调 (只粘贴该部分),
  /// 由调用方把该部分输入到输入框并关闭面板 (第 17 轮第 6 项)。
  var onSelectExtractedItem: ((String) -> Void)?
  /// 长按剪贴板页的一条时的回调 (由调用方打开全文展开视图; 第 17 轮第 6 项)。
  /// 长按不再是删除 (删除仍在卡片右上角 ⋮ 菜单里)。
  var onExpandClipboardItem: ((String) -> Void)?
  /// 剪贴板页删一条时的回调 (由调用方从存储中删除并刷新列表, 面板保持打开)。
  var onDeleteClipboardItem: ((Int, String) -> Void)?
  /// 剪贴板页 ⋮→+ 常用语时的回调 (由调用方把文本加入 commonPhrases 并刷新列表)。
  var onAddClipboardToPhrases: ((String) -> Void)?
  /// 选中常用语页的一条时的回调 (由调用方把文本输入到输入框并关闭面板)。
  var onSelectPhrase: ((String) -> Void)?
  /// 常用语页删一条时的回调 (由调用方从存储中删除并刷新列表, 面板保持打开)。
  var onDeletePhrase: ((Int, String) -> Void)?
  /// 常用语页内联编辑保存 (下标 nil = 新增): 由调用方写
  /// App Group commonPhrases 并刷新列表。编辑就在本面板里,
  /// 不再有「管理常用语」入口/独立面板 (2026-12-24 用户定)。
  var onSavePhrase: ((Int?, String) -> Void)?
  /// 进/出编辑态: 调用方据此把面板缩成顶部编辑条并露出按键区
  /// (面板全屏盖住按键就没法打字, 这是旧版只能粘贴的根因)。
  var onEditingChanged: ((Bool) -> Void)?
  /// 候选镜像行的数据源 (调用方注入): 编辑态面板盖住工具栏
  /// 候选栏, 这里订阅同一份 suggestions 镜像显示、点选同路。
  weak var rimeContext: RimeContext?
  /// 关闭按钮回调
  var onClose: (() -> Void)?
  /// 点"立即同步"时的回调 (仅剪贴板页使用)
  var onSyncNow: (() -> Void)?
  /// 同步完成时的回调 (仅剪贴板页使用, 供调用方刷新列表)
  var onSyncFinished: (() -> Void)?

  /// 当前显示的分段页。
  private var currentPage: Page
  private var clipboardItems: [String] = []
  private var phraseItems: [String] = []

  /// 自定义 ⋮ 弹出菜单与点外收掉的透明遮罩 (挂在面板上, 不是 cell 里,
  /// 所以列表 reloadData() 关不掉它——第 17 轮反馈修)。
  private var moreMenuView: KeyboardTextListMoreMenuView?
  private var moreMenuDismissOverlay: UIButton?
  private weak var moreMenuAnchorCell: KeyboardTextListCardCell?

  /// 当前页的数据源 (切段时换, 回调按页分流, 不会串味)。
  private var currentItems: [String] {
    switch currentPage {
    case .clipboard: return clipboardItems
    case .phrases: return phraseItems
    }
  }

  /// 调用方是否打开了同步状态行 (仅剪贴板页显示; 默认不开)。
  private var isSyncRowEnabled = false

  /// 覆盖式面板底色: 调用方 (KeyboardToolbarView) 传入与键盘本体一致的不透明颜色;
  /// 默认用系统键盘标准底色 (浅色 #D5D6DD / 深色 #2C2C2C, 不透明)。
  /// 注意: 不能用 .clear——第 3 轮的透明修法是错的, 面板是全屏覆盖层,
  /// 透明底会让键盘按键从列表后面透出来。
  var panelBackgroundColor: UIColor = QiziIcons.canvas {
    didSet {
      backgroundColor = QiziIcons.canvas  // 与键盘本体同一画布色, 整面即键盘 (预览 B), 无内缩白片
      tableView.backgroundColor = .clear
    }
  }

  /// 顶部 [剪贴板 | 常用语] 分段切换: 自绘玻璃胶囊 +
  /// 选中滑块 (与布局气泡同一选中语言, apple_design
  /// segmented-controls + liquid-glass 只用浮层;
  /// ui_ux_pro_max 触控目标 >=44pt 高含内边距)。
  private lazy var segmentedControl: QiziSegmentedControl = {
    let control = QiziSegmentedControl(
      items: ["剪贴板", "常用语"],
      selectedIndex: self.currentPage == .clipboard ? 0 : 1)
    control.translatesAutoresizingMaskIntoConstraints = false
    control.onChange = { [weak self] _ in self?.segmentChanged() }
    return control
  }()

  /// 左上角 ⌃ 收起按钮 = 关闭面板 (与功能菜单面板的 ⌃ 收起同一套入口)。
  private lazy var closeButton: UIButton = {
    let button = UIButton(type: .system)
    button.setImage(QiziIcons.image(QiziIcons.collapseUp, size: 18), for: .normal)
    button.tintColor = QiziIcons.ink2
    QiziGlass.styleBubbleCard(button, cornerRadius: 17)
    button.accessibilityLabel = "关闭"
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
    return button
  }()

  /// 同步状态文字 (仅剪贴板页使用): 显示最近一次同步结果, 如 "11:03 同步成功"。
  private lazy var statusLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 12)
    label.textColor = QiziIcons.ink3
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 立即同步药丸按钮 (仅剪贴板页使用): 手动触发一次同步, 跳过 0.5 秒节流。
  private lazy var syncNowButton: UIButton = {
    let button = Self.makePillButton(title: "立即同步")
    button.addTarget(self, action: #selector(syncNowTapped), for: .touchUpInside)
    return button
  }()

  /// 常用语页的操作行提示 (仅常用语页使用)。
  private lazy var phrasesHintLabel: UILabel = {
    let label = UILabel()
    label.text = "点 + 新增, ⋮ 可编辑、删除"
    label.font = .systemFont(ofSize: 12)
    label.textColor = QiziIcons.ink3
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 新增常用语药丸按钮 (仅常用语页): 面板内直接进编辑态打字。
  private lazy var addButton: UIButton = {
    let button = Self.makePillButton(title: "+ 新增")
    button.addTarget(self, action: #selector(addTapped), for: .touchUpInside)
    return button
  }()

  /// 操作行容器: 剪贴板页放同步状态 + 立即同步, 常用语页放提示 + 新增。
  /// 剪贴板页未启用同步行时高度为 0, 不占位置。
  private lazy var actionRowView: UIView = {
    let view = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.isHidden = true
    return view
  }()

  private var actionRowHeightConstraint: NSLayoutConstraint?

  private lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .plain)
    tableView.translatesAutoresizingMaskIntoConstraints = false
    tableView.dataSource = self
    tableView.delegate = self
    tableView.rowHeight = UITableView.automaticDimension
    tableView.estimatedRowHeight = 64
    // 卡片之间用 cell 内的留白分隔, 不用系统分割线。
    tableView.separatorStyle = .none
    tableView.showsVerticalScrollIndicator = false
    tableView.contentInset = UIEdgeInsets(top: 2, left: 0, bottom: 14, right: 0)
    // 不透明: 面板本身已是不透明底色, 列表用同一颜色, 按键透不出来;
    // 深色模式下是深灰, 不是纯黑, 不会出现黑斑。
    tableView.backgroundColor = .clear
    tableView.register(KeyboardTextListCardCell.self, forCellReuseIdentifier: "TextListCardCell")
    return tableView
  }()

  private lazy var emptyLabel: UILabel = {
    let label = UILabel()
    label.text = "暂无内容"
    label.font = .systemFont(ofSize: 15, weight: .medium)
    label.textColor = QiziIcons.ink2
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var emptyHintLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 13)
    label.textColor = QiziIcons.ink3
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 空态图标泡: 与卡片左上角同一圆泡语言, 空面板也不裸。
  private lazy var emptyIconBubble: UIView = {
    let bubble = UIView()
    bubble.backgroundColor = QiziIcons.capsuleBackground
    bubble.layer.cornerRadius = 28
    bubble.layer.cornerCurve = .continuous
    bubble.translatesAutoresizingMaskIntoConstraints = false
    bubble.widthAnchor.constraint(equalToConstant: 56).isActive = true
    bubble.heightAnchor.constraint(equalToConstant: 56).isActive = true
    bubble.addSubview(emptyIconView)
    NSLayoutConstraint.activate([
      emptyIconView.centerXAnchor.constraint(equalTo: bubble.centerXAnchor),
      emptyIconView.centerYAnchor.constraint(equalTo: bubble.centerYAnchor),
    ])
    return bubble
  }()

  private lazy var emptyIconView: UIImageView = {
    let imageView = UIImageView()
    imageView.tintColor = QiziIcons.ink3
    imageView.contentMode = .scaleAspectFit
    imageView.translatesAutoresizingMaskIntoConstraints = false
    return imageView
  }()

  private lazy var emptyStackView: UIStackView = {
    let stack = UIStackView(arrangedSubviews: [emptyIconBubble, emptyLabel, emptyHintLabel])
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 8
    stack.setCustomSpacing(12, after: emptyIconBubble)
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  /// 气泡药丸按钮 (同步行 / 管理行共用): 半透明泡 + 发丝亮边,
  /// 与卡片同一材质语言, 不用彩色。
  private static func makePillButton(title: String) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.setTitleColor(QiziIcons.ink, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
    QiziGlass.styleBubbleCard(button, cornerRadius: 14)
    button.contentEdgeInsets = UIEdgeInsets(top: 5, left: 13, bottom: 5, right: 13)
    button.translatesAutoresizingMaskIntoConstraints = false
    return button
  }

  init(initialPage: Page = .clipboard) {
    currentPage = initialPage
    super.init(frame: .zero)
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
    updateActionRow()

    let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
    longPress.minimumPressDuration = 0.35
    tableView.addGestureRecognizer(longPress)

    NotificationCenter.default.addObserver(
      self, selector: #selector(syncDidFinish),
      name: ClipboardSyncService.didFinishNotification, object: nil)
  }

  deinit {
    QiziPhraseEditorRouter.end(owner: routerOwner)
    NotificationCenter.default.removeObserver(self)
  }

  override func constructViewHierarchy() {
    // 预览 B: 面板整面就是键盘画布 (canvas 色铺满,
    // 无内缩 8pt 玻璃片/白底边), 内容用玻璃气泡卡
    // 浮在画布上。旧 installGlassPanelBackground 内缩
    // 圆角片盖在键盘上正是用户说的「覆盖感」。
    backgroundColor = QiziIcons.canvas
    addSubview(closeButton)
    addSubview(segmentedControl)
    actionRowView.addSubview(statusLabel)
    actionRowView.addSubview(syncNowButton)
    actionRowView.addSubview(phrasesHintLabel)
    actionRowView.addSubview(addButton)
    addSubview(actionRowView)
    addSubview(tableView)
    addSubview(emptyStackView)
    addSubview(editorBarView)
    addSubview(editorCandidateRowView)
  }

  override func activateViewConstraints() {
    actionRowHeightConstraint = actionRowView.heightAnchor.constraint(equalToConstant: 0)
    NSLayoutConstraint.activate([
      // 顶栏整体下移一点 (用户反馈贴顶), 分段条加高
      // 到 36pt 触控更稳。
      closeButton.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 14),
      closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
      closeButton.widthAnchor.constraint(equalToConstant: 34),
      closeButton.heightAnchor.constraint(equalToConstant: 34),

      segmentedControl.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
      segmentedControl.centerXAnchor.constraint(equalTo: centerXAnchor),
      segmentedControl.widthAnchor.constraint(equalToConstant: 216),
      segmentedControl.heightAnchor.constraint(equalToConstant: 36),

      actionRowView.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 4),
      actionRowView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      actionRowView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      actionRowHeightConstraint!,

      statusLabel.leadingAnchor.constraint(equalTo: actionRowView.leadingAnchor),
      statusLabel.centerYAnchor.constraint(equalTo: actionRowView.centerYAnchor),
      statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: syncNowButton.leadingAnchor, constant: -8),

      syncNowButton.trailingAnchor.constraint(equalTo: actionRowView.trailingAnchor),
      syncNowButton.centerYAnchor.constraint(equalTo: actionRowView.centerYAnchor),

      phrasesHintLabel.leadingAnchor.constraint(equalTo: actionRowView.leadingAnchor),
      phrasesHintLabel.centerYAnchor.constraint(equalTo: actionRowView.centerYAnchor),
      phrasesHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: addButton.leadingAnchor, constant: -8),

      addButton.trailingAnchor.constraint(equalTo: actionRowView.trailingAnchor),
      addButton.centerYAnchor.constraint(equalTo: actionRowView.centerYAnchor),

      tableView.topAnchor.constraint(equalTo: actionRowView.bottomAnchor, constant: 8),
      tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
      tableView.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -8),

      editorBarView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 8),
      editorBarView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      editorBarView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      editorBarView.heightAnchor.constraint(equalToConstant: 48),

      editorCandidateRowView.topAnchor.constraint(equalTo: editorBarView.bottomAnchor, constant: 4),
      editorCandidateRowView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      editorCandidateRowView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      editorCandidateRowView.heightAnchor.constraint(equalToConstant: 48),

      emptyStackView.centerXAnchor.constraint(equalTo: centerXAnchor),
      emptyStackView.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
      emptyStackView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 32),
      emptyStackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32),
    ])
  }

  override func setupAppearance() {
    // 不透明: 面板是盖在键盘根视图上的全屏覆盖层, 必须用与键盘本体一致的
    // 不透明底色, 否则按键会从列表后面透出来 (第 3 轮改成 .clear 是错的)。
    // 深色模式下底色是深灰 (#2C2C2C), 不是纯黑, 所以不会再出现黑斑。
    backgroundColor = QiziIcons.canvas  // 与键盘本体同一画布色, 整面即键盘 (预览 B), 无内缩白片
  }

  /// 刷新两页内容 (调用方从共享 UserDefaults 重读后传入)。
  func reload(clipboardItems: [String], phrases: [String]) {
    self.clipboardItems = clipboardItems
    phraseItems = phrases
    reloadCurrentPage()
  }

  /// 刷新当前页的列表与空态 (切段 / 数据变化时调用)。
  private var lastRenderedPage: Page?
  private var lastRenderedItems: [String]?

  private func reloadCurrentPage() {
    emptyLabel.text = currentPage == .clipboard ? "暂无剪贴板内容" : "暂无常用语"
    emptyHintLabel.text = currentPage == .clipboard
      ? "复制内容后会出现在这里" : "点「+ 新增」添加, 直接用键盘打字"
    emptyIconView.image = QiziIcons.image(
      currentPage == .clipboard ? QiziIcons.clipboardLine : QiziIcons.phrasesLine, size: 26)
    // 编辑态面板缩成顶部编辑条、按键区露出: 空态必须
    // 一直藏着。同步每秒一拍会经 onSyncFinished 走到
    // 这里刷新, 只按数据判空会把 beginPhraseEditing
    // 藏掉的空态重新显示, 浮在按键上 (2026-12-26
    // 真机: 常用语为空点新增, 暂无常用语盖住按键)。
    // 剪贴板页同路: 编辑中 currentPage 恒为常用语,
    // 出编辑态 isPhraseEditing 已先置 false 再刷新,
    // 空态照常回来。
    emptyStackView.isHidden = isPhraseEditing || !currentItems.isEmpty
    // 同步每秒一拍都会走到这里: 数据没变就别 reloadData,
    // 否则 cell 每秒被重建复用, ⋮ 菜单打开期间锚点 cell
    // 可能已代表另一行, 删除按 cell 反查就会静默失效。
    if lastRenderedPage == currentPage, lastRenderedItems == currentItems {
      return
    }
    lastRenderedPage = currentPage
    lastRenderedItems = currentItems
    tableView.reloadData()
  }

  /// 按当前页配置操作行:
  /// 剪贴板页显示同步状态 + 立即同步 (未启用同步行时整行隐藏);
  /// 常用语页显示提示 + 新增。
  private func updateActionRow() {
    switch currentPage {
    case .clipboard:
      statusLabel.isHidden = false
      syncNowButton.isHidden = false
      phrasesHintLabel.isHidden = true
      addButton.isHidden = true
      actionRowView.isHidden = !isSyncRowEnabled
      actionRowHeightConstraint?.constant = isSyncRowEnabled ? 28 : 0
    case .phrases:
      statusLabel.isHidden = true
      syncNowButton.isHidden = true
      phrasesHintLabel.isHidden = false
      addButton.isHidden = false
      actionRowView.isHidden = false
      actionRowHeightConstraint?.constant = 28
    }
  }

  /// 显示同步状态行 (仅剪贴板页调用): 左侧最近一次同步结果, 右侧"立即同步"药丸按钮。
  func showSyncRow(statusText: String) {
    isSyncRowEnabled = true
    updateActionRow()
    setStatusText(statusText)
  }

  /// 更新同步状态文字 (同步完成通知到达时调用)。
  func setStatusText(_ text: String) {
    statusLabel.text = text.isEmpty ? "未同步过" : text
  }

  @objc private func closeTapped() {
    endPhraseEditing(save: false)
    onClose?()
  }

  @objc private func syncNowTapped() {
    onSyncNow?()
  }

  @objc private func addTapped() {
    beginPhraseEditing(index: nil)
  }

  @objc private func segmentChanged() {
    endPhraseEditing(save: false)
    dismissMoreMenu()
    currentPage = segmentedControl.selectedSegmentIndex == 0 ? .clipboard : .phrases
    updateActionRow()
    reloadCurrentPage()
  }

  /// 点卡片 / ⋮→粘贴的公共入口: 按当前页分流到各自的选中回调。
  private func selectItem(at row: Int) {
    let items = currentItems
    guard items.indices.contains(row) else { return }
    switch currentPage {
    case .clipboard:
      onSelectClipboardText?(items[row])
    case .phrases:
      onSelectPhrase?(items[row])
    }
  }

  /// ⋮ 菜单点下时按当前 cell 反查行号: 列表在菜单打开期间被同步刷新重排过
  /// 也能拿到最新行号; 再用建菜单时记下的文本比对一次, 对不上就什么都不做
  /// (宁可不执行, 也不对错一条——剪贴板里可能有重复文本)。
  private func resolveRow(capturedRow: Int, expectedText: String) -> Int? {
    // 不按 cell 反查: 同步刷新 reloadData 后 cell 会被复用到
    // 别的行, indexPath(for:) 拿到的行文本对不上就静默不删
    // (真机: 上边条目点删除没反应)。按建菜单时捕获的行+文本
    // 定位: 原行文本还在就用原行 (重复文本删对那条), 被同步
    // 重排挤走就按文本找现位置, 找不到才放弃。
    let items = currentItems
    if items.indices.contains(capturedRow), items[capturedRow] == expectedText {
      return capturedRow
    }
    return items.firstIndex(of: expectedText)
  }

  /// 点卡片右上角 ⋮: 弹出自定义菜单 (第 17 轮反馈修, 替代系统 UIMenu)。
  /// 换掉的原因: 系统菜单挂在 cell 的按钮上, 同步每秒一拍的
  /// reloadData() 会重建 cell、把菜单一起杀掉, 点开就自动关闭;
  /// 自定义菜单挂在面板上 (不是 cell 的一部分), 列表刷新也关不掉它,
  /// 而且字号能自己定 (14pt, 系统菜单改不了字号)。
  /// 剪贴板页: [+ 常用语, 删除] (粘贴没必要——点卡片就是粘贴);
  /// 常用语页: [编辑, 删除] (粘贴同样没必要)。
  /// 行号不在建菜单时定死, 点下时按 cell 反查最新行号 (见 resolveRow)。
  private func showMoreMenu(for cell: KeyboardTextListCardCell, row capturedRow: Int, text: String) {
    // 同一行的菜单已开着: 再点 ⋮ 就收掉 (开关)。
    if moreMenuView != nil, moreMenuAnchorCell === cell {
      dismissMoreMenu()
      return
    }
    dismissMoreMenu()
    let rows: [KeyboardTextListMoreMenuView.Row]
    switch currentPage {
    case .clipboard:
      rows = [
        .init(title: "+ 常用语", systemImageName: QiziIcons.plus, isDestructive: false) { [weak self] in
          guard let self else { return }
          self.dismissMoreMenu()
          guard self.resolveRow(capturedRow: capturedRow, expectedText: text) != nil else { return }
          self.onAddClipboardToPhrases?(text)
        },
        .init(title: "删除", systemImageName: QiziIcons.trash, isDestructive: true) { [weak self] in
          guard let self else { return }
          self.dismissMoreMenu()
          guard let row = self.resolveRow(capturedRow: capturedRow, expectedText: text) else { return }
          self.onDeleteClipboardItem?(row, text)
        },
      ]
    case .phrases:
      rows = [
        .init(title: "编辑", systemImageName: QiziIcons.pencil, isDestructive: false) { [weak self] in
          guard let self else { return }
          self.dismissMoreMenu()
          guard let row = self.resolveRow(capturedRow: capturedRow, expectedText: text) else { return }
          self.beginPhraseEditing(index: row)
        },
        .init(title: "删除", systemImageName: QiziIcons.trash, isDestructive: true) { [weak self] in
          guard let self else { return }
          self.dismissMoreMenu()
          guard let row = self.resolveRow(capturedRow: capturedRow, expectedText: text) else { return }
          self.onDeletePhrase?(row, text)
        },
      ]
    }
    // 点外收掉的透明遮罩 (盖住整个面板, 在菜单下面)。
    let overlay = UIButton(type: .custom)
    overlay.backgroundColor = .clear
    overlay.translatesAutoresizingMaskIntoConstraints = false
    overlay.addTarget(self, action: #selector(dismissMoreMenu), for: .touchUpInside)
    addSubview(overlay)
    overlay.fillSuperview()
    moreMenuDismissOverlay = overlay
    // 菜单: 宽 180, 贴在 ⋮ 按钮右下角; 下面不够就翻到按钮上面。
    let menu = KeyboardTextListMoreMenuView(rows: rows)
    addSubview(menu)
    let menuWidth: CGFloat = 180
    let menuHeight = CGFloat(rows.count * 40 + 12)
    let buttonFrame = cell.moreButton.convert(cell.moreButton.bounds, to: self)
    var x = buttonFrame.maxX - menuWidth
    x = max(12, min(x, bounds.width - menuWidth - 12))
    var y = buttonFrame.maxY + 6
    if y + menuHeight > bounds.height - 12 {
      y = buttonFrame.minY - 6 - menuHeight
    }
    y = max(12, y)
    NSLayoutConstraint.activate([
      menu.leadingAnchor.constraint(equalTo: leadingAnchor, constant: x),
      menu.topAnchor.constraint(equalTo: topAnchor, constant: y),
      menu.widthAnchor.constraint(equalToConstant: menuWidth),
    ])
    moreMenuView = menu
    moreMenuAnchorCell = cell
  }

  /// 收掉自定义 ⋮ 菜单 (点外 / 点选项 / 切段时调)。
  @objc private func dismissMoreMenu() {
    moreMenuView?.removeFromSuperview()
    moreMenuView = nil
    moreMenuDismissOverlay?.removeFromSuperview()
    moreMenuDismissOverlay = nil
    moreMenuAnchorCell = nil
  }

  /// 同步完成: 刷新状态文字, 并通知调用方刷新列表 (下载的新内容可能已写入剪贴板)。
  /// 注意: 不再像旧版那样"操作行隐藏时直接 return"——面板现在同时管两页,
  /// 常用语页开着时同步完成也要刷新剪贴板数据, 否则切回剪贴板页看到的是旧列表。
  @objc private func syncDidFinish() {
    setStatusText(UserDefaults.hamster.clipboardSyncLastStatusText)
    onSyncFinished?()
  }


  // MARK: - 常用语内联编辑 (面板内新增/编辑, 键盘打字路由进来)

  /// 编辑态: editingTarget nil = 新增, 非 nil = 改该条。
  private(set) var isPhraseEditing = false
  private var editingTarget: Int?
  private var editorText = ""
  private let routerOwner = UUID()
  private var editorCancellables: [AnyCancellable] = []
  private var editorCursorTimer: Timer?
  /// 圆角主题色光标条 (不用 ▍ 字符): 位置随文字宽度走,
  /// 呼吸式淡入淡出, 与系统光标同语言。
  private lazy var editorCursorView: UIView = {
    let view = UIView()
    view.backgroundColor = QiziIcons.selectedTintIcon
    view.layer.cornerRadius = 1.25
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()
  private var editorCursorLeadingConstraint: NSLayoutConstraint?
  private weak var editorFieldBubble: UIView?

  private lazy var editorFieldLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 16)
    label.textColor = QiziIcons.ink
    label.numberOfLines = 1
    label.lineBreakMode = .byTruncatingHead
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var editorSaveButton: UIButton = {
    let button = Self.makePillButton(title: "保存")
    button.addTarget(self, action: #selector(editorSaveTapped), for: .touchUpInside)
    return button
  }()

  /// 编辑条: 输入框气泡 (自绘文字+闪烁光标, 不用
  /// UITextField——键盘扩展里它抢不到本键盘按键, 还会
  /// 招系统键盘) + 保存/取消 (粘贴键已删, 2026-12-24)。
  private lazy var editorBarView: UIView = {
    let bar = UIView()
    bar.isHidden = true
    bar.translatesAutoresizingMaskIntoConstraints = false
    let fieldBubble = UIView()
    QiziGlass.styleBubbleCard(fieldBubble, cornerRadius: 19)
    fieldBubble.translatesAutoresizingMaskIntoConstraints = false
    fieldBubble.addSubview(editorFieldLabel)
    fieldBubble.addSubview(editorCursorView)
    editorFieldBubble = fieldBubble
    let cancelButton = Self.makePillButton(title: "取消")
    cancelButton.addTarget(self, action: #selector(editorCancelTapped), for: .touchUpInside)
    bar.addSubview(fieldBubble)
    bar.addSubview(editorSaveButton)
    bar.addSubview(cancelButton)
    NSLayoutConstraint.activate([
      fieldBubble.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
      fieldBubble.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      fieldBubble.heightAnchor.constraint(equalToConstant: 40),
      editorFieldLabel.leadingAnchor.constraint(equalTo: fieldBubble.leadingAnchor, constant: 14),
      editorFieldLabel.trailingAnchor.constraint(equalTo: fieldBubble.trailingAnchor, constant: -10),
      editorFieldLabel.centerYAnchor.constraint(equalTo: fieldBubble.centerYAnchor),
      editorCursorView.widthAnchor.constraint(equalToConstant: 2.5),
      editorCursorView.heightAnchor.constraint(equalToConstant: 20),
      editorCursorView.centerYAnchor.constraint(equalTo: fieldBubble.centerYAnchor),
      editorSaveButton.leadingAnchor.constraint(equalTo: fieldBubble.trailingAnchor, constant: 8),
      editorSaveButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      cancelButton.leadingAnchor.constraint(equalTo: editorSaveButton.trailingAnchor, constant: 8),
      cancelButton.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
      cancelButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
    ])
    return bar
  }()

  private lazy var editorPinyinLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 14, weight: .medium)
    label.textColor = QiziIcons.ink3
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var editorCandidateStack: UIStackView = {
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.spacing = 2
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  /// 候选行与平时打字完全同款 (2026-12-24 用户定):
  /// 上拼音行 (t9 还原拼音, 不是原始数字串), 下候选
  /// 纯文字横滑, 首选胶囊+加粗, 其余无气泡。点选走
  /// selectCandidate 同一路 (提交经路由进编辑框)。
  private lazy var editorCandidateRowView: UIView = {
    let row = UIView()
    row.isHidden = true
    row.translatesAutoresizingMaskIntoConstraints = false
    let scroll = UIScrollView()
    scroll.showsHorizontalScrollIndicator = false
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(editorCandidateStack)
    row.addSubview(editorPinyinLabel)
    row.addSubview(scroll)
    NSLayoutConstraint.activate([
      editorPinyinLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
      editorPinyinLabel.topAnchor.constraint(equalTo: row.topAnchor),
      editorPinyinLabel.heightAnchor.constraint(equalToConstant: 17),
      editorPinyinLabel.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
      scroll.leadingAnchor.constraint(equalTo: row.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: row.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: editorPinyinLabel.bottomAnchor),
      scroll.bottomAnchor.constraint(equalTo: row.bottomAnchor),
      editorCandidateStack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
      editorCandidateStack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
      editorCandidateStack.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
      editorCandidateStack.heightAnchor.constraint(equalTo: scroll.heightAnchor),
    ])
    return row
  }()

  /// 进编辑态 (+ 新增 / ⋮ 编辑共用): 路由开启后本键盘上屏
  /// 全进编辑框; 面板缩高露按键由调用方 onEditingChanged 做。
  func beginPhraseEditing(index: Int?) {
    if let index, !phraseItems.indices.contains(index) { return }
    editingTarget = index
    editorText = index.map { phraseItems[$0] } ?? ""
    isPhraseEditing = true
    dismissMoreMenu()
    closeButton.isHidden = true
    segmentedControl.isHidden = true
    actionRowView.isHidden = true
    tableView.isHidden = true
    emptyStackView.isHidden = true
    editorBarView.isHidden = false
    editorCandidateRowView.isHidden = false
    QiziPhraseEditorRouter.begin(owner: routerOwner, insert: { [weak self] text in
      guard let self, self.isPhraseEditing else { return }
      self.editorText += text
      self.updateEditorField()
    }, delete: { [weak self] in
      guard let self, self.isPhraseEditing, !self.editorText.isEmpty else { return }
      self.editorText.removeLast()
      self.updateEditorField()
    }, replaceWord: { [weak self] text in
      guard let self, self.isPhraseEditing else { return }
      while let last = self.editorText.last, last.isLetter || last == "'" {
        self.editorText.removeLast()
      }
      self.editorText += text
      self.updateEditorField()
    })
    editorCancellables.removeAll()
    if let rimeContext {
      rimeContext.$suggestions
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.updateEditorCandidates() }
        .store(in: &editorCancellables)
      rimeContext.userInputKeyPublished
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.updateEditorCandidates() }
        .store(in: &editorCancellables)
    }
    if editorCursorLeadingConstraint == nil,
       let bubble = editorFieldBubble {
      editorCursorLeadingConstraint = editorCursorView.leadingAnchor
        .constraint(equalTo: bubble.leadingAnchor, constant: 14)
      editorCursorLeadingConstraint?.isActive = true
    }
    editorCursorView.alpha = 1
    editorCursorTimer?.invalidate()
    editorCursorTimer = Timer.scheduledTimer(
      withTimeInterval: 0.53, repeats: true) { [weak self] _ in
      guard let self, self.isPhraseEditing else { return }
      UIView.animate(withDuration: 0.25) {
        self.editorCursorView.alpha =
          self.editorCursorView.alpha > 0.5 ? 0 : 1
      }
    }
    updateEditorField()
    updateEditorCandidates()
    onEditingChanged?(true)
  }

  /// 出编辑态 (保存/取消/关面板/切段共用): 先关路由再恢复
  /// 界面, 保存回调最后发 (调用方写存储+刷新列表)。
  func endPhraseEditing(save: Bool) {
    guard isPhraseEditing else { return }
    let target = editingTarget
    let text = editorText.trimmingCharacters(in: .whitespacesAndNewlines)
    isPhraseEditing = false
    editingTarget = nil
    editorText = ""
    QiziPhraseEditorRouter.end(owner: routerOwner)
    editorCursorTimer?.invalidate()
    editorCursorTimer = nil
    editorCancellables.removeAll()
    editorBarView.isHidden = true
    editorCandidateRowView.isHidden = true
    closeButton.isHidden = false
    segmentedControl.isHidden = false
    tableView.isHidden = false
    updateActionRow()
    reloadCurrentPage()
    onEditingChanged?(false)
    if save, !text.isEmpty {
      onSavePhrase?(target, text)
    }
  }

  private func updateEditorField() {
    // 无占位字: 空框只有圆角主题色光标条呼吸闪烁。
    let shown = editorText.replacingOccurrences(of: "\n", with: "↵")
    editorFieldLabel.text = shown
    let textWidth = (shown as NSString).size(
      withAttributes: [.font: UIFont.systemFont(ofSize: 16)]).width
    let bubbleWidth = editorFieldBubble?.bounds.width ?? 0
    let maxX = bubbleWidth > 0 ? bubbleWidth - 16 : textWidth + 16
    editorCursorLeadingConstraint?.constant =
      min(14 + textWidth + 2, maxX)
    editorSaveButton.isEnabled =
      !editorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    editorSaveButton.alpha = editorSaveButton.isEnabled ? 1 : 0.45
  }

  private func updateEditorCandidates() {
    guard isPhraseEditing else { return }
    let input = rimeContext?.userInputKey ?? ""
    // 拼音行与正常栏同口径: 九键还原拼音 (que'shi),
    // 不是原始数字串 (783744); 26 键即输入本身。
    let phonetic = rimeContext?.t9UserInputKey ?? ""
    editorPinyinLabel.text = input.isEmpty ? "" : phonetic
    editorCandidateStack.arrangedSubviews.forEach {
      editorCandidateStack.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    let suggestions = Array((rimeContext?.suggestions ?? []).prefix(12))
    if suggestions.isEmpty {
      if !input.isEmpty {
        let hint = UILabel()
        hint.text = "…"
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = QiziIcons.ink3
        editorCandidateStack.addArrangedSubview(hint)
      }
      return
    }
    for (index, suggestion) in suggestions.enumerated() {
      // 与正常候选同款: 纯文字无气泡, 首选胶囊底+
      // semibold+主题字色, 其余 regular 墨色, 字号 20。
      let button = UIButton(type: .custom)
      let isFirst = index == 0
      button.setTitle(suggestion.text, for: .normal)
      button.setTitleColor(
        isFirst ? QiziIcons.selectedTintIcon : QiziIcons.ink,
        for: .normal)
      button.titleLabel?.font = .systemFont(
        ofSize: 20, weight: isFirst ? .semibold : .regular)
      button.contentEdgeInsets = UIEdgeInsets(
        top: 2, left: 10, bottom: 2, right: 10)
      if isFirst {
        button.backgroundColor = QiziIcons.selectedTintBackground
        button.layer.cornerRadius = 15
        button.layer.cornerCurve = .continuous
        button.clipsToBounds = true
      }
      button.tag = index
      button.addTarget(self, action: #selector(editorCandidateTapped(_:)), for: .touchUpInside)
      editorCandidateStack.addArrangedSubview(button)
    }
  }

  @objc private func editorCandidateTapped(_ sender: UIButton) {
    rimeContext?.selectCandidate(index: sender.tag)
  }

  @objc private func editorSaveTapped() { endPhraseEditing(save: true) }
  @objc private func editorCancelTapped() { endPhraseEditing(save: false) }

  /// 长按滑选浮层 (剪贴板/常用语同类): 长按条目自动
  /// 拆逐字格, 滑动连选, 松手上屏选中文字 (视频同款)。
  private var slideSelectView: QiziSlideSelectView?

  /// 两段式滑选 (2026-12-24 用户定): 长按松手只进
  /// 滑选模式不上屏; 之后按住滑动选字, 松手才上屏。
  /// 滑选模式里点空白 (预览区) 退出不选。
  @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began else { return }
    guard slideSelectView == nil else { return }
    let point = gesture.location(in: tableView)
    guard let indexPath = tableView.indexPathForRow(at: point),
          currentItems.indices.contains(indexPath.row) else { return }
    let text = currentItems[indexPath.row]
    guard !text.isEmpty else { return }
    tableView.isScrollEnabled = false
    let overlay = QiziSlideSelectView(text: text)
    overlay.frame = bounds
    overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    overlay.isUserInteractionEnabled = true
    let pan = UIPanGestureRecognizer(
      target: self, action: #selector(handleSlideSelectPan(_:)))
    overlay.addGestureRecognizer(pan)
    let tap = UITapGestureRecognizer(
      target: self, action: #selector(handleSlideSelectTap(_:)))
    overlay.addGestureRecognizer(tap)
    addSubview(overlay)
    slideSelectView = overlay
  }

  @objc private func handleSlideSelectPan(_ gesture: UIPanGestureRecognizer) {
    guard let overlay = slideSelectView else { return }
    switch gesture.state {
    case .began:
      overlay.resetSelection()
      overlay.updateSelection(at: gesture.location(in: overlay))
    case .changed:
      overlay.updateSelection(at: gesture.location(in: overlay))
    case .ended:
      let selected = overlay.selectedText
      dismissSlideSelect()
      guard !selected.isEmpty else { return }
      switch currentPage {
      case .clipboard: onSelectClipboardText?(selected)
      case .phrases: onSelectPhrase?(selected)
      }
    case .cancelled, .failed:
      dismissSlideSelect()
    default:
      break
    }
  }

  @objc private func handleSlideSelectTap(_ gesture: UITapGestureRecognizer) {
    // 点顶部预览区 = 退出滑选不上屏; 点字格不退出
    // (选字走按住滑动, 防误触整段上屏)。
    guard let overlay = slideSelectView,
          gesture.location(in: overlay).y < 64 else { return }
    dismissSlideSelect()
  }

  private func dismissSlideSelect() {
    slideSelectView?.removeFromSuperview()
    slideSelectView = nil
    tableView.isScrollEnabled = true
  }
}

extension KeyboardTextListPanelView: UITableViewDataSource {
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    currentItems.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "TextListCardCell", for: indexPath)
    guard let cardCell = cell as? KeyboardTextListCardCell else { return cell }
    let text = currentItems[indexPath.row]
    cardCell.configure(
      text: text,
      iconName: currentPage == .clipboard ? QiziIcons.clipboardLine : QiziIcons.phrasesLine)
    // 剪贴板页: 卡片内出提取条目药丸 (链接 / 验证码, 第 17 轮第 6 项);
    // 常用语页没有提取项。
    if currentPage == .clipboard {
      cardCell.setExtractedItems(ClipboardContentExtractor.extract(from: text))
    } else {
      cardCell.setExtractedItems([])
    }
    cardCell.onExtractedItemTap = { [weak self] itemText in
      self?.onSelectExtractedItem?(itemText)
    }
    // ⋮ 点按弹出自定义菜单 (挂在面板上, 列表刷新也关不掉它; 第 17 轮反馈修)。
    let capturedRow = indexPath.row
    cardCell.onMoreButtonTap = { [weak self] cell in
      self?.showMoreMenu(for: cell, row: capturedRow, text: text)
    }
    return cardCell
  }
}

extension KeyboardTextListPanelView: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    selectItem(at: indexPath.row)
  }
}

/// 卡片右上角 ⋮ 的自定义弹出菜单 (第 17 轮反馈修, 替代系统 UIMenu)。
/// 白底圆角卡片 + 图标 + 14pt 文字, 与剪贴板卡片同一套样式;
/// 点选项执行动作后收掉, 点外面 (面板上的透明遮罩) 也收掉。
private final class KeyboardTextListMoreMenuView: UIView {
  struct Row {
    let title: String
    let systemImageName: String
    let isDestructive: Bool
    let action: () -> Void
  }

  private let stackView: UIStackView = {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  init(rows: [Row]) {
    super.init(frame: .zero)
    layer.cornerRadius = 16
    layer.cornerCurve = .continuous
    layer.shadowColor = UIColor.black.cgColor
    layer.shadowOpacity = 0.16
    layer.shadowRadius = 14
    layer.shadowOffset = CGSize(width: 0, height: 5)
    QiziGlass.installCardBackground(in: self, cornerRadius: 16)
    translatesAutoresizingMaskIntoConstraints = false
    addSubview(stackView)
    NSLayoutConstraint.activate([
      stackView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
    ])
    for row in rows {
      let button = UIButton(type: .system)
      button.setTitle(row.title, for: .normal)
      button.setImage(QiziIcons.image(row.systemImageName, size: 17), for: .normal)
      button.titleLabel?.font = .systemFont(ofSize: 14)
      button.contentHorizontalAlignment = .left
      button.imageEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 0)
      button.titleEdgeInsets = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 0)
      button.tintColor = row.isDestructive ? .systemRed : QiziIcons.ink
      button.translatesAutoresizingMaskIntoConstraints = false
      button.heightAnchor.constraint(equalToConstant: 40).isActive = true
      button.addAction(UIAction { _ in row.action() }, for: .touchUpInside)
      stackView.addArrangedSubview(button)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

/// 提取条目药丸流 (链接 / 验证码分开点, build190 恢复):
/// 旧实现是单行 UIStackView(.fill) + trailing <= 约束, 链接
/// 药丸 (截断后仍 ~200pt) 与验证码药丸同行时总宽超卡片,
/// stack 把后一颗压缩到截断/点不中, 看着像没分开。这里手动
/// 流式排版: 每颗按自身固有宽、高 32pt, 放不下整颗换行,
/// 永不压缩; 点哪颗只粘哪颗 (闭包直捕原文, 不靠 tag 下标)。
/// 剪贴板卡片内与粘贴分段面板共用这一份。
final class QiziExtractedChipsView: UIView {
  /// 点某颗药丸时的回调 (只粘贴该部分原文)。
  var onTap: ((String) -> Void)?

  private var chips: [UIButton] = []
  private let chipHeight: CGFloat = 32
  private let spacing: CGFloat = 8
  /// 上次排版宽度; 宽度变化时固有高可能变 (换行行数), 需失效重算。
  private var lastLayoutWidth: CGFloat = 0

  /// 按提取结果重建药丸 (复用时重建, 不串上一行)。
  func setItems(_ items: [ClipboardContentExtractor.ExtractedItem]) {
    chips.forEach { $0.removeFromSuperview() }
    chips = items.map { item in
      let chip = Self.makeChip(for: item)
      chip.addAction(UIAction { [weak self] _ in
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        self?.onTap?(item.text)
      }, for: .touchUpInside)
      addSubview(chip)
      return chip
    }
    isHidden = items.isEmpty
    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }

  var isEmpty: Bool { chips.isEmpty }

  private static func makeChip(for item: ClipboardContentExtractor.ExtractedItem) -> UIButton {
    let isURL = item.kind == .url
    // 链接只留首尾 (前 18 + … + 后 8), 药丸不撑爆卡片;
    // 验证码全显、等宽数字, 一眼能核对位数。
    let displayText = isURL && item.text.count > 27
      ? String(item.text.prefix(18)) + "…" + String(item.text.suffix(8))
      : item.text
    var config = UIButton.Configuration.filled()
    config.title = displayText
    config.image = QiziIcons.image(isURL ? "link" : "key", size: 14)
    config.imagePadding = 6
    config.cornerStyle = .capsule
    config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
    // 主题浅调泡底 + 墨字 + 主题色图标: 与选中态同一语言,
    // 在气泡卡上明确是「可单独点的另一块」, 不是正文的一部分。
    config.baseBackgroundColor = QiziIcons.selectedTintBackground
    config.baseForegroundColor = QiziIcons.ink
    config.imageColorTransformer = UIConfigurationColorTransformer { _ in
      QiziIcons.selectedTintIcon
    }
    config.background.strokeColor = UIColor { trait in
      QiziTheme.hairline(dark: trait.userInterfaceStyle == .dark)
    }
    config.background.strokeWidth = 0.6
    let font: UIFont = isURL
      ? .systemFont(ofSize: 13, weight: .medium)
      : .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var attributes = attributes
      attributes.font = font
      return attributes
    }
    let button = UIButton(configuration: config)
    button.titleLabel?.lineBreakMode = .byTruncatingMiddle
    button.titleLabel?.numberOfLines = 1
    button.accessibilityLabel = isURL ? "粘贴链接 \(item.text)" : "粘贴验证码 \(item.text)"
    button.accessibilityHint = "只粘贴这一部分"
    // 按下时泡底加深一档, 给手指回执 (不靠整卡高亮误导)。
    button.configurationUpdateHandler = { button in
      var config = button.configuration
      config?.baseBackgroundColor = button.isHighlighted
        ? QiziIcons.selectedTintBadgeBackground
        : QiziIcons.selectedTintBackground
      button.configuration = config
    }
    return button
  }

  /// 给定可用宽时的总高 (行数 × 32 + 行距); 无药丸为 0。
  /// 宽度未知 (首帧 bounds 为 0) 时按竖屏卡片内宽估算,
  /// 宁可高估留白也不裁掉第二行; 真实宽度到达后 layoutSubviews
  /// 会失效固有高重排。
  private func height(forWidth width: CGFloat) -> CGFloat {
    guard !chips.isEmpty else { return 0 }
    let available = width > 0 ? width : max(240, UIScreen.main.bounds.width - 102)
    var rows = 1
    var x: CGFloat = 0
    for chip in chips {
      let chipWidth = min(chip.sizeThatFits(.zero).width, available)
      if x > 0, x + chipWidth > available {
        rows += 1
        x = 0
      }
      x += chipWidth + spacing
    }
    return CGFloat(rows) * chipHeight + CGFloat(rows - 1) * spacing
  }

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.noIntrinsicMetric, height: height(forWidth: bounds.width))
  }

  override func sizeThatFits(_ size: CGSize) -> CGSize {
    CGSize(width: size.width, height: height(forWidth: size.width))
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let width = bounds.width
    guard width > 0 else { return }
    if abs(width - lastLayoutWidth) > 0.5 {
      lastLayoutWidth = width
      invalidateIntrinsicContentSize()
    }
    var x: CGFloat = 0
    var y: CGFloat = 0
    for chip in chips {
      let chipWidth = min(chip.sizeThatFits(.zero).width, width)
      if x > 0, x + chipWidth > width {
        x = 0
        y += chipHeight + spacing
      }
      chip.frame = CGRect(x: x, y: y, width: chipWidth, height: chipHeight)
      x += chipWidth + spacing
    }
  }
}

/// 气泡卡片列表行: 半透明泡卡 (透玻璃) + 左上图标圆泡 +
/// 内容文字 + 右上 ⋮ 小泡。剪贴板页卡片在正文下方另有
/// 提取药丸流 (链接 / 验证码分开点); 无提取项时正文贴卡底。
private final class KeyboardTextListCardCell: UITableViewCell {
  /// 点卡片内提取药丸时的回调 (只粘贴该部分), 由面板在 cellForRowAt 里接上。
  var onExtractedItemTap: ((String) -> Void)? {
    didSet { chipsView.onTap = onExtractedItemTap }
  }
  /// 点右上角 ⋮ 时的回调 (由面板弹出自定义菜单, 见 showMoreMenu)。
  var onMoreButtonTap: ((KeyboardTextListCardCell) -> Void)?

  let cardView: UIView = {
    let view = UIView()
    QiziGlass.styleBubbleCard(view, cornerRadius: 20)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  let contentLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 16)
    label.textColor = QiziIcons.ink
    label.numberOfLines = 2
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 提取药丸流 (链接 / 验证码); 无提取项时隐藏且不占高。
  private let chipsView = QiziExtractedChipsView()

  /// 右上角 ⋮ 小泡: 点按弹出自定义菜单 (面板上的浮层, 不是系统 UIMenu)。
  let moreButton: UIButton = {
    let button = UIButton(type: .system)
    button.setTitle("⋮", for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
    button.setTitleColor(QiziIcons.ink3, for: .normal)
    QiziGlass.styleBubbleCard(button, cornerRadius: 15)
    button.accessibilityLabel = "更多操作"
    button.translatesAutoresizingMaskIntoConstraints = false
    return button
  }()

  /// 正文贴卡底 (无药丸) 与药丸贴卡底 (有药丸) 二选一,
  /// 避免旧版两条 <= 约束把卡高算得含糊。
  private var labelBottomConstraint: NSLayoutConstraint?
  private var chipsBottomConstraint: NSLayoutConstraint?

  @objc private func moreButtonTapped() {
    onMoreButtonTap?(self)
  }

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    backgroundColor = .clear
    selectionStyle = .none
    moreButton.addTarget(self, action: #selector(moreButtonTapped), for: .touchUpInside)
    chipsView.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(cardView)
    cardView.addSubview(contentLabel)
    cardView.addSubview(chipsView)
    cardView.addSubview(moreButton)
    labelBottomConstraint = contentLabel.bottomAnchor.constraint(
      equalTo: cardView.bottomAnchor, constant: -14)
    chipsBottomConstraint = chipsView.bottomAnchor.constraint(
      equalTo: cardView.bottomAnchor, constant: -14)
    NSLayoutConstraint.activate([
      cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
      cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
      cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
      cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),

      // 条目内不放剪贴板/常用语图标 (2026-12-24 反馈),
      // 正文直接贴卡左缘内边距, 与预览 B 一致。
      contentLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 16),
      contentLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 16),
      contentLabel.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor, constant: -8),

      // 药丸与正文同列对齐、整行可用宽 (不再被 ⋮ 挤压)。
      chipsView.topAnchor.constraint(equalTo: contentLabel.bottomAnchor, constant: 10),
      chipsView.leadingAnchor.constraint(equalTo: contentLabel.leadingAnchor),
      chipsView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),

      moreButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 10),
      moreButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -10),
      moreButton.widthAnchor.constraint(equalToConstant: 30),
      moreButton.heightAnchor.constraint(equalToConstant: 30),
    ])
    labelBottomConstraint?.isActive = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(text: String, iconName: String) {
    contentLabel.text = text
  }

  /// 按提取结果重建药丸流并切换卡底约束 (复用时重建, 不串行)。
  func setExtractedItems(_ items: [ClipboardContentExtractor.ExtractedItem]) {
    chipsView.setItems(items)
    let hasChips = !items.isEmpty
    labelBottomConstraint?.isActive = !hasChips
    chipsBottomConstraint?.isActive = hasChips
  }

  /// 按压回执: 整泡轻缩 + 底色加深一档 (减弱动态效果时只变色)。
  override func setHighlighted(_ highlighted: Bool, animated: Bool) {
    super.setHighlighted(highlighted, animated: animated)
    let apply = {
      self.cardView.backgroundColor = highlighted
        ? QiziIcons.capsuleBackground : QiziIcons.cardBackground
      self.cardView.transform = highlighted && !UIAccessibility.isReduceMotionEnabled
        ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
    }
    if animated {
      UIView.animate(withDuration: 0.12, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: apply)
    } else {
      apply()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // 显式 shadowPath: 滚动时不离屏渲染整卡 (键盘扩展帧预算)。
    cardView.layer.shadowPath = UIBezierPath(
      roundedRect: cardView.bounds, cornerRadius: 20).cgPath
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    // 边框色是 cgColor 快照, 深浅切换时刷新。
    QiziGlass.styleBubbleCard(cardView, cornerRadius: 20)
    QiziGlass.styleBubbleCard(moreButton, cornerRadius: 15)
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    contentLabel.text = nil
    setExtractedItems([])
    onExtractedItemTap = nil
    onMoreButtonTap = nil
    cardView.transform = .identity
  }
}

/// 自绘分段胶囊: 玻璃底 + 选中滑块滑动 + 选择震动,
/// 与布局切换气泡同一选中语言 (selectedTint)。
final class QiziSegmentedControl: UIView {
  private(set) var selectedSegmentIndex: Int
  var onChange: ((Int) -> Void)?
  private let highlightView = UIView()
  private var buttons: [UIButton] = []

  init(items: [String], selectedIndex: Int) {
    selectedSegmentIndex = selectedIndex
    super.init(frame: .zero)
    layer.cornerRadius = 18
    layer.cornerCurve = .continuous
    QiziGlass.installCardBackground(in: self, cornerRadius: 18)
    highlightView.backgroundColor = QiziIcons.selectedTintBackground
    highlightView.layer.cornerRadius = 14
    highlightView.layer.cornerCurve = .continuous
    highlightView.isUserInteractionEnabled = false
    addSubview(highlightView)
    for (index, title) in items.enumerated() {
      let button = UIButton(type: .system)
      button.setTitle(title, for: .normal)
      button.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
      button.tag = index
      button.addTarget(
        self, action: #selector(optionTapped(_:)), for: .touchUpInside)
      button.translatesAutoresizingMaskIntoConstraints = false
      addSubview(button)
      buttons.append(button)
    }
    for (index, button) in buttons.enumerated() {
      NSLayoutConstraint.activate([
        button.topAnchor.constraint(equalTo: topAnchor),
        button.bottomAnchor.constraint(equalTo: bottomAnchor),
        button.widthAnchor.constraint(
          equalTo: widthAnchor, multiplier: 1 / CGFloat(items.count)),
        index == 0
          ? button.leadingAnchor.constraint(equalTo: leadingAnchor)
          : button.leadingAnchor.constraint(
              equalTo: buttons[index - 1].trailingAnchor),
      ])
    }
    updateHighlight(animated: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    updateHighlight(animated: false)
  }

  private func updateHighlight(animated: Bool) {
    guard !buttons.isEmpty, bounds.width > 0 else { return }
    let segmentWidth = bounds.width / CGFloat(buttons.count)
    let frame = CGRect(
      x: segmentWidth * CGFloat(selectedSegmentIndex) + 4,
      y: 4, width: segmentWidth - 8, height: bounds.height - 8)
    let apply = {
      self.highlightView.frame = frame
      for (index, button) in self.buttons.enumerated() {
        button.setTitleColor(
          index == self.selectedSegmentIndex
            ? QiziIcons.selectedTintIcon : QiziIcons.ink2,
          for: .normal)
      }
    }
    if animated, !UIAccessibility.isReduceMotionEnabled {
      UIView.animate(
        withDuration: 0.22, delay: 0,
        usingSpringWithDamping: 0.85, initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState],
        animations: apply)
    } else {
      apply()
    }
  }

  @objc private func optionTapped(_ sender: UIButton) {
    guard sender.tag != selectedSegmentIndex else { return }
    selectedSegmentIndex = sender.tag
    UISelectionFeedbackGenerator().selectionChanged()
    updateHighlight(animated: true)
    onChange?(selectedSegmentIndex)
  }
}


/// 长按滑选: 全文拆逐字格 (每字一格, 换行自动排),
/// 手指落点为锚点, 滑动扩到当前格, 选中段绿色高亮,
/// 顶部预览已选文字; 松手由面板上屏 selectedText。
/// 空格/换行也占格 (选到就原样上屏), 超长文本截到
/// 前 240 字防格子溢出键盘高度 (整条点选不受影响)。
private final class QiziSlideSelectView: UIView {
  private let chars: [Character]
  private var anchorIndex: Int?
  private var currentIndex: Int?
  private let previewLabel = UILabel()
  private var cellFrames: [CGRect] = []

  var selectedText: String {
    guard let anchorIndex, let currentIndex else { return "" }
    let range = min(anchorIndex, currentIndex)...max(anchorIndex, currentIndex)
    return String(chars[range])
  }

  init(text: String) {
    chars = Array(text.prefix(240))
    super.init(frame: .zero)
    backgroundColor = QiziIcons.canvas.withAlphaComponent(0.92)
    previewLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    previewLabel.textColor = QiziIcons.ink
    previewLabel.textAlignment = .center
    previewLabel.text = "按住滑动选字, 松手上屏"
    previewLabel.numberOfLines = 2
    previewLabel.lineBreakMode = .byTruncatingMiddle
    addSubview(previewLabel)
    isUserInteractionEnabled = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func resetSelection() {
    anchorIndex = nil
    currentIndex = nil
    previewLabel.text = "按住滑动选字, 松手上屏"
    setNeedsDisplay()
  }

  func updateSelection(at point: CGPoint) {
    layoutCellsIfNeeded()
    guard !cellFrames.isEmpty else { return }
    // 落点最近格 (手指在格间/行间也吸附, 滑动不丢选)。
    var best = 0
    var bestDistance = CGFloat.greatestFiniteMagnitude
    for (index, frame) in cellFrames.enumerated() {
      let dx = frame.midX - point.x
      let dy = frame.midY - point.y
      let distance = dx * dx + dy * dy
      if distance < bestDistance {
        bestDistance = distance
        best = index
      }
    }
    if anchorIndex == nil { anchorIndex = best }
    if currentIndex != best {
      currentIndex = best
      previewLabel.text = selectedText
      setNeedsDisplay()
    }
  }

  private func layoutCellsIfNeeded() {
    guard cellFrames.isEmpty, bounds.width > 0 else { return }
    let margin: CGFloat = 14
    let cellWidth: CGFloat = 42
    let cellHeight: CGFloat = 46
    let columns = max(1, Int((bounds.width - margin * 2) / cellWidth))
    let top: CGFloat = 64
    cellFrames = chars.indices.map { index in
      CGRect(
        x: margin + CGFloat(index % columns) * cellWidth,
        y: top + CGFloat(index / columns) * cellHeight,
        width: cellWidth, height: cellHeight)
    }
    previewLabel.frame = CGRect(
      x: margin, y: 14, width: bounds.width - margin * 2, height: 44)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    cellFrames = []
    layoutCellsIfNeeded()
    setNeedsDisplay()
  }

  override func draw(_ rect: CGRect) {
    layoutCellsIfNeeded()
    guard let context = UIGraphicsGetCurrentContext() else { return }
    let selected: ClosedRange<Int>? = {
      guard let anchorIndex, let currentIndex else { return nil }
      return min(anchorIndex, currentIndex)...max(anchorIndex, currentIndex)
    }()
    let font = UIFont.systemFont(ofSize: 19)
    for (index, frame) in cellFrames.enumerated() {
      let inset = frame.insetBy(dx: 2, dy: 3)
      let path = UIBezierPath(roundedRect: inset, cornerRadius: 10)
      if selected?.contains(index) == true {
        UIColor.systemGreen.withAlphaComponent(0.85).setFill()
      } else {
        QiziIcons.cardBackground.setFill()
      }
      path.fill()
      let char = chars[index]
      let display = char == "\n" ? "↵" : (char == " " ? "␣" : String(char))
      let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: selected?.contains(index) == true
          ? UIColor.white : QiziIcons.ink,
      ]
      let size = display.size(withAttributes: attributes)
      display.draw(
        at: CGPoint(
          x: frame.midX - size.width / 2,
          y: frame.midY - size.height / 2),
        withAttributes: attributes)
    }
    _ = context
  }
}
