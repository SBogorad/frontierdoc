import assert from "node:assert/strict";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const api = require("../priv/ui/sync_settings_panel.js");

function makeStorage() {
  const m = new Map();
  return {
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => m.set(k, String(v)),
    removeItem: (k) => m.delete(k),
  };
}

const s = makeStorage();
assert.equal(api.readSyncSettings(s).mode, "offline_only");

const bad = api.saveSyncSettings(s, "ftp://bad-host", "tok1");
assert.equal(bad.ok, false);

const ok = api.saveSyncSettings(s, "http://192.168.1.5:4000///", "secret-token");
assert.equal(ok.ok, true);
assert.equal(ok.mode, "sync_enabled");
assert.equal(ok.url, "http://192.168.1.5:4000");
assert.equal(s.getItem(api.TOKEN_KEY), "secret-token");

const reset = api.saveSyncSettings(s, "", "");
assert.equal(reset.mode, "offline_only");
assert.equal(s.getItem(api.URL_KEY), null);
assert.equal(s.getItem(api.TOKEN_KEY), null);

console.log("SYNC_SETTINGS_PANEL_TEST_OK (4/4)");
