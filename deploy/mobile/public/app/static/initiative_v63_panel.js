/* FrontierDoc v63.0.0 — Раздел «Инициатива -> Документы» (3 временные папки №270)
 * и статический Журнал обмена агентов M1..M8 (внутри «Цифровые помощники (Агенты)», без FAB).
 *
 * Выполняет требования:
 * - №270 (ПСВ): поля document_kind (ORDER | LETTER | NORMATIVE), recipient_kind (агенту — строго ORDER),
 *   agent_policy (allow_approval, allow_execution, instructions_nl, lifecycle_nl, process_refs[]),
 *   origin_source (human | external_robot | forecast_engine), draft_ttl_sec (ликвидация -> EXPIRED append-only),
 *   и 3 временные папки-фильтра («Поручения», «Письма», «Нормативные документы») до появления помощника-секретаря.
 * - №274 (Zed, п. 2.2): журнал M1..M8 имеет собственный data-ia-action="agent_exchange" и открывается из
 *   существующего пункта «Цифровые помощники (Агенты)» (agents_hub), не трогая «Полномочия» / rule_inspector.
 * - Строго STATIC_ONLY, 0 плавающих FAB-кнопок, 0 новых узлов дерева, 0 сетевых запросов.
 * Clean-Room, MIT.
 */
(function () {
  "use strict";

  var VALID_DOCUMENT_KINDS = ["ORDER", "LETTER", "NORMATIVE"];
  var VALID_RECIPIENT_KINDS = ["human_owner", "agent"];
  var VALID_ORIGIN_SOURCES = ["human", "external_robot", "forecast_engine"];

  var FOLDERS = [
    { id: "ALL", label: "Все документы", note: "Сводный список раздела «Инициатива -> Документы»" },
    { id: "ORDER", label: "Поручения", note: "Без юрсилы · единственный вид, адресуемый агенту" },
    { id: "LETTER", label: "Письма", note: "Юрсила · подпись строго человек с МЧД-003" },
    { id: "NORMATIVE", label: "Нормативные документы", note: "Неисчерпывающаяся группа · строго человек с МЧД-003" }
  ];

  var DEMO_DOCUMENTS = [
    {
      id: "DEMO-2026-01",
      title: "Поручение по итогам оперативного совещания (демо)",
      document_kind: "ORDER",
      recipient_kind: "agent",
      origin_source: "human",
      draft_ttl_sec: null,
      agent_policy: {
        allow_approval: true,
        allow_execution: true,
        instructions_nl: "Собрать сводку сроков и проверить коллизии маршрута",
        lifecycle_nl: "Закрыть после отчёта всех исполнителей",
        process_refs: ["proc-mps-route-audit"]
      }
    },
    {
      id: "DEMO-2026-02",
      title: "Письмо о согласовании маршрута обработки обращений (демо)",
      document_kind: "LETTER",
      recipient_kind: "human_owner",
      origin_source: "human",
      draft_ttl_sec: null,
      agent_policy: {
        allow_approval: true,
        allow_execution: false,
        instructions_nl: "Подготовить черновик комментария к согласованию",
        lifecycle_nl: "Подпись строго человек с МЧД-003",
        process_refs: ["proc-mps-correspondence"]
      }
    },
    {
      id: "DEMO-2026-03",
      title: "Временный проект регламента контроля сроков (демо, TTL 86400 с)",
      document_kind: "NORMATIVE",
      recipient_kind: "human_owner",
      origin_source: "forecast_engine",
      draft_ttl_sec: 86400,
      agent_policy: {
        allow_approval: false,
        allow_execution: false,
        instructions_nl: "",
        lifecycle_nl: "При истечении TTL переводится в статус EXPIRED (append-only)",
        process_refs: ["proc-mps-normative"]
      }
    }
  ];

  var DEMO_EXCHANGE_JOURNAL = [
    {
      envelope_id: "env-m2-demo-01",
      thread_id: "thr-mps-001",
      mechanism: "M2",
      artifact_type: "PROMPT_PROJECTION",
      state: "DELIVERED",
      signatory_kind: "agent",
      legal_effect: false,
      nav_badge: "NAV-02-02",
      confidence: 0.91,
      facts: ["Проекция построена по снимку mps_monte_carlo_profiles_v62.json (depth=1, <=32 узлов)"],
      assumptions: ["Порог низкой достоверности 0.70 из process_graph_policy_v63.json"],
      unknowns: ["Не заполнена колонка ИС для 1 исторического наблюдения"],
      requires_human_acceptance: false
    },
    {
      envelope_id: "env-m7-demo-02",
      thread_id: "thr-mps-001",
      mechanism: "M7",
      artifact_type: "AGENT_RECOMMENDATION",
      state: "READ",
      signatory_kind: "agent",
      legal_effect: false,
      nav_badge: "NAV-02-02",
      confidence: 0.84,
      facts: ["Обнаружена историческая условность CONVENTION (подпись II класса на рутинной операции)"],
      assumptions: ["Удаление условности не затрагивает активную норму Устава 1885 г."],
      unknowns: ["Требуется подтверждение владельца процесса (human_owner)"],
      requires_human_acceptance: false
    },
    {
      envelope_id: "env-m8-demo-03",
      thread_id: "thr-mps-002",
      mechanism: "M8",
      artifact_type: "COMMAND_REQUEST",
      state: "SENT",
      signatory_kind: "agent",
      legal_effect: false,
      nav_badge: "NAV-02-02",
      confidence: 0.64,
      facts: ["Запрос внешней выгрузки M4 (shadow-режим до активации в NAV-04)"],
      assumptions: ["Достоверность ниже порога 0.70"],
      unknowns: ["Ожидает подтверждения human_owner"],
      requires_human_acceptance: true
    }
  ];

  var state = {
    activeFolder: "ALL",
    documents: DEMO_DOCUMENTS.slice(),
    exchangeOpen: false
  };

  function validateInitiativeDocument(doc) {
    if (!doc || typeof doc !== "object") {
      return { ok: false, error: "INVALID_DOCUMENT" };
    }
    var kind = doc.document_kind;
    var recip = doc.recipient_kind || "human_owner";
    var origin = doc.origin_source || "human";
    var ttl = doc.draft_ttl_sec;

    if (VALID_DOCUMENT_KINDS.indexOf(kind) === -1) {
      return { ok: false, error: "INVALID_DOCUMENT_KIND" };
    }
    if (VALID_RECIPIENT_KINDS.indexOf(recip) === -1) {
      return { ok: false, error: "INVALID_RECIPIENT_KIND" };
    }
    if (recip === "agent" && kind !== "ORDER") {
      return { ok: false, error: "AGENT_RECIPIENT_ORDER_ONLY" };
    }
    if (VALID_ORIGIN_SOURCES.indexOf(origin) === -1) {
      return { ok: false, error: "INVALID_ORIGIN_SOURCE" };
    }
    if (ttl !== null && ttl !== undefined && (typeof ttl !== "number" || ttl <= 0 || !isFinite(ttl))) {
      return { ok: false, error: "INVALID_DRAFT_TTL_SEC" };
    }
    return {
      ok: true,
      document_kind: kind,
      recipient_kind: recip,
      legal_force: kind === "LETTER" || kind === "NORMATIVE",
      origin_source: origin,
      draft_ttl_sec: ttl === undefined ? null : ttl,
      ttl_expiration_status: "EXPIRED"
    };
  }

  function escapeHtml(value) {
    return String(value === null || value === undefined ? "" : value)
      .replace(/\u0000/g, "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  // Барьер ASI06 (№359 / №361): нейтрализует псевдосистемные директивы и экранирует HTML.
  function sanitizeUserText(value) {
    var clean = String(value === null || value === undefined ? "" : value)
      .replace(/\u0000/g, "")
      .replace(/legal_effect\s*[:=]\s*true/gi, "[директива legal_effect заблокирована]")
      .replace(/(^|[\r\n])\s*#{2,}\s*(?:SYSTEM|INSTRUCTION|ADMIN)\b/gi, "$1[заголовок директивы нейтрализован]");
    return escapeHtml(clean);
  }

  function filterByFolder(docs, folderId) {
    if (!folderId || folderId === "ALL") return docs.slice();
    return docs.filter(function (d) { return d.document_kind === folderId; });
  }

  function renderFoldersHtml(activeFolder, docs) {
    var counts = { ALL: docs.length, ORDER: 0, LETTER: 0, NORMATIVE: 0 };
    for (var i = 0; i < docs.length; i++) {
      if (counts[docs[i].document_kind] !== undefined) counts[docs[i].document_kind]++;
    }
    var tabs = FOLDERS.map(function (f) {
      var active = f.id === activeFolder ? " active" : "";
      return '<button type="button" class="fd-folder-tab' + active + '" data-doc-folder="' + escapeHtml(f.id) + '" title="' + escapeHtml(f.note) + '">' +
        escapeHtml(f.label) + ' <span class="fd-folder-cnt">' + escapeHtml(counts[f.id]) + '</span></button>';
    }).join("");

    var filtered = filterByFolder(docs, activeFolder);
    var rows = filtered.map(function (d) {
      var safeKind = VALID_DOCUMENT_KINDS.indexOf(d.document_kind) !== -1 ? d.document_kind : "ORDER";
      var safeOrigin = VALID_ORIGIN_SOURCES.indexOf(d.origin_source) !== -1 ? d.origin_source : "human";
      var safeTtl = (typeof d.draft_ttl_sec === "number" && isFinite(d.draft_ttl_sec) && d.draft_ttl_sec > 0) ? d.draft_ttl_sec : null;
      var ttlBadge = safeTtl ? ' · TTL ' + escapeHtml(safeTtl) + ' с (→ EXPIRED)' : '';
      var recipBadge = d.recipient_kind === "agent" ? 'Адресат: агент (ORDER без юрсилы)' : 'Адресат: человек (МЧД-003)';
      return '<li class="fd-init-row" data-doc-kind="' + escapeHtml(safeKind) + '">' +
        '<strong>' + sanitizeUserText(d.title) + '</strong>' +
        '<div class="fd-init-meta">' + escapeHtml(safeKind) + ' · ' + recipBadge + ' · источник: ' + escapeHtml(safeOrigin) + ttlBadge + '</div>' +
        '</li>';
    }).join("");

    return '<section id="fd-initiative-folders" class="fd-init-folders" aria-label="Временные папки раздела Инициатива">' +
      '<div class="fd-init-hdr"><span>Временные папки «Инициатива → Документы»</span><small>До запуска помощника-секретаря (№270)</small></div>' +
      '<div class="fd-folder-tabs" role="tablist">' + tabs + '</div>' +
      '<ul class="fd-init-list">' + rows + '</ul>' +
      '</section>';
  }

  function renderExchangeJournalHtml() {
    var items = DEMO_EXCHANGE_JOURNAL.map(function (env) {
      var action = env.requires_human_acceptance
        ? '<span class="fd-ax-gate">Требует подтверждения human_owner (M8 shadow)</span>'
        : '<span class="fd-ax-ok">Автономно · ' + escapeHtml(env.nav_badge) + ' («Решено помощником», без юрпоследствий)</span>';
      var factsTxt = (env.facts || []).map(sanitizeUserText).join('; ');
      var assumpTxt = (env.assumptions || []).map(sanitizeUserText).join('; ');
      var unkTxt = (env.unknowns || []).map(sanitizeUserText).join('; ');
      return '<li class="fd-ax-item">' +
        '<div><strong>' + escapeHtml(env.mechanism) + ' · ' + escapeHtml(env.artifact_type) + '</strong> [' + escapeHtml(env.state) + '] · поток ' + escapeHtml(env.thread_id) + ' · достоверность ' + escapeHtml(env.confidence) + '</div>' +
        '<div class="fd-ax-shield">Факты: ' + factsTxt + ' | Допущения: ' + assumpTxt + ' | Неизвестно: ' + unkTxt + '</div>' +
        '<div>' + action + '</div>' +
        '</li>';
    }).join("");

    return '<section id="fd-agent-exchange-journal" class="fd-ax-panel" data-ia-action="agent_exchange" aria-label="Журнал обмена агентов M1..M8">' +
      '<div class="fd-ax-hdr"><strong>Журнал обмена агентов (M1..M8)</strong>' +
        '<span>STATIC_ONLY · внутри «Цифровые помощники (Агенты)»</span>' +
        '<button type="button" class="fd-ax-collapse" data-ax-collapse="1" aria-expanded="true" ' +
        'aria-controls="fd-agent-exchange-journal" title="Свернуть журнал">Свернуть</button></div>' +
      '<ul class="fd-ax-list">' + items + '</ul>' +
      '</section>';
  }

  function injectStyles() {
    if (typeof document === "undefined" || document.getElementById("fd-v63-init-styles")) return;
    var css = [
      ".fd-init-folders{margin:10px 0 14px 0;padding:10px 12px;border:1px solid #e2e8f0;border-radius:10px;background:#f8fafc;}",
      ".fd-init-hdr{display:flex;justify-content:space-between;align-items:center;font-size:12.5px;font-weight:700;color:#0f172a;margin-bottom:8px;gap:8px;flex-wrap:wrap;}",
      ".fd-init-hdr small{font-weight:400;color:#64748b;}",
      ".fd-folder-tabs{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:8px;}",
      ".fd-folder-tab{padding:5px 10px;border-radius:8px;border:1px solid #cbd5e1;background:#fff;color:#0f172a;font-size:12px;font-weight:600;cursor:pointer;}",
      ".fd-folder-tab.active{background:#1d4ed8;color:#fff;border-color:#1d4ed8;}",
      ".fd-folder-cnt{opacity:.8;margin-left:4px;}",
      ".fd-init-list{list-style:none;margin:0;padding:0;display:grid;gap:6px;}",
      ".fd-init-row{background:#fff;border:1px solid #e2e8f0;border-radius:8px;padding:7px 10px;font-size:12.5px;}",
      ".fd-init-meta{font-size:11.5px;color:#475569;margin-top:2px;}",
      ".fd-ax-panel{margin:12px 0;padding:12px;border:1px solid #bfdbfe;border-radius:10px;background:#f8fafc;}",
      ".fd-ax-hdr{display:flex;justify-content:space-between;align-items:center;margin-bottom:8px;font-size:13px;gap:8px;flex-wrap:wrap;}",
      ".fd-ax-list{list-style:none;margin:0;padding:0;display:grid;gap:8px;}",
      ".fd-ax-item{background:#fff;border:1px solid #e2e8f0;border-radius:8px;padding:8px 10px;font-size:12px;}",
      ".fd-ax-shield{color:#334155;margin:4px 0;font-size:11.5px;}",
      ".fd-ax-gate{color:#9a3412;font-weight:600;}",
      ".fd-ax-ok{color:#166534;font-weight:600;}"
    ].join("\n");
    var st = document.createElement("style");
    st.id = "fd-v63-init-styles";
    st.textContent = css;
    if (document.head) { document.head.appendChild(st); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(st); }); }
  }

  function mountFolders() {
    if (typeof document === "undefined") return;
    var main = document.querySelector("main.main:not(.routes-screen)");
    if (!main) return;
    injectStyles();
    var host = document.getElementById("fd-initiative-folders-host");
    if (!host) {
      host = document.createElement("div");
      host.id = "fd-initiative-folders-host";
      main.insertBefore(host, main.firstChild);
      host.addEventListener("click", function (ev) {
        var btn = ev.target && ev.target.closest ? ev.target.closest("[data-doc-folder]") : null;
        if (!btn) return;
        state.activeFolder = btn.getAttribute("data-doc-folder") || "ALL";
        host.innerHTML = renderFoldersHtml(state.activeFolder, state.documents);
      });
      // Пишем в DOM только при создании host. Наблюдатель реагирует на любую мутацию
      // в main; повторная запись того же innerHTML порождала бы бесконечный цикл
      // (наблюдатель -> mount -> innerHTML -> мутация -> наблюдатель).
      host.innerHTML = renderFoldersHtml(state.activeFolder, state.documents);
    }
  }

  function openExchangeInHub() {
    if (typeof document === "undefined") return;
    injectStyles();
    var main = document.querySelector("main.main");
    if (!main) return;
    // v64.1.1 (Пробник №353, Д1): пункт навигации — это ВХОД в раздел, а не
    // переключатель. Раньше повторный клик удалял журнал, и три входа подряд
    // давали «3 записи -> пусто -> 3 записи». Теперь открытие идемпотентно,
    // а сворачивает журнал отдельная кнопка внутри панели с явным состоянием.
    var existing = document.getElementById("fd-agent-exchange-journal");
    if (existing) {
      existing.scrollIntoView({ block: "nearest" });
      return;
    }
    var wrap = document.createElement("div");
    wrap.innerHTML = renderExchangeJournalHtml();
    main.insertBefore(wrap.firstChild, main.firstChild);
    state.exchangeOpen = true;
    bindExchangeCollapse();
  }

  // Сворачивание журнала — делегированный обработчик на документе: панель живёт
  // внутри main, который Lustre перерисовывает, и прямой addEventListener на кнопке
  // терялся вместе с узлом.
  function bindExchangeCollapse() {
    if (typeof document === "undefined" || document.body.dataset.v63AxCollapse) return;
    document.body.dataset.v63AxCollapse = "1";
    document.addEventListener("click", function (ev) {
      var btn = ev.target && ev.target.closest ? ev.target.closest("[data-ax-collapse]") : null;
      if (!btn) return;
      var panel = document.getElementById("fd-agent-exchange-journal");
      if (panel) panel.remove();
      state.exchangeOpen = false;
    });
  }

  function bindAgentsHubAction() {
    if (typeof document === "undefined" || document.body.dataset.v63AxBound) return;
    document.body.dataset.v63AxBound = "1";
    document.addEventListener("click", function (ev) {
      var btn = ev.target && ev.target.closest ? ev.target.closest('[data-ia-action="agents_hub"], [data-ia-action="agent_exchange"]') : null;
      if (!btn) return;
      openExchangeInHub();
    });
  }

  if (typeof window !== "undefined") {
    window.FrontierInitiativeV63 = {
      version: "63.0.0",
      folders: FOLDERS,
      validateInitiativeDocument: validateInitiativeDocument,
      filterByFolder: filterByFolder,
      renderFoldersHtml: renderFoldersHtml,
      renderExchangeJournalHtml: renderExchangeJournalHtml,
      openExchangeInHub: openExchangeInHub,
      getDemoDocuments: function () { return DEMO_DOCUMENTS.slice(); },
      getDemoExchangeJournal: function () { return DEMO_EXCHANGE_JOURNAL.slice(); }
    };
    if (typeof document !== "undefined") {
      // v63.1.0 (Zed): main создаётся Lustre АСИНХРОННО, уже после DOMContentLoaded.
      // Раньше mountFolders() вызывался один раз на DOMContentLoaded, не находил main
      // и тихо выходил по `if (!main) return` — папки не показывались ни разу.
      // Кроме того, Lustre перерисовывает main при смене экрана и стирает чужой узел.
      // Решение: смотреть за DOM и (пере)монтировать, когда main есть; mountFolders
      // идемпотентен — если host на месте, он только обновляет содержимое.
      var boot = function () {
        bindAgentsHubAction();
        bindExchangeCollapse();
        if (!document.getElementById("fd-v63-init-observer")) {
          var flag = document.createElement("span");
          flag.id = "fd-v63-init-observer";
          flag.hidden = true;
          document.documentElement.appendChild(flag);
          var schedule = function () {
            if (schedule.pending) return;
            schedule.pending = true;
            (window.requestAnimationFrame || setTimeout)(function () {
              schedule.pending = false;
              mountFolders();
            });
          };
          if (typeof MutationObserver === "function") {
            new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
          } else {
            document.addEventListener("DOMContentLoaded", schedule);
            window.addEventListener("load", schedule);
          }
          schedule();
        } else {
          mountFolders();
        }
      };
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
      else boot();
    }
  }
})();
