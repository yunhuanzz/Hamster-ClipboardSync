//
//  RimeViewModel.swift
//  Hamster
//
//  Created by morse on 2023/6/15.
//

import Foundation
import HamsterKeyboardKit
import HamsterKit
import OSLog
import ProgressHUD

/// 内部引擎通道 (build-100 PART B: 设置页已无 RIME 页/部署按钮/
/// 日志/重置入口; 这里只留内部 deploy/sync, 供首次启动、个人词库
/// 刷新与 App 快捷指令调用, 自动生效由引擎侧触发)。
public class RimeViewModel {
  public let rimeContext: RimeContext

  /// 部署/同步互斥: 自动触发 (切布局/记忆词页/首次启动回退)
  /// 与手动部署不能并发跑同一引擎。已在跑时新的自动触发直接
  /// 跳过 (部署收尾的绑定自愈 + 下次触发会补上)。
  /// 候选质量评测 (CandidateQualityRunner) 同样读此标志,
  /// 部署/同步也反过来避开评测, 三者不抢同一引擎。
  var isDeployOrSyncRunning = false

  private lazy var stdoutHandle = FileHandle.standardOutput
  private lazy var readStderrPipe: Pipe = {
    let pipe = Pipe()
    setvbuf(stderr, nil, _IONBF, 0)
    dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
    return pipe
  }()

  deinit {
    try? stdoutHandle.close()
  }

  init(rimeContext: RimeContext) {
    self.rimeContext = rimeContext
  }
}

public extension RimeViewModel {
  /// RIME 日志记录
  private func rimeLogger() -> (FileHandle?, URL) {
    let fileName = DateFormatter.tempFileNameStyle.string(from: Date()) + ".log"
    let loggerDirectory = FileManager.sandboxRimeLogDirectory

    try? FileManager.createDirectory(override: false, dst: loggerDirectory)

    // 日志文件最多保存 10 个，排序删除最早的文件
    if let urls = try? FileManager.default.contentsOfDirectory(
      at: loggerDirectory,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ), urls.count >= 10, let url = urls.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).last {
      try? FileManager.default.removeItem(at: url)
    }

    // 创建日志文件
    let filePath = loggerDirectory.appendingPathComponent(fileName)
    FileManager.default.createFile(atPath: filePath.path, contents: nil)
    let fileHandle = try? FileHandle(forWritingTo: filePath)

    // listening on the readabilityHandler
    readStderrPipe.fileHandleForReading.readabilityHandler = { [unowned self] handle in
      let data = handle.availableData
      try? fileHandle?.write(contentsOf: data)
      try? stdoutHandle.write(contentsOf: data)
    }

    return (fileHandle, filePath)
  }

  /// 关闭 RIME Logger 日志
  private func closeRimeLogger(_ fileHandle: FileHandle?) {
    readStderrPipe.fileHandleForReading.readabilityHandler = { [unowned self] handle in
      let data = handle.availableData
      try? stdoutHandle.write(contentsOf: data)
    }
    try? fileHandle?.close()
  }

  /// 检测 RIME Logger 日志是否存在异常
  func checkRimeLogger(_ fileURL: URL) async {
    var errorLines = [String]()
    guard let fileHandle = try? FileHandle(forReadingFrom: fileURL) else { return }
    guard let data = try? fileHandle.readToEnd() else { return }
    guard let str = String(data: data, encoding: .utf8) else { return }
    let lines = str.split(separator: "\n").map { String($0) }
    for (index, line) in lines.enumerated() {
      if line.isMatch(regex: ".*[1-9] failure.*") {
        errorLines.append("\(index + 1)")
      }
    }
    try? fileHandle.close()

    if !errorLines.isEmpty {
      Logger.statistics.error("engine deploy failures in \(fileURL.lastPathComponent) lines \(errorLines.joined(separator: ","))")
    }
  }

  /// 内部部署 (无 UI 入口)。silent=true 时不弹 HUD, 供自动
  /// 触发 (切布局补 prism、首次启动回退、示例词清理) 后台跑,
  /// 用户不等待、不被打扰; 失败只记日志。
  func rimeDeploy(silent: Bool = false) async {
    guard !isDeployOrSyncRunning,
      !CandidateQualityRunner.isRunning else {
      Logger.statistics.info("rime deploy/sync already running, skip")
      return
    }
    isDeployOrSyncRunning = true
    defer { isDeployOrSyncRunning = false }
    let (fileHandle, filePath) = rimeLogger()
    if !silent {
      await ProgressHUD.animate("正在更新词库，请稍候……", AnimationType.circleRotateChase, interaction: false)
    }
    var hamsterConfiguration = HamsterAppDependencyContainer.shared.configuration
    do {
      try rimeContext.deployment(configuration: &hamsterConfiguration)
      await checkRimeLogger(filePath)
      HamsterAppDependencyContainer.shared.configuration = hamsterConfiguration
      if !silent {
        await ProgressHUD.success("已生效", interaction: false, delay: 1.5)
      }
    } catch {
      Logger.statistics.error("rime deploy error: \(error)")
      if !silent {
        await ProgressHUD.failed(error, interaction: false, delay: 5)
      }
    }
    closeRimeLogger(fileHandle)
  }

  /// 内部同步 (无 UI 入口)。silent=true 时不弹 HUD, 供记忆词页
  /// 出现时后台重新导出 userdb 快照 (自动刷新, 无手动按钮)。
  func rimeSync(silent: Bool = false) async {
    guard !isDeployOrSyncRunning,
      !CandidateQualityRunner.isRunning else {
      Logger.statistics.info("rime deploy/sync already running, skip")
      return
    }
    isDeployOrSyncRunning = true
    defer { isDeployOrSyncRunning = false }
    let (fileHandle, filePath) = rimeLogger()
    do {
      if !silent {
        await ProgressHUD.animate("正在刷新，请稍候……", interaction: false)
      }

      let hamsterConfiguration = HamsterAppDependencyContainer.shared.configuration

      // 先打开iCloud地址，防止Crash
      _ = URL.iCloudDocumentURL

      // 增加同步路径检测（sync_dir），检测是否有权限写入。
      if let syncDir = FileManager.sandboxInstallationYaml.getSyncPath() {
        if !FileManager.default.fileExists(atPath: syncDir) {
          do {
            try FileManager.default.createDirectory(atPath: syncDir, withIntermediateDirectories: true)
          } catch {
            throw "同步地址无写入权限：\(syncDir)"
          }
        } else {
          if !FileManager.default.isWritableFile(atPath: syncDir) {
            throw "同步地址无写入权限：\(syncDir)"
          }
        }
      }

      try rimeContext.syncRime(configuration: hamsterConfiguration)
      await checkRimeLogger(filePath)
      if !silent {
        await ProgressHUD.success("刷新成功", interaction: false, delay: 1.5)
      }
    } catch {
      Logger.statistics.error("rime sync error: \(error)")
      if !silent {
        await ProgressHUD.failed("同步失败:\(error.localizedDescription)", interaction: false, delay: 3)
      }
    }
    closeRimeLogger(fileHandle)
  }

}
