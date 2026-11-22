// Тонкая обвязка над EventSource для Lustre.
// Держит одно соединение и пробрасывает события в Gleam-колбэк.

let source = null;
let status = "disconnected";

export function connect(url, onMessage, onStatus) {
  try {
    // Zero-Server (APK): никакого SSE-соединения нет; честно показываем Offline.
    if (typeof window !== "undefined" && window.__FRONTIER_OFFLINE__) {
      status = "disconnected";
      onStatus(status);
      return;
    }
    if (source) source.close();
    source = new EventSource(url);

    source.onopen = () => { status = "live"; onStatus(status); };

    source.onmessage = (ev) => {
      status = "live";
      onStatus(status);
      onMessage(ev.data);
    };

    source.addEventListener("edms_sync", (ev) => {
      status = "live";
      onStatus(status);
      onMessage(ev.data);
    });

    source.onerror = () => {
      // EventSource сам переподключается; показываем «переподключение».
      status = "reconnecting";
      onStatus(status);
    };
  } catch (e) {
    status = "reconnecting";
    onStatus(status);
  }
}

export function close() {
  if (source) { source.close(); source = null; }
  status = "disconnected";
}

export function currentStatus() {
  return status;
}

// Отключение подписки для снимков DOM: headless Chromium не завершает
// загрузку, пока держится SSE-соединение. ?nosse=1 отключает подписку.
export function disabled() {
  try {
    return window.location.search.includes("nosse=1");
  } catch (e) {
    return false;
  }
}

// Параметр из адресной строки — для автотестов экранов (?open=DOC-1, ?form=1).
export function query(name) {
  try {
    return new URLSearchParams(window.location.search).get(name) || "";
  } catch (e) {
    return "";
  }
}
