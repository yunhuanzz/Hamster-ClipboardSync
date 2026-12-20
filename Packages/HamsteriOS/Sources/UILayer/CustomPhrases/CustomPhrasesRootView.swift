//
//  CustomPhrasesRootView.swift
//
//
//  Created by Hamster on 2026/11/23.
//
//  栖字统一美术重刷: 顶部添加卡 (词组/拼音胶囊输入 + 添加/重新部署),
//  列表行高放宽, 页脚说明。功能与回调不变: 点一行编辑 (弹窗,
//  词组和拼音都可改), 左滑删除。数据写 custom_phrase.txt
//  (App Group 用户数据目录), 与个人词库覆盖层同一份文件;
//  改完要点"重新部署"才生效。
//

import HamsterKit
import HamsterUIKit
import UIKit

class CustomPhrasesRootView: NibLessView {
  private var phrases: [CustomPhrase] = []

  /// 添加一条词组 (词组, 拼音)
  var onAdd: ((String, String) -> Void)?
  /// 点一行: 编辑
  var onEdit: ((Int) -> Void)?
  /// 左滑删除
  var onDelete: ((Int) -> Void)?
  /// 重新部署 RIME (让新词生效)
  var onDeploy: (() -> Void)?

  private func makeInputField(placeholder: String, isCode: Bool) -> UITextField {
    let textField = UITextField()
    textField.translatesAutoresizingMaskIntoConstraints = false
    textField.placeholder = placeholder
    textField.font = .systemFont(ofSize: 16)
    textField.textColor = SettingsAppearance.ink
    textField.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    textField.layer.cornerRadius = 14
    textField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
    textField.leftViewMode = .always
    textField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
    textField.rightViewMode = .always
    textField.returnKeyType = .done
    if isCode {
      textField.autocapitalizationType = .none
      textField.autocorrectionType = .no
    }
    textField.delegate = self
    return textField
  }

  private lazy var wordTextField = makeInputField(placeholder: "词组", isCode: false)
  private lazy var codeTextField = makeInputField(placeholder: "拼音, 如 ni hao", isCode: true)

  private func makePillButton(title: String, filled: Bool, action: @escaping () -> Void) -> UIButton {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
    button.layer.cornerRadius = 14
    if filled {
      button.backgroundColor = SettingsAppearance.ink
      button.setTitleColor(SettingsAppearance.onInkTextColor, for: .normal)
    } else {
      button.backgroundColor = SettingsAppearance.capsuleBackgroundColor
      button.setTitleColor(SettingsAppearance.ink, for: .normal)
    }
    button.addAction(UIAction { _ in
      QiziMotion.pressBounce(button)
      action()
    }, for: .touchUpInside)
    return button
  }

  private lazy var addButton = makePillButton(title: "添加", filled: true) { [weak self] in
    self?.addButtonTapped()
  }

  private lazy var deployButton = makePillButton(title: "重新部署 (让新词生效)", filled: false) { [weak self] in
    self?.onDeploy?()
  }

  private lazy var headerCard: UIView = {
    let card = UIView()
    card.translatesAutoresizingMaskIntoConstraints = false
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 20
    let inputRow = UIStackView(arrangedSubviews: [wordTextField, codeTextField])
    inputRow.translatesAutoresizingMaskIntoConstraints = false
    inputRow.axis = .horizontal
    inputRow.spacing = 10
    inputRow.distribution = .fillEqually
    let buttonRow = UIStackView(arrangedSubviews: [addButton, deployButton])
    buttonRow.translatesAutoresizingMaskIntoConstraints = false
    buttonRow.axis = .horizontal
    buttonRow.spacing = 10
    buttonRow.distribution = .fillEqually
    card.addSubview(inputRow)
    card.addSubview(buttonRow)
    NSLayoutConstraint.activate([
      inputRow.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
      inputRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      inputRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
      inputRow.heightAnchor.constraint(equalToConstant: 48),
      buttonRow.topAnchor.constraint(equalTo: inputRow.bottomAnchor, constant: 10),
      buttonRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      buttonRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
      buttonRow.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
      buttonRow.heightAnchor.constraint(equalToConstant: 44),
    ])
    return card
  }()

  private lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "CustomPhraseCell")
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
    label.text = "还没有词组。\n添加后重新部署, 打字时优先出现。"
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

  func reload(with phrases: [CustomPhrase]) {
    self.phrases = phrases
    emptyLabel.isHidden = !phrases.isEmpty
    tableView.reloadData()
  }

  private func addButtonTapped() {
    let word = wordTextField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let code = codeTextField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !word.isEmpty, !code.isEmpty else { return }
    wordTextField.text = nil
    codeTextField.text = nil
    wordTextField.resignFirstResponder()
    codeTextField.resignFirstResponder()
    onAdd?(word, code)
  }
}

extension CustomPhrasesRootView: UITableViewDataSource {
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    phrases.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "CustomPhraseCell", for: indexPath)
    cell.applyQiziSettingsCellStyle()
    cell.accessoryType = .disclosureIndicator
    let phrase = phrases[indexPath.row]
    var content = cell.defaultContentConfiguration()
    content.text = phrase.word
    content.textProperties.font = SettingsAppearance.rowTitleFont
    content.textProperties.color = SettingsAppearance.ink
    // 权重非默认 (个人词库置顶/提升写的) 时标出来, 免得两边对不上。
    content.secondaryText = phrase.weight == CustomPhraseStore.defaultWeight
      ? phrase.code
      : "\(phrase.code) · 权重 \(phrase.weight)"
    content.secondaryTextProperties.font = SettingsAppearance.rowSecondaryFont
    content.secondaryTextProperties.color = SettingsAppearance.ink4
    content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 12)
    cell.contentConfiguration = content
    return cell
  }

  func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    SettingsAppearance.footerView(text: "词组存在 custom_phrase.txt (RIME 自定义短语词库, 与个人词库覆盖层同一份), 打字时优先出现。拼音音节用空格分隔。改完要点「重新部署」才生效; 已选过的词 RIME 会自动学习加权, 在「个人词库」里管理。")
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

extension CustomPhrasesRootView: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    onEdit?(indexPath.row)
  }
}

extension CustomPhrasesRootView: UITextFieldDelegate {
  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    if textField == wordTextField {
      codeTextField.becomeFirstResponder()
    } else {
      addButtonTapped()
    }
    return true
  }
}
