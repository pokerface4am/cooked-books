class_name ArchivePanel
extends Control
## 档案面板（M6，标题「档案」打开）：遮罩 + 居中 Win95 窗口，顶部一排页签按钮（按下的那个凹下去），
## 下面是可滚动的内容区，底部「关闭」。四页：牌图鉴 / 宏与规则（ArchiveCards）、成就 / 碎片（ArchiveRecords）。
## Archive panel (M6): Win95 window with tab buttons, a scrolling page area and Close.
## 只读：open(data, profile) 时记下引用，切页 / 切语言整页重建；Profile 在面板外变了（局终新成就）下次 open 自然反映。
## 键盘：左右在页签与「关闭」间移动、回车切页；Esc（Shell 转来）= 关闭。关闭发 closed（Shell 把标题放回来）。

signal closed

const TABS := [["cards", "archive_tab_cards"], ["rules", "archive_tab_rules"], ["ach", "archive_tab_ach"],
	["frag", "archive_tab_frag"]]
const PAGE_SIZE := Vector2(640, 330)
const TAB_WIDTH := 104.0

var _win: ShellWindow
var _tabs := {}   ## 页 id → Button
var _scroll: ScrollContainer
var _page: Control = null
var _close: Button
var _tab := "cards"
var _data: GameData = null
var _profile: Profile = null
var _fragments: Array = []


func _init() -> void:
	name = "ArchivePanel"
	ShellWindow.full_rect(self)
	visible = false
	add_child(ShellWindow.dim(0.35))
	_win = ShellWindow.new()
	_win.set_title_key("archive_title")
	ShellWindow.center(self, _win)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	_win.body.add_child(row)
	var group := ButtonGroup.new()
	for item in TABS:
		var b := UIStrings.keyed(ShellWindow.button("", TAB_WIDTH), item[1]) as Button
		b.name = "Tab_" + item[0]
		b.toggle_mode = true
		b.button_group = group
		b.pressed.connect(show_tab.bind(item[0]))
		row.add_child(b)
		_tabs[item[0]] = b
	_scroll = ScrollContainer.new()
	_scroll.name = "PageScroll"
	_scroll.custom_minimum_size = PAGE_SIZE
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_win.body.add_child(_scroll)
	var bottom := HBoxContainer.new()
	bottom.alignment = BoxContainer.ALIGNMENT_END
	_win.body.add_child(bottom)
	_close = UIStrings.keyed(ShellWindow.button("", 80.0, true), "btn_close_panel") as Button
	_close.pressed.connect(close)
	bottom.add_child(_close)


## 打开（停在上次看的页）。data 为空（数据没加载）时不开。Open on the last viewed tab.
func open(data: GameData, profile: Profile) -> void:
	if data == null or profile == null:
		return
	_data = data
	_profile = profile
	var r := StoryFragments.load_file(data.achievement_ids)
	for e in r["errors"]:
		push_warning("ArchivePanel：" + e)
	_fragments = r["items"]
	visible = true
	var order: Array = TABS.map(func(item: Array) -> Button: return _tabs[item[0]])
	order.append(_close)
	ShellWindow.chain_focus(order, false)
	show_tab(_tab)
	refocus()


## 切到某页并重建它。Switch to a tab and rebuild its page.
func show_tab(id: String) -> void:
	if not _tabs.has(id) or _data == null:
		return
	_tab = id
	for k in _tabs:
		(_tabs[k] as Button).set_pressed_no_signal(k == id)   # no_signal 不走 ButtonGroup，自己互斥
	if _page != null:
		_scroll.remove_child(_page)
		_page.queue_free()
	_page = _build(id)
	_scroll.add_child(_page)
	_scroll.scroll_vertical = 0


func _build(id: String) -> Control:
	match id:
		"rules":
			return ArchiveCards.rules_page(_data, _profile)
		"ach":
			return ArchiveRecords.achievements_page(_data, _profile)
		"frag":
			return ArchiveRecords.fragments_page(_fragments, _data, _profile)
	return ArchiveCards.cards_page(_data, _profile)


## 切语言：页签 / 标题按键重设，当前页按新语言重建。Language switch: retext and rebuild the page.
func retext() -> void:
	UIStrings.retext_tree(_win)
	if visible:
		show_tab(_tab)


func refocus() -> void:
	if is_visible_in_tree():
		(_tabs[_tab] as Button).grab_focus()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


# ---------------- 测试 / 截图用 ----------------

func current_tab() -> String:
	return _tab


func tab_button(id: String) -> Button:
	return _tabs.get(id) as Button


func page() -> Control:
	return _page


func close_button() -> Button:
	return _close


func window() -> ShellWindow:
	return _win


## 当前页所有可见文字（Label / Button，按树序用换行连起来）。All visible text of the current page.
func page_text() -> String:
	var out := PackedStringArray()
	if _page != null:
		_collect(_page, out)
	return "\n".join(out)


static func _collect(n: Node, out: PackedStringArray) -> void:
	if n is Control and not (n as Control).visible:
		return
	if (n is Label or n is Button) and String(n.get("text")) != "":
		out.append(String(n.get("text")))
	for c in n.get_children():
		_collect(c, out)
