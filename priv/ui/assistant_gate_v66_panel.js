/* FrontierDoc v66.0.0 — панель «Допуск ассистента» (Шаг 2, бэкенд Hermes).
 *
 * Бэкенд: FrontierDoc.Security.AgentPolicy (allowed_level/1, human_gate/2,
 * authorize/2), FrontierDoc.Security.AssistantDecidingReferee (review/2),
 * FrontierDoc.Layer2.RuleArchive (archive_previous/2).
 *
 * Состав:
 *  1. Индикатор 4 уровней допуска 0..3.
 *  2. Экран Human Gate: фрагмент исходного текста, сработавшее правило,
 *     override_rate, блокировка unstructured_clause_detected.
 *  3. Папка «Решено ассистентом» (:informal) с кнопкой эскалации в Запись.
 *  4. Архив устаревших редакций Правил (ISO 9001 A.6).
 *
 * Строго: DOM только через createElement/textContent, без raw-HTML-вставок и модальных окон,
 * 0 рукописных литералов кодов Слоя I (коды приходят из данных/словаря FD_CODES).
 */
(function () {
  "use strict";

  var LEVELS = {
    0: { label: "0 — только человек", tone: "stop", hint: "Агент не допущен: обработка только человеком" },
    1: { label: "1 — черновик", tone: "warn", hint: "Агент готовит черновик, подписывает человек" },
    2: { label: "2 — человек-гейт", tone: "warn", hint: "Агент действует, спорное уходит на Human Gate" },
    3: { label: "3 — автономно", tone: "ok", hint: "Агент действует сам в пределах лимита" }
  };

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function section(title) {
    var box = el("div", "fd-v66-box");
    box.appendChild(el("div", "fd-v66-title", title));
    return box;
  }

  /* 1. Индикатор 4 уровней допуска */
  function renderLevels(host, level) {
    var box = section("Допуск ассистента (0…3)");
    var row = el("div", "fd-v66-levels");
    [0, 1, 2, 3].forEach(function (n) {
      var badge = el("span", "fd-v66-lvl fd-v66-" + (LEVELS[n].tone) + (n === level ? " active" : ""), LEVELS[n].label);
      badge.setAttribute("data-level", String(n));
      row.appendChild(badge);
    });
    box.appendChild(row);
    box.appendChild(el("div", "fd-v66-hint", (LEVELS[level] || LEVELS[0]).hint));
    host.appendChild(box);
  }

  /* 2. Human Gate */
  function renderHumanGate(host, gate) {
    var box = section("Human Gate");
    if (!gate) {
      box.appendChild(el("div", "fd-v66-hint", "Спорных решений нет"));
      host.appendChild(box);
      return;
    }
    box.appendChild(el("div", "fd-v66-label", "Исходный фрагмент"));
    box.appendChild(el("blockquote", "fd-v66-quote", String(gate.source_fragment || "—")));
    box.appendChild(el("div", "fd-v66-label", "Сработавшее правило"));
    box.appendChild(el("div", "fd-v66-rule", String(gate.rule_text || gate.rule || "—")));
    box.appendChild(el("div", "fd-v66-meta", "override_rate: " + Number(gate.override_rate || 0).toFixed(2)));
    if (gate.unstructured_clause_detected) {
      var lock = el("div", "fd-v66-lock", "unstructured_clause_detected: решениe заблокировано до ручного разбора");
      lock.setAttribute("role", "status");
      box.appendChild(lock);
    }
    host.appendChild(box);
  }

  /* 3. Папка «Решено ассистентом» */
  function renderAssistantSolved(host, items, onEscalate) {
    var box = section("Решено ассистентом (:informal)");
    if (!items || !items.length) {
      box.appendChild(el("div", "fd-v66-hint", "Пусто"));
      host.appendChild(box);
      return;
    }
    var ul = el("ul", "fd-v66-list");
    items.forEach(function (item) {
      var li = el("li", "fd-v66-item");
      li.appendChild(el("span", "fd-v66-item-title", String(item.title || item.doc_id || "—")));
      var btn = el("button", "fd-v66-btn", "Эскалировать в Запись");
      btn.type = "button";
      btn.setAttribute("data-doc-id", String(item.doc_id || ""));
      btn.addEventListener("click", function () {
        if (typeof onEscalate === "function") onEscalate(item);
      });
      li.appendChild(btn);
      ul.appendChild(li);
    });
    box.appendChild(ul);
    host.appendChild(box);
  }

  /* 4. Архив редакций Правил (ISO 9001 A.6) */
  function renderRuleArchive(host, entries) {
    var box = section("Архив редакций Правил (ISO 9001 A.6)");
    if (!entries || !entries.length) {
      box.appendChild(el("div", "fd-v66-hint", "Архив пуст"));
      host.appendChild(box);
      return;
    }
    var ul = el("ul", "fd-v66-list");
    entries.forEach(function (e) {
      var li = el("li", "fd-v66-item");
      li.appendChild(el("span", "fd-v66-item-title", String(e.rule_id || "—")));
      li.appendChild(el("span", "fd-v66-meta", " ред. " + String(e.revision || "—") + " · " + String(e.superseded_at || "")));
      ul.appendChild(li);
    });
    box.appendChild(ul);
    host.appendChild(box);
  }

  function injectStyles() {
    if (document.getElementById("fd-v66-style")) return;
    var css = [
      ".fd-v66{padding:12px;border:1px solid #EAEAEA;border-radius:8px;background:#FFFFFF;color:#2F3437;font-family:-apple-system,'SF Pro Display','Helvetica Neue',Arial,sans-serif;line-height:1.5;}",
      ".fd-v66-box{padding:10px 12px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;margin-bottom:10px;}",
      ".fd-v66-title{font-weight:600;font-size:13.5px;margin-bottom:8px;}",
      ".fd-v66-levels{display:flex;gap:6px;flex-wrap:wrap;}",
      ".fd-v66-lvl{padding:3px 9px;border:1px solid #EAEAEA;border-radius:9999px;font-size:11.5px;background:#FFFFFF;}",
      ".fd-v66-lvl.active{font-weight:700;}",
      ".fd-v66-ok{border-color:#2F9E44;color:#2F9E44;}",
      ".fd-v66-warn{border-color:#B7791F;color:#B7791F;}",
      ".fd-v66-stop{border-color:#C92A2A;color:#C92A2A;}",
      ".fd-v66-hint{font-size:12px;color:#6B7280;margin-top:6px;}",
      ".fd-v66-label{font-size:11.5px;color:#6B7280;margin-top:8px;}",
      ".fd-v66-quote{margin:4px 0;padding:6px 10px;border-left:3px solid #EAEAEA;background:#FFFFFF;font-size:12.5px;}",
      ".fd-v66-rule{font-size:12.5px;}",
      ".fd-v66-meta{font-size:11.5px;color:#6B7280;}",
      ".fd-v66-lock{margin-top:8px;padding:6px 10px;border:1px solid #C92A2A;border-radius:6px;color:#C92A2A;font-size:12px;}",
      ".fd-v66-list{list-style:none;margin:0;padding:0;}",
      ".fd-v66-item{display:flex;justify-content:space-between;gap:8px;align-items:center;padding:6px 0;border-bottom:1px solid #EAEAEA;}",
      ".fd-v66-item-title{font-size:12.5px;}",
      ".fd-v66-btn{padding:4px 9px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#111111;font-size:12px;cursor:pointer;}"
    ].join("\n");
    var style = document.createElement("style");
    style.id = "fd-v66-style";
    style.textContent = css;
    if (document.head) { document.head.appendChild(style); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(style); }); }
  }

  function render(host, state, onEscalate) {
    if (!host) return;
    injectStyles();
    while (host.firstChild) host.removeChild(host.firstChild);
    var root = el("div", "fd-v66");
    renderLevels(root, Number(state.level || 0));
    renderHumanGate(root, state.gate || null);
    renderAssistantSolved(root, state.assistant_solved || [], onEscalate);
    renderRuleArchive(root, state.rule_archive || []);
    host.appendChild(root);
  }

  var api = { version: "66.0.0", levels: LEVELS, render: render };

  if (typeof window !== "undefined") {
    window.FrontierAssistantGateV66 = api;
    window.addEventListener("DOMContentLoaded", function () {
      try {
        var host = document.getElementById("fd-v66-gate");
        if (!host) return;
        var seed = {
          level: Number(host.getAttribute("data-level") || 2),
          gate: host.getAttribute("data-gate-fragment")
            ? {
                source_fragment: host.getAttribute("data-gate-fragment"),
                rule_text: host.getAttribute("data-gate-rule") || "",
                override_rate: Number(host.getAttribute("data-override-rate") || 0),
                unstructured_clause_detected: host.getAttribute("data-unstructured") === "1"
              }
            : null,
          assistant_solved: [],
          rule_archive: []
        };
        render(host, seed, null);
      } catch (err) {
        /* fail-safe: панель не должна ронять страницу */
      }
    });
  }
})();