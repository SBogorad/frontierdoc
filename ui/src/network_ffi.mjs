// Наблюдаем за сетевым статусом браузера. Офлайн бейдж — спокойный,
// без всплывающих окон (Calm UI 4±1).

export function init(onOffline, onOnline) {
  if (typeof window === "undefined") return;
  const fireOffline = () => { try { onOffline(); } catch (_) { /* noop */ } };
  const fireOnline = () => { try { onOnline(); } catch (_) { /* noop */ } };
  if (navigator.onLine === false || window.__FRONTIER_OFFLINE__) fireOffline();
  window.addEventListener("offline", fireOffline);
  window.addEventListener("online", fireOnline);
}
