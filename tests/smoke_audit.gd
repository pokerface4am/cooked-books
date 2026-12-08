extends RefCounted
## smoke_ui.gd 的一部分：审计规则可见化（试玩者把「抽查首行」不计利润当成 bug）。
## 由 smoke_ui.gd 构造并调用（共享它的 _ok / _eq 计数；鼠标移动借 smoke_feedback.gd 的 move()）。
## 做法：开局后把状态克隆、改 season_idx / audit_rule 注入（审计季 = data.audit_idx[0]，非审计季 = 它的前一季），
## 把手牌换成 虚增收入（假账）/ 零售收入 / 加价，放 A1（第 1 行）与 B2（第 2 行），回车重算，检查：
##   row1  第 1 行斜纹 +「本季不计入」、行头删除线、动画步骤不含第 1 行、预览「（不计入）」、详情第一行提示
##   check 假账格角标「产值 ×0.5」、详情提示
##   tight 顶栏「紧迫」
##   rush  嫌疑面板「（含加急 +5）」
## 非审计季同样的布置下一个标记都不出。横幅：年初公示 + 规则面板闪、进入审计季、过季横幅排在年初横幅后面。
## 结束时把 year_banner_seconds 等恢复成 0（与 smoke_ui 的设定一致）。

const LANG := "zh"
const SEED := 2   ## 与 smoke_ui 同（M5 审计规则开局连抽两条后由 12345 重挑）
const RULES := ["row1", "check", "tight", "rush"]
const HAND_IDS := ["inflate", "retail", "markup"]
const FAKE_CELL := 0     ## A1：第 1 行
const PLAIN_CELL := 6    ## B2：第 2 行
const FAR := Vector2(4, 4)

var t: SceneTree
var _fb = null


func _init(tree: SceneTree) -> void:
	t = tree
	_fb = (load("res://tests/smoke_feedback.gd") as GDScript).new(tree)


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func checks(main) -> void:
	_year_banner_checks(main)
	var audit_idx: int = main.data.audit_idx[0]
	for id in RULES:
		await _rule_checks(main, id, audit_idx - 1, false)
		await _rule_checks(main, id, audit_idx, true)
	_audit_banner_checks(main, audit_idx)
	_queue_unit_checks()
	_queue_in_game_checks(main)
	_fb.move(FAR)


# ======================== 年初横幅 ========================

func _year_banner_checks(main) -> void:
	main.side_view().audit_panel().remove_theme_stylebox_override("panel")   # 先清掉之前的闪烁，免得检查空过
	main.new_run(SEED)
	var s: RunState = main.state
	var want := UIStrings.t("banner_year_rule", [s.data.audit_name(s.audit_rule, LANG)])
	var h: PackedStringArray = main.banners().history
	_ok(h.size() > 0 and h[h.size() - 1] == want, "开局（季 1）弹年初横幅「%s」" % want)
	_ok(main.side_view().audit_flashing(), "年初公示时右栏规则面板闪黄")
	_ok(not main.banners().is_showing(), "横幅时长 0 时同步播完")


# ======================== 四条规则 × 审计季 / 非审计季 ========================

## 注入 season / rule，A1 放假账、B2 放零售，重算；返回重算前的动画步骤。
func _setup(main, rule: String, season: int) -> PackedInt32Array:
	main.new_run(SEED)
	var st: RunState = main.state.clone()
	st.season_idx = season
	st.audit_rule = rule
	var db: CardDB = main.data.cards
	var hand: Array = st.hand.duplicate(true)
	for k in mini(hand.size(), HAND_IDS.size()):
		hand[k]["card"] = db.index_of(HAND_IDS[k])
	st.hand = hand
	main.state = st
	main.render()
	main.select_hand(0)
	main.click_cell(FAKE_CELL)
	main.select_hand(0)
	main.click_cell(PLAIN_CELL)
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	var steps: PackedInt32Array = main.get_node("%Animator").steps.duplicate()
	main.skip_animation()
	return steps


func _rule_checks(main, rule: String, season: int, audit: bool) -> void:
	var steps := _setup(main, rule, season)
	await t.process_frame
	var s: RunState = main.state
	var tag := "%s/%s" % [rule, "审计季" if audit else "非审计季"]
	_eq(s.phase, RunState.Phase.PLAY, tag + "：重算后仍在出牌阶段")
	_eq(Run.is_audit(s), audit, tag + "：注入的季是否审计季")
	_eq(s.board[FAKE_CELL], main.data.cards.index_of("inflate"), tag + "：A1 是假账牌")
	var row1 := audit and rule == "row1"
	var check := audit and rule == "check"
	# 斜纹 / 角标 / 行头
	for i in Evaluator.N:
		var cv: CellView = main.cell_view(i)
		var excluded := row1 and Evaluator.row_of(i) == 0
		if cv.is_hatched() != excluded:
			_ok(false, tag + "：%s 斜纹应为 %s" % [UIStrings.cell_name(i), str(excluded)])
			return
		var note := UIStrings.t("audit_cell_excluded") if excluded \
			else (UIStrings.t("audit_cell_fake_mul", ["0.5"]) if check and i == FAKE_CELL else "")
		if cv.note_text() != note:
			_ok(false, tag + "：%s 角标应为「%s」，实际「%s」" % [UIStrings.cell_name(i), note, cv.note_text()])
			return
	_ok(true, tag + "：20 格的斜纹与右下角小字符合规则")
	_eq(main.get_node("%SheetArea").header_struck(0), row1, tag + "：第 1 行行头删除线")
	_ok(not main.get_node("%SheetArea").header_struck(1), tag + "：第 2 行行头没有删除线")
	_ok(main.cell_view(FAKE_CELL).value_text() != "" and main.cell_view(FAKE_CELL).value_text() != UIStrings.t("cell_pending"),
		tag + "：A1 照常显示值「%s」" % main.cell_view(FAKE_CELL).value_text())
	# 动画步骤
	_ok(steps.has(PLAIN_CELL), tag + "：重算动画亮 B2")
	_eq(steps.has(FAKE_CELL), not row1, tag + "：重算动画%s A1" % ("跳过" if row1 else "亮"))
	if row1:
		_eq(s.last_tick, float(s.values[PLAIN_CELL]), "抽查首行：本次利润只算 B2（第 1 行不计）")
	# 顶栏紧迫 / 嫌疑加急
	_eq(main.get_node("%TopBar").tight_shown(), audit and rule == "tight", tag + "：顶栏「紧迫」标签")
	if audit and rule == "tight":
		_eq(main.get_node("%TopBar").recalc_text(), UIStrings.t("top_recalcs", [2, 3]), "时间紧迫：剩余重算 2 / 3")
	var rush_txt := UIStrings.t("susp_next_rush", [5])
	_eq(main.side_view().susp_next_text().contains(rush_txt), audit and rule == "rush",
		tag + "：嫌疑面板加急注明：" + main.side_view().susp_next_text())
	# 预览 / 详情（真鼠标悬停）
	var det: DetailPanel = main.get_node("%DetailPanel")
	_fb.move(main.cell_view(FAKE_CELL).get_global_rect().get_center())
	_eq(main.preview_text().contains(UIStrings.t("preview_excluded")), row1, tag + "：A1 预览「（不计入）」")
	var want := ""
	if row1:
		want = UIStrings.t("audit_notice_excluded", [main.data.audit_name("row1", LANG)])
	elif check:
		want = UIStrings.t("audit_notice_fake_mul", [main.data.audit_name("check", LANG), "0.5"])
	_eq(det.notice_text(), want, tag + "：悬停 A1 详情第一行")
	_eq(det.title_text(), main.cell_view(FAKE_CELL).name_text(), tag + "：详情照常显示卡面")
	if row1:
		_eq(det.notice_text(), "审计季 · 抽查首行：本格值不计入本季利润", "抽查首行：详情第一行原文")
		_fb.move(main.cell_view(1).get_global_rect().get_center())
		_eq(det.notice_text(), want, "抽查首行：悬停第 1 行的空格也有提示")
	_fb.move(main.cell_view(PLAIN_CELL).get_global_rect().get_center())
	_eq(det.notice_text(), "", tag + "：悬停 B2 没有审计提示")
	_ok(not main.preview_text().contains(UIStrings.t("preview_excluded")), tag + "：B2 预览不带「（不计入）」")
	_fb.move(FAR)


# ======================== 进入审计季 / 年初（季 4）横幅 ========================

## 打到第 1 次商店，把季改成审计季前一季、规则改成 row1，「进入下一季」→ 审计季横幅；
## 再把审计季的商店「进入下一季」→ 季 4 = 新一年，年初横幅 + 规则面板闪。
func _audit_banner_checks(main, audit_idx: int) -> void:
	main.new_run(SEED)
	t.call("_play_to_shop", main)
	_eq(main.modal_tag(), "shop", "审计横幅：先到第 1 次商店")
	if main.modal_tag() != "shop":
		return
	var h: PackedStringArray = main.banners().history
	_eq(h[h.size() - 1], UIStrings.t("banner_quota"), "过季横幅文案出现过")
	var st: RunState = main.state.clone()
	st.season_idx = audit_idx - 1
	st.audit_rule = "row1"
	main.state = st
	main.shop_next()
	_eq(main.state.season_idx, audit_idx, "进入审计季")
	h = main.banners().history
	_eq(h[h.size() - 1], "审计季 · 抽查首行：第 1 行不计利润", "进入审计季弹横幅（规则名 + 短说明）")
	for id in RULES:
		var s2: RunState = main.state.clone()
		s2.audit_rule = id
		var b := AuditMarks.audit_banner(s2)
		_ok(b.begins_with("审计季 · " + main.data.audit_name(id, LANG) + "：") and not b.ends_with("："),
			"审计季横幅文案：" + b)
	var s3: RunState = main.state.clone()
	s3.season_idx = audit_idx - 1
	_eq(AuditMarks.audit_banner(s3), "", "非审计季没有审计季横幅文案")
	# 审计季 → 商店 → 季 4（新一年）
	var s4: RunState = main.state.clone()
	s4.phase = RunState.Phase.SHOP
	s4.shop = st.shop.duplicate(true)
	main.state = s4
	main.show_shop()
	main.side_view().audit_panel().remove_theme_stylebox_override("panel")
	main.shop_next()
	_ok(main.data.is_year_start(main.state.season_idx), "审计季之后是新一年")
	h = main.banners().history
	var want := UIStrings.t("banner_year_rule", [main.data.audit_name(main.state.audit_rule, LANG)])
	_eq(h[h.size() - 1], want, "季 4 开始弹年初横幅")
	_ok(main.side_view().audit_flashing(), "季 4 年初规则面板闪黄")


# ======================== 横幅排队 ========================

func _queue_unit_checks() -> void:
	var q := BannerQueue.new()
	var p := PanelContainer.new()
	var l := Label.new()
	p.add_child(l)
	t.root.add_child(p)
	t.root.add_child(q)
	q.setup(p, l)
	var done := [0]
	q.push("A", 30.0)
	q.push("B", 0.0, func() -> void: done[0] += 1)
	_eq(q.current_text(), "A", "横幅排队：先播 A")
	_eq(q.pending_count(), 1, "横幅排队：B 在排队")
	_eq(l.text, "A", "横幅排队：B 没有盖住 A")
	q.skip()
	_eq(done[0], 1, "横幅排队：A 播完接着播 B，B 播完调回调")
	_ok(not q.is_showing() and not p.visible, "横幅排队：都播完后隐藏")
	_eq(q.history, PackedStringArray(["A", "B"]), "横幅排队：播放顺序")
	q.push("C", 30.0)
	q.push("D", 30.0, func() -> void: done[0] += 10)
	q.clear()
	_ok(not q.is_showing() and q.pending_count() == 0 and not p.visible, "横幅 clear 丢掉当前与排队的")
	_eq(done[0], 1, "横幅 clear 不调回调")
	q.queue_free()
	p.queue_free()


## 年初横幅还在播时过了季：过季横幅排在后面，商店等它播完才开。
func _queue_in_game_checks(main) -> void:
	main.year_banner_seconds = 30.0
	main.new_run(SEED)
	var year_text: String = main.banners().current_text()
	_ok(year_text.begins_with(UIStrings.t("banner_year_rule", [""])), "年初横幅在播：" + year_text)
	t.call("_play_to_shop", main)
	_eq(main.modal_tag(), "", "过季时年初横幅还在播：商店还没开")
	_eq(main.banners().current_text(), year_text, "过季横幅没有盖住年初横幅")
	_eq(main.banners().pending_count(), 1, "过季横幅在排队")
	main.banners().skip()
	_eq(main.modal_tag(), "shop", "年初横幅播完 → 过季横幅 → 商店")
	main.year_banner_seconds = 0.0
	main.new_run(SEED)
	_ok(not main.banners().is_showing(), "新开一局清掉排队的横幅")
