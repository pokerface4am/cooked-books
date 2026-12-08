class_name SlotNewPage
extends VBoxContainer
## 标题「新游戏」→ 建档页（设计文档 11.0：新游戏 = 新建档案位，选难度一次）：
##   档案位三选一（空位可选；已占用的灰显）· 难度三选一（DifficultyPicker，每档一行说明）· 一行提示 ·「开始」「返回」。
## New-career page: pick an empty slot (used ones are greyed), pick a difficulty, Start / Back.
## 三位全满时 Shell 不会打开本页（先弹提示让玩家去「继续」里删）。只发信号，建档 / 开局由 Shell（ShellSlots）做。

signal start_pressed(slot: int, difficulty: String)
signal back_pressed

const WIDTH := 480.0

var _group := ButtonGroup.new()
var _slots := {}   ## 档案位号 → CheckBox
var _picker: DifficultyPicker
var _start: Button
var _back: Button


func _init() -> void:
	name = "SlotNewPage"
	add_theme_constant_override("separation", 6)
	custom_minimum_size = Vector2(WIDTH, 0)
	add_child(UIStrings.keyed(ShellWindow.header(""), "slot_head_slot"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	add_child(row)
	for n in range(1, SlotStore.COUNT + 1):
		var cb := ShellWindow.focusable(CheckBox.new()) as CheckBox
		cb.name = "Slot_%d" % n
		cb.button_group = _group
		row.add_child(cb)
		_slots[n] = cb
	add_child(UIStrings.keyed(ShellWindow.header(""), "start_difficulty"))
	_picker = DifficultyPicker.new(true)
	add_child(_picker)
	var hint := UIStrings.keyed(ShellWindow.note(""), "slot_new_hint") as Label
	hint.custom_minimum_size = Vector2(WIDTH, 0)
	add_child(hint)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 6)
	add_child(buttons)
	_start = UIStrings.keyed(ShellWindow.button(""), "btn_start") as Button
	_start.pressed.connect(submit)
	buttons.add_child(_start)
	_back = UIStrings.keyed(ShellWindow.button("", 80.0, true), "btn_back") as Button
	_back.pressed.connect(func() -> void: back_pressed.emit())
	buttons.add_child(_back)


## 难度单选按数据建（数据加载成功后调一次）。Build the difficulty radios from the data.
func setup(data: GameData) -> void:
	_picker.setup(data, true)


## 打开前：used[n-1] = 第 n 位已占用；预选第一个空位与 difficulty。Prepare: grey used slots, preselect.
func prepare(used: Array, difficulty: String) -> void:
	var first := 0
	for n in _slots:
		var cb: CheckBox = _slots[n]
		var busy := bool(used[n - 1]) if n - 1 < used.size() else false
		cb.disabled = busy
		cb.set_meta("used", busy)
		cb.set_pressed_no_signal(false)
		if not busy and first == 0:
			first = n
	if first > 0:
		(_slots[first] as CheckBox).set_pressed_no_signal(true)
	_picker.select(difficulty)
	_retext_slots()
	_start.disabled = first == 0


## 键盘顺序：档案位 → 难度 → 开始 → 返回。Focus order for keyboard navigation.
func focus_order() -> Array:
	var order: Array = _slots.values()
	order.append_array(_picker.radios())
	order.append_array([_start, _back])
	return order


func retext() -> void:
	UIStrings.retext_tree(self)
	_picker.retext()
	_retext_slots()


func _retext_slots() -> void:
	for n in _slots:
		var cb: CheckBox = _slots[n]
		cb.text = UIStrings.t("slot_used" if bool(cb.get_meta("used", false)) else "slot_empty", [n])


## 「开始」：没有可选的空位时什么都不做。Start; ignored when no empty slot is selected.
func submit() -> void:
	var n := selected_slot()
	if n > 0 and visible:
		start_pressed.emit(n, _picker.selected_difficulty())


func selected_slot() -> int:
	for n in _slots:
		var cb: CheckBox = _slots[n]
		if cb.button_pressed and not cb.disabled:
			return n
	return 0


func slot_box(n: int) -> CheckBox:
	return _slots.get(n) as CheckBox


func picker() -> DifficultyPicker:
	return _picker


func start_button() -> Button:
	return _start


func back_button() -> Button:
	return _back
