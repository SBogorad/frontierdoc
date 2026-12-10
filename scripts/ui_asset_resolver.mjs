// Resolve FrontierDoc UI assets after the v0.1.0 Archimedes priv/ui/ slimming.
// Historical data lives in priv/historical_1885/; the APK static tree is a
// read-only mirror of shipped UI assets. Legacy priv/ui paths are only a fallback.
import fs from "node:fs";
import path from "node:path";

export const UI_LEGACY = "priv/ui";
export const UI_HISTORICAL = "priv/historical_1885";
export const UI_APK_STATIC = "deploy/mobile/public/app/static";

const NON_UI_PREFIXES = [
  "site/", "deploy/", "contracts/", "config/", "lib/", "test/",
  "formal/", "scripts/", "docs/", "priv/static/",
];

const HISTORICAL_PREFIXES = [
  "bpmn/",
  "map/",
  "fulltexts/",
  "correspondence_by_rank_v64_3.json",
  "imperial_showcase_",
  "imperial_year_1885_",
  "mps_graph_topology_v64.json",
  "mps_living_history_v64.js",
  "mps_monte_carlo_profiles_v62.json",
  "historical_bpmn_canvas_v66_5.js",
  "math_lab_v66_6.html",
];

export function normalizeUiRel(rel) {
  let s = String(rel).replace(/\\/g, "/").trim();
  while (s.startsWith("./")) s = s.slice(2);
  for (const prefix of [UI_LEGACY + "/", UI_HISTORICAL + "/", UI_APK_STATIC + "/"]) {
    if (s.startsWith(prefix)) return s.slice(prefix.length);
  }
  return s;
}

export function isHistoricalUiRel(rel) {
  const s = normalizeUiRel(rel);
  return HISTORICAL_PREFIXES.some((p) => s.startsWith(p));
}

function indexAlias(root, rel) {
  // ADR-010: priv/ui/index.html was retired; the Calm UI entry is app.html.
  return normalizeUiRel(rel) === "index.html"
    ? path.resolve(root, UI_LEGACY, "app.html")
    : null;
}

export function uiAssetCandidates(root, rel) {
  const s = normalizeUiRel(rel);
  if (NON_UI_PREFIXES.some((p) => s.startsWith(p))) {
    const candidate = path.resolve(root, s);
    return fs.existsSync(candidate) ? [candidate] : [];
  }
  const bases = isHistoricalUiRel(s)
    ? [UI_HISTORICAL, UI_LEGACY, UI_APK_STATIC]
    : [UI_LEGACY, UI_APK_STATIC];
  return bases.map((b) => path.resolve(root, b, s)).filter((p) => fs.existsSync(p));
}

export function uiAssetPath(root, rel) {
  const alias = indexAlias(root, rel);
  if (alias && fs.existsSync(alias)) return alias;
  const found = uiAssetCandidates(root, rel);
  if (found.length) return found[0];
  const s = normalizeUiRel(rel);
  if (NON_UI_PREFIXES.some((p) => s.startsWith(p))) return path.resolve(root, s);
  const base = isHistoricalUiRel(s) ? UI_HISTORICAL : UI_LEGACY;
  return path.resolve(root, base, s);
}

export function uiAssetRel(rel) {
  const s = normalizeUiRel(rel);
  return (isHistoricalUiRel(s) ? UI_HISTORICAL : UI_LEGACY) + "/" + s;
}
