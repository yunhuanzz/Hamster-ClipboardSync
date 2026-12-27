//
//  LanguageModel.swift
//  HamsterKit
//
//  本地语言模型 (第 15 轮第 1 项, RIME octagram)。
//
//  做法 (不改上游仓库本身): 往 rime_ice.custom.yaml / t9.custom.yaml 里打补丁,
//  配上随安装包下发的 qwen14b-zh-hans.gram (变体 B, 蒸馏版)。补丁内容除
//  grammar/language 一行外, 照 lotem/rime-octagram-data 的 grammar.yaml 的
//  hans: 段原样抄:
//
//    grammar/language: qwen14b-zh-hans
//    translator/contextual_suggestions: true
//    translator/max_homophones: 7
//    translator/max_homographs: 7
//
//  为什么是这 4 行: grammar/language 告诉 octagram 插件去加载同名 .gram
//  (资源类型 gram_db, 用户目录优先、共享目录后备); contextual_suggestions
//  让下一段输入参考已上屏的文字; max_homophones/max_homographs 7 是上游
//  grammar.yaml 里配套的值。注意 max_homophones 会改变进入词图的同音字数量,
//  短输入也可能受影响——第 15 轮活验证过 4263 好的 #1、64426 你好 #1 不变。
//  2026-11-27 改为 3 (上游仍是 7): 9 键长句卡顿实验——每 span 进词图的同音字
//  从 7 减到 3, Poet 的 Grammar::Evaluate 调用同比例下降, 打字与点选卡顿都应
//  缓解; 代价是句子候选每 span 的同音选择变少, 需真机验证 4263 好的 #1、
//  64426 你好 #1 等不变, 若句子 #1 变差则回退到 4。
//
//  .gram 文件本身不在这里: 它是 11,935,788 字节 (约 11.4MB), 构建时由
//  InputSchemaBuild.sh 从 mizorewww/rime-qwen-freq 的 v0.4.0 Release 下载
//  .gz 并校验 SHA256 后解压, 以散文件放进安装包的 SharedSupport/ (不进 git, 不在
//  SharedSupport.zip 里——zip 只在首次运行/重置时才解压, 老用户升级收不到)。
//  运行时 ensureGramFile() 把它拷进沙盒 SharedSupport, 部署末尾现成的
//  syncSandboxSharedSupportDirectoryToAppGroup() 再同步到 App Group, 键盘
//  扩展从 App Group 读。
//
//  活验证 (librime 1.8.5 真实构建 + 真实词库, Linux, 2026-11-24):
//  4263 好的 #1、64426 你好 #1 不变; 6269454782674464 脑子里全是你由
//  #1 脑子里软实力翻正为 #1; 但 96924842692462494664 我在挑外卖中、
//  3687443342628426 都是湿的好不好、3687447443342628426 都是屁格调不高
//  仍未翻正——beam 探针证实目标路径在 Poet 的 7 条 beam 里半路就被剪掉了
//  (kMaxLineCandidates = 7, librime 写死), 不是接线问题。字模型 bgc
//  (10MB) 实测把造句质量拉垮, 已否决, 不要换。
//  内存: .gram 是 mmap 只读映射 (不是全量读入), Linux 实测短输入 +0.2MB,
//  长句九宫格 +约 24MB 常驻; 真机峰值需 Xcode + 真机实测, 本轮没法验。
//
//  文件更新方式: 只动标记块 (BEGIN/END hamster-language-model 之间),
//  文件其余内容原样保留; 文件里已有 patch: 顶级键时, 补丁挂在它下面
//  (不再另起一个 patch:, 否则 YAML 重复键会丢掉用户原有的 patch 内容)。
//  常开, 不跟任何开关走。改完需要点「重新部署」才生效 (librime 要重新编译方案)。
//  部署时 RimeContext.deployment()/syncRime() 会重打一次补丁、重拷一次 .gram,
//  所以文件丢了也能在下次部署时恢复。
//

import Foundation

/// 本地语言模型 (octagram) 补丁 + .gram 文件投递 (常开, 两方案都写)。
public enum LanguageModel {
  /// 模型文件名 (安装包 SharedSupport/ 里的散文件, 也是共享数据目录里的文件名)。
  public static let gramFileName = "hamster-chat-zh-hans.gram"

  /// 模型文件实测大小 (字节, h7 版 Step 5: shipped gram 条目不动 +
  /// 覆盖填充 600k full + 80k len2, 36.68 MiB)。
  public static let gramByteSize = 38461484

  /// 模型文件 SHA256 (h7 版; InputSchemaBuild.sh 解压时校验,
  /// 这里只留作核对, 拷文件时以大小为准)。
  public static let gramSHA256 = "e9cfa86e5862af2634b17992bcd43301d36f320d4bf9202ed0278569f7840b5a"

  /// 补丁行 (除 grammar/language 一行外照 lotem/rime-octagram-data
  /// grammar.yaml 的 hans: 段原样抄; 语言名改为语料计数版
  /// hamster-chat-zh-hans。回滚: 语言名与文件名改回 qwen14b-zh-hans
  /// 并恢复 qwen 的 SHA/大小即可)。
  public static let patchLines: [String] = [
    "grammar/language: hamster-chat-zh-hans",
    "translator/contextual_suggestions: true",
    "translator/max_homophones: 3",
    "translator/max_homographs: 7",
    // Step 3: BOS 句首先验 (gram 里的 "^词" 键; alpha 0.9) 与
    // 词内聚回退 (bare "!" 键; alpha 1.5, min/cap 用引擎默认 4/8)。
    // 806 例评测: 失败 71 -> 42, 垃圾候选消失, R18 三件套全过。
    "grammar/bos_alpha: 0.8",
    "grammar/cohesion_alpha: 1.5",
    // build-73 (Step 4/4b/4c) + h7 gram (Step 5 coverage rebuild):
    // BOS 句首词长上限 8 (4 字以上句首词拿回句首先验), 发射前缀/字头
    // 上限 3/5 (尾变体/同字头家族不刷屏), 学过的缩写词组不压正读
    // (F1), 学过的词组按音节收费 (F2)。813 例: 失败 40 -> 30,
    // 零破坏 (h7 gram; build-73 参数)。
    "grammar/bos_max_word_length: 8",
    "grammar/prefix_cap: 3",
    "grammar/head_cap: 5",
    "translator/user_abbrev_demote: true",
    "translator/user_edge_lambda_factor: 1.0",
  ]

  /// 只写进 t9.custom.yaml 的补丁行 (Step 3, 九宫格专属):
  /// - ambiguous_joint_penalty 0: 关掉音节重叠惩罚 (-23.03)。该惩罚
  ///   按词条跨度命中共享拼写, 九宫格上命中近乎任意 (体验被 dui
  ///   重叠连带罚 23 分是 E001 类失败的根因, 与词典权重无关)。
  ///   26 键不关 (精确拼写下命中确定, 且评测 26 键保持默认更优)。
  /// - word_penalty 7: 每词惩罚从引擎默认 10 降到 7 (词典权重已按
  ///   语料重校准到 log P(w) 尺度, 旧 10 会过度惩罚多词路径;
  ///   7 是垃圾门与失败数之间的实测平衡点)。26 键保持 10。
  public static let t9PatchLines: [String] = [
    "speller/ambiguous_joint_penalty: 0",
    "translator/word_penalty: 7",
    // Batch2-A (2026-12-27): 句子候选预算 10->20。引擎
    // 硬编码 10 是短句展开只有约 11 个句子候选的生成
    // 天花板 (wo'yang'shi 展开 >=3 字候选恰 11); 只
    // 九键开, 26 键保持默认 10。需 LibrimeKit 带
    // translator/max_sentences 旋钮 + 重新部署生效。
    "translator/max_sentences: 20",
  ]

  /// 某个方案文件的完整补丁行 (t9 多两行专属补丁)。
  static func patchLines(for fileName: String) -> [String] {
    fileName == "t9.custom.yaml" ? patchLines + t9PatchLines : patchLines
  }

  /// 要打补丁的方案文件 (26 键雾凇拼音 + 九宫格 t9, 两边都要)。
  public static let schemaFileNames = ["rime_ice.custom.yaml", "t9.custom.yaml"]

  /// 补丁块的标记 (文件里只改这一段)。
  static let beginMarker = "# BEGIN hamster-language-model (本地语言模型 octagram, 请勿手动改这段)"
  static let endMarker = "# END hamster-language-model"

  /// 完整补丁块 (文件里没有 patch: 键时追加用)。
  static func fullBlock(for fileName: String) -> String {
    ([beginMarker, "patch:"] + patchLines(for: fileName).map { "  " + $0 } + [endMarker])
      .joined(separator: "\n")
  }

  /// 挂在已有 patch: 键下面的补丁块 (2 空格缩进)。
  static func nestedBlock(for fileName: String) -> String {
    ([("  " + beginMarker)] + patchLines(for: fileName).map { "  " + $0 } + [("  " + endMarker)])
      .joined(separator: "\n")
  }

  /// 写补丁: 两份文件都带上语言模型补丁 (常开, 不跟任何开关走)。
  /// 两份用户数据目录都写 (沙盒 + App Group): 沙盒那份供下次部署时
  /// librime 编译, App Group 那份供部署前的拷回与键盘扩展直接读取。
  public static func apply() throws {
    for dir in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
      try FileManager.createDirectory(override: false, dst: dir)
      for fileName in schemaFileNames {
        try apply(to: dir.appendingPathComponent(fileName))
      }
    }
  }

  /// 更新单个 custom.yaml 文件 (文件不存在时视为 "")。
  static func apply(to fileURL: URL) throws {
    var content = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
    content = removingLanguageModelBlock(from: content)
    content = insertingLanguageModelBlock(into: content, for: fileURL.lastPathComponent)
    try content.write(to: fileURL, atomically: true, encoding: .utf8)
  }

  /// 删掉标记块 (BEGIN 行到 END 行, 含两行本身); 没有标记块时原样返回。
  static func removingLanguageModelBlock(from content: String) -> String {
    var lines = content.components(separatedBy: .newlines)
    guard let begin = lines.firstIndex(where: { $0.contains(beginMarker) }),
          let end = lines.firstIndex(where: { $0.contains(endMarker) }),
          begin <= end else { return content }
    lines.removeSubrange(begin...end)
    return lines.joined(separator: "\n")
  }

  /// 插入标记块: 文件里已有 patch: 顶级键时挂在它下面,
  /// 否则在文件末尾追加完整的 patch: 块。
  static func insertingLanguageModelBlock(into content: String, for fileName: String) -> String {
    if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return fullBlock(for: fileName) + "\n"
    }
    var lines = content.components(separatedBy: .newlines)
    // 顶级 patch: 键 (行首无缩进; 带行内注释的也算, flow 写法除外, 这里不会出现)。
    if let patchIndex = lines.firstIndex(where: { $0 == "patch:" || $0.hasPrefix("patch: ") || $0.hasPrefix("patch:\t") }) {
      lines.insert(contentsOf: nestedBlock(for: fileName).components(separatedBy: "\n"), at: patchIndex + 1)
      return lines.joined(separator: "\n")
    }
    var result = content
    if !result.hasSuffix("\n") { result += "\n" }
    result += "\n" + fullBlock(for: fileName) + "\n"
    return result
  }

  /// 把安装包里的 .gram 拷进沙盒 SharedSupport (部署/同步时调, 仅主 App)。
  /// 缺失或大小不对才拷 (41MB 的文件, 别每次都重拷); 拷完部署末尾现成的
  /// syncSandboxSharedSupportDirectoryToAppGroup() 会同步到 App Group。
  /// 安装包里没有这个文件时抛错 (构建时 InputSchemaBuild.sh 负责下载)。
  public static func ensureGramFile() throws {
    let src = FileManager.appSharedSupportDirectory.appendingPathComponent(gramFileName)
    let dst = FileManager.sandboxSharedSupportDirectory.appendingPathComponent(gramFileName)
    try FileManager.createDirectory(override: false, dst: FileManager.sandboxSharedSupportDirectory)
    if FileManager.default.fileExists(atPath: dst.path),
       let attributes = try? FileManager.default.attributesOfItem(atPath: dst.path),
       let size = attributes[.size] as? Int,
       size == gramByteSize {
      return
    }
    guard FileManager.default.fileExists(atPath: src.path) else {
      throw NSError(
        domain: "com.ihsiao.apps.hamster.LanguageModel",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "安装包里缺少语言模型文件 \(gramFileName), 请先跑 InputSchemaBuild.sh 下载"])
    }
    if FileManager.default.fileExists(atPath: dst.path) {
      try FileManager.default.removeItem(at: dst)
    }
    try FileManager.default.copyItem(at: src, to: dst)
  }
}
