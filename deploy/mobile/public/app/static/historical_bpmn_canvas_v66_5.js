/* FrontierDoc v66.5.0 — Живой холст BPMN 2.0 по исторической переписке (ТЗ №813, Контур 2).
 *
 * Опора строго на встроенный Rust/WASM-движок /app/static/board-core/board_core_bg.wasm (MiroBoard v0.15.0):
 * - import_bpmn_xml -> validate_bpmn -> живая отрисовка дорожек Табеля о рангах и узлов в SVG
 * - Прогон Монте-Карло: simulate_bpmn_seed_string (квантили p50/p90 и подсветка бутылочного горлышка по ролям)
 * - Экспорт: export_bpmn_xml -> скачивание .bpmn с полным round-trip
 * - 28 указов ПСЗРИ + 7 профилей Монте-Карло, загрузка из /api/bpms/historical/:num/bpmn ->
 *   /app/static/bpmn/pszri_<num>.bpmn -> детерминированная офлайн-сборка по correspondence_by_rank_v64_3.json.
 * - Строго DESIGN.md, Calm UI B+, 0 CDN, 0 FAB, 0 градиентов, 0 box-shadow, 0 эмодзи, 0 дублей class, 390px/1440px.
 * Clean-Room, MIT.
 */
(function () {
  "use strict";

  var PROFILE_CATALOG = [
    { id: "charter", label: "Уставы и положения (charter)", minDays: 2, modeDays: 5, maxDays: 14, allowProb: 0.78 },
    { id: "land_expropriation", label: "Отчуждение земель (land_expropriation)", minDays: 3, modeDays: 7, maxDays: 18, allowProb: 0.72 },
    { id: "tariffs", label: "Тарифы и сметы (tariffs)", minDays: 1, modeDays: 4, maxDays: 10, allowProb: 0.80 },
    { id: "staffing", label: "Штаты и чины (staffing)", minDays: 1, modeDays: 3, maxDays: 8, allowProb: 0.85 },
    { id: "military_transport", label: "Воинские перевозки (military_transport)", minDays: 1, modeDays: 2, maxDays: 6, allowProb: 0.88 },
    { id: "safety_oversight", label: "Технический надзор (safety_oversight)", minDays: 1, modeDays: 3, maxDays: 9, allowProb: 0.82 },
    { id: "general_admin", label: "Общее делопроизводство (general_admin)", minDays: 1, modeDays: 3, maxDays: 7, allowProb: 0.84 }
  ];

  var ROLE_LABELS = {
    senate: "Правительствующий Сенат (I–II кл.)",
    minister_mps: "Министр путей сообщения (II кл.)",
    minister_finance: "Министр финансов (II кл.)",
    dept_director_mps: "Директор департамента МПС (IV кл.)",
    governor: "Губернатор (IV кл.)",
    provincial_security_military: "Губернское управление / Военное ведомство (IV–V кл.)",
    railway_chief: "Начальник дороги (V кл.)",
    track_service_chief: "Начальник службы пути (VI кл.)",
    junction_station_chief: "Начальник узловой станции (IX кл.)",
    collegiate_registrar: "Коллежский регистратор (XIV кл.)",
    digital_assistant: "Цифровой ассистент (Без класса)"
  };

  var DAY_MS = 86400000;
  var wasmModulePromise = null;
  var injectedBoardCore = null;

  var state = {
    open: false,
    loading: false,
    selectedKey: "decree:3055",
    correspondence: [],
    xmlSource: "none",
    rawXml: "",
    model: null,
    lanes: [],
    validation: null,
    simulation: null,
    bottleneckRole: null,
    lastExportedXml: "",
    error: null,
    meta: null
  };

  function escapeHtml(value) {
    return String(value === null || value === undefined ? "" : value)
      .replace(/\u0000/g, "")
      .replace(/[\u202A-\u202E\u2066-\u2069]/g, "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function escapeXml(value) {
    return escapeHtml(value);
  }

  function getRoleLabel(roleId) {
    return ROLE_LABELS[roleId] || String(roleId || "Ведомство МПС");
  }

  function getProfileSpec(profileId) {
    for (var i = 0; i < PROFILE_CATALOG.length; i++) {
      if (PROFILE_CATALOG[i].id === profileId) return PROFILE_CATALOG[i];
    }
    return PROFILE_CATALOG[0];
  }

  function formatDurationDays(ms) {
    var n = Number(ms);
    if (!isFinite(n) || n < 0) return "0.0 дн.";
    var days = n / DAY_MS;
    return days.toFixed(2) + " дн. (" + Math.round(n / 3600000) + " ч)";
  }

  /* Ленивая загрузка встроенного /app/static/board-core/board_core_bg.wasm (v0.15.0). */
  function loadBoardCore() {
    if (injectedBoardCore) return Promise.resolve(injectedBoardCore);
    if (wasmModulePromise) return wasmModulePromise;
    var base = "/app/static/board-core/";
    wasmModulePromise = import(base + "board_core.js")
      .then(function (mod) {
        return Promise.resolve(mod.default(base + "board_core_bg.wasm")).then(function () {
          return mod;
        });
      })
      .catch(function (err) {
        wasmModulePromise = null;
        throw err;
      });
    return wasmModulePromise;
  }

  /* Извлечение дорожек <laneSet><lane id=... name=...><flowNodeRef> из BPMN 2.0 XML. */
  function parseLanesFromXml(xml) {
    var lanes = [];
    if (typeof xml !== "string" || !xml) return lanes;
    var laneRe = /<(?:[a-z0-9_-]+:)?lane\b([^>]*)>([\s\S]*?)<\/(?:[a-z0-9_-]+:)?lane>/gi;
    var refRe = /<(?:[a-z0-9_-]+:)?flowNodeRef\b[^>]*>([\s\S]*?)<\/(?:[a-z0-9_-]+:)?flowNodeRef>/gi;
    var lm;
    while ((lm = laneRe.exec(xml)) !== null) {
      var attrs = lm[1] || "";
      var body = lm[2] || "";
      var idM = attrs.match(/\bid\s*=\s*["']([^"']+)["']/i);
      var nameM = attrs.match(/\bname\s*=\s*["']([^"']+)["']/i);
      var refs = [];
      var rm;
      refRe.lastIndex = 0;
      while ((rm = refRe.exec(body)) !== null) {
        var r = String(rm[1] || "").trim();
        if (r) refs.push(r);
      }
      lanes.push({
        id: idM ? idM[1] : ("Lane_" + (lanes.length + 1)),
        name: nameM ? nameM[1] : (idM ? idM[1] : ("Дорожка " + (lanes.length + 1))),
        nodeIds: refs
      });
    }
    return lanes;
  }

  /* Детерминированный BPMN 2.0 XML по записи correspondence_by_rank_v64_3.json или профилю Монте-Карло
   * (офлайн-фолбэк, когда статические .bpmn от Контура 1 ещё не развёрнуты). */
  var DECREE_READABLE_TITLES = {
    "3055": "Общий Устав российских железных дорог 1885 г.",
    "37636": "О серебряных нашивках машинистам Николаевской ж.д.",
    "5309": "Устав общества потребителей Привислянской ж.д.",
    "2605": "Устав общества Владикавказской железной дороги",
    "14193": "Высочайше утверждённое положение (№14193)",
    "1904": "Штат Сибирской воздухоплавательной роты (1904 г.)",
    "259": "Мнение Департамента государственной экономии (№259)",
    "8796": "Высочайше утверждённое положение Комитета министров (№8796)",
    "2830": "Положение Комитета по делам Царства Польского (№2830)",
    "49816": "Именной указ Сенату по Министерству юстиции (№49816)",
    "1744": "Положение Комитета министров от 2 октября 1885 г. (№1744)",
    "3056": "Высочайше утверждённое положение Военного совета (№3056)",
    "26050": "Высочайше утверждённое положение Военного совета (№26050)",
    "26051": "Высочайшее постановление по Великому княжеству Финляндскому",
    "6076": "Высочайше утверждённое мнение Государственного совета (№6076)",
    "25659": "Дополнения Устава Общества русских трубопрокатных заводов",
    "14150": "Положение Комитета министров и Департамента гос. экономии (№14150)",
    "8040": "Высочайшее повеление по Министерству финансов (1898 г.)",
    "779": "Мнение Департамента государственной экономии (№779)",
    "1007": "Положение о военных училищах (Военный совет, №1007)",
    "1218": "Сенатский указ МВД о разрешениях на перепечатку в газетах",
    "1530": "Высочайше утверждённый штат Первого кадетского корпуса",
    "2090": "Мнение Департамента государственной экономии (№2090)",
    "4007": "Положение об обязательствах с торгов между казной и частными лицами",
    "4058": "Именной указ Сенату о льготе жителям Новороссийских губерний",
    "4223": "Положение Комитета министров о мерах в Закавказском крае",
    "4616": "Положение Комитета министров о переселении черниговских казаков",
    "9100": "Высочайшее повеление по Министерству юстиции (№9100)"
  };

  function formatDecreeTitle(doc) {
    if (!doc || typeof doc !== "object") return "Исторический процесс BPMN 2.0";
    var num = doc.pszri_number != null ? String(doc.pszri_number) : "";
    if (num && Object.prototype.hasOwnProperty.call(DECREE_READABLE_TITLES, num)) {
      return DECREE_READABLE_TITLES[num];
    }
    var raw = String(doc.title || "").replace(/\s+/g, " ").trim();
    return raw || (num ? ("Указ №" + num) : "Исторический процесс BPMN 2.0");
  }

  function buildDeterministicHistoricalBpmnXml(doc, profileOverride) {
    var num = doc && doc.pszri_number ? Number(doc.pszri_number) : 3055;
    var title = (doc && doc.title) || ("Исторический процесс №" + num);
    var profId = profileOverride || (doc && doc.monte_carlo_profile_id) || "charter";
    var sender = (doc && doc.sender_role_id) || "minister_mps";
    var signatory = (doc && doc.signatory_role_id) || "senate";
    var recipients = (doc && Array.isArray(doc.recipient_role_ids) && doc.recipient_role_ids.length)
      ? doc.recipient_role_ids
      : ["governor", "railway_chief"];
    var reviewer = recipients[0] || "railway_chief";
    var minClass = (doc && typeof doc.required_min_class === "number") ? doc.required_min_class : 2;
    var sourceRef = (doc && doc.source_ref) || ("urn:pszri:historical:" + num);

    var laneRoles = [];
    var addLaneRole = function (rid) {
      if (rid && laneRoles.indexOf(rid) === -1) laneRoles.push(rid);
    };
    addLaneRole(sender);
    addLaneRole(reviewer);
    addLaneRole(signatory);
    if (laneRoles.length < 2) addLaneRole("senate");

    var nodeToRole = {
      Start_1: sender,
      Task_review: reviewer,
      Gw_rank: signatory,
      Task_sign: signatory,
      Task_escalate: "senate",
      End_1: signatory
    };
    addLaneRole("senate");

    var lanesXml = laneRoles.map(function (rid) {
      var refs = Object.keys(nodeToRole).filter(function (nid) { return nodeToRole[nid] === rid; });
      if (refs.length === 0) return "";
      return '      <bpmn:lane id="Lane_' + escapeXml(rid) + '" name="' + escapeXml(getRoleLabel(rid)) + '">\n' +
        refs.map(function (nid) { return '        <bpmn:flowNodeRef>' + escapeXml(nid) + '</bpmn:flowNodeRef>'; }).join("\n") +
        '\n      </bpmn:lane>';
    }).filter(Boolean).join("\n");

    return '<?xml version="1.0" encoding="UTF-8"?>\n' +
      '<bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="Definitions_' + escapeXml(num) + '" targetNamespace="http://frontierdoc.local/bpmn">\n' +
      '  <bpmn:process id="Process_' + escapeXml(num) + '" name="' + escapeXml(title) + '" isExecutable="true">\n' +
      '    <bpmn:documentation>source_ref=' + escapeXml(sourceRef) + '; monte_carlo_profile_id=' + escapeXml(profId) + '; required_min_class=' + escapeXml(minClass) + '</bpmn:documentation>\n' +
      '    <bpmn:laneSet id="LaneSet_' + escapeXml(num) + '">\n' + lanesXml + '\n    </bpmn:laneSet>\n' +
      '    <bpmn:startEvent id="Start_1" name="Инициация (' + escapeXml(getRoleLabel(sender)) + ')">\n' +
      '      <bpmn:outgoing>Flow_1</bpmn:outgoing>\n' +
      '    </bpmn:startEvent>\n' +
      '    <bpmn:userTask id="Task_review" name="Рассмотрение (' + escapeXml(getRoleLabel(reviewer)) + ')">\n' +
      '      <bpmn:incoming>Flow_1</bpmn:incoming>\n' +
      '      <bpmn:outgoing>Flow_2</bpmn:outgoing>\n' +
      '    </bpmn:userTask>\n' +
      '    <bpmn:exclusiveGateway id="Gw_rank" name="Проверка чина (класс &lt;= ' + escapeXml(minClass) + ')">\n' +
      '      <bpmn:incoming>Flow_2</bpmn:incoming>\n' +
      '      <bpmn:outgoing>Flow_allow</bpmn:outgoing>\n' +
      '      <bpmn:outgoing>Flow_escalate</bpmn:outgoing>\n' +
      '    </bpmn:exclusiveGateway>\n' +
      '    <bpmn:userTask id="Task_sign" name="Подпись МЧД-003 (' + escapeXml(getRoleLabel(signatory)) + ')">\n' +
      '      <bpmn:incoming>Flow_allow</bpmn:incoming>\n' +
      '      <bpmn:outgoing>Flow_end_ok</bpmn:outgoing>\n' +
      '    </bpmn:userTask>\n' +
      '    <bpmn:userTask id="Task_escalate" name="Эскалация (INSUFFICIENT_TABEL_RANK)">\n' +
      '      <bpmn:incoming>Flow_escalate</bpmn:incoming>\n' +
      '      <bpmn:outgoing>Flow_end_esc</bpmn:outgoing>\n' +
      '    </bpmn:userTask>\n' +
      '    <bpmn:endEvent id="End_1" name="Исполнено / Рассылка">\n' +
      '      <bpmn:incoming>Flow_end_ok</bpmn:incoming>\n' +
      '      <bpmn:incoming>Flow_end_esc</bpmn:incoming>\n' +
      '    </bpmn:endEvent>\n' +
      '    <bpmn:sequenceFlow id="Flow_1" sourceRef="Start_1" targetRef="Task_review" />\n' +
      '    <bpmn:sequenceFlow id="Flow_2" sourceRef="Task_review" targetRef="Gw_rank" />\n' +
      '    <bpmn:sequenceFlow id="Flow_allow" name="SIGNATURE_ALLOWED" sourceRef="Gw_rank" targetRef="Task_sign" />\n' +
      '    <bpmn:sequenceFlow id="Flow_escalate" name="INSUFFICIENT_TABEL_RANK" sourceRef="Gw_rank" targetRef="Task_escalate" />\n' +
      '    <bpmn:sequenceFlow id="Flow_end_ok" sourceRef="Task_sign" targetRef="End_1" />\n' +
      '    <bpmn:sequenceFlow id="Flow_end_esc" sourceRef="Task_escalate" targetRef="End_1" />\n' +
      '  </bpmn:process>\n' +
      '</bpmn:definitions>\n';
  }

  /* Обогащение модели параметрами распределений Монте-Карло и ролями дорожек для board_core_bg.wasm. */
  function enrichModelForSimulation(model, lanes, profileId) {
    var prof = getProfileSpec(profileId);
    var nodeToLaneName = Object.create(null);
    for (var i = 0; i < lanes.length; i++) {
      for (var j = 0; j < lanes[i].nodeIds.length; j++) {
        nodeToLaneName[lanes[i].nodeIds[j]] = lanes[i].name;
      }
    }

    var cloned = JSON.parse(JSON.stringify(model));
    var nodes = Array.isArray(cloned.nodes) ? cloned.nodes : [];
    for (var n = 0; n < nodes.length; n++) {
      var nd = nodes[n];
      if (!nd.resourceRole && nodeToLaneName[nd.id]) {
        nd.resourceRole = nodeToLaneName[nd.id];
      }
      if ((nd.type === "userTask" || nd.type === "serviceTask") && (!nd.durationMs || nd.durationMs <= 0)) {
        var mult = nd.id.toLowerCase().indexOf("escalate") !== -1 ? 1.5 : 1.0;
        nd.durationDistribution = "triangular";
        nd.durationMinMs = Math.round(prof.minDays * DAY_MS * mult);
        nd.durationModeMs = Math.round(prof.modeDays * DAY_MS * mult);
        nd.durationMaxMs = Math.round(prof.maxDays * DAY_MS * mult);
        nd.durationMs = nd.durationModeMs;
      }
    }

    var flows = Array.isArray(cloned.flows) ? cloned.flows : [];
    var bySource = Object.create(null);
    for (var f = 0; f < flows.length; f++) {
      var src = flows[f].sourceId;
      if (!bySource[src]) bySource[src] = [];
      bySource[src].push(flows[f]);
    }
    var nodeTypeById = Object.create(null);
    for (var k = 0; k < nodes.length; k++) nodeTypeById[nodes[k].id] = nodes[k].type;

    Object.keys(bySource).forEach(function (srcId) {
      if (nodeTypeById[srcId] === "xorGateway" && bySource[srcId].length >= 2) {
        var outgoing = bySource[srcId];
        // Enforce strictly ONE default flow per XOR gateway (fixes BPMN INVALID on real priv/ui/bpmn/*.bpmn)
        var existingDefaultIdx = -1;
        for (var dIdx = 0; dIdx < outgoing.length; dIdx++) {
          if (outgoing[dIdx].isDefault === true) {
            if (existingDefaultIdx === -1) {
              existingDefaultIdx = dIdx;
            } else {
              outgoing[dIdx].isDefault = false;
            }
          }
        }
        if (existingDefaultIdx === -1) {
          outgoing[0].isDefault = true;
          for (var cIdx = 1; cIdx < outgoing.length; cIdx++) {
            outgoing[cIdx].isDefault = false;
          }
        } else {
          for (var kIdx = 0; kIdx < outgoing.length; kIdx++) {
            outgoing[kIdx].isDefault = (kIdx === existingDefaultIdx);
          }
        }

        var hasProb = outgoing.some(function (fl) { return typeof fl.probability === "number"; });
        if (!hasProb) {
          outgoing[0].probability = prof.allowProb;
          var rem = Number(((1 - prof.allowProb) / (outgoing.length - 1)).toFixed(4));
          for (var idx = 1; idx < outgoing.length; idx++) {
            outgoing[idx].probability = rem;
          }
        }
      }
    });

    return cloned;
  }

  function fetchBpmnXmlForKey(key, metaDoc) {
    if (key.indexOf("profile:") === 0) {
      var profId = key.slice("profile:".length);
      var profSpec = getProfileSpec(profId);
      var syntheticDoc = {
        pszri_number: 1000 + PROFILE_CATALOG.indexOf(profSpec) + 1,
        title: "Типовой маршрут профиля: " + profSpec.label,
        monte_carlo_profile_id: profSpec.id,
        sender_role_id: "minister_mps",
        recipient_role_ids: ["governor", "railway_chief"],
        signatory_role_id: "senate",
        required_min_class: 2,
        source_ref: "urn:pszri:profile:" + profSpec.id
      };
      return Promise.resolve({
        xml: buildDeterministicHistoricalBpmnXml(syntheticDoc, profSpec.id),
        source: "profile_model",
        meta: syntheticDoc
      });
    }

    var num = Number(key.replace(/^decree:/, ""));
    var doc = metaDoc || findDecreeMeta(num) || { pszri_number: num, title: "Указ №" + num };
    if (typeof fetch !== "function") {
      return Promise.resolve({
        xml: buildDeterministicHistoricalBpmnXml(doc),
        source: "offline_correspondence_model",
        meta: doc
      });
    }

    return fetch("/api/bpms/historical/" + encodeURIComponent(String(num)) + "/bpmn", { headers: { Accept: "application/xml" } })
      .then(function (res) {
        if (!res || !res.ok) throw new Error("api_unavailable");
        return res.text();
      })
      .then(function (xml) {
        if (!xml || xml.indexOf("definitions") === -1) throw new Error("bad_api_xml");
        return { xml: xml, source: "api_bpms", meta: doc };
      })
      .catch(function () {
        return fetch("/app/static/bpmn/pszri_" + encodeURIComponent(String(num)) + ".bpmn")
          .then(function (res2) {
            if (!res2 || !res2.ok) throw new Error("static_unavailable");
            return res2.text();
          })
          .then(function (xml2) {
            if (!xml2 || xml2.indexOf("definitions") === -1) throw new Error("bad_static_xml");
            return { xml: xml2, source: "static_bpmn", meta: doc };
          })
          .catch(function () {
            return {
              xml: buildDeterministicHistoricalBpmnXml(doc),
              source: "offline_correspondence_model",
              meta: doc
            };
          });
      });
  }

  function findDecreeMeta(num) {
    var target = Number(num);
    for (var i = 0; i < state.correspondence.length; i++) {
      if (Number(state.correspondence[i].pszri_number) === target) {
        return state.correspondence[i];
      }
    }
    return null;
  }

  /* Генерация живого SVG-холста с дорожками Табеля о рангах, узлами и стрелками sequenceFlow. */
  function renderBpmnSvg(model, lanes, bottleneckRole) {
    if (!model || !Array.isArray(model.nodes) || model.nodes.length === 0) {
      return '<div class="fd-bpmn-err">Модель BPMN не содержит узлов.</div>';
    }

    var effectiveLanes = lanes && lanes.length > 0
      ? lanes.slice()
      : [{ id: "Lane_default", name: "Основной контур процесса", nodeIds: model.nodes.map(function (n) { return n.id; }) }];

    var laneIndexByNode = Object.create(null);
    for (var li = 0; li < effectiveLanes.length; li++) {
      for (var ni = 0; ni < effectiveLanes[li].nodeIds.length; ni++) {
        laneIndexByNode[effectiveLanes[li].nodeIds[ni]] = li;
      }
    }

    var laneHeaderW = 190;
    var laneH = 92;
    var colW = 165;
    var padX = 24;
    var padY = 16;

    var positions = Object.create(null);
    var totalCols = model.nodes.length;
    for (var idx = 0; idx < model.nodes.length; idx++) {
      var node = model.nodes[idx];
      var lIdx = typeof laneIndexByNode[node.id] === "number" ? laneIndexByNode[node.id] : 0;
      positions[node.id] = {
        x: laneHeaderW + padX + idx * colW + 64,
        y: padY + lIdx * laneH + laneH / 2,
        laneIdx: lIdx
      };
    }

    var svgW = Math.max(760, laneHeaderW + padX * 2 + totalCols * colW);
    var svgH = padY * 2 + effectiveLanes.length * laneH;
    var parts = [];

    parts.push('<svg class="fd-bpmn-svg" data-bpmn-svg="1" viewBox="0 0 ' + svgW + ' ' + svgH + '" width="100%" role="img" aria-label="Схема BPMN 2.0 по дорожкам Табеля о рангах">');
    parts.push('<defs><marker id="fd-bpmn-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M 0 1 L 10 5 L 0 9 z" fill="#787774"/></marker></defs>');

    // Swimlanes
    for (var s = 0; s < effectiveLanes.length; s++) {
      var lane = effectiveLanes[s];
      var ly = padY + s * laneH;
      var isBottleneck = bottleneckRole && lane.name === bottleneckRole;
      var laneBg = isBottleneck ? "#FBF3DB" : (s % 2 === 0 ? "#FFFFFF" : "#FBFBFA");
      var laneLabelColor = isBottleneck ? "#956400" : "#2F3437";
      parts.push('<g data-bpmn-lane="' + escapeXml(lane.id) + '" data-bpmn-bottleneck="' + (isBottleneck ? "true" : "false") + '">');
      parts.push('<rect x="1" y="' + ly + '" width="' + (svgW - 2) + '" height="' + laneH + '" fill="' + laneBg + '" stroke="#EAEAEA" stroke-width="1"/>');
      parts.push('<rect x="1" y="' + ly + '" width="' + laneHeaderW + '" height="' + laneH + '" fill="#FBFBFA" stroke="#EAEAEA" stroke-width="1"/>');
      parts.push('<text x="12" y="' + (ly + laneH / 2 + 4) + '" font-size="11.5" font-weight="600" fill="' + laneLabelColor + '">' + escapeXml(lane.name.slice(0, 26)) + '</text>');
      parts.push('</g>');
    }

    // Sequence flows
    var flows = Array.isArray(model.flows) ? model.flows : [];
    for (var f = 0; f < flows.length; f++) {
      var fl = flows[f];
      var p1 = positions[fl.sourceId];
      var p2 = positions[fl.targetId];
      if (!p1 || !p2) continue;
      var x1 = p1.x + 28;
      var x2 = p2.x - 28;
      var midX = Math.round((x1 + x2) / 2);
      var pathD = p1.y === p2.y
        ? ("M " + x1 + " " + p1.y + " L " + x2 + " " + p2.y)
        : ("M " + x1 + " " + p1.y + " L " + midX + " " + p1.y + " L " + midX + " " + p2.y + " L " + x2 + " " + p2.y);
      parts.push('<g data-bpmn-flow="' + escapeXml(fl.id) + '">');
      parts.push('<path d="' + pathD + '" fill="none" stroke="#787774" stroke-width="1.4" marker-end="url(#fd-bpmn-arrow)"/>');
      parts.push('</g>');
    }

    // Nodes
    for (var m = 0; m < model.nodes.length; m++) {
      var nd = model.nodes[m];
      var pos = positions[nd.id];
      var label = String(nd.name || nd.id);
      var shortLabel = label.length > 22 ? (label.slice(0, 21) + "…") : label;
      var ndBottleneck = bottleneckRole && nd.resourceRole === bottleneckRole;
      var strokeCol = ndBottleneck ? "#956400" : "#1F6C9F";
      var fillCol = ndBottleneck ? "#FBF3DB" : "#FFFFFF";

      parts.push('<g data-bpmn-node="' + escapeXml(nd.id) + '" data-bpmn-type="' + escapeXml(nd.type) + '">');
      if (nd.type === "startEvent") {
        parts.push('<circle cx="' + pos.x + '" cy="' + pos.y + '" r="16" fill="#EDF3EC" stroke="#346538" stroke-width="1.8"/>');
      } else if (nd.type === "endEvent") {
        parts.push('<circle cx="' + pos.x + '" cy="' + pos.y + '" r="16" fill="#FDEBEC" stroke="#9F2F2D" stroke-width="3"/>');
      } else if (nd.type === "xorGateway") {
        parts.push('<polygon points="' + pos.x + ',' + (pos.y - 18) + ' ' + (pos.x + 18) + ',' + pos.y + ' ' + pos.x + ',' + (pos.y + 18) + ' ' + (pos.x - 18) + ',' + pos.y + '" fill="#E1F3FE" stroke="#1F6C9F" stroke-width="1.6"/>');
        parts.push('<text x="' + pos.x + '" y="' + (pos.y + 4) + '" text-anchor="middle" font-size="12" font-weight="700" fill="#1F6C9F">X</text>');
      } else {
        parts.push('<rect x="' + (pos.x - 62) + '" y="' + (pos.y - 22) + '" width="124" height="44" rx="6" fill="' + fillCol + '" stroke="' + strokeCol + '" stroke-width="1.4"/>');
        parts.push('<text x="' + pos.x + '" y="' + (pos.y + 4) + '" text-anchor="middle" font-size="10.5" fill="#111111">' + escapeXml(shortLabel) + '</text>');
      }
      if (nd.type === "startEvent" || nd.type === "endEvent" || nd.type === "xorGateway") {
        parts.push('<text x="' + pos.x + '" y="' + (pos.y + 30) + '" text-anchor="middle" font-size="10" fill="#2F3437">' + escapeXml(shortLabel) + '</text>');
      }
      parts.push('</g>');
    }

    parts.push('</svg>');
    return parts.join("");
  }

  function injectStyles() {
    if (typeof document === "undefined" || document.getElementById("fd-v66-5-bpmn-styles")) return;
    var css = [
      ".fd-bpmn{margin:12px 0;padding:16px;border:1px solid #EAEAEA;border-radius:8px;background:#FFFFFF;color:#2F3437;font-family:-apple-system,'SF Pro Display','Helvetica Neue',Arial,sans-serif;line-height:1.6;}",
      ".fd-bpmn-hdr{display:flex;justify-content:space-between;align-items:flex-start;gap:10px;flex-wrap:wrap;padding-bottom:10px;border-bottom:1px solid #EAEAEA;margin-bottom:10px;}",
      ".fd-bpmn-title{font-size:15px;font-weight:600;color:#111111;}",
      ".fd-bpmn-sub{font-size:12px;color:#787774;font-family:'SF Mono','JetBrains Mono',ui-monospace,Menlo,monospace;word-break:break-word;margin-top:2px;}",
      ".fd-bpmn-toolbar{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin-bottom:10px;}",
      ".fd-bpmn-select{padding:6px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;color:#111111;font-size:12.5px;max-width:100%;}",
      ".fd-bpmn-btn{padding:5px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#111111;font-size:12px;cursor:pointer;white-space:nowrap;}",
      ".fd-bpmn-btn-accent{border-color:#1F6C9F;color:#1F6C9F;font-weight:600;}",
      ".fd-bpmn-btn:hover{background:#F7F6F3;}",
      ".fd-bpmn-pill{display:inline-flex;align-items:center;padding:2px 8px;border-radius:9999px;font-size:11px;font-weight:600;}",
      ".fd-bpmn-ok{background:#EDF3EC;color:#346538;}",
      ".fd-bpmn-warn{background:#FBF3DB;color:#956400;}",
      ".fd-bpmn-err{background:#FDEBEC;color:#9F2F2D;padding:8px 10px;border-radius:6px;font-size:12.5px;}",
      ".fd-bpmn-canvas-wrap{overflow-x:auto;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;padding:8px;margin-bottom:10px;}",
      ".fd-bpmn-svg{display:block;min-width:680px;height:auto;}",
      ".fd-bpmn-mc{padding:10px 12px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;font-size:12.5px;}",
      ".fd-bpmn-mc-grid{display:flex;flex-wrap:wrap;gap:12px;margin-top:6px;font-family:'SF Mono','JetBrains Mono',ui-monospace,Menlo,monospace;font-size:12px;}",
      "@media (max-width:768px){.fd-bpmn{padding:12px;}.fd-bpmn-toolbar{flex-direction:column;align-items:stretch;}}"
    ].join("\n");
    var st = document.createElement("style");
    st.id = "fd-v66-5-bpmn-styles";
    st.textContent = css;
    if (document.head) document.head.appendChild(st);
  }

  function renderPanelHtml() {
    if (!state.open) return "";

    var decreeOpts = state.correspondence.map(function (d) {
      var k = "decree:" + d.pszri_number;
      var sel = state.selectedKey === k ? " selected" : "";
      return '<option value="' + escapeHtml(k) + '"' + sel + '>Указ №' + escapeHtml(d.pszri_number) + ' · ' + escapeHtml(formatDecreeTitle(d).slice(0, 56)) + '</option>';
    }).join("");

    var profileOpts = PROFILE_CATALOG.map(function (p) {
      var k = "profile:" + p.id;
      var sel = state.selectedKey === k ? " selected" : "";
      return '<option value="' + escapeHtml(k) + '"' + sel + '>Профиль: ' + escapeHtml(p.label) + '</option>';
    }).join("");

    var validBadge = state.validation
      ? (state.validation.valid
          ? '<span class="fd-bpmn-pill fd-bpmn-ok" data-bpmn-valid="true">BPMN 2.0 VALID (board_core v0.15.0)</span>'
          : '<span class="fd-bpmn-pill fd-bpmn-err" data-bpmn-valid="false">BPMN INVALID (' + escapeHtml((state.validation.issues || []).length) + ')</span>')
      : "";

    var mcHtml = "";
    if (state.simulation) {
      var sim = state.simulation;
      var utilRows = Array.isArray(sim.roleUtilization)
        ? sim.roleUtilization.map(function (u) {
            var pct = Math.round((u.utilization || 0) * 100);
            var mark = state.bottleneckRole === u.role ? " (бутылочное горлышко)" : "";
            return '<span>' + escapeHtml(u.role) + ': ' + escapeHtml(pct) + '%' + escapeHtml(mark) + '</span>';
          }).join(" · ")
        : "";
      mcHtml = '<div class="fd-bpmn-mc" data-bpmn-mc-results="1">' +
        '<strong>Монте-Карло (seed ' + escapeHtml(sim.seed) + ', ' + escapeHtml(sim.runs) + ' прогонов):</strong>' +
        '<div class="fd-bpmn-mc-grid">' +
          '<span data-bpmn-p50="1">p50: ' + escapeHtml(formatDurationDays(sim.p50DurationMs)) + '</span>' +
          '<span data-bpmn-p90="1">p90: ' + escapeHtml(formatDurationDays(sim.p90DurationMs)) + '</span>' +
          '<span>Среднее: ' + escapeHtml(formatDurationDays(sim.meanDurationMs)) + '</span>' +
        '</div>' +
        (utilRows ? '<div class="fd-bpmn-sub">Загрузка чинов: ' + utilRows + '</div>' : '') +
      '</div>';
    }

    var bodyHtml = state.loading
      ? '<div class="fd-bpmn-sub">Инициализация board_core_bg.wasm и разбор BPMN 2.0 XML...</div>'
      : (state.error
          ? '<div class="fd-bpmn-err" role="alert">' + escapeHtml(state.error) + '</div>'
          : '<div class="fd-bpmn-canvas-wrap">' + renderBpmnSvg(state.model, state.lanes, state.bottleneckRole) + '</div>' + mcHtml);

    var title = state.meta ? formatDecreeTitle(state.meta) : "Исторический процесс BPMN 2.0";
    var srcRef = state.meta && state.meta.source_ref ? state.meta.source_ref : "";

    return '<section id="fd-historical-bpmn-panel" class="fd-bpmn" data-bpmn-panel="1" aria-label="Живой холст BPMN 2.0">' +
      '<div class="fd-bpmn-hdr">' +
        '<div>' +
          '<div class="fd-bpmn-title">Схема BPMN 2.0 · ' + escapeHtml(title) + '</div>' +
          '<div class="fd-bpmn-sub">' + escapeHtml(srcRef) + (state.xmlSource ? ' · источник: ' + escapeHtml(state.xmlSource) : '') + '</div>' +
        '</div>' +
        '<button type="button" class="fd-bpmn-btn" data-bpmn-close="1">Закрыть</button>' +
      '</div>' +
      '<div class="fd-bpmn-toolbar">' +
        '<select class="fd-bpmn-select" data-bpmn-selector="1" aria-label="Выбор указа или профиля BPMN">' +
          '<optgroup label="Указы ПСЗРИ">' + decreeOpts + '</optgroup>' +
          '<optgroup label="Профили Монте-Карло (7)">' + profileOpts + '</optgroup>' +
        '</select>' +
        validBadge +
        '<button type="button" class="fd-bpmn-btn fd-bpmn-btn-accent" data-bpmn-sim="1">Прогон Монте-Карло</button>' +
        '<button type="button" class="fd-bpmn-btn" data-bpmn-export="1">Скачать .bpmn</button>' +
      '</div>' +
      bodyHtml +
    '</section>';
  }

  function ensureHostAndRender() {
    if (typeof document === "undefined") return;
    injectStyles();
    var host = document.getElementById("fd-historical-bpmn-host");
    if (!host) {
      host = document.createElement("div");
      host.id = "fd-historical-bpmn-host";
      var cabHost = document.getElementById("fd-tabel-cabinet-host");
      var main = document.querySelector("main.main:not(.routes-screen)");
      if (cabHost && cabHost.parentNode) {
        cabHost.parentNode.insertBefore(host, cabHost.nextSibling);
      } else if (main) {
        main.insertBefore(host, main.firstChild);
      } else if (document.body) {
        document.body.appendChild(host);
      }
      host.addEventListener("change", function (ev) {
        var sel = ev.target && ev.target.closest ? ev.target.closest("[data-bpmn-selector]") : null;
        if (!sel) return;
        loadAndRenderKey(sel.value, null);
      });
      host.addEventListener("click", function (ev) {
        if (ev.target && ev.target.closest && ev.target.closest("[data-bpmn-close]")) {
          closeCanvas();
          return;
        }
        if (ev.target && ev.target.closest && ev.target.closest("[data-bpmn-sim]")) {
          runMonteCarloSimulation(200);
          return;
        }
        if (ev.target && ev.target.closest && ev.target.closest("[data-bpmn-export]")) {
          exportCurrentBpmn();
        }
      });
    }
    host.innerHTML = renderPanelHtml();
  }

  function loadAndRenderKey(key, metaDoc) {
    state.open = true;
    state.loading = true;
    state.selectedKey = String(key);
    state.simulation = null;
    state.bottleneckRole = null;
    state.error = null;
    ensureHostAndRender();

    return Promise.all([loadBoardCore(), fetchBpmnXmlForKey(state.selectedKey, metaDoc)])
      .then(function (pair) {
        var mod = pair[0];
        var fetched = pair[1];
        var importedJson = mod.import_bpmn_xml(fetched.xml);
        var imported = JSON.parse(importedJson);
        var rawModel = imported.model || imported;
        var lanes = parseLanesFromXml(fetched.xml);
        var profileId = (fetched.meta && fetched.meta.monte_carlo_profile_id) || "charter";
        var enrichedModel = enrichModelForSimulation(rawModel, lanes, profileId);
        var validation = JSON.parse(mod.validate_bpmn(JSON.stringify(enrichedModel)));

        state.loading = false;
        state.rawXml = fetched.xml;
        state.xmlSource = fetched.source;
        state.meta = fetched.meta;
        state.lanes = lanes;
        state.model = enrichedModel;
        state.validation = validation;
        ensureHostAndRender();
        return state;
      })
      .catch(function (err) {
        state.loading = false;
        state.error = "Ошибка загрузки BPMN 2.0 / WASM: " + (err && err.message ? err.message : String(err));
        ensureHostAndRender();
        return state;
      });
  }

  function runMonteCarloSimulation(runs) {
    if (!state.model) return Promise.resolve(null);
    var numRuns = typeof runs === "number" && runs > 0 ? Math.floor(runs) : 200;
    var numericSeed = String(66500000 + (state.meta && Number(state.meta.pszri_number) ? Number(state.meta.pszri_number) : 3055));

    return loadBoardCore()
      .then(function (mod) {
        var simJson = mod.simulate_bpmn_seed_string(JSON.stringify(state.model), numericSeed, numRuns);
        var sim = JSON.parse(simJson);
        var topRole = null;
        var topUtil = -1;
        if (Array.isArray(sim.roleUtilization)) {
          for (var i = 0; i < sim.roleUtilization.length; i++) {
            if (sim.roleUtilization[i].utilization > topUtil) {
              topUtil = sim.roleUtilization[i].utilization;
              topRole = sim.roleUtilization[i].role;
            }
          }
        }
        state.simulation = sim;
        state.bottleneckRole = topRole;
        ensureHostAndRender();
        return sim;
      })
      .catch(function (err) {
        state.error = "Ошибка симуляции Монте-Карло: " + (err && err.message ? err.message : String(err));
        ensureHostAndRender();
        return null;
      });
  }

  function exportCurrentBpmn() {
    if (!state.model) return Promise.resolve("");
    return loadBoardCore()
      .then(function (mod) {
        var xml = mod.export_bpmn_xml(JSON.stringify(state.model));
        state.lastExportedXml = xml;
        if (typeof Blob === "function" && typeof URL !== "undefined" && typeof URL.createObjectURL === "function" && typeof document !== "undefined" && document.body) {
          var blob = new Blob([xml], { type: "application/xml" });
          var url = URL.createObjectURL(blob);
          var a = document.createElement("a");
          var num = state.meta && state.meta.pszri_number ? state.meta.pszri_number : "route";
          a.href = url;
          a.download = "frontierdoc_pszri_" + num + ".bpmn";
          document.body.appendChild(a);
          a.click();
          a.remove();
          setTimeout(function () { URL.revokeObjectURL(url); }, 4000);
        }
        return xml;
      })
      .catch(function (err) {
        state.error = "Ошибка экспорта .bpmn: " + (err && err.message ? err.message : String(err));
        ensureHostAndRender();
        return "";
      });
  }

  function openForDecree(pszriNum, metaDoc, correspondenceList) {
    if (Array.isArray(correspondenceList) && correspondenceList.length > 0) {
      state.correspondence = correspondenceList.slice();
    }
    return loadAndRenderKey("decree:" + Number(pszriNum), metaDoc || null);
  }

  function closeCanvas() {
    state.open = false;
    ensureHostAndRender();
  }

  function setBoardCoreForTest(mod) {
    injectedBoardCore = mod || null;
    wasmModulePromise = null;
  }

  function getCanvasState() {
    return Object.assign({}, state);
  }

  if (typeof window !== "undefined") {
    window.FrontierHistoricalBpmnCanvas = {
      version: "66.5.1",
      profiles: PROFILE_CATALOG.slice(),
      enrichModelForSimulation: enrichModelForSimulation,
      formatDecreeTitle: formatDecreeTitle,
      openForDecree: openForDecree,
      loadAndRenderKey: loadAndRenderKey,
      runMonteCarloSimulation: runMonteCarloSimulation,
      exportCurrentBpmn: exportCurrentBpmn,
      closeCanvas: closeCanvas,
      renderPanelHtml: renderPanelHtml,
      buildDeterministicHistoricalBpmnXml: buildDeterministicHistoricalBpmnXml,
      getCanvasState: getCanvasState,
      setBoardCoreForTest: setBoardCoreForTest
    };
  }
})();
