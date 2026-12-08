extends SceneTree
## 合成全部音效 / 环境音 / 音乐（无头）：tools\gen_sfx.cmd（= godot --headless -s res://tools/gen_sfx.gd）
## 输出 assets/audio/sfx/*.wav 与 assets/audio/{ambience_*,music_night}.wav：22050 Hz、16 位、单声道。
## 风格「老电脑蜂鸣 + 纸张」：方波 / 三角波 + 包络 + 一阶滤波噪声（SfxSynth）。短音效 ≤ 0.4 s（审计铃 1 s）。
## 固定随机种子：重跑结果逐字节相同。id 与文件名的对应在 SfxTable（运行时同一张表）。
## 生成后要跑一次 --import（tools\test.cmd 第一步就会）才能被游戏 load。

const S := preload("res://src/audio/sfx_synth.gd")
const SQ := S.Wave.SQUARE
const TRI := S.Wave.TRIANGLE
const SAW := S.Wave.SAW
const SIN := S.Wave.SINE

const BPM := 72.0
const MUSIC_BEATS := 72   ## 72 拍 @ 72 BPM = 60 s 整
## 小调四和弦（每个和弦 6 拍 = 5 s，循环 3 遍）：Am7 – Fmaj7 – Cmaj7 – G6。[低音根音, 和弦音]，Hz。
const CHORDS := [
	[110.0, [220.0, 261.63, 329.63, 392.0]],
	[87.31, [174.61, 220.0, 261.63, 329.63]],
	[130.81, [261.63, 329.63, 392.0, 493.88]],
	[98.0, [196.0, 246.94, 293.66, 329.63]],
]


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SfxTable.SFX_DIR))
	var n := 0
	for id in SfxTable.all_sfx_ids():
		var paths := SfxTable.sfx_paths(id)
		for k in paths.size():
			S.reseed(hash(id) + k)
			_write(_sfx(id, k), paths[k], false)
			n += 1
	S.reseed(7)
	_write(_ambience_office(), SfxTable.ambience_path("ambience_office"), true)
	S.reseed(8)
	_write(_ambience_hall(), SfxTable.ambience_path("ambience_hall"), true)
	S.reseed(9)
	_write(_music_night(), SfxTable.music_path("music_night"), true)
	print("gen_sfx：%d 个音效 + 3 条循环素材" % n)
	quit(0)


func _write(b: PackedFloat32Array, res_path: String, loop: bool) -> void:
	var err := S.save(b, ProjectSettings.globalize_path(res_path), loop)
	print("  %-44s %.2f s  %s" % [res_path, float(b.size()) / S.RATE, error_string(err)])
	if err != OK:
		push_error("gen_sfx：写入失败 " + res_path)


# ======================== 短音效 ========================

## id 的第 k 个变体：2D 界面 / 牌局音效或房间音效，最后归一到同一峰值（各自响度由 AudioDirector.GAIN_DB 调）。
func _sfx(id: String, k: int) -> PackedFloat32Array:
	var b := _ui_sfx(id) if SfxTable.UI_IDS.has(id) else _room_sfx(id, k)
	S.normalize(b, 0.85)
	return b


## 2D 界面 / 牌局音效（SfxTable.UI_IDS）。每个分支：建缓冲 → 叠加。
func _ui_sfx(id: String) -> PackedFloat32Array:
	var b := S.buffer(0.05)
	match id:
		"ui_click":
			b = S.buffer(0.06)
			S.add_tone(b, 0.0, 0.04, 1250.0, SQ, 0.5, 0.001, 0.012, -1.0, 0.6)
			S.add_noise(b, 0.0, 0.015, 0.3, 0.0005, 0.004, 0.9)
		"ui_back":
			b = S.buffer(0.1)
			S.add_tone(b, 0.0, 0.09, 900.0, SQ, 0.5, 0.002, 0.04, 560.0, 0.5)
		"card_place":
			b = _slap(0.12, 1.0)
		"card_take":
			b = S.buffer(0.16)
			S.add_noise(b, 0.0, 0.14, 0.8, 0.03, 0.04, 0.7, 0.25)
			S.add_tone(b, 0.02, 0.05, 700.0, SQ, 0.12, 0.002, 0.02, 900.0, 0.4)
		"card_cover":
			b = _slap(0.24, 1.0)
			var c := _slap(0.12, 0.8)
			var off := int(0.09 * S.RATE)
			for i in c.size():
				b[off + i] += c[i]
		"recalc_tick":
			b = S.buffer(0.06)
			S.add_tone(b, 0.0, 0.05, 880.0, SQ, 0.6, 0.001, 0.018, -1.0, 0.45)
		"recalc_done":
			b = S.buffer(0.32)
			S.add_tone(b, 0.0, 0.3, 659.25, SQ, 0.4, 0.003, 0.12, -1.0, 0.35)
			S.add_tone(b, 0.0, 0.3, 987.77, SQ, 0.3, 0.003, 0.12, -1.0, 0.35)
		"season_pass":
			b = S.buffer(0.36)
			S.add_seq(b, 0.0, [523.25, 659.25, 783.99], 0.08, 0.18, SQ, 0.5, 0.07)
		"audit_bell":
			b = _bell()
		"susp_warn":
			b = S.buffer(0.34)
			for t0 in [0.0, 0.16]:
				S.add_tone(b, t0, 0.13, 165.0, SQ, 0.7, 0.004, 0.08, 150.0, 0.25)
				S.add_tone(b, t0, 0.13, 82.5, TRI, 0.5, 0.004, 0.08)
		"shop_pick":
			b = S.buffer(0.16)
			S.add_seq(b, 0.0, [987.77, 1318.5], 0.05, 0.09, SQ, 0.45, 0.04)
		"bust":
			b = S.buffer(0.4)
			S.add_seq(b, 0.0, [440.0, 369.99, 311.13, 220.0], 0.085, 0.13, SQ, 0.5, 0.06)
		"win":
			b = S.buffer(0.4)
			S.add_seq(b, 0.0, [523.25, 659.25, 783.99, 1046.5, 1318.5], 0.062, 0.13, SQ, 0.45, 0.06)
		_:
			push_error("gen_sfx：没有 %s 的配方" % id)
	return b


func _room_sfx(id: String, k: int) -> PackedFloat32Array:
	var b: PackedFloat32Array
	match id:
		"door_open":
			b = S.buffer(0.4)
			S.add_noise(b, 0.0, 0.38, 0.5, 0.06, 0.15, 0.12)
			S.add_tone(b, 0.0, 0.36, 95.0, TRI, 0.6, 0.03, 0.15, 70.0)
			S.add_tone(b, 0.05, 0.25, 520.0, TRI, 0.12, 0.05, 0.1, 640.0, 1.0, Vector2(23.0, 0.04))
		"door_close":
			b = S.buffer(0.32)
			S.add_tone(b, 0.0, 0.3, 75.0, TRI, 0.9, 0.002, 0.07, 55.0)
			S.add_noise(b, 0.0, 0.2, 0.6, 0.001, 0.03, 0.2)
			S.add_noise(b, 0.07, 0.03, 0.3, 0.0005, 0.006, 0.9, 0.3)
		"footstep":
			b = S.buffer(0.12)
			var lp: float = [0.22, 0.28, 0.18, 0.25][k % 4]
			S.add_noise(b, 0.0, 0.1, 0.7, 0.003, 0.022 + 0.004 * k, lp)
			S.add_tone(b, 0.0, 0.07, 95.0 + 8.0 * k, TRI, 0.45, 0.002, 0.02)
		"chair":
			b = S.buffer(0.38)
			S.add_tone(b, 0.0, 0.36, 190.0, TRI, 0.6, 0.04, 0.14, 150.0, 1.0, Vector2(31.0, 0.06))
			S.add_noise(b, 0.0, 0.3, 0.3, 0.03, 0.1, 0.3)
		"print":
			b = S.buffer(0.4)
			S.add_tone(b, 0.0, 0.4, 118.0, SAW, 0.5, 0.01, 0.4, -1.0, 0.35)
			S.add_noise(b, 0.0, 0.4, 0.35, 0.01, 0.4, 0.6, 0.2)
			for i in 6:
				S.add_noise(b, 0.03 + i * 0.06, 0.02, 0.4, 0.0005, 0.006, 0.8)
		_:
			push_error("gen_sfx：没有 %s 的配方" % id)
			b = S.buffer(0.05)
	return b


## 纸牌拍在桌上：一小段闷噪声「啪」+ 低频木头感。
func _slap(sec: float, amp: float) -> PackedFloat32Array:
	var b := S.buffer(sec)
	S.add_noise(b, 0.0, 0.07, amp, 0.0008, 0.014, 0.55)
	S.add_noise(b, 0.0, 0.04, amp * 0.4, 0.0005, 0.006, 0.9, 0.4)
	S.add_tone(b, 0.0, 0.05, 150.0, TRI, amp * 0.35, 0.001, 0.015)
	return b


## 审计铃：非谐泛音的正弦 + 一点方波「叮」，1 s 衰减。
func _bell() -> PackedFloat32Array:
	var b := S.buffer(1.0)
	for p in [[1.0, 0.5, 0.35], [2.76, 0.25, 0.2], [5.4, 0.12, 0.1], [8.93, 0.06, 0.06]]:
		S.add_tone(b, 0.0, 1.0, 880.0 * p[0], SIN, p[1], 0.002, p[2])
	S.add_tone(b, 0.0, 0.06, 1760.0, SQ, 0.08, 0.001, 0.02, -1.0, 0.5)
	return b


# ======================== 循环素材（wrap 叠加，首尾无缝） ========================

## 办公室：粉红噪声低通「空调」+ 50 Hz 微弱嗡声 + 每秒一次很轻的钟摆「嗒」（滴 / 答 交替）。20 s。
func _ambience_office() -> PackedFloat32Array:
	var b := S.buffer(20.0)
	S.add_noise(b, 0.0, 20.0, 1.0, 0.0, 0.0, 1.0, 0.0, true)
	S.lowpass_loop(b, 0.06)
	S.lowpass_loop(b, 0.12)
	S.normalize(b, 0.22)
	S.add_tone(b, 0.0, 20.0, 50.0, SIN, 0.03, 0.0, 0.0, -1.0, 1.0, Vector2.ZERO, true)
	for i in 20:
		var f := 2100.0 if i % 2 == 0 else 1750.0
		S.add_tone(b, i, 0.025, f, TRI, 0.05, 0.0005, 0.006, -1.0, 0.6, Vector2.ZERO, true)
		S.add_noise(b, i, 0.012, 0.03, 0.0005, 0.003, 0.9, 0.5, true)
	return b


## 走廊远处车流：更闷的噪声 + 三次缓慢起落（车开过），20 s。
func _ambience_hall() -> PackedFloat32Array:
	var b := S.buffer(20.0)
	S.add_noise(b, 0.0, 20.0, 1.0, 0.0, 0.0, 1.0, 0.0, true)
	S.lowpass_loop(b, 0.02)
	S.lowpass_loop(b, 0.05)
	S.normalize(b, 1.0)
	for i in b.size():
		var t := float(i) / S.RATE
		var g := 0.25
		for c in [3.0, 9.5, 15.5]:
			var d := absf(t - c)
			d = minf(d, 20.0 - d)
			g += 0.75 * exp(-d * d / 2.2)
		b[i] *= g
	S.normalize(b, 0.3)
	return b


## 「lo-fi 办公夜」：72 BPM，A 小调四和弦（每和弦 6 拍），三角波低音 + 方波和弦垫（低通、轻颤音）
## + 三角波琶音 + 很轻的鼓 + 唱片噼啪。72 拍 = 60 s 整，叠加时绕回开头，循环点无缝。
func _music_night() -> PackedFloat32Array:
	var beat := 60.0 / BPM
	var b := S.buffer(MUSIC_BEATS * beat)
	for slot in MUSIC_BEATS / 6:
		var ch: Array = CHORDS[slot % CHORDS.size()]
		var t0 := slot * 6 * beat
		for f in ch[1]:
			S.add_tone(b, t0, 6.4 * beat, f, SQ, 0.05, 0.9, 6.0, -1.0, 0.05, Vector2(4.5, 0.003), true)
		_bass(b, t0, beat, ch[0])
		_arp(b, t0, beat, ch[1], slot)
	_drums(b, beat)
	var crackle := RandomNumberGenerator.new()
	crackle.seed = 99
	for i in 90:
		S.add_noise(b, crackle.randf() * MUSIC_BEATS * beat, 0.004, 0.08, 0.0002, 0.001, 0.9, 0.5, true)
	S.lowpass_loop(b, 0.55)
	S.normalize(b, 0.6)
	return b


func _bass(b: PackedFloat32Array, t0: float, beat: float, root: float) -> void:
	for n in [[0.0, 1.3, 1.0], [2.5, 0.45, 1.0], [3.0, 1.3, 1.0], [5.0, 0.8, 1.5]]:
		S.add_tone(b, t0 + n[0] * beat, n[1] * beat, root * n[2], TRI, 0.32, 0.01, 0.5, -1.0, 1.0, Vector2.ZERO, true)


func _arp(b: PackedFloat32Array, t0: float, beat: float, notes: Array, slot: int) -> void:
	var order := [0, 2, 1, 3, 2, 1] if slot % 2 == 0 else [3, 1, 2, 0, 1, 2]
	for i in 12:
		if i % 4 == 3:
			continue
		var f: float = notes[order[i % order.size()]] * 2.0
		S.add_tone(b, t0 + i * 0.5 * beat, 0.45 * beat, f, TRI, 0.05, 0.004, 0.18, -1.0, 1.0, Vector2.ZERO, true)


func _drums(b: PackedFloat32Array, beat: float) -> void:
	for i in MUSIC_BEATS:
		var t := i * beat
		if i % 2 == 0:
			S.add_tone(b, t, 0.16, 70.0, TRI, 0.4, 0.002, 0.06, 42.0, 1.0, Vector2.ZERO, true)
		else:
			S.add_noise(b, t, 0.12, 0.12, 0.002, 0.04, 0.35, 0.0, true)
		S.add_noise(b, t + 0.5 * beat, 0.04, 0.04, 0.001, 0.01, 0.9, 0.5, true)
