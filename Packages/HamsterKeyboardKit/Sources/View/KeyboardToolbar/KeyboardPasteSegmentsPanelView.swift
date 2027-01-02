//
//  KeyboardPasteSegmentsPanelView.swift
//
//  粘贴行 ⌄ 的展开视图 (仿微信输入法, build190 与剪贴板面板
//  同一语言: 液态玻璃底 + 气泡卡 + 链接/验证码药丸分开点):
//  微信里复制内容在候选栏时, ⌄ 不是隐藏键盘, 而是展开复制内容、智能分段,
//  让用户选其中一段粘贴。本面板把剪贴板内容按行、再按句读标点切成片段,
//  每段一行可点 (点某段只粘贴那段并关闭); 顶部一行"粘贴全部"。
//  由 KeyboardToolbarView 以覆盖层方式展示在键盘根视图上。
//

import HamsterKit
import HamsterUIKit
import UIKit

/// 剪贴板内容分段展开面板: 标题 + 关闭按钮 + "粘贴全部" + 分段列表。
class KeyboardPasteSegmentsPanelView: NibLessView {
  /// 点某一段时的回调 (只粘贴该段), 由调用方输入文本并关闭面板。
  var onSelectSegment: ((String) -> Void)?
  /// 点"粘贴全部"时的回调, 由调用方粘贴全部内容并关闭面板。
  var onSelectAll: (() -> Void)?
  /// 点提取条目 (链接 / 验证码) 时的回调 (只粘贴该部分), 由调用方输入文本并关闭面板。
  /// (第 17 轮第 6 项)
  var onSelectExtractedItem: ((String) -> Void)?
  /// 关闭按钮回调
  var onClose: (() -> Void)?

  /// 分段结果 (上限 20 段)。
  private var segments: [String] = []
  /// 提取出的链接 / 验证码 (上限各 5 条, 见 ClipboardContentExtractor)。
  private var extractedItems: [ClipboardContentExtractor.ExtractedItem] = []

  /// 覆盖式面板底色: 调用方 (KeyboardToolbarView) 传入与键盘本体一致的不透明颜色;
  /// 默认用系统键盘标准底色 (浅色 #D5D6DD / 深色 #2C2C2C, 不透明)。
  var panelBackgroundColor: UIColor = QiziIcons.canvas {
    didSet {
      backgroundColor = .clear  // 玻璃直接采样键盘, 不垫不透明底 (剪贴板 B)
      tableView.backgroundColor = .clear
    }
  }

  private lazy var titleLabel: UILabel = {
    let label = UILabel()
    label.text = "复制内容"
    label.font = .systemFont(ofSize: 16, weight: .semibold)
    label.textColor = QiziIcons.ink
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var closeButton: UIButton = {
    var config = UIButton.Configuration.filled()
    config.title = "关闭"
    config.cornerStyle = .capsule
    config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 15, bottom: 7, trailing: 15)
    config.baseBackgroundColor = QiziIcons.cardBackground
    config.baseForegroundColor = QiziIcons.ink
    config.background.strokeColor = UIColor { trait in
      trait.userInterfaceStyle == .dark
        ? UIColor.white.withAlphaComponent(0.14)
        : UIColor.white.withAlphaComponent(0.65)
    }
    config.background.strokeWidth = 0.6
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var attributes = attributes
      attributes.font = .systemFont(ofSize: 14, weight: .medium)
      return attributes
    }
    let button = UIButton(configuration: config)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
    return button
  }()

  /// 顶部"粘贴全部"气泡卡: 点按粘贴全部剪贴板内容。
  private lazy var pasteAllButton: UIButton = {
    var config = UIButton.Configuration.filled()
    config.title = "粘贴全部"
    config.image = QiziIcons.image(QiziIcons.clipboardLine, size: 18)
    config.imagePadding = 9
    config.cornerStyle = .capsule
    config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
    config.baseBackgroundColor = QiziIcons.selectedTintBackground
    config.baseForegroundColor = QiziIcons.ink
    config.imageColorTransformer = UIConfigurationColorTransformer { _ in
      QiziIcons.selectedTintIcon
    }
    config.background.strokeColor = UIColor { trait in
      QiziTheme.hairline(dark: trait.userInterfaceStyle == .dark)
    }
    config.background.strokeWidth = 0.6
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var attributes = attributes
      attributes.font = .systemFont(ofSize: 15, weight: .semibold)
      return attributes
    }
    let button = UIButton(configuration: config)
    button.contentHorizontalAlignment = .leading
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(pasteAllTapped), for: .touchUpInside)
    return button
  }()

  private lazy var tableView: UITableView = {
    let tableView = UITableView(frame: .zero, style: .plain)
    tableView.translatesAutoresizingMaskIntoConstraints = false
    tableView.dataSource = self
    tableView.delegate = self
    tableView.rowHeight = UITableView.automaticDimension
    tableView.estimatedRowHeight = 62
    tableView.separatorStyle = .none
    tableView.showsVerticalScrollIndicator = false
    tableView.contentInset = UIEdgeInsets(top: 2, left: 0, bottom: 14, right: 0)
    // 不透明: 面板本身已是不透明底色, 列表用同一颜色, 按键透不出来;
    // 深色模式下是深灰, 不是纯黑, 不会出现黑斑。
    tableView.backgroundColor = .clear
    tableView.register(KeyboardPasteSegmentBubbleCell.self, forCellReuseIdentifier: "PasteSegmentCell")
    return tableView
  }()

  private lazy var emptyLabel: UILabel = {
    let label = UILabel()
    label.text = "没有可分段的内容"
    label.font = .systemFont(ofSize: 15, weight: .medium)
    label.textColor = QiziIcons.ink2
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 提取条目药丸流 (链接 / 验证码各一颗、放不下换行, 永不
  /// 压缩——旧单行 stack 超宽会把后一颗挤到点不中, build190
  /// 恢复分开点); 无提取项时隐藏不占高。与剪贴板卡片共用。
  private lazy var extractedChipsView: QiziExtractedChipsView = {
    let view = QiziExtractedChipsView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.onTap = { [weak self] part in self?.onSelectExtractedItem?(part) }
    return view
  }()

  /// 表格与药丸流间距 (无药丸时收紧)。
  private var tableTopConstraint: NSLayoutConstraint?

  init() {
    super.init(frame: .zero)
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
  }

  override func constructViewHierarchy() {
    // 液态玻璃片浮在键盘画布上 (build190: 不要扁平白底)。
    QiziGlass.installGlassPanelBackground(in: self)
    addSubview(titleLabel)
    addSubview(closeButton)
    addSubview(pasteAllButton)
    addSubview(extractedChipsView)
    addSubview(tableView)
    addSubview(emptyLabel)
  }

  override func activateViewConstraints() {
    tableTopConstraint = tableView.topAnchor.constraint(
      equalTo: extractedChipsView.bottomAnchor, constant: 6)
    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 14),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),

      closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
      closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

      pasteAllButton.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
      pasteAllButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      pasteAllButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      pasteAllButton.heightAnchor.constraint(equalToConstant: 52),

      extractedChipsView.topAnchor.constraint(equalTo: pasteAllButton.bottomAnchor, constant: 12),
      extractedChipsView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      extractedChipsView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

      tableTopConstraint!,
      tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
      tableView.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -8),

      emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
    ])
  }

  override func setupAppearance() {
    // 不透明: 面板是盖在键盘根视图上的全屏覆盖层, 必须用与键盘本体一致的
    // 不透明底色, 否则按键会从列表后面透出来。
    backgroundColor = .clear  // 玻璃直接采样键盘, 不垫不透明底 (剪贴板 B)
  }

  /// 刷新分段列表: 把剪贴板内容切成片段 (上限 20 段)。
  func reload(with text: String) {
    segments = Self.segments(from: text)
    emptyLabel.isHidden = !segments.isEmpty
    tableView.reloadData()
    // 提取链接 / 验证码 (第 17 轮第 6 项): 有则在分段列表上方出一行药丸。
    extractedItems = ClipboardContentExtractor.extract(from: text)
    rebuildExtractedChips()
  }

  /// 按提取结果重建药丸流: 无提取项时隐藏不占高、表格上移;
  /// 有则流式换行, 每颗完整可点 (最多链接 5 + 验证码 5)。
  private func rebuildExtractedChips() {
    extractedChipsView.setItems(extractedItems)
    tableTopConstraint?.constant = extractedItems.isEmpty ? -6 : 12
  }

  /// 按行、再按句读标点把文本切成片段, 去空、上限 20 段。
  /// 句读标点: 。！？；，、.!?; (含换行, 换行先按行切)。
  /// 没有标点的内容 (如单个词、URL) 就是一段。
  static func segments(from text: String) -> [String] {
    var result: [String] = []
    let separators = CharacterSet(charactersIn: "。！？；，、.!?;")
    for line in text.components(separatedBy: .newlines) {
      var current = ""
      for ch in line {
        current.append(ch)
        if String(ch).rangeOfCharacter(from: separators) != nil {
          let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty { result.append(trimmed) }
          current = ""
          if result.count >= 20 { return result }
        }
      }
      let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { result.append(trimmed) }
      if result.count >= 20 { return Array(result.prefix(20)) }
    }
    return Array(result.prefix(20))
  }

  @objc private func closeTapped() {
    onClose?()
  }

  @objc private func pasteAllTapped() {
    onSelectAll?()
  }
}

extension KeyboardPasteSegmentsPanelView: UITableViewDataSource {
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    segments.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "PasteSegmentCell", for: indexPath)
    guard let bubbleCell = cell as? KeyboardPasteSegmentBubbleCell else { return cell }
    bubbleCell.configure(text: segments[indexPath.row])
    return bubbleCell
  }
}

extension KeyboardPasteSegmentsPanelView: UITableViewDelegate {
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    onSelectSegment?(segments[indexPath.row])
  }
}


/// 分段气泡行: 半透明泡卡 + 正文 (与剪贴板卡片同一材质,
/// 无图标泡——分段是同一段内容的切片, 不冒充独立条目)。
private final class KeyboardPasteSegmentBubbleCell: UITableViewCell {
  private let cardView: UIView = {
    let view = UIView()
    QiziGlass.styleBubbleCard(view, cornerRadius: 20)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  private let contentLabel: UILabel = {
    let label = UILabel()
    label.font = .systemFont(ofSize: 16)
    label.textColor = QiziIcons.ink
    label.numberOfLines = 2
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    backgroundColor = .clear
    selectionStyle = .none
    contentView.addSubview(cardView)
    cardView.addSubview(contentLabel)
    NSLayoutConstraint.activate([
      cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
      cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
      cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
      cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
      contentLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 14),
      contentLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 16),
      contentLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -16),
      contentLabel.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -14),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(text: String) {
    contentLabel.text = text
  }

  override func setHighlighted(_ highlighted: Bool, animated: Bool) {
    super.setHighlighted(highlighted, animated: animated)
    let apply = {
      self.cardView.backgroundColor = highlighted
        ? QiziIcons.capsuleBackground : QiziIcons.cardBackground
      self.cardView.transform = highlighted && !UIAccessibility.isReduceMotionEnabled
        ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
    }
    if animated {
      UIView.animate(withDuration: 0.12, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: apply)
    } else {
      apply()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    cardView.layer.shadowPath = UIBezierPath(
      roundedRect: cardView.bounds, cornerRadius: 20).cgPath
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    QiziGlass.styleBubbleCard(cardView, cornerRadius: 20)
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    contentLabel.text = nil
    cardView.transform = .identity
  }
}
