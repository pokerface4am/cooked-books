class_name ClueBook
extends RefCounted
## 线索物件表（data/story/clues.json，结构见文件里的 _doc；设计见 docs/design/cooked-books.md 11.3）。
## load_file 读一次并逐条校验：缺字段 / 类型不对 / kind 不认识 / id 重复 → push_error 并丢掉这一条（不崩）。
## 文案（title / body）是 {zh, en}，显示时经 OfficeText.pick（= UIStrings.pick）按当前语言取。
## 保险柜密码规则也放这里（纯函数，GameRoot / 测试都能用）：safe_code_for(上季利润)。
## 可选字段（档案位周期门槛，设计文档 11.0 / 11.3）：from_cycle（第几个周期起出现，缺省 1）、
## evidence_from_cycle（证据从第几个周期起才在，缺省 1；保险柜的 U 盘 = 4，之前开柜是空柜）。给了须是 ≥ 1 的整数。

const PATH := "res://data/story/clues.json"
const KINDS: Array[String] = ["note", "fax", "letter", "contract", "radio", "safe", "report"]
## 字段 → 期望类型
## 可选的周期字段（缺省 1）
const CYCLE_FIELDS: Array[String] = ["from_cycle", "evidence_from_cycle"]
const FIELDS := {"id": TYPE_STRING, "anchor": TYPE_STRING, "from_season": TYPE_FLOAT, "kind": TYPE_STRING,
	"title": TYPE_DICTIONARY, "body": TYPE_DICTIONARY, "effect": TYPE_DICTIONARY}

var clues: Array[Dictionary] = []   ## 校验通过的条目（from_season 已转成 int），文件顺序
var _by_id := {}
var _by_anchor := {}


## 读并校验；文件读不到 / 不是合法 JSON 返回 false（clues 为空）。
func load_file(path := PATH) -> bool:
	clues.clear()
	_by_id.clear()
	_by_anchor.clear()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("ClueBook：读不到 %s（%s）" % [path, error_string(FileAccess.get_open_error())])
		return false
	var v: Variant = JSON.parse_string(f.get_as_text())
	if not (v is Dictionary) or not ((v as Dictionary).get("clues") is Array):
		push_error("ClueBook：%s 不是 {\"clues\": [...]} 结构" % path)
		return false
	for item in (v as Dictionary)["clues"]:
		var c := _validate(item)
		if not c.is_empty():
			clues.append(c)
			_by_id[c["id"]] = c
			_by_anchor[c["anchor"]] = c
	return true


## 一条合法返回规整后的副本，否则 push_error 并返回 {}。
static func _validate(item: Variant) -> Dictionary:
	if not (item is Dictionary):
		push_error("ClueBook：条目不是对象：%s" % str(item))
		return {}
	var d: Dictionary = item
	for k in FIELDS:
		if not d.has(k):
			push_error("ClueBook：线索 %s 缺字段 %s" % [d.get("id", "?"), k])
			return {}
		if typeof(d[k]) != FIELDS[k] and not (k == "from_season" and d[k] is int):
			push_error("ClueBook：线索 %s 的 %s 类型不对" % [d.get("id", "?"), k])
			return {}
	if not KINDS.has(String(d["kind"])):
		push_error("ClueBook：线索 %s 的 kind 不认识：%s" % [d["id"], d["kind"]])
		return {}
	for k in ["title", "body"]:
		if not (d[k] as Dictionary).has("zh"):
			push_error("ClueBook：线索 %s 的 %s 缺 zh" % [d["id"], k])
			return {}
	var out := d.duplicate(true)
	out["from_season"] = int(d["from_season"])
	for k in CYCLE_FIELDS:
		var v: Variant = d.get(k, 1)
		if not (v is int or v is float) or float(v) != floorf(float(v)) or int(v) < 1:
			push_error("ClueBook：线索 %s 的 %s 须是 ≥ 1 的整数" % [d["id"], k])
			return {}
		out[k] = int(v)
	return out


func get_clue(id: String) -> Dictionary:
	return _by_id.get(id, {})


func by_anchor(anchor: String) -> Dictionary:
	return _by_anchor.get(anchor, {})


func has_clue(id: String) -> bool:
	return _by_id.has(id)


## 证据编号（effect.evidence），不是证据返回 0。
static func evidence_of(c: Dictionary) -> int:
	return int((c.get("effect", {}) as Dictionary).get("evidence", 0))


## 当前语言的标题 / 正文；vars 里的 {键} 替换进正文（如 {rule}），没给的占位原样保留。
static func title_of(c: Dictionary) -> String:
	return OfficeText.pick(c.get("title", {}))


static func body_of(c: Dictionary, vars: Dictionary = {}) -> String:
	return OfficeText.pick(c.get("body", {})).format(vars)


## 保险柜密码：利润（取绝对值、四舍五入成整数）的前四位有效数字，不足四位右边补 0。
## 3500 → 3500，14300 → 1430，20 → 2000，0 → 0000。
static func safe_code_for(profit: float) -> String:
	var digits := str(absi(roundi(profit)))
	if digits == "0":
		return "0000"
	return digits.substr(0, 4).rpad(4, "0")
