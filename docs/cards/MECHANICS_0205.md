# 0.20.5 新增机制

本页对应 GitHub issue #195 #196 #205 #206 #207 #208 #211 #217 #218 #219 #220 #221 #223。旧版本客户端不认识这些写法，使用它们的卡需要 0.20.5 及以上版本。

## 衍生单位（#195）

单位筛选可以写 `"generated_by":"token"`：由衍生卡召唤、生成到手牌后打出，或由效果生成的单位。缴获的副本不算（仍用 `"salvage"`）。单位入场时就定下是不是衍生单位，之后变形不改变。

```json
{"op":"damage","target":"all_enemy_units","amount":2,"unit_filter":{"generated_by":"token"}}
```

单位和总部卡可以监听四个时机，效果里可用 `trigger_unit`：

| 时机 | 含义 |
|---|---|
| `own_token_unit_deployed` / `enemy_token_unit_deployed` | 衍生单位从手牌打出，或由效果从牌库部署 |
| `own_token_unit_summoned` / `enemy_token_unit_summoned` | 衍生单位被召唤 |

- 入场的单位自己不会触发自己的监听。
- 这四个时机的能力正在结算时，新入场的衍生单位不再触发它们，所以两张卡不会互相无限召唤。

## 每回合首次（#205）

`schedule` 的事件时机可以配 `"repeat":"each_turn"`：每回合只有第一次触发。加 `during` 可以限定只看谁的回合：`own_turn`（己方）或 `opponent_turn`（敌方）。`during` 只能配事件时机。

`next_own_unit_entered` 和 `next_own_unit_attacked_hq` 的效果里可以用 `trigger_unit`。

```json
{"op":"schedule","trigger":"next_own_unit_attacked_hq","repeat":"each_turn","lifetime":"match","effects":[
  {"op":"grant_keyword","target":"trigger_unit","keyword_id":"core.guard","keyword_version":2,"duration":"battle"}]}
```

## 费用奇偶与本局打出计数（#206）

卡牌筛选（手牌费用、检索、弃牌、抽牌、打出费用光环、`event_card`、`hand_contains`、`played_this_turn`）可以写 `"cost_parity":"odd"` 或 `"even"`，按**卡面费用**判断，不受减费影响。

数值 `friendly_cards_played_this_game` / `enemy_cards_played_this_game` 统计本局打出的牌，可带 `filter`，写法与上面的卡牌筛选相同：

```json
{"test":"compare","left":{"stat":"friendly_cards_played_this_game","filter":{"cost_parity":"odd"}},"cmp":"gte","right":6}
```

打出就计入，被反制取消的指令也算，反制在触发时计入；本牌结算时已经算上自己。

## 总部受到伤害（#207）

`own_hq_damaged` / `enemy_hq_damaged`：攻击、效果、疲劳和贯通溢出造成的伤害都会触发，伤害为 0 时不触发。伤害量写 `{"stat":"event_damage"}`。`schedule` 里对应 `next_own_hq_damaged` / `next_enemy_hq_damaged`。

“每个己方回合首次有敌方总部受到伤害后，获得 2 点可超出资源槽的资源”：

```json
{"op":"schedule","trigger":"next_enemy_hq_damaged","repeat":"each_turn","during":"own_turn","lifetime":"match","effects":[
  {"op":"gain_kredits","amount":2,"allow_overflow":true}]}
```

单位和总部卡都能监听。这类能力正在结算时再打总部，不会再次触发总部受伤的能力。

## 被守护的单位（#207）

单位筛选 `guarded_by` 比较该单位左右相邻、守护正在生效的友方单位数量（0 到 2）。指令也能用，不需要来源单位。

```json
{"op":"heal","target":"all_friendly_units","amount":1,"unit_filter":{"guarded_by":{"cmp":"gte","value":1}}},
{"op":"heal","target":"all_friendly_units","amount":1,"unit_filter":{"guarded_by":{"cmp":"gte","value":2}}}
```

两条一起写，就是“被两个守护时叠加恢复”。它不能写在 `while_active` 里。目前没有“累计恢复 N 次”的计数，可以用玩家计数器代替。

## 本局入场计数（#208）

数值 `friendly_units_entered_this_game` / `enemy_units_entered_this_game` 统计本局部署和召唤入场过的单位，离场后仍然计入。变形、升为老兵和解放不算入场。

可带 `unit_filter`，只能写 `card_name`、`name_contains`、`unit_classes`、`faction_id`、`keyword_id`、`prefix`、罪孽、`cost` 和 `generated_by`，按入场那一刻的卡面判断。

```json
{"test":"compare","left":{"stat":"friendly_units_entered_this_game","unit_filter":{"keyword_id":"core.guard"}},"cmp":"gte","right":3}
```

## 有击杀就重复（#211）

`repeat_while_killed` 先结算一遍里面的效果；这一遍的伤害消灭了单位，就再来一遍，直到某一遍没有击杀，或达到 `max_times`（1 到 16，默认 16）。

```json
{"op":"repeat_while_killed","effects":[{"op":"damage","target":"all_enemy_units","amount":1}]}
```

- 里面写 1 到 4 个效果，至少有一个 `damage` 或 `scatter_damage`，不能再套一层。
- 每遍之间先处理阵亡，阵亡效果召唤出来的单位也会被下一遍打到。

## 贯通（#217）

`core.overflow` 第 1 版，单位和指令都能带，也可以用 `grant_keyword` 授予单位。

- 只有单位的主动攻击和指令的伤害会溢出。反击、交战效果（`fight`）、失控行为和单位能力不会。
- 溢出量 = 重甲和减伤之后的伤害 − 目标剩余防御力。之后仍受敌方总部自己的减伤影响，并触发总部受伤时机。
- 目标免疫、伤害为 0，或因复生、复活没有死亡时，没有溢出。
- 指令打多个目标时逐个计算。多个贯通不叠加。法力强化加的伤害也会溢出。

## 自由漫射（#218）

效果 `scatter_damage`：`amount` 点伤害（1 到 30）逐点随机打向 `random_enemy_target`（含总部）或 `random_enemy_unit`。每点单独结算，目标死亡后不再参与；没有目标时剩下的点数作废。后面可以接 `if_killed`。随机到免疫目标时，这一点照样消耗。

词条 `standard.free_scatter`（参数 `n`，1 到 20）就是登场时对敌方目标造成 n 点：

```json
{"id":"standard.free_scatter","version":1,"params":{"n":5}}
```

## 法力强化（#219）

`core.spell_power` 第 1 版，参数 `n` 1 到 10，只能写在单位卡面上。

- 在场时，己方每张指令造成的总伤害 +n，多个来源相加。
- 单目标直接 +n；多目标时额外的每一点随机给其中一个目标；重复多次的伤害，每一点随机落在其中一次；漫射则多 n 点。
- 一张指令只加一次，由第一个造成伤害的效果用掉。
- 不影响攻击、反制、单位能力、延迟效果，也不增加对己方总部的伤害。

## 穿刺（#223）

`core.pierce` 第 1 版，只用于单位，可以授予。主动攻击敌方单位时，先使目标本回合失去守护、烟幕和全部重甲，再结算攻击。

- 选择攻击目标仍按正常规则，守护照样限制目标。
- 不移除伏击、免疫、庇护、复生。攻击总部时没有作用。
- 回合结束时恢复；本回合后来新获得的守护、烟幕、重甲照常生效。

`remove_keyword` 也可以写 `"duration":"end_of_turn"`，只移除到回合结束；不写则和以前一样一直移除。

## 复活（#196）

`core.resurrect` 第 1 版，参数 `n` 1 到 10，只能写在单位卡面上。被消灭或受到致命伤害时，消耗 1 次，恢复到卡面初始状态并留在原位置。

- 清除伤害、强化、减益、授予的词条和能力、层数、装备和压制，攻击和移动次数也重新计算。
- 不算入场，也不算阵亡：不触发登场、召唤、入场和阵亡效果，不重新等待部署。
- 致命伤害先由复生处理，复生用掉后才轮到复活；复活不会让用掉的复生恢复。
- 被消灭时先看庇护，再看复活。被抑制时不生效。移除、返回手牌不会触发复活。
- 剩余次数是层数「复活」，会显示在单位上，其他卡可以读取或增减。

## 连击与首发（#220 #221）

前提 `{"test":"combo"}`：本回合此前己方成功打出过同类型的牌（单位或指令）。前提 `{"test":"first_card"}`：本牌是己方本回合成功打出的第一张单位或指令。

- 被反制取消的指令、伏置的反制和本牌自身都不算。
- 只能写在单位和指令的 `on_play` 效果组里，可以和其他前提组合。

词条 `standard.combo`「连击」和 `standard.opener`「首发」由每张卡填写效果，前提里必须有对应的测试：

```json
{"id":"standard.combo","version":1,"params":{},"abilities":[
  {"trigger":"on_play","premise":{"test":"combo"},"effects":[{"op":"draw","player":"owner","amount":1}]}]}
```
