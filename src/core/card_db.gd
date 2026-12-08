class_name CardDB
extends RefCounted
## 牌数据库：从 JSON 加载并「编译」成结构数组（每个字段一个 Packed 数组，按牌索引）。
## 求值器热路径只读这些 Packed 数组，不查 Dictionary、不碰字符串。
## 加载失败时 load_* 返回 false、last_error 给出全部错误、已有数据保持不变（不会半加载）。

## 末尾 5 个是 2026-10-17 规则扩展（B 嫌疑可花 / C 跨季 / F 负值）新增；只追加不插队，旧枚举值不变。
## 同步改：formula_text.gd 与 data/card_text.json 的模板、evaluator.gd 的 match、本文件 _check_refs。
enum Op { CONST, MUL, ADD, SUM, MAX, COUNT, MAXN, IF_GE, IF_FULL, CHAMP, LINK_ADD, LINK_MUL,
	SUSP_MUL, IF_SUSP, IF_AUDIT, ACCUM, IF_NEG }
enum Ref { LEFT, UP, UL, ROW, COL }
enum Role { SOURCE, MUL, ADD, AGG, COND, LINK, FAKE, CLEAN }
enum Rarity { C, U, R }

const DEFAULT_PATH := "res://data/cards.json"
const MAX_REFS := 3
const NO_REF := -1

const _OP_NAMES := {"CONST": Op.CONST, "MUL": Op.MUL, "ADD": Op.ADD, "SUM": Op.SUM, "MAX": Op.MAX,
	"COUNT": Op.COUNT, "MAXN": Op.MAXN, "IF_GE": Op.IF_GE, "IF_FULL": Op.IF_FULL, "CHAMP": Op.CHAMP,
	"LINK_ADD": Op.LINK_ADD, "LINK_MUL": Op.LINK_MUL, "SUSP_MUL": Op.SUSP_MUL, "IF_SUSP": Op.IF_SUSP,
	"IF_AUDIT": Op.IF_AUDIT, "ACCUM": Op.ACCUM, "IF_NEG": Op.IF_NEG}
const _REF_NAMES := {"LEFT": Ref.LEFT, "UP": Ref.UP, "UL": Ref.UL, "ROW": Ref.ROW, "COL": Ref.COL}
const _ROLE_NAMES := {"source": Role.SOURCE, "mul": Role.MUL, "add": Role.ADD, "agg": Role.AGG,
	"cond": Role.COND, "link": Role.LINK, "fake": Role.FAKE, "clean": Role.CLEAN}
const _RARITY_NAMES := {"C": Rarity.C, "U": Rarity.U, "R": Rarity.R}
const _RARITY_LETTERS := ["C", "U", "R"]

# ---- 结构数组（热路径读这些；外部只读，不要改写） ----
var ops := PackedInt32Array()
var then_ops := PackedInt32Array()     ## IF_FULL 的 then 分支（CONST/SUM），其余为 -1
var ref_counts := PackedInt32Array()
var ref_slots := PackedInt32Array()    ## 扁平存放，步长 MAX_REFS，未用槽为 NO_REF
var ks := PackedFloat64Array()
var k2s := PackedFloat64Array()
var ts := PackedFloat64Array()
var divs := PackedFloat64Array()
var roles := PackedInt32Array()
var is_fake := PackedByteArray()
var susps := PackedInt32Array()
var rarities := PackedInt32Array()
var ids := PackedStringArray()
var names_zh := PackedStringArray()
var names_en := PackedStringArray()
## 解锁条件：成就 id；"" = 初始可用（JSON 里没有 unlock 字段）。成就 id 是否存在由 GameData 校验。
var unlocks := PackedStringArray()

var last_error: String = ""
var _index := {}


func load_file(path: String = DEFAULT_PATH) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		last_error = "无法打开 %s（%s）" % [path, error_string(FileAccess.get_open_error())]
		return false
	var text := f.get_as_text()
	f.close()
	return load_text(text)


func load_text(text: String) -> bool:
	var json := JSON.new()
	if json.parse(text) != OK:
		last_error = "JSON 解析失败，第 %d 行：%s" % [json.get_error_line(), json.get_error_message()]
		return false
	var root = json.data
	if typeof(root) != TYPE_DICTIONARY or typeof(root.get("cards")) != TYPE_ARRAY:
		last_error = "根节点必须是 {\"cards\": [...]}"
		return false
	var tmp := CardDB.new()
	var errs := PackedStringArray()
	var cards: Array = root["cards"]
	for i in cards.size():
		tmp._compile_card(cards[i], i, errs)
	if errs.is_empty() and cards.is_empty():
		errs.append("cards 为空")
	if not errs.is_empty():
		last_error = "\n".join(errs)
		return false
	_adopt(tmp)
	last_error = ""
	return true


func count() -> int:
	return ops.size()


## 未知 id 返回 -1。
func index_of(card_id: String) -> int:
	return _index.get(card_id, -1)


func id_of(i: int) -> String:
	return ids[i]


func role(i: int) -> int:
	return roles[i]


func susp(i: int) -> int:
	return susps[i]


func rarity(i: int) -> int:
	return rarities[i]


func rarity_letter(i: int) -> String:
	return _RARITY_LETTERS[rarities[i]]


func name(i: int, lang: String = "zh") -> String:
	return names_en[i] if lang == "en" else names_zh[i]


## 第 i 张牌是否初始可用（没有 unlock 字段）。
func is_starter(i: int) -> bool:
	return unlocks[i] == ""


## 第 i 张牌的引用列表（新数组）。热路径请直接读 ref_slots。
func refs(i: int) -> PackedInt32Array:
	return ref_slots.slice(i * MAX_REFS, i * MAX_REFS + ref_counts[i])


# ---------------- 内部：编译与校验 ----------------

func _adopt(o: CardDB) -> void:
	ops = o.ops
	then_ops = o.then_ops
	ref_counts = o.ref_counts
	ref_slots = o.ref_slots
	ks = o.ks
	k2s = o.k2s
	ts = o.ts
	divs = o.divs
	roles = o.roles
	is_fake = o.is_fake
	susps = o.susps
	rarities = o.rarities
	ids = o.ids
	names_zh = o.names_zh
	names_en = o.names_en
	unlocks = o.unlocks
	_index = {}
	for i in ids.size():
		_index[ids[i]] = i


func _compile_card(c, i: int, errs: PackedStringArray) -> void:
	var where := "cards[%d]" % i
	if typeof(c) != TYPE_DICTIONARY:
		errs.append(where + " 不是对象")
		return
	var cid = c.get("id")
	if typeof(cid) != TYPE_STRING or cid == "":
		errs.append(where + " 缺少 id")
		return
	where = "%s(%s)" % [where, cid]
	if ids.has(cid):
		errs.append(where + " id 重复")
	var f = c.get("f")
	if typeof(f) != TYPE_DICTIONARY:
		errs.append(where + " 缺少公式 f")
		return
	ids.append(cid)
	var r := _enum_of(_ROLE_NAMES, c.get("role"), where + ".role", errs)
	roles.append(r)
	is_fake.append(1 if r == Role.FAKE else 0)
	rarities.append(_enum_of(_RARITY_NAMES, c.get("rarity"), where + ".rarity", errs))
	susps.append(_int_of(c.get("susp"), where + ".susp", errs))
	var nm = c.get("name")
	var ok_name: bool = typeof(nm) == TYPE_DICTIONARY and typeof(nm.get("zh")) == TYPE_STRING \
		and typeof(nm.get("en")) == TYPE_STRING
	if not ok_name:
		errs.append(where + ".name 需要 zh 与 en 字符串")
	names_zh.append(nm["zh"] if ok_name else "")
	names_en.append(nm["en"] if ok_name else "")
	var ul = c.get("unlock", "")
	if typeof(ul) != TYPE_STRING or (c.has("unlock") and ul == ""):
		errs.append(where + ".unlock 必须是非空字符串（成就 id）")
		ul = ""
	unlocks.append(ul)
	_compile_formula(f, where + ".f", errs)


func _compile_formula(f: Dictionary, where: String, errs: PackedStringArray) -> void:
	var o := _enum_of(_OP_NAMES, f.get("op"), where + ".op", errs)
	ops.append(o)
	var rs := PackedInt32Array()
	var raw = f.get("refs", [])
	if typeof(raw) != TYPE_ARRAY:
		errs.append(where + ".refs 必须是数组")
		raw = []
	for x in raw:
		rs.append(_enum_of(_REF_NAMES, x, where + ".refs", errs))
	_check_refs(o, rs, where, errs)
	ref_counts.append(mini(rs.size(), MAX_REFS))
	for s in MAX_REFS:
		ref_slots.append(rs[s] if s < rs.size() else NO_REF)
	var need_k: bool = [Op.CONST, Op.ADD, Op.IF_GE, Op.SUSP_MUL, Op.IF_SUSP, Op.IF_AUDIT, Op.ACCUM, Op.IF_NEG].has(o)
	var need_k2: bool = o == Op.IF_GE or o == Op.IF_SUSP or o == Op.IF_AUDIT
	ks.append(_num_of(f, "k", 1.0, need_k, where, errs))
	k2s.append(_num_of(f, "k2", 0.0, need_k2, where, errs))
	# IF_SUSP 第 3 轮起连续（k2 + k × 嫌疑比例），不再要求 t
	ts.append(_num_of(f, "t", 0.0, o == Op.IF_GE, where, errs))
	var d := _num_of(f, "div", 1.0, false, where, errs)
	if d == 0.0:
		errs.append(where + ".div 不能为 0")
	divs.append(d)
	then_ops.append(_compile_then(f, o, where, errs))


## IF_FULL 的 then 分支：返回 then_op，并把 then.k 写进本牌的 k。其余 op 返回 -1。
func _compile_then(f: Dictionary, o: int, where: String, errs: PackedStringArray) -> int:
	if o != Op.IF_FULL:
		return -1
	var then_f = f.get("then")
	if typeof(then_f) != TYPE_DICTIONARY:
		errs.append(where + ".then 缺失")
		return -1
	var th := _enum_of(_OP_NAMES, then_f.get("op"), where + ".then.op", errs)
	if th != Op.CONST and th != Op.SUM:
		errs.append(where + ".then.op 只支持 CONST/SUM")
	ks[ks.size() - 1] = _num_of(then_f, "k", 1.0, th == Op.CONST, where + ".then", errs)
	return th


## 校验引用个数与类型：单格引用 = LEFT/UP/UL，范围引用 = ROW/COL。
func _check_refs(o: int, rs: PackedInt32Array, where: String, errs: PackedStringArray) -> void:
	var n_point := 0
	var n_range := 0
	for x in rs:
		if x == Ref.ROW or x == Ref.COL:
			n_range += 1
		elif x >= 0:
			n_point += 1
	var ok := true
	match o:
		Op.CONST, Op.SUSP_MUL, Op.ACCUM:
			ok = rs.is_empty()
		Op.IF_AUDIT:
			ok = rs.size() == 1
		Op.MUL, Op.ADD, Op.IF_GE, Op.IF_SUSP, Op.IF_NEG:
			ok = rs.size() == 1 and n_point == 1
		Op.SUM, Op.MAX, Op.COUNT, Op.IF_FULL:
			ok = rs.size() == 1 and n_range == 1
		Op.MAXN, Op.CHAMP:
			ok = rs.size() == 2 and n_point == 2
		Op.LINK_ADD, Op.LINK_MUL:
			ok = rs.size() >= 1 and rs.size() <= MAX_REFS and n_point == rs.size()
	if not ok:
		errs.append(where + ".refs 与 op 不匹配")


static func _enum_of(table: Dictionary, key, where: String, errs: PackedStringArray) -> int:
	if typeof(key) != TYPE_STRING or not table.has(key):
		errs.append("%s 未知取值 %s" % [where, str(key)])
		return -1
	return table[key]


## JSON 数字一律是 float；整数字段显式 int()，并拒绝非整数。
static func _int_of(v, where: String, errs: PackedStringArray) -> int:
	if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
		errs.append(where + " 必须是数字")
		return 0
	var x := float(v)
	if x != floor(x):
		errs.append(where + " 必须是整数")
	return int(x)


static func _num_of(d: Dictionary, key: String, default: float, required: bool, where: String,
		errs: PackedStringArray) -> float:
	if not d.has(key):
		if required:
			errs.append("%s.%s 缺失" % [where, key])
		return default
	var v = d[key]
	if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
		errs.append("%s.%s 必须是数字" % [where, key])
		return default
	return float(v)
