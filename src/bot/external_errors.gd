class_name ExternalErrors
extends RefCounted
## 外部 bot 协议的错误英译：Run / RunItems / UnlockData 的中文错误 → 英文（LLM 读英文更稳）。
## TABLE 每条 [中文模板, 英文模板]：中文模板里的 %d / %s 是占位符，匹配时按正则捕获，依次代入英文模板的 %s；
## 模板之后多出来的文字（如「params 不合法：」后面的细节）原样接在英文后面。
## 没有中文字符的消息（bot 自己的英文提示）原样返回；有中文但未命中 → "error: " + 原文。
## 新增 Run 错误时须在这里补一条：tests/test_bot_external.gd 会 grep 源码逐条检查。

const TABLE := [
	# Run（src/core/run.gd）
	["GameData 未加载", "game data not loaded"],
	["未知难度 %s", "unknown difficulty %s"],
	["params 不合法：", "invalid params:"],
	["不在出牌阶段", "not in the play phase (you are in the shop: use shop_* actions)"],
	["手牌下标 %d 越界", "hand index %s out of range (indexes shift after each place: use the CURRENT hand)"],
	["格 %d 越界", "cell %s out of range (use A1..E4)"],
	["本回合最多放 %d 张", "you already placed the max %s cards this turn: recalc now, take_back, or place onto a NEW cell to swap"],
	["只能拿回本回合放的牌", "take_back only works on cards placed THIS turn (NEW cells)"],
	["本回合至少放 %d 张", "place at least %s card(s) this turn before recalc"],
	["不在商店阶段", "not in the shop phase"],
	["商店牌下标 %d 越界", "shop card idx %s out of range"],
	["本次商店没有宏 %s", "macro %s is not offered in this shop"],
	["本次商店已经删过牌", "you already deleted a card in this shop"],
	["牌库不能少于 %d 张", "your deck cannot go below %s cards"],
	["找不到可删的牌 uid=%d", "no deletable card with uid=%s"],
	["已经是最后一季", "this is already the last quarter"],
	["未知的结束原因 %s", "unknown end reason %s"],
	["这一局已经结束", "the run is over"],
	# UnlockData（Run.start 透传）
	["解锁池含未知%s %s", "unlock pool has an unknown %s %s"],
	["解锁池缺少起始牌组里的%s %s", "unlock pool lacks starter-deck %s %s"],
	# RunItems.ERR（src/core/run_items.gd；「这一局已经结束」与 Run 相同，上面已有）
	["本局不用道具", "items are disabled in this run"],
	["没有这种道具", "no such item (see items.drawer / items.spawned ids)"],
	["这里没有这件道具", "that item is not in the room now (pick only from items.spawned)"],
	["这一季已经拿过一件道具了", "you already picked up an item this quarter (one per quarter)"],
	["抽屉满了", "your drawer is full (2 items): use one first"],
	["抽屉里没有这件道具", "that item is not in your drawer (pick it up first)"],
	["只能在出牌阶段用", "this item can only be used in the play phase"],
	["只能在商店里用", "this can only be done in the shop"],
	["本季还没重算过，咖啡先留着", "coffee only helps after at least one recalc this quarter"],
	["这一格没有可以拿回的旧牌", "that cell has no earlier-turn card to take back (see items.drawer[].cells)"],
	["本回合放的牌直接点就能拿回", "that card was placed THIS turn: use take_back instead of correction fluid"],
	["找不到这张牌的原牌", "the original of that card cannot be found"],
	["弃牌堆里没有这张牌", "that card is not in the discard pile"],
	["审计季才用得上印章", "the seal only works in an AUDIT quarter that has an audit rule"],
	["本季已经盖过章了", "the seal was already used this quarter"],
	["收音机已经调好台了", "the radio is already tuned (next shop can shop_reroll)"],
	["这次商店不能换一批", "this shop cannot be re-dealt (needs the radio)"],
	["没有证据可销毁", "no evidence to destroy (shredder needs items.evidence > 0)"],
]
## 捕获到的中文词 → 英文（UnlockData 的「牌」「宏」）
const WORDS := {"牌": "card", "宏": "macro"}

static var _compiled: Array = []


## 中文错误 → 英文；见文件头。
static func translate(msg: String) -> String:
	if not has_cjk(msg):
		return msg
	for e in _patterns():
		var m: RegExMatch = (e[0] as RegEx).search(msg)
		if m == null:
			continue
		var caps: Array = []
		for k in range(1, m.get_group_count()):
			caps.append(WORDS.get(m.get_string(k), m.get_string(k)))
		var en: String = String(e[1]) % caps if not caps.is_empty() else String(e[1])
		var rest := m.get_string(m.get_group_count()).strip_edges()
		return en + (" " + rest if rest != "" else "")
	return "error: " + msg


## 命中表里某条（测试用）。
static func covered(msg: String) -> bool:
	var t := translate(msg)
	return not t.begins_with("error: ") and not has_cjk(t)


static func has_cjk(t: String) -> bool:
	for i in t.length():
		var c := t.unicode_at(i)
		if (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0x3000 and c <= 0x303F) or (c >= 0xFF00 and c <= 0xFFEF):
			return true
	return false


## error 消息附带的关键约束（让 LLM 不用回看 state 就知道怎么改）。
static func context(s: RunState, legal: PackedStringArray) -> Dictionary:
	var rules := Run.rules_for(s)
	return {"legal": Array(legal), "phase": "shop" if s.phase == RunState.Phase.SHOP else "play",
		"place_max": rules.place_max, "place_min": rules.place_min, "placed_this_turn": s.turn_placements.size(),
		"recalcs_left": rules.recalcs_per_season - s.recalcs_used, "hand_n": s.hand.size()}


## 模板 → 正则（^ 转义后的模板，%d → (-?\d+)，%s → (\S+)，末尾 (.*)$ 收余下文字）。只编译一次。
static func _patterns() -> Array:
	if not _compiled.is_empty():
		return _compiled
	for e in TABLE:
		var src := "^"
		var parts := String(e[0]).split("%")
		for k in parts.size():
			var p := parts[k]
			if k > 0:
				src += "(-?\\d+)" if p.begins_with("d") else "(\\S+)"
				p = p.substr(1)
			src += _escape(p)
		var re := RegEx.new()
		re.compile(src + "(.*)$")
		_compiled.append([re, e[1]])
	return _compiled


static func _escape(t: String) -> String:
	var out := ""
	for ch in t:
		out += ("\\" + ch) if "\\^$.|?*+()[]{}".contains(ch) else ch
	return out
