// Минимальный JS-FFI мост для Gleam + Lustre (без innerHTML и без бизнес-логики).
// Обслуживает только браузерные API: cookie CSRF, localStorage token fallback, origin и Service Worker.

export function read_csrf_cookie() {
  if (typeof document === "undefined" || !document.cookie) return "";
  const match = document.cookie.match(/(?:^|;\s*)(?:frontierdoc_csrf|fd_csrf|csrf_token|XSRF-TOKEN)=([^;]+)/);
  return match ? decodeURIComponent(match[1]) : "";
}

export function read_bearer_token() {
  if (typeof localStorage === "undefined") return "";
  return localStorage.getItem("fd_bearer_token") || localStorage.getItem("frontierdoc_token") || "";
}

export function current_origin() {
  if (typeof window !== "undefined" && window.location && window.location.origin) {
    return window.location.origin;
  }
  return "http://localhost:4000";
}

export function register_sw() {
  if (typeof navigator !== "undefined" && "serviceWorker" in navigator) {
    navigator.serviceWorker.register("/app/static/sw.js").catch(() => {});
    return true;
  }
  return false;
}
