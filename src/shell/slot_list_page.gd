class_name SlotListPage
extends VBoxContainer
## 标题「继续」→ 选档页（设计文档 11.0）：三行，每行一个大按钮写
## 「档案 N · 难度 · 第 X 个周期 · 上局：通关 / 出局 / 进行中 · 最后游玩日期」（空位灰显「档案 N · 空」），
## 右边「删除」（Shell 弹二次确认）；底部「返回」。只发信号，进档 / 删档由 Shell（ShellSlots）做。
## Continue page: one row per slot (summary button + Delete), Back. Signals only; the Shell does the work.
## 第 X 个周期：有进行中的局时 = 打完的周期数 + 1（正在打的那个），否则 = 打完的周期数（至少 1）。
## Cycle X: finished cycles + 1 while a run is in progress, else finished cycles (at least 1).

signal slot_pressed(slot: int)
signal delete_pressed(slot: int)
signal back_pressed

const ROW_WIDTH := 440.0

var _rows := {}      ## 档案位号 → Button（摘要）
var _deletes := {}   ## 档案位号 → Button（删除）
var _summaries := []
var _back: Button


func _init() -> void:
	name = "SlotListPage"
	add_theme_constant_override("separation", 4)
	for n in range(1, SlotStore.COUNT + 1):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		add_child(row)
		var b := ShellWindow.button("", ROW_WIDTH)
		b.name = "Row_%d" % n
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(func() -> void: slot_pressed.emit(n))
		row.add_child(b)
		var d := UIStrings.keyed(ShellWindow.button("", 64.0), "btn_slot_delete") as Button
		d.name = "Delete_%d" % n
		d.pressed.connect(func() -> void: delete_pressed.emit(n))
		row.add_child(d)
		_rows[n] = b
		_deletes[n] = d
	var bottom := HBoxContainer.new()
	bottom.alignment = BoxContainer.ALIGNMENT_END
	add_child(bottom)
	_back = UIStrings.keyed(ShellWindow.button("", 80.0, true), "btn_back") as Button
	_back.pressed.connect(func() -> void: back_pressed.emit())
	bottom.add_child(_back)


## 填三行（SlotStore.summary 的结果，按档案位号排）。Fill the rows from SlotStore.summary results.
func fill(summaries: Array) -> void:
	_summaries = summaries.duplicate(true)
	for s in _summaries:
		var n := int(s["slot"])
		if not _rows.has(n):
			continue
		var used := bool(s["used"])
		(_rows[n] as Button).disabled = not used
		(_deletes[n] as Button).disabled = not used
	retext()


func retext() -> void:
	UIStrings.retext_tree(self)
	for s in _summaries:
		if _rows.has(int(s["slot"])):
			(_rows[int(s["slot"])] as Button).text = row_text(s)


## 键盘顺序：逐行（摘要 → 删除），最后「返回」；灰的按钮由 chain_focus 跳过。
func focus_order() -> Array:
	var order: Array = []
	for n in _rows:
		order.append_array([_rows[n], _deletes[n]])
	order.append(_back)
	return order


## 第一个可进的行（焦点默认放这里）；都空则「返回」。First enabled row, else Back.
func first_focus() -> Button:
	for n in _rows:
		if not (_rows[n] as Button).disabled:
			return _rows[n]
	return _back


## 一行摘要文字。One row's text.
static func row_text(s: Dictionary) -> String:
	var n := int(s["slot"])
	if not bool(s["used"]):
		return UIStrings.t("slot_empty", [n])
	var live := bool(s["live"])
	var cycles := int(s["cycles"])
	var cycle := maxi(1, cycles + (1 if live else 0))
	var last := "slot_result_none"
	if live:
		last = "slot_result_live"
	elif String(s["last_result"]) != "":
		last = "slot_result_" + String(s["last_result"])
	var date := String(s["last_played"])
	var done := UIStrings.t("slot_row_done") if String(s.get("career_done", "")) != "" else ""
	return UIStrings.t("slot_row", [n, UIStrings.difficulty_name(String(s["difficulty"])), cycle,
		UIStrings.t(last), date if date != "" else UIStrings.t("slot_date_none")]) + done


func row_button(n: int) -> Button:
	return _rows.get(n) as Button


func delete_button(n: int) -> Button:
	return _deletes.get(n) as Button


func back_button() -> Button:
	return _back
