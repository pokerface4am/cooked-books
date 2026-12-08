extends RefCounted
## M4b 声音单测（tools\test.cmd 的 run_tests 跑）：
##   SfxTable 每个 id / 循环素材的文件都在、能 load；2D 侧要用的 13 个 id 全在表里；
##   生成的 WAV 头合法（22050 Hz / 16 位 / 单声道 PCM，短音效 ≤ 0.4 s、审计铃 ≤ 1 s、环境 20 s、音乐 60 s）；
##   循环素材导入后是前向循环；SfxSynth 写出再读回的头与帧数一致；
##   apply_volumes 的 dB 映射（100 → 0 dB，50 → 约 -6 dB，0 → 静音 bus）；
##   3D 文案文件每条都有 zh / en，缺文件时用键名兜底。

const UI_IDS := ["ui_click", "ui_back", "card_place", "card_take", "card_cover", "recalc_tick", "recalc_done",
	"season_pass", "audit_bell", "susp_warn", "shop_pick", "bust", "win"]
const TMP_WAV := "user://test_audio_synth.wav"


func test_sfx_table_files(t) -> void:
	for id in UI_IDS:
		t.ok(SfxTable.UI_IDS.has(id), "2D id 在表里：" + id)
	t.eq(SfxTable.sfx_paths("footstep").size(), 4, "脚步 4 个变体")
	t.eq(SfxTable.sfx_paths("nope").size(), 0, "未知 id 没有文件")
	for path in SfxTable.all_paths():
		t.ok(ResourceLoader.exists(path), "文件存在：" + path)
		t.ok(load(path) is AudioStream, "能 load 成 AudioStream：" + path)
	t.done()


func test_wav_headers(t) -> void:
	for id in SfxTable.all_sfx_ids():
		for path in SfxTable.sfx_paths(id):
			var h := _header_ok(t, path)
			var limit := 1.0 if id == "audit_bell" else 0.4
			var sec: float = h.get("seconds", 0.0)
			t.ok(sec > 0.02 and sec <= limit + 1e-3, "%s 时长 %.3f s（≤ %.1f）" % [path, sec, limit])
	for track in SfxTable.AMBIENCE:
		t.near(_header_ok(t, SfxTable.ambience_path(track)).get("seconds", 0.0), 20.0, 0.01, track + " 20 s")
	t.near(_header_ok(t, SfxTable.music_path("music_night")).get("seconds", 0.0), 60.0, 0.01, "音乐 60 s")
	t.done()


func test_loops_imported(t) -> void:
	var paths: Array[String] = [SfxTable.music_path("music_night")]
	for track in SfxTable.AMBIENCE:
		paths.append(SfxTable.ambience_path(track))
	for path in paths:
		var s := load(path) as AudioStreamWAV
		t.ok(s != null and s.loop_mode == AudioStreamWAV.LOOP_FORWARD, "导入后前向循环：" + path)
	t.done()


func test_synth_roundtrip(t) -> void:
	var b := SfxSynth.buffer(0.1)
	SfxSynth.add_tone(b, 0.0, 0.1, 440.0, SfxSynth.Wave.SQUARE, 0.5)
	SfxSynth.normalize(b, 0.8)
	var peak := 0.0
	for v in b:
		peak = maxf(peak, absf(v))
	t.near(peak, 0.8, 1e-4, "归一到峰值 0.8")
	t.eq(SfxSynth.save(b, TMP_WAV), OK, "写 WAV")
	var h := SfxSynth.read_header(TMP_WAV)
	t.eq(h.get("rate"), SfxSynth.RATE, "读回采样率")
	t.eq(h.get("frames"), b.size(), "读回帧数")
	t.eq(h.get("bits"), 16, "读回 16 位")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_WAV))
	var w := SfxSynth.to_wav(b, true)
	t.eq(w.loop_end, b.size(), "循环素材 loop_end = 帧数")
	t.done()


func test_volume_mapping(t) -> void:
	t.near(AudioDirector.volume_db(100), 0.0, 1e-4, "100 → 0 dB")
	t.near(AudioDirector.volume_db(50), -6.0206, 0.01, "50 → 约 -6 dB")
	t.ok(is_inf(AudioDirector.volume_db(0)), "0 → -inf（所以要改用静音）")
	var s := UISettings.new("")
	s.volume_master = 100
	s.volume_music = 50
	s.volume_sfx = 0
	s.volume_ambience = 25
	AudioDirector.apply_volumes(s)
	var music := AudioServer.get_bus_index("Music")
	var sfx := AudioServer.get_bus_index("SFX")
	var amb := AudioServer.get_bus_index("Ambience")
	t.ok(music > 0 and sfx > 0 and amb > 0, "三条 bus 都在（default_bus_layout.tres）")
	t.near(AudioServer.get_bus_volume_db(0), 0.0, 1e-3, "主音量 100 → 0 dB")
	t.near(AudioServer.get_bus_volume_db(music), -6.0206, 0.01, "音乐 50 → -6 dB")
	t.ok(AudioServer.is_bus_mute(sfx), "音效 0 → bus 静音")
	t.near(AudioServer.get_bus_volume_db(amb), -12.04, 0.02, "环境 25 → -12 dB")
	AudioDirector.apply_volumes(UISettings.new(""))   # 回默认
	t.ok(not AudioServer.is_bus_mute(sfx), "回默认后取消静音")
	t.done()


func test_office_text_complete(t) -> void:
	t.ok(OfficeText.load_file(), "读 data/story/office_text.json")
	var f := FileAccess.open(OfficeText.PATH, FileAccess.READ)
	var d: Dictionary = JSON.parse_string(f.get_as_text())
	for key in d:
		if key == "_doc":
			continue
		var items: Array = d[key] if d[key] is Array else [d[key]]
		for it in items:
			t.ok(it is Dictionary and str(it.get("zh", "")) != "" and str(it.get("en", "")) != "", key + " 有 zh / en")
	t.eq(OfficeText.lines("boss_intro").size(), 3, "老板三句台词")
	for k in ["hint_walk", "hint_desk", "aim_sit", "continue", "speaker_boss", "prompt_sit", "prompt_door", "prompt_m5"]:
		t.ok(d.has(k), "有键 " + k)
	for k in RoomSolids.INTERACT:
		t.ok(d.has(RoomSolids.INTERACT[k][1]), "交互区 %s 的文案键在文件里" % k)
	t.ok(not OfficeText.load_file("res://data/story/__missing__.json"), "缺文件 → false")
	t.eq(OfficeText.text("hint_walk"), "hint_walk", "缺文件时用键名兜底")
	t.eq(OfficeText.lines("boss_intro").size(), 1, "缺文件时台词也兜底（不崩）")
	OfficeText.load_file()
	t.done()


func _header_ok(t, path: String) -> Dictionary:
	var h := SfxSynth.read_header(path)
	t.ok(h.get("ok", false), "WAV 头可读：" + path)
	t.eq(h.get("format"), 1, path + " PCM")
	t.eq(h.get("rate"), 22050, path + " 22050 Hz")
	t.eq(h.get("bits"), 16, path + " 16 位")
	t.eq(h.get("channels"), 1, path + " 单声道")
	return h
