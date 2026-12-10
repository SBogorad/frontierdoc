// ADR-011: the legacy `ui/` Gleam + vanilla-JS frontend is retired as a source.
// `packages/ui_lustre/` is the single canonical UI source; its browser bundle is
// `priv/ui/lustre/frontierdoc_ui.js`. Legacy-only test bodies that operate on
// `ui/src/**` are reported as retired instead of silently skipped, and they name
// the canonical verifier contract that now carries the equivalent coverage.
export function adr011Retired({ script, legacySources, canonicalCoverage }) {
  const lines = [
    `ADR-011 LEGACY_UI_RETIRED: ${script}`,
    "  reason: old ui/ frontend stack retired; packages/ui_lustre/ is the only UI source.",
    `  retired sources: ${legacySources.join(", ")}`,
    `  equivalent coverage: ${canonicalCoverage}`,
    "  verdict: ADR011_RETIRED_OK (legacy-only assertions not executed)",
  ];
  console.log(lines.join("\n"));
  return 0;
}
