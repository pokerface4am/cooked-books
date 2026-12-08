extends RefCounted
## SaveStore：写 → 读回 hash 一致、原子写（无临时文件残留、覆盖旧档）、坏文件 / 外层结构不对时 ok=false 且有原因、
## world 的类型检查与补缺省键、clear、pending_difficulty 往返。路径按档案位目录（user://_test_slots_save/<n>/save.json，
## 目录不存在时 write 自动建），测试前后清理。Paths follow the slot layout; write creates the folder.

const ROOT := "user://_test_slots_save"
const P := "user://_test_slots_save/1/save.json"
const P2 := "user://_test_slots_save/2/save.json"

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_save_store：GameData 加载失败：" + data.last_error)


## 第 1 局放一张牌再重算一次（values / season_profit 是非整数 float，turn 推进过）。
func _played(seed: int) -> RunState:
	var s := Run.new_run(data, seed, "standard", {})
	var r := Run.place(s, 0, 0)
	if r.ok:
		s = r.state
	r = Run.recalc(s)
	return r.state if r.ok else s


## 本回合已放、还没重算（turn_placements 非空）的状态。
func _mid_turn(seed: int) -> RunState:
	var s := _played(seed)
	var r := Run.place(s, 0, 5)
	return r.state if r.ok else s


static func _clean(p: String) -> void:
	var st := SaveStore.new(p)
	st.clear()


static func _write_raw(p: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(p.get_base_dir())
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func test_roundtrip(t) -> void:
	SlotStore.remove_tree(ROOT)
	var st := SaveStore.new(P)
	t.ok(not st.exists(), "清理后没有存档")
	var r0 := st.read(data)
	t.ok(not bool(r0["ok"]) and String(r0["error"]) != "", "没有存档时 read 失败且有原因")
	for s in [_played(4), _mid_turn(5)]:
		t.ok(st.write(s, SaveStore.empty_world()), "write 成功")
		t.ok(st.exists(), "write 后 exists")
		var r := st.read(data)
		t.ok(bool(r["ok"]), "read ok：" + String(r["error"]))
		if bool(r["ok"]):
			t.eq((r["state"] as RunState).hash(), s.hash(), "读回 hash 一致")
			t.eq(r["world"], SaveStore.empty_world(), "world 读回空壳")
	t.ok(_mid_turn(5).turn_placements.size() > 0, "（前提）回合中途状态带本回合放置记录")
	var pend := Run.set_pending_difficulty(_played(4), "strict").state
	t.ok(st.write(pend, {}), "带 pending_difficulty 写")
	var rp := st.read(data)
	t.ok(bool(rp["ok"]) and (rp["state"] as RunState).pending_difficulty == "strict", "pending_difficulty 往返")
	t.ok(bool(rp["ok"]) and (rp["state"] as RunState).hash() == pend.hash(), "带 pending 的状态 hash 一致")
	_clean(P)
	SlotStore.remove_tree(ROOT)
	t.done()


func test_atomic_no_tmp(t) -> void:
	_clean(P)
	var st := SaveStore.new(P)
	var a := _played(6)
	var b := _mid_turn(6)
	t.ok(st.write(a, {}), "第一次写")
	t.ok(st.write(b, {}), "覆盖写（目标已存在）")
	t.ok(not FileAccess.file_exists(st.tmp_path()), "写完没有 .tmp 残留")
	var dir := DirAccess.open(P.get_base_dir())
	var stray := PackedStringArray()
	for f in dir.get_files():
		if f.begins_with(P.get_file()) and f != P.get_file():
			stray.append(f)
	t.eq(stray.size(), 0, "没有其它残留文件：%s" % ", ".join(stray))
	var r := st.read(data)
	t.ok(bool(r["ok"]) and (r["state"] as RunState).hash() == b.hash(), "读回的是第二次写的")
	var doc = JSON.parse_string(FileAccess.get_file_as_string(P))
	t.ok(doc is Dictionary and doc["v"] == 1.0 and doc["run"] is Dictionary and doc["world"] is Dictionary,
		"文件结构 {v:1, run:{…}, world:{…}}")
	_clean(P)
	t.done()


func test_bad_files(t) -> void:
	var st := SaveStore.new(P)
	var good := JSON.stringify({"v": 1, "run": SaveCodec.encode(_played(7)), "world": {}}, "", false, true)
	var cases := {
		"随机字节": "\u0001\u0002garbage{{{",
		"空文件": "",
		"截掉一半": good.left(good.length() / 2),
		"根是数组": "[1,2,3]",
		"版本不对": '{"v":2,"run":{},"world":{}}',
		"缺 run": '{"v":1,"world":{}}',
		"run 字段坏": '{"v":1,"run":{"v":1},"world":{}}',
	}
	for name in cases:
		_write_raw(P, cases[name])
		var r := st.read(data)
		t.ok(not bool(r["ok"]), name + "：read.ok = false")
		t.ok(String(r["error"]) != "", name + "：error 非空")
		t.ok(r["state"] == null, name + "：state = null")
	var bytes := FileAccess.open(P, FileAccess.WRITE)
	bytes.store_buffer(PackedByteArray([0xFF, 0xFE, 0x00, 0x81, 0x7B]))
	bytes.close()
	print("       [预期] 下面 2 行 Unicode parsing error 是本测试故意写非 UTF-8 字节触发的")
	var rb := st.read(data)
	t.ok(not bool(rb["ok"]) and String(rb["error"]) != "", "非 UTF-8 字节：失败且有原因")
	_clean(P)
	t.done()


func test_world_normalize(t) -> void:
	_clean(P2)
	var st := SaveStore.new(P2)
	var s := _played(8)
	var w := {"flags": {"met_boss": true}, "evidence": ["e1"], "clues_seen": "坏的", "extra": 1,
		"safe_open": true, "safe_fails": 3, "safe_fail_season": 5}
	t.ok(st.write(s, w), "带 world 写")
	var r := st.read(data)
	t.ok(bool(r["ok"]), "读回 ok")
	var rw: Dictionary = r["world"]
	t.ok(rw["safe_open"] == true and typeof(rw["safe_fails"]) == TYPE_INT and rw["safe_fails"] == 3
		and rw["safe_fail_season"] == 5, "保险柜状态经 JSON 往返（整数字段收回 int）")
	var bad := SaveStore.normalize_world({"safe_open": 1, "safe_fails": 2.5, "safe_fail_season": -7})
	t.ok(bad["safe_open"] == false and bad["safe_fails"] == 0 and bad["safe_fail_season"] == -1, "保险柜字段坏值回缺省")
	t.eq(rw["flags"], {"met_boss": true}, "flags 原样")
	t.eq(rw["evidence"], ["e1"], "evidence 原样")
	t.eq(rw["clues_seen"], [], "类型不对的键回缺省")
	t.eq(rw["wall_reports"], [], "缺的键补缺省")
	t.ok(not rw.has("extra"), "未知键丢掉")
	t.eq(SaveStore.normalize_world("x"), SaveStore.empty_world(), "world 不是对象 → 空壳")
	# 文件里 world 缺失 / 类型不对也能读
	var doc := {"v": 1, "run": SaveCodec.encode(s)}
	_write_raw(P2, JSON.stringify(doc, "", false, true))
	r = st.read(data)
	t.ok(bool(r["ok"]) and r["world"] == SaveStore.empty_world(), "缺 world 仍可读，补空壳")
	w["flags"]["met_boss"] = false
	t.eq(rw["flags"], {"met_boss": true}, "读回的 world 是深拷贝")
	_clean(P2)
	t.done()


func test_clear_and_disabled(t) -> void:
	var st := SaveStore.new(P)
	st.write(_played(9), {})
	t.ok(st.exists(), "写后存在")
	st.clear()
	t.ok(not st.exists(), "clear 后 exists = false")
	st.clear()
	t.ok(not st.exists(), "重复 clear 无副作用")
	var off := SaveStore.new("")
	t.ok(not off.write(_played(9), {}), "path 为空：write 返回 false")
	t.ok(not off.exists(), "path 为空：exists = false")
	t.ok(not bool(off.read(data)["ok"]), "path 为空：read 失败")
	SlotStore.remove_tree(ROOT)
	t.done()
