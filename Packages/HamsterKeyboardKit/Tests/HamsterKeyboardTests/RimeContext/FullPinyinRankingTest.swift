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
    // 内容的同码异读全长排精确后、异读前缀内容前
    // (build-246: 不被简拼池沉底, 也不越精确)。
    XCTAssertEqual(meiRongDe.map { $0.text },
                   ["美容的", "内容的", "内容"])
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

  // MARK: - 长组字分组不变量 (2026-12-25 真机
  // wo'gan'jue'da'yi'hai'shi'bu'liu'chang 展开表
  // 整句→单字我/喔/握/窝→整句→生僻单字)。
  // 微信参照: 好整句 1-3 (上限不填组) → 5字<=2 →
  // 4字<=4 → 3字<=12 → 2字<=12 → 单字 (生僻沉底);
  // 主条同优先级。数字段/无空格数字串两种真机形态。

  private func longGroupingExact(
    annotatedSentences: Bool
  ) -> [CandidateSuggestion] {
    let sentence = "wo gan jue da yi hai shi bu liu chang"
    return [
      highlightedCandidate(
        "我感觉打字还是不流畅",
        annotatedSentences ? sentence : "", index: 0),
      candidate("我", "wo", index: 1),
      candidate("喔", "wo", index: 2),
      candidate("握", "wo", index: 3),
      candidate("窝", "wo", index: 4),
      candidate("龘", "da", index: 5),
      candidate(
        "我感觉打字还是不太流畅",
        annotatedSentences
          ? "wo gan jue da yi hai shi bu tai liu chang" : "",
        index: 6),
      candidate(
        "我感觉打字还是不顺畅",
        annotatedSentences
          ? "wo gan jue da yi hai shi bu shun chang" : "",
        index: 7),
      candidate(
        "我感觉打字还是不流畅啊",
        annotatedSentences ? sentence + " a" : "", index: 8),
      candidate("我感觉打字", "wo gan jue da yi", index: 9),
      // 异读 5 字不许为凑 5 字组进组 (上限不是配额)。
      candidate("我感觉打字是", "wo gan jue da shi", index: 10),
      candidate("我感觉打", "wo gan jue da", index: 11),
      candidate("我感觉", "wo gan jue", index: 12),
      // 异读 2 字未核验, 有已核验词组时直接摘除。
      candidate("我觉", "wo jue", index: 13),
      candidate("我感", "wo gan", index: 14),
    ]
  }

  private func assertLongGrouping(
    _ laid: [CandidateSuggestion], _ label: String
  ) {
    let texts = laid.map { $0.text }
    func pos(_ text: String) -> Int {
      texts.firstIndex(of: text) ?? .max
    }
    // 整句组 1-3 句打头, 第 4 句摘除不沉单字后。
    XCTAssertEqual(
      Array(texts.prefix(3)),
      ["我感觉打字还是不流畅", "我感觉打字还是不太流畅",
       "我感觉打字还是不顺畅"], label)
    XCTAssertFalse(texts.contains("我感觉打字还是不流畅啊"), label)
    // 5/4/3/2 字组降序, 单字最后, 生僻单字最末。
    XCTAssertLessThan(pos("我感觉打字"), pos("我感觉打"), label)
    XCTAssertLessThan(pos("我感觉打"), pos("我感觉"), label)
    XCTAssertLessThan(pos("我感觉"), pos("我感"), label)
    XCTAssertLessThan(pos("我感"), pos("我"), label)
    XCTAssertLessThan(pos("窝"), pos("龘"), label)
    XCTAssertEqual(texts.last, "龘", label)
    // 不填组: 异读 5/2 字不进任何组。
    XCTAssertFalse(texts.contains("我感觉打字是"), label)
    XCTAssertFalse(texts.contains("我觉"), label)
    // 单字不与词组交错: 首个单字之后全是单字。
    if let firstSingle = texts.firstIndex(where: {
      $0.count == 1
    }) {
      XCTAssertTrue(
        texts[firstSingle...].allSatisfy { $0.count == 1 },
        label)
    } else {
      XCTFail("单字组缺失 \(label)")
    }
  }

  func testLongCompositionGroupingDigitPreeditForms() {
    let shadow = [
      candidate("我感觉", "wo gan jue", index: -4),
      candidate("我感", "wo gan", index: -4),
      candidate("我", "wo", index: -4),
    ]
    // 形态一: 空格数字段 (96 426 583 ...)。
    let digitSegments = [
      "96", "426", "583", "32", "94",
      "424", "744", "28", "548", "24264",
    ]
    for expanded in [true, false] {
      assertLongGrouping(
        RimeContext.weChatCandidateLayout(
          exact: longGroupingExact(annotatedSentences: true),
          prefixWords: shadow,
          remainingSegments: digitSegments.count,
          segments: digitSegments, expanded: expanded),
        "digit-segments expanded=\(expanded)")
    }
    // 形态二: 无空格数字串 + 整句无注释 (转不出字母
    // 段), 调用方有效段数 10 不许被压回 1。
    let unspaced = ["9642658332944247442854824264"]
    for expanded in [true, false] {
      assertLongGrouping(
        RimeContext.weChatCandidateLayout(
          exact: longGroupingExact(annotatedSentences: false),
          prefixWords: shadow,
          remainingSegments: 10,
          segments: unspaced, expanded: expanded),
        "unspaced expanded=\(expanded)")
    }
    // 有效段数推导: 无空格 + 高亮整句有/无注释都判
    // 10 段长组字; 短输入不误判。
    XCTAssertEqual(
      RimeContext.effectiveSegmentCount(
        preedit: "9642658332944247442854824264",
        candidates: longGroupingExact(annotatedSentences: true)),
      10)
    XCTAssertEqual(
      RimeContext.effectiveSegmentCount(
        preedit: "9642658332944247442854824264",
        candidates: longGroupingExact(annotatedSentences: false)),
      10)
    XCTAssertEqual(
      RimeContext.effectiveSegmentCount(
        preedit: "96 32 94",
        candidates: [highlightedCandidate(
          "我打字", "wo da zi", index: 0)]),
      3)
    // 影子切分段: 无空格数字串用注释码对齐前缀。
    XCTAssertEqual(
      RimeContext.shadowSegments(
        preedit: "9642658332944247442854824264",
        candidates: longGroupingExact(annotatedSentences: true)),
      ["wo", "gan", "jue", "da", "yi",
       "hai", "shi", "bu", "liu", "chang"])
  }

  func testLongGroupingCapsAreMaximumsNotQuotas() {
    // 6 个精确 5 字/6 个精确 4 字只收上限 2/4 个;
    // 没有好 3 字时不拿异读 3 字填组, 2 字直接跟上。
    let segments = [
      "wo", "gan", "jue", "da", "yi",
      "hai", "shi", "bu", "liu", "chang",
    ]
    var exact = [highlightedCandidate(
      "我感觉打字还是不流畅",
      "wo gan jue da yi hai shi bu liu chang", index: 0)]
    let fiveTexts = ["我感觉打字", "我感觉打子", "我感觉打自",
                     "我感觉打紫", "我感觉打资", "我感觉打姿"]
    for (offset, text) in fiveTexts.enumerated() {
      exact.append(candidate(
        text, "wo gan jue da yi", index: 10 + offset))
    }
    let fourTexts = ["我感觉打", "我感觉大", "我感觉达",
                     "我感觉答", "我感觉搭", "我感觉瘩"]
    for (offset, text) in fourTexts.enumerated() {
      exact.append(candidate(
        text, "wo gan jue da", index: 20 + offset))
    }
    exact.append(candidate("我觉打", "wo jue da", index: 30))
    exact.append(candidate("我感", "wo gan", index: 31))
    exact.append(candidate("我", "wo", index: 32))
    let laid = RimeContext.weChatCandidateLayout(
      exact: exact, prefixWords: [],
      remainingSegments: segments.count,
      segments: segments, expanded: true)
    let texts = laid.map { $0.text }
    XCTAssertEqual(texts.filter { $0.count == 5 }.count, 2)
    XCTAssertEqual(texts.filter { $0.count == 4 }.count, 4)
    XCTAssertFalse(texts.contains("我觉打"),
                   "异读 3 字不许填 3 字组")
    XCTAssertLessThan(
      texts.firstIndex(of: "我感") ?? .max,
      texts.firstIndex(of: "我") ?? .max)
  }

  func testSidebarTapTargetAfterPartialCommit() {
    // que'shi'tai'nan'ban'le 部分选确实后剩余
    // tai'nan'ban'le (码 82462622653): 边栏逐段点选
    // 只重切分目标段, 坐标是剩余输入内相对位,
    // 已提交前缀偏移不进 startPos。
    func target(
      _ symbol: String, _ remaining: String,
      _ segments: [String]
    ) -> [Int]? {
      RimeContext.sidebarTapTarget(
        symbol: symbol, remainingKeys: remaining,
        segments: segments).map { [$0.startPos, $0.count] }
    }
    // 字母形态段表 (preedit 显示读音): 首段 tai。
    XCTAssertEqual(
      target("tai", "82462622653",
             ["tai", "nan", "ban", "le"]), [0, 3])
    // 数字形态段表同坐标; 过期列表点 man (第二段
    // 626 的音节) 不许子串误命中锁第二段, 拒绝。
    XCTAssertEqual(
      target("tai", "82462622653",
             ["824", "626", "226", "53"]), [0, 3])
    XCTAssertNil(
      target("man", "82462622653",
             ["824", "626", "226", "53"]))
    // 锁 tai 后剩余 tai62622653, 边栏 626 组
    // man/mao/nan/nao 点 man 锁第二段。
    XCTAssertEqual(
      target("man", "tai62622653",
             ["tai", "626", "226", "53"]), [3, 3])
    XCTAssertEqual(
      target("nan", "tai62622653",
             ["tai", "626", "226", "53"]), [3, 3])
    // 逐段推进: 锁 man 后点 cao (226 组), 再点 ke
    // (53 组), 每段坐标只落在目标段。
    XCTAssertEqual(
      target("cao", "taiman22653",
             ["tai", "man", "226", "53"]), [6, 3])
    XCTAssertEqual(
      target("ke", "taimancao53",
             ["tai", "man", "cao", "53"]), [9, 2])
    // 缩写补全 c'd 点 ce 只换首段 1 键; 锁 ta 只换
    // 824 前 2 键, 尾巴 4 重切分。
    XCTAssertEqual(target("ce", "23", ["c", "d"]), [0, 1])
    XCTAssertEqual(
      target("ta", "824626", ["824", "626"]), [0, 2])
    // 无空格合并段点 tai 只锁前 3 键。
    XCTAssertEqual(
      target("tai", "82462622653", ["82462622653"]),
      [0, 3])
    // 段表与剩余码对不上 (快照过期) 拒绝不动引擎。
    XCTAssertNil(
      target("tai", "62622653", ["824", "626"]))
    XCTAssertNil(target("tai", "", ["tai"]))
    XCTAssertNil(target("", "824", ["824"]))
  }

  func testSidebarLockYinThenBiXingDong() {
    // build-245 真机: yin'bi'xing'dong 隐蔽行动,
    // 边栏锁 yin 后剩余 yin2494643664 段表全字母,
    // 旧目标段取首段 yin, 点 bi/ai/ci 全被对齐校验
    // 拒绝无响应。目标须跳过已锁定段逐段推进。
    func target(
      _ symbol: String, _ remaining: String,
      _ segments: [String]
    ) -> [Int]? {
      RimeContext.sidebarTapTarget(
        symbol: symbol, remainingKeys: remaining,
        segments: segments).map { [$0.startPos, $0.count] }
    }
    let segs = ["yin", "bi", "xing", "dong"]
    XCTAssertEqual(
      target("yin", "9462494643664", segs), [0, 3])
    // 锁 yin 后点 bi (同段备选 ai/ci 同码 24 同样可锁)。
    XCTAssertEqual(
      target("bi", "yin2494643664", segs), [3, 2])
    XCTAssertEqual(
      target("ai", "yin2494643664", segs), [3, 2])
    XCTAssertEqual(
      target("ci", "yin2494643664", segs), [3, 2])
    // 高亮翻成 ci 段时点 bi 同码不拒。
    XCTAssertEqual(
      target("bi", "yin2494643664",
             ["yin", "ci", "xing", "dong"]), [3, 2])
    // 逐段推进 xing/dong 每段坐标只落目标段。
    XCTAssertEqual(
      target("xing", "yinbi94643664", segs), [5, 4])
    XCTAssertEqual(
      target("dong", "yinbixing3664", segs), [9, 4])
    // 过期列表点 dong 在 bi 段位置不许误锁。
    XCTAssertNil(target("dong", "yin2494643664", segs))
    // 当前段 bi 置顶: ai/bi/ci/a 整理后 bi 第一,
    // 去重无 ai/ai 重复行。
    let rail = RimeContext.sidebarPinyinList(
      ["ai", "bi", "ci", "a", "ai", "bi"],
      currentReading: "bi")
    XCTAssertEqual(rail.first, "bi")
    XCTAssertEqual(rail.count, Set(rail).count)
  }

  func testSidebarPartialCommitRailSequence() {
    // 真机精确序列: que'shi'tai'nan'ban'le 点确实
    // 部分提交 -> 边栏 tai; 点 tai -> 旧实现按选词前
    // 快照整串重放, 确实被吞边栏回 que; 再点确实 ->
    // tai 已被重放锁成字母, 边栏跳 626 的 man 组。
    // 对账后: 已提交前缀码永不进剩余/重放串, 边栏
    // 永远对准第一个剩余段, 重复部分提交不漂移。
    let full = "78374482462622653"
    // 选确实前快照 (offset=0 整串), 选后 preedit
    // 推出现算 offset=6 (que783+shi744), 对账切掉
    // 已提交码, 剩余只剩 tai'nan'ban'le 的码。
    let afterQueshi = RimeContext.reconciledSidebarRemainder(
      fullKeys: full,
      snapshot: (offset: 0, remainingKeys: full),
      currentOffset: 6, hasPreedit: true)
    XCTAssertEqual(afterQueshi.offset, 6)
    XCTAssertEqual(afterQueshi.remainingKeys, "82462622653")
    // 点 tai: 目标段坐标剩余内 (0,3), 绝对 span=6,
    // 重放串 tai62622653 不含 que/shi 码, 不回 que。
    let taiTarget = RimeContext.sidebarTapTarget(
      symbol: "tai",
      remainingKeys: afterQueshi.remainingKeys,
      segments: ["tai", "nan", "ban", "le"])
    XCTAssertEqual(taiTarget?.startPos, 0)
    XCTAssertEqual(taiTarget?.count, 3)
    XCTAssertEqual(
      afterQueshi.offset + (taiTarget?.startPos ?? -1), 6)
    var replay = afterQueshi.remainingKeys
    replay.replaceSubrange(
      replay.startIndex..<replay.index(
        replay.startIndex, offsetBy: 3), with: "tai")
    XCTAssertEqual(replay, "tai62622653")
    XCTAssertFalse(replay.hasPrefix("783744"))
    // 锁 tai 后边栏对准 626 组: 快照还是旧剩余
    // 82462622653 (后缀对不上新 input), 对账现算
    // offset=6 剩余 tai62622653, 点 man 锁第二段。
    let afterTai = RimeContext.reconciledSidebarRemainder(
      fullKeys: "783744tai62622653",
      snapshot: (offset: 6, remainingKeys: "82462622653"),
      currentOffset: 6, hasPreedit: true)
    XCTAssertEqual(afterTai.remainingKeys, "tai62622653")
    let manTarget = RimeContext.sidebarTapTarget(
      symbol: "man", remainingKeys: afterTai.remainingKeys,
      segments: ["tai", "626", "226", "53"])
    XCTAssertEqual(manTarget?.startPos, 3)
    XCTAssertEqual(manTarget?.count, 3)
    // 重复部分提交: 再选太 (tai 段提交), preedit
    // 确实太+626..., 现算 offset=9, 旧快照 offset=6
    // 不采信, 剩余 62622653 边栏对准 man/nan 组
    // 首段, 点 nan 坐标 (0,3) 不漂移。
    let afterTaiCommit =
      RimeContext.reconciledSidebarRemainder(
        fullKeys: "783744tai62622653",
        snapshot: (offset: 6, remainingKeys: "tai62622653"),
        currentOffset: 9, hasPreedit: true)
    XCTAssertEqual(afterTaiCommit.offset, 9)
    XCTAssertEqual(afterTaiCommit.remainingKeys, "62622653")
    let nanTarget = RimeContext.sidebarTapTarget(
      symbol: "nan",
      remainingKeys: afterTaiCommit.remainingKeys,
      segments: ["626", "226", "53"])
    XCTAssertEqual(nanTarget?.startPos, 0)
    XCTAssertEqual(nanTarget?.count, 3)
    // preedit 失效 (空) 时快照兜底语义不变 (#43)。
    let fallback = RimeContext.reconciledSidebarRemainder(
      fullKeys: full,
      snapshot: (offset: 6, remainingKeys: "82462622653"),
      currentOffset: full.count, hasPreedit: false)
    XCTAssertEqual(fallback.offset, 6)
    XCTAssertEqual(fallback.remainingKeys, "82462622653")
  }

  func testGroupedInsertMergeRescuesSentenceAfterSingles() {
    // 已显示倒置表 (整句→单字→整句→生僻单字) 异步
    // 合并时修复组序; 修复后重合并幂等不跳动。
    let old = [
      candidate("我感觉打字还是不流畅", "", index: 0),
      candidate("我", "wo", index: 1),
      candidate("喔", "wo", index: 2),
      candidate("我感觉打字还是不顺畅", "", index: 3),
      candidate("龘", "da", index: 4),
    ]
    let new = [
      candidate("我感觉打字还是不流畅", "", index: 0),
      candidate("我感觉打字还是不顺畅", "", index: 3),
      candidate("我感觉", "wo gan jue", index: -4),
      candidate("我感", "wo gan", index: -4),
      candidate("我", "wo", index: 1),
      candidate("喔", "wo", index: 2),
      candidate("龘", "da", index: 4),
    ]
    let merged = RimeContext.groupedInsertMerge(
      old: old, new: new)
    XCTAssertEqual(
      merged.map { $0.text },
      ["我感觉打字还是不流畅", "我感觉打字还是不顺畅",
       "我感觉", "我感", "我", "喔", "龘"])
    let mergedTwice = RimeContext.groupedInsertMerge(
      old: merged, new: new)
    XCTAssertEqual(
      mergedTwice.map { $0.text }, merged.map { $0.text })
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


  // MARK: - build-239 数字段真机形态 (根因回归)
  // 真机 preedit 是数字码段 (96 32 94), 旧分区/门
  // 只认字母段整表 no-op, 评测喂字母段全过。全部
  // 锚点必须数字段 + 字母段双形态同结论, 评测入口
  // 喂真机形态 (数字段 preedit / 无 preedit 时按
  // pinyin 码长切数字段) 同样领衔。高亮 = 引擎首选
  // (数字段转换源与顶部拼音同源), 禁首词排表首
  // 模拟 overlay/学习把前缀/异读词顶到显示首位。

  private func highlightedCandidate(
    _ text: String, _ subtitle: String, index: Int
  ) -> CandidateSuggestion {
    CandidateSuggestion(
      index: index, label: "", text: text,
      isAutocomplete: true, subtitle: subtitle)
  }

  func testDigitPreeditAnchorsAllForms() {
    struct Anchor {
      let letter: String
      let digit: String
      let input: String
      let pinyin: String
      let expected: String
      let candidates: [CandidateSuggestion]
    }
    func anchor(
      _ letter: String, _ digit: String, _ input: String,
      _ pinyin: String, _ expected: String,
      _ rows: [(String, String)]
    ) -> Anchor {
      Anchor(
        letter: letter, digit: digit, input: input,
        pinyin: pinyin, expected: expected,
        candidates: rows.enumerated().map { offset, row in
          row.0 == expected
            ? highlightedCandidate(row.0, row.1, index: offset)
            : candidate(row.0, row.1, index: offset)
        })
    }
    let anchors: [Anchor] = [
      anchor("wo'da'zi", "96 32 94", "963294", "wo da zi",
             "我打字",
             [("我打", "wo da"), ("我打字", "wo da zi")]),
      anchor("la'ji'hou'yuan", "52 54 468 9826",
             "52544689826", "la ji hou yuan", "垃圾后院",
             [("垃圾", "la ji"),
              ("垃圾后院", "la ji hou yuan")]),
      anchor("mei'ci'geng'xin", "634 24 4364 946",
             "634244364946", "mei ci geng xin", "每次更新",
             [("每次", "mei ci"),
              ("每次更新", "mei ci geng xin"),
              ("没逼格", "mei bi ge")]),
      anchor("shi'bu'shi", "744 28 744", "74428744",
             "shi bu shi", "是不是",
             [("是啊", "shi a"), ("是", "shi"),
              ("是不是", "shi bu shi")]),
      anchor("mei'rong'de", "634 7664 33", "634766433",
             "mei rong de", "美容的",
             [("内容", "nei rong"),
              ("内容的", "nei rong de"),
              ("美容的", "mei rong de")]),
      anchor("zhi'you'jie'tu", "944 968 543 88",
             "94496854388", "zhi you jie tu", "只有截图",
             [("只有", "zhi you"), ("只有截图", "")]),
      anchor("pin'yin'lan", "746 946 526", "746946526",
             "pin yin lan", "拼音兰",
             [("拼音", "pin yin"), ("拼音兰", "")]),
      anchor("qing'dan'gei'wo", "7464 326 434 96",
             "746432643496", "qing dan gei wo", "清单给我",
             [("2", ""), ("清单", "qing dan"),
              ("清单给我", "qing dan gei wo")]),
      anchor("wan'quan'mei'you", "926 7826 634 968",
             "9267826634968", "wan quan mei you", "完全没有",
             [("HCl", ""), ("完全", "wan quan"),
              ("完全没有", "wan quan mei you")]),
      anchor("kan'bu'dao", "526 28 326", "52628326",
             "kan bu dao", "看不到",
             [("凵", "kan"), ("看不到", "kan bu dao")]),
      anchor("c'd", "2 3", "23", "c d", "吃的",
             [("别的", "bie de"), ("吃饭", "chi fan"),
              ("吃的", "chi de")]),
      anchor("mei'you'biao'qian", "634 968 2426 7426",
             "63496824267426", "mei you biao qian",
             "没有标签",
             [("没有", "mei you"),
              ("没有啊好巧", "mei you a hao qiao"),
              ("没有标签", "mei you biao qian")]),
      anchor("shi'pin'jie'd", "744 746 543 3",
             "7447465433", "shi pin jie d", "视频里的",
             [("食品街", "shi pin jie"), ("视频里的", "")]),
      anchor("shao'ba", "7426 22", "742622", "shao ba",
             "少吧",
             [("勺把", "shao ba"), ("少吧", "shao ba")]),
    ]
    for item in anchors {
      for preedit in [item.letter, item.digit] {
        XCTAssertEqual(
          RimeContext.enforceFullCoverageBeforePrefix(
            item.candidates, preedit: preedit).first?.text,
          item.expected,
          "终局分区 \(preedit) 应 \(item.expected) 首位")
        XCTAssertEqual(
          RimeContext.rankFullPinyinCandidates(
            item.candidates, remainingInput: item.input,
            preedit: preedit, exemptWords: { [] })
            .first?.text,
          item.expected,
          "全拼分区 \(preedit) 应 \(item.expected) 首位")
      }
      // 评测真机形态: 实测数字段 preedit 与无 preedit
      // 模拟切分两路都领衔, 不再喂字母段。
      for preedit in [item.digit, nil] as [String?] {
        XCTAssertEqual(
          RimeContext.displayOrderedCandidatesForEvaluation(
            item.candidates, inputDigits: item.input,
            pinyin: item.pinyin, preedit: preedit)
            .candidates.first?.text,
          item.expected,
          "评测真机形态 \(item.digit) 应 \(item.expected) 首位")
      }
    }
    // 无空格数字串 preedit (963294) 同样切分分区。
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        [candidate("我打", "wo da", index: 0),
         highlightedCandidate("我打字", "wo da zi", index: 1)],
        preedit: "963294").first?.text,
      "我打字")
  }

  func testDisplaySegmentsConversionAndFallbackClass() {
    // 数字段经高亮注释转字母段 (与顶部拼音同源)。
    XCTAssertEqual(
      RimeContext.displaySegments(
        preedit: "96 32 94",
        candidates: [
          candidate("我打", "wo da", index: 0),
          highlightedCandidate("我打字", "wo da zi", index: 1),
        ]).segments,
      ["wo", "da", "zi"])
    // 无高亮时首个精确候选注释转换。
    XCTAssertEqual(
      RimeContext.displaySegments(
        preedit: "634 7664 33",
        candidates: [
          candidate("内容", "nei rong", index: 0),
          candidate("美容的", "mei rong de", index: 1),
        ]).segments,
      ["mei", "rong", "de"])
    // 简拼数字段经高亮注释截段转换 (2->c, 3->d)。
    XCTAssertEqual(
      RimeContext.displaySegments(
        preedit: "2 3",
        candidates: [
          candidate("别的", "bie de", index: 0),
          highlightedCandidate("吃的", "chi de", index: 1),
        ]).segments,
      ["c", "d"])
    // 转不出 (无精确注释) 原样数字段 + 码类比较兜底:
    // 码全等 class0 / 边界前缀 class2 / 不对齐 class3。
    let digitSegments = ["96", "32", "94"]
    XCTAssertEqual(
      RimeContext.candidateClass(
        candidate("我打字", "wo da zi", index: 0),
        segments: digitSegments), 0)
    XCTAssertEqual(
      RimeContext.candidateClass(
        candidate("我打", "wo da", index: 0),
        segments: digitSegments), 2)
    XCTAssertEqual(
      RimeContext.candidateClass(
        candidate("是啊", "shi a", index: 0),
        segments: ["744", "28", "744"]), 3)
    XCTAssertEqual(
      RimeContext.candidateClass(
        candidate("吃的", "chi de", index: 0),
        segments: ["2", "3"]), 1)
  }

  func testOverlayBoostWithinClassAndPinnedCodeMatching() {
    // overlay 提升永不越全覆盖: 我打提升也不压我打字
    // (数字段形态同判)。
    let boosted = RimeContext.boostedWithinClass(
      [candidate("我打", "wo da", index: 0),
       highlightedCandidate("我打字", "wo da zi", index: 1)],
      boostedTexts: ["我打"], segments: ["96", "32", "94"])
    XCTAssertEqual(boosted.map { $0.text }, ["我打字", "我打"])
    // 同类桶同覆盖内提升排前 (类内加权保留)。
    let sameClass = RimeContext.boostedWithinClass(
      [candidate("勺把", "shao ba", index: 0),
       candidate("少吧", "shao ba", index: 1)],
      boostedTexts: ["少吧"], segments: ["shao", "ba"])
    XCTAssertEqual(sameClass.first?.text, "少吧")
    // 置顶/提升统一码匹配: 输入长过存码不命中,
    // 存码长于输入 (打前缀) 与相等命中。
    XCTAssertFalse(RimeContext.pinnedCodeMatches(
      storedCode: "9632", matchCodes: ["963294"]))
    XCTAssertTrue(RimeContext.pinnedCodeMatches(
      storedCode: "963294", matchCodes: ["9632"]))
    XCTAssertTrue(RimeContext.pinnedCodeMatches(
      storedCode: "963294", matchCodes: ["963294"]))
  }

  func testGatesEatDigitSegments() {
    // 准入/生僻门吃数字段: 凵不借类桶错位压看不到。
    let kan = [candidate("凵", "kan", index: 0),
               candidate("看不到", "kan bu dao", index: 1)]
    let digitSegments = ["526", "28", "326"]
    XCTAssertEqual(
      RimeContext.applyAdmissionGate(
        kan, exemptWords: [],
        level: { $0 == "凵" ? 0 : 1 },
        segments: digitSegments).first?.text,
      "看不到")
    XCTAssertEqual(
      RimeContext.demoteRareCandidates(
        kan, exemptWords: [],
        level: { $0 == "凵" ? 0 : 1 },
        segments: digitSegments).first?.text,
      "看不到")
    // 分级门吃数字段: C 级同码异读内容的沉到 A 级
    // 精确美容的之后, 不冒充精确。
    let gated = RimeContext.applyDictTierGate(
      [candidate("内容的", "nei rong de", index: 0),
       highlightedCandidate("美容的", "mei rong de", index: 1)],
      remainingInput: "634766433", expanded: false,
      exemptWords: [],
      tierOf: { $0 == "内容的" ? .c : .a },
      segments: ["634", "7664", "33"])
    XCTAssertEqual(gated.first?.text, "美容的")
  }

  func testSidebarPinyinListFilterAndTop() {
    // 有整音节时 w/x/y/z 单字母残项滤掉, 转换后首段
    // wo 置顶。
    let wo = RimeContext.sidebarPinyinList(
      ["w", "x", "y", "z", "yo", "wa", "wo"],
      currentReading: "wo")
    XCTAssertEqual(wo.first, "wo")
    XCTAssertFalse(wo.contains {
      ["w", "x", "y", "z"].contains($0)
    })
    // a/e/o 合法单音节保留。
    let vowels = RimeContext.sidebarPinyinList(
      ["a", "e", "o", "ai", "ei"], currentReading: "ai")
    XCTAssertTrue(vowels.contains("a"))
    XCTAssertTrue(vowels.contains("e"))
    XCTAssertTrue(vowels.contains("o"))
    // c 缩写补全 ce 首屏可选 (前三内), 单字母不进。
    let abbrev = RimeContext.sidebarPinyinList(
      ["c", "chang", "chi", "ce", "ca"],
      currentReading: "c")
    XCTAssertTrue(abbrev.prefix(3).contains("ce"))
    XCTAssertFalse(abbrev.contains("c"))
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


  // build-245 真机+评测: 🅿️🅱️ 无关 emoji 占 2-3 位,
  // 展开单字母/数字整排在单字前; len1 精确单字被
  // 2 字词压 (da 代表压大); 同码异读全长被简拼池
  // 沉到 44 位 (身子/协议)。相关 emoji 第一行非首位
  // 不回归 (笑哭😂)。
  func testAdmissionTailEmojiSingleAndSameCode() {
    func item(_ text: String, _ sub: String, _ index: Int)
      -> CandidateSuggestion {
      CandidateSuggestion(
        index: index, label: "", text: text, subtitle: sub)
    }
    let woShi = RimeContext.enforceFullCoverageBeforePrefix(
      [item("我试一下", "wo shi yi xia", 0),
       item("🅿️", "", 1), item("🅱️", "", 2),
       item("我十一", "wo shi yi", 3),
       item("我是", "wo shi", 4)],
      preedit: "wo'shi'yi'xia")
    XCTAssertEqual(woShi.map { $0.text },
                   ["我试一下", "我十一", "我是", "🅿️", "🅱️"])
    let expanded = RimeContext.enforceFullCoverageBeforePrefix(
      [item("我试一下发长裤怎么样",
            "wo shi yi xia fa chang ku zen me yang", 0),
       item("P", "", 1), item("6", "", 2), item("8", "", 3),
       item("S", "", 4), item("我", "wo", 5),
       item("窝", "wo", 6), item("e", "", 7)],
      preedit: "wo'shi'yi'xia'fa'chang'ku'zen'me'yang")
    XCTAssertEqual(
      Array(expanded.prefix(3)).map { $0.text },
      ["我试一下发长裤怎么样", "我", "窝"])
    XCTAssertEqual(
      Array(expanded.suffix(5)).map { $0.text },
      ["P", "6", "8", "S", "e"])
    let da = RimeContext.enforceFullCoverageBeforePrefix(
      [item("代表", "dai biao", 0), item("答案", "da an", 1),
       item("大", "da", 2), item("打", "da", 3)],
      preedit: "da")
    XCTAssertEqual(Array(da.prefix(2)).map { $0.text },
                   ["大", "打"])
    let shenZi = RimeContext.enforceFullCoverageBeforePrefix(
      [item("甚至", "shen zhi", 0), item("深圳", "shen zhen", 1),
       item("慎重", "shen zhong", 2),
       item("身子", "shen zi", 3)],
      preedit: "shen'zh")
    XCTAssertEqual(shenZi.first?.text, "身子")
    let xieYi = RimeContext.enforceFullCoverageBeforePrefix(
      [item("这种", "zhe zhong", 0), item("这只", "zhe zhi", 1),
       item("协议", "xie yi", 2)],
      preedit: "zhe'zh")
    XCTAssertEqual(xieYi.first?.text, "协议")
    // 没逼格码不等不借同码上位, 每次更新仍领衔。
    let meiCi = RimeContext.enforceFullCoverageBeforePrefix(
      [item("没逼格", "mei bi ge", 0),
       item("每次", "mei ci", 1),
       item("每次更新", "mei ci geng xin", 2)],
      preedit: "mei'ci'geng'xin")
    XCTAssertEqual(meiCi.map { $0.text },
                   ["每次更新", "每次", "没逼格"])
    // 相关 emoji 第一行非首位保留。
    let xiaoKu = RimeContext.enforceFullCoverageBeforePrefix(
      [item("笑哭", "xiao ku", 0), item("小哭", "xiao ku", 1),
       item("😂", "", 2)],
      preedit: "xiao'ku")
    XCTAssertEqual(xiaoKu.map { $0.text },
                   ["笑哭", "😂", "小哭"])
    // 视频里的尾助词领衔不被同码食品里的抢。
    let shiPin = RimeContext.enforceFullCoverageBeforePrefix(
      [item("食品里的", "shi pin li de", 0),
       item("视频里的", "", 1)],
      preedit: "shi'pin'jie'd")
    XCTAssertEqual(shiPin.first?.text, "视频里的")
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
      ("ambiguity_forbidden-hand-meicigengxin", "634244364946",
       "每次更新", [], ["每次"]),
      ("ambiguity_forbidden-hand-kanbudao", "52628326",
       "看不到", [], ["凵"]),
      ("ambiguity_forbidden-hand-cd", "23",
       "吃的", [], ["别的"]),
      ("ambiguity_forbidden-hand-meiyoubiaoqian", "63496824267426",
       "没有标签", [], ["没有"]),
      ("ambiguity_forbidden-hand-douyou", "368968",
       "都有", [], ["豆有吗"]),
      ("ambiguity_forbidden-hand-jiban", "54226",
       "几版", [], ["CH\u{2083}OH"]),
      ("ambiguity_forbidden-hand-lajihouyuan", "52544689826",
       "垃圾后院", [], ["垃圾"]),
      ("ambiguity_forbidden-hand-wodazi", "963294",
       "我打字", [], ["我打"]),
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
    // forbiddenFirst 只出现在禁首手写例上, 不许
    // 生成例误带 (口径漂移报警)。
    XCTAssertEqual(
      Set(full.filter { !($0.forbiddenFirst ?? []).isEmpty }
        .map { $0.id }),
      Set(hand.filter { !$0.forbiddenFirst.isEmpty }.map { $0.id }))
  }

  func testRailLockSpanSequencesAndDefaultFullSyllable() {
    // build-247 真机序列: 锁定 span 必须吃满被点
    // 音节码长, 全锁完边栏不回首段, 默认切分整
    // 音节优先于简拼拆分。
    func target(
      _ symbol: String, _ remaining: String,
      _ segments: [String]
    ) -> [Int]? {
      RimeContext.sidebarTapTarget(
        symbol: symbol, remainingKeys: remaining,
        segments: segments).map { [$0.startPos, $0.count] }
    }
    // gao'liang: 锁 gao 吃 426, 边栏推进 liang 段
    // 锁 liang 吃 54264; 锁完 gaoliang 全锁定, 再点
    // gao 拒绝 (边栏回默认符号, 不回 gao)。
    XCTAssertEqual(
      target("gao", "42654264", ["gao", "liang"]), [0, 3])
    XCTAssertEqual(
      target("liang", "gao54264", ["gao", "liang"]),
      [3, 5])
    XCTAssertTrue(RimeContext.isFullyLockedRail(
      remainingKeys: "gaoliang",
      segments: ["gao", "liang"]))
    XCTAssertNil(
      target("gao", "gaoliang", ["gao", "liang"]))
    XCTAssertFalse(RimeContext.isFullyLockedRail(
      remainingKeys: "gao54264",
      segments: ["gao", "liang"]))
    // xin: 946 切分 zh'm/xi'n 点 xin 吃满 3 键,
    // 不留 6 变 xin'n; 锁完 xin 全锁定停住。
    XCTAssertEqual(
      target("xin", "946", ["zh", "m"]), [0, 3])
    XCTAssertEqual(
      target("xin", "946", ["xi", "n"]), [0, 3])
    XCTAssertTrue(RimeContext.isFullyLockedRail(
      remainingKeys: "xin", segments: ["xin"]))
    XCTAssertNil(target("xin", "xin", ["xin"]))
    // 5483393684: 默认切分 jiu'de'wen'ti 不是
    // k'hu'de'wen'ti; 点 jiu 吃满 548, 剩余
    // jiu3393684 边栏推进 de, 不是 jiu'hu'...。
    let jiuCandidates = [
      candidate("客户的问题", "ke hu de wen ti", index: 0),
      candidate("九的问题", "jiu de wen ti", index: 1),
    ]
    XCTAssertEqual(
      RimeContext.defaultFullParseSyllables(
        remainingKeys: "5483393684",
        candidates: jiuCandidates),
      ["jiu", "de", "wen", "ti"])
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        jiuCandidates, preedit: "k'hu'de'wen'ti",
        remainingKeys: "5483393684").first?.text,
      "九的问题")
    XCTAssertEqual(
      target("jiu", "5483393684",
             ["k", "hu", "de", "wen", "ti"]), [0, 3])
    XCTAssertEqual(
      target("de", "jiu3393684",
             ["jiu", "de", "wen", "ti"]), [3, 2])
    // 锁 k (简拼选择) 后默认整切分不覆盖: 客户的
    // 问题恢复领衔。
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        jiuCandidates, preedit: "k'hu'de'wen'ti",
        remainingKeys: "k483393684").first?.text,
      "客户的问题")
    // 946 xin / 943 zhe 默认整音节: 心/这第一,
    // 这么/这个后备仍在表; 边栏锁 zh/z 后简拼词
    // 恢复领衔。
    let xinCandidates = [
      candidate("这么", "zhe me", index: 0),
      candidate("心", "xin", index: 1),
      candidate("新", "xin", index: 2),
      candidate("音", "yin", index: 3),
    ]
    XCTAssertEqual(
      RimeContext.defaultFullSyllable(
        remainingKeys: "946", candidates: xinCandidates),
      "xin")
    let xinRanked = RimeContext
      .enforceFullCoverageBeforePrefix(
        xinCandidates, preedit: "zh'm",
        remainingKeys: "946")
    XCTAssertEqual(xinRanked.first?.text, "心")
    XCTAssertTrue(xinRanked.map { $0.text }.contains("这么"))
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        xinCandidates, preedit: "zh'm",
        remainingKeys: "zh6").first?.text, "这么")
    let zheCandidates = [
      candidate("这个", "zhe ge", index: 0),
      candidate("这", "zhe", index: 1),
      candidate("写", "xie", index: 2),
    ]
    XCTAssertEqual(
      RimeContext.defaultFullSyllable(
        remainingKeys: "943", candidates: zheCandidates),
      "zhe")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        zheCandidates, preedit: "z'ge",
        remainingKeys: "943").first?.text, "这")
    XCTAssertEqual(
      RimeContext.enforceFullCoverageBeforePrefix(
        zheCandidates, preedit: "z'ge",
        remainingKeys: "z43").first?.text, "这个")
    XCTAssertEqual(
      target("zhe", "943", ["z", "ge"]), [0, 3])
    // 纯声母简拼补全不回归: c'd 点 ce 只换 1 键保
    // d 段; zh 待补全点 zhe 换整段缩写。
    XCTAssertEqual(target("ce", "23", ["c", "d"]), [0, 1])
    XCTAssertEqual(target("zhe", "zh", ["zh"]), [0, 2])
    // yin'bi'xing'dong 锁完全锁定; 确实 tai 序列
    // 坐标见既有测试, 这里锁 tai 后推进 nan 不回退。
    XCTAssertTrue(RimeContext.isFullyLockedRail(
      remainingKeys: "yinbixingdong",
      segments: ["yin", "bi", "xing", "dong"]))
    XCTAssertEqual(
      target("tai", "82462622653",
             ["tai", "nan", "ban", "le"]), [0, 3])
    XCTAssertEqual(
      target("nan", "tai62622653",
             ["tai", "nan", "ban", "le"]), [3, 3])
  }
}
