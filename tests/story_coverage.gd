extends SceneTree
## 剧情台词覆盖统计（诊断用，不在 test.cmd 里）：tools\godot.cmd --headless --path <repo> -s res://tests/story_coverage.gd
## Story line coverage: greedy-bot runs ticked like the game does (one tick per Run command), counting every event.
## 50 个种子 = 10 段生涯 × 每段 5 个周期（难度轮换 宽松 / 标准 / 严格），档案位级记账（fired_slot、debt、last_end、
## clean_streak）照 StoryRunner 的规则在内存里维护；每 tick 出来的事件全部当作「显示了」（老板不排队、来件不延迟）。
## 两遍：A = bot 不进 3D（没有证据 / 线索）；B = 理想探索（周期 ≥ 2 有证据 1，≥ 3 有 1、2，≥ 4 三份齐）。
## 输出：每条审计员台词 / 老板节点 / 闲话 / 结局的触发次数，0 次的单列。

const CAREERS := 10
const CYCLES := 5
const DIFFS := ["loose", "standard", "strict"]

var data := GameData.new()
var sd := StoryDirector.new()


func _initialize() -> void:
	data.load_dir()
	sd.load()
	for pass_name in ["A（不进 3D）", "B（理想探索证据）"]:
		var counts := {}
		for k in CAREERS:
			_career(k, pass_name.begins_with("B"), counts)
		_report(pass_name, counts)
	quit(0)


func _career(k: int, evidence: bool, counts: Dictionary) -> void:
	var slot := {"fired_slot": PackedStringArray(), "debt": 0, "last_end": "", "streak": 0}
	for c in CYCLES:
		var seed := k * CYCLES + c + 1
		var ev: Array = [] if not evidence else [[], [1], [1, 2], [1, 2, 3], [1, 2, 3]][c]
		var end := _run(seed, DIFFS[k % DIFFS.size()], c + 1, ev, slot, counts)
		if end.end_reason == "suspicion":
			slot["debt"] = mini(int(slot["debt"]) + 1, Profile.DEBT_MAX)
		slot["last_end"] = end.end_reason


## 一局：贪心 bot 每条命令后 tick 一次。返回终局状态。
func _run(seed: int, diff: String, cycle: int, ev: Array, slot: Dictionary, counts: Dictionary) -> RunState:
	var bot := BotGreedy.new()
	var params: Dictionary = data.params.duplicate()
	if int(slot["debt"]) > 0:
		params["quota_bonus"] = Profile.QUOTA_STEP * float(slot["debt"])
	var s: RunState = Run.start(data, seed, diff, params).state
	bot.begin_run(s)
	var fired := PackedStringArray()
	var base := 0
	_tick(null, s, cycle, ev, slot, fired, counts)
	for step in 400:
		if s.phase == RunState.Phase.END:
			break
		var cmds: Array = _commands(bot, s)
		for cmd in cmds:
			var r: Run.RunResult = cmd.call(s)
			if not r.ok:
				continue
			var e := StoryDsl.events_of(s, r.state, {})
			if e.has("season_end") or e.has("win"):
				slot["streak"] = int(slot["streak"]) + 1 if int(r.state.stats["fakes_placed"]) <= base else 0
			if e.has("season_start"):
				base = int(r.state.stats["fakes_placed"])
			_tick(s, r.state, cycle, ev, slot, fired, counts)
			s = r.state
	return s


## 这一步要发的命令（Callable(s) -> RunResult）：出牌阶段 = bot 的放牌 + 重算；商店 = 领牌 / 宏 / 删牌 + 下一季。
func _commands(bot: BotGreedy, s: RunState) -> Array:
	var out: Array = []
	if s.phase == RunState.Phase.PLAY:
		for p in bot.decide_turn(s):
			out.append(func(x: RunState) -> Run.RunResult: return Run.place(x, BotBase._hand_index(x, p), int(p["cell"])))
		out.append(func(x: RunState) -> Run.RunResult: return Run.recalc(x))
	else:
		var d: Dictionary = bot.decide_shop(s)
		if int(d.get("card_index", -1)) >= 0:
			out.append(func(x: RunState) -> Run.RunResult: return Run.shop_take_card(x, int(d["card_index"])))
		if String(d.get("macro_id", "")) != "":
			out.append(func(x: RunState) -> Run.RunResult: return Run.shop_take_macro(x, String(d["macro_id"])))
		if int(d.get("delete_uid", -1)) >= 0:
			out.append(func(x: RunState) -> Run.RunResult: return Run.shop_delete(x, int(d["delete_uid"])))
		out.append(func(x: RunState) -> Run.RunResult: return Run.shop_next(x))
	return out


func _tick(prev: RunState, next: RunState, cycle: int, ev: Array, slot: Dictionary, fired: PackedStringArray,
		counts: Dictionary) -> void:
	var ctx := {"cycle": cycle, "debt": slot["debt"], "evidence": ev, "fired_slot": slot["fired_slot"],
		"clean_streak": slot["streak"], "last_end": slot["last_end"], "difficulty": next.difficulty}
	var roll := Rng.new(next.seed + next.season_idx).next_float()
	for e in sd.tick(prev, next, ctx, fired, roll):
		var id := String(e["id"])
		counts[id] = int(counts.get(id, 0)) + 1
		fired.append(id)
		if e.get("once", "run") == "slot":
			var fs: PackedStringArray = slot["fired_slot"]
			fs.append(id)
			slot["fired_slot"] = fs


func _report(pass_name: String, counts: Dictionary) -> void:
	var zero := PackedStringArray()
	var lines := PackedStringArray()
	var all: Array = []
	for e in sd.data.auditor:
		all.append(["aud", e["id"]])
	for n in sd.data.boss_nodes:
		all.append(["boss", n["id"]])
	for c in sd.data.chatter:
		all.append(["chat", c["id"]])
	for e in sd.data.endings:
		all.append(["end", e["id"]])
	for a in all:
		var n := int(counts.get(a[1], 0))
		lines.append("%s %s=%d" % [a[0], a[1], n])
		if n == 0:
			zero.append(a[1])
	print("== 覆盖 %s：%d 局 ==" % [pass_name, CAREERS * CYCLES])
	print("  ".join(lines))
	print("0 次（%d 条）：%s" % [zero.size(), ", ".join(zero)])
