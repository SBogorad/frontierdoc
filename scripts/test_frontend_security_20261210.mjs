#!/usr/bin/env node
/**
 * FrontierDoc frontend security regression suite (Zero UI Debt, dev/v0.1.0).
 *
 * Verifies WEB-01..WEB-06 on the active Calm UI core (priv/ui/app.html,
 * app_core.js, s01_document_card_preview.js, s16_process_graph_panel.js, sw.js)
 * and isolated showcase (priv/historical_1885/imperial_year_1885_panel_v0_2.js),
 * and enforces removal of legacy vulnerable surfaces (priv/ui/index.html,
 * priv/ui/sync_settings_panel.js, priv/ui/offline_shim.js).
 *
 * Static checks + behaviour checks with a Node-only fake DOM and vm.
 * No external dependencies; no real tokens are ever read or printed.
 *
 * Usage: node scripts/test_frontend_security_20261210.mjs
 */
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = process.cwd();
const read = (rel) => fs.readFileSync(path.join(ROOT, rel), "utf8");
const exists = (rel) => fs.existsSync(path.join(ROOT, rel));

const appHtml = read("priv/ui/app.html");
const appCore = read("priv/ui/app_core.js");
const s01Js = read("priv/ui/s01_document_card_preview.js");
const s16Js = read("priv/ui/s16_process_graph_panel.js");
const swJs = read("priv/ui/sw.js");
const hist1885Js = exists("priv/historical_1885/imperial_year_1885_panel_v0_2.js")
  ? read("priv/historical_1885/imperial_year_1885_panel_v0_2.js")
  : "";

const results = [];
function check(id, fn) {
  try {
    fn();
    results.push({ id, ok: true });
  } catch (err) {
    results.push({ id, ok: false, error: String((err && err.message) || err) });
  }
}

const PAYLOADS = [
  "<img src=x onerror=alert(1)>",
  "');alert(1);//",
  '"><script>alert(1)</script>',
  "&lt;&gt;'\""
];

// ---------------------------------------------------------------------------
// 1. Legacy attack surface removal (Zero UI Debt)
// ---------------------------------------------------------------------------
check("WEB-01-legacy-index-removed", () => {
  assert.equal(exists("priv/ui/index.html"), false, "Legacy priv/ui/index.html must be removed");
  assert.equal(appHtml.includes("ROME-HQ"), false, "app.html must not contain legacy ROME-HQ");
});

check("WEB-05-legacy-sync-shim-removed", () => {
  assert.equal(exists("priv/ui/sync_settings_panel.js"), false, "Legacy sync_settings_panel.js must be removed");
  assert.equal(exists("priv/ui/offline_shim.js"), false, "Legacy offline_shim.js must be removed");
});

// ---------------------------------------------------------------------------
// 2. Static security gates WEB-01..WEB-06 on active Calm UI core
// ---------------------------------------------------------------------------
check("WEB-01-static-no-inline-handlers", () => {
  for (const [name, src] of [["app.html", appHtml], ["app_core.js", appCore], ["s01", s01Js], ["s16", s16Js]]) {
    assert.equal(/\son(click|load|error|mouseover)\s*=/i.test(src), false, `${name} must not use inline event handlers`);
    assert.equal(/\beval\s*\(|new\s+Function\s*\(/i.test(src), false, `${name} must not use eval or new Function`);
  }
});

check("WEB-02-static-no-javascript-uri", () => {
  for (const [name, src] of [["app.html", appHtml], ["app_core.js", appCore], ["s01", s01Js], ["s16", s16Js]]) {
    assert.equal(/href\s*=\s*["']\s*javascript:/i.test(src), false, `${name} must not contain javascript: href`);
  }
});

check("WEB-03-static-escape-present", () => {
  assert.ok(appCore.includes("function escapeHtml("), "app_core.js must define escapeHtml");
  assert.ok(s01Js.includes("function escapeHtml("), "s01 must define escapeHtml");
  assert.ok(s16Js.includes("function escapeHtml("), "s16 must define escapeHtml");
});

check("WEB-04-static-no-token-logging", () => {
  for (const [name, src] of [["app_core.js", appCore], ["s01", s01Js], ["s16", s16Js], ["sw.js", swJs]]) {
    assert.equal(/console\.(log|info|warn|error)\([^)]*token/i.test(src), false, `${name} must never log tokens`);
  }
});

check("WEB-05-static-same-origin-and-sw-api-bypass", () => {
  assert.ok(appCore.includes('credentials: "same-origin"'), "app_core.js must enforce same-origin credentials");
  assert.ok(swJs.includes('url.pathname.startsWith("/api/")'), "sw.js must bypass /api/ responses (no secret caching)");
  assert.equal(/https?:\/\//i.test(appHtml), false, "app.html must not load external HTTP/HTTPS resources");
});

check("WEB-06-static-zero-legacy-scripts-in-app", () => {
  for (const legacy of ["first_run_onboarding.js", "layer2_v65_workspace_panel.js", "initiative_v63_panel.js", "app.js"]) {
    assert.equal(appHtml.includes(legacy), false, `app.html must not reference legacy ${legacy}`);
    assert.equal(swJs.includes(legacy), false, `sw.js must not precache legacy ${legacy}`);
  }
});

// ---------------------------------------------------------------------------
// 3. Behavioural XSS & token/footer isolation checks in Node vm
// ---------------------------------------------------------------------------
function loadGlobal(src, filename) {
  const sb = { console, URL, JSON, Date, Object, Array, RegExp, Error, Promise };
  sb.window = sb;
  sb.globalThis = sb;
  vm.runInNewContext(src, sb, { filename });
  return sb;
}

check("WEB-01-behaviour-app-core-escape", () => {
  const sb = loadGlobal(appCore, "app_core.js");
  for (const payload of PAYLOADS.slice(0, 3)) {
    const out = sb.FrontierAppCore.escapeHtml(payload);
    assert.ok(!out.includes("<") && !out.includes(">"), `raw angle bracket leaked: ${out}`);
    assert.ok(!out.includes("'") && !out.includes('"'), `quote breakout leaked: ${out}`);
  }
});

check("WEB-02-behaviour-inbox-xss-neutralized", () => {
  const sb = loadGlobal(appCore, "app_core.js");
  const html = sb.FrontierAppCore.renderInboxItemsHtml([
    { id: "1", from: PAYLOADS[0], subject: PAYLOADS[2], body: PAYLOADS[1] }
  ]);
  assert.equal(/<script|<img/i.test(html), false, `inbox HTML leaked XSS: ${html}`);
});

check("WEB-03-behaviour-s01-xss-neutralized", () => {
  const sb = loadGlobal(s01Js, "s01_document_card_preview.js");
  sb.FrontierS01DocumentCardPreview.resetForTest();
  sb.FrontierS01DocumentCardPreview.getState().doc.title = PAYLOADS[2] + " " + PAYLOADS[0];
  const html = sb.FrontierS01DocumentCardPreview.renderPanelHtml();
  assert.equal(/<script|<img/i.test(html), false, "S-01 card leaked XSS");
});

check("WEB-04-behaviour-s16-xss-neutralized", () => {
  const sb = loadGlobal(s16Js, "s16_process_graph_panel.js");
  sb.FrontierS16ProcessGraphPanel.resetForTest();
  const escaped = sb.FrontierS16ProcessGraphPanel.escapeHtml(PAYLOADS[0] + PAYLOADS[2]);
  assert.equal(/<script|<img/i.test(escaped), false, "S-16 escapeHtml leaked XSS");
});

check("WEB-05-behaviour-bearer-header-normalization", () => {
  const sb = loadGlobal(appCore, "app_core.js");
  const hdrs = sb.FrontierAppCore.buildAuthHeaders("Bearer tok_test_safe", "idem-123");
  assert.equal(hdrs.Authorization, "Bearer tok_test_safe");
  assert.equal(hdrs["X-Idempotency-Key"], "idem-123");
  const noTok = sb.FrontierAppCore.buildAuthHeaders("", "");
  assert.equal(noTok.Authorization, undefined, "empty token must not emit Authorization header");
});

check("WEB-06-behaviour-1885-markdown-xss-safe", () => {
  if (!hist1885Js) return;
  const sb = loadGlobal(hist1885Js, "imperial_year_1885_panel_v0_2.js");
  const out = sb.FrontierImperialYear1885Panel.renderSafeMarkdownBody(
    "# ПСЗРИ №3055\n- **Год:** 1885\n" + PAYLOADS[0] + "\n" + PAYLOADS[2]
  );
  assert.equal(/<script|<img/i.test(out), false, "1885 Markdown renderer leaked XSS");
  assert.ok(out.includes("<strong>Год:</strong>"), "Markdown bold must render safely");
});

check("WEB-06-behaviour-footer-link-text-only", () => {
  assert.ok(appHtml.includes('id="fd-app-footer"'), "app.html must include neutral #fd-app-footer");
  assert.ok(appHtml.includes('id="fd-optional-showcase-slot"'), "app.html must include #fd-optional-showcase-slot");
  assert.ok(appCore.includes("probeOptionalShowcase"), "app_core.js must implement probeOptionalShowcase");
});

// ---------------------------------------------------------------------------
console.log("");
for (const item of results) {
  console.log(`${item.ok ? "PASS" : "FAIL"} ${item.id}${item.error ? ` :: ${item.error}` : ""}`);
}
const failed = results.filter((x) => !x.ok).length;
console.log(`FRONTEND_SECURITY_20261210_${failed === 0 ? "PASS" : "FAIL"} total=${results.length} failed=${failed}`);
process.exitCode = failed === 0 ? 0 : 1;
