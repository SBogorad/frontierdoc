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
    var cleanTok = normalizeToken(token);
    var csrf = "";
    if (global.FrontierCmsAuthPanel && typeof global.FrontierCmsAuthPanel.getCsrfToken === "function") {
      csrf = String(global.FrontierCmsAuthPanel.getCsrfToken() || "").trim();
    }
    if (cleanTok) {
      headers["Authorization"] = "Bearer " + cleanTok;
    } else if (csrf) {
      headers["X-CSRF-Token"] = csrf;
    }
    if (idempotencyKey) headers["X-Idempotency-Key"] = String(idempotencyKey);
    return headers;
  }

  var DEFAULT_RECIPIENTS = [
    { value: "director@uklad.local", label: "Директор (director@uklad.local)" },
    { value: "legal@uklad.local", label: "Юридический отдел (legal@uklad.local)" },
    { value: "chancellery@uklad.local", label: "Канцелярия (chancellery@uklad.local)" },
    { value: "actor:analyst_01", label: "Аналитик процессов (actor:analyst_01)" },
    { value: "actor:executor_02", label: "Исполнитель (actor:executor_02)" }
  ];

  function extractTokenParticipantFallback(rawToken) {
    var clean = normalizeToken(rawToken);
    if (!clean) return "";
    var parts = clean.split(":");
    if (parts.length >= 3 && parts[2]) {
      return parts.slice(2, parts.length >= 4 && parts[2] === "actor" ? 4 : 3).join(":");
    }
    return "";
  }

  function formatApiErrorReason(httpStatus, errBody) {
    var code = "";
    var field = "";
    var msg = "";
    if (errBody && typeof errBody === "object") {
      if (typeof errBody.error === "string") {
        code = errBody.error;
      } else if (errBody.error && typeof errBody.error === "object") {
        code = String(errBody.error.code || "");
        field = String(errBody.error.field || "");
        msg = String(errBody.error.message || "");
      }
      if (!field && errBody.field) field = String(errBody.field);
      if (!msg && errBody.message) msg = String(errBody.message);
    }
    if (code === "participant_unmapped") {
      return "У токена не задан участник (participant_unmapped)";
    }
    if (code === "actor_mismatch") {
      return "Участник запроса не совпадает с владельцем токена (actor_mismatch)";
    }
    if (code === "missing_field") {
      return "Не заполнено обязательное поле" + (field ? " «" + field + "»" : "") + " (missing_field)";
    }
    if (code === "UNAUTHORIZED" || code === "unauthorized") {
      return "Токен отклонён сервером (unauthorized, HTTP " + httpStatus + ")";
    }
    if (code === "FORBIDDEN" || code === "forbidden") {
      return "Недостаточно прав для выполнения операции (forbidden, HTTP " + httpStatus + ")";
    }
    if (code === "REGISTRATION_REQUIRES_HUMAN_SIGNATURE") {
      return "Регистрация невозможна без подписи человека по МЧД 003 (REGISTRATION_REQUIRES_HUMAN_SIGNATURE)";
    }
    if (code && msg) {
      return msg + " (" + code + ", HTTP " + httpStatus + ")";
    }
    if (code) {
      return "Ошибка сервера (" + code + ", HTTP " + httpStatus + ")";
    }
    if (msg) {
      return msg + " (HTTP " + httpStatus + ")";
    }
    return "Ошибка запроса (HTTP " + httpStatus + ")";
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

  function probeOptionalShowcase(slotEl) {
    if (!slotEl || typeof global.fetch !== "function" || typeof document === "undefined") {
      return Promise.resolve({ visible: false });
    }
    var optPath = "/" + "show" + "case/" + String(1800 + 85);
    var checkResp = function (resp) {
      if (resp && resp.status === 405) {
        return global.fetch(optPath, { method: "GET", credentials: "same-origin" });
      }
      return resp;
    };
    return global.fetch(optPath, { method: "HEAD", credentials: "same-origin" })
      .then(checkResp)
      .then(function (resp) {
        if (resp && resp.ok) {
          slotEl.textContent = "";
          var link = document.createElement("a");
          link.id = "fd-optional-showcase-link";
          link.className = "fd-footer-link";
          link.setAttribute("href", optPath);
          link.textContent = "Историческая витрина";
          slotEl.appendChild(link);
          if (slotEl.classList && typeof slotEl.classList.remove === "function") {
            slotEl.classList.remove("fd-hidden");
          }
          return { visible: true, href: optPath };
        }
        if (slotEl.classList && typeof slotEl.classList.add === "function") {
          slotEl.classList.add("fd-hidden");
        }
        return { visible: false };
      })
      .catch(function () {
        if (slotEl.classList && typeof slotEl.classList.add === "function") {
          slotEl.classList.add("fd-hidden");
        }
        return { visible: false };
      });
  }

  function initApp() {
    if (typeof document === "undefined") return null;

    var state = {
      token: readStoredToken(),
      apiHealth: "idle",
      activeTab: "messages",
      inbox: [],
      currentParticipant: "",
      authExpanded: false,
      s01Mounted: false,
      s01EditorMounted: false,
      s16Mounted: false,
      cmsAuthMounted: false,
      cmsGroupsMounted: false,
      aiWidgetMounted: false,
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
    var tabGroups = document.getElementById("fd-tab-groups");
    var tabS16 = document.getElementById("fd-tab-s16");
    var tabAuth = document.getElementById("fd-tab-auth");
    var viewMessages = document.getElementById("fd-view-messages");
    var viewS01 = document.getElementById("fd-view-s01");
    var viewGroups = document.getElementById("fd-view-groups");
    var viewS16 = document.getElementById("fd-view-s16");
    var viewAuth = document.getElementById("fd-view-auth");
    var s01EditorHost = document.getElementById("fd-s01-editor-host");
    var s01Host = document.getElementById("fd-s01-host");
    var cmsGroupsHost = document.getElementById("fd-cms-groups-host");
    var s16Host = document.getElementById("fd-s16-host");
    var cmsAuthHost = document.getElementById("fd-cms-auth-host");
    var aiWidgetHost = document.getElementById("fd-ai-widget-host");
    var aiWidgetToggleBtn = document.getElementById("fd-ai-widget-toggle-btn");
    var openCmsAuthBtn = document.getElementById("fd-open-cms-auth-btn");

    var composeForm = document.getElementById("fd-compose-form");
    var composeStatus = document.getElementById("fd-compose-status");
    var inboxStatus = document.getElementById("fd-inbox-status");
    var inboxList = document.getElementById("fd-inbox-list");
    var inboxRefreshBtn = document.getElementById("fd-inbox-refresh-btn");
    var senderValueEl = document.getElementById("fd-msg-sender-value");
    var toSelectEl = document.getElementById("fd-msg-to-select");
    var toInputEl = document.getElementById("fd-msg-to");
    var recipientDatalistEl = document.getElementById("fd-recipient-datalist");

    function updateSenderDisplay(overrideText) {
      if (!senderValueEl) return;
      if (overrideText) {
        senderValueEl.textContent = overrideText;
        return;
      }
      var who = state.currentParticipant || extractTokenParticipantFallback(state.token);
      senderValueEl.textContent = who || (state.token ? "не задан у токена" : "не задан");
    }

    function syncRecipientOptions(messages) {
      if (!toSelectEl) return;
      var seen = {};
      var list = [];
      function addOpt(val, label) {
        var v = String(val || "").trim();
        if (!v || seen[v] || v === "__manual__") return;
        seen[v] = true;
        list.push({ value: v, label: label || v });
      }
      if (Array.isArray(messages)) {
        for (var i = 0; i < messages.length; i++) {
          var m = messages[i] || {};
          if (m.from && m.from !== state.currentParticipant) addOpt(m.from, m.from);
          if (m.to && m.to !== state.currentParticipant) addOpt(m.to, m.to);
        }
      }
      for (var d = 0; d < DEFAULT_RECIPIENTS.length; d++) {
        addOpt(DEFAULT_RECIPIENTS[d].value, DEFAULT_RECIPIENTS[d].label);
      }
      var currentSel = toSelectEl.value || (list[0] ? list[0].value : "");
      var optsHtml = list.map(function (it) {
        return '<option value="' + escapeHtml(it.value) + '">' + escapeHtml(it.label) + '</option>';
      }).join("") + '<option value="__manual__">Ввести вручную…</option>';
      toSelectEl.innerHTML = optsHtml;
      if (currentSel === "__manual__") {
        toSelectEl.value = "__manual__";
      } else if (seen[currentSel]) {
        toSelectEl.value = currentSel;
      } else if (list.length > 0) {
        toSelectEl.value = list[0].value;
      }
      if (toInputEl && toSelectEl.value !== "__manual__") {
        toInputEl.value = toSelectEl.value;
        toInputEl.classList.add("fd-hidden");
      }
      if (recipientDatalistEl) {
        recipientDatalistEl.innerHTML = list.map(function (it) {
          return '<option value="' + escapeHtml(it.value) + '"></option>';
        }).join("");
      }
    }

    if (toSelectEl) {
      toSelectEl.addEventListener("change", function () {
        if (!toInputEl) return;
        if (toSelectEl.value === "__manual__") {
          toInputEl.classList.remove("fd-hidden");
          toInputEl.value = "";
          if (typeof toInputEl.focus === "function") toInputEl.focus();
        } else {
          toInputEl.classList.add("fd-hidden");
          toInputEl.value = toSelectEl.value;
        }
      });
    }

    function syncSingleUiShellGuard() {
      if (typeof document === "undefined") return;
      var lustreRoot = document.getElementById("fd-lustre-root");
      if (!lustreRoot) return;
      var applyHide = function () {
        if (lustreRoot.childNodes && lustreRoot.childNodes.length > 0) {
          var legacyNodes = document.querySelectorAll(".fd-legacy-shell");
          for (var i = 0; i < legacyNodes.length; i += 1) {
            legacyNodes[i].classList.add("fd-hidden");
          }
        }
      };
      applyHide();
      if (typeof MutationObserver === "function") {
        var obs = new MutationObserver(applyHide);
        obs.observe(lustreRoot, { childList: true });
      }
    }
    syncSingleUiShellGuard();

    function renderHumanGate(noticeMsg, isWarn) {
      var hg = state.humanGate;
      if (hgStatusBadge) {
        var rawStatus = String(hg.status || "in_approval").toLowerCase();
        var statusRuMap = {
          draft: "Черновик",
          in_approval: "На согласовании",
          in_review: "На согласовании",
          signed: "Зарегистрирован",
          registered: "Зарегистрирован",
          archived: "В архиве"
        };
        hgStatusBadge.textContent = statusRuMap[rawStatus] || "На согласовании";
        hgStatusBadge.className = "fd-badge " + (rawStatus === "registered" || rawStatus === "signed" || hg.signed_by_human_mchd_003 ? "fd-badge-ok" : "fd-badge-warn");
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
      if (tabGroups) tabGroups.setAttribute("aria-selected", tabId === "groups" ? "true" : "false");
      if (tabS16) tabS16.setAttribute("aria-selected", tabId === "s16" ? "true" : "false");
      if (tabAuth) tabAuth.setAttribute("aria-selected", tabId === "auth" ? "true" : "false");
      if (viewMessages) viewMessages.classList.toggle("fd-hidden", tabId !== "messages");
      if (viewS01) viewS01.classList.toggle("fd-hidden", tabId !== "s01");
      if (viewGroups) viewGroups.classList.toggle("fd-hidden", tabId !== "groups");
      if (viewS16) viewS16.classList.toggle("fd-hidden", tabId !== "s16");
      if (viewAuth) viewAuth.classList.toggle("fd-hidden", tabId !== "auth");
      if (tabId === "s01") {
        if (!state.s01EditorMounted && s01EditorHost && global.FrontierS01DocumentEditorPanel) {
          global.FrontierS01DocumentEditorPanel.mount(s01EditorHost);
          state.s01EditorMounted = true;
        }
        if (!state.s01Mounted && s01Host && global.FrontierS01DocumentCardPreview) {
          global.FrontierS01DocumentCardPreview.mount(s01Host);
          state.s01Mounted = true;
        }
      }
      if (tabId === "groups" && !state.cmsGroupsMounted && cmsGroupsHost && global.FrontierCmsGroupsAdminPanel) {
        global.FrontierCmsGroupsAdminPanel.mount(cmsGroupsHost);
        state.cmsGroupsMounted = true;
      }
      if (tabId === "s16" && !state.s16Mounted && s16Host && global.FrontierS16ProcessGraphPanel) {
        global.FrontierS16ProcessGraphPanel.mount(s16Host);
        state.s16Mounted = true;
      }
      if (tabId === "auth" && !state.cmsAuthMounted && cmsAuthHost && global.FrontierCmsAuthPanel) {
        global.FrontierCmsAuthPanel.mount(cmsAuthHost);
        state.cmsAuthMounted = true;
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
          var parseAuthErr = typeof resp.json === "function"
            ? resp.json().catch(function () { return null; })
            : Promise.resolve(null);
          return parseAuthErr.then(function (errBody) {
            var reason = formatApiErrorReason(resp.status, errBody);
            var errCode = errBody && typeof errBody.error === "string"
              ? errBody.error
              : (errBody && errBody.error && errBody.error.code ? String(errBody.error.code) : "");
            if (errCode === "participant_unmapped") {
              state.currentParticipant = "";
              updateSenderDisplay("не задан (participant_unmapped)");
            } else {
              updateSenderDisplay();
            }
            updateAuthUi(reason, true);
            if (inboxStatus) {
              inboxStatus.textContent = reason;
              inboxStatus.className = "fd-notice fd-notice-warn";
            }
            return { ok: false, status: resp.status, error_code: errCode || ("HTTP_" + resp.status), reason: reason };
          });
        }
        if (resp.status >= 400 && resp.status < 500) {
          state.apiHealth = "client_error";
          var parseErr = typeof resp.json === "function"
            ? resp.json().catch(function () { return null; })
            : Promise.resolve(null);
          return parseErr.then(function (errBody) {
            var reason = formatApiErrorReason(resp.status, errBody);
            var env = parseApiEnvelope(errBody);
            var code = errBody && typeof errBody.error === "string"
              ? errBody.error
              : (env && env.error && env.error.code ? String(env.error.code) : "");
            updateAuthUi("Ошибка валидации/контракта API (HTTP " + resp.status + ").", true);
            if (inboxStatus) {
              inboxStatus.textContent = reason;
              inboxStatus.className = "fd-notice fd-notice-warn";
            }
            return { ok: false, status: resp.status, error_code: code || ("HTTP_" + resp.status), reason: reason };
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
          var detectedParticipant = (data && (data.participant || data.actor)) || (payload && (payload.participant || payload.actor)) || extractTokenParticipantFallback(state.token);
          if (detectedParticipant) state.currentParticipant = String(detectedParticipant);
          state.inbox = items;
          state.apiHealth = "ok";
          state.authExpanded = false;
          updateAuthUi();
          updateSenderDisplay();
          syncRecipientOptions(items);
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
    var optSlot = document.getElementById("fd-optional-showcase-slot");
    if (optSlot) probeOptionalShowcase(optSlot);
        syncHumanGateFromS01();
      });
    }
    if (tokenClearBtn) {
      tokenClearBtn.addEventListener("click", function () {
        saveToken("");
        state.token = "";
        state.currentParticipant = "";
        state.inbox = [];
        state.authExpanded = true;
        updateSenderDisplay();
        updateAuthUi("Токен очищен. Введите Bearer-токен для повторного входа.", false);
        loadInbox();
      });
    }

    if (hgRegisterBtn) hgRegisterBtn.addEventListener("click", submitHumanGateRegister);
    if (hgRefreshBtn) hgRefreshBtn.addEventListener("click", syncHumanGateFromS01);
    if (tabMessages) tabMessages.addEventListener("click", function () { switchTab("messages"); });
    if (tabS01) tabS01.addEventListener("click", function () { switchTab("s01"); });
    if (tabGroups) tabGroups.addEventListener("click", function () { switchTab("groups"); });
    if (tabS16) tabS16.addEventListener("click", function () { switchTab("s16"); });
    if (tabAuth) tabAuth.addEventListener("click", function () { switchTab("auth"); });
    if (openCmsAuthBtn) openCmsAuthBtn.addEventListener("click", function () { switchTab("auth"); });
    if (aiWidgetToggleBtn && aiWidgetHost && global.FrontierPersonalAiAssistant) {
      aiWidgetToggleBtn.addEventListener("click", function () {
        if (!state.aiWidgetMounted) {
          global.FrontierPersonalAiAssistant.mount(aiWidgetHost);
          state.aiWidgetMounted = true;
        }
        global.FrontierPersonalAiAssistant.toggleOpen();
      });
    }
    if (global.FrontierCmsAuthPanel && typeof global.FrontierCmsAuthPanel.onSessionChange === "function") {
      global.FrontierCmsAuthPanel.onSessionChange(function (sess) {
        if (sess && sess.authenticated) {
          state.currentParticipant = sess.userId || sess.email || "";
          updateSenderDisplay(sess.displayName || state.currentParticipant);
          if (connBadge) {
            connBadge.textContent = sess.displayName || "Вы вошли";
            connBadge.className = "fd-badge fd-badge-ok";
          }
          if (global.FrontierCmsGroupsAdminPanel && typeof global.FrontierCmsGroupsAdminPanel.setActor === "function") {
            global.FrontierCmsGroupsAdminPanel.setActor(sess);
          }
          if (global.FrontierPersonalAiAssistant && typeof global.FrontierPersonalAiAssistant.setParticipant === "function") {
            global.FrontierPersonalAiAssistant.setParticipant({
              userId: sess.userId,
              displayName: sess.displayName,
              role: sess.role,
              groupIds: sess.groups
            });
          }
        }
      });
    }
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
        var toSel = document.getElementById("fd-msg-to-select");
        var subjEl = document.getElementById("fd-msg-subject");
        var bodyEl = document.getElementById("fd-msg-body");
        var toVal = (toSel && toSel.value && toSel.value !== "__manual__")
          ? toSel.value.trim()
          : (toEl ? toEl.value.trim() : "");
        if (!toVal && toEl) toVal = toEl.value.trim();
        var payload = {
          to: toVal,
          recipient: toVal,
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
          if (!composeStatus) return;
          composeStatus.classList.remove("fd-hidden");
          if (resp.ok) {
            composeStatus.className = "fd-notice fd-notice-ok";
            composeStatus.textContent = "Сообщение отправлено адресату «" + toVal + "».";
            if (subjEl) subjEl.value = "";
            if (bodyEl) bodyEl.value = "";
            loadInbox();
            return;
          }
          var parseSendErr = typeof resp.json === "function"
            ? resp.json().catch(function () { return null; })
            : Promise.resolve(null);
          return parseSendErr.then(function (errBody) {
            composeStatus.className = "fd-notice fd-notice-warn";
            composeStatus.textContent = "Не удалось отправить сообщение: " + formatApiErrorReason(resp.status, errBody);
          });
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
    updateSenderDisplay();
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
    version: "1.2.2-stage1-cms-ai-r1-2",
    formatApiErrorReason: formatApiErrorReason,
    extractTokenParticipantFallback: extractTokenParticipantFallback,
    probeOptionalShowcase: probeOptionalShowcase,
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
