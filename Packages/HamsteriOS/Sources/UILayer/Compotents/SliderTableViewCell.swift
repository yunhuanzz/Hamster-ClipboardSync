//
//  SliderTableViewCell.swift
//  Hamster
//
//  滑块行: 第一行标题 + 当前档位词, 第二行全宽离散档位滑块
//  (QiziSteppedSlider: 刻度点 + 每档标签, 弹簧吸附)。
//  档位取 SettingItemModel.sliderSteps; 没给档位的 .step 项
//  按 min/max/step 合成 (档数 > 9 时等距抽 5 档) 兜底,
//  不改任何设置键与默认值, 已存数值吸附到最近档显示,
//  用户动滑杆才按档位值回调 valueChangeHandled 写回。
//

import HamsterUIKit
import UIKit

class SliderTableViewCell: NibLessTableViewCell {
  static let identifier = "SliderTableViewCell"

  // MARK: properties

  override var configurationState: UICellConfigurationState {
    var state = super.configurationState
    state.settingItemModel = self.settingItem
    return state
  }

  public var settingItem: SettingItemModel? = nil

  private let titleLabel: UILabel = {
    let label = UILabel(frame: .zero)
    label.font = SettingsAppearance.rowTitleFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink
    label.numberOfLines = 0
    label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
  }()

  private let subtitleLabel: UILabel = {
    let label = UILabel()
    label.font = SettingsAppearance.sectionFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink3
    label.numberOfLines = 0
    return label
  }()

  private let valueLabel: UILabel = {
    let label = UILabel(frame: .zero)
    label.font = SettingsAppearance.rowSecondaryFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink4
    label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    return label
  }()

  /// 离散档位滑块 (拖动吸附档位, 刻度下带档位标签)。
  private lazy var slider: QiziSteppedSlider = {
    let slider = QiziSteppedSlider()
    slider.addTarget(
      self,
      action: #selector(sliderChanged(_:)),
      for: .valueChanged
    )
    return slider
  }()

  private lazy var titleTextStack: UIStackView = {
    let stackView = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    stackView.axis = .vertical
    stackView.alignment = .leading
    stackView.spacing = 2
    return stackView
  }()

  private lazy var titleRowView: UIStackView = {
    let stackView = UIStackView(arrangedSubviews: [titleTextStack, valueLabel])
    stackView.axis = .horizontal
    stackView.alignment = .center
    stackView.distribution = .fill
    stackView.spacing = 8
    return stackView
  }()

  private lazy var containerView: UIStackView = {
    let stackView = UIStackView(arrangedSubviews: [titleRowView, slider])
    stackView.axis = .vertical
    stackView.alignment = .fill
    stackView.distribution = .fill
    stackView.spacing = 2
    return stackView
  }()

  // MARK: methods

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)

    selectionStyle = .none
    applyQiziSettingsCellStyle()
    setupSliderView()
  }

  func setupSliderView() {
    contentView.addSubview(containerView)
    containerView.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      containerView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      contentView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: 12),
      containerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
      containerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
      // 轨道区 + 档位标签行 (控件 intrinsic 高 52)。
      slider.heightAnchor.constraint(equalToConstant: 52),
    ])
  }

  /// 变档才回调: 写档位值, 右侧显示档位词 (不显示数字)。
  @objc func sliderChanged(_ sender: QiziSteppedSlider) {
    guard let item = settingItem, let step = sender.selectedStep else { return }
    valueLabel.text = step.label
    item.valueChangeHandled?(step.value)
  }

  /// 本行档位: 优先 item.sliderSteps; 没给时按 min/max/step
  /// 合成, 档数过多 (>9, 标签会挤) 等距抽 5 档, 标签用数值。
  static func steps(for item: SettingItemModel) -> [QiziSliderStep] {
    if !item.sliderSteps.isEmpty {
      return item.sliderSteps
    }
    let min = item.minValue.isFinite ? item.minValue : 0
    let max = item.maxValue.isFinite && item.maxValue > min ? item.maxValue : min + 100
    let step = item.stepValue.isFinite && item.stepValue > 0 ? item.stepValue : 1
    // 量程/步进来自模型字面量, 但先钳住再转 Int, 免得极端值溢出崩。
    let rawCount = ((max - min) / step).rounded() + 1
    let count = rawCount.isFinite && rawCount <= 1000 ? Int(rawCount) : 1001
    if count <= 9 {
      return (0..<count).map { index in
        let value = min + Double(index) * step
        return QiziSliderStep(value: value, label: String(Int(value.rounded())))
      }
    }
    return (0..<5).map { index in
      let value = min + (max - min) * Double(index) / 4
      return QiziSliderStep(value: value, label: String(Int(value.rounded())))
    }
  }

  func updateWithSettingItem(_ item: SettingItemModel) {
    self.settingItem = item
    setNeedsUpdateConfiguration()
  }

  override func prepareForReuse() {
    super.prepareForReuse()

    titleLabel.text = ""
    subtitleLabel.text = nil
    valueLabel.text = ""
  }

  override func updateConfiguration(using state: UICellConfigurationState) {
    super.updateConfiguration(using: state)

    guard let item = state.settingItemModel else { return }
    titleLabel.text = item.text
    subtitleLabel.text = item.secondaryText
    subtitleLabel.isHidden = item.secondaryText?.isEmpty ?? true
    slider.accessibilityLabel = item.text

    slider.steps = Self.steps(for: item)
    // 当前值仍从 textValue 解析 (可带单位如 "350 ms"),
    // 吸附到最近档显示; 解析不到落第一档, 不碰配置。
    if let text = item.textValue?(), let value = Double(text.split(separator: " ").first ?? "") {
      slider.selectNearestValue(value)
    } else {
      slider.setSelectedIndex(0, animated: false)
    }
    valueLabel.text = slider.selectedStep?.label
  }
}
