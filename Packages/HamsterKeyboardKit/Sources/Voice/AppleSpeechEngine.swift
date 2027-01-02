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
//  停顿翻段 (build-120 用户视频): 说一句、停顿、再说一句时,
//  离线识别会把 bestTranscription 重置为新一段 (或 isFinal /
//  1110 没说话结束任务)。文本因此全部经
//  VoiceTranscriptAccumulator 累积: 已定稿段落永不覆盖,
//  partial 重置被识别为新段落; 任务结束而手指还按着时立刻
//  重启新任务接下一段, 重启间隙的音频先缓存再补喂。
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
  private var accumulator = VoiceTranscriptAccumulator()
  private var finishCompletion: ((String) -> Void)?
  private var finishTimeout: DispatchWorkItem?
  private var restartWorkItem: DispatchWorkItem?
  private var isFinished = false
  private var audioFormat: AVAudioFormat?
  /// 任务代次: 重启/取消后旧任务的回调一律忽略 (cancel 本身
  /// 也会触发一次 error 回调, 不能误当新任务出错)。
  private var taskGeneration = 0
  private var lastTaskStartDate: Date?
  /// 连续失败 (期间无任何识别结果) 次数, 有结果清零; 超限
  /// 后不再重启, 保住已累积文本等松手上屏。
  private var consecutiveFailureCount = 0
  private var isEngineDead = false
  /// 重启间隙到达的 PCM 先缓存, 新任务建好后补喂, 免得停顿
  /// 后开口的头几个字落在间隙里。上限约 2 秒, 超出丢最旧。
  /// 个人词表上下文 (常用语+记忆词): start 时算一次, 每个
  /// 识别任务都带上, 同音词优先往用户自己的词上靠。
  private var contextualStrings: [String] = []
  private var pendingPCM: [Data] = []
  private var pendingPCMBytes = 0
  private let pendingPCMLimit = 16_000 * 2 * 2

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
    contextualStrings = Self.personalContextualStrings()
    audioFormat = AVAudioFormat(
      commonFormat: .pcmFormatInt16,
      sampleRate: WebAudioCapture.sampleRate,
      channels: 1,
      interleaved: true)
    startTask()
  }

  /// 个人词表: 常用语优先, 其次按次数降序的记忆词 (2~8 字),
  /// 去重封顶 100 条 (Apple 建议上限)。只在本地喂给离线
  /// 识别器, 不出设备。局限: contextualStrings 是软提示,
  /// 不是硬词典, 生僻专名仍可能识别错; 豆包路径无此接口。
  private static func personalContextualStrings() -> [String] {
    var result: [String] = []
    var seen: Set<String> = []
    func add(_ word: String) {
      let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
      guard trimmed.count >= 2, trimmed.count <= 20,
            !seen.contains(trimmed), result.count < 100 else { return }
      seen.insert(trimmed)
      result.append(trimmed)
    }
    for word in VoiceSettings.hotwords { add(word) }
    for phrase in UserDefaults.hamster.commonPhrases { add(phrase) }
    for entry in LearnedWordJournal.load().sorted(by: { $0.count > $1.count }) {
      add(entry.word)
    }
    return result
  }

  func appendPCM(_ data: Data) {
    guard !isFinished, !isEngineDead, !data.isEmpty else { return }
    guard request != nil else {
      // 任务重启间隙: 先缓存, 新任务建好后补喂。
      pendingPCM.append(data)
      pendingPCMBytes += data.count
      while pendingPCMBytes > pendingPCMLimit, !pendingPCM.isEmpty {
        pendingPCMBytes -= pendingPCM.removeFirst().count
      }
      return
    }
    appendToRequest(data)
  }

  func finish(completion: @escaping (String) -> Void) {
    guard !isFinished else {
      completion(accumulator.displayText)
      return
    }
    finishCompletion = completion
    restartWorkItem?.cancel()
    restartWorkItem = nil
    guard let request, task != nil else {
      // 任务正处重启间隙或已放弃重启: 已累积文本即最终文本,
      // 不必等超时兜底。
      completeFinish()
      return
    }
    request.endAudio()
    // 最终结果迟迟不来时兜底: 3 秒后用已累积文本收尾,
    // 键盘不卡听写态。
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
    restartWorkItem?.cancel()
    restartWorkItem = nil
    finishCompletion = nil
    callbacks = nil
    accumulator.reset()
    tearDown()
  }

  // MARK: - 识别任务 (一段一个任务, 停顿翻段就重启)

  private func startTask() {
    guard !isFinished, finishCompletion == nil, let recognizer else { return }
    restartWorkItem?.cancel()
    restartWorkItem = nil
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    if !contextualStrings.isEmpty {
      request.contextualStrings = contextualStrings
    }
    // 听写场景: 加标点 (iOS 16+ 才有此属性, 旧系统忽略)。
    if #available(iOS 16.0, *) {
      request.addsPunctuation = true
    }
    self.request = request
    lastTaskStartDate = Date()
    taskGeneration += 1
    let generation = taskGeneration
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      DispatchQueue.main.async {
        guard let self, generation == self.taskGeneration, !self.isFinished else { return }
        self.handle(result: result, error: error)
      }
    }
    // 补喂重启间隙缓存的音频。
    let buffered = pendingPCM
    pendingPCM.removeAll()
    pendingPCMBytes = 0
    for chunk in buffered {
      appendToRequest(chunk)
    }
  }

  private func restartTask() {
    tearDownTask()
    guard !isFinished, finishCompletion == nil else { return }
    // 节流: 任务刚建就结束/出错时别紧贴着重建打转 (如持续
    // 静默时 1110 反复触发); 间隙音频进 pendingPCM, 不丢字。
    let minimumInterval: TimeInterval = 0.8
    let elapsed = lastTaskStartDate.map { Date().timeIntervalSince($0) } ?? minimumInterval
    if elapsed >= minimumInterval {
      startTask()
    } else {
      restartWorkItem?.cancel()
      let workItem = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.restartWorkItem = nil
        self.startTask()
      }
      restartWorkItem = workItem
      DispatchQueue.main.asyncAfter(
        deadline: .now() + (minimumInterval - elapsed), execute: workItem)
    }
  }

  private func handle(result: SFSpeechRecognitionResult?, error: Error?) {
    if let result {
      let text = result.bestTranscription.formattedString
      if !text.isEmpty {
        consecutiveFailureCount = 0
      }
      // partial 重置 (停顿翻段) 由累积器识别: 旧段定稿保留,
      // 预览永远是已定稿 + 当前段。
      accumulator.updatePartial(text)
      callbacks?.onPartial(accumulator.displayText)
      if result.isFinal {
        accumulator.finalizeCurrentSegment()
        callbacks?.onPartial(accumulator.displayText)
        if finishCompletion != nil {
          completeFinish()
        } else {
          // 还按着: 这一段定稿了, 开新任务接下一段。
          restartTask()
        }
        return
      }
    }
    guard let error else { return }
    // 「没说话」不是错误 (build-112 反馈: 长按空格没出声
    // 弹 "Apple 识别出错：No speech detected" 黑胶囊)。
    // kAFAssistantErrorDomain 1110 即 No speech detected;
    // 再按描述兜底认中英文说法。
    let nsError = error as NSError
    let isNoSpeech = (nsError.domain == "kAFAssistantErrorDomain"
      && nsError.code == 1110)
      || error.localizedDescription.localizedCaseInsensitiveContains("no speech")
      || error.localizedDescription.contains("未检测到语音")
      || error.localizedDescription.contains("没有检测到语音")

    if finishCompletion != nil {
      // 已松手等最终结果: 有已累积文本就用文本收尾; 完全
      // 没文本且不是「没说话」才报错, 没说话静默返回。
      if !isNoSpeech, accumulator.isEmpty {
        Logger.statistics.error("apple speech error: \(error.localizedDescription)")
        callbacks?.onError("识别出错，请重试")
      }
      completeFinish()
      return
    }

    // 还按着时任务出错 (含停顿太久的 1110): 当前段定稿
    // 保住, 重启任务继续听。绝不因一次停顿丢掉前文, 也
    // 不弹错误打断按压。
    accumulator.finalizeCurrentSegment()
    callbacks?.onPartial(accumulator.displayText)
    if isNoSpeech {
      Logger.statistics.info("apple speech: no speech, restarting task, accumulated kept")
      restartTask()
      return
    }
    consecutiveFailureCount += 1
    Logger.statistics.error("apple speech error: \(error.localizedDescription)")
    if consecutiveFailureCount < 3 {
      restartTask()
    } else if accumulator.isEmpty {
      isFinished = true
      callbacks?.onError("识别中断，请重试")
      tearDown()
    } else {
      // 重启多次仍失败: 保住已累积文本, 松手时照常上屏,
      // 不把已说的话连同错误一起丢掉。
      isEngineDead = true
      tearDownTask()
    }
  }

  private func appendToRequest(_ data: Data) {
    guard let request, let format = audioFormat, !data.isEmpty else { return }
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

  private func completeFinish() {
    guard let completion = finishCompletion else { return }
    finishCompletion = nil
    finishTimeout?.cancel()
    finishTimeout = nil
    restartWorkItem?.cancel()
    restartWorkItem = nil
    isFinished = true
    let text = accumulator.displayText
    tearDown()
    completion(text)
  }

  private func tearDownTask() {
    // 先升代次再 cancel: cancel 触发的回调会被代次挡掉。
    taskGeneration += 1
    let oldTask = task
    task = nil
    request = nil
    oldTask?.cancel()
  }

  private func tearDown() {
    tearDownTask()
    recognizer = nil
    pendingPCM.removeAll()
    pendingPCMBytes = 0
  }
}
