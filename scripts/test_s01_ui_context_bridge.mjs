#!/usr/bin/env node
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const pkgRoot = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const bridge = require(uiAssetPath(pkgRoot, "priv/ui/s01_context_bridge.js"));

const gold1 = {
  parent_doc_id: "11111111-1111-4111-8111-111111111111",
  parent_status: "broadcasted",
  parent_amount: 500000,
  parent_legal_hold: false,
  active_mchd_003_fp: "a".repeat(64),
  broadcasted_children: [
    { doc_id: "22222222-2222-4222-8222-222222222222", amount: 150000, valid_from: 1700000000, valid_to: 1800000000 },
    { doc_id: "33333333-3333-4333-8333-333333333333", amount: 200000, valid_from: 1700000000, valid_to: 1800000000 }
  ],
  cumulative_children_amount: 350000,
  context_sha256: "88c292bf4ee76c3c95c98afa5920b1b6d1bcb386a2feda5093dfc83f4b508eb0"
};

const gold2Hold = {
  parent_doc_id: "44444444-4444-4444-8444-444444444444",
  parent_status: "legal_hold",
  parent_amount: 500000,
  parent_legal_hold: true,
  active_mchd_003_fp: "b".repeat(64),
  broadcasted_children: [],
  cumulative_children_amount: 0,
  context_sha256: "c5d14cebfe00a2eeb58d0de3ca480ee153d3ac4f00e546c9ecd8829df84f5a87"
};

const mockFetch = (status, body) => async () => ({
  status,
  json: async () => body
});

const failingFetch = async () => { throw new Error("ECONNREFUSED"); };

// Load real FrontierDocGraphBridge if --repo-root passed
const repoArgIdx = process.argv.indexOf("--repo-root");
let realDocBridge = null;
if (repoArgIdx !== -1 && process.argv[repoArgIdx + 1]) {
  const repoRoot = path.resolve(process.argv[repoArgIdx + 1]);
  const sb = { console, Math };
  sb.window = sb; sb.globalThis = sb;
  sb.CustomEvent = function () {}; sb.dispatchEvent = () => {};
  vm.createContext(sb);
  vm.runInContext(fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/offline_rules.js"), "utf8"), sb);
  vm.runInContext(fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/docgraph_bridge.js"), "utf8"), sb);
  realDocBridge = sb.FrontierDocGraphBridge;
}

const role = { role_id: "caesar", limit_sesterces: 999999999, clearance: 4, is_hq: true, unit_code: "HQ" };
const baseDoc = {
  doc_id: "NEW-S01-1",
  parent_doc_id: gold1.parent_doc_id,
  amount_sesterces: 200000, // 350000 (server) + 200000 = 550000 > 500000 parent!
  title: "Заявка на поставку",
  body_text: "x".repeat(60),
  evectio_valid: true,
  classification: "open",
  payload: { type: "cim_consignment", axle_x10: 100, is_rid: false, un_code: "" }
};

// Stale local memory claims 0 broadcasted children (would wrongly allow 200000 <= 500000!)
const staleLocalDocs = [
  { doc_id: gold1.parent_doc_id, status: "broadcasted", amount_sesterces: 500000, payload: { type: "cui_capacity" } }
];

// 1. Golden SHA-256 verification
assert.equal(bridge.validateServerParentContext(gold1).ok, true);
assert.equal(bridge.validateServerParentContext(gold2Hold).ok, true);

// 2. Online mode: server_s01 wins over stale local UI memory + marker set
const resOnline = await bridge.resolveParentContext(baseDoc, staleLocalDocs, { fetchImpl: mockFetch(200, gold1) });
assert.equal(resOnline.source, "server_s01");
assert.equal(resOnline.context_sha256, gold1.context_sha256);
assert.equal(resOnline.marker["data-context-source"], "server_s01");
assert.equal(resOnline.marker["data-context-sha256"], gold1.context_sha256);
assert.equal(resOnline.synthetic_documents.length, 3); // parent + 2 broadcasted children

if (realDocBridge) {
  // With real Layer I rules: server context (350k + 200k > 500k) MUST block, whereas stale local (0 + 200k <= 500k) would allow
  const vOnline = await bridge.verifyWithS01Context(baseDoc, role, "human", ["PROV-GALLIA"], staleLocalDocs, {
    fetchImpl: mockFetch(200, gold1),
    docGraphBridge: realDocBridge
  });
  assert.equal(vOnline.context_source, "server_s01");
  assert.ok(vOnline.violations.length > 0, "Expected Layer I cumulative violation using server ParentContext");
  assert.ok(vOnline.violations.some(v => String(v.regulation_code).includes("CUMULATIVE") || String(v.regulation_code).includes("30301")), JSON.stringify(vOnline.violations));
}

// 3. Online parent_legal_hold -> fail-closed PARENT_LEGAL_HOLD_BLOCKED
const holdDoc = { ...baseDoc, parent_doc_id: gold2Hold.parent_doc_id };
const vHold = await bridge.verifyWithS01Context(holdDoc, role, "human", ["PROV-GALLIA"], [], {
  fetchImpl: mockFetch(200, gold2Hold),
  docGraphBridge: realDocBridge || { verifyDocument: () => ({ violations: [] }) }
});
assert.equal(vHold.context_source, "server_s01");
assert.equal(vHold.violations[0].regulation_code, "PARENT_LEGAL_HOLD_BLOCKED");

// 4. Tampered context_sha256 -> strict fail-closed server_s01_invalid (NEVER silent offline fallback!)
const tampered = { ...gold1, context_sha256: "0".repeat(64) };
const vTampered = await bridge.verifyWithS01Context(baseDoc, role, "human", ["PROV-GALLIA"], staleLocalDocs, {
  fetchImpl: mockFetch(200, tampered),
  docGraphBridge: realDocBridge || { verifyDocument: () => ({ violations: [] }) }
});
assert.equal(vTampered.context_source, "server_s01_invalid");
assert.equal(vTampered.violations[0].regulation_code, "CONTEXT_SHA256_MISMATCH");

// 5. P6d negative child amount from server -> strict fail-closed INVALID_AMOUNT_NEGATIVE_OR_NAN
const negServer = {
  ...gold1,
  broadcasted_children: [{ doc_id: "22222222-2222-4222-8222-222222222222", amount: -900, valid_from: 1, valid_to: 2 }],
  cumulative_children_amount: -900
};
const vNeg = await bridge.verifyWithS01Context(baseDoc, role, "human", ["PROV-GALLIA"], staleLocalDocs, {
  fetchImpl: mockFetch(200, negServer),
  docGraphBridge: realDocBridge || { verifyDocument: () => ({ violations: [] }) }
});
assert.equal(vNeg.context_source, "server_s01_invalid");
assert.equal(vNeg.violations[0].regulation_code, "INVALID_AMOUNT_NEGATIVE_OR_NAN");

// 6. Offline APK / HTTP 503 / network error -> honest offline_local with explicit marker
const resApk = await bridge.resolveParentContext(baseDoc, staleLocalDocs, { offline_apk: true, fetchImpl: mockFetch(200, gold1) });
assert.equal(resApk.source, "offline_local");
assert.equal(resApk.marker["data-context-source"], "offline_local");
assert.equal(resApk.marker["data-context-fallback-reason"], "offline_apk");

const res503 = await bridge.resolveParentContext(baseDoc, staleLocalDocs, { fetchImpl: mockFetch(503, { error: "RegistryUnavailable" }) });
assert.equal(res503.source, "offline_local");
assert.equal(res503.marker["data-context-fallback-reason"], "http_503");

const resNet = await bridge.resolveParentContext(baseDoc, staleLocalDocs, { fetchImpl: failingFetch });
assert.equal(resNet.source, "offline_local");
assert.equal(resNet.marker["data-context-fallback-reason"], "network_error");

// 7. DOM marker helper check (passive attributes only)
const attrs = {};
bridge.applyContextMarker({ setAttribute: (k, v) => { attrs[k] = v; } }, resOnline);
assert.equal(attrs["data-context-source"], "server_s01");
assert.equal(attrs["data-context-sha256"], gold1.context_sha256);

console.log("S01_UI_CONTEXT_BRIDGE_TESTS_PASS (real_layer1=" + Boolean(realDocBridge) + ")");
