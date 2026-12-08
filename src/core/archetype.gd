class_name Archetype
extends RefCounted
## 流派识别（2026-10-17 规则扩展 ABCF 收尾）：把一次重算的「本次利润」按机制拆成 7 份，纯函数（静态）。
##
## 口径（每格的产值整份归一类，七份之和 = 本次利润；本次利润 = Σ计入利润的格值 × (1 + 评级) × 期末冲刺倍率）：
##   评级 RATING   = Σ格值 × 评级 × 倍率（「× (1 + 评级)」里多出来的那部分）
##   其余 Σ格值 × 倍率 按格归类，判定顺序（先命中先归）：
##   1. 嫌疑花费 SUSP：op = SUSP_MUL（洗钱），或 op = IF_SUSP 且本次触发（胆大；第 3 轮起连续，嫌疑 / 阈值 > 0 即算）
##   2. 跨季累积 CARRY：op = ACCUM（滚存）
##   3. 负值 NEG：op = IF_NEG（亏损抵税）
##   4. 条件 COND：op = IF_AUDIT（年终盘点，两个分支都算；[声明] 它的角色是 agg，但公式是条件判断）
##   5. 跨季累积 CARRY：整年保留（长期挂账 / params board_keep=year）下、从上一季留到本季的牌（board_turn = -1、非幻影）
##   6. 乘数链 MUL：角色 mul（含未触发的胆大、亏损抵税以外的乘数）
##   7. 条件 COND：角色 cond
##   8. 其余归基础 BASE：来源 / 加法 / 聚合 / 链接 / 假账 / 合规（坏账的负值也在这里扣）
## 不计入利润的格（profit_scope / profit_exclude_row）不归因。归因只用于统计（sim 的 runs.csv、以后 UI 可显示），
## 不影响任何规则结果。
## Profit attribution by mechanism: one recalc's tick split into 7 parts that sum to the tick.

const BASE := 0
const MUL := 1
const COND := 2
const RATING := 3
const SUSP := 4
const CARRY := 5
const NEG := 6
const COUNT := 7
## CSV / 统计用的键名（下标同上）
const KEYS: Array[String] = ["base", "mul", "cond", "rating", "susp", "carry", "neg"]
const N := 20


## 拆分一次重算的本次利润。values / has 是本次求值结果；env 是本次求值用的环境（可为 null）；
## kept 是「跨季留下的牌」掩码（kept_mask），长度 20 或空；rating 本次评级；tick_mul 期末冲刺倍率（非最后一次为 1）。
static func split(board: PackedInt32Array, values: PackedFloat64Array, has: PackedByteArray, db: CardDB,
		rules: RuleSet, env: EvalEnv, kept: PackedByteArray, rating: float, tick_mul: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(COUNT)
	if board.size() != N or values.size() != N or has.size() != N:
		push_error("Archetype.split：board/values/has 长度必须为 %d" % N)
		return out
	var sum := 0.0
	var n_cards: int = db.count()
	for i in N:
		var card: int = board[i]
		if has[i] == 0 or card < 0 or card >= n_cards or not in_profit(i, rules):
			continue
		sum += values[i]
		out[kind_of(card, i, db, env, kept)] += values[i] * tick_mul
	out[RATING] = sum * rating * tick_mul
	return out


## 格 i 是否计入本次利润（与 Evaluator.profit 同口径）。
static func in_profit(i: int, rules: RuleSet) -> bool:
	var r: int = Evaluator.row_of(i)
	if r == rules.profit_exclude_row:
		return false
	if rules.profit_scope == RuleSet.PROFIT_LAST_ROW_COL:
		return r == Evaluator.ROWS - 1 or Evaluator.col_of(i) == Evaluator.COLS - 1
	return true


## 一格的归类（判定顺序见文件头）。
static func kind_of(card: int, cell: int, db: CardDB, env: EvalEnv, kept: PackedByteArray) -> int:
	match db.ops[card]:
		CardDB.Op.SUSP_MUL:
			return SUSP
		CardDB.Op.IF_SUSP:
			# 连续版胆大（第 3 轮）：嫌疑比例 > 0 即算触发（与求值器同一比例：嫌疑 / 阈值，阈值无穷大时为 0）
			if env != null and env.thr > 0.0 and env.susp / env.thr > 0.0:
				return SUSP
		CardDB.Op.ACCUM:
			return CARRY
		CardDB.Op.IF_NEG:
			return NEG
		CardDB.Op.IF_AUDIT:
			return COND
	if cell < kept.size() and kept[cell] != 0:
		return CARRY
	match db.roles[card]:
		CardDB.Role.MUL:
			return MUL
		CardDB.Role.COND:
			return COND
	return BASE


## 「跨季留下的牌」掩码：整年保留模式下 board_turn = -1 的非幻影牌（上一季留下来的）。其余模式全 0
## （冻结窗格留下的 A1 不算跨季流派：那是宏给的格，不是「挂账」）。
static func kept_mask(s: RunState, rules: RuleSet) -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(N)
	if not rules.board_keep_year:
		return m
	for i in N:
		if s.board[i] >= 0 and s.board_phantom[i] == 0 and s.board_turn[i] < 0:
			m[i] = 1
	return m


## 累计：acc（Array，7 个 float；缺 / 长度不对按 0）+ part，返回新 Array（不改入参）。
static func accumulate(acc, part: PackedFloat64Array) -> Array:
	var out: Array = []
	for k in COUNT:
		var a := 0.0
		if acc is Array and (acc as Array).size() == COUNT:
			a = float(acc[k])
		out.append(a + (part[k] if k < part.size() else 0.0))
	return out


## 各类占比 = 该类 / 七类之和；和 ≤ 0 时全 0。
static func shares(acc: Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(COUNT)
	var total := 0.0
	for k in mini(COUNT, acc.size()):
		total += float(acc[k])
	if total <= 0.0:
		return out
	for k in mini(COUNT, acc.size()):
		out[k] = float(acc[k]) / total
	return out


## 流派标签：六类（基础除外）里累计利润最大的那类的键名；全部 ≤ 0 时为 "base"。平手取下标小的。
static func label(acc: Array) -> String:
	var best := -1
	var best_v := 0.0
	for k in range(1, mini(COUNT, acc.size())):
		var v := float(acc[k])
		if v > best_v:
			best = k
			best_v = v
	return KEYS[best] if best >= 0 else KEYS[BASE]
