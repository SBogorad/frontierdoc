import path from "node:path";
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
const uiRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
import { fileURLToPath } from "node:url";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const guard = require(uiAssetPath(uiRoot, "priv/ui/potential_guard.js"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS: ${name}`);
}

test("1. sanitizeProfile strips sensitive fields (fail-closed whitelist)", () => {
  const clean = guard.sanitizeProfile({
    employee_id: "emp-4096",
    role: "analyst",
    skills: ["routing", "analytics"],
    health_status: "secret",
    salary_rub: 150000,
    family_status: "married",
    phone: "+79000000000"
  });
  assert.equal(clean.employee_id, "emp-4096");
  assert.deepEqual(clean.skills, ["routing", "analytics"]);
  assert.equal("health_status" in clean, false);
  assert.equal("salary_rub" in clean, false);
  assert.equal("family_status" in clean, false);
  assert.equal("phone" in clean, false);
});

test("2. evaluateAssignment blocks routine during active focus window", () => {
  const res = guard.evaluateAssignment(
    { employee_id: "emp-1", daily_capacity_min: 480, assigned_min: 120, focus_window_active: true },
    { id: "t-r", category: "routine", duration_min: 20, urgent: false }
  );
  assert.equal(res.decision, "deny");
  assert.equal(res.code, "focus_window_protected");
  assert.equal(res.suggested_action, "auto_draft_or_defer");
});

test("3. evaluateAssignment allows urgent task during focus window if under cap", () => {
  const res = guard.evaluateAssignment(
    { employee_id: "emp-1", daily_capacity_min: 480, assigned_min: 120, focus_window_active: true },
    { id: "t-u", category: "routine", duration_min: 20, urgent: true }
  );
  assert.equal(res.decision, "allow");
  assert.equal(res.remaining_safe_min, 268);
});

test("4. evaluateAssignment enforces 85% overload cap", () => {
  const res = guard.evaluateAssignment(
    { employee_id: "emp-star", daily_capacity_min: 480, assigned_min: 390 },
    { id: "t-h", category: "core", duration_min: 30 }
  );
  assert.equal(res.decision, "deny");
  assert.equal(res.code, "overload_cap_exceeded");
  assert.equal(res.cap_min, 408);
  assert.equal(res.projected_min, 420);
});

test("5. recommendTasks picks top 3 potential tasks and offloads routine", () => {
  const plan = guard.recommendTasks(
    {
      employee_id: "emp-3",
      skills: ["audit", "routing"],
      growth_skills: ["simulation"],
      daily_capacity_min: 480,
      assigned_min: 60
    },
    [
      { id: "r1", category: "routine", duration_min: 35 },
      { id: "r2", category: "routine", duration_min: 25 },
      { id: "c1", category: "core", duration_min: 90, impact: 3, required_skills: ["audit", "simulation"] },
      { id: "c2", category: "core", duration_min: 60, impact: 2, required_skills: ["routing"] },
      { id: "c3", category: "core", duration_min: 60, impact: 1, required_skills: ["docs"] },
      { id: "c4", category: "core", duration_min: 180, impact: 1, required_skills: ["other"] }
    ]
  );
  assert.equal(plan.focus_tasks.length, 3);
  assert.equal(plan.focus_tasks[0].id, "c1");
  assert.equal(plan.routine_offload.length, 2);
  assert.equal(plan.saved_routine_min, 60);
  assert.equal(plan.deferred.length, 1);
});

test("6. checkTeamFairness flags star-performer overload and skew", () => {
  const report = guard.checkTeamFairness([
    { employee_id: "a", daily_capacity_min: 480, assigned_min: 240 },
    { employee_id: "b", daily_capacity_min: 480, assigned_min: 240 },
    { employee_id: "star", daily_capacity_min: 480, assigned_min: 432 }
  ]);
  assert.equal(report.status, "rebalance_required");
  assert.deepEqual(report.overloaded_ids, ["star"]);
  assert.deepEqual(report.skewed_ids, ["star"]);
});

test("7. checkTeamFairness returns ok on balanced unit", () => {
  const report = guard.checkTeamFairness([
    { employee_id: "a", daily_capacity_min: 480, assigned_min: 300 },
    { employee_id: "b", daily_capacity_min: 480, assigned_min: 320 },
    { employee_id: "c", daily_capacity_min: 480, assigned_min: 340 }
  ]);
  assert.equal(report.status, "ok");
  assert.deepEqual(report.overloaded_ids, []);
  assert.deepEqual(report.skewed_ids, []);
});

console.log(`POTENTIAL_GUARD_TEST_OK ${passed}/${passed}`);
