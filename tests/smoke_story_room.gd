extends RefCounted
## smoke_story.gd 的「3D 事件在 2D 上有脚印」部分（2026-10-17）：断言 / 等待转调测试主体 t（同 smoke_office_clues.gd）。
## Seated boss subtitles, chatter only while standing, the shop clock-out line, room notes in "Mail & Office".
## 自己开一局（档案 3，周期 1，种子挑「第 1 季商店只刷 1 件道具」的），不影响主体其它检查：
##   坐着：开场节点照样进门（door_open + 脚步声），字幕条「方总：……」+「E / 空格 继续」；Esc 不关（开暂停菜单，字幕还在）；
##     切英文字幕条英文；E / 空格 / E 推进三句 → 老板离开（door_close），fired 记 intro，来件与动静有「方总来过」。
##   坐着时闲话：不排队、不记 fired；站着时闲话照常进门（3D 字幕）、记档案位 fired_slot。
##   打到第 1 季商店：顶部「下班了。房间里：新线索 1 · 道具 1」、「起身」闪一轮 + 打印声；切英文变英文、不再闪；
##     来件与动静含「新线索」「道具」两条；商店里坐着错过的闲话，起身后补发。
## 前提：外壳已建、不暂停；结束时在 ROOM、商店弹窗开着（主体随后开新局）。

const SLOT := 3
const SEED_FROM := 100
const PRINT := "print"

var t   ## tests/smoke_story.gd 的实例


func _init(test) -> void:
	t = test


func run() -> void:
	var seed: int = _seed_one_item()
	t.sh.slots.bind_slot(SLOT, SlotStore.create(t.SLOTS_ROOT, SLOT, t.DIFF))
	t.sh.start_new_run(seed, t.DIFF)
	t._ok(await t._until(func() -> bool: return t.gr.mode == GameRoot.Mode.ROOM), "动静：开局走到椅子")
	await _seated_node_checks()
	await _chatter_checks()
	await _shop_checks()


## 坐着时开场节点：字幕条、推进、离开、fired、动静记录。
func _seated_node_checks() -> void:
	var gr: GameRoot = t.gr
	var audio := gr.audio
	var opens := int(audio.counts.get("door_open", 0))
	var steps := int(audio.counts.get("footstep", 0))
	gr.sit_down()
	t._ok(await t._until(func() -> bool: return gr.mode == GameRoot.Mode.SEATED), "动静：坐下")
	t._eq(gr.office.boss().process_mode, Node.PROCESS_MODE_INHERIT, "坐着时老板不暂停（节点要进门）")
	t._ok(await t._until(func() -> bool: return gr.office.line_index == 0), "坐着时开场节点：老板进门开口")
	var st: StoryRunner = t._story()
	var intro: Array = st.director.data.boss_nodes[0]["lines"]
	var bar := _bar()
	t._ok(bar.bar().visible, "字幕条显示")
	t._eq(bar.line_text(), "方总：" + String(intro[0]["zh"]), "字幕条 = 方总：第 1 句")
	t._eq(bar.more_text(), "E / 空格 继续", "字幕条右端「E / 空格 继续」")
	t._ok(int(audio.counts.get("door_open", 0)) > opens, "坐着也有开门声")
	t._ok(int(audio.counts.get("footstep", 0)) > steps, "坐着也有老板脚步声")
	t._ok(st.fired.has("intro"), "开口即记 fired")
	t._ok(bar.bar().get_global_rect().position.y >= gr.office.seat_rect().end.y, "字幕条在 2D 界面下方，不挡 2D")
	_key(KEY_ESCAPE)
	await t.process_frame
	t._eq(t.sh.state, Shell.AppState.PAUSED, "字幕中 Esc：照旧开暂停菜单")
	t._eq(gr.office.line_index, 0, "……字幕不关、不推进")
	t.sh.resume()
	await t.process_frame
	t.main.set_language("en")
	bar.refresh()
	t._eq(bar.line_text(), "Mr. Fang: " + String(intro[0]["en"]), "切英文：字幕条英文")
	t._eq(bar.more_text(), "E / Space  continue", "切英文：继续提示英文")
	t.main.set_language("zh")
	await _advance_checks(intro)


## 坐着时 E / 空格推进三句、老板离开、来件与动静记「方总来过」与新线索。
func _advance_checks(intro: Array) -> void:
	var gr: GameRoot = t.gr
	var audio := gr.audio
	var bar := _bar()
	_key(KEY_E)
	await t.process_frame
	t._eq(gr.office.line_index, 1, "E 推进到第 2 句")
	t._eq(bar.line_text(), "方总：" + String(intro[1]["zh"]), "字幕条换第 2 句")
	t._eq(t.main.selected, -1, "E / 空格被字幕条吞掉，不进 2D")
	_key(KEY_SPACE)
	await t.process_frame
	t._eq(gr.office.line_index, 2, "空格推进到第 3 句")
	var closes := int(audio.counts.get("door_close", 0))
	_key(KEY_E)
	await t.process_frame
	t._eq(gr.office.line_index, -1, "三句说完")
	t._ok(not bar.bar().visible, "字幕条收起")
	t._ok(await t._until(func() -> bool: return gr.office.boss().state == OfficeBoss.State.OUTSIDE), "老板离开")
	t._ok(int(audio.counts.get("door_close", 0)) > closes, "关门声")
	await t.process_frame
	var boss_note := _entry("room:boss:0")
	t._ok(not boss_note.is_empty() and String(boss_note["text"]["zh"]).contains(String(intro[0]["zh"])),
		"来件与动静：方总来过 + 第一句（%s）" % str(boss_note))
	t._eq(String(_entry("room:clue:0").get("text", {}).get("zh", "")), "桌上有张老板的便签", "来件与动静：第 1 季新线索")
	t._ok(t._inbox().list_lines()[0].contains("动静：方总来过"), "面板列表最新一条是动静")
	t.main.set_language("en")
	t._ok(t._inbox().list_lines()[0].contains("Office: Mr. Fang came by"), "切英文：动静条目英文（%s）" % t._inbox().list_lines()[0])
	t._ok(t._inbox().latest_text().begins_with("Quarter") or t._inbox().latest_text().contains("Office:"), "面板最近一条英文")
	t.main.set_language("zh")


## 闲话：坐着跳过且不记；站着照常。
func _chatter_checks() -> void:
	var gr: GameRoot = t.gr
	var st: StoryRunner = t._story()
	var chat := _chatter(0)
	var ev := gr.office.boss_event()
	st._dispatch([chat])
	t._eq(ev.queued(), 0, "坐着时闲话不排队")
	t._ok(not st.fired.has(chat["id"]) and not t._profile(SLOT).fired_slot.has(chat["id"]), "……也不记 fired")
	t._ok(not st._pending.has(chat["id"]), "……不留在待开口表里（下次还能出）")
	gr.stand_up()
	t._ok(await t._until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "起身回房间")
	t._eq(ev.queued(), 0, "出牌阶段起身不补发上一季外的闲话")
	st._dispatch([chat])
	t._eq(ev.queued(), 1, "站着时闲话照常排队")
	t._ok(await t._until(func() -> bool: return gr.office.line_index == 0), "站着时闲话：老板进门开口")
	t._eq((gr.office.get_node("UI/Subtitle/Line") as Label).text, String(chat["lines"][0]["zh"]), "3D 字幕 = 闲话")
	t._ok(not _bar().bar().visible, "站着时不显示 2D 字幕条")
	t._ok(t._profile(SLOT).fired_slot.has(chat["id"]), "闲话开口记档案位 fired_slot")
	t._ok(_entry("room:boss:0").get("subjects", []).size() == 1, "闲话不记「方总来过」")
	for i in gr.office.dialog_size():
		gr.office.advance_dialog()
	t._ok(await t._until(func() -> bool: return gr.office.boss().state == OfficeBoss.State.OUTSIDE), "闲话说完离开")


## 第 1 季商店：下班提示、起身按钮闪、动静记录、商店里错过的闲话起身补发。
func _shop_checks() -> void:
	var gr: GameRoot = t.gr
	var notice: RoomNotice = gr.get("_sync").notice()
	var prints := int(gr.audio.counts.get(PRINT, 0))
	gr.sit_down()
	t._ok(await t._until(func() -> bool: return gr.mode == GameRoot.Mode.SEATED), "动静：再坐下")
	t._ok(await t._play_until_shop(), "打到第 1 季商店")
	var s: RunState = t.main.state
	t._eq(RunItems.spawned(s).size(), 1, "这一季刷 1 件道具（种子 %d）" % s.seed)
	t._eq(notice.new_clues(s).size(), 1, "这一季 1 条新线索（老板便签）")
	t._eq(t.main.shop_panel().room_note_text(), "下班了。房间里：新线索 1 · 道具 1", "商店顶部「下班了」一行")
	t._eq(notice.flash_count, 1, "「起身」按钮闪一轮")
	t._ok(int(gr.audio.counts.get(PRINT, 0)) >= prints + 2, "……伴随打印声（另一声是季末报表上墙）")
	await t.process_frame
	var item := String(RunItems.spawned(s)[0])
	t._eq(String(_entry("room:item:0").get("text", {}).get("zh", "")), UIStrings.T_ZH["room_item_" + item], "来件与动静：道具")
	t.main.set_language("en")
	t._eq(t.main.shop_panel().room_note_text(), "Clocking out. In the office: 1 new clue(s) · 1 item(s)", "切英文：下班一行英文")
	t._eq(notice.flash_count, 1, "切语言重开商店不再闪")
	t._ok(Array(t._inbox().list_lines()).any(func(l: String) -> bool: return l.contains(UIStrings.T_EN["room_item_" + item])),
		"切英文：道具动静英文")
	t.main.set_language("zh")
	var chat := _chatter(1)
	var st: StoryRunner = t._story()
	st._dispatch([chat])
	t._eq(gr.office.boss_event().queued(), 0, "商店里坐着：闲话不排队")
	gr.stand_up()
	t._ok(await t._until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "商店里起身")
	t._eq(gr.office.boss_event().queued(), 1, "同一季商店里起身：错过的闲话补发")
	t._ok(await t._until(func() -> bool: return gr.office.line_index == 0), "补发的闲话开口")
	for i in gr.office.dialog_size():
		gr.office.advance_dialog()
	await t._until(func() -> bool: return gr.office.boss().state == OfficeBoss.State.OUTSIDE)


# ======================== 工具 ========================

func _bar() -> BossSubtitleBar:
	return (t.gr.get("_sync") as RoomSync).notice().bar()


func _entry(id: String) -> Dictionary:
	for it in t._story().inbox:
		if String(it.get("id", "")) == id:
			return it
	return {}


## 第 k 条闲话（按 boss.json 顺序）做成 StoryDirector 的事件格式。
func _chatter(k: int) -> Dictionary:
	var c: Dictionary = t._story().director.data.chatter[k]
	return {"kind": "boss", "id": c["id"], "priority": StoryDirector.BOSS_PRIORITY, "once": "slot", "chatter": true,
		"lines": c["lines"]}


## 第 1 季（轮次 0）只刷 1 件道具的种子。
static func _seed_one_item() -> int:
	var sd := SEED_FROM
	while RunItems.roll(sd, 0).size() != 1:
		sd += 1
	return sd


func _key(code: Key) -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.pressed = down
		t.root.push_input(ev)
