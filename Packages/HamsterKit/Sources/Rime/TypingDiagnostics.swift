//
//  TypingDiagnostics.swift
//  HamsterKit
//
//  栖字打字卡顿诊断 (本地 only, 随输入统计导出):
//  用户感觉「卡卡的」分不清是掉帧还是触摸丢失, 这里把
//  三件事分开量, 聚合后进统计导出 JSON 的
//  typingDiagnostics 字段, 不记任何输入内容:
//
//  - 按键延迟: 触摸按下 (UITouch.timestamp) -> 候选更新
//    (RimeContext.syncContext 返回、suggestions 已赋值,
//    候选栏 reload/渲染在下一轮 runloop, 由帧统计覆盖)。
//    字符键是松手才输入 (standardPressAction 只有退格),
//    所以同时拆 dwellMs (按下->松手处理开始, 手指停留)
//    与 releaseToCandidateMs (松手->候选更新, 纯处理),
//    总延迟高但处理低 = 松手触发的体感, 不是算力问题。
//    分段另记 engineInputMs (librime inputKey 本体,
//    enable_correction 纠错展开的成本在这里)、
//    syncContextMs (取候选+全部显示层重排)、
//    rerankPipelineMs (假完整/触点/上下文/全拼沉底四层)、
//    pinnedLayerMs (置顶/抑制/覆盖层)。
//  - 帧卡顿: 键盘可见期间 CADisplayLink 帧间隔,
//    >25ms / >50ms 计数 + 最差一帧 + 名义帧间隔
//    (targetTimestamp 差, 判断当前是 60/120Hz)。
//    262 起声明 preferredFrameRateRange 80-120 偏好 120
//    (此前不声明默认 60Hz, nominalFrameMs 实测 16.48)。
//  - 触摸丢失: 同键第二指按下被丢弃、已按下状态重复
//    press、ended/cancelled 无映射 (孤儿)、cancelled 被
//    当 release 处理、双指 rollover 提前释放旧键、
//    touchesMoved 合并采样数 (coalescedTouches 额外
//    样本, 主线程跟不上时系统合并 moved 的证据)、
//    按下后无候选更新 (被下一次按下顶替/超时)。
//
//  聚合口径: 延迟用直方图桶 (上界 ms 见 bucketBoundsMs)
//  跨键盘进程会话累积, avg 由总和算, p95 取累计达 95%
//  的桶上界 (近似, 落在最后一桶时报 max), max 精确。
//  存储: App Group 根目录 typing-diagnostics.json,
//  键盘侧内存聚合, 至多每 5 秒在后台队列原子写一次
//  (键盘收起时补刷), 主线程每键只做几次数组自增。
//  开关与输入统计共用 (inputStatisticsEnabled, 关=停记
//  且不启帧监控); 清空统计时代次 (clearEpoch) 变化,
//  键盘侧下一次按下时重置聚合, 不把旧数据写回。
//
//  build 分段 (279): 聚合带 buildVersion (记录版,
//  AppInfo.appVersion 同串)。键盘侧装载时发现版变了
//  (含旧文件无版号 = 279 前多版混合), 把旧聚合摘要
//  归档进 previousBuilds (最近 5 段, 去掉 notes/hourly/
//  sessions/worstSpikes/recentKeys 这些只看当版的),
//  当前段从零起算 since=切换时刻——累计直方图不再
//  跨版混合, 增量直接读当前段, 对比读 previousBuilds。
//  主 App 导出只读不写: 键盘还没在新版记过时, 导出
//  的 typingDiagnostics.buildVersion 是旧版 (与顶层
//  exportedByBuildVersion 不同即未切换, 归属仍明确)。
//  清空统计连 previousBuilds 一并清 (clearEpoch 重置)。
//

import Foundation
import UIKit

/// 一组延迟样本的直方图聚合 (可持久化、可跨会话合并)。
public struct TypingLatencyHistogram: Codable, Equatable {
  /// 桶上界 (ms), 最后一桶为 >500。
  public static let bucketBoundsMs: [Double] =
    [1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 25, 33, 50, 75, 100, 150, 250, 500]

  public var count: Int = 0
  public var sumMs: Double = 0
  public var maxMs: Double = 0
  /// 与 bucketBoundsMs 等长 + 1 (最后一格溢出桶)。
  public var buckets: [Int] =
    Array(repeating: 0, count: TypingLatencyHistogram.bucketBoundsMs.count + 1)

  public init() {}

  public mutating func record(ms: Double) {
    guard ms.isFinite, ms >= 0 else { return }
    count += 1
    sumMs += ms
    maxMs = max(maxMs, ms)
    let index = Self.bucketBoundsMs.firstIndex { ms <= $0 } ?? Self.bucketBoundsMs.count
    if index < buckets.count { buckets[index] += 1 }
  }

  public var averageMs: Double? {
    count > 0 ? sumMs / Double(count) : nil
  }

  /// p95 近似: 累计样本达 95% 的桶上界; 落溢出桶报 max。
  public var p95Ms: Double? {
    guard count > 0 else { return nil }
    let target = Int((Double(count) * 0.95).rounded(.up))
    var cumulative = 0
    for (index, bucketCount) in buckets.enumerated() {
      cumulative += bucketCount
      if cumulative >= target {
        return index < Self.bucketBoundsMs.count
          ? Self.bucketBoundsMs[index] : maxMs
      }
    }
    return maxMs
  }

  public var summary: TypingLatencySummary {
    TypingLatencySummary(
      count: count,
      avgMs: averageMs.map { ($0 * 100).rounded() / 100 },
      p95Ms: p95Ms,
      maxMs: count > 0 ? (maxMs * 100).rounded() / 100 : nil)
  }
}

/// 导出用的一组延迟摘要 (avg/p95/max, 单位 ms)。
public struct TypingLatencySummary: Codable, Equatable {
  public var count: Int
  public var avgMs: Double?
  public var p95Ms: Double?
  public var maxMs: Double?

  public init(count: Int, avgMs: Double?, p95Ms: Double?, maxMs: Double?) {
    self.count = count
    self.avgMs = avgMs
    self.p95Ms = p95Ms
    self.maxMs = maxMs
  }
}

/// 导出用的打字诊断聚合 (typingDiagnostics 字段)。
public struct TypingDiagnosticsSummary: Codable, Equatable {
  /// 聚合起始/最近更新 (ISO8601)。
  public var since: String
  public var updatedAt: String
  /// 按下 -> 候选更新总延迟。
  public var touchToCandidateMs: TypingLatencySummary
  /// 按下 -> 松手处理开始 (手指停留; 字符键松手才输入)。
  public var dwellMs: TypingLatencySummary
  /// 松手处理开始 -> 候选更新 (纯处理)。
  public var releaseToCandidateMs: TypingLatencySummary
  /// librime inputKey/inputKeyCode 本体。
  public var engineInputMs: TypingLatencySummary
  /// syncContext 全程 (取候选 + 显示层重排 + 对齐高亮)。
  public var syncContextMs: TypingLatencySummary
  /// 假完整/触点/上下文/全拼沉底四层重排。
  public var rerankPipelineMs: TypingLatencySummary
  /// 置顶/抑制/个人词库覆盖层。
  public var pinnedLayerMs: TypingLatencySummary
  /// 候选抓取 (librime candidate iterator, 强制生成 N 个候选)。
  public var candidateFetchMs: TypingLatencySummary?
  /// 高亮对齐 (Home/Down 键移动引擎高亮)。
  public var alignHighlightMs: TypingLatencySummary?
  /// 按组字长度分桶 (1-8/9-14/15-24/25+ 码) 的
  /// engineInput / syncContext 与候选抓取耗时,
  /// 看长句延迟涨在哪段 (2026-12-22 导出只有总
  /// engineInput avg18.15/p95 75, 分不出长度贡献)。
  public var byInputLength: [TypingLengthBucketSummary]?
  /// 异步引擎流水线 (长组字后台队列) 操作数与
  /// 入队->后台开始执行的排队等待, 验证长句键
  /// 是否真离开主线程、积压有多深。
  public var asyncEngineOps: Int?
  public var asyncQueueWaitMs: TypingLatencySummary?
  /// 智能纠错候选展示次数 / 被点选次数 (字段名保留兼容旧导出)。
  public var toleranceShown: Int?
  public var toleranceHit: Int?
  /// 键盘可见期间帧数 / >25ms / >50ms / 最差帧 / 名义帧间隔。
  public var frameCount: Int
  public var frameHitchesOver25Ms: Int
  public var frameHitchesOver50Ms: Int
  public var worstFrameMs: Double?
  public var nominalFrameMs: Double?
  /// 键盘可见累计时长 (帧间隔求和, 秒)。
  public var keyboardVisibleSeconds: Double
  /// 触摸计数 (口径见文件头)。
  public var touchDowns: Int
  public var pressesDroppedSameButton: Int
  public var pressesDroppedAlreadyPressed: Int
  public var touchesEndedOrphaned: Int
  public var touchesCancelledAsRelease: Int
  public var rolloverReleases: Int
  public var coalescedMovedSamples: Int
  public var keysWithoutCandidateUpdate: Int
  public var candidateUpdates: Int
  /// 口径说明, 随导出一起走, 免得事后猜。
  public var notes: [String]
  /// 262 卡顿检测: 上屏段 / 候选渲染段 (下一帧) 耗时。
  public var commitMs: TypingLatencySummary?
  /// 上屏三分段: userdb落盘F24 / 记忆+统计+联想学习 / reset+联想展示。
  public var commitFlushMs: TypingLatencySummary?
  public var commitLearnMs: TypingLatencySummary?
  public var commitAssocMs: TypingLatencySummary?
  public var candidateRenderMs: TypingLatencySummary?
  /// 陈旧影子/容错操作被跳过次数 (队列去陈旧生效证据)。
  public var skippedStaleOps: Int?
  /// 最近一次采样的记忆词数 / 候选池大小。
  public var memoryWords: Int?
  public var candidatePoolSize: Int?
  /// 按小时分桶 (最近 48 小时, 看越用越卡的时间曲线)。
  public var hourly: [TypingHourBucketSummary]?
  /// 按键盘弹出会话分桶 (最近 20 次, 刚装/刚弹出 vs 久用)。
  public var sessions: [TypingSessionBucketSummary]?
  /// 最差尖峰 top20 (只记数字上下文, 不记输入内容)。
  public var worstSpikes: [TypingSpikeSummary]?
  /// 最近 200 键逐键时间线 (只记数字, 不记输入内容)。
  public var recentKeys: [TypingKeyTimelineSummary]?
  /// 263 卡顿补充 (用户 2026-12-28: 候选半秒才稳定/
  /// 点候选没反应/按键动画延迟): 主线程同步段、流水线
  /// 主段、点选总耗时/排队、按下/松手到下一帧、候选
  /// 同输入多波合并的稳定时长与波次数。
  public var mainBlockMs: TypingLatencySummary?
  public var mainPhaseMs: TypingLatencySummary?
  public var candidateTapMs: TypingLatencySummary?
  public var candidateTapQueueMs: TypingLatencySummary?
  public var pressToFrameMs: TypingLatencySummary?
  public var releaseToFrameMs: TypingLatencySummary?
  public var candidateSettleMs: TypingLatencySummary?
  public var candidateWaves: TypingLatencySummary?
  public var candidateTapDropped: Int?
  public var candidateTapDirectCommit: Int?
  /// 本段聚合的 build 版 (279); nil = 279 前旧聚合
  /// (多版混合) 或无版本信息。旧导出无此字段。
  public var buildVersion: String? = nil
  /// 之前各版的归档段 (279, 最近 5 段, 旧->新);
  /// 每段 buildVersion 标明归属, notes/hourly/sessions/
  /// worstSpikes/recentKeys 已剥掉 (只看当版)。
  public var previousBuilds: [TypingDiagnosticsSummary]? = nil
}

/// 一小时的延迟分桶。
public struct TypingHourBucketSummary: Codable, Equatable {
  public var hour: String
  public var keys: Int
  public var releaseToCandidateMs: TypingLatencySummary
  public var engineInputMs: TypingLatencySummary
  public var syncContextMs: TypingLatencySummary
  public var commitMs: TypingLatencySummary
  public var hitchesOver25Ms: Int
  public var memoryWords: Int
}

/// 一次键盘弹出会话的延迟分桶。
public struct TypingSessionBucketSummary: Codable, Equatable {
  public var startedAt: String
  public var keys: Int
  public var releaseToCandidateMs: TypingLatencySummary
  public var syncContextMs: TypingLatencySummary
  public var commitMs: TypingLatencySummary
  public var hitchesOver25Ms: Int
  public var memoryWords: Int
}

/// 一次尖峰的数字上下文 (无输入内容)。
public struct TypingSpikeSummary: Codable, Equatable {
  public var at: String
  public var kind: String
  public var ms: Double
  public var inputLength: Int
  public var candidatePoolSize: Int
  public var memoryWords: Int
  public var queueWaitMs: Double
  public var engineMs: Double
  public var syncMs: Double
}

/// 一键时间线 (无输入内容): 触摸停留/排队/引擎/同步/渲染。
public struct TypingKeyTimelineSummary: Codable, Equatable {
  public var at: String
  public var inputLength: Int
  public var dwellMs: Double
  public var queueWaitMs: Double
  public var engineMs: Double
  public var syncMs: Double
  public var releaseToCandidateMs: Double
  public var candidatePoolSize: Int
  public var memoryWords: Int
}

/// 一个组字长度桶的延迟摘要。
public struct TypingLengthBucketSummary: Codable, Equatable {
  public var bucket: String
  /// librime inputKey 本体 (旧导出无此字段, 可选)。
  public var engineInputMs: TypingLatencySummary?
  public var syncContextMs: TypingLatencySummary
  public var candidateFetchMs: TypingLatencySummary
}

struct TypingHourBucket: Codable, Equatable {
  var hourStart: Date
  var keys: Int = 0
  var release = TypingLatencyHistogram()
  var engine = TypingLatencyHistogram()
  var sync = TypingLatencyHistogram()
  var commit = TypingLatencyHistogram()
  var hitches25: Int = 0
  var memoryWords: Int = 0
}

struct TypingSessionBucket: Codable, Equatable {
  var startedAt: Date
  var keys: Int = 0
  var release = TypingLatencyHistogram()
  var sync = TypingLatencyHistogram()
  var commit = TypingLatencyHistogram()
  var hitches25: Int = 0
  var memoryWords: Int = 0
}

/// 持久化聚合 (typing-diagnostics.json 本体)。
struct TypingDiagnosticsAggregate: Codable, Equatable {
  var clearEpoch: Int = 0
  var since: Date = Date()
  var updatedAt: Date = Date()
  var touchToCandidate = TypingLatencyHistogram()
  var dwell = TypingLatencyHistogram()
  var releaseToCandidate = TypingLatencyHistogram()
  var engineInput = TypingLatencyHistogram()
  var syncContext = TypingLatencyHistogram()
  var rerankPipeline = TypingLatencyHistogram()
  var pinnedLayer = TypingLatencyHistogram()
  var candidateFetch = TypingLatencyHistogram()
  var alignHighlight = TypingLatencyHistogram()
  /// 长度桶: [1-8, 9-14, 15-24, 25+] 码。
  var engineByLength = Array(repeating: TypingLatencyHistogram(), count: 4)
  var syncByLength = Array(repeating: TypingLatencyHistogram(), count: 4)
  var fetchByLength = Array(repeating: TypingLatencyHistogram(), count: 4)
  var asyncEngineOps: Int = 0
  var asyncQueueWait = TypingLatencyHistogram()
  var toleranceShown: Int = 0
  var toleranceHit: Int = 0
  var frameCount: Int = 0
  var frameHitchesOver25Ms: Int = 0
  var frameHitchesOver50Ms: Int = 0
  var worstFrameMs: Double = 0
  var nominalFrameSumMs: Double = 0
  var nominalFrameCount: Int = 0
  var visibleMs: Double = 0
  var touchDowns: Int = 0
  var pressesDroppedSameButton: Int = 0
  var pressesDroppedAlreadyPressed: Int = 0
  var touchesEndedOrphaned: Int = 0
  var touchesCancelledAsRelease: Int = 0
  var rolloverReleases: Int = 0
  var coalescedMovedSamples: Int = 0
  var keysWithoutCandidateUpdate: Int = 0
  var candidateUpdates: Int = 0
  // 262 卡顿检测 (全部封顶, 只记数字):
  var commit = TypingLatencyHistogram()
  var commitFlush = TypingLatencyHistogram()
  var commitLearn = TypingLatencyHistogram()
  var commitAssoc = TypingLatencyHistogram()
  var candidateRender = TypingLatencyHistogram()
  var skippedStaleOps: Int = 0
  var lastMemoryWords: Int = 0
  var lastCandidatePoolSize: Int = 0
  var hourly: [TypingHourBucket] = []
  var sessions: [TypingSessionBucket] = []
  var worstSpikes: [TypingSpikeSummary] = []
  var recentKeys: [TypingKeyTimelineSummary] = []
  // 263 卡顿补充:
  var mainBlock = TypingLatencyHistogram()
  var mainPhase = TypingLatencyHistogram()
  var candidateTap = TypingLatencyHistogram()
  var candidateTapQueue = TypingLatencyHistogram()
  var pressToFrame = TypingLatencyHistogram()
  var releaseToFrame = TypingLatencyHistogram()
  var candidateSettle = TypingLatencyHistogram()
  var candidateWaves = TypingLatencyHistogram()
  var candidateTapDropped: Int = 0
  var candidateTapDirectCommit: Int = 0
  // 279 build 分段:
  var buildVersion: String? = nil
  var previousBuilds: [TypingDiagnosticsSummary] = []

  /// 是否记过任何数据 (空聚合换版不归档, 只换标)。
  var hasRecordedData: Bool {
    touchDowns > 0 || candidateUpdates > 0 || frameCount > 0
  }

  /// 换版分段 (279): current 为 nil (无版本信息) 或与
  /// 本段同版时原样返回; 版变了把本段摘要归档进
  /// previousBuilds (封顶 5 段丢最旧), 返回新版空聚合
  /// (since=now)。旧聚合 buildVersion=nil 同样归档为
  /// nil 段 (279 前混合数据, 不冒充任何一版)。
  func segmentedForBuild(
    _ current: String?, clearEpoch: Int, now: Date = Date()
  ) -> TypingDiagnosticsAggregate {
    guard let current, current != buildVersion else { return self }
    var archived = previousBuilds
    if hasRecordedData {
      var segment = summary
      segment.notes = []
      segment.hourly = nil
      segment.sessions = nil
      segment.worstSpikes = nil
      segment.recentKeys = nil
      segment.previousBuilds = nil
      archived.append(segment)
      if archived.count > 5 {
        archived.removeFirst(archived.count - 5)
      }
    }
    var fresh = TypingDiagnosticsAggregate(clearEpoch: clearEpoch)
    fresh.since = now
    fresh.updatedAt = now
    fresh.buildVersion = current
    fresh.previousBuilds = archived
    return fresh
  }

  var summary: TypingDiagnosticsSummary {
    let iso = ISO8601DateFormatter()
    return TypingDiagnosticsSummary(
      since: iso.string(from: since),
      updatedAt: iso.string(from: updatedAt),
      touchToCandidateMs: touchToCandidate.summary,
      dwellMs: dwell.summary,
      releaseToCandidateMs: releaseToCandidate.summary,
      engineInputMs: engineInput.summary,
      syncContextMs: syncContext.summary,
      rerankPipelineMs: rerankPipeline.summary,
      pinnedLayerMs: pinnedLayer.summary,
      candidateFetchMs: candidateFetch.summary,
      alignHighlightMs: alignHighlight.summary,
      byInputLength: (0..<4).map { index in
        TypingLengthBucketSummary(
          bucket: ["1-8", "9-14", "15-24", "25+"][index],
          engineInputMs: (index < engineByLength.count
            ? engineByLength[index] : TypingLatencyHistogram()).summary,
          syncContextMs: (index < syncByLength.count
            ? syncByLength[index] : TypingLatencyHistogram()).summary,
          candidateFetchMs: (index < fetchByLength.count
            ? fetchByLength[index] : TypingLatencyHistogram()).summary)
      },
      asyncEngineOps: asyncEngineOps,
      asyncQueueWaitMs: asyncQueueWait.summary,
      toleranceShown: toleranceShown,
      toleranceHit: toleranceHit,
      frameCount: frameCount,
      frameHitchesOver25Ms: frameHitchesOver25Ms,
      frameHitchesOver50Ms: frameHitchesOver50Ms,
      worstFrameMs: frameCount > 0 ? (worstFrameMs * 100).rounded() / 100 : nil,
      nominalFrameMs: nominalFrameCount > 0
        ? ((nominalFrameSumMs / Double(nominalFrameCount)) * 100).rounded() / 100
        : nil,
      keyboardVisibleSeconds: (visibleMs / 10).rounded() / 100,
      touchDowns: touchDowns,
      pressesDroppedSameButton: pressesDroppedSameButton,
      pressesDroppedAlreadyPressed: pressesDroppedAlreadyPressed,
      touchesEndedOrphaned: touchesEndedOrphaned,
      touchesCancelledAsRelease: touchesCancelledAsRelease,
      rolloverReleases: rolloverReleases,
      coalescedMovedSamples: coalescedMovedSamples,
      keysWithoutCandidateUpdate: keysWithoutCandidateUpdate,
      candidateUpdates: candidateUpdates,
      notes: [
        "touchToCandidate = UITouch.timestamp to suggestions assigned in syncContext (candidate bar reload/render is next runloop, covered by frame hitches)",
        "character keys input on release, not press: dwellMs is finger dwell, releaseToCandidateMs is processing only",
        "p95 is histogram bucket upper bound (approx); avg and max are exact",
        "frame hitches counted only while keyboard visible; nominalFrameMs ~8.33 = 120Hz, ~16.67 = 60Hz",
        "byInputLength buckets by composition code length after the key (1-8/9-14/15-24/25+); engineInputMs is librime inputKey alone",
        "asyncEngineOps/asyncQueueWaitMs: long-composition keys run on the serial background engine queue; queue wait is enqueue to background start, main thread only applies the snapshot",
        "262: hourly=last48h buckets, sessions=last20 keyboard-show sessions, worstSpikes=top20 numeric context only, recentKeys=last200 per-key timelines; no input content recorded",
        "commitMs=syncContext segment where commitText landed; commitFlushMs=userdb F24 persist, commitLearnMs=memory/stats/association learning, commitAssocMs=reset+association show; candidateRenderMs=candidate update to next display frame",
        "worstSpikes kinds: release/sync/commit(+Flush/Learn/Assoc)/engine/queue/frame(>=100ms frame gap, catches between-key stalls); >=50ms except frame",
        "263: mainBlockMs=sync key path on main thread (engine+syncContext), mainPhaseMs=pipeline main-actor apply segment, candidateTapMs=tap to selection done, candidateTapQueueMs=tap queued behind engine ops, press/releaseToFrameMs=touch to next display frame (animation lag), candidateSettleMs=first to last candidate wave for same input, candidateWaves=waves per input; tapDropped=tap identity lost after drain, tapDirectCommit=displayed text direct-committed instead of dropped",
        "279: buildVersion is the build this segment was recorded on (null = pre-279 mixed builds); previousBuilds holds archived per-build segments (last 5, notes/hourly/sessions/worstSpikes/recentKeys stripped); compare builds segment to segment, never cumulative across builds",
      ],
      commitMs: commit.summary,
      commitFlushMs: commitFlush.summary,
      commitLearnMs: commitLearn.summary,
      commitAssocMs: commitAssoc.summary,
      candidateRenderMs: candidateRender.summary,
      skippedStaleOps: skippedStaleOps,
      memoryWords: lastMemoryWords,
      candidatePoolSize: lastCandidatePoolSize,
      hourly: hourly.map {
        TypingHourBucketSummary(
          hour: iso.string(from: $0.hourStart), keys: $0.keys,
          releaseToCandidateMs: $0.release.summary,
          engineInputMs: $0.engine.summary,
          syncContextMs: $0.sync.summary,
          commitMs: $0.commit.summary,
          hitchesOver25Ms: $0.hitches25,
          memoryWords: $0.memoryWords)
      },
      sessions: sessions.map {
        TypingSessionBucketSummary(
          startedAt: iso.string(from: $0.startedAt), keys: $0.keys,
          releaseToCandidateMs: $0.release.summary,
          syncContextMs: $0.sync.summary,
          commitMs: $0.commit.summary,
          hitchesOver25Ms: $0.hitches25,
          memoryWords: $0.memoryWords)
      },
      worstSpikes: worstSpikes,
      recentKeys: recentKeys,
      mainBlockMs: mainBlock.summary,
      mainPhaseMs: mainPhase.summary,
      candidateTapMs: candidateTap.summary,
      candidateTapQueueMs: candidateTapQueue.summary,
      pressToFrameMs: pressToFrame.summary,
      releaseToFrameMs: releaseToFrame.summary,
      candidateSettleMs: candidateSettle.summary,
      candidateWaves: candidateWaves.summary,
      candidateTapDropped: candidateTapDropped,
      candidateTapDirectCommit: candidateTapDirectCommit,
      buildVersion: buildVersion,
      previousBuilds: previousBuilds.isEmpty ? nil : previousBuilds)
  }
}


/// 旧版 typing-diagnostics.json 缺新字段时按默认值
/// 解码, 不整份丢弃历史聚合 (诊断字段只增不改名)。
extension TypingDiagnosticsAggregate {
  enum CodingKeys: String, CodingKey {
    case clearEpoch
    case since
    case updatedAt
    case touchToCandidate
    case dwell
    case releaseToCandidate
    case engineInput
    case syncContext
    case rerankPipeline
    case pinnedLayer
    case candidateFetch
    case alignHighlight
    case engineByLength
    case syncByLength
    case fetchByLength
    case asyncEngineOps
    case asyncQueueWait
    case toleranceShown
    case toleranceHit
    case frameCount
    case frameHitchesOver25Ms
    case frameHitchesOver50Ms
    case worstFrameMs
    case nominalFrameSumMs
    case nominalFrameCount
    case visibleMs
    case touchDowns
    case pressesDroppedSameButton
    case pressesDroppedAlreadyPressed
    case touchesEndedOrphaned
    case touchesCancelledAsRelease
    case rolloverReleases
    case coalescedMovedSamples
    case keysWithoutCandidateUpdate
    case candidateUpdates
    case commit
    case commitFlush
    case commitLearn
    case commitAssoc
    case candidateRender
    case skippedStaleOps
    case lastMemoryWords
    case lastCandidatePoolSize
    case hourly
    case sessions
    case worstSpikes
    case recentKeys
    case mainBlock
    case mainPhase
    case candidateTap
    case candidateTapQueue
    case pressToFrame
    case releaseToFrame
    case candidateSettle
    case candidateWaves
    case candidateTapDropped
    case candidateTapDirectCommit
    case buildVersion
    case previousBuilds
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    clearEpoch = try container.decodeIfPresent(Int.self, forKey: .clearEpoch) ?? 0
    since = try container.decodeIfPresent(Date.self, forKey: .since) ?? Date()
    updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    touchToCandidate = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .touchToCandidate) ?? TypingLatencyHistogram()
    dwell = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .dwell) ?? TypingLatencyHistogram()
    releaseToCandidate = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .releaseToCandidate) ?? TypingLatencyHistogram()
    engineInput = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .engineInput) ?? TypingLatencyHistogram()
    syncContext = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .syncContext) ?? TypingLatencyHistogram()
    rerankPipeline = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .rerankPipeline) ?? TypingLatencyHistogram()
    pinnedLayer = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .pinnedLayer) ?? TypingLatencyHistogram()
    candidateFetch = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .candidateFetch) ?? TypingLatencyHistogram()
    alignHighlight = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .alignHighlight) ?? TypingLatencyHistogram()
    engineByLength = try container.decodeIfPresent([TypingLatencyHistogram].self, forKey: .engineByLength) ?? Array(repeating: TypingLatencyHistogram(), count: 4)
    syncByLength = try container.decodeIfPresent([TypingLatencyHistogram].self, forKey: .syncByLength) ?? Array(repeating: TypingLatencyHistogram(), count: 4)
    fetchByLength = try container.decodeIfPresent([TypingLatencyHistogram].self, forKey: .fetchByLength) ?? Array(repeating: TypingLatencyHistogram(), count: 4)
    asyncEngineOps = try container.decodeIfPresent(Int.self, forKey: .asyncEngineOps) ?? 0
    asyncQueueWait = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .asyncQueueWait) ?? TypingLatencyHistogram()
    toleranceShown = try container.decodeIfPresent(Int.self, forKey: .toleranceShown) ?? 0
    toleranceHit = try container.decodeIfPresent(Int.self, forKey: .toleranceHit) ?? 0
    frameCount = try container.decodeIfPresent(Int.self, forKey: .frameCount) ?? 0
    frameHitchesOver25Ms = try container.decodeIfPresent(Int.self, forKey: .frameHitchesOver25Ms) ?? 0
    frameHitchesOver50Ms = try container.decodeIfPresent(Int.self, forKey: .frameHitchesOver50Ms) ?? 0
    worstFrameMs = try container.decodeIfPresent(Double.self, forKey: .worstFrameMs) ?? 0
    nominalFrameSumMs = try container.decodeIfPresent(Double.self, forKey: .nominalFrameSumMs) ?? 0
    nominalFrameCount = try container.decodeIfPresent(Int.self, forKey: .nominalFrameCount) ?? 0
    visibleMs = try container.decodeIfPresent(Double.self, forKey: .visibleMs) ?? 0
    touchDowns = try container.decodeIfPresent(Int.self, forKey: .touchDowns) ?? 0
    pressesDroppedSameButton = try container.decodeIfPresent(Int.self, forKey: .pressesDroppedSameButton) ?? 0
    pressesDroppedAlreadyPressed = try container.decodeIfPresent(Int.self, forKey: .pressesDroppedAlreadyPressed) ?? 0
    touchesEndedOrphaned = try container.decodeIfPresent(Int.self, forKey: .touchesEndedOrphaned) ?? 0
    touchesCancelledAsRelease = try container.decodeIfPresent(Int.self, forKey: .touchesCancelledAsRelease) ?? 0
    rolloverReleases = try container.decodeIfPresent(Int.self, forKey: .rolloverReleases) ?? 0
    coalescedMovedSamples = try container.decodeIfPresent(Int.self, forKey: .coalescedMovedSamples) ?? 0
    keysWithoutCandidateUpdate = try container.decodeIfPresent(Int.self, forKey: .keysWithoutCandidateUpdate) ?? 0
    candidateUpdates = try container.decodeIfPresent(Int.self, forKey: .candidateUpdates) ?? 0
    commit = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .commit) ?? TypingLatencyHistogram()
commitFlush = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .commitFlush) ?? TypingLatencyHistogram()
commitLearn = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .commitLearn) ?? TypingLatencyHistogram()
commitAssoc = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .commitAssoc) ?? TypingLatencyHistogram()
    candidateRender = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .candidateRender) ?? TypingLatencyHistogram()
    skippedStaleOps = try container.decodeIfPresent(Int.self, forKey: .skippedStaleOps) ?? 0
    lastMemoryWords = try container.decodeIfPresent(Int.self, forKey: .lastMemoryWords) ?? 0
    lastCandidatePoolSize = try container.decodeIfPresent(Int.self, forKey: .lastCandidatePoolSize) ?? 0
    hourly = try container.decodeIfPresent([TypingHourBucket].self, forKey: .hourly) ?? []
    sessions = try container.decodeIfPresent([TypingSessionBucket].self, forKey: .sessions) ?? []
    worstSpikes = try container.decodeIfPresent([TypingSpikeSummary].self, forKey: .worstSpikes) ?? []
    recentKeys = try container.decodeIfPresent([TypingKeyTimelineSummary].self, forKey: .recentKeys) ?? []
    mainBlock = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .mainBlock) ?? TypingLatencyHistogram()
    mainPhase = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .mainPhase) ?? TypingLatencyHistogram()
    candidateTap = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .candidateTap) ?? TypingLatencyHistogram()
    candidateTapQueue = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .candidateTapQueue) ?? TypingLatencyHistogram()
    pressToFrame = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .pressToFrame) ?? TypingLatencyHistogram()
    releaseToFrame = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .releaseToFrame) ?? TypingLatencyHistogram()
    candidateSettle = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .candidateSettle) ?? TypingLatencyHistogram()
    candidateWaves = try container.decodeIfPresent(TypingLatencyHistogram.self, forKey: .candidateWaves) ?? TypingLatencyHistogram()
    candidateTapDropped = try container.decodeIfPresent(Int.self, forKey: .candidateTapDropped) ?? 0
    candidateTapDirectCommit = try container.decodeIfPresent(Int.self, forKey: .candidateTapDirectCommit) ?? 0
    buildVersion = try container.decodeIfPresent(String.self, forKey: .buildVersion)
    previousBuilds = try container.decodeIfPresent([TypingDiagnosticsSummary].self, forKey: .previousBuilds) ?? []
  }
}

public enum TypingDiagnostics {
  private static let lock = NSLock()
  private static var aggregate: TypingDiagnosticsAggregate?
  private static var enabled = true
  private static var dirty = false
  private static var lastFlushUptime: TimeInterval = 0
  private static let flushInterval: TimeInterval = 5
  private static let writeQueue =
    DispatchQueue(label: "qizi.typing-diagnostics", qos: .utility)

  /// 待配对候选更新的按下时刻 (systemUptime 时钟域,
  /// 与 UITouch.timestamp 同源)。
  private static var pendingTouchDownUptime: TimeInterval?
  private static var pendingReleaseUptime: TimeInterval?
  /// 按下后超过这个时长还没候选更新, 视为无更新
  /// (移光标/长按语音/切键盘等本就不更新候选的键
  /// 也会进这个计数, 看比例不看绝对值)。
  private static let pendingTimeout: TimeInterval = 2

  public static var fileURL: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName)?
      .appendingPathComponent("typing-diagnostics.json")
  }

  // MARK: - 状态装载 / 落盘

  /// 首次记录时装载已有聚合; 清空代次变了就重置;
  /// build 版变了就归档旧段、新段从零起 (279)。
  /// 调用方须持 lock。每键只多一次字符串比较
  /// (currentBuildVersion 是 static let 缓存)。
  private static func loadIfNeededLocked() {
    let epoch = UserDefaults.hamster.inputStatisticsClearEpoch
    let currentBuild = InputStatisticsStore.currentBuildVersion
    if var loaded = aggregate {
      if loaded.clearEpoch != epoch {
        loaded = TypingDiagnosticsAggregate(clearEpoch: epoch)
        loaded.buildVersion = currentBuild
        aggregate = loaded
        dirty = true
      } else {
        let segmented = loaded.segmentedForBuild(
          currentBuild, clearEpoch: epoch)
        if segmented != loaded {
          aggregate = segmented
          dirty = true
        }
      }
      return
    }
    if let url = fileURL,
       let data = try? Data(contentsOf: url),
       let decoded = try? JSONDecoder().decode(
         TypingDiagnosticsAggregate.self, from: data),
       decoded.clearEpoch == epoch {
      let segmented = decoded.segmentedForBuild(
        currentBuild, clearEpoch: epoch)
      aggregate = segmented
      if segmented != decoded { dirty = true }
    } else {
      var fresh = TypingDiagnosticsAggregate(clearEpoch: epoch)
      fresh.buildVersion = currentBuild
      aggregate = fresh
    }
  }

  /// 修改聚合的统一入口: 持锁、装载、标记脏、节流刷盘。
  private static func mutate(_ change: (inout TypingDiagnosticsAggregate) -> Void) {
    lock.lock()
    guard enabled else {
      lock.unlock()
      return
    }
    loadIfNeededLocked()
    guard var current = aggregate else {
      lock.unlock()
      return
    }
    change(&current)
    aggregate = current
    dirty = true
    let now = ProcessInfo.processInfo.systemUptime
    let shouldFlush = now - lastFlushUptime >= flushInterval
    if shouldFlush {
      lastFlushUptime = now
      dirty = false
    }
    lock.unlock()
    if shouldFlush { writeSnapshot(current) }
  }

  private static func writeSnapshot(_ snapshot: TypingDiagnosticsAggregate) {
    var snapshot = snapshot
    snapshot.updatedAt = Date()
    writeQueue.async {
      guard let url = fileURL,
            let data = try? JSONEncoder().encode(snapshot) else { return }
      try? data.write(to: url, options: .atomic)
    }
  }

  /// 立刻刷盘 (键盘收起时调, 后台队列写)。
  public static func flush() {
    lock.lock()
    loadIfNeededLocked()
    let snapshot = aggregate
    let wasDirty = dirty
    dirty = false
    lastFlushUptime = ProcessInfo.processInfo.systemUptime
    lock.unlock()
    if wasDirty, let snapshot { writeSnapshot(snapshot) }
  }

  /// 清空统计时删聚合文件 (键盘侧靠代次重置内存聚合)。
  public static func clearPersisted() {
    writeQueue.async {
      if let url = fileURL {
        try? FileManager.default.removeItem(at: url)
      }
    }
  }

  /// 导出用摘要: 本进程记过就用内存聚合, 否则读文件
  /// (主 App 导出走这条); 无数据返回 nil。只读不做
  /// 换版归档 (归档在键盘侧装载时): 新版还没记过时
  /// 摘要 buildVersion 仍是旧版, 与导出顶层
  /// exportedByBuildVersion 对照即可判归属。
  public static func loadSummary() -> TypingDiagnosticsSummary? {
    lock.lock()
    let inMemory = aggregate
    lock.unlock()
    if let inMemory { return inMemory.summary }
    guard let url = fileURL,
          let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode(
            TypingDiagnosticsAggregate.self, from: data),
          decoded.clearEpoch
            == UserDefaults.hamster.inputStatisticsClearEpoch
    else { return nil }
    return decoded.summary
  }

  /// 刷新开关缓存 (每次按下/键盘弹出时读一次
  /// UserDefaults, 帧回调与分段记录只看缓存布尔)。
  public static func refreshEnabled() {
    lock.lock()
    enabled = UserDefaults.hamster.inputStatisticsEnabled
    lock.unlock()
  }

  private static var isEnabled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return enabled
  }

  // MARK: - 按键延迟

  /// 按键按下 (tryHandlePress 入口, press 动作之前)。
  public static func noteTouchDown(at timestamp: TimeInterval) {
    refreshEnabled()
    lock.lock()
    let wasEnabled = enabled
    let superseded = pendingTouchDownUptime != nil
    if wasEnabled {
      pendingTouchDownUptime = timestamp
      pendingReleaseUptime = nil
      pendingPressFrameSince = timestamp
    }
    lock.unlock()
    guard wasEnabled else { return }
    mutate {
      $0.touchDowns += 1
      if superseded { $0.keysWithoutCandidateUpdate += 1 }
    }
  }

  /// 松手处理开始 (tryHandleRelease 入口)。
  public static func noteReleaseStart() {
    lock.lock()
    if pendingTouchDownUptime != nil, pendingReleaseUptime == nil {
      pendingReleaseUptime = ProcessInfo.processInfo.systemUptime
    }
    pendingReleaseFrameSince = ProcessInfo.processInfo.systemUptime
    lock.unlock()
  }

  /// 候选更新完成 (syncContext 返回前): 与待配对的
  /// 按下时刻配对记总延迟/停留/处理三段。
  public static func noteCandidateUpdate() {
    let now = ProcessInfo.processInfo.systemUptime
    lock.lock()
    let down = pendingTouchDownUptime
    let release = pendingReleaseUptime
    pendingTouchDownUptime = nil
    pendingReleaseUptime = nil
    lock.unlock()
    guard let down else { return }
    let totalMs = (now - down) * 1000
    guard totalMs >= 0, totalMs <= pendingTimeout * 1000 else {
      mutate { $0.keysWithoutCandidateUpdate += 1 }
      return
    }
    let dwellMs = release.map { max(0, ($0 - down) * 1000) } ?? 0
    let releaseMs = release.map { max(0, (now - $0) * 1000) }
      ?? totalMs
    lock.lock()
    pendingRenderSince = now
    let timeline = TypingKeyTimelineSummary(
      at: ISO8601DateFormatter().string(from: Date()),
      inputLength: stagedInputLength,
      dwellMs: (dwellMs * 100).rounded() / 100,
      queueWaitMs: (stagedQueueWaitMs * 100).rounded() / 100,
      engineMs: (stagedEngineMs * 100).rounded() / 100,
      syncMs: (stagedSyncMs * 100).rounded() / 100,
      releaseToCandidateMs: (releaseMs * 100).rounded() / 100,
      candidatePoolSize: stagedPoolSize,
      memoryWords: stagedMemoryWords)
    lock.unlock()
    mutate {
      $0.candidateUpdates += 1
      $0.touchToCandidate.record(ms: totalMs)
      if release != nil {
        $0.dwell.record(ms: dwellMs)
      }
      $0.releaseToCandidate.record(ms: releaseMs)
      let hour = hourBucketIndex(&$0, now: Date())
      $0.hourly[hour].keys += 1
      $0.hourly[hour].release.record(ms: releaseMs)
      if !$0.sessions.isEmpty {
        let last = $0.sessions.count - 1
        $0.sessions[last].keys += 1
        $0.sessions[last].release.record(ms: releaseMs)
      }
      $0.recentKeys.append(timeline)
      if $0.recentKeys.count > 200 {
        $0.recentKeys.removeFirst($0.recentKeys.count - 200)
      }
      noteSpikeLocked(&$0, kind: "release", ms: releaseMs)
    }
  }

  // MARK: - 分段耗时 (主线程, 调用方量好毫秒数)

  public static func noteEngineInput(ms: Double, inputLength: Int = 0) {
    lock.lock(); stagedEngineMs = ms; lock.unlock()
    mutate {
      $0.engineInput.record(ms: ms)
      noteSpikeLocked(&$0, kind: "engine", ms: ms)
      if inputLength > 0 {
        $0.engineByLength[lengthBucket(inputLength)].record(ms: ms)
      }
    }
  }

  /// 异步引擎操作入队->后台开始 (排队等待)。
  public static func noteAsyncEngineOp(queueWaitMs: Double) {
    lock.lock(); stagedQueueWaitMs = queueWaitMs; lock.unlock()
    mutate {
      $0.asyncEngineOps += 1
      $0.asyncQueueWait.record(ms: queueWaitMs)
      noteSpikeLocked(&$0, kind: "queue", ms: queueWaitMs)
    }
  }

  public static func noteSyncContext(
    ms: Double, inputLength: Int = 0,
    candidatePoolSize: Int = 0, memoryWords: Int = 0
  ) {
    lock.lock()
    stagedSyncMs = ms
    stagedInputLength = inputLength
    stagedPoolSize = candidatePoolSize
    stagedMemoryWords = memoryWords
    let queueWait = stagedQueueWaitMs
    let engine = stagedEngineMs
    lock.unlock()
    mutate {
      $0.syncContext.record(ms: ms)
      if inputLength > 0 {
        $0.syncByLength[lengthBucket(inputLength)].record(ms: ms)
      }
      $0.lastCandidatePoolSize = candidatePoolSize
      if memoryWords > 0 { $0.lastMemoryWords = memoryWords }
      let hour = hourBucketIndex(&$0, now: Date())
      $0.hourly[hour].sync.record(ms: ms)
      $0.hourly[hour].engine.record(ms: engine)
      if memoryWords > 0 { $0.hourly[hour].memoryWords = memoryWords }
      if !$0.sessions.isEmpty {
        let last = $0.sessions.count - 1
        $0.sessions[last].sync.record(ms: ms)
        if memoryWords > 0 { $0.sessions[last].memoryWords = memoryWords }
      }
      noteSpikeLocked(&$0, kind: "sync", ms: ms)
      _ = queueWait
    }
  }

  static func lengthBucket(_ inputLength: Int) -> Int {
    switch inputLength {
    case ...8: return 0
    case 9...14: return 1
    case 15...24: return 2
    default: return 3
    }
  }

  public static func noteRerankPipeline(ms: Double) {
    mutate { $0.rerankPipeline.record(ms: ms) }
  }

  public static func notePinnedLayer(ms: Double) {
    mutate { $0.pinnedLayer.record(ms: ms) }
  }

  public static func noteCandidateFetch(ms: Double, inputLength: Int = 0) {
    mutate {
      $0.candidateFetch.record(ms: ms)
      if inputLength > 0 {
        $0.fetchByLength[lengthBucket(inputLength)].record(ms: ms)
      }
    }
  }

  public static func noteToleranceShown(count: Int) {
    guard count > 0 else { return }
    mutate { $0.toleranceShown += count }
  }

  public static func noteToleranceHit() {
    mutate { $0.toleranceHit += 1 }
  }

  public static func noteAlignHighlight(ms: Double) {
    mutate { $0.alignHighlight.record(ms: ms) }
  }

  /// 量一段主线程耗时并记入对应分段, 返回原结果。
  public static func measure<T>(
    _ record: (Double) -> Void, _ body: () -> T
  ) -> T {
    guard isEnabled else { return body() }
    let start = ProcessInfo.processInfo.systemUptime
    let result = body()
    record((ProcessInfo.processInfo.systemUptime - start) * 1000)
    return result
  }

  // MARK: - 262 逐键时间线 / 分桶 / 尖峰

  /// 本键各段暂存 (引擎/排队在后台先到, sync 在主线程
  /// 收尾时拼成一条时间线; 只记数字)。
  private static var stagedQueueWaitMs: Double = 0
  private static var stagedEngineMs: Double = 0
  private static var stagedInputLength: Int = 0
  private static var stagedPoolSize: Int = 0
  private static var stagedMemoryWords: Int = 0
  private static var stagedSyncMs: Double = 0
  /// 候选更新时刻, 下一帧到达时记渲染段。
  private static var pendingRenderSince: TimeInterval?

  private static func hourBucketIndex(
    _ aggregate: inout TypingDiagnosticsAggregate, now: Date
  ) -> Int {
    let start = Calendar.current.date(
      bySetting: .minute, value: 0,
      of: Calendar.current.date(
        bySetting: .second, value: 0, of: now) ?? now) ?? now
    if let last = aggregate.hourly.last, last.hourStart == start {
      return aggregate.hourly.count - 1
    }
    aggregate.hourly.append(TypingHourBucket(hourStart: start))
    if aggregate.hourly.count > 48 {
      aggregate.hourly.removeFirst(aggregate.hourly.count - 48)
    }
    return aggregate.hourly.count - 1
  }

  private static func noteSpikeLocked(
    _ aggregate: inout TypingDiagnosticsAggregate,
    kind: String, ms: Double
  ) {
    guard ms >= 50 else { return }
    let spike = TypingSpikeSummary(
      at: ISO8601DateFormatter().string(from: Date()),
      kind: kind, ms: (ms * 100).rounded() / 100,
      inputLength: stagedInputLength,
      candidatePoolSize: stagedPoolSize,
      memoryWords: stagedMemoryWords,
      queueWaitMs: (stagedQueueWaitMs * 100).rounded() / 100,
      engineMs: (stagedEngineMs * 100).rounded() / 100,
      syncMs: (stagedSyncMs * 100).rounded() / 100)
    aggregate.worstSpikes.append(spike)
    aggregate.worstSpikes.sort { $0.ms > $1.ms }
    if aggregate.worstSpikes.count > 20 {
      aggregate.worstSpikes.removeLast(
        aggregate.worstSpikes.count - 20)
    }
  }

  /// 上屏段耗时 (commitText 落地那段 syncContext)。
  public static func noteCommit(ms: Double) {
    mutate {
      $0.commit.record(ms: ms)
      let hour = hourBucketIndex(&$0, now: Date())
      $0.hourly[hour].commit.record(ms: ms)
      if !$0.sessions.isEmpty {
        $0.sessions[$0.sessions.count - 1].commit.record(ms: ms)
      }
      noteSpikeLocked(&$0, kind: "commit", ms: ms)
    }
  }

  /// 上屏三分段 (flush/learn/assoc), 尖峰定位到段。
  public static func noteCommitBreakdown(
    flushMs: Double, learnMs: Double, assocMs: Double
  ) {
    mutate {
      $0.commitFlush.record(ms: flushMs)
      $0.commitLearn.record(ms: learnMs)
      $0.commitAssoc.record(ms: assocMs)
      noteSpikeLocked(&$0, kind: "commitFlush", ms: flushMs)
      noteSpikeLocked(&$0, kind: "commitLearn", ms: learnMs)
      noteSpikeLocked(&$0, kind: "commitAssoc", ms: assocMs)
    }
  }

  public static func noteSkippedStaleOp() {
    mutate { $0.skippedStaleOps += 1 }
  }

  // MARK: - 263 卡顿补充

  private static var pendingPressFrameSince: TimeInterval?
  private static var pendingReleaseFrameSince: TimeInterval?
  private static var settleInputHash: Int = 0
  private static var settleSignature: Int = 0
  private static var settleFirstUptime: TimeInterval = 0
  private static var settleLastUptime: TimeInterval = 0
  private static var settleWaveCount: Int = 0

  /// 同步按键在主线程整段 (引擎+syncContext): 动画帧
  /// 被堵的直接量。>=50ms 进 worstSpikes kind=mainBlock。
  public static func noteMainBlock(ms: Double) {
    mutate {
      $0.mainBlock.record(ms: ms)
      noteSpikeLocked(&$0, kind: "mainBlock", ms: ms)
    }
  }

  /// 流水线主线程应用段 (快照应用/影子合并): 后台算完
  /// 后主线程被占多久, 点选/动画排在它后面。
  public static func noteMainPhase(ms: Double) {
    mutate {
      $0.mainPhase.record(ms: ms)
      noteSpikeLocked(&$0, kind: "mainPhase", ms: ms)
    }
  }

  /// 点选候选: 总耗时 + 排队等待 (无积压 queueMs=0)。
  public static func noteCandidateTap(ms: Double, queueMs: Double) {
    mutate {
      $0.candidateTap.record(ms: ms)
      $0.candidateTapQueue.record(ms: queueMs)
      noteSpikeLocked(&$0, kind: "candidateTap", ms: ms)
    }
  }

  public static func noteCandidateTapDropped() {
    mutate { $0.candidateTapDropped += 1 }
  }

  public static func noteCandidateTapDirectCommit() {
    mutate { $0.candidateTapDirectCommit += 1 }
  }

  /// 候选发布波次 (suggestions didSet): 同一输入签名
  /// 变化记一波; 输入变化/清空时结算上一输入的
  /// settle=末波-首波 与波次数。只传哈希, 不记内容。
  public static func noteCandidateWave(
    inputHash: Int, signature: Int
  ) {
    let now = ProcessInfo.processInfo.systemUptime
    lock.lock()
    var flushed: (settleMs: Double, waves: Int)?
    if inputHash != settleInputHash {
      if settleWaveCount > 1 {
        flushed = ((settleLastUptime - settleFirstUptime) * 1000,
                   settleWaveCount)
      }
      settleInputHash = inputHash
      settleSignature = signature
      settleFirstUptime = now
      settleLastUptime = now
      settleWaveCount = inputHash == 0 ? 0 : 1
    } else if inputHash != 0, signature != settleSignature {
      if now - settleFirstUptime > 1.5, settleWaveCount > 1 {
        flushed = ((settleLastUptime - settleFirstUptime) * 1000,
                   settleWaveCount)
        settleFirstUptime = now
        settleWaveCount = 1
      } else {
        settleWaveCount += 1
      }
      settleSignature = signature
      settleLastUptime = now
    }
    lock.unlock()
    if let flushed {
      mutate {
        $0.candidateSettle.record(ms: flushed.settleMs)
        $0.candidateWaves.record(ms: Double(flushed.waves))
        noteSpikeLocked(&$0, kind: "candidateSettle",
                        ms: flushed.settleMs)
      }
    }
  }

  /// 键盘弹出开新会话桶 (startFrameMonitor 调)。
  public static func noteSessionStart() {
    mutate {
      $0.sessions.append(TypingSessionBucket(startedAt: Date()))
      if $0.sessions.count > 20 {
        $0.sessions.removeFirst($0.sessions.count - 20)
      }
    }
  }

  // MARK: - 触摸丢失计数

  public static func notePressDroppedSameButton() {
    mutate { $0.pressesDroppedSameButton += 1 }
  }

  public static func notePressDroppedAlreadyPressed() {
    mutate { $0.pressesDroppedAlreadyPressed += 1 }
  }

  public static func noteTouchEndedOrphaned() {
    mutate { $0.touchesEndedOrphaned += 1 }
  }

  public static func noteTouchCancelledAsRelease() {
    mutate { $0.touchesCancelledAsRelease += 1 }
  }

  public static func noteRolloverRelease() {
    mutate { $0.rolloverReleases += 1 }
  }

  /// touchesMoved 里系统合并的额外采样数
  /// (coalescedTouches 含当前样本, 额外 = 总数 - 1)。
  public static func noteCoalescedMovedSamples(_ extra: Int) {
    guard extra > 0 else { return }
    mutate { $0.coalescedMovedSamples += extra }
  }

  // MARK: - 帧卡顿 (CADisplayLink, 键盘可见期间)

  private static var displayLink: CADisplayLink?
  private static var frameTarget: FrameTarget?
  private static var lastFrameTimestamp: TimeInterval = 0
  /// 帧计数先攒在裸变量里 (120Hz 回调只做自增, 不拷贝
  /// 聚合结构体), 满 60 帧或停监控时并入聚合。
  private static var pendingFrameCount = 0
  private static var pendingHitches25 = 0
  private static var pendingHitches50 = 0
  private static var pendingWorstFrameMs: Double = 0
  private static var pendingNominalSumMs: Double = 0
  private static var pendingNominalCount = 0
  private static var pendingVisibleMs: Double = 0

  private static func mergePendingFrames() {
    lock.lock()
    let frames = pendingFrameCount
    let h25 = pendingHitches25
    let h50 = pendingHitches50
    let worst = pendingWorstFrameMs
    let nominalSum = pendingNominalSumMs
    let nominalCount = pendingNominalCount
    let visible = pendingVisibleMs
    pendingFrameCount = 0
    pendingHitches25 = 0
    pendingHitches50 = 0
    pendingWorstFrameMs = 0
    pendingNominalSumMs = 0
    pendingNominalCount = 0
    pendingVisibleMs = 0
    lock.unlock()
    guard frames > 0 else { return }
    mutate {
      let hour = hourBucketIndex(&$0, now: Date())
      $0.hourly[hour].hitches25 += h25
      if !$0.sessions.isEmpty {
        $0.sessions[$0.sessions.count - 1].hitches25 += h25
      }
      $0.frameCount += frames
      $0.frameHitchesOver25Ms += h25
      $0.frameHitchesOver50Ms += h50
      $0.worstFrameMs = max($0.worstFrameMs, worst)
      $0.nominalFrameSumMs += nominalSum
      $0.nominalFrameCount += nominalCount
      $0.visibleMs += visible
    }
  }

  private final class FrameTarget: NSObject {
    @objc func tick(_ link: CADisplayLink) {
      TypingDiagnostics.handleFrame(link)
    }
  }

  /// 键盘弹出时启 (viewWillAppear), 收起时停并刷盘。
  /// 统计关时不启, 诊断不改变任何刷新行为。
  public static func startFrameMonitor() {
    refreshEnabled()
    lock.lock()
    let wasEnabled = enabled
    let alreadyRunning = displayLink != nil
    lock.unlock()
    guard wasEnabled, !alreadyRunning else { return }
    noteSessionStart()
    let target = FrameTarget()
    let link = CADisplayLink(target: target, selector: #selector(FrameTarget.tick(_:)))
    // 262 120Hz: plist 已开 CADisableMinimumFrameDuration
    // OnPhone, 但 displayLink 不声明范围默认按 60Hz 跑
    // (nominalFrameMs 实测 16.48)。声明 80-120 偏好
    // 120; 宿主/系统仍可封顶, nominalFrameMs 验证。
    link.preferredFrameRateRange = CAFrameRateRange(
      minimum: 80, maximum: 120, preferred: 120)
    lastFrameTimestamp = 0
    link.add(to: .main, forMode: .common)
    lock.lock()
    frameTarget = target
    displayLink = link
    lock.unlock()
  }

  public static func stopFrameMonitor() {
    lock.lock()
    let link = displayLink
    displayLink = nil
    frameTarget = nil
    lastFrameTimestamp = 0
    lock.unlock()
    link?.invalidate()
    mergePendingFrames()
    flush()
  }

  private static func handleFrame(_ link: CADisplayLink) {
    let timestamp = link.timestamp
    let nominalMs = (link.targetTimestamp - timestamp) * 1000
    lock.lock()
    let previous = lastFrameTimestamp
    lastFrameTimestamp = timestamp
    lock.unlock()
    // 首帧/切后台回来的一帧间隔无意义, 不计。
    guard previous > 0 else { return }
    let intervalMs = (timestamp - previous) * 1000
    guard intervalMs > 0, intervalMs < 1000 else { return }
    lock.lock()
    pendingFrameCount += 1
    pendingVisibleMs += intervalMs
    if intervalMs > 25 { pendingHitches25 += 1 }
    if intervalMs > 50 { pendingHitches50 += 1 }
    pendingWorstFrameMs = max(pendingWorstFrameMs, intervalMs)
    if nominalMs > 0, nominalMs < 100 {
      pendingNominalSumMs += nominalMs
      pendingNominalCount += 1
    }
    let shouldMerge = pendingFrameCount >= 60
    let renderSince = pendingRenderSince
    if renderSince != nil { pendingRenderSince = nil }
    let pressSince = pendingPressFrameSince
    if pressSince != nil { pendingPressFrameSince = nil }
    let releaseSince = pendingReleaseFrameSince
    if releaseSince != nil { pendingReleaseFrameSince = nil }
    lock.unlock()
    if let pressSince {
      let ms = (timestamp - pressSince) * 1000
      if ms >= 0, ms < 1000 {
        mutate { $0.pressToFrame.record(ms: ms) }
      }
    }
    if let releaseSince {
      let ms = (timestamp - releaseSince) * 1000
      if ms >= 0, ms < 1000 {
        mutate { $0.releaseToFrame.record(ms: ms) }
      }
    }
    if let renderSince {
      let renderMs = (timestamp - renderSince) * 1000
      if renderMs >= 0, renderMs < 1000 {
        mutate { $0.candidateRender.record(ms: renderMs) }
      }
    }
    if intervalMs >= 100 {
      mutate { noteSpikeLocked(&$0, kind: "frame", ms: intervalMs) }
    }
    if shouldMerge { mergePendingFrames() }
  }
}
