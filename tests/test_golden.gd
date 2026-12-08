extends RefCounted
## 黄金用例：tests/golden/eval.json（由 tools/gen_golden.mjs 跑原型 evaluate 生成，「无宏无审计」语义）。
## 全部默认 RuleSet 下逐格比对 + 利润比对。
## 牌库用 tests/fixtures/cards_proto.json（与原型同数值的冻结副本）：黄金用例是原型牌值算出来的，
## data/cards.json 调数值（batch1 起）后不能再拿它比对。
## 容差：相对 1e-12、绝对 1e-9（Godot 4.7.2 解析长十进制可能差 1 ulp，不能用 ==）。

const PATH := "res://tests/golden/eval.json"
const PROTO_CARDS := "res://tests/fixtures/cards_proto.json"
const REL := 1e-12
const ABS := 1e-9
const MAX_REPORT := 5


static func close(a: float, b: float) -> bool:
	return absf(a - b) <= maxf(ABS, REL * maxf(absf(a), absf(b)))


func test_golden_eval_all_cases(t) -> void:
	var f := FileAccess.open(PATH, FileAccess.READ)
	t.ok(f != null, "能打开 " + PATH)
	if f == null:
		t.done()
		return
	var root = JSON.parse_string(f.get_as_text())
	f.close()
	t.ok(typeof(root) == TYPE_DICTIONARY and typeof(root.get("cases")) == TYPE_ARRAY, "eval.json 结构")
	var cases: Array = root["cases"]
	t.eq(cases.size(), int(root["count"]), "用例数与 count 字段一致")
	t.eq(cases.size(), 2024, "共 2024 条")
	var db := CardDB.new()
	t.ok(db.load_file(PROTO_CARDS), "CardDB 加载（原型牌值副本）")
	var rules := RuleSet.new()
	var board := PackedInt32Array()
	board.resize(Evaluator.N)
	var vals := PackedFloat64Array()
	vals.resize(Evaluator.N)
	var has := PackedByteArray()
	has.resize(Evaluator.N)
	var diffs := PackedStringArray()
	var n_pass := 0
	for c in cases:
		var ids: Array = c["board"]
		for i in Evaluator.N:
			board[i] = -1 if ids[i] == null else db.index_of(ids[i])
		Evaluator.evaluate(board, db, rules, vals, has)
		var ok := true
		var expect: Array = c["values"]
		for i in Evaluator.N:
			var e = expect[i]
			var cell_ok: bool
			if e == null:
				cell_ok = has[i] == 0 and vals[i] == 0.0
			else:
				cell_ok = has[i] != 0 and close(vals[i], float(e))
			if not cell_ok:
				ok = false
				diffs.append("%s 格 %d：期望 %s，实际 %s（has=%d）" % [c["name"], i, str(e), str(vals[i]), has[i]])
		var p := Evaluator.profit(vals, has, rules)
		if not close(p, float(c["profit"])):
			ok = false
			diffs.append("%s 利润：期望 %s，实际 %s" % [c["name"], str(c["profit"]), str(p)])
		if ok:
			n_pass += 1
	print("       [黄金] %d/%d 条用例通过" % [n_pass, cases.size()])
	for k in mini(MAX_REPORT, diffs.size()):
		print("       [差异] " + diffs[k])
	t.eq(n_pass, cases.size(), "黄金用例全部通过")
	t.eq(diffs.size(), 0, "差异条数")
	t.done()
