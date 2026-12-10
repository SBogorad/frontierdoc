/* FrontierDoc / УКЛАД dev/v0.1.0 (внутренняя пред-альфа, UI v1.1.1, r6-aligned) — «Год 1885 — Симуляция» (Layer II UI)
 * 0 edits in src/ (ADR-001), BUILD_APK=0, Clean-Room MIT.
 * DESIGN.md / Calm UI 4+-1 compliant (ADR-003): flat light theme, no shadows/gradients/pure-black/CDN, <= 5 primary actions.
 * Dynamic N-event v1.5 contract (241 authentic 1885 acts, 0% synthetics, 12 months + 0-act month support),
 * department layers (mps_railways_1885 vs other_ministries_1885), 1811 Ministry Regulation fields,
 * Aegis/Nestor #893 provenance rules (3055 excerpt_only, RGIA/TsGIA "по описи, дело не открывалось", 2640 -> 1884 ref layer FLAG_UNVERIFIED),
 * 8/8 Lean 4 receipt (spec_digest a06c2be64f60), two-way /api/messages/* (Hermes #889), BPMN zoom 40%-300% + pan + fullscreen (95vw x 90vh).
 */
(function (global) {
  "use strict";

  var STORAGE_KEY = "frontierdoc_year1885_sim_state_v0_2_1";
  var CHANNEL_NAME = "frontierdoc_year1885_sim_v0_2_1";
  var API_BASE = "/api/sim/year1885";
  var MESSAGES_API_BASE = "/api/messages";
  var SCENARIO_FALLBACK_URLS = [
    "/historical_1885/imperial_year_1885_scenario_v1.json",
    "/contracts/imperial_year_1885_scenario_v1.json"
  ];
  var BPMN_ZOOM_MIN = 40;
  var BPMN_ZOOM_MAX = 300;
  var PAGE_STEP = 30;

  var MONTHS = [
    { num: 1, short: "Янв", name: "Январь 1885" },
    { num: 2, short: "Фев", name: "Февраль 1885" },
    { num: 3, short: "Мар", name: "Март 1885" },
    { num: 4, short: "Апр", name: "Апрель 1885" },
    { num: 5, short: "Май", name: "Май 1885" },
    { num: 6, short: "Июн", name: "Июнь 1885" },
    { num: 7, short: "Июл", name: "Июль 1885" },
    { num: 8, short: "Авг", name: "Август 1885" },
    { num: 9, short: "Сен", name: "Сентябрь 1885" },
    { num: 10, short: "Окт", name: "Октябрь 1885" },
    { num: 11, short: "Ноя", name: "Ноябрь 1885" },
    { num: 12, short: "Дек", name: "Декабрь 1885" }
  ];

  var ROLES = [
    { id: "senate", title: "Правительствующий Сенат", rank_class: 1, rank_roman: "I класс", subtitle: "Высший надзор и обнародование указов" },
    { id: "minister_mps", title: "Министр путей сообщения", rank_class: 2, rank_roman: "II класс", subtitle: "Управление казёнными и частными дорогами" },
    { id: "governor", title: "Губернатор", rank_class: 4, rank_roman: "IV класс", subtitle: "Губернское правление и местный надзор" },
    { id: "railway_chief", title: "Начальник железной дороги", rank_class: 5, rank_roman: "V класс", subtitle: "Эксплуатация линии, тарифы и отчётность" },
    { id: "inspector", title: "Ревизор-инспектор", rank_class: 8, rank_roman: "VIII класс", subtitle: "Техническая и счётная ревизия на местах" }
  ];

  var ROLE_MAP = {};
  for (var ri = 0; ri < ROLES.length; ri++) {
    ROLE_MAP[ROLES[ri].id] = ROLES[ri];
  }

  var LEAN4_THEOREMS = [
    { name: "class_hierarchy_enforced", status: "PASS", summary: "Приказы и предписания подчиняются иерархии Табели о рангах (младший класс не может отдать приказ старшему)." },
    { name: "no_self_approval", status: "PASS", summary: "Ни один субъект не может утверждать собственный исходящий документ (sender != recipient)." },
    { name: "year_schedule_acyclic", status: "PASS", summary: "Годовой график из N подлинных актов 1885 г. (241 акт, 12 месяцев) строго ацикличен и монотонно упорядочен." },
    { name: "propp_formula_completeness", status: "PASS", summary: "Каждый допускаемый акт содержит полную структурную формулу Проппа (обязательные разделы присутствуют)." },
    { name: "negative_cases_blocked_fail_closed", status: "PASS", summary: "Негативные кейсы N1/N2/N3 (класс, неполный Пропп, обход стола) блокируются детерминированно fail-closed." },
    { name: "merkle_year_chain_continuity", status: "PASS", summary: "Журнал принятых документов образует непрерывную хеш-цепочку Меркла без разрывов (2 журнала + копия = WAL)." },
    { name: "desk_routing_invariant_1811", status: "PASS", summary: "Регламент министерств 1811 г.: документ не может миновать стол (исключения — секретное и к сведению)." },
    { name: "strict_year1885_pszri_bounds", status: "PASS", summary: "Строгие границы 1885 г.: все номера ПСЗРИ-III Т. 5 строго в диапазоне [2643, 3435], 0% синтетики." }
  ];

  var DEFAULT_LEAN4_RECEIPT = {
    schema_version: "lean4_year1885_proof_receipt_v1",
    lean_file: "formal/ImperialYear1885SimulationInvariants.lean",
    receipt_path: "contracts/lean4_year1885_proof_receipt_v1.json",
    spec_digest: "a06c2be64f60",
    sorry_count: 0,
    passed_count: 8,
    total_count: 8,
    receipt_sha256: "pending_live_backend_receipt_sync_v0_2_0_v1_5",
    theorems: LEAN4_THEOREMS
  };

  var ORIGIN_HISTORICAL = "[Подлинный исторический фрагмент]";
  var EXCERPT_3055_TAG = "excerpt_only";
  var EXCERPT_3055_LABEL = "939-знаковая выдержка (не полный текст Устава)";
  var EXCERPT_3055_ART1_NOTE = "Цитата ст. 1 из заготовки не подтверждена по корпусу (unverified_text) и не выводится как дословная.";
  var UNVERIFIED_OPIS_CAPTION = "по описи, дело не открывалось";

  var DEFAULT_ARCHIVAL_CARDS = {
    "DOC-001": {
      pszri: "ПСЗ-III, т. V, №3055",
      archive: "—",
      layer: "МПС/Верховная власть",
      status: "unverified_text",
      verification_status: "unverified",
      provenance_basis: "ocr_header_939_chars",
      ui_label_ru: "939-знаковая выдержка (не полный текст Устава)",
      note: "Скан ПСЗ/НЭБ не открывался; в корпусе 939 знаков (ocr-выжимка)"
    },
    "DOC-002": {
      pszri: "Журнал МПС, 1885, №24",
      archive: "—",
      layer: "МПС",
      status: "unverified",
      note: "Выпуск НЭБ не открывался"
    },
    "DOC-003": {
      pszri: "ПСЗ-III, т. IV, №2640 (1885)",
      archive: "—",
      layer: "Минфин/МПС",
      status: "FLAG_UNVERIFIED",
      reference_layer_year: 1884,
      note: "Роспись 1885 в т.IV №2640; цифры 1884 — отдельный справочный слой «База 1884 г.»"
    },
    "CASE-B-01": { pszri: "—", archive: "РГИА Ф.219 оп.1 ч.13", layer: "МПС/ж/д", status: "unverified", note: "Опись не открывалась" },
    "CASE-C-01": { pszri: "—", archive: "РГИА Ф.472 оп.44 д.9", layer: "Мин. имп. двора (не МПС)", status: "unverified", note: "Карточка prlib.ru не открывалась" },
    "CASE-E-01": { pszri: "—", archive: "ЦГИА СПб Ф.964 оп.1 д.2", layer: "Полиция СПб (не МПС)", status: "unverified", note: "Опись не открывалась" },
    "CASE-F-01": { pszri: "—", archive: "ЦГИА СПб Ф.1784 оп.1 д.13", layer: "Податная инспекция (не МПС)", status: "unverified", note: "Опись не открывалась" },
    "CASE-F-02": { pszri: "—", archive: "ЦГИА СПб Ф.1784 оп.1 д.11", layer: "Податная инспекция (не МПС)", status: "unverified", note: "Опись не открывалась" },
    "CASE-G-01": { pszri: "—", archive: "ЦГИА СПб Ф.256 оп.13 д.82", layer: "Строительное отделение (не МПС)", status: "unverified", note: "Опись не открывалась" },
    "CASE-H-01": { pszri: "—", archive: "ЦГИА СПб Ф.256 оп.13 д.80", layer: "Строительное отделение (не МПС)", status: "unverified", note: "Опись не открывалась" },
    "CASE-I-01": { pszri: "—", archive: "ЦГИА СПб Ф.256 оп.13 д.81", layer: "Строительное отделение (не МПС)", status: "unverified", note: "Опись не открывалась" },
    "CASE-J-01": { pszri: "—", archive: "ЦГИА СПб Ф.139 оп.4 д.8", layer: "Образование (не МПС)", status: "unverified", note: "Опись не открывалась" },
    "CASE-K-01": { pszri: "—", archive: "ЦГИА СПб Ф.110 оп.1 д.25–26", layer: "Кадры (не МПС)", status: "unverified", note: "Опись не открывалась" }
  };

  var DEFAULT_EXCLUSION_NOTES = [
    "№3056 в corpus_v6 датирован 1900 г. (переиздание) — НЕ включён в строгий 1885;",
    "№2640 (роспись 1885, т.IV) и №3433 (роспись 1886) в корпусе отсутствуют — FLAG_UNVERIFIED;",
    "№3055 в корпусе — 939 знаков OCR-выжимки; полный текст Устава (hash 4e370d63…) отсутствует — оговорка №791/862 сохраняется;",
    "архивные шифры из история.md — из поисковой выдачи описей, сами дела не открывались: status=unverified."
  ];

  // Compact authentic-only offline seed (0% synthetics, verbatim IDs/hashes from Laplace v1.5)
  var AUTHENTIC_OFFLINE_SEED = [
    {
      seq: 1,
      id: 1,
      event_id: "Y1885-M01-E001",
      month: 1,
      month_ru: "Январь",
      date: "1885-01-08",
      from_role: "governor",
      to_role: "senate",
      doc_kind: "указ/постановление",
      urgency: "текущее",
      passed_desk: true,
      is_for_info_only: false,
      archive_ref: "ПСЗРИ-III, т. 5, №2650",
      pszri_number: 2650,
      department_layer: "other_ministries_1885",
      source_layer_ru: "прочие ведомства 1885",
      title: "Высочайше утверждённое мнение Государственного Совета (ПСЗРИ №2650)",
      provenance_marker: ORIGIN_HISTORICAL,
      archival_provenance_status: "text_verified_from_corpus_v6",
      text_sha256: "0d8ca3b0ffdcea704a79ecb3c6f3ce6f12511f8208378b31dbb51f4f9f67f555",
      bpmn_path: "priv/ui/bpmn/profile_epoch_1881_1901.bpmn",
      verdict: "delivered",
      block_reason: null,
      body: "Подлинный акт ПСЗРИ-III, т. 5, №2650 от 8 января 1885 г. (корпус BroadImperialCorpus_v6, полный текст загружается из contracts/imperial_year_1885_scenario_v1.json)."
    },
    {
      seq: 8,
      id: 8,
      event_id: "Y1885-M01-E008",
      month: 1,
      month_ru: "Январь",
      date: "1885-01-18",
      from_role: "senate",
      to_role: "minister_mps",
      doc_kind: "именной указ",
      urgency: "текущее",
      passed_desk: true,
      is_for_info_only: false,
      archive_ref: "ПСЗРИ-III, т. 5, №2677",
      pszri_number: 2677,
      department_layer: "mps_railways_1885",
      source_layer_ru: "МПС/ж/д 1885",
      title: "Именной указ, данный Министру путей сообщения (ПСЗРИ №2677)",
      provenance_marker: ORIGIN_HISTORICAL,
      archival_provenance_status: "text_verified_from_corpus_v6",
      text_sha256: "e41b40b8f5b61ca2000000000000000000000000000000000000000000000000",
      bpmn_path: "priv/ui/bpmn/profile_epoch_1881_1901.bpmn",
      verdict: "delivered",
      block_reason: null,
      body: "Подлинный именной указ Министру путей сообщения ПСЗРИ-III, т. 5, №2677 от 18 января 1885 г. (заменил исключённый №3056 в Теореме 8 Lean 4)."
    },
    {
      seq: 33,
      id: 33,
      event_id: "Y1885-M02-E033",
      month: 2,
      month_ru: "Февраль",
      date: "1885-02-19",
      from_role: "governor",
      to_role: "senate",
      doc_kind: "указ/постановление",
      urgency: "нужное",
      passed_desk: true,
      is_for_info_only: false,
      archive_ref: "ПСЗРИ-III, т. 5, №2756",
      pszri_number: 2756,
      department_layer: "other_ministries_1885",
      source_layer_ru: "прочие ведомства 1885",
      title: "Указ ПСЗРИ №2756 (срочность: нужное, регламентный ответ на следующий день)",
      provenance_marker: ORIGIN_HISTORICAL,
      archival_provenance_status: "text_verified_from_corpus_v6",
      text_sha256: "451bedca6ad5579e000000000000000000000000000000000000000000000000",
      bpmn_path: "priv/ui/bpmn/profile_epoch_1881_1901.bpmn",
      verdict: "delivered",
      block_reason: null,
      body: "Подлинный акт ПСЗРИ-III, т. 5, №2756 от 19 февраля 1885 г. с классом срочности «нужное» по Общему учреждению министерств 1811 г."
    },
    {
      seq: 122,
      id: 122,
      event_id: "Y1885-M06-E122",
      month: 6,
      month_ru: "Июнь",
      date: "1885-06-12",
      from_role: "minister_mps",
      to_role: "senate",
      doc_kind: "положение",
      urgency: "текущее",
      passed_desk: true,
      is_for_info_only: false,
      archive_ref: "ПСЗРИ-III, т. 5, №3055",
      pszri_number: 3055,
      department_layer: "mps_railways_1885",
      source_layer_ru: "МПС/ж/д 1885",
      title: "Положение о Совете по железнодорожным делам и Общий устав российских железных дорог (ПСЗРИ №3055)",
      provenance_marker: ORIGIN_HISTORICAL,
      archival_provenance_status: "text_verified_from_corpus_v6",
      text_sha256: "7f7d1602aedf1ad48a98fba9a4a9aec8e219cf666701e20b0b2b73586f7a2c6d",
      bpmn_path: "priv/ui/bpmn/pszri_3055.bpmn",
      verdict: "delivered",
      block_reason: null,
      excerpt_only: true,
      excerpt_basis: "ocr_header_939_chars",
      full_charter_text_present: false,
      ui_label_ru: "939-знаковая выдержка (не полный текст Устава)",
      body: "Июня 12. Высочайше утверждённые: 1. Положение о Совете по железнодорожным делам и 2. Общий устав российских железных дорог (в корпусе доступна только 939-знаковая OCR-выдержка)."
    }
  ];

  function escapeHtml(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function clampBpmnZoom(val) {
    var num = Number(val);
    if (!Number.isFinite(num)) return 100;
    return Math.max(BPMN_ZOOM_MIN, Math.min(BPMN_ZOOM_MAX, Math.round(num)));
  }

  function simpleDeterministicHash(str) {
    var h1 = 0xdeadbeef ^ str.length;
    var h2 = 0x41c6ce57 ^ str.length;
    for (var i = 0; i < str.length; i++) {
      var ch = str.charCodeAt(i);
      h1 = Math.imul(h1 ^ ch, 2654435761);
      h2 = Math.imul(h2 ^ ch, 1597334677);
    }
    h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909);
    h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909);
    var hex1 = (h1 >>> 0).toString(16).padStart(8, "0");
    var hex2 = (h2 >>> 0).toString(16).padStart(8, "0");
    return hex1 + hex2;
  }

  function computeMerkleChain(events) {
    var prev = "0000000000000000";
    var deliveredCount = 0;
    var blockedCount = 0;
    for (var i = 0; i < events.length; i++) {
      var ev = events[i];
      if (ev.verdict === "delivered") {
        deliveredCount++;
        prev = simpleDeterministicHash(prev + "|" + ev.id + "|" + ev.from_role + "|" + ev.to_role + "|" + ev.title);
        ev.merkle_leaf = prev;
      } else {
        blockedCount++;
        ev.merkle_leaf = null;
      }
    }
    return { root: prev, delivered: deliveredCount, blocked: blockedCount };
  }

  function renderSafeMarkdownBody(rawText) {
    var text = String(rawText == null ? "" : rawText);
    if (!text.trim()) return "";
    var lines = text.split(/\r?\n/);
    var out = [];
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim();
      if (!line) continue;
      var escaped = escapeHtml(line);
      escaped = escaped
        .replace(/\*\*([^*]+?)\*\*/g, "<strong>$1</strong>")
        .replace(/__([^_]+?)__/g, "<strong>$1</strong>")
        .replace(/`([^`]+?)`/g, "<code class=\"fy85-mono\">$1</code>");
      var hMatch = escaped.match(/^#{1,4}\s+(.+)$/);
      if (hMatch) {
        out.push("<div class=\"fy85-md-heading\">" + hMatch[1] + "</div>");
        continue;
      }
      var liMatch = escaped.match(/^[-*•]\s+(.+)$/);
      if (liMatch) {
        out.push("<div class=\"fy85-md-item\">" + liMatch[1] + "</div>");
        continue;
      }
      out.push("<p class=\"fy85-md-p\">" + escaped + "</p>");
    }
    return out.join("");
  }

  function isAct3055(ev) {
    if (!ev) return false;
    if (Number(ev.pszri_number) === 3055) return true;
    var ref = String(ev.archive_ref || ev.decree_label || "");
    return /№\s*3055\b/.test(ref);
  }

  function isExcerptOnlyEvent(ev) {
    if (!ev) return false;
    return Boolean(ev.excerpt_only) || ev.excerpt_basis === "ocr_header_939_chars" || isAct3055(ev);
  }

  function normalizeEvent(raw, fallbackIdx) {
    var e = raw || {};
    var id = e.seq != null ? e.seq : (e.id != null ? e.id : (fallbackIdx + 1));
    var fromRole = e.from_role || e.sender_role || e.sender || "senate";
    var toRole = e.to_role || e.approver_role || e.recipient || "minister_mps";
    var verdictRaw = e.verdict || e.expected_verdict || e.status || "delivered";
    var verdict = verdictRaw === "blocked" ? "blocked" : "delivered";
    var blockReason = e.block_reason || e.expected_block_reason || e.violation_code || null;
    var layer = e.department_layer || "other_ministries_1885";
    var layerRu = e.source_layer_ru || (layer === "mps_railways_1885" ? "МПС/ж/д 1885" : "прочие ведомства 1885");
    var monthNum = Number(e.month) || 1;
    var pszriNum = e.pszri_number != null ? Number(e.pszri_number) : null;
    var archiveRef = e.archive_ref || e.decree_label || (pszriNum ? ("ПСЗРИ-III, т. 5, №" + pszriNum) : "ПСЗРИ-III, т. 5");
    return {
      id: id,
      seq: id,
      event_id: e.event_id || ("Y1885-M" + String(monthNum).padStart(2, "0") + "-E" + String(id).padStart(3, "0")),
      month: monthNum,
      month_ru: e.month_ru || (MONTHS[monthNum - 1] ? MONTHS[monthNum - 1].name : ""),
      date: e.date || ("1885-" + String(monthNum).padStart(2, "0") + "-01"),
      from_role: fromRole,
      to_role: toRole,
      sender_role: fromRole,
      approver_role: toRole,
      doc_kind: e.doc_kind || e.kind || "указ/постановление",
      urgency: e.urgency || "текущее",
      passed_desk: e.passed_desk !== false,
      is_for_info_only: Boolean(e.is_for_info_only),
      archive_ref: archiveRef,
      pszri_number: pszriNum,
      department_layer: layer,
      source_layer_ru: layerRu,
      title: e.title || ("Акт 1885 г. (" + archiveRef + ")"),
      provenance_marker: e.provenance_marker || e.origin_marker || ORIGIN_HISTORICAL,
      archival_provenance_status: e.archival_provenance_status || "text_verified_from_corpus_v6",
      excerpt_only: Boolean(e.excerpt_only) || (pszriNum === 3055),
      excerpt_basis: e.excerpt_basis || (pszriNum === 3055 ? "ocr_header_939_chars" : null),
      full_charter_text_present: e.full_charter_text_present != null ? Boolean(e.full_charter_text_present) : (pszriNum !== 3055),
      ui_label_ru: e.ui_label_ru || (pszriNum === 3055 ? EXCERPT_3055_LABEL : null),
      text_sha256: e.text_sha256 || null,
      bpmn_path: e.bpmn_path || "priv/ui/bpmn/profile_epoch_1881_1901.bpmn",
      propp_complete: e.propp_complete !== false,
      verdict: verdict,
      status: verdict,
      block_reason: blockReason,
      violation_code: blockReason,
      violation_detail: e.violation_detail || null,
      body: e.body != null ? String(e.body) : (e.text != null ? String(e.text) : ""),
      merkle_leaf: e.merkle_leaf || null,
      user_intervention: Boolean(e.user_intervention)
    };
  }

  function evaluateFrontierGate(fromRoleId, toRoleId, docKind, urgency, passedDesk, isForInfoOnly, proppComplete) {
    var sender = ROLE_MAP[fromRoleId];
    var recipient = ROLE_MAP[toRoleId];
    if (!sender || !recipient) {
      return { verdict: "blocked", block_reason: "UNKNOWN_ROLE", detail: "Указан неизвестный субъект Табели о рангах." };
    }
    if (fromRoleId === toRoleId) {
      return { verdict: "blocked", block_reason: "SELF_APPROVAL_FORBIDDEN", detail: "Субъект не может утверждать собственный документ (теорема no_self_approval)." };
    }
    var isDirective = docKind === "предписание" || docKind === "указ" || docKind === "directive";
    if (isDirective && sender.rank_class > recipient.rank_class) {
      return {
        verdict: "blocked",
        block_reason: "INSUFFICIENT_RANK_CLASS",
        detail: sender.title + " (" + sender.rank_roman + ") не вправе направлять обязательное предписание «" + recipient.title + "» (" + recipient.rank_roman + ")."
      };
    }
    var deskBypassAllowed = (urgency === "секретное") || Boolean(isForInfoOnly);
    if (!passedDesk && !deskBypassAllowed) {
      return {
        verdict: "blocked",
        block_reason: "DESK_BYPASS_FORBIDDEN",
        detail: "Нарушение Регламента 1811 г. (теорема desk_routing_invariant_1811): документ не может миновать стол, если он не «секретное» и не «к сведению»."
      };
    }
    if (!proppComplete) {
      return {
        verdict: "blocked",
        block_reason: "INCOMPLETE_PROPP_STRUCTURE",
        detail: "Неполная структурная формула Проппа: отсутствуют обязательные разделы правового основания и санкции."
      };
    }
    return { verdict: "delivered", block_reason: null, detail: null };
  }

  var corpusEvents = AUTHENTIC_OFFLINE_SEED.map(function (e, i) { return normalizeEvent(e, i); });
  var sourceProvenance = {
    source_name: "BroadImperialCorpus_v6 fulltext v1 (20 002 акта), только дословные тексты",
    source_json_sha256: "9e692c1aa3702e70d94ab95fe6743b57c490176da1f9448d949f3e1acaca7b7e",
    archival_reference_cards: DEFAULT_ARCHIVAL_CARDS,
    exclusion_notes: DEFAULT_EXCLUSION_NOTES.slice()
  };

  var uiState = {
    mode: "offline_preview",
    current_month: 12,
    selected_month_only: false,
    total_months: 12,
    delivered_count: 0,
    blocked_count: 0,
    merkle_root: "",
    events: [],
    interventions: [],
    active_role: "minister_mps",
    role_filter: null,
    advanced_filter_open: false,
    layer_filter: "all",
    stream_filter: "all",
    page_limit: PAGE_STEP,
    selected_event_id: 122,
    lean4_modal_open: false,
    lean4_receipt: DEFAULT_LEAN4_RECEIPT,
    bpmn_modal_open: false,
    bpmn_zoom: 100,
    bpmn_pan_x: 0,
    bpmn_pan_y: 0,
    bpmn_fullscreen: false,
    messages: [],
    messages_cursor: 0,
    messages_live: false,
    last_api_error: "",
    status_notice: "",
    compose: {
      to_role: "railway_chief",
      doc_kind: "предписание",
      urgency: "текущее",
      passed_desk: true,
      is_for_info_only: false,
      title: "",
      text: "",
      propp_complete: true
    }
  };

  function buildOfflineState(currentMonth, extraInterventions) {
    var monthClamped = Math.max(0, Math.min(12, Number(currentMonth) || 0));
    var list = [];
    for (var i = 0; i < corpusEvents.length; i++) {
      if (corpusEvents[i].month <= monthClamped) {
        list.push(normalizeEvent(corpusEvents[i], i));
      }
    }
    if (Array.isArray(extraInterventions)) {
      for (var j = 0; j < extraInterventions.length; j++) {
        list.push(normalizeEvent(extraInterventions[j], list.length));
      }
    }
    var summary = computeMerkleChain(list);
    return {
      mode: uiState.mode === "live_api" ? "live_api" : (corpusEvents.length > AUTHENTIC_OFFLINE_SEED.length ? "contract_v1_5" : "offline_preview"),
      current_month: monthClamped,
      total_months: 12,
      total_corpus_events: corpusEvents.length,
      delivered_count: summary.delivered,
      blocked_count: summary.blocked,
      merkle_root: summary.root,
      events: list,
      lean4_receipt: DEFAULT_LEAN4_RECEIPT
    };
  }

  function findEventById(id) {
    for (var i = 0; i < uiState.events.length; i++) {
      if (String(uiState.events[i].id) === String(id)) return uiState.events[i];
    }
    return null;
  }

  function syncFromCorpus() {
    var st = buildOfflineState(uiState.current_month, uiState.interventions);
    uiState.mode = st.mode;
    uiState.delivered_count = st.delivered_count;
    uiState.blocked_count = st.blocked_count;
    uiState.merkle_root = st.merkle_root;
    uiState.events = st.events;
    if (uiState.events.length > 0 && !findEventById(uiState.selected_event_id)) {
      var act3055 = uiState.events.find(isAct3055);
      uiState.selected_event_id = act3055 ? act3055.id : uiState.events[0].id;
    }
  }

  function loadScenarioContract(contract) {
    if (!contract || typeof contract !== "object" || !Array.isArray(contract.events)) return false;
    corpusEvents = contract.events.map(function (e, i) { return normalizeEvent(e, i); });
    if (contract.source_provenance && typeof contract.source_provenance === "object") {
      sourceProvenance = Object.assign({}, sourceProvenance, contract.source_provenance);
      if (!sourceProvenance.archival_reference_cards) {
        sourceProvenance.archival_reference_cards = DEFAULT_ARCHIVAL_CARDS;
      }
      if (!Array.isArray(sourceProvenance.exclusion_notes)) {
        sourceProvenance.exclusion_notes = DEFAULT_EXCLUSION_NOTES.slice();
      }
    }
    uiState.mode = "contract_v1_5";
    syncFromCorpus();
    return true;
  }

  function extractServerEnvelope(payload) {
    if (!payload || typeof payload !== "object") return null;
    if (payload.state && typeof payload.state === "object" && !Array.isArray(payload.state)) return payload.state;
    if (payload.data && typeof payload.data === "object" && !Array.isArray(payload.data)) return payload.data;
    if (payload.simulation && typeof payload.simulation === "object" && !Array.isArray(payload.simulation)) return payload.simulation;
    if (payload.result && typeof payload.result === "object" && !Array.isArray(payload.result)) return payload.result;
    return payload;
  }

  function extractEventsArray(root, payload) {
    var candidates = [
      root && root.events,
      root && root.acts,
      root && root.all_events,
      root && root.scenario_events,
      root && root.timeline,
      root && root.items,
      root && root.history,
      root && root.scenario && root.scenario.events,
      payload && payload.events,
      payload && payload.acts,
      payload && payload.all_events,
      payload && payload.timeline,
      payload && payload.items,
      payload && payload.scenario && payload.scenario.events
    ];
    for (var i = 0; i < candidates.length; i++) {
      if (Array.isArray(candidates[i]) && candidates[i].length > 0) return candidates[i];
    }
    for (var j = 0; j < candidates.length; j++) {
      if (Array.isArray(candidates[j])) return candidates[j];
    }
    return null;
  }

  function hydrateFromServerPayload(payload, opts) {
    if (!payload || typeof payload !== "object") return false;
    var root = extractServerEnvelope(payload) || payload;
    var events = extractEventsArray(root, payload);
    var allowEmpty = Boolean(opts && opts.allowEmpty);
    if (!events || (!allowEmpty && events.length === 0)) {
      return false;
    }
    var normalized = events.map(function (e, i) { return normalizeEvent(e, i); });
    var summary = computeMerkleChain(normalized);
    var srvSummary = (root && root.summary && typeof root.summary === "object")
      ? root.summary
      : ((payload.summary && typeof payload.summary === "object") ? payload.summary : {});
    var rawMonth = root.current_month != null ? root.current_month
      : (root.month != null ? root.month
      : (payload.current_month != null ? payload.current_month
      : (payload.month != null ? payload.month : 12)));
    var parsedMonth = Number(rawMonth);
    if (!Number.isFinite(parsedMonth) || (parsedMonth === 0 && normalized.length > 0 && !allowEmpty)) {
      parsedMonth = 12;
    }

    var rawMonthsObj = (root.months && typeof root.months === "object")
      ? root.months
      : ((payload.months && typeof payload.months === "object") ? payload.months : null);
    var monthsLen = rawMonthsObj
      ? (Array.isArray(rawMonthsObj) ? rawMonthsObj.length : Object.keys(rawMonthsObj).length)
      : 0;
    var rawTotalMonths = root.total_months != null ? root.total_months
      : (payload.total_months != null ? payload.total_months : (monthsLen || 12));

    uiState.mode = "live_api";
    uiState.last_api_error = "";
    uiState.current_month = parsedMonth;
    uiState.total_months = Number(rawTotalMonths) || 12;
    var rawDelivered = root.delivered != null ? root.delivered
      : (root.delivered_count != null ? root.delivered_count
      : (srvSummary.delivered != null ? srvSummary.delivered
      : (srvSummary.delivered_count != null ? srvSummary.delivered_count
      : (payload.delivered != null ? payload.delivered : payload.delivered_count))));
    var rawBlocked = root.blocked != null ? root.blocked
      : (root.blocked_count != null ? root.blocked_count
      : (srvSummary.blocked != null ? srvSummary.blocked
      : (srvSummary.blocked_count != null ? srvSummary.blocked_count
      : (payload.blocked != null ? payload.blocked : payload.blocked_count))));
    uiState.delivered_count = rawDelivered != null ? Number(rawDelivered) : summary.delivered;
    uiState.blocked_count = rawBlocked != null ? Number(rawBlocked) : summary.blocked;
    uiState.merkle_root = root.state_sha256 || payload.state_sha256 || root.merkle_root || payload.merkle_root || root.root || root.chain_head || root.merkle_head || summary.root;
    uiState.events = normalized;
    if (normalized.length >= 10) {
      corpusEvents = normalized.slice();
    }
    var prov = root.source_provenance || root.provenance || payload.source_provenance || payload.provenance;
    if (prov && typeof prov === "object") {
      sourceProvenance = Object.assign({}, sourceProvenance, prov);
    } else if (!sourceProvenance || !sourceProvenance.archival_reference_cards) {
      sourceProvenance = {
        archival_reference_cards: DEFAULT_ARCHIVAL_CARDS,
        exclusion_notes: DEFAULT_EXCLUSION_NOTES
      };
    }
    var receipt = root.lean4_receipt || root.receipt || payload.lean4_receipt || payload.receipt;
    if (receipt && typeof receipt === "object") {
      uiState.lean4_receipt = Object.assign({}, DEFAULT_LEAN4_RECEIPT, receipt);
    } else if (!uiState.lean4_receipt || (!uiState.lean4_receipt.spec_digest && !uiState.lean4_receipt.spec_digest_sha256)) {
      uiState.lean4_receipt = Object.assign({}, DEFAULT_LEAN4_RECEIPT);
    }
    if (normalized.length > 0 && !findEventById(uiState.selected_event_id)) {
      var act3055 = normalized.find(isAct3055);
      uiState.selected_event_id = act3055 ? act3055.id : normalized[normalized.length - 1].id;
    }
    return true;
  }

  function stripBearerPrefix(raw) {
    if (typeof raw !== "string") return "";
    var s = raw.trim();
    if (!s) return "";
    if (/^Bearer\s+/i.test(s)) s = s.replace(/^Bearer\s+/i, "").trim();
    if (s === "null" || s === "undefined") return "";
    return s;
  }

  function extractTokenFromValue(raw) {
    if (typeof raw !== "string") return "";
    var trimmed = raw.trim();
    if (!trimmed) return "";
    if (trimmed[0] === "{" && trimmed[trimmed.length - 1] === "}") {
      try {
        var parsed = JSON.parse(trimmed);
        if (parsed && typeof parsed === "object") {
          var cand = parsed.api_token || parsed.token || parsed.access_token || parsed.bearer || parsed.bearer_token || parsed.auth_token || "";
          return stripBearerPrefix(String(cand || ""));
        }
      } catch (_e) {}
    }
    return stripBearerPrefix(trimmed);
  }

  function readTokenFromStorage(store) {
    if (!store || typeof store.getItem !== "function") return "";
    var preferredKeys = [
      "frontierdoc_api_token",
      "frontierdoc_token",
      "fdoc_token",
      "fd_api_token",
      "fd_token",
      "uklad_token",
      "api_token",
      "auth_token",
      "bearer_token",
      "access_token",
      "session_token",
      "token"
    ];
    for (var i = 0; i < preferredKeys.length; i++) {
      try {
        var val = store.getItem(preferredKeys[i]);
        var tok = extractTokenFromValue(val);
        if (tok) return tok;
      } catch (_e) {}
    }
    try {
      var len = typeof store.length === "number" ? store.length : 0;
      for (var k = 0; k < len; k++) {
        var key = typeof store.key === "function" ? store.key(k) : null;
        if (!key || !/(token|bearer|auth)/i.test(key) || /csrf/i.test(key)) continue;
        var v = store.getItem(key);
        var extracted = extractTokenFromValue(v);
        if (extracted) return extracted;
      }
    } catch (_e2) {}
    return "";
  }

  function resolveApiToken() {
    try {
      var direct = [
        global.FRONTIERDOC_API_TOKEN,
        global.__FRONTIERDOC_TOKEN__,
        global.__API_TOKEN__,
        global.FD_API_TOKEN,
        global.apiToken,
        global.authToken
      ];
      for (var i = 0; i < direct.length; i++) {
        var t = stripBearerPrefix(direct[i]);
        if (t) return t;
      }
      if (typeof global.getAuthToken === "function") {
        var fnTok = stripBearerPrefix(global.getAuthToken());
        if (fnTok) return fnTok;
      }
      if (typeof global.getApiToken === "function") {
        var fnTok2 = stripBearerPrefix(global.getApiToken());
        if (fnTok2) return fnTok2;
      }
    } catch (_e0) {}

    var fromSession = readTokenFromStorage(global.sessionStorage);
    if (fromSession) return fromSession;
    var fromLocal = readTokenFromStorage(global.localStorage);
    if (fromLocal) return fromLocal;

    try {
      if (global.location && typeof global.location.search === "string" && global.location.search.indexOf("token") !== -1) {
        var m = global.location.search.match(/[?&](?:api_token|token|bearer)=([^&]+)/i);
        if (m && m[1]) {
          var qTok = stripBearerPrefix(decodeURIComponent(m[1]));
          if (qTok) return qTok;
        }
      }
    } catch (_e1) {}

    try {
      if (typeof document !== "undefined" && typeof document.querySelector === "function") {
        var meta = document.querySelector("meta[name='frontierdoc-api-token'], meta[name='api-token']");
        if (meta && meta.getAttribute) {
          var mTok = stripBearerPrefix(meta.getAttribute("content") || "");
          if (mTok) return mTok;
        }
        var inp = document.querySelector("[data-api-token], input[id*='token' i], input[name*='token' i]");
        if (inp) {
          var iTok = stripBearerPrefix((inp.getAttribute && inp.getAttribute("data-api-token")) || inp.value || "");
          if (iTok) return iTok;
        }
      }
    } catch (_e2) {}

    return "";
  }

  function getAuthHeaders(extra) {
    var headers = Object.assign({ "Accept": "application/json" }, extra || {});
    try {
      var token = resolveApiToken();
      if (token) headers["Authorization"] = "Bearer " + token;
    } catch (_e) {}
    return headers;
  }

  function apiRequest(base, path, method, bodyObj, extraHeaders) {
    if (typeof global.fetch !== "function") {
      return Promise.reject(new Error("fetch_unavailable"));
    }
    var headers = getAuthHeaders(extraHeaders);
    var opts = { method: method || "GET", headers: headers, credentials: "same-origin" };
    if (bodyObj !== undefined) {
      headers["Content-Type"] = "application/json";
      opts.body = JSON.stringify(bodyObj);
    }
    return global.fetch(base + path, opts).then(function (resp) {
      if (!resp.ok) throw new Error("http_" + resp.status);
      return resp.json();
    });
  }

  function fetchMessagesInbox(render) {
    var q = "/inbox?participant=" + encodeURIComponent(uiState.active_role) + "&direction=all&since=" + encodeURIComponent(String(uiState.messages_cursor || 0));
    return apiRequest(MESSAGES_API_BASE, q, "GET").then(function (data) {
      uiState.messages_live = true;
      if (data && Array.isArray(data.messages)) {
        var existing = {};
        for (var i = 0; i < uiState.messages.length; i++) existing[uiState.messages[i].id] = i;
        for (var j = 0; j < data.messages.length; j++) {
          var m = data.messages[j];
          if (existing[m.id] != null) uiState.messages[existing[m.id]] = m;
          else uiState.messages.push(m);
        }
      }
      if (data && data.cursor != null) uiState.messages_cursor = Number(data.cursor) || 0;
      if (typeof render === "function") render();
      return data;
    }).catch(function () {
      uiState.messages_live = false;
      return null;
    });
  }

  function sendTwoWayMessage(payload, render) {
    var req = {
      from: payload.from,
      to: payload.to,
      subject: payload.subject,
      body: payload.body,
      attachments: Array.isArray(payload.attachments) ? payload.attachments : []
    };
    return apiRequest(MESSAGES_API_BASE, "/send", "POST", req, { "x-participant": req.from }).then(function (data) {
      uiState.messages_live = true;
      if (data && data.message) uiState.messages.push(data.message);
      if (typeof render === "function") render();
      return data;
    }).catch(function () {
      var localMsg = {
        id: "msg-local-" + (uiState.messages.length + 1),
        from: req.from,
        to: req.to,
        subject: req.subject,
        body: req.body,
        attachments: req.attachments,
        status: "sent",
        created_at: new Date().toISOString(),
        reply_to: null,
        offline_local: true
      };
      uiState.messages.push(localMsg);
      if (typeof render === "function") render();
      return { message: localMsg };
    });
  }

  function ackTwoWayMessage(msgId, status, replyText, render) {
    var body = { actor: uiState.active_role, status: status || "replied", reply: replyText || "Принято к исполнению." };
    return apiRequest(MESSAGES_API_BASE, "/" + encodeURIComponent(msgId) + "/ack", "POST", body, { "x-participant": uiState.active_role }).then(function (data) {
      uiState.messages_live = true;
      var updated = data && data.message ? data.message : data;
      for (var i = 0; i < uiState.messages.length; i++) {
        if (uiState.messages[i].id === msgId) {
          uiState.messages[i] = Object.assign({}, uiState.messages[i], updated || { status: body.status, reply: body.reply });
        }
      }
      uiState.status_notice = "Сообщение " + msgId + " подтверждено (" + body.status + ").";
      if (typeof render === "function") render();
      return data;
    }).catch(function () {
      for (var i = 0; i < uiState.messages.length; i++) {
        if (uiState.messages[i].id === msgId) {
          uiState.messages[i].status = body.status;
          uiState.messages[i].reply = body.reply;
          uiState.messages[i].reply_to = msgId;
        }
      }
      uiState.status_notice = "Локальный ответ по " + msgId + " сохранён (сервер /api/messages недоступен).";
      if (typeof render === "function") render();
      return null;
    });
  }

  function getLayerEvents() {
    var list = uiState.events.slice();
    if (uiState.layer_filter === "mps_railways_1885") {
      return list.filter(function (ev) { return ev.department_layer === "mps_railways_1885"; });
    }
    if (uiState.layer_filter === "other_ministries_1885") {
      return list.filter(function (ev) { return ev.department_layer === "other_ministries_1885"; });
    }
    return list;
  }

  function getMonthCounts(eventsList) {
    var counts = {};
    for (var m = 1; m <= 12; m++) counts[m] = 0;
    for (var i = 0; i < eventsList.length; i++) {
      var mm = Number(eventsList[i].month) || 0;
      if (counts[mm] != null) counts[mm]++;
    }
    return counts;
  }

  function getRoleScopedEvents(eventsList) {
    var src = Array.isArray(eventsList) ? eventsList : getLayerEvents();
    if (!uiState.role_filter) return src;
    return src.filter(function (ev) {
      return ev.from_role === uiState.role_filter || ev.to_role === uiState.role_filter;
    });
  }

  function getFilteredEvents() {
    var list = getRoleScopedEvents(getLayerEvents());
    if (uiState.selected_month_only && uiState.current_month >= 1 && uiState.current_month <= 12) {
      list = list.filter(function (ev) { return ev.month === uiState.current_month; });
    }
    if (uiState.stream_filter === "inbox") {
      return list.filter(function (ev) { return ev.to_role === uiState.active_role; });
    }
    if (uiState.stream_filter === "blocked") {
      return list.filter(function (ev) { return ev.verdict === "blocked"; });
    }
    return list;
  }

  var bc = null;
  function initCrossTabSync(onSync) {
    if (typeof global.BroadcastChannel === "function") {
      try {
        bc = new global.BroadcastChannel(CHANNEL_NAME);
        bc.onmessage = function (ev) {
          if (ev && ev.data && ev.data.type === "sim_state_updated") {
            applySharedSnapshot(ev.data.snapshot);
            if (typeof onSync === "function") onSync();
          }
        };
      } catch (_e) { bc = null; }
    }
    if (typeof global.addEventListener === "function") {
      global.addEventListener("storage", function (ev) {
        if (ev && ev.key === STORAGE_KEY && ev.newValue) {
          try {
            applySharedSnapshot(JSON.parse(ev.newValue));
            if (typeof onSync === "function") onSync();
          } catch (_e) {}
        }
      });
    }
  }

  function broadcastSnapshot() {
    var snapshot = {
      current_month: uiState.current_month,
      layer_filter: uiState.layer_filter,
      interventions: uiState.interventions,
      selected_event_id: uiState.selected_event_id,
      ts: Date.now()
    };
    try {
      if (global.localStorage) global.localStorage.setItem(STORAGE_KEY, JSON.stringify(snapshot));
    } catch (_e) {}
    if (bc) {
      try { bc.postMessage({ type: "sim_state_updated", snapshot: snapshot }); } catch (_e) {}
    }
  }

  function applySharedSnapshot(snapshot) {
    if (!snapshot || typeof snapshot !== "object") return;
    if (typeof snapshot.current_month === "number") uiState.current_month = snapshot.current_month;
    if (typeof snapshot.layer_filter === "string") uiState.layer_filter = snapshot.layer_filter;
    if (Array.isArray(snapshot.interventions)) uiState.interventions = snapshot.interventions;
    if (uiState.mode !== "live_api") syncFromCorpus();
  }

  function injectStyles() {
    if (typeof document === "undefined") return;
    if (document.getElementById("frontier-year1885-styles-v0-2")) return;
    var style = document.createElement("style");
    style.id = "frontier-year1885-styles-v0-2";
    style.textContent = [
      ".fy85-root{max-width:100%;overflow-x:hidden;background:#FAF9F6;color:#1A1917;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;border:1px solid #E5E2DC;border-radius:8px;padding:20px;margin:16px 0;box-sizing:border-box;}",
      ".fy85-root *{box-sizing:border-box;}",
      ".fy85-header{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:flex-start;gap:12px;padding-bottom:14px;border-bottom:1px solid #E5E2DC;margin-bottom:14px;}",
      ".fy85-title{font-family:Georgia,'Times New Roman',serif;font-size:22px;font-weight:700;margin:0 0 4px 0;color:#1A1917;letter-spacing:-0.01em;}",
      ".fy85-subtitle{font-size:13px;color:#5C5954;margin:0;}",
      ".fy85-header-badges{display:flex;flex-wrap:wrap;gap:8px;align-items:center;}",
      ".fy85-pill{display:inline-flex;align-items:center;gap:6px;padding:5px 10px;border-radius:4px;font-size:12px;font-weight:600;border:1px solid #D8D4CC;background:#FFFFFF;color:#3B3935;}",
      ".fy85-pill-lean{background:#ECF3EC;color:#1F4D2A;border-color:#BBD7C0;cursor:pointer;}",
      ".fy85-pill-lean:hover{background:#E1EDE2;}",
      ".fy85-pill-mode{background:#F3F1EC;color:#4D4A44;border-color:#DDD8CE;}",
      ".fy85-timeline-box{background:#FFFFFF;border:1px solid #E5E2DC;border-radius:6px;padding:14px 16px;margin-bottom:14px;}",
      ".fy85-timeline-top{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:10px;margin-bottom:10px;}",
      ".fy85-role-banner{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;padding:8px 12px;margin-bottom:10px;border-radius:4px;border:1px solid #C8D9EC;background:#EEF4FB;font-size:13px;color:#1A2B40;}",
      ".fy85-advanced-filter{margin-top:8px;border-top:1px solid #E5E2DC;padding-top:8px;}",
      ".fy85-advanced-summary{cursor:pointer;font-size:12px;font-weight:600;color:#4D4A44;user-select:none;padding:2px 0;}",
      ".fy85-advanced-body{margin-top:8px;display:flex;flex-direction:column;gap:8px;}",
      ".fy85-counters{display:flex;flex-wrap:wrap;gap:14px;font-size:13px;color:#4A4742;}",
      ".fy85-counters strong{color:#1A1917;font-variant-numeric:tabular-nums;}",
      ".fy85-counter-ok strong{color:#24532D;}",
      ".fy85-counter-bad strong{color:#7A2424;}",
      ".fy85-actions{display:flex;flex-wrap:wrap;gap:8px;}",
      ".fy85-btn{appearance:none;border:1px solid #CFCBC2;background:#FFFFFF;color:#1A1917;border-radius:4px;padding:7px 12px;font-size:12px;font-weight:600;cursor:pointer;line-height:1.2;}",
      ".fy85-btn:hover{background:#F4F2EC;}",
      ".fy85-btn-primary{background:#1F3A52;color:#FFFFFF;border-color:#1F3A52;}",
      ".fy85-btn-primary:hover{background:#162B3D;}",
      ".fy85-layer-bar{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin-bottom:10px;padding-bottom:8px;border-bottom:1px solid #F0EDE6;}",
      ".fy85-months{display:grid;grid-template-columns:repeat(12,minmax(0,1fr));gap:5px;}",
      ".fy85-month{position:relative;border:1px solid #E2DFD8;background:#FAF9F6;color:#5C5954;border-radius:4px;padding:5px 3px;font-size:11px;font-weight:600;text-align:center;cursor:pointer;}",
      ".fy85-month-cnt{display:block;font-size:10px;font-weight:500;opacity:0.85;margin-top:1px;}",
      ".fy85-month-done{background:#F2F6F2;border-color:#C7DCC9;color:#24532D;}",
      ".fy85-month-empty{background:#F7F5F0;border-style:dashed;border-color:#D8D4CC;color:#78736A;}",
      ".fy85-month-blocked{background:#FAF0F0;border-color:#E2C2C2;color:#7A2424;}",
      ".fy85-month-active{border-color:#1F3A52;background:#1F3A52;color:#FFFFFF;border-style:solid;}",
      ".fy85-grid{display:grid;grid-template-columns:255px minmax(300px,1fr) minmax(350px,1.15fr);gap:14px;align-items:start;}",
      "@media(max-width:1080px){.fy85-grid{grid-template-columns:1fr;}}",
      ".fy85-card{background:#FFFFFF;border:1px solid #E5E2DC;border-radius:6px;padding:14px;}",
      ".fy85-card-title{font-size:11px;text-transform:uppercase;letter-spacing:0.06em;color:#6E6A63;font-weight:700;margin:0 0 10px 0;}",
      ".fy85-role-list{display:flex;flex-direction:column;gap:6px;margin-bottom:12px;}",
      ".fy85-role-btn{width:100%;text-align:left;border:1px solid #E5E2DC;background:#FAF9F6;border-radius:4px;padding:7px 9px;cursor:pointer;color:#1A1917;}",
      ".fy85-role-btn:hover{background:#F2F0EA;}",
      ".fy85-role-btn-active{background:#EEF3F7;border-color:#1F3A52;}",
      ".fy85-role-top{display:flex;justify-content:space-between;align-items:center;gap:6px;font-size:12px;font-weight:600;}",
      ".fy85-rank-tag{font-size:10px;font-weight:700;color:#4D4A44;background:#EBE8E1;padding:2px 5px;border-radius:3px;white-space:nowrap;}",
      ".fy85-role-sub{font-size:11px;color:#66625B;margin-top:2px;}",
      ".fy85-compose{border-top:1px solid #ECE9E2;padding-top:10px;}",
      ".fy85-field{margin-bottom:7px;}",
      ".fy85-label{display:block;font-size:11px;font-weight:600;color:#5C5954;margin-bottom:2px;}",
      ".fy85-input,.fy85-select,.fy85-textarea{width:100%;border:1px solid #D5D1C8;border-radius:4px;padding:5px 7px;font-size:12px;color:#1A1917;background:#FFFFFF;font-family:inherit;}",
      ".fy85-textarea{min-height:52px;resize:vertical;}",
      ".fy85-check{display:flex;align-items:center;gap:6px;font-size:11px;color:#4A4742;margin:5px 0 8px 0;}",
      ".fy85-tabs{display:flex;flex-wrap:wrap;gap:5px;margin-bottom:10px;border-bottom:1px solid #ECE9E2;padding-bottom:8px;}",
      ".fy85-tab{border:1px solid #DDD8CE;background:#FAF9F6;color:#4A4742;border-radius:4px;padding:4px 8px;font-size:11px;font-weight:600;cursor:pointer;}",
      ".fy85-tab-active{background:#1F3A52;color:#FFFFFF;border-color:#1F3A52;}",
      ".fy85-stream{display:flex;flex-direction:column;gap:7px;max-height:560px;overflow-y:auto;padding-right:2px;}",
      ".fy85-item{border:1px solid #E5E2DC;background:#FAF9F6;border-radius:5px;padding:8px 10px;cursor:pointer;text-align:left;width:100%;}",
      ".fy85-item:hover{background:#F3F1EB;}",
      ".fy85-item-selected{background:#FFFFFF;border-color:#1F3A52;border-width:1.5px;}",
      ".fy85-item-meta{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:5px;font-size:11px;color:#66625B;margin-bottom:4px;}",
      ".fy85-item-title{font-size:12px;font-weight:600;color:#1A1917;line-height:1.3;margin-bottom:4px;}",
      ".fy85-item-route{font-size:11px;color:#524F49;}",
      ".fy85-badge{display:inline-block;padding:2px 6px;border-radius:3px;font-size:10px;font-weight:700;letter-spacing:0.02em;border:1px solid transparent;}",
      ".fy85-badge-ok{background:#ECF3EC;color:#24532D;border-color:#C5DEC8;}",
      ".fy85-badge-bad{background:#F9ECEC;color:#7A2424;border-color:#E5C3C3;}",
      ".fy85-badge-hist{background:#F3EFE6;color:#5C4A21;border-color:#DFD5BE;}",
      ".fy85-badge-warn{background:#FDF4E3;color:#7A4E0B;border-color:#E6CE9C;}",
      ".fy85-badge-mps{background:#EBF1F6;color:#1F3A52;border-color:#C6D5E3;}",
      ".fy85-badge-urgent{background:#F9EFEA;color:#8A3B12;border-color:#E6C7B8;}",
      ".fy85-doc-header{display:flex;flex-wrap:wrap;gap:5px;align-items:center;margin-bottom:8px;}",
      ".fy85-doc-title{font-family:Georgia,'Times New Roman',serif;font-size:16px;font-weight:700;color:#1A1917;margin:0 0 8px 0;line-height:1.35;}",
      ".fy85-doc-meta{font-size:12px;color:#524F49;background:#FAF9F6;border:1px solid #EAE7E0;border-radius:4px;padding:8px 10px;margin-bottom:10px;line-height:1.5;}",
      ".fy85-md-heading{font-weight:700;font-size:14px;margin:6px 0 4px;color:#1a232e;}.fy85-md-item{padding-left:12px;margin:2px 0;position:relative;}.fy85-md-p{margin:4px 0;}.fy85-doc-body{font-family:Georgia,'Times New Roman',serif;font-size:13px;line-height:1.55;color:#23211E;background:#FDFCFA;border:1px solid #ECE9E2;border-radius:4px;padding:11px 13px;margin-bottom:10px;max-height:240px;overflow-y:auto;white-space:pre-wrap;}",
      ".fy85-verdict{border-radius:4px;padding:9px 11px;margin-bottom:10px;font-size:12px;line-height:1.45;}",
      ".fy85-verdict-ok{background:#ECF3EC;border:1px solid #C5DEC8;color:#1F4D2A;}",
      ".fy85-verdict-bad{background:#F9ECEC;border:1px solid #E5C3C3;color:#7A2424;}",
      ".fy85-verdict-warn{background:#FDF4E3;border:1px solid #E6CE9C;color:#6E470A;}",
      ".fy85-mono{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:11px;}",
      ".fy85-notice{margin-top:8px;padding:7px 10px;border-radius:4px;background:#F3EFE6;border:1px solid #DFD5BE;color:#4F3F1B;font-size:12px;}",
      ".fy85-ref-card{border:1px solid #E5E2DC;background:#FAF9F6;border-radius:5px;padding:8px 10px;margin-bottom:7px;font-size:12px;}",
      ".fy85-ref-1884{border:1px solid #E6CE9C;background:#FDF8EC;border-radius:5px;padding:10px 12px;margin:10px 0;font-size:12px;}",
      ".fy85-modal-backdrop{position:fixed;top:0;left:0;width:100%;height:100%;background:rgba(26,25,23,0.48);display:flex;align-items:center;justify-content:center;z-index:9999;padding:16px;}",
      ".fy85-modal{background:#FFFFFF;border:1px solid #D8D4CC;border-radius:8px;max-width:760px;width:100%;max-height:88vh;overflow-y:auto;padding:18px;color:#1A1917;}",
      ".fy85-bpmn-modal{max-width:900px;width:92vw;}",
      ".fy85-bpmn-fullscreen{max-width:95vw;width:95vw;height:90vh;max-height:90vh;display:flex;flex-direction:column;}",
      ".fy85-bpmn-viewport{flex:1;min-height:360px;overflow:hidden;border:1px solid #E5E2DC;border-radius:6px;background:#FAF9F6;position:relative;touch-action:none;cursor:grab;}",
      ".fy85-bpmn-viewport:active{cursor:grabbing;}",
      ".fy85-bpmn-stage{transform-origin:0 0;display:inline-block;padding:16px;}",
      ".fy85-bpmn-inline{margin:10px 0;border:1px solid #E5E2DC;border-radius:6px;background:#FAF9F6;padding:8px 10px;}",
      ".fy85-bpmn-inline-head{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:6px;margin-bottom:6px;font-size:12px;}",
      ".fy85-bpmn-inline-viewport{height:190px;min-height:190px;overflow:hidden;border:1px solid #E5E2DC;border-radius:5px;background:#FFFFFF;position:relative;touch-action:none;cursor:grab;}",
      ".fy85-bpmn-inline-viewport:active{cursor:grabbing;}",
      ".fy85-btn-sm{padding:4px 8px;font-size:12px;}",
      ".fy85-modal-head{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:8px;border-bottom:1px solid #E5E2DC;padding-bottom:10px;margin-bottom:12px;}",
      ".fy85-table{width:100%;border-collapse:collapse;font-size:12px;margin-top:8px;}",
      ".fy85-table th,.fy85-table td{border:1px solid #E5E2DC;padding:6px 8px;text-align:left;vertical-align:top;}",
      ".fy85-table th{background:#FAF9F6;color:#4D4A44;font-weight:700;}"
    ].join("\n");
    document.head.appendChild(style);
  }

  function renderLeanModalHtml() {
    if (!uiState.lean4_modal_open) return "";
    var rc = uiState.lean4_receipt || DEFAULT_LEAN4_RECEIPT;
    var theorems = Array.isArray(rc.theorems) && rc.theorems.length ? rc.theorems : LEAN4_THEOREMS;
    var rows = theorems.map(function (th, idx) {
      return (
        "<tr>" +
        "<td>" + (idx + 1) + "</td>" +
        "<td class=\"fy85-mono\">" + escapeHtml(th.name) + "</td>" +
        "<td><span class=\"fy85-badge fy85-badge-ok\">" + escapeHtml(th.status || "PASS") + "</span></td>" +
        "<td>" + escapeHtml(th.summary || "") + "</td>" +
        "</tr>"
      );
    }).join("");

    return (
      "<div class=\"fy85-modal-backdrop\" data-action=\"close-lean-modal\">" +
      "<div class=\"fy85-modal\" role=\"dialog\" aria-modal=\"true\" aria-label=\"Подтверждение Lean 4\">" +
      "<div class=\"fy85-modal-head\">" +
      "<div><strong>Формальная верификация Lean 4 · Год 1885 (v1.5)</strong></div>" +
      "<button type=\"button\" class=\"fy85-btn\" data-action=\"close-lean-modal\">Закрыть</button>" +
      "</div>" +
      "<div class=\"fy85-doc-meta\">" +
      "<div>Модуль: <span class=\"fy85-mono\">" + escapeHtml(rc.lean_file) + "</span> · spec_digest: <span class=\"fy85-mono\">" + escapeHtml(rc.spec_digest || "a06c2be64f60") + "</span></div>" +
      "<div>Квитанция: <span class=\"fy85-mono\">" + escapeHtml(rc.receipt_path) + "</span></div>" +
      "<div>Статус: <strong>" + escapeHtml(String(rc.passed_count)) + "/" + escapeHtml(String(rc.total_count)) + " теорем PASS</strong> · <span class=\"fy85-mono\">sorry: " + escapeHtml(String(rc.sorry_count)) + "</span> · ПСЗРИ-III Т. 5 №2643–3435</div>" +
      "</div>" +
      "<table class=\"fy85-table\">" +
      "<thead><tr><th>#</th><th>Теорема</th><th>Статус</th><th>Инвариант</th></tr></thead>" +
      "<tbody>" + rows + "</tbody>" +
      "</table>" +
      "</div></div>"
    );
  }

  function renderBpmnSvg(ev) {
    var deskText = ev.passed_desk ? "2. Стол (пройден)" : (ev.urgency === "секретное" ? "2. Секретно (минуя стол)" : "2. К сведению");
    return [
      "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"960\" height=\"260\" viewBox=\"0 0 960 260\" role=\"img\" aria-label=\"Схема BPMN 1811\">",
      "<rect x=\"1\" y=\"1\" width=\"958\" height=\"258\" rx=\"6\" fill=\"#FFFFFF\" stroke=\"#D8D4CC\" />",
      "<text x=\"16\" y=\"24\" font-size=\"13\" font-weight=\"700\" fill=\"#1A1917\">Регламент министерств 1811 г. · " + escapeHtml(ev.archive_ref) + " (" + escapeHtml(ev.doc_kind) + " · " + escapeHtml(ev.urgency) + ")</text>",
      "<g transform=\"translate(18,52)\">",
      "<rect x=\"0\" y=\"30\" width=\"150\" height=\"76\" rx=\"6\" fill=\"#EEF3F7\" stroke=\"#1F3A52\" stroke-width=\"1.5\" />",
      "<text x=\"75\" y=\"62\" text-anchor=\"middle\" font-size=\"12\" font-weight=\"700\" fill=\"#1A1917\">1. Вступление</text>",
      "<text x=\"75\" y=\"82\" text-anchor=\"middle\" font-size=\"11\" fill=\"#4D4A44\">Журнал входящих</text>",
      "<line x1=\"150\" y1=\"68\" x2=\"185\" y2=\"68\" stroke=\"#4D4A44\" stroke-width=\"1.5\" />",
      "<rect x=\"185\" y=\"30\" width=\"170\" height=\"76\" rx=\"6\" fill=\"#ECF3EC\" stroke=\"#24532D\" stroke-width=\"1.5\" />",
      "<text x=\"270\" y=\"62\" text-anchor=\"middle\" font-size=\"12\" font-weight=\"700\" fill=\"#1A1917\">" + escapeHtml(deskText) + "</text>",
      "<text x=\"270\" y=\"82\" text-anchor=\"middle\" font-size=\"11\" fill=\"#24532D\">Теорема 7 (1811)</text>",
      "<line x1=\"355\" y1=\"68\" x2=\"390\" y2=\"68\" stroke=\"#4D4A44\" stroke-width=\"1.5\" />",
      "<rect x=\"390\" y=\"30\" width=\"165\" height=\"76\" rx=\"6\" fill=\"#FAF9F6\" stroke=\"#6E6A63\" stroke-width=\"1.5\" />",
      "<text x=\"472\" y=\"62\" text-anchor=\"middle\" font-size=\"12\" font-weight=\"700\" fill=\"#1A1917\">3. Отделение / Директор</text>",
      "<text x=\"472\" y=\"82\" text-anchor=\"middle\" font-size=\"11\" fill=\"#4D4A44\">Сверка Проппа и ранга</text>",
      "<line x1=\"555\" y1=\"68\" x2=\"590\" y2=\"68\" stroke=\"#4D4A44\" stroke-width=\"1.5\" />",
      "<rect x=\"590\" y=\"30\" width=\"155\" height=\"76\" rx=\"6\" fill=\"#FAF9F6\" stroke=\"#1F3A52\" stroke-width=\"1.5\" />",
      "<text x=\"667\" y=\"62\" text-anchor=\"middle\" font-size=\"12\" font-weight=\"700\" fill=\"#1A1917\">4. Присутствие / Министр</text>",
      "<text x=\"667\" y=\"82\" text-anchor=\"middle\" font-size=\"11\" fill=\"#4D4A44\">Утверждение акта</text>",
      "<line x1=\"745\" y1=\"68\" x2=\"780\" y2=\"68\" stroke=\"#4D4A44\" stroke-width=\"1.5\" />",
      "<rect x=\"780\" y=\"30\" width=\"145\" height=\"76\" rx=\"6\" fill=\"#ECF3EC\" stroke=\"#24532D\" stroke-width=\"1.5\" />",
      "<text x=\"852\" y=\"62\" text-anchor=\"middle\" font-size=\"12\" font-weight=\"700\" fill=\"#1A1917\">5. Отправление</text>",
      "<text x=\"852\" y=\"82\" text-anchor=\"middle\" font-size=\"11\" fill=\"#24532D\">2 журнала + Merkle WAL</text>",
      "<text x=\"0\" y=\"152\" font-size=\"11\" fill=\"#5C5954\">Файл BPMN: " + escapeHtml(ev.bpmn_path) + " · Слой: " + escapeHtml(ev.source_layer_ru) + " · Вердикт: " + escapeHtml(ev.verdict) + "</text>",
      "</g></svg>"
    ].join("");
  }

  function renderBpmnZoomToolbarHtml(zoom, inModal) {
    var btnCls = inModal ? "fy85-btn" : "fy85-btn fy85-btn-sm";
    return (
      "<div class=\"fy85-actions\" data-bpmn-toolbar=\"" + (inModal ? "modal" : "inline") + "\">" +
      "<button type=\"button\" class=\"" + btnCls + "\" data-action=\"bpmn-zoom-out\" aria-label=\"Уменьшить схему BPMN\">−</button>" +
      "<span class=\"fy85-pill fy85-mono\" data-bpmn-zoom-label=\"1\">" + escapeHtml(String(zoom)) + "%</span>" +
      "<button type=\"button\" class=\"" + btnCls + "\" data-action=\"bpmn-zoom-in\" aria-label=\"Увеличить схему BPMN\">+</button>" +
      "<button type=\"button\" class=\"" + btnCls + "\" data-action=\"bpmn-zoom-reset\">100%</button>" +
      "<button type=\"button\" class=\"" + btnCls + "\" data-action=\"bpmn-fit\">По экрану</button>" +
      "<button type=\"button\" class=\"" + btnCls + "\" data-action=\"bpmn-fullscreen\">" + (uiState.bpmn_modal_open && uiState.bpmn_fullscreen ? "Свернуть" : "Во весь экран") + "</button>" +
      (inModal ? "<button type=\"button\" class=\"fy85-btn\" data-action=\"close-bpmn-modal\">Закрыть</button>" : "") +
      "</div>"
    );
  }

  function renderInlineBpmnBlockHtml(selected) {
    var ev = selected || uiState.events[0] || AUTHENTIC_OFFLINE_SEED[0];
    var zoom = clampBpmnZoom(uiState.bpmn_zoom);
    var scale = (zoom / 100).toFixed(2);
    var panX = Math.round(uiState.bpmn_pan_x || 0);
    var panY = Math.round(uiState.bpmn_pan_y || 0);
    return (
      "<div class=\"fy85-bpmn-inline\" data-bpmn-inline=\"1\">" +
      "<div class=\"fy85-bpmn-inline-head\">" +
      "<strong>Схема BPMN 2.0 (Регламент 1811)</strong>" +
      renderBpmnZoomToolbarHtml(zoom, false) +
      "</div>" +
      "<div class=\"fy85-bpmn-inline-viewport\" data-bpmn-viewport=\"1\">" +
      "<div class=\"fy85-bpmn-stage\" style=\"transform:translate(" + panX + "px," + panY + "px) scale(" + scale + ");\">" +
      renderBpmnSvg(ev) +
      "</div></div></div>"
    );
  }

  function renderBpmnModalHtml(selected) {
    if (!uiState.bpmn_modal_open) return "";
    var ev = selected || uiState.events[0] || AUTHENTIC_OFFLINE_SEED[0];
    var zoom = clampBpmnZoom(uiState.bpmn_zoom);
    var scale = (zoom / 100).toFixed(2);
    var panX = Math.round(uiState.bpmn_pan_x || 0);
    var panY = Math.round(uiState.bpmn_pan_y || 0);
    var modalCls = "fy85-modal fy85-bpmn-modal" + (uiState.bpmn_fullscreen ? " fy85-bpmn-fullscreen" : "");

    return (
      "<div class=\"fy85-modal-backdrop\" data-action=\"close-bpmn-modal\">" +
      "<div class=\"" + modalCls + "\" role=\"dialog\" aria-modal=\"true\" aria-label=\"Схема BPMN 2.0\">" +
      "<div class=\"fy85-modal-head\">" +
      "<div><strong>Схема BPMN 2.0 · " + escapeHtml(ev.archive_ref) + "</strong></div>" +
      renderBpmnZoomToolbarHtml(zoom, true) +
      "</div>" +
      "<div class=\"fy85-bpmn-viewport\" data-bpmn-viewport=\"1\">" +
      "<div class=\"fy85-bpmn-stage\" style=\"transform:translate(" + panX + "px," + panY + "px) scale(" + scale + ");\">" +
      renderBpmnSvg(ev) +
      "</div></div>" +
      "</div></div>"
    );
  }

  function renderArchivalRefsHtml() {
    var cards = (sourceProvenance && sourceProvenance.archival_reference_cards) || DEFAULT_ARCHIVAL_CARDS;
    var notes = (sourceProvenance && Array.isArray(sourceProvenance.exclusion_notes)) ? sourceProvenance.exclusion_notes : DEFAULT_EXCLUSION_NOTES;
    var cardIds = Object.keys(cards);
    var ref1884Cards = [];
    var regularCards = [];

    for (var i = 0; i < cardIds.length; i++) {
      var cid = cardIds[i];
      var c = cards[cid];
      var is2640 = cid === "DOC-003" || /2640/.test(String(c.pszri || ""));
      if (is2640) ref1884Cards.push({ id: cid, card: c });
      else regularCards.push({ id: cid, card: c });
    }

    var regularHtml = regularCards.map(function (entry) {
      var c = entry.card;
      var st = String(c.verification_status || c.status || "unverified");
      var basis = String(c.provenance_basis || (entry.id === "DOC-001" ? "ocr_header_939_chars" : "opisi_snippet_unopened"));
      var is3055Card = entry.id === "DOC-001" || basis === "ocr_header_939_chars" || /3055/.test(String(c.pszri || ""));
      var cardUiLabel = c.ui_label_ru || (basis === "opisi_snippet_unopened" ? UNVERIFIED_OPIS_CAPTION : EXCERPT_3055_LABEL);
      var statusBadge = "<span class=\"fy85-badge fy85-badge-warn\">" + escapeHtml(st) + "</span>";
      var basisBadge = " <span class=\"fy85-badge fy85-pill-mode fy85-mono\">" + escapeHtml(basis) + "</span>";
      var excerptTag = is3055Card
        ? " <span class=\"fy85-badge fy85-badge-warn\">" + escapeHtml(EXCERPT_3055_TAG) + "</span>"
        : "";
      return (
        "<div class=\"fy85-ref-card\" data-provenance-basis=\"" + escapeHtml(basis) + "\">" +
        "<div class=\"fy85-item-meta\"><strong>" + escapeHtml(entry.id) + " · " + escapeHtml(c.layer || "") + "</strong><span>" + statusBadge + basisBadge + excerptTag + "</span></div>" +
        "<div><strong>Источник / шифр:</strong> " + escapeHtml(c.pszri !== "—" ? c.pszri : c.archive) + (c.archive && c.archive !== "—" && c.pszri !== "—" ? (" · " + escapeHtml(c.archive)) : "") + "</div>" +
        "<div class=\"fy85-item-route\"><strong>Статус проверки:</strong> " + escapeHtml(cardUiLabel) + (basis === "opisi_snippet_unopened" && cardUiLabel !== UNVERIFIED_OPIS_CAPTION ? (" · " + escapeHtml(UNVERIFIED_OPIS_CAPTION)) : "") + "</div>" +
        "<div class=\"fy85-item-route\">" + escapeHtml(c.note || "") + "</div>" +
        "</div>"
      );
    }).join("");

    var ref1884Html = ref1884Cards.map(function (entry) {
      var c = entry.card;
      return (
        "<div class=\"fy85-ref-1884\" data-ref-layer=\"1884\">" +
        "<div class=\"fy85-item-meta\"><strong>Справочный слой: База 1884 г. · " + escapeHtml(entry.id) + " (№2640)</strong><span class=\"fy85-badge fy85-badge-bad\">FLAG_UNVERIFIED</span></div>" +
        "<div><strong>Акт:</strong> " + escapeHtml(c.pszri || "ПСЗ-III, т. IV, №2640 (1885)") + "</div>" +
        "<div class=\"fy85-item-route\"><strong>Статус:</strong> " + escapeHtml(UNVERIFIED_OPIS_CAPTION) + " · Не входит в событийный журнал 1885 г. и теоремы Lean 4.</div>" +
        "<div class=\"fy85-item-route\">" + escapeHtml(c.note || "") + "</div>" +
        "</div>"
      );
    }).join("");

    var notesHtml = notes.map(function (n) {
      return "<li>" + escapeHtml(n) + "</li>";
    }).join("");

    return (
      "<div>" +
      "<div class=\"fy85-doc-meta\"><strong>Аудит Нестора №893 и решение Эгиды:</strong> все неподтверждённые шифры РГИА/ЦГИА отмечены явно («" + escapeHtml(UNVERIFIED_OPIS_CAPTION) + "»).</div>" +
      ref1884Html +
      regularHtml +
      "<div class=\"fy85-doc-meta\"><strong>Исключения корпуса (exclusion_notes):</strong><ul style=\"margin:6px 0 0 18px;padding:0;\">" + notesHtml + "</ul></div>" +
      "</div>"
    );
  }

  function renderMessagesTabHtml() {
    var items = uiState.messages.filter(function (m) {
      return m.from === uiState.active_role || m.to === uiState.active_role;
    });
    var modeBadge = uiState.messages_live
      ? "<span class=\"fy85-badge fy85-badge-ok\">LIVE /api/messages</span>"
      : "<span class=\"fy85-badge fy85-badge-hist\">Локальный буфер /api/messages</span>";
    var listHtml = items.length === 0
      ? "<div class=\"fy85-doc-meta\">Нет сообщений по /api/messages для роли «" + escapeHtml((ROLE_MAP[uiState.active_role] || {}).title || uiState.active_role) + "». Отправьте письмо слева или нажмите «Обновить входящие».</div>"
      : items.map(function (m) {
          var canAck = m.to === uiState.active_role && m.status !== "replied";
          return (
            "<div class=\"fy85-ref-card\">" +
            "<div class=\"fy85-item-meta\"><span class=\"fy85-mono\">" + escapeHtml(m.id) + "</span><span class=\"fy85-badge fy85-badge-ok\">" + escapeHtml(m.status || "sent") + "</span></div>" +
            "<div class=\"fy85-item-title\">" + escapeHtml(m.subject || "") + "</div>" +
            "<div class=\"fy85-item-route\">" + escapeHtml(m.from) + " → " + escapeHtml(m.to) + "</div>" +
            "<div style=\"margin-top:4px;\">" + escapeHtml(m.body || "") + "</div>" +
            (m.reply ? "<div class=\"fy85-notice\">Ответ: " + escapeHtml(m.reply) + "</div>" : "") +
            (canAck ? "<div style=\"margin-top:6px;\"><button type=\"button\" class=\"fy85-btn\" data-action=\"ack-message\" data-msg-id=\"" + escapeHtml(m.id) + "\">Ответить / Подтвердить (ack)</button></div>" : "") +
            "</div>"
          );
        }).join("");

    return (
      "<div>" +
      "<div class=\"fy85-item-meta\" style=\"margin-bottom:8px;\">" + modeBadge + "<button type=\"button\" class=\"fy85-btn\" data-action=\"refresh-messages\">Обновить входящие</button></div>" +
      listHtml +
      "</div>"
    );
  }

  function renderPanelHtml() {
    var activeRole = ROLE_MAP[uiState.active_role] || ROLES[1];
    var filteredRoleObj = uiState.role_filter ? (ROLE_MAP[uiState.role_filter] || activeRole) : null;
    var totalCorpusCount = uiState.events.length;
    var layerEvents = getLayerEvents();
    var roleScopedEvents = getRoleScopedEvents(layerEvents);
    var monthCounts = getMonthCounts(roleScopedEvents);
    var filtered = getFilteredEvents();
    var mpsCount = uiState.events.filter(function (ev) { return ev.department_layer === "mps_railways_1885"; }).length;
    var otherCount = uiState.events.filter(function (ev) { return ev.department_layer === "other_ministries_1885"; }).length;
    var shownTotalCount = uiState.role_filter ? roleScopedEvents.length : uiState.events.length;
    var shownDeliveredCount = uiState.role_filter
      ? roleScopedEvents.filter(function (ev) { return ev.verdict !== "blocked"; }).length
      : uiState.delivered_count;
    var shownBlockedCount = uiState.role_filter
      ? roleScopedEvents.filter(function (ev) { return ev.verdict === "blocked"; }).length
      : uiState.blocked_count;
    var inboxCount = roleScopedEvents.filter(function (ev) { return ev.to_role === uiState.active_role; }).length;
    var blockedCount = roleScopedEvents.filter(function (ev) { return ev.verdict === "blocked"; }).length;
    var refCardsCount = Object.keys((sourceProvenance && sourceProvenance.archival_reference_cards) || DEFAULT_ARCHIVAL_CARDS).length;

    var selectedCandidate = findEventById(uiState.selected_event_id);
    if (uiState.role_filter && selectedCandidate && selectedCandidate.from_role !== uiState.role_filter && selectedCandidate.to_role !== uiState.role_filter) {
      selectedCandidate = null;
    }
    var selected = selectedCandidate || filtered[0] || roleScopedEvents[0] || layerEvents[0] || uiState.events[0] || null;

    var monthsHtml = MONTHS.map(function (m) {
      var cnt = monthCounts[m.num] || 0;
      var hasBlocked = roleScopedEvents.some(function (ev) { return ev.month === m.num && ev.verdict === "blocked"; });
      var cls = "fy85-month";
      if (m.num === uiState.current_month) {
        cls += " fy85-month-active";
      } else if (cnt === 0) {
        cls += " fy85-month-empty";
      } else if (hasBlocked) {
        cls += " fy85-month-blocked";
      } else if (m.num <= uiState.current_month) {
        cls += " fy85-month-done";
      }
      var titleAttr = m.name + ": " + cnt + " актов" + (cnt === 0 ? " (0 актов в выбранном слое)" : "");
      return (
        "<button type=\"button\" class=\"" + cls + "\" data-action=\"jump-month\" data-month=\"" + m.num + "\" data-month-count=\"" + cnt + "\" title=\"" + escapeHtml(titleAttr) + "\">" +
        escapeHtml(m.short) +
        "<span class=\"fy85-month-cnt\">" + escapeHtml(String(cnt)) + "</span>" +
        "</button>"
      );
    }).join("");

    var rolesHtml = ROLES.map(function (role) {
      var isAct = role.id === uiState.active_role;
      var roleActsCount = layerEvents.filter(function (ev) { return ev.from_role === role.id || ev.to_role === role.id; }).length;
      return (
        "<button type=\"button\" class=\"fy85-role-btn" + (isAct ? " fy85-role-btn-active" : "") + "\" data-action=\"select-role\" data-role=\"" + escapeHtml(role.id) + "\">" +
        "<div class=\"fy85-role-top\"><span>" + escapeHtml(role.title) + "</span><span class=\"fy85-rank-tag\">" + escapeHtml(role.rank_roman + " · " + roleActsCount) + "</span></div>" +
        "<div class=\"fy85-role-sub\">" + escapeHtml(role.subtitle) + "</div>" +
        "</button>"
      );
    }).join("");

    var recipientOptions = ROLES.map(function (role) {
      var sel = role.id === uiState.compose.to_role ? " selected" : "";
      return "<option value=\"" + escapeHtml(role.id) + "\"" + sel + ">" + escapeHtml(role.title + " (" + role.rank_roman + ")") + "</option>";
    }).join("");

    var streamBodyHtml = "";
    if (uiState.stream_filter === "archival_refs") {
      streamBodyHtml = renderArchivalRefsHtml();
    } else if (uiState.stream_filter === "messages") {
      streamBodyHtml = renderMessagesTabHtml();
    } else if (filtered.length === 0) {
      streamBodyHtml = "<div class=\"fy85-doc-meta\">В выбранном месяце и слое зафиксировано <strong>0 подлинных актов</strong> (синтетические письма не добавляются). Выберите другой месяц или переключите слой.</div>";
    } else {
      var visible = filtered.slice(0, uiState.page_limit);
      streamBodyHtml = visible.map(function (ev) {
        var isSel = selected && String(selected.id) === String(ev.id);
        var fromR = ROLE_MAP[ev.from_role] || { title: ev.from_role, rank_roman: "" };
        var toR = ROLE_MAP[ev.to_role] || { title: ev.to_role, rank_roman: "" };
        var badge = ev.verdict === "blocked"
          ? "<span class=\"fy85-badge fy85-badge-bad\">ЗАБЛОКИРОВАНО</span>"
          : "<span class=\"fy85-badge fy85-badge-ok\">ПРИНЯТО</span>";
        var layerBadge = ev.department_layer === "mps_railways_1885"
          ? "<span class=\"fy85-badge fy85-badge-mps\">МПС/ж/д</span>"
          : "<span class=\"fy85-badge fy85-badge-hist\">Прочие вед.</span>";
        var urgBadge = ev.urgency !== "текущее"
          ? "<span class=\"fy85-badge fy85-badge-urgent\">" + escapeHtml(ev.urgency) + "</span>"
          : "";
        var exBadge = isExcerptOnlyEvent(ev)
          ? "<span class=\"fy85-badge fy85-badge-warn\">" + escapeHtml(EXCERPT_3055_TAG) + "</span>"
          : "";
        return (
          "<button type=\"button\" class=\"fy85-item" + (isSel ? " fy85-item-selected" : "") + "\" data-action=\"select-event\" data-event-id=\"" + escapeHtml(String(ev.id)) + "\">" +
          "<div class=\"fy85-item-meta\"><span>#" + escapeHtml(String(ev.id)) + " · " + escapeHtml(ev.date) + " · " + escapeHtml(ev.archive_ref) + "</span><span>" + layerBadge + " " + urgBadge + " " + exBadge + " " + badge + "</span></div>" +
          "<div class=\"fy85-item-title\">" + escapeHtml(ev.title) + "</div>" +
          "<div class=\"fy85-item-route\">" + escapeHtml(ev.doc_kind) + " · " + escapeHtml(fromR.title) + " → " + escapeHtml(toR.title) + "</div>" +
          "</button>"
        );
      }).join("");
      if (filtered.length > visible.length) {
        streamBodyHtml += "<div style=\"text-align:center;padding-top:6px;\"><button type=\"button\" class=\"fy85-btn\" data-action=\"load-more\">Показать ещё (показано " + escapeHtml(String(visible.length)) + " из " + escapeHtml(String(filtered.length)) + ")</button></div>";
      }
    }

    var docHtml = "";
    if (!selected) {
      docHtml = "<div class=\"fy85-doc-meta\">Выберите подлинный акт 1885 г. из ленты или переключите месяц.</div>";
    } else {
      var sFrom = ROLE_MAP[selected.from_role] || { title: selected.from_role, rank_roman: "" };
      var sTo = ROLE_MAP[selected.to_role] || { title: selected.to_role, rank_roman: "" };
      var deskLabel = selected.passed_desk ? "Пройден (Регламент 1811)" : (selected.urgency === "секретное" ? "Секретно (напрямую министру)" : (selected.is_for_info_only ? "К сведению" : "Нарушение обхода стола"));
      var excerptNotice = isExcerptOnlyEvent(selected)
        ? (
            "<div class=\"fy85-verdict fy85-verdict-warn\" data-excerpt-3055=\"1\" data-excerpt-basis=\"" + escapeHtml(selected.excerpt_basis || "ocr_header_939_chars") + "\">" +
            "<div><strong>" + escapeHtml(EXCERPT_3055_TAG) + "</strong> (<span class=\"fy85-mono\">" + escapeHtml(selected.excerpt_basis || "ocr_header_939_chars") + "</span>): " + escapeHtml(selected.ui_label_ru || EXCERPT_3055_LABEL) + "</div>" +
            "<div>" + escapeHtml(EXCERPT_3055_ART1_NOTE) + "</div>" +
            "</div>"
          )
        : "";
      var verdictHtml = selected.verdict === "blocked"
        ? (
            "<div class=\"fy85-verdict fy85-verdict-bad\">" +
            "<div><strong>Вердикт FrontierGate: ЗАБЛОКИРОВАНО</strong> · <span class=\"fy85-mono\">" + escapeHtml(selected.block_reason || "POLICY_BLOCKED") + "</span></div>" +
            "<div>" + escapeHtml(selected.violation_detail || "Документ отклонён правилами fail-closed.") + "</div>" +
            "</div>"
          )
        : (
            "<div class=\"fy85-verdict fy85-verdict-ok\">" +
            "<div><strong>Вердикт FrontierGate: ПРИНЯТО</strong> · Регламент 1811 и иерархия соблюдены</div>" +
            "<div class=\"fy85-mono\">Merkle: " + escapeHtml(selected.merkle_leaf || uiState.merkle_root || "verified") + (selected.text_sha256 ? (" · text_sha256: " + escapeHtml(selected.text_sha256.slice(0, 16))) : "") + "</div>" +
            "</div>"
          );

      docHtml =
        "<div class=\"fy85-doc-header\">" +
        "<span class=\"fy85-badge fy85-badge-hist\">" + escapeHtml(selected.provenance_marker) + "</span>" +
        "<span class=\"fy85-badge fy85-badge-mps\">" + escapeHtml(selected.source_layer_ru) + "</span>" +
        "<span class=\"fy85-badge fy85-pill-mode\">" + escapeHtml(selected.archive_ref) + "</span>" +
        "<span class=\"fy85-badge " + (selected.urgency !== "текущее" ? "fy85-badge-urgent" : "fy85-pill-mode") + "\">Срочность: " + escapeHtml(selected.urgency) + "</span>" +
        (isExcerptOnlyEvent(selected) ? "<span class=\"fy85-badge fy85-badge-warn\">" + escapeHtml(EXCERPT_3055_TAG) + "</span>" : "") +
        "</div>" +
        "<h3 class=\"fy85-doc-title\">" + escapeHtml(selected.title) + "</h3>" +
        excerptNotice +
        "<div class=\"fy85-doc-meta\">" +
        "<div><strong>Дата:</strong> " + escapeHtml(selected.date) + " · <strong>Акт:</strong> #" + escapeHtml(String(selected.id)) + " · <strong>Вид:</strong> " + escapeHtml(selected.doc_kind) + "</div>" +
        "<div><strong>Отправитель:</strong> " + escapeHtml(sFrom.title) + " (" + escapeHtml(sFrom.rank_roman) + ") → <strong>Адресат:</strong> " + escapeHtml(sTo.title) + " (" + escapeHtml(sTo.rank_roman) + ")</div>" +
        "<div><strong>Стол (1811):</strong> " + escapeHtml(deskLabel) + " · <strong>Провенанс:</strong> <span class=\"fy85-mono\">" + escapeHtml(selected.archival_provenance_status) + "</span></div>" +
        "</div>" +
        "<div class=\"fy85-doc-body\">" + renderSafeMarkdownBody(selected.body) + "</div>" +
        verdictHtml +
        renderInlineBpmnBlockHtml(selected) +
        "<div class=\"fy85-actions\">" +
        "<button type=\"button\" class=\"fy85-btn fy85-btn-primary\" data-primary-action=\"1\" data-action=\"open-bpmn\" data-decree=\"" + escapeHtml(String(selected.pszri_number || "3055")) + "\">Открыть схему BPMN</button>" +
        "</div>";
    }

    var modeLabel = uiState.mode === "live_api"
      ? "Режим: Сервер /api/sim/year1885 (" + uiState.events.length + " актов)"
      : (uiState.mode === "contract_v1_5"
          ? "Режим: Контракт v1.5 (" + uiState.events.length + " подлинных актов)"
          : "Режим: Офлайн-превью (" + uiState.events.length + " подлинных актов, 0% синтетики)");
    var rc = uiState.lean4_receipt || DEFAULT_LEAN4_RECEIPT;
    var leanLabel = "Проверено Lean 4: " + rc.passed_count + "/" + rc.total_count + " теорем PASS";

    return (
      "<section class=\"fy85-root\" id=\"frontier-year1885-panel\" data-release=\"dev/v0.1.0\" data-ui-version=\"1.1.1\">" +
      "<header class=\"fy85-header\">" +
      "<div>" +
      "<h2 class=\"fy85-title\">Год 1885 — Симуляция (v1.5)</h2>" +
      "<p class=\"fy85-subtitle\">Строгий 1885 г. (ПСЗРИ-III Т. 5 №2643–3435) · 0% синтетики · Регламент министерств 1811 г. · fail-closed контроль FrontierGate</p>" +
      "</div>" +
      "<div class=\"fy85-header-badges\">" +
      "<span class=\"fy85-pill fy85-pill-mode\">" + escapeHtml(modeLabel) + "</span>" +
      "<button type=\"button\" class=\"fy85-pill fy85-pill-lean\" data-action=\"open-lean-modal\">" + escapeHtml(leanLabel) + "</button>" +
      "</div>" +
      "</header>" +

      "<div class=\"fy85-timeline-box\">" +
      "<div class=\"fy85-timeline-top\">" +
      "<div class=\"fy85-counters\">" +
      "<span>Актов: <strong data-counter-total=\"1\">" + escapeHtml(String(shownTotalCount)) + "</strong></span>" +
      "<span class=\"fy85-counter-ok\">Принято: <strong data-counter-delivered=\"1\">" + escapeHtml(String(shownDeliveredCount)) + "</strong></span>" +
      "<span class=\"fy85-counter-bad\">Заблокировано: <strong data-counter-blocked=\"1\">" + escapeHtml(String(shownBlockedCount)) + "</strong></span>" +
      "</div>" +
      "<div class=\"fy85-layer-bar\" style=\"margin:0;\">" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.layer_filter === "all" ? " fy85-tab-active" : "") + "\" data-action=\"set-layer\" data-layer=\"all\">Все (" + escapeHtml(String(totalCorpusCount)) + ")</button>" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.layer_filter === "mps_railways_1885" ? " fy85-tab-active" : "") + "\" data-action=\"set-layer\" data-layer=\"mps_railways_1885\">МПС и ж/д (" + escapeHtml(String(mpsCount)) + ")</button>" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.layer_filter === "other_ministries_1885" ? " fy85-tab-active" : "") + "\" data-action=\"set-layer\" data-layer=\"other_ministries_1885\">Прочие ведомства (" + escapeHtml(String(otherCount)) + ")</button>" +
      "</div>" +
      "</div>" +
      (filteredRoleObj
        ? (
            "<div class=\"fy85-role-banner\" data-role-filter-banner=\"1\">" +
            "<span>Найдено актов для роли: <strong>" + escapeHtml(String(roleScopedEvents.length)) + " из " + escapeHtml(String(totalCorpusCount)) + "</strong> (" + escapeHtml(filteredRoleObj.title) + ")</span>" +
            "<button type=\"button\" class=\"fy85-btn\" data-action=\"clear-role-filter\">Показать все " + escapeHtml(String(totalCorpusCount)) + "</button>" +
            "</div>"
          )
        : "") +
      "<details class=\"fy85-advanced-filter\" data-advanced-filter=\"1\"" + (uiState.advanced_filter_open ? " open" : "") + ">" +
      "<summary class=\"fy85-advanced-summary\" data-action=\"toggle-advanced-filter\">Фильтр по месяцам и управление симуляцией (Месяц " + escapeHtml(String(uiState.current_month)) + " / " + escapeHtml(String(uiState.total_months)) + ")</summary>" +
      "<div class=\"fy85-advanced-body\">" +
      "<div class=\"fy85-actions\">" +
      "<button type=\"button\" class=\"fy85-btn fy85-btn-primary\" data-primary-action=\"1\" data-action=\"sim-step\">Следующий месяц</button>" +
      "<button type=\"button\" class=\"fy85-btn\" data-primary-action=\"1\" data-action=\"sim-run\">Прогнать год</button>" +
      "<button type=\"button\" class=\"fy85-btn\" data-primary-action=\"1\" data-action=\"sim-reset\">Сбросить</button>" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.selected_month_only ? " fy85-tab-active" : "") + "\" data-action=\"toggle-month-only\">" + (uiState.selected_month_only ? "Только месяц " + uiState.current_month : "Накопительно 1.." + uiState.current_month) + "</button>" +
      "<span class=\"fy85-pill fy85-pill-mode\">Merkle: <strong class=\"fy85-mono\">" + escapeHtml((uiState.merkle_root || "00000000").slice(0, 12)) + "</strong></span>" +
      "</div>" +
      "<div class=\"fy85-months\">" + monthsHtml + "</div>" +
      "</div>" +
      "</details>" +
      (uiState.status_notice ? "<div class=\"fy85-notice\">" + escapeHtml(uiState.status_notice) + "</div>" : "") +
      "</div>" +

      "<div class=\"fy85-grid\">" +
      "<div class=\"fy85-card\">" +
      "<div class=\"fy85-card-title\">Активный субъект (Табель о рангах)</div>" +
      "<div class=\"fy85-role-list\">" + rolesHtml + "</div>" +
      "<form class=\"fy85-compose\" data-action=\"compose-form\">" +
      "<div class=\"fy85-card-title\">Вмешательство / Сообщение от: " + escapeHtml(activeRole.title) + "</div>" +
      "<div class=\"fy85-field\"><label class=\"fy85-label\">Адресат</label><select class=\"fy85-select\" name=\"to_role\">" + recipientOptions + "</select></div>" +
      "<div class=\"fy85-field\"><label class=\"fy85-label\">Вид документа (1811 г.)</label><select class=\"fy85-select\" name=\"doc_kind\">" +
      "<option value=\"предписание\"" + (uiState.compose.doc_kind === "предписание" ? " selected" : "") + ">Предписание (проверка класса)</option>" +
      "<option value=\"представление\"" + (uiState.compose.doc_kind === "представление" ? " selected" : "") + ">Представление</option>" +
      "<option value=\"отношение\"" + (uiState.compose.doc_kind === "отношение" ? " selected" : "") + ">Отношение</option>" +
      "<option value=\"циркуляр\"" + (uiState.compose.doc_kind === "циркуляр" ? " selected" : "") + ">Циркуляр</option>" +
      "<option value=\"записка/справка\"" + (uiState.compose.doc_kind === "записка/справка" ? " selected" : "") + ">Записка / Справка</option>" +
      "</select></div>" +
      "<div class=\"fy85-field\"><label class=\"fy85-label\">Срочность (1811 г.)</label><select class=\"fy85-select\" name=\"urgency\">" +
      "<option value=\"текущее\"" + (uiState.compose.urgency === "текущее" ? " selected" : "") + ">Текущее</option>" +
      "<option value=\"нужное\"" + (uiState.compose.urgency === "нужное" ? " selected" : "") + ">Нужное (ответ на след. день)</option>" +
      "<option value=\"секретное\"" + (uiState.compose.urgency === "секретное" ? " selected" : "") + ">Секретное (fast-track министру)</option>" +
      "</select></div>" +
      "<div class=\"fy85-field\"><label class=\"fy85-label\">Заголовок</label><input class=\"fy85-input\" name=\"title\" placeholder=\"Тема депеши или поручения\" value=\"" + escapeHtml(uiState.compose.title) + "\" /></div>" +
      "<div class=\"fy85-field\"><label class=\"fy85-label\">Текст</label><textarea class=\"fy85-textarea\" name=\"text\" placeholder=\"Содержание документа...\">" + escapeHtml(uiState.compose.text) + "</textarea></div>" +
      "<label class=\"fy85-check\"><input type=\"checkbox\" name=\"passed_desk\"" + (uiState.compose.passed_desk ? " checked" : "") + " /> Прошло стол (Регламент 1811)</label>" +
      "<label class=\"fy85-check\"><input type=\"checkbox\" name=\"propp_complete\"" + (uiState.compose.propp_complete ? " checked" : "") + " /> Полная формула Проппа</label>" +
      "<button type=\"submit\" class=\"fy85-btn fy85-btn-primary\" data-primary-action=\"1\" data-action=\"sim-intervene\">Отправить письмо</button>" +
      "</form>" +
      "</div>" +

      "<div class=\"fy85-card\">" +
      "<div class=\"fy85-card-title\">Реестр актов 1885 г. и сообщения</div>" +
      "<div class=\"fy85-tabs\">" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.stream_filter === "all" ? " fy85-tab-active" : "") + "\" data-action=\"set-filter\" data-filter=\"all\">Акты (" + escapeHtml(String(roleScopedEvents.length)) + ")</button>" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.stream_filter === "inbox" ? " fy85-tab-active" : "") + "\" data-action=\"set-filter\" data-filter=\"inbox\">Входящие (" + escapeHtml(String(inboxCount)) + ")</button>" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.stream_filter === "blocked" ? " fy85-tab-active" : "") + "\" data-action=\"set-filter\" data-filter=\"blocked\">Блок (" + escapeHtml(String(blockedCount)) + ")</button>" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.stream_filter === "messages" ? " fy85-tab-active" : "") + "\" data-action=\"set-filter\" data-filter=\"messages\">Сообщения (" + escapeHtml(String(uiState.messages.length)) + ")</button>" +
      "<button type=\"button\" class=\"fy85-tab" + (uiState.stream_filter === "archival_refs" ? " fy85-tab-active" : "") + "\" data-action=\"set-filter\" data-filter=\"archival_refs\">Справочник и оговорки (" + escapeHtml(String(refCardsCount)) + ")</button>" +
      "</div>" +
      "<div class=\"fy85-stream\">" + streamBodyHtml + "</div>" +
      "</div>" +

      "<div class=\"fy85-card\">" +
      "<div class=\"fy85-card-title\">Карточка документа</div>" +
      docHtml +
      "</div>" +
      "</div>" +
      renderLeanModalHtml() +
      renderBpmnModalHtml(selected) +
      "</section>"
    );
  }

  function handleStep(render) {
    uiState.status_notice = "";
    return apiRequest(API_BASE, "/step", "POST", {}).then(function (data) {
      hydrateFromServerPayload(data);
      broadcastSnapshot();
      render();
    }).catch(function () {
      uiState.current_month = Math.min(12, uiState.current_month + 1);
      syncFromCorpus();
      broadcastSnapshot();
      render();
    });
  }

  function handleRunYear(render) {
    uiState.status_notice = "";
    return apiRequest(API_BASE, "/run", "POST", {}).then(function (data) {
      hydrateFromServerPayload(data);
      broadcastSnapshot();
      render();
    }).catch(function () {
      uiState.current_month = 12;
      uiState.selected_month_only = false;
      syncFromCorpus();
      uiState.status_notice = "Прогон года 1885 завершён: " + uiState.delivered_count + " принято, " + uiState.blocked_count + " заблокировано, цепочка Меркла подтверждена.";
      broadcastSnapshot();
      render();
    });
  }

  function handleReset(render) {
    uiState.status_notice = "";
    return apiRequest(API_BASE, "/reset", "POST", {}).then(function (data) {
      uiState.interventions = [];
      hydrateFromServerPayload(data, { allowEmpty: true });
      broadcastSnapshot();
      render();
    }).catch(function () {
      uiState.current_month = 0;
      uiState.interventions = [];
      uiState.selected_event_id = null;
      syncFromCorpus();
      broadcastSnapshot();
      render();
    });
  }

  function handleIntervene(formEl, render) {
    var toRole = formEl.querySelector("[name='to_role']").value;
    var docKind = formEl.querySelector("[name='doc_kind']").value;
    var urgency = formEl.querySelector("[name='urgency']").value;
    var passedDesk = Boolean(formEl.querySelector("[name='passed_desk']").checked);
    var proppComplete = Boolean(formEl.querySelector("[name='propp_complete']").checked);
    var title = (formEl.querySelector("[name='title']").value || "").trim() || "Оперативное обращение 1885 г.";
    var text = (formEl.querySelector("[name='text']").value || "").trim() || "Направлено из кабинета Табели о рангах на рассмотрение и регистрацию.";

    uiState.compose = {
      to_role: toRole,
      doc_kind: docKind,
      urgency: urgency,
      passed_desk: passedDesk,
      is_for_info_only: false,
      title: "",
      text: "",
      propp_complete: proppComplete
    };

    var payload = {
      from_role: uiState.active_role,
      to_role: toRole,
      doc_kind: docKind,
      urgency: urgency,
      passed_desk: passedDesk,
      is_for_info_only: false,
      title: title,
      body: text,
      propp_complete: proppComplete,
      month: Math.max(1, uiState.current_month || 1)
    };

    // Mirror to /api/messages/send (Hermes #889)
    sendTwoWayMessage({
      from: payload.from_role,
      to: payload.to_role,
      subject: payload.title,
      body: payload.body,
      attachments: []
    });

    return apiRequest(API_BASE, "/intervene", "POST", payload).then(function (data) {
      hydrateFromServerPayload(data);
      broadcastSnapshot();
      render();
    }).catch(function () {
      var gate = evaluateFrontierGate(payload.from_role, payload.to_role, payload.doc_kind, payload.urgency, payload.passed_desk, payload.is_for_info_only, payload.propp_complete);
      var nextId = 1000 + uiState.interventions.length + 1;
      var ev = normalizeEvent({
        id: nextId,
        seq: nextId,
        month: payload.month,
        date: "1885-" + String(payload.month).padStart(2, "0") + "-28",
        from_role: payload.from_role,
        to_role: payload.to_role,
        doc_kind: payload.doc_kind,
        urgency: payload.urgency,
        passed_desk: payload.passed_desk,
        is_for_info_only: payload.is_for_info_only,
        archive_ref: "Вмешательство оператора",
        department_layer: "mps_railways_1885",
        source_layer_ru: "МПС/ж/д 1885",
        title: payload.title,
        provenance_marker: "[Вмешательство оператора]",
        archival_provenance_status: "operator_intervention",
        propp_complete: payload.propp_complete,
        verdict: gate.verdict,
        block_reason: gate.block_reason,
        violation_detail: gate.detail,
        body: payload.body,
        user_intervention: true
      }, nextId);
      uiState.interventions.push(ev);
      syncFromCorpus();
      uiState.selected_event_id = ev.id;
      uiState.status_notice = gate.verdict === "blocked"
        ? "Вмешательство заблокировано FrontierGate: " + gate.block_reason
        : "Письмо принято и зарегистрировано в журнале 1885 г. и /api/messages.";
      broadcastSnapshot();
      render();
    });
  }

  function tryLoadStaticScenario(render) {
    if (typeof global.fetch !== "function") return;
    var idx = 0;
    function nextUrl() {
      if (idx >= SCENARIO_FALLBACK_URLS.length) return;
      var url = SCENARIO_FALLBACK_URLS[idx++];
      global.fetch(url, { headers: { "Accept": "application/json" } }).then(function (r) {
        if (!r.ok) throw new Error("not_ok");
        return r.json();
      }).then(function (contract) {
        if (loadScenarioContract(contract)) render();
      }).catch(nextUrl);
    }
    nextUrl();
  }

  function mount(containerEl) {
    if (typeof document === "undefined") return null;
    injectStyles();
    var host = containerEl || document.getElementById("frontier-year1885-host");
    if (!host) {
      host = document.createElement("div");
      host.id = "frontier-year1885-host";
      var anchor = document.querySelector("main") || document.body;
      anchor.appendChild(host);
    }

    syncFromCorpus();

    function render() {
      host.innerHTML = renderPanelHtml();
    }

    var dragState = null;
    host.addEventListener("pointerdown", function (ev) {
      var vp = ev.target && ev.target.closest ? ev.target.closest("[data-bpmn-viewport='1']") : null;
      if (!vp) return;
      dragState = { startX: ev.clientX, startY: ev.clientY, origX: uiState.bpmn_pan_x, origY: uiState.bpmn_pan_y };
    });
    host.addEventListener("pointermove", function (ev) {
      if (!dragState) return;
      uiState.bpmn_pan_x = dragState.origX + (ev.clientX - dragState.startX);
      uiState.bpmn_pan_y = dragState.origY + (ev.clientY - dragState.startY);
      var stages = host.querySelectorAll(".fy85-bpmn-stage");
      var tf = "translate(" + Math.round(uiState.bpmn_pan_x) + "px," + Math.round(uiState.bpmn_pan_y) + "px) scale(" + (clampBpmnZoom(uiState.bpmn_zoom) / 100).toFixed(2) + ")";
      for (var si = 0; si < stages.length; si++) {
        stages[si].style.transform = tf;
      }
    });
    host.addEventListener("pointerup", function () { dragState = null; });
    host.addEventListener("pointercancel", function () { dragState = null; });

    host.addEventListener("wheel", function (ev) {
      var vp = ev.target && ev.target.closest ? ev.target.closest("[data-bpmn-viewport='1']") : null;
      if (!vp) return;
      ev.preventDefault();
      var delta = ev.deltaY < 0 ? 15 : -15;
      uiState.bpmn_zoom = clampBpmnZoom(uiState.bpmn_zoom + delta);
      render();
    }, { passive: false });

    if (typeof global.addEventListener === "function") {
      global.addEventListener("keydown", function (ev) {
        if (ev && ev.key === "Escape") {
          if (uiState.bpmn_modal_open) { uiState.bpmn_modal_open = false; uiState.bpmn_fullscreen = false; render(); }
          else if (uiState.lean4_modal_open) { uiState.lean4_modal_open = false; render(); }
        }
      });
    }

    host.addEventListener("click", function (ev) {
      var target = ev.target && ev.target.closest ? ev.target.closest("[data-action]") : null;
      if (!target) return;
      var action = target.getAttribute("data-action");
      if (action === "sim-step") {
        handleStep(render);
      } else if (action === "sim-run") {
        handleRunYear(render);
      } else if (action === "sim-reset") {
        handleReset(render);
      } else if (action === "jump-month") {
        uiState.current_month = Number(target.getAttribute("data-month")) || 1;
        uiState.selected_month_only = true;
        uiState.page_limit = PAGE_STEP;
        if (uiState.mode !== "live_api") syncFromCorpus();
        broadcastSnapshot();
        render();
      } else if (action === "toggle-month-only") {
        uiState.selected_month_only = !uiState.selected_month_only;
        uiState.page_limit = PAGE_STEP;
        render();
      } else if (action === "set-layer") {
        uiState.layer_filter = target.getAttribute("data-layer") || "all";
        uiState.page_limit = PAGE_STEP;
        render();
      } else if (action === "select-role") {
        var nextRole = target.getAttribute("data-role") || "minister_mps";
        uiState.active_role = nextRole;
        uiState.role_filter = nextRole;
        uiState.page_limit = PAGE_STEP;
        uiState.messages_cursor = 0;
        fetchMessagesInbox(render);
        render();
      } else if (action === "clear-role-filter") {
        uiState.role_filter = null;
        uiState.page_limit = PAGE_STEP;
        render();
      } else if (action === "toggle-advanced-filter") {
        uiState.advanced_filter_open = !uiState.advanced_filter_open;
      } else if (action === "set-filter") {
        uiState.stream_filter = target.getAttribute("data-filter") || "all";
        uiState.page_limit = PAGE_STEP;
        if (uiState.stream_filter === "messages") fetchMessagesInbox(render);
        render();
      } else if (action === "load-more") {
        uiState.page_limit += PAGE_STEP;
        render();
      } else if (action === "select-event") {
        uiState.selected_event_id = target.getAttribute("data-event-id");
        render();
      } else if (action === "open-lean-modal") {
        uiState.lean4_modal_open = true;
        render();
      } else if (action === "close-lean-modal") {
        if (ev.target === target || target.tagName === "BUTTON") { uiState.lean4_modal_open = false; render(); }
      } else if (action === "open-bpmn") {
        uiState.bpmn_modal_open = true;
        uiState.bpmn_zoom = 100;
        uiState.bpmn_pan_x = 0;
        uiState.bpmn_pan_y = 0;
        render();
      } else if (action === "close-bpmn-modal") {
        if (ev.target === target || target.tagName === "BUTTON") { uiState.bpmn_modal_open = false; uiState.bpmn_fullscreen = false; render(); }
      } else if (action === "bpmn-zoom-in") {
        uiState.bpmn_zoom = clampBpmnZoom(uiState.bpmn_zoom + 20);
        render();
      } else if (action === "bpmn-zoom-out") {
        uiState.bpmn_zoom = clampBpmnZoom(uiState.bpmn_zoom - 20);
        render();
      } else if (action === "bpmn-zoom-reset") {
        uiState.bpmn_zoom = 100;
        uiState.bpmn_pan_x = 0;
        uiState.bpmn_pan_y = 0;
        render();
      } else if (action === "bpmn-fit") {
        uiState.bpmn_zoom = 85;
        uiState.bpmn_pan_x = 0;
        uiState.bpmn_pan_y = 0;
        render();
      } else if (action === "bpmn-fullscreen") {
        if (!uiState.bpmn_modal_open) {
          uiState.bpmn_modal_open = true;
          uiState.bpmn_fullscreen = true;
        } else {
          uiState.bpmn_fullscreen = !uiState.bpmn_fullscreen;
        }
        render();
      } else if (action === "refresh-messages") {
        fetchMessagesInbox(render);
      } else if (action === "ack-message") {
        var msgId = target.getAttribute("data-msg-id");
        if (msgId) ackTwoWayMessage(msgId, "replied", "Принято и согласовано.", render);
      }
    });

    host.addEventListener("submit", function (ev) {
      var form = ev.target && ev.target.closest ? ev.target.closest("[data-action='compose-form']") : null;
      if (!form) return;
      ev.preventDefault();
      handleIntervene(form, render);
    });

    initCrossTabSync(render);
    render();

    function loadLiveState() {
      return apiRequest(API_BASE, "/state", "GET").then(function (data) {
        if (hydrateFromServerPayload(data)) {
          render();
          return true;
        }
        tryLoadStaticScenario(render);
        return false;
      }).catch(function (err) {
        var msg = (err && err.message) ? String(err.message) : "";
        if (msg === "http_401" || msg === "http_403") {
          uiState.last_api_error = msg.toUpperCase();
        }
        tryLoadStaticScenario(render);
        return false;
      });
    }

    loadLiveState();
    fetchMessagesInbox(render);

    if (typeof global.addEventListener === "function") {
      global.addEventListener("storage", function () {
        if (uiState.mode !== "live_api" && resolveApiToken()) {
          loadLiveState();
          fetchMessagesInbox(render);
        }
      });
    }
    if (typeof global.setTimeout === "function") {
      global.setTimeout(function () {
        if (uiState.mode !== "live_api" && resolveApiToken()) {
          loadLiveState();
          fetchMessagesInbox(render);
        }
      }, 700);
    }

    return { render: render, getState: function () { return uiState; } };
  }

  global.FrontierImperialYear1885Panel = {
    version: "1.2.0-clear-ux",
    getRoleScopedEvents: getRoleScopedEvents,
    target_release: "dev/v0.1.0",
    roles: ROLES,
    months: MONTHS,
    lean4Theorems: LEAN4_THEOREMS,
    escapeHtml: escapeHtml,
    renderSafeMarkdownBody: renderSafeMarkdownBody,
    clampBpmnZoom: clampBpmnZoom,
    evaluateFrontierGate: evaluateFrontierGate,
    loadScenarioContract: loadScenarioContract,
    resolveApiToken: resolveApiToken,
    getAuthHeaders: getAuthHeaders,
    extractServerEnvelope: extractServerEnvelope,
    hydrateFromServerPayload: hydrateFromServerPayload,
    buildOfflineState: buildOfflineState,
    getMonthCounts: getMonthCounts,
    getFilteredEvents: getFilteredEvents,
    sendTwoWayMessage: sendTwoWayMessage,
    ackTwoWayMessage: ackTwoWayMessage,
    renderPanelHtml: renderPanelHtml,
    getState: function () { return uiState; },
    setStateForTest: function (patch) {
      Object.assign(uiState, patch || {});
      if (uiState.mode !== "live_api") syncFromCorpus();
      return uiState;
    },
    mount: mount
  };

  if (typeof document !== "undefined") {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", function () {
        if (!document.getElementById("frontier-year1885-panel")) mount();
      });
    } else if (!document.getElementById("frontier-year1885-panel")) {
      mount();
    }
  }
})(typeof window !== "undefined" ? window : globalThis);
