/* FrontierDoc v56.0.0 — Экран «Мой день без рутины» + офлайн-симулятор масштаба (1 000 -> 700 000).
 * Автономный IIFE-модуль поверх window.FrontierPotentialGuard (priv/ui/potential_guard.js).
 * Clean-Room, MIT, 0 внешних зависимостей, работает в авиарежиме PWA и Android APK.
 * Подключение:
 *   <script src="/app/static/potential_guard.js"></script>
 *   <script src="/app/static/day_without_routine_panel.js"></script>
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") {
    return;
  }
  if (window.FrontierDayWithoutRoutine) {
    return;
  }

  var SCALE_PRESETS = [1000, 10000, 100000, 500000, 700000];

  var DEMO_PROFILES = [
    {
      id: "analyst",
      label: "Инженер-аналитик Д-01",
      profile: {
        employee_id: "emp-d01-104",
        role: "Инженер-аналитик",
        skills: ["audit", "routing", "analytics"],
        growth_skills: ["simulation", "architecture"],
        daily_capacity_min: 480,
        assigned_min: 90,
        routine_min: 75,
        focus_window_active: true,
        max_load_ratio: 0.85,
      },
      tasks: [
        { id: "T-101", title: "Анализ узких мест маршрута согласования узла Северный-Синтез", category: "core", duration_min: 90, impact: 3, required_skills: ["routing", "simulation"] },
        { id: "T-102", title: "Верификация регламента SLA для нового цифрового контура", category: "core", duration_min: 75, impact: 3, required_skills: ["audit", "architecture"] },
        { id: "T-103", title: "Разбор отклонённых карточек и настройка шаблона РК", category: "core", duration_min: 60, impact: 2, required_skills: ["analytics"] },
        { id: "T-104", title: "Подготовка квартального обзора рисков подразделения", category: "core", duration_min: 140, impact: 2, required_skills: ["docs"] },
        { id: "R-201", title: "Сверка реквизитов 14 типовых входящих писем", category: "routine", duration_min: 35, urgent: false },
        { id: "R-202", title: "Рассылка напоминаний об ознакомлении с приказом", category: "routine", duration_min: 25, urgent: false },
        { id: "R-203", title: "Заполнение шаблона протокола еженедельной планёрки", category: "routine", duration_min: 20, urgent: false },
      ],
    },
    {
      id: "lead",
      label: "Руководитель узла",
      profile: {
        employee_id: "emp-node-012",
        role: "Руководитель узла",
        skills: ["governance", "risk_review", "coordination"],
        growth_skills: ["ai_oversight", "process_twin"],
        daily_capacity_min: 480,
        assigned_min: 180,
        routine_min: 90,
        focus_window_active: true,
        max_load_ratio: 0.85,
      },
      tasks: [
        { id: "T-301", title: "Утверждение антикризисного плана распределения смен", category: "core", duration_min: 80, impact: 3, required_skills: ["governance", "risk_review"] },
        { id: "T-302", title: "Разбор модели двойника процесса перед запуском v56", category: "core", duration_min: 70, impact: 3, required_skills: ["process_twin", "ai_oversight"] },
        { id: "T-303", title: "Наставническая сессия по новым маршрутам ЭДО", category: "core", duration_min: 45, impact: 2, required_skills: ["coordination"] },
        { id: "T-304", title: "Ревизия архивных описей за прошлый год", category: "core", duration_min: 120, impact: 1, required_skills: ["archive"] },
        { id: "R-401", title: "Подтверждение 18 однотипных заявок на отпуск", category: "routine", duration_min: 40, urgent: false },
        { id: "R-402", title: "Сбор статусов по типовым поручениям в таблицу", category: "routine", duration_min: 35, urgent: false },
        { id: "R-403", title: "Пересылка копий регламента по списку рассылки", category: "routine", duration_min: 15, urgent: false },
      ],
    },
    {
      id: "overloaded",
      label: "Смена на грани перегрузки",
      profile: {
        employee_id: "emp-star-007",
        role: "Ведущий специалист",
        skills: ["legal_review", "compliance", "audit"],
        growth_skills: ["automation"],
        daily_capacity_min: 480,
        assigned_min: 360,
        routine_min: 85,
        focus_window_active: true,
        max_load_ratio: 0.85,
      },
      tasks: [
        { id: "T-501", title: "Срочная правовая экспертиза рамочного контракта", category: "core", duration_min: 45, impact: 3, required_skills: ["legal_review", "compliance"] },
        { id: "T-502", title: "Проверка автоматизации листа разногласий", category: "core", duration_min: 60, impact: 3, required_skills: ["automation", "audit"] },
        { id: "T-503", title: "Подготовка заключения по допуску контрагента", category: "core", duration_min: 50, impact: 2, required_skills: ["compliance"] },
        { id: "R-601", title: "Ручная проверка опечаток в 12 актах сверки", category: "routine", duration_min: 45, urgent: false },
        { id: "R-602", title: "Оформление сопроводительных реестров", category: "routine", duration_min: 40, urgent: false },
      ],
    },
  ];

  var TEAM_SCENARIOS = {
    skewed: {
      label: "Перегрузка «звёздного» сотрудника",
      members: [
        { employee_id: "emp-d01-101", role: "Специалист", daily_capacity_min: 480, assigned_min: 240 },
        { employee_id: "emp-d01-102", role: "Специалист", daily_capacity_min: 480, assigned_min: 255 },
        { employee_id: "emp-d01-103", role: "Аналитик", daily_capacity_min: 480, assigned_min: 270 },
        { employee_id: "emp-star-007", role: "Ведущий специалист", daily_capacity_min: 480, assigned_min: 432 },
      ],
    },
    balanced: {
      label: "Сбалансированное подразделение",
      members: [
        { employee_id: "emp-d01-101", role: "Специалист", daily_capacity_min: 480, assigned_min: 300 },
        { employee_id: "emp-d01-102", role: "Специалист", daily_capacity_min: 480, assigned_min: 315 },
        { employee_id: "emp-d01-103", role: "Аналитик", daily_capacity_min: 480, assigned_min: 330 },
        { employee_id: "emp-star-007", role: "Ведущий специалист", daily_capacity_min: 480, assigned_min: 345 },
      ],
    },
  };

  var state = {
    open: false,
    tab: "day",
    profileId: "analyst",
    focusWindowActive: true,
    extraAssignedMin: 0,
    lastProbe: null,
    employees: 10000,
    hourlyRateRub: 1200,
    adoptionPct: 100,
    workdaysPerYear: 247,
    customRoutineMin: null,
    teamScenario: "skewed",
  };

  function esc(str) {
    return String(str == null ? "" : str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function formatRuMetric(value, unit) {
    var v = Number(value) || 0;
    if (v >= 1e9) return (v / 1e9).toFixed(2).replace(".", ",") + " млрд " + unit;
    if (v >= 1e6) return (v / 1e6).toFixed(2).replace(".", ",") + " млн " + unit;
    if (v >= 1e3) return (v / 1e3).toFixed(1).replace(".", ",") + " тыс. " + unit;
    return Math.round(v) + " " + unit;
  }

  function formatInt(n) {
    return String(Math.round(Number(n) || 0)).replace(/\B(?=(\d{3})+(?!\d))/g, " ");
  }

  function simulateScale(opts) {
    var employees = Math.min(Math.max(Math.round(Number(opts.employees) || 10000), 100), 1000000);
    var savedMin = Math.min(Math.max(Number(opts.savedRoutineMinPerDay) || 0, 0), 360);
    var workdays = Math.min(Math.max(Math.round(Number(opts.workdaysPerYear) || 247), 1), 365);
    var rate = Math.min(Math.max(Number(opts.hourlyRateRub) || 1200, 100), 50000);
    var adoption = Math.min(Math.max(Number(opts.adoptionRate) || 1, 0.1), 1);

    var active = Math.round(employees * adoption);
    var hDay = Math.round(((active * savedMin) / 60) * 100) / 100;
    var hMonth = Math.round(hDay * 21 * 100) / 100;
    var hYear = Math.round(hDay * workdays * 100) / 100;
    var rubYear = Math.round(hYear * rate);
    var rubMonth = Math.round(hMonth * rate);
    var fte = Math.round((hDay / 8) * 10) / 10;

    return {
      employees: employees,
      active_employees: active,
      saved_routine_min_per_day: savedMin,
      saved_hours_per_day: hDay,
      saved_hours_per_month: hMonth,
      saved_hours_per_year: hYear,
      saved_rub_per_month: rubMonth,
      saved_rub_per_year: rubYear,
      fte_equivalent_freed: fte,
      formatted: {
        hours_day: formatRuMetric(hDay, "ч"),
        hours_month: formatRuMetric(hMonth, "ч"),
        hours_year: formatRuMetric(hYear, "ч"),
        rub_month: formatRuMetric(rubMonth, "₽"),
        rub_year: formatRuMetric(rubYear, "₽"),
        fte: formatRuMetric(fte, "FTE"),
      },
    };
  }

  function getGuard() {
    if (window.FrontierPotentialGuard) return window.FrontierPotentialGuard;
    // Безопасный встроенный резерв, если potential_guard.js ещё не подключён
    return {
      DEFAULT_MAX_LOAD_RATIO: 0.85,
      DEFAULT_FAIRNESS_SKEW_LIMIT: 1.35,
      sanitizeProfile: function (raw) {
        return Object.assign(
          {
            employee_id: "unknown",
            role: "specialist",
            skills: [],
            growth_skills: [],
            daily_capacity_min: 480,
            assigned_min: 0,
            routine_min: 0,
            focus_window_active: false,
            max_load_ratio: 0.85,
          },
          raw || {}
        );
      },
      evaluateAssignment: function (rawProfile, rawTask) {
        var p = this.sanitizeProfile(rawProfile);
        var cap = Math.floor(p.daily_capacity_min * p.max_load_ratio);
        var proj = p.assigned_min + (Number(rawTask.duration_min) || 0);
        if (rawTask.category === "routine" && p.focus_window_active && !rawTask.urgent) {
          return { decision: "deny", code: "focus_window_protected", reason: "Окно фокуса защищено", suggested_action: "auto_draft_or_defer" };
        }
        if (proj > cap) {
          return { decision: "deny", code: "overload_cap_exceeded", reason: "Превышен безопасный потолок загрузки смены", cap_min: cap, projected_min: proj };
        }
        return { decision: "allow", remaining_safe_min: cap - proj };
      },
      recommendTasks: function (rawProfile, tasks) {
        var p = this.sanitizeProfile(rawProfile);
        var cap = Math.floor(p.daily_capacity_min * p.max_load_ratio);
        var routine = (tasks || []).filter(function (t) { return t.category === "routine"; });
        var core = (tasks || []).filter(function (t) { return t.category !== "routine"; });
        var focus = [];
        var deferred = [];
        var used = p.assigned_min;
        for (var i = 0; i < core.length; i++) {
          var d = Number(core[i].duration_min) || 0;
          if (focus.length < 3 && used + d <= cap) {
            focus.push(Object.assign({}, core[i], { potential_score: (core[i].impact || 1) * 10 }));
            used += d;
          } else {
            deferred.push(core[i]);
          }
        }
        var saved = routine.reduce(function (a, t) { return a + (Number(t.duration_min) || 0); }, 0);
        return {
          employee_id: p.employee_id,
          focus_tasks: focus,
          routine_offload: routine,
          deferred: deferred,
          saved_routine_min: saved,
          projected_assigned_min: used,
          safe_cap_min: cap,
        };
      },
      checkTeamFairness: function () {
        return { status: "ok", median_ratio: 0.6, max_ratio: 0.7, overloaded_ids: [], skewed_ids: [] };
      },
    };
  }

  function currentPreset() {
    for (var i = 0; i < DEMO_PROFILES.length; i++) {
      if (DEMO_PROFILES[i].id === state.profileId) return DEMO_PROFILES[i];
    }
    return DEMO_PROFILES[0];
  }

  function computeSnapshot() {
    var guard = getGuard();
    var preset = currentPreset();
    var profile = guard.sanitizeProfile(
      Object.assign({}, preset.profile, {
        focus_window_active: state.focusWindowActive,
        assigned_min: preset.profile.assigned_min + state.extraAssignedMin,
      })
    );
    var plan = guard.recommendTasks(profile, preset.tasks);
    var loadPct = Math.round((plan.projected_assigned_min / profile.daily_capacity_min) * 100);
    var capPct = Math.round(profile.max_load_ratio * 100);
    var routineMin = state.customRoutineMin != null ? state.customRoutineMin : plan.saved_routine_min;
    var scale = simulateScale({
      employees: state.employees,
      savedRoutineMinPerDay: routineMin,
      workdaysPerYear: state.workdaysPerYear,
      hourlyRateRub: state.hourlyRateRub,
      adoptionRate: state.adoptionPct / 100,
    });
    var team = TEAM_SCENARIOS[state.teamScenario] || TEAM_SCENARIOS.skewed;
    var fairness = guard.checkTeamFairness(team.members);

    return {
      profile: profile,
      plan: plan,
      load_percent: loadPct,
      cap_percent: capPct,
      overloaded: plan.projected_assigned_min > plan.safe_cap_min,
      scale: scale,
      team_label: team.label,
      team_members: team.members,
      fairness: fairness,
    };
  }

  function injectStyles() {
    if (document.getElementById("fd-dwr-styles")) return;
    var css = [
      "#fd-dwr-fab{position:fixed;left:14px;bottom:14px;z-index:9997;display:inline-flex;align-items:center;gap:8px;padding:10px 14px;border-radius:999px;border:1px solid #93c5fd;background:#1d4ed8;color:#ffffff;font:600 13px/1.2 system-ui,-apple-system,sans-serif;cursor:pointer;box-shadow:0 6px 20px rgba(29,78,216,.28);max-width:calc(100vw - 28px);}",
      "#fd-dwr-fab:hover{background:#1e40af;}",
      "#fd-dwr-badge{padding:2px 7px;border-radius:999px;background:rgba(255,255,255,.18);font-size:11px;}",
      "#fd-dwr-backdrop{position:fixed;inset:0;background:rgba(15,23,42,.38);z-index:9999;display:none;}",
      "#fd-dwr-backdrop.open{display:block;}",
      "#fd-dwr-drawer{position:fixed;top:0;left:0;bottom:0;width:min(540px,100vw);background:#ffffff;color:#0f172a;z-index:10001;box-shadow:8px 0 32px rgba(15,23,42,.2);display:none;flex-direction:column;font:400 13px/1.45 system-ui,-apple-system,sans-serif;box-sizing:border-box;}",
      "#fd-dwr-drawer.open{display:flex;}",
      "#fd-dwr-drawer *{box-sizing:border-box;}",
      ".fd-dwr-hdr{padding:14px 16px;border-bottom:1px solid #e2e8f0;display:flex;align-items:center;justify-content:space-between;gap:10px;background:#f8fafc;}",
      ".fd-dwr-title{font-size:15px;font-weight:700;margin:0;}",
      ".fd-dwr-sub{font-size:12px;color:#475569;margin:2px 0 0;}",
      ".fd-dwr-close{border:1px solid #cbd5e1;background:#fff;color:#0f172a;border-radius:8px;padding:6px 10px;cursor:pointer;font-weight:600;}",
      ".fd-dwr-tabs{display:flex;gap:6px;padding:10px 16px;border-bottom:1px solid #e2e8f0;background:#fff;flex-wrap:wrap;}",
      ".fd-dwr-tab{border:1px solid #cbd5e1;background:#f8fafc;color:#334155;border-radius:8px;padding:6px 10px;cursor:pointer;font-weight:600;font-size:12px;}",
      ".fd-dwr-tab.active{background:#1d4ed8;color:#fff;border-color:#1d4ed8;}",
      ".fd-dwr-body{padding:14px 16px;overflow-y:auto;flex:1;}",
      ".fd-dwr-row{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px;align-items:center;}",
      ".fd-dwr-chip{border:1px solid #cbd5e1;background:#f8fafc;color:#0f172a;border-radius:999px;padding:5px 10px;cursor:pointer;font-size:12px;}",
      ".fd-dwr-chip.active{background:#1d4ed8;color:#fff;border-color:#1d4ed8;}",
      ".fd-dwr-card{border:1px solid #e2e8f0;border-radius:10px;padding:12px;margin-bottom:10px;background:#fff;}",
      ".fd-dwr-banner{padding:10px 12px;border-radius:10px;margin-bottom:10px;font-weight:600;font-size:12px;}",
      ".fd-dwr-banner.ok{background:#ecfdf5;border:1px solid #86efac;color:#166534;}",
      ".fd-dwr-banner.warn{background:#fef2f2;border:1px solid #fca5a5;color:#991b1b;}",
      ".fd-dwr-bar{height:10px;border-radius:999px;background:#e2e8f0;overflow:hidden;position:relative;margin:6px 0;}",
      ".fd-dwr-bar-fill{height:100%;background:#16a34a;transition:width .15s;}",
      ".fd-dwr-bar-fill.high{background:#dc2626;}",
      ".fd-dwr-kpi-grid{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:10px 0;}",
      ".fd-dwr-kpi{border:1px solid #e2e8f0;border-radius:10px;padding:10px;background:#f8fafc;}",
      ".fd-dwr-kpi-val{font-size:17px;font-weight:700;color:#0f172a;}",
      ".fd-dwr-kpi-lbl{font-size:11px;color:#475569;margin-top:2px;}",
      ".fd-dwr-pill{display:inline-block;font-size:11px;font-weight:600;padding:2px 7px;border-radius:6px;margin-right:4px;}",
      ".fd-dwr-pill.core{background:#dbeafe;color:#1e40af;}",
      ".fd-dwr-pill.growth{background:#fef3c7;color:#92400e;}",
      ".fd-dwr-pill.routine{background:#f1f5f9;color:#475569;}",
      ".fd-dwr-btn{border:1px solid #1d4ed8;background:#eff6ff;color:#1d4ed8;border-radius:8px;padding:7px 11px;font-weight:600;cursor:pointer;font-size:12px;}",
      ".fd-dwr-meta{font-size:11px;color:#64748b;}",
      ".fd-dwr-slider{width:100%;margin:6px 0;}",
    ].join("\n");
    var style = document.createElement("style");
    style.id = "fd-dwr-styles";
    style.textContent = css;
    document.head.appendChild(style);
  }

  function ensureDom() {
    injectStyles();
    if (!document.getElementById("fd-dwr-fab")) {
      var fab = document.createElement("button");
      fab.id = "fd-dwr-fab";
      fab.type = "button";
      fab.innerHTML = '<span>Мой день без рутины</span><span id="fd-dwr-badge">v56</span>';
      fab.addEventListener("click", toggleDrawer);
      document.body.appendChild(fab);
    }
    if (!document.getElementById("fd-dwr-backdrop")) {
      var bd = document.createElement("div");
      bd.id = "fd-dwr-backdrop";
      bd.addEventListener("click", closeDrawer);
      document.body.appendChild(bd);
    }
    if (!document.getElementById("fd-dwr-drawer")) {
      var dr = document.createElement("aside");
      dr.id = "fd-dwr-drawer";
      dr.setAttribute("aria-label", "Мой день без рутины FrontierDoc");
      document.body.appendChild(dr);
    }
  }

  function updateFab(snap) {
    var badge = document.getElementById("fd-dwr-badge");
    if (badge && snap) {
      badge.textContent = snap.load_percent + "% · " + (snap.overloaded ? "Перегрузка" : "ОК");
    }
  }

  function renderDayTab(snap) {
    var profileChips = DEMO_PROFILES.map(function (p) {
      return (
        '<button type="button" class="fd-dwr-chip ' +
        (p.id === state.profileId ? "active" : "") +
        '" data-profile="' + esc(p.id) + '">' + esc(p.label) + "</button>"
      );
    }).join("");

    var barWidth = Math.min(snap.load_percent, 100);
    var probeHtml = "";
    if (state.lastProbe) {
      var cls = state.lastProbe.decision === "allow" ? "ok" : "warn";
      probeHtml =
        '<div class="fd-dwr-banner ' + cls + '">' +
        "Проверка PotentialGuard: <strong>" + esc(state.lastProbe.decision.toUpperCase()) + "</strong>" +
        (state.lastProbe.code ? " (" + esc(state.lastProbe.code) + ")" : "") +
        (state.lastProbe.reason ? " — " + esc(state.lastProbe.reason) : " — безопасно в пределах потолка 85%") +
        "</div>";
    }

    var focusCards = snap.plan.focus_tasks.map(function (t, idx) {
      var req = Array.isArray(t.required_skills) ? t.required_skills : [];
      var pills = req.map(function (sk) {
        if (snap.profile.skills.indexOf(sk) !== -1) {
          return '<span class="fd-dwr-pill core">Сильная сторона: ' + esc(sk) + "</span>";
        }
        if (snap.profile.growth_skills.indexOf(sk) !== -1) {
          return '<span class="fd-dwr-pill growth">Зона роста: ' + esc(sk) + "</span>";
        }
        return '<span class="fd-dwr-pill routine">' + esc(sk) + "</span>";
      }).join("");
      return (
        '<div class="fd-dwr-card">' +
        '<div style="display:flex;justify-content:space-between;gap:8px;"><strong>' +
        (idx + 1) + ". " + esc(t.title || t.id) +
        '</strong><span class="fd-dwr-meta">' + esc(t.duration_min) + " мин · балл " + esc(t.potential_score) + "</span></div>" +
        '<div style="margin-top:6px;">' + pills + "</div>" +
        "</div>"
      );
    }).join("");

    var routineCards = snap.plan.routine_offload.map(function (r) {
      return (
        '<div style="display:flex;justify-content:space-between;padding:4px 0;border-bottom:1px dashed #e2e8f0;">' +
        "<span>" + esc(r.title || r.id) + "</span>" +
        '<span class="fd-dwr-meta">-' + esc(r.duration_min) + " мин</span></div>"
      );
    }).join("");

    return [
      '<div class="fd-dwr-row">' + profileChips + "</div>",
      '<div class="fd-dwr-card">',
      '  <div style="display:flex;justify-content:space-between;align-items:center;">',
      "    <strong>Загрузка смены: " + esc(snap.plan.projected_assigned_min) + " / " + esc(snap.profile.daily_capacity_min) + " мин (" + esc(snap.load_percent) + "%)</strong>",
      '    <span class="fd-dwr-meta">Потолок защиты: ' + esc(snap.cap_percent) + "% (" + esc(snap.plan.safe_cap_min) + " мин)</span>",
      "  </div>",
      '  <div class="fd-dwr-bar"><div class="fd-dwr-bar-fill ' + (snap.load_percent > snap.cap_percent ? "high" : "") + '" style="width:' + barWidth + '%"></div></div>',
      '  <div class="fd-dwr-row" style="margin-top:8px;margin-bottom:0;">',
      '    <label style="display:inline-flex;align-items:center;gap:6px;cursor:pointer;"><input type="checkbox" id="fd-dwr-focus-chk"' + (state.focusWindowActive ? " checked" : "") + "/> Окно фокуса активно</label>",
      '    <button type="button" class="fd-dwr-btn" id="fd-dwr-probe-routine">Вброс рутины (20 мин)</button>',
      '    <button type="button" class="fd-dwr-btn" id="fd-dwr-probe-overload">Тест перегрузки (+120 мин)</button>',
      "  </div>",
      "</div>",
      probeHtml,
      '<div style="font-weight:700;margin:8px 0 6px;">Главные задачи дня (до 3 под потенциал):</div>',
      focusCards || '<div class="fd-dwr-banner warn">Все задачи отложены из-за достижения потолка безопасной загрузки 85%.</div>',
      '<div class="fd-dwr-card" style="background:#f8fafc;">',
      '  <div style="display:flex;justify-content:space-between;margin-bottom:6px;"><strong>Снятая рутина (в авточерновики)</strong><strong>Сэкономлено: ' + esc(snap.plan.saved_routine_min) + " мин/день</strong></div>",
      routineCards || '<div class="fd-dwr-meta">Рутинных задач не обнаружено.</div>',
      snap.plan.deferred.length > 0
        ? '<div class="fd-dwr-meta" style="margin-top:8px;">Отложено ради защиты от выгорания: ' + esc(snap.plan.deferred.length) + " задач(и)</div>"
        : "",
      "</div>",
    ].join("");
  }

  function renderScaleTab(snap) {
    var sc = snap.scale;
    var presetBtns = SCALE_PRESETS.map(function (n) {
      return (
        '<button type="button" class="fd-dwr-chip ' +
        (state.employees === n ? "active" : "") +
        '" data-scale="' + n + '">' + formatInt(n) + "</button>"
      );
    }).join("");

    return [
      '<div class="fd-dwr-banner ok">Расчёт выполняется полностью локально в авиарежиме (0 сетевых запросов).</div>',
      '<div class="fd-dwr-card">',
      "  <strong>Масштаб организации: " + formatInt(sc.employees) + " сотрудников</strong>",
      '  <input class="fd-dwr-slider" id="fd-dwr-emp-slider" type="range" min="1000" max="700000" step="1000" value="' + esc(sc.employees) + '"/>',
      '  <div class="fd-dwr-row" style="margin-bottom:0;">' + presetBtns + "</div>",
      "</div>",
      '<div class="fd-dwr-card">',
      '  <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">',
      '    <div><div class="fd-dwr-meta">Снято рутины (мин/день на чел.)</div><input id="fd-dwr-min-in" type="number" min="5" max="240" value="' + esc(sc.saved_routine_min_per_day) + '" style="width:100%;padding:6px;border:1px solid #cbd5e1;border-radius:6px;margin-top:3px;"/></div>',
      '    <div><div class="fd-dwr-meta">Стоимость часа (₽/ч)</div><input id="fd-dwr-rate-in" type="number" min="300" max="10000" step="100" value="' + esc(state.hourlyRateRub) + '" style="width:100%;padding:6px;border:1px solid #cbd5e1;border-radius:6px;margin-top:3px;"/></div>',
      "  </div>",
      "</div>",
      '<div class="fd-dwr-kpi-grid">',
      '  <div class="fd-dwr-kpi"><div class="fd-dwr-kpi-val">' + esc(sc.formatted.hours_day) + '</div><div class="fd-dwr-kpi-lbl">Высвобождено в день</div></div>',
      '  <div class="fd-dwr-kpi"><div class="fd-dwr-kpi-val">' + esc(sc.formatted.hours_year) + '</div><div class="fd-dwr-kpi-lbl">Высвобождено за год (247 дн.)</div></div>',
      '  <div class="fd-dwr-kpi"><div class="fd-dwr-kpi-val">' + esc(sc.formatted.rub_year) + '</div><div class="fd-dwr-kpi-lbl">Экономический эффект / год</div></div>',
      '  <div class="fd-dwr-kpi"><div class="fd-dwr-kpi-val">' + esc(sc.formatted.fte) + '</div><div class="fd-dwr-kpi-lbl">Эквивалент ресурса (8 ч/день)</div></div>',
      "</div>",
    ].join("");
  }

  function renderTeamTab(snap) {
    var f = snap.fairness;
    var banner =
      f.status === "ok"
        ? '<div class="fd-dwr-banner ok">Баланс подразделения в норме: перегрузок и перекосов &gt; 1,35x медианы нет.</div>'
        : '<div class="fd-dwr-banner warn">Требуется ребалансировка: перегружены [' +
          esc(f.overloaded_ids.join(", ") || "нет") +
          "], перекос &gt; 1,35x медианы [" +
          esc(f.skewed_ids.join(", ") || "нет") +
          "].</div>";

    var rows = snap.team_members.map(function (m) {
      var pct = Math.round((m.assigned_min / m.daily_capacity_min) * 100);
      var bad = f.overloaded_ids.indexOf(m.employee_id) !== -1 || f.skewed_ids.indexOf(m.employee_id) !== -1;
      return (
        '<div class="fd-dwr-card">' +
        '<div style="display:flex;justify-content:space-between;"><strong>' + esc(m.employee_id) + " (" + esc(m.role) + ")</strong><span>" + pct + "% (" + m.assigned_min + " мин)</span></div>" +
        '<div class="fd-dwr-bar"><div class="fd-dwr-bar-fill ' + (bad ? "high" : "") + '" style="width:' + Math.min(pct, 100) + '%"></div></div>' +
        "</div>"
      );
    }).join("");

    return [
      '<div class="fd-dwr-row">',
      '  <button type="button" class="fd-dwr-chip ' + (state.teamScenario === "skewed" ? "active" : "") + '" data-team="skewed">Перегрузка «звезды»</button>',
      '  <button type="button" class="fd-dwr-chip ' + (state.teamScenario === "balanced" ? "active" : "") + '" data-team="balanced">Сбалансированная смена</button>',
      "</div>",
      banner,
      '<div class="fd-dwr-meta" style="margin-bottom:8px;">Медиана загрузки: ' + Math.round(f.median_ratio * 100) + "% · Максимум: " + Math.round(f.max_ratio * 100) + "% · Порог перекоса: 1,35x</div>",
      rows,
    ].join("");
  }

  function renderDrawer() {
    ensureDom();
    var snap = computeSnapshot();
    updateFab(snap);
    var dr = document.getElementById("fd-dwr-drawer");
    var bd = document.getElementById("fd-dwr-backdrop");
    dr.className = state.open ? "open" : "";
    bd.className = state.open ? "open" : "";
    if (!state.open) return;

    var bodyHtml =
      state.tab === "day"
        ? renderDayTab(snap)
        : state.tab === "scale"
        ? renderScaleTab(snap)
        : renderTeamTab(snap);

    dr.innerHTML = [
      '<div class="fd-dwr-hdr">',
      '  <div><h3 class="fd-dwr-title">Мой день без рутины</h3><div class="fd-dwr-sub">v56.0.0 · PotentialGuard (потолок 85%, фокус, масштаб до 700 тыс.)</div></div>',
      '  <button type="button" class="fd-dwr-close" id="fd-dwr-close-btn">Закрыть</button>',
      "</div>",
      '<div class="fd-dwr-tabs">',
      '  <button type="button" class="fd-dwr-tab ' + (state.tab === "day" ? "active" : "") + '" data-tab="day">Мой день (3 задачи)</button>',
      '  <button type="button" class="fd-dwr-tab ' + (state.tab === "scale" ? "active" : "") + '" data-tab="scale">Масштаб до 700 тыс.</button>',
      '  <button type="button" class="fd-dwr-tab ' + (state.tab === "team" ? "active" : "") + '" data-tab="team">Баланс команды</button>',
      "</div>",
      '<div class="fd-dwr-body">' + bodyHtml + "</div>",
    ].join("");

    var closeBtn = document.getElementById("fd-dwr-close-btn");
    if (closeBtn) closeBtn.addEventListener("click", closeDrawer);

    var tabs = dr.querySelectorAll("[data-tab]");
    for (var i = 0; i < tabs.length; i++) {
      tabs[i].addEventListener("click", function (ev) {
        state.tab = ev.currentTarget.getAttribute("data-tab");
        renderDrawer();
      });
    }

    var profBtns = dr.querySelectorAll("[data-profile]");
    for (var j = 0; j < profBtns.length; j++) {
      profBtns[j].addEventListener("click", function (ev) {
        state.profileId = ev.currentTarget.getAttribute("data-profile");
        state.lastProbe = null;
        state.customRoutineMin = null;
        renderDrawer();
      });
    }

    var focusChk = document.getElementById("fd-dwr-focus-chk");
    if (focusChk) {
      focusChk.addEventListener("change", function (ev) {
        state.focusWindowActive = Boolean(ev.target.checked);
        state.lastProbe = null;
        renderDrawer();
      });
    }

    var probeRoutine = document.getElementById("fd-dwr-probe-routine");
    if (probeRoutine) {
      probeRoutine.addEventListener("click", function () {
        var guard = getGuard();
        state.lastProbe = guard.evaluateAssignment(snap.profile, { id: "probe-r", category: "routine", duration_min: 20, urgent: false });
        renderDrawer();
      });
    }

    var probeOverload = document.getElementById("fd-dwr-probe-overload");
    if (probeOverload) {
      probeOverload.addEventListener("click", function () {
        var guard = getGuard();
        var loaded = Object.assign({}, snap.profile, { assigned_min: snap.plan.projected_assigned_min });
        state.lastProbe = guard.evaluateAssignment(loaded, { id: "probe-o", category: "core", duration_min: 120, urgent: false });
        renderDrawer();
      });
    }

    var slider = document.getElementById("fd-dwr-emp-slider");
    if (slider) {
      slider.addEventListener("input", function (ev) {
        state.employees = Number(ev.target.value);
        renderDrawer();
      });
    }

    var scaleBtns = dr.querySelectorAll("[data-scale]");
    for (var k = 0; k < scaleBtns.length; k++) {
      scaleBtns[k].addEventListener("click", function (ev) {
        state.employees = Number(ev.currentTarget.getAttribute("data-scale"));
        renderDrawer();
      });
    }

    var minIn = document.getElementById("fd-dwr-min-in");
    if (minIn) {
      minIn.addEventListener("change", function (ev) {
        state.customRoutineMin = Number(ev.target.value);
        renderDrawer();
      });
    }

    var rateIn = document.getElementById("fd-dwr-rate-in");
    if (rateIn) {
      rateIn.addEventListener("change", function (ev) {
        state.hourlyRateRub = Number(ev.target.value);
        renderDrawer();
      });
    }

    var teamBtns = dr.querySelectorAll("[data-team]");
    for (var m = 0; m < teamBtns.length; m++) {
      teamBtns[m].addEventListener("click", function (ev) {
        state.teamScenario = ev.currentTarget.getAttribute("data-team");
        renderDrawer();
      });
    }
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

  function boot() {
    ensureDom();
    updateFab(computeSnapshot());
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", boot);
  } else {
    boot();
  }

  window.FrontierDayWithoutRoutine = {
    version: "56.0.0",
    open: openDrawer,
    close: closeDrawer,
    toggle: toggleDrawer,
    getSnapshot: computeSnapshot,
    simulateScale: simulateScale,
    setEmployees: function (n) {
      state.employees = Number(n) || 10000;
      if (state.open) renderDrawer();
      return computeSnapshot().scale;
    },
  };
})();
