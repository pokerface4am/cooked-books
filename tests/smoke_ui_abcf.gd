extends RefCounted
## smoke_ui.gd 的一部分：2026-10-17 规则扩展 ABCF 的界面接入。由 smoke_ui.gd 构造并调用（共享它的 _ok / _eq 计数）。
## 做法同 smoke_audit：开局后克隆状态、直接摆盘面注入，再走控制器的重算 / 悬停。数值一律从 RuleSet / 状态读，不写死。
##   rating   第 1 行 3 张合规（同名成套）+ 2 张零售填满 → 顶栏「评级 +0% → +x%」与悬停来源行；重算后评级 == 预览、
##            顶栏「评级 +x%」；动画最后一格的累计值 == last_tick（已乘 1 + 评级）
##   ticks    滚存格「×1」→ 再重算「×2」、详情「已重算 2 次」；普通牌不显示；长期挂账生效时普通牌也显示
##   negative 坏账格值为负、红色；只放坏账重算 → 季利润为负：进度条 0、季利润 / 本次利润红字
##   env      胆大 / 洗钱 / 年终盘点 / 滚存：预览当前值后带短标签、详情第一行是完整说明；预览值 == 重算后的值
##   formula  6 张新牌的公式在格子、详情、弹窗 tooltip 里与 FormulaText 一致（中英）
##   end      结算页「主要流派」：stats 无 arch / 形状不对 / 六类全 0 时不显示、有时显示占比
##   english  切英文后以上文字都是英文；英文 / 中文下大数 + 预览箭头时整窗不超出 960×540
## Smoke checks for the ABCF UI: rating label + sources, recalc counters, negatives, env notes, formulas, end line.

const SEED := 2
const CHARITY := "charity"   ## 合规、=0、不引用格：只贡献评级，不贡献利润（免得盘面意外达标过季）
const NEW_CARDS := ["launder", "bold", "yearend", "rollover", "baddebt", "losscarry"]

var t: SceneTree


func _init(tree: SceneTree) -> void:
	t = tree


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func checks(main) -> void:
	await _rating_checks(main)
	await _ticks_checks(main)
	await _negative_checks(main)
	await _env_checks(main)
	_formula_checks(main, "zh")
	_end_checks(main)
	main.set_language("en")
	await _english_checks(main)
	_formula_checks(main, "en")
	main.set_language("zh")
	await _width_checks(main, "zh")


# ======================== 盘面注入 ========================

## 新开一局，按 {格号: 牌 id} 摆盘（都算上回合的旧牌），返回注入后的状态（已 render）。
func _setup(main, layout: Dictionary, macros: PackedStringArray = PackedStringArray()) -> RunState:
	main.new_run(SEED)
	var st: RunState = main.state.clone()
	var db: CardDB = main.data.cards
	for cell in layout:
		st.set_cell(int(cell), db.index_of(String(layout[cell])), st.next_uid, -1, false)
		st.next_uid += 1
	st.macros = macros
	main.state = st
	main.selected = -1
	main.render()
	return st


## 第 1 行：A1~C1 合规（同名 3 张）、D1 E1 零售 → 合规 3、满行 1、成套 1。
func _rating_layout() -> Dictionary:
	return {0: CHARITY, 1: CHARITY, 2: CHARITY, 3: "retail", 4: "retail"}


## 回车重算并跳完动画；返回动画期间顶栏收到的本次利润序列。
func _recalc(main) -> Array:
	var seen: Array = []
	var anim: RecalcAnimator = main.get_node("%Animator")
	var cb := func(tick: float, _sp: float) -> void: seen.append(tick)
	anim.tick_changed.connect(cb)
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	main.skip_animation()
	anim.tick_changed.disconnect(cb)
	await t.process_frame
	return seen


func _top(main) -> TopBar:
	return main.get_node("%TopBar")


func _detail(main) -> DetailPanel:
	return main.get_node("%DetailPanel")


func _hover_cell(main, i: int) -> void:
	main.cell_view(i).mouse_entered.emit()


# ======================== A 评级 ========================

func _rating_checks(main) -> void:
	var st := _setup(main, _rating_layout())
	var rules := Run.rules_for(st)
	var src := AbcfText.sources(st.board, st.data.cards, rules)
	_eq([int(src["clean"]), int(src["rows"]), int(src["sets"])], [3, 1, 1], "评级来源计数：合规 3 / 满行 1 / 成套 1")
	var want := Evaluator.rating(st.board, st.data.cards, rules)
	_ok(is_equal_approx(want, Evaluator.rating_of(3, 1, 1, rules)), "AbcfText 计数与 Evaluator.rating 同口径")
	_ok(want > 0.0, "评级 > 0（规则开着）：%s" % AbcfText.pct(want))
	var top := _top(main)
	_eq(top.rating_text(), UIStrings.t("top_rating", ["+0%"]) + UIStrings.t("top_rating_next", [AbcfText.pct(want)]),
		"重算前顶栏：评级 +0% → 预览")
	top.rating_label().mouse_entered.emit()
	var det := _detail(main)
	_eq(det.title_text(), UIStrings.t("top_rating", ["+0%"]), "评级悬停：标题 = 上次重算的评级")
	var body := det.help_text()
	for line in [UIStrings.t("rating_tip_next", [AbcfText.pct(want), AbcfText.pct(rules.rating_cap), ""]),
			UIStrings.t("rating_src_clean", [3, AbcfText.pct(3.0 * rules.rating_clean)]),
			UIStrings.t("rating_src_rows", [1, AbcfText.pct(rules.rating_row)]),
			UIStrings.t("rating_src_sets", [rules.rating_set_min, 1, AbcfText.pct(rules.rating_set)])]:
		_ok(body.contains(line), "评级悬停含来源行「%s」：%s" % [line, body.replace("\n", " | ")])
	await t.process_frame
	_ok(det.get_node("Clip").get_child(0).get_combined_minimum_size().y <= det.content_height() + 0.5,
		"评级悬停的明细放得进详情面板固定高度")
	top.rating_label().mouse_exited.emit()
	var full: RunState = st.clone()
	for i in Evaluator.N:
		full.set_cell(i, st.data.cards.index_of(CHARITY), 900 + i, -1, false)
	var capped := String(AbcfText.rating_tip(full).get("body", ""))
	_ok(capped.contains(UIStrings.t("rating_capped")) and capped.contains(AbcfText.pct(rules.rating_cap)),
		"满表合规：来源超过上限时标「已封顶」")
	var seen := await _recalc(main)
	var s: RunState = main.state
	_eq(s.phase, RunState.Phase.PLAY, "评级盘面重算后仍在出牌阶段")
	_ok(is_equal_approx(s.last_rating, want), "回车后评级 %s == 预览 %s" % [s.last_rating, want])
	_eq(top.rating_text(), UIStrings.t("top_rating", [AbcfText.pct(want)]), "重算后顶栏「评级 +x%」，无箭头")
	_ok(seen.size() >= 2 and is_equal_approx(float(seen[seen.size() - 2]), s.last_tick),
		"动画最后一格累计值 == last_tick（含评级）：%s" % str(seen.slice(-3)))
	_ok(top.rating_label().get_theme_color("font_color") == UIPalette.CLEAN_INK, "评级非 0：绿色")
	main.new_run(SEED)
	_eq(top.rating_text(), UIStrings.t("top_rating", ["+0%"]), "新局空表：评级 +0%，无箭头")
	_ok(top.rating_label().get_theme_color("font_color") == UIPalette.MUTED, "评级 0：灰色")


# ======================== C 重算次数 ========================

func _ticks_checks(main) -> void:
	_setup(main, {0: "retail", 5: "rollover"})
	_eq(main.cell_view(5).ticks_text(), "", "滚存未重算：不显示 ×N")
	await _recalc(main)
	_eq(main.cell_view(5).ticks_text(), UIStrings.t("cell_ticks", [1]), "滚存重算 1 次：×1")
	_eq(main.cell_view(0).ticks_text(), "", "普通牌（无长期挂账）不显示 ×N")
	await _recalc(main)
	var s: RunState = main.state
	_eq(s.board_ticks[5], 2, "滚存格 board_ticks == 2")
	_eq(main.cell_view(5).ticks_text(), UIStrings.t("cell_ticks", [2]), "再重算：×2")
	_hover_cell(main, 5)
	_ok(_detail(main).help_text().contains(UIStrings.t("detail_ticks", [2])), "滚存详情含「已重算 2 次」")
	main.cell_view(5).mouse_exited.emit()
	# 长期挂账（carry）生效：普通牌也显示
	var st: RunState = main.state.clone()
	st.macros = PackedStringArray(["carry"])
	main.state = st
	main.render()
	_ok(Run.rules_for(st).board_keep_year, "注入长期挂账后 board_keep_year")
	_eq(main.cell_view(0).ticks_text(), UIStrings.t("cell_ticks", [st.board_ticks[0]]), "长期挂账：普通牌也显示 ×N")


# ======================== F 负值 ========================

func _negative_checks(main) -> void:
	_setup(main, {0: "baddebt"})
	await _recalc(main)
	var s: RunState = main.state
	var cv: CellView = main.cell_view(0)
	_ok(s.values[0] < 0.0, "坏账格值为负：%s" % s.values[0])
	_eq(cv.value_text(), NumberFormat.fmt(s.values[0]), "负值显示 = NumberFormat（ASCII 负号）")
	_ok(cv.value_text().begins_with("-"), "负值以 - 开头：" + cv.value_text())
	_ok(cv.value_is_red(), "负值格红色")
	_ok(not main.cell_view(1).value_is_red(), "空格不红")
	var top := _top(main)
	_ok(s.season_profit < 0.0, "只放坏账：季利润为负 %s" % s.season_profit)
	_eq(top.profit_bar().value, 0.0, "季利润为负：进度条 0")
	_ok(top.profit_label().get_theme_color("font_color") == UIPalette.DANGER, "季利润为负：红字")
	_ok(top.tick_label().get_theme_color("font_color") == UIPalette.DANGER, "本次利润为负：红字")
	main.new_run(SEED)
	_ok(top.profit_label().get_theme_color("font_color") != UIPalette.DANGER, "新局季利润 0：不红")


# ======================== B 读环境的牌 ========================

func _env_checks(main) -> void:
	var st := _setup(main, {10: "retail", 11: "bold", 12: "launder", 13: "yearend", 15: "rollover"})
	st = main.state.clone()
	st.suspicion = 60
	main.state = st
	main.render()
	var db: CardDB = st.data.cards
	# 胆大连续版（第 3 轮）：详情显示当前倍率 k2 + k × min(1, 嫌疑 / 阈值)
	var bi := db.index_of("bold")
	var thr := Run.threshold(st)
	var mult := db.k2s[bi] + db.ks[bi] * minf(1.0, 60.0 / float(thr))
	var notes := {
		11: UIStrings.pick(AbcfText.ENV_SUSP_SCALE) % [60, thr, FormulaText.num(snappedf(mult, 0.01))],
		12: UIStrings.t("env_susp", [60]),
		13: UIStrings.t("env_audit_off"),
		15: UIStrings.t("env_accum", [1]),
	}
	var tags := {11: "env_tag_susp", 12: "env_tag_susp", 13: "env_tag_audit", 15: "env_tag_accum"}
	var before := {}
	for i in notes:
		main.hover_cell(i)
		var value := NumberFormat.fmt(float(Run.preview_cell(st, i)["value"]))
		_ok(main.preview_text().contains(value + UIStrings.t(tags[i])),
			"%s 预览当前值后带短标签：%s" % [UIStrings.cell_name(i), main.preview_text()])
		_ok(_tag_fits(main, UIStrings.t(tags[i])), "%s 预览行的短标签没被截断" % UIStrings.cell_name(i))
		_hover_cell(main, i)
		_ok(_detail(main).help_text().begins_with(notes[i]), "%s 详情第一行是环境说明" % UIStrings.cell_name(i))
		main.cell_view(i).mouse_exited.emit()
		before[i] = float(Run.preview_cell(st, i)["value"])
	main.hover_cell(10)
	var plain: String = main.preview_text()
	_ok(tags.values().all(func(k: String) -> bool: return not plain.contains(UIStrings.t(k))), "普通牌预览不带标签：" + plain)
	main.unhover_cell(10)
	await _recalc(main)
	var s: RunState = main.state
	for i in before:
		_ok(is_equal_approx(s.values[i], float(before[i])), "%s 预览值 %s == 重算后 %s" % [UIStrings.cell_name(i),
			before[i], s.values[i]])


## 预览行（单行、超长截断）从开头到 tag 结尾的排版宽度不超过标签宽度。
func _tag_fits(main, tag: String) -> bool:
	var l: Label = main.get_node("%PreviewLabel")
	var k := l.text.find(tag)
	var font := l.get_theme_font("font")
	if k < 0 or font == null:
		return false
	var w := font.get_string_size(l.text.left(k + tag.length()), HORIZONTAL_ALIGNMENT_LEFT, -1,
		l.get_theme_font_size("font_size")).x
	return w <= l.size.x


# ======================== 公式文本 ========================

func _formula_checks(main, lang: String) -> void:
	var layout := {}
	for k in NEW_CARDS.size():
		layout[5 + k] = NEW_CARDS[k]
	_setup(main, layout)
	var db: CardDB = main.data.cards
	for k in NEW_CARDS.size():
		var card := db.index_of(NEW_CARDS[k])
		var want := FormulaText.render(db, card, lang)
		_ok(want.begins_with("=") and not want.contains("{"), "%s/%s 公式渲染完整：%s" % [lang, NEW_CARDS[k], want])
		_eq(main.cell_view(5 + k).formula_text(), want, "%s 格子公式 %s" % [lang, NEW_CARDS[k]])
		_hover_cell(main, 5 + k)
		_eq(_detail(main).formula_text(), want, "%s 详情公式 %s" % [lang, NEW_CARDS[k]])
		main.cell_view(5 + k).mouse_exited.emit()
		main.tooltip().show_for(main.cell_view(5 + k), {"card": card})
		_eq(main.tooltip().formula_text(), want, "%s 弹窗 tooltip 公式 %s" % [lang, NEW_CARDS[k]])
		main.tooltip().hide_tip()


# ======================== 结算页流派 ========================

## stats["arch"] 是 Archetype 的 7 类累计利润（下标 = Archetype.KEYS：base, mul, cond, rating, susp, carry, neg）。
func _end_checks(main) -> void:
	var s: RunState = main.state.clone()
	var head := UIStrings.t("end_arch", [""])
	s.stats.erase("arch")
	_ok(not ScreenText.end_body(s).contains(head), "stats 没有 arch：结算页不崩、不显示流派行")
	s.stats["arch"] = "bad"
	_ok(not ScreenText.end_body(s).contains(head), "arch 形状不对：不显示")
	s.stats["arch"] = [100.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	_ok(not ScreenText.end_body(s).contains(head), "六类全 0（只有基础）：不显示")
	s.stats["arch"] = [10.0, 55.0, 0.0, 35.0, 0.0, "x", NAN]
	var want := UIStrings.t("end_arch", [_item("mul", 0.55) + UIStrings.t("arch_sep") + _item("rating", 0.35)])
	_ok(ScreenText.end_body(s).contains(want), "结算页「%s」：%s" % [want, ScreenText.end_body(s)])
	s.stats["arch"] = [10.0, 80.0, 0.0, 10.0, 0.0, 0.0, 0.0]
	_ok(ScreenText.end_body(s).contains(UIStrings.t("end_arch", [_item("mul", 0.8)]) + "\n"),
		"第二名不足第一名一半：只列第一名")


static func _item(key: String, share: float) -> String:
	return UIStrings.t("arch_item", [UIStrings.t("arch_" + key), FormulaText.num(roundf(share * 100.0))])


# ======================== 英文 ========================

func _english_checks(main) -> void:
	_setup(main, _rating_layout())
	var top := _top(main)
	_ok(top.rating_text().begins_with("Rating +0%→+"), "英文顶栏评级：" + top.rating_text())
	top.rating_label().mouse_entered.emit()
	var body := _detail(main).help_text()
	_ok(body.contains("Compliance cards 3") and body.contains("Full rows 1") and body.contains("(cap +"),
		"英文评级来源：" + body.replace("\n", " | "))
	_ok(not _has_cjk(body + _detail(main).title_text()), "英文评级悬停不含中文")
	top.rating_label().mouse_exited.emit()
	_setup(main, {0: "retail", 5: "rollover", 6: "baddebt"})
	await _recalc(main)
	_eq(main.cell_view(5).ticks_text(), "×1", "英文 ×N")
	_hover_cell(main, 5)
	var help := _detail(main).help_text()
	_ok(help.begins_with("Recalcs so far: 1.") and not _has_cjk(help), "英文详情：" + help.replace("\n", " | "))
	main.cell_view(5).mouse_exited.emit()
	main.hover_cell(5)
	_ok(main.preview_text().contains(" (grows each recalc)") and not _has_cjk(main.preview_text()),
		"英文预览：" + main.preview_text())
	main.unhover_cell(5)
	_ok(main.cell_view(6).value_is_red(), "英文下负值仍红")
	var s := main.state.clone() as RunState
	s.stats["arch"] = [0.0, 0.0, 0.0, 0.0, 0.0, 5.0, 0.0]
	_ok(ScreenText.end_body(s).contains("Main style: Carry-over 100%"), "英文结算流派：" + ScreenText.end_body(s))
	await _width_checks(main, "en")


## 最宽的顶栏：大数（8 字符是 NumberFormat 的上限）+ 6 位种子 + 末季目标 + 评级预览箭头；普通季与审计季 2（「紧迫」）
## 各量一次，整窗最小宽度不超出 960 - 12。Widest top bar: max-length numbers, 6-digit seed, last quota, rating arrow.
func _width_checks(main, lang: String) -> void:
	var n: int = main.data.season_count()
	for cfg in [[n - 2, ""], [n - 1, "tight"]]:
		_setup(main, _rating_layout())
		var st: RunState = main.state.clone()
		st.season_idx = int(cfg[0])
		if String(cfg[1]) != "":
			st.audit_rule = String(cfg[1])
		st.seed = 999999
		st.season_profit = 9.99e14
		st.last_tick = 9.99e14
		st.last_rating = 0.05
		main.state = st
		main.render()
		await t.process_frame
		await t.process_frame
		var tag := "%s/季 %d" % [lang, st.season_idx]
		_ok(_top(main).rating_text().contains("→"), tag + " 宽度检查时带预览箭头")
		_eq(_top(main).tight_shown(), String(cfg[1]) == "tight", tag + " 「紧迫」标签")
		var vp: Vector2 = main.get_viewport_rect().size
		var need: Vector2 = (main.get_node("%Window") as Control).get_combined_minimum_size()
		_ok(need.x <= vp.x - 12.0 + 0.5, tag + " 顶栏最宽时整窗最小宽 %s 不超出 960" % need.x)


static func _has_cjk(s: String) -> bool:
	for k in s.length():
		var c := s.unicode_at(k)
		if (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0x3000 and c <= 0x303F) or (c >= 0xFF00 and c <= 0xFFEF):
			return true
	return false
