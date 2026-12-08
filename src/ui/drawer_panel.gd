class_name DrawerPanel
extends PanelContainer
## 右栏「抽屉（n/2）」面板（2026-10-17 道具系统；SideView.mount_drawer 挂在「来件」下方，GameController 建）。
## Right-column item drawer (n/2), mounted under the inbox. Display + the use flow; rules live in RunItems.
##   一行：标题 + 两格按钮（道具名，空格「（空）」；整块固定一行高，不把右栏撑高）；悬停 → 详情面板（道具说明）。
##   点一下 → 确认框「使用 X？」三个按钮「使用 / 丢弃 / 取消」（正文 = 道具说明；现在用不了时多一行原因）：
##     使用：用不了（RunItems.use_error / 没有可选目标）→ toast 原因、不消耗；能用 → 需要选目标的（修正液选格、
##       钥匙选弃牌）再开 ModalOverlay 列表 → RunItems.use → 提交（state_committed，外壳存档）→ sfx("shop_pick")
##       → 反馈（toast；旧计算器弹预览 5 秒）→ GameController.item_used(id)（StoryRunner tick 带道具事件）。
##     丢弃（任何阶段，局终除外；抽屉满了拾取不了时靠它腾格）：core 没有丢弃命令，这里 clone 后从 items 删掉
##       （同 Run 命令「不改入参」的约定）→ apply 提交 → sfx("ui_back") → toast「扔掉了 X」。不发 item_used。
##   碎纸机：证据从 GameController.evidence_fn 取（档案位并集），用后调 destroy_evidence_fn(编号)（RoomSync 删档案位 / 房间里的那份）。
##   apply(r)：把一条道具命令的结果提交进控制器（3D 拾取也走这里，RoomSync 调）。
## 弹窗 tag：item_use（确认）/ item_choose（选目标）/ item_calc（预览）；切语言时前两个按同一入口重开，预览直接关。

const CALC_SECONDS := 5.0
const LIST_WIDTH := 420.0

var _c: GameController = null
var _state: RunState = null
var _title: Label
var _slots: Array[Button] = []
var _list: VBoxContainer     ## 选目标弹窗的内容（托管给 ModalOverlay）
var _pending := ""           ## 正在确认 / 选目标的道具 id（切语言重开用）
var _calc_id := 0


func _init() -> void:
	name = "DrawerPanel"
	var row := HBoxContainer.new()
	row.name = "Row"
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	_title = Label.new()
	_title.theme_type_variation = "HeaderLabel"
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_title)
	for k in RunItems.DRAWER_CAP:
		var b := Button.new()
		b.name = "Slot%d" % k
		b.focus_mode = Control.FOCUS_NONE
		b.clip_text = true
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(60, 0)
		b.pressed.connect(press_slot.bind(k))
		row.add_child(b)
		_slots.append(b)
	_list = VBoxContainer.new()
	_list.name = "ItemChoices"
	_list.add_theme_constant_override("separation", 4)
	_list.custom_minimum_size = Vector2(LIST_WIDTH, 0)
	retext()


## 选目标列表第一次打开弹窗时才交给 ModalOverlay 托管；一次没开过就随本面板一起释放。
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_list) and _list.get_parent() == null:
		_list.free()


func setup(c: GameController) -> void:
	_c = c
	c.language_changed.connect(func(_l: String) -> void: retext())
	c.modal_reopen["item_use"] = func() -> void: _ask(_pending)
	c.modal_reopen["item_choose"] = func() -> void: _open_choice(_pending)


func set_detail(d: DetailPanel) -> void:
	d.attach(self, func() -> Dictionary:
		return {"title": UIStrings.t("drawer_tip_title"), "body": UIStrings.t("drawer_tip_body")})
	for k in _slots.size():
		d.attach(_slots[k], _slot_tip.bind(k))


func render(s: RunState) -> void:
	_state = s
	retext()


func retext() -> void:
	var items := _state.items if _state != null else PackedStringArray()
	_title.text = UIStrings.t("drawer_title", [items.size(), RunItems.DRAWER_CAP])
	for k in _slots.size():
		var has := k < items.size()
		_slots[k].text = Items.shared().item_name(items[k], UIStrings.lang) if has else UIStrings.t("drawer_slot_empty")
		_slots[k].disabled = not has or _state.phase == RunState.Phase.END
		_slots[k].set_meta("item_id", items[k] if has else "")


func slot_button(k: int) -> Button:
	return _slots[k] if k >= 0 and k < _slots.size() else null


## 当前选目标弹窗里的选项按钮（冒烟测试点真按钮用）。
func choice_buttons() -> Array:
	return _list.get_children().filter(func(n: Node) -> bool: return n is Button and not n.is_queued_for_deletion())


# ======================== 使用流程 ========================

## 点第 k 格（见文件头）。
func press_slot(k: int) -> void:
	var s := _c.state if _c != null else null
	if s == null or k >= s.items.size() or _c.modal().is_open() or _c.is_animating():
		return
	var id := s.items[k]
	_c.sfx.emit("ui_click")
	_ask(id)


## 用不了的原因（"" = 能用）：需要选目标的道具先看有没有可选的。
func _precheck(s: RunState, id: String) -> String:
	match RunItems.arg_kind(id):
		"cell":
			var why := RunItems.use_error(s, id, -1)
			if why == RunItems.ERR["bad_cell"]:
				why = "" if not RunItems.old_cells(s).is_empty() else RunItems.ERR["bad_cell"]
			return why
		"discard":
			var why := RunItems.use_error(s, id, -1)
			if why == RunItems.ERR["no_discard"]:
				why = "" if not s.discard.is_empty() else RunItems.ERR["no_discard"]
			return why
	return RunItems.use_error(s, id, -1, _evidence())


func _ask(id: String) -> void:
	if _c.state == null or not _c.state.items.has(id):
		return
	_pending = id
	var db := Items.shared()
	var body := db.desc(id, UIStrings.lang)
	var why := _precheck(_c.state, id)
	if why != "":
		body += "

" + UIStrings.t("item_use_blocked", [error_text(why)])
	_c.modal().open("item_use", UIStrings.t("item_use_title", [db.item_name(id, UIStrings.lang)]), body,
		[[UIStrings.t("btn_item_use"), _confirm.bind(id)], [UIStrings.t("btn_item_discard"), discard.bind(id)],
		[UIStrings.t("btn_cancel"), Callable()]], 0, 2)


## 「使用」：现在用不了 → toast 原因、不消耗；否则直接用或先选目标。
func _confirm(id: String) -> void:
	var s := _c.state
	if s == null or not s.items.has(id):
		return
	var why := _precheck(s, id)
	if why != "":
		_c.sfx.emit("ui_back")
		_c.toast(error_text(why))
		return
	if RunItems.arg_kind(id) == "":
		_apply_use(id, -1)
	else:
		_open_choice(id)


## 选目标：修正液 = 能拿回的格，钥匙 = 弃牌堆（逐张）。点一项即使用。
func _open_choice(id: String) -> void:
	var s := _c.state
	if s == null or not s.items.has(id):
		return
	_pending = id
	for n in _list.get_children():
		_list.remove_child(n)
		n.queue_free()
	var db := s.data.cards
	var cell_mode := RunItems.arg_kind(id) == "cell"
	var opts: Array = []
	if cell_mode:
		for cell in RunItems.old_cells(s):
			opts.append([UIStrings.t("item_cell_line", [UIStrings.cell_name(cell), db.name(s.board[cell], UIStrings.lang)]), cell])
	else:
		for c in s.discard:
			opts.append([db.name(int(c["card"]), UIStrings.lang), int(c["uid"])])
	for o in opts:
		var b := Button.new()
		b.text = o[0]
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(_choose.bind(id, int(o[1])))
		_list.add_child(b)
	var key := "item_pick_cell_title" if cell_mode else "item_pick_discard_title"
	_c.modal().open("item_choose", UIStrings.t(key, [Items.shared().item_name(id, UIStrings.lang)]),
		"" if not opts.is_empty() else UIStrings.t("item_err_no_targets"), [[UIStrings.t("btn_cancel"), Callable()]],
		0, 0, _list if not opts.is_empty() else null, LIST_WIDTH)


func _choose(id: String, arg: int) -> void:
	_c.modal().close()
	_apply_use(id, arg)


## 执行：RunItems.use → 碎纸机销毁证据 → 提交 → 音效 / 反馈 → item_used。
func _apply_use(id: String, arg: int) -> void:
	var ev := _evidence()
	var r := RunItems.use(_c.state, id, arg, ev)
	if not r.ok:
		_c.sfx.emit("ui_back")
		_c.toast(error_text(r.error))
		return
	var eff := Items.shared().effect(id)
	var shred := RunItems.shred_target(ev) if eff == "shred" else 0
	if shred > 0 and _c.destroy_evidence_fn.is_valid():
		_c.destroy_evidence_fn.call(shred)
	apply(r)
	_c.sfx.emit("shop_pick")
	_feedback(id, eff, shred)
	_c.item_used.emit(id)


func _feedback(id: String, eff: String, shred: int) -> void:
	match eff:
		"preview":
			_show_calc(_c.state)
		"shred":
			_c.toast(UIStrings.t("item_shred_toast", [RunItems.SHRED_SUSP, shred]))
		"suppress_audit":
			_c.toast(UIStrings.t("item_seal_toast"))
		"reroll_shop":
			_c.toast(UIStrings.t("item_radio_toast"))
		"extra_recalc":
			_c.toast(UIStrings.t("item_coffee_toast"))
		_:
			_c.toast(UIStrings.t("item_used_toast", [Items.shared().item_name(id, UIStrings.lang)]))


## 旧计算器：预览弹窗（本次利润 / 评级 / 回车后嫌疑 + 各格值），CALC_SECONDS 秒后自动关（还开着且是这一次的话）。
func _show_calc(s: RunState) -> void:
	var p := RunItems.preview(s)
	var vals: PackedFloat64Array = p["values"]
	var hs: PackedByteArray = p["has"]
	var lines := PackedStringArray()
	lines.append(UIStrings.t("item_calc_body", [NumberFormat.fmt(float(p["tick"])), roundi(float(p["rating"]) * 100.0),
		int(p["susp"])]))
	var cells := PackedStringArray()
	for i in RunState.N:
		if s.board[i] >= 0 and hs[i] != 0:
			cells.append(UIStrings.t("item_calc_cell", [UIStrings.cell_name(i), NumberFormat.fmt(vals[i])]))
	lines.append("   ".join(cells) if not cells.is_empty() else UIStrings.t("item_calc_none"))
	_calc_id += 1
	_c.modal().open("item_calc", Items.shared().item_name("calculator", UIStrings.lang), "\n".join(lines),
		[[UIStrings.t("btn_close"), Callable()]], 0, 0)
	if is_inside_tree() and CALC_SECONDS > 0.0:
		get_tree().create_timer(CALC_SECONDS, false).timeout.connect(_close_calc.bind(_calc_id))


func _close_calc(id: int) -> void:
	if id == _calc_id and _c.modal_tag() == "item_calc":
		_c.modal().close()


## 「丢弃」（见文件头）：抽屉里去掉 id，提交并存档。成功返回 true。Discard id from the drawer (UI-side; no core command).
func discard(id: String) -> bool:
	if _c == null:
		return false
	_c.skip_animation()   # 动画放完才换 state：先落定，按重算后的状态丢（否则会用旧状态盖掉重算结果）
	var s := _c.state
	if s == null or s.phase == RunState.Phase.END or not s.items.has(id):
		return false
	var n := s.clone()
	n.items.remove_at(n.items.find(id))
	if not apply(Run.RunResult.new(true, "", n)):
		return false
	_c.sfx.emit("ui_back")
	_c.toast(UIStrings.t("item_discard_toast", [Items.shared().item_name(id, UIStrings.lang)]))
	return true


## 把一条道具命令的结果提交进控制器（重算动画中先跳完，免得动画结束时旧结果盖掉它）。失败 toast 原因。
## Commit an item command's result into the controller (2D use and 3D pick-up both go through here).
func apply(r: Run.RunResult) -> bool:
	if not r.ok:
		_c.toast(error_text(r.error))
		return false
	_c.skip_animation()
	_c.state = r.state
	_c.selected = -1
	_c.state_committed.emit(_c.state)
	if _c.modal_tag() == "shop":
		_c.shop_panel().render(_c.state)
	_c.render()
	return true


## RunItems 的中文错误 → 当前语言（认不出的交给 UIStrings.run_error）。
static func error_text(msg: String) -> String:
	var k := RunItems.error_key(msg)
	return UIStrings.t("item_err_" + k) if k != "" else UIStrings.run_error(msg)


func _evidence() -> Array:
	if _c == null or not _c.evidence_fn.is_valid():
		return []
	var v: Variant = _c.evidence_fn.call()
	return v if v is Array else []


func _slot_tip(k: int) -> Dictionary:
	var id := String(_slots[k].get_meta("item_id", ""))
	if id == "":
		return {"title": UIStrings.t("drawer_tip_title"), "body": UIStrings.t("drawer_tip_body")}
	var db := Items.shared()
	return {"title": db.item_name(id, UIStrings.lang), "body": UIStrings.t("drawer_item_tip", [db.desc(id, UIStrings.lang)])}
