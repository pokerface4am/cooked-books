class_name UIHelp
extends RefCounted
## 界面层的说明文字与表头配置（不走 GameData，逻辑层不需要它们）：
##   data/card_help.json   {"<card id>": {"zh": "一句人话解释", "en": "..."}}，悬停卡面时显示
##   data/macro_help.json  {"<macro id>": {"zh": "完整解释", "en": "..."}}；macros.json 的 desc 是短说明
##   data/audit_help.json  {"<audit id>": {"zh": "完整解释", "en": "..."}}
##   data/company.json     表头（列 = 账务流程、行 = 业务线）、标题栏文件名、坐标轴说明，均为 {zh, en}
## 两种语言一次全读进来，取值时按 UIStrings.lang 选；缺英文回退中文（M4a：运行时切换语言不必重读文件）。
## 以「_」开头的键是文件内注释，忽略。任何文件读不到 / 格式不对都只 push_warning，
## 对应文字留空（tooltip 不显示那一行），表头回退成 A~E / 1~4，游戏照常可玩。
## 全局共享一份：shared()（第一次调用时从 res://data 读）；测试可用 load_dir() 读别的目录。

const DEFAULT_DIR := "res://data"
const LANGS := ["zh", "en"]
const COL_KEYS := ["A", "B", "C", "D", "E"]
const ROW_KEYS := ["1", "2", "3", "4"]

var cards_by_lang := {"zh": {}, "en": {}}    ## lang → {card id → 文字}
var macros_by_lang := {"zh": {}, "en": {}}   ## lang → {macro id → 文字}
var audits_by_lang := {"zh": {}, "en": {}}   ## lang → {audit id → 文字}
var sheet_titles := {}                       ## lang → 标题栏文件名（没读到就没有这个键）
var axis_helps := {}                         ## lang → 坐标轴说明
var col_names_by_lang := {}                  ## lang → PackedStringArray(5)；没读到就没有这个键
var row_names_by_lang := {}                  ## lang → PackedStringArray(4)
var warnings := PackedStringArray()

## 当前语言下的标题栏文件名 / 坐标轴说明；空串 = 没读到。
var sheet_title: String:
	get:
		return _pick_text(sheet_titles)
var axis_help: String:
	get:
		return _pick_text(axis_helps)

static var _shared: UIHelp = null


static func shared() -> UIHelp:
	if _shared == null:
		_shared = load_dir(DEFAULT_DIR)
	return _shared


static func load_dir(dir: String) -> UIHelp:
	var h := UIHelp.new()
	h.cards_by_lang = h._read_map(dir.path_join("card_help.json"))
	h.macros_by_lang = h._read_map(dir.path_join("macro_help.json"))
	h.audits_by_lang = h._read_map(dir.path_join("audit_help.json"))
	h._read_company(dir.path_join("company.json"))
	for w in h.warnings:
		push_warning("UIHelp：" + w)
	return h


func card(id: String) -> String:
	return _lookup(cards_by_lang, id)


func macro(id: String) -> String:
	return _lookup(macros_by_lang, id)


func audit(id: String) -> String:
	return _lookup(audits_by_lang, id)


## 列头「A 凭证」/「A Vouchers」；没读到 company.json 时只有「A」。
func col_label(c: int) -> String:
	return _join(COL_KEYS[c], _axis_name(col_names_by_lang, c))


## 行头「1 零售」/「1 Retail」；没读到时只有「1」。
func row_label(r: int) -> String:
	return _join(ROW_KEYS[r], _axis_name(row_names_by_lang, r))


## 检查每张牌都有（中文）解释；缺的只警告（返回缺的 id）。
func check_cards(db: CardDB) -> PackedStringArray:
	var missing := PackedStringArray()
	var zh: Dictionary = cards_by_lang["zh"]
	for i in db.count():
		if String(zh.get(db.id_of(i), "")) == "":
			missing.append(db.id_of(i))
	if not missing.is_empty() and not zh.is_empty():
		push_warning("UIHelp：card_help.json 缺这些牌的解释：" + ", ".join(missing))
	return missing


static func _join(key: String, label: String) -> String:
	return key if label == "" else "%s %s" % [key, label]


## 按当前语言取 id 的文字，缺则回退中文，再缺返回 ""。
static func _lookup(by_lang: Dictionary, id: String) -> String:
	var cur: Dictionary = by_lang.get(UIStrings.lang, {})
	if cur.has(id):
		return String(cur[id])
	return String((by_lang.get("zh", {}) as Dictionary).get(id, ""))


static func _pick_text(by_lang: Dictionary) -> String:
	return String(by_lang.get(UIStrings.lang, by_lang.get("zh", "")))


static func _axis_name(by_lang: Dictionary, k: int) -> String:
	var names: Variant = by_lang.get(UIStrings.lang, by_lang.get("zh"))
	return (names as PackedStringArray)[k] if names is PackedStringArray else ""


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		warnings.append("找不到 " + path)
		return null
	var text := FileAccess.get_file_as_string(path)
	var j := JSON.new()
	if j.parse(text) != OK:
		warnings.append("%s 第 %d 行 JSON 解析失败：%s" % [path, j.get_error_line(), j.get_error_message()])
		return null
	return j.data


## {id: {zh, en}} → {zh: {id: 文字}, en: {id: 文字}}。每项至少要有 zh；en 可缺（取值时回退 zh）。
func _read_map(path: String) -> Dictionary:
	var out := {"zh": {}, "en": {}}
	var d: Variant = _read_json(path)
	if d == null:
		return out
	if not (d is Dictionary):
		warnings.append(path + " 顶层应是对象")
		return out
	for k in d:
		var key := String(k)
		if key.begins_with("_"):
			continue
		var v: Variant = d[k]
		if not (v is Dictionary) or not (v.get("zh") is String):
			warnings.append("%s 的「%s」应是 {\"zh\": ..., \"en\": ...}" % [path, key])
			continue
		for lang in LANGS:
			if v.get(lang) is String:
				out[lang][key] = v[lang]
	return out


func _read_company(path: String) -> void:
	var d: Variant = _read_json(path)
	if d == null:
		return
	if not (d is Dictionary):
		warnings.append(path + " 顶层应是对象")
		return
	sheet_titles = _texts(d.get("sheet_title"))
	axis_helps = _texts(d.get("axis_help"))
	for lang in LANGS:
		var cols := _axis(d.get("cols"), COL_KEYS, path + ".cols", lang)
		var rows := _axis(d.get("rows"), ROW_KEYS, path + ".rows", lang)
		if cols.size() == COL_KEYS.size():
			col_names_by_lang[lang] = cols
		if rows.size() == ROW_KEYS.size():
			row_names_by_lang[lang] = rows


## {"zh": "...", "en": "..."} → 只留是字符串的语言；不是这种形状返回 {}。
static func _texts(v: Variant) -> Dictionary:
	var out := {}
	if v is Dictionary:
		for lang in LANGS:
			if v.get(lang) is String:
				out[lang] = v[lang]
	return out


## 表头数组：须按 keys 的顺序逐个对上 key，且每项有该语言文字；否则这一语言整组作废（取值时回退中文 / 纯坐标）。
func _axis(v: Variant, keys: Array, where: String, lang: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not (v is Array) or (v as Array).size() != keys.size():
		if lang == "zh":
			warnings.append("%s 应是 %d 项的数组，回退成纯坐标" % [where, keys.size()])
		return out
	for k in keys.size():
		var e: Variant = v[k]
		if not (e is Dictionary) or String(e.get("key", "")) != keys[k] or not (e.get(lang) is String):
			warnings.append("%s[%d] 应是 {key:\"%s\", %s:...}，该语言回退" % [where, k, keys[k], lang])
			return PackedStringArray()
		out.append(e[lang])
	return out
