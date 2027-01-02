//
//  PersonalDictionaryViewController.swift
//  Hamster
//
//  栖字记忆词管理页: 记忆词 (上屏日志 + userdb 快照双镜像) +
//  手动词/置顶/提升 (custom_phrase 覆盖层) + 降权/删除
//  (显示层 + forget 队列)。机制与边界见 PersonalDictionaryStore
//  文件头; 页脚对用户明示。自动刷新, 无手动刷新按钮:
//  页面出现、键盘写日志的 Darwin 通知、App 回前台都会重载,
//  出现时另在后台静默重新导出快照补旧学习。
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
  private var sort: PersonalDictionarySort = .recent
  /// 上次后台静默导出快照的时间 (节流, 免得每次进页面都同步)。
  private var lastSilentSyncAt: Date?
  private var darwinObserver: UnsafeMutableRawPointer?

  override func loadView() {
    title = "记忆词管理"
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      image: UIImage(systemName: "plus"),
      style: .plain,
      target: self,
      action: #selector(addWordTapped))
    navigationItem.rightBarButtonItem?.accessibilityLabel = "添加词"
    view = rootView
    rootView.onSearchTextChanged = { [weak self] text in
      self?.searchText = text
      self?.render()
    }
    rootView.onSortChanged = { [weak self] sort in
      self?.sort = sort
      self?.render()
    }
    rootView.onSelectRow = { [weak self] row in self?.presentActions(for: row) }
    rootView.onSwipeAction = { [weak self] action, row in
      self?.handleSwipeAction(action, row: row)
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // 单例复用: 进页永不自动聚焦, 上次残留的第一响应者先清掉
    // (同语音设置页 2026-12-28 自动弹键盘)。
    view.endEditing(true)
    reload()
    refreshSnapshotSilentlyIfNeeded()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    view.endEditing(true)
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    // 键盘上屏写日志后发 Darwin 通知: 页面开着时打字回来,
    // 记忆词立刻更新, 不用手动刷新。
    let observer = Unmanaged.passUnretained(self).toOpaque()
    darwinObserver = observer
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      observer,
      { _, observer, _, _, _ in
        guard let observer else { return }
        let controller = Unmanaged<PersonalDictionaryViewController>
          .fromOpaque(observer).takeUnretainedValue()
        DispatchQueue.main.async { controller.reload() }
      },
      LearnedWordJournal.didChangeNotificationName as CFString,
      nil,
      .deliverImmediately)
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(appDidBecomeActive),
      name: UIApplication.didBecomeActiveNotification,
      object: nil)
  }

  deinit {
    if let darwinObserver {
      CFNotificationCenterRemoveObserver(
        CFNotificationCenterGetDarwinNotifyCenter(),
        darwinObserver,
        CFNotificationName(LearnedWordJournal.didChangeNotificationName as CFString),
        nil)
    }
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func appDidBecomeActive() {
    reload()
    refreshSnapshotSilentlyIfNeeded()
  }

  @objc private func addWordTapped() {
    presentAddWord()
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
    // 已忘记 (permanent) 单独成区, 不混进记忆词列表与计数。
    let mainRows = allRows.filter { $0.suppression != .permanent }
    let forgottenRows = searchFiltered(
      allRows.filter { $0.suppression == .permanent }
    ).sorted {
      ($0.suppressionUpdatedAt ?? .distantPast) > ($1.suppressionUpdatedAt ?? .distantPast)
    }
    let filtered = filteredRows(from: mainRows)
    let emptyText: String?
    if filtered.isEmpty {
      emptyText = searchText.isEmpty
        ? "还没有记忆词。打字时选过的词会自动出现在这里,\n也可以点右上角添加。"
        : "没有匹配「\(searchText)」的词"
    } else {
      emptyText = nil
    }
    rootView.diagnosticText = Self.diagnosticLine()
    rootView.reload(
      rows: filtered,
      forgottenRows: forgottenRows,
      totalCount: mainRows.count,
      snapshotDate: snapshot?.snapshotDate,
      emptyText: emptyText)
  }

  /// 页脚诊断行 (build-109): 记忆词为 0 时分清是键盘没走到
  /// 记录 (最近上屏无/很久以前)、记了但容器写不进 (兜底中/
  /// 错误)、还是主 App 侧容器不可达。
  private static func diagnosticLine() -> String {
    let diagnostics = LearnedWordJournal.diagnostics()
    func timeText(_ date: Date?) -> String {
      guard let date else { return "无" }
      return PersonalWordCell.relativeTimeText(from: date)
    }
    var parts = [
      "诊断: 日志 \(diagnostics.entryCount) 条",
      "最近写入 \(timeText(diagnostics.lastWriteAt))",
      "键盘最近上屏 \(timeText(diagnostics.lastCommitSeenAt))",
      diagnostics.containerReachable ? "共享容器可达" : "共享容器不可达",
    ]
    if diagnostics.usingFallback {
      parts.append("兜底存储中")
    }
    if let lastError = diagnostics.lastError {
      parts.append("写入错误: \(lastError)")
    }
    return parts.joined(separator: " · ")
  }

  private func searchFiltered(_ input: [PersonalWordRow]) -> [PersonalWordRow] {
    let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
    guard !query.isEmpty else { return input }
    return input.filter { row in
      row.word.contains(query)
        || (row.pinyin?.contains(query) ?? false)
        || (row.code26?.contains(query) ?? false)
        || (row.codeT9?.contains(query) ?? false)
    }
  }

  private func filteredRows(from input: [PersonalWordRow]) -> [PersonalWordRow] {
    var rows = searchFiltered(input)
    switch sort {
    case .recent:
      rows.sort {
        let date0 = $0.lastUsedAt ?? $0.overlayUpdatedAt ?? .distantPast
        let date1 = $1.lastUsedAt ?? $1.overlayUpdatedAt ?? .distantPast
        if date0 != date1 { return date0 > date1 }
        return ($0.tick ?? 0) > ($1.tick ?? 0)
      }
    case .frequent:
      rows.sort {
        let count0 = $0.learnedCount ?? 0
        let count1 = $1.learnedCount ?? 0
        if count0 != count1 { return count0 > count1 }
        let date0 = $0.lastUsedAt ?? .distantPast
        let date1 = $1.lastUsedAt ?? .distantPast
        if date0 != date1 { return date0 > date1 }
        return ($0.tick ?? 0) > ($1.tick ?? 0)
      }
    }
    return rows
  }

  // MARK: 自动刷新

  /// 后台静默重新导出记忆词快照 (补日志上线前的旧学习):
  /// 页面出现/回前台时调, 5 分钟内只跑一次, 无 HUD、不阻塞。
  /// 日志已经保证新打的词立刻可见, 快照只是补旧账。
  private func refreshSnapshotSilentlyIfNeeded() {
    if let lastSilentSyncAt, Date().timeIntervalSince(lastSilentSyncAt) < 300 {
      return
    }
    lastSilentSyncAt = Date()
    Task.detached(priority: .utility) { [weak self] in
      await HamsterAppDependencyContainer.shared.rimeViewModel.rimeSync(silent: true)
      await MainActor.run { self?.reload() }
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
      sheet.addAction(UIAlertAction(
        title: row.suppression == .permanent ? "恢复 (重新出现在候选里)" : "恢复",
        style: .default) { [weak self] _ in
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
    if let count = row.learnedCount { parts.append("已打 \(count) 次") }
    if let level = row.level { parts.append(level.displayName) }
    switch row.suppression {
    case .demoted: parts.append("已降权")
    case .hidden: parts.append("已删除 (隐藏中)")
    case .permanent: parts.append("已忘记 (永久隐藏, 恢复后学习从零开始)")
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
      if overlayChanged {
        // 覆盖层改完后台静默部署编进词库, 无部署按钮/HUD。
        Task.detached(priority: .utility) {
          await HamsterAppDependencyContainer.shared.rimeViewModel.rimeDeploy(silent: true)
        }
      }
      reload()
    } catch {
      ProgressHUD.failed(error.localizedDescription, interaction: false, delay: 2.5)
    }
  }
}
