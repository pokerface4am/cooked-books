class_name UnlockData
extends RefCounted
## 解锁 / 成就的静态数据（M6）：解析 data/achievements.json，校验 cards.json / macros.json 的 unlock 字段，
## 以及「解锁池」的规范化。GameData.load_texts 调用 parse() / validate()；Run.start 调用 normalize_pool()。
##
## 约定：
## - 牌 / 宏没有 unlock 字段 = 初始可用（starter）；有则值为成就 id，达成后才进商店。
## - 「池」（Run.start 的 unlocked_cards / unlocked_macros）是白名单：可用的全部 id；空数组 = 全部可用。
##   UI 要从 Profile 的「已解锁 id」得到池，用 GameData.pool_cards / pool_macros（= 初始可用 + 已解锁），
##   不要把 Profile 的列表直接传进去（Profile 为空时会变成「全部可用」）。
## - 规范化后的池按数据文件顺序、去重；若覆盖了全部牌（宏），存成空数组——全开时状态与旧版逐位一致。

## 成就判定种类 → 参数类型（"" = 不需要 arg）。判定逻辑见 Achievements。
const KINDS := {"reach_season": "season", "pass_season": "season", "runs_started": "count",
	"bust_in_audit": "", "max_cell": "num", "win": "", "no_fake_win": "", "susp_ratio_win": "ratio",
	"macros_taken": "count"}


## 解析 achievements.json 写进 d.achievement_ids / d.achievements。需要 d.difficulty、d.quotas 已加载。
static func parse(d: GameData, text: String, errs: PackedStringArray) -> void:
	var f := "achievements.json"
	var root = GameData._parse_root(f, text, errs)
	if root == null:
		return
	if typeof(root.get("achievements")) != TYPE_ARRAY or (root["achievements"] as Array).is_empty():
		errs.append(f + "：需要非空数组 achievements")
		return
	var arr: Array = root["achievements"]
	for i in arr.size():
		_parse_one(d, arr[i], "%s[%d]" % [f, i], errs)


## 交叉校验：unlock 指向的成就必须存在；起始牌组不能含锁定牌；自动填充放的牌必须初始可用。
static func validate(d: GameData, errs: PackedStringArray) -> void:
	var db := d.cards
	for i in db.count():
		var u := db.unlocks[i]
		if u != "" and not d.achievements.has(u):
			errs.append("cards.json(%s).unlock 指向不存在的成就 %s" % [db.id_of(i), u])
	for id in d.macro_ids:
		var u: String = d.macros[id]["unlock"]
		if u != "" and not d.achievements.has(u):
			errs.append("macros.json(%s).unlock 指向不存在的成就 %s" % [id, u])
		var af = d.macros[id]["effect"].get("autofill_card_id", "")
		if af != "" and db.index_of(af) >= 0 and not db.is_starter(db.index_of(af)):
			errs.append("macros.json(%s).effect.autofill_card_id 是锁定牌 %s（会绕过解锁）" % [id, af])
	for ci in d.start_deck:
		if not db.is_starter(ci):
			errs.append("quotas.json：start_deck 含锁定牌 %s（unlock=%s）" % [db.id_of(ci), db.unlocks[ci]])


## 校验并规范化池。返回 {ids: PackedStringArray（规范化后，空 = 全部）, error: String}。
## known：全部 id（数据文件顺序）；required：必须在池里的 id（起始牌组）。
static func normalize_pool(given: PackedStringArray, known: PackedStringArray, required: PackedStringArray,
		what: String) -> Dictionary:
	if given.is_empty():
		return {"ids": PackedStringArray(), "error": ""}
	for id in given:
		if not known.has(id):
			return {"ids": PackedStringArray(), "error": "解锁池含未知%s %s" % [what, id]}
	for id in required:
		if not given.has(id):
			return {"ids": PackedStringArray(), "error": "解锁池缺少起始牌组里的%s %s" % [what, id]}
	var out := PackedStringArray()
	for id in known:
		if given.has(id):
			out.append(id)
	if out.size() == known.size():
		out = PackedStringArray()
	return {"ids": out, "error": ""}


## 初始可用 + unlocked 里认识的锁定物，按数据文件顺序。unlocks[i] == "" 表示初始可用。
static func pool_of(known: PackedStringArray, unlocks: PackedStringArray,
		unlocked: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for i in known.size():
		if unlocks[i] == "" or unlocked.has(known[i]):
			out.append(known[i])
	return out


## 各宏的解锁成就 id（与 d.macro_ids 对齐；"" = 初始可用）。
static func macro_unlocks(d: GameData) -> PackedStringArray:
	var out := PackedStringArray()
	for id in d.macro_ids:
		out.append(d.macros[id]["unlock"])
	return out


# ---------------- 内部 ----------------

static func _parse_one(d: GameData, e, where: String, errs: PackedStringArray) -> void:
	if typeof(e) != TYPE_DICTIONARY or typeof(e.get("id")) != TYPE_STRING or e["id"] == "":
		errs.append(where + " 缺少 id")
		return
	var id: String = e["id"]
	where = "%s(%s)" % [where, id]
	if d.achievements.has(id):
		errs.append(where + " id 重复")
		return
	var kind = e.get("kind")
	if typeof(kind) != TYPE_STRING or not KINDS.has(kind):
		errs.append("%s.kind 未知：%s" % [where, str(kind)])
		return
	var n0 := errs.size()
	GameData._is_text(e.get("name"), where + ".name", errs)
	GameData._is_text(e.get("desc"), where + ".desc", errs)
	var arg := _arg_of(d, e, KINDS[kind], where, errs)
	var diffs := _diffs_of(d, e, kind, where, errs)
	if errs.size() > n0:
		return
	d.achievement_ids.append(id)
	d.achievements[id] = {"kind": kind, "arg": arg, "difficulties": diffs,
		"name": {"zh": e["name"]["zh"], "en": e["name"]["en"]},
		"desc": {"zh": e["desc"]["zh"], "en": e["desc"]["en"]}}


static func _arg_of(d: GameData, e: Dictionary, kind: String, where: String, errs: PackedStringArray) -> float:
	var v = e.get("arg")
	if kind == "":
		if e.has("arg"):
			errs.append(where + ".arg 本种类不需要参数")
		return 0.0
	var num: bool = typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT
	var x := float(v) if num else NAN
	var ok := num
	match kind:
		"season":
			ok = ok and GameData._is_int(v) and x >= 0.0 and x < d.season_count()
		"count":
			ok = ok and GameData._is_int(v) and x >= 1.0
		"num":
			ok = ok and x > 0.0 and not is_inf(x)
		"ratio":
			ok = ok and x > 0.0 and x <= 1.0
	if not ok:
		errs.append("%s.arg 不合法（%s）：%s" % [where, kind, str(v)])
		return 0.0
	return x


## 只有 win 可以带 difficulties（非空、都是已知难度）；省略 = 任意难度。
static func _diffs_of(d: GameData, e: Dictionary, kind: String, where: String,
		errs: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	if not e.has("difficulties"):
		return out
	var v = e["difficulties"]
	if kind != "win":
		errs.append(where + ".difficulties 只有 win 种类可用")
		return out
	if typeof(v) != TYPE_ARRAY or (v as Array).is_empty():
		errs.append(where + ".difficulties 必须是非空数组")
		return out
	for x in v:
		if typeof(x) != TYPE_STRING or not d.difficulty.has(x):
			errs.append("%s.difficulties 未知难度 %s" % [where, str(x)])
		elif not out.has(x):
			out.append(x)
	return out
