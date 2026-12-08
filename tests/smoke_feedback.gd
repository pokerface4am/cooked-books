extends RefCounted
## smoke_ui.gd 的一部分：试玩反馈轮（详情面板 / 弹窗 tooltip / 长描述 / 拖拽 / 牌库弹窗 / 表头）的界面检查。
## 第二轮起主界面悬停不再弹 CardTooltip，改写进右栏 DetailPanel；弹窗里的 CardTooltip 固定在弹窗外侧。
## 由 smoke_ui.gd 构造并调用（共享它的 _ok / _eq 计数与鼠标事件注入）。
## 拖拽用真实的合成鼠标事件走 Godot 的拖拽系统（按下 → 带左键的移动超过拖拽阈值 → 移到目标 → 松开）。

const SEED := 2   ## 与 smoke_ui 同（M5 审计规则开局连抽两条后由 12345 重挑）
const LANG := "zh"

var t: SceneTree   ## smoke_ui.gd 本身（extends SceneTree）
var _last := Vector2.ZERO


func _init(tree: SceneTree) -> void:
	t = tree


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


# ======================== 数据与表头 ========================

func data_checks(main) -> void:
	var help := UIHelp.shared()
	var data: GameData = main.data
	var db: CardDB = data.cards
	var bad := PackedStringArray()
	for i in db.count():
		var h := help.card(db.id_of(i))
		if h == "" or h.length() > 30:
			bad.append(db.id_of(i))
	_ok(bad.is_empty(), "30 张牌都有 ≤ 30 字的人话解释，缺 / 超长：" + ", ".join(bad))
	_eq(help.check_cards(db).size(), 0, "check_cards 不缺")
	for id in data.macro_ids:
		var d := data.macro_desc(id, LANG)
		_ok(d.length() <= 20, "宏 %s 的 desc ≤ 20 字：%s" % [id, d])
		_ok(help.macro(id) != "" and help.macro(id).length() <= 30, "宏 %s 有 ≤ 30 字的完整解释" % id)
	for id in data.audit_ids:
		var d2 := data.audit_desc(id, LANG)
		_ok(d2.length() <= 20, "审计 %s 的 desc ≤ 20 字：%s" % [id, d2])
		_ok(help.audit(id) != "" and help.audit(id).length() <= 30, "审计 %s 有 ≤ 30 字的完整解释" % id)
	# 表头与标题栏
	_eq(main.header_text(0), "A 凭证", "列头 A")
	_eq(main.header_text(4), "E 报表", "列头 E")
	_eq(main.header_text(-1, 0), "1 零售", "行头 1")
	_eq(main.header_text(-1, 3), "4 投资", "行头 4")
	var title: String = main.title_text()
	_ok(title.contains("合并利润表工作底稿.ldg"), "标题栏用 sheet_title：" + title)
	_ok(not title.contains("XLS") and not title.contains("Excel"), "标题栏不再有 .XLS / Excel")
	main.new_run(SEED)
	_eq(main.cell_view(19).name_text(), "E4", "空格占位仍是坐标")
	# 规则面板：第一条是表头含义，最后一条是牌库洗回
	var rules: String = ScreenText.rules(help)
	_ok(rules.begins_with(UIStrings.t("rules_axis", [help.axis_help])), "规则第一条是 axis_help")
	_ok(rules.contains(UIStrings.t("rules_deck")), "规则含牌库洗回一条")
	# 读不到时回退
	print("       [预期] 下面 4 条 WARNING（UIHelp 找不到 __missing_dir__ 下的文件）是本测试故意触发的")
	var miss := UIHelp.load_dir("res://__missing_dir__")
	_eq(miss.col_label(0), "A", "company.json 缺失时列头回退成 A")
	_eq(miss.row_label(3), "4", "company.json 缺失时行头回退成 4")
	_eq(miss.card("retail"), "", "card_help.json 缺失时解释为空")
	_ok(miss.warnings.size() >= 4, "缺失的 4 个文件都记了警告")


# ======================== 详情面板（主界面悬停） ========================

## 第二轮：主界面的手牌 / 格 / 右栏宏与审计悬停一律写进固定的详情面板，不弹 CardTooltip。
func detail_checks(main) -> void:
	main.new_run(SEED)
	await t.process_frame
	var det: DetailPanel = main.get_node("%DetailPanel")
	var tip: CardTooltip = main.tooltip()
	var help := UIHelp.shared()
	tip.delay_scale = 0.0
	var db: CardDB = main.data.cards
	move(Vector2(4, 4))
	_ok(det.is_idle(), "没有悬停时详情面板显示引导")
	_eq(det.help_text(), UIStrings.t("detail_idle"), "详情引导文字")
	var h0: float = det.size.y
	# 手牌
	var cv: CardView = main.card_view(0)
	move(cv.get_global_rect().get_center())
	_ok(det.anchor() == cv, "悬停手牌写进详情面板")
	_eq(det.title_text(), cv.name_text(), "手牌详情标题 = 牌名")
	_eq(det.help_text(), help.card(db.id_of(cv.card())), "手牌详情有人话解释")
	_ok(det.formula_text().begins_with("="), "手牌详情有公式")
	_eq(det.badge_text(), UIStrings.susp_badge(db.susp(cv.card())), "手牌详情嫌疑角标")
	_ok(not tip.is_shown(), "主界面悬停手牌不弹浮窗")
	await t.process_frame
	_eq(det.size.y, h0, "详情面板高度固定（内容不撑高）")
	if det.badge_text() != "":
		_ok(det.badge_width() >= 8.0, "详情角标完整显示（宽 %.1f）" % det.badge_width())
	button(cv.get_global_rect().get_center(), true)
	button(cv.get_global_rect().get_center(), false)
	_eq(main.selected, 0, "按下并松开 = 点击选中")
	main.select_hand(0)   # 取消选中
	move(Vector2(4, 4))
	_ok(det.is_idle(), "移开恢复引导")
	# 放出悬停中的手牌后，同一位置换成下一张：详情跟着刷新
	move(cv.get_global_rect().get_center())
	main.select_hand(0)
	main.click_cell(0)
	var cv0: CardView = main.card_view(0)
	if cv0 != null and det.anchor() == cv0:
		_eq(det.title_text(), cv0.name_text(), "手牌放出后详情刷新成当前悬停的牌")
	else:
		_ok(det.is_idle(), "悬停的手牌没了，详情恢复引导")
	move(Vector2(4, 4))
	# 格子：预览与详情都立刻出
	var a1: CellView = main.cell_view(0)
	move(a1.get_global_rect().get_center())
	_ok(main.preview_text().begins_with("A1 · "), "悬停格立刻出预览")
	_ok(det.anchor() == a1, "悬停格立刻写进详情面板")
	_eq(det.title_text(), a1.name_text(), "格子详情标题 = 牌名")
	_ok(det.meta_text().ends_with("A1"), "格子详情附注格名：" + det.meta_text())
	_ok(not tip.is_shown(), "主界面悬停格不弹浮窗")
	move(Vector2(4, 4))
	_ok(det.is_idle(), "离开格子恢复引导")
	# 空格：只有预览，详情是引导
	move(main.cell_view(19).get_global_rect().get_center())
	_ok(det.is_idle(), "空格详情显示引导")
	move(Vector2(4, 4))
	# 右栏审计规则与宏
	var side: SideView = main.side_view()
	var st: RunState = main.state.clone()
	st.macros = PackedStringArray(["extaudit", "mergecell"])
	main.state = st
	main.render()
	await t.process_frame
	_ok(side.audit_desc_text().begins_with(main.data.audit_desc(st.audit_rule, LANG)), "右栏审计显示短 desc")
	_ok(side.audit_title_text().contains(main.data.audit_name(st.audit_rule, LANG)), "右栏审计标题带规则名")
	move(side.audit_panel().get_global_rect().get_center())
	_ok(det.help_text().begins_with(help.audit(st.audit_rule)), "悬停审计规则：详情出完整解释")
	_ok(det.help_text().contains(UIStrings.t("audit_note")), "审计详情带通用说明")
	var ml: Array = side.macro_labels()
	_eq(ml.size(), 2, "宏面板每个宏一行")
	if ml.size() == 2:
		move((ml[1] as Control).get_global_rect().get_center())
		_eq(det.help_text(), help.macro("mergecell"), "悬停宏：详情出完整解释")
		_eq(det.title_text(), main.data.macro_name("mergecell", LANG), "宏详情标题")
		_ok((ml[1] as Label).text.contains(main.data.macro_desc("mergecell", LANG)), "宏行显示短 desc")
	_ok(not tip.is_shown(), "右栏悬停不弹浮窗")
	move(Vector2(4, 4))


# ======================== 商店：长描述换行 + 外侧 tooltip ========================

func shop_checks(main) -> void:
	var sp: ShopPanel = main.shop_panel()
	var tip: CardTooltip = main.tooltip()
	tip.delay_scale = 0.0
	var db: CardDB = main.data.cards
	var sc: CardView = sp.card_view(0)
	_eq(sc.formula_label().autowrap_mode, TextServer.AUTOWRAP_WORD_SMART, "商店牌卡公式自动换行")
	_ok(sc.formula_label().get_line_count() >= 1 and sc.size.y >= sc.get_combined_minimum_size().y - 0.5,
		"商店牌卡高度随内容撑开")
	_eq(sc.help_text(), UIHelp.shared().card(db.id_of(sc.card())), "商店牌卡带人话解释")
	_ok(main.modal().scroll_height() <= main.get_viewport_rect().size.y, "商店弹窗不超出视口")
	var btns: Array = sp.delete_buttons()
	if not btns.is_empty():
		var b: Button = btns[0]
		move(b.get_global_rect().get_center())
		_ok(tip.is_shown() and tip.anchor() == b, "悬停删牌按钮出 tooltip")
		_eq(tip.title_text(), b.text, "删牌按钮 tooltip 标题 = 牌名")
		_eq(b.tooltip_text, "", "删牌按钮不再用引擎自带 tooltip")
		await outside_check(main, "删牌按钮")
	move(sc.get_global_rect().get_center())
	_eq(tip.title_text(), sc.name_text(), "悬停商店牌卡出 tooltip")
	await outside_check(main, "商店牌卡")
	var mv: Control = sp.macro_view(0)
	if mv.visible:
		move(mv.get_global_rect().get_center())
		_eq(tip.help_text(), UIHelp.shared().macro(String(mv.get_meta("macro_id"))), "悬停宏卡出完整解释")
		await outside_check(main, "宏卡")
	move(Vector2(4, 4))


## 弹窗里的 tooltip：等一帧（换行 Label 排版后会重摆），矩形在视口内且不与弹窗窗体相交。
func outside_check(main, what: String) -> void:
	await t.process_frame
	var tip: CardTooltip = main.tooltip()
	var r: Rect2 = tip.get_global_rect()
	var w: Rect2 = main.modal().window().get_global_rect()
	var vp: Vector2 = main.get_viewport_rect().size
	_ok(tip.is_shown() and not r.intersects(w), "%s tooltip 在弹窗外侧：tip %s / 弹窗 %s" % [what, str(r), str(w)])
	_ok(r.position.x >= 0 and r.position.y >= 0 and r.end.x <= vp.x + 0.5 and r.end.y <= vp.y + 0.5,
		"%s tooltip 在视口内：%s" % [what, str(r)])


# ======================== 拖拽 ========================

func drag_checks(main) -> void:
	main.new_run(SEED)
	await t.process_frame
	var s: RunState = main.state
	_ok(s.hand.size() >= 3, "拖拽测试前置：手牌 ≥ 3")
	if s.hand.size() < 3:
		return
	# 手牌 → C1
	var card0: int = s.hand[0]["card"]
	var n0: int = s.hand.size()
	await drag(main.card_view(0), main.cell_view(2))
	_eq(main.state.board[2], card0, "拖手牌到 C1 = 放入")
	_eq(main.state.hand.size(), n0 - 1, "拖放后手牌 -1")
	# 本回合的 C1 → D1
	await drag(main.cell_view(2), main.cell_view(3))
	_eq(main.state.board[3], card0, "本回合的牌拖到 D1")
	_eq(main.state.board[2], -1, "原格 C1 空了")
	_eq(main.state.turn_placements.size(), 1, "格间移动不多占放牌数")
	_ok(main.hint_text().begins_with(UIStrings.t("toast_moved", ["D1"])), "移动提示：" + main.hint_text())
	# D1 → 手牌区空白处 = 拿回
	var hand: Control = main.card_view(0).get_parent()
	var hr: Rect2 = hand.get_global_rect()
	await drag_to_point(main.cell_view(3), Vector2(hr.end.x - 6, hr.get_center().y))
	_eq(main.state.board[3], -1, "拖回手牌区 = 拿回")
	_eq(main.state.hand.size(), n0, "拿回后手牌数复原")
	# 放满 2 张后再拖第 3 张：逻辑层拒绝，原因显示出来
	main.select_hand(0)
	main.click_cell(5)
	main.select_hand(0)
	main.click_cell(6)
	var before: PackedInt32Array = main.state.board.duplicate()
	await drag(main.card_view(0), main.cell_view(7))
	_eq(main.state.board, before, "超过张数上限的拖放被拒")
	_ok(main.hint_text().contains("最多"), "显示拒绝原因：" + main.hint_text())
	# 拖本回合的 A2 到手牌牌面上（CardView 也接）
	await drag(main.cell_view(5), main.card_view(0))
	_eq(main.state.board[5], -1, "拖到手牌牌面上也算拿回")
	# 移动失败回滚：目标越界
	var st0: RunState = main.state
	_ok(not main.move_cell(6, 99), "move_cell 目标非法返回失败")
	_ok(main.state == st0, "move_cell 失败时状态不变")
	var pr := PlayMoves.move(st0, 6, 99)
	_ok(not pr.ok and pr.state == st0, "PlayMoves.move 第二步失败返回原状态")
	# 旧牌：下一回合不能拖，按下即提示
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	main.skip_animation()
	await t.process_frame
	var old_cell := 6
	_ok(main.state.board[old_cell] >= 0 and not main.state.placed_this_turn(old_cell), "B2 已是上回合的牌")
	var b6: PackedInt32Array = main.state.board.duplicate()
	await drag(main.cell_view(old_cell), main.cell_view(8), false)
	_eq(main.state.board, b6, "上回合的牌拖不动")
	_eq(main.hint_text(), UIStrings.t("toast_old_card"), "按下旧牌提示不能移动")
	_ok(not t.root.gui_is_dragging(), "旧牌不进入拖拽")


## 拖拽中检查一次：expect = 真时 Godot 拖拽系统已启动、有拖拽数据、有 DragPreview（CardView 复制）；
## expect = 假时（旧牌）不进入拖拽。
func drag(from: Control, to: Control, expect: bool = true) -> void:
	await drag_to_point(from, to.get_global_rect().get_center(), expect)


func drag_to_point(from: Control, p: Vector2, expect: bool = true) -> void:
	var a := from.get_global_rect().get_center()
	move(a)
	button(a, true)
	move(a + Vector2(16, -12), true)
	move(p, true)
	var dragging: bool = t.root.gui_is_dragging()
	_eq(dragging, expect, "拖拽系统%s启动（%s）" % ["已" if expect else "未", from.name])
	if dragging:
		_ok(t.root.gui_get_drag_data() is Dictionary, "拖拽中有拖拽数据")
		_ok(t.root.find_child("DragPreview", true, false) != null, "拖拽预览是一张 CardView")
	button(p, false)
	await t.process_frame


# ======================== 牌库弹窗 ========================

func deck_checks(main) -> void:
	main.new_run(SEED)
	main.select_hand(0)
	main.click_cell(0)
	await t.process_frame
	var s: RunState = main.state
	t.call("_click", main.side_view().deck_panel())
	_eq(main.modal_tag(), "deck", "点右栏牌库面板打开牌库弹窗")
	await t.process_frame
	var dbr: DeckBrowser = main.deck_browser()
	_eq(dbr.intro_text(), UIStrings.t("deck_intro"), "牌库弹窗顶部说明")
	_eq(main.modal_title(), UIStrings.t("deck_modal_title"), "右栏打开的牌库弹窗标题")
	var all_on := true
	for g in DeckBrowser.GROUPS:
		all_on = all_on and dbr.group_visible(g)
	_ok(all_on, "右栏打开：四组全显示")
	_eq(dbr.head_text("deck"), UIStrings.t("deck_group_deck", [s.deck.size()]), "抽牌堆标题含张数")
	var total := 0
	var names := {}
	for c in dbr.chips("deck"):
		total += int(c.get_meta("count"))
		names[int(c.get_meta("card"))] = true
	_eq(total, s.deck.size(), "抽牌堆小卡张数之和 = 牌库张数")
	_eq(names.size(), dbr.chips("deck").size(), "抽牌堆按牌名归并（不重复）")
	_eq(dbr.chips("hand").size(), DeckBrowser.merge_by_name(s.hand, s.data.cards).size(), "手牌组")
	_eq(dbr.chips("board").size(), 1, "表上组 1 张")
	var tip: CardTooltip = main.tooltip()
	tip.delay_scale = 0.0
	var chip: Control = dbr.chips("deck")[0]
	move(chip.get_global_rect().get_center())
	_ok(tip.is_shown() and tip.anchor() == chip, "牌库小卡悬停出 tooltip")
	_eq(tip.title_text(), s.data.cards.name(int(chip.get_meta("card")), LANG), "小卡 tooltip 标题")
	await outside_check(main, "牌库小卡")
	move(Vector2(4, 4))
	main.modal_cancel()
	_eq(main.modal_tag(), "", "Esc 关闭牌库弹窗")
	# 超高内容：弹窗封顶并出滚动条
	var lines := PackedStringArray()
	for k in 60:
		lines.append("第 %d 行" % k)
	var m: ModalOverlay = main.modal()
	m.open("long", "长", "\n".join(lines), [["OK", Callable()]])
	await t.process_frame
	_ok(m.is_scrolling(), "超高弹窗出滚动条")
	_ok(m.scroll_height() <= main.get_viewport_rect().size.y - ModalOverlay.CHROME_HEIGHT + 0.5, "滚动区封顶")
	m.open("short", "短", "一行", [["OK", Callable()]])
	await t.process_frame
	_ok(not m.is_scrolling(), "短弹窗不出滚动条")
	m.close()


# ======================== 鼠标事件 ========================

func move(p: Vector2, held: bool = false) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = p
	ev.global_position = p
	ev.relative = p - _last
	if held:
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	_last = p
	t.root.push_input(ev, true)


func button(p: Vector2, down: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = down
	ev.position = p
	ev.global_position = p
	if down:
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	t.root.push_input(ev, true)
