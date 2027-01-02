//
//  FuzzyPinyin.swift
//  HamsterKit
//
//  模糊音: 运行时往 rime_ice.custom.yaml / t9.custom.yaml 里打补丁,
//  在 speller/algebra 最前面插入用户选中组的混淆规则 (栖字设置
//  按组 opt-in, 默认全关; 旧版是 12 条全上的总开关, 见下与
//  FuzzyPinyinCleanup 头注释)。
//
//  做法 (不改上游仓库本身): rime-ice 上游的 speller/algebra 模糊规则
//  是注释掉的, 这里用 RIME 的 patch 机制补上。
//
//  为什么是 12 条标量 @before 00..11, 而不是 "@before 0:" + 一个列表
//  (2026-11-24 round 11 实测结论, 不要改回去):
//  旧写法 `speller/algebra/@before 0:` 后面挂 12 条规则的列表, 在
//  librime 1.8.5 下会把整个 algebra 弄丢——ConfigCowRef<ConfigList>::Write
//  对 @before 0 做的是 SetAt(0, <整个列表>), 不会把列表展开拼进去,
//  于是 algebra[0] 变成了一个嵌套列表; Projection::Load 读到第 0 项
//  不是标量就记 `E algebra.cc:75] Error loading formula #1.`,
//  然后把整个 projection 清空。空 projection = 只有恒等拼写:
//  26 键字母照常出候选, t9 的数字拼写 (靠 derive 规则从字母派生)
//  一条也派生不出来, 所以九宫格输数字永远没候选 (build #30 的
//  部署日志里 rime_ice 和 t9 各出现一次该错误, 两个 prism 都只有
//  4412 字节; 本地用 librime 1.8.5 + rime_deployer 复现过, 一致)。
//  新写法是 12 条标量补丁, 每条一个规则字符串:
//  `speller/algebra/@before 00: derive/.../` …… `@before 11: ...`。
//  ConfigMap 是 std::map, 补丁键按字母序应用, 零填充的 00..11
//  排出来正好是 0..11; 每条 @before N 把一条标量规则插到当前
//  列表第 N 项之前, 12 条依次应用完, algebra = 12 条模糊规则 +
//  方案自带的全部基础规则, 基础规则一条不少, 顺序也不变。
//  对 t9 同样插在最前面才对: 模糊先在字母拼写上派生
//  (zhang -> zang), 后面的数字映射规则再把派生出的拼写转成数字码,
//  所以输入 9264 能命中“藏/脏”等; 如果插到数字映射后面, 规则看到
//  的是数字串, 永远匹配不上, 等于白加。
//  规则只取任务指定的 12 条 (与 rime_ice.schema.yaml 里注释掉的
//  规则一致, 不含 l/r、g/k、ian/iang 等)。
//
//  为什么不用整表覆盖 `speller/algebra:` (round 11 实测否决):
//  整表覆盖要求把方案的基础规则也抄进补丁, 而 rime_ice 的基础
//  algebra 并不是空的——注释掉的模糊段下面还有 47 条生效规则
//  (超级简拼 erase/abbrev、v/u 转换、自动纠错 derive), 实测
//  整表覆盖编出来的 rime_ice.schema.yaml 里 algebra 只有 12 条,
//  47 条基础规则全丢了 (t9 的 20 条倒是抄全了, 两边都是 32 条)。
//  @before 标量写法不需要抄任何基础规则, 上游以后加规则也不受影响。
//
//  文件更新方式: 只动标记块 (BEGIN/END hamster-fuzzy-pinyin 之间),
//  文件其余内容原样保留; 文件里已有 patch: 顶级键时, 规则挂在它下面
//  (不再另起一个 patch:, 否则 YAML 重复键会丢掉用户原有的 patch 内容)。
//  一组都没选时只删掉标记块; 文件删到只剩空白时把文件删掉。
//  改完需要点「重新部署」才生效 (librime 要重新编译方案)。
//  部署时 RimeContext.deployment()/syncRime()/重置会按选中组
//  重打一次补丁 (位置在 LayoutDictionary/T9SyllableInitials 之后——
//  那两个写补丁时会先删模糊音块, 模糊音必须最后写),
//  所以选中组是事实来源, 文件丢了也能在下次部署时恢复。
//

import Foundation

/// 模糊音补丁 (栖字设置按组开关, 默认全关; 选中组存在共享
/// UserDefaults 的 "fuzzyPinyinGroups")。
/// 历史: 旧版是单个总开关 (默认开, 12 条规则全上), 2026-11-28
/// 因 derive 规则污染候选 beam 被删 (见 FuzzyPinyinCleanup 头注释);
/// 现在按组 opt-in, 用户只开自己混淆的那几组, 默认一组不开,
/// 行为与删除后一致 (部署时只清残留块)。
public enum FuzzyPinyin {
  /// 全部模糊音组 (顺序即规则写入顺序, UI 也按此顺序展示)。
  public static let allGroups: [String] = [
    "z_zh", "c_ch", "s_sh", "n_l", "f_h", "an_ang", "en_eng", "in_ing",
  ]

  /// 每组的 fuzz 规则对 (Wave 1 / PR-5 由 derive 改为 fuzz，让引擎以
  /// kFuzzySpelling 带惩罚区分精确匹配与模糊匹配，避免模糊读法污染
  /// kNormalSpelling 与 Poet beam)。z/c/s 三组由旧版合并规则
  /// `fuzz/^([zcs])h/$1/` + `fuzz/^([zcs])([^h])/$1h$2/`
  /// 按声母拆开 (语义不变: zh<->z 时要求 z 后跟非 h 字符,
  /// 与合并版一致); 其余组与旧版 12 条里对应的一对相同。
  public static let groupRules: [String: [String]] = [
    "z_zh": ["fuzz/^zh/z/", "fuzz/^z([^h])/zh$1/"],
    "c_ch": ["fuzz/^ch/c/", "fuzz/^c([^h])/ch$1/"],
    "s_sh": ["fuzz/^sh/s/", "fuzz/^s([^h])/sh$1/"],
    "n_l": ["fuzz/^l/n/", "fuzz/^n/l/"],
    "f_h": ["fuzz/^f/h/", "fuzz/^h/f/"],
    "an_ang": ["fuzz/ang$/an/", "fuzz/an$/ang/"],
    "en_eng": ["fuzz/eng$/en/", "fuzz/en$/eng/"],
    "in_ing": ["fuzz/in$/ing/", "fuzz/ing$/in/"],
  ]

  /// 旧版 12 条合并规则 (保留备查，同步改为 fuzz/；现在实际写入的是按组拆开的
  /// groupRules, 全开时 16 条, 覆盖面与这 12 条相同)。
  public static let rules: [String] = [
    "fuzz/^([zcs])h/$1/",
    "fuzz/^([zcs])([^h])/$1h$2/",
    "fuzz/^l/n/",
    "fuzz/^n/l/",
    "fuzz/^f/h/",
    "fuzz/^h/f/",
    "fuzz/ang$/an/",
    "fuzz/an$/ang/",
    "fuzz/eng$/en/",
    "fuzz/en$/eng/",
    "fuzz/in$/ing/",
    "fuzz/ing$/in/",
  ]

  /// 选中组在共享 UserDefaults 里的键 ([String], 默认 [] = 全关)。
  public static let groupsDefaultsKey = "fuzzyPinyinGroups"

  /// 当前选中的模糊音组 (只返回 allGroups 里认识的组,
  /// 按 allGroups 顺序; 没存过时为空 = 全关)。
  public static var selectedGroups: [String] {
    let stored = UserDefaults.hamster.stringArray(forKey: groupsDefaultsKey) ?? []
    return allGroups.filter { stored.contains($0) }
  }

  /// 保存选中的模糊音组 (不认识的组名丢弃, 按 allGroups 顺序存)。
  /// 只存选择, 不写补丁文件; 写文件调 applySelected(),
  /// 且改完要点「重新部署」才生效 (librime 要重新编译方案)。
  public static func setSelectedGroups(_ groups: [String]) {
    UserDefaults.hamster.set(allGroups.filter { groups.contains($0) }, forKey: groupsDefaultsKey)
  }

  /// 按当前选中组写补丁 (空组 = 只删残留块, 与旧清理行为一致)。
  /// 给设置 UI 用, 不抛错: 写失败也无妨, 下次部署会按选中组
  /// 重打 (部署走 throwing 的 apply(groups:) 并记日志)。
  public static func applySelected() {
    try? apply(groups: selectedGroups)
  }

  /// 标量补丁行 (不带缩进, 如
  /// `speller/algebra/@before 00: derive/^zh/z/`):
  /// 序号零填充到两位, 保证 ConfigMap 按字母序应用时顺序是 00..N。
  /// 每行值是单个规则字符串 (标量), 绝不能写成 `@before 0:` + 列表
  /// (见文件头: 列表会被 SetAt 原样塞进 algebra[0], 导致整个
  /// projection 被清空, 九宫格没候选)。
  static func algebraPatchLines(for rules: [String]) -> [String] {
    rules.enumerated().map { index, rule in
      "speller/algebra/@before \(String(format: "%02d", index)): \(rule)"
    }
  }

  /// 要打补丁的方案文件 (26 键雾凇拼音 + 九宫格 t9, 两边都要)。
  public static let schemaFileNames = ["rime_ice.custom.yaml", "t9.custom.yaml"]

  /// 补丁块的标记 (文件里只改这一段)。
  static let beginMarker = "# BEGIN hamster-fuzzy-pinyin (模糊音开关管理, 请勿手动改这段)"
  static let endMarker = "# END hamster-fuzzy-pinyin"

  /// 完整补丁块 (文件里没有 patch: 键时追加用)。
  static func fullBlock(for rules: [String]) -> String {
    ([beginMarker, "patch:"] + algebraPatchLines(for: rules).map { "  " + $0 } + [endMarker])
      .joined(separator: "\n")
  }

  /// 挂在已有 patch: 键下面的补丁块 (2 空格缩进)。
  static func nestedBlock(for rules: [String]) -> String {
    ([("  " + beginMarker)] + algebraPatchLines(for: rules).map { "  " + $0 } + [("  " + endMarker)])
      .joined(separator: "\n")
  }

  /// 按选中的组写补丁: 两份文件都带上选中组的规则;
  /// 空组 -> 只去掉补丁块, 其余内容不动 (与旧版清理行为一致);
  /// 文件只剩空白时删掉文件。
  /// 两份用户数据目录都写 (沙盒 + App Group): 沙盒那份供下次部署时
  /// librime 编译, App Group 那份供部署前的拷回与键盘扩展直接读取。
  public static func apply(groups: [String]) throws {
    let selectedRules = allGroups
      .filter { groups.contains($0) }
      .flatMap { groupRules[$0] ?? [] }
    for dir in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
      try FileManager.createDirectory(override: false, dst: dir)
      for fileName in schemaFileNames {
        try apply(to: dir.appendingPathComponent(fileName), rules: selectedRules)
      }
    }
  }

  /// 旧版总开关入口 (保留兼容): 开 = 全部组, 关 = 空组。
  public static func apply(enabled: Bool) throws {
    try apply(groups: enabled ? allGroups : [])
  }

  /// 更新单个 custom.yaml 文件 (文件不存在时视为 "";
  /// 规则为空且内容删空时删文件; 内容没变时不重写, 不碰 mtime)。
  static func apply(to fileURL: URL, rules: [String]) throws {
    let original = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
    var content = removingFuzzyBlock(from: original)
    if !rules.isEmpty {
      content = insertingFuzzyBlock(into: content, rules: rules)
    }
    guard content != original else { return }
    if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      try? FileManager.default.removeItem(at: fileURL)
      return
    }
    try content.write(to: fileURL, atomically: true, encoding: .utf8)
  }

  /// 删掉标记块 (BEGIN 行到 END 行, 含两行本身); 没有标记块时原样返回。
  static func removingFuzzyBlock(from content: String) -> String {
    var lines = content.components(separatedBy: .newlines)
    guard let begin = lines.firstIndex(where: { $0.contains(beginMarker) }),
          let end = lines.firstIndex(where: { $0.contains(endMarker) }),
          begin <= end else { return content }
    lines.removeSubrange(begin...end)
    return lines.joined(separator: "\n")
  }

  /// 插入标记块: 文件里已有 patch: 顶级键时挂在它下面,
  /// 否则在文件末尾追加完整的 patch: 块。
  static func insertingFuzzyBlock(into content: String, rules: [String]) -> String {
    if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return fullBlock(for: rules) + "\n"
    }
    var lines = content.components(separatedBy: .newlines)
    // 顶级 patch: 键 (行首无缩进; 带行内注释的也算, flow 写法除外, 这里不会出现)。
    if let patchIndex = lines.firstIndex(where: { $0 == "patch:" || $0.hasPrefix("patch: ") || $0.hasPrefix("patch:\t") }) {
      lines.insert(contentsOf: nestedBlock(for: rules).components(separatedBy: "\n"), at: patchIndex + 1)
      return lines.joined(separator: "\n")
    }
    // 末尾追加: 先收掉尾部空行再补一个空行间隔, 保证删块后
    // 重插结果逐字相同 (不然每次 apply 尾部多一个空行)。
    var result = content
    while result.hasSuffix("\n") { result.removeLast() }
    result += "\n\n" + fullBlock(for: rules) + "\n"
    return result
  }
}
