class_name ClueDirector
extends Node
## 线索物件 / 查看模式（INSPECT）/ 保险柜 / 墙上报表的状态与流程（OfficeView 的子节点，OfficeView 只做转发）。
## 数据：ClueBook（data/story/clues.json）。季 / 周期：set_season(idx)、set_cycle(n)（档案位周期，缺省 1）后
##   from_season ≤ idx 且 from_cycle ≤ n 的线索「出现」——道具显示、
##   交互区启用（提示「E 查看」，收音机「E 收听」，保险柜「E 输入密码」/「今晚打不开了」/ 开了以后「E 查看」）；
##   kind = report 的那条不对应单个交互区，由 WallReports 每个已贴的槽位各自启用。保险柜本体常在，只启用交互区。
## INSPECT：WALK 下对着线索按 E → 玩家锁定、镜头 PUSH_TIME 推到物件前方（沿当前视线方向接近、停在 ClueProps.DIST 处、
##   朝向对准物件）→ 弹纸（InspectPanel）；E / Esc 关纸 → 镜头 PUSH_TIME 退回原位 → 解锁。推进 / 退回中都算 inspecting()，
##   GameRoot 据此让 is_settled() 为假（Shell 的暂停延后到退回后 settled）。查看即记入 clues_seen（发 clue_seen），
##   证据类（effect.evidence）同时把编号记进 evidence。
## 保险柜：密码 code（RoomSync 按上一季报表设，经 OfficeView.safe_code）为空 = 还没有上季报表：提示「还没有上季报表」、
##   E 不进查看。密码盘输对（= code）→ 门 0.6 s 打开（sound door_open）、U 盘出现、evidence 加 3、发 safe_opened，
##   门开完弹 U 盘那张纸（cycle < evidence_from_cycle 时柜里是空的：弹「空柜」纸、不给证据）；输错 → 窗口与门抖、ui_sound("ui_back")、safe_fails + 1，满 MAX_FAILS 次本季锁定，
##   set_season 换到别的季时清零（safe_fail_season 记错误次数属于哪一季，读档后同一季不清零）。
## 世界状态 world_state()：{clues_seen, evidence, safe_open, safe_fails, safe_fail_season, wall_reports}，apply_world_state 反向。
## 世界状态因玩家在房间里的操作而变（新看一条线索、输错密码、开柜、贴报表）时发 world_changed（GameRoot → 存档 flush）；
## apply_world_state / reset_world 不发。

signal clue_seen(id: String)
signal safe_opened
signal inspect_changed(on: bool)          ## 进入 / 完全退出 INSPECT（GameRoot：鼠标与 settled）
signal sound(id: String, pos: Vector3)    ## 3D 声音（→ AudioDirector.play_3d）
signal ui_sound(id: String)               ## 非定位声音（→ AudioDirector.play）
signal world_changed                      ## 世界状态变了（见文件头），该存档了

enum State { NONE, PUSH, OPEN, BACK }

const PUSH_TIME := 0.35
const SIDE_YAW := 0.3   ## 推近后镜头再往右偏的角度（弧度）：物件落在画面左三分之一，纸窗口在右边（InspectPanel.OFFSET_X）
const MAX_FAILS := 3
const REPORT_ID := "wall_reports"
const SAFE_ANCHOR := "safe"

var book := ClueBook.new()
var vars := {"rule": "？"}    ## 正文占位替换（{rule} = 第 2 年审计规则名，RoomSync 填；改了要 render()）
var code := ""                ## 保险柜密码（四位数字串；"" = 还没有上季报表）。用 set_code 改（顺带刷新提示）
var season := 0
var cycle := 1                ## 档案位周期（1 起）；GameRoot 开局 / 读档时 set_cycle
var state := State.NONE
var seen: Array[String] = []
var evidence: Array[int] = []
var safe_open := false
var safe_fails := 0
var safe_fail_season := -1
var reports: WallReports
var panel: InspectPanel

var _room: OfficeRoom
var _player: OfficePlayer
var _props := {}              ## 锚点 → 道具节点
var _view := {}               ## 当前纸的内容：{type: text/image/dial, id, slot}
var _hud: Array[Control] = []  ## 查看时藏起来的房间 HUD（准星、底部提示）


## OfficeView._ready 调：建道具 / 报表墙 / 纸窗口，接交互区。hud：查看时隐藏的房间 HUD 控件。
func setup(room: OfficeRoom, player: OfficePlayer, ui: Control, hud: Array) -> void:
	name = "Clues"
	_room = room
	_player = player
	for c in hud:
		_hud.append(c)
	book.load_file()
	var world := room.get_parent()   # World SubViewport
	_props = ClueProps.build(world)
	reports = WallReports.new()
	world.add_child(reports)
	reports.slot_interacted.connect(_on_report)
	panel = InspectPanel.new()
	ui.add_child(panel)
	panel.code_entered.connect(try_code)
	for c in book.clues:
		var it: Interactable = room.interactables.get(c["anchor"])
		if it != null:
			it.interacted.connect(_on_anchor.bind(String(c["anchor"])))
	set_season(0)


# ======================== 季与可见性 ========================

func set_season(idx: int) -> void:
	if idx != safe_fail_season:
		safe_fails = 0
		safe_fail_season = -1
	season = idx
	_refresh()


func set_cycle(n: int) -> void:
	cycle = maxi(1, n)
	_refresh()


func set_code(c: String) -> void:
	code = c
	_refresh()


## from_season ≤ season 的线索（不含保险柜与墙上报表这两种「常在」的）。
func active_clues() -> PackedStringArray:
	var out := PackedStringArray()
	for c in book.clues:
		if _active(c) and not ["safe", "report"].has(c["kind"]):
			out.append(c["id"])
	return out


func prop(anchor: String) -> Node3D:
	return _props.get(anchor) as Node3D


func _active(c: Dictionary) -> bool:
	return int(c["from_season"]) <= season and int(c.get("from_cycle", 1)) <= cycle


## 保险柜里这个周期有没有 U 盘（证据 3）。
func usb_here() -> bool:
	return cycle >= int(book.by_anchor(SAFE_ANCHOR).get("evidence_from_cycle", 1))


## 开着的保险柜点 E 看到的纸：有 U 盘看 U 盘，没有看「空柜」。
func _safe_view() -> Dictionary:
	return {"type": "text" if usb_here() else "empty", "id": book.by_anchor(SAFE_ANCHOR).get("id", "")}


func _refresh() -> void:
	for c in book.clues:
		var anchor: String = c["anchor"]
		var on := _active(c)
		if _props.has(anchor):
			(_props[anchor] as Node3D).visible = on
		var it: Interactable = _room.interactables.get(anchor)
		if it != null:
			it.enabled = on
			it.prompt = _prompt_for(c)
	if _room.safe != null:
		_room.safe.usb.visible = _room.safe.is_open and usb_here()
	if state != State.NONE and not _view_valid():
		close()


func _prompt_for(c: Dictionary) -> String:
	match String(c["kind"]):
		"radio":
			return "prompt_listen"
		"safe":
			if safe_open:
				return "prompt_inspect"
			if code == "":
				return "prompt_safe_noreport"
			return "prompt_safe_locked" if locked() else "prompt_safe"
	return "prompt_inspect"


func locked() -> bool:
	return safe_fails >= MAX_FAILS and not safe_open


# ======================== 查看模式 ========================

func inspecting() -> bool:
	return state != State.NONE


## 交互区被按下（WALK、准星对着、已启用）。
func _on_anchor(anchor: String) -> void:
	var c := book.by_anchor(anchor)
	if c.is_empty() or state != State.NONE or not _active(c):
		return
	if anchor == SAFE_ANCHOR:
		if safe_open:
			_begin(_safe_view(), _room.safe.focus_point(), anchor)
		elif locked() or code == "":
			ui_sound.emit("ui_back")
		else:
			_begin({"type": "dial", "id": c["id"]}, _room.safe.focus_point(), anchor)
		return
	_begin({"type": "text", "id": c["id"]}, ClueProps.focus_of(anchor), anchor)


func _on_report(slot: int) -> void:
	if state != State.NONE or slot >= reports.count():
		return
	_begin({"type": "image", "id": REPORT_ID, "slot": slot}, reports.focus_point(slot), REPORT_ID)


## 开始查看：记已看（密码盘不算）、锁玩家、镜头推近，推到位弹纸。
func _begin(view: Dictionary, focus: Vector3, anchor: String) -> void:
	_view = view
	state = State.PUSH
	if view["type"] != "dial" and view["type"] != "empty":
		mark_seen(view["id"])
	_set_hud(false)
	inspect_changed.emit(true)
	var cam := _player.cam_position()
	var dir := cam - focus
	if anchor == SAFE_ANCHOR:
		dir.y *= 0.35   # 保险柜矮：镜头像蹲下来一样压低，看得到柜门正面
	if dir.length() < 0.01:
		dir = Vector3(0.0, 0.5, 1.0)
	var pos := focus + dir.normalized() * minf(ClueProps.dist_of(anchor), dir.length())
	var rot := OfficePlayer.look_rotation(pos, focus) - Vector3(0.0, SIDE_YAW, 0.0)
	var tw := _player.inspect_push(pos, rot, PUSH_TIME)
	tw.finished.connect(_on_pushed)


func _on_pushed() -> void:
	if state != State.PUSH:
		return
	state = State.OPEN
	render()


## 按 _view 画纸（换语言时也调）。
func render() -> void:
	if state != State.OPEN or _view.is_empty():
		return
	var foot := OfficeText.text("inspect_close")
	match String(_view["type"]):
		"text":
			var c := book.get_clue(_view["id"])
			panel.show_text(ClueBook.title_of(c), ClueBook.body_of(c, vars), foot)
		"empty":
			panel.show_text(OfficeText.text("safe_title"), OfficeText.text("safe_empty"), foot)
		"image":
			var slot: int = _view["slot"]
			var r: Dictionary = reports.records[slot]
			var q := {"q": int(r["season"]) + 1, "profit": NumberFormat.fmt(float(r["profit"]))}
			panel.show_image(OfficeText.text("report_title").format(q), reports.textures[slot],
				OfficeText.text("report_caption").format(q), foot)
		"dial":
			panel.dial().set_confirm_text(OfficeText.text("safe_confirm"))
			panel.show_dial(OfficeText.text("safe_title"), _dial_status(), locked(), foot)


func _dial_status() -> String:
	if locked():
		return OfficeText.text("safe_locked")
	if safe_fails > 0:
		return OfficeText.text("safe_wrong").format({"n": MAX_FAILS - safe_fails})
	return OfficeText.text("safe_hint")


## 关纸、镜头退回（推进中也可关：从当前位置退回）。退回中再按无效。
func close() -> void:
	if state != State.PUSH and state != State.OPEN:
		return
	state = State.BACK
	panel.hide_panel()
	_player.inspect_back(PUSH_TIME).finished.connect(_on_back)


func _on_back() -> void:
	if state != State.BACK:
		return
	_finish()


## 立即结束（回标题 / 读档 / 新局）：不播镜头，玩家解锁由 OfficePlayer.reset_desk / inspect_cancel 负责。
func abort() -> void:
	if state == State.NONE:
		return
	panel.hide_panel()
	_player.inspect_cancel()
	_finish()


func _finish() -> void:
	state = State.NONE
	_view = {}
	_set_hud(true)
	inspect_changed.emit(false)


func _set_hud(on: bool) -> void:
	for c in _hud:
		c.visible = on


## 当前查看的东西还在不在（季倒退 / 报表被挤掉时关掉）。
func _view_valid() -> bool:
	if _view.get("id", "") == REPORT_ID:
		return int(_view.get("slot", 0)) < reports.count()
	var c := book.get_clue(_view.get("id", ""))
	return not c.is_empty() and _active(c)


## INSPECT 中的按键（GameRoot._input 转来）：E / Esc 关纸；密码盘的数字 / 退格 / 回车；Tab 吞掉。处理了返回 true。
func handle_input(e: InputEvent) -> bool:
	if state == State.NONE:
		return false
	if e.is_action_pressed("pause") or e.is_action_pressed("interact"):
		close()
		return true
	var k := e as InputEventKey
	if k != null and k.pressed and not k.echo and state == State.OPEN and panel.mode == "dial":
		if panel.dial().type_key(k.keycode):
			return true
	return e.is_action_pressed("stand") or e.is_action_pressed("confirm")


# ======================== 已看 / 证据 / 保险柜 ========================

func mark_seen(id: String) -> void:
	if seen.has(id):
		return
	seen.append(id)
	var ev := ClueBook.evidence_of(book.get_clue(id))
	if ev > 0 and not evidence.has(ev):
		evidence.append(ev)
		evidence.sort()
	clue_seen.emit(id)
	world_changed.emit()


## 密码盘「确认」。
func try_code(entered: String) -> void:
	if state != State.OPEN or _view.get("type", "") != "dial" or locked() or safe_open:
		return
	if code.length() == 4 and entered == code:
		_open_safe()
		return
	safe_fails += 1
	safe_fail_season = season
	panel.shake()
	_room.safe.shake()
	ui_sound.emit("ui_back")
	panel.set_status(_dial_status(), locked())
	_refresh()
	world_changed.emit()


func _open_safe() -> void:
	safe_open = true
	panel.hide_panel()
	var tw := _room.safe.open()
	sound.emit("door_open", _room.safe.focus_point())
	_view = _safe_view()
	if _view["type"] == "text":
		mark_seen(_view["id"])
	_refresh()
	safe_opened.emit()
	world_changed.emit()
	state = State.PUSH   # 门开完再弹 U 盘那张纸（期间按 E / Esc 照样能关）
	tw.finished.connect(_on_pushed)


# ======================== 墙上报表 ========================

func pin_report(tex: Texture2D, season_idx: int, profit: float) -> void:
	var img: Image = tex.get_image() if tex != null else null
	if img == null or img.is_empty():
		img = ClueProps.paper_image("report", Vector2i(256, 180))
	reports.pin(img, season_idx, profit)
	ui_sound.emit("print")
	world_changed.emit()
	if state != State.NONE and not _view_valid():
		close()


# ======================== 世界状态（存档） ========================

func world_state() -> Dictionary:
	return {"clues_seen": Array(seen), "evidence": Array(evidence), "safe_open": safe_open,
		"safe_fails": safe_fails, "safe_fail_season": safe_fail_season,
		"wall_reports": reports.records.duplicate(true)}


## 读档恢复（类型不对的字段按缺省处理）。之后应再调 set_season（同一季的错误次数保留）。
func apply_world_state(d: Dictionary) -> void:
	abort()
	seen.clear()
	for v in d.get("clues_seen", []):
		if v is String and not seen.has(v):
			seen.append(v)
	evidence.clear()
	for v in d.get("evidence", []):
		if (v is int or v is float) and not evidence.has(int(v)):
			evidence.append(int(v))
	evidence.sort()
	safe_open = d.get("safe_open", false) == true
	safe_fails = int(d.get("safe_fails", 0)) if d.get("safe_fails") is float or d.get("safe_fails") is int else 0
	var fs: Variant = d.get("safe_fail_season", -1)
	safe_fail_season = int(fs) if fs is float or fs is int else -1
	if safe_open:
		_room.safe.open(0.0)
	else:
		_room.safe.close_now()
	var wr: Variant = d.get("wall_reports", [])
	reports.restore(wr if wr is Array else [])
	_refresh()


## 新开一局：全部清空（报表墙、保险柜、已看、证据）。
func reset_world() -> void:
	apply_world_state({})
	season = 0
	_refresh()
