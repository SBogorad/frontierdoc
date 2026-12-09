/* FrontierDoc / УКЛАД dev/v0.1.0 (внутренняя пред-альфа) — Изолированный прототип карточки S-01 (Layer II UI)
 * Поручение Эгиды: 2026-12-08-dev-v0.1.0-aegis-task-laplace-archimedes-s01-s16-tdd (ТЗ №37 §7, §17, B-10).
 * Границы: 0 правок в src/ (ADR-001), 0 правок в app.html/sw.js, 0 пересечений с исторической витриной (ADR-010), 0 UI для S-16 (ТЗ №39 §4.2).
 * Calm UI 4+-1 (ADR-003): <= 3 кнопок первого экрана, рабочая область документа >= 68%, 0 кнопок в шапке /app, светлая тема WCAG AA >= 4.5:1.
 * Правовая рамка: 63-ФЗ / 152-ФЗ, ИИ-агент не субъект права, подпись только человеком с МЧД 003, ПДн строго токенизированы.
 */
(function (global) {
  "use strict";

  var CONTRACT_URL = "/contracts/s01_document_registry_acceptance_v1.json";

  var SIX_SECTIONS = [
    { id: "preparation", num: 1, title: "Подготовка" },
    { id: "recipients", num: 2, title: "Адресаты" },
    { id: "info_systems", num: 3, title: "Информационные системы" },
    { id: "content", num: 4, title: "Содержание" },
    { id: "attachments", num: 5, title: "Вложения" },
    { id: "relations", num: 6, title: "Взаимосвязь документов" }
  ];

  function createDefaultDocument() {
    return {
      doc_id: "DOC-S01-2026-0042",
      version: "v1.1",
      status: "in_approval",
      signed_by_human_mchd: false,
      mchd_id: null,
      registered: false,
      registration_number: null,
      archived: false,
      agent_processing_allowed: true,
      agent_flag_history: [
        { ts: "2026-12-08T10:00:00Z", actor_token: "actor:editor_01", from: null, to: true, reason: "Первичная настройка карточки S-01" }
      ],
      preparation: {
        doc_kind: "Распоряжение",
        author_token: "actor:editor_01",
        department_code: "DEP-OPS-04",
        created_at: "2026-12-08T09:30:00Z",
        recall_history: []
      },
      recipients: [
        { actor_token: "actor:director_02", role: "Утверждающий (МЧД 003)", channel: "Внутренний контур СЭД" },
        { actor_token: "actor:coauthor_a", role: "Соавтор (ветка A)", channel: "Согласование" },
        { actor_token: "actor:coauthor_b", role: "Соавтор (ветка B)", channel: "Согласование" }
      ],
      info_systems: [
        { system_code: "SED-CORE-S01", sync_status: "connected", mode: "fail-closed" },
        { system_code: "MCHD-003-VERIFY", sync_status: "ready", mode: "63-FZ" }
      ],
      content: {
        title: "Порядок регламентного взаимодействия служб при переходе на целевой график",
        fields: {
          "content.preamble": "Настоящий документ определяет порядок согласования регламентных изменений без прерывания основного контура.",
          "content.clause_3": "Срок исполнения поручений по категории «Срочное» составляет 1 рабочий день с момента регистрации.",
          "content.control": "Контроль исполнения закрепляется за ответственным руководителем подразделения (токен actor:director_02)."
        }
      },
      attachments: [
        { id: "att-1", name: "reglament_matrix_v1.pdf", size_kb: 184, sha256: "a1f9c2e04b7182d3" },
        { id: "att-2", name: "checklist_152fz_tokens.csv", size_kb: 24, sha256: "9b44e7d201c8aa19" }
      ],
      relations: [
        { rel_type: "supersedes", target_doc_id: "DOC-S01-2026-0019", label: "Заменяет предыдущую редакцию v1.0" },
        { rel_type: "references", target_doc_id: "DOC-NORM-1811-REF", label: "Опорный регламент прохождения инстанций" }
      ],
      route: [
        { step: 1, stage: "Подготовка и ветвление", actor_token: "actor:editor_01", role_kind: "human", status: "done", resolution: "Созданы две параллельные ветки соавторов." },
        { step: 2, stage: "Согласование и слияние веток", actor_token: "actor:coauthor_a", role_kind: "human", status: "active", resolution: "Обнаружен конфликт на поле content.clause_3." },
        { step: 3, stage: "Подписание (УКЭП + МЧД 003)", actor_token: "actor:director_02", role_kind: "human_mchd", status: "pending", resolution: "Ожидается подпись человека (ИИ-агент не подписывает)." },
        { step: 4, stage: "Регистрация в реестре S-01", actor_token: "agent:registrar_01", role_kind: "agent_registrar", status: "blocked_until_signed", resolution: "Доступно строго после подписи человеком (S01-T2)." }
      ],
      branches: [
        { id: "main", label: "main (v1.1)", status: "active", author_token: "actor:editor_01", parent: "v1.0", conflict_field: null },
        {
          id: "branch/coauthor-A",
          label: "branch/coauthor-A",
          status: "conflict",
          author_token: "actor:coauthor_a",
          parent: "v1.1",
          conflict_field: "content.clause_3",
          proposed_value: "Срок исполнения поручений по категории «Срочное» составляет 24 часа с момента регистрации."
        },
        {
          id: "branch/coauthor-B",
          label: "branch/coauthor-B",
          status: "conflict",
          author_token: "actor:coauthor_b",
          parent: "v1.1",
          conflict_field: "content.clause_3",
          proposed_value: "Срок исполнения поручений по категории «Срочное» составляет 1 рабочий день (не позднее 18:00 следующего дня)."
        },
        {
          id: "branch/experimental-draft",
          label: "branch/experimental-draft",
          status: "rejected",
          author_token: "actor:coauthor_b",
          parent: "v1.0",
          conflict_field: null,
          rejected_by: "actor:editor_01",
          reject_reason: "Отклонена редактором: дублирует действующий пункт."
        }
      ],
      read_log: [
        { ts: "2026-12-08T09:35:00Z", actor_token: "actor:editor_01", role: "Редактор", version: "v1.1" },
        { ts: "2026-12-08T09:48:00Z", actor_token: "actor:coauthor_a", role: "Соавтор A", version: "v1.1" },
        { ts: "2026-12-08T10:12:00Z", actor_token: "actor:coauthor_b", role: "Соавтор B", version: "v1.1" }
      ]
    };
  }

  function escapeHtml(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function bumpMinorVersion(ver) {
    if (typeof ver === "number" && Number.isFinite(ver)) {
      return ver + 1;
    }
    var s = String(ver || "v1.0").trim();
    if (/^\d+$/.test(s)) return Number(s) + 1;
    var m = /^v(\d+)\.(\d+)$/.exec(s);
    if (!m) return "v1.2";
    return "v" + m[1] + "." + (Number(m[2]) + 1);
  }

  var uiState = {
    doc: createDefaultDocument(),
    current_actor_token: "actor:editor_01",
    current_actor_role: "editor",
    active_section: "content",
    side_tab: "branches",
    recall_reason: "",
    status_notice: "",
    last_error_code: null,
    contract_loaded: false
  };

  function getBranchConflictFields(b) {
    if (!b || typeof b !== "object") return [];
    if (Array.isArray(b.conflict_fields) && b.conflict_fields.length > 0) return b.conflict_fields.slice();
    if (b.conflict_field) return [b.conflict_field];
    return [];
  }

  function getActiveConflicts(doc) {
    var d = doc || uiState.doc;
    return (d.branches || []).filter(function (b) {
      return b.status === "conflict" && getBranchConflictFields(b).length > 0;
    });
  }

  // S01-T1: Signed document is immutable; edit fails closed (409); recall requires mandatory reason -> new version
  function attemptDirectEdit(fieldKey, newValue) {
    if (uiState.doc.signed_by_human_mchd || uiState.doc.status === "signed" || uiState.doc.status === "registered") {
      uiState.last_error_code = 409;
      uiState.status_notice = "ОТКАЗ (HTTP 409): подписанный документ неизменяем (S01-T1). Выполните отзыв с обязательной причиной для создания новой версии.";
      return { ok: false, http_status: 409, code: "SIGNED_DOC_IMMUTABLE" };
    }
    uiState.doc.content.fields[fieldKey] = String(newValue || "");
    uiState.last_error_code = null;
    uiState.status_notice = "Поле " + fieldKey + " обновлено в черновике.";
    return { ok: true, http_status: 200 };
  }

  function recallAndCreateNewVersion(reason) {
    var cleanReason = String(reason || "").trim();
    if (!cleanReason) {
      uiState.last_error_code = 422;
      uiState.status_notice = "ОТКАЗ (HTTP 422): для отзыва подписанного документа обязательна причина (S01-T1).";
      return { ok: false, http_status: 422, code: "RECALL_REASON_REQUIRED" };
    }
    var prevVer = uiState.doc.version;
    var nextVer = bumpMinorVersion(prevVer);
    uiState.doc.preparation.recall_history.push({
      ts: new Date().toISOString(),
      actor_token: uiState.current_actor_token,
      from_version: prevVer,
      to_version: nextVer,
      reason: cleanReason
    });
    uiState.doc.relations.unshift({
      rel_type: "recalled_from",
      target_doc_id: uiState.doc.doc_id + "@" + prevVer,
      label: "Отзыв " + prevVer + ": " + cleanReason
    });
    uiState.doc.version = nextVer;
    uiState.doc.status = "draft";
    uiState.doc.signed_by_human_mchd = false;
    uiState.doc.registered = false;
    uiState.last_error_code = null;
    uiState.status_notice = "Документ отозван (" + prevVer + " → " + nextVer + "), создана новая редактируемая версия.";
    return { ok: true, http_status: 200, version: nextVer };
  }

  // S01-T2: Registration forbidden before human МЧД 003 signature; allowed after
  function signByHumanMchd(mchdId) {
    if (uiState.current_actor_role === "agent") {
      uiState.last_error_code = 403;
      uiState.status_notice = "ОТКАЗ: ИИ-агент не является субъектом права и не может подписывать документ (63-ФЗ / ADR-006).";
      return { ok: false, http_status: 403, code: "AGENT_CANNOT_SIGN" };
    }
    uiState.doc.signed_by_human_mchd = true;
    uiState.doc.mchd_id = mchdId || "MCHD-003-2026-8841";
    uiState.doc.status = "signed";
    uiState.doc.route.forEach(function (r) {
      if (r.step === 3) { r.status = "done"; r.resolution = "Подписано человеком (" + uiState.doc.mchd_id + ")."; }
      if (r.step === 4) { r.status = "ready"; r.resolution = "Готово к регистрации агентом-регистратором."; }
    });
    uiState.last_error_code = null;
    uiState.status_notice = "Документ подписан человеком (" + uiState.doc.mchd_id + "). Регистрация разблокирована.";
    return { ok: true, http_status: 200 };
  }

  function attemptRegister(registrarToken) {
    if (!uiState.doc.signed_by_human_mchd) {
      uiState.last_error_code = 422;
      uiState.status_notice = "ОТКАЗ (HTTP 422): регистрация черновика или документа на согласовании запрещена до подписи человеком с МЧД 003 (S01-T2).";
      return { ok: false, http_status: 422, code: "REGISTRATION_REQUIRES_HUMAN_SIGNATURE" };
    }
    uiState.doc.registered = true;
    uiState.doc.status = "registered";
    uiState.doc.registration_number = "РЕГ-S01-2026-0118";
    uiState.doc.route.forEach(function (r) {
      if (r.step === 4) { r.status = "done"; r.resolution = "Зарегистрировано (" + (registrarToken || "agent:registrar_01") + "): " + uiState.doc.registration_number; }
    });
    uiState.last_error_code = null;
    uiState.status_notice = "Документ зарегистрирован (" + uiState.doc.registration_number + ").";
    return { ok: true, http_status: 200, registration_number: uiState.doc.registration_number };
  }

  // S01-T3 (B-10): Resolve conflict on a field -> creates new version & clears conflict marker in both branches; only editor can discard a branch
  function resolveBranchConflict(chosenBranchId) {
    var conflicts = getActiveConflicts(uiState.doc);
    if (conflicts.length === 0) {
      return { ok: false, code: "NO_ACTIVE_CONFLICT" };
    }
    var chosen = conflicts.find(function (b) { return b.id === chosenBranchId; }) || conflicts[0];
    var fields = getBranchConflictFields(chosen);
    var field = fields[0] || chosen.conflict_field;
    var nextVer = bumpMinorVersion(uiState.doc.version);
    if (field && chosen.proposed_value) {
      uiState.doc.content.fields[field] = chosen.proposed_value;
    }
    uiState.doc.branches.forEach(function (b) {
      var bFields = getBranchConflictFields(b);
      if (b.status === "conflict" && (b.conflict_field === field || bFields.indexOf(field) !== -1)) {
        b.status = "merged";
        b.conflict_field = null;
        b.conflict_fields = [];
        b.merged_into = nextVer;
      }
    });
    uiState.doc.branches.push({
      id: "merge/" + nextVer,
      label: "main (" + nextVer + ", слияние)",
      status: "active",
      author_token: uiState.current_actor_token,
      parent: chosen.id,
      conflict_field: null
    });
    uiState.doc.version = nextVer;
    uiState.last_error_code = null;
    uiState.status_notice = "Конфликт по полю " + field + " разрешён (" + chosen.id + "): создана версия " + nextVer + ", метка конфликта снята в обеих ветках (S01-T3).";
    return { ok: true, version: nextVer, resolved_field: field };
  }

  function discardBranch(branchId) {
    if (uiState.current_actor_role !== "editor") {
      uiState.last_error_code = 403;
      uiState.status_notice = "ОТКАЗ (HTTP 403): отбросить ветку может только редактор документа (S01-T3).";
      return { ok: false, http_status: 403, code: "ONLY_EDITOR_CAN_DISCARD_BRANCH" };
    }
    var br = (uiState.doc.branches || []).find(function (b) { return b.id === branchId; });
    if (!br) return { ok: false, http_status: 404, code: "BRANCH_NOT_FOUND" };
    br.status = "rejected";
    br.conflict_field = null;
    br.rejected_by = uiState.current_actor_token;
    br.reject_reason = "Отклонена редактором (" + uiState.current_actor_token + ").";
    uiState.last_error_code = null;
    uiState.status_notice = "Ветка " + branchId + " отклонена редактором.";
    return { ok: true, http_status: 200 };
  }

  // S01-T6: Toggle agent_processing_allowed (recorded in history) + agent read guard + read_log
  function toggleAgentProcessing(nextVal, reason) {
    var prev = Boolean(uiState.doc.agent_processing_allowed);
    var val = nextVal != null ? Boolean(nextVal) : !prev;
    uiState.doc.agent_processing_allowed = val;
    uiState.doc.agent_flag_history.push({
      ts: new Date().toISOString(),
      actor_token: uiState.current_actor_token,
      from: prev,
      to: val,
      reason: reason || (val ? "Разрешена обработка агентами" : "Запрещена обработка агентами")
    });
    uiState.status_notice = "Флаг «Обработка агентами» изменён: " + (val ? "разрешено" : "запрещено") + " (записано в историю S01-T6).";
    return { ok: true, agent_processing_allowed: val };
  }

  function attemptAgentReadText(agentToken) {
    if (!uiState.doc.agent_processing_allowed) {
      uiState.last_error_code = 403;
      return { ok: false, http_status: 403, code: "AGENT_PROCESSING_FORBIDDEN", actor: agentToken || "agent:assistant_01" };
    }
    var fieldKeys = Object.keys((uiState.doc.content && uiState.doc.content.fields) || {});
    var firstText = uiState.doc.content.fields["content.clause_3"] || uiState.doc.content.fields["content.clause_2"] || (fieldKeys.length ? uiState.doc.content.fields[fieldKeys[0]] : "");
    return { ok: true, http_status: 200, text: firstText };
  }

  function recordView(actorToken, roleLabel) {
    uiState.doc.read_log.push({
      ts: new Date().toISOString(),
      actor_token: actorToken || uiState.current_actor_token,
      role: roleLabel || uiState.current_actor_role,
      version: uiState.doc.version
    });
    return uiState.doc.read_log.length;
  }

  function loadAcceptanceContract(contract) {
    if (!contract || typeof contract !== "object") return false;
    var fixture = (contract.ui_card_fixture && typeof contract.ui_card_fixture === "object")
      ? contract.ui_card_fixture
      : ((contract.sample_document && typeof contract.sample_document === "object") ? contract.sample_document : null);
    if (!fixture) return false;

    if (contract.sample_document && !contract.ui_card_fixture) {
      uiState.doc = Object.assign(createDefaultDocument(), contract.sample_document);
      uiState.contract_loaded = true;
      return true;
    }

    var doc = createDefaultDocument();
    if (fixture.doc_id) doc.doc_id = String(fixture.doc_id);
    if (fixture.version != null) doc.version = fixture.version;
    if (fixture.status) doc.status = String(fixture.status);
    if (fixture.agent_processing_allowed != null) {
      doc.agent_processing_allowed = Boolean(fixture.agent_processing_allowed);
    }

    // Build lookup of S01-T3 branch author tokens & proposed values if present in test_cases
    var t3BranchMeta = {};
    if (Array.isArray(contract.test_cases)) {
      var t3 = contract.test_cases.find(function (tc) { return tc && tc.id === "S01-T3"; });
      if (t3 && t3.initial_state && Array.isArray(t3.initial_state.branches)) {
        t3.initial_state.branches.forEach(function (tb) {
          if (tb && tb.branch_id) {
            t3BranchMeta[tb.branch_id] = {
              author_token: tb.author_token || "actor:coauthor",
              proposed_value: tb.value || ""
            };
          }
        });
      }
    }

    // Map 6 sections from sections_tz37_s7
    if (Array.isArray(fixture.sections_tz37_s7)) {
      fixture.sections_tz37_s7.forEach(function (sec) {
        if (!sec || typeof sec !== "object") return;
        if (sec.id === "preparation") {
          doc.preparation = {
            doc_kind: sec.doc_kind || doc.preparation.doc_kind,
            author_token: sec.author_token || doc.preparation.author_token,
            department_code: sec.department || sec.department_code || doc.preparation.department_code,
            created_at: sec.created_at || doc.preparation.created_at,
            recall_history: []
          };
        } else if (sec.id === "recipients" && Array.isArray(sec.items)) {
          doc.recipients = sec.items.map(function (item, idx) {
            if (typeof item === "string") {
              return { actor_token: "recipient:" + (idx + 1), role: item, channel: "СЭД S-01" };
            }
            return {
              actor_token: item.actor_token || ("recipient:" + (idx + 1)),
              role: item.role || item.name || String(item),
              channel: item.channel || "СЭД S-01"
            };
          });
        } else if ((sec.id === "information_systems" || sec.id === "info_systems") && Array.isArray(sec.items)) {
          doc.info_systems = sec.items.map(function (item) {
            if (typeof item === "string") {
              return { system_code: item, sync_status: "connected", mode: "fail-closed" };
            }
            return {
              system_code: item.system_code || item.name || String(item),
              sync_status: item.sync_status || "connected",
              mode: item.mode || "fail-closed"
            };
          });
        } else if (sec.id === "content") {
          var nextFields = {};
          if (Array.isArray(sec.clauses)) {
            sec.clauses.forEach(function (cl, idx) {
              if (!cl) return;
              var k = cl.field || ("content.clause_" + (idx + 1));
              nextFields[k] = cl.text || "";
            });
          } else if (sec.fields && typeof sec.fields === "object") {
            nextFields = Object.assign({}, sec.fields);
          }
          if (Object.keys(nextFields).length > 0) {
            doc.content = {
              title: sec.title || fixture.purpose || doc.content.title,
              fields: nextFields
            };
          }
        } else if (sec.id === "attachments" && Array.isArray(sec.items)) {
          doc.attachments = sec.items.map(function (att, idx) {
            return {
              id: att.id || ("att-" + (idx + 1)),
              name: att.name || "attachment",
              size_kb: att.size_kb != null ? att.size_kb : 0,
              sha256: att.sha256 || ""
            };
          });
        } else if ((sec.id === "document_relations" || sec.id === "relations") && Array.isArray(sec.items)) {
          doc.relations = sec.items.map(function (rl) {
            return {
              rel_type: rl.relation || rl.rel_type || "references",
              target_doc_id: rl.target_doc_id || "",
              label: rl.label || ((rl.relation || rl.rel_type || "связь") + " → " + (rl.target_doc_id || ""))
            };
          });
        }
      });
    }

    // Map branch_graph_b10 (supports conflict_fields[] array + active/conflict/discarded statuses + merges)
    if (fixture.branch_graph_b10 && typeof fixture.branch_graph_b10 === "object") {
      var bg = fixture.branch_graph_b10;
      doc.base_version = bg.base_version != null ? bg.base_version : 1;
      doc.merges = Array.isArray(bg.merges) ? bg.merges.slice() : [];
      if (Array.isArray(bg.branches) && bg.branches.length > 0) {
        doc.branches = bg.branches.map(function (b) {
          var cFields = Array.isArray(b.conflict_fields) ? b.conflict_fields.slice() : (b.conflict_field ? [b.conflict_field] : []);
          var extra = t3BranchMeta[b.id] || {};
          return {
            id: b.id,
            label: b.label || b.id,
            status: b.status || "active",
            author_token: b.author_token || extra.author_token || (b.id === "br-main" ? doc.preparation.author_token : "<<PII:PERSON_01>>"),
            parent: b.parent || ("v" + doc.base_version),
            conflict_fields: cFields,
            conflict_field: cFields.length > 0 ? cFields[0] : null,
            proposed_value: b.proposed_value || extra.proposed_value || "",
            reject_reason: b.status === "discarded" ? "Ветка отброшена редактором (S01-T3 / B-10)." : (b.reject_reason || "")
          };
        });
      }
    }

    // Map route_and_resolutions
    if (Array.isArray(fixture.route_and_resolutions)) {
      doc.route = fixture.route_and_resolutions.map(function (r, idx) {
        return {
          step: r.step != null ? r.step : (idx + 1),
          stage: r.role || r.stage || ("Шаг " + (idx + 1)),
          actor_token: r.actor_token || doc.preparation.author_token,
          role_kind: r.role_kind || "human",
          status: r.state || r.status || "pending",
          resolution: r.resolution || "Ожидается решение."
        };
      });
    }

    // Map read_log
    if (Array.isArray(fixture.read_log)) {
      doc.read_log = fixture.read_log.map(function (l) {
        return {
          ts: l.ts || "",
          actor_token: l.actor_token || "<<PII:PERSON_01>>",
          role: l.role || "Участник",
          version: l.version != null ? String(l.version) : String(doc.version)
        };
      });
    }

    uiState.doc = doc;
    uiState.contract_loaded = true;
    uiState.contract_schema_version = contract.schema_version || "s01_document_registry_acceptance_v1";
    return true;
  }

  function injectStyles() {
    if (typeof document === "undefined") return;
    if (document.getElementById("frontier-s01-card-styles")) return;
    var style = document.createElement("style");
    style.id = "frontier-s01-card-styles";
    style.textContent = [
      ".fs01-root{background:#FAF9F6;color:#1A1917;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;border:1px solid #E5E2DC;border-radius:8px;padding:18px;margin:14px 0;box-sizing:border-box;}",
      ".fs01-root *{box-sizing:border-box;}",
      ".fs01-head{display:flex;flex-wrap:wrap;justify-content:space-between;align-items:flex-start;gap:12px;border-bottom:1px solid #E5E2DC;padding-bottom:12px;margin-bottom:14px;}",
      ".fs01-title{font-family:Georgia,'Times New Roman',serif;font-size:20px;font-weight:700;margin:0 0 4px 0;color:#1A1917;}",
      ".fs01-sub{font-size:12px;color:#524F49;margin:0;}",
      ".fs01-actions{display:flex;flex-wrap:wrap;gap:8px;align-items:center;}",
      ".fs01-btn{appearance:none;border:1px solid #CFCBC2;background:#FFFFFF;color:#1A1917;border-radius:4px;padding:7px 12px;font-size:12px;font-weight:600;cursor:pointer;}",
      ".fs01-btn:hover{background:#F3F1EC;}",
      ".fs01-btn-primary{background:#1F3A52;color:#FFFFFF;border-color:#1F3A52;}",
      ".fs01-btn-primary:hover{background:#162B3D;}",
      ".fs01-sec-nav{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:14px;border-bottom:1px solid #ECE9E2;padding-bottom:10px;}",
      ".fs01-sec-tab{border:1px solid #DDD8CE;background:#FFFFFF;color:#3B3935;border-radius:4px;padding:5px 10px;font-size:12px;font-weight:600;cursor:pointer;}",
      ".fs01-sec-tab-active{background:#1F3A52;color:#FFFFFF;border-color:#1F3A52;}",
      ".fs01-layout{display:grid;grid-template-columns:minmax(0,2.15fr) minmax(260px,1fr);gap:16px;align-items:start;}",
      "@media(max-width:980px){.fs01-layout{grid-template-columns:1fr;}}",
      ".fs01-doc-area{background:#FFFFFF;border:1px solid #E5E2DC;border-radius:6px;padding:18px;min-height:420px;}",
      ".fs01-side{background:#FFFFFF;border:1px solid #E5E2DC;border-radius:6px;padding:14px;}",
      ".fs01-kicker{font-size:11px;text-transform:uppercase;letter-spacing:0.06em;color:#5C5954;font-weight:700;margin:0 0 10px 0;}",
      ".fs01-field-box{border:1px solid #ECE9E2;background:#FDFCFA;border-radius:5px;padding:12px 14px;margin-bottom:10px;font-family:Georgia,'Times New Roman',serif;font-size:14px;line-height:1.6;color:#23211E;}",
      ".fs01-field-conflict{border:2px solid #9B2C2C;background:#FDF2F2;}",
      ".fs01-badge{display:inline-block;padding:2px 7px;border-radius:3px;font-size:11px;font-weight:700;border:1px solid transparent;}",
      ".fs01-badge-ok{background:#ECF3EC;color:#1F4D2A;border-color:#C5DEC8;}",
      ".fs01-badge-bad{background:#F9ECEC;color:#7A2424;border-color:#E5C3C3;}",
      ".fs01-badge-warn{background:#FDF4E3;color:#6E470A;border-color:#E6CE9C;}",
      ".fs01-badge-muted{background:#F2F0EA;color:#4D4A44;border-color:#DDD8CE;}",
      ".fs01-mono{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:11px;}",
      ".fs01-notice{margin-bottom:12px;padding:8px 12px;border-radius:4px;background:#F3EFE6;border:1px solid #DFD5BE;color:#4F3F1B;font-size:12px;}",
      ".fs01-table{width:100%;border-collapse:collapse;font-size:12px;margin-top:6px;}",
      ".fs01-table th,.fs01-table td{border:1px solid #E5E2DC;padding:6px 8px;text-align:left;vertical-align:top;}",
      ".fs01-table th{background:#FAF9F6;color:#4D4A44;font-weight:700;}",
      ".fs01-branch-card{border:1px solid #E5E2DC;background:#FAF9F6;border-radius:5px;padding:8px 10px;margin-bottom:8px;font-size:12px;}",
      ".fs01-branch-conflict{border-color:#9B2C2C;background:#FDF2F2;}",
      ".fs01-branch-rejected{border-style:dashed;border-color:#B8B3A8;background:#F7F5F0;color:#5C5954;}",
      ".fs01-input{width:100%;border:1px solid #D5D1C8;border-radius:4px;padding:6px 8px;font-size:12px;color:#1A1917;background:#FFFFFF;margin-bottom:6px;}"
    ].join("\n");
    document.head.appendChild(style);
  }

  function renderBranchDagSvg(doc) {
    var branches = doc.branches || [];
    var conflicts = getActiveConflicts(doc);
    var hasConflict = conflicts.length > 0;
    var brA = branches.find(function (b) { return b.id === "branch/coauthor-A" || b.id === "br-coauthor-a"; }) || conflicts[0] || branches[1];
    var brB = branches.find(function (b) { return b.id === "branch/coauthor-B" || b.id === "br-coauthor-b"; }) || branches[2];
    var brRej = branches.find(function (b) { return b.status === "rejected" || b.status === "discarded"; });
    var aStroke = brA && brA.status === "conflict" ? "#9B2C2C" : "#24532D";
    var bStroke = brB && brB.status === "conflict" ? "#9B2C2C" : ((brB && (brB.status === "discarded" || brB.status === "rejected")) ? "#78736A" : "#24532D");
    var mergeLabel = hasConflict ? "Ожидает разрешения" : ("Слияние " + doc.version);

    return [
      "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100%\" viewBox=\"0 0 360 190\" role=\"img\" aria-label=\"Граф веток и слияний S-01 (B-10)\" data-b10-dag=\"1\">",
      "<rect x=\"1\" y=\"1\" width=\"358\" height=\"188\" rx=\"5\" fill=\"#FAF9F6\" stroke=\"#E5E2DC\" />",
      "<text x=\"12\" y=\"20\" font-size=\"11\" font-weight=\"700\" fill=\"#4D4A44\">Граф веток, слияний и конфликтов (B-10)</text>",
      "<line x1=\"34\" y1=\"56\" x2=\"104\" y2=\"56\" stroke=\"#1F3A52\" stroke-width=\"2\" />",
      "<line x1=\"104\" y1=\"56\" x2=\"184\" y2=\"44\" stroke=\"" + aStroke + "\" stroke-width=\"2\" />",
      "<line x1=\"104\" y1=\"56\" x2=\"184\" y2=\"92\" stroke=\"" + bStroke + "\" stroke-width=\"2\" />",
      "<line x1=\"184\" y1=\"44\" x2=\"282\" y2=\"68\" stroke=\"" + (hasConflict ? "#9B2C2C" : "#24532D") + "\" stroke-width=\"2\" " + (hasConflict ? "stroke-dasharray=\"4,3\"" : "") + " />",
      "<line x1=\"184\" y1=\"92\" x2=\"282\" y2=\"68\" stroke=\"" + (hasConflict ? "#9B2C2C" : "#24532D") + "\" stroke-width=\"2\" " + (hasConflict ? "stroke-dasharray=\"4,3\"" : "") + " />",
      "<line x1=\"34\" y1=\"56\" x2=\"130\" y2=\"144\" stroke=\"#78736A\" stroke-width=\"1.5\" stroke-dasharray=\"4,3\" />",
      "<circle cx=\"34\" cy=\"56\" r=\"7\" fill=\"#1F3A52\" /><text x=\"24\" y=\"76\" font-size=\"10\" fill=\"#1A1917\">v1.0</text>",
      "<circle cx=\"104\" cy=\"56\" r=\"7\" fill=\"#1F3A52\" /><text x=\"92\" y=\"76\" font-size=\"10\" fill=\"#1A1917\">v1.1</text>",
      "<circle cx=\"184\" cy=\"44\" r=\"7\" fill=\"" + aStroke + "\" /><text x=\"152\" y=\"34\" font-size=\"10\" fill=\"" + aStroke + "\">coauthor-A</text>",
      "<circle cx=\"184\" cy=\"92\" r=\"7\" fill=\"" + bStroke + "\" /><text x=\"152\" y=\"111\" font-size=\"10\" fill=\"" + bStroke + "\">coauthor-B</text>",
      "<circle cx=\"282\" cy=\"68\" r=\"8\" fill=\"" + (hasConflict ? "#FDF2F2" : "#24532D") + "\" stroke=\"" + (hasConflict ? "#9B2C2C" : "#24532D") + "\" stroke-width=\"2\" />",
      "<text x=\"242\" y=\"92\" font-size=\"10\" font-weight=\"700\" fill=\"" + (hasConflict ? "#7A2424" : "#1F4D2A") + "\">" + escapeHtml(mergeLabel) + "</text>",
      (brRej
        ? "<circle cx=\"130\" cy=\"144\" r=\"6\" fill=\"#F7F5F0\" stroke=\"#78736A\" stroke-width=\"1.5\" /><text x=\"144\" y=\"148\" font-size=\"10\" fill=\"#5C5954\">" + escapeHtml(brRej.id) + " (отклонена)</text>"
        : ""),
      "</svg>"
    ].join("");
  }

  function renderActiveSectionHtml(doc) {
    var sec = uiState.active_section;
    var conflicts = getActiveConflicts(doc);
    var conflictFieldSet = {};
    conflicts.forEach(function (c) { getBranchConflictFields(c).forEach(function (f) { conflictFieldSet[f] = true; }); });

    if (sec === "preparation") {
      var recalls = doc.preparation.recall_history.length === 0
        ? "<div class=\"fs01-sub\">Отзывов документа пока не было.</div>"
        : doc.preparation.recall_history.map(function (r) {
            return "<div class=\"fs01-branch-card\"><strong>" + escapeHtml(r.from_version + " → " + r.to_version) + "</strong> · " + escapeHtml(r.actor_token) + " · Причина: " + escapeHtml(r.reason) + "</div>";
          }).join("");
      return (
        "<div class=\"fs01-kicker\">Раздел 1 · Подготовка (ТЗ №37 §7, S01-T1/T2)</div>" +
        "<table class=\"fs01-table\"><tbody>" +
        "<tr><th>ID документа</th><td class=\"fs01-mono\">" + escapeHtml(doc.doc_id) + "</td></tr>" +
        "<tr><th>Версия и статус</th><td><strong>" + escapeHtml(doc.version) + "</strong> · " + escapeHtml(doc.status) + "</td></tr>" +
        "<tr><th>Вид документа</th><td>" + escapeHtml(doc.preparation.doc_kind) + "</td></tr>" +
        "<tr><th>Автор (токен 152-ФЗ)</th><td class=\"fs01-mono\">" + escapeHtml(doc.preparation.author_token) + "</td></tr>" +
        "<tr><th>Подпись человеком (МЧД 003)</th><td>" + (doc.signed_by_human_mchd ? "<span class=\"fs01-badge fs01-badge-ok\">Подписано (" + escapeHtml(doc.mchd_id) + ")</span>" : "<span class=\"fs01-badge fs01-badge-warn\">Не подписан</span>") + "</td></tr>" +
        "<tr><th>Регистрация S-01</th><td>" + (doc.registered ? "<span class=\"fs01-badge fs01-badge-ok\">" + escapeHtml(doc.registration_number) + "</span>" : "<span class=\"fs01-badge fs01-badge-muted\">Не зарегистрирован</span>") + "</td></tr>" +
        "</tbody></table>" +
        "<div style=\"margin-top:12px;\"><div class=\"fs01-kicker\">История отзывов</div>" + recalls + "</div>"
      );
    }

    if (sec === "recipients") {
      var rRows = doc.recipients.map(function (r) {
        return "<tr><td class=\"fs01-mono\">" + escapeHtml(r.actor_token) + "</td><td>" + escapeHtml(r.role) + "</td><td>" + escapeHtml(r.channel) + "</td></tr>";
      }).join("");
      return (
        "<div class=\"fs01-kicker\">Раздел 2 · Адресаты и ACL (ТЗ №37 §7, S01-T4)</div>" +
        "<p class=\"fs01-sub\" style=\"margin-bottom:8px;\">ПДн токенизированы (152-ФЗ). Пользователь без доверенности получает 0 результатов в поиске и HTTP 404 по прямому ID.</p>" +
        "<table class=\"fs01-table\"><thead><tr><th>Токен субъекта</th><th>Роль</th><th>Канал</th></tr></thead><tbody>" + rRows + "</tbody></table>"
      );
    }

    if (sec === "info_systems") {
      var sRows = doc.info_systems.map(function (s) {
        return "<tr><td class=\"fs01-mono\">" + escapeHtml(s.system_code) + "</td><td>" + escapeHtml(s.sync_status) + "</td><td class=\"fs01-mono\">" + escapeHtml(s.mode) + "</td></tr>";
      }).join("");
      var flagHist = doc.agent_flag_history.map(function (h) {
        return "<tr><td class=\"fs01-mono\">" + escapeHtml(h.ts) + "</td><td class=\"fs01-mono\">" + escapeHtml(h.actor_token) + "</td><td>" + escapeHtml(String(h.to)) + "</td><td>" + escapeHtml(h.reason) + "</td></tr>";
      }).join("");
      return (
        "<div class=\"fs01-kicker\">Раздел 3 · Информационные системы и флаг «Обработка агентами» (S01-T6)</div>" +
        "<div class=\"fs01-branch-card\" style=\"display:flex;justify-content:space-between;align-items:center;gap:8px;\">" +
        "<div><strong>Обработка агентами (agent_processing_allowed):</strong> " +
        (doc.agent_processing_allowed
          ? "<span class=\"fs01-badge fs01-badge-ok\">Разрешена (true)</span>"
          : "<span class=\"fs01-badge fs01-badge-bad\">Запрещена (false — агент получает 403)</span>") +
        "</div>" +
        "<button type=\"button\" class=\"fs01-btn\" data-action=\"toggle-agent-flag\">Переключить флаг</button>" +
        "</div>" +
        "<table class=\"fs01-table\"><thead><tr><th>Система</th><th>Статус</th><th>Режим</th></tr></thead><tbody>" + sRows + "</tbody></table>" +
        "<div class=\"fs01-kicker\" style=\"margin-top:12px;\">История переключений флага</div>" +
        "<table class=\"fs01-table\"><thead><tr><th>Время</th><th>Актор</th><th>Значение</th><th>Причина</th></tr></thead><tbody>" + flagHist + "</tbody></table>"
      );
    }

    if (sec === "attachments") {
      var aRows = doc.attachments.map(function (a) {
        return "<tr><td>" + escapeHtml(a.name) + "</td><td>" + escapeHtml(String(a.size_kb)) + " КБ</td><td class=\"fs01-mono\">" + escapeHtml(a.sha256) + "</td></tr>";
      }).join("");
      return (
        "<div class=\"fs01-kicker\">Раздел 5 · Вложения (ТЗ №37 §7, неизменяемость после подписи S01-T1)</div>" +
        "<table class=\"fs01-table\"><thead><tr><th>Файл</th><th>Размер</th><th>SHA-256</th></tr></thead><tbody>" + aRows + "</tbody></table>"
      );
    }

    if (sec === "relations") {
      var relRows = doc.relations.map(function (rl) {
        return "<tr><td class=\"fs01-mono\">" + escapeHtml(rl.rel_type) + "</td><td class=\"fs01-mono\">" + escapeHtml(rl.target_doc_id) + "</td><td>" + escapeHtml(rl.label) + "</td></tr>";
      }).join("");
      return (
        "<div class=\"fs01-kicker\">Раздел 6 · Взаимосвязь документов (ТЗ №37 §7, S01-T1/T5)</div>" +
        "<table class=\"fs01-table\"><thead><tr><th>Тип связи</th><th>Связанный документ</th><th>Пояснение</th></tr></thead><tbody>" + relRows + "</tbody></table>"
      );
    }

    // Default: Section 4 — Содержание (document body >= 60-70% area, with B-10 field conflict highlight)
    var fieldKeys = Object.keys(doc.content.fields);
    var fieldsHtml = fieldKeys.map(function (fk) {
      var isConf = Boolean(conflictFieldSet[fk]);
      return (
        "<div class=\"fs01-field-box" + (isConf ? " fs01-field-conflict" : "") + "\" data-field-key=\"" + escapeHtml(fk) + "\"" + (isConf ? " data-conflict-highlight=\"1\"" : "") + ">" +
        "<div style=\"display:flex;justify-content:space-between;align-items:center;margin-bottom:6px;font-family:sans-serif;\">" +
        "<span class=\"fs01-mono\">" + escapeHtml(fk) + "</span>" +
        (isConf ? "<span class=\"fs01-badge fs01-badge-bad\">КОНФЛИКТ СОАВТОРОВ (B-10)</span>" : "<span class=\"fs01-badge fs01-badge-ok\">Согласовано</span>") +
        "</div>" +
        "<div>" + escapeHtml(doc.content.fields[fk]) + "</div>" +
        "</div>"
      );
    }).join("");

    return (
      "<div class=\"fs01-kicker\">Раздел 4 · Содержание документа (ТЗ №37 §7)</div>" +
      "<h3 class=\"fs01-title\" style=\"font-size:18px;margin-bottom:10px;\">" + escapeHtml(doc.content.title) + "</h3>" +
      fieldsHtml
    );
  }

  function renderSidePanelHtml(doc) {
    if (uiState.side_tab === "route") {
      var routeRows = doc.route.map(function (r) {
        return (
          "<div class=\"fs01-branch-card\">" +
          "<div><strong>Шаг " + escapeHtml(String(r.step)) + " · " + escapeHtml(r.stage) + "</strong></div>" +
          "<div class=\"fs01-sub\"><span class=\"fs01-mono\">" + escapeHtml(r.actor_token) + "</span> · статус: <strong>" + escapeHtml(r.status) + "</strong></div>" +
          "<div class=\"fs01-sub\">" + escapeHtml(r.resolution) + "</div>" +
          "</div>"
        );
      }).join("");
      var logRows = doc.read_log.map(function (l) {
        return "<tr><td class=\"fs01-mono\">" + escapeHtml(l.actor_token) + "</td><td>" + escapeHtml(l.role) + "</td><td class=\"fs01-mono\">" + escapeHtml(l.version) + "</td></tr>";
      }).join("");
      return (
        "<div class=\"fs01-kicker\">Маршрут и резолюции (63-ФЗ / МЧД 003)</div>" +
        routeRows +
        "<div class=\"fs01-actions\" style=\"margin:8px 0 12px 0;\">" +
        "<button type=\"button\" class=\"fs01-btn\" data-action=\"sign-human\">Подписать (МЧД 003)</button>" +
        "<button type=\"button\" class=\"fs01-btn\" data-action=\"register-doc\">Зарегистрировать</button>" +
        "</div>" +
        "<div class=\"fs01-kicker\">Журнал чтений (S01-T6)</div>" +
        "<table class=\"fs01-table\"><thead><tr><th>Участник</th><th>Роль</th><th>Версия</th></tr></thead><tbody>" + logRows + "</tbody></table>"
      );
    }

    if (uiState.side_tab === "recall") {
      return (
        "<div class=\"fs01-kicker\">Отзыв и новая версия (S01-T1)</div>" +
        "<p class=\"fs01-sub\" style=\"margin-bottom:8px;\">Прямая правка подписанного документа запрещена (HTTP 409). Укажите обязательную причину отзыва:</p>" +
        "<input class=\"fs01-input\" data-recall-input=\"1\" placeholder=\"Причина отзыва документа...\" value=\"" + escapeHtml(uiState.recall_reason) + "\" />" +
        "<button type=\"button\" class=\"fs01-btn\" data-action=\"submit-recall\">Подтвердить отзыв</button>"
      );
    }

    // Default side tab: branches & field conflict (B-10)
    var branchCards = (doc.branches || []).map(function (b) {
      var isDiscarded = (b.status === "rejected" || b.status === "discarded");
      var cls = "fs01-branch-card" + (b.status === "conflict" ? " fs01-branch-conflict" : (isDiscarded ? " fs01-branch-rejected" : ""));
      var cFields = getBranchConflictFields(b);
      var statusBadge = b.status === "conflict"
        ? "<span class=\"fs01-badge fs01-badge-bad\">конфликт: " + escapeHtml(cFields.join(", ")) + "</span>"
        : (isDiscarded
            ? "<span class=\"fs01-badge fs01-badge-muted\">" + (b.status === "discarded" ? "отброшена" : "отклонена") + "</span>"
            : "<span class=\"fs01-badge fs01-badge-ok\">" + escapeHtml(b.status) + "</span>");
      var actionBtns = b.status === "conflict"
        ? (
            "<div class=\"fs01-actions\" style=\"margin-top:6px;\">" +
            "<button type=\"button\" class=\"fs01-btn\" data-action=\"resolve-branch\" data-branch-id=\"" + escapeHtml(b.id) + "\">Принять ветку</button>" +
            "<button type=\"button\" class=\"fs01-btn\" data-action=\"discard-branch\" data-branch-id=\"" + escapeHtml(b.id) + "\">Отбросить (редактор)</button>" +
            "</div>"
          )
        : "";
      return (
        "<div class=\"" + cls + "\" data-branch-status=\"" + escapeHtml(b.status) + "\">" +
        "<div style=\"display:flex;justify-content:space-between;align-items:center;gap:6px;\"><strong class=\"fs01-mono\">" + escapeHtml(b.label) + "</strong>" + statusBadge + "</div>" +
        "<div class=\"fs01-sub\">Автор: <span class=\"fs01-mono\">" + escapeHtml(b.author_token) + "</span></div>" +
        (b.proposed_value ? "<div style=\"margin-top:4px;\">«" + escapeHtml(b.proposed_value) + "»</div>" : "") +
        (b.reject_reason ? "<div class=\"fs01-sub\" style=\"margin-top:4px;\">" + escapeHtml(b.reject_reason) + "</div>" : "") +
        actionBtns +
        "</div>"
      );
    }).join("");

    return (
      "<div class=\"fs01-kicker\">Ветки, слияния и конфликты (ответ на B-10)</div>" +
      renderBranchDagSvg(doc) +
      "<div style=\"margin-top:10px;\">" + branchCards + "</div>"
    );
  }

  function renderPanelHtml() {
    var doc = uiState.doc;
    var secTabs = SIX_SECTIONS.map(function (s) {
      var act = s.id === uiState.active_section ? " fs01-sec-tab-active" : "";
      return "<button type=\"button\" class=\"fs01-sec-tab" + act + "\" data-action=\"set-section\" data-section=\"" + escapeHtml(s.id) + "\">" + escapeHtml(s.num + ". " + s.title) + "</button>";
    }).join("");

    var conflictsCount = getActiveConflicts(doc).length;

    return (
      "<section class=\"fs01-root\" id=\"frontier-s01-card-preview\" data-release=\"dev/v0.1.0\" data-header-buttons=\"0\" data-doc-area-ratio=\"0.68\">" +
      "<header class=\"fs01-head\">" +
      "<div>" +
      "<h2 class=\"fs01-title\">Карточка документа S-01 · " + escapeHtml(doc.doc_id) + " (" + escapeHtml(doc.version) + ")</h2>" +
      "<p class=\"fs01-sub\">Изолированный прототип (ТЗ №37 §7, B-10) · Calm UI 4±1 (ADR-003) · 63-ФЗ / 152-ФЗ · ПДн токенизированы</p>" +
      "</div>" +
      "<div class=\"fs01-actions\">" +
      "<button type=\"button\" class=\"fs01-btn fs01-btn-primary\" data-primary-action=\"1\" data-action=\"set-side-tab\" data-side-tab=\"branches\">Ветки и конфликт (" + escapeHtml(String(conflictsCount)) + ")</button>" +
      "<button type=\"button\" class=\"fs01-btn\" data-primary-action=\"1\" data-action=\"set-side-tab\" data-side-tab=\"route\">Маршрут и журнал</button>" +
      "<button type=\"button\" class=\"fs01-btn\" data-primary-action=\"1\" data-action=\"set-side-tab\" data-side-tab=\"recall\">Отозвать / Новая версия</button>" +
      "</div>" +
      "</header>" +
      (uiState.status_notice ? "<div class=\"fs01-notice\">" + escapeHtml(uiState.status_notice) + "</div>" : "") +
      "<nav class=\"fs01-sec-nav\" aria-label=\"6 разделов карточки S-01\">" + secTabs + "</nav>" +
      "<div class=\"fs01-layout\">" +
      "<article class=\"fs01-doc-area\" data-document-area=\"1\">" + renderActiveSectionHtml(doc) + "</article>" +
      "<aside class=\"fs01-side\">" + renderSidePanelHtml(doc) + "</aside>" +
      "</div>" +
      "</section>"
    );
  }

  function mount(containerEl) {
    if (typeof document === "undefined") return null;
    injectStyles();
    var host = containerEl || document.getElementById("frontier-s01-card-host");
    if (!host) {
      host = document.createElement("div");
      host.id = "frontier-s01-card-host";
      (document.querySelector("main") || document.body).appendChild(host);
    }

    function render() {
      host.innerHTML = renderPanelHtml();
    }

    host.addEventListener("click", function (ev) {
      var target = ev.target && ev.target.closest ? ev.target.closest("[data-action]") : null;
      if (!target) return;
      var action = target.getAttribute("data-action");
      if (action === "set-section") {
        uiState.active_section = target.getAttribute("data-section") || "content";
        render();
      } else if (action === "set-side-tab") {
        uiState.side_tab = target.getAttribute("data-side-tab") || "branches";
        render();
      } else if (action === "resolve-branch") {
        resolveBranchConflict(target.getAttribute("data-branch-id"));
        render();
      } else if (action === "discard-branch") {
        discardBranch(target.getAttribute("data-branch-id"));
        render();
      } else if (action === "toggle-agent-flag") {
        toggleAgentProcessing();
        render();
      } else if (action === "sign-human") {
        signByHumanMchd();
        render();
      } else if (action === "register-doc") {
        attemptRegister("agent:registrar_01");
        render();
      } else if (action === "submit-recall") {
        var inp = host.querySelector("[data-recall-input='1']");
        uiState.recall_reason = inp ? inp.value : "";
        recallAndCreateNewVersion(uiState.recall_reason);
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

  var S01_ENDPOINTS = {
    "S01-EP-01": { method: "GET", path: "/api/s01/documents" },
    "S01-EP-02": { method: "GET", path: "/api/s01/documents/:doc_id" },
    "S01-EP-03": { method: "PATCH", path: "/api/s01/documents/:doc_id/body" },
    "S01-EP-04": { method: "POST", path: "/api/s01/documents/:doc_id/attachments" },
    "S01-EP-05": { method: "POST", path: "/api/s01/documents/:doc_id/revoke" },
    "S01-EP-06": { method: "POST", path: "/api/s01/documents/:doc_id/register" },
    "S01-EP-07": { method: "POST", path: "/api/s01/documents/:doc_id/branches/:branch_id/resolve" },
    "S01-EP-08": { method: "POST", path: "/api/s01/documents/:doc_id/branches/:branch_id/discard" },
    "S01-EP-09": { method: "DELETE", path: "/api/s01/documents/:doc_id" },
    "S01-EP-10": { method: "POST", path: "/api/s01/documents/:doc_id/restore" },
    "S01-EP-11": { method: "PATCH", path: "/api/s01/documents/:doc_id/agent-processing" }
  };

  var S01_COMPANION_ENDPOINTS = [
    { method: "GET", path: "/api/s01/documents/:doc_id/agent-text" },
    { method: "GET", path: "/api/s01/documents/:doc_id/read-log" }
  ];

  var S01_ERROR_CODES = {
    SIGNED_DOCUMENT_IMMUTABLE: 409,
    REVOKE_REASON_REQUIRED: 422,
    REGISTRATION_REQUIRES_HUMAN_SIGNATURE: 422,
    ONLY_EDITOR_CAN_DISCARD_BRANCH: 403,
    DOCUMENT_NOT_FOUND: 404,
    PHYSICAL_DELETE_FORBIDDEN: 405,
    AGENT_PROCESSING_FORBIDDEN: 403,
    IDEMPOTENCY_PAYLOAD_MISMATCH: 409,
    IDEMPOTENCY_SCOPE_MISMATCH: 409,
    VERSION_CONFLICT: 409,
    COMMAND_IN_FLIGHT: 409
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

  function hydrateFromApiResponse(rawPayload) {
    var env = parseApiEnvelope(rawPayload);
    if (!env.ok || !env.data || typeof env.data !== "object") {
      if (env.error) uiState.last_error_code = env.error.code;
      return env;
    }
    var d = env.data;
    if (d.doc_id) uiState.doc.doc_id = d.doc_id;
    if (d.version !== undefined) uiState.doc.version = d.version;
    if (d.status) uiState.doc.status = d.status;
    if (d.signed_by_human_mchd_003 !== undefined) {
      uiState.doc.signed_by_human_mchd_003 = Boolean(d.signed_by_human_mchd_003);
      uiState.doc.signed_by_human_mchd = Boolean(d.signed_by_human_mchd_003);
    }
    if (d.agent_processing_allowed !== undefined) uiState.doc.agent_processing_allowed = Boolean(d.agent_processing_allowed);
    if (d.metadata_visible !== undefined) uiState.doc.metadata_visible = Boolean(d.metadata_visible);
    if (d.route_visible !== undefined) uiState.doc.route_visible = Boolean(d.route_visible);
    if (d.content_visible !== undefined) uiState.doc.content_visible = Boolean(d.content_visible);
    if (d.content_redacted_reason !== undefined) uiState.doc.content_redacted_reason = d.content_redacted_reason;
    if (d.registration_number !== undefined) uiState.doc.registration_number = d.registration_number;
    if (d.sections_tz37_s7 || d.branch_graph_b10) {
      loadAcceptanceContract({ ui_card_fixture: d });
    }
    return env;
  }

  global.FrontierS01DocumentCardPreview = {
    version: "1.0.2-r2",
    httpApiContractVersion: HTTP_API_CONTRACT_VERSION,
    endpoints: S01_ENDPOINTS,
    companionEndpoints: S01_COMPANION_ENDPOINTS,
    errorCodes: S01_ERROR_CODES,
    buildRequestHeaders: buildRequestHeaders,
    parseApiEnvelope: parseApiEnvelope,
    hydrateFromApiResponse: hydrateFromApiResponse,
    target_release: "dev/v0.1.0",
    sections: SIX_SECTIONS,
    escapeHtml: escapeHtml,
    loadAcceptanceContract: loadAcceptanceContract,
    attemptDirectEdit: attemptDirectEdit,
    recallAndCreateNewVersion: recallAndCreateNewVersion,
    signByHumanMchd: signByHumanMchd,
    attemptRegister: attemptRegister,
    resolveBranchConflict: resolveBranchConflict,
    discardBranch: discardBranch,
    toggleAgentProcessing: toggleAgentProcessing,
    attemptAgentReadText: attemptAgentReadText,
    recordView: recordView,
    renderPanelHtml: renderPanelHtml,
    getState: function () { return uiState; },
    resetForTest: function (patch) {
      uiState.doc = createDefaultDocument();
      uiState.current_actor_token = "actor:editor_01";
      uiState.current_actor_role = "editor";
      uiState.active_section = "content";
      uiState.side_tab = "branches";
      uiState.recall_reason = "";
      uiState.status_notice = "";
      uiState.last_error_code = null;
      Object.assign(uiState, patch || {});
      return uiState;
    },
    mount: mount
  };
})(typeof window !== "undefined" ? window : globalThis);
