/* FrontierDoc v66.3.1 — зонд необработанных ошибок оболочки (APK/PWA).
 *
 * Зачем: дефект «3 × TypeError на холодном старте APK» висел десять релизов,
 * потому что в отчётах приёмки не было стека. Зонд ничего не исправляет — он
 * фиксирует последние N необработанных исключений и promise-отказов вместе с
 * источником и строкой, чтобы следующий прогон на устройстве дал точную причину.
 *
 * Приватность: в отчёт попадают только сообщение, файл, строка, столбец и стек.
 * Ни текстов документов, ни ПДн, ни значений полей. Читается через
 * window.__FRONTIER_ERRORS__ и попадает в штатную самопроверку.
 * Clean-Room, MIT, 0 зависимостей, STATIC_ONLY.
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || window.__FRONTIER_ERROR_PROBE__) return;
  window.__FRONTIER_ERROR_PROBE__ = true;

  var MAX = 20;
  var errors = [];

  function push(record) {
    errors.push(record);
    if (errors.length > MAX) errors.shift();
    if (typeof console !== "undefined" && console.warn) {
      console.warn("[fd-error-probe]", record.name, record.message, record.source + ":" + record.line);
    }
  }

  window.addEventListener("error", function (event) {
    try {
      var err = event && event.error;
      push({
        kind: "error",
        name: (err && err.name) || "Error",
        message: String((err && err.message) || event.message || "unknown").slice(0, 300),
        source: String(event.filename || "").split("/").pop().slice(0, 120),
        line: event.lineno || 0,
        column: event.colno || 0,
        stack: String((err && err.stack) || "").slice(0, 800),
        at: new Date().toISOString()
      });
    } catch (_) { /* сам зонд падать не должен */ }
  });

  window.addEventListener("unhandledrejection", function (event) {
    try {
      var reason = event && event.reason;
      push({
        kind: "unhandledrejection",
        name: (reason && reason.name) || "PromiseRejection",
        message: String((reason && reason.message) || reason || "unknown").slice(0, 300),
        source: "",
        line: 0,
        column: 0,
        stack: String((reason && reason.stack) || "").slice(0, 800),
        at: new Date().toISOString()
      });
    } catch (_) { /* noop */ }
  });

  window.__FRONTIER_ERRORS__ = {
    version: "66.3.1",
    list: function () { return errors.slice(); },
    last: function (n) { return errors.slice(-(n || 3)); },
    clear: function () { errors.length = 0; },
    count: function () { return errors.length; }
  };
})();
