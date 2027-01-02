//
//  AboutViewController.swift
//  Hamster
//
//  Created by morse on 2023/6/15.
//

import Combine
import HamsterKeyboardKit
import HamsterKit
import HamsterUIKit
import ProgressHUD
import UIKit

protocol AboutViewModelFactory {
  func makeAboutViewModel() -> AboutViewModel
}

protocol OpenSourceViewControllerFactory {
  func makeOpenSourceViewController() -> OpenSourceViewController
}

class AboutViewController: NibLessViewController, UIDocumentPickerDelegate {
  private let aboutViewModel: AboutViewModel
  private let openSourceViewController: OpenSourceViewController
  private var subscriptions = Set<AnyCancellable>()

  init(aboutViewModelFactory: AboutViewModelFactory, openSourceViewControllerFactory: OpenSourceViewControllerFactory) {
    self.aboutViewModel = aboutViewModelFactory.makeAboutViewModel()
    self.openSourceViewController = openSourceViewControllerFactory.makeOpenSourceViewController()
    super.init()

    combine()
  }

  override func loadView() {
    title = "关于栖字"
    view = SettingsListRootView(headerView: makeBrandHeader()) { [unowned self] in
      aboutViewModel.settingItems
    }
  }

  /// 品牌头: 栖字标记 + 名字 + 版本 (点按复制版本)。
  private func makeBrandHeader() -> UIView {
    let mark = UIImageView(image: QiziMark.image(size: 56))
    mark.tintColor = SettingsAppearance.ink
    mark.contentMode = .scaleAspectFit
    mark.widthAnchor.constraint(equalToConstant: 56).isActive = true
    mark.heightAnchor.constraint(equalToConstant: 56).isActive = true

    let name = UILabel()
    name.text = "栖字"
    name.font = SettingsAppearance.scaledFont(ofSize: 24, weight: .medium, textStyle: .title2)
    name.adjustsFontForContentSizeCategory = true
    name.textColor = SettingsAppearance.ink

    let version = UILabel()
    version.text = AppInfo.appVersion
    version.font = SettingsAppearance.sectionFont
    version.adjustsFontForContentSizeCategory = true
    version.textColor = SettingsAppearance.ink3

    let stack = UIStackView(arrangedSubviews: [mark, name, version])
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false

    let header = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 156))
    header.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: header.centerXAnchor),
      stack.topAnchor.constraint(equalTo: header.topAnchor, constant: 24),
      stack.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -16),
    ])
    header.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(copyAppVersion)))
    return header
  }

  @objc private func copyAppVersion() {
    UIPasteboard.general.string = AppInfo.appVersion
    ProgressHUD.success("复制成功", interaction: false, delay: 1.5)
  }

  func combine() {
    aboutViewModel.$displayOpenSourceView
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] in
        guard $0 else { return }
        presentOpenSourceView()
      }
      .store(in: &subscriptions)

    // 重置 UI 设置 confirm 对话框
    aboutViewModel.restUISettingsPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] callback in
        self.alertConfirm(alertTitle: "重置 UI 设置", message: "确认重置 UI 交互生成的设置吗？", confirmTitle: "确定", confirmCallback: {
          callback()
          ProgressHUD.success("重置成功", interaction: false, delay: 1.5)
        })
      }
      .store(in: &subscriptions)

    // 导出配置文件
    aboutViewModel.exportConfigurationPublished
      .receive(on: DispatchQueue.main)
      .sink { [unowned self] exportURL in
        let pickerVC = UIDocumentPickerViewController(forExporting: [exportURL])
        pickerVC.modalPresentationStyle = .formSheet
        pickerVC.shouldShowFileExtensions = true
        pickerVC.delegate = self
        present(pickerVC, animated: true)
      }
      .store(in: &subscriptions)
  }

  func presentOpenSourceView() {
    navigationController?.pushViewController(openSourceViewController, animated: true)
  }
}
