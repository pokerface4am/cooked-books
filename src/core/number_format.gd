class_name NumberFormat
extends RefCounted
## 格值显示（设计文档 2.3）：
##   < 1e6    四舍五入取整并加千分位，如 "1,234"
##   ≥ 1e6    科学计数两位小数，指数至少两位，如 "1.23e+09"
##   ≥ 1e15   "########"（仍按真实值计分，只是显示不下）
## 不依赖 "%e"：Godot 的 String 格式化不保证支持 %e。

const OVERFLOW_TEXT := "########"


static func fmt(x: float) -> String:
	if is_nan(x):
		return "#NUM!"
	if x < 0.0:
		return "-" + fmt(-x)
	if x >= 1e15:
		return OVERFLOW_TEXT
	if x >= 1e6:
		return _sci(x)
	return _thousands(int(round(x)))


static func _thousands(n: int) -> String:
	var s := str(n)
	var out := ""
	var cnt := 0
	var i := s.length() - 1
	while i >= 0:
		if cnt > 0 and cnt % 3 == 0:
			out = "," + out
		out = s[i] + out
		cnt += 1
		i -= 1
	return out


## x 在 [1e6, 1e15) 内。
static func _sci(x: float) -> String:
	var e: int = int(floor(log(x) / log(10.0)))
	var m: float = x / pow(10.0, e)
	# log 的浮点误差可能让尾数落在 [1,10) 之外，修正一次
	if m >= 10.0:
		m /= 10.0
		e += 1
	elif m < 1.0:
		m *= 10.0
		e -= 1
	var hundredths: int = int(round(m * 100.0))
	if hundredths >= 1000:
		hundredths = 100
		e += 1
	@warning_ignore("integer_division")
	var mant := "%d.%02d" % [hundredths / 100, hundredths % 100]
	return "%se+%02d" % [mant, e]
