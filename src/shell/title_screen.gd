class_name TitleScreen
extends Control
## 标题界面：背景是 3D 办公室的标题机位静景（OfficeView.TITLE_POS，由 GameRoot 摆好），中央一个 Win95 窗口。
## 三页（设计文档 11.0 的生涯模型）：
##   菜单页     新游戏 / 继续 / 每日挑战 / 档案 / 设置 / 致谢 / 退出。「继续」在有被占用的档案位（或内存里有没打完的一局）时可用；
##              「每日挑战」下面一行小字是今日日期与状态（Shell 经 set_daily_status 填）；「档案」打开图鉴面板。
##              Menu page; the line under "Daily" shows today's date and status (filled by the Shell).
##   建档页     SlotNewPage：选空的档案位 + 难度 →「开始」发 start_pressed(slot, difficulty)。
##              New-career page (slot + difficulty).
##   选档页     SlotListPage：三行档案摘要，点一行发 slot_pressed(n)，「删除」发 delete_pressed(n)。
##              Continue page (one row per slot, Delete per row).
##   致谢页     CreditsPage（M7）：data/credits.json 的素材 / 字体 / 引擎许可证清单，可滚动、可展开全文；「返回」/ Esc 回菜单。
##              本页由标题自己开关（不经 Shell），Esc 走 Shell 现有的「在子页上 → 回菜单」。Credits page (M7), handled here.
## 本节点只发信号，建档 / 进档 / 删档 / 确认框 / 设置由 Shell 处理。键盘：上下在按钮间移动、回车按下（ShellWindow.chain_focus）。

signal new_game_pressed
signal start_pressed(slot: int, difficulty: String)
signal continue_pressed
signal slot_pressed(slot: int)
signal delete_pressed(slot: int)
signal daily_pressed
signal archive_pressed
signal settings_pressed
signal quit_pressed

const MENU_WIDTH := 220.0
## 菜单按钮：[id, 字符串键]；SOON 里的灰显（即将推出；M6 起为空）。
const MENU := [["new", "title_new"], ["continue", "title_continue"], ["daily", "title_daily"],
	["archive", "title_archive"], ["settings", "title_settings"], ["credits", "title_credits"], ["quit", "title_quit"]]
const SOON := []

var _win: ShellWindow
var _menu: VBoxContainer
var _new_page: SlotNewPage
var _list_page: SlotListPage
var _credits_page: CreditsPage
var _buttons := {}   ## id → Button
var _daily_note: Label


func _init() -> void:
	name = "TitleScreen"
	ShellWindow.full_rect(self)
	_win = ShellWindow.new()
	_win.set_title_key("start_heading")
	ShellWindow.center(self, _win)
	_build_menu()
	_new_page = SlotNewPage.new()
	_new_page.visible = false
	_new_page.start_pressed.connect(func(n: int, d: String) -> void: start_pressed.emit(n, d))
	_new_page.back_pressed.connect(show_menu)
	_win.body.add_child(_new_page)
	_list_page = SlotListPage.new()
	_list_page.visible = false
	_list_page.slot_pressed.connect(func(n: int) -> void: slot_pressed.emit(n))
	_list_page.delete_pressed.connect(func(n: int) -> void: delete_pressed.emit(n))
	_list_page.back_pressed.connect(show_menu)
	_win.body.add_child(_list_page)
	_credits_page = CreditsPage.new()
	_credits_page.visible = false
	_credits_page.back_pressed.connect(show_menu)
	_win.body.add_child(_credits_page)
	(_buttons["credits"] as Button).pressed.connect(show_credits_page)


func _build_menu() -> void:
	_menu = VBoxContainer.new()
	_menu.name = "Menu"
	_menu.add_theme_constant_override("separation", 4)
	_win.body.add_child(_menu)
	var big := UIStrings.keyed(Label.new(), "start_heading") as Label
	big.theme_type_variation = "TitleLarge"
	big.add_theme_color_override("font_color", UIPalette.NAVY)
	big.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_menu.add_child(big)
	_menu.add_child(_centered_note("start_sub"))
	_menu.add_child(HSeparator.new())
	for item in MENU:
		var b := UIStrings.keyed(ShellWindow.button("", MENU_WIDTH), item[1]) as Button
		b.name = "Btn_" + item[0]
		b.disabled = SOON.has(item[0])
		_menu.add_child(b)
		_buttons[item[0]] = b
		if item[0] == "daily":
			_daily_note = ShellWindow.note("")
			_daily_note.name = "DailyNote"
			_daily_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_daily_note.custom_minimum_size = Vector2(MENU_WIDTH, 0)
			_menu.add_child(_daily_note)
	var sigs := {"new": new_game_pressed, "continue": continue_pressed, "daily": daily_pressed,
		"archive": archive_pressed, "settings": settings_pressed, "quit": quit_pressed}
	for id in sigs:
		var sig: Signal = sigs[id]
		(_buttons[id] as Button).pressed.connect(func() -> void: sig.emit())
	# 网页版没有「退出」：浏览器里 quit 只会留下一块黑画布（chain_focus 跳过隐藏的按钮）。
	if OS.has_feature("web"):
		(_buttons["quit"] as Button).visible = false
	_menu.add_child(HSeparator.new())
	_menu.add_child(_centered_note("title_hint"))


func _centered_note(key: String) -> Label:
	var l := UIStrings.keyed(ShellWindow.note(""), key) as Label
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.custom_minimum_size = Vector2(MENU_WIDTH, 0)
	return l


## 「每日挑战」下面的今日状态（成品文字；切语言时 Shell 重填）。Today's daily status line (Shell refills on language change).
func set_daily_status(text: String) -> void:
	_daily_note.text = text
	_daily_note.visible = text != ""


func daily_status_text() -> String:
	return _daily_note.text


## 建档页的难度单选按数据建（GameController 数据加载成功后由 Shell 调一次）。
func setup(data: GameData) -> void:
	_new_page.setup(data)


## 显示菜单页；can_continue = 有可进的档案（或内存里有一局）；can_start = 数据加载成功（否则「新游戏」也灰）。
func open(can_continue: bool, can_start: bool = true) -> void:
	visible = true
	_buttons["continue"].disabled = not can_continue or not can_start
	_buttons["new"].disabled = not can_start
	_buttons["daily"].disabled = not can_start or SOON.has("daily")
	_buttons["archive"].disabled = not can_start or SOON.has("archive")
	show_menu()


func show_menu() -> void:
	_new_page.visible = false
	_list_page.visible = false
	_credits_page.visible = false
	_menu.visible = true
	_win.set_title_key("start_heading")
	var order: Array = MENU.map(func(item: Array) -> Button: return _buttons[item[0]])
	ShellWindow.chain_focus(order)
	refocus()


## 建档页：used[n-1] = 第 n 位已占用；预选第一个空位与 difficulty。New-career page.
func show_new_page(used: Array, difficulty: String) -> void:
	_new_page.prepare(used, difficulty)
	_show_page(_new_page, "slot_new_title", _new_page.focus_order())


## 选档页：summaries = SlotStore.summary × 3。Continue page.
func show_list_page(summaries: Array) -> void:
	_list_page.fill(summaries)
	_show_page(_list_page, "slot_pick_title", _list_page.focus_order())


## 致谢页（M7）：第一次打开时读 data/credits.json。Credits page; reads data/credits.json on first open.
func show_credits_page() -> void:
	_credits_page.prepare()
	_show_page(_credits_page, "credits_title", _credits_page.focus_order())


func _show_page(page: Control, title_key: String, order: Array) -> void:
	_menu.visible = false
	_new_page.visible = page == _new_page
	_list_page.visible = page == _list_page
	_credits_page.visible = page == _credits_page
	_win.set_title_key(title_key)
	ShellWindow.chain_focus(order)
	refocus()


## 切语言：按键重设全部文字（含窗口标题），两个子页按新语言重算动态文字。
func retext() -> void:
	UIStrings.retext_tree(self)
	_new_page.retext()
	_list_page.retext()
	_credits_page.retext()
	if _credits_page.visible:
		ShellWindow.chain_focus(_credits_page.focus_order())


## 把焦点放回当前页的默认按钮（菜单页：能继续就「继续」，否则「新游戏」；建档页：「开始」；选档页：第一个能进的档）。
func refocus() -> void:
	if not is_visible_in_tree():
		return
	if _new_page.visible:
		_new_page.start_button().grab_focus()
		return
	if _list_page.visible:
		_list_page.first_focus().grab_focus()
		return
	if _credits_page.visible:
		_credits_page.first_focus().grab_focus()
		return
	for id in ["continue", "new", "settings", "quit"]:
		var b: Button = _buttons[id]
		if not b.disabled:
			b.grab_focus()
			return


## 在建档页或选档页上（Esc 回菜单）。On a sub page (Esc goes back to the menu).
func on_sub_page() -> bool:
	return visible and (_new_page.visible or _list_page.visible or _credits_page.visible)


func on_new_page() -> bool:
	return visible and _new_page.visible


func on_list_page() -> bool:
	return visible and _list_page.visible


# ---------------- 测试 / 截图用 ----------------

func button(id: String) -> Button:
	return _buttons.get(id) as Button


func new_page() -> SlotNewPage:
	return _new_page


func list_page() -> SlotListPage:
	return _list_page


func credits_page() -> CreditsPage:
	return _credits_page


func on_credits_page() -> bool:
	return visible and _credits_page.visible


func window() -> ShellWindow:
	return _win
