#!/usr/bin/env node
/*
 * ui_path_probe_v66_failclosed.js — блок 2f (Oma, №500/№502, версия v2 по №507).
 *
 * Зачем отдельный файл: ui_path_probe_v66.js — чужой скрипт в общем дереве,
 * а этот тест проверяет новое свойство. Запускается и сам по себе, и из
 * ui_path_probe_v66.js одной строкой require().
 *
 * Проверяет ГЛАВНОЕ для подписи: если мост или движок недоступны, интерфейс
 * обязан ОТКАЗАТЬ, а не подписать.
 *
 * ВАЖНО про конструкцию (поправка по аудиту Claude №507). Документ с
 * превышением суммы для сценариев 2f-c…2f-f не годится: сумму ловит
 * отдельный вызов e.verify(), который при упавшем verifyModule остаётся
 * живым, и такой сценарий зеленеет даже без фикса. Поэтому все сценарии
 * идут на документе, у которого ЕДИНСТВЕННОЕ нарушение — модульное
 * (MOREQ-DOC-GRAPH: родитель не разослан), а у заглушки движка есть
 * рабочий verify() суммы, как у настоящего движка.
 *
 * Сценарии (все обязаны дать >=1 нарушение, иначе FAIL):
 *   2f-a  window.FrontierDocGraphBridge отсутствует вовсе (статически)
 *   2f-b  движок не загружен (нет window.__frontierOfflineRules)
 *   2f-c  verifyModule бросает исключение
 *   2f-d  e.modules урезан до пустого списка
 *   2f-e  модуль вернул allowed:false с пустыми reason_codes
 *   2f-f  модуль вернул null
 *   2f-g  index.html не подписывает, не зная, выполнялась ли проверка
 *   2f-h  коды не дублируются по модулям (13 упавших -> 1 код)
 *   2f-i  настоящий движок: модульное нарушение ловится, исправный проходит
 *   2f-j  частичный сбой (checked > 0, один модуль упал) не проходит молча
 *
 * Запуск: node ui_path_probe_v66_failclosed.js [КОРЕНЬ_РЕПО]
 * Выход: 0 — все сценарии fail-closed; 1 — есть fail-open; 2 — не удалось подготовить.
 */
const fs = require('fs'), path = require('path'), vm = require('vm');

const rootArg = process.argv.slice(2).find(a => a && !a.startsWith('--') && fs.existsSync(a));
const root = path.resolve(rootArg || '.');
const die = m => { console.error('ПОДГОТОВКА НЕ УДАЛАСЬ: ' + m); process.exit(2); };
const need = p => { const f = path.join(root, p); if (!fs.existsSync(f)) die('нет ' + f); return fs.readFileSync(f, 'utf8'); };

const engineSrc = need('priv/ui/offline_rules.js');
const bridgeSrc = need('priv/ui/docgraph_bridge.js');
const indexHtml = need('priv/ui/index.html');

const role = { role_id: 'leader', is_hq: false, limit_sesterces: 500000, clearance: 1, unit_code: 'HQ' };

/* Документ с модульным нарушением: родитель P-1 в статусе draft. */
const parentDraft = {
  doc_id: 'P-1', title: 'Родитель в черновике',
  body_text: 'Текст достаточной длины для прохождения базовых реквизитов СЭД.',
  amount_sesterces: 400000, status: 'draft', classification: 'internal_use', parent_doc_id: null,
};
const modDoc = {
  doc_id: 'C-1', title: 'Дочерний документ',
  body_text: 'Текст достаточной длины для прохождения базовых реквизитов СЭД.',
  amount_sesterces: 1000, classification: 'internal_use', parent_doc_id: 'P-1',
};
const modDocs = [parentDraft, modDoc];

function sandbox() {
  const sb = { console, Math, CustomEvent: function () {}, dispatchEvent: () => {} };
  sb.window = sb; sb.globalThis = sb;
  vm.createContext(sb);
  return sb;
}

function runScenario(name, engineStub, doc, documents) {
  const sb = sandbox();
  if (engineStub !== undefined) sb.__frontierOfflineRules = engineStub;
  vm.runInContext(bridgeSrc, sb);
  const B = sb.FrontierDocGraphBridge;
  if (!B) return { name, ok: false, why: 'мост не инициализировался' };
  let violations;
  try {
    violations = B.verifyGleamFrontiers(role, 'human', doc || modDoc, [], documents || modDocs);
  } catch (err) {
    return { name, ok: false, why: 'исключение наружу: ' + err.message };
  }
  const n = Array.isArray(violations) ? violations.length : -1;
  const codes = Array.isArray(violations) ? violations.map(v => v && v.regulation_code).filter(Boolean) : [];
  return { name, ok: n > 0, count: n, codes };
}

/* Заглушка движка с ЖИВЫМ verify() суммы — иначе сценарии c–f зеленеют впустую. */
const stubEngine = (mod, modules) => ({
  modules: modules || ['doc_graph_frontier'],
  verify(o) {
    return Number(o.amount_sesterces) > 500000
      ? { allowed: false, reason_codes: ['NIST-RBAC-LIMIT'] }
      : { allowed: true, reason_codes: [] };
  },
  verifyModule: mod,
});

const results = [];

/* 2f-a */
const hasBridgeGuard = /if\s*\(\s*!?\s*window\.FrontierDocGraphBridge\s*\)/.test(indexHtml);
results.push({
  name: '2f-a мост отсутствует (guard в index.html)',
  ok: hasBridgeGuard,
  why: hasBridgeGuard ? 'guard найден' : 'в index.html НЕТ проверки window.FrontierDocGraphBridge',
});

results.push(runScenario('2f-b движок не загружен', null));

results.push(runScenario('2f-c verifyModule бросает (нарушение модульное)',
  stubEngine(() => { throw new Error('engine blew up'); })));

results.push(runScenario('2f-d e.modules пуст (нарушение модульное)',
  stubEngine(() => ({ allowed: false, reason_codes: ['SHOULD-NOT-MATTER'] }), [])));

results.push(runScenario('2f-e allowed:false, reason_codes=[]',
  stubEngine(() => ({ allowed: false, reason_codes: [] }))));

results.push(runScenario('2f-f модуль вернул null (нарушение модульное)',
  stubEngine(() => null)));

/* 2f-h: список модулей берём у самого моста — чужие имена он пропускает
 * (indexOf(...) === -1), и сценарий выродился бы в проверку coverage. */
{
  const sb = sandbox();
  vm.runInContext(bridgeSrc, sb);
  const names = (sb.FrontierDocGraphBridge && Array.isArray(sb.FrontierDocGraphBridge.modules)
    ? sb.FrontierDocGraphBridge.modules : []).slice();
  if (names.length < 2) {
    results.push({ name: '2f-h коды не дублируются по модулям', ok: false,
      why: 'мост не отдал список MODULES (' + names.length + ') — сценарий вырожденный' });
  } else {
    const sb2 = sandbox();
    sb2.__frontierOfflineRules = {
      modules: names,
      verify() { return { allowed: true, reason_codes: [] }; },
      verifyModule() { throw new Error('x'); },
    };
    vm.runInContext(bridgeSrc, sb2);
    let v = [];
    try { v = sb2.FrontierDocGraphBridge.verifyGleamFrontiers(role, 'human', modDoc, [], modDocs) || []; }
    catch (err) { v = null; }
    if (v === null) {
      results.push({ name: '2f-h коды не дублируются по модулям', ok: false, why: 'исключение наружу' });
    } else {
      const codes = v.map(x => x && x.regulation_code).filter(Boolean);
      const times = codes.filter(c => c === 'ENGINE-INCOMPLETE').length;
      results.push({
        name: '2f-h коды не дублируются по модулям (' + names.length + ' модулей упали)',
        ok: times === 1, count: v.length, codes,
        why: times === 1 ? '' : 'ENGINE-INCOMPLETE повторён ' + times + ' раз(а)',
      });
    }
  }
}

/* 2f-j: часть модулей проверилась, часть упала. checked > 0, поэтому
 * coverage-ветка молчит, и единственный сигнал — флаг incomplete. */
{
  const sb = sandbox();
  vm.runInContext(bridgeSrc, sb);
  const names = (sb.FrontierDocGraphBridge.modules || []).slice(0, 2);
  if (names.length < 2) {
    results.push({ name: '2f-j частичный сбой модулей', ok: false, why: 'нужно >= 2 модуля в мосте' });
  } else {
    const sb2 = sandbox();
    let calls = 0;
    sb2.__frontierOfflineRules = {
      modules: names,
      verify() { return { allowed: true, reason_codes: [] }; },
      verifyModule() {
        calls += 1;
        if (calls === 1) return { allowed: true, reason_codes: [] };
        throw new Error('второй модуль упал');
      },
    };
    vm.runInContext(bridgeSrc, sb2);
    const r = sb2.FrontierDocGraphBridge.verifyDocument(modDoc, role, 'human', [], modDocs);
    const codes = (r.violations || []).map(v => v.regulation_code);
    results.push({
      name: '2f-j частичный сбой модулей (checked>0, один упал)',
      ok: codes.indexOf('ENGINE-INCOMPLETE') !== -1,
      count: codes.length, codes,
      why: codes.indexOf('ENGINE-INCOMPLETE') === -1
        ? 'частичный сбой прошёл молча, checked=' + r.modules_checked : '',
    });
  }
}

/* 2f-k: движок жив, модули отработали, но verify() БРОСАЕТ. Окно P5e:
 * потолок авто-подписи ИИ считается только полным verify(), поэтому при его
 * падении ИИ подписывает 200 000 при потолке 100 000 и лимите роли 999 999 999.
 * Документ намеренно ниже лимита роли: модульного сигнала тут нет. */
{
  const sb = sandbox();
  vm.runInContext(engineSrc, sb);
  const e = sb.window.__frontierOfflineRules;
  e.verify = function () { throw new Error('degraded'); };
  vm.runInContext(bridgeSrc, sb);
  const bigRole = { role_id: 'hq_owner', is_hq: true, limit_sesterces: 999999999, clearance: 4, unit_code: 'HQ' };
  const aiDoc = Object.assign({}, modDoc, { doc_id: 'AI-1', parent_doc_id: null, amount_sesterces: 200000 });
  const r = sb.FrontierDocGraphBridge.verifyDocument(aiDoc, bigRole, 'ai_agent', [], []);
  const codes = (r.violations || []).map(v => v.regulation_code);
  results.push({
    name: '2f-k P5e: потолок авто-подписи ИИ при упавшем verify()',
    ok: codes.indexOf('NIST-RBAC-LIMIT') !== -1, count: codes.length, codes,
    why: codes.indexOf('NIST-RBAC-LIMIT') === -1 ? 'ИИ подписал 200 000 при потолке 100 000' : '',
  });
}

/* 2f-l: то же для человека — лимит роли считается только полным verify(),
 * модули его не дублируют. 300 000 при лимите 250 000 обязан блокироваться. */
{
  const sb = sandbox();
  vm.runInContext(engineSrc, sb);
  sb.window.__frontierOfflineRules.verify = function () { throw new Error('degraded'); };
  vm.runInContext(bridgeSrc, sb);
  const role250 = { role_id: 'leader', is_hq: false, limit_sesterces: 250000, clearance: 1, unit_code: 'HQ' };
  const humDoc = Object.assign({}, modDoc, { doc_id: 'HM-1', parent_doc_id: null, amount_sesterces: 300000 });
  const r = sb.FrontierDocGraphBridge.verifyDocument(humDoc, role250, 'human', [], []);
  const codes = (r.violations || []).map(v => v.regulation_code);
  results.push({
    name: '2f-l лимит роли человека при упавшем verify()',
    ok: codes.length > 0, count: codes.length, codes,
    why: codes.length === 0 ? '300 000 при лимите 250 000 прошли молча' : '',
  });
}

/* 2f-i: обратная сторона на НАСТОЯЩЕМ offline_rules.js — фикс не должен
 * блокировать исправный документ. */
{
  const sb = sandbox();
  vm.runInContext(engineSrc, sb);
  vm.runInContext(bridgeSrc, sb);
  const B = sb.FrontierDocGraphBridge;
  const legal = Object.assign({}, modDoc, { amount_sesterces: 100000 });
  const legalRes = B.verifyDocument(legal, role, 'human', [], []);
  const legalMod = (legalRes.violations || []).map(v => v.regulation_code);
  const graphBlocked = legalMod.indexOf('MOREQ-DOC-GRAPH') !== -1;
  const noParent = Object.assign({}, modDoc, { parent_doc_id: null });
  const cleanRes = B.verifyDocument(noParent, role, 'human', [], []);
  const noise = { 'AI-ANTISLOP-SIGNAL': 1, 'OPENAPI-TYPESPEC-STRICT': 1 };
  const leftovers = (cleanRes.violations || []).filter(v => !noise[v.regulation_code]);
  const falslyBlocked = leftovers.some(v => /^ENGINE-/.test(v.regulation_code));
  results.push({
    name: '2f-i настоящий движок: модульное нарушение ловится, исправный документ проходит',
    ok: graphBlocked && !falslyBlocked,
    why: graphBlocked
      ? (falslyBlocked ? 'ложная блокировка исправного документа: ' + JSON.stringify(leftovers.map(v => v.regulation_code)) : '')
      : 'MOREQ-DOC-GRAPH не пойман на живом движке',
  });
}

/* 2f-g */
const signsOnEmpty = /if\s*\(\s*violations\.length\s*===\s*0\s*\)\s*\{[\s\S]{0,400}?status\s*=\s*["']broadcasted["']/.test(indexHtml);
const checksEngine = /engine\s*===\s*["']unavailable["']|modules_checked\s*(===|>|>=)\s*0|ENGINE-UNAVAILABLE|ENGINE-INCOMPLETE/.test(indexHtml);
results.push({
  name: '2f-g index.html проверяет факт выполнения проверки',
  ok: !signsOnEmpty || checksEngine,
  why: signsOnEmpty
    ? (checksEngine ? 'подпись по пустому списку есть, но engine проверяется'
        : 'подписывает по violations.length===0 и НЕ смотрит на engine/modules_checked')
    : 'подписи по пустому списку нет',
});

/* 2f-m: в ПУТИ ПОДПИСИ нет зашитого литерала про число фронтиров.
 * Баннер «Все 18 фронтиров пройдены» стоял прямо у подписи, хотя профиль
 * проверяет 13 модулей из 32 — три разных числа (18/27/13) в одном сценарии.
 * Проверяем только блок подписанного документа: демонстрационные бейджи
 * (например «СЕРВЕР :4000 — ВСЕ 22 ФРОНТИРА») описывают чужой контур и
 * к профилю подписи не относятся — это отдельная задача, не fail-closed. */
{
  const signStart = indexHtml.indexOf('verifyGleamFrontiers(roleObj, actorKind, candidate');
  const signRegion = signStart === -1 ? '' : indexHtml.slice(signStart, signStart + 6000);
  const literalBanners = signRegion.match(/Все\s+\d+\s+фронтир[а-я]*\s+Gleam\s+пройден/gi) || [];
  results.push({
    name: signStart === -1
      ? '2f-m в пути подписи нет литерала с числом фронтиров'
      : '2f-m в пути подписи нет литерала с числом фронтиров',
    ok: signStart !== -1 && literalBanners.length === 0,
    why: signStart === -1 ? 'не найден вызов подписи — сценарий вырожденный'
      : (literalBanners.length ? 'найдено: ' + JSON.stringify(literalBanners) : ''),
  });
}

/* 2f-n: контракт профиля подписи совпадает с фактическим списком модулей моста.
 * Контракт — источник чисел для баннера и CI; если он разошёлся с кодом,
 * счётчик снова начнёт врать. Проверяем оба числа и полный список. */
{
  const contractPath = path.join(root, 'contracts/ui_bridge_modules_v1.json');
  if (!fs.existsSync(contractPath)) {
    results.push({ name: '2f-n контракт профиля подписи', ok: false,
      why: 'нет contracts/ui_bridge_modules_v1.json' });
  } else {
    const sb = sandbox();
    vm.runInContext(bridgeSrc, sb);
    const profile = (sb.FrontierDocGraphBridge.modules || []).slice();
    let c = null;
    try { c = JSON.parse(fs.readFileSync(contractPath, 'utf8')); } catch (err) { c = null; }
    if (!c) {
      results.push({ name: '2f-n контракт профиля подписи', ok: false, why: 'контракт не парсится' });
    } else {
      const sameList = JSON.stringify(c.sign_profile_modules) === JSON.stringify(profile);
      const sameCount = Number(c.sign_profile_count) === profile.length;
      results.push({
        name: '2f-n контракт профиля подписи совпадает с мостом',
        ok: sameList && sameCount,
        why: sameList ? (sameCount ? '' : 'sign_profile_count=' + c.sign_profile_count + ', а в мосте ' + profile.length)
          : 'список модулей расходится с кодом',
      });
    }
  }
}

/* 2f-o: лимит роли человека РЕАЛЬНО применяется (вариант A, №512/№513).
 * Первая редакция этого сценария была вырожденной: роль бралась из карты
 * дефолтов движка (eo[gallia] = 250000), поэтому лимит подхватывался и без
 * правки. Дефект виден только на роли, которой в карте НЕТ — демо-роль
 * `leader` именно такая, поэтому раньше случайно работал дефолт 1 000 000.
 * Сумма 420 000 ниже 1 000 000: порог contract_slop_frontier не участвует,
 * значит блокировать может только лимит роли. */
{
  const sb = sandbox();
  vm.runInContext(engineSrc, sb);
  vm.runInContext(bridgeSrc, sb);
  const B = sb.FrontierDocGraphBridge;
  const branch = { role_id: 'branch_office', is_hq: false, limit_sesterces: 250000, clearance: 2, unit_code: 'PROV-GALLIA' };
  const hq = { role_id: 'hq_owner', is_hq: true, limit_sesterces: 999999999, clearance: 4, unit_code: 'ROME-HQ' };
  const doc = { doc_id: 'RL-1', title: 'Закупка услуг связи на 2026 год',
    body_text: 'Текст достаточной длины для прохождения базовых реквизитов СЭД документа.',
    amount_sesterces: 420000, classification: 'internal_use', parent_doc_id: null };
  const low = (B.verifyGleamFrontiers(branch, 'human', doc, [], []) || []).map(v => v.regulation_code);
  const high = (B.verifyGleamFrontiers(hq, 'human', doc, [], []) || []).map(v => v.regulation_code);
  const lowBlocked = low.indexOf('NIST-RBAC-LIMIT') !== -1;
  const highPasses = high.indexOf('NIST-RBAC-LIMIT') === -1;
  results.push({
    name: '2f-o лимит роли человека применяется (роль вне карты движка: 250k — блок, без лимита — пропуск)',
    ok: lowBlocked && highPasses,
    why: !lowBlocked ? 'лимит 250 000 проигнорирован, сработал дефолт 1 000 000'
      : (!highPasses ? 'ложная блокировка роли без лимита: ' + JSON.stringify(high) : ''),
    codes: lowBlocked && highPasses ? [] : low,
  });
}

/* 2f-p: декодер вердикта модуля (кейс «Пробника» №505).
 * Модуль, вернувший {allowed:true} без reason_codes или без настоящего
 * boolean, раньше проходил как «чисто»: normalize() превращал отсутствие
 * кодов в пустой массив, а !res.allowed не срабатывал. Это fail-open на
 * уровне декодера, а не движка — проверяем все четыре формы мусора. */
{
  const shapes = [
    ['{allowed:true} без reason_codes', { allowed: true }],
    ['нет поля allowed', { reason_codes: [] }],
    ['allowed строкой', { allowed: 'true', reason_codes: [] }],
    ['reason_codes не массив', { allowed: true, reason_codes: 'ok' }],
  ];
  const failedShapes = [];
  for (const [label, verdict] of shapes) {
    const sb = sandbox();
    sb.__frontierOfflineRules = {
      modules: ['doc_graph_frontier'],
      verify() { return { allowed: true, reason_codes: [] }; },
      verifyModule() { return verdict; },
    };
    vm.runInContext(bridgeSrc, sb);
    const r = sb.FrontierDocGraphBridge.verifyDocument(modDoc, role, 'human', [], modDocs);
    const codes = (r.violations || []).map(v => v.regulation_code);
    if (codes.length === 0) failedShapes.push(label);
  }
  results.push({
    name: '2f-p нетипизированный вердикт модуля не проходит (' + shapes.length + ' формы мусора)',
    ok: failedShapes.length === 0,
    why: failedShapes.length ? 'прошли молча: ' + failedShapes.join('; ') : '',
  });
}

/* 2f-q: неполное покрытие профиля подписи (P5e, Hermes №529).
 * Движок отдал 12 модулей из 13 профильных — раньше checked=12 проходило
 * как «чисто», потому что полнота считалась от e.modules, а не от профиля. */
{
  const sb = sandbox();
  vm.runInContext(bridgeSrc, sb);
  const all = (sb.FrontierDocGraphBridge.modules || []).slice();
  const shapes = [all.length - 1, Math.ceil(all.length / 2), 1].filter(n => n > 0 && n < all.length);
  const leaked = [];
  for (const n of shapes) {
    const s2 = sandbox();
    s2.__frontierOfflineRules = {
      modules: all.slice(0, n),
      verify() { return { allowed: true, reason_codes: [] }; },
      verifyModule() { return { allowed: true, reason_codes: [] }; },
    };
    vm.runInContext(bridgeSrc, s2);
    const r = s2.FrontierDocGraphBridge.verifyDocument(modDoc, role, 'human', [], modDocs);
    const codes = (r.violations || []).map(v => v.regulation_code);
    if (codes.indexOf('ENGINE-INCOMPLETE') === -1) leaked.push(n + '/' + all.length);
  }
  results.push({
    name: '2f-q неполный профиль подписи не считается «чисто» (' + shapes.length + ' урезания)',
    ok: shapes.length > 0 && leaked.length === 0,
    why: shapes.length === 0 ? 'в мосте меньше двух модулей — сценарий вырожденный'
      : (leaked.length ? 'прошли молча при покрытии: ' + leaked.join(', ') : ''),
  });
}

/* 2f-r: нечисловая сумма (P6a–c, Hermes №529). NaN не проходит ни одно
 * сравнение, поэтому все пороги молчат, а UIC-IRS-30301 из verify() мост
 * не переносит — документ подписывался. Проверяем и человеческую, и агентскую
 * подпись, и отравление соседнего документа NaN-ом. */
{
  const sb = sandbox();
  vm.runInContext(engineSrc, sb);
  vm.runInContext(bridgeSrc, sb);
  const B = sb.FrontierDocGraphBridge;
  const bigRole = { role_id: 'hq_owner', is_hq: true, limit_sesterces: 999999999, clearance: 4, unit_code: 'ROME-HQ' };
  const poison = Object.assign({}, modDoc, { doc_id: 'P6-NAN', parent_doc_id: null, amount_sesterces: NaN });
  const cases = [
    ['человек, NaN', poison, 'human'],
    ['агент, NaN', poison, 'ai_agent'],
    ['человек, строка "abc"', Object.assign({}, poison, { amount_sesterces: 'abc' }), 'human'],
  ];
  const leaked = [];
  for (const [label, doc, kind] of cases) {
    const r = B.verifyDocument(doc, bigRole, kind, [], []);
    if ((r.violations || []).length === 0) leaked.push(label);
  }
  /* Отравление соседа проверяем как ИНВАРИАНТНОСТЬ, а не как «есть нарушения»:
   * легальный документ обязан получить одинаковый вердикт с NaN-соседом и без
   * него. Первая редакция ждала непустой список и падала на исправном коде —
   * легальный документ и так проходит, ловить там нечего. */
  const legal = Object.assign({}, modDoc, { doc_id: 'P6-OK', parent_doc_id: null, amount_sesterces: 100000 });
  const codesOf = r => (r.violations || []).map(v => v.regulation_code).sort().join(',');
  const withPoison = codesOf(B.verifyDocument(legal, bigRole, 'human', [], [poison, legal]));
  const without = codesOf(B.verifyDocument(legal, bigRole, 'human', [], [legal]));
  if (withPoison !== without) leaked.push('вердикт соседа изменился: ' + without + ' -> ' + withPoison);
  results.push({
    name: '2f-r нечисловая сумма не подписывается (' + (cases.length + 1) + ' случая)',
    ok: leaked.length === 0,
    why: leaked.length ? 'подписались: ' + leaked.join('; ') : '',
  });
}

/* 2f-s: у каждого рантайм-кода моста есть русская подпись в UI.
 * Мост публикует runtimeCodes/runtimeMessages; index.html подмешивает их в
 * RULE_MESSAGE_RU. Без этого пользователь видит сырой ENGINE-INCOMPLETE
 * без пояснения (отказ срабатывает — это дефект отображения, не fail-open).
 * Мотивация: Hermes №529 — коды моста отсутствуют в FD_CODES/parity_corpus. */
{
  const sb = sandbox();
  vm.runInContext(bridgeSrc, sb);
  const B = sb.FrontierDocGraphBridge;
  const ix = indexHtml;
  const missing = [];
  const required = ['ENGINE-UNAVAILABLE', 'ENGINE-INCOMPLETE', 'FRONTIER-UNDECIDED'];
  if (!B || !Array.isArray(B.runtimeCodes) || !B.runtimeCodes.length) {
    missing.push('мост не публикует runtimeCodes');
  }
  if (!B || typeof B.runtimeMessages !== 'function') {
    missing.push('мост не публикует runtimeMessages');
  }
  const msgs = (B && typeof B.runtimeMessages === 'function') ? B.runtimeMessages() : {};
  for (const c of required) {
    if (!(B && Array.isArray(B.runtimeCodes) && B.runtimeCodes.indexOf(c) !== -1)) {
      missing.push('нет кода ' + c);
    }
    const m = msgs[c] || '';
    if (m.length < 10) missing.push('нет подписи для ' + c);
    else if (m.trim() === c) missing.push('подпись для ' + c + ' равна самому коду');
  }
  if (!/RULE_MESSAGE_RU\s*=\s*Object\.assign/.test(ix)) {
    missing.push('index.html не объединяет подписи моста');
  }
  if (!/runtimeMessages\s*\(\)/.test(ix)) {
    missing.push('index.html не вызывает runtimeMessages()');
  }
  results.push({
    name: '2f-s рантайм-коды моста имеют русские подписи (' + required.length + ')',
    ok: missing.length === 0,
    why: missing.length ? missing.join('; ') : '',
  });
}

let failed = 0;
console.log('Блок 2f. Fail-closed предусловия подписи (Oma №500/№502, v2 по №507):');
for (const r of results) {
  if (!r.ok) failed++;
  const detail = r.count !== undefined
    ? ` нарушений=${r.count}${r.codes && r.codes.length ? ' ' + JSON.stringify(r.codes) : ''}` : '';
  console.log(`  ${r.ok ? 'OK  ' : 'FAIL'} ${r.name}: ${r.why || ''}${detail}`);
}
console.log(`\nИТОГ 2f: ${failed === 0 ? 'FAIL_CLOSED_OK' : 'FAIL_OPEN (' + failed + '/' + results.length + ' сценариев)'}`);
process.exit(failed === 0 ? 0 : 1);
