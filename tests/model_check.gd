extends SceneTree
## Headless check of the procedurally built boss model (tools/model_boss.py -> boss.glb).
## Run: tools\godot.cmd --headless --path . --import ; tools\godot.cmd --headless --path . -s res://tests/model_check.gd
## Exit code 0 = all checks passed, 1 = at least one failed.

const MODEL := "res://assets/3d/characters/boss.glb"
const ANIMS := {"Walk": 1.0, "Idle": 2.0, "Talk": 1.5}
const MIN_H := 1.7
const MAX_H := 1.9
const MAX_TRIS := 2000

var _fails := 0


func _init() -> void:
	var packed := load(MODEL) as PackedScene
	_check(packed != null, "load " + MODEL)
	if packed == null:
		quit(1)
		return
	var root := packed.instantiate() as Node3D
	_check(root != null, "root is Node3D")
	print("tree:")
	_print_tree(root, 1)
	_check(root.name == &"Boss", "root node name is Boss (got %s)" % root.name)

	var anim := root.find_child("AnimationPlayer", true, false) as AnimationPlayer
	_check(anim != null, "AnimationPlayer exists")
	if anim != null:
		print("animations: ", anim.get_animation_list())
		for n: String in ANIMS:
			var a := anim.get_animation(n) if anim.has_animation(n) else null
			_check(a != null, "animation %s exists" % n)
			if a != null:
				_check(a.length > 0.0, "%s length %.3f > 0" % [n, a.length])
				_check(absf(a.length - ANIMS[n]) < 0.05, "%s length ~%.1fs" % [n, ANIMS[n]])
				_check(a.get_track_count() > 0, "%s has %d tracks" % [n, a.get_track_count()])
				# glTF has no loop flag; consumers (src/office/boss.gd) set LOOP_LINEAR at runtime.
				_check(_loops_seamlessly(a), "%s first/last keys match (seamless loop)" % n)

	var skel: Skeleton3D
	skel = _find_skeleton(root)
	_check(skel != null, "Skeleton3D exists")
	if skel != null:
		print("bones (%d): %s" % [skel.get_bone_count(), ", ".join(_bone_names(skel))])

	var aabb := AABB()
	var first := true
	var tris := 0
	for mi in _meshes(root):
		var m := mi.mesh
		for s in m.get_surface_count():
			var arr := m.surface_get_arrays(s)
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			tris += (idx.size() if idx.size() > 0 else verts.size()) / 3
		var box := mi.global_transform * m.get_aabb() if mi.is_inside_tree() else _xf_to_root(mi, root) * m.get_aabb()
		aabb = box if first else aabb.merge(box)
		first = false
	print("AABB position=%s size=%s  triangles=%d" % [aabb.position, aabb.size, tris])
	_check(aabb.size.y >= MIN_H and aabb.size.y <= MAX_H, "height %.3f in [%.1f, %.1f]" % [aabb.size.y, MIN_H, MAX_H])
	_check(absf(aabb.position.y) < 0.02, "feet at origin (min y %.3f)" % aabb.position.y)
	_check(tris > 0 and tris < MAX_TRIS, "triangles %d < %d" % [tris, MAX_TRIS])
	# facing +Z: the nose/shoes stick out further towards +Z than the heels towards -Z
	_check(aabb.end.z > -aabb.position.z, "faces +Z (front %.3f vs back %.3f)" % [aabb.end.z, -aabb.position.z])

	root.free()
	print("model_check: %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


## Every track's value at t=0 equals its value at t=length, so LOOP_LINEAR has no visible seam.
func _loops_seamlessly(a: Animation) -> bool:
	for t in a.get_track_count():
		var n := a.track_get_key_count(t)
		if n < 2:
			continue
		var v0: Variant = a.track_get_key_value(t, 0)
		var v1: Variant = a.track_get_key_value(t, n - 1)
		if absf(a.track_get_key_time(t, n - 1) - a.length) > 0.001:
			return false
		if v0 is Quaternion:
			if not (v0 as Quaternion).is_equal_approx(v1) and not (v0 as Quaternion).is_equal_approx(-(v1 as Quaternion)):
				return false
		elif v0 is Vector3:
			if not (v0 as Vector3).is_equal_approx(v1):
				return false
	return true


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1


func _print_tree(n: Node, depth: int) -> void:
	print("  ".repeat(depth) + "%s (%s)" % [n.name, n.get_class()])
	for c in n.get_children():
		_print_tree(c, depth + 1)


func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var s := _find_skeleton(c)
		if s != null:
			return s
	return null


func _bone_names(s: Skeleton3D) -> PackedStringArray:
	var out := PackedStringArray()
	for i in s.get_bone_count():
		out.append(s.get_bone_name(i))
	return out


func _meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append(n)
	for c in n.get_children():
		out.append_array(_meshes(c))
	return out


func _xf_to_root(n: Node3D, root: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf
