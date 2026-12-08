class_name SettingsPanel
extends Control
## 设置面板（标题与暂停菜单共用）：遮罩 + 居中窗口，左右两栏：
##   左：显示（全屏 / 垂直同步 / 扫描线 / 低清模式）· 玩法（快速重算、重新显示新手提示）· 语言（中文 / English，即时生效）
##   「重新显示新手提示」（M7）勾上 = guide_done 置回 false（发 changed("guide_done", false)），与字段值相反。
##   "Show beginner tips again" (M7) is the inverse of UISettings.guide_done.
##   右：声音（主 / 音乐 / 音效 / 环境，0~100）· 操作（鼠标灵敏度 0.2~3.0）
##   左下「难度（本档案）」：只在对局中、档案位的局里显示（Shell 调 show_difficulty）；三选一，选了发
##   changed("difficulty", id)（不是 UISettings 的字段，Shell 交给 ShellSlots），下面写「改动从下一季开始生效」
##   与待生效的那档。标题态的设置里不显示。
##   Difficulty (this career): shown only in a slot run; emits changed("difficulty", id), applied next quarter.
## 只发 changed(key, value)（key = UISettings 的字段名，value 已是该字段的类型：bool / int / float / String），
## 存盘与应用由 Shell 经 GameController 做；sync() 把当前设置同步到控件（不发信号）。「关闭」或 Esc → closed。

signal changed(key: String, value: Variant)
signal closed

const COL_WIDTH := 250.0
const SLIDER_WIDTH := 120.0
## 复选框：[字段名, 字符串键]
const DISPLAY_CHECKS := [["fullscreen", "settings_fullscreen"], ["vsync", "settings_vsync"],
	["scanlines", "settings_scanlines"], ["lowres", "settings_lowres"]]
const VOLUMES := [["volume_master", "settings_vol_master"], ["volume_music", "settings_vol_music"],
	["volume_sfx", "settings_vol_sfx"], ["volume_ambience", "settings_vol_ambience"]]
const SENS := "mouse_sensitivity"

var _checks := {}    ## 字段名 → CheckBox
var _sliders := {}   ## 字段名 → HSlider
var _values := {}    ## 字段名 → Label（滑杆右边的数值）
var _langs := {}     ## "zh" / "en" → CheckBox
var _guide: CheckBox ## 重新显示新手提示（= not guide_done）/ show tips again
var _diff_box: VBoxContainer
var _diff: DifficultyPicker
var _diff_pending: Label
var _pending_id := ""
var _close: Button
var _win: ShellWindow


func _init() -> void:
	name = "SettingsPanel"
	ShellWindow.full_rect(self)
	visible = false
	add_child(ShellWindow.dim(0.35))
	_win = ShellWindow.new()
	_win.set_title_key("settings_head")
	ShellWindow.center(self, _win)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 16)
	_win.body.add_child(cols)
	_build_left(_column(cols))
	_build_right(_column(cols))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	_win.body.add_child(row)
	_close = UIStrings.keyed(ShellWindow.button("", 80.0, true), "btn_close_panel") as Button
	_close.pressed.connect(close)
	row.add_child(_close)


func _column(parent: Control) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.custom_minimum_size = Vector2(COL_WIDTH, 0)
	v.add_theme_constant_override("separation", 2)
	parent.add_child(v)
	return v


func _build_left(col: VBoxContainer) -> void:
	col.add_child(_header("settings_display"))
	for item in DISPLAY_CHECKS:
		_add_check(col, item[0], item[1])
	col.add_child(_header("settings_gameplay"))
	_add_check(col, "fast_recalc", "settings_fast_recalc")
	_guide = ShellWindow.focusable(CheckBox.new()) as CheckBox
	_guide.name = "Check_guide_again"
	UIStrings.keyed(_guide, "settings_guide_again")
	_guide.toggled.connect(func(on: bool) -> void: changed.emit("guide_done", not on))
	col.add_child(_guide)
	col.add_child(_header("settings_language"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	col.add_child(row)
	var group := ButtonGroup.new()
	for id in UISettings.LANGUAGES:
		var cb := ShellWindow.focusable(CheckBox.new()) as CheckBox
		cb.name = "Lang_" + id
		cb.button_group = group
		UIStrings.keyed(cb, "settings_lang_" + id)
		cb.toggled.connect(func(on: bool) -> void: if on: changed.emit("language", id))
		row.add_child(cb)
		_langs[id] = cb
	_build_difficulty(col)


func _build_difficulty(col: VBoxContainer) -> void:
	_diff_box = VBoxContainer.new()
	_diff_box.name = "DifficultyBox"
	_diff_box.add_theme_constant_override("separation", 2)
	_diff_box.visible = false
	col.add_child(_diff_box)
	_diff_box.add_child(_header("settings_difficulty"))
	_diff = DifficultyPicker.new(false)
	_diff.picked.connect(func(id: String) -> void: changed.emit("difficulty", id))
	_diff_box.add_child(_diff)
	_diff_box.add_child(UIStrings.keyed(ShellWindow.note(""), "settings_diff_note"))
	_diff_pending = ShellWindow.note("")
	_diff_pending.name = "DiffPending"
	_diff_box.add_child(_diff_pending)


func _build_right(col: VBoxContainer) -> void:
	col.add_child(_header("settings_sound"))
	for item in VOLUMES:
		_add_slider(col, item[0], item[1], 0.0, 100.0, 1.0)
	col.add_child(UIStrings.keyed(ShellWindow.note(""), "settings_sound_note"))
	col.add_child(_header("settings_controls"))
	_add_slider(col, SENS, "settings_sensitivity", UISettings.SENS_MIN, UISettings.SENS_MAX, 0.1)


func _add_check(col: VBoxContainer, key: String, text_key: String) -> void:
	var cb := ShellWindow.focusable(CheckBox.new()) as CheckBox
	cb.name = "Check_" + key
	UIStrings.keyed(cb, text_key)
	cb.toggled.connect(func(on: bool) -> void: changed.emit(key, on))
	col.add_child(cb)
	_checks[key] = cb


func _add_slider(col: VBoxContainer, key: String, text_key: String, lo: float, hi: float, step: float) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	col.add_child(row)
	var name_label := Label.new()
	UIStrings.keyed(name_label, text_key)
	name_label.custom_minimum_size = Vector2(72, 0)
	row.add_child(name_label)
	var s := ShellWindow.focusable(HSlider.new()) as HSlider
	s.name = "Slider_" + key
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(SLIDER_WIDTH, 18)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.value_changed.connect(_on_slider.bind(key))
	row.add_child(s)
	var v := Label.new()
	v.custom_minimum_size = Vector2(36, 0)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(v)
	_sliders[key] = s
	_values[key] = v


func _on_slider(value: float, key: String) -> void:
	_show_value(key, value)
	if key == SENS:
		changed.emit(key, snappedf(value, 0.1))
	else:
		changed.emit(key, roundi(value))


func _show_value(key: String, value: float) -> void:
	var l: Label = _values[key]
	l.text = UIStrings.t("settings_sens_value", [String.num(value, 1)]) if key == SENS else str(roundi(value))


## 打开：先同步当前设置，焦点放在第一个复选框。难度一节默认藏起来（Shell 在对局里再调 show_difficulty）。
func open(s: UISettings) -> void:
	sync(s)
	_diff_box.visible = false
	visible = true
	_chain()
	refocus()


## 「难度（本档案）」一节：on = 显示；current = 档案位难度（预选）；pending = 本局待生效的那档（"" = 没有）。
## The career difficulty section: on/off, current selection, and the pending level ("" = none).
func show_difficulty(on: bool, data: GameData, current: String, pending: String) -> void:
	_diff_box.visible = on and data != null
	if not _diff_box.visible:
		_chain()
		return
	if _diff.radios().is_empty():
		_diff.setup(data, true)
	_diff.select(current)
	_pending_id = pending
	_show_pending()
	_chain()


func _show_pending() -> void:
	var on := _pending_id != ""
	_diff_pending.text = UIStrings.t("settings_diff_pending", [UIStrings.difficulty_name(_pending_id)]) if on else ""
	_diff_pending.visible = on


func _chain() -> void:
	var order: Array = []
	for item in DISPLAY_CHECKS:
		order.append(_checks[item[0]])
	order.append_array([_checks["fast_recalc"], _guide])
	order.append_array([_langs["zh"], _langs["en"]])
	if _diff_box.visible:
		order.append_array(_diff.radios())
	for item in VOLUMES:
		order.append(_sliders[item[0]])
	order.append_array([_sliders[SENS], _close])
	ShellWindow.chain_focus(order)


## 切语言（面板自己开着时就会发生）：按键重设全部文字；滑杆数值标签按新格式重写。
func retext() -> void:
	UIStrings.retext_tree(self)
	_diff.retext()
	_show_pending()
	for key in _sliders:
		_show_value(key, (_sliders[key] as HSlider).value)


static func _header(key: String) -> Label:
	return UIStrings.keyed(ShellWindow.header(""), key) as Label


func refocus() -> void:
	if is_visible_in_tree():
		(_checks["fullscreen"] as Control).grab_focus()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


## 设置 → 控件（不发 changed）。
func sync(s: UISettings) -> void:
	for key in _checks:
		(_checks[key] as CheckBox).set_pressed_no_signal(bool(s.get(key)))
	for key in _sliders:
		var v := float(s.get(key))
		(_sliders[key] as HSlider).set_value_no_signal(v)
		_show_value(key, v)
	for id in _langs:
		(_langs[id] as CheckBox).set_pressed_no_signal(id == s.language)
	_guide.set_pressed_no_signal(not s.guide_done)


## 面板改了一项 → 写回 GameController（Shell 接 changed 时调；M6 从 Shell 挪来，Shell 已到 400 行上限）：
## 低清 / 扫描线 / 快速重算 / 语言走 GameController 现有的 setter，其余直接改字段再统一存盘应用。
## Apply one changed setting to the GameController (setters for the special ones, plain field + apply otherwise).
static func apply_to(game: GameController, key: String, value: Variant) -> void:
	match key:
		"scanlines":
			game.set_scanlines(bool(value))
		"lowres":
			game.set_lowres(bool(value))
		"fast_recalc":
			game.set_fast_recalc(bool(value))
		"language":
			game.set_language(String(value))
		"guide_done":
			game.settings.set_guide_done(bool(value))
			game.apply_settings()
		_:
			if not (key in game.settings):
				push_warning("Shell：未知设置项 " + key)
				return
			game.settings.set(key, value)
			game.apply_settings()


# ---------------- 测试 / 截图用 ----------------

func checkbox(key: String) -> CheckBox:
	return _checks.get(key) as CheckBox


func slider(key: String) -> HSlider:
	return _sliders.get(key) as HSlider


func guide_box() -> CheckBox:
	return _guide


func language_box(id: String) -> CheckBox:
	return _langs.get(id) as CheckBox


func difficulty_picker() -> DifficultyPicker:
	return _diff


func difficulty_shown() -> bool:
	return _diff_box.visible


func difficulty_pending_text() -> String:
	return _diff_pending.text if _diff_pending.visible else ""


func value_text(key: String) -> String:
	return (_values[key] as Label).text if _values.has(key) else ""
