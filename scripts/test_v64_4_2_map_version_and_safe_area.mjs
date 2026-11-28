// FrontierDoc v64.4.2 — регрессии по отчёту «Пробника» №394.
// Д3: подпись версии внутри карты империи должна совпадать с VERSION.
// Safe area: ни одно монтирование панели не должно бросать TypeError, если
// элемента нет (querySelector(...).addEventListener без проверки запрещён).
// Запуск: node scripts/test_v64_4_2_map_version_and_safe_area.mjs

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createHash } from "node:crypto";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const version = fs.readFileSync(path.join(rootDir, "VERSION"), "utf8").trim();

let passed = 0;
function test(name, fn) { fn(); passed += 1; console.log(`PASS ${name}`); }

const mapHtml = fs.readFileSync(path.join(rootDir, "priv/ui/map/imperial-map.html"), "utf8");

test("V-01 Подпись релиза внутри карты равна VERSION", () => {
  const labels = [...mapHtml.matchAll(/FrontierDoc · v(\d+\.\d+\.\d+)/g)].map((m) => m[1]);
  assert.ok(labels.length > 0, "В карте нет подписи «FrontierDoc · vX.Y.Z»");
  for (const l of labels) assert.equal(l, version, `Подпись карты ${l} != VERSION ${version}`);
});

test("V-01b Контрольная сумма карты совпадает с sidecar (после sync версии)", () => {
  const sidecar = fs.readFileSync(path.join(rootDir, "priv/ui/map/imperial-map.html.sha256"), "utf8").trim().split(/\s+/)[0];
  const actual = createHash("sha256").update(fs.readFileSync(path.join(rootDir, "priv/ui/map/imperial-map.html"))).digest("hex");
  assert.equal(sidecar, actual, "sidecar карты не совпадает с файлом — пересоберите sha256");
});

test("V-02 Собственная версия схемы карты не переписана", () => {
  assert.ok(mapHtml.includes("v0.2.0"), "Пропала версия схемы карты v0.2.0");
});

test("V-03 sync_ui_version.py знает про карту и правило подписи", () => {
  const sync = fs.readFileSync(path.join(rootDir, "scripts/sync_ui_version.py"), "utf8");
  assert.ok(sync.includes("priv/ui/map/imperial-map.html"), "Карта не включена в TARGETS");
  assert.ok(sync.includes("SIGNATURE_ONLY"), "Нет правила только-подписи (иначе сломается v0.2.0)");
});

test("S-01 Нет небезопасных монтирований querySelector(...).addEventListener", () => {
  const dir = path.join(rootDir, "priv/ui");
  const bad = [];
  for (const name of fs.readdirSync(dir)) {
    if (!name.endsWith(".js") || name === "app.js") continue;
    const code = fs.readFileSync(path.join(dir, name), "utf8");
    const hits = code.match(/\b[a-zA-Z_$][\w$]*\.querySelector\((?:"[^"]+"|'[^']+')\)\.addEventListener\(/g);
    if (hits) bad.push(`${name}: ${hits.length}`);
  }
  assert.deepEqual(bad, [], `Небезопасные монтирования: ${bad.join(", ")}`);
});

test("S-02 Зонд ошибок подключён первым и попадает в офлайн-кэш", () => {
  const app = fs.readFileSync(path.join(rootDir, "priv/ui/app.html"), "utf8");
  const probe = fs.readFileSync(path.join(rootDir, "priv/ui/error_probe.js"), "utf8");
  const sw = fs.readFileSync(path.join(rootDir, "priv/ui/sw.js"), "utf8");
  assert.ok(app.includes('/app/static/error_probe.js'), "Зонд не подключён в app.html");
  assert.ok(app.indexOf("error_probe.js") < app.indexOf("offline_rules.js"), "Зонд должен идти первым");
  assert.ok(sw.includes('"/app/static/error_probe.js"'), "Зонд не в PRECACHE");
  assert.ok(probe.includes("__FRONTIER_ERRORS__"), "Нет публичного API зонда");
  assert.ok(probe.includes("unhandledrejection"), "Зонд не ловит promise-отказы");
});

test("S-03 В зонд не попадают ПДн и тексты документов", () => {
  const probe = fs.readFileSync(path.join(rootDir, "priv/ui/error_probe.js"), "utf8");
  for (const banned of ["full_name", "passport", "snils", "innerText", "localStorage", "document.cookie"]) {
    assert.ok(!probe.includes(banned), `Зонд не должен читать ${banned}`);
  }
});

test("S-04 Карта не делает сетевых загрузок с внешних хостов", () => {
  // Упоминания URL в метаданных (атрибуция наборов данных) допустимы — важны
  // только реальные загрузки: src=, href= для скриптов/стилей и fetch(...).
  const loads = [...mapHtml.matchAll(/(?:src|href)\s*=\s*"https?:\/\/([a-zA-Z0-9.-]+)|fetch\(\s*"https?:\/\/([a-zA-Z0-9.-]+)/g)]
    .map((m) => m[1] || m[2])
    .filter((h) => h && h !== "www.w3.org");
  assert.deepEqual([...new Set(loads)], [], `Сетевые загрузки с внешних хостов: ${[...new Set(loads)]}`);
  assert.ok(!mapHtml.includes("<script src=\"http"), "Внешний <script src> запрещён");
});

console.log(`V64_4_2_MAP_VERSION_AND_SAFE_AREA_OK ${passed}/${passed} version=${version}`);
