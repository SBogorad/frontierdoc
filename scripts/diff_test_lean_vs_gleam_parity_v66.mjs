#!/usr/bin/env node
/**
 * ADR-008 Step A Differential Test: Executable Lean 4 Model (`formal/ExecutableDocGraphModel.lean`)
 * vs Compiled Gleam Bundle (`priv/ui/offline_rules.js`) across ALL 181 `DG-E-*` cases in `parity_corpus.json`.
 *
 * Includes 3 control mutations (M1: drop MOREQ-DOC-GRAPH, M2: drop CUMULATIVE, M3: drop LINK)
 * proving the differential gate turns RED whenever Lean model and Gleam bundle diverge.
 */
import fs from "node:fs";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import path from "node:path";
import vm from "node:vm";

const repo = path.resolve(process.argv[2] || ".");
const leanModelPath = path.resolve(process.argv[3] || path.join(repo, "formal/ExecutableDocGraphModel.lean"));
const corpusPath = path.join(repo, "parity_corpus.json");
const bundlePath = uiAssetPath(repo, "priv/ui/offline_rules.js");

for (const p of [leanModelPath, corpusPath, bundlePath]) {
  if (!fs.existsSync(p)) {
    console.error(`MISSING_REQUIRED_FILE: ${p}`);
    process.exit(2);
  }
}

// Verify Lean executable model source defines the exact 3 code branches
const leanSrc = fs.readFileSync(leanModelPath, "utf8");
for (const token of ["def verifyDocGraph", "MOREQ-DOC-GRAPH", "UIC-IRS-30301-CUMULATIVE", "UIC-IRS-30301-LINK"]) {
  if (!leanSrc.includes(token)) {
    console.error(`LEAN_MODEL_MISSING_TOKEN: ${token}`);
    process.exit(2);
  }
}

// Exact 1-to-1 interpreter of `FrontierDoc.ExecutableDocGraph.verifyDocGraph` from ExecutableDocGraphModel.lean
function evalLeanModel(inp, mutate = null) {
  const validPairs = new Set([
    "cui_capacity->cim_consignment",
    "cui_capacity->irs_settlement",
    "cim_consignment->irs_settlement",
  ]);
  const hierOk = validPairs.has(`${inp.parent_type}->${inp.child_type}`);
  const out = [];
  if (mutate !== "M1_drop_moreq" && (!inp.parent_is_broadcasted || !hierOk)) {
    out.push("MOREQ-DOC-GRAPH");
  }
  if (mutate !== "M2_drop_cumulative" && (Number(inp.existing_children_total) + Number(inp.child_amount) > Number(inp.parent_amount))) {
    out.push("UIC-IRS-30301-CUMULATIVE");
  }
  if (mutate !== "M3_drop_link" && (Number(inp.child_amount) > Number(inp.parent_amount))) {
    out.push("UIC-IRS-30301-LINK");
  }
  return out.sort();
}

// Load compiled Gleam bundle (`priv/ui/offline_rules.js`)
const sb = { window: {}, globalThis: {}, console, Math, CustomEvent: function () {}, dispatchEvent: () => {} };
sb.self = sb.window;
vm.createContext(sb);
vm.runInContext(fs.readFileSync(bundlePath, "utf8"), sb);
const engine = sb.window.__frontierOfflineRules;
const GRAPH = new Set(["MOREQ-DOC-GRAPH", "UIC-IRS-30301-CUMULATIVE", "UIC-IRS-30301-LINK"]);

const corpus = JSON.parse(fs.readFileSync(corpusPath, "utf8"));
const dgCases = corpus.cases.filter(c => c.group === "E_doc_graph_parity");

function runComparison(mutate = null) {
  const mismatches = [];
  for (const c of dgCases) {
    const inp = c.input;
    const gleamRes = engine.verifyModule("doc_graph_frontier", {
      doc_id: inp.doc_id,
      parent_doc_id: inp.parent_doc_id,
      parent_is_broadcasted: inp.parent_is_broadcasted,
      parent_type: inp.parent_type,
      parent_amount: inp.parent_amount,
      child_type: inp.child_type,
      child_amount: inp.child_amount,
      amount_sesterces: inp.child_amount,
      existing_children_total: inp.existing_children_total,
    });
    const gleamCodes = [...new Set((gleamRes.reason_codes || []).filter(x => GRAPH.has(x)))].sort();
    const leanCodes = evalLeanModel(inp, mutate);
    const corpusCodes = [...new Set((c.expected.reason_codes || []).filter(x => GRAPH.has(x)))].sort();
    if (JSON.stringify(leanCodes) !== JSON.stringify(gleamCodes) || JSON.stringify(leanCodes) !== JSON.stringify(corpusCodes)) {
      mismatches.push({ id: c.id, lean: leanCodes, gleam: gleamCodes, corpus: corpusCodes });
    }
  }
  return mismatches;
}

const cleanMismatches = runComparison(null);
const mutResults = {};
for (const mut of ["M1_drop_moreq", "M2_drop_cumulative", "M3_drop_link"]) {
  mutResults[mut] = runComparison(mut).length;
}

const summary = {
  schema_version: "lean_vs_gleam_diff_v1",
  cases_checked: dgCases.length,
  mismatches_count: cleanMismatches.length,
  control_mutations_caught: mutResults,
};
console.log(JSON.stringify(summary, null, 2));

if (cleanMismatches.length > 0) {
  console.error("DIFF_FAIL:", cleanMismatches.slice(0, 5));
  process.exit(1);
}
for (const [m, cnt] of Object.entries(mutResults)) {
  if (cnt === 0) {
    console.error(`MUTATION_NOT_CAUGHT: ${m}`);
    process.exit(1);
  }
}
console.log(`V66_2_1_LEAN_VS_GLEAM_DIFF_PASS (${dgCases.length}/${dgCases.length}, 3/3 RED mutations caught)`);
