//
//  VoiceDictationController.swift
//  HamsterKeyboardKit
//
//  长按空格听写的总协调: 手势层 (KeyboardButton+Touch) 只负责
//  判定「长按成立/移动/上滑/松开」, 本类负责采集、引擎、UI、
//  上屏与失败提示。单例, 由 KeyboardInputViewController 在
//  viewWillAppear/viewWillDisappear 时 attach/detach。
//
//  真失败如实提示 (toast + 震动), 不假装在听: 无完全访问、
//  麦克风未授权、采集页面未就绪、豆包没填 Key、引擎报错,
//  都给出下一步去哪修; 唯独「没说话」静默返回不弹提示。
//  听写失败时本次按压回落为移光标, 打字不受影响。
//

import AVFoundation
import HamsterKit
import OSLog
import UIKit

final class VoiceDictationController {
  private static var sharedCreated = false

  static let shared: VoiceDictationController = {
    sharedCreated = true
    return VoiceDictationController()
  }()

  /// 非语音场景观测标志: 判断共享语音控制器是否已被触发初始化。
  static var isSharedInitialized: Bool { sharedCreated }

  /// 键盘收起时安全调用: 未初始化过语音控制器时直接返回, 不触发懒加载。
  static func detachIfInitialized() {
    guard sharedCreated else { return }
    shared.detach()
  }

  /// 单次听写上限: Apple 离线约 1 分钟, 提前 5 秒自动收尾上屏。
  private let maxDuration: TimeInterval = 55

  private enum State {
    case idle
    /// 空格按住 >120ms 的预录: 麦已在开/已开, PCM 只进环形
    /// 缓冲不进引擎; 达长按阈值才转 listening 并补喂缓冲,
    /// 松开/移动则整段丢弃。治「前 1-2 秒没转成文字」:
    /// getUserMedia+AudioContext 启动要几百毫秒到 2 秒,
    /// 旧流程这段时间根本没在录, 说了也白说。
    case preRoll
    case listening
    case finishing
    /// 已上滑取消, 等手指松开后回 idle。
    case cancelled
  }

  private var state: State = .idle
  private weak var viewController: KeyboardInputViewController?
  /// 测试与诊断可观测: 仅在用户实际触发语音听写后才懒创建 WebAudioCapture (WKWebView) (P1-4)。
  private(set) var isCaptureInitialized = false
  private lazy var capture: WebAudioCapture = {
    isCaptureInitialized = true
    let capture = WebAudioCapture()
    capture.callbacks = makeCaptureCallbacks()
    return capture
  }()
  private var engine: VoiceTranscriptionEngine?
  private var overlay: VoiceListeningOverlayView?
  private var toastLabel: UILabel?
  private var toastTimer: Timer?
  private var capTimer: Timer?
  private weak var spaceButton: KeyboardButton?
  private var spaceButtonBadge: UIView?
  private var partialText = ""
  /// 预录环形缓冲 (已加灵敏度增益), 上限约 2.5 秒。
  private var preRollPCM: [Data] = []
  private var preRollBytes = 0
  private let preRollLimit = 16_000 * 2 * 5 / 2
  /// 采集层 onStarted 已到 = 麦真正出声。之前 overlay 只显
  /// 「准备中」, 不震动, 不假装在听。
  private var captureLive = false
  private var pendingEngineName = ""

  init() {}

  private func makeCaptureCallbacks() -> WebAudioCaptureCallbacks {
    WebAudioCaptureCallbacks(
      onReady: { [weak self] in
        guard let self, self.state == .listening, !self.capture.isCapturing else { return }
        // 首次按需懒创建 WKWebView 冷启完成 (~150-300ms): 若仍在听写等待态则自动开麦。
        if !self.capture.start() {
          self.handleCaptureEnded(reason: "语音采集启动失败，请重试")
        }
      },
      onStarted: { [weak self] in
        guard let self else { return }
        self.captureLive = true
        guard self.state == .listening else { return }
        self.flushPreRoll()
        self.overlay?.show(engineName: self.pendingEngineName)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
      },
      onAudio: { [weak self] data, rms in
        guard let self else { return }
        let gained = Self.applyingSensitivityGain(data)
        switch self.state {
        case .preRoll:
          self.bufferPreRoll(gained)
        case .listening where !self.captureLive:
          // 阈值已达但麦还没出声: 先缓冲, onStarted 后按序补喂,
          // 不能让引擎先收到后面的音频再收到开头。
          self.bufferPreRoll(gained)
          self.overlay?.updateLevel(rms)
        case .listening:
          self.engine?.appendPCM(gained)
          self.overlay?.updateLevel(rms)
        case .idle, .finishing, .cancelled:
          break
        }
      },
      onEnded: { [weak self] reason in
        self?.handleCaptureEnded(reason: reason)
      })
  }

  /// 收音灵敏度增益: Int16 PCM 按档位缩放并钳位。
  private static func applyingSensitivityGain(_ data: Data) -> Data {
    let gain = VoiceSettings.sensitivity.gain
    guard gain != 1.0, data.count >= 2 else { return data }
    var result = data
    result.withUnsafeMutableBytes { raw in
      let samples = raw.bindMemory(to: Int16.self)
      for i in 0..<samples.count {
        let scaled = Double(samples[i]) * gain
        samples[i] = Int16(max(-32768.0, min(32767.0, scaled)))
      }
    }
    return result
  }

  private static func findViewController(from view: UIView) -> KeyboardInputViewController? {
    var responder: UIResponder? = view.next
    while let current = responder {
      if let vc = current as? KeyboardInputViewController {
        return vc
      }
      responder = current.next
    }
    return nil
  }

  // MARK: - 生命周期 (按需绑定)

  func attach(to viewController: KeyboardInputViewController) {
    // P1-4: 仅记录宿主 VC, 不在弹出键盘时提前创建 WKWebView。
    self.viewController = viewController
  }

  func detach() {
    abandonPreRoll()
    if state == .listening || state == .finishing {
      // 键盘收起: 丢弃本次听写, 立刻停麦。
      engine?.cancel()
      engine = nil
      if isCaptureInitialized {
        capture.stop()
      }
      teardownSessionUI()
      state = .idle
    }
    if isCaptureInitialized {
      capture.suspend()
    }
  }

  // MARK: - 手势层查询

  /// 本次按压是否已被听写接管 (含已取消等松开)。
  var hasActiveSession: Bool { state == .listening || state == .finishing || state == .cancelled }

  var isListening: Bool { state == .listening }

  /// 长按空格是否应该尝试听写 (总开关 + 完全访问)。
  /// 无完全访问时不接管, 长按保持纯移光标, 也不弹提示打扰打字;
  /// 设置页会说明需要完全访问。
  var shouldAttemptDictation: Bool {
    VoiceSettings.isEnabled && (viewController?.hasFullAccess ?? false)
  }

  private func bufferPreRoll(_ data: Data) {
    preRollPCM.append(data)
    preRollBytes += data.count
    while preRollBytes > preRollLimit, !preRollPCM.isEmpty {
      preRollBytes -= preRollPCM.removeFirst().count
    }
  }

  private func flushPreRoll() {
    let buffered = preRollPCM
    preRollPCM.removeAll()
    preRollBytes = 0
    for chunk in buffered { engine?.appendPCM(chunk) }
  }

  private func discardPreRoll() {
    preRollPCM.removeAll()
    preRollBytes = 0
    captureLive = false
  }

  /// 空格按住满 120ms 且没移动 (手势层判定): 提前开麦预录。
  /// 普通点按 (<120ms) 不触发, 不闪麦克风指示、不抢音频焦点;
  /// 预录音频只在内存环形缓冲, 不进引擎/不落盘, 松开即丢。
  /// 首次未触发过语音时跳过预录, 避免普通长按/移光标误触发 WKWebView 懒加载 (P1-4)。
  func beginPreRoll() {
    guard state == .idle, isCaptureInitialized, shouldAttemptDictation, capture.isReady,
          AVAudioSession.sharedInstance().recordPermission == .granted
    else { return }
    discardPreRoll()
    state = .preRoll
    if !capture.start() {
      state = .idle
      discardPreRoll()
    }
  }

  /// 预录中松开/移动成移光标/上滑: 整段丢弃, 静默无提示。
  func abandonPreRoll() {
    guard state == .preRoll else { return }
    if isCaptureInitialized {
      capture.stop()
    }
    discardPreRoll()
    state = .idle
  }

  // MARK: - 手势事件 (KeyboardButton+Touch 调用)

  /// 长按成立 (按住达阈值且位移 <10pt): 开始听写。
  /// 返回 true = 已接管本次按压; false = 不可用 (已提示原因),
  /// 调用方回落移光标。
  @discardableResult
  func beginDictation(spaceButton: KeyboardButton) -> Bool {
    // P1-4: viewWillAppear 不再无条件 attach; 首次触发听写时从响应链按需解析宿主 VC。
    if let hostVC = Self.findViewController(from: spaceButton) {
      self.viewController = hostVC
    }
    guard state == .idle || state == .preRoll, shouldAttemptDictation else { return false }

    // 麦克风权限: 扩展弹不了授权框, 未授权时指路主 App 设置页。
    switch AVAudioSession.sharedInstance().recordPermission {
    case .granted:
      break
    case .denied:
      abandonPreRoll()
      showToast("麦克风权限未开启，请到栖字设置「语音输入」里授权")
      return false
    case .undetermined:
      abandonPreRoll()
      showToast("请先到栖字设置「语音输入」里开启麦克风权限")
      return false
    @unknown default:
      abandonPreRoll()
      showToast("麦克风权限状态未知，请到栖字设置「语音输入」里检查")
      return false
    }

    let engineKind = VoiceSettings.engine
    let engine: VoiceTranscriptionEngine
    switch engineKind {
    case .appleOnDevice:
      // 新引擎 SpeechTranscriber (iOS 26+ 且模型已在设置页
      // 预下载) 优先; 未下载/不支持回退经典引擎, 不在键盘
      // 里触发下载打断听写。
      if #available(iOS 26.0, *), VoiceSettings.transcriberModelReady {
        engine = SpeechTranscriberEngine()
      } else {
        engine = AppleSpeechEngine()
      }
    case .doubao:
      let credentials = VoiceSettings.loadDoubaoCredentials()
      guard credentials.isUsable else {
        abandonPreRoll()
        showToast("豆包 API Key 未填写，请到栖字设置「语音输入」里填写")
        return false
      }
      engine = DoubaoASRClient(
        credentials: credentials,
        resource: VoiceSettings.doubaoResource)
    }

    guard let hostView = viewController?.view else {
      abandonPreRoll()
      return false
    }
    // P1-4: 仅在通过权限与引擎校验后, 首次真实触发听写时才懒创建并挂载 WKWebView。
    capture.attach(to: hostView)

    self.spaceButton = spaceButton
    self.engine = engine
    partialText = ""
    state = .listening

    engine.start(callbacks: VoiceEngineCallbacks(
      onPartial: { [weak self] text in
        guard let self, self.state == .listening || self.state == .finishing else { return }
        self.partialText = text
        self.overlay?.updatePreview(text)
      },
      onError: { [weak self] message in
        self?.handleEngineError(message)
      }))

    // 引擎可能在 start 里同步报错 (如语音识别未授权):
    // 那时状态已回 idle 且已提示原因, 不能再开麦/显示听写 UI。
    guard state == .listening else {
      if isCaptureInitialized {
        capture.stop()
      }
      discardPreRoll()
      state = .idle
      return false
    }

    // 首次懒创建 WKWebView 时 isReady 尚为 false (~150-300ms 内联页加载):
    // 先展示「准备中」界面, 待 onReady 到达后自动调用 capture.start()。
    // 页面已就绪时立刻启动采集; 预录已在开麦时 isCapturing 为 true 不重复启动。
    if capture.isReady, !capture.isCapturing, !capture.start() {
      engine.cancel()
      self.engine = nil
      state = .idle
      showToast("语音采集启动失败，请重试")
      return false
    }

    pendingEngineName = engineKind.displayName
    showSessionUI(engineName: engineKind.displayName, spaceButton: spaceButton)
    if captureLive {
      // 预录期间麦已出声: 立刻补喂开头, 震动提示可以说了。
      flushPreRoll()
      UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    // 麦还没出声: overlay 显「准备中」, onStarted 时再震动
    // 并切「正在听」, 用户不会对着没开的麦说话。

    capTimer?.invalidate()
    capTimer = Timer.scheduledTimer(withTimeInterval: maxDuration, repeats: false) { [weak self] _ in
      // 55 秒自动收尾上屏 (手指还按着也一样), 松开时不再重复。
      self?.finishAndCommit()
    }
    Logger.statistics.info("voice dictation started, engine=\(engineKind.rawValue)")
    return true
  }

  /// 松开手指: 停止采集, 等最终文本上屏。
  func endDictation() {
    switch state {
    case .listening:
      finishAndCommit()
    case .cancelled:
      teardownSessionUI()
      state = .idle
    case .preRoll:
      // 正常路径预录松开走 abandonPreRoll 不进这里
      // (spaceVoiceClaimed 只在听写接管后为真);
      // 防御兜底同样整段丢弃, 不留麦克风开着。
      abandonPreRoll()
    case .idle, .finishing:
      break
    }
  }

  /// 听写中上滑: 取消本次, 丢弃转写, 等松开回 idle。
  func cancelDictation() {
    guard state == .listening else { return }
    state = .cancelled
    capTimer?.invalidate()
    capTimer = nil
    if isCaptureInitialized {
      capture.stop()
    }
    engine?.cancel()
    engine = nil
    overlay?.showCancelled()
    removeSpaceButtonBadge()
    UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
  }

  /// 听写中横向拖动 (明确想移光标): 放弃听写, 本次按压转移光标。
  /// 调用方随后把拖动交给空格拖动处理。
  func abandonDictationForCursorDrag() {
    guard state == .listening else { return }
    capTimer?.invalidate()
    capTimer = nil
    if isCaptureInitialized {
      capture.stop()
    }
    engine?.cancel()
    engine = nil
    teardownSessionUI()
    state = .idle
  }

  /// 触摸被系统取消 (来电/切 App 等): 直接丢弃, 不上屏。
  func handleTouchCancelled() {
    guard state != .idle else { return }
    capTimer?.invalidate()
    capTimer = nil
    if isCaptureInitialized {
      capture.stop()
    }
    engine?.cancel()
    engine = nil
    teardownSessionUI()
    state = .idle
  }

  // MARK: - 内部流程

  private func finishAndCommit() {
    guard state == .listening else { return }
    state = .finishing
    capTimer?.invalidate()
    capTimer = nil
    if isCaptureInitialized {
      capture.stop()
    }
    overlay?.showFinishing()
    removeSpaceButtonBadge()
    guard let engine else {
      teardownSessionUI()
      state = .idle
      return
    }
    engine.finish { [weak self] text in
      // 引擎出错路径已先行收尾并提示时, 这里不再重复处理。
      guard let self, self.state == .finishing else { return }
      self.engine = nil
      self.teardownSessionUI()
      self.state = .idle
      let trimmed = VoiceFillerDedup.deduplicate(
        text.trimmingCharacters(in: .whitespacesAndNewlines))
      // 没说话/没识别到内容: 静默返回, 不弹提示打扰打字
      // (build-112 反馈: No speech detected 黑胶囊)。
      if !trimmed.isEmpty {
        self.viewController?.commitVoiceText(trimmed)
      }
    }
  }

  private func handleEngineError(_ message: String) {
    guard state == .listening || state == .finishing else { return }
    capTimer?.invalidate()
    capTimer = nil
    if isCaptureInitialized {
      capture.stop()
    }
    engine?.cancel()
    engine = nil
    teardownSessionUI()
    state = .idle
    // 防御: 任何引擎把「没说话」当错误报上来都静默吞掉
    // (Apple 引擎已在源头处理, 豆包等其它路径兜底)。
    let isNoSpeech = message.localizedCaseInsensitiveContains("no speech")
      || message.contains("未检测到语音")
      || message.contains("没有检测到语音")
      || message.contains("没有识别到内容")
    guard !isNoSpeech else { return }
    showToast(message)
    UINotificationFeedbackGenerator().notificationOccurred(.error)
  }

  private func handleCaptureEnded(reason: String) {
    if state == .preRoll {
      // 预录阶段采集失败: 用户还没正式听写, 静默丢弃不打扰;
      // 真长按时 beginDictation 会再试并如实提示。
      discardPreRoll()
      state = .idle
      return
    }
    guard state == .listening else { return }
    // 采集层自己停了 (权限/中断/心跳): 引擎里已有部分文本也不可靠
    // (可能只录到一半), 如实报错丢弃, 不上屏半截话。
    capTimer?.invalidate()
    capTimer = nil
    engine?.cancel()
    engine = nil
    teardownSessionUI()
    state = .idle
    showToast(reason)
    UINotificationFeedbackGenerator().notificationOccurred(.error)
  }

  // MARK: - UI

  private func showSessionUI(engineName: String, spaceButton: KeyboardButton) {
    guard let hostView = viewController?.view else { return }
    let overlay = overlay ?? VoiceListeningOverlayView()
    self.overlay = overlay
    if overlay.superview !== hostView {
      overlay.removeFromSuperview()
      hostView.addSubview(overlay)
    }
    hostView.bringSubviewToFront(overlay)
    // 覆盖键盘上部, 底行 (含空格键) 露出: 底边贴空格键顶边。
    let spaceFrame = spaceButton.convert(spaceButton.bounds, to: hostView)
    let bottomInset = max(56, hostView.bounds.height - spaceFrame.minY + 4)
    overlay.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.deactivate(overlay.constraints.filter {
      $0.firstItem === overlay && $0.secondItem === hostView
    })
    NSLayoutConstraint.activate([
      overlay.topAnchor.constraint(equalTo: hostView.topAnchor),
      overlay.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
      overlay.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
      overlay.bottomAnchor.constraint(equalTo: hostView.bottomAnchor, constant: -bottomInset),
    ])
    if captureLive {
      overlay.show(engineName: engineName)
    } else {
      overlay.showPreparing(engineName: engineName)
    }
    showSpaceButtonBadge(on: spaceButton)
  }

  private func teardownSessionUI() {
    overlay?.hide()
    removeSpaceButtonBadge()
    spaceButton = nil
  }

  /// 空格键「听写中」状态: 盖一层与键帽同圆角的标签,
  /// 不拦截触摸 (手指拖动/松开仍归空格键)。
  private func showSpaceButtonBadge(on button: KeyboardButton) {
    removeSpaceButtonBadge()
    let dark = button.traitCollection.userInterfaceStyle == .dark
    let badge = UIView()
    badge.backgroundColor = QiziTheme.keyPressed(dark: dark)
    badge.layer.cornerRadius = 14
    badge.layer.cornerCurve = .continuous
    badge.isUserInteractionEnabled = false
    badge.translatesAutoresizingMaskIntoConstraints = false

    let icon = UIImageView(image: UIImage(
      systemName: "mic.fill",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)))
    icon.tintColor = .systemRed
    icon.contentMode = .scaleAspectFit
    let label = UILabel()
    label.text = "听写中…"
    label.font = .systemFont(ofSize: 15, weight: .medium)
    label.textColor = QiziTheme.ink(dark: dark)
    let row = UIStackView(arrangedSubviews: [icon, label])
    row.axis = .horizontal
    row.spacing = 6
    row.alignment = .center
    row.isUserInteractionEnabled = false
    row.translatesAutoresizingMaskIntoConstraints = false
    badge.addSubview(row)
    button.addSubview(badge)
    NSLayoutConstraint.activate([
      badge.topAnchor.constraint(equalTo: button.topAnchor, constant: 3),
      badge.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -3),
      badge.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 3),
      badge.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -3),
      row.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
      row.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
    ])
    spaceButtonBadge = badge
  }

  private func removeSpaceButtonBadge() {
    spaceButtonBadge?.removeFromSuperview()
    spaceButtonBadge = nil
  }

  /// 键盘内短暂提示 (失败原因/无内容): 底行上方居中胶囊, 2.6 秒消失。
  private func showToast(_ message: String) {
    guard let hostView = viewController?.view else { return }
    toastTimer?.invalidate()
    let label = toastLabel ?? UILabel()
    toastLabel = label
    let dark = hostView.traitCollection.userInterfaceStyle == .dark
    label.text = "  \(message)  "
    label.font = .systemFont(ofSize: 14)
    label.textColor = QiziTheme.sendKeyText(dark: dark)
    label.backgroundColor = QiziTheme.sendKey(dark: dark)
    label.layer.cornerRadius = 18
    label.layer.cornerCurve = .continuous
    label.clipsToBounds = true
    label.textAlignment = .center
    label.numberOfLines = 2
    label.isUserInteractionEnabled = false
    if label.superview !== hostView {
      label.removeFromSuperview()
      hostView.addSubview(label)
      label.translatesAutoresizingMaskIntoConstraints = false
      NSLayoutConstraint.activate([
        label.centerXAnchor.constraint(equalTo: hostView.centerXAnchor),
        label.bottomAnchor.constraint(equalTo: hostView.bottomAnchor, constant: -72),
        label.leadingAnchor.constraint(greaterThanOrEqualTo: hostView.leadingAnchor, constant: 16),
        label.trailingAnchor.constraint(lessThanOrEqualTo: hostView.trailingAnchor, constant: -16),
        label.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
      ])
    }
    hostView.bringSubviewToFront(label)
    label.alpha = 0
    UIView.animate(withDuration: 0.18) { label.alpha = 1 }
    toastTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak label] _ in
      UIView.animate(withDuration: 0.25) { label?.alpha = 0 }
    }
  }
}
