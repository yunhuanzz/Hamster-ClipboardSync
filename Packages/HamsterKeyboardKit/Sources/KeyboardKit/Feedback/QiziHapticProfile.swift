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
  public static var current: QiziHapticProfile? {
    let defaults = UserDefaults.hamster
    guard let intensity = defaults.qiziHapticIntensity,
          let sharpness = defaults.qiziHapticSharpness
    else { return nil }
    let preset = defaults.qiziHapticPreset
      .flatMap(QiziHapticPreset.init(rawValue:)) ?? .custom
    return QiziHapticProfile(
      intensity: intensity, sharpness: sharpness, preset: preset)
  }

  public func save() {
    let defaults = UserDefaults.hamster
    defaults.qiziHapticIntensity = intensity
    defaults.qiziHapticSharpness = sharpness
    defaults.qiziHapticPreset = preset.rawValue
  }

  /// 清除档案, 回到震动强度档位。
  public static func clear() {
    let defaults = UserDefaults.hamster
    defaults.qiziHapticIntensity = nil
    defaults.qiziHapticSharpness = nil
    defaults.qiziHapticPreset = nil
  }

  /// 按本档案震一下。CoreHaptics 不可用 (无完全访问/
  /// 设备不支持/引擎起不来) 返回 false, 调用方回落
  /// 原有 generator, 不静默丢震动。
  @discardableResult
  public func play() -> Bool {
    QiziHapticPlayer.shared.play(intensity: intensity, sharpness: sharpness)
  }
}

/// CoreHaptics 播放器: 引擎懒创建并常驻 (键盘进程里
/// 每键新建引擎会迟到), 每次按键只造一个 transient
/// 事件的 pattern。引擎被系统停掉 (切后台/音频会话)
/// 时下次播放自动重启; 任何一步失败都返回 false。
final class QiziHapticPlayer {
  static let shared = QiziHapticPlayer()

  private var engine: CHHapticEngine?
  private var engineRunning = false

  private init() {}

  func play(intensity: Double, sharpness: Double) -> Bool {
    guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
      return false
    }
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
      return true
    } catch {
      engineRunning = false
      return false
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
        self?.engineRunning = false
      }
      engine.resetHandler = { [weak self] in
        self?.engineRunning = false
      }
      self.engine = engine
    }
    try engine.start()
    engineRunning = true
    return engine
  }
}
