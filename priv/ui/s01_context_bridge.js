/* FrontierDoc v66.4.1 — S-01 UI Context Bridge (Section 1: "Документы и подпись")
 * Clean-Room MIT | Zero-PII | Calm UI 4±1 (0 new buttons/actions, passive data-* markers only).
 *
 * Online (VPS web console): fetches ParentContextV1 + context_sha256 (+ optional keyed HMAC/Ed25519 tag)
 * from GET /api/registry/documents/:id/context and verifies canonical SHA-256 + P6d non-negative finite
 * amounts client-side (fail-closed on tamper).
 * Offline / APK / HTTP 503 / network error: falls back to local deterministic offline mode with explicit
 * data-context-source="offline_local" — AND strictly preserves any previously confirmed or locally flagged
 * active parent_legal_hold (v66.4.1 Security Hardening, Spec #794 Contour 2: no offline Legal Hold downgrade).
 */
(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    root.FrontierS01ContextBridge = factory();
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  var MAX_SAFE = 9007199254740991;
  var SHA256_RE = /^[a-f0-9]{64}$/;
  var LEGAL_HOLD_STORAGE_KEY = "frontierdoc_s01_confirmed_legal_holds_v1";

  // Sticky registry of server-confirmed active Legal Holds (cannot be cleared by offline downgrade)
  var confirmedLegalHolds = Object.create(null);

  function loadPersistedLegalHolds() {
    try {
      if (typeof localStorage !== "undefined" && localStorage && typeof localStorage.getItem === "function") {
        var raw = localStorage.getItem(LEGAL_HOLD_STORAGE_KEY);
        if (raw) {
          var parsed = JSON.parse(raw);
          if (parsed && typeof parsed === "object") {
            var keys = Object.keys(parsed);
            for (var i = 0; i < keys.length; i++) {
              if (parsed[keys[i]] && parsed[keys[i]].active === true) {
                confirmedLegalHolds[keys[i]] = parsed[keys[i]];
              }
            }
          }
        }
      }
    } catch (_e) {
      // Storage unavailable (private mode / Node) — memory registry remains active
    }
  }

  function persistLegalHolds() {
    try {
      if (typeof localStorage !== "undefined" && localStorage && typeof localStorage.setItem === "function") {
        localStorage.setItem(LEGAL_HOLD_STORAGE_KEY, JSON.stringify(confirmedLegalHolds));
      }
    } catch (_e) {
      // Ignore storage quota/access errors; in-memory sticky registry still enforces fail-closed
    }
  }

  loadPersistedLegalHolds();

  function recordServerLegalHoldState(parentId, isHeld, contextSha256) {
    if (!parentId) return;
    if (isHeld === true) {
      confirmedLegalHolds[parentId] = {
        active: true,
        context_sha256: contextSha256 || null,
        confirmed_at: Date.now()
      };
    } else if (isHeld === false) {
      // Only a freshly verified server_s01 response is permitted to clear an active Legal Hold
      delete confirmedLegalHolds[parentId];
    }
    persistLegalHolds();
  }

  function hasConfirmedLegalHold(parentId) {
    if (!parentId) return false;
    return !!(confirmedLegalHolds[parentId] && confirmedLegalHolds[parentId].active === true);
  }

  function clearConfirmedLegalHolds() {
    confirmedLegalHolds = Object.create(null);
    persistLegalHolds();
  }

  function hasLocalDocumentLegalHold(parentId, localDocuments) {
    if (!parentId || !Array.isArray(localDocuments)) return false;
    for (var i = 0; i < localDocuments.length; i++) {
      var d = localDocuments[i];
      if (d && String(d.doc_id) === String(parentId) && d.legal_hold === true) {
        return true;
      }
    }
    return false;
  }

  function isLegalHoldActiveForParent(parentId, localDocuments) {
    return hasConfirmedLegalHold(parentId) || hasLocalDocumentLegalHold(parentId, localDocuments);
  }

  // Pure JS FIPS 180-4 SHA-256 (constants derived mathematically from first 64 primes)
  var PRIMES = [];
  for (var cand = 2; PRIMES.length < 64; cand++) {
    var isP = true;
    for (var j = 0; j < PRIMES.length; j++) {
      if (cand % PRIMES[j] === 0) { isP = false; break; }
    }
    if (isP) PRIMES.push(cand);
  }
  var H_INIT = PRIMES.slice(0, 8).map(function (p) {
    return Math.floor((Math.sqrt(p) % 1) * 4294967296) >>> 0;
  });
  var K_ROUND = PRIMES.map(function (p) {
    return Math.floor((Math.cbrt(p) % 1) * 4294967296) >>> 0;
  });

  function rotr(x, n) {
    return ((x >>> n) | (x << (32 - n))) >>> 0;
  }

  function utf8Bytes(str) {
    if (typeof TextEncoder !== "undefined") {
      return Array.from(new TextEncoder().encode(str));
    }
    var out = [];
    for (var i = 0; i < str.length; i++) {
      var cp = str.charCodeAt(i);
      if (cp < 0x80) {
        out.push(cp);
      } else if (cp < 0x800) {
        out.push(0xc0 | (cp >> 6), 0x80 | (cp & 0x3f));
      } else {
        out.push(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
      }
    }
    return out;
  }

  function sha256BytesRaw(inputBytes) {
    var bytes = inputBytes.slice();
    var bitLen = bytes.length * 8;
    bytes.push(0x80);
    while (bytes.length % 64 !== 56) bytes.push(0);
    bytes.push(
      0, 0, 0, 0,
      (bitLen >>> 24) & 255,
      (bitLen >>> 16) & 255,
      (bitLen >>> 8) & 255,
      bitLen & 255
    );
    var h0 = H_INIT[0], h1 = H_INIT[1], h2 = H_INIT[2], h3 = H_INIT[3];
    var h4 = H_INIT[4], h5 = H_INIT[5], h6 = H_INIT[6], h7 = H_INIT[7];
    for (var i = 0; i < bytes.length; i += 64) {
      var w = new Array(64);
      for (var t = 0; t < 16; t++) {
        w[t] = (
          (bytes[i + t * 4] << 24) |
          (bytes[i + t * 4 + 1] << 16) |
          (bytes[i + t * 4 + 2] << 8) |
          bytes[i + t * 4 + 3]
        ) >>> 0;
      }
      for (var t2 = 16; t2 < 64; t2++) {
        var s0 = (rotr(w[t2 - 15], 7) ^ rotr(w[t2 - 15], 18) ^ (w[t2 - 15] >>> 3)) >>> 0;
        var s1 = (rotr(w[t2 - 2], 17) ^ rotr(w[t2 - 2], 19) ^ (w[t2 - 2] >>> 10)) >>> 0;
        w[t2] = (w[t2 - 16] + s0 + w[t2 - 7] + s1) >>> 0;
      }
      var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (var r = 0; r < 64; r++) {
        var S1 = (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) >>> 0;
        var ch = ((e & f) ^ ((~e) & g)) >>> 0;
        var temp1 = (h + S1 + ch + K_ROUND[r] + w[r]) >>> 0;
        var S0 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) >>> 0;
        var maj = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
        var temp2 = (S0 + maj) >>> 0;
        h = g; g = f; f = e; e = (d + temp1) >>> 0;
        d = c; c = b; b = a; a = (temp1 + temp2) >>> 0;
      }
      h0 = (h0 + a) >>> 0; h1 = (h1 + b) >>> 0; h2 = (h2 + c) >>> 0; h3 = (h3 + d) >>> 0;
      h4 = (h4 + e) >>> 0; h5 = (h5 + f) >>> 0; h6 = (h6 + g) >>> 0; h7 = (h7 + h) >>> 0;
    }
    var words = [h0, h1, h2, h3, h4, h5, h6, h7];
    var digest = [];
    for (var k = 0; k < words.length; k++) {
      digest.push((words[k] >>> 24) & 255, (words[k] >>> 16) & 255, (words[k] >>> 8) & 255, words[k] & 255);
    }
    return digest;
  }

  function bytesToHex(bytes) {
    var out = "";
    for (var i = 0; i < bytes.length; i++) {
      out += bytes[i].toString(16).padStart(2, "0");
    }
    return out;
  }

  function sha256Utf8Hex(str) {
    return bytesToHex(sha256BytesRaw(utf8Bytes(String(str))));
  }

  function hmacSha256Hex(keyStr, msgStr) {
    var keyBytes = utf8Bytes(String(keyStr));
    if (keyBytes.length > 64) {
      keyBytes = sha256BytesRaw(keyBytes);
    }
    while (keyBytes.length < 64) keyBytes.push(0);
    var ipad = new Array(64);
    var opad = new Array(64);
    for (var i = 0; i < 64; i++) {
      ipad[i] = keyBytes[i] ^ 0x36;
      opad[i] = keyBytes[i] ^ 0x5c;
    }
    var inner = sha256BytesRaw(ipad.concat(utf8Bytes(String(msgStr))));
    return bytesToHex(sha256BytesRaw(opad.concat(inner)));
  }

  function constantTimeHexEq(a, b) {
    if (typeof a !== "string" || typeof b !== "string" || a.length !== b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
    }
    return diff === 0;
  }

  function isValidAmount(v) {
    return typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= MAX_SAFE;
  }

  function canonicalParentContextString(ctx) {
    var children = Array.isArray(ctx.broadcasted_children)
      ? ctx.broadcasted_children.slice().sort(function (a, b) {
          return String(a.doc_id) < String(b.doc_id) ? -1 : String(a.doc_id) > String(b.doc_id) ? 1 : 0;
        })
      : [];
    var cStr = children.map(function (c) {
      return String(c.doc_id) + ":" + String(c.amount) + ":" + String(c.valid_from) + ":" + String(c.valid_to);
    }).join(",");
    var lh = ctx.parent_legal_hold === true ? "true" : "false";
    var fp = typeof ctx.active_mchd_003_fp === "string" ? ctx.active_mchd_003_fp : "";
    return (
      "s01_parent_ctx_v1|" +
      String(ctx.parent_doc_id) + "|" +
      String(ctx.parent_status) + "|" +
      String(ctx.parent_amount) + "|" +
      lh + "|" +
      fp + "|" +
      String(ctx.cumulative_children_amount) + "|" +
      cStr
    );
  }

  function validateServerParentContext(ctx, opts) {
    var cfg = opts || {};
    if (!ctx || typeof ctx !== "object") {
      return { ok: false, error_code: "INVALID_SERVER_CONTEXT" };
    }
    if (typeof ctx.parent_doc_id !== "string" || !ctx.parent_doc_id.trim()) {
      return { ok: false, error_code: "INVALID_GUID" };
    }
    if (!isValidAmount(ctx.parent_amount) || !isValidAmount(ctx.cumulative_children_amount)) {
      return { ok: false, error_code: "INVALID_AMOUNT_NEGATIVE_OR_NAN" };
    }
    if (typeof ctx.parent_legal_hold !== "boolean") {
      return { ok: false, error_code: "INVALID_SERVER_CONTEXT" };
    }
    if (!Array.isArray(ctx.broadcasted_children)) {
      return { ok: false, error_code: "INVALID_SERVER_CONTEXT" };
    }
    var sum = 0;
    for (var i = 0; i < ctx.broadcasted_children.length; i++) {
      var c = ctx.broadcasted_children[i];
      if (!c || typeof c !== "object" || !isValidAmount(c.amount)) {
        return { ok: false, error_code: "INVALID_AMOUNT_NEGATIVE_OR_NAN" };
      }
      if (c.status !== undefined && c.status !== "broadcasted") {
        return { ok: false, error_code: "NON_BROADCASTED_CHILD_IN_CONTEXT" };
      }
      sum += c.amount;
    }
    if (!isValidAmount(sum) || sum !== ctx.cumulative_children_amount) {
      return { ok: false, error_code: "INVALID_AMOUNT_NEGATIVE_OR_NAN" };
    }
    var declaredSha = typeof ctx.context_sha256 === "string" ? ctx.context_sha256.toLowerCase() : "";
    if (!SHA256_RE.test(declaredSha)) {
      return { ok: false, error_code: "CONTEXT_SHA256_MISMATCH" };
    }
    var canonical = canonicalParentContextString(ctx);
    var recomputed = sha256Utf8Hex(canonical);
    if (!constantTimeHexEq(recomputed, declaredSha)) {
      return { ok: false, error_code: "CONTEXT_SHA256_MISMATCH", expected: recomputed, actual: declaredSha };
    }

    // Optional keyed HMAC-SHA256 tag check (Spec #794 Contour 2: keyed ParentContext auth)
    if (typeof cfg.contextAuthKey === "string" && cfg.contextAuthKey.length > 0) {
      var declaredMac = typeof ctx.context_mac_sha256 === "string"
        ? ctx.context_mac_sha256.toLowerCase()
        : (typeof ctx.context_hmac_sha256 === "string" ? ctx.context_hmac_sha256.toLowerCase() : "");
      if (!SHA256_RE.test(declaredMac)) {
        return { ok: false, error_code: "CONTEXT_MAC_MISMATCH" };
      }
      var expectedMac = hmacSha256Hex(cfg.contextAuthKey, canonical);
      if (!constantTimeHexEq(expectedMac, declaredMac)) {
        return { ok: false, error_code: "CONTEXT_MAC_MISMATCH" };
      }
    }

    // Optional detached Ed25519 signature verifier callback
    if (typeof cfg.verifyEd25519 === "function") {
      var sig = typeof ctx.context_signature_ed25519 === "string" ? ctx.context_signature_ed25519 : "";
      if (!sig || cfg.verifyEd25519(canonical, sig, ctx) !== true) {
        return { ok: false, error_code: "CONTEXT_SIGNATURE_INVALID" };
      }
    }

    return { ok: true, context_sha256: declaredSha };
  }

  function buildSyntheticDocumentsFromServer(ctx, originalLocalDocs) {
    var localParent = null;
    if (Array.isArray(originalLocalDocs)) {
      for (var i = 0; i < originalLocalDocs.length; i++) {
        if (originalLocalDocs[i] && originalLocalDocs[i].doc_id === ctx.parent_doc_id) {
          localParent = originalLocalDocs[i];
          break;
        }
      }
    }
    var parentDoc = {
      doc_id: ctx.parent_doc_id,
      status: ctx.parent_status,
      amount_sesterces: ctx.parent_amount,
      legal_hold: ctx.parent_legal_hold,
      mchd_003_fp: ctx.active_mchd_003_fp || null,
      payload: localParent && localParent.payload ? localParent.payload : { type: "cui_capacity" }
    };
    var docs = [parentDoc];
    for (var j = 0; j < ctx.broadcasted_children.length; j++) {
      var c = ctx.broadcasted_children[j];
      docs.push({
        doc_id: c.doc_id,
        parent_doc_id: ctx.parent_doc_id,
        status: "broadcasted",
        amount_sesterces: c.amount,
        valid_from: c.valid_from,
        valid_to: c.valid_to
      });
    }
    return docs;
  }

  /* v66.4.1 fail-closed offline fallback: NEVER resets a confirmed or locally active Legal Hold to false. */
  function makeOfflineResult(parentId, localDocuments, reason) {
    var preservedHold = isLegalHoldActiveForParent(parentId, localDocuments);
    var docs = Array.isArray(localDocuments)
      ? localDocuments.map(function (d) {
          if (preservedHold && d && String(d.doc_id) === String(parentId)) {
            var clone = Object.assign({}, d);
            clone.legal_hold = true;
            return clone;
          }
          return d;
        })
      : [];

    var holdMarker = preservedHold ? "preserved_offline" : "none";
    return {
      source: "offline_local",
      fail_closed: false,
      fallback_reason: reason,
      context_sha256: null,
      parent_legal_hold: preservedHold,
      legal_hold_preserved_offline: preservedHold,
      active_mchd_003_fp: null,
      synthetic_documents: docs,
      marker: {
        "data-context-source": "offline_local",
        "data-context-fallback-reason": String(reason),
        "data-context-sha256": "",
        "data-context-legal-hold": holdMarker
      }
    };
  }

  async function resolveParentContext(doc, localDocuments, opts) {
    var cfg = opts || {};
    var parentId = doc && doc.parent_doc_id ? String(doc.parent_doc_id).trim() : "";
    if (!parentId) {
      return makeOfflineResult("", localDocuments, "no_parent_id");
    }
    if (cfg.offline_apk === true || (typeof navigator !== "undefined" && navigator.onLine === false)) {
      return makeOfflineResult(parentId, localDocuments, "offline_apk");
    }
    var fetchFn = cfg.fetchImpl || (typeof fetch === "function" ? fetch : null);
    if (!fetchFn) {
      return makeOfflineResult(parentId, localDocuments, "fetch_unavailable");
    }
    var baseUrl = typeof cfg.baseUrl === "string" ? cfg.baseUrl.replace(/\/+$/, "") : "";
    var url = baseUrl + "/api/registry/documents/" + encodeURIComponent(parentId) + "/context";
    var headers = { Accept: "application/json" };
    if (cfg.bearerToken) {
      headers.Authorization = "Bearer " + String(cfg.bearerToken);
    }

    var resp;
    try {
      resp = await fetchFn(url, { method: "GET", headers: headers });
    } catch (_err) {
      return makeOfflineResult(parentId, localDocuments, "network_error");
    }

    if (!resp || resp.status === 503 || resp.status === 502 || resp.status === 504 || resp.status === 404) {
      return makeOfflineResult(parentId, localDocuments, "http_" + String(resp ? resp.status : 0));
    }
    if (resp.status === 401 || resp.status === 403) {
      return makeOfflineResult(parentId, localDocuments, "http_" + String(resp.status));
    }
    if (resp.status !== 200) {
      return makeOfflineResult(parentId, localDocuments, "http_" + String(resp.status));
    }

    var payload;
    try {
      payload = await resp.json();
    } catch (_jsonErr) {
      var preservedOnJsonErr = isLegalHoldActiveForParent(parentId, localDocuments);
      return {
        source: "server_s01_invalid",
        fail_closed: true,
        error_code: "INVALID_SERVER_CONTEXT",
        context_sha256: null,
        parent_legal_hold: preservedOnJsonErr,
        synthetic_documents: [],
        marker: {
          "data-context-source": "server_s01_invalid",
          "data-context-fallback-reason": "invalid_json",
          "data-context-sha256": "",
          "data-context-legal-hold": preservedOnJsonErr ? "preserved_offline" : "none"
        }
      };
    }

    var ctx = payload && payload.parent_context ? payload.parent_context : payload;
    var check = validateServerParentContext(ctx, cfg);
    if (!check.ok) {
      var preservedOnInvalid = isLegalHoldActiveForParent(parentId, localDocuments);
      return {
        source: "server_s01_invalid",
        fail_closed: true,
        error_code: check.error_code,
        context_sha256: null,
        parent_legal_hold: preservedOnInvalid,
        synthetic_documents: [],
        marker: {
          "data-context-source": "server_s01_invalid",
          "data-context-fallback-reason": check.error_code,
          "data-context-sha256": "",
          "data-context-legal-hold": preservedOnInvalid ? "preserved_offline" : "none"
        }
      };
    }

    var activeHold = ctx.parent_legal_hold === true;
    recordServerLegalHoldState(ctx.parent_doc_id, activeHold, check.context_sha256);

    return {
      source: "server_s01",
      fail_closed: false,
      fallback_reason: null,
      context_sha256: check.context_sha256,
      parent_legal_hold: activeHold,
      legal_hold_preserved_offline: false,
      active_mchd_003_fp: ctx.active_mchd_003_fp || null,
      parent_context: ctx,
      synthetic_documents: buildSyntheticDocumentsFromServer(ctx, localDocuments),
      marker: {
        "data-context-source": "server_s01",
        "data-context-fallback-reason": "",
        "data-context-sha256": check.context_sha256,
        "data-context-legal-hold": activeHold ? "active" : "none"
      }
    };
  }

  function applyContextMarker(el, resolved) {
    if (!el || typeof el.setAttribute !== "function" || !resolved || !resolved.marker) {
      return;
    }
    var keys = Object.keys(resolved.marker);
    for (var i = 0; i < keys.length; i++) {
      el.setAttribute(keys[i], resolved.marker[keys[i]]);
    }
  }

  async function verifyWithS01Context(doc, roleObj, actorKind, targetUnits, localDocuments, opts) {
    var cfg = opts || {};
    var resolved = await resolveParentContext(doc, localDocuments, cfg);
    var docBridge = cfg.docGraphBridge || (typeof window !== "undefined" ? window.FrontierDocGraphBridge : null);

    if (resolved.fail_closed) {
      return {
        violations: [{
          regulation_code: resolved.error_code,
          clause: "S-01 ParentContext Integrity",
          description: "Серверный ParentContext не прошёл проверку целостности (" + resolved.error_code + ")"
        }],
        per_module: {},
        modules_checked: 0,
        engine: "s01_fail_closed",
        context_source: resolved.source,
        context_sha256: null,
        marker: resolved.marker
      };
    }

    // v66.4.1: Enforce Legal Hold Absorption BOTH online (server_s01) AND offline (offline_local)
    if (resolved.parent_legal_hold === true) {
      return {
        violations: [{
          regulation_code: "PARENT_LEGAL_HOLD_BLOCKED",
          clause: "S-01 LegalHold Absorption",
          description: resolved.source === "offline_local"
            ? "Родительский документ находится под подтверждённым юридическим удержанием (legal_hold сохранён в офлайн-режиме fail-closed)"
            : "Родительский документ находится под юридическим удержанием (legal_hold)"
        }],
        per_module: {},
        modules_checked: 0,
        engine: "s01_legal_hold",
        context_source: resolved.source,
        context_sha256: resolved.context_sha256,
        marker: resolved.marker
      };
    }

    if (!docBridge || typeof docBridge.verifyDocument !== "function") {
      return {
        violations: [{
          regulation_code: "ENGINE-UNAVAILABLE",
          clause: "Runtime Precondition",
          description: "Мост FrontierDocGraphBridge не загружен — проверка не выполнена"
        }],
        per_module: {},
        modules_checked: 0,
        engine: "unavailable",
        context_source: resolved.source,
        context_sha256: resolved.context_sha256,
        marker: resolved.marker
      };
    }

    var verdict = docBridge.verifyDocument(doc, roleObj, actorKind, targetUnits, resolved.synthetic_documents);
    verdict.context_source = resolved.source;
    verdict.context_sha256 = resolved.context_sha256;
    verdict.marker = resolved.marker;
    return verdict;
  }

  return {
    version: "1.1.0",
    sha256Utf8Hex: sha256Utf8Hex,
    hmacSha256Hex: hmacSha256Hex,
    canonicalParentContextString: canonicalParentContextString,
    validateServerParentContext: validateServerParentContext,
    resolveParentContext: resolveParentContext,
    applyContextMarker: applyContextMarker,
    verifyWithS01Context: verifyWithS01Context,
    hasConfirmedLegalHold: hasConfirmedLegalHold,
    clearConfirmedLegalHolds: clearConfirmedLegalHolds
  };
});
