class_name Enumerator
extends RefCounted
## 贪心 bot 的候选枚举与评估（热路径）。设计文档 6 节「枚举 0~2 张牌的全部落点」。
##
## 候选 = 本回合要执行的 0~2 次放牌。枚举顺序（也是贪心平手时的优先顺序）：
##   1. 不放（place_min = 0 时）
##   2. 单放：去重后的手牌（同 card 索引只取第一张，按手牌顺序）× 格 0~19（place_min ≤ 1 时）
##   3. 双放：手牌位置对 (a<b)，按「无序 card 对」去重；每对先「a 在低格」再「b 在低格」，
##      低格 p 升序 × 高格 q 降序（q > p）。两张是同一种牌时两个朝向盘面相同，只算「a 在低格」。
##   手牌 3 张不同牌时共 1 + 3×20 + 3×20×19 = 1201 个候选。
##   覆盖「本回合刚放的牌」不是候选：本枚举在回合开始时调用（turn_placements 为空），双放的两格互不相同。
##
## 评估：对候选盘面 evaluate → profit（本季最后一次重算时 × tick_mul_last，与 Run.recalc 一致）
## → susp_after = max(0, 当前嫌疑 + Suspicion.gain)。
##
## 增量求值（精确，不是近似）：引用只指向阅读顺序更早的格，盘面只在 ≥ k 的格变化时，
## 0~k-1 格的值不变，可从 k 开始求值（Evaluator.evaluate 的 from_cell）。
##   - 单放 c@p：从「当前盘面」的结果复制，从 p 开始求值。
##   - 双放 (x@p, y@q)，p < q：复用 x@p 单放的结果，从 q 开始求值；q 降序遍历，
##     每次只覆写 ≥ q 的格，所以 0~q-1 一直是 x@p 的单放结果，不必每个 q 都复制。
## incremental = false 时所有求值都从 0 开始（全量），只用于测试对照。
##
## 2026-10-17 规则扩展：求值带 EvalEnv（与 Run.recalc 同一构造；候选格的重算次数置 1 = 新放的牌），
## tick 乘 (1 + 评级)；评级按「合规张数 / 满行数 / 同名成套数」计数 O(1) 增减维护，公式同 Evaluator.rating_of。
## 收尾（同日）：bonus[i] = 候选盘面上滚存（ACCUM）牌的 k 之和 × accum_weight（调用方设，默认 0 = 不加），
## 贪心用它估「滚存未来增长」；同样随 _put / _restore O(1) 维护。不影响 ticks / susp_after。

const N := 20

## 输出（结构数组，下标 0~count-1，按枚举顺序）。-1 表示该位置没有放牌。
var count: int = 0
var hand_a := PackedInt32Array()
var cell_a := PackedInt32Array()
var hand_b := PackedInt32Array()
var cell_b := PackedInt32Array()
var ticks := PackedFloat64Array()
var susp_after := PackedInt32Array()
## 候选的附加评分（见文件头；accum_weight = 0 时全 0）
var bonus := PackedFloat64Array()

## 输入：每单位滚存 k 的附加评分（贪心 = 0.5 × 之后的剩余重算次数）。run() 不改它。
var accum_weight: float = 0.0

## false = 全量求值（测试对照用）
var incremental: bool = true

var _db: CardDB = null
var _rules: RuleSet = null
var _board := PackedInt32Array()
var _base_v := PackedFloat64Array()
var _base_h := PackedByteArray()
var _v1 := PackedFloat64Array()
var _h1 := PackedByteArray()
var _v2 := PackedFloat64Array()
var _h2 := PackedByteArray()
var _susp0: int = 0
var _mul: float = 1.0
var _env: EvalEnv = null
# 评级计数（当前候选盘面）
var _cnt := PackedInt32Array()
var _row_n := PackedInt32Array()
var _clean: int = 0
var _rows: int = 0
var _sets: int = 0
var _accum_k: float = 0.0   # 候选盘面上 ACCUM 牌的 k 之和


func _init() -> void:
	_base_v.resize(N)
	_base_h.resize(N)
	_grow(2048)


## 枚举并评估 s（须在 PLAY 阶段、回合开始时）的全部候选，返回候选数。
## skip_fake = true 时跳过假账手牌（诚实 bot）。
func run(s: RunState, rules: RuleSet, skip_fake: bool = false) -> int:
	count = 0
	_db = s.data.cards
	_rules = rules
	_board = s.board.duplicate()
	_susp0 = s.suspicion
	_mul = rules.tick_mul_last if s.recalcs_used + 1 >= rules.recalcs_per_season else 1.0
	_env = EvalEnv.for_state(s, rules)
	Evaluator.evaluate(_board, _db, rules, _base_v, _base_h, 0, _env)
	_rating_init()
	# 可用手牌（位置与牌索引）
	var pos := PackedInt32Array()
	var cards := PackedInt32Array()
	for k in s.hand.size():
		var c: int = s.hand[k]["card"]
		if skip_fake and _db.role(c) == CardDB.Role.FAKE:
			continue
		pos.append(k)
		cards.append(c)
	var pmin: int = rules.place_min
	var pmax: int = rules.place_max
	if pmin <= 0:
		_emit(-1, -1, -1, -1, _base_v, _base_h)
	if pmin <= 1 and pmax >= 1:
		_singles(pos, cards)
	if pmax >= 2:
		_doubles(pos, cards)
	return count


## 第 i 个候选的放牌列表 [{hand_index, cell, uid}]（按执行顺序；uid 用于放第 1 张后重新定位第 2 张）。
func placements_of(i: int, s: RunState) -> Array:
	var out: Array = []
	if hand_a[i] >= 0:
		out.append({"hand_index": hand_a[i], "cell": cell_a[i], "uid": int(s.hand[hand_a[i]]["uid"])})
	if hand_b[i] >= 0:
		out.append({"hand_index": hand_b[i], "cell": cell_b[i], "uid": int(s.hand[hand_b[i]]["uid"])})
	return out


# ---------------- 内部 ----------------

func _singles(pos: PackedInt32Array, cards: PackedInt32Array) -> void:
	var seen := {}
	for k in pos.size():
		var card: int = cards[k]
		if seen.has(card):
			continue
		seen[card] = true
		for p in N:
			var old: int = _board[p]
			var old_t: int = _put(p, card)
			_v1 = _base_v.duplicate()
			_h1 = _base_h.duplicate()
			Evaluator.evaluate(_board, _db, _rules, _v1, _h1, p if incremental else 0, _env)
			_emit(pos[k], p, -1, -1, _v1, _h1)
			_restore(p, old, old_t)


func _doubles(pos: PackedInt32Array, cards: PackedInt32Array) -> void:
	var seen := {}
	var n: int = pos.size()
	for a in n:
		for b in range(a + 1, n):
			var ca: int = cards[a]
			var cb: int = cards[b]
			var key: int = mini(ca, cb) * 4096 + maxi(ca, cb)
			if seen.has(key):
				continue
			seen[key] = true
			_doubles_oriented(pos[a], ca, pos[b], cb)
			if ca != cb:
				_doubles_oriented(pos[b], cb, pos[a], ca)


## 低格放 (hx, cx)、高格放 (hy, cy) 的全部格对。
func _doubles_oriented(hx: int, cx: int, hy: int, cy: int) -> void:
	for p in N - 1:
		var oldp: int = _board[p]
		var oldp_t: int = _put(p, cx)
		_v1 = _base_v.duplicate()
		_h1 = _base_h.duplicate()
		Evaluator.evaluate(_board, _db, _rules, _v1, _h1, p if incremental else 0, _env)
		_v2 = _v1.duplicate()
		_h2 = _h1.duplicate()
		var q: int = N - 1
		while q > p:
			var oldq: int = _board[q]
			var oldq_t: int = _put(q, cy)
			Evaluator.evaluate(_board, _db, _rules, _v2, _h2, q if incremental else 0, _env)
			_emit(hx, p, hy, q, _v2, _h2)
			_restore(q, oldq, oldq_t)
			q -= 1
		_restore(p, oldp, oldp_t)


func _emit(ha: int, ca: int, hb: int, cb: int, v: PackedFloat64Array, h: PackedByteArray) -> void:
	if count >= ticks.size():
		_grow(ticks.size() * 2)
	hand_a[count] = ha
	cell_a[count] = ca
	hand_b[count] = hb
	cell_b[count] = cb
	var rating := Evaluator.rating_of(_clean, _rows, _sets, _rules)
	ticks[count] = Evaluator.profit(v, h, _rules) * (1.0 + rating) * _mul
	susp_after[count] = maxi(0, _susp0 + Suspicion.gain(_board, v, _db, _rules, _susp0))
	bonus[count] = _accum_k * accum_weight
	count += 1


func _grow(n: int) -> void:
	hand_a.resize(n)
	cell_a.resize(n)
	hand_b.resize(n)
	cell_b.resize(n)
	ticks.resize(n)
	susp_after.resize(n)
	bonus.resize(n)


# ---------------- 候选盘面的增删（盘面、重算次数、评级计数一起改） ----------------

## 在 cell 放 card（覆盖原牌），返回原来的重算次数，供 _restore 复原。
func _put(cell: int, card: int) -> int:
	var old_t: int = _env.ticks[cell]
	_rating_change(cell, _board[cell], -1)
	_board[cell] = card
	_rating_change(cell, card, 1)
	_env.ticks[cell] = 1
	return old_t


func _restore(cell: int, old_card: int, old_t: int) -> void:
	_rating_change(cell, _board[cell], -1)
	_board[cell] = old_card
	_rating_change(cell, old_card, 1)
	_env.ticks[cell] = old_t


func _rating_init() -> void:
	_cnt.resize(_db.count())
	_cnt.fill(0)
	_row_n.resize(Evaluator.ROWS)
	_row_n.fill(0)
	_clean = 0
	_rows = 0
	_sets = 0
	_accum_k = 0.0
	for i in N:
		_rating_change(i, _board[i], 1)


## 格 cell 上的 card 加入（d = 1）或移出（d = -1）评级计数。空格 / 越界牌忽略。
func _rating_change(cell: int, card: int, d: int) -> void:
	if card < 0 or card >= _cnt.size():
		return
	var r: int = Evaluator.row_of(cell)
	if d < 0 and _row_n[r] == Evaluator.COLS:
		_rows -= 1
	_row_n[r] += d
	if d > 0 and _row_n[r] == Evaluator.COLS:
		_rows += 1
	if _db.roles[card] == CardDB.Role.CLEAN:
		_clean += d
	if _db.ops[card] == CardDB.Op.ACCUM:
		_accum_k += float(d) * _db.ks[card]
	var m: int = _rules.rating_set_min
	if d < 0 and _cnt[card] == m:
		_sets -= 1
	_cnt[card] += d
	if d > 0 and _cnt[card] == m:
		_sets += 1
