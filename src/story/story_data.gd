class_name StoryData
extends RefCounted
## 剧情数据表（data/story/*.json）的读取与逐条校验。StoryDirector.load 调它；坏条目跳过并记进 errors（不崩）。
## 文件结构（都带 _doc 说明，可省）：
##   boss.json     {nodes: [{id, priority?, trigger, lines: [{zh, en}…]}], chatter: [{id, lines: [{zh, en}…]}]}
##   auditor.json  {lines: [{id, group?, priority, trigger, once: "run" | "slot", text: {zh, en}}]}
##   endings.json  {endings: [{id, kind: "run" | "career", cond, collect?, title: {zh, en}, body: {zh, en}}]}
##   fragments.json  [{id, unlock: 成就 id, title, body}]（StoryFragments 读；这里只查结构与双语）
##   clues.json    ClueBook 读；这里查「每条都通过 ClueBook 校验」
## 文案规则：zh / en 都是非空字符串；占位符（{rule}）两种语言集合一致且都在 VARS 里。
## 同一 group 的审计员条目必须 trigger / priority / once 完全相同（它们是「同一时刻的几种说法」）。

const VARS: Array[String] = ["rule"]
const ONCE: Array[String] = ["run", "slot"]
const KINDS: Array[String] = ["run", "career"]

var boss_nodes: Array[Dictionary] = []
var chatter: Array[Dictionary] = []
var auditor: Array[Dictionary] = []
var endings: Array[Dictionary] = []
var fragments: Array[Dictionary] = []
var clue_count := 0
var errors := PackedStringArray()


func load_dir(dir: String) -> bool:
	errors.clear()
	var boss: Variant = _read(dir, "boss.json")
	var aud: Variant = _read(dir, "auditor.json")
	var end: Variant = _read(dir, "endings.json")
	var frag: Variant = _read(dir, "fragments.json")
	var groups := _group_names(boss, aud)
	boss_nodes = _list(boss, "nodes", "boss.json", _check_node.bind(groups))
	chatter = _list(boss, "chatter", "boss.json", _check_chatter)
	auditor = _list(aud, "lines", "auditor.json", _check_auditor.bind(groups))
	endings = _list(end, "endings", "endings.json", _check_ending)
	fragments = _list({"items": frag}, "items", "fragments.json", _check_fragment)
	_check_groups()
	_check_clues(dir)
	return errors.is_empty()


func _read(dir: String, file: String) -> Variant:
	var path := dir.path_join(file)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		errors.append("%s：读不到" % file)
		return null
	var v: Variant = JSON.parse_string(f.get_as_text())
	if v == null:
		errors.append("%s：不是合法 JSON" % file)
	return v


## 组名表（after / unless 引用校验用）：老板节点 id + 审计员 group（缺省 = id）。
static func _group_names(boss: Variant, aud: Variant) -> Dictionary:
	var g := {}
	if boss is Dictionary and boss.get("nodes") is Array:
		for n in boss["nodes"]:
			if n is Dictionary and n.get("id") is String:
				g[n["id"]] = true
	if aud is Dictionary and aud.get("lines") is Array:
		for e in aud["lines"]:
			if e is Dictionary and e.get("id") is String:
				g[String(e.get("group", e["id"]))] = true
	return g


## 取 root[key] 数组，逐条 check(条目) → 错误说明（"" = 合法）；合法的深拷贝进结果。id 全文件唯一。
func _list(root: Variant, key: String, file: String, check: Callable) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not (root is Dictionary) or not (root.get(key) is Array):
		errors.append("%s：缺 %s 数组" % [file, key])
		return out
	var ids := {}
	for i in (root[key] as Array).size():
		var e: Variant = root[key][i]
		var why: String = "不是对象" if not (e is Dictionary) else String(check.call(e))
		if why == "" and ids.has(e["id"]):
			why = "id 重复"
		if why != "":
			errors.append("%s %s[%d]（%s）：%s" % [file, key, i, str(e.get("id", "?")) if e is Dictionary else "?", why])
			continue
		ids[e["id"]] = true
		out.append((e as Dictionary).duplicate(true))
	return out


func _check_node(e: Dictionary, groups: Dictionary) -> String:
	if not (e.get("id") is String) or e["id"] == "":
		return "缺 id"
	if e.has("priority") and not (e["priority"] is float or e["priority"] is int):
		return "priority 须是数"
	var why := StoryDsl.validate(e.get("trigger"), groups)
	return ("trigger " + why) if why != "" else check_lines(e.get("lines"))


func _check_chatter(e: Dictionary) -> String:
	if not (e.get("id") is String) or e["id"] == "":
		return "缺 id"
	return check_lines(e.get("lines"))


func _check_auditor(e: Dictionary, groups: Dictionary) -> String:
	if not (e.get("id") is String) or e["id"] == "":
		return "缺 id"
	if e.has("group") and not (e["group"] is String):
		return "group 须是字符串"
	if not (e.get("priority") is float or e.get("priority") is int):
		return "priority 须是数"
	if not ONCE.has(e.get("once")):
		return "once 须是 run / slot"
	var why := StoryDsl.validate(e.get("trigger"), groups)
	return ("trigger " + why) if why != "" else check_text(e.get("text"))


func _check_ending(e: Dictionary) -> String:
	if not (e.get("id") is String) or e["id"] == "":
		return "缺 id"
	if not KINDS.has(e.get("kind")):
		return "kind 须是 run / career"
	if e.has("collect") and not (e["collect"] is bool):
		return "collect 须是 bool"
	var why := StoryDsl.validate(e.get("cond"))
	if why != "":
		return "cond " + why
	why = check_text(e.get("title"))
	return ("title " + why) if why != "" else check_text(e.get("body"))


func _check_fragment(e: Dictionary) -> String:
	if not (e.get("id") is String) or e["id"] == "" or not (e.get("unlock") is String):
		return "缺 id / unlock"
	var why := check_text(e.get("title"))
	return ("title " + why) if why != "" else check_text(e.get("body"))


## 同组审计员条目的 trigger / priority / once 必须一致。
func _check_groups() -> void:
	var first := {}
	for e in auditor:
		var g := String(e.get("group", e["id"]))
		var sig := [e["trigger"], float(e["priority"]), e["once"]]
		if not first.has(g):
			first[g] = sig
		elif str(first[g]) != str(sig):
			errors.append("auditor.json：组 %s 的 %s 与同组首条的 trigger / priority / once 不一致" % [g, e["id"]])


func _check_clues(dir: String) -> void:
	var raw: Variant = _read(dir, "clues.json")
	if not (raw is Dictionary) or not (raw.get("clues") is Array):
		errors.append("clues.json：缺 clues 数组")
		return
	var book := ClueBook.new()
	book.load_file(dir.path_join("clues.json"))
	clue_count = book.clues.size()
	if clue_count != (raw["clues"] as Array).size():
		errors.append("clues.json：%d 条里有 %d 条没通过 ClueBook 校验" % [(raw["clues"] as Array).size(),
			(raw["clues"] as Array).size() - clue_count])


# ======================== 文案 ========================

## {zh, en} 都是非空字符串、占位符一致且已知。合法返回 ""。
static func check_text(v: Variant) -> String:
	if not (v is Dictionary):
		return "文案须是 {zh, en}"
	for lang in ["zh", "en"]:
		if not (v.get(lang) is String) or String(v[lang]).strip_edges() == "":
			return "缺 %s 文案" % lang
	var pz := placeholders(v["zh"])
	if pz != placeholders(v["en"]):
		return "占位符中英不一致：%s / %s" % [pz, placeholders(v["en"])]
	for p in pz:
		if not VARS.has(p):
			return "未知占位符 {%s}" % p
	return ""


static func check_lines(v: Variant) -> String:
	if not (v is Array) or (v as Array).is_empty():
		return "lines 须是非空数组"
	for x in v:
		var why := check_text(x)
		if why != "":
			return why
	return ""


## 文本里的 {名字} 占位符（排序去重）。
static func placeholders(s: String) -> PackedStringArray:
	var re := RegEx.create_from_string("\\{([a-z_]+)\\}")
	var out := PackedStringArray()
	for m in re.search_all(s):
		if not out.has(m.get_string(1)):
			out.append(m.get_string(1))
	out.sort()
	return out
