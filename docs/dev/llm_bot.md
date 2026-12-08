# LLM 试玩 bot

## 背景与设计意图

- **目的**：贪心 bot 只会按固定评分打，抓不到真人会用的「怪招」（比如交叉持股、自我交易这类太容易的套路）。
  这个工具让一个便宜的 LLM（OpenCode Go 上的 DeepSeek V4.1 Flash）像新手真人一样读规则、看局面、自己做决定，
  用来补充平衡数据，也用来观察规则说明是否好懂。
- **设计思路**：游戏逻辑仍在 Godot 里跑（`Run` 的公开命令 + `RunState` 的公开字段，不复制规则），Python 只负责调 LLM。
  两边用 stdin/stdout 每行一个 JSON 通信：Godot 是确定性的，同一种子、同一动作序列结果相同；LLM 的不确定性只在 Python 一侧。
  CSV 与现有 bot 同格式，`analyze.py` 直接可用。
- **使用场景**：开发者（或主会话）想知道「一个不看代码的玩家」在某套数值下胜率多少、会不会走到某条套路上，
  跑 `--runs 30`，看 `report.md` 和 transcript。
- **决策取舍**：
  - 默认**不把贪心建议给 LLM**（`--show-hint` 才给）：给了它就会照抄，测出来的是贪心 bot 而不是「真人式」打法。
  - 每个决策点只发「系统提示 + 固定参考消息 + 最近 4 个动作及结果 + 当前状态的变化部分」，不带完整对话历史：token 成本恒定。
    固定前缀（系统提示、牌 / 宏 / 审计 / 道具说明）逐字不变，命中提示缓存（见「缓存」一节）。
  - 决策帮助只给「事实」不给「建议」：每张手牌附 `out_cells`（放在哪些空格时它自己有非零产出，等于把「引用左 / 上非空」算好），
    每格附 `can_place`（本回合能不能放）；不给哪格最好、不给利润预览（计算器道具除外）。
  - 不给「本次利润合计」预览：真人界面要按回车才揭晓；但给每格当前值（真人悬停能看到）和按回车后的嫌疑（嫌疑条常显）。
  - Godot 发完整 20 格 state；Python 压缩（去空格、合并字段、牌 / 宏只给 id）后才放进 prompt，变化部分约 0.6~1 KB。
  - 道具在仿真里没有 3D 房间：`pickup` 直接调 `RunItems.pick`；碎纸机要的「证据」由 BotExternal 用计数模拟，不依赖档案位。

## 用法

```
python tools\llm_bot.py --dry-run --runs 2 --items on         # 不调 LLM：照贪心建议走 + 随机拾取 / 使用道具，不花钱
python tools\llm_bot.py --runs 3 --budget-usd 0.3             # 真实小样
python tools\llm_bot.py --runs 30 --concurrency 2 --out research\sim\llm_v1 --items off
python tools\llm_bot.py --provider deepseek ...               # 备用：DeepSeek 官方直连（DEEPSEEK_API_KEY）
python tools\sim.py --bots external --runs 3 --dry-run        # 等价透传给 llm_bot.py
python tools\analyze.py research\sim\llm_v1 --md              # 统计
```

参数：`--runs 30 --seed-start 1 --difficulty standard --concurrency 2 --out <目录> --items on|off --dry-run
--provider opencode-go|deepseek --budget-usd 2.0 --show-hint --params data/params.json --unlocked all|start`。

输出目录：`runs.csv`（sim.py 的列 + `items_used`（本局用了几件道具）、`items_enabled`（0/1）；bot 列 = `llm`）、`placements.csv`、
`llm_runs.json`（每局 token / 缓存命中 `cache_hit` / 花费 / fallback / 用时 / 拿了和用了哪些道具）、
`manifest.json`（参数、关思考方式、试探记录、停止原因、整体缓存命中、运行前后台账累计）、`transcripts/<seed>.jsonl`（每个决策：状态摘要、LLM 原始回复、
解析出的动作、usage、花费；非法动作的 error 也记在里面）、`shards/`（Godot 分片 CSV 与 stderr 日志）。

配置读仓库根 `.env`（复制 `.env.example` 改名为 `.env` 后填写）：`LLM_PROVIDER`、`LLM_BASE_URL`、`LLM_MODEL`、`LLM_API_KEY`；备用 `DEEPSEEK_API_KEY`（可选 `DEEPSEEK_MODEL`，默认 `deepseek-flash`）。
.env 缺的键再看进程环境变量。key 只进请求头，错误信息先把 key 替换成 `***` 再输出。

## 协议（Godot ↔ Python，每行一个 JSON）

Godot：`godot --headless -s res://src/bot/sim_main.gd -- --bot=external --seed-start=N --seed-count=M --params=... --difficulty=... --out-dir=... --tag=... [--items=on|off] [--hint=on|off] [--actions-file=PATH]`。
stdout 里不以 `{` 开头的行（引擎横幅、进度）由 Python 忽略。

**Godot → Python**

- `reference`：每个 Godot 进程第一条（第一个 state 之前）。`{"type":"reference","cards":[{id,name,role,formula,susp,rarity,help}],
  "macros":[{id,name,desc}],"audits":[{id,name,desc}],"items":[{id,name,desc,arg}]}`（全部数据，按文件顺序；`arg` = `cell` / `discard` / `""`）。
  Python 把它排成固定的第二条消息（`llm_bot_prompt.reference_text`），state 里的牌 / 宏 / 审计规则只给 id。
- `state`：每个决策点一条。
  `{"type":"state","seed","season_idx","season_name","seasons_total","is_audit","turn","phase":"play|shop","quota","season_profit","last_tick","suspicion","threshold","susp_preview","recalcs_left","recalcs_per_season","last_recalc_mul","place_min","place_max","audit_rule":{id,name,desc},"macros":[{id,name,desc}],"deck_n","discard_n","hand":[{idx,id,name,role,formula,susp,help}],"board":[20 × {cell:"A1",card:id|null,name,formula,value,turn_placed,phantom,this_turn}],"placed_this_turn","shop":null|{cards:[{idx,id,name,role,formula,susp,rarity}],macros:[{idx,id,name,desc}],deck:[{deck_idx,id,name}],card_taken,macro_taken,deleted,can_delete},"legal":[...],"greedy_hint":{"actions":[...]}（--hint=on 且有建议时）,"last":"上一动作的结果说明","items_enabled","items":{...}}`
  - `hand[].out_cells`：这张牌放在哪些「本回合能放的空格」时它自己有非零产出（放满 place_max 后为空）。`board[].can_place`：本回合能否放这格
    （没放满 = 每格都能，含覆盖；放满后只有本回合放的格能换）。
  - `items`：道具关 = `{"enabled":false}`（legal 里也没有道具动作）。开 = `{"enabled":true,"drawer":[{id,name,desc,usable,why?,cells?,discard?}],
    "drawer_cap":2,"spawned":[{id,name,desc}],"picked_this_season","evidence","can_reroll_shop"}`。`spawned` = `RunItems.spawned(s)`
    （季末刷的 1~2 件，商店里和下一季出牌阶段都能拾取，一季一件）；`drawer[].cells` = 修正液能拿回的格，`drawer[].discard` = 钥匙可选的
    `[{discard_idx,id}]`；`usable=false` 时 `why` 是英文原因；`evidence` = 模拟证据份数。
  - `value`：当前表格的求值结果（四舍五入：≥100 取整，否则 2 位小数）；`susp_preview` = `Run.suspicion_preview`。
  - `greedy_hint.actions`：回合开始 / 进商店时 BotGreedy 的完整计划（动作序列）；对端照做一步就弹掉一步，偏离则本回合不再给。
- `error`：`{"type":"error","message","legal","phase","place_max","place_min","placed_this_turn","recalcs_left","hand_n"}`，随后重发同一个 state。
  `message` 全英文：`Run` / `RunItems` / `UnlockData` 的中文错误经 `ExternalErrors.TABLE`（38 条「中文模板 → 英文」）翻译，占位符数字照搬；
  未命中的中文加前缀 `error: ` 原样给。`tests/test_bot_external_items.gd` grep 源码里的错误字面量逐条检查，新增错误忘了补表会红。
- `end`：`{"type":"end","seed","won","end_reason","season_idx","total_profit","fallbacks","illegal","decisions","items_enabled","items_used",
  "items_used_ids","items_picked"}`，然后开始下一个种子。
- `done`：`{"type":"done","runs":M}`，全部种子打完。

**Python → Godot**

`{"action":"place","card":手牌下标,"cell":"B2"}` / `{"action":"take_back","cell":"B2"}` / `{"action":"recalc"}` /
`{"action":"shop_pick_card","idx":0}` / `{"action":"shop_pick_macro","idx":0}` / `{"action":"shop_delete","deck_idx":3}` / `{"action":"shop_next"}`。
`cell` 也接受 0~19 的整数。多余字段忽略（Python 只转发 action/card/cell/idx/deck_idx/item/discard_idx，`why` 只记 transcript）。
商店里选牌 / 选宏可以改选，删牌每次商店 1 次，`shop_next` 才真正结算离店。

道具（`--items on` 时）：`{"action":"pickup","item":id}`（`RunItems.pick`，id 须在 `items.spawned`）/
`{"action":"use_item","item":id}`（修正液另带 `"cell"`，钥匙另带 `"discard_idx"`，其余无参）/ `{"action":"shop_reroll"}`（收音机调过台后的商店「换一批」）。
- 计算器：用掉后把 `RunItems.preview` 的结果（本次利润、评级、季度利润到多少 / 是否达标、回车后嫌疑、每格值）写进 `last` 回给 LLM。
- 收音机：出牌阶段用 = 下一次商店可 `shop_reroll` 一次；商店里用 = 立刻换一批。
- 碎纸机：BotExternal 维护 `_evidence`（每过一季 +1 份，编号 1~3，到 3 为止；销毁的不回来），用时销毁编号最大的一份、嫌疑 −30。
- `--items off`：开局 `RunItems.set_enabled(s, false)`（不刷道具），任何道具动作都回 error「items are disabled in this run」。

**兜底**：连续 3 次非法 → 出牌阶段自动 `recalc`（不够 `place_min` 先把手牌依次补放），商店自动 `shop_next`，记 1 次 fallback。
同一回合 / 同一次商店收到 12 个动作仍未推进 → 同样兜底；一局最多 1500 个决策。
Godot 读到 stdin EOF：当前局不写 CSV，停止后续种子，退出码 3。
`--actions-file`：不读 stdin，按行回放文件里的动作（测试 / 复盘用），读完即 EOF。

## 缓存

每次请求的消息固定为 `[system: SYSTEM_PROMPT] [user: reference_text] [assistant: ACK] [user: 本步变化部分]`，前三条约 7.3 KB
（≈ 1.9k token），对所有局、所有分片、道具开关两种模式逐字相同。会话头 `x-opencode-session` 每个分片一个（分片内各局共用）。

2026-10-17 实测（OpenCode Go，deepseek-v4.1-flash）：
- 旧结构（只有系统提示约 640 token 固定，后面整段 state）：3 局 96 次请求命中 7%（偶尔 512 / 640 token）。
- 试验：约 1.6k token 固定前缀、同一会话连发 4 次：第 1 次 0，后 3 次各命中 1536 / 1617；换会话 id 的 3 次只有第 3 次命中——
  缓存跟会话路由走，所以改为每分片一个会话。
- 新结构 3 局冒烟（`research/sim/llm_real2_items`，道具开，并发 2）：122 次请求整体命中 77%（每局 82% / 83% / 63%），
  3 局共 $0.0243（旧结构 3 局 $0.0262 且局更短）。每局命中率在 `llm_runs.json` 的 `cache_hit`，整体在 `manifest.json`。

## 关思考

启动时用一个极短请求依次试：① 请求体 `"thinking":{"type":"disabled"}` ② `"reasoning_effort":"none"` ③ 不带参数、`max_tokens=600` 并从回复里取最后一个 JSON。
第一个返回 200、没有 `reasoning_content` / reasoning_tokens、且能解析出动作的方式被采用，记在 `manifest.json` 的 `mode` 与 `probe`。
**2026-10-17 实测：OpenCode Go 的 deepseek-v4.1-flash 接受 ①（`thinking_disabled`）。**
（DeepSeek 官方文档同样用 `thinking.type = disabled` 关闭思考。）

## 花费与预算

单价（每百万 token，美元；见 `tools/llm_bot_client.py` 的 `PRICES`）：

| 模型 | 输入（未命中） | 输出 | 缓存命中 | 来源 |
|---|---|---|---|---|
| deepseek-v4.1-flash（OpenCode Go） | 0.30 | 1.20 | 0.006 | brief 给定，2026-10-16 |
| deepseek-flash（DeepSeek 官方） | 0.30 | 1.20 | 0.006 | 官网高峰价，2026-10-17 查（非高峰 0.15 / 0.60 / 0.003） |

- 每次请求前按「prompt 字符 / 2 + max_tokens」估最坏花费并预留，超过本次预算（`--budget-usd`，默认 2.0）或累计硬上限就不发请求、整体停止。
- 累计台账 `research/sim/llm_spend.json` 永久累计（总额、请求数、token、按模型、每次运行摘要）。**硬上限 6 美元写死在 `llm_bot_ledger.HARD_CAP_USD`**，参数只能更严。
  台账损坏时拒绝继续（不清零重来）。读改写有锁文件 + 原子替换，多进程同时跑也不丢账；跨进程的在途预留不共享，最坏超出约为其他进程在途请求的最坏花费（每请求 < $0.002）。
- HTTP 429 / 5xx / 网络错误：指数退避（2 / 4 / 8 秒）重试 3 次；401/403 立即停；连续 10 次请求失败停止并写明原因。
- 每局结束打印本局花费与台账累计。

## 已知限制

- 碎纸机的证据是计数模拟（每季 +1），和真实游戏「档案位里攒到的证据」不一一对应；真人可能更少（没去捡）或更多。
- 仿真里拾取道具没有走动成本（真人要起身走过去），LLM 拾取频率会比真人高。
- `out_cells` 只看这张牌自己的值，不看它对后面格子的影响（例如来源牌放哪都「有产出」，但放在乘数左边才最值）。
- LLM 回复被截断 / 没有 JSON：Python 发一个必然非法的动作（`unparseable_reply`），由 Godot 记非法，3 次后兜底；transcript 里 `unparsed` 计数。
- 回复里有多个 JSON：关思考模式取第一个带 `action` 的对象（后面的是它「预演」的后续动作，状态会变，不能照执行）；③ 模式取最后一个（前面是推理）。
- 每个决策一次请求，一局约 100~200 次调用；`--concurrency` 是 Godot 分片数（每片一个线程顺序打）。
- `greedy_hint` 依赖 BotGreedy 的公开接口（`decide_turn` / `decide_shop`），贪心改了策略，提示跟着变。
