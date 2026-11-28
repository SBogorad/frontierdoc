/* FrontierDoc v64.2.0 — «Журнал Меркла (WAL)»: спокойный read-only просмотр
 * криптографической цепи аудита (Т-03: seq/event/doc_id/prev_hash/entry_hash).
 *
 * Источник — существующая ручка сервера GET /api/audit/export (bundle от
 * FrontierDoc.Web.Handlers.LegalAudit). В автономном режиме (APK/PWA без сети)
 * панель ничего не выдумывает и честно сообщает, что журнал доступен на сервере.
 *
 * Д1 (идемпотентность): повторный вход в раздел не переключает, а открывает
 * панель заново; сворачивание — отдельной кнопкой «Скрыть» с aria-expanded.
 * ПДн: отображаются только номера блоков, тип события, идентификатор документа
 * и префикс хеша — ни ФИО, ни реквизитов, ни деталей события.
 * Clean-Room, MIT, 0 внешних зависимостей, STATIC_ONLY.
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") return;

  var PANEL_ID = "fd-merkle-journal";
  var MAX_ROWS = 10;

  function escapeHtml(value) {
    return String(value === null || value === undefined ? "" : value)
      .replace(/\u0000/g, "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function shortHash(value) {
    var h = String(value || "").replace(/[^a-f0-9]/gi, "");
    return h ? h.slice(0, 12) + "…" : "—";
  }

  // Человекочитаемая подпись статуса: сервер отдаёт Elixir-инспекцию (`:OK`).
  function statusLabel(status) {
    var raw = String(status || "").replace(/^:+/, "").toUpperCase();
    if (raw === "OK") return "цепь цела";
    if (raw.indexOf("DEGRADED") !== -1 || raw.indexOf("LEGACY") !== -1) return "исторические блоки";
    if (raw.indexOf("CORRUPT") !== -1) return "нарушена";
    return raw ? raw.toLowerCase() : "неизвестно";
  }

  function statusPill(status) {
    var raw = String(status || "").replace(/^:+/, "").toUpperCase();
    var ok = raw === "OK";
    var legacy = raw.indexOf("LEGACY") !== -1 || raw.indexOf("DEGRADED") !== -1;
    var cls = ok ? "mj-pill mj-ok" : (legacy ? "mj-pill mj-warn" : "mj-pill mj-danger");
    return '<span class="' + cls + '" title="' + escapeHtml(status || "") + '">'
      + escapeHtml(statusLabel(status)) + "</span>";
  }

  function renderBody(bundle) {
    var integrity = (bundle && bundle.merkle_integrity) || {};
    var chain = (bundle && Array.isArray(bundle.audit_chain)) ? bundle.audit_chain : [];
    var rows = chain.slice(-MAX_ROWS).reverse();

    var html = "";
    html += '<div class="mj-meta">';
    html += "<span>Состояние цепи: " + statusPill(integrity.status) + "</span>";
    html += "<span>Блоков: <strong>" + escapeHtml(integrity.blocks != null ? integrity.blocks : chain.length) + "</strong></span>";
    html += "<span>Исторических блоков без проверки: <strong>" + escapeHtml(integrity.legacy_unverifiable_count != null ? integrity.legacy_unverifiable_count : 0) + "</strong></span>";
    if (bundle && bundle.exported_at) {
      html += "<span>Выгружено: " + escapeHtml(bundle.exported_at) + "</span>";
    }
    html += "</div>";

    if (rows.length === 0) {
      html += '<p class="mj-note">Журнал пуст: событий ещё не зафиксировано.</p>';
      return html;
    }

    html += '<table class="mj-table"><thead><tr>'
      + "<th>№</th><th>Событие</th><th>Документ</th><th>Хеш блока</th>"
      + "</tr></thead><tbody>";
    rows.forEach(function (entry) {
      var seq = entry.seq != null ? entry.seq : (entry.seq_no != null ? entry.seq_no : "—");
      html += "<tr>"
        + "<td class=\"mj-seq\">" + escapeHtml(seq) + "</td>"
        + "<td>" + escapeHtml(entry.event || "—") + "</td>"
        + "<td class=\"mj-doc\">" + escapeHtml(entry.doc_id || "—") + "</td>"
        + "<td class=\"mj-hash\">" + escapeHtml(shortHash(entry.entry_hash)) + "</td>"
        + "</tr>";
    });
    html += "</tbody></table>";
    if (chain.length > rows.length) {
      html += '<p class="mj-note">Показаны последние ' + rows.length + ' из ' + chain.length + " блоков.</p>";
    }
    return html;
  }

  function renderOffline(reason) {
    return '<p class="mj-note">Журнал Меркла хранится на сервере: в автономном режиме '
      + "(APK/PWA без сети) цепь недоступна, локальная копия не подменяется демонстрационными данными.</p>"
      + '<p class="mj-note">' + escapeHtml(reason) + "</p>";
  }

  function ensurePanel() {
    var main = document.querySelector("main.main");
    if (!main) return null;
    var panel = document.getElementById(PANEL_ID);
    if (!panel) {
      panel = document.createElement("section");
      panel.id = PANEL_ID;
      panel.className = "mj-panel";
      panel.setAttribute("aria-label", "Журнал Меркла (WAL)");
      panel.innerHTML = '<div class="mj-head">'
        + '<strong>Журнал Меркла (WAL)</strong>'
        + '<button type="button" class="mj-close" data-mj-close aria-expanded="true">Скрыть</button>'
        + "</div>"
        + '<div id="fd-merkle-body" class="mj-body"><p class="mj-note">Загрузка цепи…</p></div>';
      main.insertBefore(panel, main.firstChild);
      panel.addEventListener("click", function (ev) {
        var btn = ev.target && ev.target.closest ? ev.target.closest("[data-mj-close]") : null;
        if (!btn) return;
        panel.setAttribute("hidden", "");
        btn.setAttribute("aria-expanded", "false");
      });
    } else {
      panel.removeAttribute("hidden");
      var btn = panel.querySelector("[data-mj-close]");
      if (btn) btn.setAttribute("aria-expanded", "true");
    }
    return panel;
  }

  function load() {
    var panel = ensurePanel();
    if (!panel) return Promise.resolve(null);
    var body = panel.querySelector("#fd-merkle-body");
    if (typeof fetch !== "function") {
      body.innerHTML = renderOffline("В этом окружении недоступен сетевой запрос.");
      return Promise.resolve(null);
    }
    return fetch("/api/audit/export", { headers: { Accept: "application/json" } })
      .then(function (r) {
        if (!r.ok) throw new Error("HTTP " + r.status);
        return r.json();
      })
      .then(function (bundle) {
        body.innerHTML = renderBody(bundle);
        return bundle;
      })
      .catch(function (err) {
        body.innerHTML = renderOffline("Сервер :4000 не ответил (" + String(err && err.message ? err.message : err) + ").");
        return null;
      });
  }

  window.FrontierMerkleJournal = {
    version: "64.2.0",
    panelId: PANEL_ID,
    open: load,
    escapeHtml: escapeHtml,
    shortHash: shortHash,
    statusLabel: statusLabel,
    renderBody: renderBody,
    renderOffline: renderOffline
  };
})();
