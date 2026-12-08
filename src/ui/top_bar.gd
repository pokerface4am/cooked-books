class_name TopBar
extends HBoxContainer
## 顶栏（main.tscn 的 TopBar 节点）：年 · 季、董事会目标、季利润进度、本次利润、评级、剩余重算、难度、种子。
## 宽度：960 宽、英文、最长数字（8 字符）+ 6 位种子 + 审计季「紧迫」+ 评级箭头时仍放得下（smoke_ui_abcf 量），
## 为此进度条最小宽 64、间距 10、英文串压短（Target / Profit）。Width budget is checked by smoke_ui_abcf.
## 从 GameController 拆出来；重算动画逐格更新本次利润 / 季利润时也走 render()。
## 审计季「时间紧迫」：剩余重算旁多一个红底白字「紧迫」小标签（AuditMarks.of(s).tight），其余时候隐藏。
## 评级（2026-10-17 规则扩展 A）：「本次利润」右边「评级 +25%」= 上次重算的评级（0 时灰色）；出牌阶段按回车后的评级
## 与之不同时接「→+40%」（Evaluator.rating(当前表)，与 Run.recalc 同一函数）。悬停 → 详情面板列来源（AbcfText）。
## 重算动画中显示动画目标状态的评级（逐格累加的本次利润已乘 1 + 评级）。
## 负值（规则扩展 F）：季利润 / 本次利润为负时字变红，进度条按 0。
## Rating label next to "this recalc" (grey at 0, "→ next" preview while playing); negative profits in red.


@onready var _season_label: Label = %SeasonLabel
@onready var _quota_label: Label = %QuotaLabel
@onready var _profit_label: Label = %ProfitLabel
@onready var _profit_bar: ProgressBar = %ProfitBar
@onready var _tick_label: Label = %TickLabel
@onready var _recalc_label: Label = %RecalcLabel
@onready var _diff_label: Label = %DiffLabel
@onready var _seed_label: Label = %SeedLabel

var _tight: Label = null
var _rating: Label = null
var _state: RunState = null


func _ready() -> void:
	_tight = Label.new()
	_tight.name = "TightLabel"
	_tight.text = UIStrings.t("top_tight")
	_tight.theme_type_variation = "SmallLabel"
	_tight.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_tight.add_theme_color_override("font_color", UIPalette.WHITE)
	# 只留左右内边距：出现 / 消失时不改变顶栏高度（表格不跳）
	var sb := UIPalette.box(UIPalette.DANGER, UIPalette.DANGER, 0, 0)
	sb.content_margin_left = 3
	sb.content_margin_right = 3
	_tight.add_theme_stylebox_override("normal", sb)
	_tight.visible = false
	add_child(_tight)
	move_child(_tight, _recalc_label.get_index() + 1)
	_rating = Label.new()
	_rating.name = "RatingLabel"
	_rating.mouse_filter = Control.MOUSE_FILTER_STOP
	_rating.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(_rating)
	move_child(_rating, _tick_label.get_index() + 1)


## 评级标签悬停 → 详情面板列来源。Hovering the rating label fills the detail panel.
func set_detail(d: DetailPanel) -> void:
	d.attach(_rating, func() -> Dictionary: return AbcfText.rating_tip(_state))


## 重算动画「本次利润」落定时的抖动目标。
## 切语言：只建一次的「紧迫」标签重设文本（其余由下一次 render 重写）。
func retext() -> void:
	_tight.text = UIStrings.t("top_tight")


func tick_label() -> Label:
	return _tick_label


func rating_label() -> Label:
	return _rating


func rating_text() -> String:
	return _rating.text


func profit_label() -> Label:
	return _profit_label


func profit_bar() -> ProgressBar:
	return _profit_bar


func difficulty_text() -> String:
	return _diff_label.text


func recalc_text() -> String:
	return _recalc_label.text


## 「紧迫」标签是否显示（审计季 · 时间紧迫）。
func tight_shown() -> bool:
	return _tight.visible


## anim_target：重算动画中的目标状态（评级取它的；null = 不在动画中，评级取 s 的并显示回车后预览）。
func render(s: RunState, tick: float, season_profit: float, anim_target: RunState = null) -> void:
	_state = s
	var q := Run.quota(s)
	var per := Run.recalcs_per_season(s)
	_season_label.text = UIStrings.t("top_season", [year_of(s), Run.season_name(s, UIStrings.lang)])
	_quota_label.text = UIStrings.t("top_quota", [NumberFormat.fmt(q)])
	_profit_label.text = UIStrings.t("top_profit", [NumberFormat.fmt(season_profit), NumberFormat.fmt(q)])
	_profit_bar.max_value = maxf(1.0, float(q))
	_profit_bar.value = clampf(season_profit, 0.0, float(q))
	_red(_profit_label, season_profit < 0.0)
	_tick_label.text = UIStrings.t("top_tick", [NumberFormat.fmt(tick)])
	_red(_tick_label, tick < 0.0)
	_render_rating(s, anim_target)
	_recalc_label.text = UIStrings.t("top_recalcs", [maxi(0, per - s.recalcs_used), per])
	_tight.visible = bool(AuditMarks.of(s)["tight"])
	_diff_label.text = UIStrings.t("top_difficulty", [UIStrings.difficulty_name(s.difficulty)])
	_seed_label.text = UIStrings.t("top_seed", [s.seed])


## 评级：动画中取目标状态的；否则取上次重算的，出牌阶段且回车后会变时接「→预览」。0 且没有预览时灰色。
func _render_rating(s: RunState, anim_target: RunState) -> void:
	var shown := anim_target.last_rating if anim_target != null else s.last_rating
	var text := UIStrings.t("top_rating", [AbcfText.pct(shown)])
	var moving := false
	if anim_target == null and s.phase == RunState.Phase.PLAY:
		var nxt := AbcfText.next_rating(s)
		if not is_equal_approx(nxt, shown):
			text += UIStrings.t("top_rating_next", [AbcfText.pct(nxt)])
			moving = true
	_rating.text = text
	var idle := is_zero_approx(shown) and not moving
	_rating.add_theme_color_override("font_color", UIPalette.MUTED if idle else UIPalette.CLEAN_INK)


## 负数字变红；否则去掉覆盖（回到主题色）。
static func _red(l: Label, on: bool) -> void:
	if on:
		l.add_theme_color_override("font_color", UIPalette.DANGER)
	else:
		l.remove_theme_color_override("font_color")


## 第几年（1 起）：已经过去的审计季数 + 1。
static func year_of(s: RunState) -> int:
	var y := 1
	for a in s.data.audit_idx:
		if a < s.season_idx:
			y += 1
	return y
