class_name StartScreen
extends VBoxContainer
## 开局界面的内容区（放进 ModalOverlay 的内容槽，标题栏与「开始」按钮由弹窗提供）。
## 档案位改造（设计文档 11.0）后只剩：标题 · 一句说明 · 上次成绩（settings.cfg 的 stats/last_result）。
## 难度属于档案位（标题建档时选、暂停菜单的设置里改，见 DifficultyPicker），种子只在「同种子重玩」与每日挑战内部用，
## 这里都不再显示。结算页「再来一局」与单独跑 main.tscn 时用它；开局用控制器当前的难度、随机种子
## （开发用的 --seed 参数仍可预设一次种子，见 RunFlow.show_start）。
## The start screen now only shows the heading, a line and the last result: difficulty belongs to the career slot
## and seeds are internal (same-seed replay, daily). New runs use the controller's difficulty and a random seed.

const WIDTH := 480.0
const SEED_LIMIT := 1000000000

var _last: Label
var _data: GameData = null          ## prepare 时记下，切语言时重算上次成绩
var _last_result := {}              ## prepare 时记下的上次成绩


func _init() -> void:
	name = "StartScreen"
	add_theme_constant_override("separation", 6)
	custom_minimum_size = Vector2(WIDTH, 0)
	var title := Label.new()
	UIStrings.keyed(title, "start_heading")
	title.theme_type_variation = "TitleLarge"
	title.add_theme_color_override("font_color", UIPalette.NAVY)
	add_child(title)
	UIStrings.keyed(_label(self, "SmallLabel"), "start_sub")
	_last = _label(self, "SmallLabel")


## 兼容旧调用（数据加载后调一次）；现在没有要按数据建的控件。Kept for callers; nothing data-driven left.
func setup(data: GameData) -> void:
	_data = data


## 打开前准备：显示上次成绩。Show the last result before opening.
func prepare(data: GameData, last: Dictionary) -> void:
	_data = data
	_last_result = last
	_show_last()


## 切语言：静态文字按键重设，上次成绩按新语言重算。
func retext() -> void:
	UIStrings.retext_tree(self)
	_show_last()


func _show_last() -> void:
	var t := last_result_text(_data, _last_result) if _data != null else ""
	set_last_result(t if t != "" else UIStrings.t("start_last_none"))


func set_last_result(text: String) -> void:
	_last.text = text


func last_text() -> String:
	return _last.text


# ---------------- 纯函数（冒烟测试直接调） ----------------

## 「上次：审计季 1 出局 · 难度 标准 · 种子 123」；没有记录返回 ""。
static func last_result_text(data: GameData, r: Dictionary) -> String:
	if r.is_empty():
		return ""
	var diff := UIStrings.difficulty_name(String(r.get("difficulty", "")))
	var seed := int(r.get("seed", 0))
	if bool(r.get("won", false)):
		return UIStrings.t("start_last_win", [diff, seed])
	var idx := clampi(int(r.get("season", 0)), 0, maxi(0, data.season_count() - 1))
	return UIStrings.t("start_last_lose", [data.season_name(idx, UIStrings.lang), diff, seed])


## 种子文本：留空 → -1（随机）；合法非负整数 → 该值；其它 → -2（不合法）。
static func parse_seed_text(t: String) -> int:
	var s := t.strip_edges()
	if s == "":
		return -1
	if not s.is_valid_int():
		return -2
	var v := s.to_int()
	return v if v >= 0 and v < SEED_LIMIT else -2


## 启动参数里的种子：--seed=123 或 --seed 123；没有或不合法返回 -1（不合法时警告）。
static func parse_seed_arg(args: PackedStringArray) -> int:
	var v := _arg_value(args, "--seed")
	if v == "":
		return -1
	var n := parse_seed_text(v)
	if n < 0:
		push_warning("StartScreen：--seed 参数不合法「%s」，改用随机种子" % v)
		return -1
	return n


## 启动参数里的难度：--difficulty=strict 或 --difficulty strict；没有返回 ""（是否合法由调用方查数据）。
static func parse_difficulty_arg(args: PackedStringArray) -> String:
	return _arg_value(args, "--difficulty").strip_edges().to_lower()


static func _arg_value(args: PackedStringArray, key: String) -> String:
	for k in args.size():
		var a := args[k]
		if a.begins_with(key + "="):
			return a.substr(key.length() + 1)
		if a == key:
			return args[k + 1] if k + 1 < args.size() else ""
	return ""


static func _label(parent: Control, variation: String) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if variation != "":
		l.theme_type_variation = variation
	parent.add_child(l)
	return l
