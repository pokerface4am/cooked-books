class_name ShopGen
extends RefCounted
## 商店生成（从 Run 拆出，M6 起按解锁池过滤）。
##
## RNG 约定（与原型 weightedPick 同算法，不能改）：先按稀有度权重从「池里的牌」不重复抽 shop_cards 张，
## 每抽一张调用一次 rng.next_float()；宏季再对「池里、未拥有的宏」做一次 rng.shuffle 取前 shop_macros 个。
## 池为空（= 全部可用）时候选集合与 M6 之前完全相同，RNG 调用次数与顺序逐位一致。
## 池比 shop_cards 小时只给池里剩下的牌（可能少于 3 张）；宏同理（可能少于 2 个甚至 0 个）。


## 生成商店写进 s.shop（s 是 Run 命令里已 clone 的副本）。
static func gen(s: RunState, rng: Rng) -> void:
	var cards := _pick_cards(s, rng)
	var offer: Array = []
	if s.data.macro_after.has(s.season_idx):
		var avail: Array = []
		for id in s.data.macro_ids:
			if not s.macros.has(id) and (s.macro_pool.is_empty() or s.macro_pool.has(id)):
				avail.append(id)
		offer = rng.shuffle(avail).slice(0, s.data.shop_macros)
	s.shop = {"cards": cards, "card_taken": -1, "macros": offer, "macro_taken": "",
		"deleted_uid": -1, "deleted_card": -1}


## 按稀有度权重从池里不重复抽 shop_cards 张（牌索引）。
static func _pick_cards(s: RunState, rng: Rng) -> Array:
	var db: CardDB = s.data.cards
	var w: PackedFloat64Array = s.data.rarity_weights
	var pool: Array = []
	for i in db.count():
		if s.card_pool.is_empty() or s.card_pool.has(db.id_of(i)):
			pool.append(i)
	var cards: Array = []
	for _k in s.data.shop_cards:
		if pool.is_empty():
			break
		var tot := 0.0
		for c in pool:
			tot += w[db.rarity(c)]
		var r := rng.next_float() * tot
		var i := 0
		while i < pool.size():
			r -= w[db.rarity(pool[i])]
			if r <= 0.0:
				break
			i += 1
		i = mini(i, pool.size() - 1)
		cards.append(pool[i])
		pool.remove_at(i)
	return cards
