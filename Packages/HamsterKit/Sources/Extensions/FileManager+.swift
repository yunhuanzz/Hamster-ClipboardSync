//
//  File.swift
//
//
//  Created by morse on 2023/7/4.
//

import CommonCrypto
import Foundation
import os
import ZIPFoundation

/// FileManager 扩展
public extension FileManager {
  /// 创建文件夹
  /// override: 当目标文件夹存在时，是否覆盖
  /// dst: 目标文件夹URL
  static func createDirectory(override: Bool = false, dst: URL) throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: dst.path) {
      if override {
        try fm.removeItem(atPath: dst.path)
      } else {
        return
      }
    }
    try fm.createDirectory(
      at: dst,
      withIntermediateDirectories: true,
      attributes: nil
    )
  }

  /// 把目录树文件保护等级降到 completeUntilFirstUserAuthentication。
  ///
  /// 256 闪退 (0xdead10cc): librime userdb 是 LevelDB, 打开后
  /// 常驻持有 LOCK 文件锁, 键盘收起不 shutdown (重启冷启动
  /// 代价大)。锁屏挂起时若 userdb 文件是 Complete 保护等级
  /// (拷贝/部署带入的旧文件可能如此), RunningBoard 直接
  /// SIGKILL 键盘扩展。引擎启动前把 user/shared 目录树统一
  /// 降到首次解锁后可用: 锁屏仍可持有锁, 不再被杀; 首次
  /// 解锁前不可读, 安全性不低于默认等级。只改属性不碰内容,
  /// 失败逐个跳过不阻断启动。
  static func applyUntilFirstUserAuthenticationProtection(roots: [URL]) {
    let fm = FileManager.default
    let attrs: [FileAttributeKey: Any] = [
      .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
    ]
    for root in roots {
      guard fm.fileExists(atPath: root.path) else { continue }
      try? fm.setAttributes(attrs, ofItemAtPath: root.path)
      guard let enumerator = fm.enumerator(
        at: root, includingPropertiesForKeys: nil,
        options: []) else { continue }
      for case let url as URL in enumerator {
        try? fm.setAttributes(attrs, ofItemAtPath: url.path)
      }
    }
  }

  /// 拷贝文件夹
  /// override: 当目标文件夹存在时，是否覆盖
  /// src: 拷贝源 URL
  /// dst: 拷贝地址 URL
  static func copyDirectory(override: Bool = false, src: URL, dst: URL) throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: dst.path) {
      if override {
        try fm.removeItem(atPath: dst.path)
      } else {
        return
      }
    }

    if !fm.fileExists(atPath: dst.deletingLastPathComponent().path) {
      try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    try fm.copyItem(at: src, to: dst)
  }

  /// 增量复制
  /// 增量是指文件名相同且内容相同的文件会跳过，如果是目录，则会比较目录下的内容
  /// filterRegex: 正则表达式，用来过滤复制的文件，true: 需要过滤
  /// filterMatchBreak: 匹配后是否跳过 true 表示跳过匹配文件, 只拷贝非匹配的文件 false 表示只拷贝匹配文件
  static func incrementalCopy(
    src: URL,
    dst: URL,
    filterRegex: [String] = [],
    filterMatchBreak: Bool = true,
    override: Bool = true
  ) throws {
    let fm = FileManager.default
    // 递归获取全部文件
    guard let srcFiles = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
    guard let dstFiles = fm.enumerator(at: dst, includingPropertiesForKeys: [.isDirectoryKey]) else { return }

    let dstFilesMapping = dstFiles.allObjects.compactMap { $0 as? URL }.reduce(into: [String: URL]()) { $0[$1.path.replacingOccurrences(of: dst.path, with: "")] = $1 }
    let srcPrefix = src.path

    while let file = srcFiles.nextObject() as? URL {
      // 正则过滤: true 表示正则匹配成功，false 表示没有匹配正则
      let match = !(filterRegex.first(where: { file.path.isMatch(regex: $0) }) ?? "").isEmpty

      // 匹配且需要跳过匹配项, 这是过滤的默认行为
      if match, filterMatchBreak {
        Logger.statistics.debug("filter filterRegex: \(filterRegex), filterMatchBreak: \(filterMatchBreak), file: \(file.path)")
        continue
      }

      // 不匹配且设置了不跳过匹配项，这是反向过滤行为，即只copy匹配过滤项文件
      if !filterRegex.isEmpty, !match, !filterMatchBreak {
        Logger.statistics.debug("filter filterRegex: \(filterRegex), match: \(match), filterMatchBreak: \(filterMatchBreak), file: \(file.path)")
        continue
      }

      let isDirectory = (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
      let relativePath = file.path.hasPrefix(srcPrefix) ? file.path.replacingOccurrences(of: srcPrefix, with: "") : file.path.replacingOccurrences(of: "/private" + srcPrefix, with: "")

      let dstFile = dstFilesMapping[relativePath] ?? dst.appendingPathComponent(relativePath, isDirectory: isDirectory)

      if fm.fileExists(atPath: dstFile.path) {
        // 目录不比较内容
        if isDirectory {
          continue
        }

        if fm.contentsEqual(atPath: file.path, andPath: dstFile.path) {
          continue // 文件已存在, 且内容相同，跳过
        }

        if override {
          try fm.removeItem(at: dstFile)
        }
      }

      if !fm.fileExists(atPath: dstFile.deletingLastPathComponent().path) {
        try FileManager.createDirectory(dst: dstFile.deletingLastPathComponent())
      }

      if isDirectory {
        try FileManager.createDirectory(dst: dstFile)
        continue
      }

      Logger.statistics.debug("incrementalCopy copy file: \(file.path) dst: \(dstFile.path)")
      try fm.copyItem(at: file, to: dstFile)
    }
  }
}

// MARK: zip/unzip

/// 添加 zip/unzip 逻辑
public extension FileManager {
  func unzip(_ data: Data, dst: URL) async throws {
    let tempZipURL = temporaryDirectory.appendingPathComponent("temp.zip")
    if fileExists(atPath: tempZipURL.path) {
      try removeItem(at: tempZipURL)
    }
    createFile(atPath: tempZipURL.path, contents: data)
    try await unzip(tempZipURL, dst: dst)
  }

  // 返回值
  // Bool 处理是否成功
  // Error: 处理失败的Error
  func unzip(_ zipURL: URL, dst: URL) async throws {
    var tempURL = zipURL

    // 检测是否为iCloudURL, 需要特殊处理
    if zipURL.path.contains("com~apple~CloudDocs") || zipURL.path.contains("iCloud~dev~fuxiao~app~hamsterapp") {
      // iCloud中的URL须添加安全访问资源语句，否则会异常：Operation not permitted
      // startAccessingSecurityScopedResource与stopAccessingSecurityScopedResource必须成对出现
      if !zipURL.startAccessingSecurityScopedResource() {
        throw "Zip文件读取权限受限"
      }

      let tempPath = temporaryDirectory.appendingPathComponent(zipURL.lastPathComponent)

      // 临时文件如果存在需要先删除
      if fileExists(atPath: tempPath.path) {
        try removeItem(at: tempPath)
      }

      try copyItem(atPath: zipURL.path, toPath: tempPath.path)

      // 停止读取url文件
      zipURL.stopAccessingSecurityScopedResource()

      tempURL = tempPath
    }

    // 读取ZIP内容
    guard let archive = Archive(url: tempURL, accessMode: .read) else {
      throw "读取Zip文件异常"
    }

    // 解压缩文件，已存在文件先删除在解压
    for entry in archive {
      let destinationEntryURL = dst.appendingPathComponent(entry.path)
      if fileExists(atPath: destinationEntryURL.path) {
        try removeItem(at: destinationEntryURL)
      }
      _ = try archive.extract(entry, to: destinationEntryURL, skipCRC32: true)
    }

    // 不在判断是否包含 schema 文件
    // 查找解压的文件夹里有没有名字包含schema.yaml 的文件
    // guard let _ = archive.filter({ $0.path.contains("schema.yaml") }).first else {
    //  throw "Zip文件未包含输入方案文件"
    // }

    // 解压前先删除原Rime目录
    // try removeItem(at: dst)
    // try unzipItem(at: tempURL, to: dst)
  }
}

// MARK: rime tempBackup

public extension FileManager {
  static var tempBackupDirectory: URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("HamsterBackup")
  }

  static var tempSharedSupportDirectory: URL {
    tempBackupDirectory.appendingPathComponent("RIME").appendingPathComponent(HamsterConstants.rimeSharedSupportPathName)
  }

  static var tempUserDataDirectory: URL {
    tempBackupDirectory.appendingPathComponent("RIME").appendingPathComponent(HamsterConstants.rimeUserPathName)
  }

  static var tempAppConfigurationYaml: URL {
    tempBackupDirectory.appendingPathComponent("hamster.yaml")
  }

  static var tempSwipePlist: URL {
    tempBackupDirectory.appendingPathComponent("swipe.plist")
  }
}

// MARK: SHA256

public extension FileManager {
  /// 计算文件 SHA256 的值
  func sha256(filePath path: String) -> String {
    guard let fileHandle = FileHandle(forReadingAtPath: path) else { return "" }
    defer { fileHandle.closeFile() }

    var context = CC_SHA256_CTX()
    CC_SHA256_Init(&context)

    let bufferSize = 1024 * 1024
    while autoreleasepool(invoking: {
      let data = fileHandle.readData(ofLength: bufferSize)
      if !data.isEmpty {
        data.withUnsafeBytes { ptr in
          _ = CC_SHA256_Update(&context, ptr.baseAddress, CC_LONG(data.count))
        }
        return true
      } else {
        return false
      }
    }) {}

    var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    CC_SHA256_Final(&hash, &context)

    return hash.map { String(format: "%02hhx", $0) }.joined()
  }
}

// MARK: 应用内文件路径及操作

public extension FileManager {
  // AppGroup共享目录
  // 注意：AppGroup已变为Keyboard复制方案使用的中转站
  // App内部使用位置在 Document 和 iCloud 下
  static var shareURL: URL {
    FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: HamsterConstants.appGroupName)!
      .appendingPathComponent("InputSchema")
  }

  static var sandboxDirectory: URL {
    try! FileManager.default
      .url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
  }

  // AppGroup共享下: SharedSupport目录
  static var appGroupSharedSupportDirectoryURL: URL {
    shareURL.appendingPathComponent(
      HamsterConstants.rimeSharedSupportPathName, isDirectory: true
    )
  }

  // AppGroup共享下: userData目录
  static var appGroupUserDataDirectoryURL: URL {
    shareURL.appendingPathComponent(
      HamsterConstants.rimeUserPathName, isDirectory: true
    )
  }

  // 沙盒 Document 目录下备份目录
  static var appGroupBackupDirectory: URL {
    shareURL.appendingPathComponent("backups", isDirectory: true)
  }

  // AppGroup共享下：userData目录下: default.custom.yaml文件路径
  static var appGroupUserDataDefaultCustomYaml: URL {
    appGroupUserDataDirectoryURL.appendingPathComponent("default.custom.yaml")
  }

  // Sandbox下：userData目录下: default.custom.yaml文件路径
  static var sandboxUserDataDefaultCustomYaml: URL {
    sandboxUserDataDirectory.appendingPathComponent("default.custom.yaml")
  }

  // AppGroup共享下：userData目录下: installation.yaml文件路径
  static var appGroupInstallationYaml: URL {
    appGroupUserDataDirectoryURL.appendingPathComponent("installation.yaml")
  }

  // Sandbox下：userData目录下: installation.yaml文件路径
  static var sandboxInstallationYaml: URL {
    sandboxUserDataDirectory.appendingPathComponent("installation.yaml")
  }

  /// Sandbox/SharedSupport/hamster.yaml 文件
  static var hamsterConfigFileOnSandboxSharedSupport: URL {
    sandboxSharedSupportDirectory.appendingPathComponent("hamster.yaml")
  }

  /// Sandbox/Rime/hamster.yaml 文件
  static var hamsterConfigFileOnUserData: URL {
    sandboxUserDataDirectory.appendingPathComponent("hamster.yaml")
  }

  /// Sandbox/Rime/hamster.custom.yaml 文件
  static var hamsterPatchConfigFileOnUserData: URL {
    sandboxUserDataDirectory.appendingPathComponent("hamster.custom.yaml")
  }

  /// Sandbox/Rime/hamster.app.yaml 文件
  /// 用于存储应用配置
  /// 注意：此文件已废弃，应用操作产生的配置存储在 UserDefaults 中
  static var hamsterAppConfigFileOnUserData: URL {
    sandboxUserDataDirectory.appendingPathComponent("hamster.app.yaml")
  }

  /// Sandbox/Rime/hamster.all.yaml 文件
  static var hamsterAllConfigFileOnUserData: URL {
    sandboxUserDataDirectory.appendingPathComponent("hamster.all.yaml")
  }

  /// Sandbox/Rime/build/hamster.yaml 文件
  static var hamsterConfigFileOnBuild: URL {
    sandboxUserDataDirectory.appendingPathComponent("/build/hamster.yaml")
  }

  /// AppGroup/Rime/build/hamster.yaml 文件
  static var hamsterConfigFileOnAppGroupBuild: URL {
    appGroupUserDataDirectoryURL.appendingPathComponent("/build/hamster.yaml")
  }

  // 沙盒 Document 目录下 ShareSupport 目录
  static var sandboxSharedSupportDirectory: URL {
    sandboxDirectory
      .appendingPathComponent(HamsterConstants.rimeSharedSupportPathName, isDirectory: true)
  }

  // 沙盒 Document 目录下 userData 目录
  static var sandboxUserDataDirectory: URL {
    sandboxDirectory
      .appendingPathComponent(HamsterConstants.rimeUserPathName, isDirectory: true)
  }

  // 沙盒 Document 目录下备份目录
  static var sandboxBackupDirectory: URL {
    sandboxDirectory.appendingPathComponent("backups", isDirectory: true)
  }

  // 沙盒 Document 目录下日志目录
  static var sandboxRimeLogDirectory: URL {
    sandboxDirectory.appendingPathComponent("RIMELogger", isDirectory: true)
  }

  // 安装包ShareSupport资源目录
  static var appSharedSupportDirectory: URL {
    Bundle.main.bundleURL
      .appendingPathComponent(
        HamsterConstants.rimeSharedSupportPathName, isDirectory: true
      )
  }

  /// 初始 AppGroup 共享目录下SharedSupport目录资源
  static func initAppGroupSharedSupportDirectory(override: Bool = false) throws {
    try initSharedSupportDirectory(override: override, dst: appGroupSharedSupportDirectoryURL)
  }

  /// 初始沙盒目录下 SharedSupport 目录资源
  static func initSandboxSharedSupportDirectory(override: Bool = false) throws {
    try initSharedSupportDirectory(override: override, dst: sandboxSharedSupportDirectory)
  }

  // 初始化 SharedSupport 目录资源
  private static func initSharedSupportDirectory(override: Bool = false, dst: URL) throws {
    let fm = FileManager()
    if fm.fileExists(atPath: dst.path) {
      if override {
        try fm.removeItem(atPath: dst.path)
      } else {
        return
      }
    }

    if !fm.fileExists(atPath: dst.path) {
      try fm.createDirectory(at: dst, withIntermediateDirectories: true, attributes: nil)
    }

    let src = appSharedSupportDirectory.appendingPathComponent(HamsterConstants.inputSchemaZipFile)

    Logger.statistics.debug("unzip src: \(src), dst: \(dst)")

    // 解压缩输入方案zip文件
    try fm.unzipItem(at: src, to: dst)
  }

  // 初始化 AppGroup 共享目录下 UserData 目录资源
  static func initAppGroupUserDataDirectory(override: Bool = false) throws {
    try FileManager.createDirectory(
      override: override, dst: appGroupUserDataDirectoryURL
    )
  }

  // 初始化沙盒目录下 UserData 目录资源
  static func initSandboxUserDataDirectory(override: Bool = false, unzip: Bool = false) throws {
    try FileManager.createDirectory(
      override: override, dst: sandboxUserDataDirectory
    )

    if unzip {
      // CI 打包已把 rime-ice.zip (源词典文本) 从安装包去掉
      // (见 Tools/slim_ipa_payload.py), 重置/首次启动回退改解
      // 预部署包: 里面有编译好的 table/prism + 全部配置,
      // 部署器走 librime 的 source-less 路径复用 table.bin
      // (dict.yaml 源文件不在时不重编词典, prism 仍可由
      // table 的音节表重建), 不需要源词典。本地开发包若还
      // 带 rime-ice.zip 则优先用它, 行为与以前一致。
      let userDataZip = appSharedSupportDirectory.appendingPathComponent(HamsterConstants.userDataZipFile)
      let src = FileManager.default.fileExists(atPath: userDataZip.path)
        ? userDataZip
        : appSharedSupportDirectory.appendingPathComponent(HamsterConstants.prebuiltUserDataZipFile)

      // 解压缩输入方案zip文件
      try FileManager.default.unzipItem(at: src, to: sandboxUserDataDirectory)
    }
  }

  /// 首次启动安装 CI 预部署用户数据: 把安装包 SharedSupport 里的
  /// PrebuiltUserData.zip 解压到沙盒 + App Group 两个用户数据
  /// 目录, 并校验两套拼音方案的 prism 都在。成功返回 true;
  /// 包缺失/解压失败/prism 缺失返回 false, 调用方回退后台部署
  /// (不阻断 UI)。只供首次启动调用——override 解压会整目录
  /// 替换, 已有学习数据的设备绝不能走这里。
  static func installPrebuiltUserData() -> Bool {
    let src = appSharedSupportDirectory.appendingPathComponent(HamsterConstants.prebuiltUserDataZipFile)
    guard FileManager.default.fileExists(atPath: src.path) else {
      Logger.statistics.warning("prebuilt user data zip missing, fall back to deployment")
      return false
    }
    do {
      for dst in [sandboxUserDataDirectory, appGroupUserDataDirectoryURL] {
        try FileManager.createDirectory(override: true, dst: dst)
        try FileManager.default.unzipItem(at: src, to: dst)
        // 引擎真正读的是 build/ 下的部署产物 (librime
        // staging_dir = user_data_dir/build, table/prism/
        // reverse 都从那里解析); 顶层同名 .bin 只是 CI 以前
        // 拷的副本, 打包瘦身已去掉, 校验也改查 build/
        // (顶层 prism 仍认, 兼容旧包)。table.bin 是词典
        // 本体, 缺了键盘零候选, 一并校验。
        for schemaId in [QiziLayoutSchema.rimeIce.schemaId, QiziLayoutSchema.t9.schemaId] {
          let prism = dst.appendingPathComponent("build/\(schemaId).prism.bin")
          let topPrism = dst.appendingPathComponent("\(schemaId).prism.bin")
          guard FileManager.default.fileExists(atPath: prism.path)
            || FileManager.default.fileExists(atPath: topPrism.path) else {
            Logger.statistics.error("prebuilt user data missing prism \(prism.path)")
            return false
          }
        }
        let table = dst.appendingPathComponent("build/\(QiziLayoutSchema.rimeIce.schemaId).table.bin")
        guard FileManager.default.fileExists(atPath: table.path) else {
          Logger.statistics.error("prebuilt user data missing table \(table.path)")
          return false
        }
      }
      Logger.statistics.info("prebuilt user data installed (sandbox + app group)")
      return true
    } catch {
      Logger.statistics.error("install prebuilt user data error: \(error.localizedDescription)")
      return false
    }
  }

  /// 初始化沙盒目录下 Backup 目录
  static func initSandboxBackupDirectory(override: Bool = false) throws {
    try FileManager.createDirectory(
      override: override, dst: sandboxBackupDirectory
    )
  }

  // 同步 AppGroup 共享目录下SharedSupport目录至沙盒目录
  static func syncAppGroupSharedSupportDirectoryToSandbox(override: Bool = false) throws {
    Logger.statistics.info("rime syncAppGroupSharedSupportDirectory: override \(override)")
    try FileManager.copyDirectory(override: override, src: appGroupSharedSupportDirectoryURL, dst: sandboxSharedSupportDirectory)
  }

  // 同步 AppGroup 共享目录下 UserData 目录至沙盒目录
  static func syncAppGroupUserDataDirectoryToSandbox(override: Bool = false) throws {
    Logger.statistics.info("rime syncAppGroupUserDataDirectory: override \(override)")
    try FileManager.copyDirectory(override: override, src: appGroupUserDataDirectoryURL, dst: sandboxUserDataDirectory)
  }

  /// 删除目标目录里源目录没有的陈旧文件 (只删文件, 永不删目录)。
  /// 用途: 沙盒 -> App Group 同步要保持“镜像”语义——删掉已从沙盒移除的
  /// 旧文件 (如被删的自定义方案), 但绝不能像 copyDirectory(override: true)
  /// 那样整个删掉目标目录: 键盘进程正开着 App Group 里的 LevelDB 文件,
  /// 目录一删, 打开的文件变成已删除 inode, 之后的学习写进黑洞、重启后
  /// 丢失 (第 13 轮第 4 项)。
  /// 安全阀: 源目录或目标目录不存在时什么都不删; 只删文件, 目录 (含删空
  /// 后剩下的空目录) 一律保留; 相对路径按“去掉各自根目录前缀”对齐, 与
  /// incrementalCopy 的算法一致。
  /// preserveUserDB: 为 true 时, 名字含 ".userdb" 的文件一律保留 (第 14 轮
  /// 第 1 项: 部署/同步永不删 App Group 里的学习库, 哪怕沙盒里没有它)。
  private static func removeStaleFiles(src: URL, dst: URL, preserveUserDB: Bool = false) throws {
    let fm = FileManager.default
    guard fm.fileExists(atPath: src.path), fm.fileExists(atPath: dst.path) else { return }
    guard let srcFiles = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey]),
          let dstFiles = fm.enumerator(at: dst, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
    let srcPrefix = src.path
    var srcPaths = Set<String>()
    while let file = srcFiles.nextObject() as? URL {
      // 与 incrementalCopy 同款相对路径算法 (含 /private 前缀回退),
      // 两边算出来的 key 必须对齐, 否则会把目标文件误判为陈旧文件删掉。
      let relativePath = file.path.hasPrefix(srcPrefix) ? file.path.replacingOccurrences(of: srcPrefix, with: "") : file.path.replacingOccurrences(of: "/private" + srcPrefix, with: "")
      srcPaths.insert(relativePath)
    }
    let dstPrefix = dst.path
    var removedCount = 0
    while let file = dstFiles.nextObject() as? URL {
      let isDirectory = (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
      if isDirectory { continue }
      if preserveUserDB, file.path.contains(".userdb") { continue }
      let relativePath = file.path.hasPrefix(dstPrefix) ? file.path.replacingOccurrences(of: dstPrefix, with: "") : file.path.replacingOccurrences(of: "/private" + dstPrefix, with: "")
      if !srcPaths.contains(relativePath) {
        Logger.statistics.debug("removeStaleFiles remove stale file: \(file.path)")
        try fm.removeItem(at: file)
        removedCount += 1
      }
    }
    if removedCount > 0 {
      Logger.statistics.info("removeStaleFiles removed \(removedCount) stale files from \(dst.path)")
    }
  }

  // 同步 Sandbox 目录下 SharedSupport 目录至 AppGroup 目录
  // 注意 (第 13 轮第 4 项): 不再用 copyDirectory(override: true)——它会
  // 整个删掉 App Group 目录再拷回; 键盘进程若正开着里面的文件, 打开的
  // 文件会变成已删除 inode, 之后的学习写进黑洞、重启后丢失。
  // 现在是增量拷回: 先建好目标目录 (incrementalCopy 在目标不存在时会
  // 静默返回, 不能省这一步), 再只覆盖内容不同的文件, 最后删掉目标里
  // 多余的陈旧文件 (只删文件, 永不删目录)——“镜像”语义不变。
  static func syncSandboxSharedSupportDirectoryToAppGroup() throws {
    Logger.statistics.info("rime syncSandboxSharedSupportDirectoryToApGroup")
    try FileManager.createDirectory(override: false, dst: appGroupSharedSupportDirectoryURL)
    try FileManager.incrementalCopy(src: sandboxSharedSupportDirectory, dst: appGroupSharedSupportDirectoryURL)
    try FileManager.removeStaleFiles(src: sandboxSharedSupportDirectory, dst: appGroupSharedSupportDirectoryURL)
  }

  // 同步 Sandbox 目录下 UserData 目录至 AppGroup 目录
  // (第 13 轮第 4 项, 语义同上: 增量拷回 + 只删文件的陈旧清理, 永不删目录。)
  // (第 14 轮第 1 项: 默认 includeUserDB = false——部署/同步永不把沙盒里
  // 的 *.userdb 拷回 App Group, 也永不把 App Group 里 *.userdb 当陈旧文
  // 件删掉。根因: 沙盒那份 userdb 是上次部署的快照; 部署时键盘进程可能
  // 正开着 App Group 的 userdb, 拷回会替换它正在写的文件, 学习写进已删
  // 除 inode、重启后丢失; 且部署后在旧键盘进程里学到的新词也会被下一轮
  // 拷回的陈旧快照覆盖。App Group 的 userdb 是唯一的学习真相来源, 沙盒
  // 到 App Group 的方向永远不碰它; 反方向 (App Group -> 沙盒) 的拷回
  // 不受影响。显式重置 (restRime) 才传 includeUserDB = true, 保留“重置
  // 清空学习”的语义。)
  static func syncSandboxUserDataDirectoryToAppGroup(includeUserDB: Bool = false) throws {
    Logger.statistics.info("rime syncSandboxUserDataDirectoryToApGroup includeUserDB: \(includeUserDB)")
    try FileManager.createDirectory(override: false, dst: appGroupUserDataDirectoryURL)
    if includeUserDB {
      try FileManager.incrementalCopy(src: sandboxUserDataDirectory, dst: appGroupUserDataDirectoryURL)
      try FileManager.removeStaleFiles(src: sandboxUserDataDirectory, dst: appGroupUserDataDirectoryURL)
    } else {
      // 只过滤 LevelDB 目录本身及其内容 (.userdb/…), 不过滤
      // 同步导出的文本快照 (.userdb.txt): 快照是个人词库的
      // 记忆词镜像, 要同步到 App Group, 旧正则 "[.]userdb"
      // 把它一起挡了 (build-100 快照链问题之一)。
      try FileManager.incrementalCopy(src: sandboxUserDataDirectory, dst: appGroupUserDataDirectoryURL, filterRegex: ["[.]userdb(/|$)"], filterMatchBreak: true)
      try FileManager.removeStaleFiles(src: sandboxUserDataDirectory, dst: appGroupUserDataDirectoryURL, preserveUserDB: true)
    }
  }

  /// 拷贝 Sandbox 下 SharedSupport 目录至 AppGroup 下 SharedSupport 目录
  static func copySandboxSharedSupportDirectoryToAppGroup(_ filterRegex: [String] = [], filterMatchBreak: Bool = true) throws {
    Logger.statistics.info("rime copySandboxSharedSupportDirectoryToAppGroupSharedSupportDirectory: fileRegex \(filterRegex)")
    try FileManager.incrementalCopy(src: sandboxSharedSupportDirectory, dst: appGroupSharedSupportDirectoryURL, filterRegex: filterRegex, filterMatchBreak: filterMatchBreak)
  }

  /// 拷贝 Sandbox 下 UserData 目录至 AppGroup 下 UserData 目录
  static func copySandboxUserDataDirectoryToAppGroup(_ filterRegex: [String] = [], filterMatchBreak: Bool = true) throws {
    Logger.statistics.info("rime copySandboxUserDataDirectoryToAppGroupUserDirectory: filterRegex \(filterRegex)")
    try FileManager.incrementalCopy(src: sandboxUserDataDirectory, dst: appGroupUserDataDirectoryURL, filterRegex: filterRegex, filterMatchBreak: filterMatchBreak)
  }

  /// 拷贝 Sandbox 下 SharedSupport 目录至 AppGroup 下 SharedSupport 目录
  static func copySandboxSharedSupportDirectoryToAppleCloud(_ filterRegex: [String] = [], filterMatchBreak: Bool = true) throws {
    Logger.statistics.info("rime copySandboxSharedSupportDirectoryToAppleCloud: fileRegex \(filterRegex)")
    try FileManager.incrementalCopy(src: sandboxSharedSupportDirectory, dst: URL.iCloudSharedSupportURL, filterRegex: filterRegex, filterMatchBreak: filterMatchBreak)
  }

  /// 拷贝 Sandbox 下 UserData 目录至 AppGroup 下 UserData 目录
  static func copySandboxUserDataDirectoryToAppleCloud(_ filterRegex: [String] = [], filterMatchBreak: Bool = true) throws {
    Logger.statistics.info("rime copySandboxUserDataDirectoryToAppleCloud: filterRegex \(filterRegex)")
    try FileManager.incrementalCopy(src: sandboxUserDataDirectory, dst: URL.iCloudUserDataURL, filterRegex: filterRegex, filterMatchBreak: filterMatchBreak)
  }

  /// 拷贝 iCloud 下 SharedSupport 目录至 Sandbox 下 SharedSupport 目录
  static func copyAppleCloudSharedSupportDirectoryToSandbox(_ filterRegex: [String] = []) throws {
    Logger.statistics.info("rime copyAppleCloudSharedSupportDirectoryToSandboxSharedSupportDirectory")
    try FileManager.incrementalCopy(src: URL.iCloudSharedSupportURL, dst: sandboxSharedSupportDirectory, filterRegex: filterRegex)
  }

  /// 拷贝 iCloud 下 UserData 目录至 Sandbox 下 UserData 目录
  static func copyAppleCloudUserDataDirectoryToSandbox(_ filterRegex: [String] = []) throws {
    Logger.statistics.info("rime copyAppleCloudUserDataDirectoryToSandboxUserDirectory:")
    try FileManager.incrementalCopy(src: URL.iCloudUserDataURL, dst: sandboxUserDataDirectory, filterRegex: filterRegex)
  }

  /// 拷贝 iCloud 下 SharedSupport 目录至 AppGroup 下 SharedSupport 目录
  static func copyAppleCloudSharedSupportDirectoryToAppGroup(_ filterRegex: [String] = []) throws {
    Logger.statistics.info("rime copyAppleCloudSharedSupportDirectoryToAppGroupSharedSupportDirectory")
    try FileManager.incrementalCopy(src: URL.iCloudSharedSupportURL, dst: appGroupSharedSupportDirectoryURL, filterRegex: filterRegex)
  }

  /// 拷贝 iCloud 下 UserData 目录至 AppGroup 下 UserData 目录
  static func copyAppleCloudUserDataDirectoryToAppGroup(_ filterRegex: [String] = []) throws {
    Logger.statistics.info("rime copyAppleCloudUserDataDirectoryToAppGroupUserDirectory:")
    try FileManager.incrementalCopy(src: URL.iCloudUserDataURL, dst: appGroupUserDataDirectoryURL, filterRegex: filterRegex)
  }

  /// 拷贝 AppGroup 下 SharedSupport 目录至 iCloud 下 SharedSupport 目录
  static func copyAppGroupSharedSupportDirectoryToAppleCloud(_ filterRegex: [String] = [], filterMatchBreak: Bool = true) throws {
    Logger.statistics.info("rime copyAppGroupSharedSupportDirectoryToAppleCloudSharedSupportDirectory")
    try FileManager.incrementalCopy(src: appGroupSharedSupportDirectoryURL, dst: URL.iCloudSharedSupportURL, filterRegex: filterRegex, filterMatchBreak: filterMatchBreak)
  }

  /// 拷贝 AppGroup 下 UserData 目录至 iCloud 下 UserData 目录
  static func copyAppGroupUserDirectoryToAppleCloud(_ filterRegex: [String] = [], filterMatchBreak: Bool = true) throws {
    Logger.statistics.info("rime copyAppGroupUserDirectoryToAppleCloudUserDataDirectory:")
    try FileManager.incrementalCopy(src: appGroupUserDataDirectoryURL, dst: URL.iCloudUserDataURL, filterRegex: filterRegex, filterMatchBreak: filterMatchBreak)
  }

  /// 拷贝 AppGroup 下 SharedSupport 目录至 sandbox 下 SharedSupport 目录
  static func copyAppGroupSharedSupportDirectoryToSandbox(_ filterRegex: [String] = [], filterMatchBreak: Bool = true, override: Bool = true) throws {
    Logger.statistics.info("rime copyAppGroupSharedSupportDirectoryToAppleCloudSharedSupportDirectory")
    try FileManager.incrementalCopy(src: appGroupSharedSupportDirectoryURL, dst: sandboxSharedSupportDirectory, filterRegex: filterRegex, filterMatchBreak: filterMatchBreak, override: override)
  }

  /// 拷贝 AppGroup 下 UserData 目录至 sandbox 下 UserData 目录
  static func copyAppGroupUserDirectoryToSandbox(_ filterRegex: [String] = [], filterMatchBreak: Bool = true, override: Bool = true) throws {
    Logger.statistics.info("rime copyAppGroupUserDirectoryToAppleCloudUserDataDirectory:")
    try FileManager.incrementalCopy(src: appGroupUserDataDirectoryURL, dst: sandboxUserDataDirectory, filterRegex: filterRegex, filterMatchBreak: filterMatchBreak, override: override)
  }

  /// 拷贝 AppGroup 下词库文件
  static func copyAppGroupUserDict(_ regex: [String] = []) throws {
    // TODO: 将AppGroup下词库文件copy至应用目录
    // 只copy用户词库文件
    // let regex = ["^.*[.]userdb.*$", "^.*[.]txt$"]
    // let regex = ["^.*[.]userdb.*$"]
    try copyAppGroupSharedSupportDirectoryToSandbox(regex, filterMatchBreak: false)
    try copyAppGroupUserDirectoryToSandbox(regex, filterMatchBreak: false)
  }
}
