class_name LangFlow
extends RefCounted
## 运行时切换界面语言（从 GameController 抽出来，写法同 ShopFlow）：
## set_language → 存盘 → apply：UIStrings.set_lang → 控制器重设只建一次文字的控件（retext_views 回调）
## → 正在显示的横幅按新语言重设（BannerQueue.retext，不打断计时与 done）→ 重画 → 开着的弹窗按新语言重开
## → 发控制器的 language_changed。
## 弹窗的标题 / 正文 / 按钮是打开时拼好的成品文字，所以「关掉按同一入口重开」（内容节点保留自己的输入状态）；
## 嫌疑预警确认框重开时不再发 susp_warn（request_recalc(true)）。

var _c: GameController
var _run: RunFlow
var _retext_views: Callable


## retext_views：控制器里重设自身控件文字的回调（标题栏 / 按钮 / 各 View 的 retext、清掉旧语言的 toast）。
func _init(controller: GameController, run: RunFlow, retext_views: Callable) -> void:
	_c = controller
	_run = run
	_retext_views = retext_views


## 切界面语言（"zh" / "en"，其它值警告并忽略）：存盘 → apply → 发 settings_changed。
func set_language(l: String) -> void:
	if not UISettings.LANGUAGES.has(l):
		push_warning("GameController.set_language：不支持的语言「%s」" % l)
		return
	_c.settings.language = l
	_c.settings.save_file()
	apply()
	_c.settings_changed.emit()


## 按 settings.language 应用语言（_ready 时也调一次）。
func apply() -> void:
	_c.skip_animation()   # 回放中重画会把已揭晓的格打回旧值；切语言（暂停里）等同按回车跳到结束
	UIStrings.set_lang(_c.settings.language)
	_retext_views.call()
	_c.banners().retext()
	_c.render()
	reopen_modal()
	_c.language_changed.emit(UIStrings.lang)


## 关掉当前弹窗，按同一入口重开（新语言）。错误弹窗不重开（它的正文来自逻辑层）。
func reopen_modal() -> void:
	var tag := _c.modal_tag()
	if tag == "" or tag == "error":
		return
	_c.modal().close()
	match tag:
		"rules": _c.show_rules()
		"deck": _c.show_deck(_c.deck_only)
		"shop": _c.show_shop()
		"end": _c.show_end()
		"start": _run.open_start()
		"restart": _run.restart_run()
		"confirm": _c.request_recalc(true)
		_:
			if _c.modal_reopen.has(tag):   # 剧情层的来件列表 / 确认框 / story modals
				(_c.modal_reopen[tag] as Callable).call()
