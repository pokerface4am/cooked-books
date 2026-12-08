class_name ModalOverlay
extends Control
## 通用弹窗：半透明遮罩 + 居中窗体（标题栏、正文、按钮行）。挡住下面所有鼠标操作。
## open(title, body, buttons, accept_idx, cancel_idx)：buttons = [[文本, Callable], ...]；
## 回车 = accept()（按 accept_idx），Esc = cancel()（cancel_idx < 0 时 Esc 无效）。
## 按钮回调执行前先关闭弹窗，所以回调里可以再 open() 别的弹窗。
## content：可选的自定义内容（商店面板、设置复选框），放在正文和按钮行之间。内容节点交给弹窗托管
## （第一次传入时加为子节点，之后一直留在树里、只切显隐，随弹窗一起释放），所以调用方可以长期持有、反复 render。
## 正文与内容放在一个滚动区里：内容不高时滚动区正好包住内容；超过「视口高 - 标题栏和按钮行」时
## 封顶并出现竖向滚动条（此时滚动区加宽一条滚动条的宽度，内容宽度不变）。

signal opened(tag: String)
## 按下了一个按钮（鼠标 / 回车 / Esc 都算）；cancel = 是不是单独的「取消」那一个（弹窗只有一个按钮时为 false）。控制器据此发 ui_click / ui_back 音效。
signal button_pressed(cancel: bool)

const BODY_WIDTH := 440.0
## 视口里留给标题栏、按钮行、窗框和上下边距的高度
const CHROME_HEIGHT := 96.0
const MIN_SCROLL_HEIGHT := 120.0
const SCROLLBAR_WIDTH := 14.0

var _title: Label
var _body: Label
var _slot: VBoxContainer
var _scroll: ScrollContainer
var _inner: VBoxContainer
var _buttons: HBoxContainer
var _actions: Array = []
var _accept_idx: int = -1
var _cancel_idx: int = -1
var _tag: String = ""
var _opened_ms: int = 0
var _win: PanelContainer


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.35)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_win = PanelContainer.new()
	_win.name = "ModalWindow"
	center.add_child(_win)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_win.add_child(v)
	_title = Label.new()
	_title.add_theme_color_override("font_color", UIPalette.WHITE)
	v.add_child(_title)
	_scroll = ScrollContainer.new()
	_scroll.name = "ContentScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(_scroll)
	_inner = VBoxContainer.new()
	_inner.add_theme_constant_override("separation", 8)
	_inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_inner)
	_body = Label.new()
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.custom_minimum_size = Vector2(BODY_WIDTH, 0)
	_inner.add_child(_body)
	_slot = VBoxContainer.new()
	_slot.name = "ContentSlot"
	_slot.visible = false
	_inner.add_child(_slot)
	_inner.minimum_size_changed.connect(_fit_scroll)
	_buttons = HBoxContainer.new()
	_buttons.alignment = BoxContainer.ALIGNMENT_END
	_buttons.add_theme_constant_override("separation", 6)
	v.add_child(_buttons)


## tag：调用方自定的弹窗类型名（"confirm" / "rules" / "shop" / "end"），测试与控制器用来判断当前是哪个。
## body 为空串时不显示正文；width 是正文 / 内容区的最小宽度。
func open(tag: String, title: String, body: String, buttons: Array, accept_idx: int = 0,
		cancel_idx: int = -1, content: Control = null, width: float = BODY_WIDTH) -> void:
	_tag = tag
	_opened_ms = Time.get_ticks_msec()
	_body.custom_minimum_size = Vector2(width, 0)
	_slot.custom_minimum_size = Vector2(width, 0)
	_body.visible = body != ""
	_set_content(content)
	_title.add_theme_stylebox_override("normal",
		UIPalette.themed_box(self, "TitleBar", UIPalette.box(UIPalette.NAVY, UIPalette.NAVY, 0, 3)))
	_title.text = title
	_body.text = body
	_actions = []
	_accept_idx = accept_idx
	_cancel_idx = cancel_idx
	for c in _buttons.get_children():
		_buttons.remove_child(c)
		c.queue_free()
	for k in buttons.size():
		var b := Button.new()
		b.text = buttons[k][0]
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(80, 0)
		b.pressed.connect(press.bind(k))
		_buttons.add_child(b)
		_actions.append(buttons[k][1])
	visible = true
	_scroll.scroll_vertical = 0
	_fit_scroll()
	opened.emit(tag)


func close() -> void:
	visible = false
	_tag = ""
	_set_content(null)


func is_open() -> bool:
	return visible


func tag() -> String:
	return _tag if visible else ""


## 弹窗窗体（不含遮罩）：CardTooltip 用它的矩形避让，保证卡面不盖住弹窗本体。
func window() -> Control:
	return _win


func body_text() -> String:
	return _body.text


func title_text() -> String:
	return _title.text


## 打开到现在的毫秒数（控制器用它挡掉「连按回车跳动画」多出来的那一下，免得直接跳过商店 / 结算页）。
func open_age_ms() -> int:
	return Time.get_ticks_msec() - _opened_ms if visible else 0


## 第 k 个按钮（冒烟测试点真按钮用）；越界返回 null。
func button(k: int) -> Button:
	var bs := _buttons.get_children()
	return bs[k] if k >= 0 and k < bs.size() and not bs[k].is_queued_for_deletion() else null


## 预先托管内容节点（隐藏放进内容槽），保证从没 open 过的内容也随弹窗一起释放。
func host(content: Control) -> void:
	if content.get_parent() == _slot:
		return
	if content.get_parent() != null:
		content.get_parent().remove_child(content)
	content.visible = false
	_slot.add_child(content)


## 滚动区 = 内容最小尺寸，高度封顶在视口允许的范围内。
func _fit_scroll() -> void:
	var need := _inner.get_combined_minimum_size()
	var cap := MIN_SCROLL_HEIGHT
	if is_inside_tree():
		cap = maxf(MIN_SCROLL_HEIGHT, get_viewport_rect().size.y - CHROME_HEIGHT)
	var capped := need.y > cap
	var mode := ScrollContainer.SCROLL_MODE_AUTO if capped else ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = mode
	var bar := maxf(SCROLLBAR_WIDTH, _scroll.get_v_scroll_bar().get_combined_minimum_size().x)
	_scroll.custom_minimum_size = Vector2(need.x + (bar if capped else 0.0), minf(need.y, cap))


## 内容超高、出现滚动条时为真（冒烟测试用）。
func is_scrolling() -> bool:
	return _scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED


func scroll_height() -> float:
	return _scroll.custom_minimum_size.y


func _set_content(content: Control) -> void:
	if content != null:
		host(content)
	for c in _slot.get_children():
		(c as Control).visible = c == content
	_slot.visible = content != null


func press(k: int) -> void:
	if not visible or k < 0 or k >= _actions.size():
		return
	var cb: Callable = _actions[k]
	button_pressed.emit(k == _cancel_idx and _cancel_idx != _accept_idx)   # 只有一个按钮时算点击
	close()
	if cb.is_valid():
		cb.call()


func accept() -> void:
	press(_accept_idx)


func cancel() -> void:
	press(_cancel_idx)


## 开着且有「取消」动作（Esc 会关掉它）时为真；GameRoot 据此决定 Esc 交给弹窗还是起身。
func can_cancel() -> bool:
	return visible and _cancel_idx >= 0 and _cancel_idx < _actions.size()
