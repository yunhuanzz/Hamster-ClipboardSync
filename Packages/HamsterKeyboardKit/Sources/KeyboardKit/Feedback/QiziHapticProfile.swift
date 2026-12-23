//
//  QiziHapticProfile.swift
//
//  栖字触感详细设置: 强度 (轻-重) × 锐度 (柔和-清脆) 二维
//  档案, 对应 CoreHaptics transient 事件的 intensity /
//  sharpness 两个参数。预设 弱/适中/强 是盘面上三个落点,
//  拖动圆点即自定义。存 App Group 共享 UserDefaults
//  (UserDefaults.hamster.qiziHaptic*), 主 App 偏好设置写、
//  键盘进程按键时读; 未设置 (nil) 时键盘完全回落原有
//  震动强度档位 (HapticIntensity), 老用户手感不变。
//

import CoreHaptics
import Foundation
import HamsterKit

/// 触感预设: 弱/适中/强是固定落点, 自定义是用户在
/// 2D 盘上拖出的任意位置。
public enum QiziHapticPreset: String, CaseIterable {
  case weak
  case medium
  case strong
  case custom

  public var title: String {
    switch self {
    case .weak: return "弱"
    case .medium: return "适中"
    case .strong: return "强"
    case .custom: return "自定义"
    }
  }

  /// 预设落点 (强度, 锐度), 均 0~1。弱档偏清脆:
  /// 轻而脆是打字最不累的手感; 强档锐度收一点,
  /// 免得又重又尖像敲玻璃。自定义无固定落点。
  public var point: (intensity: Double, sharpness: Double)? {
    switch self {
    case .weak: return (0.35, 0.65)
    case .medium: return (0.60, 0.50)
    case .strong: return (0.90, 0.42)
    case .custom: return nil
    }
  }
}

/// 一份已保存的触感档案。
public struct QiziHapticProfile: Equatable {
  public var intensity: Double
  public var sharpness: Double
  public var preset: QiziHapticPreset

  public init(intensity: Double, sharpness: Double, preset: QiziHapticPreset) {
    self.intensity = min(1, max(0, intensity))
    self.sharpness = min(1, max(0, sharpness))
    self.preset = preset
  }

  /// 当前保存的档案; 从未设置过返回 nil (回落档位)。
  /// 每键都读三次 App Group defaults (跨进程 cfprefsd)
  /// 是触感设置后键盘发卡的嫌疑之一: 2 秒内复用缓存,
  /// 设置页改完最多 2 秒后键盘跟上, 按键路径零 IPC。
  /// save/clear 立即失效缓存 (同进程预览立刻生效)。
  private static let cacheLock = NSLock()
  private static var cached: (profile: QiziHapticProfile?, at: TimeInterval)?

  public static var current: QiziHapticProfile? {
    let now = ProcessInfo.processInfo.systemUptime
    cacheLock.lock()
    if let cached, now - cached.at < 2 {
      let profile = cached.profile
      cacheLock.unlock()
      return profile
    }
    cacheLock.unlock()
    let defaults = UserDefaults.hamster
    let profile: QiziHapticProfile?
    if let intensity = defaults.qiziHapticIntensity,
       let sharpness = defaults.qiziHapticSharpness {
      let preset = defaults.qiziHapticPreset
        .flatMap(QiziHapticPreset.init(rawValue:)) ?? .custom
      profile = QiziHapticProfile(
        intensity: intensity, sharpness: sharpness, preset: preset)
    } else {
      profile = nil
    }
    cacheLock.lock()
    cached = (profile, now)
    cacheLock.unlock()
    return profile
  }

  static func invalidateCache() {
    cacheLock.lock()
    cached = nil
    cacheLock.unlock()
  }

  public func save() {
    let defaults = UserDefaults.hamster
    defaults.qiziHapticIntensity = intensity
    defaults.qiziHapticSharpness = sharpness
    defaults.qiziHapticPreset = preset.rawValue
    Self.invalidateCache()
  }

  /// 清除档案, 回到震动强度档位。
  public static func clear() {
    let defaults = UserDefaults.hamster
    defaults.qiziHapticIntensity = nil
    defaults.qiziHapticSharpness = nil
    defaults.qiziHapticPreset = nil
    invalidateCache()
  }

  /// 按本档案震一下。CoreHaptics 不可用 (无完全访问/
  /// 设备不支持/引擎起不来) 返回 false, 调用方回落
  /// 原有 generator, 不静默丢震动。
  @discardableResult
  public func play() -> Bool {
    QiziHapticPlayer.shared.play(intensity: intensity, sharpness: sharpness)
  }
}

/// CoreHaptics 播放器: 引擎懒创建并常驻。播放全部在
/// 后台串行队列, 主线程只入队就走——旧实现每键在主线程
/// 同步造 pattern/player, 引擎被系统停掉后每键还同步
/// 重试 engine.start(), 这正是「在触感设置里点几下后
/// 键盘卡得厉害」的根源: 一旦存了档案, 每键都走这条
/// 同步路。现在: 入队即返回 true; 队列里合并积压 (只
/// 播最新一发, 旧的丢弃, 不排队补震); 引擎启动/播放
/// 失败后退避 5 秒, 退避期内 play() 直接返回 false,
/// 调用方回落系统 generator, 不再每键重试堵主线程。
final class QiziHapticPlayer {
  static let shared = QiziHapticPlayer()

  private let queue = DispatchQueue(
    label: "qizi.haptics", qos: .userInteractive)
  private var engine: CHHapticEngine?
  private var engineRunning = false
  /// 失败退避截止 (systemUptime); 只在 queue 上写,
  /// play() 入口读它决定回落, 用锁护一下。
  private let stateLock = NSLock()
  private var backoffUntil: TimeInterval = 0
  /// 待播的最新一发 (合并积压); queue 上访问。
  private var pending: (intensity: Double, sharpness: Double)?
  private var drainScheduled = false

  private init() {}

  func play(intensity: Double, sharpness: Double) -> Bool {
    guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
      return false
    }
    stateLock.lock()
    let backingOff =
      ProcessInfo.processInfo.systemUptime < backoffUntil
    stateLock.unlock()
    if backingOff { return false }
    queue.async { [weak self] in
      guard let self else { return }
      pending = (intensity, sharpness)
      guard !drainScheduled else { return }
      drainScheduled = true
      drain()
    }
    return true
  }

  /// 只在 queue 上跑: 取最新一发播, 播完若又有新的再播。
  private func drain() {
    while let next = pending {
      pending = nil
      playNow(intensity: next.intensity, sharpness: next.sharpness)
    }
    drainScheduled = false
  }

  private func playNow(intensity: Double, sharpness: Double) {
    do {
      let engine = try preparedEngine()
      let event = CHHapticEvent(
        eventType: .hapticTransient,
        parameters: [
          CHHapticEventParameter(
            parameterID: .hapticIntensity, value: Float(intensity)),
          CHHapticEventParameter(
            parameterID: .hapticSharpness, value: Float(sharpness)),
        ],
        relativeTime: 0)
      let pattern = try CHHapticPattern(events: [event], parameters: [])
      let player = try engine.makePlayer(with: pattern)
      try player.start(atTime: CHHapticTimeImmediate)
    } catch {
      engineRunning = false
      stateLock.lock()
      backoffUntil = ProcessInfo.processInfo.systemUptime + 5
      stateLock.unlock()
    }
  }

  private func preparedEngine() throws -> CHHapticEngine {
    if let engine, engineRunning {
      return engine
    }
    let engine: CHHapticEngine
    if let existing = self.engine {
      engine = existing
    } else {
      engine = try CHHapticEngine()
      engine.playsHapticsOnly = true
      engine.stoppedHandler = { [weak self] _ in
        self?.queue.async { self?.engineRunning = false }
      }
      engine.resetHandler = { [weak self] in
        self?.queue.async { self?.engineRunning = false }
      }
      self.engine = engine
    }
    try engine.start()
    engineRunning = true
    return engine
  }
}
