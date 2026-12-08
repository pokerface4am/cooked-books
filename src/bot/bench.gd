extends SceneTree
## 求值器基准：固定 12 张牌盘面，evaluate 100000 次（缓冲区预分配），换算贪心 bot 1000 局耗时。
## 另测 Suspicion.gain（bot 每个候选评估都会调用）：默认规则（全局抵消）与「按引用抵消 + 产值分段」两种。
## 用法：tools\bench.cmd [--iters=N]

const DEFAULT_ITERS := 100000
const EVALS_PER_TURN := 1200   # 贪心 bot 每回合枚举 0~2 张牌的落点约 1200 种
const TURNS_PER_GAME := 32     # 8 季 × 4 次重算
const GAMES := 1000

const BOARD_IDS := ["retail", "markup", "overtime", "rowsum", "tier",
	"compound", "merge", "champ", "cross", "",
	"inflate", "related", "fullcol", "", "",
	"", "", "", "", ""]


func _initialize() -> void:
	var iters := _parse_iters(OS.get_cmdline_user_args())
	var db := CardDB.new()
	if not db.load_file():
		push_error(db.last_error)
		quit(1)
		return
	var rules := RuleSet.new()
	var board := PackedInt32Array()
	for id in BOARD_IDS:
		board.append(-1 if id == "" else db.index_of(id))
	var vals := PackedFloat64Array()
	vals.resize(Evaluator.N)
	var has := PackedByteArray()
	has.resize(Evaluator.N)
	for _w in 1000:
		Evaluator.evaluate(board, db, rules, vals, has)
	var t0 := Time.get_ticks_usec()
	for _i in iters:
		Evaluator.evaluate(board, db, rules, vals, has)
	var t1 := Time.get_ticks_usec()
	var acc := 0.0
	for _i in iters:
		Evaluator.evaluate(board, db, rules, vals, has)
		acc += Evaluator.profit(vals, has, rules)
	var t2 := Time.get_ticks_usec()
	# gain 用另一张盘面：在 D3 放审计费（左格非假账，按引用时未命中）、A4 放碎纸机（上格 = A3 虚增收入，命中）
	var sboard := board.duplicate()
	sboard[13] = db.index_of("auditfee")
	sboard[15] = db.index_of("shredder")
	var svals := PackedFloat64Array()
	svals.resize(Evaluator.N)
	var shas := PackedByteArray()
	shas.resize(Evaluator.N)
	Evaluator.evaluate(sboard, db, rules, svals, shas)
	var t2s := Time.get_ticks_usec()
	var susp_acc := 0
	for _i in iters:
		susp_acc += Suspicion.gain(sboard, svals, db, rules)
	var t3 := Time.get_ticks_usec()
	var rules_ref := RuleSet.new()
	rules_ref.clean_mode = RuleSet.CLEAN_BY_REF
	rules_ref.susp_value_div = 500.0
	for _i in iters:
		susp_acc += Suspicion.gain(sboard, svals, db, rules_ref)
	var t4 := Time.get_ticks_usec()
	var us_eval := float(t1 - t0) / float(iters)
	var us_both := float(t2 - t1) / float(iters)
	var us_susp := float(t3 - t2s) / float(iters)
	var us_susp_ref := float(t4 - t3) / float(iters)
	var evals_total := float(EVALS_PER_TURN * TURNS_PER_GAME * GAMES)
	print("盘面利润 = %s（应为 5170）；校验和 = %s" % [Evaluator.profit(vals, has, rules), acc])
	print("evaluate            ：%.3f µs/次（%d 次，共 %.1f ms）" % [us_eval, iters, (t1 - t0) / 1000.0])
	print("evaluate + profit   ：%.3f µs/次" % us_both)
	print("Suspicion.gain 全局 ：%.3f µs/次；按引用+产值分段：%.3f µs/次（本盘面嫌疑 = %d / %d；校验和 %d）"
		% [us_susp, us_susp_ref, Suspicion.gain(sboard, svals, db, rules), Suspicion.gain(sboard, svals, db, rules_ref), susp_acc])
	print("贪心 bot %d 局 = %d 回合/局 × %d 次求值/回合 = %.0f 次求值" % [GAMES, TURNS_PER_GAME, EVALS_PER_TURN, evals_total])
	print("单进程估算：仅 evaluate %.1f 分钟；evaluate+profit %.1f 分钟；+gain(按引用) %.1f 分钟（不含 bot 自身枚举与状态开销）"
		% [us_eval * evals_total / 6e7, us_both * evals_total / 6e7, (us_both + us_susp_ref) * evals_total / 6e7])
	quit(0)


func _parse_iters(args: PackedStringArray) -> int:
	for a in args:
		if a.begins_with("--iters="):
			return maxi(1, a.substr(8).to_int())
	return DEFAULT_ITERS
