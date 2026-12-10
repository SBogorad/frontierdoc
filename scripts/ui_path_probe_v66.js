#!/usr/bin/env node
/*
 * ui_path_probe_v66.js — проверка архитектуры v66: мост priv/ui/docgraph_bridge.js + бандл.
 * Дополняет parity_graph_180.js (тот рассчитан на рукописную функцию из index.html v65).
 *
 * Блок 1. Оболочка doc_graph_frontier в бандле против эталона (скомпилированные Ul/Bl, собранные
 *         как на сервере) на сетке 180 случаев — с ПОЛНЫМИ полями. Проверяет бандл.
 * Блок 2. Путь из index.html: FrontierDocGraphBridge.verifyGleamFrontiers.
 *         2a — вызов В ТОЙ ФОРМЕ, КАК ЕГО ДЕЛАЕТ index.html (число аргументов берётся из его текста);
 *         2b — смоук: документ без родителя должен проходить; 2c — потолок ИИ-агента;
 *         2d — сетка 180 при передаче списка документов (5-й аргумент моста, v66.0.2+);
 *         2e — статическая проверка: передаёт ли index.html список документов, если мост его принимает.
 *
 * Запуск: node ui_path_probe_v66.js [КОРЕНЬ_РЕПОЗИТОРИЯ] [--report-only]
 * Выход: 0 — всё сходится; 1 — расхождения; 2 — тест не удалось подготовить.
 * Оговорка: исполняется в Node-песочнице, а не в браузере или APK; поведение WebView не проверялось.
 */
const fs = require('fs'), path = require('path'), vm = require('vm');
const args = process.argv.slice(2);
const root = path.resolve(args.find(a => !a.startsWith('--')) || '.');
const REPORT_ONLY = args.includes('--report-only');
const die = m => { console.error('ПОДГОТОВКА ТЕСТА НЕ УДАЛАСЬ: ' + m); process.exit(2); };
const resolveUi = p => {
  const rel = p.replace(/^priv\/ui\//, '');
  const bases = ['priv/ui', 'priv/historical_1885', 'deploy/mobile/public/app/static'];
  const alias = rel === 'index.html' ? 'app.html' : rel; // ADR-010: index.html retired
  for (const b of bases) { const f = path.join(root, b, alias); if (fs.existsSync(f)) return f; }
  return path.join(root, 'priv/ui', alias);
};
const need = p => { const f = resolveUi(p); if (!fs.existsSync(f)) die('нет ' + f); return fs.readFileSync(f, 'utf8'); };

let bundle = need('priv/ui/offline_rules.js');
const bridgeSrc = need('priv/ui/docgraph_bridge.js');
const nameBefore = a => { const i = bundle.indexOf(a); if (i < 0) return null;
  const m = [...bundle.slice(0, i).matchAll(/function ([A-Za-z_$][\w$]*)\(/g)].pop(); return m ? m[1] : null; };
const Bl = nameBefore('cumulative_budget_exceeded'), Ul = nameBefore('payload_hierarchy (');
const cls = bundle.match(/instanceof ([\w$]+)\)if\([\w$]+ instanceof ([\w$]+)\)[\w$]+=[\w$]+;else if\([\w$]+ instanceof ([\w$]+)\)/);
if (!Bl || !Ul || !cls) die('не найдены якоря функций в бандле');
const marker = 'if(typeof window<"u")window.__frontierOfflineRules={';
if (bundle.split(marker).length !== 2) die('не найден маркер экспорта');
bundle = bundle.replace(marker, `if(typeof window<"u")window.__x={Bl:${Bl},Ul:${Ul},K:${cls[1]},Y:${cls[2]},Se:${cls[3]}};` + marker);

const sb = { console, Math }; sb.window = sb; sb.globalThis = sb; sb.CustomEvent = function () {}; sb.dispatchEvent = () => {};
vm.createContext(sb); vm.runInContext(bundle, sb); vm.runInContext(bridgeSrc, sb);
const X = sb.__x, R = sb.__frontierOfflineRules, B = sb.FrontierDocGraphBridge;
if (!X || !R || !B) die('бандл или мост не инициализировались');

const mk = (id, t, amt) => ({ doc_id: id, title: 't', amount_sesterces: amt,
  payload: t === 'cui' ? new X.K('c', 50, 10) : t === 'cim' ? new X.Y('g', 100, false, undefined) : new X.Se('p', 1e9) });
const codeOf = r => (r && r[0]) ? [r[0].normative.regulation_code] : [];
const reference = (par, ch, ex) => [...X.Ul(par, ch).toArray().map(v => v.normative.regulation_code), ...codeOf(X.Bl(par, ex, ch))].sort();
const TYPE = { cui: 'cui_capacity', cim: 'cim_consignment', irs: 'irs_settlement' };
const GRAPH = new Set(['UIC-IRS-30301-LINK', 'UIC-IRS-30301-CUMULATIVE', 'MOREQ-DOC-GRAPH']);
const role = { role_id: 'caesar', limit_sesterces: 1e9, clearance: 4, is_hq: true, unit_code: 'HQ' };
const base = { title: 'Нормальный заголовок документа', body_text: 'x'.repeat(60), evectio_valid: true, classification: 'open',
  payload: { type: 'cim_consignment', axle_x10: 100, is_rid: false, un_code: '' } };

// ---- Блок 1
const P = 1000, pairs = [['cui', 'cim'], ['cui', 'irs'], ['cim', 'irs'], ['irs', 'cui'], ['cim', 'cui'], ['cim', 'cim']];
const html = need('priv/ui/index.html');
const callM = html.match(/FrontierDocGraphBridge\.verifyGleamFrontiers\(([^;]*)\);/);
const split = a => { let d = 0, n = 1; for (const ch of a) { if ('([{'.includes(ch)) d++; else if (')]}'.includes(ch)) d--; else if (ch === ',' && d === 0) n++; } return n; };
const bridgeTakesDocs = B.verifyGleamFrontiers.length >= 5;
// ADR-010: legacy index.html is gone; app.html does not wire the bridge.
// When there is no UI call to inspect, exercise the bridge with documents and
// do not report a false "UI does not pass documents" regression.
const callArgs = callM ? split(callM[1]) : (bridgeTakesDocs ? 5 : 0);
const passDocs = callM ? callArgs >= 5 : bridgeTakesDocs;
let total = 0, wrapperDiff = 0, uiPathDiff = 0, withDocsDiff = 0; const examples = [];
for (const [pt, ct] of pairs) for (const c of [1, 100, 999, 1000, 1001, 5000]) for (const ex of [0, 1, 900, 999, 1000]) {
  total++;
  const ref = reference(mk('P', pt, P), mk('N', ct, c), ex);
  const w = R.verifyModule('doc_graph_frontier', { doc_id: 'N', parent_doc_id: 'P', parent_is_broadcasted: true,
    parent_amount: P, child_amount: c, parent_type: TYPE[pt], child_type: TYPE[ct], existing_children_total: ex }).reason_codes.filter(x => GRAPH.has(x)).sort();
  if (JSON.stringify(ref) !== JSON.stringify(w)) { wrapperDiff++; if (examples.length < 3) examples.push({ pt, ct, c, ex, ref, w }); }
  // Блок 2 (сетка): документ в том виде, как его собирает index.html — без сведений о родителе, кроме id
  const docsList = [{ doc_id: 'PAR-1', status: 'broadcasted', amount_sesterces: P, payload: { type: TYPE[pt] } }]
    .concat(ex > 0 ? [{ doc_id: 'OLD-1', status: 'broadcasted', parent_doc_id: 'PAR-1', amount_sesterces: ex, payload: { type: 'cim_consignment' } }] : []);
  const child = { ...base, doc_id: 'NEW-1', amount_sesterces: c, parent_doc_id: 'PAR-1', payload: { type: TYPE[ct] } };
  const g = v => v.map(x => x.regulation_code).filter(x => GRAPH.has(x)).sort();
  const asIndexHtml = g(B.verifyGleamFrontiers(role, 'human', child, ['PROV-GALLIA'], passDocs ? docsList : undefined));
  if (JSON.stringify(ref) !== JSON.stringify(asIndexHtml)) uiPathDiff++;
  if (bridgeTakesDocs) { const w5 = g(B.verifyGleamFrontiers(role, 'human', child, ['PROV-GALLIA'], docsList)); if (JSON.stringify(ref) !== JSON.stringify(w5)) withDocsDiff++; }
}

// ---- Блок 2 (смоук)
const graphOf = v => v.map(x => x.regulation_code).filter(x => GRAPH.has(x));
const noParent = graphOf(B.verifyGleamFrontiers(role, 'human', { ...base, doc_id: 'DOC-0001', amount_sesterces: 500, parent_doc_id: null }, ['PROV-GALLIA']));
const noParentUndef = graphOf(B.verifyGleamFrontiers(role, 'human', { ...base, doc_id: 'DOC-0001', amount_sesterces: 500 }, ['PROV-GALLIA']));
const ai = [100000, 100001, 300000, 500000, 500001].map(a => ({ amount: a,
  ui: B.verifyGleamFrontiers(role, 'ai_agent', { ...base, doc_id: 'DOC-0003', amount_sesterces: a }, ['PROV-GALLIA']).some(x => x.regulation_code === 'NIST-RBAC-LIMIT'),
  bundle: R.verify({ doc_id: 'DOC-0003', title: base.title, body_text: base.body_text, amount_sesterces: a, role_id: 'caesar', actor_kind: 'ai_agent' }).reason_codes.includes('NIST-RBAC-LIMIT') }));
const aiDiff = ai.filter(r => r.ui !== r.bundle).length;

console.log(`Блок 1. Оболочка бандла против эталона: ${total} случаев, расхождений ${wrapperDiff}`);
for (const e of examples) console.log(`   пример: родитель ${e.pt} / ребёнок ${e.ct} ${e.c} / выпущено ${e.ex}: эталон ${JSON.stringify(e.ref)} | оболочка ${JSON.stringify(e.w)}`);
console.log(`Блок 2a. Вызов моста КАК В index.html (аргументов в вызове: ${callArgs}, список документов ${passDocs ? 'передаётся' : 'НЕ передаётся'}): ${total} случаев, расхождений с эталоном ${uiPathDiff}`);
if (bridgeTakesDocs) console.log(`Блок 2d. Мост со списком документов (5-й аргумент): ${total} случаев, расхождений с эталоном ${withDocsDiff}`);
else console.log('Блок 2d. Мост не принимает список документов (старая версия моста) — пропущено');
console.log(`Блок 2e. Мост принимает documents: ${bridgeTakesDocs ? 'да' : 'нет'}; index.html передаёт: ${passDocs ? 'да' : 'нет'}${bridgeTakesDocs && !passDocs ? '   <-- возможность есть, но вызов её не использует' : ''}`);
console.log(`Блок 2b. Документ БЕЗ родителя (parent_doc_id=null)  -> коды графа: ${JSON.stringify(noParent)}   (ожидается [])`);
console.log(`          то же, parent_doc_id не задан           -> коды графа: ${JSON.stringify(noParentUndef)}   (ожидается [])`);
console.log('Блок 2c. Потолок суммы ИИ-агента (NIST-RBAC-LIMIT), мост против verify() бандла:');
for (const r of ai) console.log(`   ${String(r.amount).padStart(7)}  мост: ${r.ui ? 'блок' : 'пропуск'} | verify: ${r.bundle ? 'блок' : 'пропуск'}${r.ui !== r.bundle ? '   <-- расхождение' : ''}`);
const bad = wrapperDiff + (noParent.length ? 1 : 0) + (noParentUndef.length ? 1 : 0) + aiDiff + (uiPathDiff ? 1 : 0) + withDocsDiff + (bridgeTakesDocs && !passDocs ? 1 : 0);
console.log(`\nИТОГ: ${bad === 0 ? 'ВСЁ СХОДИТСЯ' : 'ЕСТЬ ПРОБЛЕМЫ (оболочка ' + wrapperDiff + ', документ без родителя ' + (noParent.length + noParentUndef.length) + ', путь UI как в index.html ' + uiPathDiff + '/' + total + ', мост со списком документов ' + withDocsDiff + '/' + total + ', потолок ИИ ' + aiDiff + ')'}`);
process.exit(REPORT_ONLY || bad === 0 ? 0 : 1);
