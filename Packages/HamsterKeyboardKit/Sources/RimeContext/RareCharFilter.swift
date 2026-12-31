//
//  RareCharFilter.swift
//  HamsterKeyboardKit
//
//  生僻字/豆腐块降权 (2026-12-22): san'ge'ke 候选里
//  混着鑫/龘等生僻单字甚至无字形方框, 压在常用词
//  前面。常用字集口径用 GB2312 分级 (系统编码转换
//  判定, 不内嵌字表):
//  - 单字候选: 不在一级常用字集 (二级生僻或 GB2312
//    外) 降到常用词之后 (鑫是二级、龘在集外)。
//  - 多字候选: 含 GB2312 外字符 (扩展区/无字形概率
//    高) 降一档; 二级字组成的常用词 (啰嗦/蟑螂等)
//    不降, 避免误伤。
//  - 学过词豁免; 置顶层在本层之后重排, 置顶天然
//    豁免。非汉字 (字母/数字/标点/emoji) 不判。
//

import Foundation

extension RimeContext {
  /// GB2312 分级判定编码: 必须用 EUC_CN (8 位打包,
  /// 首字节 A1-FE, 一级 B0-D7 / 二级 D8-F7), 不能用
  /// GB_2312_80——后者是字符集名而非 EUC 字节形态,
  /// 转换结果不满足下面的区位字节口径, 真机上二级字
  /// (莪/唷/喔) 与集外字 (涴) 从未被降权, 分级对所有
  /// 汉字恒定 (261 trace step6/10 与 Linux 分歧根因;
  /// harness iconv GB2312 即 EUC-CN 口径, 故 Linux
  /// 一直正确)。集外字 EUC_CN 转换失败 -> 0 级。
  private static let gb2312Encoding = String.Encoding(
    rawValue: CFStringConvertEncodingToNSStringEncoding(
      CFStringEncoding(CFStringEncodings.EUC_CN.rawValue)))

  private static var gb2312LevelCache: [Character: Int] = [:]
  private static let gb2312LevelCacheLock = NSLock()

  /// 汉字 GB2312 分级: 1=一级常用, 2=二级, 0=集外,
  /// nil=非汉字不判。EUC-CN 双字节均在 A1-FE, 区号
  /// = 首字节 - 0xA0: 汉字区 16-55 一级、56-87 二级
  /// (首字节 B0-D7 / D8-F7)。字节形态不符一律 0 级,
  /// 不再把非 EUC 字节按阈值误判一级。
  static func gb2312Level(_ character: Character) -> Int? {
    guard let scalar = character.unicodeScalars.first,
          character.unicodeScalars.count == 1,
          (0x3400...0x9FFF).contains(scalar.value)
            || scalar.value >= 0x20000
            || (0xF900...0xFAFF).contains(scalar.value)
    else { return nil }
    gb2312LevelCacheLock.lock()
    let cached = gb2312LevelCache[character]
    gb2312LevelCacheLock.unlock()
    if let cached { return cached }
    let level: Int
    if let data = String(character).data(
      using: gb2312Encoding, allowLossyConversion: false),
      data.count == 2,
      (0xA1...0xFE).contains(data[0]),
      (0xA1...0xFE).contains(data[1]) {
      let row = Int(data[0]) - 0xA0
      level = (16...55).contains(row) ? 1
        : (56...87).contains(row) ? 2 : 0
    } else {
      level = 0
    }
    gb2312LevelCacheLock.lock()
    gb2312LevelCache[character] = level
    gb2312LevelCacheLock.unlock()
    return level
  }

  /// 生僻降权分区 (纯函数, 分级判定可注入单测):
  /// 0=常用/豁免/不判, 1=多字含集外字, 2=生僻单字。
  /// 稳定分区, 组内相对序不变; 全表生僻时只按档排。
  static func demoteRareCandidates(
    _ candidates: [CandidateSuggestion],
    exemptWords: Set<String>,
    level: (Character) -> Int?,
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    guard candidates.count > 1 else { return candidates }
    // 数字段转字母段再判类 (build-239: 门吃原始数字
    // 段时类桶全错位, 与终局分区同一口径)。
    let segments = displaySegments(
      segments: segments, candidates: candidates)
    func tier(_ candidate: CandidateSuggestion) -> Int {
      guard candidate.index >= 0 || candidate.index == -4,
            !exemptWords.contains(candidate.text) else { return 0 }
      let levels = candidate.text.compactMap { level($0) }
      guard !levels.isEmpty else { return 0 }
      if candidate.text.count == 1 {
        return levels[0] == 1 ? 0 : 2
      }
      return levels.contains(0) ? 1 : 0
    }
    let tiers = candidates.map(tier)
    guard tiers.contains(where: { $0 > 0 }) else { return candidates }
    if segments.isEmpty {
      return [0, 1, 2].flatMap { group in
        candidates.enumerated()
          .filter { tiers[$0.offset] == group }
          .map { $0.element }
      }
    }
    // 类内降权 (审计 4): 生僻只在同类内沉底, 不许把
    // 精确生僻字压到异读/垃圾 (class3/4) 之下, 也不
    // 许常用异读词借生僻门越过精确。特殊项保原位桶。
    return candidates.enumerated().sorted {
      let classA = candidateClassBucket(
        $0.element, segments: segments,
        exemptWords: exemptWords)
      let classB = candidateClassBucket(
        $1.element, segments: segments,
        exemptWords: exemptWords)
      if classA != classB { return classA < classB }
      let tierA = tiers[$0.offset], tierB = tiers[$1.offset]
      return tierA != tierB ? tierA < tierB : $0.offset < $1.offset
    }.map { $0.element }
  }

  /// 当前候选生僻降权 (主线程): 学过词豁免。
  @MainActor
  func applyRareCharDemotion(
    _ candidates: [CandidateSuggestion],
    matchingCodes: [String] = [],
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    Self.demoteRareCandidates(
      candidates,
      exemptWords: matchingCodes.isEmpty
        ? learnedExemptWords()
        : learnedExemptWords(matchingCodes: matchingCodes),
      level: { Self.gb2312Level($0) }, segments: segments)
  }
}

extension RimeContext {
  /// 词典准入分级 (2026-12-24 词典质量审计 D 案):
  /// 区分两类垃圾——词典条目垃圾 (湸: 8105 字表生僻字
  /// 靠字频地板分进前排) 与组字垃圾 (购物啊/不远的呢
  /// 亲信: 常用字拼的假句, 靠对齐/边界规则治, 不靠
  /// 本分级)。分级口径 GB2312:
  /// - common 常用: 全一级字, 可进前排;
  /// - professional 专名/专业: 多字含二级字无集外字
  ///   (啰嗦/蟑螂/地名), 可进前排但不越常用精确词
  ///   (由对齐分区保序, 本层不打乱);
  /// - rare 生僻: 单字非一级或多字含集外字, 只许
  ///   展开尾部, 永不进前排 (有非生僻候选时)。
  /// 学过/置顶豁免。完整词典来源分级 (base/ext/
  /// tencent/8105 逐表准入) 见 Docs/qizi-dict-audit,
  /// 显示层拿不到来源表, 先用字集分级做准入门。
  enum AdmissionTier: Int {
    case common = 0
    case professional = 1
    case rare = 2
  }

  static func admissionTier(
    _ candidate: CandidateSuggestion,
    exemptWords: Set<String>,
    level: (Character) -> Int?
  ) -> AdmissionTier {
    guard candidate.index >= 0 || candidate.index == -4,
          !exemptWords.contains(candidate.text) else { return .common }
    // 非汉字准入尾不再判 common (审计 3 已知洞):
    // HCl/'2'/CaSO₄ 无汉字等级, 旧口径 levels 空
    // 直接 common 进前排; 现判 rare 沉尾 (不删)。
    // B超/T恤含汉字走下面字集分级, 不误伤。
    if isNonHanAdmissionTail(candidate.text) { return .rare }
    let levels = candidate.text.compactMap { level($0) }
    guard !levels.isEmpty else { return .common }
    if candidate.text.count == 1 {
      return levels[0] == 1 ? .common : .rare
    }
    if levels.contains(0) { return .rare }
    return levels.contains(2) ? .professional : .common
  }

  /// 准入门 (纯函数可测): rare 稳定沉到全部非 rare
  /// 之后 (展开尾部), common/professional 相对序不变
  /// (不靠本层重排词频, 防专业词被常用组字垃圾压)。
  /// 全表 rare 时原样返回, 不让候选条空白。
  static func applyAdmissionGate(
    _ candidates: [CandidateSuggestion],
    exemptWords: Set<String>,
    level: (Character) -> Int?,
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    guard candidates.count > 1 else { return candidates }
    let segments = displaySegments(
      segments: segments, candidates: candidates)
    let tiers = candidates.map {
      admissionTier($0, exemptWords: exemptWords, level: level)
    }
    guard tiers.contains(.rare),
          tiers.contains(where: { $0 != .rare }) else {
      return candidates
    }
    if segments.isEmpty {
      return candidates.enumerated()
        .filter { tiers[$0.offset] != .rare }.map { $0.element }
        + candidates.enumerated()
          .filter { tiers[$0.offset] == .rare }.map { $0.element }
    }
    // 类内准入 (审计 4): rare 只在同类内沉底。C/生僻
    // 精确不被 A 异读/垃圾压过; 非汉字准入尾 class4
    // 沉绝对尾。类内相对序稳定。
    return candidates.enumerated().sorted {
      let classA = candidateClassBucket(
        $0.element, segments: segments,
        exemptWords: exemptWords)
      let classB = candidateClassBucket(
        $1.element, segments: segments,
        exemptWords: exemptWords)
      if classA != classB { return classA < classB }
      let rareA = tiers[$0.offset] == .rare
      let rareB = tiers[$1.offset] == .rare
      return rareA != rareB ? !rareA : $0.offset < $1.offset
    }.map { $0.element }
  }

  @MainActor
  func applyAdmissionGate(
    _ candidates: [CandidateSuggestion],
    matchingCodes: [String] = [],
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    Self.applyAdmissionGate(
      candidates,
      exemptWords: matchingCodes.isEmpty
        ? learnedExemptWords()
        : learnedExemptWords(matchingCodes: matchingCodes),
      level: { Self.gb2312Level($0) }, segments: segments)
  }

  /// 候选质量指标 (自动化测试集口径): 前 N 位生僻
  /// 垃圾率。top1/名次指标在单测里对固定用例集算。
  static func rareGarbageRate(
    _ candidates: [CandidateSuggestion], frontCount: Int,
    level: (Character) -> Int?
  ) -> Double {
    let front = Array(candidates.prefix(frontCount))
    guard !front.isEmpty else { return 0 }
    let rare = front.filter {
      admissionTier($0, exemptWords: [], level: level) == .rare
    }.count
    return Double(rare) / Double(front.count)
  }
}

// MARK: - 词库全量分级运行时门 (2026-12-24, 候选质量
// 第一批 2026-12-26 扩 A 表 + low 档)
//
// 全量词典逐词分级 (Tools/candidate-quality/tier_dicts.py):
// base 二字低权重 (wt<500) 重分级 B 后词级 A 318,337 /
// B 528,507 / C 1,019,201 / D 4,540。运行时带 A/C/D 三张
// hash 表 + 碰撞例外表 (文本版约 3.75MB); 不带 B 表——
// 不在 A/C/D 表中的词 (B 条目或无条目组字拼凑, 如蓝兹)
// 合并为 low 档 (低频/拼凑), 两者处置相同。A 表比 B 表
// 小且同时让拼凑词可见。学过/置顶豁免; 补充词典/常用语
// 等特殊项不判 (index 门)。
//
// 语义 (只搬动 low/C/D, A 相对序与位置一律不动, 不冲掉
// 全拼分区/尾助词补全/置顶等已调好的序):
// - low 且 2-3 字精确对齐全覆盖 (class0/1, exactness
//   exact): 沉到全部 A exact 之后、A 前缀词之前 (仍在
//   已核验组内, 保底可达; 无 A exact 时不搬, 无好词的
//   码烂词相对序不变)。>=4 字整句不判常用度 (合法拼句
//   多不在词典); 2-3 字替代切分整句 (字数<段数且段数
//   >=4, 先不做/这显然) 同样不判。low 非 exact 不在本门
//   搬 (同码异读走终局分区容错尾, 前缀短词走布局组内序)。
// - C 且与剩余输入精确全等 (exact): 沉到全部 A exact 与
//   low exact 之后, 不沉到前缀/部分候选之下。
// - C 且非 exact (简拼/补全/异读): 沉尾部。
// - C 且精确程度判不出 (无注释/音节数与字数不符): 不动,
//   fail-open, 防整句生成候选被误沉。
// - D: 主条路径直接摘除; 展开续抓只沉尾不摘 (打全了展开
//   仍找得到)。摘除会清空名单时改为沉尾, 不让候选条空白。
// 本门排在生僻准入门之前: 生僻 C exact 随后仍被准入门
// 沉到展开尾部, 不被本门捞回前排。
//
// 资源加载: 首次调用在后台队列解码, 加载完成前
// fail-open 按 A 排, 不在按键路径同步解码抢帧; 资源
// 缺失/损坏同样 fail-open。A 表缺失 (旧包) 时 low 档
// 不存在, 非 C/D 全按 A, 与旧行为一致。

extension RimeContext {
  enum DictTier {
    case a
    /// B 条目或无条目拼凑 (不在 A/C/D 表中)。
    case low
    case c
    case d
  }

  /// A/C/D hash 索引: FNV-1a 32(UTF-8 词) 排序集 +
  /// 碰撞例外表 (例外先查, 精确)。查序例外 -> D -> A
  /// -> C -> low (先 A 后 C 避免正式包 tier_c_hashes.rice
  /// shift=4 截断误杀约 0.38% Tier A 常用词)。格式见
  /// Tools/candidate-quality/tier_format.md。
  struct DictTierIndex {
    let aHashes: [UInt32]
    /// A 表 hash 右移截断位数 (同 C 表口径: 文本版 0
    /// 全精度, 打包 Rice 版可截断; 截断只会把极少数
    /// low 误判 A 放行, 不误沉 A, 学过豁免兜底)。
    let aShift: Int
    let cHashes: [UInt32]
    /// C 表 hash 右移截断位数 (打包 Rice 版为 4, 即
    /// 28 位比对; 先查 A 后查 C 后不再误沉 A 词, 仅
    /// 极少数 low 词可能误判 C, 学过豁免; 文本版为 0
    /// 全精度)。D 表始终全精度。
    let cShift: Int
    let dHashes: [UInt32]
    let exceptions: [String: DictTier]
    /// 高频档 hash 集 (2026-12-27 常用句保底): base/
    /// ext/tencent 最优权重 >=10000 的 >=2 字词。A 档
    /// 二值分不开谢谢你 (wt286443) 与血症 (wt1761),
    /// 同为 A exact 时低频对齐词靠段表子序压常用句;
    /// 高频档给 A 内梯度, 只作常用句保底/拼凑分解
    /// 信号, 不改 tier 语义。资源可缺失 (旧包): 缺失
    /// 时 isHighFreq 恒 false, 行为退回旧版。生成:
    /// Tools/candidate-quality 同格式 delta-varint。
    let highHashes: [UInt32]
    /// 极常用单字 hash 集 (277, 96/wo 例外): 8105
    /// 单字权重 >=500000 的 109 字 (的/了/我/你/吧/
    /// 大/地/发...), 生成见 fix277-96/gen_extreme_
    /// singles.py。2 码输入 (96=wo 全拼 vs w'o 简拼)
    /// 时极常用 exact 单字排简拼之前, 其余 exact
    /// 单字排简拼之后。资源可缺失 (旧包): 缺失时
    /// isExtremeSingle 恒 false 且短码分区整体不
    /// 启用 (fail-closed 保旧序, 不让简拼在无例外
    /// 表时越过我类首选, 269 缺表教训)。
    let extremeSingleHashes: [UInt32]

    func isExtremeSingle(_ word: String) -> Bool {
      guard word.count == 1, !extremeSingleHashes.isEmpty
      else { return false }
      return Self.contains(
        extremeSingleHashes, Self.fnv1a32(word))
    }

    func isHighFreq(_ word: String) -> Bool {
      guard word.count >= 2, !highHashes.isEmpty else {
        return false
      }
      return Self.contains(highHashes, Self.fnv1a32(word))
    }

    func tier(forHash hash: UInt32) -> DictTier {
      if aHashes.isEmpty {
        if Self.contains(dHashes, hash) { return .d }
        if Self.contains(cHashes, hash >> UInt32(cShift)) {
          return .c
        }
        return .a
      }
      if Self.contains(dHashes, hash) { return .d }
      if Self.contains(aHashes, hash >> UInt32(aShift)) {
        return .a
      }
      if Self.contains(cHashes, hash >> UInt32(cShift)) {
        return .c
      }
      return .low
    }

    func tier(of word: String) -> DictTier {
      // A 表缺失 (旧包兼容): low 档不存在, 非 C/D 全
      // 按 A (含例外表里的 A/B 词), 与旧行为一致。
      if aHashes.isEmpty {
        if let tier = exceptions[word],
           tier == .c || tier == .d {
          return tier
        }
        return tier(forHash: Self.fnv1a32(word))
      }
      if let tier = exceptions[word] { return tier }
      return tier(forHash: Self.fnv1a32(word))
    }

    static func fnv1a32(_ word: String) -> UInt32 {
      var hash: UInt32 = 2166136261
      for byte in word.utf8 {
        hash ^= UInt32(byte)
        hash &*= 16777619
      }
      return hash
    }

    private static func contains(_ sorted: [UInt32], _ hash: UInt32) -> Bool {
      var low = 0
      var high = sorted.count
      while low < high {
        let mid = (low + high) / 2
        if sorted[mid] < hash {
          low = mid + 1
        } else {
          high = mid
        }
      }
      return low < sorted.count && sorted[low] == hash
    }

    /// delta unsigned-LEB128 varint 解码 (原始二进制)。
    /// 失败返回空表 (fail-open)。
    static func decodeVarintHashes(_ data: Data) -> [UInt32] {
      var hashes: [UInt32] = []
      hashes.reserveCapacity(data.count / 2)
      var current: UInt32 = 0
      var accumulator: UInt32 = 0
      var shift: UInt32 = 0
      for byte in data {
        accumulator |= UInt32(byte & 0x7F) << shift
        if byte & 0x80 != 0 {
          shift += 7
        } else {
          current &+= accumulator
          hashes.append(current)
          accumulator = 0
          shift = 0
        }
      }
      return hashes
    }

    /// Rice 编码解码 (打包时 slim_ipa_payload.py 把
    /// C 表文本转成 .rice 省包体积: 头 count(u32le)+k
    /// +shift, 位流 MSB-first, delta = 商一元码 + k 位
    /// 余数)。返回 (hash 表, 截断右移位数)。
    static func decodeRiceHashes(
      _ data: Data
    ) -> (hashes: [UInt32], shift: Int) {
      guard data.count > 6 else { return ([], 0) }
      let bytes = [UInt8](data)
      let count = Int(bytes[0]) | Int(bytes[1]) << 8
        | Int(bytes[2]) << 16 | Int(bytes[3]) << 24
      let k = Int(bytes[4])
      let shift = Int(bytes[5])
      guard count > 0, count <= 5_000_000, k >= 1, k <= 24,
            shift >= 0, shift <= 16
      else { return ([], 0) }
      var hashes: [UInt32] = []
      hashes.reserveCapacity(count)
      var current: UInt32 = 0
      var byteIndex = 6
      var bitIndex = 0
      func nextBit() -> Int? {
        guard byteIndex < bytes.count else { return nil }
        let bit = Int(bytes[byteIndex] >> (7 - bitIndex)) & 1
        bitIndex += 1
        if bitIndex == 8 {
          bitIndex = 0
          byteIndex += 1
        }
        return bit
      }
      for _ in 0..<count {
        var quotient = 0
        while true {
          guard let bit = nextBit() else { return ([], 0) }
          if bit == 0 { break }
          quotient += 1
          guard quotient <= 100_000 else { return ([], 0) }
        }
        var remainder = 0
        for _ in 0..<k {
          guard let bit = nextBit() else { return ([], 0) }
          remainder = (remainder << 1) | bit
        }
        current &+= UInt32((quotient << k) | remainder)
        hashes.append(current)
      }
      return (hashes, shift)
    }

    static func loadFromBundle() -> DictTierIndex? {
      // 主 App 副本被瘦身剥掉 (只留键盘 appex 一份省
      // 体积), 评测在主 App 跑时去 PlugIns 的 appex
      // 里找同一份表, 不复制第二份进包。键盘扩展内
      // Bundle.module 直接命中, 不走这条扫描。
      func appexResourceURLs(
        _ name: String, _ ext: String
      ) -> [URL] {
        let plugIns = Bundle.main.bundleURL
          .appendingPathComponent("PlugIns")
        guard let appexes = try? FileManager.default
          .contentsOfDirectory(
            at: plugIns, includingPropertiesForKeys: nil)
        else { return [] }
        var urls: [URL] = []
        for appex in appexes
        where appex.pathExtension == "appex" {
          guard let walker = FileManager.default.enumerator(
            at: appex, includingPropertiesForKeys: nil)
          else { continue }
          for case let url as URL in walker
          where url.lastPathComponent == "\(name).\(ext)" {
            urls.append(url)
          }
        }
        return urls
      }
      func resourceText(_ name: String) -> String? {
        let candidates = [
          Bundle.module.url(forResource: name, withExtension: "txt"),
          Bundle.module.url(
            forResource: name, withExtension: "txt",
            subdirectory: "Resources"),
        ] + appexResourceURLs(name, "txt").map { Optional($0) }
        for url in candidates {
          if let url, let text = try? String(
            contentsOf: url, encoding: .utf8) {
            return text
          }
        }
        return nil
      }
      // 打包后 C 表是 .rice、D 表是 .bin (slim 脚本转换,
      // 只留键盘扩展一份); 未打包的开发构建回退 .txt。
      func resourceHashes(
        _ name: String
      ) -> (hashes: [UInt32], shift: Int) {
        for ext in ["rice", "bin", "txt"] {
          let candidates = [
            Bundle.module.url(forResource: name, withExtension: ext),
            Bundle.module.url(
              forResource: name, withExtension: ext,
              subdirectory: "Resources"),
          ] + appexResourceURLs(name, ext).map { Optional($0) }
          for url in candidates {
            guard let url,
                  let data = try? Data(contentsOf: url)
            else { continue }
            switch ext {
            case "rice":
              let decoded = decodeRiceHashes(data)
              if !decoded.hashes.isEmpty { return decoded }
            case "bin":
              let hashes = decodeVarintHashes(data)
              if !hashes.isEmpty { return (hashes, 0) }
            default:
              guard let text = String(
                data: data, encoding: .utf8) else { continue }
              let base64 = text.split(separator: "\n")
                .filter { !$0.hasPrefix("#") }
                .joined()
              if let raw = Data(base64Encoded: base64) {
                let hashes = decodeVarintHashes(raw)
                if !hashes.isEmpty { return (hashes, 0) }
              }
            }
          }
        }
        return ([], 0)
      }
      let cDecoded = resourceHashes("tier_c_hashes")
      let cHashes = cDecoded.hashes
      let dHashes = resourceHashes("tier_d_hashes").hashes
      guard !cHashes.isEmpty, !dHashes.isEmpty else { return nil }
      // A 表可缺失 (旧包): 缺失时 tier() fail-open 全 A
      // (C/D 照常), 不让整表加载失败。
      let aDecoded = resourceHashes("tier_a_hashes")
      var exceptions: [String: DictTier] = [:]
      if let text = resourceText("tier_exceptions") {
        for line in text.split(separator: "\n")
        where !line.hasPrefix("#") {
          let parts = line.split(separator: "\t")
          guard parts.count == 2 else { continue }
          // 例外表按真 tier 精确判: A 词 hash 撞进 C/D
          // 集显式判 A 挡住; B 词撞进 A/C/D 集判 low;
          // C/D 例外同理。旧例外表 B 词在 A 表缺失时由
          // tier() 的旧包分支按 A 处理, 不误沉。
          switch parts[1] {
          case "C": exceptions[String(parts[0])] = .c
          case "D": exceptions[String(parts[0])] = .d
          case "B": exceptions[String(parts[0])] = .low
          default: exceptions[String(parts[0])] = .a
          }
        }
      }
      // 高频档可缺失 (旧包): 缺失时常用句保底信号
      // 关闭, 不让整表加载失败。
      let highHashes = resourceHashes("tier_high_hashes").hashes
      let extremeSingleHashes = resourceHashes(
        "tier_extreme_single_hashes").hashes
      return DictTierIndex(
        aHashes: aDecoded.hashes, aShift: aDecoded.shift,
        cHashes: cHashes, cShift: cDecoded.shift,
        dHashes: dHashes, exceptions: exceptions,
        highHashes: highHashes,
        extremeSingleHashes: extremeSingleHashes)
    }
  }

  /// 后台懒加载单例: 首次查询触发 .userInitiated 异步解码, 完成前
  /// 一律按 A (fail-open), 按键路径零解码/零阻塞成本 (P1-8)。
  final class DictTierStore {
    static let shared = DictTierStore()

    private let loadQueue = DispatchQueue(
      label: "qizi.dict-tier-load", qos: .userInitiated)
    private let loader: () -> DictTierIndex?
    private let lock = NSLock()
    private var index: DictTierIndex?
    private var loadStarted = false
    /// 加载失败也缓存 (build-236 真机评测卡死根因:
    /// 主 App 分级表被瘦身剥掉, loadFromBundle 返回
    /// nil 后 index 仍 nil 且 loadStarted=true)。
    /// 失败一次记死, 后续 preload/tier 立即 fail-open,
    /// 不再重复等/读盘。
    private var loadFailed = false

    init(loader: @escaping () -> DictTierIndex? = { DictTierIndex.loadFromBundle() }) {
      self.loader = loader
    }

    private func performLoadIfNeeded() {
      lock.lock()
      let alreadyDone = index != nil || loadFailed
      if !alreadyDone {
        loadStarted = true
      }
      lock.unlock()
      if alreadyDone { return }
      let decoded = loader()
      lock.lock()
      index = decoded
      loadFailed = decoded == nil
      lock.unlock()
    }

    /// 异步预加载 (.userInitiated): 绝不阻塞调用线程, 解码完成即立即生效。
    func preloadAsynchronously() {
      lock.lock()
      let shouldStart = index == nil && !loadStarted && !loadFailed
      if shouldStart { loadStarted = true }
      lock.unlock()
      if shouldStart {
        loadQueue.async { [weak self] in
          self?.performLoadIfNeeded()
        }
      }
    }

    /// 评测用预载: 彻底移除 Thread.sleep(0.05) 轮询等待 (P1-8)。
    /// - 在 .userInteractive 后台引擎队列上绝不阻塞, 改为触发 .userInitiated
    ///   异步预载并立即返回当前就绪状态, 完成即生效, 消除优先级反转卡顿;
    /// - 在评测线程 / 单测线程上通过同条 .userInitiated 串行队列 sync 完成,
    ///   无轮询、无休眠、且享受 GCD 优先级继承。
    @discardableResult
    func preloadSynchronouslyForEvaluation() -> Bool {
      lock.lock()
      if index != nil { lock.unlock(); return true }
      if loadFailed { lock.unlock(); return false }
      lock.unlock()
      if !Thread.isMainThread, qos_class_self() == QOS_CLASS_USER_INTERACTIVE {
        preloadAsynchronously()
        return false
      }
      loadQueue.sync {
        performLoadIfNeeded()
      }
      return isTierTableLoaded
    }

    private func loadedIndex() -> DictTierIndex? {
      lock.lock()
      let loaded = index
      let shouldStart = loaded == nil && !loadStarted
        && !loadFailed
      if shouldStart { loadStarted = true }
      lock.unlock()
      if let loaded { return loaded }
      if shouldStart {
        loadQueue.async { [weak self] in
          self?.performLoadIfNeeded()
        }
      }
      return nil
    }

    func tier(of word: String) -> DictTier {
      loadedIndex()?.tier(of: word) ?? .a
    }

    /// 279A: 分级表是否真加载 (tier 未加载 fail-open
    /// 全 A)。以 A 档为据的封顶触发必须先认此标志,
    /// 否则启动初期/缺表时把拼凑句误判真词封顶纠错。
    var isTierTableLoaded: Bool {
      lock.lock()
      defer { lock.unlock() }
      return index != nil
    }

    /// 高频档查询: 表未加载/资源缺失恒 false
    /// (fail-open 旧行为), 按键路径零解码成本。
    func isHighFreq(_ word: String) -> Bool {
      loadedIndex()?.isHighFreq(word) ?? false
    }

    /// 极常用单字查询 (277): 小表 (109 hash) 首次
    /// 查询同步读入, 不等 A/C/D 大表后台解码——
    /// 键盘启动后第一串 96 就该生效, 不能因大表
    /// 未就绪 fail-closed 保旧序 (sim 首例实测)。
    /// 资源缺失缓存空集, 短码分区 fail-closed 不
    /// 启用新分区 (269 缺表教训)。
    private var extremeSingleCache: Set<UInt32>?

    private func extremeSingles() -> Set<UInt32> {
      lock.lock()
      if let cached = extremeSingleCache {
        lock.unlock()
        return cached
      }
      lock.unlock()
      var hashes = Set<UInt32>()
      let urls = [
        Bundle.module.url(
          forResource: "tier_extreme_single_hashes",
          withExtension: "txt"),
        Bundle.module.url(
          forResource: "tier_extreme_single_hashes",
          withExtension: "txt", subdirectory: "Resources"),
      ]
      for url in urls {
        guard let url,
              let text = try? String(
                contentsOf: url, encoding: .utf8)
        else { continue }
        let base64 = text.split(separator: "\n")
          .filter { !$0.hasPrefix("#") }
          .joined()
        if let raw = Data(base64Encoded: base64) {
          hashes = Set(
            DictTierIndex.decodeVarintHashes(raw))
        }
        break
      }
      lock.lock()
      extremeSingleCache = hashes
      lock.unlock()
      return hashes
    }

    func isExtremeSingle(_ word: String) -> Bool {
      guard word.count == 1 else { return false }
      return extremeSingles().contains(
        DictTierIndex.fnv1a32(word))
    }

    var hasExtremeSingleTable: Bool {
      !extremeSingles().isEmpty
    }
  }

  enum TierExactness {
    case exact
    /// 九键数字码全等但注释音节与切分段不对齐
    /// (内容 的 nei'rong'de 对 mei'rong'de): 同码
    /// 异读, 排在已核验精确之下, 不与精确同组。
    case sameCode
    case nonExact
    case unknown
  }

  /// 候选注释拼音与剩余输入的精确程度: 音节数须与
  /// 字数一致才判 (整句无逐字注释判不出 -> unknown
  /// fail-open)。九键比数字码, 26 键比字母串。
  static func tierExactness(
    _ candidate: CandidateSuggestion, remainingInput: String,
    segments: [String] = []
  ) -> TierExactness {
    let input = remainingInput.lowercased().filter {
      ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9")
    }
    guard !input.isEmpty,
          !isEmojiOrSymbolCandidate(candidate.text)
    else { return .unknown }
    let syllables = normalizedAnnotationSyllables(
      candidate.subtitle)
    guard syllables.count == candidate.text.count,
          !syllables.isEmpty else {
      return .unknown
    }
    // 逐段对齐才算精确 (审计 4): 有切分段时注释音节
    // 须与段逐个全等; 简拼对齐全覆盖 (class1) 同样
    // 按精确档保护 (不被分级门沉到前缀/异读之下)。
    let letterSegments = !segments.isEmpty
      && segments.allSatisfy { segment in
        segment.allSatisfy { $0 >= "a" && $0 <= "z" }
      }
    var segmentMismatch = false
    if letterSegments, syllables.count == segments.count {
      if syllables == segments { return .exact }
      if zip(segments, syllables).allSatisfy({
        $1.hasPrefix($0)
      }) { return .exact }
      // 段不对齐: 落到下面数字码判定分 sameCode/
      // nonExact, 字母输入直接 nonExact。
      segmentMismatch = true
      if !input.allSatisfy({ $0 >= "2" && $0 <= "9" }) {
        return .nonExact
      }
    }
    // 数字段 (未转字母时): 逐段验读音码——段是音节
    // 码前缀才算对齐 (简拼段同理), 任一段不对齐且
    // 码拼串全等是同码异读 sameCode, 不冒充精确。
    if segments.contains(where: isDigitSegment),
       syllables.count == segments.count {
      let aligned = zip(segments, syllables).allSatisfy {
        segment, syllable in
        isDigitSegment(segment)
          ? t9DigitCode(syllable).hasPrefix(segment)
          : syllable.hasPrefix(segment)
      }
      if aligned { return .exact }
      let joinedCode = syllables.map { t9DigitCode($0) }
        .joined()
      return joinedCode == input ? .sameCode : .nonExact
    }
    let isDigits = input.allSatisfy { $0 >= "2" && $0 <= "9" }
    let code: String
    if isDigits {
      let digitMap: [Character: Character] = [
        "a": "2", "b": "2", "c": "2", "d": "3", "e": "3",
        "f": "3", "g": "4", "h": "4", "i": "4", "j": "5",
        "k": "5", "l": "5", "m": "6", "n": "6", "o": "6",
        "p": "7", "q": "7", "r": "7", "s": "7", "t": "8",
        "u": "8", "v": "8", "w": "9", "x": "9", "y": "9",
        "z": "9",
      ]
      code = String(syllables.joined().compactMap { digitMap[$0] })
      // 有切分段且段不对齐时数字码全等只是同码
      // (sameCode, 排已核验精确之下); 无切分段可核
      // 时数字码全等是唯一证据, 按精确档 (旧口径)。
      return code == input
        ? (segmentMismatch ? .sameCode : .exact) : .nonExact
    } else {
      code = syllables.joined()
    }
    return code == input ? .exact : .nonExact
  }

  /// 分级门 (纯函数可测, tier 判定可注入):
  /// 只搬动 low/C/D, A 候选相对序与位置不动。
  /// expanded=true 时 D 只沉尾不摘除。
  static func applyDictTierGate(
    _ candidates: [CandidateSuggestion],
    remainingInput: String,
    expanded: Bool,
    exemptWords: Set<String>,
    tierOf: (String) -> DictTier,
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    guard candidates.count > 1 else { return candidates }
    let segments = displaySegments(
      segments: segments, candidates: candidates)
    enum Action {
      case keep
      case lowExact
      case cExact
      case cTail
      case dTail
      case drop
    }
    var actions: [Action] = []
    var isAExact: [Bool] = []
    var hasAction = false
    for candidate in candidates {
      guard candidate.index >= 0 || candidate.index == -4,
            !exemptWords.contains(candidate.text),
            !isEmojiOrSymbolCandidate(candidate.text)
      else {
        actions.append(.keep)
        isAExact.append(false)
        continue
      }
      // 非汉字准入尾: 词库未知判 A 的洞堵上 (审计 3),
      // 不论 tier 一律沉尾不删 (展开绝对尾由终局分区)。
      if isNonHanAdmissionTail(candidate.text) {
        actions.append(.dTail)
        isAExact.append(false)
        hasAction = true
        continue
      }
      let exactness = tierExactness(
        candidate, remainingInput: remainingInput,
        segments: segments)
      switch tierOf(candidate.text) {
      case .a:
        actions.append(.keep)
        // A exact 含同码替代读法 exact 全覆盖 (死活
        // si'huo 之于 qi'huo 切分): low 对齐 exact 沉到
        // 它之后, 不靠段表对齐子序压 A 真词。审计 4 的
        // C 精确不被 A 同码压住由 C 组排 low 组后保序:
        // C exact 仍在全部 A exact 之后。
        isAExact.append(
          exactness == .exact || exactness == .sameCode)
      case .low:
        isAExact.append(false)
        // 2-4 字精确全覆盖 (对齐 exact 或同码替代
        // sameCode, 艺博馆 yi'bo'guan 之于 zhao'huan
        // 切分) 的低频/拼凑短词沉 A exact 后 (269
        // 审计: 旧>=4字不判放行树皮统计式四字拼凑;
        // >=5 字整句与字数<段数的替代切分整句 (先
        // 不做) 不判常用度, 合法拼句不在词典不等于
        // 烂词)。low 前缀/无注释不在本门搬, 终局
        // 分区/布局组内序另行安置, 保底相对沉底不删除。
        // 注: low 档依赖 tier A 表随包, 表缺失时本
        // 分支 fail-open (见审计报告资源项)。
        if (2...4).contains(candidate.text.count),
           exactness == .exact || exactness == .sameCode,
           segments.count <= 4
             || segments.count == candidate.text.count {
          actions.append(.lowExact)
          hasAction = true
        } else {
          actions.append(.keep)
        }
      case .c:
        isAExact.append(false)
        switch exactness {
        case .exact:
          actions.append(.cExact)
          hasAction = true
        case .sameCode, .nonExact:
          actions.append(.cTail)
          hasAction = true
        case .unknown:
          actions.append(.keep)
        }
      case .d:
        isAExact.append(false)
        // D 精确不直接摘除 (审计 4): 进 cExact 档排
        // A 精确之后、类内沉底; D 非精确主条摘除、
        // 展开沉尾 (旧口径)。
        if exactness == .exact {
          actions.append(.cExact)
        } else {
          actions.append(expanded ? .dTail : .drop)
        }
        hasAction = true
      }
    }
    guard hasAction else { return candidates }
    // D 摘除会清空名单时改沉尾, 候选条不许空白。
    let keptCount = actions.filter { $0 != .drop }.count
    if keptCount == 0 {
      actions = actions.map { $0 == .drop ? .dTail : $0 }
    }
    func group(_ action: Action) -> [CandidateSuggestion] {
      candidates.enumerated()
        .filter { actions[$0.offset] == action }
        .map { $0.element }
    }
    let core = group(.keep)
    // low exact 在 C exact 之前 (B/拼凑优于 C exact-only)。
    let sunkExact = group(.lowExact) + group(.cExact)
    let tail = group(.cTail) + group(.dTail)
    // low/C exact 插到最后一个 A exact 之后 (A 前缀词
    // 之前); 名单里没有 A exact 时不搬 (保持原位, 无
    // 好词的码保底可达, 不凭空提前/沉底)。
    var insertIndex: Int?
    var coreIndex = 0
    for (offset, action) in actions.enumerated() where action == .keep {
      if isAExact[offset] { insertIndex = coreIndex + 1 }
      coreIndex += 1
    }
    var result: [CandidateSuggestion]
    if let insertIndex, !sunkExact.isEmpty {
      result = Array(core[..<insertIndex]) + sunkExact
        + Array(core[insertIndex...])
    } else {
      // 无 A exact 可参照: low/C exact 按原相对位并回 core。
      result = candidates.enumerated()
        .filter {
          actions[$0.offset] == .keep
            || actions[$0.offset] == .lowExact
            || actions[$0.offset] == .cExact
        }
        .map { $0.element }
    }
    guard !tail.isEmpty else { return result }
    // C/D 尾组插在尾部 emoji/符号之前, 不沉到 emoji 后。
    var split = result.count
    while split > 0,
          isEmojiOrSymbolCandidate(result[split - 1].text) {
      split -= 1
    }
    return Array(result[..<split]) + tail + Array(result[split...])
  }

  /// 当前候选分级门 (主线程): 学过词豁免, tier 表
  /// 后台懒加载、未就绪 fail-open。
  @MainActor
  func applyDictTierGate(
    _ candidates: [CandidateSuggestion],
    remainingInput: String,
    expanded: Bool = false,
    matchingCodes: [String] = [],
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    Self.applyDictTierGate(
      candidates, remainingInput: remainingInput,
      expanded: expanded,
      exemptWords: matchingCodes.isEmpty
        ? learnedExemptWords()
        : learnedExemptWords(matchingCodes: matchingCodes),
      tierOf: { DictTierStore.shared.tier(of: $0) },
      segments: segments)
  }

  /// 长组字布局前的分级分区: exact/prefixWords 各自
  /// 类内稳定分区 A -> low(2-3字) -> C -> D, 组内相对
  /// 序不变, 布局的长度分组封顶自然先取 A、low 短词
  /// 组内靠后。>=4 字 low 不判 (整句/成语拼句不在词典
  /// 不等于烂词)。非展开态 D 直接摘除 (摘空则保留沉
  /// 尾); 展开态 D 沉尾仍可达。学过词豁免由调用方
  /// 传入 (布局是静态函数)。
  static func dictTierPartitionForLayout(
    _ candidates: [CandidateSuggestion],
    expanded: Bool,
    exemptWords: Set<String>,
    segments: [String] = []
  ) -> [CandidateSuggestion] {
    guard candidates.count > 1 else { return candidates }
    let segments = displaySegments(
      segments: segments, candidates: candidates)
    func rank(_ candidate: CandidateSuggestion) -> Int {
      guard candidate.index >= 0 || candidate.index == -4,
            !exemptWords.contains(candidate.text),
            !isEmojiOrSymbolCandidate(candidate.text)
      else { return 0 }
      if isNonHanAdmissionTail(candidate.text) { return 4 }
      switch DictTierStore.shared.tier(of: candidate.text) {
      case .a: return 0
      case .low:
        return (2...4).contains(candidate.text.count) ? 1 : 0
      case .c: return 2
      case .d: return 3
      }
    }
    let ranks = candidates.map(rank)
    guard ranks.contains(where: { $0 > 0 }) else { return candidates }
    // 类内分级 (审计 4): 先按候选类、再按 tier 稳定
    // 分区, C/D 精确不被 A 异读/前缀压过, tier 只在
    // 同类内分序供布局封顶先取 A。无切分段时退回
    // 纯 tier 分区 (旧口径)。
    let partitioned: [CandidateSuggestion]
    if segments.isEmpty {
      partitioned = [0, 1, 2, 3, 4].flatMap { group in
        candidates.enumerated()
          .filter { ranks[$0.offset] == group }
          .map { $0.element }
      }
    } else {
      partitioned = candidates.enumerated().sorted {
        let classA = candidateClassBucket(
          $0.element, segments: segments,
          exemptWords: exemptWords)
        let classB = candidateClassBucket(
          $1.element, segments: segments,
          exemptWords: exemptWords)
        if classA != classB { return classA < classB }
        let rankA = ranks[$0.offset], rankB = ranks[$1.offset]
        return rankA != rankB ? rankA < rankB : $0.offset < $1.offset
      }.map { $0.element }
    }
    if expanded { return partitioned }
    // 主条摘 D 非精确; D 精确 (class0/1) 不直接摘除,
    // 准入尾沉尾不删 (rank4 保留在尾)。
    let withoutD = partitioned.filter { candidate in
      guard rank(candidate) == 3 else { return true }
      guard !segments.isEmpty,
            let cls = candidateClass(
              candidate, segments: segments)
      else { return false }
      return cls <= 1
    }
    // 摘 D 后只剩 C 或全空时保留分区表沉尾, 不空白;
    // 有 A/B 时 D 非精确不进主条任何一组。
    return withoutD.contains(where: {
      rank($0) == 0 && !isEmojiOrSymbolCandidate($0.text)
    }) ? withoutD : partitioned
  }
}
