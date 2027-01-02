//
//  SymbolEditorView.swift
//  Hamster
//
//  符号列表编辑器 (9 键左侧符号列 / 数字九宫格符号列
//  共用, build-112 反馈重做; 符号设置页已删, 成对符号烘进代码):
//  全屏宽松排版, 与全设置页同一套美术 (冷灰画布、白卡、
//  墨色线图标)。每行左侧一枚键帽 chip 预览符号上键盘的
//  样子, 中间文本框直接编辑, 右侧拖动手柄; 长按拖动
//  排序, 左滑删除, 底部「添加符号」卡新增, 可选
//  「恢复默认值」卡。每个控件都真生效, 无占位。
//  提交编辑时按 cell 现查行号 (不捕获旧 indexPath),
//  删行/排序后不会写错行或越界闪退。
//

import Combine
import HamsterUIKit
import ProgressHUD
import UIKit

/// 符号编辑View
public class SymbolEditorView: NibLessView {
  // MARK: properties

  private var subscriptions = Set<AnyCancellable>()

  private let headerTitle: String
  private let explanation: String?
  private let getSymbols: () -> [String]
  private var symbols: [String]

  private let symbolsDidSet: ([String]) -> Void
  private let onSymbolsChanged: (([String]) -> Void)?
  private var symbolTableIsEditingPublished: AnyPublisher<Bool, Never>
  private var reloadDataPublished: AnyPublisher<Bool, Never>

  private var needRestButton: Bool
  private var restButtonAction: (() throws -> Void)?

  private lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.register(SymbolRowCell.self, forCellReuseIdentifier: SymbolRowCell.identifier)
    tableView.allowsSelection = false
    tableView.delegate = self
    tableView.dataSource = self
    tableView.dragDelegate = self
    tableView.dropDelegate = self
    tableView.dragInteractionEnabled = true
    tableView.translatesAutoresizingMaskIntoConstraints = false
    SettingsAppearance.apply(to: tableView)
    tableView.rowHeight = 60
    tableView.sectionHeaderHeight = UITableView.automaticDimension
    tableView.estimatedSectionHeaderHeight = 64
    tableView.sectionFooterHeight = UITableView.automaticDimension
    tableView.estimatedSectionFooterHeight = 84
    tableView.keyboardDismissMode = .interactive
    return tableView
  }()

  /// 恢复默认值: 白卡红字, 与添加卡同一形制。
  private lazy var restButton: UIButton = {
    var configuration = UIButton.Configuration.plain()
    configuration.title = "恢复默认值"
    configuration.baseForegroundColor = .systemRed
    configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var attributes = attributes
      attributes.font = SettingsAppearance.rowTitleFont
      return attributes
    }
    let button = UIButton(configuration: configuration)
    button.backgroundColor = SettingsAppearance.cardBackgroundColor
    button.layer.cornerRadius = 16
    button.layer.cornerCurve = .continuous
    button.clipsToBounds = true
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(restSymbols), for: .touchUpInside)
    return button
  }()

  // MARK: methods

  /**
   * 符号列表编辑组件
   * - explanation: 页首说明 (这一列符号是干什么的), 不传则用 headerTitle。
   * - onSymbolsChanged: 每次增删改排后回调 (宿主页刷新预览用)。
   */
  init(
    frame: CGRect = .zero,
    headerTitle: String = "",
    explanation: String? = nil,
    getSymbols: @escaping () -> [String],
    symbolsDidSet: @escaping ([String]) -> Void,
    onSymbolsChanged: (([String]) -> Void)? = nil,
    symbolTableIsEditingPublished: AnyPublisher<Bool, Never>,
    reloadDataPublished: AnyPublisher<Bool, Never>,
    needRestButton: Bool = false,
    restButtonAction: (() throws -> Void)? = nil
  ) {
    self.headerTitle = headerTitle
    self.explanation = explanation
    self.getSymbols = getSymbols
    self.symbols = getSymbols()
    self.symbolsDidSet = symbolsDidSet
    self.onSymbolsChanged = onSymbolsChanged
    self.symbolTableIsEditingPublished = symbolTableIsEditingPublished
    self.reloadDataPublished = reloadDataPublished
    self.needRestButton = needRestButton
    self.restButtonAction = restButtonAction

    super.init(frame: frame)

    setupView()

    self.symbolTableIsEditingPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] isEditing in
        if isEditing {
          endEditing(true)
        }
        tableView.setEditing(isEditing, animated: true)
      }
      .store(in: &subscriptions)

    self.reloadDataPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] _ in
        self.symbols = getSymbols()
        self.tableView.reloadData()
        self.onSymbolsChanged?(self.symbols)
      }
      .store(in: &subscriptions)
  }

  private func setupView() {
    backgroundColor = SettingsAppearance.pageBackgroundColor
    addSubview(tableView)

    if needRestButton {
      addSubview(restButton)
      NSLayoutConstraint.activate([
        tableView.topAnchor.constraint(equalTo: topAnchor),
        tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
        tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
        tableView.bottomAnchor.constraint(equalTo: restButton.topAnchor, constant: -12),

        restButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
        restButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
        restButton.heightAnchor.constraint(equalToConstant: 52),
        // 键盘弹起时按钮跟键盘上沿走, 收起时贴安全区底部
        // (keyboardLayoutGuide 默认 usesBottomSafeArea)。
        restButton.bottomAnchor.constraint(
          equalTo: keyboardLayoutGuide.topAnchor, constant: -16),
      ])
    } else {
      NSLayoutConstraint.activate([
        tableView.topAnchor.constraint(equalTo: topAnchor),
        tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
        tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
        tableView.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
      ])
    }
  }

  override public func didMoveToWindow() {
    super.didMoveToWindow()
    // 外部改过 (恢复默认/别的页编辑) 才刷新, 不打断正在编辑的行。
    if window != nil {
      let latest = getSymbols()
      if latest != symbols {
        symbols = latest
        tableView.reloadData()
        onSymbolsChanged?(symbols)
      }
    }
  }

  /// 增删改排统一落盘 + 通知宿主页刷新预览。
  private func persist() {
    symbolsDidSet(symbols)
    onSymbolsChanged?(symbols)
  }
}

// MARK: - 增删改

extension SymbolEditorView {
  @objc func addTableRow() {
    guard !tableView.isEditing else { return }
    // 只保留一个空行: 已有空行就聚焦它, 不再叠新空行。
    if let emptyIndex = symbols.firstIndex(where: { $0.isEmpty }) {
      focusRow(emptyIndex)
      return
    }
    symbols.append("")
    let indexPath = IndexPath(row: symbols.count - 1, section: 0)
    tableView.insertRows(at: [indexPath], with: .automatic)
    focusRow(indexPath.row)
  }

  private func focusRow(_ row: Int) {
    let indexPath = IndexPath(row: row, section: 0)
    tableView.scrollToRow(at: indexPath, at: .middle, animated: true)
    // 等插入/滚动动画落定再聚焦, 免得 cell 还没上屏拿不到。
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
      guard let self,
            let cell = tableView.cellForRow(at: indexPath) as? SymbolRowCell
      else { return }
      cell.beginEditing()
    }
  }

  /// 文本框提交: 按 cell 现查行号, 空文本删行, 否则写回。
  fileprivate func commitEdit(from cell: SymbolRowCell, text: String) {
    guard let indexPath = tableView.indexPath(for: cell),
          symbols.indices.contains(indexPath.row)
    else { return }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      symbols.remove(at: indexPath.row)
      persist()
      tableView.deleteRows(at: [indexPath], with: .automatic)
    } else if symbols[indexPath.row] != trimmed {
      symbols[indexPath.row] = trimmed
      persist()
      cell.configure(symbol: trimmed)
    } else {
      cell.configure(symbol: trimmed)
    }
  }

  @objc func restSymbols() {
    do {
      try restButtonAction?()
      ProgressHUD.success("重置成功", interaction: false, delay: 1.5)
    } catch {
      ProgressHUD.failed("重置失败", interaction: false, delay: 1.5)
    }
  }
}

// MARK: - UITableViewDataSource

extension SymbolEditorView: UITableViewDataSource {
  public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    symbols.count
  }

  public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(
      withIdentifier: SymbolRowCell.identifier, for: indexPath)
    guard let cell = cell as? SymbolRowCell,
          symbols.indices.contains(indexPath.row)
    else { return cell }
    cell.configure(symbol: symbols[indexPath.row])
    cell.onCommit = { [weak self] cell, text in
      self?.commitEdit(from: cell, text: text)
    }
    return cell
  }

  public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
    let titleText = explanation ?? headerTitle
    let titleLabel = UILabel()
    titleLabel.text = titleText
    titleLabel.font = SettingsAppearance.scaledFont(ofSize: 15, textStyle: .subheadline)
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink2
    titleLabel.numberOfLines = 0
    titleLabel.isHidden = titleText.isEmpty

    let hintLabel = UILabel()
    hintLabel.text = symbols.isEmpty
      ? "还没有符号, 点下方「添加符号」加第一个。"
      : "点行编辑, 长按拖动排序, 左滑删除。"
    hintLabel.font = SettingsAppearance.sectionFont
    hintLabel.adjustsFontForContentSizeCategory = true
    hintLabel.textColor = SettingsAppearance.ink3
    hintLabel.numberOfLines = 0

    let stack = UIStackView(arrangedSubviews: [titleLabel, hintLabel])
    stack.axis = .vertical
    stack.spacing = 4
    stack.translatesAutoresizingMaskIntoConstraints = false
    let container = UIView()
    container.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
      stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
    ])
    return container
  }

  public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    var configuration = UIButton.Configuration.plain()
    configuration.image = UIImage(
      systemName: "plus",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
    configuration.imagePadding = 8
    configuration.title = "添加符号"
    configuration.baseForegroundColor = SettingsAppearance.ink
    configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var attributes = attributes
      attributes.font = SettingsAppearance.rowTitleFont
      return attributes
    }
    let button = UIButton(configuration: configuration)
    button.backgroundColor = SettingsAppearance.cardBackgroundColor
    button.layer.cornerRadius = 16
    button.layer.cornerCurve = .continuous
    button.clipsToBounds = true
    button.accessibilityLabel = "添加符号"
    button.addTarget(self, action: #selector(addTableRow), for: .touchUpInside)
    button.translatesAutoresizingMaskIntoConstraints = false

    let container = UIView()
    container.addSubview(button)
    NSLayoutConstraint.activate([
      button.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
      button.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
      button.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
      button.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
      button.heightAnchor.constraint(equalToConstant: 52),
    ])
    return container
  }

  public func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
    true
  }

  public func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
    moveSymbol(from: sourceIndexPath.row, to: destinationIndexPath.row)
  }

  public func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
    true
  }

  public func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
    guard editingStyle == .delete, symbols.indices.contains(indexPath.row) else { return }
    symbols.remove(at: indexPath.row)
    persist()
    tableView.deleteRows(at: [indexPath], with: .automatic)
  }

  /// 真移动 (remove+insert), 不是 swap: 跨多行拖动顺序才对。
  fileprivate func moveSymbol(from source: Int, to destination: Int) {
    guard symbols.indices.contains(source),
          symbols.indices.contains(destination),
          source != destination
    else { return }
    let symbol = symbols.remove(at: source)
    symbols.insert(symbol, at: destination)
    persist()
  }
}

// MARK: - UITableViewDelegate

extension SymbolEditorView: UITableViewDelegate {
  public func tableView(
    _ tableView: UITableView,
    trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
  ) -> UISwipeActionsConfiguration? {
    guard symbols.indices.contains(indexPath.row) else { return nil }
    let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, completion in
      guard let self, symbols.indices.contains(indexPath.row) else {
        completion(false)
        return
      }
      symbols.remove(at: indexPath.row)
      persist()
      tableView.deleteRows(at: [indexPath], with: .automatic)
      completion(true)
    }
    return UISwipeActionsConfiguration(actions: [delete])
  }
}

// MARK: - 长按拖动排序

extension SymbolEditorView: UITableViewDragDelegate {
  public func tableView(
    _ tableView: UITableView,
    itemsForBeginning session: UIDragSession,
    at indexPath: IndexPath
  ) -> [UIDragItem] {
    guard symbols.indices.contains(indexPath.row), !tableView.isEditing else { return [] }
    endEditing(true)
    let item = UIDragItem(itemProvider: NSItemProvider(object: symbols[indexPath.row] as NSString))
    item.localObject = indexPath
    return [item]
  }
}

extension SymbolEditorView: UITableViewDropDelegate {
  public func tableView(
    _ tableView: UITableView,
    dropSessionDidUpdate session: UIDropSession,
    withDestinationIndexPath destinationIndexPath: IndexPath?
  ) -> UITableViewDropProposal {
    UITableViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
  }

  public func tableView(_ tableView: UITableView, performDropWith coordinator: UITableViewDropCoordinator) {
    guard let destination = coordinator.destinationIndexPath,
          let item = coordinator.items.first,
          let source = item.dragItem.localObject as? IndexPath,
          symbols.indices.contains(source.row),
          symbols.indices.contains(destination.row)
    else { return }
    moveSymbol(from: source.row, to: destination.row)
    tableView.moveRow(at: source, to: destination)
    coordinator.drop(item.dragItem, toRowAt: destination)
  }
}

// MARK: - 行 cell

/// 一行符号: 左键帽 chip (符号上键盘的样子) + 文本框 + 拖动手柄。
private final class SymbolRowCell: UITableViewCell, UITextFieldDelegate {
  static let identifier = "SymbolRowCell"

  var onCommit: ((SymbolRowCell, String) -> Void)?

  private let chipLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 19, weight: .medium)
    label.textColor = SettingsAppearance.ink
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.6
    label.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    label.layer.cornerRadius = 10
    label.layer.cornerCurve = .continuous
    label.clipsToBounds = true
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private let textField: UITextField = {
    let textField = UITextField()
    textField.font = SettingsAppearance.rowTitleFont
    textField.adjustsFontForContentSizeCategory = true
    textField.textColor = SettingsAppearance.ink
    textField.tintColor = SettingsAppearance.ink
    textField.placeholder = "输入符号"
    textField.returnKeyType = .done
    textField.autocorrectionType = .no
    textField.autocapitalizationType = .none
    textField.clearButtonMode = .whileEditing
    textField.translatesAutoresizingMaskIntoConstraints = false
    return textField
  }()

  private let handleView: UIImageView = {
    let imageView = UIImageView(image: UIImage(
      systemName: "line.3.horizontal",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)))
    imageView.tintColor = SettingsAppearance.ink4
    imageView.contentMode = .scaleAspectFit
    imageView.isAccessibilityElement = false
    imageView.translatesAutoresizingMaskIntoConstraints = false
    return imageView
  }()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none
    applyQiziSettingsCellStyle()
    textField.delegate = self

    contentView.addSubview(chipLabel)
    contentView.addSubview(textField)
    contentView.addSubview(handleView)
    NSLayoutConstraint.activate([
      chipLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
      chipLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      chipLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 48),
      chipLabel.heightAnchor.constraint(equalToConstant: 40),

      textField.leadingAnchor.constraint(equalTo: chipLabel.trailingAnchor, constant: 14),
      textField.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      textField.trailingAnchor.constraint(equalTo: handleView.leadingAnchor, constant: -12),

      handleView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
      handleView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      handleView.widthAnchor.constraint(equalToConstant: 20),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(symbol: String) {
    textField.text = symbol
    chipLabel.text = symbol.isEmpty ? "·" : symbol
    chipLabel.textColor = symbol.isEmpty
      ? SettingsAppearance.ink4
      : SettingsAppearance.ink
    accessibilityLabel = symbol.isEmpty ? "空符号行" : "符号 \(symbol)"
  }

  func beginEditing() {
    textField.becomeFirstResponder()
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    onCommit = nil
    textField.text = nil
    chipLabel.text = nil
  }

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    return true
  }

  func textFieldDidEndEditing(_ textField: UITextField) {
    onCommit?(self, textField.text ?? "")
  }
}
