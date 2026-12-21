//
//  SettingsListRootView.swift
//  Hamster
//
//  通用设置列表根视图: insetGrouped 分组卡 + QiziTheme 外观,
//  行数据由 sectionsProvider 提供 ([SettingSectionModel]),
//  只在 reloadSections() 时取一次并缓存: dataSource 每个回调
//  (组数/行数/每 cell/组头组尾) 都现取会把整页模型重建
//  几十次, 滚动时 cell 复用直接卡 (build-105 打字与拼音
//  滑动卡顿的主因之一)。
//  以前每个设置子页各抄一份 tableView 样板, 现在统一走这里:
//  分组标题/页脚、行渲染、点按分发 (navigation 跳转 / button 执行)
//  都只有一份实现, 内页美术不会再各走各的。
//

import Combine
import HamsterUIKit
import UIKit

class SettingsListRootView: NibLessView {
  private let sectionsProvider: () -> [SettingSectionModel]
  private var subscriptions = Set<AnyCancellable>()

  /// 缓存的行数据: reloadSections() 时刷新, 滚动期只读。
  private var cachedSections: [SettingSectionModel] = []

  /// 表头/表尾上次测高时的表宽: 宽度没变就不重测
  /// (systemLayoutSizeFitting 要走完整棵约束树, 表头是
  /// 几十个迷你键格的布局选择器, 每次 layout 都测很贵)。
  private var lastHeaderFittingWidth: CGFloat = 0
  private var lastFooterFittingWidth: CGFloat = 0

  let tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.registerSettingCells()
    SettingsAppearance.apply(to: tableView)
    tableView.sectionHeaderHeight = UITableView.automaticDimension
    tableView.estimatedSectionHeaderHeight = 38
    tableView.sectionFooterHeight = UITableView.automaticDimension
    tableView.estimatedSectionFooterHeight = 30
    return tableView
  }()

  /// - Parameters:
  ///   - sectionsProvider: 每次 reload 时重新取行数据 (支持折叠显隐)。
  ///   - headerView: 可选表头 (如关于页的品牌头)。
  ///   - reloadPublisher: 可选刷新信号 (同步完成/折叠状态变化等)。
  init(
    frame: CGRect = .zero,
    headerView: UIView? = nil,
    footerView: UIView? = nil,
    reloadPublisher: AnyPublisher<Bool, Never>? = nil,
    sectionsProvider: @escaping () -> [SettingSectionModel]
  ) {
    self.sectionsProvider = sectionsProvider
    super.init(frame: frame)
    backgroundColor = SettingsAppearance.pageBackgroundColor
    tableView.dataSource = self
    tableView.delegate = self
    tableView.tableHeaderView = headerView
    tableView.tableFooterView = footerView
    addSubview(tableView)
    tableView.fillSuperview()

    reloadPublisher?
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.reloadSections()
      }
      .store(in: &subscriptions)
  }

  /// 重新取行数据并刷新列表。外部要刷新本页时调这个,
  /// 不要直接 tableView.reloadData() (那只重排 cell,
  /// 行数据还是缓存里的旧值)。
  func reloadSections() {
    cachedSections = sectionsProvider()
    tableView.reloadData()
  }

  /// 表头/表尾按表宽自适应高度 (如打字与拼音的布局选择器与
  /// 预览键盘按钮): tableHeaderView/tableFooterView 只认 frame,
  /// 这里用 Auto Layout fitting size 算高, 宽度变化时重算。
  override func layoutSubviews() {
    super.layoutSubviews()
    sizeTableAccessoryView(tableView.tableHeaderView, isHeader: true)
    sizeTableAccessoryView(tableView.tableFooterView, isHeader: false)
  }

  private func sizeTableAccessoryView(_ accessoryView: UIView?, isHeader: Bool) {
    guard let accessoryView, tableView.bounds.width > 0 else { return }
    // 宽度没变直接跳过测高 (字号变化在 traitCollectionDidChange
    // 里清掉记录, 下一轮 layout 会重测)。
    let lastWidth = isHeader ? lastHeaderFittingWidth : lastFooterFittingWidth
    guard abs(lastWidth - tableView.bounds.width) > 0.5 else { return }
    if isHeader {
      lastHeaderFittingWidth = tableView.bounds.width
    } else {
      lastFooterFittingWidth = tableView.bounds.width
    }
    let targetSize = CGSize(width: tableView.bounds.width, height: UIView.layoutFittingCompressedSize.height)
    let height = accessoryView.systemLayoutSizeFitting(
      targetSize,
      withHorizontalFittingPriority: .required,
      verticalFittingPriority: .fittingSizeLevel).height
    guard height > 0, abs(accessoryView.frame.height - height) > 0.5
      || abs(accessoryView.frame.width - tableView.bounds.width) > 0.5 else { return }
    accessoryView.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: height)
    // 重新赋值才触发 table 重新排版。
    if isHeader {
      tableView.tableHeaderView = accessoryView
    } else {
      tableView.tableFooterView = accessoryView
    }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil {
      reloadSections()
    }
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.preferredContentSizeCategory
      != previousTraitCollection?.preferredContentSizeCategory {
      // 字号变了表头/表尾高度会变, 允许下一轮 layout 重测。
      lastHeaderFittingWidth = 0
      lastFooterFittingWidth = 0
      setNeedsLayout()
    }
  }

  private func item(at indexPath: IndexPath) -> SettingItemModel? {
    guard cachedSections.indices.contains(indexPath.section) else { return nil }
    let items = cachedSections[indexPath.section].items
    guard items.indices.contains(indexPath.row) else { return nil }
    return items[indexPath.row]
  }
}

extension SettingsListRootView: UITableViewDataSource {
  func numberOfSections(in tableView: UITableView) -> Int {
    cachedSections.count
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    guard cachedSections.indices.contains(section) else { return 0 }
    return cachedSections[section].items.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    guard let setting = item(at: indexPath) else { return UITableViewCell() }
    return tableView.dequeueSettingCell(for: setting, at: indexPath)
  }

  func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
    guard cachedSections.indices.contains(section) else { return nil }
    let title = cachedSections[section].title
    guard !title.isEmpty else { return nil }
    return SettingsAppearance.headerView(title: title)
  }

  func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    guard cachedSections.indices.contains(section), let footer = cachedSections[section].footer, !footer.isEmpty else {
      return nil
    }
    return SettingsAppearance.footerView(text: footer)
  }
}

extension SettingsListRootView: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard let setting = item(at: indexPath) else { return }
    switch setting.type {
    case .navigation:
      setting.navigationAction?()
    case .settings:
      // 带数值展示的动作行 (如关于页版本/许可证): 点按执行 buttonAction。
      if let action = setting.buttonAction {
        Task { try? await action() }
      } else {
        setting.navigationAction?()
      }
    default:
      break
    }
  }
}

extension UITableView {
  /// 注册全部设置行 cell 类型。
  func registerSettingCells() {
    register(SettingTableViewCell.self, forCellReuseIdentifier: SettingTableViewCell.identifier)
    register(ToggleTableViewCell.self, forCellReuseIdentifier: ToggleTableViewCell.identifier)
    register(TextFieldTableViewCell.self, forCellReuseIdentifier: TextFieldTableViewCell.identifier)
    register(ButtonTableViewCell.self, forCellReuseIdentifier: ButtonTableViewCell.identifier)
    register(PullDownMenuCell.self, forCellReuseIdentifier: PullDownMenuCell.identifier)
    register(SliderTableViewCell.self, forCellReuseIdentifier: SliderTableViewCell.identifier)
    register(SegmentedTableViewCell.self, forCellReuseIdentifier: SegmentedTableViewCell.identifier)
  }

  /// 按 SettingItemModel.type 取对应 cell 并配置 (唯一的行渲染分发)。
  func dequeueSettingCell(for setting: SettingItemModel, at indexPath: IndexPath) -> UITableViewCell {
    switch setting.type {
    case .navigation, .settings:
      let cell = dequeueReusableCell(withIdentifier: SettingTableViewCell.identifier, for: indexPath)
      (cell as? SettingTableViewCell)?.updateWithSettingItem(setting)
      return cell
    case .toggle:
      let cell = dequeueReusableCell(withIdentifier: ToggleTableViewCell.identifier, for: indexPath)
      (cell as? ToggleTableViewCell)?.updateWithSettingItem(setting)
      return cell
    case .textField:
      let cell = dequeueReusableCell(withIdentifier: TextFieldTableViewCell.identifier, for: indexPath)
      (cell as? TextFieldTableViewCell)?.updateWithSettingItem(setting)
      return cell
    case .button:
      let cell = dequeueReusableCell(withIdentifier: ButtonTableViewCell.identifier, for: indexPath)
      (cell as? ButtonTableViewCell)?.updateWithSettingItem(setting)
      return cell
    case .pullDown:
      let cell = dequeueReusableCell(withIdentifier: PullDownMenuCell.identifier, for: indexPath)
      (cell as? PullDownMenuCell)?.updateWithSettingItem(setting)
      return cell
    case .step:
      let cell = dequeueReusableCell(withIdentifier: SliderTableViewCell.identifier, for: indexPath)
      (cell as? SliderTableViewCell)?.updateWithSettingItem(setting)
      return cell
    case .segmented:
      let cell = dequeueReusableCell(withIdentifier: SegmentedTableViewCell.identifier, for: indexPath)
      (cell as? SegmentedTableViewCell)?.updateWithSettingItem(setting)
      return cell
    }
  }
}
