//
//  ClipboardHistoryViewController.swift
//  Hamster
//
//  栖字剪贴板历史页: 键盘里记录的最近 20 条文本 (共享
//  UserDefaults.clipboardHistory, 与键盘剪贴板面板同一份数据)。
//  点一行复制, 左滑删除, 顶部可清空。跨设备同步设置在
//  「剪贴板与跨设备」卡, 本页只管本机历史。
//

import HamsterKit
import HamsterUIKit
import ProgressHUD
import UIKit

class ClipboardHistoryViewController: NibLessViewController {
  private var items: [String] = []

  private lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "ClipboardHistoryCell")
    tableView.dataSource = self
    tableView.delegate = self
    tableView.translatesAutoresizingMaskIntoConstraints = false
    SettingsAppearance.apply(to: tableView)
    return tableView
  }()

  private lazy var emptyLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.text = "还没有剪贴板历史。\n在键盘里复制/粘贴过的内容会出现在这里。"
    label.font = .systemFont(ofSize: 15)
    label.textColor = SettingsAppearance.ink3
    label.textAlignment = .center
    label.numberOfLines = 0
    label.isHidden = true
    return label
  }()

  override func loadView() {
    title = "剪贴板历史"
    let root = UIView()
    root.backgroundColor = SettingsAppearance.pageBackgroundColor
    root.addSubview(tableView)
    root.addSubview(emptyLabel)
    NSLayoutConstraint.activate([
      tableView.topAnchor.constraint(equalTo: root.topAnchor),
      tableView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      tableView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      emptyLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
      emptyLabel.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 64),
      emptyLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
      emptyLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
    ])
    view = root
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      title: "清空", style: .plain, target: self, action: #selector(clearAll))
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    reload()
  }

  private func reload() {
    items = UserDefaults.hamster.clipboardHistory
    emptyLabel.isHidden = !items.isEmpty
    navigationItem.rightBarButtonItem?.isEnabled = !items.isEmpty
    tableView.reloadData()
  }

  @objc private func clearAll() {
    let alert = UIAlertController(
      title: "清空剪贴板历史?",
      message: "只清本机历史记录, 不影响系统剪贴板当前内容。",
      preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
      UserDefaults.hamster.clipboardHistory = []
      self?.reload()
    })
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    present(alert, animated: true)
  }
}

extension ClipboardHistoryViewController: UITableViewDataSource {
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    items.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "ClipboardHistoryCell", for: indexPath)
    cell.applyQiziSettingsCellStyle()
    var content = cell.defaultContentConfiguration()
    content.text = items[indexPath.row]
    content.textProperties.font = SettingsAppearance.rowTitleFont
    content.textProperties.color = SettingsAppearance.ink
    content.textProperties.numberOfLines = 3
    content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20)
    cell.contentConfiguration = content
    return cell
  }

  func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    SettingsAppearance.footerView(text: "最多保留最近 20 条文本, 只存本机。点一行复制到系统剪贴板。")
  }

  func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
    UITableView.automaticDimension
  }
}

extension ClipboardHistoryViewController: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    UIPasteboard.general.string = items[indexPath.row]
    ProgressHUD.success("已复制", interaction: false, delay: 1.2)
  }

  func tableView(
    _ tableView: UITableView,
    trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
  ) -> UISwipeActionsConfiguration? {
    let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
      guard let self, self.items.indices.contains(indexPath.row) else {
        done(false)
        return
      }
      self.items.remove(at: indexPath.row)
      UserDefaults.hamster.clipboardHistory = self.items
      self.reload()
      done(true)
    }
    return UISwipeActionsConfiguration(actions: [delete])
  }
}
