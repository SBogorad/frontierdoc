#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import assert from "node:assert";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, "..");

const HTML_PATH = path.join(ROOT, "priv", "historical_1885", "showcase_1885.html");
const JS_PATH = path.join(ROOT, "priv", "historical_1885", "imperial_year_1885_panel_v0_2.js");

const FORBIDDEN_DESIGN = [
  { name: "shadow", re: /box-shadow\s*:/i },
  { name: "lin_grad", re: /linear-gradient\s*\(/i },
  { name: "rad_grad", re: /radial-gradient\s*\(/i },
  { name: "pure_black", re: /#000000\b/i },
  { name: "external_cdn", re: /<(script|link)[^>]+https?:\/\//i }
];

function buildHermes241Payload() {
  const events = [];
  for (let i = 1; i <= 241; i++) {
    const m = ((i - 1) % 12) + 1;
    events.push({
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
    events,
    state_sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  };
}

function runChecks(html, js) {
  // 1. Strict ADR-010 placement: zero files under priv/ui/ in this relocation pack
  assert.strictEqual(fs.existsSync(path.join(ROOT, "priv", "ui", "showcase_1885.html")), false, "showcase_1885.html must not reside in priv/ui/");
  assert.strictEqual(fs.existsSync(path.join(ROOT, "priv", "ui", "imperial_year_1885_panel_v0_2.js")), false, "imperial_year_1885_panel_v0_2.js must not reside in priv/ui/");

  // 2. One-way token link & isolated /historical_1885/ script path
  assert.ok(html.includes('href="/ui/tokens.css"'), "showcase_1885.html must link one-way /ui/tokens.css");
  assert.ok(html.includes('src="/historical_1885/imperial_year_1885_panel_v0_2.js"'), "showcase_1885.html must load /historical_1885/imperial_year_1885_panel_v0_2.js");
  assert.strictEqual(html.includes("/app/static/imperial_year_1885"), false, "showcase_1885.html must not reference legacy /app/static/imperial_year_1885");
  assert.ok(js.includes("/historical_1885/imperial_year_1885_scenario_v1.json"), "panel JS must check /historical_1885/ scenario path");

  // 3. DESIGN.md hygiene
  for (const [label, content] of [["showcase_1885.html", html], ["imperial_year_1885_panel_v0_2.js", js]]) {
    for (const r of FORBIDDEN_DESIGN) {
      assert.strictEqual(r.re.test(content), false, `DESIGN.md violation (${r.name}) in ${label}`);
    }
  }

  // 4. Runtime hydration on Hermes 13a6462 241-act payload + Nestor #893 + BPMN zoom
  const sb = { window: {}, globalThis: {}, console };
  sb.window = sb;
  sb.globalThis = sb;
  vm.runInNewContext(js, sb, { filename: "imperial_year_1885_panel_v0_2.js" });
  const api = sb.FrontierImperialYear1885Panel;
  assert.ok(api, "FrontierImperialYear1885Panel must export globally");
  const payload = buildHermes241Payload();
  assert.strictEqual(api.hydrateFromServerPayload(payload), true, "Must hydrate 241-act Hermes payload");
  assert.strictEqual(api.getState().mode, "live_api");
  assert.strictEqual(api.getState().events.length, 241);
  assert.strictEqual(api.getState().merkle_root, payload.state_sha256, "state_sha256 must map to merkle_root");

  const mainHtml = api.renderPanelHtml();
  const primary = (mainHtml.match(/data-primary-action="1"/g) || []).length;
  assert.ok(primary <= 5, `Primary actions must be <= 5, got ${primary}`);
  assert.ok(mainHtml.includes('data-action="bpmn-zoom-in"') && mainHtml.includes('data-action="bpmn-fullscreen"'));

  api.setStateForTest({ stream_filter: "archival_refs" });
  const archHtml = api.renderPanelHtml();
  assert.ok(archHtml.includes("excerpt_only") && archHtml.includes("по описи, дело не открывалось") && archHtml.includes("FLAG_UNVERIFIED"));
  return { primary, events: api.getState().events.length };
}

function runSelfTest(baseHtml, baseJs) {
  const mutations = [
    { id: "M01_break_one_way_tokens_link", mutate: (h, j) => [h.replace("/ui/tokens.css", "/app/static/tokens.css"), j] },
    { id: "M02_legacy_app_static_script", mutate: (h, j) => [h.replace("/historical_1885/imperial_year_1885_panel_v0_2.js", "/app/static/imperial_year_1885_panel_v0_2.js"), j] },
    { id: "M03_shadow_violation_html", mutate: (h, j) => [h.replace("</style>", ".x{box" + "-shadow:0 1px 2px #ccc;}</style>"), j] },
    { id: "M04_cdn_violation_html", mutate: (h, j) => [h.replace("</head>", '<script src="https://cdn.example.com/a.js"></script></head>'), j] },
    { id: "M05_break_state_sha256", mutate: (h, j) => [h, j.replace(/state_sha256/g, "broken_sha256")] },
    { id: "M06_remove_nestor893_caption", mutate: (h, j) => [h, j.replace(/по описи, дело не открывалось/g, "без пометки")] }
  ];

  let passed = 0;
  for (const m of mutations) {
    let failedAsExpected = false;
    try {
      const [mh, mj] = m.mutate(baseHtml, baseJs);
      runChecks(mh, mj);
    } catch (_e) {
      failedAsExpected = true;
    }
    assert.strictEqual(failedAsExpected, true, `RED mutation ${m.id} unexpectedly passed!`);
    passed++;
  }
  return { total: mutations.length, passed };
}

function main() {
  const html = fs.readFileSync(HTML_PATH, "utf8");
  const js = fs.readFileSync(JS_PATH, "utf8");
  const summary = runChecks(html, js);
  const selfTest = runSelfTest(html, js);
  console.log(JSON.stringify({
    verdict: "DEV_V0_1_0_HISTORICAL_1885_RELOCATION_V1_0_0_VERIFY_PASS",
    branch: "dev/v0.1.0",
    adr: "ADR-010",
    primary_actions: summary.primary,
    live_events: summary.events,
    red_mutations: `${selfTest.passed}/${selfTest.total} RED_OK`
  }, null, 2));
}

main();
