extends RefCounted
## Suspicion.gain：设计文档 2.5 + 10.1 + 第 2 天拍板的计算顺序。
## 牌的基础嫌疑：虚增收入 6、幻影客户 8、幽灵员工 7、自我交易 15；
## 公益捐赠 −6（无引用）、审计费 −5（左格）、合规部门 −3（左格）、碎纸机 −4（上格）。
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


func board_of(m: Dictionary, d: CardDB = db) -> PackedInt32Array:
	var b := PackedInt32Array()
	b.resize(Evaluator.N)
	b.fill(-1)
	for k in m:
		var idx := d.index_of(m[k])
		if idx < 0:
			push_error("测试盘面里未知牌 id：" + str(m[k]))
		b[cell(k)] = idx
	return b


## 求值后算本次嫌疑增量。
func g(m: Dictionary, r: RuleSet, d: CardDB = db) -> int:
	var b := board_of(m, d)
	Evaluator.evaluate(b, d, r, vals, has)
	return Suspicion.gain(b, vals, d, r)


func by_ref() -> RuleSet:
	var r := RuleSet.new()
	r.clean_mode = RuleSet.CLEAN_BY_REF
	return r


func test_empty_and_pure_fake(t) -> void:
	var r := RuleSet.new()
	t.eq(g({}, r), 0, "空表 0")
	t.eq(g({"A1": "retail", "B1": "markup"}, r), 0, "无假账无合规 0")
	t.eq(g({"A1": "inflate", "B1": "phantom", "A2": "ghost", "A3": "subsidy", "A4": "selfdeal"}, r),
		6 + 8 + 7 + 15, "纯假账：基础值相加")
	t.done()


func test_global_clean(t) -> void:
	var r := RuleSet.new()
	t.eq(g({"A1": "inflate", "C3": "auditfee", "D4": "charity"}, r), 6 - 5 - 6, "全局：放哪都减，可为负")
	r.clean_bonus_mul = 2.0
	t.eq(g({"A1": "inflate", "C3": "auditfee"}, r), 6 - 10, "税务顾问：减免 ×2")
	t.done()


func test_by_ref_hit(t) -> void:
	var r := by_ref()
	t.eq(g({"A1": "inflate", "B1": "auditfee"}, r), 1, "审计费洗左边的虚增收入：6 − 5")
	t.eq(g({"A1": "phantom", "A2": "shredder"}, r), 4, "碎纸机洗上边的幻影客户：8 − 4")
	r.clean_bonus_mul = 2.0
	t.eq(g({"A1": "inflate", "B1": "auditfee", "A2": "inflate"}, r), 6,
		"减免 10 但只能抵消左边那张的 6，不洗 A2 那张")
	t.done()


func test_by_ref_miss(t) -> void:
	var r := by_ref()
	t.eq(g({"A1": "retail", "B1": "auditfee", "A2": "inflate"}, r), 6, "引用格不是假账 → 不减")
	t.eq(g({"A1": "auditfee", "B2": "inflate"}, r), 6, "A 列审计费左格越界 → 不减")
	t.eq(g({"A1": "inflate", "B2": "auditfee"}, r), 6, "假账在左上而非左边 → 不减")
	t.done()


func test_by_ref_shared_target_not_over_offset(t) -> void:
	var r := by_ref()
	# A1 虚增收入 s=6；B1 审计费抵消 5 → 剩 1；A2 碎纸机（上格 = A1）只能再抵消 1
	t.eq(g({"A1": "inflate", "B1": "auditfee", "A2": "shredder"}, r), 0, "两张合规牌共享同一张假账的额度")
	t.eq(g({"A1": "inflate", "B1": "compliance", "A2": "shredder"}, r), 0, "3 + 4 > 6 → 合计只抵 6，不变负")
	t.done()


func test_by_ref_noref_clean(t) -> void:
	var r := by_ref()
	t.eq(g({"A1": "inflate", "C3": "charity"}, r), 0, "noref_clean_flat=true：公益捐赠全局 −6")
	r.noref_clean_flat = false
	t.eq(g({"A1": "inflate", "C3": "charity"}, r), 6, "noref_clean_flat=false：公益捐赠不减")
	var gl := RuleSet.new()
	gl.noref_clean_flat = false
	t.eq(g({"A1": "inflate", "C3": "charity"}, gl), 0, "CLEAN_GLOBAL 下 noref 设置不生效")
	t.done()


func test_by_ref_range(t) -> void:
	# 当前 30 张合规牌都是单格引用；用自定义牌库验证 ROW/COL 范围引用按阅读顺序依次抵消
	var d := CardDB.new()
	var text := '{"cards":[' \
		+ '{"id":"inflate","role":"fake","rarity":"C","susp":6,"f":{"op":"CONST","k":150},"name":{"zh":"a","en":"a"}},' \
		+ '{"id":"phantom","role":"fake","rarity":"C","susp":8,"f":{"op":"CONST","k":10},"name":{"zh":"b","en":"b"}},' \
		+ '{"id":"retail","role":"source","rarity":"C","susp":0,"f":{"op":"CONST","k":20},"name":{"zh":"c","en":"c"}},' \
		+ '{"id":"wash_row","role":"clean","rarity":"C","susp":-10,"f":{"op":"SUM","refs":["ROW"],"k":1},"name":{"zh":"d","en":"d"}},' \
		+ '{"id":"wash_col","role":"clean","rarity":"C","susp":-20,"f":{"op":"SUM","refs":["COL"],"k":1},"name":{"zh":"e","en":"e"}}]}'
	t.ok(d.load_text(text), "自定义牌库加载：" + d.last_error)
	var r := by_ref()
	t.eq(g({"A1": "inflate", "B1": "retail", "C1": "phantom", "D1": "wash_row"}, r, d), 4,
		"行范围：先抵 A1 的 6，再抵 C1 的 4 → 14 − 10")
	t.eq(g({"E1": "inflate", "E2": "phantom", "E4": "wash_col", "A4": "inflate"}, r, d), 6,
		"列范围：减免 20 但只能抵消本列上方 6 + 8，A4 不受影响")
	t.eq(g({"A1": "wash_row", "B1": "inflate"}, r, d), 6, "范围为空 / 假账在右侧 → 不减")
	t.done()


func test_hide_row(t) -> void:
	var r := RuleSet.new()
	r.hide_row = 3
	t.eq(g({"A1": "inflate", "A2": "subsidy", "A4": "selfdeal", "B4": "ghost"}, r), 6,
		"第 4 行假账嫌疑归零（自我交易 15、幽灵员工 7 → 0）；第 1 行虚增收入 6 不变")
	t.eq(g({"A4": "inflate", "B4": "charity"}, r), -6, "第 4 行只免假账嫌疑，合规牌照常减")
	t.done()


func test_strict_ceil(t) -> void:
	var r := RuleSet.new()
	r.fake_susp_mul = 1.25
	t.eq(g({"A1": "inflate"}, r), 8, "6 × 1.25 = 7.5 → 8")
	t.eq(g({"A1": "phantom"}, r), 10, "8 × 1.25 = 10（整数不进位）")
	t.eq(g({"A1": "ghost"}, r), 9, "7 × 1.25 = 8.75 → 9")
	r.hide_row = 0
	t.eq(g({"A1": "subsidy", "A2": "selfdeal"}, r), 19, "隐藏行只管第 hide_row 行")
	t.eq(g({"A1": "selfdeal"}, r), 0, "隐藏行里先 ×1.25 再归零 → 0")
	t.eq(g({"A2": "selfdeal"}, r), 19, "不在隐藏行：15 × 1.25 = 18.75 → 19")
	var r2 := RuleSet.new()
	r2.fake_susp_mul = 11.0 / 10.0   # 运行时除法得到正确舍入的 1.1（字面量 1.1 在 Godot 里可能差 1 ulp）
	r2.susp_value_div = 3.4
	t.ok(50.0 * r2.fake_susp_mul > 55.0, "前提：50 × 1.1 在 double 里是 55.00000000000001")
	t.eq(g({"A1": "inflate"}, r2), 55, "6 + floor(150/3.4) = 50，× 1.1 → 55（浮点尾巴不进位成 56）")
	t.done()


func test_value_segments(t) -> void:
	var r := RuleSet.new()
	r.susp_value_div = 500.0
	t.eq(g({"A1": "inflate"}, r), 6, "产值 150 → +floor(150/500) = +0")
	t.eq(g({"A1": "subsidy", "B1": "phantom"}, r), 8 + 0, "幻影客户 90×5 = 450 → +0")
	t.eq(g({"A1": "wholesale", "B1": "phantom"}, r), 8 + 0, "250 → +0")
	t.eq(g({"A1": "subsidy", "B1": "markup", "C1": "phantom"}, r), 8 + 1, "900 → +1")
	t.eq(g({"A1": "subsidy", "A2": "selfdeal"}, r), 15 + 16, "8100 → +16")
	t.eq(g({"A1": "subsidy", "A2": "selfdeal", "A3": "selfdeal"}, r), (15 + 16) + 999,
		"65610000 先钳到 5e5 → 15 + 1000 = 1015，再被默认单牌上限 999 封顶")
	r.susp_card_cap = 100000
	t.eq(g({"A1": "subsidy", "A2": "selfdeal", "A3": "selfdeal"}, r), (15 + 16) + (15 + 1000),
		"放开上限：65610000 先钳到 5e5 → +1000")
	r.susp_card_cap = 999
	r.fake_value_mul = 0.5
	t.eq(g({"A1": "subsidy", "B1": "markup", "C1": "phantom"}, r), 8 + 0,
		"按钳位后的实际格值算：假账产值减半 450 → +0")
	t.done()


func test_card_cap(t) -> void:
	var r := RuleSet.new()
	r.susp_value_div = 500.0
	r.susp_card_cap = 40
	t.eq(g({"A1": "subsidy", "A2": "selfdeal", "A3": "selfdeal"}, r), 31 + 40, "第二张 1015 → 上限 40")
	r.susp_card_cap = 5
	t.eq(g({"A1": "inflate", "B1": "phantom"}, r), 10, "每张各自封顶 5")
	t.done()


func test_flat_per_recalc(t) -> void:
	var r := RuleSet.new()
	r.susp_flat_per_recalc = 5
	t.eq(g({}, r), 5, "空表也 +5")
	t.eq(g({"A1": "inflate", "B1": "auditfee", "C1": "charity"}, r), 6 - 5 - 6 + 5, "最后再加")
	t.done()
