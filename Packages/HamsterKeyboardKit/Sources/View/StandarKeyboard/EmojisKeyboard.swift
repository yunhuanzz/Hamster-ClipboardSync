//
//  EmojisKeyboard.swift
//
//  表情面板 (仿微信输入法 emoji 界面):
//  顶部: 分类标题
//  中间: emoji 网格 (每行 9 个, 可滚动)
//  底部: 分类切换栏 — 墨色返回圆钮 (回键盘) | SF 细线分类图标 | ⌫ 删除
//  点按插入 emoji 文本; ⌫ 删一个字符; 返回钮回到键盘。
//  build-105: 绿色返回 + emoji 分类图标改为统一墨色板 +
//  SF Symbols 细线 (小而美, 与工具栏同一图标语言)。
//  先做“表情符号与人物”+ 最近使用, 其他分类图标先摆出来,
//  点按后若暂无内容显示提示 (绝不点按无反应)。
//  第 9 轮: 右上角“✨定制表情”“···”是占位 toast、无实际功能,
//  用户让去掉, 已删 (连同短暂提示 toast 机制一起删);
//  底部符号分类键原来显示 KeyboardKit 的 "T&%" 标签 (像乱码),
//  改成“符号”文字。
//  底色取 appearance.backgroundStyle.backgroundColor (与键盘本体同一块
//  系统底色, 不写死色值, 深色模式同样一致)。
//  九宫格右列第三行的 😊 键经 .keyboardType(.emojis) 切到本面板;
//  .emojis 不是主键盘 (不进 primaryKeyboardStack), 返回钮用
//  returnKeyboardType() 回到九宫格。

import HamsterKit
import HamsterUIKit
import UIKit

/// 表情面板的分类: 图标与数据一一对应 EmojiCategory。
/// frequent 每次选中时重新读 (最近使用会随点按更新)。
private enum EmojiPanelCategory: CaseIterable {
  case frequent
  case smileys
  case animals
  case foods
  case activities
  case symbols
  case flags

  /// 底部栏图标: SF Symbols 细线名 (build-105: 原 emoji 图标
  /// 彩色粗大、与统一美术冲突; 全部取 iOS 15 可用符号)。
  var icon: String {
    switch self {
    case .frequent: return "clock"
    case .smileys: return "face.smiling"
    case .animals: return "leaf"
    case .foods: return "fork.knife"
    case .activities: return "sportscourt"
    case .symbols: return "number"
    case .flags: return "flag"
    }
  }

  /// 顶部标题。
  var title: String {
    switch self {
    case .frequent: return "最近使用"
    case .smileys: return "表情符号与人物"
    case .animals: return "动物与自然"
    case .foods: return "食物与饮料"
    case .activities: return "活动"
    case .symbols: return "符号"
    case .flags: return "旗帜"
    }
  }

  var emojis: [Emoji] {
    switch self {
    case .frequent: return EmojiCategory.frequent.emojis
    case .smileys: return EmojiCategory.smileys.emojis
    case .animals: return EmojiCategory.animals.emojis
    case .foods: return EmojiCategory.foods.emojis
    case .activities: return EmojiCategory.activities.emojis
    case .symbols: return EmojiCategory.symbols.emojis
    case .flags: return EmojiCategory.flags.emojis
    }
  }

  /// 空分类的提示 (点按后显示, 不让分类栏看起来没反应)。
  var emptyHint: String {
    switch self {
    case .frequent: return "还没有用过的表情\n点过的表情会出现在这里"
    default: return "该分类暂无表情"
    }
  }
}

class EmojisKeyboard: NibLessView {
  private let actionHandler: KeyboardActionHandler
  private let appearance: KeyboardAppearance
  private let keyboardContext: KeyboardContext
  private let rimeContext: RimeContext

  private var selectedCategory: EmojiPanelCategory = .smileys
  private var currentEmojis: [Emoji] = EmojiCategory.smileys.emojis

  private lazy var titleLabel: UILabel = {
    let label = UILabel()
    label.text = EmojiPanelCategory.smileys.title
    label.font = .systemFont(ofSize: 15, weight: .medium)
    label.textColor = QiziIcons.ink
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var collectionView: UICollectionView = {
    let layout = UICollectionViewFlowLayout()
    layout.minimumInteritemSpacing = 0
    layout.minimumLineSpacing = 4
    layout.sectionInset = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
    let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
    view.backgroundColor = .clear
    view.showsVerticalScrollIndicator = false
    view.translatesAutoresizingMaskIntoConstraints = false
    view.dataSource = self
    view.delegate = self
    view.register(EmojiGridCell.self, forCellWithReuseIdentifier: EmojiGridCell.reuseIdentifier)
    return view
  }()

  /// 空分类 / 短暂提示: 居中显示在网格区。
  private lazy var hintLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 14)
    label.textColor = .secondaryLabel
    label.textAlignment = .center
    label.numberOfLines = 0
    label.isHidden = true
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 返回圆钮: 键帽底圆 + 墨色细线箭头 (与工具栏圆钮同款),
  /// 回到键盘 (九宫格)。
  private lazy var backButton: UIButton = {
    let button = UIButton(type: .system)
    button.setImage(QiziIcons.image(QiziIcons.back, configuration: QiziIcons.bottomBarConfiguration()), for: .normal)
    button.tintColor = QiziIcons.ink
    button.backgroundColor = QiziIcons.keyBackground
    button.layer.cornerRadius = 18
    button.layer.cornerCurve = .continuous
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
    return button
  }()

  /// ⌫ 删除: 删一个字符。
  private lazy var deleteButton: UIButton = {
    let button = UIButton(type: .system)
    button.setImage(QiziIcons.image(QiziIcons.delete, configuration: QiziIcons.bottomBarConfiguration()), for: .normal)
    button.tintColor = QiziIcons.ink2
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
    return button
  }()

  /// 分类切换栏: 返回箭头 + 分类图标 + 删除, 间距均分。
  private lazy var categoryBar: UIStackView = {
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.alignment = .center
    stack.distribution = .equalSpacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  /// 分类按钮 (与 EmojiPanelCategory.allCases 一一对应)。
  private var categoryButtons: [UIButton] = []

  /// 表情面板高度约束: 面板自身必须有显式高度, 否则输入视图的高度由内容决定,
  /// 本面板没有内在高度 (collectionView 没有 intrinsicContentSize),
  /// 切换过来时整个面板会被压到只有标题 + 分类栏, 网格区 0 高、一个表情也显示不出来
  /// (build #24 图1 的空白面板就是这么来的; 数据本身是全的)。
  private var heightConstraint: NSLayoutConstraint?

  /// 面板高度 = 标准键盘高度 (4 行 × 行高), 与九宫格/26 键同高。
  /// Pro Max 竖屏 56×4=224; 横屏/其他机型由配置自适应。
  private var emojiPanelHeight: CGFloat {
    KeyboardLayoutConfiguration.standard(for: keyboardContext).rowHeight * 4
  }

  init(actionHandler: KeyboardActionHandler, appearance: KeyboardAppearance, keyboardContext: KeyboardContext, rimeContext: RimeContext) {
    self.actionHandler = actionHandler
    self.appearance = appearance
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext
    super.init(frame: .zero)
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
    // 网格数据在 init 时已就绪 (smileys 是几百个表情), 这里显式加载一次,
    // 避免首帧布局时机问题导致 collectionView 迟迟不问 dataSource。
    reloadGrid()
  }

  override func constructViewHierarchy() {
    addSubview(titleLabel)
    addSubview(collectionView)
    addSubview(hintLabel)
    addSubview(categoryBar)

    categoryBar.addArrangedSubview(backButton)
    for category in EmojiPanelCategory.allCases {
      let button = UIButton(type: .system)
      button.setImage(QiziIcons.image(category.icon, configuration: QiziIcons.bottomBarConfiguration()), for: .normal)
      button.tintColor = QiziIcons.ink3
      button.accessibilityLabel = category.title
      button.translatesAutoresizingMaskIntoConstraints = false
      button.tag = EmojiPanelCategory.allCases.firstIndex(of: category) ?? 0
      button.addTarget(self, action: #selector(categoryTapped(_:)), for: .touchUpInside)
      categoryButtons.append(button)
      categoryBar.addArrangedSubview(button)
    }
    categoryBar.addArrangedSubview(deleteButton)
    updateCategorySelection()
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),

      collectionView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
      collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: categoryBar.topAnchor),

      hintLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
      hintLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor),
      hintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: collectionView.leadingAnchor, constant: 32),
      hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: collectionView.trailingAnchor, constant: -32),

      categoryBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      categoryBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      categoryBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
      categoryBar.heightAnchor.constraint(equalToConstant: 44),

      backButton.widthAnchor.constraint(equalToConstant: 36),
      backButton.heightAnchor.constraint(equalToConstant: 36),
      deleteButton.widthAnchor.constraint(equalToConstant: 36),
      deleteButton.heightAnchor.constraint(equalToConstant: 36),
    ])
    // 分类按钮 30pt 宽: 7 个分类 + 返回 + 删除共 278pt,
    // 窄屏 (320pt, 栏宽 296pt) 也放得下。
    for button in categoryButtons {
      button.widthAnchor.constraint(equalToConstant: 30).isActive = true
      button.heightAnchor.constraint(equalToConstant: 34).isActive = true
    }
    // 面板自身高度 (见 heightConstraint 注释): 没有它, 输入视图高度由内容决定,
    // 本面板没有内在高度, 网格会被压到 0 高。
    heightConstraint = heightAnchor.constraint(equalToConstant: emojiPanelHeight)
    heightConstraint?.isActive = true
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // 横竖屏切换时行高会变 (Pro Max 竖屏 56 / 横屏 40), 同步更新面板高度。
    // 只在变化时改 constant, 避免反复触发布局。
    if heightConstraint?.constant != emojiPanelHeight {
      heightConstraint?.constant = emojiPanelHeight
    }
  }

  override func setupAppearance() {
    // 与键盘本体同一块系统底色, 不写死色值 (深色模式同样一致)。
    backgroundColor = appearance.backgroundStyle.backgroundColor
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      setupAppearance()
    }
  }

  // MARK: - 分类切换

  private func updateCategorySelection() {
    for (index, button) in categoryButtons.enumerated() {
      let selected = EmojiPanelCategory.allCases[index] == selectedCategory
      // 选中: 浅灰胶囊 + 墨色图标; 未选: 透明 + 次墨色。
      button.backgroundColor = selected ? QiziIcons.capsuleBackground : .clear
      button.tintColor = selected ? QiziIcons.ink : QiziIcons.ink3
      button.layer.cornerRadius = 15
      button.layer.cornerCurve = .continuous
    }
  }

  private func selectCategory(_ category: EmojiPanelCategory) {
    selectedCategory = category
    titleLabel.text = category.title
    // 最近使用每次选中时重新读 (点过的 emoji 会立刻出现)。
    currentEmojis = category.emojis
    updateCategorySelection()
    reloadGrid()
  }

  private func reloadGrid() {
    collectionView.reloadData()
    hintLabel.isHidden = !currentEmojis.isEmpty
    if currentEmojis.isEmpty {
      hintLabel.text = selectedCategory.emptyHint
    }
  }

  // MARK: - 动作

  @objc private func categoryTapped(_ sender: UIButton) {
    let category = EmojiPanelCategory.allCases[sender.tag]
    selectCategory(category)
  }

  @objc private func backTapped() {
    // .emojis 不进主键盘栈, returnKeyboardType() 弹回切换前的九宫格。
    keyboardContext.setKeyboardType(keyboardContext.returnKeyboardType())
  }

  @objc private func deleteTapped() {
    // 删一个字符 (退格键的按压动作)。
    actionHandler.handle(.press, on: .backspace)
  }

  /// 点按插入 emoji: 先把未上屏的拼音候选顶上去 (与符号键 insertSymbol
  /// 同款处理), 再经 actionHandler 走标准释放动作插 emoji 文本;
  /// tryRegisterEmoji 会自动把该 emoji 登记到最近使用。
  private func insertEmoji(_ emoji: Emoji) {
    if !rimeContext.userInputKey.isEmpty {
      // 只顶引擎候选的首选; 常用语补全项只能点选, 不顶。
      if let first = rimeContext.firstEngineSuggestion {
        keyboardContext.textDocumentProxy.insertText(first.text)
      }
      rimeContext.reset()
    }
    actionHandler.handle(.release, on: .emoji(emoji))
    // 刚插的 emoji 进了最近使用: 若当前在“最近使用”分类, 立刻刷新网格。
    if selectedCategory == .frequent {
      currentEmojis = selectedCategory.emojis
      reloadGrid()
    }
  }
}

// MARK: - UICollectionViewDataSource / Delegate

extension EmojisKeyboard: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    currentEmojis.count
  }

  func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: EmojiGridCell.reuseIdentifier, for: indexPath) as! EmojiGridCell
    cell.configure(with: currentEmojis[indexPath.item])
    return cell
  }

  func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
    // 每行 9 个 (仿微信), 行高 44。
    // 首次布局时 bounds 可能还是 0, 下限 28 避免负尺寸。
    let width = max(28, floor((collectionView.bounds.width - 16) / 9))
    return CGSize(width: width, height: 44)
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: false)
    insertEmoji(currentEmojis[indexPath.item])
  }
}

/// 表情网格的格子: 一个居中的 emoji (28pt)。
private class EmojiGridCell: UICollectionViewCell {
  static let reuseIdentifier = "EmojiGridCell"

  private let emojiLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 28)
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.addSubview(emojiLabel)
    NSLayoutConstraint.activate([
      emojiLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
      emojiLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(with emoji: Emoji) {
    emojiLabel.text = emoji.char
  }
}
