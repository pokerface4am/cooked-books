extends RefCounted
## smoke_shell.gd 的一部分（M4a 运行时切语言，外壳侧）：由 smoke_shell.gd 构造并调用（共享它的 _ok / _eq / _click / _key）。
## 暂停 → 设置 → 点 English：设置面板自己（开着）、暂停菜单、标题界面、确认框标题、2D 主界面全部变英文；
## 存盘后新的 UISettings 读回 en；新实例化的 main.tscn 在 _ready 里按设置把 UIStrings.lang 设成 en；
## 再点「中文」切回，一切复原。

var t: SceneTree   ## smoke_shell.gd 本身
var sh: Shell
var main: GameController
var settings_path: String


func _init(tree: SceneTree, shell: Shell, game: GameController, path: String) -> void:
	t = tree
	sh = shell
	main = game
	settings_path = path


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func checks() -> void:
	sh.pause()
	await t.process_frame
	t.call("_click", sh.pause_menu().button("settings"))
	await t.process_frame
	var sp := sh.settings_panel()
	_ok(sp.is_open(), "暂停 → 设置面板打开")
	_ok(not sp.language_box("en").disabled, "English 可选（M4a）")
	t.call("_click", sp.language_box("en"))
	await t.process_frame
	_eq(UIStrings.lang, "en", "点 English → UIStrings.lang = en")
	_eq(main.settings.language, "en", "settings.language = en")
	_ok(sp.is_open() and sp.language_box("en").button_pressed, "设置面板仍开着、English 勾上")
	_eq(sp.checkbox("fullscreen").text, "Fullscreen (F11 / Alt+Enter)", "设置面板自己（开着）换成英文")
	_eq(sh.title_screen().button("new").text, "New game", "标题按钮英文")
	_eq(sh.title_screen().button("daily").text, "Daily", "标题「每日挑战」按钮英文")
	_ok(sh.title_screen().daily_status_text().begins_with("Today "), "每日状态行英文：" + sh.title_screen().daily_status_text())
	var wt := sh.title_screen().window().title_text()
	_ok(wt == "Cooked Books" or wt == "New career", "标题窗口标题英文（菜单页或建档页）：" + wt)
	_eq(sh.pause_menu().button("resume").text, "Resume", "暂停菜单英文")
	_eq(sh.title_screen().new_page().picker().line_text("standard").begins_with("Threshold"), true, "标题建档页难度说明英文")
	_ok(main.title_text().ends_with(" - Cooked Books"), "2D 标题栏英文：" + main.title_text())
	var back := UISettings.new(settings_path)
	back.load_file()
	_eq(back.language, "en", "新 UISettings 读回 language = en")
	await _fresh_instance_reads_en()
	t.call("_click", sp.language_box("zh"))
	await t.process_frame
	_eq(UIStrings.lang, "zh", "点中文 → 切回")
	_eq(sh.title_screen().button("new").text, "新游戏", "标题按钮切回中文")
	_eq(sp.checkbox("fullscreen").text, UIStrings.t("settings_fullscreen"), "设置面板切回中文")
	back = UISettings.new(settings_path)
	back.load_file()
	_eq(back.language, "zh", "读回 language = zh")
	t.call("_key", KEY_ESCAPE)
	await t.process_frame
	t.call("_key", KEY_ESCAPE)
	await t.process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "Esc Esc → 关设置、继续")


## 新实例（同一设置文件）：_ready 读设置后应把语言设成 en、主界面文字英文。先把静态 lang 拨回 zh 才验证得了。
func _fresh_instance_reads_en() -> void:
	UIStrings.set_lang("zh")
	var inst := (load("res://src/ui/main.tscn") as PackedScene).instantiate() as GameController
	inst.settings_path = settings_path
	inst.playtest_log_path = ""
	inst.auto_start_screen = false
	t.root.add_child(inst)
	await t.process_frame
	_eq(UIStrings.lang, "en", "新实例 _ready 按设置文件切到 en")
	_ok(inst.title_text().ends_with(" - Cooked Books"), "新实例标题栏英文：" + inst.title_text())
	inst.queue_free()
	await t.process_frame
