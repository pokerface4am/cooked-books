class_name Daily
extends RefCounted
## 每日挑战（M6）的纯规则：日期 → 种子、日期格式校验、今日状态判定。不碰文件 / UI。
## Daily challenge rules (M6): date -> seed, date validation, today's status. Pure; no files or UI.
##
## 规则 / Rules：
## - 种子 = FNV-1a 32 位哈希（日期串的 UTF-8 字节）对 SEED_MOD 取模，落在 0..999999999；同一日期在任何机器上同一个种子。
##   Seed = 32-bit FNV-1a over the date's UTF-8 bytes, mod SEED_MOD (0..999999999); same date -> same seed everywhere.
## - 难度固定 DIFFICULTY（标准档），解锁池全开（每日不受个人解锁影响，所有人同条件）。
##   Difficulty is fixed to Standard and the unlock pool is fully open, so everyone plays the same run.
## - 日期是本地日期 "YYYY-MM-DD"（Time.get_date_string_from_system(false)）；跨 0 点时正在玩的局仍记在开局那天。
##   Dates are local "YYYY-MM-DD"; a run that crosses midnight stays recorded under the day it started.
## - 每天只能开一局：Profile.daily_records[date] 存在即不能再开（进行中的从存档「继续」）。
##   One run per day: once Profile.daily_records[date] exists it cannot be started again (continue from the save).

const SEED_MOD := 1000000000
const DIFFICULTY := "standard"
const FNV_OFFSET := 2166136261
const FNV_PRIME := 16777619

## 今日状态 / today's status（status() 的返回值）
const NONE := "none"            ## 还没开 / not started
const LIVE := "live"            ## 开了、存档里还在打（可「继续」）/ in progress, resumable
const DONE := "done"            ## 打完了（通关或出局）/ finished (won or busted)
const ABANDONED := "abandoned"  ## 开了但那局已被别的局覆盖、没打完 / started, then overwritten before finishing


## 日期 → 种子（0..SEED_MOD-1）。date 不合法也照算（调用方先用 is_date 校验）。
## Date -> seed in 0..SEED_MOD-1. Invalid dates still hash; validate with is_date first.
static func seed_for(date: String) -> int:
	var h: int = FNV_OFFSET
	for b in date.to_utf8_buffer():
		h = ((h ^ b) * FNV_PRIME) & 0xFFFFFFFF
	return h % SEED_MOD


## 今天（本地日期）。Today, local date.
static func today() -> String:
	return Time.get_date_string_from_system(false)


## "YYYY-MM-DD"，月 1..12、日 1..31（不查大小月，只挡手改坏的值）。
## "YYYY-MM-DD" with month 1..12 and day 1..31 (no per-month check; only guards hand-edited junk).
static func is_date(v: Variant) -> bool:
	if not (v is String) or (v as String).length() != 10:
		return false
	var s: String = v
	for i in s.length():
		var want_dash := i == 4 or i == 7
		if (s[i] == "-") != want_dash or (not want_dash and not "0123456789".contains(s[i])):
			return false
	var m := int(s.substr(5, 2))
	var d := int(s.substr(8, 2))
	return m >= 1 and m <= 12 and d >= 1 and d <= 31


## 今日状态。record：Profile.daily_record(date)（{} = 没有记录）；resumable：「继续」会回到的那局正是这天的每日局。
## Today's status. record = Profile.daily_record(date) ({} = none); resumable = the run "Continue" resumes is this day's daily.
static func status(record: Dictionary, resumable: bool) -> String:
	if record.is_empty():
		return NONE
	if bool(record.get("done", false)):
		return DONE
	return LIVE if resumable else ABANDONED
