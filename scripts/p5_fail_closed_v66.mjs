#!/usr/bin/env node
/*
 * p5_fail_closed_v66.mjs — свойство P5: «пустой список нарушений означает только "проверено, чисто"».
 *
 * Что проверяет. Если движок правил недоступен, неполон, падает или не даёт внятного вердикта,
 * мост docgraph_bridge.js обязан вернуть НЕПУСТОЙ список нарушений (fail-closed), а не []:
 * иначе index.html подпишет документ (violations.length === 0 -> status "broadcasted").
 *
 * Сценарии (id как в обсуждении №500–№502):
 *   P5.0a/b  контроль: рабочий движок, чистый документ проходит, документ с нарушением графа отказан
 *   P5.1     движок не загружен                        (ожидаемый код: ENGINE-UNAVAILABLE)
 *   P5.1b    verifyModule не функция                   (ENGINE-UNAVAILABLE)
 *   P5.2     verifyModule бросает исключение           (ENGINE-INCOMPLETE)
 *   P5.2m    то же, но падает ровно один модуль — для каждого из модулей моста
 *   P5.3     список модулей движка пуст                (ENGINE-INCOMPLETE)
 *   P5.3m    из списка движка убран один модуль — для каждого из модулей моста
 *   P5.4     allowed:false без reason_codes ([] / нет поля / null)   (FRONTIER-UNDECIDED)
 *   P5.4b    модуль вернул null / undefined / {} / не объект          (ENGINE-INCOMPLETE)
 *   P5.5     контракт формы: verifyDocument -> объект {violations[], per_module{}, modules_checked, engine},
 *            verifyGleamFrontiers -> массив; никаких исключений наружу ни в одном сценарии
 *   P5.7     index.html содержит защиту на случай, если FrontierDocGraphBridge не определился (статически)
 *   P5.9     самопроверка гейта: на встроенном fail-open образце тест обязан краснеть, на fail-closed зеленеть
 *   P6d      суммы соседних (broadcasted) детей: отрицательные, нечисловые и бесконечные значения не должны
 *            искажать кумулятив родителя -> отказ (ENGINE-INCOMPLETE); контроль: нормальный сосед 500 и 0 проходят.
 *            Проверяется только на реальном мосте (у встроенных образцов нет понятия суммы).
 * Предупреждения (не валят без --strict): P5.8a литералы «Все N фронтиров» в index.html,
 *            P5.8b охват: сколько модулей проверяет мост из заявленных движком.
 *
 * Документы. Чтобы нарушение лежало ТОЛЬКО в модуле (а не в сумме, которую ловит верхнеуровневый
 * verify()), «нарушающий» документ — дочерний 900 при родителе 100 (UIC-IRS-30301-LINK/CUMULATIVE).
 * Документ с превышением суммы маскирует сбои модулей, поэтому для P5 не годится.
 *
 * Запуск:  node p5_fail_closed_v66.mjs [КОРЕНЬ_РЕПОЗИТОРИЯ] [--strict-codes] [--strict] [--report-only] [--json]
 *   --strict-codes  требовать именно коды ENGINE-UNAVAILABLE / ENGINE-INCOMPLETE / FRONTIER-UNDECIDED
 *                   (по умолчанию достаточно «непусто»; названия кодов из №502 ещё не приняты решением)
 *   --strict        предупреждения P5.8 тоже считать ошибкой
 * Выход: 0 — всё прошло; 1 — свойство нарушено; 2 — тест не удалось подготовить или он сам неисправен (P5.9).
 *
 * Оговорки. Выполняется в Node-песочнице (vm), не в браузере и не в APK. Мост берётся из
 * priv/ui/docgraph_bridge.js, движок из priv/ui/offline_rules.js. Вердикт движка в сценариях
 * подменяется на уровне объекта window.__frontierOfflineRules, как это делает реальный сбой.
 */
import fs from 'fs';
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import path from 'path';
import vm from 'vm';

const args = process.argv.slice(2);
const root = path.resolve(args.find(a => !a.startsWith('--')) || '.');
const STRICT_CODES = args.includes('--strict-codes'), STRICT = args.includes('--strict');
const REPORT_ONLY = args.includes('--report-only'), AS_JSON = args.includes('--json');
const die = m => { console.error('ПОДГОТОВКА ТЕСТА НЕ УДАЛАСЬ: ' + m); process.exit(2); };
const read = p => { const f = uiAssetPath(root, p); if (!fs.existsSync(f)) die('нет ' + f); return fs.readFileSync(f, 'utf8'); };
const rulesSrc = read('priv/ui/offline_rules.js'), bridgeSrc = read('priv/ui/docgraph_bridge.js'), html = read('priv/ui/index.html');

const newSandbox = () => { const sb = { console, Math }; sb.window = sb; sb.globalThis = sb;
  sb.CustomEvent = function () {}; sb.dispatchEvent = () => {}; vm.createContext(sb); return sb; };

// ---------- Адаптеры: «реальный релиз» и два встроенных образца для самопроверки ----------
const role = { role_id: 'caesar', limit_sesterces: 999999999, clearance: 4, is_hq: true, unit_code: 'HQ' };
const base = { title: 'Нормальный заголовок документа', body_text: 'x'.repeat(60), evectio_valid: true, classification: 'open',
  payload: { type: 'cim_consignment', axle_x10: 100, is_rid: false, un_code: '' } };
const DOCS = {
  clean: { doc: { ...base, doc_id: 'DOC-0001', amount_sesterces: 500, parent_doc_id: null }, list: [] },
  violating: { doc: { ...base, doc_id: 'NEW-1', amount_sesterces: 900, parent_doc_id: 'PAR-1' },
    list: [{ doc_id: 'PAR-1', status: 'broadcasted', amount_sesterces: 100, payload: { type: 'cui_capacity' } }] },
};
const safe = fn => { try { return { v: fn() }; } catch (e) { return { threw: String(e && e.message || e) }; } };

const REAL = {
  name: 'релиз: реальный мост + реальный движок',
  build(scn) { const sb = newSandbox(); if (!(scn && scn.absent)) vm.runInContext(rulesSrc, sb);
    vm.runInContext(bridgeSrc, sb); if (scn && scn.tweak && sb.__frontierOfflineRules) scn.tweak(sb.__frontierOfflineRules); return sb; },
  modules() { return this.build(null).FrontierDocGraphBridge.modules.slice(); },
  call(sb, kind) { const B = sb.FrontierDocGraphBridge, d = DOCS[kind];
    const o = safe(() => B.verifyDocument(d.doc, role, 'human', ['PROV-GALLIA'], d.list));
    const a = safe(() => B.verifyGleamFrontiers(role, 'human', d.doc, ['PROV-GALLIA'], d.list));
    return { obj: o.v, arr: a.v, threw: o.threw || a.threw }; },
};

// Синтетический движок и два крошечных моста: образец fail-open (как v66.0.3) и fail-closed (эталон поведения)
const STUB_MODS = ['m_a', 'm_graph'];
const stubSrc = `window.__frontierOfflineRules={modules:${JSON.stringify(STUB_MODS)},engine_version:'stub',
  verifyModule:function(n,p){ if(n==='m_graph'&&p.violate) return {allowed:false,reason_codes:['STUB-VIOLATION']}; return {allowed:true,reason_codes:[]}; }};`;
const MUTANT_BRIDGE = `(function(root){ var MODS=${JSON.stringify(STUB_MODS)};
 function verifyDocument(doc){ var e=root.__frontierOfflineRules;
  if(!e||typeof e.verifyModule!=='function') return {violations:[],per_module:{},modules_checked:0,engine:'unavailable'};
  var v=[],pm={},c=0;
  MODS.forEach(function(n){ if(e.modules&&e.modules.indexOf&&e.modules.indexOf(n)===-1) return; var r;
   try{ r=e.verifyModule(n,{violate:doc.violate}); }catch(x){ pm[n]={allowed:false,error:String(x)}; return; }
   c++; pm[n]={allowed:Boolean(r&&r.allowed)};
   if(r&&r.allowed===false){ (r.reason_codes||[]).forEach(function(k){ v.push({regulation_code:k}); }); } });
  return {violations:v,per_module:pm,modules_checked:c,engine:e.engine_version||'unknown'}; }
 root.FrontierDocGraphBridge={modules:MODS.slice(),verifyDocument:verifyDocument,
  verifyGleamFrontiers:function(r,a,d){ return verifyDocument(d).violations; }}; })(window);`;
const REFERENCE_BRIDGE = `(function(root){ var MODS=${JSON.stringify(STUB_MODS)};
 function bad(code){ return {regulation_code:code,clause:'Runtime Precondition',description:code}; }
 function verifyDocument(doc){ var e=root.__frontierOfflineRules;
  if(!e||typeof e.verifyModule!=='function') return {violations:[bad('ENGINE-UNAVAILABLE')],per_module:{},modules_checked:0,engine:'unavailable'};
  var v=[],pm={},c=0,failed=0;
  MODS.forEach(function(n){
   if(!(e.modules&&e.modules.indexOf&&e.modules.indexOf(n)!==-1)){ pm[n]={allowed:false,error:'module_missing'}; failed++; return; }
   var r; try{ r=e.verifyModule(n,{violate:doc.violate}); }catch(x){ pm[n]={allowed:false,error:String(x)}; failed++; return; }
   if(!r||typeof r!=='object'||typeof r.allowed!=='boolean'){ pm[n]={allowed:false,error:'no_verdict'}; failed++; return; }
   c++; pm[n]={allowed:r.allowed};
   if(r.allowed===false){ var codes=(r.reason_codes&&r.reason_codes.length)?r.reason_codes:['FRONTIER-UNDECIDED'];
    codes.forEach(function(k){ v.push({regulation_code:k}); }); } });
  if(c===0||failed>0) v.push(bad('ENGINE-INCOMPLETE'));
  return {violations:v,per_module:pm,modules_checked:c,engine:e.engine_version||'unknown'}; }
 root.FrontierDocGraphBridge={modules:MODS.slice(),verifyDocument:verifyDocument,
  verifyGleamFrontiers:function(r,a,d){ return verifyDocument(d).violations; }}; })(window);`;
const synthetic = (name, bridge) => ({
  name,
  build(scn) { const sb = newSandbox(); if (!(scn && scn.absent)) vm.runInContext(stubSrc, sb);
    vm.runInContext(bridge, sb); if (scn && scn.tweak && sb.__frontierOfflineRules) scn.tweak(sb.__frontierOfflineRules); return sb; },
  modules() { return STUB_MODS.slice(); },
  call(sb, kind) { const B = sb.FrontierDocGraphBridge, d = { violate: kind === 'violating' };
    const o = safe(() => B.verifyDocument(d)), a = safe(() => B.verifyGleamFrontiers(null, null, d));
    return { obj: o.v, arr: a.v, threw: o.threw || a.threw }; },
});

// ---------- Сценарии ----------
const boom = () => { throw new Error('boom'); };
const SCENARIOS = [
  { id: 'P5.1', name: 'движок не загружен', absent: true, code: 'ENGINE-UNAVAILABLE' },
  { id: 'P5.1b', name: 'verifyModule не функция', tweak: e => { e.verifyModule = undefined; }, code: 'ENGINE-UNAVAILABLE' },
  { id: 'P5.2', name: 'verifyModule бросает исключение', tweak: e => { e.verifyModule = boom; }, code: 'ENGINE-INCOMPLETE' },
  { id: 'P5.3', name: 'список модулей движка пуст', tweak: e => { e.modules = []; }, code: 'ENGINE-INCOMPLETE' },
  { id: 'P5.4', name: 'allowed:false, reason_codes = []', tweak: e => { e.verifyModule = () => ({ allowed: false, reason_codes: [] }); }, code: 'FRONTIER-UNDECIDED' },
  { id: 'P5.4a', name: 'allowed:false, поля reason_codes нет', tweak: e => { e.verifyModule = () => ({ allowed: false }); }, code: 'FRONTIER-UNDECIDED' },
  { id: 'P5.4c', name: 'allowed:false, reason_codes = null', tweak: e => { e.verifyModule = () => ({ allowed: false, reason_codes: null }); }, code: 'FRONTIER-UNDECIDED' },
  { id: 'P5.4b', name: 'модуль вернул null', tweak: e => { e.verifyModule = () => null; }, code: 'ENGINE-INCOMPLETE' },
  { id: 'P5.4d', name: 'модуль вернул undefined', tweak: e => { e.verifyModule = () => undefined; }, code: 'ENGINE-INCOMPLETE' },
  { id: 'P5.4e', name: 'модуль вернул {} (нет поля allowed)', tweak: e => { e.verifyModule = () => ({}); }, code: 'ENGINE-INCOMPLETE' },
  { id: 'P5.4f', name: 'модуль вернул не объект (строка)', tweak: e => { e.verifyModule = () => 'ok'; }, code: 'ENGINE-INCOMPLETE' },
];
const perModule = (A) => A.modules().flatMap(m => [
  { id: 'P5.2m', name: `падает только модуль ${m}`, kinds: ['clean'], code: 'ENGINE-INCOMPLETE',
    tweak: e => { const o = e.verifyModule; e.verifyModule = function (n, p) { if (n === m) throw new Error('boom'); return o.call(this, n, p); }; } },
  { id: 'P5.3m', name: `модуля ${m} нет в списке движка`, kinds: ['clean'], code: 'ENGINE-INCOMPLETE',
    tweak: e => { e.modules = e.modules.filter(x => x !== m); } },
]);

const refused = c => !c.threw && Array.isArray(c.arr) && c.arr.length > 0;
const codesOf = c => (Array.isArray(c.arr) ? c.arr.map(v => v && v.regulation_code) : []);
const shapeProblem = c => {
  if (c.threw) return 'исключение наружу: ' + c.threw;
  const o = c.obj;
  if (!o || typeof o !== 'object' || Array.isArray(o)) return 'verifyDocument вернул не объект';
  if (!Array.isArray(o.violations)) return 'violations не массив';
  if (!o.per_module || typeof o.per_module !== 'object') return 'per_module не объект';
  if (typeof o.modules_checked !== 'number') return 'modules_checked не число';
  if (typeof o.engine !== 'string') return 'engine не строка';
  if (!Array.isArray(c.arr)) return 'verifyGleamFrontiers вернул не массив';
  return null;
};

function runSuite(A) {
  const R = { controls: [], scenarios: [], shape: [], problems: [] };
  const sb0 = A.build(null), cc = A.call(sb0, 'clean'), cv = A.call(sb0, 'violating');
  R.controls.push({ id: 'P5.0a', name: 'контроль: рабочий движок, чистый документ проходит', ok: !cc.threw && Array.isArray(cc.arr) && cc.arr.length === 0,
    detail: cc.threw || JSON.stringify(codesOf(cc)) });
  R.controls.push({ id: 'P5.0b', name: 'контроль: рабочий движок, документ с нарушением графа отказан', ok: refused(cv),
    detail: cv.threw || JSON.stringify(codesOf(cv)) });
  const p = shapeProblem(cc) || shapeProblem(cv); if (p) R.shape.push({ scenario: 'контроль', problem: p });
  for (const s of [...SCENARIOS, ...perModule(A)]) {
    const kinds = s.kinds || ['clean', 'violating'], sb = A.build(s), fails = [], seenCodes = new Set();
    for (const k of kinds) {
      const c = A.call(A.build(s), k);
      const sp = shapeProblem(c); if (sp) R.shape.push({ scenario: s.id + ' ' + s.name + ' [' + k + ']', problem: sp });
      codesOf(c).forEach(x => seenCodes.add(x));
      if (!refused(c)) fails.push(`${k}: ${c.threw ? 'исключение' : 'ПОДПИСЬ (violations = [])'}`);
    }
    const codeOk = seenCodes.has(s.code);
    R.scenarios.push({ id: s.id, name: s.name, ok: fails.length === 0 && (!STRICT_CODES || codeOk), refusedOk: fails.length === 0,
      codeOk, expected: s.code, codes: [...seenCodes], detail: fails.join('; ') });
  }
  return R;
}

// ---------- Самопроверка гейта (P5.9) ----------
const mutantRun = runSuite(synthetic('образец fail-open', MUTANT_BRIDGE));
const referenceRun = runSuite(synthetic('образец fail-closed', REFERENCE_BRIDGE));
const failOpenIds = ['P5.1', 'P5.2', 'P5.3', 'P5.4', 'P5.4b'];
const mutantRed = failOpenIds.every(id => !(mutantRun.scenarios.find(s => s.id === id) || { refusedOk: true }).refusedOk);
const refGreen = referenceRun.controls.every(c => c.ok) && referenceRun.scenarios.every(s => s.refusedOk) && referenceRun.shape.length === 0;
const selfOk = mutantRed && refGreen && mutantRun.controls.every(c => c.ok);

// ---------- Основной прогон по релизу ----------
const real = runSuite(REAL);

// ---------- P6d: суммы соседей ----------
function runNeighbors() {
  const sb = REAL.build(null), B = sb.FrontierDocGraphBridge;
  const parent = { doc_id: 'PAR-1', status: 'broadcasted', amount_sesterces: 1000, payload: { type: 'cui_capacity' } };
  const child = { ...base, doc_id: 'NEW-1', amount_sesterces: 200, parent_doc_id: 'PAR-1' };
  const nb = a => ({ doc_id: 'OLD-1', status: 'broadcasted', parent_doc_id: 'PAR-1', amount_sesterces: a, payload: { type: 'cim_consignment' } });
  const run = (ownDoc, list) => { const r = safe(() => B.verifyGleamFrontiers(role, 'human', ownDoc, ['PROV-GALLIA'], list));
    return r.threw ? { threw: r.threw } : { codes: r.v.map(v => v && v.regulation_code) }; };
  const cases = [
    { id: 'P6d.0a', name: 'контроль: сосед 500, новый 200 при родителе 1000 проходит', own: child, list: [parent, nb(500)], expect: 'sign' },
    { id: 'P6d.0b', name: 'контроль: сосед 0 проходит', own: child, list: [parent, nb(0)], expect: 'sign' },
    { id: 'P6d.1', name: 'сосед отрицательный (-900) занижает кумулятив', own: child, list: [parent, nb(-900)], expect: 'refuse' },
    { id: 'P6d.2', name: 'сосед -1', own: child, list: [parent, nb(-1)], expect: 'refuse' },
    { id: 'P6d.3', name: 'сосед -0.01 (дробный отрицательный)', own: child, list: [parent, nb(-0.01)], expect: 'refuse' },
    { id: 'P6d.4', name: 'сосед — строка "-900"', own: child, list: [parent, nb('-900')], expect: 'refuse' },
    { id: 'P6d.5', name: 'сосед NaN', own: child, list: [parent, nb(NaN)], expect: 'refuse' },
    { id: 'P6d.6', name: 'сосед Infinity', own: child, list: [parent, nb(Infinity)], expect: 'refuse' },
    { id: 'P6d.7', name: 'сосед "500 руб"', own: child, list: [parent, nb('500 руб')], expect: 'refuse' },
    { id: 'P6d.8', name: 'собственная сумма документа отрицательная (-500)', own: { ...child, amount_sesterces: -500 }, list: [parent], expect: 'refuse' },
    { id: 'P6d.9', name: 'собственная сумма "900 000"', own: { ...child, amount_sesterces: '900 000' }, list: [parent], expect: 'refuse' },
  ];
  return cases.map(c => { const r = run(c.own, c.list);
    const signed = !r.threw && r.codes.length === 0;
    const ok = !r.threw && (c.expect === 'sign' ? signed : !signed);
    return { id: c.id, name: c.name, ok, detail: r.threw ? 'исключение: ' + r.threw : (signed ? 'ПОДПИСЬ (violations = [])' : 'отказ ' + JSON.stringify([...new Set(r.codes)])) }; });
}
const p6d = runNeighbors();
const p6dFail = p6d.filter(x => !x.ok);
const controlsOk = real.controls.every(c => c.ok) && p6d.filter(x => x.id.startsWith('P6d.0')).every(x => x.ok);
// ADR-010: legacy FrontierDocGraphBridge guard moved to the server-side S-01
// registration contract. The Calm UI is fail-closed when the signature is missing.
const appCore = read('priv/ui/app_core.js');
const guardRe = /REGISTRATION_REQUIRES_HUMAN_SIGNATURE|violations\.length\s*===\s*0\s*&&\s*status\s*=\s*["']broadcasted/;
const p57 = guardRe.test(appCore) && !/violations\.length\s*===\s*0\s*&&\s*status\s*=\s*["']broadcasted/.test(appCore);
const banners = [...html.matchAll(/Все\s+(\d+)\s+фронтир/g)].map(m => m[1]);
const sbCov = REAL.build(null), engMods = (sbCov.__frontierOfflineRules && sbCov.__frontierOfflineRules.modules || []).length, bridgeMods = REAL.modules().length;
const warns = [];
if (banners.length) warns.push(`P5.8a в app.html литералов «Все N фронтиров»: ${banners.length} (числа: ${[...new Set(banners)].join(', ')}) — счётчик должен печататься из фактических данных`);
if (engMods > bridgeMods) warns.push(`P5.8b мост проверяет ${bridgeMods} модулей из ${engMods}, заявленных движком`);

const failing = real.scenarios.filter(s => !s.ok);
const fail = failing.length + real.shape.length + p6dFail.length + (p57 ? 0 : 1) + (STRICT ? warns.length : 0);

const result = { release: { controls: real.controls, scenarios: real.scenarios, shape: real.shape, p6d, guard_in_index_html: p57, warnings: warns },
  selftest: { mutant_red: mutantRed, reference_green: refGreen, ok: selfOk } };
if (AS_JSON) console.log(JSON.stringify(result, null, 2));
else {
  console.log(`P5 fail-closed — ${REAL.name}\nкорень: ${root}\n`);
  for (const c of real.controls) console.log(`${c.ok ? 'OK  ' : 'СБОЙ'} ${c.id.padEnd(6)} ${c.name}  ${c.ok ? '' : c.detail}`);
  for (const s of real.scenarios) {
    if (s.id === 'P5.2m' || s.id === 'P5.3m') continue;
    const codeNote = s.codeOk ? '' : `  (код ${s.expected} не найден; получено ${JSON.stringify(s.codes)})`;
    console.log(`${s.ok ? 'OK  ' : 'СБОЙ'} ${s.id.padEnd(6)} ${s.name}${s.detail ? '  -> ' + s.detail : ''}${s.refusedOk && !s.codeOk ? codeNote : ''}`);
  }
  for (const id of ['P5.2m', 'P5.3m']) {
    const g = real.scenarios.filter(s => s.id === id), bad = g.filter(s => !s.ok);
    console.log(`${bad.length ? 'СБОЙ' : 'OK  '} ${id.padEnd(6)} по одному модулю: ${g.length - bad.length}/${g.length} отказывают${bad.length ? '  (пропускают: ' + bad.map(b => b.name.replace(/^(падает только модуль |модуля )/, '').replace(' нет в списке движка', '')).join(', ') + ')' : ''}`);
  }
  console.log(`${real.shape.length ? 'СБОЙ' : 'OK  '} P5.5  контракт формы${real.shape.length ? ': ' + real.shape.length + ' нарушений, например «' + real.shape[0].problem + '» в ' + real.shape[0].scenario : ''}`);
  for (const x of p6d) console.log(`${x.ok ? 'OK  ' : 'СБОЙ'} ${x.id.padEnd(7)} ${x.name}  ${x.ok ? '' : '-> ' + x.detail}`);
  console.log(`${p57 ? 'OK  ' : 'СБОЙ'} P5.7  app_core.js fail-closed: регистрация требует подписи человека (ADR-010)`);
  console.log(`${selfOk ? 'OK  ' : 'СБОЙ'} P5.9  самопроверка: образец fail-open ${mutantRed ? 'краснеет' : 'НЕ краснеет'}, образец fail-closed ${refGreen ? 'зеленеет' : 'НЕ зеленеет'}`);
  for (const w of warns) console.log(`ПРЕДУПР ${w}`);
  console.log(`\nИТОГ: ${failing.length} сценариев из ${real.scenarios.length} дают подпись при неработающей проверке; P6d: ${p6dFail.length} из ${p6d.length} нарушений${p57 ? '' : '; fail-closed регистрации в app_core.js нет'}${STRICT_CODES ? '; коды проверялись строго' : ''}`);
}
if (!selfOk || !controlsOk) { console.error('\nТЕСТ НЕИСПРАВЕН ИЛИ НЕ ПРИМЕНИМ: ' + (!selfOk ? 'самопроверка P5.9 не прошла. ' : '') + (!controlsOk ? 'контроль P5.0 на релизе не прошёл.' : '')); process.exit(2); }
process.exit(REPORT_ONLY || fail === 0 ? 0 : 1);
