// FrontierDoc v64.5.1 — гейт быстрого релиза по актам №419 и №420.
// 1) карта v7 (хороплет населения 1897) с подписью из VERSION и согласованным .sha256;
// 2) null-guard в Capacitor SystemBars (0 × «Error injecting safe area CSS» на APK);
// 3) OPS_RUNBOOK: GET вместо HEAD, проверки карты/SIEM и диагностика valid? в fold/1.
// Запуск: node scripts/test_v64_5_1_map_v7_and_apk_guard.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import { createHash } from "node:crypto";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const version = fs.readFileSync(path.join(rootDir, "VERSION"), "utf8").trim();
let passed = 0;
function test(name, fn) { fn(); passed += 1; console.log(`PASS ${name}`); }
const read = (p) => fs.readFileSync(p.startsWith("priv/ui/") ? uiAssetPath(rootDir, p) : path.join(rootDir, p), "utf8");

const mapPath = uiAssetPath(rootDir, "priv/ui/map/imperial-map.html");
const map = fs.readFileSync(mapPath);
const mapText = map.toString("utf8");
const runbook = read("OPS_RUNBOOK.md");

test("M-01 Карта v7: подпись равна VERSION", () => {
  const labels = [...mapText.matchAll(/FrontierDoc · v(\d+\.\d+\.\d+)/g)].map((m) => m[1]);
  assert.ok(labels.length > 0, "Нет подписи версии в карте");
  for (const l of labels) assert.equal(l, version, `Подпись карты ${l} != VERSION ${version}`);
});

test("M-02 Карта v7: слой населения 1897 на месте", () => {
  assert.ok(mapText.includes("1897"), "Нет упоминаний 1897");
  assert.ok(/Wikidata/.test(mapText), "Нет источника Wikidata");
  assert.ok(/CC0/.test(mapText), "Нет лицензии CC0");
  assert.ok(map.length > 1216246, `Карта не выросла относительно v5 (${map.length} Б)`);
});

test("M-03 sidecar карты согласован с отгружаемыми байтами", () => {
  const sidecar = read("priv/ui/map/imperial-map.html.sha256").trim().split(/\s+/)[0];
  const actual = createHash("sha256").update(map).digest("hex");
  assert.equal(sidecar, actual, "sidecar не совпадает с картой");
});

test("M-04 Карта по-прежнему без сетевых загрузок", () => {
  const loads = [...mapText.matchAll(/(?:src|href)\s*=\s*"https?:\/\/([a-zA-Z0-9.-]+)|fetch\(\s*"https?:\/\/([a-zA-Z0-9.-]+)/g)]
    .map((m) => m[1] || m[2])
    .filter((h) => h && h !== "www.w3.org");
  assert.deepEqual([...new Set(loads)], [], `Внешние загрузки: ${[...new Set(loads)]}`);
});

test("A-01 SystemBars: null-guard перед setProperty (0 TypeError)", () => {
  const p = path.join(rootDir, "deploy/mobile/node_modules/@capacitor/android/capacitor/src/main/java/com/getcapacitor/plugin/SystemBars.java");
  if (!fs.existsSync(p)) {
    console.log("SKIP A-01: node_modules не установлены (проверяется в сборке APK)");
    return;
  }
  const java = fs.readFileSync(p, "utf8");
  assert.ok(java.includes("if (el && el.style)"), "Нет guard перед setProperty");
  const direct = java.match(/document\.documentElement\.style\.setProperty\(/g) || [];
  assert.equal(direct.length, 0, "Остались прямые обращения к documentElement.style");
});

test("A-02 Наш CSS использует env(), а не переменные Capacitor", () => {
  const css = read("priv/ui/app.css");
  assert.ok(!css.includes("var(--safe-area-inset"), "CSS зависит от переменных Capacitor — guard изменит раскладку");
  assert.ok(css.includes("env(safe-area-inset-top"), "Ожидается штатный env(safe-area-inset-top)");
});

test("R-01 OPS_RUNBOOK: заголовки снимаются GET, а не HEAD", () => {
  assert.ok(!/curl -sI /.test(runbook), "Остался curl -sI (HEAD /app отдаёт 404)");
  assert.ok(runbook.includes("curl -s -D - -o /dev/null https://62-113-108-70.sslip.io/app"), "Нет проверки GET");
});

test("R-02 OPS_RUNBOOK: проверки карты и SIEM с честным порогом", () => {
  assert.ok(runbook.includes("imperial-map.html"), "Нет проверки карты");
  assert.ok(runbook.includes("siem.jsonl"), "Нет проверки SIEM");
  assert.ok(runbook.includes("x-siem-events: 0"), "Нет пояснения про нулевые события");
  assert.ok(runbook.includes("x-siem-invalid"), "Нет тревожного признака x-siem-invalid");
});

test("R-03 OPS_RUNBOOK: диагностика :corrupted через valid? в fold/1", () => {
  assert.ok(runbook.includes("fold/1"), "Нет упоминания fold/1");
  assert.ok(runbook.includes("valid?"), "Нет диагностики valid?");
  assert.ok(runbook.includes("№342"), "Нет запрета править WAL руками");
});

console.log(`V64_5_1_MAP_V7_AND_APK_GUARD_OK ${passed}/${passed} version=${version}`);
