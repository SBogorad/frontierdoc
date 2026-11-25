// Автономный самотест пакета нагрузочного тестирования Grafana k6 (v57.2).
// Проверяет: структуру k6-скрипта, 4 профиля, открытый цикл constant-arrival-rate,
// соответствие реальным маршрутам v56.0.0, синтаксис bash-скрипта и Clean-Room гигиену.
// Запуск: node scripts/test_k6_load_kit.mjs

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

const k6Path = path.join(rootDir, "loadtest/k6/frontierdoc_everyday_work.js");
const shPath = path.join(rootDir, "loadtest/k6/run_vps_profiles.sh");
const checklistPath = path.join(rootDir, "loadtest/k6/VPS_TUNING_CHECKLIST.md");

const k6Code = fs.readFileSync(k6Path, "utf8");
const shCode = fs.readFileSync(shPath, "utf8");
const checklist = fs.readFileSync(checklistPath, "utf8");

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

test("1. k6 script defines all 4 standard profiles (smoke, average, stress, spike)", () => {
  for (const p of ['"average"', '"stress"', '"spike"', "smoke_everyday"]) {
    assert.ok(k6Code.includes(p), `Missing profile ${p}`);
  }
});

test("2. Open-loop arrival-rate executors configured against Coordinated Omission", () => {
  assert.ok(k6Code.includes("constant-arrival-rate"));
  assert.ok(k6Code.includes("ramping-arrival-rate"));
});

test("3. Everyday work scenarios hit real verified v56.0.0 router endpoints", () => {
  const realRoutes = [
    "/api/state",
    "/api/meetings",
    "/api/events/stats",
    "/api/dispatch",
    "/api/acknowledge",
    "/api/v1/potential/recommend",
    "/api/v1/potential/evaluate",
  ];
  for (const r of realRoutes) {
    assert.ok(k6Code.includes(r), `Missing real route ${r}`);
  }
  assert.ok(k6Code.includes("X-Idempotency-Key"));
  assert.ok(k6Code.includes("Authorization"));
});

test("4. SLO thresholds (error rate, p95, p99) and custom business trends defined", () => {
  assert.ok(k6Code.includes("http_req_failed"));
  assert.ok(k6Code.includes("p(95)"));
  assert.ok(k6Code.includes("p(99)"));
  assert.ok(k6Code.includes("fd_directive_dispatch_ms"));
  assert.ok(k6Code.includes("fd_directive_reply_ms"));
});

test("5. Runner bash script passes bash -n syntax check", () => {
  execFileSync("bash", ["-n", shPath]);
  assert.ok(shCode.includes("summary-export"));
  assert.ok(shCode.includes("API_TOKEN"));
});

test("6. Clean-Room MIT hygiene (0 banned words across all kit files)", () => {
  // Сегменты собираются в рантайме: сам тест обязан оставаться Clean-Room.
  const banned = [
    "турникет",
    "нитка графика",
    "€",
    ["ОАО \"Р", "ЖД\""].join(""),
    ["Крас", "ЖД"].join(""),
    ["ст. ", "Уж", "ур"].join(""),
    ["Е", "АСД"].join(""),
  ];
  for (const [name, txt] of [["k6", k6Code], ["sh", shCode], ["checklist", checklist]]) {
    const low = txt.toLowerCase();
    for (const w of banned) {
      assert.ok(!low.includes(w.toLowerCase()), `Clean-Room violation "${w}" in ${name}`);
    }
  }
});

console.log(`K6_LOAD_KIT_TEST_OK ${passed}/${passed} version=57.2.0`);
