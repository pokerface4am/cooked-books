class_name UISettings
extends RefCounted
## 玩家设置（ConfigFile，默认 user://settings.cfg）。全游戏唯一的设置存储，由 GameController 加载；
## 标题 / 暂停菜单共用的设置面板（src/shell/settings_panel.gd）经 GameController 改并存盘。
##   display/fullscreen     全屏，默认关（Shell 用 DisplayServer.window_set_mode 应用；F11 / Alt+Enter 也切它）
##   display/vsync          垂直同步，默认开
##   display/scanlines      扫描线（CRT 叠层），默认关（坐下后 2D 是非整数倍缩放，扫描线容易显得不均匀，让玩家自己开）
##   display/lowres         低清模式（3D 办公室 480×270 + nearest + 原强度抖动），默认关；GameRoot 读
##   audio/master|music|sfx|ambience  音量 0~100，默认 100 / 70 / 100 / 100（目前只有主音量真的应用，其余三条 bus M4 才建）
##   controls/mouse_sensitivity       鼠标灵敏度倍数（0.2~3.0，默认 1.0）；GameRoot 映射到 OfficeView.sensitivity
##   general/language       界面语言 "zh" / "en"（M4a 起运行时生效：GameController.set_language）
##   gameplay/fast_recalc   快速重算（RecalcAnimator.fast），默认关
##   guide/done             首局引导已完成（M7），默认 false；三条提示都出过或玩家过季即置 true。设置面板「重新显示新手提示」= 置回 false
##   guide/seen             已出过几条引导提示（0~3），读档继续的局不重复已出过的那几条；置回 false 时清零
##                          First-run guide (M7): done flag + how many of the three tips were shown (no repeats after a reload).
##   stats/last_result      上一局成绩 {season: 季下标, won: bool, difficulty: id, seed: int}，开局界面显示；
##                          没有 / 形状不对 = {}（结算时由控制器写入）
## 读失败（文件不存在 / 损坏）一律用默认值；手改坏的单项回默认、越界的数值夹紧；写失败只 push_warning，不影响游戏。

const DEFAULT_PATH := "user://settings.cfg"
const SEC_DISPLAY := "display"
const SEC_AUDIO := "audio"
const SEC_CONTROLS := "controls"
const SEC_GENERAL := "general"
const SEC_GAMEPLAY := "gameplay"
const SEC_STATS := "stats"
const SEC_GUIDE := "guide"
const KEY_FULLSCREEN := "fullscreen"
const KEY_VSYNC := "vsync"
const KEY_SCANLINES := "scanlines"
const KEY_LOWRES := "lowres"
const KEY_SENSITIVITY := "mouse_sensitivity"
const KEY_LANGUAGE := "language"
const KEY_FAST := "fast_recalc"
const KEY_LAST := "last_result"
const KEY_GUIDE_DONE := "done"
const KEY_GUIDE_SEEN := "seen"
const GUIDE_TIPS := 3   ## 引导提示条数（GuideFlow.TIPS 的长度）/ number of guide tips
## 四条音量：字段名 = 文件里的键名（section audio）
const VOLUME_KEYS: Array[String] = ["volume_master", "volume_music", "volume_sfx", "volume_ambience"]
const VOLUME_DEFAULTS := {"volume_master": 100, "volume_music": 70, "volume_sfx": 100, "volume_ambience": 100}
const SENS_MIN := 0.2
const SENS_MAX := 3.0
const LANGUAGES: Array[String] = ["zh", "en"]

var path: String
var fullscreen := false
var vsync := true
var scanlines := false
var lowres := false
var volume_master := 100
var volume_music := 70
var volume_sfx := 100
var volume_ambience := 100
var mouse_sensitivity := 1.0
var language := default_language()
var fast_recalc := false
var last_result := {}
var guide_done := false
var guide_seen := 0


func _init(p_path: String = DEFAULT_PATH) -> void:
	path = p_path


## 从 path 读；文件不存在时保持默认值并返回 true；损坏时返回 false（值保持默认）。
func load_file() -> bool:
	if path == "" or not FileAccess.file_exists(path):
		return true
	var cf := ConfigFile.new()
	var err := cf.load(path)
	if err != OK:
		push_warning("UISettings：读取 %s 失败（%s），用默认设置" % [path, error_string(err)])
		return false
	fullscreen = _as_bool(cf.get_value(SEC_DISPLAY, KEY_FULLSCREEN, false), false)
	vsync = _as_bool(cf.get_value(SEC_DISPLAY, KEY_VSYNC, true), true)
	scanlines = _as_bool(cf.get_value(SEC_DISPLAY, KEY_SCANLINES, false), false)
	lowres = _as_bool(cf.get_value(SEC_DISPLAY, KEY_LOWRES, false), false)
	for k in VOLUME_KEYS:
		var d: int = VOLUME_DEFAULTS[k]
		set(k, _as_int(cf.get_value(SEC_AUDIO, k, d), d, 0, 100))
	mouse_sensitivity = _as_float(cf.get_value(SEC_CONTROLS, KEY_SENSITIVITY, 1.0), 1.0, SENS_MIN, SENS_MAX)
	var lang: Variant = cf.get_value(SEC_GENERAL, KEY_LANGUAGE, default_language())
	language = lang if lang is String and LANGUAGES.has(lang) else default_language()
	fast_recalc = _as_bool(cf.get_value(SEC_GAMEPLAY, KEY_FAST, false), false)
	last_result = as_result(cf.get_value(SEC_STATS, KEY_LAST, {}))
	guide_done = _as_bool(cf.get_value(SEC_GUIDE, KEY_GUIDE_DONE, false), false)
	guide_seen = _as_int(cf.get_value(SEC_GUIDE, KEY_GUIDE_SEEN, 0), 0, 0, GUIDE_TIPS)
	return true


func save_file() -> bool:
	if path == "":
		return false
	var cf := ConfigFile.new()
	cf.set_value(SEC_DISPLAY, KEY_FULLSCREEN, fullscreen)
	cf.set_value(SEC_DISPLAY, KEY_VSYNC, vsync)
	cf.set_value(SEC_DISPLAY, KEY_SCANLINES, scanlines)
	cf.set_value(SEC_DISPLAY, KEY_LOWRES, lowres)
	for k in VOLUME_KEYS:
		cf.set_value(SEC_AUDIO, k, get(k))
	cf.set_value(SEC_CONTROLS, KEY_SENSITIVITY, mouse_sensitivity)
	cf.set_value(SEC_GENERAL, KEY_LANGUAGE, language)
	cf.set_value(SEC_GAMEPLAY, KEY_FAST, fast_recalc)
	if not last_result.is_empty():
		cf.set_value(SEC_STATS, KEY_LAST, last_result)
	cf.set_value(SEC_GUIDE, KEY_GUIDE_DONE, guide_done)
	cf.set_value(SEC_GUIDE, KEY_GUIDE_SEEN, guide_seen)
	var err := cf.save(path)
	if err != OK:
		push_warning("UISettings：写入 %s 失败（%s）" % [path, error_string(err)])
		return false
	return true


## 引导完成 / 重新显示：done = false 时把已出过的条数清零（三条从头再出）。Mark the guide done, or reset it.
func set_guide_done(done: bool) -> void:
	guide_done = done
	if not done:
		guide_seen = 0


## 一局结束时的成绩记录（只存开局界面要显示的几项）。
static func make_result(s: RunState) -> Dictionary:
	return {"season": s.season_idx, "won": s.won, "difficulty": s.difficulty, "seed": s.seed}


## 文件里读出的成绩：四个键类型都对才认，否则当没有记录。
static func as_result(v: Variant) -> Dictionary:
	if not (v is Dictionary):
		return {}
	var d: Dictionary = v
	var ok: bool = d.get("season") is int and d.get("won") is bool
	ok = ok and d.get("difficulty") is String and d.get("seed") is int
	if not ok:
		return {}
	return {"season": d["season"], "won": d["won"], "difficulty": d["difficulty"], "seed": d["seed"]}


## 手改坏的值（字符串、数字）不信任：只认 bool，其余回默认。
static func _as_bool(v: Variant, default_value: bool) -> bool:
	return v if v is bool else default_value


## 整数项：int 或 float（ConfigFile 读回可能是 float）都认并取整、夹紧到 [lo, hi]；其它类型回默认。
static func _as_int(v: Variant, default_value: int, lo: int, hi: int) -> int:
	if v is int or v is float:
		return clampi(roundi(float(v)), lo, hi)
	return default_value


## 小数项：int 或 float 都认、夹紧到 [lo, hi]；NaN / 其它类型回默认。
static func _as_float(v: Variant, default_value: float, lo: float, hi: float) -> float:
	if (v is int or v is float) and not is_nan(float(v)):
		return clampf(float(v), lo, hi)
	return default_value


## 第一次启动（设置文件里还没有语言）用哪种语言：系统 / 浏览器是中文就中文，其余英文。
## 无头模式（测试）固定中文，测试结果不随跑测试那台机器的语言变。
## First-launch language: Chinese on a Chinese system / browser, English otherwise; headless (tests) stays Chinese.
static func default_language() -> String:
	if DisplayServer.get_name() == "headless":
		return "zh"
	return "zh" if OS.get_locale_language() == "zh" else "en"
