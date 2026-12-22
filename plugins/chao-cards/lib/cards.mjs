// Card-design logic behind the DSH tools. It has no DSH dependency, so it can be tested with plain Node.
import {execFile} from 'node:child_process';
import {copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync} from 'node:fs';
import {homedir, tmpdir} from 'node:os';
import {basename, join} from 'node:path';
import {promisify} from 'node:util';
import {makePrompt, promptSchema} from '../runtime/server/src/provider.js';
import {compileCard, cardPresentation, schemas} from '../runtime/server/src/validation.js';
import {loadCatalog, registry} from '../runtime/tools/library/catalog_io.mjs';
import {replacedSummary} from '../runtime/tools/library/accept.mjs';
import {checkPack, checkSubmission, MAX_PACK_CARDS, MAX_PNG, PACK_FORMAT, packArtName, packFileName, packHash, SUBMISSION_FORMAT} from '../runtime/tools/library/submission.mjs';
import {EFFECT_SLOTS, EFFECT_SLOT_NAMES, MAX_DURATION, MAX_PARTICLES, checkEffectBytes, effectFileName, effectId, effectText, recipeDuration, recipeParticles, validateRecipe} from '../runtime/server/src/vfx_recipe.js';

export const PLUGIN_VERSION = '0.16.0';
const GAME_NAME = /^Frontline[^\\/]*\.exe$/i;
const MIN_GAME_VERSION = '0.20.5';
const TRIAL_TIMEOUT_MS = 60000;
const REPO = 'https://github.com/xiangwu738-design/Chao';
const CATALOG_URLS = ['https://raw.githubusercontent.com/xiangwu738-design/Chao/main/data/catalog.json', 'https://cdn.jsdelivr.net/gh/xiangwu738-design/Chao@main/data/catalog.json'];
const CATALOG_TTL_MS = 300000;
const CATALOG_TIMEOUT_MS = 10000;
const URL_LIMIT = 7000;
const EFFECT_URLS = ['https://raw.githubusercontent.com/xiangwu738-design/Chao/main/data/effects/', 'https://cdn.jsdelivr.net/gh/xiangwu738-design/Chao@main/data/effects/'];
const BUILTIN_EFFECTS = JSON.parse(readFileSync(new URL('../runtime/data/vfx/builtin.json', import.meta.url), 'utf8'));
const PAGE_CHARS = 24000;
const MAX_CARD_RESULTS = 40;

let cached = null;

/** Prefers the live catalog so new cards count as duplicates; the packaged copy keeps the tools working offline. */
export async function currentCatalog({urls = CATALOG_URLS, fetchImpl = globalThis.fetch} = {}) {
  if (cached && Date.now() - cached.at < CATALOG_TTL_MS) return cached.catalog;
  let catalog = loadCatalog();
  for (const url of urls) {
    try {
      const response = await fetchImpl(url, {signal: AbortSignal.timeout(CATALOG_TIMEOUT_MS)});
      if (!response.ok) continue;
      const remote = await response.json();
      if (remote.format === catalog.format && remote.catalog_version >= catalog.catalog_version) catalog = remote;
      break;
    } catch {
      // Try the next source; the packaged catalog remains a valid baseline.
    }
  }
  cached = {at: Date.now(), catalog};
  return catalog;
}

export function resetCatalogCache() {
  cached = null;
}

let guide = null;

function guideText() {
  if (guide !== null) return guide;
  guide = makePrompt('card', '@@CATALOG@@', null)
    .replace(promptSchema(schemas.card), '（卡牌结构请用 chao_card_schema 工具按需查询）')
    .replace(JSON.stringify(schemas.generation), '（本插件不使用 GenerationResult，直接把 CardSpec 交给 chao_validate_card）')
    .replace('"@@CATALOG@@"', '（词条目录请用 chao_catalog 工具查询）');
  return guide;
}

/** Splits the rule guide on line breaks so each page stays below typical tool-output caps. */
function guidePages() {
  const pages = [];
  let current = '';
  for (const line of guideText().split('\n')) {
    if (current.length + line.length + 1 > PAGE_CHARS && current) {
      pages.push(current);
      current = '';
    }
    current += `${line}\n`;
  }
  if (current) pages.push(current);
  return pages;
}

export function rulesPage(page = 1) {
  const pages = guidePages();
  if (!Number.isInteger(page) || page < 1 || page > pages.length) return {error: `page 需在 1 至 ${pages.length} 之间。`, total_pages: pages.length};
  return {page, total_pages: pages.length, text: pages[page - 1]};
}

const effects = () => schemas.card.definitions.effect.oneOf;
const opOf = entry => entry?.properties?.op?.const;

/** The chao-vfx-v1 recipe format, built from the validator's own limits so it cannot drift from it. */
function vfxReference() {
  return {
    format: 'chao-vfx-v1',
    where: 'media.effects.<时机> 写 "builtin:<id>"（chao_effects 列出全部）或一份配方对象；校验后卡里只保存配方的 SHA-256，配方随卡包作为 effect-<sha256>.json 一起提交。没设置的时机用游戏默认特效。',
    slots: EFFECT_SLOT_NAMES,
    limits: {layers: 12, impact_layers: 8, particles_total: MAX_PARTICLES, seconds: MAX_DURATION, particles_per_layer: 256},
    recipe: {format: '"chao-vfx-v1"', name: '可选，最多 40 字', layers: '1–12 层，按 at（秒，0–2）开始'},
    common: {type: 'particles | shader | projectile | shake', at: '0–2 秒', anchor: 'target（默认，受击/部署的卡）| source（攻击方）| board（战场中心）；impact 只用于弹道的命中层', offset: '[x, y]，-400–400 像素'},
    particles: {texture: `必填：${TEXTURE_HINT}`, amount: '必填 1–256', lifetime: '0.05–2 秒，默认 0.5', emit: '0–1.5 秒内发完，默认 0（一次喷出）', explosiveness: '0–1', shape: 'point | circle | ring | rect | card（卡牌轮廓）', radius: '0–400', extents: '[w, h]，0–800', direction: '[x, y]，-1–1', spread: '0–180 度', speed: '[最小, 最大] 0–3000', gravity: '[x, y] -3000–3000', damping: '[最小, 最大] 0–5000', radial: '[最小, 最大] -3000–3000', scale: '[最小, 最大] 0.02–32', curve: 'flat | shrink | grow | pulse | pop', colors: '1–6 个 #rrggbb 或 #rrggbbaa，随寿命渐变', blend: 'add | mix', angle: '[最小, 最大] -360–360', spin: '[最小, 最大] -1440–1440', align: '粒子朝运动方向', aim: '朝攻击方向发射'},
    shader: {preset: '必填：ring | flash | shockwave | beam | aura | sigil | glow', life: '0.05–2 秒，默认 0.4', radius: '4–600', width: '0–1', color: '#rrggbb', color2: '#rrggbb', strength: '0–2', spin: '-8–8'},
    projectile: {path: 'line | arc | drop（从上方落下）', travel: '0.03–1.5 秒，默认 0.15', count: '1–8', interval: '0–0.4 秒', jitter: '0–80', arc: '-400–400', texture: '同粒子', size: '2–96', color: '#rrggbb', blend: 'add | mix', trail: '粒子设置（不能写 type/at/anchor/offset/emit/shape/radius/extents）', impact: '命中时播放的 1–8 层，不能再有弹道，anchor 只能是 impact'},
    shake: {strength: '0–24', life: '0.05–1 秒'},
    tips: ['总时长（含弹道飞行和命中层）不超过 2.5 秒，粒子总数（弹道的拖尾和命中层按弹数计）不超过 1200。', '先用 chao_effects action=get 取一个相近的内置配方，再改颜色、数量和形状，最后用 action=check 校验。', '手机上“低”画质会减半粒子并关闭震屏，重要的信息不要只靠震屏表达。'],
  };
}
const TEXTURE_HINT = 'dot、glow、spark、ember、smoke、ring、shard、star、plus、bubble、debris、streak，或 Kenney 粒子贴图 circle_01…05、dirt_01…03、fire_01…02、flame_01…06、flare_01、light_01…03、magic_01…05、muzzle_01…05、scorch_01…03、scratch_01、slash_01…04、smoke_01…10、spark_01…07、star_01…09、symbol_02、trace_01…07、twirl_01…03';

export function cardSchema(section = '') {
  const {properties, required, definitions} = schemas.card;
  if (section === 'vfx') return vfxReference();
  if (!section) return {card_fields: Object.keys(properties), required, sections: [...Object.keys(definitions).filter(name => name !== 'effect'), 'card', 'vfx'], effect_ops: effects().map(opOf), usage: '传 section=effect:<op> 查询单个效果，传 section=card 或上面的段名查询结构。'};
  if (section === 'card') return {schema: JSON.parse(promptSchema({type: 'object', properties: Object.fromEntries(Object.entries(properties).filter(([key]) => !['abilities', 'tokens'].includes(key))), required})), note: 'abilities 见 section=ability，tokens 见 section=token。'};
  if (section.startsWith('effect:')) {
    const op = section.slice('effect:'.length), entry = effects().find(item => opOf(item) === op);
    return entry ? {schema: JSON.parse(promptSchema(entry))} : {error: `未知效果 ${op}。`, effect_ops: effects().map(opOf)};
  }
  if (section === 'effect') return {effect_ops: effects().map(opOf), usage: '传 section=effect:<op> 查询单个效果。'};
  return definitions[section] ? {schema: JSON.parse(promptSchema(definitions[section]))} : {error: `未知段 ${section}。`, sections: Object.keys(definitions)};
}

export async function catalogView(kind, query = '', options) {
  const catalog = await currentCatalog(options), needle = query.trim().toLocaleLowerCase();
  const matches = text => !needle || String(text).toLocaleLowerCase().includes(needle);
  if (kind === 'keywords') {
    return catalog.keywords.filter(entry => !entry.archived && matches(`${entry.definition.name}${entry.definition.id}${entry.definition.description}`)).map(({definition}) => ({id: definition.id, version: definition.version, name: definition.name, description: definition.description, parameters: definition.parameters, implementation: definition.implementation.kind}));
  }
  if (kind === 'factions') return catalog.factions.filter(entry => !entry.archived && matches(entry.name)).map(entry => ({faction_id: entry.faction_id, name: entry.name, category: entry.category}));
  if (kind === 'cards') {
    const found = catalog.cards.filter(card => !card.archived && matches(`${card.definition.name}${card.rules_text}`));
    return {total: found.length, shown: Math.min(found.length, MAX_CARD_RESULTS), cards: found.slice(0, MAX_CARD_RESULTS).map(card => ({card_id: card.card_id, revision: card.revision, name: card.definition.name, kind: card.definition.kind, cost: card.definition.cost, author: card.author?.name ?? '', derived: Boolean(card.derived_from), rules_text: card.rules_text}))};
  }
  return {error: 'kind 必须是 keywords、factions 或 cards。'};
}

function missingBasicInfo(definition) {
  return [['rarity', '稀有度'], ['faction_id', '阵营'], ['sin', '罪孽']].filter(([key]) => !Object.hasOwn(definition, key) || (key !== 'sin' && !definition[key])).map(([key, label]) => ({field: key, label}));
}

/** Loads an existing card for revision. The returned replaces object must accompany every later call for this card. */
export async function getCard({cardId = '', name = ''} = {}, options) {
  const catalog = await currentCatalog(options), wanted = name.trim().toLocaleLowerCase();
  if (!cardId && !wanted) return {ok: false, errors: [{path: 'card_id', message: '需要 card_id 或 name。'}]};
  let found = catalog.cards.filter(card => cardId ? card.card_id === cardId : card.definition.name.toLocaleLowerCase().includes(wanted));
  const exact = found.filter(card => card.definition.name.toLocaleLowerCase() === wanted);
  if (exact.length === 1) found = exact;
  if (!found.length) return {ok: false, errors: [{path: 'card_id', message: '卡库里没有找到这张牌。'}]};
  if (found.length > 1) return {ok: false, need_choice: true, message: '匹配到多张牌，请让玩家选择后用 card_id 查询。', matches: found.slice(0, MAX_CARD_RESULTS).map(card => ({card_id: card.card_id, name: card.definition.name, author: card.author?.name ?? '', rules_text: card.rules_text}))};
  const card = found[0];
  if (card.derived_from) return {ok: false, errors: [{path: 'card_id', message: `衍生卡不能单独修改，请修改来源卡《${card.derived_from.name}》（${card.derived_from.card_id}）。`}]};
  return {ok: true, card_id: card.card_id, revision: card.revision, replaces: {card_id: card.card_id, revision: card.revision}, card: card.definition, rules_text: card.rules_text, author: card.author?.name ?? '', series: card.series, archived: Boolean(card.archived), has_art: Boolean(card.art), missing_basic_info: missingBasicInfo(card.definition)};
}

function errorsOf(error) {
  return error.details?.length ? error.details.map(({path, message}) => ({path: path ?? '', message})) : [{path: '', message: error.message}];
}

const effectStore = outputDir => join(outputDir, 'effects');

/** A recipe the plugin produced earlier, or one already published in the repository. */
async function knownEffect(id, {outputDir = defaultOutputDir(), fetchImpl = globalThis.fetch} = {}) {
  const local = join(effectStore(outputDir), effectFileName(id));
  if (existsSync(local)) return {text: readFileSync(local, 'utf8'), published: false};
  for (const base of EFFECT_URLS) {
    try {
      const response = await fetchImpl(base + id + '.json', {signal: AbortSignal.timeout(CATALOG_TIMEOUT_MS)});
      if (response?.ok && !checkEffectBytes(Buffer.from(await response.arrayBuffer()), id).errors.length) return {text: null, published: true};
    } catch {
      // Try the next source.
    }
  }
  return null;
}

/**
 * media.effects may hold a chao-vfx-v1 recipe object per slot; the stored card keeps only its SHA-256.
 * Returns {card, effects: Map<id, text>, errors}. Recipes that are already published need no file.
 */
export async function resolveEffects(input, options = {}) {
  const card = structuredClone(input ?? {}), effects = new Map(), errors = [];
  const owners = [['', card], ...(Array.isArray(card.tokens) ? card.tokens.map((token, index) => [`tokens/${index}/`, token]) : [])];
  for (const [prefix, owner] of owners) {
    const slots = owner?.media?.effects;
    if (!slots || typeof slots !== 'object' || Array.isArray(slots)) continue;
    for (const [slot, value] of Object.entries(slots)) {
      const path = `${prefix}media/effects/${slot}`;
      if (!EFFECT_SLOTS.includes(slot)) { errors.push({path, message: `特效时机只能是 ${EFFECT_SLOTS.join('、')}。`}); continue; }
      if (value && typeof value === 'object' && !Array.isArray(value)) {
        const problem = validateRecipe(value);
        if (problem) { errors.push({path, message: `特效配方无效：${problem}`}); continue; }
        const text = effectText(value), id = effectId(text);
        effects.set(id, text);
        slots[slot] = id;
      } else if (/^[0-9a-f]{64}$/.test(String(value))) {
        const known = await knownEffect(value, options);
        if (!known) errors.push({path, message: '找不到这个特效哈希对应的配方。请直接把配方对象写在这个时机上。'});
        else if (known.text) effects.set(value, known.text);
      }
    }
  }
  return {card, effects, errors};
}

/** Keeps the recipes this plugin produced, so a card that later carries only the hash still validates and packs. */
function rememberEffects(effects, outputDir = defaultOutputDir()) {
  if (!effects.size) return;
  mkdirSync(effectStore(outputDir), {recursive: true});
  for (const [id, text] of effects) writeFileSync(join(effectStore(outputDir), effectFileName(id)), text);
}

const effectSummary = (definition, effects) => [definition, ...(definition.tokens ?? [])].flatMap(owner => Object.entries(owner.media?.effects ?? {}).map(([slot, value]) => {
  const custom = !String(value).startsWith('builtin:');
  const recipe = custom && effects.has(value) ? JSON.parse(effects.get(value)) : null;
  return {card: owner.name, slot, moment: EFFECT_SLOT_NAMES[slot], effect: custom ? value : value, ...(recipe ? {custom: true, seconds: Number(recipeDuration(recipe).toFixed(2)), particles: recipeParticles(recipe)} : {})};
}));

/** Built-in effects, one built-in recipe to start from, or a check of a recipe the model wrote. */
export function effectTool({action = 'list', id = '', recipe = null} = {}) {
  if (action === 'list') return {slots: EFFECT_SLOT_NAMES, builtin: Object.entries(BUILTIN_EFFECTS).map(([key, value]) => ({id: `builtin:${key}`, name: value.name, layers: value.layers.map(layer => layer.type + (layer.preset ? ':' + layer.preset : layer.texture ? ':' + layer.texture : '')).join(' + ')})), usage: '在卡牌 media.effects 里按时机写 "builtin:<id>"，或直接写一份 chao-vfx-v1 配方对象。action=get 取一个内置配方当起点，action=check 校验配方。格式说明见 chao_card_schema section=vfx。'};
  if (action === 'get') {
    const key = String(id).replace(/^builtin:/, '');
    return BUILTIN_EFFECTS[key] ? {id: `builtin:${key}`, recipe: BUILTIN_EFFECTS[key]} : {error: `没有内置特效 ${id}。`};
  }
  if (action === 'check') {
    const problem = validateRecipe(recipe);
    if (problem) return {ok: false, error: problem};
    const text = effectText(recipe);
    return {ok: true, id: effectId(text), seconds: Number(recipeDuration(recipe).toFixed(2)), max_seconds: MAX_DURATION, particles: recipeParticles(recipe), max_particles: MAX_PARTICLES, bytes: Buffer.byteLength(text)};
  }
  return {error: 'action 必须是 list、get 或 check。'};
}

function packageFor(compiled, author, replaces) {
  return {format: SUBMISSION_FORMAT, game_version: `dsh-plugin-${PLUGIN_VERSION}`, author, definition: compiled.definition, definition_hash: compiled.definition_hash, ...(replaces ? {replaces} : {})};
}

function artProblem(path) {
  try {
    if (!statSync(path).isFile()) return `卡面不是文件：${path}`;
    return statSync(path).size > MAX_PNG ? '卡面超过 2 MiB。' : '';
  } catch {
    return `找不到卡面文件：${path}`;
  }
}

const fileName = hash => `card-${hash.slice(0, 12)}`;

/** Runs the same checks as the pull-request workflow, so a card that passes here also passes there. */
export async function validateCard(input, {replaces, artPath, ...options} = {}) {
  const catalog = await currentCatalog(options), keywords = registry(catalog);
  if (artPath) {
    const problem = artProblem(artPath);
    if (problem) return {ok: false, errors: [{path: 'art_path', message: problem}]};
  }
  const resolved = await resolveEffects(input, options);
  if (resolved.errors.length) return {ok: false, errors: resolved.errors};
  const card = resolved.card, effects = resolved.effects;
  let compiled;
  try {
    compiled = compileCard(card, keywords);
  } catch (error) {
    return {ok: false, errors: errorsOf(error)};
  }
  const directory = mkdtempSync(join(tmpdir(), 'chao-card-'));
  let target;
  try {
    const base = fileName(compiled.definition_hash), path = join(directory, `${base}.card.json`);
    writeFileSync(path, JSON.stringify(packageFor(compiled, '校验', replaces)));
    if (artPath) copyFileSync(artPath, join(directory, `${base}.png`));
    for (const [id, text] of effects) writeFileSync(join(directory, effectFileName(id)), text);
    const result = checkSubmission(path, catalog, {skipMedia: true});
    if (result.errors.length) return {ok: false, errors: result.errors.map(message => ({path: '', message}))};
    target = result.target;
  } finally {
    rmSync(directory, {recursive: true, force: true});
  }
  const {rules_text} = cardPresentation(compiled.definition, keywords, compiled.compiled_program.expanded_definition);
  rememberEffects(effects, options.outputDir);
  const used = effectSummary(compiled.definition, effects);
  return {ok: true, name: compiled.definition.name, rules_text, definition_hash: compiled.definition_hash, has_art: Boolean(artPath), replaced: replacedSummary(target), ...(used.length ? {effects: used, card: compiled.definition} : {}), compiled, effect_texts: effects};
}

export function defaultOutputDir() {
  return process.env.CHAO_CARDS_OUTPUT || join(homedir(), '巢战卡牌');
}

const packError = (path, message) => ({ok: false, errors: [{path, message}]});

/**
 * Validates every card and then the pack as a whole, with the same checker CI runs, so a pack that passes here passes there.
 * spec: {name, description?, author, cards: [{card, replaces?, art_path?}]}
 */
export async function buildPack(spec, options = {}) {
  const author = String(spec?.author ?? '').trim(), name = String(spec?.name ?? '').trim(), description = String(spec?.description ?? '').trim();
  if (!author || [...author].length > 64) return packError('author', '署名需为 1 至 64 个字符。');
  if (!name || [...name].length > 32) return packError('name', '卡包名称需为 1 至 32 个字符。');
  if ([...description].length > 300) return packError('description', '卡包简介最多 300 个字符。');
  const items = Array.isArray(spec?.cards) ? spec.cards : [];
  if (!items.length || items.length > MAX_PACK_CARDS) return packError('cards', `卡包需要包含 1 至 ${MAX_PACK_CARDS} 张卡。`);
  const errors = [], checked = [];
  for (const [index, item] of items.entries()) {
    const result = await validateCard(item?.card, {replaces: item?.replaces, artPath: item?.art_path, ...options});
    if (!result.ok) errors.push(...result.errors.map(error => ({path: `cards/${index}${error.path ? '/' + error.path : ''}`, message: `第 ${index + 1} 张：${error.message}`})));
    else checked.push({...result, replaces: item.replaces, art_path: item.art_path});
  }
  if (errors.length) return {ok: false, errors};
  const entries = checked.map(card => ({definition: card.compiled.definition, definition_hash: card.definition_hash, ...(card.replaces ? {replaces: card.replaces} : {})}));
  const pack = {format: PACK_FORMAT, game_version: `dsh-plugin-${PLUGIN_VERSION}`, author, name, ...(description ? {description} : {}), cards: entries};
  const digest = packHash(entries);
  const catalog = await currentCatalog(options);
  const directory = mkdtempSync(join(tmpdir(), 'chao-pack-'));
  try {
    const path = join(directory, packFileName(digest));
    writeFileSync(path, JSON.stringify(pack));
    for (const card of checked) if (card.art_path) copyFileSync(card.art_path, join(directory, packArtName(digest, card.definition_hash)));
    for (const [id, text] of effectTexts(checked)) writeFileSync(join(directory, effectFileName(id)), text);
    const result = checkPack(path, catalog, {skipMedia: true});
    if (result.errors.length) return {ok: false, errors: result.errors.map(message => ({path: '', message}))};
  } finally {
    rmSync(directory, {recursive: true, force: true});
  }
  const summary = checked.map(card => ({name: card.name, rules_text: card.rules_text, has_art: Boolean(card.art_path), ...(card.effects ? {effects: card.effects} : {}), ...(card.replaced ? {replaced: card.replaced} : {})}));
  return {ok: true, pack, digest, checked, cards: summary};
}

/** Recipe files the pack has to bring (published ones are already in the repository). */
const effectTexts = checked => new Map(checked.flatMap(card => [...(card.effect_texts ?? new Map())]));

/** Writes the pack, its art and its effect files into one folder that can be uploaded to GitHub as-is, or imported into the game. */
export async function savePack(spec, {outputDir = defaultOutputDir(), ...options} = {}) {
  const built = await buildPack(spec, options);
  if (!built.ok) return built;
  const folder = join(outputDir, 'packs', packFileName(built.digest).replace('.pack.json', ''));
  rmSync(folder, {recursive: true, force: true});
  mkdirSync(folder, {recursive: true});
  const packFile = join(folder, packFileName(built.digest));
  writeFileSync(packFile, JSON.stringify(built.pack));
  const artFiles = [];
  for (const card of built.checked) {
    if (!card.art_path) continue;
    const target = join(folder, packArtName(built.digest, card.definition_hash));
    copyFileSync(card.art_path, target);
    artFiles.push(target);
  }
  const effectFiles = [];
  for (const [id, text] of effectTexts(built.checked)) {
    const target = join(folder, effectFileName(id));
    writeFileSync(target, text);
    effectFiles.push(target);
  }
  return {ok: true, name: built.pack.name, card_count: built.pack.cards.length, cards: built.cards, folder, pack_file: packFile, art_files: artFiles, effect_files: effectFiles, upload_url: `${REPO}/upload/main/submissions/inbox`, submit_note: `打开 upload_url，把 ${folder} 里的全部文件拖进网页，选择 Propose changes，再创建 Pull Request。`, game_import_note: `在游戏“创作工坊 → 导入卡包”选择 ${packFile}，可以把整包导入本地卡库，组牌试玩。`, pack: built.pack, digest: built.digest, checked: built.checked};
}

export function issueLink(title, details, card = '') {
  const base = `${REPO}/issues/new?template=bug.yml&title=${encodeURIComponent(`[报错] ${title}`)}&version=${encodeURIComponent(`dsh-plugin-${PLUGIN_VERSION}`)}&details=${encodeURIComponent(details)}`;
  const withCard = card ? `${base}&card=${encodeURIComponent(card)}` : base;
  return withCard.length <= URL_LIMIT ? {url: withCard, card_included: Boolean(card)} : {url: base, card_included: false, note: '卡牌 JSON 较长，请手动粘贴到 Issue 的卡牌栏。'};
}

function configPath(outputDir) {
  return join(outputDir, 'config.json');
}

function rememberedGame(outputDir) {
  try {
    return JSON.parse(readFileSync(configPath(outputDir), 'utf8')).game_path ?? '';
  } catch {
    return '';
  }
}

const needGame = message => ({ok: false, need_game_path: true, message});

/** Plays the card in the real game engine. Only runs an existing Frontline*.exe, never an arbitrary program. */
export async function trialCard(card, {scenario = {}, gamePath = '', outputDir = defaultOutputDir(), timeoutMs = TRIAL_TIMEOUT_MS, ...options} = {}) {
  const exe = gamePath || process.env.CHAO_GAME_EXE || rememberedGame(outputDir);
  if (!exe) return needGame(`请提供 ${MIN_GAME_VERSION} 或更新版本 Frontline-*.exe 的完整路径，只需提供一次。`);
  if (!GAME_NAME.test(basename(exe)) || !existsSync(exe)) return needGame(`找不到游戏程序：${exe}。需要 Frontline-*.exe 的完整路径。`);
  const checked = await validateCard(card, options);
  if (!checked.ok) return checked;
  if (gamePath) {
    mkdirSync(outputDir, {recursive: true});
    writeFileSync(configPath(outputDir), JSON.stringify({game_path: gamePath}));
  }
  const catalog = await currentCatalog(options);
  const directory = mkdtempSync(join(tmpdir(), 'chao-trial-'));
  try {
    const job = join(directory, 'job.json'), report = join(directory, 'report.json');
    writeFileSync(job, JSON.stringify({card: checked.compiled.definition, keywords: catalog.keywords.map(entry => entry.definition), scenario}));
    try {
      await promisify(execFile)(exe, ['--headless', '--', `--card-trial=${job}`, `--card-trial-out=${report}`], {timeout: timeoutMs, windowsHide: true});
    } catch (error) {
      if (!existsSync(report)) return {ok: false, error: `游戏没有返回试卡结果，可能版本低于 ${MIN_GAME_VERSION}：${error.message.slice(0, 200)}`};
    }
    if (!existsSync(report)) return {ok: false, error: `游戏没有返回试卡结果，可能版本低于 ${MIN_GAME_VERSION}。`};
    return JSON.parse(readFileSync(report, 'utf8'));
  } finally {
    rmSync(directory, {recursive: true, force: true});
  }
}
