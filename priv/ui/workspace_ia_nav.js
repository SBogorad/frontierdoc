/* FrontierDoc v66.2.1 — Контроллер единого встроенного дерева навигации (ia_version: "1.0-static", STATIC_ONLY).
 * Выполняет ТЗ №221:
 * - НЕ создаёт вторую фиксированную панель поверх левой колонки (0 position:fixed накладок, 0 дубля селектора роли).
 * - Привязывает пункты встроенного дерева #fd-ia-nav ([data-ia-action]) к открытию панелей и тест-полигона МПС.
 * - Сохраняет публичный API window.FrontierWorkspaceIA, белый список NAV-02-02 (№188) и RoleExpectation (№194).
 * Clean-Room, MIT, 0 внешних зависимостей.
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") {
    return;
  }
  if (window.FrontierWorkspaceIA && window.FrontierWorkspaceIA.version === "66.2.1") {
    return;
  }

  var NAV_02_02_ALLOWLIST = [
    "AGENT_RECOMMENDATION_DRAFTED",
    "DECISION_RECORD_TECHNICAL",
    "PRE_MEETING_SUMMARY",
    "ARCHIVE_INDEX_EXPORT",
    "RISK_FORECAST_DIGEST"
  ];

  function routeAssistantEvent(eventType) {
    return NAV_02_02_ALLOWLIST.indexOf(String(eventType || "")) !== -1 ? "NAV-02-02" : "NAV-02-01";
  }

  var ROLE_EXPECTATIONS = {
    operational: {
      label: "Оперативный специалист",
      primary: ["NAV-01-02", "NAV-02-01"]
    },
    tactical: {
      label: "Тактический руководитель",
      primary: ["NAV-01-02", "NAV-01-03", "NAV-03-01", "NAV-03-02"]
    },
    strategic: {
      label: "Стратегический руководитель",
      primary: ["NAV-01-01"]
    },
    admin: {
      label: "Администратор системы",
      primary: ["NAV-04"]
    }
  };

  var IA_TREE = {
    ia_version: "1.0-static",
    static_only: true,
    side_menu_persistent: true,
    role_availability_scope: ["NAV-04"],
    system_doc_taxonomy_forbidden: ["LETTER", "NORMATIVE", "ORGANIZATIONAL"],
    nodes: [
      {
        id: "NAV-01",
        title: "Инициатива",
        mode: "SUBJECT_MODE",
        children: [
          { id: "NAV-01-01", title: "Документы" },
          { id: "NAV-01-02", title: "Процессы" },
          { id: "NAV-01-03", title: "Прогноз", confidence: "hypothesis", sanction_owner_required: true }
        ]
      },
      {
        id: "NAV-02",
        title: "Исполнение",
        mode: "OBJECT_MODE",
        children: [
          { id: "NAV-02-01", title: "В ожидании решения" },
          { id: "NAV-02-02", title: "Решено помощником", legal_effect: false }
        ]
      },
      {
        id: "NAV-03",
        title: "Координация",
        mode: "CONTROL_MODE",
        children: [
          { id: "NAV-03-01", title: "Цифровые помощники (Агенты)" },
          { id: "NAV-03-02", title: "Полномочия" }
        ]
      },
      {
        id: "NAV-04",
        title: "Настройки и сервер",
        mode: "SYSTEM_MODE",
        role_restricted: true,
        children: []
      }
    ]
  };

  function showForecastNotice() {
    var existing = document.getElementById("fd-forecast-banner");
    if (!existing) {
      existing = document.createElement("div");
      existing.id = "fd-forecast-banner";
      existing.style.cssText =
        "margin:0 0 14px 0;padding:12px 14px;border-radius:10px;border:1px solid #bfdbfe;background:#eff6ff;color:#1e3a8a;font-size:13px;display:flex;justify-content:space-between;align-items:center;gap:12px;";
      var main = document.querySelector("main.main");
      if (main) main.insertBefore(existing, main.firstChild);
    }
    existing.innerHTML =
      "<span><strong>Прогноз (гипотезы):</strong> проактивные черновики по итогам совещаний создаются только по санкции ответственного руководителя (МЧД-003) и не имеют юридической силы.</span>" +
      '<button type="button" style="border:1px solid #93c5fd;background:#fff;color:#1e3a8a;border-radius:6px;padding:4px 10px;cursor:pointer;">Скрыть</button>';
    var btn = existing.querySelector("button");
    if (btn) btn.addEventListener("click", function () { existing.remove(); });
  }

  // v66.2.1 (DESIGN.md): «Карта процессов» и «Граф ссылок» открывают один и тот же
  // офлайн-модал МПС, но сразу в нужном виде — клик по вкладке вида внутри панели.
  function openLivingGraph(viewMode) {
    var lh = window.FrontierMpsLivingHistory;
    if (lh && lh.state) lh.state.viewMode = viewMode;
    if (window.FrontierMpsPlayer && typeof window.FrontierMpsPlayer.open === "function") {
      window.FrontierMpsPlayer.open();
    }
    if (lh && typeof lh.ensureMountedInMpsModal === "function") lh.ensureMountedInMpsModal();
    var slot = document.querySelector('#fd-lh-slot [data-lh-view="' + viewMode + '"]');
    if (slot) slot.click();
  }

  // Раздел «Инициатива -> Документы» (3 временные папки №270) монтируется в central main.
  // Если текущий экран его не содержит — сначала переходим к реестру документов.
  function focusInitiativeFolders() {
    if (typeof document === "undefined") return;
    var host = document.getElementById("fd-initiative-folders-host");
    if (!host) {
      var docsItem = document.querySelector("#fd-ia-nav .rail-item");
      if (docsItem) docsItem.click();
    }
    var reveal = function () {
      var h = document.getElementById("fd-initiative-folders-host");
      if (h && typeof h.scrollIntoView === "function") h.scrollIntoView({ block: "nearest" });
    };
    if (typeof window.requestAnimationFrame === "function") window.requestAnimationFrame(reveal);
    else setTimeout(reveal, 16);
  }

  // «Проверка целостности»: штатная самопроверка приложения (selftest.js) + показ отчёта.
  function runIntegrityCheck() {
    var reveal = function () {
      var panel = document.getElementById("frontier-selftest-panel");
      if (panel && typeof panel.scrollIntoView === "function") panel.scrollIntoView({ block: "nearest" });
    };
    if (typeof window.__FRONTIER_SELFTEST_RUN__ === "function") {
      var res = window.__FRONTIER_SELFTEST_RUN__();
      if (res && typeof res.then === "function") res.then(reveal);
      else reveal();
      return;
    }
    reveal();
  }

  function dispatchTreeAction(action) {
    if (action === "day_without_routine" && window.FrontierDayWithoutRoutine) {
      window.FrontierDayWithoutRoutine.open();
      return;
    }
    if (action === "process_map" || action === "reference_graph") {
      openLivingGraph(action === "process_map" ? "process_graph" : "decree_graph");
      return;
    }
    if (action === "initiative") {
      focusInitiativeFolders();
      return;
    }
    if (action === "selftest") {
      runIntegrityCheck();
      return;
    }
    // v66.2.1: историческая карта губерний и железных дорог (пакет Oma/Nestor v2).
    // Статическая офлайн-страница внутри приложения — открывается отдельной вкладкой,
    // чтобы не ломать спокойную навигацию и не тянуть 800 КБ в основной экран.
    if (action === "imperial_map") {
      var mapUrl = "/app/static/map/imperial-map.html";
      if (typeof window.open === "function") window.open(mapUrl, "_blank", "noopener");
      return;
    }
    if (action === "merkle_journal" && window.FrontierMerkleJournal) {
      window.FrontierMerkleJournal.open();
      return;
    }
    if (action === "meeting_cycle" && window.FrontierMeetingCycle) {
      window.FrontierMeetingCycle.open();
      return;
    }
    if (action === "agents_hub" && window.FrontierV57Hub) {
      window.FrontierV57Hub.open();
      return;
    }
    if (action === "rule_inspector" && window.__frontierRuleInspector) {
      window.__frontierRuleInspector.open();
      return;
    }
    if (action === "mps_player" && window.FrontierMpsPlayer) {
      window.FrontierMpsPlayer.open();
      return;
    }
    if (action === "forecast") {
      showForecastNotice();
    }
  }

  function isPrimaryForRole(nodeId, role) {
    var cfg = ROLE_EXPECTATIONS[role] || ROLE_EXPECTATIONS.operational;
    return cfg.primary.indexOf(nodeId) !== -1;
  }

  document.addEventListener("click", function (ev) {
    var target = ev.target && ev.target.closest ? ev.target.closest("[data-ia-action]") : null;
    if (!target) return;
    dispatchTreeAction(target.getAttribute("data-ia-action"));
  });

  window.FrontierWorkspaceIA = {
    version: "66.2.1",
    tree: IA_TREE,
    nav0202Allowlist: NAV_02_02_ALLOWLIST,
    routeAssistantEvent: routeAssistantEvent,
    roleExpectations: ROLE_EXPECTATIONS,
    isPrimaryForRole: isPrimaryForRole,
    dispatchAction: dispatchTreeAction
  };
})();
