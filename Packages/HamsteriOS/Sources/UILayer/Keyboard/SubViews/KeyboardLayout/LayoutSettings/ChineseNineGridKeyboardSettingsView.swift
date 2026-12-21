//
//  ChineseNineGridKeyboardSettingsView.swift
//
//  中文九宫格左侧符号列编辑 (打字与拼音页「符号配置」与
//  键盘布局列表左滑共用, build-112 反馈重做): 顶部预览卡
//  是迷你九宫格, 左列实时显示正在编辑的符号 (增删改排
//  立刻反映), 下面是全屏符号编辑器。拼音词库在枢纽页
//  统一设置, 这里不再重复。
//

import HamsterKeyboardKit
import HamsterUIKit
import UIKit

class ChineseNineGridKeyboardSettingsView: NibLessView {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  private let previewColumn = UIStackView()

  private lazy var symbolsView: UIView = SymbolEditorView(
    explanation: "左侧符号列: 9 键键盘左边的符号列, 从上到下依次排列, 前四个直接可见, 其余下滑查看。",
    getSymbols: { [unowned self] in keyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard },
    symbolsDidSet: { [unowned self] in
      keyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard = $0
    },
    onSymbolsChanged: { [weak self] symbols in
      self?.refreshPreview(symbols: symbols)
    },
    symbolTableIsEditingPublished: keyboardSettingsViewModel.$symbolsOfChineseNineGridIsEditing.eraseToAnyPublisher(),
    reloadDataPublished: keyboardSettingsViewModel.resetSignPublished,
    needRestButton: true,
    restButtonAction: { [unowned self] in
      guard let defaultConfiguration = HamsterAppDependencyContainer.shared.defaultConfiguration else {
        throw "未找到系统默认配置"
      }
      guard let defaultPairsOfSymbols = defaultConfiguration.keyboard?.symbolsOfChineseNineGridKeyboard else {
        throw "未找到默认值"
      }
      keyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard = defaultPairsOfSymbols
      keyboardSettingsViewModel.resetSignSubject.send(true)
    }
  )

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel

    super.init(frame: .zero)

    backgroundColor = SettingsAppearance.pageBackgroundColor
    let previewCard = makePreviewCard()
    addSubview(previewCard)
    addSubview(symbolsView)
    previewCard.translatesAutoresizingMaskIntoConstraints = false
    symbolsView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      previewCard.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 16),
      previewCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      previewCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),

      symbolsView.topAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: 8),
      symbolsView.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
      symbolsView.leadingAnchor.constraint(equalTo: leadingAnchor),
      symbolsView.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
    refreshPreview(symbols: keyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard)
  }

  // MARK: - 左列预览

  /// 预览卡: 白卡内冷灰画布迷你键盘, 左列是真实符号,
  /// 右侧九宫格键只作比例参照 (不可点, 不是假控件:
  /// 整卡无交互, 只是预览)。
  private func makePreviewCard() -> UIView {
    let card = UIView()
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
    card.layer.cornerCurve = .continuous
    card.clipsToBounds = true
    card.isAccessibilityElement = true
    card.accessibilityLabel = "左侧符号列预览"

    let keyboard = UIView()
    keyboard.backgroundColor = SettingsAppearance.pageBackgroundColor
    keyboard.layer.cornerRadius = 18
    keyboard.layer.cornerCurve = .continuous
    keyboard.clipsToBounds = true
    keyboard.isUserInteractionEnabled = false
    keyboard.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(keyboard)
    NSLayoutConstraint.activate([
      keyboard.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
      keyboard.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
      keyboard.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
      keyboard.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
      keyboard.heightAnchor.constraint(equalToConstant: 148),
    ])

    // 左符号列 (真实数据, refreshPreview 重建)。
    previewColumn.axis = .vertical
    previewColumn.distribution = .fillEqually
    previewColumn.backgroundColor = SettingsAppearance.cardBackgroundColor
    previewColumn.layer.cornerRadius = 12
    previewColumn.layer.cornerCurve = .continuous
    previewColumn.clipsToBounds = true

    let mainRows = UIStackView()
    mainRows.axis = .vertical
    mainRows.spacing = 5
    mainRows.distribution = .fillEqually
    for row in [["@#", "ABC", "DEF"], ["GHI", "JKL", "MNO"], ["PQRS", "TUV", "WXYZ"]] {
      let rowStack = UIStackView()
      rowStack.axis = .horizontal
      rowStack.spacing = 5
      rowStack.distribution = .fillEqually
      for text in row {
        rowStack.addArrangedSubview(makeMiniKey(text))
      }
      mainRows.addArrangedSubview(rowStack)
    }

    let container = UIStackView(arrangedSubviews: [previewColumn, mainRows])
    container.axis = .horizontal
    container.spacing = 5
    container.translatesAutoresizingMaskIntoConstraints = false
    keyboard.addSubview(container)
    NSLayoutConstraint.activate([
      container.topAnchor.constraint(equalTo: keyboard.topAnchor, constant: 10),
      container.bottomAnchor.constraint(equalTo: keyboard.bottomAnchor, constant: -10),
      container.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor, constant: 10),
      container.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor, constant: -10),
    ])
    // 左列与主区单列同宽 (入层级后激活跨视图约束)。
    previewColumn.widthAnchor.constraint(
      equalTo: mainRows.widthAnchor, multiplier: 1.0 / 3.0, constant: -3.5).isActive = true
    return card
  }

  private func makeMiniKey(_ text: String) -> UIView {
    let label = UILabel()
    label.text = text
    label.font = .systemFont(ofSize: 13, weight: QiziTheme.keyLabelWeight)
    label.textColor = SettingsAppearance.ink
    label.textAlignment = .center
    label.backgroundColor = SettingsAppearance.cardBackgroundColor
    label.layer.cornerRadius = 10
    label.layer.cornerCurve = .continuous
    label.clipsToBounds = true
    return label
  }

  /// 左列只画前 5 个 (与键盘可见区一致), 多出的以「…」收尾;
  /// 空列画占位点, 不留白板。
  private func refreshPreview(symbols: [String]) {
    previewColumn.arrangedSubviews.forEach { $0.removeFromSuperview() }
    var shown = Array(symbols.prefix(5))
    if symbols.count > 5 {
      shown[4] = "…"
    }
    if shown.isEmpty {
      shown = ["·"]
    }
    for (index, symbol) in shown.enumerated() {
      let label = UILabel()
      label.text = symbol
      label.font = .systemFont(ofSize: 14)
      label.textColor = SettingsAppearance.ink2
      label.textAlignment = .center
      if index > 0 {
        let hairline = UIView()
        hairline.backgroundColor = SettingsAppearance.hairline
        hairline.translatesAutoresizingMaskIntoConstraints = false
        label.addSubview(hairline)
        NSLayoutConstraint.activate([
          hairline.topAnchor.constraint(equalTo: label.topAnchor),
          hairline.leadingAnchor.constraint(equalTo: label.leadingAnchor, constant: 8),
          hairline.trailingAnchor.constraint(equalTo: label.trailingAnchor, constant: -8),
          hairline.heightAnchor.constraint(equalToConstant: 1),
        ])
      }
      previewColumn.addArrangedSubview(label)
    }
  }
}
