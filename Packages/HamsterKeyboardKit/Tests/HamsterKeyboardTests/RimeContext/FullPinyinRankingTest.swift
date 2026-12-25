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

  // 终局类分区 (2026-12-25 审计): 非精确前缀的异读/
  // 同码/准入尾压精确, 旧 enforce 只救精确前缀时
  // 全部 no-op。class0 精确 > class1 简拼对齐 >
  // class2 前缀/未核验 > class3 异读 > class4 准入尾。
  func testFinalClassPartitionAuditExamples() {
    let shiBuShi = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("是啊", "shi a", index: 0),
       candidate("是", "shi", index: 1),
       candidate("是不是", "shi bu shi", index: 2)],
      preedit: "shi'bu'shi")
    XCTAssertEqual(shiBuShi.map { $0.text },
                   ["是不是", "是", "是啊"])
    let meiRongDe = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("内容", "nei rong", index: 0),
       candidate("内容的", "nei rong de", index: 1),
       candidate("美容的", "mei rong de", index: 2)],
      preedit: "mei'rong'de")
    XCTAssertEqual(meiRongDe.first?.text, "美容的")
    XCTAssertEqual(meiRongDe.last?.text, "内容的")
    let digitTail = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("2", "", index: 0),
       candidate("请单给我", "qing dan gei wo", index: 1)],
      preedit: "qing'dan'gei'wo")
    XCTAssertEqual(digitTail.map { $0.text }, ["请单给我", "2"])
    let hcl = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("HCl", "", index: 0),
       candidate("完全没", "wan quan mei", index: 1),
       candidate("完全没有", "wan quan mei you", index: 2)],
      preedit: "wan'quan'mei'y")
    XCTAssertEqual(hcl.map { $0.text },
                   ["完全没有", "完全没", "HCl"])
    // B超/T恤含汉字不是准入尾, 精确时不沉。
    XCTAssertFalse(RimeContext.isNonHanAdmissionTail("B超"))
    XCTAssertFalse(RimeContext.isNonHanAdmissionTail("T恤"))
    XCTAssertTrue(RimeContext.isNonHanAdmissionTail("CaSO₄"))
    XCTAssertTrue(RimeContext.isNonHanAdmissionTail("α"))
  }

  // build-230 真机: mei'ci'geng'xin 每次第一、每次
  // 更新第二、没逼格第三。同类 (class2) 内旧子序只认
  // index>=0 无注释全长, 注释只标前段/影子来源的全长
  // 与精确前缀同子序保原序, 触发判定也看不见倒置。
  // 修: 同类覆盖长者先 + 覆盖倒置触发, 三种注释形态
  // (全注释/前段注释/无注释影子) 都须每次更新领衔。
  func testCoverageMonotonicWithinClassMeiCiGengXin() {
    for full in [
      candidate("每次更新", "mei ci geng xin", index: 1),
      candidate("每次更新", "mei ci", index: 1),
      candidate("每次更新", "", index: -4),
    ] {
      let ranked = RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("每次", "mei ci", index: 0), full,
         candidate("没逼格", "mei bi ge", index: 2)],
        preedit: "mei'ci'geng'xin")
      XCTAssertEqual(ranked.first?.text, "每次更新")
      XCTAssertEqual(ranked.last?.text, "没逼格")
    }
    // 同类覆盖梯度: 4>3>2 段覆盖依次, 不靠原序。
    let ladder = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("每次", "mei ci", index: 0),
       candidate("每次更", "mei ci geng", index: 1),
       candidate("每次更新", "mei ci", index: 2)],
      preedit: "mei'ci'geng'xin")
    XCTAssertEqual(ladder.map { $0.text },
                   ["每次更新", "每次更", "每次"])
    // 旧例回归: 是不是/美容的/只有截图/拼音兰/
    // 清单给我/完全没有/视频里的/少吧 同表口径不变。
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("是啊", "shi a", index: 0),
         candidate("是不是", "shi bu shi", index: 1)],
        preedit: "shi'bu'shi").first?.text, "是不是")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("内容", "nei rong", index: 0),
         candidate("美容的", "mei rong de", index: 1)],
        preedit: "mei'rong'de").first?.text, "美容的")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("只有", "zhi you", index: 0),
         candidate("只有截图", "", index: 1)],
        preedit: "zhi'you'jie'tu").first?.text, "只有截图")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("拼音", "pin yin", index: 0),
         candidate("拼音兰", "", index: 1)],
        preedit: "pin'yin'lan").first?.text, "拼音兰")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("2", "", index: 0),
         candidate("清单给我", "qing dan gei wo", index: 1)],
        preedit: "qing'dan'gei'wo").first?.text, "清单给我")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("HCl", "", index: 0),
         candidate("完全没有", "wan quan mei you", index: 1)],
        preedit: "wan'quan'mei'y").first?.text, "完全没有")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("食品街", "shi pin jie", index: 0),
         candidate("视频里的", "", index: 1)],
        preedit: "shi'pin'jie'd").first?.text, "视频里的")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("勺把", "shao ba", index: 0),
         candidate("少吧", "shao ba", index: 1)],
        preedit: "shao'ba").first?.text, "少吧")
  }

  // build-230 真机三例锚点 + 显示序评测入口同函数:
  // kan'bu'dao 凵生僻部首压看不到; c'd 别的/吃饭
  // 简拼声母不对齐占前排; mei'you'biao'qian 没有
  // 前缀压没有标签、没有啊好巧垃圾整句在前。
  func testAnchorKanBuDaoCdMeiYouBiaoQian() {
    let kan = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("凵", "kan", index: 0),
       candidate("看不到", "kan bu dao", index: 1),
       candidate("看不", "kan bu", index: 2)],
      preedit: "kan'bu'dao")
    XCTAssertEqual(kan.map { $0.text },
                   ["看不到", "看不", "凵"])
    let cd = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("吃的", "chi de", index: 0),
       candidate("别的", "bie de", index: 1),
       candidate("吃饭", "chi fan", index: 2),
       candidate("变得", "bian de", index: 3),
       candidate("吃到", "chi dao", index: 4)],
      preedit: "c'd")
    XCTAssertEqual(cd.map { $0.text },
                   ["吃的", "吃到", "别的", "吃饭", "变得"])
    let mei = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("没有", "mei you", index: 0),
       candidate("没有啊好巧", "mei you a hao qiao", index: 1),
       candidate("没有标签", "mei you biao qian", index: 2)],
      preedit: "mei'you'biao'qian")
    XCTAssertEqual(mei.first?.text, "没有标签")
    XCTAssertEqual(mei.last?.text, "没有啊好巧")
    // 显示序评测入口与真机分区同一函数: 原始序每次
    // 第一, 显示序每次更新第一 (评测盲区回归钉)。
    let display = RimeContext
      .displayOrderedCandidatesForEvaluation(
        [candidate("每次", "mei ci", index: 0),
         candidate("每次更新", "mei ci", index: 1),
         candidate("没逼格", "mei bi ge", index: 2)],
        inputDigits: "63424436946",
        pinyin: "mei ci geng xin")
    XCTAssertEqual(display.candidates.first?.text, "每次更新")
    let displayKan = RimeContext
      .displayOrderedCandidatesForEvaluation(
        [candidate("凵", "kan", index: 0),
         candidate("看不到", "kan bu dao", index: 1)],
        inputDigits: "52628326", pinyin: "kan bu dao")
    XCTAssertEqual(displayKan.candidates.first?.text, "看不到")
    let displayCd = RimeContext
      .displayOrderedCandidatesForEvaluation(
        [candidate("别的", "bie de", index: 0),
         candidate("吃的", "chi de", index: 1)],
        inputDigits: "23", pinyin: "c d")
    XCTAssertEqual(displayCd.candidates.first?.text, "吃的")
  }

  func testFinalPartitionPhrasePinnedEmojiConstraints() {
    func item(_ text: String, _ sub: String, _ index: Int)
      -> CandidateSuggestion {
      CandidateSuggestion(
        index: index, label: "", text: text, subtitle: sub)
    }
    // 常用语 -1 有 class0 时排其组后, 不打头。
    let phrase = RimeContext.enforceFullCoverageBeforePrefix(
      [item("美容的店", "常用语", -1),
       item("美容", "mei rong", 0),
       item("美容的", "mei rong de", 1)],
      preedit: "mei'rong'de")
    XCTAssertEqual(phrase.map { $0.text },
                   ["美容的", "美容的店", "美容"])
    // 无 class0 时常用语可打头 (原序不动)。
    let phraseNoExact = RimeContext
      .enforceFullCoverageBeforePrefix(
        [item("美容的店", "常用语", -1),
         item("美容", "mei rong", 0)],
        preedit: "mei'rong'de")
    XCTAssertEqual(phraseNoExact.first?.index, -1)
    // 显式置顶可越级; 未置顶的异读词不越精确
    // (学习/近期/上下文同理, 终局分区统一收口)。
    let pinned = RimeContext.enforceFullCoverageBeforePrefix(
      [item("内容的", "nei rong de", 0),
       item("美容的", "mei rong de", 1)],
      preedit: "mei'rong'de", pinnedTexts: ["内容的"])
    XCTAssertEqual(pinned.first?.text, "内容的")
    let unpinned = RimeContext.enforceFullCoverageBeforePrefix(
      [item("内容的", "nei rong de", 0),
       item("美容的", "mei rong de", 1)],
      preedit: "mei'rong'de")
    XCTAssertEqual(unpinned.first?.text, "美容的")
    // emoji -2 至少在一个中文精确之后。
    let emoji = RimeContext.enforceFullCoverageBeforePrefix(
      [item("😂", "Emoji", -2),
       item("美容", "mei rong", 0),
       item("美容的", "mei rong de", 1)],
      preedit: "mei'rong'de")
    XCTAssertEqual(emoji.map { $0.text },
                   ["美容的", "😂", "美容"])
  }

  func testFinalPartitionSegmentedAndLongNarrow() {
    func item(_ text: String, _ sub: String, _ index: Int)
      -> CandidateSuggestion {
      CandidateSuggestion(
        index: index, label: "", text: text, subtitle: sub)
    }
    // 已分段: 短词优先保序 (桶0), class3/4 仍沉底。
    let segmented = RimeContext.enforceFullCoverageBeforePrefix(
      [item("是啊", "shi a", 0), item("HCl", "", 1),
       item("是", "shi", -4),
       item("是不是", "shi bu shi", 2)],
      preedit: "我shi'bu'shi")
    XCTAssertEqual(segmented.map { $0.text },
                   ["是", "是不是", "是啊", "HCl"])
    // >=5 段窄分区: 微信分组序 (整句>4>3>2>单字)
    // 不动, 未核验垃圾句排已核验+单字后封顶,
    // class3/4 沉尾。
    let long = RimeContext.enforceFullCoverageBeforePrefix(
      [item("打清单给我", "da qing dan gei wo", 0),
       item("大清单给我", "", 1),
       item("打清单给", "da qing dan gei", -4),
       item("打清单", "da qing dan", -4),
       item("打", "da", -4),
       item("读清单给我", "du qing dan gei wo", 2),
       item("2", "", 3)],
      preedit: "da'qing'dan'gei'wo")
    XCTAssertEqual(long.map { $0.text }, [
      "打清单给我", "打清单给", "打清单", "打",
      "大清单给我", "读清单给我", "2",
    ])
    // build-236 真机 la'ji'hou'yuan 垃圾压垃圾后院:
    // 已分段 (窄模式) 普通前缀词不许压全覆盖整句;
    // 无注释整句同理靠覆盖降序。影子短词 -4 例外
    // 保分段选词优先 (上例是/是不是)。
    let segmentedFull = RimeContext
      .enforceFullCoverageBeforePrefix(
        [item("垃圾", "la ji", 0),
         item("垃圾后院", "la ji hou yuan", 1),
         item("垃圾候选", "la ji hou xuan", 2)],
        preedit: "我la'ji'hou'yuan")
    XCTAssertEqual(segmentedFull.first?.text, "垃圾后院")
    let segmentedUnannotated = RimeContext
      .enforceFullCoverageBeforePrefix(
        [item("垃圾", "la ji", 0),
         item("垃圾后院", "", 1)],
        preedit: "我la'ji'hou'yuan")
    XCTAssertEqual(
      segmentedUnannotated.first?.text, "垃圾后院")
    // >=5 段长组字同理: 前缀词沉到全覆盖整句后,
    // 覆盖降序排前缀组。
    let longFull = RimeContext
      .enforceFullCoverageBeforePrefix(
        [item("垃圾", "la ji", 0),
         item("垃圾后院的人", "la ji hou yuan de ren", 1),
         item("垃圾后院", "la ji hou yuan", 2)],
        preedit: "la'ji'hou'yuan'de'ren")
    XCTAssertEqual(longFull.first?.text, "垃圾后院的人")
    XCTAssertEqual(longFull.last?.text, "垃圾")
  }

  func testTailParticleTightening() {
    // 数字段逐段验读音: 内容 的同码异读不进助词组,
    // 美容的精确助词领衔。
    let digit = RimeContext.rankFullPinyinCandidates(
      [candidate("内容的", "nei rong de", index: 0),
       candidate("美容地", "mei rong di", index: 1),
       candidate("美容的", "mei rong de", index: 2)],
      remainingInput: "634766433", preedit: "mei'rong'de",
      exemptWords: { [] })
    XCTAssertEqual(digit.first?.text, "美容的")
    XCTAssertEqual(digit.last?.text, "内容的")
    // 字母段删异读 allowance: 注释 shi'pin'li'de 对
    // shi'pin'jie'd 不再靠尾助词压过精确前缀食品街。
    let letter = RimeContext.rankFullPinyinCandidates(
      [candidate("视频里的", "shi pin li de", index: 0),
       candidate("食品街", "shi pin jie", index: 1)],
      remainingInput: "7447465433", preedit: "shi'pin'jie'd",
      exemptWords: { [] })
    XCTAssertEqual(letter.first?.text, "食品街")
    // 无注释视频里的 (末段 d 声母补全) 仍领衔于
    // 精确前缀, 但不越已核验精确视频解读类 class1
    // 之外的 class0: 这里与 class1 视频解读同类内
    // 尾助词领衔。
    let unannotated = RimeContext
      .enforceFullCoverageBeforePrefix(
        [candidate("食品街", "shi pin jie", index: 0),
         candidate("视频解读", "shi pin jie du", index: 1),
         candidate("视频里的", "", index: 2)],
        preedit: "shi'pin'jie'd")
    XCTAssertEqual(unannotated.first?.text, "视频里的")
    // 少吧精确助词类内领衔于勺把/烧包。
    let shaoBa = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("勺把", "shao ba", index: 0),
       candidate("烧包", "shao bao", index: 1),
       candidate("少吧", "shao ba", index: 2)],
      preedit: "shao'ba")
    XCTAssertEqual(shaoBa.map { $0.text },
                   ["少吧", "勺把", "烧包"])
  }

  // MARK: - 2026-12-25 手写例与终局不变量扩展
  // 假设 (与并行实现对齐): enforceFullCoverageBeforePrefix
  // 保持现名/现签名, 分类器扩展到 mismatch 前缀与 >=5 段;
  // 若改名, 只需改下面调用点, 断言口径不变。是啊允许
  // 摘除或沉底 (不断言必须保留), 内容只断言沉到全覆盖
  // 之后 (合法词不许消失), HCl/'2' 断言摘除或绝对尾。

  func testInvariantMismatchPrefixSinksBelowFullCoverage() {
    // mei'rong'de: 内容 nei'rong 首段不对齐 (九键撞码
    // 前缀长候选), 不是精确前缀, 旧不变量不触发它就
    // 靠引擎序压住全覆盖美容的。扩展后必须沉下去。
    let mei = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("内容", "nei rong", index: 0),
       candidate("美容的", "mei rong de", index: 1),
       candidate("美容", "mei rong", index: 2)],
      preedit: "mei'rong'de")
    XCTAssertEqual(mei.first?.text, "美容的")
    XCTAssertTrue(mei.contains { $0.text == "内容" },
                  "内容是合法词, 只沉不摘")
    XCTAssertLessThan(
      mei.firstIndex { $0.text == "美容的" } ?? .max,
      mei.firstIndex { $0.text == "内容" } ?? .max)
    // shi'bu'shi: 是啊 shi'a 尾段不对齐, 同类 mismatch。
    let shi = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("是啊", "shi a", index: 0),
       candidate("是不是", "shi bu shi", index: 1),
       candidate("是不", "shi bu", index: 2)],
      preedit: "shi'bu'shi")
    XCTAssertEqual(shi.first?.text, "是不是")
    if let aIndex = shi.firstIndex(where: { $0.text == "是啊" }) {
      XCTAssertGreaterThan(aIndex, 0, "是啊摘除或沉底, 不许首位")
    }
  }

  func testInvariantFivePlusSegments() {
    // 5 段 da'qing'dan'gei'wo: 旧不变量只管 2-4 段,
    // 精确前缀打清单压全覆盖打清单给我没人纠正。
    let five = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("打清单", "da qing dan", index: 0),
       candidate("打清单给我", "da qing dan gei wo", index: 1),
       candidate("清单", "qing dan", index: 2)],
      preedit: "da'qing'dan'gei'wo")
    XCTAssertEqual(five.first?.text, "打清单给我")
    // 6 段同理, 且 mismatch 的清单给我 (少首段) 不许
    // 压全覆盖。
    let six = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("清单给我", "qing dan gei wo", index: 0),
       candidate("我打清单", "wo da qing dan", index: 1),
       candidate("我打清单给我", "wo da qing dan gei wo", index: 2)],
      preedit: "wo'da'qing'dan'gei'wo")
    XCTAssertEqual(six.first?.text, "我打清单给我")
  }

  func testInvariantPhraseHeadAndPartialWordIndex() {
    // 常用语补全 (index=-1) 保持首位是既有口径, 但它
    // 后面的精确前缀仍须让全覆盖先行: -1 不许成为
    // 前缀词压全覆盖的掩护。
    let phrase = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("常用语词", "常用语", index: -1),
       candidate("只有", "zhi you", index: 0),
       candidate("只有截图", "", index: 1)],
      preedit: "zhi'you'jie'tu")
    XCTAssertEqual(
      phrase.map { $0.text }, ["常用语词", "只有截图", "只有"])
    // 分段短词 (index=-4) 是精确前缀时同样沉到全覆盖
    // 之后; -4 本身全覆盖时算全覆盖领衔 (既有口径)。
    let partialPrefix = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("只有", "zhi you", index: -4),
       candidate("只有截图", "", index: 0)],
      preedit: "zhi'you'jie'tu")
    XCTAssertEqual(
      partialPrefix.map { $0.text }, ["只有截图", "只有"])
    XCTAssertEqual(partialPrefix.last?.index, -4)
    let partialFull = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("只有", "zhi you", index: 0),
       candidate("只有截图", "", index: -4)],
      preedit: "zhi'you'jie'tu")
    XCTAssertEqual(
      partialFull.map { $0.text }, ["只有截图", "只有"])
    XCTAssertEqual(partialFull.first?.index, -4)
  }

  func testRankHandCasesShiBuShiMeiRongDe() {
    // 数据集手写例同码: 74428744 是不是, 是啊禁首位。
    let shi = RimeContext.rankFullPinyinCandidates(
      [candidate("是啊", "shi a", index: 0),
       candidate("是不是", "shi bu shi", index: 1)],
      remainingInput: "74428744", preedit: "shi'bu'shi",
      exemptWords: { [] })
    XCTAssertEqual(shi.first?.text, "是不是")
    if let aIndex = shi.firstIndex(where: { $0.text == "是啊" }) {
      XCTAssertGreaterThan(aIndex, 0)
    }
    // 634766433 美容的, 内容禁首位但保留 (沉底)。
    let mei = RimeContext.rankFullPinyinCandidates(
      [candidate("内容", "nei rong", index: 0),
       candidate("美容的", "mei rong de", index: 1)],
      remainingInput: "634766433", preedit: "mei'rong'de",
      exemptWords: { [] })
    XCTAssertEqual(mei.map { $0.text }, ["美容的", "内容"])
  }

  func testRankGarbageDestinationsDigitAndLatin() {
    // 746432643496 清单给我: 纯数字 '2' 不许占位,
    // 目的地只能是摘除或绝对尾。
    let qing = RimeContext.rankFullPinyinCandidates(
      [candidate("2", "", index: 0),
       candidate("清单给我", "qing dan gei wo", index: 1),
       candidate("清单", "qing dan", index: 2)],
      remainingInput: "746432643496", preedit: "qing'dan'gei'wo",
      exemptWords: { [] })
    XCTAssertEqual(qing.first?.text, "清单给我")
    if let digitIndex = qing.firstIndex(where: { $0.text == "2" }) {
      XCTAssertEqual(digitIndex, qing.count - 1, "'2' 只能在绝对尾")
    }
    // 9267826634968 完全没有: 拉丁垃圾 HCl 同口径。
    let wan = RimeContext.rankFullPinyinCandidates(
      [candidate("HCl", "", index: 0),
       candidate("完全没有", "wan quan mei you", index: 1),
       candidate("完全", "wan quan", index: 2)],
      remainingInput: "9267826634968", preedit: "wan'quan'mei'you",
      exemptWords: { [] })
    XCTAssertEqual(wan.first?.text, "完全没有")
    if let hclIndex = wan.firstIndex(where: { $0.text == "HCl" }) {
      XCTAssertEqual(hclIndex, wan.count - 1, "HCl 只能在绝对尾")
    }
  }

  func testExpandedPrefixGroupsAndRetryMergeIdempotent() {
    // 展开态 (expanded=true) 5 段: 整句领衔, 精确前缀
    // 按 3 字组 -> 2 字组 -> 单字, mismatch 前缀清单
    // (qing'dan 对 da'qing...) 进未核验尾, HCl/'2'
    // 垃圾不进展开任何位置。
    let segments = ["da", "qing", "dan", "gei", "wo"]
    let laid = RimeContext.weChatCandidateLayout(
      exact: [
        candidate("HCl", "", index: 0),
        candidate("2", "", index: 1),
        candidate("打清单给我", "da qing dan gei wo", index: 2),
        candidate("打", "da", index: 3),
      ],
      prefixWords: [
        candidate("清单", "qing dan", index: -4),
        candidate("打清", "da qing", index: -4),
        candidate("打清单", "da qing dan", index: -4),
      ],
      remainingSegments: segments.count, segments: segments,
      expanded: true)
    let texts = laid.map { $0.text }
    XCTAssertEqual(texts.first, "打清单给我")
    XCTAssertFalse(texts.contains("HCl"))
    XCTAssertFalse(texts.contains("2"))
    func pos(_ text: String) -> Int {
      texts.firstIndex(of: text) ?? .max
    }
    XCTAssertLessThan(pos("打清单"), pos("打清"))
    XCTAssertLessThan(pos("打清"), pos("打"))
    if texts.contains("清单") {
      XCTAssertGreaterThan(pos("清单"), pos("打清"),
                           "mismatch 前缀不许进精确前缀组")
    }
    // 失败重试口径: 展开续抓/影子失败后同表重合并
    // (groupedInsertMerge) 必须幂等——不重复、不重排
    // 已显示项。引擎影子失败清标记重试无纯函数入口,
    // 这里钉合并层, 标记层由实现方自测补充。
    let shown = [laid[0], candidate("打", "da", index: 3)]
    let mergedOnce = RimeContext.groupedInsertMerge(
      old: shown, new: laid)
    let mergedTwice = RimeContext.groupedInsertMerge(
      old: mergedOnce, new: laid)
    XCTAssertEqual(mergedTwice.map { $0.text },
                   mergedOnce.map { $0.text })
    XCTAssertEqual(Set(mergedTwice.map { $0.text }).count,
                   mergedTwice.count, "重试合并不许出重复候选")
    XCTAssertEqual(mergedOnce.first?.text, "打清单给我")
  }

  func testRecencyAndContextLayersDoNotCrossExact() {
    // 近期加权: 刚打过内容, mei'rong'de (3 段) 下内容
    // 注释 2 音节与剩余段不对齐, 不许借近期压全覆盖
    // 美容的 (boostSessionRecency 纯函数入口)。
    let now = Date()
    let boosted = RimeContext.boostSessionRecency(
      [candidate("美容的", "mei rong de", index: 0),
       candidate("内容", "nei rong", index: 1)],
      recent: [RimeContext.SessionRecentCommit(
        text: "内容", commitIndex: 10, at: now)],
      currentCommitIndex: 11, now: now, remainingSegments: 3)
    XCTAssertEqual(boosted.map { $0.text }, ["美容的", "内容"])
    // 上下文重排 (applyContextRerank) 无纯函数入口
    // (实例 + ContextFreqStore + 开关), 管线里它在
    // 终局不变量之前跑; 这里以「上下文已把内容顶到
    // 前面」的表过不变量, 钉最后一道纠正 + 常用语
    // -1 首位保留但不掩护 mismatch。
    let gated = RimeContext.enforceFullCoverageBeforePrefix(
      [candidate("常用语词", "常用语", index: -1),
       candidate("内容", "nei rong", index: 0),
       candidate("美容的", "mei rong de", index: 1)],
      preedit: "mei'rong'de")
    XCTAssertEqual(
      gated.map { $0.text }, ["常用语词", "美容的", "内容"])
  }

  // MARK: - 数据集四份一致性 (quick/full 内嵌 + jsonl)
  // 数据集在 HamsteriOS 包, 本测试包不能反向 import
  // (循环依赖), 按 #filePath 回仓库根读源文件解码;
  // CI checkout 里源文件恒在。镜像结构与
  // CandidateQualityCase 同字段, forbiddenFirst 缺省。

  private struct DatasetCaseMirror: Decodable, Equatable {
    let id: String
    let category: String
    let input: String
    let pinyin: String?
    let inputType: String?
    let expected: String
    let forbidden: [String]
    let forbiddenFirst: [String]?
    enum CodingKeys: String, CodingKey {
      case id, category, input, pinyin, expected
      case forbidden, forbiddenFirst
      case inputType = "input_type"
    }
  }

  private struct DatasetMirror: Decodable {
    let version: Int
    let cases: [DatasetCaseMirror]
  }

  func testCandidateQualityDatasetCountsAndSync() throws {
    // FullPinyinRankingTest.swift 上溯 5 层到仓库根:
    // RimeContext/HamsterKeyboardTests/Tests/
    // HamsterKeyboardKit/Packages。
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    func embedded(_ name: String) throws -> [DatasetCaseMirror] {
      let url = root.appendingPathComponent(
        "Packages/HamsteriOS/Sources/Resources/\(name)")
      return try JSONDecoder().decode(
        DatasetMirror.self, from: Data(contentsOf: url)).cases
    }
    func jsonl(_ name: String) throws -> [DatasetCaseMirror] {
      let url = root.appendingPathComponent(
        "Tools/candidate-quality/\(name)")
      let text = try String(contentsOf: url, encoding: .utf8)
      return try text.split(separator: "\n").map {
        try JSONDecoder().decode(
          DatasetCaseMirror.self, from: Data($0.utf8))
      }
    }
    let quick = try embedded("candidate_quality_dataset.json")
    let full = try embedded("candidate_quality_dataset_full.json")
    let quickJsonl = try jsonl("dataset.jsonl")
    let fullJsonl = try jsonl("dataset-full.jsonl")
    XCTAssertEqual(quick.count, 1000)
    XCTAssertEqual(full.count, 5000)
    XCTAssertEqual(Set(quick.map { $0.id }).count, 1000)
    XCTAssertEqual(Set(full.map { $0.id }).count, 5000)
    XCTAssertEqual(
      quick.filter { $0.category == "ambiguity_forbidden" }.count, 100)
    XCTAssertEqual(
      full.filter { $0.category == "ambiguity_forbidden" }.count, 400)
    // jsonl 与内嵌 id 集一致 (手写例同步不丢)。
    XCTAssertEqual(Set(quickJsonl.map { $0.id }), Set(quick.map { $0.id }))
    XCTAssertEqual(Set(fullJsonl.map { $0.id }), Set(full.map { $0.id }))
    // quick 是 full 的逐例相等子集。
    let fullByID = Dictionary(
      full.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    for testCase in quick {
      XCTAssertEqual(fullByID[testCase.id], testCase,
                     "quick 例在 full 里缺失或不一致: \(testCase.id)")
    }
    // 手写例: 码/期望/forbidden/forbiddenFirst 钉死,
    // quick 与 full 两份都查 (只有截图/拼音兰已存在)。
    let hand: [(id: String, input: String, expected: String,
                forbidden: [String], forbiddenFirst: [String])] = [
      ("ambiguity_forbidden-hand-zhiyoujietu", "94496854388",
       "只有截图", ["只有"], []),
      ("ambiguity_forbidden-hand-shibushi", "74428744",
       "是不是", [], ["是啊"]),
      ("ambiguity_forbidden-hand-meirongde", "634766433",
       "美容的", [], ["内容"]),
      ("ambiguity_forbidden-hand-qingdangeiwo", "746432643496",
       "清单给我", [], ["2"]),
      ("ambiguity_forbidden-hand-daqingdangeiwo", "32746432643496",
       "打清单给我", [], []),
      ("ambiguity_forbidden-hand-wanquanmeiyou", "9267826634968",
       "完全没有", [], ["HCl"]),
      ("ambiguity_forbidden-hand-pinyinlan", "746946526",
       "拼音兰", ["拼音"], []),
      ("ambiguity_forbidden-hand-dachangju", "322426458",
       "打长句", ["大长裤"], []),
    ]
    for dataset in [quick, full] {
      let byID = Dictionary(
        dataset.map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first })
      for expected in hand {
        let found = try XCTUnwrap(
          byID[expected.id], "手写例缺失: \(expected.id)")
        XCTAssertEqual(found.input, expected.input)
        XCTAssertEqual(found.expected, expected.expected)
        XCTAssertEqual(found.forbidden, expected.forbidden)
        XCTAssertEqual(found.forbiddenFirst ?? [],
                       expected.forbiddenFirst)
      }
    }
    // forbiddenFirst 只出现在四例禁首手写例上, 不许
    // 生成例误带 (口径漂移报警)。
    XCTAssertEqual(
      Set(full.filter { !($0.forbiddenFirst ?? []).isEmpty }
        .map { $0.id }),
      Set(hand.filter { !$0.forbiddenFirst.isEmpty }.map { $0.id }))
  }
}
