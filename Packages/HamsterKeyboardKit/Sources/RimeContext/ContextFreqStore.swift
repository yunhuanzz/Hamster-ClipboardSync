//
//  ContextFreqStore.swift
//
//  栖字门控上下文学习 (step7 rig 过门: 813 例重复打 1 次后失败
//  30 -> 18, broke 0; 万象整栈不过门不换, 留雾凇)。机制与 rig
//  原型 context_proto.py 一致:
//
//  - 接续计数 counts[(前2字, 后2字)] 沿上屏文本滑动;
//  - 四闸: ①选中时已是 #1 不计数 (误上屏不自我强化);
//    ②删词 (长按忘掉) 负计数; ③上屏后退格撤销上次学习事件;
//    ④每上下文最多 10 个续接 (manual 豁免);
//  - 重排在 RimeContext.applyContextRerank: 前 10 候选内全局
//    有界重排 (不用万象的同字数分组——那会挡住「分别什么时候」,
//    首选 7 字 vs 目标 6 字), score = Σ log1p(count), 负计数
//    按 -0.5*log1p 扣分。不生成新候选, top10 外救不了。
//
//  存储: App Group 容器根目录 context-freq.json (不在
//  InputSchema/SharedSupport/Rime 镜像同步目录内, 部署不会把
//  它当陈旧文件删掉)。本地 only: 不进同步、不进备份导出
//  (备份只拷 InputSchema 目录), 设置里一键清空。总量 <= 50k
//  对 LRU 淘汰, 月衰减减半 (加载时懒执行)。
//
//  开关语义: 智能候选排序默认关; 关 = 停学停排 (钩子在
//  RimeContext 里先查开关), 数据保留。清空走 clearAll():
//  删文件 + UserDefaults 代次 +1, 键盘进程发现代次变化就
//  丢弃内存副本, 防止旧副本把已清数据写回。
//

import Foundation
import HamsterKit

/// 上下文接续计数存储 (纯逻辑 + JSON 落盘, 不碰 UIKit/RIME)。
public final class ContextFreqStore {
  public static let shared = ContextFreqStore()

  /// 每上下文续接上限 (闸④, manual 豁免)。
  static let maxContinuationsPerContext = 10
  /// 总对数上限, 超出按 lastUsed LRU 淘汰 (manual 最后淘汰)。
  static let maxTotalPairs = 50_000
  /// 衰减周期: 每满 30 天计数减半。
  static let decayInterval: TimeInterval = 30 * 24 * 3600

  struct Entry: Codable {
    var count: Double
    var manual: Bool
    var lastUsed: TimeInterval
  }

  private struct FileFormat: Codable {
    var version: Int
    var lastDecay: TimeInterval
    var entries: [String: [String: Entry]]
  }

  private let lock = NSLock()
  private let saveQueue = DispatchQueue(label: "qizi.context-freq.save", qos: .utility)
  /// 待执行的攒批落盘 (lock 保护): learn 每上屏一次就全量
  /// 编码 entries (上限 5 万对) 丢 saveQueue, 快速打字时
  /// utility 队列积压一串全量编码与主线程抢 CPU (不跟手
  /// 复查)。改 0.8 秒攒批: 窗口内多次学习只编码落盘一次,
  /// 快照在触发时取最新 entries。进程被杀最多丢 0.8 秒的
  /// 上下文计数, 可接受。
  private var pendingSaveWorkItem: DispatchWorkItem?
  private static let saveCoalesceDelay: TimeInterval = 0.8
  private var entries: [String: [String: Entry]] = [:]
  /// 对子总数缓存: evictIfNeededLocked 以前每次 learn
  /// 都 entries.values.reduce 全表求和, 对子攒到万级后
  /// 每段上屏都付 O(总对数)。增删点维护计数, 求和 O(1)。
  private var totalPairs = 0
  /// 文件戳检查节流时刻: scores() 每键调
  /// ensureLoadedLocked, 以前每键 stat 一次 App Group
  /// 文件。外部改动只来自主 App 清空 (代次已覆盖) 或
  /// 另一进程写入, 2 秒节流不影响打字正确性。
  private var lastStampCheckUptime: TimeInterval = 0
  private var lastDecay: TimeInterval = 0
  private var loaded = false
  private var loadedEpoch = -1
  /// 已加载文件戳 (mtime+size): 主 App 进程 pairCount 首次
  /// 读到空后 loaded 恒真, 键盘进程之后写入永远看不见,
  /// 「已学 0 对」恒显 (2026-12-23 反馈)。戳变且本进程
  /// 无待落盘修改时重读文件。
  private var loadedStamp: (modified: Date?, size: Int)?
  /// 最近一次学习事件记下的对子 (闸③退格撤销只认这一次)。
  private var lastLearnedPairs: [(String, String, Double)] = []

  /// App Group 容器根目录下的文件 (见文件头: 避开镜像同步目录)。
  static var fileURL: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName)?
      .appendingPathComponent("context-freq.json")
  }

  public init() {}

  // MARK: - 对子切分 (与 rig 原型 pairs() 一致)

  /// 沿文本滑动的 (前2字, 后2字) 对子: >=4 字逐字滑动,
  /// 3 字一对 (前2, 后1), <3 字无对子。
  static func pairs(in text: String) -> [(String, String)] {
    let chars = Array(text)
    if chars.count >= 4 {
      return (0 ... chars.count - 4).map {
        (String(chars[$0 ..< $0 + 2]), String(chars[$0 + 2 ..< $0 + 4]))
      }
    }
    if chars.count == 3 {
      return [(String(chars[0 ..< 2]), String(chars[2 ..< 3]))]
    }
    return []
  }

  // MARK: - 学习 / 负计数 / 撤销

  /// 记一次上屏学习。rank 是选中时的显示名次 (1-based):
  /// 闸① rank == 1 不计数 (只把上次事件清空, 退格撤销不会
  /// 误撤更早的事件)。previousText 是上一段上屏文字, 跨段
  /// 对子 (其尾2字 -> 本段头2字) 一并记。返回记下的对子数。
  @discardableResult
  public func learn(commitText: String, rank: Int, previousText: String?, manual: Bool = false) -> Int {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return 0 }
    lock.lock()
    defer { lock.unlock() }
    ensureLoadedLocked()
    // 闸①修订 (2026-12-22): rank==1 原先完全不学, 日常打字
    // 几乎全是首选上屏, 上下文库恒空, 联想/重排无感。改
    // 首选低权重学习 (搭配信号照记, 自我强化被权重压住),
    // 纠错选词 (rank>1) 全权重 1。
    // 270 剂量再平衡: 首选权重 0.3->0.5。跨段分含尾2字对子
    // log1p(count) + 尾1字对子半权 = 1.5*log1p(count):
    // 首选 2 次 count=1.0 分 1.04 (深位准入 0.65 + 联想预测
    // count>=0.9), 首选 3 次 count=1.5 分 1.37 过晋升门 1.1
    // (applyContextRerank/setEngineSuggestions 同口径);
    // 首选 1 次分 0.61 不准入不晋升, 防单次误学劫持。
    let weight = rank > 1 ? 1.0 : 0.5
    var keys = Self.pairs(in: commitText)
    if let previousText, previousText.count >= 2, commitText.count >= 1 {
      keys.insert((String(previousText.suffix(2)), String(commitText.prefix(2))), at: 0)
    }
    // 单字前文对子 (262 上下文实测): 上一段是单字 (三->瓶、
    // 我->饿) 时旧门槛 previousText>=2 把这类接续整类丢弃,
    // 学不到也排不了。补 (尾1字 -> 头2字) 一对, 键长 1 与
    // 既有 2 字键分开命名空间; 打分侧半权 (单字前文歧义大)。
    // 只记前文尾字是汉字时, 标点/数字尾不记 (数字->量词走
    // 内置规则, 不进学习库)。
    if let previousText, commitText.count >= 1,
       let lastPrev = previousText.last,
       lastPrev.unicodeScalars.allSatisfy({ (0x4E00...0x9FFF).contains($0.value) }) {
      keys.append((String(lastPrev), String(commitText.prefix(2))))
    }
    let now = Date().timeIntervalSince1970
    var recorded: [(String, String, Double)] = []
    for (prev, next) in keys {
      // 闸④: 非 manual 新续接超过每上下文上限就跳过这一对。
      if entries[prev]?[next] == nil, !manual {
        let continuations = entries[prev]?.values.filter { $0.count > 0 }.count ?? 0
        if continuations >= Self.maxContinuationsPerContext { continue }
      }
      let isNewPair = entries[prev]?[next] == nil
      var entry = entries[prev]?[next] ?? Entry(count: 0, manual: manual, lastUsed: now)
      entry.count += weight
      entry.manual = entry.manual || manual
      entry.lastUsed = now
      entries[prev, default: [:]][next] = entry
      if isNewPair { totalPairs += 1 }
      recorded.append((prev, next, weight))
    }
    lastLearnedPairs = recorded
    if !recorded.isEmpty {
      evictIfNeededLocked()
      saveLocked()
    }
    return recorded.count
  }

  /// 闸②: 删词负计数 (长按忘掉成功后调用)。
  public func delete(text: String) {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    lock.lock()
    defer { lock.unlock() }
    ensureLoadedLocked()
    let now = Date().timeIntervalSince1970
    var changed = false
    for (prev, next) in Self.pairs(in: text) {
      let isNewPair = entries[prev]?[next] == nil
      var entry = entries[prev]?[next] ?? Entry(count: 0, manual: false, lastUsed: now)
      entry.count -= 1
      entry.lastUsed = now
      entries[prev, default: [:]][next] = entry
      if isNewPair { totalPairs += 1 }
      changed = true
    }
    if changed { saveLocked() }
  }

  /// 闸③: 撤销最近一次学习事件 (上屏后退格删掉刚上屏的词)。
  public func undoLast() {
    // 一致性测试记录期间冻结学习写入 (LearningFreeze)。
    guard !LearningFreeze.isFrozen else { return }
    lock.lock()
    defer { lock.unlock() }
    ensureLoadedLocked()
    guard !lastLearnedPairs.isEmpty else { return }
    let now = Date().timeIntervalSince1970
    for (prev, next, weight) in lastLearnedPairs {
      guard var entry = entries[prev]?[next] else { continue }
      entry.count -= weight
      entry.lastUsed = now
      entries[prev]?[next] = entry
    }
    lastLearnedPairs = []
    saveLocked()
  }

  // MARK: - 打分 / 预测

  /// 候选的上下文分: 候选内部对子 + (已上屏前缀尾2字 ->
  /// 候选头2字) 跨段对子, Σ log1p(正计数) - 0.5*log1p(负计数)。
  public func score(candidate: String, prefix: String) -> Double {
    scores(candidates: [candidate], prefix: prefix).first ?? 0
  }

  /// 一批候选一次打分 (不跟手): applyContextRerank 每键给
  /// 前 10 名打分, 旧实现逐个调 score = 每候选一次加锁 +
  /// 一次 UserDefaults 代次读 (ensureLoadedLocked)。批量版
  /// 全程只加锁/查代次一次, 分数口径与逐个 score 一致。
  public func scores(candidates: [String], prefix: String) -> [Double] {
    lock.lock()
    defer { lock.unlock() }
    ensureLoadedLocked()
    return candidates.map { scoreLocked(candidate: $0, prefix: prefix) }
  }

  /// 纯跨段上下文分 (不含候选内部对子): 强上下文晋升
  /// 判据只认前文->候选的接续信号。候选内部对子 (种子
  /// 记忆里的候选->词吧) 与前文无关, 混进晋升门槛会
  /// 让无关前文也把候选顶到首位 (262 冒烟实测)。
  public func contextScores(candidates: [String], prefix: String) -> [Double] {
    lock.lock()
    defer { lock.unlock() }
    ensureLoadedLocked()
    return candidates.map { crossScoreLocked(candidate: $0, prefix: prefix) }
  }

  /// 一趟出 (总分, 跨段分): applyContextRerank 每键调,
  /// 不为两个口径把内置表扫两遍。
  public func scoresWithContext(
    candidates: [String], prefix: String
  ) -> [(total: Double, context: Double)] {
    lock.lock()
    defer { lock.unlock() }
    ensureLoadedLocked()
    return candidates.map { candidate in
      let context = crossScoreLocked(candidate: candidate, prefix: prefix)
      var total = context
      for (prev, next) in Self.pairs(in: candidate) {
        guard let count = entries[prev]?[next]?.count else { continue }
        total += count > 0 ? log1p(count) : -0.5 * log1p(-count)
      }
      return (total: total, context: context)
    }
  }

  private func crossScoreLocked(candidate: String, prefix: String) -> Double {
    var total = 0.0
    if prefix.count >= 2, candidate.count >= 1,
       let count = entries[String(prefix.suffix(2))]?[String(candidate.prefix(2))]?.count {
      total += count > 0 ? log1p(count) : -0.5 * log1p(-count)
    }
    // 单字前文学习对子半权 (与 learn 侧新增的尾1字键对应;
    // 前文只有 1 字时旧实现跨段分恒 0, 三->瓶永远排不动)。
    if candidate.count >= 1, let lastPrev = prefix.last,
       let count = entries[String(lastPrev)]?[String(candidate.prefix(2))]?.count {
      total += count > 0 ? 0.5 * log1p(count) : -0.25 * log1p(-count)
    }
    // 内置搭配保底 (262): 上下文分原先只有学过的对子, 冷
    // 启动恒 0——帮我优化->候选词吧、买了三->瓶 这类日常
    // 搭配没学过就永远不升位, 用户体感「上下文联想没用」。
    // 内置表给未学搭配一个保底分, 学过的仍叠加在上。
    total += Self.builtInCollocationScore(candidate: candidate, prefix: prefix)
    return total
  }

  private func scoreLocked(candidate: String, prefix: String) -> Double {
    var total = crossScoreLocked(candidate: candidate, prefix: prefix)
    for (prev, next) in Self.pairs(in: candidate) {
      guard let count = entries[prev]?[next]?.count else { continue }
      total += count > 0 ? log1p(count) : -0.5 * log1p(-count)
    }
    return total
  }

  // MARK: - 内置搭配保底 (262 上下文排序)

  /// 数词/数字结尾 -> 量词候选 (语法类规则, 非逐词表):
  /// 三瓶/3瓶/两件/一本 里量词是唯一合语法续接。
  private static let measureWords: Set<Character> = [
    "瓶", "个", "件", "条", "张", "本", "只", "杯", "碗", "盘", "斤", "块",
    "毛", "元", "次", "遍", "回", "天", "年", "月", "日", "号", "点", "分",
    "秒", "米", "里", "层", "楼", "间", "辆", "台", "部", "套", "双", "对",
    "种", "类", "位", "名", "家", "所", "座", "条", "根", "支", "把", "口",
    "头", "匹", "群", "批", "份", "页", "行", "句", "字", "首", "篇", "章",
  ]
  private static let numeralTail: Set<Character> = [
    "一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "两", "几",
    "百", "千", "万", "半",
  ]

  /// 内置搭配表: 前文键 (2-4 字) -> 候选头 (1-3 字) 列表。
  /// 只收日常高频固定搭配与本键盘域搭配 (候选/排序/输入),
  /// 不收泛化动宾 (打开->门 这类候选本就靠词频靠前, 收了
  /// 只会误升)。查表口径见 builtInCollocationScore。
  private static let builtInCollocations: [String: [String]] = [
    // 键盘/输入域 (用户日常打字语境)
    "优化": ["候选", "排序", "性能", "体验", "速度", "界面", "代码", "一下"],
    "候选": ["排序", "词", "质量", "列表"],
    "输入": ["候选", "法", "框", "速度", "体验", "统计"],
    "打字": ["速度", "体验", "手感", "延迟"],
    "提升": ["速度", "性能", "体验", "效率", "质量"],
    "改善": ["体验", "性能", "质量"],
    "修复": ["问题", "崩溃", "闪退", "错误", "延迟"],
    "解决": ["问题", "崩溃", "延迟"],
    "遇到": ["问题", "错误", "崩溃"],
    "出现": ["问题", "错误", "崩溃", "闪退"],
    "发生": ["错误", "事故", "崩溃"],
    "排序": ["问题", "质量", "逻辑"],
    "帮我": ["看", "查", "优化", "一下", "看看"],
    "帮我查": ["快递", "天气", "一下"],
    "查一下": ["快递", "天气"],
    // 日常动宾/固定搭配
    "打开": ["空调", "窗户", "文件", "链接", "设置", "软件"],
    "关闭": ["空调", "窗户", "软件"],
    "没电": ["充电", "了"],
    "充电": ["器", "宝", "线"],
    "我想喝": ["咖啡", "奶茶", "水"],
    "喝一杯": ["咖啡", "奶茶", "茶", "水"],
    "买了": ["瓶", "个", "件", "杯", "斤", "票"],
    "喝了": ["杯", "瓶", "口"],
    "吃了": ["碗", "盘", "个"],
    "注意": ["安全", "身体", "休息"],
    "路上": ["小心", "堵车", "平安"],
    "下班": ["回家", "了"],
    "上班": ["迟到", "路上"],
    "快要": ["迟到", "到了", "下班"],
    "考试": ["成绩", "通过", "及格"],
    "学习": ["英语", "汉语", "中文", "编程"],
    "生日": ["快乐", "蛋糕", "礼物"],
    "新年": ["快乐", "好"],
    "节日": ["快乐"],
    "谢谢你的": ["帮助", "关心"],
    "谢谢你": ["的帮助", "辛苦了"],
    "请问": ["一下", "你"],
    "麻烦": ["你", "一下"],
    "我先": ["走了", "回家", "去忙了"],
    "明天": ["早上", "见", "晚上"],
    "今天": ["晚上", "天气", "心情"],
    "晚安": ["好梦"],
    "早上": ["好", "起床"],
    "晚上": ["好", "吃饭", "睡觉"],
    "下午": ["好", "见面"],
    "吃饭": ["了", "吗", "了吗"],
    "睡觉": ["了"],
    "起床": ["了"],
    "天气": ["预报", "不错", "很好"],
    "心情": ["不好", "不错", "很好"],
    "身体": ["健康", "不舒服", "很好"],
    "工作": ["顺利", "忙", "累"],
    "祝你": ["健康", "快乐", "顺利", "生日"],
    "我觉得": ["不错", "可以", "很好"],
    "一路": ["顺风", "平安"],
    "万事": ["如意"],
    "心想": ["事成"],
    "恭喜": ["发财"],
    "早点": ["休息", "睡觉", "回家"],
    "好好": ["休息", "学习", "工作"],
    "等我": ["一下", "回来"],
    "稍等": ["一下"],
    "马上": ["就到", "到了", "回来"],
    "已经": ["到了", "好了", "吃"],
    "多喝": ["热水", "水"],
    "一起": ["吃饭", "去", "玩"],
    "周末": ["有空", "休息", "一起"],
    "下次": ["再约", "再聊", "见"],
    "回头": ["再聊", "见"],
    "有空": ["再聊", "一起", "吗"],
    "没": ["关系", "问题", "事"],
    "好的": ["没问题", "谢谢"],
    "知道了": ["谢谢", "了"],
    "回家": ["路上", "了", "休息"],
    "到家": ["了", "吗"],
    "出发": ["了", "去"],
    "到了": ["吗", "没"],
    "饿了": ["吃饭", "想吃"],
    "累了": ["休息", "睡觉"],
    "困了": ["睡觉", "休息"],
    "生病": ["了", "休息", "吃药"],
    "吃药": ["了", "吗"],
    "医院": ["检查", "看病"],
    "学校": ["上课", "考试", "老师"],
    "公司": ["上班", "开会", "加班"],
    "开会": ["了", "吗", "讨论"],
    "加班": ["了", "到"],
    "项目": ["进度", "完成", "上线"],
    "版本": ["更新", "发布", "升级"],
    "更新": ["版本", "了", "日志"],
    "发布": ["版本", "新版"],
    "测试": ["一下", "结果", "通过"],
    "检查": ["一下", "问题", "身体"],
    "确认": ["一下", "收到"],
    "收到": ["了", "谢谢"],
    "发送": ["成功", "失败", "消息"],
    "下载": ["完成", "安装", "速度"],
    "安装": ["完成", "软件", "包"],
    "手机": ["没电", "充电", "屏幕"],
    "电脑": ["开机", "关机", "死机"],
    "网络": ["不好", "断了", "速度"],
    "信号": ["不好", "很差"],
    "价格": ["多少", "便宜", "贵"],
    "多少钱": ["一斤", "一个"],
    "便宜": ["一点", "些"],
    "贵了": ["一点", "些"],
  ]

  /// 内置搭配分: 前文尾窗 (最后 8 字) 内找搭配键, 键后
  /// 允许跟 <=2 个功能字 (一下/了/的/吧/吗)——帮我优化
  /// 一下->候选词吧 里键「优化」不在尾2字, 旧口径尾2字
  /// 查表整类漏掉。候选须以表内续接头开头。分值 1.6:
  /// 强于一次纠错学习 (log1p(1)=0.69), 弱于反复学到的
  /// 个人搭配叠加; 只在同桶内重排, 不越 exact 全覆盖
  /// (桶序由 applyContextRerank 保证)。数词->量词 1.8
  /// (语法唯一续接)。无命中 0, 不扣分。
  static func builtInCollocationScore(candidate: String, prefix: String) -> Double {
    guard !candidate.isEmpty, !prefix.isEmpty else { return 0 }
    var best = 0.0
    if let last = prefix.last, let first = candidate.first,
       measureWords.contains(first),
       numeralTail.contains(last) || last.isNumber {
      best = max(best, 1.8)
    }
    let window = Array(prefix.suffix(8))
    // 枚举尾窗子串作键: 起点任意, 终点距窗尾 <=2, 长 2-4。
    // 子串数 <= 3*3=9 次查表, 每键成本可忽略。
    let n = window.count
    if n >= 2 {
      for end in max(2, n - 2)...n {
        for len in 2...4 where end - len >= 0 {
          let key = String(window[(end - len)..<end])
          guard let nexts = builtInCollocations[key] else { continue }
          for next in nexts where candidate.hasPrefix(next) {
            // 键越靠尾、续接头越长, 信号越强。
            let score = 1.6 + 0.1 * Double(next.count - 1)
              - 0.1 * Double(n - end)
            best = max(best, score)
          }
        }
      }
    }
    // 联想内置链复用: 前文尾段精确等于链中句且候选正是
    // 下一句开头 (谢谢你->辛苦了 已在表内, 古诗链靠这条)。
    if best == 0 {
      for len in [4, 3, 2] where prefix.count >= len {
        let key = String(prefix.suffix(len))
        if let nexts = AssociationStore.bundledNextLines[key],
           nexts.contains(where: { candidate.hasPrefix($0) || $0.hasPrefix(candidate) }) {
          best = max(best, 1.4)
          break
        }
      }
    }
    return best
  }

  /// 下文联想预测: 给定刚上屏文字, 按其尾2字查续接, 计数
  /// 降序返回最多 limit 条 (只给正计数)。
  public func predictions(after committedText: String, limit: Int = 3) -> [String] {
    lock.lock()
    defer { lock.unlock() }
    ensureLoadedLocked()
    guard !committedText.isEmpty else { return [] }
    // 高置信 (2026-12-24 联想 86 展示 1 命中): 只认
    // 尾2字精确上下文且续接出现 >=2 次; 尾1字泛化与
    // 一次性接续不再展示。
    var merged: [String: Double] = [:]
    for context in [String(committedText.suffix(2))] {
      for (next, entry) in entries[context] ?? [:]
      where entry.count >= 0.9
        && RimeContext.DictTierStore.shared.tier(of: next) != .c
        && RimeContext.DictTierStore.shared.tier(of: next) != .d {
        merged[next] = max(merged[next] ?? 0, entry.count)
      }
    }
    // 268 平局键: merged 是 Dictionary, 迭代序随进程
    // 哈希种子变, 同分预测跨打开顺序不同; 词面作
    // 确定性平局键。
    // 269 同类扫: Dictionary sorted 三元链拆显式
    // 类型数组 + if 排序, 序与 268 一致。
    var ranked: [(key: String, value: Double)] = []
    for (key, value) in merged {
      ranked.append((key: key, value: value))
    }
    ranked.sort {
      if $0.value != $1.value { return $0.value > $1.value }
      return $0.key < $1.key
    }
    var result: [String] = []
    for item in ranked.prefix(limit) {
      result.append(item.key)
    }
    return result
  }

  /// 已学对子总数 (设置页「清空学习数据」行显示)。
  public var pairCount: Int {
    lock.lock()
    defer { lock.unlock() }
    ensureLoadedLocked()
    return totalPairs
  }

  /// 一键清空: 内存 + 文件 + 代次 +1 (通知另一进程丢弃副本)。
  public func clearAll() {
    lock.lock()
    pendingSaveWorkItem?.cancel()
    pendingSaveWorkItem = nil
    entries = [:]
    totalPairs = 0
    lastLearnedPairs = []
    lastDecay = Date().timeIntervalSince1970
    loaded = true
    UserDefaults.hamster.contextFreqClearEpoch += 1
    loadedEpoch = UserDefaults.hamster.contextFreqClearEpoch
    lock.unlock()
    saveQueue.async {
      if let url = Self.fileURL {
        try? FileManager.default.removeItem(at: url)
      }
    }
  }

  // MARK: - 加载 / 衰减 / 淘汰 / 落盘

  private func ensureLoadedLocked() {
    let epoch = UserDefaults.hamster.contextFreqClearEpoch
    if loaded, epoch == loadedEpoch {
      if pendingSaveWorkItem == nil {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastStampCheckUptime >= 2 {
          lastStampCheckUptime = now
          let stamp = Self.currentStamp()
          if let loadedStamp,
             loadedStamp.modified != stamp.modified || loadedStamp.size != stamp.size {
            reloadFromFileLocked()
          }
        }
      }
      return
    }
    // 代次变化 = 另一进程清空过: 丢弃内存副本, 从空开始
    // (文件已被对方删除; 即使还在, 也不许读回来)。
    if loaded, epoch != loadedEpoch {
      entries = [:]
      totalPairs = 0
      lastLearnedPairs = []
      lastDecay = Date().timeIntervalSince1970
      loadedEpoch = epoch
      return
    }
    loaded = true
    loadedEpoch = epoch
    reloadFromFileLocked()
  }

  private static func currentStamp() -> (modified: Date?, size: Int) {
    guard let url = fileURL,
          let values = try? url.resourceValues(
            forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
      return (nil, 0)
    }
    return (values.contentModificationDate, values.fileSize ?? 0)
  }

  private func reloadFromFileLocked() {
    loadedStamp = Self.currentStamp()
    guard let url = Self.fileURL,
          let data = try? Data(contentsOf: url),
          let file = try? JSONDecoder().decode(FileFormat.self, from: data) else {
      if entries.isEmpty { lastDecay = Date().timeIntervalSince1970 }
      return
    }
    entries = file.entries
    totalPairs = entries.values.reduce(0) { $0 + $1.count }
    lastDecay = file.lastDecay
    applyDecayLocked()
  }

  /// 月衰减懒执行: 每满一个周期计数减半, 衰减到近乎 0 的
  /// 对子删掉 (负计数同理向 0 收)。
  private func applyDecayLocked() {
    let now = Date().timeIntervalSince1970
    guard lastDecay > 0, now - lastDecay >= Self.decayInterval else { return }
    let periods = Int((now - lastDecay) / Self.decayInterval)
    let factor = pow(0.5, Double(periods))
    for (prev, continuations) in entries {
      var kept: [String: Entry] = [:]
      for (next, var entry) in continuations {
        entry.count *= factor
        if abs(entry.count) >= 0.05 {
          kept[next] = entry
        }
      }
      entries[prev] = kept.isEmpty ? nil : kept
    }
    totalPairs = entries.values.reduce(0) { $0 + $1.count }
    lastDecay += Double(periods) * Self.decayInterval
    saveLocked()
  }

  private func evictIfNeededLocked() {
    guard totalPairs > Self.maxTotalPairs else { return }
    // 淘汰到上限的 90% 留滞回: 以前只淘汰到正好上限,
    // 满额后每记一对新对子都全表排序一遍。保留分 =
    // 最近使用 + 高频奖励 (计数每翻倍约值 14 天),
    // manual 最后淘汰; 只删低频且久未用的对子。
    let target = Self.maxTotalPairs * 9 / 10
    var flat: [(prev: String, next: String, manual: Bool, retention: Double)] = []
    flat.reserveCapacity(totalPairs)
    for (prev, continuations) in entries {
      for (next, entry) in continuations {
        let retention = entry.lastUsed
          + 14 * 86400 * log2(max(abs(entry.count), 1))
        flat.append((prev, next, entry.manual, retention))
      }
    }
    flat.sort {
      if $0.manual != $1.manual { return !$0.manual }
      return $0.retention < $1.retention
    }
    for item in flat {
      if totalPairs <= target { break }
      entries[item.prev]?[item.next] = nil
      if entries[item.prev]?.isEmpty == true { entries[item.prev] = nil }
      totalPairs -= 1
    }
  }

  /// 攒批异步原子落盘 (键盘进程不能卡在写文件上, 见
  /// pendingSaveWorkItem)。调用时持 lock; 快照在 saveQueue
  /// 触发时回 lock 取最新 entries——clearAll 的删文件也走
  /// saveQueue 串行: 先删后触发则快照是清空后的空表 (写
  /// 空文件无害), 先触发后删则删掉刚写的, 都不会把已清
  /// 数据写回。
  private func saveLocked() {
    pendingSaveWorkItem?.cancel()
    let workItem = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.lock.lock()
      let file = FileFormat(version: 1, lastDecay: self.lastDecay, entries: self.entries)
      self.pendingSaveWorkItem = nil
      self.lock.unlock()
      guard let url = Self.fileURL,
            let data = try? JSONEncoder().encode(file) else { return }
      try? data.write(to: url, options: .atomic)
      self.lock.lock()
      self.loadedStamp = Self.currentStamp()
      self.lock.unlock()
    }
    pendingSaveWorkItem = workItem
    saveQueue.asyncAfter(deadline: .now() + Self.saveCoalesceDelay, execute: workItem)
  }
}
