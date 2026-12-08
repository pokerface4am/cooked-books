class_name OfficeBossEvent
extends RefCounted
## 老板事件（从 office.gd 拆出来，单文件 ≤ 400 行）：台词由剧情层排队（say）→ 等 BOSS_AUTO_DELAY 秒进门 →
## 开门（door_open）→ 走到站位 → 到位开口：字幕逐句显示，E / 左键（坐着时 E / 空格）推进 → 说完离开 → 门回半掩（door_close）；
## 离开时队列里还有台词就 REPEAT_DELAY 秒后再进门一次。
## Boss visits: the story layer queues lines (say); the boss walks in, speaks them line by line, leaves,
## and comes back later if more lines were queued meanwhile.
## 字幕显示在哪：站着（房间模式）用 3D 层 Office/UI/Subtitle（Speaker / Line / More）；坐着时 3D 层 UI 整体隐藏，
##   由 GameRoot 的 BossSubtitleBar（2D 字幕条）读 current_line() 显示。本类只管「说到第几句」。
## 台词来源：StoryRunner（data/story/boss.json，经 RoomSync.say → OfficeView 的本事件）。office_text.json 的 DIALOG_KEY
##   只在队列空时按 B（调试键 / 截图脚本 / 冒烟测试的 trigger）兜底用，不再开局自动播。
## 段落分两种（2026-10-17「3D 事件在 2D 上有脚印」）：
##   节点（chatter = false）：无论坐着还是站着都进门说；一趟里全部带上，不参与 MAX_BATCHES 丢弃。
##   闲话（chatter = true）：只在站着时说——进门时 / 到位时 seated_fn() 为真就从这一趟里拿掉（调 dropped_fn(id)，
##     StoryRunner 据此忘掉它，下次有机会再出）；站着时一趟最多带最近 MAX_BATCHES 段，更早的丢掉（同样 dropped_fn）。
## Nodes always play (seated or not) and are never dropped; chatter only plays while standing.
## 到位开口时对这一趟的每段调 spoken_fn(id)（StoryRunner 据此记 fired，「显示过才算出过」）。
## 坐着时老板照常走（OfficeView.boss_live）；只有标题态不走。B 调试键只在房间模式有效。
## 每句台词是 {zh, en}，显示时按当前语言取（OfficeText.pick → UIStrings.pick）；换语言时 OfficeView.refresh_text → show() 重取。
## 站位：坐着用 PATH_IN 终点（桌子左前方，构图避开显示器）；站着取玩家前方约 2 m 的可走点。
## 到位开口前调 before_talk（OfficeView：正在查看线索就先放下）；开关门声经 sound_fn(id, pos) 发出。

const DIALOG_KEY := "boss_intro"
const DOOR_OPEN := -1.45
const REPEAT_DELAY := 2.0   ## 说完离开后，队列里还有台词：隔多久再进门
const MAX_BATCHES := 3      ## 一趟最多带几段闲话（节点不限）

var index := -1   ## 当前句下标；-1 = 没在说话
var sound_fn := Callable()
var before_talk := Callable()
var spoken_fn := Callable()   ## (id: String) -> void：老板到位开口说某一段时调；id 为 "" 的（调试兜底）不调
var dropped_fn := Callable()  ## (id: String) -> void：某段闲话没说就被拿掉（坐着 / 超过 MAX_BATCHES）
var seated_fn := Callable()   ## () -> bool：玩家此刻坐在电脑前（不在房间模式）；无效 = 当作站着

var _boss: OfficeBoss
var _room: OfficeRoom
var _player: OfficePlayer
var _box: Control
var _speaker: Label
var _line: Label
var _more: Label
var _queue: Array = []        ## 排队的段落 [{id, lines: [{zh, en}…], chatter}]
var _visit: Array = []        ## 这一趟要说的段落（进门时从队列取定，到位时可能再去掉闲话）
var _lines: Array = []        ## 这一趟要说的句子（{zh, en}），由 _visit 拼成
var _ids := PackedStringArray()   ## 这一趟包含的段落 id
var _delay := 0.0


func _init(boss: OfficeBoss, room: OfficeRoom, player: OfficePlayer, subtitle: Control) -> void:
	_boss = boss
	_room = room
	_player = player
	_box = subtitle
	_speaker = subtitle.get_node("Speaker")
	_line = subtitle.get_node("Line")
	_more = subtitle.get_node("More")
	_box.visible = false
	_delay = OfficeView.BOSS_AUTO_DELAY
	_boss.arrived.connect(_on_arrived)
	_boss.left.connect(_on_left)
	_boss.spot_fn = _spot


## 排一段台词（id 唯一标识这段；lines = [{zh, en}…]；chatter = 闲话）。老板在门外且之前没有排队的：
## 从现在起 BOSS_AUTO_DELAY 秒后进门；正在说话 / 走动时排到下一趟。
## Queue a batch of lines; the boss comes in after a delay, or on his next visit.
func say(lines: Array, id: String = "", chatter := false) -> void:
	var clean: Array = lines.filter(func(l: Variant) -> bool: return l is Dictionary)
	if clean.is_empty():
		return
	if _queue.is_empty() and _boss.state == OfficeBoss.State.OUTSIDE:
		_delay = maxf(_delay, OfficeView.BOSS_AUTO_DELAY)
	_queue.append({"id": id, "lines": clean, "chatter": chatter})


## 丢掉排队的台词；正在说 / 正在进门的这一趟也作废（说着的立刻收字幕离开，走进来的到位后直接走）。
## Drop queued lines; a visit in progress is cut short.
func clear() -> void:
	_queue.clear()
	_set_visit([])
	if index >= 0:
		stop()
		_boss.leave()


func queued() -> int:
	return _queue.size()


## 这一趟的段落 id（冒烟测试用）。
func visit_ids() -> PackedStringArray:
	return _ids


## 每帧（OfficeView.boss_live 时）：有排队的台词、老板在门外 → 倒计时进门。
func tick(delta: float) -> void:
	if _queue.is_empty() or _boss.state != OfficeBoss.State.OUTSIDE:
		return
	_delay -= delta
	if _delay <= 0.0:
		_enter()


## B 调试键 / 截图脚本：立刻进门（active = 房间模式；不在房间模式什么都不做）。队列空时用 office_text 的开场白兜底。
func trigger(active: bool) -> void:
	if not active or _boss.state != OfficeBoss.State.OUTSIDE:
		return
	if _queue.is_empty():
		_queue.append({"id": "", "lines": OfficeText.raw_lines(DIALOG_KEY), "chatter": false})
	_enter()


## 复位：人回门外、字幕清掉、门半掩。这一趟没说完的段落放回队首（下次进门重说）；rearm = true 时等 BOSS_AUTO_DELAY 再进门。
func reset(rearm: bool) -> void:
	var requeued := not _visit.is_empty()
	if requeued:
		var back := _visit.duplicate()
		back.append_array(_queue)
		_queue = back
	_set_visit([])
	stop()
	_boss.reset()
	_room.swing_door(OfficeRoom.DOOR_AJAR, 0.0)
	if rearm or requeued:
		_delay = OfficeView.BOSS_AUTO_DELAY


func active() -> bool:
	return index >= 0


## 这一趟的句数（还没进门时 = 下一趟会说的句数，不计坐着会被拿掉的闲话之外的变化）。
func size() -> int:
	if not _lines.is_empty():
		return _lines.size()
	var n := 0
	for b in _pick(_queue, false)[0]:
		n += (b["lines"] as Array).size()
	return n if n > 0 else OfficeText.raw_lines(DIALOG_KEY).size()


## 当前句（{zh, en}）；没在说话返回 {}。2D 字幕条读它。
func current_line() -> Dictionary:
	if index < 0 or _lines.is_empty():
		return {}
	return _lines[clampi(index, 0, _lines.size() - 1)]


## 推进一句；说完时字幕隐藏、老板离开。
func advance(visible: bool) -> void:
	if index < 0:
		return
	index += 1
	if index >= _lines.size():
		stop()
		_set_visit([])
		_boss.leave()
	else:
		show(visible)


func stop() -> void:
	index = -1
	_box.visible = false


## 按当前语言重设当前句（换语言后也调）。
func show(visible: bool) -> void:
	_speaker.text = OfficeText.text("speaker_boss")
	_line.text = OfficeText.pick(current_line()) if index >= 0 else ""
	_more.text = OfficeText.text("continue")
	_box.visible = visible and index >= 0


func set_visible(on: bool) -> void:
	_box.visible = on and index >= 0


## 进门：把排着的段落定为这一趟要说的（节点全带；闲话见 _pick）。
func _enter() -> void:
	var picked: Array = _pick(_queue, _seated())
	_queue.clear()
	_drop(picked[1])
	_set_visit(picked[0])
	if _visit.is_empty():
		return
	if _boss.enter():
		_room.swing_door(DOOR_OPEN, 0.7)
		_sound("door_open")


## 从段落列表里挑这一趟的：[要说的, 拿掉的]。节点全留；闲话 seated 时全拿掉，否则留最近 MAX_BATCHES 段。顺序不变。
func _pick(batches: Array, seated: bool) -> Array:
	var chats := 0
	for b in batches:
		chats += 1 if b.get("chatter", false) else 0
	var skip := chats if seated else maxi(0, chats - MAX_BATCHES)   # 最早的 skip 段闲话拿掉
	var keep: Array = []
	var drop: Array = []
	for b in batches:
		if b.get("chatter", false) and skip > 0:
			skip -= 1
			drop.append(b)
		else:
			keep.append(b)
	return [keep, drop]


func _set_visit(batches: Array) -> void:
	_visit = batches
	_lines = []
	_ids = PackedStringArray()
	for b in batches:
		_lines.append_array(b["lines"])
		var id := String(b["id"])
		if id != "" and not _ids.has(id):
			_ids.append(id)


func _drop(batches: Array) -> void:
	if not dropped_fn.is_valid():
		return
	for b in batches:
		if String(b["id"]) != "":
			dropped_fn.call(String(b["id"]))


func _seated() -> bool:
	return seated_fn.is_valid() and bool(seated_fn.call())


func _spot() -> Vector3:
	var fallback := OfficeBoss.PATH_IN[OfficeBoss.PATH_IN.size() - 1]
	if _player.stance == OfficePlayer.Stance.DESK:
		return fallback
	var chair := _room.chair.position if _room.chair != null else RoomSolids.CHAIR_PUSHED
	return OfficeBoss.pick_spot(_player.position, _player.forward(), RoomSolids.obstacles(chair),
		RoomSolids.WALK_AREA, OfficeBoss.PATH_IN[1], fallback)


## 到位：坐着时先拿掉这一趟里的闲话（走进来的途中玩家坐下了）；没剩下什么就直接走。
func _on_arrived() -> void:
	if _seated():
		var picked: Array = _pick(_visit, true)
		_drop(picked[1])
		_set_visit(picked[0])
	if _lines.is_empty():   # 进门途中被 clear()，或只带了闲话而玩家坐下了：到位直接走
		_boss.leave()
		return
	if before_talk.is_valid():
		before_talk.call()
	index = 0
	if spoken_fn.is_valid():
		for id in _ids:
			spoken_fn.call(id)
	show(_box.get_parent() != null and (_box.get_parent() as Control).visible)


func _on_left() -> void:
	_room.swing_door(OfficeRoom.DOOR_AJAR, 0.9)
	_sound("door_close")
	if not _queue.is_empty():
		_delay = REPEAT_DELAY


func _sound(id: String) -> void:
	if sound_fn.is_valid():
		sound_fn.call(id, OfficeView.DOOR_SOUND_POS)
