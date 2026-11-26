export function configure(url, token) {
  try {
    if (typeof window.setFrontierSync === "function") {
      return window.setFrontierSync({ url: url, token: token }) === true;
    }
    // Шим не активен (веб-режим): сохраняем настройку явно, без логирования токена.
    if (url) {
      window.localStorage.setItem("frontierdoc_sync_url", url);
    } else {
      window.localStorage.removeItem("frontierdoc_sync_url");
    }
    if (token) {
      window.localStorage.setItem("frontierdoc_sync_token", token);
    } else {
      window.localStorage.removeItem("frontierdoc_sync_token");
    }
    return url === "" || /^https?:\/\//i.test(url);
  } catch (_) {
    return false;
  }
}

export function current_url() {
  try {
    return window.localStorage.getItem("frontierdoc_sync_url") || "";
  } catch (_) {
    return "";
  }
}

export function status() {
  try {
    if (typeof window.frontierSyncStatus === "function") {
      return window.frontierSyncStatus();
    }
  } catch (_) { /* noop */ }
  return window.localStorage.getItem("frontierdoc_sync_url")
    ? "Настройка сохранена. Статус доступен после перезагрузки офлайн-режима."
    : "Синхронизация выключена — данные остаются на устройстве.";
}
