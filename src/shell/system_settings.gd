class_name SystemSettings
extends RefCounted
## 把 UISettings 里「系统级」的几项应用到引擎：全屏 / 窗口、垂直同步、主音量。
## 只在和当前状态不同时才调 DisplayServer（拖音量滑杆时会频繁调用 apply，不能每次都重设窗口模式）。
## 无头模式（测试）跳过窗口与垂直同步（DisplayServer 是 headless 时这些调用会报错），音量照样设（AudioServer 有哑驱动）。
## 音乐 / 音效 / 环境三条 bus 到 M4 才建，这里先不管（值只存在设置里）。

const MASTER_BUS := 0


static func apply(s: UISettings) -> void:
	apply_master_volume(s.volume_master)
	if is_headless():
		return
	var cur := DisplayServer.window_get_mode()
	var is_full := cur == DisplayServer.WINDOW_MODE_FULLSCREEN or cur == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	if s.fullscreen != is_full:
		DisplayServer.window_set_mode(
			DisplayServer.WINDOW_MODE_FULLSCREEN if s.fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	var vs := DisplayServer.VSYNC_ENABLED if s.vsync else DisplayServer.VSYNC_DISABLED
	if DisplayServer.window_get_vsync_mode() != vs:
		DisplayServer.window_set_vsync_mode(vs)


## 0 = 静音；其余按线性音量换算分贝。
static func apply_master_volume(v: int) -> void:
	var mute := v <= 0
	AudioServer.set_bus_mute(MASTER_BUS, mute)
	if not mute:
		AudioServer.set_bus_volume_db(MASTER_BUS, linear_to_db(clampf(v / 100.0, 0.0, 1.0)))


static func is_headless() -> bool:
	return DisplayServer.get_name() == "headless"
