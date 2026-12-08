class_name FormulaText
extends RefCounted
## 卡面公式文本：从 CardDB 的公式数据 + data/card_text.json 模板生成（设计文档 2.3）。
## 纯静态；模板首次使用时加载并缓存。lang == "en" 用英文，其余一律中文（与 CardDB.name 一致）。
## 数字格式：整数不带小数点（2、300），小数用最短表示（0.5，不是 0.50）。
## k == 1 省略「×1」，div == 1 省略「÷1」。

const DEFAULT_PATH := "res://data/card_text.json"

static var _tpl: Dictionary = {}


## 第 i 张牌的卡面公式文本。模板缺失或损坏时 push_error 并返回 ""。
static func render(db: CardDB, i: int, lang: String) -> String:
	if i < 0 or i >= db.count():
		push_error("FormulaText.render：牌索引 %d 越界" % i)
		return ""
	var L := _lang_table(lang)
	if L.is_empty():
		return ""
	var o: int = db.ops[i]
	var op_name: String = CardDB.Op.keys()[o]
	var tpl = L["ops"].get(op_name)
	if typeof(tpl) != TYPE_STRING:
		push_error("FormulaText：模板缺少 op %s" % op_name)
		return ""
	var vars := _vars(db, i, L)
	if o == CardDB.Op.IF_FULL:
		var th_name: String = CardDB.Op.keys()[db.then_ops[i]]
		var th = L["then"].get(th_name)
		if typeof(th) != TYPE_STRING:
			push_error("FormulaText：模板缺少 then.%s" % th_name)
			return ""
		vars["then"] = (th as String).format(vars)
	return (tpl as String).format(vars)


## 数字转卡面文本：整数无小数点，小数取最短表示。
static func num(x: float) -> String:
	if x == floorf(x) and absf(x) < 1e15:
		return str(int(x))
	return String.num(x)


## 让下次 render 重新读文件（测试或热重载用）。
static func reload(path: String = DEFAULT_PATH) -> bool:
	_tpl = {}
	return _ensure_loaded(path)


static func _vars(db: CardDB, i: int, L: Dictionary) -> Dictionary:
	var ref_keys: Array = CardDB.Ref.keys()
	var names := PackedStringArray()
	var base: int = i * CardDB.MAX_REFS
	for q in db.ref_counts[i]:
		names.append(L["refs"].get(ref_keys[db.ref_slots[base + q]], "?"))
	var k: float = db.ks[i]
	var k2: float = db.k2s[i]
	var d: float = db.divs[i]
	return {
		"r0": names[0] if names.size() > 0 else "",
		"r1": names[1] if names.size() > 1 else "",
		"k": num(k),
		"k2": num(k2),
		"xk": "" if k == 1.0 else "×" + num(k),
		"xk2": "" if k2 == 1.0 else "×" + num(k2),
		"t": num(db.ts[i]),
		"div": "" if d == 1.0 else "÷" + num(d),
		"plus": "+".join(names),
		"times": "×".join(names),
		"tpct": num(db.ts[i] * 100.0) + "%",
		"cut": num(absf(float(db.susps[i]))),
		"v0": ("SUM(%s)" % names[0]) if names.size() > 0 and _is_range(db, base) else (names[0] if names.size() > 0 else ""),
	}


static func _is_range(db: CardDB, base: int) -> bool:
	var r: int = db.ref_slots[base]
	return r == CardDB.Ref.ROW or r == CardDB.Ref.COL


static func _lang_table(lang: String) -> Dictionary:
	if not _ensure_loaded(DEFAULT_PATH):
		return {}
	return _tpl["en"] if lang == "en" else _tpl["zh"]


static func _ensure_loaded(path: String) -> bool:
	if not _tpl.is_empty():
		return true
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("FormulaText：无法打开 %s" % path)
		return false
	var data = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(data) != TYPE_DICTIONARY:
		push_error("FormulaText：%s 不是合法 JSON 对象" % path)
		return false
	for lang in ["zh", "en"]:
		var L = data.get(lang)
		var ok: bool = typeof(L) == TYPE_DICTIONARY and typeof(L.get("refs")) == TYPE_DICTIONARY \
			and typeof(L.get("ops")) == TYPE_DICTIONARY and typeof(L.get("then")) == TYPE_DICTIONARY
		if not ok:
			push_error("FormulaText：%s 缺少 %s.refs/ops/then" % [path, lang])
			return false
	_tpl = data
	return true
