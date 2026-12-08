class_name SfxTable
extends RefCounted
## 声音 id → 文件 的唯一映射（AudioDirector 与 tools/gen_sfx.gd 共用）。
## 文件全部由 tools/gen_sfx.gd 程序合成（见 assets/audio/LICENSE.md）。
## SFX：一个 id 对应一个或多个文件（多个 = 变体，播放时随机挑一个，如脚步）。
## 2D 侧（GameController.sfx 信号，另一模块发射）用的 id 见 UI_IDS；3D 房间用 ROOM_IDS；PRINT 给 M5 留着。

const SFX_DIR := "res://assets/audio/sfx/"
const LOOP_DIR := "res://assets/audio/"

## 2D 界面 / 牌局事件（GameController.sfx(id) 发射）
const UI_IDS: Array[String] = ["ui_click", "ui_back", "card_place", "card_take", "card_cover", "recalc_tick",
	"recalc_done", "season_pass", "audit_bell", "susp_warn", "shop_pick", "bust", "win"]
## 3D 房间事件（OfficeView.sound 发射）
const ROOM_IDS: Array[String] = ["door_open", "door_close", "footstep", "chair", "print"]

## 有变体的 id：id → 变体个数（文件名 id_1.wav … id_N.wav）
const VARIANTS := {"footstep": 4}

## 循环素材：track id → 文件（音乐走 Music bus，环境音走 Ambience bus）
const MUSIC := {"music_night": "music_night.wav"}
const AMBIENCE := {"ambience_office": "ambience_office.wav", "ambience_hall": "ambience_hall.wav"}

## recalc_tick 每格音高递增比例（AudioDirector 按格序累乘，停顿后重置）
const TICK_STEP := 0.02


static func all_sfx_ids() -> Array[String]:
	var out: Array[String] = []
	out.append_array(UI_IDS)
	out.append_array(ROOM_IDS)
	return out


## id 的全部文件路径（未知 id 返回空数组）。
static func sfx_paths(id: String) -> Array[String]:
	var out: Array[String] = []
	if not all_sfx_ids().has(id):
		return out
	var n: int = VARIANTS.get(id, 0)
	if n <= 0:
		out.append(SFX_DIR + id + ".wav")
	else:
		for k in n:
			out.append(SFX_DIR + "%s_%d.wav" % [id, k + 1])
	return out


static func music_path(track: String) -> String:
	return LOOP_DIR + MUSIC[track] if MUSIC.has(track) else ""


static func ambience_path(track: String) -> String:
	return LOOP_DIR + AMBIENCE[track] if AMBIENCE.has(track) else ""


## 全部文件（测试逐个检查存在 / 能 load）。
static func all_paths() -> Array[String]:
	var out: Array[String] = []
	for id in all_sfx_ids():
		out.append_array(sfx_paths(id))
	for k in MUSIC:
		out.append(music_path(k))
	for k in AMBIENCE:
		out.append(ambience_path(k))
	return out
