class_name Shell
extends Node
## 游戏外壳（M1 + M2）：标题界面 / 暂停菜单 / 设置面板 / 二次确认框、「整棵树暂停」，以及自动存档（M2）。
## 挂在 GameRoot 下（game_root.tscn 的 Shell 节点，process_mode = ALWAYS）；GameRoot._ready 末尾调 setup()。
##
## 状态 AppState：
##   TITLE    标题界面（GameRoot 在 TITLE 机位，鼠标可见）。生涯模型（设计文档 11.0，流程在 ShellSlots）：新游戏 → 建档页
##            （空位 + 难度）→ 建档开局；继续 → 选档页 → 进档（有局读档继续，没有就新开一局）。镜头随后走到椅子。
##   PLAYING  在玩（房间 / 坐下 / 过渡）。Esc → pause()；切走窗口（失去焦点）→ pause()。
##   PAUSED   get_tree().paused = true：老板、计时器、2D 动画、镜头补间都停；鼠标可见；暂停菜单开着。
## 存档（RunPersistence）：每条 Run 命令成功后写当前上下文（档案位 / 每日那一局）的存档，局终删除并记 Profile；进档时读一次，
## 读不出来就问删不删。每步都已存，窗口 X / Alt+F4 直接退出。
## 暂停只在稳态（ROOM / SEATED）生效：过渡中请求暂停只记 _pause_pending，GameRoot 进稳态（settled）时立刻暂停。
## 本节点及其 CanvasLayer（layer = LAYER，高于 GameLayer 与玻璃边）一律 PROCESS_MODE_ALWAYS，其余节点默认可暂停。
## Esc 链：SEATED 由 GameRoot._gate_input 先判断（弹窗 / 选中交给 2D，否则 pause）；其它情形本节点先关最上层
## （确认框 → 设置面板 → 档案面板 → 标题的建档页 / 选档页），否则 PAUSED → resume、PLAYING 且不在 SEATED → pause。
## F11 / Alt+Enter 任何时候切全屏并写回设置（本节点 _input，最先拿到）。每日挑战流程在 ShellMeta；档案面板盖在标题上。
## 按钮音：外壳按钮由 ShellWindow.button 统一发（_ui 的 SFX_META → play_ui_sfx → game.sfx）；Esc 关一层 / 继续发 ui_back。
## 设置的唯一存储是 GameController.settings（全局 user://settings.cfg），改后经 GameController 存盘与应用；
## 例外：设置面板里的「难度」（只在档案位的对局中显示）属于档案位，经 ShellSlots.change_difficulty 改，下一季生效。

signal state_changed(state: int)

enum AppState { TITLE, PLAYING, PAUSED }

const LAYER := 10
const THEME_PATH := "res://theme/win95.tres"

## 档案位根目录（SlotStore）/ 每日挑战那一局的目录 / 每日记录文件；冒烟测试改到 user://*_smoke* 下。"" = 不读不写。
@export var slots_root: String = SlotStore.DEFAULT_ROOT
@export var daily_root: String = SlotStore.DAILY_ROOT
@export var daily_path: String = DailyRecords.DEFAULT_PATH
## 旧版单档案的位置（只作迁移来源，见 SlotStore.migrate_legacy）。两个都设成 "" = 整个外壳不读不写盘
## （老冒烟测试的约定：smoke_office 等直接开局、不碰真实存档），这时上面三个路径也一并关掉。
## Legacy single-profile paths (migration sources only). Both "" = the shell touches no files at all.
@export var save_path: String = SlotStore.LEGACY_SAVE
@export var profile_path: String = SlotStore.LEGACY_PROFILE
## 切到别的窗口时自动暂停（默认开）。宣传片录制脚本从命令行启动、窗口拿不到焦点，会把它关掉。
var pause_on_focus_loss := true

var state := AppState.TITLE
var root: GameRoot
var game: GameController
var persistence: RunPersistence
var meta: ShellMeta
var slots: ShellSlots

var _pause_pending := false
var _layer: CanvasLayer
var _ui: Control
var _title: TitleScreen
var _pause_menu: PauseMenu
var _settings: SettingsPanel
var _confirm: ConfirmBox
var _archive: ArchivePanel
var _under_settings: Control = null   ## 设置面板打开时暂时藏起来的那层（标题 / 暂停菜单），关面板时放回


## GameRoot 就绪后调用：建界面、应用显示 / 声音设置、迁移旧存档、进标题。
func setup(gr: GameRoot) -> void:
	root = gr
	game = gr.game
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().set_auto_accept_quit(false)   # 关窗走 _notification（每步已存，直接 quit）
	if save_path == "" and profile_path == "":
		slots_root = ""
		daily_root = ""
		daily_path = ""
	persistence = RunPersistence.new(daily_path)
	persistence.attach(game)
	persistence.world_fn = gr.office.world_state
	meta = ShellMeta.new(self)
	slots = ShellSlots.new(self)
	slots.unbind()
	game.run_started.connect(slots.on_run_started)
	game.end_title_fn = back_to_title   # 结算页「回标题」/ end screen's To title
	_build_ui()
	game.settings_changed.connect(_on_settings_changed)
	game.language_changed.connect(_on_language_changed)
	root.settled.connect(_on_settled)
	SystemSettings.apply(game.settings)
	slots.startup()
	_open_title()


# ======================== 公开命令（界面按钮与测试共用） ========================

## 用指定种子与难度在当前上下文开新局（seed < 0 = 随机）。daily = 每日挑战日期（先切到每日上下文）。
## 从标题来时镜头走到椅子；暂停中调用则先继续。
func start_new_run(seed: int, difficulty: String, daily: String = "") -> void:
	if game.data == null:
		return
	if daily != "" and slots.active != ShellSlots.DAILY:
		slots.bind_daily()
	elif daily == "" and slots.active == ShellSlots.DAILY:
		slots.unbind()   # 普通局不进每日那一局的目录 / a normal run never goes into the daily folder
	game.start_run_direct(seed if seed >= 0 else randi() % GameController.SEED_MAX, difficulty, daily)
	_enter_play(true)


## 回到当前上下文的那一局：内存里有就回它，否则取进档时读到的存档（ShellSlots.enter 已读好）。
## Resume the active context's run: the in-memory one, else the save read on slot entry.
func continue_run() -> void:
	if state != AppState.TITLE:
		return
	if not has_live_run():
		if not persistence.has_pending():
			return
		game.load_state(persistence.take_pending())
		game.run_daily = String(persistence.world["daily"])
		root.restore_world(persistence.world)   # 房间：线索 / 保险柜 / 墙上报表 → 季 → 密码 / 传真规则名
		slots.run_owner = slots.active
	_enter_play(false)


func pause() -> void:
	if state != AppState.PLAYING:
		return
	if not root.is_settled():
		_pause_pending = true
		return
	_pause_pending = false
	_set_state(AppState.PAUSED)
	get_tree().paused = true
	root.set_mouse_captured(false)
	game.tooltip().hide_tip()
	_pause_menu.open()


func resume() -> void:
	if state != AppState.PAUSED:
		return
	_close_overlays()
	_pause_menu.visible = false
	get_tree().paused = false
	_set_state(AppState.PLAYING)
	if root.mode == GameRoot.Mode.ROOM:
		root.set_mouse_captured(true)


## 回标题：对局留在内存里（选档页进同一个档案可回来）。不做确认，确认由暂停菜单的按钮流程做。
func back_to_title() -> void:
	if state == AppState.TITLE:
		return
	_close_overlays()
	_pause_menu.visible = false
	_pause_pending = false
	get_tree().paused = false
	_set_state(AppState.TITLE)
	root.enter_title_view(GameRoot.TITLE_TIME)
	_open_title()


func quit_game() -> void:
	get_tree().quit()


## 内存里有一局还没结束、且属于当前上下文（换了档案位 / 删了正在玩的档案位后旧局不算）。
func has_live_run() -> bool:
	return game.state != null and game.state.phase != RunState.Phase.END and slots.run_owner == slots.active


## 标题「继续」可用：有被占用的档案位，或内存里有一局（不落盘的上下文）。
func can_continue() -> bool:
	return slots.any_used() or has_live_run()


## 外壳的按钮音 / Esc 音：经 2D 控制器的 sfx 信号发（音频层只连那一个信号）。
func play_ui_sfx(id: String) -> void:
	if is_instance_valid(game):
		game.sfx.emit(id)


func pause_pending() -> bool:
	return _pause_pending


## F11 / Alt+Enter：切全屏并写回设置。
func toggle_fullscreen() -> void:
	game.settings.fullscreen = not game.settings.fullscreen
	game.apply_settings()


## 标题回到菜单页并刷新（删档后等）。Back to the title menu, refreshed.
func reopen_title() -> void:
	if state == AppState.TITLE:
		_open_title()


# ======================== 状态切换 ========================

func _enter_play(new_run: bool) -> void:
	_close_overlays()
	_pause_menu.visible = false
	_title.visible = false
	_pause_pending = false
	get_tree().paused = false
	var from_title := state == AppState.TITLE
	_set_state(AppState.PLAYING)
	if from_title:
		root.leave_title_view(new_run)
	elif root.mode == GameRoot.Mode.ROOM:
		root.set_mouse_captured(true)


func _open_title() -> void:
	_title.open(can_continue(), game.data != null)
	meta.refresh_title()


func _set_state(s: AppState) -> void:
	if state == s:
		return
	state = s
	state_changed.emit(s)


func _on_settled() -> void:
	if _pause_pending and state == AppState.PLAYING:
		pause()


func _close_overlays() -> void:
	_confirm.close()
	_settings.close()
	_archive.close()


# ======================== 界面事件 ========================

## 退出 / 回标题：有一局在打先确认（文案说已自动保存）。Quit / to title: confirm while a run is live.
func _confirm_if_live(key: String, yes_key: String, action: Callable) -> void:
	if has_live_run():
		_confirm.ask(UIStrings.t(key), UIStrings.t(yes_key), action)
	else:
		action.call()


## 设置面板盖在标题 / 暂停菜单上；下面那层先藏起来（免得两个窗口叠着露边），关面板时放回。
## 对局中（档案位的局）多一节「难度」。In a slot run the panel also shows the career difficulty.
func _open_settings() -> void:
	_under_settings = _title if _title.visible else _pause_menu
	_under_settings.visible = false
	_settings.open(game.settings)
	slots.sync_settings(_settings)


func _on_settings_change(key: String, value: Variant) -> void:
	if key == "difficulty":
		slots.change_difficulty(String(value))
		slots.sync_settings(_settings)
	else:
		SettingsPanel.apply_to(game, key, value)


## 标题「档案」：面板盖在标题上（标题先藏起来，关面板时放回）。
func open_archive() -> void:
	_under_settings = _title
	_title.visible = false
	_archive.open(game.data, slots.archive_profile())


func _on_settings_closed() -> void:
	if _under_settings != null:
		_under_settings.visible = true
		_under_settings = null
	_refocus()


func _on_settings_changed() -> void:
	SystemSettings.apply(game.settings)
	if _settings.is_open():
		_settings.sync(game.settings)


## 切语言后（GameController 已存盘、2D 已重画）：外壳各界面按新语言重设文字。
func _on_language_changed(_lang: String) -> void:
	for w in [_title, _pause_menu, _settings, _confirm, _archive]:
		w.retext()
	meta.refresh_title()


## 关掉确认框 / 设置面板后，把焦点还给下面那层。
func _refocus() -> void:
	if _confirm.is_open():
		return
	if _settings.is_open():
		_settings.refocus()
	elif _archive.is_open():
		_archive.refocus()
	elif _pause_menu.visible:
		_pause_menu.refocus()
	elif _title.visible:
		_title.refocus()


# ======================== 输入 ========================

func _input(e: InputEvent) -> void:
	if e.is_action_pressed("fullscreen"):
		get_viewport().set_input_as_handled()
		toggle_fullscreen()


func _unhandled_input(e: InputEvent) -> void:
	if not e.is_action_pressed("pause"):
		return
	if _back_one_layer():
		get_viewport().set_input_as_handled()
		play_ui_sfx("ui_back")
		return
	match state:
		AppState.PAUSED:
			get_viewport().set_input_as_handled()
			play_ui_sfx("ui_back")
			resume()
		AppState.PLAYING:
			if root.mode != GameRoot.Mode.SEATED:   # SEATED 的 Esc 由 GameRoot._gate_input 决定
				get_viewport().set_input_as_handled()
				pause()


## Esc 先关最上层：确认框 → 设置面板 → 档案面板 → 标题的建档页 / 选档页。关了返回 true。
func _back_one_layer() -> bool:
	if _confirm.is_open():
		_confirm.cancel()
	elif _settings.is_open():
		_settings.close()
	elif _archive.is_open():
		_archive.close()
	elif state == AppState.TITLE and _title.on_sub_page():
		_open_title()
	else:
		return false
	return true


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		quit_game()
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and pause_on_focus_loss and root != null and state == AppState.PLAYING:
		pause()


# ======================== 搭建 ========================

func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "ShellLayer"
	_layer.layer = LAYER
	add_child(_layer)
	_ui = Control.new()
	_ui.name = "UI"
	ShellWindow.full_rect(_ui)
	_ui.theme = UIPalette.load_theme(THEME_PATH)
	_ui.set_meta(ShellWindow.SFX_META, play_ui_sfx)
	_layer.add_child(_ui)
	ViewFit.fit_shell(_layer, _ui)   # 根画布小数倍时外壳层修正成整数倍、_ui 铺满窗口（窗口尺寸变化时重算）
	get_tree().root.size_changed.connect(func() -> void: ViewFit.fit_shell(_layer, _ui))
	_title = TitleScreen.new()
	_pause_menu = PauseMenu.new()
	_settings = SettingsPanel.new()
	_archive = ArchivePanel.new()
	_confirm = ConfirmBox.new()
	for w in [_title, _pause_menu, _settings, _archive, _confirm]:
		_ui.add_child(w)
	if game.data != null:
		_title.setup(game.data)
	_connect_ui()


func _connect_ui() -> void:
	_title.new_game_pressed.connect(slots.open_new_page)
	_title.start_pressed.connect(slots.create)
	_title.continue_pressed.connect(slots.open_list_page)
	_title.slot_pressed.connect(slots.enter)
	_title.delete_pressed.connect(slots.ask_delete)
	_title.daily_pressed.connect(meta.press_daily.bind(""))
	_title.archive_pressed.connect(open_archive)
	_title.settings_pressed.connect(_open_settings)
	_title.quit_pressed.connect(_confirm_if_live.bind("confirm_quit", "btn_yes_quit", quit_game))
	_archive.closed.connect(_on_settings_closed)
	_pause_menu.resume_pressed.connect(resume)
	_pause_menu.settings_pressed.connect(_open_settings)
	_pause_menu.title_pressed.connect(_confirm_if_live.bind("confirm_to_title", "btn_yes_to_title", back_to_title))
	_pause_menu.quit_pressed.connect(_confirm_if_live.bind("confirm_quit", "btn_yes_quit", quit_game))
	_settings.changed.connect(_on_settings_change)
	_settings.closed.connect(_on_settings_closed)
	_confirm.closed.connect(_refocus)


# ---------------- 测试 / 截图用（单行函数）----------------

func title_screen() -> TitleScreen: return _title
func pause_menu() -> PauseMenu: return _pause_menu
func settings_panel() -> SettingsPanel: return _settings
func confirm_box() -> ConfirmBox: return _confirm
func archive_panel() -> ArchivePanel: return _archive
func layer() -> CanvasLayer: return _layer
