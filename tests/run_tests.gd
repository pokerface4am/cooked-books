extends SceneTree
## 自制无头测试跑器。用法：tools\test.cmd [--filter=子串]
## 扫描 res://tests/test_*.gd，对每个 test_ 开头的方法调用 method(t)。
## GDScript 没有异常：测试里发生运行时错误时该函数中止、返回调用方，后面的 t.done() 不会执行，
## 因此「没有执行到 done()」即判为运行时错误。断言失败不中止测试，全部收集后统一报告。

const TEST_DIR := "res://tests"


class T:
	extends RefCounted
	var failures := PackedStringArray()
	var checks: int = 0
	var finished := false

	func eq(a, b, msg: String = "") -> void:
		checks += 1
		var numeric := (typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT) \
			and (typeof(b) == TYPE_INT or typeof(b) == TYPE_FLOAT)
		if not numeric and typeof(a) != typeof(b):
			failures.append("%s：类型不同 %s(%s) vs %s(%s)" % [msg, type_string(typeof(a)), str(a), type_string(typeof(b)), str(b)])
		elif not (a == b):
			failures.append("%s：期望 %s，实际 %s" % [msg, str(b), str(a)])

	func near(a: float, b: float, eps: float, msg: String = "") -> void:
		checks += 1
		if not (absf(a - b) <= eps):
			failures.append("%s：期望 %s ± %s，实际 %s" % [msg, str(b), str(eps), str(a)])

	func ok(cond: bool, msg: String = "") -> void:
		checks += 1
		if not cond:
			failures.append("%s：条件为假" % msg)

	func done() -> void:
		finished = true


func _initialize() -> void:
	var filter := _parse_filter(OS.get_cmdline_user_args())
	var files := _list_test_files()
	var n_pass := 0
	var n_fail := 0
	var n_checks := 0
	var t0 := Time.get_ticks_msec()
	for path in files:
		var script = load(path)
		if script == null or not script.can_instantiate():
			print("[FAIL] %s：加载失败（语法错误？）" % path)
			n_fail += 1
			continue
		var suite = script.new()
		for m in script.get_script_method_list():
			var mname: String = m["name"]
			if not mname.begins_with("test_"):
				continue
			var full := "%s::%s" % [path.get_file().get_basename(), mname]
			if filter != "" and full.find(filter) < 0:
				continue
			var t := T.new()
			suite.call(mname, t)
			n_checks += t.checks
			if not t.finished:
				t.failures.append("运行时错误：未执行到 t.done()（看上方引擎报错）")
			if t.failures.is_empty():
				n_pass += 1
				print("[ ok ] %s (%d)" % [full, t.checks])
			else:
				n_fail += 1
				print("[FAIL] %s" % full)
				for f in t.failures:
					print("       - " + f)
	print("----")
	print("测试 %d 通过，%d 失败，断言 %d 条，用时 %d ms" % [n_pass, n_fail, n_checks, Time.get_ticks_msec() - t0])
	if n_pass + n_fail == 0:
		print("没有匹配的测试（filter=%s）" % filter)
		n_fail = 1
	quit(1 if n_fail > 0 else 0)


func _parse_filter(args: PackedStringArray) -> String:
	for a in args:
		if a.begins_with("--filter="):
			return a.substr(9)
	return ""


func _list_test_files() -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(TEST_DIR)
	if dir == null:
		push_error("无法打开 " + TEST_DIR)
		return out
	for f in dir.get_files():
		if f.begins_with("test_") and f.ends_with(".gd"):
			out.append(TEST_DIR + "/" + f)
	out.sort()
	return out
