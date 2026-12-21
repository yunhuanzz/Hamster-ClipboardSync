//
//  SettingItemModel.swift
//
//
//  Created by morse on 2023/7/5.
//

import Foundation
import UIKit

public struct SettingItemModel: Hashable, Identifiable {
  public var id = UUID()
  public var icon: UIImage?
  public var iconBackgroundColor: UIColor?
  public var text: String
  public var placeholder: String
  public var textTintColor: UIColor?
  public var secondaryText: String?
  public var accessoryType: UITableViewCell.AccessoryType
  public var type: SettingType
  public var toggleValue: (() -> Bool)?
  public var toggleHandled: ((Bool) -> Void)?
  public var navigationAction: (() -> Void)?
  public var navigationLinkLabel: () -> String
  public var textValue: (() -> String)?
  public var textFieldShouldBeginEditing: Bool
  public var textHandled: ((String) -> Void)?
  public var shouldBeginEditing: ((UITextField) -> Bool)?
  public var buttonAction: (() async throws -> Void)?
  public var pullDownMenuActionsBuilder: (() -> [UIAction])?

  // 分段选择属性 (type == .segmented 时用)
  public var segmentedTitles: [String]
  public var segmentedIndex: (() -> Int)?
  public var segmentedHandled: ((Int) -> Void)?

  // step属性
  // step 当前 value 显示，请使用 textValue 设置
  public var minValue: Double
  public var maxValue: Double
  public var stepValue: Double
  public var valueChangeHandled: ((Double) -> Void)?
  // 离散档位 (type == .step 时用): 非空则滑块只停在这几档,
  // 刻度下显示档位词, 右侧数值也显示档位词不显示数字。
  // 为空时 cell 按 min/max/step 合成档位兜底。
  public var sliderSteps: [QiziSliderStep]

  init(
    icon: UIImage? = nil,
    iconBackgroundColor: UIColor? = nil,
    text: String = "",
    textTintColor: UIColor? = nil,
    secondaryText: String? = nil,
    accessoryType: UITableViewCell.AccessoryType = .none,
    placeholder: String = "",
    type: SettingType = .navigation,
    toggleValue: (() -> Bool)? = nil,
    toggleHandled: ((Bool) -> Void)? = nil,
    navigationLinkLabel: @escaping (() -> String) = { "" },
    navigationAction: (() -> Void)? = nil,
    textValue: (() -> String)? = nil,
    textFieldShouldBeginEditing: Bool = true,
    textHandled: ((String) -> Void)? = nil,
    shouldBeginEditing: ((UITextField) -> Bool)? = nil,
    buttonAction: (() async throws -> Void)? = nil,
    pullDownMenuActionsBuilder: (() -> [UIAction])? = nil,
    segmentedTitles: [String] = [],
    segmentedIndex: (() -> Int)? = nil,
    segmentedHandled: ((Int) -> Void)? = nil,
    minValue: Double = 0,
    maxValue: Double = 0,
    stepValue: Double = 1,
    valueChangeHandled: ((Double) -> Void)? = nil,
    sliderSteps: [QiziSliderStep] = []
  ) {
    self.icon = icon
    self.iconBackgroundColor = iconBackgroundColor
    self.text = text
    self.placeholder = placeholder
    self.textTintColor = textTintColor
    self.secondaryText = secondaryText
    self.accessoryType = accessoryType
    self.type = type
    self.toggleValue = toggleValue
    self.toggleHandled = toggleHandled
    self.navigationLinkLabel = navigationLinkLabel
    self.navigationAction = navigationAction
    self.textValue = textValue
    self.textFieldShouldBeginEditing = textFieldShouldBeginEditing
    self.textHandled = textHandled
    self.shouldBeginEditing = shouldBeginEditing
    self.buttonAction = buttonAction
    self.pullDownMenuActionsBuilder = pullDownMenuActionsBuilder
    self.segmentedTitles = segmentedTitles
    self.segmentedIndex = segmentedIndex
    self.segmentedHandled = segmentedHandled
    self.minValue = minValue
    self.maxValue = maxValue
    self.stepValue = stepValue
    self.valueChangeHandled = valueChangeHandled
    self.sliderSteps = sliderSteps
  }
}

public extension SettingItemModel {
  func hash(into hasher: inout Hasher) {
    hasher.combine(id)
  }

  static func == (lhs: SettingItemModel, rhs: SettingItemModel) -> Bool {
    lhs.id == rhs.id
  }
}
