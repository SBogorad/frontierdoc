/* FrontierDoc / УКЛАД — Корпоративная UI-панель графа процессов S-16 (ТЗ №39, dev/v0.1.0)
 * 0 правок в src/ (ADR-001), BUILD_APK=0, Clean-Room MIT, 0 следов исторических витрин (ADR-010).
 * Сверка с contracts/s16_process_graph_acceptance_v1.json (Лаплас s01_s16_tdd_r1):
 *   - S16-T2: прямой обход с разрывом цикла P-A->P-B->P-C->P-A, ромбом P-A->{P-B,P-C}->P-D и исключением P-PRE;
 *   - S16-T3: 3 различимых состояния (has_links / no_links / not_analyzed), без снимков и событий;
 *   - S16-T4: текстовые эффекты по процессам без фиксированной шкалы (пусто при no_links);
 *   - S16-T5: fail-closed ACL к S-01 (404) и DLP 152-ФЗ (422 на сырые СНИЛС/паспорт/ФИО);
 *   - S16-T6: аудит 3 стадий (approval/execution/s38_forecast) без подмены оргпрогноза S-38.
 * Calm UI 4+-1 (ADR-003): <= 3 primary actions, зум 40%-300% + pan + fullscreen, scrollWidth <= innerWidth (1280/1440/1920px).
 */
(function (global) {
  "use strict";

  var CONTRACT_URL = "/contracts/s16_process_graph_acceptance_v1.json";
  var ZOOM_MIN = 40;
  var ZOOM_MAX = 300;

  var NODE_DISPLAY_NAMES = {
    "P-PRE": "Входящая заявка",
    "P-A": "Согласование приказа",
    "P-B": "Правовая экспертиза",
    "P-C": "Финансовый контроль",
    "P-D": "Итоговая регистрация"
  };

  var EXAMPLE_SCENARIO_STEPS = [
    {
      step: 1,
      state: "has_links",
      selected_code: "P-A",
      side_tab: "effects",
      text: "Шаг 1/4: Выбираем документ на этапе «Согласование приказа» — система обходит связанные отделы вперёд по графу и разрывает обратный цикл."
    },
    {
      step: 2,
      state: "has_links",
      selected_code: "P-B",
      side_tab: "effects",
      text: "Шаг 2/4: Видим каскадное влияние на «Правовую экспертизу», «Финансовый контроль» и «Итоговую регистрацию» — пересекающиеся ветки сводятся по максимальной уверенности."
    },
    {
      step: 3,
      state: "no_links",
      selected_code: "P-A",
      side_tab: "effects",
      text: "Шаг 3/4: Переключаемся в режим «Изолированный процесс» — смежных связей нет, список эффектов гарантированно пуст."
    },
    {
      step: 4,
      state: "not_analyzed",
      selected_code: "P-A",
      side_tab: "effects",
      text: "Шаг 4/4: Включаем «Имитация сбоя сервиса» — система работает fail-closed: честно предупреждает о сбое и не сохраняет ложных данных."
    }
  ];

  function getNodeDisplayName(code, fallbackName) {
    if (NODE_DISPLAY_NAMES[code]) return NODE_DISPLAY_NAMES[code];
    if (fallbackName) return String(fallbackName);
    return String(code || "");
  }

  var DEFAULT_GRAPH = {
    nodes: [
      { code: "P-PRE", name: "Входящая заявка", origin: "import" },
      { code: "P-A", name: "Согласование приказа", origin: "import" },
      { code: "P-B", name: "Правовая экспертиза", origin: "import" },
      { code: "P-C", name: "Финансовый контроль", origin: "import" },
      { code: "P-D", name: "Итоговая регистрация", origin: "import" }
    ],
    edges: [
      { src: "P-PRE", dst: "P-A", decay: 0.9, origin: "import" },
      { src: "P-A", dst: "P-B", decay: 0.8, origin: "import" },
      { src: "P-A", dst: "P-C", decay: 0.6, origin: "import" },
      { src: "P-B", dst: "P-C", decay: 0.7, origin: "import" },
      { src: "P-C", dst: "P-A", decay: 0.9, origin: "import" },
      { src: "P-B", dst: "P-D", decay: 0.75, origin: "import" },
      { src: "P-C", dst: "P-D", decay: 0.5, origin: "import" }
    ],
    seed_codes: ["P-A"],
    excluded_codes: ["P-PRE"]
  };

  var DEFAULT_EFFECTS = {
    "P-A": "Обновляет обязательный чек-лист приёмки до маршрутизации на согласование.",
    "P-B": "Меняет ожидаемую схему входных данных и окно уведомления SLA.",
    "P-C": "Требует актуализации регламента проверки смежного контура.",
    "P-D": "Затрагивает итоговую сверку параметров на сходящемся этапе."
  };

  var DEFAULT_AUDIT = [
    { actor: "actor:analyst_01", ts: "2026-12-08T10:15:00Z", doc_id: "DOC-S01-2026-0042", stage: "approval", graph_state_sha256: "9415c5495da7", result_state: "has_links", result_sha256: "a1b2c3d4e5f6" },
    { actor: "actor:executor_02", ts: "2026-12-08T11:00:00Z", doc_id: "DOC-S01-2026-0042", stage: "execution", graph_state_sha256: "9415c5495da7", result_state: "has_links", result_sha256: "b2c3d4e5f6a1" },
    { actor: "actor:planner_03", ts: "2026-12-08T11:30:00Z", doc_id: "DOC-S01-2026-0042", stage: "s38_forecast", graph_state_sha256: "9415c5495da7", result_state: "has_links", result_sha256: "c3d4e5f6a1b2" }
  ];

  var NODE_LAYOUT = {
    "P-PRE": { x: 40, y: 120 },
    "P-A": { x: 250, y: 120 },
    "P-B": { x: 480, y: 50 },
    "P-C": { x: 480, y: 190 },
    "P-D": { x: 710, y: 120 }
  };

  var uiState = {
    graph: JSON.parse(JSON.stringify(DEFAULT_GRAPH)),
    effects_map: Object.assign({}, DEFAULT_EFFECTS),
    audit_entries: DEFAULT_AUDIT.slice(),
    analysis_state: "has_links",
    selected_code: "P-A",
    side_tab: "effects",
    zoom: 100,
    pan_x: 0,
    pan_y: 0,
    fullscreen: false,
    has_s01_access: true,
    dlp_input: "Ответственный <<PII:PERSON_01>> утверждает график по процессу P-A",
    dlp_result: { http_status: 200, ok: true, error_code: null, message: "DLP 152-ФЗ и ACL S-01 пройдены (ПДн токенизированы)." },
    org_forecast_present: false,
    does_not_substitute_s38: true,
    snapshots_stored: 0,
    events_emitted: 0,
    contract_loaded: false,
    example_step: 0
  };

  function escapeHtml(val) {
    return String(val == null ? "" : val)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function clampZoom(z) {
    var n = Number(z);
    if (!Number.isFinite(n)) return 100;
    return Math.max(ZOOM_MIN, Math.min(ZOOM_MAX, Math.round(n)));
  }

  function roundConf(v) {
    return Math.round(Number(v) * 10000) / 10000;
  }

  function computeForwardScope(graph, seedCodes) {
    var g = graph || uiState.graph;
    var seeds = Array.isArray(seedCodes) && seedCodes.length ? seedCodes : (g.seed_codes || ["P-A"]);
    var outEdges = {};
    var edges = Array.isArray(g.edges) ? g.edges : [];
    for (var i = 0; i < edges.length; i++) {
      var e = edges[i];
      if (!outEdges[e.src]) outEdges[e.src] = [];
      outEdges[e.src].push(e);
    }

    var best = {};
    var queue = [];
    for (var s = 0; s < seeds.length; s++) {
      var sc = seeds[s];
      best[sc] = { code: sc, confidence: 1.0, path_codes: [sc] };
      queue.push({ code: sc, confidence: 1.0, path_codes: [sc] });
    }

    while (queue.length > 0) {
      var cur = queue.shift();
      var nextList = outEdges[cur.code] || [];
      for (var j = 0; j < nextList.length; j++) {
        var edge = nextList[j];
        var dst = edge.dst;
        // Cycle break: never revisit a node already on the current path
        if (cur.path_codes.indexOf(dst) !== -1) continue;
        var nextConf = roundConf(cur.confidence * Number(edge.decay || 0));
        var nextPath = cur.path_codes.concat([dst]);
        var prev = best[dst];
        if (!prev || nextConf > prev.confidence) {
          best[dst] = { code: dst, confidence: nextConf, path_codes: nextPath };
          queue.push(best[dst]);
        }
      }
    }

    return Object.keys(best).map(function (k) { return best[k]; }).sort(function (a, b) {
      if (b.confidence !== a.confidence) return b.confidence - a.confidence;
      return a.code < b.code ? -1 : (a.code > b.code ? 1 : 0);
    });
  }

  function evaluateDlpAndAcl(opts) {
    var hasAccess = opts && opts.has_s01_access !== undefined ? Boolean(opts.has_s01_access) : uiState.has_s01_access;
    var text = String(opts && opts.text !== undefined ? opts.text : uiState.dlp_input);

    if (!hasAccess) {
      return {
        http_status: 404,
        ok: false,
        error_code: "DOCUMENT_ACCESS_DENIED_OR_NOT_FOUND",
        message: "Fail-closed ACL S-01: документ недоступен (HTTP 404)."
      };
    }

    if (opts && opts.agent_processing_allowed === false) {
      return {
        http_status: 403,
        ok: false,
        error_code: "AGENT_PROCESSING_FORBIDDEN",
        message: "Обработка документа ИИ-агентом запрещена владельцем в S-01 (HTTP 403)."
      };
    }

    var rawSnils = /\b\d{3}-\d{3}-\d{3}\s+\d{2}\b/;
    var rawPassport = /(passport\s+series\s+\d{2}\s+\d{2}\s+number\s+\d{6}|паспорт\s+сери[яи]\s+\d{2}\s+\d{2}\s+номер\s+\d{6}|\b\d{2}\s+\d{2}\s+\d{6}\b)/i;
    var rawFio = /[А-ЯЁ][а-яё]{2,}\s+[А-ЯЁ][а-яё]{2,}\s+[А-ЯЁ][а-яё]{2,}(?:вич|вна|ич|на)(?=$|[\s,.;:!?])/;

    if (rawSnils.test(text) || rawPassport.test(text) || rawFio.test(text)) {
      return {
        http_status: 422,
        ok: false,
        error_code: "DLP_RAW_PII_REJECTED",
        message: "DLP 152-ФЗ (fail-closed): обнаружены нетокенизированные ПДн (HTTP 422)."
      };
    }

    return {
      http_status: 200,
      ok: true,
      error_code: null,
      message: "DLP 152-ФЗ и ACL S-01 пройдены (HTTP 200)."
    };
  }

  function setAnalysisState(nextState) {
    if (nextState === "has_links" || nextState === "no_links" || nextState === "not_analyzed") {
      uiState.analysis_state = nextState;
    }
    return uiState.analysis_state;
  }

  function advanceExampleScenario() {
    var nextStep = (uiState.example_step % EXAMPLE_SCENARIO_STEPS.length) + 1;
    var cfg = EXAMPLE_SCENARIO_STEPS[nextStep - 1];
    uiState.example_step = cfg.step;
    uiState.analysis_state = cfg.state;
    uiState.selected_code = cfg.selected_code;
    uiState.side_tab = cfg.side_tab;
    return cfg;
  }

  function resetExampleScenario() {
    uiState.example_step = 0;
    uiState.analysis_state = "has_links";
    uiState.selected_code = "P-A";
    uiState.side_tab = "effects";
  }

  function getActiveEffects(scope) {
    if (uiState.analysis_state !== "has_links") return [];
    return scope.map(function (item) {
      return {
        code: item.code,
        confidence: item.confidence,
        effect_text: uiState.effects_map[item.code] || ("Оценка текстового влияния для процесса " + item.code + ".")
      };
    });
  }

  function loadAcceptanceContract(contract) {
    if (!contract || typeof contract !== "object") return false;
    var refGraph = contract.reference_graphs && contract.reference_graphs.cyclic_diamond_graph;
    if (!refGraph || !Array.isArray(refGraph.nodes) || !Array.isArray(refGraph.edges)) return false;

    uiState.graph = {
      nodes: refGraph.nodes.slice(),
      edges: refGraph.edges.slice(),
      seed_codes: Array.isArray(refGraph.seed_codes) ? refGraph.seed_codes.slice() : ["P-A"],
      excluded_codes: Array.isArray(refGraph.excluded_codes) ? refGraph.excluded_codes.slice() : ["P-PRE"]
    };

    var cases = Array.isArray(contract.test_cases) ? contract.test_cases : [];
    for (var i = 0; i < cases.length; i++) {
      var tc = cases[i];
      if (tc.id === "S16-T4" && tc.green_case && Array.isArray(tc.green_case.sample_effects)) {
        for (var j = 0; j < tc.green_case.sample_effects.length; j++) {
          var se = tc.green_case.sample_effects[j];
          uiState.effects_map[se.code] = se.effect_text;
        }
      }
      if (tc.id === "S16-T5" && tc.green_case && tc.green_case.text) {
        uiState.dlp_input = tc.green_case.text;
        uiState.dlp_result = evaluateDlpAndAcl({ has_s01_access: true, text: tc.green_case.text });
      }
    }

    uiState.contract_loaded = true;
    return true;
  }

  function getNodePos(code, idx) {
    if (NODE_LAYOUT[code]) return NODE_LAYOUT[code];
    return { x: 80 + (idx % 4) * 210, y: 60 + Math.floor(idx / 4) * 130 };
  }

  function renderGraphSvgHtml(scope) {
    var scopeMap = {};
    for (var i = 0; i < scope.length; i++) scopeMap[scope[i].code] = scope[i];
    var excludedSet = {};
    var excl = uiState.graph.excluded_codes || [];
    for (var e = 0; e < excl.length; e++) excludedSet[excl[e]] = true;

    var nodes = uiState.graph.nodes || [];
    var edges = uiState.graph.edges || [];
    var posMap = {};
    for (var n = 0; n < nodes.length; n++) posMap[nodes[n].code] = getNodePos(nodes[n].code, n);

    var edgeSvg = edges.map(function (ed) {
      var p1 = posMap[ed.src] || { x: 80, y: 120 };
      var p2 = posMap[ed.dst] || { x: 300, y: 120 };
      var x1 = p1.x + 166;
      var y1 = p1.y + 28;
      var x2 = p2.x;
      var y2 = p2.y + 28;
      var isBackEdge = ed.src === "P-C" && ed.dst === "P-A";
      var isExcludedEdge = Boolean(excludedSet[ed.src]);
      var stroke = isExcludedEdge ? "#94a3b8" : (isBackEdge ? "#a61c1c" : "#1d4e89");
      var dash = isExcludedEdge || isBackEdge ? ' stroke-dasharray="5 4"' : "";
      if (isBackEdge) {
        var pathD = "M " + (p1.x + 75) + " " + (p1.y + 58) + " C " + (p1.x + 20) + " " + (p1.y + 112) + ", " + (p2.x + 110) + " " + (p2.y + 112) + ", " + (p2.x + 75) + " " + (p2.y + 58);
        return (
          '<path d="' + pathD + '" fill="none" stroke="' + stroke + '" stroke-width="1.8"' + dash + ' marker-end="url(#s16-arrow-warn)"/>' +
          '<text x="' + Math.round((p1.x + p2.x) / 2 + 55) + '" y="' + (p1.y + 98) + '" font-size="11" fill="#a61c1c">цикл прерван (×' + escapeHtml(ed.decay) + ')</text>'
        );
      }
      var mx = Math.round((x1 + x2) / 2);
      var my = Math.round((y1 + y2) / 2) - 6;
      return (
        '<line x1="' + x1 + '" y1="' + y1 + '" x2="' + x2 + '" y2="' + y2 + '" stroke="' + stroke + '" stroke-width="1.8"' + dash + ' marker-end="url(#s16-arrow)"/>' +
        '<text x="' + mx + '" y="' + my + '" text-anchor="middle" font-size="11" fill="#4b5a6b">×' + escapeHtml(ed.decay) + '</text>'
      );
    }).join("");

    var nodeSvg = nodes.map(function (nd) {
      var pos = posMap[nd.code];
      var sc = uiState.analysis_state === "has_links" ? scopeMap[nd.code] : null;
      var isExcluded = Boolean(excludedSet[nd.code]);
      var isSelected = uiState.selected_code === nd.code;
      var fill = isExcluded ? "#f0f3f7" : (sc ? "#e8f0fa" : "#ffffff");
      var stroke = isSelected ? "#1d4e89" : (isExcluded ? "#94a3b8" : "#64748b");
      var sw = isSelected ? "2.4" : "1.3";
      var dash = isExcluded ? ' stroke-dasharray="4 3"' : "";
      var humanTitle = getNodeDisplayName(nd.code, nd.name);
      var subLabel = isExcluded ? "предшественник (вне обхода)" : (sc ? ("уверенность " + sc.confidence.toFixed(2)) : "вне охвата");
      return (
        '<g class="s16-node" data-select-node="' + escapeHtml(nd.code) + '" style="cursor:pointer;">' +
          '<rect x="' + pos.x + '" y="' + pos.y + '" width="166" height="58" rx="6" fill="' + fill + '" stroke="' + stroke + '" stroke-width="' + sw + '"' + dash + '/>' +
          '<text x="' + (pos.x + 10) + '" y="' + (pos.y + 23) + '" font-size="11.5" font-weight="600" fill="#1a232e">' + escapeHtml(humanTitle) + '</text>' +
          '<text x="' + (pos.x + 10) + '" y="' + (pos.y + 42) + '" font-size="10.5" fill="#4b5a6b">' + escapeHtml(subLabel) + '</text>' +
        '</g>'
      );
    }).join("");

    return (
      '<svg viewBox="0 0 900 310" width="900" height="310" role="img" aria-label="Граф процессов S-16">' +
        '<defs>' +
          '<marker id="s16-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">' +
            '<path d="M 0 0 L 10 5 L 0 10 z" fill="#1d4e89"/>' +
          '</marker>' +
          '<marker id="s16-arrow-warn" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">' +
            '<path d="M 0 0 L 10 5 L 0 10 z" fill="#a61c1c"/>' +
          '</marker>' +
        '</defs>' +
        edgeSvg +
        nodeSvg +
      '</svg>'
    );
  }

  function renderPanelHtml() {
    var scope = uiState.analysis_state === "has_links" ? computeForwardScope(uiState.graph, uiState.graph.seed_codes) : [];
    var effects = getActiveEffects(scope);
    var z = clampZoom(uiState.zoom);
    var tf = "translate(" + Math.round(uiState.pan_x) + "px," + Math.round(uiState.pan_y) + "px) scale(" + (z / 100).toFixed(2) + ")";

    var stateBadgeMap = {
      has_links: { cls: "s16-badge-ok", text: "Есть связи между отделами (" + scope.length + ")" },
      no_links: { cls: "s16-badge-muted", text: "Изолированный процесс (0 эффектов)" },
      not_analyzed: { cls: "s16-badge-warn", text: "Имитация сбоя сервиса (анализ не выполнен)" }
    };
    var sb = stateBadgeMap[uiState.analysis_state] || stateBadgeMap.not_analyzed;

    var sideHtml = "";
    if (uiState.side_tab === "effects") {
      if (uiState.analysis_state === "not_analyzed") {
        sideHtml = '<div class="s16-notice s16-notice-warn">Имитация сбоя сервиса: модуль анализа временно недоступен. Снимки не сохраняются (0), события не отправляются (0).</div>';
      } else if (effects.length === 0) {
        sideHtml = '<div class="s16-notice">Изолированный процесс: связанных отделов не найдено, список текстовых эффектов строго пуст (0 записей).</div>';
      } else {
        sideHtml = effects.map(function (ef) {
          var humanTitle = getNodeDisplayName(ef.code);
          return (
            '<div class="s16-card-item">' +
              '<div class="s16-item-head"><strong>' + escapeHtml(humanTitle) + '</strong><span class="s16-badge s16-badge-ok">уверенность ' + ef.confidence.toFixed(2) + '</span></div>' +
              '<div>' + escapeHtml(ef.effect_text) + '</div>' +
            '</div>'
          );
        }).join("");
      }
    } else if (uiState.side_tab === "dlp") {
      var dlp = uiState.dlp_result;
      var dlpCls = dlp.ok ? "s16-notice-ok" : "s16-notice-warn";
      sideHtml = (
        '<div class="s16-field">' +
          '<label class="s16-label" for="s16-dlp-input">Текст документа (проверка ACL S-01 + DLP 152-ФЗ)</label>' +
          '<textarea id="s16-dlp-input" class="s16-textarea">' + escapeHtml(uiState.dlp_input) + '</textarea>' +
        '</div>' +
        '<div class="s16-inline-row">' +
          '<label class="s16-check"><input type="checkbox" data-action="toggle-acl"' + (uiState.has_s01_access ? " checked" : "") + '> Есть доступ ACL S-01</label>' +
          '<button type="button" class="s16-btn" data-action="run-dlp" data-primary-action="1">Проверить DLP</button>' +
        '</div>' +
        '<div class="s16-notice ' + dlpCls + '" data-dlp-status="' + escapeHtml(dlp.http_status) + '">' +
          '<strong>HTTP ' + escapeHtml(dlp.http_status) + '</strong>' +
          (dlp.error_code ? ' · <code>' + escapeHtml(dlp.error_code) + '</code>' : '') +
          ' — ' + escapeHtml(dlp.message) +
        '</div>'
      );
    } else {
      sideHtml = uiState.audit_entries.map(function (a) {
        return (
          '<div class="s16-card-item">' +
            '<div class="s16-item-head"><strong>' + escapeHtml(a.stage) + '</strong><span>' + escapeHtml(a.ts) + '</span></div>' +
            '<div>Актор: <code>' + escapeHtml(a.actor) + '</code> · Документ: <code>' + escapeHtml(a.doc_id) + '</code></div>' +
            '<div>Состояние: <code>' + escapeHtml(a.result_state) + '</code> · SHA: <code>' + escapeHtml(a.graph_state_sha256) + '</code> → <code>' + escapeHtml(a.result_sha256) + '</code></div>' +
          '</div>'
        );
      }).join("");
    }

    var toolbarHtml = (
      '<div class="s16-zoom-bar" data-s16-zoom-toolbar="1">' +
        '<button type="button" class="s16-btn" data-action="zoom-out" title="Уменьшить">−</button>' +
        '<span class="s16-zoom-val" data-zoom-value="1">' + z + '%</span>' +
        '<button type="button" class="s16-btn" data-action="zoom-in" title="Увеличить">+</button>' +
        '<button type="button" class="s16-btn" data-action="zoom-fit">По экрану</button>' +
        '<button type="button" class="s16-btn" data-action="zoom-fullscreen" data-primary-action="1">' + (uiState.fullscreen ? "Свернуть" : "Во весь экран") + '</button>' +
      '</div>'
    );

    var viewportHtml = (
      '<div class="s16-viewport" data-s16-viewport="1">' +
        '<div class="s16-stage" style="transform:' + tf + ';transform-origin:0 0;">' +
          renderGraphSvgHtml(scope) +
        '</div>' +
      '</div>'
    );

    var modalHtml = uiState.fullscreen ? (
      '<div class="s16-modal-backdrop" data-s16-fullscreen="1">' +
        '<div class="s16-modal">' +
          '<div class="s16-modal-head"><strong>Граф процессов S-16 — полноэкранный режим</strong>' + toolbarHtml + '</div>' +
          viewportHtml +
        '</div>' +
      '</div>'
    ) : "";

    return (
      '<section id="frontier-s16-panel" class="s16-root" aria-label="Граф процессов S-16">' +
        '<div class="s16-head">' +
          '<div class="s16-head-left">' +
            '<h2 class="s16-title">Граф процессов S-16 (ТЗ №39)</h2>' +
            '<span class="s16-badge ' + sb.cls + '">' + escapeHtml(sb.text) + '</span>' +
            '<span class="s16-badge s16-badge-muted" data-no-s38-sub="1">Не подменяет оргпрогноз S-38</span>' +
          '</div>' +
          '<div class="s16-state-switch">' +
            '<button type="button" class="s16-btn' + (uiState.analysis_state === "has_links" ? " is-active" : "") + '" data-set-state="has_links">Есть связи между отделами</button>' +
            '<button type="button" class="s16-btn' + (uiState.analysis_state === "no_links" ? " is-active" : "") + '" data-set-state="no_links">Изолированный процесс</button>' +
            '<button type="button" class="s16-btn' + (uiState.analysis_state === "not_analyzed" ? " is-active" : "") + '" data-set-state="not_analyzed">Имитация сбоя сервиса</button>' +
            '<button type="button" class="s16-btn" data-action="example-step">Показать на примере</button>' +
            '<button type="button" class="s16-btn s16-btn-primary" data-action="recompute" data-primary-action="1">Пересчитать</button>' +
          '</div>' +
        '</div>' +
        '<div class="s16-why-bar" data-s16-why="1"><strong>Зачем это нужно:</strong> показывает, какие смежные отделы затронет изменение документа до его утверждения — без ручного поиска и без утечки ПДн.</div>' +
        (uiState.example_step > 0
          ? '<div class="s16-example-bar" data-s16-example-step="' + uiState.example_step + '"><span>' + escapeHtml(EXAMPLE_SCENARIO_STEPS[uiState.example_step - 1].text) + '</span><span class="s16-inline-row"><button type="button" class="s16-btn" data-action="example-step">' + (uiState.example_step < EXAMPLE_SCENARIO_STEPS.length ? 'Следующий шаг' : 'Повторить пример') + '</button><button type="button" class="s16-btn" data-action="example-reset">Скрыть</button></span></div>'
          : '') +
        '<div class="s16-grid">' +
          '<div class="s16-canvas-card">' +
            '<div class="s16-canvas-head"><span>Прямой обход (разрыв циклов, ромб, 0 снимков)</span>' + toolbarHtml + '</div>' +
            viewportHtml +
          '</div>' +
          '<aside class="s16-side-card">' +
            '<div class="s16-tabs">' +
              '<button type="button" class="s16-tab' + (uiState.side_tab === "effects" ? " is-active" : "") + '" data-side-tab="effects">Эффекты (' + effects.length + ')</button>' +
              '<button type="button" class="s16-tab' + (uiState.side_tab === "dlp" ? " is-active" : "") + '" data-side-tab="dlp">ACL + DLP</button>' +
              '<button type="button" class="s16-tab' + (uiState.side_tab === "audit" ? " is-active" : "") + '" data-side-tab="audit">Аудит (' + uiState.audit_entries.length + ')</button>' +
            '</div>' +
            '<div class="s16-side-body">' + sideHtml + '</div>' +
          '</aside>' +
        '</div>' +
        modalHtml +
      '</section>'
    );
  }

  function injectStyles() {
    if (typeof document === "undefined" || document.getElementById("frontier-s16-styles")) return;
    var st = document.createElement("style");
    st.id = "frontier-s16-styles";
    st.textContent =
      ".s16-root{box-sizing:border-box;width:100%;max-width:100%;overflow-x:hidden;color:#1a232e;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;}" +
      ".s16-root *,.s16-root *::before,.s16-root *::after{box-sizing:border-box;}" +
      ".s16-head{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;margin-bottom:12px;}" +
      ".s16-head-left,.s16-state-switch,.s16-zoom-bar,.s16-inline-row{display:flex;align-items:center;gap:8px;flex-wrap:wrap;min-width:0;}" +
      ".s16-title{margin:0;font-size:16px;font-weight:600;}" +
      ".s16-grid{display:grid;grid-template-columns:minmax(0,2.1fr) minmax(0,1fr);gap:16px;width:100%;align-items:start;}" +
      "@media(max-width:1024px){.s16-grid{grid-template-columns:minmax(0,1fr);}}" +
      ".s16-canvas-card,.s16-side-card{background:#ffffff;border:1px solid #d5dce4;border-radius:6px;padding:12px;min-width:0;max-width:100%;overflow-wrap:anywhere;}" +
      ".s16-canvas-head{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap;margin-bottom:10px;font-size:13px;color:#4b5a6b;}" +
      ".s16-viewport{width:100%;height:340px;overflow:hidden;border:1px solid #d5dce4;border-radius:4px;background:#f7f8fa;cursor:grab;}" +
      ".s16-stage{width:900px;height:310px;}" +
      ".s16-btn{appearance:none;padding:5px 10px;border-radius:4px;border:1px solid #b8c4d1;background:#ffffff;color:#1a232e;font-size:12px;font-weight:500;cursor:pointer;white-space:nowrap;}" +
      ".s16-btn.is-active{background:#e8f0fa;border-color:#1d4e89;color:#1d4e89;font-weight:600;}" +
      ".s16-btn-primary{background:#1d4e89;border-color:#1d4e89;color:#ffffff;}" +
      ".s16-why-bar{padding:8px 12px;margin-bottom:10px;border-radius:4px;border:1px solid #d5dce4;background:#f7f8fa;font-size:13px;color:#1a232e;}" +
      ".s16-example-bar{display:flex;align-items:center;justify-content:space-between;gap:10px;flex-wrap:wrap;padding:8px 12px;margin-bottom:10px;border-radius:4px;border:1px solid #c2d6ee;background:#e8f0fa;font-size:13px;color:#1a232e;}" +
      ".s16-badge{display:inline-flex;align-items:center;padding:2px 8px;border-radius:4px;font-size:12px;border:1px solid #d5dce4;}" +
      ".s16-badge-ok{background:#eaf6ee;color:#1b6b3a;border-color:#b7dfc5;}" +
      ".s16-badge-warn{background:#fdf4e3;color:#8a5300;border-color:#ead3a4;}" +
      ".s16-badge-muted{background:#f0f3f7;color:#4b5a6b;}" +
      ".s16-tabs{display:flex;gap:6px;border-bottom:1px solid #d5dce4;padding-bottom:8px;margin-bottom:10px;flex-wrap:wrap;}" +
      ".s16-tab{appearance:none;border:1px solid transparent;background:transparent;padding:4px 9px;border-radius:4px;font-size:12px;color:#4b5a6b;cursor:pointer;}" +
      ".s16-tab.is-active{background:#e8f0fa;color:#1d4e89;border-color:#c2d6ee;font-weight:600;}" +
      ".s16-card-item{border:1px solid #d5dce4;border-radius:4px;padding:8px 10px;margin-bottom:8px;background:#f7f8fa;font-size:13px;}" +
      ".s16-item-head{display:flex;justify-content:space-between;gap:8px;margin-bottom:4px;flex-wrap:wrap;}" +
      ".s16-notice{padding:8px 10px;border-radius:4px;border:1px solid #d5dce4;background:#f0f3f7;font-size:13px;}" +
      ".s16-notice-ok{background:#eaf6ee;border-color:#b7dfc5;color:#1b6b3a;}" +
      ".s16-notice-warn{background:#fdf4e3;border-color:#ead3a4;color:#8a5300;}" +
      ".s16-field{display:flex;flex-direction:column;gap:4px;margin-bottom:8px;}" +
      ".s16-label{font-size:12px;font-weight:600;color:#4b5a6b;}" +
      ".s16-textarea{width:100%;min-height:72px;padding:6px 8px;border:1px solid #b8c4d1;border-radius:4px;font-family:inherit;font-size:13px;}" +
      ".s16-modal-backdrop{position:fixed;inset:0;background:rgba(26,35,46,0.55);z-index:9999;display:flex;align-items:center;justify-content:center;padding:16px;}" +
      ".s16-modal{width:95vw;height:90vh;background:#ffffff;border:1px solid #b8c4d1;border-radius:6px;padding:14px;display:flex;flex-direction:column;gap:10px;}" +
      ".s16-modal .s16-viewport{flex:1 1 auto;height:auto;}" +
      ".s16-modal-head{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;}";
    document.head.appendChild(st);
  }

  function mount(containerEl) {
    if (typeof document === "undefined") return null;
    injectStyles();
    var host = containerEl || document.getElementById("frontier-s16-host");
    if (!host) {
      host = document.createElement("div");
      host.id = "frontier-s16-host";
      (document.querySelector("main") || document.body).appendChild(host);
    }

    function render() {
      host.innerHTML = renderPanelHtml();
    }

    var drag = null;
    host.addEventListener("pointerdown", function (ev) {
      var vp = ev.target && ev.target.closest ? ev.target.closest("[data-s16-viewport='1']") : null;
      if (!vp) return;
      drag = { sx: ev.clientX, sy: ev.clientY, ox: uiState.pan_x, oy: uiState.pan_y };
    });
    host.addEventListener("pointermove", function (ev) {
      if (!drag) return;
      uiState.pan_x = drag.ox + (ev.clientX - drag.sx);
      uiState.pan_y = drag.oy + (ev.clientY - drag.sy);
      var stages = host.querySelectorAll(".s16-stage");
      var tf = "translate(" + Math.round(uiState.pan_x) + "px," + Math.round(uiState.pan_y) + "px) scale(" + (clampZoom(uiState.zoom) / 100).toFixed(2) + ")";
      for (var i = 0; i < stages.length; i++) stages[i].style.transform = tf;
    });
    host.addEventListener("pointerup", function () { drag = null; });
    host.addEventListener("pointercancel", function () { drag = null; });

    host.addEventListener("click", function (ev) {
      var t = ev.target && ev.target.closest ? ev.target.closest("[data-action],[data-set-state],[data-side-tab],[data-select-node]") : null;
      if (!t) return;
      if (t.hasAttribute("data-set-state")) {
        setAnalysisState(t.getAttribute("data-set-state"));
        render();
        return;
      }
      if (t.hasAttribute("data-side-tab")) {
        uiState.side_tab = t.getAttribute("data-side-tab");
        render();
        return;
      }
      if (t.hasAttribute("data-select-node")) {
        uiState.selected_code = t.getAttribute("data-select-node");
        render();
        return;
      }
      var act = t.getAttribute("data-action");
      if (act === "zoom-in") { uiState.zoom = clampZoom(uiState.zoom + 20); render(); }
      else if (act === "zoom-out") { uiState.zoom = clampZoom(uiState.zoom - 20); render(); }
      else if (act === "zoom-fit") { uiState.zoom = 100; uiState.pan_x = 0; uiState.pan_y = 0; render(); }
      else if (act === "zoom-fullscreen") { uiState.fullscreen = !uiState.fullscreen; render(); }
      else if (act === "example-step") { advanceExampleScenario(); render(); }
      else if (act === "example-reset") { resetExampleScenario(); render(); }
      else if (act === "recompute") { render(); }
      else if (act === "run-dlp") {
        var ta = host.querySelector("#s16-dlp-input");
        if (ta) uiState.dlp_input = ta.value;
        uiState.dlp_result = evaluateDlpAndAcl({ has_s01_access: uiState.has_s01_access, text: uiState.dlp_input });
        render();
      }
    });

    host.addEventListener("change", function (ev) {
      if (ev.target && ev.target.getAttribute && ev.target.getAttribute("data-action") === "toggle-acl") {
        uiState.has_s01_access = Boolean(ev.target.checked);
        uiState.dlp_result = evaluateDlpAndAcl({ has_s01_access: uiState.has_s01_access, text: uiState.dlp_input });
        render();
      }
    });

    render();

    if (typeof global.fetch === "function") {
      global.fetch(CONTRACT_URL, { headers: { "Accept": "application/json" } }).then(function (r) {
        if (!r.ok) throw new Error("not_found");
        return r.json();
      }).then(function (c) {
        if (loadAcceptanceContract(c)) render();
      }).catch(function () {});
    }

    return { render: render, getState: function () { return uiState; } };
  }


  var HTTP_API_CONTRACT_VERSION = "s01_s16_http_api_contract_v1";
  var ALLOWED_STAGES = ["approval", "execution", "s38_forecast"];

  var S16_ENDPOINTS = {
    "S16-EP-01": { method: "POST", path: "/api/s16/graph/import" },
    "S16-EP-02": { method: "PATCH", path: "/api/s16/graph/nodes/:code" },
    "S16-EP-03": { method: "GET", path: "/api/s16/graph/state" },
    "S16-EP-04": { method: "POST", path: "/api/s16/analyze" }
  };

  var S16_ERROR_CODES = {
    DOCUMENT_ACCESS_DENIED_OR_NOT_FOUND: 404,
    DLP_RAW_PII_REJECTED: 422,
    AGENT_PROCESSING_FORBIDDEN: 403,
    INVALID_STAGE: 422
  };

  function buildRequestHeaders(token, idempotencyKey) {
    var h = { "Accept": "application/json", "Content-Type": "application/json" };
    if (token) h["Authorization"] = "Bearer " + String(token).trim().replace(/^Bearer\s+/i, "");
    if (idempotencyKey) h["X-Idempotency-Key"] = String(idempotencyKey);
    return h;
  }

  function parseApiEnvelope(payload) {
    if (!payload || typeof payload !== "object") {
      return { ok: false, schema_version: HTTP_API_CONTRACT_VERSION, data: null, audit_id: null, error: { code: "INVALID_RESPONSE", http_status: 500, message: "Некорректный ответ API", state_unchanged: true } };
    }
    if (payload.ok === true) {
      return { ok: true, schema_version: payload.schema_version || HTTP_API_CONTRACT_VERSION, data: payload.data || {}, audit_id: payload.audit_id || null, error: null };
    }
    if (payload.ok === false) {
      var err = payload.error && typeof payload.error === "object" ? payload.error : {};
      return {
        ok: false,
        schema_version: payload.schema_version || HTTP_API_CONTRACT_VERSION,
        data: null,
        audit_id: payload.audit_id || null,
        error: {
          code: err.code || "UNKNOWN_ERROR",
          http_status: Number(err.http_status || 400),
          message: err.message || "Операция отклонена",
          state_unchanged: err.state_unchanged !== false
        }
      };
    }
    return { ok: true, schema_version: payload.schema_version || HTTP_API_CONTRACT_VERSION, data: payload, audit_id: null, error: null };
  }

  function evaluateStage(stage) {
    if (ALLOWED_STAGES.indexOf(String(stage)) === -1) {
      return { http_status: 422, ok: false, error_code: "INVALID_STAGE", message: "Недопустимая стадия анализа S-16 (HTTP 422)." };
    }
    return { http_status: 200, ok: true, error_code: null, message: "OK" };
  }

  function hydrateGraphStateResponse(rawPayload) {
    var env = parseApiEnvelope(rawPayload);
    if (!env.ok || !env.data) return env;
    if (Array.isArray(env.data.nodes) && Array.isArray(env.data.edges)) {
      uiState.graph.nodes = env.data.nodes.slice();
      uiState.graph.edges = env.data.edges.slice();
    }
    return env;
  }

  function hydrateAnalyzeResponse(rawPayload) {
    var env = parseApiEnvelope(rawPayload);
    if (!env.ok || !env.data) return env;
    var d = env.data;
    if (d.state) setAnalysisState(d.state);
    if (Array.isArray(d.effects)) {
      for (var i = 0; i < d.effects.length; i++) {
        uiState.effects_map[d.effects[i].code] = d.effects[i].effect_text;
      }
    }
    uiState.snapshots_stored = d.snapshot_stored ? 1 : 0;
    uiState.events_emitted = Number(d.events_emitted || 0);
    uiState.org_forecast_present = Boolean(d.org_forecast_present);
    if (d.audit && typeof d.audit === "object") {
      uiState.audit_entries = [d.audit].concat(uiState.audit_entries.slice(0, 9));
    }
    return env;
  }

  global.FrontierS16ProcessGraphPanel = {
    version: "1.1.0-clear-ux",
    nodeDisplayNames: NODE_DISPLAY_NAMES,
    getNodeDisplayName: getNodeDisplayName,
    advanceExampleScenario: advanceExampleScenario,
    resetExampleScenario: resetExampleScenario,
    httpApiContractVersion: HTTP_API_CONTRACT_VERSION,
    endpoints: S16_ENDPOINTS,
    errorCodes: S16_ERROR_CODES,
    allowedStages: ALLOWED_STAGES,
    buildRequestHeaders: buildRequestHeaders,
    parseApiEnvelope: parseApiEnvelope,
    evaluateStage: evaluateStage,
    hydrateGraphStateResponse: hydrateGraphStateResponse,
    hydrateAnalyzeResponse: hydrateAnalyzeResponse,
    target_release: "dev/v0.1.0",
    escapeHtml: escapeHtml,
    clampZoom: clampZoom,
    computeForwardScope: computeForwardScope,
    evaluateDlpAndAcl: evaluateDlpAndAcl,
    setAnalysisState: setAnalysisState,
    getActiveEffects: getActiveEffects,
    loadAcceptanceContract: loadAcceptanceContract,
    renderPanelHtml: renderPanelHtml,
    getState: function () { return uiState; },
    resetForTest: function (patch) {
      uiState.graph = JSON.parse(JSON.stringify(DEFAULT_GRAPH));
      uiState.effects_map = Object.assign({}, DEFAULT_EFFECTS);
      uiState.analysis_state = "has_links";
      uiState.side_tab = "effects";
      uiState.zoom = 100;
      uiState.pan_x = 0;
      uiState.pan_y = 0;
      uiState.fullscreen = false;
      uiState.has_s01_access = true;
      Object.assign(uiState, patch || {});
      return uiState;
    },
    mount: mount
  };
})(typeof window !== "undefined" ? window : globalThis);
