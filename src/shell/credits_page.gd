class_name CreditsPage
extends VBoxContainer
## 标题「致谢」→ 致谢 / 许可证页（M7）：标题窗口的一个子页（同建档页 / 选档页，Esc 与「返回」回菜单）。
## 内容来自 data/credits.json（tools/gen_credits.gd 扫描许可证文件生成）：每条一块——名字、作者 · 许可证、网址、
## 文件位置，和一个「许可证全文 ▸」开关（展开一个只读文本框；OFL / MIT 要求随游戏分发全文）。
## 列表可滚动；底部固定一行「本游戏不含 AI 生成的可见美术素材」与「返回」。
## Credits / licenses sub-page of the title window, read from data/credits.json; each entry can expand its full
## license text. Bottom line: "no AI-generated visible art". Esc / Back returns to the menu.
## 条目的 name / author / license / files_hint 可以是字符串或 {zh, en}（UIStrings.pick）。读失败 / 条目不合法：
## 列表里显示一行错误、跳过坏条目并 push_warning，页面照常能开能关。
## 宽度固定（PAGE_SIZE），所有文字自动换行，英文长句不会把窗口撑宽。Fixed width; every text wraps.

signal back_pressed

const PATH := "res://data/credits.json"
const PAGE_SIZE := Vector2(560, 290)
const TEXT_HEIGHT := 180.0   ## 展开的许可证全文框高度 / height of an expanded license text box
const REQUIRED := ["name", "author", "license"]

## 清单文件（冒烟测试可改）。Credits file (tests may point it elsewhere).
var path := PATH

var _scroll: ScrollContainer
var _list: VBoxContainer
var _back: Button
var _entries: Array = []
var _errors := PackedStringArray()
var _loaded := false
var _toggles: Array[Button] = []
var _open := {}   ## 条目下标 → true：全文展开着（切语言重建时保留）/ expanded entries, kept across rebuilds


func _init() -> void:
	name = "CreditsPage"
	add_theme_constant_override("separation", 4)
	var intro := UIStrings.keyed(ShellWindow.note(""), "credits_intro") as Label
	intro.custom_minimum_size = Vector2(PAGE_SIZE.x, 0)
	add_child(intro)
	_scroll = ScrollContainer.new()
	_scroll.name = "CreditsScroll"
	_scroll.custom_minimum_size = PAGE_SIZE
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_list = VBoxContainer.new()
	_list.name = "CreditsList"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	_scroll.add_child(_list)
	var ai := UIStrings.keyed(ShellWindow.note(""), "credits_no_ai") as Label
	ai.name = "NoAiNote"
	ai.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ai.custom_minimum_size = Vector2(PAGE_SIZE.x, 0)
	add_child(ai)
	var bottom := HBoxContainer.new()
	bottom.alignment = BoxContainer.ALIGNMENT_END
	add_child(bottom)
	_back = UIStrings.keyed(ShellWindow.button("", 80.0, true), "btn_back") as Button
	_back.pressed.connect(func() -> void: back_pressed.emit())
	bottom.add_child(_back)


## 打开前调：第一次时读清单，然后按当前语言重建列表、滚回顶部。Load once, rebuild, scroll to top.
func prepare() -> void:
	if not _loaded:
		var r := load_entries(path)
		_entries = r["items"]
		_errors = r["errors"]
		for e in _errors:
			push_warning("CreditsPage：" + e)
		_loaded = true
	_rebuild()
	_scroll.scroll_vertical = 0


## 读清单：{items: 合法条目, errors: 问题描述}。文件读不出 / 不是数组 → items 为空。Read and validate the list.
static func load_entries(p: String) -> Dictionary:
	var errors := PackedStringArray()
	var items := []
	if not FileAccess.file_exists(p):
		errors.append("文件不存在 / file missing: " + p)
		return {"items": items, "errors": errors}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (data is Array):
		errors.append("不是 JSON 数组 / not a JSON array: " + p)
		return {"items": items, "errors": errors}
	for i in (data as Array).size():
		var e: Variant = data[i]
		var bad := not (e is Dictionary)
		if not bad:
			for k in REQUIRED:
				bad = bad or text_of((e as Dictionary).get(k)) == ""
		if bad:
			errors.append("第 %d 条缺 name / author / license / entry %d is incomplete" % [i, i])
		else:
			items.append(e)
	return {"items": items, "errors": errors}


## 字符串或 {zh, en} → 当前语言文字；其它类型 → ""。String or {zh, en} to display text.
static func text_of(v: Variant) -> String:
	if v is Dictionary:
		return UIStrings.pick(v)
	return String(v).strip_edges() if v is String else ""


func _rebuild() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_toggles.clear()
	for e in _errors:
		_list.add_child(_wrap(ShellWindow.note(UIStrings.t("credits_load_error", [e]))))
	for i in _entries.size():
		_list.add_child(_entry_box(_entries[i], i))
	ShellWindow.chain_focus(focus_order())


func _entry_box(e: Dictionary, i: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "Entry_%d" % i
	box.add_theme_constant_override("separation", 1)
	box.add_child(_wrap(ShellWindow.header(text_of(e.get("name")))))
	var by := UIStrings.t("credits_by", [text_of(e.get("author"))])
	box.add_child(_wrap(ShellWindow.note(by + "  ·  " + UIStrings.t("credits_license", [text_of(e.get("license"))]))))
	for line in [text_of(e.get("url")), _files_line(e)]:
		if line != "":
			box.add_child(_wrap(ShellWindow.note(line)))
	var full := text_of(e.get("text"))
	if full != "":
		_add_full_text(box, full, i)
	return box


func _files_line(e: Dictionary) -> String:
	var f := text_of(e.get("files_hint"))
	return UIStrings.t("credits_files", [f]) if f != "" else ""


## 「许可证全文」开关 + 只读文本框（TextEdit：长文本自己滚动、按行虚拟化，九万字的引擎第三方清单也不卡）。
func _add_full_text(box: VBoxContainer, full: String, i: int) -> void:
	var row := HBoxContainer.new()
	box.add_child(row)
	var t := ShellWindow.button("", 120.0)
	t.name = "Toggle_%d" % i
	t.toggle_mode = true
	row.add_child(t)
	_toggles.append(t)
	var te := TextEdit.new()
	te.name = "LicenseText_%d" % i
	te.text = full
	te.editable = false
	te.focus_mode = Control.FOCUS_NONE
	te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	te.custom_minimum_size = Vector2(0, TEXT_HEIGHT)
	te.add_theme_stylebox_override("read_only", UIPalette.box(UIPalette.WHITE, UIPalette.SHADOW, 1, 3))
	te.add_theme_color_override("font_readonly_color", UIPalette.INK)
	box.add_child(te)
	var show_it := func(on: bool) -> void:
		te.visible = on
		t.text = UIStrings.t("credits_text_hide" if on else "credits_text_show")
		if on:
			_open[i] = true
		else:
			_open.erase(i)
	t.toggled.connect(show_it)
	t.set_pressed_no_signal(_open.has(i))
	show_it.call(_open.has(i))


static func _wrap(l: Label) -> Label:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## 焦点顺序：各条的全文开关，最后「返回」。Focus order: the toggles, then Back.
func focus_order() -> Array:
	var order: Array = []
	order.append_array(_toggles)
	order.append(_back)
	return order


## 打开时的默认焦点：「返回」（回车即回菜单）。Default focus: Back.
func first_focus() -> Button:
	return _back


## 切语言：静态文字按键重设，列表按新语言重建（展开状态保留）。Language switch: rebuild in the new language.
func retext() -> void:
	UIStrings.retext_tree(self)
	if _loaded:
		_rebuild()


# ---------------- 测试 / 截图用 ----------------

func entries() -> Array:
	return _entries


func load_errors() -> PackedStringArray:
	return _errors


func back_button() -> Button:
	return _back


func toggle(i: int) -> Button:
	return _toggles[i] if i >= 0 and i < _toggles.size() else null


func scroll() -> ScrollContainer:
	return _scroll
