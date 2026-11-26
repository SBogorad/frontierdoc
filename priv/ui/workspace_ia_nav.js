/* FrontierDoc v59.0.1 — Статическая информационная архитектура бокового меню (ia_version: "1.0-static", STATIC_ONLY).
 * Полное соответствие письму №31 (редакция 2, IA-01..IA-12) и config/workspace_ia.json из пакета «Эгиды» №182:
 * - Постоянное левое боковое меню (IA-02 MENU_PERSISTENT, сворачивается на мобильных <900px)
 * - 4 корневых раздела, 7 дочерних пунктов, 11 узлов (IA-04 SUBJECT_MODE / OBJECT_MODE / CONTROL_MODE / SYSTEM_MODE)
 * - Без системной типологии документов (IA-03 NO_DOC_TAXONOMY)
 * - Ролевая доступность строго для NAV-04 (IA-06 ROLE_SCOPE_ADMIN_ONLY)
 * - Подсветка ожидаемых основных разделов по роли без изменения доступа (IA-06a VIEW_NOT_MANDATE)
 * - NAV-01-03 «Прогноз» разведён с плеером «Машина времени МПС» (IA-07, IA-10)
 * - NAV-02-02 «Решено ассистентом» строго без юридических последствий (IA-05, LB-01..LB-09)
 * - Архив ведут ассистенты, без узла «Архив» в NAV-04 (IA-11)
 * Clean-Room, MIT, 0 внешних зависимостей.
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") {
    return;
  }
  if (window.FrontierWorkspaceIA && window.FrontierWorkspaceIA.version === "59.1.0") {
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
      primary: ["NAV-01-02", "NAV-02-01"],
      hint: "Основные рабочие разделы: «Процессы» и «В ожидании решения» (только подача, доступ по мандату)."
    },
    tactical: {
      label: "Тактический руководитель",
      primary: ["NAV-01-02", "NAV-01-03", "NAV-03-01", "NAV-03-02"],
      hint: "Основные рабочие разделы: «Процессы», «Прогноз», «Агенты», «Полномочия» (разгрузка от рутины)."
    },
    strategic: {
      label: "Стратегический руководитель",
      primary: ["NAV-01-01"],
      hint: "Основной рабочий раздел: «Документы» (подписание остаётся за человеком с МЧД-003)."
    },
    admin: {
      label: "Администратор системы",
      primary: ["NAV-04"],
      hint: "Открыт системный раздел NAV-04 «Администрирование» (IA-06). Архивного узла нет (IA-11)."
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
        subtitle: "Субъект",
        mode: "SUBJECT_MODE",
        children: [
          {
            id: "NAV-01-01",
            title: "Документы",
            badge: "Без системной типологии",
            note: "Созданные документы. Деление на письма / нормативные / организационные не вводится (IA-03); подпись — человек с МЧД-003."
          },
          {
            id: "NAV-01-02",
            title: "Процессы",
            badge: "АРМ и поручения",
            note: "Собранная роботами и агентами информация; при нехватке мандата процесс ждёт разрешения человека (PENDING_AUTHORIZATION)."
          },
          {
            id: "NAV-01-03",
            title: "Прогноз",
            badge: "Гипотеза",
            confidence: "hypothesis",
            sanction_owner_required: true,
            note: "Чистая гипотеза (IA-10). Проактивные черновики создаются только по санкции ответственного по МЧД-003 (председательствующего, IA-07) и не имеют юр. силы."
          }
        ]
      },
      {
        id: "NAV-02",
        title: "Исполнение",
        subtitle: "Объект",
        mode: "OBJECT_MODE",
        children: [
          {
            id: "NAV-02-01",
            title: "В ожидании решения",
            badge: "Подпись МЧД-003",
            note: "Входящие задачи и акты с юридическим эффектом (включая архивные акты удержания/уничтожения), ожидающие решения человека."
          },
          {
            id: "NAV-02-02",
            title: "Решено ассистентом",
            badge: "Без юр. последствий",
            legal_effect: false,
            note: "Технические вердикты и технические результаты архивной работы ассистентов без юридических последствий (IA-05, LB-01..LB-09). RESOLUTION_SIGNED запрещён."
          }
        ]
      },
      {
        id: "NAV-03",
        title: "Координация",
        subtitle: "Иерархия и цифровизация",
        mode: "CONTROL_MODE",
        children: [
          {
            id: "NAV-03-01",
            title: "Агенты",
            badge: "Задачи и лимиты",
            note: "Создание агентов, настройка их задач, границ мандата и ограничений."
          },
          {
            id: "NAV-03-02",
            title: "Полномочия",
            badge: "Шаблоны МЧД-003",
            note: "Шаблоны полномочий, допусков и доверенностей со ссылкой на МЧД-003 человека. Видимость меню не равна авторизации (IA-06a)."
          }
        ]
      },
      {
        id: "NAV-04",
        title: "Администрирование",
        subtitle: "Система",
        mode: "SYSTEM_MODE",
        role_restricted: true,
        children: [],
        note: "Управление системой (доступ по роли admin, IA-06). Отдельного узла «Архив» нет — архив ведут ассистенты с выводом в NAV-02 (IA-11)."
      }
    ]
  };

  var state = {
    persistent: true,
    mobileOpen: false,
    role: "operational",
    activeNodeId: "NAV-02-01",
    lastActionNote: ""
  };

  function esc(s) {
    return String(s == null ? "" : s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function findNode(nodeId) {
    for (var i = 0; i < IA_TREE.nodes.length; i++) {
      var n = IA_TREE.nodes[i];
      if (n.id === nodeId) return n;
      for (var j = 0; j < (n.children || []).length; j++) {
        if (n.children[j].id === nodeId) return n.children[j];
      }
    }
    return null;
  }

  function isPrimaryForRole(nodeId, role) {
    var cfg = ROLE_EXPECTATIONS[role] || ROLE_EXPECTATIONS.operational;
    return cfg.primary.indexOf(nodeId) !== -1;
  }

  function injectStyles() {
    if (document.getElementById("fd-ia-styles")) return;
    var css = [
      "body.fd-ia-has-sidebar{padding-left:272px;transition:padding-left .15s ease;}",
      "@media (max-width: 900px){body.fd-ia-has-sidebar{padding-left:0;}}",
      "#fd-ia-mobile-btn{display:none;position:fixed;left:14px;bottom:calc(14px + env(safe-area-inset-bottom,0px));z-index:9996;align-items:center;gap:6px;padding:8px 14px;border-radius:999px;border:1px solid #cbd5e1;background:#0f172a;color:#f8fafc;font:600 12px/1.2 system-ui,-apple-system,sans-serif;cursor:pointer;box-shadow:0 4px 16px rgba(15,23,42,.24);}",
      "@media (max-width: 900px){#fd-ia-mobile-btn{display:inline-flex;}}",
      "#fd-ia-nav{position:fixed;top:0;left:0;bottom:0;padding-top:env(safe-area-inset-top,0px);width:272px;background:#0f172a;color:#f8fafc;z-index:9995;display:flex;flex-direction:column;font:400 13px/1.38 system-ui,-apple-system,sans-serif;box-sizing:border-box;border-right:1px solid #1e293b;}",
      "@media (max-width: 900px){#fd-ia-nav{transform:translateX(-100%);transition:transform .18s ease;z-index:10003;}#fd-ia-nav.mobile-open{transform:translateX(0);}}",
      "#fd-ia-nav *{box-sizing:border-box;}",
      ".fd-ia-hdr{padding:12px 14px;border-bottom:1px solid #1e293b;display:flex;justify-content:space-between;align-items:center;}",
      ".fd-ia-body{padding:10px 12px;overflow-y:auto;flex:1;}",
      ".fd-ia-sec{margin-bottom:12px;}",
      ".fd-ia-sec-title{font-size:10px;font-weight:700;text-transform:uppercase;letter-spacing:.04em;color:#94a3b8;margin-bottom:5px;display:flex;justify-content:space-between;}",
      ".fd-ia-item{width:100%;text-align:left;padding:7px 9px;border-radius:7px;border:1px solid transparent;border-left:3px solid transparent;background:transparent;color:#e2e8f0;cursor:pointer;display:flex;justify-content:space-between;align-items:center;gap:6px;margin-bottom:3px;font:500 12.5px/1.25 inherit;}",
      ".fd-ia-item:hover{background:#1e293b;}",
      ".fd-ia-item.primary{border-left-color:#38bdf8;background:rgba(56,189,248,.08);}",
      ".fd-ia-item.active{background:#1d4ed8;color:#fff;border-color:#3b82f6;border-left-color:#93c5fd;}",
      ".fd-ia-badges{display:flex;gap:4px;align-items:center;flex-shrink:0;}",
      ".fd-ia-badge{font-size:9.5px;padding:2px 5px;border-radius:999px;background:#1e293b;color:#cbd5e1;white-space:nowrap;}",
      ".fd-ia-badge-pri{background:#0369a1;color:#e0f2fe;font-weight:600;}",
      ".fd-ia-item.active .fd-ia-badge{background:rgba(255,255,255,.2);color:#fff;}",
      ".fd-ia-role{width:100%;padding:6px 8px;border-radius:7px;border:1px solid #334155;background:#1e293b;color:#f8fafc;margin-bottom:8px;font:inherit;}",
      ".fd-ia-note{font-size:11px;color:#cbd5e1;padding:8px 10px;background:#1e293b;border-radius:7px;margin-top:8px;line-height:1.4;}",
      ".fd-ia-role-hint{font-size:10.5px;color:#94a3b8;margin:-2px 0 10px 0;line-height:1.35;}"
    ].join("\n");
    var s = document.createElement("style");
    s.id = "fd-ia-styles";
    s.textContent = css;
    document.head.appendChild(s);
  }

  function ensureDom() {
    injectStyles();
    if (!document.body.classList.contains("fd-ia-has-sidebar")) {
      document.body.classList.add("fd-ia-has-sidebar");
    }
    if (!document.getElementById("fd-ia-mobile-btn")) {
      var btn = document.createElement("button");
      btn.id = "fd-ia-mobile-btn";
      btn.type = "button";
      btn.textContent = "Меню IA 1.0";
      btn.addEventListener("click", toggle);
      document.body.appendChild(btn);
    }
    if (!document.getElementById("fd-ia-nav")) {
      var nav = document.createElement("nav");
      nav.id = "fd-ia-nav";
      nav.setAttribute("aria-label", "Постоянное боковое меню FrontierDoc IA 1.0-static");
      document.body.appendChild(nav);
    }
  }

  function activateNode(nodeId) {
    var node = findNode(nodeId);
    if (!node) return;
    if (node.role_restricted && state.role !== "admin") {
      state.lastActionNote = "NAV-04 доступен только роли admin (IA-06).";
      render();
      return;
    }
    state.activeNodeId = nodeId;
    state.mobileOpen = false;
    state.lastActionNote = node.note || ("Активен узел " + nodeId + " (IA " + IA_TREE.ia_version + ").");

    if (nodeId === "NAV-01-02" && window.FrontierMeetingCycle) {
      window.FrontierMeetingCycle.open();
    } else if ((nodeId === "NAV-02-01" || nodeId === "NAV-02-02") && window.FrontierDayWithoutRoutine) {
      window.FrontierDayWithoutRoutine.open();
    } else if (nodeId === "NAV-03-01" && window.FrontierV57Hub) {
      window.FrontierV57Hub.open();
    } else if (nodeId === "NAV-03-02" && window.__frontierRuleInspector) {
      window.__frontierRuleInspector.open();
    }
    render();
  }

  function render() {
    ensureDom();
    var nav = document.getElementById("fd-ia-nav");
    nav.className = state.mobileOpen ? "mobile-open" : "";

    var roleInfo = ROLE_EXPECTATIONS[state.role] || ROLE_EXPECTATIONS.operational;
    var activeNode = findNode(state.activeNodeId);
    var noteText = state.lastActionNote || (activeNode && activeNode.note) || "STATIC_ONLY · Архив ведут ассистенты (вывод в NAV-02).";

    var sections = IA_TREE.nodes
      .filter(function (n) {
        if (n.role_restricted && state.role !== "admin") return false;
        return true;
      })
      .map(function (n) {
        var kids = (n.children || []).map(function (c) {
          var pri = isPrimaryForRole(c.id, state.role);
          var cls = "fd-ia-item" + (pri ? " primary" : "") + (state.activeNodeId === c.id ? " active" : "");
          return (
            '<button type="button" class="' + cls + '" data-ia="' + esc(c.id) + '" data-primary="' + (pri ? "true" : "false") + '">' +
            "<span>" + esc(c.title) + "</span>" +
            '<span class="fd-ia-badges">' +
            (pri ? '<span class="fd-ia-badge fd-ia-badge-pri">Основной</span>' : "") +
            '<span class="fd-ia-badge">' + esc(c.badge || c.id) + "</span>" +
            "</span></button>"
          );
        }).join("");

        var rootBtn = "";
        if (n.children.length === 0) {
          var priRoot = isPrimaryForRole(n.id, state.role);
          var clsRoot = "fd-ia-item" + (priRoot ? " primary" : "") + (state.activeNodeId === n.id ? " active" : "");
          rootBtn =
            '<button type="button" class="' + clsRoot + '" data-ia="' + esc(n.id) + '" data-primary="' + (priRoot ? "true" : "false") + '">' +
            "<span>" + esc(n.title) + "</span>" +
            '<span class="fd-ia-badges"><span class="fd-ia-badge">Только admin</span></span></button>';
        }
        return (
          '<div class="fd-ia-sec">' +
          '<div class="fd-ia-sec-title"><span>' + esc(n.title) + "</span><span>" + esc(n.subtitle) + "</span></div>" +
          kids + rootBtn + "</div>"
        );
      })
      .join("");

    nav.innerHTML = [
      '<div class="fd-ia-hdr"><strong>FrontierDoc · IA 1.0-static</strong><span class="fd-ia-badge">STATIC</span></div>',
      '<div class="fd-ia-body">',
      '  <div style="font-size:10.5px;color:#94a3b8;margin-bottom:4px;">Уровень / роль (подсветка подачи, доступ только к NAV-04):</div>',
      '  <select id="fd-ia-role" class="fd-ia-role">' +
        Object.keys(ROLE_EXPECTATIONS).map(function (r) {
          return '<option value="' + r + '"' + (state.role === r ? " selected" : "") + ">" + esc(ROLE_EXPECTATIONS[r].label) + "</option>";
        }).join("") +
      "  </select>",
      '  <div class="fd-ia-role-hint">' + esc(roleInfo.hint) + "</div>",
      sections,
      '  <div class="fd-ia-note">' + esc(noteText) + "</div>",
      "</div>"
    ].join("");

    var roleSel = document.getElementById("fd-ia-role");
    if (roleSel) {
      roleSel.addEventListener("change", function (ev) {
        state.role = ev.target.value;
        if (state.activeNodeId === "NAV-04" && state.role !== "admin") {
          state.activeNodeId = "NAV-02-01";
        }
        render();
      });
    }

    var btns = nav.querySelectorAll("[data-ia]");
    for (var i = 0; i < btns.length; i++) {
      btns[i].addEventListener("click", function (ev) {
        var id = ev.currentTarget.getAttribute("data-ia");
        activateNode(id);
      });
    }
  }

  function open() { state.mobileOpen = true; render(); }
  function close() { state.mobileOpen = false; render(); }
  function toggle() { state.mobileOpen = !state.mobileOpen; render(); }

  window.FrontierWorkspaceIA = {
    version: "59.1.0",
    nav0202Allowlist: NAV_02_02_ALLOWLIST,
    routeAssistantEvent: routeAssistantEvent,
    tree: IA_TREE,
    roleExpectations: ROLE_EXPECTATIONS,
    isPrimaryForRole: isPrimaryForRole,
    open: open,
    close: close,
    toggle: toggle,
    activate: activateNode,
    setRole: function (r) { if (ROLE_EXPECTATIONS[r]) { state.role = r; render(); } }
  };

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", render);
  } else {
    render();
  }
})();
