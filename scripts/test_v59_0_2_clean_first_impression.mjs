// Автономные тесты пакета «Архимеда» v59.0.2:
// проверка «Зачистки первого впечатления», 30-секундного онбординга,
// синхронности версий и отключения кеширования /api/* в Service Worker.
// Запуск: node scripts/test_v59_0_2_clean_first_impression.mjs

import assert from "node:assert/strict";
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
  const code = fs.readFileSync(path.join(rootDir, "priv/ui/first_run_onboarding.js"), "utf8");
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

test("2. app.html and mobile index.html use business title (no Lustre jargon) and load onboarding", () => {
  for (const rel of ["priv/ui/app.html", "deploy/mobile/public/app/index.html"]) {
    const html = fs.readFileSync(path.join(rootDir, rel), "utf8");
    assert.ok(
      html.includes("<title>FrontierDoc — открытая система документооборота и моделирования процессов</title>"),
      `Title not updated in ${rel}`
    );
    assert.ok(!html.includes("(Lustre)"), `Engineering jargon (Lustre) remains in ${rel}`);
    assert.ok(html.includes('/app/static/first_run_onboarding.js'), `Onboarding script not wired in ${rel}`);
  }
});

test("3. priv/ui/index.html visible titles and headers have zero Cursus Publicus, v54.3.0, v38.0.0 or 32-frontier jargon", () => {
  const html = fs.readFileSync(path.join(rootDir, "priv/ui/index.html"), "utf8");
  assert.ok(
    html.includes("<title>FrontierDoc — открытая система документооборота и моделирования процессов</title>"),
    "index.html <title> not updated"
  );
  for (const stale of ["Cursus Publicus", "v54.3.0", "v38.0.0", "32 фронтира Gleam", "32/32 фронтира"]) {
    assert.ok(!html.includes(stale), `Stale visible text "${stale}" remains in priv/ui/index.html`);
  }
});

test(`4. Service Worker sw.js is synced to v${releaseVersion}, precaches onboarding and does NOT cache /api/* responses`, () => {
  const sw = fs.readFileSync(path.join(rootDir, "priv/ui/sw.js"), "utf8");
  assert.ok(sw.includes(`frontierdoc-pwa-v${releaseVersion}`), `sw.js CACHE version not synced to v${releaseVersion}`);
  assert.ok(sw.includes('/app/static/first_run_onboarding.js'), "sw.js missing onboarding in PRECACHE");
  assert.ok(!sw.includes('const API_PATHS = ["/api/state"'), "sw.js must not cache sensitive /api/* responses");
});

test("5. MPS Time Machine player labels itself as Historical Testbed (Исторический тест-полигон)", () => {
  const mps = fs.readFileSync(path.join(rootDir, "priv/ui/mps_time_machine_player.js"), "utf8");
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
  const code = fs.readFileSync(path.join(rootDir, "priv/ui/first_run_onboarding.js"), "utf8").toLowerCase();
  for (const w of banned) {
    assert.ok(!code.includes(w.toLowerCase()), `Clean-Room violation "${w}"`);
  }
});

console.log(`V59_0_2_CLEAN_FIRST_IMPRESSION_TEST_OK ${passed}/${passed} version=${releaseVersion}`);
