//
//  NumberNineGridSettingsRootView.swift
//
//
//  Created by morse on 13/7/2023.
//

import Combine
import HamsterUIKit
import UIKit

class NumberNineGridSettingsRootView: NibLessView {
  // MARK: properties

  private var subscriptions = Set<AnyCancellable>()

  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  lazy var settingsView: UIView = SettingsListRootView { [unowned self] in
    keyboardSettingsViewModel.numberNineGridSettings
  }

  lazy var symbolsView: UIView = SymbolEditorView(
    explanation: "数字九宫格左侧符号列: 点 123 进入数字键盘时, 左边那列符号, 从上到下依次排列。",
    getSymbols: { [unowned self] in keyboardSettingsViewModel.symbolsOfGridOfNumericKeyboard },
    symbolsDidSet: { [unowned self] in
      keyboardSettingsViewModel.symbolsOfGridOfNumericKeyboard = $0
    },
    symbolTableIsEditingPublished: keyboardSettingsViewModel.$symbolTableIsEditing.eraseToAnyPublisher(),
    reloadDataPublished: keyboardSettingsViewModel.resetSignPublished
  )

  // MARK: methods

  init(frame: CGRect = .zero, keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel

    super.init(frame: frame)

    backgroundColor = SettingsAppearance.pageBackgroundColor
    combine()
  }

  func presentTabView(_ view: NumberNineGridTabView) {
    switch view {
    case .settings:
      presentTabView(settingsView)
    case .symbols:
      presentTabView(symbolsView)
    }
  }

  private func presentTabView(_ tabView: UIView) {
    subviews.forEach { $0.removeFromSuperview() }
    addSubview(tabView)
    tabView.fillSuperview()
  }

  func combine() {
    keyboardSettingsViewModel.numberNineGridSubviewSwitchPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] in
        presentTabView($0)
      }
      .store(in: &subscriptions)
  }
}
