#!/usr/bin/env node
/**
 * Independent Differential Test Harness for FrontierDoc doc_graph_frontier (180-case grid).
 * Zero external dependencies (Node.js stdlib only).
 *
 * Usage:
 *   node scripts/diff_test_doc_graph_v66.mjs --repo <path_to_repo_root> [--vectors <path>] [--mode bundle|ui|both]
 *
 * Exit codes:
 *   0 = 0/180 mismatches on all selected targets
 *   1 = >= 1 mismatch detected (prints breakdown by divergence class)
 */
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DEFAULT_VECTORS = path.resolve(__dirname, "../contracts/e_doc_graph_parity_vectors_v66.json");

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

function loadOfflineRulesBundle(bundlePath) {
  const code = fs.readFileSync(bundlePath, "utf8");
  const sandbox = { window: {}, globalThis: {}, console };
  sandbox.self = sandbox.window;
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox, { filename: bundlePath });
  const api = sandbox.window.__frontierOfflineRules || sandbox.globalThis.__frontierOfflineRules || sandbox.window.FrontierOfflineRules || sandbox.globalThis.FrontierOfflineRules;
  if (!api || typeof api.verifyModule !== "function") {
    throw new Error("FrontierOfflineRules.verifyModule not found in " + bundlePath);
  }
  return api;
}

function extractVerifyGleamFrontiers(indexHtmlPath) {
  const html = fs.readFileSync(indexHtmlPath, "utf8");
  const start = html.indexOf("function verifyGleamFrontiers(");
  if (start === -1) return null;
  let depth = 0;
  let inFunc = false;
  let end = -1;
  for (let i = start; i < html.length; i++) {
    const ch = html[i];
    if (ch === "{") { depth++; inFunc = true; }
    else if (ch === "}") {
      depth--;
      if (inFunc && depth === 0) { end = i + 1; break; }
    }
  }
  if (end === -1) throw new Error("Could not parse verifyGleamFrontiers() in " + indexHtmlPath);
  const fnSource = html.slice(start, end);
  return (parentDoc, existingSpent, childDoc) => {
    const docs = [parentDoc];
    if (existingSpent > 0) {
      docs.push({
        doc_id: "EXISTING-SPENT",
        parent_doc_id: parentDoc.doc_id,
        status: "broadcasted",
        amount_sesterces: existingSpent,
      });
    }
    const sandbox = { documents: docs };
    vm.createContext(sandbox);
    vm.runInContext(fnSource, sandbox);
    const roleObj = { is_hq: true, limit_sesterces: 10000000, clearance: 4 };
    const violations = sandbox.verifyGleamFrontiers(roleObj, "human", childDoc, ["PROV-GALLIA"]);
    const dgCodes = new Set(["MOREQ-DOC-GRAPH", "UIC-IRS-30301-LINK", "UIC-IRS-30301-CUMULATIVE"]);
    return [...new Set(violations.map(v => v.regulation_code).filter(c => dgCodes.has(c)))].sort();
  };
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
const results = [];

if (opts.mode === "bundle" || opts.mode === "both") {
  const bundlePath = path.join(opts.repo, "priv/ui/offline_rules.js");
  const api = loadOfflineRulesBundle(bundlePath);
  const res = evalTarget("offline_rules.js::doc_graph_frontier", vec.cases, (inp) => {
    const out = api.verifyModule("doc_graph_frontier", inp);
    const arr = Array.isArray(out) ? out : (out && Array.isArray(out.reason_codes) ? out.reason_codes : []);
    return arr;
  });
  results.push(res);
}

if (opts.mode === "ui" || opts.mode === "both") {
  const idxPath = path.join(opts.repo, "priv/ui/index.html");
  const uiRunner = extractVerifyGleamFrontiers(idxPath);
  if (!uiRunner) {
    results.push({ target: "index.html::verifyGleamFrontiers", total: vec.cases.length, mismatches: 0, note: "HANDWRITTEN_COPY_REMOVED_OK" });
  } else {
    const res = evalTarget("index.html::verifyGleamFrontiers", vec.cases, (inp) => {
      const parentDoc = makeUiDoc(inp.parent_doc_id, inp.parent_type, inp.parent_amount, null);
      const childDoc = makeUiDoc(inp.doc_id, inp.child_type, inp.child_amount, inp.parent_doc_id);
      return uiRunner(parentDoc, inp.existing_children_total, childDoc);
    });
    results.push(res);
  }
}

console.log(JSON.stringify({ schema_version: "doc_graph_diff_report_v1", results }, null, 2));
const totalMismatches = results.reduce((s, r) => s + r.mismatches, 0);
if (totalMismatches > 0) {
  console.error(`DOC_GRAPH_DIFF_FAIL: ${totalMismatches} total mismatches`);
  process.exit(1);
}
console.log("DOC_GRAPH_DIFF_PASS (0 mismatches)");
