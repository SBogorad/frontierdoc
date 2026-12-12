// Минимальный JS-FFI мост для Gleam + Lustre (без innerHTML и без бизнес-логики).
// Обслуживает только браузерные API: cookie CSRF, localStorage token fallback и origin.

export function read_csrf_cookie() {
  if (typeof document === "undefined" || !document.cookie) return "";
  const match = document.cookie.match(/(?:^|;\s*)(?:fd_csrf|csrf_token|XSRF-TOKEN)=([^;]+)/);
  return match ? decodeURIComponent(match[1]) : "";
}

export function read_bearer_token() {
  if (typeof localStorage === "undefined") return "";
  try {
    return (
      localStorage.getItem("fd_bearer_token") ||
      localStorage.getItem("frontierdoc_api_token") ||
      localStorage.getItem("frontierdoc_token") ||
      ""
    );
  } catch (_e) {
    return "";
  }
}

export function save_bearer_token(raw_token) {
  if (typeof localStorage === "undefined") return;
  const clean = String(raw_token || "").trim().replace(/^Bearer\s+/i, "").trim();
  try {
    if (clean) {
      localStorage.setItem("fd_bearer_token", clean);
      localStorage.setItem("frontierdoc_api_token", clean);
    } else {
      localStorage.removeItem("fd_bearer_token");
      localStorage.removeItem("frontierdoc_api_token");
      localStorage.removeItem("frontierdoc_token");
    }
  } catch (_e) {}
}

export function clear_bearer_token() {
  if (typeof localStorage === "undefined") return;
  try {
    localStorage.removeItem("fd_bearer_token");
    localStorage.removeItem("frontierdoc_api_token");
    localStorage.removeItem("frontierdoc_token");
  } catch (_e) {}
}

export function current_origin() {
  if (typeof window !== "undefined" && window.location && window.location.origin) {
    return window.location.origin;
  }
  return "http://localhost:4000";
}
