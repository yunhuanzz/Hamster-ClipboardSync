//
//  TypingSettingsSubViewControllers.swift
//  Hamster
//
//  「打字与拼音」枢纽页的子页: 长按空格键 / 模糊拼音 /
//  符号配置 (9 键左侧符号列) / 预览键盘。
//  行数据都在 KeyboardSettingsViewModel, 这里只做页面壳。
//

import Combine
import HamsterUIKit
import UIKit

/// 长按空格键: 灵敏度 + 长按触发时长滑块。
final class SpaceLongPressSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }

  override func loadView() {
    title = "长按空格键"
    view = SettingsListRootView(
      reloadPublisher: keyboardSettingsViewModel.reloadSettingsListPublished
    ) { [unowned self] in
      keyboardSettingsViewModel.spaceLongPressSettings
    }
  }
}

/// 模糊拼音: 8 组开关 + 重新部署按钮。
final class FuzzyPinyinSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }

  override func loadView() {
    title = "模糊拼音"
    view = SettingsListRootView(
      reloadPublisher: keyboardSettingsViewModel.reloadSettingsListPublished
    ) { [unowned self] in
      keyboardSettingsViewModel.fuzzyPinyinSettings
    }
  }
}

/// 符号配置: 9 键左侧符号列编辑 (复用九宫格布局设置视图,
/// 右上角编辑按钮切换符号表编辑态)。
final class SymbolConfigViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private var subscriptions = Set<AnyCancellable>()

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }

  override func loadView() {
    title = "符号配置"
    view = ChineseNineGridKeyboardSettingsView(keyboardSettingsViewModel: keyboardSettingsViewModel)

    keyboardSettingsViewModel.$symbolsOfChineseNineGridIsEditing
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] isEditing in
        navigationItem.rightBarButtonItem = UIBarButtonItem(
          title: isEditing ? "完成" : "编辑",
          style: .plain,
          target: keyboardSettingsViewModel,
          action: #selector(keyboardSettingsViewModel.changeSymbolsOfChineseNineGridEditorState))
      }
      .store(in: &subscriptions)
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    // 离开页面退出编辑态, 免得下次进来还停在编辑模式。
    if keyboardSettingsViewModel.symbolsOfChineseNineGridIsEditing {
      keyboardSettingsViewModel.symbolsOfChineseNineGridIsEditing = false
    }
  }
}

/// 预览键盘: 一个试打输入框, 进页面自动聚焦弹键盘。
/// 若弹出的不是栖字键盘, 页脚提示去系统设置启用。
final class KeyboardPreviewViewController: NibLessViewController {
  private let textField: UITextField = {
    let textField = UITextField()
    textField.placeholder = "在这里试打"
    textField.font = .systemFont(ofSize: 17)
    textField.textColor = SettingsAppearance.ink
    textField.backgroundColor = SettingsAppearance.cardBackgroundColor
    textField.layer.cornerRadius = 16
    textField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
    textField.leftViewMode = .always
    textField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
    textField.rightViewMode = .always
    textField.returnKeyType = .done
    textField.translatesAutoresizingMaskIntoConstraints = false
    return textField
  }()

  private let hintLabel: UILabel = {
    let label = UILabel()
    label.text = "如果弹出的不是栖字键盘, 请到系统「设置 → 通用 → 键盘 → 键盘」里添加栖字, 并开启完全访问权限; 也可以长按键盘上的地球键切换到栖字。"
    label.font = SettingsAppearance.sectionFont
    label.textColor = SettingsAppearance.ink3
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  override func loadView() {
    title = "预览键盘"
    let rootView = UIView()
    rootView.backgroundColor = SettingsAppearance.pageBackgroundColor
    rootView.addSubview(textField)
    rootView.addSubview(hintLabel)
    NSLayoutConstraint.activate([
      textField.topAnchor.constraint(equalTo: rootView.safeAreaLayoutGuide.topAnchor, constant: 20),
      textField.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 16),
      rootView.trailingAnchor.constraint(equalTo: textField.trailingAnchor, constant: 16),
      textField.heightAnchor.constraint(equalToConstant: 56),

      hintLabel.topAnchor.constraint(equalTo: textField.bottomAnchor, constant: 14),
      hintLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 36),
      rootView.trailingAnchor.constraint(equalTo: hintLabel.trailingAnchor, constant: 36),
    ])
    view = rootView
    textField.delegate = self
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    textField.becomeFirstResponder()
  }
}

extension KeyboardPreviewViewController: UITextFieldDelegate {
  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    return true
  }
}
