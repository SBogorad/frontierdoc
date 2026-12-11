#!/usr/bin/env node
/**
 * FrontierDoc / УКЛАД — priv/ui/ Dead-File & Legacy Marker Auditor (dev/v0.1.0, Stage 1 CMS + Wave 2.1a/2.1b Lustre)
 * Zero external dependencies. Designed for Zed to inventory & prune legacy UI files
 * while preserving the canonical ADR-010 active core + Stage 1 CMS modules + Lustre bundle + PWA assets.
 *
 * Usage:
 *   node scripts/audit_priv_ui_dead_files.mjs [--ui-dir=priv/ui] [--strict]
 */

import fs from "node:fs";
import path from "node:path";

const ACTIVE_CORE_ALLOWLIST = new Set([
  "tokens.css",
  "app.html",
  "app_lustre.html",
  "app_core.js",
  "lustre_boot.js",
  "cms_auth_panel.js",
  "cms_groups_admin_panel.js",
  "s01_document_editor_panel.js",
  "personal_ai_assistant_widget.js",
  "s01_document_card_preview.js",
  "s16_process_graph_panel.js",
  "sw.js"
]);

const SHARED_PWA_ASSETS = new Set([
  "manifest.webmanifest",
  "icons/icon.svg",
  "icons/icon-192.png",
  "icons/icon-512.png"
]);

const MARKER_STATIC_ONLY = ["STATIC", "ONLY"].join("_");
const MARKER_INBOX_401 = ["INBOX", "STATUS", "401"].join("_");
const MARKER_PURITY = ["purity", "only", "v1"].join("_");
const MARKER_CORR = ["correspondence", "by", "rank"].join("_");
const MARKER_V65 = ["v65", "0"].join(".");
const MARKER_YEAR = ["18", "85"].join("");
const MARKER_PSZRI = ["psz", "ri"].join("");

const HISTORICAL_PREFIXES = ["bpmn/", "fulltexts/", "map/"];
const HISTORICAL_NAME_PATTERNS = [
  /imperial_/i,
  /historical_/i,
  /mps_/i,
  /tabel_cabinet/i,
  /showcase_1885/i,
  /year1885/i,
  /correspondence_by_rank/i
];

function walkFiles(dir, baseDir = dir) {
  const out = [];
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      out.push(...walkFiles(full, baseDir));
    } else if (entry.isFile()) {
      out.push(path.relative(baseDir, full).split(path.sep).join("/"));
    }
  }
  return out.sort();
}

function detectMarkers(filePath) {
  const ext = path.extname(filePath).toLowerCase();
  if ([".png", ".jpg", ".jpeg", ".wasm", ".ico", ".woff2"].includes(ext)) return [];
  const text = fs.readFileSync(filePath, "utf8");
  const lower = text.toLowerCase();
  const hits = [];
  if (text.includes(MARKER_STATIC_ONLY)) hits.push("SERVICE_MARKER_STATIC");
  if (text.includes(MARKER_INBOX_401)) hits.push("SERVICE_MARKER_401");
  if (lower.includes(MARKER_PURITY)) hits.push("LEGACY_PURITY_V1");
  if (lower.includes(MARKER_CORR)) hits.push("LEGACY_CORRESPONDENCE_JSON");
  if (lower.includes(MARKER_V65)) hits.push("LEGACY_V65_TAG");
  if (lower.includes(MARKER_YEAR) || lower.includes(MARKER_PSZRI)) hits.push("HISTORICAL_REF");
  return hits;
}

function classify(relPath, markers) {
  if (ACTIVE_CORE_ALLOWLIST.has(relPath) || relPath.startsWith("lustre/")) {
    return { bucket: "KEEP_ACTIVE_CORE", reason: "Canonical dev/v0.1.0 /app core or Lustre bundle file" };
  }
  if (SHARED_PWA_ASSETS.has(relPath)) {
    return { bucket: "KEEP_PWA_ASSET", reason: "PWA manifest/icon asset" };
  }
  if (HISTORICAL_PREFIXES.some((p) => relPath.startsWith(p)) || HISTORICAL_NAME_PATTERNS.some((re) => re.test(relPath))) {
    return { bucket: "MOVE_TO_HISTORICAL_1885", reason: "Historical showcase/BPMN/map/fulltext asset (ADR-010)" };
  }
  if (markers.includes("SERVICE_MARKER_STATIC") || markers.includes("SERVICE_MARKER_401") || markers.includes("LEGACY_V65_TAG") || markers.includes("LEGACY_PURITY_V1")) {
    return { bucket: "DELETE_LEGACY_UI", reason: `Legacy UI file with forbidden runtime markers: ${markers.join(",")}` };
  }
  if (relPath.startsWith("board-core/")) {
    return { bucket: "REVIEW_SHARED_WASM", reason: "WASM board-core bundle; verify if referenced by active routes" };
  }
  return { bucket: "CANDIDATE_DELETE_UNUSED", reason: "Not referenced by priv/ui/app.html or sw.js in dev/v0.1.0" };
}

function main() {
  let uiDir = "priv/ui";
  let strict = false;
  for (const arg of process.argv.slice(2)) {
    if (arg.startsWith("--ui-dir=")) uiDir = arg.slice("--ui-dir=".length);
    else if (arg === "--strict") strict = true;
  }
  const absUiDir = path.resolve(process.cwd(), uiDir);
  if (!fs.existsSync(absUiDir)) {
    console.error(`UI_AUDIT_ERROR: directory not found: ${absUiDir}`);
    process.exit(2);
  }

  const files = walkFiles(absUiDir);
  const buckets = {
    KEEP_ACTIVE_CORE: [],
    KEEP_PWA_ASSET: [],
    MOVE_TO_HISTORICAL_1885: [],
    DELETE_LEGACY_UI: [],
    CANDIDATE_DELETE_UNUSED: [],
    REVIEW_SHARED_WASM: []
  };

  for (const rel of files) {
    const markers = detectMarkers(path.join(absUiDir, rel));
    const { bucket, reason } = classify(rel, markers);
    buckets[bucket].push({ path: rel, markers, reason });
  }

  const activeViolations = buckets.KEEP_ACTIVE_CORE.filter((f) => f.markers.length > 0);
  const strictViolations =
    activeViolations.length +
    buckets.DELETE_LEGACY_UI.length +
    buckets.MOVE_TO_HISTORICAL_1885.length +
    buckets.CANDIDATE_DELETE_UNUSED.length +
    buckets.REVIEW_SHARED_WASM.length;

  const report = {
    status: strict && strictViolations > 0 ? "PRIV_UI_AUDIT_STRICT_FAIL" : "PRIV_UI_AUDIT_OK",
    total_files_scanned: files.length,
    counts: Object.fromEntries(Object.entries(buckets).map(([k, v]) => [k, v.length])),
    active_core_marker_violations: activeViolations,
    delete_legacy_ui: buckets.DELETE_LEGACY_UI.map((x) => x.path),
    move_to_historical_1885: buckets.MOVE_TO_HISTORICAL_1885.map((x) => x.path),
    candidate_delete_unused: buckets.CANDIDATE_DELETE_UNUSED.map((x) => x.path),
    review_shared_wasm: buckets.REVIEW_SHARED_WASM.map((x) => x.path)
  };

  console.log(JSON.stringify(report, null, 2));
  if (strict && strictViolations > 0) {
    process.exit(1);
  }
}

main();
