//
//  DoubaoASRClient.swift
//  HamsterKit
//
//  豆包流式语音识别 (火山引擎大模型 ASR) WebSocket 客户端。
//
//  接口 (2026-12 查官方文档确认):
//  - 双向流式: wss://openspeech.bytedance.com/api/v3/sauc/bigmodel
//  - 鉴权头: 新版控制台 X-Api-Key; 旧版控制台 X-Api-App-Key (App ID)
//    + X-Api-Access-Key (Access Token)。另需 X-Api-Resource-Id
//    (模型版本) 与 X-Api-Connect-Id (UUID, 追踪用)。
//  - 二进制协议: 4 字节头 + [可选序号 int32 BE] + payload 长度
//    uint32 BE + payload。
//      byte0: 协议版本(0001) << 4 | 头长(0001 = 4 字节)
//      byte1: 消息类型 << 4 | flags
//             类型: 0x1 FullClientRequest / 0x2 AudioOnlyClient /
//                   0x9 FullServerResponse / 0xF Error
//             flags: 0 无序号 / 1 正序号 / 2 最后一包(无序号) /
//                    3 负序号(最后一包)
//      byte2: 序列化 << 4 | 压缩 (JSON=1, raw=0; 无压缩=0, gzip=1)
//      byte3: 保留 0
//  - 首帧 FullClientRequest (JSON): audio 格式 + request 选项。
//    之后 AudioOnlyClient 帧流 PCM, 最后一帧 flags=2。
//  - 服务端 FullServerResponse (JSON): result.text 为当前整段文本,
//    flags 带最后一包标记 (2/3) 时为最终结果。Error 帧:
//    头 + 错误码 int32 BE + payload 长度 + JSON。
//
//  停顿翻段: result.utterances 里 definite=true 的句子逐句
//  定稿累积 (按 start_time 去重, 累积式重报不重复), 未定稿
//  句作当前段; 无 utterances 时 result.text 经累积器处理
//  (累积式剥前缀 / 翻段式重置判定)。连接在按住期间断开或
//  服务端提前给最终帧时自动重连, 已累积文本永不丢弃。
//  本实现用无压缩 (compression=0), 省掉 gzip 依赖; 服务端接受。
//  音频 16kHz/16bit/单声道 PCM, 与采集层输出一致。
//  注意: 音频会发往火山引擎服务器, 设置页已明示; 凭据只进请求头,
//  不进日志。
//

import Foundation
import OSLog

public final class DoubaoASRClient: NSObject, VoiceTranscriptionEngine {
  public static let endpoint = URL(string: "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel")!

  private let credentials: DoubaoCredentials
  private let resource: DoubaoResource

  private var session: URLSession?
  private var task: URLSessionWebSocketTask?
  private var callbacks: VoiceEngineCallbacks?
  private var accumulator = VoiceTranscriptAccumulator()
  /// 已定稿 utterance 的 start_time 集合: 累积式返回会重报
  /// 已定稿句, 靠它去重。重连是新会话、start_time 从 0 重
  /// 计, 建连时必须清空。
  private var finalizedUtteranceStarts: Set<Int> = []
  private var finishCompletion: ((String) -> Void)?
  private var finishTimeout: DispatchWorkItem?
  private var reconnectWorkItem: DispatchWorkItem?
  private var isFinished = false
  private var didSendConfig = false
  /// 连接代次: 重连/取消后旧连接的回调一律忽略。
  private var connectionGeneration = 0
  private var lastConnectionStartDate: Date?
  /// 连续重连 (期间无任何识别结果) 次数, 有结果清零; 超限
  /// 后不再重连, 保住已累积文本等松手上屏。
  private var consecutiveReconnectCount = 0
  private var isConnectionDead = false
  /// 建连完成前到达的 PCM 先缓存, 配置帧发出后再补发 (长按触发后
  /// 麦克风立刻出声, WebSocket 握手要几百毫秒, 不能丢开头)。
  private var pendingPCM: [Data] = []
  private var pendingPCMBytes = 0
  /// 缓存上限约 4 秒 (16kHz*2B*4), 超出丢最旧, 防建连卡死时内存涨。
  private let pendingPCMLimit = 16_000 * 2 * 4

  public init(credentials: DoubaoCredentials, resource: DoubaoResource) {
    self.credentials = credentials
    self.resource = resource
    super.init()
  }

  deinit {
    task?.cancel(with: .goingAway, reason: nil)
    session?.invalidateAndCancel()
  }

  // MARK: - VoiceTranscriptionEngine

  public func start(callbacks: VoiceEngineCallbacks) {
    self.callbacks = callbacks
    guard credentials.isUsable else {
      callbacks.onError("豆包 API Key 未填写，请到栖字设置「语音输入」里填写")
      return
    }
    connect()
  }

  private func connect() {
    guard !isFinished, finishCompletion == nil else { return }
    reconnectWorkItem?.cancel()
    reconnectWorkItem = nil
    finalizedUtteranceStarts.removeAll()
    didSendConfig = false

    var request = URLRequest(url: Self.endpoint)
    request.timeoutInterval = 15
    let apiKey = credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    if !apiKey.isEmpty {
      request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
    } else {
      request.setValue(
        credentials.appID.trimmingCharacters(in: .whitespacesAndNewlines),
        forHTTPHeaderField: "X-Api-App-Key")
      request.setValue(
        credentials.accessToken.trimmingCharacters(in: .whitespacesAndNewlines),
        forHTTPHeaderField: "X-Api-Access-Key")
    }
    request.setValue(resource.rawValue, forHTTPHeaderField: "X-Api-Resource-Id")
    request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Connect-Id")

    let configuration = URLSessionConfiguration.default
    configuration.timeoutIntervalForRequest = 15
    // 键盘扩展内存上限低: 不用缓存, 连接数压到 1。
    configuration.urlCache = nil
    configuration.httpMaximumConnectionsPerHost = 1
    let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    self.session = session
    let task = session.webSocketTask(with: request)
    self.task = task
    lastConnectionStartDate = Date()
    connectionGeneration += 1
    let generation = connectionGeneration
    task.resume()
    receiveLoop(generation: generation)
  }

  public func appendPCM(_ data: Data) {
    guard !isFinished, !isConnectionDead, !data.isEmpty else { return }
    guard didSendConfig else {
      pendingPCM.append(data)
      pendingPCMBytes += data.count
      while pendingPCMBytes > pendingPCMLimit, !pendingPCM.isEmpty {
        pendingPCMBytes -= pendingPCM.removeFirst().count
      }
      return
    }
    sendAudioFrame(data, isLast: false)
  }

  public func finish(completion: @escaping (String) -> Void) {
    guard !isFinished else {
      completion(accumulator.displayText)
      return
    }
    finishCompletion = completion
    reconnectWorkItem?.cancel()
    reconnectWorkItem = nil
    if isConnectionDead || task == nil {
      // 连接已放弃重连, 或正处重连间隙且松手不再重连:
      // 已累积文本即最终文本, 不等超时兜底。
      completeFinish()
      return
    }
    if didSendConfig {
      sendAudioFrame(Data(), isLast: true)
    }
    // 还没建连就松手: 等配置帧发出后补最后一包 (sendConfigFrame 里),
    // 下面的超时兜底保证不会无限等。
    // 服务端最终结果迟迟不来时兜底: 4 秒后用已有文本上屏,
    // 键盘不能卡在听写态。
    let timeout = DispatchWorkItem { [weak self] in
      self?.completeFinish()
    }
    finishTimeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: timeout)
  }

  public func cancel() {
    isFinished = true
    finishTimeout?.cancel()
    finishTimeout = nil
    reconnectWorkItem?.cancel()
    reconnectWorkItem = nil
    finishCompletion = nil
    callbacks = nil
    accumulator.reset()
    finalizedUtteranceStarts.removeAll()
    tearDownConnection()
    pendingPCM.removeAll()
    pendingPCMBytes = 0
  }

  // MARK: - 测试连接 (设置页用)

  /// 只验证建连 + 鉴权 + 配置帧被接受: 发配置帧和一个空的最后一包,
  /// 收到任意服务端响应 (含空结果) 即成功; 收到 Error 帧或握手失败
  /// 即失败并带原因。会产生一次极短的计费会话 (空音频)。
  public static func testConnection(
    credentials: DoubaoCredentials,
    resource: DoubaoResource,
    completion: @escaping (Result<String, Error>) -> Void
  ) {
    let client = DoubaoASRClient(credentials: credentials, resource: resource)
    // 强引用到回调为止, 否则 client 提前释放连接就断了。
    var retained: DoubaoASRClient? = client
    var didComplete = false
    let complete: (Result<String, Error>) -> Void = { result in
      DispatchQueue.main.async {
        guard !didComplete else { return }
        didComplete = true
        retained?.cancel()
        retained = nil
        completion(result)
      }
    }
    client.start(callbacks: VoiceEngineCallbacks(
      onPartial: { _ in complete(.success("连接成功，豆包已接受配置")) },
      onError: { message in
        complete(.failure(NSError(
          domain: "QiziVoice", code: -1,
          userInfo: [NSLocalizedDescriptionKey: message])))
      }))
    // 配置帧发出后立刻发空的最后一包, 促使服务端回最终结果。
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
      client.finish { _ in complete(.success("连接成功，豆包已接受配置")) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
      complete(.failure(NSError(
        domain: "QiziVoice", code: -2,
        userInfo: [NSLocalizedDescriptionKey: "连接超时，请检查网络与 API Key"])))
    }
  }

  // MARK: - 帧编解码

  private func makeFrame(type: UInt8, flags: UInt8, serialization: UInt8, payload: Data) -> Data {
    var frame = Data(capacity: 8 + payload.count)
    frame.append(0x11) // 版本 1, 头长 4 字节
    frame.append((type << 4) | (flags & 0x0F))
    frame.append((serialization << 4) | 0x00) // 无压缩
    frame.append(0x00)
    var size = UInt32(payload.count).bigEndian
    withUnsafeBytes(of: &size) { frame.append(contentsOf: $0) }
    frame.append(payload)
    return frame
  }

  private func sendConfigFrame() {
    let config: [String: Any] = [
      "user": ["uid": "qizi-keyboard"],
      "audio": [
        "format": "pcm",
        "rate": 16_000,
        "bits": 16,
        "channel": 1,
        "language": "zh-CN",
      ],
      "request": [
        "model_name": "bigmodel",
        "enable_itn": true,
        "enable_punc": true,
        "enable_ddc": false,
        "show_utterances": true,
        "result_type": "full",
      ],
    ]
    guard let payload = try? JSONSerialization.data(withJSONObject: config) else { return }
    let frame = makeFrame(type: 0x1, flags: 0, serialization: 1, payload: payload)
    let generation = connectionGeneration
    task?.send(.data(frame)) { [weak self] error in
      guard let self else { return }
      DispatchQueue.main.async {
        guard generation == self.connectionGeneration, !self.isFinished else { return }
        if let error {
          self.handleConnectionLost("豆包连接发送失败：\(error.localizedDescription)")
          return
        }
        self.didSendConfig = true
        let buffered = self.pendingPCM
        self.pendingPCM.removeAll()
        self.pendingPCMBytes = 0
        for chunk in buffered {
          self.sendAudioFrame(chunk, isLast: false)
        }
        // 松手发生在建连期间: 配置帧刚发完就补最后一包。
        if self.finishCompletion != nil {
          self.sendAudioFrame(Data(), isLast: true)
        }
      }
    }
  }

  private func sendAudioFrame(_ pcm: Data, isLast: Bool) {
    let frame = makeFrame(type: 0x2, flags: isLast ? 2 : 0, serialization: 0, payload: pcm)
    let generation = connectionGeneration
    task?.send(.data(frame)) { [weak self] error in
      guard let error else { return }
      DispatchQueue.main.async {
        guard let self, generation == self.connectionGeneration, !self.isFinished else { return }
        self.handleConnectionLost("豆包音频发送失败：\(error.localizedDescription)")
      }
    }
  }

  private func receiveLoop(generation: Int) {
    task?.receive { [weak self] result in
      guard let self else { return }
      DispatchQueue.main.async {
        guard generation == self.connectionGeneration, !self.isFinished else { return }
        switch result {
        case .failure(let error):
          self.handleConnectionLost("豆包连接中断：\(error.localizedDescription)")
        case .success(let message):
          if case .data(let data) = message {
            self.handleServerFrame(data)
          }
          if !self.isFinished, generation == self.connectionGeneration {
            self.receiveLoop(generation: generation)
          }
        }
      }
    }
  }

  private func handleServerFrame(_ data: Data) {
    guard data.count >= 4 else { return }
    let bytes = [UInt8](data)
    let headerSize = Int(bytes[0] & 0x0F) * 4
    let type = bytes[1] >> 4
    let flags = bytes[1] & 0x0F
    var offset = headerSize
    // flags 带序号位 (1/3) 时, 头后跟 int32 BE 序号。
    if flags & 0x01 != 0 {
      offset += 4
    }
    guard data.count >= offset + 4 else { return }

    if type == 0xF {
      // Error 帧: [序号] 错误码 int32 BE + payload 长度 + payload JSON。
      // 上面 offset 已跳过序号; 错误码在长度字段之前。
      // 实际布局: 头 + 错误码(4) + 长度(4) + payload。
      let codeOffset = headerSize
      guard data.count >= codeOffset + 8 else {
        reportFatalError("豆包返回未知错误")
        return
      }
      let code = readInt32BE(bytes, at: codeOffset)
      let size = Int(readUInt32BE(bytes, at: codeOffset + 4))
      let payloadStart = codeOffset + 8
      var detail = ""
      if data.count >= payloadStart + size,
         let object = try? JSONSerialization.jsonObject(
           with: data.subdata(in: payloadStart..<(payloadStart + size))) as? [String: Any] {
        detail = (object["error"] as? String)
          ?? (object["message"] as? String)
          ?? ""
      }
      reportFatalError(detail.isEmpty ? "豆包识别出错（错误码 \(code)）" : "豆包识别出错：\(detail)")
      return
    }

    guard type == 0x9 else { return }
    let size = Int(readUInt32BE(bytes, at: offset))
    let payloadStart = offset + 4
    guard size >= 0, data.count >= payloadStart + size else { return }
    let payload = data.subdata(in: payloadStart..<(payloadStart + size))
    if let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
       let result = object["result"] as? [String: Any] {
      processResult(result)
    }
    // flags 2/3 = 最后一包, 服务端已给最终结果。
    if flags & 0x02 != 0 {
      accumulator.finalizeCurrentSegment()
      callbacks?.onPartial(accumulator.displayText)
      if finishCompletion != nil {
        completeFinish()
      } else {
        // 还按着服务端就结束了会话 (停顿太久被关): 已累积
        // 文本保住, 重连继续听下一段。
        handleConnectionLost("豆包会话已结束")
      }
    }
  }

  private func readUInt32BE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
    (UInt32(bytes[offset]) << 24)
      | (UInt32(bytes[offset + 1]) << 16)
      | (UInt32(bytes[offset + 2]) << 8)
      | UInt32(bytes[offset + 3])
  }

  private func readInt32BE(_ bytes: [UInt8], at offset: Int) -> Int32 {
    Int32(bitPattern: readUInt32BE(bytes, at: offset))
  }

  /// 处理一帧识别结果: utterances 逐句累积优先, 没有时
  /// result.text 经累积器处理。两种返回形态 (累积整段 /
  /// 只剩当前句) 都不会丢前文。
  private func processResult(_ result: [String: Any]) {
    if let utterances = result["utterances"] as? [[String: Any]], !utterances.isEmpty {
      let sorted = utterances.sorted { self.startTime(of: $0) < self.startTime(of: $1) }
      var sawText = false
      for utterance in sorted {
        guard let text = utterance["text"] as? String, !text.isEmpty else { continue }
        sawText = true
        let isDefinite = (utterance["definite"] as? NSNumber)?.boolValue ?? false
        if isDefinite {
          let start = startTime(of: utterance)
          if start >= 0 {
            // 累积式返回会重报已定稿句: 按 start_time 去重。
            guard !finalizedUtteranceStarts.contains(start) else { continue }
            finalizedUtteranceStarts.insert(start)
          } else if accumulator.displayText.hasSuffix(
            text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            // 无 start_time 可去重时, 已定稿尾部重报直接跳过,
            // 宁可漏一句原样重复, 不能整段重复上屏。
            continue
          }
          accumulator.finalizeSegment(text)
        } else {
          accumulator.updatePartial(text)
        }
      }
      if sawText {
        consecutiveReconnectCount = 0
        callbacks?.onPartial(accumulator.displayText)
        return
      }
    }
    if let text = result["text"] as? String {
      if !text.isEmpty {
        consecutiveReconnectCount = 0
      }
      accumulator.updatePartial(text)
      callbacks?.onPartial(accumulator.displayText)
    }
  }

  private func startTime(of utterance: [String: Any]) -> Int {
    (utterance["start_time"] as? NSNumber)?.intValue ?? -1
  }

  /// 传输层断开 (网络抖动/停顿太久被服务端关/发送失败):
  /// 还按着就定稿当前段并重连, 间隙音频进 pendingPCM 缓存
  /// 补发; 已松手就用已累积文本收尾。重连多次仍失败时保住
  /// 已累积文本等松手上屏, 不连同错误一起丢掉。
  private func handleConnectionLost(_ message: String) {
    guard !isFinished else { return }
    if finishCompletion != nil {
      if accumulator.isEmpty {
        callbacks?.onError(message)
      }
      completeFinish()
      return
    }
    accumulator.finalizeCurrentSegment()
    callbacks?.onPartial(accumulator.displayText)
    consecutiveReconnectCount += 1
    if consecutiveReconnectCount <= 3 {
      Logger.statistics.info("doubao asr: connection lost, reconnecting, accumulated kept")
      scheduleReconnect()
    } else if accumulator.isEmpty {
      isFinished = true
      callbacks?.onError(message)
      tearDownConnection()
    } else {
      isConnectionDead = true
      tearDownConnection()
    }
  }

  /// 服务端明确拒绝 (Error 帧/握手被拒): 重连也不会好, 不
  /// 重连。已有文本时保住等松手上屏, 无文本才报错指路。
  private func reportFatalError(_ message: String) {
    guard !isFinished else { return }
    Logger.statistics.error("doubao asr error: \(message)")
    if finishCompletion != nil {
      if accumulator.isEmpty {
        callbacks?.onError(message)
      }
      completeFinish()
      return
    }
    accumulator.finalizeCurrentSegment()
    if accumulator.isEmpty {
      isFinished = true
      callbacks?.onError(message)
    } else {
      isConnectionDead = true
    }
    tearDownConnection()
  }

  private func scheduleReconnect() {
    tearDownConnection()
    guard !isFinished, finishCompletion == nil else { return }
    // 节流: 连接刚建就断时别紧贴着重连打转; 间隙音频进
    // pendingPCM 缓存 (didSendConfig=false), 不丢字。
    let minimumInterval: TimeInterval = 0.8
    let elapsed = lastConnectionStartDate.map { Date().timeIntervalSince($0) } ?? minimumInterval
    if elapsed >= minimumInterval {
      connect()
    } else {
      reconnectWorkItem?.cancel()
      let workItem = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.reconnectWorkItem = nil
        self.connect()
      }
      reconnectWorkItem = workItem
      DispatchQueue.main.asyncAfter(
        deadline: .now() + (minimumInterval - elapsed), execute: workItem)
    }
  }

  private func tearDownConnection() {
    // 先升代次再断开: 旧连接的回调会被代次挡掉。
    connectionGeneration += 1
    let oldTask = task
    task = nil
    let oldSession = session
    session = nil
    didSendConfig = false
    oldTask?.cancel(with: .goingAway, reason: nil)
    oldSession?.invalidateAndCancel()
  }

  private func completeFinish() {
    guard let completion = finishCompletion else { return }
    finishCompletion = nil
    finishTimeout?.cancel()
    finishTimeout = nil
    reconnectWorkItem?.cancel()
    reconnectWorkItem = nil
    isFinished = true
    let text = accumulator.displayText
    tearDownConnection()
    completion(text)
  }
}

// MARK: - URLSessionWebSocketDelegate

extension DoubaoASRClient: URLSessionWebSocketDelegate {
  public func urlSession(
    _ session: URLSession,
    webSocketTask: URLSessionWebSocketTask,
    didOpenWithProtocol negotiatedProtocol: String?
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self, webSocketTask === self.task, !self.isFinished else { return }
      self.sendConfigFrame()
    }
  }

  public func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: Error?
  ) {
    guard let error else { return }
    DispatchQueue.main.async { [weak self] in
      // 只认当前连接的失败, 旧连接 (重连前) 的不算。
      guard let self, task === self.task, !self.isFinished else { return }
      // 握手被拒 (鉴权/资源 ID 错误) 时 HTTP 状态码在这里。
      if let response = task.response as? HTTPURLResponse, response.statusCode != 101 {
        self.reportFatalError("豆包连接被拒（HTTP \(response.statusCode)），请检查 API Key 与模型资源")
      } else {
        self.handleConnectionLost("豆包连接失败：\(error.localizedDescription)")
      }
    }
  }
}
