class_name BotRandom
extends BotBase
## 随机 bot（基线）：所有随机都来自按局种子派生的 Rng（不用引擎全局随机），同种子完全可复现。
##   放牌：张数在 [place_min, min(place_max, 手牌数)] 里均匀取；手牌不重复随机取，格不重复随机取（可覆盖旧牌）。
##   商店：三选一 / 宏 / 删牌各自 50% 领（做），领的话在可选项里均匀取（删牌须 Run.can_delete）。

const SEED_SALT := 0x5BD1E995

var _rng := Rng.new(0)


func bot_name() -> String:
	return "random"


func begin_run(s: RunState) -> void:
	_rng = Rng.new((s.seed * 2654435761 + SEED_SALT) & Rng.MASK32)


func decide_turn(s: RunState) -> Array:
	var rules := Run.rules_for(s)
	var hi := mini(rules.place_max, s.hand.size())
	var lo := mini(rules.place_min, hi)
	var n := lo + _rng.next_int(hi - lo + 1)
	var hands: Array = []
	for k in s.hand.size():
		hands.append(k)
	hands = _rng.shuffle(hands)
	var cells: Array = []
	for c in Evaluator.N:
		cells.append(c)
	cells = _rng.shuffle(cells)
	var out: Array = []
	for k in n:
		var h: int = hands[k]
		out.append({"hand_index": h, "cell": int(cells[k]), "uid": int(s.hand[h]["uid"])})
	return out


func decide_shop(s: RunState) -> Dictionary:
	var out := {"card_index": -1, "macro_id": "", "delete_uid": -1}
	var cards: Array = s.shop.get("cards", [])
	if not cards.is_empty() and _rng.next_float() < 0.5:
		out["card_index"] = _rng.next_int(cards.size())
	var macros: Array = s.shop.get("macros", [])
	if not macros.is_empty() and _rng.next_float() < 0.5:
		out["macro_id"] = String(macros[_rng.next_int(macros.size())])
	if _rng.next_float() < 0.5 and Run.can_delete(s):
		var owned := owned_cards(s)
		out["delete_uid"] = int(owned[_rng.next_int(owned.size())]["uid"])
	return out
