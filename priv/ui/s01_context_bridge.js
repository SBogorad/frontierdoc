/* FrontierDoc v66.3.1 — S-01 UI Context Bridge (Section 1: "Документы и подпись")
 * Clean-Room MIT | Zero-PII | Calm UI 4±1 (0 new buttons/actions, passive data-* markers only).
 *
 * Online (VPS web console): fetches ParentContextV1 + context_sha256 from
 *   GET /api/registry/documents/:id/context
 * and verifies canonical SHA-256 + P6d non-negative finite amounts client-side (fail-closed on tamper).
 * Offline / APK / HTTP 503 / network error: honestly falls back to local deterministic offline mode
 * with explicit data-context-source="offline_local" and fallback reason.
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

  function sha256Utf8Hex(str) {
    var bytes = utf8Bytes(String(str));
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
    return [h0, h1, h2, h3, h4, h5, h6, h7]
      .map(function (x) { return x.toString(16).padStart(8, "0"); })
      .join("");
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

  function validateServerParentContext(ctx) {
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
    var recomputed = sha256Utf8Hex(canonicalParentContextString(ctx));
    if (recomputed !== declaredSha) {
      return { ok: false, error_code: "CONTEXT_SHA256_MISMATCH", expected: recomputed, actual: declaredSha };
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

  function makeOfflineResult(localDocuments, reason) {
    return {
      source: "offline_local",
      fail_closed: false,
      fallback_reason: reason,
      context_sha256: null,
      parent_legal_hold: false,
      active_mchd_003_fp: null,
      synthetic_documents: Array.isArray(localDocuments) ? localDocuments : [],
      marker: {
        "data-context-source": "offline_local",
        "data-context-fallback-reason": String(reason),
        "data-context-sha256": ""
      }
    };
  }

  async function resolveParentContext(doc, localDocuments, opts) {
    var cfg = opts || {};
    var parentId = doc && doc.parent_doc_id ? String(doc.parent_doc_id).trim() : "";
    if (!parentId) {
      return makeOfflineResult(localDocuments, "no_parent_id");
    }
    if (cfg.offline_apk === true || (typeof navigator !== "undefined" && navigator.onLine === false)) {
      return makeOfflineResult(localDocuments, "offline_apk");
    }
    var fetchFn = cfg.fetchImpl || (typeof fetch === "function" ? fetch : null);
    if (!fetchFn) {
      return makeOfflineResult(localDocuments, "fetch_unavailable");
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
      return makeOfflineResult(localDocuments, "network_error");
    }

    if (!resp || resp.status === 503 || resp.status === 502 || resp.status === 504 || resp.status === 404) {
      return makeOfflineResult(localDocuments, "http_" + String(resp ? resp.status : 0));
    }
    if (resp.status === 401 || resp.status === 403) {
      return makeOfflineResult(localDocuments, "http_" + String(resp.status));
    }
    if (resp.status !== 200) {
      return makeOfflineResult(localDocuments, "http_" + String(resp.status));
    }

    var payload;
    try {
      payload = await resp.json();
    } catch (_jsonErr) {
      return {
        source: "server_s01_invalid",
        fail_closed: true,
        error_code: "INVALID_SERVER_CONTEXT",
        context_sha256: null,
        parent_legal_hold: false,
        synthetic_documents: [],
        marker: {
          "data-context-source": "server_s01_invalid",
          "data-context-fallback-reason": "invalid_json",
          "data-context-sha256": ""
        }
      };
    }

    var ctx = payload && payload.parent_context ? payload.parent_context : payload;
    var check = validateServerParentContext(ctx);
    if (!check.ok) {
      return {
        source: "server_s01_invalid",
        fail_closed: true,
        error_code: check.error_code,
        context_sha256: null,
        parent_legal_hold: false,
        synthetic_documents: [],
        marker: {
          "data-context-source": "server_s01_invalid",
          "data-context-fallback-reason": check.error_code,
          "data-context-sha256": ""
        }
      };
    }

    return {
      source: "server_s01",
      fail_closed: false,
      fallback_reason: null,
      context_sha256: check.context_sha256,
      parent_legal_hold: ctx.parent_legal_hold === true,
      active_mchd_003_fp: ctx.active_mchd_003_fp || null,
      parent_context: ctx,
      synthetic_documents: buildSyntheticDocumentsFromServer(ctx, localDocuments),
      marker: {
        "data-context-source": "server_s01",
        "data-context-fallback-reason": "",
        "data-context-sha256": check.context_sha256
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

    if (resolved.source === "server_s01" && resolved.parent_legal_hold) {
      return {
        violations: [{
          regulation_code: "PARENT_LEGAL_HOLD_BLOCKED",
          clause: "S-01 LegalHold Absorption",
          description: "Родительский документ находится под юридическим удержанием (legal_hold)"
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
    version: "1.0.0",
    sha256Utf8Hex: sha256Utf8Hex,
    canonicalParentContextString: canonicalParentContextString,
    validateServerParentContext: validateServerParentContext,
    resolveParentContext: resolveParentContext,
    applyContextMarker: applyContextMarker,
    verifyWithS01Context: verifyWithS01Context
  };
});
