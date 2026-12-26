//
//  SymbolBarEditorView.swift
//
//  符号栏自定义面板 (用户选定 A+P2, 2026-12-26):
//  符号列末格虚线圈+ 打开, 中文/数字分段 (默认跟打开
//  来源), 剪贴板风格: 淡画布+半透明白卡+主题色胶囊
//  (selectedTintBackground 同剪贴板 token, 换主题色跟随)。
//  行 = 删除圆钮 + 符号 pill + 拖柄, 无符号中文注释,
//  无快捷添加。取消不保存, 完成才落盘 (三处持久化同
//  旧数字符号编辑)。添加输入: 面板收缩为顶栏(返回+
//  标题)+添加框一条露按键, 输入经 QiziPhraseEditorRouter
//  进添加框 (同常用语编辑), 点「添加」回全高面板;
//  路由 owner 令牌, 关闭/完成/取消必关。
//  255 修 254 显示不全: 全链等式约束 (顶栏40→卡→
//  添加框52→恢复默认30→底) 定死每段高度, 按钮定高
//  定宽, 卡不再靠 table 内在高塌陷。
//

import HamsterKit
import HamsterUIKit
import OSLog
import UIKit

final class SymbolBarEditorView: NibLessView {
  enum Segment: Int { case chinese = 0, numeric = 1 }

  /// saved=true 表示已落盘, 宿主刷新符号列。
  var onClose: ((Bool) -> Void)?

  private let keyboardContext: KeyboardContext
  private var segment: Segment
  private var drafts: [Segment: [String]]
  private var adding = false
  private var addText = ""
  private let routerOwner = UUID()
  private var cursorTimer: Timer?
  private var cursorVisible = true

  static let chineseDefaults = ["，", "。", "？", "！", "…", "~", "'", "、"]
  static let numericDefaults = ["+", "-", "*", "/"]

  private var dark: Bool { keyboardContext.hasDarkColorScheme }
  private var symbols: [String] { drafts[segment] ?? [] }

  private lazy var cancelButton = makePill("取消", filled: false) { [weak self] in
    guard let self else { return }
    // 添加态左钮是「返回」回面板 (保留已输入), 非添加态取消关闭。
    if adding { endAdding() } else { close(saved: false) }
  }
  private lazy var addingTitle: UILabel = {
    let label = UILabel()
    label.text = "添加符号"
    label.font = .systemFont(ofSize: 16, weight: .semibold)
    label.textColor = QiziTheme.ink(dark: dark)
    label.textAlignment = .center
    label.isHidden = true
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()
  private lazy var doneButton = makePill("完成", filled: true) { [weak self] in
    guard let self else { return }
    persist()
    close(saved: true)
  }
  private lazy var segmented: UISegmentedControl = {
    let control = UISegmentedControl(items: ["中文", "数字"])
    control.selectedSegmentIndex = segment.rawValue
    control.selectedSegmentTintColor = QiziTheme.selectedTintBackground(dark: dark)
    control.backgroundColor = UIColor.white.withAlphaComponent(dark ? 0.10 : 0.65)
    control.setTitleTextAttributes(
      [.foregroundColor: QiziTheme.ink2(dark: dark),
       .font: UIFont.systemFont(ofSize: 15.5)], for: .normal)
    control.setTitleTextAttributes(
      [.foregroundColor: QiziTheme.selectedTintIcon(dark: dark),
       .font: UIFont.systemFont(ofSize: 15.5, weight: .semibold)], for: .selected)
    control.addAction(UIAction { [weak self] _ in
      guard let self else { return }
      segment = Segment(rawValue: segmented.selectedSegmentIndex) ?? .chinese
      tableView.reloadData()
    }, for: .valueChanged)
    control.translatesAutoresizingMaskIntoConstraints = false
    return control
  }()

  private lazy var tableView: UITableView = {
    let table = UITableView(frame: .zero, style: .plain)
    table.backgroundColor = .clear
    table.separatorColor = QiziTheme.hairline(dark: dark)
    table.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    table.rowHeight = 38
    table.dataSource = self
    table.delegate = self
    table.dragDelegate = self
    table.dropDelegate = self
    table.dragInteractionEnabled = true
    table.register(SymbolBarEditorCell.self, forCellReuseIdentifier: SymbolBarEditorCell.identifier)
    table.translatesAutoresizingMaskIntoConstraints = false
    return table
  }()

  private lazy var cardView: UIView = {
    let card = UIView()
    card.backgroundColor = UIColor.white.withAlphaComponent(dark ? 0.08 : 0.52)
    card.layer.cornerRadius = 28
    card.layer.cornerCurve = .continuous
    card.layer.shadowColor = UIColor(red: 60 / 255, green: 70 / 255, blue: 90 / 255, alpha: 1).cgColor
    card.layer.shadowOpacity = dark ? 0 : 0.07
    card.layer.shadowRadius = 16
    card.layer.shadowOffset = CGSize(width: 0, height: 4)
    card.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(tableView)
    NSLayoutConstraint.activate([
      tableView.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
      tableView.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
      tableView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
    ])
    return card
  }()

  private lazy var addLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 16)
    label.textColor = QiziTheme.ink(dark: dark)
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()
  private lazy var addButton = makePill("添加", filled: true) { [weak self] in
    self?.commitAdd()
  }
  private lazy var addCard: UIView = {
    let card = UIView()
    card.backgroundColor = UIColor.white.withAlphaComponent(dark ? 0.08 : 0.52)
    card.layer.cornerRadius = 28
    card.layer.cornerCurve = .continuous
    card.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(addLabel)
    card.addSubview(addButton)
    NSLayoutConstraint.activate([
      addLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
      addLabel.centerYAnchor.constraint(equalTo: card.centerYAnchor),
      addLabel.trailingAnchor.constraint(lessThanOrEqualTo: addButton.leadingAnchor, constant: -10),
      addButton.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
      addButton.centerYAnchor.constraint(equalTo: card.centerYAnchor),
    ])
    let tap = UITapGestureRecognizer(
      target: self, action: #selector(addCardTapped))
    tap.delegate = self
    card.addGestureRecognizer(tap)
    return card
  }()

  private lazy var restoreButton: UIButton = {
    let button = UIButton(type: .system)
    button.setTitle("恢复默认", for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 13.5)
    button.setTitleColor(QiziTheme.ink3(dark: dark), for: .normal)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addAction(UIAction { [weak self] _ in
      guard let self else { return }
      drafts[segment] = segment == .chinese ? Self.chineseDefaults : Self.numericDefaults
      tableView.reloadData()
    }, for: .touchUpInside)
    return button
  }()

  /// 257 添加态横向预览条: 现有符号 pill + 虚线新符号
  /// 落点, 可左右滑; 只在添加态显示。
  private lazy var previewScroll: UIScrollView = {
    let scroll = UIScrollView()
    scroll.showsHorizontalScrollIndicator = false
    scroll.isHidden = true
    scroll.translatesAutoresizingMaskIntoConstraints = false
    return scroll
  }()
  private lazy var previewStack: UIStackView = {
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.spacing = 8
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()
  private var addCardHeight: NSLayoutConstraint?
  private var addingConstraints: [NSLayoutConstraint] = []
  private var heightConstraint: NSLayoutConstraint?
  /// 添加态: 添加框直接挂顶栏下 (卡/恢复默认隐藏)。
  /// 全高态链: 卡→添加框→恢复默认→底, 添加态整组停用
  /// 免与收缩高度打架被系统乱拆约束 (254 显示不全根因
  /// 之一: 链不闭合+隐藏视图仍占约束)。
  private var fullChainConstraints: [NSLayoutConstraint] = []

  init(keyboardContext: KeyboardContext, source: Segment) {
    self.keyboardContext = keyboardContext
    self.segment = source
    let keyboard = keyboardContext.hamsterConfiguration?.keyboard
    let chinese = keyboard?.symbolsOfChineseNineGridKeyboard ?? []
    let numeric = keyboard?.symbolsOfGridOfNumericKeyboard ?? []
    self.drafts = [
      .chinese: chinese.isEmpty ? Self.chineseDefaults : chinese,
      .numeric: numeric.isEmpty ? Self.numericDefaults : numeric,
    ]
    super.init(frame: .zero)
    setupView()
    updateAddLabel()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  deinit {
    cursorTimer?.invalidate()
    QiziPhraseEditorRouter.end(owner: routerOwner)
  }

  private func makePill(_ title: String, filled: Bool, action: @escaping () -> Void) -> UIButton {
    let button = UIButton(type: .custom)
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 15.5, weight: filled ? .semibold : .regular)
    button.setTitleColor(
      filled ? QiziTheme.selectedTintIcon(dark: dark) : QiziTheme.ink2(dark: dark),
      for: .normal)
    button.backgroundColor = filled
      ? QiziTheme.selectedTintBackground(dark: dark)
      : UIColor.white.withAlphaComponent(dark ? 0.10 : 0.75)
    button.layer.cornerRadius = 999
    button.layer.cornerCurve = .continuous
    button.clipsToBounds = true
    button.contentEdgeInsets = UIEdgeInsets(top: 10, left: 18, bottom: 10, right: 18)
    button.translatesAutoresizingMaskIntoConstraints = false
    // 定高定最小宽: 不靠 intrinsic+insets 猜 (254 顶栏
    // 取消/完成与添加钮在真机没显示出来)。
    button.heightAnchor.constraint(equalToConstant: 40).isActive = true
    button.widthAnchor.constraint(equalToConstant: 64).isActive = true // 257 定宽: 最小宽会被系统拉宽推走分段/挤没完成
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  private func setupView() {
    backgroundColor = QiziTheme.canvas(dark: dark)
    layer.cornerRadius = 24
    layer.cornerCurve = .continuous
    clipsToBounds = true
    addSubview(cancelButton)
    addSubview(segmented)
    addSubview(addingTitle)
    addSubview(doneButton)
    addSubview(cardView)
    addSubview(addCard)
    addSubview(restoreButton)
    addSubview(previewScroll)
    previewScroll.addSubview(previewStack)
    addCardHeight = addCard.heightAnchor.constraint(equalToConstant: 52)
    addCardHeight?.isActive = true
    // 257 添加态: 顶一条 返回+输入框+添加, 下方预览条,
    // 面板总高 100 只盖工具栏区, 按键整排全露。
    addingConstraints = [
      addCard.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      addCard.leadingAnchor.constraint(equalTo: cancelButton.trailingAnchor, constant: 10),
      previewScroll.topAnchor.constraint(equalTo: addCard.bottomAnchor, constant: 8),
      previewScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      previewScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      previewScroll.heightAnchor.constraint(equalToConstant: 36),
    ]
    fullChainConstraints = [
      addCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      addCard.topAnchor.constraint(equalTo: cardView.bottomAnchor, constant: 10),
      restoreButton.topAnchor.constraint(equalTo: addCard.bottomAnchor, constant: 2),
      restoreButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
    ]
    NSLayoutConstraint.activate([
      cancelButton.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      cancelButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      doneButton.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      doneButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      segmented.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      segmented.centerXAnchor.constraint(equalTo: centerXAnchor),
      segmented.widthAnchor.constraint(equalToConstant: 168),
      segmented.heightAnchor.constraint(equalToConstant: 40),
      addingTitle.centerXAnchor.constraint(equalTo: centerXAnchor),
      addingTitle.centerYAnchor.constraint(equalTo: cancelButton.centerYAnchor),
      cardView.topAnchor.constraint(equalTo: cancelButton.bottomAnchor, constant: 10),
      cardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      cardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      // 卡最小高: 至少露 3 行 (3×44+16), 全高链下实际
      // 吃掉顶栏与添加框之间全部剩余高度, 列表内滚动。
      cardView.heightAnchor.constraint(greaterThanOrEqualToConstant: 148),
      addCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      restoreButton.heightAnchor.constraint(equalToConstant: 30),
      restoreButton.centerXAnchor.constraint(equalTo: centerXAnchor),
      previewStack.topAnchor.constraint(equalTo: previewScroll.topAnchor),
      previewStack.bottomAnchor.constraint(equalTo: previewScroll.bottomAnchor),
      previewStack.leadingAnchor.constraint(equalTo: previewScroll.leadingAnchor),
      previewStack.trailingAnchor.constraint(equalTo: previewScroll.trailingAnchor),
      previewStack.heightAnchor.constraint(equalTo: previewScroll.heightAnchor),
    ])
    NSLayoutConstraint.activate(fullChainConstraints)
  }

  /// 宿主钉 top/leading/trailing 后调: 全高覆盖键盘区;
  /// 添加态收缩到顶栏+添加框, 露出按键打字。
  func installHeight(fullHeight: CGFloat) {
    heightConstraint?.isActive = false
    heightConstraint = heightAnchor.constraint(equalToConstant: fullHeight)
    heightConstraint?.isActive = true
    fullHeightValue = fullHeight
  }
  private var fullHeightValue: CGFloat = 0

  @objc private func addCardTapped() {
    guard !adding else { return }
    adding = true
    // 收缩为顶栏+添加框 (124pt) 露出按键打字, 顶栏保留:
    // 左「返回」回面板, 中标题, 添加框带「添加」钮。
    // 不再整面板只剩一条输入框压键盘 (254 图4)。
    cardView.isHidden = true
    restoreButton.isHidden = true
    doneButton.isHidden = true
    segmented.isHidden = true
    addingTitle.isHidden = true
    cancelButton.setTitle("返回", for: .normal)
    NSLayoutConstraint.deactivate(fullChainConstraints)
    NSLayoutConstraint.activate(addingConstraints)
    addCardHeight?.constant = 44
    previewScroll.isHidden = false
    rebuildPreview()
    heightConstraint?.constant = 100
    QiziPhraseEditorRouter.begin(owner: routerOwner, insert: { [weak self] text in
      guard let self, adding else { return }
      addText += text
      updateAddLabel()
    }, delete: { [weak self] in
      guard let self, adding, !addText.isEmpty else { return }
      addText.removeLast()
      updateAddLabel()
    })
    cursorTimer?.invalidate()
    cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.53, repeats: true) { [weak self] _ in
      guard let self, adding else { return }
      cursorVisible.toggle()
      updateAddLabel()
    }
    updateAddLabel()
    UIView.animate(withDuration: 0.22) { self.superview?.layoutIfNeeded() }
  }

  private func endAdding() {
    adding = false
    cursorTimer?.invalidate()
    QiziPhraseEditorRouter.end(owner: routerOwner)
    cardView.isHidden = false
    restoreButton.isHidden = false
    doneButton.isHidden = false
    segmented.isHidden = false
    addingTitle.isHidden = true
    cancelButton.setTitle("取消", for: .normal)
    NSLayoutConstraint.deactivate(addingConstraints)
    previewScroll.isHidden = true
    addCardHeight?.constant = 52
    NSLayoutConstraint.activate(fullChainConstraints)
    if fullHeightValue > 0 { heightConstraint?.constant = fullHeightValue }
    updateAddLabel()
    UIView.animate(withDuration: 0.22) { self.superview?.layoutIfNeeded() }
  }

  private func commitAdd() {
    let symbol = addText.trimmingCharacters(in: .whitespacesAndNewlines)
    addText = ""
    if !symbol.isEmpty, !symbols.contains(symbol) {
      drafts[segment, default: []].append(symbol)
      tableView.reloadData()
    }
    if adding { endAdding() } else { updateAddLabel() }
  }

  private func updateAddLabel() {
    if addText.isEmpty {
      addLabel.text = adding ? (cursorVisible ? "|" : " ") : "输入符号或 emoji"
      addLabel.textColor = adding
        ? QiziTheme.selectedTintIcon(dark: dark)
        : QiziTheme.ink3(dark: dark).withAlphaComponent(0.7)
    } else {
      addLabel.text = addText + (adding && cursorVisible ? "|" : "")
      addLabel.textColor = QiziTheme.ink(dark: dark)
    }
    addButton.alpha = addText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1
    if adding { rebuildPreview() }
  }

  private func rebuildPreview() {
    previewStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    for symbol in symbols {
      previewStack.addArrangedSubview(previewPill(symbol, dashed: false))
    }
    let landing = addText.trimmingCharacters(in: .whitespacesAndNewlines)
    previewStack.addArrangedSubview(previewPill(landing.isEmpty ? "+" : landing, dashed: true))
    // 滑到落点可见
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let overflow = previewScroll.contentSize.width - previewScroll.bounds.width
      if overflow > 0 { previewScroll.setContentOffset(CGPoint(x: overflow, y: 0), animated: false) }
    }
  }

  private func previewPill(_ text: String, dashed: Bool) -> UIView {
    let pill = UIView()
    pill.translatesAutoresizingMaskIntoConstraints = false
    pill.layer.cornerRadius = 16
    pill.layer.cornerCurve = .continuous
    let label = UILabel()
    label.text = text
    label.font = .systemFont(ofSize: 16)
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    pill.addSubview(label)
    NSLayoutConstraint.activate([
      pill.widthAnchor.constraint(equalToConstant: 48),
      pill.heightAnchor.constraint(equalToConstant: 32),
      label.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
    ])
    if dashed {
      pill.backgroundColor = .clear
      let shape = CAShapeLayer()
      shape.path = UIBezierPath(roundedRect: CGRect(x: 0.75, y: 0.75, width: 46.5, height: 30.5), cornerRadius: 15).cgPath
      shape.fillColor = UIColor.clear.cgColor
      shape.strokeColor = QiziTheme.selectedTintIcon(dark: dark).cgColor
      shape.lineWidth = 1.5
      shape.lineDashPattern = [4, 3]
      pill.layer.addSublayer(shape)
      label.textColor = QiziTheme.selectedTintIcon(dark: dark)
    } else {
      pill.backgroundColor = QiziTheme.selectedTintBackground(dark: dark)
      label.textColor = QiziTheme.selectedTintIcon(dark: dark)
    }
    return pill
  }

  private func close(saved: Bool) {
    if adding {
      adding = false
      cursorTimer?.invalidate()
      QiziPhraseEditorRouter.end(owner: routerOwner)
    }
    onClose?(saved)
  }

  /// 完成才落盘: 内存配置即时生效 + UserDefaults 全量 +
  /// app 配置层同步两字段 + build/hamster.plist (同旧
  /// 数字符号编辑三处路径)。去重保序防 diffable 崩。
  private func persist() {
    func deduped(_ list: [String]) -> [String] {
      var seen = Set<String>()
      return list.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    let chinese = deduped(drafts[.chinese] ?? [])
    let numeric = deduped(drafts[.numeric] ?? [])
    guard var config = keyboardContext.hamsterConfiguration else { return }
    if config.keyboard == nil { config.keyboard = KeyboardConfiguration() }
    config.keyboard?.symbolsOfChineseNineGridKeyboard = chinese
    config.keyboard?.symbolsOfGridOfNumericKeyboard = numeric
    keyboardContext.hamsterConfiguration = config
    do {
      try HamsterConfigurationRepositories.shared.saveToUserDefaults(config)
      var appConfig = (try? HamsterConfigurationRepositories.shared
        .loadAppConfigurationFromUserDefaults()) ?? HamsterConfiguration(
          general: GeneralConfiguration(),
          toolbar: KeyboardToolbarConfiguration(),
          keyboard: KeyboardConfiguration(),
          rime: RimeConfiguration(),
          swipe: KeyboardSwipeConfiguration(),
          keyboards: nil)
      if appConfig.keyboard == nil { appConfig.keyboard = KeyboardConfiguration() }
      appConfig.keyboard?.symbolsOfChineseNineGridKeyboard = chinese
      appConfig.keyboard?.symbolsOfGridOfNumericKeyboard = numeric
      try HamsterConfigurationRepositories.shared
        .saveAppConfigurationToUserDefaults(appConfig)
      try HamsterConfigurationRepositories.shared.saveToPropertyList(
        config: config,
        path: FileManager.appGroupUserDataDirectoryURL
          .appendingPathComponent("/build/hamster.plist"))
    } catch {
      Logger.statistics.error(
        "symbol bar save error: \(error.localizedDescription)")
    }
  }
}

extension SymbolBarEditorView: UIGestureRecognizerDelegate {
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
  ) -> Bool {
    // 点「添加」钮不触发整卡 tap (否则添加完立刻又进添加态)。
    !(touch.view is UIButton)
  }
}

extension SymbolBarEditorView: UITableViewDataSource, UITableViewDelegate,
  UITableViewDragDelegate, UITableViewDropDelegate {
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    symbols.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(
      withIdentifier: SymbolBarEditorCell.identifier, for: indexPath) as! SymbolBarEditorCell
    let symbol = symbols[indexPath.row]
    cell.configure(symbol: symbol, dark: dark) { [weak self] in
      // 按符号删不按捕获行号: 拖排后 cell 捕获的
      // indexPath 已过期, 符号已去重唯一。
      guard let self, let row = symbols.firstIndex(of: symbol) else { return }
      drafts[segment]?.remove(at: row)
      tableView.deleteRows(at: [IndexPath(row: row, section: 0)], with: .fade)
    }
    return cell
  }

  func tableView(_ tableView: UITableView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
    [UIDragItem(itemProvider: NSItemProvider(object: symbols[indexPath.row] as NSString))]
  }

  func tableView(_ tableView: UITableView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath destinationIndexPath: IndexPath?) -> UITableViewDropProposal {
    UITableViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
  }

  func tableView(_ tableView: UITableView, performDropWith coordinator: UITableViewDropCoordinator) {
    guard let destination = coordinator.destinationIndexPath,
          let item = coordinator.items.first,
          let source = item.sourceIndexPath,
          source.row != destination.row,
          symbols.indices.contains(source.row) else { return }
    var list = symbols
    let moved = list.remove(at: source.row)
    list.insert(moved, at: min(destination.row, list.count))
    drafts[segment] = list
    tableView.moveRow(at: source, to: destination)
    coordinator.drop(item.dragItem, toRowAt: destination)
  }
}

private final class SymbolBarEditorCell: UITableViewCell {
  static let identifier = "SymbolBarEditorCell"
  private let minusButton = UIButton(type: .custom)
  private let chipLabel = UILabel()
  private let chipView = UIView()
  private let dragLabel = UILabel()
  private var onDelete: (() -> Void)?

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    backgroundColor = .clear
    selectionStyle = .none
    minusButton.setTitle("−", for: .normal)
    minusButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .medium)
    minusButton.layer.cornerRadius = 14
    minusButton.layer.cornerCurve = .continuous
    minusButton.translatesAutoresizingMaskIntoConstraints = false
    minusButton.addAction(UIAction { [weak self] _ in self?.onDelete?() }, for: .touchUpInside)
    chipView.layer.cornerRadius = 999
    chipView.layer.cornerCurve = .continuous
    chipView.translatesAutoresizingMaskIntoConstraints = false
    chipLabel.font = .systemFont(ofSize: 17)
    chipLabel.textAlignment = .center
    chipLabel.translatesAutoresizingMaskIntoConstraints = false
    chipView.addSubview(chipLabel)
    dragLabel.text = "≡"
    dragLabel.font = .systemFont(ofSize: 19)
    dragLabel.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(minusButton)
    contentView.addSubview(chipView)
    contentView.addSubview(dragLabel)
    NSLayoutConstraint.activate([
      minusButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
      minusButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      minusButton.widthAnchor.constraint(equalToConstant: 28),
      minusButton.heightAnchor.constraint(equalToConstant: 28),
      chipView.leadingAnchor.constraint(equalTo: minusButton.trailingAnchor, constant: 14),
      chipView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      chipView.heightAnchor.constraint(equalToConstant: 32),
      chipView.widthAnchor.constraint(equalToConstant: 56), // 257 定宽窄 pill, 符号居中 (256 被拉满整行)
      chipLabel.leadingAnchor.constraint(equalTo: chipView.leadingAnchor, constant: 4),
      chipLabel.trailingAnchor.constraint(equalTo: chipView.trailingAnchor, constant: -4),
      chipLabel.centerYAnchor.constraint(equalTo: chipView.centerYAnchor),
      dragLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
      dragLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(symbol: String, dark: Bool, onDelete: @escaping () -> Void) {
    self.onDelete = onDelete
    chipLabel.text = symbol
    chipLabel.textColor = QiziTheme.selectedTintIcon(dark: dark)
    chipView.backgroundColor = QiziTheme.selectedTintBackground(dark: dark)
    minusButton.backgroundColor = UIColor.white.withAlphaComponent(dark ? 0.12 : 0.8)
    minusButton.setTitleColor(QiziTheme.ink2(dark: dark), for: .normal)
    dragLabel.textColor = QiziTheme.ink3(dark: dark).withAlphaComponent(0.6)
  }
}


extension SymbolBarEditorView {
  /// 覆盖宿主键盘区打开 (中文/数字九键共用): 全高钉
  /// 宿主 bounds, 添加态内部收缩露按键。重复打开先关旧的。
  static func present(
    in host: UIView, keyboardContext: KeyboardContext,
    source: Segment, onSaved: @escaping () -> Void
  ) {
    // 挂根视图覆盖工具栏+键盘区 (只盖键盘区列表只露
    // 一行); 添加态收缩到工具栏一条, 键盘全露。
    var container: UIView = host
    var ancestor = host.superview
    while let view = ancestor {
      if view is KeyboardRootView { container = view; break }
      ancestor = view.superview
    }
    container.subviews.compactMap { $0 as? SymbolBarEditorView }
      .forEach { $0.removeFromSuperview() }
    let editor = SymbolBarEditorView(keyboardContext: keyboardContext, source: source)
    editor.translatesAutoresizingMaskIntoConstraints = false
    editor.alpha = 0
    editor.onClose = { [weak editor] saved in
      guard let editor else { return }
      UIView.animate(withDuration: 0.2, animations: {
        editor.alpha = 0
      }, completion: { _ in
        editor.removeFromSuperview()
        if saved { onSaved() }
      })
    }
    container.addSubview(editor)
    container.layoutIfNeeded()
    NSLayoutConstraint.activate([
      editor.topAnchor.constraint(equalTo: container.topAnchor),
      editor.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      editor.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    ])
    // bounds 未布局时为 0 会把面板压没: 兜底 340。
    editor.installHeight(
      fullHeight: container.bounds.height >= 240 ? container.bounds.height : 340)
    UIView.animate(withDuration: 0.2) { editor.alpha = 1 }
  }
}
