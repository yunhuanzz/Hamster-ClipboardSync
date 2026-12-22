//
//  TypoCorrection.swift
//  HamsterKit
//
//  拼音容错 (2026-12-22 用户拍板加开关, 默认关, 真机 A/B 后定默认):
//  开启时往 rime_ice.custom.yaml 打补丁
//  `translator/enable_correction: true`, 启用 librime
//  script_translator 自带纠错 (SymDelete 编辑距离: 漏字母/
//  多字母/替换字母都覆盖, 纠错候选强降权排在精确候选之后)。
//  26 键 (rime_ice) 与九键 (t9) 都写 (2026-12-22 用户要求
//  九键也试): t9 的 script_translator 输入是数字码, 纠错做
//  数字的漏/多/替换一位——一位数字差 = 换一个键的全部字母,
//  候选集比 26 键大得多, 污染风险更高, 正是默认关 A/B 要验的。
//  不建模邻键 (任何字母替换等价), 效果与污染程度待真机验证,
//  所以默认关、只做开关。
//
//  文件更新方式与 FuzzyPinyin 同款: 只动标记块, 其余内容原样
//  保留; 已有 patch: 顶级键时挂在它下面。关 = 只删标记块。
//  设置 UI 拨开关时立即写文件 (applySelected), 部署/同步/重置
//  时 RimeContext 按开关重打 (在 FuzzyPinyin 之后, 最后一个
//  补丁写入者), 文件丢了也能恢复。librime 在键盘下次启动
//  maintenance fullCheck 时按 custom.yaml 时间戳重编方案生效,
//  与模糊音同一条生效路径。
//

import Foundation

/// 拼音容错补丁 (开关存共享 UserDefaults, 默认关)。
public enum TypoCorrection {
  /// 是否开启 (默认关)。
  public static var isEnabled: Bool {
    UserDefaults.hamster.typoCorrectionEnabled
  }

  /// 待重编标记: 设置里拨开关时文件当场就改了, 键盘下次启动
  /// apply() 比对内容无改动, 旧逻辑据此不带 fullCheck——编译
  /// 产物里的 enable_correction 残留一直生效, 关了还卡一阵
  /// (2026-12-22 用户实测: 开容错后关掉仍卡, 过会儿自愈,
  /// 自愈是某次部署/切输入法顺带重编了)。所以拨开关改了文件
  /// 就落这个标记, 键盘启动消费它强制 fullCheck 重编 (维护
  /// 线程 join 完才继续启动, 打字前方案必已干净)。
  static let pendingRecompileKey = "qizi.typoCorrection.pendingRecompile"

  /// 按当前开关写补丁 (给设置 UI 用, 不抛错: 写失败也无妨,
  /// 下次部署会按开关重打)。
  public static func applySelected() {
    if (try? apply(enabled: isEnabled)) == true {
      UserDefaults.hamster.set(true, forKey: pendingRecompileKey)
    }
  }

  /// 键盘启动时消费待重编标记 (读后清)。
  public static func consumePendingRecompile() -> Bool {
    let pending = UserDefaults.hamster.bool(forKey: pendingRecompileKey)
    if pending {
      UserDefaults.hamster.set(false, forKey: pendingRecompileKey)
    }
    return pending
  }

  /// librime corrector 彻底弃用 (2026-12-22 用户拍板):
  /// 九键组合爆炸 (syncContext avg588ms/max16s), 26 键开着
  /// 也有残留/重编滞后 (关开关还卡一阵)。容错全走自研有界
  /// 方案 (九键+26 键一位编辑变体影子查询, 停顿防抖+预算
  /// 封顶, 触点方向邻键优先), 引擎永不展开纠错。apply
  /// 不论开关一律剥掉两份 custom.yaml 里的旧纠错块, 开关
  /// 只控制自研容错是否触发。
  static let schemaFileNames: [String] = []
  static let stripOnlyFileNames = ["t9.custom.yaml", "rime_ice.custom.yaml"]

  static let beginMarker = "# BEGIN hamster-typo-correction (拼音容错开关管理, 请勿手动改这段)"
  static let endMarker = "# END hamster-typo-correction"
  static let patchLine = "translator/enable_correction: true"

  /// 完整补丁块 (文件里没有 patch: 键时追加用)。
  static func fullBlock() -> String {
    [beginMarker, "patch:", "  " + patchLine, endMarker].joined(separator: "\n")
  }

  /// 挂在已有 patch: 键下面的补丁块 (2 空格缩进)。
  static func nestedBlock() -> String {
    ["  " + beginMarker, "  " + patchLine, "  " + endMarker].joined(separator: "\n")
  }

  /// 两份用户数据目录都写 (沙盒 + App Group), 与 FuzzyPinyin 一致。
  /// 返回是否有文件真被改动 (调用方据此决定要不要带
  /// maintenance fullCheck 重编; 没改动零成本启动)。
  @discardableResult
  public static func apply(enabled: Bool) throws -> Bool {
    var changed = false
    for dir in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
      try FileManager.createDirectory(override: false, dst: dir)
      for fileName in schemaFileNames {
        changed = try apply(to: dir.appendingPathComponent(fileName), enabled: enabled) || changed
      }
      for fileName in stripOnlyFileNames {
        changed = try apply(to: dir.appendingPathComponent(fileName), enabled: false) || changed
      }
    }
    return changed
  }

  @discardableResult
  static func apply(to fileURL: URL, enabled: Bool) throws -> Bool {
    let original = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
    var content = removingBlock(from: original)
    if enabled {
      content = insertingBlock(into: content)
    }
    guard content != original else { return false }
    if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      try? FileManager.default.removeItem(at: fileURL)
      return true
    }
    try content.write(to: fileURL, atomically: true, encoding: .utf8)
    return true
  }

  static func removingBlock(from content: String) -> String {
    var lines = content.components(separatedBy: .newlines)
    guard let begin = lines.firstIndex(where: { $0.contains(beginMarker) }),
          let end = lines.firstIndex(where: { $0.contains(endMarker) }),
          begin <= end else { return content }
    lines.removeSubrange(begin...end)
    return lines.joined(separator: "\n")
  }

  static func insertingBlock(into content: String) -> String {
    if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return fullBlock() + "\n"
    }
    var lines = content.components(separatedBy: .newlines)
    if let patchIndex = lines.firstIndex(where: { $0 == "patch:" || $0.hasPrefix("patch: ") || $0.hasPrefix("patch:\t") }) {
      lines.insert(contentsOf: nestedBlock().components(separatedBy: "\n"), at: patchIndex + 1)
      return lines.joined(separator: "\n")
    }
    var result = content
    while result.hasSuffix("\n") { result.removeLast() }
    result += "\n\n" + fullBlock() + "\n"
    return result
  }
}

// build-141 CI cancelled in queue, retrigger
