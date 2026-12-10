#!/usr/bin/env node
/*
 * test_v66_1_ui_sections.mjs — контракт целевого UI v66.1.0 (канон №489,
 * модель packages/v66_human_gate_lustre/scenario_player_fsm.gleam).
 *
 * Проверяет то, что пользователь видит на первом экране, а не только исходники:
 *   1. Ровно 4 целевых раздела с каноническими названиями + «Сервис».
 *   2. На первом экране ≤ 5 первичных действий (кнопки .section-btn).
 *   3. Каждая рабочая вкладка отнесена к разделу (нет «сирот»).
 *   4. #fd-v66-gate существует ровно в одном экземпляре и несёт 4 semantic-атрибута.
 *   5. Маркер живого источника вердикта присутствует (data-verdict-source).
 *
 * Запуск: node scripts/test_v66_1_ui_sections.mjs [КОРЕНЬ]
 * Выход: 0 — контракт соблюдён; 1 — нарушение; 2 — нет файлов.
 */
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(process.argv[2] || ".");
const need = (p) => {
  const f = path.join(root, p);
  if (!fs.existsSync(f)) { console.error("UI_SECTIONS_FAIL: нет " + p); process.exit(2); }
  return fs.readFileSync(f, "utf8");
};

const index = need("priv/ui/index.html");
const app = need("priv/ui/app.html");

const failures = [];
const ok = (m) => console.log("  OK   " + m);
const bad = (m) => { failures.push(m); console.log("  FAIL " + m); };

/* 1. Четыре раздела + «Сервис». */
const SECTIONS = [
  "Документы и подпись",
  "Поручения и бюджет",
  "ИИ-помощник и контроль",
  "Аудит, карта и сценарии",
  "Сервис",
];
const sectionBtns = [...index.matchAll(/class="section-btn[^"]*"[^>]*data-section="([a-z]+)"[^>]*>([^<]*)</g)]
  .map((m) => ({ id: m[1], title: m[2].trim() }));
if (sectionBtns.length !== 5) {
  bad(`кнопок разделов ${sectionBtns.length}, ожидается 5`);
} else {
  ok("разделов на первом экране: 5 (4 целевых + «Сервис»)");
}
for (const want of SECTIONS) {
  const hit = sectionBtns.some((b) => b.title.includes(want));
  hit ? ok(`раздел «${want}»`) : bad(`нет раздела «${want}»`);
}

/* 2. Бюджет первичных действий: ≤ 5 (max_primary_actions_above_fold). */
const MAX_ACTIONS = 5;
const primaryActions = (index.match(/class="section-btn/g) || []).length;
if (primaryActions > MAX_ACTIONS) {
  bad(`первичных действий ${primaryActions} > ${MAX_ACTIONS} (ActionBudgetExceeded)`);
} else {
  ok(`первичных действий на первом экране: ${primaryActions} ≤ ${MAX_ACTIONS}`);
}

/* 3. Ни одной «сиротской» рабочей вкладки. */
const wsTabs = [...index.matchAll(/class="ws-tab-btn[^"]*"\s+id="ws-btn-([a-z]+)"([^>]*)>/g)];
const orphans = wsTabs.filter((m) => !/data-section="(documents|orders|ai|audit|service)"/.test(m[2]));
if (wsTabs.length === 0) {
  bad("не найдено ни одной рабочей вкладки (ws-tab-btn)");
} else if (orphans.length) {
  bad(`вкладки без раздела: ${orphans.map((m) => m[1]).join(", ")}`);
} else {
  ok(`все ${wsTabs.length} рабочих вкладок отнесены к разделам`);
}

/* 4. ADR-010/r2.1: legacy #fd-v66-gate отсутствует, core Human Gate — ровно один. */
const legacyGateHits = (index.match(/id="fd-v66-gate"/g) || []).length + (app.match(/id="fd-v66-gate"/g) || []).length;
if (legacyGateHits !== 0) {
  bad(`legacy #fd-v66-gate встречается ${legacyGateHits} раз(а), ожидается 0 (ADR-010)`);
} else {
  ok(`legacy #fd-v66-gate отсутствует (ADR-010)`);
}
const humanGateHits = (index.match(/id="fd-human-gate"/g) || []).length + (app.match(/id="fd-human-gate"/g) || []).length;
if (humanGateHits !== 1) {
  bad(`core #fd-human-gate встречается ${humanGateHits} раз(а), ожидается 1 (GateNotSingleInstance)`);
} else {
  ok(`core #fd-human-gate ровно в одном экземпляре`);
}
for (const attr of [`data-level`, `data-gate-fragment`, `data-override-rate`, `data-unstructured`]) {
  (index.includes(attr) || app.includes(attr)) ? bad(`legacy semantic-атрибут ${attr} ещё присутствует`) : ok(`legacy semantic-атрибут ${attr} удалён`);
}
for (const attr of [`data-human-gate="1"`, `data-hg-field="signed_by_human_mchd_003"`, `data-hg-field="agent_processing_allowed"`]) {
  app.includes(attr) ? ok(`core атрибут Human Gate ${attr}`) : bad(`нет core атрибута Human Gate ${attr}`);
}

/* 5. Живой источник вердикта: статический снимок как источник запрещён. */
if (/data-verdict-source="(gleam-runtime|beam-api|beam-runtime)"/.test(index + app)) {
  ok("маркер живого источника вердикта на месте");
} else {
  bad('нет data-verdict-source="gleam-runtime|beam-api"');
}

if (failures.length) {
  console.log(`\nИТОГ UI v66.1.0: FAIL (${failures.length})`);
  process.exit(1);
}
console.log("\nИТОГ UI v66.1.0: PASS");