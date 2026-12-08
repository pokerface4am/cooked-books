extends SceneTree
## 无头仿真入口（由 tools/sim.py 分片调用，也可手动跑）：
##   godot --headless --path <repo> -s res://src/bot/sim_main.gd -- \
##     --bot=greedy|honest|random --seed-start=N --seed-count=M --params=<res:// 或绝对路径> \
##     --difficulty=standard --out-dir=<绝对目录> --tag=<字符串> [--unlocked=all|start]
## --bot=external：外部决策（tools/llm_bot.py 驱动，stdin/stdout 每行一个 JSON，见 BotExternal 与 docs/dev/llm_bot.md），
##   额外参数 [--items=on|off]（透传到 state.items_enabled）[--hint=on|off]（state 是否带 greedy_hint，默认 on）；
##   [--actions-file=PATH]（不读 stdin，按行回放文件里的动作，测试 / 复盘用）；
##   CSV 的 bot 列写 llm，runs CSV 末尾多两列 items_used（本局用了几件道具）、items_enabled（0/1）；
##   对端 EOF（或动作文件读完）时停止后续种子，退出码 3。
## --unlocked：解锁池。all（默认）= 全部牌 / 宏可用；start = 只用初始可用的（没有 unlock 字段的）牌 / 宏。
## 在 out-dir 下写 runs_<tag>.csv 与 placements_<tag>.csv（UTF-8 无 BOM、LF、表头与 tools/sim.py 完全一致）。
## 退出码：0 = 完成（bot 出错的局以 end_reason=error 记录，不影响退出码）；1 = 数据 / 文件错误；2 = 参数非法。
##
## profile：params 文件里有字符串字段 "profile" 就用它（读出后从参数里去掉，不交给 Params 校验）；
## 否则拼 <board_keep>_<profit_scope>_<place_min>_<clean_mode>（缺省参数补默认值，如 season_all_0_global）。

## 末尾 7 列（2026-10-17 流派识别）：archetype = 六类机制里累计利润最大的那类（Archetype.label，全 ≤ 0 时 base），
## a_<键> = 该类占本局七类之和的比例（Archetype.shares；基础 = 1 − 六列之和）。
const RUNS_HEADER := "seed,bot,profile,difficulty,won,end_season,end_reason,total_profit,max_cell,fakes,macros,seconds," \
	+ "archetype,a_mul,a_cond,a_rating,a_susp,a_carry,a_neg"
## --bot=external 时 runs CSV 追加的两列（tools/llm_bot.py 合并时用同一表头）
const EXTERNAL_COLS := ",items_used,items_enabled"
const PLACEMENTS_HEADER := "seed,bot,profile,season,turn,card_id,role,cell,covered,tick,susp_after"
const REQUIRED := ["bot", "seed-start", "seed-count", "params", "difficulty", "out-dir", "tag"]
const BOTS := ["greedy", "honest", "random", "external"]
const UNLOCKED := ["all", "start"]
const PROGRESS_EVERY := 50


func _initialize() -> void:
	quit(_main(OS.get_cmdline_user_args()))


func _main(argv: PackedStringArray) -> int:
	var a := _parse_args(argv)
	for k in REQUIRED:
		if not a.has(k) or String(a[k]) == "":
			return _usage("缺少参数 --%s" % k)
	var bot_id: String = a["bot"]
	if not BOTS.has(bot_id):
		return _usage("未知 bot：%s" % bot_id)
	if not String(a["seed-start"]).is_valid_int() or not String(a["seed-count"]).is_valid_int():
		return _usage("--seed-start / --seed-count 必须是整数")
	var seed_start := String(a["seed-start"]).to_int()
	var seed_count := String(a["seed-count"]).to_int()
	if seed_start < 0 or seed_count <= 0:
		return _usage("--seed-start 须 ≥ 0，--seed-count 须 > 0")
	var tag: String = a["tag"]
	if not _safe_tag(tag):
		return _usage("--tag 只能含字母、数字、_ - .：%s" % tag)
	var difficulty: String = a["difficulty"]
	var unlocked: String = a.get("unlocked", "all")
	if not UNLOCKED.has(unlocked):
		return _usage("--unlocked 只能是 all 或 start：%s" % unlocked)
	var out_dir := String(a["out-dir"]).replace("\\", "/")

	var data := GameData.new()
	if not data.load_dir():
		push_error("sim_main：GameData 加载失败：" + data.last_error)
		return 1
	if not data.difficulty.has(difficulty):
		return _usage("未知难度：%s" % difficulty)
	var pinfo := _load_params(String(a["params"]))
	if pinfo.has("error"):
		return _usage(pinfo["error"])
	var params: Dictionary = pinfo["params"]
	var profile: String = pinfo["profile"]

	if not DirAccess.dir_exists_absolute(out_dir):
		var mk := DirAccess.make_dir_recursive_absolute(out_dir)
		if mk != OK:
			push_error("sim_main：无法创建输出目录 %s（%s）" % [out_dir, error_string(mk)])
			return 1
	var runs_f := FileAccess.open(out_dir.path_join("runs_%s.csv" % tag), FileAccess.WRITE)
	var pl_f := FileAccess.open(out_dir.path_join("placements_%s.csv" % tag), FileAccess.WRITE)
	if runs_f == null or pl_f == null:
		push_error("sim_main：无法写入 %s（%s）" % [out_dir, error_string(FileAccess.get_open_error())])
		return 1
	var pools := _pools(data, unlocked)
	var bot := _make_bot(bot_id)
	var ext: BotExternal = null
	if bot_id == "external":
		var io: ExternalIO = null
		if a.has("actions-file"):
			var af := FileAccess.open(String(a["actions-file"]), FileAccess.READ)
			if af == null:
				return _usage("无法打开 --actions-file %s" % a["actions-file"])
			io = ExternalIO.scripted(af.get_as_text().split("\n", false), true)
		ext = BotExternal.new(io, a.get("items", "off") == "on", a.get("hint", "on") != "off")
		bot_id = ext.bot_name()
	runs_f.store_string(RUNS_HEADER + (EXTERNAL_COLS if ext != null else "") + "\n")
	pl_f.store_string(PLACEMENTS_HEADER + "\n")
	var prof_csv := _csv(profile)
	var n_err := 0
	var n_win := 0
	var t_all := Time.get_ticks_usec()
	print("sim_main：bot=%s seeds=%d+%d params=%s profile=%s difficulty=%s unlocked=%s tag=%s"
		% [bot_id, seed_start, seed_count, a["params"], profile, difficulty, unlocked, tag])
	for k in seed_count:
		var seed := seed_start + k
		var log: Array = []
		var t0 := Time.get_ticks_usec()
		var s: RunState = ext.play_one(data, seed, difficulty, params, log, pools[0], pools[1]) if ext != null \
			else BotBase.play_run(bot, data, seed, difficulty, params, log, pools[0], pools[1])
		var secs := float(Time.get_ticks_usec() - t0) / 1e6
		if ext != null and ext.aborted:   # 对端关了：这局没打完，不记 CSV
			printerr("sim_main：外部决策方已关闭，停止（已完成 %d 局）" % k)
			runs_f.close()
			pl_f.close()
			return 3
		if s.end_reason == "error":
			n_err += 1
		if s.won:
			n_win += 1
		runs_f.store_string(",".join(PackedStringArray([str(seed), bot_id, prof_csv, difficulty,
			"1" if s.won else "0", str(s.season_idx), s.end_reason, _num(float(s.stats["total_profit"])),
			_num(float(s.stats["max_cell"])), str(int(s.stats["fakes_placed"])), _csv(";".join(s.macros)),
			"%.4f" % secs]) + _arch_cols(s)) + _ext_cols(ext) + "\n")
		for row in log:
			pl_f.store_string(",".join(PackedStringArray([str(seed), bot_id, prof_csv, str(row["season"]),
				str(row["turn"]), row["card_id"], row["role"], str(row["cell"]), str(row["covered"]),
				_num(float(row["tick"])), str(row["susp_after"])])) + "\n")
		if ext != null:   # 外部 bot 一局可能很久：每局落盘，进程被杀也不丢已完成的局
			runs_f.flush()
			pl_f.flush()
		if (k + 1) % PROGRESS_EVERY == 0 or k + 1 == seed_count:
			print("  %d/%d 局，已用 %.1fs，胜 %d，error %d"
				% [k + 1, seed_count, (Time.get_ticks_usec() - t_all) / 1e6, n_win, n_err])
	runs_f.close()
	pl_f.close()
	var total := float(Time.get_ticks_usec() - t_all) / 1e6
	if ext != null:
		ext.io.write_json({"type": "done", "runs": seed_count})
	print("sim_main 完成：%d 局，总耗时 %.2fs，平均 %.1f ms/局，胜 %d，error 局数 %d"
		% [seed_count, total, total * 1000.0 / seed_count, n_win, n_err])
	return 0


## 外部 bot 的追加列（见 EXTERNAL_COLS）；非外部 bot 为空串。
static func _ext_cols(ext: BotExternal) -> String:
	if ext == null:
		return ""
	return ",%d,%d" % [ext.items_used, 1 if ext.items_enabled else 0]


## 流派列：[archetype, a_mul, a_cond, a_rating, a_susp, a_carry, a_neg]（见 RUNS_HEADER 的注释）。
static func _arch_cols(s: RunState) -> PackedStringArray:
	var acc: Array = s.stats.get("arch", [])
	var sh := Archetype.shares(acc)
	var out := PackedStringArray([Archetype.label(acc)])
	for k in range(1, Archetype.COUNT):
		out.append("%.4f" % sh[k])
	return out


## --unlocked → [牌池, 宏池]：all = 空池（全部可用）；start = 只含没有 unlock 字段的牌 / 宏。
static func _pools(data: GameData, unlocked: String) -> Array:
	if unlocked == "start":
		return [data.pool_cards(PackedStringArray()), data.pool_macros(PackedStringArray())]
	return [PackedStringArray(), PackedStringArray()]


static func _make_bot(id: String) -> BotBase:
	match id:
		"greedy":
			return BotGreedy.new()
		"honest":
			return BotHonest.new()
	return BotRandom.new()


## --key=value → {key: value}；不认识的形式忽略。
static func _parse_args(argv: PackedStringArray) -> Dictionary:
	var out := {}
	for x in argv:
		if not x.begins_with("--"):
			continue
		var eq := x.find("=")
		if eq < 0:
			out[x.substr(2)] = ""
		else:
			out[x.substr(2, eq - 2)] = x.substr(eq + 1)
	return out


## 读 params 文件：返回 {params, profile} 或 {error}。
static func _load_params(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": "无法打开 params 文件 %s（%s）" % [path, error_string(FileAccess.get_open_error())]}
	var text := f.get_as_text()
	f.close()
	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {"error": "params 文件 %s 不是 JSON 对象" % path}
	var raw: Dictionary = json.data
	var profile := ""
	if raw.has("profile"):
		if typeof(raw["profile"]) != TYPE_STRING:
			return {"error": "params.profile 必须是字符串"}
		profile = raw["profile"]
		raw.erase("profile")
	var errs := PackedStringArray()
	var p := Params.parse_text(JSON.stringify(raw), errs)
	if not errs.is_empty():
		return {"error": "params 不合法：" + "；".join(errs)}
	if profile == "":
		profile = "%s_%s_%d_%s" % [p["board_keep"], p["profit_scope"], int(p["place_min"]), p["clean_mode"]]
	return {"params": p, "profile": profile}


static func _safe_tag(tag: String) -> bool:
	if tag == "":
		return false
	for ch in tag:
		if not (ch.is_valid_identifier() or ch.is_valid_int() or ch == "-" or ch == "."):
			return false
	return true


## 数值格式：整数值且 < 1e15 时不带小数；其余最多 4 位小数；极大值用科学计数（Python float() 可解析）。
static func _num(x: float) -> String:
	if is_nan(x) or is_inf(x):
		return str(x)
	if absf(x) >= 1e15:
		return String.num_scientific(x)
	if x == floorf(x):
		return str(int(x))
	return String.num(x, 4)


## CSV 字段转义（含逗号、引号、换行时加引号）。
static func _csv(v: String) -> String:
	if v.contains(",") or v.contains("\"") or v.contains("\n") or v.contains("\r"):
		return "\"" + v.replace("\"", "\"\"") + "\""
	return v


static func _usage(msg: String) -> int:
	push_error("sim_main：" + msg)
	printerr("用法：-- --bot=greedy|honest|random|external --seed-start=N --seed-count=M --params=PATH "
		+ "--difficulty=standard --out-dir=DIR --tag=TAG [--unlocked=all|start]")
	return 2
