class_name InspectPanel
extends PanelContainer
## 查看线索时弹出的「纸」：Win95 窗口（theme/win95.tres：TitleBar 标题栏 + 面板），挂在 Office 的 UI 层。
## 三种内容（同一时间只显示一种）：
##   text   标题 + 正文（RichTextLabel，可滚动，鼠标滚轮 / 拖滚动条）——便签、转账单、传真、信、合同、收音机、U 盘；
##   image  标题 + 大图（TextureRect 等比缩放）+ 一行说明——墙上的打印报表；
##   dial   保险柜密码盘（SafeDial：四位数字、上下箭头、确认）+ 状态行（输错几次 / 今晚打不开了）。
## 底部一行「E / Esc 关闭」。窗口在 960×540 基准画布里居中偏右 OFFSET_X（锚点 0.5 + 固定偏移；ClueDirector 让镜头
## 往右偏一点，物件落在画面左三分之一、不被纸挡住）。根视口按 canvas_items 拉伸，窗口尺寸 / 全屏变化时整体缩放，不需要重排。
## 本控件只管显示；按键（E / Esc 关闭、数字键）由 GameRoot._input 经 OfficeView 转给 ClueDirector。

signal code_entered(code: String)   ## 密码盘按了「确认」

const THEME_PATH := "res://theme/win95.tres"
const WIN_SIZE := Vector2(440, 300)
const TITLE_HEIGHT := 18.0
const SHAKE_PX := 6.0
const OFFSET_X := 150.0

var mode := ""   ## "" / "text" / "image" / "dial"

var _title: Label
var _body: RichTextLabel
var _image: TextureRect
var _caption: Label
var _status: Label
var _footer: Label
var _dial: SafeDial
var _tween: Tween


func _init() -> void:
	name = "InspectPanel"
	var th := load(THEME_PATH) as Theme
	if th != null:
		theme = th
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_CENTER)
	_place(0.0)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	add_child(v)
	v.add_child(_title_bar())
	_body = RichTextLabel.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.scroll_active = true
	_body.selection_enabled = false
	_body.add_theme_color_override("default_color", Color("1a1a1a"))
	v.add_child(_body)
	_image = TextureRect.new()
	_image.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	v.add_child(_image)
	_caption = _label(v, HORIZONTAL_ALIGNMENT_CENTER)
	_dial = SafeDial.new()
	_dial.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_dial.confirmed.connect(func(c: String) -> void: code_entered.emit(c))
	v.add_child(_dial)
	_status = _label(v, HORIZONTAL_ALIGNMENT_CENTER)
	_status.add_theme_color_override("font_color", Color("8a1c1c"))
	_footer = _label(v, HORIZONTAL_ALIGNMENT_CENTER)
	_footer.add_theme_color_override("font_color", Color("4a4a4a"))
	visible = false


func _title_bar() -> Control:
	var bar := PanelContainer.new()
	bar.theme_type_variation = "TitleBar"
	bar.custom_minimum_size = Vector2(0, TITLE_HEIGHT)
	_title = Label.new()
	_title.add_theme_color_override("font_color", Color.WHITE)
	bar.add_child(_title)
	return bar


func _label(parent: Control, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.horizontal_alignment = align
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


## 正文模式。
func show_text(title: String, body: String, footer: String) -> void:
	_set_mode("text", title, footer)
	_body.text = body
	_body.scroll_to_line(0)


## 大图模式（墙上的报表）。
func show_image(title: String, tex: Texture2D, caption: String, footer: String) -> void:
	_set_mode("image", title, footer)
	_image.texture = tex
	_caption.text = caption


## 密码盘模式；status 为空时不显示状态行；locked 时按钮全部停用。
func show_dial(title: String, status: String, locked: bool, footer: String) -> void:
	_set_mode("dial", title, footer)
	_dial.reset()
	set_status(status, locked)


func set_status(text: String, locked := false) -> void:
	_status.text = text
	_status.visible = text != ""
	_dial.set_locked(locked)


func dial() -> SafeDial:
	return _dial


func body_text() -> String:
	return _body.text


func image_texture() -> Texture2D:
	return _image.texture


func title_text() -> String:
	return _title.text


func hide_panel() -> void:
	visible = false
	mode = ""


## 输错密码：窗口左右抖一下。
func shake() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	for dx in [SHAKE_PX, -SHAKE_PX, SHAKE_PX * 0.6, -SHAKE_PX * 0.4, 0.0]:
		_tween.tween_method(_place, _shift(), dx, 0.04)


func _set_mode(m: String, title: String, footer: String) -> void:
	mode = m
	_title.text = title
	_footer.text = footer
	_body.visible = m == "text"
	_image.visible = m == "image"
	_caption.visible = m == "image"
	_dial.visible = m == "dial"
	_status.visible = false
	_place(0.0)
	visible = true


## 居中偏右 OFFSET_X + 水平偏移 dx（抖动用）。
func _place(dx: float) -> void:
	offset_left = -WIN_SIZE.x * 0.5 + OFFSET_X + dx
	offset_right = WIN_SIZE.x * 0.5 + OFFSET_X + dx
	offset_top = -WIN_SIZE.y * 0.5
	offset_bottom = WIN_SIZE.y * 0.5


func _shift() -> float:
	return offset_left + WIN_SIZE.x * 0.5 - OFFSET_X
