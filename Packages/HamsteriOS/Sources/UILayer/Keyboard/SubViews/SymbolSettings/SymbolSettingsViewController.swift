//
//  SymbolSettingsViewController.swift
//  Hamster
//
//  符号设置页壳: 分段三页编辑器在 SymbolSettingsRootView,
//  右上角「编辑/完成」切换符号表编辑态 (删除 + 拖动排序;
//  不进编辑态也能长按拖动、左滑删除)。
//

import Combine
import HamsterUIKit
import UIKit

public class SymbolSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private var subscriptions = Set<AnyCancellable>()

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel

    super.init()
  }
}

public extension SymbolSettingsViewController {
  override func loadView() {
    title = "符号设置"
    view = SymbolSettingsRootView(keyboardSettingsViewModel: keyboardSettingsViewModel)

    keyboardSettingsViewModel.$symbolTableIsEditing
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] isEditing in
        navigationItem.rightBarButtonItem = UIBarButtonItem(
          title: isEditing ? "完成" : "编辑",
          style: .plain,
          target: keyboardSettingsViewModel,
          action: #selector(keyboardSettingsViewModel.changeTableEditModel))
      }
      .store(in: &subscriptions)
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    // 离开页面退出编辑态, 免得下次进来还停在编辑模式,
    // 也免得数字九宫格符号页被同一开关带进编辑态。
    if keyboardSettingsViewModel.symbolTableIsEditing {
      keyboardSettingsViewModel.symbolTableIsEditing = false
    }
  }
}
