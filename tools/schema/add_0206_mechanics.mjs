// One-off migration for 0.20.6 (#226 #227 #228 #229 #230 #231 #232). Idempotent. Card and keyword schemas.
//  - #226 triggers own/enemy/any_card_drawn and own/enemy/any_card_discarded; if_drawn.filter (parity becomes optional)
//  - #227 counter events unit/order/counter/field_entered_discard
//  - #228 counter_filter.cause; premise destroyed_by.cause (unit_classes becomes optional)
//  - #229 stats event_card_cost and destroyed_card_cost, also as gain_kredits.amount and as min_cost/max_cost of draw and
//    transfer_card filters; filter key not_destroyed_name
//  - #230 transfer_card.hand_cost
//  - #231 remove_hand.target "trigger_card"
//  #232 (return_to_hand self for orders) needs no schema change.
// node tools/schema/add_0206_mechanics.mjs
import {readFileSync, writeFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';

const DOCS = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'docs', 'cards');
const opOf = entry => entry?.properties?.op?.const;
const TRIGGERS = ['own_card_drawn', 'enemy_card_drawn', 'any_card_drawn', 'own_card_discarded', 'enemy_card_discarded', 'any_card_discarded'];
const COUNTER_EVENTS = ['unit_entered_discard', 'order_entered_discard', 'counter_entered_discard', 'field_entered_discard'];
const COST_STATS = ['event_card_cost', 'destroyed_card_cost'];
const CAUSES = ['destroy', 'combat', 'damage'];
const costStat = () => ({type: 'object', additionalProperties: false, properties: {stat: {enum: [...COST_STATS]}}, required: ['stat']});

function migrate(schema) {
  const counts = {};
  const did = (name, n = 1) => { counts[name] = (counts[name] ?? 0) + n; };
  const addEnum = (name, list, values) => { for (const value of values) if (!list.includes(value)) { list.push(value); did(name); } };

  const visit = node => {
    if (!node || typeof node !== 'object') return;
    if (Array.isArray(node)) { node.forEach(visit); return; }
    if (Array.isArray(node.enum)) {
      if (node.enum.includes('enemy_unit_attacked_hq')) addEnum('triggers', node.enum, TRIGGERS);
      if (node.enum.includes('field_ability_triggered')) addEnum('counter_events', node.enum, COUNTER_EVENTS);
      if (node.enum.includes('destroyed_attack_total')) addEnum('stats', node.enum, COST_STATS);
    }
    if (node.properties?.test?.const === 'destroyed_by' && !node.properties.cause) {
      node.properties.cause = {enum: [...CAUSES]};
      node.required = ['test'];
      node.minProperties = 2;
      did('destroyed_by_cause');
    }
    // The card's own counter_filter and the one of its tokens; event_filter of attack changes has the same shape but no cause.
    const filter = node.counter_filter?.oneOf?.[0].properties;
    if (filter && !filter.cause) { filter.cause = {enum: [...CAUSES, 'any']}; did('counter_filter_cause'); }
    const op = opOf(node);
    if (['draw', 'transfer_card'].includes(op) && node.properties.filter?.properties && !node.properties.filter.properties.not_destroyed_name) {
      const filter = node.properties.filter.properties;
      for (const key of ['min_cost', 'max_cost']) filter[key] = {oneOf: [filter[key], costStat()]};
      filter.not_destroyed_name = {const: true};
      did('filter_costs');
    }
    if (op === 'transfer_card' && !node.properties.hand_cost) { node.properties.hand_cost = {type: 'integer', minimum: 0, maximum: 20}; did('hand_cost'); }
    if (op === 'remove_hand' && !node.properties.target) { node.properties.target = {const: 'trigger_card'}; did('remove_hand_target'); }
    if (op === 'if_drawn' && !node.properties.filter) { node.properties.filter = {$ref: '#/definitions/card_filter'}; node.required = node.required.filter(k => k !== 'parity'); did('if_drawn_filter'); }
    if (op === 'gain_kredits' && !JSON.stringify(node.properties.amount).includes('event_card_cost')) {
      const amount = node.properties.amount;
      node.properties.amount = amount.oneOf ? {oneOf: [...amount.oneOf, costStat()]} : {oneOf: [amount, costStat()]};
      did('gain_kredits_amount');
    }
    for (const value of Object.values(node)) visit(value);
  };
  visit(schema);
  return counts;
}

for (const name of ['card.schema.json', 'keyword.schema.json']) {
  const path = join(DOCS, name), raw = readFileSync(path, 'utf8'), schema = JSON.parse(raw);
  const counts = migrate(schema);
  const indent = /^\{\r?\n  /.test(raw) ? 2 : undefined;
  writeFileSync(path, JSON.stringify(schema, null, indent) + (raw.endsWith('\n') ? '\n' : ''));
  console.log(name, JSON.stringify(counts));
}
