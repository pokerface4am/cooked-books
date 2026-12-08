class_name RoomNotice
extends RefCounted
## 「3D 事件在 2D 上有脚印」（2026-10-17，RoomSync 持有）：坐在电脑前也能知道房间里发生了什么。
## Room footprints in the 2D UI: the seated subtitle bar, room notes in "Mail & Office", the clock-out line in the shop.
##   字幕条：BossSubtitleBar（GameRoot 的子 CanvasLayer），GameRoot._gate_input 经 RoomSync.subtitle_input 转来 E / 空格。
##   动静记录：on_state(s)（每次 state_committed / 开局 / 读档，RoomSync._on_state 末尾调）查这一季——
##     新线索：本季（from_season == 季号）出现、还没看过的线索 → cat "clue"，文案 room_clue_<线索 id>；
##     道具：商店阶段 RunItems.spawned(s) → cat "item"，文案 room_item_<道具 id>；
##     保险柜：交互区已启用、有密码（上季报表在墙上）、没开、没锁 → cat "safe"；
##     老板节点开口：StoryRunner.on_boss_spoken → RoomSync.room_note → note("boss", …)。
##     先排进 _queue，下一帧再交给 StoryRunner.log_room（同季同类同对象只记一次，见 StoryInbox）；重算动画中不交，
##     等 sfx recalc_done 再交（季末道具在动画开播时就提交了，提前记会剧透）。clue / safe 新记且玩家坐着时 toast 一句。
##   下班提示：商店弹窗打开（ModalOverlay.opened "shop"）时 ShopPanel.set_room_note(N, M)（N = 本季新线索数，
##     M = 本季刷出的道具数）；每季第一次打开时标题栏「起身」按钮闪两下（Tween modulate）并播 print（打印声）。
## 都是非模态：不弹窗、不拦输入。徽章「方总在门口」没做：闲话只在站着时说，站着时 3D 字幕本来就看得见（见交付说明）。

const TOAST_CATS: Array[String] = ["clue", "safe"]
const FLASH_COLOR := Color(1.0, 0.86, 0.3)
const FLASH_STEP := 0.12   ## 闪一下的半程（秒）
const FLASH_TIMES := 2
const PRINT_SFX := "print"
const PRINT_FALLBACK := "ui_click"

var flash_count := 0   ## 「起身」按钮闪过几轮（冒烟测试用）

var _root: GameRoot
var _office: OfficeView
var _game: GameController
var _story_fn: Callable    ## () -> StoryRunner（RoomSync.story；用 Callable 不持有 RoomSync，免得两个 RefCounted 互相引用）
var _seated_fn: Callable   ## () -> bool（RoomSync.player_seated）
var _bar: BossSubtitleBar
var _queue: Array = []   ## [{cat, season, subject, part}]，等交给 StoryRunner
var _armed := false
var _flashed := -1       ## 哪一季的商店已经闪过


func _init(root: GameRoot, office: OfficeView, game: GameController, story_fn: Callable, seated_fn: Callable) -> void:
	_root = root
	_office = office
	_game = game
	_story_fn = story_fn
	_seated_fn = seated_fn


func attach() -> void:
	_bar = BossSubtitleBar.new()
	_root.add_child(_bar)
	_bar.setup(_root, _office.boss_event())
	_game.modal().opened.connect(_on_modal_opened)
	_game.sfx.connect(_on_sfx)


func bar() -> BossSubtitleBar:
	return _bar


## 新局 / 读档：排着的记录丢掉，下次商店重新闪。
func reset() -> void:
	_queue = []
	_flashed = -1


func subtitle_input(e: InputEvent) -> bool:
	return _bar != null and _bar.handle(e)


## 状态提交后：这一季的线索 / 道具 / 保险柜动静排进记录（见文件头）。
func on_state(s: RunState) -> void:
	if s == null or s.phase == RunState.Phase.END:
		return
	for id in new_clues(s):
		note("clue", s.season_idx, id, StoryInbox.part("room_clue_" + id, [], "room_clue_any"))
	if s.phase == RunState.Phase.SHOP:
		for id in RunItems.spawned(s):
			note("item", s.season_idx, id, StoryInbox.part("room_item_" + id, [], "room_item_any"))
	if safe_ready():
		note("safe", s.season_idx, "safe", StoryInbox.part("room_safe"))


func note(cat: String, season: int, subject: String, part: Dictionary) -> void:
	_queue.append({"cat": cat, "season": season, "subject": subject, "part": part})
	if not _armed:
		_armed = true
		_flush.call_deferred()


## 本季新出现、还没看过的线索 id（不含保险柜与墙上报表）。
func new_clues(s: RunState) -> PackedStringArray:
	var cl := _office.clues()
	var out := PackedStringArray()
	for id in cl.active_clues():
		if int(cl.book.get_clue(id).get("from_season", -1)) == s.season_idx and not cl.seen.has(id):
			out.append(id)
	return out


## 保险柜现在能试密码：交互区已启用（线索出现了）、有密码、没开、没锁。
func safe_ready() -> bool:
	var cl := _office.clues()
	var it := _office.interactable(ClueDirector.SAFE_ANCHOR)
	return it != null and it.enabled and cl.code != "" and not cl.safe_open and not cl.locked()


func _flush() -> void:
	_armed = false
	if not is_instance_valid(_game) or _game.is_animating() or _queue.is_empty():
		return   # 动画中：recalc_done 时再来
	var st: StoryRunner = _story_fn.call() if _story_fn.is_valid() else null
	var q := _queue
	_queue = []
	if st == null:
		return
	for n in q:
		var fresh := st.log_room(n["cat"], n["season"], n["subject"], n["part"])
		if fresh and TOAST_CATS.has(n["cat"]) and _seated_fn.is_valid() and _seated_fn.call():
			_game.toast(UIStrings.t("room_toast", [UIStrings.pick(n["part"])]))


func _on_sfx(id: String) -> void:
	if id == "recalc_done" and not _queue.is_empty() and not _armed:
		_armed = true
		_flush.call_deferred()


## 商店弹窗打开：顶部「下班了」一行；本季第一次打开时「起身」闪两下 + 打印声。
func _on_modal_opened(tag: String) -> void:
	var s := _game.state
	if tag != "shop" or s == null or s.phase != RunState.Phase.SHOP:
		return
	_game.shop_panel().set_room_note(new_clues(s).size(), RunItems.spawned(s).size())
	if _flashed == s.season_idx:
		return
	_flashed = s.season_idx
	_flash()


func _flash() -> void:
	var b := _game.stand_button()
	if b == null or not b.visible:
		return
	flash_count += 1
	var tw := b.create_tween()
	for i in FLASH_TIMES:
		tw.tween_property(b, "modulate", FLASH_COLOR, FLASH_STEP)
		tw.tween_property(b, "modulate", Color.WHITE, FLASH_STEP)
	var id := PRINT_SFX if not SfxTable.sfx_paths(PRINT_SFX).is_empty() else PRINT_FALLBACK
	if _root.audio != null:
		_root.audio.play(id)
