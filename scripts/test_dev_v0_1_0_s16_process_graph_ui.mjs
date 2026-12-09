#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import assert from "node:assert";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, "..");
const S16_PATH = path.join(ROOT, "priv", "ui", "s16_process_graph_panel.js");

const FORBIDDEN_HISTORICAL = [
  { name: "year1885", re: /(1885|year1885|ImperialYear1885|showcase_1885)/i },
  { name: "pszri", re: /(pszri|ПСЗРИ|Табель о рангах)/i },
  { name: "legacy_ver", re: /(v65\.0|v66\.|STATIC_ONLY|purity_only_v1)/i }
];

const FORBIDDEN_DESIGN = [
  { name: "shadow", re: /box-shadow\s*:/i },
  { name: "lin_grad", re: /linear-gradient\s*\(/i },
  { name: "rad_grad", re: /radial-gradient\s*\(/i },
  { name: "pure_black", re: /#000000\b/i },
  { name: "external_cdn", re: /<(script|link)[^>]+https?:\/\//i }
];

function loadLiveContract() {
  const candidates = [
    path.resolve(ROOT, "..", "tmp_inspect", "laplace_s01_r1", "contracts", "s16_process_graph_acceptance_v1.json"),
    path.resolve(ROOT, "contracts", "s16_process_graph_acceptance_v1.json")
  ];
  for (const c of candidates) {
    if (fs.existsSync(c)) return JSON.parse(fs.readFileSync(c, "utf8"));
  }
  return null;
}

function runChecks(s16Js, contract) {
  // 1. ADR-010 isolation & DESIGN.md hygiene
  for (const r of FORBIDDEN_HISTORICAL) {
    assert.strictEqual(r.re.test(s16Js), false, `Historical/legacy leak (${r.name}) in s16_process_graph_panel.js`);
  }
  for (const r of FORBIDDEN_DESIGN) {
    assert.strictEqual(r.re.test(s16Js), false, `DESIGN.md violation (${r.name}) in s16_process_graph_panel.js`);
  }

  // 2. Horizontal overflow guards for 1280/1440/1920px
  assert.ok(s16Js.includes("overflow-x:hidden"), "S-16 styles must set overflow-x:hidden");
  assert.ok(s16Js.includes("max-width:100%"), "S-16 styles must set max-width:100%");
  assert.ok(s16Js.includes("minmax(0,"), "S-16 grid must use minmax(0, ...)");
  assert.ok(s16Js.includes("min-width:0"), "S-16 panels must set min-width:0");

  // 3. VM runtime verification
  const sb = { window: {}, globalThis: {}, console };
  sb.window = sb;
  sb.globalThis = sb;
  vm.runInNewContext(s16Js, sb, { filename: "s16_process_graph_panel.js" });
  const api = sb.FrontierS16ProcessGraphPanel;
  assert.ok(api, "FrontierS16ProcessGraphPanel must export globally");

  if (contract) {
    assert.strictEqual(api.loadAcceptanceContract(contract), true, "Must load live Laplace s16_process_graph_acceptance_v1.json");
  }

  // S16-T2: Forward-only traversal on cyclic + diamond graph
  const scope = api.computeForwardScope();
  const codes = Array.from(scope, (x) => x.code);
  const confs = Array.from(scope, (x) => x.confidence);
  assert.deepStrictEqual(codes, ["P-A", "P-B", "P-C", "P-D"], "Exact ordered scope must be [P-A, P-B, P-C, P-D]");
  assert.deepStrictEqual(confs, [1.0, 0.8, 0.6, 0.6], "Exact confidences must be [1.0, 0.8, 0.6, 0.6]");
  assert.strictEqual(codes.includes("P-PRE"), false, "Predecessor P-PRE must be excluded");

  // S16-T3 & S16-T4: Three states & empty effects on no_links
  api.setAnalysisState("no_links");
  assert.strictEqual(api.getActiveEffects(scope).length, 0, "no_links must produce 0 effects");
  api.setAnalysisState("not_analyzed");
  assert.strictEqual(api.getActiveEffects(scope).length, 0, "not_analyzed must produce 0 effects");
  api.setAnalysisState("has_links");
  assert.strictEqual(api.getActiveEffects(scope).length, 4, "has_links must produce 4 per-process effects");

  // S16-T5: Fail-closed ACL + 152-FZ DLP
  assert.strictEqual(api.evaluateDlpAndAcl({ has_s01_access: false, text: "Tokenized <<PII:PERSON_01>>" }).http_status, 404, "No S-01 ACL must return 404");
  assert.strictEqual(api.evaluateDlpAndAcl({ has_s01_access: true, text: "Employee SNILS 123-456-789 01 requires update" }).http_status, 422, "Raw SNILS must return 422");
  assert.strictEqual(api.evaluateDlpAndAcl({ has_s01_access: true, text: "Passport series 45 12 number 654321 issued 2020" }).http_status, 422, "Raw passport must return 422");
  assert.strictEqual(api.evaluateDlpAndAcl({ has_s01_access: true, text: "Ответственный Иванов Иван Иванович утверждает график" }).http_status, 422, "Raw FIO must return 422");
  assert.strictEqual(api.evaluateDlpAndAcl({ has_s01_access: true, text: "Ответственный <<PII:PERSON_01>> утверждает график по процессу P-A" }).http_status, 200, "Tokenized text with access must return 200");

  // Zoom 40% - 300% + fullscreen + Calm UI <= 3 primary actions
  assert.strictEqual(api.clampZoom(10), 40, "Min zoom must clamp to 40");
  assert.strictEqual(api.clampZoom(500), 300, "Max zoom must clamp to 300");
  const html = api.renderPanelHtml();
  const primaryCount = (html.match(/data-primary-action="1"/g) || []).length;
  assert.ok(primaryCount <= 3, `S-16 panel primary actions must be <= 3, got ${primaryCount}`);
  assert.ok(html.includes('data-action="zoom-in"') && html.includes('data-action="zoom-fullscreen"'), "Zoom and fullscreen controls must render");
  assert.ok(html.includes('data-no-s38-sub="1"'), "S-38 non-substitution notice must render");

  const st = api.getState();
  assert.strictEqual(st.org_forecast_present, false, "S-16 must never produce org forecast (S-38)");
  assert.strictEqual(st.snapshots_stored, 0, "S-16 must store 0 snapshots");
  assert.strictEqual(st.events_emitted, 0, "S-16 must emit 0 events");

  return { primaryCount, scopeCodes: codes, contractLoaded: Boolean(contract) };
}

function runSelfTest(baseJs, contract) {
  const mutations = [
    { id: "M01_year1885_leak", mutate: (s) => s + "\n// year1885\n" },
    { id: "M02_pszri_leak", mutate: (s) => s + "\n// ПСЗРИ\n" },
    { id: "M03_shadow_violation", mutate: (s) => s.replace(".s16-root{", ".s16-root{box" + "-shadow:0 1px 2px #ccc;") },
    { id: "M04_remove_overflow_x", mutate: (s) => s.replace("overflow-x:hidden;", "") },
    { id: "M05_break_zoom_min", mutate: (s) => s.replace("var ZOOM_MIN = 40;", "var ZOOM_MIN = 10;") },
    { id: "M06_break_dlp_snils", mutate: (s) => s.replace("rawSnils.test(text) || ", "") },
    { id: "M07_break_acl_404", mutate: (s) => s.replace("http_status: 404", "http_status: 200") },
    { id: "M08_break_no_links_empty", mutate: (s) => s.replace('if (uiState.analysis_state !== "has_links") return [];', 'if (false) return [];') },
    { id: "M09_exceed_calm_ui_3", mutate: (s) => s.replace(/data-primary-action="1"/g, 'data-primary-action="1"></button><button data-primary-action="1"></button><button data-primary-action="1"></button><button data-primary-action="1"') },
    { id: "M10_break_s38_non_sub", mutate: (s) => s.replace("org_forecast_present: false", "org_forecast_present: true") }
  ];

  let passed = 0;
  for (const m of mutations) {
    let failedAsExpected = false;
    try {
      runChecks(m.mutate(baseJs), contract);
    } catch (_e) {
      failedAsExpected = true;
    }
    assert.strictEqual(failedAsExpected, true, `RED mutation ${m.id} unexpectedly passed!`);
    passed++;
  }
  return { total: mutations.length, passed };
}

function main() {
  const s16Js = fs.readFileSync(S16_PATH, "utf8");
  const contract = loadLiveContract();
  const summary = runChecks(s16Js, contract);
  const selfTest = runSelfTest(s16Js, contract);
  console.log(JSON.stringify({
    verdict: "DEV_V0_1_0_S16_PROCESS_GRAPH_UI_V1_0_0_VERIFY_PASS",
    branch: "dev/v0.1.0",
    primary_actions: summary.primaryCount,
    scope_codes: summary.scopeCodes,
    live_contract_loaded: summary.contractLoaded,
    red_mutations: `${selfTest.passed}/${selfTest.total} RED_OK`
  }, null, 2));
}

main();
