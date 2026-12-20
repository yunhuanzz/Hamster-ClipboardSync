//
//  StanderSystemKeyboardSettingsView.swift
//
//
//  Created by morse on 2023/9/13.
//

import Combine
import HamsterUIKit
import UIKit

/// 中文标准键盘设置
class ChineseStanderSystemKeyboardSettingsView: NibLessView {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private var subscriptions = Set<AnyCancellable>()

  lazy var segmentedControl: QiziSegmentedControl = {
    let tags = ["设置", "划动设置"]
    let segmentedControl = QiziSegmentedControl(titles: tags)
    segmentedControl.translatesAutoresizingMaskIntoConstraints = false
    segmentedControl.addTarget(
      keyboardSettingsViewModel,
      action: #selector(keyboardSettingsViewModel.chineseLayoutSegmentChangeAction(_:)),
      for: .valueChanged)
    return segmentedControl
  }()

  lazy var contentContainerView: UIView = {
    let view = UIView(frame: .zero)
    view.backgroundColor = SettingsAppearance.pageBackgroundColor
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.registerSettingCells()

    tableView.dataSource = self
    tableView.delegate = self
    tableView.translatesAutoresizingMaskIntoConstraints = false

    SettingsAppearance.apply(to: tableView)
    tableView.sectionHeaderHeight = UITableView.automaticDimension
    tableView.estimatedSectionHeaderHeight = 38
    tableView.sectionFooterHeight = UITableView.automaticDimension
    tableView.estimatedSectionFooterHeight = 30
    return tableView
  }()

  lazy var swipeSettingView: UIView = {
    let view = ChineseStanderSystemKeyboardSwipeSettingsView(keyboardSettingsViewModel: keyboardSettingsViewModel)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel

    super.init(frame: .zero)

    backgroundColor = SettingsAppearance.pageBackgroundColor
    setupView()
  }

  func setupView() {
    addSubview(segmentedControl)
    addSubview(contentContainerView)
    NSLayoutConstraint.activate([
      segmentedControl.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
      segmentedControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      segmentedControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
      segmentedControl.heightAnchor.constraint(equalToConstant: 36),

      contentContainerView.topAnchor.constraint(equalTo: segmentedControl.bottomAnchor),
      contentContainerView.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
      contentContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
      contentContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])

    contentContainerView.addSubview(tableView)
    contentContainerView.addSubview(swipeSettingView)
    tableView.fillSuperview()
    swipeSettingView.fillSuperview()
    swipeSettingView.isHidden = true

    keyboardSettingsViewModel.segmentActionPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] action in
        switch action {
        case .chineseLayoutSettings:
          tableView.isHidden = false
          swipeSettingView.isHidden = true
        case .chineseLayoutSwipeSettings:
          tableView.isHidden = true
          swipeSettingView.isHidden = false
//        default:
//          return
        }
      }
      .store(in: &subscriptions)

    // 换词库后刷新下拉行的显示值 (PullDownMenuCell 同一个 item
    // 不会自己重读 textValue, 要整个表重载一次)。
    keyboardSettingsViewModel.reloadSettingsListPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] _ in
        tableView.reloadData()
      }
      .store(in: &subscriptions)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()

    if let _ = window {
      keyboardSettingsViewModel.chineseLayoutSegmentChangeAction(segmentedControl)
    }
  }
}

extension ChineseStanderSystemKeyboardSettingsView: UITableViewDataSource {
  func numberOfSections(in tableView: UITableView) -> Int {
    return keyboardSettingsViewModel.chineseStanderSystemKeyboardSettingsItems.count
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    return keyboardSettingsViewModel.chineseStanderSystemKeyboardSettingsItems[section].items.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let setting = keyboardSettingsViewModel.chineseStanderSystemKeyboardSettingsItems[indexPath.section].items[indexPath.row]
    return tableView.dequeueSettingCell(for: setting, at: indexPath)
  }

  func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
    let title = keyboardSettingsViewModel.chineseStanderSystemKeyboardSettingsItems[section].title
    return title.isEmpty ? nil : SettingsAppearance.headerView(title: title)
  }

  func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    guard let footer = keyboardSettingsViewModel.chineseStanderSystemKeyboardSettingsItems[section].footer else {
      return nil
    }
    return SettingsAppearance.footerView(text: footer)
  }
}

extension ChineseStanderSystemKeyboardSettingsView: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    let setting = keyboardSettingsViewModel.chineseStanderSystemKeyboardSettingsItems[indexPath.section].items[indexPath.row]
    setting.navigationAction?()
    tableView.deselectRow(at: indexPath, animated: false)
  }
}
