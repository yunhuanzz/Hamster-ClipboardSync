//
//  CustomPhrasesViewController.swift
//
//
//  Created by Hamster on 2026/11/23.
//

import HamsterKit
import HamsterUIKit
import ProgressHUD
import UIKit

/// 我的词组设置页: 增 / 改 / 删自定义词组, 打字时优先出现,
/// 改完自动生效 (内部部署隐藏, 无按钮)。
class CustomPhrasesViewController: NibLessViewController {
  private lazy var rootView = CustomPhrasesRootView()

  override func loadView() {
    title = "我的词组"
    view = rootView
    rootView.onAdd = { [weak self] word, code in self?.addPhrase(word: word, code: code) }
    rootView.onEdit = { [weak self] index in self?.editPhrase(at: index) }
    rootView.onDelete = { [weak self] index in self?.deletePhrase(at: index) }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // 单例复用: 进页永不自动聚焦, 上次残留的第一响应者先清掉
    // (同语音设置页 2026-12-28 自动弹键盘)。
    view.endEditing(true)
    reload()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    view.endEditing(true)
  }

  private func reload() {
    // 上游示例词残留先清 (全新安装为空, 已装设备一次性迁移)。
    UserDefaults.hamster.migrateCustomPhrasesRemoveUpstreamSamplesIfNeeded()
    rootView.reload(with: CustomPhraseStore.load())
  }

  private func addPhrase(word: String, code: String) {
    var phrases = CustomPhraseStore.load()
    phrases.append(CustomPhrase(word: word, code: code))
    save(phrases)
  }

  private func deletePhrase(at index: Int) {
    var phrases = CustomPhraseStore.load()
    guard phrases.indices.contains(index) else { return }
    phrases.remove(at: index)
    save(phrases)
  }

  /// 点一行: 弹窗编辑词组和拼音, 预填当前内容, 保存后写回文件。
  private func editPhrase(at index: Int) {
    let phrases = CustomPhraseStore.load()
    guard phrases.indices.contains(index) else { return }
    let alert = UIAlertController(title: "编辑词组", message: nil, preferredStyle: .alert)
    alert.addTextField { textField in
      textField.text = phrases[index].word
      textField.placeholder = "词组"
    }
    alert.addTextField { textField in
      textField.text = phrases[index].code
      textField.placeholder = "拼音, 如 ni hao"
      textField.autocapitalizationType = .none
      textField.autocorrectionType = .no
    }
    alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
      guard let fields = alert?.textFields, fields.count >= 2 else { return }
      let word = fields[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let code = fields[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !word.isEmpty, !code.isEmpty else { return }
      var updated = CustomPhraseStore.load()
      guard updated.indices.contains(index) else { return }
      updated[index] = CustomPhrase(word: word, code: code, weight: updated[index].weight)
      self?.save(updated)
    })
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    present(alert, animated: true)
  }

  private func save(_ phrases: [CustomPhrase]) {
    do {
      try CustomPhraseStore.save(phrases)
      // 改完后台静默部署编进词库, 无部署按钮/HUD。
      Task.detached(priority: .utility) {
        await HamsterAppDependencyContainer.shared.rimeViewModel.rimeDeploy(silent: true)
      }
      reload()
    } catch {
      ProgressHUD.failed(error, interaction: false, delay: 3)
    }
  }

}
