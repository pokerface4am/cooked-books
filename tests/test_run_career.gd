extends RefCounted
## Run 的生涯相关部分（设计文档 11.0；从 test_run.gd 拆出来，那个文件已超 400 行）：
##   pending_difficulty —— 暂停菜单改难度：本季规则不变、不消耗 RNG；下一季开始时换上并清空；审计季前一季改 →
##     审计季阈值按新难度；局终不能改；与当前相同 = 撤销；存档往返（SaveCodec，旧档缺键补 ""）。
##   quota_bonus —— 生涯加码：董事会目标 ×(1 + bonus)（四舍五入前乘）；0 时 params 里不出现、结果与旧版逐位一致；
##     越界值让 Run.start 失败。
## Career parts of Run: pending difficulty (next season, no RNG use, audit season) and the quota bonus.

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_run_career：GameData 加载失败：" + data.last_error)


func _thr(id: String) -> int:
	return int(data.difficulty[id]["thr"])


## 摆一个「第 season 季打完、在商店」的局面（只在测试里直接改字段）。
func _in_shop(season: int, diff: String = "standard") -> RunState:
	var s := Run.new_run(data, 11, diff, {})
	s.season_idx = season
	s.phase = RunState.Phase.SHOP
	s.discard.append_array(s.hand)
	s.hand = []
	s.shop = {"cards": [], "card_taken": -1, "macros": [], "macro_taken": "", "deleted_uid": -1, "deleted_card": -1}
	return s


func test_pending_basic(t) -> void:
	var s := Run.new_run(data, 3, "standard", {})
	t.eq(s.pending_difficulty, "", "开局没有待生效的难度")
	var bad := Run.set_pending_difficulty(s, "nightmare")
	t.ok(not bad.ok and bad.state == s, "未知难度：失败、状态不变")
	var r := Run.set_pending_difficulty(s, "strict")
	t.ok(r.ok, "改成严格")
	var p := r.state
	t.eq(s.pending_difficulty, "", "入参不变（clone 后改）")
	t.eq(p.pending_difficulty, "strict", "记成 pending")
	t.eq(p.difficulty, "standard", "本季难度不变")
	t.eq(Run.threshold(p), _thr("standard"), "本季阈值不变")
	t.eq(Run.quota(p), Run.quota(s), "本季目标不变")
	t.eq(p.rng_state, s.rng_state, "不消耗 RNG")
	t.eq(Run.next_difficulty(p), "strict", "下一季用严格")
	var back := Run.set_pending_difficulty(p, "standard").state
	t.eq(back.pending_difficulty, "", "改回当前难度 = 撤销")
	var ended := s.clone()
	ended.phase = RunState.Phase.END
	t.ok(not Run.set_pending_difficulty(ended, "loose").ok, "局终后不能改（没有下一季）")
	t.done()


## 商店里改 → 离店进下一季时生效；RNG 消耗与不改时完全一样（抽到的牌、牌库顺序都一样）。
func test_pending_applies_next_season(t) -> void:
	var s := _in_shop(0)
	var plain := Run.shop_next(s).state
	var p := Run.shop_next(Run.set_pending_difficulty(s, "loose").state).state
	t.eq(p.difficulty, "loose", "下一季开始时换成宽松")
	t.eq(p.pending_difficulty, "", "换上后清空")
	t.eq(Run.threshold(p), _thr("loose"), "第 2 季阈值 = 宽松")
	t.eq(Run.quota(p), roundi(float(data.quotas[1]) * float(data.difficulty["loose"]["quota_mul"])), "第 2 季目标 ×宽松倍率")
	t.eq(p.rng_state, plain.rng_state, "rng_state 与不改难度时相同")
	t.eq(p.hand, plain.hand, "抽到的手牌相同")
	t.eq(p.deck, plain.deck, "牌库顺序相同")
	t.done()


## 出牌阶段改：这季打完前一直按原难度，下一季才变。Changed mid-season: applies from the next season only.
func test_pending_set_during_play(t) -> void:
	var s := Run.set_pending_difficulty(Run.new_run(data, 5, "standard", {}), "strict").state
	var r := Run.recalc(s)
	t.ok(r.ok, "改难度后照常重算")
	t.eq(r.state.difficulty, "standard", "本季内仍是标准")
	t.eq(r.state.pending_difficulty, "strict", "pending 一直带着")
	t.eq(Run.threshold(r.state), _thr("standard"), "本季阈值仍是标准")
	t.done()


## 审计季前一季（季 3，下标 2）改成严格：审计季阈值 = 严格阈值 × 严格的审计倍率。
func test_pending_before_audit(t) -> void:
	var audit := 3
	t.ok(data.is_audit_season(audit), "（前提）下标 3 是审计季")
	var s := Run.set_pending_difficulty(_in_shop(audit - 1), "strict").state
	var n := Run.shop_next(s).state
	var d: Dictionary = data.difficulty["strict"]
	t.eq(n.difficulty, "strict", "审计季开始时换成严格")
	t.eq(Run.threshold(n), roundi(float(d["thr"]) * float(d["audit_mul"])), "审计季阈值按严格算")
	t.done()


func test_pending_save_roundtrip(t) -> void:
	var s := Run.set_pending_difficulty(Run.new_run(data, 9, "standard", {}), "loose").state
	var back := SaveCodec.decode(SaveCodec.encode(s), data)
	t.ok(back != null and back.pending_difficulty == "loose" and back.hash() == s.hash(), "存档往返带 pending")
	var old := SaveCodec.encode(Run.new_run(data, 9, "standard", {}))
	old.erase("pending_difficulty")
	var legacy := SaveCodec.decode(old, data)
	t.ok(legacy != null and legacy.pending_difficulty == "", "旧存档没有这个键：补 \"\"")
	var junk := SaveCodec.encode(s)
	junk["pending_difficulty"] = "nightmare"
	t.ok(SaveCodec.decode(junk, data) == null, "未知的 pending 难度：拒绝读档")
	t.done()


func test_quota_bonus(t) -> void:
	var base := Run.start(data, 7, "standard", {}).state
	var zero := Run.start(data, 7, "standard", {"quota_bonus": 0.0}).state
	t.ok(not base.params.has("quota_bonus"), "没有加码：params 里不出现（与旧版逐位一致）")
	t.eq(zero.hash(), base.hash(), "显式 0 与不传相同")
	var b := Run.start(data, 7, "standard", {"quota_bonus": 0.05}).state
	t.eq(Run.quota(base), 300, "（前提）标准第 1 季目标 300")
	t.eq(Run.quota(b), 315, "加码 5%：300 × 1.05 = 315")
	t.eq(b.rng_state, base.rng_state, "加码不影响 RNG")
	t.eq(b.hand, base.hand, "加码不影响开局手牌")
	var strict := Run.start(data, 7, "strict", {"quota_bonus": 0.2}).state
	t.eq(Run.quota(strict), roundi(300.0 * 1.2 * 1.2), "严格 × 加码 20%")
	t.ok(not Run.start(data, 7, "standard", {"quota_bonus": 2.0}).ok, "加码越界（> 1）：开局失败")
	t.ok(not Run.start(data, 7, "standard", {"quota_bonus": -0.1}).ok, "负加码：开局失败")
	var back := SaveCodec.decode(SaveCodec.encode(b), data)
	t.ok(back != null and Run.quota(back) == 315, "加码随存档走")
	t.done()
