//
//  File.swift
//
//
//  Created by morse on 2023/7/7.
//

import Combine
import Foundation
import HamsterKit

public class MainViewModel: ObservableObject {
  public let subViewSubject = PassthroughSubject<SettingsSubView, Never>()
  public var subViewPublished: AnyPublisher<SettingsSubView, Never> {
    subViewSubject.eraseToAnyPublisher()
  }

  public let shortcutItemTypeSubject = PassthroughSubject<ShortcutItemType, Never>()
  public var shortcutItemTypePublished: AnyPublisher<ShortcutItemType, Never> {
    shortcutItemTypeSubject.eraseToAnyPublisher()
  }

  public func execShortcutCommand(_ shortItemType: ShortcutItemType) {
    shortcutItemTypeSubject.send(shortItemType)
  }

  /// 符号栏路由来源 (chinese/numeric, 258 B): URL query
  /// 带来, MainViewController 打开符号栏页前读它定默认
  /// 分段。navigation 同步 send, 读时必是本次的值。
  public private(set) var pendingSymbolBarSource: String?

  public func navigation(_ subView: SettingsSubView, symbolBarSource: String? = nil) {
    if subView == .symbolBar {
      pendingSymbolBarSource = symbolBarSource
    }
    subViewSubject.send(subView)
  }
}
