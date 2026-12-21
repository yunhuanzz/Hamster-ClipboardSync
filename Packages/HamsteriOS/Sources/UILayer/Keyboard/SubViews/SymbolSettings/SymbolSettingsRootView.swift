//
//  SymbolSettingsRootView.swift
//
//  符号设置: 顶部分段 (成对上屏 / 光标居中 / 返回主键盘)
//  + 全屏符号编辑器 (SymbolEditorView)。每页首行说明
//  这一列符号的真实作用, 编辑/排序/删除都在编辑器内。
//

import Combine
import HamsterUIKit
import ProgressHUD
import UIKit

class SymbolSettingsRootView: NibLessView {
  private var subscriptions = Set<AnyCancellable>()

  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  lazy var segmentedView: QiziSegmentedControl = {
    let segmentedControl = QiziSegmentedControl(titles: ["成对上屏", "光标居中", "返回主键盘"])
    segmentedControl.addTarget(
      keyboardSettingsViewModel,
      action: #selector(keyboardSettingsViewModel.symbolsSegmentedControlChange(_:)),
      for: .valueChanged
    )
    return segmentedControl
  }()

  lazy var containerView: UIView = {
    let view = UIView()
    view.backgroundColor = SettingsAppearance.pageBackgroundColor
    return view
  }()

//  lazy var symbolSettingView: SymbolSettingsView = {
//    let view = SymbolSettingsView(keyboardSettingsViewModel: keyboardSettingsViewModel)
//    return view
//  }()

  lazy var pairsOfSymbolsView: UIView = SymbolEditorView(
    explanation: "成对上屏: 每行写一对符号, 如「（）」。输入左符号时, 自动把右符号一起上屏。",
    getSymbols: { [unowned self] in keyboardSettingsViewModel.pairsOfSymbols },
    symbolsDidSet: { [unowned self] in
      keyboardSettingsViewModel.pairsOfSymbols = $0
    },
    symbolTableIsEditingPublished: keyboardSettingsViewModel.$symbolTableIsEditing.eraseToAnyPublisher(),
    reloadDataPublished: keyboardSettingsViewModel.resetSignPublished,
    needRestButton: true,
    restButtonAction: { [unowned self] in
      guard let defaultConfiguration = HamsterAppDependencyContainer.shared.defaultConfiguration else {
        throw "未找到系统默认配置"
      }
      guard let defaultOfSymbols = defaultConfiguration.keyboard?.pairsOfSymbols else {
        throw "未找到默认值"
      }
      keyboardSettingsViewModel.pairsOfSymbols = defaultOfSymbols
      keyboardSettingsViewModel.resetSignSubject.send(true)
    }
  )

  lazy var cursorBackOfSymbolsView: UIView = SymbolEditorView(
    explanation: "光标居中: 这些成对符号上屏后, 光标自动回到中间, 直接打中间的内容。",
    getSymbols: { [unowned self] in keyboardSettingsViewModel.symbolsOfCursorBack },
    symbolsDidSet: { [unowned self] in
      keyboardSettingsViewModel.symbolsOfCursorBack = $0
    },
    symbolTableIsEditingPublished: keyboardSettingsViewModel.$symbolTableIsEditing.eraseToAnyPublisher(),
    reloadDataPublished: keyboardSettingsViewModel.resetSignPublished,
    needRestButton: true,
    restButtonAction: { [unowned self] in
      guard let defaultConfiguration = HamsterAppDependencyContainer.shared.defaultConfiguration else {
        throw "未找到系统默认配置"
      }
      guard let defaultOfSymbols = defaultConfiguration.keyboard?.symbolsOfCursorBack else {
        throw "未找到默认值"
      }
      keyboardSettingsViewModel.symbolsOfCursorBack = defaultOfSymbols
      keyboardSettingsViewModel.resetSignSubject.send(true)
    }
  )

  lazy var symbolsOfReturnToMainKeyboardView: UIView = SymbolEditorView(
    explanation: "返回主键盘: 在符号键盘输入这些符号后, 自动返回主键盘, 不用手动切回。",
    getSymbols: { [unowned self] in keyboardSettingsViewModel.symbolsOfReturnToMainKeyboard },
    symbolsDidSet: { [unowned self] in
      keyboardSettingsViewModel.symbolsOfReturnToMainKeyboard = $0
    },
    symbolTableIsEditingPublished: keyboardSettingsViewModel.$symbolTableIsEditing.eraseToAnyPublisher(),
    reloadDataPublished: keyboardSettingsViewModel.resetSignPublished,
    needRestButton: true,
    restButtonAction: { [unowned self] in
      guard let defaultConfiguration = HamsterAppDependencyContainer.shared.defaultConfiguration else {
        throw "未找到系统默认配置"
      }
      guard let defaultOfSymbols = defaultConfiguration.keyboard?.symbolsOfReturnToMainKeyboard else {
        throw "未找到默认值"
      }
      keyboardSettingsViewModel.symbolsOfReturnToMainKeyboard = defaultOfSymbols
      keyboardSettingsViewModel.resetSignSubject.send(true)
    }
  )

  // MARK: methods

  init(frame: CGRect = .zero, keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel

    super.init(frame: frame)

    setupSubview()

    keyboardSettingsViewModel.symbolSettingsSubviewPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] in
        presentTabView($0)
      }
      .store(in: &subscriptions)
  }

  func setupSubview() {
    backgroundColor = SettingsAppearance.pageBackgroundColor
    addSubview(segmentedView)
    addSubview(containerView)

    segmentedView.translatesAutoresizingMaskIntoConstraints = false
    containerView.translatesAutoresizingMaskIntoConstraints = false

    NSLayoutConstraint.activate([
      segmentedView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
      segmentedView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      segmentedView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
      segmentedView.heightAnchor.constraint(equalToConstant: 44),

      containerView.topAnchor.constraint(equalToSystemSpacingBelow: segmentedView.bottomAnchor, multiplier: 1.0),
      containerView.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
      containerView.leadingAnchor.constraint(equalTo: leadingAnchor),
      containerView.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
  }

  func presentTabView(_ tabIndex: Int) {
    switch tabIndex {
    case 0:
      changeTabView(tabView: pairsOfSymbolsView)
    case 1:
      changeTabView(tabView: cursorBackOfSymbolsView)
    case 2:
      changeTabView(tabView: symbolsOfReturnToMainKeyboardView)
    default:
      return
    }
  }

  private func changeTabView(tabView: UIView) {
    containerView.subviews.forEach { $0.removeFromSuperview() }

    containerView.addSubview(tabView)
    tabView.fillSuperview()
  }
}
