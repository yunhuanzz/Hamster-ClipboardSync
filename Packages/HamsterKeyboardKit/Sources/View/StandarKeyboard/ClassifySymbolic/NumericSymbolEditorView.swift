//
//  NumericSymbolEditorView.swift
//
//  数字键盘符号编辑面板 (键盘内, 符号菜单滚到底
//  「编辑符号」进入): 编辑数字九宫格左侧符号列
//  (keyboard.symbolsOfGridOfNumericKeyboard, 默认
//  + - * /)。上区是当前符号列 (点按删除, 长按拖动
//  排序, 前 4 个带墨点 = 直接可见), 下区是候选池
//  (点按添加, 已在列中的变淡不可重复加)。每次增删
//  排都即时落盘 (与工具菜单偏好格同一条三处持久化:
//  UserDefaults 全量 + app 配置层只同步本字段 +
//  build/hamster.plist), 并更新内存配置, 切到数字
//  键盘立刻是新符号列 (数字键盘每次切换重建)。
//

import HamsterKit
import HamsterUIKit
import OSLog
import UIKit

class NumericSymbolEditorView: NibLessView {
  var onClose: (() -> Void)?

  private let keyboardContext: KeyboardContext
  private var symbols: [String]
  private var collectionView: UICollectionView!

  static let defaultSymbols = ["+", "-", "*", "/"]

  /// 候选池: 运算/货币/括号/箭头等数字场景常用符号。
  private static let pool: [String] = [
    "+", "-", "*", "/", "=", "%", ".", ",", ":", ";",
    "(", ")", "[", "]", "{", "}", "<", ">", "#", "@",
    "&", "¥", "$", "€", "£", "°", "^", "_", "~", "|",
    "\\", "'", "\"", "!", "?", "…", "·", "×", "÷", "±",
    "√", "π", "∞", "≠", "≤", "≥", "←", "→", "↑", "↓",
  ]

  init(keyboardContext: KeyboardContext) {
    self.keyboardContext = keyboardContext
    let configured = keyboardContext.symbolsOfNumericNineGridKeyboard
    // 配置为空 (老配置没写) 时按默认四符号展示,
    // 首次增删排才把整列落盘, 打开看看不改配置。
    self.symbols = configured.isEmpty ? Self.defaultSymbols : configured
    super.init(frame: .zero)
    setupView()
  }

  private var dark: Bool { keyboardContext.hasDarkColorScheme }

  private func setupView() {
    backgroundColor = QiziTheme.canvas(dark: dark)

    let title = UILabel()
    title.text = "数字键盘符号"
    title.font = .systemFont(ofSize: 16, weight: .semibold)
    title.textColor = QiziTheme.ink(dark: dark)

    let subtitle = UILabel()
    subtitle.text = "左侧符号列 · 点按删除, 长按拖动排序, 点下方符号添加"
    subtitle.font = .systemFont(ofSize: 12)
    subtitle.textColor = QiziTheme.ink3(dark: dark)
    subtitle.numberOfLines = 1
    subtitle.adjustsFontSizeToFitWidth = true
    subtitle.minimumScaleFactor = 0.8

    let textStack = UIStackView(arrangedSubviews: [title, subtitle])
    textStack.axis = .vertical
    textStack.spacing = 2

    let restoreButton = makeTextButton("恢复默认") { [weak self] in
      guard let self else { return }
      symbols = Self.defaultSymbols
      persist()
      collectionView.reloadData()
    }
    let doneButton = UIButton(type: .system)
    doneButton.setTitle("完成", for: .normal)
    doneButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
    doneButton.setTitleColor(QiziTheme.sendKeyText(dark: dark), for: .normal)
    doneButton.backgroundColor = QiziTheme.sendKey(dark: dark)
    doneButton.layer.cornerRadius = 16
    doneButton.layer.cornerCurve = .continuous
    doneButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 18, bottom: 6, right: 18)
    doneButton.addAction(UIAction { [weak self] _ in self?.onClose?() },
                         for: .touchUpInside)

    let header = UIStackView(arrangedSubviews: [textStack, restoreButton, doneButton])
    header.axis = .horizontal
    header.alignment = .center
    header.spacing = 12
    header.translatesAutoresizingMaskIntoConstraints = false
    addSubview(header)

    let layout = UICollectionViewFlowLayout()
    layout.minimumInteritemSpacing = 6
    layout.minimumLineSpacing = 6
    layout.sectionInset = UIEdgeInsets(top: 6, left: 12, bottom: 10, right: 12)
    layout.headerReferenceSize = CGSize(width: 0, height: 26)
    collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    collectionView.backgroundColor = .clear
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.register(
      NumericSymbolChipCell.self,
      forCellWithReuseIdentifier: NumericSymbolChipCell.identifier)
    collectionView.register(
      NumericSymbolSectionHeader.self,
      forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
      withReuseIdentifier: NumericSymbolSectionHeader.identifier)
    let longPress = UILongPressGestureRecognizer(
      target: self, action: #selector(longPressed(_:)))
    collectionView.addGestureRecognizer(longPress)
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(collectionView)

    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      collectionView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
      collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }

  private func makeTextButton(
    _ title: String, action: @escaping () -> Void
  ) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 13)
    button.setTitleColor(QiziTheme.ink3(dark: dark), for: .normal)
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  // MARK: - 落盘

  /// 与工具菜单偏好格同一条持久化路径 (见
  /// KeyboardToolbarView.applyToolSetting): 内存配置
  /// 即时生效 + UserDefaults 全量 + app 配置层只同步
  /// 本字段 + build/hamster.plist。写盘失败不回滚内存。
  private func persist() {
    guard var config = keyboardContext.hamsterConfiguration else { return }
    if config.keyboard == nil { config.keyboard = KeyboardConfiguration() }
    config.keyboard?.symbolsOfGridOfNumericKeyboard = symbols
    keyboardContext.hamsterConfiguration = config
    do {
      try HamsterConfigurationRepositories.shared.saveToUserDefaults(config)
      var appConfig = (try? HamsterConfigurationRepositories.shared
        .loadAppConfigurationFromUserDefaults()) ?? HamsterConfiguration(
          general: GeneralConfiguration(),
          toolbar: KeyboardToolbarConfiguration(),
          keyboard: KeyboardConfiguration(),
          rime: RimeConfiguration(),
          swipe: KeyboardSwipeConfiguration(),
          keyboards: nil)
      if appConfig.keyboard == nil { appConfig.keyboard = KeyboardConfiguration() }
      appConfig.keyboard?.symbolsOfGridOfNumericKeyboard = symbols
      try HamsterConfigurationRepositories.shared
        .saveAppConfigurationToUserDefaults(appConfig)
      try HamsterConfigurationRepositories.shared.saveToPropertyList(
        config: config,
        path: FileManager.appGroupUserDataDirectoryURL
          .appendingPathComponent("/build/hamster.plist"))
      // 自己写的 plist 登记 mtime (270, 与工具栏同路)。
      keyboardContext.noteHamsterPlistWritten()
    } catch {
      Logger.statistics.error(
        "numeric symbol save error: \(error.localizedDescription)")
    }
  }

  @objc private func longPressed(_ gesture: UILongPressGestureRecognizer) {
    switch gesture.state {
    case .began:
      let point = gesture.location(in: collectionView)
      guard let indexPath = collectionView.indexPathForItem(at: point),
            indexPath.section == 0 else { return }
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
}

extension NumericSymbolEditorView:
  UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  func numberOfSections(in collectionView: UICollectionView) -> Int { 2 }

  func collectionView(
    _ collectionView: UICollectionView, numberOfItemsInSection section: Int
  ) -> Int {
    section == 0 ? symbols.count : Self.pool.count
  }

  func collectionView(
    _ collectionView: UICollectionView,
    viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath
  ) -> UICollectionReusableView {
    let header = collectionView.dequeueReusableSupplementaryView(
      ofKind: kind,
      withReuseIdentifier: NumericSymbolSectionHeader.identifier,
      for: indexPath)
    (header as? NumericSymbolSectionHeader)?.configure(
      text: indexPath.section == 0
        ? "当前符号列 (带墨点的前 4 个直接可见)" : "添加符号",
      dark: dark)
    return header
  }

  func collectionView(
    _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
  ) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(
      withReuseIdentifier: NumericSymbolChipCell.identifier, for: indexPath)
    guard let cell = cell as? NumericSymbolChipCell else { return cell }
    if indexPath.section == 0 {
      cell.configure(
        symbol: symbols[indexPath.item],
        state: .current(isVisibleSlot: indexPath.item < 4), dark: dark)
    } else {
      let symbol = Self.pool[indexPath.item]
      cell.configure(
        symbol: symbol,
        state: symbols.contains(symbol) ? .alreadyAdded : .pool, dark: dark)
    }
    return cell
  }

  func collectionView(
    _ collectionView: UICollectionView,
    layout collectionViewLayout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    // 与符号菜单同为 8 列大格, 手指不用换瞄准习惯。
    let columns: CGFloat = 8
    let available = collectionView.bounds.width - 24 - 6 * (columns - 1)
    let width = available > 0 ? available / columns : 44
    return CGSize(width: width, height: width)
  }

  func collectionView(
    _ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath
  ) {
    collectionView.deselectItem(at: indexPath, animated: true)
    if indexPath.section == 0 {
      // 至少留一个, 空列会让数字键盘左栏塌掉。
      guard symbols.count > 1, symbols.indices.contains(indexPath.item)
      else { return }
      symbols.remove(at: indexPath.item)
    } else {
      let symbol = Self.pool[indexPath.item]
      guard !symbols.contains(symbol) else { return }
      symbols.append(symbol)
    }
    persist()
    collectionView.reloadData()
  }

  func collectionView(
    _ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath
  ) -> Bool {
    indexPath.section == 0
  }

  func collectionView(
    _ collectionView: UICollectionView,
    moveItemAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath
  ) {
    guard sourceIndexPath.section == 0,
          symbols.indices.contains(sourceIndexPath.item) else { return }
    let symbol = symbols.remove(at: sourceIndexPath.item)
    symbols.insert(
      symbol, at: min(destinationIndexPath.item, symbols.count))
    persist()
    DispatchQueue.main.async { [weak self] in
      self?.collectionView.reloadData()
    }
  }

  func collectionView(
    _ collectionView: UICollectionView,
    targetIndexPathForMoveFromItemAt originalIndexPath: IndexPath,
    toProposedIndexPath proposedIndexPath: IndexPath
  ) -> IndexPath {
    IndexPath(
      item: min(proposedIndexPath.item, max(0, symbols.count - 1)),
      section: 0)
  }
}

private final class NumericSymbolSectionHeader: UICollectionReusableView {
  static let identifier = "NumericSymbolSectionHeader"
  private let label = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    label.font = .systemFont(ofSize: 12)
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(text: String, dark: Bool) {
    label.text = text
    label.textColor = QiziTheme.ink3(dark: dark)
  }
}

/// 符号 chip: 当前列 = 键帽底 + 右上 × 徽 + 前 4 墨点;
/// 候选池 = 键帽底; 已添加 = 变淡 (不可重复加)。
private final class NumericSymbolChipCell: UICollectionViewCell {
  static let identifier = "NumericSymbolChipCell"

  enum State {
    case current(isVisibleSlot: Bool)
    case pool
    case alreadyAdded
  }

  private let label = UILabel()
  private let dot = UIView()
  private let deleteBadge = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.layer.cornerRadius = 12
    contentView.layer.cornerCurve = .continuous
    contentView.clipsToBounds = false

    label.font = .systemFont(ofSize: 20, weight: QiziTheme.symbolWeight)
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.6
    label.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(label)

    dot.layer.cornerRadius = 3
    dot.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(dot)

    deleteBadge.text = "×"
    deleteBadge.font = .systemFont(ofSize: 11, weight: .bold)
    deleteBadge.textAlignment = .center
    deleteBadge.layer.cornerRadius = 8
    deleteBadge.clipsToBounds = true
    deleteBadge.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(deleteBadge)

    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      label.leadingAnchor.constraint(
        greaterThanOrEqualTo: contentView.leadingAnchor, constant: 2),
      label.trailingAnchor.constraint(
        lessThanOrEqualTo: contentView.trailingAnchor, constant: -2),
      dot.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
      dot.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 5),
      dot.widthAnchor.constraint(equalToConstant: 6),
      dot.heightAnchor.constraint(equalToConstant: 6),
      deleteBadge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: -4),
      deleteBadge.trailingAnchor.constraint(
        equalTo: contentView.trailingAnchor, constant: 4),
      deleteBadge.widthAnchor.constraint(equalToConstant: 16),
      deleteBadge.heightAnchor.constraint(equalToConstant: 16),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(symbol: String, state: State, dark: Bool) {
    label.text = symbol
    contentView.backgroundColor = QiziTheme.key(dark: dark)
    dot.backgroundColor = QiziTheme.ink(dark: dark)
    deleteBadge.backgroundColor = QiziTheme.ink(dark: dark)
    deleteBadge.textColor = QiziTheme.sendKeyText(dark: dark)
    switch state {
    case .current(let isVisibleSlot):
      label.textColor = QiziTheme.ink(dark: dark)
      contentView.alpha = 1
      dot.isHidden = !isVisibleSlot
      deleteBadge.isHidden = false
      accessibilityLabel = isVisibleSlot
        ? "符号 \(symbol), 直接可见" : "符号 \(symbol)"
      accessibilityHint = "点按删除, 长按拖动排序"
    case .pool:
      label.textColor = QiziTheme.ink(dark: dark)
      contentView.alpha = 1
      dot.isHidden = true
      deleteBadge.isHidden = true
      accessibilityLabel = "添加符号 \(symbol)"
      accessibilityHint = nil
    case .alreadyAdded:
      label.textColor = QiziTheme.ink4(dark: dark)
      contentView.alpha = 0.45
      dot.isHidden = true
      deleteBadge.isHidden = true
      accessibilityLabel = "符号 \(symbol), 已在符号列中"
      accessibilityHint = nil
    }
  }
}
