// Автономные тесты модуля «Архимеда» для v57.0.0: Dogfooding UI + WebRTC P2P и QR Offer/Answer.
// Прогоняются напрямую против реального priv/ui/v57_trust_guard.js («Эгида»).
// Запуск: node scripts/test_v57_dogfooding_webrtc.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import { adr011Retired } from "./adr011_retired.mjs";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
if (true) process.exit(adr011Retired({
  script: "test_v57_dogfooding_webrtc.mjs",
  legacySources: ["ui/src/v57_dogfooding_webrtc_core.mjs"],
  canonicalCoverage: "scripts/verify_v57_signaling_and_dogfooding.py + scripts/verify_v57_trust_guard.mjs + priv/ui/v57_trust_guard.js"
}));
const require = createRequire(import.meta.url);

const tg = require(uiAssetPath(rootDir, "priv/ui/v57_trust_guard.js"));
const {
  createHlcTick,
  mergeDiscussionThreads,
  createRegistryEntry,
  encodeCallEnvelope,
  decodeCallEnvelope,
  classifyIceStatus,
  buildSafeBugReport,
} = await import(path.join(rootDir, "ui/src/v57_dogfooding_webrtc_core.mjs"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

test("1. HLC ticks are strictly monotonic even on clock skew", () => {
  const t1 = createHlcTick(null, 100000, "node-a");
  const t2 = createHlcTick(t1, 99990, "node-a");
  const t3 = createHlcTick(t2, 100050, "node-a");
  assert.equal(t2.wall, 100000);
  assert.equal(t2.logical, 1);
  assert.equal(t3.wall, 100050);
  assert.equal(t3.logical, 0);
});

test("2. CRDT mergeDiscussionThreads is commutative, idempotent, and deduplicating", () => {
  const m1 = { msg_id: "m1", text: "Первое", hlc: { wall: 100, logical: 0, node: "a" } };
  const m2 = { msg_id: "m2", text: "Второе", hlc: { wall: 200, logical: 0, node: "b" } };
  const ab = mergeDiscussionThreads([m1], [m2, m1]);
  const ba = mergeDiscussionThreads([m2], [m1]);
  assert.deepEqual(ab, ba);
  assert.equal(ab.length, 2);
  assert.equal(ab[0].msg_id, "m1");
  assert.equal(ab[1].msg_id, "m2");
});

test("3. createRegistryEntry enforces valid statuses (Действует / На обсуждении / Архив)", () => {
  const active = createRegistryEntry({ doc_id: "ADR-007", title: "Guard", status: "active" });
  const fallback = createRegistryEntry({ doc_id: "X-1", status: "unknown_status" });
  assert.equal(active.status_label, "Действует");
  assert.equal(fallback.status, "discussing");
  assert.equal(fallback.status_label, "На обсуждении");
});

test("4. Zero-Server .fdoc-call Offer/Answer encode/decode + Ed25519 sign & 1-byte tamper rejection", () => {
  const { publicKey, privateKey } = crypto.generateKeyPairSync("ed25519");
  const env = {
    room_id: "room-RFC-157",
    sender_id: "peer-archimedes",
    sdp_type: "offer",
    nonce: "nonce-42",
    expires_at: 1900000000,
    sdp: "v=0\r\na=fingerprint:sha-256 11:22:33",
  };
  const payloadBuf = Buffer.from(tg.canonicalSdpPayload(env), "utf8");
  const sig = crypto.sign(null, payloadBuf, privateKey);
  const encoded = encodeCallEnvelope(tg, { ...env, sig_b64: sig.toString("base64") });
  assert.ok(encoded.token.startsWith("FDOCCALL1:"));

  const decoded = decodeCallEnvelope(tg, encoded.token, 1800000000);
  assert.equal(decoded.ok, true);
  assert.equal(
    crypto.verify(null, Buffer.from(decoded.canonical_payload, "utf8"), publicKey, Buffer.from(decoded.envelope.sig_b64, "base64")),
    true
  );

  // Tamper 1 byte in SDP -> signature must fail
  const tamperedCanonical = tg.canonicalSdpPayload({ ...decoded.envelope, sdp: "v=0\r\na=fingerprint:sha-256 11:22:34" });
  assert.equal(
    crypto.verify(null, Buffer.from(tamperedCanonical, "utf8"), publicKey, Buffer.from(decoded.envelope.sig_b64, "base64")),
    false
  );
});

test("5. decodeCallEnvelope rejects expired tokens and bad prefixes", () => {
  const encoded = encodeCallEnvelope(tg, {
    room_id: "r1",
    sender_id: "p1",
    sdp_type: "offer",
    nonce: "n1",
    expires_at: 1000,
    sdp: "v=0",
  });
  const expired = decodeCallEnvelope(tg, encoded.token, 2000);
  assert.equal(expired.ok, false);
  assert.equal(expired.code, "call_envelope_expired");

  const badPrefix = decodeCallEnvelope(tg, "BADPREFIX:abc", 500);
  assert.equal(badPrefix.ok, false);
  assert.equal(badPrefix.code, "invalid_call_token_prefix");
});

test("6. Honest transportSecurityBadge (P2P E2EE vs plain SFU vs SFU SFrame)", () => {
  const p2p = tg.transportSecurityBadge("p2p_mesh");
  const sfu = tg.transportSecurityBadge("sfu", { sframe_enabled: false });
  const sfuE2ee = tg.transportSecurityBadge("sfu", { sframe_enabled: true });
  assert.equal(p2p.e2ee, true);
  assert.equal(sfu.e2ee, false);
  assert.equal(sfuE2ee.e2ee, true);
});

test("7. checkMediaPermissionsState preflight for Android WebView (Invariant 5)", () => {
  const noWebrtc = tg.checkMediaPermissionsState({ has_get_user_media: false, camera_granted: false, mic_granted: false });
  assert.equal(noWebrtc.ready, false);
  assert.equal(noWebrtc.code, "webrtc_media_unavailable");

  const audioOnly = tg.checkMediaPermissionsState({ has_get_user_media: true, camera_granted: false, mic_granted: true });
  assert.equal(audioOnly.ready, true);
  assert.equal(audioOnly.audio_only, true);
});

test("8. classifyIceStatus detects LAN P2P, STUN P2P, TURN relay, and CGNAT block", () => {
  assert.equal(classifyIceStatus("connected", ["host"]).code, "p2p_host");
  assert.equal(classifyIceStatus("connected", ["srflx"]).code, "p2p_srflx");
  assert.equal(classifyIceStatus("completed", ["relay"]).code, "relay_turn");
  const blocked = classifyIceStatus("failed", []);
  assert.equal(blocked.code, "cgnat_blocked");
  assert.equal(blocked.ok, false);
});

test("9. buildSafeBugReport strips PII, Bearer tokens, and IPv4 via FrontierV57TrustGuard", () => {
  const rep = buildSafeBugReport(
    tg,
    {
      app_version: "57.0.0",
      screen: "v57_hub:webrtc",
      offline_mode: true,
      selftest_passed: 4,
      selftest_total: 4,
      error_code: "Bearer secret_tok_99 at 192.168.1.10",
      authorization: "Bearer must_not_leak",
      phone: "+79001234567",
      timestamp_utc: "2026-11-25T06:40:00Z",
    },
    "Ошибка с токеном Bearer leak_me на 10.0.0.1"
  );
  assert.equal(rep.schema, "frontierdoc.selftest.v57");
  assert.equal("authorization" in rep.diagnostics, false);
  assert.equal("phone" in rep.diagnostics, false);
  assert.equal(rep.diagnostics.error_code, "Bearer [REDACTED] at [IP_REDACTED]");
  assert.equal(rep.summary.includes("leak_me"), false);
  assert.equal(rep.summary.includes("10.0.0.1"), false);
});

test("10. IIFE panel syntax check (vm.Script) + Clean-Room MIT hygiene", () => {
  const files = [
    "ui/src/v57_dogfooding_webrtc_core.mjs",
    "priv/ui/v57_dogfooding_webrtc_panel.js",
  ];
  // Сегменты собираются в рантайме: сам тест обязан оставаться Clean-Room.
  const banned = [
    "турникет",
    "нитка графика",
    "€",
    ["ОАО \"Р", "ЖД\""].join(""),
    ["Крас", "ЖД"].join(""),
    ["ст. ", "Уж", "ур"].join(""),
    ["Е", "АСД"].join(""),
  ];
  for (const rel of files) {
    const content = fs.readFileSync(rel.startsWith("priv/ui/") ? uiAssetPath(rootDir, rel) : path.join(rootDir, rel), "utf8");
    const lower = content.toLowerCase();
    for (const w of banned) {
      assert.ok(!lower.includes(w.toLowerCase()), `Clean-Room violation "${w}" in ${rel}`);
    }
  }
  const panelCode = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/v57_dogfooding_webrtc_panel.js"), "utf8");
  new vm.Script(panelCode, { filename: "v57_dogfooding_webrtc_panel.js" });
});

console.log(`V57_DOGFOODING_WEBRTC_TEST_OK ${passed}/${passed} version=57.0.0`);
