//
// MostRecentSymbolProvider.swift
// Hamster
//
// Created by morse on 2023/5/30.
//

import Foundation
import HamsterKit

/// 「常用」符号: 默认常用表打底, 用过的符号按使用次数自动排序。
///
/// 排序规则 (用户 2026-12-21: 默认太少要放常用, 后续按使用
/// 次数自动排序): 次数多者靠前; 同次数按最近使用靠前;
/// 从未用过的按默认表顺序。旧版只有最近使用列表 (最多 30,
/// 默认仅 ，。？！ 四个), 升级时把旧列表按位置折算成
/// 种子次数 (靠前者次数略高) 并记为最近使用顺序, 旧顺序
/// 大致保留, 之后真实次数接管; 只存过旧默认四符号的用户
/// 会自动并入扩充后的默认表。
public class MostRecentSymbolProvider: FrequentSymbolProvider {
public init(
maxCount: Int = 60,
defaults: UserDefaults = .hamster
) {
self.maxCount = maxCount
self.defaults = defaults
}

private let defaults: UserDefaults
private let maxCount: Int
/// 旧版键: 曾经是「常用」展示列表本身。现在仍写入排序后
/// 的展示列表 (降级/外部读取兼容), 迁移时也从它读旧顺序。
public static let key = "com.ihsiao.app.hamster.keyboard.mostRecentSymbolProvider.symbol"
/// 使用次数: [符号: 次数]。
private static let countsKey = "com.ihsiao.app.hamster.keyboard.mostRecentSymbolProvider.counts"
/// 最近使用顺序 (最近在前), 同次数时的 tie-break。
private static let recencyKey = "com.ihsiao.app.hamster.keyboard.mostRecentSymbolProvider.recency"

/// 默认常用表 (36 个): 中文标点 -> 引号 -> 括号 -> 省略/破折/
/// 间隔/波浪 -> 常用 ASCII 与货币/运算符号。中文语境优先
/// 全角, @#¥ 等无全角习惯的用半角。
private static let common = [
"，", "。", "？", "！", "、", "：", "；",
"“", "”", "‘", "’",
"（", "）", "【", "】", "《", "》",
"…", "—", "·", "～",
"@", "#", "¥", "$", "%", "&", "*",
"+", "-", "×", "÷", "=", "/", "\\", "°",
]

var symbols: [Symbol] {
symbolChars.map { Symbol(char: $0)}
}

var symbolChars: [String] {
ensureMigrated()
return sortedChars(counts: loadCounts(), recency: loadRecency())
}

func registerSymbol(_ symbol: Symbol) {
ensureMigrated()
var counts = loadCounts()
counts[symbol.char, default: 0] += 1
var recency = loadRecency().filter { $0 != symbol.char}
recency.insert(symbol.char, at: 0)

// 超出上限时淘汰排序最靠后的已用符号 (默认表成员只清
// 次数/最近记录, 本身仍留在默认位置), 防止次数表无限长。
let sorted = sortedChars(counts: counts, recency: recency)
if sorted.count > maxCount {
let kept = Set(sorted.prefix(maxCount))
counts = counts.filter { kept.contains($0.key)}
recency = recency.filter { kept.contains($0)}
}
persist(counts: counts, recency: recency)
}

public func reset() {
// 写空次数表 (而非删键) 标记已迁移, 免得下次读取又把
// 默认表当旧列表折算种子次数。
persist(counts: [:], recency: [])
}

// MARK: - 排序

/// 默认表 ∪ 用过的符号, 按次数降序 -> 最近使用 -> 默认顺序。
private func sortedChars(counts: [String: Int], recency: [String]) -> [String] {
var seen = Set<String>()
var universe: [String] = []
for char in Self.common + recency + counts.keys.sorted() where seen.insert(char).inserted {
universe.append(char)
}
let recencyIndex = Dictionary(
recency.enumerated().map { ($1, $0)}, uniquingKeysWith: { first, _ in first})
let defaultIndex = Dictionary(
Self.common.enumerated().map { ($1, $0)}, uniquingKeysWith: { first, _ in first})
let sorted = universe.sorted { lhs, rhs in
let lhsCount = counts[lhs] ?? 0
let rhsCount = counts[rhs] ?? 0
if lhsCount != rhsCount { return lhsCount > rhsCount }
let lhsRecency = recencyIndex[lhs] ?? Int.max
let rhsRecency = recencyIndex[rhs] ?? Int.max
if lhsRecency != rhsRecency { return lhsRecency < rhsRecency }
let lhsDefault = defaultIndex[lhs] ?? Int.max
let rhsDefault = defaultIndex[rhs] ?? Int.max
if lhsDefault != rhsDefault { return lhsDefault < rhsDefault }
return lhs < rhs
}
return Array(sorted.prefix(maxCount))
}

// MARK: - 持久化与迁移

private func loadCounts() -> [String: Int] {
guard let stored = defaults.dictionary(forKey: Self.countsKey) else { return [:] }
var counts: [String: Int] = [:]
for (char, value) in stored {
if let number = value as? NSNumber {
counts[char] = number.intValue
}
}
return counts
}

private func loadRecency() -> [String] {
defaults.stringArray(forKey: Self.recencyKey) ?? []
}

private func persist(counts: [String: Int], recency: [String]) {
defaults.set(counts, forKey: Self.countsKey)
defaults.set(recency, forKey: Self.recencyKey)
defaults.set(sortedChars(counts: counts, recency: recency), forKey: Self.key)
}

/// 旧版只有展示列表: 首次读取时按位置折算种子次数
/// (每 8 位一档, 最高 4 次, 最低 1 次) 并把旧顺序记为
/// 最近使用顺序。种子次数故意压得很低: 旧顺序只是最近
/// 使用而非真实频次, 不该压住之后真实用出来的次数
/// (新符号用满 5 次即可登顶)。无旧数据 (新装) 直接
/// 写空表标记已迁移, 展示纯默认表。
private func ensureMigrated() {
guard defaults.object(forKey: Self.countsKey) == nil else { return }
var seen = Set<String>()
let legacy = (defaults.stringArray(forKey: Self.key) ?? [])
.filter { seen.insert($0).inserted}
var counts: [String: Int] = [:]
for (index, char) in legacy.enumerated() {
counts[char] = max(1, 4 - index / 8)
}
persist(counts: counts, recency: legacy)
}
}
