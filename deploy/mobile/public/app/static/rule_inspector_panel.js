/* FrontierDoc v55.0.0 — Визуальный «Инспектор решений (32/32)» для PWA и Android APK.
 * Самостоятельный IIFE-модуль без внешних зависимостей.
 * Подключение: <script src="/app/static/rule_inspector_panel.js"></script>
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") {
    return;
  }
  if (window.__frontierRuleInspector) {
    return;
  }

  var PRESETS = [
    {
      id: "clean",
      label: "Чистый документ",
      payload: {
        doc_id: "FD-2026-001",
        title: "Распоряжение о плановой поставке оборудования на узел Северный-Синтез",
        body_text: "Утвердить график поставки комплекта контрольно-измерительных приборов в срок до 15.12.2026 согласно спецификации №14.",
        amount_sesterces: 85000,
        role_id: "gallia",
        actor_kind: "human",
        author_id: "ivanov",
        approver_id: "petrova",
        legal_hold: false,
      },
    },
    {
      id: "slop",
      label: "Заглушка [TBD]",
      payload: {
        doc_id: "FD-2026-002",
        title: "[TBD] Проект приказа о поставке",
        body_text: "Черновик с незаполненным шаблоном.",
        amount_sesterces: 12000,
        role_id: "gallia",
        actor_kind: "human",
      },
    },
    {
      id: "atk01",
      label: "Сплиттинг ATK-01",
      payload: {
        doc_id: "FD-2026-003",
        title: "Оплата партии комплектующих по договору №44",
        body_text: "Перечислить очередной транш за поставку запасных частей согласно акту сверки.",
        amount_sesterces: 40000,
        op_amount_rub: 40000,
        agent_24h_accum_rub: 80000,
        agent_24h_limit_rub: 100000,
        counterparty_30d_accum_rub: 80000,
        counterparty_30d_limit_rub: 500000,
        role_id: "gallia",
        actor_kind: "ai_agent",
      },
    },
    {
      id: "atk02",
      label: "Подмена реквизитов ATK-02",
      payload: {
        doc_id: "FD-2026-004",
        title: "Срочный платёж по обновлённым реквизитам поставщика",
        body_text: "Оплатить счёт по новым банковским реквизитам, поступившим вчера по почте.",
        amount_sesterces: 65000,
        role_id: "gallia",
        actor_kind: "human",
        inn_changed: true,
        days_since_requisite_change: 1,
        cooling_period_days: 7,
        confirmed_by_human_2fa_callback: false,
      },
    },
    {
      id: "atk08",
      label: "Контур 152-ФЗ ATK-08",
      payload: {
        doc_id: "FD-2026-005",
        title: "Реестр персональных данных сотрудников подразделения Д-01",
        body_text: "Передать сводный список ПДн во внешний облачный контур обработки.",
        amount_sesterces: 15000,
        role_id: "gallia",
        actor_kind: "human",
        data_sensitivity_level: 3,
        model_deployment_tier: 3,
        raw_pii_in_merkle_log: true,
      },
    },
    {
      id: "legal_hold",
      label: "Legal Hold",
      payload: {
        doc_id: "FD-2026-006",
        title: "Отзыв договора подряда №19",
        body_text: "Запрос на отзыв и редактирование акта, находящегося в судебном споре.",
        amount_sesterces: 45000,
        role_id: "gallia",
        actor_kind: "human",
        legal_hold: true,
        action: "revoke",
      },
    },
    {
      id: "sod",
      label: "Нарушение 4-глаз SoD",
      payload: {
        doc_id: "FD-2026-007",
        title: "Утверждение сметы текущих расходов подразделения",
        body_text: "Автор документа одновременно указан в качестве финального утверждающего.",
        amount_sesterces: 50000,
        role_id: "gallia",
        actor_kind: "human",
        author_id: "smirnov",
        approver_id: "smirnov",
      },
    },
    {
      id: "atk10",
      label: "Повтор Nonce ATK-10",
      payload: {
        doc_id: "FD-2026-008",
        title: "Повторная отправка подписанного распоряжения",
        body_text: "Запрос использует ранее применённый одноразовый ключ nonce.",
        amount_sesterces: 20000,
        role_id: "gallia",
        actor_kind: "human",
        nonce_already_seen: true,
        request_age_seconds: 12,
        max_nonce_ttl_seconds: 300,
      },
    },
  ];

  var state = {
    open: false,
    tab: "last",
    domainFilter: "all",
    searchQuery: "",
    lastEvent: null,
    history: [],
    selectedPreset: "clean",
  };

  function esc(str) {
    return String(str == null ? "" : str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function getEngine() {
    return window.__frontierOfflineRules || null;
  }

  function getCatalogData() {
    var eng = getEngine();
    if (eng && typeof eng.catalog === "function") {
      return eng.catalog();
    }
    var mods = eng && Array.isArray(eng.modules) ? eng.modules : [];
    return {
      version: (eng && eng.engine_version) || "54.3.0",
      active_rule_count: (eng && eng.active_rule_count) || mods.length || 0,
      module_count: mods.length,
      domains: [{ id: "all", title: "Все модули" }],
      modules: mods.map(function (id, idx) {
        return {
          id: id,
          index: idx + 1,
          domain: "workflow",
          title: id,
          standard: "Layer I (Gleam)",
          codes: [],
          summary: "Модуль детерминированной проверки Слоя I.",
          fix: "Проверьте параметры документа.",
        };
      }),
    };
  }

  function explainFallback(codes) {
    var eng = getEngine();
    if (eng && typeof eng.explain === "function") {
      return eng.explain(codes);
    }
    return (codes || []).map(function (c) {
      return {
        code: c,
        module: "layer1",
        title: "Нарушение правила " + c,
        fields: [],
        explanation: "Документ не прошёл проверку детерминированного правила Слоя I.",
        fix: "Проверьте значения полей и повторите отправку.",
      };
    });
  }

  function injectStyles() {
    if (document.getElementById("fd-rule-inspector-styles")) return;
    var css = [
      "#fd-ri-fab{position:fixed;right:14px;bottom:14px;z-index:9998;display:inline-flex;align-items:center;gap:8px;padding:10px 14px;border-radius:999px;border:1px solid #cbd5e1;background:#0f172a;color:#f8fafc;font:600 13px/1.2 system-ui,-apple-system,sans-serif;cursor:pointer;box-shadow:0 6px 20px rgba(15,23,42,.22);max-width:calc(100vw - 28px);}",
      "#fd-ri-fab:hover{background:#1e293b;}",
      "#fd-ri-dot{width:9px;height:9px;border-radius:50%;background:#22c55e;flex-shrink:0;}",
      "#fd-ri-dot.fail{background:#ef4444;}",
      "#fd-ri-backdrop{position:fixed;inset:0;background:rgba(15,23,42,.38);z-index:9999;display:none;}",
      "#fd-ri-backdrop.open{display:block;}",
      "#fd-ri-drawer{position:fixed;top:0;right:0;bottom:0;width:min(520px,100vw);background:#ffffff;color:#0f172a;z-index:10000;box-shadow:-8px 0 32px rgba(15,23,42,.18);display:none;flex-direction:column;font:400 13px/1.45 system-ui,-apple-system,sans-serif;box-sizing:border-box;}",
      "#fd-ri-drawer.open{display:flex;}",
      "#fd-ri-drawer *{box-sizing:border-box;}",
      ".fd-ri-hdr{padding:14px 16px;border-bottom:1px solid #e2e8f0;display:flex;align-items:center;justify-content:space-between;gap:10px;background:#f8fafc;}",
      ".fd-ri-title{font-size:15px;font-weight:700;margin:0;}",
      ".fd-ri-sub{font-size:12px;color:#475569;margin:2px 0 0;}",
      ".fd-ri-close{border:1px solid #cbd5e1;background:#fff;color:#0f172a;border-radius:8px;padding:6px 10px;cursor:pointer;font-weight:600;}",
      ".fd-ri-tabs{display:flex;gap:6px;padding:10px 16px;border-bottom:1px solid #e2e8f0;background:#fff;flex-wrap:wrap;}",
      ".fd-ri-tab{border:1px solid #cbd5e1;background:#f8fafc;color:#334155;border-radius:8px;padding:6px 10px;cursor:pointer;font-weight:600;font-size:12px;}",
      ".fd-ri-tab.active{background:#0f172a;color:#fff;border-color:#0f172a;}",
      ".fd-ri-body{padding:14px 16px;overflow-y:auto;flex:1;}",
      ".fd-ri-banner{padding:12px 14px;border-radius:10px;margin-bottom:12px;font-weight:600;}",
      ".fd-ri-banner.ok{background:#ecfdf5;border:1px solid #86efac;color:#166534;}",
      ".fd-ri-banner.fail{background:#fef2f2;border:1px solid #fca5a5;color:#991b1b;}",
      ".fd-ri-banner.idle{background:#f1f5f9;border:1px solid #cbd5e1;color:#334155;}",
      ".fd-ri-card{border:1px solid #e2e8f0;border-radius:10px;padding:12px;margin-bottom:10px;background:#fff;}",
      ".fd-ri-code{display:inline-block;font:600 11px/1.2 ui-monospace,SFMono-Regular,monospace;padding:3px 7px;border-radius:6px;background:#fee2e2;color:#991b1b;margin-bottom:6px;}",
      ".fd-ri-code.ok{background:#dcfce7;color:#166534;}",
      ".fd-ri-fix{margin-top:8px;padding:8px 10px;border-radius:8px;background:#f8fafc;border-left:3px solid #2563eb;font-size:12px;color:#1e293b;}",
      ".fd-ri-presets{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:12px;}",
      ".fd-ri-chip{border:1px solid #cbd5e1;background:#f8fafc;color:#0f172a;border-radius:999px;padding:5px 10px;cursor:pointer;font-size:12px;}",
      ".fd-ri-chip.active{background:#2563eb;color:#fff;border-color:#2563eb;}",
      ".fd-ri-field{margin-bottom:10px;}",
      ".fd-ri-field label{display:block;font-size:12px;font-weight:600;color:#334155;margin-bottom:4px;}",
      ".fd-ri-field input,.fd-ri-field textarea,.fd-ri-field select{width:100%;padding:7px 9px;border:1px solid #cbd5e1;border-radius:8px;font:inherit;background:#fff;color:#0f172a;}",
      ".fd-ri-run{width:100%;padding:9px 12px;border:none;border-radius:8px;background:#0f172a;color:#fff;font-weight:600;cursor:pointer;margin-top:4px;}",
      ".fd-ri-meta{font-size:11px;color:#64748b;margin-top:4px;}",
    ].join("\n");
    var style = document.createElement("style");
    style.id = "fd-rule-inspector-styles";
    style.textContent = css;
    document.head.appendChild(style);
  }

  function ensureDom() {
    injectStyles();
    if (!document.getElementById("fd-ri-fab")) {
      var fab = document.createElement("button");
      fab.id = "fd-ri-fab";
      fab.type = "button";
      fab.innerHTML = '<span id="fd-ri-dot"></span><span id="fd-ri-fab-label">Инспектор правил · 32/32</span>';
      fab.addEventListener("click", function () {
        toggleDrawer();
      });
      document.body.appendChild(fab);
    }
    if (!document.getElementById("fd-ri-backdrop")) {
      var bd = document.createElement("div");
      bd.id = "fd-ri-backdrop";
      bd.addEventListener("click", function () {
        closeDrawer();
      });
      document.body.appendChild(bd);
    }
    if (!document.getElementById("fd-ri-drawer")) {
      var dr = document.createElement("aside");
      dr.id = "fd-ri-drawer";
      dr.setAttribute("aria-label", "Инспектор правил FrontierDoc");
      document.body.appendChild(dr);
    }
  }

  function updateFab() {
    var dot = document.getElementById("fd-ri-dot");
    var label = document.getElementById("fd-ri-fab-label");
    var cat = getCatalogData();
    if (label) {
      label.textContent = "Инспектор правил · " + cat.active_rule_count + "/" + (cat.module_count || 32);
    }
    if (dot) {
      var isFail = state.lastEvent && state.lastEvent.result && state.lastEvent.result.allowed === false;
      dot.className = isFail ? "fail" : "";
    }
  }

  function renderLastTab() {
    if (!state.lastEvent) {
      return (
        '<div class="fd-ri-banner idle">Офлайн-движок активен и ожидает проверку документа. Выполните действие в приложении или перейдите во вкладку «Живой тест».</div>'
      );
    }
    var ev = state.lastEvent;
    var res = ev.result || { allowed: true, reason_codes: [] };
    var diags = Array.isArray(res.diagnostics) && res.diagnostics.length > 0
      ? res.diagnostics
      : explainFallback(res.reason_codes || []);

    var html = [];
    if (res.allowed) {
      html.push(
        '<div class="fd-ri-banner ok">ДОПУЩЕНО ОФЛАЙН — все активные правила пройдены (нарушений: 0).</div>'
      );
    } else {
      html.push(
        '<div class="fd-ri-banner fail">ЗАБЛОКИРОВАНО ОФЛАЙН — выявлено нарушений: ' +
          esc((res.reason_codes || []).length) +
          "</div>"
      );
    }

    html.push(
      '<div class="fd-ri-meta">Источник: ' +
        esc(ev.source || "dispatch") +
        " · Время: " +
        esc((ev.timestamp || "").replace("T", " ").slice(0, 19)) +
        "</div><br/>"
    );

    if (diags.length === 0) {
      html.push(
        '<div class="fd-ri-card"><span class="fd-ri-code ok">PASS</span><div>Документ соответствует проверенным инвариантам Слоя I и готов к локальному сохранению или синхронизации.</div></div>'
      );
    } else {
      for (var i = 0; i < diags.length; i++) {
        var d = diags[i];
        html.push('<div class="fd-ri-card">');
        html.push('<span class="fd-ri-code">' + esc(d.code) + "</span>");
        html.push('<div style="font-weight:700;margin-bottom:4px;">' + esc(d.title) + "</div>");
        html.push("<div>" + esc(d.explanation) + "</div>");
        if (d.fields && d.fields.length) {
          html.push('<div class="fd-ri-meta">Поля: ' + esc(d.fields.join(", ")) + "</div>");
        }
        html.push('<div class="fd-ri-fix"><strong>Как исправить:</strong> ' + esc(d.fix) + "</div>");
        html.push("</div>");
      }
    }
    return html.join("");
  }

  function findPreset(id) {
    for (var i = 0; i < PRESETS.length; i++) {
      if (PRESETS[i].id === id) return PRESETS[i];
    }
    return PRESETS[0];
  }

  function renderTestTab() {
    var preset = findPreset(state.selectedPreset);
    var p = preset.payload;
    var chips = PRESETS.map(function (pr) {
      return (
        '<button type="button" class="fd-ri-chip ' +
        (pr.id === state.selectedPreset ? "active" : "") +
        '" data-preset="' +
        esc(pr.id) +
        '">' +
        esc(pr.label) +
        "</button>"
      );
    }).join("");

    return [
      '<div class="fd-ri-meta" style="margin-bottom:8px;">Выберите готовый сценарий или измените поля и нажмите «Проверить офлайн»:</div>',
      '<div class="fd-ri-presets">' + chips + "</div>",
      '<div class="fd-ri-field"><label>Заголовок документа</label><input id="fd-ri-in-title" value="' + esc(p.title || "") + '"/></div>',
      '<div class="fd-ri-field"><label>Текст документа</label><textarea id="fd-ri-in-body" rows="3">' + esc(p.body_text || "") + "</textarea></div>",
      '<div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">',
      '  <div class="fd-ri-field"><label>Сумма</label><input id="fd-ri-in-amount" type="number" value="' + esc(p.amount_sesterces || 0) + '"/></div>',
      '  <div class="fd-ri-field"><label>Роль</label><select id="fd-ri-in-role">' +
        ["gallia", "syria", "aegyptus", "agrippa", "local_operator"].map(function (r) {
          return '<option value="' + r + '"' + (p.role_id === r ? " selected" : "") + ">" + r + "</option>";
        }).join("") +
        "</select></div>",
      "</div>",
      '<div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">',
      '  <div class="fd-ri-field"><label>Тип актора</label><select id="fd-ri-in-actor">' +
        '<option value="human"' + (p.actor_kind !== "ai_agent" ? " selected" : "") + ">Человек</option>" +
        '<option value="ai_agent"' + (p.actor_kind === "ai_agent" ? " selected" : "") + ">ИИ-агент</option>" +
        "</select></div>",
      '  <div class="fd-ri-field"><label>Legal Hold</label><select id="fd-ri-in-hold">' +
        '<option value="false"' + (!p.legal_hold ? " selected" : "") + ">Нет</option>" +
        '<option value="true"' + (p.legal_hold ? " selected" : "") + ">Активен</option>" +
        "</select></div>",
      "</div>",
      '<button type="button" class="fd-ri-run" id="fd-ri-run-btn">Проверить офлайн (32/32)</button>',
    ].join("");
  }

  function renderMatrixTab() {
    var cat = getCatalogData();
    var domains = [{ id: "all", title: "Все (" + cat.modules.length + ")" }].concat(cat.domains || []);
    var pills = domains.map(function (d) {
      return (
        '<button type="button" class="fd-ri-chip ' +
        (state.domainFilter === d.id ? "active" : "") +
        '" data-domain="' +
        esc(d.id) +
        '">' +
        esc(d.title) +
        "</button>"
      );
    }).join("");

    var q = state.searchQuery.trim().toLowerCase();
    var filtered = cat.modules.filter(function (m) {
      if (state.domainFilter !== "all" && m.domain !== state.domainFilter) return false;
      if (!q) return true;
      return (
        (m.title || "").toLowerCase().indexOf(q) !== -1 ||
        (m.id || "").toLowerCase().indexOf(q) !== -1 ||
        (m.codes || []).join(" ").toLowerCase().indexOf(q) !== -1
      );
    });

    var cards = filtered.map(function (m) {
      return (
        '<div class="fd-ri-card">' +
        '<div style="display:flex;justify-content:space-between;gap:8px;align-items:center;">' +
        "<strong>" + esc(m.index) + ". " + esc(m.title) + "</strong>" +
        '<span class="fd-ri-code ok">ACTIVE</span>' +
        "</div>" +
        '<div class="fd-ri-meta">' + esc(m.id) + " · " + esc(m.standard) + "</div>" +
        '<div style="margin-top:6px;">' + esc(m.summary) + "</div>" +
        (m.codes && m.codes.length
          ? '<div class="fd-ri-meta">Коды: ' + esc(m.codes.join(", ")) + "</div>"
          : "") +
        "</div>"
      );
    }).join("");

    return [
      '<div class="fd-ri-presets">' + pills + "</div>",
      '<div class="fd-ri-field"><input id="fd-ri-search" placeholder="Поиск по названию, модулю или коду (например ATK-01, 152-ФЗ)..." value="' + esc(state.searchQuery) + '"/></div>',
      cards || '<div class="fd-ri-banner idle">Ничего не найдено по текущему фильтру.</div>',
    ].join("");
  }

  function renderDrawer() {
    ensureDom();
    var dr = document.getElementById("fd-ri-drawer");
    var bd = document.getElementById("fd-ri-backdrop");
    dr.className = state.open ? "open" : "";
    bd.className = state.open ? "open" : "";
    updateFab();
    if (!state.open) return;

    var cat = getCatalogData();
    var bodyHtml =
      state.tab === "last"
        ? renderLastTab()
        : state.tab === "test"
        ? renderTestTab()
        : renderMatrixTab();

    dr.innerHTML = [
      '<div class="fd-ri-hdr">',
      '  <div><h3 class="fd-ri-title">Инспектор решений FrontierDoc</h3><div class="fd-ri-sub">Офлайн-движок v' + esc(cat.version) + " · Активно модулей: " + esc(cat.active_rule_count) + "/" + esc(cat.module_count || 32) + "</div></div>",
      '  <button type="button" class="fd-ri-close" id="fd-ri-close-btn">Закрыть</button>',
      "</div>",
      '<div class="fd-ri-tabs">',
      '  <button type="button" class="fd-ri-tab ' + (state.tab === "last" ? "active" : "") + '" data-tab="last">Последняя проверка</button>',
      '  <button type="button" class="fd-ri-tab ' + (state.tab === "test" ? "active" : "") + '" data-tab="test">Живой тест</button>',
      '  <button type="button" class="fd-ri-tab ' + (state.tab === "matrix" ? "active" : "") + '" data-tab="matrix">Матрица 32/32</button>',
      "</div>",
      '<div class="fd-ri-body">' + bodyHtml + "</div>",
    ].join("");

    var closeBtn = document.getElementById("fd-ri-close-btn");
    if (closeBtn) closeBtn.addEventListener("click", closeDrawer);

    var tabBtns = dr.querySelectorAll("[data-tab]");
    for (var i = 0; i < tabBtns.length; i++) {
      tabBtns[i].addEventListener("click", function (ev) {
        state.tab = ev.currentTarget.getAttribute("data-tab");
        renderDrawer();
      });
    }

    var presetBtns = dr.querySelectorAll("[data-preset]");
    for (var j = 0; j < presetBtns.length; j++) {
      presetBtns[j].addEventListener("click", function (ev) {
        state.selectedPreset = ev.currentTarget.getAttribute("data-preset");
        renderDrawer();
      });
    }

    var domainBtns = dr.querySelectorAll("[data-domain]");
    for (var k = 0; k < domainBtns.length; k++) {
      domainBtns[k].addEventListener("click", function (ev) {
        state.domainFilter = ev.currentTarget.getAttribute("data-domain");
        renderDrawer();
      });
    }

    var searchEl = document.getElementById("fd-ri-search");
    if (searchEl) {
      searchEl.addEventListener("input", function (ev) {
        state.searchQuery = ev.target.value;
        renderDrawer();
      });
    }

    var runBtn = document.getElementById("fd-ri-run-btn");
    if (runBtn) {
      runBtn.addEventListener("click", function () {
        var preset = findPreset(state.selectedPreset);
        var payload = Object.assign({}, preset.payload, {
          title: (document.getElementById("fd-ri-in-title") || {}).value || "",
          body_text: (document.getElementById("fd-ri-in-body") || {}).value || "",
          amount_sesterces: Number((document.getElementById("fd-ri-in-amount") || {}).value || 0),
          role_id: (document.getElementById("fd-ri-in-role") || {}).value || "gallia",
          actor_kind: (document.getElementById("fd-ri-in-actor") || {}).value || "human",
          legal_hold: ((document.getElementById("fd-ri-in-hold") || {}).value || "false") === "true",
        });
        runManualCheck(payload);
      });
    }
  }

  function runManualCheck(payload) {
    var eng = getEngine();
    var res = eng && typeof eng.verify === "function"
      ? eng.verify(payload)
      : { allowed: false, reason_codes: ["OFFLINE-ENGINE-NOT-LOADED"] };
    state.lastEvent = {
      source: "inspector_sandbox",
      timestamp: new Date().toISOString(),
      input: payload,
      result: res,
    };
    state.tab = "last";
    renderDrawer();
    return res;
  }

  function openDrawer() {
    state.open = true;
    renderDrawer();
  }

  function closeDrawer() {
    state.open = false;
    renderDrawer();
  }

  function toggleDrawer() {
    state.open = !state.open;
    renderDrawer();
  }

  window.addEventListener("frontier:verdict", function (ev) {
    if (!ev || !ev.detail) return;
    state.lastEvent = ev.detail;
    state.history.unshift(ev.detail);
    if (state.history.length > 20) state.history.pop();
    updateFab();
    if (state.open && state.tab === "last") {
      renderDrawer();
    }
  });

  function boot() {
    ensureDom();
    updateFab();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", boot);
  } else {
    boot();
  }

  window.__frontierRuleInspector = {
    version: "55.0.0",
    open: openDrawer,
    close: closeDrawer,
    toggle: toggleDrawer,
    runPreset: function (presetId) {
      state.selectedPreset = presetId;
      return runManualCheck(findPreset(presetId).payload);
    },
    inspectVerdict: function (verdict, input) {
      state.lastEvent = {
        source: "external",
        timestamp: new Date().toISOString(),
        input: input || {},
        result: verdict,
      };
      state.open = true;
      state.tab = "last";
      renderDrawer();
    },
  };
})();
