//
//  DictRecalibrationCleanup.swift
//  HamsterKit
//
//  Step 3 (治本) 词典权重重校准的一次性迁移: 把用户数据目录里的
//  cn_dicts 五张词典表换成按对话语料词频全局重算的版本。
//
//  为什么要重算: rime_ice 原始权重是平台化的 (大量词条挤在 ~500k
//  一档), 与 octagram 的 PMI 尺度对不上——词典分 ≈ log P(w) 与
//  gram 分 ≈ PMI 的分解不成立, 常见口语词在词典层就先输一截。
//  重校准把全部词条的权重按 29.86M 条对话语料的词频统一重算
//  (log((count + alpha*P_rime) / (N + alpha)) + C, alpha = 0.5N),
//  语料没覆盖的词条保留按原权重缩放的地板分, 不清零。不是给单个
//  词开小灶 (用户明确否决逐句打补丁), 是整表同一公式。
//
//  为什么是运行时拷文件, 不是只改构建脚本:
//  cn_dicts 不在仓库里——构建时 InputSchemaBuild.sh 现 clone
//  iDvel/rime-ice 再打进 rime-ice.zip, 首次运行/重置时才解压进
//  用户数据目录 (zip 只在首次运行/重置时才解压, 老用户升级收不到
//  新 zip 的内容)。构建脚本里同款覆盖已同步做 (覆盖全新安装/重置);
//  已装设备的用户数据目录里还是旧权重文件, 必须在这里覆盖, 下次
//  「重新部署」生效。重校准后的五张表随安装包下发在
//  SharedSupport/ 根目录 (散文件, 不进 zip, 原因同上)。
//  等所有设备都在新版本上部署过至少一次, 本文件就可以连同调用处
//  一起删掉 (届时 zip 里已是新表)。
//
//  做法: 逐个文件比大小, 不一样才拷 (幂等, 重复部署无影响);
//  拷过任何一个就删掉 rime_ice.table.bin / t9.table.bin
//  (沙盒 + App Group, 顶层与 build/ 两个位置, 哪个存在删哪个),
//  强制部署器用新权重重编词典——只换 .dict.yaml 不删 table.bin
//  时部署器可能沿用旧编译产物, 改动不生效。源文件缺失时跳过
//  (构建问题不该阻断部署, 下次部署再试)。
//

import Foundation

/// Step 3 词典权重重校准的迁移覆盖 (一次性迁移, 不是功能)。
public enum DictRecalibrationCleanup {

  /// 要覆盖的词典表 (rime_ice 的 cn_dicts 五张表)。
  public static let dictFileNames = [
    "8105.dict.yaml",
    "base.dict.yaml",
    "ext.dict.yaml",
    "others.dict.yaml",
    "tencent.dict.yaml",
  ]

  /// 把安装包里的重校准词典表拷进两个用户数据目录 (沙盒 + App Group)
  /// 的 cn_dicts/; 拷过就删 table.bin 强制重编。源缺失时跳过。
  public static func apply() throws {
    let srcDir = FileManager.appSharedSupportDirectory
    guard FileManager.default.fileExists(
      atPath: srcDir.appendingPathComponent(dictFileNames[0]).path) else { return }
    for dir in [FileManager.sandboxUserDataDirectory, FileManager.appGroupUserDataDirectoryURL] {
      try FileManager.createDirectory(override: false, dst: dir)
      try apply(from: srcDir, to: dir)
    }
  }

  /// 更新单个用户数据目录里的 cn_dicts; 有文件被拷才删 table.bin。
  static func apply(from srcDir: URL, to directory: URL) throws {
    let dstDir = directory.appendingPathComponent("cn_dicts")
    try FileManager.createDirectory(override: false, dst: dstDir)
    var copied = false
    for fileName in dictFileNames {
      let src = srcDir.appendingPathComponent(fileName)
      let dst = dstDir.appendingPathComponent(fileName)
      guard let srcSize = fileSize(src) else { continue }
      if fileSize(dst) == srcSize { continue }
      if FileManager.default.fileExists(atPath: dst.path) {
        try FileManager.default.removeItem(at: dst)
      }
      try FileManager.default.copyItem(at: src, to: dst)
      copied = true
    }
    guard copied else { return }
    // 强制重编词典: 只换 .dict.yaml 不删 table.bin 时部署器可能沿用
    // 旧编译产物。table.bin 位置有两个历史写法 (顶层与 build/ 子
    // 目录), 哪个存在删哪个; 删失败不阻断部署 (下次部署再试)。
    for name in ["rime_ice.table.bin", "t9.table.bin"] {
      for table in [directory.appendingPathComponent(name),
                    directory.appendingPathComponent("build/" + name)] {
        try? FileManager.default.removeItem(at: table)
      }
    }
  }

  static func fileSize(_ url: URL) -> Int? {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
  }
}
