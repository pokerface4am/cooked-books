extends RefCounted
## GameData：五个 JSON 一次性加载与校验。


func _read(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	var s := f.get_as_text()
	f.close()
	return s


func test_load_all(t) -> void:
	var d := GameData.new()
	t.ok(d.load_dir(), "load_dir：" + d.last_error)
	t.eq(d.cards.count(), 36, "牌 36 张（30 + 2026-10-17 规则扩展 6 张）")
	t.eq(d.macro_ids.size(), 13, "宏 13 个（+ 长期挂账）")
	t.eq(d.audit_ids.size(), 4, "审计规则 4 条")
	t.eq(d.quotas.size(), 8, "配额 8 季")
	t.eq(d.season_count(), 8, "season_count")
	t.eq(d.quotas[7], 50000, "审计季 2 目标")
	t.eq(d.season_names_zh.size(), 8, "中文季名")
	t.eq(d.season_name(3, "zh"), "审计季 1", "季名 zh")
	t.eq(d.season_name(7, "en"), "Audit 2", "季名 en")
	t.eq(d.start_deck.size(), 10, "起始牌组 10 张")
	t.eq(d.cards.id_of(d.start_deck[8]), "inflate", "起始牌组第 9 张")
	t.eq(d.deck_min, 5, "deck_min")
	t.eq(d.difficulty["strict"]["thr"], 80, "严格阈值")
	t.ok(d.is_audit_season(3) and d.is_audit_season(7) and not d.is_audit_season(4), "审计季")
	t.ok(d.is_year_start(0) and d.is_year_start(4) and not d.is_year_start(1) and not d.is_year_start(8), "年初季")
	t.eq(d.macros["hiderow"]["effect"]["hide_row"], 3, "effect 整数转 int")
	t.eq(typeof(d.macros["hiderow"]["effect"]["hide_row"]), TYPE_INT, "effect 整数类型")
	t.eq(d.macros["freeze"]["effect"]["freeze_cells"], PackedInt32Array([0]), "effect 格号数组转 PackedInt32Array")
	t.near(float(d.difficulty["loose"]["quota_mul"]), 0.9, 1e-12, "宽松 quota_mul")
	t.near(float(d.difficulty["standard"]["quota_mul"]), 1.0, 0.0, "标准 quota_mul")
	t.near(float(d.difficulty["strict"]["quota_mul"]), 1.2, 1e-12, "严格 quota_mul")
	t.near(float(d.difficulty["strict"]["fake_mul"]), 1.1, 1e-12, "严格 fake_mul")
	t.eq(d.macro_name("sprint", "en"), "Quarter-End Push", "宏英文名")
	t.eq(d.audit_name("tight"), "时间紧迫", "审计规则中文名")
	t.eq(d.params["board_keep"], "season", "params 已加载")
	t.near(d.rarity_weights[CardDB.Rarity.C], 6.0, 0.0, "稀有度权重 C")
	t.done()


func test_reject_bad_effect(t) -> void:
	var cards := _read("res://data/cards.json")
	var audits := _read("res://data/audits.json")
	var quotas := _read("res://data/quotas.json")
	var params := _read("res://data/params.json")
	var ach := _read("res://data/achievements.json")
	var d := GameData.new()
	t.ok(d.load_dir(), "先正常加载")
	var bad_macros := '{"macros":[{"id":"x","name":{"zh":"a","en":"a"},"desc":{"zh":"a","en":"a"},' \
		+ '"effect":{"hide_row":1.5,"nope":1,"autofill_card_id":"zzz","freeze_cells":[0,20]}}]}'
	t.ok(not d.load_texts(cards, bad_macros, audits, quotas, params, ach), "坏 effect 被拒")
	t.ok(d.last_error.find("hide_row") >= 0, "报出 hide_row")
	t.ok(d.last_error.find("freeze_cells") >= 0, "报出越界的 freeze_cells")
	t.ok(d.last_error.find("nope") >= 0, "报出未知键")
	t.ok(d.last_error.find("autofill_card_id") >= 0, "报出未知牌")
	t.eq(d.macro_ids.size(), 13, "失败不半加载：仍是旧数据")
	var bad_quotas := quotas.replace('"audit_idx": [3, 7]', '"audit_idx": [3, 9]')
	var macros := _read("res://data/macros.json")
	t.ok(not d.load_texts(cards, macros, audits, bad_quotas, params, ach), "audit_idx 越界被拒")
	t.ok(not d.load_texts(cards, macros, audits, quotas, '{"place_min": 5}', ach), "params 非法被拒")
	t.done()
