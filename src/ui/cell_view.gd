class_name CellView
extends PanelContainer
## 表格的一格：牌名、公式（小字）、值（右对齐）、嫌疑角标。
## 只读状态：render(state, targeting)。重算动效用 show_value() / set_lit() 临时改显示，
## 动画结束后控制器会用新状态 render() 覆盖。
## 底色按角色 / 数值：假账淡红、合规淡绿、值 ≥ 1000 淡黄；本回合放的牌橙色边；重算时反白成藏青。
## 审计季标记（SheetView 按 AuditMarks 设，set_audit）：不计入利润的格加灰色 45° 斜纹、值变灰；
## 右下角小字（「本季不计入」/「产值 ×0.5」）。非审计季两者都关。
## 规则扩展（2026-10-17）：公式行右端小字「×N」= 这张牌已重算 N 次（SheetView 按 AbcfText.ticks_shown 设，
## 只对滚存 / 长期挂账显示）；负值（坏账等）字变红。Recalc counter "×N" on the formula row; negative values in red.
## 鼠标：按下发 cell_down（控制器用来提示「旧牌不能移动」），按下并在本格松开发 cell_pressed（= 点击）；
## 按住拖动交给 Godot 拖拽系统（drag_source / drop_can / drop_do 由控制器设，规则在控制器和逻辑层）。

signal cell_pressed(cell: int)
signal cell_down(cell: int)
signal cell_hovered(cell: int)
signal cell_unhovered(cell: int)

enum Mark { NONE, HOVER, DEP }

const CARD_PREVIEW_SIZE := Vector2(112, 72)
const HATCH_STEP := 8.0

var cell: int = -1
## (cell) -> 拖拽数据或 null
var drag_source := Callable()
## (data, cell) -> bool
var drop_can := Callable()
## (data, cell) -> void
var drop_do := Callable()

var _name: Label
var _badge: Label
var _formula: Label
var _value: Label
var _note: Label
var _ticks: Label

var _card: int = -1
var _role: int = -1
var _this_turn := false
var _targeting := false
var _lit := false
var _mark: int = Mark.NONE
var _shown_value := 0.0
var _value_visible := false
var _pending := false
var _armed := false
var _hatched := false
var _db: CardDB = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(96, 60)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
	var frow := HBoxContainer.new()
	frow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frow.add_theme_constant_override("separation", 2)
	v.add_child(frow)
	_formula = _label(frow, "SmallLabel")
	_formula.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ticks = _label(frow, "SmallLabel")
	_ticks.name = "Ticks"
	_ticks.clip_text = false
	_ticks.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_ticks.visible = false
	_value = _label(v, "ValueLabel")
	_value.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_value.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_note = _label(v, "SmallLabel")
	_note.name = "AuditNote"
	_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_note.visible = false
	mouse_entered.connect(func() -> void: cell_hovered.emit(cell))
	mouse_exited.connect(func() -> void: cell_unhovered.emit(cell))


func setup(p_cell: int) -> void:
	cell = p_cell
	name = "Cell_" + UIStrings.cell_name(p_cell)


## 按状态重画本格。targeting：玩家手里选着牌（全部格显示可放）。
func render(s: RunState, targeting: bool = false) -> void:
	var db: CardDB = s.data.cards
	_db = db
	_card = s.board[cell]
	_targeting = targeting
	_lit = false
	# 只在出牌阶段标「本回合」：过季 / 结算时 turn 不再前进，表上牌仍满足 board_turn == turn
	var playing := s.phase == RunState.Phase.PLAY
	_this_turn = playing and s.placed_this_turn(cell)
	if _card < 0:
		_role = -1
		_name.text = UIStrings.cell_name(cell)
		_badge.text = ""
		_formula.text = ""
		show_value(0.0, false, false)
		return
	_role = db.role(_card)
	_name.text = db.name(_card, UIStrings.lang)
	_badge.text = UIStrings.susp_badge(db.susp(_card))
	_formula.text = FormulaText.render(db, _card, UIStrings.lang)
	# 未重算过、或本回合刚放（上次重算时它还不在）：值未知
	var pending := not s.revealed or _this_turn
	show_value(s.values[cell], s.has[cell] != 0, pending)


## 只改显示的值（重算动效逐格揭晓用），并按新值重新着色。
func show_value(v: float, has_value: bool, pending: bool = false) -> void:
	_pending = pending and _card >= 0
	_shown_value = v
	_value_visible = has_value and not _pending
	if _pending:
		_value.text = UIStrings.t("cell_pending")
	elif _value_visible:
		_value.text = NumberFormat.fmt(v)
	else:
		_value.text = ""
	_restyle()


## 重算时反白（藏青底白字）。
func set_lit(on: bool) -> void:
	_lit = on
	_restyle()


## 审计季标记：note = 右下角小字（"" = 不显示），hatched = 格底灰色斜纹（本格不计入利润）。
func set_audit(note: String, hatched: bool) -> void:
	_note.text = note
	_note.visible = note != ""
	_hatched = hatched
	_restyle()


## 重算次数角标：n > 0 显示「×n」，否则隐藏。
func set_ticks(n: int) -> void:
	_ticks.text = UIStrings.t("cell_ticks", [n]) if n > 0 else ""
	_ticks.visible = n > 0


func formula_text() -> String:
	return _formula.text


func ticks_text() -> String:
	return _ticks.text if _ticks.visible else ""


## 值是否按负数显示成红色（冒烟测试用）。
func value_is_red() -> bool:
	return _value_visible and _shown_value < 0.0 and not _lit


func note_text() -> String:
	return _note.text if _note.visible else ""


func is_hatched() -> bool:
	return _hatched


## 悬停标记：NONE / HOVER（本格）/ DEP（本格喂给的格）。
func set_mark(m: int) -> void:
	_mark = m
	_restyle()


func value_text() -> String:
	return _value.text


func name_text() -> String:
	return _name.text


func card() -> int:
	return _card


func _gui_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb == null or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	accept_event()
	if mb.pressed:
		_armed = true
		cell_down.emit(cell)
	elif _armed:
		_armed = false
		if Rect2(Vector2.ZERO, size).has_point(mb.position):
			cell_pressed.emit(cell)


func _get_drag_data(_at: Vector2) -> Variant:
	_armed = false
	if not drag_source.is_valid():
		return null
	var data: Variant = drag_source.call(cell)
	if data != null and _db != null and _card >= 0:
		set_drag_preview(CardView.make_drag_preview(_db, _card, self, CARD_PREVIEW_SIZE))
	return data


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return drop_can.is_valid() and bool(drop_can.call(data, cell))


func _drop_data(_at: Vector2, data: Variant) -> void:
	if drop_do.is_valid():
		drop_do.call(data, cell)


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_BEGIN:
		_armed = false


func _restyle() -> void:
	# 底色：主题（win95.tres）里有对应类型变体就用主题的，否则用代码里的纯色
	var bg := UIPalette.WHITE
	var variation := "CellPanel"
	if _lit:
		bg = UIPalette.NAVY
		variation = "CellLit"
	elif _role == CardDB.Role.FAKE:
		bg = UIPalette.FAKE_BG
		variation = "CellFake"
	elif _role == CardDB.Role.CLEAN:
		bg = UIPalette.CLEAN_BG
		variation = "CellClean"
	elif _value_visible and _shown_value >= UIPalette.BIG_VALUE:
		bg = UIPalette.BIG_BG
		variation = "CellBig"
	UIPalette.apply_panel(self, variation, UIPalette.box(bg, UIPalette.GRID_LINE, 1, 3))
	var ink := UIPalette.WHITE if _lit else UIPalette.INK
	var muted := UIPalette.WHITE if _lit else UIPalette.MUTED
	_name.add_theme_color_override("font_color", UIPalette.EMPTY_INK if _card < 0 and not _lit else ink)
	_formula.add_theme_color_override("font_color", muted)
	var value_ink := muted if (_pending or _hatched) else ink
	if value_is_red():
		value_ink = UIPalette.DANGER
	_value.add_theme_color_override("font_color", value_ink)
	_ticks.add_theme_color_override("font_color", muted)
	var note_ink := UIPalette.DANGER if _hatched else UIPalette.FAKE_INK
	_note.add_theme_color_override("font_color", UIPalette.WHITE if _lit else note_ink)
	var badge := UIPalette.FAKE_INK if _badge.text.begins_with("+") else UIPalette.CLEAN_INK
	_badge.add_theme_color_override("font_color", UIPalette.WHITE if _lit else badge)
	queue_redraw()


## 状态边框画在底色之上（主题底色是贴图时也能叠加）：本回合橙、悬停藏青、被喂给青、可放置细藏青。
## 斜纹也画在底色之上、文字之下（子节点 Label 后画）。
func _draw() -> void:
	if _hatched:
		_draw_hatch()
	var color := Color.TRANSPARENT
	var width := 2.0
	if _this_turn:
		color = UIPalette.THIS_TURN
	elif _mark == Mark.HOVER:
		color = UIPalette.NAVY
	elif _mark == Mark.DEP:
		color = UIPalette.DEP_BORDER
	elif _targeting:
		color = UIPalette.NAVY
		width = 1.0
	if color.a > 0.0:
		draw_rect(Rect2(Vector2.ZERO, size).grow(-width * 0.5), color, false, width)


## 45° 灰色细斜线（左下 → 右上），每 HATCH_STEP 像素一条，裁在格内。
func _draw_hatch() -> void:
	var w := size.x
	var h := size.y
	var x0 := -h
	while x0 < w:
		var lo := maxf(0.0, -x0)
		var hi := minf(h, w - x0)
		if lo < hi:
			draw_line(Vector2(x0 + lo, h - lo), Vector2(x0 + hi, h - hi), UIPalette.HATCH, 1.0)
		x0 += HATCH_STEP


static func _label(parent: Control, variation: String) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if variation != "":
		l.theme_type_variation = variation
	parent.add_child(l)
	return l
