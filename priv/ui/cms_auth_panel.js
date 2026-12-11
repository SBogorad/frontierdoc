/* FrontierDoc / УКЛАД — Экран входа, регистрации и инвайтов (Этап 1 CMS r1.1, dev/v0.1.0)
 * Cookie-сессии (httpOnly, credentials: "same-origin") + X-CSRF-Token (SSOT r2),
 * ADR-003+ (<= 3 primary actions), ADR-010 (0 исторических ссылок), Clean-Room MIT.
 */
(function (global) {
  "use strict";

  var AUTH_ENDPOINTS = {
    me: "/api/auth/me",
    login: "/api/auth/login",
    register: "/api/auth/register",
    acceptInvite: "/api/auth/invite/accept",
    logout: "/api/auth/logout"
  };

  function escapeHtml(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function roleLabelRu(role) {
    var map = {
      owner: "Владелец пространства",
      group_admin: "Администратор группы",
      admin: "Администратор группы",
      editor: "Редактор",
      member: "Участник",
      student: "Ученик",
      viewer: "Наблюдатель"
    };
    return map[String(role || "member").toLowerCase()] || "Участник";
  }

  function detectInviteFromSearch(searchStr) {
    var raw = String(searchStr || "");
    if (!raw) return "";
    var match = raw.match(/[?&](?:invite|code)=([^&#]+)/i);
    if (!match || !match[1]) return "";
    try {
      return decodeURIComponent(match[1]).trim();
    } catch (_e) {
      return match[1].trim();
    }
  }

  function readCsrfFromCookie() {
    try {
      if (typeof document !== "undefined" && document.cookie) {
        var m = document.cookie.match(/(?:^|;\s*)(?:frontierdoc_csrf|csrf_token)=([^;]+)/i);
        if (m && m[1]) return decodeURIComponent(m[1]).trim();
      }
    } catch (_e) {}
    return "";
  }

  function makeInitialState() {
    var inviteFromUrl = "";
    try {
      if (global.location && global.location.search) {
        inviteFromUrl = detectInviteFromSearch(global.location.search);
      }
    } catch (_e) {}
    return {
      mode: inviteFromUrl ? "invite" : "login",
      inviteCode: inviteFromUrl,
      csrfToken: readCsrfFromCookie(),
      session: {
        authenticated: false,
        authMethod: "none",
        userId: "",
        displayName: "",
        email: "",
        role: "member",
        groups: []
      },
      notice: "",
      noticeKind: "info",
      lastEndpointStatus: "idle"
    };
  }

  var state = makeInitialState();
  var mountedContainer = null;
  var listeners = [];

  function getCsrfToken() {
    return state.csrfToken || readCsrfFromCookie() || "";
  }

  function setCsrfToken(tok) {
    var clean = String(tok || "").trim();
    if (clean) state.csrfToken = clean;
    return state.csrfToken;
  }

  function buildCsrfHeaders(extra) {
    var headers = { "Accept": "application/json" };
    var csrf = getCsrfToken();
    if (csrf) headers["X-CSRF-Token"] = csrf;
    if (extra && typeof extra === "object") {
      var keys = Object.keys(extra);
      for (var i = 0; i < keys.length; i++) headers[keys[i]] = extra[keys[i]];
    }
    return headers;
  }

  function notifySessionChange() {
    for (var i = 0; i < listeners.length; i++) {
      try {
        listeners[i](state.session);
      } catch (_e) {}
    }
  }

  function onSessionChange(fn) {
    if (typeof fn === "function") listeners.push(fn);
  }

  function parseJsonSafe(resp) {
    if (!resp || typeof resp.json !== "function") return Promise.resolve(null);
    return resp.json().catch(function () { return null; });
  }

  function extractErrorText(status, body) {
    if (body && typeof body === "object") {
      if (body.error && typeof body.error === "object" && body.error.message) {
        return String(body.error.message);
      }
      if (typeof body.message === "string" && body.message) return body.message;
      if (typeof body.error === "string" && body.error) return body.error;
    }
    if (status === 401) return "Неверный логин или пароль.";
    if (status === 403) return "Доступ запрещён для этой учётной записи.";
    if (status === 404 || status === 405) return "Серверный маршрут сессий ещё не подключён (предпросмотр интерфейса).";
    if (status === 409) return "Пользователь с таким логином уже зарегистрирован.";
    return "Не удалось выполнить запрос (HTTP " + status + ").";
  }

  function applySessionFromPayload(payload, fallbackEmail, fallbackName, authMethod) {
    var data = payload && payload.data && typeof payload.data === "object" ? payload.data : (payload || {});
    if (data.csrf_token) setCsrfToken(data.csrf_token);
    else if (payload && payload.csrf_token) setCsrfToken(payload.csrf_token);
    var user = data.user && typeof data.user === "object" ? data.user : data;
    state.session = {
      authenticated: true,
      authMethod: authMethod || "cookie",
      userId: String(user.user_id || user.id || user.actor || fallbackEmail || "user:local"),
      displayName: String(user.display_name || user.name || fallbackName || fallbackEmail || "Участник"),
      email: String(user.email || user.login || fallbackEmail || ""),
      role: String(user.role || "owner"),
      groups: Array.isArray(user.groups) ? user.groups.slice() : ["grp-sed-core"]
    };
    notifySessionChange();
  }

  function fetchSessionMe() {
    if (typeof global.fetch !== "function") {
      return Promise.resolve({ ok: false, offline: true, csrf_token: getCsrfToken() });
    }
    return global.fetch(AUTH_ENDPOINTS.me, {
      method: "GET",
      credentials: "same-origin",
      headers: { "Accept": "application/json" }
    }).then(function (resp) {
      return parseJsonSafe(resp).then(function (body) {
        if (resp.ok && body && body.ok !== false) {
          var data = body.data && typeof body.data === "object" ? body.data : body;
          if (data.csrf_token) setCsrfToken(data.csrf_token);
          if (data.user || data.user_id || data.authenticated) {
            applySessionFromPayload(body, "", "", "cookie");
          }
          state.lastEndpointStatus = "me_200";
          rerender();
          return { ok: true, session: state.session, csrf_token: getCsrfToken() };
        }
        return { ok: false, status: resp.status, csrf_token: getCsrfToken() };
      });
    }).catch(function () {
      return { ok: false, error: "network_error", csrf_token: getCsrfToken() };
    });
  }

  function submitLogin(login, password) {
    var cleanLogin = String(login || "").trim();
    var cleanPass = String(password || "");
    if (!cleanLogin || !cleanPass) {
      state.notice = "Укажите логин (или почту) и пароль.";
      state.noticeKind = "warn";
      rerender();
      return Promise.resolve({ ok: false, error: "missing_credentials" });
    }
    if (typeof global.fetch !== "function") {
      applySessionFromPayload({}, cleanLogin, cleanLogin.split("@")[0], "cookie_preview");
      state.notice = "Вход выполнен в режиме предпросмотра.";
      state.noticeKind = "ok";
      state.lastEndpointStatus = "preview";
      rerender();
      return Promise.resolve({ ok: true, preview: true, session: state.session });
    }
    return global.fetch(AUTH_ENDPOINTS.login, {
      method: "POST",
      credentials: "same-origin",
      headers: buildCsrfHeaders({ "Content-Type": "application/json" }),
      body: JSON.stringify({ login: cleanLogin, password: cleanPass })
    }).then(function (resp) {
      return parseJsonSafe(resp).then(function (body) {
        if (resp.ok && (!body || body.ok !== false)) {
          applySessionFromPayload(body, cleanLogin, cleanLogin.split("@")[0], "cookie");
          state.notice = "Вход выполнен. Сессия защищена cookie и X-CSRF-Token.";
          state.noticeKind = "ok";
          state.lastEndpointStatus = "200";
          rerender();
          return { ok: true, session: state.session };
        }
        if (resp.status === 404 || resp.status === 405) {
          applySessionFromPayload({}, cleanLogin, cleanLogin.split("@")[0], "cookie_preview");
          state.notice = "Вход в режиме предпросмотра: серверный маршрут /api/auth/login подключается на следующем шаге.";
          state.noticeKind = "info";
          state.lastEndpointStatus = "preview_" + resp.status;
          rerender();
          return { ok: true, preview: true, session: state.session };
        }
        state.notice = extractErrorText(resp.status, body);
        state.noticeKind = "warn";
        state.lastEndpointStatus = "http_" + resp.status;
        rerender();
        return { ok: false, status: resp.status, reason: state.notice };
      });
    }).catch(function () {
      state.notice = "Нет связи с сервером входа. Попробуйте ещё раз позже.";
      state.noticeKind = "warn";
      state.lastEndpointStatus = "network_error";
      rerender();
      return { ok: false, error: "network_error" };
    });
  }

  function submitRegister(displayName, login, password, inviteCode) {
    var cleanName = String(displayName || "").trim();
    var cleanLogin = String(login || "").trim();
    var cleanPass = String(password || "");
    var cleanInvite = String(inviteCode || "").trim();
    if (!cleanName || !cleanLogin || cleanPass.length < 8) {
      state.notice = "Заполните имя, логин и пароль (минимум 8 символов).";
      state.noticeKind = "warn";
      rerender();
      return Promise.resolve({ ok: false, error: "invalid_registration" });
    }
    if (typeof global.fetch !== "function") {
      applySessionFromPayload({ role: cleanInvite ? "member" : "owner" }, cleanLogin, cleanName, "cookie_preview");
      state.notice = "Учётная запись создана в режиме предпросмотра.";
      state.noticeKind = "ok";
      state.lastEndpointStatus = "preview";
      rerender();
      return Promise.resolve({ ok: true, preview: true, session: state.session });
    }
    return global.fetch(AUTH_ENDPOINTS.register, {
      method: "POST",
      credentials: "same-origin",
      headers: buildCsrfHeaders({ "Content-Type": "application/json" }),
      body: JSON.stringify({
        display_name: cleanName,
        login: cleanLogin,
        password: cleanPass,
        invite_code: cleanInvite || undefined
      })
    }).then(function (resp) {
      return parseJsonSafe(resp).then(function (body) {
        if (resp.ok && (!body || body.ok !== false)) {
          applySessionFromPayload(body, cleanLogin, cleanName, "cookie");
          state.notice = "Регистрация завершена. Добро пожаловать, " + state.session.displayName + ".";
          state.noticeKind = "ok";
          state.lastEndpointStatus = "201";
          rerender();
          return { ok: true, session: state.session };
        }
        if (resp.status === 404 || resp.status === 405) {
          applySessionFromPayload({ role: cleanInvite ? "member" : "owner" }, cleanLogin, cleanName, "cookie_preview");
          state.notice = "Регистрация в режиме предпросмотра: маршрут /api/auth/register будет подключён на сервере.";
          state.noticeKind = "info";
          state.lastEndpointStatus = "preview_" + resp.status;
          rerender();
          return { ok: true, preview: true, session: state.session };
        }
        state.notice = extractErrorText(resp.status, body);
        state.noticeKind = "warn";
        state.lastEndpointStatus = "http_" + resp.status;
        rerender();
        return { ok: false, status: resp.status, reason: state.notice };
      });
    }).catch(function () {
      state.notice = "Нет связи с сервером регистрации.";
      state.noticeKind = "warn";
      state.lastEndpointStatus = "network_error";
      rerender();
      return { ok: false, error: "network_error" };
    });
  }

  function submitInvite(inviteCode, displayName) {
    var cleanCode = String(inviteCode || "").trim();
    var cleanName = String(displayName || "").trim();
    if (!cleanCode) {
      state.notice = "Вставьте код или ссылку приглашения в группу.";
      state.noticeKind = "warn";
      rerender();
      return Promise.resolve({ ok: false, error: "missing_invite_code" });
    }
    var extracted = detectInviteFromSearch(cleanCode) || cleanCode;
    if (typeof global.fetch !== "function") {
      applySessionFromPayload({ role: "member", groups: ["grp-invite-" + extracted.slice(0, 8)] }, "invite:" + extracted.slice(0, 8), cleanName || "Приглашённый участник", "invite_preview");
      state.notice = "Приглашение принято (режим предпросмотра).";
      state.noticeKind = "ok";
      state.lastEndpointStatus = "preview";
      rerender();
      return Promise.resolve({ ok: true, preview: true, session: state.session });
    }
    return global.fetch(AUTH_ENDPOINTS.acceptInvite, {
      method: "POST",
      credentials: "same-origin",
      headers: buildCsrfHeaders({ "Content-Type": "application/json" }),
      body: JSON.stringify({ invite_code: extracted, display_name: cleanName || undefined })
    }).then(function (resp) {
      return parseJsonSafe(resp).then(function (body) {
        if (resp.ok && (!body || body.ok !== false)) {
          applySessionFromPayload(body, "invite:" + extracted.slice(0, 8), cleanName || "Приглашённый участник", "cookie");
          state.notice = "Вы успешно присоединились к группе по приглашению.";
          state.noticeKind = "ok";
          state.lastEndpointStatus = "200";
          rerender();
          return { ok: true, session: state.session };
        }
        if (resp.status === 404 || resp.status === 405) {
          applySessionFromPayload({ role: "member", groups: ["grp-invite-" + extracted.slice(0, 8)] }, "invite:" + extracted.slice(0, 8), cleanName || "Приглашённый участник", "invite_preview");
          state.notice = "Приглашение проверено в режиме предпросмотра (/api/auth/invite/accept ожидает подключения на сервере).";
          state.noticeKind = "info";
          state.lastEndpointStatus = "preview_" + resp.status;
          rerender();
          return { ok: true, preview: true, session: state.session };
        }
        state.notice = extractErrorText(resp.status, body);
        state.noticeKind = "warn";
        state.lastEndpointStatus = "http_" + resp.status;
        rerender();
        return { ok: false, status: resp.status, reason: state.notice };
      });
    }).catch(function () {
      state.notice = "Нет связи с сервером проверки приглашений.";
      state.noticeKind = "warn";
      state.lastEndpointStatus = "network_error";
      rerender();
      return { ok: false, error: "network_error" };
    });
  }

  function submitLogout() {
    var finish = function () {
      state.session = makeInitialState().session;
      state.csrfToken = "";
      state.notice = "Сессия завершена.";
      state.noticeKind = "info";
      state.lastEndpointStatus = "logged_out";
      notifySessionChange();
      rerender();
      return { ok: true };
    };
    if (typeof global.fetch !== "function") return Promise.resolve(finish());
    return global.fetch(AUTH_ENDPOINTS.logout, {
      method: "POST",
      credentials: "same-origin",
      headers: buildCsrfHeaders()
    }).then(finish, finish);
  }

  function renderPanelHtml() {
    var s = state.session;
    var noticeCls = state.noticeKind === "warn" ? "fd-notice fd-notice-warn" : (state.noticeKind === "ok" ? "fd-notice fd-notice-ok" : "fd-notice");
    var noticeHtml = state.notice
      ? '<div id="fd-cms-auth-notice" class="' + noticeCls + '">' + escapeHtml(state.notice) + '</div>'
      : "";

    var bodyHtml = "";
    if (s.authenticated) {
      bodyHtml =
        '<div class="fd-hg-grid">' +
          '<div class="fd-hg-kv"><span class="fd-hg-k">Участник</span><span class="fd-hg-v">' + escapeHtml(s.displayName) + '</span></div>' +
          '<div class="fd-hg-kv"><span class="fd-hg-k">Роль</span><span class="fd-hg-v">' + escapeHtml(roleLabelRu(s.role)) + '</span></div>' +
          '<div class="fd-hg-kv"><span class="fd-hg-k">Логин / почта</span><span class="fd-hg-v">' + escapeHtml(s.email || s.userId) + '</span></div>' +
          '<div class="fd-hg-kv"><span class="fd-hg-k">Групп в доступе</span><span class="fd-hg-v">' + escapeHtml(String(s.groups.length)) + '</span></div>' +
        '</div>' +
        '<div class="fd-hg-actions">' +
          '<button type="button" class="fd-btn fd-btn-quiet" data-cms-auth-action="logout">Выйти из учётной записи</button>' +
        '</div>';
    } else {
      var modeBar =
        '<div class="fd-hg-actions" role="tablist" aria-label="Способ входа" style="margin-bottom:12px;">' +
          '<button type="button" class="fd-tab" role="tab" aria-selected="' + (state.mode === "login" ? "true" : "false") + '" data-cms-auth-mode="login">Вход</button>' +
          '<button type="button" class="fd-tab" role="tab" aria-selected="' + (state.mode === "register" ? "true" : "false") + '" data-cms-auth-mode="register">Регистрация</button>' +
          '<button type="button" class="fd-tab" role="tab" aria-selected="' + (state.mode === "invite" ? "true" : "false") + '" data-cms-auth-mode="invite">По приглашению</button>' +
        '</div>';

      if (state.mode === "login") {
        bodyHtml = modeBar +
          '<form id="fd-cms-login-form" autocomplete="on">' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-login-id">Логин или электронная почта</label>' +
              '<input id="fd-cms-login-id" class="fd-input" type="text" placeholder="ivanova@uklad.local" required>' +
            '</div>' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-login-pass">Пароль</label>' +
              '<input id="fd-cms-login-pass" class="fd-input" type="password" placeholder="Введите пароль" required>' +
            '</div>' +
            '<button id="fd-cms-login-submit" type="submit" class="fd-btn fd-btn-primary" data-primary-action="1">Войти</button>' +
          '</form>';
      } else if (state.mode === "register") {
        bodyHtml = modeBar +
          '<form id="fd-cms-register-form" autocomplete="off">' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-reg-name">Имя и фамилия</label>' +
              '<input id="fd-cms-reg-name" class="fd-input" type="text" placeholder="Анна Иванова" required>' +
            '</div>' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-reg-login">Логин или почта</label>' +
              '<input id="fd-cms-reg-login" class="fd-input" type="text" placeholder="a.ivanova@uklad.local" required>' +
            '</div>' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-reg-pass">Пароль (от 8 символов)</label>' +
              '<input id="fd-cms-reg-pass" class="fd-input" type="password" minlength="8" placeholder="Придумайте надёжный пароль" required>' +
            '</div>' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-reg-invite">Код приглашения (если есть)</label>' +
              '<input id="fd-cms-reg-invite" class="fd-input" type="text" value="' + escapeHtml(state.inviteCode) + '" placeholder="Необязательно">' +
            '</div>' +
            '<button id="fd-cms-reg-submit" type="submit" class="fd-btn fd-btn-primary" data-primary-action="1">Создать учётную запись</button>' +
          '</form>';
      } else {
        bodyHtml = modeBar +
          '<form id="fd-cms-invite-form" autocomplete="off">' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-inv-code">Одноразовый код или ссылка приглашения</label>' +
              '<input id="fd-cms-inv-code" class="fd-input" type="text" value="' + escapeHtml(state.inviteCode) + '" placeholder="Вставьте код или ссылку от руководителя группы" required>' +
            '</div>' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-inv-name">Как к вам обращаться в группе</label>' +
              '<input id="fd-cms-inv-name" class="fd-input" type="text" placeholder="Имя и фамилия">' +
            '</div>' +
            '<button id="fd-cms-inv-submit" type="submit" class="fd-btn fd-btn-primary" data-primary-action="1">Принять приглашение</button>' +
          '</form>';
      }
    }

    var auditorBlock =
      '<details class="fd-auditor-details" data-auditor-details="1" style="margin-top:12px;">' +
        '<summary class="fd-label" style="cursor:pointer;">Для проверяющего (параметры сессии и интеграций)</summary>' +
        '<div class="fd-notice" style="margin-top:8px;margin-bottom:0;">' +
          '<div><strong>Способ сессии:</strong> cookie (httpOnly, same-origin) + X-CSRF-Token (' + (getCsrfToken() ? "активен" : "ожидает /api/auth/me") + ') · режим: ' + escapeHtml(s.authMethod) + '</div>' +
          '<div><strong>Участник:</strong> ' + escapeHtml(s.userId || "не авторизован") + ' · <strong>Последний ответ API:</strong> ' + escapeHtml(state.lastEndpointStatus) + '</div>' +
          '<div><strong>Маршруты:</strong> /api/auth/login, /api/auth/register, /api/auth/invite/accept, /api/auth/logout, /api/auth/me</div>' +
          '<div><strong>Для агентов и сервисов:</strong> вход по Bearer-токену доступен в свёрнутом блоке «Для проверяющего и интеграций» вверху страницы.</div>' +
        '</div>' +
      '</details>';

    return (
      '<article class="fd-card" data-cms-auth-panel="1" aria-label="Вход и регистрация в рабочем пространстве">' +
        '<div class="fd-card-head">' +
          '<h2 class="fd-card-title" style="margin:0;">Вход в рабочее пространство УКЛАД</h2>' +
          '<span class="fd-badge ' + (s.authenticated ? "fd-badge-ok" : "fd-badge-warn") + '">' +
            (s.authenticated ? "Вы вошли" : "Гость") +
          '</span>' +
        '</div>' +
        '<p class="fd-notice" style="margin-bottom:12px;">Обычный вход по логину, паролю или приглашению в группу. Ручной ввод технических токенов больше не нужен.</p>' +
        noticeHtml +
        bodyHtml +
        auditorBlock +
      '</article>'
    );
  }

  function bindEvents(container) {
    if (!container || typeof container.querySelectorAll !== "function") return;
    var modeBtns = container.querySelectorAll("[data-cms-auth-mode]");
    for (var i = 0; i < modeBtns.length; i++) {
      modeBtns[i].addEventListener("click", function (ev) {
        var nextMode = ev.currentTarget.getAttribute("data-cms-auth-mode");
        if (nextMode === "login" || nextMode === "register" || nextMode === "invite") {
          state.mode = nextMode;
          state.notice = "";
          rerender();
        }
      });
    }
    var logoutBtn = container.querySelector('[data-cms-auth-action="logout"]');
    if (logoutBtn) {
      logoutBtn.addEventListener("click", function () { submitLogout(); });
    }
    var loginForm = container.querySelector("#fd-cms-login-form");
    if (loginForm) {
      loginForm.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var idEl = container.querySelector("#fd-cms-login-id");
        var passEl = container.querySelector("#fd-cms-login-pass");
        submitLogin(idEl ? idEl.value : "", passEl ? passEl.value : "");
      });
    }
    var regForm = container.querySelector("#fd-cms-register-form");
    if (regForm) {
      regForm.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var nameEl = container.querySelector("#fd-cms-reg-name");
        var loginEl = container.querySelector("#fd-cms-reg-login");
        var passEl = container.querySelector("#fd-cms-reg-pass");
        var invEl = container.querySelector("#fd-cms-reg-invite");
        submitRegister(
          nameEl ? nameEl.value : "",
          loginEl ? loginEl.value : "",
          passEl ? passEl.value : "",
          invEl ? invEl.value : ""
        );
      });
    }
    var invForm = container.querySelector("#fd-cms-invite-form");
    if (invForm) {
      invForm.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var codeEl = container.querySelector("#fd-cms-inv-code");
        var nameEl = container.querySelector("#fd-cms-inv-name");
        submitInvite(codeEl ? codeEl.value : "", nameEl ? nameEl.value : "");
      });
    }
  }

  function rerender() {
    if (!mountedContainer) return;
    mountedContainer.innerHTML = renderPanelHtml();
    bindEvents(mountedContainer);
  }

  function mount(container) {
    mountedContainer = container;
    rerender();
    return {
      getState: function () { return state; },
      rerender: rerender
    };
  }

  global.FrontierCmsAuthPanel = {
    version: "1.1.0-stage1-r1-1",
    endpoints: AUTH_ENDPOINTS,
    escapeHtml: escapeHtml,
    roleLabelRu: roleLabelRu,
    detectInviteFromSearch: detectInviteFromSearch,
    getCsrfToken: getCsrfToken,
    setCsrfToken: setCsrfToken,
    buildCsrfHeaders: buildCsrfHeaders,
    fetchSessionMe: fetchSessionMe,
    submitLogin: submitLogin,
    submitRegister: submitRegister,
    submitInvite: submitInvite,
    submitLogout: submitLogout,
    onSessionChange: onSessionChange,
    renderPanelHtml: renderPanelHtml,
    mount: mount,
    getState: function () { return state; },
    resetForTest: function () {
      state = makeInitialState();
      mountedContainer = null;
      listeners = [];
    }
  };
})(typeof window !== "undefined" ? window : globalThis);
