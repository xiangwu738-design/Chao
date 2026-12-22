// One-off migration for 0.20.5 (#195 #205 #206 #207 #208 #211 #217 #218 #220 #221 #223). Idempotent. Card and keyword schemas.
//  - #195 generated_by "token"; triggers own/enemy_token_unit_deployed and own/enemy_token_unit_summoned
//  - #205 schedule.during
//  - #206 cost_parity in card filters; stats friendly/enemy_cards_played_this_game with an optional filter
//  - #207 triggers own/enemy_hq_damaged; schedule triggers next_own/enemy_hq_damaged; unit filter guarded_by
//  - #208 stats friendly/enemy_units_entered_this_game with an optional unit_filter
//  - #211 op repeat_while_killed
//  - #217 #223 grantable core.overflow and core.pierce; remove_keyword.duration
//  - #218 op scatter_damage
//  - #196 #217 #219 #223 built-in keywords core.resurrect, core.overflow, core.spell_power, core.pierce
//  - #220 #221 premises combo and first_card
// node tools/schema/add_0205_mechanics.mjs
import {readFileSync, writeFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';

const DOCS = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'docs', 'cards');
const opOf = entry => entry?.properties?.op?.const;
const TRIGGERS = ['own_token_unit_deployed', 'enemy_token_unit_deployed', 'own_token_unit_summoned', 'enemy_token_unit_summoned', 'own_hq_damaged', 'enemy_hq_damaged'];
const PARITY = {enum: ['even', 'odd']};
const CARD_FILTER_OPS = ['modify_hand_cost', 'modify_play_cost', 'discard', 'transfer_card', 'draw'];
// What is remembered about a unit after it has left: printed identity only.
const ENTERED_KEYS = ['card_name', 'name_contains', 'unit_classes', 'faction_id', 'keyword_id', 'sin', 'sins', 'exclude_sins', 'cost', 'generated_by', 'prefix'];
const REPEAT = {type: 'object', additionalProperties: false, properties: {op: {const: 'repeat_while_killed'}, effects: {type: 'array', minItems: 1, maxItems: 4, items: {$ref: '#/definitions/scheduled_effect'}}, max_times: {type: 'integer', minimum: 1, maximum: 16}}, required: ['op', 'effects']};
const SCATTER = param => ({type: 'object', additionalProperties: false, properties: {op: {const: 'scatter_damage'}, target: {enum: ['random_enemy_target', 'random_enemy_unit']}, amount: param ? {oneOf: [{type: 'integer', minimum: 1, maximum: 30}, param]} : {type: 'integer', minimum: 1, maximum: 30}}, required: ['op', 'target', 'amount']});

function migrate(schema, keyword) {
  const counts = {};
  const did = (name, n = 1) => { counts[name] = (counts[name] ?? 0) + n; };
  const addEnum = (name, list, values) => { for (const value of values) if (!list.includes(value)) { list.push(value); did(name); } };
  const lists = [schema.definitions?.effect?.oneOf, schema.definitions?.branch_effect?.oneOf, schema.definitions?.scheduled_effect?.oneOf];
  if (keyword) lists.push(schema.properties.implementation.oneOf[1].properties.abilities.items.properties.effects.items.oneOf);
  const main = lists.filter(Boolean);
  let filter;
  for (const list of main) for (const entry of list) filter ??= opOf(entry) === 'damage' ? entry.properties.unit_filter : undefined;

  if (!schema.definitions.entered_unit_filter) {
    schema.definitions.entered_unit_filter = {type: 'object', additionalProperties: false, minProperties: 1, properties: Object.fromEntries(ENTERED_KEYS.map(k => [k, structuredClone(filter.properties[k])]))};
    did('entered_unit_filter');
  }
  const cardsStat = {type: 'object', additionalProperties: false, properties: {stat: {enum: ['friendly_cards_played_this_game', 'enemy_cards_played_this_game']}, filter: {$ref: '#/definitions/card_filter'}}, required: ['stat']};
  const unitsStat = {type: 'object', additionalProperties: false, properties: {stat: {enum: ['friendly_units_entered_this_game', 'enemy_units_entered_this_game']}, unit_filter: {$ref: '#/definitions/entered_unit_filter'}}, required: ['stat']};

  const visit = node => {
    if (!node || typeof node !== 'object') return;
    if (Array.isArray(node)) { node.forEach(visit); return; }
    if (node.generated_by?.enum) addEnum('generated_by', node.generated_by.enum, ['token']);
    if (Array.isArray(node.enum) && node.enum.includes('enemy_unit_attacked_hq')) addEnum('triggers', node.enum, TRIGGERS);
    // Every filter over units on the board; what is remembered about departed units has no neighbours.
    if (node.generated_by?.enum && !node.guarded_by && node !== schema.definitions.entered_unit_filter.properties) { node.guarded_by = structuredClone(filter.properties.cost); did('guarded_by'); }
    if (Array.isArray(node.properties?.builtin_id?.enum)) addEnum('builtin_ids', node.properties.builtin_id.enum, ['core.overflow.v1', 'core.pierce.v1', 'core.spell_power.v1', 'core.resurrect.v1']);
    const op = opOf(node);
    if (CARD_FILTER_OPS.includes(op) && node.properties.filter?.properties && !node.properties.filter.properties.cost_parity) { node.properties.filter.properties.cost_parity = structuredClone(PARITY); did('cost_parity'); }
    if (op === 'schedule') {
      addEnum('schedule_triggers', node.properties.trigger.enum, ['next_own_hq_damaged', 'next_enemy_hq_damaged']);
      if (!node.properties.during) { node.properties.during = {enum: ['own_turn', 'opponent_turn']}; did('during'); }
    }
    if (op === 'remove_keyword') {
      addEnum('remove_keyword_ids', node.properties.keyword_id.enum, ['core.overflow', 'core.pierce']);
      if (!node.properties.duration) { node.properties.duration = {const: 'end_of_turn'}; did('remove_keyword_duration'); }
    }
    if (op === 'grant_keyword') {
      const list = node.properties.keyword_id.enum ?? node.properties.keyword_id.oneOf?.find(x => x.enum)?.enum;
      if (list) addEnum('grant_keyword_ids', list, ['core.overflow', 'core.pierce']);
    }
    if (Array.isArray(node.oneOf) && node.oneOf.some(x => x.properties?.stat?.enum?.includes('friendly_units_played_this_game')) && !node.oneOf.some(x => x.properties?.stat?.enum?.includes('friendly_cards_played_this_game'))) {
      node.oneOf.push(structuredClone(cardsStat), structuredClone(unitsStat));
      did('history_stats');
    }
    for (const value of Object.values(node)) visit(value);
  };
  visit(schema);
  if (!schema.definitions.card_filter.properties.cost_parity) { schema.definitions.card_filter.properties.cost_parity = structuredClone(PARITY); did('cost_parity'); }

  for (const list of main) {
    const inScheduled = list === schema.definitions?.scheduled_effect?.oneOf;
    const template = keyword && list === main.at(-1);
    // A loop does not nest, so children (scheduled_effect) never contain another one.
    if (!inScheduled && !list.some(e => opOf(e) === 'repeat_while_killed')) { list.push(structuredClone(REPEAT)); did('repeat_while_killed'); }
    if (!list.some(e => opOf(e) === 'scatter_damage')) {
      const param = template ? list.find(e => opOf(e) === 'damage').properties.amount.oneOf.find(x => x.properties?.param) : null;
      list.push(SCATTER(param && structuredClone(param))); did('scatter_damage');
    }
  }
  const premises = schema.definitions.premise.oneOf;
  if (!premises.some(p => p.properties?.test?.const === 'combo')) {
    premises.push({type: 'object', additionalProperties: false, properties: {test: {const: 'combo'}}, required: ['test']}, {type: 'object', additionalProperties: false, properties: {test: {const: 'first_card'}}, required: ['test']});
    did('premises', 2);
  }
  return counts;
}

for (const name of ['card.schema.json', 'keyword.schema.json']) {
  const path = join(DOCS, name), raw = readFileSync(path, 'utf8'), schema = JSON.parse(raw);
  const counts = migrate(schema, name.startsWith('keyword'));
  const indent = /^\{\r?\n  /.test(raw) ? 2 : undefined;
  writeFileSync(path, JSON.stringify(schema, null, indent) + (raw.endsWith('\n') ? '\n' : ''));
  console.log(name, JSON.stringify(counts));
}
