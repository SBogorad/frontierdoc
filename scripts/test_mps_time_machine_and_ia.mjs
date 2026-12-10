import path from "node:path";
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
const uiRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
import { fileURLToPath } from "node:url";
import fs from "node:fs";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const tm = require(uiAssetPath(uiRoot, "priv/ui/mps_time_machine.js"));
const ia = JSON.parse(fs.readFileSync(new URL("../config/workspace_ia.json", import.meta.url), "utf8"));
const corpus = JSON.parse(fs.readFileSync(new URL("../test/fixtures/mps_time_machine_1885_1913.json", import.meta.url), "utf8"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS: ${name}`);
}

test("1. Static IA obeys Письмо 31 (4 roots, 7 children, 11 total nodes, Q-04 admin-only)", () => {
  assert.equal(ia.ia_version, "1.0-static");
  assert.equal(ia.static_only, true);
  assert.equal(ia.nodes.length, 4);
  const childCount = ia.nodes.reduce((acc, n) => acc + n.children.length, 0);
  assert.equal(childCount, 7);
  assert.equal(ia.nodes.length + childCount, 11);
  assert.deepEqual(ia.role_availability_scope, ["NAV-04"]);
  assert.equal(ia.archive_policy.archive_node_in_nav_04, false);
});

test("2. IA-04 & IA-05: SUBJECT_MODE and OBJECT_MODE disjoint; NAV-02-02 forbids legal signatures", () => {
  const nav1 = ia.nodes.find((n) => n.id === "NAV-01");
  const nav2 = ia.nodes.find((n) => n.id === "NAV-02");
  assert.equal(nav1.mode, "SUBJECT_MODE");
  assert.equal(nav2.mode, "OBJECT_MODE");
  const nav22 = nav2.children.find((c) => c.id === "NAV-02-02");
  assert.equal(nav22.legal_effect, false);
  assert.ok(nav22.forbidden_events.includes("RESOLUTION_SIGNED"));
});

test("3. MPS Time Machine rejects AI assistant signing a legal act (SIGNATORY_NOT_HUMAN)", () => {
  const ai = corpus.hierarchy.find((r) => r.role_id === "ai_assistant");
  const res = tm.validateSignatory(ai, { legal_act: true, required_min_class: 5 });
  assert.equal(res.allowed, false);
  assert.equal(res.code, "SIGNATORY_NOT_HUMAN");
});

test("4. MPS Time Machine enforces Table of Ranks class hierarchy", () => {
  const stationMaster = corpus.hierarchy.find((r) => r.role_id === "station_master"); // class 9
  const res = tm.validateSignatory(stationMaster, { legal_act: true, required_min_class: 4 }); // needs class <= 4
  assert.equal(res.allowed, false);
  assert.equal(res.code, "INSUFFICIENT_TABEL_RANK");
});

test("5. Full 1885-1902 replay comparison proves speedup and eliminates SLA overruns", () => {
  const cmp = tm.runComparison(corpus);
  assert.equal(cmp.chains_count, 3);
  assert.equal(cmp.paper_overdue_chains, 3);
  assert.equal(cmp.assisted_overdue_chains, 0);
  assert.ok(cmp.saved_days > 80, `Expected >80 saved days, got ${cmp.saved_days}`);
  assert.ok(cmp.speedup_factor >= 5.0, `Expected >=5x speedup, got ${cmp.speedup_factor}`);
  console.log(`   Replay stats: paper=${cmp.total_paper_days}d -> assisted=${cmp.total_assisted_days}d (saved ${cmp.saved_days}d, ${cmp.speedup_factor}x)`);
});

console.log(`V59_IA_AND_TIME_MACHINE_TEST_OK ${passed}/${passed}`);
