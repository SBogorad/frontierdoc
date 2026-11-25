/* FrontierDoc v57.1 — Сквозной пилотный модуль «Цикл совещания»:
 * 1. Обзор ранее выданных поручений -> 2. Протокол -> 3. Поручения (потолок 85%) -> 4. Контроль исполнения.
 * Автономный IIFE-модуль без внешних зависимостей (Clean-Room, MIT).
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") {
    return;
  }
  if (window.FrontierMeetingCycle) {
    return;
  }

  var OWNERS = {
    "emp-d01-104": { employee_id: "emp-d01-104", role: "Инженер-аналитик", daily_capacity_min: 480, assigned_min: 240, max_load_ratio: 0.85 },
    "emp-node-012": { employee_id: "emp-node-012", role: "Руководитель узла", daily_capacity_min: 480, assigned_min: 310, max_load_ratio: 0.85 },
    "emp-star-007": { employee_id: "emp-star-007", role: "Ведущий специалист (на грани 85%)", daily_capacity_min: 480, assigned_min: 395, max_load_ratio: 0.85 },
  };

  var state = {
    open: false,
    step: "review",
    priorItems: [
      { id: "ACT-101", title: "Проверить время отклика резервного канала узла Северный-Синтез", owner_id: "emp-d01-104", due_utc: "2026-11-23T12:00:00Z", status: "overdue", blocker: "", duration_min: 45 },
      { id: "ACT-102", title: "Согласовать схему ротации ключей доступа для стенда", owner_id: "emp-node-012", due_utc: "2026-11-26T15:00:00Z", status: "blocked", blocker: "Ожидается подтверждение профильной ИБ-службы", duration_min: 60 },
      { id: "ACT-103", title: "Провести контрольный прогон офлайн-APK в авиарежиме", owner_id: "emp-d01-104", due_utc: "2026-11-24T18:00:00Z", status: "done", blocker: "", duration_min: 30 },
    ],
    protocolTitle: "Еженедельный разбор исполнения поручений узла Д-01",
    protocolDecisions: [
      "Перенести срок ACT-101 на 24 часа и выделить инженерный ресурс на диагностику канала.",
      "Эскалировать блокер ACT-102 в профильную службу ИБ до конца недели.",
    ],
    issuedItems: [],
    lastIssueError: "",
    lastCloseError: "",
  };

  function esc(str) {
    return String(str == null ? "" : str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function getGuard() {
    return window.FrontierPotentialGuard || null;
  }

  function injectStyles() {
    if (document.getElementById("fd-mc-styles")) return;
    var css = [
      "#fd-mc-fab{position:fixed;left:14px;top:14px;z-index:9996;display:inline-flex;align-items:center;gap:8px;padding:8px 13px;border-radius:999px;border:1px solid #c4b5fd;background:#4c1d95;color:#f5f3ff;font:600 12px/1.2 system-ui,-apple-system,sans-serif;cursor:pointer;box-shadow:0 4px 16px rgba(76,29,149,.24);max-width:calc(100vw - 28px);}",
      "#fd-mc-fab:hover{background:#5b21b6;}",
      "#fd-mc-backdrop{position:fixed;inset:0;background:rgba(15,23,42,.38);z-index:9999;display:none;}",
      "#fd-mc-backdrop.open{display:block;}",
      "#fd-mc-drawer{position:fixed;top:0;left:0;bottom:0;width:min(560px,100vw);background:#fff;color:#0f172a;z-index:10002;box-shadow:8px 0 32px rgba(15,23,42,.22);display:none;flex-direction:column;font:400 13px/1.45 system-ui,-apple-system,sans-serif;box-sizing:border-box;}",
      "#fd-mc-drawer.open{display:flex;}",
      "#fd-mc-drawer *{box-sizing:border-box;}",
      ".fd-mc-hdr{padding:14px 16px;border-bottom:1px solid #e2e8f0;display:flex;justify-content:space-between;align-items:center;gap:10px;background:#f8fafc;}",
      ".fd-mc-tabs{display:flex;gap:6px;padding:10px 16px;border-bottom:1px solid #e2e8f0;flex-wrap:wrap;}",
      ".fd-mc-tab{border:1px solid #cbd5e1;background:#f8fafc;color:#334155;border-radius:8px;padding:6px 9px;cursor:pointer;font-weight:600;font-size:12px;}",
      ".fd-mc-tab.active{background:#4c1d95;color:#fff;border-color:#4c1d95;}",
      ".fd-mc-body{padding:14px 16px;overflow-y:auto;flex:1;}",
      ".fd-mc-card{border:1px solid #e2e8f0;border-radius:10px;padding:11px;margin-bottom:10px;background:#fff;}",
      ".fd-mc-badge{display:inline-block;font-size:11px;font-weight:600;padding:2px 8px;border-radius:999px;}",
      ".fd-mc-badge.ok{background:#dcfce7;color:#166534;}",
      ".fd-mc-badge.warn{background:#fef3c7;color:#92400e;}",
      ".fd-mc-badge.err{background:#fee2e2;color:#991b1b;}",
      ".fd-mc-btn{border:1px solid #4c1d95;background:#f5f3ff;color:#4c1d95;border-radius:8px;padding:6px 10px;font-weight:600;cursor:pointer;font-size:12px;}",
      ".fd-mc-btn.primary{background:#4c1d95;color:#fff;}",
      ".fd-mc-in{width:100%;padding:7px 9px;border:1px solid #cbd5e1;border-radius:8px;font:inherit;margin-top:4px;margin-bottom:8px;}",
      ".fd-mc-meta{font-size:11px;color:#64748b;}",
    ].join("\n");
    var style = document.createElement("style");
    style.id = "fd-mc-styles";
    style.textContent = css;
    document.head.appendChild(style);
  }

  function ensureDom() {
    injectStyles();
    if (!document.getElementById("fd-mc-fab")) {
      var fab = document.createElement("button");
      fab.id = "fd-mc-fab";
      fab.type = "button";
      fab.textContent = "Цикл совещания (4 шага)";
      fab.addEventListener("click", toggleDrawer);
      document.body.appendChild(fab);
    }
    if (!document.getElementById("fd-mc-backdrop")) {
      var bd = document.createElement("div");
      bd.id = "fd-mc-backdrop";
      bd.addEventListener("click", closeDrawer);
      document.body.appendChild(bd);
    }
    if (!document.getElementById("fd-mc-drawer")) {
      var dr = document.createElement("aside");
      dr.id = "fd-mc-drawer";
      dr.setAttribute("aria-label", "Цикл совещания FrontierDoc");
      document.body.appendChild(dr);
    }
  }

  function renderReviewStep() {
    var overdue = state.priorItems.filter(function (i) { return i.status === "overdue"; }).length;
    var blocked = state.priorItems.filter(function (i) { return i.status === "blocked"; }).length;
    var done = state.priorItems.filter(function (i) { return i.status === "done"; }).length;

    var cards = state.priorItems.map(function (it) {
      var cls = it.status === "done" ? "ok" : it.status === "blocked" ? "warn" : "err";
      var lbl = it.status === "done" ? "Исполнено" : it.status === "blocked" ? "Блокер" : "Просрочено";
      return (
        '<div class="fd-mc-card">' +
        '<div style="display:flex;justify-content:space-between;gap:8px;"><strong>' + esc(it.id) + " · " + esc(it.title) + '</strong><span class="fd-mc-badge ' + cls + '">' + lbl + "</span></div>" +
        '<div class="fd-mc-meta" style="margin-top:4px;">Исполнитель: ' + esc(it.owner_id) + (it.blocker ? " · Блокер: " + esc(it.blocker) : "") + "</div>" +
        "</div>"
      );
    }).join("");

    return [
      '<div class="fd-mc-card" style="background:#f8fafc;"><strong>Автообзор до совещания:</strong> просрочено ' + overdue + " · с блокером " + blocked + " · исполнено " + done + "</div>",
      cards,
      '<button type="button" class="fd-mc-btn primary" data-go="protocol">Перейти к шагу 2: Протокол -></button>',
    ].join("");
  }

  function renderProtocolStep() {
    var list = state.protocolDecisions.map(function (d, idx) {
      return '<div style="padding:5px 0;border-bottom:1px dashed #e2e8f0;">' + (idx + 1) + ". " + esc(d) + "</div>";
    }).join("");
    return [
      '<div class="fd-mc-card">',
      "  <strong>Протокол: " + esc(state.protocolTitle) + "</strong>",
      '  <div style="margin:8px 0;">' + list + "</div>",
      '  <input id="fd-mc-dec-in" class="fd-mc-in" placeholder="Добавить решение в протокол..."/>',
      '  <button type="button" class="fd-mc-btn" id="fd-mc-add-dec">Добавить решение</button>',
      "</div>",
      '<button type="button" class="fd-mc-btn primary" data-go="issue">Перейти к шагу 3: Выдать поручения -></button>',
    ].join("");
  }

  function renderIssueStep() {
    var opts = Object.keys(OWNERS).map(function (k) {
      return '<option value="' + esc(k) + '">' + esc(k + " — " + OWNERS[k].role) + "</option>";
    }).join("");
    return [
      '<div class="fd-mc-card">',
      "  <strong>Новое поручение из протокола (с проверкой потолка 85%)</strong>",
      '  <input id="fd-mc-act-title" class="fd-mc-in" placeholder="Формулировка поручения..."/>',
      '  <select id="fd-mc-act-owner" class="fd-mc-in">' + opts + "</select>",
      '  <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">',
      '    <input id="fd-mc-act-dl" class="fd-mc-in" type="number" value="24" placeholder="Срок (часов)"/>',
      '    <input id="fd-mc-act-dur" class="fd-mc-in" type="number" value="45" placeholder="Трудоёмкость (мин)"/>',
      "  </div>",
      state.lastIssueError ? '<div class="fd-mc-badge err" style="margin-bottom:8px;">' + esc(state.lastIssueError) + "</div><br/>" : "",
      '  <button type="button" class="fd-mc-btn primary" id="fd-mc-issue-btn">Выдать поручение (проверить 85%)</button>',
      "</div>",
      '<div class="fd-mc-meta" style="margin-bottom:8px;">Выдано поручений в этом цикле: ' + state.issuedItems.length + "</div>",
      '<button type="button" class="fd-mc-btn" data-go="exec">Перейти к шагу 4: Контроль исполнения -></button>',
    ].join("");
  }

  function renderExecStep() {
    if (state.issuedItems.length === 0) {
      return '<div class="fd-mc-card">Пока нет новых поручений. Выдайте хотя бы одно на шаге 3.</div>';
    }
    var cards = state.issuedItems.map(function (it, idx) {
      return (
        '<div class="fd-mc-card">' +
        '<div style="display:flex;justify-content:space-between;"><strong>' + esc(it.id) + " · " + esc(it.title) + '</strong><span class="fd-mc-badge ' + (it.status === "done" ? "ok" : "warn") + '">' + (it.status === "done" ? "Исполнено" : "В работе") + "</span></div>" +
        '<div class="fd-mc-meta">Исполнитель: ' + esc(it.owner_id) + " · Срок: " + esc(it.deadline_hours) + " ч</div>" +
        (it.status === "done"
          ? '<div style="margin-top:6px;">Отчёт: ' + esc(it.report_text) + "</div>"
          : '<input class="fd-mc-in" id="fd-mc-rep-' + idx + '" placeholder="Отчёт об исполнении (от 10 символов)..."/>' +
            '<button type="button" class="fd-mc-btn primary" data-close-idx="' + idx + '">Закрыть поручение</button>') +
        "</div>"
      );
    }).join("");
    return (state.lastCloseError ? '<div class="fd-mc-badge err" style="margin-bottom:8px;">' + esc(state.lastCloseError) + "</div>" : "") + cards;
  }

  function renderDrawer() {
    ensureDom();
    var dr = document.getElementById("fd-mc-drawer");
    var bd = document.getElementById("fd-mc-backdrop");
    dr.className = state.open ? "open" : "";
    bd.className = state.open ? "open" : "";
    if (!state.open) return;

    var body =
      state.step === "review"
        ? renderReviewStep()
        : state.step === "protocol"
        ? renderProtocolStep()
        : state.step === "issue"
        ? renderIssueStep()
        : renderExecStep();

    dr.innerHTML = [
      '<div class="fd-mc-hdr">',
      '  <div><strong>Цикл совещания (пилот v57.1)</strong><div class="fd-mc-meta">Обзор поручений -> Протокол -> Выдача (85%) -> Исполнение</div></div>',
      '  <button type="button" class="fd-mc-btn" id="fd-mc-close">Закрыть</button>',
      "</div>",
      '<div class="fd-mc-tabs">',
      '  <button type="button" class="fd-mc-tab ' + (state.step === "review" ? "active" : "") + '" data-go="review">1. Обзор</button>',
      '  <button type="button" class="fd-mc-tab ' + (state.step === "protocol" ? "active" : "") + '" data-go="protocol">2. Протокол</button>',
      '  <button type="button" class="fd-mc-tab ' + (state.step === "issue" ? "active" : "") + '" data-go="issue">3. Поручения</button>',
      '  <button type="button" class="fd-mc-tab ' + (state.step === "exec" ? "active" : "") + '" data-go="exec">4. Исполнение</button>',
      "</div>",
      '<div class="fd-mc-body">' + body + "</div>",
    ].join("");

    var closeBtn = document.getElementById("fd-mc-close");
    if (closeBtn) closeBtn.addEventListener("click", closeDrawer);

    var goBtns = dr.querySelectorAll("[data-go]");
    for (var i = 0; i < goBtns.length; i++) {
      goBtns[i].addEventListener("click", function (ev) {
        state.step = ev.currentTarget.getAttribute("data-go");
        renderDrawer();
      });
    }

    var addDec = document.getElementById("fd-mc-add-dec");
    if (addDec) {
      addDec.addEventListener("click", function () {
        var val = ((document.getElementById("fd-mc-dec-in") || {}).value || "").trim();
        if (val) {
          state.protocolDecisions.push(val);
          renderDrawer();
        }
      });
    }

    var issueBtn = document.getElementById("fd-mc-issue-btn");
    if (issueBtn) {
      issueBtn.addEventListener("click", function () {
        var title = ((document.getElementById("fd-mc-act-title") || {}).value || "").trim();
        var ownerId = (document.getElementById("fd-mc-act-owner") || {}).value || "emp-d01-104";
        var dl = Number((document.getElementById("fd-mc-act-dl") || {}).value || 24);
        var dur = Number((document.getElementById("fd-mc-act-dur") || {}).value || 45);
        if (title.length < 6) {
          state.lastIssueError = "Укажите формулировку поручения (от 6 символов).";
          renderDrawer();
          return;
        }
        var guard = getGuard();
        if (guard && OWNERS[ownerId]) {
          var ev = guard.evaluateAssignment(OWNERS[ownerId], { id: "act-new", category: "core", duration_min: dur, urgent: false });
          if (ev.decision === "deny") {
            state.lastIssueError = "Отклонено PotentialGuard (" + ev.code + "): " + ev.reason;
            renderDrawer();
            return;
          }
        }
        state.lastIssueError = "";
        state.issuedItems.push({
          id: "ACT-" + (200 + state.issuedItems.length + 1),
          title: title,
          owner_id: ownerId,
          deadline_hours: dl,
          duration_min: dur,
          status: "open",
          report_text: "",
        });
        renderDrawer();
      });
    }

    var closeItemBtns = dr.querySelectorAll("[data-close-idx]");
    for (var j = 0; j < closeItemBtns.length; j++) {
      closeItemBtns[j].addEventListener("click", function (ev) {
        var idx = Number(ev.currentTarget.getAttribute("data-close-idx"));
        var rep = ((document.getElementById("fd-mc-rep-" + idx) || {}).value || "").trim();
        if (rep.length < 10) {
          state.lastCloseError = "Отчёт об исполнении должен содержать минимум 10 символов.";
          renderDrawer();
          return;
        }
        state.lastCloseError = "";
        state.issuedItems[idx].status = "done";
        state.issuedItems[idx].report_text = rep;
        renderDrawer();
      });
    }
  }

  function openDrawer() { state.open = true; renderDrawer(); }
  function closeDrawer() { state.open = false; renderDrawer(); }
  function toggleDrawer() { state.open = !state.open; renderDrawer(); }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", ensureDom);
  } else {
    ensureDom();
  }

  window.FrontierMeetingCycle = {
    version: "57.1.0",
    open: openDrawer,
    close: closeDrawer,
    toggle: toggleDrawer,
  };
})();
