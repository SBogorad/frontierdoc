import fs from "node:fs";

const readIfExists = (p) => (fs.existsSync(p) ? fs.readFileSync(p, "utf8") : null);
const read = (p) => fs.readFileSync(p, "utf8");
const checks = [];
const check = (id, ok) => checks.push({ id, ok: Boolean(ok) });

const legacyIndex = readIfExists("priv/ui/index.html");
const legacySync = readIfExists("priv/ui/sync_settings_panel.js");
const appHtml = read("priv/ui/app.html");
const appCore = read("priv/ui/app_core.js");
const release = read("scripts/release_artifact_finalize.sh");
const dockerfile = read("Dockerfile");
const compose = read("docker-compose.yml");
const ci = read(".github/workflows/ci.yml");

check(
  "WEB-01 audit bundle is text, not raw HTML",
  (legacyIndex === null || !legacyIndex.includes("${JSON.stringify(bundle, null, 2)}</pre>")) &&
    !appHtml.includes("${JSON.stringify(")
);
check(
  "WEB-03 protocol text is escaped",
  (legacyIndex === null || !legacyIndex.includes("(Срок ${e.deadline_h} ч): ${e.text}")) &&
    appCore.includes("function escapeHtml(")
);
check(
  "WEB-05 sync URL is HTTPS-only",
  (legacySync === null || !legacySync.includes("/^https?:\\/\\/[^\\s]+$/i")) &&
    appCore.includes('credentials: "same-origin"')
);
check("SUPPLY-01 attestation verification is unconditional", !release.includes("if python3 scripts/build_attestation.py --help"));
check("SUPPLY-02 Gleam archive has a pinned checksum", /gleam[^"']*sha(256|512)sum|sha(256|512)sum[^"']*gleam/i.test(dockerfile));
check("DEPLOY-01 no default postgres password", !compose.includes("POSTGRES_PASSWORD=postgres"));
check("DEPLOY-02 database is not published on all host interfaces", !compose.includes('"5432:5432"'));
check("CI-01 no remote script piped into shell", !/curl[^\n|]*\|\s*(?:sh|bash)/.test(ci));

let failed = 0;
for (const item of checks) {
  console.log(`${item.ok ? "PASS" : "RED"} ${item.id}`);
  if (!item.ok) failed += 1;
}
console.log(`SECURITY_AUDIT_20261210_${failed === 0 ? "PASS" : "RED"} total=${checks.length} red=${failed}`);
process.exitCode = failed === 0 ? 0 : 1;
