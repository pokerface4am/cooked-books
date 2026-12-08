class_name Suspicion
extends RefCounted
## 嫌疑计算（纯函数，静态）。设计文档 2.5 + 10.1。
## 调用方在 Evaluator.evaluate 之后调用 gain()，再自己做「嫌疑 = max(0, 嫌疑 + gain)」。
##
## 单张假账牌本次嫌疑 s（顺序固定）：
##   s = 基础 susp
##   susp_value_div > 0 时 s += floor(min(该格产值, 5e5) / susp_value_div)
##   s = ceil(s × fake_susp_mul)
##   该格在 hide_row 行时 s = 0（宏「隐藏行」；batch1 前是减半向下取整）
##   s = min(s, susp_card_cap)
## 单张合规牌减免 c = floor(|susp| × clean_bonus_mul)：
##   CLEAN_GLOBAL：总嫌疑直接 −c。
##   CLEAN_BY_REF：只抵消它引用的格里假账牌「本次尚未被抵消的 s」，最多抵消 c；
##     单格引用（LEFT/UP/UL）按引用槽顺序，范围引用（ROW/COL）按阅读顺序依次抵消，直到 c 用完。
##     多张合规牌引用同一张假账牌时共享这张牌的剩余额度，合计不会超过它的 s。
##     不引用任何格的合规牌（公益捐赠）：noref_clean_flat = true 则全局 −c，false 则不减。
## 其它角色的牌按原始 susp 计入（当前 30 张都是 0）。最后加 susp_flat_per_recalc。
## 「洗钱」类（合规 + SUSP_MUL，2026-10-17 收尾）：传了 cur_susp（本次重算前的嫌疑，≥ 0）时，本次实际减少量
##   = min(c, 嫌疑池剩余)，嫌疑池 = cur_susp，按阅读顺序被各张洗钱牌依次扣减（两张洗钱共享同一个池）；
##   求值器里它的产值 = 这个减少量 × k（launder_cut），所以「嫌疑 0 时洗钱既不产值也不减嫌疑」。
##   cur_susp < 0（旧调用方 / 测试）= 不封顶，与改动前一致。

const VALUE_CAP := 5e5
## 浮点乘法尾巴的容差：6 × 1.1 = 6.6000000000000005 不应被向上取整成 8 之类
const EPS := 1e-9


static func gain(board: PackedInt32Array, values: PackedFloat64Array, db: CardDB, rules: RuleSet,
		cur_susp: int = -1) -> int:
	var n: int = Evaluator.N
	if board.size() != n or values.size() != n:
		push_error("Suspicion.gain：board/values 长度必须为 %d" % n)
		return 0
	var roles: PackedInt32Array = db.roles
	var susps: PackedInt32Array = db.susps
	var n_cards: int = roles.size()
	var by_ref: bool = rules.clean_mode == RuleSet.CLEAN_BY_REF
	# 按引用抵消时记录每格假账牌的剩余可抵消额度（只有这种模式才分配）
	var rem := PackedInt32Array()
	if by_ref:
		rem.resize(n)
	var total: int = 0
	var pool: int = maxi(0, cur_susp)   # 洗钱类共享的嫌疑池（cur_susp < 0 时不用）
	for i in n:
		var card: int = board[i]
		if card < 0 or card >= n_cards:
			continue
		var role: int = roles[card]
		if role == CardDB.Role.FAKE:
			var s: int = _fake_one(susps[card], values[i], i, rules)
			total += s
			if by_ref:
				rem[i] = s
		elif role == CardDB.Role.CLEAN:
			var c: int = int(floorf(absf(float(susps[card])) * rules.clean_bonus_mul + EPS))
			if cur_susp >= 0 and db.ops[card] == CardDB.Op.SUSP_MUL:
				c = mini(_launder_amount(card, db, rules), pool)
				pool -= c
				total -= c
				continue
			if not by_ref:
				total -= c
			elif db.ref_counts[card] == 0:
				if rules.noref_clean_flat:
					total -= c
			else:
				total -= _offset_by_ref(card, i, c, rem, db)
		else:
			total += susps[card]
	return total + rules.susp_flat_per_recalc


## 「洗钱」类牌在格 cell 本次实际减少的嫌疑（求值器算产值用；与 gain 的嫌疑池同一口径）。
## cur_susp = 本次重算前的嫌疑；格 cell 不是洗钱类时返回 0。
static func launder_cut(board: PackedInt32Array, db: CardDB, rules: RuleSet, cell: int, cur_susp: int) -> int:
	var pool: int = maxi(0, cur_susp)
	var n_cards: int = db.ops.size()
	for j in cell + 1:
		var card: int = board[j]
		if card < 0 or card >= n_cards or db.roles[card] != CardDB.Role.CLEAN or db.ops[card] != CardDB.Op.SUSP_MUL:
			continue
		var cut: int = mini(_launder_amount(card, db, rules), pool)
		if j == cell:
			return cut
		pool -= cut
	return 0


## 洗钱类牌的名义减免量：floor(|susp| × clean_bonus_mul)；按引用抵消且不给无引用牌全局减免时为 0（它不引用任何格）。
static func _launder_amount(card: int, db: CardDB, rules: RuleSet) -> int:
	if rules.clean_mode == RuleSet.CLEAN_BY_REF and db.ref_counts[card] == 0 and not rules.noref_clean_flat:
		return 0
	return int(floorf(absf(float(db.susps[card])) * rules.clean_bonus_mul + EPS))


## 单张假账牌本次的嫌疑。
static func _fake_one(base: int, value: float, cell: int, rules: RuleSet) -> int:
	var s := float(base)
	if rules.susp_value_div > 0.0:
		s += floorf(minf(maxf(value, 0.0), VALUE_CAP) / rules.susp_value_div)
	s = ceilf(s * rules.fake_susp_mul - EPS)
	var si := int(s)
	if rules.hide_row >= 0 and Evaluator.row_of(cell) == rules.hide_row:
		si = 0
	return mini(si, rules.susp_card_cap)


## 合规牌 card（在格 cell）按引用抵消，最多 c；改写 rem，返回实际抵消量。
static func _offset_by_ref(card: int, cell: int, c: int, rem: PackedInt32Array, db: CardDB) -> int:
	var left: int = c
	var row: int = Evaluator.row_of(cell)
	var col: int = Evaluator.col_of(cell)
	var base: int = card * CardDB.MAX_REFS
	for q in db.ref_counts[card]:
		if left <= 0:
			break
		var ref: int = db.ref_slots[base + q]
		var start: int = -1
		var count: int = 0
		var step: int = 1
		match ref:
			CardDB.Ref.LEFT:
				if col > 0:
					start = cell - 1
					count = 1
			CardDB.Ref.UP:
				if row > 0:
					start = cell - Evaluator.COLS
					count = 1
			CardDB.Ref.UL:
				if row > 0 and col > 0:
					start = cell - Evaluator.COLS - 1
					count = 1
			CardDB.Ref.ROW:
				start = cell - col
				count = col
			CardDB.Ref.COL:
				start = col
				count = row
				step = Evaluator.COLS
		var j: int = start
		for _k in count:
			if left <= 0:
				break
			var take: int = mini(left, rem[j])   # 非假账格 rem 为 0
			if take > 0:
				rem[j] -= take
				left -= take
			j += step
	return c - left
