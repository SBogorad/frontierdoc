import path from "node:path";
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
const uiRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
import { fileURLToPath } from "node:url";
import crypto from "node:crypto";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const tg = require(uiAssetPath(uiRoot, "priv/ui/v57_trust_guard.js"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS: ${name}`);
}

test("1. Canonical SDP Ed25519 sign & tamper rejection", () => {
  const { publicKey, privateKey } = crypto.generateKeyPairSync("ed25519");
  const env = {
    room_id: "room-57",
    sender_id: "peer-a",
    sdp_type: "offer",
    nonce: "n-1",
    expires_at: 1800000060,
    sdp: "v=0\r\na=fingerprint:sha-256 AA:BB"
  };
  const payload = Buffer.from(tg.canonicalSdpPayload(env), "utf8");
  const sig = crypto.sign(null, payload, privateKey);
  assert.equal(crypto.verify(null, payload, publicKey, sig), true);

  const tampered = Buffer.from(tg.canonicalSdpPayload({ ...env, sdp: "v=0\r\na=fingerprint:sha-256 AA:BC" }), "utf8");
  assert.equal(crypto.verify(null, tampered, publicKey, sig), false);
});

test("2. Honest badge: P2P is E2EE, plain SFU is NOT E2EE", () => {
  const p2p = tg.transportSecurityBadge("p2p_mesh");
  assert.equal(p2p.e2ee, true);

  const sfuPlain = tg.transportSecurityBadge("sfu", { sframe_enabled: false });
  assert.equal(sfuPlain.e2ee, false);
  assert.equal(sfuPlain.label, "SFU (шифрование до узла)");

  const sfuSframe = tg.transportSecurityBadge("sfu", { sframe_enabled: true });
  assert.equal(sfuSframe.e2ee, true);
});

test("3. Diagnostics sanitizer strips unknown keys and redacts tokens/IPs", () => {
  const clean = tg.sanitizeDiagnostics({
    app_version: "57.0.0",
    screen: "meetings",
    error_code: "Bearer tok_xyz from 10.0.0.5",
    authorization: "Bearer secret",
    phone: "+79000000000"
  });
  assert.equal(clean.app_version, "57.0.0");
  assert.equal(clean.error_code, "Bearer [REDACTED] from [IP_REDACTED]");
  assert.equal("authorization" in clean, false);
  assert.equal("phone" in clean, false);
});

test("4. Mobile WebView media permissions preflight (Invariant 5)", () => {
  const noMic = tg.checkMediaPermissionsState({ has_get_user_media: true, camera_granted: true, mic_granted: false });
  assert.equal(noMic.ready, false);
  assert.equal(noMic.code, "mic_permission_required");

  const audioOnly = tg.checkMediaPermissionsState({ has_get_user_media: true, camera_granted: false, mic_granted: true });
  assert.equal(audioOnly.ready, true);
  assert.equal(audioOnly.audio_only, true);

  const fullAv = tg.checkMediaPermissionsState({ has_get_user_media: true, camera_granted: true, mic_granted: true });
  assert.equal(fullAv.ready, true);
  assert.equal(fullAv.code, "av_ready");
});

console.log(`V57_TRUST_GUARD_TEST_OK ${passed}/${passed}`);
