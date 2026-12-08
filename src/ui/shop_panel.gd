class_name ShopPanel
extends VBoxContainer
## 季末商店的内容区（放进 ModalOverlay 的内容槽；标题和「进入下一季」按钮由弹窗本身提供）。
## 三段：1 · 三选一新牌 / 2 · 宏二选一 / 3 · 删 1 张牌，底部一行下一季提示。三步都可跳过。
## 只读状态：render(state)。点击只发信号，由控制器调 Run.shop_* 命令后再 render 回来。
##
## 节点复用：牌和宏的格子数固定，只切显隐；删牌按钮只在「可删牌集合」变了时重建，
## 删牌后整排隐藏而不是移除，所以不会在被点按钮自己的 pressed 回调里把它移出场景树。
##
## 牌卡与宏卡的文字自动换行、卡片高度随内容撑开（弹窗宽度 640 不变，超高时弹窗自己滚动）；
## 牌卡、宏卡、删牌按钮悬停都出卡面 tooltip（set_tooltip 之后生效）。
## 最顶上一行「下班了。房间里：新线索 N · 道具 M」（set_room_note，RoomNotice 在商店弹窗打开时设；只在 3D 根场景里有，
## 单独跑 2D 时隐藏）。Top line: what is new in the office this quarter (hidden without the 3D room).

signal card_clicked(index: int)
signal macro_clicked(id: String)
signal delete_clicked(uid: int)

const MAX_CARDS := 3
const MAX_MACROS := 2
const CARD_WIDTH := 208.0
const MACRO_WIDTH := 314.0
const DELETE_LIST_HEIGHT := 78.0

var _room_note: Label
var _room_counts := Vector2i(-1, -1)   ## (新线索数, 道具数)；x < 0 = 不显示
var _intro: Label
var _card_head: Label
var _card_row: HBoxContainer
var _cards: Array = []        ## Array[CardView]
var _macro_head: Label
var _macro_row: HBoxContainer
var _macro_none: Label
var _macros: Array = []       ## Array[PanelContainer]，meta "macro_id"
var _delete_head: Label
var _delete_scroll: ScrollContainer
var _delete_flow: HFlowContainer
var _delete_note: Label
var _next_hint: Label
var _delete_sig: String = ""
var _macro_taken: String = ""
var _tooltip: CardTooltip = null


func _init() -> void:
	name = "ShopPanel"
	add_theme_constant_override("separation", 4)
	_room_note = _label(self, "HeaderLabel")
	_room_note.name = "RoomNote"
	_room_note.visible = false
	_intro = _label(self, "SmallLabel")
	UIStrings.keyed(_intro, "shop_intro")
	_card_head = _label(self, "HeaderLabel")
	_card_row = HBoxContainer.new()
	_card_row.add_theme_constant_override("separation", 6)
	add_child(_card_row)
	for k in MAX_CARDS:
		var cv := CardView.new()
		cv.setup(k)
		cv.name = "ShopCard_%d" % k
		cv.set_detail(CARD_WIDTH)
		cv.card_pressed.connect(func(i: int) -> void: card_clicked.emit(i))
		_card_row.add_child(cv)
		_cards.append(cv)
	_macro_head = _label(self, "HeaderLabel")
	_macro_row = HBoxContainer.new()
	_macro_row.add_theme_constant_override("separation", 6)
	add_child(_macro_row)
	for k in MAX_MACROS:
		_macros.append(_make_macro(k))
	_macro_none = _label(self, "SmallLabel")
	UIStrings.keyed(_macro_none, "shop_macro_none")
	_delete_head = _label(self, "HeaderLabel")
	_delete_scroll = ScrollContainer.new()
	_delete_scroll.custom_minimum_size = Vector2(0, DELETE_LIST_HEIGHT)
	_delete_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_delete_scroll)
	_delete_flow = HFlowContainer.new()
	_delete_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_delete_flow.add_theme_constant_override("h_separation", 3)
	_delete_flow.add_theme_constant_override("v_separation", 3)
	_delete_scroll.add_child(_delete_flow)
	_delete_note = _label(self, "SmallLabel")
	_next_hint = _label(self, "")


func render(s: RunState) -> void:
	if s == null or s.phase != RunState.Phase.SHOP or s.shop.is_empty():
		return
	var data: GameData = s.data
	var db: CardDB = data.cards
	var sh := s.shop
	# 1 · 三选一新牌
	var offer: Array = sh["cards"]
	var taken: int = sh["card_taken"]
	_card_head.text = UIStrings.t("shop_cards_head")
	if taken >= 0 and taken < offer.size():
		_card_head.text += UIStrings.t("shop_taken", [db.name(int(offer[taken]), UIStrings.lang)])
	for k in MAX_CARDS:
		var cv: CardView = _cards[k]
		cv.visible = k < offer.size()
		if cv.visible:
			cv.render_card(db, int(offer[k]), k == taken, true)
	# 2 · 宏
	var macros: Array = sh["macros"]
	_macro_taken = sh["macro_taken"]
	_macro_head.text = UIStrings.t("shop_macro_head" if not macros.is_empty() else "shop_macro_head_none")
	if _macro_taken != "":
		_macro_head.text += UIStrings.t("shop_taken", [data.macro_name(_macro_taken, UIStrings.lang)])
	_macro_row.visible = not macros.is_empty()
	_macro_none.visible = macros.is_empty()
	for k in MAX_MACROS:
		var p: PanelContainer = _macros[k]
		p.visible = k < macros.size()
		if p.visible:
			_render_macro(p, data, String(macros[k]))
	# 3 · 删牌
	_render_delete(s)
	# 底部：下一季提示
	_next_hint.text = next_season_hint(s)


## 切语言：重设只建一次的说明，删牌按钮下次 render 时按新语言重建（其余由 render 重写）。
func retext() -> void:
	UIStrings.retext_tree(self)
	_delete_sig = ""
	_show_room_note()


## 顶部「下班了」一行：clues = 本季新线索数，items = 本季刷出的道具数；clues < 0 隐藏。
func set_room_note(clues: int, items: int) -> void:
	_room_counts = Vector2i(clues, items)
	_show_room_note()


func room_note_text() -> String:
	return _room_note.text if _room_note.visible else ""


func _show_room_note() -> void:
	_room_note.visible = _room_counts.x >= 0
	if not _room_note.visible:
		return
	var c := _room_counts
	_room_note.text = UIStrings.t("shop_offwork_none") if c == Vector2i.ZERO else UIStrings.t("shop_offwork", [c.x, c.y])


## 商店弹窗标题：「第 N 季 结束 · 季利润 X」，审计季通过时加「审计通过，嫌疑清零」。
static func title(s: RunState) -> String:
	var t := UIStrings.t("shop_title", [Run.season_name(s, UIStrings.lang), NumberFormat.fmt(s.season_profit)])
	if Run.is_audit(s):
		t += UIStrings.t("shop_title_audit")
	return t


## 下一季目标（算上本次领的宏，比如「外部审计师」会抬目标；难度按下一季生效的那档、加上生涯加码）；
## 下一季是审计季时加阈值提示。Next season's target (taken macro, pending difficulty and career bonus included).
static func next_season_hint(s: RunState) -> String:
	var data: GameData = s.data
	var nxt := s.season_idx + 1
	if nxt >= data.season_count():
		return ""
	var macros := PackedStringArray(s.macros)
	var m: String = s.shop.get("macro_taken", "")
	if m != "" and not macros.has(m):
		macros.append(m)
	var diff := Run.next_difficulty(s)
	var txt := UIStrings.t("shop_next_hint", [data.season_name(nxt, UIStrings.lang),
		NumberFormat.fmt(float(RuleCompiler.quota_for(data, nxt, macros, diff, Run.quota_bonus(s))))])
	if data.is_audit_season(nxt):
		var thr := RuleCompiler.compile(data, diff, macros, nxt, s.audit_rule, s.params).susp_threshold
		txt += UIStrings.t("shop_next_audit", [thr, s.suspicion])
	return txt


## 玩家拥有、可删的牌：牌库 + 弃牌 + 手牌 + 表上真牌（与 Run.owned_count 同口径：
## 幻影不算；整年保留模式下表上是复制品，也不算）。按牌名排序，同名的挨在一起。
## 返回 Array of {uid, card}。
static func deletable_cards(s: RunState) -> Array:
	var out: Array = []
	for pile in [s.deck, s.discard, s.hand]:
		for e in pile:
			out.append({"uid": int(e["uid"]), "card": int(e["card"])})
	if not Run.rules_for(s).board_keep_year:
		for i in Evaluator.N:
			if s.board[i] >= 0 and s.board_phantom[i] == 0:
				out.append({"uid": int(s.board_uid[i]), "card": int(s.board[i])})
	var db: CardDB = s.data.cards
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var na := db.name(int(a["card"]), UIStrings.lang)
		var nb := db.name(int(b["card"]), UIStrings.lang)
		return na < nb if na != nb else int(a["uid"]) < int(b["uid"]))
	return out


## 三选一：点未选的 = 领它（改选也是这样）；点已选的 = 取消。返回 Run 命令结果（控制器 toast / 套用）。
static func pick_card(s: RunState, index: int) -> Run.RunResult:
	return Run.shop_untake_card(s) if int(s.shop["card_taken"]) == index else Run.shop_take_card(s, index)


## 宏二选一：同上。
static func pick_macro(s: RunState, id: String) -> Run.RunResult:
	return Run.shop_untake_macro(s) if String(s.shop["macro_taken"]) == id else Run.shop_take_macro(s, id)


## 挂卡面 tooltip：三选一的牌、宏卡；删牌按钮在重建时挂。
func set_tooltip(t: CardTooltip) -> void:
	_tooltip = t
	for cv in _cards:
		t.attach(cv, func() -> Dictionary: return {"card": (cv as CardView).card()} if (cv as CardView).card() >= 0 else {})
	for p in _macros:
		t.attach(p, _macro_tip.bind(p))


# ---------------- 冒烟测试用的只读接口 ----------------

func card_view(k: int) -> CardView:
	return _cards[k] if k >= 0 and k < _cards.size() else null


func macro_view(k: int) -> Control:
	return _macros[k] if k >= 0 and k < _macros.size() else null


func delete_buttons() -> Array:
	var out: Array = []
	for c in _delete_flow.get_children():
		if c is Button and not c.is_queued_for_deletion():
			out.append(c)
	return out


func delete_list_visible() -> bool:
	return _delete_scroll.visible


func delete_head_text() -> String:
	return _delete_head.text


func delete_note_text() -> String:
	return _delete_note.text if _delete_note.visible else ""


func next_hint_text() -> String:
	return _next_hint.text


# ---------------- 内部 ----------------

func _render_delete(s: RunState) -> void:
	var data: GameData = s.data
	var db: CardDB = data.cards
	var deleted_uid: int = s.shop.get("deleted_uid", -1)
	var owned := Run.owned_count(s)
	_delete_head.text = UIStrings.t("shop_delete_head", [owned])
	if deleted_uid >= 0:
		_delete_head.text += UIStrings.t("shop_deleted", [db.name(int(s.shop["deleted_card"]), UIStrings.lang)])
		_delete_scroll.visible = false
		_delete_note.visible = false
		return
	_delete_scroll.visible = true
	var list := deletable_cards(s)
	var sig := ",".join(list.map(func(e: Dictionary) -> String: return str(e["uid"])))
	if sig != _delete_sig:
		_delete_sig = sig
		_rebuild_delete_buttons(db, list)
	var can := Run.can_delete(s)
	for b in delete_buttons():
		(b as Button).disabled = not can
	_delete_note.visible = not can
	_delete_note.text = UIStrings.t("shop_delete_min", [data.deck_min])


func _rebuild_delete_buttons(db: CardDB, list: Array) -> void:
	for c in _delete_flow.get_children():
		_delete_flow.remove_child(c)
		c.queue_free()
	for e in list:
		var card: int = e["card"]
		var uid: int = e["uid"]
		var b := Button.new()
		b.name = "Del_%d" % uid
		b.text = db.name(card, UIStrings.lang)
		b.focus_mode = Control.FOCUS_NONE
		if _tooltip != null:
			_tooltip.attach(b, func() -> Dictionary: return {"card": card})
		var role := db.role(card)
		if role == CardDB.Role.FAKE:
			b.add_theme_color_override("font_color", UIPalette.FAKE_INK)
			b.add_theme_color_override("font_hover_color", UIPalette.FAKE_INK)
		elif role == CardDB.Role.CLEAN:
			b.add_theme_color_override("font_color", UIPalette.CLEAN_INK)
			b.add_theme_color_override("font_hover_color", UIPalette.CLEAN_INK)
		b.pressed.connect(func() -> void: delete_clicked.emit(uid))
		_delete_flow.add_child(b)
	_delete_scroll.scroll_vertical = 0


func _make_macro(k: int) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = "ShopMacro_%d" % k
	p.custom_minimum_size = Vector2(MACRO_WIDTH, 0)
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 1)
	p.add_child(v)
	var n := _label(v, "")
	n.name = "Name"
	n.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n.custom_minimum_size = Vector2(MACRO_WIDTH - 12, 0)
	var d := _label(v, "")
	d.name = "Desc"
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.custom_minimum_size = Vector2(MACRO_WIDTH - 12, 0)
	var h := _label(v, "SmallLabel")
	h.name = "Help"
	h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	h.custom_minimum_size = Vector2(MACRO_WIDTH - 12, 0)
	p.gui_input.connect(_on_macro_input.bind(p))
	_macro_row.add_child(p)
	return p


func _render_macro(p: PanelContainer, data: GameData, id: String) -> void:
	p.set_meta("macro_id", id)
	var n: Label = _find_label(p, "Name")
	var d: Label = _find_label(p, "Desc")
	var h: Label = _find_label(p, "Help")
	n.text = data.macro_name(id, UIStrings.lang)
	d.text = data.macro_desc(id, UIStrings.lang)
	h.text = UIHelp.shared().macro(id)
	h.visible = h.text != ""
	p.set_meta("macro_name", n.text)
	var sel := id == _macro_taken
	var bg := UIPalette.SELECTED_BG if sel else UIPalette.WHITE
	var border := UIPalette.NAVY if sel else UIPalette.GRID_LINE
	UIPalette.apply_panel(p, "CardSelected" if sel else "CardPanel",
		UIPalette.box(bg, border, 2 if sel else 1, 4))
	n.add_theme_color_override("font_color", UIPalette.NAVY)
	d.add_theme_color_override("font_color", UIPalette.INK)
	h.add_theme_color_override("font_color", UIPalette.MUTED)


func _macro_tip(p: PanelContainer) -> Dictionary:
	if not p.has_meta("macro_id"):
		return {}
	var id := String(p.get_meta("macro_id"))
	return {"title": String(p.get_meta("macro_name", id)), "body": UIHelp.shared().macro(id)}


func _on_macro_input(e: InputEvent, p: PanelContainer) -> void:
	var mb := e as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and p.has_meta("macro_id"):
		p.accept_event()
		macro_clicked.emit(String(p.get_meta("macro_id")))


static func _find_label(root: Node, label_name: String) -> Label:
	return root.find_child(label_name, true, false) as Label


static func _label(parent: Control, variation: String) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if variation != "":
		l.theme_type_variation = variation
	parent.add_child(l)
	return l
