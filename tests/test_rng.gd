extends RefCounted
## 参考值由 node v22 运行原型 prototype/cooked-books-demo.html 中的 mulberry32 / shuffle 得到。
## 主比对用 u32 整数（rng()*2^32，精确）。小数参考值只做 near 比对：实测 Godot 4.7.2 把长十进制
## 字面量/字符串解析成 double 时不保证正确舍入（可差 1 ulp），不能对 JS 打印出的 17 位小数做 ==。

const REF_SEED1_U32 := [2693262067, 11749833, 2265367787, 4213581821, 4159151403]
const REF_SEED1 := [0.6270739405881613, 0.002735721180215478, 0.5274470399599522,
	0.9810509674716741, 0.9683778982143849]
const REF_SEED123456789_U32 := [1107202814, 4169434471, 3372958138]
const REF_SEED_NEG1_U32 := [3850105811, 813802916, 3073704848]
const REF_SHUFFLE_SEED42 := [0, 7, 3, 5, 2, 1, 8, 9, 4, 6]


func test_same_seed_same_sequence(t) -> void:
	var a := Rng.new(20261015)
	var b := Rng.new(20261015)
	var same := true
	for i in 1000:
		if a.next_u32() != b.next_u32():
			same = false
	t.ok(same, "同种子 1000 个 u32 相同")
	var c := Rng.new(20261016)
	t.ok(Rng.new(20261015).next_u32() != c.next_u32(), "不同种子首值不同")
	t.done()


func test_matches_prototype_seed1(t) -> void:
	var r := Rng.new(1)
	for i in REF_SEED1_U32.size():
		t.eq(r.next_u32(), REF_SEED1_U32[i], "seed=1 第 %d 个 u32" % i)
	var f := Rng.new(1)
	for i in REF_SEED1.size():
		var x := f.next_float()
		t.eq(x, float(REF_SEED1_U32[i]) / 4294967296.0, "seed=1 第 %d 个 float = u32/2^32（精确）" % i)
		t.near(x, REF_SEED1[i], 1e-15, "seed=1 第 %d 个 float 与 JS 打印值" % i)
	t.done()


func test_matches_prototype_other_seeds(t) -> void:
	var r := Rng.new(123456789)
	for i in REF_SEED123456789_U32.size():
		t.eq(r.next_u32(), REF_SEED123456789_U32[i], "seed=123456789 第 %d 个" % i)
	var n := Rng.new(-1)  # JS 里 a|=0 后为 -1，位模式同 0xFFFFFFFF
	for i in REF_SEED_NEG1_U32.size():
		t.eq(n.next_u32(), REF_SEED_NEG1_U32[i], "seed=-1 第 %d 个" % i)
	t.done()


func test_float_and_int_ranges(t) -> void:
	var r := Rng.new(7)
	var ok_f := true
	var ok_i := true
	for i in 5000:
		var f := r.next_float()
		if f < 0.0 or f >= 1.0:
			ok_f = false
		var k := r.next_int(6)
		if k < 0 or k >= 6:
			ok_i = false
	t.ok(ok_f, "next_float ∈ [0,1)")
	t.ok(ok_i, "next_int(6) ∈ [0,6)")
	t.eq(r.next_int(0), 0, "next_int(0) = 0")
	t.done()


func test_shuffle_matches_prototype_and_is_pure(t) -> void:
	var src := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
	var out := Rng.new(42).shuffle(src)
	t.eq(out, REF_SHUFFLE_SEED42, "seed=42 洗牌结果与原型一致")
	t.eq(src, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], "入参未被修改")
	t.eq(Rng.new(1).shuffle([]), [], "空数组")
	t.done()
