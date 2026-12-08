class_name ExternalIO
extends RefCounted
## 外部 bot（--bot=external）的行 I/O：每行一个 JSON。
##
## 两种模式：
##   - 标准流（默认）：write_line → print 到 stdout（无头 console 版 Godot 每行即刷新）；
##     read_line ← stdin 逐字节读到 '\n'（Godot 对管道的 read_string_from_stdin 会读满缓冲区才返回，不能按行用）。
##   - 脚本化（测试 / 回放用）：scripted(lines, echo) 构造，read_line 依次取 lines，取完即 EOF；
##     write_line 记进 out_lines，echo = true 时同时 print（sim_main --actions-file 用）。
## EOF（Python 端退出 / 管道关闭）后 eof = true，read_line 返回 ""，调用方须据此中止，不得再读。

## 单行上限（防止对端发来无换行的大块数据把内存吃满）
const MAX_LINE := 65536

var eof: bool = false
var out_lines := PackedStringArray()
## 标准流模式下是否同时把输出记进 out_lines（调试用，默认不记，免得长跑内存涨）
var keep_output: bool = false

var _scripted: bool = false
var _echo: bool = false
var _lines := PackedStringArray()
var _pos: int = 0


## 脚本化 I/O：按顺序回放 lines（不读 stdin），输出记进 out_lines；echo = true 时也 print。
static func scripted(lines: PackedStringArray, echo: bool = false) -> ExternalIO:
	var io := ExternalIO.new()
	io._scripted = true
	io._echo = echo
	io._lines = lines
	return io


func write_line(text: String) -> void:
	if _scripted or keep_output:
		out_lines.append(text)
	if not _scripted or _echo:
		print(text)


func write_json(d: Dictionary) -> void:
	write_line(JSON.stringify(d))


## 读一行（去掉行尾 \r\n）。EOF 返回 "" 并置 eof。
func read_line() -> String:
	if eof:
		return ""
	if _scripted:
		if _pos >= _lines.size():
			eof = true
			return ""
		_pos += 1
		return _lines[_pos - 1]
	var buf := PackedByteArray()
	while true:
		var b := OS.read_buffer_from_stdin(1)
		if b.is_empty():
			eof = true
			return ""
		if b[0] == 10:
			break
		if buf.size() < MAX_LINE:
			buf.append(b[0])
	return buf.get_string_from_utf8().strip_edges(false, true)
