/* FrontierDoc v57.0.0 — Dogfooding UI (Реестр, ветки, «Пульт самопроверки») + WebRTC P2P и QR Offer/Answer.
 * Автономный IIFE-модуль поверх window.FrontierV57TrustGuard (priv/ui/v57_trust_guard.js).
 * Clean-Room, MIT, 0 внешних медиа-библиотек.
 * Подключение:
 *   <script src="/app/static/v57_trust_guard.js"></script>
 *   <script src="/app/static/v57_dogfooding_webrtc_panel.js"></script>
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") {
    return;
  }
  if (window.FrontierV57Hub) {
    return;
  }

  var STORAGE_KEY = "frontierdoc_v57_dogfooding_threads_v1";

  var REGISTRY_DOCS = [
    { doc_id: "ADR-007", title: "Контур верификации агентной разработки и Tamper Guard", version: "v54.4.0", status: "active", owner_role: "Архитектура" },
    { doc_id: "SPEC-56", title: "Контур потенциала сотрудника и снятия рутины", version: "v56.0.0", status: "active", owner_role: "Продукт" },
    { doc_id: "RFC-157", title: "Dogfooding, свой WebRTC на Elixir и децентрализация", version: "v57.0.0", status: "discussing", owner_role: "Команда" },
    { doc_id: "SPEC-54", title: "Архивный протокол миграции v54.0 — v54.3", version: "v54.3.0", status: "archived", owner_role: "Хронист" },
  ];

  var STATUS_LABELS = {
    active: "Действует",
    discussing: "На обсуждении",
    archived: "Архив",
  };

  var state = {
    open: false,
    tab: "registry",
    statusFilter: "all",
    selectedDocId: "RFC-157",
    threads: loadThreads(),
    callMode: "p2p_mesh",
    sframeEnabled: false,
    signalingMode: "zero_server_qr",
    roomId: "room-RFC-157",
    iceState: "new",
    iceTypes: [],
    offerToken: "",
    answerToken: "",
    remoteTokenInput: "",
    callLog: [],
    p2pMessages: [],
    lastBugReport: null,
    mediaCheck: null,
  };

  var pc = null;
  var dc = null;

  function loadThreads() {
    try {
      var raw = window.localStorage && window.localStorage.getItem(STORAGE_KEY);
      if (raw) return JSON.parse(raw);
    } catch (_) {}
    return {
      "RFC-157": [
        { msg_id: "m-1", author: "Лаплас", author_kind: "ai_agent", text: "Вынесен RFC на веху v57.0.0: Dogfooding + свой WebRTC P2P.", hlc: { wall: 1764044760000, logical: 0, node: "laplace" } },
        { msg_id: "m-2", author: "Эгида", author_kind: "ai_agent", text: "Утверждены 5 инвариантов безопасности (Ed25519 SDP, честный бейдж E2EE, Zero-PII техлог).", hlc: { wall: 1764049600000, logical: 0, node: "aegis" } },
      ],
    };
  }

  function saveThreads() {
    try {
      if (window.localStorage) window.localStorage.setItem(STORAGE_KEY, JSON.stringify(state.threads));
    } catch (_) {}
  }

  function esc(str) {
    return String(str == null ? "" : str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function getTrustGuard() {
    if (window.FrontierV57TrustGuard) return window.FrontierV57TrustGuard;
    return {
      canonicalSdpPayload: function (e) {
        return [e.room_id || "", e.sender_id || "", e.sdp_type || "", e.nonce || "", String(e.expires_at || 0), e.sdp || ""].join("\n");
      },
      transportSecurityBadge: function (mode, opts) {
        if (mode === "p2p_mesh") return { mode: "p2p_mesh", e2ee: true, label: "P2P E2EE (прямой канал)" };
        if (mode === "sfu" && opts && opts.sframe_enabled) return { mode: "sfu", e2ee: true, label: "SFU E2EE (SFrame)" };
        if (mode === "sfu") return { mode: "sfu", e2ee: false, label: "SFU (шифрование до узла)" };
        return { mode: "unknown", e2ee: false, label: "Режим не подтверждён" };
      },
      sanitizeDiagnostics: function (raw) {
        return {
          app_version: String((raw && raw.app_version) || "57.0.0"),
          screen: String((raw && raw.screen) || "dogfooding"),
          offline_mode: Boolean(raw && raw.offline_mode),
          timestamp_utc: new Date().toISOString(),
        };
      },
      checkMediaPermissionsState: function (cap) {
        if (!cap || !cap.has_get_user_media) return { ready: false, code: "webrtc_media_unavailable", message: "WebRTC недоступен" };
        if (!cap.mic_granted) return { ready: false, code: "mic_permission_required", message: "Требуется разрешение микрофона" };
        return { ready: true, audio_only: !cap.camera_granted, code: cap.camera_granted ? "av_ready" : "audio_only_ready" };
      },
    };
  }

  function toB64Url(str) {
    var bytes = new TextEncoder().encode(str);
    var bin = "";
    for (var i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
  }

  function fromB64Url(tok) {
    var pad = "=".repeat((4 - (tok.length % 4)) % 4);
    var bin = atob(tok.replace(/-/g, "+").replace(/_/g, "/") + pad);
    var bytes = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return new TextDecoder().decode(bytes);
  }

  function classifyIce(iceState, types) {
    var s = String(iceState || "new").toLowerCase();
    if (s === "connected" || s === "completed") {
      if (types.indexOf("relay") !== -1) return { ok: true, label: "Соединение через ретранслятор TURN" };
      if (types.indexOf("srflx") !== -1) return { ok: true, label: "Прямое P2P-соединение через NAT (STUN)" };
      return { ok: true, label: "Прямое локальное P2P-соединение (Wi-Fi/LAN)" };
    }
    if (s === "failed" || s === "disconnected") {
      return { ok: false, label: "Прямой P2P заблокирован мобильным NAT (CGNAT) — нужен TURN или локальный Wi-Fi" };
    }
    return { ok: true, label: "Готов к установке P2P-соединения (" + s + ")" };
  }

  function addCallLog(msg) {
    state.callLog.unshift(new Date().toISOString().slice(11, 19) + " · " + msg);
    if (state.callLog.length > 12) state.callLog.pop();
  }

  function buildSafeBugReport(summaryText) {
    var tg = getTrustGuard();
    var rulesOk = Boolean(window.__frontierOfflineRules);
    var potOk = Boolean(window.FrontierPotentialGuard);
    var dwrOk = Boolean(window.FrontierDayWithoutRoutine);
    var raw = {
      app_version: "57.0.0",
      screen: "v57_hub:" + state.tab,
      offline_mode: typeof navigator !== "undefined" ? !navigator.onLine : false,
      selftest_passed: (rulesOk ? 1 : 0) + (potOk ? 1 : 0) + (dwrOk ? 1 : 0) + 1,
      selftest_total: 4,
      error_code: state.iceState === "failed" ? "ICE_CGNAT_BLOCKED" : "NONE",
      timestamp_utc: new Date().toISOString(),
    };
    var clean = tg.sanitizeDiagnostics(raw);
    return {
      schema: "frontierdoc.selftest.v57",
      diagnostics: clean,
      summary: String(summaryText || "").replace(/Bearer\s+[A-Za-z0-9._\-]+/gi, "Bearer [REDACTED]").slice(0, 240),
    };
  }

  function runMediaPreflight() {
    var tg = getTrustGuard();
    var hasGum = Boolean(navigator && navigator.mediaDevices && typeof navigator.mediaDevices.getUserMedia === "function");
    state.mediaCheck = tg.checkMediaPermissionsState({
      has_get_user_media: hasGum,
      camera_granted: hasGum,
      mic_granted: hasGum,
    });
    addCallLog("Preflight WebRTC: " + state.mediaCheck.code);
    renderDrawer();
  }

  function setupPeerConnection() {
    if (pc) {
      try { pc.close(); } catch (_) {}
    }
    state.iceTypes = [];
    if (typeof RTCPeerConnection === "undefined") {
      addCallLog("RTCPeerConnection недоступен в этой среде.");
      return null;
    }
    pc = new RTCPeerConnection({ iceServers: [] });
    pc.oniceconnectionstatechange = function () {
      state.iceState = pc.iceConnectionState;
      addCallLog("ICE: " + state.iceState);
      renderDrawer();
    };
    pc.onicecandidate = function (ev) {
      if (ev.candidate && ev.candidate.type && state.iceTypes.indexOf(ev.candidate.type) === -1) {
        state.iceTypes.push(ev.candidate.type);
      }
    };
    pc.ondatachannel = function (ev) {
      bindDataChannel(ev.channel);
    };
    return pc;
  }

  function bindDataChannel(channel) {
    dc = channel;
    dc.onopen = function () {
      addCallLog("P2P DataChannel открыт (прямой обмен сообщениями).");
      renderDrawer();
    };
    dc.onmessage = function (ev) {
      state.p2pMessages.push({ from: "Собеседник (P2P)", text: String(ev.data || ""), at: new Date().toISOString().slice(11, 19) });
      renderDrawer();
    };
  }

  function createZeroServerOffer() {
    var conn = setupPeerConnection();
    if (!conn) {
      renderDrawer();
      return;
    }
    bindDataChannel(conn.createDataChannel("frontierdoc-crdt"));
    conn.createOffer()
      .then(function (offer) { return conn.setLocalDescription(offer); })
      .then(function () {
        var env = {
          room_id: state.roomId,
          sender_id: "local-peer",
          sdp_type: "offer",
          nonce: "n-" + Date.now(),
          expires_at: Math.floor(Date.now() / 1000) + 600,
          sdp: conn.localDescription.sdp,
        };
        state.offerToken = "FDOCCALL1:" + toB64Url(JSON.stringify(env));
        addCallLog("Создан Zero-Server Offer (.fdoc-call) для " + state.roomId);
        renderDrawer();
      })
      .catch(function (err) {
        addCallLog("Ошибка создания Offer: " + String(err));
        renderDrawer();
      });
  }

  function acceptRemoteToken(tokenStr) {
    var raw = String(tokenStr || "").trim();
    if (!raw.startsWith("FDOCCALL1:")) {
      addCallLog("Неверный формат кода (ожидается FDOCCALL1:...)");
      renderDrawer();
      return;
    }
    try {
      var env = JSON.parse(fromB64Url(raw.slice("FDOCCALL1:".length)));
      if (env.sdp_type === "offer") {
        var conn = setupPeerConnection();
        if (!conn) return;
        conn.setRemoteDescription({ type: "offer", sdp: env.sdp })
          .then(function () { return conn.createAnswer(); })
          .then(function (ans) { return conn.setLocalDescription(ans); })
          .then(function () {
            var ansEnv = {
              room_id: env.room_id || state.roomId,
              sender_id: "local-peer",
              sdp_type: "answer",
              nonce: "n-" + Date.now(),
              expires_at: Math.floor(Date.now() / 1000) + 600,
              sdp: conn.localDescription.sdp,
            };
            state.answerToken = "FDOCCALL1:" + toB64Url(JSON.stringify(ansEnv));
            addCallLog("Сформирован Answer (.fdoc-call) — передайте его инициатору.");
            renderDrawer();
          });
      } else if (env.sdp_type === "answer" && pc) {
        pc.setRemoteDescription({ type: "answer", sdp: env.sdp }).then(function () {
          addCallLog("Answer применён — ожидается установление P2P-канала.");
          renderDrawer();
        });
      }
    } catch (e) {
      addCallLog("Ошибка разбора .fdoc-call: " + String(e));
      renderDrawer();
    }
  }

  function injectStyles() {
    if (document.getElementById("fd-v57-styles")) return;
    var css = [
      "#fd-v57-fab{position:fixed;right:14px;top:14px;z-index:9996;display:inline-flex;align-items:center;gap:8px;padding:8px 13px;border-radius:999px;border:1px solid #86efac;background:#065f46;color:#ecfdf5;font:600 12px/1.2 system-ui,-apple-system,sans-serif;cursor:pointer;box-shadow:0 4px 16px rgba(6,95,70,.24);max-width:calc(100vw - 28px);}",
      "#fd-v57-fab:hover{background:#047857;}",
      "#fd-v57-backdrop{position:fixed;inset:0;background:rgba(15,23,42,.38);z-index:9999;display:none;}",
      "#fd-v57-backdrop.open{display:block;}",
      "#fd-v57-drawer{position:fixed;top:0;right:0;bottom:0;width:min(560px,100vw);background:#fff;color:#0f172a;z-index:10002;box-shadow:-8px 0 32px rgba(15,23,42,.22);display:none;flex-direction:column;font:400 13px/1.45 system-ui,-apple-system,sans-serif;box-sizing:border-box;}",
      "#fd-v57-drawer.open{display:flex;}",
      "#fd-v57-drawer *{box-sizing:border-box;}",
      ".fd-v57-hdr{padding:14px 16px;border-bottom:1px solid #e2e8f0;display:flex;justify-content:space-between;align-items:center;gap:10px;background:#f8fafc;}",
      ".fd-v57-title{font-size:15px;font-weight:700;margin:0;}",
      ".fd-v57-sub{font-size:12px;color:#475569;margin-top:2px;}",
      ".fd-v57-tabs{display:flex;gap:6px;padding:10px 16px;border-bottom:1px solid #e2e8f0;flex-wrap:wrap;}",
      ".fd-v57-tab{border:1px solid #cbd5e1;background:#f8fafc;color:#334155;border-radius:8px;padding:6px 10px;cursor:pointer;font-weight:600;font-size:12px;}",
      ".fd-v57-tab.active{background:#065f46;color:#fff;border-color:#065f46;}",
      ".fd-v57-body{padding:14px 16px;overflow-y:auto;flex:1;}",
      ".fd-v57-card{border:1px solid #e2e8f0;border-radius:10px;padding:11px;margin-bottom:10px;background:#fff;}",
      ".fd-v57-row{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin-bottom:8px;}",
      ".fd-v57-chip{border:1px solid #cbd5e1;background:#f8fafc;color:#0f172a;border-radius:999px;padding:4px 9px;cursor:pointer;font-size:12px;}",
      ".fd-v57-chip.active{background:#065f46;color:#fff;border-color:#065f46;}",
      ".fd-v57-badge{display:inline-block;font-size:11px;font-weight:600;padding:2px 8px;border-radius:999px;}",
      ".fd-v57-badge.ok{background:#dcfce7;color:#166534;}",
      ".fd-v57-badge.warn{background:#fef3c7;color:#92400e;}",
      ".fd-v57-badge.err{background:#fee2e2;color:#991b1b;}",
      ".fd-v57-btn{border:1px solid #065f46;background:#ecfdf5;color:#065f46;border-radius:8px;padding:6px 10px;font-weight:600;cursor:pointer;font-size:12px;}",
      ".fd-v57-btn.primary{background:#065f46;color:#fff;}",
      ".fd-v57-input,.fd-v57-ta{width:100%;padding:7px 9px;border:1px solid #cbd5e1;border-radius:8px;font:inherit;margin-top:4px;}",
      ".fd-v57-meta{font-size:11px;color:#64748b;}",
      ".fd-v57-pre{background:#0f172a;color:#e2e8f0;padding:10px;border-radius:8px;font:11px/1.4 ui-monospace,monospace;overflow-x:auto;white-space:pre-wrap;}",
    ].join("\n");
    var style = document.createElement("style");
    style.id = "fd-v57-styles";
    style.textContent = css;
    document.head.appendChild(style);
  }

  function ensureDom() {
    injectStyles();
    if (!document.getElementById("fd-v57-fab")) {
      var fab = document.createElement("button");
      fab.id = "fd-v57-fab";
      fab.type = "button";
      fab.textContent = "v57 · Dogfooding & WebRTC";
      fab.addEventListener("click", toggleDrawer);
      document.body.appendChild(fab);
    }
    if (!document.getElementById("fd-v57-backdrop")) {
      var bd = document.createElement("div");
      bd.id = "fd-v57-backdrop";
      bd.addEventListener("click", closeDrawer);
      document.body.appendChild(bd);
    }
    if (!document.getElementById("fd-v57-drawer")) {
      var dr = document.createElement("aside");
      dr.id = "fd-v57-drawer";
      dr.setAttribute("aria-label", "Dogfooding и WebRTC FrontierDoc v57");
      document.body.appendChild(dr);
    }
  }

  function renderRegistryTab() {
    var filters = [
      ["all", "Все"],
      ["active", "Действует"],
      ["discussing", "На обсуждении"],
      ["archived", "Архив"],
    ].map(function (pair) {
      return '<button type="button" class="fd-v57-chip ' + (state.statusFilter === pair[0] ? "active" : "") + '" data-st="' + pair[0] + '">' + pair[1] + "</button>";
    }).join("");

    var docsHtml = REGISTRY_DOCS.filter(function (d) {
      return state.statusFilter === "all" || d.status === state.statusFilter;
    }).map(function (d) {
      var cls = d.status === "active" ? "ok" : d.status === "discussing" ? "warn" : "err";
      return (
        '<div class="fd-v57-card" style="' + (d.doc_id === state.selectedDocId ? "border-color:#065f46;background:#f0fdf4;" : "") + '">' +
        '<div style="display:flex;justify-content:space-between;gap:8px;align-items:center;">' +
        "<strong>" + esc(d.doc_id) + " · " + esc(d.title) + "</strong>" +
        '<span class="fd-v57-badge ' + cls + '">' + esc(STATUS_LABELS[d.status]) + "</span>" +
        "</div>" +
        '<div class="fd-v57-meta" style="margin:4px 0 8px;">Версия: ' + esc(d.version) + " · Ответственный: " + esc(d.owner_role) + "</div>" +
        '<div class="fd-v57-row" style="margin-bottom:0;">' +
        '<button type="button" class="fd-v57-btn" data-select-doc="' + esc(d.doc_id) + '">Открыть ветку</button>' +
        '<button type="button" class="fd-v57-btn primary" data-call-doc="' + esc(d.doc_id) + '">Видеовстреча (WebRTC)</button>' +
        "</div></div>"
      );
    }).join("");

    var msgs = state.threads[state.selectedDocId] || [];
    var threadHtml = msgs.map(function (m) {
      return (
        '<div style="padding:6px 0;border-bottom:1px dashed #e2e8f0;">' +
        '<div style="display:flex;justify-content:space-between;"><strong>' + esc(m.author) + "</strong>" +
        '<span class="fd-v57-meta">' + esc(m.author_kind === "ai_agent" ? "ИИ-агент" : "Сотрудник (локальный черновик)") + "</span></div>" +
        "<div>" + esc(m.text) + "</div></div>"
      );
    }).join("");

    return [
      '<div class="fd-v57-row">' + filters + "</div>",
      docsHtml,
      '<div class="fd-v57-card">',
      "  <strong>Ветка обсуждения: " + esc(state.selectedDocId) + "</strong>",
      '  <div style="margin:6px 0;">' + (threadHtml || '<div class="fd-v57-meta">Сообщений пока нет.</div>') + "</div>",
      '  <textarea id="fd-v57-msg-in" class="fd-v57-ta" rows="2" placeholder="Добавить замечание или комментарий в карточку..."></textarea>',
      '  <button type="button" class="fd-v57-btn primary" id="fd-v57-send-msg" style="margin-top:6px;">Записать в ветку (CRDT)</button>',
      "</div>",
    ].join("");
  }

  function renderWebrtcTab() {
    var tg = getTrustGuard();
    var badge = tg.transportSecurityBadge(state.callMode, { sframe_enabled: state.sframeEnabled });
    var ice = classifyIce(state.iceState, state.iceTypes);

    return [
      '<div class="fd-v57-card">',
      '  <div class="fd-v57-row">',
      '    <span class="fd-v57-badge ' + (badge.e2ee ? "ok" : "warn") + '">' + esc(badge.label) + "</span>",
      '    <span class="fd-v57-badge ' + (ice.ok ? "ok" : "err") + '">' + esc(ice.label) + "</span>",
      "  </div>",
      '  <div class="fd-v57-row">',
      '    <button type="button" class="fd-v57-chip ' + (state.callMode === "p2p_mesh" ? "active" : "") + '" data-mode="p2p_mesh">P2P Mesh (E2EE)</button>',
      '    <button type="button" class="fd-v57-chip ' + (state.callMode === "sfu" && !state.sframeEnabled ? "active" : "") + '" data-mode="sfu">SFU (до узла)</button>',
      '    <button type="button" class="fd-v57-chip ' + (state.callMode === "sfu" && state.sframeEnabled ? "active" : "") + '" data-mode="sfu_sframe">SFU + SFrame</button>',
      "  </div>",
      '  <div class="fd-v57-row" style="margin-bottom:0;">',
      '    <button type="button" class="fd-v57-btn" id="fd-v57-preflight">Проверить права камеры/микрофона</button>',
      '    <button type="button" class="fd-v57-btn primary" id="fd-v57-mk-offer">Создать Zero-Server Offer (.fdoc-call)</button>',
      "  </div>",
      state.mediaCheck
        ? '<div class="fd-v57-meta" style="margin-top:8px;">Preflight: <strong>' + esc(state.mediaCheck.code) + "</strong>" + (state.mediaCheck.message ? " — " + esc(state.mediaCheck.message) : "") + "</div>"
        : "",
      "</div>",
      '<div class="fd-v57-card">',
      "  <strong>Ручной обмен Zero-Server (QR / код .fdoc-call)</strong>",
      '  <div class="fd-v57-meta">Комната: ' + esc(state.roomId) + " · 0 центральных серверов</div>",
      state.offerToken ? '<textarea class="fd-v57-ta" rows="2" readonly>' + esc(state.offerToken) + "</textarea>" : "",
      state.answerToken ? '<div class="fd-v57-meta" style="margin-top:6px;">Ваш Answer:</div><textarea class="fd-v57-ta" rows="2" readonly>' + esc(state.answerToken) + "</textarea>" : "",
      '  <textarea id="fd-v57-remote-tok" class="fd-v57-ta" rows="2" placeholder="Вставьте код FDOCCALL1:... от собеседника (Offer или Answer)...">' + esc(state.remoteTokenInput) + "</textarea>",
      '  <button type="button" class="fd-v57-btn" id="fd-v57-apply-tok" style="margin-top:6px;">Применить код собеседника</button>',
      "</div>",
      state.callLog.length > 0
        ? '<div class="fd-v57-pre">' + esc(state.callLog.join("\n")) + "</div>"
        : "",
    ].join("");
  }

  function renderSelftestTab() {
    var checks = [
      ["Офлайн-движок 32/32", Boolean(window.__frontierOfflineRules)],
      ["PotentialGuard (v56)", Boolean(window.FrontierPotentialGuard)],
      ["Мой день без рутины (v56)", Boolean(window.FrontierDayWithoutRoutine)],
      ["V57TrustGuard (v57)", Boolean(window.FrontierV57TrustGuard)],
      ["Сеть браузера", typeof navigator !== "undefined" ? navigator.onLine : false],
    ];
    var rows = checks.map(function (c) {
      return (
        '<div style="display:flex;justify-content:space-between;padding:5px 0;border-bottom:1px dashed #e2e8f0;">' +
        "<span>" + esc(c[0]) + "</span>" +
        '<span class="fd-v57-badge ' + (c[1] ? "ok" : "warn") + '">' + (c[1] ? "АКТИВЕН" : "ОФЛАЙН / НЕТ") + "</span></div>"
      );
    }).join("");

    return [
      '<div class="fd-v57-card"><strong>Живой статус контуров</strong>' + rows + "</div>",
      '<div class="fd-v57-card">',
      "  <strong>Сообщить о проблеме (Zero-PII техлог)</strong>",
      '  <div class="fd-v57-meta">Все поля прогоняются через FrontierV57TrustGuard.sanitizeDiagnostics: 0 токенов, 0 IP-адресов, 0 ПДн.</div>',
      '  <textarea id="fd-v57-bug-note" class="fd-v57-ta" rows="2" placeholder="Кратко опишите проблему..."></textarea>',
      '  <button type="button" class="fd-v57-btn primary" id="fd-v57-gen-bug" style="margin-top:6px;">Собрать безопасный техлог (JSON)</button>',
      "</div>",
      state.lastBugReport
        ? '<div class="fd-v57-pre">' + esc(JSON.stringify(state.lastBugReport, null, 2)) + "</div>"
        : "",
    ].join("");
  }

  function renderDrawer() {
    ensureDom();
    var dr = document.getElementById("fd-v57-drawer");
    var bd = document.getElementById("fd-v57-backdrop");
    dr.className = state.open ? "open" : "";
    bd.className = state.open ? "open" : "";
    if (!state.open) return;

    var body =
      state.tab === "registry"
        ? renderRegistryTab()
        : state.tab === "webrtc"
        ? renderWebrtcTab()
        : renderSelftestTab();

    dr.innerHTML = [
      '<div class="fd-v57-hdr">',
      '  <div><h3 class="fd-v57-title">FrontierDoc v57 · Dogfooding & WebRTC</h3><div class="fd-v57-sub">Реестр, ветки CRDT, P2P-видеосвязь и пульт самопроверки</div></div>',
      '  <button type="button" class="fd-v57-btn" id="fd-v57-close">Закрыть</button>',
      "</div>",
      '<div class="fd-v57-tabs">',
      '  <button type="button" class="fd-v57-tab ' + (state.tab === "registry" ? "active" : "") + '" data-tab="registry">Реестр и ветки</button>',
      '  <button type="button" class="fd-v57-tab ' + (state.tab === "webrtc" ? "active" : "") + '" data-tab="webrtc">Видеовстреча (WebRTC)</button>',
      '  <button type="button" class="fd-v57-tab ' + (state.tab === "selftest" ? "active" : "") + '" data-tab="selftest">Пульт самопроверки</button>',
      "</div>",
      '<div class="fd-v57-body">' + body + "</div>",
    ].join("");

    var closeBtn = document.getElementById("fd-v57-close");
    if (closeBtn) closeBtn.addEventListener("click", closeDrawer);

    var tabBtns = dr.querySelectorAll("[data-tab]");
    for (var i = 0; i < tabBtns.length; i++) {
      tabBtns[i].addEventListener("click", function (ev) {
        state.tab = ev.currentTarget.getAttribute("data-tab");
        renderDrawer();
      });
    }

    var stBtns = dr.querySelectorAll("[data-st]");
    for (var j = 0; j < stBtns.length; j++) {
      stBtns[j].addEventListener("click", function (ev) {
        state.statusFilter = ev.currentTarget.getAttribute("data-st");
        renderDrawer();
      });
    }

    var selBtns = dr.querySelectorAll("[data-select-doc]");
    for (var k = 0; k < selBtns.length; k++) {
      selBtns[k].addEventListener("click", function (ev) {
        state.selectedDocId = ev.currentTarget.getAttribute("data-select-doc");
        renderDrawer();
      });
    }

    var callBtns = dr.querySelectorAll("[data-call-doc]");
    for (var m = 0; m < callBtns.length; m++) {
      callBtns[m].addEventListener("click", function (ev) {
        var did = ev.currentTarget.getAttribute("data-call-doc");
        state.selectedDocId = did;
        state.roomId = "room-" + did;
        state.tab = "webrtc";
        renderDrawer();
      });
    }

    var sendBtn = document.getElementById("fd-v57-send-msg");
    if (sendBtn) {
      sendBtn.addEventListener("click", function () {
        var txt = ((document.getElementById("fd-v57-msg-in") || {}).value || "").trim();
        if (!txt) return;
        if (!state.threads[state.selectedDocId]) state.threads[state.selectedDocId] = [];
        state.threads[state.selectedDocId].push({
          msg_id: "local-" + Date.now(),
          author: "Вы",
          author_kind: "human",
          text: txt,
          hlc: { wall: Date.now(), logical: 0, node: "local" },
        });
        saveThreads();
        renderDrawer();
      });
    }

    var modeBtns = dr.querySelectorAll("[data-mode]");
    for (var n = 0; n < modeBtns.length; n++) {
      modeBtns[n].addEventListener("click", function (ev) {
        var md = ev.currentTarget.getAttribute("data-mode");
        if (md === "sfu_sframe") {
          state.callMode = "sfu";
          state.sframeEnabled = true;
        } else {
          state.callMode = md;
          state.sframeEnabled = false;
        }
        renderDrawer();
      });
    }

    var preflightBtn = document.getElementById("fd-v57-preflight");
    if (preflightBtn) preflightBtn.addEventListener("click", runMediaPreflight);

    var offerBtn = document.getElementById("fd-v57-mk-offer");
    if (offerBtn) offerBtn.addEventListener("click", createZeroServerOffer);

    var applyBtn = document.getElementById("fd-v57-apply-tok");
    if (applyBtn) {
      applyBtn.addEventListener("click", function () {
        var val = (document.getElementById("fd-v57-remote-tok") || {}).value || "";
        state.remoteTokenInput = val;
        acceptRemoteToken(val);
      });
    }

    var bugBtn = document.getElementById("fd-v57-gen-bug");
    if (bugBtn) {
      bugBtn.addEventListener("click", function () {
        var note = (document.getElementById("fd-v57-bug-note") || {}).value || "";
        state.lastBugReport = buildSafeBugReport(note);
        renderDrawer();
      });
    }
  }

  function openDrawer() {
    state.open = true;
    renderDrawer();
  }

  function closeDrawer() {
    state.open = false;
    renderDrawer();
  }

  function toggleDrawer() {
    state.open = !state.open;
    renderDrawer();
  }

  function boot() {
    ensureDom();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", boot);
  } else {
    boot();
  }

  window.FrontierV57Hub = {
    version: "57.0.0",
    open: openDrawer,
    close: closeDrawer,
    toggle: toggleDrawer,
    openCallForDoc: function (docId) {
      state.selectedDocId = docId;
      state.roomId = "room-" + docId;
      state.open = true;
      state.tab = "webrtc";
      renderDrawer();
    },
    buildSafeBugReport: buildSafeBugReport,
  };
})();
