// Автономные тесты пакета «Архимеда» v61.0.0 (Редизайн UI по ТЗ №221):
// проверка единого раскрывающегося дерева в frontier_ui.gleam, удаления 4 FAB-кнопок,
// разгрузки правой колонки в <details>, спокойного автономного режима с демо-документами,
// и полного отсутствия жаргона (caesar, v57, v58, Dogfooding, Storage: ETS, PENDING_AUTHORIZATION).
// Запуск: node scripts/test_v61_ui_redesign.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import { adr011Retired } from "./adr011_retired.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
if (true) process.exit(adr011Retired({
  script: "test_v61_ui_redesign.mjs",
  legacySources: ["ui/src/frontier_ui.gleam", "priv/ui/workspace_ia_nav.js"],
  canonicalCoverage: "packages/ui_lustre/src/frontierdoc_ui.gleam + packages/ui_lustre/test/frontierdoc_ui_test.gleam + scripts/build_lustre_ui.sh (--warnings-as-errors)"
}));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

const fui = fs.readFileSync(path.join(rootDir, "ui/src/frontier_ui.gleam"), "utf8");
const css = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/app.css"), "utf8");
const nav = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/workspace_ia_nav.js"), "utf8");
const dwr = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/day_without_routine_panel.js"), "utf8");
const mc = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/meeting_cycle_panel.js"), "utf8");
const v57 = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/v57_dogfooding_webrtc_panel.js"), "utf8");
const ri = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/rule_inspector_panel.js"), "utf8");
const syncPanel = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/sync_settings_panel.js"), "utf8");
const selftest = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/selftest.js"), "utf8");

test("1. All modified JS UI files pass vm.Script syntax check", () => {
  for (const [name, code] of [
    ["workspace_ia_nav.js", nav],
    ["day_without_routine_panel.js", dwr],
    ["meeting_cycle_panel.js", mc],
    ["v57_dogfooding_webrtc_panel.js", v57],
    ["rule_inspector_panel.js", ri],
    ["sync_settings_panel.js", syncPanel],
    ["selftest.js", selftest]
  ]) {
    new vm.Script(code, { filename: name });
  }
});

test("2. Unified collapsible 4-branch navigation tree in frontier_ui.gleam (no dual sidebar)", () => {
  // v64.2.0 (DESIGN.md §2): ветки переименованы по визуальному контракту.
  for (const branch of ["Документы", "Процессы и прогнозы", "Цифровые помощники", "Контроль и аудит"]) {
    assert.ok(fui.includes(branch), `Missing tree branch "${branch}" in frontier_ui.gleam`);
  }
  assert.ok(fui.includes('attribute.class("ia-branch")'), "Missing collapsible <details class='ia-branch'>");
  assert.ok(fui.includes('attribute.id("fd-ia-nav")'), "Missing unified #fd-ia-nav host in rail()");
  assert.ok(!fui.includes('html.text("Очереди")'), "Old second sidebar block 'Очереди' must be removed");
});

test("3. workspace_ia_nav.js no longer injects a fixed z-index 9995 overlay sidebar", () => {
  assert.ok(!nav.includes("body.fd-ia-has-sidebar{padding-left:272px"), "Fixed 272px overlay push must be removed");
  assert.ok(!nav.includes("#fd-ia-nav{position:fixed"), "Fixed overlay #fd-ia-nav must be removed");
  assert.ok(nav.includes("data-ia-action"), "workspace_ia_nav.js must bind tree actions via data-ia-action");
});

test("4. All 4 floating corner FAB buttons are completely removed (zero floating overlays)", () => {
  assert.ok(!dwr.includes('fab.id = "fd-dwr-fab"'), "FAB #fd-dwr-fab still created");
  assert.ok(!mc.includes('fab.id = "fd-mc-fab"'), "FAB #fd-mc-fab still created");
  assert.ok(!v57.includes('fab.id = "fd-v57-fab"'), "FAB #fd-v57-fab still created");
  assert.ok(!ri.includes('fab.id = "fd-ri-fab"'), "FAB #fd-ri-fab still created");
});

test("5. Right aside column is decluttered: technical blocks collapsed into <details id='fd-aside-tech'>", () => {
  assert.ok(fui.includes('attribute.id("fd-aside-tech")'), "Missing collapsed #fd-aside-tech in frontier_ui.gleam");
  assert.ok(syncPanel.includes("#fd-aside-tech"), "sync_settings_panel.js must mount into #fd-aside-tech");
  assert.ok(selftest.includes("#fd-aside-tech"), "selftest.js must mount into #fd-aside-tech");
});

test("6. Autonomous/offline mode loads calm demo documents instead of showing red NetworkError banner", () => {
  assert.ok(fui.includes("offline_demo_documents()"), "Missing offline_demo_documents() fallback in frontier_ui.gleam");
  assert.ok(fui.includes("Автономный режим: показан демонстрационный набор документов"), "Missing calm offline note");
});

test("7. Zero visible jargon: no Storage: ETS, raw caesar display, v57/v58/Dogfooding labels, or PENDING_AUTHORIZATION", () => {
  assert.ok(!fui.includes('"Storage: " <> model.storage_adapter'), "Storage: ETS badge still in header");
  assert.ok(!fui.includes('html.dd([], [html.text(model.role_id)])'), "Raw role_id (caesar) still displayed in aside");
  assert.ok(fui.includes("role_display_name(model.role_id, model.roles)"), "Missing localized role_display_name()");
  assert.ok(!mc.includes("Цикл совещания (v58"), "v58 jargon still in meeting_cycle_panel.js");
  assert.ok(!v57.includes("FrontierDoc v57 · Dogfooding & WebRTC"), "v57/Dogfooding jargon still in v57 panel");
  assert.ok(!nav.includes("PENDING_AUTHORIZATION"), "PENDING_AUTHORIZATION jargon still in workspace_ia_nav.js");
});

test("8. Single role selector (no duplicate role selector in workspace_ia_nav.js)", () => {
  assert.ok(!nav.includes('id="fd-ia-role"'), "Duplicate role selector still rendered by workspace_ia_nav.js");
});

test("9. Safe-area CSS & collapsible tree arrows (▾ / ▸) present in app.css", () => {
  assert.ok(css.includes("env(safe-area-inset-top,0px)"), "Missing safe-area-inset-top in app.css");
  assert.ok(css.includes(".ia-branch"), "Missing .ia-branch styles in app.css");
  assert.ok(css.includes("▸") && css.includes("▾"), "Missing tree collapse arrows ▸ / ▾ in app.css");
});

test("10. Clean-Room MIT hygiene across all v61.0.0 UI files", () => {
  const banned = ["турникет", "нитка графика", "€"];
  for (const [name, code] of [["frontier_ui.gleam", fui], ["workspace_ia_nav.js", nav], ["app.css", css]]) {
    const low = code.toLowerCase();
    for (const w of banned) {
      assert.ok(!low.includes(w), `Clean-Room violation "${w}" in ${name}`);
    }
  }
});

test("11. Мобильное дерево: кнопка «☰ Разделы» и выдвижная панель (<= 768 px)", () => {
  assert.ok(fui.includes('attribute.id("fd-rail-toggle")'), "Нет кнопки #fd-rail-toggle в шапке");
  assert.ok(fui.includes('"aria-controls"') && fui.includes('"fd-ia-nav"'), "Кнопка не связана с деревом через aria-controls");
  assert.ok(fui.includes("ToggleRail ->") && fui.includes("CloseRail ->"), "Нет обработки ToggleRail / CloseRail в update");
  assert.ok(fui.includes("rail_open: False"), "GoTo не закрывает мобильную панель дерева");
  assert.ok(fui.includes("drawer-open"), "Класс drawer-open не выставляется на .rail");
  const actionItem = fui.slice(fui.indexOf("fn tree_action_item"));
  assert.ok(actionItem.includes("CloseRail"), "Выбор JS-пункта дерева не закрывает панель");
  assert.ok(css.includes(".rail-toggle{display:none}"), "Кнопка не скрыта на широкой ширине");
  assert.ok(css.includes(".rail.drawer-open{display:flex}"), "Нет правила раскрытия панели на мобильной ширине");
  const mobileBlock = css.slice(css.indexOf("@media(max-width:768px)"));
  assert.ok(
    !mobileBlock.includes('.splitter,.splitter[data-split="right"],.rail,.context{display:none}'),
    "Дерево по-прежнему скрыто намертво на мобильной ширине",
  );
});

const releaseVersion = fs.readFileSync(path.join(rootDir, "VERSION"), "utf8").trim();
console.log(`V61_UI_REDESIGN_TEST_OK ${passed}/${passed} version=${releaseVersion}`);
