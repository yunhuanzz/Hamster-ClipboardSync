//
//  InputStatisticsViewController.swift
//  Hamster
//
//  「输入统计」页 (打字与拼音 > 智能输入 > 输入统计详情):
//  本地选词统计的聚合展示 + JSON/CSV 导出 + 清空。
//  数据口径与存储见 HamsterKit.InputStatisticsStore 文件头:
//  纯本地、不上云、不进备份, 开关默认开可关, 最多保留
//  最近 20000 条上屏事件。美术与偏好设置统一: 冷灰画布、
//  白卡大圆角、自绘开关 QiziToggle。
//

import HamsterKeyboardKit
import HamsterKit
import HamsterUIKit
import UIKit

class InputStatisticsViewController: NibLessViewController {
  private let contentStack = UIStackView()
  private var events: [InputStatisticsEvent] = []
  private var flaggedCandidates: [FlaggedCandidate] = []

  override func loadView() {
    title = "输入统计"
    let root = UIView()
    root.backgroundColor = SettingsAppearance.pageBackgroundColor

    let scrollView = UIScrollView()
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.showsVerticalScrollIndicator = false
    root.addSubview(scrollView)

    contentStack.axis = .vertical
    contentStack.spacing = 28
    contentStack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(contentStack)

    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: root.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),

      contentStack.topAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
      contentStack.bottomAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -32),
      contentStack.leadingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
      contentStack.trailingAnchor.constraint(
        equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -20),
      contentStack.widthAnchor.constraint(
        equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40),
    ])
    view = root
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    reload()
  }

  /// 后台读事件文件 (最多 20000 行 JSONL), 主线程渲染。
  private func reload() {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let loaded = InputStatisticsStore.loadAll()
      DispatchQueue.main.async {
        guard let self else { return }
        self.events = loaded.events
        self.flaggedCandidates = loaded.flaggedCandidates
        self.render()
      }
    }
  }

  // MARK: - 渲染

  private func render() {
    for subview in contentStack.arrangedSubviews {
      contentStack.removeArrangedSubview(subview)
      subview.removeFromSuperview()
    }
    let summary = InputStatisticsStore.summary(of: events)

    contentStack.addArrangedSubview(makeSection(
      title: "一致性测试记录",
      footer: "临时测试功能, 默认关。开启期间键盘会记录每次按键、选词和内部状态 (含你打的内容) 到本机文件, 仅存本机、不上传; 同时冻结学习写入 (已有记忆照常参与排序, 不新增/不更新, 关掉自动恢复)。导出文件还会附带 *.custom.yaml 配置内容 (词库选择等生成型配置, 供开发侧对齐环境; 不含词库本体, 但若你在配置里写了自定义内容会一并导出)。引擎词典隔离自收起键盘再弹出后生效。打完一段后收起键盘, 回这里导出 Trace 发给开发侧重放对比。关掉开关会清掉引擎临时副本, 已导出的文件不受影响。「导出含学习快照」默认关: 打开后导出的 Trace 还会附带记录开始时的学习基线 (记忆词、联想、上下文频次、置顶/抑制、引擎词典), 含你打过的内容, 仅存本机、由你手动导出, 供开发侧用同一学习状态重放对比; 不开则排序差异可能源于学习状态无法定性。打开开关即开始新会话, 旧 Trace 文件立即失效; 导出只接受当前版本已落盘的会话, 旧版本会话会被拦截清除。",
      rows: [
        makeRecorderToggleRow(),
        makeRecorderSnapshotToggleRow(),
        makeButtonRow(title: "导出一致性 Trace",
                      action: #selector(exportTraceTapped(_:))),
      ]))

    contentStack.addArrangedSubview(makeSection(
      title: "记录",
      footer: "只在本机记录选词名次、翻页、退格纠错、联想命中, 以及选词当刻展示的前 10 名候选、组字退格重打与锁拼音, 不上云、不进备份。未被选中的候选不标负样本。关掉后停记, 已记数据保留; 最多保留最近 20000 条上屏。",
      rows: [makeToggleRow()]))

    if events.isEmpty {
      contentStack.addArrangedSubview(makeSection(
        title: "概览",
        footer: "还没有统计数据。用栖字打字选词后, 这里会显示首选命中率等指标。",
        rows: [makeValueRow(title: "总上屏", value: "0")]))
    } else {
      contentStack.addArrangedSubview(makeSection(
        title: "概览",
        footer: "名次为显示名次 (1 = 首选); 首选命中率与平均名次只算候选选词/整段上屏, 联想与常用语不混入。翻页含展开候选网格与横滑加载下一批; 退格只算上屏后 30 秒内删掉刚上屏文字。联想命中率 = 点选联想次数 / 联想展示后有下一次上屏的次数。首音节只读声母 = 上屏候选的首音节只消耗声母、其余音节全拼吃满输入的次数 (自动检测, 导出里 category=initial-only)。",
        rows: [
          makeValueRow(title: "总上屏", value: "\(summary.totalCommits)"),
          makeValueRow(
            title: "首选命中率",
            value: percentText(summary.firstChoiceRate)
              + " (\(summary.rankedCommits) 次选词)"),
          makeValueRow(title: "平均选词名次", value: rankText(summary.averageRank)),
          makeValueRow(
            title: "翻页率",
            value: percentText(summary.pageFlipRate)
              + " (共 \(summary.totalPageFlips) 次)"),
          makeValueRow(
            title: "退格率",
            value: percentText(summary.backspaceRate)
              + " (共删 \(summary.totalBackspaceCorrections) 字)"),
          makeValueRow(
            title: "联想命中率",
            value: percentText(summary.predictionHitRate)
              + " (\(summary.predictionHitCount)/\(summary.predictionShownCount))"),
          makeValueRow(
            title: "首音节只读声母",
            value: "\(summary.initialOnlyCount) 次"),
          makeValueRow(
            title: "锁拼音",
            value: "\(summary.lockedCommitCount) 次上屏 · 共 \(summary.totalLockedSyllables) 个音节"),
          makeValueRow(
            title: "组字退格重打",
            value: "退格 \(summary.totalCompositionBackspaces) 次 · 重打 \(summary.retypedInCompositionCount) 次 · 删后重打 \(summary.retypedAfterCorrectionCount) 次"),
          makeValueRow(
            title: "智能纠错",
            value: {
              let diag = TypingDiagnostics.loadSummary()
              return "展示 \(diag?.toleranceShown ?? 0) 次 · 选中 \(diag?.toleranceHit ?? 0) 次"
            }()),
        ]))

      let topWords = InputStatisticsStore.topLowRankWords(in: events)
      contentStack.addArrangedSubview(makeSection(
        title: "高频低排名词",
        footer: topWords.isEmpty
          ? "暂无: 同一个词选中至少 2 次且平均名次不在首位时会出现在这里, 是排序最该修的词。"
          : "打得多却总不在首位的词, 排序最该修的就是它们。",
        rows: topWords.isEmpty
          ? [makeValueRow(title: "暂无", value: "")]
          : topWords.map { word in
            makeValueRow(
              title: word.word,
              subtitle: word.pinyin ?? word.code,
              value: "\(word.count) 次 · 平均第 \(rankText(word.averageRank)) 名")
          }))
    }

    contentStack.addArrangedSubview(makeFlaggedSection())

    contentStack.addArrangedSubview(makeSection(
      title: "数据",
      footer: "导出 JSON 含每条上屏的编码、词、名次、翻页、退格、联想、布局与日期, 选词当刻展示的前 10 名候选与实际选中、组字退格重打、锁拼音音节 (未选候选不标负样本), 当前抑制词列表 (删除/降权的词), 以及坏候选标记 (flaggedCandidates); CSV 第一节上屏事件、第二节坏候选标记。分享到哪里由你决定。",
      rows: [
        makeButtonRow(title: "导出 JSON", action: #selector(exportJSONTapped(_:))),
        makeButtonRow(title: "导出 CSV", action: #selector(exportCSVTapped(_:))),
        makeButtonRow(
          title: "清空统计数据", destructive: true,
          action: #selector(clearTapped(_:))),
      ]))
  }

  /// 坏候选标记区: 总数 + 最近 50 条 (新到旧), 每行
  /// 编码 -> 最终选中词 (名次), 副标题给标记时前三名与
  /// 上一段上屏词。完整前 10 名在导出里。
  private func makeFlaggedSection() -> UIView {
    let recent = Array(flaggedCandidates.suffix(50).reversed())
    let initialOnlyFlagged = flaggedCandidates.filter {
      $0.category == InputStatisticsStore.initialOnlyCategory
    }.count
    var rows: [UIView] = [
      makeValueRow(title: "已标记", value: "\(flaggedCandidates.count) 组"),
      makeValueRow(title: "其中首音节只读声母", value: "\(initialOnlyFlagged) 组"),
    ]
    rows += recent.map { flagged in
      makeValueRow(
        title: flaggedTitle(flagged),
        subtitle: flaggedSubtitle(flagged),
        value: flaggedOutcomeText(flagged))
    }
    return makeSection(
      title: "坏候选标记",
      footer: flaggedCandidates.isEmpty
        ? "候选排得不对时, 展开候选点旗帜钮, 或长按候选栏拼音行, 就能把这组候选标记下来; 随后选的词会一并记下, 导出统计时带上。标记不受上面的输入统计开关影响, 最多保留最近 500 组, 清空统计时一并清掉。"
        : "展开候选点旗帜钮或长按拼音行标记; 每行是编码与最终选中词, 完整前 10 名候选在导出里。最多保留最近 500 组, 清空统计时一并清掉。",
      rows: rows)
  }

  private func flaggedTitle(_ flagged: FlaggedCandidate) -> String {
    if let chosen = flagged.chosenWord {
      return "\(flagged.code) → \(chosen)"
    }
    return flagged.code
  }

  private func flaggedSubtitle(_ flagged: FlaggedCandidate) -> String {
    var parts = [flagged.candidates.prefix(3).joined(separator: " / ")]
    if let previous = flagged.previousWord, !previous.isEmpty {
      parts.append("上文 \(previous)")
    }
    if flagged.category == InputStatisticsStore.initialOnlyCategory {
      parts.append("首音节只读声母")
    }
    parts.append(flagged.layout == "9" ? "九键" : "26键")
    parts.append(flagged.day)
    return parts.filter { !$0.isEmpty }.joined(separator: " · ")
  }

  private func flaggedOutcomeText(_ flagged: FlaggedCandidate) -> String {
    switch flagged.outcome {
    case "committed":
      return flagged.chosenRank.map { "第 \($0) 名" } ?? "已选词"
    case "cancelled":
      return "已取消"
    default:
      return "待定稿"
    }
  }

  private func percentText(_ rate: Double?) -> String {
    guard let rate else { return "—" }
    return String(format: "%.1f%%", rate * 100)
  }

  private func rankText(_ rank: Double?) -> String {
    guard let rank else { return "—" }
    return String(format: "%.2f", rank)
  }

  // MARK: - 动作

  @objc private func exportTraceTapped(_ sender: UIControl) {
    // 导出双验 (262): 只导出当前版本已落盘会话。
    // 旧版本/旧会话残留文件拦截并清除, 不再按导出
    // 时刻命名掩盖记录时刻 (261 曾导出 259 旧会话)。
    switch TestRecorder.exportableTrace() {
    case .ok(let data, let build, let recordedAt):
      let parser = ISO8601DateFormatter()
      parser.formatOptions = [.withInternetDateTime]
      let stamp = parser.date(from: recordedAt) ?? Date()
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.dateFormat = "yyyyMMdd-HHmmss"
      share(
        data: data,
        fileName: "qizi-consistency-\(build)-"
          + "\(formatter.string(from: stamp)).json",
        sender: sender)
    case .missing:
      showExportError("还没有 Trace 文件。先打开一致性测试记录, 用键盘打一段, 收起键盘后再回来导出。")
    case .staleBuild(let traceBuild, let recordedAt, let currentBuild):
      showExportError("这份 Trace 是旧版本 build \(traceBuild) 的会话 (记录于 \(recordedAt)), 当前版本 build \(currentBuild), 已清除失效文件。请在当前版本重新打开记录, 用键盘打一段, 收起键盘后再导出。")
    case .sessionNotFlushed(let state):
      showExportError("新会话还没有落盘 (状态: \(state))。先用键盘打一段并收起键盘, 再回来导出。旧会话文件不会再被当作新会话导出。")
    case .unreadable:
      showExportError("Trace 文件损坏或格式不认识, 无法校验会话。请重新打开记录, 用键盘打一段, 收起键盘后再导出。")
    }
  }

  @objc private func exportJSONTapped(_ sender: UIControl) {
    // 先重新读一遍落盘数据再导出: 页面打开后键盘新记的
    // 事件也要带上, 且不依赖 viewWillAppear 时的快照。
    let loaded = InputStatisticsStore.loadAll()
    events = loaded.events
    flaggedCandidates = loaded.flaggedCandidates
    guard let data = InputStatisticsStore.exportJSON(
      events: events, flaggedCandidates: flaggedCandidates) else {
      showExportError("统计数据生成失败，请重试。")
      return
    }
    share(data: data, fileName: exportFileName(extension: "json"), sender: sender)
  }

  @objc private func exportCSVTapped(_ sender: UIControl) {
    let csv = InputStatisticsStore.exportCSV(
      events: events, flaggedCandidates: flaggedCandidates)
    share(
      data: Data(csv.utf8), fileName: exportFileName(extension: "csv"), sender: sender)
  }

  private func exportFileName(extension fileExtension: String) -> String {
    // 带时分秒: 同名文件反复覆盖时, 分享目标 (文件/微信)
    // 可能拿到旧缓存或直接拒绝; 每次导出都是新文件。
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    return "qizi-input-statistics-\(formatter.string(from: Date())).\(fileExtension)"
  }

  private func showExportError(_ message: String) {
    let alert = UIAlertController(
      title: "导出失败", message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "好", style: .default))
    present(alert, animated: true)
  }

  private func share(data: Data, fileName: String, sender: UIControl) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      // 写文件失败必须让用户看见, 不能点了没反应。
      showExportError("文件写入失败：\(error.localizedDescription)")
      return
    }
    let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
    // popover 锚点用整页 view: sender 可能是已重排的行,
    // bounds 坐标在 iPad 上会指错位置甚至不弹出。
    activity.popoverPresentationController?.sourceView = view
    activity.popoverPresentationController?.sourceRect = CGRect(
      x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
    present(activity, animated: true)
  }

  @objc private func clearTapped(_ sender: UIControl) {
    let alert = UIAlertController(
      title: "清空统计数据?",
      message: "本机记录的全部输入统计与坏候选标记会被删掉, 不能恢复。开关状态不受影响。",
      preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
    alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
      InputStatisticsStore.clearAll()
      self?.events = []
      self?.flaggedCandidates = []
      self?.render()
    })
    alert.popoverPresentationController?.sourceView = sender
    alert.popoverPresentationController?.sourceRect = sender.bounds
    present(alert, animated: true)
  }

  // MARK: - 行与分组卡 (与偏好设置同一套)

  private func makeSection(title: String, footer: String, rows: [UIView]) -> UIView {
    let titleLabel = UILabel()
    titleLabel.text = title
    titleLabel.font = SettingsAppearance.sectionFont
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.textColor = SettingsAppearance.ink3

    let card = UIView()
    card.backgroundColor = SettingsAppearance.cardBackgroundColor
    card.layer.cornerRadius = 24
    card.clipsToBounds = true
    let cardStack = UIStackView()
    cardStack.axis = .vertical
    cardStack.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(cardStack)
    NSLayoutConstraint.activate([
      cardStack.topAnchor.constraint(equalTo: card.topAnchor),
      cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
      cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
    ])
    for (index, row) in rows.enumerated() {
      if index > 0 {
        cardStack.addArrangedSubview(makeHairline())
      }
      cardStack.addArrangedSubview(row)
    }

    let footerLabel = UILabel()
    footerLabel.text = footer
    footerLabel.font = SettingsAppearance.sectionFont
    footerLabel.adjustsFontForContentSizeCategory = true
    footerLabel.textColor = SettingsAppearance.ink3
    footerLabel.numberOfLines = 0

    let section = UIStackView(arrangedSubviews: [titleLabel, card, footerLabel])
    section.axis = .vertical
    section.spacing = 8
    section.setCustomSpacing(10, after: card)
    return section
  }

  private func makeHairline() -> UIView {
    let line = UIView()
    line.backgroundColor = SettingsAppearance.hairline
    line.heightAnchor.constraint(equalToConstant: 1).isActive = true
    let container = UIView()
    container.addSubview(line)
    line.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      line.topAnchor.constraint(equalTo: container.topAnchor),
      line.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
      line.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    ])
    return container
  }

  private func makeTitleLabel(_ text: String) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = SettingsAppearance.rowTitleFont
    label.adjustsFontForContentSizeCategory = true
    label.textColor = SettingsAppearance.ink
    label.numberOfLines = 0
    return label
  }

  private func makeToggleRow() -> UIView {
    let toggle = QiziToggle()
    toggle.setOn(UserDefaults.hamster.inputStatisticsEnabled, animated: false)
    toggle.accessibilityLabel = "输入统计"
    toggle.addAction(UIAction { [weak toggle] _ in
      guard let toggle else { return }
      UserDefaults.hamster.inputStatisticsEnabled = toggle.isOn
    }, for: .valueChanged)

    let row = UIStackView(arrangedSubviews: [makeTitleLabel("输入统计"), toggle])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 12
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
    return row
  }

  private func makeRecorderToggleRow() -> UIView {
    let toggle = QiziToggle()
    toggle.setOn(UserDefaults.hamster.consistencyRecorderEnabled,
                 animated: false)
    toggle.accessibilityLabel = "一致性测试记录"
    toggle.addAction(UIAction { [weak toggle] _ in
      guard let toggle else { return }
      UserDefaults.hamster.consistencyRecorderEnabled = toggle.isOn
      if toggle.isOn {
        // 开记录 = 新会话: 立即失效旧 trace 文件,
        // 导出只接受本会话落盘后的文件 (含防旧版本
        // 会话残留被误导出)。
        TestRecorder.invalidateTraceForNewSession()
      } else {
        // 关记录: 清引擎 userdb 临时副本, 真词典从未被写。
        // trace 文件保留供导出 (标记仍为 flushed)。
        TestRecorder.removeRecorderUserDataCopy()
      }
    }, for: .valueChanged)

    let row = UIStackView(
      arrangedSubviews: [makeTitleLabel("一致性测试记录"), toggle])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 12
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
    return row
  }

  private func makeRecorderSnapshotToggleRow() -> UIView {
    let toggle = QiziToggle()
    toggle.setOn(UserDefaults.hamster.consistencyRecorderSnapshotEnabled,
                 animated: false)
    toggle.accessibilityLabel = "导出含学习快照"
    toggle.addAction(UIAction { [weak toggle] _ in
      guard let toggle else { return }
      UserDefaults.hamster.consistencyRecorderSnapshotEnabled = toggle.isOn
    }, for: .valueChanged)

    let row = UIStackView(
      arrangedSubviews: [makeTitleLabel("导出含学习快照"), toggle])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 12
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
    return row
  }

  private func makeValueRow(title: String, subtitle: String? = nil, value: String) -> UIView {
    let titleLabel = makeTitleLabel(title)
    let textStack = UIStackView(arrangedSubviews: [titleLabel])
    textStack.axis = .vertical
    textStack.spacing = 2
    if let subtitle, !subtitle.isEmpty {
      let subtitleLabel = UILabel()
      subtitleLabel.text = subtitle
      subtitleLabel.font = SettingsAppearance.sectionFont
      subtitleLabel.adjustsFontForContentSizeCategory = true
      subtitleLabel.textColor = SettingsAppearance.ink3
      textStack.addArrangedSubview(subtitleLabel)
    }

    let valueLabel = UILabel()
    valueLabel.text = value
    valueLabel.font = SettingsAppearance.rowSecondaryFont
    valueLabel.adjustsFontForContentSizeCategory = true
    valueLabel.textColor = SettingsAppearance.ink4
    valueLabel.textAlignment = .right
    valueLabel.numberOfLines = 0
    valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    let row = UIStackView(arrangedSubviews: [textStack, valueLabel])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 12
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
    return row
  }

  private func makeButtonRow(
    title: String, destructive: Bool = false, action: Selector
  ) -> UIView {
    let row = UIControl()
    row.accessibilityLabel = title
    row.accessibilityTraits = .button
    let label = makeTitleLabel(title)
    if destructive {
      label.textColor = .systemRed
    }
    label.translatesAutoresizingMaskIntoConstraints = false
    label.isUserInteractionEnabled = false
    row.addSubview(label)
    NSLayoutConstraint.activate([
      label.topAnchor.constraint(equalTo: row.topAnchor, constant: 16),
      label.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -16),
      label.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 20),
      label.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -20),
      row.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
    ])
    row.addTarget(self, action: action, for: .touchUpInside)
    return row
  }
}
