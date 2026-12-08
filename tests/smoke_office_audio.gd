extends RefCounted
## smoke_office.gd 的 M4b 部分：声音接线、走动照明、3D 文案切语言（单文件 ≤ 400 行所以拆出来）。
## 断言 / 等待 / 按键都转调测试主体 t（同 smoke_office_walk.gd）。
## 前提：GameRoot 在 ROOM / DESK（走动检查之后）；结束时仍在 ROOM / DESK、不暂停、语言回到中文、音量回到默认。
## 无头下 AudioServer 是 Dummy 驱动：只断言 AudioDirector 自己的计数 / 状态，不断言 playing。

var t   ## tests/smoke_office.gd 的实例


func _init(test) -> void:
	t = test


func run(gr, office: OfficeView) -> void:
	var audio: AudioDirector = gr.audio
	_static_checks(audio)
	await _stance_checks(gr, office, audio)
	await _pause_checks(gr, audio)
	_robust_checks(gr, audio)
	await _signal_checks(gr, office, audio)


## 节点、bus、开场就开着的环境音与音乐、走动检查里老板开关门的声音。
func _static_checks(audio: AudioDirector) -> void:
	t._ok(audio != null, "GameRoot 下有 AudioDirector（$Audio）")
	t._eq(audio.process_mode, Node.PROCESS_MODE_ALWAYS, "AudioDirector 暂停时也跑（ALWAYS）")
	for bus in ["Music", "SFX", "Ambience"]:
		var i := AudioServer.get_bus_index(bus)
		t._ok(i > 0 and AudioServer.get_bus_send(i) == &"Master", "bus %s 存在且送往 Master" % bus)
	t._ok(audio._pool3d.size() == AudioDirector.POOL_3D and audio._pool3d[0].get_parent() is SubViewport,
		"3D 音效池挂在 World 下")
	t._ok((audio._pool3d[0].get_parent() as Viewport).audio_listener_enable_3d, "World 视口是 3D 听者（否则 3D 声全哑）")
	t._ok(audio.ambience_on, "标题起环境音就开着")
	t._eq(audio.music_id, "music_night", "标题起放 music_night")
	t._ok(int(audio.counts.get("door_open", 0)) >= 1, "老板进门有开门声")
	t._ok(int(audio.counts.get("door_close", 0)) >= 1, "老板离开有关门声")


## 起身 / 回座：椅子声；顶灯只在 WALK 淡入、回座淡出。
func _stance_checks(gr, office: OfficeView, audio: AudioDirector) -> void:
	var lights := office.walk_lights()
	t._ok(office.at_desk() and not lights.is_lit(), "DESK 时走动补光是灭的（坐姿构图不变）")
	var chair0 := int(audio.counts.get("chair", 0))
	gr.rise()
	t._eq(int(audio.counts.get("chair", 0)), chair0 + 1, "起身有椅子声")
	t._ok(await t._until(func() -> bool: return office.walking()), "起身 → WALK")
	await t.create_timer(0.1).timeout
	t._ok(lights.level > 0.99, "WALK 时顶灯淡入到全亮（%.2f）" % lights.level)
	gr.return_to_desk()
	t._eq(int(audio.counts.get("chair", 0)), chair0 + 2, "回座有椅子声")
	t._ok(await t._until(func() -> bool: return office.at_desk()), "回座 → DESK")
	t._ok(not lights.is_lit(), "回到 DESK 时顶灯已灭（%.3f）" % lights.level)


## 暂停：音乐压低 6 dB（不停）；暂停中按钮音照样能播；继续后恢复。
func _pause_checks(gr, audio: AudioDirector) -> void:
	gr.shell.pause()
	t._ok(t.paused, "暂停（树暂停）")
	await t.create_timer(0.5, true).timeout
	t._ok(absf(audio.music_duck_db() - AudioDirector.PAUSE_DUCK_DB) < 0.01,
		"暂停时音乐压低 %.1f dB" % audio.music_duck_db())
	t._eq(audio.music_id, "music_night", "暂停不停音乐")
	var n0 := audio.play_count
	audio.play("ui_click")
	t._ok(audio.play_count == n0 + 1 and audio.last_played == "ui_click", "暂停中按钮音能播（AudioDirector 是 ALWAYS）")
	gr.shell.resume()
	await t.create_timer(0.5).timeout
	t._ok(not t.paused and absf(audio.music_duck_db()) < 0.01, "继续后音乐音量恢复")


## 连按、静音 bus、缺文件、未知 id、滴答音高递增。
func _robust_checks(gr, audio: AudioDirector) -> void:
	var n0 := audio.play_count
	for i in 50:
		audio.play("card_place")
	t._eq(audio.play_count, n0 + 50, "连按 50 次放牌音效都受理（池满时抢最早的）")
	t._eq(audio._pool.size(), AudioDirector.POOL_SIZE, "SFX 池不扩容（%d 个）" % AudioDirector.POOL_SIZE)
	var s: UISettings = gr.game.settings
	s.volume_sfx = 0
	AudioDirector.apply_volumes(s)
	t._ok(AudioServer.is_bus_mute(AudioServer.get_bus_index("SFX")), "音效音量 0 → SFX bus 静音")
	audio.play("card_take")
	t._eq(audio.last_played, "card_take", "静音 bus 上 play 不报错")
	s.volume_sfx = UISettings.VOLUME_DEFAULTS["volume_sfx"]
	AudioDirector.apply_volumes(s)
	t._ok(not AudioServer.is_bus_mute(AudioServer.get_bus_index("SFX")), "音量恢复 → 取消静音")
	t._ok(audio._load("res://assets/audio/sfx/__missing__.wav", false) == null, "缺 WAV 文件：返回 null 不崩")
	audio.play("__no_such_id__")
	t._eq(audio.last_played, "__no_such_id__", "未知 id：只记数、不崩")
	audio.play("recalc_done")
	for i in 3:
		audio.play("recalc_tick")
	t._eq(audio.tick_index(), 3, "连续三声滴答：格序累加到 3（音高逐格 +2%）")
	audio.play("recalc_done")
	t._eq(audio.tick_index(), 0, "recalc_done 后滴答格序重置")


## 2D 侧 sfx 信号 → play；换语言 → 3D 提示刷新（另一模块的接口；不在时跳过并打印）。
func _signal_checks(gr, office: OfficeView, audio: AudioDirector) -> void:
	var game: GameController = gr.game
	if game.has_signal("sfx"):
		var c0 := int(audio.counts.get("shop_pick", 0))
		game.emit_signal("sfx", "shop_pick")
		t._eq(int(audio.counts.get("shop_pick", 0)), c0 + 1, "GameController.sfx(id) → AudioDirector.play(id)")
	else:
		print("smoke_office：GameController 还没有 sfx 信号，跳过 2D 音效接线检查")
	t._eq(office.hint_text(), OfficeText.text("hint_desk"), "DESK 提示来自 office_text.json")
	t._eq(OfficeText.text("prompt_door"), "下班再说", "中文：门口提示")
	if not (game.has_method("set_language") and game.has_signal("language_changed")):
		print("smoke_office：GameController 还没有 set_language / language_changed，跳过 3D 文案切语言检查")
		return
	game.call("set_language", "en")
	t._eq(office.hint_text(), "E use the computer · Tab stand up", "切英文后 3D 提示立即刷新")
	t._eq(OfficeText.text("prompt_door"), "Not until the work's done", "英文：门口提示")
	game.call("set_language", "zh")
	await t.process_frame
	t._eq(office.hint_text(), "E 坐到电脑前 · Tab 起身", "切回中文")
