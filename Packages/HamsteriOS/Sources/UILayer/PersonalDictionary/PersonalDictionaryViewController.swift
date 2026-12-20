//
//  PersonalDictionaryViewController.swift
//  Hamster
//
//  栖字个人词库页: 记忆词 (userdb 快照只读镜像) + 手动词/置顶/提升
//  (custom_phrase 覆盖层) + 降权/删除 (显示层 + forget 队列)。
//  机制与边界见 PersonalDictionaryStore 文件头; 页脚对用户明示。
//

import HamsterKit
import HamsterUIKit
import ProgressHUD
import UIKit

class PersonalDictionaryViewController: NibLessViewController {
  private lazy var rootView = PersonalDictionaryRootView()

  private var allRows: [PersonalWordRow] = []
  private var snapshot: LearnedWordsSnapshot?
  private var searchText = ""
  private var sort: PersonalDictionarySort = .frequent
  /// 覆盖层改过、还没重新部署。
  private var overlayDirty = false

  override func loadView() {
    title = "个人词库"
    view = rootView
    rootView.onSearchTextChanged = { [weak self] text in
      self?.searchText = text
      self?.render()
    }
    rootView.onSortChanged = { [weak self] sort in
      self?.sort = sort
      self?.render()
    }
    rootView.onRefreshSnapshot = { [weak self] in self?.refreshSnapshot() }
    rootView.onAddWord = { [weak self] in self?.presentAddWord() }
    rootView.onDeploy = { [weak self] in self?.deploy() }
    rootView.onSelectRow = { [weak self] row in self?.presentActions(for: row) }
    rootView.onSwipeAction = { [weak self] action, row in
      self?.handleSwipeAction(action, row: row)
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    reload()
  }

  // MARK: 加载 / 渲染

  private func reload() {
    // 快照解析 + 对账是文件 IO, 放后台; 列表量级 (千级) 无压力。
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let (rows, snapshot) = PersonalDictionaryStore.loadRows()
      DispatchQueue.main.async {
        guard let self else { return }
        self.allRows = rows
        self.snapshot = snapshot
        self.render()
      }
    }
  }

  private func render() {
    let filtered = filteredRows()
    let learnedCount = allRows.filter { $0.isLearned }.count
    let overlayCount = allRows.filter { $0.level != nil }.count
    var summary = "记忆词 \(learnedCount) · 手动/置顶 \(overlayCount)"
    if let date = snapshot?.snapshotDate {
      let formatter = DateFormatter()
      formatter.dateFormat = "M月d日 HH:mm"
      summary += "\n快照时间 \(formatter.string(from: date)) (刷新可重新导出)"
    } else {
      summary += "\n还没有记忆词快照, 点「刷新记忆词」从学习记录导出"
    }
    let emptyText: String?
    if filtered.isEmpty {
      emptyText = searchText.isEmpty
        ? "还没有词。打字时选过的词会被学习,\n刷新后出现在这里; 也可以手动添加。"
        : "没有匹配「\(searchText)」的词"
    } else {
      emptyText = nil
    }
    rootView.reload(rows: filtered, summary: summary, emptyText: emptyText)
    rootView.setDeployBannerVisible(overlayDirty)
  }

  private func filteredRows() -> [PersonalWordRow] {
    var rows = allRows
    let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
    if !query.isEmpty {
      rows = rows.filter { row in
        row.word.contains(query)
          || (row.pinyin?.contains(query) ?? false)
          || (row.code26?.contains(query) ?? false)
          || (row.codeT9?.contains(query) ?? false)
      }
    }
    switch sort {
    case .frequent:
      rows.sort {
        let pin0 = $0.level == .pinned || $0.isDisplayPinned
        let pin1 = $1.level == .pinned || $1.isDisplayPinned
        if pin0 != pin1 { return pin0 }
        let count0 = $0.learnedCount ?? 0
        let count1 = $1.learnedCount ?? 0
        if count0 != count1 { return count0 > count1 }
        return ($0.tick ?? 0) > ($1.tick ?? 0)
      }
    case .recent:
      rows.sort {
        let tick0 = $0.tick ?? 0
        let tick1 = $1.tick ?? 0
        if tick0 != tick1 { return tick0 > tick1 }
        return ($0.overlayUpdatedAt ?? .distantPast) > ($1.overlayUpdatedAt ?? .distantPast)
      }
    case .pinyin:
      rows.sort {
        ($0.pinyin ?? $0.codeT9 ?? $0.word) < ($1.pinyin ?? $1.codeT9 ?? $1.word)
      }
    }
    return rows
  }

  // MARK: 刷新 / 部署

  /// 重新导出记忆词快照: 走既有 RIME 同步 (syncUserData 导出
  /// *.userdb.txt)。注意同步本身也会合并 sync_dir 里其他设备的
  /// 快照 (用户配了 iCloud 同步时), 这是既有同步语义, 页脚已说明。
  private func refreshSnapshot() {
    Task { [weak self] in
      await HamsterAppDependencyContainer.shared.rimeViewModel.rimeSync()
      self?.reload()
    }
  }

  private func deploy() {
    Task { [weak self] in
      await HamsterAppDependencyContainer.shared.rimeViewModel.rimeDeploy()
      self?.overlayDirty = false
      self?.render()
    }
  }

  // MARK: 动作

  private func handleSwipeAction(_ action: String, row: PersonalWordRow) {
    switch action {
    case "pin": setLevel(.pinned, for: row)
    case "demote": perform { try PersonalDictionaryStore.demote(row) }
    case "delete": confirmDelete(row)
    case "restore": perform { PersonalDictionaryStore.restore(row) }
    default: break
    }
  }

  private func presentActions(for row: PersonalWordRow) {
    let sheet = UIAlertController(
      title: row.word,
      message: actionSheetMessage(for: row),
      preferredStyle: .actionSheet)
    if row.suppression != nil {
      sheet.addAction(UIAlertAction(title: "恢复", style: .default) { [weak self] _ in
        self?.perform { PersonalDictionaryStore.restore(row) }
      })
    } else {
      if row.level != .pinned {
        sheet.addAction(UIAlertAction(title: "置顶 (候选首位)", style: .default) { [weak self] _ in
          self?.setLevel(.pinned, for: row)
        })
      }
      if row.level != .boosted {
        sheet.addAction(UIAlertAction(title: "提升权重", style: .default) { [weak self] _ in
          self?.setLevel(.boosted, for: row)
        })
      }
      if row.level != nil || row.isDisplayPinned {
        sheet.addAction(UIAlertAction(
          title: row.level == .manual ? "删除手动词" : "取消置顶/提升",
          style: .default) { [weak self] _ in
          self?.perform(overlayChanged: true) { try PersonalDictionaryStore.removeOverlay(for: row) }
        })
      }
      if row.level != nil {
        sheet.addAction(UIAlertAction(title: "编辑词/拼音", style: .default) { [weak self] _ in
          self?.presentEdit(row)
        })
      }
      sheet.addAction(UIAlertAction(title: "降权 (沉到候选末尾)", style: .default) { [weak self] _ in
        self?.perform { try PersonalDictionaryStore.demote(row) }
      })
      sheet.addAction(UIAlertAction(title: "删除 (隐藏并清学习记录)", style: .destructive) { [weak self] _ in
        self?.confirmDelete(row)
      })
    }
    sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
    // iPad 弹层锚点, 免得崩。
    sheet.popoverPresentationController?.sourceView = view
    sheet.popoverPresentationController?.sourceRect = CGRect(
      x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
    present(sheet, animated: true)
  }

  private func actionSheetMessage(for row: PersonalWordRow) -> String {
    var parts: [String] = []
    if let pinyin = row.pinyin { parts.append(pinyin) }
    if let codeT9 = row.codeT9 { parts.append("九键 \(codeT9)") }
    if let count = row.learnedCount { parts.append("学习 ×\(count)") }
    if let level = row.level { parts.append(level.displayName) }
    switch row.suppression {
    case .demoted: parts.append("已降权")
    case .hidden: parts.append("已删除 (隐藏中)")
    case nil: break
    }
    return parts.joined(separator: " · ")
  }

  private func setLevel(_ level: PersonalWordLevel, for row: PersonalWordRow) {
    guard row.pinyin != nil else {
      // 纯九宫格记忆词快照里没有拼音, 覆盖层需要拼音才能写。
      presentPinyinPrompt(for: row, level: level)
      return
    }
    perform(overlayChanged: true) { try PersonalDictionaryStore.setLevel(level, for: row) }
  }

  private func confirmDelete(_ row: PersonalWordRow) {
    let alert = UIAlertController(
      title: "删除「\(row.word)」?",
      message: "候选里立刻隐藏, 下次打开键盘时清掉它的学习记录。词典原词不受影响, 之后可在本页恢复。",
      preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
      self?.perform { try PersonalDictionaryStore.delete(row) }
    })
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    present(alert, animated: true)
  }

  private func presentAddWord() {
    presentWordEditor(title: "添加词", word: "", pinyin: "") { [weak self] word, pinyin in
      self?.perform(overlayChanged: true) {
        try PersonalDictionaryStore.addOrUpdate(word: word, pinyin: pinyin, level: .manual)
      }
    }
  }

  private func presentEdit(_ row: PersonalWordRow) {
    presentWordEditor(title: "编辑词", word: row.word, pinyin: row.pinyin ?? "") { [weak self] word, pinyin in
      self?.perform(overlayChanged: true) {
        try PersonalDictionaryStore.editOverlay(for: row, newWord: word, newPinyin: pinyin)
      }
    }
  }

  private func presentPinyinPrompt(for row: PersonalWordRow, level: PersonalWordLevel) {
    let alert = UIAlertController(
      title: "补上「\(row.word)」的拼音",
      message: "这条记忆词只有九宫格数字码 \(row.codeT9 ?? ""), 置顶/提升需要拼音写进覆盖层。音节用空格分隔。",
      preferredStyle: .alert)
    alert.addTextField { field in
      field.placeholder = "拼音, 如 ni hao"
      field.autocapitalizationType = .none
      field.autocorrectionType = .no
    }
    alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self, weak alert] _ in
      let pinyin = alert?.textFields?.first?.text ?? ""
      self?.perform(overlayChanged: true) {
        try PersonalDictionaryStore.addOrUpdate(word: row.word, pinyin: pinyin, level: level)
      }
    })
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    present(alert, animated: true)
  }

  private func presentWordEditor(
    title: String,
    word: String,
    pinyin: String,
    onSave: @escaping (String, String) -> Void
  ) {
    let alert = UIAlertController(title: title, message: "拼音音节用空格分隔, 如 ni hao。", preferredStyle: .alert)
    alert.addTextField { field in
      field.text = word
      field.placeholder = "词"
    }
    alert.addTextField { field in
      field.text = pinyin
      field.placeholder = "拼音, 如 ni hao"
      field.autocapitalizationType = .none
      field.autocorrectionType = .no
    }
    alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak alert] _ in
      guard let fields = alert?.textFields, fields.count >= 2 else { return }
      onSave(fields[0].text ?? "", fields[1].text ?? "")
    })
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    present(alert, animated: true)
  }

  /// 执行一个 store 动作: 成功后重载列表, 失败弹错误。
  private func perform(overlayChanged: Bool = false, _ action: () throws -> Void) {
    do {
      try action()
      if overlayChanged { overlayDirty = true }
      reload()
    } catch {
      ProgressHUD.failed(error.localizedDescription, interaction: false, delay: 2.5)
    }
  }
}
