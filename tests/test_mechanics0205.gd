extends "res://tests/test_mechanics0202.gd"
## Run: godot --headless --path . --script tests/test_mechanics0205.gd
## Covers issues handled in 0.20.5: #195 #196 #205 #206 #207 #208 #211 #217 #218 #219 #220 #221 #223
## (docs/cards/MECHANICS_0205.md).

func _initialize() -> void:
	_token_filter_and_events()
	_once_per_turn_events()
	_cost_parity_and_history()
	_hq_damaged()
	_guarded_filter()
	_entered_history()
	_repeat_while_killed()
	_overflow_keyword()
	_scatter()
	_spell_power_keyword()
	_combo_and_opener()
	_pierce_keyword()
	_resurrect_keyword()
	_hidden_records()
	_rejections()
	print("MECHANICS 0205: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

# --- fixtures -----------------------------------------------------------------

func _registry() -> Array:
	var result := super()
	for name in ["free_scatter", "combo", "opener"]:
		result.append(JSON.parse_string(FileAccess.get_file_as_string("res://docs/cards/registered/standard_%s.json" % name)))
	return result

func _word(id: String, params := {}) -> Dictionary:
	return {"id": id, "version": 1, "params": params}

func _soldier(name: String, attack: int, health: int, keywords: Array = [], abilities: Array = []) -> Dictionary:
	var spec := _unit_spec(name, "tank", attack, health)
	spec.keywords = keywords
	spec.abilities = abilities
	return spec

func _place(g: RefCounted, seat: int, spec: Dictionary, row := "support") -> Dictionary:
	var card := _compile_kw(spec)
	if not card.ok: return {}
	var unit: Dictionary = g._new_unit(seat, card)
	unit.born_turn = int(g.state.turn) - 1
	if row == "front":
		g._remove_from_line(unit)
		unit.row = "front"
		g._position_unit(unit)
	g._reset_budget()
	g._initialize_innate_rules(unit)
	g._recompute(unit)
	_tracked.append([g, unit])
	return unit

func _cast(g: RefCounted, seat: int, effects: Array, extra := {}, target := -1) -> String:
	var spec := _order_with("测试指令", effects)
	spec.cost = 0
	spec.merge(extra, true)
	return _play_compiled(g, seat, _compile_kw(spec), target)

## An action replaces the state, so units handed out by _place are refreshed after each one.
var _tracked: Array = []

func _sync() -> void:
	for pair in _tracked:
		var now: Dictionary = pair[0]._unit(int(pair[1].uid))
		if now.is_empty(): pair[1]["hp"] = 0
		elif not is_same(now, pair[1]): pair[1].merge(now.duplicate(true), true)

func _play_compiled(g: RefCounted, seat: int, card: Dictionary, target := -1) -> String:
	var error: String = super(g, seat, card, target)
	_sync()
	return error

func _run_effect(g: RefCounted, effect: Dictionary, context: Dictionary) -> void:
	super(g, effect, context)
	_sync()

func _hq(g: RefCounted, seat: int) -> int:
	return int(g.state.players[seat].hp)

func _hit(target: String, amount: Variant) -> Dictionary:
	return {"op": "damage", "target": target, "amount": amount}

func _attack_unit(g: RefCounted, seat: int, from: Dictionary, to: int) -> String:
	var error: String = g.apply_action(seat, {"type": "attack", "uid": int(from.uid), "target_uid": to})
	_check(error.is_empty(), "attack %d: %s" % [to, error])
	_sync()
	return error

func _pass(g: RefCounted) -> void:
	var error: String = g.apply_action(int(g.state.active_player), {"type": "end_turn"})
	_check(error.is_empty(), "end turn: " + error)
	for player in g.state.players: player.credits = 12
	_sync()

const HIGH := 12
const GAIN := {"op": "gain_hq_defense", "player": "owner", "amount": 1}

# --- #195 衍生单位 -------------------------------------------------------------

func _token_filter_and_events() -> void:
	var g := _game()
	var seat := _rich(g)
	var token := {"token_id": "t", "name": "衍生兵", "unit_class": "infantry", "attack": 1, "health": 4, "keywords": []}
	var listener := _place(g, seat, _soldier("观察者", 1, 5, [], [
		{"trigger": "own_token_unit_summoned", "effects": [{"op": "modify_stats", "target": "self", "attack_delta": 1, "health_delta": 0, "duration": "battle"}]},
		{"trigger": "own_token_unit_deployed", "effects": [{"op": "modify_stats", "target": "self", "attack_delta": 0, "health_delta": 1, "duration": "battle"}]}]))
	var foe := _place(g, 1 - seat, _soldier("对面观察者", 1, 5, [], [{"trigger": "enemy_token_unit_summoned", "effects": [{"op": "modify_stats", "target": "self", "attack_delta": 2, "health_delta": 0, "duration": "battle"}]}]))
	_check(_cast(g, seat, [{"op": "summon", "token_id": "t", "amount": 2, "row": "support"}], {"tokens": [token]}).is_empty(), "summon tokens (#195)")
	_check(int(listener.attack) == 3 and int(listener.max_hp) == 5, "each summoned token is heard once, as summoned only: %d/%d" % [listener.attack, listener.max_hp])
	_check(int(foe.attack) == 5, "the other side hears it as enemy_token_unit_summoned: %d" % foe.attack)
	var tokens: Array = g.state.units.filter(func(u): return g._unit_definition(u).name == "衍生兵")
	_check(_cast(g, seat, [{"op": "damage", "target": "all_friendly_units", "amount": 1, "unit_filter": {"generated_by": "token"}}]).is_empty() and tokens.all(func(u): return int(g._unit(int(u.uid)).hp) == 3) and int(listener.hp) == 5, "generated_by token picks tokens only")
	# A real card is not a token when it enters.
	var before := int(listener.attack) * 100 + int(listener.max_hp)
	var real := _soldier("正常单位", 1, 1)
	real.cost = 1
	_play_compiled(g, seat, _compile_kw(real))
	_check(int(listener.attack) * 100 + int(listener.max_hp) == before, "an ordinary deployment is not a token event")
	# A token card created in hand and played is deployed.
	g.state.units = g.state.units.filter(func(u): return int(u.uid) == int(listener.uid) or int(u.owner) != seat)
	_check(_cast(g, seat, [{"op": "create_card", "player": "owner", "token_id": "t", "amount": 1}], {"tokens": [token]}).is_empty(), "create a token card")
	var entry: Dictionary = g.state.players[seat].hand.back()
	g.apply_action(seat, {"type": "play", "hand_id": entry.instance_id, "target_uid": -1})
	_sync()
	_check(int(listener.attack) == 3 and int(listener.max_hp) == 6, "a token played from hand is deployed: %d/%d" % [listener.attack, listener.max_hp])
	# Two summoners answering each other must not loop.
	var g2 := _game()
	var seat2 := _rich(g2)
	var maker := _soldier("连锁者", 1, 5, [], [{"trigger": "own_token_unit_summoned", "effects": [{"op": "summon", "token_id": "t", "amount": 1, "row": "support"}]}])
	maker.tokens = [token]
	_place(g2, seat2, maker)
	_check(_cast(g2, seat2, [{"op": "summon", "token_id": "t", "amount": 1, "row": "support"}], {"tokens": [token]}).is_empty(), "a chain of token summons ends")
	_check(g2.state.units.size() == 3, "a token ability does not set off token abilities again: %d" % g2.state.units.size())

# --- #205 每回合首次 ------------------------------------------------------------

func _once_per_turn_events() -> void:
	var g := _game()
	var seat := _rich(g)
	var first := _place(g, seat, _soldier("甲", 2, 5), "front")
	var second := _place(g, seat, _soldier("乙", 2, 5), "front")
	var watch := {"op": "schedule", "trigger": "next_own_unit_attacked_hq", "repeat": "each_turn", "lifetime": "match", "effects": [{"op": "modify_stats", "target": "trigger_unit", "attack_delta": 1, "health_delta": 0, "duration": "battle"}]}
	_check(_cast(g, seat, [watch]).is_empty(), "each_turn takes an event trigger (#205)")
	_attack_unit(g, seat, first, -1)
	_attack_unit(g, seat, second, -1)
	_check(int(first.attack) == 3 and int(second.attack) == 2, "only the first attack of the turn counts, and trigger_unit is the attacker: %d %d" % [first.attack, second.attack])
	_pass(g)
	_pass(g)
	_attack_unit(g, seat, second, -1)
	_check(int(second.attack) == 3, "it is ready again next turn")

# --- #206 费用奇偶 --------------------------------------------------------------

func _cost_parity_and_history() -> void:
	var g := _game()
	var seat := _rich(g)
	g.state.players[seat].hand = []
	var odd := _order_with("奇数", [GAIN]); odd.cost = 3
	var even := _order_with("偶数", [GAIN]); even.cost = 4
	var odd_id := _hand_compiled(g, seat, _compile_kw(odd))
	var even_id := _hand_compiled(g, seat, _compile_kw(even))
	_check(_cast(g, seat, [{"op": "modify_hand_cost", "selection": "all", "cost_delta": -1, "duration": "hand", "filter": {"cost_parity": "odd"}}]).is_empty(), "cost_parity in a hand filter (#206)")
	var entries := {}
	for entry in g.state.players[seat].hand: entries[entry.instance_id] = g.play_cost(seat, entry.card)
	_check(int(entries[odd_id]) == 2 and int(entries[even_id]) == 4, "only the odd card is cheaper: %s" % [entries])
	# Printed cost decides, so a second pass still finds the discounted card odd.
	_cast(g, seat, [{"op": "modify_hand_cost", "selection": "all", "cost_delta": -1, "duration": "hand", "filter": {"cost_parity": "odd"}}])
	for entry in g.state.players[seat].hand: entries[entry.instance_id] = g.play_cost(seat, entry.card)
	_check(int(entries[odd_id]) == 1 and int(entries[even_id]) == 4, "parity is read from the printed cost")
	g.apply_action(seat, {"type": "play", "hand_id": odd_id, "target_uid": -1})
	g.apply_action(seat, {"type": "play", "hand_id": even_id, "target_uid": -1})
	var count := func(filter: Dictionary) -> int: return g._effect_value({"stat": "friendly_cards_played_this_game", "filter": filter}, {"owner": seat, "uid": -1})
	_check(count.call({"cost_parity": "odd"}) == 1 and count.call({"cost_parity": "even"}) == 3 and count.call({"kind": "order"}) == 4 and count.call({"kind": "unit"}) == 0, "cards played this game are counted by filter")
	_check(g._effect_value({"stat": "enemy_cards_played_this_game"}, {"owner": 1 - seat, "uid": -1}) == 4, "the other side sees them as enemy cards")
	var pact := _order_with("整局盟约", [{"op": "gain_hq_defense", "player": "owner", "amount": 5}])
	pact.cost = 0
	pact.abilities[0]["premise"] = {"test": "compare", "left": {"stat": "friendly_cards_played_this_game", "filter": {"cost_parity": "odd"}}, "cmp": "gte", "right": 1}
	var before := _hq(g, seat)
	_play_compiled(g, seat, _compile_kw(pact))
	_check(_hq(g, seat) == before + 5, "the count works in a premise")

# --- #207 总部受伤、被守护 --------------------------------------------------------

func _hq_damaged() -> void:
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	var watcher := _place(g, seat, _soldier("观战者", 2, 9, [], [{"trigger": "enemy_hq_damaged", "effects": [{"op": "modify_stats", "target": "self", "attack_delta": {"stat": "event_damage"}, "health_delta": 0, "duration": "battle"}]}]), "front")
	var owner_side := _place(g, foe, _soldier("守家", 1, 9, [], [{"trigger": "own_hq_damaged", "effects": [{"op": "modify_stats", "target": "self", "attack_delta": 1, "health_delta": 0, "duration": "battle"}]}]))
	_check(_cast(g, seat, [_hit("enemy_hq", 3)]).is_empty(), "damage the headquarters with an order (#207)")
	_check(int(watcher.attack) == 5 and int(owner_side.attack) == 2, "order damage is heard on both sides with its amount: %d %d" % [watcher.attack, owner_side.attack])
	_attack_unit(g, seat, watcher, -1)
	_check(int(watcher.attack) == 10 and int(owner_side.attack) == 3, "an attack on the headquarters is heard too: %d" % watcher.attack)
	_check(_hq(g, foe) == 20 - 3 - 5, "the headquarters took both hits: %d" % _hq(g, foe))
	# First time each own turn: two resources that may exceed the slots.
	var g2 := _game()
	var seat2 := _rich(g2)
	_check(_cast(g2, seat2, [{"op": "schedule", "trigger": "next_enemy_hq_damaged", "repeat": "each_turn", "during": "own_turn", "lifetime": "match", "effects": [GAIN]}]).is_empty(), "schedule on enemy headquarters damage")
	var hp := _hq(g2, seat2)
	_cast(g2, seat2, [_hit("enemy_hq", 1)])
	_cast(g2, seat2, [_hit("enemy_hq", 1)])
	_check(_hq(g2, seat2) == hp + 1, "once per turn")
	_pass(g2)
	_cast(g2, 1 - seat2, [_hit("own_hq", 1)])
	_check(_hq(g2, seat2) == hp + 1, "not during the other player's turn")
	_pass(g2)
	_cast(g2, seat2, [_hit("enemy_hq", 1)])
	_check(_hq(g2, seat2) == hp + 2, "again on the next own turn")
	# A headquarters-damage ability that damages a headquarters does not answer itself.
	var g3 := _game()
	var seat3 := _rich(g3)
	_place(g3, seat3, _soldier("回响", 1, 5, [], [{"trigger": "enemy_hq_damaged", "effects": [_hit("enemy_hq", 1)]}]))
	_check(_cast(g3, seat3, [_hit("enemy_hq", 1)]).is_empty() and _hq(g3, 1 - seat3) == 18, "no endless echo: %d" % _hq(g3, 1 - seat3))

func _guarded_filter() -> void:
	var g := _game()
	var seat := _rich(g)
	var guard_word := {"id": "core.guard", "version": 2, "params": {}}
	var a := _place(g, seat, _soldier("左守", 1, 5, [guard_word]), "front")
	var b := _place(g, seat, _soldier("中间", 1, 5), "front")
	var c := _place(g, seat, _soldier("右守", 1, 5, [guard_word]), "front")
	var line: Array = [int(a.uid), int(b.uid), int(c.uid)]
	var guards := {}
	for unit in [a, b, c]: guards[g._unit_definition(unit).name] = g.guard_count(unit)
	for unit in [a, b, c]: unit.damage_taken = 3; g._recompute(unit)
	var heal := {"op": "heal", "target": "all_friendly_units", "amount": 1}
	_check(_cast(g, seat, [heal.merged({"unit_filter": {"guarded_by": {"cmp": "gte", "value": 1}}}), heal.merged({"unit_filter": {"guarded_by": {"cmp": "gte", "value": 2}}})]).is_empty(), "an order picks guarded units (#207)")
	for unit in [a, b, c]: _check(int(unit.hp) == 2 + mini(2, g.guard_count(unit)), "%s guarded by %d heals that much, line %s: %d" % [g._unit_definition(unit).name, g.guard_count(unit), line, unit.hp])
	_check(g.guard_count(b) == 2 and g.guard_count(a) == 0, "a unit beside a guard is guarded: %s" % [guards])

# --- #208 本局入场计数 -----------------------------------------------------------

func _entered_history() -> void:
	var g := _game()
	var seat := _rich(g)
	var guard_word := {"id": "core.guard", "version": 2, "params": {}}
	var token := {"token_id": "t", "name": "守护兵", "unit_class": "infantry", "attack": 1, "health": 1, "keywords": [guard_word]}
	_cast(g, seat, [{"op": "summon", "token_id": "t", "amount": 2, "row": "support"}], {"tokens": [token]})
	var deployed := _soldier("守护坦克", 1, 1, [guard_word])
	deployed.cost = 1
	_play_compiled(g, seat, _compile_kw(deployed))
	var plain := _soldier("普通坦克", 1, 1)
	plain.cost = 1
	_play_compiled(g, seat, _compile_kw(plain))
	_cast(g, seat, [{"op": "destroy", "target": "all_friendly_units"}])
	_check(g.state.units.is_empty(), "the board is empty again")
	var count := func(filter: Variant) -> int: return g._effect_value({"stat": "friendly_units_entered_this_game"}.merged({"unit_filter": filter} if filter != null else {}), {"owner": seat, "uid": -1})
	_check(count.call({"keyword_id": "core.guard"}) == 3 and count.call(null) == 4, "units that entered are counted after they died (#208): %d %d" % [count.call({"keyword_id": "core.guard"}), count.call(null)])
	_check(count.call({"generated_by": "token"}) == 2 and count.call({"unit_classes": ["tank"]}) == 2 and count.call({"card_name": "普通坦克"}) == 1, "and by token, class and name")
	_check(g._effect_value({"stat": "enemy_units_entered_this_game"}, {"owner": seat, "uid": -1}) == 0, "the other side has none")
	var pact := _order_with("守护盟约", [GAIN])
	pact.abilities[0]["premise"] = {"test": "compare", "left": {"stat": "friendly_units_entered_this_game", "unit_filter": {"keyword_id": "core.guard"}}, "cmp": "gte", "right": 3}
	var text := Runtime.rules_text(_compile_kw(pact))
	_check(text.contains("守护"), "rules text names the filter: " + text)

# --- #211 交叉火力 --------------------------------------------------------------

func _repeat_while_killed() -> void:
	var fire := [{"op": "repeat_while_killed", "effects": [_hit("all_enemy_units", 1)]}]
	for case in [[[5], 1], [[1, 5], 2], [[1, 2, 5], 3], [[1, 3, 5], 2], [[1, 2, 3], 3]]:
		var g := _game()
		var seat := _rich(g)
		var units: Array = case[0].map(func(health): return _place(g, 1 - seat, _soldier("靶%d" % health, 1, health)))
		_check(_cast(g, seat, fire).is_empty(), "play 交叉火力 (#211)")
		for unit in units:
			var health := int(g._unit_definition(unit).health)
			_check(_alive(g, unit) == (health > case[1]) and (health <= case[1] or int(unit.hp) == health - case[1]), "%s passes on %s leave %d with %d" % [case[1], case[0], health, unit.hp])
	var g2 := _game()
	var seat2 := _rich(g2)
	for health in [1, 2, 3]: _place(g2, 1 - seat2, _soldier("靶", 1, health))
	_cast(g2, seat2, [{"op": "repeat_while_killed", "max_times": 2, "effects": [_hit("all_enemy_units", 1)]}])
	_check(g2.state.units.size() == 1 and int(g2.state.units[0].hp) == 1, "max_times stops it early")

# --- #217 贯通 -----------------------------------------------------------------

func _overflow_keyword() -> void:
	var over := [_word("core.overflow")]
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	var weak := _place(g, foe, _soldier("二血", 3, 2))
	_check(_cast(g, seat, [_hit("chosen", 5)], {"keywords": over, "play_target": {"side": "enemy", "row": "any"}}, int(weak.uid)).is_empty(), "an order may have 贯通 (#217)")
	_check(not _alive(g, weak) and _hq(g, foe) == 17, "3 points pass on to the headquarters: %d" % _hq(g, foe))
	for health in [1, 3]: _place(g, foe, _soldier("群", 1, health))
	_cast(g, seat, [_hit("all_enemy_units", 4)], {"keywords": over})
	_check(_hq(g, foe) == 17 - 3 - 1, "each target overflows on its own: %d" % _hq(g, foe))
	# Attack, with heavy armor taken off first; the listener hears it.
	var g2 := _game()
	var seat2 := _rich(g2)
	var foe2 := 1 - seat2
	var ram := _place(g2, seat2, _soldier("破城", 6, 9, over), "front")
	var ear := _place(g2, seat2, _soldier("听众", 1, 9, [], [{"trigger": "enemy_hq_damaged", "effects": [GAIN]}]))
	var armored := _place(g2, foe2, _soldier("重甲兵", 2, 3))
	_run_effect(g2, {"op": "modify_stacks", "target": "self", "stack": "heavy_armor", "amount": 1, "duration": "battle"}, g2._context(foe2, int(armored.uid), armored.card))
	var hp := _hq(g2, seat2)
	_check(_attack_unit(g2, seat2, ram, int(armored.uid)).is_empty(), "attack with 贯通")
	_check(_hq(g2, foe2) == 20 - 2 and _hq(g2, seat2) == hp + 1 and _alive(g2, ear), "damage after armor minus health, heard as headquarters damage: %d" % _hq(g2, foe2))
	# Retaliation, unit abilities and immune targets do not overflow.
	var g3 := _game()
	var seat3 := _rich(g3)
	var foe3 := 1 - seat3
	var small := _place(g3, seat3, _soldier("小兵", 1, 1), "front")
	var wall := _place(g3, foe3, _soldier("反击墙", 6, 9, over))
	_attack_unit(g3, seat3, small, int(wall.uid))
	_check(not _alive(g3, small) and _hq(g3, seat3) == 20, "retaliation does not overflow")
	var ghost := _place(g3, foe3, _soldier("免疫者", 1, 1, [_word("core.immune")]))
	_cast(g3, seat3, [_hit("all_enemy_units", 3)], {"keywords": over})
	_check(_hq(g3, foe3) == 20 and _alive(g3, ghost), "an immune target gives nothing: %d" % _hq(g3, foe3))
	var caller := _soldier("技能者", 1, 5, over, [{"trigger": "on_play", "effects": [_hit("all_enemy_units", 10)]}])
	caller.cost = 1
	_play_compiled(g3, seat3, _compile_kw(caller))
	_check(not _alive(g3, wall) and _hq(g3, foe3) == 20, "a unit's own ability does not overflow: %d" % _hq(g3, foe3))
	# Granted for the turn.
	var g4 := _game()
	var seat4 := _rich(g4)
	var given := _place(g4, seat4, _soldier("受援", 5, 5), "front")
	var prey := _place(g4, 1 - seat4, _soldier("猎物", 1, 2))
	_cast(g4, seat4, [{"op": "grant_keyword", "target": "all_friendly_units", "keyword_id": "core.overflow", "keyword_version": 1, "duration": "end_of_turn"}])
	_attack_unit(g4, seat4, given, int(prey.uid))
	_check(_hq(g4, 1 - seat4) == 17, "贯通 can be granted")

# --- #218 自由漫射 --------------------------------------------------------------

func _scatter() -> void:
	for seed_value in range(1, 9):
		var g := _game(seed_value)
		var seat := _rich(g)
		var foe := 1 - seat
		var units := [_place(g, foe, _soldier("一", 1, 1)), _place(g, foe, _soldier("二", 1, 2)), _place(g, foe, _soldier("三", 1, 9))]
		var card := _order_with("漫射", [])
		card.abilities = []
		card.cost = 0
		card.keywords = [_word("standard.free_scatter", {"n": 7})]
		_check(_play_compiled(g, seat, _compile_kw(card)).is_empty(), "play 自由漫射 7 (#218)")
		var total := 20 - _hq(g, foe)
		for unit in units: total += int(g._unit_definition(unit).health) - maxi(0, int(unit.hp))
		_check(total == 7, "exactly 7 points land, seed %d: %d" % [seed_value, total])
	var text := Runtime.rules_text(_compile_kw(_order_with("文本", [{"op": "scatter_damage", "target": "random_enemy_unit", "amount": 3}])))
	_check(text.contains("3"), "rules text for scatter: " + text)
	var g2 := _game()
	var seat2 := _rich(g2)
	var only := _place(g2, 1 - seat2, _soldier("独苗", 1, 2))
	_check(_cast(g2, seat2, [{"op": "scatter_damage", "target": "random_enemy_unit", "amount": 6}, {"op": "if_killed", "effects": [GAIN]}]).is_empty() and not _alive(g2, only), "points left over with no target are lost")
	_check(_hq(g2, 1 - seat2) == 20 and _hq(g2, seat2) == 21, "units only, and if_killed reads it")

# --- #219 法力强化 --------------------------------------------------------------

func _spell_power_keyword() -> void:
	var boosted := func(n: Array) -> Array:
		var g := _game()
		var seat := _rich(g)
		for value in n: _place(g, seat, _soldier("法师", 1, 5, [_word("core.spell_power", {"n": value})]))
		return [g, seat]
	var made: Array = boosted.call([2, 1])
	var g: RefCounted = made[0]
	var seat: int = made[1]
	var foe := 1 - seat
	_check(_cast(g, seat, [_hit("enemy_hq", 3)]).is_empty() and _hq(g, foe) == 14, "3 + 2 + 1 to one target (#219): %d" % _hq(g, foe))
	# Several targets, several passes and scattered points all gain N in total.
	var units := [_place(g, foe, _soldier("甲", 1, HIGH)), _place(g, foe, _soldier("乙", 1, HIGH)), _place(g, foe, _soldier("丙", 1, HIGH))]
	var lost := func() -> int: return units.map(func(u): return HIGH - int(u.hp)).reduce(func(a, b): return a + b, 0)
	_cast(g, seat, [_hit("all_enemy_units", 2)])
	_check(lost.call() == 2 * 3 + 3, "all targets together take N more: %d" % lost.call())
	var volley := _order_with("连射", [_hit("random_enemy_unit", 1)])
	volley.cost = 0
	volley.abilities[0]["repeat"] = 4
	_play_compiled(g, seat, _compile_kw(volley))
	_check(lost.call() == 9 + 4 + 3, "a repeated hit gains N once: %d" % lost.call())
	_cast(g, seat, [{"op": "scatter_damage", "target": "random_enemy_unit", "amount": 5}])
	_check(lost.call() == 16 + 5 + 3, "scattered damage gains N: %d" % lost.call())
	_cast(g, seat, [_hit("random_enemy_unit", 1), _hit("random_enemy_unit", 1)])
	_check(lost.call() == 24 + 2 + 3, "two separate effects share one N: %d" % lost.call())
	# Not attacks, unit abilities, counters, delayed effects or the opponent's orders.
	var hp := _hq(g, seat)
	_pass(g)
	_cast(g, foe, [_hit("enemy_hq", 1)])
	_check(_hq(g, seat) == hp - 1, "the opponent's orders are not boosted")
	_pass(g)
	hp = _hq(g, foe)
	var caller := _soldier("射手", 1, 5, [], [{"trigger": "on_play", "effects": [_hit("enemy_hq", 1)]}])
	caller.cost = 1
	_play_compiled(g, seat, _compile_kw(caller))
	_check(_hq(g, foe) == hp - 1, "unit abilities are not boosted: %d" % (hp - _hq(g, foe)))
	hp = _hq(g, foe)
	_cast(g, seat, [{"op": "schedule", "trigger": "next_enemy_hq_damaged", "lifetime": "match", "effects": [_hit("enemy_hq", 1)]}])
	_cast(g, seat, [_hit("enemy_hq", 1)])
	_check(_hq(g, foe) == hp - 4 - 1, "a delayed effect is not boosted: %d" % (hp - _hq(g, foe)))
	hp = _hq(g, seat)
	_cast(g, seat, [_hit("own_hq", 1)])
	_check(_hq(g, seat) == hp - 1, "damage to one's own headquarters is not boosted")
	var none: Array = boosted.call([])
	_cast(none[0], none[1], [_hit("enemy_hq", 3)])
	_check(_hq(none[0], 1 - none[1]) == 17, "nothing without the keyword")

# --- #220 连击  #221 首发 --------------------------------------------------------

func _combo_and_opener() -> void:
	var conditional := func(kind: String, word: String, test: String) -> Dictionary:
		var spec := _order_with(word, [GAIN]) if kind == "order" else _soldier(word, 1, 1, [], [{"trigger": "on_play", "effects": [GAIN]}])
		spec.cost = 1
		var reference := _word("standard." + word)
		reference["abilities"] = [{"trigger": "on_play", "premise": {"test": test}, "effects": [GAIN]}]
		spec.keywords = [reference]
		spec.abilities = []
		return _compile_kw(spec)
	var filler := func(kind: String) -> Dictionary:
		var spec := _order_with("垫牌", [{"op": "draw", "player": "owner", "amount": 1}]) if kind == "order" else _soldier("垫兵", 1, 1)
		spec.cost = 1
		return _compile_kw(spec)
	for kind in ["order", "unit"]:
		for case in [[[], false, true], [["order"], kind == "order", false], [["unit"], kind == "unit", false], [["order", "unit"], true, false]]:
			for word in [["combo", "combo", case[1]], ["opener", "first_card", case[2]]]:
				var g := _game()
				var seat := _rich(g)
				for before in case[0]: _play_compiled(g, seat, filler.call(before))
				var hp := _hq(g, seat)
				_check(_play_compiled(g, seat, conditional.call(kind, word[0], word[1])).is_empty(), "play %s" % word[0])
				_check((_hq(g, seat) == hp + 1) == word[2], "%s %s after %s: %s (#220 #221)" % [kind, word[0], case[0], word[2]])
	# A canceled order and a placed counter do not count; last turn does not either.
	var g2 := _game()
	var seat2 := _rich(g2)
	var foe2 := 1 - seat2
	var stop := _reactive("取消", "enemy_order_played", null, [{"op": "cancel_action"}])
	_arm(g2, foe2, stop)
	_play_compiled(g2, seat2, filler.call("order"))
	_check(not _armed(g2, foe2, "取消"), "the counter canceled the first order")
	var trap := _reactive("伏置", "enemy_unit_deployed", null, [_hit("trigger_unit", 1)])
	_play_compiled(g2, seat2, _compile_kw(trap))
	var hp2 := _hq(g2, seat2)
	_play_compiled(g2, seat2, conditional.call("order", "combo", "combo"))
	_check(_hq(g2, seat2) == hp2, "a canceled order is no predecessor for 连击")
	var g3 := _game()
	var seat3 := _rich(g3)
	_arm(g3, 1 - seat3, _reactive("取消", "order_played", {"side": "enemy"}, [{"op": "cancel_action"}]))
	_play_compiled(g3, seat3, filler.call("order"))
	_play_compiled(g3, seat3, _compile_kw(trap))
	var hp3 := _hq(g3, seat3)
	_play_compiled(g3, seat3, conditional.call("order", "opener", "first_card"))
	_check(_hq(g3, seat3) == hp3 + 1, "首发 still open after a canceled order and a placed counter")
	_pass(g3)
	_pass(g3)
	hp3 = _hq(g3, seat3)
	_play_compiled(g3, seat3, conditional.call("order", "opener", "first_card"))
	_check(_hq(g3, seat3) == hp3 + 1, "首发 is per turn")

# --- #223 穿刺 -----------------------------------------------------------------

func _pierce_keyword() -> void:
	var guard_word := {"id": "core.guard", "version": 2, "params": {}}
	var armor := {"op": "modify_stacks", "target": "self", "stack": "heavy_armor", "amount": 2, "duration": "battle"}
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	var spear := _place(g, seat, _soldier("长矛", 3, 9, [_word("core.pierce")]), "front")
	var wall := _place(g, foe, _soldier("铁壁", 1, 9, [guard_word]))
	var beside := _place(g, foe, _soldier("被护者", 1, 9))
	_run_effect(g, armor, g._context(foe, int(wall.uid), wall.card))
	_check(int(wall.stacks.heavy_armor) == 2 and g.guard_active(wall), "the target starts with armor and guard (#223)")
	if g.guard_count(beside) > 0: _check(not int(beside.uid) in g.legal_targets(seat, {"type": "attack", "uid": int(spear.uid)}), "guard still limits what can be chosen")
	_check(_attack_unit(g, seat, spear, int(wall.uid)).is_empty(), "attack with 穿刺")
	_check(int(wall.hp) == 6, "armor is gone before damage: %d" % wall.hp)
	_check(not g.guard_active(wall) and int(wall.stacks.heavy_armor) == 0, "guard and armor are off for the turn")
	_run_effect(g, armor, g._context(foe, int(wall.uid), wall.card))
	_check(int(wall.stacks.heavy_armor) == 2, "armor gained afterwards counts")
	_pass(g)
	_check(g.guard_active(wall) and int(wall.stacks.heavy_armor) == 4, "both come back when the turn ends: %d" % wall.stacks.heavy_armor)
	# Shelter stays.
	var g2 := _game()
	var seat2 := _rich(g2)
	var spear2 := _place(g2, seat2, _soldier("长矛", 3, 9, [_word("core.pierce")]), "front")
	var kept := _place(g2, 1 - seat2, _soldier("庇护者", 1, 9, [_word("standard.shelter", {"n": 1})]))
	_run_effect(g2, {"op": "set_stacks", "target": "self", "stack": "庇护", "amount": 1, "duration": "battle"}, g2._context(1 - seat2, int(kept.uid), kept.card))
	_attack_unit(g2, seat2, spear2, int(kept.uid))
	_check(g2.stack_count(kept, "庇护") == 1, "庇护 is not touched")
	# remove_keyword for the turn only.
	_cast(g2, seat2, [{"op": "grant_keyword", "target": "all_friendly_units", "keyword_id": "core.guard", "keyword_version": 2, "duration": "battle"}, {"op": "remove_keyword", "target": "all_friendly_units", "keyword_id": "core.guard", "duration": "end_of_turn"}])
	_check(not g2._has_keyword(spear2, "core.guard"), "a keyword can be removed for the turn")
	_pass(g2)
	_check(g2._has_keyword(spear2, "core.guard"), "and returns at its end")

# --- #196 复活 -----------------------------------------------------------------

func _resurrect_keyword() -> void:
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	var phoenix := _place(g, seat, _soldier("凤凰", 2, 4, [_word("core.resurrect", {"n": 2})], [{"trigger": "on_death", "effects": [GAIN]}]))
	_check(g.stack_count(phoenix, "复活") == 2, "the counter shows N (#196)")
	_cast(g, seat, [{"op": "modify_stats", "target": "all_friendly_units", "attack_delta": 3, "health_delta": 3, "duration": "battle"}, {"op": "grant_keyword", "target": "all_friendly_units", "keyword_id": "core.guard", "keyword_version": 2, "duration": "battle"}])
	_check(int(phoenix.attack) == 5 and int(phoenix.hp) == 7, "it is enhanced first")
	var uid := int(phoenix.uid)
	var slot := _slot(g, phoenix)
	var hp := _hq(g, seat)
	var born: int = int(phoenix.born_turn)
	_check(_cast(g, seat, [{"op": "destroy", "target": "all_friendly_units"}]).is_empty() and _alive(g, phoenix), "destroy is stopped")
	_check(int(phoenix.attack) == 2 and int(phoenix.hp) == 4 and not g._has_keyword(phoenix, "core.guard"), "back to the printed card: %d/%d" % [phoenix.attack, phoenix.hp])
	_check(g.stack_count(phoenix, "复活") == 1 and int(phoenix.uid) == uid and _slot(g, phoenix) == slot and int(phoenix.born_turn) == born, "one use spent, same unit in the same place")
	_cast(g, seat, [_hit("all_friendly_units", 9)])
	_check(_alive(g, phoenix) and int(phoenix.hp) == 4 and g.stack_count(phoenix, "复活") == 0 and _hq(g, seat) == hp, "lethal damage is stopped, no death ability")
	_cast(g, seat, [_hit("all_friendly_units", 9)])
	_check(not _alive(g, phoenix) and _hq(g, seat) == hp + 1, "then it dies as usual")
	# Revive goes first and keeps its own count.
	var g2 := _game()
	var seat2 := _rich(g2)
	var both := _place(g2, seat2, _soldier("双命", 2, 4, [_word("core.resurrect", {"n": 1}), _word("core.revive", {"n": 1})]))
	_cast(g2, seat2, [_hit("all_friendly_units", 9)])
	_check(int(both.hp) == 1 and g2.stack_count(both, "复活") == 1, "复生 answers lethal damage first: %d" % both.hp)
	_cast(g2, seat2, [_hit("all_friendly_units", 9)])
	_check(int(both.hp) == 4 and g2.stack_count(both, "复活") == 0, "then 复活: %d" % both.hp)
	_cast(g2, seat2, [_hit("all_friendly_units", 9)])
	_check(not _alive(g2, both), "复生 is not renewed by 复活")
	# Suppressed units die; combat works too.
	var g3 := _game()
	var seat3 := _rich(g3)
	var foe3 := 1 - seat3
	var quiet := _place(g3, foe3, _soldier("被抑制", 1, 2, [_word("core.resurrect", {"n": 3})]))
	var hunter := _place(g3, seat3, _soldier("猎手", 5, 9, [_word("core.overflow")]), "front")
	_attack_unit(g3, seat3, hunter, int(quiet.uid))
	_check(_alive(g3, quiet) and int(quiet.hp) == 2 and _hq(g3, foe3) == 20, "attack damage is stopped and nothing overflows")
	_cast(g3, seat3, [{"op": "suppress", "target": "all_enemy_units"}])
	_cast(g3, seat3, [{"op": "destroy", "target": "all_enemy_units"}])
	_check(not _alive(g3, quiet), "suppress turns it off")

# --- 其他 ---------------------------------------------------------------------

func _hidden_records() -> void:
	var g := _game()
	var seat := _rich(g)
	_play_compiled(g, seat, _compile_kw(_reactive("秘密反制", "enemy_unit_deployed", null, [_hit("trigger_unit", 1)])))
	_check(JSON.stringify(g.view_for(seat)).contains("秘密反制"), "the owner sees the placed counter")
	_check(not JSON.stringify(g.view_for(1 - seat)).contains("秘密反制"), "the opponent's view never names a placed counter")
	# Fatigue is headquarters damage, and a headquarters card can listen for it.
	var g2 := _game()
	var seat2 := _rich(g2)
	var home := _base("警报总部", "hq")
	home.appearance.emblem = "hq"
	home.merge({"cost": 0, "health": 20, "draw_rule": {"base": 1}}, true)
	home.abilities = [{"trigger": "own_hq_damaged", "effects": [{"op": "modify_stats", "target": "all_friendly_units", "attack_delta": {"stat": "event_damage"}, "health_delta": 0, "duration": "battle"}]}]
	g2.state.players[seat2]["headquarters"] = _compile_kw(home)
	var ear := _place(g2, seat2, _soldier("听众", 1, 5))
	g2.state.players[seat2].deck = []
	var hp := _hq(g2, seat2)
	_check(_cast(g2, seat2, [{"op": "draw", "player": "owner", "amount": 1}]).is_empty(), "draw from an empty deck")
	_check(_hq(g2, seat2) == hp - 1 and int(ear.attack) == 2, "fatigue is heard by the headquarters: %d %d" % [_hq(g2, seat2), ear.attack])

# --- 校验 ---------------------------------------------------------------------

func _rejections() -> void:
	var order := func(effects: Array, extra := {}) -> void:
		var spec := _order_with("应被拒绝", effects)
		spec.merge(extra, true)
		_compile_kw(spec, false)
	order.call([GAIN], {"keywords": [_word("core.pierce")]})
	order.call([GAIN], {"keywords": [_word("core.resurrect", {"n": 1})]})
	order.call([GAIN], {"keywords": [_word("standard.combo")]})
	order.call([GAIN], {"keywords": [_word("standard.opener")]})
	order.call([GAIN], {"keywords": [_word("standard.opener").merged({"abilities": [{"trigger": "on_play", "effects": [GAIN]}]})]})
	order.call([{"op": "schedule", "trigger": "next_own_turn_start", "during": "own_turn", "effects": [GAIN]}])
	order.call([{"op": "repeat_while_killed", "effects": [GAIN]}])
	order.call([{"op": "repeat_while_killed", "effects": [{"op": "repeat_while_killed", "effects": [_hit("all_enemy_units", 1)]}]}])
	order.call([{"op": "scatter_damage", "target": "all_enemy_units", "amount": 2}])
	order.call([{"op": "scatter_damage", "target": "random_enemy_unit", "amount": 31}])
	order.call([{"op": "grant_keyword", "target": "all_friendly_units", "keyword_id": "core.spell_power", "keyword_version": 1, "duration": "battle"}])
	for n in [0, 11]: _compile_kw(_soldier("越界", 1, 1, [_word("core.resurrect", {"n": n})]), false)
	_compile_kw(_soldier("时机不对", 1, 1, [], [{"trigger": "own_turn_start", "premise": {"test": "combo"}, "effects": [GAIN]}]), false)
	_compile_kw(_soldier("光环", 1, 1, [], [{"trigger": "while_active", "effects": [{"op": "modify_stats", "target": "all_friendly_units", "attack_delta": 1, "health_delta": 0, "unit_filter": {"guarded_by": {"cmp": "gte", "value": 1}}}]}]), false)
