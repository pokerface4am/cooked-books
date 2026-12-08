class_name Items
extends RefCounted
## 道具表（data/items.json，2026-10-17 道具系统）：只读静态数据，按文件顺序。纯逻辑层，不碰 UI / 3D。
## Item table (data/items.json): read-only, file order. Pure logic layer.
##   每条 {id, name{zh,en}, desc{zh,en}, anchor, effect}；id、anchor、effect 各自唯一，effect 必须在 EFFECTS 里。
##   shared()：进程内只读一次（GameData 不改，道具表单独加载）；读失败时 push_error，ids 为空 = 没有道具可刷。
## Loaded once per process via shared(); on error push_error and ids stays empty (no items spawn).

const PATH := "res://data/items.json"
## RunItems 认识的效果名（每种道具一个）。Effect names RunItems knows (one per item).
const EFFECTS: Array[String] = ["extra_recalc", "preview", "take_back_old", "discard_pick", "suppress_audit",
	"reroll_shop", "shred"]

static var _shared: Items = null

var ids := PackedStringArray()
var by_id := {}           ## id → 条目 / id → entry
var last_error := ""


## 全局共享的一份（第一次调用时读文件）。The shared instance (loaded on first call).
static func shared() -> Items:
	if _shared == null:
		_shared = Items.new()
		if not _shared.load_file():
			push_error("Items：" + _shared.last_error)
	return _shared


## 读并校验；有错返回 false（错误拼进 last_error，合法条目照常可用）。Load + validate.
func load_file(path := PATH) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		last_error = "读不到 %s" % path
		return false
	return load_text(f.get_as_text())


func load_text(text: String) -> bool:
	ids = PackedStringArray()
	by_id = {}
	var errs := PackedStringArray()
	var root: Variant = JSON.parse_string(text)
	var list: Variant = root.get("items") if root is Dictionary else null
	if not (list is Array):
		last_error = "items.json 须是 {items: [...]}"
		return false
	var seen := {}
	for e in list:
		var why := _check(e, seen)
		if why != "":
			errs.append(why)
			continue
		ids.append(e["id"])
		by_id[e["id"]] = e
	last_error = "；".join(errs)
	return errs.is_empty()


func has(id: String) -> bool:
	return by_id.has(id)


func item_name(id: String, lang := "zh") -> String:
	return _text(id, "name", lang)


func desc(id: String, lang := "zh") -> String:
	return _text(id, "desc", lang)


func anchor(id: String) -> String:
	return String(by_id.get(id, {}).get("anchor", ""))


func effect(id: String) -> String:
	return String(by_id.get(id, {}).get("effect", ""))


## 按效果名找道具 id（没有返回 ""）。Item id with this effect ("" if none).
func id_of_effect(eff: String) -> String:
	for id in ids:
		if effect(id) == eff:
			return id
	return ""


func _text(id: String, field: String, lang: String) -> String:
	var d: Variant = by_id.get(id, {}).get(field, {})
	if not (d is Dictionary):
		return id
	var v: Variant = d.get(lang, d.get("zh", id))
	return String(v) if v is String and v != "" else String(d.get("zh", id))


static func _check(e: Variant, seen: Dictionary) -> String:
	if not (e is Dictionary):
		return "条目须是对象"
	for k in ["id", "anchor", "effect"]:
		if not (e.get(k) is String) or String(e[k]) == "":
			return "条目缺 %s" % k
	var id := String(e["id"])
	for k in ["name", "desc"]:
		var t: Variant = e.get(k)
		if not (t is Dictionary) or not (t.get("zh") is String) or not (t.get("en") is String):
			return "%s：%s 须是 {zh, en}" % [id, k]
	if not EFFECTS.has(String(e["effect"])):
		return "%s：未知效果 %s" % [id, e["effect"]]
	for k in ["id", "anchor", "effect"]:
		var key := "%s:%s" % [k, e[k]]
		if seen.has(key):
			return "%s：%s 重复" % [id, k]
		seen[key] = true
	return ""
