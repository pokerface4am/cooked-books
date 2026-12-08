class_name WalkLights
extends Node3D
## 只在站起来走动（WALK）时亮的补光：天花板顶灯（暖白、低强度）+ 文件柜角落一盏小补光。
## 为什么只在 WALK：坐着 / 坐下推进 / 标题机位的画面是美术定稿（台灯 + 显示器绿光 + 走廊暖光），不能变亮；
## 站起来后视线离开台灯范围，房间几乎全黑（docs/shots/walk_1_door.png 旧图），需要一点环境光才能走。
## OfficeView 在起身开始时 set_on(true)（与 0.4 s 起身同步淡入），回座开始时 set_on(false)，回标题时立即关。
## 熄灭时节点 visible = false：不占 gl_compatibility 每个 mesh 8 盏灯的名额、也不花着色开销。
## 阴影默认关（compatibility 下全向阴影很贵）；shadows 打开可试效果。
## 挂在 World 下（OfficeView._ready 建），坐标是世界坐标。
## 顶灯正上方的日光灯盘（OfficeRoom.lamp_mat）随灯一起发光：emission 强度 = GLOW × level，与灯同一条淡入曲线。

const FADE := 0.4
## [位置, 颜色, 能量, 范围, 衰减]
const CEILING := [Vector3(0.0, 2.45, -1.3), Color(1.0, 0.86, 0.68), 0.55, 7.0, 1.1]
const CABINET := [Vector3(2.65, 1.75, -2.55), Color(0.95, 0.85, 0.7), 0.6, 2.4, 1.2]

const GLOW := 1.6

@export var shadows := false
var glow_mat: StandardMaterial3D   ## 灯盘材质（OfficeView 设）；null 时只管灯

var level := 0.0   ## 0 = 灭，1 = 全亮
var _lights: Array[OmniLight3D] = []
var _energy: Array[float] = []
var _tween: Tween


func _ready() -> void:
	name = "WalkLights"
	for cfg in [CEILING, CABINET]:
		var l := OmniLight3D.new()
		l.name = "Ceiling" if cfg == CEILING else "Cabinet"   # 有名字，诊断打印（capture 的灯光统计）认得出
		l.position = cfg[0]
		l.light_color = cfg[1]
		l.omni_range = cfg[3]
		l.omni_attenuation = cfg[4]
		l.shadow_enabled = shadows
		add_child(l)
		_lights.append(l)
		_energy.append(cfg[2])
	_apply(0.0)


## 淡入 / 淡出（time <= 0 立即）。
func set_on(on: bool, time := FADE) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	var to := 1.0 if on else 0.0
	if time <= 0.0:
		_apply(to)
		return
	_tween = create_tween()
	_tween.tween_method(_apply, level, to, time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func is_lit() -> bool:
	return level > 0.001


func _apply(v: float) -> void:
	level = v
	for i in _lights.size():
		_lights[i].light_energy = _energy[i] * v
		_lights[i].visible = v > 0.001
	if glow_mat != null:
		glow_mat.emission_energy_multiplier = GLOW * v
