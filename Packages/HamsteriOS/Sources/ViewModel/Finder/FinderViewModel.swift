//
//  File.swift
//
//
//  Created by morse on 2023/7/7.
//

import Combine
import Foundation
import HamsterKeyboardKit
import HamsterKit
import HamsterUIKit
import ProgressHUD
import UIKit

public enum FinderSegmentAction {
  case settings
  case appFiles
  case appGroupFiles
  case iCloudFiles
}

public class FinderViewModel: ObservableObject {
  // MARK: properties

  private var configuration: HamsterConfiguration {
    HamsterAppDependencyContainer.shared.configuration
  }

  public var segmentActionSubject = CurrentValueSubject<FinderSegmentAction, Never>(.settings)
  public var segmentActionPublished: AnyPublisher<FinderSegmentAction, Never> {
    segmentActionSubject.eraseToAnyPublisher()
  }

  public let presentTextEditorSubject = PassthroughSubject<URL, Never>()
  public var presentTextEditorPublished: AnyPublisher<URL, Never> {
    presentTextEditorSubject.eraseToAnyPublisher()
  }

  public var conformPublished: AnyPublisher<Conform, Never> {
    conformSubject.eraseToAnyPublisher()
  }

  private let conformSubject = PassthroughSubject<Conform, Never>()

  public var enableAppleCloud: Bool {
    configuration.general?.enableAppleCloud ?? false
  }

  public var textEditorLineWrappingEnabled: Bool {
    get {
      HamsterAppDependencyContainer.shared.configuration.general?.textEditorLineWrappingEnabled ?? true
    }
    set {
      HamsterAppDependencyContainer.shared.configuration.general?.textEditorLineWrappingEnabled = newValue
      HamsterAppDependencyContainer.shared.applicationConfiguration.general?.textEditorLineWrappingEnabled = newValue
    }
  }

  /// 文件管理通用页只留编辑器换行开关。原"拷贝键盘词库文件至应用"/
  /// "使用键盘文件覆盖应用文件"两行已删 (开发者词库搬运, 与备份/同步
  /// 重叠且覆盖是破坏性的); 文件浏览与文本编辑在另外几个分段里。
  lazy var settingSections: [SettingSectionModel] = [
    .init(
      footer: "应用文件/键盘文件/iCloud 文件在上方分段里浏览, 点文本文件可直接编辑 (改 yaml 的 App 内通道), 改完记得重新部署。",
      items: [
        .init(
          text: "文本编辑器: 自动换行",
          type: .toggle,
          toggleValue: { [unowned self] in textEditorLineWrappingEnabled },
          toggleHandled: { [unowned self] in
            textEditorLineWrappingEnabled = $0
          }
        ),
      ]
    ),
  ]

  // MARK: methods

  init() {}

  @objc func segmentChangeAction(sender: QiziSegmentedControl) {
    switch sender.selectedIndex {
    case 0:
      segmentActionSubject.send(.settings)
    case 1:
      segmentActionSubject.send(.appFiles)
    case 2:
      segmentActionSubject.send(.appGroupFiles)
    case 3:
      segmentActionSubject.send(.iCloudFiles)
    default:
      return
    }
  }

  public func openFileEditorController(fileURL: URL) {
    presentTextEditorSubject.send(fileURL)
  }

  public func deleteFileConform(completion: @escaping () -> Void) {
    conformSubject.send(Conform(title: "是否删除？", message: "文件删除后无法恢复，确认删除？", okAction: completion))
  }

}
