/* FrontierDoc v66.2.1 — индикатор статуса ключа агента KYA, строго read-only.
 *
 * Спецификация: пакет «Архимеда» №402 (чистовик), контракт agent_kya_v1.
 * Правила, закрытые по ревью «Эгиды»:
 *   - НИКАКОЙ смены ключа из интерфейса: индикатор только показывает состояние;
 *   - рендер только через textContent/createElement: данные не попадают в разметку строкой;
 *   - при таймауте/5xx статус НЕ подменяется на expired — показывается honest
 *     «Статус ключа не проверен» с кнопкой «Проверить снова»;
 *   - в автономном APK статус берётся из снимка /api/state; если данных нет —
 *     честно «нет данных», ничего не выдумывается.
 * Clean-Room, MIT, 0 зависимостей, STATIC_ONLY.
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || window.FrontierKyaIndicator) return;

  var ID = "fd-kya-line";
  var DOTS = {
    active: "kya-dot kya-dot-active",
    grace: "kya-dot kya-dot-grace",
    expired: "kya-dot kya-dot-expired",
    revoked: "kya-dot kya-dot-revoked",
    unverified: "kya-dot kya-dot-unverified"
  };

  var TEXT = {
    active: "Ключ активен",
    grace: "Льготный период",
    expired: "Срок истёк",
    revoked: "Ключ отозван",
    unverified: "Статус ключа не проверен"
  };

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function normalize(raw) {
    if (!raw || typeof raw !== "object") return null;
    var status = raw.status;
    if (status !== "active" && status !== "grace" && status !== "expired" && status !== "revoked") {
      status = null;
    }
    return {
      key_id: typeof raw.key_id === "string" ? raw.key_id : "",
      status: status,
      issued_at: raw.issued_at || null,
      expires_at: raw.expires_at || null,
      grace_until: raw.grace_until || null,
      revoked_at: raw.revoked_at || null,
      revoked_reason: raw.revoked_reason || null,
      audit_ref: raw.audit_ref || null
    };
  }

  function lineText(k) {
    if (!k || !k.status) return TEXT.unverified;
    var base = TEXT[k.status];
    if (k.status === "active" && k.expires_at) return base + " · до " + k.expires_at;
    if (k.status === "grace" && k.grace_until) return base + " · до " + k.grace_until;
    if (k.status === "expired" && k.expires_at) return base + " · " + k.expires_at;
    return base;
  }

  function details(k) {
    var rows = [];
    var add = function (label, value) {
      if (value === null || value === undefined || value === "") return;
      rows.push([label, String(value)]);
    };
    add("Ключ", k.key_id);
    add("Статус", k.status || "не проверен");
    add("Выдан", k.issued_at);
    add("Действует до", k.expires_at);
    add("Льготный период до", k.grace_until);
    add("Отозван", k.revoked_at);
    add("Причина отзыва", k.revoked_reason);
    add("Аудит", k.audit_ref);
    return rows;
  }

  function render(host, k, onRetry) {
    while (host.firstChild) host.removeChild(host.firstChild);
    var trigger = el("button", "kya-trigger");
    trigger.type = "button";
    trigger.setAttribute("aria-expanded", "false");
    trigger.appendChild(el("span", DOTS[k && k.status ? k.status : "unverified"]));
    trigger.appendChild(el("span", null, lineText(k)));
    host.appendChild(trigger);

    var pop = el("div", "kya-popover");
    pop.setAttribute("role", "dialog");
    pop.setAttribute("aria-label", "Детали ключа агента");
    var list = el("dl", "kya-details");
    details(k || {}).forEach(function (pair) {
      list.appendChild(el("dt", null, pair[0]));
      list.appendChild(el("dd", null, pair[1]));
    });
    pop.appendChild(list);
    pop.appendChild(el("p", "kya-note", "Только просмотр: ротация и смена статуса выполняются вне интерфейса, под подписью человека."));
    if (!k || !k.status) {
      var retry = el("button", "kya-retry", "Проверить снова");
      retry.type = "button";
      retry.addEventListener("click", function () { if (onRetry) onRetry(); });
      pop.appendChild(retry);
    }
    host.appendChild(pop);

    trigger.addEventListener("click", function () {
      var open = pop.classList.toggle("is-open");
      trigger.setAttribute("aria-expanded", open ? "true" : "false");
    });
  }

  function mount() {
    // Контейнер объявлен в разметке «Кабинета чина», чтобы переживать перерисовку.
    var host = document.getElementById(ID);
    if (host) return host;
    var header = document.querySelector(".fd-tbc-hdr");
    if (!header) return null;
    host = el("div", "kya-line");
    host.id = ID;
    host.setAttribute("data-kya-indicator", "1");
    header.appendChild(host);
    return host;
  }

  function load(host) {
    if (typeof fetch !== "function") {
      render(host, null);
      return Promise.resolve(null);
    }
    return fetch("/api/state", { headers: { Accept: "application/json" } })
      .then(function (r) {
        if (!r.ok) throw new Error("HTTP " + r.status);
        return r.json();
      })
      .then(function (state) {
        var raw = state && (state.agent_kya || (state.agent && state.agent.kya));
        var k = normalize(raw);
        var snapshot = window.__FRONTIER_KYA__;
        if (!k && snapshot) k = normalize(snapshot);
        render(host, k, function () { load(host); });
        return k;
      })
      .catch(function () {
        var snapshot = window.__FRONTIER_KYA__;
        render(host, snapshot ? normalize(snapshot) : null, function () { load(host); });
        return null;
      });
  }

  var lastRendered = null;

  function paint() {
    var host = mount();
    if (!host) return;
    // Кабинет перерисовывает разметку целиком — заполняем контейнер заново.
    if (host.getAttribute("data-kya-painted") === "1") return;
    host.setAttribute("data-kya-painted", "1");
    if (window.__FRONTIER_KYA__) {
      render(host, normalize(window.__FRONTIER_KYA__));
      lastRendered = window.__FRONTIER_KYA__;
      return;
    }
    if (lastRendered) {
      render(host, normalize(lastRendered));
      return;
    }
    load(host).then(function (k) {
      if (k) lastRendered = k;
      var h = document.getElementById(ID);
      if (h) h.setAttribute("data-kya-painted", "1");
    });
  }

  function boot() {
    paint();
    if (typeof MutationObserver === "function") {
      new MutationObserver(function () { paint(); }).observe(document.documentElement, { childList: true, subtree: true });
    }
  }

  window.FrontierKyaIndicator = {
    version: "66.2.1",
    id: ID,
    lineText: lineText,
    normalize: normalize,
    details: details,
    render: render
  };

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
  else boot();
})();
