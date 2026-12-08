class_name AudioDirector
extends Node
## 全局声音调度（game_root.tscn 的 Audio 节点，process_mode = ALWAYS：暂停菜单里的按钮音照样播，音乐 / 环境音不断）。
## bus（default_bus_layout.tres）：Master ← Music / SFX / Ambience；音量由 apply_volumes(UISettings) 设
## （0~100 → linear_to_db；0 = 静音 bus，因为 linear_to_db(0) = -inf）。GameRoot 在启动与 settings_changed 时调。
##
## 接口：
##   play(id)            2D 音效（SFX bus），POOL_SIZE 个 AudioStreamPlayer 轮转，全忙时抢最早的那个；音高随机 ±3%。
##                       recalc_tick 特殊：连续的滴答按格序每次 +2% 音高（SfxTable.TICK_STEP），停顿 TICK_RESET 秒
##                       或 recalc_done 后从头算。
##   play_3d(id, pos)    房间里的音效（脚步 / 开关门 / 椅子），AudioStreamPlayer3D 池挂在 World 下（attach_world）；
##                       没挂 World 时退化成 play(id)。
##   ambience(on)        办公室环境音（2D，Ambience bus）+ 走廊车流（3D，放在门外走廊），淡入淡出 AMB_FADE 秒。
##   music(track)        切音乐（Music bus），新旧两条交叉淡入淡出 FADE_TIME 秒；"" = 淡出停掉。
##   暂停（树暂停）时音乐压低 PAUSE_DUCK_DB（不停）。
## 无头测试：AudioServer 是 Dummy 驱动，play() 不报错但 playing 可能立刻变 false，所以断言看自己的计数：
##   play_count / last_played / counts[id]（每次请求都记，不管文件在不在）。
## 缺文件：ResourceLoader.exists 不过就 push_warning 一次、缓存为 null，之后静默跳过，不崩。

const POOL_SIZE := 8
const POOL_3D := 6
const PITCH_JITTER := 0.03
const FADE_TIME := 1.5
const AMB_FADE := 1.0
const PAUSE_DUCK_DB := -6.0
const DUCK_RATE := 24.0      ## dB / 秒，压低与恢复的速度
const TICK_RESET := 0.5
const TICK_MAX := 30
const SILENT_DB := -80.0
const HALL_POS := Vector3(-2.3, 1.6, -5.0)
const BUS_SETTINGS := {"Master": "volume_master", "Music": "volume_music", "SFX": "volume_sfx",
	"Ambience": "volume_ambience"}
## 各音效的增益（dB）：合成时都归一到同一峰值，方波类听感偏响，这里压一压。
const GAIN_DB := {"ui_click": -9.0, "ui_back": -9.0, "recalc_tick": -11.0, "recalc_done": -7.0,
	"shop_pick": -7.0, "season_pass": -5.0, "bust": -4.0, "win": -4.0, "susp_warn": -4.0,
	"footstep": -4.0, "chair": -3.0, "audit_bell": -3.0}

var play_count := 0
var last_played := ""
var counts := {}          ## id → 请求次数
var music_id := ""
var ambience_on := false

var _pool: Array[AudioStreamPlayer] = []
var _next := 0
var _pool3d: Array[AudioStreamPlayer3D] = []
var _next3d := 0
var _streams := {}        ## 路径 → AudioStream（缺文件为 null）
var _music: Array[AudioStreamPlayer] = []
var _music_gain: Array[float] = [0.0, 0.0]
var _music_tw: Array[Tween] = [null, null]
var _music_cur := 0
var _amb: AudioStreamPlayer
var _hall: AudioStreamPlayer3D
var _amb_gain := 0.0
var _amb_tw: Tween
var _duck := 0.0
var _tick_n := 0
var _tick_t := -1000.0   # 上一声滴答的游戏时钟（秒）
## 游戏时钟：_process 累加 delta（不用 Time.get_ticks_msec：Movie Maker 录制时实时时钟比画面走得快，滴答会全部断开、音高不再逐格上升）。
var _clock := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in POOL_SIZE:
		_pool.append(_add_player("Sfx%d" % i, &"SFX"))
	for i in 2:
		_music.append(_add_player("Music%d" % i, &"Music"))
	_amb = _add_player("Ambience", &"Ambience")


## 退出时先停掉所有播放器并放开音频资源：否则 AudioServer 手里还挂着循环音乐的播放实例，退出时报泄漏。
func _exit_tree() -> void:
	var all: Array[Node] = []
	all.append_array(_pool)
	all.append_array(_pool3d)
	all.append_array(_music)
	all.append_array([_amb, _hall])
	for p in all:
		if p != null and is_instance_valid(p):
			p.call("stop")
			p.set("stream", null)
	_streams.clear()


func _add_player(n: String, bus: StringName) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = n
	p.bus = bus
	p.volume_db = SILENT_DB if bus != &"SFX" else 0.0
	add_child(p)
	return p


## 把 3D 播放器池与走廊环境音挂到 world（OfficeView 的 World SubViewport）下；重复调用无效。
## 相机在这个 SubViewport 里，而 SubViewport 默认不当 3D 听者（AudioStreamPlayer3D 只认 audio_listener_enable_3d
## 的视口里的相机），不打开的话 3D 声音全哑。
func attach_world(world: Node) -> void:
	if world == null or not _pool3d.is_empty():
		return
	if world is Viewport:
		(world as Viewport).audio_listener_enable_3d = true
	for i in POOL_3D:
		var p := _make_3d("Sfx3d%d" % i, &"SFX", 2.5)
		world.add_child(p)
		_pool3d.append(p)
	_hall = _make_3d("HallAmbience", &"Ambience", 3.0)
	world.add_child(_hall)
	_hall.position = HALL_POS


func _make_3d(n: String, bus: StringName, unit: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.name = n
	p.bus = bus
	p.unit_size = unit
	p.max_db = 0.0
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	return p


# ======================== 音效 ========================

func play(id: String) -> void:
	var s := _sfx_stream(id)
	if s == null:
		return
	var p := _pool[_take(_pool.size(), func(i: int) -> bool: return _pool[i].playing, true)]
	p.stream = s
	p.pitch_scale = _pitch(id)
	p.volume_db = GAIN_DB.get(id, 0.0)
	p.play()


func play_3d(id: String, pos: Vector3) -> void:
	if _pool3d.is_empty():
		play(id)
		return
	var s := _sfx_stream(id)
	if s == null:
		return
	var p := _pool3d[_take(_pool3d.size(), func(i: int) -> bool: return _pool3d[i].playing, false)]
	p.stream = s
	p.pitch_scale = _pitch(id)
	p.volume_db = GAIN_DB.get(id, 0.0)
	if p.is_inside_tree():
		p.global_position = pos
	p.play()


## 记一次请求并取 id 的音频（有变体时随机挑一个）；未知 id / 缺文件返回 null。
func _sfx_stream(id: String) -> AudioStream:
	play_count += 1
	last_played = id
	counts[id] = int(counts.get(id, 0)) + 1
	var paths := SfxTable.sfx_paths(id)
	if paths.is_empty():
		push_warning("AudioDirector：未知音效 id " + id)
		return null
	return _load(paths[randi() % paths.size()], false)


## 池里挑一个空闲的（从轮转位置开始找）；全忙时用轮转位置（最早开始的那个）。
func _take(n: int, busy: Callable, flat: bool) -> int:
	var start := _next if flat else _next3d
	var pick := start
	for k in n:
		var i := (start + k) % n
		if not busy.call(i):
			pick = i
			break
	if flat:
		_next = (pick + 1) % n
	else:
		_next3d = (pick + 1) % n
	return pick


func _pitch(id: String) -> float:
	if id == "recalc_done":
		_tick_n = 0
	if id != "recalc_tick":
		return 1.0 + randf_range(-PITCH_JITTER, PITCH_JITTER)
	if _clock - _tick_t > TICK_RESET:
		_tick_n = 0
	_tick_t = _clock
	var k := pow(1.0 + SfxTable.TICK_STEP, mini(_tick_n, TICK_MAX))
	_tick_n += 1
	return k


## 当前 recalc_tick 的格序（测试用）。
func tick_index() -> int:
	return _tick_n


# ======================== 环境音 / 音乐 ========================

func ambience(on: bool) -> void:
	if on == ambience_on:
		return
	ambience_on = on
	if on:
		for pair in [[_amb, "ambience_office"], [_hall, "ambience_hall"]]:
			var p: Node = pair[0]
			var s := _load(SfxTable.ambience_path(pair[1]), true)
			if p != null and s != null:
				p.set("stream", s)
				p.call("play")
	_amb_tw = _fade(_amb_tw, _amb_gain, 1.0 if on else 0.0, AMB_FADE, func(g: float) -> void: _amb_gain = g)
	if not on:
		_amb_tw.finished.connect(_stop_ambience)


func _stop_ambience() -> void:
	_amb.stop()
	if _hall != null:
		_hall.stop()


func music(track: String) -> void:
	if track == music_id:
		return
	music_id = track
	_fade_music(_music_cur, 0.0)
	if track == "":
		return
	var s := _load(SfxTable.music_path(track), true)
	if s == null:
		return
	_music_cur = 1 - _music_cur
	_music[_music_cur].stream = s
	_music_gain[_music_cur] = 0.0
	_music[_music_cur].play()
	_fade_music(_music_cur, 1.0)


func _fade_music(i: int, to: float) -> void:
	_music_tw[i] = _fade(_music_tw[i], _music_gain[i], to, FADE_TIME, func(g: float) -> void: _music_gain[i] = g)
	if to <= 0.0:
		_music_tw[i].finished.connect(_music[i].stop)


func _fade(old: Tween, from: float, to: float, time: float, setter: Callable) -> Tween:
	if old != null and old.is_valid():
		old.kill()
	var tw := create_tween()
	tw.tween_method(setter, from, to, time)
	return tw


## 音乐 / 环境音的实际音量 = 淡入淡出增益（线性）+ 暂停压低（dB）。每帧算（暂停时也跑）。
func _process(delta: float) -> void:
	_clock += delta
	var want := PAUSE_DUCK_DB if get_tree().paused else 0.0
	_duck = move_toward(_duck, want, DUCK_RATE * delta)
	for i in _music.size():
		_music[i].volume_db = _gain_db(_music_gain[i]) + _duck
	_amb.volume_db = _gain_db(_amb_gain)
	if _hall != null:
		_hall.volume_db = _gain_db(_amb_gain)


func music_duck_db() -> float:
	return _duck


static func _gain_db(g: float) -> float:
	return SILENT_DB if g <= 0.0001 else maxf(SILENT_DB, linear_to_db(g))


## 读音频（缓存）；缺文件只警告一次。loop = true 时确保整段前向循环（导入设置漏了也兜得住）。
func _load(path: String, loop: bool) -> AudioStream:
	if _streams.has(path):
		return _streams[path]
	var s: AudioStream = null
	if path != "" and ResourceLoader.exists(path):
		s = load(path) as AudioStream
	if s == null:
		push_warning("AudioDirector：缺音频文件 %s（跳过，不播）" % path)
	elif loop and s is AudioStreamWAV and (s as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_DISABLED:
		var w := (s as AudioStreamWAV).duplicate() as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * w.mix_rate)
		s = w
	_streams[path] = s
	return s


# ======================== 音量（静态：无节点也能调） ========================

## 设置里的四条音量应用到 bus：0 → 静音；其余 linear_to_db(v / 100)。
static func apply_volumes(settings: UISettings) -> void:
	if settings == null:
		return
	for bus in BUS_SETTINGS:
		set_bus_volume(bus, int(settings.get(BUS_SETTINGS[bus])))


static func set_bus_volume(bus: String, v: int) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i < 0:
		push_warning("AudioDirector：没有 bus " + bus)
		return
	var mute := v <= 0
	AudioServer.set_bus_mute(i, mute)
	if not mute:
		AudioServer.set_bus_volume_db(i, volume_db(v))


## 0~100 → dB（100 → 0，50 → 约 -6.02）；0 返回 -inf（调用方改用静音）。
static func volume_db(v: int) -> float:
	return linear_to_db(clampf(v / 100.0, 0.0, 1.0))


## 防御式连接：obj 有信号 sig 才连；信号参数比 target 要的多时把多余的尾参数丢掉（unbind）。连上返回 true。
## 用于另一模块提供的可选接口（GameController.sfx / language_changed），接口不在时什么都不做。
static func connect_loose(obj: Object, sig: String, target: Callable, want_args: int) -> bool:
	if obj == null or not obj.has_signal(sig):
		return false
	var n := want_args
	for d in obj.get_signal_list():
		if d["name"] == sig:
			n = (d["args"] as Array).size()
	if n < want_args:
		push_warning("AudioDirector：信号 %s 只有 %d 个参数，需要 %d 个，不连接" % [sig, n, want_args])
		return false
	var c := target.unbind(n - want_args) if n > want_args else target
	obj.connect(sig, c)
	return true
