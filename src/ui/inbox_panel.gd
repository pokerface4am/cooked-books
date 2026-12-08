class_name InboxPanel
extends PanelContainer
## 右栏「来件与动静」小面板（设计文档 11.2；SideView 在 _ready 里建好插到宏面板下方）：审计员「周」的传真 / 邮件，
## 加上房间里的动静（新线索 / 道具 / 保险柜 / 老板来过，2026-10-17，条目格式见 StoryInbox）。
## Right-column "Mail & Office" panel: the auditor's faxes plus room notes. Built by SideView under the macro panel.
##   一行：标题「来件与动静（N）」+ 最近一条（过长截断）；悬停 → 详情面板显示最近一条全文；点一下 → ModalOverlay 列表
##   （tag "inbox"，倒序，来件「第 X 季 · 周：正文」、动静「第 X 季 · 动静：正文」，自动换行）。
##   生涯动作按钮「把表格交给审计员」（set_action）：剧情层判断可交账时显示，点了发 action_pressed（确认框在 StoryRunner）。
##   按钮与标题同一行、显示时顶替「最近一条」（悬停 / 点开仍能看全文）：整块固定一行高，不把右栏撑高（英文溢出修复）。
## 只管显示，条目由 StoryRunner 给（set_items）；每条 {id, season, text: {zh, en}}，显示时按当前语言取，切语言 retext()。
## Display only; StoryRunner feeds the items ({id, season, text: {zh, en}}), picked in the current language.

signal list_requested   ## 点了面板（StoryRunner 打开列表弹窗并发点击音效）
signal action_pressed   ## 点了「把表格交给审计员」

const LIST_WIDTH := 460.0

var items: Array = []   ## 最旧在前
var _data: GameData = null
var _title: Label
var _latest: Label
var _action: Button
var _list: VBoxContainer   ## 列表弹窗的内容（托管给 ModalOverlay，反复 render）


func _init() -> void:
	name = "InboxPanel"
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var row := HBoxContainer.new()
	row.name = "Row"
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	_title = _label("HeaderLabel")
	_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_title)
	_latest = _label("SmallLabel")
	_latest.clip_text = true
	_latest.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_latest.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_latest)
	_action = Button.new()
	_action.name = "HandOver"
	_action.visible = false
	_action.focus_mode = Control.FOCUS_NONE
	_action.clip_text = true   # 英文按钮字长：不撑宽右栏 / long English label must not widen the column
	_action.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_action.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_action.pressed.connect(action_pressed.emit)
	row.add_child(_action)
	_list = VBoxContainer.new()
	_list.name = "InboxList"
	_list.add_theme_constant_override("separation", 6)
	_list.custom_minimum_size = Vector2(LIST_WIDTH, 0)
	gui_input.connect(_on_input)
	retext()


## 列表内容第一次打开弹窗时才交给 ModalOverlay 托管；一次没开过就随本面板一起释放。
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_list) and _list.get_parent() == null:
		_list.free()


## 悬停 → 详情面板（最近一条全文）。
func set_detail(d: DetailPanel) -> void:
	d.attach(self, _tip)


## 换条目（最旧在前）。data 用来取季名。
func set_items(list: Array, data: GameData) -> void:
	items = list.duplicate()
	_data = data
	retext()


## 显示 / 隐藏「把表格交给审计员」。
func set_action(on: bool) -> void:
	_action.visible = on
	_latest.visible = not on


func action_shown() -> bool:
	return _action.visible


func action_button() -> Button:
	return _action


## 按当前语言重设全部文字（含正开着的列表内容）。
func retext() -> void:
	_title.text = UIStrings.t("inbox_title", [items.size()])
	_latest.text = item_text(items.back()) if not items.is_empty() else UIStrings.t("inbox_none")
	_action.text = UIStrings.t("btn_hand_over")
	_fill_list()


func count() -> int:
	return items.size()


## 审计员来件条数（不含房间动静）。
func mail_count() -> int:
	return items.filter(func(it: Dictionary) -> bool: return not StoryInbox.is_room(it)).size()


func latest_text() -> String:
	return _latest.text


## 一条的显示文字：来件「第 X 季 · 周：正文」；动静「第 X 季 · 动静：正文」。
func item_text(it: Dictionary) -> String:
	var season := int(it.get("season", 0))
	var sname := _data.season_name(season, UIStrings.lang) if _data != null else str(season + 1)
	var key := "inbox_room_item" if StoryInbox.is_room(it) else "inbox_item"
	return UIStrings.t(key, [sname, UIStrings.pick(it.get("text", {}))])


## 列表各行的文字（倒序；冒烟测试用）。
func list_lines() -> PackedStringArray:
	var out := PackedStringArray()
	for i in range(items.size() - 1, -1, -1):
		out.append(item_text(items[i]))
	return out


## 打开列表弹窗（tag "inbox"，只有「关闭」）。
func open_list(modal: ModalOverlay) -> void:
	_fill_list()
	modal.open("inbox", UIStrings.t("inbox_list_title", [items.size()]), "" if not items.is_empty()
		else UIStrings.t("inbox_none"), [[UIStrings.t("btn_close"), Callable()]], 0, 0,
		_list if not items.is_empty() else null, LIST_WIDTH)


func _fill_list() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	for line in list_lines():
		var l := Label.new()
		l.text = line
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(LIST_WIDTH, 0)
		_list.add_child(l)


func _tip() -> Dictionary:
	if items.is_empty():
		return {"title": UIStrings.t("inbox_title", [0]), "body": UIStrings.t("inbox_tip_more")}
	return {"title": UIStrings.t("inbox_title", [items.size()]),
		"body": item_text(items.back()) + "\n" + UIStrings.t("inbox_tip_more")}


func _on_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		list_requested.emit()


static func _label(variation: String) -> Label:
	var l := Label.new()
	l.theme_type_variation = variation
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
