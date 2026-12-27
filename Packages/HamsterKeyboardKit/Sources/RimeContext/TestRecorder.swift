//
//  TestRecorder.swift
//  HamsterKeyboardKit
//
//  双端一致性测试记录器 (临时功能, 默认关)。
//  设计: qizi-harness/CONSISTENCY-RECORDER.md schema v1.1。
//  开关: 设置「输入统计」页「一致性测试记录」
//  (UserDefaults.hamster.consistencyRecorderEnabled)。
//  开启期间: 记录每步操作 + 操作后内部状态到内存环形
//  缓冲 (上限 5000 步), 学习写入冻结 (LearningFreeze);
//  键盘收起 / 每 500 步 / 关开关被观测到时, 后台编码
//  写 App Group 容器根 qizi-consistency-trace.json,
//  设置页导出按钮分享为 qizi-consistency-<时间>.json。
//  仅本机、无网络。记录含真实输入内容, 开关文案明示。
//
//  钩子清单 (删除记录器时逐处摘除, 共 12 处):
//   1. RimeContext.suggestions didSet -> candidatePublished
//   2. tryHandleInputText 入口 beginOp/endOp
//   3. selectCandidate 入口 beginOp/endOp
//   4. deleteBackward 入口 beginOp/endOp
//   5. tryHandleReplaceRemainingInputTexts 入口 beginOp/endOp
//   6. loadMoreCandidatesForExpandedView 入口 beginOp/endOp
//   7. EnginePipeline.enqueueEngineOperation 捕获/恢复
//      operationId (异步事件关联, v1.1)
//   8. VC.insertTextPatch -> noteCommitted (提交去重)
//      VC.deleteBackwardNow 文档删除 -> noteDocumentDelete
//      VC.viewWillDisappear -> flush
//   9. RimeContext.startNow userdb 临时副本 +
//      flushUserDictionary 冻结短路
//  10. CandidateBarView.changeState 展开 beginOp /
//      收起 recordOp(collapseCandidates) (展开 op 在 UI
//      入口记, loadMore 钩子 6 嵌套合并; 展开被
//      loadMore 前置 guard 挡下时也不丢步)
//  11. VC 入口 recordOp: resetInputEngine(重输) /
//      clearSpellingArea / textDidChange 文档空 /
//      deleteTextBeforeCursor / 粘贴前 reset /
//      switchLastInputSchema / rimeSwitcher /
//      viewWillDisappear(keyboardDismiss)
//  12. 边栏符号/数字顶字、emoji 顶字直插文档处
//      noteCommitted + recordOp(commit) (绕过
//      insertTextPatch 的上屏也要进 committedTotal)
//  热路径 (关开关时): 每钩子一次 defaults Bool 读 +
//  guard 返回; 开开关时只 append 结构体, 无磁盘/编码/
//  日志 (编码落盘在后台队列, 键盘收起或攒满 500 步)。
//
//  已知近似 (对比器侧已标注): uiCandidates 取显示候选
//  前 6 (候选栏实际可见数随宽度变, RimeContext 层拿
//  不到); rawCandidates 为引擎当前页 (与 Linux 模拟器
//  同口径); committedTotal 为 insertTextPatch 累积减
//  文档退格, 成对符号等特殊删除可能差一两字。
//

import Foundation
import HamsterKit
import RimeKit

// MARK: - PURE-CORE-BEGIN (仅 Foundation, Linux 可 typecheck/单测)

/// trace schema v1.1 类型。字段口径见设计文件, 改字段
/// 必须同步 Linux 对比器 (consistency/compare.py)。
public enum TestRecorderSchema {
  public struct Candidate: Codable {
    public var displayIndex: Int
    public var rawIndex: Int
    public var text: String
    public var title: String
    public var comment: String
  }

  public struct Segment: Codable {
    public var syllable: String
    public var digitSpan: [Int]
    public var locked: Bool
  }

  public struct State: Codable {
    public var inputDigits: String
    public var preedit: String
    public var t9UserInputKey: String
    public var segments: [Segment]
    public var selectedSyllables: [String]
    public var committedDelta: String
    public var committedTotal: String
    public var remainingDigits: String
    public var remainingPinyin: String
    public var sidebar: [String]
    public var sidebarTargetSegment: Int
    public var candidates: [Candidate]
    /// 展开步的展开后完整列表 (原样含垃圾类别, 不过滤;
    /// 非展开步为 nil)。candidates 上限同步提到 60,
    /// 展开目标 48 不再被 30 截断。
    public var expandedCandidates: [Candidate]?
    public var rawCandidates: [Candidate]
    public var uiCandidates: [Candidate]
    public var composing: Bool
    public var cursorOffset: Int
    public var generation: Int
    public var lastCommitSeq: Int
  }

  public struct ExecutedCall: Codable {
    public var call: String
    public var args: [String: String]
    public var result: String
  }

  public struct Event: Codable {
    public var type: String
    public var generation: Int
    public var phase: String  // synchronous / asynchronous
  }

  public struct Step: Codable {
    public var operationId: Int
    public var tMs: Int
    public var op: [String: String]
    public var executedCalls: [ExecutedCall]
    public var events: [Event]
    public var settled: Bool
    public var finalState: State
  }

  public struct LearningSummary: Codable {
    public var frozenDuringRecording: Bool
    public var memoryWords: Int
    public var suppressions: Int
    public var seedVersion: String
    public var snapshotHash: String?
    public var snapshotIncluded: Bool
  }

  public struct Header: Codable {
    public var appVersion: String
    public var build: String
    /// 会话身份 (262 起): 与 App Group 会话标记文件
    /// 同值才可导出, 防旧版本/旧会话 trace 文件被当作
    /// 当前会话导出 (261 导出曾拿到 259 早间会话)。
    /// 旧 trace 无此字段解码 nil, 导出侧按不可校验拦。
    public var sessionId: String?
    public var gitCommit: String
    public var recordedAt: String
    public var deviceModel: String
    public var iosVersion: String
    public var layout: String
    public var rimeSchema: String
    public var librimeVersion: String
    public var settings: [String: Bool]
    public var learning: LearningSummary
    /// 设备实际资源文件 sha256, 算不到为 nil (对比器报缺失)。
    public var resources: [String: String?]
    /// *.custom.yaml 小文本配置内容 (生成型配置, 对比器
    /// 重放前覆盖 harness 数据对齐环境; 词库/gram 只哈希
    /// 不附内容)。单文件上限 64KB, 超限/读不到不附。
    /// custom 短语在 custom_phrase.txt 不在此列; 若用户
    /// 在 custom.yaml 写了自定义内容会一并导出, 开关
    /// 文案已明示。
    public var resourceContents: [String: String]?
    public var truncated: Bool
    /// 录制起点文档已有提交基线: committedTotal 只计
    /// 会话内增量 (已扣此基线), 对比器据此知旧口径。
    public var baselineCommitted: String?
    public var notes: [String]
  }

  /// 学习快照单个原始载荷: name 为文件名 / defaults 键 /
  /// userdb 相对路径, base64 为原始字节。原始载荷而非
  /// 结构化重编码: 两端存储格式本就相同 (JSON 文件/
  /// defaults Data/LevelDB 目录), 原样搬运零转换误差,
  /// 哈希逐字节可验。journal 文件内即词/码/拼音/次数/
  /// 时间条目, context-freq 同理。
  public struct SnapshotPayload: Codable {
    public var name: String
    public var sha256: String
    public var base64: String
  }

  public struct SessionRecencyEntry: Codable {
    public var text: String
    public var commitIndex: Int
    /// 提交时刻 epoch 毫秒 (整数, 两端哈希口径一致)。
    public var atMs: Int
  }

  /// 学习基线快照 (子开关开时附带, 默认关)。冻结协议
  /// 不变: 记录期间学习写入冻结, 快照 = 记录开始时
  /// 基线 (中途开子开关则为开启时刻, baseline 标注)。
  /// userdb 取真目录 (记录期间引擎写临时副本, 真目录
  /// 静止; 若开记录后未重启键盘、引擎仍指真目录,
  /// LevelDB 文件可能在写, 逐文件哈希仍可验完整性,
  /// 一致性为尽力而为, missing/notes 如实标注)。
  public struct LearningSnapshot: Codable {
    public var version: Int
    public var capturedAt: String
    /// recording-start / mid-session-enable
    public var baseline: String
    /// App Group 根文件: learned-words.json /
    /// context-freq.json; Rime 目录 custom_phrase*.txt。
    public var files: [SnapshotPayload]
    /// 共享 defaults 原始 Data (联想/置顶/抑制/覆盖层);
    /// 整数值键名带 #int 后缀, 载荷为十进制文本。
    public var defaults: [SnapshotPayload]
    /// 引擎 userdb 目录内文件, name 为相对路径
    /// (如 t9.userdb/000123.ldb)。
    public var userdb: [SnapshotPayload]
    public var sessionRecency: [SessionRecencyEntry]
    public var sessionCommitCounter: Int
    /// previousCommit 全链 (联想链内存态): sessionRecency
    /// 表按序 + previousCommitText 收尾, atMs 为提交时刻。
    /// 旧 trace 无此字段解码 nil。
    public var previousCommitChain: [SessionRecencyEntry]?
    public var previousCommitText: String?
    public var previousCommitAtMs: Int?
    /// userdb 热复制一致性存疑原因 (空/nil=未检出; 引用
    /// 完整性口径, 见 userdbDegradedReasons); 对比器降级
    /// 归因不判真分歧。
    public var snapshotDegraded: [String]?
    /// 取不到/超限跳过的部分及原因, 不编造不静默。
    public var missing: [String]
    /// 全部载荷原始字节总和 (base64 前)。
    public var totalBytes: Int
    /// 见 computeSnapshotHash; 与 header.learning.
    /// snapshotHash 相同, 对比器双验。
    public var snapshotHash: String
  }

  public struct Trace: Codable {
    public var schemaVersion: Int
    public var kind: String
    public var header: Header
    public var initialState: State
    public var steps: [Step]
    /// 子开关开时附带; 旧 trace 无此字段解码为 nil。
    public var learningSnapshot: LearningSnapshot?
  }

  /// 快照总哈希 (纯函数, sha256 由调用方注入以便
  /// Linux 单测): 对排序后的
  /// "类别:name:payloadSha256" 行 + sessionRecency
  /// "text|commitIndex|atMs" 行拼串取 sha256。
  /// Python 对比器同口径复算。
  public static func computeSnapshotHash(
    files: [SnapshotPayload], defaults: [SnapshotPayload],
    userdb: [SnapshotPayload],
    sessionRecency: [SessionRecencyEntry],
    sessionCommitCounter: Int,
    previousCommitChain: [SessionRecencyEntry]? = nil,
    previousCommitText: String? = nil,
    previousCommitAtMs: Int? = nil,
    snapshotDegraded: [String]? = nil,
    sha256: (Data) -> String
  ) -> String {
    var lines: [String] = []
    for p in files { lines.append("file:\(p.name):\(p.sha256)") }
    for p in defaults { lines.append("defaults:\(p.name):\(p.sha256)") }
    for p in userdb { lines.append("userdb:\(p.name):\(p.sha256)") }
    for e in sessionRecency {
      lines.append("recency:\(e.text)|\(e.commitIndex)|\(e.atMs)")
    }
    lines.append("recencyCounter:\(sessionCommitCounter)")
    for e in previousCommitChain ?? [] {
      lines.append("prevChain:\(e.text)|\(e.atMs)")
    }
    if let previousCommitText {
      lines.append(
        "prevCommit:\(previousCommitText)|\(previousCommitAtMs ?? 0)")
    }
    for r in snapshotDegraded ?? [] {
      lines.append("degraded:\(r)")
    }
    lines.sort()
    return sha256(Data(lines.joined(separator: "\n").utf8))
  }

  /// userdb 热复制一致性检查 (纯函数, 对比器同口径)。
  ///
  /// LevelDB 全部文件 (MANIFEST/.log/.ldb) 共用一个递增
  /// 文件号计数器; librime 未开 reuse_logs, 每次 DB::Open
  /// 必新建 MANIFEST+log 各吃一个号, ldb 只在 memtable
  /// flush/compaction 时产生。故 MANIFEST 编号远大于 ldb
  /// 编号是「常开少写」库的正常形态 (supplemental userdb
  /// 实测差 784、last_seq=5), 编号差本身不判 degraded
  /// (旧判据 manifest-ldb>100 因此长期误报)。
  ///
  /// 真不一致只看引用完整性: CURRENT 指向的 MANIFEST 在
  /// 快照内且可解析、MANIFEST 引用的 live ldb 齐全且大小
  /// 对齐、MANIFEST 声明的 WAL (.log) 在快照内。缺任一 =
  /// 热复制撕裂/混代, 标 degraded 降级归因。多余的
  /// obsolete 文件忽略 (LevelDB 打开时自清)。
  public static func userdbDegradedReasons(
    payloads: [(name: String, data: Data)]
  ) -> [String] {
    var byDir: [String: [String: Data]] = [:]
    for p in payloads {
      let parts = p.name.split(separator: "/")
      guard parts.count >= 2, let last = parts.last else { continue }
      let dir = parts.dropLast().joined(separator: "/")
      guard dir.hasSuffix(".userdb") else { continue }
      byDir[dir, default: [:]][String(last)] = p.data
    }
    func pad(_ n: Int) -> String {
      let s = String(n)
      return String(repeating: "0", count: max(0, 6 - s.count)) + s
    }
    var reasons: [String] = []
    for dir in byDir.keys.sorted() {
      let files = byDir[dir] ?? [:]
      guard let current = files["CURRENT"] else {
        reasons.append(dir + ": CURRENT 缺失或不可读")
        continue
      }
      let target = (String(data: current, encoding: .utf8) ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !target.isEmpty, let manifestData = files[target] else {
        reasons.append(
          dir + ": CURRENT 指向 " + (target.isEmpty ? "(空)" : target)
            + " 不在快照内")
        continue
      }
      guard let parsed = leveldbManifestLiveFiles(manifestData) else {
        reasons.append(dir + ": " + target + " 解析失败 (截断/撕裂)")
        continue
      }
      for num in parsed.live.keys.sorted() {
        let size = parsed.live[num] ?? -1
        let ldbName = pad(num) + ".ldb"
        // 老库可能用 .sst 后缀, 两者都认。
        let actual = files[ldbName] ?? files[pad(num) + ".sst"]
        guard let actual else {
          reasons.append(
            dir + ": MANIFEST 引用的 " + ldbName + " 不在快照内")
          continue
        }
        if actual.count != size {
          reasons.append(
            dir + ": " + ldbName + " 大小 " + String(actual.count)
              + " 与 MANIFEST 声明 " + String(size) + " 不符")
        }
      }
      for (num, tag) in [(parsed.logNumber, "WAL"),
                         (parsed.prevLog, "prev WAL")] {
        if let num, num != 0, files[pad(num) + ".log"] == nil {
          reasons.append(
            dir + ": MANIFEST 声明的 " + tag + " " + pad(num)
              + ".log 不在快照内")
        }
      }
    }
    return reasons
  }

  /// 解析 LevelDB MANIFEST (log 格式的 VersionEdit 序列),
  /// 返回 live 文件 {文件号: 大小} 与 WAL 编号; 解析失败
  /// 返回 nil。只取编号/大小, 不看键内容。
  static func leveldbManifestLiveFiles(
    _ data: Data
  ) -> (live: [Int: Int], logNumber: Int?, prevLog: Int?)? {
    let bytes = [UInt8](data)
    // log 帧: 32KB 块, 记录头 crc32c(4)+len(2 LE)+type(1);
    // type 1=full 2=first 3=middle 4=last, 块尾零填充跳过。
    var records: [[UInt8]] = []
    var pending: [UInt8]?
    var i = 0
    while i + 7 <= bytes.count {
      let blockLeft = 32768 - (i % 32768)
      if blockLeft < 7 {
        i += blockLeft
        continue
      }
      let len = Int(bytes[i + 4]) | (Int(bytes[i + 5]) << 8)
      let type = bytes[i + 6]
      if len == 0 && type == 0 {
        i += blockLeft
        continue
      }
      guard i + 7 + len <= bytes.count else { return nil }
      let payload = Array(bytes[(i + 7)..<(i + 7 + len)])
      i += 7 + len
      switch type {
      case 1:
        records.append(payload)
      case 2:
        pending = payload
      case 3:
        guard pending != nil else { return nil }
        pending! += payload
      case 4:
        guard pending != nil else { return nil }
        pending! += payload
        records.append(pending!)
        pending = nil
      default:
        return nil
      }
    }
    guard pending == nil, !records.isEmpty else { return nil }

    var live: [Int: Int] = [:]
    var logNumber: Int?
    var prevLog: Int?
    for rec in records {
      var j = 0
      func varint() -> Int? {
        var result = 0
        var shift = 0
        while true {
          guard j < rec.count, shift <= 63 else { return nil }
          let byte = rec[j]
          j += 1
          result |= Int(byte & 0x7F) << shift
          if byte & 0x80 == 0 { return result }
          shift += 7
        }
      }
      while j < rec.count {
        guard let tag = varint() else { return nil }
        switch tag {
        case 1:  // comparator
          guard let n = varint() else { return nil }
          j += n
        case 2:
          guard let v = varint() else { return nil }
          logNumber = v
        case 3, 4:  // next_file / last_sequence
          guard varint() != nil else { return nil }
        case 5:  // compact_pointer: level + key
          guard varint() != nil, let n = varint() else { return nil }
          j += n
        case 6:  // deleted_file: level + number
          guard varint() != nil, let num = varint() else { return nil }
          live[num] = nil
        case 7:  // new_file: level/number/size/两键
          guard varint() != nil, let num = varint(),
                let size = varint() else { return nil }
          for _ in 0..<2 {
            guard let n = varint() else { return nil }
            j += n
          }
          live[num] = size
        case 9:
          guard let v = varint() else { return nil }
          prevLog = v
        default:
          return nil
        }
        guard j <= rec.count else { return nil }
      }
      guard j == rec.count else { return nil }
    }
    return (live, logNumber, prevLog)
  }
  /// 段表 -> digitSpan/locked/target 推导 (纯函数)。
  /// locked 口径与 sidebarTapTarget/模拟器一致: remainingKeys
  /// 前导字母覆盖的段为已锁定; 全字母剩余 = 未锁定
  /// (26 键形态)。digitSpan 按音节 T9 码长累加,
  /// 数字段按段长。
  public static func segmentStates(
    segments: [String], remainingKeys: String,
    t9DigitCount: (String) -> Int
  ) -> (segments: [Segment], targetIndex: Int) {
    let leadingLetters = remainingKeys.prefix {
      $0 >= "a" && $0 <= "z"
    }.count
    let lockedCount = leadingLetters < remainingKeys.count
      ? leadingLetters : 0
    var covered = 0
    var spanStart = 0
    var result: [Segment] = []
    var targetIndex = -1
    for (i, seg) in segments.enumerated() {
      let isDigit = !seg.isEmpty && seg.allSatisfy { $0.isNumber }
      let spanLen = isDigit ? seg.count : t9DigitCount(seg)
      let locked = covered < lockedCount
      if !locked && targetIndex < 0 { targetIndex = i }
      result.append(Segment(
        syllable: seg, digitSpan: [spanStart, spanStart + spanLen],
        locked: locked))
      covered += seg.count
      spanStart += spanLen
    }
    return (result, targetIndex)
  }
}

/// 发布状态是否可接受为某步 finalState (纯函数, 单测覆盖):
/// - generation 倒退 = 过期异步发布, 不覆盖;
/// - 退化空状态 (候选空 + 非组字) 而已有非空组字状态
///   = reset/收起瞬态 (真机 trace 展开步 finalState 被
///   收起时 suggestions=[] 的发布覆盖成空, 根因在此),
///   不覆盖。真清空 (clear op 本身) 由 recordOp 在动作
///   后主动捕获, 不靠发布, 不受此守卫影响。
public func testRecorderShouldAcceptPublish(
  generation: Int, candidateCount: Int, composing: Bool,
  maxGenerationSeen: Int,
  existingCandidateCount: Int, existingComposing: Bool
) -> Bool {
  if generation < maxGenerationSeen { return false }
  let degraded = candidateCount == 0 && !composing
    && existingCandidateCount > 0 && existingComposing
  return !degraded
}

/// 环形缓冲: 超上限丢最旧并置 truncated。
public struct TestRecorderRingBuffer<Element> {
  public let capacity: Int
  public private(set) var elements: [Element] = []
  public private(set) var truncated = false

  public init(capacity: Int) { self.capacity = capacity }

  public mutating func append(_ element: Element) {
    elements.append(element)
    if elements.count > capacity {
      elements.removeFirst(elements.count - capacity)
      truncated = true
    }
  }

  public mutating func removeAll() {
    elements.removeAll()
    truncated = false
  }

  /// 迟到异步发布补定稿: 按下标回写已定稿步。
  public mutating func update(at index: Int, _ element: Element) {
    guard elements.indices.contains(index) else { return }
    elements[index] = element
  }
}

/// 提交累积与去重: 每次真实上屏 (insertTextPatch) 分配
/// 递增 commitSeq; 同一次提交伴随多次候选发布不会重复
/// 计数, 因为发布路径不经过这里。delta 按步起始快照算。
public struct TestRecorderCommitTracker {
  public private(set) var total = ""
  public private(set) var seq = 0
  /// 录制起点基线 (initialState 首捕获时 total): 文档
  /// 已有内容不算会话提交, reportedTotal 只计增量。
  public private(set) var baseline = ""
  private var baselineMarked = false

  public mutating func markBaseline() {
    guard !baselineMarked else { return }
    baselineMarked = true
    baseline = total
  }

  /// 会话内增量: total 与基线的公共前缀之后部分
  /// (退格删进基线再打新字时公共前缀口径仍成立)。
  public var reportedTotal: String {
    var i = total.startIndex
    var j = baseline.startIndex
    while i < total.endIndex, j < baseline.endIndex,
          total[i] == baseline[j] {
      i = total.index(after: i)
      j = baseline.index(after: j)
    }
    return String(total[i...])
  }

  public init() {}

  public mutating func noteCommitted(_ text: String) {
    guard !text.isEmpty else { return }
    total += text
    seq += 1
  }

  public mutating func noteDocumentDeleteBackward() {
    if !total.isEmpty { total.removeLast() }
  }

  public func delta(since snapshot: String) -> String {
    total.hasPrefix(snapshot)
      ? String(total.dropFirst(snapshot.count)) : total
  }

  public mutating func reset() {
    total = ""
    seq = 0
    baseline = ""
    baselineMarked = false
  }
}

// MARK: - PURE-CORE-END

/// 记录器本体。所有入口先查开关, 关时零成本返回。
/// 线程: 钩子都在主线程 (op 入口/发布/VC), 内部仍用
/// 锁保护, flush 编码在后台队列拿快照副本。
public final class TestRecorder {
  public static let shared = TestRecorder()

  public static let maxSteps = 5000
  public static let maxEventsPerStep = 20
  public static let candidateCap = 60
  public static let rawCandidateCap = 30
  public static let uiCandidateCap = 6
  public static let flushEverySteps = 500
  public static let traceFileName = "qizi-consistency-trace.json"
  /// 会话标记文件 (与 trace 同目录): 记录当前会话的
  /// sessionId/build/状态 (awaiting/recording/flushed),
  /// 导出时与 trace header 双验。trace 文件本身是固定
  /// 名、跨版本不失效, 没有标记时旧会话会被误导出。
  public static let sessionMarkerFileName =
    "qizi-consistency-session.json"

  private let lock = NSLock()
  private var sessionActive = false
  private var sessionStartedAt = Date()
  /// 本会话身份: 开始时定格, header 用它而非 flush
  /// 时刻的 Bundle 值 (进程跨版本存活时 header 如实
  /// 标旧 build, 导出侧按 build 不符拦截)。
  private var sessionId = ""
  private var sessionBuild = ""
  private var sessionAppVersion = ""
  private var nextOperationId = 0
  private var currentOperationId: Int?
  private var executingOperationId: Int?
  private var opCallDepth = 0
  private var steps = TestRecorderRingBuffer<TestRecorderSchema.Step>(
    capacity: TestRecorder.maxSteps)
  private var initialState: TestRecorderSchema.State?
  private var pendingStep: PendingStep?
  /// 已定稿但未排空的步: operationId -> steps 下标。
  /// 迟到异步发布按 owner 回写该步 finalState 并置
  /// settled, 用户连打不阻塞按键 (记录器不等待)。
  private var awaitingSettle: [Int: Int] = [:]
  private var commits = TestRecorderCommitTracker()
  private weak var context: RimeContext?
  private var stepsSinceFlush = 0
  /// 学习快照 (子开关开时): 会话开始后台捕获文件/
  /// defaults/userdb 原始载荷, sessionRecency 首个 op
  /// 时从 context 取 (内存态), flush 时合并算总哈希。
  /// captureQueue 串行: 捕获任务先入队, flush 编码任务
  /// 后入队, 天然等捕获完成, 不阻塞按键。
  private let snapshotQueue = DispatchQueue(
    label: "qizi.test-recorder.snapshot", qos: .utility)
  private var snapshotCaptureStarted = false
  /// 会话代次: 旧会话的后台捕获不回填新会话。
  private var snapshotSessionToken = 0
  private var capturedSnapshot: TestRecorderSchema.LearningSnapshot?
  private var capturedSessionRecency:
    ([TestRecorderSchema.SessionRecencyEntry], Int)?
  private var capturedMemoryBaseline: (
    chain: [TestRecorderSchema.SessionRecencyEntry],
    previousText: String?, previousAtMs: Int?)?

  public static let snapshotTotalCapBytes = 24 * 1024 * 1024
  public static let snapshotFileCapBytes = 8 * 1024 * 1024

  private struct PendingStep {
    var operationId: Int
    var tMs: Int
    var op: [String: String]
    var executedCalls: [TestRecorderSchema.ExecutedCall]
    var events: [TestRecorderSchema.Event] = []
    var lastState: TestRecorderSchema.State?
    /// 本步见过的候选最全状态 (展开步取它, 防收尾瞬态
    /// 空发布把展开列表冲掉)。
    var bestState: TestRecorderSchema.State?
    var maxGeneration = -1
    var committedTotalAtStart: String
  }

  private init() {}

  public var isEnabled: Bool {
    UserDefaults.hamster.consistencyRecorderEnabled
  }

  public var isSnapshotEnabled: Bool {
    UserDefaults.hamster.consistencyRecorderSnapshotEnabled
  }

  // MARK: 会话标记与导出校验

  /// 会话标记 (App Group 小文件, 键盘/主 App 共读)。
  /// state: awaiting (设置页刚开开关, 键盘会话未起) /
  /// recording (会话已起未落盘) / flushed (trace 已
  /// 落盘且 sessionId 与 header 一致, 可导出)。
  struct SessionMarker: Codable {
    var sessionId: String
    var build: String
    var state: String
    var startedAt: String
    var flushedAt: String?
    var steps: Int?
  }

  public static var currentBuild: String {
    Bundle.main.infoDictionary?["CFBundleVersion"]
      as? String ?? "unknown"
  }

  static var sessionMarkerURL: URL? {
    FileManager.default
      .containerURL(
        forSecurityApplicationGroupIdentifier:
          HamsterConstants.appGroupName)?
      .appendingPathComponent(sessionMarkerFileName)
  }

  private static func isoNow() -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: Date())
  }

  static func readSessionMarker() -> SessionMarker? {
    guard let url = sessionMarkerURL,
          let data = try? Data(contentsOf: url) else {
      return nil
    }
    return try? JSONDecoder().decode(
      SessionMarker.self, from: data)
  }

  static func writeSessionMarker(_ marker: SessionMarker) {
    guard let url = sessionMarkerURL,
          let data = try? JSONEncoder().encode(marker)
    else { return }
    try? data.write(to: url, options: .atomic)
  }

  /// 设置页开开关 = 宣告新会话: 立即失效旧 trace
  /// 文件并写 awaiting 标记。此后导出只会报「还没
  /// 落盘」, 不会再把上一会话 (含旧版本会话) 当作
  /// 本次导出。键盘会话真正开始时标记转 recording,
  /// flush 落盘后转 flushed。
  public static func invalidateTraceForNewSession() {
    if let url = traceFileURL {
      try? FileManager.default.removeItem(at: url)
    }
    writeSessionMarker(.init(
      sessionId: "", build: currentBuild,
      state: "awaiting", startedAt: isoNow(),
      flushedAt: nil, steps: nil))
  }

  /// 导出校验结果: 只有 ok 带数据, 其余一律不导出。
  public enum TraceExportCheck {
    case ok(data: Data, build: String, recordedAt: String)
    /// 无文件 (从未录 / 新会话已失效旧文件)。
    case missing
    /// header build 与当前版本不符: 旧版本会话,
    /// 校验时已清除文件与标记。
    case staleBuild(
      traceBuild: String, recordedAt: String,
      currentBuild: String)
    /// 新会话未落盘 / 标记与 header 对不上 /
    /// 旧 trace 无 sessionId 不可校验。
    case sessionNotFlushed(state: String)
    case unreadable
  }

  private struct TraceHeaderProbe: Decodable {
    struct Header: Decodable {
      var build: String
      var recordedAt: String
      var sessionId: String?
    }
    var header: Header
  }

  /// 设置页导出前调用 (主 App 进程): header build
  /// 须等于当前 build, 且会话标记须为 flushed 且
  /// sessionId/build 与 header 一致。任一不符不导出
  /// 旧文件——261 导出拿到 259 早间会话即此洞:
  /// 固定名 trace 跨版本残留 + 导出零校验 + 导出
  /// 文件名按导出时刻命名掩盖 recordedAt。
  public static func exportableTrace() -> TraceExportCheck {
    guard let url = traceFileURL,
          let data = try? Data(contentsOf: url),
          !data.isEmpty else { return .missing }
    guard let probe = try? JSONDecoder().decode(
      TraceHeaderProbe.self, from: data) else {
      return .unreadable
    }
    let build = currentBuild
    if build != "unknown", probe.header.build != build {
      try? FileManager.default.removeItem(at: url)
      if let markerURL = sessionMarkerURL {
        try? FileManager.default.removeItem(at: markerURL)
      }
      return .staleBuild(
        traceBuild: probe.header.build,
        recordedAt: probe.header.recordedAt,
        currentBuild: build)
    }
    guard let sessionId = probe.header.sessionId,
          !sessionId.isEmpty,
          let marker = readSessionMarker(),
          marker.state == "flushed",
          marker.sessionId == sessionId,
          marker.build == probe.header.build else {
      return .sessionNotFlushed(
        state: readSessionMarker()?.state ?? "无会话标记")
    }
    return .ok(
      data: data, build: probe.header.build,
      recordedAt: probe.header.recordedAt)
  }

  // MARK: 会话

  /// 开关边沿处理: 关->开起新会话 (清缓冲/提交累积),
  /// 开->关 flush 并停。每个钩子入口先调。
  private func syncSessionLocked() {
    if isEnabled && !sessionActive {
      sessionActive = true
      sessionStartedAt = Date()
      sessionId = UUID().uuidString
      sessionBuild = Self.currentBuild
      sessionAppVersion = AppInfo.appVersion
      // 新会话立即失效旧 trace 并写 recording 标记:
      // 本会话 flush 前导出只会报未落盘, 不会拿到
      // 上一会话/旧版本残留文件。每会话一次小文件
      // IO, 不进每键路径。
      if let url = Self.traceFileURL {
        try? FileManager.default.removeItem(at: url)
      }
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime]
      Self.writeSessionMarker(.init(
        sessionId: sessionId, build: sessionBuild,
        state: "recording",
        startedAt: formatter.string(from: sessionStartedAt),
        flushedAt: nil, steps: nil))
      nextOperationId = 0
      currentOperationId = nil
      executingOperationId = nil
      steps.removeAll()
      initialState = nil
      pendingStep = nil
      awaitingSettle = [:]
      commits.reset()
      stepsSinceFlush = 0
      snapshotCaptureStarted = false
      snapshotSessionToken += 1
      capturedSnapshot = nil
      capturedSessionRecency = nil
      capturedMemoryBaseline = nil
      if isSnapshotEnabled {
        startSnapshotCaptureLocked(baseline: "recording-start")
      }
    } else if !isEnabled && sessionActive {
      // 关记录器前补查子开关: 会话中途在设置里开快照
      // 后未回键盘打字就关记录/导出时, 此前分支直接
      // flush, wantSnapshot=false, 快照静默缺失 (259
      // 两份 trace 实证)。先启动捕获, snapshotQueue
      // 串行保证 flush 编码排在捕获之后。
      if isSnapshotEnabled && !snapshotCaptureStarted {
        startSnapshotCaptureLocked(baseline: "flush-enable")
      }
      sessionActive = false
      flushLocked(final: true)
    } else if sessionActive && isSnapshotEnabled
      && !snapshotCaptureStarted {
      // 中途开子开关: 学习写入仍冻结, 此刻捕获仍是
      // 基线 (custom_phrase 显式编辑与 sessionRecency
      // 衰减除外), baseline 如实标注。
      startSnapshotCaptureLocked(baseline: "mid-session-enable")
    }
  }

  /// 后台捕获学习基线原始载荷 (文件/defaults/userdb)。
  /// 调用时持 lock; 实际读文件在 snapshotQueue, 结果
  /// 回填 capturedSnapshot (sessionRecency 另行合并)。
  private func startSnapshotCaptureLocked(baseline: String) {
    snapshotCaptureStarted = true
    let token = snapshotSessionToken
    snapshotQueue.async { [weak self] in
      let snapshot = Self.captureLearningSnapshot(baseline: baseline)
      guard let self else { return }
      self.lock.lock()
      // 会话已结束/已换新会话时旧捕获作废: 以
      // snapshotCaptureStarted 与 capturedSnapshot 为准,
      // 新会话开始时两者已重置, 这里只在仍等待时回填。
      if self.snapshotCaptureStarted
        && self.snapshotSessionToken == token
        && self.capturedSnapshot == nil {
        self.capturedSnapshot = snapshot
      }
      self.lock.unlock()
    }
  }

  // MARK: op 生命周期

  /// op 入口调用 (主线程)。返回 operationId (关时 nil)。
  /// op 字典值统一 String, 与 Linux 模拟器 JSONL 同口径;
  /// 数字字段对比器侧转 Int。
  @MainActor
  @discardableResult
  public func beginOp(
    _ op: [String: String],
    call: String, args: [String: String],
    context: RimeContext
  ) -> Int? {
    lock.lock()
    defer { lock.unlock() }
    syncSessionLocked()
    guard sessionActive else { return nil }
    self.context = context
    captureMemoryBaselineLocked(context)
    if opCallDepth > 0, var pending = pendingStep {
      // 嵌套调用 (如空格路径内调 selectCandidate):
      // 不新建步, 内部调用记进当前步 executedCalls。
      pending.executedCalls.append(
        .init(call: call, args: args, result: "nested"))
      pendingStep = pending
      opCallDepth += 1
      return pending.operationId
    }
    if var pending = pendingStep,
       pending.op["type"] == "expandCandidates",
       op["type"] == "expandCandidates" {
      // 同一次展开的第二个入口: UI changeState 已记步
      // 并配对 endOp, loadMore 经 Combine 主队列异步
      // 到达时 depth 已归零。合并进同一步不新建, 展开
      // 步的异步发布归属不变。两次真展开之间必有
      // collapse 步先定稿本步, 不会误并。
      pending.executedCalls.append(
        .init(call: call, args: args, result: "nested"))
      pendingStep = pending
      opCallDepth += 1
      return pending.operationId
    }
    finalizePendingLocked()
    if initialState == nil {
      commits.markBaseline()
      initialState = captureStateLocked(context)
    }
    nextOperationId += 1
    let id = nextOperationId
    currentOperationId = id
    opCallDepth += 1
    pendingStep = PendingStep(
      operationId: id,
      tMs: Int(Date().timeIntervalSince(sessionStartedAt) * 1000),
      op: op,
      executedCalls: [.init(call: call, args: args, result: "")],
      committedTotalAtStart: commits.reportedTotal)
    return id
  }

  /// 内存态基线捕获 (sessionRecency + previousCommit
  /// 全链/联想链): 最早见到 context 时取 (beginOp 或
  /// 候选发布), 不等首个 op 定稿——previousCommitText
  /// 记录期间会变, 晚取就把会话内提交当基线。
  /// sessionRecency 记录期间冻结不变, 空表多为键盘
  /// 新会话/只打过单字标点, flush 时 missing 如实标注。
  @MainActor
  private func captureMemoryBaselineLocked(_ context: RimeContext) {
    guard snapshotCaptureStarted, capturedSessionRecency == nil
    else { return }
    let recency = context.sessionRecentCommits.map {
      TestRecorderSchema.SessionRecencyEntry(
        text: $0.text, commitIndex: $0.commitIndex,
        atMs: Int($0.at.timeIntervalSince1970 * 1000))
    }
    capturedSessionRecency = (recency, context.sessionCommitCounter)
    var chain = recency
    if let prev = context.previousCommitText,
       chain.last?.text != prev {
      chain.append(.init(
        text: prev, commitIndex: context.sessionCommitCounter,
        atMs: context.previousCommitAt.map {
          Int($0.timeIntervalSince1970 * 1000)
        } ?? 0))
    }
    capturedMemoryBaseline = (
      chain: chain,
      previousText: context.previousCommitText,
      previousAtMs: context.previousCommitAt.map {
        Int($0.timeIntervalSince1970 * 1000)
      })
  }

  public func endOp() {
    lock.lock()
    defer { lock.unlock() }
    if opCallDepth > 0 { opCallDepth -= 1 }
    // 不在这里 finalize: 异步发布可能随后到达, 归到本步
    // events; 下一个 beginOp 或 flush 时才定稿 finalState。
  }

  /// UI 入口瞬时 op (重输/清空/收起/切方案/顶字提交等):
  /// begin -> 执行动作 -> 动作后主动捕获状态 -> end。
  /// 主动捕获保证 clear 类 op 的 finalState 是清空后状态,
  /// 不被退化守卫挡 (守卫只挡发布覆盖, 不挡主动捕获)。
  /// 嵌套时 (已有 pending op) 只记 executedCall 不造步。
  @MainActor
  public func recordOp(
    _ op: [String: String],
    call: String, args: [String: String] = [:],
    context: RimeContext,
    action: () -> Void
  ) {
    guard isEnabled else { action(); return }
    let nested = opCallDepth > 0
    beginOp(op, call: call, args: args, context: context)
    action()
    if !nested, var pending = pendingStep,
       pending.op["type"] == op["type"] {
      let state = captureStateLocked(context)
      pending.lastState = state
      pending.bestState = state
      pending.maxGeneration = max(pending.maxGeneration, state.generation)
      pendingStep = pending
    }
    endOp()
  }

  /// 异步任务创建时捕获的 operationId (enqueue 钩子读)。
  public var capturedOperationId: Int? {
    lock.lock()
    defer { lock.unlock() }
    return sessionActive ? currentOperationId : nil
  }

  /// 异步主线程段执行期间恢复归属 (enqueue 钩子包 main)。
  public func withOperation<T>(_ id: Int?, _ body: () -> T) -> T {
    lock.lock()
    let previous = executingOperationId
    if sessionActive { executingOperationId = id }
    lock.unlock()
    defer {
      lock.lock()
      executingOperationId = previous
      lock.unlock()
    }
    return body()
  }

  // MARK: 候选发布 (suggestions didSet)

  @MainActor
  public func candidatePublished(context: RimeContext) {
    lock.lock()
    defer { lock.unlock() }
    syncSessionLocked()
    guard sessionActive else { return }
    self.context = context
    captureMemoryBaselineLocked(context)
    if initialState == nil { commits.markBaseline() }
    let state = captureStateLocked(context)
    if initialState == nil { initialState = state }
    let owner = executingOperationId ?? currentOperationId
    // 迟到异步发布: owner 步已定稿但未排空 -> 回写补定稿。
    if let owner, owner != pendingStep?.operationId,
       let index = awaitingSettle[owner],
       steps.elements.indices.contains(index),
       steps.elements[index].operationId == owner {
      var step = steps.elements[index]
      let existing = step.finalState
      if testRecorderShouldAcceptPublish(
        generation: state.generation,
        candidateCount: state.candidates.count,
        composing: state.composing,
        maxGenerationSeen: existing.generation,
        existingCandidateCount: existing.candidates.count,
        existingComposing: existing.composing) {
        var filled = state
        // 提交账本以定稿时为准, 迟到状态不改 committed*。
        filled.committedDelta = existing.committedDelta
        filled.committedTotal = existing.committedTotal
        filled.lastCommitSeq = existing.lastCommitSeq
        if step.op["type"] == "expandCandidates" {
          filled.expandedCandidates = filled.candidates
        }
        step.finalState = filled
        if step.events.count < Self.maxEventsPerStep {
          step.events.append(.init(
            type: "candidate_update_late",
            generation: state.generation, phase: "asynchronous"))
        }
        step.settled = context.candidateFetchInFlightToken == nil
          && !context.hasPendingEngineWork
        steps.update(at: index, step)
        if step.settled { awaitingSettle[owner] = nil }
      }
      return
    }
    guard var pending = pendingStep else {
      // 无 op 归属的发布 (启动/联想刷新): 不造步。
      return
    }
    guard owner == pending.operationId else {
      if pending.events.count < Self.maxEventsPerStep {
        pending.events.append(.init(
          type: "candidate_update_stale",
          generation: state.generation, phase: "asynchronous"))
      }
      pendingStep = pending
      return
    }
    let existing = pending.bestState ?? pending.lastState
    let accept = testRecorderShouldAcceptPublish(
      generation: state.generation,
      candidateCount: state.candidates.count,
      composing: state.composing,
      maxGenerationSeen: pending.maxGeneration,
      existingCandidateCount: existing?.candidates.count ?? 0,
      existingComposing: existing?.composing ?? false)
    if pending.events.count < Self.maxEventsPerStep {
      pending.events.append(.init(
        type: accept ? "candidate_update" : "candidate_update_degraded",
        generation: state.generation,
        phase: opCallDepth > 0 ? "synchronous" : "asynchronous"))
    }
    if accept {
      pending.maxGeneration = max(pending.maxGeneration, state.generation)
      pending.lastState = state
      if pending.bestState == nil
        || state.candidates.count
          >= (pending.bestState?.candidates.count ?? 0) {
        pending.bestState = state
      }
    }
    pendingStep = pending
  }

  // MARK: 提交 (VC insertTextPatch / 文档退格)

  public func noteCommitted(_ text: String) {
    lock.lock()
    defer { lock.unlock() }
    syncSessionLocked()
    guard sessionActive else { return }
    commits.noteCommitted(text)
  }

  public func noteDocumentDeleteBackward() {
    lock.lock()
    defer { lock.unlock() }
    guard sessionActive else { return }
    commits.noteDocumentDeleteBackward()
  }

  // MARK: 定稿与落盘

  @MainActor
  private func finalizePendingLocked() {
    guard let pending = pendingStep else { return }
    pendingStep = nil
    // 展开步取候选最全状态; 其余取最后接受的发布状态。
    // 都没有 (异步还没回来) 才现捕获, 并标未排空等迟到补。
    let state = (pending.op["type"] == "expandCandidates"
      ? (pending.bestState ?? pending.lastState)
      : (pending.lastState ?? pending.bestState))
      ?? context.map { captureStateLocked($0) }
      ?? initialState
    guard var finalState = state else { return }
    if pending.op["type"] == "expandCandidates" {
      finalState.expandedCandidates = finalState.candidates
    }
    finalState.committedTotal = commits.reportedTotal
    finalState.committedDelta = commits.delta(
      since: pending.committedTotalAtStart)
    finalState.lastCommitSeq = commits.seq
    let drained = context.map {
      $0.candidateFetchInFlightToken == nil && !$0.hasPendingEngineWork
    } ?? true
    // 没收到过本步发布 (lastState 空) 即使队列已空也算
    // 未排空: 发布可能还在路上, 迟到回写补定稿。
    let settled = drained && pending.lastState != nil
    steps.append(.init(
      operationId: pending.operationId, tMs: pending.tMs,
      op: pending.op, executedCalls: pending.executedCalls,
      events: pending.events, settled: settled,
      finalState: finalState))
    if !settled {
      awaitingSettle[pending.operationId] = steps.elements.count - 1
      // 环形缓冲截断会挪下标: 截断发生时旧映射作废,
      // 只保留刚写入这步 (其下标为末尾, 不受截断影响)。
      if steps.truncated {
        awaitingSettle = [pending.operationId: steps.elements.count - 1]
      }
    }
    stepsSinceFlush += 1
    if stepsSinceFlush >= Self.flushEverySteps {
      stepsSinceFlush = 0
      flushLocked(final: false)
    }
  }

  /// 键盘收起 / 设置导出前调用: 定稿当前步并落盘。
  @MainActor
  public func flush() {
    lock.lock()
    defer { lock.unlock() }
    syncSessionLocked()
    guard sessionActive else { return }
    finalizePendingLocked()
    flushLocked(final: false)
  }

  private func flushLocked(final: Bool) {
    // 兜底: 任何 flush 路径 (周期/收起/导出/关开关)
    // 前若子开关已开而捕获未启动, 先启动捕获再编码。
    if isSnapshotEnabled && !snapshotCaptureStarted {
      startSnapshotCaptureLocked(baseline: "flush-enable")
    }
    guard let initialState, !steps.elements.isEmpty else { return }
    let snapshotSteps = steps.elements
    let truncated = steps.truncated
    let startedAt = sessionStartedAt
    let flushedSessionId = sessionId
    let flushedBuild = sessionBuild
    let flushedAppVersion = sessionAppVersion
    let schemaId = context?.currentSchema?.schemaId ?? "unknown"
    let recency = capturedSessionRecency
    let memoryBaseline = capturedMemoryBaseline
    let baselineCommitted = commits.baseline
    let wantSnapshot = snapshotCaptureStarted
    // snapshotQueue 串行: 捕获任务在前, 编码在后,
    // 天然等捕获回填; 不阻塞按键路径。
    snapshotQueue.async { [weak self] in
      var snapshot: TestRecorderSchema.LearningSnapshot?
      if wantSnapshot {
        self?.lock.lock()
        snapshot = self?.capturedSnapshot
        self?.lock.unlock()
        if var snap = snapshot {
          if let recency {
            snap.sessionRecency = recency.0
            snap.sessionCommitCounter = recency.1
            if recency.0.isEmpty {
              snap.missing.append(
                "sessionRecency: 捕获时内存表为空 "
                  + "(键盘新会话或只提交过单字/标点), "
                  + "counter=\(recency.1)")
            }
          }
          if let memoryBaseline {
            snap.previousCommitChain = memoryBaseline.chain
            snap.previousCommitText = memoryBaseline.previousText
            snap.previousCommitAtMs = memoryBaseline.previousAtMs
          }
          let degraded = TestRecorderSchema
            .userdbDegradedReasons(payloads: snap.userdb.compactMap {
              p in Data(base64Encoded: p.base64).map {
                (name: p.name, data: $0)
              }
            })
          snap.snapshotDegraded = degraded.isEmpty ? nil : degraded
          snap.snapshotHash = TestRecorderSchema.computeSnapshotHash(
            files: snap.files, defaults: snap.defaults,
            userdb: snap.userdb,
            sessionRecency: snap.sessionRecency,
            sessionCommitCounter: snap.sessionCommitCounter,
            previousCommitChain: snap.previousCommitChain,
            previousCommitText: snap.previousCommitText,
            previousCommitAtMs: snap.previousCommitAtMs,
            snapshotDegraded: snap.snapshotDegraded,
            sha256: ClipboardSyncService.sha256)
          snapshot = snap
        }
      }
      let trace = TestRecorderSchema.Trace(
        schemaVersion: 1,
        kind: "qizi-consistency-trace",
        header: Self.makeHeader(
          startedAt: startedAt, schemaId: schemaId,
          truncated: truncated, snapshot: snapshot,
          baselineCommitted: baselineCommitted,
          sessionId: flushedSessionId, build: flushedBuild,
          appVersion: flushedAppVersion),
        initialState: initialState,
        steps: snapshotSteps,
        learningSnapshot: snapshot)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      guard let data = try? encoder.encode(trace),
            let url = Self.traceFileURL else { return }
      // 代次守卫: 异步编码期间已起新会话 (旧 trace
      // 已被新会话失效删除) 时, 本次旧会话落盘作废,
      // 不许把旧文件/旧标记写回盖掉新会话状态。
      if let self {
        self.lock.lock()
        let stillCurrent = self.sessionId == flushedSessionId
        self.lock.unlock()
        guard stillCurrent else { return }
      }
      do {
        try data.write(to: url, options: .atomic)
      } catch {
        return
      }
      // 落盘成功才写 flushed 标记: 导出双验的另一半。
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime]
      Self.writeSessionMarker(.init(
        sessionId: flushedSessionId, build: flushedBuild,
        state: "flushed",
        startedAt: formatter.string(from: startedAt),
        flushedAt: Self.isoNow(), steps: snapshotSteps.count))
    }
    _ = final
  }

  public static var traceFileURL: URL? {
    FileManager.default
      .containerURL(
        forSecurityApplicationGroupIdentifier:
          HamsterConstants.appGroupName)?
      .appendingPathComponent(traceFileName)
  }

  // MARK: 状态捕获 (与 Linux 模拟器 captureState 同口径)

  @MainActor
  private func captureStateLocked(
    _ ctx: RimeContext
  ) -> TestRecorderSchema.State {
    // 边栏列表现算 (与 UI 刷新同口径, 会更新点选快照)。
    let sidebar = ctx.getPinyinCandidates()
    let preedit = ctx.rimeContext?.composition.preedit ?? ""
    let segments = RimeContext.displaySegments(
      preedit: preedit, candidates: ctx.suggestions).segments
    let (_, remainingKeys) = ctx.sidebarRemainder()
    let derived = TestRecorderSchema.segmentStates(
      segments: segments, remainingKeys: remainingKeys,
      t9DigitCount: { RimeContext.t9DigitCode($0).count })
    let remainingPinyin = derived.targetIndex >= 0
      ? segments[derived.targetIndex...].joined(separator: "'") : ""
    let candidates = ctx.suggestions.prefix(Self.candidateCap)
      .enumerated().map { i, s in
        TestRecorderSchema.Candidate(
          displayIndex: i, rawIndex: s.index, text: s.text,
          title: s.title, comment: s.subtitle ?? "")
      }
    var rawCandidates: [TestRecorderSchema.Candidate] = []
    if let menu = ctx.rimeContext?.menu {
      let base = Int(menu.pageSize * menu.pageNo)
      rawCandidates = menu.candidates.prefix(Self.rawCandidateCap)
        .enumerated().map { i, c in
          TestRecorderSchema.Candidate(
            displayIndex: i, rawIndex: base + i,
            text: c.text ?? "", title: c.text ?? "",
            comment: c.comment ?? "")
        }
    }
    return TestRecorderSchema.State(
      inputDigits: ctx.getInputKeys(),
      preedit: preedit,
      t9UserInputKey: ctx.t9UserInputKey,
      segments: derived.segments,
      selectedSyllables: derived.segments
        .filter { $0.locked }.map { $0.syllable },
      committedDelta: "",
      committedTotal: commits.reportedTotal,
      remainingDigits: remainingKeys,
      remainingPinyin: remainingPinyin,
      sidebar: sidebar,
      sidebarTargetSegment: derived.targetIndex,
      candidates: candidates,
      expandedCandidates: nil,
      rawCandidates: rawCandidates,
      uiCandidates: Array(candidates.prefix(Self.uiCandidateCap)),
      composing: Rime.shared.status().isComposing,
      cursorOffset: ctx.getCaretPosition(),
      generation: ctx.candidateFetchToken,
      lastCommitSeq: commits.seq)
  }

  // MARK: 导出头 (flush 后台队列算, 不进热路径)

  private static func makeHeader(
    startedAt: Date, schemaId: String, truncated: Bool,
    snapshot: TestRecorderSchema.LearningSnapshot? = nil,
    baselineCommitted: String = "",
    sessionId: String = "", build: String = "",
    appVersion: String = ""
  ) -> TestRecorderSchema.Header {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    let info = Bundle.main.infoDictionary ?? [:]
    let journalHash = LearnedWordJournal.fileURL.flatMap {
      FileManager.default.sha256(filePath: $0.path)
    }
    return .init(
      // 会话开始时定格的版本/身份优先: 进程跨版本
      // 存活时 header 如实标会话所属 build, 导出侧
      // 按 build 不符拦截, 不冒充当前版本会话。
      appVersion: appVersion.isEmpty
        ? AppInfo.appVersion : appVersion,
      build: build.isEmpty
        ? (info["CFBundleVersion"] as? String ?? "unknown")
        : build,
      sessionId: sessionId.isEmpty ? nil : sessionId,
      // 包内无 commit 注入时如实 unknown, 不编造。
      gitCommit: info["QiziGitCommit"] as? String ?? "unknown",
      recordedAt: formatter.string(from: startedAt),
      deviceModel: deviceModelIdentifier(),
      iosVersion: ProcessInfo.processInfo.operatingSystemVersionString,
      layout: schemaId == "t9" ? "nine-key" : schemaId,
      rimeSchema: schemaId,
      // 引擎运行时真值优先 (Info.plist rimeVersion 在键盘
      // 扩展 bundle 里没有、主 App 里是陈旧值 1.9.0,
      // 实际 librime 1.8.5+补丁); 都取不到保持 unknown。
      librimeVersion: {
        let runtime = Rime.shared.version()
        if !runtime.isEmpty { return runtime }
        return AppInfo.rimeVersion.isEmpty
          ? "unknown" : AppInfo.rimeVersion
      }(),
      settings: [
        // 智能纠错常开 (去容错开关), 字段保留恒 true 兼容旧 trace 比对。
        "tolerance": true,
        "smartRanking": UserDefaults.hamster.smartCandidateRankingEnabled,
        "association": UserDefaults.hamster.associationSuggestionsEnabled,
        "inputStatistics": UserDefaults.hamster.inputStatisticsEnabled,
      ],
      learning: .init(
        frozenDuringRecording: true,
        memoryWords: LearnedWordJournal.diagnostics().entryCount,
        suppressions: InputStatisticsStore.currentSuppressedWords().count,
        // 种子标记 qiziSeedMemoryAppliedV4, 升版同步改这里。
        seedVersion: "V4",
        // 有快照时 snapshotHash = 快照总哈希 (与
        // learningSnapshot.snapshotHash 相同, 对比器双验);
        // 无快照退回旧口径 journal 文件哈希。
        snapshotHash: snapshot?.snapshotHash
          ?? ((journalHash?.isEmpty == false) ? journalHash : nil),
        snapshotIncluded: snapshot != nil),
      resources: resourceHashes(),
      resourceContents: resourceCustomContents(),
      truncated: truncated,
      baselineCommitted: baselineCommitted,
      notes: [
        "uiCandidates=显示候选前6近似",
        "rawCandidates=引擎当前页",
        "candidates上限60, 展开步expandedCandidates为展开后完整列表",
        "resourceContents含*.custom.yaml配置内容(对比器对齐环境)",
        "userdb 临时副本自键盘下次启动生效",
        "settled=false步finalState为中间态, 对比器跳过状态对比",
        snapshot != nil
          ? "learningSnapshot含学习基线原始载荷(记忆词/联想/上下文/置顶抑制/userdb), 仅本机手动导出"
          : "未附学习快照(子开关关或捕获未启动), 排序差异可能源于学习状态",
      ])
  }

  private static func deviceModelIdentifier() -> String {
    var systemInfo = utsname()
    uname(&systemInfo)
    let mirror = Mirror(reflecting: systemInfo.machine)
    return String(mirror.children.compactMap {
      ($0.value as? Int8).flatMap {
        $0 == 0 ? nil : Character(UnicodeScalar(UInt8($0)))
      }
    })
  }

  /// 设备实际运行资源文件定位: userData/sharedSupport
  /// 递归按文件名找 (userData 优先)。
  private static func resourceFiles() -> [String: URL] {
    let names = [
      "t9.schema.yaml", "t9.custom.yaml",
      "rime_ice.schema.yaml", "rime_ice.custom.yaml",
      "base.dict.yaml", "ext.dict.yaml", "8105.dict.yaml",
      "tencent.dict.yaml", "others.dict.yaml",
      "hamster_supplemental.dict.yaml",
      "hamster-chat-zh-hans.gram", "default.custom.yaml",
    ]
    let roots = [
      FileManager.appGroupUserDataDirectoryURL,
      FileManager.sandboxUserDataDirectory,
      FileManager.appGroupSharedSupportDirectoryURL,
    ]
    var found: [String: URL] = [:]
    for root in roots {
      guard let enumerator = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: nil) else { continue }
      for case let url as URL in enumerator
      where names.contains(url.lastPathComponent)
        && found[url.lastPathComponent] == nil {
        found[url.lastPathComponent] = url
      }
    }
    return found
  }

  private static func resourceHashes() -> [String: String?] {
    let found = resourceFiles()
    var result: [String: String?] = [:]
    for (name, url) in found {
      let hash = FileManager.default.sha256(filePath: url.path)
      result[name] = hash.isEmpty ? nil : hash
    }
    // 固定清单里没找到的也占位 nil, 对比器报缺失。
    for name in [
      "t9.schema.yaml", "t9.custom.yaml", "rime_ice.schema.yaml",
      "rime_ice.custom.yaml", "base.dict.yaml", "ext.dict.yaml",
      "8105.dict.yaml", "tencent.dict.yaml", "others.dict.yaml",
      "hamster_supplemental.dict.yaml",
      "hamster-chat-zh-hans.gram", "default.custom.yaml",
    ] where result[name] == nil {
      result[name] = nil
    }
    return result
  }

  /// *.custom.yaml 内容附带 (生成型小配置): 对比器重放前
  /// 覆盖 harness 数据, 环境先验改内容对齐后校验。
  /// 上限 64KB/文件, 非 UTF-8/超限不附 (哈希仍在)。
  private static func resourceCustomContents() -> [String: String] {
    var result: [String: String] = [:]
    for (name, url) in resourceFiles()
    where name.hasSuffix(".custom.yaml") {
      guard let data = try? Data(contentsOf: url),
            data.count <= 65536,
            let text = String(data: data, encoding: .utf8)
      else { continue }
      result[name] = text
    }
    return result
  }

  // MARK: 学习快照捕获 (snapshotQueue 后台, 不进热路径)

  /// 捕获学习基线原始载荷。格式选 trace 内嵌而非 zip:
  /// 沿用现有单文件导出/分享路径, 对比器一次解析;
  /// 代价 base64 膨胀 1/3, 以总上限 24MB 封顶 (超限
  /// 先弃 userdb 并标注 missing, 其余小载荷保留)。
  /// sessionRecency 内存态不在此取 (首个 op 合并)。
  private static func captureLearningSnapshot(
    baseline: String
  ) -> TestRecorderSchema.LearningSnapshot {
    var missing: [String] = []
    var total = 0
    func payload(name: String, data: Data)
      -> TestRecorderSchema.SnapshotPayload? {
      if data.count > snapshotFileCapBytes {
        missing.append("\(name): \(data.count) 字节超单文件上限跳过")
        return nil
      }
      total += data.count
      return .init(
        name: name, sha256: ClipboardSyncService.sha256(data),
        base64: data.base64EncodedString())
    }
    func filePayload(name: String, url: URL?)
      -> TestRecorderSchema.SnapshotPayload? {
      guard let url, let data = try? Data(contentsOf: url) else {
        missing.append("\(name): 文件不存在或读不到")
        return nil
      }
      return payload(name: name, data: data)
    }

    let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier:
        HamsterConstants.appGroupName)
    var files: [TestRecorderSchema.SnapshotPayload] = []
    // 记忆词日志 (词/码/拼音/次数/时间) + 上下文频次:
    // App Group 容器根, 与两 Store 的 fileURL 同口径。
    for name in ["learned-words.json", "context-freq.json"] {
      if let p = filePayload(
        name: name, url: container?.appendingPathComponent(name)) {
        files.append(p)
      }
    }
    // custom_phrase 影响个人词排序, 与 custom.yaml 一并
    // 对齐环境 (显式编辑不冻结, 中途改动 baseline 标注)。
    let userDataRoots = [
      FileManager.appGroupUserDataDirectoryURL,
      FileManager.sandboxUserDataDirectory,
    ]
    for name in ["custom_phrase.txt", "custom_phrase_t9.txt"] {
      let url = userDataRoots
        .map { $0.appendingPathComponent(name) }
        .first { FileManager.default.fileExists(atPath: $0.path) }
      if let p = filePayload(name: name, url: url) {
        files.append(p)
      }
    }

    // 共享 defaults 原始 Data: 联想/置顶/抑制/覆盖层/
    // 待忘记。键名与 UserDefaults+ 私有常量同值, 改键
    // 必须同步这里 (对比器按同键装入模拟器 defaults)。
    var defaults: [TestRecorderSchema.SnapshotPayload] = []
    let defaultsKeys = [
      "com.ihsiao.apps.Hamster.UserDefault.keys.learnedAssociations",
      "com.ihsiao.apps.Hamster.UserDefault.keys.pinnedCandidates",
      "com.ihsiao.apps.Hamster.UserDefault.keys.suppressedCandidates",
      "com.ihsiao.apps.Hamster.UserDefault.keys.pendingForgetCandidates",
      "com.ihsiao.apps.Hamster.UserDefault.keys.personalWordOverlays",
    ]
    for key in defaultsKeys {
      if let data = UserDefaults.hamster.data(forKey: key),
         let p = payload(name: key, data: data) {
        defaults.append(p)
      } else {
        missing.append("defaults \(key): 无数据 (空表不附)")
      }
    }
    // 上下文清空代次 (整数): 载荷为十进制文本, 键名
    // #int 后缀供对比器区分装入方式。
    let epochKey =
      "com.ihsiao.apps.Hamster.UserDefault.keys.contextFreqClearEpoch"
    if let p = payload(
      name: epochKey + "#int",
      data: Data("\(UserDefaults.hamster.integer(forKey: epochKey))".utf8)) {
      defaults.append(p)
    }

    // 引擎 userdb: 取真目录 (记录期间引擎写临时副本,
    // 真目录静止 = 基线; 未重启键盘时引擎仍指真目录,
    // LevelDB 可能在写, 逐文件哈希可验, 一致性尽力
    // 而为)。禁止热复制的替代: 不复制目录, 只读文件
    // 字节进快照; 读不到逐个标注。
    var userdb: [TestRecorderSchema.SnapshotPayload] = []
    // 引擎实际目录优先: 记录开启后引擎指临时副本,
    // 副本含历次记录会话学习, 与真目录已漂移; 快照取
    // 真目录会与引擎排序状态对不上 (254 写/我们跟
    // 残余分歧根因候选)。副本存在且含 userdb 时取副本,
    // 否则真目录 (未重启键盘引擎仍指真目录)。
    let recorderCopy = container?.appendingPathComponent(
      "consistency-recorder-userdata", isDirectory: true)
    let userdbRoots = [recorderCopy].compactMap { $0 }
      + userDataRoots
    let userdbRoot = userdbRoots.first { root in
      (try? FileManager.default.contentsOfDirectory(
        atPath: root.path))?.contains {
          $0.hasSuffix(".userdb")
        } ?? false
    }
    if let userdbRoot,
       let enumerator = FileManager.default.enumerator(
         at: userdbRoot, includingPropertiesForKeys: [.fileSizeKey]) {
      var urls: [URL] = []
      for case let url as URL in enumerator {
        let rel = url.path.replacingOccurrences(
          of: userdbRoot.path + "/", with: "")
        if rel.contains(".userdb/") || rel.hasSuffix(".userdb.txt") {
          urls.append(url)
        }
      }
      // CURRENT/MANIFEST 先读, 日志最后读: 写并发时
      // LevelDB 靠日志恢复, 顺序降低不一致窗口。
      urls.sort {
        let rank: (URL) -> Int = {
          $0.lastPathComponent.hasSuffix(".log") ? 2
            : ($0.lastPathComponent == "CURRENT" ? 0 : 1)
        }
        return (rank($0), $0.path) < (rank($1), $1.path)
      }
      for url in urls {
        let rel = url.path.replacingOccurrences(
          of: userdbRoot.path + "/", with: "")
        guard let data = try? Data(contentsOf: url) else {
          missing.append("userdb \(rel): 读不到")
          continue
        }
        if total + data.count > snapshotTotalCapBytes {
          missing.append(
            "userdb: 总量超 \(snapshotTotalCapBytes) 字节上限, "
              + "剩余文件跳过 (首个 \(rel))")
          break
        }
        if let p = payload(name: rel, data: data) {
          userdb.append(p)
        }
      }
      if userdb.isEmpty {
        missing.append("userdb: 目录内无可读文件")
      }
    } else {
      missing.append("userdb: 真目录下无 *.userdb (未学习或无完全访问)")
    }

    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    var snapshot = TestRecorderSchema.LearningSnapshot(
      version: 1,
      capturedAt: formatter.string(from: Date()),
      baseline: baseline,
      files: files, defaults: defaults, userdb: userdb,
      sessionRecency: [], sessionCommitCounter: 0,
      previousCommitChain: nil, previousCommitText: nil,
      previousCommitAtMs: nil, snapshotDegraded: nil,
      missing: missing, totalBytes: total, snapshotHash: "")
    snapshot.snapshotHash = TestRecorderSchema.computeSnapshotHash(
      files: files, defaults: defaults, userdb: userdb,
      sessionRecency: [], sessionCommitCounter: 0,
      sha256: ClipboardSyncService.sha256)
    return snapshot
  }

  // MARK: 引擎 userdb 临时副本 (startNow 调用)

  /// 记录开启时引擎 userDataDir 改指临时副本: 首次把
  /// 真目录整份复制过去 (APFS clone, 失败回退真目录),
  /// 之后复用同一副本 (跨键盘重启保持同一基线);
  /// 关开关后设置页导出时清理副本 (见设置页)。
  /// 已有记忆照常参与 (副本含 userdb 快照), 记录期间
  /// 引擎学习只写副本, 真 userdb 不动。
  /// 跨版本失效 (262): 副本旁有 build 戳文件, 戳缺失
  /// (262 前旧副本) 或 build 与当前不符时整份重拷——
  /// 旧版本副本的 schema/custom 资源与 userdb 基线
  /// 不能冒充新版本会话环境。同版本内仍复用保基线。
  private struct UserDataCopyStamp: Codable {
    var build: String
    var createdAt: String
  }

  private static func userDataCopyStampURL(
    container: URL
  ) -> URL {
    container.appendingPathComponent(
      "consistency-recorder-userdata.stamp.json")
  }

  public static func recorderUserDataDirectory(
    realDirectory: URL
  ) -> URL {
    guard LearningFreeze.isFrozen else { return realDirectory }
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier:
        HamsterConstants.appGroupName) else { return realDirectory }
    let copy = container.appendingPathComponent(
      "consistency-recorder-userdata", isDirectory: true)
    let stampURL = userDataCopyStampURL(container: container)
    if FileManager.default.fileExists(atPath: copy.path) {
      let stamp = (try? Data(contentsOf: stampURL)).flatMap {
        try? JSONDecoder().decode(
          UserDataCopyStamp.self, from: $0)
      }
      if stamp?.build == currentBuild {
        // 0xdead10cc 防护: 副本 userdb 同样降保护等级。
        FileManager.applyUntilFirstUserAuthenticationProtection(roots: [copy])
        return copy
      }
      // 旧版本/无戳副本: 引擎尚未打开它 (startNow
      // 调用点在引擎初始化前), 整份删除后重拷。
      try? FileManager.default.removeItem(at: copy)
      try? FileManager.default.removeItem(at: stampURL)
    }
    do {
      try FileManager.default.copyItem(at: realDirectory, to: copy)
      FileManager.applyUntilFirstUserAuthenticationProtection(roots: [copy])
      if let data = try? JSONEncoder().encode(
        UserDataCopyStamp(
          build: currentBuild, createdAt: isoNow())) {
        try? data.write(to: stampURL, options: .atomic)
      }
      return copy
    } catch {
      return realDirectory
    }
  }

  public static func removeRecorderUserDataCopy() {
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier:
        HamsterConstants.appGroupName) else { return }
    try? FileManager.default.removeItem(
      at: container.appendingPathComponent(
        "consistency-recorder-userdata", isDirectory: true))
    try? FileManager.default.removeItem(
      at: userDataCopyStampURL(container: container))
  }
}
