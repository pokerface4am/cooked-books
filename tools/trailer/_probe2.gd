extends SceneTree
const Search := preload("res://tools/trailer/seed_search.gd")
func _initialize() -> void:
	var data := GameData.new(); data.load_dir()
	var r := Run.start(data, 1534, "standard", data.params.duplicate(), data.pool_cards(PackedStringArray()), data.pool_macros(PackedStringArray()))
	var s: RunState = r.state
	var bot := BotGreedy.new(); bot.begin_run(s)
	var turns := 0
	while turns < 18:
		if s.phase == RunState.Phase.SHOP: s = Search._shop(s, bot)
		else:
			s = Search._play(s, bot.decide_turn(s)); turns += 1
	var t := s
	print("T: season %d turn %d recalcs used %d / %d, macros %s" % [t.season_idx, t.turn, t.recalcs_used, Run.recalcs_per_season(t), t.macros])
	var plan: Array = bot.decide_turn(t)
	var s2 := Search._play(t, plan)
	print("after showcase: tick %s susp %d, recalcs left %d" % [s2.last_tick, s2.suspicion, Run.recalcs_per_season(s2) - s2.recalcs_used])
	# alternatives at T2
	var none := Run.recalc(s2).state
	print("T2 recalc with no new card: tick %s susp %d" % [none.last_tick, none.suspicion])
	var greedy2: Array = bot.decide_turn(s2)
	var g := Search._play(s2, greedy2)
	print("T2 greedy plan %s: tick %s susp %d" % [greedy2.map(func(p): return p.get("cell")), g.last_tick, g.suspicion])
	var h := -1
	for k in s2.hand.size():
		if data.cards.id_of(int(s2.hand[k]["card"])) == "inflate": h = k
	var f := Run.recalc(Run.place(s2, h, 2).state).state
	print("T2 inflate@2: tick %s susp %d, phase %d season %d" % [f.last_tick, f.suspicion, f.phase, f.season_idx])
	print("T2 hand: ", s2.hand.map(func(x): return data.cards.id_of(int(x["card"]))))
	# continue greedy from f to the end, print season-by-season
	var c := f
	for i in 60:
		if c.phase == RunState.Phase.END: break
		if c.phase == RunState.Phase.SHOP:
			print("  season %d ended: profit %s susp %d thr %d" % [c.season_idx, c.season_profit, c.suspicion, Run.threshold(c)])
			c = Search._shop(c, bot)
			print("  -> season %d start: susp %d thr %d audit=%s" % [c.season_idx, c.suspicion, Run.threshold(c), Run.is_audit(c)])
		else:
			c = Search._play(c, bot.decide_turn(c))
	print("END reason %s at season %d turn %d susp %d thr %d" % [c.end_reason, c.season_idx, c.turn, c.suspicion, Run.threshold(c)])
	quit(0)
