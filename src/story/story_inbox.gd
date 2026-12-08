class_name StoryInbox
extends RefCounted
## 「来件与动静」列表的纯函数（从 StoryRunner 拆出来，单文件 ≤ 400 行）。列表最旧在前，两种条目：
##   审计员来件  {id, season, text: {zh, en}}（StoryRunner._show_auditor 加）
##   房间动静    {id: "room:<类>:<季>", season, kind: "room", cat, subjects: [对象 id…], text: {zh, en}}
##     类 cat ∈ clue（新线索出现）/ item（道具刷出）/ safe（保险柜可开）/ boss（老板节点已说）。
##     一季内同类只有一条：同季同类的新对象并进这一条（text 两种语言各自用「；」/「; 」接上），同一对象不重复记。
## Pure helpers for the "Mail & Office" list: auditor mail plus room notes (one note per category per season;
## new subjects of the same category merge into it).
## 存档：整个列表在 world.flags.story_inbox（StoryRunner 写），读档时 from_save 校验（类型不对的条目丢掉）。

const KIND_ROOM := "room"
const CATS: Array[String] = ["clue", "item", "safe", "boss"]
const SEP := {"zh": "；", "en": "; "}


## 动静条目的 id。
static func room_id(cat: String, season: int) -> String:
	return "room:%s:%d" % [cat, season]


static func is_room(it: Dictionary) -> bool:
	return String(it.get("kind", "")) == KIND_ROOM


## 这一季这一类已经记过这个对象了吗。
static func has_note(list: Array, cat: String, season: int, subject: String) -> bool:
	var it := _find(list, room_id(cat, season))
	return not it.is_empty() and (it.get("subjects", []) as Array).has(subject)


## 记一条动静（见文件头），返回新列表（不改入参）。已记过同一对象时原样返回副本。
## Add a room note, returning a new list; the input is never modified.
static func add_note(list: Array, cat: String, season: int, subject: String, part: Dictionary) -> Array:
	var out := list.duplicate(true)
	if has_note(out, cat, season, subject):
		return out
	var id := room_id(cat, season)
	for i in out.size():
		if String(out[i].get("id", "")) == id:
			var it: Dictionary = out[i]
			(it["subjects"] as Array).append(subject)
			var text := {}
			for lang in ["zh", "en"]:
				text[lang] = String(it["text"].get(lang, "")) + SEP[lang] + String(part.get(lang, ""))
			it["text"] = text
			return out
	out.append({"id": id, "season": season, "kind": KIND_ROOM, "cat": cat, "subjects": [subject],
		"text": {"zh": String(part.get("zh", "")), "en": String(part.get("en", ""))}})
	return out


## 两种语言的界面串（strings_zh / strings_en 同一个键；缺键时 fallback 键）。args 两种语言共用。
static func part(key: String, args: Array = [], fallback := "") -> Dictionary:
	var k := key if UIStrings.has_key(key) or fallback == "" else fallback
	var out := {}
	for lang in ["zh", "en"]:
		var s := UIStrings.resolve(k, lang, UIStrings.T_ZH, UIStrings.T_EN)
		out[lang] = s % args if not args.is_empty() else s
	return out


## 老板节点已说：「方总来过：『第一句』」（两种语言各取各的第一句）。
static func boss_part(first: Dictionary) -> Dictionary:
	var out := {}
	for lang in ["zh", "en"]:
		var line := String(first.get(lang, first.get("zh", "")))
		out[lang] = UIStrings.resolve("room_boss", lang, UIStrings.T_ZH, UIStrings.T_EN) % line
	return out


## 存档里的列表（类型不对的条目丢掉；动静条目保留 kind / cat / subjects）。
static func from_save(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	for it in raw:
		if not (it is Dictionary and it.get("id") is String and (it.get("season") is int or it.get("season") is float)
				and it.get("text") is Dictionary and StoryData.check_text(it["text"]) == ""):
			continue
		var e := {"id": it["id"], "season": int(it["season"]), "text": it["text"]}
		if is_room(it) and CATS.has(String(it.get("cat", ""))) and it.get("subjects") is Array:
			e.merge({"kind": KIND_ROOM, "cat": String(it["cat"]),
				"subjects": (it["subjects"] as Array).map(func(v: Variant) -> String: return str(v))})
		out.append(e)
	return out


static func _find(list: Array, id: String) -> Dictionary:
	for it in list:
		if it is Dictionary and String(it.get("id", "")) == id:
			return it
	return {}
