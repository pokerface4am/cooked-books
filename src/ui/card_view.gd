class_name CardView
extends PanelContainer
## 一张牌：名字、公式、角色 · 稀有度、嫌疑角标；选中时淡黄高亮。
## 手牌用 render(state)；商店三选一用 render_card(db, card)。
## 点击（按下并在牌上松开）发 card_pressed(hand_index)；按住拖动超过拖拽阈值则交给 Godot 的拖拽系统，
## 不再算点击。拖拽 / 放下的规则由控制器决定（drag_source / drop_can / drop_do 三个 Callable，没设就不支持）。
## set_detail(true)：商店用，文字自动换行、卡片高度随内容撑开，并多一行人话解释。

signal card_pressed(hand_index: int)

const PREVIEW_ALPHA := 0.85

var hand_index: int = -1
## (hand_index) -> 拖拽数据或 null
var drag_source := Callable()
## (data) -> bool
var drop_can := Callable()
## (data) -> void
var drop_do := Callable()

var _name: Label
var _badge: Label
var _formula: Label
var _meta: Label
var _help: Label
var _card: int = -1
var _db: CardDB = null
var _role: int = -1
var _selected := false
var _enabled := true
var _armed := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(112, 72)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 1)
	add_child(v)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	_name = _label(top, "")
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_badge = _label(top, "SmallLabel")
	# 角标要完整显示（会截断的 Label 最小宽度≈0，挤在 EXPAND 的牌名旁边就看不见了）
	_badge.clip_text = false
	_badge.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_formula = _label(v, "SmallLabel")
	_formula.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_meta = _label(v, "SmallLabel")
	_help = _label(v, "SmallLabel")
	_help.visible = false


func setup(p_index: int) -> void:
	hand_index = p_index
	name = "Card_%d" % p_index


## 详细模式：名字 / 公式 / 解释自动换行（宽度 = 卡宽 - 内边距），卡片高度随内容撑开。
func set_detail(width: float) -> void:
	custom_minimum_size = Vector2(width, custom_minimum_size.y)
	for l in [_name, _formula, _help]:
		var lb := l as Label
		lb.clip_text = false
		lb.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		lb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_name.custom_minimum_size = Vector2(width - 40.0, 0)
	_formula.custom_minimum_size = Vector2(width - 12.0, 0)
	_help.custom_minimum_size = Vector2(width - 12.0, 0)
	_help.visible = true


## selected：本张被选中；enabled：false 时（动画 / 弹窗中）不响应点击。
func render(s: RunState, selected: bool = false, enabled: bool = true) -> void:
	render_card(s.data.cards, int(s.hand[hand_index]["card"]), selected, enabled)


## 不依赖手牌的版本：商店三选一也用它（hand_index 此时是商店牌下标）。
func render_card(db: CardDB, card: int, selected: bool = false, enabled: bool = true) -> void:
	_card = card
	_db = db
	_role = db.role(card)
	_selected = selected
	_enabled = enabled
	_name.text = db.name(card, UIStrings.lang)
	_formula.text = FormulaText.render(db, card, UIStrings.lang)
	_meta.text = UIStrings.t("card_meta", [UIStrings.role_name(_role), db.rarity_letter(card)])
	_badge.text = UIStrings.susp_badge(db.susp(card))
	if _help.visible:
		_help.text = UIHelp.shared().card(db.id_of(card))
	_restyle()


func card() -> int:
	return _card


func name_text() -> String:
	return _name.text


func formula_label() -> Label:
	return _formula


func help_text() -> String:
	return _help.text if _help.visible else ""


## 拖拽预览：一张同样的牌（半透明），中心对准鼠标。theme 从来源控件带过去。
static func make_drag_preview(db: CardDB, card: int, theme_src: Node, size_hint: Vector2) -> Control:
	var wrap := Control.new()
	wrap.theme = UIPalette.find_theme(theme_src)
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.modulate = Color(1, 1, 1, PREVIEW_ALPHA)
	var cv := CardView.new()
	cv.name = "DragPreview"
	cv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cv.custom_minimum_size = size_hint
	cv.render_card(db, card)
	cv.position = -size_hint * 0.5
	wrap.add_child(cv)
	return wrap


func _get_drag_data(_at: Vector2) -> Variant:
	_armed = false
	if not drag_source.is_valid() or not _enabled:
		return null
	var data: Variant = drag_source.call(hand_index)
	if data != null and _db != null and _card >= 0:
		set_drag_preview(make_drag_preview(_db, _card, self, size))
	return data


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return drop_can.is_valid() and bool(drop_can.call(data))


func _drop_data(_at: Vector2, data: Variant) -> void:
	if drop_do.is_valid():
		drop_do.call(data)


func _gui_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb == null or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if mb.pressed:
		_armed = _enabled
		accept_event()
	elif _armed:
		_armed = false
		accept_event()
		if _enabled and Rect2(Vector2.ZERO, size).has_point(mb.position):
			card_pressed.emit(hand_index)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_DRAG_BEGIN:
			_armed = false
		NOTIFICATION_ENTER_TREE:
			# 进树后才拿得到上层主题（拖拽预览、商店卡第一次显示）
			if _role >= 0:
				_restyle.call_deferred()


func _restyle() -> void:
	var bg := UIPalette.WHITE
	var variation := "CardPanel"
	if _selected:
		bg = UIPalette.SELECTED_BG
		variation = "CardSelected"
	elif _role == CardDB.Role.FAKE:
		bg = UIPalette.FAKE_BG
		variation = "HandCardFake"
	elif _role == CardDB.Role.CLEAN:
		bg = UIPalette.CLEAN_BG
		variation = "HandCardClean"
	var border := UIPalette.NAVY if _selected else UIPalette.GRID_LINE
	UIPalette.apply_panel(self, variation, UIPalette.box(bg, border, 2 if _selected else 1, 4))
	_name.add_theme_color_override("font_color", UIPalette.INK)
	_formula.add_theme_color_override("font_color", UIPalette.INK)
	_meta.add_theme_color_override("font_color", UIPalette.MUTED)
	_help.add_theme_color_override("font_color", UIPalette.MUTED)
	var badge := UIPalette.FAKE_INK if _badge.text.begins_with("+") else UIPalette.CLEAN_INK
	_badge.add_theme_color_override("font_color", badge)
	modulate = Color(1, 1, 1, 1) if _enabled else Color(1, 1, 1, 0.6)


static func _label(parent: Control, variation: String) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if variation != "":
		l.theme_type_variation = variation
	parent.add_child(l)
	return l
