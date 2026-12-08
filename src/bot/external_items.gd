class_name ExternalItems
extends RefCounted
## 外部 bot 协议的道具部分：state.items 视图、道具相关的合法动作、pickup / use_item / shop_reroll 的执行。
## 只调 RunItems 的公开命令（pick / use / reroll_shop / preview / use_error …），不改 RunState。
##
## 仿真里没有 3D 房间：pickup 直接调 RunItems.pick；碎纸机要的「证据」由 BotExternal 用一个列表模拟
##   （每过一季 +1 份，编号 1~3，到 3 为止；销毁的不再回来），这里只读它、返回销毁后的新列表。
## 动作参数：修正液 cell（A1..E4）、钥匙 discard_idx（items.drawer 里给出的弃牌下标），其余无参。

const LANG := "en"


## state.items：关 = {enabled:false}；开 = 抽屉 / 房间里可拾取的 / 本季拿过没有 / 证据份数 / 能否换商店。
static func view(s: RunState, enabled: bool, evidence: Array) -> Dictionary:
	if not enabled:
		return {"enabled": false}
	var db := Items.shared()
	var drawer: Array = []
	for id in s.items:
		drawer.append(_drawer_entry(s, id, evidence))
	var spawned: Array = []
	for id in RunItems.spawned(s):
		spawned.append({"id": id, "name": db.item_name(id, LANG), "desc": db.desc(id, LANG)})
	return {"enabled": true, "drawer": drawer, "drawer_cap": RunItems.DRAWER_CAP, "spawned": spawned,
		"picked_this_season": RunItems.picked_this_round(s), "evidence": evidence.size(),
		"can_reroll_shop": RunItems.can_reroll(s)}


## 抽屉里一件：{id,name,desc,usable,why?,cells?|discard?}。why 是英文原因；cells / discard 是可选参数。
static func _drawer_entry(s: RunState, id: String, evidence: Array) -> Dictionary:
	var db := Items.shared()
	var e := {"id": id, "name": db.item_name(id, LANG), "desc": db.desc(id, LANG)}
	var kind := RunItems.arg_kind(id)
	var why := ""
	if kind == "cell":
		var cells: Array = []
		for c in RunItems.old_cells(s):
			cells.append(ExternalView.cell_name(c))
		e["cells"] = cells
		why = RunItems.use_error(s, id, RunItems.old_cells(s)[0] if not cells.is_empty() else -1)
	elif kind == "discard":
		var pile: Array = []
		for k in s.discard.size():
			pile.append({"discard_idx": k, "id": s.data.cards.id_of(int(s.discard[k]["card"]))})
		e["discard"] = pile
		why = RunItems.use_error(s, id, int(s.discard[0]["uid"]) if not s.discard.is_empty() else -1)
	else:
		why = RunItems.use_error(s, id, -1, evidence)
	e["usable"] = why == ""
	if why != "":
		e["why"] = ExternalErrors.translate(why)
	return e


## 道具相关的合法动作（粗判，以命令结果为准）。关 = 无。
static func legal(s: RunState, enabled: bool, evidence: Array) -> PackedStringArray:
	var out := PackedStringArray()
	if not enabled or s.phase == RunState.Phase.END:
		return out
	if not RunItems.spawned(s).is_empty() and s.items.size() < RunItems.DRAWER_CAP:
		out.append("pickup")
	for id in s.items:
		if bool(_drawer_entry(s, id, evidence)["usable"]):
			out.append("use_item")
			break
	if RunItems.can_reroll(s):
		out.append("shop_reroll")
	return out


## 执行道具动作。返回 {ok, error, state, note, action, evidence, used}（used = 用掉的道具 id，pickup 为 ""）。
static func apply(s: RunState, act: String, a: Dictionary, enabled: bool, evidence: Array) -> Dictionary:
	if not enabled:
		return _bad("items are disabled in this run (no pickup / use_item)")
	var id := String(a.get("item", "")) if a.get("item") is String else ""
	match act:
		"pickup":
			if id == "":
				return _bad("pickup needs item (an id from items.spawned)")
			var r := RunItems.pick(s, id)
			if not r.ok:
				return _bad(r.error)
			return _good(r.state, "picked up %s (drawer %d/%d)" % [id, r.state.items.size(), RunItems.DRAWER_CAP],
				a, evidence, "")
		"shop_reroll":
			var r2 := RunItems.reroll_shop(s)
			if not r2.ok:
				return _bad(r2.error)
			return _good(r2.state, "shop re-dealt (radio)", a, evidence, "")
	if id == "":
		return _bad("use_item needs item (an id from items.drawer)")
	return _use(s, id, a, evidence)


static func _use(s: RunState, id: String, a: Dictionary, evidence: Array) -> Dictionary:
	var arg := -1
	match RunItems.arg_kind(id):
		"cell":
			arg = ExternalView.parse_cell(a.get("cell"))
			if arg < 0:
				return _bad("use_item %s needs cell (A1..E4, one of items.drawer[].cells)" % id)
		"discard":
			var k := BotExternal._int_of(a.get("discard_idx"))
			if k < 0 or k >= s.discard.size():
				return _bad("use_item %s needs discard_idx (0..%d, see items.drawer[].discard)" % [id, s.discard.size() - 1])
			arg = int(s.discard[k]["uid"])
	var r := RunItems.use(s, id, arg, evidence)
	if not r.ok:
		return _bad(r.error)
	var ev := evidence.duplicate()
	var note := _use_note(s, r.state, id, arg)
	if Items.shared().effect(id) == "shred":
		var gone := RunItems.shred_target(evidence)
		ev.erase(gone)
		note += "; destroyed evidence #%d" % gone
	return _good(r.state, note, a, ev, id)


static func _use_note(pre: RunState, s: RunState, id: String, arg: int) -> String:
	var db: CardDB = s.data.cards
	match Items.shared().effect(id):
		"extra_recalc":
			return "coffee: +1 recalc this quarter (recalcs_left %d)" % (Run.rules_for(s).recalcs_per_season - s.recalcs_used)
		"preview":
			return preview_text(s)
		"take_back_old":
			return "correction fluid: %s from %s back to hand" % [db.id_of(pre.board[arg]), ExternalView.cell_name(arg)]
		"discard_pick":
			return "cabinet key: %s from discard back to hand" % db.id_of(int(s.hand[s.hand.size() - 1]["card"]))
		"suppress_audit":
			return "seal: audit rule ignored for the rest of this quarter"
		"reroll_shop":
			if s.phase == RunState.Phase.SHOP:
				return "radio: shop re-dealt"
			return "radio tuned: in the next shop you may shop_reroll once"
		"shred":
			return "shredder: suspicion %d -> %d" % [pre.suspicion, s.suspicion]
	return "used %s" % id


## 旧计算器的预览（RunItems.preview：与 Run.recalc 同一套求值），作为 last 的文本回给 LLM。
static func preview_text(s: RunState) -> String:
	var p := RunItems.preview(s)
	var tick: float = p["tick"]
	var after := s.season_profit + tick
	var q := Run.quota(s)
	var t := "calculator preview: next recalc profit %s (rating +%d%%), quarter %s -> %s / %d (%s), suspicion -> %d" % [
		str(ExternalView.rnd(tick)), int(roundf(float(p["rating"]) * 100.0)), str(ExternalView.rnd(s.season_profit)),
		str(ExternalView.rnd(after)), q, "CLEARS quota" if after >= q else "short by %s" % str(ExternalView.rnd(q - after)),
		int(p["susp"])]
	var cells := PackedStringArray()
	var vals: PackedFloat64Array = p["values"]
	var hs: PackedByteArray = p["has"]
	for i in RunState.N:
		if s.board[i] >= 0 and hs[i] != 0:
			cells.append("%s=%s" % [ExternalView.cell_name(i), str(ExternalView.rnd(vals[i]))])
	return t + ("; cells " + " ".join(cells) if not cells.is_empty() else "")


static func _good(s: RunState, note: String, a: Dictionary, ev: Array, used: String) -> Dictionary:
	return {"ok": true, "error": "", "state": s, "note": note, "action": a, "evidence": ev, "used": used}


static func _bad(msg: String) -> Dictionary:
	return {"ok": false, "error": msg, "state": null, "note": "", "action": {}, "evidence": [], "used": ""}
