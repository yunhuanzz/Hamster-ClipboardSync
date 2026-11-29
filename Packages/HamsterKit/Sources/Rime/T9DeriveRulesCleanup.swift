//
//  T9DeriveRulesCleanup.swift
//  HamsterKit
//
//  一次性迁移清理: 把 t9 方案里两条“缩短音节”的 derive 规则换成
//  永不匹配的占位规则 (2026-11-29, 方向 3, 候选词过长调查的辅助缓解):
//    derive/([dtngkhrzcs])o(u|ng)$/$1o/   (hou→ho、dong→do)
//      → derive/^zzz$/zzz/
//    derive/ong$/on/                       (ong→on)
//      → derive/^qqq$/qqq/
//  这两条规则让词典长词靠“丢韵尾”的派生拼写匹配九宫格输入, 如
//  “最后的记忆” (hou→ho) 挤进 946335494 的候选。rig 实验 2 (只删
//  这两条, 保留 abbrev): 例 B 的“最后的记忆/员工的离职/员工的利益”
//  退出前 200, “新的机制”保持 #1、“4263→好的”保持 #1; 主例不受
//  影响 (它是纯 abbrev 驱动, 仍需引擎侧的方向 1/2)。
//
//  为什么是“占位替换”, 不是“删除”:
//  A+B 联合 rig 验证 (2026-11-29, 见 candidate-quality-r18/
//  joint-verify-and-patch.md) 证明删除手法有 bug: t9.schema.yaml
//  的 speller/algebra 原有 20 条, 删 2 条剩 18 条, 数字映射从下标
//  12–19 移到 10–17; t9.custom.yaml 的 76 条首字母规则是
//  @before 12..87, 插入点跟着错位, 落在 [abc]→2、[def]→3 之后,
//  音节被数字映射先绞坏 (hao→h2o), 首字母规则再也匹配不上。
//  模糊音在的配置上 @before 00–11 的模糊规则把下标往后顶, 掩盖了
//  错位; 模糊音已删的设备向配置 (#64 已删) 上错位暴露, 联合验证
//  3 项回归: 分别什么时候 9 键 NOT FOUND、4263→好的 NOT FOUND、
//  33→都得 NOT FOUND。换成占位规则后 algebra 恢复 20 条, 3 项
//  回归全部恢复, A+B 全项通过。zzz/qqq 不是合法音节, 占位规则
//  永不匹配, 只起“占住下标”的作用。
//
//  为什么是运行时改已部署文件, 不是只改构建脚本:
//  t9.schema.yaml 不在仓库里——它是上游 iDvel/rime-ice 的原样克隆,
//  构建时 InputSchemaBuild.sh 现 clone 再打进 rime-ice.zip, 首次运行/
//  重置时才解压进用户数据目录 (zip 只在首次运行/重置时才解压, 老用户
//  升级收不到新 zip 的内容)。只改构建脚本 (InputSchemaBuild.sh 里
//  同款占位替换, 已同步做) 只能覆盖全新安装/重置; 已装设备的用户数据
//  目录里还是带规则的旧文件, 必须在这里替换, 下次「重新部署」生效。
//  等所有设备都在占位替换后的版本上部署过至少一次, 本文件就可以连同
//  调用处一起删掉 (届时 zip 里已是干净的)。
//
//  做法: 按行精确匹配, 把上面两行换成占位规则 (trim 后整行比对,
//  只换这两行, 行数与位置不变, 其余 abbrev/derive 规则、注释、缩进
//  原样保留); 文件变了才重写, 并删掉 t9.prism.bin (沙盒 + App Group,
//  顶层与 build/ 两个位置, 哪个存在删哪个), 强制部署器用新 algebra
//  重编 prism——只改 schema 不删 prism 时部署器可能沿用旧 prism,
//  改动不生效。已是占位规则时不再改动 (幂等, 重复部署无影响)。
//  只动 t9 (九宫格); rime_ice.schema.yaml 里另有两条同类规则
//  (derive/([rtsdghkzc])o(u|ng)$/$1o/、derive/(.+)ong$/$1on/,
//  26 键), 不在本次范围, 不动。
//

import Foundation

/// t9 两条缩短音节 derive 规则的清理 (一次性迁移, 不是功能)。
public enum T9DeriveRulesCleanup {
  /// 原规则行 (trim 后的整行; 与部署文件里的写法逐字一致) →
  /// 占位规则行。占位规则永不匹配, 只用来保住 algebra 的行数与下标
  /// (见文件头: 直接删除会让 @before 12..87 的首字母规则错位)。
  public static let placeholderReplacements: [String: String] = [
    "- derive/([dtngkhrzcs])o(u|ng)$/$1o/": "- derive/^zzz$/zzz/",
    "- derive/ong$/on/": "- derive/^qqq$/qqq/",
  ]

  /// 部署文件里的方案文件名 (只动 t9)。
  public static let schemaFileName = "t9.schema.yaml"

  /// 把内容里的两条规则行换成占位规则; 没有这两行 (已是占位规则,
  /// 或上游已改) 时原样返回 (不改内容、不碰 mtime)。行数与位置不变。
  public static func replacingRules(in content: String) -> String {
    let lines = content.components(separatedBy: .newlines)
    var changed = false
    let replaced = lines.map { line -> String in
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard let placeholder = placeholderReplacements[trimmed] else { return line }
      // 保留原行的缩进, 只换规则文本。
      let indent = String(line.prefix(while: { $0.isWhitespace }))
      changed = true
      return indent + placeholder
    }
    guard changed else { return content }
    return replaced.joined(separator: "\n")
  }

  /// 从两个用户数据目录 (沙盒 + App Group) 的 t9.schema.yaml 里把
  /// 两条规则换成占位规则; 文件变了才重写, 并删掉 t9.prism.bin 强制重编。
  /// 文件不存在时跳过 (首次运行前还没有它, 解压后下次部署再处理)。
  public static func apply() throws {
    for dir in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
      try FileManager.createDirectory(override: false, dst: dir)
      try apply(to: dir.appendingPathComponent(schemaFileName), in: dir)
    }
  }

  /// 更新单个目录里的 t9.schema.yaml; 变了才重写并删 prism。
  static func apply(to fileURL: URL, in directory: URL) throws {
    guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
    let cleaned = replacingRules(in: content)
    guard cleaned != content else { return }
    try cleaned.write(to: fileURL, atomically: true, encoding: .utf8)
    // 强制重编 prism: 只改 schema 不删 prism 时部署器可能沿用旧 prism。
    // prism 位置有两个历史写法 (顶层与 build/ 子目录), 哪个存在删哪个;
    // 删失败不阻断部署 (下次部署再试), 所以用 try?。
    for prism in [directory.appendingPathComponent("t9.prism.bin"),
                  directory.appendingPathComponent("build/t9.prism.bin")] {
      try? FileManager.default.removeItem(at: prism)
    }
  }
}
