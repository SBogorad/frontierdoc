/**
 * Автономная панель настройки адреса и токена синхронизации (V54.3-02).
 * По умолчанию адрес пуст — приложение остаётся полностью автономным (0 внешних запросов).
 * Работает в APK и PWA без внешних библиотек.
 */
(function (globalScope) {
  const URL_KEY = "frontierdoc_sync_url";
  const TOKEN_KEY = "frontierdoc_sync_token";

  function validateSyncUrl(raw) {
    const trimmed = String(raw || "").trim();
    if (trimmed === "") return { ok: true, value: "" };
    if (!/^https?:\/\/[^\s]+$/i.test(trimmed)) {
      return { ok: false, error: "Адрес сервера должен начинаться с http:// или https://" };
    }
    return { ok: true, value: trimmed.replace(/\/+$/, "") };
  }

  function saveSyncSettings(storage, rawUrl, rawToken) {
    const checked = validateSyncUrl(rawUrl);
    if (!checked.ok) return checked;
    const token = String(rawToken || "").trim();
    if (checked.value === "") {
      storage.removeItem(URL_KEY);
      storage.removeItem(TOKEN_KEY);
      return { ok: true, mode: "offline_only", url: "", hasToken: false };
    }
    storage.setItem(URL_KEY, checked.value);
    if (token) storage.setItem(TOKEN_KEY, token);
    else storage.removeItem(TOKEN_KEY);
    return { ok: true, mode: "sync_enabled", url: checked.value, hasToken: Boolean(token) };
  }

  function readSyncSettings(storage) {
    const url = storage.getItem(URL_KEY) || "";
    const token = storage.getItem(TOKEN_KEY) || "";
    return {
      url,
      hasToken: Boolean(token),
      mode: url ? "sync_enabled" : "offline_only",
    };
  }

  function mountPanel() {
    if (typeof document === "undefined") return;
    const aside = document.querySelector("#fd-aside-tech") || document.querySelector("aside.aside");
    if (!aside || document.getElementById("frontier-sync-settings")) return;

    const current = readSyncSettings(window.localStorage);
    const box = document.createElement("section");
    box.id = "frontier-sync-settings";
    box.setAttribute("data-testid", "sync-settings-panel");
    box.style.cssText = "margin-top:14px;padding-top:12px;border-top:1px solid #dfe5ef;";
    box.innerHTML = `
      <div class="aside-title">Синхронизация с сервером</div>
      <div style="font-size:12px;color:#5a677d;margin-bottom:8px;" data-sync-mode>
        ${current.mode === "sync_enabled" ? "Подключён сервер: " + current.url : "Полностью автономно (без сервера)"}
      </div>
      <label style="display:block;font-size:12px;margin-bottom:6px;">
        Адрес сервера (необязательно)
        <input type="url" data-sync-url value="${current.url.replace(/"/g, "&quot;")}"
          placeholder="http://192.168.1.10:4000"
          style="width:100%;margin-top:3px;padding:6px 8px;border:1px solid #cbd5e1;border-radius:8px;font-size:12px;">
      </label>
      <label style="display:block;font-size:12px;margin-bottom:8px;">
        Токен доступа
        <input type="password" data-sync-token value=""
          placeholder="${current.hasToken ? "Токен сохранён (введите новый для замены)" : "Введите токен роли"}"
          style="width:100%;margin-top:3px;padding:6px 8px;border:1px solid #cbd5e1;border-radius:8px;font-size:12px;">
      </label>
      <div style="display:flex;gap:6px;flex-wrap:wrap;">
        <button type="button" class="action action-secondary" data-sync-save>Сохранить</button>
        <button type="button" class="action action-secondary" data-sync-flush>Отправить очередь</button>
        <button type="button" class="action action-secondary" data-sync-reset>Автономно</button>
      </div>
      <div data-sync-msg style="font-size:12px;margin-top:6px;color:#065f46;"></div>
    `;

    const msgEl = box.querySelector("[data-sync-msg]");
    const modeEl = box.querySelector("[data-sync-mode]");
    const urlEl = box.querySelector("[data-sync-url]");
    const tokEl = box.querySelector("[data-sync-token]");

    box.querySelector("[data-sync-save]")?.addEventListener("click", () => {
      const existingTok = window.localStorage.getItem(TOKEN_KEY) || "";
      const res = saveSyncSettings(window.localStorage, urlEl.value, tokEl.value || existingTok);
      if (!res.ok) {
        msgEl.style.color = "#991b1b";
        msgEl.textContent = res.error;
        return;
      }
      msgEl.style.color = "#065f46";
      msgEl.textContent = res.mode === "sync_enabled" ? "Настройки синхронизации сохранены." : "Включён полностью автономный режим.";
      modeEl.textContent = res.mode === "sync_enabled" ? "Подключён сервер: " + res.url : "Полностью автономно (без сервера)";
      tokEl.value = "";
    });

    box.querySelector("[data-sync-reset]")?.addEventListener("click", () => {
      saveSyncSettings(window.localStorage, "", "");
      urlEl.value = "";
      tokEl.value = "";
      modeEl.textContent = "Полностью автономно (без сервера)";
      msgEl.style.color = "#065f46";
      msgEl.textContent = "Адрес и токен очищены. Приложение работает без сети.";
    });

    box.querySelector("[data-sync-flush]")?.addEventListener("click", async () => {
      try {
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

  const api = { URL_KEY, TOKEN_KEY, validateSyncUrl, saveSyncSettings, readSyncSettings };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else globalScope.__FRONTIER_SYNC_SETTINGS__ = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
