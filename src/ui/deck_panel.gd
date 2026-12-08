class_name DeckBrowser
extends VBoxContainer
## 牌库弹窗的内容区（放进 ModalOverlay 的内容槽）：顶部一行说明，下面四组——
##   抽牌堆：按牌名归并成「名字 ×张数」（顺序未知，不泄露抽牌顺序，按牌名排）
##   弃牌堆 / 手牌：同样归并
##   表上：逐格「A1 名字」（自动填充的临时牌加标注）
## 每张小卡悬停出卡面 tooltip。只读状态：render(state, only)，每次打开重建小卡；
## 从手牌区的牌堆图标打开时 only = "deck" / "discard"，只显示那一组。

const WIDTH := 640.0
const GROUPS := ["deck", "discard", "hand", "board"]

var _tooltip: CardTooltip = null
var _intro: Label
var _heads := {}    ## group → Label
var _flows := {}    ## group → HFlowContainer
var _empties := {}  ## group → Label


func _init() -> void:
	name = "DeckBrowser"
	add_theme_constant_override("separation", 4)
	custom_minimum_size = Vector2(WIDTH, 0)
	_intro = _label(self, "SmallLabel")
	_intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_intro.custom_minimum_size = Vector2(WIDTH, 0)
	UIStrings.keyed(_intro, "deck_intro")
	for g in GROUPS:
		_heads[g] = _label(self, "HeaderLabel")
		var f := HFlowContainer.new()
		f.name = "Flow_" + g
		f.add_theme_constant_override("h_separation", 3)
		f.add_theme_constant_override("v_separation", 3)
		f.custom_minimum_size = Vector2(WIDTH, 0)
		add_child(f)
		_flows[g] = f
		var e := _label(self, "SmallLabel")
		UIStrings.keyed(e, "deck_group_empty")
		_empties[g] = e


## 切语言：重设只建一次的说明与「（空）」；各组标题与小卡由下一次 render 重建。
func retext() -> void:
	UIStrings.retext_tree(self)


func set_tooltip(t: CardTooltip) -> void:
	_tooltip = t


## only：只显示这一组（"deck" / "discard"，点牌堆图标打开时用）；空串 = 四组全显示。
func render(s: RunState, only: String = "") -> void:
	for g in GROUPS:
		var on: bool = only == "" or only == g
		(_heads[g] as Control).visible = on
		(_flows[g] as Control).set_meta("group_shown", on)
	var db: CardDB = s.data.cards
	var on_board := board_entries(s)
	_heads["deck"].text = UIStrings.t("deck_group_deck", [s.deck.size()])
	_heads["discard"].text = UIStrings.t("deck_group_discard", [s.discard.size()])
	_heads["hand"].text = UIStrings.t("deck_group_hand", [s.hand.size()])
	_heads["board"].text = UIStrings.t("deck_group_board", [on_board.size()])
	_fill("deck", db, merge_by_name(s.deck, db))
	_fill("discard", db, merge_by_name(s.discard, db))
	_fill("hand", db, merge_by_name(s.hand, db))
	_fill("board", db, on_board)


## 牌堆按牌名归并：[{card, count, label}]，按牌名排序。
static func merge_by_name(pile: Array, db: CardDB) -> Array:
	var counts := {}
	for e in pile:
		var c := int(e["card"])
		counts[c] = int(counts.get(c, 0)) + 1
	var out: Array = []
	for c in counts:
		out.append({"card": c, "count": counts[c],
			"label": UIStrings.t("deck_chip", [db.name(c, UIStrings.lang), counts[c]])})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return db.name(int(a["card"]), UIStrings.lang) < db.name(int(b["card"]), UIStrings.lang))
	return out


## 表上的牌，按格号：[{card, count = 1, label = "A1 名字"}]；自动填充的临时牌加标注。
static func board_entries(s: RunState) -> Array:
	var db: CardDB = s.data.cards
	var out: Array = []
	for i in Evaluator.N:
		if s.board[i] < 0:
			continue
		var t := "%s %s" % [UIStrings.cell_name(i), db.name(s.board[i], UIStrings.lang)]
		if s.board_phantom[i] != 0:
			t += UIStrings.t("deck_phantom")
		out.append({"card": s.board[i], "count": 1, "label": t})
	return out


# ---------------- 冒烟测试用的只读接口 ----------------

func intro_text() -> String:
	return _intro.text


func head_text(group: String) -> String:
	return (_heads[group] as Label).text


## 该组当前是否显示（点牌堆图标只显示一组）。
func group_visible(group: String) -> bool:
	return (_heads[group] as Label).visible


## 该组的小卡（PanelContainer，meta "card" / "count"）。
func chips(group: String) -> Array:
	var out: Array = []
	for c in (_flows[group] as Node).get_children():
		if not c.is_queued_for_deletion():
			out.append(c)
	return out


# ---------------- 内部 ----------------

func _fill(group: String, db: CardDB, entries: Array) -> void:
	var flow: HFlowContainer = _flows[group]
	for c in flow.get_children():
		flow.remove_child(c)
		c.queue_free()
	for e in entries:
		flow.add_child(_chip(db, e))
	var shown: bool = flow.get_meta("group_shown", true)
	flow.visible = shown and not entries.is_empty()
	(_empties[group] as Label).visible = shown and entries.is_empty()


func _chip(db: CardDB, e: Dictionary) -> PanelContainer:
	var card: int = e["card"]
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.set_meta("card", card)
	p.set_meta("count", int(e["count"]))
	var bg := UIPalette.WHITE
	var ink := UIPalette.INK
	match db.role(card):
		CardDB.Role.FAKE:
			bg = UIPalette.FAKE_BG
			ink = UIPalette.FAKE_INK
		CardDB.Role.CLEAN:
			bg = UIPalette.CLEAN_BG
			ink = UIPalette.CLEAN_INK
	p.add_theme_stylebox_override("panel", UIPalette.box(bg, UIPalette.GRID_LINE, 1, 3))
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text = String(e["label"])
	l.add_theme_color_override("font_color", ink)
	p.add_child(l)
	if _tooltip != null:
		_tooltip.attach(p, func() -> Dictionary: return {"card": card})
	return p


static func _label(parent: Control, variation: String) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if variation != "":
		l.theme_type_variation = variation
	parent.add_child(l)
	return l
