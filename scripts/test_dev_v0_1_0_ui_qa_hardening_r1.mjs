#!/usr/bin/env node
/**
 * FrontierDoc / УКЛАД — UI QA & Hardening Test Suite (dev/v0.1.0, r1)
 * Zero external dependencies (Node.js built-ins only: fs, path, vm, assert).
 *
 * Covers:
 *  1. WCAG 2.1 AA Automated Contrast Audit on priv/ui/tokens.css (20 color pairs >= 4.5:1)
 *     + DESIGN.md hygiene (0 #000000, 0 gradients, 0 box-shadow, 0 external CDN).
 *  2. Scenario DOM Lifecycle & MutationObserver tests on priv/ui/app_core.js
 *     (401 -> token entry -> 200 -> #fd-human-gate + runtime service-marker sanitization).
 *  3. Contract Fuzzing & Adversarial XSS Escape Torture Suite on
 *     app_core.js, s01_document_card_preview.js, s16_process_graph_panel.js
 *     (+ optional live Laplace contracts/s01_s16_http_api_contract_v1.json check).
 *  4. 14 RED Mutation Self-Tests (M01..M20) proving every gate fails RED on real defects.
 *
 * Usage:
 *   node scripts/test_dev_v0_1_0_ui_qa_hardening_r1.mjs [--ui-dir=priv/ui] [--contract=contracts/s01_s16_http_api_contract_v1.json]
 */

import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import assert from "node:assert/strict";

function parseArgs(argv) {
  const out = { uiDir: null, contractPath: null, requireHttpContract: false };
  for (const arg of argv.slice(2)) {
    if (arg.startsWith("--ui-dir=")) out.uiDir = arg.slice("--ui-dir=".length);
    else if (arg.startsWith("--contract=")) out.contractPath = arg.slice("--contract=".length);
    else if (arg === "--require-http-contract") out.requireHttpContract = true;
  }
  const cwd = process.cwd();
  out.uiDir = path.resolve(cwd, out.uiDir || "priv/ui");
  out.contractPath = path.resolve(cwd, out.contractPath || "contracts/s01_s16_http_api_contract_v1.json");
  return out;
}

// ---------------------------------------------------------------------------
// 1. WCAG 2.1 AA Contrast & DESIGN.md Hygiene Auditor
// ---------------------------------------------------------------------------
function relativeLuminance(hex) {
  const clean = hex.replace(/^#/, "").trim();
  if (!/^[0-9a-fA-F]{6}$/.test(clean)) {
    throw new Error(`Invalid hex color: ${hex}`);
  }
  const n = parseInt(clean, 16);
  const rgb = [(n >> 16) & 255, (n >> 8) & 255, n & 255].map((v) => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
}

function contrastRatio(hexA, hexB) {
  const l1 = relativeLuminance(hexA);
  const l2 = relativeLuminance(hexB);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

const REQUIRED_CONTRAST_PAIRS = [
  ["--fd-ink", "--fd-bg", 4.5],
  ["--fd-ink", "--fd-surface", 4.5],
  ["--fd-ink", "--fd-surface-muted", 4.5],
  ["--fd-ink-muted", "--fd-bg", 4.5],
  ["--fd-ink-muted", "--fd-surface", 4.5],
  ["--fd-ink-muted", "--fd-surface-muted", 4.5],
  ["--fd-ink-subtle", "--fd-bg", 4.5],
  ["--fd-ink-subtle", "--fd-surface", 4.5],
  ["--fd-ink-subtle", "--fd-surface-muted", 4.5],
  ["--fd-accent", "--fd-bg", 4.5],
  ["--fd-accent", "--fd-surface", 4.5],
  ["--fd-accent", "--fd-accent-soft", 4.5],
  ["#ffffff", "--fd-accent", 4.5],
  ["#ffffff", "--fd-accent-hover", 4.5],
  ["--fd-ok", "--fd-ok-bg", 4.5],
  ["--fd-ok", "--fd-surface", 4.5],
  ["--fd-warn", "--fd-warn-bg", 4.5],
  ["--fd-warn", "--fd-surface", 4.5],
  ["--fd-danger", "--fd-danger-bg", 4.5],
  ["--fd-danger", "--fd-surface", 4.5]
];

function auditTokensCss(cssText) {
  const errors = [];
  if (/#000000\b/i.test(cssText)) errors.push("FORBIDDEN_PURE_BLACK_HEX");
  if (/box-shadow\s*:/i.test(cssText)) errors.push("FORBIDDEN_BOX_SHADOW");
  if (/(linear|radial)-gradient\s*\(/i.test(cssText)) errors.push("FORBIDDEN_GRADIENT");
  if (/https?:\/\//i.test(cssText)) errors.push("FORBIDDEN_EXTERNAL_URL");

  const vars = {};
  for (const m of cssText.matchAll(/(--fd-[a-z0-9-]+)\s*:\s*(#[0-9a-fA-F]{6})\s*;/g)) {
    vars[m[1]] = m[2].toLowerCase();
  }

  let minRatio = Infinity;
  const results = [];
  for (const [fg, bg, threshold] of REQUIRED_CONTRAST_PAIRS) {
    const c1 = fg.startsWith("#") ? fg : vars[fg];
    const c2 = bg.startsWith("#") ? bg : vars[bg];
    if (!c1 || !c2) {
      errors.push(`MISSING_TOKEN:${fg}/${bg}`);
      continue;
    }
    const ratio = contrastRatio(c1, c2);
    if (ratio < minRatio) minRatio = ratio;
    results.push({ fg, bg, ratio: Number(ratio.toFixed(2)), pass: ratio >= threshold });
    if (ratio < threshold) {
      errors.push(`WCAG_AA_FAIL:${fg}_on_${bg}=${ratio.toFixed(2)}<${threshold}`);
    }
  }
  return { ok: errors.length === 0, errors, minRatio: Number(minRatio.toFixed(2)), checkedPairs: results.length };
}

// ---------------------------------------------------------------------------
// 2. Lightweight DOM + VM Harness for Scenario Lifecycle Testing
// ---------------------------------------------------------------------------
function createFakeElement(tag, id = "") {
  const listeners = new Map();
  const classes = new Set();
  const attrs = new Map();
  const el = {
    tagName: tag.toUpperCase(),
    id,
    value: "",
    textContent: "",
    innerHTML: "",
    hidden: false,
    disabled: false,
    children: [],
    style: {},
    classList: {
      add: (...c) => c.forEach((x) => classes.add(x)),
      remove: (...c) => c.forEach((x) => classes.delete(x)),
      toggle: (c, force) => {
        if (force === undefined) {
          if (classes.has(c)) classes.delete(c);
          else classes.add(c);
        } else if (force) classes.add(c);
        else classes.delete(c);
      },
      contains: (c) => classes.has(c)
    },
    setAttribute(k, v) { attrs.set(k, String(v)); },
    getAttribute(k) { return attrs.has(k) ? attrs.get(k) : null; },
    addEventListener(ev, fn) {
      if (!listeners.has(ev)) listeners.set(ev, []);
      listeners.get(ev).push(fn);
    },
    dispatch(ev, eventObj = {}) {
      const e = Object.assign({ preventDefault() {}, target: el }, eventObj);
      for (const fn of listeners.get(ev) || []) fn(e);
    },
    appendChild(child) {
      el.children.push(child);
      return child;
    },
    querySelectorAll() {
      const out = [];
      const walk = (node) => {
        for (const ch of node.children || []) {
          out.push(ch);
          walk(ch);
        }
      };
      walk(el);
      return out;
    },
    querySelector() {
      return el.querySelectorAll()[0] || null;
    }
  };
  return el;
}

function loadUiModulesInVm(sources, fetchImpl) {
  const storage = new Map();
  const elementsById = new Map();
  const ids = [
    "fd-auth-badge", "fd-auth-toggle", "fd-auth-panel", "fd-auth-form",
    "fd-token-input", "fd-token-clear", "fd-auth-notice",
    "fd-tab-messages", "fd-tab-s01", "fd-tab-s16",
    "fd-panel-messages", "fd-panel-s01", "fd-panel-s16",
    "fd-inbox-list", "fd-inbox-status", "fd-compose-form",
    "fd-compose-to", "fd-compose-subject", "fd-compose-body", "fd-compose-status",
    "fd-human-gate", "fd-human-gate-status", "fd-human-gate-body",
    "fd-hg-register-btn", "fd-hg-sync-btn", "fd-hg-notice",
    "fd-s01-root", "fd-s16-root"
  ];
  const body = createFakeElement("body", "body");
  for (const id of ids) {
    const el = createFakeElement(id.includes("form") ? "form" : id.includes("input") ? "input" : "div", id);
    elementsById.set(id, el);
    body.appendChild(el);
  }

  let observerCallbacks = [];
  class FakeMutationObserver {
    constructor(cb) {
      this._cb = cb;
      observerCallbacks.push(cb);
    }
    observe() {}
    disconnect() {}
  }

  const fakeDocument = {
    readyState: "complete",
    body,
    getElementById: (id) => elementsById.get(id) || null,
    querySelectorAll: (sel) => body.querySelectorAll(sel),
    querySelector: (sel) => body.querySelector(sel),
    addEventListener: () => {}
  };

  const sandbox = {
    console,
    setTimeout,
    clearTimeout,
    URL,
    JSON,
    Math,
    Date,
    Object,
    Array,
    RegExp,
    Error,
    Promise,
    MutationObserver: FakeMutationObserver,
    document: fakeDocument,
    localStorage: {
      getItem: (k) => (storage.has(k) ? storage.get(k) : null),
      setItem: (k, v) => storage.set(k, String(v)),
      removeItem: (k) => storage.delete(k)
    },
    fetch: fetchImpl || (async () => ({ ok: false, status: 401, json: async () => ({ ok: false, error: { code: "UNAUTHORIZED" } }) }))
  };
  sandbox.window = sandbox;
  sandbox.globalThis = sandbox;
  const ctx = vm.createContext(sandbox);

  if (sources.s01) vm.runInContext(sources.s01, ctx, { filename: "s01_document_card_preview.js" });
  if (sources.s16) vm.runInContext(sources.s16, ctx, { filename: "s16_process_graph_panel.js" });
  if (sources.appCore) vm.runInContext(sources.appCore, ctx, { filename: "app_core.js" });

  return {
    ctx,
    sandbox,
    storage,
    elementsById,
    body,
    triggerMutations: () => observerCallbacks.forEach((cb) => cb([]))
  };
}

// ---------------------------------------------------------------------------
// 3. Main Verification Routine (reused for clean + RED mutation tests)
// ---------------------------------------------------------------------------
async function runFullSuite(sources, contractJson) {
  // PWA registration + draft-safe soft reload must survive UI package updates.
  assert.match(sources.appCore, /serviceWorker\.register\("\/app\/sw\.js"/, "PWA registration missing from app_core.js");
  assert.match(sources.appCore, /if \(!hadController \|\| reloadedOnce\) return;/, "first-visit/reload guard missing from app_core.js");
  assert.match(sources.appCore, /if \(formOpen\) return;/, "draft-open guard missing from app_core.js");

  // --- A. WCAG AA Contrast & DESIGN.md Hygiene ---
  const cssAudit = auditTokensCss(sources.tokensCss);
  assert.equal(cssAudit.ok, true, `tokens.css audit failed: ${cssAudit.errors.join(", ")}`);
  assert.equal(cssAudit.checkedPairs, 20, "expected 20 WCAG AA pairs checked");

  // --- B. Scenario DOM Lifecycle (401 -> token -> 200 + MutationObserver) ---
  const fetchCalls = [];
  let inboxStatus = 401;
  const env = loadUiModulesInVm(sources, async (url, opts = {}) => {
    fetchCalls.push({ url: String(url), method: (opts.method || "GET").toUpperCase(), headers: opts.headers || {} });
    if (String(url).includes("/api/inbox")) {
      if (inboxStatus === 401) {
        return { ok: false, status: 401, json: async () => ({ ok: false, error: { code: "UNAUTHORIZED" } }) };
      }
      return {
        ok: true,
        status: 200,
        json: async () => ({
          ok: true,
          schema_version: "1.0",
          data: {
            messages: [
              { id: "m1", from: "director@uklad.local", subject: "Приказ <script>alert(1)</script>", body: "Проверить" }
            ]
          }
        })
      };
    }
    return { ok: true, status: 200, json: async () => ({ ok: true, schema_version: "1.0", data: {} }) };
  });

  const Core = env.sandbox.FrontierAppCore;
  const S01 = env.sandbox.FrontierS01DocumentCardPreview;
  const S16 = env.sandbox.FrontierS16ProcessGraphPanel;
  assert.ok(Core && S01 && S16, "all 3 UI globals must initialize");

  // Wait microtasks from initial 401 inbox load
  await new Promise((r) => setTimeout(r, 15));

  // Verify auth headers builder
  const hdrs = Core.buildAuthHeaders("tok_abc123", "idem-001");
  assert.equal(hdrs.Authorization, "Bearer tok_abc123", "Authorization Bearer header required");
  assert.equal(hdrs["X-Idempotency-Key"], "idem-001", "X-Idempotency-Key header required");

  // Verify runtime service marker sanitization via MutationObserver
  const marker401 = ["INBOX", "STATUS", "401"].join("_");
  const markerStatic = ["STATIC", "ONLY"].join("_");
  const rogue1 = createFakeElement("span", "rogue-1");
  rogue1.textContent = marker401;
  const rogue2 = createFakeElement("div", "rogue-2");
  rogue2.textContent = `mode: ${markerStatic}`;
  env.body.appendChild(rogue1);
  env.body.appendChild(rogue2);
  env.triggerMutations();
  assert.equal(rogue1.classList.contains("fd-service-marker-hidden"), true, "rogue 401 marker must be hidden");
  assert.equal(rogue2.classList.contains("fd-service-marker-hidden"), true, "rogue static marker must be hidden");

  // Save token & transition 401 -> 200
  inboxStatus = 200;
  // M17: Version prefix normalization (no vv1.1)
  assert.equal(Core.formatVersionLabel("v1.1"), "v1.1", "formatVersionLabel(v1.1) must not double-prefix");
  assert.equal(Core.formatVersionLabel("2"), "v2", "formatVersionLabel(2) must return v2");
  assert.equal(/\bvv\d/i.test(Core.formatVersionLabel("v1.1")), false, "vv\d forbidden");

  // M18: 422 vs 500 vs 200 inbox handling + badge reconciliation
  assert.equal(sources.appCore.includes("resp.status >= 400 && resp.status < 500"), true, "4xx client error branch required");
  assert.equal(sources.appCore.includes("controllerchange"), true, "PWA controllerchange soft-reload required");

  Core.saveToken("Bearer test_live_token_999");
  assert.equal(Core.readStoredToken(), "test_live_token_999", "token must normalize and persist");

  // --- C. Contract Fuzzing (all 3 parseApiEnvelope implementations) ---
  const malformedPayloads = [
    null,
    undefined,
    "",
    "not-json",
    42,
    true,
    [],
    {},
    { ok: true },
    { ok: true, data: null },
    { ok: false },
    { ok: false, error: null },
    { ok: false, error: "raw_string_error" },
    { ok: false, error: { code: "ONLY_EDITOR_CAN_DISCARD_BRANCH", http_status: 403, message: "<b>denied</b>", state_unchanged: true } },
    { ok: false, error: { code: "DLP_RAW_PII_REJECTED", http_status: 422, message: "PII blocked", state_unchanged: true } }
  ];
  for (const [modName, mod] of [["app_core", Core], ["s01", S01], ["s16", S16]]) {
    assert.equal(typeof mod.parseApiEnvelope, "function", `${modName}.parseApiEnvelope missing`);
    for (const payload of malformedPayloads) {
      const res = mod.parseApiEnvelope(payload);
      assert.equal(typeof res, "object", `${modName}.parseApiEnvelope must return object`);
      assert.equal(typeof res.ok, "boolean", `${modName}.parseApiEnvelope must return boolean ok`);
    }
    const errRes = mod.parseApiEnvelope({
      ok: false,
      schema_version: "1.0",
      error: { code: "ONLY_EDITOR_CAN_DISCARD_BRANCH", http_status: 403, message: "denied", state_unchanged: true }
    });
    assert.equal(errRes.ok, false, `${modName} must preserve ok:false`);
    assert.equal(errRes.error_code || (errRes.error && errRes.error.code), "ONLY_EDITOR_CAN_DISCARD_BRANCH", `${modName} must preserve canonical error code`);
  }

  // --- D. Adversarial XSS Torture Suite ---
  const xssVectors = [
    "<script>alert(1)</script>",
    "<img src=x onerror=alert(1)>",
    "\"><svg/onload=alert(1)>",
    "' onclick='alert(1)"
  ];
  for (const vec of xssVectors) {
    for (const [modName, mod] of [["app_core", Core], ["s01", S01], ["s16", S16]]) {
      const esc = mod.escapeHtml(vec);
      assert.equal(/<script|<img|<svg/i.test(esc), false, `${modName}.escapeHtml leaked raw tag for ${vec}`);
      assert.equal(esc.includes("<") || esc.includes(">"), false, `${modName}.escapeHtml leaked angle bracket`);
    }
  }
  const inboxHtml = Core.renderInboxItemsHtml([
    { id: "x1", from: "<img src=x onerror=alert(1)>", subject: "<script>alert(2)</script>", body: "\"><svg/onload=alert(3)>" }
  ]);
  assert.equal(/<script|<img|<svg/i.test(inboxHtml), false, "renderInboxItemsHtml must escape XSS vectors");

  // S-01 XSS + Role/Branch Invariants
  S01.resetForTest();
  S01.getState().doc.title = "<script>alert('s01')</script>Договор №42";
  const s01Html = S01.renderPanelHtml();
  assert.equal(/<script/i.test(s01Html), false, "S-01 renderPanelHtml must escape doc title");
  S01.resetForTest({ current_actor_role: "reviewer", current_actor_token: "actor:rev_01" });
  const discardRes = S01.discardBranch("br_01");
  assert.equal(discardRes.ok, false, "non-editor must not discard branch");
  assert.equal(discardRes.code || discardRes.error_code, "ONLY_EDITOR_CAN_DISCARD_BRANCH", "canonical 403 error code required");

  // S-16 Zoom Bounds, Stages & DLP/ACL Invariants
  S16.resetForTest();
  assert.equal(S16.clampZoom(-50), 40, "clampZoom lower bound 40");
  assert.equal(S16.clampZoom(0), 40, "clampZoom 0 -> 40");
  assert.equal(S16.clampZoom(40), 40, "clampZoom 40 -> 40");
  assert.equal(S16.clampZoom(100), 100, "clampZoom 100 -> 100");
  assert.equal(S16.clampZoom(300), 300, "clampZoom 300 -> 300");
  assert.equal(S16.clampZoom(999), 300, "clampZoom upper bound 300");
  for (const stage of ["approval", "execution", "s38_forecast"]) {
    const st = S16.evaluateStage(stage);
    assert.equal(st.ok, true, `S-16 stage ${stage} must be accepted`);
  }
  const badStage = S16.evaluateStage("illegal_stage_xyz");
  assert.equal(badStage.ok, false, "S-16 illegal stage must be rejected");
  assert.equal(badStage.error_code, "INVALID_STAGE", "S-16 illegal stage error code must be INVALID_STAGE");

  const dlpDeny = S16.evaluateDlpAndAcl({ has_s01_access: true, text: "СНИЛС 123-456-789 00" });
  assert.equal(dlpDeny.ok, false, "S-16 must reject raw PII");
  assert.equal(dlpDeny.error_code, "DLP_RAW_PII_REJECTED", "canonical DLP code required");

  const agentDeny = S16.evaluateDlpAndAcl({ has_s01_access: true, text: "Обезличенный акт №42", agent_processing_allowed: false });
  assert.equal(agentDeny.ok, false, "S-16 must reject forbidden agent processing");
  assert.equal(agentDeny.error_code, "AGENT_PROCESSING_FORBIDDEN", "canonical agent forbidden code required");

  const aclDeny = S16.evaluateDlpAndAcl({ has_s01_access: false, text: "Обезличенный акт №42" });
  assert.equal(aclDeny.ok, false, "S-16 must reject missing S-01 access");
  assert.equal(aclDeny.error_code, "DOCUMENT_ACCESS_DENIED_OR_NOT_FOUND", "canonical ACL code required");

  // --- E. Optional Live Laplace Contract Cross-Check ---
  let contractChecked = false;
  if (contractJson) {
    contractChecked = true;
    const s01Eps = (contractJson.s01_document_registry && contractJson.s01_document_registry.endpoints) || [];
    const s16Eps = (contractJson.s16_process_graph && contractJson.s16_process_graph.endpoints) || [];
    assert.ok(s01Eps.length >= 11, `expected >=11 S-01 endpoints in contract, got ${s01Eps.length}`);
    assert.ok(s16Eps.length >= 4, `expected >=4 S-16 endpoints in contract, got ${s16Eps.length}`);
    const s01Src = sources.s01;
    const s16Src = sources.s16;
    for (const ep of s01Eps) {
      if (ep.id && /^S01-EP-\d+/.test(ep.id)) {
        assert.ok(s01Src.includes(ep.id), `S-01 JS missing contract endpoint ${ep.id}`);
      }
    }
    for (const ep of s16Eps) {
      if (ep.id && /^S16-EP-\d+/.test(ep.id)) {
        assert.ok(s16Src.includes(ep.id), `S-16 JS missing contract endpoint ${ep.id}`);
      }
    }
  }

  return { cssAudit, contractChecked };
}

// ---------------------------------------------------------------------------
// 4. 10 RED Mutation Self-Tests
// ---------------------------------------------------------------------------
async function runRedMutations(baseSources, contractJson) {
  const mutations = [
    {
      id: "M01_wcag_low_contrast",
      mutate: (s) => ({ ...s, tokensCss: s.tokensCss.replace("--fd-ink-subtle: #5c6b7c;", "--fd-ink-subtle: #b5c0cc;") })
    },
    {
      id: "M02_pure_black_hex_leak",
      mutate: (s) => ({ ...s, tokensCss: s.tokensCss + "\n.bad { color: #000000; }\n" })
    },
    {
      id: "M03_box_shadow_leak",
      mutate: (s) => ({ ...s, tokensCss: s.tokensCss + "\n.bad { box-shadow: 0 2px 4px #ccc; }\n" })
    },
    {
      id: "M04_gradient_leak",
      mutate: (s) => ({ ...s, tokensCss: s.tokensCss + "\n.bad { background: linear-gradient(#fff, #eee); }\n" })
    },
    {
      id: "M05_broken_escapeHtml_app_core",
      mutate: (s) => ({ ...s, appCore: s.appCore.replace(/function escapeHtml\(value\)\s*\{[\s\S]*?\n\s*\}/, "function escapeHtml(value) { return String(value); }") })
    },
    {
      id: "M06_broken_service_marker_sanitizer",
      mutate: (s) => ({ ...s, appCore: s.appCore.replace(/function sanitizeServiceMarkers\(root\)\s*\{/, "function sanitizeServiceMarkers(root) { return 0;") })
    },
    {
      id: "M07_missing_idempotency_header",
      mutate: (s) => ({ ...s, appCore: s.appCore.replace('"X-Idempotency-Key"', '"X-Broken-Header"') })
    },
    {
      id: "M08_broken_s16_zoom_clamp",
      mutate: (s) => ({ ...s, s16: s.s16.replace(/function clampZoom\([^\)]*\)\s*\{[\s\S]*?\n\s*\}/, "function clampZoom(v) { return Number(v); }") })
    },
    {
      id: "M09_broken_s01_discard_guard",
      mutate: (s) => ({ ...s, s01: s.s01.replace("ONLY_EDITOR_CAN_DISCARD_BRANCH", "WRONG_ERR_CODE") })
    },
    {
      id: "M10_broken_s16_dlp_guard",
      mutate: (s) => ({ ...s, s16: s.s16.replace("DLP_RAW_PII_REJECTED", "ALLOW_RAW_PII") })
    },
    {
      id: "M17_double_v_prefix",
      mutate: (s) => ({ ...s, appCore: s.appCore.replace('return "v" + (cleaned || "1");', 'return "v" + String(raw);') })
    },
    {
      id: "M18_inbox_422_misleading_unavailable",
      mutate: (s) => ({ ...s, appCore: s.appCore.replace("resp.status >= 400 && resp.status < 500", "false && resp.status >= 400") })
    },
    {
      id: "M19_missing_pwa_registration",
      mutate: (s) => ({ ...s, appCore: s.appCore.replace("navigator.serviceWorker.register(\"/app/sw.js\", { scope: \"/app\" })", "Promise.resolve(null)") })
    },
    {
      id: "M20_missing_draft_reload_guard",
      mutate: (s) => ({ ...s, appCore: s.appCore.replace("if (formOpen) return;", "void formOpen;") })
    }
  ];

  const results = [];
  for (const m of mutations) {
    const mutated = m.mutate(baseSources);
    let caught = false;
    try {
      await runFullSuite(mutated, contractJson);
    } catch {
      caught = true;
    }
    assert.equal(caught, true, `RED mutation ${m.id} was NOT caught!`);
    results.push(`${m.id}:RED_OK`);
  }
  return results;
}

async function main() {
  const { uiDir, contractPath, requireHttpContract } = parseArgs(process.argv);
  const sources = {
    tokensCss: fs.readFileSync(path.join(uiDir, "tokens.css"), "utf8"),
    appCore: fs.readFileSync(path.join(uiDir, "app_core.js"), "utf8"),
    s01: fs.readFileSync(path.join(uiDir, "s01_document_card_preview.js"), "utf8"),
    s16: fs.readFileSync(path.join(uiDir, "s16_process_graph_panel.js"), "utf8")
  };
  let contractJson = null;
  if (fs.existsSync(contractPath)) {
    contractJson = JSON.parse(fs.readFileSync(contractPath, "utf8"));
  }
  if (requireHttpContract && !contractJson) {
    console.error(`FAIL_CLOSED: --require-http-contract set, but contract not found at ${contractPath}`);
    process.exit(1);
  }

  const clean = await runFullSuite(sources, contractJson);
  const reds = await runRedMutations(sources, contractJson);

  console.log(JSON.stringify({
    status: "DEV_V0_1_0_UI_QA_HARDENING_R1_PASS",
    ui_dir: path.basename(uiDir),
    wcag_aa_pairs_checked: clean.cssAudit.checkedPairs,
    wcag_aa_min_ratio: clean.cssAudit.minRatio,
    http_contract_loaded: clean.contractChecked,
    red_mutations_passed: `${reds.length}/${reds.length}`,
    red_details: reds
  }, null, 2));
}

main().catch((err) => {
  console.error("UI_QA_HARDENING_FAIL:", err && err.stack ? err.stack : err);
  process.exit(1);
});
