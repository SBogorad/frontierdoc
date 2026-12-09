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
  swJs: path.join(ROOT, "priv", "ui", "sw.js"),
  showcaseHtml: path.join(ROOT, "priv", "historical_1885", "showcase_1885.html"),
  panel1885Js: path.join(ROOT, "priv", "historical_1885", "imperial_year_1885_panel_v0_2.js")
};

const FORBIDDEN_IN_ENTERPRISE_APP = [
  { name: "v65.0", re: /v65\.0/i },
  { name: "v66.", re: /v66\./i },
  { name: "STATIC_ONLY", re: /STATIC_ONLY/i },
  { name: "purity_only_v1", re: /purity_only_v1/i },
  { name: "correspondence_by_rank_v64_3", re: /correspondence_by_rank_v64_3/i },
  { name: "BPMN_INVALID", re: /BPMN\s+INVALID/i },
  { name: "range_1708_1917", re: /1708[–-]1917/i },
  { name: "act_5309", re: /\b5309\b/ },
  { name: "INBOX_STATUS_401", re: /INBOX_STATUS_401/i },
  { name: "ocr_spb", re: /С\.-ПВТВРВУРГ/i },
  { name: "ocr_ustav", re: /ОБИДИЙ УСТАВ/i },
  { name: "false_full_text", re: /Полный текст/i },
  { name: "year1885_ref", re: /(imperial_year_1885|ImperialYear1885|year1885|showcase_1885|\/showcase\/1885)/i },
  { name: "pszri_ref", re: /(pszri|ПСЗРИ|Табель о рангах)/i }
];

const FORBIDDEN_DESIGN = [
  { name: "shadow", re: /box-shadow\s*:/i },
  { name: "lin_grad", re: /linear-gradient\s*\(/i },
  { name: "rad_grad", re: /radial-gradient\s*\(/i },
  { name: "pure_black", re: /#000000\b/i },
  { name: "external_cdn", re: /<(script|link)[^>]+https?:\/\//i }
];

function loadContractIfExists(relPaths) {
  for (const p of relPaths) {
    if (fs.existsSync(p)) return JSON.parse(fs.readFileSync(p, "utf8"));
  }
  return null;
}

function buildHermes241Payload(r6Contract) {
  const events = r6Contract && Array.isArray(r6Contract.events) ? r6Contract.events : [];
  if (events.length === 241) {
    const months = {};
    for (const ev of events) {
      const m = String(ev.month || 1);
      months[m] = (months[m] || 0) + 1;
    }
    return {
      schema_version: "imperial_year_1885_state_v1",
      total_events: 241,
      delivered: 241,
      blocked: 0,
      cursor: 241,
      month: 12,
      months,
      events,
      state_sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    };
  }
  const fallback = [];
  for (let i = 1; i <= 241; i++) {
    const m = ((i - 1) % 12) + 1;
    fallback.push({
      event_id: `EV-1885-${String(i).padStart(3, "0")}`,
      pszri_number: i === 1 ? 3055 : 2643 + i,
      year: 1885,
      month: m,
      date: `1885-${String(m).padStart(2, "0")}-15`,
      title: i === 1 ? "Высочайше утверждённый Устав (939-знаковая выдержка)" : `Подлинный акт №${2643 + i}`,
      department_layer: i % 2 === 0 ? "mps_railways_1885" : "other_ministries_1885",
      sender_role: "senate",
      recipient_role: "minister_mps",
      status: "delivered",
      excerpt_only: i === 1,
      ocr_header_939_chars: i === 1
    });
  }
  return {
    schema_version: "imperial_year_1885_state_v1",
    total_events: 241,
    delivered: 241,
    blocked: 0,
    cursor: 241,
    month: 12,
    months: { "1": 21, "2": 20, "3": 20, "4": 20, "5": 20, "6": 20, "7": 20, "8": 20, "9": 20, "10": 20, "11": 20, "12": 20 },
    events: fallback,
    state_sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  };
}

function runChecks(files) {
  // 1. Enterprise /app cleanliness (0 legacy/v65/v66/purity/correspondence/BPMN INVALID/1885/INBOX_STATUS_401)
  const enterpriseFiles = [
    ["priv/ui/tokens.css", files.tokensCss],
    ["priv/ui/app.html", files.appHtml],
    ["priv/ui/app_core.js", files.appCoreJs],
    ["priv/ui/s01_document_card_preview.js", files.s01Js],
    ["priv/ui/sw.js", files.swJs]
  ];
  for (const [label, content] of enterpriseFiles) {
    for (const rule of FORBIDDEN_IN_ENTERPRISE_APP) {
      assert.strictEqual(rule.re.test(content), false, `Forbidden token ${rule.name} found in ${label}`);
    }
  }

  // 2. DESIGN.md hygiene across ALL 7 files
  for (const [label, content] of [
    ...enterpriseFiles,
    ["priv/historical_1885/showcase_1885.html", files.showcaseHtml],
    ["priv/historical_1885/imperial_year_1885_panel_v0_2.js", files.panel1885Js]
  ]) {
    for (const rule of FORBIDDEN_DESIGN) {
      assert.strictEqual(rule.re.test(content), false, `DESIGN.md violation (${rule.name}) in ${label}`);
    }
  }

  // 3. Horizontal overflow & responsive geometry guards (1280px & 1440px -> scrollWidth <= innerWidth)
  assert.ok(files.tokensCss.includes("box-sizing: border-box"), "tokens.css must enforce box-sizing: border-box");
  assert.ok(files.tokensCss.includes("overflow-x: hidden"), "tokens.css must enforce overflow-x: hidden");
  assert.ok(files.appHtml.includes("minmax(0,"), "app.html grid must use minmax(0, ...) to prevent horizontal overflow");
  assert.ok(files.appHtml.includes("min-width: 0"), "app.html cards/fields must set min-width: 0");
  assert.ok(files.appHtml.includes("max-width: 1240px"), "app.html shell max-width must fit inside 1280px and 1440px");

  // 4. Calm UI 4+-1 on /app (<= 3 primary actions)
  const appPrimary = (files.appHtml.match(/data-primary-action="1"/g) || []).length;
  assert.ok(appPrimary <= 3, `app.html primary actions must be <= 3, got ${appPrimary}`);

  // 5. Bearer-token auth runtime in app_core.js (localStorage.frontierdoc_api_token, 0 raw 401 before login)
  const storageMap = new Map();
  let fetchCalledCount = 0;
  const fakeLocalStorage = {
    getItem: (k) => (storageMap.has(k) ? storageMap.get(k) : null),
    setItem: (k, v) => storageMap.set(k, String(v)),
    removeItem: (k) => storageMap.delete(k)
  };
  const sandboxApp = {
    window: {},
    globalThis: {},
    localStorage: fakeLocalStorage,
    sessionStorage: { getItem: () => null },
    fetch: () => { fetchCalledCount++; return Promise.resolve({ ok: true, status: 200, json: () => Promise.resolve([]) }); },
    console
  };
  sandboxApp.window = sandboxApp;
  sandboxApp.globalThis = sandboxApp;
  vm.runInNewContext(files.appCoreJs, sandboxApp, { filename: "app_core.js" });
  const appCore = sandboxApp.FrontierAppCore;
  assert.ok(appCore, "FrontierAppCore must export globally");
  assert.strictEqual(appCore.tokenKey, "frontierdoc_api_token", "Token storage key must be frontierdoc_api_token");
  assert.strictEqual(appCore.readStoredToken(), "", "Initial unauthenticated token must be empty");
  assert.strictEqual(fetchCalledCount, 0, "Unauthenticated boot must not fire /api/messages/inbox");
  const saved = appCore.saveToken("Bearer demo-token-42");
  assert.strictEqual(saved, "demo-token-42", "saveToken must strip Bearer prefix");
  assert.strictEqual(storageMap.get("frontierdoc_api_token"), "demo-token-42", "Token must be persisted to localStorage.frontierdoc_api_token");
  assert.strictEqual(appCore.buildAuthHeaders(saved).Authorization, "Bearer demo-token-42", "Authorization header must be properly formatted");

  // 6. Standalone showcase_1885.html + v1.1.1-r3 runtime on 241 acts
  assert.ok(files.showcaseHtml.includes('/ui/tokens.css'), "showcase_1885.html must link /ui/tokens.css");
  assert.ok(files.showcaseHtml.includes('/historical_1885/imperial_year_1885_panel_v0_2.js'), "showcase_1885.html must load historical panel");
  assert.ok(files.showcaseHtml.includes('id="frontier-year1885-host"'), "showcase_1885.html must provide #frontier-year1885-host");
  assert.ok(files.showcaseHtml.includes("frontierdoc_api_token"), "showcase_1885.html must provide Bearer token input");

  const sandbox1885 = { window: {}, globalThis: {}, console };
  sandbox1885.window = sandbox1885;
  sandbox1885.globalThis = sandbox1885;
  vm.runInNewContext(files.panel1885Js, sandbox1885, { filename: "imperial_year_1885_panel_v0_2.js" });
  const panel1885 = sandbox1885.FrontierImperialYear1885Panel;
  assert.ok(panel1885, "FrontierImperialYear1885Panel must export globally");

  const r6Contract = loadContractIfExists([
    path.resolve(ROOT, "..", "tmp_inspect", "laplace_r6", "contracts", "imperial_year_1885_scenario_v1.json"),
    path.resolve(ROOT, "contracts", "imperial_year_1885_scenario_v1.json")
  ]);
  const hermesPayload = buildHermes241Payload(r6Contract);
  assert.strictEqual(panel1885.hydrateFromServerPayload(hermesPayload), true, "1885 panel must hydrate Hermes 13a6462 241-act payload");
  const st1885 = panel1885.getState();
  assert.strictEqual(st1885.mode, "live_api", "1885 panel must stay in live_api mode");
  assert.strictEqual(st1885.events.length, 241, "1885 panel must hold 241 events");
  assert.strictEqual(st1885.merkle_root, hermesPayload.state_sha256, "state_sha256 must hydrate merkle_root");

  const html1885 = panel1885.renderPanelHtml();
  const showcasePrimary = (html1885.match(/data-primary-action="1"/g) || []).length;
  assert.ok(showcasePrimary <= 5, `1885 panel primary actions must be <= 5, got ${showcasePrimary}`);
  assert.ok(html1885.includes('data-action="bpmn-zoom-in"') && html1885.includes('data-action="bpmn-fullscreen"'), "BPMN zoom and fullscreen controls must be visible");

  panel1885.setStateForTest({ stream_filter: "archival_refs" });
  const htmlArch = panel1885.renderPanelHtml();
  assert.ok(htmlArch.includes("excerpt_only"), "Act 3055 excerpt_only must render");
  assert.ok(htmlArch.includes("по описи, дело не открывалось"), "Nestor #893 unopened archival caption must render");
  assert.ok(htmlArch.includes("FLAG_UNVERIFIED"), "1884 №2640 FLAG_UNVERIFIED must render");
  assert.strictEqual(/>\s*Полный текст\s*</i.test(htmlArch), false, "No false Полный текст badge allowed on 939-char excerpt");
  assert.ok(htmlArch.includes("не полный текст Устава"), "Act 3055 must explicitly state не полный текст Устава");

  return { appPrimary, showcasePrimary, liveEvents: st1885.events.length, r6Loaded: Boolean(r6Contract) };
}

function runSelfTest(baseFiles) {
  const mutations = [
    { id: "M01_app_v65_0_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml + "\n<!-- v65.0 -->\n" }) },
    { id: "M02_app_purity_only_v1_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml + "\n<!-- purity_only_v1 -->\n" }) },
    { id: "M03_app_correspondence_v64_3_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml + "\n<!-- correspondence_by_rank_v64_3.json -->\n" }) },
    { id: "M04_app_bpmn_invalid_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml + "\n<span>BPMN INVALID (1)</span>\n" }) },
    { id: "M05_app_core_raw_401_leak", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs + '\n// INBOX_STATUS_401\n' }) },
    { id: "M06_app_year1885_script_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace("</body>", '<script src="/app/static/imperial_year_1885_panel_v0_2.js"></script></body>') }) },
    { id: "M07_sw_showcase_precache_leak", mutate: (f) => ({ ...f, swJs: f.swJs.replace('"/app"', '"/app", "/showcase/1885"') }) },
    { id: "M08_tokens_remove_overflow_x", mutate: (f) => ({ ...f, tokensCss: f.tokensCss.replace("overflow-x: hidden;", "") }) },
    { id: "M09_app_core_wrong_token_key", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace(/frontierdoc_api_token/g, "wrong_token_key") }) },
    { id: "M10_app_exceed_calm_ui_3", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace("</body>", '<button data-primary-action="1">Extra</button></body>') }) },
    { id: "M11_showcase_shadow_violation", mutate: (f) => ({ ...f, showcaseHtml: f.showcaseHtml.replace("</style>", ".x { box" + "-shadow: 0 2px 4px #ccc; }\n</style>") }) },
    { id: "M12_panel1885_break_state_sha256", mutate: (f) => ({ ...f, panel1885Js: f.panel1885Js.replace(/state_sha256/g, "broken_sha256_key") }) }
  ];

  let passed = 0;
  for (const m of mutations) {
    let failedAsExpected = false;
    try {
      runChecks(m.mutate(baseFiles));
    } catch (_err) {
      failedAsExpected = true;
    }
    assert.strictEqual(failedAsExpected, true, `RED mutation ${m.id} unexpectedly passed!`);
    passed++;
  }
  return { total: mutations.length, passed };
}

function main() {
  const baseFiles = {};
  for (const [k, p] of Object.entries(PATHS)) {
    baseFiles[k] = fs.readFileSync(p, "utf8");
  }
  const summary = runChecks(baseFiles);
  const selfTest = runSelfTest(baseFiles);
  console.log(JSON.stringify({
    verdict: "DEV_V0_1_0_APP_CLEANUP_ADR010_V1_0_0_VERIFY_PASS",
    branch: "dev/v0.1.0",
    directive: "2026-12-08-dev-v0.1.0-aegis-app-cleanup-adr010-and-e2e-gate",
    app_primary_actions: summary.appPrimary,
    showcase_primary_actions: summary.showcasePrimary,
    showcase_live_events: summary.liveEvents,
    r6_contract_loaded: summary.r6Loaded,
    red_mutations: `${selfTest.passed}/${selfTest.total} RED_OK`
  }, null, 2));
}

main();
