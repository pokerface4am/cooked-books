class_name SafeDial
extends VBoxContainer
## 保险柜密码盘：四位数字，每位上下各一个箭头按钮（循环 0~9），下方「确认」。
## 键盘：数字键写入当前位并右移（第 4 位后停在末位），退格左移，回车 = 确认（这些键由 ClueDirector 转进来：type_key）。
## 当前位的数字用深底白字标出。set_locked(true) 后全部按钮停用、键盘也不响应（本季输错 3 次）。

signal confirmed(code: String)

const DIGITS := 4
const UP := "▲"
const DOWN := "▼"

var digits: Array[int] = [0, 0, 0, 0]
var cursor := 0
var locked := false

var _labels: Array[Label] = []
var _buttons: Array[Button] = []
var _confirm: Button


func _init() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER
	add_theme_constant_override("separation", 10)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	add_child(row)
	for i in DIGITS:
		row.add_child(_column(i))
	_confirm = Button.new()
	_confirm.custom_minimum_size = Vector2(96, 24)
	_confirm.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_confirm.focus_mode = Control.FOCUS_NONE
	_confirm.pressed.connect(confirm)
	add_child(_confirm)
	_buttons.append(_confirm)
	set_confirm_text("OK")
	_refresh()


func _column(i: int) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 2)
	col.add_child(_arrow(UP, i, 1))
	var l := Label.new()
	l.custom_minimum_size = Vector2(36, 34)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 24)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color("101418")
	l.add_theme_stylebox_override("normal", bg)
	col.add_child(l)
	_labels.append(l)
	col.add_child(_arrow(DOWN, i, -1))
	return col


func _arrow(text: String, i: int, d: int) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(36, 20)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(step.bind(i, d))
	_buttons.append(b)
	return b


func confirm_button() -> Button:
	return _confirm


func set_confirm_text(t: String) -> void:
	_confirm.text = t


## 第 i 位加 d（循环），并把光标移到这一位。
func step(i: int, d: int) -> void:
	if locked:
		return
	digits[i] = posmod(digits[i] + d, 10)
	cursor = i
	_refresh()


## 键盘：0~9 写入当前位并右移；退格左移；回车确认。认得的键返回 true。
func type_key(k: Key) -> bool:
	if locked:
		return false
	if k >= KEY_0 and k <= KEY_9:
		type_digit(int(k - KEY_0))
	elif k >= KEY_KP_0 and k <= KEY_KP_9:
		type_digit(int(k - KEY_KP_0))
	elif k == KEY_BACKSPACE:
		cursor = maxi(0, cursor - 1)
		_refresh()
	elif k == KEY_ENTER or k == KEY_KP_ENTER:
		confirm()
	else:
		return false
	return true


func type_digit(n: int) -> void:
	digits[cursor] = clampi(n, 0, 9)
	cursor = mini(cursor + 1, DIGITS - 1)
	_refresh()


func code() -> String:
	var s := ""
	for d in digits:
		s += str(d)
	return s


func set_code(c: String) -> void:
	for i in DIGITS:
		digits[i] = int(c[i]) if i < c.length() and c[i].is_valid_int() else 0
	_refresh()


func confirm() -> void:
	if not locked:
		confirmed.emit(code())


func reset() -> void:
	digits = [0, 0, 0, 0]
	cursor = 0
	_refresh()


func set_locked(on: bool) -> void:
	locked = on
	for b in _buttons:
		b.disabled = on


func _refresh() -> void:
	for i in DIGITS:
		_labels[i].text = str(digits[i])
		_labels[i].add_theme_color_override("font_color", Color("7fe0a0") if i == cursor else Color("4f8a64"))
