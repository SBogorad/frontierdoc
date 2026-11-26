/* FrontierDoc v57.0.0 — Client Trust, Honest E2EE Badge & Diagnostics Sanitizer (Clean-Room, MIT) */
(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    root.FrontierV57TrustGuard = factory();
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  const ALLOWED_DIAG_KEYS = new Set([
    "app_version",
    "screen",
    "offline_mode",
    "selftest_passed",
    "selftest_total",
    "error_code",
    "timestamp_utc"
  ]);

  function canonicalSdpPayload(env) {
    const e = env && typeof env === "object" ? env : {};
    return [
      String(e.room_id || ""),
      String(e.sender_id || ""),
      String(e.sdp_type || ""),
      String(e.nonce || ""),
      String(e.expires_at ?? 0),
      String(e.sdp || "")
    ].join("\n");
  }

  function transportSecurityBadge(mode, opts) {
    const sframe = Boolean(opts && opts.sframe_enabled === true);
    if (mode === "p2p_mesh") {
      return { mode: "p2p_mesh", e2ee: true, label: "P2P E2EE (прямой канал)" };
    }
    if (mode === "sfu" && sframe) {
      return { mode: "sfu", e2ee: true, label: "SFU E2EE (SFrame)" };
    }
    if (mode === "sfu") {
      return { mode: "sfu", e2ee: false, label: "SFU (шифрование до узла)" };
    }
    return { mode: "unknown", e2ee: false, label: "Режим не подтверждён" };
  }

  function scrubText(val) {
    return String(val)
      .replace(/Bearer\s+[A-Za-z0-9._\-]+/gi, "Bearer [REDACTED]")
      .replace(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, "[IP_REDACTED]")
      .slice(0, 200);
  }

  function sanitizeDiagnostics(raw) {
    const src = raw && typeof raw === "object" ? raw : {};
    const out = {};
    for (const [k, v] of Object.entries(src)) {
      if (!ALLOWED_DIAG_KEYS.has(k)) continue;
      if (typeof v === "string") out[k] = scrubText(v);
      else if (typeof v === "number" || typeof v === "boolean") out[k] = v;
      else out[k] = "[REDACTED]";
    }
    return out;
  }

  function checkMediaPermissionsState(envCapabilities) {
    const cap = envCapabilities && typeof envCapabilities === "object" ? envCapabilities : {};
    const hasGetUserMedia = Boolean(cap.has_get_user_media);
    const cameraGranted = Boolean(cap.camera_granted);
    const micGranted = Boolean(cap.mic_granted);
    if (!hasGetUserMedia) {
      return { ready: false, code: "webrtc_media_unavailable", message: "WebRTC недоступен в текущем WebView/браузере" };
    }
    if (!micGranted) {
      return { ready: false, code: "mic_permission_required", message: "Требуется разрешение RECORD_AUDIO для микрофона" };
    }
    return {
      ready: true,
      audio_only: !cameraGranted,
      code: cameraGranted ? "av_ready" : "audio_only_ready"
    };
  }

  return {
    canonicalSdpPayload,
    transportSecurityBadge,
    sanitizeDiagnostics,
    checkMediaPermissionsState
  };
});
