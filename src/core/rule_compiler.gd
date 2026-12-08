class_name RuleCompiler
extends RefCounted
## 把「params.json + 难度 + 已选宏 + 本年审计规则 + 当前季」编译成一张 RuleSet（纯函数，静态）。
## 设计文档 3.2~3.4。宏与审计规则共用同一套 effect 键（EFFECT_SCHEMA），GameData 加载时按它校验。
##
## 编译顺序（固定）：
##   1. RuleSet.new() → Params.apply_to
##   2. 难度：susp_threshold = thr，fake_susp_mul = fake_mul
##   3. 逐个宏的 effect（按 macros 顺序）
##   4. 审计规则 effect：仅当 season_idx 是审计季
##   5. 阈值 = thr + Σsusp_threshold_add；审计季且没有 ext_audit 时再 round(× audit_mul)
##      重算次数 = recalcs_base（默认 4，「时间紧迫」= 3）+ Σrecalcs_add；抽牌 = 3 + Σdraw_add
##
## effect 键的合并方式：
##   ACC  累加到编译期累加器（不直接是 RuleSet 字段）：susp_threshold_add / recalcs_add / draw_add
##   ADD  累加到 RuleSet 同名字段：susp_flat_per_recalc
##   MUL  乘到 RuleSet 同名字段：fake_value_mul / clean_bonus_mul / tick_mul_last / merge_same_role_mul
##   SET  直接覆盖 RuleSet 同名字段：其余（cells 类型赋值前复制，不与 GameData 共享数组）
##   特殊：ext_audit（开关）、recalcs_base（取最后一个）
##   QUOTA quota_mul：不进 RuleSet，只在 quota_for 里连乘到董事会目标（2026-10-17：长期挂账的代价）

## 值类型：int（JSON 里须是整数）/ num / bool / card（牌 id 字符串）/ row（0~3 的整数）
##        / cells（0~19 的整数数组，加载后是 PackedInt32Array）
const EFFECT_SCHEMA := {
	"freeze_cells": "cells",
	"hide_row": "row",
	"profit_exclude_row": "row",
	"susp_threshold_add": "int",
	"recalcs_add": "int",
	"draw_add": "int",
	"recalcs_base": "int",
	"susp_flat_per_recalc": "int",
	"autofill_card_id": "card",
	"post_mul_ge_threshold": "num",
	"post_mul_ge_factor": "num",
	"merge_same_role_mul": "num",
	"round_up_to": "num",
	"clean_bonus_mul": "num",
	"tick_mul_last": "num",
	"fake_value_mul": "num",
	"ext_audit": "bool",
	"board_keep_year": "bool",   # 宏「长期挂账」（2026-10-17 规则扩展 C）：本年表格不清空，语义同 params board_keep=year
	"quota_mul": "num",          # 董事会目标倍率（只由 quota_for 读；2026-10-17 收尾：长期挂账的代价）
}

const _ACC_KEYS := ["susp_threshold_add", "recalcs_add", "draw_add"]
const _ADD_KEYS := ["susp_flat_per_recalc"]
const _MUL_KEYS := ["fake_value_mul", "clean_bonus_mul", "tick_mul_last", "merge_same_role_mul"]


static func compile(data: GameData, difficulty: String, macros: PackedStringArray, season_idx: int,
		audit_rule: String, params: Dictionary) -> RuleSet:
	var r := RuleSet.new()
	Params.apply_to(r, params)
	var diff: Dictionary = data.difficulty.get(difficulty, {})
	if diff.is_empty():
		push_error("RuleCompiler：未知难度 %s，按 RuleSet 默认值" % difficulty)
	else:
		r.susp_threshold = int(diff["thr"])
		r.fake_susp_mul = float(diff["fake_mul"])
	var acc := {"susp_threshold_add": 0, "recalcs_add": 0, "draw_add": 0,
		"recalcs_base": r.recalcs_per_season, "ext_audit": false}
	for id in macros:
		if not data.macros.has(id):
			push_error("RuleCompiler：未知宏 %s（忽略）" % id)
			continue
		_apply(r, data.macros[id]["effect"], acc)
	var audit_season := data.is_audit_season(season_idx)
	if audit_season and audit_rule != "":
		if data.audits.has(audit_rule):
			_apply(r, data.audits[audit_rule]["effect"], acc)
		else:
			push_error("RuleCompiler：未知审计规则 %s（忽略）" % audit_rule)
	var thr: int = r.susp_threshold + int(acc["susp_threshold_add"])
	if audit_season and not acc["ext_audit"] and not diff.is_empty():
		thr = roundi(float(thr) * float(diff["audit_mul"]))
	r.susp_threshold = thr
	r.recalcs_per_season = maxi(1, int(acc["recalcs_base"]) + int(acc["recalcs_add"]))
	r.draw_count = maxi(0, r.draw_count + int(acc["draw_add"]))
	return r


## 有没有任何宏打开了 ext_audit。
static func has_ext_audit(data: GameData, macros: PackedStringArray) -> bool:
	for id in macros:
		if data.macros.has(id) and data.macros[id]["effect"].get("ext_audit", false):
			return true
	return false


## 第 season_idx 季的董事会目标 = quotas[季] × 难度 quota_mul × （「外部审计师」时 ext_audit_quota_mul），
## 最后四舍五入一次。difficulty 为 "" 时按 ×1.0（兼容未传难度的旧调用方）；未知难度 push_error 后也按 ×1.0。
## bonus = 生涯加码 params.quota_bonus（×(1 + bonus)，在四舍五入之前乘；0 时不乘，结果逐位不变）。
## bonus = career quota bonus (×(1 + bonus) before rounding; skipped at 0 so results stay bit-identical).
static func quota_for(data: GameData, season_idx: int, macros: PackedStringArray, difficulty: String = "",
		bonus: float = 0.0) -> int:
	if season_idx < 0 or season_idx >= data.quotas.size():
		push_error("RuleCompiler.quota_for：季索引 %d 越界" % season_idx)
		return 0
	var q := float(data.quotas[season_idx])
	if difficulty != "":
		if data.difficulty.has(difficulty):
			q *= float(data.difficulty[difficulty]["quota_mul"])
		else:
			push_error("RuleCompiler.quota_for：未知难度 %s，按 ×1.0" % difficulty)
	if has_ext_audit(data, macros):
		q *= data.ext_audit_quota_mul
	for id in macros:
		if data.macros.has(id) and data.macros[id]["effect"].has("quota_mul"):
			q *= float(data.macros[id]["effect"]["quota_mul"])
	if bonus != 0.0:
		q *= 1.0 + bonus
	return roundi(q)


static func _apply(r: RuleSet, effect: Dictionary, acc: Dictionary) -> void:
	for key in effect:
		var v = effect[key]
		if _ACC_KEYS.has(key):
			acc[key] = int(acc[key]) + int(v)
		elif key == "recalcs_base":
			acc[key] = int(v)
		elif key == "ext_audit":
			acc[key] = acc[key] or bool(v)
		elif key == "quota_mul":
			pass   # 只在 quota_for 里用
		elif _ADD_KEYS.has(key):
			r.set(key, int(r.get(key)) + int(v))
		elif _MUL_KEYS.has(key):
			r.set(key, float(r.get(key)) * float(v))
		elif EFFECT_SCHEMA.has(key):
			r.set(key, (v as PackedInt32Array).duplicate() if typeof(v) == TYPE_PACKED_INT32_ARRAY else v)
		else:
			push_error("RuleCompiler：未知 effect 键 %s（忽略）" % key)
