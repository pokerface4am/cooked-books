extends RefCounted
## RuleSet 字段表 + Evaluator 的 post 钩子与利润口径。盘面写法同 test_evaluator（{"A1": "retail"}）。
## 牌库用冻结副本 tests/fixtures/cards_proto.json（= 原型 / batch1 调数值前的 cards.json），
## 让「求值 / 嫌疑语义」测试不随 data/cards.json 调数值而变；实际数值由 test_formula_text 覆盖。

const COL_LETTERS := "ABCDE"
const PROTO_CARDS := "res://tests/fixtures/cards_proto.json"

var db := CardDB.new()
var vals := PackedFloat64Array()
var has := PackedByteArray()


func _init() -> void:
	db.load_file(PROTO_CARDS)
	vals.resize(Evaluator.N)
	has.resize(Evaluator.N)


static func cell(name: String) -> int:
	return (int(name.substr(1)) - 1) * Evaluator.COLS + COL_LETTERS.find(name[0])


func board_of(m: Dictionary) -> PackedInt32Array:
	var b := PackedInt32Array()
	b.resize(Evaluator.N)
	b.fill(-1)
	for k in m:
		b[cell(k)] = db.index_of(m[k])
	return b


func ev(m: Dictionary, r: RuleSet) -> float:
	Evaluator.evaluate(board_of(m), db, r, vals, has)
	return Evaluator.profit(vals, has, r)


func v(name: String) -> float:
	return vals[cell(name)]


# ---------------- RuleSet ----------------

func test_rule_set_defaults(t) -> void:
	var r := RuleSet.new()
	t.eq(r.fake_value_mul, 1.0, "fake_value_mul")
	t.eq(r.post_mul_ge_threshold, -1.0, "post_mul_ge_threshold 关")
	t.eq(r.post_mul_ge_factor, 1.2, "post_mul_ge_factor")
	t.eq(r.merge_same_role_mul, 1.0, "merge_same_role_mul 关")
	t.eq(r.round_up_to, 0.0, "round_up_to 关")
	t.eq(r.profit_scope, RuleSet.PROFIT_ALL, "profit_scope")
	t.eq(r.profit_exclude_row, -1, "profit_exclude_row")
	t.eq(r.tick_mul_last, 1.0, "tick_mul_last")
	t.eq(r.fake_susp_mul, 1.0, "fake_susp_mul")
	t.eq(r.susp_value_div, 0.0, "susp_value_div")
	t.eq(r.hide_row, -1, "hide_row")
	t.eq(r.clean_bonus_mul, 1.0, "clean_bonus_mul")
	t.eq(r.clean_mode, RuleSet.CLEAN_GLOBAL, "clean_mode")
	t.eq(r.noref_clean_flat, true, "noref_clean_flat")
	t.eq(r.susp_card_cap, 999, "susp_card_cap")
	t.eq(r.susp_flat_per_recalc, 0, "susp_flat_per_recalc")
	t.eq(r.susp_threshold, 100, "susp_threshold")
	t.eq(r.recalcs_per_season, 4, "recalcs_per_season")
	t.eq(r.draw_count, 3, "draw_count")
	t.eq(r.place_min, 0, "place_min")
	t.eq(r.place_max, 2, "place_max")
	t.eq(r.board_keep_year, false, "board_keep_year")
	t.eq(r.freeze_cells, PackedInt32Array(), "freeze_cells 空")
	t.eq(r.autofill_card_id, "", "autofill_card_id")
	t.done()


func test_rule_set_duplicate_is_independent(t) -> void:
	var a := RuleSet.new()
	a.fake_value_mul = 0.5
	a.hide_row = 3
	a.noref_clean_flat = false
	a.autofill_card_id = "retail"
	a.susp_threshold = 80
	a.freeze_cells = PackedInt32Array([0, 1])
	var b := a.duplicate()
	t.eq(b.fake_value_mul, 0.5, "float 字段复制")
	t.eq(b.hide_row, 3, "int 字段复制")
	t.eq(b.noref_clean_flat, false, "bool 字段复制")
	t.eq(b.autofill_card_id, "retail", "String 字段复制")
	t.eq(b.susp_threshold, 80, "阈值复制")
	b.hide_row = -1
	b.autofill_card_id = ""
	t.eq(a.hide_row, 3, "改副本不影响原件（int）")
	t.eq(a.autofill_card_id, "retail", "改副本不影响原件（String）")
	t.eq(b.freeze_cells, PackedInt32Array([0, 1]), "Packed 字段复制")
	b.freeze_cells[0] = 7
	t.eq(a.freeze_cells, PackedInt32Array([0, 1]), "改副本不影响原件（Packed，赋值本会共享引用）")
	# 防漏：所有脚本变量都被复制（以后新增字段也自动覆盖）
	var n_vars := 0
	var all_same := true
	for p in a.get_property_list():
		if p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
			n_vars += 1
			if not p["name"] in ["hide_row", "autofill_card_id", "freeze_cells"] and b.get(p["name"]) != a.get(p["name"]):
				all_same = false
	t.eq(n_vars, 29, "RuleSet 共 29 个字段（+ 评级 5 个）")
	t.ok(all_same, "其余字段与原件相同")
	t.done()


# ---------------- post 钩子 ----------------

func test_post_mul_ge(t) -> void:
	var r := RuleSet.new()
	r.post_mul_ge_threshold = 100.0
	r.post_mul_ge_factor = 1.2
	ev({"A1": "wholesale", "B1": "markup", "C1": "markup", "A2": "subsidy"}, r)
	t.eq(v("A1"), 50.0, "50 < 100 不放大")
	t.eq(v("B1"), 120.0, "100 ≥ 100（边界）→ ×1.2")
	t.eq(v("C1"), 288.0, "下游读到放大后的值：120×2=240 → ×1.2")
	t.eq(v("A2"), 90.0, "90 < 100")
	var off := RuleSet.new()
	off.post_mul_ge_factor = 5.0
	ev({"A1": "wholesale", "B1": "markup"}, off)
	t.eq(v("B1"), 100.0, "阈值 -1（关）时系数不生效")
	t.done()


func test_post_mul_ge_after_fake_value_mul(t) -> void:
	var r := RuleSet.new()
	r.fake_value_mul = 0.5
	r.post_mul_ge_threshold = 100.0
	r.post_mul_ge_factor = 2.0
	ev({"A1": "inflate"}, r)
	t.eq(v("A1"), 75.0, "先假账 ×0.5 得 75 < 100，再判条件格式 → 不放大")
	t.done()


func test_merge_same_role(t) -> void:
	var r := RuleSet.new()
	r.merge_same_role_mul = 2.0
	ev({"A1": "retail", "B1": "wholesale", "C1": "markup", "D1": "markup",
		"A2": "retail", "C3": "retail"}, r)
	t.eq(v("A1"), 20.0, "A 列无左邻")
	t.eq(v("B1"), 100.0, "左邻同为来源 → 50×2")
	t.eq(v("C1"), 200.0, "左邻来源、本格乘数 → 不翻倍：100×2")
	t.eq(v("D1"), 800.0, "左邻同为乘数 → 200×2×2")
	t.eq(v("A2"), 20.0, "A 列（上方有同角色牌也不算）")
	t.eq(v("C3"), 20.0, "左邻为空 → 不翻倍")
	t.done()


func test_round_up_to(t) -> void:
	var r := RuleSet.new()
	r.round_up_to = 10.0
	ev({"A1": "subsidy", "B1": "auditfee", "C1": "auditfee", "D1": "auditfee", "A2": "charity", "B2": "retail"}, r)
	t.eq(v("A1"), 90.0, "已是 10 的倍数不变")
	t.eq(v("B1"), 50.0, "45 → 50")
	t.eq(v("C1"), 30.0, "读到 50×0.5=25 → 30")
	t.eq(v("D1"), 20.0, "15 → 20")
	t.eq(v("A2"), 0.0, "0 仍为 0")
	t.eq(v("B2"), 20.0, "20 不变")
	t.done()


func test_round_up_ignores_float_tail(t) -> void:
	var r := RuleSet.new()
	r.post_mul_ge_threshold = 0.0
	r.post_mul_ge_factor = 11.0 / 10.0   # 运行时除法得到正确舍入的 1.1（字面量可能差 1 ulp）
	r.round_up_to = 5.0
	t.ok(50.0 * r.post_mul_ge_factor > 55.0, "前提：50×1.1 在 double 里带尾巴（55.00000000000001）")
	ev({"A1": "wholesale"}, r)
	t.eq(v("A1"), 55.0, "带尾巴的 55 不被进位成 60")
	t.done()


func test_post_hook_order(t) -> void:
	# 条件格式在四舍五入之前：20 → ×1.2 = 24 → 30；顺序反过来会得到 24
	var r := RuleSet.new()
	r.post_mul_ge_threshold = 0.0
	r.post_mul_ge_factor = 1.2
	r.round_up_to = 10.0
	ev({"A1": "retail"}, r)
	t.eq(v("A1"), 30.0, "条件格式 → 四舍五入")
	# 合并单元格在四舍五入之前：45×2 = 90 → 90；顺序反过来 50×2 = 100
	var r2 := RuleSet.new()
	r2.merge_same_role_mul = 2.0
	r2.round_up_to = 10.0
	ev({"A1": "subsidy", "B1": "markup", "C1": "auditfee", "D1": "auditfee"}, r2)
	t.eq(v("C1"), 90.0, "C1 审计费读 180 → 90，左邻乘数非同角色 → 90")
	t.eq(v("D1"), 90.0, "D1 读 90 → 45 → 合并 ×2 = 90 → 四舍五入 90（反序会是 100）")
	t.done()


# ---------------- 利润口径 ----------------

func test_profit_last_row_col(t) -> void:
	var m := {}
	for r in Evaluator.ROWS:
		for c in Evaluator.COLS:
			m["%s%d" % [COL_LETTERS[c], r + 1]] = "retail"
	var all := RuleSet.new()
	t.eq(ev(m, all), 400.0, "全表 20×20")
	var edges := RuleSet.new()
	edges.profit_scope = RuleSet.PROFIT_LAST_ROW_COL
	t.eq(ev(m, edges), 160.0, "第 4 行 5 格 + E 列另 3 格 = 8 格，E4 只算一次")
	t.eq(ev({"A1": "subsidy", "D3": "wholesale"}, edges), 0.0, "不在出口的格不计")
	t.eq(ev({"E1": "subsidy", "A4": "wholesale", "E4": "retail"}, edges), 160.0, "E1 + A4 + E4")
	t.done()


func test_profit_exclude_row(t) -> void:
	var r := RuleSet.new()
	r.profit_exclude_row = 0
	var p := ev({"A1": "subsidy", "B1": "markup", "A2": "wholesale", "B2": "compound"}, r)
	t.eq(v("B2"), 360.0, "第 1 行仍参与求值，只是不计利润")
	t.eq(p, 50.0 + 360.0, "只计第 2 行")
	r.profit_scope = RuleSet.PROFIT_LAST_ROW_COL
	p = ev({"E1": "subsidy", "E2": "retail", "A4": "wholesale"}, r)
	t.eq(p, 70.0, "与出口口径叠加：E1 被抽查排除")
	t.done()


func test_defaults_match_old_semantics(t) -> void:
	var r := RuleSet.new()
	var p := ev({"A1": "retail", "B1": "markup", "C1": "overtime", "D1": "rowsum", "E1": "tier",
		"A2": "compound", "B2": "merge", "C2": "champ", "D2": "cross",
		"A3": "inflate", "B3": "related", "C3": "fullcol"}, r)
	t.eq(p, 5170.0, "默认规则下综合盘面利润不变")
	t.done()
