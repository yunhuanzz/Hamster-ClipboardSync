//
//  VoiceSettingsViewController.swift
//  Hamster
//
//  「语音输入」页 (首页卡片落地页): 长按空格听写的全部设置。
//  - 总开关 + 引擎选择 (Apple 离线 / 豆包), 隐私说明随引擎切换:
//    Apple 离线音频不出设备; 豆包音频发往火山引擎, 明示。
//  - 权限状态与授权入口 (麦克风/语音识别在主 App 申请,
//    键盘扩展用已授权限; 还需系统设置里开「允许完全访问」)。
//  - 豆包凭据: API Key 安全输入框 (Keychain 保存), 资源 ID 选择,
//    旧版控制台 App ID + Access Token, 测试连接。
//  - 长按触发时长档位滑杆 (很快~很慢, 标准 = 350ms 默认),
//    与「打字与拼音 > 长按空格键」共用同一组档位与同一配置
//    swipe.longPressDelay, 两处改的是同一个值。
//  美术与全设置页统一: 冷灰画布、白卡大圆角、墨色控件
//  (QiziToggle/QiziSegmentedControl/QiziSteppedSlider),
//  深色跟随系统。
//

import AVFoundation
import HamsterKeyboardKit
import HamsterKit
import HamsterUIKit
import Speech
import UIKit

public class VoiceSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel

  private let scrollView = UIScrollView()
  private let contentStack = UIStackView()

  private let enableToggle = QiziToggle()
  private let engineSegmented = QiziSegmentedControl(titles: ["Apple 离线", "豆包"])
  private let engineNoteLabel = UILabel()
  private let micStatusLabel = UILabel()
  private let speechStatusLabel = UILabel()
  private let apiKeyField = UITextField()
  private let appIDField = UITextField()
  private let accessTokenField = UITextField()
  private let resourceButton = UIButton(type: .system)
  private let credentialNoteLabel = UILabel()
  private let testResultLabel = UILabel()
  private let delaySlider = QiziSteppedSlider()
  private let delayValueLabel = UILabel()

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    super.init()
  }

  override public func viewDidLoad() {
    super.viewDidLoad()
    title = "语音输入"
    view.backgroundColor = SettingsAppearance.pageBackgroundColor
    setupLayout()
    loadValues()
  }

  override public func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    refreshPermissionStatus()
  }

  override public func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    saveCredentials()
  }

  // MARK: - 布局

  private func setupLayout() {
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.showsVerticalScrollIndicator = false
    view.addSubview(scrollView)
    contentStack.axis = .vertical
    contentStack.spacing = 16
    contentStack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(contentStack)
    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
      contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
      contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
      contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
      contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
    ])

    contentStack.addArrangedSubview(makeIntroCard())
    contentStack.addArrangedSubview(makeSectionTitle("听写"))
    contentStack.addArrangedSubview(makeEngineCard())
    contentStack.addArrangedSubview(makeSectionTitle("权限"))
    contentStack.addArrangedSubview(makePermissionCard())
    contentStack.addArrangedSubview(makeSectionTitle("豆包"))
    contentStack.addArrangedSubview(makeDoubaoCard())
    contentStack.addArrangedSubview(makeSectionTitle("手势"))
    contentStack.addArrangedSubview(makeGestureCard())
  }

  private func makeIntroCard() -> UIView {
    let card = makeCard()
    let icon = UIImageView(image: UIImage(
      systemName: "mic",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)))
    icon.tintColor = SettingsAppearance.ink
    icon.contentMode = .scaleAspectFit
    icon.widthAnchor.constraint(equalToConstant: 32).isActive = true
    icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
    let title = makeLabel("长按空格，说话上屏", size: 17, weight: .medium, color: SettingsAppearance.ink)
    let subtitle = makeLabel(
      "按住空格不放进入听写，松开上屏，上滑取消；按下就横向拖动是移动光标。单次最长 55 秒。",
      size: 13, color: SettingsAppearance.ink3)
    subtitle.numberOfLines = 0
    let textStack = UIStackView(arrangedSubviews: [title, subtitle])
    textStack.axis = .vertical
    textStack.spacing = 4
    let row = UIStackView(arrangedSubviews: [icon, textStack])
    row.axis = .horizontal
    row.spacing = 14
    row.alignment = .center
    embed(row, in: card, padding: 20)
    return card
  }

  private func makeEngineCard() -> UIView {
    let card = makeCard()
    enableToggle.addTarget(self, action: #selector(enableToggled), for: .valueChanged)
    let enableRow = makeRow(
      title: "长按空格语音",
      subtitle: "关掉后长按空格只移动光标",
      accessory: enableToggle)

    engineSegmented.addTarget(self, action: #selector(engineChanged), for: .valueChanged)
    engineSegmented.heightAnchor.constraint(equalToConstant: 44).isActive = true
    let engineTitle = makeLabel("识别引擎", size: 16, color: SettingsAppearance.ink)
    engineNoteLabel.font = .systemFont(ofSize: 13)
    engineNoteLabel.textColor = SettingsAppearance.ink3
    engineNoteLabel.numberOfLines = 0
    let engineStack = UIStackView(arrangedSubviews: [engineTitle, engineSegmented, engineNoteLabel])
    engineStack.axis = .vertical
    engineStack.spacing = 10

    let stack = UIStackView(arrangedSubviews: [enableRow, makeHairline(), engineStack])
    stack.axis = .vertical
    stack.spacing = 16
    embed(stack, in: card, padding: 20)
    return card
  }

  private func makePermissionCard() -> UIView {
    let card = makeCard()
    let micButton = makeActionButton(title: "授权") { [weak self] in
      AVAudioSession.sharedInstance().requestRecordPermission { _ in
        DispatchQueue.main.async { self?.refreshPermissionStatus() }
      }
    }
    let micRow = makeRow(title: "麦克风", subtitle: nil, accessory: micButton)
    micStatusLabel.font = .systemFont(ofSize: 15)
    micStatusLabel.textColor = SettingsAppearance.ink4
    let micStack = UIStackView(arrangedSubviews: [micRow, micStatusLabel])
    micStack.axis = .vertical
    micStack.spacing = 2

    let speechButton = makeActionButton(title: "授权") { [weak self] in
      SFSpeechRecognizer.requestAuthorization { _ in
        DispatchQueue.main.async { self?.refreshPermissionStatus() }
      }
    }
    let speechRow = makeRow(title: "语音识别", subtitle: "Apple 离线引擎需要", accessory: speechButton)
    speechStatusLabel.font = .systemFont(ofSize: 15)
    speechStatusLabel.textColor = SettingsAppearance.ink4
    let speechStack = UIStackView(arrangedSubviews: [speechRow, speechStatusLabel])
    speechStack.axis = .vertical
    speechStack.spacing = 2

    let note = makeLabel(
      "另外需要在系统「设置 > 通用 > 键盘 > 栖字」里开启「允许完全访问」，键盘才能使用麦克风与联网（豆包）。没开完全访问时长按空格只移动光标，打字不受影响。",
      size: 13, color: SettingsAppearance.ink3)
    note.numberOfLines = 0

    let stack = UIStackView(arrangedSubviews: [micStack, makeHairline(), speechStack, note])
    stack.axis = .vertical
    stack.spacing = 16
    embed(stack, in: card, padding: 20)
    return card
  }

  private func makeDoubaoCard() -> UIView {
    let card = makeCard()

    configureField(apiKeyField, placeholder: "API Key（新版控制台）", secure: true)
    configureField(appIDField, placeholder: "App ID（旧版控制台，可空）", secure: false)
    configureField(accessTokenField, placeholder: "Access Token（旧版控制台，可空）", secure: true)

    resourceButton.setTitleColor(SettingsAppearance.ink, for: .normal)
    resourceButton.titleLabel?.font = .systemFont(ofSize: 15)
    resourceButton.contentHorizontalAlignment = .right
    resourceButton.showsMenuAsPrimaryAction = true
    let resourceRow = makeRow(title: "模型资源", subtitle: nil, accessory: resourceButton)

    let testButton = makeActionButton(title: "测试连接") { [weak self] in
      self?.testDoubaoConnection()
    }
    let testRow = makeRow(title: "连接测试", subtitle: "发一次空音频会话验证 Key", accessory: testButton)
    testResultLabel.font = .systemFont(ofSize: 13)
    testResultLabel.textColor = SettingsAppearance.ink3
    testResultLabel.numberOfLines = 0
    testResultLabel.isHidden = true

    credentialNoteLabel.font = .systemFont(ofSize: 13)
    credentialNoteLabel.textColor = SettingsAppearance.ink3
    credentialNoteLabel.numberOfLines = 0

    let stack = UIStackView(arrangedSubviews: [
      makeFieldGroup(title: "API Key", field: apiKeyField),
      resourceRow,
      makeHairline(),
      makeFieldGroup(title: "旧版控制台（与 API Key 二选一）", field: appIDField),
      makeFieldGroup(title: nil, field: accessTokenField),
      makeHairline(),
      testRow,
      testResultLabel,
      credentialNoteLabel,
    ])
    stack.axis = .vertical
    stack.spacing = 14
    embed(stack, in: card, padding: 20)
    return card
  }

  private func makeGestureCard() -> UIView {
    let card = makeCard()
    let title = makeLabel("长按触发时长", size: 16, color: SettingsAppearance.ink)
    delayValueLabel.font = .systemFont(ofSize: 15)
    delayValueLabel.textColor = SettingsAppearance.ink4
    let titleRow = UIStackView(arrangedSubviews: [title, UIView(), delayValueLabel])
    titleRow.axis = .horizontal
    titleRow.alignment = .center

    delaySlider.steps = KeyboardSettingsViewModel.spaceLongPressDelaySteps
    delaySlider.accessibilityLabel = "长按触发时长"
    delaySlider.heightAnchor.constraint(equalToConstant: 52).isActive = true
    delaySlider.addTarget(self, action: #selector(delayChanged), for: .valueChanged)

    let note = makeLabel(
      "按住空格达到这个时长且几乎不移动，进入听写；先移动超过 10pt 则移动光标。调短触发更快，调长更不易误触。与「打字与拼音 > 长按空格键」是同一个设置。",
      size: 13, color: SettingsAppearance.ink3)
    note.numberOfLines = 0

    let stack = UIStackView(arrangedSubviews: [titleRow, delaySlider, note])
    stack.axis = .vertical
    stack.spacing = 10
    embed(stack, in: card, padding: 20)
    return card
  }

  // MARK: - 值加载与保存

  private func loadValues() {
    enableToggle.setOn(VoiceSettings.isEnabled, animated: false)
    engineSegmented.setSelectedIndex(
      VoiceSettings.engine == .doubao ? 1 : 0, animated: false)
    refreshEngineNote()

    let credentials = VoiceSettings.loadDoubaoCredentials()
    apiKeyField.text = credentials.apiKey
    appIDField.text = credentials.appID
    accessTokenField.text = credentials.accessToken
    refreshResourceButton()
    refreshCredentialNote()

    delaySlider.selectNearestValue(
      Double(keyboardSettingsViewModel.spaceLongPressDelayMs))
    delayValueLabel.text = delaySlider.selectedStep?.label
  }

  private func saveCredentials() {
    let credentials = DoubaoCredentials(
      apiKey: apiKeyField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
      appID: appIDField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
      accessToken: accessTokenField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    // 没改过就不重写, 免得每次进出页面都动 Keychain。
    guard credentials != VoiceSettings.loadDoubaoCredentials() else { return }
    VoiceSettings.saveDoubaoCredentials(credentials)
    refreshCredentialNote()
  }

  private func refreshEngineNote() {
    switch VoiceSettings.engine {
    case .appleOnDevice:
      engineNoteLabel.text = "音频只在设备上识别，不出手机。单次约 1 分钟，中文准确率一般；设备不支持离线识别时会明确提示，不会偷偷改走云端。"
    case .doubao:
      engineNoteLabel.text = "音频会发送到火山引擎（豆包）服务器识别，按你的账号计费。Key 只存在本机 Keychain 里。下方填写 API Key 后可用。"
    }
  }

  private func refreshCredentialNote() {
    switch VoiceSettings.credentialStorageMode {
    case .keychain:
      credentialNoteLabel.text = "凭据保存在 Keychain（App Group 共享，键盘扩展可读），不进备份与日志。"
    case .appGroupDefaultsFallback:
      credentialNoteLabel.text = "当前签名不含 Keychain 共享权限，凭据暂存在 App Group 本地存储中（未进 Keychain）。换正式签名后重新保存即可进 Keychain。"
    case .none:
      credentialNoteLabel.text = "凭据将保存在 Keychain（App Group 共享，键盘扩展可读），不进备份与日志。"
    }
  }

  private func refreshResourceButton() {
    resourceButton.setTitle(VoiceSettings.doubaoResource.displayName, for: .normal)
    resourceButton.menu = UIMenu(children: DoubaoResource.allCases.map { resource in
      UIAction(
        title: resource.displayName,
        state: resource == VoiceSettings.doubaoResource ? .on : .off
      ) { [weak self] _ in
        VoiceSettings.doubaoResource = resource
        self?.refreshResourceButton()
      }
    })
  }

  private func refreshPermissionStatus() {
    switch AVAudioSession.sharedInstance().recordPermission {
    case .granted: micStatusLabel.text = "已授权"
    case .denied: micStatusLabel.text = "已拒绝，请到系统「设置 > 栖字」里开启麦克风"
    case .undetermined: micStatusLabel.text = "未授权，点右侧按钮授权"
    @unknown default: micStatusLabel.text = "状态未知"
    }
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized: speechStatusLabel.text = "已授权"
    case .denied: speechStatusLabel.text = "已拒绝，请到系统「设置 > 栖字」里开启语音识别"
    case .restricted: speechStatusLabel.text = "此设备受限制，无法使用 Apple 识别"
    case .notDetermined: speechStatusLabel.text = "未授权，点右侧按钮授权"
    @unknown default: speechStatusLabel.text = "状态未知"
    }
  }

  // MARK: - 动作

  @objc private func enableToggled() {
    VoiceSettings.isEnabled = enableToggle.isOn
  }

  @objc private func engineChanged() {
    VoiceSettings.engine = engineSegmented.selectedIndex == 1 ? .doubao : .appleOnDevice
    refreshEngineNote()
  }

  @objc private func delayChanged() {
    guard let step = delaySlider.selectedStep else { return }
    delayValueLabel.text = step.label
    keyboardSettingsViewModel.spaceLongPressDelayMs = Int(step.value)
  }

  private func testDoubaoConnection() {
    saveCredentials()
    let credentials = VoiceSettings.loadDoubaoCredentials()
    guard credentials.isUsable else {
      testResultLabel.isHidden = false
      testResultLabel.text = "先填写 API Key（或旧版 App ID + Access Token）再测试。"
      return
    }
    testResultLabel.isHidden = false
    testResultLabel.text = "正在连接豆包…"
    DoubaoASRClient.testConnection(
      credentials: credentials,
      resource: VoiceSettings.doubaoResource
    ) { [weak self] result in
      switch result {
      case .success(let message):
        self?.testResultLabel.text = message
      case .failure(let error):
        self?.testResultLabel.text = "连接失败：\(error.localizedDescription)"
      }
    }
  }

  // MARK: - 小组件

  private func makeCard() -> UIView {
    let card = UIView()
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
    card.layer.cornerCurve = .continuous
    card.clipsToBounds = true
    return card
  }

  private func embed(_ content: UIView, in card: UIView, padding: CGFloat) {
    content.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(content)
    NSLayoutConstraint.activate([
      content.topAnchor.constraint(equalTo: card.topAnchor, constant: padding),
      content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -padding),
      content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: padding),
      content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -padding),
    ])
  }

  private func makeSectionTitle(_ text: String) -> UILabel {
    let label = makeLabel(text, size: 13, color: SettingsAppearance.ink3)
    return label
  }

  private func makeLabel(
    _ text: String, size: CGFloat,
    weight: UIFont.Weight = .regular, color: UIColor
  ) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    return label
  }

  private func makeRow(title: String, subtitle: String?, accessory: UIView) -> UIView {
    let titleLabel = makeLabel(title, size: 16, color: SettingsAppearance.ink)
    var views: [UIView] = [titleLabel]
    if let subtitle {
      let subtitleLabel = makeLabel(subtitle, size: 13, color: SettingsAppearance.ink3)
      subtitleLabel.numberOfLines = 0
      views.append(subtitleLabel)
    }
    let textStack = UIStackView(arrangedSubviews: views)
    textStack.axis = .vertical
    textStack.spacing = 2
    let row = UIStackView(arrangedSubviews: [textStack, accessory])
    row.axis = .horizontal
    row.spacing = 12
    row.alignment = .center
    accessory.setContentHuggingPriority(.required, for: .horizontal)
    return row
  }

  private func makeHairline() -> UIView {
    let line = UIView()
    line.backgroundColor = SettingsAppearance.hairline
    line.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return line
  }

  private func makeActionButton(title: String, action: @escaping () -> Void) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.setTitleColor(SettingsAppearance.ink, for: .normal)
    button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
    button.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    button.layer.cornerRadius = 16
    button.layer.cornerCurve = .continuous
    button.contentEdgeInsets = UIEdgeInsets(top: 7, left: 16, bottom: 7, right: 16)
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  private func configureField(_ field: UITextField, placeholder: String, secure: Bool) {
    field.placeholder = placeholder
    field.isSecureTextEntry = secure
    field.font = .systemFont(ofSize: 15)
    field.textColor = SettingsAppearance.ink
    field.tintColor = SettingsAppearance.ink
    field.backgroundColor = SettingsAppearance.capsuleBackgroundColor
    field.layer.cornerRadius = 14
    field.layer.cornerCurve = .continuous
    field.autocapitalizationType = .none
    field.autocorrectionType = .no
    field.clearButtonMode = .whileEditing
    field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
    field.leftViewMode = .always
    field.heightAnchor.constraint(equalToConstant: 44).isActive = true
    field.addTarget(self, action: #selector(fieldEditingEnded), for: .editingDidEnd)
  }

  @objc private func fieldEditingEnded() {
    saveCredentials()
  }

  private func makeFieldGroup(title: String?, field: UITextField) -> UIView {
    guard let title else { return field }
    let titleLabel = makeLabel(title, size: 13, color: SettingsAppearance.ink3)
    let stack = UIStackView(arrangedSubviews: [titleLabel, field])
    stack.axis = .vertical
    stack.spacing = 8
    return stack
  }
}
