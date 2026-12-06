/* FrontierDoc v66.4.0 — «Живая история МПС в графе» (ТЗ №316, Акт №342, витрина Нестора №341).
 *
 * Реализует внутри существующего раздела «Координация -> Тест-полигон МПС (1885–1913)» (STATIC_ONLY, 0 FAB, 0 новых узлов дерева):
 * 1. Интерактивную векторную SVG-карту (0 внешних библиотек, зум 50–300% / pan / pinch / fullscreen на базе window.FrontierRouteZoom)
 *    с переключением 2 видов:
 *    - Граф процессов G (128 вершин / 374 ребра): размер по числу документов, цвет по ведомству
 *      (МПС, Минфин, Госсовет, Сенат, Военное министерство), сплошные/пунктирные рёбра по достоверности, подсветка циклов.
 *    - Граф ссылок между указами (483 ребра корпуса + витринные указы): фильтры эпох (1881–1901 / 1902–1913) и подсветка Устава 1885 г. (№3055).
 * 2. Встроенную читалку подлинных текстов из /app/static/imperial_showcase_texts_v64.json:
 *    переключатель «Современная орфография / Подлинник», метаданные (даты, лаг, ведомства, Табель о рангах, URN source_ref, ссылка на скан).
 * 3. Карточку разбора D.A.R.E. («Норма FACT vs Привычка CONVENTION vs Открытый мир UNKNOWN»).
 * 4. Кнопку «Смоделировать этот процесс в Монте-Карло» — переход в 1 клик в студию «Маршруты и Монте-Карло»
 *    с подстановкой откалиброванного профиля выбранного дела из config/mps_monte_carlo_profiles_v62.json.
 *
 * Clean-Room, MIT, Public Domain до 1917 г., офлайн-режим APK (0 внешних запросов).
 */
(function () {
  "use strict";

  var VERSION = "66.4.0";

  var AGENCY_COLORS = {
    mps: { color: "#1d4ed8", label: "МПС" },
    minfin: { color: "#0f766e", label: "Минфин" },
    gossovet: { color: "#7c3aed", label: "Госсовет" },
    senate: { color: "#b45309", label: "Сенат" },
    war: { color: "#b91c1c", label: "Военное министерство" },
    other: { color: "#475569", label: "Прочие ведомства" }
  };

  var VALID_MC_PROFILES = [
    "mps_overall",
    "tariffs",
    "land_expropriation",
    "staffing",
    "charter",
    "epoch_1881_1901",
    "epoch_1902_1913"
  ];

  var FALLBACK_DECREE = {
    pszri_number: 3055,
    title: "Общий Устав российских железных дорог 1885 г. (главы)",
    approval_date: "1885-06-12",
    publication_date: "1885-07-16",
    publication_lag_days: 34,
    agencies: ["Министерство путей сообщения"],
    ranks_of_table: [],
    source_ref: "urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd",
    source_url: "https://archive.org/details/polnoesobraniezakonovrossijskojimperiit41",
    process_observation_ids: [42, 43, 44],
    basis_kinds: ["FACT"],
    dareConfig: null,
    monte_carlo_profile_id: "charter",
    text_verbatim: "ОБЩІЙ УСТАВЪ РОССІЙСКИХЪ ЖЕЛѢЗНЫХЪ ДОРОГЪ (12 іюня 1885 г.).",
    text_modern_orthography: "ОБЩИЙ УСТАВ РОССИЙСКИХ ЖЕЛЕЗНЫХ ДОРОГ (12 июня 1885 г.).",
    verbatim_truncated: true
  };

  var state = {
    showcase: null,
    topology: null,
    viewMode: "process_graph", // "process_graph" | "decree_graph"
    eraFilter: "ALL",          // "ALL" | "1881-1901" | "1902-1913"
    orthography: "modern",     // "modern" | "verbatim"
    selectedDecreeNum: 3055,
    selectedNodeId: null,
    lastLaunchedProfile: null,
    mountedInModal: false
  };

  function esc(str) {
    return String(str == null ? "" : str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function resolveProfileForDecree(decree) {
    if (!decree) return "mps_overall";
    var declared = decree.monte_carlo_profile_id;
    if (declared && declared !== "mps_overall" && VALID_MC_PROFILES.indexOf(declared) !== -1) {
      return declared;
    }
    var txt = ((decree.title || "") + " " + (decree.agencies || []).join(" ")).toLowerCase();
    if (decree.pszri_number === 3055 || txt.indexOf("устав") !== -1) return "charter";
    if (txt.indexOf("тариф") !== -1 || txt.indexOf("финанс") !== -1 || txt.indexOf("сбор") !== -1) return "tariffs";
    if (txt.indexOf("отчужд") !== -1 || txt.indexOf("земел") !== -1 || txt.indexOf("отвод") !== -1) return "land_expropriation";
    if (txt.indexOf("штат") !== -1 || txt.indexOf("служащ") !== -1 || txt.indexOf("нашив") !== -1 || txt.indexOf("учебн") !== -1) return "staffing";
    var yr = Number(String(decree.approval_date || "1890").slice(0, 4));
    if (yr >= 1902) return "epoch_1902_1913";
    if (yr >= 1881) return "epoch_1881_1901";
    return "mps_overall";
  }

  function getDocuments() {
    if (state.showcase && Array.isArray(state.showcase.documents) && state.showcase.documents.length > 0) {
      return state.showcase.documents;
    }
    return [FALLBACK_DECREE];
  }

  function findDecree(num) {
    var docs = getDocuments();
    for (var i = 0; i < docs.length; i++) {
      if (Number(docs[i].pszri_number) === Number(num)) return docs[i];
    }
    return docs[0];
  }

  function buildProcessGraphSvg(topology, selectedNodeId) {
    var pg = topology && topology.process_graph ? topology.process_graph : { nodes: [], edges: [] };
    var allNodes = pg.nodes || [];
    var allEdges = pg.edges || [];
    var nodeById = {};
    for (var ni = 0; ni < allNodes.length; ni++) nodeById[allNodes[ni].id] = allNodes[ni];
    var picked = {};
    var visibleNodes = [];
    // Include connected cycle pairs first so return loops are always visible
    for (var ci = 0; ci < allEdges.length && visibleNodes.length < 16; ci++) {
      var ce = allEdges[ci];
      if (!ce.cycle || !nodeById[ce.source] || !nodeById[ce.target]) continue;
      if (!picked[ce.source]) { picked[ce.source] = true; visibleNodes.push(nodeById[ce.source]); }
      if (!picked[ce.target] && visibleNodes.length < 16) { picked[ce.target] = true; visibleNodes.push(nodeById[ce.target]); }
    }
    for (var hi = 0; hi < allNodes.length && visibleNodes.length < 28; hi++) {
      if (!picked[allNodes[hi].id]) { picked[allNodes[hi].id] = true; visibleNodes.push(allNodes[hi]); }
    }
    var visibleIds = {};
    var positions = {};
    var cx = 480, cy = 230;

    for (var i = 0; i < visibleNodes.length; i++) {
      var n = visibleNodes[i];
      visibleIds[n.id] = true;
      var ring = i < 8 ? 110 : (i < 18 ? 190 : 255);
      var countInRing = i < 8 ? 8 : (i < 18 ? 10 : Math.max(1, visibleNodes.length - 18));
      var idxInRing = i < 8 ? i : (i < 18 ? i - 8 : i - 18);
      var angle = (idxInRing / countInRing) * Math.PI * 2 - Math.PI / 2;
      positions[n.id] = {
        x: Math.round(cx + Math.cos(angle) * ring * 1.45),
        y: Math.round(cy + Math.sin(angle) * ring * 0.78)
      };
    }

    var edgeSvg = allEdges
      .filter(function (e) { return visibleIds[e.source] && visibleIds[e.target]; })
      .sort(function (a, b) { return (b.cycle ? 1 : 0) - (a.cycle ? 1 : 0); })
      .slice(0, 90)
      .map(function (e) {
        var a = positions[e.source], b = positions[e.target];
        var isCycle = Boolean(e.cycle);
        var dashed = isCycle || Number(e.confidence || 0.85) < 0.8;
        var stroke = isCycle ? "#dc2626" : "#94a3b8";
        var dashAttr = dashed ? ' stroke-dasharray="5,4"' : "";
        return '<line class="lh-edge' + (isCycle ? ' lh-cycle' : '') + '" x1="' + a.x + '" y1="' + a.y +
          '" x2="' + b.x + '" y2="' + b.y + '" stroke="' + stroke + '" stroke-width="' + (isCycle ? '2' : '1.2') + '"' + dashAttr + ' />';
      }).join("");

    var nodeSvg = visibleNodes.map(function (n) {
      var p = positions[n.id];
      var r = Math.min(24, Math.max(9, 8 + Math.round(Math.sqrt(n.doc_count || 1) * 3)));
      var ag = AGENCY_COLORS[n.agency] || AGENCY_COLORS.other;
      var sel = n.id === selectedNodeId ? ' stroke="#0f172a" stroke-width="3"' : ' stroke="#ffffff" stroke-width="1.5"';
      var shortLbl = String(n.label || n.id).slice(0, 22);
      return '<g class="lh-node" data-lh-node="' + esc(n.id) + '" transform="translate(' + p.x + ',' + p.y + ')" style="cursor:pointer;">' +
        '<circle r="' + r + '" fill="' + ag.color + '"' + sel + '></circle>' +
        '<text y="' + (r + 12) + '" text-anchor="middle" font-size="10" fill="#1e293b">' + esc(shortLbl) + '</text>' +
        '<title>' + esc(n.label + " (" + ag.label + ", наблюдений: " + n.doc_count + ")") + '</title>' +
        '</g>';
    }).join("");

    return '<svg id="fd-lh-svg" class="studio-svg lh-svg" viewBox="0 0 960 460" role="img" aria-label="SVG-карта графа процессов МПС">' +
      edgeSvg + nodeSvg + '</svg>';
  }

  function buildDecreeGraphSvg(topology, eraFilter, selectedDecreeNum) {
    var dg = topology && topology.decree_graph ? topology.decree_graph : { nodes: [], edges: [] };
    var nodes = (dg.nodes || []).filter(function (n) {
      if (eraFilter === "ALL" || n.is_charter_1885) return true;
      return n.era === eraFilter;
    });
    var positions = {};
    var cx = 480, cy = 230;
    var nonCharter = nodes.filter(function (n) { return !n.is_charter_1885; });

    positions[3055] = { x: cx, y: cy };
    for (var i = 0; i < nonCharter.length; i++) {
      var angle = (i / Math.max(1, nonCharter.length)) * Math.PI * 2 - Math.PI / 2;
      var rx = i % 2 === 0 ? 250 : 350;
      var ry = i % 2 === 0 ? 135 : 185;
      positions[nonCharter[i].pszri_number] = {
        x: Math.round(cx + Math.cos(angle) * rx),
        y: Math.round(cy + Math.sin(angle) * ry)
      };
    }

    var edgeSvg = (dg.edges || [])
      .filter(function (e) { return positions[e.source] && positions[e.target]; })
      .map(function (e) {
        var a = positions[e.source], b = positions[e.target];
        return '<line class="lh-edge lh-charter-edge" x1="' + a.x + '" y1="' + a.y +
          '" x2="' + b.x + '" y2="' + b.y + '" stroke="#d97706" stroke-opacity="0.55" stroke-width="1.4" />';
      }).join("");

    var nodeSvg = nodes.map(function (n) {
      var p = positions[n.pszri_number] || { x: cx, y: cy };
      var isCharter = Boolean(n.is_charter_1885);
      var r = isCharter ? 24 : 13;
      var fill = isCharter ? "#f59e0b" : ((AGENCY_COLORS[n.agency] || AGENCY_COLORS.other).color);
      var sel = Number(n.pszri_number) === Number(selectedDecreeNum) ? ' stroke="#0f172a" stroke-width="3"' : ' stroke="#ffffff" stroke-width="1.5"';
      return '<g class="lh-node' + (isCharter ? ' lh-charter-1885' : '') + '" data-lh-decree="' + esc(n.pszri_number) +
        '" transform="translate(' + p.x + ',' + p.y + ')" style="cursor:pointer;">' +
        '<circle r="' + r + '" fill="' + fill + '"' + sel + '></circle>' +
        '<text y="4" text-anchor="middle" font-size="' + (isCharter ? '10' : '9') + '" font-weight="700" fill="#ffffff">№' + esc(n.pszri_number) + '</text>' +
        '<text y="' + (r + 12) + '" text-anchor="middle" font-size="9.5" fill="#1e293b">' + esc(n.year + (isCharter ? " Устав МПС" : "")) + '</text>' +
        '<title>' + esc("ПСЗРИ №" + n.pszri_number + " (" + n.year + "): " + n.title) + '</title>' +
        '</g>';
    }).join("");

    return '<svg id="fd-lh-svg" class="studio-svg lh-svg" viewBox="0 0 960 460" role="img" aria-label="SVG-карта ссылок между указами МПС">' +
      edgeSvg + nodeSvg + '</svg>';
  }

  function dareKindsFor(decree) {
    // Приоритет: dare_items из конфига «Лапласа» -> basis_kinds витрины -> UNKNOWN.
    var id = String(decree && decree.pszri_number);
    var docs = state.dareConfig && state.dareConfig.documents;
    if (Array.isArray(docs)) {
      var hit = null;
      for (var i = 0; i < docs.length; i++) {
        if (String(docs[i].pszri_number) === id) { hit = docs[i]; break; }
      }
      if (hit && Array.isArray(hit.dare_items) && hit.dare_items.length > 0) {
        var out = [];
        for (var j = 0; j < hit.dare_items.length; j++) {
          var k = hit.dare_items[j] && hit.dare_items[j].kind;
          if (k && out.indexOf(k) < 0) out.push(k);
        }
        if (out.length > 0) return out;
      }
    }
    if (Array.isArray(decree.basis_kinds) && decree.basis_kinds.length > 0) return decree.basis_kinds;
    return ["UNKNOWN"];
  }

  function renderDareCard(decree) {
    var kinds = dareKindsFor(decree);
    var chips = kinds.map(function (k) {
      var cls = k === "FACT" ? "lh-dare-fact" : (k === "CONVENTION" ? "lh-dare-conv" : "lh-dare-unk");
      var desc = k === "FACT"
        ? "FACT — обязательная норма закона/устава"
        : (k === "CONVENTION" ? "CONVENTION — историческая условность/привычка" : "UNKNOWN — открытый мир, требует проверки человеком");
      return '<span class="lh-dare-chip ' + cls + '">' + esc(desc) + '</span>';
    }).join(" ");
    var profileId = resolveProfileForDecree(decree);
    return '<div class="lh-dare-card" id="fd-lh-dare-card">' +
      '<strong>Разбор D.A.R.E. («Норма vs Привычка»)</strong>' +
      '<div class="lh-dare-chips">' + chips + '</div>' +
      '<div class="lh-dare-action">' +
      '<button type="button" id="fd-lh-launch-mc" class="fd-mps-btn primary" data-lh-mc-profile="' + esc(profileId) + '">Смоделировать этот процесс в Монте-Карло (' + esc(profileId) + ')</button>' +
      '</div></div>';
  }

  function renderReaderHtml(decree) {
    var bodyText = state.orthography === "verbatim"
      ? (decree.text_verbatim || decree.text_modern_orthography || "")
      : (decree.text_modern_orthography || decree.text_verbatim || "");
    var lagTxt = decree.publication_lag_days != null ? (decree.publication_lag_days + " дн.") : "неизвестно (открытый мир)";
    var agenciesTxt = (decree.agencies && decree.agencies.length) ? decree.agencies.join(", ") : "не указано";
    var ranksTxt = (decree.ranks_of_table && decree.ranks_of_table.length) ? decree.ranks_of_table.join(", ") : "не упомянуты в фрагменте";
    var srcLink = decree.source_url
      ? '<a href="' + esc(decree.source_url) + '" target="_blank" rel="noopener noreferrer">Скан-первоисточник</a>'
      : "—";

    return '<section id="fd-lh-reader" class="lh-reader" aria-label="Встроенная читалка указов МПС">' +
      '<div class="lh-reader-head">' +
      '<div><strong>ПСЗРИ №' + esc(decree.pszri_number) + '</strong> — ' + esc(decree.title) + '</div>' +
      '<div class="lh-ortho-switch">' +
      '<button type="button" class="fd-mps-btn' + (state.orthography === "modern" ? " primary" : "") + '" data-lh-ortho="modern">Современная орфография</button>' +
      '<button type="button" class="fd-mps-btn' + (state.orthography === "verbatim" ? " primary" : "") + '" data-lh-ortho="verbatim">Подлинник</button>' +
      '</div></div>' +
      '<div class="lh-reader-meta">' +
      'Утверждён: ' + esc(decree.approval_date || "—") + ' · Распубликован: ' + esc(decree.publication_date || "—") + ' · Лаг: <strong>' + esc(lagTxt) + '</strong><br/>' +
      'Ведомства: ' + esc(agenciesTxt) + ' · Табель о рангах: ' + esc(ranksTxt) + '<br/>' +
      'URN: <code>' + esc(decree.source_ref || "") + '</code> · ' + srcLink +
      '</div>' +
      renderDareCard(decree) +
      '<pre class="lh-reader-text" id="fd-lh-reader-text">' + esc(bodyText) + '</pre>' +
      '</section>';
  }

  function renderPanelHtml() {
    var stats = state.topology && state.topology.stats
      ? state.topology.stats
      : { process_vertices: 128, process_edges: 374, process_cycle_edges: 0, crossref_corpus_edges_total: 483, showcase_decrees: getDocuments().length };
    var docs = getDocuments();
    var selectedDecree = findDecree(state.selectedDecreeNum);
    var svgMarkup = state.viewMode === "decree_graph"
      ? buildDecreeGraphSvg(state.topology, state.eraFilter, selectedDecree.pszri_number)
      : buildProcessGraphSvg(state.topology, state.selectedNodeId);

    var eraControls = state.viewMode === "decree_graph"
      ? '<div class="lh-era-bar">' +
        '<span>Эпоха:</span>' +
        '<button type="button" class="fd-mps-btn' + (state.eraFilter === "ALL" ? " primary" : "") + '" data-lh-era="ALL">Все</button>' +
        '<button type="button" class="fd-mps-btn' + (state.eraFilter === "1881-1901" ? " primary" : "") + '" data-lh-era="1881-1901">1881–1901</button>' +
        '<button type="button" class="fd-mps-btn' + (state.eraFilter === "1902-1913" ? " primary" : "") + '" data-lh-era="1902-1913">1902–1913</button>' +
        '<span class="lh-charter-badge">Золотой узел: Устав 1885 г. (№3055)</span>' +
        '</div>'
      : '<div class="lh-legend">' +
        Object.keys(AGENCY_COLORS).map(function (k) {
          return '<span class="lh-leg-item"><i style="background:' + AGENCY_COLORS[k].color + '"></i>' + AGENCY_COLORS[k].label + '</span>';
        }).join("") +
        '<span class="lh-leg-item"><i style="background:#dc2626"></i>Циклы возврата</span>' +
        '</div>';

    var decreeOpts = docs.map(function (d) {
      return '<option value="' + esc(d.pszri_number) + '"' + (Number(d.pszri_number) === Number(selectedDecree.pszri_number) ? ' selected' : '') + '>' +
        '№' + esc(d.pszri_number) + ' (' + esc(String(d.approval_date || "").slice(0, 4)) + ') — ' + esc(String(d.title || "").slice(0, 65)) + '</option>';
    }).join("");

    return '<section id="fd-mps-living-history" class="lh-wrap" aria-label="Живая история МПС в графе">' +
      '<div class="lh-top">' +
      '<strong>Живая история МПС в графе (v66.4.0)</strong>' +
      '<span>Граф G: ' + stats.process_vertices + ' вершин / ' + stats.process_edges + ' рёбер · Корпус ссылок: ' + stats.crossref_corpus_edges_total + ' рёбер · Витрина: ' + docs.length + ' указов</span>' +
      '</div>' +
      '<div class="lh-controls">' +
      '<button type="button" class="fd-mps-btn' + (state.viewMode === "process_graph" ? " primary" : "") + '" data-lh-view="process_graph">Граф процессов G (128 / 374)</button>' +
      '<button type="button" class="fd-mps-btn' + (state.viewMode === "decree_graph" ? " primary" : "") + '" data-lh-view="decree_graph">Граф ссылок между указами (483)</button>' +
      '<select id="fd-lh-decree-select" class="lh-select" aria-label="Выбрать указ витрины">' + decreeOpts + '</select>' +
      '</div>' +
      eraControls +
      '<div class="lh-svg-host" id="fd-lh-svg-host">' + svgMarkup + '</div>' +
      renderReaderHtml(selectedDecree) +
      '</section>';
  }

  function launchMonteCarloForDecree(profileId) {
    var targetProfile = VALID_MC_PROFILES.indexOf(profileId) !== -1 ? profileId : "mps_overall";
    state.lastLaunchedProfile = targetProfile;
    if (typeof window === "undefined") return targetProfile;

    if (window.FrontierMpsPlayer && typeof window.FrontierMpsPlayer.close === "function") {
      window.FrontierMpsPlayer.close();
    }
    if (typeof document !== "undefined") {
      // Switch to existing «Маршруты и Монте-Карло» screen without adding new nav nodes
      var railBtns = document.querySelectorAll(".rail-item, button");
      for (var i = 0; i < railBtns.length; i++) {
        if (railBtns[i].textContent && railBtns[i].textContent.indexOf("Маршруты и Монте-Карло") !== -1) {
          railBtns[i].click();
          break;
        }
      }
      var applyNow = function () {
        if (window.FrontierRouteStudio && typeof window.FrontierRouteStudio.applyMcProfile === "function") {
          window.FrontierRouteStudio.applyMcProfile(targetProfile, "assisted");
          return true;
        }
        return false;
      };
      if (!applyNow()) {
        setTimeout(applyNow, 80);
      }
    }
    return targetProfile;
  }

  function injectStyles() {
    if (typeof document === "undefined" || document.getElementById("fd-lh-styles")) return;
    var css = [
      ".lh-wrap{margin-top:14px;padding:12px;border:1px solid #cbd5e1;border-radius:10px;background:#f8fafc;color:#0f172a;}",
      ".lh-top{display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;margin-bottom:8px;font-size:12.5px;}",
      ".lh-controls,.lh-era-bar,.lh-legend{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin-bottom:8px;font-size:12px;}",
      ".lh-select{flex:1;min-width:220px;padding:5px 8px;border-radius:8px;border:1px solid #cbd5e1;background:#fff;font-size:12px;}",
      ".lh-leg-item{display:inline-flex;align-items:center;gap:4px;font-size:11px;color:#334155;}",
      ".lh-leg-item i{display:inline-block;width:10px;height:10px;border-radius:50%;}",
      ".lh-charter-badge{background:#fef3c7;color:#92400e;padding:3px 8px;border-radius:6px;font-weight:600;font-size:11px;}",
      ".lh-svg-host{position:relative;border:1px solid #e2e8f0;border-radius:8px;background:#ffffff;overflow:hidden;margin-bottom:10px;}",
      ".lh-svg{display:block;width:100%;height:320px;}",
      ".lh-reader{background:#ffffff;border:1px solid #e2e8f0;border-radius:8px;padding:10px 12px;}",
      ".lh-reader-head{display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;margin-bottom:6px;}",
      ".lh-ortho-switch{display:flex;gap:6px;}",
      ".lh-reader-meta{font-size:11.5px;color:#475569;margin-bottom:8px;line-height:1.5;}",
      ".lh-dare-card{background:#f8fafc;border:1px solid #bfdbfe;border-radius:8px;padding:8px 10px;margin-bottom:8px;}",
      ".lh-dare-chips{display:flex;flex-wrap:wrap;gap:6px;margin:6px 0;}",
      ".lh-dare-chip{padding:3px 8px;border-radius:6px;font-size:11px;font-weight:600;}",
      ".lh-dare-fact{background:#dcfce7;color:#166534;}",
      ".lh-dare-conv{background:#fef3c7;color:#92400e;}",
      ".lh-dare-unk{background:#e2e8f0;color:#334155;}",
      ".lh-reader-text{margin:0;max-height:240px;overflow:auto;white-space:pre-wrap;font:400 12px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;color:#0f172a;background:#f8fafc;padding:8px;border-radius:6px;border:1px solid #e2e8f0;}"
    ].join("\n");
    var st = document.createElement("style");
    st.id = "fd-lh-styles";
    st.textContent = css;
    if (document.head) { document.head.appendChild(st); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(st); }); }
  }

  function attachZoomToSvg(container) {
    if (typeof window === "undefined" || !window.FrontierRouteZoom || !container) return;
    var svgEl = container.querySelector("#fd-lh-svg");
    var host = container.querySelector("#fd-lh-svg-host");
    if (svgEl && host && svgEl.dataset.fdZoomAttached !== "1") {
      window.FrontierRouteZoom.attachZoomController(svgEl, host);
    }
  }

  function renderInto(hostEl) {
    if (!hostEl) return;
    injectStyles();
    hostEl.innerHTML = renderPanelHtml();
    attachZoomToSvg(hostEl);
  }

  function bindHostEvents(hostEl) {
    if (!hostEl || hostEl.dataset.lhBound === "1") return;
    hostEl.dataset.lhBound = "1";
    hostEl.addEventListener("click", function (ev) {
      var viewBtn = ev.target && ev.target.closest ? ev.target.closest("[data-lh-view]") : null;
      if (viewBtn) {
        state.viewMode = viewBtn.getAttribute("data-lh-view");
        renderInto(hostEl);
        return;
      }
      var eraBtn = ev.target && ev.target.closest ? ev.target.closest("[data-lh-era]") : null;
      if (eraBtn) {
        state.eraFilter = eraBtn.getAttribute("data-lh-era");
        renderInto(hostEl);
        return;
      }
      var orthoBtn = ev.target && ev.target.closest ? ev.target.closest("[data-lh-ortho]") : null;
      if (orthoBtn) {
        state.orthography = orthoBtn.getAttribute("data-lh-ortho");
        renderInto(hostEl);
        return;
      }
      var decNode = ev.target && ev.target.closest ? ev.target.closest("[data-lh-decree]") : null;
      if (decNode) {
        state.selectedDecreeNum = Number(decNode.getAttribute("data-lh-decree"));
        renderInto(hostEl);
        return;
      }
      var procNode = ev.target && ev.target.closest ? ev.target.closest("[data-lh-node]") : null;
      if (procNode) {
        state.selectedNodeId = procNode.getAttribute("data-lh-node");
        var docs = getDocuments();
        for (var i = 0; i < docs.length; i++) {
          if (docs[i].process_observation_ids && docs[i].process_observation_ids.length > 0) {
            state.selectedDecreeNum = docs[i].pszri_number;
            break;
          }
        }
        renderInto(hostEl);
        return;
      }
      var mcBtn = ev.target && ev.target.closest ? ev.target.closest("[data-lh-mc-profile]") : null;
      if (mcBtn) {
        launchMonteCarloForDecree(mcBtn.getAttribute("data-lh-mc-profile"));
      }
    });

    hostEl.addEventListener("change", function (ev) {
      var sel = ev.target && ev.target.id === "fd-lh-decree-select" ? ev.target : null;
      if (!sel) return;
      state.selectedDecreeNum = Number(sel.value);
      renderInto(hostEl);
    });
  }

  function ensureMountedInMpsModal() {
    if (typeof document === "undefined") return;
    var modal = document.getElementById("fd-mps-modal");
    if (!modal || modal.classList.contains("hidden")) return;
    var box = modal.querySelector(".fd-mps-box") || modal;
    if (box.querySelector("#fd-lh-slot")) return; // Guard against MutationObserver loop (Zed #332)
    var slot = document.createElement("div");
    slot.id = "fd-lh-slot";
    box.appendChild(slot);
    bindHostEvents(slot);
    renderInto(slot);
  }

  function loadOfflineData() {
    if (typeof fetch !== "function") return;
    fetch("/app/static/imperial_showcase_texts_v64.json")
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (j) {
        if (j && Array.isArray(j.documents)) {
          state.showcase = j;
          var slot = typeof document !== "undefined" ? document.getElementById("fd-lh-slot") : null;
          if (slot) renderInto(slot);
        }
      })
      .catch(function () {});

    // v66.4.0 (акт #357, п. «D.A.R.E. v2»): 84 метки «Лапласа» лежат в конфиге
    // config/imperial_showcase_dare_v64.json. Витрина несёт basis_kinds только у
    // 3 указов из 28, поэтому без этого файла указ №37636 и остальные показывались
    // как UNKNOWN. Читаем конфиг и предпочитаем dare_items[].kind.
    fetch("/app/static/imperial_showcase_dare_v64.json")
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (j) {
        if (j && Array.isArray(j.documents)) {
          state.dareConfig = j;
          var slot = typeof document !== "undefined" ? document.getElementById("fd-lh-slot") : null;
          if (slot) renderInto(slot);
        }
      })
      .catch(function () {});

    fetch("/app/static/mps_graph_topology_v64.json")
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (j) {
        if (j && j.process_graph) {
          state.topology = j;
          var slot = typeof document !== "undefined" ? document.getElementById("fd-lh-slot") : null;
          if (slot) renderInto(slot);
        }
      })
      .catch(function () {});
  }

  function boot() {
    loadOfflineData();
    ensureMountedInMpsModal();
    if (typeof MutationObserver !== "undefined" && typeof document !== "undefined" && !document.body.dataset.lhObsBound) {
      document.body.dataset.lhObsBound = "1";
      new MutationObserver(ensureMountedInMpsModal).observe(document.body, { childList: true, subtree: true });
    }
  }

  if (typeof window !== "undefined") {
    window.FrontierMpsLivingHistory = {
      version: VERSION,
      state: state,
      agencyColors: AGENCY_COLORS,
      setShowcaseData: function (s) { state.showcase = s; },
      setTopologyData: function (t) { state.topology = t; },
      resolveProfileForDecree: resolveProfileForDecree,
      buildProcessGraphSvg: buildProcessGraphSvg,
      buildDecreeGraphSvg: buildDecreeGraphSvg,
      renderPanelHtml: renderPanelHtml,
      launchMonteCarloForDecree: launchMonteCarloForDecree,
      ensureMountedInMpsModal: ensureMountedInMpsModal
    };
    if (typeof document !== "undefined") {
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
      else boot();
    }
  }
})();
