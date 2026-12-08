extends RefCounted


func test_spec_examples(t) -> void:
	t.eq(NumberFormat.fmt(1234.0), "1,234", "1234")
	t.eq(NumberFormat.fmt(1234567.0), "1.23e+06", "1234567")
	t.eq(NumberFormat.fmt(1e15), "########", "1e15")
	t.eq(NumberFormat.fmt(0.0), "0", "0")
	t.done()


func test_edges(t) -> void:
	t.eq(NumberFormat.fmt(999.5), "1,000", "四舍五入进位到千分位")
	t.eq(NumberFormat.fmt(999999.0), "999,999", "1e6 以下最大整数")
	t.eq(NumberFormat.fmt(1e6), "1.00e+06", "恰好 1e6")
	t.eq(NumberFormat.fmt(9.996e6), "1.00e+07", "尾数进位到 10")
	t.eq(NumberFormat.fmt(1.23e9), "1.23e+09", "1.23e9")
	t.eq(NumberFormat.fmt(9.99e14), "9.99e+14", "1e15 以下")
	t.eq(NumberFormat.fmt(1e300), "########", "1e300")
	t.eq(NumberFormat.fmt(INF), "########", "INF")
	t.eq(NumberFormat.fmt(12.0), "12", "两位数")
	t.eq(NumberFormat.fmt(123456.0), "123,456", "六位数")
	t.done()
