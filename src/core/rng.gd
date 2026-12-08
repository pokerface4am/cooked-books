class_name Rng
extends RefCounted
## mulberry32，逐位复刻原型 JS（prototype/cooked-books-demo.html 的 mulberry32）。
## 状态始终保存为无符号 32 位（0..2^32-1）放在 int64 里；所有乘法拆成 16 位分段，
## 中间结果 < 2^34，不会触发 int64 溢出回绕。
## 不使用引擎的 randi()/shuffle()/RandomNumberGenerator：跨版本与跨平台序列不保证一致。

const MASK32 := 0xFFFFFFFF
const INC := 0x6D2B79F5
const TWO32 := 4294967296.0

var _state: int = 0


func _init(seed: int = 0) -> void:
	_state = seed & MASK32


## 32 位无符号乘法取低 32 位（等价 JS Math.imul 的位模式）。a、b 必须已是 0..2^32-1。
static func _imul(a: int, b: int) -> int:
	var a_lo: int = a & 0xFFFF
	var a_hi: int = (a >> 16) & 0xFFFF
	var b_lo: int = b & 0xFFFF
	var b_hi: int = (b >> 16) & 0xFFFF
	var cross: int = (a_hi * b_lo + a_lo * b_hi) & 0xFFFF
	return ((cross << 16) + a_lo * b_lo) & MASK32


func next_u32() -> int:
	_state = (_state + INC) & MASK32
	var a: int = _state
	var t: int = _imul(a ^ (a >> 15), 1 | a)
	t = ((t + _imul(t ^ (t >> 7), 61 | t)) & MASK32) ^ t
	return (t ^ (t >> 14)) & MASK32


## [0, 1)
func next_float() -> float:
	return float(next_u32()) / TWO32


## [0, n)；n <= 0 时返回 0。
func next_int(n: int) -> int:
	if n <= 0:
		return 0
	return int(floor(next_float() * float(n)))


## Fisher-Yates，遍历顺序与原型 shuffle 一致：i 从 n-1 到 1，j = floor(rng()*(i+1))。
## 返回新数组，不修改入参。
func shuffle(arr: Array) -> Array:
	var a: Array = arr.duplicate()
	var i: int = a.size() - 1
	while i > 0:
		var j: int = int(floor(next_float() * float(i + 1)))
		var tmp = a[i]
		a[i] = a[j]
		a[j] = tmp
		i -= 1
	return a


func get_state() -> int:
	return _state


func set_state(s: int) -> void:
	_state = s & MASK32
