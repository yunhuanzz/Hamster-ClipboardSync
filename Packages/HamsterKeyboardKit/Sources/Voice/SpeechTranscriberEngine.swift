//
//  SpeechTranscriberEngine.swift
//  HamsterKeyboardKit
//
//  Apple 新版离线引擎 SpeechTranscriber (iOS 26+, 学 GistFlow
//  的预下载+回退经典): 模型在主 App 设置页预下载
//  (AssetInventory), 键盘只在模型已就绪时用它, 未下载/
//  不支持由调用方回退经典 SFSpeechRecognizer, 不在听写中
//  触发下载。音频全程不出设备。
//  极速实时出字开 = .progressiveTranscription (volatile
//  实时预览), 关 = .transcription (偏稳定)。
//  结果经 VoiceTranscriptAccumulator 累积 (volatile 替换
//  当前段, final 定稿), 与经典/豆包同口径去重。
//

import AVFoundation
import Foundation
import HamsterKit
import OSLog
import Speech

@available(iOS 26.0, *)
final class SpeechTranscriberEngine: VoiceTranscriptionEngine {
  private var callbacks: VoiceEngineCallbacks?
  private var accumulator = VoiceTranscriptAccumulator()
  private var analyzer: SpeechAnalyzer?
  private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
  private var resultsTask: Task<Void, Never>?
  private var converter: AVAudioConverter?
  private var targetFormat: AVAudioFormat?
  private var pendingPCM: [Data] = []
  private var isReady = false
  private var isFinished = false
  private var finishCompletion: ((String) -> Void)?

  private var sourceFormat: AVAudioFormat? {
    AVAudioFormat(
      commonFormat: .pcmFormatInt16,
      sampleRate: WebAudioCapture.sampleRate,
      channels: 1,
      interleaved: true)
  }

  func start(callbacks: VoiceEngineCallbacks) {
    self.callbacks = callbacks
    guard SpeechTranscriber.isAvailable else {
      callbacks.onError("此设备不支持新版离线引擎，请在设置里关闭预下载改用经典引擎")
      return
    }
    Task { @MainActor [weak self] in
      guard let self, !self.isFinished else { return }
      do {
        guard let locale = await SpeechTranscriber.supportedLocale(
          equivalentTo: Locale(identifier: "zh_CN")) else {
          self.callbacks?.onError("新版离线引擎不支持中文，请改用经典引擎")
          return
        }
        let preset: SpeechTranscriber.Preset = VoiceSettings.fastRealtime
          ? .progressiveTranscription : .transcription
        let transcriber = SpeechTranscriber(locale: locale, preset: preset)
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(where: {
          $0.identifier(.bcp47) == locale.identifier(.bcp47)
        }) else {
          // 模型被系统回收/未下载完: 如实报错指路, 不假装能用。
          VoiceSettings.transcriberModelReady = false
          self.callbacks?.onError("新版离线模型未下载，请到栖字设置「语音输入」里预下载，或改用经典引擎")
          return
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(
          compatibleWith: [transcriber]) else {
          self.callbacks?.onError("新版离线引擎音频格式不可用，请改用经典引擎")
          return
        }
        self.targetFormat = format
        if let source = self.sourceFormat, source != format {
          self.converter = AVAudioConverter(from: source, to: format)
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        self.inputContinuation = continuation
        self.resultsTask = Task { @MainActor [weak self] in
          do {
            for try await result in transcriber.results {
              guard let self, !self.isFinished else { return }
              let text = String(result.text.characters)
              if result.isFinal {
                self.accumulator.finalizeSegment(text)
              } else {
                self.accumulator.updatePartial(text)
              }
              self.callbacks?.onPartial(self.accumulator.displayText)
            }
          } catch {
            Logger.statistics.error("speech transcriber results error: \(error.localizedDescription)")
          }
          self?.completeFinishIfWaiting()
        }
        try await analyzer.start(inputSequence: stream)
        self.isReady = true
        let buffered = self.pendingPCM
        self.pendingPCM.removeAll()
        for chunk in buffered { self.appendPCM(chunk) }
        if self.finishCompletion != nil { self.finishAnalyzer() }
      } catch {
        guard !self.isFinished else { return }
        self.callbacks?.onError("新版离线引擎启动失败，请改用经典引擎")
      }
    }
  }

  func appendPCM(_ data: Data) {
    guard !isFinished, !data.isEmpty else { return }
    guard isReady, let continuation = inputContinuation,
          let source = sourceFormat, let target = targetFormat else {
      if pendingPCM.count < 200 { pendingPCM.append(data) }
      return
    }
    let frameCount = AVAudioFrameCount(data.count / MemoryLayout<Int16>.size)
    guard frameCount > 0,
          let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frameCount)
    else { return }
    buffer.frameLength = frameCount
    if let channel = buffer.int16ChannelData {
      data.withUnsafeBytes { raw in
        if let base = raw.baseAddress {
          memcpy(channel[0], base, Int(frameCount) * MemoryLayout<Int16>.size)
        }
      }
    }
    guard let converter else {
      continuation.yield(AnalyzerInput(buffer: buffer))
      return
    }
    let capacity = AVAudioFrameCount(
      (Double(frameCount) * target.sampleRate / source.sampleRate).rounded(.up)) + 16
    guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)
    else { return }
    var supplied = false
    var error: NSError?
    converter.convert(to: output, error: &error) { _, status in
      if supplied {
        status.pointee = .noDataNow
        return nil
      }
      supplied = true
      status.pointee = .haveData
      return buffer
    }
    if error == nil, output.frameLength > 0 {
      continuation.yield(AnalyzerInput(buffer: output))
    }
  }

  func finish(completion: @escaping (String) -> Void) {
    guard !isFinished else {
      completion(accumulator.displayText)
      return
    }
    finishCompletion = completion
    if isReady {
      finishAnalyzer()
    }
    // 兜底: 分析器迟迟不收尾也不能卡住键盘。
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      self?.completeFinishIfWaiting()
    }
  }

  private func finishAnalyzer() {
    inputContinuation?.finish()
    inputContinuation = nil
    let analyzer = self.analyzer
    Task {
      try? await analyzer?.finalizeAndFinishThroughEndOfInput()
    }
  }

  private func completeFinishIfWaiting() {
    guard let completion = finishCompletion else { return }
    finishCompletion = nil
    isFinished = true
    accumulator.finalizeCurrentSegment()
    let text = accumulator.displayText
    resultsTask?.cancel()
    completion(text)
  }

  func cancel() {
    isFinished = true
    finishCompletion = nil
    callbacks = nil
    inputContinuation?.finish()
    inputContinuation = nil
    resultsTask?.cancel()
    let analyzer = self.analyzer
    Task { await analyzer?.cancelAndFinishNow() }
    accumulator.reset()
  }
}
