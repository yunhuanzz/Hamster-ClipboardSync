//
//  TouchBiasStore.swift
//  HamsterKit
//
//  触点感知采集 (2026-12-22 用户要求, 智能纠错常开后常采):
//  记录每次字母/数字键按下的触点在键面内的归一化偏移
//  (dx, dy ∈ [-0.5, 0.5], 0 = 键中心, dx>0 = 偏右)。
//  用途: 纠错候选重排时, 触点偏向哪侧, 那侧邻键的纠错
//  候选更可信 (参考 DeepKey 触点感知纠错的原则, 自行实现)。
//  本版先采集 + 暴露序列给重排层; 序列与组字输入对齐靠
//  调用方按输入长度截取尾部。纯内存, 不落盘不进统计导出
//  (触点是瞬时信号, 无留存价值)。
//

import Foundation

public enum TouchBiasStore {
  public struct Touch: Equatable {
    public let character: String
    /// 水平偏移: -0.5 左缘, 0 中心, 0.5 右缘。
    public let dx: Double
    /// 垂直偏移: -0.5 上缘, 0 中心, 0.5 下缘。
    public let dy: Double
  }

  private static let lock = NSLock()
  private static var touches: [Touch] = []
  private static let capacity = 64

  public static func record(character: String, dx: Double, dy: Double) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    // 智能纠错常开 (2026-12-27 去容错开关): 触点采样常开,
    // 按键路径一次记录, 冻结期短路逻辑不动。
    lock.lock()
    defer { lock.unlock() }
    touches.append(Touch(character: character,
                         dx: min(0.5, max(-0.5, dx)),
                         dy: min(0.5, max(-0.5, dy))))
    if touches.count > capacity {
      touches.removeFirst(touches.count - capacity)
    }
  }

  /// 退格时弹出最后一个触点, 保持与组字输入大致对齐。
  public static func popLast() {
    lock.lock()
    defer { lock.unlock() }
    if !touches.isEmpty { touches.removeLast() }
  }

  public static func reset() {
    lock.lock()
    defer { lock.unlock() }
    touches.removeAll()
  }

  /// 最近 count 次触点 (旧 -> 新), 不足时返回全部。
  public static func recent(_ count: Int) -> [Touch] {
    lock.lock()
    defer { lock.unlock() }
    return Array(touches.suffix(count))
  }
}
