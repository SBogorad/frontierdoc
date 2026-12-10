#!/usr/bin/env node
/**
 * FrontierDoc v64.0.0 — Automated verification suite for Archimedes package («Живая история МПС в графе»):
 * - priv/ui/imperial_showcase_texts_v64.json (<= 400 KB, 27 decrees, Charter 1885 #3055, <= 1917, URN format, 0 PII)
 * - priv/ui/mps_graph_topology_v64.json (128 vertices / 374 edges / cycle edges / 27 showcase decrees)
 * - priv/ui/mps_living_history_v64.js (SVG process_graph + decree_graph + era filter + Charter 1885 highlight +
 *   route_studio_zoom.js attachZoomController + reader modern/verbatim toggle + D.A.R.E. card + 1-click Monte Carlo launch)
 * - Clean-Room / STATIC_ONLY / zero FAB / zero Layer I touches / MutationObserver loop guard (Zed #332).
 */
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = process.argv[2] ? path.resolve(process.argv[2]) : process.cwd();
let passed = 0;

function test(name, fn) {
  fn();
  passed += 1;
  console.log(`  [OK] ${name}`);
}

console.log("Running FrontierDoc v64.0.0 Archimedes Living History suite on:", ROOT);

const showcasePath = uiAssetPath(ROOT, "priv/ui/imperial_showcase_texts_v64.json");
const topoPath = uiAssetPath(ROOT, "priv/ui/mps_graph_topology_v64.json");
const uiPath = uiAssetPath(ROOT, "priv/ui/mps_living_history_v64.js");

const showcase = JSON.parse(fs.readFileSync(showcasePath, "utf8"));
const topology = JSON.parse(fs.readFileSync(topoPath, "utf8"));
const uiCode = fs.readFileSync(uiPath, "utf8");

test("1. priv/ui/imperial_showcase_texts_v64.json obeys <=400 KB, <=1917, URN format & 0 PII", () => {
  const bytes = fs.statSync(showcasePath).size;
  assert.ok(bytes <= 400_000, `Showcase JSON exceeds 400 KB: ${bytes}`);
  assert.ok(Array.isArray(showcase.documents) && showcase.documents.length >= 25);
  assert.ok(showcase.documents.some((d) => Number(d.pszri_number) === 3055), "Charter 1885 #3055 missing");
  const phoneRe = /(?<!\d)(?:\+7|8)[\s\-]?\(?\d{3}\)?[\s\-]?\d{3}[\s\-]?\d{2}[\s\-]?\d{2}(?!\d)/;
  for (const d of showcase.documents) {
    const yr = Number(String(d.approval_date || "1885").slice(0, 4));
    assert.ok(yr <= 1917, `Post-1917 document found: ${d.pszri_number} (${yr})`);
    assert.ok(String(d.source_ref || "").startsWith("urn:pszri:"), `Invalid URN on ${d.pszri_number}`);
    assert.ok(d.text_modern_orthography && d.text_verbatim, `Missing dual text on ${d.pszri_number}`);
    assert.ok(!phoneRe.test(d.text_modern_orthography), `PII phone hit in ${d.pszri_number}`);
  }
});

test("2. priv/ui/mps_graph_topology_v64.json has 128 process vertices, 374 edges, cycles & Charter 1885", () => {
  assert.equal(topology.schema_version, "mps_graph_topology_v64");
  assert.equal(topology.stats.process_vertices, 128);
  assert.equal(topology.stats.process_edges, 374);
  assert.ok(topology.stats.process_cycle_edges > 0, "Expected cycle edges to be marked");
  assert.equal(topology.stats.crossref_corpus_edges_total, 483);
  assert.ok(topology.decree_graph.nodes.some((n) => n.pszri_number === 3055 && n.is_charter_1885));
});

test("3. SVG process_graph & decree_graph rendering + era filters + Charter 1885 gold highlight", () => {
  const sandbox = { window: {} };
  vm.runInNewContext(uiCode, sandbox);
  const api = sandbox.window.FrontierMpsLivingHistory;
  assert.equal(api.version, fs.readFileSync(path.join(ROOT, "VERSION"), "utf8").trim(), "api.version must follow VERSION");
  api.setShowcaseData(showcase);
  api.setTopologyData(topology);

  const procSvg = api.buildProcessGraphSvg(topology, null);
  assert.ok(procSvg.includes('id="fd-lh-svg"') && procSvg.includes('class="studio-svg lh-svg"'));
  assert.ok(procSvg.includes("lh-cycle"), "Cycle edges must be highlighted in process_graph SVG");

  const decSvgAll = api.buildDecreeGraphSvg(topology, "ALL", 3055);
  assert.ok(decSvgAll.includes("lh-charter-1885") && decSvgAll.includes("№3055"));

  const decSvgLate = api.buildDecreeGraphSvg(topology, "1902-1913", 3055);
  assert.ok(decSvgLate.includes("№3055"), "Charter 1885 anchor stays visible in 1902-1913 filter");
  assert.ok(decSvgLate.length <= decSvgAll.length, "Era filter must narrow decree nodes");
});

test("4. Built-in reader switches modern/verbatim orthography & renders D.A.R.E. card", () => {
  const sandbox = { window: {} };
  vm.runInNewContext(uiCode, sandbox);
  const api = sandbox.window.FrontierMpsLivingHistory;
  api.setShowcaseData(showcase);
  api.setTopologyData(topology);

  api.state.orthography = "modern";
  const htmlModern = api.renderPanelHtml();
  assert.ok(htmlModern.includes("Современная орфография") && htmlModern.includes("Подлинник"));
  assert.ok(htmlModern.includes("Разбор D.A.R.E.") && htmlModern.includes("fd-lh-launch-mc"));

  api.state.orthography = "verbatim";
  const htmlVerb = api.renderPanelHtml();
  assert.notEqual(htmlModern, htmlVerb, "Orthography switch must change rendered text");
});

test("5. 1-click Monte Carlo launch resolves calibrated v62 profile and calls FrontierRouteStudio.applyMcProfile", () => {
  let calledWith = null;
  let closedMps = false;
  const sandbox = {
    window: {
      FrontierMpsPlayer: { close: () => { closedMps = true; } },
      FrontierRouteStudio: { applyMcProfile: (id, mode) => { calledWith = { id, mode }; } }
    },
    document: {
      readyState: "loading",
      addEventListener: () => {},
      querySelectorAll: () => [{ textContent: "Маршруты и Монте-Карло", click: () => {} }]
    },
    setTimeout
  };
  vm.runInNewContext(uiCode, sandbox);
  const api = sandbox.window.FrontierMpsLivingHistory;
  const charterProfile = api.resolveProfileForDecree(showcase.documents.find((d) => d.pszri_number === 3055));
  assert.equal(charterProfile, "charter");

  api.launchMonteCarloForDecree(charterProfile);
  assert.equal(closedMps, true, "Must close MPS modal before jumping to Route Studio");
  assert.deepEqual(calledWith, { id: "charter", mode: "assisted" });
});

test("6. Uses FrontierRouteZoom.attachZoomController, safe MutationObserver guard, 0 FAB, 0 banned terms", () => {
  assert.ok(uiCode.includes("FrontierRouteZoom.attachZoomController"), "Must integrate route_studio_zoom.js");
  assert.ok(uiCode.includes('if (box.querySelector("#fd-lh-slot")) return;'), "Must guard MutationObserver against DOM loop");
  const lower = uiCode.toLowerCase();
  assert.ok(!lower.includes("fab-btn") && !lower.includes("position:fixed"), "Must remain STATIC_ONLY without FAB");
  assert.ok(!lower.includes("турникет") && !lower.includes("нитка графика"), "Clean-Room banned terms check");
});

console.log(`V64_LIVING_HISTORY_PACK_TEST_OK ${passed}/${passed}`);
