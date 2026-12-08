class_name AbcfText
extends RefCounted
## 2026-10-17 规则扩展 ABCF 的界面文字（纯函数，顶栏 / 格子 / 详情 / 预览 / 结算页共用）：
##   A 评级：顶栏「评级 +25%」、按回车后的预览、悬停来源明细（合规牌 / 满行 / 同名成套 / 上限）
##   B 读环境的牌（洗钱 / 胆大 / 年终盘点 / 滚存）：预览行的短标签「（随嫌疑变化）」+ 详情里「按当前嫌疑 / 本季 / 次数」的说明
##   C 跨季：格子角落「×N」（已重算 N 次）只对滚存（ACCUM）或「长期挂账」生效时显示
##   结算页「主要流派」：读 RunState.stats["arch"]（Archetype 的 7 类归因；缺失 / 形状不对 / 全 0 不显示）
## 评级合计一律取 Evaluator.rating（与 Run.recalc 同一个函数），这里只为「来源明细」按同一口径数张数。
## UI text for the ABCF rule extension: rating (A), env-reading cards (B), recalc counters (C), end-screen archetype.

## 第二流派至少要有第一流派的这个比例才一起列出（免得 1% 的零头也算「主要」）。
const ARCH_SECOND_MIN := 0.5


## 评级 / 比例 → 「+25%」「+12.5%」「+0%」。Rating as a signed percentage.
static func pct(x: float) -> String:
	var v := snappedf(x * 100.0, 0.1)
	return ("-" if v < 0.0 else "+") + FormulaText.num(absf(v)) + "%"


## 按当前表格「按回车后」的评级（Run.recalc 用的是同一个函数、同一张表，所以预览 == 回车后的真实值）。
static func next_rating(s: RunState) -> float:
	return Evaluator.rating(s.board, s.data.cards, Run.rules_for(s))


## 评级来源计数 {clean, rows, sets}：与 Evaluator.rating 同一口径（幻影也算；只看牌不看值）。
## Rating source counts, same rules as Evaluator.rating.
static func sources(board: PackedInt32Array, db: CardDB, rules: RuleSet) -> Dictionary:
	var n_cards := db.count()
	var cnt := {}
	var clean := 0
	var rows := 0
	var sets := 0
	for r in Evaluator.ROWS:
		var full := true
		for c in Evaluator.COLS:
			var card: int = board[r * Evaluator.COLS + c]
			if card < 0 or card >= n_cards:
				full = false
				continue
			if db.role(card) == CardDB.Role.CLEAN:
				clean += 1
			cnt[card] = int(cnt.get(card, 0)) + 1
			if int(cnt[card]) == rules.rating_set_min:
				sets += 1
		if full:
			rows += 1
	return {"clean": clean, "rows": rows, "sets": sets}


## 顶栏评级的悬停详情：标题 = 上次重算的评级；正文 = 按回车后的评级（含上限）、三种来源明细、口径一句。
## 详情面板固定 7 行，所以正文压在 5 行左右（冒烟测试检查放得下）。
static func rating_tip(s: RunState) -> Dictionary:
	if s == null or s.data == null:
		return {}
	var rules := Run.rules_for(s)
	var src := sources(s.board, s.data.cards, rules)
	var nxt := Evaluator.rating(s.board, s.data.cards, rules)
	var raw := float(src["clean"]) * rules.rating_clean + float(src["rows"]) * rules.rating_row \
		+ float(src["sets"]) * rules.rating_set
	var lines := PackedStringArray()
	var capped := UIStrings.t("rating_capped") if raw > rules.rating_cap else ""
	lines.append(UIStrings.t("rating_tip_next", [pct(nxt), pct(rules.rating_cap), capped]))
	lines.append(UIStrings.t("rating_src_clean", [int(src["clean"]), pct(float(src["clean"]) * rules.rating_clean)]))
	lines.append(UIStrings.t("rating_src_rows", [int(src["rows"]), pct(float(src["rows"]) * rules.rating_row)]))
	lines.append(UIStrings.t("rating_src_sets", [rules.rating_set_min, int(src["sets"]),
		pct(float(src["sets"]) * rules.rating_set)]))
	lines.append(UIStrings.t("rating_tip_formula"))
	return {"title": UIStrings.t("top_rating", [pct(s.last_rating)]), "body": "\n".join(lines)}


## 格子角落「×N」要显示的 N（0 = 不显示）：有牌、已重算过，且这张是滚存（ACCUM）或「长期挂账」生效（keep_year）。
## keep_year 由调用方每次 render 算一次（Run.rules_for(s).board_keep_year），不在每格里重编译规则。
static func ticks_shown(s: RunState, cell: int, keep_year: bool) -> int:
	var card: int = s.board[cell]
	if card < 0 or cell >= s.board_ticks.size():
		return 0
	var n: int = s.board_ticks[cell]
	if n <= 0:
		return 0
	return n if keep_year or s.data.cards.ops[card] == CardDB.Op.ACCUM else 0


## 胆大（IF_SUSP，第 3 轮连续版）的详情说明。字符串表由别的任务在改，这里先用 pick 内联中英文。
const ENV_SUSP_SCALE := {
	"zh": "嫌疑 %d / 阈值 %d：当前左格 ×%s。随嫌疑变化。",
	"en": "Suspicion %d / limit %d: left ×%s now. Changes with suspicion.",
}


## 胆大当前倍率 = k2 + k × min(1, 嫌疑 / 阈值)（与 Evaluator 的 IF_SUSP 同一公式）。
## Current IF_SUSP multiplier, same formula as the evaluator.
static func susp_scale(db: CardDB, card: int, susp: int, thr: int) -> float:
	var r := clampf(float(susp) / float(thr), 0.0, 1.0) if thr > 0 else 0.0
	return db.k2s[card] + db.ks[card] * r


## 表上第 cell 格的牌若读表外状态，给出它在当前状态下的说明（预览 / 详情用；值都是「按回车后」那次重算的环境，
## 同 EvalEnv.for_state）。空格、不读环境的牌返回 ""。
## Note for a board card that reads off-board state, in terms of the environment the next recalc will use.
static func env_note(s: RunState, cell: int) -> String:
	if s == null or cell < 0 or cell >= s.board.size() or s.board[cell] < 0:
		return ""
	var card: int = s.board[cell]
	var db: CardDB = s.data.cards
	match db.ops[card]:
		CardDB.Op.SUSP_MUL:
			return UIStrings.t("env_susp", [s.suspicion])
		CardDB.Op.IF_SUSP:
			var thr: int = Run.threshold(s)
			return UIStrings.pick(ENV_SUSP_SCALE) % [s.suspicion, thr,
				FormulaText.num(snappedf(susp_scale(db, card, s.suspicion, thr), 0.01))]
		CardDB.Op.IF_AUDIT:
			return UIStrings.t("env_audit_on" if s.data.is_audit_season(s.season_idx) else "env_audit_off")
		CardDB.Op.ACCUM:
			return UIStrings.t("env_accum", [next_ticks_at(s, cell)])
	return ""


## 底部预览行里跟在当前值后面的短标签（预览行一行、超长截断，所以只放短标签；完整说明在详情面板 env_note）。
## Short tag after the value on the (single-line, clipped) preview row; the full note goes to the detail panel.
static func env_tag(s: RunState, cell: int) -> String:
	if s == null or cell < 0 or cell >= s.board.size() or s.board[cell] < 0:
		return ""
	match s.data.cards.ops[s.board[cell]]:
		CardDB.Op.SUSP_MUL, CardDB.Op.IF_SUSP:
			return UIStrings.t("env_tag_susp")
		CardDB.Op.IF_AUDIT:
			return UIStrings.t("env_tag_audit")
		CardDB.Op.ACCUM:
			return UIStrings.t("env_tag_accum")
	return ""


## 悬停格详情的附加行：「已重算 N 次」（同角落 ×N 的条件）+ 读环境的说明；没有就是 ""。
static func cell_extra(s: RunState, cell: int) -> String:
	if s == null or cell < 0 or cell >= s.board.size() or s.board[cell] < 0:
		return ""
	var lines := PackedStringArray()
	var n := ticks_shown(s, cell, Run.rules_for(s).board_keep_year)
	if n > 0:
		lines.append(UIStrings.t("detail_ticks", [n]))
	var env := env_note(s, cell)
	if env != "":
		lines.append(env)
	return "\n".join(lines)


## 结算页「主要流派：乘数链 62% / 评级 21%」：读 stats["arch"]（Archetype 的 7 类累计利润，下标 = Archetype.KEYS），
## 按 Archetype.shares 的占比在六类（基础除外）里取第一名，第二名 ≥ 第一名 × ARCH_SECOND_MIN 时一起列。
## stats 没有 arch、形状不对、或六类都 ≤ 0 → ""（不显示这行）。非数字 / NaN 的项按 0。
## End-screen archetype line from stats["arch"] (Archetype order); "" when there is no usable attribution.
static func arch_line(stats: Dictionary) -> String:
	var acc := _arch_acc(stats.get("arch"))
	if acc.is_empty():
		return ""
	var sh := Archetype.shares(acc)
	var best := -1
	var second := -1
	for k in range(1, Archetype.COUNT):
		if sh[k] <= 0.0:
			continue
		if best < 0 or sh[k] > sh[best]:
			second = best
			best = k
		elif second < 0 or sh[k] > sh[second]:
			second = k
	if best < 0:
		return ""
	var items := PackedStringArray([_arch_item(best, sh[best])])
	if second >= 0 and sh[second] >= sh[best] * ARCH_SECOND_MIN:
		items.append(_arch_item(second, sh[second]))
	return UIStrings.t("end_arch", [UIStrings.t("arch_sep").join(items)])


static func _arch_item(k: int, share: float) -> String:
	return UIStrings.t("arch_item", [UIStrings.t("arch_" + Archetype.KEYS[k]), FormulaText.num(roundf(share * 100.0))])


## stats["arch"] → 7 个 float 的 Array；不是 Array / 长度不对 → []。非数字或 NaN 记 0。
static func _arch_acc(v: Variant) -> Array:
	if not (v is Array) or (v as Array).size() != Archetype.COUNT:
		return []
	var out: Array = []
	for x in v:
		var f := float(x) if (x is float or x is int) else 0.0
		out.append(f if f == f else 0.0)
	return out


## 表上第 cell 格下一次重算时的次数（= EvalEnv.next_ticks 的那一格：已有次数 + 1；空格 0）。
static func next_ticks_at(s: RunState, cell: int) -> int:
	if cell < 0 or cell >= s.board.size() or s.board[cell] < 0:
		return 0
	return (s.board_ticks[cell] if cell < s.board_ticks.size() else 0) + 1
