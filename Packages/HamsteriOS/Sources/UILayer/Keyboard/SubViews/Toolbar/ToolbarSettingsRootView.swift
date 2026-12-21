//
//  ToolbarSettingsRootView.swift
//  Hamster
//
//  "定制工具栏"页 (首页卡片落地页): 显示菜单按钮开关 +
//  键盘内工具定制的 App 内镜像 (工具显隐/左右摆放/排序/恢复默认)。
//  数据与键盘共用同一份 UserDefaults (toolbarToolsOrder 是成员的
//  唯一事实来源), 增删语义与键盘定制面板一致 (见 KeyboardToolbarView
//  的 onAddTool / removeToolbarToolFromBar), 改完下次弹出键盘生效。
//  也可以在键盘里长按工具直接拖动排序/换侧。
//

import HamsterKeyboardKit
import HamsterKit
import HamsterUIKit
import UIKit

class ToolbarSettingsRootView: NibLessView {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  /// 全部可上工具栏的工具 (与 KeyboardToolbarView.toolbarToolDefinitions
  /// 及 UserDefaults.toolbarToolAllIDs 一一对应, 改一处记得同步三处)。
  /// 图标 id 与键盘侧 QiziIcons 一一对应 (自绘线图标集,
  /// build-109 PART C; 改名同步改那边)。
  private static let toolDefinitions: [(id: String, title: String, systemImage: String)] = [
    (id: "clipboard", title: "剪贴板", systemImage: QiziIcons.clipboard),
    (id: "phrases", title: "常用语", systemImage: QiziIcons.phrases),
    (id: "switchLayout", title: "切换九宫格/26键", systemImage: QiziIcons.switchLayout),
    (id: "syncNow", title: "立即同步剪贴板", systemImage: QiziIcons.syncNow),
    (id: "settings", title: "设置", systemImage: QiziIcons.settings),
    (id: "managePhrases", title: "常用语管理", systemImage: QiziIcons.managePhrases),
  ]

  private static let toolCellIdentifier = "ToolbarToolCell"

  let tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.registerSettingCells()
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: ToolbarSettingsRootView.toolCellIdentifier)
    SettingsAppearance.apply(to: tableView)
    tableView.sectionHeaderHeight = UITableView.automaticDimension
    tableView.estimatedSectionHeaderHeight = 38
    tableView.sectionFooterHeight = UITableView.automaticDimension
    tableView.estimatedSectionFooterHeight = 30
    return tableView
  }()

  init(frame: CGRect = .zero, keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init(frame: frame)
    backgroundColor = SettingsAppearance.pageBackgroundColor
    tableView.dataSource = self
    tableView.delegate = self
    addSubview(tableView)
    tableView.fillSuperview()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil {
      tableView.reloadData()
    }
  }

  // MARK: - 数据 (与键盘共用 UserDefaults)

  private var onBarTools: [(id: String, title: String, systemImage: String)] {
    UserDefaults.hamster.toolbarToolsOrder.compactMap { id in
      Self.toolDefinitions.first { $0.id == id }
    }
  }

  private var poolTools: [(id: String, title: String, systemImage: String)] {
    let onBar = Set(UserDefaults.hamster.toolbarToolsOrder)
    return Self.toolDefinitions.filter { !onBar.contains($0.id) }
  }

  // MARK: - 操作 (语义与键盘定制面板一致)

  private func addTool(_ toolID: String) {
    var order = UserDefaults.hamster.toolbarToolsOrder
    if !order.contains(toolID) {
      order.append(toolID)
      UserDefaults.hamster.toolbarToolsOrder = order
    }
    // 从池里加入默认放左侧 (与键盘定制面板一致)。
    UserDefaults.hamster.setToolbarToolSide(toolID, side: .left)
    UserDefaults.hamster.setToolbarToolVisible(toolID, visible: true)
    UserDefaults.hamster.markToolbarToolUserAdded(toolID)
    tableView.reloadData()
  }

  private func removeTool(_ toolID: String) {
    var order = UserDefaults.hamster.toolbarToolsOrder
    order.removeAll { $0 == toolID }
    UserDefaults.hamster.toolbarToolsOrder = order
    UserDefaults.hamster.setToolbarToolVisible(toolID, visible: false)
    UserDefaults.hamster.unmarkToolbarToolUserAdded(toolID)
    tableView.reloadData()
  }

  private func toggleSide(_ toolID: String) {
    let side = UserDefaults.hamster.toolbarToolSide(for: toolID)
    UserDefaults.hamster.setToolbarToolSide(toolID, side: side == .left ? .right : .left)
    tableView.reloadData()
  }
}

extension ToolbarSettingsRootView: UITableViewDataSource {
  func numberOfSections(in tableView: UITableView) -> Int {
    // 菜单按钮 / 工具栏上的工具 / 未上栏的工具 / 恢复默认
    4
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    switch section {
    case 0:
      return keyboardSettingsViewModel.toolbarMenuSettings.first?.items.count ?? 0
    case 1:
      return onBarTools.count
    case 2:
      return poolTools.count
    default:
      return 1
    }
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    switch indexPath.section {
    case 0:
      guard let items = keyboardSettingsViewModel.toolbarMenuSettings.first?.items,
            items.indices.contains(indexPath.row) else { return UITableViewCell() }
      return tableView.dequeueSettingCell(for: items[indexPath.row], at: indexPath)
    case 1:
      guard onBarTools.indices.contains(indexPath.row) else { return UITableViewCell() }
      let tool = onBarTools[indexPath.row]
      let cell = tableView.dequeueReusableCell(withIdentifier: Self.toolCellIdentifier, for: indexPath)
      cell.applyQiziSettingsCellStyle()
      var config = UIListContentConfiguration.cell()
      config.image = QiziIcons.image(tool.systemImage, size: 20)
      config.imageProperties.tintColor = SettingsAppearance.ink
      config.text = tool.title
      config.textProperties.font = SettingsAppearance.rowTitleFont
      config.textProperties.color = SettingsAppearance.ink
      config.secondaryText = UserDefaults.hamster.toolbarToolSide(for: tool.id) == .left ? "左侧" : "右侧"
      config.secondaryTextProperties.font = SettingsAppearance.rowSecondaryFont
      config.secondaryTextProperties.color = SettingsAppearance.ink4
      config.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
      cell.contentConfiguration = config
      cell.accessoryType = .none
      cell.accessoryView = nil
      cell.selectionStyle = .none
      return cell
    case 2:
      guard poolTools.indices.contains(indexPath.row) else { return UITableViewCell() }
      let tool = poolTools[indexPath.row]
      let cell = tableView.dequeueReusableCell(withIdentifier: Self.toolCellIdentifier, for: indexPath)
      cell.applyQiziSettingsCellStyle()
      var config = UIListContentConfiguration.cell()
      config.image = QiziIcons.image(tool.systemImage, size: 20)
      config.imageProperties.tintColor = SettingsAppearance.ink3
      config.text = tool.title
      config.textProperties.font = SettingsAppearance.rowTitleFont
      config.textProperties.color = SettingsAppearance.ink2
      config.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
      cell.contentConfiguration = config
      let addButton = UIButton(type: .system)
      addButton.setImage(UIImage(systemName: "plus.circle"), for: .normal)
      addButton.tintColor = SettingsAppearance.ink
      addButton.accessibilityLabel = "把\(tool.title)加到工具栏"
      addButton.addAction(UIAction { [weak self] _ in
        self?.addTool(tool.id)
      }, for: .touchUpInside)
      cell.accessoryView = addButton
      cell.selectionStyle = .none
      return cell
    default:
      let cell = tableView.dequeueReusableCell(withIdentifier: ButtonTableViewCell.identifier, for: indexPath)
      if let cell = cell as? ButtonTableViewCell {
        cell.updateWithSettingItem(SettingItemModel(
          text: "恢复默认工具栏",
          type: .button,
          buttonAction: { [weak self] in
            UserDefaults.hamster.resetToolbarToolsOrder()
            await MainActor.run { self?.tableView.reloadData() }
          }))
      }
      return cell
    }
  }

  func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
    switch section {
    case 0:
      return SettingsAppearance.headerView(title: "菜单按钮")
    case 1:
      return SettingsAppearance.headerView(title: "工具栏上的工具")
    case 2:
      return poolTools.isEmpty ? nil : SettingsAppearance.headerView(title: "未上栏的工具")
    default:
      return nil
    }
  }

  func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    switch section {
    case 0:
      return keyboardSettingsViewModel.toolbarMenuSettings.first?.footer.map {
        SettingsAppearance.footerView(text: $0)
      }
    case 1:
      return SettingsAppearance.footerView(
        text: "点按一行切换左右摆放, 左滑可移除, 点右上角「编辑」可拖动排序。也可以在键盘里长按工具直接拖动。改完下次弹出键盘生效。收起键固定在最右侧, 不参与定制。")
    case 2:
      return poolTools.isEmpty
        ? nil
        : SettingsAppearance.footerView(text: "点按把工具加到工具栏左侧。")
    default:
      return nil
    }
  }

  // MARK: 排序 (编辑模式)

  func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
    indexPath.section == 1
  }

  func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
    var order = UserDefaults.hamster.toolbarToolsOrder
    guard order.indices.contains(sourceIndexPath.row),
          order.indices.contains(destinationIndexPath.row) else { return }
    let toolID = order.remove(at: sourceIndexPath.row)
    order.insert(toolID, at: destinationIndexPath.row)
    UserDefaults.hamster.toolbarToolsOrder = order
  }
}

extension ToolbarSettingsRootView: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    switch indexPath.section {
    case 1:
      if onBarTools.indices.contains(indexPath.row) {
        toggleSide(onBarTools[indexPath.row].id)
      }
    case 2:
      if poolTools.indices.contains(indexPath.row) {
        addTool(poolTools[indexPath.row].id)
      }
    default:
      break
    }
  }

  func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
    guard indexPath.section == 1, onBarTools.indices.contains(indexPath.row) else { return nil }
    let tool = onBarTools[indexPath.row]
    let removeAction = UIContextualAction(style: .destructive, title: "移除") { [weak self] _, _, completion in
      self?.removeTool(tool.id)
      completion(true)
    }
    let side = UserDefaults.hamster.toolbarToolSide(for: tool.id)
    let sideAction = UIContextualAction(
      style: .normal,
      title: side == .left ? "换到右侧" : "换到左侧"
    ) { [weak self] _, _, completion in
      self?.toggleSide(tool.id)
      completion(true)
    }
    sideAction.backgroundColor = SettingsAppearance.ink
    return UISwipeActionsConfiguration(actions: [removeAction, sideAction])
  }

  func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
    .none
  }

  func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
    false
  }

  func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath, toProposedIndexPath proposedDestinationIndexPath: IndexPath) -> IndexPath {
    // 只允许在"工具栏上的工具"一节内排序。
    guard proposedDestinationIndexPath.section != 1 else { return proposedDestinationIndexPath }
    let lastRow = max(onBarTools.count - 1, 0)
    return IndexPath(row: proposedDestinationIndexPath.section < 1 ? 0 : lastRow, section: 1)
  }
}
