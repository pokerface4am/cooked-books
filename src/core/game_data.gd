class_name GameData
extends RefCounted
## 一局所需的全部静态数据：cards / macros / audits / quotas / params / achievements 六个 JSON。
## load_dir() / load_texts() 一次性加载并校验；任何一处不合法都返回 false、last_error 列出全部错误，
## 已有数据保持不变（不会半加载）。加载后只读，RunState 之间共享同一个实例。

const DEFAULT_DIR := "res://data"
const _RARITY_KEYS := ["C", "U", "R"]   # 下标 = CardDB.Rarity

var cards: CardDB = null
## 宏：按文件顺序的 id 列表 + id → {name:{zh,en}, desc:{zh,en}, effect:{键: 已转成正确类型的值},
##   unlock:String（成就 id；"" = 初始可用。审计规则没有此键）}
var macro_ids := PackedStringArray()
var macros := {}
## 审计规则：同上
var audit_ids := PackedStringArray()
var audits := {}
## 每季目标（下标 = season_idx）
var quotas := PackedInt64Array()
var season_names_zh := PackedStringArray()
var season_names_en := PackedStringArray()
var audit_idx := PackedInt32Array()
var macro_after := PackedInt32Array()
## 难度名 → {thr:int, fake_mul:float, audit_mul:float, quota_mul:float}（quota_mul 可省略，默认 1.0）
var difficulty := {}
## 起始牌组（CardDB 牌索引）
var start_deck := PackedInt32Array()
## 稀有度权重，下标 = CardDB.Rarity
var rarity_weights := PackedFloat64Array()
var deck_min: int = 5
var shop_cards: int = 3
var shop_macros: int = 2
var ext_audit_quota_mul: float = 1.2
## Params.load_file 的结果（完整键）
var params := {}
## 成就：按文件顺序的 id 列表 + id → {kind, arg:float, difficulties:PackedStringArray, name:{zh,en}, desc:{zh,en}}
## （见 UnlockData / Achievements）
var achievement_ids := PackedStringArray()
var achievements := {}

var last_error: String = ""


func load_dir(dir: String = DEFAULT_DIR) -> bool:
	var texts := PackedStringArray()
	var errs := PackedStringArray()
	for f in ["cards.json", "macros.json", "audits.json", "quotas.json", "params.json", "achievements.json"]:
		var path := dir.path_join(f)
		var fa := FileAccess.open(path, FileAccess.READ)
		if fa == null:
			errs.append("无法打开 %s（%s）" % [path, error_string(FileAccess.get_open_error())])
			texts.append("")
			continue
		texts.append(fa.get_as_text())
		fa.close()
	if not errs.is_empty():
		last_error = "\n".join(errs)
		return false
	return load_texts(texts[0], texts[1], texts[2], texts[3], texts[4], texts[5])


func load_texts(cards_text: String, macros_text: String, audits_text: String, quotas_text: String,
		params_text: String, achievements_text: String) -> bool:
	var errs := PackedStringArray()
	var tmp := GameData.new()
	tmp.cards = CardDB.new()
	if not tmp.cards.load_text(cards_text):
		errs.append("cards.json：" + tmp.cards.last_error)
		last_error = "\n".join(errs)
		return false   # 后面的校验依赖牌 id
	tmp._load_named("macros", macros_text, tmp.macro_ids, tmp.macros, errs)
	tmp._load_named("audits", audits_text, tmp.audit_ids, tmp.audits, errs)
	tmp._load_quotas(quotas_text, errs)
	tmp.params = Params.parse_text(params_text, errs)
	if errs.is_empty():
		UnlockData.parse(tmp, achievements_text, errs)
	if errs.is_empty():
		UnlockData.validate(tmp, errs)
	if not errs.is_empty():
		last_error = "\n".join(errs)
		return false
	_adopt(tmp)
	last_error = ""
	return true


func season_count() -> int:
	return quotas.size()


func is_audit_season(season_idx: int) -> bool:
	return audit_idx.has(season_idx)


## 年初季：第 0 季，以及每个审计季的下一季（若存在）。各年的审计规则开局一次抽好（Run.start），年初公示。
func is_year_start(season_idx: int) -> bool:
	return season_idx == 0 or (season_idx < season_count() and audit_idx.has(season_idx - 1))


## 第几年（0 起）= 第 1..season_idx 季里年初季的个数；年数 = year_of(season_count() - 1) + 1。
func year_of(season_idx: int) -> int:
	return range(1, season_idx + 1).filter(is_year_start).size()


func season_name(season_idx: int, lang: String = "zh") -> String:
	var names := season_names_en if lang == "en" else season_names_zh
	if season_idx < 0 or season_idx >= names.size():
		return ""
	return names[season_idx]


func macro_name(id: String, lang: String = "zh") -> String:
	return _text_of(macros, id, "name", lang)


func macro_desc(id: String, lang: String = "zh") -> String:
	return _text_of(macros, id, "desc", lang)


func audit_name(id: String, lang: String = "zh") -> String:
	return _text_of(audits, id, "name", lang)


func audit_desc(id: String, lang: String = "zh") -> String:
	return _text_of(audits, id, "desc", lang)


func achievement_name(id: String, lang: String = "zh") -> String:
	return _text_of(achievements, id, "name", lang)


func achievement_desc(id: String, lang: String = "zh") -> String:
	return _text_of(achievements, id, "desc", lang)


## Run.start 用的牌池 = 初始可用的牌 + unlocked 里的牌（按牌表顺序）。unlocked 一般来自 Profile。
func pool_cards(unlocked: PackedStringArray) -> PackedStringArray:
	return UnlockData.pool_of(cards.ids, cards.unlocks, unlocked)


## Run.start 用的宏池 = 初始可用的宏 + unlocked 里的宏。成就解锁了什么见 Achievements.rewards。
func pool_macros(unlocked: PackedStringArray) -> PackedStringArray:
	return UnlockData.pool_of(macro_ids, UnlockData.macro_unlocks(self), unlocked)


# ---------------- 内部 ----------------

static func _text_of(table: Dictionary, id: String, field: String, lang: String) -> String:
	if not table.has(id):
		return ""
	return table[id][field].get(lang, table[id][field]["zh"])


func _adopt(o: GameData) -> void:
	cards = o.cards
	macro_ids = o.macro_ids
	macros = o.macros
	audit_ids = o.audit_ids
	audits = o.audits
	quotas = o.quotas
	season_names_zh = o.season_names_zh
	season_names_en = o.season_names_en
	audit_idx = o.audit_idx
	macro_after = o.macro_after
	difficulty = o.difficulty
	start_deck = o.start_deck
	rarity_weights = o.rarity_weights
	deck_min = o.deck_min
	shop_cards = o.shop_cards
	shop_macros = o.shop_macros
	ext_audit_quota_mul = o.ext_audit_quota_mul
	params = o.params
	achievement_ids = o.achievement_ids
	achievements = o.achievements


static func _parse_root(file: String, text: String, errs: PackedStringArray):
	var json := JSON.new()
	if json.parse(text) != OK:
		errs.append("%s：JSON 解析失败，第 %d 行：%s" % [file, json.get_error_line(), json.get_error_message()])
		return null
	if typeof(json.data) != TYPE_DICTIONARY:
		errs.append("%s：根节点必须是对象" % file)
		return null
	return json.data


## 宏 / 审计规则：{"<key>": [{id, name:{zh,en}, desc:{zh,en}, effect:{...}}]}
func _load_named(key: String, text: String, out_ids: PackedStringArray, out: Dictionary,
		errs: PackedStringArray) -> void:
	var file := key + ".json"
	var root = _parse_root(file, text, errs)
	if root == null:
		return
	if typeof(root.get(key)) != TYPE_ARRAY or (root[key] as Array).is_empty():
		errs.append("%s：需要非空数组 %s" % [file, key])
		return
	var arr: Array = root[key]
	for i in arr.size():
		var e = arr[i]
		var where := "%s[%d]" % [file, i]
		if typeof(e) != TYPE_DICTIONARY or typeof(e.get("id")) != TYPE_STRING or e["id"] == "":
			errs.append(where + " 缺少 id")
			continue
		var id: String = e["id"]
		where = "%s(%s)" % [where, id]
		if out.has(id):
			errs.append(where + " id 重复")
			continue
		var ok := _is_text(e.get("name"), where + ".name", errs)
		ok = _is_text(e.get("desc"), where + ".desc", errs) and ok
		if typeof(e.get("effect")) != TYPE_DICTIONARY or (e["effect"] as Dictionary).is_empty():
			errs.append(where + ".effect 必须是非空对象")
			continue
		var eff := _compile_effect(e["effect"], where + ".effect", errs)
		var ul = e.get("unlock", "")
		if e.has("unlock") and (key != "macros" or typeof(ul) != TYPE_STRING or ul == ""):
			errs.append(where + ".unlock 只有宏可用，且必须是非空字符串（成就 id）")
			ok = false
		if not ok:
			continue
		out_ids.append(id)
		out[id] = {"name": {"zh": e["name"]["zh"], "en": e["name"]["en"]},
			"desc": {"zh": e["desc"]["zh"], "en": e["desc"]["en"]}, "effect": eff}
		if key == "macros":
			out[id]["unlock"] = ul


static func _is_text(v, where: String, errs: PackedStringArray) -> bool:
	if typeof(v) == TYPE_DICTIONARY and typeof(v.get("zh")) == TYPE_STRING and typeof(v.get("en")) == TYPE_STRING:
		return true
	errs.append(where + " 需要 zh 与 en 字符串")
	return false


## 按 RuleCompiler.EFFECT_SCHEMA 校验并转换类型（JSON 数字全是 float，整数字段转 int）。
func _compile_effect(src: Dictionary, where: String, errs: PackedStringArray) -> Dictionary:
	var out := {}
	for k in src:
		if not RuleCompiler.EFFECT_SCHEMA.has(k):
			errs.append("%s 未知键 %s" % [where, str(k)])
			continue
		var kind: String = RuleCompiler.EFFECT_SCHEMA[k]
		var v = src[k]
		var w := "%s.%s" % [where, k]
		match kind:
			"int", "row":
				if not _is_int(v):
					errs.append(w + " 必须是整数")
				elif kind == "row" and (int(v) < 0 or int(v) >= Evaluator.ROWS):
					errs.append(w + " 行号必须在 0~%d" % (Evaluator.ROWS - 1))
				else:
					out[k] = int(v)
			"num":
				if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
					errs.append(w + " 必须是数字")
				else:
					out[k] = float(v)
			"cells":
				var cells := _cell_list(v)
				if cells.is_empty():
					errs.append(w + " 必须是非空、不重复的 0~%d 整数数组" % (Evaluator.N - 1))
				else:
					out[k] = cells
			"bool":
				if typeof(v) != TYPE_BOOL:
					errs.append(w + " 必须是 true/false")
				else:
					out[k] = v
			"card":
				if typeof(v) != TYPE_STRING or cards.index_of(v) < 0:
					errs.append(w + " 必须是已知牌 id，实际 %s" % str(v))
				else:
					out[k] = v
	return out


func _load_quotas(text: String, errs: PackedStringArray) -> void:
	var f := "quotas.json"
	var root = _parse_root(f, text, errs)
	if root == null:
		return
	# 目标
	var q = root.get("quotas")
	if typeof(q) != TYPE_ARRAY or (q as Array).is_empty():
		errs.append(f + "：quotas 必须是非空数组")
		return
	for x in q:
		if not _is_int(x) or int(x) <= 0:
			errs.append(f + "：quotas 每项必须是正整数，实际 %s" % str(x))
		else:
			quotas.append(int(x))
	var n: int = (q as Array).size()
	# 季名
	var sn = root.get("season_names")
	if typeof(sn) != TYPE_DICTIONARY:
		errs.append(f + "：缺少 season_names")
	else:
		for lang in ["zh", "en"]:
			var names = sn.get(lang)
			if typeof(names) != TYPE_ARRAY or (names as Array).size() != n:
				errs.append(f + "：season_names.%s 必须是 %d 个字符串" % [lang, n])
				continue
			var dst := season_names_zh if lang == "zh" else season_names_en
			for s in names:
				dst.append(str(s))
	_int_list(root.get("audit_idx"), n, f + "：audit_idx", audit_idx, errs)
	_int_list(root.get("macro_after"), n, f + "：macro_after", macro_after, errs)
	if audit_idx.is_empty():
		errs.append(f + "：audit_idx 不能为空")
	_load_difficulty(root.get("difficulty"), f, errs)
	# 起始牌组
	var sd = root.get("start_deck")
	if typeof(sd) != TYPE_ARRAY or (sd as Array).is_empty():
		errs.append(f + "：start_deck 必须是非空数组")
	else:
		for id in sd:
			var ci := cards.index_of(str(id)) if typeof(id) == TYPE_STRING else -1
			if ci < 0:
				errs.append(f + "：start_deck 未知牌 %s" % str(id))
			else:
				start_deck.append(ci)
	# 稀有度权重
	var rw = root.get("rarity_weights")
	if typeof(rw) != TYPE_DICTIONARY:
		errs.append(f + "：缺少 rarity_weights")
	else:
		for k in _RARITY_KEYS:
			var w = rw.get(k)
			if (typeof(w) != TYPE_FLOAT and typeof(w) != TYPE_INT) or float(w) <= 0.0:
				errs.append(f + "：rarity_weights.%s 必须是正数" % k)
				rarity_weights.append(1.0)
			else:
				rarity_weights.append(float(w))
	deck_min = _nonneg_int(root, "deck_min", f, errs)
	shop_cards = _nonneg_int(root, "shop_cards", f, errs)
	shop_macros = _nonneg_int(root, "shop_macros", f, errs)
	var m = root.get("ext_audit_quota_mul")
	if (typeof(m) != TYPE_FLOAT and typeof(m) != TYPE_INT) or float(m) <= 0.0:
		errs.append(f + "：ext_audit_quota_mul 必须是正数")
	else:
		ext_audit_quota_mul = float(m)


func _load_difficulty(d, f: String, errs: PackedStringArray) -> void:
	if typeof(d) != TYPE_DICTIONARY or (d as Dictionary).is_empty():
		errs.append(f + "：difficulty 必须是非空对象")
		return
	for name in d:
		var e = d[name]
		var w := "%s：difficulty.%s" % [f, str(name)]
		if typeof(e) != TYPE_DICTIONARY or not _is_int(e.get("thr")) or int(e["thr"]) <= 0 \
				or not _is_pos(e.get("fake_mul")) or not _is_pos(e.get("audit_mul")) \
				or (e.has("quota_mul") and not _is_pos(e["quota_mul"])):
			errs.append(w + " 需要 thr（正整数）、fake_mul、audit_mul（正数）；quota_mul 可省略，给了须是正数")
			continue
		difficulty[name] = {"thr": int(e["thr"]), "fake_mul": float(e["fake_mul"]),
			"audit_mul": float(e["audit_mul"]), "quota_mul": float(e.get("quota_mul", 1.0))}


static func _int_list(v, n: int, where: String, out: PackedInt32Array, errs: PackedStringArray) -> void:
	if typeof(v) != TYPE_ARRAY:
		errs.append(where + " 必须是数组")
		return
	for x in v:
		if not _is_int(x) or int(x) < 0 or int(x) >= n:
			errs.append(where + " 每项必须是 0~%d 的整数，实际 %s" % [n - 1, str(x)])
		elif not out.has(int(x)):
			out.append(int(x))


## 格号数组：每项 0~N-1 的整数且不重复；不合法返回空数组。
static func _cell_list(v) -> PackedInt32Array:
	var out := PackedInt32Array()
	if typeof(v) != TYPE_ARRAY:
		return out
	for x in v:
		if not _is_int(x) or int(x) < 0 or int(x) >= Evaluator.N or out.has(int(x)):
			return PackedInt32Array()
		out.append(int(x))
	return out


static func _nonneg_int(root: Dictionary, key: String, f: String, errs: PackedStringArray) -> int:
	var v = root.get(key)
	if not _is_int(v) or int(v) < 0:
		errs.append("%s：%s 必须是 ≥ 0 的整数" % [f, key])
		return 0
	return int(v)


static func _is_int(v) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	return typeof(v) == TYPE_FLOAT and float(v) == floorf(float(v))


static func _is_pos(v) -> bool:
	return (typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT) and float(v) > 0.0
