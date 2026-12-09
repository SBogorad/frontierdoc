/* FrontierDoc / УКЛАД — Клиентский контроллер боевого /app (dev/v0.1.0, ADR-003, ADR-010)
 * 0 правок в src/ (ADR-001), BUILD_APK=0, Clean-Room MIT.
 * Функции: Bearer-токен (localStorage.frontierdoc_api_token) без вывода сырых ошибок 401 до входа,
 * двухсторонний обмен /api/messages/*, вкладка карточки S-01.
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

  function buildAuthHeaders(token) {
    var headers = { "Accept": "application/json" };
    if (token) headers["Authorization"] = "Bearer " + token;
    return headers;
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
      activeTab: "messages",
      inbox: [],
      authExpanded: false,
      s01Mounted: false
    };

    var connBadge = document.getElementById("fd-conn-badge");
    var authToggleBtn = document.getElementById("fd-auth-toggle-btn");
    var authPanel = document.getElementById("fd-auth-panel");
    var authHint = document.getElementById("fd-auth-hint");
    var authForm = document.getElementById("fd-auth-form");
    var tokenInput = document.getElementById("fd-token-input");
    var tokenClearBtn = document.getElementById("fd-token-clear-btn");

    var tabMessages = document.getElementById("fd-tab-messages");
    var tabS01 = document.getElementById("fd-tab-s01");
    var viewMessages = document.getElementById("fd-view-messages");
    var viewS01 = document.getElementById("fd-view-s01");
    var s01Host = document.getElementById("fd-s01-host");

    var composeForm = document.getElementById("fd-compose-form");
    var composeStatus = document.getElementById("fd-compose-status");
    var inboxStatus = document.getElementById("fd-inbox-status");
    var inboxList = document.getElementById("fd-inbox-list");
    var inboxRefreshBtn = document.getElementById("fd-inbox-refresh-btn");

    function updateAuthUi(noticeText, isWarn) {
      var hasToken = Boolean(state.token);
      if (connBadge) {
        connBadge.textContent = hasToken ? "Подключено" : "Требуется токен";
        connBadge.className = "fd-badge " + (hasToken ? "fd-badge-ok" : "fd-badge-warn");
      }
      if (tokenClearBtn) {
        tokenClearBtn.classList.toggle("fd-hidden", !hasToken);
      }
      if (authPanel) {
        var showPanel = !hasToken || state.authExpanded;
        authPanel.classList.toggle("fd-hidden", !showPanel);
      }
      if (authHint && noticeText) {
        authHint.textContent = noticeText;
        authHint.className = "fd-notice" + (isWarn ? " fd-notice-warn" : "");
      }
    }

    function switchTab(tabId) {
      state.activeTab = tabId;
      if (tabMessages) tabMessages.setAttribute("aria-selected", tabId === "messages" ? "true" : "false");
      if (tabS01) tabS01.setAttribute("aria-selected", tabId === "s01" ? "true" : "false");
      if (viewMessages) viewMessages.classList.toggle("fd-hidden", tabId !== "messages");
      if (viewS01) viewS01.classList.toggle("fd-hidden", tabId !== "s01");
      if (tabId === "s01" && !state.s01Mounted && s01Host && global.FrontierS01DocumentCardPreview) {
        global.FrontierS01DocumentCardPreview.mount(s01Host);
        state.s01Mounted = true;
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
      if (typeof global.fetch !== "function") {
        return Promise.resolve({ ok: false });
      }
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
          state.authExpanded = true;
          updateAuthUi("Токен отклонён сервером. Проверьте и введите актуальный Bearer-токен.", true);
          if (inboxStatus) {
            inboxStatus.textContent = "Требуется действующий Bearer-токен для доступа ко входящим.";
            inboxStatus.className = "fd-notice fd-notice-warn";
          }
          return { ok: false, status: resp.status };
        }
        if (!resp.ok) {
          if (inboxStatus) {
            inboxStatus.textContent = "Сервер временно недоступен (HTTP " + resp.status + "). Повторите попытку позже.";
            inboxStatus.className = "fd-notice fd-notice-warn";
          }
          return { ok: false, status: resp.status };
        }
        return resp.json().then(function (payload) {
          var items = Array.isArray(payload) ? payload : (payload.messages || payload.items || payload.inbox || []);
          state.inbox = items;
          state.authExpanded = false;
          updateAuthUi();
          if (inboxStatus) {
            inboxStatus.textContent = "Загружено сообщений: " + items.length;
            inboxStatus.className = "fd-notice fd-notice-ok";
          }
          if (inboxList) inboxList.innerHTML = renderInboxItemsHtml(items);
          return { ok: true, count: items.length };
        });
      }).catch(function () {
        if (inboxStatus) {
          inboxStatus.textContent = "Нет связи с сервером СЭД. Проверьте соединение и нажмите «Обновить».";
          inboxStatus.className = "fd-notice fd-notice-warn";
        }
        return { ok: false };
      });
    }

    if (authToggleBtn) {
      authToggleBtn.addEventListener("click", function () {
        state.authExpanded = !state.authExpanded;
        updateAuthUi();
      });
    }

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

    if (tabMessages) tabMessages.addEventListener("click", function () { switchTab("messages"); });
    if (tabS01) tabS01.addEventListener("click", function () { switchTab("s01"); });
    if (inboxRefreshBtn) inboxRefreshBtn.addEventListener("click", function () { loadInbox(); });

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
        var headers = buildAuthHeaders(state.token);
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
            } else if (resp.status === 401 || resp.status === 403) {
              composeStatus.className = "fd-notice fd-notice-warn";
              composeStatus.textContent = "Токен не принят сервером. Обновите Bearer-токен выше.";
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
    if (state.token) {
      loadInbox();
    }

    return {
      getState: function () { return state; },
      loadInbox: loadInbox,
      switchTab: switchTab
    };
  }

  global.FrontierAppCore = {
    version: "1.0.0",
    target_release: "dev/v0.1.0",
    tokenKey: TOKEN_KEY,
    escapeHtml: escapeHtml,
    normalizeToken: normalizeToken,
    readStoredToken: readStoredToken,
    saveToken: saveToken,
    buildAuthHeaders: buildAuthHeaders,
    renderInboxItemsHtml: renderInboxItemsHtml,
    initApp: initApp
  };

  // PWA (Aegis #342, ADR-010): registration and safe one-time soft reload.
  // Moved verbatim from the old inline app.html block into the thin core controller.
  // `typeof` guard keeps the thin controller evaluable in a non-browser VM (gates).
  if (typeof navigator !== "undefined" && "serviceWorker" in navigator) {
    global.addEventListener("load", function () {
      navigator.serviceWorker.register("/app/sw.js", { scope: "/app" }).then(function (reg) {
        if (reg.update) reg.update().catch(function () {});
      }).catch(function () {});

      var hadController = !!navigator.serviceWorker.controller;
      var reloadedOnce = false;
      navigator.serviceWorker.addEventListener("controllerchange", function () {
        if (!hadController || reloadedOnce) return;
        reloadedOnce = true;
        var formOpen = global.document.querySelector('.drawer.open, [contenteditable="true"]:focus, textarea:focus');
        if (formOpen) return;
        global.location.reload();
      });
    });
  }

  if (typeof document !== "undefined") {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", initApp);
    } else {
      initApp();
    }
  }
})(typeof window !== "undefined" ? window : globalThis);
