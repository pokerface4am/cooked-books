class_name PauseMenu
extends Control
## 暂停菜单：半透明遮罩（挡住下面的 3D 房间 / 2D 界面）+ 居中窗口：继续 / 设置 / 回标题 / 退出游戏。
## 只发信号；「回标题」「退出」局中要二次确认，由 Shell 弹 ConfirmBox。Esc = 继续（Shell 处理）。

signal resume_pressed
signal settings_pressed
signal title_pressed
signal quit_pressed

const WIDTH := 180.0
const ITEMS := [["resume", "pause_resume"], ["settings", "pause_settings"], ["title", "pause_to_title"],
	["quit", "pause_quit"]]

var _buttons := {}   ## id → Button
var _win: ShellWindow


func _init() -> void:
	name = "PauseMenu"
	ShellWindow.full_rect(self)
	visible = false
	add_child(ShellWindow.dim(0.45))
	_win = ShellWindow.new()
	_win.set_title_key("pause_title")
	ShellWindow.center(self, _win)
	for item in ITEMS:
		var b := UIStrings.keyed(ShellWindow.button("", WIDTH), item[1]) as Button
		b.name = "Btn_" + item[0]
		_win.body.add_child(b)
		_buttons[item[0]] = b
	_buttons["resume"].pressed.connect(func() -> void: resume_pressed.emit())
	_buttons["settings"].pressed.connect(func() -> void: settings_pressed.emit())
	_buttons["title"].pressed.connect(func() -> void: title_pressed.emit())
	_buttons["quit"].pressed.connect(func() -> void: quit_pressed.emit())
	if OS.has_feature("web"):   # 网页版没有「退出」（同标题界面）
		_buttons["quit"].visible = false
	var hint := UIStrings.keyed(ShellWindow.note(""), "pause_hint") as Label
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_win.body.add_child(hint)


func open() -> void:
	visible = true
	ShellWindow.chain_focus(ITEMS.map(func(item: Array) -> Button: return _buttons[item[0]]))
	refocus()


## 切语言：按键重设全部文字。
func retext() -> void:
	UIStrings.retext_tree(self)


func refocus() -> void:
	if is_visible_in_tree():
		(_buttons["resume"] as Button).grab_focus()


func button(id: String) -> Button:
	return _buttons.get(id) as Button
