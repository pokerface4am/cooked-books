extends RefCounted
## 探针：确认 Godot 4.7 的 Packed/Array 传参与复制语义，供求值器「调用方预分配、函数只写」的约定使用。


func _write_packed(a: PackedInt32Array) -> void:
	a[0] = 99


func _resize_packed(a: PackedInt32Array) -> void:
	a.append(7)


func _write_array(a: Array) -> void:
	a[0] = 99


func test_packed_passed_by_reference(t) -> void:
	var a := PackedInt32Array([1, 2, 3])
	_write_packed(a)
	t.eq(a[0], 99, "PackedInt32Array 参数：函数内写元素，调用方可见")
	_resize_packed(a)
	t.eq(a.size(), 4, "PackedInt32Array 参数：函数内 append，调用方可见")
	var f := PackedFloat64Array([0.0, 0.0])
	var h := PackedByteArray([0, 0])
	f[1] = 2.5
	h[1] = 1
	t.eq(f[1], 2.5, "PackedFloat64Array 写入")
	t.done()


func test_packed_assignment_shares(t) -> void:
	var a := PackedInt32Array([1, 2, 3])
	var b := a
	b[0] = 42
	t.eq(a[0], 42, "Packed 赋值给另一变量后共享同一数据（引用）")
	var c := a.duplicate()
	c[0] = 7
	t.eq(a[0], 42, "duplicate() 得到独立副本")
	t.done()


func test_array_reference_and_duplicate(t) -> void:
	var a := [1, [2, 3]]
	_write_array(a)
	t.eq(a[0], 99, "Array 参数按引用")
	var shallow := a.duplicate()
	shallow[0] = 5
	shallow[1][0] = 50
	t.eq(a[0], 99, "浅复制：顶层独立")
	t.eq(a[1][0], 50, "浅复制：嵌套数组仍共享")
	var deep := a.duplicate(true)
	deep[1][0] = 500
	t.eq(a[1][0], 50, "深复制：嵌套数组独立")
	t.done()


func test_script_property_vs_engine_property(t) -> void:
	var db := CardDB.new()
	t.ok(db.load_file(), "加载 cards.json")
	var local: PackedInt32Array = db.ops
	var old: int = local[0]
	local[0] = 777
	var script_shared: bool = db.ops[0] == 777
	db.ops[0] = old
	# 记录实测结论：脚本 var 读出的 Packed 是否与对象共享（求值器只读，不依赖此结论）
	print("       [探针] 脚本属性 Packed 读出后写入是否回写对象：%s" % script_shared)
	t.eq(db.ops[0], old, "恢复原值")
	var line := Line2D.new()
	line.points = PackedVector2Array([Vector2.ZERO])
	var pts := line.points
	pts[0] = Vector2(1, 1)
	t.eq(line.points[0], Vector2.ZERO, "引擎内置属性返回副本：改副本不影响对象")
	line.free()
	t.done()


func test_int_division_and_json_numbers(t) -> void:
	@warning_ignore("integer_division")
	var q: int = 5 / 2
	t.eq(q, 2, "5/2 是整数除法")
	var parsed = JSON.parse_string("{\"n\": 3}")
	t.eq(typeof(parsed["n"]), TYPE_FLOAT, "JSON 数字解析为 float")
	t.done()
