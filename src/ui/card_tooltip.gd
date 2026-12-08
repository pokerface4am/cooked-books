class_name CardTooltip
extends PanelContainer
## 卡面 tooltip：弹窗（商店、牌库）里悬停牌名 / 宏的控件，延迟片刻后弹出一张完整卡面。
## 主界面不再用它（第二轮试玩反馈：浮窗遮挡视野），改写进右栏的固定详情面板 DetailPanel。
## 位置：设了 avoid（弹窗窗体）且它可见时，固定在弹窗外侧——优先右侧空白区，放不下放左侧，
## 上下与悬停控件顶边对齐并夹在视口内；两侧都不够 WIDTH 宽时把卡面收窄到能放下（不低于 MIN_WIDTH），
## 永远不盖住弹窗本体。没有 avoid 时退回旧行为：鼠标右下、放不下翻边。
##   牌：名字 + 嫌疑角标、公式、角色 · 稀有度、一句人话解释（data/card_help.json）
##   文字：标题 + 正文（宏 / 审计规则的完整解释）
## 用法：attach(控件, provider, 延迟)。provider 无参、返回 payload：
##   {"card": 牌索引, "note": 可选附注}  或  {"title": "...", "body": "..."}；返回 {} = 这次不显示。
## 鼠标离开控件、按下任意鼠标键、开始拖拽、控件被隐藏或释放时收起。
## 节点放在主界面最上层（弹窗之上），本身和子节点都不接鼠标，不会抢走悬停。

const DELAY := 0.25        ## 一般控件
const WIDTH := 220.0
const MIN_WIDTH := 100.0
const MOUSE_GAP := Vector2(12, 16)
const OUTSIDE_GAP := 4.0

var db: CardDB = null
var help: UIHelp = null
## 延迟倍率；冒烟测试设 0 = 立即显示（同步）。
var delay_scale := 1.0
## 要避开的控件（弹窗窗体）。可见时 tooltip 只放在它外侧。
var avoid: Control = null

var _name: Label
var _badge: Label
var _formula: Label
var _meta: Label
var _help: Label
var _anchor: Control = null
var _hover: Control = null
var _hover_id := 0
var _mouse := Vector2(-1, -1)   ## 最近一次鼠标移动的位置（视口坐标；合成事件也算）
var _wraps: Array = []          ## 自动换行的 Label（宽度随可用空间调整）


func _init() -> void:
	name = "CardTooltip"
	top_level = true
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 10
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 2)
	add_child(v)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	_name = _label(top, "", false)
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_badge = _label(top, "SmallLabel", false)
	_formula = _label(v, "", true)
	_meta = _label(v, "SmallLabel", false)
	_help = _label(v, "", true)
	add_theme_stylebox_override("panel", UIPalette.box(UIPalette.TIP_BG, UIPalette.INK, 1, 5))
	# 自动换行的 Label 要排过一次版才知道真实高度：最小尺寸变了就重新量、重新摆，免得出界
	minimum_size_changed.connect(func() -> void:
		if visible:
			_relayout.call_deferred())
	set_process(false)


## 给控件挂 tooltip。同一个控件只挂一次（重复调用忽略）。
func attach(ctrl: Control, provider: Callable, delay: float = DELAY) -> void:
	if ctrl.has_meta("card_tooltip"):
		return
	ctrl.set_meta("card_tooltip", true)
	ctrl.mouse_entered.connect(_on_enter.bind(ctrl, provider, delay))
	ctrl.mouse_exited.connect(_on_exit.bind(ctrl))


## 立即对 ctrl 显示 payload（定时器到点、冒烟测试都走这里）。payload 为空则收起。
func show_for(ctrl: Control, payload: Dictionary) -> void:
	if payload.is_empty() or not is_instance_valid(ctrl) or not ctrl.is_visible_in_tree():
		hide_tip()
		return
	if payload.has("card"):
		_fill_card(int(payload["card"]), String(payload.get("note", "")))
	else:
		_fill_text(String(payload.get("title", "")), String(payload.get("body", "")))
	_anchor = ctrl
	visible = true
	_relayout()
	set_process(true)


func hide_tip() -> void:
	_hover_id += 1
	_anchor = null
	visible = false
	set_process(false)


func is_shown() -> bool:
	return visible


func anchor() -> Control:
	return _anchor if visible else null


func title_text() -> String:
	return _name.text


func formula_text() -> String:
	return _formula.text if _formula.visible else ""


func help_text() -> String:
	return _help.text if _help.visible else ""


# ---------------- 内部 ----------------

func _on_enter(ctrl: Control, provider: Callable, delay: float) -> void:
	_hover = ctrl
	_hover_id += 1
	var id := _hover_id
	var wait := delay * delay_scale
	if wait <= 0.0 or not is_inside_tree():
		_fire(id, ctrl, provider)
		return
	get_tree().create_timer(wait, false).timeout.connect(_fire.bind(id, ctrl, provider))


func _on_exit(ctrl: Control) -> void:
	if _hover == ctrl:
		_hover = null
	if _anchor == ctrl or _hover == null:
		hide_tip()


func _fire(id: int, ctrl: Control, provider: Callable) -> void:
	if id != _hover_id or _hover != ctrl or not is_instance_valid(ctrl):
		return
	if get_viewport() != null and get_viewport().gui_is_dragging():
		return
	var payload: Variant = provider.call() if provider.is_valid() else {}
	show_for(ctrl, payload if payload is Dictionary else {})


## 锚点控件被隐藏 / 释放（弹窗关了、手牌重建了）时自动收起。
func _process(_delta: float) -> void:
	if _anchor == null or not is_instance_valid(_anchor) or not _anchor.is_visible_in_tree():
		hide_tip()


func _input(e: InputEvent) -> void:
	if e is InputEventMouseMotion:
		_mouse = (e as InputEventMouseMotion).position
	elif visible and e is InputEventMouseButton and (e as InputEventMouseButton).pressed:
		hide_tip()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_BEGIN:
		hide_tip()


func _fill_card(card: int, note: String) -> void:
	if db == null or card < 0 or card >= db.count():
		_fill_text("", "")
		return
	_name.text = db.name(card, UIStrings.lang)
	_badge.text = UIStrings.susp_badge(db.susp(card))
	_badge.visible = _badge.text != ""
	_badge.add_theme_color_override("font_color",
		UIPalette.FAKE_INK if db.susp(card) > 0 else UIPalette.CLEAN_INK)
	_formula.text = FormulaText.render(db, card, UIStrings.lang)
	_formula.visible = true
	_meta.text = UIStrings.t("card_meta", [UIStrings.role_name(db.role(card)), db.rarity_letter(card)])
	if note != "":
		_meta.text += UIStrings.t("tip_note_sep") + note
	_meta.visible = true
	var h := help.card(db.id_of(card)) if help != null else ""
	_help.text = h
	_help.visible = h != ""


func _fill_text(title: String, body: String) -> void:
	_name.text = title
	_badge.visible = false
	_formula.visible = false
	_meta.visible = false
	_help.text = body
	_help.visible = body != ""


func _relayout() -> void:
	if not visible or _anchor == null or not is_instance_valid(_anchor):
		return
	var outside := _avoiding()
	_set_wrap_width(_outside_width() if outside else WIDTH)
	reset_size()
	if outside:
		_place_outside(_anchor)
	else:
		_place(_anchor)


func _avoiding() -> bool:
	return avoid != null and is_instance_valid(avoid) and avoid.is_visible_in_tree()


## 弹窗两侧较宽那一侧能给的换行宽度（扣掉面板内边距与间隙），夹在 [MIN_WIDTH, WIDTH]。
func _outside_width() -> float:
	var vp := get_viewport_rect().size
	var m := avoid.get_global_rect()
	var side := maxf(vp.x - m.end.x, m.position.x) - OUTSIDE_GAP * 2.0 - _pad_x()
	return clampf(side, MIN_WIDTH, WIDTH)


func _pad_x() -> float:
	var sb := get_theme_stylebox("panel")
	return sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT) if sb != null else 0.0


func _set_wrap_width(w: float) -> void:
	for l in _wraps:
		(l as Label).custom_minimum_size = Vector2(w, 0)


## 固定在弹窗外侧：优先右边，放不下放左边（都放不下就放空间大的一边，贴视口边）；顶边对齐悬停控件。
func _place_outside(ctrl: Control) -> void:
	var vp := get_viewport_rect().size
	var m := avoid.get_global_rect()
	var sz := size
	var right_x := m.end.x + OUTSIDE_GAP
	var left_x := m.position.x - OUTSIDE_GAP - sz.x
	var x := right_x
	if right_x + sz.x > vp.x:
		x = left_x if left_x >= 0.0 or m.position.x > vp.x - m.end.x else right_x
	x = clampf(x, 0.0, maxf(0.0, vp.x - sz.x))
	var y := clampf(ctrl.get_global_rect().position.y, 0.0, maxf(0.0, vp.y - sz.y))
	global_position = Vector2(x, y)


## 放在鼠标右下；放不下就翻到左边 / 上边，并夹在视口内。鼠标不在控件上（程序调用）时贴控件左下角。
func _place(ctrl: Control) -> void:
	var vp := get_viewport_rect().size
	var rect := ctrl.get_global_rect()
	var m := _mouse
	if not rect.has_point(m):
		m = Vector2(rect.position.x, rect.end.y)
	var sz := size
	var p := m + MOUSE_GAP
	if p.x + sz.x > vp.x:
		p.x = m.x - sz.x - 4.0
	if p.y + sz.y > vp.y:
		p.y = m.y - sz.y - 6.0
	p.x = clampf(p.x, 0.0, maxf(0.0, vp.x - sz.x))
	p.y = clampf(p.y, 0.0, maxf(0.0, vp.y - sz.y))
	global_position = p


func _label(parent: Control, variation: String, wrap: bool) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if variation != "":
		l.theme_type_variation = variation
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(WIDTH, 0)
		_wraps.append(l)
	l.add_theme_color_override("font_color", UIPalette.MUTED if variation == "SmallLabel" else UIPalette.INK)
	parent.add_child(l)
	return l
