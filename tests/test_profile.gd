extends RefCounted
## Profile（一个档案位的元进度）：读写往返、record_run_start / record_run_end 统计与生涯字段（周期 / debt 封顶 /
## 加码 / 难度 / 上局结果）、坏值回默认、损坏文件回默认。路径按档案位目录：user://_test_slots/1/profile.cfg。
## Profile of one career slot: round trip, stats and career fields, bad values, corrupt file. Uses a slot-style path.

const ROOT := "user://_test_slots"
const P := "user://_test_slots/1/profile.cfg"

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_profile：GameData 加载失败：" + data.last_error)


static func _rm(p: String) -> void:
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


static func _rm_root() -> void:
	SlotStore.remove_tree(ROOT)


## 造一个结束状态（只改 Profile 读的几个字段）。reason 空 = 按胜负取 win / quota。
func _ended(won: bool, profit: float, diff: String = "standard", reason: String = "") -> RunState:
	var s := Run.new_run(data, 1, diff, {})
	s.phase = RunState.Phase.END
	s.won = won
	s.end_reason = reason if reason != "" else ("win" if won else "quota")
	s.stats["total_profit"] = profit
	return s


func test_roundtrip(t) -> void:
	_rm_root()
	var a := Profile.new(P)
	t.ok(a.load_file(), "文件不存在：load 返回 true")
	t.eq(a.runs_started, 0, "默认 0 局")
	a.record_run_start("standard")
	a.record_run_start("strict")
	a.record_run_end(_ended(true, 1234.5, "strict"))
	a.record_run_end(_ended(false, 99.0))
	a.record_run_end(Run.new_run(data, 2, "standard", {}))   # 没结束的不记
	a.unlocked_cards = PackedStringArray(["c1", "c2"])
	a.endings_seen = PackedStringArray(["e1"])
	a.set_difficulty("loose")
	t.ok(a.save_file(), "存盘（档案位目录不存在时自动建）")
	var b := Profile.new(P)
	t.ok(b.load_file(), "读回")
	t.eq(b.runs_started, 2, "开局数")
	t.eq(b.runs_won, 1, "胜")
	t.eq(b.runs_lost, 1, "负（未结束的局不算）")
	t.eq(b.best_profit, 1234.5, "最高利润")
	t.eq(b.wins_by_difficulty, {"strict": 1}, "按难度胜场")
	t.eq(b.unlocked_cards, PackedStringArray(["c1", "c2"]), "解锁牌")
	t.eq(b.unlocked_macros, PackedStringArray(), "解锁宏（空）")
	t.eq(b.endings_seen, PackedStringArray(["e1"]), "结局")
	t.eq(b.difficulty, "loose", "档案位难度")
	t.eq(b.cycles, 2, "周期 = 打完的局数（未结束的不算）")
	t.eq(b.debt, 0, "没有嫌疑出局：debt 0")
	t.eq(b.last_result, "lose", "上局结果")
	t.eq(b.last_played, Daily.today(), "最后游玩日期")
	_rm_root()
	t.done()


## 生涯：嫌疑出局 debt +1、封顶 DEBT_MAX；目标未达只记周期；加码 = 0.05 × debt。
func test_career_debt(t) -> void:
	var a := Profile.new("")
	t.eq(a.quota_bonus(), 0.0, "新档没有加码")
	a.record_run_end(_ended(false, 1.0, "standard", "quota"))
	t.eq([a.cycles, a.debt], [1, 0], "目标未达：周期 +1、debt 不变")
	a.record_run_end(_ended(false, 1.0, "standard", "suspicion"))
	t.eq([a.cycles, a.debt], [2, 1], "嫌疑出局：周期 +1、debt +1")
	t.near(a.quota_bonus(), 0.05, 1e-12, "加码 0.05 × 1")
	for k in 6:
		a.record_run_end(_ended(false, 1.0, "standard", "suspicion"))
	t.eq(a.debt, Profile.DEBT_MAX, "debt 封顶 %d" % Profile.DEBT_MAX)
	t.near(a.quota_bonus(), 0.2, 1e-12, "加码封顶 +20%")
	a.record_run_end(_ended(true, 1.0))
	t.eq([a.cycles, a.debt, a.last_result], [9, 4, "win"], "通关：周期 +1、debt 不减")
	t.done()


func test_best_profit_first_run_negative(t) -> void:
	var a := Profile.new("")
	a.record_run_end(_ended(false, -50.0))
	t.eq(a.best_profit, -50.0, "第一局即使负利润也记为最高")
	a.record_run_end(_ended(false, -80.0))
	t.eq(a.best_profit, -50.0, "更低的不覆盖")
	t.ok(not a.save_file(), "path 为空不写")
	t.done()


func test_bad_values(t) -> void:
	var cf := ConfigFile.new()
	cf.set_value("stats", "runs_started", -3)
	cf.set_value("stats", "runs_won", "十")
	cf.set_value("stats", "runs_lost", 2.0)
	cf.set_value("stats", "best_profit", "abc")
	cf.set_value("stats", "wins_by_difficulty", {"standard": 2, 5: 1, "strict": "x", "loose": -1})
	cf.set_value("unlocks", "cards", ["ok", 3])
	cf.set_value("unlocks", "macros", "not a list")
	cf.set_value("endings", "seen", ["a", "a", "b"])
	cf.set_value("career", "difficulty", 3)
	cf.set_value("career", "cycles", -2)
	cf.set_value("career", "debt", 99)
	cf.set_value("career", "last_result", "maybe")
	cf.set_value("career", "last_played", "昨天")
	DirAccess.make_dir_recursive_absolute(P.get_base_dir())
	cf.save(P)
	var a := Profile.new(P)
	t.ok(a.load_file(), "坏值文件仍能读")
	t.eq(a.runs_started, 0, "负数 → 0")
	t.eq(a.runs_won, 0, "字符串 → 0")
	t.eq(a.runs_lost, 2, "整数值 float → 2")
	t.eq(a.best_profit, 0.0, "非数字 → 0")
	t.eq(a.wins_by_difficulty, {"standard": 2}, "只留合法条目")
	t.eq(a.unlocked_cards, PackedStringArray(), "混了非字符串 → 空")
	t.eq(a.unlocked_macros, PackedStringArray(), "不是列表 → 空")
	t.eq(a.endings_seen, PackedStringArray(["a", "b"]), "去重保序")
	t.eq(a.difficulty, Profile.DEFAULT_DIFFICULTY, "难度不是字符串 → 标准")
	t.eq(a.cycles, 0, "负周期 → 0")
	t.eq(a.debt, Profile.DEBT_MAX, "debt 超上限 → 夹到上限")
	t.eq(a.last_result, "", "不认识的上局结果 → 空")
	t.eq(a.last_played, "", "不是日期 → 空")
	var f := FileAccess.open(P, FileAccess.WRITE)
	f.store_string("[stats\nruns_started = = =")
	f.close()
	var b := Profile.new(P)
	print("       [预期] 下面 1 条 ConfigFile 解析 ERROR 与 1 条 WARNING 是本测试故意写坏文件触发的")
	t.ok(not b.load_file(), "损坏文件：load 返回 false")
	t.eq(b.runs_started, 0, "损坏文件：保持默认")
	t.ok(FileAccess.file_exists(P + ".bad"), "损坏文件复制到 .bad（下次存盘会覆盖原文件）")
	_rm_root()
	t.done()


## 成就达成后牌表新增的奖励要补发：只记成就不记奖励 → sync_rewards 后解锁了挂在该成就上的全部牌 / 宏；再调一次无变化。
func test_sync_rewards_retroactive(t) -> void:
	_rm_root()
	var p := Profile.new(P)
	p.load_file()
	p.record_achievements(PackedStringArray(["first_win"]), {"cards": PackedStringArray(["cross"]), "macros": PackedStringArray()}, "2026-10-17")
	t.ok(not p.unlocked_cards.has("launder"), "补发前没有洗钱")
	t.ok(p.sync_rewards(data), "第一次补发有变化")
	var r := Achievements.rewards(data, PackedStringArray(["first_win"]))
	for id in r["cards"]:
		t.ok(p.unlocked_cards.has(id), "补发后含 " + id)
	for id in r["macros"]:
		t.ok(p.unlocked_macros.has(id), "补发后含宏 " + id)
	t.ok(not p.sync_rewards(data), "第二次补发无变化")
	var q := Profile.new(P)
	q.load_file()
	t.ok(q.unlocked_cards.has("launder"), "补发已存盘")
	_rm_root()
	t.done()
