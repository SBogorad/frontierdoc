// ADR-010 / Zero UI Debt: legacy sync_settings_panel.js was removed from the
// active /app UI. This gate now fails closed if the dead module or any wiring
// to it reappears, instead of testing behaviour of a file that no longer ships.
import path from "node:path";
import fs from "node:fs";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const active = path.join(root, "priv/ui");
const legacy = path.join(active, "sync_settings_panel.js");
const appHtml = fs.readFileSync(path.join(active, "app.html"), "utf8");
const jsFiles = fs.readdirSync(active).filter((f) => f.endsWith(".js"));
let checks = 0;

assert.equal(fs.existsSync(legacy), false, "Legacy priv/ui/sync_settings_panel.js must stay removed");
checks++;
assert.equal(fs.existsSync(path.join(active, "offline_shim.js")), false, "Legacy offline_shim.js must stay removed");
checks++;
for (const marker of ["sync_settings_panel", "frontierdoc_sync_token", "FRONTIER_SYNC_ALLOWED_ORIGINS"]) {
  assert.equal(appHtml.includes(marker), false, `app.html must not wire legacy sync settings (${marker})`);
  checks++;
}
for (const f of jsFiles) {
  const text = fs.readFileSync(path.join(active, f), "utf8");
  assert.equal(text.includes("sync_settings_panel"), false, `${f} must not reference removed sync settings panel`);
}
checks++;

console.log(`SYNC_SETTINGS_PANEL_TEST_OK (${checks}/6)`);
