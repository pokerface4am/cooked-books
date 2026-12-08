class_name ScreenText
extends RefCounted
## 主界面上由状态拼出来的说明文字（纯函数）：结算页标题 / 正文、悬停格的预览行、规则正文、牌堆图标的详情。
## 从 GameController 拆出来（控制器只管调用和摆放，保持 ≤ 800 行）；冒烟测试也可直接调。
## 规则扩展 ABCF 的附加文字（读环境的牌、重算次数、结算页流派）在 AbcfText，这里只拼进去。



## 结算页标题：通关 / 出局。
static func end_title(s: RunState) -> String:
	return UIStrings.t("end_win") if s.won else UIStrings.t("end_lose")


## 结算页顶部两行：「第 N 个周期结束」+ 下个周期的剧情预告（周期 1~3 各一句，≥ 4 同一句；生涯已完结 = 无尽模式提示）。
## Top two lines of a slot run's end screen: the cycle that ended and a teaser for the next one.
static func cycle_head(cycle: int, career_done: bool) -> String:
	var next := "end_next_done" if career_done else "end_next_%d" % clampi(cycle, 1, 4)
	return UIStrings.t("end_cycle", [cycle]) + "
" + UIStrings.t(next)


## 结算页正文：原因、统计（总利润、走到哪季、假账牌、最大单格、宏数）、主要流派（stats["arch"] 有归因时）、难度与种子。
static func end_body(s: RunState) -> String:
	var reason := UIStrings.t("end_reason_win")
	match s.end_reason:
		"suspicion":
			reason = UIStrings.t("end_reason_suspicion", [s.suspicion, Run.threshold(s)])
		"quota":
			reason = UIStrings.t("end_reason_quota", [Run.season_name(s, UIStrings.lang),
				NumberFormat.fmt(s.season_profit), NumberFormat.fmt(Run.quota(s))])
		"hand_over":
			reason = UIStrings.t("end_reason_hand_over")
	var stats := UIStrings.t("end_stats", [NumberFormat.fmt(float(s.stats["total_profit"])),
		Run.season_name(s, UIStrings.lang), int(s.stats["fakes_placed"]), NumberFormat.fmt(float(s.stats["max_cell"])),
		s.macros.size()])
	var arch := AbcfText.arch_line(s.stats)
	if arch != "":
		stats += "\n" + arch
	return reason + "\n\n" + stats + "\n" + UIStrings.t("top_difficulty", [UIStrings.difficulty_name(s.difficulty)]) \
		+ UIStrings.t("tip_note_sep") + UIStrings.t("end_seed", [s.seed])


## 悬停格 i 的预览：{"text": 底部预览行, "deps": 它喂给的格}。i < 0 = 默认引导。不显示全表结果。
## 当前值按「按回车后」那次重算的环境算（Run.preview_cell 用 EvalEnv.for_state）；读环境的牌在值后加短标签（AbcfText.env_tag）。
static func preview(s: RunState, i: int) -> Dictionary:
	if i < 0 or s == null:
		return {"text": UIStrings.t("preview_default"), "deps": PackedInt32Array(), "cell": -1}
	var name_i := UIStrings.cell_name(i)
	var card: int = s.board[i]
	if card < 0:
		return {"text": UIStrings.t("preview_empty", [name_i]), "deps": PackedInt32Array(), "cell": i}
	var p := Run.preview_cell(s, i)
	var deps: PackedInt32Array = p["dependents"]
	var names := PackedStringArray()
	for j in deps:
		names.append(UIStrings.cell_name(j))
	var feeds := UIStrings.t("preview_feeds_none") if names.is_empty() \
		else UIStrings.t("preview_feeds", [UIStrings.t("list_sep").join(names)])
	var db: CardDB = s.data.cards
	var value := NumberFormat.fmt(float(p["value"]))
	value += AbcfText.env_tag(s, i)
	if AuditMarks.excluded(AuditMarks.of(s), i):
		value += UIStrings.t("preview_excluded")
	var text := UIStrings.t("preview_cell", [name_i, db.name(card, UIStrings.lang), FormulaText.render(db, card, UIStrings.lang),
		value, feeds])
	return {"text": text, "deps": deps, "cell": i}


## 悬停格的详情面板 payload：有牌 → 卡面（附注格名）；空格 → 引导（{}）。
## 审计季里该格受规则影响时带 "audit" 提示行（空格也带，例如抽查首行的空格）。
## 有牌时带 "extra"（AbcfText.cell_extra：已重算 N 次 / 读环境的说明；没有就是 ""）。
static func cell_tip(s: RunState, cell: int, card: int) -> Dictionary:
	if s == null:
		return {}
	var notice := AuditMarks.cell_notice(s, cell)
	if card >= 0:
		return {"card": card, "note": UIStrings.cell_name(cell), "audit": notice, "extra": AbcfText.cell_extra(s, cell)}
	if notice != "":
		var name_i := UIStrings.cell_name(cell)
		return {"title": name_i, "body": UIStrings.t("preview_empty", [name_i]), "audit": notice}
	return {}


## 底部提示行（没有 toast 时）：动画中 / 非出牌阶段 / 选着手牌 / 默认出牌提示。
static func hint(s: RunState, animating: bool, selected: int) -> String:
	if animating:
		return UIStrings.t("hint_anim")
	if s == null or s.phase != RunState.Phase.PLAY:
		return ""
	if selected >= 0 and selected < s.hand.size():
		return UIStrings.t("hint_selected", [s.data.cards.name(int(s.hand[selected]["card"]), UIStrings.lang)])
	return UIStrings.t("hint_play", [s.turn_placements.size(), Run.rules_for(s).place_max])


## 规则正文：第一条是表头含义（company.json 的 axis_help，读不到就省略），最后一条是牌库洗回。
static func rules(help: UIHelp) -> String:
	var parts := PackedStringArray()
	if help != null and help.axis_help != "":
		parts.append(UIStrings.t("rules_axis", [help.axis_help]))
	parts.append(UIStrings.t("rules_body"))
	parts.append(UIStrings.t("rules_deck"))
	return "\n\n".join(parts)


## 牌堆图标的详情：张数 + 这一堆怎么流转。which = "deck" / "discard"。
static func pile_tip(s: RunState, which: String) -> Dictionary:
	if s == null:
		return {}
	var key := "draw" if which == "deck" else "discard"
	var n := s.deck.size() if which == "deck" else s.discard.size()
	return {"title": UIStrings.t("pile_%s_title" % key, [n]), "body": UIStrings.t("pile_%s_body" % key)}
