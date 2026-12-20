//
//  SettingsRootView.swift
//
//  栖字设置首页: 品牌头 + 键盘预览 hero 卡 + 固定快捷操作 (重新部署)
//  + 两列大卡宫格 (9 卡, 每张都进真实页面)。
//  美术与键盘同一套 QiziTheme: 冷灰画布、白卡、墨色图标,
//  绿色只给剪贴板同步。未建成的功能 (辅助/单机) 不占卡,
//  原"更多"页的入口已拆进各卡 (见 SettingsViewModel 枢纽页)。
//

import HamsterKeyboardKit
import HamsterUIKit
import UIKit

public class SettingsRootView: NibLessView {
  // MARK: properties

  let settingsViewModel: SettingsViewModel
  let rimeViewModel: RimeViewModel

  private lazy var scrollView: UIScrollView = {
    let scrollView = UIScrollView()
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.showsVerticalScrollIndicator = false
    return scrollView
  }()

  private lazy var contentStackView: UIStackView = {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }()

  /// 9 张卡: (SF Symbol, 图标色, 标题, 副标题, 目标页)。
  private var cards: [(icon: String, tint: UIColor, title: String, subtitle: String, destination: SettingsSubView)] {
    [
      ("keyboard", SettingsAppearance.ink, "打字与拼音", "布局、词库、模糊拼音与符号", .keyboardSettings),
      ("mic", SettingsAppearance.ink, "语音输入", "长按空格，Apple 离线与豆包", .voiceInput),
      ("doc.on.clipboard", SettingsAppearance.accent, "剪贴板与跨设备", "局域网同步到电脑，不上云", .clipboardSync),
      ("text.bubble", SettingsAppearance.ink, "词库与常用语", "记忆词、我的词组与常用语", .phrases),
      ("textformat.size", SettingsAppearance.ink, "布局和显示", "候选栏、划动文本与配色", .layoutDisplay),
      ("speaker.wave.2", SettingsAppearance.ink, "按键效果", "按键音与震动", .feedback),
      ("slider.horizontal.3", SettingsAppearance.ink, "定制工具栏", "工具显示、排序与左右摆放", .toolbarSettings),
      ("arrow.triangle.2.circlepath", SettingsAppearance.ink, "备份与同步", "备份、iCloud 与文件", .backupHub),
      ("info.circle", SettingsAppearance.ink, "关于栖字", "版本、许可证与开源库", .about),
    ]
  }

  // MARK: method

  init(frame: CGRect = .zero, settingsViewModel: SettingsViewModel, rimeViewModel: RimeViewModel) {
    self.settingsViewModel = settingsViewModel
    self.rimeViewModel = rimeViewModel
    super.init(frame: frame)
    setupView()
  }

  func setupView() {
    backgroundColor = SettingsAppearance.pageBackgroundColor
    addSubview(scrollView)
    scrollView.addSubview(contentStackView)
    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

      contentStackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
      contentStackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
      contentStackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
      contentStackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
      contentStackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
    ])

    contentStackView.addArrangedSubview(makeBrandHeader())
    contentStackView.addArrangedSubview(makeHeroPreviewCard())
    contentStackView.addArrangedSubview(makeDeployQuickAction())
    buildCardGrid()
  }

  /// 栖字品牌头: 标记 + 名字 + 一句话定位。
  private func makeBrandHeader() -> UIView {
    let mark = UIImageView(image: QiziMark.image(size: 36))
    mark.tintColor = SettingsAppearance.ink
    mark.contentMode = .scaleAspectFit
    mark.translatesAutoresizingMaskIntoConstraints = false
    mark.widthAnchor.constraint(equalToConstant: 36).isActive = true
    mark.heightAnchor.constraint(equalToConstant: 36).isActive = true
    let title = UILabel()
    title.text = "栖字"
    title.font = SettingsAppearance.scaledFont(ofSize: 28, weight: .medium, textStyle: .title1)
    title.adjustsFontForContentSizeCategory = true
    title.textColor = SettingsAppearance.ink
    let subtitle = UILabel()
    subtitle.text = "字有栖处 · 本地打字，局域网同步"
    subtitle.font = SettingsAppearance.sectionFont
    subtitle.adjustsFontForContentSizeCategory = true
    subtitle.numberOfLines = 0
    subtitle.textColor = SettingsAppearance.ink3
    let textStack = UIStackView(arrangedSubviews: [title, subtitle])
    textStack.axis = .vertical
    textStack.spacing = 2
    let row = UIStackView(arrangedSubviews: [mark, textStack])
    row.axis = .horizontal
    row.spacing = 12
    row.alignment = .center
    return row
  }

  /// 固定快捷操作: 重新部署 (原收藏机制已删, 只留这一个)。
  private func makeDeployQuickAction() -> UIView {
    let button = SettingsHomeActionButton()
    button.configure(
      icon: UIImage(systemName: "arrow.clockwise"),
      title: "重新部署",
      subtitle: "让词库、方案与我的词组改动生效")
    button.onTap = { [unowned self] in
      Task { await rimeViewModel.rimeDeploy() }
    }
    // 最小高而非固定高: 大字号下不裁切 (typography.md › Supporting Dynamic Type)。
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
    return button
  }

  // MARK: - hero 键盘预览

  /// 键盘预览 hero 卡: 静态九宫格 mock, 全部用 QiziTheme token,
  /// 深浅模式自动跟随。点按进打字与拼音。
  private func makeHeroPreviewCard() -> UIView {
    let card = UIControl()
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
    card.clipsToBounds = true
    card.accessibilityLabel = "栖字键盘预览, 点按进入打字与拼音"
    card.accessibilityTraits = .button
    card.addTarget(self, action: #selector(heroTapped), for: .touchUpInside)

    // 内层键盘画布
    let keyboard = UIView()
    keyboard.backgroundColor = SettingsAppearance.pageBackgroundColor
    keyboard.layer.cornerRadius = 20
    keyboard.clipsToBounds = true
    keyboard.isUserInteractionEnabled = false
    keyboard.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(keyboard)
    NSLayoutConstraint.activate([
      keyboard.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
      keyboard.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
      keyboard.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      keyboard.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
    ])

    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    keyboard.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: keyboard.topAnchor, constant: 12),
      stack.bottomAnchor.constraint(equalTo: keyboard.bottomAnchor, constant: -12),
      stack.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor, constant: -12),
    ])

    stack.addArrangedSubview(makeCandidateRow())
    stack.addArrangedSubview(makeNineGridRows())
    stack.addArrangedSubview(makeBottomRow())
    return card
  }

  @objc private func heroTapped() {
    settingsViewModel.navigate(to: .keyboardSettings)
  }

  /// 候选行: 首位白色胶囊「生效吧」+ 次选纯文字 (与键盘候选栏一致, 无序号)。
  private func makeCandidateRow() -> UIView {
    let capsule = UILabel()
    capsule.text = "  生效吧  "
    capsule.font = .systemFont(ofSize: 17, weight: .medium)
    capsule.textColor = SettingsAppearance.ink
    capsule.backgroundColor = SettingsAppearance.cardBackgroundColor
    capsule.layer.cornerRadius = 18
    capsule.clipsToBounds = true
    capsule.textAlignment = .center
    capsule.heightAnchor.constraint(equalToConstant: 36).isActive = true

    func candidate(_ text: String) -> UILabel {
      let label = UILabel()
      label.text = text
      label.font = .systemFont(ofSize: 17)
      label.textColor = SettingsAppearance.ink2
      return label
    }

    let chevron = UIImageView(image: UIImage(systemName: "chevron.down"))
    chevron.tintColor = SettingsAppearance.ink3
    chevron.contentMode = .scaleAspectFit
    chevron.widthAnchor.constraint(equalToConstant: 16).isActive = true

    let spacer = UIView()
    let row = UIStackView(arrangedSubviews: [capsule, candidate("生效"), candidate("升效"), spacer, chevron])
    row.axis = .horizontal
    row.spacing = 14
    row.alignment = .center
    return row
  }

  /// 九宫格三行: 左标点列 (单列白底) + 主区四列。
  private func makeNineGridRows() -> UIView {
    // 左标点列
    let symbolColumn = UIStackView()
    symbolColumn.axis = .vertical
    symbolColumn.distribution = .fillEqually
    symbolColumn.backgroundColor = SettingsAppearance.cardBackgroundColor
    symbolColumn.layer.cornerRadius = 14
    symbolColumn.clipsToBounds = true
    for symbol in ["，", "。", "？", "！"] {
      let label = UILabel()
      label.text = symbol
      label.font = .systemFont(ofSize: 15)
      label.textColor = SettingsAppearance.ink2
      label.textAlignment = .center
      symbolColumn.addArrangedSubview(label)
    }
    symbolColumn.widthAnchor.constraint(equalToConstant: 46).isActive = true

    let mainRows = UIStackView()
    mainRows.axis = .vertical
    mainRows.spacing = 6
    mainRows.distribution = .fillEqually
    let rows: [[(String, Bool)]] = [
      [("@#", false), ("ABC", true), ("DEF", true), ("⌫", false)],
      [("GHI", true), ("JKL", true), ("MNO", true), ("重输", false)],
      [("PQRS", true), ("TUV", true), ("WXYZ", true), ("☺", false)],
    ]
    for row in rows {
      let rowStack = UIStackView()
      rowStack.axis = .horizontal
      rowStack.spacing = 6
      rowStack.distribution = .fillEqually
      for (text, isLetter) in row {
        rowStack.addArrangedSubview(makePreviewKey(text: text, isLetter: isLetter))
      }
      mainRows.addArrangedSubview(rowStack)
    }

    let container = UIStackView(arrangedSubviews: [symbolColumn, mainRows])
    container.axis = .horizontal
    container.spacing = 6
    container.heightAnchor.constraint(equalToConstant: 150).isActive = true
    return container
  }

  /// 底行: 符号 / 123 / 空格 / 中英 / 发送 (黑底)。
  private func makeBottomRow() -> UIView {
    let row = UIStackView()
    row.axis = .horizontal
    row.spacing = 6

    let symbol = makePreviewKey(text: "符号", isLetter: false)
    symbol.widthAnchor.constraint(equalToConstant: 46).isActive = true
    let number = makePreviewKey(text: "123", isLetter: false)
    number.widthAnchor.constraint(equalToConstant: 52).isActive = true
    let space = makePreviewKey(text: "空格", isLetter: false)
    let language = makePreviewKey(text: "中/英", isLetter: false)
    language.widthAnchor.constraint(equalToConstant: 52).isActive = true
    let send = makePreviewKey(text: "发送", isLetter: false, isSend: true)
    send.widthAnchor.constraint(equalToConstant: 62).isActive = true

    for key in [symbol, number, space, language, send] {
      row.addArrangedSubview(key)
    }
    row.heightAnchor.constraint(equalToConstant: 46).isActive = true
    return row
  }

  private func makePreviewKey(text: String, isLetter: Bool, isSend: Bool = false) -> UIView {
    let label = UILabel()
    label.text = text
    label.textAlignment = .center
    label.layer.cornerRadius = 14
    label.clipsToBounds = true
    if isSend {
      label.font = .systemFont(ofSize: 16, weight: .medium)
      label.backgroundColor = SettingsAppearance.ink
      label.textColor = UIColor { trait in
        QiziTheme.sendKeyText(dark: trait.userInterfaceStyle == .dark)
      }
    } else if isLetter {
      label.font = .systemFont(ofSize: 17, weight: .medium)
      label.backgroundColor = SettingsAppearance.cardBackgroundColor
      label.textColor = SettingsAppearance.ink
    } else {
      label.font = .systemFont(ofSize: 15)
      label.backgroundColor = SettingsAppearance.cardBackgroundColor
      label.textColor = SettingsAppearance.ink2
    }
    return label
  }

  // MARK: - 卡片宫格

  private func buildCardGrid() {
    var rowCards: [(icon: String, tint: UIColor, title: String, subtitle: String, destination: SettingsSubView)] = []
    for card in cards {
      rowCards.append(card)
      if rowCards.count == 2 {
        contentStackView.addArrangedSubview(makeCardRow(with: rowCards))
        rowCards = []
      }
    }
    if !rowCards.isEmpty {
      contentStackView.addArrangedSubview(makeCardRow(with: rowCards))
    }
  }

  private func makeCardRow(with cards: [(icon: String, tint: UIColor, title: String, subtitle: String, destination: SettingsSubView)]) -> UIStackView {
    let row = UIStackView()
    row.axis = .horizontal
    row.distribution = .fillEqually
    row.spacing = 16
    for card in cards {
      row.addArrangedSubview(makeCardButton(card))
    }
    while row.arrangedSubviews.count < 2 {
      row.addArrangedSubview(UIView())
    }
    return row
  }

  private func makeCardButton(_ card: (icon: String, tint: UIColor, title: String, subtitle: String, destination: SettingsSubView)) -> UIControl {
    let button = SettingsHomeCardButton()
    let icon = UIImage(
      systemName: card.icon,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .regular))
    button.configure(icon: icon, tint: card.tint, title: card.title, subtitle: card.subtitle)
    button.onTap = { [unowned self] in
      settingsViewModel.navigate(to: card.destination)
    }
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 136).isActive = true
    return button
  }
}

/// 首页大卡: 线条图标在上, 标题 + 副标题在下, 大圆角白卡。
private class SettingsHomeCardButton: UIControl {
  var onTap: (() -> Void)?

  private let iconImageView: UIImageView = {
    let imageView = UIImageView()
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.contentMode = .scaleAspectFit
    return imageView
  }()

  private let titleLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = SettingsAppearance.scaledFont(ofSize: 17, weight: .medium, textStyle: .headline)
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 0
    label.textColor = SettingsAppearance.ink
    return label
  }()

  private let subtitleLabel: UILabel = {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = SettingsAppearance.sectionFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink3
    label.numberOfLines = 0
    return label
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    layer.cornerRadius = 24
    clipsToBounds = true
    backgroundColor = SettingsAppearance.cardBackgroundColor
    let stack = UIStackView(arrangedSubviews: [iconImageView, titleLabel, subtitleLabel])
    stack.axis = .vertical
    stack.spacing = 6
    stack.alignment = .leading
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -18),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
      iconImageView.heightAnchor.constraint(equalToConstant: 32),
      iconImageView.widthAnchor.constraint(equalToConstant: 32),
    ])
    addTarget(self, action: #selector(tapped), for: .touchUpInside)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(icon: UIImage?, tint: UIColor, title: String, subtitle: String) {
    iconImageView.image = icon?.withRenderingMode(.alwaysTemplate)
    iconImageView.tintColor = tint
    titleLabel.text = title
    subtitleLabel.text = subtitle
    // 整卡是一个按钮: VoiceOver 一次报标题+副标题 (accessibility.md › Vision)。
    accessibilityLabel = "\(title)，\(subtitle)"
    accessibilityTraits = .button
  }

  @objc private func tapped() {
    onTap?()
  }

  override var isHighlighted: Bool {
    didSet {
      backgroundColor = isHighlighted
        ? SettingsAppearance.pressedBackgroundColor
        : SettingsAppearance.cardBackgroundColor
    }
  }
}

/// 首页快捷操作行: 图标 + 标题/副标题的整行白卡按钮。
private class SettingsHomeActionButton: UIControl {
  var onTap: (() -> Void)?

  private let iconImageView: UIImageView = {
    let imageView = UIImageView()
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.contentMode = .scaleAspectFit
    imageView.tintColor = SettingsAppearance.ink
    return imageView
  }()

  private let titleLabel: UILabel = {
    let label = UILabel()
    label.font = SettingsAppearance.scaledFont(ofSize: 17, weight: .medium, textStyle: .headline)
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 0
    label.textColor = SettingsAppearance.ink
    return label
  }()

  private let subtitleLabel: UILabel = {
    let label = UILabel()
    label.font = SettingsAppearance.sectionFont
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 0
    label.textColor = SettingsAppearance.ink3
    return label
  }()

  override init(frame: CGRect) {
    super.init(frame: frame)
    layer.cornerRadius = 20
    clipsToBounds = true
    backgroundColor = SettingsAppearance.cardBackgroundColor

    let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    textStack.axis = .vertical
    textStack.spacing = 2
    let row = UIStackView(arrangedSubviews: [iconImageView, textStack])
    row.axis = .horizontal
    row.spacing = 14
    row.alignment = .center
    row.isUserInteractionEnabled = false
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
      row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
      iconImageView.widthAnchor.constraint(equalToConstant: 24),
      iconImageView.heightAnchor.constraint(equalToConstant: 24),
    ])
    addTarget(self, action: #selector(tapped), for: .touchUpInside)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(icon: UIImage?, title: String, subtitle: String) {
    iconImageView.image = icon?.withRenderingMode(.alwaysTemplate)
    titleLabel.text = title
    subtitleLabel.text = subtitle
    accessibilityLabel = "\(title)，\(subtitle)"
    accessibilityTraits = .button
  }

  @objc private func tapped() {
    onTap?()
  }

  override var isHighlighted: Bool {
    didSet {
      backgroundColor = isHighlighted
        ? SettingsAppearance.pressedBackgroundColor
        : SettingsAppearance.cardBackgroundColor
    }
  }
}
