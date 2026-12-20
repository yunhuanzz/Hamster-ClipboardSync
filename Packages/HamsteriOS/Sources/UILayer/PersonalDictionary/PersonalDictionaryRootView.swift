//
//  PersonalDictionaryRootView.swift
//  Hamster
//
//  栖字个人词库页根视图: 顶部概览卡 (记忆词数/快照时间/刷新/添加),
//  搜索 + 排序分段 (常用/最近/拼音), 下方词条列表, 底部机制说明。
//  美术与全设置页统一: 冷灰画布 + 白卡大圆角 + 墨色强调,
//  分段控件用 QiziSegmentedControl (弹簧滑动), 深色跟随系统。
//  数据与动作都在 PersonalDictionaryViewController /
//  PersonalDictionaryStore, 本视图只渲染与转发事件。
//

import HamsterKit
import HamsterUIKit
import UIKit

/// 列表排序方式。
enum PersonalDictionarySort: Int {
  case frequent = 0
  case recent = 1
  case pinyin = 2
}

class PersonalDictionaryRootView: NibLessView {
  private var rows: [PersonalWordRow] = []

  var onSearchTextChanged: ((String) -> Void)?
  var onSortChanged: ((PersonalDictionarySort) -> Void)?
  var onRefreshSnapshot: (() -> Void)?
  var onAddWord: (() -> Void)?
  var onDeploy: (() -> Void)?
  var onSelectRow: ((PersonalWordRow) -> Void)?
  /// 左滑动作: "pin" 置顶 / "demote" 降权 / "delete" 删除 / "restore" 恢复
  var onSwipeAction: ((String, PersonalWordRow) -> Void)?

  // MARK: 顶部概览卡

  private lazy var summaryLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 15)
    label.textColor = SettingsAppearance.ink2
    label.numberOfLines = 0
    return label
  }()

  private lazy var refreshButton = makePillButton(title: "刷新记忆词", filled: false) { [weak self] in
    self?.onRefreshSnapshot?()
  }

  private lazy var addButton = makePillButton(title: "添加词", filled: true) { [weak self] in
    self?.onAddWord?()
  }

  private lazy var headerCard: UIView = {
    let card = UIView()
    card.translatesAutoresizingMaskIntoConstraints = false
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 20
    let buttonRow = UIStackView(arrangedSubviews: [refreshButton, addButton])
    buttonRow.translatesAutoresizingMaskIntoConstraints = false
    buttonRow.axis = .horizontal
    buttonRow.spacing = 10
    buttonRow.distribution = .fillEqually
    card.addSubview(summaryLabel)
    card.addSubview(buttonRow)
    NSLayoutConstraint.activate([
      summaryLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
      summaryLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
      summaryLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
      buttonRow.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 14),
      buttonRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      buttonRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
      buttonRow.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
      buttonRow.heightAnchor.constraint(equalToConstant: 44),
    ])
    return card
  }()

  // MARK: 部署提示条 (覆盖层改动后出现)

  private lazy var deployLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.text = "置顶/提升的权重已写入覆盖层, 重新部署后编进词库 (置顶与降权已立即生效)。"
    label.font = .systemFont(ofSize: 13)
    label.textColor = SettingsAppearance.ink2
    label.numberOfLines = 0
    return label
  }()

  private lazy var deployButton = makePillButton(title: "重新部署", filled: true) { [weak self] in
    self?.onDeploy?()
  }

  private lazy var deployBanner: UIView = {
    let banner = UIView()
    banner.translatesAutoresizingMaskIntoConstraints = false
    banner.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    banner.layer.cornerRadius = 16
    banner.isHidden = true
    banner.addSubview(deployLabel)
    banner.addSubview(deployButton)
    NSLayoutConstraint.activate([
      deployLabel.topAnchor.constraint(equalTo: banner.topAnchor, constant: 12),
      deployLabel.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 16),
      deployLabel.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -16),
      deployButton.topAnchor.constraint(equalTo: deployLabel.bottomAnchor, constant: 10),
      deployButton.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 16),
      deployButton.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -16),
      deployButton.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -12),
      deployButton.heightAnchor.constraint(equalToConstant: 40),
    ])
    return banner
  }()

  // MARK: 搜索 + 排序

  private lazy var searchField: UITextField = {
    let field = UITextField()
    field.translatesAutoresizingMaskIntoConstraints = false
    field.placeholder = "搜索词 / 拼音 / 九键码"
    field.font = .systemFont(ofSize: 16)
    field.textColor = SettingsAppearance.ink
    field.backgroundColor = SettingsAppearance.cardBackgroundColor
    field.layer.cornerRadius = 16
    field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
    field.leftViewMode = .always
    field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
    field.rightViewMode = .always
    field.autocapitalizationType = .none
    field.autocorrectionType = .no
    field.returnKeyType = .search
    field.clearButtonMode = .whileEditing
    field.addTarget(self, action: #selector(searchTextChanged), for: .editingChanged)
    return field
  }()

  private lazy var sortControl: QiziSegmentedControl = {
    let control = QiziSegmentedControl(titles: ["常用", "最近", "拼音"])
    control.translatesAutoresizingMaskIntoConstraints = false
    control.addTarget(self, action: #selector(sortChanged), for: .valueChanged)
    return control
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

  private lazy var emptyLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = .systemFont(ofSize: 15)
    label.textColor = SettingsAppearance.ink3
    label.textAlignment = .center
    label.numberOfLines = 0
    label.isHidden = true
    return label
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
    deployBannerCollapsedHeight.isActive = true
  }

  override func constructViewHierarchy() {
    addSubview(headerCard)
    addSubview(deployBanner)
    addSubview(searchField)
    addSubview(sortControl)
    addSubview(tableView)
    addSubview(emptyLabel)
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      headerCard.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
      headerCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      headerCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

      deployBanner.topAnchor.constraint(equalTo: headerCard.bottomAnchor, constant: 10),
      deployBanner.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      deployBanner.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

      searchField.topAnchor.constraint(equalTo: deployBanner.bottomAnchor, constant: 10),
      searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      searchField.heightAnchor.constraint(equalToConstant: 48),

      sortControl.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
      sortControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      sortControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      sortControl.heightAnchor.constraint(equalToConstant: 40),

      tableView.topAnchor.constraint(equalTo: sortControl.bottomAnchor, constant: 4),
      tableView.bottomAnchor.constraint(equalTo: bottomAnchor),
      tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: trailingAnchor),

      emptyLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
      emptyLabel.topAnchor.constraint(equalTo: tableView.topAnchor, constant: 48),
      emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
      emptyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -32),
    ])
  }

  override func setupAppearance() {
    backgroundColor = SettingsAppearance.pageBackgroundColor
  }

  // MARK: 对外刷新

  func reload(rows: [PersonalWordRow], summary: String, emptyText: String?) {
    self.rows = rows
    summaryLabel.text = summary
    emptyLabel.text = emptyText
    emptyLabel.isHidden = emptyText == nil
    tableView.reloadData()
  }

  private lazy var deployBannerCollapsedHeight: NSLayoutConstraint =
    deployBanner.heightAnchor.constraint(equalToConstant: 0)

  func setDeployBannerVisible(_ visible: Bool) {
    guard deployBanner.isHidden == visible else { return }
    if visible {
      deployBanner.isHidden = false
      deployBannerCollapsedHeight.isActive = false
    }
    QiziMotion.spring(duration: 0.4, damping: 0.85) { [self] in
      if !visible {
        deployBannerCollapsedHeight.isActive = true
      }
      layoutIfNeeded()
    } completion: { [self] _ in
      if !visible {
        deployBanner.isHidden = true
      }
    }
  }

  // MARK: 事件

  @objc private func searchTextChanged() {
    onSearchTextChanged?(searchField.text ?? "")
  }

  @objc private func sortChanged() {
    onSortChanged?(PersonalDictionarySort(rawValue: sortControl.selectedIndex) ?? .frequent)
  }

  private func makePillButton(title: String, filled: Bool, action: @escaping () -> Void) -> UIButton {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
    button.layer.cornerRadius = 16
    if filled {
      button.backgroundColor = SettingsAppearance.ink
      button.setTitleColor(SettingsAppearance.onInkTextColor, for: .normal)
    } else {
      button.backgroundColor = SettingsAppearance.capsuleBackgroundColor
      button.setTitleColor(SettingsAppearance.ink, for: .normal)
    }
    button.addAction(UIAction { _ in
      QiziMotion.pressBounce(button)
      action()
    }, for: .touchUpInside)
    return button
  }
}

extension PersonalDictionaryRootView: UITableViewDataSource {
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    rows.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "PersonalWordCell", for: indexPath) as! PersonalWordCell
    cell.configure(with: rows[indexPath.row])
    return cell
  }

  func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
    nil
  }

  func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    SettingsAppearance.footerView(text: """
    机制说明: 记忆词来自 Rime 同步导出的只读快照 (userdb 没有逐条改权重的接口), \
    快照时间见上方, 点「刷新记忆词」重新导出。置顶/提升/手动加词写入自定义短语覆盖层 \
    (custom_phrase.txt, 与「我的词组」同一份), 重新部署后编进词库; 置顶另在显示层立即排到首位。\
    降权/删除走显示层 (覆盖层写低权重只会更靠前): 降权沉到候选末尾, 删除直接隐藏, \
    并在下次打开键盘时清掉学习记录。全部数据只存本机, 不上云。
    """)
  }

  func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
    UITableView.automaticDimension
  }
}

extension PersonalDictionaryRootView: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    onSelectRow?(rows[indexPath.row])
  }

  func tableView(
    _ tableView: UITableView,
    trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
  ) -> UISwipeActionsConfiguration? {
    let row = rows[indexPath.row]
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
    let row = rows[indexPath.row]
    guard row.suppression == nil, row.level != .pinned else { return nil }
    let pin = UIContextualAction(style: .normal, title: "置顶") { [weak self] _, _, done in
      self?.onSwipeAction?("pin", row)
      done(true)
    }
    pin.backgroundColor = SettingsAppearance.ink
    return UISwipeActionsConfiguration(actions: [pin])
  }
}

// MARK: - 词条行

/// 词条行: 词 (17 medium) + 拼音/学习次数 (13 ink3) + 状态胶囊。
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
    label.font = .systemFont(ofSize: 12, weight: .medium)
    label.textColor = SettingsAppearance.ink2
    label.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    label.layer.cornerRadius = 10
    label.layer.masksToBounds = true
    label.textAlignment = .center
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
    contentView.addSubview(textStack)
    contentView.addSubview(badgeLabel)
    NSLayoutConstraint.activate([
      textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
      textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
      badgeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.trailingAnchor, constant: 12),
      badgeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
      badgeLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      badgeLabel.heightAnchor.constraint(equalToConstant: 22),
      badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 52),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(with row: PersonalWordRow) {
    wordLabel.text = row.word
    var meta: [String] = []
    if let pinyin = row.pinyin {
      meta.append(pinyin)
    } else if let codeT9 = row.codeT9 {
      meta.append("九键 \(codeT9)")
    } else if let code26 = row.code26 {
      meta.append(code26)
    }
    if let count = row.learnedCount {
      meta.append(count > 0 ? "学习 ×\(count)" : "已造词")
    }
    metaLabel.text = meta.joined(separator: " · ")
    metaLabel.isHidden = meta.isEmpty

    let badge: String?
    switch row.suppression {
    case .hidden: badge = "已删除"
    case .demoted: badge = "已降权"
    case nil:
      if let level = row.level {
        badge = level.displayName
      } else if row.isDisplayPinned {
        badge = "已置顶"
      } else {
        badge = nil
      }
    }
    badgeLabel.text = badge.map { "  \($0)  " }
    badgeLabel.isHidden = badge == nil
    // 已删除/已降权的行整体退后, 一眼能分清状态。
    let dimmed = row.suppression != nil
    wordLabel.textColor = dimmed ? SettingsAppearance.ink3 : SettingsAppearance.ink
  }
}
