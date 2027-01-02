//
//  TypoCorrection.swift
//  HamsterKit
//
//  librime corrector 残留清理 (2026-12-27 去容错开关,
//  智能纠错常开走自研有界影子查询, 见 NineKeyTolerance):
//  历史: 2026-12-22 曾加开关往 custom.yaml 打
//  `translator/enable_correction: true` 启用 librime 自带
//  纠错, 九键组合爆炸冻结 (avg588ms/max16s), 拍板彻底
//  剥掉、引擎永不展开纠错。本文件现只做一件事: apply()
//  恒剥 t9/rime_ice 两份 custom.yaml 里的旧纠错标记块,
//  防存量编译产物残留。beginMarker 字符串必须与存量
//  文件里的旧标记逐字一致, 不可改文案。
//  待重编标记消费保留一版 (见 pendingRecompileKey)。
//

import Foundation

/// librime corrector 残留清理 (2026-12-27 去容错开关,
/// 智能纠错常开走自研有界影子查询, 引擎永不展开纠错)。
public enum TypoCorrection {

  /// 待重编标记 (存量消费保留一版, 下一版删): 旧版设置里
  /// 拨开关时文件当场就改了, 键盘下次启动
  /// apply() 比对内容无改动, 旧逻辑据此不带 fullCheck——编译
  /// 产物里的 enable_correction 残留一直生效, 关了还卡一阵
  /// (2026-12-22 用户实测: 开容错后关掉仍卡, 过会儿自愈,
  /// 自愈是某次部署/切输入法顺带重编了)。所以拨开关改了文件
  /// 就落这个标记, 键盘启动消费它强制 fullCheck 重编 (维护
  /// 线程 join 完才继续启动, 打字前方案必已干净)。
  static let pendingRecompileKey = "qizi.typoCorrection.pendingRecompile"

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
  /// 恒剥掉两份 custom.yaml 里的旧纠错块 (智能纠错
  /// 常开, 无开关)。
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
  public static func apply() throws -> Bool {
    var changed = false
    for dir in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
      try FileManager.createDirectory(override: false, dst: dir)
      for fileName in schemaFileNames + stripOnlyFileNames {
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
