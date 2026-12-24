//
//  PartialWordCandidatesTest.swift
//  HamsterKeyboardKitTests
//
//  分段短词优先 (2026-12-22): 长句选掉一段后剩余
//  组字候选应是 2-3 字短词打头, 不是整句候选。
//

@testable import HamsterKeyboardKit

import XCTest

final class PartialWordCandidatesTest: XCTestCase {
  private func candidate(
    _ text: String, index: Int
  ) -> CandidateSuggestion {
    CandidateSuggestion(index: index, label: "", text: text)
  }

  func testRemainingSegmentsAfterPartialCommit() {
    let (segments, committed) = RimeContext.remainingPreeditSegments(
      "我今天 tian qi zen me yang")
    XCTAssertEqual(segments, ["tian", "qi", "zen", "me", "yang"])
    XCTAssertTrue(committed)
    let (plain, noCommit) = RimeContext.remainingPreeditSegments(
      "tian qi zen me")
    XCTAssertEqual(plain, ["tian", "qi", "zen", "me"])
    XCTAssertFalse(noCommit)
  }

  func testShouldShowAfterPartialCommitLongRemaining() {
    // 已选定前导 + 剩余 5 音节: 即使整句候选里混有
    // 短词也给短词优先 (下一步选的是下一段)。
    XCTAssertTrue(RimeContext.shouldShowPartialWords(
      preedit: "我今天 tian qi zen me yang",
      remainingKeys: "8426749363639264",
      candidates: [candidate("天气怎么样", index: 0),
                   candidate("天气", index: 1)]))
    // 剩余只有 2 音节: 整句候选本身就是短词, 不影子查。
    XCTAssertFalse(RimeContext.shouldShowPartialWords(
      preedit: "我今天 tian qi",
      remainingKeys: "842674",
      candidates: [candidate("天气", index: 0)]))
  }

  func testNoShortWordsOnMainBarWithoutPartialCommit() {
    // build-167 回归: 未分段时整句弱也不许短词占主
    // 候选条首屏, 短词只进展开列表。
    XCTAssertFalse(RimeContext.shouldShowPartialWords(
      preedit: "fa xie fa xie you qian tui le",
      remainingKeys: "329432943294968742648853",
      candidates: [candidate("发泄发泄有钱退了", index: 3),
                   candidate("打折", index: 0)]))
    XCTAssertFalse(RimeContext.shouldShowPartialWords(
      preedit: "shi bie le",
      remainingKeys: "74424353",
      candidates: [candidate("时别了", index: 0),
                   candidate("识别", index: 16)]))
    // 分段选词后剩余 3 音节仍给短词。
    XCTAssertTrue(RimeContext.shouldShowPartialWords(
      preedit: "发泄 you qian tui",
      remainingKeys: "96874264884",
      candidates: [candidate("有钱退", index: 0)]))
  }

  func testPrefixLengthFirstTwoSyllables() {
    // 九键 tian(8426)+qi(74) = 6 码。
    XCTAssertEqual(
      RimeContext.partialWordPrefixLength(
        segments: ["tian", "qi", "zen", "me", "yang"],
        remainingKeys: "8426749363639264"),
      6)
    // 26 键带分隔符: jin'tian 前缀含分隔符占位。
    XCTAssertEqual(
      RimeContext.partialWordPrefixLength(
        segments: ["jin", "tian", "tian", "qi"],
        remainingKeys: "jin'tian'tian'qi"),
      8)
    // 首音节只读声母 w'tao...: 1+3=4 码。
    XCTAssertEqual(
      RimeContext.partialWordPrefixLength(
        segments: ["w", "tao", "qu", "na"],
        remainingKeys: "98267862"),
      4)
  }

  func testMergeShortWordsFirstExpandedList() {
    let partial = [
      candidate("天气", index: -4),
      candidate("天晴", index: -4),
      candidate("添七", index: -4),
      candidate("天气怎", index: -4),
    ]
    let exact = [
      candidate("天气怎么样", index: 0),
      candidate("天气", index: 1),
      candidate("天气怎么", index: 2),
    ]
    let merged = RimeContext.mergePartialWords(partial, into: exact)
    // 前 3 短词打头 (与整句表重名的天气去重只留短词
    // 版在前), 整句候选随后, 其余短词再跟上。
    XCTAssertEqual(
      merged.map { $0.text },
      ["天气", "天晴", "添七", "天气怎么样", "天气怎么", "天气怎"])
    XCTAssertEqual(merged.first?.index, -4)
    // 弱触发混排: 整词首选保留首位, 短词紧随。
    let weak = RimeContext.mergePartialWords(
      [candidate("识别", index: -4), candidate("时别", index: -4)],
      into: [candidate("时别了", index: 0),
             candidate("时撤了", index: 1)],
      keepWholeFirst: true)
    XCTAssertEqual(
      weak.map { $0.text }, ["时别了", "识别", "时别", "时撤了"])
  }
}

extension PartialWordCandidatesTest {
  private func sub(
    _ text: String, index: Int, _ subtitle: String,
    highlighted: Bool = false
  ) -> CandidateSuggestion {
    CandidateSuggestion(
      index: index, label: "", text: text,
      isAutocomplete: highlighted, subtitle: subtitle)
  }

  func testWeChatLayoutCapsSentences() {
    // xian'zai'bu'hui'shao'tui'le (7 音节): 长句只留
    // 3 句 (高亮句领衔), 后面 2 字组、3 字组、单字。
    let exact = [
      sub("现在", index: 0, "xian zai"),
      sub("站在", index: 1, "zhan zai"),
      sub("现在不会少推了", index: 2, "xian zai bu hui shao tui le"),
      sub("现在不会少退了", index: 3, "xian zai bu hui shao tui le", highlighted: true),
      sub("现在不会闪退了", index: 4, "xian zai bu hui shan tui le"),
      sub("现在不会骗退了", index: 5, "xian zai bu hui pian tui le"),
      sub("现在不会", index: 6, "xian zai bu hui"),
      sub("现", index: 7, "xian"),
    ]
    let prefix = [
      sub("现在", index: -4, "xian zai"),
      sub("先在", index: -4, "xian zai"),
      sub("现在不", index: -4, "xian zai bu"),
      sub("先", index: -4, "xian"),
    ]
    let laid = RimeContext.weChatCandidateLayout(
      exact: exact, prefixWords: prefix, remainingSegments: 7,
      segments: ["xian", "zai", "bu", "hui", "shao", "tui", "le"])
    // 站在 zhan'zai 非全拼前缀, 有全拼词组时直接摘掉。
    // 4 字组 (现在不会) 在 3 字/2 字组之前。
    XCTAssertEqual(laid.map { $0.text }, [
      "现在不会少退了", "现在不会少推了", "现在不会闪退了",
      "现在不会", "现在不", "现在", "先在", "先", "现",
    ])
    // 重名短词保留影子版 (点选只选这一段)。
    XCTAssertEqual(laid[5].index, -4)
  }

  func testStabilizedMergeKeepsVisibleOrder() {
    let old = [candidate("整句", index: 0), candidate("我是", index: 1),
               candidate("我", index: 2)]
    let new = [candidate("我是", index: -4), candidate("整句", index: 0),
               candidate("我试", index: -4), candidate("我", index: 2)]
    XCTAssertEqual(
      RimeContext.stabilizedMerge(old: old, new: new).map { $0.text },
      ["整句", "我是", "我", "我试"])
  }

  // 选词验证门 (2026-12-24: 选杏林北二路出
  // 行李拿第二局): 显示下标被影子恢复重新分段作废时
  // 按文字找真实下标; 菜单没有显示词时全覆盖直
  // 上屏、部分候选中止, 永不按旧下标选错词。
  func testSelectGateClaimedIndexMatches() {
    XCTAssertEqual(
      RimeContext.resolveSelectGate(
        displayedText: "杏林北二路", claimedIndex: 0,
        engineMenuTexts: ["杏林北二路", "行李拿第二局"],
        isFullCoverage: true),
      .selectEngineIndex(0))
  }

  func testSelectGateResegmentedMenuFindsByText() {
    XCTAssertEqual(
      RimeContext.resolveSelectGate(
        displayedText: "杏林北二路", claimedIndex: 0,
        engineMenuTexts: ["行李拿第二局", "杏林北二路"],
        isFullCoverage: true),
      .selectEngineIndex(1))
  }

  func testSelectGateMissingFullCoverageDirectCommits() {
    XCTAssertEqual(
      RimeContext.resolveSelectGate(
        displayedText: "杏林北二路", claimedIndex: 0,
        engineMenuTexts: ["行李拿第二局"],
        isFullCoverage: true),
      .directCommitDisplayed)
  }

  func testSelectGateMissingPartialAborts() {
    XCTAssertEqual(
      RimeContext.resolveSelectGate(
        displayedText: "杏林", claimedIndex: 0,
        engineMenuTexts: ["行李拿第二局"],
        isFullCoverage: false),
      .abortAndRefresh)
  }

  // 分段链 (2026-12-24 用户选词回归集): 先选前段再选
  // 后段, 前段不能消失; 整句已带前段不重复。
  // 添加常用语: 长按备选选「添加」-> 候选选「常用语」。
  func testSegmentChainKeepsEarlierSegment() {
    XCTAssertEqual(
      RimeContext.mergedSegmentCommitText(
        committedPrefix: "添加", displayedText: "常用语"),
      "添加常用语")
    XCTAssertEqual(
      RimeContext.mergedSegmentCommitText(
        committedPrefix: "识别", displayedText: "成"),
      "识别成")
    XCTAssertEqual(
      RimeContext.mergedSegmentCommitText(
        committedPrefix: "添加", displayedText: "添加常用语"),
      "添加常用语")
    XCTAssertEqual(
      RimeContext.mergedSegmentCommitText(
        committedPrefix: "", displayedText: "少吧"),
      "少吧")
    XCTAssertEqual(
      RimeContext.mergedSegmentCommitText(
        committedPrefix: "视频", displayedText: "里的"),
      "视频里的")
  }

  // de (2026-12-24): 精确单字 的/地/得 前 3,
  // 简拼词 的都/等等 随后, 无关 呵呵/嗯嗯 沉尾。
  func testDeExactSinglesFirst() {
    func c(_ t: String, _ sub: String, _ i: Int) -> CandidateSuggestion {
      CandidateSuggestion(index: i, label: "", text: t, subtitle: sub)
    }
    let ranked = RimeContext.rankFullPinyinCandidates(
      [c("点的", "dian de", 0), c("的都", "de dou", 1),
       c("呵呵", "he he", 2), c("嗯嗯", "en en", 3),
       c("等等", "deng deng", 4), c("对的", "dui de", 5),
       c("到", "dao", 6), c("的", "de", 7),
       c("地", "de", 8), c("得", "de", 9)],
      remainingInput: "33", preedit: "de",
      exemptWords: { [] })
    XCTAssertEqual(
      Array(ranked.prefix(3)).map { $0.text }, ["的", "地", "得"])
    XCTAssertFalse(
      Array(ranked.prefix(5)).map { $0.text }.contains("呵呵"))
  }

  // 稍微大了点: 注释与切分全等的整句领衔, 展开不混
  // 化学式/纯数字垃圾。
  func testWeChatExactSentenceFirstAndGarbageDropped() {
    func c(_ t: String, _ sub: String, _ i: Int) -> CandidateSuggestion {
      CandidateSuggestion(index: i, label: "", text: t, subtitle: sub)
    }
    let segments = ["shao", "wei", "da", "le", "dian"]
    let laid = RimeContext.weChatCandidateLayout(
      exact: [c("前卫队", "qian wei dui", 0),
              c("稍微大了点", "shao wei da le dian", 1),
              c("CaSO4·2H2O", "", 2), c("8", "", 3),
              c("稍", "shao", 4)],
      prefixWords: [], remainingSegments: 5, segments: segments)
    XCTAssertEqual(laid.first?.text, "稍微大了点")
    // 准入尾沉展开绝对尾不删 (审计 3)。
    XCTAssertEqual(Array(laid.suffix(2)).map { $0.text },
                   ["CaSO4·2H2O", "8"])
  }

  // 微信规格: 整句 -> 5/4/3/2 字组 -> 单字 -> emoji
  // 绝对尾, 不许单字在词组前、emoji 混排。
  func testWeChatGroupingOrderAndEmojiTail() {
    func c(_ t: String, _ sub: String, _ i: Int) -> CandidateSuggestion {
      CandidateSuggestion(index: i, label: "", text: t, subtitle: sub)
    }
    let segments = ["wo", "xi", "wang", "ni", "neng", "lai"]
    let laid = RimeContext.weChatCandidateLayout(
      exact: [c("我希望你能来", "wo xi wang ni neng lai", 0),
              c("我", "wo", 1), c("😀", "", 2),
              c("我希望", "wo xi wang", 3),
              c("我希望你能", "wo xi wang ni neng", 4),
              c("我希望你", "wo xi wang ni", 5),
              c("我希", "wo xi", 6)],
      prefixWords: [], remainingSegments: 6, segments: segments)
    XCTAssertEqual(laid.map { $0.text },
      ["我希望你能来", "我希望你能", "我希望你", "我希望",
       "我希", "我", "😀"])
  }

  // 影子词分组插入: 已显示相对序不动, 词组进单字前。
  func testGroupedInsertMerge() {
    func c(_ t: String, _ i: Int) -> CandidateSuggestion {
      CandidateSuggestion(index: i, label: "", text: t)
    }
    let merged = RimeContext.groupedInsertMerge(
      old: [c("我希望你能来", 0), c("我", 1), c("😀", 2)],
      new: [c("我希望你能来", 0), c("我希望", -4),
            c("我希望的", -4), c("我", 1), c("😀", 2)])
    XCTAssertEqual(merged.map { $0.text },
      ["我希望你能来", "我希望的", "我希望", "我", "😀"])
  }

  // 相关 emoji 第一行非首位, 无关 emoji 沉尾。
  func testRelevantEmojiPlacement() {
    func c(_ t: String, _ i: Int) -> CandidateSuggestion {
      CandidateSuggestion(index: i, label: "", text: t)
    }
    let laid = RimeContext.sinkEmojiCandidates(
      [c("😂", 0), c("笑哭", 1), c("笑", 2), c("哭", 3),
       c("⚽", 4), c("小", 5)])
    XCTAssertEqual(laid.map { $0.text },
      ["笑哭", "笑", "哭", "😂", "小", "⚽"])
    let football = RimeContext.sinkEmojiCandidates(
      [c("足球", 0), c("足", 1), c("⚽", 2), c("😂", 3)])
    XCTAssertEqual(football.map { $0.text },
      ["足球", "足", "⚽", "😂"])
  }

  // 类规则泛化 (非点名例子): 数字段 yi 精确单字领衔;
  // na 精确单字压简拼词; 简拼段整句对齐领衔; 注释
  // 汉字相关 emoji (不在内置表) 进第一行。
  func testClassRulesBeyondNamedExamples() {
    func c(_ t: String, _ sub: String, _ i: Int) -> CandidateSuggestion {
      CandidateSuggestion(index: i, label: "", text: t, subtitle: sub)
    }
    let yi = RimeContext.rankFullPinyinCandidates(
      [c("一套", "yi tao", 0), c("一样", "yi yang", 1),
       c("一", "yi", 2), c("已", "yi", 3), c("以", "yi", 4),
       c("医院", "yi yuan", 5)],
      remainingInput: "94", preedit: "94", exemptWords: { [] })
    XCTAssertEqual(Array(yi.prefix(3)).map { $0.text },
                   ["一", "已", "以"])
    let na = RimeContext.rankFullPinyinCandidates(
      [c("哪里", "na li", 0), c("那么", "na me", 1),
       c("拿", "na", 2), c("哪", "na", 3), c("那", "na", 4)],
      remainingInput: "62", preedit: "na", exemptWords: { [] })
    XCTAssertEqual(Array(na.prefix(3)).map { $0.text },
                   ["拿", "哪", "那"])
    let segments = ["s", "gao", "wei", "da", "le", "dian"]
    let laid = RimeContext.weChatCandidateLayout(
      exact: [c("前卫队到了店", "qian wei dui dao le dian", 0),
              c("稍微大了点", "shao wei da le dian", 1)],
      prefixWords: [], remainingSegments: 6, segments: segments)
    XCTAssertEqual(laid.first?.text, "稍微大了点")
    let kiwi = RimeContext.sinkEmojiCandidates(
      [c("猕猴桃", "mi hou tao", 0), c("猕", "mi", 1),
       CandidateSuggestion(index: 2, label: "", text: "🥝",
                           subtitle: "猕猴桃"),
       c("😂", "", 3)])
    XCTAssertEqual(kiwi.map { $0.text },
                   ["猕猴桃", "猕", "🥝", "😂"])
  }

  func testWeChatLayoutNotForShortComposition() {
    let exact = [candidate("天气怎么样", index: 0),
                 candidate("天气", index: 1)]
    XCTAssertEqual(
      RimeContext.weChatCandidateLayout(
        exact: exact, prefixWords: [], remainingSegments: 4)
        .map { $0.text },
      ["天气怎么样", "天气"])
  }

  func testWeChatLayoutFourCharGroupFirst() {
    // wo'shi'yi'xia'da'chang'ju: 4 字组我试一下打头,
    // 然后 3 字、2 字、单字 (2026-12-23 用户拆分法)。
    let prefix = [
      sub("我试一下", index: -4, "wo shi yi xia"),
      sub("我十一", index: -4, "wo shi yi"),
      sub("我是", index: -4, "wo shi"),
      sub("我", index: -4, "wo"),
    ]
    let laid = RimeContext.weChatCandidateLayout(
      exact: [sub("我试一下打长句", index: 0, "wo shi yi xia da chang ju", highlighted: true)],
      prefixWords: prefix, remainingSegments: 7,
      segments: ["wo", "shi", "yi", "xia", "da", "chang", "ju"])
    XCTAssertEqual(laid.map { $0.text },
      ["我试一下打长句", "我试一下", "我十一", "我是", "我"])
  }

  func testExpandedLayoutDropsUnverifiedThreeCharRows() {
    // build-174 真机 wo'shi'yi'xia'da'chang'ku 展开:
    // 引擎续抓 3 字垃圾行 (我是在 wo'shi'zai 等简拼/
    // 异读) 占满、2 字组沉底、无 4 字组。布局须摘掉
    // 未核验词, 顺序整句→4 字→3 字→2 字→单字。
    let exact = [
      sub("我试一下大长裤", index: 0,
          "wo shi yi xia da chang ku", highlighted: true),
      sub("我试一下发长裤", index: 1, "wo shi yi xia fa chang ku"),
      sub("我试一下打长裤", index: 2, "wo shi yi xia da chang ku"),
      sub("我试着", index: 3, "wo shi zhe"),
      sub("我是在", index: 4, "wo shi zai"),
      sub("我实在", index: 5, "wo shi zai"),
      sub("我是想", index: 6, "wo shi xiang"),
      sub("我是要", index: 7, "wo shi yao"),
      sub("我始终", index: 8, "wo shi zhong"),
      sub("卧室中", index: 9, "wo shi zhong"),
    ]
    let prefix = [
      sub("我试一下", index: -4, "wo shi yi xia"),
      sub("我十一", index: -4, "wo shi yi"),
      sub("我是", index: -4, "wo shi"),
      sub("我试", index: -4, "wo shi"),
      sub("我", index: -4, "wo"),
    ]
    let laid = RimeContext.weChatCandidateLayout(
      exact: exact, prefixWords: prefix, remainingSegments: 7,
      segments: ["wo", "shi", "yi", "xia", "da", "chang", "ku"])
    XCTAssertEqual(laid.map { $0.text }, [
      "我试一下大长裤", "我试一下发长裤", "我试一下打长裤",
      "我试一下", "我十一", "我是", "我试", "我",
    ])
  }

  // 影子合并全部 class0/1 先行 (旧 keepWholeFirst
  // 只保一个整词); 冻结只保类内序, 迟到精确入组。
  func testShadowMergeAllExactFirstAndFreezeIntraClass() {
    func c(_ t: String, _ sub: String, _ i: Int)
      -> CandidateSuggestion {
      CandidateSuggestion(
        index: i, label: "", text: t, subtitle: sub)
    }
    let merged = RimeContext.mergePartialWords(
      [c("美容", "mei rong", -4)],
      into: [c("内容的", "nei rong de", 0),
             c("美容的", "mei rong de", 1),
             c("美容地", "mei rong de", 2)],
      keepWholeFirst: true,
      segments: ["mei", "rong", "de"])
    XCTAssertEqual(merged.map { $0.text },
                   ["美容的", "美容地", "美容", "内容的"])
    let frozen = RimeContext.stabilizedMerge(
      old: [c("是啊", "shi a", 0), c("是", "shi", 1)],
      new: [c("是啊", "shi a", 0), c("是", "shi", 1),
            c("是不是", "shi bu shi", 2)],
      preedit: "shi'bu'shi")
    XCTAssertEqual(frozen.map { $0.text },
                   ["是不是", "是", "是啊"])
  }

  // 展开影子收集放宽: 注释归一 (括号/声调)、无注释
  // 按来源+字数接受起始段词, 异读仍拒。
  func testShadowPrefixWordRelaxedCollection() {
    func c(_ t: String, _ sub: String) -> CandidateSuggestion {
      CandidateSuggestion(
        index: 0, label: "", text: t, subtitle: sub)
    }
    let segments = ["da", "qing", "dan", "gei", "wo"]
    XCTAssertTrue(RimeContext.isShadowPrefixWord(
      c("打", ""), segments: segments, syllableCount: 1))
    XCTAssertTrue(RimeContext.isShadowPrefixWord(
      c("打清单", "［da］ qing1 dan"),
      segments: segments, syllableCount: 3))
    XCTAssertTrue(RimeContext.isShadowPrefixWord(
      c("打清单给", ""), segments: segments, syllableCount: 4))
    XCTAssertFalse(RimeContext.isShadowPrefixWord(
      c("读清单", "du qing dan"),
      segments: segments, syllableCount: 3))
    XCTAssertFalse(RimeContext.isShadowPrefixWord(
      c("2", ""), segments: segments, syllableCount: 1))
  }
}
