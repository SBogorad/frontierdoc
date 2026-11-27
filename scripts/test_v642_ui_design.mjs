// FrontierDoc v64.2.0 — гейт визуального контракта DESIGN.md (скилл minimalist-ui).
// Проверяет переработанное левое дерево: 4 корневые ветки, вложенные пункты за
// линией 1px, активный пункт без заливки, отсутствие эмодзи и мёртвых кнопок,
// спокойную палитру и STATIC_ONLY.
// Запуск: node scripts/test_v642_ui_design.mjs

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

const fui = fs.readFileSync(path.join(rootDir, "ui/src/frontier_ui.gleam"), "utf8");
const css = fs.readFileSync(path.join(rootDir, "priv/ui/app.css"), "utf8");
const nav = fs.readFileSync(path.join(rootDir, "priv/ui/workspace_ia_nav.js"), "utf8");
const design = fs.readFileSync(path.join(rootDir, "DESIGN.md"), "utf8");

// Блок дерева навигации: от rail() до первого хелпера пункта.
const railStart = fui.indexOf("fn rail(model: Model)");
const railEnd = fui.indexOf("fn tree_action_item(");
assert.ok(railStart > 0 && railEnd > railStart, "rail() block not found in frontier_ui.gleam");
const railBlock = fui.slice(railStart, railEnd);

// Секция стилей дерева (v64.2.0) в app.css.
const cssStart = css.indexOf("v64.2.0 (DESIGN.md §2, скилл minimalist-ui)");
const cssEnd = css.indexOf(".ia-children .rail-item .badge");
assert.ok(cssStart > 0 && cssEnd > cssStart, "v64.2.0 tree CSS section not found in app.css");
const railCss = css.slice(cssStart, cssEnd + 120);

test("1. DESIGN.md на месте и фиксирует 4 корневые ветки", () => {
  for (const branch of ["Документы", "Процессы и прогнозы", "Цифровые помощники", "Контроль и аудит"]) {
    assert.ok(design.includes(branch), `DESIGN.md не содержит ветку "${branch}"`);
  }
});

test("2. В gleam ровно 4 ветки ia_branch в порядке DESIGN.md", () => {
  const titles = [...railBlock.matchAll(/ia_branch\("([^"]+)"/g)].map((m) => m[1]);
  assert.deepEqual(titles, ["Документы", "Процессы и прогнозы", "Цифровые помощники", "Контроль и аудит"]);
});

test("3. Вложенные пункты за вертикальной линией 1px (во��пер .ia-children)", () => {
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

test("5. Ровно один акцентный цвет для активного состояния (#1F6C9F)", () => {
  assert.ok(railCss.includes("--rail-accent:#1F6C9F"), "Акцент дерева не #1F6C9F");
});

test("6. Спокойная палитра DESIGN.md в app.css", () => {
  for (const token of ["--ink:#2F3437", "--muted:#787774", "--border:#EAEAEA", "--surface:#FBFBFA", "--accent:#1F6C9F"]) {
    assert.ok(css.includes(token), `Нет палитры ${token}`);
  }
  assert.ok(railCss.includes("background:#FFFFFF"), "Левая панель не на белом фоне");
});

test("7. Строгий шеврон > / ⌄ вместо прежних глифов", () => {
  assert.ok(railCss.includes('content:">"'), "Нет шеврона '>'");
  assert.ok(railCss.includes('content:"\\2304"'), "Нет шеврона '⌄' (U+2304)");
  assert.ok(!railCss.includes("▸") && !railCss.includes("▾"), "Остались старые шевроны ▸/▾");
});

test("8. Ноль эмодзи в подписях дерева", () => {
  const emoji = /[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}]/u;
  assert.ok(!emoji.test(railBlock), "В дереве найден эмодзи");
});

test("9. STATIC_ONLY: без анимаций и теней в дереве", () => {
  assert.ok(!/@keyframes|animation:|transition:/.test(railCss), "Анимация в дереве запрещена");
  assert.ok(!/box-shadow/.test(railCss), "Тень в дереве запрещена");
  assert.ok(!/position:fixed/.test(railCss), "Плавающий слой в дереве запрещён");
});

test("10. Каждое действие data-ia-action в дереве обработано диспетчером", () => {
  const actions = [...new Set([...railBlock.matchAll(/tree_action_item\("[^"]+",\s*"([a-z_]+)"/g)].map((m) => m[1]))];
  assert.ok(actions.length >= 8, `Мало действий в дереве: ${actions}`);
  for (const action of actions) {
    assert.ok(nav.includes(`action === "${action}"`), `Мёртвая кнопка: "${action}" не обработана в workspace_ia_nav.js`);
  }
});

test("11. Все 8 пунктов экранов (RailItem) используются, нет мёртвых конструкторов", () => {
  for (const item of ["RailDocuments", "RailRoutes", "RailMeetings", "RailVacations", "RailPending", "RailQuarantine", "RailSyncToken", "RailCapsules"]) {
    assert.ok(railBlock.includes(item), `Пункт ${item} не выведен в дереве`);
    const uses = (railBlock.match(new RegExp(`\\b${item}\\b`, "g")) || []).length;
    assert.ok(uses < 3, `Пункт ${item} дублируется (${uses} раза) — активная подсветка задвоится`);
  }
});

test("12. Мобильная кнопка «☰ Разделы» и drawer сохранены", () => {
  assert.ok(fui.includes('attribute.id("fd-rail-toggle")'), "Нет кнопки мобильного дерева");
  assert.ok(fui.includes('"rail drawer-open"'), "Нет класса drawer-open");
  assert.ok(css.includes(".rail.drawer-open{display:flex}"), "Нет правила раскрытия панели");
});

const releaseVersion = fs.readFileSync(path.join(rootDir, "VERSION"), "utf8").trim();
console.log(`V64_2_DESIGN_GATE_OK ${passed}/${passed} version=${releaseVersion}`);
