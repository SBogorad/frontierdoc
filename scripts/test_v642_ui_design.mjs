// FrontierDoc v64.2.0 — гейт визуального контракта DESIGN.md + эталона
// UI_Skills_and_Design_Contract/frontierdoc_minimalist_nav_v64_2.html.
// Проверяет: 4 ветки и точный состав пунктов эталона, линию 1px, активный пункт
// без рамки/заливки и одним акцентом #3B5BDB, SVG-шеврон, поиск, aria-expanded,
// отсутствие эмодзи/анимаций/теней/FAB, обработку всех действий дерева.
// Запуск: node scripts/test_v642_ui_design.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import { adr011Retired } from "./adr011_retired.mjs";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
if (true) process.exit(adr011Retired({
  script: "test_v642_ui_design.mjs",
  legacySources: ["ui/src/frontier_ui.gleam"],
  canonicalCoverage: "DESIGN.md + packages/ui_lustre/src/frontierdoc_ui.gleam + scripts/build_lustre_ui.sh (--warnings-as-errors)"
}));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

const fui = fs.readFileSync(path.join(rootDir, "ui/src/frontier_ui.gleam"), "utf8");
const css = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/app.css"), "utf8");
const nav = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/workspace_ia_nav.js"), "utf8");
const merkle = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/merkle_journal_panel.js"), "utf8");
const design = fs.readFileSync(path.join(rootDir, "DESIGN.md"), "utf8");

// Блок дерева навигации: от rail() до первого хелпера пункта.
const railStart = fui.indexOf("fn rail(model: Model)");
const railEnd = fui.indexOf("fn tree_action_item(");
assert.ok(railStart > 0 && railEnd > railStart, "rail() block not found in frontier_ui.gleam");
const railBlock = fui.slice(railStart, railEnd);

// Секция стилей дерева (v64.2.0) в app.css: от маркера до следующего блока.
// Границу обязательно ограничивать следующей секцией: всё, что дописано ниже
// (журнал Меркла, KYA и т.д.), не относится к дереву и не должно попадать
// под запреты теней/анимаций.
const cssStart = css.indexOf("левое дерево навигации: DESIGN.md");
assert.ok(cssStart > 0, "v64.2.0 tree CSS section not found in app.css");
const nextSection = css.indexOf("/*", cssStart + 1);
const railCss = nextSection > cssStart ? css.slice(cssStart, nextSection) : css.slice(cssStart);
assert.ok(railCss.includes("--rail-line:#EAEAEA"), "секция дерева обрезана до первого же комментария");

test("1. DESIGN.md на месте и фиксирует 4 корневые ветки", () => {
  for (const branch of ["Документы", "Процессы и прогнозы", "Цифровые помощники", "Контроль и аудит"]) {
    assert.ok(design.includes(branch), `DESIGN.md не содержит ветку "${branch}"`);
  }
});

test("2. В gleam ровно 4 ветки в порядке DESIGN.md", () => {
  const titles = [...railBlock.matchAll(/#\("(docs|processes|assistants|control)", "([^"]+)"/g)].map((m) => m[2]);
  assert.deepEqual(titles, ["Документы", "Процессы и прогнозы", "Цифровые помощники", "Контроль и аудит"]);
});

test("2b. Состав пунктов совпадает с эталоном (frontierdoc_minimalist_nav_v64_2.html)", () => {
  const labels = [
    "Входящие", "Согласование", "Реестр документов", "Читалка указов МПС",
    "Карта процессов", "Граф ссылок", "Монте-Карло", "Нагрузка",
    "Журнал агентов", "Инициативы", "Подготовка к совещанию",
    "Журнал Меркла", "Полномочия (МЧД-003)", "Проверка целостности",
  ];
  for (const label of labels) {
    assert.ok(railBlock.includes(`"${label}"`), `Нет пункта эталона «${label}» в дереве`);
  }
});

test("3. Вложенные пункты за вертикальной линией 1px (обёртка .ia-children)", () => {
  assert.ok(railBlock.includes('attribute.class("ia-children")'), "Нет обёртки .ia-children в gleam");
  assert.ok(/\.ia-children\{[^}]*border-left:1px solid var\(--rail-line\)/.test(railCss), "Нет border-left 1px у .ia-children");
  assert.ok(railCss.includes("--rail-line:#EAEAEA"), "Линия не #EAEAEA");
  assert.ok(/\.ia-children\{[^}]*padding-left:1[2-6]px/.test(railCss), "Отступ вложенных не 12–16px");
});

test("4. Активный пункт: только цвет и полужирный, без рамки и заливки", () => {
  const m = railCss.match(/\.ia-children \.rail-item\.active\{[^}]*\}/);
  assert.ok(m, "Нет правила активного пункта");
  const rule = m[0];
  assert.ok(rule.includes("background:transparent"), "У активного пункта осталась заливка");
  assert.ok(rule.includes("border:0"), "У активного пункта осталась рамка");
  assert.ok(rule.includes("font-weight:600"), "Активный пункт не полужирный");
  assert.ok(rule.includes("var(--rail-accent)"), "Активный пункт не использует акцентный цвет");
});

test("5. Один акцент эталона (#3B5BDB) и он же общий", () => {
  assert.ok(railCss.includes("--rail-accent:#3B5BDB"), "Акцент дерева не #3B5BDB");
  assert.ok(css.includes("--accent:#3B5BDB"), "Общий акцент не совпадает с эталоном");
});

test("6a. Запреты minimalist-ui-SKILL.md: без #000, CDN-шрифтов и Inter/Roboto/Open Sans", () => {
  assert.ok(!/#000000|#000(?![0-9a-fA-F])/i.test(railCss), "Запрещён чистый чёрный #000/#000000");
  assert.ok(!/https?:\/\/|@import\s+url/i.test(railCss), "Запрещены внешние CDN-шрифты и сетевые импорты");
  assert.ok(!/\b(Inter|Roboto|Open Sans)\b/i.test(railCss), "Запрещены шрифты Inter/Roboto/Open Sans");
  assert.ok(!/linear-gradient|radial-gradient|conic-gradient/i.test(railCss), "Градиенты запрещены");
  assert.ok(railCss.includes("body.theme-dark-corp"), "Не сохранена поддержка тёмной темы");
});

test("6. Спокойная палитра DESIGN.md в app.css", () => {
  for (const token of ["--ink:#2F3437", "--muted:#787774", "--border:#EAEAEA", "--surface:#FBFBFA", "--accent:#3B5BDB"]) {
    assert.ok(css.includes(token), `Нет палитры ${token}`);
  }
  assert.ok(railCss.includes("background:#FFFFFF"), "Левая панель не на белом фоне");
});

test("7. Шеврон-стрелка эталона: SVG + поворот по aria-expanded", () => {
  assert.ok(railBlock.includes("svg.path("), "Нет SVG-шеврона в дереве");
  assert.ok(railBlock.includes("M6 3.5L10.5 8L6 12.5"), "Путь шеврона не совпадает с эталоном");
  assert.ok(railCss.includes('[aria-expanded="true"] .chevron'), "Нет поворота шеврона по aria-expanded");
  assert.ok(railCss.includes("transform:rotate(90deg)"), "Нет rotate(90deg) у раскрытой ветки");
  assert.ok(!railCss.includes("▸") && !railCss.includes("▾"), "Остались текстовые шевроны ▸/▾");
});

test("8. Ноль эмодзи в подписях дерева", () => {
  const emoji = /[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}]/u;
  assert.ok(!emoji.test(railBlock), "В дереве найден эмодзи");
});

test("9. STATIC_ONLY: без анимаций, теней, плавающих слоёв и hover-заливки", () => {
  assert.ok(!/@keyframes|animation:|transition:/.test(railCss), "Анимация в дереве запрещена");
  assert.ok(!/box-shadow/.test(railCss), "Тень в дереве запрещена");
  assert.ok(!/position:fixed/.test(railCss), "Плавающий слой в дереве запрещён");
  assert.ok(!/\.ia-children \.rail-item:hover\{[^}]*background:(?!transparent)/.test(railCss), "Hover-заливка у пункта (эталон — только цвет текста)");
});

test("10. Каждое действие дерева обработано диспетчером (0 мёртвых кнопок)", () => {
  const actions = [...new Set([...railBlock.matchAll(/RailAction\("([a-z_]+)"/g)].map((m) => m[1]))];
  assert.ok(actions.length >= 9, `Мало действий в дереве: ${actions}`);
  for (const action of actions) {
    assert.ok(nav.includes(`action === "${action}"`), `Мёртвая кнопка: "${action}" не обработана в workspace_ia_nav.js`);
  }
});

test("11. Пункты экранов используются по одному разу (нет двойной подсветки)", () => {
  for (const item of ["RailDocuments", "RailPending", "RailRegistry", "RailQuarantine", "RailVacations", "RailRoutes", "RailMeetings", "RailSyncToken", "RailCapsules"]) {
    const inLabels = (railBlock.match(new RegExp(`RailLeaf\\(\\s*${item}\\s*,`, "g")) || []).length;
    assert.equal(inLabels, 1, `Пункт ${item} встречается в дереве ${inLabels} раз`);
  }
});

test("12. Поиск по разделам, aria-expanded и идемпотентное переключение ветки", () => {
  assert.ok(railBlock.includes('attribute.class("ia-search")'), "Нет поля поиска .ia-search");
  assert.ok(railBlock.includes("event.on_input(SetRailFilter)"), "Поиск не связан с моделью");
  assert.ok(railBlock.includes('"Разделы не найдены"'), "Нет состояния «Разделы не найдены»");
  assert.ok(railBlock.includes('attribute.attribute("aria-expanded"'), "Нет aria-expanded у ветки");
  assert.ok(fui.includes("ToggleRailGroup(key) ->"), "Нет идемпотентного обработчика ветки");
  assert.ok(fui.includes("fn toggle_group("), "Нет переключателя групп");
});

test("13. Мобильная кнопка «☰ Разделы» и drawer сохранены", () => {
  assert.ok(fui.includes('attribute.id("fd-rail-toggle")'), "Нет кнопки мобильного дерева");
  assert.ok(fui.includes('"rail drawer-open"'), "Нет класса drawer-open");
  assert.ok(css.includes(".rail.drawer-open{display:flex}"), "Нет правила раскрытия панели");
});

test("14. Журнал Меркла: read-only, без ПДн, честный офлайн-режим", () => {
  assert.ok(merkle.includes("/api/audit/export"), "Панель не использует существующую ручку /api/audit/export");
  assert.ok(merkle.includes("renderOffline"), "Нет честного офлайн-сообщения");
  assert.ok(!/\.signer|full_name|passport|snils|inn\b/.test(merkle), "В панели есть поля ПДн");
  assert.ok(merkle.includes("data-mj-close"), "Нет отдельной кнопки сворачивания (Д1)");
});

const releaseVersion = fs.readFileSync(path.join(rootDir, "VERSION"), "utf8").trim();
console.log(`V64_2_DESIGN_GATE_OK ${passed}/${passed} version=${releaseVersion}`);
