//
//  KeyboardToolbarView.swift
//
//
//  Created by morse on 2023/8/19.
//

import Combine
import HamsterKit
import HamsterUIKit
import OSLog
import UIKit

/**
 键盘工具栏

 用于显示：
 1. 候选文字，包含横向部分文字显示及下拉显示全部文字
 2. 常用功能视图

 工具栏左侧菜单 (点左上角图标打开, 仿微信输入法):
 4 列宫格面板, 含剪贴板 / 常用语 / 切换26键·九宫格 /
 定制工具栏 / 设置 (共 5 格)。
 格子图标是开关: 点一下打开菜单, 再点一下关闭; 打开时有 0.2s
 淡入 + 上滑动画。⌄ 按钮只负责收起键盘。
 工具栏按钮: 6 个工具 (剪贴板 / 常用语 / 切换26键·九宫格 /
 立即同步 / 设置 / 常用语管理) 都可上栏, 通过"定制工具栏"
 自由拖动排序、池子点按开关固定 (墨盘=已上栏); 顺序存在共享
 UserDefaults (toolbarToolsOrder), 且顺序是工具栏成员的唯一事实来源
 (ITEM 2 修复: 拿掉 = 从顺序里删掉, 渲染/池子墨盘只看顺序, 不再另由
 可见集合决定, 任何重建/迁移/拖动保存都不会把已拿掉的工具复活;
 只有显式点按加入 / 池子拖入 / 点"恢复默认" 能把它加回来)。
 第 14 轮起"立即同步剪贴板"和"常用语管理"不在菜单宫格里
 (剪贴板面板里本来就有立即同步药丸按钮, 常用语面板里本来就
 能编辑/删除, 添加走常用语管理面板), 但仍是可上栏的工具 (工具池里还在),
 工具栏按钮与菜单格子是两套注册表, 见 menuTiles() /
 toolbarToolDefinitions()。
 每个工具还有一侧属性 (左/右, toolbarToolSides, 第 9 轮):
 长按拖到工具栏左半区进左侧、右半区进右侧, 松手保存;
 格子图标钉死最左、收起键盘 (⌄) 钉死最右。
 第 5 轮的左/中/右三分区被换掉, 是因为那版面板只是个只能排序的
 下拉列表、用户说"完全没用", 不是他不要左右摆放——这次做对:
 可视化拖动到左/右半区, 定制面板里也按左/右侧分组显示。
 收起键盘 (⌄) 是钉死在工具栏最右的固定按钮, 不参与排序、
 不在菜单格子里、也不在可定制工具里 (第 7 轮, 用户要求)。
 第 6 轮起不再用左/中/右分区 (toolbarToolZones 留着不用, 不删已存数据)。
 第 13 轮: 定制面板不再画放大的工具栏复制品, 而是顶贴工具栏底边、
 只盖住按键区; 打开面板时工具栏本身进入编辑态 (晃动),
 长按拖动换位/换侧、贴边吸附都在工具栏本体上 (第 12 轮面板顶行
 的那套行为搬过来), 面板只剩两行连续横滑的工具池 + ✓ + 恢复默认。
 */
/// 工具栏圆形钮: 视觉直径 35pt (小而美, build-100 反馈),
/// 触摸热区扩到 HIG 最小 44×44pt (apple_design buttons/accessibility:
/// 视觉可以小, 命中区不能小于 44)。图标由 UIButton 居中。
final class QiziToolCircleButton: UIButton {
  static let diameter: CGFloat = 35
  /// 工具按钮的原始触摸跟踪 (仅工具按钮设置, 菜单/收起钮
  /// 不设): 工具栏靠它区分点按与拖动——UIButton 的
  /// touchUpInside 只知道松手在不在钮内, 不知道手指
  /// 移动过没有、按了多久, 拖动松手落在钮内就会误触发
  /// 工具。回调给的是按钮坐标系里的触摸点。
  var onTouchBegan: ((CGPoint) -> Void)?
  var onTouchMoved: ((CGPoint) -> Void)?

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    let minTarget: CGFloat = 44
    let dx = max(0, minTarget - bounds.width) / 2
    let dy = max(0, minTarget - bounds.height) / 2
    return bounds.insetBy(dx: -dx, dy: -dy).contains(point)
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    if let touch = touches.first { onTouchBegan?(touch.location(in: self)) }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesMoved(touches, with: event)
    if let touch = touches.first { onTouchMoved?(touch.location(in: self)) }
  }
}

class KeyboardToolbarView: NibLessView {
  private let appearance: KeyboardAppearance
  private let actionHandler: KeyboardActionHandler
  private let keyboardContext: KeyboardContext
  private var rimeContext: RimeContext
  private var style: CandidateBarStyle
  private var userInterfaceStyle: UIUserInterfaceStyle
  private var oldBounds: CGRect = .zero
  private var subscriptions = Set<AnyCancellable>()

  /// 常用功能项: 左上角菜单按钮 (点开宫格菜单)。点按时系统自动高亮图标。
  lazy var iconButton: UIButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziMark.image(size: QiziIcons.toolbarIconSize + 4, bold: true), for: .normal) // 栖字标记菜单钮 (B 版加粗笔画, 与填充工具图标同重量)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(menuButtonTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(menuButtonTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()

  /// 解散键盘 Button (plain 下箭头 ⌄, 与工具栏其他按钮同一套 18pt SF Symbols)。
  lazy var dismissKeyboardButton: UIButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.dismissKeyboard, size: QiziIcons.toolbarIconSize + 4), for: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(dismissKeyboardTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(dismissKeyboardTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()

  /// 剪贴板 Button (最近剪贴板历史)
  lazy var clipboardButton: UIButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.clipboard, size: QiziIcons.toolbarIconSize + 4), for: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(clipboardButtonTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(clipboardButtonTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()

  /// 常用语 Button
  lazy var phrasesButton: UIButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.phrases, size: QiziIcons.toolbarIconSize + 4), for: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(phrasesButtonTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(phrasesButtonTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()

  /// 切换 26 键/九宫格 Button (图标与菜单格子一致: keyboard)。
  lazy var switchLayoutButton: UIButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.switchLayout, size: QiziIcons.toolbarIconSize + 4), for: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(switchLayoutButtonTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(switchLayoutButtonTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()

  /// 立即同步剪贴板 Button。
  lazy var syncNowButton: UIButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.syncNow, size: QiziIcons.toolbarIconSize + 4), for: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(syncNowButtonTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(syncNowButtonTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()

  /// 设置 Button (打开 App)。
  lazy var settingsButton: UIButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.settings, size: QiziIcons.toolbarIconSize + 4), for: .normal)
    button.tintColor = style.toolbarButtonFrontColor
    button.backgroundColor = style.toolbarButtonBackgroundColor
    button.addTarget(self, action: #selector(settingsButtonTouchDownAction), for: .touchDown)
    button.addTarget(self, action: #selector(settingsButtonTouchUpAction), for: .touchUpInside)
    button.addTarget(self, action: #selector(touchCancel), for: .touchCancel)
    button.addTarget(self, action: #selector(touchCancel), for: .touchUpOutside)
    return button
  }()


  /// 微信式粘贴提示行: 剪贴板文字在左 (点按粘贴), 右侧 ⌄ 展开 + X 关闭并排。
  /// 展示时工具栏其他按钮暂时隐藏。只在未输入时显示。
  /// 行本身透明 (不要药丸底): 直接落在工具栏区域已有的键盘底色上,
  /// 文字 + ⌄ + ✕ 直接贴在灰底上 (仿微信); 白色圆角条在深浅模式都难看。
  private lazy var pasteRowView: UIView = {
    let view = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .clear
    view.isHidden = true
    return view
  }()

  /// 粘贴行右锚点: 临时图标 (复制/图片/撤回) 在时给它们留位,
  /// 文字截断让位, 图标不压字 (见 updatePasteRowTrailingInset)。
  private var pasteRowTrailingConstraint: NSLayoutConstraint?

  /// 粘贴提示行左侧标识图标: 复制内容 #1 双页叠影
  /// (2026-12-25 预览定版; 与剪贴板工具图标 #2 夹板线描
  /// 区分), 黑色 .label。图片行换山景相框 (不改)。
  /// 一眼看出这行是复制来的内容, 不是 RIME 候选词。纯展示, 不接收触摸。
  private lazy var pasteRowIconView: UIImageView = {
    let imageView = UIImageView()
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.image = QiziIcons.image(QiziIcons.tempCopy, size: QiziIcons.bottomBarIconSize)
    imageView.tintColor = .label
    imageView.contentMode = .scaleAspectFit
    imageView.isUserInteractionEnabled = false
    return imageView
  }()

  /// 粘贴提示行右侧: 向下箭头 ⌄ (微信式, 点按展开复制内容、分段粘贴)。
  /// 注意: 微信里的这个 ⌄ 是展开复制内容、智能分段、选一段粘贴, 不是隐藏键盘
  /// (第 3 轮把它做成隐藏键盘是理解错了); 隐藏键盘只作为工具栏工具。
  private lazy var pasteRowExpandButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.dismissKeyboard, size: QiziIcons.toolbarIconSize + 4), for: .normal)
    button.accessibilityLabel = "展开复制内容"
    button.tintColor = .label
    button.addTarget(self, action: #selector(pasteRowExpandTapped), for: .touchUpInside)
    return button
  }()

  /// 粘贴提示行中间: 剪贴板文字 (单行截断, 点按粘贴)。
  /// 16pt medium (build-109 反馈: 跟候选字号 20 走太大,
  /// 一行塞不下几个字; 16 比次选小一档、仍一眼可读)。
  private lazy var pasteRowTextButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
    button.titleLabel?.lineBreakMode = .byTruncatingTail
    button.titleLabel?.numberOfLines = 1
    button.setTitleColor(.label, for: .normal)
    button.contentHorizontalAlignment = .left
    // 文字区先让宽截断, 两侧图标位由约束常驻保留不重叠。
    button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    button.titleEdgeInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 6)
    button.addTarget(self, action: #selector(pasteRowTextTapped), for: .touchUpInside)
    return button
  }()

  /// 粘贴提示行右侧: X (关闭提示, 相同内容不再重复提示)。
  private lazy var pasteRowCloseButton: UIButton = {
    let button = UIButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.image(QiziIcons.xmark, size: QiziIcons.bottomBarIconSize), for: .normal)
    button.accessibilityLabel = "关闭粘贴提示"
    button.tintColor = .label
    button.addTarget(self, action: #selector(pasteRowCloseTapped), for: .touchUpInside)
    return button
  }()

  /// 粘贴提示行当前展示的剪贴板文本 (nil 表示未展示)
  private var clipboardChipText: String?
  /// 当前剪贴板 changeCount (整数, 读它不弹"粘贴自xxx"横幅)。
  /// 忽略记录以它为准: 剪贴板一换内容它就移动, 忽略即失效。
  private var currentPasteboardChangeCount: Int {
    #if canImport(UIKit)
      return UIPasteboard.general.changeCount
    #else
      return -1
    #endif
  }
  /// 上次读取剪贴板内容时的 changeCount。只在 changeCount 变化时才重读剪贴板
  /// (读剪贴板会弹"粘贴自xxx"横幅), 其余时候只用缓存展示, 绝不重复读。
  /// -1 表示从未读过。
  private var lastChipChangeCount: Int = -1
  /// 上次读到的剪贴板文本缓存 (打字/输入变化时只用缓存展示, 不读剪贴板)。
  private var lastReadPasteboardText: String?
  /// 粘贴提示行是否正在展示 (展示时工具栏其他按钮暂时隐藏)。
  private var isPasteRowVisible = false
  /// 粘贴提示行当前展示的是图片 (true) 还是文字 (false)。
  /// 图片行: 左侧 photo 图标 + "拷贝的图片"文字, 右侧 ⌄ 藏起来 (图片没有分段),
  /// 点文字打开图片面板, 点 X / 打字时折成右侧临时图片图标
  /// (用户 2026-11-27: 新图片先在左边图标+文字提醒, 没马上查看才放右侧临时图标)。
  private var isPasteRowShowingImage = false

  /// 工具栏长按拖动 (第 8 轮): 长按任一工具图标可横向拖动换位,
  /// 松手即保存顺序。拿掉工具不再靠红色删除徽标 (已移除):
  /// 在定制面板工具池里点按已上栏的 墨盘贴纸即取消固定,
  /// 再点按重新固定。菜单格子图标与 ⌄ 不挂长按。
  /// 第 9 轮: 长按即进定制态——全部工具图标像 iOS 主屏幕编辑态一样
  /// 晃动; 拖到工具栏左半区进左侧、右半区进右侧, 松手保存
  /// 侧 + 顺序并退出定制态; 原地长按松手留在定制态,
  /// 3 秒无操作自动退出 (点格子图标/⌄/重建工具栏也退出)。
  private var toolbarDraggedToolID: String?
  private var toolbarDragStartX: CGFloat = 0
  private var toolbarDragMoved = false
  /// 工具栏长按拖动的浮层快照 (跟手指走, 第 14 轮): .began 时从被拖按钮
  /// 拍一张, 原按钮 alpha 0 留在栈里当"活占位坑" (其余按钮随手指实时
  /// 换位), 快照中心 = 手指位置 - 抓起偏移 (不跳变); 松手时飞回按钮
  /// 落点再消失。之前没有快照, 图标只在原位放大 1.15×、不跟手指,
  /// y 还钉在行中心线上, 用户感觉"手指在哪图标不在哪"。
  /// 本次工具按钮按压的跟踪 (点按判定): 按下时刻/起点/
  /// 是否移动超过阈值。点按只在「快速松手 + 没移动 +
  /// 不在编辑态/拖动中」时触发工具; 其余一律不触发
  /// (见 shouldFireToolbarTool)。
  private var toolbarTouchToolID: String?
  private var toolbarTouchBeganAt: TimeInterval = 0
  private var toolbarTouchStartPoint: CGPoint = .zero
  private var toolbarTouchMoved = false
  /// 上一次拖动结束时刻: 拖动松手后 0.5 秒内的 touchUp
  /// 是拖动带出来的, 不触发工具 (长按 cancelsTouches 的
  /// 双保险)。
  private var toolbarDragEndedAt: TimeInterval = 0
  /// 长按拿起时长: 普通态 0.35s (与工具池贴纸一致),
  /// 编辑态 (晃动/定制面板开着) 0.1s 近乎即时拿起——
  /// 编辑态里触摸图标就是要拖, 不该先等长按判定。
  private static let toolbarLongPressDuration: TimeInterval = 0.35
  private static let toolbarEditLongPressDuration: TimeInterval = 0.1
  /// 点按移动容限: 超过即视为拖动意图, 松手不触发工具。
  private static let toolbarTapMoveTolerance: CGFloat = 10
  private var toolbarDragSnapshot: UIView?
  /// 抓起瞬间手指相对快照中心的偏移 (拖动全程带着, 快照不跳到手指中心)。
  private var toolbarDragGrabOffset: CGPoint = .zero
  /// 定制态 (晃动) 是否开着。
  private var isToolbarCustomizeMode = false
  /// 定制态无操作自动退出定时器 (3 秒)。
  private var toolbarCustomizeModeTimer: Timer?

  /// 定制面板是否开着 (第 13 轮): 开着时工具栏本身就是被编辑的那行,
  /// exitToolbarCustomizeMode() 在此期间不生效, 免得 3 秒定时器或
  /// rebuildToolbarButtons() 把编辑态关掉; 面板关闭时
  /// (dismissCustomizePanel) 先清掉这个标记再退出编辑态。
  private var customizePanelOpen = false
  /// 池子贴纸拖到真实工具栏上时的占位坑 (插进左/右组栈里表示落点)。
  private var poolDropPlaceholder: UIView?
  /// 池子贴纸拖到真实工具栏上时的落点 (侧 + 组内下标)。
  private var poolDropTarget: (isRight: Bool, index: Int)?
  /// 工具栏拖动本次进入的贴边吸附侧 (nil = 未吸附), 进区只震一次。
  private var toolbarDragSnappedRight: Bool?
  /// 工具栏拖动贴边吸附区宽度 (与第 12 轮定制面板顶行一致)。
  private static let toolbarSnapEdgeWidth: CGFloat = 48

  /// 当前展示的文本列表面板 (剪贴板 / 常用语), 覆盖在键盘根视图上
  private var textListPanel: KeyboardTextListPanelView?

  /// 当前展示的定制工具栏面板, 覆盖在键盘根视图上
  private var customizePanel: KeyboardToolbarCustomizePanelView?

  /// 当前展示的功能菜单宫格面板, 覆盖在键盘根视图上
  private var menuPanel: KeyboardToolbarMenuPanelView?

  /// 菜单内正在调节的档位项 id (键盘高度/候选字号/震动反馈)。
  private var adjustingTileID: String?

  /// 当前展示的粘贴内容分段展开面板, 覆盖在键盘根视图上
  private var segmentsPanel: KeyboardPasteSegmentsPanelView?

  /// 当前展示的"拷贝的图片"面板, 覆盖在键盘根视图上 (仿微信输入法)
  private var imagePastePanel: KeyboardImagePastePanelView?

  /// 当前展示的剪贴板全文展开视图, 覆盖在键盘根视图上 (长按剪贴板条目打开;
  /// 关闭后回到底下的剪贴板面板, 第 17 轮第 6 项)
  private var expandedClipboardView: KeyboardClipboardExpandedView?

  /// 临时复制工具图标 (第 17 轮第 5 项, 反馈修): 粘贴提示行正在展示时用户开始打字,
  /// 折叠为工具栏临时图标: 自绘 #1 双页叠影 (2026-12-25 预览
  /// 定版, 与粘贴提示行文字图标同一枚) vs 剪贴板工具的
  /// #2 夹板线描; 与相邻临时图片/撤回同款 35pt 圆形气泡
  /// (applyQiziToolCircleStyle 同一套底色/玻璃)。
  /// 点按打开复制内容 (分段面板), 打开后无论粘贴与否图标都收掉 (一次性)。
  private lazy var tempCopyButton: QiziToolCircleButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.tempCopy, size: 19), for: .normal)
    button.accessibilityLabel = "打开复制内容"
    button.tintColor = style.toolbarButtonFrontColor
    button.isHidden = true
    button.addTarget(self, action: #selector(tempCopyButtonTapped), for: .touchUpInside)
    return button
  }()

  /// 临时复制图标的纵向锚点 (两条互斥, 见 updateTempCopyVerticalAnchor):
  /// 候选栏在展示时钉在拼音行内 (top+12, 第 17 轮设计);
  /// 工具栏在展示时与工具行垂直居中 (commonFunctionBar.centerY)。
  /// 只钉 top+12 是 build #50 的位置 bug: 打字停后候选栏收起、工具栏
  /// 回来, 图标还留在拼音行高度, 比工具行高约 13pt, 看着飘在中间。
  private var tempCopyCenterYPhoneticConstraint: NSLayoutConstraint?
  private var tempCopyCenterYToolbarConstraint: NSLayoutConstraint?

  /// 临时撤回图标 (上滑回退整段删除后出现, 防误删): 与临时复制图标
  /// 同一套瞬态模式——不在 toolbarToolDefinitions、不进菜单、不进定制池;
  /// 自绘回转箭头 + 与工具栏一致的 35pt 圆形气泡
  /// (2026-12-25 预览: 原裸图标补气泡, 样式走
  /// applyQiziToolCircleStyle 与工具钮同一套底色/玻璃)。
  /// 位置在右侧固定工具组左侧, 临时复制图标同时在时排在
  /// 它左边 (见 updateTransientButtonsLayout)。
  /// 点按把快照文本原样插回光标处 (走 insertPastedText, 不经过 RIME)。
  private lazy var undoDeleteButton: QiziToolCircleButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.undoDelete, size: 18), for: .normal)
    button.accessibilityLabel = "撤回删除"
    button.tintColor = style.toolbarButtonFrontColor
    button.isHidden = true
    button.addTarget(self, action: #selector(undoDeleteButtonTapped), for: .touchUpInside)
    return button
  }()

  /// 撤回快照的横向锚点 (两条互斥, 见 updateTransientButtonsLayout):
  /// 临时复制图标在时贴它左边, 不在时直接贴右侧工具组左边。
  private var undoTrailingToTempCopyConstraint: NSLayoutConstraint?
  private var undoTrailingToRightStackConstraint: NSLayoutConstraint?

  /// 撤回图标对应的删除快照 (与控制器里的 undoDeleteSnapshot 同步,
  /// 以控制器的通知为准; 只在图标展示时有值)。
  private var undoDeleteText: String?

  // 临时复制图标: 自绘 #1 双页叠影 (见 tempCopyButton /
  // QiziIconSet.tempCopy), 不借 SF doc.on.doc 近似形。

  /// 折叠进临时图标的那条复制内容 (nil 表示没有折叠态)。
  private var tempCopyText: String?

  /// 临时图片图标: 跨设备图片同步过来、提示行收起后在
  /// 工具栏右侧工具组左侧暂存 (仿微信输入法)。
  /// 自绘 #1 山景相框 (2026-12-25 预览定版) 放在与工具栏
  /// 一致的 35pt 圆形气泡里 (样式走 applyQiziToolCircleStyle;
  /// 预览绿圈只是标注, 不画)。左侧「拷贝的图片」提示行
  /// 图标不改。与临时复制图标同一套瞬态模式——不在
  /// toolbarToolDefinitions、不进菜单、不进定制池。
  /// 位置在临时复制图标左侧 (见 updateTransientButtonsLayout)。
  /// 点按打开"拷贝的图片"面板; 打开后图标收掉 (一次性, 与临时复制同款)。
  private lazy var tempImageButton: QiziToolCircleButton = {
    let button = QiziToolCircleButton(type: .custom)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.setImage(QiziIcons.symbolImage(QiziIcons.tempImage, size: 19), for: .normal)
    button.accessibilityLabel = "拷贝的图片"
    button.tintColor = style.toolbarButtonFrontColor
    button.isHidden = true
    button.addTarget(self, action: #selector(tempImageButtonTapped), for: .touchUpInside)
    return button
  }()

  /// 临时图片图标的横向锚点 (两条互斥, 见 updateTransientButtonsLayout):
  /// 临时复制图标在时贴它左边, 不在时直接贴右侧工具组左边。
  private var imageTrailingToTempCopyConstraint: NSLayoutConstraint?
  private var imageTrailingToRightStackConstraint: NSLayoutConstraint?

  /// 临时撤回图标的第三条横向锚点: 临时图片图标在时贴它左边
  /// (见 updateTransientButtonsLayout)。
  private var undoTrailingToImageConstraint: NSLayoutConstraint?

  /// 当前在提示的那张图片对应的剪贴板 changeCount (nil 表示没有图片提示)。
  /// 与临时复制的折叠态同款: 只认这一次 changeCount, 剪贴板一换内容就失效。
  private var tempImageChangeCount: Int?

  // TODO: 常用功能栏
  lazy var commonFunctionBar: UIView = {
    let view = UIView(frame: .zero)
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
  }()

  /// 候选文字视图
  lazy var candidateBarView: CandidateBarView = {
    let view = CandidateBarView(
      style: style,
      actionHandler: actionHandler,
      keyboardContext: keyboardContext,
      rimeContext: rimeContext
    )
    return view
  }()

  init(appearance: KeyboardAppearance, actionHandler: KeyboardActionHandler, keyboardContext: KeyboardContext, rimeContext: RimeContext) {
    self.appearance = appearance
    self.actionHandler = actionHandler
    self.keyboardContext = keyboardContext
    self.rimeContext = rimeContext
    // KeyboardToolbarView 为 candidateBarStyle 样式根节点, 这里生成一次，减少计算次数
    self.style = appearance.candidateBarStyle
    self.userInterfaceStyle = keyboardContext.colorScheme

    super.init(frame: .zero)

    setupSubview()

    combine()

    // 同步完成 (上传/下载结束) 后刷新粘贴提示: PC 复制的内容下载到本机后也会出现。
    NotificationCenter.default.addObserver(
      self, selector: #selector(syncDidFinish),
      name: ClipboardSyncService.didFinishNotification, object: nil)

    // 上滑回退整段删除后控制器发来撤回快照变化 (出现/消失): 工具栏
    // 据此展示或收掉临时撤回图标 (不经过 RIME, 也不进工具栏菜单/定制池)。
    NotificationCenter.default.addObserver(
      self, selector: #selector(undoDeleteSnapshotDidChange(_:)),
      name: KeyboardInputViewController.didChangeUndoDeleteSnapshotNotification, object: nil)
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  func setupSubview() {
    constructViewHierarchy()
    activateViewConstraints()
    setupAppearance()
  }

  override func layoutSubviews() {
    super.layoutSubviews()

    if userInterfaceStyle != keyboardContext.colorScheme {
      userInterfaceStyle = keyboardContext.colorScheme
      setupAppearance()
      candidateBarView.setStyle(self.style)
    }
  }

  /// 键盘弹出/回到窗口时刷新粘贴提示并启动定期同步;
  /// 键盘隐藏时停止定期同步并关掉覆盖面板。
  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil {
      refreshClipboardChip()
      startSyncTimer()
    } else {
      stopSyncTimer()
      // 隐藏键盘等同于忽略当前正在展示的粘贴提示: 持久化记录,
      // 下次打开不再重推同一内容, 除非剪贴板换了新内容。
      // 已折叠进临时图标的内容同理 (同一条, 只是换了个形态)。
      if let text = clipboardChipText ?? tempCopyText, !text.isEmpty {
        UserDefaults.hamster.markClipboardChipDismissed(
          hash: ClipboardSyncService.sha256(text),
          changeCount: currentPasteboardChangeCount)
      }
      hideClipboardChip()
      hideTempCopyIcon()
      // 键盘收起/关闭: 撤回快照作废 (临时撤回图标随之消失)。
      // 只清图标不够——控制器的快照是单一事实来源, 不清掉的话
      // 下次打开键盘还会把图标推出来。
      hideUndoDeleteButton()
      keyboardInputController?.invalidateUndoDeleteSnapshot()
      dismissAllPanels()
    }
  }

  /// 键盘打开期间的定期同步定时器 (每 1 秒): 键盘开着时复制的内容
  /// (本机或 PC) 不用等关闭重开就能同步, 连续复制的间隔也不再受节流拖累。
  /// 失败静默, 不阻塞打字; 键盘隐藏时停止。
  private var syncTimer: Timer?

  private func startSyncTimer() {
    stopSyncTimer()
    guard UserDefaults.hamster.clipboardSyncEnabled else { return }
    let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
      self?.syncTimerTick()
    }
    // .common: 打字/滑动时 (UITracking) 也照常触发
    RunLoop.main.add(timer, forMode: .common)
    syncTimer = timer
  }

  private func stopSyncTimer() {
    syncTimer?.invalidate()
    syncTimer = nil
  }

  /// 定时器每拍: 同步一次。服务内部用 changeCount 判断本机剪贴板是否真变了,
  /// 没变不读剪贴板、不弹横幅; 每拍都拉取服务器, PC 复制的内容 1 秒内到达,
  /// 到达后发通知刷新粘贴提示与状态行。
  private func syncTimerTick() {
    guard window != nil else {
      stopSyncTimer()
      return
    }
    guard UserDefaults.hamster.clipboardSyncEnabled else {
      stopSyncTimer()
      return
    }
    ClipboardSyncService.shared.syncNow()
  }

  override func constructViewHierarchy() {
    addSubview(commonFunctionBar)
    setupPasteRow()
    setupTempCopyButton()
    setupTempImageButton()
    setupUndoDeleteButton()
    rebuildToolbarButtons()
  }

  /// 临时复制图标: 钉在右侧固定工具组的左侧
  /// (2026-11-26 用户要求: 临时复制排在固定工具左侧, 右端不再贴边;
  /// 横向锚点挂在 setupToolsStackLayoutIfNeeded 里, 右侧工具组建好之后才有共同祖先)。
  /// 35pt 圆形气泡。纵向锚点分两种状态 (见 updateTempCopyVerticalAnchor):
  /// 候选栏在展示时钉在拼音行内 (top+12: 拼音行默认高 15pt, 图标上下各探出几 pt,
  /// 只盖住候选字行顶缘与展开 chevron 的顶端空白, 不盖候选字本身);
  /// 工具栏在展示时与工具行垂直居中 (commonFunctionBar.centerY)。
  /// 内嵌模式下没有拼音行, 同样贴在顶部, 位置不变。
  private func setupTempCopyButton() {
    addSubview(tempCopyButton)
    tempCopyCenterYPhoneticConstraint = tempCopyButton.centerYAnchor.constraint(equalTo: topAnchor, constant: 12)
    tempCopyCenterYToolbarConstraint = tempCopyButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor)
    // 35pt 圆形气泡尺寸由 applyQiziToolCircleStyle 给出。
    NSLayoutConstraint.activate([
      tempCopyCenterYPhoneticConstraint,
    ].compactMap { $0 })
    updateTempCopyVerticalAnchor()
  }

  /// 临时图片图标: 纵向与临时复制图标对齐
  /// (centerY == tempCopyButton.centerY, 所以跟它一样随状态切换锚点)。
  /// 横向锚点挂在 setupToolsStackLayoutIfNeeded 里
  /// (见 updateTransientButtonsLayout)。
  private func setupTempImageButton() {
    addSubview(tempImageButton)
    // 35pt 圆形气泡尺寸由 applyQiziToolCircleStyle 与工具钮
    // 同一套约束给出, 这里只钉纵向锚点。
    tempImageButton.centerYAnchor.constraint(
      equalTo: tempCopyButton.centerYAnchor).isActive = true
  }

  /// 临时撤回图标: 钉在右侧固定工具组的左侧 (或临时复制图标左侧,
  /// 见 updateTransientButtonsLayout); 纵向与临时复制图标对齐
  /// (centerY == tempCopyButton.centerY, 所以跟它一样随状态切换锚点)。
  private func setupUndoDeleteButton() {
    addSubview(undoDeleteButton)
    // 35pt 圆形气泡尺寸同 tempImageButton, 见上。
    undoDeleteButton.centerYAnchor.constraint(
      equalTo: tempCopyButton.centerYAnchor).isActive = true
  }

  /// 粘贴提示行: 加入工具栏并定好内部布局 (默认隐藏)。
  /// 微信式布局: 文字在左占满剩余宽度, ⌄ 展开与 X 关闭并排在右。
  /// 粘贴行里不再放隐藏键盘——隐藏键盘只作为工具栏工具。
  private func setupPasteRow() {
    commonFunctionBar.addSubview(pasteRowView)
    pasteRowView.addSubview(pasteRowIconView)
    pasteRowView.addSubview(pasteRowExpandButton)
    pasteRowView.addSubview(pasteRowTextButton)
    pasteRowView.addSubview(pasteRowCloseButton)
    pasteRowTrailingConstraint = pasteRowView.trailingAnchor
      .constraint(equalTo: commonFunctionBar.trailingAnchor)
    pasteRowTrailingConstraint?.isActive = true
    NSLayoutConstraint.activate([
      pasteRowView.leadingAnchor.constraint(equalTo: commonFunctionBar.leadingAnchor),
      pasteRowView.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      pasteRowView.heightAnchor.constraint(equalToConstant: 36),

      // 图标位常驻保留: 文字永远从图标右侧开始, 不钻到图标下。
      pasteRowIconView.leadingAnchor.constraint(equalTo: pasteRowView.leadingAnchor, constant: 10),
      pasteRowIconView.centerYAnchor.constraint(equalTo: pasteRowView.centerYAnchor),
      pasteRowIconView.widthAnchor.constraint(equalToConstant: 20),
      pasteRowIconView.heightAnchor.constraint(equalToConstant: 20),

      pasteRowTextButton.leadingAnchor.constraint(equalTo: pasteRowIconView.trailingAnchor, constant: 8),
      pasteRowTextButton.trailingAnchor.constraint(equalTo: pasteRowExpandButton.leadingAnchor),
      pasteRowTextButton.topAnchor.constraint(equalTo: pasteRowView.topAnchor),
      pasteRowTextButton.bottomAnchor.constraint(equalTo: pasteRowView.bottomAnchor),

      pasteRowExpandButton.trailingAnchor.constraint(equalTo: pasteRowCloseButton.leadingAnchor),
      pasteRowExpandButton.topAnchor.constraint(equalTo: pasteRowView.topAnchor),
      pasteRowExpandButton.bottomAnchor.constraint(equalTo: pasteRowView.bottomAnchor),
      pasteRowExpandButton.widthAnchor.constraint(equalToConstant: 34),

      pasteRowCloseButton.trailingAnchor.constraint(equalTo: pasteRowView.trailingAnchor, constant: -4),
      pasteRowCloseButton.topAnchor.constraint(equalTo: pasteRowView.topAnchor),
      pasteRowCloseButton.bottomAnchor.constraint(equalTo: pasteRowView.bottomAnchor),
      pasteRowCloseButton.widthAnchor.constraint(equalToConstant: 34),
    ])
  }

  override func activateViewConstraints() {
    NSLayoutConstraint.activate([
      commonFunctionBar.topAnchor.constraint(equalTo: topAnchor),
      commonFunctionBar.bottomAnchor.constraint(equalTo: bottomAnchor),
      commonFunctionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
      commonFunctionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
  }

  override func setupAppearance() {
    // 与键盘本体同一块背景: KeyboardRootView 用的就是
    // appearance.backgroundStyle.backgroundColor (无配色方案时接近透明,
    // 透出系统键盘底色; 有配色方案时用该方案的 backColor)。
    // 之前这里用 .systemBackground, 深色模式是纯黑, 与下方深灰键盘底色
    // 割裂成一块黑斑; 改成同一颜色后浅色/深色模式都与按键区一致。
    // 深浅切换时 layoutSubviews 会重新跑这里。
    // 透明: 露出根视图的半透明画布 + 顶部高光 (液态玻璃感),
    // 与按键区同一块底, 不再有工具栏/按键区两块底色的接缝。
    backgroundColor = .clear
    self.style = appearance.candidateBarStyle
    if keyboardContext.displayAppIconButton {
      iconButton.tintColor = style.toolbarButtonFrontColor
    }
    // 收起键盘是一级工具, 永远在工具列表里 (不再受 YAML 的
    // displayKeyboardDismissButton 开关影响——那个开关在老用户已保存的
    // 配置里是关的, 之前导致收起键盘在工具栏上根本不出现)。
    dismissKeyboardButton.tintColor = style.toolbarButtonFrontColor
    clipboardButton.tintColor = style.toolbarButtonFrontColor
    phrasesButton.tintColor = style.toolbarButtonFrontColor
    applyQiziToolCircleStyle()
  }

  /// 栖字 v4: 工具栏圆形钮 (35pt 正圆, build-100 反馈改小),
  /// 图标 SF Symbols 线条居中, 热区 44pt 见 QiziToolCircleButton。
  /// iOS 26 垫一层液态玻璃 (小面积, 见 QiziGlass), 底色保留作
  /// 玻璃的衬底与按下态反馈; 无玻璃时即原来的浅灰圆。
  private var qiziToolCircleConstraintsInstalled = false
  private var qiziGlassInstalledButtons = Set<ObjectIdentifier>()
  private func applyQiziToolCircleStyle() {
    let buttons = [iconButton, dismissKeyboardButton, clipboardButton, phrasesButton,
                   switchLayoutButton, syncNowButton, settingsButton,
                   tempCopyButton, tempImageButton, undoDeleteButton]
    // 纯图标按钮必须有 VoiceOver 标签 (accessibility.md › Vision)。
    let labels = ["工具菜单", "收起键盘", "剪贴板", "常用语",
                  "切换键盘布局", "立即同步剪贴板", "打开栖字设置",
                  "打开复制内容", "拷贝的图片", "撤回删除"]
    for (button, label) in zip(buttons, labels) {
      button.accessibilityLabel = label
    }
    for button in buttons {
      // 深浅切换时 setupAppearance 重跑到这里, tint 跟着
      // 新 style 刷新 (临时气泡钮只在这里统一刷)。
      button.tintColor = style.toolbarButtonFrontColor
      button.backgroundColor = style.toolbarButtonBackgroundColor
      // 正圆: 半径恒为直径一半, 不随工具栏高度变椭圆。
      button.layer.cornerRadius = QiziToolCircleButton.diameter / 2
      button.layer.cornerCurve = .continuous
      button.clipsToBounds = true
      button.contentHorizontalAlignment = .center
      button.contentVerticalAlignment = .center
      if !qiziGlassInstalledButtons.contains(ObjectIdentifier(button)),
         let glassView = QiziGlass.makeEffectView(cornerRadius: QiziToolCircleButton.diameter / 2) {
        qiziGlassInstalledButtons.insert(ObjectIdentifier(button))
        glassView.translatesAutoresizingMaskIntoConstraints = false
        button.insertSubview(glassView, at: 0)
        NSLayoutConstraint.activate([
          glassView.topAnchor.constraint(equalTo: button.topAnchor),
          glassView.bottomAnchor.constraint(equalTo: button.bottomAnchor),
          glassView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
          glassView.trailingAnchor.constraint(equalTo: button.trailingAnchor),
        ])
      }
      if !qiziToolCircleConstraintsInstalled {
        // 宽高同为直径且 required 优先级: stack/工具栏高度都不能
        // 把它拉成椭圆 (build-100 截图: 菜单/收起钮被撑成竖椭圆)。
        button.widthAnchor.constraint(equalToConstant: QiziToolCircleButton.diameter).isActive = true
        button.heightAnchor.constraint(equalToConstant: QiziToolCircleButton.diameter).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
      }
    }
    qiziToolCircleConstraintsInstalled = true
  }

  /// 覆盖式面板用的不透明键盘底色: 有配色方案时用方案的 backColor
  /// (appearance.backgroundStyle.backgroundColor 已是不透明);
  /// 无配色方案时该颜色接近透明 (alpha 0.001), 改用系统键盘标准底色
  /// (浅色 #D5D6DD / 深色 #2C2C2C, 不透明)。
  /// 第 3 轮直接把 backgroundStyle 颜色给面板是错的——面板是全屏覆盖层,
  /// 透明底会让按键从格子/列表后面透出来; 工具栏那条细条透一下没事,
  /// 全屏面板必须不透明。
  private var opaquePanelBackgroundColor: UIColor {
    if let bg = appearance.backgroundStyle.backgroundColor, bg.cgColor.alpha > 0.5 { return bg }
    return QiziIcons.canvas
  }

  func combine() {
    // 同步 sink (发布源均为 @MainActor): receive(on:) 会晚一轮,
    // 候选栏与工具栏同显一帧、图标压候选 (build-112 反馈)。
    rimeContext.userInputKeyPublished
      .sink { [weak self] in
        guard let self = self else { return }
        self.updateCandidateBar(inputText: $0)
      }
      .store(in: &subscriptions)

    // 常用语补全 (英文/数字键盘): 打字不走 RIME, userInputKey 为空,
    // 候选栏只认 phraseCompletionInput 才会在 123/英文键盘上出现。
    // 不需要新 UI, 复用同一条候选栏; 显隐条件与上面共用
    // updateCandidateBar (两者谁后触发都算同一条规则, 不打架)。
    rimeContext.phraseCompletionPublished
      .sink { [weak self] _ in
        guard let self = self else { return }
        self.updateCandidateBar(inputText: self.rimeContext.userInputKey)
      }
      .store(in: &subscriptions)

    // 外部建议 (第 15 轮: 联想词 / 英文纠错): 出现时 userInputKey 是空的,
    // 上面的 sink 会把候选栏藏起来, 这里再把它打开 (工具栏让位);
    // kind 回 .none 时按 userInputKey 的老逻辑恢复 (组字态显示候选栏,
    // 否则显示工具栏)。两个 sink 只在各自的信号变化时跑, 不会互相打架:
    // 打字开始时 kind 已被 setEngineSuggestions 置回 .none, 栏由
    // userInputKey 接管; 联想/纠错出现时 userInputKey 不动, 只这里跑。
    rimeContext.$externalSuggestionsKind
      .sink { [weak self] kind in
        guard let self = self else { return }
        let showCandidateBar = kind != .none || !self.rimeContext.userInputKey.isEmpty
        self.commonFunctionBar.isHidden = showCandidateBar
        self.candidateBarView.isHidden = !showCandidateBar
        // 临时图标的纵向锚点跟随当前在展示的是工具栏还是候选栏
        // (build #50 反馈: 只钉拼音行时, 栏收起后图标飘在工具行上方)。
        self.updateTempCopyVerticalAnchor()
        if showCandidateBar, self.candidateBarView.superview == nil {
          candidateBarView.setStyle(self.style)
          addSubview(candidateBarView)
          candidateBarView.fillSuperview()
        }
        // 联想链走完、栏收起后回到“没输入”态, 粘贴提示按老逻辑恢复
        // (折叠态在时不恢复提示行, 第 17 轮反馈修)。
        if !showCandidateBar, self.rimeContext.userInputKey.isEmpty {
          if self.tempCopyText == nil {
            self.hideTempCopyIcon()
            self.showClipboardChipFromCache()
          } else if UserDefaults.hamster.tempCopyFoldedChangeCount == self.currentPasteboardChangeCount {
            // 折叠态在: 输入清空后图标回到工具栏
            // (build #51 反馈: 打字时不展示图标, 清空后才回来)。
            self.showTempCopyIcon()
          } else {
            // 折叠的内容已过期 (打字期间剪贴板换了新内容): 清掉折叠态, 走正常恢复。
            self.hideTempCopyIcon()
            self.showClipboardChipFromCache()
          }
        } else if showCandidateBar {
          // 联想/纠错出现 (或正在输入): 工具栏收起, 粘贴提示行随之收起并折叠;
          // 临时复制图标打字时不展示 (build #51 反馈), 只存折叠内容。
          self.hideTempCopyIconKeepingFold()
          self.collapsePasteRowToTempIconIfNeeded()
          self.hideClipboardChip()
          // 有输入/联想出现时文档要么已变、要么将变: 撤回快照作废
          // (hideUndoIfDocumentChanged 用光标前文字比对, 不会误伤
          // 删除批次自己的回声)。
          self.hideUndoIfDocumentChanged()
        }
      }
      .store(in: &subscriptions)
  }

  /// 候选栏显隐 + 拼音行: 输入为空且没有常用语补全在展示时隐藏
  /// (同时恢复工具栏与粘贴提示); 否则显示, 拼音行显示当前输入
  /// (补全展示时显示已输入的前缀)。
  private func updateCandidateBar(inputText: String) {
    let isEmpty = inputText.isEmpty && rimeContext.phraseCompletionInput.isEmpty && rimeContext.externalSuggestionsKind == .none
    self.commonFunctionBar.isHidden = !isEmpty
    self.candidateBarView.isHidden = isEmpty

    // 临时图标纵向锚点跟随当前栏 (build #50 反馈);
    // 撤回快照在文档变化后作废 (光标前文字比对, 不误伤删除回声)。
    updateTempCopyVerticalAnchor()
    hideUndoIfDocumentChanged()

    if self.candidateBarView.superview == nil {
      candidateBarView.setStyle(self.style)
      addSubview(candidateBarView)
      candidateBarView.fillSuperview()
    }
    if !isEmpty { bringSubviewToFront(candidateBarView) }

    // 未输入时用缓存展示粘贴提示 (绝不读剪贴板, 打字不再弹"粘贴自xxx"横幅);
    // 开始输入后工具栏隐藏, 提示随之隐藏并折叠 (第 17 轮第 5 项)。
    if isEmpty {
      // 折叠态在时不恢复提示行 (第 17 轮反馈修): 打字后
      // 提示行不再弹出来。
      // (build #51 反馈: 打字时图标藏起来, 输入清空后才回到工具栏。)
      if self.tempCopyText == nil {
        self.hideTempCopyIcon()
        self.showClipboardChipFromCache()
      } else if UserDefaults.hamster.tempCopyFoldedChangeCount == currentPasteboardChangeCount {
        self.showTempCopyIcon()
      } else {
        // 折叠的内容已过期 (打字期间剪贴板换了新内容): 清掉折叠态, 走正常恢复。
        self.hideTempCopyIcon()
        self.showClipboardChipFromCache()
      }
    } else {
      // 打字时临时复制图标不展示 (build #51 反馈): 折叠只存内容,
      // 图标藏起来; 输入清空后上面的分支再把它请回来。
      self.hideTempCopyIconKeepingFold()
      self.collapsePasteRowToTempIconIfNeeded()
      self.hideClipboardChip()
    }

    // 检测是否启用内嵌编码
    guard !keyboardContext.enableEmbeddedInputMode else { return }
    if self.rimeContext.isQiziT9Active {
      let preedit = self.rimeContext.qiziPreeditView
      let fullText = preedit.fullText
      let baseFont = candidateBarView.phoneticLabel.font
        ?? .systemFont(ofSize: 14)
      let attributed = NSMutableAttributedString(
        string: fullText,
        attributes: [
          .font: baseFont,
          .foregroundColor: UIColor.secondaryLabel,
        ])
      let totalUtf16 = fullText.utf16.count
      let lockedStarts = Set(
        self.rimeContext.qiziLeftSyllableChips
          .filter { $0.isLocked }
          .map { $0.digitStart }
      )
      for seg in preedit.segments {
        guard seg.isConfirmedHanzi || seg.isLiteralPrefix || lockedStarts.contains(seg.digitStart) else {
          continue
        }
        let loc = Int(seg.utf16Offset)
        let len = Int(seg.utf16Length)
        guard loc >= 0, len > 0, loc + len <= totalUtf16 else { continue }
        attributed.addAttributes(
          [
            .font: UIFont.systemFont(
              ofSize: baseFont.pointSize, weight: .semibold),
            .foregroundColor: UIColor.label,
          ],
          range: NSRange(location: loc, length: len))
      }
      candidateBarView.phoneticLabel.attributedText = attributed
    } else if self.keyboardContext.keyboardType.isChineseNineGrid {
      let phonetic = self.rimeContext.t9UserInputKey
      let locked = self.rimeContext.t9LockedSyllables(in: phonetic)
      let baseFont = candidateBarView.phoneticLabel.font
        ?? .systemFont(ofSize: 14)
      let attributed = NSMutableAttributedString(
        string: phonetic,
        attributes: [
          .font: baseFont,
          .foregroundColor: UIColor.secondaryLabel,
        ])
      var searchStart = phonetic.startIndex
      for syllable in locked {
        guard let range = phonetic.range(
          of: syllable, range: searchStart..<phonetic.endIndex)
        else { continue }
        attributed.addAttributes(
          [
            .font: UIFont.systemFont(
              ofSize: baseFont.pointSize, weight: .semibold),
            .foregroundColor: UIColor.label,
          ],
          range: NSRange(range, in: phonetic))
        searchStart = range.upperBound
      }
      candidateBarView.phoneticLabel.attributedText = attributed
    } else if !inputText.isEmpty {
      candidateBarView.phoneticLabel.text = inputText
    } else {
      candidateBarView.phoneticLabel.text = rimeContext.phraseCompletionInput
    }
  }

  @objc func menuButtonTouchDownAction() {
    iconButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  /// 格子图标是菜单开关 (第 7 轮): 点一下打开工具菜单,
  /// 再点一下关闭。⌄ 按钮只负责收起键盘, 不再是菜单的关闭入口。
  /// 点它也退出工具栏定制态 (第 9 轮: 晃动不留到菜单里)。
  @objc func menuButtonTouchUpAction() {
    iconButton.backgroundColor = style.toolbarButtonBackgroundColor
    exitToolbarCustomizeMode()
    if menuPanel != nil {
      dismissMenuPanel()
    } else {
      showMenuPanel()
    }
  }

  @objc func dismissKeyboardTouchDownAction() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func dismissKeyboardTouchUpAction() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonBackgroundColor
    // 点 ⌄ 收键盘也退出工具栏定制态 (第 9 轮)。
    exitToolbarCustomizeMode()
    actionHandler.handle(.release, on: .dismissKeyboard)
  }

  @objc func clipboardButtonTouchDownAction() {
    clipboardButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func clipboardButtonTouchUpAction() {
    clipboardButton.backgroundColor = style.toolbarButtonBackgroundColor
    guard shouldFireToolbarTool("clipboard") else { return }
    showClipboardHistoryPanel()
  }

  @objc func phrasesButtonTouchDownAction() {
    phrasesButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func phrasesButtonTouchUpAction() {
    phrasesButton.backgroundColor = style.toolbarButtonBackgroundColor
    guard shouldFireToolbarTool("phrases") else { return }
    showCommonPhrasesPanel()
  }

  @objc func switchLayoutButtonTouchDownAction() {
    switchLayoutButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func switchLayoutButtonTouchUpAction() {
    switchLayoutButton.backgroundColor = style.toolbarButtonBackgroundColor
    guard shouldFireToolbarTool("switchLayout") else { return }
    handleMenuSelection("switchLayout")
  }

  @objc func syncNowButtonTouchDownAction() {
    syncNowButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func syncNowButtonTouchUpAction() {
    syncNowButton.backgroundColor = style.toolbarButtonBackgroundColor
    guard shouldFireToolbarTool("syncNow") else { return }
    handleMenuSelection("syncNow")
  }

  @objc func settingsButtonTouchDownAction() {
    settingsButton.backgroundColor = style.toolbarButtonPressedBackgroundColor
  }

  @objc func settingsButtonTouchUpAction() {
    settingsButton.backgroundColor = style.toolbarButtonBackgroundColor
    guard shouldFireToolbarTool("settings") else { return }
    handleMenuSelection("settings")
  }

  @objc func touchCancel() {
    dismissKeyboardButton.backgroundColor = style.toolbarButtonBackgroundColor
    iconButton.backgroundColor = style.toolbarButtonBackgroundColor
    clipboardButton.backgroundColor = style.toolbarButtonBackgroundColor
    phrasesButton.backgroundColor = style.toolbarButtonBackgroundColor
    switchLayoutButton.backgroundColor = style.toolbarButtonBackgroundColor
    syncNowButton.backgroundColor = style.toolbarButtonBackgroundColor
    settingsButton.backgroundColor = style.toolbarButtonBackgroundColor
  }

  // MARK: - 左上角菜单 (宫格面板, 仿微信输入法)

  /// 菜单宫格 (build-118: 每页 4 列 × 2 行共 8 格, 横滑分页):
  /// 第一行动作格 (剪贴板/常用语/切换布局/定制工具栏/设置),
  /// 第二行偏好格 (键盘高度/候选字号档位循环, 按键声音/震动
  /// 反馈/上滑输入开关), 偏好格点按原地生效不关菜单, 状态
  /// 写回与偏好设置页同一份配置 (见 applyToolSetting)。
  /// 没有"收起键盘" (只保留在工具栏最右固定 ⌄)。
  private func menuTiles() -> [QiziToolTile] {
    let layoutTitle = currentChineseLayoutIsNineGrid ? "切换26键" : "切换九宫格"
    let keyboard = keyboardContext.hamsterConfiguration?.keyboard
    // 状态逻辑只给可调工具: 开关类 (按键声音/上滑输入)
    // isOn 决定圆泡浅色调+主题色图标 / 灰圆灰图标, 不带
    // 徽标; 可调类 (布局/高度/字号/震动) 徽标药丸显示
    // 当前值; 动作类 (剪贴板/常用语/定制/设置) 无状态。
    // 图标全用线版进圆泡 (批准截图逻辑, 不是实心)。
    return [
      QiziToolTile(id: "clipboard", title: "剪贴板", icon: QiziIcons.clipboard),
      QiziToolTile(id: "phrases", title: "常用语", icon: QiziIcons.phrases),
      QiziToolTile(id: "switchLayout", title: layoutTitle, icon: QiziIcons.switchLayout,
        subtitle: currentChineseLayoutIsNineGrid ? "九键" : "26键"),
      QiziToolTile(id: "customize", title: "定制工具栏", icon: QiziIcons.customize),
      QiziToolTile(id: "settings", title: "设置", icon: QiziIcons.settings),
      QiziToolTile(
        id: "keyboardHeight", title: "键盘高度", icon: QiziIcons.keyboardHeight,
        subtitle: Self.heightStepLabel(for: keyboard?.keyboardHeightScale ?? 1.0)),
      QiziToolTile(
        id: "candidateFont", title: "候选字号", icon: QiziIcons.candidateFont,
        subtitle: Self.fontStepLabel(for: keyboard?.candidateFontSize ?? 20)),
      QiziToolTile(
        id: "keySound", title: "按键声音",
        // 关时换静音图标, 不只靠灰色区分状态。
        icon: (keyboard?.enableKeySounds ?? false)
          ? QiziIcons.keySound : QiziIcons.keySoundOff,
        isOn: keyboard?.enableKeySounds ?? false),
      QiziToolTile(
        id: "vibration", title: "震动反馈", icon: QiziIcons.vibration,
        subtitle: Self.vibrationStepLabel(
          enabled: keyboard?.enableHapticFeedback ?? true,
          intensity: keyboard?.hapticFeedbackIntensity ?? 1)),
      QiziToolTile(
        id: "swipeUp", title: "上滑输入", icon: QiziIcons.swipeUp,
        isOn: keyboardContext.enableSwipeUpQuickInput),
    ]
  }

  /// 高度档位 (与偏好设置页同值同名: 低/较低/适中/较高/高)。
  private static let heightSteps: [(value: Double, label: String)] = [
    (0.85, "低"), (0.95, "较低"), (1.00, "适中"), (1.10, "较高"), (1.20, "高"),
  ]
  /// 候选字号档位 (与偏好设置页同值同名)。
  private static let fontSteps: [(value: Double, label: String)] = [
    (16, "小"), (18, "较小"), (20, "标准"), (22, "较大"), (24, "大"),
  ]

  /// 震动档位: 关 + HapticIntensity 五档 (与偏好设置页
  /// 同名同序: 超轻/轻/默认/较强/强), 一条档位条选完
  /// 开关与强度, 不再点按开关、强度只能去设置页改。
  private static let vibrationSteps = ["关", "超轻", "轻", "默认", "较强", "强"]

  private static func vibrationStepLabel(enabled: Bool, intensity: Int) -> String {
    enabled ? vibrationSteps[min(5, max(1, intensity + 1))] : "关"
  }

  private static func vibrationStepIndex(enabled: Bool, intensity: Int) -> Int {
    enabled ? min(5, max(1, intensity + 1)) : 0
  }

  private static func heightStepLabel(for value: Double) -> String {
    heightSteps.min { abs($0.value - value) < abs($1.value - value) }?.label ?? "适中"
  }

  private static func fontStepLabel(for value: Double) -> String {
    fontSteps.min { abs($0.value - value) < abs($1.value - value) }?.label ?? "标准"
  }

  /// 打开工具菜单玻璃卡面板 (覆盖在键盘根视图上, 工具栏下方)。
  /// 面板透明: 打开前隐藏按键容器, 玻璃卡采样键盘画布;
  /// 工具栏保持可见可点 (格子图标再点一下关闭, ⌄ 收键盘)。
  /// 入场 QiziMotion (打开 250ms, 格子 stagger)。
  private func showMenuPanel() {
    dismissAllPanels()
    guard let container = superview else { return }
    hideKeyboardContentForOverlayPanel()
    let panel = KeyboardToolbarMenuPanelView()
    panel.onSelect = { [weak self] tileID in
      self?.handleMenuTileTap(tileID)
    }
    panel.onAdjustmentChange = { [weak self] index in
      self?.handleAdjustmentChange(index)
    }
    panel.onClose = { [weak self] in self?.dismissMenuPanel() }
    panel.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(panel)
    NSLayoutConstraint.activate([
      panel.topAnchor.constraint(equalTo: bottomAnchor),
      panel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      panel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      panel.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    panel.reload(with: menuTiles())
    menuPanel = panel
    QiziMotion.animateIn(panel)
  }

  private func dismissMenuPanel() {
    guard let panel = menuPanel else {
      restoreKeyboardContentForOverlayPanel()
      return
    }
    menuPanel = nil
    adjustingTileID = nil
    // 关闭更快更安静 (transitions.dev 开/关不对称); 按键区
    // 立刻恢复, 玻璃卡淡出期间不挡触摸。
    panel.isUserInteractionEnabled = false
    restoreKeyboardContentForOverlayPanel()
    QiziMotion.animateOut(panel) {
      panel.removeFromSuperview()
    }
  }

  /// 菜单格点按: 偏好格原地生效 (不关菜单, 状态刷新 + tick);
  /// 动作格先关菜单再执行 (与旧行为一致)。
  private func handleMenuTileTap(_ tileID: String) {
    switch tileID {
    case "keyboardHeight", "candidateFont", "vibration":
      // 档位项: 在菜单卡内打开具名档位条调节, 不再点按
      // 循环/开关 (build-112 反馈 4)。
      showAdjustment(for: tileID)
    case "keySound", "swipeUp":
      applyToolSetting(tileID)
      UISelectionFeedbackGenerator().selectionChanged()
      if let tile = menuTiles().first(where: { $0.id == tileID }) {
        menuPanel?.updateTile(tile)
      }
    default:
      dismissMenuPanel()
      handleMenuSelection(tileID)
    }
  }

  /// 打开某档位项的菜单内调节层 (当前档位按现配置定位)。
  private func showAdjustment(for tileID: String) {
    let keyboard = keyboardContext.hamsterConfiguration?.keyboard
    let adjustment: QiziToolAdjustment
    switch tileID {
    case "keyboardHeight":
      let current = keyboard?.keyboardHeightScale ?? 1.0
      let index = Self.heightSteps.indices.min {
        abs(Self.heightSteps[$0].value - current)
          < abs(Self.heightSteps[$1].value - current)
      } ?? 2
      adjustment = QiziToolAdjustment(
        title: "键盘高度",
        stops: Self.heightSteps.map { $0.label }, selectedIndex: index)
    case "candidateFont":
      let current = keyboard?.candidateFontSize ?? 20
      let index = Self.fontSteps.indices.min {
        abs(Self.fontSteps[$0].value - current)
          < abs(Self.fontSteps[$1].value - current)
      } ?? 2
      adjustment = QiziToolAdjustment(
        title: "候选字号",
        stops: Self.fontSteps.map { $0.label }, selectedIndex: index)
    case "vibration":
      adjustment = QiziToolAdjustment(
        title: "震动反馈", stops: Self.vibrationSteps,
        selectedIndex: Self.vibrationStepIndex(
          enabled: keyboard?.enableHapticFeedback ?? true,
          intensity: keyboard?.hapticFeedbackIntensity ?? 1))
    default:
      return
    }
    adjustingTileID = tileID
    menuPanel?.showAdjustment(adjustment)
  }

  /// 档位条跨档: 即时应用 + 持久化 (applyToolSetting 同一
  /// 路), 格子副标题同步刷新 (返回网格时已是新档位);
  /// 震动档按新强度震一下预览, 关档不震。
  private func handleAdjustmentChange(_ index: Int) {
    guard let tileID = adjustingTileID else { return }
    applyToolSetting(tileID, stopIndex: index)
    if tileID == "vibration" {
      if index > 0,
         let intensity = HapticIntensity(rawValue: index - 1) {
        UIImpactFeedbackGenerator(style: intensity.feedbackStyle())
          .impactOccurred()
      }
    } else {
      UISelectionFeedbackGenerator().selectionChanged()
    }
    if let tile = menuTiles().first(where: { $0.id == tileID }) {
      menuPanel?.updateTile(tile)
    }
  }

  /// 偏好格生效: 改内存配置 (键盘即时读) + 写回三处持久化
  /// (与主 App configuration/applicationConfiguration didSet
  /// 同一路: UserDefaults 全量 + app 配置 + build/hamster.plist),
  /// 再发通知让控制器刷新声音/震动反馈与布局。写盘失败不回滚
  /// 内存值 (本次键盘会话内仍生效), 只记日志。
  private func applyToolSetting(_ tileID: String, stopIndex: Int? = nil) {
    guard var config = keyboardContext.hamsterConfiguration else { return }
    if config.keyboard == nil { config.keyboard = KeyboardConfiguration() }
    switch tileID {
    case "keyboardHeight":
      // stopIndex 来自档位条直接落档; 无 stopIndex 时保留
      // 旧循环行为 (防御其它入口)。
      let current = config.keyboard?.keyboardHeightScale ?? 1.0
      let nearest = Self.heightSteps.indices.min {
        abs(Self.heightSteps[$0].value - current) < abs(Self.heightSteps[$1].value - current)
      } ?? 2
      let index = stopIndex ?? (nearest + 1) % Self.heightSteps.count
      config.keyboard?.keyboardHeightScale =
        Self.heightSteps[min(Self.heightSteps.count - 1, max(0, index))].value
    case "candidateFont":
      let current = config.keyboard?.candidateFontSize ?? 20
      let nearest = Self.fontSteps.indices.min {
        abs(Self.fontSteps[$0].value - current) < abs(Self.fontSteps[$1].value - current)
      } ?? 2
      let index = stopIndex ?? (nearest + 1) % Self.fontSteps.count
      let next = Self.fontSteps[min(Self.fontSteps.count - 1, max(0, index))].value
      config.keyboard?.candidateFontSize = next
      // 旧键同步同写 (与偏好设置页同一规则, 两处永远同值)。
      config.toolbar?.candidateWordFontSize = Int(next.rounded())
    case "keySound":
      let keySounds = config.keyboard?.enableKeySounds ?? false
      config.keyboard?.enableKeySounds = !keySounds
    case "vibration":
      if let stopIndex {
        // 档位 0 = 关; 1~5 = 开 + HapticIntensity 0~4。
        config.keyboard?.enableHapticFeedback = stopIndex > 0
        if stopIndex > 0 {
          config.keyboard?.hapticFeedbackIntensity = min(4, stopIndex - 1)
        }
      } else {
        let haptics = config.keyboard?.enableHapticFeedback ?? true
        config.keyboard?.enableHapticFeedback = !haptics
      }
    case "swipeUp":
      let swipeUp = config.keyboard?.enableSwipeUpQuickInput ?? true
      config.keyboard?.enableSwipeUpQuickInput = !swipeUp
    default:
      return
    }
    keyboardContext.hamsterConfiguration = config
    do {
      try HamsterConfigurationRepositories.shared.saveToUserDefaults(config)
      // app 配置层只同步本次改的字段, 不整份覆盖 (它可能含
      // 键盘内存里没有的更新值)。
      var appConfig = (try? HamsterConfigurationRepositories.shared
        .loadAppConfigurationFromUserDefaults()) ?? HamsterConfiguration(
          general: GeneralConfiguration(),
          toolbar: KeyboardToolbarConfiguration(),
          keyboard: KeyboardConfiguration(),
          rime: RimeConfiguration(),
          swipe: KeyboardSwipeConfiguration(),
          keyboards: nil)
      if appConfig.keyboard == nil { appConfig.keyboard = KeyboardConfiguration() }
      appConfig.keyboard?.keyboardHeightScale = config.keyboard?.keyboardHeightScale
      appConfig.keyboard?.candidateFontSize = config.keyboard?.candidateFontSize
      appConfig.keyboard?.enableKeySounds = config.keyboard?.enableKeySounds
      appConfig.keyboard?.enableHapticFeedback = config.keyboard?.enableHapticFeedback
      appConfig.keyboard?.hapticFeedbackIntensity = config.keyboard?.hapticFeedbackIntensity
      appConfig.keyboard?.enableSwipeUpQuickInput = config.keyboard?.enableSwipeUpQuickInput
      appConfig.toolbar?.candidateWordFontSize = config.toolbar?.candidateWordFontSize
      try HamsterConfigurationRepositories.shared.saveAppConfigurationToUserDefaults(appConfig)
      try HamsterConfigurationRepositories.shared.saveToPropertyList(
        config: config,
        path: FileManager.appGroupUserDataDirectoryURL
          .appendingPathComponent("/build/hamster.plist"))
      // 自己写的 plist 登记 mtime (270): 下次弹出不重读
      // 自己这一份; 写失败走 catch, plist 未变, 内存新值
      // (含震动开关) 不会被下次弹出的重读回滚。
      keyboardContext.noteHamsterPlistWritten()
    } catch {
      Logger.statistics.error("tool menu setting save error: \(error.localizedDescription)")
    }
    if tileID == "candidateFont" {
      // 候选字号即时生效: 样式是缓存的, 按新配置重算并
      // 推给候选栏, 不等下次打开键盘。
      style = appearance.candidateBarStyle
      candidateBarView.setStyle(style)
    }
    NotificationCenter.default.post(
      name: Self.didChangeToolSettingsNotification, object: self)
  }

  /// 工具菜单偏好变更通知: 控制器据此刷新反馈设置与布局。
  static let didChangeToolSettingsNotification =
    Notification.Name("KeyboardToolbarView.didChangeToolSettings")

  /// 覆盖面板打开时隐藏键盘内容: 容器 (键盘根视图) 里除覆盖面板外、
  /// 除工具栏自身外的视图, 即按键容器。面板透明, 露出的就是根视图自身的底色,
  /// 与键盘本体绝对一致 (深色模式同样成立)。
  /// 注意: 工具栏不藏——菜单面板是透明的, 只能盖住按键区 (面板顶贴工具栏底边,
  /// 见 showMenuPanel); 工具栏保持可见可点, 格子图标才能再点一下关闭菜单,
  /// ⌄ 才能在菜单开着时收键盘 (第 7 轮)。恢复时机: 面板关闭
  /// (dismissMenuPanel) 与键盘隐藏 (didMoveToWindow -> dismissAllPanels),
  /// 两处都调恢复, 不会藏住。
  private var overlayHiddenViews: [UIView] = []

  private func hideKeyboardContentForOverlayPanel() {
    guard let container = superview, overlayHiddenViews.isEmpty else { return }
    // show 前已调 dismissAllPanels, 此时容器里没有残留面板;
    // 只跳过已知的覆盖面板类 (防御性, 正常情况下一个都没有)。
    // self 是工具栏自身, 不藏 (见上面注释)。
    var hidden: [UIView] = []
    for view in container.subviews where !isOverlayPanelView(view) && view !== self {
      view.isHidden = true
      hidden.append(view)
    }
    overlayHiddenViews = hidden
  }

  private func restoreKeyboardContentForOverlayPanel() {
    overlayHiddenViews.forEach { $0.isHidden = false }
    overlayHiddenViews.removeAll()
  }

  private func isOverlayPanelView(_ view: UIView) -> Bool {
    view is KeyboardToolbarMenuPanelView
      || view is KeyboardTextListPanelView
      || view is KeyboardToolbarCustomizePanelView
      || view is KeyboardPasteSegmentsPanelView
  }

  /// 点宫格后的动作。
  /// "syncNow" 不在菜单宫格里, 但仍是工具栏按钮的 id。
  /// 「管理常用语」已删: 新增/编辑就在常用语面板内 (2026-12-24)。
  /// 没有 "dismiss": 收起键盘不在菜单里, 只在工具栏最右的固定 ⌄ 按钮上。
  private func handleMenuSelection(_ tileID: String) {
    switch tileID {
    case "clipboard":
      showClipboardHistoryPanel()
    case "phrases":
      showCommonPhrasesPanel()
    case "switchLayout":
      toggleChineseKeyboardLayout()
    case "customize":
      showToolbarCustomizePanel()
    case "syncNow":
      ClipboardSyncService.shared.syncNow()
    case "settings":
      // 跳回主 App 设置首页: HamsterConstants.appURL 与 Info.plist
      // 里注册的 hamster scheme 一致 (不要手写 scheme 字符串);
      // /main 由 SceneDelegate 接住后 navigation(.main) 回到设置首页。
      actionHandler.handle(.release, on: .url(URL(string: HamsterConstants.appURL + "/main"), id: "openHamster"))
    default:
      break
    }
  }

  /// 关掉所有覆盖面板 (打开任一面板前先调, 同一时间只展示一个)。
  /// 全文展开视图不走这里 (它盖在剪贴板面板之上, 关掉它应回到面板)。
  private func dismissAllPanels() {
    dismissTextListPanel()
    dismissCustomizePanel()
    dismissMenuPanel()
    dismissSegmentsPanel()
    dismissImagePastePanel()
    dismissExpandedClipboardView()
  }

  // MARK: - 切换 26 键 / 九宫格

  /// 当前中文主键盘是否为九宫格。当前就在中文主键盘上时以屏幕上的类型为准
  /// (用户可能用地球键临时切换过); 否则用保存过的选择; 从未保存过时看当前类型。
  private var currentChineseLayoutIsNineGrid: Bool {
    let type = keyboardContext.keyboardType
    if type.isChineseNineGrid || type.isChinesePrimaryKeyboard {
      return type.isChineseNineGrid
    }
    if let saved = UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid {
      return saved
    }
    return type.isChineseNineGrid
  }

  /// 在中文九宫格与 26 键全键盘之间切换, 并持久化选择 (下次打开键盘保持)。
  /// 用现有的 setKeyboardType 机制切换, KeyboardRootView 监听到类型变化后重建键盘,
  /// 不需要重启键盘。菜单宫格每次打开时现算标题, 不需要刷新。
  private func toggleChineseKeyboardLayout() {
    let toNineGrid = !currentChineseLayoutIsNineGrid
    UserDefaults.hamster.chinesePrimaryKeyboardIsNineGrid = toNineGrid
    keyboardContext.setKeyboardType(toNineGrid ? .chineseNineGrid : .chinese(.lowercased))
    // 276: 删第 10 轮的"保险"第二写者。它在
    // setKeyboardType 后同步读可能已陈旧的
    // currentSchema 缓存、先写缓存再排队
    // setupRimeInputSchema (执行时又读缓存定方案),
    // 与 controller sink 的布局对账是两个无协调
    // 写者: 缓存先被写成 t9、排队切方案被后续
    // 操作改序/覆盖时, 缓存=t9 而引擎=rime_ice,
    // 旧 applyLayoutSchemaNow 的缓存门随即误判
    // "没变"永不补切, 切回九键纯数字。现在布局
    // ->方案/ascii 只有一个写者: controller 对
    // keyboardTypePublished 的 sink 单操作对账
    // (以引擎实际方案为准), 弹出时再对账一次;
    // selectSchemas 补齐两套内置方案由
    // QiziLayoutSchema.applyToSharedDefaults 做。
  }

  // MARK: - 工具栏按钮重建 (定制工具栏, 自由顺序)

  /// 工具栏左侧工具容器: 侧属性为左的工具按顺序从左往右紧凑排列,
  /// 间距固定 12pt, 不均分、不拉伸 (distribution .fill)。
  /// 菜单按钮 (iconButton) 固定最左, 不参与排序。
  private lazy var leftToolsStackView: UIStackView = makeToolsStackView()

  /// 工具栏右侧工具容器: 侧属性为右的工具按顺序从左往右紧凑排列,
  /// 靠右贴着收起键盘 (⌄); 间距与左侧一致 (12pt)。
  private lazy var rightToolsStackView: UIStackView = makeToolsStackView()

  private func makeToolsStackView() -> UIStackView {
    let stack = UIStackView()
    stack.axis = .horizontal
    stack.spacing = 12
    stack.alignment = .center
    stack.distribution = .fill
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
  }

  /// 工具栏按钮布局 (只建一次): 菜单按钮固定最左, 左侧工具容器跟在它
  /// 后面, 右侧工具容器贴着最右的收起键盘 (⌄); 收起键盘 (⌄) 固定最右
  /// (第 7 轮: 它是固定按钮, 不进工具容器、不参与排序和定制;
  /// 尺寸与左侧菜单按钮同一套, 宽由图标 intrinsic 决定)。
  /// 左右容器之间不强制贴边: 工具少时中间留白, 工具多时两边向中间伸展。
  private var toolsStackLayoutSetup = false

  private func setupToolsStackLayoutIfNeeded() {
    guard !toolsStackLayoutSetup else { return }
    toolsStackLayoutSetup = true
    commonFunctionBar.addSubview(iconButton)
    commonFunctionBar.addSubview(leftToolsStackView)
    commonFunctionBar.addSubview(rightToolsStackView)
    commonFunctionBar.addSubview(dismissKeyboardButton)
    // 临时撤回图标的横向锚点 (三条互斥): 临时图片图标在时贴它左边,
    // 图片不在、临时复制图标在时贴临时复制左边, 两个都不在时直接贴
    // 右侧工具组左边。这里只创建不激活——激活由
    // updateTransientButtonsLayout 按当前状态切换 (同时只激活一条)。
    undoTrailingToImageConstraint = undoDeleteButton.trailingAnchor.constraint(equalTo: tempImageButton.leadingAnchor, constant: -12)
    undoTrailingToTempCopyConstraint = undoDeleteButton.trailingAnchor.constraint(equalTo: tempCopyButton.leadingAnchor, constant: -12)
    undoTrailingToRightStackConstraint = undoDeleteButton.trailingAnchor.constraint(equalTo: rightToolsStackView.leadingAnchor, constant: -12)
    // 临时图片图标的横向锚点 (两条互斥): 临时复制图标在时贴它左边,
    // 不在时直接贴右侧工具组左边。同样只创建不激活。
    imageTrailingToTempCopyConstraint = tempImageButton.trailingAnchor.constraint(equalTo: tempCopyButton.leadingAnchor, constant: -12)
    imageTrailingToRightStackConstraint = tempImageButton.trailingAnchor.constraint(equalTo: rightToolsStackView.leadingAnchor, constant: -12)
    NSLayoutConstraint.activate([
      // 左右各内缩 12pt: 圆钮原贴边 (0), 被系统面板圆角/屏幕边缘
      // 裁掉半个 (2026-12-20 截图); 参考截图首圆左距约 14pt。
      iconButton.leadingAnchor.constraint(equalTo: commonFunctionBar.leadingAnchor, constant: 12),
      iconButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      // 不再加 top<=栏顶 / 栏底>=钮底 的不等式: 它们与 centerY
      // 一起把钮高撑到整栏高 (55pt), 正是竖椭圆的成因。
      iconButton.heightAnchor.constraint(equalTo: iconButton.widthAnchor),

      leftToolsStackView.leadingAnchor.constraint(equalTo: iconButton.trailingAnchor, constant: 12),
      leftToolsStackView.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      // 左容器不盖住右容器 (工具太多时向中间伸展, 这条是保险)。
      leftToolsStackView.trailingAnchor.constraint(lessThanOrEqualTo: rightToolsStackView.leadingAnchor, constant: -12),

      rightToolsStackView.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      // 右容器不盖住左容器, 也不盖住右边的收起键盘
      // (小屏 6 个工具约 280pt, 仍在栏宽内; 这两条是保险)。
      rightToolsStackView.leadingAnchor.constraint(greaterThanOrEqualTo: leftToolsStackView.trailingAnchor, constant: 12),
      rightToolsStackView.trailingAnchor.constraint(equalTo: dismissKeyboardButton.leadingAnchor, constant: -12),
      // 临时复制图标钉在右侧工具组左侧 (2026-11-26 用户要求: 临时复制排在固定工具左侧)。
      tempCopyButton.trailingAnchor.constraint(equalTo: rightToolsStackView.leadingAnchor, constant: -12),

      dismissKeyboardButton.trailingAnchor.constraint(equalTo: commonFunctionBar.trailingAnchor, constant: -12),
      dismissKeyboardButton.centerYAnchor.constraint(equalTo: commonFunctionBar.centerYAnchor),
      dismissKeyboardButton.heightAnchor.constraint(equalTo: dismissKeyboardButton.widthAnchor),
    ])
    // 工具组建好后把临时图标的横向锚点按当前状态落一次
    // (撤回通知可能比工具组建好先到)。
    updateTransientButtonsLayout()
  }

  /// 按左右侧重建工具栏按钮: 左侧菜单按钮常驻 (配置开启时),
  /// 永远在最左, 不参与排序; 6 个工具按 toolbarToolsOrder 的顺序、
  /// 按各自侧属性 (toolbarToolSides) 分进左右两个容器,
  /// 每组内从左往右紧凑排列 (12pt)。
  /// 收起键盘 (⌄) 不在容器里: 它是钉死在工具栏最右的固定按钮
  /// (见 setupToolsStackLayoutIfNeeded), 不再受 YAML 的
  /// displayKeyboardDismissButton 开关影响——那个开关在老用户
  /// 已保存的配置里是关的, 之前导致收起键盘在工具栏上根本不出现。
  /// 重建时退出定制态 (晃动清掉)。
  func rebuildToolbarButtons() {
    // 一次性迁移 (ITEM 2 修复): 旧模型下藏在顺序里 (可见开关关着) 的
    // 已拿掉工具先清掉, 再跑后面的迁移——顺序从此是成员的唯一事实来源,
    // 渲染只看顺序, 任何重建/迁移都不会把已拿掉的工具复活 (只跑一次)。
    UserDefaults.hamster.migrateToolbarOrderPruneHiddenIfNeeded()
    // 一次性迁移: 分区顺序展平成自由顺序 (只跑一次, 见 UserDefaults+)。
    UserDefaults.hamster.migrateToolbarToolsOrderFromZonesIfNeeded()
    // 一次性迁移 (第 12 轮): 默认工具误记进"亲手加上去"集合的清掉 (只跑一次)。
    UserDefaults.hamster.migrateToolbarUserAddedDefaultsIfNeeded()
    // 一次性迁移 (2026-11-24 B2): 已存常用语里混有的旧内置 10 条默认
    // 短语删掉, 用户自己加的短语保留 (只跑一次)。
    UserDefaults.hamster.migrateCommonPhrasesRemoveBuiltinsIfNeeded()
    setupToolsStackLayoutIfNeeded()
    // 退出定制态: 晃动停掉 (重建后位置/归属可能已变)。
    exitToolbarCustomizeMode()
    for stackView in [leftToolsStackView, rightToolsStackView] {
      stackView.arrangedSubviews.forEach { stackView.removeArrangedSubview($0); $0.removeFromSuperview() }
    }

    // 工具 id -> 按钮 (6 个, 与 toolbarToolDefinitions() 一一对应)。
    func buttonForTool(_ toolID: String) -> UIButton? {
      switch toolID {
      case "clipboard": return clipboardButton
      case "phrases": return phrasesButton
      case "switchLayout": return switchLayoutButton
      case "syncNow": return syncNowButton
      case "settings": return settingsButton
      default: return nil
      }
    }

    // 在顺序里的工具按顺序、按侧上栏 (ITEM 2 修复: 顺序是成员的唯一
    // 事实来源, 不再另用可见集合过滤——那个集合未设置过时默认全部显示,
    // 会把已拿掉的工具复活; 拿掉 = 从顺序里删掉, 见 removeToolbarToolFromBar)。
    for toolID in UserDefaults.hamster.toolbarToolsOrder {
      guard let button = buttonForTool(toolID) else { continue }
      button.isHidden = isPasteRowVisible
      attachToolbarToolLongPress(to: button)
      if UserDefaults.hamster.toolbarToolSide(for: toolID) == .right {
        rightToolsStackView.addArrangedSubview(button)
      } else {
        leftToolsStackView.addArrangedSubview(button)
      }
    }

    // 收起键盘固定在最右, 粘贴行出现时同样隐藏。
    dismissKeyboardButton.isHidden = isPasteRowVisible
    iconButton.isHidden = !keyboardContext.displayAppIconButton || isPasteRowVisible
  }

  /// 当前工具栏上的工具按钮 (左右容器里的全部, 按栏上顺序:
  /// 先左组、后右组; 晃动/拖动都用这份列表, 不用再分开拼)。
  private var toolbarToolButtons: [UIButton] {
    let left = leftToolsStackView.arrangedSubviews.compactMap { $0 as? UIButton }
    let right = rightToolsStackView.arrangedSubviews.compactMap { $0 as? UIButton }
    return left + right
  }

  /// 按当前两个容器的实际排列保存整栏布局 (左组 id + 右组 id,
  /// 见 UserDefaults.saveToolbarLayout: 顺序 + 两侧属性一起写盘;
  /// ITEM 2 修复: 只存栏上这两个组, 不在栈里的工具不进顺序、
  /// 回工具池, 不会借这次保存复活)。
  private func saveToolbarLayoutFromStacks() {
    let leftIDs = leftToolsStackView.arrangedSubviews.compactMap { ($0 as? UIButton).flatMap { toolID(for: $0) } }
    let rightIDs = rightToolsStackView.arrangedSubviews.compactMap { ($0 as? UIButton).flatMap { toolID(for: $0) } }
    UserDefaults.hamster.saveToolbarLayout(leftIDs: leftIDs, rightIDs: rightIDs)
  }

  /// 给工具按钮挂一次长按手势 (rebuild 会反复调, 只挂一次)。
  /// 菜单格子图标与 ⌄ 收起键盘不在这里, 不挂长按。
  /// 哪个工具由回调里的 toolID(for:) 按按钮实例反查。
  private func attachToolbarToolLongPress(to button: UIButton) {
    // 原始触摸跟踪 (点按判定, 见 shouldFireToolbarTool):
    // rebuild 会反复调这里, 回调直接覆盖即可。
    if let circleButton = button as? QiziToolCircleButton {
      circleButton.onTouchBegan = { [weak self, weak button] point in
        guard let self, let button, let toolID = self.toolID(for: button) else { return }
        self.toolbarTouchToolID = toolID
        self.toolbarTouchBeganAt = Date().timeIntervalSince1970
        self.toolbarTouchStartPoint = point
        self.toolbarTouchMoved = false
      }
      circleButton.onTouchMoved = { [weak self, weak button] point in
        guard let self, let button, let toolID = self.toolID(for: button),
              self.toolbarTouchToolID == toolID else { return }
        let dx = point.x - self.toolbarTouchStartPoint.x
        let dy = point.y - self.toolbarTouchStartPoint.y
        if hypot(dx, dy) > Self.toolbarTapMoveTolerance {
          self.toolbarTouchMoved = true
        }
      }
    }
    if button.gestureRecognizers?.contains(where: { $0 is UILongPressGestureRecognizer }) == true { return }
    let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(toolbarToolLongPressed(_:)))
    recognizer.minimumPressDuration = isToolbarCustomizeMode || customizePanelOpen
      ? Self.toolbarEditLongPressDuration : Self.toolbarLongPressDuration
    // 拿起前手指可以先动: 默认 allowableMovement 只有 10pt,
    // 触摸后立刻拖动 (不等长按) 会让长按判定直接失败,
    // 松手反而触发工具——这正是「摸图标触发工具而不是
    // 拖动」的根源。放开移动容限后, 拖动途中到时即拿起,
    // 快照带抓起偏移跟手指走, 不跳变。
    recognizer.allowableMovement = .greatestFiniteMagnitude
    // 长按一旦识别就取消按钮的触摸, 松手后不会再触发点按动作
    // (拖完/删完不会顺手打开该工具的面板)。
    recognizer.cancelsTouchesInView = true
    button.addGestureRecognizer(recognizer)
  }

  /// 工具点按是否成立: 只在快速松手 (长按时长内)、手指
  /// 没移动超过容限、不在编辑态 (晃动/定制面板开着时
  /// 触摸图标只为拖动, 永不触发工具)、不在拖动中/刚
  /// 拖完时触发。apple_design gestures.md: 长按与点按
  /// 必须可区分, 编辑态拖动不与激活打架。
  private func shouldFireToolbarTool(_ toolID: String) -> Bool {
    if isToolbarCustomizeMode || customizePanelOpen { return false }
    if toolbarDraggedToolID != nil { return false }
    if Date().timeIntervalSince1970 - toolbarDragEndedAt < 0.5 { return false }
    guard toolbarTouchToolID == toolID else { return true }
    if toolbarTouchMoved { return false }
    let held = Date().timeIntervalSince1970 - toolbarTouchBeganAt
    return held < Self.toolbarLongPressDuration
  }

  /// 进/出编辑态时同步长按拿起时长 (编辑态近乎即时)。
  private func updateToolbarLongPressDurations() {
    let duration = isToolbarCustomizeMode || customizePanelOpen
      ? Self.toolbarEditLongPressDuration : Self.toolbarLongPressDuration
    for button in toolbarToolButtons {
      button.gestureRecognizers?
        .compactMap { $0 as? UILongPressGestureRecognizer }
        .forEach { $0.minimumPressDuration = duration }
    }
  }

  /// 工具按钮实例 -> toolID (6 个按钮与 toolID 一一对应)。
  private func toolID(for button: UIButton) -> String? {
    if button === clipboardButton { return "clipboard" }
    if button === phrasesButton { return "phrases" }
    if button === switchLayoutButton { return "switchLayout" }
    if button === syncNowButton { return "syncNow" }
    if button === settingsButton { return "settings" }
    return nil
  }

  /// 工具栏长按: 拖动换位/换侧, 或原地长按进定制态 (晃动)。
  /// 拖动时快照跟手指走 (x 和 y 都跟, 不钉在行中心线; 抓起偏移一直
  /// 带着, 快照不跳变), 原按钮 alpha 0 留在栈里当"活占位坑",
  /// 其余按钮随手指实时换位; 松手时快照飞回按钮落点再消失,
  /// 落点按"其余按钮中点为界" (中线分侧, 见 toolbarInsertionTarget,
  /// 即离哪侧近进哪侧)。
  /// 拖动时按手指 x 实时换位并写盘 (侧 + 顺序), 松手即保存并退出定制态;
  /// 手指在工具栏左半区 → 左侧容器, 右半区 → 右侧容器 (第 9 轮);
  /// 组内位置按“去掉被拖按钮后的其余按钮中点”为界, 不会错一位。
  /// 靠近左右边缘 48pt 时吸附到该侧端点 (第 13 轮, 第 12 轮定制面板
  /// 顶行同款, 进区轻震一次)。
  /// 原地长按松手则留在定制态 (全部图标晃动), 3 秒无操作自动退出。
  @objc private func toolbarToolLongPressed(_ recognizer: UILongPressGestureRecognizer) {
    guard let button = recognizer.view as? UIButton,
          let toolID = toolID(for: button) else { return }
    switch recognizer.state {
    case .began:
      // 开始拖动: 进定制态 (晃动) + 震动一下 + 提起快照
      // 表示“拎起来了”; touchDown 留下的按压底色要清掉, 否则松手后按钮一直亮着。
      enterToolbarCustomizeMode()
      toolbarDraggedToolID = toolID
      toolbarDragStartX = recognizer.location(in: commonFunctionBar).x
      toolbarDragMoved = false
      toolbarDragSnappedRight = nil
      // 拿起回执: 中等震动一下 (比换位 tick 重一档, 一听
      // 就知道拎起来了; playing-haptics.md: 触感与动作
      // 重量匹配)。
      let liftHaptic = UIImpactFeedbackGenerator(style: .medium)
      liftHaptic.prepare()
      liftHaptic.impactOccurred()
      button.backgroundColor = style.toolbarButtonBackgroundColor
      // 上一次拖动的快照若还在飞 (0.15s 落下动画没跑完就又抓起来),
      // 先拿掉, 免得两个快照叠在一起 (旧动画的 completion 里有
      // toolbarDraggedToolID 守卫, 不会把这次的按钮 alpha 改回去)。
      toolbarDragSnapshot?.removeFromSuperview()
      toolbarDragSnapshot = nil
      toolbarDragGrabOffset = .zero
      // 提起快照跟手指走 (第 14 轮, 与池子贴纸同款 1.15× + 阴影):
      // 原按钮 alpha 0 留在栈里当"活占位坑"。
      if let snapshot = button.snapshotView(afterScreenUpdates: true) {
        snapshot.frame = button.convert(button.bounds, to: commonFunctionBar)
        snapshot.isUserInteractionEnabled = false
        snapshot.layer.shadowColor = UIColor.black.cgColor
        snapshot.layer.shadowOpacity = 0
        snapshot.layer.shadowRadius = 8
        snapshot.layer.shadowOffset = CGSize(width: 0, height: 4)
        commonFunctionBar.addSubview(snapshot)
        // 拿起动画: 1.0 -> 1.15 放大 + 阴影浮现 (spring,
        // 减弱动态时直接到位); 快照中心不动, 不跳变。
        if QiziMotion.reduceMotion {
          snapshot.transform = CGAffineTransform(scaleX: 1.15, y: 1.15)
          snapshot.layer.shadowOpacity = 0.25
        } else {
          UIView.animate(
            withDuration: 0.18, delay: 0,
            usingSpringWithDamping: 0.7, initialSpringVelocity: 0.5,
            options: [.allowUserInteraction, .beginFromCurrentState]
          ) {
            snapshot.transform = CGAffineTransform(scaleX: 1.15, y: 1.15)
          }
          let shadowFade = CABasicAnimation(keyPath: "shadowOpacity")
          shadowFade.fromValue = 0
          shadowFade.toValue = 0.25
          shadowFade.duration = 0.18
          snapshot.layer.add(shadowFade, forKey: "liftShadow")
          snapshot.layer.shadowOpacity = 0.25
        }
        toolbarDragSnapshot = snapshot
        let finger = recognizer.location(in: commonFunctionBar)
        toolbarDragGrabOffset = CGPoint(x: finger.x - snapshot.center.x, y: finger.y - snapshot.center.y)
        button.alpha = 0
      } else {
        // 快照失败时回退到旧行为: 原按钮放大表示拎起来了。
        UIView.animate(withDuration: 0.15) {
          button.transform = CGAffineTransform(scaleX: 1.15, y: 1.15)
          button.alpha = 0.85
        }
      }
    case .changed:
      guard toolbarDraggedToolID == toolID else { return }
      // 快照跟手指走 (x 和 y 都跟, 不钉在行中心线): 抓起偏移一直带着;
      // y 夹在工具栏上下各 12pt 内, 手指甩出栏外图标不飞走。
      // 放在 12pt 移动阈值判断之前: 没开始换位时图标也要跟着手指微动。
      if let snapshot = toolbarDragSnapshot {
        let finger = recognizer.location(in: commonFunctionBar)
        var center = CGPoint(x: finger.x - toolbarDragGrabOffset.x, y: finger.y - toolbarDragGrabOffset.y)
        center.y = min(max(center.y, commonFunctionBar.bounds.minY - 12), commonFunctionBar.bounds.maxY + 12)
        snapshot.center = center
      }
      let x = recognizer.location(in: commonFunctionBar).x
      if abs(x - toolbarDragStartX) > 12 { toolbarDragMoved = true }
      guard toolbarDragMoved else { return }
      restartToolbarCustomizeModeTimer()
      // 落点: 左右边缘 48pt 内吸附到该侧端点 (左组首位/右组末位,
      // 第 12 轮定制面板顶行同款, 进区轻震一次); 中间区域按其余按钮
      // 中点算位置 (与原来一致: 手指在哪半区进哪侧容器)。
      let target: (isRight: Bool, index: Int)
      if x <= Self.toolbarSnapEdgeWidth {
        if toolbarDragSnappedRight != false {
          toolbarDragSnappedRight = false
          UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        target = (false, 0)
      } else if x >= commonFunctionBar.bounds.width - Self.toolbarSnapEdgeWidth {
        if toolbarDragSnappedRight != true {
          toolbarDragSnappedRight = true
          UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        let rightCount = rightToolsStackView.arrangedSubviews.compactMap { $0 as? UIButton }.filter { $0 !== button }.count
        target = (true, rightCount)
      } else {
        toolbarDragSnappedRight = nil
        target = toolbarInsertionTarget(forX: x, excluding: button)
      }
      let targetStackView = target.isRight ? rightToolsStackView : leftToolsStackView
      let targetIndex = target.index
      let currentStackView = button.superview as? UIStackView
      guard let currentIndex = currentStackView?.arrangedSubviews.firstIndex(of: button),
            currentStackView !== targetStackView || currentIndex != targetIndex else { return }
      currentStackView?.removeArrangedSubview(button)
      targetStackView.insertArrangedSubview(button, at: min(targetIndex, targetStackView.arrangedSubviews.count))
      saveToolbarLayoutFromStacks()
      // 注意 (第 12 轮): 拖动换位/换侧不再记为"亲手加上去"——墨盘格子只表示
      // "在定制面板池子里点按加入过"。已经在栏上的工具 (尤其是默认的
      // 剪贴板/常用语) 只是挪了个位置, 不是加上去的; 旧规则 (第 10 轮)
      // 把拖动也算亲手加, 长按拖一下就把默认工具记进来, 菜单里一直墨盘着。
    case .ended, .cancelled:
      guard toolbarDraggedToolID == toolID else { return }
      toolbarDraggedToolID = nil
      toolbarDragEndedAt = Date().timeIntervalSince1970
      toolbarTouchMoved = true
      toolbarDragSnappedRight = nil
      // 快照飞回按钮落点、缩回原大、淡出后消失, 原按钮恢复显示
      // (快照是按钮的替身, 松手时两者重合, 不闪一下);
      // completion 里只在"当前没有新拖动"时恢复 alpha——
      // 若 0.15s 内又抓起同一按钮, 新拖动拥有该按钮的 alpha。
      // 没快照 (创建失败回退到旧行为) 时直接恢复原按钮。
      if let snapshot = toolbarDragSnapshot {
        toolbarDragSnapshot = nil
        toolbarDragGrabOffset = .zero
        let targetFrame = button.convert(button.bounds, to: commonFunctionBar)
        let targetCenter = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
        UIView.animate(withDuration: 0.15, animations: {
          snapshot.center = targetCenter
          snapshot.transform = .identity
          snapshot.alpha = 0
        }, completion: { [weak self] _ in
          snapshot.removeFromSuperview()
          if self?.toolbarDraggedToolID == nil {
            button.alpha = 1.0
          }
        })
      } else {
        UIView.animate(withDuration: 0.15) {
          button.transform = .identity
          button.alpha = 1.0
        }
      }
      // 拖动过: 位置已实时保存, 松手退出定制态。
      // 没拖动过 (原地长按松手): 留在定制态 (晃动), 3 秒无操作自动退出;
      // 取消手势直接退出, 不留定制态。
      if toolbarDragMoved || recognizer.state == .cancelled {
        exitToolbarCustomizeMode()
      } else if recognizer.state == .ended {
        restartToolbarCustomizeModeTimer()
      }
    default:
      break
    }
  }

  /// 手指 x (commonFunctionBar 坐标系) 对应的落点: 哪侧容器、组内第几个。
  /// 以工具栏中线分侧, 组内位置按其余按钮中点为界 (池子贴纸拖入时也用
  /// 同一套算法, 见 poolDragHover; excluding 为 nil 时不排除任何按钮)。
  private func toolbarInsertionTarget(forX x: CGFloat, excluding draggedButton: UIButton?) -> (isRight: Bool, index: Int) {
    let targetStackView = x > commonFunctionBar.bounds.midX ? rightToolsStackView : leftToolsStackView
    let isRight = targetStackView === rightToolsStackView
    let others = targetStackView.arrangedSubviews.compactMap { $0 as? UIButton }.filter { $0 !== draggedButton }
    var targetIndex = others.count
    for (index, other) in others.enumerated() {
      // 按钮中点换算到 commonFunctionBar 坐标系再比较 (两个容器坐标系不同)。
      let otherCenterX = commonFunctionBar.convert(other.center, from: other.superview).x
      if x < otherCenterX {
        targetIndex = index
        break
      }
    }
    return (isRight, targetIndex)
  }

  // MARK: - 工具栏定制态 (晃动; 无删除徽标, 取消固定走工具池点按)

  /// 进定制态: 全部工具图标像 iOS 主屏幕编辑态一样晃动,
  /// 表示可拖动换位/换侧; 不挂删除徽标, 取消固定在定制
  /// 面板工具池里点按 墨盘贴纸。格子图标与 ⌄ 不晃动。
  private func enterToolbarCustomizeMode() {
    // 幂等: 每次都重跑一遍晃动, 新上栏的工具 (池子点按/拖入加入的)
    // 也能拿到晃动; 已在晃动的按钮 startToolbarWiggle 会跳过。
    // 3 秒定时器也每次重计。
    isToolbarCustomizeMode = true
    startToolbarWiggle()
    updateToolbarLongPressDurations()
    restartToolbarCustomizeModeTimer()
  }

  /// 退出定制态: 晃动停掉, 定时器停掉。
  /// 工具栏重建 / 点格子图标 / 点 ⌄ 时都调这里。
  private func exitToolbarCustomizeMode() {
    guard isToolbarCustomizeMode else { return }
    // 定制面板开着时不退出: 工具栏本身就是被编辑的那行, 3 秒无操作
    // 定时器和 rebuild 都不应该把它关掉; 面板关闭时 dismissCustomizePanel
    // 先清 customizePanelOpen 再调这里。
    guard !customizePanelOpen else { return }
    isToolbarCustomizeMode = false
    toolbarCustomizeModeTimer?.invalidate()
    toolbarCustomizeModeTimer = nil
    stopToolbarWiggle()
    updateToolbarLongPressDurations()
  }

  /// 定制态 3 秒无操作自动退出 (拖动会重新计时)。
  private func restartToolbarCustomizeModeTimer() {
    guard isToolbarCustomizeMode else { return }
    toolbarCustomizeModeTimer?.invalidate()
    toolbarCustomizeModeTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
      self?.exitToolbarCustomizeMode()
    }
  }

  /// iOS 主屏幕编辑态式晃动: 绕中心小幅左右摇 (±0.02 弧度),
  /// 0.25 秒一摇、无限循环; 拖动时的放大 (view.transform) 与它
  /// 不冲突 (晃动走 layer 的 rotation.z 动画)。
  private func startToolbarWiggle() {
    for button in toolbarToolButtons {
      guard button.layer.animation(forKey: "toolbarWiggle") == nil else { continue }
      let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
      animation.values = [-0.02, 0.02, -0.02]
      animation.duration = 0.25
      animation.repeatCount = .infinity
      animation.isRemovedOnCompletion = false
      button.layer.add(animation, forKey: "toolbarWiggle")
    }
  }

  private func stopToolbarWiggle() {
    for button in toolbarToolButtons {
      button.layer.removeAnimation(forKey: "toolbarWiggle")
    }
  }

  /// 从工具栏拿掉一个工具 (池子 墨盘贴纸点按关掉):
  /// 顺序里删掉 (回工具池) + 隐藏镜像集合同步清掉 + 清掉"亲手加上去"标记。
  /// 顺序是成员的唯一事实来源 (ITEM 2 修复): 只要顺序里没它, 任何重建 /
  /// 迁移 / 拖动保存都不会把它加回来; 只有显式点按加入 / 池子拖入 /
  /// 点"恢复默认" 能恢复。
  /// 留在定制态 (可连续删几个), 重新计时 3 秒自动退出;
  /// 定制面板开着时被删的工具回池, 池子里它的墨盘跟着去掉。
  private func removeToolbarToolFromBar(_ toolID: String) {
    var order = UserDefaults.hamster.toolbarToolsOrder
    order.removeAll { $0 == toolID }
    UserDefaults.hamster.toolbarToolsOrder = order
    UserDefaults.hamster.setToolbarToolVisible(toolID, visible: false)
    UserDefaults.hamster.unmarkToolbarToolUserAdded(toolID)
    rebuildToolbarButtons()
    // rebuild 会退出定制态 (面板没开时); 若栏上还有工具, 重新进定制态 (继续删)。
    if !toolbarToolButtons.isEmpty {
      enterToolbarCustomizeMode()
    }
    // 定制面板开着时: 被删的工具回池, 池子里它的墨盘要跟着去掉。
    if customizePanel != nil {
      customizePanel?.reload(allTools: customizeAllTools(), onToolbarIDs: customizeOnToolbarIDs())
    }
  }

  /// 统一工具注册表: 全部 5 个可上工具栏的工具 (id, 标题, 图标)。
  /// 「常用语管理」已并入「常用语」(面板内可编辑/添加), 不再单独占一格;
  /// 已存顺序里的 managePhrases 由 toolbarToolAllIDs 过滤自动清理。
  /// 与 UserDefaults.toolbarToolAllIDs 一一对应 (立即同步不在
  /// 菜单宫格里, 但仍是可上栏的工具, 故注册表不从 menuTiles 派生)。
  /// "定制工具栏"本身是入口, 不上栏; "收起键盘"是固定按钮, 也不在内。
  /// 标题/图标与 menuTiles() 同一套, 切换 26 键/九宫格的标题随当前布局而变。
  private func toolbarToolDefinitions() -> [(id: String, title: String, systemImage: String)] {
    let layoutTitle = currentChineseLayoutIsNineGrid ? "切换26键" : "切换九宫格"
    return [
      (id: "clipboard", title: "剪贴板", systemImage: QiziIcons.clipboard),
      (id: "phrases", title: "常用语", systemImage: QiziIcons.phrases),
      (id: "switchLayout", title: layoutTitle, systemImage: QiziIcons.switchLayout),
      (id: "syncNow", title: "立即同步剪贴板", systemImage: QiziIcons.syncNow),
      (id: "settings", title: "设置", systemImage: QiziIcons.settings),
    ]
  }

  /// 当前在工具栏上的工具 (按保存的顺序, 只含实际在栏上的工具)。
  /// 第 13 轮起只用来算池子墨盘 (customizeOnToolbarIDs)。
  /// 注意 (ITEM 2 修复): 顺序是成员的唯一事实来源, 这里只按顺序取、
  /// 不再另用可见集合过滤 (那个集合默认全部显示, 会把已拿掉的
  /// 旧模型残留工具算成"在栏上"、池子里一直墨盘着)。
  private func customizeTools() -> [(id: String, title: String, systemImage: String)] {
    let definitions = toolbarToolDefinitions()
    return UserDefaults.hamster.toolbarToolsOrder.compactMap { id in
      definitions.first { $0.id == id }
    }
  }

  /// 定制面板工具池列出的全部工具 (第 13 轮: 池子显示全部 6 个,
  /// 不再只列不在栏上的; 注册表顺序与菜单宫格一致)。
  private func customizeAllTools() -> [(id: String, title: String, systemImage: String)] {
    toolbarToolDefinitions()
  }

  /// 工具池里带墨盘的工具 id: 当前在工具栏上的 (可见的) 工具。
  /// 注意: 池子墨盘只表示"在栏上", 与菜单墨盘格的"亲手加上去"
  /// (toolbarUserAddedToolIDs) 不是同一回事。
  private func customizeOnToolbarIDs() -> Set<String> {
    Set(customizeTools().map { $0.id })
  }

  /// 打开定制工具栏面板 (第 13 轮: 就地编辑)。
  /// 面板顶贴工具栏底边、只盖住按键区, 真实工具栏露在上面进入编辑态
  /// (晃动, 见 enterToolbarCustomizeMode): 被编辑的那行就是键盘
  /// 界面上的那行、图标就是真实大小, 不再是面板里放大的复制品。
  /// 面板本身不透明 (opaquePanelBackgroundColor), 不用像菜单面板那样
  /// 先藏按键区——按键本来就被不透明面板盖住、点不到。
  /// 面板开着期间工具栏不退出编辑态 (见 exitToolbarCustomizeMode 里
  /// 的 customizePanelOpen 保护; 3 秒定时器、rebuild 都关不掉它),
  /// 直到面板关闭 (dismissCustomizePanel)。
  private func showToolbarCustomizePanel() {
    dismissAllPanels()
    guard let container = superview else { return }
    let panel = KeyboardToolbarCustomizePanelView()
    panel.panelBackgroundColor = opaquePanelBackgroundColor
    panel.onClose = { [weak self] in self?.dismissCustomizePanel() }
    // 点按加入: 从工具池放回工具栏, 追加到左侧末尾 (默认左;
    // 收起键盘是固定按钮, 不在顺序里, 不用再"插在它前面")。
    // 拖动可再调位置/换侧。拿掉的工具不在顺序里, 这里把它追加回去
    // (ITEM 2 修复: 顺序是成员的唯一事实来源)。
    panel.onAddTool = { [weak self] toolID in
      var order = UserDefaults.hamster.toolbarToolsOrder
      if !order.contains(toolID) {
        order.append(toolID)
        UserDefaults.hamster.toolbarToolsOrder = order
      }
      // 从池里加入默认放左侧 (想要放右侧再拖过去, 侧属性以这次写入为准)。
      UserDefaults.hamster.setToolbarToolSide(toolID, side: .left)
      UserDefaults.hamster.setToolbarToolVisible(toolID, visible: true)
      // 亲手在定制里加上去的, 菜单里该工具上墨盘 (第 10 轮)。
      // 标记只在这里 (第 12 轮规则): 池子拖入也走这里 (见 poolDragDrop),
      // 工具栏长按拖动换位/换侧不走这里、不标记。
      UserDefaults.hamster.markToolbarToolUserAdded(toolID)
      self?.rebuildToolbarButtons()
      // 新上栏的工具也要进编辑态 (晃动), 否则它光秃秃地站在栏上。
      self?.enterToolbarCustomizeMode()
      self?.customizePanel?.reload(
        allTools: self?.customizeAllTools() ?? [],
        onToolbarIDs: self?.customizeOnToolbarIDs() ?? [])
    }
    // 点按已在栏上的墨盘贴纸: 开关的"关"——从工具栏拿掉
    // (见 removeToolbarToolFromBar)。
    panel.onRemoveTool = { [weak self] toolID in
      self?.removeToolbarToolFromBar(toolID)
    }
    // 池子贴纸拖到真实工具栏上: 悬停时在栏上插占位坑并返回坑中心
    // (容器坐标系), 供面板的快照落下动画用; 手指不在工具栏上时
    // 返回 nil (占位坑已拿掉)。
    panel.onPoolDragHover = { [weak self] pointInContainer in
      self?.poolDragHover(pointInContainer: pointInContainer) ?? nil
    }
    // 池子贴纸按占位坑落进真实工具栏 (见 poolDragDrop)。
    panel.onPoolDragDrop = { [weak self] toolID in
      self?.poolDragDrop(toolID: toolID)
    }
    // 池子拖动取消/没放进工具栏: 拿掉栏上的占位坑。
    panel.onPoolDragCancel = { [weak self] in
      self?.removePoolDropPlaceholder()
    }
    panel.onReset = { [weak self] in
      UserDefaults.hamster.resetToolbarToolsOrder()
      self?.rebuildToolbarButtons()
      self?.enterToolbarCustomizeMode()
      self?.customizePanel?.reload(
        allTools: self?.customizeAllTools() ?? [],
        onToolbarIDs: self?.customizeOnToolbarIDs() ?? [])
    }
    panel.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(panel)
    NSLayoutConstraint.activate([
      panel.topAnchor.constraint(equalTo: bottomAnchor),
      panel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      panel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      panel.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    panel.reload(allTools: customizeAllTools(), onToolbarIDs: customizeOnToolbarIDs())
    customizePanel = panel
    // 面板开着时工具栏本身进入编辑态 (晃动)。
    customizePanelOpen = true
    enterToolbarCustomizeMode()
  }

  private func dismissCustomizePanel() {
    removePoolDropPlaceholder()
    customizePanel?.removeFromSuperview()
    customizePanel = nil
    // 先清标记再退出编辑态, 否则 exit 里的保护会把它拦住。
    customizePanelOpen = false
    exitToolbarCustomizeMode()
  }

  // MARK: - 池子贴纸拖到真实工具栏上 (第 13 轮)

  /// 池子贴纸拖到真实工具栏上方时: 手指在容器坐标系里的位置 ->
  /// 在对应组里插占位坑 (灰圆, 与工具按钮同大), 返回坑中心
  /// (容器坐标系) 供面板的快照落下动画用; 手指不在工具栏上时
  /// 拿掉占位坑并返回 nil。
  /// 落点算法与工具栏长按拖动同一套 (中线分侧 + 其余按钮中点定组内
  /// 位置, 左右边缘 48pt 吸附到端点, 见 toolbarInsertionTarget)。
  func poolDragHover(pointInContainer: CGPoint) -> CGPoint? {
    guard let container = superview else { return nil }
    let pointInBar = commonFunctionBar.convert(pointInContainer, from: container)
    let barFrame = commonFunctionBar.bounds.insetBy(dx: -8, dy: -12)
    guard barFrame.contains(pointInBar) else {
      removePoolDropPlaceholder()
      return nil
    }
    let x = pointInBar.x
    let target: (isRight: Bool, index: Int)
    if x <= Self.toolbarSnapEdgeWidth {
      target = (false, 0)
    } else if x >= commonFunctionBar.bounds.width - Self.toolbarSnapEdgeWidth {
      let rightCount = rightToolsStackView.arrangedSubviews.compactMap { $0 as? UIButton }.count
      target = (true, rightCount)
    } else {
      target = toolbarInsertionTarget(forX: x, excluding: nil)
    }
    if let current = poolDropTarget, current.isRight == target.isRight, current.index == target.index,
       poolDropPlaceholder != nil {
      return poolDropPlaceholderCenterInContainer()
    }
    removePoolDropPlaceholder()
    let placeholder = makeToolbarDropPlaceholderView()
    let targetStack = target.isRight ? rightToolsStackView : leftToolsStackView
    targetStack.insertArrangedSubview(placeholder, at: min(target.index, targetStack.arrangedSubviews.count))
    poolDropPlaceholder = placeholder
    poolDropTarget = target
    return poolDropPlaceholderCenterInContainer()
  }

  /// 池子贴纸按占位坑落进真实工具栏: 先走 onAddTool (与点按加入同一入口:
  /// 标记为亲手加上去的 + 追加到左组末尾 + 重建 + 池子刷新), 再按落点
  /// 纠正布局 (onAddTool 只认左组末尾) 并重建; 最后刷新池子墨盘。
  /// 没占位坑时什么都不做 (面板只在有落点时调这里)。
  func poolDragDrop(toolID: String) {
    guard let target = poolDropTarget else { return }
    removePoolDropPlaceholder()
    var leftIDs = leftToolsStackView.arrangedSubviews.compactMap { ($0 as? UIButton).flatMap { self.toolID(for: $0) } }
    var rightIDs = rightToolsStackView.arrangedSubviews.compactMap { ($0 as? UIButton).flatMap { self.toolID(for: $0) } }
    if target.isRight {
      rightIDs.insert(toolID, at: min(target.index, rightIDs.count))
    } else {
      leftIDs.insert(toolID, at: min(target.index, leftIDs.count))
    }
    // 1) 走 onAddTool: 标记 + 上栏 (标记只在这里, 见 UserDefaults+;
    // 拖动换位/换侧本身不标记, 池子拖入是"加入", 与点按同一入口)。
    customizePanel?.onAddTool?(toolID)
    // 2) 按落点纠正布局并重建 (onAddTool 只追加到左组末尾)。
    UserDefaults.hamster.saveToolbarLayout(leftIDs: leftIDs, rightIDs: rightIDs)
    rebuildToolbarButtons()
    enterToolbarCustomizeMode()
    customizePanel?.reload(allTools: customizeAllTools(), onToolbarIDs: customizeOnToolbarIDs())
  }

  /// 占位坑中心 (容器坐标系): 坑在左/右组栈里, 先换算到工具栏坐标系,
  /// 再换算到容器坐标系 (面板拿它当快照落下动画的目标点)。
  private func poolDropPlaceholderCenterInContainer() -> CGPoint? {
    guard let placeholder = poolDropPlaceholder,
          let placeholderSuperview = placeholder.superview,
          let container = superview else { return nil }
    let centerInBar = commonFunctionBar.convert(placeholder.center, from: placeholderSuperview)
    return convert(centerInBar, to: container)
  }

  /// 栏上的放下占位坑: 灰圆, 与工具按钮同大 (一眼能看出"贴纸会落在这里")。
  private func makeToolbarDropPlaceholderView() -> UIView {
    let view = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .tertiarySystemFill
    let buttonHeight = toolbarToolButtons.first?.bounds.height ?? 0
    let diameter: CGFloat = buttonHeight > 0 ? buttonHeight : 30
    view.layer.cornerRadius = diameter / 2
    view.alpha = 0.7
    NSLayoutConstraint.activate([
      view.widthAnchor.constraint(equalToConstant: diameter),
      view.heightAnchor.constraint(equalToConstant: diameter),
    ])
    return view
  }

  /// 拿掉栏上的放下占位坑 (拖出工具栏 / 放下提交 / 取消 / 面板关闭时)。
  private func removePoolDropPlaceholder() {
    guard let placeholder = poolDropPlaceholder else { return }
    if let stack = placeholder.superview as? UIStackView {
      stack.removeArrangedSubview(placeholder)
    }
    placeholder.removeFromSuperview()
    poolDropPlaceholder = nil
    poolDropTarget = nil
  }

  // MARK: - 粘贴提示行 (微信式: 文字在左, ⌄ 展开 + X 并排在右)

  /// 刷新粘贴提示: 仅在未输入 (工具栏显示) 时, 若剪贴板有未提示过的新内容则显示。
  /// iPhone 上复制的和 PC 同步过来的内容都会出现 (同步完成后会收到通知再刷新一次)。
  /// (第 17 轮第 7 项) 经 ClipboardSyncService.cachedPasteboardText() 读剪贴板:
  /// changeCount 未变时用持久化缓存, 不读 UIPasteboard、不弹"粘贴自xxx"横幅,
  /// 只有内容真的变了才读一次; 新内容到来时旧的临时折叠态失效 (内容已换)。
  func refreshClipboardChip() {
    #if canImport(UIKit)
      guard !commonFunctionBar.isHidden else {
        // 工具栏隐藏 (打字中): 文字提示行直接收掉; 图片提示行折成
        // 右侧临时图标 (图片图标打字时不藏, 仍是临时粘贴入口)。
        // 剪贴板里没图片了才收掉临时图标。
        if isPasteRowShowingImage {
          hideImagePasteRow(fold: true)
        } else {
          hideClipboardChip()
        }
        if !UIPasteboard.general.hasImages {
          hideTempImageIcon()
        }
        return
      }
      let currentChangeCount = UIPasteboard.general.changeCount
      if currentChangeCount != lastChipChangeCount {
        hideTempCopyIcon()
      }
      lastChipChangeCount = currentChangeCount
      lastReadPasteboardText = ClipboardSyncService.cachedPasteboardText()?
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if lastReadPasteboardText?.isEmpty == true {
        lastReadPasteboardText = nil
      }
      showClipboardChipFromCache()
      refreshImagePasteRow()
    #endif
  }

  /// 剪贴板里有图片时决定提示形态 (用户 2026-11-27: 新图片先在左边
  /// 出图标+文字的粘贴提示行, 没马上查看才折成右侧临时图标):
  /// - 没图片 / 已忽略过 (点开面板) → 提示行与临时图标都收掉;
  /// - 已折叠过 (打字 / 点 X 收起) → 提示行不再重推, 只亮右侧临时图标;
  /// - 新图片 → 左侧出图标+文字的粘贴提示行, 右侧临时图标先不亮。
  /// 只读 hasImages (元数据, 不读图片字节, 不弹"粘贴自 xxx"横幅)。
  /// 与文字提示行互不干扰: 图片剪贴板里 cachedPasteboardText 为空,
  /// 文字行本来就不会出来; 文字剪贴板里 hasImages 为假, 图片行也不会出来。
  /// 已忽略过 (点开面板) 的同一张图片不再重亮, 直到剪贴板换新内容。
  private func refreshImagePasteRow() {
    #if canImport(UIKit)
      guard !commonFunctionBar.isHidden else {
        // 工具栏隐藏 (打字中): 与 refreshClipboardChip 的早退同款——
        // 图片行折成右侧临时图标 (打字时不藏), 没图片才收掉临时图标。
        if isPasteRowShowingImage {
          hideImagePasteRow(fold: true)
        } else if !UIPasteboard.general.hasImages {
          hideTempImageIcon()
        }
        return
      }
      let currentChangeCount = UIPasteboard.general.changeCount
      guard UIPasteboard.general.hasImages else {
        hideImagePasteRow(fold: false)
        hideTempImageIcon()
        return
      }
      // 同一张图片只提示一次: 点开面板后记下 changeCount,
      // 剪贴板没换内容就不重推 (与文字提示行的已忽略记录同款思路,
      // 但图片没有文本哈希可记, 只认 changeCount)。
      if UserDefaults.hamster.tempImageDismissedChangeCount == currentChangeCount {
        hideImagePasteRow(fold: false)
        hideTempImageIcon()
        return
      }
      // 文字提示行正在展示时不抢行 (剪贴板里文字和图片互斥, 正常不会同时出现)。
      if isPasteRowVisible, clipboardChipText != nil {
        hideTempImageIcon()
        return
      }
      // 已折叠过 (打字 / 点 X 收起): 提示行不再重推, 只亮右侧临时图标。
      if UserDefaults.hamster.tempImageFoldedChangeCount == currentChangeCount {
        hideImagePasteRow(fold: false)
        tempImageChangeCount = currentChangeCount
        showTempImageIcon()
        return
      }
      // 已在提示同一张图片时不重复布局。
      if tempImageChangeCount == currentChangeCount, isPasteRowVisible, isPasteRowShowingImage {
        return
      }
      tempImageChangeCount = currentChangeCount
      displayImagePasteRow()
    #endif
  }

  /// 用缓存的剪贴板文本展示粘贴提示 (打字/输入变化时调用)。
  /// 只读 changeCount (整数, 不弹横幅) 判断缓存是否过期:
  /// 若剪贴板已变, 缓存过期, 不展示旧内容 (等下一次同步/定时检查刷新),
  /// 绝不在此读剪贴板内容。所以打字时不会再弹"粘贴自xxx"横幅。
  /// (第 17 轮第 7 项) 新视图实例的内存记录是 -1 时, 以持久化记录为准
  /// 恢复缓存文本, 同样不读剪贴板 (键盘扩展进程重建后也不重弹横幅)。
  func showClipboardChipFromCache() {
    guard !commonFunctionBar.isHidden else {
      hideClipboardChip()
      return
    }
    #if canImport(UIKit)
      if lastChipChangeCount == -1 {
        lastChipChangeCount = UserDefaults.hamster.clipboardLastSeenChangeCount
        lastReadPasteboardText = UserDefaults.hamster.clipboardLastSeenText?
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if lastReadPasteboardText?.isEmpty == true {
          lastReadPasteboardText = nil
        }
      }
      guard UIPasteboard.general.changeCount == lastChipChangeCount else {
        hideClipboardChip()
        return
      }
    #endif
    guard let text = lastReadPasteboardText, !text.isEmpty else {
      hideClipboardChip()
      return
    }
    // 打字折进临时图标的内容: 键盘重建后图标还在, 提示行不再重推同一条
    // 内容 (第 17 轮反馈修)。
    #if canImport(UIKit)
      if let folded = UserDefaults.hamster.tempCopyFoldedText,
         folded == text,
         UserDefaults.hamster.tempCopyFoldedChangeCount == UIPasteboard.general.changeCount
      {
        tempCopyText = folded
        showTempCopyIcon()
        return
      }
    #endif
    // 已粘贴/忽略过的内容不再重复提示, 直到剪贴板换成新内容。
    // 忽略记录持久化在共享 UserDefaults 里, 键盘重建 (隐藏再打开) 也不会丢。
    #if canImport(UIKit)
      if UserDefaults.hamster.isClipboardChipDismissed(
        hash: ClipboardSyncService.sha256(text),
        changeCount: UIPasteboard.general.changeCount)
      {
        hideClipboardChip()
        return
      }
    #endif
    // 已在展示同一内容时不重复布局
    if text == clipboardChipText, isPasteRowVisible {
      return
    }
    clipboardChipText = text
    displayPasteRow(text: text)
  }

  /// 显示微信式粘贴提示行 (文字 + ⌄ 展开 + X), 并暂时隐藏工具栏其他按钮。
  /// 文字行: 左侧恢复双页叠影图标, 右侧 ⌄ 显示 (图片行会把图标换成山景相框
  /// 并藏起 ⌄, 这里要恢复, 否则下一条文字行会沿用图片行的样子)。
  private func displayPasteRow(text: String) {
    // 单行显示, 换行符转空格, 超长由 label 截断
    let singleLine = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    pasteRowIconView.image = QiziIcons.image(QiziIcons.tempCopy, size: QiziIcons.bottomBarIconSize)
    pasteRowExpandButton.isHidden = false
    isPasteRowShowingImage = false
    pasteRowTextButton.setTitle(singleLine, for: .normal)
    pasteRowView.isHidden = false
    isPasteRowVisible = true
    setToolbarToolsHiddenForPasteRow(true)
  }

  /// 显示图片粘贴提示行 (仿微信, 用户 2026-11-27):
  /// 左侧 photo 图标 + "拷贝的图片"文字, 右侧 ⌄ 藏起来 (图片没有分段),
  /// X 保留。点文字打开图片面板; 点 X / 打字时折成右侧临时图片图标。
  /// 与文字行共用 pasteRowView (剪贴板里文字和图片互斥, 不会同时出现)。
  private func displayImagePasteRow() {
    pasteRowIconView.image = QiziIcons.image(QiziIcons.tempImage, size: QiziIcons.bottomBarIconSize)
    pasteRowTextButton.setTitle("拷贝的图片", for: .normal)
    pasteRowExpandButton.isHidden = true
    isPasteRowShowingImage = true
    pasteRowView.isHidden = false
    isPasteRowVisible = true
    setToolbarToolsHiddenForPasteRow(true)
    hideTempImageIcon()
  }

  /// 收掉图片粘贴提示行。fold=true 表示"这次先不看": 记下折叠态并亮起
  /// 右侧临时图片图标 (点临时图标还能打开); fold=false 表示彻底收掉
  /// (已忽略 / 剪贴板换了内容), 不亮临时图标。
  /// 只在提示行确实在展示图片时才动作 (文字行不走这里)。
  private func hideImagePasteRow(fold: Bool) {
    guard isPasteRowShowingImage else { return }
    hideClipboardChip()
    if fold {
      UserDefaults.hamster.tempImageFoldedChangeCount = currentPasteboardChangeCount
      tempImageChangeCount = currentPasteboardChangeCount
      showTempImageIcon()
    }
  }

  /// 图片提示行正在展示时用户开始打字: 把提示行折成右侧临时图片图标
  /// (与文字行的 collapsePasteRowToTempIconIfNeeded 同款)。
  /// 图片图标打字时不藏 (showTempImageIcon 直接亮出来)。
  private func collapseImagePasteRowToTempIconIfNeeded() {
    guard isPasteRowVisible, isPasteRowShowingImage else { return }
    hideImagePasteRow(fold: true)
  }

  /// 从图片提示行点文字打开图片面板: 记为已忽略 (关面板后不再提示),
  /// 折叠态随之作废, 提示行与临时图标都收掉。
  private func openImagePanelFromPasteRow() {
    guard let image = currentPasteboardImage() else {
      hideImagePasteRow(fold: false)
      hideTempImageIcon()
      return
    }
    hideImagePasteRow(fold: false)
    hideTempImageIcon()
    UserDefaults.hamster.tempImageDismissedChangeCount = currentPasteboardChangeCount
    UserDefaults.hamster.tempImageFoldedChangeCount = -1
    showImagePastePanel(image: image)
  }

  private func hideClipboardChip() {
    pasteRowView.isHidden = true
    isPasteRowVisible = false
    clipboardChipText = nil
    // 提示行收掉时图片标记与 ⌄ 一并复位 (图片行会把图标换成 photo
    // 并藏起 ⌄, 下一条文字行要恢复原样)。
    isPasteRowShowingImage = false
    pasteRowExpandButton.isHidden = false
    setToolbarToolsHiddenForPasteRow(false)
  }

  /// 粘贴行展示期间藏起全部工具按钮 (build-109 反馈: 旧实现
  /// 只藏写死的 4 个, 自定义上栏的切换布局/同步/设置等圆钮
  /// 还留在原地压住剪贴板文字)。恢复时只亮回栏上工具组里
  /// 的按钮 + 收起钮, 菜单钮仍受 displayAppIconButton 管。
  private func setToolbarToolsHiddenForPasteRow(_ hidden: Bool) {
    defer { updatePasteRowTrailingInset() }
    if hidden {
      [iconButton, dismissKeyboardButton, clipboardButton, phrasesButton,
       switchLayoutButton, syncNowButton, settingsButton]
        .forEach { $0.isHidden = true }
    } else {
      toolbarToolButtons.forEach { $0.isHidden = false }
      dismissKeyboardButton.isHidden = false
      iconButton.isHidden = !keyboardContext.displayAppIconButton
    }
  }

  /// 按当前可见的临时图标给粘贴行右侧留位: 临时复制裸图标
  /// 临时复制/图片/撤回圆形气泡各 47 (35 + 间距 12)。
  /// 图标钉在右侧工具组左侧, 粘贴行不让位就会被压住尾部文字。
  private func updatePasteRowTrailingInset() {
    var inset: CGFloat = 0
    if !tempCopyButton.isHidden { inset += 47 }
    if !tempImageButton.isHidden { inset += 47 }
    if !undoDeleteButton.isHidden { inset += 47 }
    pasteRowTrailingConstraint?.constant = isPasteRowVisible
      ? -inset : 0
  }

  /// 点粘贴提示行右侧 ⌄: 展开复制内容、分段粘贴 (仿微信)。
  /// 不是隐藏键盘 (第 3 轮理解错了); 隐藏键盘只作为工具栏工具。
  @objc private func pasteRowExpandTapped() {
    guard let text = clipboardChipText, !text.isEmpty else { return }
    showPasteSegmentsPanel(text: text)
  }

  /// 点临时复制图标 (第 17 轮第 5 项): 打开折叠的那条复制内容 (分段面板);
  /// 打开后无论粘贴与否图标都收掉 (一次性)。
  @objc private func tempCopyButtonTapped() {
    guard let text = tempCopyText, !text.isEmpty else {
      hideTempCopyIcon()
      return
    }
    hideTempCopyIcon()
    // 点开以后不管粘不粘贴都不再显示 (第 17 轮反馈修): 先把这条内容
    // 记为已忽略, 关面板不粘贴也不会让提示行把它重新推出来。
    UserDefaults.hamster.markClipboardChipDismissed(
      hash: ClipboardSyncService.sha256(text),
      changeCount: currentPasteboardChangeCount)
    showPasteSegmentsPanel(text: text)
  }

  /// 粘贴提示行正在展示时用户开始打字: 把提示行折叠起来 (第 17 轮第 5 项),
  /// 内容留在 tempCopyText 里并持久化, 提示行本身随即收掉。
  /// 只折叠一次 (已折叠时不再重复); 提示行没在展示时什么都不做。
  /// (build #51 反馈: 打字的时候不要展示临时复制图标——折叠只存内容,
  /// 图标不亮出来, 等输入清空后再由 updateCandidateBar / 外部建议
  /// sink 里的折叠恢复分支把它请回来。)
  private func collapsePasteRowToTempIconIfNeeded() {
    // 图片提示行: 打字时折成右侧临时图标 (用户 2026-11-27)。
    collapseImagePasteRowToTempIconIfNeeded()
    guard tempCopyText == nil, isPasteRowVisible, let text = clipboardChipText, !text.isEmpty else { return }
    tempCopyText = text
    // 折叠态持久化 (第 17 轮反馈修): 输入清空、键盘重建后图标都还在,
    // 提示行不再把同一条内容重新推出来。
    UserDefaults.hamster.tempCopyFoldedText = text
    UserDefaults.hamster.tempCopyFoldedChangeCount = currentPasteboardChangeCount
    hideTempCopyIconKeepingFold()
  }

  /// 显示临时复制图标 (只在工具栏展示时调用: 输入为空, build #51 反馈
  /// 规定打字时不展示; 候选栏是后加的子视图, 需提到最前才不会被盖住)。
  /// 纵向锚点与横向排布按当前状态落一次 (见 updateTempCopyVerticalAnchor
  /// 与 updateTransientButtonsLayout)。
  private func showTempCopyIcon() {
    tempCopyButton.isHidden = false
    bringSubviewToFront(tempCopyButton)
    updateTempCopyVerticalAnchor()
    updateTransientButtonsLayout()
  }

  /// 收掉临时复制图标并清掉折叠的内容 (内存 + 持久化折叠态)。
  private func hideTempCopyIcon() {
    tempCopyButton.isHidden = true
    tempCopyText = nil
    UserDefaults.hamster.tempCopyFoldedText = nil
    UserDefaults.hamster.tempCopyFoldedChangeCount = -1
    // 撤回图标若在显示, 它的横向锚点要从"贴临时复制图标"改回"贴工具组"。
    updateTransientButtonsLayout()
  }

  /// 只藏起临时复制图标 (视觉), 不清折叠的内容: tempCopyText 和持久化
  /// 折叠态都保留, 输入清空后图标原样回来 (见 updateCandidateBar /
  /// 外部建议 sink 里的折叠恢复分支, 以及 showClipboardChipFromCache
  /// 的折叠恢复路径)。
  /// (build #51 反馈: 打字的时候不要展示临时复制图标。)
  /// 与 hideTempCopyIcon() 的区别: 后者是"这条内容作废" (点开、关闭键盘、
  /// 剪贴板换新内容时用); 这里只是"正在输入, 先藏起来"。
  private func hideTempCopyIconKeepingFold() {
    tempCopyButton.isHidden = true
    // 撤回图标若在显示, 它的横向锚点要从"贴临时复制图标"改回"贴工具组"。
    updateTransientButtonsLayout()
  }

  // MARK: - 临时图片提示 (仿微信输入法)

  /// 显示临时图片图标 (剪贴板里有图片时调用)。
  /// 与临时复制图标的区别: 图片图标打字时也不藏起来——用户打字没粘贴,
  /// 图标就是那个"临时的图片粘贴框"入口, 随时能点开 (用户 2026-11-27 要求)。
  /// 纵向与临时复制图标对齐, 横向按当前状态落一次
  /// (见 updateTransientButtonsLayout)。
  private func showTempImageIcon() {
    tempImageButton.isHidden = false
    bringSubviewToFront(tempImageButton)
    updateTransientButtonsLayout()
  }

  /// 收掉临时图片图标并清掉当前提示的图片 (内存记录)。
  /// 不碰已忽略记录——已忽略记录只在点开面板 / X 关闭时才写,
  /// 剪贴板换内容 (hasImages 为假) 时这里只收图标, 不写忽略,
  /// 下次再有图片还能正常亮起来。
  private func hideTempImageIcon() {
    tempImageButton.isHidden = true
    tempImageChangeCount = nil
    updateTransientButtonsLayout()
  }

  /// 点临时图片图标: 打开"拷贝的图片"面板; 打开后图标收掉 (一次性,
  /// 与临时复制同款), 并把这张图片记为已忽略, 关面板不粘贴也不会
  /// 让图标把它重新亮出来 (直到剪贴板换新内容)。
  @objc private func tempImageButtonTapped() {
    guard let image = currentPasteboardImage() else {
      hideTempImageIcon()
      return
    }
    hideTempImageIcon()
    UserDefaults.hamster.tempImageDismissedChangeCount = currentPasteboardChangeCount
    UserDefaults.hamster.tempImageFoldedChangeCount = -1
    showImagePastePanel(image: image)
  }

  /// 读剪贴板里的图片 (点按图标/面板时才读一次, 会弹一次横幅, 与用户
  /// 点按粘贴提示行读文本同款——点按是用户主动操作, 横幅可接受)。
  /// 读不到图片时返回 nil。
  private func currentPasteboardImage() -> UIImage? {
    #if canImport(UIKit)
      return UIPasteboard.general.image
    #else
      return nil
    #endif
  }

  /// 打开"拷贝的图片"面板 (仿微信): 左上角返回箭头 (裸图标), 中间白色卡片里的
  /// 图片小图 (点小图看大图), 下面提示文字, 底部"复制到剪贴板"文字按钮。
  private func showImagePastePanel(image: UIImage) {
    dismissAllPanels()
    guard let container = superview else { return }
    let panel = KeyboardImagePastePanelView()
    panel.panelBackgroundColor = opaquePanelBackgroundColor
    panel.onCopy = { [weak self] in
      guard let self else { return }
      // 复制到剪贴板: 键盘扩展无法直接往输入框插图片, 所以把图片放进
      // 系统剪贴板 (写剪贴板不弹横幅), 用户长按输入框粘贴即可。
      #if canImport(UIKit)
        UIPasteboard.general.image = image
      #endif
      self.dismissImagePastePanel()
    }
    panel.onClose = { [weak self] in self?.dismissImagePastePanel() }
    panel.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(panel)
    panel.fillSuperview()
    panel.reload(with: image)
    imagePastePanel = panel
  }

  private func dismissImagePastePanel() {
    imagePastePanel?.removeFromSuperview()
    imagePastePanel = nil
  }

  /// 临时复制图标的纵向锚点 (两条互斥, build #50 反馈修):
  /// 候选栏在展示 (commonFunctionBar 隐藏) 时钉拼音行内 (top+12);
  /// 工具栏在展示时与工具行垂直居中 (commonFunctionBar.centerY)。
  /// build #50 只钉 top+12: 打字停后候选栏收起、工具栏回来,
  /// 图标还留在拼音行高度, 比工具行高约 13pt, 看着飘在中间偏上。
  /// 撤回图标 centerY 钉在临时复制图标上, 跟着一起切换, 不用单独处理。
  /// (build #51 反馈: 临时复制图标打字时不展示, 所以拼音行锚点现在
  /// 实际只影响撤回图标的纵向位置; 保留两条锚点, 撤回图标在任何栏
  /// 状态下都有确定的纵向位置, 不改它的行为。)
  private func updateTempCopyVerticalAnchor() {
    let typing = commonFunctionBar.isHidden
    tempCopyCenterYPhoneticConstraint?.isActive = typing
    tempCopyCenterYToolbarConstraint?.isActive = !typing
  }

  /// 两个临时图标的横向排布 (只在图标显隐变化时调, 约束切换本身便宜):
  /// 撤回图标在时, 临时复制图标在 → 撤回贴它左边 (-12);
  /// 临时复制图标不在 → 撤回直接贴右侧工具组左边 (-12)。
  /// 两条约束同时只激活一条, 且始终有一条激活: 撤回不在时也保持
  /// 右锚点激活, 否则撤回按钮横向位置无约束 (布局歧义)。
  /// 工具组还没建好时 (setupToolsStackLayoutIfNeeded 未跑) 约束是 nil,
  /// 直接返回, 建好后那头会补调一次。
  private func updateTransientButtonsLayout() {
    guard undoTrailingToTempCopyConstraint != nil,
          undoTrailingToRightStackConstraint != nil,
          imageTrailingToTempCopyConstraint != nil,
          imageTrailingToRightStackConstraint != nil else { return }
    let undoVisible = undoDeleteText != nil
    let tempCopyVisible = !tempCopyButton.isHidden
    let imageVisible = !tempImageButton.isHidden
    // 图片图标: 临时复制在时贴它左边, 不在时直接贴右侧工具组。
    imageTrailingToTempCopyConstraint?.isActive = imageVisible && tempCopyVisible
    imageTrailingToRightStackConstraint?.isActive = imageVisible && !tempCopyVisible
    // 撤回图标: 图片在时贴图片左边, 图片不在、临时复制在时贴临时复制
    // 左边, 两个都不在时直接贴右侧工具组。
    undoTrailingToImageConstraint?.isActive = undoVisible && imageVisible
    undoTrailingToTempCopyConstraint?.isActive = undoVisible && !imageVisible && tempCopyVisible
    undoTrailingToRightStackConstraint?.isActive = undoVisible && !imageVisible && !tempCopyVisible
    updatePasteRowTrailingInset()
  }

  /// 撤回快照变化 (控制器发来的通知): 有快照 → 展示撤回图标;
  /// 快照没了 → 收掉图标。
  @objc private func undoDeleteSnapshotDidChange(_ notification: Notification) {
    if let text = notification.userInfo?["text"] as? String, !text.isEmpty {
      undoDeleteText = text
      showUndoDeleteButton()
    } else {
      hideUndoDeleteButton()
    }
  }

  /// 显示临时撤回图标 (钉在右侧固定工具组左侧, 或临时复制图标左侧)。
  private func showUndoDeleteButton() {
    undoDeleteButton.isHidden = false
    bringSubviewToFront(undoDeleteButton)
    updateTransientButtonsLayout()
  }

  /// 收掉临时撤回图标并清掉本地快照 (不碰控制器的快照——控制器
  /// 那头是单一事实来源, 它发通知时这里也会收到)。
  private func hideUndoDeleteButton() {
    undoDeleteButton.isHidden = true
    undoDeleteText = nil
    updateTransientButtonsLayout()
  }

  /// 撤回快照的失效兜底 (选词/输入/粘贴后文档变了): 光标前文字
  /// 非空、且与快照不同 → 说明是删除之后的改动, 快照作废。
  /// 删除批次自己的回声不会误判: "" 回声在第一批删除前到达,
  /// 那时光标前仍等于快照全文; 删完后光标前是空的。
  /// 比对失败时不主动清控制器快照——控制器的 textDidChange 兜底
  /// 与各入口的直接失效会处理; 这里只负责收图标。
  private func hideUndoIfDocumentChanged() {
    guard let snapshot = undoDeleteText, !snapshot.isEmpty else { return }
    let before = keyboardContext.textDocumentProxy.documentContextBeforeInput ?? ""
    if !before.isEmpty && before != snapshot {
      hideUndoDeleteButton()
    }
  }

  /// 点按临时撤回图标: 把快照文本原样插回光标处 (走控制器的
  /// restoreDeletedTextBeforeCursor → insertPastedText, 不经过 RIME),
  /// 图标随快照清除而消失 (通知回路)。
  @objc private func undoDeleteButtonTapped() {
    keyboardInputController?.restoreDeletedTextBeforeCursor()
  }

  /// 经 actionHandler 拿到控制器 (与 insertPanelText 同一路)。
  private var keyboardInputController: KeyboardController? {
    (actionHandler as? StandardKeyboardActionHandler)?.keyboardController
  }

  /// 打开粘贴内容分段展开面板 (覆盖在键盘根视图上):
  /// 把给定的剪贴板内容按行、句读标点切成片段, 点某段只粘贴那段,
  /// 顶部"粘贴全部"粘贴全部内容, 上方另有链接 / 验证码提取药丸
  /// (点药丸只粘贴该部分, 第 17 轮第 6 项)。面板关闭方式: 右上角"关闭"。
  /// text 既可是粘贴提示行的内容, 也可是临时复制图标里折叠的内容。
  private func showPasteSegmentsPanel(text: String) {
    guard !text.isEmpty else { return }
    dismissAllPanels()
    guard let container = superview else { return }
    let panel = KeyboardPasteSegmentsPanelView()
    panel.panelBackgroundColor = opaquePanelBackgroundColor
    panel.onSelectSegment = { [weak self] segment in
      guard let self else { return }
      self.dismissSegmentsPanel()
      self.markPasteContentDismissed(text)
      self.insertPanelText(segment)
      UserDefaults.hamster.recordClipboardHistory(segment)
    }
    panel.onSelectAll = { [weak self] in
      guard let self else { return }
      self.dismissSegmentsPanel()
      self.markPasteContentDismissed(text)
      self.insertPanelText(text)
      UserDefaults.hamster.recordClipboardHistory(text)
    }
    panel.onSelectExtractedItem = { [weak self] part in
      guard let self else { return }
      self.dismissSegmentsPanel()
      self.markPasteContentDismissed(text)
      self.insertPanelText(part)
      UserDefaults.hamster.recordClipboardHistory(part)
    }
    panel.onClose = { [weak self] in self?.dismissSegmentsPanel() }
    panel.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(panel)
    panel.fillSuperview()
    panel.reload(with: text)
    segmentsPanel = panel
  }

  private func dismissSegmentsPanel() {
    segmentsPanel?.removeFromSuperview()
    segmentsPanel = nil
  }

  /// 把一条粘贴内容标记为已忽略 (SHA-256 持久化) 并隐藏提示行与临时图标。
  /// (分段面板的粘贴入口用: 面板里的内容既可能是提示行的, 也可能是
  /// 临时图标里折叠的, 不能只认 clipboardChipText。)
  private func markPasteContentDismissed(_ text: String) {
    guard !text.isEmpty else { return }
    UserDefaults.hamster.markClipboardChipDismissed(
      hash: ClipboardSyncService.sha256(text),
      changeCount: currentPasteboardChangeCount)
    hideClipboardChip()
    hideTempCopyIcon()
  }

  /// 把当前粘贴提示内容标记为已忽略 (SHA-256 持久化) 并隐藏提示行。
  private func markClipboardChipDismissedAndHide() {
    if let text = clipboardChipText, !text.isEmpty {
      markPasteContentDismissed(text)
    } else {
      hideClipboardChip()
      hideTempCopyIcon()
    }
  }

  /// 点粘贴提示行文字: 图片行 → 打开图片面板; 文字行 → 把剪贴板内容
  /// 输入到当前输入框, 之后不再重复提示同一内容。
  @objc private func pasteRowTextTapped() {
    if isPasteRowShowingImage {
      openImagePanelFromPasteRow()
      return
    }
    guard let text = clipboardChipText, !text.isEmpty else { return }
    UserDefaults.hamster.markClipboardChipDismissed(
      hash: ClipboardSyncService.sha256(text),
      changeCount: currentPasteboardChangeCount)
    hideClipboardChip()
    hideTempCopyIcon()
    insertPanelText(text)
    UserDefaults.hamster.recordClipboardHistory(text)
  }

  /// 点粘贴提示行右侧 X: 图片行 → 折成右侧临时图标 (这次先不看,
  /// 点临时图标还能打开, 不是彻底忽略); 文字行 → 关闭提示,
  /// 相同内容不再重复提示 (直到剪贴板换成新内容)。
  @objc private func pasteRowCloseTapped() {
    if isPasteRowShowingImage {
      hideImagePasteRow(fold: true)
      return
    }
    if let text = clipboardChipText, !text.isEmpty {
      UserDefaults.hamster.markClipboardChipDismissed(
        hash: ClipboardSyncService.sha256(text),
        changeCount: currentPasteboardChangeCount)
    }
    hideClipboardChip()
    hideTempCopyIcon()
  }

  /// 同步完成 (上传/下载结束) 后刷新粘贴提示: PC 复制的内容下载到本机后会出现。
  @objc private func syncDidFinish() {
    refreshClipboardChip()
  }

  // MARK: - 文本列表面板 (剪贴板 / 常用语)

  /// 把面板文本输入到当前输入框。优先走 KeyboardController.insertPastedText,
  /// 拿不到 controller 时直接写 documentProxy。失败静默。
  /// 注意: 不能走 controller.insertText——那是单字符按键入口, 中文键盘下会
  /// 把整段文本当一次按键喂给 RIME (processKey 只取首字节), 剪贴板文本进不了
  /// 文档, 候选栏反而出现一个奇怪的数字/符号候选 (Bug C)。
  private func insertPanelText(_ text: String) {
    guard !text.isEmpty else { return }
    if let handler = actionHandler as? StandardKeyboardActionHandler,
       let controller = handler.keyboardController {
      controller.insertPastedText(text)
      return
    }
    keyboardContext.textDocumentProxy.insertText(text)
  }

  /// 在键盘根视图上覆盖展示剪贴板 / 常用语二合一面板 (仿微信: 顶部
  /// [剪贴板 | 常用语] 分段切换, 每条一张白底圆角卡片, 右上角 ⋮ 菜单)。
  /// 两个页面各接自己的数据与回调, 互不串味: 剪贴板页读写 clipboardHistory,
  /// 常用语页读写 commonPhrases; 切段只换数据源, 不重建面板。
  private func showClipboardPhrasesPanel(initialPage: KeyboardTextListPanelView.Page) {
    dismissAllPanels()
    guard let container = superview else { return }
    let panel = KeyboardTextListPanelView(initialPage: initialPage)
    panel.panelBackgroundColor = opaquePanelBackgroundColor
    panel.onSelectClipboardText = { [weak self] text in
      self?.insertPanelText(text)
      self?.dismissTextListPanel()
    }
    panel.onSelectExtractedItem = { [weak self] part in
      // 第 17 轮第 6 项: 卡片内的链接 / 验证码药丸, 点按只粘贴该部分。
      self?.insertPanelText(part)
      self?.dismissTextListPanel()
      UserDefaults.hamster.recordClipboardHistory(part)
    }
    panel.onExpandClipboardItem = { [weak self] text in
      // 第 17 轮第 6 项: 长按剪贴板条目展开全文 (可长按拖选一段粘贴)。
      self?.showClipboardExpandedView(text: text)
    }
    panel.onSelectPhrase = { [weak self] text in
      self?.insertPanelText(text)
      self?.dismissTextListPanel()
    }
    // 273 根因: 面板回调签名是 ((Int, String) -> Void)? (下标+期望
    // 文本), 270/271/272 的删除闭包只写了单个 Int 参数, 与签名对不上
    // 才报 ambiguous——不是推断链问题。重写: 闭包只做显式类型转发,
    // 业务逻辑抽到下方具名方法, 不再靠闭包推断。
    panel.onDeleteClipboardItem = { [weak self] (index: Int, expectedText: String) -> Void in
      self?.deleteClipboardHistoryItem(index: index, expectedText: expectedText)
    }
    panel.onDeletePhrase = { [weak self] (index: Int, expectedText: String) -> Void in
      self?.deleteCommonPhrase(index: index, expectedText: expectedText)
    }
    panel.onAddClipboardToPhrases = { [weak self] (text: String) -> Void in
      self?.addClipboardTextToPhrases(text: text)
    }
    panel.rimeContext = rimeContext
    panel.onSavePhrase = { [weak self] (index: Int?, text: String) -> Void in
      self?.saveCommonPhrase(index: index, text: text)
    }
    panel.onEditingChanged = { [weak self] editing in
      self?.setTextListPanelEditingLayout(editing)
    }
    panel.onClose = { [weak self] in self?.dismissTextListPanel() }
    panel.onSyncNow = {
      ClipboardSyncService.shared.syncNow()
    }
    panel.onSyncFinished = { [weak self] in
      #if canImport(UIKit)
        // 第 17 轮第 7 项: 经统一门读剪贴板——内容没变时用缓存记历史,
        // 不重读 UIPasteboard、不弹"粘贴自xxx"横幅。
        if let text = ClipboardSyncService.cachedPasteboardText() {
          UserDefaults.hamster.recordClipboardHistory(text)
        }
      #endif
      self?.refreshClipboardPhrasesPanel()
    }
    panel.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(panel)
    let bottom = panel.bottomAnchor.constraint(equalTo: container.bottomAnchor)
    let editingHeight = panel.heightAnchor.constraint(equalToConstant: 108)
    NSLayoutConstraint.activate([
      panel.topAnchor.constraint(equalTo: container.topAnchor),
      panel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      panel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      bottom,
    ])
    textListPanelBottomConstraint = bottom
    textListPanelEditingHeightConstraint = editingHeight
    panel.reload(clipboardItems: UserDefaults.hamster.clipboardHistory, phrases: UserDefaults.hamster.commonPhrases)
    textListPanel = panel
  }

  /// 删除剪贴板历史一条: 下标与期望文本都对上才删 (面板传回的
  /// row 已经过 resolveRow 校验, 这里再对存储校验一次, 防同步
  /// 期间列表变化删错条); 对不上只刷新面板, 不删。
  private func deleteClipboardHistoryItem(index: Int, expectedText: String) {
    var history: [String] = UserDefaults.hamster.clipboardHistory
    guard index >= 0, index < history.count, history[index] == expectedText else {
      refreshClipboardPhrasesPanel()
      return
    }
    _ = history.remove(at: index)
    let updatedHistory: [String] = history
    UserDefaults.hamster.clipboardHistory = updatedHistory
    refreshClipboardPhrasesPanel()
  }

  /// 删除常用语一条: 同上, 下标+文本双校验。
  private func deleteCommonPhrase(index: Int, expectedText: String) {
    var phrases: [String] = UserDefaults.hamster.commonPhrases
    guard index >= 0, index < phrases.count, phrases[index] == expectedText else {
      refreshClipboardPhrasesPanel()
      return
    }
    _ = phrases.remove(at: index)
    let updatedPhrases: [String] = phrases
    UserDefaults.hamster.commonPhrases = updatedPhrases
    refreshClipboardPhrasesPanel()
  }

  /// 剪贴板条目加入常用语 (已存在不重复加)。
  private func addClipboardTextToPhrases(text: String) {
    guard !text.isEmpty else { return }
    var phrases: [String] = UserDefaults.hamster.commonPhrases
    guard !phrases.contains(text) else { return }
    phrases.append(text)
    let updatedPhrases: [String] = phrases
    UserDefaults.hamster.commonPhrases = updatedPhrases
    refreshClipboardPhrasesPanel()
  }

  /// 常用语内联编辑保存: 下标有效则替换, 否则新增 (已存在不重复)。
  private func saveCommonPhrase(index: Int?, text: String) {
    var phrases: [String] = UserDefaults.hamster.commonPhrases
    if let index: Int = index, index >= 0, index < phrases.count {
      phrases[index] = text
    } else if !phrases.contains(text) {
      phrases.append(text)
    }
    let updatedPhrases: [String] = phrases
    UserDefaults.hamster.commonPhrases = updatedPhrases
    refreshClipboardPhrasesPanel()
  }

  /// 面板开着时从共享 UserDefaults 重读两页数据并刷新 (删条、同步完成时调用)。
  private func refreshClipboardPhrasesPanel() {
    textListPanel?.reload(clipboardItems: UserDefaults.hamster.clipboardHistory, phrases: UserDefaults.hamster.commonPhrases)
  }

  private func dismissTextListPanel() {
    textListPanel?.endPhraseEditing(save: false)
    setTextListPanelEditingLayout(false)
    textListPanel?.removeFromSuperview()
    textListPanel = nil
    textListPanelBottomConstraint = nil
    textListPanelEditingHeightConstraint = nil
  }

  private var textListPanelBottomConstraint: NSLayoutConstraint?
  private var textListPanelEditingHeightConstraint: NSLayoutConstraint?
  /// 编辑态临时增高: 输入视图高度约束 + 工具栏高度约束
  /// 原值, 退出恢复。按键区尺寸/比例全程不变。
  private var phraseEditingHeightConstraint: NSLayoutConstraint?
  private weak var phraseEditingHeightView: UIView?
  private var toolbarHeightConstraintRef: NSLayoutConstraint?
  private var toolbarHeightBeforeEditing: CGFloat?
  /// 进编辑态前的键盘布局快照: 编辑中切到数字/符号键盘
  /// 后, 保存/取消/关闭/切段退出必须恢复原布局, 且面板
  /// 重新置顶——否则新重建的数字键盘视图盖在面板上层,
  /// 面板与按键混叠 (2026-12-24 真机 bug)。
  private var keyboardTypeBeforePhraseEditing: KeyboardType?
  /// 进编辑态前的自动大写开关/覆盖快照: 编辑器内关自动
  /// 大写 (宿主文档的句首大写会漏进编辑框, 首字母小写
  /// 后又自动变大写), 只认手动 Shift; 退出恢复。
  private var autoCapBeforePhraseEditing: (enabled: Bool, override: KeyboardAutocapitalizationType?)?

  /// 常用语编辑态布局 (2026-12-24 用户定): 键盘高度
  /// 临时拉高 60pt (面板 108 - 工具栏 48), 工具栏区
  /// 同步撑到 108 让按键区整体下移, 按键尺寸/比例与
  /// 平时完全一致——不再纵向压缩按键。退出恢复原高。
  private func setTextListPanelEditingLayout(_ editing: Bool) {
    guard let panel = textListPanel, let container = superview else {
      if !editing {
        restorePhraseEditingHeight()
        if let priorType = keyboardTypeBeforePhraseEditing {
          keyboardTypeBeforePhraseEditing = nil
          if keyboardContext.keyboardType != priorType {
            keyboardContext.setKeyboardType(priorType)
          }
        }
      }
      return
    }
    if editing {
      if keyboardTypeBeforePhraseEditing == nil {
        keyboardTypeBeforePhraseEditing = keyboardContext.keyboardType
        autoCapBeforePhraseEditing = (
          keyboardContext.isAutoCapitalizationEnabled,
          keyboardContext.autocapitalizationTypeOverride)
        keyboardContext.isAutoCapitalizationEnabled = false
        keyboardContext.autocapitalizationTypeOverride =
          KeyboardAutocapitalizationType.none
        // 漏进来的 Shift 大写态先落回小写 (capsLock 是
        // 用户手动锁定, 不动)。
        if keyboardContext.keyboardType.isAlphabetic(.uppercased) {
          keyboardContext.setKeyboardType(.alphabetic(.lowercased))
        }
      }
      textListPanelBottomConstraint?.isActive = false
      textListPanelEditingHeightConstraint?.isActive = true
      container.bringSubviewToFront(panel)
      if phraseEditingHeightConstraint == nil {
        // 工具栏高度约束 (根视图持有, 挂在本视图上):
        // 48 -> 108, 按键区 top 随工具栏 bottom 下移。
        if let heightConstraint = constraints.first(where: {
          $0.firstAttribute == .height && $0.secondItem == nil
        }) {
          toolbarHeightConstraintRef = heightConstraint
          toolbarHeightBeforeEditing = heightConstraint.constant
          heightConstraint.constant = 108
        }
        // 输入视图 (容器祖先链顶端) 临时增高 60: 系统
        // 按高度约束给键盘让位, 按键区高度不变。
        var topView: UIView = container
        while let parent = topView.superview { topView = parent }
        let extra: CGFloat = 108 - (toolbarHeightBeforeEditing ?? 48)
        let constraint = topView.heightAnchor.constraint(
          equalToConstant: topView.bounds.height + extra)
        constraint.priority = UILayoutPriority(999)
        constraint.isActive = true
        phraseEditingHeightConstraint = constraint
        phraseEditingHeightView = topView
      }
    } else {
      restorePhraseEditingHeight()
      textListPanelEditingHeightConstraint?.isActive = false
      textListPanelBottomConstraint?.isActive = true
      // 恢复进编辑前的布局 (编辑中切的数字/符号键盘不带
      // 出编辑态), 并把面板重新置顶: 布局切换重建的
      // 按键视图可能排在面板上层。
      if let priorType = keyboardTypeBeforePhraseEditing {
        keyboardTypeBeforePhraseEditing = nil
        if keyboardContext.keyboardType != priorType {
          keyboardContext.setKeyboardType(priorType)
        }
      }
      container.bringSubviewToFront(panel)
    }
    container.layoutIfNeeded()
    if !editing {
      // 布局恢复是异步重建按键视图, 下一拍再置顶一次,
      // 防重建后的按键视图又盖住面板。
      DispatchQueue.main.async { [weak container, weak panel] in
        guard let container, let panel,
              panel.superview === container else { return }
        container.bringSubviewToFront(panel)
      }
    }
  }

  private func restorePhraseEditingHeight() {
    if let autoCap = autoCapBeforePhraseEditing {
      autoCapBeforePhraseEditing = nil
      keyboardContext.isAutoCapitalizationEnabled = autoCap.enabled
      keyboardContext.autocapitalizationTypeOverride = autoCap.override
    }
    phraseEditingHeightConstraint?.isActive = false
    phraseEditingHeightConstraint = nil
    phraseEditingHeightView = nil
    if let constraint = toolbarHeightConstraintRef,
       let original = toolbarHeightBeforeEditing {
      constraint.constant = original
    }
    toolbarHeightConstraintRef = nil
    toolbarHeightBeforeEditing = nil
  }

  // MARK: - 剪贴板全文展开视图 (长按剪贴板条目, 第 17 轮第 6 项)

  /// 打开剪贴板条目全文展开视图 (盖在剪贴板面板之上; 关闭后回到面板,
  /// 面板本身不关)。全文可长按任意字符后拖动选一段, 再点"粘贴选中"只粘那段。
  private func showClipboardExpandedView(text: String) {
    guard !text.isEmpty else { return }
    dismissExpandedClipboardView()
    guard let container = superview else { return }
    let panel = KeyboardClipboardExpandedView()
    panel.panelBackgroundColor = opaquePanelBackgroundColor
    panel.onPasteSelection = { [weak self] selected in
      guard let self else { return }
      self.dismissExpandedClipboardView()
      self.dismissTextListPanel()
      self.insertPanelText(selected)
      UserDefaults.hamster.recordClipboardHistory(selected)
    }
    panel.onClose = { [weak self] in self?.dismissExpandedClipboardView() }
    panel.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(panel)
    panel.fillSuperview()
    panel.reload(with: text)
    expandedClipboardView = panel
  }

  private func dismissExpandedClipboardView() {
    expandedClipboardView?.removeFromSuperview()
    expandedClipboardView = nil
  }

  /// 剪贴板历史: 打开时先触发一次同步 (上传本机剪贴板、下载服务器最新内容),
  /// 再把当前剪贴板记入历史, 展示最近 20 条。面板顶部显示最近一次同步结果,
  /// 并有"立即同步"药丸按钮; 同步完成后列表会自动刷新。
  /// 无 Full Access 或剪贴板为空时静默, 只显示已有历史。
  /// 打开在剪贴板分段页; 顶栏切到常用语即是常用语页, 同一个面板。
  private func showClipboardHistoryPanel() {
    // 打开面板即同步一次 (跳过节流), 让 PC 复制的内容尽快出现
    ClipboardSyncService.shared.syncNow()
    #if canImport(UIKit)
      // 第 17 轮第 7 项: 经统一门读剪贴板——内容没变时用缓存记历史,
      // 不重读 UIPasteboard、不弹"粘贴自xxx"横幅。
      if let text = ClipboardSyncService.cachedPasteboardText() {
        UserDefaults.hamster.recordClipboardHistory(text)
      }
    #endif
    showClipboardPhrasesPanel(initialPage: .clipboard)
    // 同步状态行 + 立即同步按钮 (仅剪贴板页显示)
    textListPanel?.showSyncRow(statusText: UserDefaults.hamster.clipboardSyncLastStatusText)
  }

  /// 常用语: 打开在常用语分段页 (与剪贴板同一个面板)。
  /// 点一条粘贴上屏; 操作行 + 新增, ⋮ 菜单可编辑 / 删除 (面板内打字)。
  private func showCommonPhrasesPanel() {
    showClipboardPhrasesPanel(initialPage: .phrases)
  }
}
