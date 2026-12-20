//
//  SliderTableViewCell.swift
//  Hamster
//
//  滑块行, 替代旧的 StepperTableViewCell (+/- 步进器)。
//  布局: 第一行标题 + 数值, 第二行全宽滑块 (墨色轨道/滑块)。
//  取值逻辑与旧步进器完全一致: min/max/step 全部取自 SettingItemModel,
//  拖动时按 step 取整后回调 valueChangeHandled, 显示值与旧 cell 一样是 Int。
//  不改任何设置键、范围与默认值。
//  防御: 个别 .step 项若没给合法范围 (max <= min 或 step <= 0),
//  只影响本行滑块的显示范围 (fallback 0...100 / step 1), 不碰配置值。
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

  /// 自绘墨色滑块 (QiziSlider: 拖动放大滑块, 点按弹簧滑动)。
  private lazy var slider: QiziSlider = {
    let slider = QiziSlider()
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
      // 命中高 44 (accessibility.md › Mobility), 轨道/滑块视觉不变。
      slider.heightAnchor.constraint(equalToConstant: 44),
    ])
  }

  /// 与旧步进器同一语义: 按 step 取整后写回, 显示 Int 值。
  @objc func sliderChanged(_ sender: QiziSlider) {
    guard let item = settingItem else { return }
    let snapped = Self.snappedValue(Double(sender.value), for: item)
    // 拖动中只回写取整值不做动画, 免得与手指位置打架。
    sender.setValue(Float(snapped), animated: false)
    // 与 updateConfiguration 同格式: textValue 带单位时保留单位。
    if let text = item.textValue?(), text.contains(" ") {
      valueLabel.text = "\(Int(snapped)) \(text.split(separator: " ").last ?? "")"
    } else {
      valueLabel.text = String(Int(snapped))
    }
    item.valueChangeHandled?(snapped)
  }

  /// 按 item 的 min/max/step 取整并夹紧 (旧步进器也是离散步进)。
  static func snappedValue(_ value: Double, for item: SettingItemModel) -> Double {
    let min = item.minValue
    let max = item.maxValue > item.minValue ? item.maxValue : item.minValue + 100
    let step = item.stepValue > 0 ? item.stepValue : 1
    var snapped = ((value - min) / step).rounded() * step + min
    snapped = Swift.min(Swift.max(snapped, min), max)
    return snapped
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

    let min = item.minValue
    let max = item.maxValue > item.minValue ? item.maxValue : item.minValue + 100
    slider.minimumValue = Float(min)
    slider.maximumValue = Float(max)

    if let text = item.textValue?(), let value = Double(text.split(separator: " ").first ?? "") {
      let clamped = Swift.min(Swift.max(value, min), max)
      slider.setValue(Float(clamped), animated: false)
      // textValue 带单位 (如 "350 ms") 时原样显示, 拖动时按同一格式刷新。
      valueLabel.text = text.contains(" ") ? "\(Int(clamped)) \(text.split(separator: " ").last ?? "")" : String(Int(clamped))
    } else {
      slider.setValue(Float(min), animated: false)
      valueLabel.text = String(Int(min))
    }
  }
}
