extends RefCounted
## RuleCompiler：难度、12 个宏、4 条审计规则、审计季阈值、外部审计师目标。

var data := GameData.new()
var P := {}


func _init() -> void:
	data.load_dir()
	P = Params.defaults()


func c(macros: Array = [], season: int = 0, audit: String = "", diff: String = "standard",
		params: Dictionary = P) -> RuleSet:
	return RuleCompiler.compile(data, diff, PackedStringArray(macros), season, audit, params)


func test_defaults(t) -> void:
	var r := c()
	t.eq(r.susp_threshold, 100, "标准阈值")
	t.eq(r.recalcs_per_season, 4, "重算 4 次")
	t.eq(r.draw_count, 3, "抽 3")
	t.near(r.fake_susp_mul, 1.0, 0.0, "假账倍率")
	t.eq(c([], 0, "", "loose").susp_threshold, 130, "宽松阈值")
	var s := c([], 0, "", "strict")
	t.eq(s.susp_threshold, 80, "严格阈值")
	t.near(s.fake_susp_mul, 1.1, 1e-12, "严格假账倍率（batch1：1.25 → 1.1）")
	var pk := P.duplicate()
	pk["place_min"] = 1
	pk["board_keep"] = "year"
	var rp := c([], 0, "", "standard", pk)
	t.eq(rp.place_min, 1, "params.place_min 生效")
	t.ok(rp.board_keep_year, "params.board_keep 生效")
	t.done()


func test_each_macro(t) -> void:
	t.eq(c(["freeze"]).freeze_cells, PackedInt32Array([0]), "冻结窗格：只留 A1")
	t.eq(c(["hiderow"]).hide_row, 3, "隐藏行")
	t.eq(c(["offshore"]).susp_threshold, 125, "离岸账户")
	t.eq(c(["overtime"]).recalcs_per_season, 5, "加班文化")
	t.eq(c(["windows"]).draw_count, 4, "多开窗口")
	t.eq(c(["autofill"]).autofill_card_id, "retail", "自动填充")
	var cf := c(["condfmt"])
	t.near(cf.post_mul_ge_threshold, 1000.0, 0.0, "条件格式阈值")
	t.near(cf.post_mul_ge_factor, 1.2, 1e-12, "条件格式系数")
	t.near(c(["mergecell"]).merge_same_role_mul, 2.0, 0.0, "合并单元格")
	t.eq(c(["extaudit"], 3, "rush").susp_threshold, 100, "外部审计师：审计季阈值不降")
	t.near(c(["round10"]).round_up_to, 100.0, 0.0, "四舍五入（batch1：到 100）")
	t.near(c(["taxadv"]).clean_bonus_mul, 2.0, 0.0, "税务顾问")
	t.near(c(["sprint"]).tick_mul_last, 2.0, 0.0, "期末冲刺")
	# 没选的宏不生效
	var r := c(["sprint"])
	t.eq(r.freeze_cells, PackedInt32Array(), "未选冻结")
	# 编译出的数组不与 GameData 共享：改它不影响下一次编译
	var fz := c(["freeze"])
	fz.freeze_cells[0] = 9
	t.eq(c(["freeze"]).freeze_cells, PackedInt32Array([0]), "freeze_cells 每次编译是独立副本")
	t.near(r.clean_bonus_mul, 1.0, 0.0, "未选税务顾问")
	t.done()


func test_each_audit_in_audit_season(t) -> void:
	t.eq(c([], 3, "row1").profit_exclude_row, 0, "抽查首行")
	t.eq(c([], 3, "rush").susp_flat_per_recalc, 5, "加急审计")
	t.near(c([], 3, "check").fake_value_mul, 0.5, 0.0, "账目核对")
	t.eq(c([], 3, "tight").recalcs_per_season, 3, "时间紧迫")
	t.eq(c([], 7, "tight").recalcs_per_season, 3, "审计季 2 同样生效")
	t.eq(c([], 3, "rush").susp_threshold, 80, "审计季阈值 100×0.8")
	t.eq(c([], 3, "rush", "loose").susp_threshold, 104, "宽松审计季 130×0.8")
	t.eq(c([], 3, "rush", "strict").susp_threshold, 56, "严格审计季 80×0.7")
	t.eq(c(["offshore"], 3, "rush").susp_threshold, 100, "离岸 + 审计季 (100+25)×0.8")
	t.eq(c(["offshore"], 7, "rush", "strict").susp_threshold, 74, "严格离岸审计季 round(105×0.7)")
	t.done()


func test_audit_inactive_in_normal_season(t) -> void:
	for season in [0, 1, 2, 4, 5, 6]:
		t.eq(c([], season, "row1").profit_exclude_row, -1, "普通季 %d 无抽查首行" % season)
		t.eq(c([], season, "rush").susp_flat_per_recalc, 0, "普通季 %d 无加急" % season)
		t.near(c([], season, "check").fake_value_mul, 1.0, 0.0, "普通季 %d 无账目核对" % season)
		t.eq(c([], season, "tight").recalcs_per_season, 4, "普通季 %d 无时间紧迫" % season)
		t.eq(c([], season, "tight").susp_threshold, 100, "普通季 %d 阈值不降" % season)
	t.done()


func test_tight_plus_overtime(t) -> void:
	t.eq(c(["overtime"], 3, "tight").recalcs_per_season, 4, "时间紧迫 + 加班文化 = 4")
	t.eq(c(["overtime"], 2, "tight").recalcs_per_season, 5, "普通季加班文化 = 5")
	t.done()


func test_quota_ext_audit(t) -> void:
	var none := PackedStringArray()
	var ext := PackedStringArray(["extaudit"])
	t.eq(RuleCompiler.quota_for(data, 0, none), 300, "季 1 目标")
	t.eq(RuleCompiler.quota_for(data, 0, ext), 360, "外部审计师 ×1.2")
	t.eq(RuleCompiler.quota_for(data, 7, ext), 60000, "审计季 2 ×1.2")
	t.eq(RuleCompiler.quota_for(data, 3, PackedStringArray(["sprint", "freeze"])), 3500, "其它宏不影响目标")
	t.done()


func test_quota_difficulty_mul(t) -> void:
	var none := PackedStringArray()
	var ext := PackedStringArray(["extaudit"])
	t.eq(RuleCompiler.quota_for(data, 0, none, "standard"), 300, "标准 ×1.0")
	t.eq(RuleCompiler.quota_for(data, 0, none, "loose"), 270, "宽松 300×0.9")
	t.eq(RuleCompiler.quota_for(data, 7, none, "loose"), 45000, "宽松 50000×0.9")
	t.eq(RuleCompiler.quota_for(data, 0, none, "strict"), 360, "严格 300×1.2")
	t.eq(RuleCompiler.quota_for(data, 3, none, "strict"), 4200, "严格 3500×1.2")
	t.eq(RuleCompiler.quota_for(data, 7, none, "strict"), 60000, "严格 50000×1.2（浮点尾巴不进位）")
	t.eq(RuleCompiler.quota_for(data, 7, ext, "strict"), 72000, "严格 × 外部审计师：50000×1.2×1.2")
	t.eq(RuleCompiler.quota_for(data, 1, ext, "loose"), 864, "宽松 × 外部审计师：800×0.9×1.2")
	t.eq(RuleCompiler.quota_for(data, 1, none, ""), 800, "未传难度按 ×1.0（兼容旧调用）")
	var s := Run.new_run(data, 1, "strict", P)
	t.eq(Run.quota(s), 360, "Run.quota 带上局的难度")
	t.done()


func test_macro_stacking_order_independent(t) -> void:
	var a := c(["overtime", "windows", "offshore", "taxadv"], 3, "tight")
	var b := c(["taxadv", "offshore", "windows", "overtime"], 3, "tight")
	t.eq(a.recalcs_per_season, b.recalcs_per_season, "重算次数与顺序无关")
	t.eq(a.susp_threshold, b.susp_threshold, "阈值与顺序无关")
	t.eq(a.draw_count, b.draw_count, "抽牌数与顺序无关")
	t.done()
