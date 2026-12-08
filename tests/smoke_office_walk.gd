extends RefCounted
## smoke_office.gd 的 M3 走动部分（拆出来是为了单文件 ≤ 400 行）。断言 / 等待 / 按键都转调测试主体 t
## （SceneTree 脚本，_ok / _eq / _until / _key 与 process_frame 等信号都在它身上）。
## 前提：GameRoot 在 ROOM / DESK，鼠标捕获；结束时回到 DESK（相机在 HOME_POS）。

const LightBudget := preload("res://src/office/light_budget.gd")

var t   ## tests/smoke_office.gd 的实例


func _init(test) -> void:
	t = test


## DESK → Tab → WALK，再依次跑老板 / 桌子与门口 / 暂停 / 回座。
func run(gr, office: OfficeView) -> void:
	var p := office.player()
	t._ok(office.camera().get_parent() == p, "相机是 Player 的子节点")
	t._key(KEY_TAB)
	await t.process_frame
	t._ok(p.busy, "Tab：起身过渡开始")
	t._ok(await t._until(func() -> bool: return office.walking()), "DESK Tab → WALK")
	t._eq(gr.mode, GameRoot.Mode.ROOM, "WALK 仍是 ROOM 模式")
	t._ok(gr.is_settled() and gr.mouse_captured, "WALK：稳态、鼠标捕获")
	t._ok(absf(p.cam_position().y - OfficePlayer.EYE) < 1e-3, "WALK 眼高 1.6")
	t._ok(p.position.distance_to(OfficePlayer.STAND_BODY) < 1e-3, "胶囊在椅子前方站起")
	t._ok(office.camera().global_position.distance_to(p.cam_position()) < 1e-4, "相机世界坐标 = 胶囊 + 本地")
	var k := 1.0 / office.sensitivity
	office.look(Vector2(-deg_to_rad(120.0) * k, -deg_to_rad(120.0) * k))
	t._ok(absf(office.look_angles().x - deg_to_rad(120.0)) < 1e-3, "WALK 偏航不限幅（120°）")
	t._ok(absf(office.look_angles().y - OfficePlayer.WALK_PITCH) < 1e-4, "WALK 俯仰夹紧在 +80°")
	var before := p.position
	t._key(KEY_TAB)
	await t.process_frame
	t._ok(office.walking() and p.position == before, "WALK 时 Tab 无动作")
	await _boss_walk_checks(office, p)
	var steps0 := p.step_count
	var heard0 := int(gr.audio.counts.get("footstep", 0))
	await _block_checks(office, p)
	t._ok(p.step_count > steps0, "走动时有脚步事件（%d 步）" % (p.step_count - steps0))
	t._ok(int(gr.audio.counts.get("footstep", 0)) > heard0, "脚步声经 AudioDirector 播放（计数 %d）"
		% (int(gr.audio.counts.get("footstep", 0)) - heard0))
	await _cabinet_checks(office, p)
	_render_checks(gr, office)
	await _pause_walk_checks(gr, office, p)
	await _return_checks(gr, office, p)


## 老板在 WALK 时进门：站在玩家前方 1.5~2.5 m、面向玩家；玩家走远只转身不追；E 推进台词，说完离开。
func _boss_walk_checks(office: OfficeView, p: OfficePlayer) -> void:
	p.warp(OfficePlayer.STAND_BODY, 0.0)
	var boss := office.boss()
	office.trigger_boss()
	t._ok(await t._until(func() -> bool: return office.line_index == 0, Callable(), 20.0), "WALK 时老板进门并开口")
	var gap := _flat(boss.position).distance_to(_flat(p.position))
	t._ok(gap >= 1.5 and gap <= 2.5, "老板站位距玩家 %.2f m（1.5~2.5）" % gap)
	var to_boss := (_flat(boss.position) - _flat(p.position)).normalized()
	t._ok(_flat(p.forward()).normalized().dot(to_boss) > cos(deg_to_rad(30.0)), "老板站在玩家前方")
	t._ok(_facing_err(boss, p) < 10.0, "老板面向玩家（偏差 %.1f°）" % _facing_err(boss, p))
	var spot := boss.position
	await _hold("move_left", 0.3)
	t._ok(p.position.x < OfficePlayer.STAND_BODY.x - 0.1, "老板说话时玩家仍能走动")
	p.warp(Vector3(3.0, 0.0, 1.6), PI)
	await t.create_timer(0.6).timeout
	t._ok(boss.position == spot and boss.state == OfficeBoss.State.TALKING, "玩家走开 > 4 m：老板不追")
	t._ok(_facing_err(boss, p) < 10.0, "……但转身面向玩家（偏差 %.1f°）" % _facing_err(boss, p))
	for i in office.dialog_size():
		t._key(KEY_E)
		await t.process_frame
	t._eq(boss.state, OfficeBoss.State.LEAVING, "WALK 时 E 推进完台词，老板离开")
	t._ok(office.walking(), "推进台词不会坐下")
	t._ok(await t._until(func() -> bool: return boss.state == OfficeBoss.State.OUTSIDE, Callable(), 20.0), "老板走回门外")


## 向前（-Z）走 2 秒被桌子挡住；向门口走被挡、准星提示「下班再说」、按 E 无事；M5 占位不显示提示。
func _block_checks(office: OfficeView, p: OfficePlayer) -> void:
	p.warp(OfficePlayer.STAND_BODY, 0.0)
	await _hold("move_forward", 2.0)
	var desk_front: float = (RoomSolids.FURNITURE["desk"] as AABB).end.z
	t._ok(p.position.z >= desk_front + OfficePlayer.RADIUS - 0.02 and p.position.z < OfficePlayer.STAND_BODY.z - 0.1,
		"向前走被桌子挡住（z = %.3f，桌前沿 %.3f）" % [p.position.z, desk_front])
	p.warp(Vector3(-2.3, 0.0, -2.0), 0.0)
	await _hold("move_forward", 2.0)
	var door_front := RoomSolids.DOOR_BLOCK.end.z
	t._ok(p.position.z >= door_front + OfficePlayer.RADIUS - 0.02 and p.position.z < -2.3,
		"向门口走被挡住（z = %.3f，挡板前沿 %.3f）" % [p.position.z, door_front])
	await t.process_frame
	t._eq(office.aim_prompt(), "下班再说", "门口准星提示（文案来自 office_text.json）")
	t._key(KEY_E)
	await t.process_frame
	t._ok(office.walking() and not p.busy, "门口按 E 无事")


## M4b：同事桌挪开后文件柜可达——从窗下沿 z = CAB_STAND_Z 一路向 +x 走到右墙，停在文件柜正面约 0.6 m 处；
## 准星对着文件柜：未启用不显示提示，临时启用后显示。
func _cabinet_checks(office: OfficeView, p: OfficePlayer) -> void:
	var cab_box: AABB = RoomSolids.FURNITURE["cabinet"]
	var stand_z := cab_box.end.z + 0.6
	p.warp(Vector3(1.1, 0.0, stand_z), -PI / 2.0)   # 朝 +x
	await _hold("move_forward", 1.8)
	var gap := p.position.z - cab_box.end.z
	t._ok(p.position.x > cab_box.position.x + 0.2 and absf(gap - 0.6) < 0.05,
		"走到文件柜正面（x = %.2f，离柜面 %.2f m，没被同事桌挡住）" % [p.position.x, gap])
	var desk2: AABB = RoomSolids.FURNITURE["desk2"]
	t._ok(desk2.position.z - cab_box.end.z >= 0.9, "文件柜正面到同事桌背面 ≥ 0.9 m（%.2f）"
		% (desk2.position.z - cab_box.end.z))
	var cab := office.interactable("cabinet")
	p.face(cab.global_position)
	await _settle()
	t._ok(p.aim_target == null and office.aim_prompt() == "", "未启用的交互区（第 0 季的文件柜线索）不显示提示")
	cab.enabled = true
	await _settle()
	t._eq(office.aim_prompt(), "E 查看", "……临时启用后准星对着文件柜有提示")
	cab.enabled = false


## 渲染防回归（2026-10-17 书柜木框闪烁排查）：
##   书柜正面不与左墙内表面共面（共面 = 深度冲突，木框边缘随视角出条纹噪点）；
##   WALK（顶灯亮）且全部道具都显示时，每个网格受灯 ≤ 8（gl_compatibility 每物体上限，超了灯分配随视角变）。
func _render_checks(gr, office: OfficeView) -> void:
	var wall_x: float = RoomSolids.WALLS[4].end.x   # 左墙内表面
	var front := -INF
	var room := office.world_viewport().get_node("Room/_gen")
	for n in room.get_children():
		if String(n.name).begins_with("bookcase"):
			for mi in n.find_children("*", "MeshInstance3D", true, false):
				front = maxf(front, ((mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()).end.x)
	t._ok(front > wall_x + 0.005, "书柜正面 x = %.3f 离左墙面 ≥ 5 mm（不共面，不 z-fighting）" % front)
	var items := (gr.get("_sync") as RoomSync).item_props()
	items.show_items(PackedStringArray(Items.shared().ids), false)
	var over := LightBudget.over_limit(office.world_viewport())
	t._ok(over.is_empty(), "全部道具显示 + 顶灯亮时每个网格受灯 ≤ %d（最多：%s）" % [LightBudget.LIMIT,
		LightBudget.worst(office.world_viewport())] if over.is_empty() else "超过 8 盏：" + ", ".join(over))
	(gr.get("_sync") as RoomSync).refresh_items(gr.game.state)


## 暂停（树暂停）期间按住前进不动；继续后鼠标重新捕获、仍是 WALK。
func _pause_walk_checks(gr, office: OfficeView, p: OfficePlayer) -> void:
	p.warp(Vector3(-1.5, 0.0, 1.0), 0.0)
	t._key(KEY_ESCAPE)
	await t.process_frame
	t._ok(t.paused and not gr.mouse_captured, "WALK 时 Esc：暂停并释放鼠标")
	var pos := p.position
	await _hold("move_forward", 0.5)
	t._ok(p.position == pos, "暂停时按住前进不动")
	t._key(KEY_ESCAPE)
	await t.process_frame
	t._ok(not t.paused and gr.mouse_captured and office.walking(), "继续：重新捕获鼠标、仍是 WALK")


## 对着椅子 E → 按路程算的时长（1.6 m/s，最短 0.4 s）后 DESK、相机 ≈ HOME_POS；再起身从桌子背后对着显示器 E 也能绕回。
func _return_checks(gr, office: OfficeView, p: OfficePlayer) -> void:
	p.warp(Vector3(-1.2, 0.0, 0.9), 0.0)
	p.face(office.interactable("chair").global_position)
	await _settle()
	t._eq(office.aim_prompt(), "E 坐下", "准星对着椅子提示「E 坐下」")
	var t0 := Time.get_ticks_msec()
	t._key(KEY_E)
	await t.process_frame
	t._ok(p.busy, "对着椅子 E：开始回座")
	var want := maxf(OfficePlayer.RETURN_MIN, Vector3(-1.2, OfficePlayer.EYE, 0.9).distance_to(OfficeView.HOME_POS)
		/ OfficePlayer.RETURN_SPEED)
	t._ok(absf(p.return_time - want) < 0.02, "回座时长按路程算（%.2f s，期望 %.2f s）" % [p.return_time, want])
	t._ok(await t._until(func() -> bool: return office.at_desk()), "回座结束 → DESK")
	var ms := Time.get_ticks_msec() - t0
	t._ok(ms >= want * 1000.0 - 100.0 and ms <= want * 1000.0 + 300.0, "回座实际用时 %d ms" % ms)
	t._ok(office.camera().global_position.distance_to(OfficeView.HOME_POS) < 1e-3, "回座后相机 ≈ HOME_POS")
	t._ok(office.camera().position.distance_to(OfficeView.HOME_POS) < 1e-3, "DESK 相机本地坐标 = 世界坐标")
	t._ok(office.aim_on_monitor(), "回座后视线回正（对着显示器）")
	gr.rise()
	t._ok(await t._until(func() -> bool: return office.walking()), "再次起身")
	p.warp(Vector3(0.0, 0.0, -1.6), PI)
	p.face(office.interactable("monitor").global_position)
	await _settle()
	t._eq(office.aim_prompt(), "E 坐下", "桌子背后对着显示器提示「E 坐下」")
	t._key(KEY_E)
	await t.process_frame
	t._ok(p.return_time > 1.0, "从桌子背后绕回路程长、时长也长（%.2f s）" % p.return_time)
	t._ok(await t._until(func() -> bool: return office.at_desk()), "从桌子背后绕回 DESK")
	t._ok(office.camera().global_position.distance_to(OfficeView.HOME_POS) < 1e-3, "绕回后相机 ≈ HOME_POS")


## 按住动作 sec 秒（真实时间，暂停时也计时），松开后再等一个物理帧。
func _hold(action: String, sec: float) -> void:
	Input.action_press(action)
	await t.create_timer(sec).timeout
	Input.action_release(action)
	await t.physics_frame


## 等物理帧跑完（SceneTree.physics_frame 在节点 _physics_process 之前发）再等一帧 _process，让准星提示刷新。
func _settle() -> void:
	for i in 3:
		await t.physics_frame
	await t.process_frame


## 老板正面方向与「老板 → 玩家」方向的水平夹角（度）。
func _facing_err(boss: OfficeBoss, p: OfficePlayer) -> float:
	var f := Vector2(sin(boss.rotation.y), cos(boss.rotation.y))
	var to := (_flat(p.position) - _flat(boss.position)).normalized()
	return rad_to_deg(absf(f.angle_to(to)))


static func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)
