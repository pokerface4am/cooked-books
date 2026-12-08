class_name DifficultyPicker
extends VBoxContainer
## 难度三选一（从 StartScreen 拆出来；档案位改造后开局界面不再选难度）：标题建档页（带每档一行说明）与
## 暂停菜单设置面板（只要名字，show_lines = false）共用。只管显示与读取，发 picked(id)（鼠标 / 键盘选中时）。
## Difficulty radio group (moved out of StartScreen): used by the title's new-career page (with a line per level)
## and by the pause-menu settings (names only). Emits picked(id) when the player selects one.
## 说明行的数字从 data/quotas.json 的 difficulty 表读（difficulty_line，与 RuleCompiler 同算法）。
##
## 严格档锁：strict_locked = true 时严格档不可选并标注解锁条件。灰盒阶段三档都开放（默认 false）。

signal picked(id: String)

## 已知难度的显示顺序；quotas.json 里多出来的难度排在后面（显示 id）。
const ORDER := ["loose", "standard", "strict"]
const LOCKABLE := "strict"
const NAME_WIDTH := 72.0

var strict_locked := false
var show_lines := true

var _group := ButtonGroup.new()
var _radios := {}         ## difficulty id → CheckBox
var _lines := {}          ## difficulty id → Label（说明）
var _data: GameData = null


func _init(with_lines: bool = true) -> void:
	name = "DifficultyPicker"
	show_lines = with_lines
	add_theme_constant_override("separation", 2)


## 按数据里的难度表建单选行（数据换了可再调，会重建）。focusable：单选框能否拿键盘焦点。
func setup(data: GameData, focusable: bool = false) -> void:
	_data = data
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_radios = {}
	_lines = {}
	for id in difficulty_ids(data):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		add_child(row)
		var cb := CheckBox.new()
		cb.name = "Diff_" + id
		cb.button_group = _group
		cb.focus_mode = Control.FOCUS_ALL if focusable else Control.FOCUS_NONE
		cb.custom_minimum_size = Vector2(NAME_WIDTH, 0)
		cb.toggled.connect(func(on: bool) -> void: if on: picked.emit(id))
		row.add_child(cb)
		_radios[id] = cb
		if show_lines:
			var l := Label.new()
			l.theme_type_variation = "SmallLabel"
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(l)
			_lines[id] = l
	retext()


## 切语言：名字与说明行按新语言重算；选中的不变。Language switch: rebuild names and lines.
func retext() -> void:
	if _data == null:
		return
	for id in _radios:
		(_radios[id] as CheckBox).text = UIStrings.difficulty_name(id)
		if _lines.has(id):
			(_lines[id] as Label).text = difficulty_line(_data, id)
	_apply_lock()


func set_strict_locked(on: bool) -> void:
	strict_locked = on
	_apply_lock()


## 选中某档（不发 picked）；不存在或被锁时退回 fallback（再不行选第一档）。
## Select a level without emitting picked; falls back when missing or locked.
func select(id: String, fallback: String = "standard") -> void:
	for want in [id, fallback]:
		if _radios.has(want) and not (_radios[want] as CheckBox).disabled:
			(_radios[want] as CheckBox).set_pressed_no_signal(true)
			_unpress_others(want)
			return
	for k in _radios:
		if not (_radios[k] as CheckBox).disabled:
			(_radios[k] as CheckBox).set_pressed_no_signal(true)
			_unpress_others(k)
			return


func selected_difficulty() -> String:
	for id in _radios:
		if (_radios[id] as CheckBox).button_pressed:
			return id
	return ""


func radio(id: String) -> CheckBox:
	return _radios.get(id) as CheckBox


func radios() -> Array:
	return _radios.values()


func line_text(id: String) -> String:
	return (_lines[id] as Label).text if _lines.has(id) else ""


# ---------------- 纯函数 ----------------

## 数据里有的难度，按 ORDER 排，未知的排后面。
static func difficulty_ids(data: GameData) -> PackedStringArray:
	var out := PackedStringArray()
	for id in ORDER:
		if data.difficulty.has(id):
			out.append(id)
	var extra: Array = data.difficulty.keys().filter(func(k: Variant) -> bool: return not ORDER.has(String(k)))
	extra.sort()
	for k in extra:
		out.append(String(k))
	return out


## 每档一行：阈值、假账嫌疑倍率、审计季阈值倍率（括号里是审计季实际阈值，与 RuleCompiler 同算法）、目标倍率。
static func difficulty_line(data: GameData, id: String) -> String:
	var d: Dictionary = data.difficulty.get(id, {})
	if d.is_empty():
		return ""
	var thr := int(d["thr"])
	return UIStrings.t("start_diff_line", [thr, _num(float(d["fake_mul"])), _num(float(d["audit_mul"])),
		roundi(float(thr) * float(d["audit_mul"])), _num(float(d.get("quota_mul", 1.0)))])


static func _num(x: float) -> String:
	return String.num(x, 2)


## set_pressed_no_signal 不走 ButtonGroup 的互斥，自己把别的放开。no_signal bypasses the group, so unpress the rest.
func _unpress_others(keep: String) -> void:
	for k in _radios:
		if k != keep:
			(_radios[k] as CheckBox).set_pressed_no_signal(false)


func _apply_lock() -> void:
	if not _radios.has(LOCKABLE):
		return
	var cb: CheckBox = _radios[LOCKABLE]
	cb.disabled = strict_locked
	cb.text = UIStrings.difficulty_name(LOCKABLE) + (UIStrings.t("start_locked") if strict_locked else "")
	if strict_locked and cb.button_pressed:
		select("standard")
