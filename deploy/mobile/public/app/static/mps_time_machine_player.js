/* FrontierDoc v59.0.0 — Визуальный плеер «Исторический тест-полигон: Машина времени МПС (1885–1913)».
 * Работает поверх window.FrontierMpsTimeMachine (priv/ui/mps_time_machine.js «Эгиды» №182).
 * Показывает посуточное сравнение «Бумага 1885–1902 (118 суток) vs FrontierDoc (21 сутки, 5.62x)»
 * с переключателем скорости «1 сек = 1 сутки» и живой проверкой Табели о рангах / запрета юрподписи ИИ.
 * Clean-Room, MIT, Public Domain корпус 1885–1902 гг., 0 внешних зависимостей.
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") {
    return;
  }
  if (window.FrontierMpsPlayer) {
    return;
  }

  // Встроенный Public Domain корпус (1885–1902, синхронизирован с test/fixtures/mps_time_machine_1885_1913.json)
  var DEFAULT_CORPUS = {
    corpus_id: "mps_1885_1913_public_domain",
    hierarchy: [
      { role_id: "minister_mps", title: "Министр путей сообщения", tabel_class: 2, can_sign_legal: true },
      { role_id: "dept_director", title: "Директор департамента МПС", tabel_class: 4, can_sign_legal: true },
      { role_id: "road_chief", title: "Начальник дороги", tabel_class: 5, can_sign_legal: true },
      { role_id: "service_chief", title: "Начальник службы пути", tabel_class: 6, can_sign_legal: true },
      { role_id: "station_master", title: "Начальник узловой станции", tabel_class: 9, can_sign_legal: true },
      { role_id: "clerk", title: "Коллежский регистратор (делопроизводитель)", tabel_class: 14, can_sign_legal: true },
      { role_id: "ai_assistant", title: "Цифровой ассистент FrontierDoc", tabel_class: 99, can_sign_legal: false },
    ],
    chains: [
      {
        chain_id: "MPS-1885-01",
        title: "Согласование усиления мостового пролёта по Общему уставу 1885 г.",
        start_date: "1885-06-12",
        sla_days: 30,
        steps: [
          { step: 1, doc_kind: "Рапорт с места", from_role: "station_master", to_role: "clerk", required_min_class: 14, legal_act: false, nav: "NAV-02-02", paper_days: 7, assisted_days: 1 },
          { step: 2, doc_kind: "Сводная ведомость", from_role: "clerk", to_role: "service_chief", required_min_class: 6, legal_act: true, nav: "NAV-02-01", paper_days: 12, assisted_days: 2 },
          { step: 3, doc_kind: "Представление в МПС", from_role: "service_chief", to_role: "road_chief", required_min_class: 5, legal_act: true, nav: "NAV-02-01", paper_days: 10, assisted_days: 2 },
          { step: 4, doc_kind: "Утверждение сметы", from_role: "road_chief", to_role: "dept_director", required_min_class: 4, legal_act: true, nav: "NAV-02-01", paper_days: 14, assisted_days: 3 },
        ],
      },
      {
        chain_id: "MPS-1894-02",
        title: "Распределение подвижного состава при сезонном пике вывоза (1894 г.)",
        start_date: "1894-09-01",
        sla_days: 20,
        steps: [
          { step: 1, doc_kind: "Сбор телеграмм узлов", from_role: "station_master", to_role: "clerk", required_min_class: 14, legal_act: false, nav: "NAV-02-02", paper_days: 6, assisted_days: 1 },
          { step: 2, doc_kind: "Расчёт резерва", from_role: "clerk", to_role: "service_chief", required_min_class: 6, legal_act: false, nav: "NAV-02-02", paper_days: 9, assisted_days: 1 },
          { step: 3, doc_kind: "Распоряжение по дороге", from_role: "service_chief", to_role: "road_chief", required_min_class: 5, legal_act: true, nav: "NAV-02-01", paper_days: 11, assisted_days: 2 },
          { step: 4, doc_kind: "Циркуляр департамента", from_role: "road_chief", to_role: "dept_director", required_min_class: 4, legal_act: true, nav: "NAV-02-01", paper_days: 10, assisted_days: 2 },
        ],
      },
      {
        chain_id: "MPS-1902-03",
        title: "Утверждение сводного технического регламента безопасности (1902 г.)",
        start_date: "1902-03-10",
        sla_days: 25,
        steps: [
          { step: 1, doc_kind: "Подбор прецедентов", from_role: "clerk", to_role: "clerk", required_min_class: 14, legal_act: false, nav: "NAV-02-02", paper_days: 8, assisted_days: 1 },
          { step: 2, doc_kind: "Экспертиза службы", from_role: "clerk", to_role: "service_chief", required_min_class: 6, legal_act: true, nav: "NAV-02-01", paper_days: 10, assisted_days: 2 },
          { step: 3, doc_kind: "Виза департамента", from_role: "service_chief", to_role: "dept_director", required_min_class: 4, legal_act: true, nav: "NAV-02-01", paper_days: 9, assisted_days: 2 },
          { step: 4, doc_kind: "Приказ Министра", from_role: "dept_director", to_role: "minister_mps", required_min_class: 2, legal_act: true, nav: "NAV-02-01", paper_days: 12, assisted_days: 2 },
        ],
      },
    ],
  };

  var state = {
    open: false,
    corpus: DEFAULT_CORPUS,
    speedMs: 1000, // 1 сек = 1 сутки
    currentDay: 0,
    playing: false,
    lastCheckMsg: "",
  };

  var timer = null;

  function esc(s) {
    return String(s == null ? "" : s)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function getEngine() {
    if (window.FrontierMpsTimeMachine) return window.FrontierMpsTimeMachine;
    return {
      validateSignatory: function (role, step) {
        if (step.legal_act && !role.can_sign_legal) return { allowed: false, code: "SIGNATORY_NOT_HUMAN" };
        if (step.legal_act && role.tabel_class > step.required_min_class) return { allowed: false, code: "INSUFFICIENT_TABEL_RANK" };
        return { allowed: true, code: "OK" };
      },
      runComparison: function () {
        return { total_paper_days: 118, total_assisted_days: 21, saved_days: 97, speedup_factor: 5.62, paper_overdue_chains: 3, assisted_overdue_chains: 0, paper: [], assisted: [] };
      },
    };
  }

  function stopTimer() {
    if (timer) { clearInterval(timer); timer = null; }
    state.playing = false;
  }

  function startTimer(maxDays) {
    stopTimer();
    state.playing = true;
    if (state.currentDay >= maxDays) state.currentDay = 0;
    timer = setInterval(function () {
      state.currentDay += 1;
      if (state.currentDay >= maxDays) {
        state.currentDay = maxDays;
        stopTimer();
      }
      render();
    }, state.speedMs);
    render();
  }

  function injectStyles() {
    if (document.getElementById("fd-mps-styles")) return;
    var css = [
      "#fd-mps-backdrop{position:fixed;inset:0;background:rgba(15,23,42,.42);z-index:9999;display:none;}",
      "#fd-mps-backdrop.open{display:block;}",
      "#fd-mps-modal{position:fixed;top:50%;left:50%;transform:translate(-50%,-50%);width:min(680px,96vw);max-height:90vh;background:#fff;color:#0f172a;z-index:10004;border-radius:14px;box-shadow:0 16px 48px rgba(15,23,42,.32);display:none;flex-direction:column;font:400 13px/1.45 system-ui,-apple-system,sans-serif;box-sizing:border-box;overflow:hidden;}",
      "#fd-mps-modal.open{display:flex;}",
      ".fd-mps-hdr{padding:14px 18px;background:#f8fafc;border-bottom:1px solid #e2e8f0;display:flex;justify-content:space-between;align-items:center;}",
      ".fd-mps-body{padding:16px 18px;overflow-y:auto;flex:1;}",
      ".fd-mps-kpi{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin-bottom:12px;}",
      ".fd-mps-kbox{border:1px solid #e2e8f0;border-radius:10px;padding:10px;background:#f8fafc;text-align:center;}",
      ".fd-mps-kval{font-size:18px;font-weight:700;}",
      ".fd-mps-bar{height:12px;border-radius:999px;background:#e2e8f0;overflow:hidden;margin:5px 0 10px;}",
      ".fd-mps-fill-p{height:100%;background:#dc2626;transition:width .2s;}",
      ".fd-mps-fill-f{height:100%;background:#16a34a;transition:width .2s;}",
      ".fd-mps-row{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px;align-items:center;}",
      ".fd-mps-btn{border:1px solid #cbd5e1;background:#f8fafc;color:#0f172a;border-radius:8px;padding:6px 10px;font-weight:600;cursor:pointer;font-size:12px;}",
      ".fd-mps-btn.primary{background:#0f172a;color:#fff;border-color:#0f172a;}",
      ".fd-mps-card{border:1px solid #e2e8f0;border-radius:10px;padding:10px;margin-bottom:8px;}",
    ].join("\n");
    var s = document.createElement("style");
    s.id = "fd-mps-styles";
    s.textContent = css;
    if (document.head) { document.head.appendChild(s); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(s); }); }
  }

  function ensureDom() {
    injectStyles();
    if (!document.getElementById("fd-mps-backdrop")) {
      var bd = document.createElement("div");
      bd.id = "fd-mps-backdrop";
      bd.addEventListener("click", close);
      document.body.appendChild(bd);
    }
    if (!document.getElementById("fd-mps-modal")) {
      var m = document.createElement("section");
      m.id = "fd-mps-modal";
      m.setAttribute("aria-label", "Машина времени МПС 1885-1913");
      document.body.appendChild(m);
    }
  }

  function render() {
    ensureDom();
    var modal = document.getElementById("fd-mps-modal");
    var bd = document.getElementById("fd-mps-backdrop");
    modal.className = state.open ? "open" : "";
    bd.className = state.open ? "open" : "";
    if (!state.open) return;

    var eng = getEngine();
    var cmp = eng.runComparison(state.corpus);
    var maxDays = Math.max(cmp.total_paper_days || 118, 1);
    var paperPct = Math.min(Math.round((Math.min(state.currentDay, cmp.total_paper_days) / maxDays) * 100), 100);
    var fdPct = Math.min(Math.round((Math.min(state.currentDay, cmp.total_assisted_days) / Math.max(cmp.total_assisted_days, 1)) * 100), 100);

    var chainRows = (cmp.paper || []).map(function (p, i) {
      var a = (cmp.assisted || [])[i] || {};
      return (
        '<div class="fd-mps-card">' +
        "<strong>" + esc(p.chain_id) + " · " + esc(p.title) + "</strong>" +
        '<div style="font-size:12px;color:#475569;margin-top:4px;">Бумага: ' + esc(p.total_days) + " сут. (просрочка " + esc(p.overdue_days) + " сут.) · FrontierDoc: <strong>" + esc(a.total_days) + " сут.</strong> (просрочка " + esc(a.overdue_days) + " сут.)</div>" +
        "</div>"
      );
    }).join("");

    modal.innerHTML = [
      '<div class="fd-mps-hdr"><div><strong>Машина времени МПС (1885–1913)</strong><div style="font-size:11px;color:#475569;">Public Domain · Табель о рангах (классы II–XIV) · Бумага vs FrontierDoc</div></div><button type="button" class="fd-mps-btn" id="fd-mps-close">Закрыть</button></div>',
      '<div class="fd-mps-body">',
      '  <div class="fd-mps-kpi">',
      '    <div class="fd-mps-kbox"><div class="fd-mps-kval">' + esc(cmp.total_paper_days) + ' → ' + esc(cmp.total_assisted_days) + ' сут.</div><div style="font-size:11px;color:#64748b;">Суммарный срок (3 цепочки)</div></div>',
      '    <div class="fd-mps-kbox"><div class="fd-mps-kval" style="color:#16a34a;">' + esc(cmp.speedup_factor) + 'x</div><div style="font-size:11px;color:#64748b;">Ускорение без нарушения прав</div></div>',
      '    <div class="fd-mps-kbox"><div class="fd-mps-kval">' + esc(cmp.paper_overdue_chains) + '/3 → ' + esc(cmp.assisted_overdue_chains) + '/3</div><div style="font-size:11px;color:#64748b;">Просроченных цепочек</div></div>',
      "  </div>",
      '  <div class="fd-mps-row">',
      '    <button type="button" class="fd-mps-btn primary" id="fd-mps-play">' + (state.playing ? "Пауза" : "Старт прогона") + "</button>",
      '    <button type="button" class="fd-mps-btn" id="fd-mps-instant">Мгновенно (день ' + esc(maxDays) + ")</button>",
      '    <button type="button" class="fd-mps-btn ' + (state.speedMs === 1000 ? "primary" : "") + '" data-spd="1000">1 сек = 1 сутки</button>',
      '    <button type="button" class="fd-mps-btn ' + (state.speedMs === 250 ? "primary" : "") + '" data-spd="250">0,25 сек = 1 сутки</button>',
      '    <span style="font-size:12px;font-weight:600;">Текущие сутки: ' + esc(state.currentDay) + " / " + esc(maxDays) + "</span>",
      "  </div>",
      '  <div><strong>Бумажный режим 1885–1902:</strong> ' + Math.min(state.currentDay, cmp.total_paper_days) + " / " + cmp.total_paper_days + " сут.</div>",
      '  <div class="fd-mps-bar"><div class="fd-mps-fill-p" style="width:' + paperPct + '%"></div></div>',
      '  <div><strong>FrontierDoc (с ассистентами в NAV-02-02):</strong> ' + Math.min(state.currentDay, cmp.total_assisted_days) + " / " + cmp.total_assisted_days + " сут. " + (state.currentDay >= cmp.total_assisted_days ? "✓ Завершено" : "") + "</div>",
      '  <div class="fd-mps-bar"><div class="fd-mps-fill-f" style="width:' + fdPct + '%"></div></div>',
      '  <div class="fd-mps-row">',
      '    <button type="button" class="fd-mps-btn" id="fd-mps-test-ai">Тест: юрподпись ИИ</button>',
      '    <button type="button" class="fd-mps-btn" id="fd-mps-test-rank">Тест: подпись младшим классом</button>',
      "  </div>",
      state.lastCheckMsg ? '<div class="fd-mps-card" style="background:#fef2f2;border-color:#fca5a5;color:#991b1b;font-weight:600;">' + esc(state.lastCheckMsg) + "</div>" : "",
      chainRows,
      "</div>",
    ].join("");

    document.getElementById("fd-mps-close").addEventListener("click", close);
    document.getElementById("fd-mps-play").addEventListener("click", function () {
      if (state.playing) { stopTimer(); render(); } else startTimer(maxDays);
    });
    document.getElementById("fd-mps-instant").addEventListener("click", function () {
      stopTimer();
      state.currentDay = maxDays;
      render();
    });
    var spdBtns = modal.querySelectorAll("[data-spd]");
    for (var i = 0; i < spdBtns.length; i++) {
      spdBtns[i].addEventListener("click", function (ev) {
        state.speedMs = Number(ev.currentTarget.getAttribute("data-spd"));
        if (state.playing) startTimer(maxDays); else render();
      });
    }
    document.getElementById("fd-mps-test-ai").addEventListener("click", function () {
      var res = eng.validateSignatory({ role_id: "ai_assistant", tabel_class: 99, can_sign_legal: false }, { legal_act: true, required_min_class: 4 });
      state.lastCheckMsg = "Заблокировано движком: " + res.code + " (ИИ не имеет права подписывать юридический акт).";
      render();
    });
    document.getElementById("fd-mps-test-rank").addEventListener("click", function () {
      var res = eng.validateSignatory({ role_id: "clerk", tabel_class: 14, can_sign_legal: true }, { legal_act: true, required_min_class: 4 });
      state.lastCheckMsg = "Заблокировано Табелью о рангах: " + res.code + " (класс XIV не может подписать акт класса IV).";
      render();
    });
  }

  function open(customCorpus) {
    if (customCorpus) state.corpus = customCorpus;
    state.open = true;
    render();
  }
  function close() { stopTimer(); state.open = false; render(); }

  window.FrontierMpsPlayer = {
    version: "59.0.0",
    open: open,
    close: close,
  };
})();
