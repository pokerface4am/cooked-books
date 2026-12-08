extends RefCounted
## smoke_office.gd 的 M5 部分：线索数据 / 季可见性 / 查看模式（INSPECT）/ 保险柜 / 墙上报表 / 世界状态往返。
## 断言 / 等待 / 按键都转调测试主体 t（同 smoke_office_walk.gd）。
## 前提：GameRoot 在 ROOM / DESK；结束时回到 DESK、世界状态清空（reset_world）、不暂停。
## 报表 PNG 写到 REPORT_DIR（不碰真实的 user://reports/），结束时删掉。

const REPORT_DIR := "user://reports_smoke/"
const BAD_JSON := "user://clues_smoke_bad.json"
const FONT_PATH := "res://fonts/fusion-pixel-12px-monospaced-zh_hans.ttf"
const CODE := "1430"

var t   ## tests/smoke_office.gd 的实例
var seen_ids: Array[String] = []
var opened := 0


func _init(test) -> void:
	t = test


func run(gr, office: OfficeView) -> void:
	var cl := office.clues()
	cl.reports.dir = REPORT_DIR
	_clean_dir()
	office.clue_seen.connect(func(id: String) -> void: seen_ids.append(id))
	office.safe_opened.connect(func() -> void: opened += 1)
	_data_checks(office)
	_season_checks(office)
	gr.rise()
	t._ok(await t._until(func() -> bool: return office.walking()), "M5：起身 → WALK")
	t._ok(office.walk_lights().glow_mat.emission_energy_multiplier > 1.0, "WALK：顶灯灯盘发光（emission 随灯淡入）")
	await _note_checks(gr, office)
	await _spam_checks(gr, office)
	await _evidence_checks(office)
	await _safe_checks(gr, office)
	await _report_checks(office)
	await _roundtrip_checks(office)
	await _boss_checks(office)
	gr.return_to_desk()
	t._ok(await t._until(func() -> bool: return office.at_desk()), "M5 检查结束回到 DESK")
	t._ok(office.walk_lights().glow_mat.emission_energy_multiplier < 0.01, "DESK：灯盘不发光（坐姿构图不变）")
	cl.reset_world()
	_clean_dir()


## clues.json 结构、锚点都有交互区、字体覆盖、密码规则、坏条目被丢弃。
func _data_checks(office: OfficeView) -> void:
	var book := office.clues().book
	t._eq(book.clues.size(), 8, "clues.json 8 条线索")
	var chars := ""
	for c in book.clues:
		if c["anchor"] != ClueDirector.REPORT_ID:
			t._ok(office.interactable(c["anchor"]) != null, "线索 %s 的锚点 %s 有交互区" % [c["id"], c["anchor"]])
		for lang in ["zh", "en"]:
			chars += str(c["title"].get(lang, "")) + str(c["body"].get(lang, ""))
	for k in ["prompt_inspect", "prompt_listen", "prompt_safe", "prompt_safe_locked", "prompt_safe_noreport",
			"prompt_report", "inspect_close", "safe_title", "safe_hint", "safe_confirm", "safe_wrong", "safe_locked",
			"report_title", "report_caption", "safe_empty"]:
		t._ok(OfficeText.text(k) != k, "office_text.json 有 " + k)
		chars += OfficeText.text(k)
	chars += SafeDial.UP + SafeDial.DOWN + "·"
	var font := load(FONT_PATH) as FontFile
	var missing := ""
	for i in chars.length():
		if chars.unicode_at(i) >= 32 and not font.has_char(chars.unicode_at(i)) and not missing.contains(chars[i]):
			missing += chars[i]
	t._eq(missing, "", "线索与 M5 文案的字符都在像素字体里")
	for pair in [[3500.0, "3500"], [14300.0, "1430"], [20.0, "2000"], [0.0, "0000"], [-987654.0, "9876"]]:
		t._eq(ClueBook.safe_code_for(pair[0]), pair[1], "密码规则：利润 %s" % pair[0])
	var f := FileAccess.open(BAD_JSON, FileAccess.WRITE)
	f.store_string('{"clues": [{"id": "ok", "anchor": "radio", "from_season": 0, "kind": "radio", "title": {"zh": "a"}, '
		+ '"body": {"zh": "b"}, "effect": {}}, {"id": "bad", "anchor": "radio", "kind": "radio"}]}')
	f.close()
	var b2 := ClueBook.new()
	print("smoke_office：下面一条 ClueBook 缺字段的 ERROR 是故意的")
	b2.load_file(BAD_JSON)
	t._eq(b2.clues.size(), 1, "缺字段的条目被丢弃（push_error），其余照常")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(BAD_JSON))


## set_season / set_cycle：0 季只有便签；周期 1 的 5 季只有便签 + 收音机；周期 4 的 5 季 6 个物件 + 保险柜可输入；提示文案键。
func _season_checks(office: OfficeView) -> void:
	var cl := office.clues()
	office.set_season(0)
	t._eq(Array(cl.active_clues()), ["boss_note"], "第 0 季只出现老板便签")
	t._ok(cl.prop("desk_note").visible and not cl.prop("trashcan").visible, "便签道具可见、碎纸篓的纸不可见")
	t._ok(office.interactable("desk_note").enabled and not office.interactable("cabinet").enabled, "便签交互区启用、文件柜停用")
	t._ok(not office.interactable("safe").enabled, "第 0 季保险柜不能输入")
	office.set_season(5)
	t._eq(Array(cl.active_clues()), ["boss_note", "radio_news"], "周期 1 第 5 季：只有便签和收音机（转账单等要到周期 2 起）")
	t._ok(not cl.prop("trashcan").visible and not office.interactable("safe").enabled, "周期 1：碎纸篓的纸不可见、保险柜不能输入")
	cl.set_cycle(4)
	t._eq(cl.active_clues().size(), 6, "周期 4 第 5 季出现 6 个线索物件（%s）" % ", ".join(cl.active_clues()))
	var vis := 0
	for a in ClueProps.PROPS.keys() + ["radio"]:
		vis += 1 if cl.prop(a).visible else 0
	t._eq(vis, 6, "……6 个道具都显示")
	office.safe_code = ""
	t._eq(office.interactable("safe").prompt, "prompt_safe_noreport", "没有上季报表（密码为空）：保险柜「还没有上季报表」")
	office.safe_code = CODE
	t._ok(office.interactable("safe").enabled and office.interactable("safe").prompt == "prompt_safe", "第 5 季保险柜「E 输入密码」")
	t._eq(office.interactable("radio").prompt, "prompt_listen", "收音机提示「E 收听」")


## 走到便签前 E → INSPECT（不稳态、鼠标放开、纸窗口可见）→ Tab 无效 → 暂停延后 → Esc 关纸 → WALK、暂停兑现。
func _note_checks(gr, office: OfficeView) -> void:
	var p := office.player()
	var cl := office.clues()
	p.warp(Vector3(0.1, 0.0, 0.5), 0.0)
	p.face(ClueProps.focus_of("desk_note"))
	await _settle()
	t._eq(office.aim_prompt(), "E 查看", "对着便签提示「E 查看」")
	t._key(KEY_E)
	await t.process_frame
	t._ok(office.inspecting() and not gr.is_settled(), "E → INSPECT，is_settled() 为假")
	t._ok(not gr.mouse_captured, "INSPECT 鼠标可见")
	t._ok(await t._until(func() -> bool: return cl.panel.visible), "镜头推近后纸窗口弹出")
	t._eq(cl.panel.title_text(), "老板便签", "纸窗口标题")
	t._ok(cl.panel.body_text().contains("六位数"), "纸窗口正文")
	var d := p.cam_position().distance_to(ClueProps.focus_of("desk_note"))
	t._ok(absf(d - ClueProps.dist_of("desk_note")) < 0.02, "镜头停在物件前 %.2f m" % d)
	t._ok(cl.seen.has("boss_note") and seen_ids.has("boss_note"), "clues_seen 记入并发 clue_seen")
	var pos := p.position
	t._key(KEY_TAB)
	await t.process_frame
	t._ok(office.inspecting() and p.position == pos, "INSPECT 中 Tab 无效")
	gr.shell.pause()
	t._ok(not t.paused and gr.shell.pause_pending(), "INSPECT 中暂停请求延后（不稳态）")
	t._key(KEY_ESCAPE)
	await t.process_frame
	t._ok(not cl.panel.visible, "Esc 只关纸")
	t._ok(await t._until(func() -> bool: return not office.inspecting()), "镜头退回、退出 INSPECT")
	await t.process_frame
	t._ok(t.paused, "退回稳态后延后的暂停兑现")
	gr.shell.resume()
	await t.process_frame
	t._ok(not t.paused and gr.mouse_captured and office.walking(), "继续：WALK、鼠标重新捕获")
	t._ok(p.cam_position().distance_to(pos + Vector3(0, OfficePlayer.EYE, 0)) < 1e-3, "镜头回到原位")


## E 连按：开 → 推进中关 → 退回中再按无效 → 最终回到 WALK；推进中途关不会留下纸窗口。
func _spam_checks(gr, office: OfficeView) -> void:
	var p := office.player()
	var cl := office.clues()
	p.warp(Vector3(0.1, 0.0, 0.5), 0.0)
	p.face(ClueProps.focus_of("desk_note"))
	await _settle()
	for i in 3:
		t._key(KEY_E)
		await t.process_frame
	t._eq(cl.state, ClueDirector.State.BACK, "E 连按三次：开 → 关 → 退回中忽略")
	t._ok(await t._until(func() -> bool: return not office.inspecting()), "连按后回到 WALK")
	await t.create_timer(0.5).timeout
	t._ok(not cl.panel.visible and office.walking() and gr.mouse_captured, "没有残留纸窗口，鼠标捕获")


## 证据：转账单（碎纸篓）→ 1，合同（文件柜下层）→ 2。
func _evidence_checks(office: OfficeView) -> void:
	var p := office.player()
	var cl := office.clues()
	p.warp(Vector3(1.0, 0.0, 0.5), 0.0)
	p.face(ClueProps.focus_of("trashcan"))
	await _open_aimed(office, "trashcan")
	t._eq(Array(cl.evidence), [1], "看转账单：证据 1")
	await _close(office)
	p.warp(Vector3(3.0, 0.0, -2.75), 0.0)
	p.face(Vector3(3.15, 0.33, -3.24))
	await _open_aimed(office, "cabinet_lower")
	t._eq(Array(cl.evidence), [1, 2], "看关联公司合同：证据 2")
	await _close(office)


## 保险柜：错 3 次锁定（提示「今晚打不开了」、E 不进 INSPECT）→ 换季清零 → 键盘输对 → 门开、证据 3、U 盘纸。
func _safe_checks(gr, office: OfficeView) -> void:
	var p := office.player()
	var cl := office.clues()
	var safe := office.interactable("safe")
	office.safe_code = CODE
	p.warp(Vector3(-1.4, 0.0, -2.7), 0.0)
	p.face(cl._room.safe.focus_point())
	await _open_aimed(office, "safe")
	t._eq(cl.panel.mode, "dial", "保险柜：弹密码盘")
	var back0 := int(gr.audio.counts.get("ui_back", 0))
	var btn := cl.panel.dial().confirm_button()
	t._click_at(btn.get_global_transform_with_canvas() * (btn.size * 0.5))   # 鼠标点「确认」（纸窗口真的收得到点击）
	await t.process_frame
	t._eq(cl.safe_fails, 1, "鼠标点密码盘「确认」生效（输错 1 次）")
	for i in ClueDirector.MAX_FAILS - 1:
		cl.panel.dial().set_code("0000")
		cl.panel.dial().confirm()
	t._eq(cl.safe_fails, 3, "输错 3 次")
	t._ok(cl.locked() and cl.panel.dial().locked, "本季锁定、密码盘停用")
	t._eq(int(gr.audio.counts.get("ui_back", 0)), back0 + 3, "每次输错播 ui_back")
	await _close(office)
	await _settle()
	t._eq(office.aim_prompt(), "今晚打不开了", "锁定后准星提示「今晚打不开了」")
	t._key(KEY_E)
	await t.process_frame
	t._ok(not office.inspecting(), "锁定后 E 不进查看")
	office.set_season(5)
	t._eq(cl.safe_fails, 3, "同一季 set_season 不清零")
	office.set_season(6)
	t._eq(cl.safe_fails, 0, "换到下一季错误次数清零")
	await _open_aimed(office, "safe")
	var door0 := int(gr.audio.counts.get("door_open", 0))
	for k in [KEY_1, KEY_4, KEY_3, KEY_0, KEY_ENTER]:
		t._key(k)
		await t.process_frame
	t._ok(cl.safe_open and opened == 1, "键盘输对密码：开门、发 safe_opened")
	t._ok(cl.evidence.has(3) and cl.seen.has("safe_usb"), "证据 3（U 盘）")
	t._eq(int(gr.audio.counts.get("door_open", 0)), door0 + 1, "开柜门声（play_3d door_open）")
	t._ok(await t._until(func() -> bool: return cl.panel.visible and cl.panel.mode == "text"), "门开完弹 U 盘那张纸")
	t._ok(cl._room.safe.usb.visible, "柜内出现 U 盘")
	await _close(office)
	t._eq(safe.prompt, "prompt_inspect", "开了以后提示「E 查看」")
	cl.set_cycle(3)
	t._ok(not cl._room.safe.usb.visible, "周期 3：开着的柜里没有 U 盘")
	await _open_aimed(office, "safe")
	t._eq(cl.panel.body_text(), OfficeText.text("safe_empty"), "周期 3：开柜只看到空柜")
	await _close(office)
	cl.set_cycle(4)
	t._ok(cl._room.safe.usb.visible, "周期 4：U 盘回来")


## 墙上报表：贴 2 张 → 2 张；贴到第 5 张仍 4 张（最旧的被挤掉）；PNG 宽 ≤ 512；对着某张 E 看大图。
func _report_checks(office: OfficeView) -> void:
	var cl := office.clues()
	var w := cl.reports
	var big := Image.create(800, 450, false, Image.FORMAT_RGBA8)
	big.fill(Color(0.2, 0.5, 0.3))
	t._eq(WallReports.fit(big).get_width(), WallReports.MAX_W, "报表图缩到宽 512")
	var tex := ImageTexture.create_from_image(big)
	for i in 2:
		office.pin_report(tex, i, 3500.0 + i * 10800.0)
	t._eq(w.count(), 2, "贴两次墙上 2 张")
	t._eq(w.label_text(0), "Q1 · 3,500", "报表旁标签「Q1 · 利润」")
	t._ok(FileAccess.file_exists(REPORT_DIR + "q1.png"), "报表 PNG 存盘")
	var png := Image.load_from_file(REPORT_DIR + "q2.png")
	t._ok(png != null and png.get_width() <= WallReports.MAX_W, "PNG 宽 ≤ 512（%d）" % (png.get_width() if png else -1))
	for i in range(2, 5):
		office.pin_report(tex, i, 1000.0 * i)
	t._eq(w.count(), 4, "贴到第 5 张仍 4 张")
	t._eq(int(w.records[0]["season"]), 1, "最旧的（Q1）被挤掉")
	var p := office.player()
	p.warp(Vector3(-0.9, 0.0, -2.8), 0.0)
	p.face(w.focus_point(0))
	await _settle()
	t._eq(office.aim_prompt(), "E 查看报表", "对着报表提示「E 查看报表」")
	t._key(KEY_E)
	t._ok(await t._until(func() -> bool: return cl.panel.visible), "E → 报表大图")
	t._ok(cl.panel.mode == "image" and cl.panel.image_texture() == w.textures[0], "纸窗口显示这张报表的贴图")
	await _close(office)


## world_state → apply_world_state 往返相等（含 PNG 重载、经 JSON 往返）；PNG 缺失时贴空白纸、记录保留。
func _roundtrip_checks(office: OfficeView) -> void:
	var cl := office.clues()
	var ws := office.world_state()
	t._eq(Array(ws["evidence"]), [1, 2, 3], "world_state.evidence")
	var json := JSON.stringify(ws)
	cl.reset_world()
	t._ok(cl.reports.count() == 0 and not cl.safe_open and cl.seen.is_empty(), "reset_world 清空")
	office.apply_world_state(JSON.parse_string(json))
	office.set_season(6)
	t._eq(JSON.stringify(office.world_state()), json, "world_state 经 JSON 往返后相等")
	t._eq(cl.reports.count(), 4, "报表墙恢复 4 张")
	var tw := cl.reports.textures[0].get_width()
	t._ok(tw > 0 and tw <= WallReports.MAX_W, "报表贴图从 PNG 重载（宽 %d）" % tw)
	t._ok(cl._room.safe.is_open and cl._room.safe.usb.visible, "保险柜开着恢复")
	var broken: Dictionary = JSON.parse_string(json)
	broken["wall_reports"][1]["path"] = REPORT_DIR + "missing.png"
	print("smoke_office：下面一条 WallReports 读不到图的 WARNING 是故意的")
	office.apply_world_state(broken)
	t._eq(cl.reports.count(), 4, "PNG 缺失：记录仍保留")
	t._ok(cl.reports.textures[1] != null, "……贴空白纸")
	office.apply_world_state({"evidence": "坏", "wall_reports": 3, "safe_fails": "x"})
	t._ok(cl.evidence.is_empty() and cl.reports.count() == 0 and cl.safe_fails == 0, "类型不对的字段按缺省处理")
	office.apply_world_state(JSON.parse_string(json))


## 查看中老板进门：老板到位时纸自动收起、台词照常开始。
func _boss_checks(office: OfficeView) -> void:
	var p := office.player()
	p.warp(Vector3(0.1, 0.0, 0.5), 0.0)
	p.face(ClueProps.focus_of("desk_note"))
	await _open_aimed(office, "desk_note")
	office.trigger_boss()
	t._ok(await t._until(func() -> bool: return office.line_index == 0, Callable(), 20.0), "查看中老板进门开口")
	t._ok(office.clues().state != ClueDirector.State.OPEN, "老板开口时纸已收起")
	t._ok(await t._until(func() -> bool: return not office.inspecting()), "镜头退回 WALK")
	for i in office.dialog_size():
		t._key(KEY_E)
		await t.process_frame
	t._ok(await t._until(func() -> bool: return office.boss().state == OfficeBoss.State.OUTSIDE, Callable(), 20.0), "老板离开")


## 准星对着 anchor 按 E，等纸弹出（或密码盘）。
func _open_aimed(office: OfficeView, anchor: String) -> void:
	await _settle()
	var at: Interactable = office.player().aim_target
	t._ok(at != null and at.id == anchor, "准星对着 %s（实际 %s）" % [anchor, at.id if at else "无"])
	t._key(KEY_E)
	t._ok(await t._until(func() -> bool: return office.clues().state == ClueDirector.State.OPEN), "查看 %s：纸弹出" % anchor)


func _close(office: OfficeView) -> void:
	t._key(KEY_E)
	t._ok(await t._until(func() -> bool: return not office.inspecting()), "E 关纸、退回 WALK")


## 等物理帧查完准星、再等两次 _process 刷新提示（贴报表存 PNG 那一帧很慢，追帧时几次物理帧会挤在同一帧里）。
func _settle() -> void:
	for i in 3:
		await t.physics_frame
	for i in 2:
		await t.process_frame


func _clean_dir() -> void:
	var d := DirAccess.open(REPORT_DIR)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(REPORT_DIR))
