//
//  SettingsRootView.swift
//
//  栖字设置首页: 品牌头 + 键盘预览 hero 卡 + 两列大卡宫格
//  (7 卡, 每张都进真实页面; 无部署快捷操作, 内部自动生效)。
//  美术与键盘同一套 QiziTheme: 冷灰画布、白卡; 卡片图标用
//  B 版圆润填充自绘集 (与工具栏同一套, 关于卡无对应枚保持
//  SF info.circle)。未建成的功能 (辅助/单机) 不占卡,
//  原"更多"页的入口已拆进各卡 (见 SettingsViewModel 枢纽页)。
//

import HamsterKeyboardKit
import HamsterUIKit
import UIKit

public class SettingsRootView: NibLessView {
  // MARK: properties

  let settingsViewModel: SettingsViewModel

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

  /// 7 张卡: (图标 id, 图标色, 标题, 副标题, 目标页)。
  /// 图标 id 先查 QiziIconSet (B 版填充), 查不到回退 SF Symbol。
  private var cards: [(icon: String, tint: UIColor, title: String, subtitle: String, destination: SettingsSubView)] {
    [
      ("keyboard", SettingsAppearance.ink, "打字与拼音", "布局、词库、模糊拼音与符号", .keyboardSettings),
      ("mic", SettingsAppearance.ink, "语音输入", "长按空格，Apple 离线与豆包", .voiceInput),
      ("clipboard", SettingsAppearance.ink, "剪贴板与跨设备", "局域网同步到电脑，不上云", .clipboardSync),
      ("phrases", SettingsAppearance.ink, "词库与常用语", "记忆词、我的词组与常用语", .phrases),
      ("customize", SettingsAppearance.ink, "偏好设置", "高度、候选字号、配色与工具栏", .preferences),
      ("syncNow", SettingsAppearance.ink, "备份与同步", "软件备份与 iCloud", .backupHub),
      ("info.circle", SettingsAppearance.ink, "关于栖字", "版本、许可证与开源库", .about),
    ]
  }

  // MARK: method

  init(frame: CGRect = .zero, settingsViewModel: SettingsViewModel) {
    self.settingsViewModel = settingsViewModel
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

      contentStackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 14),
      contentStackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -20),
      contentStackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
      contentStackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
      contentStackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32),
    ])

    contentStackView.addArrangedSubview(makeBrandHeader())
    contentStackView.addArrangedSubview(makeHeroPreviewCard())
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

    stack.addArrangedSubview(makeToolbarRow())
    stack.addArrangedSubview(makeCandidateRow())
    stack.addArrangedSubview(makeNineGridRows())
    stack.addArrangedSubview(makeBottomRow())
    return card
  }

  @objc private func heroTapped() {
    settingsViewModel.navigate(to: .keyboardSettings)
  }

  /// 工具栏行: 左栖字标记圆钮, 右剪贴板/常用语/收起圆钮,
  /// 35pt 白圆 + B 版填充图标, 与键盘现行工具栏一致
  /// (build-105「小而美」圆钮)。中间留空, 不堆假工具。
  private func makeToolbarRow() -> UIView {
    func circleButton(icon: UIImage?) -> UIView {
      let circle = UIView()
      circle.backgroundColor = SettingsAppearance.cardBackgroundColor
      circle.layer.cornerRadius = 17.5
      circle.clipsToBounds = true
      circle.translatesAutoresizingMaskIntoConstraints = false
      circle.widthAnchor.constraint(equalToConstant: 35).isActive = true
      circle.heightAnchor.constraint(equalToConstant: 35).isActive = true
      let imageView = UIImageView(image: icon?.withRenderingMode(.alwaysTemplate))
      imageView.tintColor = SettingsAppearance.ink
      imageView.contentMode = .scaleAspectFit
      imageView.translatesAutoresizingMaskIntoConstraints = false
      circle.addSubview(imageView)
      NSLayoutConstraint.activate([
        imageView.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
        imageView.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
        imageView.widthAnchor.constraint(
          equalToConstant: QiziIcons.toolbarIconSize),
        imageView.heightAnchor.constraint(
          equalToConstant: QiziIcons.toolbarIconSize),
      ])
      return circle
    }
    let spacer = UIView()
    let row = UIStackView(arrangedSubviews: [
      circleButton(icon: QiziMark.image(size: QiziIcons.toolbarIconSize, bold: true)),
      spacer,
      circleButton(icon: QiziIcons.symbolImage(QiziIcons.clipboard, size: 20)),
      circleButton(icon: QiziIcons.symbolImage(QiziIcons.phrases, size: 20)),
      circleButton(icon: QiziIcons.symbolImage(QiziIcons.dismissKeyboard, size: 20)),
    ])
    row.axis = .horizontal
    row.spacing = 8
    row.alignment = .center
    return row
  }

  /// 候选行: 首位键帽色真胶囊「生效吧」+ 次选纯文字
  /// (与键盘候选栏一致, 无序号无背景条)。
  private func makeCandidateRow() -> UIView {
    let capsule = UILabel()
    capsule.text = "  生效吧  "
    capsule.font = .systemFont(ofSize: 17, weight: .medium)
    capsule.textColor = SettingsAppearance.ink
    capsule.backgroundColor = SettingsAppearance.cardBackgroundColor
    capsule.layer.cornerRadius = 18
    capsule.layer.cornerCurve = .continuous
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

  /// 九宫格三行: 左符号列 (4 符号 + 发丝线, 与右列同宽) +
  /// 主区四列。键帽大圆角无阴影, 字重走 QiziTheme 键面 token。
  private func makeNineGridRows() -> UIView {
    // 左符号列: 单列白底, 符号间发丝线 (与键盘现行左列一致)。
    let symbolColumn = UIStackView()
    symbolColumn.axis = .vertical
    symbolColumn.distribution = .fillEqually
    symbolColumn.backgroundColor = SettingsAppearance.cardBackgroundColor
    symbolColumn.layer.cornerRadius = 14
    symbolColumn.layer.cornerCurve = .continuous
    symbolColumn.clipsToBounds = true
    for (index, symbol) in ["，", "。", "？", "！"].enumerated() {
      let label = UILabel()
      label.text = symbol
      label.font = .systemFont(ofSize: 15)
      label.textColor = SettingsAppearance.ink2
      label.textAlignment = .center
      if index > 0 {
        let hairline = UIView()
        hairline.backgroundColor = SettingsAppearance.hairline
        hairline.translatesAutoresizingMaskIntoConstraints = false
        label.addSubview(hairline)
        NSLayoutConstraint.activate([
          hairline.topAnchor.constraint(equalTo: label.topAnchor),
          hairline.leadingAnchor.constraint(equalTo: label.leadingAnchor, constant: 10),
          hairline.trailingAnchor.constraint(equalTo: label.trailingAnchor, constant: -10),
          hairline.heightAnchor.constraint(equalToConstant: 1),
        ])
      }
      symbolColumn.addArrangedSubview(label)
    }

    let mainRows = UIStackView()
    mainRows.axis = .vertical
    mainRows.spacing = 6
    mainRows.distribution = .fillEqually
    let rows: [[PreviewKey]] = [
      [.text("@#", isLetter: false), .text("ABC", isLetter: true),
       .text("DEF", isLetter: true), .icon("delete.left")],
      [.text("GHI", isLetter: true), .text("JKL", isLetter: true),
       .text("MNO", isLetter: true), .text("重输", isLetter: false)],
      [.text("PQRS", isLetter: true), .text("TUV", isLetter: true),
       .text("WXYZ", isLetter: true), .icon("emojiKey")],
    ]
    for row in rows {
      let rowStack = UIStackView()
      rowStack.axis = .horizontal
      rowStack.spacing = 6
      rowStack.distribution = .fillEqually
      for key in row {
        rowStack.addArrangedSubview(makePreviewKey(key))
      }
      mainRows.addArrangedSubview(rowStack)
    }

    let container = UIStackView(arrangedSubviews: [symbolColumn, mainRows])
    container.axis = .horizontal
    container.spacing = 6
    container.heightAnchor.constraint(equalToConstant: 132).isActive = true
    // 符号列与主区单列同宽 (主区 4 列 + 3 间隔)。
    // 两视图已同在 container 层级里, 这时激活才合法
    // (层级外激活跨视图约束会抛异常, 见偏好设置闪退)。
    symbolColumn.widthAnchor.constraint(
      equalTo: mainRows.widthAnchor, multiplier: 0.25, constant: -4.5).isActive = true
    return container
  }

  /// 底行: 符号 / 123 / 空格 / 中英 / 发送 (黑底),
  /// 符号键与左符号列同宽, 发送键与右列同宽。
  private func makeBottomRow() -> UIView {
    let row = UIStackView()
    row.axis = .horizontal
    row.spacing = 6

    let symbol = makePreviewKey(.text("符号", isLetter: false))
    let number = makePreviewKey(.text("123", isLetter: false))
    number.widthAnchor.constraint(equalToConstant: 52).isActive = true
    let space = makePreviewKey(.text("空格", isLetter: false))
    // 中英: 「中」墨色「英」退后, 与键盘现行底行一致 (无斜杠)。
    let language = makePreviewKey(.language)
    language.widthAnchor.constraint(equalToConstant: 52).isActive = true
    let send = makePreviewKey(.send)

    for key in [symbol, number, space, language, send] {
      row.addArrangedSubview(key)
    }
    // 符号/发送等宽, 且约为九宫格单列宽 (行宽五等分减间隔)。
    // 跨视图约束在入栈之后再激活, 层级外激活会抛异常闪退。
    symbol.widthAnchor.constraint(equalTo: send.widthAnchor).isActive = true
    send.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.2, constant: -5).isActive = true
    row.heightAnchor.constraint(equalToConstant: 42).isActive = true
    return row
  }

  private enum PreviewKey {
    case text(String, isLetter: Bool)
    case icon(String)
    case language
    case send
  }

  private func makePreviewKey(_ key: PreviewKey) -> UIView {
    let container = UIView()
    container.layer.cornerRadius = 14
    container.layer.cornerCurve = .continuous
    container.clipsToBounds = true

    let label = UILabel()
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(label)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
      label.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 2),
      container.trailingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 2),
    ])

    switch key {
    case .text(let text, let isLetter):
      label.text = text
      container.backgroundColor = SettingsAppearance.cardBackgroundColor
      if isLetter {
        label.font = .systemFont(ofSize: 16, weight: QiziTheme.keyLabelWeight)
        label.textColor = SettingsAppearance.ink
      } else {
        label.font = .systemFont(ofSize: 14)
        label.textColor = SettingsAppearance.ink2
      }
    case .icon(let name):
      // 退格与表情键都是线图标 (表情键线版圆脸, 与键盘一致),
      // 都不是文字/彩色 emoji。
      container.backgroundColor = SettingsAppearance.cardBackgroundColor
      let imageView = UIImageView(image: name == "emojiKey"
        ? QiziIcons.image("emojiKey", size: 24)
        : UIImage(
          systemName: name,
          withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)))
      imageView.tintColor = SettingsAppearance.ink2
      imageView.contentMode = .scaleAspectFit
      imageView.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(imageView)
      NSLayoutConstraint.activate([
        imageView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
        imageView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
      ])
      label.isHidden = true
    case .language:
      container.backgroundColor = SettingsAppearance.cardBackgroundColor
      let text = NSMutableAttributedString(
        string: "中", attributes: [
          .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
          .foregroundColor: SettingsAppearance.ink])
      text.append(NSAttributedString(
        string: "英", attributes: [
          .font: UIFont.systemFont(ofSize: 11),
          .foregroundColor: SettingsAppearance.ink3,
          .baselineOffset: 1.5]))
      label.attributedText = text
    case .send:
      label.text = "发送"
      label.font = .systemFont(ofSize: 15, weight: QiziTheme.emphasizedKeyLabelWeight)
      container.backgroundColor = SettingsAppearance.ink
      label.textColor = SettingsAppearance.onInkTextColor
    }
    return container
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
    row.spacing = 12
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
    let icon = QiziIcons.symbolImage(card.icon, size: 26) ?? UIImage(
      systemName: card.icon,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .regular))
    button.configure(icon: icon, tint: card.tint, title: card.title, subtitle: card.subtitle)
    button.onTap = { [unowned self] in
      settingsViewModel.navigate(to: card.destination)
    }
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 112).isActive = true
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
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -18),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      iconImageView.heightAnchor.constraint(equalToConstant: 28),
      iconImageView.widthAnchor.constraint(equalToConstant: 28),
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
