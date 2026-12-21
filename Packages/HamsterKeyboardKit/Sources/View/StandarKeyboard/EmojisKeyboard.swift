//
//  EmojisKeyboard.swift
//
//  表情面板 (build-109 反馈 PART C 重做, 对照原生 emoji 键盘截图):
//  顶部: 分类标题 (左对齐, 随滚动/切换更新)
//  中间: emoji 网格横向连续滚动 (10 列 × 4 行, 紧凑间距,
//        左右滑翻页; 分类是连续的段, 滑到哪段标题/底栏跟到哪段)
//  底部: 返回圆钮 | 自绘细线分类图标 (10 类) | ⌫ 删除;
//        手指在分类栏上横滑快速切换分类 (原生同款), 每跨一类
//        一次 selection 震动, 网格同步滚到该类开头。
//  分类细化 (对齐原生底栏顺序): 最近使用 / 表情 / 人物 /
//  动物与自然 / 食物与饮料 / 活动 / 旅行与地点 / 物品 /
//  符号 / 旗帜。表情与人物由 EmojiCategory.smileys 按
//  🫶(手势起) / 👶(人物起) 切三段中的两段合并手势进人物。
//  点按插入 emoji 文本; ⌫ 删一个字符; 返回钮回到键盘。
//  底色透明, 与键盘根同一块玻璃底 (自定义配色方案除外)。
//  九宫格右列第三行的 😊 键经 .keyboardType(.emojis) 切到本面板;
//  .emojis 不是主键盘 (不进 primaryKeyboardStack), 返回钮用
//  returnKeyboardType() 回到九宫格。
//

import HamsterKit
import HamsterUIKit
import UIKit

/// 表情面板分类: 图标 (自绘 QiziIconSet) 与数据一一对应。
/// frequent 每次进入/插入后重新读 (最近使用随点按更新)。
private enum EmojiPanelCategory: CaseIterable {
  case frequent
  case smileys
  case people
  case animals
  case foods
  case activities
  case travels
  case objects
  case symbols
  case flags

  /// 底部栏自绘细线图标 id (与原生底栏语义一致, 几何自绘)。
  var icon: String {
    switch self {
    case .frequent: return "catFrequent"
    case .smileys: return "catSmileys"
    case .people: return "catPeople"
    case .animals: return "catAnimals"
    case .foods: return "catFoods"
    case .activities: return "catActivities"
    case .travels: return "catTravel"
    case .objects: return "catObjects"
    case .symbols: return "catSymbols"
    case .flags: return "catFlags"
    }
  }

  var title: String {
    switch self {
    case .frequent: return "最近使用"
    case .smileys: return "表情"
    case .people: return "人物"
    case .animals: return "动物与自然"
    case .foods: return "食物与饮料"
    case .activities: return "活动"
    case .travels: return "旅行与地点"
    case .objects: return "物品"
    case .symbols: return "符号"
    case .flags: return "旗帜"
    }
  }

  var emojis: [Emoji] {
    switch self {
    case .frequent: return EmojiCategory.frequent.emojis
    case .smileys: return Self.smileysSplit.faces
    case .people: return Self.smileysSplit.people
    case .animals: return EmojiCategory.animals.emojis
    case .foods: return EmojiCategory.foods.emojis
    case .activities: return EmojiCategory.activities.emojis
    case .travels: return EmojiCategory.travels.emojis
    case .objects: return EmojiCategory.objects.emojis
    case .symbols: return EmojiCategory.symbols.emojis
    case .flags: return EmojiCategory.flags.emojis
    }
  }

  /// smileys 数据一段含表情+手势+人物, 按标记切开 (数据固定在
  /// EmojiCategory, 标记找不到时整段归表情, 不丢数据)。
  private static let smileysSplit: (faces: [Emoji], people: [Emoji]) = {
    let all = EmojiCategory.smileys.emojis
    guard let handsIndex = all.firstIndex(where: { $0.char == "🫶" }) else {
      return (all, [])
    }
    return (Array(all[..<handsIndex]), Array(all[handsIndex...]))
  }()
}

class EmojisKeyboard: NibLessView {
  private let actionHandler: KeyboardActionHandler
  private let appearance: KeyboardAppearance
  private let keyboardContext: KeyboardContext
  private let rimeContext: RimeContext

  /// 每段的数据快照 (frequent 会刷新, 其余 init 时算一次)。
  private var categoryEmojis: [[Emoji]] = EmojiPanelCategory.allCases.map { $0.emojis }
  private var selectedCategory: EmojiPanelCategory = .smileys
  /// 程序滚动 (点/滑分类栏) 期间不让 scrollViewDidScroll 反向改选中。
  private var isProgrammaticScroll = false
  /// 分类栏横滑当前命中的下标 (震动去重)。
  private var scrubIndex: Int?
  /// 选中气泡的连续位置 (分数下标, build-112 反馈 6):
  /// 横滑分类栏时跟手指 x、横滑网格时跟 contentOffset
  /// 插值, 不再等滚动结束/跨类才跳一格; 旧版每跨一类
  /// 0.3s spring pop 缩放, 快拖时气泡明显滞后于手指。
  private var bubbleFractionalIndex: CGFloat = 1
  private var lastCategoryStackFrame: CGRect = .zero

  /// 选中气泡: 墨色实心圆, 在分类图标下层连续移动;
  /// 按钮本身不再画选中底色。
  private lazy var selectionBubble: UIView = {
    let view = UIView()
    view.backgroundColor = QiziIcons.ink
    view.layer.cornerRadius = 17
    view.layer.cornerCurve = .continuous
    view.isUserInteractionEnabled = false
    return view
  }()

  /// 网格几何: 10 列, 格宽随面板宽; 4 行填满网格高。
  private static let columns = 10
  private static let rows = 4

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
    layout.scrollDirection = .horizontal
    layout.minimumInteritemSpacing = 0
    layout.minimumLineSpacing = 0
    layout.sectionInset = .zero
    let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
    view.backgroundColor = .clear
    view.showsHorizontalScrollIndicator = false
    view.decelerationRate = .fast
    view.translatesAutoresizingMaskIntoConstraints = false
    view.dataSource = self
    view.delegate = self
    view.register(EmojiGridCell.self, forCellWithReuseIdentifier: EmojiGridCell.reuseIdentifier)
    return view
  }()

  /// 返回圆钮: 键帽底圆 + 墨色细线箭头 (与工具栏圆钮同款)。
  private lazy var backButton: UIButton = {
    let button = UIButton(type: .system)
    button.setImage(QiziIcons.image(QiziIcons.back, size: QiziIcons.bottomBarIconSize), for: .normal)
    button.tintColor = QiziIcons.ink
    button.backgroundColor = QiziIcons.keyBackground
    button.layer.cornerRadius = 17
    button.layer.cornerCurve = .continuous
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
    return button
  }()

  /// ⌫ 删除: 删一个字符。
  private lazy var deleteButton: UIButton = {
    let button = UIButton(type: .system)
    button.setImage(QiziIcons.image(QiziIcons.delete, size: QiziIcons.bottomBarIconSize), for: .normal)
    button.tintColor = QiziIcons.ink2
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
    return button
  }()

  /// 分类图标容器: 10 个按钮等宽填满 (窄屏自动收窄, 图标 19pt)。
  private lazy var categoryStack: UIStackView = {
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.alignment = .center
    stack.distribution = .fillEqually
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  private var categoryButtons: [UIButton] = []

  /// 面板高度约束: 面板自身必须有显式高度, 否则输入视图高度由
  /// 内容决定, 本面板没有内在高度, 网格会被压到 0 高。
  private var heightConstraint: NSLayoutConstraint?

  /// 面板高度 = 标准键盘高度 (4 行 × 行高), 与九宫格/26 键同高。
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
    collectionView.reloadData()
    updateCategorySelection()
    // 首帧停在「表情」段开头 (最近使用在它左边, 左滑可达)。
    DispatchQueue.main.async { [weak self] in
      self?.scrollToCategory(.smileys, animated: false)
    }
  }

  override func constructViewHierarchy() {
    addSubview(titleLabel)
    addSubview(collectionView)
    addSubview(backButton)
    // 气泡在分类栏下层 (图标画在气泡上)。
    addSubview(selectionBubble)
    addSubview(categoryStack)
    addSubview(deleteButton)

    for (index, category) in EmojiPanelCategory.allCases.enumerated() {
      let button = UIButton(type: .system)
      button.setImage(QiziIcons.image(category.icon, size: QiziIcons.bottomBarIconSize), for: .normal)
      button.tintColor = QiziIcons.ink3
      button.accessibilityLabel = category.title
      button.translatesAutoresizingMaskIntoConstraints = false
      button.tag = index
      button.addTarget(self, action: #selector(categoryTapped(_:)), for: .touchUpInside)
      categoryButtons.append(button)
      categoryStack.addArrangedSubview(button)
    }
    // 分类栏横滑快切: 手指在图标栏上滑动, 命中哪类切哪类。
    // 手势挂在容器上, 按钮点按仍走 touchUpInside (滑动时手势
    // 识别后取消按钮触摸, 不会误触发点按)。
    let scrub = UIPanGestureRecognizer(target: self, action: #selector(categoryScrubbed(_:)))
    scrub.cancelsTouchesInView = true
    categoryStack.addGestureRecognizer(scrub)
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      titleLabel.heightAnchor.constraint(equalToConstant: 20),

      collectionView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
      collectionView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
      collectionView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
      collectionView.bottomAnchor.constraint(equalTo: categoryStack.topAnchor, constant: -2),

      backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      backButton.centerYAnchor.constraint(equalTo: categoryStack.centerYAnchor),
      backButton.widthAnchor.constraint(equalToConstant: 34),
      backButton.heightAnchor.constraint(equalToConstant: 34),

      categoryStack.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 4),
      categoryStack.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -2),
      categoryStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
      categoryStack.heightAnchor.constraint(equalToConstant: 40),

      deleteButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      deleteButton.centerYAnchor.constraint(equalTo: categoryStack.centerYAnchor),
      deleteButton.widthAnchor.constraint(equalToConstant: 34),
      deleteButton.heightAnchor.constraint(equalToConstant: 40),
    ])
    for button in categoryButtons {
      button.heightAnchor.constraint(equalToConstant: 34).isActive = true
    }
    heightConstraint = heightAnchor.constraint(equalToConstant: emojiPanelHeight)
    heightConstraint?.isActive = true
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if heightConstraint?.constant != emojiPanelHeight {
      heightConstraint?.constant = emojiPanelHeight
    }
    if categoryStack.frame != lastCategoryStackFrame {
      lastCategoryStackFrame = categoryStack.frame
      positionBubble(animated: false)
    }
  }

  /// 按分数下标摆气泡: 中心 = 分类栏内 (下标+0.5) 等分点。
  private func positionBubble(animated: Bool) {
    guard categoryStack.bounds.width > 0 else { return }
    let count = CGFloat(EmojiPanelCategory.allCases.count)
    let segmentWidth = categoryStack.bounds.width / count
    let center = CGPoint(
      x: categoryStack.frame.minX
        + (bubbleFractionalIndex + 0.5) * segmentWidth,
      y: categoryStack.frame.midY)
    // 直径不超过等分段宽, 免得压住相邻图标 (窄屏段宽 <34)。
    let diameter = min(34, segmentWidth)
    selectionBubble.layer.cornerRadius = diameter / 2
    let frame = CGRect(
      x: center.x - diameter / 2, y: center.y - diameter / 2,
      width: diameter, height: diameter)
    if animated, !QiziMotion.reduceMotion {
      UIView.animate(
        withDuration: 0.22, delay: 0,
        usingSpringWithDamping: 0.9, initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.selectionBubble.frame = frame
      }
    } else {
      selectionBubble.frame = frame
    }
  }

  override func setupAppearance() {
    // 与键盘根同一块玻璃底: 默认画布时透明, 露出根视图的
    // 半透明纱 + 系统材质, 面板底边不与系统底区留色差缝;
    // 自定义配色方案才用方案的不透明底色。
    let dark = keyboardContext.hasDarkColorScheme
    let canvas = appearance.backgroundStyle.backgroundColor
    backgroundColor = QiziTheme.isDefaultCanvas(canvas, dark: dark)
      ? .clear : canvas
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
      setupAppearance()
    }
  }

  // MARK: - 分类切换

  private func updateCategorySelection(moveBubble: Bool = true) {
    // 标题切换: 旧标题先退、新标题淡入微移 (beui content swap,
    // transitions.dev text swap 150ms); 减弱动态时直接换。
    if titleLabel.text != selectedCategory.title, !QiziMotion.reduceMotion {
      UIView.transition(with: titleLabel, duration: QiziMotion.closeDuration,
                        options: [.transitionCrossDissolve]) {
        self.titleLabel.text = self.selectedCategory.title
      }
    } else {
      titleLabel.text = selectedCategory.title
    }
    for (index, button) in categoryButtons.enumerated() {
      let selected = EmojiPanelCategory.allCases[index] == selectedCategory
      // 选中底色由连续移动的气泡画, 按钮只换图标色:
      // 选中画布色 (压在墨色气泡上), 未选次墨细线。
      button.backgroundColor = .clear
      button.tintColor = selected ? QiziIcons.canvas : QiziIcons.ink3
      button.layer.cornerRadius = 17
      button.layer.cornerCurve = .continuous
    }
    // 最近使用为空不显示提示文字 (build-112 反馈), 空段
    // 本身即状态, 标题已说明当前分类。
    if moveBubble,
       let index = EmojiPanelCategory.allCases.firstIndex(of: selectedCategory) {
      bubbleFractionalIndex = CGFloat(index)
      positionBubble(animated: true)
    }
  }

  /// 选中分类并把网格滚到该段开头。
  private func selectCategory(
    _ category: EmojiPanelCategory, animated: Bool = true,
    moveBubble: Bool = true
  ) {
    if category == .frequent {
      refreshFrequent()
    }
    selectedCategory = category
    updateCategorySelection(moveBubble: moveBubble)
    scrollToCategory(category, animated: animated)
  }

  private func refreshFrequent() {
    categoryEmojis[0] = EmojiCategory.frequent.emojis
    collectionView.reloadSections(IndexSet(integer: 0))
  }

  /// 段在内容坐标里的 x 起点: 前面各段列数 × 格宽。
  private func sectionOffsetX(_ section: Int) -> CGFloat {
    let cellWidth = gridCellSize.width
    var columns = 0
    for index in 0..<section {
      columns += Self.columnCount(for: categoryEmojis[index].count)
    }
    return CGFloat(columns) * cellWidth
  }

  private static func columnCount(for count: Int) -> Int {
    max(1, Int(ceil(Double(count) / Double(rows))))
  }

  private var gridCellSize: CGSize {
    let width = collectionView.bounds.width
    let height = collectionView.bounds.height
    guard width > 0, height > 0 else { return CGSize(width: 36, height: 36) }
    return CGSize(
      width: floor(width / CGFloat(Self.columns)),
      height: floor(height / CGFloat(Self.rows)))
  }

  private func scrollToCategory(_ category: EmojiPanelCategory, animated: Bool) {
    guard let section = EmojiPanelCategory.allCases.firstIndex(of: category) else { return }
    let targetX = sectionOffsetX(section)
    let maxX = max(0, collectionView.contentSize.width - collectionView.bounds.width)
    isProgrammaticScroll = true
    collectionView.setContentOffset(
      CGPoint(x: min(targetX, maxX), y: 0), animated: animated)
    if !animated {
      isProgrammaticScroll = false
    }
  }

  // MARK: - 动作

  @objc private func categoryTapped(_ sender: UIButton) {
    selectCategory(EmojiPanelCategory.allCases[sender.tag])
  }

  /// 分类栏横滑: 气泡连续跟手指 x (分数下标插值, 不等
  /// 跨类/滚动结束); 最近类切换 + 震动, 网格直接落位
  /// 不播滚动动画 (快拖时逐类动画会排队滞后); 松手气泡
  /// 吸附到选中类中心。
  @objc private func categoryScrubbed(_ gesture: UIPanGestureRecognizer) {
    let count = categoryButtons.count
    guard count > 0, categoryStack.bounds.width > 0 else { return }
    switch gesture.state {
    case .began, .changed:
      let x = gesture.location(in: categoryStack).x
      let fractional = min(
        CGFloat(count - 1),
        max(0, x / categoryStack.bounds.width * CGFloat(count) - 0.5))
      bubbleFractionalIndex = fractional
      positionBubble(animated: false)
      let index = min(count - 1, max(0, Int(fractional.rounded())))
      guard index != scrubIndex else { return }
      scrubIndex = index
      let category = EmojiPanelCategory.allCases[index]
      if category != selectedCategory {
        UISelectionFeedbackGenerator().selectionChanged()
        selectCategory(category, animated: false, moveBubble: false)
      }
    case .ended, .cancelled, .failed:
      scrubIndex = nil
      if let index = EmojiPanelCategory.allCases.firstIndex(of: selectedCategory) {
        bubbleFractionalIndex = CGFloat(index)
        positionBubble(animated: true)
      }
    default:
      break
    }
  }

  @objc private func backTapped() {
    keyboardContext.setKeyboardType(keyboardContext.returnKeyboardType())
  }

  @objc private func deleteTapped() {
    actionHandler.handle(.press, on: .backspace)
  }

  /// 点按插入 emoji: 先把未上屏的拼音候选顶上去, 再走标准
  /// 释放动作插 emoji 文本; 最近使用随之刷新 (不打断当前段)。
  private func insertEmoji(_ emoji: Emoji) {
    if !rimeContext.userInputKey.isEmpty {
      if let first = rimeContext.firstEngineSuggestion {
        keyboardContext.textDocumentProxy.insertText(first.text)
      }
      rimeContext.reset()
    }
    actionHandler.handle(.release, on: .emoji(emoji))
    // 只在正看最近使用时刷新: 其它段刷新会改变首段列数,
    // 把当前视口顶偏; 切到最近使用时 selectCategory 会刷新。
    if selectedCategory == .frequent {
      refreshFrequent()
    }
  }
}

// MARK: - UICollectionViewDataSource / Delegate

extension EmojisKeyboard: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
  func numberOfSections(in collectionView: UICollectionView) -> Int {
    categoryEmojis.count
  }

  func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    categoryEmojis[section].count
  }

  func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: EmojiGridCell.reuseIdentifier, for: indexPath) as! EmojiGridCell
    cell.configure(with: categoryEmojis[indexPath.section][indexPath.item])
    return cell
  }

  func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
    gridCellSize
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: false)
    insertEmoji(categoryEmojis[indexPath.section][indexPath.item])
  }

  /// 网格横滑时标题/底栏跟随当前段 (以视口左缘所在段为准,
  /// 与原生一致: 标题显示正在看的那类)。
  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard !isProgrammaticScroll else { return }
    let x = scrollView.contentOffset.x + gridCellSize.width / 2
    var section = 0
    for index in categoryEmojis.indices {
      if sectionOffsetX(index) <= x { section = index }
    }
    // 气泡按滚动偏移在相邻分类间连续插值 (直接跟
    // contentOffset, 不等滚动停稳): 段起点取可达偏移
    // (末段滚不到左缘时以最大偏移为终点)。
    let maxX = max(0, collectionView.contentSize.width - collectionView.bounds.width)
    let offset = min(max(0, scrollView.contentOffset.x), maxX)
    let starts = categoryEmojis.indices.map {
      min(sectionOffsetX($0), maxX)
    }
    var fractional = CGFloat(starts.count - 1)
    for index in starts.indices {
      let start = starts[index]
      let end = index + 1 < starts.count ? starts[index + 1] : maxX
      if offset <= end || index == starts.count - 1 {
        fractional = end > start
          ? CGFloat(index) + (offset - start) / (end - start)
          : CGFloat(index)
        break
      }
    }
    bubbleFractionalIndex = min(
      CGFloat(starts.count - 1), max(0, fractional))
    positionBubble(animated: false)
    let category = EmojiPanelCategory.allCases[section]
    if category != selectedCategory {
      selectedCategory = category
      updateCategorySelection(moveBubble: false)
    }
  }

  func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
    isProgrammaticScroll = false
  }

  /// 用户抓住网格打断程序滚动动画: 立刻交还给手指,
  /// 气泡从这一刻起跟 contentOffset 插值。
  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    isProgrammaticScroll = false
  }
}

/// 表情网格格子: 居中 emoji (27pt, 紧凑间距下仍清晰)。
private class EmojiGridCell: UICollectionViewCell {
  static let reuseIdentifier = "EmojiGridCell"

  private let emojiLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 27)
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
    // 点按反馈: 浅灰圆底闪一下 (原生无, 但键盘内点按需要确认感;
    // 用 capsule 色小圆, 不抢 emoji 本身)。
    selectedBackgroundView = {
      let view = UIView()
      view.backgroundColor = QiziIcons.capsuleBackground
      view.layer.cornerRadius = 16
      view.layer.cornerCurve = .continuous
      return view
    }()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(with emoji: Emoji) {
    emojiLabel.text = emoji.char
  }
}
