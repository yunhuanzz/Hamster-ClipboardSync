//
//  PersonalDictionaryRootView.swift
//  Hamster
//
//  栖字记忆词管理页根视图 (build-100 反馈 PART C 第 3 项,
//  参考 GistFlow 记忆词管理): 搜索胶囊 + 最近使用/输入次数
//  分段 + 共 N 条 + 白卡列表 (词 + 拼音, 右侧已打 N 次胶囊 +
//  相对时间)。美术与全设置页统一: 冷灰画布 + 白卡大圆角 +
//  墨色强调, 胶囊用本品 capsule 色不抄参考的绿色, 分段控件
//  QiziSegmentedControl 弹簧滑动, 深色跟随系统。
//  没有手动刷新按钮: 页面出现/日志变更时自动刷新
//  (PersonalDictionaryViewController)。
//  数据与动作都在 PersonalDictionaryViewController /
//  PersonalDictionaryStore, 本视图只渲染与转发事件。
//

import HamsterKit
import HamsterUIKit
import UIKit

/// 列表排序方式 (与参考一致两档)。
enum PersonalDictionarySort: Int {
  case recent = 0
  case frequent = 1
}

class PersonalDictionaryRootView: NibLessView {
  private var rows: [PersonalWordRow] = []
  /// 已忘记 (permanent 永久抑制) 行, 单独成区展示/恢复,
  /// 不混在记忆词列表里 (它们已不在候选里出现)。
  private var forgottenRows: [PersonalWordRow] = []
  private var snapshotDate: Date?

  var onSearchTextChanged: ((String) -> Void)?
  var onSortChanged: ((PersonalDictionarySort) -> Void)?
  var onSelectRow: ((PersonalWordRow) -> Void)?
  /// 左滑动作: "pin" 置顶 / "demote" 降权 / "delete" 删除 / "restore" 恢复
  var onSwipeAction: ((String, PersonalWordRow) -> Void)?

  // MARK: 搜索

  private lazy var searchField: UITextField = {
    let field = UITextField()
    field.translatesAutoresizingMaskIntoConstraints = false
    field.placeholder = "搜索记忆词或拼音"
    field.font = .systemFont(ofSize: 16)
    field.textColor = SettingsAppearance.ink
    field.backgroundColor = SettingsAppearance.cardBackgroundColor
    field.layer.cornerRadius = 24
    let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
    icon.tintColor = SettingsAppearance.ink3
    icon.contentMode = .center
    icon.frame = CGRect(x: 0, y: 0, width: 44, height: 48)
    field.leftView = icon
    field.leftViewMode = .always
    field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
    field.rightViewMode = .always
    field.autocapitalizationType = .none
    field.autocorrectionType = .no
    field.returnKeyType = .search
    field.clearButtonMode = .whileEditing
    field.accessibilityLabel = "搜索记忆词或拼音"
    field.addTarget(self, action: #selector(searchTextChanged), for: .editingChanged)
    return field
  }()

  private lazy var sortControl: QiziSegmentedControl = {
    let control = QiziSegmentedControl(titles: ["最近使用", "输入次数"])
    control.translatesAutoresizingMaskIntoConstraints = false
    control.addTarget(self, action: #selector(sortChanged), for: .valueChanged)
    return control
  }()

  private lazy var countLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 14)
    label.textColor = SettingsAppearance.ink3
    return label
  }()

  // MARK: 列表

  private lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.register(PersonalWordCell.self, forCellReuseIdentifier: "PersonalWordCell")
    tableView.dataSource = self
    tableView.delegate = self
    tableView.translatesAutoresizingMaskIntoConstraints = false
    SettingsAppearance.apply(to: tableView)
    tableView.keyboardDismissMode = .onDrag
    return tableView
  }()

  /// 空状态文案 (进表尾文档流, 不浮在列表上与页脚重叠)。
  private var emptyText: String?

  /// 诊断行 (VC 每次 reload 时算好传入, 页脚末尾展示):
  /// 日志条数/最近写入/最近上屏/容器可达, 记忆词为 0 时
  /// 一眼分清键盘没记、记了写不进、还是主 App 读不到。
  var diagnosticText: String?

  override init(frame: CGRect) {
    super.init(frame: frame)
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
  }

  override func constructViewHierarchy() {
    addSubview(searchField)
    addSubview(sortControl)
    addSubview(countLabel)
    addSubview(tableView)
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      searchField.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
      searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      searchField.heightAnchor.constraint(equalToConstant: 48),

      sortControl.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
      sortControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      sortControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      sortControl.heightAnchor.constraint(equalToConstant: 44),

      countLabel.topAnchor.constraint(equalTo: sortControl.bottomAnchor, constant: 14),
      countLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),

      tableView.topAnchor.constraint(equalTo: countLabel.bottomAnchor, constant: 4),
      tableView.bottomAnchor.constraint(equalTo: bottomAnchor),
      tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: trailingAnchor),

    ])
  }

  override func setupAppearance() {
    backgroundColor = SettingsAppearance.pageBackgroundColor
  }

  // MARK: 对外刷新

  func reload(
    rows: [PersonalWordRow], forgottenRows: [PersonalWordRow] = [],
    totalCount: Int, snapshotDate: Date?, emptyText: String?
  ) {
    self.rows = rows
    self.forgottenRows = forgottenRows
    self.snapshotDate = snapshotDate
    countLabel.text = "共 \(totalCount) 条记忆词"
    self.emptyText = emptyText
    tableView.reloadData()
  }

  // MARK: 事件

  @objc private func searchTextChanged() {
    onSearchTextChanged?(searchField.text ?? "")
  }

  @objc private func sortChanged() {
    onSortChanged?(PersonalDictionarySort(rawValue: sortControl.selectedIndex) ?? .recent)
  }
}

extension PersonalDictionaryRootView: UITableViewDataSource {
  /// section 0 = 记忆词, section 1 (有已忘记词时) = 已忘记。
  private func rowsInSection(_ section: Int) -> [PersonalWordRow] {
    section == 0 ? rows : forgottenRows
  }

  func numberOfSections(in tableView: UITableView) -> Int {
    forgottenRows.isEmpty ? 1 : 2
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    rowsInSection(section).count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "PersonalWordCell", for: indexPath)
    let sectionRows = rowsInSection(indexPath.section)
    guard let cell = cell as? PersonalWordCell,
          sectionRows.indices.contains(indexPath.row)
    else { return cell }
    cell.configure(with: sectionRows[indexPath.row], snapshotDate: snapshotDate)
    return cell
  }

  func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
    guard section == 1, !forgottenRows.isEmpty else { return nil }
    return SettingsAppearance.headerView(title: "已忘记 · 永久隐藏 (\(forgottenRows.count))")
  }

  func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
    // 无标题区 (记忆词区) 返回 automaticDimension + nil 视图,
    // 保持 insetGrouped 默认间距, 与改版前一致。
    UITableView.automaticDimension
  }

  func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    let isLastSection = section == numberOfSections(in: tableView) - 1
    // 空状态只挂记忆词区; 说明页脚只挂最后一区, 两区时
    // 不重复。单区时保持原合成页脚 (空状态 + 说明)。
    if section == 0, let emptyText, !isLastSection {
      return Self.emptyStateView(text: emptyText)
    }
    guard isLastSection else { return nil }
    let footer = """
    打字时选过的词会自动记在这里, 不用手动刷新。置顶/提升/手动加词写入自定义短语覆盖层 \
    (与「我的词组」同一份), 改完自动在后台重新部署编进词库; 置顶另在显示层立即排到首位。\
    降权沉到候选末尾, 删除直接隐藏并在下次打开键盘时清掉学习记录。键盘里长按候选选\
    「忘记记忆」的词永久隐藏 (九键/26 键都生效), 在本页「已忘记」区左滑或点按即可恢复, \
    恢复后重新出现、学习从零开始。全部数据只存本机, 不上云。
    """ + (diagnosticText.map { "\n\($0)" } ?? "")
    if section == 0, let emptyText {
      return SettingsAppearance.emptyStateFooterView(emptyText: emptyText, footerText: footer)
    }
    return SettingsAppearance.footerView(text: footer)
  }

  /// 记忆词区空状态 (居中 ink3, 与合成页脚的空状态同款;
  /// 有「已忘记」区时说明页脚在最后一区, 这里只放空状态)。
  private static func emptyStateView(text: String) -> UIView {
    let label = UILabel()
    label.text = text
    label.font = SettingsAppearance.scaledFont(ofSize: 15, textStyle: .subheadline)
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink3
    label.textAlignment = .center
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    let container = UIView()
    container.addSubview(label)
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: container.topAnchor, constant: 40),
      label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
      label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
      label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
    ])
    return container
  }

  func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
    UITableView.automaticDimension
  }
}

extension PersonalDictionaryRootView: UITableViewDelegate {
  private func row(at indexPath: IndexPath) -> PersonalWordRow? {
    let sectionRows = indexPath.section == 0 ? rows : forgottenRows
    guard sectionRows.indices.contains(indexPath.row) else { return nil }
    return sectionRows[indexPath.row]
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    if let row = row(at: indexPath) {
      onSelectRow?(row)
    }
  }

  func tableView(
    _ tableView: UITableView,
    trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
  ) -> UISwipeActionsConfiguration? {
    guard let row = row(at: indexPath) else { return nil }
    var actions: [UIContextualAction] = []
    if row.suppression != nil {
      actions.append(UIContextualAction(style: .normal, title: "恢复") { [weak self] _, _, done in
        self?.onSwipeAction?("restore", row)
        done(true)
      })
    } else {
      let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
        self?.onSwipeAction?("delete", row)
        done(true)
      }
      let demote = UIContextualAction(style: .normal, title: "降权") { [weak self] _, _, done in
        self?.onSwipeAction?("demote", row)
        done(true)
      }
      demote.backgroundColor = SettingsAppearance.ink3
      actions = [delete, demote]
    }
    return UISwipeActionsConfiguration(actions: actions)
  }

  func tableView(
    _ tableView: UITableView,
    leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath
  ) -> UISwipeActionsConfiguration? {
    guard let row = row(at: indexPath),
          row.suppression == nil, row.level != .pinned else { return nil }
    let pin = UIContextualAction(style: .normal, title: "置顶") { [weak self] _, _, done in
      self?.onSwipeAction?("pin", row)
      done(true)
    }
    pin.backgroundColor = SettingsAppearance.ink
    return UISwipeActionsConfiguration(actions: [pin])
  }
}

// MARK: - 词条行

/// 词条行 (参考 GistFlow): 左词 (17 medium) + 拼音 (13 ink3),
/// 右已打 N 次胶囊 (本品 capsule 色) + 相对时间, 尾 chevron。
final class PersonalWordCell: UITableViewCell {
  private let wordLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 17, weight: .medium)
    label.textColor = SettingsAppearance.ink
    return label
  }()

  private let metaLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 13)
    label.textColor = SettingsAppearance.ink3
    return label
  }()

  private let badgeLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 13, weight: .medium)
    label.textColor = SettingsAppearance.ink2
    label.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    label.layer.cornerRadius = 12
    label.layer.masksToBounds = true
    label.textAlignment = .center
    return label
  }()

  private let timeLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 12)
    label.textColor = SettingsAppearance.ink3
    label.textAlignment = .right
    return label
  }()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    applyQiziSettingsCellStyle()
    accessoryType = .disclosureIndicator
    let textStack = UIStackView(arrangedSubviews: [wordLabel, metaLabel])
    textStack.translatesAutoresizingMaskIntoConstraints = false
    textStack.axis = .vertical
    textStack.spacing = 3
    let rightStack = UIStackView(arrangedSubviews: [badgeLabel, timeLabel])
    rightStack.translatesAutoresizingMaskIntoConstraints = false
    rightStack.setContentCompressionResistancePriority(.required, for: .horizontal)
    rightStack.axis = .vertical
    rightStack.alignment = .trailing
    rightStack.spacing = 4
    contentView.addSubview(textStack)
    contentView.addSubview(rightStack)
    NSLayoutConstraint.activate([
      textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
      textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
      rightStack.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.trailingAnchor, constant: 12),
      rightStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
      rightStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      badgeLabel.heightAnchor.constraint(equalToConstant: 24),
      badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(with row: PersonalWordRow, snapshotDate: Date?) {
    wordLabel.text = row.word
    var meta: [String] = []
    if let pinyin = row.pinyin {
      meta.append(pinyin)
    } else if let codeT9 = row.codeT9 {
      meta.append("九键 \(codeT9)")
    } else if let code26 = row.code26 {
      meta.append(code26)
    }
    // 状态 (置顶/手动/降权/删除) 跟在拼音后面, 胶囊留给次数。
    switch row.suppression {
    case .hidden: meta.append("已删除")
    case .demoted: meta.append("已降权")
    case .permanent: meta.append("已忘记 · 永久隐藏")
    case nil:
      if let level = row.level {
        meta.append(level.displayName)
      } else if row.isDisplayPinned {
        meta.append("已置顶")
      }
    }
    metaLabel.text = meta.joined(separator: " · ")
    metaLabel.isHidden = meta.isEmpty

    let badge: String?
    if row.suppression == .permanent {
      // 已忘记不显示旧次数胶囊 (学习已清, 恢复从零记)。
      badge = nil
    } else if let count = row.learnedCount {
      badge = count > 0 ? "已打 \(count) 次" : "已造词"
    } else if let level = row.level {
      badge = level.displayName
    } else if row.isDisplayPinned {
      badge = "已置顶"
    } else {
      badge = nil
    }
    badgeLabel.text = badge.map { "  \($0)  " }
    badgeLabel.isHidden = badge == nil

    // 相对时间用日志的真实上屏时间; 只有快照的旧词退回快照
    // 时间 (近似), 两者都没有就不显示。
    let date = row.suppression == .permanent
      ? (row.suppressionUpdatedAt ?? row.lastUsedAt)
      : (row.lastUsedAt ?? row.overlayUpdatedAt ?? snapshotDate)
    timeLabel.text = date.map { Self.relativeTimeText(from: $0) }
    timeLabel.isHidden = date == nil

    // 已删除/已降权的行整体退后, 一眼能分清状态。
    let dimmed = row.suppression != nil
    wordLabel.textColor = dimmed ? SettingsAppearance.ink3 : SettingsAppearance.ink

    accessibilityLabel = [row.word, metaLabel.text, badge, timeLabel.text]
      .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
  }

  static func relativeTimeText(from date: Date, now: Date = Date()) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    switch seconds {
    case ..<60:
      return "刚刚"
    case ..<3600:
      return "\(Int(seconds / 60)) 分钟前"
    case ..<86400:
      return "\(Int(seconds / 3600)) 小时前"
    case ..<2592000:
      return "\(Int(seconds / 86400)) 天前"
    default:
      let formatter = DateFormatter()
      formatter.dateFormat = "M月d日"
      return formatter.string(from: date)
    }
  }
}
