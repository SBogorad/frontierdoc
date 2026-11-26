/* FrontierDoc v55 — автономный конструктор маршрутов (без сети).
   Все шесть исторических моделей встроены: APK и PWA работают офлайн. */
(function () {
  const ROUTES = [{"id":"basic-fixed","title":"Указ по Генеральному регламенту 1720 г. (линейный маршрут)","explanation":"Базовый маршрут согласования: подьячий готовит проект указа, секретарь коллегии сверяет его с регламентом. Срок равен сумме длительностей этапов.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Внесение проекта","x":40,"y":120},{"id":"prepare","type":"task","name":"Подготовка указа","durationMs":3000,"resourceRole":"Подьячий","costPerHour":1200,"resourceCapacity":1,"x":180,"y":120},{"id":"review","type":"task","name":"Сверка по регламенту","durationMs":5000,"resourceRole":"Секретарь коллегии","costPerHour":2400,"resourceCapacity":1,"x":410,"y":120},{"id":"end","type":"endEvent","name":"Указ подписан","x":640,"y":120}],"flows":[{"id":"f1","sourceId":"start","targetId":"prepare"},{"id":"f2","sourceId":"prepare","targetId":"review"},{"id":"f3","sourceId":"review","targetId":"end"}]}},{"id":"parallel-queue","title":"Параллельная ревизия Берг-коллегии (очередь у одного секретаря)","explanation":"После параллельного ветвления две проверки (сметы и чертежа) поступают одному секретарю коллегии. При штате 1 человек вторая задача ждёт освобождения исполнителя.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Поступила смета","x":40,"y":160},{"id":"split","type":"andGateway","name":"Параллельно","x":160,"y":160},{"id":"left","type":"task","name":"Проверка казённой сметы","durationMs":4000,"resourceRole":"Секретарь коллегии","costPerHour":2200,"resourceCapacity":1,"x":300,"y":75},{"id":"right","type":"task","name":"Сверка рудного чертежа","durationMs":3000,"resourceRole":"Секретарь коллегии","costPerHour":2200,"resourceCapacity":1,"x":300,"y":245},{"id":"join","type":"andGateway","name":"Сбор виз","x":510,"y":160},{"id":"end","type":"endEvent","name":"Утверждено","x":640,"y":160}],"flows":[{"id":"f1","sourceId":"start","targetId":"split"},{"id":"f2","sourceId":"split","targetId":"left"},{"id":"f3","sourceId":"split","targetId":"right"},{"id":"f4","sourceId":"left","targetId":"join"},{"id":"f5","sourceId":"right","targetId":"join"},{"id":"f6","sourceId":"join","targetId":"end"}]}},{"id":"batch-workload","title":"Поток губернских донесений (нагрузка на канцелярию)","explanation":"Пять губернских донесений приходят одновременно одному регистратору. Увеличение штата исполнителей с 1 до 2 сразу снижает время ожидания в очереди.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Почта из губерний","x":40,"y":120},{"id":"task","type":"task","name":"Регистрация и опись","durationMs":3000,"resourceRole":"Регистратор","costPerHour":1500,"resourceCapacity":1,"x":220,"y":120},{"id":"end","type":"endEvent","name":"Внесено в реестр","x":480,"y":120}],"flows":[{"id":"f1","sourceId":"start","targetId":"task"},{"id":"f2","sourceId":"task","targetId":"end"}],"simulationInstances":5,"arrivalIntervalMs":0}},{"id":"priority-queue","title":"Приоритет именного указа над обычной перепиской","explanation":"Два документа одновременно поступают в Адмиралтейств-коллегию к одному исполнителю. Именной указ (приоритет 10) берётся в работу раньше обычного рапорта (приоритет 1).","model":{"nodes":[{"id":"start","type":"startEvent","name":"Входящая почта","x":40,"y":160},{"id":"split","type":"andGateway","name":"Параллельно","x":160,"y":160},{"id":"low","type":"task","name":"Обычный рапорт","durationMs":3000,"priority":1,"resourceRole":"Советник коллегии","costPerHour":2600,"resourceCapacity":1,"x":300,"y":75},{"id":"high","type":"task","name":"Именной указ","durationMs":3000,"priority":10,"resourceRole":"Советник коллегии","costPerHour":2600,"resourceCapacity":1,"x":300,"y":245},{"id":"join","type":"andGateway","name":"Сводка дня","x":510,"y":160},{"id":"end","type":"endEvent","name":"Исполнено","x":640,"y":160}],"flows":[{"id":"f1","sourceId":"start","targetId":"split"},{"id":"f2","sourceId":"split","targetId":"low"},{"id":"f3","sourceId":"split","targetId":"high"},{"id":"f4","sourceId":"low","targetId":"join"},{"id":"f5","sourceId":"high","targetId":"join"},{"id":"f6","sourceId":"join","targetId":"end"}]}},{"id":"fifo-vs-priority","title":"Очередь «по порядку» против «по приоритету» (Сенат)","explanation":"Два потока бумаг — обычные ведомости (приоритет 1) и срочные депеши (приоритет 10) — конкурируют за одного обер-секретаря. Переключайте политику очереди, чтобы сравнить ожидание срочных бумаг.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Приёмная Сената","x":40,"y":140},{"id":"task","type":"task","name":"Доклад и визирование","durationMs":1500,"resourceRole":"Обер-секретарь","costPerHour":3200,"resourceCapacity":1,"x":230,"y":140},{"id":"end","type":"endEvent","name":"Отправлено в исполнение","x":490,"y":140}],"flows":[{"id":"f1","sourceId":"start","targetId":"task"},{"id":"f2","sourceId":"task","targetId":"end"}],"arrivalClasses":[{"count":2,"intervalMs":500,"priority":1},{"count":1,"intervalMs":0,"priority":10}],"resourceRoles":[{"name":"Обер-секретарь","capacity":1,"queuePolicy":"priority"}]}},{"id":"sla-calendar","title":"Срок исполнения и присутственные часы Сената","explanation":"Рассмотрение прошения длится дольше одного присутственного дня. При рабочем окне 0–5 с и нормативе срока 10 с работа переносится на следующий день и фиксируется просрочка.","model":{"nodes":[{"id":"start","type":"startEvent","name":"Подано прошение","x":40,"y":120},{"id":"work","type":"task","name":"Рассмотрение в канцелярии","durationMs":8000,"resourceRole":"Обер-секретарь","costPerHour":3000,"resourceCapacity":1,"x":220,"y":120},{"id":"end","type":"endEvent","name":"Резолюция выдана","x":490,"y":120}],"flows":[{"id":"f1","sourceId":"start","targetId":"work"},{"id":"f2","sourceId":"work","targetId":"end"}],"slaTargetMs":10000,"calendarWorkStartMs":0,"calendarWorkEndMs":5000}}];
  const state = { host: null, selected: 0, active: null, model: ROUTES[0].model, summary: '' };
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
    return (ms / 3600000).toFixed(1) + ' ч';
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
    state.model = clone(ROUTES[index].model);
    state.active = null;
    syncModel();
    render();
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
    slot.innerHTML =
      '<section class="route-studio" aria-label="Конструктор маршрута">' +
      '<ol class="studio-routes">' + list + '</ol>' +
      '<div class="studio-stage">' + svg(state.model, result) + editor + '</div>' +
      '<div class="studio-summary" data-summary="v55">' + state.summary + '</div>' +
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
        const target = event.target.closest('[data-route],[data-node],[data-edit]');
        if (!target) return;
        if (target.dataset.route !== undefined) { selectRoute(Number(target.dataset.route)); return; }
        if (target.dataset.node !== undefined) { state.active = target.dataset.node; render(); return; }
        if (target.dataset.edit !== undefined) { edit(target.dataset.edit, Number(target.dataset.delta)); }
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
  window.FrontierRouteStudio = {
    state: state,
    summary: function () { return state.summary; },
    select: selectRoute,
  };
})();
