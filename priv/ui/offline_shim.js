// Zero-Server режим FrontierDoc: локальный провайдер /api/* поверх IndexedDB.
// В APK (Capacitor) включается по умолчанию. На настольном стенде——только
// по ?mode=local или window.setFrontierMode('local') (режим 'server' — обычный API).
// Никаких удалённых запросов, ПДн и облачной синхронизации.
(function () {
  if (window.__FRONTIER_SHIM_LOADED__) return;
  window.__FRONTIER_SHIM_LOADED__ = true;

  var params = new URLSearchParams(window.location.search);
  var stored = null;
  try { stored = window.localStorage.getItem("frontierdoc_mode"); } catch (_) { /* noop */ }
  var mode = params.get("mode") || stored || (window.Capacitor ? "local" : "server");
  if (mode !== "local" && mode !== "server") mode = "server";

  window.FRONTIER_MODE = mode;
  window.setFrontierMode = function (next) {
    try { window.localStorage.setItem("frontierdoc_mode", next === "local" ? "local" : "server"); } catch (_) { /* noop */ }
    var url = new URL(window.location.href);
    url.searchParams.set("mode", next === "local" ? "local" : "server");
    window.location.href = url.toString();
  };

  if (mode !== "local") return;
  window.__FRONTIER_OFFLINE__ = true;

  var realFetch = window.fetch.bind(window);
  // V54.1-01: очередь офлайн-операций. Адрес сервера задаётся внешней средой;
  // по умолчанию (zero-server/APK) синхронизация выключена.
  function localSetting(name) { try { return window.localStorage.getItem(name) || ""; } catch (_) { return ""; } }
  function setLocalSetting(name, value) {
    try {
      if (value) window.localStorage.setItem(name, value);
      else window.localStorage.removeItem(name);
    } catch (_) { /* noop */ }
  }
  // 2026-12-10 security: HTTPS-only, same-origin/allowlist only, no Bearer outside.
  // Небезопасный или устаревший адрес из localStorage НЕ включает сетевую очередь.
  function trustedSyncOrigin(origin) {
    if (!origin) return false;
    try {
      if (window.location && origin === new URL(window.location.href).origin) return true;
    } catch (_) { /* noop */ }
    var allow = window.FRONTIER_SYNC_ALLOWED_ORIGINS;
    if (Array.isArray(allow)) {
      for (var i = 0; i < allow.length; i += 1) {
        try { if (origin === new URL(String(allow[i])).origin) return true; } catch (_) { /* noop */ }
      }
    }
    return false;
  }

  function validateSyncEndpoint(raw) {
    var value = String(raw === null || raw === undefined ? "" : raw).trim();
    if (!value) return { ok: true, url: "", allowBearer: false };
    var parsed;
    try { parsed = new URL(value); } catch (_) { return { ok: false, url: "", allowBearer: false }; }
    if (parsed.username || parsed.password) return { ok: false, url: "", allowBearer: false };
    var proto = parsed.protocol.toLowerCase();
    var hostname = String(parsed.hostname || "").toLowerCase();
    var loopback = /^(localhost|127\.0\.0\.1|\[::1\]|::1)$/.test(hostname);
    var devHttp = window.FRONTIER_DEV_ALLOW_HTTP_SYNC === true;
    if (proto !== "https:" && !(proto === "http:" && loopback && devHttp)) {
      return { ok: false, url: "", allowBearer: false };
    }
    if (!trustedSyncOrigin(parsed.origin)) return { ok: false, url: "", allowBearer: false };
    parsed.hash = "";
    return { ok: true, url: parsed.toString().replace(/\/+$/, ""), allowBearer: true };
  }

  var checkedSync = validateSyncEndpoint(localSetting("frontierdoc_sync_url"));
  var SYNC_URL = checkedSync.ok ? checkedSync.url : "";
  var SYNC_TOKEN = SYNC_URL ? localSetting("frontierdoc_sync_token") : "";
  var SYNC_ALLOW_BEARER = SYNC_URL ? checkedSync.allowBearer : false;
  var SYNC_INTERVAL_MS = 30000;
  var DB_NAME = "frontierdoc_offline";
  var STORE = "kv";
  var cached = null;
  var snapshotPromise = null;

  function openDb() {
    return new Promise(function (resolve) {
      try {
        var req = indexedDB.open(DB_NAME, 1);
        req.onupgradeneeded = function () {
          if (!req.result.objectStoreNames.contains(STORE)) req.result.createObjectStore(STORE);
        };
        req.onsuccess = function () { resolve(req.result); };
        req.onerror = function () { resolve(null); };
      } catch (_) { resolve(null); }
    });
  }

  function idbGet(key) {
    return openDb().then(function (db) {
      if (!db) return null;
      return new Promise(function (resolve) {
        try {
          var req = db.transaction(STORE, "readonly").objectStore(STORE).get(key);
          req.onsuccess = function () { resolve(req.result || null); };
          req.onerror = function () { resolve(null); };
        } catch (_) { resolve(null); }
      });
    });
  }

  function idbSet(key, value) {
    return openDb().then(function (db) {
      if (!db) return;
      try {
        var tx = db.transaction(STORE, "readwrite");
        tx.objectStore(STORE).put(value, key);
      } catch (_) { /* noop: in-memory fallback */ }
    });
  }

  function seed() {
    return realFetch("/app/static/offline_state.json", { cache: "no-store" })
      .then(function (r) {
        if (!r.ok) throw new Error("seed HTTP " + r.status);
        return r.json();
      });
  }

  // v53.3.0 (карточка №85): пользовательские данные сохраняются, но справочники
  // ролей/совещаний/отпусков обновляются из локального seed при смене релиза.
  var PRESENTATION_VERSION = "54.3.0";

  function ensureSync(state) {
    if (!state.sync) state.sync = { pending: [], journal: [] };
    if (!Array.isArray(state.sync.pending)) state.sync.pending = [];
    if (!Array.isArray(state.sync.journal)) state.sync.journal = [];
    return state;
  }

  function loadSnapshot() {
    return idbGet("snapshot").then(function (storedValue) {
      if (storedValue && storedValue.schema === "frontierdoc-offline-state-v1") {
        ensureSync(storedValue);
        if (storedValue.presentation_version === PRESENTATION_VERSION) {
          cached = storedValue;
          return cached;
        }
        return seed().then(function (fresh) {
          if (fresh && fresh.state && fresh.state.roles) {
            storedValue.state.roles = JSON.parse(JSON.stringify(fresh.state.roles));
          }
          if (fresh && fresh.meetings) {
            storedValue.meetings = JSON.parse(JSON.stringify(fresh.meetings));
          }
          if (fresh && fresh.vacations) {
            storedValue.vacations = JSON.parse(JSON.stringify(fresh.vacations));
          }
          storedValue.presentation_version = PRESENTATION_VERSION;
          cached = storedValue;
          return idbSet("snapshot", storedValue).then(function () { return storedValue; });
        }).catch(function () {
          cached = storedValue;
          return storedValue;
        });
      }
      return seed().then(function (fresh) {
        fresh.presentation_version = PRESENTATION_VERSION;
        ensureSync(fresh);
        cached = fresh;
        return idbSet("snapshot", fresh).then(function () { return fresh; });
      });
    });
  }

  // Параллельные первые запросы не должны создавать несколько независимых
  // копий состояния: последняя загрузка перетирала уже поставленную в очередь
  // операцию. Один общий promise даёт всем вызывающим одно и то же состояние.
  function snapshot() {
    if (cached) return Promise.resolve(cached);
    if (!snapshotPromise) {
      snapshotPromise = loadSnapshot().then(function (value) {
        cached = value;
        return value;
      }, function (err) {
        snapshotPromise = null;
        throw err;
      });
    }
    return snapshotPromise;
  }

  function jsonResponse(body, status, headers) {
    var h = { "Content-Type": "application/json", "X-Frontier-Offline": "1" };
    if (headers) Object.keys(headers).forEach(function (k) { h[k] = headers[k]; });
    return new Response(JSON.stringify(body), { status: status || 200, headers: h });
  }

  function nextSeq(events) {
    return events.reduce(function (acc, e) { return Math.max(acc, Number(e.seq || 0)); }, 0) + 1;
  }

  function audit(state, event, docId, actor) {
    var events = state.state.audit_events || (state.state.audit_events = []);
    events.push({
      seq: nextSeq(events),
      event: event,
      doc_id: String(docId || ""),
      actor: String(actor || "local_operator"),
      ts_ms: Date.now(),
      hash_short: "local-" + events.length.toString(16).padStart(8, "0"),
    });
    state.state.audit_chain = {
      verified_entries: Number((state.state.audit_chain || {}).verified_entries || 0) + 1,
    };
  }

  function toBytes(value) {
    if (value == null) return Promise.resolve(new Uint8Array(0));
    if (typeof value === "string") return Promise.resolve(new TextEncoder().encode(value));
    if (value instanceof ArrayBuffer) return Promise.resolve(new Uint8Array(value));
    if (typeof ArrayBuffer !== "undefined" && ArrayBuffer.isView && ArrayBuffer.isView(value)) {
      return Promise.resolve(new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
    }
    if (value && typeof value.arrayBuffer === "function") {
      return value.arrayBuffer().then(function (buf) { return new Uint8Array(buf); });
    }
    return Promise.resolve(new Uint8Array(0));
  }

  // v53.2.2 (P0): UI шлёт и fetch(url, {body}), и fetch(new Request(url, {body})).
  // Во втором случае options пустой, а тело Request — поток; читаем клон Request.
  function readBodyBytes(input, options) {
    if (options && Object.prototype.hasOwnProperty.call(options, "body")) {
      return toBytes(options.body);
    }
    if (typeof Request !== "undefined" && input instanceof Request) {
      return input.clone().arrayBuffer().then(function (buf) {
        return new Uint8Array(buf);
      }).catch(function () { return new Uint8Array(0); });
    }
    return Promise.resolve(new Uint8Array(0));
  }

  function parseBody(bytes) {
    if (!bytes || !bytes.byteLength) return {};
    try { return JSON.parse(new TextDecoder().decode(bytes)); }
    catch (_) { return {}; }
  }

  function handleGet(path, state) {
    if (path === "/api/state") return jsonResponse(state.state);
    if (path.indexOf("/api/meetings") === 0) return jsonResponse(state.meetings);
    if (path === "/api/vacations") return jsonResponse(state.vacations);
    if (path.indexOf("/api/documents/") === 0 && path.slice(-12) === "/attachments") {
      var docId = decodeURIComponent(path.slice("/api/documents/".length, -12));
      return jsonResponse({ attachments: (state.attachments || {})[docId] || [] });
    }
    if (path === "/api/sync/status") {
      var sync = ensureSync(state).sync;
      return jsonResponse({ enabled: !!SYNC_URL, endpoint: SYNC_URL || null,
                            allow_bearer: SYNC_ALLOW_BEARER,
                            pending_count: sync.pending.length, pending: sync.pending,
                            journal: sync.journal });
    }
    if (path === "/healthz") return jsonResponse({ status: "ok", mode: "zero-server" });
    return jsonResponse({ error: "offline_endpoint_not_available" }, 404);
  }

  function queueOperation(path, body, state) {
    if (!SYNC_URL || !body || typeof body !== "object") return null;
    var op = {
      op_id: "OP-" + Date.now().toString(36).toUpperCase() + "-" + Math.random().toString(36).slice(2, 8).toUpperCase(),
      path: path,
      body: JSON.stringify(body),
      attempts: 0,
      status: "pending",
      created_at: new Date().toISOString()
    };
    ensureSync(state).sync.pending.push(op);
    return op;
  }

  function flushQueue() {
    if (!SYNC_URL || !cached || window.__frontierSyncing) return Promise.resolve(null);
    window.__frontierSyncing = true;
    var state = ensureSync(cached);
    var pending = state.sync.pending.slice();
    var report = { attempted: 0, delivered: 0, failed: 0, errors: [] };
    var chain = Promise.resolve();
    pending.forEach(function (op) {
      chain = chain.then(function () {
        if (op.status !== "pending") return null;
        report.attempted += 1;
        op.attempts += 1;
        op.last_attempt_at = new Date().toISOString();
        var headers = { "Content-Type": "application/json", "X-Idempotency-Key": op.op_id };
        if (SYNC_TOKEN && SYNC_ALLOW_BEARER) headers.Authorization = "Bearer " + SYNC_TOKEN;
        return realFetch(SYNC_URL.replace(/\/$/, "") + op.path, {
          method: "POST",
          headers: headers,
          body: op.body
        }).then(function (response) {
          if (response.ok || response.status === 409 || response.status === 422) {
            op.status = "synced";
            op.synced_at = new Date().toISOString();
            report.delivered += 1;
          } else {
            throw new Error("HTTP " + response.status);
          }
        }).catch(function (err) {
          op.status = "pending";
          op.last_error = String(err && err.message || err);
          report.failed += 1;
          report.errors.push(op.op_id + ": " + op.last_error);
        });
      });
    });
    return chain.then(function () {
      state.sync.journal = state.sync.journal.concat(pending.map(function (op) {
        return { op_id: op.op_id, path: op.path, attempts: op.attempts, status: op.status,
                 last_error: op.last_error || null, last_attempt_at: op.last_attempt_at || null };
      })).slice(-50);
      state.sync.pending = state.sync.pending.filter(function (op) { return op.status === "pending"; });
      return idbSet("snapshot", state).then(function () { return report; });
    }).finally(function () { window.__frontierSyncing = false; });
  }
  window.flushFrontierQueue = flushQueue;

  var syncTimer = null;
  function restartSyncTimer() {
    if (syncTimer) window.clearInterval(syncTimer);
    syncTimer = null;
    if (SYNC_URL) {
      syncTimer = window.setInterval(flushQueue, SYNC_INTERVAL_MS);
      window.setTimeout(flushQueue, 500);
    }
  }
  // Экран «Синхронизация» меняет настройки без перезагрузки WebView.
  window.setFrontierSync = function (config) {
    var nextUrl = String((config && config.url) || "").trim();
    var nextToken = String((config && config.token) || "").trim();
    var checked = validateSyncEndpoint(nextUrl);
    if (!checked.ok) return false;
    SYNC_URL = checked.url;
    SYNC_ALLOW_BEARER = checked.allowBearer;
    SYNC_TOKEN = SYNC_URL ? nextToken : "";
    setLocalSetting("frontierdoc_sync_url", SYNC_URL);
    setLocalSetting("frontierdoc_sync_token", SYNC_TOKEN);
    restartSyncTimer();
    return true;
  };
  window.frontierSyncStatus = function () {
    if (!SYNC_URL) return "Синхронизация выключена — данные остаются на устройстве.";
    var pending = cached && cached.sync ? cached.sync.pending.length : 0;
    return "Включена: " + SYNC_URL + " · в очереди: " + pending;
  };

  function handlePost(path, body, state, bodyBytes) {
    if (path === "/api/sync/flush") {
      return flushQueue().then(function (report) { return jsonResponse(report || { attempted: 0, delivered: 0, failed: 0 }); });
    }
    if (path.indexOf("/api/sync/") === 0) {
      return jsonResponse({ error: "offline_sync_endpoint_not_available" }, 404);
    }
    if (path === "/api/dispatch") {
      var docId = "LOCAL-" + Date.now().toString(36).toUpperCase();
      var input = {
        doc_id: docId,
        title: String(body.title || ""),
        body_text: String(body.body_text || ""),
        amount_sesterces: Number(body.amount_sesterces || 0),
        role_id: String(body.role_id || "local_operator"),
        home_unit: String(body.home_unit || "local_device"),
        actor_kind: String(body.actor_kind || "human"),
        author_id: String(body.author_id || ""),
        approver_id: String(body.approver_id || ""),
        legal_hold: body.legal_hold === true,
      };
      var verdict = (window.__frontierOfflineRules && window.__frontierOfflineRules.verify)
        ? window.__frontierOfflineRules.verify(input)
        : { allowed: false, reason_codes: ["OFFLINE_RULES_UNAVAILABLE"] };
      state.state.documents.unshift({
        doc_id: docId,
        title: input.title,
        // v53.3.2 (P1): тело документа сохраняется на устройстве, иначе текст
        // терялся после ответа «документ сохранён» и не попадал в очередь.
        body_text: input.body_text,
        status: verdict.allowed ? "broadcasted" : "quarantined",
        amount_sesterces: input.amount_sesterces,
        deliveries: {},
        mandate: {
          role: "local_operator",
          signer_name: "Локальный оператор",
          actor_kind: "human",
          home_unit: String(body.home_unit || "local_device"),
          evectio_valid: true,
        },
        quorum_met: false,
        violation_codes: verdict.reason_codes,
      });
      audit(state, verdict.allowed ? "DISPATCH_BROADCASTED_LOCAL" : "DISPATCH_BLOCKED_LOCAL", docId, "local_operator");
      queueOperation(path, body, state);
      return idbSet("snapshot", state).then(function () {
        return jsonResponse({
          allowed: verdict.allowed,
          doc_id: docId,
          reason_codes: verdict.reason_codes,
          hint: verdict.allowed
            ? "Локальная проверка Gleam пройдена; документ сохранён на устройстве."
            : "Проверяющий шлюз отклонил документ: " + verdict.reason_codes.join(", "),
          module_count: verdict.module_count,
          active_rule_count: verdict.active_rule_count,
        });
      });
    }

    if (path === "/api/acknowledge") {
      var docs = state.state.documents;
      for (var i = 0; i < docs.length; i += 1) {
        if (docs[i].doc_id === body.doc_id) {
          docs[i].status = String(body.status || "broadcasted");
          docs[i].deliveries = docs[i].deliveries || {};
          docs[i].deliveries[body.role_id || "local"] = { status: "accepted" };
          break;
        }
      }
      audit(state, "ACK_LOCAL", body.doc_id, body.role_id || "local_operator");
      queueOperation(path, body, state);
      return idbSet("snapshot", state).then(function () { return jsonResponse({ result: "ok" }); });
    }

    if (path === "/api/meetings") {
      var meetingInput = {
        meeting_id: String(body.meeting_id || "MTG-LOCAL"),
        confirmed: Number(body.confirmed || 0),
        required: Number(body.required || 0),
        duplicate_rsvp: Number(body.duplicate_rsvp || 0),
        has_agenda: body.has_agenda !== false
      };
      var meetingVerdict = (window.__frontierOfflineRules && window.__frontierOfflineRules.verifyMeeting)
        ? window.__frontierOfflineRules.verifyMeeting(meetingInput)
        : null;
      var allowed = meetingVerdict ? meetingVerdict.allowed
        : (meetingInput.confirmed >= meetingInput.required && meetingInput.required > 0);
      var violations = meetingVerdict ? meetingVerdict.reason_codes
        : (allowed ? [] : ["EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM"]);
      state.meetings.status = allowed ? "ok" : "blocked";
      state.meetings.violations = violations;
      queueOperation(path, body, state);
      return idbSet("snapshot", state).then(function () {
        return jsonResponse({ result: allowed ? "ok" : "blocked", violations: violations });
      });
    }

    if (path === "/api/vacations") {
      var vacationInput = {
        employee: String(body.employee || "EMP"),
        start_day: Number(body.start_day || 0),
        end_day: Number(body.end_day || 0),
        deputy: String(body.deputy || ""),
        existing_intervals: body.existing_intervals || [],
        deputy_on_vacation: body.deputy_on_vacation === true
      };
      var vacationVerdict = (window.__frontierOfflineRules && window.__frontierOfflineRules.verifyVacation)
        ? window.__frontierOfflineRules.verifyVacation(vacationInput)
        : null;
      var ok = vacationVerdict ? vacationVerdict.allowed
        : String(body.deputy || "").trim().length > 2;
      var codes = vacationVerdict ? vacationVerdict.reason_codes
        : (ok ? [] : ["ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY"]);
      if (ok) {
        state.vacations.requests.unshift({
          employee: String(body.employee || ""),
          period: String(body.start_day || "") + " — " + String(body.end_day || ""),
          days: Math.max(0, Number(body.end_day || 0) - Number(body.start_day || 0) + 1),
          status: "requested",
          deputy: String(body.deputy || ""),
        });
      }
      queueOperation(path, body, state);
      return idbSet("snapshot", state).then(function () {
        return jsonResponse({ allowed: ok, reason_codes: codes });
      });
    }

    if (path === "/api/demo/reset") {
      cached = null;
      snapshotPromise = null;
      return idbGet("snapshot").then(function () { return seed(); }).then(function (fresh) {
        cached = fresh;
        return idbSet("snapshot", fresh);
      }).then(function () { return jsonResponse({ result: "reset" }); });
    }

    if (path.indexOf("/api/documents/") === 0 && path.slice(-12) === "/attachments") {
      var docKey = decodeURIComponent(path.slice("/api/documents/".length, -12));
      if (!state.attachments) state.attachments = {};
      if (!state.attachments[docKey]) state.attachments[docKey] = [];
      return digest(bodyBytes).then(function (sha) {
        var item = {
          att_id: "ATT-LOCAL-" + Date.now().toString(36).toUpperCase(),
          filename: String((path.match(/filename=([^&]+)/) || [])[1] || "local.bin"),
          size: bodyBytes.byteLength,
          sha256: sha,
        };
        state.attachments[docKey].push(item);
        return idbSet("snapshot", state).then(function () {
          return new Response(JSON.stringify(item), {
            status: 201,
            headers: { "Content-Type": "application/json", "X-Frontier-Offline": "1" },
          });
        });
      });
    }

    return Promise.resolve(jsonResponse({ error: "offline_write_not_available" }, 501));
  }

  function digest(bytes) {
    return crypto.subtle.digest("SHA-256", bytes).then(function (buf) {
      return Array.from(new Uint8Array(buf)).map(function (b) {
        return b.toString(16).padStart(2, "0");
      }).join("");
    });
  }

  window.fetch = function (input, options) {
    var href = typeof input === "string" ? input : (input && input.url) || "";
    var url = new URL(href, window.location.href);
    if (url.origin !== window.location.origin || url.pathname.indexOf("/api/") !== 0) {
      return realFetch(input, options);
    }
    var method = String((options && options.method) || (input && input.method) || "GET").toUpperCase();
    return readBodyBytes(input, options).then(function (bodyBytes) {
      return snapshot().then(function (state) {
        return method === "GET"
          ? handleGet(url.pathname, state)
          : handlePost(url.pathname, parseBody(bodyBytes), state, bodyBytes);
      });
    }).catch(function (err) {
      return jsonResponse({ error: "offline_state_error", detail: String(err && err.message || err) }, 500);
    });
  };

  // (сигнал офлайна отправляется после загрузки приложения — см. DOMContentLoaded)
  window.addEventListener("DOMContentLoaded", function () {
    window.setTimeout(function () { window.dispatchEvent(new Event("offline")); }, 0);
    restartSyncTimer();
  });
  window.addEventListener("online", function () { if (SYNC_URL) window.setTimeout(flushQueue, 200); });
})();
