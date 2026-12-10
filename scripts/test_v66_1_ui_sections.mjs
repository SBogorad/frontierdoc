#!/usr/bin/env node
/*
 * test_v66_1_ui_sections.mjs — контракт целевого UI v66.1.0 (канон №489,
 * модель packages/v66_human_gate_lustre/scenario_player_fsm.gleam).
 *
 * Проверяет то, что пользователь видит на первом экране, а не только исходники:
 *   1. Ровно 4 целевых раздела + «Сервис» → в АДР-010 Calm UI: 3活ные вкладки
 *      (входящие, карточка S-01, граф S-16) + Human Gate как отдельная секция.
 *   2. На первом экране ≤ 5 первичных действий (кнопки data-primary-action="1").
 *   3. Каждая рабочая вкладка отнесена к разделу (нет «сирот»).
 *   4. #fd-v66-gate отсутствует, core Human Gate — ровно один.
 *   5. Маркер живого источника вердикта: вызовы /api/… вместо статического снимка.
 *
 * Запуск: node scripts/test_v66_1_ui_sections.mjs [КОРЕНЬ]
 * Выход: 0 — контракт соблюдён; 1 — нарушение; 2 — нет файлов.
 */
import fs from "node:fs";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import path from "node:path";

const root = path.resolve(process.argv[2] || ".");
const need = (p) => {
  const f = uiAssetPath(root, p);
  if (!fs.existsSync(f)) { console.error("UI_SECTIONS_FAIL: нет " + p); process.exit(2); }
  return fs.readFileSync(f, "utf8");
};

const app = need("priv/ui/app.html");
const appCore = need("priv/ui/app_core.js");

const failures = [];
const ok = (m) => console.log("  OK   " + m);
const bad = (m) => { failures.push(m); console.log("  FAIL " + m); };

/* 1. ADR-010/ADR-012 Calm UI: ровно пять канонических вкладок + Human Gate. */
const SECTIONS = [
  "Входящие и отправка",
  "Документы S-01",
  "Группы и ИИ-админ",
  "Граф процессов S-16",
  "Вход и доступ",
];
const sectionBtns = [...app.matchAll(/id="fd-tab-([a-z0-9]+)"[^>]*class="fd-tab"[^>]*>([^<]*)</g)]
  .map((m) => ({ id: m[1], title: m[2].trim() }));
const sectionTitles = sectionBtns.map((b) => b.title);
if (sectionTitles.length !== SECTIONS.length || JSON.stringify(sectionTitles) !== JSON.stringify(SECTIONS)) {
  bad(`вкладки разделов: ${JSON.stringify(sectionTitles)}, ожидается ${JSON.stringify(SECTIONS)} (ADR-010/012 Calm UI)`);
} else {
  ok(`разделов на первом экране: ${SECTIONS.length} (ADR-010/012 Calm UI)`);
}
if (/id="fd-human-gate"/.test(app)) ok("Human Gate как отдельная секция присутствует");
else bad("нет секции Human Gate");

/* 2. Бюджет первичных действий: ≤ 5. */
const MAX_ACTIONS = 5;
const primaryActions = (app.match(/data-primary-action="1"/g) || []).length;
if (primaryActions > MAX_ACTIONS) {
  bad(`первичных действий ${primaryActions} > ${MAX_ACTIONS} (ActionBudgetExceeded)`);
} else {
  ok(`первичных действий на первом экране: ${primaryActions} ≤ ${MAX_ACTIONS}`);
}

/* 3. Ни одной «сиротской» рабочей вкладки. */
const wsTabs = [...app.matchAll(/id="fd-tab-([a-z0-9]+)"[^>]*data-tab="([a-z0-9]+)"/g)];
const orphans = wsTabs.filter((m) => m[1] !== m[2]);
if (wsTabs.length === 0) {
  bad("не найдено ни одной рабочей вкладки (fd-tab)");
} else if (orphans.length) {
  bad(`вкладки без раздела: ${orphans.map((m) => m[1]).join(", ")}`);
} else {
  ok(`все ${wsTabs.length} рабочих вкладок отнесены к разделам`);
}

/* 4. ADR-010/r2.1: legacy #fd-v66-gate отсутствует, core Human Gate — ровно один. */
const legacyGateHits = (app.match(/id="fd-v66-gate"/g) || []).length;
if (legacyGateHits !== 0) {
  bad(`legacy #fd-v66-gate встречается ${legacyGateHits} раз(а), ожидается 0 (ADR-010)`);
} else {
  ok(`legacy #fd-v66-gate отсутствует (ADR-010)`);
}
const humanGateHits = (app.match(/id="fd-human-gate"/g) || []).length;
if (humanGateHits !== 1) {
  bad(`core #fd-human-gate встречается ${humanGateHits} раз(а), ожидается 1 (GateNotSingleInstance)`);
} else {
  ok(`core #fd-human-gate ровно в одном экземпляре`);
}
for (const attr of [`data-level`, `data-gate-fragment`, `data-override-rate`, `data-unstructured`]) {
  app.includes(attr) ? bad(`legacy semantic-атрибут ${attr} ещё присутствует`) : ok(`legacy semantic-атрибут ${attr} удалён`);
}
for (const attr of [`data-human-gate="1"`, `data-hg-field="signed_by_human_mchd_003"`, `data-hg-field="agent_processing_allowed"`]) {
  app.includes(attr) ? ok(`core атрибут Human Gate ${attr}`) : bad(`нет core атрибута Human Gate ${attr}`);
}

/* 5. Живой источник вердикта: вызовы /api/… вместо статического снимка. */
if (/\/api\/s01\/documents|\/api\/messages\/inbox|\/api\/state/.test(appCore)) {
  ok("маркер живого источника вердикта на месте (вызовы /api/…)");
} else {
  bad('нет live API-источника вердикта (/api/s01/documents, /api/messages/inbox, /api/state)');
}

if (failures.length) {
  console.log(`\nИТОГ UI v66.1.0: FAIL (${failures.length})`);
  process.exit(1);
}
console.log("\nИТОГ UI v66.1.0: PASS");
