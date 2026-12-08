extends RefCounted
## 求值器用例。期望值由 node 运行原型 prototype/cooked-books-demo.html 的 evaluate 得到或手算。
## 盘面用 {"A1": "retail", ...} 描述，列 A~E、行 1~4。
## 牌库用冻结副本 tests/fixtures/cards_proto.json（= 原型 / batch1 调数值前的 cards.json），
## 让「求值 / 嫌疑语义」测试不随 data/cards.json 调数值而变；实际数值由 test_formula_text 覆盖。

const COL_LETTERS := "ABCDE"
const PROTO_CARDS := "res://tests/fixtures/cards_proto.json"

var db := CardDB.new()
var rules := RuleSet.new()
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
		var idx := db.index_of(m[k])
		if idx < 0:
			push_error("测试盘面里未知牌 id：" + str(m[k]))
		b[cell(k)] = idx
	return b


func ev(m: Dictionary, r: RuleSet = rules) -> float:
	Evaluator.evaluate(board_of(m), db, r, vals, has)
	return Evaluator.profit(vals, has, r)


func v(name: String) -> float:
	return vals[cell(name)]


func h(name: String) -> bool:
	return has[cell(name)] != 0


# ---------------- CardDB ----------------

func test_card_db_loaded(t) -> void:
	t.eq(db.last_error, "", "加载无错误")
	t.eq(db.count(), 30, "30 张牌")
	var i := db.index_of("selfdeal")
	t.ok(i >= 0, "能按 id 查到 selfdeal")
	t.eq(db.refs(i), PackedInt32Array([CardDB.Ref.UP, CardDB.Ref.UP]), "selfdeal refs = [UP, UP]")
	t.eq(db.susp(i), 15, "selfdeal 嫌疑 15（int）")
	t.eq(typeof(db.susp(i)), TYPE_INT, "嫌疑是 int")
	t.eq(db.rarity_letter(i), "R", "selfdeal 稀有度 R")
	t.eq(db.role(i), CardDB.Role.FAKE, "selfdeal 是假账")
	t.eq(db.name(i), "自我交易", "中文名")
	t.eq(db.name(i, "en"), "Self-Dealing", "英文名")
	t.eq(db.index_of("nope"), -1, "未知 id = -1")
	var champ := db.index_of("champ")
	t.eq(db.ops[champ], CardDB.Op.CHAMP, "champ 的 op")
	t.done()


func test_card_db_rejects_bad_data_without_partial_load(t) -> void:
	var d := CardDB.new()
	t.ok(d.load_file(), "先正常加载")
	t.ok(not d.load_text("{not json"), "坏 JSON 返回 false")
	t.ok(d.last_error != "", "坏 JSON 有错误信息")
	var bad := '{"cards":[{"id":"x","role":"mul","rarity":"C","susp":0.5,"f":{"op":"MUL","refs":["ROW"],"k":2},"name":{"zh":"x","en":"x"}}]}'
	t.ok(not d.load_text(bad), "非整数嫌疑 + refs 与 op 不匹配 → false")
	t.ok(d.last_error.contains("susp") and d.last_error.contains("refs"), "两条错误都报出")
	t.eq(d.count(), 36, "失败后原数据保持不变")
	t.ok(not d.load_file("res://data/__missing__.json"), "文件不存在 → false")
	t.done()


# ---------------- 求值语义 ----------------

func test_empty_board_all_zero(t) -> void:
	var p := ev({})
	var all_zero := true
	for i in Evaluator.N:
		if vals[i] != 0.0 or has[i] != 0:
			all_zero = false
	t.ok(all_zero, "空表 20 格值 0、has 0")
	t.eq(p, 0.0, "空表利润 0")
	t.done()


func test_left_ref_in_col_a_is_zero(t) -> void:
	ev({"A1": "retail", "A2": "markup"})
	t.eq(v("A2"), 0.0, "A 列 =左格×2 为 0")
	t.ok(h("A2"), "放了牌的格 has 为真（即使值为 0）")
	t.done()


func test_up_ref_in_row_1_is_zero(t) -> void:
	ev({"A1": "retail", "B1": "compound"})
	t.eq(v("B1"), 0.0, "第 1 行 =上格×2 为 0")
	t.done()


func test_add_in_col_a(t) -> void:
	ev({"A3": "overtime", "B1": "tip"})
	t.eq(v("A3"), 30.0, "A 列 =左格+30 为 30")
	t.eq(v("B1"), 100.0, "第 1 行 =左上格+100 为 100")
	t.done()


func test_sum_row_and_col(t) -> void:
	ev({"A2": "retail", "B2": "wholesale", "D2": "rowsum", "B1": "retail", "B3": "subsidy", "B4": "colsum"})
	t.eq(v("D2"), 70.0, "SUM(本行左侧)：20+50+空")
	t.eq(v("B4"), 160.0, "SUM(本列上方)：20+50+90")
	t.done()


func test_count_counts_nonempty_even_if_zero(t) -> void:
	ev({"A1": "retail", "C1": "charity", "D1": "headcount", "A2": "ghost"})
	t.eq(v("D1"), 80.0, "COUNT：A1 与 C1（值 0 但非空）→ 2×40")
	t.eq(v("A2"), 0.0, "A 列 COUNT 范围为空 → 0")
	t.done()


func test_max_and_maxn(t) -> void:
	ev({"A1": "retail", "B1": "wholesale", "C1": "bestitem", "A2": "retail", "B2": "best2"})
	t.eq(v("C1"), 100.0, "MAX(本行左侧)×2")
	t.eq(v("B2"), 100.0, "MAX(左格,上格)×2：max(20,50)×2")
	t.done()


func test_if_ge_branches(t) -> void:
	ev({"A1": "wholesale", "B1": "tier", "A2": "wholesale", "B2": "markup", "C2": "tier"})
	t.eq(v("B1"), 50.0, "阶梯价：左格 50 < 100 → 左格×1")
	t.eq(v("C2"), 300.0, "阶梯价：左格 100 ≥ 100（边界）→ 左格×3")
	t.done()


func test_if_full_branches(t) -> void:
	ev({"A1": "retail", "B1": "retail", "C1": "retail", "D1": "fullrow",
		"A2": "fullrow", "B2": "retail", "D2": "fullrow"})
	t.eq(v("D1"), 300.0, "满员奖：本行左侧全非空 → 300")
	t.eq(v("A2"), 0.0, "满员奖：范围为空 → 0")
	t.eq(v("D2"), 0.0, "满员奖：本行左侧有空格 → 0")
	ev({"A1": "retail", "A2": "compound", "A3": "compound", "A4": "fullcol", "B1": "fullcol", "C1": "retail", "C3": "fullcol"})
	t.eq(v("A4"), 280.0, "齐整列：(20+40+80)×2")
	t.eq(v("B1"), 0.0, "齐整列：第 1 行范围为空 → 0")
	t.eq(v("C3"), 0.0, "齐整列：上方有空格 → 0")
	t.done()


func test_champion_three_cases(t) -> void:
	ev({"B1": "retail", "C1": "champ", "A2": "wholesale", "B2": "champ", "C2": "retail", "D1": "wholesale", "D2": "champ"})
	t.eq(v("C1"), 60.0, "左 20 非空、上越界按 0：20×3")
	t.eq(v("B2"), 150.0, "左≥上：左 50 ≥ 上 20 → 50×3")
	t.eq(v("D2"), 0.0, "左<上：左 20 < 上 50 → 0")
	ev({"B1": "retail", "B2": "champ", "A3": "champ"})
	t.eq(v("B2"), 0.0, "左格为空 → 0（不看上格）")
	t.eq(v("A3"), 0.0, "左右都空：0 ≥ 0 但左格非空不成立 → 0")
	ev({"A1": "charity", "B1": "champ", "A2": "retail", "B2": "champ"})
	t.eq(v("B1"), 0.0, "左非空且值 0、上越界：0×3 = 0")
	t.eq(v("B2"), 60.0, "左 20 ≥ 上 0（B1 值 0）→ 60")
	t.done()


func test_link_mul_divides_by_10(t) -> void:
	ev({"A1": "wholesale", "B1": "retail", "A2": "retail", "B2": "cross"})
	t.eq(v("B2"), 40.0, "交叉持股：20×20÷10")
	t.done()


func test_link_add(t) -> void:
	ev({"A1": "wholesale", "B1": "retail", "A2": "retail", "B2": "related", "C2": "merge", "A3": "related"})
	t.eq(v("B2"), 90.0, "关联交易：20+20+50")
	t.eq(v("C2"), 90.0, "合并报表：左 90 + 上 0")
	t.eq(v("A3"), 20.0, "关联交易在 A 列：只有上格")
	t.done()


func test_self_dealing_up_times_up(t) -> void:
	var p := ev({"A1": "subsidy", "A2": "selfdeal", "A3": "selfdeal", "A4": "selfdeal"})
	t.eq(v("A2"), 8100.0, "90²")
	t.eq(v("A3"), 65610000.0, "8100²")
	t.eq(v("A4"), 4304672100000000.0, "65610000²")
	# 期望写成 int 再转 float：实测 GDScript 把字面量 4304672165618190.0 解析成 ...190.5（不正确舍入）
	t.eq(p, float(4304672165618190), "利润与原型一致")
	t.eq(NumberFormat.fmt(v("A4")), "########", "≥1e15 显示 ########")
	t.done()


func test_clamp_to_1e300(t) -> void:
	# 当前 30 张牌无宏时单格理论上界约 5e129，到不了 1e300；用假账产值倍率放大自我交易列来触发钳位。
	var r := RuleSet.new()
	r.fake_value_mul = 1e100
	ev({"A1": "subsidy", "A2": "selfdeal", "A3": "selfdeal", "A4": "selfdeal"}, r)
	t.eq(v("A2"), 8100.0 * 1e100, "8100×1e100")
	t.eq(v("A3"), 1e300, "(8.1e103)²×1e100 溢出为 INF → 钳到 1e300")
	t.eq(v("A4"), 1e300, "(1e300)² = INF → 钳到 1e300")
	var finite := true
	for i in Evaluator.N:
		if is_inf(vals[i]) or is_nan(vals[i]):
			finite = false
	t.ok(finite, "没有 INF/NaN 落入 out_values")
	t.done()


func test_fake_value_mul(t) -> void:
	var r := RuleSet.new()
	r.fake_value_mul = 0.5
	ev({"A1": "inflate", "B1": "markup", "C1": "auditfee"}, r)
	t.eq(v("A1"), 75.0, "假账牌产值 ×0.5")
	t.eq(v("B1"), 150.0, "下游非假账牌读到的是减半后的值")
	t.eq(v("C1"), 75.0, "合规牌不受 fake_value_mul 影响")
	t.done()


func test_overwrite_and_buffer_reuse(t) -> void:
	var b := board_of({"A1": "retail", "B1": "markup", "C1": "overtime"})
	Evaluator.evaluate(b, db, rules, vals, has)
	t.eq(v("B1"), 40.0, "初始 20×2")
	b[cell("A1")] = db.index_of("subsidy")
	Evaluator.evaluate(b, db, rules, vals, has)
	t.eq(v("B1"), 180.0, "A1 覆盖为政府补贴后 90×2")
	t.eq(v("C1"), 210.0, "下游跟着变")
	b[cell("C1")] = -1
	Evaluator.evaluate(b, db, rules, vals, has)
	t.eq(v("C1"), 0.0, "复用缓冲区：清空的格值归 0")
	t.ok(not h("C1"), "复用缓冲区：清空的格 has 归 0")
	t.done()


func test_composite_12_cards(t) -> void:
	var p := ev({"A1": "retail", "B1": "markup", "C1": "overtime", "D1": "rowsum", "E1": "tier",
		"A2": "compound", "B2": "merge", "C2": "champ", "D2": "cross",
		"A3": "inflate", "B3": "related", "C3": "fullcol"})
	# 原型 evaluate 的输出（null → 0）
	var expect := [20, 40, 70, 130, 390, 40, 80, 240, 3120, 0, 150, 270, 620, 0, 0, 0, 0, 0, 0, 0]
	for i in Evaluator.N:
		t.eq(vals[i], float(expect[i]), "综合盘面 格 %d" % i)
	t.eq(p, 5170.0, "综合盘面利润")
	var n_has := 0
	for i in Evaluator.N:
		n_has += has[i]
	t.eq(n_has, 12, "12 格非空")
	t.done()
