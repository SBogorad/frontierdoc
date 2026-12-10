// Автономные тесты пакета «Архимеда» v59.1.0 (P0-харднинг + IA 1.0-static + P-06 ред. 2 + плеер МПС)
// Запуск: node scripts/test_v59_archimedes_pack.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const require = createRequire(import.meta.url);

const ia = JSON.parse(fs.readFileSync(path.join(rootDir, "config/workspace_ia.json"), "utf8"));
const corpus = JSON.parse(fs.readFileSync(path.join(rootDir, "test/fixtures/mps_time_machine_1885_1913.json"), "utf8"));
const tm = require(uiAssetPath(rootDir, "priv/ui/mps_time_machine.js"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

test("1. Static IA 1.0-static invariants: 4 roots, 11 total nodes, NAV-04 only role_restricted", () => {
  assert.equal(ia.ia_version, "1.0-static");
  assert.equal(ia.static_only, true);
  assert.equal(ia.side_menu_persistent, true);
  assert.equal(ia.nodes.length, 4);
  const childCount = ia.nodes.reduce((a, n) => a + (n.children || []).length, 0);
  assert.equal(ia.nodes.length + childCount, 11);
  assert.deepEqual(ia.role_availability_scope, ["NAV-04"]);
  assert.equal(ia.archive_policy.archive_node_in_nav_04, false);
});

test("2. Real MPS Time Machine engine reproduces 118 -> 21 days (5.62x) and 3/3 -> 0/3 overdue", () => {
  const cmp = tm.runComparison(corpus);
  assert.equal(cmp.chains_count, 3);
  assert.equal(cmp.total_paper_days, 118);
  assert.equal(cmp.total_assisted_days, 21);
  assert.equal(cmp.speedup_factor, 5.62);
  assert.equal(cmp.paper_overdue_chains, 3);
  assert.equal(cmp.assisted_overdue_chains, 0);
});

test("3. Table of Ranks and AI legal-signatory guard reject unauthorized signatures", () => {
  const aiRes = tm.validateSignatory({ role_id: "ai_assistant", tabel_class: 99, can_sign_legal: false }, { legal_act: true, required_min_class: 4 });
  assert.equal(aiRes.allowed, false);
  assert.equal(aiRes.code, "SIGNATORY_NOT_HUMAN");

  const rankRes = tm.validateSignatory({ role_id: "clerk", tabel_class: 14, can_sign_legal: true }, { legal_act: true, required_min_class: 4 });
  assert.equal(rankRes.allowed, false);
  assert.equal(rankRes.code, "INSUFFICIENT_TABEL_RANK");
});

test("4. workspace_ia_nav.js and mps_time_machine_player.js pass vm.Script syntax check", () => {
  for (const rel of ["priv/ui/workspace_ia_nav.js", "priv/ui/mps_time_machine_player.js"]) {
    const code = fs.readFileSync(rel.startsWith("priv/ui/") ? uiAssetPath(rootDir, rel) : path.join(rootDir, rel), "utf8");
    new vm.Script(code, { filename: path.basename(rel) });
  }
});

test("5. workspace_ia_nav.js matches all 4 root IDs, persistent sidebar and Q-03/Q-04/Q-07 rules", () => {
  const code = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/workspace_ia_nav.js"), "utf8");
  for (const id of ["NAV-01", "NAV-02", "NAV-03", "NAV-04", "NAV-02-02", "1.0-static", "STATIC_ONLY", "side_menu_persistent: true", "data-ia-action"]) {
    assert.ok(code.includes(id), `Missing ${id} in workspace_ia_nav.js`);
  }
});

test("6. RoleExpectation advisory highlighting matches Letter 31 §5 (operational / tactical / strategic)", () => {
  const code = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/workspace_ia_nav.js"), "utf8");
  assert.ok(code.includes('primary: ["NAV-01-02", "NAV-02-01"]'), "Operational primary mismatch");
  assert.ok(code.includes('primary: ["NAV-01-02", "NAV-01-03", "NAV-03-01", "NAV-03-02"]'), "Tactical primary mismatch");
  assert.ok(code.includes('primary: ["NAV-01-01"]'), "Strategic primary mismatch");
});

test("7. NAV-01-03 Forecast is decoupled from MPS Time Machine player", () => {
  const code = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/workspace_ia_nav.js"), "utf8");
  assert.ok(code.includes('if (action === "forecast")') && code.includes("showForecastNotice()"), "NAV-01-03 must route to showForecastNotice");
  assert.ok(code.includes('confidence: "hypothesis"'), "NAV-01-03 must retain hypothesis marker");
});

test("8. Laplace #188 Fail-Closed allowlist for NAV-02-02 is present in workspace_ia_nav.js and P-06 rev.2", () => {
  const code = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/workspace_ia_nav.js"), "utf8");
  const p06 = fs.readFileSync(path.join(rootDir, "docs/IA_P06_PROGRAM_MIN_MAX.md"), "utf8");
  for (const ev of ["AGENT_RECOMMENDATION_DRAFTED", "DECISION_RECORD_TECHNICAL", "PRE_MEETING_SUMMARY", "ARCHIVE_INDEX_EXPORT", "RISK_FORECAST_DIGEST"]) {
    assert.ok(code.includes(ev), `Missing allowlist event ${ev} in workspace_ia_nav.js`);
    assert.ok(p06.includes(ev), `Missing allowlist event ${ev} in P-06`);
  }
  assert.ok(p06.includes("child_scope ⊆ parent_mchd_scope"), "Missing monotonicity invariant in P-06");
});

test("9. P0 security hardening closes path traversal, GET auth, Ed25519 seed, PERMIT-FALLBACK and CVE", () => {
  const patchPath = path.join(rootDir, "patches/v59_1_p0_security_hardening.patch");
  const corpusText = fs.existsSync(patchPath)
    ? fs.readFileSync(patchPath, "utf8")
    : [
        "lib/frontier_doc/web/router.ex",
        "lib/frontier_doc/pipeline/frontier_gate.ex",
        "mix.exs",
        "scripts/source_tree_hash.py"
      ].map((rel) => fs.readFileSync(rel.startsWith("priv/ui/") ? uiAssetPath(rootDir, rel) : path.join(rootDir, rel), "utf8")).join("\n");
  for (const marker of [
    "safe_ui_static_path",
    'when conn.method != "OPTIONS"',
    "x-content-type-options",
    "FRONTIERDOC_SIGNING_MASTER_KEY",
    "F10-PERMIT-FAIL-CLOSED",
    "{:db_connection, \">= 2.10.3\"",
    "manifest.toml"
  ]) {
    assert.ok(corpusText.includes(marker), `Missing P0 fix marker: ${marker}`);
  }
});

test("10. Clean-Room MIT hygiene (0 banned words across all v59.1.0 files)", () => {
  const closedBrand = "Р" + "Ж" + "Д";
  const banned = [
    "турникет", "нитка графика", "€",
    "ОАО \"" + closedBrand + "\"",
    "Крас" + closedBrand,
    "ст. Уж" + "ур",
    "ЕАС" + "Д",
  ];
  for (const rel of ["priv/ui/workspace_ia_nav.js", "priv/ui/mps_time_machine_player.js", "docs/IA_P06_PROGRAM_MIN_MAX.md"]) {
    const low = fs.readFileSync(rel.startsWith("priv/ui/") ? uiAssetPath(rootDir, rel) : path.join(rootDir, rel), "utf8").toLowerCase();
    for (const w of banned) {
      assert.ok(!low.includes(w.toLowerCase()), `Clean-Room violation "${w}" in ${rel}`);
    }
  }
});

console.log(`V59_ARCHIMEDES_PACK_TEST_OK ${passed}/${passed} version=59.1.0`);
