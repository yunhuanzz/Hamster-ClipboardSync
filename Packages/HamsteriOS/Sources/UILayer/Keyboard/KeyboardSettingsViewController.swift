//
//  KeyboardSettingsViewController.swift
//  Hamster
//
//  "打字与拼音"枢纽页 (首页卡片落地页): 表头拼音键盘布局选择器
//  (9 键 / 26 键缩略图卡片) + 拼音 / 按键与显示 / 符号与数字 /
//  自动空格 / 高级分组 + 表尾预览键盘按钮 (液态玻璃)。
//  行数据在 KeyboardSettingsViewModel, 子页由 subViewPublished 推送。
//

import Combine
import HamsterKeyboardKit
import HamsterUIKit
import UIKit

protocol KeyboardSettingsSubViewControllerFactory {
  func makeNumberNineGridSettingsViewController() -> NumberNineGridSettingsViewController
  func makeSymbolSettingsViewController() -> SymbolSettingsViewController
  func makeSymbolKeyboardSettingsViewController() -> SymbolKeyboardSettingsViewController
  func makeKeyboardLayoutViewController() -> KeyboardLayoutViewController
}

public class KeyboardSettingsViewController: NibLessViewController {
  private let keyboardSettingsViewModel: KeyboardSettingsViewModel
  private let numberNineGridSettingsViewController: NumberNineGridSettingsViewController
  private let symbolSettingsViewController: SymbolSettingsViewController
  private let symbolKeyboardSettingsViewController: SymbolKeyboardSettingsViewController
  private let keyboardLayoutViewController: KeyboardLayoutViewController

  // 本页自有子页 (只依赖同一个 ViewModel, 不走容器工厂)。
  private lazy var spaceLongPressSettingsViewController =
    SpaceLongPressSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  private lazy var fuzzyPinyinSettingsViewController =
    FuzzyPinyinSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  private lazy var symbolConfigViewController =
    SymbolConfigViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  private lazy var layoutSettingsViewController =
    LayoutSettingsViewController(keyboardSettingsViewModel: keyboardSettingsViewModel)
  private lazy var keyboardPreviewViewController = KeyboardPreviewViewController()

  private lazy var layoutPickerView: PinyinLayoutPickerView = {
    let picker = PinyinLayoutPickerView()
    picker.onSelect = { [weak self] isNineGrid in
      guard let self else { return }
      // useKeyboardType 的 setter 会清掉键盘内菜单留下的
      // UserDefaults 覆盖值, 勾选立即生效。
      keyboardSettingsViewModel.useKeyboardType =
        isNineGrid ? .chineseNineGrid : .chinese(.lowercased)
      picker.setSelected(isNineGrid: isNineGrid, animated: true)
    }
    return picker
  }()

  private var subscriptions = Set<AnyCancellable>()

  init(keyboardSettingsViewModel: KeyboardSettingsViewModel, keyboardSettingsSubViewControllerFactory: KeyboardSettingsSubViewControllerFactory) {
    self.keyboardSettingsViewModel = keyboardSettingsViewModel
    self.numberNineGridSettingsViewController = keyboardSettingsSubViewControllerFactory.makeNumberNineGridSettingsViewController()
    self.symbolSettingsViewController = keyboardSettingsSubViewControllerFactory.makeSymbolSettingsViewController()
    self.symbolKeyboardSettingsViewController = keyboardSettingsSubViewControllerFactory.makeSymbolKeyboardSettingsViewController()
    self.keyboardLayoutViewController = keyboardSettingsSubViewControllerFactory.makeKeyboardLayoutViewController()

    super.init()

    keyboardSettingsViewModel.subViewPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] in
        presentSubView(keyboardSettingsSubView: $0)
      }
      .store(in: &subscriptions)
  }

  func presentSubView(keyboardSettingsSubView: KeyboardSettingsSubView) {
    switch keyboardSettingsSubView {
    case .numberNineGrid:
      navigationController?.pushViewController(numberNineGridSettingsViewController, animated: true)
    case .symbols:
      navigationController?.pushViewController(symbolSettingsViewController, animated: true)
    case .symbolKeyboard:
      navigationController?.pushViewController(symbolKeyboardSettingsViewController, animated: true)
    case .keyboardLayout:
      navigationController?.pushViewController(keyboardLayoutViewController, animated: true)
    case .spaceLongPress:
      navigationController?.pushViewController(spaceLongPressSettingsViewController, animated: true)
    case .fuzzyPinyin:
      navigationController?.pushViewController(fuzzyPinyinSettingsViewController, animated: true)
    case .symbolConfig:
      navigationController?.pushViewController(symbolConfigViewController, animated: true)
    case .chinese26Keys:
      // 26 键按键页与键盘布局列表左滑共用同一页 (含划动设置)。
      keyboardSettingsViewModel.settingsKeyboardType = .chinese(.lowercased)
      navigationController?.pushViewController(layoutSettingsViewController, animated: true)
    case .keyboardPreview:
      navigationController?.pushViewController(keyboardPreviewViewController, animated: true)
    }
  }

  /// 表尾预览键盘按钮: 液态玻璃胶囊 (旧系统材质模糊),
  /// 点按弹簧反馈, 进试打页。
  private func makePreviewFooterView() -> UIView {
    let container = UIView()

    let glassBackground = QiziGlassBackgroundView(cornerRadius: 28, interactive: true)
    glassBackground.translatesAutoresizingMaskIntoConstraints = false

    let button = UIButton(type: .custom)
    var configuration = UIButton.Configuration.plain()
    configuration.image = UIImage(systemName: "keyboard")
    configuration.imagePadding = 8
    configuration.title = "预览键盘"
    configuration.baseForegroundColor = SettingsAppearance.ink
    button.configuration = configuration
    button.titleLabel?.font = SettingsAppearance.rowTitleFont
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addTarget(self, action: #selector(previewButtonTapped(_:)), for: .touchUpInside)

    container.addSubview(glassBackground)
    container.addSubview(button)
    NSLayoutConstraint.activate([
      glassBackground.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
      glassBackground.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
      container.trailingAnchor.constraint(equalTo: glassBackground.trailingAnchor, constant: 16),
      glassBackground.heightAnchor.constraint(equalToConstant: 56),
      container.bottomAnchor.constraint(equalTo: glassBackground.bottomAnchor, constant: 28),

      button.topAnchor.constraint(equalTo: glassBackground.topAnchor),
      button.leadingAnchor.constraint(equalTo: glassBackground.leadingAnchor),
      button.trailingAnchor.constraint(equalTo: glassBackground.trailingAnchor),
      button.bottomAnchor.constraint(equalTo: glassBackground.bottomAnchor),
    ])
    return container
  }

  @objc private func previewButtonTapped(_ sender: UIButton) {
    QiziMotion.pressBounce(sender.superview ?? sender)
    presentSubView(keyboardSettingsSubView: .keyboardPreview)
  }
}

// MARK: override UIViewController

public extension KeyboardSettingsViewController {
  override func loadView() {
    title = "打字与拼音"
    view = SettingsListRootView(
      headerView: layoutPickerView,
      footerView: makePreviewFooterView(),
      reloadPublisher: keyboardSettingsViewModel.reloadSettingsListPublished
    ) { [unowned self] in
      keyboardSettingsViewModel.keyboardSettingsItems
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // 键盘内菜单可能切过布局, 回到本页时同步选择器选中态;
    // 子页改过的值 (模糊组数/符号列/词库) 也在这里刷新行显示。
    layoutPickerView.setSelected(isNineGrid: keyboardSettingsViewModel.isNineGridEffective)
    (view as? SettingsListRootView)?.reloadSections()
    // 已学对数/词库列表后台刷新 (键盘里学的新搭配、导入的
    // 新词库文件), 变了自动 reload, 不在主线程扫文件。
    keyboardSettingsViewModel.refreshLearnedPairCount()
    keyboardSettingsViewModel.refreshDictionaryCache()
  }
}
