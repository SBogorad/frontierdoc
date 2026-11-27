/* FrontierDoc v55 — автономный конструктор маршрутов (без сети).
   Все шесть исторических моделей встроены: APK и PWA работают офлайн. */
(function () {
  const ROUTES = [{"id":"basic-fixed","title":"Указ по Генеральному регламенту 1720 г. (линейный маршрут)","explanation":"Базовый маршрут согласования: подьячий готовит проект указа, секретарь коллегии сверяет его с регламентом. Срок равен сумме длительностей этапов.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Внесение проекта","x":40,"y":120},{"id":"prepare","type":"task","name":"Подготовка указа","durationMs":3000,"resourceRole":"Подьячий","costPerHour":1200,"resourceCapacity":1,"x":180,"y":120},{"id":"review","type":"task","name":"Сверка по регламенту","durationMs":5000,"resourceRole":"Секретарь коллегии","costPerHour":2400,"resourceCapacity":1,"x":410,"y":120},{"id":"end","type":"endEvent","name":"Указ подписан","x":640,"y":120}],"flows":[{"id":"f1","sourceId":"start","targetId":"prepare"},{"id":"f2","sourceId":"prepare","targetId":"review"},{"id":"f3","sourceId":"review","targetId":"end"}]}},{"id":"parallel-queue","title":"Параллельная ревизия Берг-коллегии (очередь у одного секретаря)","explanation":"После параллельного ветвления две проверки (сметы и чертежа) поступают одному секретарю коллегии. При штате 1 человек вторая задача ждёт освобождения исполнителя.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Поступила смета","x":40,"y":160},{"id":"split","type":"andGateway","name":"Параллельно","x":160,"y":160},{"id":"left","type":"task","name":"Проверка казённой сметы","durationMs":4000,"resourceRole":"Секретарь коллегии","costPerHour":2200,"resourceCapacity":1,"x":300,"y":75},{"id":"right","type":"task","name":"Сверка рудного чертежа","durationMs":3000,"resourceRole":"Секретарь коллегии","costPerHour":2200,"resourceCapacity":1,"x":300,"y":245},{"id":"join","type":"andGateway","name":"Сбор виз","x":510,"y":160},{"id":"end","type":"endEvent","name":"Утверждено","x":640,"y":160}],"flows":[{"id":"f1","sourceId":"start","targetId":"split"},{"id":"f2","sourceId":"split","targetId":"left"},{"id":"f3","sourceId":"split","targetId":"right"},{"id":"f4","sourceId":"left","targetId":"join"},{"id":"f5","sourceId":"right","targetId":"join"},{"id":"f6","sourceId":"join","targetId":"end"}]}},{"id":"batch-workload","title":"Поток губернских донесений (нагрузка на канцелярию)","explanation":"Пять губернских донесений приходят одновременно одному регистратору. Увеличение штата исполнителей с 1 до 2 сразу снижает время ожидания в очереди.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Почта из губерний","x":40,"y":120},{"id":"task","type":"task","name":"Регистрация и опись","durationMs":3000,"resourceRole":"Регистратор","costPerHour":1500,"resourceCapacity":1,"x":220,"y":120},{"id":"end","type":"endEvent","name":"Внесено в реестр","x":480,"y":120}],"flows":[{"id":"f1","sourceId":"start","targetId":"task"},{"id":"f2","sourceId":"task","targetId":"end"}],"simulationInstances":5,"arrivalIntervalMs":0}},{"id":"priority-queue","title":"Приоритет именного указа над обычной перепиской","explanation":"Два документа одновременно поступают в Адмиралтейств-коллегию к одному исполнителю. Именной указ (приоритет 10) берётся в работу раньше обычного рапорта (приоритет 1).","model":{"nodes":[{"id":"start","type":"startEvent","name":"Входящая почта","x":40,"y":160},{"id":"split","type":"andGateway","name":"Параллельно","x":160,"y":160},{"id":"low","type":"task","name":"Обычный рапорт","durationMs":3000,"priority":1,"resourceRole":"Советник коллегии","costPerHour":2600,"resourceCapacity":1,"x":300,"y":75},{"id":"high","type":"task","name":"Именной указ","durationMs":3000,"priority":10,"resourceRole":"Советник коллегии","costPerHour":2600,"resourceCapacity":1,"x":300,"y":245},{"id":"join","type":"andGateway","name":"Сводка дня","x":510,"y":160},{"id":"end","type":"endEvent","name":"Исполнено","x":640,"y":160}],"flows":[{"id":"f1","sourceId":"start","targetId":"split"},{"id":"f2","sourceId":"split","targetId":"low"},{"id":"f3","sourceId":"split","targetId":"high"},{"id":"f4","sourceId":"low","targetId":"join"},{"id":"f5","sourceId":"high","targetId":"join"},{"id":"f6","sourceId":"join","targetId":"end"}]}},{"id":"fifo-vs-priority","title":"Очередь «по порядку» против «по приоритету» (Сенат)","explanation":"Два потока бумаг — обычные ведомости (приоритет 1) и срочные депеши (приоритет 10) — конкурируют за одного обер-секретаря. Переключайте политику очереди, чтобы сравнить ожидание срочных бумаг.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Приёмная Сената","x":40,"y":140},{"id":"task","type":"task","name":"Доклад и визирование","durationMs":1500,"resourceRole":"Обер-секретарь","costPerHour":3200,"resourceCapacity":1,"x":230,"y":140},{"id":"end","type":"endEvent","name":"Отправлено в исполнение","x":490,"y":140}],"flows":[{"id":"f1","sourceId":"start","targetId":"task"},{"id":"f2","sourceId":"task","targetId":"end"}],"arrivalClasses":[{"count":2,"intervalMs":500,"priority":1},{"count":1,"intervalMs":0,"priority":10}],"resourceRoles":[{"name":"Обер-секретарь","capacity":1,"queuePolicy":"priority"}]}},{"id":"sla-calendar","title":"Срок исполнения и присутственные часы Сената","explanation":"Рассмотрение прошения длится дольше одного присутственного дня. При рабочем окне 0–5 с и нормативе срока 10 с работа переносится на следующий день и фиксируется просрочка.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Подано прошение","x":40,"y":120},{"id":"work","type":"task","name":"Рассмотрение в канцелярии","durationMs":8000,"resourceRole":"Обер-секретарь","costPerHour":3000,"resourceCapacity":1,"x":220,"y":120},{"id":"end","type":"endEvent","name":"Резолюция выдана","x":490,"y":120}],"flows":[{"id":"f1","sourceId":"start","targetId":"work"},{"id":"f2","sourceId":"work","targetId":"end"}],"slaTargetMs":10000,"calendarWorkStartMs":0,"calendarWorkEndMs":5000}}];
  const DAY_MS = 86400000;
  let MC_PROFILES = {"mps_overall": {"profile_id": "mps_overall", "title_ru": "Общий профиль МПС (ПСЗРИ-III, 1881–1913)", "description_ru": "Все проверенные указы МПС и железных дорог (v4)", "sample_size_n": 130, "empirical_days": {"min": 7, "p10": 24, "p25": 37, "p50": 53, "p75": 68, "p90": 109, "p95": 154, "max": 253, "mean": 61.25, "std": 42.4}, "pert_historical_paper": {"optimistic_days": 24, "most_likely_days": 53, "pessimistic_days": 109}, "pert_frontierdoc_assisted": {"optimistic_days": 4, "most_likely_days": 9, "pessimistic_days": 19, "calibration_speedup_factor": 5.62}, "lognormal": {"mu": 3.9323, "sigma": 0.6047}}, "tariffs": {"profile_id": "tariffs", "title_ru": "Тарифы, сборы и финансы", "description_ru": "Тарифные сетки, провозные платы, сметы и расчёты дорог", "sample_size_n": 31, "empirical_days": {"min": 7, "p10": 37, "p25": 42, "p50": 53, "p75": 66, "p90": 91, "p95": 112, "max": 214, "mean": 64.81, "std": 42.92}, "pert_historical_paper": {"optimistic_days": 37, "most_likely_days": 53, "pessimistic_days": 91}, "pert_frontierdoc_assisted": {"optimistic_days": 7, "most_likely_days": 9, "pessimistic_days": 16, "calibration_speedup_factor": 5.62}, "lognormal": {"mu": 4.0063, "sigma": 0.5977}}, "land_expropriation": {"profile_id": "land_expropriation", "title_ru": "Отвод и отчуждение земель", "description_ru": "Отчуждение земельных участков под линии и станции", "sample_size_n": 52, "empirical_days": {"min": 13, "p10": 24, "p25": 36, "p50": 43, "p75": 56, "p90": 67, "p95": 73, "max": 107, "mean": 45.27, "std": 17.73}, "pert_historical_paper": {"optimistic_days": 24, "most_likely_days": 43, "pessimistic_days": 67}, "pert_frontierdoc_assisted": {"optimistic_days": 4, "most_likely_days": 8, "pessimistic_days": 12, "calibration_speedup_factor": 5.62}, "lognormal": {"mu": 3.7366, "sigma": 0.404}}, "staffing": {"profile_id": "staffing", "title_ru": "Штаты, оклады и кадры", "description_ru": "Штатные расписания, оклады, училища, форма и льготы", "sample_size_n": 43, "empirical_days": {"min": 7, "p10": 22, "p25": 41, "p50": 60, "p75": 91, "p90": 124, "p95": 132, "max": 253, "mean": 70.12, "std": 45.37}, "pert_historical_paper": {"optimistic_days": 22, "most_likely_days": 60, "pessimistic_days": 124}, "pert_frontierdoc_assisted": {"optimistic_days": 4, "most_likely_days": 11, "pessimistic_days": 22, "calibration_speedup_factor": 5.62}, "lognormal": {"mu": 4.0369, "sigma": 0.723}}, "charter": {"profile_id": "charter", "title_ru": "Уставы, общества и концессии", "description_ru": "Уставы железнодорожных обществ, концессии и общие правила", "sample_size_n": 22, "empirical_days": {"min": 18, "p10": 48, "p25": 49, "p50": 65, "p75": 107, "p90": 196, "p95": 214, "max": 252, "mean": 89.73, "std": 62.09}, "pert_historical_paper": {"optimistic_days": 48, "most_likely_days": 65, "pessimistic_days": 196}, "pert_frontierdoc_assisted": {"optimistic_days": 9, "most_likely_days": 12, "pessimistic_days": 35, "calibration_speedup_factor": 5.62}, "lognormal": {"mu": 4.302, "sigma": 0.6294}}, "epoch_1881_1901": {"profile_id": "epoch_1881_1901", "title_ru": "Эпоха 1881–1901 гг. (ранний ПСЗРИ-III)", "description_ru": "Указы 1881–1901 гг. для сравнения динамики", "sample_size_n": 103, "empirical_days": {"min": 7, "p10": 25, "p25": 37, "p50": 48, "p75": 62, "p90": 94, "p95": 128, "max": 253, "mean": 57.11, "std": 38.28}, "pert_historical_paper": {"optimistic_days": 25, "most_likely_days": 48, "pessimistic_days": 94}, "pert_frontierdoc_assisted": {"optimistic_days": 4, "most_likely_days": 9, "pessimistic_days": 17, "calibration_speedup_factor": 5.62}, "lognormal": {"mu": 3.877, "sigma": 0.5815}}, "epoch_1902_1913": {"profile_id": "epoch_1902_1913", "title_ru": "Эпоха 1902–1913 гг. (поздний ПСЗРИ-III)", "description_ru": "Указы 1902–1913 гг. (включая Совет министров)", "sample_size_n": 26, "empirical_days": {"min": 17, "p10": 22, "p25": 53, "p50": 58, "p75": 89, "p90": 125, "p95": 196, "max": 252, "mean": 75.88, "std": 54.05}, "pert_historical_paper": {"optimistic_days": 22, "most_likely_days": 58, "pessimistic_days": 125}, "pert_frontierdoc_assisted": {"optimistic_days": 4, "most_likely_days": 10, "pessimistic_days": 22, "calibration_speedup_factor": 5.62}, "lognormal": {"mu": 4.1229, "sigma": 0.6594}}};
  const state = { host: null, selected: 0, active: null, model: ROUTES[0].model, summary: '', mcProfileId: '', mcMode: 'paper' };
  const money = new Intl.NumberFormat('ru-RU', { maximumFractionDigits: 0 });

  function clone(value) { return JSON.parse(JSON.stringify(value)); }
  function dur(node) {
    for (const key of ['durationMs', 'durationModeMs', 'durationAverageMs', 'durationMaxMs']) {
      if (typeof node[key] === 'number') return node[key];
    }
    return 1000;
  }
  function cap(node, model) {
    if (typeof node.resourceCapacity === 'number') return Math.max(1, node.resourceCapacity);
    const roles = model.resourceRoles || [];
    const role = roles.find((r) => r.name === node.resourceRole);
    return role && typeof role.capacity === 'number' ? Math.max(1, role.capacity) : 1;
  }
  function time(ms) {
    if (ms < 1000) return Math.round(ms) + ' мс';
    if (ms < 60000) return (ms / 1000).toFixed(1) + ' с';
    if (ms < 3600000) return (ms / 60000).toFixed(1) + ' мин';
    if (ms < DAY_MS) return (ms / 3600000).toFixed(1) + ' ч';
    return (ms / DAY_MS).toFixed(1) + ' дн.';
  }

  function compute(model) {
    const nodes = model.nodes || [];
    const flows = model.flows || [];
    const ids = new Set(nodes.map((n) => n.id));
    const incoming = {};
    const outgoing = {};
    nodes.forEach((n) => { incoming[n.id] = []; outgoing[n.id] = []; });
    flows.forEach((f) => {
      if (ids.has(f.sourceId) && ids.has(f.targetId)) {
        incoming[f.targetId].push(f.sourceId);
        outgoing[f.sourceId].push(f.targetId);
      }
    });
    const indeg = {};
    nodes.forEach((n) => { indeg[n.id] = incoming[n.id].length; });
    const queue = nodes.filter((n) => indeg[n.id] === 0).map((n) => n.id);
    const order = [];
    while (queue.length) {
      const id = queue.shift();
      order.push(id);
      outgoing[id].forEach((next) => {
        indeg[next] -= 1;
        if (indeg[next] === 0) queue.push(next);
      });
    }
    if (order.length !== nodes.length) nodes.forEach((n) => { if (!order.includes(n.id)) order.push(n.id); });
    const finish = {};
    let total = 0;
    let cost = 0;
    let bottleneck = null;
    let bottleneckScore = -1;
    order.forEach((id) => {
      const node = nodes.find((n) => n.id === id);
      const start = incoming[id].reduce((m, p) => Math.max(m, finish[p] || 0), 0);
      const d = dur(node);
      finish[id] = start + d;
      total = Math.max(total, finish[id]);
      if (node.type !== 'startEvent' && node.type !== 'endEvent') {
        cost += (d / 3600000) * (Number(node.costPerHour) || 0);
        const score = d / cap(node, model);
        if (score > bottleneckScore) { bottleneckScore = score; bottleneck = node.id; }
      }
    });
    return { finish, total, cost: Math.round(cost), bottleneck };
  }

  function syncModel() {
    const area = document.querySelector('textarea.route-model');
    if (!area) return;
    const next = JSON.stringify(state.model, null, 2);
    if (area.value !== next) {
      area.value = next;
      area.dispatchEvent(new Event('input', { bubbles: true }));
    }
  }

  function selectRoute(index) {
    state.selected = index;
    state.mcProfileId = '';
    state.model = clone(ROUTES[index].model);
    state.active = null;
    syncModel();
    render();
  }

  function buildMcModel(profileId, mode) {
    const prof = MC_PROFILES[profileId];
    if (!prof) return clone(ROUTES[0].model);
    const useAssisted = mode === 'assisted';
    const pert = useAssisted ? prof.pert_frontierdoc_assisted : prof.pert_historical_paper;
    const optMs = Math.max(DAY_MS, Math.round(pert.optimistic_days * DAY_MS));
    const modMs = Math.max(optMs, Math.round(pert.most_likely_days * DAY_MS));
    const pesMs = Math.max(modMs, Math.round(pert.pessimistic_days * DAY_MS));
    const stages = [
      { id: 'prep', name: 'Подготовка и регистрация', role: 'Делопроизводитель', weight: 0.25, cost: 1800, x: 180 },
      { id: 'review', name: 'Межведомственное согласование', role: 'Согласующий (МПС)', weight: 0.50, cost: 2800, x: 390 },
      { id: 'sign', name: useAssisted ? 'Утверждение (МЧД-003)' : 'Высочайшее утверждение', role: 'Руководитель', weight: 0.25, cost: 3600, x: 600 }
    ];
    const taskNodes = stages.map((st) => {
      const minV = Math.max(60000, Math.round(optMs * st.weight));
      const modeV = Math.max(minV, Math.round(modMs * st.weight));
      const maxV = Math.max(modeV, Math.round(pesMs * st.weight));
      return {
        id: st.id,
        type: 'task',
        name: st.name,
        durationDistribution: 'triangular',
        durationMinMs: minV,
        durationModeMs: modeV,
        durationMaxMs: maxV,
        durationMs: modeV,
        resourceRole: st.role,
        costPerHour: st.cost,
        resourceCapacity: useAssisted ? 2 : 1,
        x: st.x,
        y: 120
      };
    });
    const slaDays = useAssisted
      ? Math.max(1, Math.round(prof.empirical_days.p90 / (pert.calibration_speedup_factor || 5.62)))
      : prof.empirical_days.p90;
    return {
      nodes: [
        { id: 'start', type: 'startEvent', name: prof.title_ru.slice(0, 24), x: 30, y: 120 },
        ...taskNodes,
        { id: 'end', type: 'endEvent', name: 'Акт утверждён', x: 810, y: 120 }
      ],
      flows: [
        { id: 'f1', sourceId: 'start', targetId: 'prep' },
        { id: 'f2', sourceId: 'prep', targetId: 'review' },
        { id: 'f3', sourceId: 'review', targetId: 'sign' },
        { id: 'f4', sourceId: 'sign', targetId: 'end' }
      ],
      slaTargetMs: slaDays * DAY_MS,
      mcProfileMeta: {
        profile_id: prof.profile_id,
        mode: useAssisted ? 'assisted' : 'paper',
        sample_size_n: prof.sample_size_n,
        p50_days: prof.empirical_days.p50,
        p95_days: prof.empirical_days.p95
      }
    };
  }

  function applyMcProfile(profileId, mode) {
    if (!profileId || !MC_PROFILES[profileId]) {
      state.mcProfileId = '';
      render();
      return;
    }
    state.mcProfileId = profileId;
    if (mode === 'paper' || mode === 'assisted') state.mcMode = mode;
    state.active = null;
    state.model = buildMcModel(profileId, state.mcMode);
    syncModel();
    render();
  }

  function loadExternalMcProfiles() {
    if (typeof fetch !== 'function') return;
    fetch('/app/static/mps_monte_carlo_profiles_v62.json')
      .then((res) => (res.ok ? res.json() : null))
      .then((data) => {
        if (data && data.profiles && Object.keys(data.profiles).length > 0) {
          MC_PROFILES = data.profiles;
          if (state.host) render();
        }
      })
      .catch(() => {});
  }

  function edit(attribute, delta) {
    if (!state.active) return;
    const node = state.model.nodes.find((n) => n.id === state.active);
    if (!node) return;
    if (attribute === 'capacity') {
      node.resourceCapacity = Math.max(1, cap(node, state.model) + delta);
    } else {
      const key = ['durationMs', 'durationModeMs', 'durationAverageMs', 'durationMaxMs'].find((k) => typeof node[k] === 'number');
      node[key || 'durationMs'] = Math.max(250, dur(node) + delta * 60000);
    }
    syncModel();
    render();
  }

  function svg(model, result) {
    const nodes = model.nodes || [];
    const xs = nodes.map((n) => Number(n.x) || 0);
    const ys = nodes.map((n) => Number(n.y) || 0);
    const minX = Math.min(...xs, 0) - 80;
    const minY = Math.min(...ys, 0) - 80;
    const maxX = Math.max(...xs, 700) + 220;
    const maxY = Math.max(...ys, 200) + 160;
    const pos = (n) => ({ x: (Number(n.x) || 0) - minX + 70, y: (Number(n.y) || 0) - minY + 60 });
    const idmap = {};
    nodes.forEach((n) => { idmap[n.id] = pos(n); });
    const edges = (model.flows || []).map((f) => {
      const a = idmap[f.sourceId]; const b = idmap[f.targetId];
      if (!a || !b) return '';
      return '<path class="studio-edge" d="M ' + (a.x + 82) + ' ' + (a.y + 24) + ' C ' + ((a.x + b.x) / 2) + ' ' + a.y + ', ' + ((a.x + b.x) / 2) + ' ' + b.y + ', ' + (b.x - 6) + ' ' + (b.y + 24) + '" />';
    }).join('');
    const boxes = nodes.map((n) => {
      const p = idmap[n.id];
      const cls = ['studio-node', n.id === result.bottleneck ? 'bottleneck' : '', n.id === state.active ? 'selected' : ''].join(' ');
      const role = n.resourceRole ? n.resourceRole + ' · ' + cap(n, model) + ' шт.' : (n.type || 'событие');
      return '<g class="' + cls + '" data-node="' + n.id + '" transform="translate(' + p.x + ',' + p.y + ')">' +
        '<rect width="170" height="52" rx="11"></rect>' +
        '<text class="studio-node-title" x="12" y="22">' + String(n.name || n.id).slice(0, 26) + '</text>' +
        '<text class="studio-node-meta" x="12" y="40">' + role + ' · ' + time(dur(n)) + '</text>' +
        '<text class="studio-node-deadline" x="158" y="22" text-anchor="end">→ ' + time(result.finish[n.id] || 0) + '</text>' +
        '</g>';
    }).join('');
    return '<svg class="studio-svg" viewBox="0 0 ' + (maxX - minX + 120) + ' ' + (maxY - minY + 140) + '" role="img" aria-label="Схема маршрута">' + edges + boxes + '</svg>';
  }


  // --- FrontierDoc v63.0.0: D.A.R.E. Route Audit (FACT / CONVENTION / UNKNOWN) + ProcessGraph Projection ---
  const DARE_STEP_DEFAULTS = [
    { id: 'dare-1', name: 'Регистрация и проверка активной нормы', basisKind: 'FACT', weightP50: 0.32, weightP95: 0.30, note: 'Обязательная норма Устава (FACT)' },
    { id: 'dare-2', name: 'Подпись II класса на рутинной операции', basisKind: 'CONVENTION', weightP50: 0.38, weightP95: 0.42, note: 'Историческая условность/привычка (CONVENTION)' },
    { id: 'dare-3', name: 'Проверка полномочий (Mandate Registry)', basisKind: 'FACT', weightP50: 0.18, weightP95: 0.16, note: 'Обязательная проверка мандата (FACT)' },
    { id: 'dare-4', name: 'Уточнение смежной ИС (открытый мир)', basisKind: 'UNKNOWN', weightP50: 0.12, weightP95: 0.12, note: 'Открытый мир Письма 32 — требует проверки человеком (UNKNOWN)' }
  ];

  state.dareRecombine = false;
  state.pgDepth = 1;
  state.pgObservations = [
    { prev_process: 'Поступление инициативы', input_data: 'Проект поручения', current_process: 'Согласование маршрута МПС', executors: 'Департамент ЖД', info_system: null, regulations: 'ПСЗРИ-III Устав 1885 г.', output_data: 'Заключение', next_process: 'Утверждение (МЧД-003)', basis_kind: 'FACT' },
    { prev_process: 'Утверждение (МЧД-003)', input_data: 'Замечания ревизора', current_process: 'Согласование маршрута МПС', executors: 'Ревизор ATK-05', info_system: null, regulations: 'Апелляционный регламент', output_data: 'Исправленный проект', next_process: 'Утверждение (МЧД-003)', basis_kind: 'CONVENTION' }
  ];

  function computeDareMetrics(profile, recombine) {
    const baseP50 = profile ? Number(profile.empirical_days.p50) : 53;
    const baseP95 = profile ? Number(profile.empirical_days.p95) : 154;
    const kept = DARE_STEP_DEFAULTS.filter((s) => !recombine || s.basisKind !== 'CONVENTION');
    const factorP50 = kept.reduce((acc, s) => acc + s.weightP50, 0);
    const factorP95 = kept.reduce((acc, s) => acc + s.weightP95, 0);
    const curP50 = Math.round(baseP50 * factorP50 * 10) / 10;
    const curP95 = Math.round(baseP95 * factorP95 * 10) / 10;
    return {
      baseP50,
      baseP95,
      curP50,
      curP95,
      gainP50: Math.round((baseP50 - curP50) * 10) / 10,
      gainP95: Math.round((baseP95 - curP95) * 10) / 10,
      gainP50Pct: baseP50 > 0 ? Math.round(((baseP50 - curP50) / baseP50) * 100) : 0,
      gainP95Pct: baseP95 > 0 ? Math.round(((baseP95 - curP95) / baseP95) * 100) : 0,
      steps: kept
    };
  }

  function renderDareAuditBar(curProf) {
    const m = computeDareMetrics(curProf, state.dareRecombine);
    const badges = DARE_STEP_DEFAULTS.map((s) => {
      const removed = state.dareRecombine && s.basisKind === 'CONVENTION';
      return '<span class="studio-dare-chip studio-dare-' + s.basisKind.toLowerCase() + (removed ? ' removed' : '') + '" title="' + s.note + '">' +
        s.basisKind + ': ' + s.name + '</span>';
    }).join(' ');
    const gainText = state.dareRecombine
      ? 'Пересобранный маршрут (только FACT + проверка UNKNOWN): p50 ' + m.baseP50 + ' → ' + m.curP50 + ' дн. (−' + m.gainP50Pct + '%), p95 ' + m.baseP95 + ' → ' + m.curP95 + ' дн. (−' + m.gainP95Pct + '%).'
      : 'Базовый маршрут с историческими условностями: p50 = ' + m.baseP50 + ' дн., p95 = ' + m.baseP95 + ' дн. Включите Recombine для расчёта выигрыша.';
    return '<div class="studio-dare-bar" id="fd-dare-audit-bar">' +
      '<div class="studio-dare-hdr"><strong>Аудит маршрута (D.A.R.E.)</strong>' +
      '<label class="studio-dare-toggle"><input type="checkbox" id="fd-dare-recombine-toggle" data-dare-recombine="1"' + (state.dareRecombine ? ' checked' : '') + ' /> Убрать условности (Recombine)</label></div>' +
      '<div class="studio-dare-chips">' + badges + '</div>' +
      '<div class="studio-dare-gain" id="fd-dare-gain">' + gainText + '</div>' +
      '</div>';
  }

  function renderProcessGraphDetails() {
    const rows = state.pgObservations.map((r, idx) =>
      '<tr><td>' + (idx + 1) + '</td><td>' + (r.prev_process || 'null (неизвестно)') + '</td><td>' + r.current_process + '</td><td>' + (r.info_system || 'null (неизвестно)') + '</td><td>' + (r.regulations || 'null') + '</td><td>' + r.basis_kind + '</td></tr>'
    ).join('');
    return '<details id="fd-process-graph-panel" class="studio-pg-details">' +
      '<summary>Граф процессов G = &lt;V, E, Σ&gt; (проекция M2, импорт 8-колоночной таблицы)</summary>' +
      '<div class="studio-pg-body">' +
      '<div class="studio-pg-meta">Режим проекции: depth=' + state.pgDepth + ' (потолок 32 узла; архив 200) · <span class="studio-cycle-ref">CYCLE_REF [appeal_atk05]</span> · статус: candidate (перевод в confirmed только по действию human_owner) · изолирован от Фронтира №3 Слоя I.</div>' +
      '<table class="studio-pg-table"><thead><tr><th>#</th><th>Предшествующий</th><th>Текущий процесс</th><th>ИС</th><th>Норма</th><th>D.A.R.E.</th></tr></thead><tbody>' + rows + '</tbody></table>' +
      '</div></details>';
  }

  function render() {
    const host = state.host;
    if (!host) return;
    const route = ROUTES[state.selected];
    const result = compute(state.model);
    const list = ROUTES.map((r, i) =>
      '<li><button type="button" class="studio-route' + (i === state.selected ? ' active' : '') + '" data-route="' + i + '"><span>' + r.title + '</span><small>' + r.explanation.slice(0, 90) + '…</small></button></li>'
    ).join('');
    const active = state.active ? state.model.nodes.find((n) => n.id === state.active) : null;
    const editor = active
      ? '<div class="studio-editor"><div><strong>' + String(active.name || active.id) + '</strong><span>Штат роли · ' + cap(active, state.model) + '</span></div>' +
        '<div class="studio-editor-actions"><button type="button" data-edit="capacity" data-delta="-1">−</button><button type="button" data-edit="capacity" data-delta="1">+</button>' +
        '<span>Длительность · ' + time(dur(active)) + '</span><button type="button" data-edit="duration" data-delta="-1">−</button><button type="button" data-edit="duration" data-delta="1">+</button></div></div>'
      : '<div class="studio-hint">Выберите узел на схеме, чтобы за один клик изменить штат роли или длительность.</div>';
    state.summary = 'Срок ' + time(result.total) + ' · Стоимость ' + money.format(result.cost) + ' ₽ · Узкое место: ' +
      (result.bottleneck ? String((state.model.nodes.find((n) => n.id === result.bottleneck) || {}).resourceRole || result.bottleneck) : 'не определено');
    let slot = host.querySelector('[data-route-studio-slot="1"]');
    if (!slot) {
      slot = document.createElement('div');
      slot.dataset.routeStudioSlot = '1';
      host.appendChild(slot);
    }
    const mcOpts = Object.keys(MC_PROFILES).map((id) => {
      const p = MC_PROFILES[id];
      const lbl = p.title_ru + ' (n=' + p.sample_size_n + ', p50=' + p.empirical_days.p50 + ' дн., p95=' + p.empirical_days.p95 + ' дн.)';
      return '<option value="' + id + '"' + (state.mcProfileId === id ? ' selected' : '') + '>' + lbl + '</option>';
    }).join('');
    const curProf = state.mcProfileId ? MC_PROFILES[state.mcProfileId] : null;
    const mcMeta = curProf
      ? '<div class="studio-mc-meta">' + curProf.description_ru +
        ' · Бумага PERT: ' + curProf.pert_historical_paper.optimistic_days + '/' + curProf.pert_historical_paper.most_likely_days + '/' + curProf.pert_historical_paper.pessimistic_days + ' дн.' +
        ' · FrontierDoc (5.62x): ' + curProf.pert_frontierdoc_assisted.optimistic_days + '/' + curProf.pert_frontierdoc_assisted.most_likely_days + '/' + curProf.pert_frontierdoc_assisted.pessimistic_days + ' дн.' +
        ' · Lognormal (μ=' + curProf.lognormal.mu + ', σ=' + curProf.lognormal.sigma + ')</div>'
      : '';
    const mcBar =
      '<div class="studio-mc-bar">' +
      '<label class="studio-mc-label" for="fd-mc-preset-select">Профиль Монте-Карло (ПСЗРИ-III, 1881–1913):</label>' +
      '<select id="fd-mc-preset-select" class="studio-mc-select" data-mc-preset="1">' +
      '<option value="">— Выбрать исторический профиль МПС —</option>' + mcOpts +
      '</select>' +
      '<div class="studio-mc-modes">' +
      '<button type="button" class="studio-mc-mode' + (state.mcMode === 'paper' ? ' active' : '') + '" data-mc-mode="paper">Бумажный МПС</button>' +
      '<button type="button" class="studio-mc-mode' + (state.mcMode === 'assisted' ? ' active' : '') + '" data-mc-mode="assisted">FrontierDoc (5.62x)</button>' +
      '</div>' + mcMeta + renderDareAuditBar(curProf) + '</div>';

    slot.innerHTML =
      '<section class="route-studio" aria-label="Конструктор маршрута">' +
      mcBar +
      '<ol class="studio-routes">' + list + '</ol>' +
      '<div class="studio-stage">' + svg(state.model, result) + editor + '</div>' +
      '<div class="studio-summary" data-summary="v63">' + state.summary + '</div>' +
      renderProcessGraphDetails() +
      '</section>';
  }

  function unmount() {
    if (state.host) {
      const slot = state.host.querySelector('[data-route-studio-slot="1"]');
      if (slot) slot.remove();
      delete state.host.dataset.routeStudioMounted;
      state.host = null;
    }
  }

  function mount(host) {
    if (state.host && state.host !== host) unmount();
    state.host = host;
    host.dataset.routeStudioMounted = '1';
    if (!host.dataset.routeStudioBound) {
      host.dataset.routeStudioBound = '1';
      host.addEventListener('click', (event) => {
        const target = event.target.closest('[data-route],[data-node],[data-edit],[data-mc-mode]');
        if (!target) return;
        if (target.dataset.mcMode !== undefined) {
          state.mcMode = target.dataset.mcMode;
          if (state.mcProfileId) applyMcProfile(state.mcProfileId, state.mcMode);
          else render();
          return;
        }
        if (target.dataset.route !== undefined) { selectRoute(Number(target.dataset.route)); return; }
        if (target.dataset.node !== undefined) { state.active = target.dataset.node; render(); return; }
        if (target.dataset.edit !== undefined) { edit(target.dataset.edit, Number(target.dataset.delta)); }
      });
      host.addEventListener('change', (event) => {
        const dareCb = event.target && event.target.closest ? event.target.closest('[data-dare-recombine]') : null;
        if (dareCb) { state.dareRecombine = Boolean(dareCb.checked); render(); return; }
        const sel = event.target && event.target.closest ? event.target.closest('[data-mc-preset]') : null;
        if (!sel) return;
        applyMcProfile(sel.value, state.mcMode);
      });
    }
    render();
  }

  function observe() {
    const syncMount = () => {
      const host = document.querySelector('#route-studio');
      if (!host || !document.body.contains(host)) {
        if (state.host) unmount();
        return;
      }
      if (!host.dataset.routeStudioMounted || state.host !== host) {
        mount(host);
      }
    };
    syncMount();
    const observer = new MutationObserver(syncMount);
    observer.observe(document.body, { childList: true, subtree: true });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', observe);
  else observe();
  loadExternalMcProfiles();
  window.FrontierRouteStudio = {
    version: '63.0.0',
    state: state,
    summary: function () { return state.summary; },
    select: selectRoute,
    applyMcProfile: applyMcProfile,
    buildMcModel: buildMcModel,
    getMcProfiles: function () { return clone(MC_PROFILES); },
    computeDareMetrics: computeDareMetrics
  };
})();
