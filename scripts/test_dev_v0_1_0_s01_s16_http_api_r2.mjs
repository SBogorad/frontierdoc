#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import assert from "node:assert";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, "..");

const PATHS = {
  tokensCss: path.join(ROOT, "priv", "ui", "tokens.css"),
  appHtml: path.join(ROOT, "priv", "ui", "app.html"),
  appCoreJs: path.join(ROOT, "priv", "ui", "app_core.js"),
  s01Js: path.join(ROOT, "priv", "ui", "s01_document_card_preview.js"),
  s16Js: path.join(ROOT, "priv", "ui", "s16_process_graph_panel.js"),
  swJs: path.join(ROOT, "priv", "ui", "sw.js")
};

const FORBIDDEN_ENTERPRISE = [
  { name: "v65.0", re: /v65\.0/i },
  { name: "v66.", re: /v66\./i },
  { name: "STATIC_ONLY", re: /STATIC_ONLY/i },
  { name: "purity_only_v1", re: /purity_only_v1/i },
  { name: "correspondence_by_rank_v64_3", re: /correspondence_by_rank_v64_3/i },
  { name: "BPMN_INVALID", re: /BPMN\s+INVALID/i },
  { name: "INBOX_STATUS_401", re: /INBOX_STATUS_401/i },
  { name: "year1885", re: /(1885|year1885|ImperialYear1885|showcase_1885)/i },
  { name: "pszri", re: /(pszri|ПСЗРИ|Табель о рангах)/i }
];

const FORBIDDEN_DESIGN = [
  { name: "shadow", re: /box-shadow\s*:/i },
  { name: "lin_grad", re: /linear-gradient\s*\(/i },
  { name: "rad_grad", re: /radial-gradient\s*\(/i },
  { name: "pure_black", re: /#000000\b/i },
  { name: "external_cdn", re: /<(script|link)[^>]+https?:\/\//i }
];

function loadHttpContract() {
  const candidates = [
    path.resolve(ROOT, "..", "tmp_inspect", "laplace_http_api_r1", "contracts", "s01_s16_http_api_contract_v1.json"),
    path.resolve(ROOT, "contracts", "s01_s16_http_api_contract_v1.json")
  ];
  for (const p of candidates) {
    if (fs.existsSync(p)) return JSON.parse(fs.readFileSync(p, "utf8"));
  }
  return null;
}

function runChecks(files, httpContract) {
  // 1. Cleanliness & DESIGN.md hygiene across ALL 6 enterprise priv/ui/ files
  for (const [label, content] of Object.entries(files)) {
    for (const rule of FORBIDDEN_ENTERPRISE) {
      assert.strictEqual(rule.re.test(content), false, `Forbidden token ${rule.name} in ${label}`);
    }
    for (const rule of FORBIDDEN_DESIGN) {
      assert.strictEqual(rule.re.test(content), false, `DESIGN.md violation (${rule.name}) in ${label}`);
    }
  }

  // 2. Human Gate present in clean /app DOM on real S-01 fields + Calm UI <= 3 + horizontal overflow guards
  assert.ok(files.appHtml.includes('id="fd-human-gate"') && files.appHtml.includes('data-human-gate="1"'), "app.html must render #fd-human-gate [data-human-gate=1]");
  assert.ok(files.appHtml.includes('data-hg-field="signed_by_human_mchd_003"'), "Human Gate must bind real S-01 field signed_by_human_mchd_003");
  assert.ok(files.appHtml.includes('data-hg-field="agent_processing_allowed"'), "Human Gate must bind real S-01 field agent_processing_allowed");
  assert.ok(files.appHtml.includes("МЧД 003") && files.appHtml.includes("63-ФЗ"), "Human Gate must state 63-FZ / MCHD 003 legal frame");
  const appPrimary = (files.appHtml.match(/data-primary-action="1"/g) || []).length;
  assert.ok(appPrimary <= 3, `app.html primary actions must be <= 3, got ${appPrimary}`);
  assert.ok(files.tokensCss.includes("overflow-x: hidden") && files.appHtml.includes("minmax(0,"), "Horizontal overflow guards required");

  // 3. S-01 r2 1-to-1 verification against contracts/s01_s16_http_api_contract_v1.json
  const sbS01 = { window: {}, globalThis: {}, console };
  sbS01.window = sbS01;
  sbS01.globalThis = sbS01;
  vm.runInNewContext(files.s01Js, sbS01, { filename: "s01_document_card_preview.js" });
  const s01 = sbS01.FrontierS01DocumentCardPreview;
  assert.ok(s01 && s01.endpoints && s01.parseApiEnvelope && s01.hydrateFromApiResponse, "S-01 r2 API bindings missing");
  assert.strictEqual(Object.keys(s01.endpoints).length, 11, "S-01 must register all 11 /api/s01/* endpoints (S01-EP-01..11)");
  for (let i = 1; i <= 11; i++) {
    const epId = `S01-EP-${String(i).padStart(2, "0")}`;
    assert.ok(s01.endpoints[epId], `S-01 missing endpoint ${epId}`);
  }
  assert.strictEqual(s01.errorCodes.ONLY_EDITOR_CAN_DISCARD_BRANCH, 403, "S-01 must map ONLY_EDITOR_CAN_DISCARD_BRANCH -> 403");
  assert.strictEqual(Array.from(s01.companionEndpoints || []).length, 2, "S-01 must register 2 companion endpoints (agent-text, read-log)");

  if (httpContract) {
    for (const ep of httpContract.s01_document_registry.endpoints) {
      const reg = s01.endpoints[ep.id];
      assert.ok(reg, `S-01 missing endpoint ${ep.id}`);
      assert.strictEqual(reg.method, ep.method, `S-01 method mismatch on ${ep.id}`);
      assert.strictEqual(reg.path, ep.path, `S-01 path mismatch on ${ep.id}`);
    }
    for (const ec of httpContract.s01_document_registry.error_codes) {
      assert.ok(s01.errorCodes[ec.code], `S-01 missing canonical error code ${ec.code}`);
      assert.strictEqual(s01.errorCodes[ec.code], ec.http_status, `S-01 status mismatch for ${ec.code}`);
    }
  }

  // Test S-01 envelope parsing (success + error with state_unchanged) + ONLY_EDITOR_CAN_DISCARD_BRANCH
  const s01EnvOk = s01.hydrateFromApiResponse({
    ok: true,
    schema_version: "s01_s16_http_api_contract_v1",
    audit_id: "aud-1",
    data: {
      doc_id: "DOC-S01-2026-0099",
      version: 4,
      status: "archived",
      signed_by_human_mchd_003: true,
      agent_processing_allowed: false,
      metadata_visible: true,
      route_visible: true,
      content_visible: false,
      content_redacted_reason: "MANDATE_REQUIRED"
    }
  });
  assert.strictEqual(s01EnvOk.ok, true, "S-01 must hydrate {ok, schema_version, data, audit_id} envelope");
  assert.strictEqual(s01.getState().doc.doc_id, "DOC-S01-2026-0099");
  assert.strictEqual(s01.getState().doc.signed_by_human_mchd_003, true);
  assert.strictEqual(s01.getState().doc.content_redacted_reason, "MANDATE_REQUIRED");

  const s01EnvErr = s01.parseApiEnvelope({
    ok: false,
    schema_version: "s01_s16_http_api_contract_v1",
    error: { code: "ONLY_EDITOR_CAN_DISCARD_BRANCH", http_status: 403, message: "Forbidden", state_unchanged: true }
  });
  assert.strictEqual(s01EnvErr.ok, false);
  assert.strictEqual(s01EnvErr.error.code, "ONLY_EDITOR_CAN_DISCARD_BRANCH");
  assert.strictEqual(s01EnvErr.error.state_unchanged, true);
  const s01Hdrs = s01.buildRequestHeaders("tok-1", "idem-1");
  assert.strictEqual(s01Hdrs.Authorization, "Bearer tok-1");
  assert.strictEqual(s01Hdrs["X-Idempotency-Key"], "idem-1");

  const s01Html = s01.renderPanelHtml();
  const s01Primary = (s01Html.match(/data-primary-action="1"/g) || []).length;
  assert.ok(s01Primary <= 3, `S-01 primary actions must be <= 3, got ${s01Primary}`);

  // 4. S-16 r2 1-to-1 verification against contracts/s01_s16_http_api_contract_v1.json
  const sbS16 = { window: {}, globalThis: {}, console };
  sbS16.window = sbS16;
  sbS16.globalThis = sbS16;
  vm.runInNewContext(files.s16Js, sbS16, { filename: "s16_process_graph_panel.js" });
  const s16 = sbS16.FrontierS16ProcessGraphPanel;
  assert.ok(s16 && s16.endpoints && s16.parseApiEnvelope && s16.hydrateAnalyzeResponse, "S-16 r2 API bindings missing");
  assert.strictEqual(Object.keys(s16.endpoints).length, 4, "S-16 must register all 4 /api/s16/* endpoints (S16-EP-01..04)");
  for (let i = 1; i <= 4; i++) {
    const epId = `S16-EP-${String(i).padStart(2, "0")}`;
    assert.ok(s16.endpoints[epId], `S-16 missing endpoint ${epId}`);
  }

  if (httpContract) {
    for (const ep of httpContract.s16_process_graph.endpoints) {
      const reg = s16.endpoints[ep.id];
      assert.ok(reg, `S-16 missing endpoint ${ep.id}`);
      assert.strictEqual(reg.method, ep.method, `S-16 method mismatch on ${ep.id}`);
      assert.strictEqual(reg.path, ep.path, `S-16 path mismatch on ${ep.id}`);
    }
    for (const ec of httpContract.s16_process_graph.error_codes) {
      assert.ok(s16.errorCodes[ec.code], `S-16 missing canonical error code ${ec.code}`);
      assert.strictEqual(s16.errorCodes[ec.code], ec.http_status, `S-16 status mismatch for ${ec.code}`);
    }
  }

  // Test S-16 envelope hydration + INVALID_STAGE (422) + AGENT_PROCESSING_FORBIDDEN (403)
  assert.strictEqual(s16.evaluateStage("bad_stage").http_status, 422);
  assert.strictEqual(s16.evaluateStage("bad_stage").error_code, "INVALID_STAGE");
  assert.strictEqual(s16.evaluateDlpAndAcl({ has_s01_access: true, agent_processing_allowed: false, text: "ok" }).http_status, 403);

  const s16EnvOk = s16.hydrateAnalyzeResponse({
    ok: true,
    schema_version: "s01_s16_http_api_contract_v1",
    audit_id: "aud-s16-1",
    data: {
      state: "has_links",
      scope: [
        { code: "P-A", confidence: 1.0, source: "seed", path_codes: ["P-A"] },
        { code: "P-B", confidence: 0.8, source: "forward", path_codes: ["P-A", "P-B"] }
      ],
      effects: [
        { code: "P-A", effect_text: "Effect A" },
        { code: "P-B", effect_text: "Effect B" }
      ],
      snapshot_stored: false,
      events_emitted: 0,
      org_forecast_present: false,
      audit: {
        actor: "actor:planner_03",
        ts: "2026-12-09T09:00:00Z",
        doc_id: "DOC-S01-2026-0099",
        stage: "s38_forecast",
        graph_state_sha256: "9415c5495da7",
        result_state: "has_links",
        result_sha256: "f00dbeef"
      }
    }
  });
  assert.strictEqual(s16EnvOk.ok, true, "S-16 must hydrate /api/s16/analyze envelope");
  assert.strictEqual(s16.getState().org_forecast_present, false);
  assert.strictEqual(s16.getState().snapshots_stored, 0);
  assert.strictEqual(s16.getState().events_emitted, 0);

  const s16Html = s16.renderPanelHtml();
  const s16Primary = (s16Html.match(/data-primary-action="1"/g) || []).length;
  assert.ok(s16Primary <= 3, `S-16 primary actions must be <= 3, got ${s16Primary}`);

  // 5. app_core.js envelope & Human Gate contract check
  const sbCore = { window: {}, globalThis: {}, console };
  sbCore.window = sbCore;
  sbCore.globalThis = sbCore;
  vm.runInNewContext(files.appCoreJs, sbCore, { filename: "app_core.js" });
  assert.strictEqual(sbCore.FrontierAppCore.parseApiEnvelope({ ok: false, schema_version: "v1", error: { code: "REGISTRATION_REQUIRES_HUMAN_SIGNATURE", http_status: 422, state_unchanged: true } }).error.code, "REGISTRATION_REQUIRES_HUMAN_SIGNATURE");
  assert.strictEqual(typeof sbCore.FrontierAppCore.sanitizeServiceMarkers, "function", "app_core.js r2.1 must export sanitizeServiceMarkers");
  const mkNode = (txt) => ({
    tagName: "SPAN",
    children: [],
    textContent: txt,
    className: "fd-badge",
    hidden: false,
    attrs: {},
    style: {},
    setAttribute(k, v) { this.attrs[k] = v; }
  });
  const n401 = mkNode("Ошибка inbox: INBOX_STATUS_401");
  const nStatic = mkNode("Статический режим (STATIC_ONLY)");
  const nNormal = mkNode("Входящие сообщения (2)");
  const mockRoot = { querySelectorAll: () => [n401, nStatic, nNormal] };
  const sanRes = sbCore.FrontierAppCore.sanitizeServiceMarkers(mockRoot);
  assert.strictEqual(sanRes.hidden, 2, "sanitizeServiceMarkers must hide both INBOX_STATUS_401 and STATIC_ONLY markers");
  assert.strictEqual(n401.hidden, true, "INBOX_STATUS_401 node must be hidden");
  assert.strictEqual(n401.style.display, "none", "INBOX_STATUS_401 node must have display:none");
  assert.strictEqual(n401.textContent, "", "INBOX_STATUS_401 node text must be cleared");
  assert.strictEqual(nStatic.hidden, true, "STATIC_ONLY node must be hidden");
  assert.strictEqual(nStatic.style.display, "none", "STATIC_ONLY node must have display:none");
  assert.strictEqual(nStatic.textContent, "", "STATIC_ONLY node text must be cleared");
  assert.strictEqual(nNormal.hidden, false, "Normal UI node must remain visible");
  assert.ok(files.appHtml.includes(".fd-service-marker-hidden"), "app.html must define .fd-service-marker-hidden");

  return { appPrimary, s01Primary, s16Primary, httpContractLoaded: Boolean(httpContract) };
}

function runSelfTest(baseFiles, httpContract) {
  const mutations = [
    { id: "M01_remove_human_gate_dom", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace('data-human-gate="1"', 'data-other="1"') }) },
    { id: "M02_remove_hg_signed_field", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace('signed_by_human_mchd_003', 'removed_field') }) },
    { id: "M03_app_exceed_calm_ui_3", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace("</body>", '<button data-primary-action="1">X</button></body>') }) },
    { id: "M04_app_year1885_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml + "\n<!-- year1885 -->\n" }) },
    { id: "M05_app_v65_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml + "\n<!-- v65.0 -->\n" }) },
    { id: "M06_s01_drop_endpoint_ep11", mutate: (f) => ({ ...f, s01Js: f.s01Js.replace('"S01-EP-11":', '"S01-EP-BROKEN":') }) },
    { id: "M07_s01_wrong_error_code", mutate: (f) => ({ ...f, s01Js: f.s01Js.replace(/ONLY_EDITOR_CAN_DISCARD_BRANCH/g, "EDITOR_ONLY_DISCARD") }) },
    { id: "M08_s01_break_idempotency_hdr", mutate: (f) => ({ ...f, s01Js: f.s01Js.replace("X-Idempotency-Key", "X-Broken-Key") }) },
    { id: "M09_s16_drop_endpoint_ep04", mutate: (f) => ({ ...f, s16Js: f.s16Js.replace('"S16-EP-04":', '"S16-EP-BROKEN":') }) },
    { id: "M10_s16_break_invalid_stage", mutate: (f) => ({ ...f, s16Js: f.s16Js.replace('error_code: "INVALID_STAGE"', 'error_code: "OK"') }) },
    { id: "M11_s16_break_agent_403", mutate: (f) => ({ ...f, s16Js: f.s16Js.replace("http_status: 403", "http_status: 200") }) },
    { id: "M12_s16_pszri_leak", mutate: (f) => ({ ...f, s16Js: f.s16Js + "\n// ПСЗРИ\n" }) },
    { id: "M13_sw_showcase_leak", mutate: (f) => ({ ...f, swJs: f.swJs.replace('"/app"', '"/app", "/showcase/1885"') }) },
    { id: "M14_tokens_shadow_violation", mutate: (f) => ({ ...f, tokensCss: f.tokensCss + "\n.x{box" + "-shadow:0 1px 2px #ccc;}\n" }) },
    { id: "M15_runtime_inbox_401_visible", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace('["INBOX", "STATUS", "401"]', '["NOOP", "NOOP", "000"]') }) },
    { id: "M16_runtime_static_only_visible", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace('["STATIC", "ONLY"]', '["NOOP", "NOOP"]') }) }
  ];

  let passed = 0;
  for (const m of mutations) {
    let failedAsExpected = false;
    try {
      runChecks(m.mutate(baseFiles), httpContract);
    } catch (_e) {
      failedAsExpected = true;
    }
    assert.strictEqual(failedAsExpected, true, `RED mutation ${m.id} unexpectedly passed!`);
    passed++;
  }
  return { total: mutations.length, passed };
}

function main() {
  const files = {};
  for (const [k, p] of Object.entries(PATHS)) files[k] = fs.readFileSync(p, "utf8");
  const httpContract = loadHttpContract();
  const summary = runChecks(files, httpContract);
  const selfTest = runSelfTest(files, httpContract);
  console.log(JSON.stringify({
    verdict: "DEV_V0_1_0_APP_S01_S16_API_R2_1_VERIFY_PASS",
    branch: "dev/v0.1.0",
    contract: "s01_s16_http_api_contract_v1",
    http_contract_loaded: summary.httpContractLoaded,
    s01_endpoints: 11,
    s16_endpoints: 4,
    human_gate_dom: true,
    app_primary_actions: summary.appPrimary,
    s01_primary_actions: summary.s01Primary,
    s16_primary_actions: summary.s16Primary,
    red_mutations: `${selfTest.passed}/${selfTest.total} RED_OK`
  }, null, 2));
}

main();
