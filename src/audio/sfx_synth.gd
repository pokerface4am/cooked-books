class_name SfxSynth
extends RefCounted
## 程序合成音效的小工具箱（tools/gen_sfx.gd 用；运行时不调用）。风格：老电脑蜂鸣 + 纸张。
## 缓冲 = PackedFloat32Array（单声道、RATE 采样率、-1~1）；各 add_* 把一个音「叠加」进缓冲，
## wrap = true 时越过末尾的部分绕回开头（循环素材的无缝接缝靠这个）。
## 输出：to_wav → AudioStreamWAV（16 位 PCM 小端）→ save_to_wav。
## 噪声用固定种子的 RandomNumberGenerator，重新生成结果逐字节相同（方便 git diff 判断有没有真改）。

const RATE := 22050

enum Wave { SQUARE, TRIANGLE, SAW, SINE }

static var _rng := RandomNumberGenerator.new()


static func reseed(s: int) -> void:
	_rng.seed = s


static func buffer(sec: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(maxi(1, int(round(sec * RATE))))
	return b


## 单个周期波形的值（phase 0~1）。duty 只对方波有效。
static func osc(wave: Wave, phase: float, duty := 0.5) -> float:
	var p := phase - floorf(phase)
	match wave:
		Wave.SQUARE:
			return 1.0 if p < duty else -1.0
		Wave.TRIANGLE:
			return 4.0 * absf(p - 0.5) - 1.0
		Wave.SAW:
			return 2.0 * p - 1.0
	return sin(TAU * p)


## 包络：attack 秒线性升到 1，之后按 decay 秒的时间常数指数衰减；最后 5 ms 线性收到 0 防爆音。
static func env(t: float, dur: float, attack: float, decay: float) -> float:
	if t < 0.0 or t >= dur:
		return 0.0
	var a := t / attack if attack > 0.0 and t < attack else 1.0
	var d := exp(-(t - attack) / decay) if decay > 0.0 and t > attack else 1.0
	var tail := clampf((dur - t) / 0.005, 0.0, 1.0)
	return a * d * tail


## 叠加一个音：频率从 f0 线性滑到 f1（f1 <= 0 = 不滑），可选颤音（vib_hz / vib_depth 是频率比例）。
## lp：一阶低通系数（0~1，1 = 不滤），用来把方波磨圆一点。
static func add_tone(b: PackedFloat32Array, start: float, dur: float, f0: float, wave: Wave, amp: float,
		attack := 0.004, decay := 0.1, f1 := -1.0, lp := 1.0, vib := Vector2.ZERO, wrap := false) -> void:
	var n := int(dur * RATE)
	var s0 := int(start * RATE)
	var phase := 0.0
	var y := 0.0
	for i in n:
		var t := float(i) / RATE
		var f := f0 if f1 <= 0.0 else lerpf(f0, f1, t / dur)
		if vib.x > 0.0:
			f *= 1.0 + vib.y * sin(TAU * vib.x * t)
		phase += f / RATE
		y += lp * (osc(wave, phase) - y)
		_mix(b, s0 + i, y * amp * env(t, dur, attack, decay), wrap)


## 叠加一段噪声：lp 越小越闷（一阶低通），hp > 0 时再减掉一份更闷的低通（粗略高通，纸张「沙」声）。
static func add_noise(b: PackedFloat32Array, start: float, dur: float, amp: float, attack := 0.002,
		decay := 0.05, lp := 1.0, hp := 0.0, wrap := false) -> void:
	var n := int(dur * RATE)
	var s0 := int(start * RATE)
	var y := 0.0
	var low := 0.0
	for i in n:
		var t := float(i) / RATE
		y += lp * (_rng.randf_range(-1.0, 1.0) - y)
		low += hp * (y - low)
		var v := y - low if hp > 0.0 else y
		_mix(b, s0 + i, v * amp * env(t, dur, attack, decay), wrap)


## 和弦 / 琶音：freqs 每个音相隔 gap 秒依次叠加。
static func add_seq(b: PackedFloat32Array, start: float, freqs: Array, gap: float, dur: float, wave: Wave,
		amp: float, decay := 0.1) -> void:
	for k in freqs.size():
		add_tone(b, start + gap * k, dur, freqs[k], wave, amp, 0.004, decay, -1.0, 0.5)


static func _mix(b: PackedFloat32Array, i: int, v: float, wrap: bool) -> void:
	if wrap:
		i = posmod(i, b.size())
	elif i < 0 or i >= b.size():
		return
	b[i] += v


## 峰值归一到 peak（静音缓冲不动）。
static func normalize(b: PackedFloat32Array, peak: float) -> void:
	var m := 0.0
	for v in b:
		m = maxf(m, absf(v))
	if m < 1e-6:
		return
	var k := peak / m
	for i in b.size():
		b[i] *= k


## 一阶低通整段缓冲（循环素材用：先跑一遍预热滤波器状态，第二遍才写，接缝处不跳）。
static func lowpass_loop(b: PackedFloat32Array, k: float) -> void:
	var y := 0.0
	for i in b.size():
		y += k * (b[i] - y)
	for i in b.size():
		y += k * (b[i] - y)
		b[i] = y


## 16 位 PCM 小端单声道；loop = true 时整段前向循环（loop_end = 帧数）。
static func to_wav(b: PackedFloat32Array, loop := false) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(b.size() * 2)
	for i in b.size():
		bytes.encode_s16(i * 2, int(clampf(b[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = b.size()
	return w


static func save(b: PackedFloat32Array, path: String, loop := false) -> Error:
	return to_wav(b, loop).save_to_wav(path)


## 读 WAV 文件头（RIFF / fmt / data 块）：{ok, rate, channels, bits, format, frames, seconds}。测试用。
static func read_header(path: String) -> Dictionary:
	var out := {"ok": false}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	if f.get_buffer(4).get_string_from_ascii() != "RIFF":
		return out
	f.get_32()
	if f.get_buffer(4).get_string_from_ascii() != "WAVE":
		return out
	while f.get_position() + 8 <= f.get_length():
		var id := f.get_buffer(4).get_string_from_ascii()
		var size := f.get_32()
		var next := f.get_position() + size + (size & 1)
		if id == "fmt ":
			out["format"] = f.get_16()
			out["channels"] = f.get_16()
			out["rate"] = f.get_32()
			f.get_32()
			f.get_16()
			out["bits"] = f.get_16()
		elif id == "data":
			var frame := maxi(1, int(out.get("channels", 1)) * int(out.get("bits", 16)) / 8)
			out["frames"] = size / frame
			out["seconds"] = float(out["frames"]) / maxf(1.0, float(out.get("rate", 1)))
			out["ok"] = out.has("rate")
			return out
		f.seek(next)
	return out
