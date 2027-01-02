//
//  ChineseNineGridKeyboardSettingsView.swift
//
//  符号配置 (9 键左侧符号列, 紧凑重做): 顶部预览与
//  当前九键逐项一致 (候选栏 + 左列恰好 4 个可见符号 +
//  九宫格右列删除/清除/表情 + 底行 符号/123/空格/中英/
//  换行), 下面是紧凑 chips 网格: 点 chip 编辑/删除,
//  长按拖动排序, 末尾 + 添加, 前 4 个 chip 带墨点标记
//  「直接可见」。恢复默认收成页脚小字按钮, 不再占一整卡。
//  数据仍走 KeyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard。
//

import HamsterKeyboardKit
import HamsterUIKit
import UIKit

class ChineseNineGridKeyboardSettingsView: NibLessView {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private var symbols: [String]
  private let previewColumn = UIStackView()
  private var collectionView: UICollectionView!

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    self.symbols = keyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard
    super.init(frame: .zero)
    backgroundColor = SettingsAppearance.pageBackgroundColor
    let backdrop = QiziGlassBackdropView()
    backdrop.translatesAutoresizingMaskIntoConstraints = false
    addSubview(backdrop)
    NSLayoutConstraint.activate([
      backdrop.topAnchor.constraint(equalTo: topAnchor),
      backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
      backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
      backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
    setupView()
    refreshPreview()
  }

  private func setupView() {
    let scrollView = UIScrollView()
    scrollView.showsVerticalScrollIndicator = false
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(scrollView)

    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 14
    stack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(stack)
    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.topAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
      stack.leadingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
      stack.widthAnchor.constraint(
        equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
    ])

    stack.addArrangedSubview(makePreviewCard())
    stack.addArrangedSubview(makeSectionHeader())
    stack.addArrangedSubview(makeChipsCard())
    stack.addArrangedSubview(makeFooter())
  }

  // MARK: - 预览 (与当前九键一致)

  private func makePreviewCard() -> UIView {
    let card = UIView()
    SettingsAppearance.installGlassBackground(in: card, cornerRadius: 24)
    card.isAccessibilityElement = true
    card.accessibilityLabel = "九键键盘预览, 左列前四个符号直接可见"

    let keyboard = UIView()
    keyboard.backgroundColor = SettingsAppearance.glassCapsuleColor
    keyboard.layer.cornerRadius = 18
    keyboard.layer.cornerCurve = .continuous
    keyboard.clipsToBounds = true
    keyboard.isUserInteractionEnabled = false
    keyboard.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(keyboard)
    NSLayoutConstraint.activate([
      keyboard.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
      keyboard.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
      keyboard.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
      keyboard.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
    ])

    // 候选栏: 首选胶囊 + 次选, 与键盘候选栏同形。
    let candidateBar = UIStackView()
    candidateBar.axis = .horizontal
    candidateBar.alignment = .center
    candidateBar.spacing = 14
    let first = UILabel()
    first.text = "你好"
    first.font = .systemFont(ofSize: 13, weight: .semibold)
    first.textColor = SettingsAppearance.ink
    first.textAlignment = .center
    first.backgroundColor = SettingsAppearance.cardBackgroundColor
    first.layer.cornerRadius = 12
    first.clipsToBounds = true
    first.widthAnchor.constraint(equalToConstant: 52).isActive = true
    first.heightAnchor.constraint(equalToConstant: 24).isActive = true
    candidateBar.addArrangedSubview(first)
    for text in ["您好", "拟好", "你号"] {
      let label = UILabel()
      label.text = text
      label.font = .systemFont(ofSize: 13)
      label.textColor = SettingsAppearance.ink2
      candidateBar.addArrangedSubview(label)
    }
    candidateBar.addArrangedSubview(UIView())
    candidateBar.heightAnchor.constraint(equalToConstant: 30).isActive = true

    // 左符号列: 恰好 4 格 (refreshPreview 填真实前 4 个)。
    previewColumn.axis = .vertical
    previewColumn.distribution = .fillEqually
    previewColumn.backgroundColor = SettingsAppearance.cardBackgroundColor
    previewColumn.layer.cornerRadius = 10
    previewColumn.layer.cornerCurve = .continuous
    previewColumn.clipsToBounds = true

    // 主区三行 + 右列 (删除/清除拼音/表情), 与布局 provider 一致。
    let mainRows = UIStackView()
    mainRows.axis = .vertical
    mainRows.spacing = 4
    mainRows.distribution = .fillEqually
    for row in [["@/.", "ABC", "DEF", "⌫"],
                ["GHI", "JKL", "MNO", "清除"],
                ["PQRS", "TUV", "WXYZ", "☺"]] {
      let rowStack = UIStackView()
      rowStack.axis = .horizontal
      rowStack.spacing = 4
      rowStack.distribution = .fillEqually
      for text in row {
        rowStack.addArrangedSubview(makeMiniKey(text))
      }
      mainRows.addArrangedSubview(rowStack)
    }

    let body = UIStackView(arrangedSubviews: [previewColumn, mainRows])
    body.axis = .horizontal
    body.spacing = 4
    body.heightAnchor.constraint(equalToConstant: 108).isActive = true
    // 左列与主区单键同宽 (主区 4 列)。
    previewColumn.widthAnchor.constraint(
      equalTo: mainRows.widthAnchor, multiplier: 1.0 / 4.0, constant: -3).isActive = true

    // 底行: 符号 / 123 / 空格 / 中英 / 换行 (空格最宽)。
    let bottomRow = UIStackView()
    bottomRow.axis = .horizontal
    bottomRow.spacing = 4
    bottomRow.distribution = .fill
    let bottomKeys: [(String, CGFloat)] = [
      ("符号", 1.15), ("123", 0.85), ("空格", 2.3), ("中英", 0.85), ("换行", 1.15),
    ]
    var firstBottomKey: UIView?
    for (text, ratio) in bottomKeys {
      let key = makeMiniKey(text)
      bottomRow.addArrangedSubview(key)
      if let firstBottomKey {
        key.widthAnchor.constraint(
          equalTo: firstBottomKey.widthAnchor, multiplier: ratio / 1.15).isActive = true
      } else {
        firstBottomKey = key
      }
    }
    bottomRow.heightAnchor.constraint(equalToConstant: 34).isActive = true

    let column = UIStackView(arrangedSubviews: [candidateBar, body, bottomRow])
    column.axis = .vertical
    column.spacing = 4
    column.translatesAutoresizingMaskIntoConstraints = false
    keyboard.addSubview(column)
    NSLayoutConstraint.activate([
      column.topAnchor.constraint(equalTo: keyboard.topAnchor, constant: 6),
      column.bottomAnchor.constraint(equalTo: keyboard.bottomAnchor, constant: -8),
      column.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor, constant: 8),
      column.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor, constant: -8),
    ])
    return card
  }

  private func makeMiniKey(_ text: String) -> UIView {
    let label = UILabel()
    label.text = text
    label.font = .systemFont(
      ofSize: text.count > 2 ? 11 : 12, weight: QiziTheme.keyLabelWeight)
    label.textColor = SettingsAppearance.ink
    label.textAlignment = .center
    label.backgroundColor = SettingsAppearance.cardBackgroundColor
    label.layer.cornerRadius = 9
    label.layer.cornerCurve = .continuous
    label.clipsToBounds = true
    return label
  }

  /// 左列恰好画 4 格: 前 4 个真实符号, 不足补空位点,
  /// 第 5 个起不在预览出现 (键盘里下滑才看得到)。
  private func refreshPreview() {
    previewColumn.arrangedSubviews.forEach { $0.removeFromSuperview() }
    for index in 0..<4 {
      let label = UILabel()
      label.text = index < symbols.count ? symbols[index] : "·"
      label.font = .systemFont(ofSize: 14)
      label.textColor = index < symbols.count
        ? SettingsAppearance.ink2 : SettingsAppearance.ink4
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

  // MARK: - chips 网格

  private func makeSectionHeader() -> UIView {
    let title = UILabel()
    title.text = "左侧符号列"
    title.font = SettingsAppearance.sectionFont
    title.adjustsFontForContentSizeCategory = true
    title.textColor = SettingsAppearance.ink3
    let hint = UILabel()
    hint.text = "带墨点的前 4 个直接可见, 其余下滑查看。点符号编辑, 长按拖动排序。"
    hint.font = SettingsAppearance.sectionFont
    hint.adjustsFontForContentSizeCategory = true
    hint.textColor = SettingsAppearance.ink3
    hint.numberOfLines = 0
    let stack = UIStackView(arrangedSubviews: [title, hint])
    stack.axis = .vertical
    stack.spacing = 2
    return stack
  }

  private func makeChipsCard() -> UIView {
    let card = UIView()
    SettingsAppearance.installGlassBackground(in: card, cornerRadius: 24)

    let layout = UICollectionViewFlowLayout()
    layout.minimumInteritemSpacing = 8
    layout.minimumLineSpacing = 8
    layout.sectionInset = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
    collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    collectionView.backgroundColor = .clear
    collectionView.isScrollEnabled = false
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(
      SymbolChipCell.self, forCellWithReuseIdentifier: SymbolChipCell.identifier)
    let longPress = UILongPressGestureRecognizer(
      target: self, action: #selector(chipsLongPressed(_:)))
    collectionView.addGestureRecognizer(longPress)
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(collectionView)
    NSLayoutConstraint.activate([
      collectionView.topAnchor.constraint(equalTo: card.topAnchor),
      collectionView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
      collectionView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
      // 高度随内容: 约束在 layoutSubviews 按 contentSize 更新。
      collectionView.heightAnchor.constraint(equalToConstant: 120),
    ])
    return card
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // chips 网格不自滚, 高度 = 内容高, 外层 scrollView 滚整页。
    let height = collectionView.collectionViewLayout.collectionViewContentSize.height
    if height > 0,
       let constraint = collectionView.constraints.first(where: {
         $0.firstAttribute == .height
       }),
       abs(constraint.constant - height) > 0.5 {
      constraint.constant = height
    }
  }

  private func makeFooter() -> UIView {
    let restore = UIButton(type: .system)
    restore.setTitle("恢复默认值", for: .normal)
    restore.titleLabel?.font = SettingsAppearance.sectionFont
    restore.setTitleColor(SettingsAppearance.ink3, for: .normal)
    restore.accessibilityLabel = "恢复左侧符号列默认值"
    restore.addTarget(self, action: #selector(restoreTapped), for: .touchUpInside)
    let stack = UIStackView(arrangedSubviews: [UIView(), restore])
    stack.axis = .horizontal
    return stack
  }

  // MARK: - 数据

  private func persist() {
    keyboardSettingsViewModel.symbolsOfChineseNineGridKeyboard = symbols
    refreshPreview()
  }

  @objc private func restoreTapped() {
    guard let defaults = HamsterAppDependencyContainer.shared.defaultConfiguration?
      .keyboard?.symbolsOfChineseNineGridKeyboard else { return }
    symbols = defaults
    persist()
    collectionView.reloadData()
    setNeedsLayout()
  }

  @objc private func chipsLongPressed(_ gesture: UILongPressGestureRecognizer) {
    switch gesture.state {
    case .began:
      let point = gesture.location(in: collectionView)
      guard let indexPath = collectionView.indexPathForItem(at: point),
            indexPath.item < symbols.count else { return }
      collectionView.beginInteractiveMovementForItem(at: indexPath)
    case .changed:
      collectionView.updateInteractiveMovementTargetPosition(
        gesture.location(in: collectionView))
    case .ended:
      collectionView.endInteractiveMovement()
    default:
      collectionView.cancelInteractiveMovement()
    }
  }

  private func presentEditor(index: Int?) {
    let isNew = index == nil
    let alert = UIAlertController(
      title: isNew ? "添加符号" : "编辑符号",
      message: nil, preferredStyle: .alert)
    alert.addTextField { field in
      field.text = index.map { self.symbols[$0] } ?? ""
      field.placeholder = "输入符号"
      field.autocorrectionType = .no
      field.autocapitalizationType = .none
      field.textAlignment = .center
      field.font = .systemFont(ofSize: 20)
    }
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    if let index {
      alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
        guard let self, symbols.indices.contains(index) else { return }
        symbols.remove(at: index)
        persist()
        collectionView.reloadData()
        setNeedsLayout()
      })
    }
    alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self] _ in
      guard let self else { return }
      let text = (alert.textFields?.first?.text ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return }
      if let index, symbols.indices.contains(index) {
        symbols[index] = text
      } else {
        symbols.append(text)
      }
      persist()
      collectionView.reloadData()
      setNeedsLayout()
    })
    var presenter = window?.rootViewController
    while let presented = presenter?.presentedViewController {
      presenter = presented
    }
    presenter?.present(alert, animated: true)
  }
}

extension ChineseNineGridKeyboardSettingsView:
  UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  func collectionView(
    _ collectionView: UICollectionView, numberOfItemsInSection section: Int
  ) -> Int {
    symbols.count + 1 // 末尾 + 添加 chip
  }

  func collectionView(
    _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: SymbolChipCell.identifier, for: indexPath)
    guard let cell = cell as? SymbolChipCell else { return cell }
    if indexPath.item < symbols.count {
      cell.configure(symbol: symbols[indexPath.item], isVisibleSlot: indexPath.item < 4)
    } else {
      cell.configureAdd()
    }
    return cell
  }

  func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    // 6 列紧凑 chip (44pt+ 触控高, HIG), 宽按实测反推。
    let columns: CGFloat = 6
    let inset: CGFloat = 14
    let spacing: CGFloat = 8
    let available = collectionView.bounds.width - inset * 2
      - spacing * (columns - 1)
    let width = available > 0 ? available / columns : 48
    return CGSize(width: width, height: 46)
  }

  func collectionView(
    _ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath
  ) {
    collectionView.deselectItem(at: indexPath, animated: true)
    if indexPath.item < symbols.count {
      presentEditor(index: indexPath.item)
    } else {
      presentEditor(index: nil)
    }
  }

  func collectionView(
    _ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath
  ) -> Bool {
    indexPath.item < symbols.count
  }

  func collectionView(
    _ collectionView: UICollectionView,
    moveItemAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath
  ) {
    guard symbols.indices.contains(sourceIndexPath.item) else { return }
    let symbol = symbols.remove(at: sourceIndexPath.item)
    let destination = min(destinationIndexPath.item, symbols.count)
    symbols.insert(symbol, at: destination)
    persist()
    // 墨点标记随新顺序刷新 (前 4 个), 等拖动动画落定再刷。
    DispatchQueue.main.async { [weak self] in
      self?.collectionView.reloadData()
    }
  }

  func collectionView(
    _ collectionView: UICollectionView,
    targetIndexPathForMoveFromItemAt originalIndexPath: IndexPath,
    toProposedIndexPath proposedIndexPath: IndexPath
  ) -> IndexPath {
    // 不许拖到 + chip 之后。
    IndexPath(
      item: min(proposedIndexPath.item, max(0, symbols.count - 1)),
      section: 0)
  }
}

/// 紧凑符号 chip: 胶囊底 + 符号字形, 前 4 个左上角墨点
/// 标记「键盘上直接可见」(不只靠颜色, 另有页眉文字说明)。
private final class SymbolChipCell: UICollectionViewCell {
  static let identifier = "SymbolChipCell"

  private let label = UILabel()
  private let dot = UIView()

  override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.backgroundColor = SettingsAppearance.glassChipColor
    contentView.layer.borderWidth = 1
    contentView.layer.borderColor = SettingsAppearance.glassBorderColor.cgColor
    contentView.layer.cornerRadius = 14
    contentView.layer.cornerCurve = .continuous
    contentView.clipsToBounds = true

    label.font = .systemFont(ofSize: 19, weight: .medium)
    label.textColor = SettingsAppearance.ink
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.6
    label.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(label)

    dot.backgroundColor = SettingsAppearance.ink
    dot.layer.cornerRadius = 3
    dot.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(dot)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      label.leadingAnchor.constraint(
        greaterThanOrEqualTo: contentView.leadingAnchor, constant: 4),
      label.trailingAnchor.constraint(
        lessThanOrEqualTo: contentView.trailingAnchor, constant: -4),
      dot.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
      dot.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
      dot.widthAnchor.constraint(equalToConstant: 6),
      dot.heightAnchor.constraint(equalToConstant: 6),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(symbol: String, isVisibleSlot: Bool) {
    label.text = symbol
    label.textColor = SettingsAppearance.ink
    dot.isHidden = !isVisibleSlot
    accessibilityLabel = isVisibleSlot ? "符号 \(symbol), 直接可见" : "符号 \(symbol)"
    accessibilityHint = "点按编辑或删除, 长按拖动排序"
  }

  func configureAdd() {
    label.text = "+"
    label.textColor = SettingsAppearance.ink3
    dot.isHidden = true
    accessibilityLabel = "添加符号"
  }
}
