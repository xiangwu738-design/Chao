# 0.20.6 新增机制

本页对应 GitHub issue #226 #227 #228 #229 #230 #231 #232。旧版本客户端不认识这些写法，使用它们的卡需要 0.20.6 及以上版本。

## 抽牌与弃牌时机（#226）

单位、总部和场地卡可以监听六个时机，每张牌触发一次：

| 时机 | 含义 |
|---|---|
| `own_card_drawn` / `enemy_card_drawn` / `any_card_drawn` | 己方 / 敌方 / 任意一方抽到一张牌后 |
| `own_card_discarded` / `enemy_card_discarded` / `any_card_discarded` | 己方 / 敌方 / 任意一方弃掉一张牌后 |

- 算抽牌：回合开始的抽牌、`draw` 效果。不算：起手和换牌、检索、生成、复制、返回手牌、疲劳，以及因手牌已满而烧掉的牌。
- 算弃牌：只有 `discard` 效果。打出、烧掉、移除手牌都不算。
- 用前提 `event_card` 查询是哪张牌：`{"test":"event_card","filter":{"kind":"counter"}}`。这些时机没有触发单位，不能用 `trigger_unit`。
- 抽牌和弃牌可以互相触发，直到牌抽完或手牌弃完。不想要连锁时，给能力写 `"limit":1,"limit_scope":"turn"`。

`if_drawn` 可以写 `filter` 查询本组抽到的牌。`parity` 和 `filter` 至少写一个，都写时要同时满足。反制卡“抽一张牌，若为反制则对方弃三张”：

```json
[{"op":"draw","player":"owner","amount":1},
 {"op":"if_drawn","filter":{"kind":"counter"},"match":"any","effects":[
   {"op":"discard","player":"opponent","amount":3,"selection":"random"}]}]
```

## 卡牌进入弃牌区（#227）

反制的 `counter_trigger` 新增 `unit_entered_discard`、`order_entered_discard`、`counter_entered_discard`、`field_entered_discard`，用 `counter_filter.side` 选哪一方。

- 算：单位阵亡、被 `discard` 弃掉的手牌、被新场地替换的场地、结算完的指令、变形单位的原卡。
- 不算：衍生单位阵亡、被取消的指令、翻开的反制、烧掉或移除的牌。
- 不能写 `row`。只查询牌时用前提 `event_card`。只有阵亡或变形的单位能用 `trigger_unit` 读取。

## 死因（#228）

`counter_filter` 可以写 `cause`，只对 `unit_died` 生效。前提 `destroyed_by` 也可以写 `cause`，和 `unit_classes` 至少写一个；它现在能用在 `on_death`、`own_unit_died`、`enemy_unit_died`。

| `cause` | 含义 |
|---|---|
| `destroy` | 被消灭效果消灭，包括收容失效的消灭 |
| `combat` | 普通攻击或反击造成的伤害；剧毒随它的那次伤害 |
| `damage` | 效果伤害 |
| `any` | 不限（只用于 `counter_filter`） |

扣减防御上限等其他原因导致的阵亡只符合 `any`。返回手牌、移除不是阵亡。

```json
{"counter_trigger":"unit_died","counter_filter":{"side":"own","cause":"destroy"}}
```

## 读取费用（#229）

| 数值 | 含义 |
|---|---|
| `{"stat":"event_card_cost"}` | 触发事件的那张牌的卡面费用 |
| `{"stat":"destroyed_card_cost"}` | 同一组里前面的 `destroy` 消灭的单位中，最高的卡面费用 |

- 都读卡面费用，不受减费影响；没有对应的牌时为 0。
- 单位因庇护等没有被消灭时，不算在内。
- `destroyed_card_cost` 必须写在同一组的 `destroy` 之后，不能放进 `schedule`。
- 抽牌和 `transfer_card` 的筛选里，`min_cost`、`max_cost` 可以写这两个数值；没有对应的牌时，筛选不匹配任何牌。
- 同样的筛选里写 `"not_destroyed_name":true`，排除与被消灭单位同名的牌。

“消灭一个友方单位，从牌库部署一个同费用、不同名的单位”：

```json
[{"op":"destroy","target":"chosen"},
 {"op":"transfer_card","source":"deck","destination":"support","mode":"move","selection":"random","amount":1,"entry":"deploy",
  "filter":{"kind":"unit","min_cost":{"stat":"destroyed_card_cost"},"max_cost":{"stat":"destroyed_card_cost"},"not_destroyed_name":true}}]
```

“每回合首次触发反制后，下个己方回合开始时返还其费用”：

```json
{"trigger":"own_counter_triggered","limit":1,"limit_scope":"turn","effects":[
  {"op":"schedule","trigger":"next_own_turn_start","effects":[
    {"op":"gain_kredits","amount":{"stat":"event_card_cost"},"allow_overflow":true}]}]}
```

## 复制打出的牌（#230）

`own_order_played`、`enemy_order_played`、`own_card_played`、`enemy_card_played` 里可以用 `transfer_card` 的 `source:"event_card"` 复制打出的那张牌。`hand_cost`（0 到 12）直接指定它在手牌里的费用，只用于去往手牌的牌，不能和 `hand_cost_delta` 同时写。卡面费用不变。

```json
{"trigger":"own_order_played","limit":1,"limit_scope":"turn","effects":[
  {"op":"transfer_card","source":"event_card","destination":"hand","mode":"copy","selection":"top","amount":1,"hand_cost":0}]}
```

被反制取消的指令不会触发。

## 移除刚加入手牌的牌（#231）

`remove_hand` 可以写 `"target":"trigger_card"`，代替 `card_name`，只移除触发事件的那一张，同名的其他牌不受影响。移除的牌离开对局，不进弃牌区，也不算弃牌。那张牌已经离开手牌时没有效果。

可用于：时机全部是“加入手牌”（`*_entered_hand`）的反制，以及 `own_counter_returned` 和 `*_card_drawn` 的能力。

```json
{"op":"remove_hand","player":"opponent","target":"trigger_card"}
```

## 指令回到手牌（#232）

指令的 `on_play` 可以写 `{"op":"return_to_hand","target":"self"}`。指令结算后从弃牌区回到手牌，不触发“进入弃牌区”。

- 前提在指令结算前判定。例如“若我方没有单位则返回手牌”，看的是打出时的战场，不受本指令召唤的单位影响。
- 默认按原费用；可以写 `cost_delta` 和 `duration`，和单位返回手牌一样。
- 手牌已满时按返回手牌的普通规则处理。
- 不能放进 `schedule`，反制和场地不能用。
