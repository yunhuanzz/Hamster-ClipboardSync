//
//  QiziLayoutSchema.swift
//  HamsterKit
//
//  栖字布局 -> 输入方案绑定 (build-100 反馈 PART C 第 1 项)。
//
//  根因: 布局 (打字与拼音 9/26 picker / 键盘内切换) 与 Rime 方案
//  以前是两套独立选择。首次启动把 selectSchemas/currentSchema 写死
//  成 [雾凇拼音], 设置页选了中文九键布局也只改 useKeyboardType,
//  方案仍是 rime_ice——九宫格发的数字喂给 26 键方案, 只能出数字,
//  必须再去「输入方案设置」亲手勾中文九键才出拼音。输入方案 UI
//  删除后这条路更不能存在。
//
//  现在布局是唯一事实来源:
//    中文九键布局 -> t9 (中文九键)
//    中文 26 键布局 -> rime_ice (雾凇拼音)
//  两套方案永远都在 selectSchemas 里 (部署 schema_list 也一直
//  编译全部方案, 见 RimeContext.deployment 的补齐逻辑), 切布局
//  只切 currentSchema, 不需要用户再选方案。调用点:
//  - 设置页布局 picker (KeyboardSettingsViewModel.useKeyboardType)
//  - 键盘启动 + 键盘内切布局 (RimeContext.applyLayoutSchema)
//  - 首次启动 / 重置 / 每次部署收尾 (自愈旧的写死值)
//

import Foundation
import os

public enum QiziLayoutSchema {
  /// 中文 26 键方案 (雾凇拼音)。
  public static let rimeIce = RimeSchema(schemaId: "rime_ice", schemaName: "雾凇拼音")
  /// 中文九键方案。
  public static let t9 = RimeSchema(schemaId: "t9", schemaName: "中文九键")
  /// 两套内置拼音方案, 开箱都可用。
  public static let bundled: [RimeSchema] = [rimeIce, t9]

  /// 布局对应的方案。
  public static func schema(isNineGrid: Bool) -> RimeSchema {
    isNineGrid ? t9 : rimeIce
  }

  /// 配置里的 useKeyboardType 字符串是不是九宫格。
  /// yaml 值见 KeyboardType.yamlString: "chineseNineGrid" / "chinese"。
  /// nil/其它 (自定义键盘等) 按 26 键处理——自定义布局不参与绑定,
  /// 调用方应先判断是不是中文主布局再调 apply。
  public static func isNineGrid(useKeyboardType: String?) -> Bool {
    useKeyboardType == "chineseNineGrid"
  }

  /// 当前生效布局是不是九宫格: 键盘内切换留下的覆盖值优先,
  /// 其次配置 useKeyboardType (与 KeyboardContext 初始类型同口径)。
  public static func effectiveIsNineGrid(useKeyboardType: String?) -> Bool {
    if let saved = UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid {
      return saved
    }
    return isNineGrid(useKeyboardType: useKeyboardType)
  }

  /// 把绑定写进共享 UserDefaults: selectSchemas 并入两套内置方案
  /// (保留用户导入的其它方案), currentSchema 切到布局对应方案,
  /// latestSchema 记另一套。返回切到的方案。
  /// 只写 defaults, 不碰引擎——键盘进程里切引擎走
  /// RimeContext.applyLayoutSchema (它会调这里再 setSchema)。
  @discardableResult
  public static func applyToSharedDefaults(isNineGrid: Bool) -> RimeSchema {
    let target = schema(isNineGrid: isNineGrid)
    let other = schema(isNineGrid: !isNineGrid)
    var selected = UserDefaults.hamster.selectSchemas
    for bundledSchema in bundled where !selected.contains(bundledSchema) {
      selected.append(bundledSchema)
    }
    UserDefaults.hamster.selectSchemas = selected.sorted()
    UserDefaults.hamster.latestSchema = other
    UserDefaults.hamster.currentSchema = target
    Logger.statistics.info("layout schema binding: isNineGrid=\(isNineGrid) -> \(target.schemaId)")
    return target
  }

  /// 目标方案的 prism 是否已部署到 App Group (键盘实际读的那份)。
  /// 缺失时切布局需要一次隐藏的重新部署把 prism 编出来;
  /// 已存在时切方案是纯运行时动作, 不必部署。
  public static func isDeployed(isNineGrid: Bool) -> Bool {
    let prism = FileManager.appGroupUserDataDirectoryURL
      .appendingPathComponent("\(schema(isNineGrid: isNineGrid).schemaId).prism.bin")
    return FileManager.default.fileExists(atPath: prism.path)
  }
}
