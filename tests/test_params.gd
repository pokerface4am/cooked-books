extends RefCounted
## Params：data/params.json 加载、默认值、类型校验、apply_to。


func test_load_shipped_file_and_apply(t) -> void:
	var errs := PackedStringArray()
	var p := Params.load_file(Params.DEFAULT_PATH, errs)
	t.eq(errs.size(), 0, "随仓库的 params.json 无错误：" + "；".join(errs))
	t.eq(p, Params.defaults(), "随仓库的 params.json = 默认值")
	var r := RuleSet.new()
	Params.apply_to(r, p)
	t.eq(r.board_keep_year, false, "season → board_keep_year false")
	t.eq(r.profit_scope, RuleSet.PROFIT_ALL, "all")
	t.eq(r.clean_mode, RuleSet.CLEAN_GLOBAL, "global")
	t.eq(r.noref_clean_flat, true, "flat")
	t.eq(r.susp_value_div, 0.0, "susp_value_div 0")
	t.eq(r.place_min, 0, "place_min 0")
	t.done()


func test_parse_overrides_and_validation(t) -> void:
	var errs := PackedStringArray()
	var p := Params.parse_text('{"board_keep":"year","profit_scope":"last_row_col","place_min":1,'
		+ '"clean_mode":"by_ref","noref_clean":"none","susp_value_div":500,"greedy_margin":2.5}', errs)
	t.eq(errs.size(), 0, "合法覆盖无错误")
	t.eq(typeof(p["place_min"]), TYPE_INT, "place_min 转成 int（JSON 数字是 float）")
	var r := RuleSet.new()
	Params.apply_to(r, p)
	t.eq(r.board_keep_year, true, "year")
	t.eq(r.profit_scope, RuleSet.PROFIT_LAST_ROW_COL, "last_row_col")
	t.eq(r.place_min, 1, "place_min 1")
	t.eq(r.clean_mode, RuleSet.CLEAN_BY_REF, "by_ref")
	t.eq(r.noref_clean_flat, false, "none")
	t.eq(r.susp_value_div, 500.0, "500")
	t.eq(p["greedy_margin"], 2.5, "greedy_margin（bot 用）")

	var bad := PackedStringArray()
	var q := Params.parse_text('{"clean_mode":"byref","place_min":1.5,"susp_value_div":-1,'
		+ '"profit_scope":1,"typo_key":3,"board_keep":"year"}', bad)
	t.eq(bad.size(), 5, "5 个错误各报一条：" + "；".join(bad))
	t.eq(q["clean_mode"], "global", "非法枚举 → 默认")
	t.eq(q["place_min"], 0, "非整数 → 默认")
	t.eq(q["susp_value_div"], 0.0, "负数 → 默认")
	t.eq(q["profit_scope"], "all", "类型错 → 默认")
	t.ok(not q.has("typo_key"), "未知键被忽略")
	t.eq(q["board_keep"], "year", "同一文件里合法的键照常生效")

	var broken := PackedStringArray()
	t.eq(Params.parse_text("{oops", broken), Params.defaults(), "坏 JSON → 全默认")
	t.eq(broken.size(), 1, "坏 JSON 报一条错误")
	var missing := PackedStringArray()
	t.eq(Params.load_file("res://data/__missing__.json", missing), Params.defaults(), "文件不存在 → 全默认")
	t.eq(missing.size(), 1, "文件不存在报一条错误")
	t.done()
