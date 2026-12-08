class_name PlayMoves
extends RefCounted
## 出牌阶段的拖放规则（纯函数，只读 RunState、只调 Run 命令，不碰节点）。控制器负责 toast 与重画。
## 拖拽数据：
##   {"kind": "hand", "hand_index": k, "uid": uid}   手牌第 k 张
##   {"kind": "cell", "cell": i}                    本回合刚放在格 i 的牌（非幻影）
## 「能不能放」只挡明显不成立的情况（数据形状、旧牌）；张数上限等规则仍由 Run.place 判断并给出原因。



static func hand_drag(s: RunState, k: int) -> Variant:
	if s == null or k < 0 or k >= s.hand.size():
		return null
	return {"kind": "hand", "hand_index": k, "uid": int(s.hand[k]["uid"])}


static func cell_drag(s: RunState, i: int) -> Variant:
	if s == null or i < 0 or i >= Evaluator.N or not s.placed_this_turn(i):
		return null
	return {"kind": "cell", "cell": i}


static func can_drop_on_cell(s: RunState, d: Variant, i: int) -> bool:
	if s == null or not (d is Dictionary) or i < 0 or i >= Evaluator.N:
		return false
	match String(d.get("kind", "")):
		"hand":
			return hand_index_of(s, d) >= 0
		"cell":
			return _is_live_cell(s, d)
	return false


static func can_drop_on_hand(s: RunState, d: Variant) -> bool:
	return s != null and d is Dictionary and String(d.get("kind", "")) == "cell" and _is_live_cell(s, d)


## 拖拽数据里的手牌：下标处 uid 对得上就用下标，否则按 uid 找（拖拽期间手牌可能变了）；找不到 -1。
static func hand_index_of(s: RunState, d: Dictionary) -> int:
	var k := int(d.get("hand_index", -1))
	var uid := int(d.get("uid", -1))
	if k >= 0 and k < s.hand.size() and int(s.hand[k]["uid"]) == uid:
		return k
	for j in s.hand.size():
		if int(s.hand[j]["uid"]) == uid:
			return j
	return -1


## 本回合的牌从 from 移到 to = take_back(from) 再 place(拿回的那张, to)。
## take_back 把牌追加在手牌末尾，所以 place 用最后一张。任一步失败返回失败结果，原状态不变。
static func move(s: RunState, from: int, to: int) -> Run.RunResult:
	if from == to:
		return Run.RunResult.new(false, "", s)
	var r1 := Run.take_back(s, from)
	if not r1.ok:
		return r1
	if r1.state.hand.size() != s.hand.size() + 1:
		# 逻辑层的异常路径（找不到原牌）没把牌放回手牌：不要去 place 别的牌
		return Run.RunResult.new(false, UIStrings.t("toast_move_failed"), s)
	var r2 := Run.place(r1.state, r1.state.hand.size() - 1, to)
	if not r2.ok:
		return Run.RunResult.new(false, r2.error, s)
	return r2


## 放到 i 之前那里有什么：本回合的牌 →「换下 X 回手牌」，旧牌 →「覆盖了 X」，空格 → ""。
## prefix 非空时把上面的说明用「，」接在 prefix 后面。
static func place_message(old: RunState, i: int, prefix: String = "") -> String:
	var db: CardDB = old.data.cards
	var tail := ""
	if old.placed_this_turn(i):
		tail = UIStrings.t("toast_swapped", [db.name(old.board[i], UIStrings.lang)])
	elif old.board[i] >= 0:
		tail = UIStrings.t("toast_covered", [db.name(old.board[i], UIStrings.lang)])
	if prefix == "":
		return tail
	return prefix if tail == "" else prefix + UIStrings.t("toast_join") + tail


## 放到 i 的音效：空格 card_place；换下本回合的牌 card_take；覆盖旧牌 card_cover。
static func place_sfx(old: RunState, i: int) -> String:
	if old.placed_this_turn(i):
		return "card_take"
	return "card_cover" if old.board[i] >= 0 else "card_place"


static func _is_live_cell(s: RunState, d: Dictionary) -> bool:
	var c := int(d.get("cell", -1))
	return c >= 0 and c < Evaluator.N and s.placed_this_turn(c)
