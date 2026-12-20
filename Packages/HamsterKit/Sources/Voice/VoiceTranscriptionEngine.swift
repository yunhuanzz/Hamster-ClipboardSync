//
//  VoiceTranscriptionEngine.swift
//  HamsterKit
//
//  语音转写引擎的统一接口: 采集层只产出 16kHz/16bit/单声道 PCM,
//  引擎负责把 PCM 变成文本。Apple 离线引擎在 HamsterKeyboardKit
//  (依赖 Speech 框架), 豆包流式客户端在本目录 (只依赖 Foundation,
//  设置页的「测试连接」也要用)。
//

import Foundation

/// 引擎回调。全部在主线程调用 (实现方负责切回主线程)。
public struct VoiceEngineCallbacks {
  /// 实时转写预览 (整段当前文本, 不是增量)。
  public var onPartial: (String) -> Void
  /// 引擎出错 (建连失败/鉴权失败/识别中断)。调用后引擎停止。
  public var onError: (String) -> Void

  public init(onPartial: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
    self.onPartial = onPartial
    self.onError = onError
  }
}

/// 一次听写的转写引擎。生命周期: start → appendPCM* → finish/cancel。
public protocol VoiceTranscriptionEngine: AnyObject {
  /// 开始一次听写。失败通过 callbacks.onError 报告, 不抛错。
  func start(callbacks: VoiceEngineCallbacks)
  /// 喂入一块 16kHz/16bit/单声道 PCM (小端)。
  func appendPCM(_ data: Data)
  /// 结束并等待最终文本。completion 在主线程调用, 参数为最终转写
  /// (可能为空串 = 没识别到内容)。实现方必须保证 completion 一定
  /// 被调用 (含超时兜底), 键盘不能卡在听写态。
  func finish(completion: @escaping (String) -> Void)
  /// 取消本次听写, 丢弃结果, 不回调 completion。
  func cancel()
}
