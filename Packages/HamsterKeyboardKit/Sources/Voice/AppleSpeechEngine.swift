//
//  AppleSpeechEngine.swift
//  HamsterKeyboardKit
//
//  Apple 离线语音识别: SFSpeechRecognizer (zh-CN) +
//  SFSpeechAudioBufferRecognitionRequest, 喂采集层来的 16kHz PCM。
//  requiresOnDeviceRecognition = true: 音频不出设备 (设备支持时)。
//  若该设备/语言不支持离线识别, 如实报错并指路豆包, 不偷偷走云端
//  (本地化是已定决策, 不能静默把音频发给 Apple 服务器)。
//
//  权限: 语音识别授权在主 App 里申请 (扩展弹不了系统授权框),
//  扩展读已有授权状态; 未授权时报错指路设置页。
//  单次识别约 1 分钟上限, 上层 55 秒自动收尾。
//

import AVFoundation
import Foundation
import HamsterKit
import OSLog
import Speech

final class AppleSpeechEngine: VoiceTranscriptionEngine {
  private var recognizer: SFSpeechRecognizer?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var callbacks: VoiceEngineCallbacks?
  private var latestText = ""
  private var finishCompletion: ((String) -> Void)?
  private var finishTimeout: DispatchWorkItem?
  private var isFinished = false
  private var audioFormat: AVAudioFormat?

  func start(callbacks: VoiceEngineCallbacks) {
    self.callbacks = callbacks

    guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
      callbacks.onError("语音识别权限未开启，请到栖字设置「语音输入」里授权")
      return
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")) else {
      callbacks.onError("此设备不支持中文语音识别，可改用豆包引擎")
      return
    }
    guard recognizer.isAvailable else {
      callbacks.onError("Apple 语音识别暂时不可用，请稍后再试")
      return
    }
    guard recognizer.supportsOnDeviceRecognition else {
      callbacks.onError("此设备不支持 Apple 离线识别（音频不出设备的要求无法满足），可改用豆包引擎")
      return
    }
    self.recognizer = recognizer

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    // 听写场景: 加标点 (iOS 16+ 才有此属性, 旧系统忽略)。
    if #available(iOS 16.0, *) {
      request.addsPunctuation = true
    }
    self.request = request
    audioFormat = AVAudioFormat(
      commonFormat: .pcmFormatInt16,
      sampleRate: WebAudioCapture.sampleRate,
      channels: 1,
      interleaved: true)

    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      DispatchQueue.main.async {
        guard let self, !self.isFinished else { return }
        if let result {
          self.latestText = result.bestTranscription.formattedString
          self.callbacks?.onPartial(self.latestText)
          if result.isFinal {
            self.completeFinish()
            return
          }
        }
        if let error {
          // 已松手等最终结果时的错误: 有文本就用文本收尾。
          if self.finishCompletion != nil {
            if self.latestText.isEmpty {
              self.callbacks?.onError("Apple 识别出错：\(error.localizedDescription)")
            }
            self.completeFinish()
          } else {
            Logger.statistics.error("apple speech error: \(error.localizedDescription)")
            self.isFinished = true
            self.callbacks?.onError("Apple 识别中断：\(error.localizedDescription)")
            self.tearDown()
          }
        }
      }
    }
  }

  func appendPCM(_ data: Data) {
    guard !isFinished, let request, let format = audioFormat, !data.isEmpty else { return }
    let frameCount = AVAudioFrameCount(data.count / MemoryLayout<Int16>.size)
    guard frameCount > 0,
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)
    else { return }
    buffer.frameLength = frameCount
    if let channel = buffer.int16ChannelData {
      data.withUnsafeBytes { raw in
        if let base = raw.baseAddress {
          memcpy(channel[0], base, Int(frameCount) * MemoryLayout<Int16>.size)
        }
      }
    }
    request.append(buffer)
  }

  func finish(completion: @escaping (String) -> Void) {
    guard !isFinished else {
      completion(latestText)
      return
    }
    finishCompletion = completion
    request?.endAudio()
    // 最终结果迟迟不来时兜底 (含任务根本没建起来的情况):
    // 3 秒后用已有文本收尾, 键盘不卡听写态。
    let timeout = DispatchWorkItem { [weak self] in
      self?.completeFinish()
    }
    finishTimeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
  }

  func cancel() {
    isFinished = true
    finishTimeout?.cancel()
    finishTimeout = nil
    finishCompletion = nil
    callbacks = nil
    tearDown()
  }

  private func completeFinish() {
    guard let completion = finishCompletion else { return }
    finishCompletion = nil
    finishTimeout?.cancel()
    finishTimeout = nil
    isFinished = true
    let text = latestText
    tearDown()
    completion(text)
  }

  private func tearDown() {
    task?.cancel()
    task = nil
    request = nil
    recognizer = nil
  }
}
