class_name GameController
extends Control
## 主界面控制器（main.tscn 根节点）。
## 数据流：用户操作 → 这里调 Run 命令 → 拿到新 RunState → 各 View 的 render(state)。
## 规则一律在逻辑层（src/core/），这里不重写任何规则判断，只读状态、发命令、排动画。
##
## 模式：
##   PLAY   可操作（state.phase 为 PLAY 且没有弹窗时才真正响应放牌 / 重算）
##   ANIM   重算动效回放中，禁止操作；回车 = 跳到结束，按住回车 / 空格 = 4 倍速
##   BANNER 过季横幅（0.9 s），之后进季末商店（ShopPanel 放在弹窗内容槽里）
## 横幅一律经 BannerQueue 排队（不叠在一起）：过季、年初「本年审计规则」（右栏规则面板闪一下）、进入审计季。
## 审计规则的可见标记（斜纹 / 角标 / 紧迫 / 加急 / 详情提示）由 AuditMarks 决定，只在审计季出现。
##
## 设置存 settings_path（UISettings，全游戏唯一的设置存储）；界面在外壳的设置面板（src/shell/settings_panel.gd），
## 经这里的 set_scanlines / set_fast_recalc / set_lowres / set_language / apply_settings 改并存盘；变了发 settings_changed。
## 语言（M4a）：set_language → 存盘 → UIStrings.set_lang → 各 View retext + 正在显示的横幅换文字 + 重画
## → 开着的弹窗按新语言重开 → 发 language_changed（流程在 LangFlow）。
## 嵌在 3D 根场景（GameRoot）里时标题栏右端显示「起身」按钮（StandButton，单独跑时隐藏）。
## 出牌：点手牌再点格，或拖放（细节见 PlayFlow / PlayMoves）。
## 视图拆分：TopBar 顶栏、SheetView 表格、SideView 右栏、HandView 手牌、PileIcon 牌堆图标、
## StartScreen / ShopPanel / DeckBrowser 弹窗内容。
## 流程拆分（helper 持有本控制器引用，状态仍在这里；公开接口不变，只是转调）：
##   ShopFlow 季末商店三步；RunFlow 开局 / 读档 / 重开 / 重算与阶段切换 / 结算 / 季初横幅 / 试玩日志；
##   PlayFlow 出牌 / 拖放 / 悬停预览；LangFlow 切语言与弹窗重开；InputFlow 键盘与启动参数。
## 悬停说明（文字来自 UIHelp）：主界面一律写进右栏固定的 DetailPanel（不遮挡）；弹窗里用 CardTooltip，
## 固定在弹窗外侧（tooltip.avoid = 弹窗窗体）。
## 流程：启动 → 开局界面（auto_start_screen = false 时不弹，由外壳调 start_run_direct）→ 开局；「重开」= 确认后
## 同难度新种子；结算页「再来一局」回开局界面，「同种子重玩」直接同种子开。冒烟测试用 new_run / start_run_direct 跳过界面。
## 难度（档案位改造后）：外壳按档案位设 difficulty；暂停菜单改难度经 set_pending_difficulty（下一季生效）。
## 启动参数：-- --seed=123 预设一次种子；-- --difficulty=strict 预选难度（tools/play.cmd 透传；见 InputFlow）。

signal settings_changed
## 开了新局（新游戏 / 再来一局 / 同种子重玩 / 重开）；外壳记元进度并写存档。
signal run_started(state: RunState)
## 一条 Run 命令成功、状态已定（放牌 / 拿回 / 移动 / 重算 / 商店三步 / 离店）；外壳据此自动存档。
## 重算在开始播动画时就发（参数是重算后的新状态，此时 self.state 还是旧的，动画放完才换）。
signal state_committed(state: RunState)
## 界面语言切换完成（UIStrings.lang 已是新值、2D 界面已重画）；外壳与 3D 层据此重设各自的文字。
## _ready 读完设置后也发一次（那时还没人连也无妨，GameRoot._ready 之后可直接读 UIStrings.lang）。
signal language_changed(lang: String)
## 音效事件（音频层连接并播放；这里只管在动作发生处发）：ui_click / ui_back / card_place / card_cover /
## card_take / recalc_tick / recalc_done / season_pass / audit_bell / susp_warn / shop_pick / bust / win。
signal sfx(id: String)
## 用了一件道具（DrawerPanel 在状态提交之后发；StoryRunner 据此 tick 带 item_used 事件）。An item was used.
signal item_used(id: String)

enum Mode { PLAY, ANIM, BANNER }

const DEFAULT_DIFFICULTY := "standard"
const SEED_MAX := 1000000
## 商店 / 结算弹窗刚出现的这段时间里不认回车 / Esc：玩家常连按回车跳重算动画，
## 别让多出来的那一下直接跳过商店或重开一局。
const MODAL_KEY_GUARD_MS := 500
const MODAL_GUARDED_TAGS := ["shop", "end", "start", "restart"]

## 试玩日志路径；冒烟测试改成别的文件，避免污染真实试玩数据。空串 = 不记。
@export var playtest_log_path: String = PlaytestLog.DEFAULT_PATH
## 设置文件路径；冒烟测试改成别的文件，不碰真实设置。空串 = 不读不写（全用默认值）。
@export var settings_path: String = UISettings.DEFAULT_PATH
## 主题文件；不存在或加载失败时用 UIPalette.fallback_theme()（冒烟测试用不存在的路径验证回退）。
@export var theme_path: String = "res://theme/win95.tres"
@export var banner_seconds: float = 0.9
@export var year_banner_seconds: float = 1.2
@export var audit_banner_seconds: float = 1.5
@export var toast_seconds: float = 1.5
## 启动时自动弹开局界面（单独跑 main.tscn / 冒烟测试用）；嵌在 GameRoot 里时 tscn 设为 false，开局由外壳（Shell）负责。
@export var auto_start_screen := true

var data: GameData = null
var state: RunState = null
var selected: int = -1
var mode: int = Mode.PLAY
var hovered: int = -1
var cells: Array = []   ## Array[CellView]，下标 = 格号
var settings: UISettings = null
var help: UIHelp = null
## 当前 / 下一局的难度：外壳按档案位设（暂停菜单改了就跟着改）；--difficulty 参数预选；「再来一局」保留。
var difficulty: String = DEFAULT_DIFFICULTY

## 牌库弹窗当前只显示哪一组（切语言重开弹窗时沿用）
var deck_only := ""
## M6 解锁池来源：外壳设成它的 Profile；null = 全开（单独跑 main.tscn / 冒烟测试）。开局池见 RunFlow.pools_for。
## M6 unlock source (the shell's Profile); null = everything unlocked.
var profile: Profile = null
## 当前这局是哪天的每日挑战（"" = 普通局）。开局时由 RunFlow 设；外壳「继续」读档后按存档 world.daily 设回。
## Daily date of the current run ("" = normal run).
var run_daily := ""
## 本局局终新达成的成就（外壳 RunPersistence 局终时写；结算页列出）。开新局 / 读档时清空。
## Achievements newly earned at this run's end (written by RunPersistence, listed on the end screen).
var new_achievements := PackedStringArray()
## 剧情层（StoryRunner）给本局结算页的结局文案 {title: {zh, en}, body: {zh, en}}；空 = 默认胜负文案。开新局 / 读档时清空。
## 剧情层的结算页额外按钮 end_actions_fn() -> [[文字, Callable]…]（「递辞呈」）；切语言时按 tag 重开的剧情弹窗 modal_reopen。
## Story hooks: end-screen ending text, extra end-screen buttons, and story modals to reopen on a language switch.
var end_story: Dictionary = {}
var end_actions_fn := Callable()
var end_title_fn := Callable()   ## 结算页「回标题」（外壳设 Shell.back_to_title；无效 = 单独跑 2D，按钮是旧的「再来一局」）
var modal_reopen := {}
## 道具层钩子（RoomSync 接上 3D 房间时设；单独跑 2D 时无效 = 没有证据，碎纸机不可用）：
##   evidence_fn() -> Array（档案位证据并集）；destroy_evidence_fn(n: int)（碎纸机销毁第 n 号证据）。
## Item hooks set by RoomSync: evidence_fn() -> Array, destroy_evidence_fn(n). Invalid in 2D-only runs.
var evidence_fn := Callable()
var destroy_evidence_fn := Callable()

var _toast_text: String = ""
var _toast_id: int = 0
var _banners: BannerQueue = null
var _shop: ShopFlow = null
var _deck_browser: DeckBrowser = null
var _tooltip: CardTooltip = null
var _start: StartScreen = null
var _stand: StandButton = null
var _run: RunFlow = null
var _lang: LangFlow = null
var _input: InputFlow = null
var _play: PlayFlow = null
var _drawer: DrawerPanel = null

@onready var _title_bar: Label = %TitleBar
@onready var _top: TopBar = %TopBar
@onready var _sheet_view: SheetView = %SheetArea
@onready var _side: SideView = %Side
@onready var _detail: DetailPanel = %DetailPanel
@onready var _draw_pile: PileIcon = %DrawPile
@onready var _discard_pile: PileIcon = %DiscardPile
@onready var _preview: Label = %PreviewLabel
@onready var _hint: Label = %HintLabel
@onready var _hand: HandView = %Hand
@onready var _recalc_btn: Button = %RecalcButton
@onready var _rules_btn: Button = %RulesButton
@onready var _restart_btn: Button = %RestartButton
@onready var _banner: PanelContainer = %Banner
@onready var _banner_label: Label = %BannerLabel
@onready var _animator: RecalcAnimator = %Animator
@onready var _modal: ModalOverlay = %Modal
@onready var _crt: ColorRect = %CRT


func _ready() -> void:
	_apply_theme()
	help = UIHelp.shared()
	_tooltip = CardTooltip.new()
	_tooltip.help = help
	_tooltip.avoid = _modal.window()
	add_child(_tooltip)
	_detail.help = help
	_style_static()
	_build_sheet()
	_hand.setup(_detail, hand_drag_data, can_drop_on_hand, drop_on_hand)
	_wire_controls()
	_stand = StandButton.attach(_title_bar)
	_banners = BannerQueue.new()
	_banners.name = "Banners"
	add_child(_banners)
	_banners.setup(_banner, _banner_label)
	_animator.cells = cells
	_animator.slam_target = _top.tick_label()
	_animator.tick_changed.connect(_on_tick)
	_animator.finished.connect(func(old: RunState, n: RunState) -> void: _run.on_anim_finished(old, n))
	_animator.cell_lit.connect(func(_i: int) -> void: sfx.emit("recalc_tick"))
	_build_modal_contents()
	_build_flows()
	_drawer = DrawerPanel.new()
	_side.mount_drawer(_drawer)
	_drawer.setup(self)
	GuideFlow.attach(self, _hint)   # M7 首局引导（节点名 Guide，提示行上方的提示条）/ first-run guide strip
	settings = UISettings.new(settings_path)
	settings.load_file()
	_apply_settings()
	_lang.apply()
	data = GameData.new()
	if not data.load_dir():
		push_error("GameController：" + data.last_error)
		_modal.open("error", UIStrings.t("load_error_title"), data.last_error, [])
		return
	_tooltip.db = data.cards
	_detail.db = data.cards
	help.check_cards(data.cards)
	_start.setup(data)
	var arg_seed := _input.read_cmdline()
	if auto_start_screen:
		show_start(str(arg_seed) if arg_seed >= 0 else "")


## 手牌 / 右栏 / 牌堆图标 / 弹窗 / 底部按钮接到命令与音效。
func _wire_controls() -> void:
	_hand.card_pressed.connect(select_hand)
	_side.set_detail(_detail)
	_top.set_detail(_detail)
	_side.deck_clicked.connect(show_deck)
	_side.deck_clicked.connect(sfx.emit.bind("ui_click"))
	for p in [[_draw_pile, "deck"], [_discard_pile, "discard"]]:
		(p[0] as PileIcon).pressed.connect(sfx.emit.bind("ui_click"))
		(p[0] as PileIcon).pressed.connect(show_deck.bind(p[1]))
		_detail.attach(p[0], func() -> Dictionary: return ScreenText.pile_tip(state, p[1]))
	_modal.opened.connect(func(_t: String) -> void: _tooltip.hide_tip())
	_modal.button_pressed.connect(func(cancel: bool) -> void: sfx.emit("ui_back" if cancel else "ui_click"))
	for b in [_recalc_btn, _rules_btn, _restart_btn]:
		(b as Button).pressed.connect(sfx.emit.bind("ui_click"))
	_recalc_btn.pressed.connect(request_recalc)
	_rules_btn.pressed.connect(show_rules)
	_restart_btn.pressed.connect(restart_run)


# ======================== 命令（按钮 / 键盘 / 冒烟测试都走这里） ========================

## 用指定种子、当前难度（difficulty）开新局；关掉任何弹窗（含开局界面）。
func new_run(seed: int) -> void:
	_run.new_run(seed)


## 读档（外壳的「继续」）：把存档里的状态灌回来，界面走与开局同一条初始化路径，再按阶段打开商店 / 结算弹窗。
## 不发 state_committed、不记日志、不播季初横幅。s.data 必须是本控制器的 data。
func load_state(s: RunState) -> void:
	_run.load_state(s)


## 指定种子与难度直接开局（开局界面的「开始」、同种子重玩、冒烟测试都走这里）。
## 从「重开」进来、且上一局还没结束时，先记一条 restart。daily 非空 = 那天的每日挑战（全开池，M6）。
func start_run_direct(seed: int, diff: String = "", daily: String = "") -> void:
	_run.start_run_direct(seed, diff, daily)


## 开局界面：显示上次成绩；seed_text = 开发用预设种子（空 = 随机）。有一局还没结束时多一个「取消」回到原局。
func show_start(seed_text: String = "") -> void:
	_run.show_start(seed_text)


## 开局界面的「开始」：当前难度 + 预设种子（没有就随机）。
func start_from_screen() -> void:
	_run.start_from_screen()


## 「重开」：确认「放弃这一局重来？」后同难度、新随机种子开局（每日局不能重开）。
func restart_run() -> void:
	_run.restart_run()


## 暂停菜单的设置改难度：之后的新局用它；正在打的一局记成 pending、下一季生效（见 RunFlow）。返回 id 是否合法。
## Difficulty change from the pause menu (next season for a live run; see RunFlow). Returns whether id is valid.
func set_pending_difficulty(id: String) -> bool:
	return _run.set_pending_difficulty(id)


## 结算页「同种子重玩」：同难度同种子重开（开局手牌、商店供应都一样，便于复现）。
func replay_same_seed() -> void:
	_run.replay_same_seed()


# ---------------- 出牌 / 拖拽 / 悬停（流程在 PlayFlow，这里只转调） ----------------

## 点手牌：选中 / 再点取消。
func select_hand(k: int) -> void:
	_play.select_hand(k)


## 点格：选着牌 → 放入；没选牌且是本回合放的牌 → 拿回；否则只显示预览。
func click_cell(i: int) -> void:
	_play.click_cell(i)


## 在格上按下鼠标：按在上回合留下的牌上 → 提示它不能移动。
func press_cell(i: int) -> void:
	_play.press_cell(i)


## 拿回本回合放在 i 的牌（点一下、或拖回手牌区）。
func take_back_cell(i: int) -> bool:
	return _play.take_back_cell(i)


func hand_drag_data(k: int) -> Variant:
	return _play.hand_drag_data(k)


func cell_drag_data(i: int) -> Variant:
	return _play.cell_drag_data(i)


func can_drop_on_cell(d: Variant, i: int) -> bool:
	return _play.can_drop_on_cell(d, i)


## 放到格：手牌 → 放入（可覆盖 / 换下）；本回合的格 → 移过去。返回是否改变了状态。
func drop_on_cell(d: Variant, i: int) -> bool:
	return _play.drop_on_cell(d, i)


func can_drop_on_hand(d: Variant) -> bool:
	return _play.can_drop_on_hand(d)


func drop_on_hand(d: Variant) -> bool:
	return _play.drop_on_hand(d)


## 把本回合放在 from 的牌移到 to（take_back 再 place，两步都成功才生效）。
func move_cell(from: int, to: int) -> bool:
	return _play.move_cell(from, to)


func hover_cell(i: int) -> void:
	_play.hover_cell(i)


func unhover_cell(i: int) -> void:
	_play.unhover_cell(i)


## 回车 / 按钮：按回车后嫌疑 ≥ 阈值时先弹确认（发 susp_warn），否则直接重算。
## silent = 切语言重开确认框时用：不再发 susp_warn。
func request_recalc(silent: bool = false) -> void:
	if not can_act():
		return
	var thr := Run.threshold(state)
	var nxt := Run.suspicion_preview(state)
	if nxt >= thr:
		if not silent:
			sfx.emit("susp_warn")
		_modal.open("confirm", UIStrings.t("confirm_title"), UIStrings.t("confirm_body", [nxt, thr]),
			[[UIStrings.t("btn_confirm_recalc"), _run.do_recalc], [UIStrings.t("btn_cancel"), Callable()]], 0, 1)
		return
	_run.do_recalc()


func show_rules() -> void:
	if _modal.is_open() or mode != Mode.PLAY:
		return
	_modal.open("rules", UIStrings.t("rules_title"), ScreenText.rules(help), [[UIStrings.t("btn_close"), Callable()]], 0, 0)


## 牌库弹窗：点右栏「牌库」面板 = 四组全显示；点手牌区的牌堆图标 only = "deck" / "discard"，只显示那一组。
func show_deck(only: String = "") -> void:
	if state == null or _modal.is_open() or mode == Mode.ANIM:
		return
	_tooltip.hide_tip()
	deck_only = only
	var title := UIStrings.t("deck_modal_title" if only == "" else "deck_modal_title_" + only)
	_modal.open("deck", title, "", [[UIStrings.t("btn_close"), Callable()]], 0, 0, _deck_browser, DeckBrowser.WIDTH)
	_deck_browser.render(state, only)


# ---------------- 设置（外壳设置面板走这里，切换即保存） ----------------

func set_scanlines(on: bool) -> void:
	settings.scanlines = on
	apply_settings()


func set_fast_recalc(on: bool) -> void:
	settings.fast_recalc = on
	apply_settings()


func set_lowres(on: bool) -> void:
	settings.lowres = on
	apply_settings()


## 切界面语言（"zh" / "en"，其它值忽略）：存盘 → 应用（见 LangFlow.apply）→ 发 settings_changed。
func set_language(l: String) -> void:
	_lang.set_language(l)


## 直接改了 settings 的字段（全屏、音量、灵敏度……）之后调：存盘 + 应用 + 发 settings_changed。
func apply_settings() -> void:
	settings.save_file()
	_apply_settings()


func scanlines_on() -> bool:
	return _crt.visible


# ---------------- 商店（三步都可跳过；流程在 ShopFlow，这里只转调） ----------------

func shop_pick_card(index: int) -> void:
	_shop.pick_card(index)


func shop_pick_macro(id: String) -> void:
	_shop.pick_macro(id)


func shop_delete_card(uid: int) -> void:
	_shop.delete_card(uid)


## 「进入下一季」：领的牌进弃牌堆、宏加入，开下一季。
func shop_next() -> void:
	_run.shop_next()


## 打开商店面板（过季横幅结束后自动调用）。
func show_shop() -> void:
	_shop.open()


## 结算页：胜负、原因、统计与按钮（回标题 / 继续生涯 / 同种子重玩，见 RunFlow.end_buttons）。
func show_end() -> void:
	_run.show_end()


## 玩家主动结束本局（剧情生涯动作；reason 见 Run.EXTERNAL_ENDS）。End the run by the player's choice.
func end_run_by(reason: String) -> bool:
	return _run.end_run_by(reason)


# ---------------- 冒烟测试 / 调试用的只读接口 ----------------

func cell_view(i: int) -> CellView:
	return cells[i]


func card_view(k: int) -> CardView:
	return _hand.view(k)


func is_animating() -> bool:
	return mode == Mode.ANIM


func skip_animation() -> void:
	if mode == Mode.ANIM:
		_animator.skip()


func modal_tag() -> String:
	return _modal.tag()


func modal_accept() -> void:
	_modal.accept()


func modal_cancel() -> void:
	_modal.cancel()


func modal_body() -> String:
	return _modal.body_text()


func modal_title() -> String:
	return _modal.title_text()


## 当前弹窗第 k 个按钮（冒烟测试点真按钮用）。
func modal_button(k: int) -> Button:
	return _modal.button(k) if _modal.is_open() else null


func shop_panel() -> ShopPanel:
	return _shop.panel


func deck_browser() -> DeckBrowser:
	return _deck_browser


func side_view() -> SideView:
	return _side


func drawer_panel() -> DrawerPanel:
	return _drawer


func tooltip() -> CardTooltip:
	return _tooltip


func modal() -> ModalOverlay:
	return _modal


func banners() -> BannerQueue:
	return _banners


func title_text() -> String:
	return _title_bar.text


func hint_text() -> String:
	return _hint.text


## 表头：col >= 0 取列头，否则取第 row 行的行头。
func header_text(col: int, row: int = -1) -> String:
	return _sheet_view.header_text(col, row)


func stand_button() -> StandButton:
	return _stand


func animator_fast() -> bool:
	return _animator.fast


func preview_text() -> String:
	return _preview.text


func hand_view_count() -> int:
	return _hand.view_count()


func arrow_count() -> int:
	return _sheet_view.arrow_count()


# ======================== 键盘（InputFlow） ========================

func _unhandled_input(e: InputEvent) -> void:
	_input.handle(e)


func _on_tick(tick: float, season_profit: float) -> void:
	_top.render(state, tick, season_profit, _animator.target())


# ======================== 渲染 ========================

func render() -> void:
	if state == null:
		return
	_top.render(state, state.last_tick, state.season_profit)
	_sheet_view.render(state, selected >= 0 and can_act())
	_side.render(state)
	_drawer.render(state)
	_draw_pile.set_count(state.deck.size())
	_discard_pile.set_count(state.discard.size())
	_render_hand()
	_render_hint()
	var free_ui := mode == Mode.PLAY
	_recalc_btn.disabled = not can_act()
	_rules_btn.disabled = not free_ui
	_restart_btn.disabled = not free_ui or run_daily != ""
	_play.show_preview(hovered if can_act() else -1)
	_detail.refresh()


func _render_hand() -> void:
	var playing := state.phase == RunState.Phase.PLAY
	_hand.render(state, state.hand.size() if playing else 0, selected, can_act(), playing)


func _render_hint() -> void:
	_hint.text = _toast_text if _toast_text != "" else ScreenText.hint(state, mode == Mode.ANIM, selected)


# ======================== 搭建 ========================

## 有 theme_path（默认 res://theme/win95.tres）就用；没有或加载失败就用代码里的最小回退主题。
func _apply_theme() -> void:
	theme = UIPalette.load_theme(theme_path)


## 商店面板、牌库浏览、开局界面都只建一次，交给弹窗托管（见 ModalOverlay.open 的 content）。
func _build_modal_contents() -> void:
	_shop = ShopFlow.new(self, _tooltip)
	_deck_browser = DeckBrowser.new()
	_deck_browser.set_tooltip(_tooltip)
	_start = StartScreen.new()
	_modal.host(_start)
	_modal.host(_shop.panel)
	_modal.host(_deck_browser)


## 流程 helper（持有本控制器引用；要用到的节点从这里交给它们）。
func _build_flows() -> void:
	_run = RunFlow.new(self, _animator, _start)
	_lang = LangFlow.new(self, _run, _retext_views)
	_input = InputFlow.new(self)
	_play = PlayFlow.new(self, _preview, _sheet_view)


func _apply_settings() -> void:
	_crt.visible = settings.scanlines
	_animator.fast = settings.fast_recalc
	settings_changed.emit()


## 切语言时（LangFlow.apply 回调）：只建一次文字的控件按新语言重设；旧语言的 toast 不留。
func _retext_views() -> void:
	_style_static()
	for v in [_top, _side, _shop.panel, _deck_browser, _start, _detail]:
		v.retext()
	_sheet_view.retext(help)
	UIStrings.retext_tree(_stand)
	_tooltip.hide_tip()
	_toast_text = ""


func _style_static() -> void:
	var sheet := help.sheet_title if help.sheet_title != "" else UIStrings.t("title_sheet_fallback")
	_title_bar.text = UIStrings.t("title", [sheet])
	_title_bar.add_theme_stylebox_override("normal",
		UIPalette.themed_box(self, "TitleBar", UIPalette.box(UIPalette.NAVY, UIPalette.NAVY, 0, 3)))
	_title_bar.add_theme_color_override("font_color", UIPalette.WHITE)
	_recalc_btn.text = UIStrings.t("btn_recalc")
	_rules_btn.text = UIStrings.t("btn_rules")
	_restart_btn.text = UIStrings.t("btn_restart")
	_preview.text = UIStrings.t("preview_default")


## 表格（SheetView）：格子的点击 / 按下 / 悬停接到这里的命令；拖放规则见 PlayMoves。
func _build_sheet() -> void:
	_sheet_view.build(help, _detail, _cell_tip, cell_drag_data, can_drop_on_cell, drop_on_cell)
	_sheet_view.cell_pressed.connect(click_cell)
	_sheet_view.cell_down.connect(press_cell)
	_sheet_view.cell_hovered.connect(hover_cell)
	_sheet_view.cell_unhovered.connect(unhover_cell)
	cells = _sheet_view.cells


## 格子详情（ScreenText.cell_tip）：有牌出卡面；审计季带提示行。详情面板不遮挡，重算动画中也照常显示。
func _cell_tip(cv: CellView) -> Dictionary:
	return ScreenText.cell_tip(state, cv.cell, cv.card())


# ======================== 内部 ========================

## 现在能出牌 / 重算：有状态、PLAY 模式、出牌阶段、没有弹窗。
func can_act() -> bool:
	return state != null and mode == Mode.PLAY and state.phase == RunState.Phase.PLAY \
		and not _modal.is_open()


## 手牌区提示行里短暂显示一句话（toast_seconds 后恢复；ShopFlow 也用）。
func toast(msg: String) -> void:
	_toast_text = UIStrings.run_error(msg)   # 逻辑层的中文错误按当前语言换掉
	_toast_id += 1
	_render_hint()
	if toast_seconds > 0.0 and is_inside_tree():
		get_tree().create_timer(toast_seconds, false).timeout.connect(_clear_toast.bind(_toast_id))


func _clear_toast(id: int) -> void:
	if id != _toast_id:
		return
	_toast_text = ""
	_render_hint()
