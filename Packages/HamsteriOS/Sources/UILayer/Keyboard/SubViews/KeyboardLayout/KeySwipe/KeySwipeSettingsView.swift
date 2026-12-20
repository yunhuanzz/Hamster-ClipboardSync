//
//  KeySwipeSettingsView.swift
//
//
//  Created by morse on 2023/9/15.
//

import HamsterKeyboardKit
import HamsterUIKit
import UIKit

/// 按键划动设置
class KeySwipeSettingsView: NibLessView {
  private let KeyboardSettingsViewModel: KeyboardSettingsViewModel
  private var keyboardType: KeyboardType? = nil
  private var key: Key? = nil
  private var settingItems: [SettingSectionModel]? = nil
  private let saveKeyHandled: ((Key) -> Void)? = nil

  lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.registerSettingCells()

    tableView.dataSource = self
    tableView.delegate = self
    tableView.translatesAutoresizingMaskIntoConstraints = false

    SettingsAppearance.apply(to: tableView)
    return tableView
  }()

  init(KeyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.KeyboardSettingsViewModel = KeyboardSettingsViewModel

    super.init(frame: .zero)

    setupView()
  }

  func setupView() {
    backgroundColor = SettingsAppearance.pageBackgroundColor
    addSubview(tableView)
    NSLayoutConstraint.activate([
      tableView.topAnchor.constraint(equalTo: topAnchor),
      tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
      tableView.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
    ])
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if let _ = window {
      if let key = key, let keyboardType = keyboardType {
        updateWithKey(key, for: keyboardType)
      }
    }
  }

  /// 更新 KeySwipeSettingsView 视图
  func updateWithKey(_ key: Key, for keyboardType: KeyboardType) {
    self.key = key
    self.keyboardType = keyboardType
    self.settingItems = KeyboardSettingsViewModel.getSettingsItems(key, keyboardType: keyboardType)
    tableView.reloadData()
  }
}

extension KeySwipeSettingsView: UITableViewDataSource {
  func numberOfSections(in tableView: UITableView) -> Int {
    settingItems?.count ?? 0
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    settingItems?[section].items.count ?? 0
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    guard let setting = settingItems?[indexPath.section].items[indexPath.row] else {
      return UITableViewCell(frame: .zero)
    }

    return tableView.dequeueSettingCell(for: setting, at: indexPath)
  }
}

extension KeySwipeSettingsView: UITableViewDelegate {}
