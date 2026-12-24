//
//  FullPinyinRankingTest.swift
//  HamsterKeyboardKitTests
//
//  全拼优先回归 (2026-12-22 截图): 九键 w'tao 候选
//  一套 (yi'tao) / 再谈 (zai'tan) 靠词频居首, 非末
//  音节只读声母且声母与切分段 w 不一致; 声母对齐的
//  我套 (wo'tao) 必须排在它们前面。只有末音节可
//  只读声母; 有全覆盖替代且合规充足时非末简拼摘掉,
//  学过词豁免。
//

@testable import HamsterKeyboardKit

import XCTest

final class FullPinyinRankingTest: XCTestCase {
  private func candidate(
    _ text: String, _ subtitle: String, index: Int
  ) -> CandidateSuggestion {
    CandidateSuggestion(
      index: index, label: "", text: text, subtitle: subtitle)
  }

  func testWTaoInitialMismatchDemotedBelowAligned() {
    // 九键 9826, preedit 切分 w'tao: 三个候选都是
    // 非末音节只读声母 (无合规候选), 靠声母是否与
    // 切分段 w 一致分序, 一套/再谈不能靠词频居首。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("一套", "yi tao", index: 0),
        candidate("再谈", "zai tan", index: 1),
        candidate("我套", "wo tao", index: 2),
      ],
      remainingInput: "9826", preedit: "w'tao",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["我套", "一套", "再谈"])
  }

  func testWTaoLearnedExemptStays() {
    // 学过词豁免不被摘/不沉尾, 但 exact/对齐必须领衔:
    // 一套学过也排在对齐的我套之后 (对齐组尾), 不再
    // 靠学习压过全拼对齐候选。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("一套", "yi tao", index: 0),
        candidate("我套", "wo tao", index: 1),
        candidate("再谈", "zai tan", index: 2),
      ],
      remainingInput: "9826", preedit: "w'tao",
      exemptWords: { ["一套"] })
    XCTAssertEqual(ranked.map { $0.text }, ["我套", "一套", "再谈"])
  }

  func testNonFinalInitialOnlyRemovedWhenFullCoveragePlenty() {
    // 26 键 nihao: 三个全覆盖候选在场, 非末简拼
    // 哪好 (na hao 只读 n) 直接摘掉。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("哪好", "na hao", index: 0),
        candidate("你好", "ni hao", index: 1),
        candidate("拟好", "ni hao", index: 2),
        candidate("你号", "ni hao", index: 3),
      ],
      remainingInput: "nihao", preedit: "ni hao",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["你好", "拟好", "你号"])
  }

  func testNonFinalInitialOnlyKeptWhenAlternativesScarce() {
    // 合规不足 3 个时只降不摘, 仍可手动选。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("哪好", "na hao", index: 0),
        candidate("你好", "ni hao", index: 1),
      ],
      remainingInput: "nihao", preedit: "ni hao",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["你好", "哪好"])
  }

  func testLastSyllableInitialOnlyIsCompliant() {
    // zhongg 中国: 末音节只读声母合规, 不降不摘。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("中国", "zhong guo", index: 0),
        candidate("中过", "zhong guo", index: 1),
      ],
      remainingInput: "zhongg", preedit: "zhong g",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["中国", "中过"])
  }

  func testAllInitialAbbreviationIsCompliant() {
    // 整串声母简拼例外: 59 可以 (ke yi) 不降。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("可以", "ke yi", index: 0),
        candidate("可以", "ke yi", index: 1),
      ],
      remainingInput: "59", preedit: "k y",
      exemptWords: { [] })
    XCTAssertEqual(ranked.count, 2)
    XCTAssertEqual(ranked.first?.index, 0)
  }

  func testAbbreviationInitialsMustMatchExactly() {
    // w'm (九键 96): 我们 wo'men 声母全对保留;
    // 这么 zhe'me / 一年 yi'nian 九键同键但声母不对,
    // 一路 yi'lu 同理, 全部摘掉。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [
        candidate("我们", "wo men", index: 0),
        candidate("这么", "zhe me", index: 1),
        candidate("一年", "yi nian", index: 2),
        candidate("一路", "yi lu", index: 3),
        candidate("文明", "wen ming", index: 4),
      ],
      remainingInput: "96", preedit: "w'm",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["我们", "文明"])
  }

  func testSingleSyllableWoExactSingleFirst() {
    // wo 全拼: 我第一, 我们类简拼词在精确单字之后。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("我们", "wo men", index: 0),
       candidate("我", "［wo］", index: 1),
       candidate("窝", "wo", index: 2)],
      remainingInput: "96", preedit: "wo", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["我", "窝", "我们"])
  }

  func testThreeSyllableFullCoverageBeforePrefixWord() {
    // jiao'pan'ji: 全覆盖三字词在前, 两字前缀绞盘
    // 随后, 音节不对齐的键盘沉后。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("绞盘", "jiao pan", index: 0),
       candidate("绞盘机", "jiao pan ji", index: 1),
       candidate("键盘机", "jian pan ji", index: 2),
       candidate("键盘", "jian pan", index: 3)],
      remainingInput: "5426726454", preedit: "jiao pan ji",
      exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["绞盘机", "绞盘", "键盘机", "键盘"])
  }

  func testSingleSyllableMaExactSinglesBeforeAbbreviationWords() {
    // ma: 没错/明白只对声母 m、那边声母都不对, 靠九键
    // 62 整串简拼合规压在吗前面; 精确单字前三, 补全
    // 词妈妈随后, 简拼词最后。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("没错", "mei cuo", index: 0),
       candidate("那边", "na bian", index: 1),
       candidate("明白", "ming bai", index: 2),
       candidate("吗", "ma", index: 3),
       candidate("麻", "ma", index: 4),
       candidate("马", "ma", index: 5),
       candidate("妈妈", "ma ma", index: 6)],
      remainingInput: "62", preedit: "ma", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["吗", "麻", "马", "妈妈", "没错", "明白", "那边"])
  }

  func testSingleSyllableBuExactSinglesFirstThree() {
    // bu: 不/步/部精确单字前三, 不同 (首音节精确补全)
    // 随后, 拜托/白天只对声母 b 的简拼词最后。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("拜托", "bai tuo", index: 0),
       candidate("白天", "bai tian", index: 1),
       candidate("不同", "bu tong", index: 2),
       candidate("不", "bu", index: 3),
       candidate("步", "bu", index: 4),
       candidate("部", "bu", index: 5),
       candidate("布", "bu", index: 6)],
      remainingInput: "28", preedit: "bu", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["不", "步", "部", "不同", "布", "拜托", "白天"])
  }

  func testSingleSyllableZheExactBeforeCompletionAndMismatch() {
    // zhe: 这个首音节精确补全, 一定/一点首音节不对齐;
    // 这注释为空 (不判单字) 也不能被这个压住, 着多
    // 读音注释含 zhe 算精确。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("这个", "zhe ge", index: 0),
       candidate("一定", "yi ding", index: 1),
       candidate("一点", "yi dian", index: 2),
       candidate("这", "", index: 3),
       candidate("着", "zhao zhe", index: 4)],
      remainingInput: "943", preedit: "zhe", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["着", "这", "这个", "一定", "一点"])
  }

  func testAbbreviationPlusFullSyllableExactAlignedFirst() {
    // y'ge: 一个 yi'ge 简拼+全拼逐段对齐领衔; 这个
    // 首段不对齐但 ge 精确, 一点首段对齐但 dian 不对
    // 齐, 知道两段都不对齐, 依次沉后, 不许靠 DP 合规/
    // 不判压过一个。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("这个", "zhe ge", index: 0),
       candidate("一点", "yi dian", index: 1),
       candidate("知道", "zhi dao", index: 2),
       candidate("一个", "yi ge", index: 3)],
      remainingInput: "943", preedit: "y'ge", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["一个", "这个", "一点", "知道"])
  }

  func testRGuoAlignedRuGuoBeforeShuoGuo() {
    // r'guo: 如果 ru'guo 简拼+全拼对齐必须第一 (空格
    // 目标), 说过 shuo'guo 首段不对齐沉后。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("说过", "shuo guo", index: 0),
       candidate("不过", "bu guo", index: 1),
       candidate("如果", "ru guo", index: 2)],
      remainingInput: "7486", preedit: "r'guo", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["如果", "说过", "不过"])
  }

  func testLearnedExemptNeverBeatsExactSingle() {
    // 学过词豁免只升到对齐组尾: 没错学过也不能越过
    // 精确单字吗与对齐补全妈妈, 但排在未学简拼词前。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("没错", "mei cuo", index: 0),
       candidate("明白", "ming bai", index: 1),
       candidate("妈妈", "ma ma", index: 2),
       candidate("吗", "ma", index: 3)],
      remainingInput: "62", preedit: "ma",
      exemptWords: { ["没错"] })
    XCTAssertEqual(ranked.map { $0.text },
      ["吗", "妈妈", "没错", "明白"])
  }

  func testCommittedPrefixDoesNotPolluteSegments() {
    // 已选中文前导 + 剩余 ma: 切分只取尾部 ma,
    // 精确单字仍领衔。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("没错", "mei cuo", index: 0),
       candidate("吗", "ma", index: 1)],
      remainingInput: "62", preedit: "我ma", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text }, ["吗", "没错"])
  }

  func testNormalizedHighlightAlwaysOnSpaceTarget() {
    // 胶囊恒在空格目标: 引擎高亮标志停在第 4 位如果
    // 上、首位说过时, 归一后胶囊只在首位; 常用语打头
    // 时胶囊在首位引擎候选 (空格目标) 而非常用语;
    // 分段短词打头时胶囊在短词 (空格选短词)。
    func item(_ text: String, _ index: Int, _ highlighted: Bool)
      -> CandidateSuggestion {
      CandidateSuggestion(
        index: index, label: "", text: text,
        isAutocomplete: highlighted, subtitle: nil)
    }
    let wandered = RimeContext.normalizedHighlight([
      item("说过", 0, false), item("不过", 1, false),
      item("如果", 3, true)])
    XCTAssertEqual(
      wandered.map { $0.isAutocomplete }, [true, false, false])
    let phraseHead = RimeContext.normalizedHighlight([
      item("常用语词", -1, true), item("如果", 2, true),
      item("说过", 0, false)])
    XCTAssertEqual(
      phraseHead.map { $0.isAutocomplete }, [false, true, false])
    let partialHead = RimeContext.normalizedHighlight([
      item("如果", -4, false), item("如果说", 0, true)])
    XCTAssertEqual(
      partialHead.map { $0.isAutocomplete }, [true, false])
  }

  func testSingleSyllableDeExactSingleFirst() {
    // de: 的领衔, 的都类简拼保留其后, 呵呵无关沉尾。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("的都", "de dou", index: 0),
       candidate("呵呵", "he he", index: 1),
       candidate("嗯嗯", "en en", index: 2),
       candidate("的", "de", index: 3),
       candidate("大", "da", index: 4)],
      remainingInput: "33", preedit: "de", exemptWords: { [] })
    XCTAssertEqual(ranked.map { $0.text },
      ["的", "的都", "大", "呵呵", "嗯嗯"])
  }

  func testParticleCompletionShiPinJieD() {
    // shi'pin'jie'd 要「视频里的」: 尾声母 d 补助词
    // 的, 口语频率压过食品街/视频解读类名词组。
    // 整句候选无注释也按类救 (末段声母对上助词)。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("食品街", "shi pin jie", index: 0),
       candidate("视频解读", "shi pin jie du", index: 1),
       candidate("食品节", "shi pin jie", index: 2),
       candidate("视频里的", "", index: 3)],
      remainingInput: "7447465433", preedit: "shi'pin'jie'd",
      exemptWords: { [] })
    XCTAssertEqual(ranked.first?.text, "视频里的")
  }

  func testParticleCompletionShaoBa() {
    // shao'ba 要「少吧」: 尾助词吧组领衔于烧包/勺把
    // 类同码名词, 组内保引擎序。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("烧包", "shao bao", index: 0),
       candidate("勺把", "shao ba", index: 1),
       candidate("少吧", "shao ba", index: 2),
       candidate("烧白", "shao bai", index: 3)],
      remainingInput: "742622", preedit: "shao'ba",
      exemptWords: { [] })
    XCTAssertEqual(ranked.first?.text, "少吧")
  }

  func testExactSingleShaoLeTopThree() {
    // 统计回归 (2026-12-24): 少 shao rank8、了 le
    // rank6——精确单字在续抓批次才到时被冻结合并
    // 压回尾部。分区函数本身须保证精确单字前 3,
    // 简拼词 (少数/了解) 不许压过。
    let shao = RimeContext.rankFullPinyinCandidates(
      [candidate("少数", "shao shu", index: 0),
       candidate("勺", "shao", index: 1),
       candidate("烧", "shao", index: 2),
       candidate("少", "shao", index: 3),
       candidate("稍", "shao", index: 4)],
      remainingInput: "7426", preedit: "shao",
      exemptWords: { [] })
    XCTAssertEqual(Array(shao.prefix(3)).map { $0.text },
                   ["勺", "烧", "少"])
    let le = RimeContext.rankFullPinyinCandidates(
      [candidate("了解", "liao jie", index: 0),
       candidate("乐", "le", index: 1),
       candidate("了", "le", index: 2),
       candidate("勒", "le", index: 3)],
      remainingInput: "53", preedit: "le",
      exemptWords: { [] })
    XCTAssertEqual(Array(le.prefix(3)).map { $0.text },
                   ["乐", "了", "勒"])
  }

  func testQueShiFullWordBeforeRareSingle() {
    // que'shi: 生僻单字湸 (注释吃满全码) 不许压在
    // 全覆盖精确词确实前面; 多段精确词领衔、单字随后。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("湸", "que shi", index: 0),
       candidate("确实", "que shi", index: 1),
       candidate("却是", "que shi", index: 2)],
      remainingInput: "783744", preedit: "que'shi",
      exemptWords: { [] })
    XCTAssertEqual(ranked.first?.text, "确实")
    XCTAssertEqual(ranked.last?.text, "湸")
  }

  func testHouXuanCiExactBeatsDigitCollision() {
    // hou'xuan'ci: 购物啊 (gou'wu'a) 九键撞码且尾字啊,
    // 不许靠尾助词误判压过精确候选词, 更不许留残段。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("购物啊", "gou wu a", index: 0),
       candidate("候选词", "hou xuan ci", index: 1),
       candidate("后选词", "hou xuan ci", index: 2)],
      remainingInput: "468982624", preedit: "hou'xuan'ci",
      exemptWords: { [] })
    XCTAssertEqual(ranked.first?.text, "候选词")
    XCTAssertFalse(ranked.contains { $0.text == "购物啊" })
  }

  func testCandidateQualityMetrics() {
    // 自动化候选测试集指标: top1 / 目标名次 / 前5垃圾率。
    // 用例集固定, 改排序后指标退化即红。
    let cases: [(input: String, preedit: String, target: String,
                 candidates: [CandidateSuggestion])] = [
      ("783744", "que'shi", "确实",
       [candidate("湸", "que shi", index: 0),
        candidate("确实", "que shi", index: 1)]),
      ("468982624", "hou'xuan'ci", "候选词",
       [candidate("购物啊", "gou wu a", index: 0),
        candidate("候选词", "hou xuan ci", index: 1)]),
      ("33", "de", "的",
       [candidate("呵呵", "he he", index: 0),
        candidate("的", "de", index: 1)]),
      ("742622", "shao'ba", "少吧",
       [candidate("烧包", "shao bao", index: 0),
        candidate("少吧", "shao ba", index: 1)]),
      ("28", "bu", "不",
       [candidate("拜托", "bai tuo", index: 0),
        candidate("不", "bu", index: 1),
        candidate("步", "bu", index: 2)]),
    ]
    var top1 = 0
    var rankSum = 0
    for testCase in cases {
      let ranked = RimeContext.rankFullPinyinCandidates(
        testCase.candidates, remainingInput: testCase.input,
        preedit: testCase.preedit, exemptWords: { [] })
      let gated = RimeContext.applyAdmissionGate(
        ranked, exemptWords: [],
        level: { $0 == "湸" ? 0 : 1 })
      if gated.first?.text == testCase.target { top1 += 1 }
      rankSum += (gated.firstIndex { $0.text == testCase.target } ?? 9) + 1
      XCTAssertEqual(
        RimeContext.rareGarbageRate(
          gated, frontCount: 5, level: { $0 == "湸" ? 0 : 1 }),
        0, "前5不许有生僻垃圾: \(testCase.preedit)")
    }
    XCTAssertEqual(top1, cases.count, "top1 必须全中")
    XCTAssertEqual(rankSum, cases.count, "目标词平均名次必须为1")
  }

  func testAbbreviationSegmentInitialStrict() {
    // que'shi'k'y 不许出确实你要 (k 段 ni 声母对不上):
    // 声母段严格对齐, 有对齐候选时不对齐等字数词摘除。
    let ranked = RimeContext.rankFullPinyinCandidates(
      [candidate("确实你要", "que shi ni yao", index: 0),
       candidate("却是你要", "que shi ni yao", index: 1),
       candidate("确实可以", "que shi ke yi", index: 2)],
      remainingInput: "78374459", preedit: "que'shi'k'y",
      exemptWords: { [] })
    XCTAssertFalse(ranked.contains { $0.text == "确实你要" })
    XCTAssertEqual(ranked.first?.text, "确实可以")
  }

  func testEnforceFullCoverageBeforePrefix() {
    // zhi'you'jie'tu: 前缀词只有压无注释全覆盖
    // 只有截图 (2026-12-24 真机), 终局不变量纠正;
    // pin'yin'lan 同类。已分段选词 (有前导) 不动。
    let ranked = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("只有", "zhi you", index: 0),
       candidate("只有截图", "", index: 1),
       candidate("只有家图", "", index: 2)],
      preedit: "zhi'you'jie'tu")
    XCTAssertEqual(
      ranked.map { $0.text }, ["只有截图", "只有家图", "只有"])
    let lan = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("拼音", "pin yin", index: 0),
       candidate("拼音兰", "", index: 1)],
      preedit: "pin'yin'lan")
    XCTAssertEqual(lan.map { $0.text }, ["拼音兰", "拼音"])
    let segmented = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("只有", "zhi you", index: 0),
       candidate("只有截图", "", index: 1)],
      preedit: "我zhi'you'jie'tu")
    XCTAssertEqual(segmented.map { $0.text }, ["只有", "只有截图"])
  }
}
