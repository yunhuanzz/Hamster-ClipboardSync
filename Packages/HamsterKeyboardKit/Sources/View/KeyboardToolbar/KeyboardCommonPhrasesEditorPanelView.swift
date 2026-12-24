//
//  KeyboardCommonPhrasesEditorPanelView.swift
//
//  键盘内常用语管理面板: 不离开键盘即可管理常用语。
//  底是液态玻璃片浮在键盘画布上 (build190: 不要白底, 与
//  剪贴板/常用语面板同一材质); 每条一张半透明气泡卡,
//  正在编辑的那条主题浅调高亮。列表点一条载入编辑, 左滑
//  删除; 顶部胶囊输入框 + 粘贴/添加药丸。
//  读写 App Group 共享 UserDefaults 的 commonPhrases,
//  与主 App 设置页共用同一份数据, 改完立刻同步。
//
//  注意: 键盘扩展里无法把键盘按键的输入直接路由到面板内的输入框
//  (按键输入只会写到宿主 App 的输入框, 改路由要动核心输入链路且无法验证,
//  有把正常打字写错地方的风险), 所以面板内输入框的文字靠"粘贴"填入
//  (点粘贴按钮或长按输入框选粘贴); 要直接打字请点底部"在 App 中编辑"。
//  由 KeyboardToolbarView 以覆盖层方式展示在键盘根视图上。
//

import HamsterKit
import HamsterUIKit
import UIKit

/// 键盘内常用语管理面板: 标题 + 关闭按钮 + 输入行 + 列表 + 去 App 编辑。
class KeyboardCommonPhrasesEditorPanelView: NibLessView {
  /// 关闭按钮回调
  var onClose: (() -> Void)?
  /// 点"在 App 中编辑"时的回调 (由调用方用现有 open-app 机制打开主 App)。
  var onOpenApp: (() -> Void)?

  /// 正在编辑的常用语下标 (nil 表示新增)。
  private var editingIndex: Int?

  /// 覆盖式面板底色: 调用方 (KeyboardToolbarView) 传入与键盘本体一致的不透明颜色;
  /// 默认用系统键盘标准底色 (浅色 #D5D6DD / 深色 #2C2C2C, 不透明)。
  /// 注意: 不能用 .clear——第 3 轮的透明修法是错的, 面板是全屏覆盖层,
  /// 透明底会让键盘按键从列表后面透出来。
  var panelBackgroundColor: UIColor = QiziIcons.canvas {
    didSet {
      backgroundColor = .clear  // 玻璃直接采样键盘, 不垫不透明底 (剪贴板 B)
      tableView.backgroundColor = .clear
    }
  }

  private lazy var titleLabel: UILabel = {
    let label = UILabel()
    label.text = "常用语管理"
    label.font = .systemFont(ofSize: 16, weight: .semibold)
    label.textColor = QiziIcons.ink
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  private lazy var closeButton: UIButton = {
    let button = Self.makePillButton(title: "关闭", isPrimary: false)
    button.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
    return button
  }()

  /// 胶囊输入框: 半透明泡底 + 发丝亮边, 不用系统 roundedRect 白框。
  private lazy var inputTextField: UITextField = {
    let textField = UITextField()
    textField.translatesAutoresizingMaskIntoConstraints = false
    textField.attributedPlaceholder = NSAttributedString(
      string: "输入常用语",
      attributes: [.foregroundColor: QiziIcons.ink3])
    textField.font = .systemFont(ofSize: 15)
    textField.textColor = QiziIcons.ink
    textField.tintColor = QiziIcons.selectedTintIcon
    textField.borderStyle = .none
    QiziGlass.styleBubbleCard(textField, cornerRadius: 19)
    // 左右内边距 (无边框样式下靠 leftView/rightView 垫)。
    textField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
    textField.leftViewMode = .always
    textField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
    textField.rightViewMode = .always
    textField.returnKeyType = .done
    textField.delegate = self
    textField.addTarget(self, action: #selector(inputTextChanged), for: .editingChanged)
    return textField
  }()

  /// 粘贴剪贴板内容到输入框 (用户主动点的, 是合规的剪贴板读取点)。
  private lazy var pasteButton: UIButton = {
    let button = Self.makePillButton(title: "粘贴", isPrimary: false)
    button.addTarget(self, action: #selector(pasteButtonTapped), for: .touchUpInside)
    return button
  }()

  /// 添加/保存: 墨泡主按钮 (禁用时退成灰泡, 状态一眼可分)。
  private lazy var actionButton: UIButton = {
    let button = Self.makePillButton(title: "添加", isPrimary: true)
    button.isEnabled = false
    button.addTarget(self, action: #selector(actionButtonTapped), for: .touchUpInside)
    return button
  }()

  /// 仅编辑时出现: 取消本次编辑, 清空输入框。
  private lazy var cancelButton: UIButton = {
    let button = Self.makePillButton(title: "取消", isPrimary: false)
    button.isHidden = true
    button.addTarget(self, action: #selector(cancelButtonTapped), for: .touchUpInside)
    return button
  }()

  /// 药丸按钮工厂: 次级 = 半透明气泡 + 墨字; 主级 = 墨底
  /// (主题色) + 反白字, 禁用自动退灰 (configurationUpdateHandler)。
  private static func makePillButton(title: String, isPrimary: Bool) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.title = title
    config.cornerStyle = .capsule
    config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 15, bottom: 7, trailing: 15)
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
      var attributes = attributes
      attributes.font = .systemFont(ofSize: 14, weight: .medium)
      return attributes
    }
    let button = UIButton(configuration: config)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.configurationUpdateHandler = { button in
      var config = button.configuration
      if isPrimary {
        config?.baseBackgroundColor = button.isEnabled
          ? QiziIcons.selectedTintIcon : QiziIcons.capsuleBackground
        config?.baseForegroundColor = button.isEnabled
          ? UIColor { QiziTheme.sendKeyText(dark: $0.userInterfaceStyle == .dark) }
          : QiziIcons.ink3
      } else {
        config?.baseBackgroundColor = button.isHighlighted
          ? QiziIcons.capsuleBackground : QiziIcons.cardBackground
        config?.baseForegroundColor = QiziIcons.ink
        config?.background.strokeColor = UIColor { trait in
          trait.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.14)
            : UIColor.white.withAlphaComponent(0.65)
        }
        config?.background.strokeWidth = 0.6
      }
      button.configuration = config
    }
    // 触发一次 handler 落初始色 (configuration 赋值本身不保证回调)。
    button.setNeedsUpdateConfiguration()
    return button
  }

  private lazy var hintLabel: UILabel = {
    let label = UILabel()
    label.text = "点「粘贴」从剪贴板填入; 要直接打字请去 App 中编辑。"
    label.font = .systemFont(ofSize: 12)
    label.textColor = QiziIcons.ink3
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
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
    tableView.contentInset = UIEdgeInsets(top: 2, left: 0, bottom: 12, right: 0)
    // 不透明: 面板本身已是不透明底色, 列表用同一颜色, 按键透不出来;
    // 深色模式下是深灰, 不是纯黑, 不会出现黑斑。
    tableView.backgroundColor = .clear
    tableView.register(KeyboardPhraseBubbleCell.self, forCellReuseIdentifier: "CommonPhraseCell")
    return tableView
  }()

  private lazy var emptyLabel: UILabel = {
    let label = UILabel()
    label.text = "暂无常用语"
    label.font = .systemFont(ofSize: 15, weight: .medium)
    label.textColor = QiziIcons.ink2
    label.textAlignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }()

  /// 底部: 去主 App 编辑 (可直接打字), 整行气泡按钮。
  private lazy var openAppButton: UIButton = {
    var config = UIButton.Configuration.filled()
    config.title = "在 App 中编辑 (可打字)"
    config.image = QiziIcons.image(QiziIcons.pencil, size: 15)
    config.imagePadding = 7
    config.cornerStyle = .capsule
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
    button.addTarget(self, action: #selector(openAppButtonTapped), for: .touchUpInside)
    return button
  }()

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
    addSubview(inputTextField)
    addSubview(pasteButton)
    addSubview(actionButton)
    addSubview(cancelButton)
    addSubview(hintLabel)
    addSubview(tableView)
    addSubview(emptyLabel)
    addSubview(openAppButton)
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      titleLabel.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 14),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),

      closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
      closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

      inputTextField.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
      inputTextField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      inputTextField.heightAnchor.constraint(equalToConstant: 38),

      pasteButton.centerYAnchor.constraint(equalTo: inputTextField.centerYAnchor),
      pasteButton.leadingAnchor.constraint(equalTo: inputTextField.trailingAnchor, constant: 8),

      actionButton.centerYAnchor.constraint(equalTo: inputTextField.centerYAnchor),
      actionButton.leadingAnchor.constraint(equalTo: pasteButton.trailingAnchor, constant: 8),

      cancelButton.centerYAnchor.constraint(equalTo: inputTextField.centerYAnchor),
      cancelButton.leadingAnchor.constraint(equalTo: actionButton.trailingAnchor, constant: 8),
      cancelButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

      hintLabel.topAnchor.constraint(equalTo: inputTextField.bottomAnchor, constant: 6),
      hintLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

      tableView.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 8),
      tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
      tableView.bottomAnchor.constraint(equalTo: openAppButton.topAnchor, constant: -8),

      emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),

      openAppButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      openAppButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      openAppButton.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
      openAppButton.heightAnchor.constraint(equalToConstant: 46),
    ])
  }

  override func setupAppearance() {
    // 不透明: 面板是盖在键盘根视图上的全屏覆盖层, 必须用与键盘本体一致的
    // 不透明底色, 否则按键会从列表后面透出来 (第 3 轮改成 .clear 是错的)。
    // 深色模式下底色是深灰 (#2C2C2C), 不是纯黑, 所以不会再出现黑斑。
    backgroundColor = .clear  // 玻璃直接采样键盘, 不垫不透明底 (剪贴板 B)
  }

  /// 刷新列表内容 (从共享 UserDefaults 读)。
  func reload() {
    let phrases = UserDefaults.hamster.commonPhrases
    emptyLabel.isHidden = !phrases.isEmpty
    tableView.reloadData()
  }

  /// 进入编辑态: 把第 index 条载入输入框 (按钮变"保存", 出现取消)。
  /// 列表点一条与剪贴板面板 ⋮→编辑共用; 下标越界时什么都不做。
  func beginEditingPhrase(at index: Int) {
    let phrases = UserDefaults.hamster.commonPhrases
    guard phrases.indices.contains(index) else { return }
    enterEditingMode(at: index, text: phrases[index])
  }

  /// 把一条载入输入框进入编辑态 (按钮变"保存", 出现取消)。
  private func enterEditingMode(at index: Int, text: String) {
    editingIndex = index
    inputTextField.text = text
    actionButton.configuration?.title = "保存"
    actionButton.isEnabled = true
    cancelButton.isHidden = false
    tableView.reloadData()
    inputTextField.becomeFirstResponder()
  }

  /// 退出编辑态 (清空输入框、按钮恢复"添加"、隐藏取消)。
  private func exitEditingMode() {
    editingIndex = nil
    inputTextField.text = ""
    actionButton.configuration?.title = "添加"
    actionButton.isEnabled = false
    cancelButton.isHidden = true
    tableView.reloadData()
    inputTextField.resignFirstResponder()
  }

  @objc private func closeTapped() {
    inputTextField.resignFirstResponder()
    onClose?()
  }

  @objc private func openAppButtonTapped() {
    inputTextField.resignFirstResponder()
    onOpenApp?()
  }

  @objc private func inputTextChanged() {
    let text = inputTextField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    actionButton.isEnabled = !text.isEmpty
  }

  @objc private func pasteButtonTapped() {
    // 第 17 轮第 7 项: 经统一门读剪贴板——内容没变时用持久化缓存,
    // 不读 UIPasteboard、不弹"粘贴自xxx"横幅; 只有内容真的变了才读一次。
    if let text = ClipboardSyncService.cachedPasteboardText(),
       !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      inputTextField.text = text
      inputTextChanged()
    }
  }

  /// 添加 (新增) 或保存 (编辑): 写入共享 UserDefaults 并刷新列表。
  @objc private func actionButtonTapped() {
    let text = inputTextField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !text.isEmpty else { return }
    var phrases = UserDefaults.hamster.commonPhrases
    if let index = editingIndex, phrases.indices.contains(index) {
      phrases[index] = text
    } else {
      phrases.append(text)
    }
    UserDefaults.hamster.commonPhrases = phrases
    exitEditingMode()
    reload()
  }

  @objc private func cancelButtonTapped() {
    exitEditingMode()
  }

  private func deletePhrase(at index: Int) {
    var phrases = UserDefaults.hamster.commonPhrases
    guard phrases.indices.contains(index) else { return }
    phrases.remove(at: index)
    UserDefaults.hamster.commonPhrases = phrases
    // 正在编辑的正是被删的这一条时, 退出编辑态
    if editingIndex == index {
      exitEditingMode()
    } else if let editing = editingIndex, editing > index {
      editingIndex = editing - 1
    }
    reload()
  }
}

extension KeyboardCommonPhrasesEditorPanelView: UITextFieldDelegate {
  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    actionButtonTapped()
    return false
  }
}

extension KeyboardCommonPhrasesEditorPanelView: UITableViewDataSource {
  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    UserDefaults.hamster.commonPhrases.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "CommonPhraseCell", for: indexPath)
    guard let bubbleCell = cell as? KeyboardPhraseBubbleCell else { return cell }
    bubbleCell.configure(
      text: UserDefaults.hamster.commonPhrases[indexPath.row],
      isEditing: editingIndex == indexPath.row)
    return bubbleCell
  }
}

extension KeyboardCommonPhrasesEditorPanelView: UITableViewDelegate {
  /// 点一条: 载入输入框进入编辑态 (按钮变"保存", 出现取消)。
  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    let phrases = UserDefaults.hamster.commonPhrases
    guard phrases.indices.contains(indexPath.row) else { return }
    enterEditingMode(at: indexPath.row, text: phrases[indexPath.row])
  }

  /// 左滑删除。
  func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
    let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, completion in
      self?.deletePhrase(at: indexPath.row)
      completion(true)
    }
    return UISwipeActionsConfiguration(actions: [delete])
  }
}


/// 常用语气泡行: 半透明泡卡 + 左上常用语图标圆泡 + 正文 +
/// 右侧铅笔 (点行载入编辑的 affordance); 正在编辑的那条
/// 泡底换主题浅调 + 主题色描边, 与输入框的编辑态对应。
private final class KeyboardPhraseBubbleCell: UITableViewCell {
  private let cardView: UIView = {
    let view = UIView()
    QiziGlass.styleBubbleCard(view, cornerRadius: 20)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  private let iconBubble: UIView = {
    let bubble = UIView()
    bubble.backgroundColor = QiziIcons.capsuleBackground
    bubble.layer.cornerRadius = 17
    bubble.layer.cornerCurve = .continuous
    bubble.translatesAutoresizingMaskIntoConstraints = false
    return bubble
  }()

  private let iconView: UIImageView = {
    let imageView = UIImageView(image: QiziIcons.image(QiziIcons.phrasesLine, size: 19))
    imageView.tintColor = QiziIcons.ink2
    imageView.contentMode = .scaleAspectFit
    imageView.translatesAutoresizingMaskIntoConstraints = false
    return imageView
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

  private let pencilView: UIImageView = {
    let imageView = UIImageView(image: QiziIcons.image(QiziIcons.pencil, size: 15))
    imageView.tintColor = QiziIcons.ink3
    imageView.contentMode = .scaleAspectFit
    imageView.translatesAutoresizingMaskIntoConstraints = false
    return imageView
  }()

  private var isEditingRow = false

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    backgroundColor = .clear
    selectionStyle = .none
    contentView.addSubview(cardView)
    cardView.addSubview(iconBubble)
    iconBubble.addSubview(iconView)
    cardView.addSubview(contentLabel)
    cardView.addSubview(pencilView)
    NSLayoutConstraint.activate([
      cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
      cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
      cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
      cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),

      iconBubble.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 14),
      iconBubble.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
      iconBubble.widthAnchor.constraint(equalToConstant: 34),
      iconBubble.heightAnchor.constraint(equalToConstant: 34),
      iconBubble.bottomAnchor.constraint(lessThanOrEqualTo: cardView.bottomAnchor, constant: -14),
      iconView.centerXAnchor.constraint(equalTo: iconBubble.centerXAnchor),
      iconView.centerYAnchor.constraint(equalTo: iconBubble.centerYAnchor),

      contentLabel.topAnchor.constraint(equalTo: iconBubble.topAnchor, constant: 6),
      contentLabel.leadingAnchor.constraint(equalTo: iconBubble.trailingAnchor, constant: 12),
      contentLabel.trailingAnchor.constraint(lessThanOrEqualTo: pencilView.leadingAnchor, constant: -10),
      contentLabel.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -14),

      pencilView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
      pencilView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -16),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func configure(text: String, isEditing: Bool) {
    contentLabel.text = text
    isEditingRow = isEditing
    applyCardStyle()
  }

  private func applyCardStyle() {
    QiziGlass.styleBubbleCard(cardView, cornerRadius: 20)
    if isEditingRow {
      cardView.backgroundColor = QiziIcons.selectedTintBackground
      cardView.layer.borderColor = QiziIcons.selectedTintIcon
        .resolvedColor(with: traitCollection).withAlphaComponent(0.45).cgColor
      cardView.layer.borderWidth = 1
      iconView.tintColor = QiziIcons.selectedTintIcon
      pencilView.tintColor = QiziIcons.selectedTintIcon
    } else {
      iconView.tintColor = QiziIcons.ink2
      pencilView.tintColor = QiziIcons.ink3
    }
  }

  override func setHighlighted(_ highlighted: Bool, animated: Bool) {
    super.setHighlighted(highlighted, animated: animated)
    let apply = {
      self.cardView.transform = highlighted && !UIAccessibility.isReduceMotionEnabled
        ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
      if highlighted, !self.isEditingRow {
        self.cardView.backgroundColor = QiziIcons.capsuleBackground
      } else {
        self.applyCardStyle()
      }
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
    applyCardStyle()
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    contentLabel.text = nil
    isEditingRow = false
    cardView.transform = .identity
    applyCardStyle()
  }
}
