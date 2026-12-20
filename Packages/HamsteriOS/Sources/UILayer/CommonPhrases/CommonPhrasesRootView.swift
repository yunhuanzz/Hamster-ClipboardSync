//
//  CommonPhrasesRootView.swift
//
//
//  Created by Hamster on 2026/11/23.
//
//  栖字统一美术重刷: 顶部添加卡 (胶囊输入 + 墨色添加钮),
//  列表行高放宽, 分组页脚说明。功能与回调不变:
//  点一行编辑 (弹窗), 左滑删除。数据在共享 UserDefaults 的
//  commonPhrases key, 键盘工具栏常用语面板读同一个 key。
//

import HamsterUIKit
import UIKit

class CommonPhrasesRootView: NibLessView {
  private var phrases: [String] = []

  /// 添加一条常用语
  var onAdd: ((String) -> Void)?
  /// 点一行: 编辑
  var onEdit: ((Int) -> Void)?
  /// 左滑删除
  var onDelete: ((Int) -> Void)?

  private lazy var phraseTextField: UITextField = {
    let textField = UITextField()
    textField.translatesAutoresizingMaskIntoConstraints = false
    textField.placeholder = "输入常用语"
    textField.font = .systemFont(ofSize: 16)
    textField.textColor = SettingsAppearance.ink
    textField.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    textField.layer.cornerRadius = 14
    textField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
    textField.leftViewMode = .always
    textField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
    textField.rightViewMode = .always
    textField.returnKeyType = .done
    textField.delegate = self
    return textField
  }()

  private lazy var addButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setTitle("添加", for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
    button.backgroundColor = SettingsAppearance.ink
    button.setTitleColor(SettingsAppearance.onInkTextColor, for: .normal)
    button.layer.cornerRadius = 14
    button.addAction(UIAction { [weak self] _ in
      guard let self else { return }
      QiziMotion.pressBounce(button)
      self.addButtonTapped()
    }, for: .touchUpInside)
    return button
  }()

  private lazy var headerCard: UIView = {
    let card = UIView()
    card.translatesAutoresizingMaskIntoConstraints = false
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 20
    card.addSubview(phraseTextField)
    card.addSubview(addButton)
    NSLayoutConstraint.activate([
      phraseTextField.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
      phraseTextField.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      phraseTextField.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
      phraseTextField.heightAnchor.constraint(equalToConstant: 48),
      addButton.leadingAnchor.constraint(equalTo: phraseTextField.trailingAnchor, constant: 10),
      addButton.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
      addButton.centerYAnchor.constraint(equalTo: phraseTextField.centerYAnchor),
      addButton.heightAnchor.constraint(equalToConstant: 48),
      addButton.widthAnchor.constraint(equalToConstant: 72),
    ])
    return card
  }()

  private lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "CommonPhraseCell")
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
    label.text = "还没有常用语。\n添加后在键盘工具栏的常用语面板里点选上屏。"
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
  }

  override func constructViewHierarchy() {
    addSubview(headerCard)
    addSubview(tableView)
    addSubview(emptyLabel)
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      headerCard.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
      headerCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      headerCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      tableView.topAnchor.constraint(equalTo: headerCard.bottomAnchor, constant: 4),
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

  func reload(with phrases: [String]) {
    self.phrases = phrases
    emptyLabel.isHidden = !phrases.isEmpty
    tableView.reloadData()
  }

  private func addButtonTapped() {
    guard let text = phraseTextField.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
    phraseTextField.text = nil
    phraseTextField.resignFirstResponder()
    onAdd?(text)
  }
}

extension CommonPhrasesRootView: UITableViewDataSource {
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    phrases.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "CommonPhraseCell", for: indexPath)
    cell.applyQiziSettingsCellStyle()
    cell.accessoryType = .disclosureIndicator
    var content = cell.defaultContentConfiguration()
    content.text = phrases[indexPath.row]
    content.textProperties.font = SettingsAppearance.rowTitleFont
    content.textProperties.color = SettingsAppearance.ink
    content.textProperties.numberOfLines = 3
    content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 12)
    cell.contentConfiguration = content
    return cell
  }

  func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    SettingsAppearance.footerView(text: "常用语保存后即时生效: 键盘工具栏常用语面板点选上屏, 打字时也会按拼音/九键码补全整句。")
  }

  func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
    UITableView.automaticDimension
  }

  func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
    if editingStyle == .delete {
      onDelete?(indexPath.row)
    }
  }
}

extension CommonPhrasesRootView: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    onEdit?(indexPath.row)
  }
}

extension CommonPhrasesRootView: UITextFieldDelegate {
  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    addButtonTapped()
    return true
  }
}
