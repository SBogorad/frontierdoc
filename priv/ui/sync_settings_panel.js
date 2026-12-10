/**
 * Автономная панель настройки адреса и токена синхронизации (V54.3-02).
 * По умолчанию адрес пуст — приложение остаётся полностью автономным (0 внешних запросов).
 * Работает в APK и PWA без внешних библиотек.
 *
 * Security model (security sprint 2026-12-10):
 *   - HTTPS only. http:// разрешён ТОЛЬКО для loopback-адресов и только при явном
 *     dev-флаге window.FRONTIER_DEV_ALLOW_HTTP_SYNC === true.
 *   - По умолчанию синхронизация возможна только с same-origin. Внешний origin
 *     должен быть явно перечислен в window.FRONTIER_SYNC_ALLOWED_ORIGINS
 *     (массив точных origin, например ["https://sync.example.org"]).
 *   - Bearer-токен не отправляется ни на один произвольный origin: он используется
 *     только для доверенных (same-origin / allowlist) адресов.
 *   - Весь DOM строится через createElement/textContent; значения полей ввода
 *     присваиваются через .value, а не интерполируются в HTML.
 *   - Токен никогда не логируется и не выводится в UI в открытом виде.
 */
(function (globalScope) {
  const URL_KEY = "frontierdoc_sync_url";
  const TOKEN_KEY = "frontierdoc_sync_token";
  const LOOPBACK_HOSTS = new Set(["localhost", "127.0.0.1", "[::1]", "::1"]);

  function currentLocation() {
    return globalScope.location || null;
  }

  function allowedOrigins() {
    const list = globalScope.FRONTIER_SYNC_ALLOWED_ORIGINS;
    if (!Array.isArray(list)) return [];
    return list.map((entry) => {
      try { return new URL(String(entry)).origin; } catch (_) { return ""; }
    }).filter(Boolean);
  }

  function isTrustedOrigin(origin, locationLike) {
    if (!origin) return false;
    const loc = locationLike || currentLocation();
    if (loc && loc.origin && origin === loc.origin) return true;
    return allowedOrigins().indexOf(origin) !== -1;
  }

  function validateSyncUrl(raw, options) {
    const opts = options || {};
    const trimmed = String(raw === null || raw === undefined ? "" : raw).trim();
    if (trimmed === "") {
      return { ok: true, value: "", origin: "", allowBearer: false, insecure: false, mode: "offline_only" };
    }

    let parsed;
    try {
      parsed = new URL(trimmed);
    } catch (_) {
      return { ok: false, error: "Некорректный адрес сервера: ожидается полный URL вида https://host" };
    }
    if (parsed.username || parsed.password) {
      return { ok: false, error: "В адресе сервера запрещены логин и пароль" };
    }

    const protocol = parsed.protocol.toLowerCase();
    const hostname = String(parsed.hostname || "").toLowerCase();
    const isLoopback = LOOPBACK_HOSTS.has(hostname);
    const devHttpAllowed = opts.allowInsecureLoopback !== undefined
      ? opts.allowInsecureLoopback === true
      : globalScope.FRONTIER_DEV_ALLOW_HTTP_SYNC === true;

    if (protocol !== "https:" && !(protocol === "http:" && isLoopback && devHttpAllowed)) {
      return {
        ok: false,
        error: "Разрешён только HTTPS. HTTP допустим лишь для localhost/127.0.0.1 при явном dev-флаге FRONTIER_DEV_ALLOW_HTTP_SYNC."
      };
    }

    const loc = opts.location || currentLocation();
    if (!isTrustedOrigin(parsed.origin, loc)) {
      return {
        ok: false,
        error: "Синхронизация разрешена только с текущим сайтом или с origin из явного списка FRONTIER_SYNC_ALLOWED_ORIGINS"
      };
    }

    parsed.hash = "";
    const value = parsed.toString().replace(/\/+$/, "");
    return {
      ok: true,
      value: value,
      origin: parsed.origin,
      allowBearer: true,
      insecure: protocol === "http:",
      mode: "sync_enabled"
    };
  }

  function saveSyncSettings(storage, rawUrl, rawToken, options) {
    const checked = validateSyncUrl(rawUrl, options);
    if (!checked.ok) return checked;
    const token = String(rawToken === null || rawToken === undefined ? "" : rawToken).trim();

    if (checked.value === "") {
      storage.removeItem(URL_KEY);
      storage.removeItem(TOKEN_KEY);
      return { ok: true, mode: "offline_only", url: "", hasToken: false, allowBearer: false, origin: "" };
    }

    storage.setItem(URL_KEY, checked.value);
    if (token) storage.setItem(TOKEN_KEY, token);
    else storage.removeItem(TOKEN_KEY);
    return {
      ok: true,
      mode: "sync_enabled",
      url: checked.value,
      origin: checked.origin,
      insecure: checked.insecure,
      hasToken: Boolean(token),
      allowBearer: checked.allowBearer
    };
  }

  function readSyncSettings(storage, options) {
    const rawUrl = storage.getItem(URL_KEY) || "";
    const checked = validateSyncUrl(rawUrl, options);
    if (!checked.ok || checked.value === "") {
      // Устаревший/небезопасный адрес из localStorage НЕ активирует сеть.
      return {
        url: "",
        hasToken: false,
        mode: "offline_only",
        allowBearer: false,
        blocked: !checked.ok,
        reason: checked.error || ""
      };
    }
    return {
      url: checked.value,
      origin: checked.origin,
      hasToken: Boolean(storage.getItem(TOKEN_KEY)),
      mode: "sync_enabled",
      allowBearer: checked.allowBearer,
      insecure: checked.insecure,
      blocked: false,
      reason: ""
    };
  }

  function makeField(doc, tag, attrs, styleText, parent) {
    const el = doc.createElement(tag);
    Object.keys(attrs || {}).forEach((key) => el.setAttribute(key, attrs[key]));
    if (styleText) el.style.cssText = styleText;
    if (parent) parent.appendChild(el);
    return el;
  }

  function mountPanel() {
    if (typeof document === "undefined") return;
    const doc = document;
    const aside = doc.querySelector("#fd-aside-tech") || doc.querySelector("aside.aside");
    if (!aside || doc.getElementById("frontier-sync-settings")) return;

    const current = readSyncSettings(window.localStorage, { location: window.location });
    const box = doc.createElement("section");
    box.id = "frontier-sync-settings";
    box.setAttribute("data-testid", "sync-settings-panel");
    box.style.cssText = "margin-top:14px;padding-top:12px;border-top:1px solid #dfe5ef;";

    const title = makeField(doc, "div", { class: "aside-title" }, null, box);
    title.textContent = "Синхронизация с сервером";

    const modeEl = makeField(doc, "div", { "data-sync-mode": "" },
      "font-size:12px;color:#5a677d;margin-bottom:8px;", box);
    modeEl.textContent = current.url
      ? "Подключён сервер: " + current.url
      : "Полностью автономно (без сервера)";

    const urlLabel = makeField(doc, "label", {}, "display:block;font-size:12px;margin-bottom:6px;", box);
    urlLabel.appendChild(doc.createTextNode("Адрес сервера (необязательно)"));
    const urlEl = makeField(doc, "input", { type: "url", "data-sync-url": "" },
      "width:100%;margin-top:3px;padding:6px 8px;border:1px solid #cbd5e1;border-radius:8px;font-size:12px;", urlLabel);
    urlEl.placeholder = "https://sync.example.org";
    urlEl.value = current.url;

    const tokenLabel = makeField(doc, "label", {}, "display:block;font-size:12px;margin-bottom:8px;", box);
    tokenLabel.appendChild(doc.createTextNode("Токен доступа"));
    const tokenEl = makeField(doc, "input", { type: "password", "data-sync-token": "" },
      "width:100%;margin-top:3px;padding:6px 8px;border:1px solid #cbd5e1;border-radius:8px;font-size:12px;", tokenLabel);
    tokenEl.placeholder = current.hasToken
      ? "Токен сохранён (введите новый для замены)"
      : "Введите токен роли (только для доверенного сервера)";

    const actions = makeField(doc, "div", {}, "display:flex;gap:6px;flex-wrap:wrap;", box);
    const saveBtn = makeField(doc, "button", { type: "button", "data-sync-save": "", class: "action action-secondary" }, null, actions);
    saveBtn.textContent = "Сохранить";
    const flushBtn = makeField(doc, "button", { type: "button", "data-sync-flush": "", class: "action action-secondary" }, null, actions);
    flushBtn.textContent = "Отправить очередь";
    const resetBtn = makeField(doc, "button", { type: "button", "data-sync-reset": "", class: "action action-secondary" }, null, actions);
    resetBtn.textContent = "Автономно";

    const msgEl = makeField(doc, "div", { "data-sync-msg": "" }, "font-size:12px;margin-top:6px;color:#065f46;", box);
    if (current.blocked) {
      msgEl.style.color = "#991b1b";
      msgEl.textContent = "Сохранённый адрес отклонён политикой безопасности. Приложение работает автономно.";
    }

    saveBtn.addEventListener("click", () => {
      const existingTok = window.localStorage.getItem(TOKEN_KEY) || "";
      const res = saveSyncSettings(window.localStorage, urlEl.value, tokenEl.value || existingTok, { location: window.location });
      if (!res.ok) {
        msgEl.style.color = "#991b1b";
        msgEl.textContent = res.error;
        return;
      }
      msgEl.style.color = "#065f46";
      msgEl.textContent = res.mode === "sync_enabled"
        ? "Настройки синхронизации сохранены (Bearer только для доверенного origin)."
        : "Включён полностью автономный режим.";
      modeEl.textContent = res.mode === "sync_enabled"
        ? "Подключён сервер: " + res.url
        : "Полностью автономно (без сервера)";
      tokenEl.value = "";
    });

    resetBtn.addEventListener("click", () => {
      saveSyncSettings(window.localStorage, "", "", { location: window.location });
      urlEl.value = "";
      tokenEl.value = "";
      modeEl.textContent = "Полностью автономно (без сервера)";
      msgEl.style.color = "#065f46";
      msgEl.textContent = "Адрес и токен очищены. Приложение работает без сети.";
    });

    flushBtn.addEventListener("click", async () => {
      try {
        // same-origin endpoint; Bearer в этот запрос не добавляется.
        const resp = await fetch("/api/sync/flush", { method: "POST" });
        const data = await resp.json();
        msgEl.style.color = "#065f46";
        msgEl.textContent = "Очередь проверена: доставлено " + (data.delivered ?? 0) + ", неудач " + (data.failed ?? 0) + ".";
      } catch (err) {
        msgEl.style.color = "#991b1b";
        msgEl.textContent = "Не удалось отправить очередь: " + String(err);
      }
    });

    aside.appendChild(box);
  }

  if (typeof window !== "undefined" && typeof document !== "undefined") {
    const obs = new MutationObserver(() => mountPanel());
    obs.observe(document.documentElement, { childList: true, subtree: true });
    if (document.readyState !== "loading") mountPanel();
    else document.addEventListener("DOMContentLoaded", mountPanel);
  }

  const api = {
    URL_KEY,
    TOKEN_KEY,
    validateSyncUrl,
    saveSyncSettings,
    readSyncSettings,
    isTrustedOrigin,
    allowedOrigins,
    mountPanel
  };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else globalScope.__FRONTIER_SYNC_SETTINGS__ = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
