class_name Evaluator
extends RefCounted
## 表格求值器（纯函数，静态）。语义与 prototype/cooked-books-demo.html 的 evaluate 一致。
##
## 盘面：长度 20 的 PackedInt32Array，row-major（索引 = row*5 + col），值为 CardDB 牌索引，-1 = 空格。
## 引用只指向左边/上边，按阅读顺序单遍扫描即可，天然无环。
## 被引用格为空或越界（A 列无 LEFT/UL，第 1 行无 UP/UL）时值按 0、has 为假。
##
## 热路径约定：全部有类型；match 整数枚举；不查 Dictionary；不调用回调；不分配（out_* 由调用方预分配）。
##
## 2026-10-17 规则扩展：
## - 可选参数 env（EvalEnv）给 SUSP_MUL / IF_SUSP / IF_AUDIT / ACCUM 读表外状态；不传 = 嫌疑 0、非审计季、次数 0。
##   IF_SUSP（胆大）同日第 3 轮改为连续：左格 × (k2 + k × min(1, 嫌疑 / 阈值))，不再读 t。
## - 格值允许为负（F：坏账）：只钳到 [-CELL_MAX, CELL_MAX]，NaN 记 0。旧牌表不产生负值，结果与黄金用例逐位一致。
## - rating()：评级（A），由调用方乘到本次利润上：tick = profit × (1 + rating)。

const ROWS := 4
const COLS := 5
const N := 20
const CELL_MAX := 1e300

## 邻格查表：_nbr[ref * N + i] = 被引用格索引或 -1（ROW/COL 为 -1）。
static var _nbr := PackedInt32Array()
static var _row_of := PackedInt32Array()
static var _col_of := PackedInt32Array()


static func _static_init() -> void:
	_build_tables()


static func _build_tables() -> void:
	_row_of.resize(N)
	_col_of.resize(N)
	_nbr.resize(5 * N)
	_nbr.fill(-1)
	for i in N:
		var r: int = 0
		var c: int = i
		while c >= COLS:
			c -= COLS
			r += 1
		_row_of[i] = r
		_col_of[i] = c
		if c > 0:
			_nbr[CardDB.Ref.LEFT * N + i] = i - 1
		if r > 0:
			_nbr[CardDB.Ref.UP * N + i] = i - COLS
		if r > 0 and c > 0:
			_nbr[CardDB.Ref.UL * N + i] = i - COLS - 1


## 格 i（0~19）所在行（0 起）。
static func row_of(i: int) -> int:
	return _row_of[i]


## 格 i（0~19）所在列（0 起，0 = A 列）。
static func col_of(i: int) -> int:
	return _col_of[i]


## 求值整张表。out_values / out_has 必须已分配为长度 20，本函数覆盖全部 20 格，不分配。
## from_cell > 0：只求值 from_cell~19 格（增量求值，bot 枚举用）。前提是 out_values / out_has 的
## 0~from_cell-1 格已经是「本 board」的正确结果——引用只指向阅读顺序更早的格，所以 board 只在
## ≥ from_cell 的格与上次求值不同时，前缀可原样复用，结果与全量求值逐位一致。
static func evaluate(board: PackedInt32Array, db: CardDB, rules: RuleSet,
		out_values: PackedFloat64Array, out_has: PackedByteArray, from_cell: int = 0, env: EvalEnv = null) -> void:
	if board.size() != N or out_values.size() != N or out_has.size() != N:
		push_error("Evaluator.evaluate：board/out_values/out_has 长度必须为 %d" % N)
		return
	if from_cell < 0 or from_cell > N:
		push_error("Evaluator.evaluate：from_cell=%d 越界" % from_cell)
		return
	var ops: PackedInt32Array = db.ops
	var then_ops: PackedInt32Array = db.then_ops
	var ref_counts: PackedInt32Array = db.ref_counts
	var slots: PackedInt32Array = db.ref_slots
	var ks: PackedFloat64Array = db.ks
	var k2s: PackedFloat64Array = db.k2s
	var ts: PackedFloat64Array = db.ts
	var divs: PackedFloat64Array = db.divs
	var is_fake: PackedByteArray = db.is_fake
	var n_cards: int = ops.size()
	var roles: PackedInt32Array = db.roles
	var fake_mul: float = rules.fake_value_mul
	var ge_t: float = rules.post_mul_ge_threshold
	var ge_f: float = rules.post_mul_ge_factor
	var merge_mul: float = rules.merge_same_role_mul
	var round_to: float = rules.round_up_to
	# 默认值下 post 钩子全关，热路径每格只多一次布尔判断
	var post_any: bool = ge_t >= 0.0 or merge_mul != 1.0 or round_to > 0.0
	var nbr: PackedInt32Array = _nbr
	var col_of: PackedInt32Array = _col_of
	# 环境读成局部变量（循环里只读）
	var e_susp := 0.0
	var e_thr := EvalEnv.NO_THRESHOLD
	var e_audit := false
	var e_ticks := PackedInt32Array()
	if env != null:
		e_susp = env.susp
		e_thr = env.thr
		e_audit = env.audit
		e_ticks = env.ticks
	var has_ticks: bool = e_ticks.size() == N
	for i in range(from_cell, N):
		var card: int = board[i]
		if card < 0 or card >= n_cards:
			if card >= n_cards:
				push_error("Evaluator.evaluate：格 %d 的牌索引 %d 越界" % [i, card])
			out_values[i] = 0.0
			out_has[i] = 0
			continue
		var o: int = ops[card]
		var k: float = ks[card]
		var rc: int = ref_counts[card]
		var base: int = card * CardDB.MAX_REFS
		var s0: int = slots[base]
		# 单格引用的值（LEFT/UP/UL）；空或越界为 0
		var a0 := 0.0
		var a1 := 0.0
		var a2 := 0.0
		var h0 := false
		# 范围引用（ROW/COL）的聚合：和、最大值（空为 0）、非空个数、格数
		var rsum := 0.0
		var rmax := 0.0
		var rhas: int = 0
		var rn: int = 0
		var ranged: bool = rc > 0 and (s0 == CardDB.Ref.ROW or s0 == CardDB.Ref.COL)
		if ranged:
			var j: int
			var step: int
			if s0 == CardDB.Ref.ROW:
				rn = _col_of[i]
				j = i - rn
				step = 1
			else:
				rn = _row_of[i]
				j = _col_of[i]
				step = COLS
			for _q in rn:
				var x: float = out_values[j]
				rsum += x
				if x > rmax:
					rmax = x
				if out_has[j] != 0:
					rhas += 1
				j += step
		elif rc > 0:
			var j0: int = nbr[s0 * N + i]
			if j0 >= 0:
				a0 = out_values[j0]
				h0 = out_has[j0] != 0
			if rc > 1:
				var j1: int = nbr[slots[base + 1] * N + i]
				if j1 >= 0:
					a1 = out_values[j1]
			if rc > 2:
				var j2: int = nbr[slots[base + 2] * N + i]
				if j2 >= 0:
					a2 = out_values[j2]
		var v := 0.0
		match o:
			CardDB.Op.CONST:
				v = k
			CardDB.Op.MUL:
				v = a0 * k
			CardDB.Op.ADD:
				v = a0 + k
			CardDB.Op.SUM:
				v = rsum * k
			CardDB.Op.MAX:
				v = rmax * k
			CardDB.Op.COUNT:
				v = float(rhas) * k
			CardDB.Op.MAXN:
				v = maxf(a0, a1) * k
			CardDB.Op.IF_GE:
				v = a0 * k if a0 >= ts[card] else a0 * k2s[card]
			CardDB.Op.IF_FULL:
				if rn > 0 and rhas == rn:
					v = k if then_ops[card] == CardDB.Op.CONST else rsum * k
			CardDB.Op.CHAMP:
				if h0 and a0 >= a1:
					v = a0 * k
			CardDB.Op.LINK_ADD:
				v = a0 + a1 + a2
			CardDB.Op.LINK_MUL:
				var p: float = a0
				if rc > 1:
					p *= a1
				if rc > 2:
					p *= a2
				v = p / divs[card]
			CardDB.Op.SUSP_MUL:
				# 合规的「洗钱」：产值 = 本次实际减少的嫌疑 × k（嫌疑 0 时为 0，见 Suspicion.launder_cut）
				if roles[card] == CardDB.Role.CLEAN:
					v = float(Suspicion.launder_cut(board, db, rules, i, int(e_susp))) * k
				else:
					v = e_susp * k
			CardDB.Op.IF_SUSP:
				# 连续版（2026-10-17 第 3 轮，改前是「嫌疑 ≥ 阈值 × t 时 ×k，否则 ×k2」的台阶）：
				# 产值 = 左格 × (k2 + k × 比例)，比例 = 嫌疑 / 阈值，钳到 [0, 1]；无环境时阈值无穷大，比例 0
				var sr := 0.0
				if e_thr > 0.0:
					sr = clampf(e_susp / e_thr, 0.0, 1.0)
				v = a0 * (k2s[card] + k * sr)
			CardDB.Op.IF_AUDIT:
				var bv: float = rsum if ranged else a0
				v = bv * k if e_audit else bv * k2s[card]
			CardDB.Op.ACCUM:
				if has_ticks:
					v = float(e_ticks[i]) * k
			CardDB.Op.IF_NEG:
				if a0 < 0.0:
					v = -a0 * k
		# post 钩子，顺序固定：假账产值倍率 → 条件格式 → 合并单元格 → 四舍五入 → 钳位
		if is_fake[card] != 0:
			v *= fake_mul
		if post_any:
			if ge_t >= 0.0 and v >= ge_t:
				v *= ge_f
			if merge_mul != 1.0 and col_of[i] > 0:
				var lc: int = board[i - 1]
				if lc >= 0 and lc < n_cards and roles[lc] == roles[card]:
					v *= merge_mul
			if round_to > 0.0:
				# 向上取到 round_to 的倍数；q 与整数相差 1e-9 相对误差以内视为整数，
				# 避免 1050×1.2 = 1260.0000000000002 这类浮点尾巴被进位成 1270
				var q: float = v / round_to
				var qn: float = roundf(q)
				v = (qn if absf(q - qn) <= 1e-9 * maxf(1.0, q) else ceilf(q)) * round_to
		# 钳到 [-CELL_MAX, CELL_MAX]（2026-10-17 前是 [0, CELL_MAX]），NaN 记 0（比较全为假，落到最后一支）
		if v > CELL_MAX:
			v = CELL_MAX
		elif v < -CELL_MAX:
			v = -CELL_MAX
		elif v != v:
			v = 0.0
		out_values[i] = v
		out_has[i] = 1


## 本次利润（不含「期末冲刺」倍率 tick_mul_last，那个由调用方在每季最后一次重算时乘）。
## PROFIT_ALL：全表求和；PROFIT_LAST_ROW_COL：第 4 行 + E 列（E4 只算一次）。
## profit_exclude_row ≥ 0 时该行不计（审计规则「抽查首行」）。求和顺序固定为阅读顺序。
static func profit(out_values: PackedFloat64Array, out_has: PackedByteArray, rules: RuleSet) -> float:
	if out_values.size() != N or out_has.size() != N:
		push_error("Evaluator.profit：out_values/out_has 长度必须为 %d" % N)
		return 0.0
	var scope: int = rules.profit_scope
	var ex_row: int = rules.profit_exclude_row
	var p := 0.0
	if scope == RuleSet.PROFIT_ALL and ex_row < 0:
		for i in N:
			if out_has[i] != 0:
				p += out_values[i]
		return p
	if scope != RuleSet.PROFIT_ALL and scope != RuleSet.PROFIT_LAST_ROW_COL:
		push_error("Evaluator.profit：未知 profit_scope=%d，按全表求和" % scope)
		scope = RuleSet.PROFIT_ALL
	var edges_only: bool = scope == RuleSet.PROFIT_LAST_ROW_COL
	for i in N:
		if out_has[i] == 0:
			continue
		var r: int = _row_of[i]
		if r == ex_row:
			continue
		if edges_only and r != ROWS - 1 and _col_of[i] != COLS - 1:
			continue
		p += out_values[i]
	return p


## 评级（A）：表上合规牌每张 + rating_clean，填满的整行每行 + rating_row，同名牌 ≥ rating_set_min 张的每种
## + rating_set，封顶 rating_cap。只看牌与占位（幻影也算），不看格值。本次利润 = Σ产值 × (1 + 评级)。
## 非热路径（每次重算一次）；bot 枚举用 rating_of 按计数 O(1) 维护，两边公式相同所以逐位一致。
## Rating: +clean per compliance card, +row per full row, +set per card id with >= set_min copies; capped.
static func rating(board: PackedInt32Array, db: CardDB, rules: RuleSet) -> float:
	if board.size() != N:
		push_error("Evaluator.rating：board 长度必须为 %d" % N)
		return 0.0
	var n_cards: int = db.count()
	var cnt := PackedInt32Array()
	cnt.resize(n_cards)
	var clean: int = 0
	var rows: int = 0
	var sets: int = 0
	for r in ROWS:
		var full := true
		for c in COLS:
			var card: int = board[r * COLS + c]
			if card < 0 or card >= n_cards:
				full = false
				continue
			if db.roles[card] == CardDB.Role.CLEAN:
				clean += 1
			cnt[card] += 1
			if cnt[card] == rules.rating_set_min:
				sets += 1
		if full:
			rows += 1
	return rating_of(clean, rows, sets, rules)


## 评级公式（计数 → 评级）。求和顺序固定：合规 → 整行 → 同名。
static func rating_of(clean: int, rows: int, sets: int, rules: RuleSet) -> float:
	return minf(rules.rating_cap, float(clean) * rules.rating_clean + float(rows) * rules.rating_row
		+ float(sets) * rules.rating_set)
