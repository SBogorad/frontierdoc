// Автономные тесты пакета «Архимеда» v58.0.0:
// PreMeetingAnalyzer (PM-01..PM-07), 3-color DFS циклы DAG, критический путь,
// потолок 85% PotentialGuard, синтаксис IIFE-панели и Clean-Room MIT гигиена.
// Запуск: node scripts/test_meeting_cycle.mjs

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
  script: "test_meeting_cycle.mjs",
  legacySources: ["ui/src/meeting_cycle_core.mjs"],
  canonicalCoverage: "contracts/s01_s16_http_api_contract_v1.json + scripts/verify_dev_v0_1_0_s01_s16_api_contract_and_agents.py + formal/FrontierDocInvariants.lean"
}));
const require = createRequire(import.meta.url);

const guard = require(uiAssetPath(rootDir, "priv/ui/potential_guard.js"));
const {
  analyzePreMeeting,
  reviewPriorActionItems,
  createProtocolRecord,
  issueActionItemWithGuard,
  closeActionItem,
} = await import(path.join(rootDir, "ui/src/meeting_cycle_core.mjs"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

test("1. PM-01: zero_meeting_approved when 0 overdue, 0 chronic, 0 cycles, 0 overloaded", () => {
  const rep = analyzePreMeeting(
    [
      { item_id: "A1", title: "В графике", owner_id: "u1", status: "open", due_unix: 2000000000, deferral_count: 0, depends_on: [] },
      { item_id: "A2", title: "Готово", owner_id: "u2", status: "done", due_unix: 1000, deferral_count: 5, depends_on: [] },
    ],
    [{ employee_id: "u1", daily_capacity_min: 480, assigned_min: 300, max_load_ratio: 0.85 }],
    { now_unix: 1800000000 }
  );
  assert.equal(rep.decision, "zero_meeting_approved");
  assert.equal(rep.agenda_items.length, 0);
  assert.equal(rep.auto_cleared_items.length, 2);
  assert.equal(rep.metrics.estimated_meeting_min_saved, 14);
});

test("2. PM-02 + PM-05: overdue item strictly forbids skipping meeting (now > due)", () => {
  const rep = analyzePreMeeting(
    [{ item_id: "A1", title: "Просрочено", owner_id: "u1", status: "open", due_unix: 1000 }],
    [],
    { now_unix: 1001 }
  );
  assert.equal(rep.decision, "live_meeting_required");
  assert.ok(rep.agenda_items[0].blocker_reasons.includes("overdue"));
});

test("3. PM-04: chronic deferral triggers strictly at deferral_count >= 3", () => {
  const ok2 = analyzePreMeeting([{ item_id: "A1", status: "open", due_unix: 2000, deferral_count: 2 }], [], { now_unix: 1000 });
  const bad3 = analyzePreMeeting([{ item_id: "A1", status: "open", due_unix: 2000, deferral_count: 3 }], [], { now_unix: 1000 });
  assert.equal(ok2.decision, "zero_meeting_approved");
  assert.equal(bad3.decision, "live_meeting_required");
  assert.ok(bad3.agenda_items[0].blocker_reasons.includes("chronic_deferral"));
});

test("4. PM-06: 3-color DFS detects self-loop and multi-node DAG cycles", () => {
  const selfLoop = analyzePreMeeting([{ item_id: "S1", status: "open", due_unix: 2000, depends_on: ["S1"] }], [], { now_unix: 1000 });
  assert.equal(selfLoop.decision, "live_meeting_required");
  assert.equal(selfLoop.cycles.length, 1);

  const cycle2 = analyzePreMeeting(
    [
      { item_id: "X1", status: "open", due_unix: 2000, depends_on: ["X2"] },
      { item_id: "X2", status: "open", due_unix: 2000, depends_on: ["X1"] },
    ],
    [],
    { now_unix: 1000 }
  );
  assert.equal(cycle2.decision, "live_meeting_required");
  assert.ok(cycle2.cycles.length >= 1);
});

test("5. Critical path identifies longest unclosed dependency chain", () => {
  const rep = analyzePreMeeting(
    [
      { item_id: "P1", status: "open", due_unix: 2000, depends_on: ["P2"] },
      { item_id: "P2", status: "open", due_unix: 2000, depends_on: ["P3"] },
      { item_id: "P3", status: "open", due_unix: 2000, depends_on: [] },
    ],
    [],
    { now_unix: 1000 }
  );
  assert.deepEqual(rep.critical_path, ["P1", "P2", "P3"]);
});

test("6. PM-03: agenda compression conserves all items without loss (agenda + cleared == total)", () => {
  const rep = analyzePreMeeting(
    [
      { item_id: "A1", status: "open", owner_id: "star", due_unix: 2000 },
      { item_id: "A2", status: "open", owner_id: "ok", due_unix: 2000 },
      { item_id: "A3", status: "done", owner_id: "star", due_unix: 100 },
    ],
    [
      { employee_id: "star", daily_capacity_min: 480, assigned_min: 420, max_load_ratio: 0.85 },
      { employee_id: "ok", daily_capacity_min: 480, assigned_min: 200, max_load_ratio: 0.85 },
    ],
    { now_unix: 1000 }
  );
  assert.equal(rep.agenda_items.length + rep.auto_cleared_items.length, rep.metrics.total_items);
  assert.equal(rep.decision, "live_meeting_required");
  assert.ok(rep.overloaded_owners.includes("star"));
});

test("7. Backward-compatible reviewPriorActionItems works on ISO timestamps", () => {
  const rev = reviewPriorActionItems(
    [{ id: "A1", title: "Просрочено", owner_id: "u1", due_utc: "2026-11-20T10:00:00Z", status: "open" }],
    "2026-11-25T10:00:00Z"
  );
  assert.equal(rev.zero_meeting_ready, false);
  assert.equal(rev.agenda_attention.length, 1);
});

test("8. createProtocolRecord enforces quorum and non-empty decisions", () => {
  assert.equal(createProtocolRecord({ quorum_confirmed: true, decisions: ["Решение 1"] }).valid, true);
  assert.equal(createProtocolRecord({ quorum_confirmed: true, decisions: [] }).valid, false);
});

test("9. issueActionItemWithGuard enforces 85% cap via real FrontierPotentialGuard", () => {
  const overloaded = { employee_id: "emp-star", daily_capacity_min: 480, assigned_min: 395, max_load_ratio: 0.85 };
  const denied = issueActionItemWithGuard(guard, overloaded, { title: "Проверка узла", owner_id: "emp-star", deadline_hours: 24, duration_min: 45 });
  assert.equal(denied.allowed, false);
  assert.equal(denied.code, "overload_cap_exceeded");
});

test("10. closeActionItem requires report >= 10 chars", () => {
  assert.equal(closeActionItem({ id: "A1" }, "ок").closed, false);
  assert.equal(closeActionItem({ id: "A1" }, "Канал проверен, задержка 18 мс.").closed, true);
});

test("11. PreMeetingRouter and DocumentActorReadCacheTest files are valid", () => {
  const router = fs.readFileSync(path.join(rootDir, "lib/frontier_doc/web/pre_meeting_router.ex"), "utf8");
  assert.ok(router.includes("defmodule FrontierDoc.Web.PreMeetingRouter"));
  assert.ok(router.includes("PreMeetingAnalyzer.analyze"));
  const exTest = fs.readFileSync(path.join(rootDir, "test/document_actor_read_cache_test.exs"), "utf8");
  assert.ok(exTest.includes("verify_audit_chain_full"));
});

test("12. IIFE panel syntax check (vm.Script) + strict Clean-Room MIT hygiene", () => {
  const files = [
    "ui/src/meeting_cycle_core.mjs",
    "priv/ui/meeting_cycle_panel.js",
    "lib/frontier_doc/web/pre_meeting_router.ex",
  ];
  const banned = ["\u0442\u0443\u0440\u043d\u0438\u043a\u0435\u0442", "\u043d\u0438\u0442\u043a\u0430 \u0433\u0440\u0430\u0444\u0438\u043a\u0430", "\u20ac", "ОАО \u0420\u0416\u0414", "\u041a\u0440\u0430\u0441\u0416\u0414", "\u0441\u0442. \u0423\u0436\u0443\u0440", "\u0415\u0410\u0421\u0414"];
  for (const rel of files) {
    const content = fs.readFileSync(rel.startsWith("priv/ui/") ? uiAssetPath(rootDir, rel) : path.join(rootDir, rel), "utf8");
    const lower = content.toLowerCase();
    for (const w of banned) {
      assert.ok(!lower.includes(w.toLowerCase()), `Clean-Room violation "${w}" in ${rel}`);
    }
  }
  const panelCode = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/meeting_cycle_panel.js"), "utf8");
  new vm.Script(panelCode, { filename: "meeting_cycle_panel.js" });
});

console.log(`V58_PERF_AND_PRE_MEETING_TEST_OK ${passed}/${passed} version=58.0.0`);
