//
//  KeyboardLayoutRootView.swift
//
//
//  Created by morse on 2023/9/13.
//

import Combine
import HamsterKeyboardKit
import HamsterUIKit
import UIKit

class KeyboardLayoutRootView: NibLessView {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private var subscriptions = Set<AnyCancellable>()

  private lazy var listView: UICollectionView = {
    let layout = UICollectionViewCompositionalLayout { _, layoutEnvironment in
      var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
      configuration.footerMode = .supplementary

      // 只列内置拼音布局 (自定义布局已从 UI 过滤, 配置保留),
      // 左滑只进该布局的设置。
      configuration.trailingSwipeActionsConfigurationProvider = { [unowned self] indexPath in
        let item = diffableDataSource.snapshot(for: indexPath.section).items[indexPath.item]
        let action = UIContextualAction(style: .normal, title: "设置", handler: { [unowned self] _, _, completion in
          keyboardSettingsAction(item.keyboardType)
          completion(true)
        })
        action.backgroundColor = SettingsAppearance.ink
        return UISwipeActionsConfiguration(actions: [action])
      }

      let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: layoutEnvironment)
      return section
    }

    let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
    view.delegate = self
    view.allowsSelection = false
    view.backgroundColor = SettingsAppearance.pageBackgroundColor
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  private lazy var diffableDataSource: UICollectionViewDiffableDataSource<Int, KeyboardSettingsViewModel.KeyboardLayoutItem> = {
    let dataSource = makeDataSource()
    return dataSource
  }()

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel

    super.init(frame: .zero)

    addSubview(listView)
    listView.fillSuperview()

    keyboardSettingsViewModel.reloadRootViewPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] _ in
        loadDataSource()
      }
      .store(in: &subscriptions)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()

    if let _ = window {
      loadDataSource()
    }
  }
}

extension KeyboardLayoutRootView {
  func loadDataSource() {
    self.diffableDataSource.apply(keyboardSettingsViewModel.initKeyboardLayoutDataSource(), animatingDifferences: false)
  }

  func cellRegistration() -> UICollectionView.CellRegistration<KeyboardLayoutCell, KeyboardSettingsViewModel.KeyboardLayoutItem> {
    UICollectionView.CellRegistration { cell, _, item in
      cell.updateWithSettingItem(item)
//      if !item.isCustom {
//        cell.accessories = [.disclosureIndicator()]
//      }
    }
  }

  /// 页脚配置
  func footerRegistration() -> UICollectionView.SupplementaryRegistration<UICollectionViewListCell> {
    UICollectionView.SupplementaryRegistration(elementKind: UICollectionView.elementKindSectionFooter) { footerView, _, _ in
      var configuration = footerView.defaultContentConfiguration()
      configuration.text = """
      点选一行切换主键盘; 向左滑动一行可进入该布局的按键设置, 点右侧齿轮也可以。拼音词库在打字与拼音页统一设置。
      """
      configuration.textProperties.font = SettingsAppearance.sectionFont
      configuration.textProperties.color = SettingsAppearance.ink3
      footerView.contentConfiguration = configuration
    }
  }

  func makeDataSource() -> UICollectionViewDiffableDataSource<Int, KeyboardSettingsViewModel.KeyboardLayoutItem> {
    let cellRegistration = cellRegistration()
    let footerRegistration = footerRegistration()

    let dataSource = UICollectionViewDiffableDataSource<Int, KeyboardSettingsViewModel.KeyboardLayoutItem>(
      collectionView: listView,
      cellProvider: { collectionView, indexPath, item in
        collectionView.dequeueConfiguredReusableCell(
          using: cellRegistration,
          for: indexPath,
          item: item
        )
      }
    )

    dataSource.supplementaryViewProvider = { collectionView, elementKind, indexPath -> UICollectionReusableView? in
      if elementKind == UICollectionView.elementKindSectionFooter {
        return collectionView.dequeueConfiguredReusableSupplementary(using: footerRegistration, for: indexPath)
      }
      return nil
    }

    return dataSource
  }

  /// 内置键盘设置页面
  func keyboardSettingsAction(_ keyboardType: KeyboardType) {
    guard !keyboardType.isCustom else { return }
    keyboardSettingsViewModel.settingsKeyboardType = keyboardType
    keyboardSettingsViewModel.useKeyboardTypeSubject.send(keyboardType)
  }
}

extension KeyboardLayoutRootView: UICollectionViewDelegate {
//  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
//    let keyboardType = diffableDataSource.snapshot(for: indexPath.section).items[indexPath.item]
//    keyboardSettingsViewModel.useKeyboardType = keyboardType
//    collectionView.deselectItem(at: indexPath, animated: false)
//  }
}
