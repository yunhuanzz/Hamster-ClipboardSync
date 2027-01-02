//
//  RimePinyinHelpers.swift
//  HamsterKeyboardKit
//
//  Minimal pure pinyin utility helpers retained exclusively for 26-key librime
//  (rime_ice) filtering (RareCharFilter / TestRecorder / RimeContext 26-key)
//  and Wave 3 HamsteriOS evaluation API source compatibility.
//  Zero T9 shadow replay, zero replaceInputKeys, zero 5-pass T9 reranking.
//

import Foundation

extension RimeContext {
  /// Standard T9 keypad digit mapping for ASCII letters.
  static func t9DigitCode(_ letters: String) -> String {
    var out = ""
    out.reserveCapacity(letters.count)
    for scalar in letters.lowercased().unicodeScalars {
      switch scalar.value {
      case 0x61...0x63: out.append("2") // a b c
      case 0x64...0x66: out.append("3") // d e f
      case 0x67...0x69: out.append("4") // g h i
      case 0x6A...0x6C: out.append("5") // j k l
      case 0x6D...0x6F: out.append("6") // m n o
      case 0x70...0x73: out.append("7") // p q r s
      case 0x74...0x76: out.append("8") // t u v
      case 0x77...0x7A: out.append("9") // w x y z
      case 0x30...0x39: out.unicodeScalars.append(scalar)
      default: break
      }
    }
    return out
  }

  static func isDigitSegment(_ segment: String) -> Bool {
    !segment.isEmpty && segment.allSatisfy { $0.isNumber }
  }

  static func isLetterSegment(_ segment: String) -> Bool {
    !segment.isEmpty && segment.allSatisfy { $0 >= "a" && $0 <= "z" }
  }

  /// Splits the unconfirmed trailing portion of a librime preedit into segments.
  static func remainingPreeditSegments(
    _ preedit: String
  ) -> (hasCommittedPrefix: Bool, segments: [String]) {
    var start = preedit.endIndex
    while start > preedit.startIndex {
      let prev = preedit.index(before: start)
      let ch = preedit[prev]
      if ch.isNumber || (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z")
        || ch == " " || ch == "'" {
        start = prev
      } else {
        break
      }
    }
    let hasCommittedPrefix = start != preedit.startIndex
    let tail = preedit[start...].lowercased()
    let segments = tail
      .split(whereSeparator: { $0 == " " || $0 == "'" })
      .map(String.init)
      .filter { !$0.isEmpty }
    return (hasCommittedPrefix, segments)
  }

  /// Lightweight 26-key librime preedit segmentation helper (used by RareCharFilter / TestRecorder).
  static func displaySegments(
    preedit: String,
    candidates: [CandidateSuggestion]
  ) -> (hasCommittedPrefix: Bool, segments: [String]) {
    let parsed = remainingPreeditSegments(preedit)
    return parsed
  }

  /// Convenience overload matching RareCharFilter / RimeContext.boostedWithinClass call sites.
  static func displaySegments(
    segments: [String],
    candidates: [CandidateSuggestion]
  ) -> [String] {
    guard segments.contains(where: isDigitSegment) else {
      return segments
    }
    return displaySegments(
      preedit: segments.joined(separator: " "),
      candidates: candidates
    ).segments
  }

  /// Normalizes pinyin annotation subtitles from librime (strip tones/brackets, ü -> v).
  static func normalizedAnnotationSyllables(_ subtitle: String?) -> [String] {
    guard let subtitle else { return [] }
    var syllables: [String] = []
    var current = ""
    func flush() {
      if !current.isEmpty {
        syllables.append(current)
        current = ""
      }
    }
    for scalar in subtitle.unicodeScalars {
      switch scalar.value {
      case 0x61...0x7A:
        current.unicodeScalars.append(scalar)
      case 0x41...0x5A:
        current.unicodeScalars.append(UnicodeScalar(scalar.value + 32)!)
      case 0xE0...0xE5, 0xC0...0xC5, 0x101, 0x100, 0x1CE, 0x1CD:
        current.append("a")
      case 0xE8...0xEB, 0xC8...0xCB, 0x113, 0x112, 0x11B, 0x11A:
        current.append("e")
      case 0xEC...0xEF, 0xCC...0xCF, 0x12B, 0x12A, 0x1D0, 0x1CF:
        current.append("i")
      case 0xF2...0xF6, 0xD2...0xD6, 0x14D, 0x14C, 0x1D2, 0x1D1:
        current.append("o")
      case 0xF9...0xFB, 0xD9...0xDB, 0x16B, 0x16A, 0x1D4, 0x1D3:
        current.append("u")
      case 0xFC, 0xDC, 0x1D6, 0x1D8, 0x1DA, 0x1DC:
        current.append("v")
      default:
        flush()
      }
    }
    flush()
    return syllables
  }

  static func hasHanCandidateText(_ text: String) -> Bool {
    text.unicodeScalars.contains {
      (0x4E00...0x9FFF).contains($0.value)
        || (0x3400...0x4DBF).contains($0.value)
        || (0xF900...0xFAFF).contains($0.value)
        || $0.value >= 0x20000
    }
  }

  static func isNonHanAdmissionTail(_ text: String) -> Bool {
    if text.unicodeScalars.contains(where: {
      (0x3040...0x30FF).contains($0.value)
        || (0xAC00...0xD7AF).contains($0.value)
    }) { return true }
    guard !hasHanCandidateText(text) else { return false }
    if text.count == 1, let ch = text.first,
       !"，。！？、；：".contains(ch),
       ch.unicodeScalars.allSatisfy({
         CharacterSet.punctuationCharacters.contains($0)
           || CharacterSet.symbols.contains($0)
       }) {
      return true
    }
    return text.unicodeScalars.contains { scalar in
      let ch = Character(scalar)
      return ch.isLetter || ch.isNumber
        || (0x370...0x3FF).contains(scalar.value)
        || (0x1F00...0x1FFF).contains(scalar.value)
        || (0x2070...0x209F).contains(scalar.value)
        || scalar.value == 0xB2 || scalar.value == 0xB3
        || scalar.value == 0xB9
    }
  }

  static let tailParticleReadings: [Character: String] = [
    "的": "de", "了": "le", "吧": "ba", "吗": "ma",
    "呢": "ne", "啊": "a", "呀": "ya", "嘛": "ma",
    "么": "me", "啦": "la",
  ]

  static func isUnannotatedParticleAbbreviation(
    _ candidate: CandidateSuggestion,
    segments: [String]
  ) -> Bool {
    guard segments.count >= 2,
          candidate.text.count == segments.count,
          hasHanCandidateText(candidate.text),
          let last = candidate.text.last,
          let reading = tailParticleReadings[last],
          let lastSegment = segments.last
    else { return false }
    return lastSegment != reading && reading.hasPrefix(lastSegment)
  }

  /// Simplified 26-key candidate class (0 = exact full match, 1 = abbreviation/full length,
  /// 2 = prefix/partial, 3 = other, nil = special external item).
  static func candidateClass(
    _ candidate: CandidateSuggestion,
    segments: [String]
  ) -> Int? {
    if candidate.index < 0 { return nil }
    guard !segments.isEmpty else { return 2 }
    if isNonHanAdmissionTail(candidate.text) { return 3 }
    let syllables = normalizedAnnotationSyllables(candidate.subtitle)
    if candidate.text.count == segments.count {
      if syllables == segments { return 0 }
      if syllables.count == segments.count,
         zip(syllables, segments).allSatisfy({ $0.hasPrefix($1) }) {
        return 1
      }
      return 1
    }
    if candidate.text.count < segments.count { return 2 }
    return 3
  }

  static func candidateCoverageLength(
    _ candidate: CandidateSuggestion,
    segments: [String]
  ) -> Int {
    guard !segments.isEmpty else { return 0 }
    return min(candidate.text.count, segments.count)
  }

  static func isCodeFullCoverage(
    _ candidate: CandidateSuggestion,
    segments: [String]
  ) -> Bool {
    guard !segments.isEmpty, candidate.text.count == segments.count else { return false }
    let syllables = normalizedAnnotationSyllables(candidate.subtitle)
    guard syllables.count == segments.count else { return false }
    let candCode = syllables.map { t9DigitCode($0) }.joined()
    let segCode = segments.map { isDigitSegment($0) ? $0 : t9DigitCode($0) }.joined()
    return !candCode.isEmpty && candCode == segCode
  }

  static func isFullCoverageCandidate(
    _ candidate: CandidateSuggestion,
    segments: [String]
  ) -> Bool {
    guard !segments.isEmpty else { return false }
    return candidate.text.count >= segments.count
  }

  static func candidateClassBucket(
    _ candidate: CandidateSuggestion,
    segments: [String],
    exemptWords: Set<String> = [],
    tierOf: (String) -> DictTier = { DictTierStore.shared.tier(of: $0) }
  ) -> Int {
    guard let cls = candidateClass(candidate, segments: segments) else { return 2 }
    if segments.count < 2 {
      if cls == 0, candidate.text.count == 1 { return 0 }
      return cls <= 2 ? 1 : 2
    }
    return cls
  }

  // MARK: - Wave 3 HamsteriOS Compatibility API (CandidateQualityViewController)

  public static func preloadTierTableForEvaluation() -> Bool {
    DictTierStore.shared.preloadSynchronouslyForEvaluation()
  }

  public static func displayOrderedCandidatesForEvaluation(
    _ raw: [CandidateSuggestion],
    inputDigits: String,
    pinyin: String,
    preedit: String? = nil
  ) -> (candidates: [CandidateSuggestion], tierTableLoaded: Bool) {
    let tierLoaded = DictTierStore.shared.preloadSynchronouslyForEvaluation()
    return (raw, tierLoaded)
  }

  public static func evaluationCandidateDiagnostics(
    _ candidates: [CandidateSuggestion],
    preedit: String
  ) -> [String] {
    let segments = displaySegments(preedit: preedit, candidates: candidates).segments
    return candidates.prefix(10).map { candidate in
      let cls = candidateClass(candidate, segments: segments).map(String.init) ?? "special"
      let coverage = candidateCoverageLength(candidate, segments: segments)
      return "\(candidate.text):class\(cls)/cov\(coverage)/idx\(candidate.index)/sub=\(candidate.subtitle ?? "")/seg=\(segments.joined(separator: "'"))"
    }
  }
}
