class_name EndAchievements
extends VBoxContainer
## 结算页底部的「新成就」列表（M6；放进 ModalOverlay 的内容槽，由 RunFlow 托管，只建一次、反复 render）。
## End-screen "new achievements" list (M6), hosted in the modal's content slot by RunFlow.
## 每条一行：「成就名 — 解锁 X、Y」。成就名悬停看达成条件；每个解锁物悬停看卡面（牌）或宏说明（CardTooltip，
## 固定在弹窗外侧）。没有奖励的成就只显示名字。render() 每次重建行（切语言重开结算页时也走这里）。
## One row per achievement: "Name - unlocks X, Y"; hover the name for its condition, each reward for its card face / macro text.

const WIDTH := 440.0

var _rows: Array[Control] = []


func _init() -> void:
	name = "EndAchievements"
	add_theme_constant_override("separation", 3)
	custom_minimum_size = Vector2(WIDTH, 0)


## ids：本局新达成的成就（成就表顺序）；空 = 清空。tip：主界面的 CardTooltip（可为 null，不挂悬停）。
## ids = newly earned achievement ids; empty clears the list. tip may be null (no hover).
func render(data: GameData, ids: PackedStringArray, tip: CardTooltip) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_rows = []
	if data == null or ids.is_empty():
		return
	add_child(HSeparator.new())
	var head := _label(UIStrings.t("end_ach_head", [ids.size()]))
	head.theme_type_variation = "HeaderLabel"
	add_child(head)
	for id in ids:
		var row := _row(data, id, tip)
		add_child(row)
		_rows.append(row)


## 各行的纯文本（冒烟测试用）。Plain text of each row (for smoke tests).
func lines() -> PackedStringArray:
	var out := PackedStringArray()
	for row in _rows:
		var parts := PackedStringArray()
		for c in row.get_children():
			parts.append((c as Label).text)
		out.append("".join(parts))
	return out


## 第 k 行的第 j 个可悬停标签（0 = 成就名，1.. = 解锁物；冒烟测试用）。
func hover_label(k: int, j: int) -> Label:
	if k < 0 or k >= _rows.size():
		return null
	var hs: Array = _rows[k].get_children().filter(func(c: Node) -> bool: return c.has_meta("tip"))
	return hs[j] if j >= 0 and j < hs.size() else null


func _row(data: GameData, id: String, tip: CardTooltip) -> HFlowContainer:
	var row := HFlowContainer.new()
	row.name = "Ach_" + id
	row.add_theme_constant_override("h_separation", 0)
	var l := UIStrings.lang
	var title := data.achievement_name(id, l)
	row.add_child(_hover(title, tip, {"title": title, "body": data.achievement_desc(id, l)}))
	var items := reward_items(data, id)
	if items.is_empty():
		return row
	row.add_child(_label(UIStrings.t("end_ach_unlocks")))
	for k in items.size():
		var sep := UIStrings.t("end_ach_sep") if k < items.size() - 1 else ""
		row.add_child(_hover(String(items[k][0]) + sep, tip, items[k][1]))
	return row


## 一条成就的奖励：[[显示名, tooltip payload], ...]（牌在前、宏在后，数据文件顺序）。
## Rewards of one achievement as [[label, tooltip payload], ...], cards first.
static func reward_items(data: GameData, id: String) -> Array:
	var r := Achievements.rewards(data, PackedStringArray([id]))
	var out: Array = []
	var l := UIStrings.lang
	for cid in r["cards"]:
		var ci := data.cards.index_of(cid)
		out.append([data.cards.name(ci, l), {"card": ci}])
	for mid in r["macros"]:
		var body := UIHelp.shared().macro(mid)
		out.append([data.macro_name(mid, l), {"title": data.macro_name(mid, l),
			"body": body if body != "" else data.macro_desc(mid, l)}])
	return out


func _hover(text: String, tip: CardTooltip, payload: Dictionary) -> Label:
	var lb := _label(text)
	lb.mouse_filter = Control.MOUSE_FILTER_STOP
	lb.mouse_default_cursor_shape = Control.CURSOR_HELP
	lb.add_theme_color_override("font_color", UIPalette.NAVY)
	lb.set_meta("tip", payload)
	if tip != null:
		tip.attach(lb, func() -> Dictionary: return payload)
	return lb


static func _label(text: String) -> Label:
	var lb := Label.new()
	lb.text = text
	lb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return lb
