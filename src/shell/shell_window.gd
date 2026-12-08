class_name ShellWindow
extends PanelContainer
## 外壳（标题 / 暂停 / 设置 / 确认框）共用的 Win95 窗体：标题栏（win95.tres 的 TitleBar 变体）+ 内容区 body。
## 另带几个外壳通用的小工具（按钮、焦点链、遮罩、居中）：外壳界面都是 960×540 基准坐标里居中的窗口，
## 按钮用键盘也能操作——上下 / 左右在 chain_focus 串好的按钮间移动（首尾相接、不会跑到被遮住的窗口里），
## 回车 = 按下有焦点的按钮（Godot 自带 ui_accept）。焦点只画一圈细虚线框（Win95 风格），不做别的特效。
## 按钮音：button() 建的按钮按下时（鼠标 / 回车都算）沿父链找挂了 SFX_META 的祖先（Shell 挂在外壳根控件上），
## 调它的回调发 "ui_click"（back = true 的「取消 / 返回 / 关闭」发 "ui_back"）。没挂（单独测试界面）就不发。

const TITLE_HEIGHT := 18.0
## 外壳根控件上的元数据名：值是 Callable(id: String)，按钮按下时调它发音效。
const SFX_META := &"shell_sfx"

var body: VBoxContainer

var _title: Label

static var _focus_style: StyleBoxFlat = null


func _init(title: String = "") -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	var bar := PanelContainer.new()
	bar.theme_type_variation = "TitleBar"
	bar.custom_minimum_size = Vector2(0, TITLE_HEIGHT)
	v.add_child(bar)
	_title = Label.new()
	_title.add_theme_color_override("font_color", UIPalette.WHITE)
	bar.add_child(_title)
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)
	v.add_child(body)
	set_title(title)


func set_title(t: String) -> void:
	_title.remove_meta("text_key")
	_title.text = t


## 标题用字符串键（切语言时 UIStrings.retext_tree 会按键重设）。
func set_title_key(key: String) -> void:
	UIStrings.keyed(_title, key)


func title_text() -> String:
	return _title.text


## 外壳按钮：可获得焦点（键盘操作），焦点时画一圈内缩的细框；按下发按钮音（back = 取消 / 返回 / 关闭类）。
## 音效连接在这里先连，所以先于调用方接的动作发出。
static func button(text: String, min_width: float = 80.0, back: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(min_width, 22)
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_stylebox_override("focus", focus_style())
	var id := "ui_back" if back else "ui_click"
	b.pressed.connect(func() -> void: play_sfx(b, id))
	return b


## 从 from 沿父链找挂了 SFX_META 的节点，调它的回调发音效 id；找不到 / 回调失效时什么都不做。
static func play_sfx(from: Node, id: String) -> void:
	var n := from
	while n != null:
		if n.has_meta(SFX_META):
			var cb: Callable = n.get_meta(SFX_META)
			if cb.is_valid():
				cb.call(id)
			return
		n = n.get_parent()


## 复选框 / 单选框 / 滑杆等其它可聚焦控件也用同一个焦点框。
static func focusable(c: Control) -> Control:
	c.focus_mode = Control.FOCUS_ALL
	c.add_theme_stylebox_override("focus", focus_style())
	return c


static func focus_style() -> StyleBoxFlat:
	if _focus_style == null:
		_focus_style = StyleBoxFlat.new()
		_focus_style.draw_center = false
		_focus_style.border_color = Color(0.06, 0.06, 0.06, 0.7)
		_focus_style.set_border_width_all(1)
		_focus_style.set_expand_margin_all(-3.0)
	return _focus_style


## 把一组控件串成焦点环：上 / 下（vertical）或左 / 右在相邻控件间移动、首尾相接；不可见或禁用的跳过
## （禁用的同时设成不可聚焦，鼠标点也不抢焦点）。控件须已在同一棵树里（用相对路径）。
static func chain_focus(list: Array, vertical: bool = true) -> Array[Control]:
	var live: Array[Control] = []
	for c in list:
		var ctrl := c as Control
		if ctrl == null:
			continue
		var off := (ctrl is BaseButton and (ctrl as BaseButton).disabled) or not ctrl.visible
		ctrl.focus_mode = Control.FOCUS_NONE if off else Control.FOCUS_ALL
		if not off:
			live.append(ctrl)
	var n := live.size()
	for i in n:
		var c := live[i]
		var prev := c.get_path_to(live[(i - 1 + n) % n])
		var next := c.get_path_to(live[(i + 1) % n])
		var me := NodePath(".")
		c.focus_previous = prev
		c.focus_next = next
		c.focus_neighbor_top = prev if vertical else me
		c.focus_neighbor_bottom = next if vertical else me
		c.focus_neighbor_left = me if vertical else prev
		c.focus_neighbor_right = me if vertical else next
	return live


## 全屏半透明遮罩（挡住下面所有鼠标操作）。
static func dim(alpha: float) -> ColorRect:
	var r := ColorRect.new()
	r.name = "Dim"
	r.color = Color(0, 0, 0, alpha)
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	return r


## 全屏居中容器（自己不接鼠标），把窗口放进去即居中。
static func center(parent: Control, child: Control) -> CenterContainer:
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(cc)
	cc.add_child(child)
	return cc


## 小节标题（加粗感用藏青色）。
static func header(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", UIPalette.NAVY)
	return l


## 灰色小字说明。
static func note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", UIPalette.MUTED)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


## 全屏的外壳层根控件（各界面都继承这个铺满的锚点；自己不接鼠标，由遮罩 / 窗口接）。
static func full_rect(c: Control) -> void:
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
