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

const locationLike = { origin: "https://app.example.org" };
const s = makeStorage();
assert.equal(api.readSyncSettings(s, { location: locationLike }).mode, "offline_only");

const bad = api.saveSyncSettings(s, "ftp://bad-host", "tok1", { location: locationLike });
assert.equal(bad.ok, false);

// HTTPS same-origin is accepted and normalized (trailing slashes removed).
const ok = api.saveSyncSettings(s, "https://app.example.org:443///", "secret-token", { location: locationLike });
assert.equal(ok.ok, true);
assert.equal(ok.mode, "sync_enabled");
assert.equal(ok.url, "https://app.example.org");
assert.equal(ok.allowBearer, true);
assert.equal(s.getItem(api.TOKEN_KEY), "secret-token");

// Plain HTTP on a non-loopback host is rejected even when explicitly requested.
const insecure = api.saveSyncSettings(s, "http://192.168.1.5:4000", "secret-token", { location: locationLike });
assert.equal(insecure.ok, false);

const reset = api.saveSyncSettings(s, "", "", { location: locationLike });
assert.equal(reset.mode, "offline_only");
assert.equal(s.getItem(api.URL_KEY), null);
assert.equal(s.getItem(api.TOKEN_KEY), null);

console.log("SYNC_SETTINGS_PANEL_TEST_OK (6/6)");
