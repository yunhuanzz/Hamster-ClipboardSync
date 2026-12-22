//
//  VoiceSettings.swift
//  HamsterKit
//
//  栖字语音输入的共享设置 (主 App 设置页写, 键盘扩展读):
//  - 引擎选择与开关存 App Group UserDefaults (与剪贴板同步同款通道)。
//  - 豆包凭据 (API Key / 旧版 App ID + Access Token) 存 Keychain,
//    access group 用 App Group 名, 主 App 与键盘扩展共享; 两个 target
//    的 entitlements 都声明了 keychain-access-groups。
//  - 若签名 profile 不含该 entitlement (侧载签名可能剥掉), Keychain
//    写入会返回 errSecMissingEntitlement; 此时回退到 App Group
//    UserDefaults 并把 storageMode 记下来, 设置页如实显示, 不假装
//    存进了 Keychain。读的时候两个地方都查。
//

import Foundation
import OSLog
import Security

/// 语音识别引擎。
public enum VoiceEngineKind: String, CaseIterable {
  /// Apple 离线 (SFSpeechRecognizer, requiresOnDeviceRecognition)。
  case appleOnDevice
  /// 豆包流式 (火山引擎大模型 ASR, 音频出设备, 用户自填 Key)。
  case doubao

  public var displayName: String {
    switch self {
    case .appleOnDevice: return "Apple 离线"
    case .doubao: return "豆包"
    }
  }
}

/// 收音灵敏度: 对喂给引擎的 PCM 做真实增益 (低=-6dB 抗噪,
/// 标准=原样, 高=+6dB 远场拾音)。下一次录音生效。
public enum VoiceSensitivity: String, CaseIterable {
  case low, standard, high
  public var displayName: String {
    switch self {
    case .low: return "低"
    case .standard: return "标准"
    case .high: return "高"
    }
  }
  public var gain: Double {
    switch self {
    case .low: return 0.5
    case .standard: return 1.0
    case .high: return 2.0
    }
  }
}

/// 豆包资源 ID (模型版本)。默认 2.0 小时版。
public enum DoubaoResource: String, CaseIterable {
  case seedASRDuration = "volc.seedasr.sauc.duration"
  case bigASRDuration = "volc.bigasr.sauc.duration"
  case seedASRConcurrent = "volc.seedasr.sauc.concurrent"
  case bigASRConcurrent = "volc.bigasr.sauc.concurrent"

  public var displayName: String {
    switch self {
    case .seedASRDuration: return "豆包 2.0 · 小时版"
    case .bigASRDuration: return "豆包 1.0 · 小时版"
    case .seedASRConcurrent: return "豆包 2.0 · 并发版"
    case .bigASRConcurrent: return "豆包 1.0 · 并发版"
    }
  }
}

/// 豆包凭据。新版控制台只填 apiKey; 旧版控制台填 appID + accessToken。
public struct DoubaoCredentials: Equatable {
  public var apiKey: String
  public var appID: String
  public var accessToken: String

  public init(apiKey: String = "", appID: String = "", accessToken: String = "") {
    self.apiKey = apiKey
    self.appID = appID
    self.accessToken = accessToken
  }

  /// 是否具备建连所需的最小凭据。
  public var isUsable: Bool {
    !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || (!appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }

  public var isEmpty: Bool {
    apiKey.isEmpty && appID.isEmpty && accessToken.isEmpty
  }
}

/// 凭据实际落在哪里 (设置页如实展示用)。
public enum VoiceCredentialStorageMode: String {
  case keychain
  case appGroupDefaultsFallback
  case none
}

/// 语音设置读写入口。全部静态, 主 App 与键盘扩展共用。
public enum VoiceSettings {
  private static var defaults: UserDefaults { UserDefaults.hamster }

  private enum Key {
    static let enabled = "qizi.voice.enabled"
    static let engine = "qizi.voice.engine"
    static let doubaoResource = "qizi.voice.doubao.resource"
    static let credentialStorageMode = "qizi.voice.credentialStorageMode"
    static let sensitivity = "qizi.voice.sensitivity"
    static let hotwords = "qizi.voice.hotwords"
    static let fastRealtime = "qizi.voice.fastRealtime"
    static let transcriberModelReady = "qizi.voice.transcriberModelReady"
    // Keychain 回退时凭据在 App Group defaults 里的键 (仅回退路径使用)。
    static let fallbackCredentials = "qizi.voice.doubao.credentials.fallback"
  }

  /// 长按空格语音总开关。默认开 (功能本身靠长按触发, 不打扰打字);
  /// 关掉后长按空格恢复纯移光标语义。
  public static var isEnabled: Bool {
    get {
      guard defaults.object(forKey: Key.enabled) != nil else { return true }
      return defaults.bool(forKey: Key.enabled)
    }
    set { defaults.set(newValue, forKey: Key.enabled) }
  }

  /// 当前引擎, 默认 Apple 离线。
  public static var engine: VoiceEngineKind {
    get {
      guard let raw = defaults.string(forKey: Key.engine),
            let kind = VoiceEngineKind(rawValue: raw)
      else { return .appleOnDevice }
      return kind
    }
    set { defaults.set(newValue.rawValue, forKey: Key.engine) }
  }

  /// 豆包资源 ID, 默认 2.0 小时版。
  public static var doubaoResource: DoubaoResource {
    get {
      guard let raw = defaults.string(forKey: Key.doubaoResource),
            let resource = DoubaoResource(rawValue: raw)
      else { return .seedASRDuration }
      return resource
    }
    set { defaults.set(newValue.rawValue, forKey: Key.doubaoResource) }
  }

  public static var sensitivity: VoiceSensitivity {
    get {
      guard let raw = defaults.string(forKey: Key.sensitivity),
            let value = VoiceSensitivity(rawValue: raw)
      else { return .standard }
      return value
    }
    set { defaults.set(newValue.rawValue, forKey: Key.sensitivity) }
  }

  /// 语音热词 (专名/术语): 优先喂 Apple contextualStrings,
  /// 与常用语/记忆词合并封顶。豆包路径暂无热词接口。
  public static var hotwords: [String] {
    get { defaults.array(forKey: Key.hotwords) as? [String] ?? [] }
    set { defaults.set(newValue, forKey: Key.hotwords) }
  }

  /// 极速实时出字: 开=SpeechTranscriber progressive preset
  /// (volatile 实时), 关=transcription preset (偏稳定)。
  /// 经典引擎无此区别, 只影响新引擎。
  public static var fastRealtime: Bool {
    get {
      guard defaults.object(forKey: Key.fastRealtime) != nil else { return true }
      return defaults.bool(forKey: Key.fastRealtime)
    }
    set { defaults.set(newValue, forKey: Key.fastRealtime) }
  }

  /// SpeechTranscriber zh_CN 模型已预下载 (设置页下载成功后
  /// 置位; 键盘据此决定用新引擎还是回退经典引擎)。
  public static var transcriberModelReady: Bool {
    get { defaults.bool(forKey: Key.transcriberModelReady) }
    set { defaults.set(newValue, forKey: Key.transcriberModelReady) }
  }

  /// 上次保存凭据实际落点; 没存过为 .none。
  public static var credentialStorageMode: VoiceCredentialStorageMode {
    get {
      guard let raw = defaults.string(forKey: Key.credentialStorageMode),
            let mode = VoiceCredentialStorageMode(rawValue: raw)
      else { return .none }
      return mode
    }
    set { defaults.set(newValue.rawValue, forKey: Key.credentialStorageMode) }
  }

  // MARK: - 豆包凭据 (Keychain 优先, App Group 回退)

  private static let keychainService = "qizi.voice.doubao"
  private static let keychainAccount = "credentials"

  private static func keychainQuery() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainAccount,
      // App Group 名作 access group: 主 App 与键盘扩展共享同一条目。
      // 前提是两个 target 的 entitlements 都声明了
      // keychain-access-groups 含此值。
      kSecAttrAccessGroup as String: HamsterConstants.appGroupName,
    ]
  }

  /// 保存凭据。空凭据 = 删除。返回实际落点。
  @discardableResult
  public static func saveDoubaoCredentials(_ credentials: DoubaoCredentials) -> VoiceCredentialStorageMode {
    if credentials.isEmpty {
      SecItemDelete(keychainQuery() as CFDictionary)
      defaults.removeObject(forKey: Key.fallbackCredentials)
      credentialStorageMode = .none
      return .none
    }

    let payload: [String: String] = [
      "apiKey": credentials.apiKey,
      "appID": credentials.appID,
      "accessToken": credentials.accessToken,
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
      return credentialStorageMode
    }

    // 先删后加, 避免 update 路径在 access group 不一致时残留旧条目。
    SecItemDelete(keychainQuery() as CFDictionary)
    var addQuery = keychainQuery()
    addQuery[kSecValueData as String] = data
    // 设备解锁后可用; 键盘扩展在锁屏后首次解锁前也读不到, 属预期。
    addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    let status = SecItemAdd(addQuery as CFDictionary, nil)
    if status == errSecSuccess {
      defaults.removeObject(forKey: Key.fallbackCredentials)
      credentialStorageMode = .keychain
      return .keychain
    }

    // Keychain 不可用 (多半是签名剥了 keychain-access-groups):
    // 回退 App Group defaults, 并如实记录。只记状态码, 不记凭据。
    Logger.statistics.error("voice credential keychain save failed, status=\(status), falling back to app group defaults")
    defaults.set(data, forKey: Key.fallbackCredentials)
    credentialStorageMode = .appGroupDefaultsFallback
    return .appGroupDefaultsFallback
  }

  /// 读取凭据: 先 Keychain, 没有再查回退位置。
  public static func loadDoubaoCredentials() -> DoubaoCredentials {
    var query = keychainQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
       let data = item as? Data,
       let credentials = decodeCredentials(data) {
      return credentials
    }
    if let data = defaults.data(forKey: Key.fallbackCredentials),
       let credentials = decodeCredentials(data) {
      return credentials
    }
    return DoubaoCredentials()
  }

  private static func decodeCredentials(_ data: Data) -> DoubaoCredentials? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
      return nil
    }
    return DoubaoCredentials(
      apiKey: object["apiKey"] ?? "",
      appID: object["appID"] ?? "",
      accessToken: object["accessToken"] ?? "")
  }
}
