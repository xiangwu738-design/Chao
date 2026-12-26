extends "res://tests/test_mechanics0205.gd"
## Run: godot --headless --path . --script tests/test_mechanics0206.gd
## Covers issues handled in 0.20.6: #226 #227 #228 #229 #230 #231 #232 (docs/cards/MECHANICS_0206.md).

const FACTION := "11111111-2222-3333-4444-555555555555"
const DRAW := {"op": "draw", "player": "owner", "amount": 1}
const SHADE := {"token_id": "shade", "name": "影魔", "unit_class": "infantry", "attack": 2, "health": 2, "keywords": []}

func _initialize() -> void:
	_drawn_and_discarded()
	_drawn_by_turn_and_chain()
	_field_and_headquarters()
	_if_drawn_filter()
	_entered_discard()
	_death_cause()
	_event_card_cost()
	_destroyed_card_cost()
	_copy_played_order()
	_remove_arrived_card()
	_order_returns()
	_rules_text_0206()
	_rejections_0206()
	print("MECHANICS 0206: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

func _stat_self(amount: Variant) -> Dictionary:
	return {"op": "modify_stats", "target": "self", "attack_delta": amount, "health_delta": 0, "duration": "battle"}

func _on(trigger: String, effects: Array, extra := {}) -> Dictionary:
	return {"trigger": trigger, "effects": effects}.merged(extra)

func _counter_spec(name: String, cost := 1) -> Dictionary:
	var spec := _reactive(name, "enemy_unit_deployed", null, [DRAW])
	spec.cost = cost
	return spec

func _deck_top(g: RefCounted, seat: int, spec: Dictionary) -> void:
	g.state.players[seat].deck.append(_compile_kw(spec))

func _hand_names(g: RefCounted, seat: int) -> Array:
	return g.state.players[seat].hand.map(func(entry): return str(entry.card.definition.name))

func _discard_names(g: RefCounted, seat: int) -> Array:
	return g.state.discard.filter(func(entry): return int(entry.owner) == seat).map(func(entry): return str(entry.card.definition.name))

func _units_named(g: RefCounted, name: String) -> Array:
	return g.state.units.filter(func(u): return g._unit_definition(u).name == name)

func _set_field(g: RefCounted, seat: int, abilities: Array, extra := {}) -> String:
	var spec := _base("测试场地", "field")
	spec.appearance.emblem = "field"
	spec.cost = 0
	spec.abilities = abilities
	spec.merge(extra, true)
	return _play_compiled(g, seat, _compile_kw(spec))

# --- #226 抽牌与弃牌 -------------------------------------------------------------

func _drawn_and_discarded() -> void:
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	g.state.players[seat].hand = []
	g.state.players[foe].hand = g.state.players[foe].hand.slice(0, 4)
	var own := _place(g, seat, _soldier("己抽", 1, 9, [], [_on("own_card_drawn", [_stat_self(1)])]))
	var other := _place(g, seat, _soldier("敌抽", 1, 9, [], [_on("enemy_card_drawn", [_stat_self(1)])]))
	var any := _place(g, foe, _soldier("任抽", 1, 9, [], [_on("any_card_drawn", [_stat_self(1)])]))
	var lost := _place(g, foe, _soldier("己弃", 1, 9, [], [_on("own_card_discarded", [_stat_self(1)])]))
	var gone := _place(g, seat, _soldier("敌弃", 1, 9, [], [_on("enemy_card_discarded", [_stat_self(1)])]))
	var all := _place(g, seat, _soldier("任弃", 1, 9, [], [_on("any_card_discarded", [_stat_self(1)])]))
	_check(_cast(g, seat, [{"op": "draw", "player": "owner", "amount": 2}]).is_empty(), "draw two (#226)")
	_check([own.attack, other.attack, any.attack] == [3, 1, 3], "each drawn card counts once, on the right side: %s" % [[own.attack, other.attack, any.attack]])
	_check(_cast(g, seat, [{"op": "draw", "player": "opponent", "amount": 1}]).is_empty(), "the opponent draws")
	_check([own.attack, other.attack, any.attack] == [3, 2, 4], "and is heard as the enemy")
	_check(_cast(g, seat, [{"op": "discard", "player": "opponent", "amount": 2, "selection": "random"}]).is_empty(), "discard two")
	_check([lost.attack, gone.attack, all.attack] == [3, 3, 3], "each discarded card counts once: %s" % [[lost.attack, gone.attack, all.attack]])
	# Playing an order puts it into the discard pile, but that is not discarding; searching and creating are not drawing.
	var before := int(own.attack)
	_cast(g, seat, [{"op": "search_deck", "card_name": "测试单位1", "amount": 1}, {"op": "create_card", "token_id": "shade", "amount": 1, "player": "owner"}], {"tokens": [SHADE]})
	_check(int(own.attack) == before and int(all.attack) == 3, "searching, creating and playing are neither")
	# A card burned at a full hand was not drawn into it.
	while g._held_cards(seat).size() < 10: _hand_compiled(g, seat, _compile_kw(_unit_spec("填充", "infantry")))
	_run_effect(g, DRAW, g._context(seat, -1, _compile_kw(_order_with("抽", [DRAW]))))
	_check(int(own.attack) == before, "a burned card does not count")
	# What was drawn or discarded can be asked about.
	var g2 := _game()
	var seat2 := _rich(g2)
	g2.state.players[seat2].hand = []
	var is_counter := {"premise": {"test": "event_card", "filter": {"kind": "counter"}}}
	var scholar := _place(g2, seat2, _soldier("学者", 1, 9, [], [_on("own_card_drawn", [_stat_self(1)], is_counter), _on("own_card_discarded", [_stat_self(5)], is_counter)]))
	_deck_top(g2, seat2, _counter_spec("陷阱"))
	_deck_top(g2, seat2, _unit_spec("路人", "infantry"))
	_cast(g2, seat2, [DRAW])
	_check(int(scholar.attack) == 1, "a drawn unit fails the event_card premise")
	_cast(g2, seat2, [DRAW])
	_check(int(scholar.attack) == 2, "a drawn counter passes it")
	_cast(g2, seat2, [{"op": "discard", "player": "owner", "amount": 1, "filter": {"kind": "counter"}}])
	_check(int(scholar.attack) == 7, "and so does a discarded one: %d" % scholar.attack)

func _drawn_by_turn_and_chain() -> void:
	# 光精灵: the draw at the start of a turn counts, whoever draws.
	var g := _game()
	var seat := _rich(g)
	_place(g, seat, _soldier("光精灵", 4, 6, [], [_on("any_card_drawn", [GAIN])]))
	var hp := _hq(g, seat)
	_pass(g)
	_check(_hq(g, seat) == hp + 1, "the opponent's turn draw is heard: %d" % (_hq(g, seat) - hp))
	_pass(g)
	_check(_hq(g, seat) == hp + 2, "and so is the own one")
	# 暗精灵 with a unit that discards whenever a card is drawn: it runs until the deck is empty and the match goes on.
	var g2 := _game()
	var seat2 := _rich(g2)
	g2.state.players[seat2].deck = g2.state.players[seat2].deck.slice(0, 20)
	_place(g2, seat2, _soldier("暗精灵", 4, 6, [], [_on("any_card_discarded", [DRAW])]))
	_place(g2, seat2, _soldier("健忘者", 4, 6, [], [_on("own_card_drawn", [{"op": "discard", "player": "owner", "amount": 1, "selection": "random"}])]))
	var error := _cast(g2, seat2, [DRAW])
	_check(error.is_empty() and int(g2.state.winner) == -1 and g2.state.players[seat2].deck.is_empty(), "drawing and discarding feed each other until the deck is empty: '%s' %d" % [error, g2.state.players[seat2].deck.size()])
	# With a limit the card itself stops it.
	var g3 := _game()
	var seat3 := _rich(g3)
	g3.state.players[seat3].hand = []
	_place(g3, seat3, _soldier("节制", 4, 6, [], [_on("own_card_drawn", [DRAW], {"limit": 1, "limit_scope": "turn"})]))
	var deck: int = g3.state.players[seat3].deck.size()
	_cast(g3, seat3, [DRAW])
	_check(g3.state.players[seat3].deck.size() == deck - 2, "limit per turn: %d" % (deck - g3.state.players[seat3].deck.size()))

func _field_and_headquarters() -> void:
	# 被撕裂的影
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	g.state.players[seat].hand = g.state.players[seat].hand.slice(0, 2)
	g.state.players[foe].hand = g.state.players[foe].hand.slice(0, 2)
	var chaos := {"token_id": "chaos", "name": "混沌", "kind": "order", "unit_class": null, "attack": 0, "health": 0, "keywords": [], "cost": 1, "play_target": null, "abilities": [{"trigger": "on_play", "effects": [GAIN]}]}
	_check(_set_field(g, seat, [
		_on("own_card_discarded", [{"op": "create_card", "token_id": "chaos", "amount": 1, "player": "owner"}]),
		_on("enemy_card_discarded", [{"op": "create_card", "token_id": "chaos", "amount": 1, "player": "opponent"}]),
		_on("own_card_drawn", [{"op": "choose_effect", "options": [{"label": "影魔", "effects": [{"op": "summon", "token_id": "shade", "amount": 1, "row": "support"}]}, {"label": "费用", "effects": [{"op": "gain_kredits", "amount": 1}]}]}]),
	], {"tokens": [chaos, SHADE]}).is_empty(), "a field listens too (#226)")
	_cast(g, seat, [{"op": "discard", "player": "opponent", "amount": 1, "selection": "random"}])
	_check(_hand_names(g, foe).count("混沌") == 1 and _hand_names(g, seat).count("混沌") == 0, "the side that discarded gets the card")
	_cast(g, seat, [{"op": "discard", "player": "owner", "amount": 1, "selection": "random"}])
	_check(_hand_names(g, seat).count("混沌") == 1, "on both sides")
	var hand_id := _hand_compiled(g, seat, _compile_kw(_order_with("抽一张", [DRAW])))
	_check(g.apply_action(seat, {"type": "play", "hand_id": hand_id, "target_uid": -1}).is_empty() and g.state.has("pending_choice"), "drawing offers the choice")
	g.apply_action(seat, {"type": "choose_card", "choice_id": g.state.pending_choice.choice_id, "option_index": 0})
	_check(_units_named(g, "影魔").size() == 1, "and the first option brings the unit")
	# Both headquarters hear a draw of either side.
	var g2 := _game()
	var seat2 := _rich(g2)
	var home := _base("学府", "hq")
	home.appearance.emblem = "hq"
	home.merge({"cost": 0, "health": 20, "draw_rule": {"base": 1}}, true)
	home.abilities = [_on("any_card_drawn", [GAIN], {"limit": 2, "limit_scope": "turn"}), _on("enemy_card_discarded", [{"op": "gain_hq_defense", "player": "owner", "amount": 5}])]
	g2.state.players[seat2]["headquarters"] = _compile_kw(home)
	var hp := _hq(g2, seat2)
	_cast(g2, seat2, [DRAW, {"op": "draw", "player": "opponent", "amount": 2}])
	_check(_hq(g2, seat2) == hp + 2, "a headquarters counts draws of both sides up to its limit: %d" % (_hq(g2, seat2) - hp))
	_cast(g2, seat2, [{"op": "discard", "player": "opponent", "amount": 1, "selection": "random"}])
	_check(_hq(g2, seat2) == hp + 7, "and hears a discard")

func _if_drawn_filter() -> void:
	# 诡暗抽卡: draw one; when it is a counter the opponent discards three.
	for kind in ["counter", "unit"]:
		var g := _game()
		var seat := _rich(g)
		var foe := 1 - seat
		g.state.players[foe].hand = g.state.players[foe].hand.slice(0, 2)
		g.state.players[seat].hand = g.state.players[seat].hand.slice(0, 5)
		while g.state.players[seat].hand.size() < 5: _hand_compiled(g, seat, _compile_kw(_unit_spec("填充", "infantry")))
		_deck_top(g, foe, _counter_spec("陷阱") if kind == "counter" else _unit_spec("路人", "infantry"))
		var mine := _place(g, foe, _soldier("我方单位", 1, 3))
		_arm(g, foe, _reactive("诡暗抽卡", "unit_died", {"side": "own", "cause": "destroy"}, [DRAW, {"op": "if_drawn", "filter": {"kind": "counter"}, "match": "any", "effects": [{"op": "discard", "player": "opponent", "amount": 3, "selection": "random"}]}]))
		_check(_cast(g, seat, [{"op": "destroy", "target": "chosen"}], {"play_target": {"side": "enemy", "row": "any"}}, int(mine.uid)).is_empty(), "destroy it")
		_check(not _armed(g, foe, "诡暗抽卡") and g.state.players[seat].hand.size() == (2 if kind == "counter" else 5), "if_drawn asks what was drawn: %s leaves %d" % [kind, g.state.players[seat].hand.size()])

# --- #227 进入弃牌区 -------------------------------------------------------------

func _discard_watch(name: String, trigger: Variant, side := "enemy") -> Dictionary:
	return _reactive(name, trigger, {"side": side}, [GAIN])

func _entered_discard() -> void:
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	for kind in ["unit", "order", "counter", "field"]: _arm(g, foe, _discard_watch(kind, kind + "_entered_discard"))
	_arm(g, foe, _discard_watch("己方指令", "order_entered_discard", "own"))
	_check(_cast(g, seat, [GAIN]).is_empty(), "the opponent plays an order (#227)")
	_check(not _armed(g, foe, "order") and _armed(g, foe, "unit") and _armed(g, foe, "己方指令"), "a resolved order entered the discard pile, of that side only")
	_hand_compiled(g, seat, _compile_kw(_counter_spec("手里的反制")))
	_cast(g, seat, [{"op": "discard", "player": "owner", "amount": 1, "filter": {"kind": "counter"}}])
	_check(not _armed(g, foe, "counter") and _armed(g, foe, "unit"), "a counter discarded from hand did")
	_set_field(g, seat, [_on("own_turn_start", [GAIN])])
	_check(_armed(g, foe, "field"), "a field in place did not")
	_set_field(g, seat, [_on("own_turn_start", [GAIN])])
	_check(not _armed(g, foe, "field"), "the field it replaces does")
	var body := _place(g, seat, _soldier("牺牲", 1, 1))
	_cast(g, seat, [{"op": "destroy", "target": "chosen"}], {"play_target": {"side": "ally", "row": "any"}}, int(body.uid))
	_check(not _armed(g, foe, "unit"), "a unit that died did")
	# Tokens leave no card, a canceled order counts for nothing, and a revealed counter does not set off another.
	var g2 := _game()
	var seat2 := _rich(g2)
	var foe2 := 1 - seat2
	_arm(g2, foe2, _discard_watch("单位", "unit_entered_discard"))
	_cast(g2, seat2, [{"op": "summon", "token_id": "shade", "amount": 1, "row": "support"}, {"op": "destroy", "target": "all_friendly_units"}], {"tokens": [SHADE]})
	_check(_armed(g2, foe2, "单位"), "a token leaves no card")
	_arm(g2, foe2, _discard_watch("指令", "order_entered_discard"))
	_arm(g2, foe2, _discard_watch("自己的反制", "counter_entered_discard", "own"))
	_arm(g2, foe2, _reactive("截断", "order_played", {"side": "enemy"}, [{"op": "cancel_action"}]))
	_cast(g2, seat2, [GAIN])
	_check(not _armed(g2, foe2, "截断") and _armed(g2, foe2, "指令") and _armed(g2, foe2, "自己的反制"), "neither a canceled order nor a revealed counter counts")
	# 暗与影, asking about the card.
	var g3 := _game()
	var seat3 := _rich(g3)
	var foe3 := 1 - seat3
	g3.state.players[foe3].hand = []
	var ally := _unit_spec("暗影兵", "infantry"); ally["faction_id"] = FACTION
	g3.state.players[foe3].deck.insert(0, _compile_kw(ally))
	var shadow := _reactive("暗与影", ["unit_entered_discard", "order_entered_discard", "counter_entered_discard", "field_entered_discard"], {"side": "enemy"}, [{"op": "summon", "token_id": "shade", "amount": 1, "row": "support"}, {"op": "draw", "player": "owner", "amount": 1, "filter": {"kind": "unit", "faction_id": FACTION}}])
	shadow.tokens = [SHADE]
	_arm(g3, foe3, shadow)
	_cast(g3, seat3, [GAIN])
	_check(_units_named(g3, "影魔").size() == 1 and _hand_names(g3, foe3) == ["暗影兵"], "暗与影 summons and draws: %s" % [_hand_names(g3, foe3)])
	var g4 := _game()
	var seat4 := _rich(g4)
	_arm(g4, 1 - seat4, _reactive("挑牌", "unit_entered_discard", {"side": "enemy"}, [GAIN], {"premise": {"test": "event_card", "filter": {"card_name": "名将"}}}))
	for name in ["小兵", "名将"]:
		_check(_armed(g4, 1 - seat4, "挑牌"), "still waiting before %s" % name)
		_hand_compiled(g4, seat4, _compile_kw(_unit_spec(name, "infantry")))
		_cast(g4, seat4, [{"op": "discard", "player": "owner", "amount": 1, "filter": {"card_name": name}}])
	_check(not _armed(g4, 1 - seat4, "挑牌"), "a counter can ask which card it was")

# --- #228 死因 ------------------------------------------------------------------

func _death_cause() -> void:
	var kill := {"play_target": {"side": "enemy", "row": "any"}}
	for case in [["destroy", "destroy"], ["damage", "damage"], ["combat", "combat"], ["poison", "combat"], ["shrink", ""], ["bounce", "alive"]]:
		var g := _game()
		var seat := _rich(g)
		var foe := 1 - seat
		var victim := _place(g, foe, _soldier("受害者", 1, 3))
		for cause in ["destroy", "combat", "damage"]: _arm(g, foe, _reactive(cause, "unit_died", {"side": "own", "cause": cause}, [GAIN]))
		_arm(g, foe, _reactive("any", "unit_died", {"side": "own", "cause": "any"}, [GAIN]))
		var mourner := _place(g, foe, _soldier("哀悼者", 1, 9, [], [_on("own_unit_died", [_stat_self(1)], {"premise": {"test": "destroyed_by", "cause": "combat"}}), _on("own_unit_died", [_stat_self(5)], {"premise": {"test": "destroyed_by", "cause": "combat", "unit_classes": ["infantry"]}})]))
		match case[0]:
			"destroy": _cast(g, seat, [{"op": "destroy", "target": "chosen"}], kill, int(victim.uid))
			"damage": _cast(g, seat, [_hit("chosen", 5)], kill, int(victim.uid))
			"combat": _attack_unit(g, seat, _place(g, seat, _soldier("攻击者", 5, 9), "front"), int(victim.uid))
			"poison": _attack_unit(g, seat, _place(g, seat, _soldier("毒牙", 1, 9, [_word("core.poisonous")]), "front"), int(victim.uid))
			"shrink": _cast(g, seat, [{"op": "modify_stats", "target": "chosen", "attack_delta": 0, "health_delta": -5, "duration": "battle"}], kill, int(victim.uid))
			"bounce": _cast(g, seat, [{"op": "return_to_hand", "target": "chosen"}], kill, int(victim.uid))
		var fired: Array = ["destroy", "combat", "damage", "any"].filter(func(name): return not _armed(g, foe, name))
		var want: Array = [] if case[1] == "alive" else ["any"] if case[1] == "" else [case[1], "any"]
		_check(fired == want and not _alive(g, victim), "%s sets off %s: %s (#228)" % [case[0], want, fired])
		_check(int(mourner.attack) == (2 if case[1] == "combat" else 1), "destroyed_by cause on own_unit_died after %s: %d" % [case[0], mourner.attack])
	# The classes still work, together with the cause, for the dead unit itself.
	var g2 := _game()
	var seat2 := _rich(g2)
	var spec := _soldier("怨灵", 1, 1, [], [_on("on_death", [GAIN], {"premise": {"test": "destroyed_by", "cause": "combat", "unit_classes": ["tank"]}})])
	var hp := _hq(g2, 1 - seat2)
	_cast(g2, seat2, [{"op": "destroy", "target": "chosen"}], kill, int(_place(g2, 1 - seat2, spec).uid))
	_check(_hq(g2, 1 - seat2) == hp, "destroyed: the premise fails")
	_attack_unit(g2, seat2, _place(g2, seat2, _soldier("坦克", 5, 9), "front"), int(_place(g2, 1 - seat2, spec).uid))
	_check(_hq(g2, 1 - seat2) == hp + 1, "beaten by a tank: it holds")
	# A field reads it as well.
	var g3 := _game()
	var seat3 := _rich(g3)
	_set_field(g3, seat3, [_on("enemy_unit_died", [GAIN], {"premise": {"test": "destroyed_by", "cause": "destroy"}})])
	var hp3 := _hq(g3, seat3)
	_cast(g3, seat3, [_hit("chosen", 5)], kill, int(_place(g3, 1 - seat3, _soldier("甲", 1, 1)).uid))
	_cast(g3, seat3, [{"op": "destroy", "target": "chosen"}], kill, int(_place(g3, 1 - seat3, _soldier("乙", 1, 1)).uid))
	_check(_hq(g3, seat3) == hp3 + 1, "only the destroyed one counts for the field")

# --- #229 事件卡与被消灭卡的费用 ----------------------------------------------------

func _event_card_cost() -> void:
	# 暗魔剑士: the first counter each turn pays its printed cost back next turn.
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	_place(g, foe, _soldier("暗魔剑士", 5, 5, [], [_on("own_counter_triggered", [{"op": "schedule", "trigger": "next_own_turn_start", "effects": [{"op": "gain_kredits", "amount": {"stat": "event_card_cost"}, "allow_overflow": true}]}], {"limit": 1, "limit_scope": "turn"})]))
	for player in g.state.players: player.credits = 12; player.max_credits = 5
	var first := _reactive("三费反制", "order_played", {"side": "enemy"}, [GAIN]); first.cost = 3
	var second := _reactive("四费反制", "unit_died", null, [GAIN]); second.cost = 4
	_arm(g, foe, first)
	_arm(g, foe, second)
	g.state.players[foe].credits = 12
	_cast(g, seat, [{"op": "destroy", "target": "chosen"}], {"play_target": {"side": "ally", "row": "any"}}, int(_place(g, seat, _soldier("牺牲", 1, 1)).uid))
	_check(not _armed(g, foe, "三费反制") and not _armed(g, foe, "四费反制"), "both counters fired")
	g.apply_action(seat, {"type": "end_turn"})
	_check(int(g.state.players[foe].credits) == int(g.state.players[foe].max_credits) + 3, "the first counter's cost arrives next turn, beyond the slots: %d (#229)" % g.state.players[foe].credits)
	# Printed cost, not what was paid; 0 without an event card.
	_check(g._effect_value({"stat": "event_card_cost"}, {"owner": seat, "uid": -1}) == 0 and g._effect_value({"stat": "destroyed_card_cost"}, {"owner": seat, "uid": -1}) == 0, "nothing to read is 0")
	var g2 := _game()
	var seat2 := _rich(g2)
	var hearer := _place(g2, seat2, _soldier("记账", 1, 9, [], [_on("own_order_played", [_stat_self({"stat": "event_card_cost"})])]))
	var pricey := _order_with("五费", [GAIN]); pricey.cost = 5
	var card := _compile_kw(pricey)
	card["hand_cost_layers"] = [{"cost_delta": -4, "expires_turn": -1}]
	_play_compiled(g2, seat2, card)
	_check(int(hearer.attack) == 6, "the printed cost is read: %d" % hearer.attack)
	# A search bounded by the event's card.
	var g3 := _game()
	var seat3 := _rich(g3)
	g3.state.players[seat3].hand = []
	for cost in [2, 3, 4]:
		var spec := _unit_spec("费用%d" % cost, "infantry"); spec.cost = cost
		g3.state.players[seat3].deck.insert(0, _compile_kw(spec))
	_place(g3, seat3, _soldier("对账", 1, 9, [], [_on("own_order_played", [{"op": "draw", "player": "owner", "amount": 2, "filter": {"kind": "unit", "min_cost": {"stat": "event_card_cost"}}}])]))
	var three := _order_with("三费", [GAIN]); three.cost = 3
	_play_compiled(g3, seat3, _compile_kw(three))
	var names := _hand_names(g3, seat3); names.sort()
	_check(names == ["费用3", "费用4"], "min_cost can be read from the event: %s" % [names])

func _light_dark(target := "chosen") -> Array:
	return [{"op": "destroy", "target": target}, {"op": "transfer_card", "source": "deck", "destination": "support", "mode": "move", "selection": "random", "amount": 1, "entry": "deploy", "filter": {"kind": "unit", "faction_id": FACTION, "min_cost": {"stat": "destroyed_card_cost"}, "max_cost": {"stat": "destroyed_card_cost"}, "not_destroyed_name": true}}]

func _destroyed_card_cost() -> void:
	# 光暗转变
	var member := func(name: String, cost: int, faction := FACTION, keywords := []) -> Dictionary:
		var spec := _soldier(name, 1, 3, keywords, [_on("on_play", [GAIN])]); spec.cost = cost; spec["faction_id"] = faction
		return spec
	var own := {"play_target": {"side": "ally", "row": "any"}}
	for case in [["正常", [], ["对的"]], ["庇护", [_word("core.shelter", {"n": 1})], []]]:
		var g := _game()
		var seat := _rich(g)
		var victim := _place(g, seat, member.call("旧牌", 3, FACTION))
		if case[0] == "庇护": _run_effect(g, {"op": "modify_stacks", "target": "chosen", "stack": g.SHELTER, "amount": 1, "duration": "battle"}, g._context(seat, -1, _compile(_base("源")), int(victim.uid)))
		for spec in [member.call("旧牌", 3), member.call("便宜", 2), member.call("昂贵", 4), member.call("外人", 3, "99999999-2222-3333-4444-555555555555"), member.call("对的", 3)]: g.state.players[seat].deck.insert(0, _compile_kw(spec))
		var hp := _hq(g, seat)
		_check(_cast(g, seat, _light_dark(), own, int(victim.uid)).is_empty(), "光暗转变 (%s) (#229)" % case[0])
		var arrived: Array = g.state.units.filter(func(u): return int(u.uid) != int(victim.uid)).map(func(u): return str(u.card.definition.name))
		_check(arrived == case[2], "%s: the same cost, the same faction and another name: %s" % [case[0], arrived])
		_check(_hq(g, seat) == hp + case[2].size(), "it is deployed, so its deployment effect runs")
	# Highest of several; bounds on both sides.
	var g2 := _game()
	var seat2 := _rich(g2)
	for cost in [2, 6, 4]: _place(g2, seat2, member.call("代价%d" % cost, cost))
	for player in g2.state.players: player.max_credits = 12; player.credits = 5
	_cast(g2, seat2, [{"op": "destroy", "target": "all_friendly_units"}, {"op": "gain_kredits", "amount": {"stat": "destroyed_card_cost"}}])
	_check(int(g2.state.players[seat2].credits) == 11, "the highest cost of the group: %d" % g2.state.players[seat2].credits)

# --- #230 复制打出的指令 ----------------------------------------------------------

func _copy_played_order() -> void:
	var g := _game()
	var seat := _rich(g)
	g.state.players[seat].hand = []
	_place(g, seat, _soldier("圣光骑士", 4, 6, [], [_on("own_order_played", [{"op": "transfer_card", "source": "event_card", "destination": "hand", "mode": "copy", "selection": "top", "amount": 1, "hand_cost": 0}], {"limit": 1, "limit_scope": "turn"})]))
	var order := _order_with("重炮", [_hit("enemy_hq", 2)]); order.cost = 4
	_check(_play_compiled(g, seat, _compile_kw(order)).is_empty(), "play an order beside 圣光骑士 (#230)")
	_check(_hand_names(g, seat) == ["重炮"] and g.play_cost(seat, g.state.players[seat].hand[0].card) == 0, "a free copy of that order is in hand: %s" % [_hand_names(g, seat)])
	_check(int(g.state.players[seat].hand[0].card.definition.cost) == 4, "its printed cost stays")
	var credits := int(g.state.players[seat].credits)
	g.apply_action(seat, {"type": "play", "hand_id": g.state.players[seat].hand[0].instance_id, "target_uid": -1})
	_check(_hq(g, 1 - seat) == 16 and int(g.state.players[seat].credits) == credits and g.state.players[seat].hand.is_empty(), "the copy works, costs nothing and is not copied again this turn")
	# A canceled order gives nothing; an enemy order can be copied too.
	var g2 := _game()
	var seat2 := _rich(g2)
	g2.state.players[seat2].hand = []
	g2.state.players[1 - seat2].hand = []
	_place(g2, seat2, _soldier("骑士", 4, 6, [], [_on("own_order_played", [{"op": "transfer_card", "source": "event_card", "destination": "hand", "mode": "copy", "selection": "top", "amount": 1, "hand_cost": 0}])]))
	_place(g2, 1 - seat2, _soldier("窃法者", 4, 6, [], [_on("enemy_order_played", [{"op": "transfer_card", "source": "event_card", "destination": "hand", "mode": "copy", "selection": "top", "amount": 1, "hand_cost": 7}])]))
	_arm(g2, 1 - seat2, _reactive("截断", "order_played", {"side": "enemy"}, [{"op": "cancel_action"}]))
	_play_compiled(g2, seat2, _compile_kw(order))
	_check(g2.state.players[seat2].hand.is_empty() and g2.state.players[1 - seat2].hand.is_empty(), "a canceled order is not copied")
	g2.state.players[seat2].credits = 12
	_play_compiled(g2, seat2, _compile_kw(order))
	_check(_hand_names(g2, seat2) == ["重炮"] and _hand_names(g2, 1 - seat2) == ["重炮"] and g2.play_cost(1 - seat2, g2.state.players[1 - seat2].hand[0].card) == 7, "both sides copy it, each at its own cost")

# --- #231 移除刚加入手牌的牌 --------------------------------------------------------

func _remove_arrived_card() -> void:
	# 流逝混沌
	var g := _game()
	var seat := _rich(g)
	var foe := 1 - seat
	g.state.players[seat].hand = []
	var twin := _compile_kw(_unit_spec("双子", "infantry"))
	var kept := _hand_compiled(g, seat, twin.duplicate(true))
	g.state.players[seat].deck.append(twin.duplicate(true))
	g.state.players[seat].deck.append(twin.duplicate(true))
	var fade := _reactive("流逝混沌", ["unit_entered_hand", "order_entered_hand", "counter_entered_hand", "field_entered_hand"], {"side": "enemy"}, [{"op": "remove_hand", "player": "opponent", "target": "trigger_card"}, {"op": "summon", "token_id": "shade", "amount": 1, "row": "support"}])
	fade.tokens = [SHADE]
	_arm(g, foe, fade)
	_arm(g, foe, _discard_watch("弃牌区", "unit_entered_discard"))
	_cast(g, seat, [{"op": "draw", "player": "owner", "amount": 2}])
	var ids: Array = g.state.players[seat].hand.map(func(e): return str(e.instance_id))
	_check(ids.size() == 2 and kept in ids, "only one of three cards of the same name is gone (#231): %s" % [ids])
	_check(not _armed(g, foe, "流逝混沌") and _units_named(g, "影魔").size() == 1 and not "双子" in _discard_names(g, seat) and _armed(g, foe, "弃牌区"), "it left the game, not to the discard pile")
	# Created and returned cards count as well; a card that has left the hand is not looked for.
	for effects in [[{"op": "create_card", "token_id": "shade", "amount": 1, "player": "owner"}], [{"op": "return_to_hand", "target": "all_friendly_units"}], [DRAW, {"op": "discard", "player": "owner", "amount": 1, "selection": "random"}]]:
		var g2 := _game()
		var seat2 := _rich(g2)
		g2.state.players[seat2].hand = []
		if effects[0].op == "return_to_hand": _place(g2, seat2, _soldier("回家", 1, 1))
		_arm(g2, 1 - seat2, fade)
		_check(_cast(g2, seat2, effects, {"tokens": [SHADE]} if effects[0].op == "create_card" else {}).is_empty(), "%s with 流逝混沌" % effects[0].op)
		_check(g2.state.players[seat2].hand.is_empty() and not _armed(g2, 1 - seat2, "流逝混沌"), "%s: the hand is empty: %s" % [effects[0].op, _hand_names(g2, seat2)])
	# A unit that answers its own draw.
	var g3 := _game()
	var seat3 := _rich(g3)
	g3.state.players[1 - seat3].hand = []
	_place(g3, seat3, _soldier("禁书官", 1, 9, [], [_on("enemy_card_drawn", [{"op": "remove_hand", "player": "opponent", "target": "trigger_card"}])]))
	_cast(g3, seat3, [{"op": "draw", "player": "opponent", "amount": 2}])
	_check(g3.state.players[1 - seat3].hand.is_empty(), "enemy_card_drawn points at the card too")

# --- #232 指令回到手牌 ------------------------------------------------------------

func _order_returns() -> void:
	var strike := _order_with("影中袭", [{"op": "discard", "player": "owner", "amount": 1, "selection": "random"}, {"op": "summon", "token_id": "shade", "amount": 1, "row": "support"}])
	strike.tokens = [SHADE]
	strike.abilities.append({"trigger": "on_play", "premise": {"test": "compare", "left": {"count_units": {"side": "ally"}}, "cmp": "eq", "right": 0}, "effects": [{"op": "return_to_hand", "target": "self"}]})
	var g := _game()
	var seat := _rich(g)
	g.state.players[seat].hand = g.state.players[seat].hand.slice(0, 3)
	while g.state.players[seat].hand.size() < 3: _hand_compiled(g, seat, _compile_kw(_unit_spec("填充", "infantry")))
	_arm(g, 1 - seat, _discard_watch("指令", "order_entered_discard"))
	_check(_play_compiled(g, seat, _compile_kw(strike)).is_empty(), "play 影中袭 on an empty board (#232)")
	_check(_hand_names(g, seat).count("影中袭") == 1 and not "影中袭" in _discard_names(g, seat) and _units_named(g, "影魔").size() == 1, "judged before the unit arrives, it comes back: %s" % [_hand_names(g, seat)])
	_check(_armed(g, 1 - seat, "指令"), "it never settled in the discard pile")
	var entry: Dictionary = g.state.players[seat].hand.filter(func(e): return e.card.definition.name == "影中袭").front()
	var credits := int(g.state.players[seat].credits)
	_check(g.apply_action(seat, {"type": "play", "hand_id": entry.instance_id, "target_uid": -1}).is_empty() and int(g.state.players[seat].credits) == credits - 1, "it can be played again for its cost")
	_check(not "影中袭" in _hand_names(g, seat) and "影中袭" in _discard_names(g, seat) and not _armed(g, 1 - seat, "指令"), "with a unit on the board it stays in the discard pile")
	# An older copy in the discard pile stays there; a cost change comes along.
	var g2 := _game()
	var seat2 := _rich(g2)
	g2.state.players[seat2].hand = []
	var echo := _order_with("回响", [GAIN, {"op": "return_to_hand", "target": "self", "cost_delta": 1, "duration": "hand"}])
	var card := _compile_kw(echo)
	g2.state.discard.append({"owner": seat2, "card": card.duplicate(true)})
	_check(_play_compiled(g2, seat2, card).is_empty(), "return with a cost change")
	_check(_discard_names(g2, seat2) == ["回响"] and _hand_names(g2, seat2) == ["回响"] and g2.play_cost(seat2, g2.state.players[seat2].hand[0].card) == 2, "one copy each, the returned one costs 1 more: %d" % g2.play_cost(seat2, g2.state.players[seat2].hand[0].card))

# --- 文字与校验 -----------------------------------------------------------------

func _rules_text_0206() -> void:
	var says := func(spec: Dictionary, parts: Array) -> void:
		var text := Runtime.rules_text(_compile_kw(spec))
		for part in parts: _check(text.contains(part), "%s is missing in: %s" % [part, text])
	says.call(_soldier("甲", 1, 1, [], [_on("any_card_drawn", [GAIN], {"premise": {"test": "event_card", "filter": {"kind": "counter"}}})]), ["任意一方抽到一张牌后", "若抽到的牌为反制"])
	says.call(_soldier("乙", 1, 1, [], [_on("enemy_card_discarded", [GAIN], {"premise": {"test": "event_card", "filter": {"kind": "unit"}}})]), ["敌方弃掉一张牌后", "若弃掉的牌为单位"])
	says.call(_reactive("丙", ["order_entered_discard", "unit_died"], {"side": "enemy", "cause": "destroy"}, [DRAW, {"op": "if_drawn", "filter": {"kind": "counter"}, "match": "any", "effects": [GAIN]}]), ["对方指令卡进入弃牌区后", "对方单位因消灭效果阵亡后", "至少一张为反制"])
	says.call(_soldier("丁", 1, 1, [], [_on("own_unit_died", [GAIN], {"premise": {"test": "destroyed_by", "cause": "combat"}})]), ["死因是战斗"])
	says.call(_order_with("戊", _light_dark("all_friendly_units")), ["费用与被消灭的单位相同", "与被消灭单位不同名"])
	says.call(_soldier("己", 1, 1, [], [_on("own_order_played", [{"op": "transfer_card", "source": "event_card", "destination": "hand", "mode": "copy", "selection": "top", "amount": 1, "hand_cost": 0}, {"op": "gain_kredits", "amount": {"stat": "event_card_cost"}}])]), ["该牌费用变为0", "触发事件的牌的卡面费用"])
	says.call(_reactive("庚", "unit_entered_hand", {"side": "enemy"}, [{"op": "remove_hand", "player": "opponent", "target": "trigger_card"}]), ["移除刚加入敌方手牌的那张牌"])
	says.call(_order_with("辛", [{"op": "return_to_hand", "target": "self"}]), ["将本牌从弃牌区返回手牌"])

func _rejections_0206() -> void:
	var order := func(effects: Array, extra := {}) -> void: _compile_kw(_order_with("应被拒绝", effects).merged(extra, true), false)
	var unit := func(trigger: String, effects: Array, extra := {}) -> void: _compile_kw(_soldier("应被拒绝", 1, 1, [], [_on(trigger, effects, extra)]), false)
	order.call([{"op": "if_drawn", "match": "any", "effects": [GAIN]}])
	order.call([{"op": "gain_kredits", "amount": {"stat": "destroyed_card_cost"}}])
	order.call([DRAW.merged({"filter": {"not_destroyed_name": true}})])
	order.call([DRAW.merged({"filter": {"max_cost": {"stat": "destroyed_card_cost"}}})])
	order.call([DRAW.merged({"filter": {"max_cost": {"stat": "friendly_unit_count"}}})])
	order.call([{"op": "remove_hand", "player": "opponent", "target": "trigger_card"}])
	order.call([{"op": "schedule", "trigger": "next_own_turn_start", "effects": [{"op": "return_to_hand", "target": "self"}]}])
	order.call([{"op": "transfer_card", "source": "event_card", "destination": "hand", "mode": "copy", "selection": "top", "amount": 1}])
	unit.call("own_order_played", [{"op": "transfer_card", "source": "event_card", "destination": "hand", "mode": "copy", "selection": "top", "amount": 1, "hand_cost": 1, "hand_cost_delta": 1}])
	unit.call("own_order_played", [{"op": "transfer_card", "source": "event_card", "destination": "deck", "mode": "copy", "selection": "top", "amount": 1, "hand_cost": 1}])
	unit.call("own_card_drawn", [{"op": "damage", "target": "trigger_unit", "amount": 1}])
	unit.call("own_card_discarded", [{"op": "remove_hand", "player": "owner", "target": "trigger_card"}])
	unit.call("own_turn_start", [GAIN], {"premise": {"test": "destroyed_by", "cause": "combat"}})
	unit.call("own_unit_died", [GAIN], {"premise": {"test": "destroyed_by"}})
	unit.call("own_unit_died", [GAIN], {"premise": {"test": "destroyed_by", "cause": "trigger_death"}})
	_compile_kw(_reactive("死因", "order_played", {"cause": "destroy"}, [GAIN]), false)
	_compile_kw(_reactive("阵线", "unit_entered_discard", {"row": "front"}, [GAIN]), false)
	_compile_kw(_reactive("无单位", "order_entered_discard", null, [{"op": "damage", "target": "trigger_unit", "amount": 1}]), false)
	_compile_kw(_reactive("混合时机", ["unit_entered_hand", "unit_died"], null, [{"op": "remove_hand", "player": "opponent", "target": "trigger_card"}]), false)
