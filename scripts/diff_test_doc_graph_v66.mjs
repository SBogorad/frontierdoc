#!/usr/bin/env node
/**
 * Independent Differential Test Harness v2 for FrontierDoc doc_graph_frontier (180-case grid + UI Bridge Probe).
 * Zero external dependencies (Node.js stdlib only).
 *
 * Fixed in v2 (per external audit by Claude):
 *   Removed the hollow HANDWRITTEN_COPY_REMOVED_OK pass. When priv/ui/docgraph_bridge.js exists,
 *   the harness actively tests the real UI bridge path:
 *     1. Smoke: document WITHOUT parent (parent_doc_id: null and undefined) MUST NOT trigger MOREQ-DOC-GRAPH.
 *     2. 180-case doc_graph grid through FrontierDocGraphBridge.verifyGleamFrontiers (with parent lookup).
 *     3. AI-agent limit parity (100000..500001) between FrontierDocGraphBridge and __frontierOfflineRules.verify().
 *
 * Usage:
 *   node scripts/diff_test_doc_graph_v66.mjs --repo <path_to_repo_root> [--vectors <path>] [--mode bundle|ui|both]
 */
import fs from "node:fs";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DEFAULT_VECTORS = path.resolve(__dirname, "../contracts/e_doc_graph_parity_vectors_v66.json");
const GRAPH_CODES = new Set(["MOREQ-DOC-GRAPH", "UIC-IRS-30301-LINK", "UIC-IRS-30301-CUMULATIVE"]);

function parseArgs(argv) {
  const opts = { repo: null, vectors: DEFAULT_VECTORS, mode: "both" };
  for (let i = 2; i < argv.length; i++) {
    if (argv[i] === "--repo" && argv[i + 1]) opts.repo = argv[++i];
    else if (argv[i] === "--vectors" && argv[i + 1]) opts.vectors = argv[++i];
    else if (argv[i] === "--mode" && argv[i + 1]) opts.mode = argv[++i];
  }
  return opts;
}

function sameSet(a, b) {
  const sa = [...new Set(a)].sort();
  const sb = [...new Set(b)].sort();
  return sa.length === sb.length && sa.every((v, i) => v === sb[i]);
}

function createBundleSandbox(bundlePath, bridgePath = null) {
  const code = fs.readFileSync(bundlePath, "utf8");
  const sandbox = { window: {}, globalThis: {}, console, Math, CustomEvent: function () {}, dispatchEvent: () => {} };
  sandbox.self = sandbox.window;
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox, { filename: bundlePath });
  if (bridgePath && fs.existsSync(bridgePath)) {
    const bcode = fs.readFileSync(bridgePath, "utf8");
    vm.runInContext(bcode, sandbox, { filename: bridgePath });
  }
  const api = sandbox.window.__frontierOfflineRules || sandbox.globalThis.__frontierOfflineRules;
  if (!api || typeof api.verifyModule !== "function") {
    throw new Error("__frontierOfflineRules.verifyModule not found in " + bundlePath);
  }
  const bridge = sandbox.window.FrontierDocGraphBridge || sandbox.globalThis.FrontierDocGraphBridge || null;
  return { sandbox, api, bridge };
}

function makeUiDoc(docId, docType, amount, parentId = null) {
  let payload;
  if (docType === "cui_capacity") {
    payload = { type: "cui_capacity", corridor: "NORTH", util_pct: 50, headway_min: 10 };
  } else if (docType === "cim_consignment") {
    payload = { type: "cim_consignment", axle_x10: 200, is_rid: false, un_code: "" };
  } else {
    payload = { type: "irs_settlement", contract_max: 10000000 };
  }
  return {
    doc_id: docId,
    parent_doc_id: parentId,
    status: "broadcasted",
    evectio_valid: true,
    amount_sesterces: amount,
    title: "Контрольный документ паритета графа",
    body_text: "Достаточно длинный корректный текст контрольного документа для прохождения базовых реквизитов.",
    classification: "public",
    payload,
  };
}

function evalTarget(name, cases, fn) {
  let mismatches = 0;
  const classes = {};
  for (const c of cases) {
    const got = [...new Set(fn(c.input))].sort();
    const exp = [...new Set(c.expected.reason_codes)].sort();
    if (!sameSet(got, exp)) {
      mismatches++;
      const key = `expected=[${exp.join(",")}] vs got=[${got.join(",")}]`;
      classes[key] = (classes[key] || 0) + 1;
    }
  }
  return { target: name, total: cases.length, mismatches, breakdown: classes };
}

const opts = parseArgs(process.argv);
if (!opts.repo) {
  console.error("Usage: node diff_test_doc_graph_v66.mjs --repo <repo_root> [--vectors <json>] [--mode bundle|ui|both]");
  process.exit(2);
}

const vec = JSON.parse(fs.readFileSync(opts.vectors, "utf8"));
const bundlePath = uiAssetPath(opts.repo, "priv/ui/offline_rules.js");
const bridgePath = uiAssetPath(opts.repo, "priv/ui/docgraph_bridge.js");
const { sandbox, api, bridge } = createBundleSandbox(bundlePath, bridgePath);
const results = [];

if (opts.mode === "bundle" || opts.mode === "both") {
  const res = evalTarget("offline_rules.js::doc_graph_frontier", vec.cases, (inp) => {
    const out = api.verifyModule("doc_graph_frontier", inp);
    const arr = Array.isArray(out) ? out : (out && Array.isArray(out.reason_codes) ? out.reason_codes : []);
    return arr.filter((c) => GRAPH_CODES.has(c));
  });
  results.push(res);
}

if (opts.mode === "ui" || opts.mode === "both") {
  if (!bridge || typeof bridge.verifyGleamFrontiers !== "function") {
    results.push({
      target: "docgraph_bridge.js::verifyGleamFrontiers",
      total: vec.cases.length,
      mismatches: vec.cases.length,
      error: "MISSING_DOCGRAPH_BRIDGE: priv/ui/docgraph_bridge.js is required (no hollow pass allowed)",
    });
  } else {
    const roleObj = { role_id: "caesar", is_hq: true, limit_sesterces: 1000000000, clearance: 4, unit_code: "HQ" };

    // 1. Smoke: document without parent (null & undefined) MUST pass with [] graph codes
    const docNull = makeUiDoc("DOC-0001", "cim_consignment", 500, null);
    const docUndef = makeUiDoc("DOC-0002", "cim_consignment", 500, undefined);
    delete docUndef.parent_doc_id;
    const nullCodes = bridge.verifyGleamFrontiers(roleObj, "human", docNull, ["PROV-GALLIA"]).map((v) => v.regulation_code).filter((c) => GRAPH_CODES.has(c));
    const undefCodes = bridge.verifyGleamFrontiers(roleObj, "human", docUndef, ["PROV-GALLIA"]).map((v) => v.regulation_code).filter((c) => GRAPH_CODES.has(c));
    results.push({
      target: "docgraph_bridge.js::no_parent_smoke",
      total: 2,
      mismatches: (nullCodes.length ? 1 : 0) + (undefCodes.length ? 1 : 0),
      details: { parent_null: nullCodes, parent_undefined: undefCodes },
    });

    // 2. 180-case grid through bridge (providing documents array in sandbox & on doc for bridge lookup)
    const gridRes = evalTarget("docgraph_bridge.js::doc_graph_180", vec.cases, (inp) => {
      const parentDoc = makeUiDoc(inp.parent_doc_id, inp.parent_type, inp.parent_amount, null);
      const childDoc = makeUiDoc(inp.doc_id, inp.child_type, inp.child_amount, inp.parent_doc_id);
      const docs = [parentDoc];
      if (inp.existing_children_total > 0) {
        docs.push(makeUiDoc("EXISTING-SPENT", "cim_consignment", inp.existing_children_total, inp.parent_doc_id));
      }
      sandbox.documents = docs;
      const out = bridge.verifyGleamFrontiers(roleObj, "human", childDoc, ["PROV-GALLIA"], docs);
      return out.map((v) => v.regulation_code).filter((c) => GRAPH_CODES.has(c));
    });
    results.push(gridRes);

    // 3. AI-agent limit parity between bridge and bundle.verify()
    if (typeof api.verify === "function") {
      const amounts = [100000, 100001, 300000, 500000, 500001];
      let aiDiff = 0;
      const aiRows = [];
      for (const amt of amounts) {
        const d = makeUiDoc("DOC-AI-1", "cim_consignment", amt, null);
        const uiBlk = bridge.verifyGleamFrontiers(roleObj, "ai_agent", d, ["PROV-GALLIA"]).some((v) => v.regulation_code === "NIST-RBAC-LIMIT");
        const bOut = api.verify({ doc_id: d.doc_id, title: d.title, body_text: d.body_text, amount_sesterces: amt, role_id: "caesar", actor_kind: "ai_agent" });
        const bBlk = (bOut.reason_codes || []).includes("NIST-RBAC-LIMIT");
        if (uiBlk !== bBlk) aiDiff++;
        aiRows.push({ amount: amt, bridge_blocks: uiBlk, bundle_verify_blocks: bBlk });
      }
      results.push({ target: "docgraph_bridge.js::ai_limit_parity", total: amounts.length, mismatches: aiDiff, rows: aiRows });
    }
  }
}

console.log(JSON.stringify({ schema_version: "doc_graph_diff_report_v2", results }, null, 2));
const totalMismatches = results.reduce((s, r) => s + r.mismatches, 0);
if (totalMismatches > 0) {
  console.error(`DOC_GRAPH_DIFF_V2_FAIL: ${totalMismatches} total mismatches`);
  process.exit(1);
}
console.log("DOC_GRAPH_DIFF_V2_PASS (0 mismatches)");
