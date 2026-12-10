// Автономные тесты модуля «Мой день без рутины» + офлайн-симулятора масштаба (v56.0.0).
// Тестирует реальную интеграцию с priv/ui/potential_guard.js («Эгида»), расчёт 1 000 -> 700 000,
// защиту окна фокуса / потолка 85%, синтаксис IIFE-панели и Clean-Room MIT гигиену.
// Запуск: node scripts/test_day_without_routine.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import { adr011Retired } from "./adr011_retired.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
if (true) process.exit(adr011Retired({
  script: "test_day_without_routine.mjs",
  legacySources: ["ui/src/scale_routine_simulator.mjs"],
  canonicalCoverage: "lib/frontier_doc/workload/* (Frontiers #22/#23) + scripts/verify_workload_balancer_math.py + scripts/verify_v66_6_0_math_showcase_lab.py"
}));
const require = createRequire(import.meta.url);

const guard = require(uiAssetPath(rootDir, "priv/ui/potential_guard.js"));
const {
  SCALE_PRESETS,
  simulateEnterpriseScale,
  buildDayPlanViewModel,
} = await import(path.join(rootDir, "ui/src/scale_routine_simulator.mjs"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

test("1. Scale presets cover 1 000 -> 10 000 -> 700 000", () => {
  assert.ok(SCALE_PRESETS.includes(1000));
  assert.ok(SCALE_PRESETS.includes(10000));
  assert.ok(SCALE_PRESETS.includes(700000));
});

test("2. simulateEnterpriseScale computes exact hours, RUB, and FTE for 1 000 employees", () => {
  const r = simulateEnterpriseScale({
    employees: 1000,
    savedRoutineMinPerDay: 60,
    workdaysPerYear: 247,
    hourlyRateRub: 1200,
  });
  assert.equal(r.saved_hours_per_day, 1000);
  assert.equal(r.saved_hours_per_year, 247000);
  assert.equal(r.saved_rub_per_year, 296400000);
  assert.equal(r.fte_equivalent_freed, 125);
  assert.ok(r.formatted.rub_year.includes("₽"));
});

test("3. simulateEnterpriseScale computes exact scale at 700 000 employees (airplane mode)", () => {
  const r = simulateEnterpriseScale({
    employees: 700000,
    savedRoutineMinPerDay: 80,
    workdaysPerYear: 247,
    hourlyRateRub: 1200,
    adoptionRate: 1.0,
  });
  assert.equal(r.employees, 700000);
  assert.equal(Math.round(r.saved_hours_per_day), 933333);
  assert.ok(r.saved_hours_per_year > 230000000);
  assert.ok(r.saved_rub_per_year > 276000000000);
  assert.ok(r.formatted.hours_year.includes("млн ч"));
  assert.ok(r.formatted.rub_year.includes("млрд ₽"));
});

test("4. simulateEnterpriseScale clamps invalid / extreme inputs safely", () => {
  const rLow = simulateEnterpriseScale({ employees: -50, savedRoutineMinPerDay: -10, adoptionRate: 0 });
  assert.equal(rLow.employees, 100);
  assert.equal(rLow.saved_routine_min_per_day, 0);
  assert.equal(rLow.adoption_rate, 0.1);

  const rHigh = simulateEnterpriseScale({ employees: 5000000, savedRoutineMinPerDay: 999, adoptionRate: 3 });
  assert.equal(rHigh.employees, 1000000);
  assert.equal(rHigh.saved_routine_min_per_day, 360);
  assert.equal(rHigh.adoption_rate, 1.0);
});

test("5. buildDayPlanViewModel integrates with real FrontierPotentialGuard (<=3 focus tasks + routine offload)", () => {
  const vmData = buildDayPlanViewModel(
    guard,
    {
      employee_id: "emp-d01-104",
      role: "analyst",
      skills: ["audit", "routing"],
      growth_skills: ["simulation"],
      daily_capacity_min: 480,
      assigned_min: 60,
      focus_window_active: true,
      salary_rub: 999999, // must be stripped by sanitizeProfile
      health_status: "private",
    },
    [
      { id: "r1", category: "routine", duration_min: 40 },
      { id: "r2", category: "routine", duration_min: 30 },
      { id: "c1", category: "core", duration_min: 90, impact: 3, required_skills: ["audit", "simulation"] },
      { id: "c2", category: "core", duration_min: 60, impact: 2, required_skills: ["routing"] },
      { id: "c3", category: "core", duration_min: 60, impact: 1, required_skills: ["docs"] },
      { id: "c4", category: "core", duration_min: 180, impact: 1, required_skills: ["other"] },
    ],
    [
      { employee_id: "a", daily_capacity_min: 480, assigned_min: 240 },
      { employee_id: "b", daily_capacity_min: 480, assigned_min: 240 },
      { employee_id: "star", daily_capacity_min: 480, assigned_min: 432 },
    ],
    { employees: 10000 }
  );

  assert.equal("salary_rub" in vmData.profile, false);
  assert.equal("health_status" in vmData.profile, false);
  assert.equal(vmData.plan.focus_tasks.length, 3);
  assert.equal(vmData.plan.focus_tasks[0].id, "c1");
  assert.equal(vmData.plan.saved_routine_min, 70);
  assert.equal(vmData.focus_guard_status.decision, "deny");
  assert.equal(vmData.focus_guard_status.code, "focus_window_protected");
  assert.equal(vmData.team_fairness.status, "rebalance_required");
  assert.deepEqual(vmData.team_fairness.overloaded_ids, ["star"]);
  assert.equal(vmData.scale_impact.employees, 10000);
  assert.equal(vmData.scale_impact.saved_routine_min_per_day, 70);
});

test("6. Overload protection denies extra core task above 85% cap", () => {
  const vmData = buildDayPlanViewModel(
    guard,
    { employee_id: "emp-edge", daily_capacity_min: 480, assigned_min: 380, focus_window_active: false },
    [{ id: "r1", category: "routine", duration_min: 25 }],
    [{ employee_id: "emp-edge", daily_capacity_min: 480, assigned_min: 380 }]
  );
  assert.equal(vmData.extra_load_probe.decision, "deny");
  assert.equal(vmData.extra_load_probe.code, "overload_cap_exceeded");
});

test("7. Balanced team scenario returns status ok", () => {
  const vmData = buildDayPlanViewModel(
    guard,
    { employee_id: "emp-ok", daily_capacity_min: 480, assigned_min: 120, focus_window_active: false },
    [{ id: "c1", category: "core", duration_min: 60, impact: 2 }],
    [
      { employee_id: "a", daily_capacity_min: 480, assigned_min: 300 },
      { employee_id: "b", daily_capacity_min: 480, assigned_min: 320 },
      { employee_id: "c", daily_capacity_min: 480, assigned_min: 340 },
    ]
  );
  assert.equal(vmData.team_fairness.status, "ok");
  assert.equal(vmData.focus_guard_status.decision, "allow");
});

test("8. IIFE panel syntax check (vm.Script) + Clean-Room MIT hygiene", () => {
  const files = [
    "ui/src/scale_routine_simulator.mjs",
    "priv/ui/day_without_routine_panel.js",
  ];
  const banned = ["турникет", "нитка графика", "€"];
  for (const rel of files) {
    const content = fs.readFileSync(rel.startsWith("priv/ui/") ? uiAssetPath(rootDir, rel) : path.join(rootDir, rel), "utf8");
    const lower = content.toLowerCase();
    for (const w of banned) {
      assert.ok(!lower.includes(w.toLowerCase()), `Clean-Room violation "${w}" in ${rel}`);
    }
  }
  const panelCode = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/day_without_routine_panel.js"), "utf8");
  new vm.Script(panelCode, { filename: "day_without_routine_panel.js" });
});

console.log(`DAY_WITHOUT_ROUTINE_TEST_OK ${passed}/${passed} version=56.0.0`);
