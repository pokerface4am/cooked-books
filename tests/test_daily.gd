extends RefCounted
## 每日挑战（M6）：Daily.seed_for（FNV-1a，参考值由 Python 独立算出）/ is_date / status；
## DailyRecords（全局 user://daily.cfg，档案位改造后从 Profile 迁出）的记录与 Profile 成就（只记一次、坏值、往返）；
## SaveStore world.daily 规范化；碎片表解析；开局池大小。
## Daily (M6): seed hashing, date validation, status matrix, DailyRecords / Profile achievement records,
## save world.daily normalization, fragment parsing, starting pool sizes.

const P := "user://_test_daily_profile.cfg"
const D := "user://_test_daily_records.cfg"

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_daily：GameData 加载失败：" + data.last_error)


static func _rm(p: String) -> void:
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func _ended(won: bool, season: int) -> RunState:
	var s := Run.new_run(data, 1, "standard", {})
	s.phase = RunState.Phase.END
	s.won = won
	s.end_reason = "win" if won else "quota"
	s.season_idx = season
	s.stats["total_profit"] = 4321.0
	return s


func test_seed_for(t) -> void:
	t.eq(Daily.seed_for("2026-10-16"), 350520069, "参考值（Python FNV-1a 32 位 mod 1e9）")
	t.eq(Daily.seed_for("2026-10-17"), 333742450, "换日参考值")
	t.eq(Daily.seed_for(""), 2166136261 % Daily.SEED_MOD, "空串 = FNV offset 取模")
	t.eq(Daily.seed_for("2026-10-16"), Daily.seed_for("2026-10-16"), "同日同种子（纯函数）")
	var seen := {}
	var collide := 0
	for m in range(1, 13):
		for d in range(1, 29):
			var date := "2026-%02d-%02d" % [m, d]
			var sd := Daily.seed_for(date)
			t.ok(sd >= 0 and sd < Daily.SEED_MOD, "范围 0..999999999：%s → %d" % [date, sd])
			if seen.has(sd):
				collide += 1
			seen[sd] = true
	t.eq(collide, 0, "一年 336 个日期没有撞种子")
	t.ok(Daily.seed_for("2026-10-16") != Daily.seed_for("2026-10-17"), "换日种子不同")
	t.ok(Run.start(data, Daily.seed_for("2026-10-16"), Daily.DIFFICULTY, data.params).ok, "每日种子能开局（标准档）")
	t.done()


func test_is_date(t) -> void:
	for ok in ["2026-10-16", "1999-01-31", "2026-12-01"]:
		t.ok(Daily.is_date(ok), "合法：" + ok)
	for bad in ["", "2026-1-16", "2026-13-01", "2026-00-10", "2026-10-32", "2026-10-00", "20261016xx",
			"+026-10-16", "2026/10/16", "abcd-ef-gh", " 026-10-16"]:
		t.ok(not Daily.is_date(bad), "不合法：「%s」" % bad)
	t.ok(not Daily.is_date(20261016), "非字符串")
	t.ok(Daily.is_date(Daily.today()), "today() 是合法日期：" + Daily.today())
	t.done()


func test_status(t) -> void:
	t.eq(Daily.status({}, false), Daily.NONE, "没记录 = 未玩")
	t.eq(Daily.status({}, true), Daily.NONE, "没记录（即使存档标着这天）= 未玩")
	var live := {"started": true, "season": 2, "won": false, "profit": 0.0, "done": false}
	t.eq(Daily.status(live, true), Daily.LIVE, "开了、可继续 = 进行中")
	t.eq(Daily.status(live, false), Daily.ABANDONED, "开了、存档已被覆盖 = 已中断")
	var done := live.duplicate()
	done["done"] = true
	t.eq(Daily.status(done, false), Daily.DONE, "打完 = 已完成")
	t.eq(Daily.status(done, true), Daily.DONE, "打完（存档残留也算完成）")
	t.done()


func test_daily_records(t) -> void:
	_rm(D)
	var a := DailyRecords.new(D)
	a.record_start("2026-10-16", 0)
	t.eq(a.get_record("2026-10-16")["done"], false, "开局：未完成")
	a.record_progress("2026-10-16", 2)
	a.record_progress("2026-10-16", 1)
	t.eq(int(a.get_record("2026-10-16")["season"]), 2, "走到的季只增不减")
	a.record_progress("2026-10-15", 3)
	t.ok(a.get_record("2026-10-15").is_empty(), "没开过的日子不凭空建记录")
	a.record_end("2026-10-16", _ended(false, 3))
	a.record_end("2026-10-16", _ended(true, 7))
	var r: Dictionary = a.get_record("2026-10-16")
	t.ok(bool(r["done"]) and not bool(r["won"]) and int(r["season"]) == 3, "局终记一次，之后不改：%s" % r)
	t.eq(float(r["profit"]), 4321.0, "利润")
	a.record_end("2026-10-17", _ended(true, 7))
	t.ok(bool(a.get_record("2026-10-17")["won"]), "没有开局记录也能记结果（记录文件中途坏过）")
	var b := DailyRecords.new(D)
	b.load_file()
	t.eq(b.records, a.records, "往返")
	_rm(D)
	t.done()


func test_daily_bad_values(t) -> void:
	var cf := ConfigFile.new()
	cf.set_value("daily", "records", {"2026-10-16": 3, "garbage": {"done": true},
		"2026-10-15": {"season": -4, "won": "yes", "profit": "x", "done": 1}})
	cf.save(D)
	var d := DailyRecords.new(D)
	t.ok(d.load_file(), "坏值文件仍能读")
	t.ok(not d.records.has("garbage"), "键不是日期 → 丢")
	t.ok(bool(d.get_record("2026-10-16")["done"]), "值不是字典 → 按已打完（不能借坏值重开）")
	var r: Dictionary = d.get_record("2026-10-15")
	t.ok(int(r["season"]) == 0 and not bool(r["won"]) and float(r["profit"]) == 0.0 and not bool(r["done"]),
		"字段坏值回默认：%s" % r)
	_rm(D)
	cf = ConfigFile.new()
	cf.set_value("achievements", "ids", ["first_win", 7])
	cf.set_value("achievements", "achieved_at", {"first_win": "2026-10-16", "runs_3": "昨天"})
	cf.save(P)
	var a := Profile.new(P)
	t.ok(a.load_file(), "Profile 坏值文件仍能读")
	t.eq(a.achievements, PackedStringArray(), "成就列表混了非字符串 → 空")
	t.eq(a.achieved_at, {"first_win": "2026-10-16"}, "达成日期只留合法日期")
	_rm(P)
	t.done()


func test_profile_achievements(t) -> void:
	_rm(P)
	var a := Profile.new(P)
	var ids := PackedStringArray(["first_win"])
	var rw := Achievements.rewards(data, ids)
	a.record_achievements(ids, rw, "2026-10-16")
	a.record_achievements(ids, rw, "2026-10-17")
	t.eq(a.achievements, ids, "同一成就只记一次")
	t.eq(String(a.achieved_at["first_win"]), "2026-10-16", "日期是第一次达成那天")
	t.eq(a.unlocked_cards, PackedStringArray(["cross", "related", "launder"]), "解锁牌（去重）")
	t.eq(a.unlocked_macros, PackedStringArray(["offshore"]), "解锁宏")
	a.record_achievements(PackedStringArray(), {}, "2026-10-18")
	var b := Profile.new(P)
	b.load_file()
	t.eq(b.achievements, ids, "往返：成就")
	t.eq(b.achieved_at, {"first_win": "2026-10-16"}, "往返：日期")
	t.eq(b.unlocked_cards, a.unlocked_cards, "往返：解锁牌")
	_rm(P)
	t.done()


## 开局池：新档 = 初始可用 18 牌 7 宏；坏档（解锁列表回空）同样回落到初始池，绝不会变成全开。
func test_start_pools(t) -> void:
	var fresh := Profile.new("")
	t.eq(data.pool_cards(fresh.unlocked_cards).size(), 18, "新档牌池 18")
	t.eq(data.pool_macros(fresh.unlocked_macros).size(), 7, "新档宏池 7")
	var r := Run.start(data, 1, "standard", data.params, data.pool_cards(fresh.unlocked_cards),
		data.pool_macros(fresh.unlocked_macros))
	t.ok(r.ok and r.state.card_pool.size() == 18 and r.state.macro_pool.size() == 7, "Run 状态里池 18 / 7")
	var junk := Profile.new("")
	junk.unlocked_cards = PackedStringArray(["no_such_card"])
	t.eq(data.pool_cards(junk.unlocked_cards).size(), 18, "未知 id 被忽略，仍是初始池")
	t.done()


func test_world_daily(t) -> void:
	t.eq(SaveStore.empty_world()["daily"], "", "空 world：普通局")
	t.eq(SaveStore.normalize_world({"daily": "2026-10-16"})["daily"], "2026-10-16", "合法日期保留")
	t.eq(SaveStore.normalize_world({"daily": "tomorrow"})["daily"], "", "坏日期 → 普通局")
	t.eq(SaveStore.normalize_world({"daily": 5})["daily"], "", "类型不对 → 普通局")
	t.done()


func test_fragments(t) -> void:
	var ids := data.achievement_ids
	var r := StoryFragments.load_file(ids)
	t.eq((r["errors"] as PackedStringArray).size(), 0, "仓库里的 fragments.json 无错：%s" % str(r["errors"]))
	t.ok((r["items"] as Array).size() >= 2, "至少 2 条占位碎片")
	var bad := StoryFragments.parse('[{"id":"a","unlock":"first_win","title":{"zh":"甲"},"body":{"zh":"乙","en":"B"}},' +
		'{"id":"a","unlock":"first_win","title":{"zh":"x"},"body":{"zh":"y"}},' +
		'{"id":"c","unlock":"nope","title":{"zh":"x"},"body":{"zh":"y"}}, 5]', ids)
	t.eq((bad["items"] as Array).size(), 1, "只留合法条目")
	t.eq((bad["errors"] as PackedStringArray).size(), 3, "id 重复 / 未知成就 / 非对象各一条错误")
	t.eq(String(bad["items"][0]["title"]["en"]), "甲", "缺英文回退中文")
	t.eq((StoryFragments.parse("{}", ids)["errors"] as PackedStringArray).size(), 1, "根不是数组")
	t.ok(StoryFragments.is_open(bad["items"][0], PackedStringArray(["first_win"])), "达成即解锁")
	t.ok(not StoryFragments.is_open(bad["items"][0], PackedStringArray()), "未达成锁着")
	t.done()
