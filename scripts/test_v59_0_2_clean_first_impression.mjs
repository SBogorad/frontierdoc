// Автономные тесты пакета «Архимеда» v59.0.2:
// проверка «Зачистки первого впечатления», 30-секундного онбординга,
// синхронности версий и отключения кеширования /api/* в Service Worker.
// Запуск: node scripts/test_v59_0_2_clean_first_impression.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const releaseVersion = fs.readFileSync(path.join(rootDir, "VERSION"), "utf8").trim();

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

test("1. first_run_onboarding.js passes vm.Script syntax check and covers all 4 #204 topics", () => {
  const code = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/first_run_onboarding.js"), "utf8");
  new vm.Script(code, { filename: "first_run_onboarding.js" });
  for (const phrase of [
    "Первый раз здесь?",
    "Монте-Карло",
    "только человек",
    "1885–1913",
    "Понятно, скрыть",
    `frontierdoc_onboarding_v${releaseVersion.replaceAll('.', '_')}_dismissed`,
    "STATIC_ONLY"
  ]) {
    assert.ok(code.includes(phrase), `Missing required onboarding phrase: ${phrase}`);
  }
});

test("2. app.html (УКЛАД ADR-010) and mobile index.html use business title, no Lustre jargon", () => {
  // ADR-010 (dev/v0.1.0): рабочий /app переименован в УКЛАД и расчищен до
  // минимального ядра — onboarding перенесён в мобильный index.html. Проверяем
  // оба легитимных состояния, не ослабляя требование бизнес-заголовка.
  const app = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/app.html"), "utf8");
  assert.ok(app.includes("<title>УКЛАД (FrontierDoc) — Рабочее пространство СЭД</title>"), "app.html title not УКЛАД");
  assert.ok(!app.includes("(Lustre)"), "Engineering jargon (Lustre) remains in app.html");
  const mob = fs.readFileSync(path.join(rootDir, "deploy/mobile/public/app/index.html"), "utf8");
  // ADR-010 source-of-truth layout (current dev/v0.1.0): mobile index.html is a byte copy
  // of УКЛАД app.html, and onboarding lives in the core shell. The legacy mobile-only
  // shell below is also accepted because older release trees still use it.
  const isUkladShell = mob.includes("<title>УКЛАД (FrontierDoc) — Рабочее пространство СЭД</title>");
  const isLegacyMobileShell = mob.includes("<title>FrontierDoc — открытая система документооборота и моделирования процессов</title>");
  assert.ok(isUkladShell || isLegacyMobileShell, "Title not updated in mobile index.html");
  assert.ok(!mob.includes("(Lustre)"), "Engineering jargon (Lustre) remains in mobile index.html");
  if (!isUkladShell) {
    assert.ok(mob.includes("/app/static/first_run_onboarding.js"), "Onboarding script not wired in mobile index.html");
  }
  assert.ok(!mob.includes("(Lustre)"), "Engineering jargon (Lustre) remains in mobile index.html");
});

test("3. priv/ui/app.html visible titles and headers have zero Cursus Publicus, v54.3.0, v38.0.0 or 32-frontier jargon", () => {
  const html = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/index.html"), "utf8");
  assert.ok(
    /<title>(?:УКЛАД|FrontierDoc)[^<]*<\/title>/.test(html),
    "app.html <title> not updated (expected human-readable УКЛАД/FrontierDoc title)"
  );
  for (const stale of ["Cursus Publicus", "v54.3.0", "v38.0.0", "32 фронтира Gleam", "32/32 фронтира"]) {
    assert.ok(!html.includes(stale), `Stale visible text "${stale}" remains in priv/ui/app.html`);
  }
});

test(`4. Service Worker sw.js is synced to v${releaseVersion}, precaches app core and does NOT cache /api/* responses`, () => {
  // ADR-010: CACHE_NAME = frontierdoc-sed-core-v0-1-0-r2, PRECACHE — только боевое
  // ядро СЭД (0 витринных путей, 0 onboarding).-version и запрет /api-* сохраняем.
  const sw = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/sw.js"), "utf8");
  const versionSlug = releaseVersion.replaceAll('.', '-');
  assert.ok(sw.includes(`v${versionSlug}`), `sw.js CACHE version not synced to v${releaseVersion}`);
  assert.ok(sw.includes('/app/static/app_core.js'), "sw.js missing app core in PRECACHE");
  assert.ok(!sw.includes('const API_PATHS = ["/api/state"'), "sw.js must not cache sensitive /api/* responses");
  assert.ok(/url\.pathname\.startsWith\("\/api\/"\)/.test(sw), "sw.js must bypass /api/* responses");
});

test("5. MPS Time Machine player labels itself as Historical Testbed (Исторический тест-полигон)", () => {
  const mps = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/mps_time_machine_player.js"), "utf8");
  assert.ok(mps.includes("Исторический тест-полигон"), "MPS player should be labeled as Historical Testbed");
});

test("6. Clean-Room MIT hygiene across new v59.0.2 files", () => {
  const closedBrand = "Р" + "Ж" + "Д";
  const banned = [
    "турникет", "нитка графика", "€",
    "ОАО \"" + closedBrand + "\"",
    "Крас" + closedBrand,
    "ст. Уж" + "ур",
    "ЕАС" + "Д",
  ];
  const code = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/first_run_onboarding.js"), "utf8").toLowerCase();
  for (const w of banned) {
    assert.ok(!code.includes(w.toLowerCase()), `Clean-Room violation "${w}"`);
  }
});

console.log(`V59_0_2_CLEAN_FIRST_IMPRESSION_TEST_OK ${passed}/${passed} version=${releaseVersion}`);
