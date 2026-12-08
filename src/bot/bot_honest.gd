class_name BotHonest
extends BotGreedy
## 诚实 bot：与贪心相同的评分与商店逻辑（含 batch1 的审计感知计划阈值，见 BotGreedy 文件头；
## 它不放假账，嫌疑只会来自审计规则「加急审计」，所以计划阈值对它几乎没有影响），但
##   - 放牌候选不含假账手牌（Enumerator skip_fake；仅当手里只剩假账牌且 place_min ≥ 1 时才退回含假账枚举）；
##   - 商店三选一不拿假账牌；
##   - 删牌偏好：先删「虚增收入」(inflate，起始牌组里唯一的假账牌，第一次进商店就会删掉)，
##     之后同贪心删「公益捐赠」(charity)。


func bot_name() -> String:
	return "honest"


func _skip_fake() -> bool:
	return true


func _card_allowed(card: int, db: CardDB) -> bool:
	return db.role(card) != CardDB.Role.FAKE


func _delete_pref() -> PackedStringArray:
	return PackedStringArray(["inflate", "charity"])
