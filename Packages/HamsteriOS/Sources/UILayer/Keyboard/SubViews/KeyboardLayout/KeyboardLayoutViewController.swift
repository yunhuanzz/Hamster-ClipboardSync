//
//  KeyboardLayoutViewController.swift
//
//
//  Created by morse on 2023/9/5.
//

import Combine
import HamsterUIKit
import UIKit

/// 键盘布局
class KeyboardLayoutViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  private var subscriptions = Set<AnyCancellable>()

  private lazy var rootView: KeyboardLayoutRootView = {
    let view = KeyboardLayoutRootView(keyboardSettingsViewModel: keyboardSettingsViewModel)
    return view
  }()

  private lazy var layoutSettingsViewController: LayoutSettingsViewController = {
    let vc = LayoutSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
    return vc
  }()

  private lazy var keySwipeSettingsViewController: KeySwipeSettingsViewController = {
    let vc = KeySwipeSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
    return vc
  }()

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel

    super.init()
  }

  override func loadView() {
    title = "键盘布局"
    view = rootView
    // 自定义布局导入入口已移除 (自定义布局不再出现在 UI 里);
    // 底层导入逻辑与已存配置保留, 不在此暴露。

    keyboardSettingsViewModel.useKeyboardTypePublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] _ in
        self.navigationController?.pushViewController(layoutSettingsViewController, animated: true)
      }
      .store(in: &subscriptions)

    keyboardSettingsViewModel.keySwipeSettingsActionPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] in
        keySwipeSettingsViewController.updateWithKey($0.0, for: $0.1)
        self.navigationController?.pushViewController(keySwipeSettingsViewController, animated: true)
      }
      .store(in: &subscriptions)
  }
}
