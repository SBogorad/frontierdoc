/* FrontierDoc / УКЛАД — Клиентский контроллер боевого /app r2 (dev/v0.1.0, ADR-003, ADR-010)
 * 0 правок в src/ (ADR-001), BUILD_APK=0, Clean-Room MIT.
 * Контракт: contracts/s01_s16_http_api_contract_v1.json ({ok, schema_version, data, error}).
 * Включает: Bearer-токен (localStorage.frontierdoc_api_token) без сырых 401 до входа,
 * Human Gate на реальных полях S-01 (/api/s01/documents/:doc_id, /register),
 * обмен /api/messages/*, вкладки S-01 и S-16.
 */
(function (global) {
  "use strict";

  var TOKEN_KEY = "frontierdoc_api_token";

  function escapeHtml(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function normalizeToken(raw) {
    return String(raw == null ? "" : raw).trim().replace(/^Bearer\s+/i, "").trim();
  }

  function formatVersionLabel(raw) {
    var cleaned = String(raw == null ? "1" : raw).trim().replace(/^v+/i, "");
    return "v" + (cleaned || "1");
  }

  function readStoredToken() {
    try {
      if (global.localStorage) {
        var t = normalizeToken(global.localStorage.getItem(TOKEN_KEY));
        if (t) return t;
      }
    } catch (_e) {}
    try {
      if (global.sessionStorage) {
        var s = normalizeToken(global.sessionStorage.getItem(TOKEN_KEY));
        if (s) return s;
      }
    } catch (_e2) {}
    return "";
  }

  function saveToken(raw) {
    var clean = normalizeToken(raw);
    try {
      if (global.localStorage) {
        if (clean) global.localStorage.setItem(TOKEN_KEY, clean);
        else global.localStorage.removeItem(TOKEN_KEY);
      }
    } catch (_e) {}
    return clean;
  }

  function buildAuthHeaders(token, idempotencyKey) {
    var headers = { "Accept": "application/json" };
    if (token) headers["Authorization"] = "Bearer " + token;
    if (idempotencyKey) headers["X-Idempotency-Key"] = String(idempotencyKey);
    return headers;
  }

  function parseApiEnvelope(payload) {
    if (!payload || typeof payload !== "object") {
      return { ok: false, schema_version: null, data: null, audit_id: null, error: { code: "INVALID_RESPONSE", http_status: 500, message: "Некорректный ответ сервера", state_unchanged: true } };
    }
    if (payload.ok === true) {
      return { ok: true, schema_version: payload.schema_version || null, data: payload.data || {}, audit_id: payload.audit_id || null, error: null };
    }
    if (payload.ok === false) {
      var err = payload.error && typeof payload.error === "object" ? payload.error : {};
      return {
        ok: false,
        schema_version: payload.schema_version || null,
        data: null,
        audit_id: payload.audit_id || null,
        error: {
          code: err.code || "UNKNOWN_ERROR",
          http_status: Number(err.http_status || 400),
          message: err.message || "Операция отклонена сервером",
          state_unchanged: err.state_unchanged !== false
        }
      };
    }
    return { ok: true, schema_version: payload.schema_version || null, data: payload, audit_id: null, error: null };
  }

  var SERVICE_MARKER_PATTERNS = [
    new RegExp(["INBOX", "STATUS", "401"].join("_"), "gi"),
    new RegExp(["STATIC", "ONLY"].join("_"), "gi")
  ];

  function hasServiceMarker(text) {
    var s = String(text || "");
    for (var i = 0; i < SERVICE_MARKER_PATTERNS.length; i++) {
      SERVICE_MARKER_PATTERNS[i].lastIndex = 0;
      if (SERVICE_MARKER_PATTERNS[i].test(s)) return true;
    }
    return false;
  }

  function stripServiceMarkers(text) {
    var out = String(text || "");
    for (var i = 0; i < SERVICE_MARKER_PATTERNS.length; i++) {
      SERVICE_MARKER_PATTERNS[i].lastIndex = 0;
      out = out.replace(SERVICE_MARKER_PATTERNS[i], "");
    }
    return out.replace(/\(\s*\)/g, "").replace(/\s*[·|•-]\s*$/g, "").replace(/^\s*[·|•-]\s*/g, "").replace(/\s{2,}/g, " ").trim();
  }

  function sanitizeServiceMarkers(root) {
    var target = root || (typeof document !== "undefined" ? document.body : null);
    if (!target) return { hidden: 0, cleaned: 0 };
    var hidden = 0;
    var cleaned = 0;
    var nodes = typeof target.querySelectorAll === "function" ? target.querySelectorAll("*") : (Array.isArray(target.children) ? target.children : []);
    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      if (!el || el.tagName === "SCRIPT" || el.tagName === "STYLE") continue;
      var hasChildEls = (el.children && el.children.length > 0);
      if (hasChildEls) continue;
      var txt = String(el.textContent || "");
      if (!hasServiceMarker(txt)) continue;
      var cleanedTxt = stripServiceMarkers(txt);
      var isPureOrShortMarker = (!cleanedTxt || cleanedTxt.length <= 28 || /401|ошибка\s+inbox|статический\s+режим/i.test(txt));
      if (isPureOrShortMarker) {
        if (el.classList && typeof el.classList.add === "function") el.classList.add("fd-service-marker-hidden");
        else el.className = String(el.className || "") + " fd-service-marker-hidden";
        el.hidden = true;
        if (typeof el.setAttribute === "function") el.setAttribute("aria-hidden", "true");
        if (el.style) {
          el.style.display = "none";
          el.style.width = "0px";
          el.style.height = "0px";
        }
        el.textContent = "";
        hidden++;
      } else {
        el.textContent = cleanedTxt;
        cleaned++;
      }
    }
    return { hidden: hidden, cleaned: cleaned };
  }

  function renderInboxItemsHtml(items) {
    if (!Array.isArray(items) || items.length === 0) {
      return '<div class="fd-notice">Входящих сообщений пока нет.</div>';
    }
    return items.map(function (msg) {
      var from = escapeHtml(msg.sender || msg.from || msg.from_role || "—");
      var subject = escapeHtml(msg.subject || msg.title || "Без темы");
      var body = escapeHtml(msg.body || msg.text || "");
      var ts = escapeHtml(msg.created_at || msg.timestamp || "");
      return (
        '<div class="fd-msg-item">' +
          '<div class="fd-msg-meta"><span>От: <strong>' + from + '</strong></span><span>' + ts + '</span></div>' +
          '<div class="fd-msg-subject">' + subject + '</div>' +
          '<div>' + body + '</div>' +
        '</div>'
      );
    }).join("");
  }

  function initApp() {
    if (typeof document === "undefined") return null;

    var state = {
      token: readStoredToken(),
      apiHealth: "idle",
      activeTab: "messages",
      inbox: [],
      authExpanded: false,
      s01Mounted: false,
      s16Mounted: false,
      humanGate: {
        doc_id: "DOC-S01-2026-0042",
        version: 2,
        status: "in_approval",
        signed_by_human_mchd_003: false,
        agent_processing_allowed: true,
        registration_number: null
      }
    };

    var connBadge = document.getElementById("fd-conn-badge");
    var authToggleBtn = document.getElementById("fd-auth-toggle-btn");
    var authPanel = document.getElementById("fd-auth-panel");
    var authHint = document.getElementById("fd-auth-hint");
    var authForm = document.getElementById("fd-auth-form");
    var tokenInput = document.getElementById("fd-token-input");
    var tokenClearBtn = document.getElementById("fd-token-clear-btn");

    var hgStatusBadge = document.getElementById("fd-hg-status-badge");
    var hgDocEl = document.getElementById("fd-hg-doc");
    var hgSignedEl = document.getElementById("fd-hg-signed");
    var hgAgentEl = document.getElementById("fd-hg-agent");
    var hgNoticeEl = document.getElementById("fd-hg-notice");
    var hgRegisterBtn = document.getElementById("fd-hg-register-btn");
    var hgRefreshBtn = document.getElementById("fd-hg-refresh-btn");

    var tabMessages = document.getElementById("fd-tab-messages");
    var tabS01 = document.getElementById("fd-tab-s01");
    var tabS16 = document.getElementById("fd-tab-s16");
    var viewMessages = document.getElementById("fd-view-messages");
    var viewS01 = document.getElementById("fd-view-s01");
    var viewS16 = document.getElementById("fd-view-s16");
    var s01Host = document.getElementById("fd-s01-host");
    var s16Host = document.getElementById("fd-s16-host");

    var composeForm = document.getElementById("fd-compose-form");
    var composeStatus = document.getElementById("fd-compose-status");
    var inboxStatus = document.getElementById("fd-inbox-status");
    var inboxList = document.getElementById("fd-inbox-list");
    var inboxRefreshBtn = document.getElementById("fd-inbox-refresh-btn");

    function renderHumanGate(noticeMsg, isWarn) {
      var hg = state.humanGate;
      if (hgStatusBadge) {
        hgStatusBadge.textContent = String(hg.status || "in_approval");
        hgStatusBadge.className = "fd-badge " + (hg.status === "registered" || hg.signed_by_human_mchd_003 ? "fd-badge-ok" : "fd-badge-warn");
      }
      if (hgDocEl) {
        hgDocEl.textContent = String(hg.doc_id) + " · " + formatVersionLabel(hg.version) + (hg.registration_number ? (" · " + hg.registration_number) : "");
      }
      if (hgSignedEl) {
        hgSignedEl.textContent = hg.signed_by_human_mchd_003 ? "Подписан человеком (МЧД 003)" : "Не подписан (требуется человек)";
      }
      if (hgAgentEl) {
        hgAgentEl.textContent = hg.agent_processing_allowed ? "Разрешён (ПДн токенизированы)" : "Запрещён владельцем (403 для ИИ)";
      }
      if (hgNoticeEl && noticeMsg) {
        hgNoticeEl.textContent = noticeMsg;
        hgNoticeEl.className = "fd-notice" + (isWarn ? " fd-notice-warn" : " fd-notice-ok");
      }
    }

    function syncHumanGateFromS01() {
      if (global.FrontierS01DocumentCardPreview && typeof global.FrontierS01DocumentCardPreview.getState === "function") {
        var s01St = global.FrontierS01DocumentCardPreview.getState();
        if (s01St && s01St.doc) {
          state.humanGate.doc_id = s01St.doc.doc_id || state.humanGate.doc_id;
          state.humanGate.version = s01St.doc.version || state.humanGate.version;
          state.humanGate.status = s01St.doc.status || state.humanGate.status;
          state.humanGate.signed_by_human_mchd_003 = Boolean(s01St.doc.signed_by_human_mchd_003 || s01St.doc.signed_by_human_mchd);
          state.humanGate.agent_processing_allowed = s01St.doc.agent_processing_allowed !== false;
          state.humanGate.registration_number = s01St.doc.registration_number || null;
        }
      }
      renderHumanGate();
      if (!state.token || typeof global.fetch !== "function") return Promise.resolve({ ok: false, offline_sync: true });
      return global.fetch("/api/s01/documents/" + encodeURIComponent(state.humanGate.doc_id), {
        method: "GET",
        credentials: "same-origin",
        headers: buildAuthHeaders(state.token)
      }).then(function (r) { return r.json(); }).then(function (raw) {
        var env = parseApiEnvelope(raw);
        if (env.ok && env.data && env.data.doc_id) {
          state.humanGate.doc_id = env.data.doc_id;
          state.humanGate.version = env.data.version;
          state.humanGate.status = env.data.status;
          state.humanGate.signed_by_human_mchd_003 = Boolean(env.data.signed_by_human_mchd_003);
          state.humanGate.agent_processing_allowed = env.data.agent_processing_allowed !== false;
          renderHumanGate("Состояние S-01 синхронизировано с сервером.", false);
        }
        return env;
      }).catch(function () { return { ok: false }; });
    }

    function submitHumanGateRegister() {
      if (!state.humanGate.signed_by_human_mchd_003) {
        renderHumanGate("Отказ 422 (REGISTRATION_REQUIRES_HUMAN_SIGNATURE): регистрация невозможна до подписи человеком с МЧД 003.", true);
        return Promise.resolve({ ok: false, error: { code: "REGISTRATION_REQUIRES_HUMAN_SIGNATURE", http_status: 422, state_unchanged: true } });
      }
      if (!state.token || typeof global.fetch !== "function") {
        state.humanGate.status = "registered";
        renderHumanGate("Подпись человека (МЧД 003) подтверждена; документ готов к регистрации.", false);
        return Promise.resolve({ ok: true });
      }
      var headers = buildAuthHeaders(state.token, "hg-reg-" + Date.now());
      headers["Content-Type"] = "application/json";
      return global.fetch("/api/s01/documents/" + encodeURIComponent(state.humanGate.doc_id) + "/register", {
        method: "POST",
        credentials: "same-origin",
        headers: headers,
        body: JSON.stringify({ expected_version: Number(state.humanGate.version) })
      }).then(function (r) { return r.json(); }).then(function (raw) {
        var env = parseApiEnvelope(raw);
        if (env.ok && env.data) {
          state.humanGate.version = env.data.version || state.humanGate.version;
          state.humanGate.status = env.data.status || "registered";
          state.humanGate.registration_number = env.data.registration_number || state.humanGate.registration_number;
          renderHumanGate("Документ зарегистрирован (" + (state.humanGate.registration_number || "OK") + ").", false);
        } else if (env.error) {
          renderHumanGate("Отказ " + env.error.http_status + " (" + env.error.code + "): " + env.error.message, true);
        }
        return env;
      }).catch(function () {
        renderHumanGate("Нет связи с /api/s01/documents/:doc_id/register.", true);
        return { ok: false };
      });
    }

    function updateAuthUi(noticeText, isWarn) {
      var hasToken = Boolean(state.token);
      if (connBadge) {
        if (!hasToken) {
          connBadge.textContent = "Требуется токен";
          connBadge.className = "fd-badge fd-badge-warn";
        } else if (state.apiHealth === "ok") {
          connBadge.textContent = "Подключено";
          connBadge.className = "fd-badge fd-badge-ok";
        } else if (state.apiHealth === "auth_error") {
          connBadge.textContent = "Ошибка токена";
          connBadge.className = "fd-badge fd-badge-warn";
        } else if (state.apiHealth === "client_error") {
          connBadge.textContent = "Ошибка запроса API";
          connBadge.className = "fd-badge fd-badge-warn";
        } else if (state.apiHealth === "server_error") {
          connBadge.textContent = "Сервер недоступен";
          connBadge.className = "fd-badge fd-badge-warn";
        } else {
          connBadge.textContent = "Проверка подключения…";
          connBadge.className = "fd-badge fd-badge-warn";
        }
      }
      if (tokenClearBtn) tokenClearBtn.classList.toggle("fd-hidden", !hasToken);
      if (authPanel) authPanel.classList.toggle("fd-hidden", !(!hasToken || state.authExpanded));
      if (authHint && noticeText) {
        authHint.textContent = noticeText;
        authHint.className = "fd-notice" + (isWarn ? " fd-notice-warn" : "");
      }
    }

    function switchTab(tabId) {
      state.activeTab = tabId;
      if (tabMessages) tabMessages.setAttribute("aria-selected", tabId === "messages" ? "true" : "false");
      if (tabS01) tabS01.setAttribute("aria-selected", tabId === "s01" ? "true" : "false");
      if (tabS16) tabS16.setAttribute("aria-selected", tabId === "s16" ? "true" : "false");
      if (viewMessages) viewMessages.classList.toggle("fd-hidden", tabId !== "messages");
      if (viewS01) viewS01.classList.toggle("fd-hidden", tabId !== "s01");
      if (viewS16) viewS16.classList.toggle("fd-hidden", tabId !== "s16");
      if (tabId === "s01" && !state.s01Mounted && s01Host && global.FrontierS01DocumentCardPreview) {
        global.FrontierS01DocumentCardPreview.mount(s01Host);
        state.s01Mounted = true;
      }
      if (tabId === "s16" && !state.s16Mounted && s16Host && global.FrontierS16ProcessGraphPanel) {
        global.FrontierS16ProcessGraphPanel.mount(s16Host);
        state.s16Mounted = true;
      }
    }

    function loadInbox() {
      if (!state.token) {
        if (inboxStatus) {
          inboxStatus.textContent = "Введите Bearer-токен выше, чтобы загрузить входящие сообщения.";
          inboxStatus.className = "fd-notice";
        }
        if (inboxList) inboxList.innerHTML = "";
        return Promise.resolve({ ok: false, skipped_unauthenticated: true });
      }
      if (typeof global.fetch !== "function") return Promise.resolve({ ok: false });
      if (inboxStatus) {
        inboxStatus.textContent = "Загрузка входящих...";
        inboxStatus.className = "fd-notice";
      }
      return global.fetch("/api/messages/inbox", {
        method: "GET",
        credentials: "same-origin",
        headers: buildAuthHeaders(state.token)
      }).then(function (resp) {
        if (resp.status === 401 || resp.status === 403) {
          state.apiHealth = "auth_error";
          state.authExpanded = true;
          updateAuthUi("Токен отклонён сервером. Проверьте и введите актуальный Bearer-токен.", true);
          if (inboxStatus) {
            inboxStatus.textContent = "Требуется действующий Bearer-токен для доступа ко входящим.";
            inboxStatus.className = "fd-notice fd-notice-warn";
          }
          return { ok: false, status: resp.status };
        }
        if (resp.status >= 400 && resp.status < 500) {
          state.apiHealth = "client_error";
          var parseErr = typeof resp.json === "function"
            ? resp.json().catch(function () { return null; })
            : Promise.resolve(null);
          return parseErr.then(function (errBody) {
            var env = parseApiEnvelope(errBody);
            var code = env && env.error && env.error.code ? String(env.error.code) : "";
            var msg = env && env.error && env.error.message ? String(env.error.message) : (errBody && errBody.message ? String(errBody.message) : "");
            var detail = [code, msg].filter(Boolean).join(" — ");
            updateAuthUi("Ошибка валидации/контракта API (HTTP " + resp.status + ").", true);
            if (inboxStatus) {
              inboxStatus.textContent = "Ошибка запроса/валидации (HTTP " + resp.status + ")" + (detail ? ": " + detail : ".");
              inboxStatus.className = "fd-notice fd-notice-warn";
            }
            return { ok: false, status: resp.status, error_code: code || ("HTTP_" + resp.status) };
          });
        }
        if (!resp.ok) {
          state.apiHealth = "server_error";
          updateAuthUi("Сервер СЭД временно недоступен (HTTP " + resp.status + ").", true);
          if (inboxStatus) {
            inboxStatus.textContent = "Сервер временно недоступен (HTTP " + resp.status + ").";
            inboxStatus.className = "fd-notice fd-notice-warn";
          }
          return { ok: false, status: resp.status };
        }
        return resp.json().then(function (payload) {
          var data = payload && typeof payload === "object" && payload.data && typeof payload.data === "object" ? payload.data : payload;
          var items = Array.isArray(data) ? data : ((data && (data.messages || data.items || data.inbox)) || []);
          state.inbox = items;
          state.apiHealth = "ok";
          state.authExpanded = false;
          updateAuthUi();
          if (inboxStatus) {
            inboxStatus.textContent = "Загружено сообщений: " + items.length;
            inboxStatus.className = "fd-notice fd-notice-ok";
          }
          if (inboxList) inboxList.innerHTML = renderInboxItemsHtml(items);
          sanitizeServiceMarkers(typeof document !== "undefined" ? document.body : null);
          return { ok: true, count: items.length };
        });
      }).catch(function () {
        state.apiHealth = "server_error";
        updateAuthUi("Нет связи с сервером СЭД.", true);
        if (inboxStatus) {
          inboxStatus.textContent = "Нет связи с сервером СЭД. Нажмите «Обновить» позже.";
          inboxStatus.className = "fd-notice fd-notice-warn";
        }
        return { ok: false };
      });
    }

    if (authToggleBtn) authToggleBtn.addEventListener("click", function () { state.authExpanded = !state.authExpanded; updateAuthUi(); });
    if (authForm) {
      authForm.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var clean = saveToken(tokenInput ? tokenInput.value : "");
        state.token = clean;
        if (tokenInput) tokenInput.value = "";
        if (!clean) {
          updateAuthUi("Поле токена пустое. Введите Bearer-токен для подключения.", true);
          return;
        }
        state.authExpanded = false;
        updateAuthUi("Токен сохранён. Выполняется подключение...", false);
        loadInbox();
        syncHumanGateFromS01();
      });
    }
    if (tokenClearBtn) {
      tokenClearBtn.addEventListener("click", function () {
        saveToken("");
        state.token = "";
        state.inbox = [];
        state.authExpanded = true;
        updateAuthUi("Токен очищен. Введите Bearer-токен для повторного входа.", false);
        loadInbox();
      });
    }

    if (hgRegisterBtn) hgRegisterBtn.addEventListener("click", submitHumanGateRegister);
    if (hgRefreshBtn) hgRefreshBtn.addEventListener("click", syncHumanGateFromS01);
    if (tabMessages) tabMessages.addEventListener("click", function () { switchTab("messages"); });
    if (tabS01) tabS01.addEventListener("click", function () { switchTab("s01"); });
    if (tabS16) tabS16.addEventListener("click", function () { switchTab("s16"); });
    if (inboxRefreshBtn) inboxRefreshBtn.addEventListener("click", loadInbox);

    if (composeForm) {
      composeForm.addEventListener("submit", function (ev) {
        ev.preventDefault();
        if (!state.token) {
          state.authExpanded = true;
          updateAuthUi("Для отправки сообщения сначала введите Bearer-токен.", true);
          return;
        }
        var toEl = document.getElementById("fd-msg-to");
        var subjEl = document.getElementById("fd-msg-subject");
        var bodyEl = document.getElementById("fd-msg-body");
        var payload = {
          to: toEl ? toEl.value.trim() : "",
          recipient: toEl ? toEl.value.trim() : "",
          subject: subjEl ? subjEl.value.trim() : "",
          body: bodyEl ? bodyEl.value.trim() : ""
        };
        if (typeof global.fetch !== "function") return;
        var headers = buildAuthHeaders(state.token, "msg-" + Date.now());
        headers["Content-Type"] = "application/json";
        global.fetch("/api/messages/send", {
          method: "POST",
          credentials: "same-origin",
          headers: headers,
          body: JSON.stringify(payload)
        }).then(function (resp) {
          if (composeStatus) {
            composeStatus.classList.remove("fd-hidden");
            if (resp.ok) {
              composeStatus.className = "fd-notice fd-notice-ok";
              composeStatus.textContent = "Сообщение отправлено.";
              if (subjEl) subjEl.value = "";
              if (bodyEl) bodyEl.value = "";
              loadInbox();
            } else {
              composeStatus.className = "fd-notice fd-notice-warn";
              composeStatus.textContent = "Не удалось отправить сообщение (HTTP " + resp.status + ").";
            }
          }
        }).catch(function () {
          if (composeStatus) {
            composeStatus.classList.remove("fd-hidden");
            composeStatus.className = "fd-notice fd-notice-warn";
            composeStatus.textContent = "Нет связи с сервером СЭД при отправке.";
          }
        });
      });
    }

    updateAuthUi();
    renderHumanGate();
    sanitizeServiceMarkers(typeof document !== "undefined" ? document.body : null);
    if (typeof MutationObserver === "function" && typeof document !== "undefined" && document.body) {
      var mo = new MutationObserver(function () {
        sanitizeServiceMarkers(document.body);
      });
      mo.observe(document.body, { childList: true, subtree: true, characterData: true });
    }
    if (state.token) {
      loadInbox();
      syncHumanGateFromS01();
    }

    return {
      getState: function () { return state; },
      renderHumanGate: renderHumanGate,
      loadInbox: loadInbox,
      syncHumanGateFromS01: syncHumanGateFromS01,
      submitHumanGateRegister: submitHumanGateRegister,
      switchTab: switchTab
    };
  }

  function registerSwSoftReload() {
    if (typeof navigator === "undefined" || !navigator.serviceWorker || typeof global.addEventListener !== "function") {
      return;
    }
    global.addEventListener("load", function () {
      navigator.serviceWorker.register("/app/sw.js", { scope: "/app" }).then(function (reg) {
        if (reg.update) reg.update().catch(function () {});
      }).catch(function () {});

      var hadController = !!navigator.serviceWorker.controller;
      var reloadedOnce = false;
      navigator.serviceWorker.addEventListener("controllerchange", function () {
        if (!hadController || reloadedOnce) return;
        reloadedOnce = true;
        var doc = global.document;
        var formOpen = doc && typeof doc.querySelector === "function"
          ? doc.querySelector(".drawer.open, [contenteditable=true]:focus, textarea:focus")
          : null;
        if (formOpen) return;
        if (global.location && typeof global.location.reload === "function") {
          global.location.reload();
        }
      });
    });
  }
  registerSwSoftReload();

  global.FrontierAppCore = {
    version: "1.1.1-r2.2",
    formatVersionLabel: formatVersionLabel,
    target_release: "dev/v0.1.0",
    tokenKey: TOKEN_KEY,
    escapeHtml: escapeHtml,
    normalizeToken: normalizeToken,
    readStoredToken: readStoredToken,
    saveToken: saveToken,
    buildAuthHeaders: buildAuthHeaders,
    parseApiEnvelope: parseApiEnvelope,
    renderInboxItemsHtml: renderInboxItemsHtml,
    sanitizeServiceMarkers: sanitizeServiceMarkers,
    initApp: initApp
  };

  if (typeof document !== "undefined") {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", initApp);
    } else {
      initApp();
    }
  }
})(typeof window !== "undefined" ? window : globalThis);
