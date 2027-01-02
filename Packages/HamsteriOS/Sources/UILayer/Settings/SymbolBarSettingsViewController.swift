//
//  SymbolBarSettingsViewController.swift
//  Hamster
//
//  符号栏设置页 (build-258 B 方案, 用户确认黑/白):
//  符号编辑从键盘内面板搬到设置 App 全屏页。键盘符号列
//  末格点按经 hamster://symbolBar?source=chinese|numeric
//  跳到这里, 分段默认跟来源 (中文九键→中文, 数字九键→
//  数字)。美术与全设置页同一套黑/白 token: 画布
//  #E0E0E8/深 #1C1C1E (SettingsAppearance.pageBackgroundColor
//  = QiziTheme.canvas), 分组卡 #F5F5F7/深 #2C2C2E
//  (cardBackgroundColor = QiziTheme.key), 分段用
//  QiziSegmentedControl 墨色指示块, 无主题色。
//  行 = 删除圆钮 + 56x32 pill 居中 + 拖柄, 一屏 8 行,
//  超出列表内滚动; 长按拖排。添加走系统键盘输入框 +
//  墨色添加钮。恢复默认只改草稿。返回不保存, 右上角
//  「完成」才落盘: 经 KeyboardSettingsViewModel 两字段
//  setter 写 configuration + applicationConfiguration,
//  容器 didSet 落三处 (UserDefaults 全量 + app 配置 +
//  build/hamster.plist, 同旧键盘内编辑)。符号列下次
//  弹出按 plist mtime 重读配置读新表。
//

import HamsterUIKit
import UIKit

public class SymbolBarSettingsViewController: NibLessViewController {
  enum Segment: Int { case chinese = 0, numeric = 1 }

  static let chineseDefaults = ["，", "。", "？", "！", "…", "~", "'", "、"]
  static let numericDefaults = ["+", "-", "*", "/"]

  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private var segment: Segment = .chinese
  private var drafts: [Segment: [String]] = [.chinese: [], .numeric: []]

  private var symbols: [String] { drafts[segment] ?? [] }

  private lazy var segmented: QiziSegmentedControl = {
    let control = QiziSegmentedControl(titles: ["中文", "数字"])
    control.translatesAutoresizingMaskIntoConstraints = false
    control.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
    return control
  }()

  private lazy var tableView: UITableView = {
    let table = UITableView(frame: .zero, style: .plain)
    table.backgroundColor = .clear
    table.separatorColor = SettingsAppearance.hairline
    table.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    table.rowHeight = 44
    table.dataSource = self
    table.delegate = self
    table.dragDelegate = self
    table.dropDelegate = self
    table.dragInteractionEnabled = true
    table.register(
      SymbolBarSettingsCell.self,
      forCellReuseIdentifier: SymbolBarSettingsCell.identifier)
    table.translatesAutoresizingMaskIntoConstraints = false
    return table
  }()

  private lazy var emptyLabel: UILabel = {
    let label = UILabel()
    label.text = "暂无符号，点下方添加"
    label.font = SettingsAppearance.rowSecondaryFont
    label.textColor = SettingsAppearance.ink3
    label.textAlignment = .center
    label.isHidden = true
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private var cardHeightConstraint: NSLayoutConstraint?

  private lazy var cardView: UIView = {
    let card = UIView()
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
    card.layer.cornerCurve = .continuous
    card.clipsToBounds = true
    card.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(tableView)
    card.addSubview(emptyLabel)
    NSLayoutConstraint.activate([
      tableView.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
      tableView.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
      tableView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
      emptyLabel.centerXAnchor.constraint(equalTo: card.centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: card.centerYAnchor),
    ])
    return card
  }()

  private lazy var addField: UITextField = {
    let field = UITextField()
    field.placeholder = "输入符号或 emoji"
    field.font = SettingsAppearance.rowTitleFont
    field.textColor = SettingsAppearance.ink
    field.autocorrectionType = .no
    field.autocapitalizationType = .none
    field.returnKeyType = .done
    field.delegate = self
    field.accessibilityLabel = "输入符号或 emoji"
    field.translatesAutoresizingMaskIntoConstraints = false
    field.addTarget(self, action: #selector(addFieldChanged), for: .editingChanged)
    return field
  }()

  private lazy var addButton: UIButton = {
    let button = UIButton(type: .custom)
    button.setTitle("添加", for: .normal)
    button.titleLabel?.font = SettingsAppearance.scaledFont(
      ofSize: 15, weight: .semibold, textStyle: .subheadline)
    button.setTitleColor(SettingsAppearance.onInkTextColor, for: .normal)
    button.backgroundColor = SettingsAppearance.ink
    button.layer.cornerRadius = 18
    button.layer.cornerCurve = .continuous
    button.clipsToBounds = true
    button.alpha = 0.45
    button.isEnabled = false
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(addTapped), for: .touchUpInside)
    return button
  }()

  private lazy var addCardView: UIView = {
    let card = UIView()
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
    card.layer.cornerCurve = .continuous
    card.clipsToBounds = true
    card.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(addField)
    card.addSubview(addButton)
    NSLayoutConstraint.activate([
      addField.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
      addField.centerYAnchor.constraint(equalTo: card.centerYAnchor),
      addField.trailingAnchor.constraint(
        lessThanOrEqualTo: addButton.leadingAnchor, constant: -10),
      addButton.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
      addButton.centerYAnchor.constraint(equalTo: card.centerYAnchor),
      addButton.widthAnchor.constraint(equalToConstant: 64),
      addButton.heightAnchor.constraint(equalToConstant: 36),
    ])
    return card
  }()

  private lazy var restoreButton: UIButton = {
    let button = UIButton(type: .system)
    button.setTitle("恢复默认", for: .normal)
    button.titleLabel?.font = SettingsAppearance.sectionFont
    button.setTitleColor(SettingsAppearance.ink3, for: .normal)
    button.accessibilityLabel = "恢复当前分段符号默认"
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(restoreTapped), for: .touchUpInside)
    return button
  }()

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
    reloadDrafts()
  }

  /// 每次经路由打开前调: 分段跟来源, 草稿重读当前配置
  /// (上次返回未保存的草稿不残留; 单例 VC 复用)。
  func prepare(source: String?) {
    segment = source == "numeric" ? .numeric : .chinese
    reloadDrafts()
    guard isViewLoaded else { return }
    segmented.setSelectedIndex(segment.rawValue, animated: false)
    refreshList()
  }

  private func reloadDrafts() {
    let chinese = keyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard
    let numeric = keyboardSettingsViewModel.symbolsOfGridOfNumericKeyboard
    drafts = [
      .chinese: chinese.isEmpty ? Self.chineseDefaults : chinese,
      .numeric: numeric.isEmpty ? Self.numericDefaults : numeric,
    ]
  }

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "符号栏"
    view.backgroundColor = SettingsAppearance.pageBackgroundColor
    let doneItem = UIBarButtonItem(
      title: "完成", style: .done, target: self, action: #selector(doneTapped))
    doneItem.tintColor = SettingsAppearance.ink
    navigationItem.rightBarButtonItem = doneItem
    setupLayout()
    segmented.setSelectedIndex(segment.rawValue, animated: false)
    refreshList()
  }

  private func setupLayout() {
    view.addSubview(segmented)
    view.addSubview(cardView)
    view.addSubview(addCardView)
    view.addSubview(restoreButton)
    cardHeightConstraint = cardView.heightAnchor.constraint(equalToConstant: 368)
    NSLayoutConstraint.activate([
      segmented.topAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
      segmented.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      segmented.widthAnchor.constraint(equalToConstant: 240),
      segmented.heightAnchor.constraint(equalToConstant: 44),

      cardView.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 16),
      cardView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
      cardView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
      cardHeightConstraint!,

      addCardView.topAnchor.constraint(equalTo: cardView.bottomAnchor, constant: 12),
      addCardView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
      addCardView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
      addCardView.heightAnchor.constraint(equalToConstant: 56),

      restoreButton.topAnchor.constraint(equalTo: addCardView.bottomAnchor, constant: 8),
      restoreButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      restoreButton.heightAnchor.constraint(equalToConstant: 36),
    ])
  }

  /// 列表刷新 + 卡高按行数收 (最多露 8 行, 超出滚动;
  /// 空表留一行高放空态提示)。
  private func refreshList() {
    tableView.reloadData()
    emptyLabel.isHidden = !symbols.isEmpty
    let visibleRows = min(max(symbols.count, 1), 8)
    cardHeightConstraint?.constant = CGFloat(visibleRows) * 44 + 16
  }

  @objc private func segmentChanged() {
    segment = Segment(rawValue: segmented.selectedIndex) ?? .chinese
    refreshList()
  }

  @objc private func addFieldChanged() {
    let hasText = !(addField.text ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    addButton.isEnabled = hasText
    addButton.alpha = hasText ? 1 : 0.45
  }

  @objc private func addTapped() {
    commitAdd()
  }

  private func commitAdd() {
    let symbol = (addField.text ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !symbol.isEmpty else { return }
    addField.text = ""
    addFieldChanged()
    // 去重: 符号列 diffable snapshot 重复标识会崩,
    // 已有的不重复加 (同旧键盘内编辑)。
    guard !symbols.contains(symbol) else { return }
    drafts[segment, default: []].append(symbol)
    refreshList()
    if symbols.count > 8 {
      tableView.scrollToRow(
        at: IndexPath(row: symbols.count - 1, section: 0),
        at: .bottom, animated: true)
    }
  }

  @objc private func restoreTapped() {
    drafts[segment] = segment == .chinese
      ? Self.chineseDefaults : Self.numericDefaults
    refreshList()
  }

  /// 完成才落盘 (返回不保存): 两字段经 VM setter 写
  /// configuration + applicationConfiguration, 容器
  /// didSet 落 UserDefaults 全量 + app 配置 + plist 三处。
  @objc private func doneTapped() {
    func deduped(_ list: [String]) -> [String] {
      var seen = Set<String>()
      return list.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    keyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard =
      deduped(drafts[.chinese] ?? [])
    keyboardSettingsViewModel.symbolsOfGridOfNumericKeyboard =
      deduped(drafts[.numeric] ?? [])
    view.endEditing(true)
    navigationController?.popViewController(animated: true)
  }
}

extension SymbolBarSettingsViewController: UITextFieldDelegate {
  public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    commitAdd()
    return false
  }
}

extension SymbolBarSettingsViewController:
  UITableViewDataSource, UITableViewDelegate,
  UITableViewDragDelegate, UITableViewDropDelegate {
  public func tableView(
    _ tableView: UITableView, numberOfRowsInSection section: Int
  ) -> Int {
    symbols.count
  }

  public func tableView(
    _ tableView: UITableView, cellForRowAt indexPath: IndexPath
  ) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(
      withIdentifier: SymbolBarSettingsCell.identifier,
      for: indexPath) as! SymbolBarSettingsCell
    let symbol = symbols[indexPath.row]
    cell.configure(symbol: symbol) { [weak self] in
      // 按符号删不按捕获行号: 拖排后 cell 捕获的
      // indexPath 已过期, 符号已去重唯一。
      guard let self, let row = symbols.firstIndex(of: symbol) else { return }
      drafts[segment]?.remove(at: row)
      tableView.deleteRows(
        at: [IndexPath(row: row, section: 0)], with: .fade)
      emptyLabel.isHidden = !symbols.isEmpty
      let visibleRows = min(max(symbols.count, 1), 8)
      cardHeightConstraint?.constant = CGFloat(visibleRows) * 44 + 16
    }
    return cell
  }

  public func tableView(
    _ tableView: UITableView,
    itemsForBeginning session: UIDragSession,
    at indexPath: IndexPath
  ) -> [UIDragItem] {
    [UIDragItem(itemProvider: NSItemProvider(object: symbols[indexPath.row] as NSString))]
  }

  public func tableView(
    _ tableView: UITableView,
    dropSessionDidUpdate session: UIDropSession,
    withDestinationIndexPath destinationIndexPath: IndexPath?
  ) -> UITableViewDropProposal {
    UITableViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
  }

  public func tableView(
    _ tableView: UITableView,
    performDropWith coordinator: UITableViewDropCoordinator
  ) {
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

/// 行: 删除圆钮 + 56x32 pill 居中 + 拖柄 (黑/白 token,
/// pill 胶囊灰底墨字, 不用主题色)。
private final class SymbolBarSettingsCell: UITableViewCell {
  static let identifier = "SymbolBarSettingsCell"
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
    minusButton.setTitleColor(SettingsAppearance.ink2, for: .normal)
    minusButton.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    minusButton.layer.cornerRadius = 14
    minusButton.layer.cornerCurve = .continuous
    minusButton.translatesAutoresizingMaskIntoConstraints = false
    minusButton.addAction(
      UIAction { [weak self] _ in self?.onDelete?() }, for: .touchUpInside)
    chipView.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    chipView.layer.cornerRadius = 16
    chipView.layer.cornerCurve = .continuous
    chipView.translatesAutoresizingMaskIntoConstraints = false
    chipLabel.font = .systemFont(ofSize: 17)
    chipLabel.textColor = SettingsAppearance.ink
    chipLabel.textAlignment = .center
    chipLabel.translatesAutoresizingMaskIntoConstraints = false
    chipView.addSubview(chipLabel)
    dragLabel.text = "≡"
    dragLabel.font = .systemFont(ofSize: 19)
    dragLabel.textColor = SettingsAppearance.ink3
    dragLabel.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(minusButton)
    contentView.addSubview(chipView)
    contentView.addSubview(dragLabel)
    NSLayoutConstraint.activate([
      minusButton.leadingAnchor.constraint(
        equalTo: contentView.leadingAnchor, constant: 16),
      minusButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      minusButton.widthAnchor.constraint(equalToConstant: 28),
      minusButton.heightAnchor.constraint(equalToConstant: 28),
      chipView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
      chipView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      chipView.widthAnchor.constraint(equalToConstant: 56),
      chipView.heightAnchor.constraint(equalToConstant: 32),
      chipLabel.leadingAnchor.constraint(equalTo: chipView.leadingAnchor, constant: 4),
      chipLabel.trailingAnchor.constraint(equalTo: chipView.trailingAnchor, constant: -4),
      chipLabel.centerYAnchor.constraint(equalTo: chipView.centerYAnchor),
      dragLabel.trailingAnchor.constraint(
        equalTo: contentView.trailingAnchor, constant: -16),
      dragLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(symbol: String, onDelete: @escaping () -> Void) {
    self.onDelete = onDelete
    chipLabel.text = symbol
    minusButton.accessibilityLabel = "删除符号 \(symbol)"
    accessibilityLabel = "符号 \(symbol)"
    accessibilityHint = "长按拖动排序"
  }
}
