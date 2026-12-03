/* FrontierDoc v66.0.0 — мост к скомпилированному Gleam-бандлу (Волна 2, аудит №466–№469).
 *
 * Назначение: заменить рукописную `verifyGleamFrontiers` в index.html вызовами
 * СКОМПИЛИРОВАННЫХ функций из priv/ui/offline_rules.js
 * (window.__frontierOfflineRules.verifyModule / verify / verifyMatrix).
 *
 * Почему так: в бандле `doc_graph_frontier` реализует только
 * `verify_parent_exists_and_approved`, а рукописная функция была КОМПОЗИТОМ из
 * многих фронтиров (CURSUS-DIPLOMA, NIST-RBAC, UIC-406, COTIF, AI-SEC, DLP…).
 * Поэтому замена — это диспетчер по списку модулей, а не один вызов графа.
 *
 * Адаптер НЕ содержит ожидаемых кодов: он только маршрутизирует документ в
 * скомпилированные предикаты и нормализует результат в легаси-формат
 * `{regulation_code, clause, description}`. Ожидаемые векторы для
 * `E_doc_graph_parity` берутся из независимого oracle (скрипт Claude) —
 * иначе получилась бы круговая проверка «бандл против самого себя».
 *
 * 0 внешних зависимостей, 0 innerHTML, 0 alert; Clean-Room MIT.
 */
(function (root) {
  "use strict";

  var MODULES = [
    "doc_graph_frontier",
    "dispatch_frontier",
    "dlp_clearance_frontier",
    "lifecycle_frontier",
    "legal_hold_frontier",
    "eidas_signature_frontier",
    "semantic_clause_frontier",
    "opaque_permit_frontier",
    "contract_slop_frontier",
    "easd_workflow_frontier",
    "edms_ux_redline_hierarchy_frontier",
    "structured_authoring_frontier",
    "admin_feature_governance_frontier"
  ];

  /* Резолвер родителя: index.html (или тест) может подключить поиск
   * документа по id, чтобы мост знал сумму/тип/факт рассылки родителя. */
  var parentResolver = null;

  function setParentResolver(fn) {
    parentResolver = typeof fn === "function" ? fn : null;
  }

  function parentOf(doc) {
    if (!doc) return null;
    if (doc.parent && typeof doc.parent === "object") return doc.parent;
    var id = parentIdOf(doc);
    if (!id) return null;
    if (parentResolver) {
      try {
        var found = parentResolver(id);
        if (found && typeof found === "object") return found;
      } catch (err) {
        /* fail-safe: отсутствие резолвера не должно ронять проверку */
      }
    }
    return null;
  }

  /* null и undefined — это «родителя нет», а не строка "null". */
  function parentIdOf(doc) {
    if (!doc) return undefined;
    var id = doc.parent_doc_id;
    if (id === null || id === undefined || id === "") return undefined;
    return String(id);
  }

  function numberOrUndefined(primary, fallback) {
    if (primary !== undefined && primary !== null && primary !== "") return Number(primary);
    if (fallback !== undefined && fallback !== null && fallback !== "") return Number(fallback);
    return undefined;
  }

  function engine() {
    return root && root.__frontierOfflineRules ? root.__frontierOfflineRules : null;
  }

  /* Документ UI → payload модулей. Поля передаются «как есть»: каждый
   * скомпилированный модуль сам решает, что ему нужно (он читает только
   * известные ключи и игнорирует остальные). */
  function toPayload(doc, roleObj, actorKind, targetUnits) {
    doc = doc || {};
    roleObj = roleObj || {};
    var payload = {
      doc_id: String(doc.doc_id || ""),
      title: String(doc.title || ""),
      body_text: String(doc.body_text || ""),
      amount_sesterces: Number(doc.amount_sesterces || 0),
      actor_kind: String(actorKind || "human"),
      classification: String(doc.classification || "internal_use"),
      parent_doc_id: parentIdOf(doc),
      child_amount: numberOrUndefined(doc.amount_sesterces, 0),
      child_type: (doc.payload && doc.payload.type) || doc.child_type,
      existing_children_total: numberOrUndefined(doc.existing_children_total, 0),
      target_units: Array.isArray(targetUnits) ? targetUnits.slice() : [],
      role_id: String(roleObj.role_id || roleObj.id || ""),
      role_limit_sesterces: Number(roleObj.limit_sesterces || 0),
      /* Вариант (A) по №512/№513: движок читает role_limit_rub, а мост клал
       * только role_limit_sesterces — лимит роли был объявлен, но не применялся
       * (движок молча брал дефолт 1 000 000). Передаём оба ключа. */
      role_limit_rub: Number(roleObj.limit_sesterces || 0),
      clearance: Number(roleObj.clearance || 0),
      is_hq: Boolean(roleObj.is_hq),
      evectio_valid: doc.evectio_valid !== false,
      /* Потолок авто-подписи ИИ-агента. Раньше ключ нигде не выставлялся,
       * поэтому fallback ниже читал Number(undefined) -> NaN, isFinite(NaN)
       * ложно, и потолок молча не проверялся (дефект P5e, №510). */
      policy_agent_auto_sign_limit: policyAgentCap(doc)
    };
    /* Контекст родителя передаём ТОЛЬКО когда родитель реально указан:
     * иначе оболочка doc_graph_frontier включит проверку существования и
     * заблокирует любой документ без родителя (дефект v66.0.0). */
    var pid = parentIdOf(doc);
    if (pid !== undefined) {
      var parent = parentOf(doc) || {};
      var broadcasted = doc.parent_is_broadcasted !== undefined
        ? doc.parent_is_broadcasted
        : parent.status === "broadcasted" || parent.broadcasted === true;
      payload.parent_is_broadcasted = Boolean(broadcasted);
      payload.parent_required = Boolean(doc.parent_required);
      if (doc.parent_amount !== undefined) payload.parent_amount = Number(doc.parent_amount);
      else if (parent.amount_sesterces !== undefined) payload.parent_amount = Number(parent.amount_sesterces);
      if (doc.parent_type !== undefined) payload.parent_type = doc.parent_type;
      else if (parent.payload && parent.payload.type) payload.parent_type = parent.payload.type;
    }

    if (doc.payload && typeof doc.payload === "object") {
      payload.util_pct = doc.payload.util_pct;
      payload.headway_min = doc.payload.headway_min;
      payload.corridor_name = doc.payload.corridor || doc.payload.corridor_name;
      payload.cargo_title = doc.payload.cargo;
      payload.axle_x10 = doc.payload.axle_x10;
      payload.is_rid = doc.payload.is_rid;
      payload.un_code = doc.payload.un_code;
      payload.period = doc.payload.period;
      payload.contract_max = doc.payload.contract_max;
      payload.type = doc.payload.type;
    }
    return payload;
  }

  function normalize(reasons) {
    var out = [];
    (reasons || []).forEach(function (item) {
      if (!item) return;
      if (typeof item === "string") {
        out.push({ regulation_code: item, clause: "", description: item });
        return;
      }
      out.push({
        regulation_code: String(item.code || item.regulation_code || ""),
        clause: String(item.clause || ""),
        description: String(item.message || item.description || "")
      });
    });
    return out;
  }

  /* Прогон по списку модулей. Возвращает {violations, per_module, modules_checked}. */
  /* Системный дефолт лимита авто-подписи агента (config/policy_limits.json,
   * default_agent_auto_sign_limit). Переопределяется документом или глобалом. */
  var AI_AUTO_SIGN_LIMIT_DEFAULT = 100000;
  function policyAgentCap(doc) {
    var raw = (doc && doc.policy_agent_auto_sign_limit) !== undefined
      ? doc.policy_agent_auto_sign_limit
      : (typeof window !== "undefined" && window.FD_POLICY_AGENT_CAP !== undefined
          ? window.FD_POLICY_AGENT_CAP
          : AI_AUTO_SIGN_LIMIT_DEFAULT);
    var n = Number(raw);
    return isFinite(n) && n > 0 ? n : AI_AUTO_SIGN_LIMIT_DEFAULT;
  }

  /* Сумма — деньги, а не «что получилось» (P6a–P6c, Hermes №529).
   * toPayload делает Number(v || 0), поэтому NaN/Infinity раньше молча
   * превращались в 0 и проходили как «чисто». Здесь проверяем СЫРОЕ значение:
   * отсутствие ключа = 0 (документ без денежной оценки), а вот присутствующее
   * нечисловое значение — жёсткий отказ. */
  function hasAmountKey(d) {
    return d && typeof d === "object" && Object.prototype.hasOwnProperty.call(d, "amount_sesterces");
  }

  function finiteAmount(v) {
    if (typeof v === "number") return Number.isFinite(v);
    if (typeof v === "string" && v.trim() !== "") return Number.isFinite(Number(v));
    return false;
  }

  function verifyDocument(doc, roleObj, actorKind, targetUnits, documents) {
    if (Array.isArray(documents) && documents.length) {
      var enriched = withDocumentContext(doc, documents);
      doc = enriched;
    }
    var e = engine();
    if (!e || typeof e.verifyModule !== "function") {
      return { violations: [{ regulation_code: "ENGINE-UNAVAILABLE", clause: "Runtime Precondition", description: "Движок правил не загружен — проверка не выполнена" }], per_module: {}, modules_checked: 0, engine: "unavailable" };
    }
    var payload = toPayload(doc, roleObj, actorKind, targetUnits);
    var violations = [];
    var perModule = {};
    var checked = 0;
    var incomplete = false;

    /* P6a–P6c: числовая предусловие для собственной суммы документа… */
    var numericFailure = null;
    if (hasAmountKey(doc) && !finiteAmount(doc.amount_sesterces)) {
      numericFailure = "amount_sesterces документа не является конечным числом";
    }
    /* …и для сумм всех «введённых в оборот» соседей: иначе один битый
     * ребёнок искажает кумулятив родителя (existing_children_total). */
    if (!numericFailure && Array.isArray(documents)) {
      for (var di = 0; di < documents.length; di++) {
        var dn = documents[di];
        if (!dn || typeof dn !== "object") continue;
        if (String(dn.status || "") !== "broadcasted") continue;
        if (String(dn.doc_id) === String(doc && doc.doc_id)) continue;
        if (hasAmountKey(dn) && (!finiteAmount(dn.amount_sesterces) || Number(dn.amount_sesterces) < 0)) {
          numericFailure = "сумма соседнего документа " + dn.doc_id + " не является конечным неотрицательным числом";
          break;
        }
      }
    }
    if (numericFailure) {
      violations.push({
        regulation_code: "ENGINE-INCOMPLETE",
        clause: "Numeric Precondition",
        description: numericFailure
      });
      incomplete = true;
    }

    MODULES.forEach(function (name) {
      /* P5.3m / P5e_PARTIAL_MODULES (Claude №533, Hermes №529): модуль профиля,
       * которого нет в e.modules, раньше пропускался МОЛЧА — и подпись
       * проходила как «чисто». Это такой же fail-open, как падение модуля. */
      if (e.modules && e.modules.indexOf && e.modules.indexOf(name) === -1) {
        perModule[name] = { allowed: false, missing: true };
        incomplete = true;
        return;
      }
      var res;
      try {
        res = e.verifyModule(name, payload);
      } catch (err) {
        perModule[name] = { allowed: false, error: String(err && err.message ? err.message : err) };
        incomplete = true;
        return;
      }
      checked += 1;
      perModule[name] = { allowed: Boolean(res && res.allowed), reason_codes: (res && Array.isArray(res.reason_codes)) ? res.reason_codes : [] };
      if (!res || typeof res.allowed !== "boolean") {
        /* Вердикт не типизирован (null/undefined/{}/строка): это не «чисто»
         * (P5.4b/P5.4d/P5.4e/P5.4f, «Пробник» №505). */
        incomplete = true;
      } else if (res.allowed === false) {
        /* Отказ без причины — всё равно отказ: FRONTIER-UNDECIDED.
         * Тип reason_codes здесь не важен (нет поля / null / []) — иначе
         * строгая проверка на массив переводила отказ в «неполноту»
         * (P5.4a/P5.4c, Claude №533). */
        var rc = normalize(Array.isArray(res.reason_codes) ? res.reason_codes : []);
        if (!rc.length) rc = [{ regulation_code: "FRONTIER-UNDECIDED", clause: "Module Verdict", description: "Модуль " + name + " отказал без причины" }];
        rc.forEach(function (v) { violations.push(v); });
      } else if (!Array.isArray(res.reason_codes)) {
        /* allowed:true без массива кодов — мусорный вердикт, а не разрешение. */
        incomplete = true;
      }
    });

    /* Потолок ИИ-агента (NIST-RBAC-LIMIT) считается полным путём verify(),
     * а не отдельным модулем: переносим только этот код, чтобы не менять
     * результаты графа и не дублировать нарушения. */
    /* Неполная проверка — это не «чисто». Один код на весь случай, а не по
     * строке на каждый модуль: при падении всех 13 модулей выходило 13 копий
     * ENGINE-INCOMPLETE. Флаг, а не push в цикле (правка по сценарию 2f-h). */
    if (checked < MODULES.length) incomplete = true;
    if (incomplete || checked === 0) {
      if (!violations.some(function (v) { return v.regulation_code === "ENGINE-INCOMPLETE" && v.clause === "Coverage"; })) {
        violations.push({
          regulation_code: "ENGINE-INCOMPLETE",
          clause: "Coverage",
          description: checked === 0
            ? "Ни один модуль правил не проверен"
            : "Часть модулей не проверена: " + (MODULES.length - checked) + " из " + MODULES.length
        });
      }
    }

    var capEvaluated = false;
    if (typeof e.verify === "function") {
      try {
        var full = e.verify({
          doc_id: payload.doc_id,
          title: payload.title,
          body_text: payload.body_text,
          amount_sesterces: payload.amount_sesterces,
          role_id: payload.role_id,
          actor_kind: payload.actor_kind,
          classification: payload.classification,
          /* Ключ надо передать явно: e.verify() получает выборку полей, а не
           * весь payload, поэтому одного добавления в toPayload мало. */
          role_limit_rub: payload.role_limit_rub
        });
        var codes = (full && full.reason_codes) || [];
        var hasRbLimit = codes.indexOf("NIST-RBAC-LIMIT") !== -1;
        var already = violations.some(function (v) { return v.regulation_code === "NIST-RBAC-LIMIT"; });
        if (hasRbLimit && !already) {
          violations.push({
            regulation_code: "NIST-RBAC-LIMIT",
            clause: "Sec. 4.2",
            description: "Сумма превышает допустимый потолок для ИИ-агента"
          });
        }
        capEvaluated = true;
      } catch (err) {
        /* Движок упал: потолок не вычислен. Это не «чисто» — см. ниже. */
        capEvaluated = false;
      }
    }

    /* Fallback, если verify() недоступен: системный дефолт лимита авто-подписи
     * агента. Значение приходит из payload.policy_agent_auto_sign_limit, а его
     * выставляет toPayload -> policyAgentCap (до правки P5e ключ был мёртв:
     * Number(undefined) -> NaN -> проверка молча пропускалась).
     *
     * Срабатывает и когда verify() ЕСТЬ, но упал: иначе окно между потолком
     * агента и лимитом роли открыто, и ИИ подписывает 100 001…~499 999. */
    if (payload.actor_kind === "ai_agent") {
      var cap = Number(payload.policy_agent_auto_sign_limit);
      if (isFinite(cap) && cap > 0 && Number(payload.amount_sesterces) > cap &&
          !violations.some(function (v) { return v.regulation_code === "NIST-RBAC-LIMIT"; })) {
        violations.push({
          regulation_code: "NIST-RBAC-LIMIT",
          clause: "Sec. 4.2",
          description: "Сумма превышает допустимый потолок авто-подписи ИИ-агента"
        });
      }
    }

    /* Потолок полномочий не вычислен ни одним способом — это не «чисто»,
     * это «не проверяли». Для человека лимит роли считается ТОЛЬКО полным
     * verify(); если он упал, лимит исчезает молча (проверено: 300 000 при
     * лимите 250 000 даёт пустой список). Для агента fallback выше обычно
     * закрывает случай, но при сумме ниже потолка сигнала всё равно нет —
     * поэтому код ставим отдельно, а не полагаемся на NIST-RBAC-LIMIT. */
    if (!capEvaluated) {
      violations.push({
        regulation_code: "ENGINE-INCOMPLETE",
        clause: "Cap Precondition",
        description: "Потолок полномочий не вычислен: полный verify() недоступен или упал"
      });
    }

    return {
      violations: violations,
      per_module: perModule,
      modules_checked: checked,
      engine: e.engine_version || "unknown"
    };
  }

  /* Совместимость с легаси-вызовом: тот же контракт, что у verifyGleamFrontiers. */
  function verifyGleamFrontiers(roleObj, actorKind, doc, targetUnits, documents) {
    /* Возвращаем массив (контракт легаси-вызова, его парсит ui_path_probe_v66),
     * но вешаем на него метаданные полного вердикта: интерфейсу нужны engine и
     * modules_checked, а гонять проверку дважды на один клик незачем (#510 §7.1). */
    var full = verifyDocument(doc, roleObj, actorKind, targetUnits, documents);
    var list = full.violations;
    if (list && typeof list === "object") {
      list.engine = full.engine;
      list.modules_checked = full.modules_checked;
    }
    return list;
  }

  /* Обогащает документ контекстом из списка документов: родитель (сумма/тип/
   * факт рассылки) и уже израсходованная сумма по детям этого родителя. */
  function withDocumentContext(doc, documents) {
    var pid = parentIdOf(doc);
    if (pid === undefined) return doc;
    var parent = null;
    var spent = 0;
    for (var i = 0; i < documents.length; i++) {
      var d = documents[i];
      if (!d || typeof d !== "object") continue;
      if (String(d.doc_id) === pid) parent = d;
      else if (String(d.parent_doc_id) === pid && String(d.doc_id) !== String(doc.doc_id)) {
        /* Учитываем только документы, введённые в оборот (фикс «Лапласа» №484).
         * Отменённые/черновые не съедают лимит родителя. */
        if (String(d.status || "") !== "broadcasted") continue;
        spent += Number(d.amount_sesterces || 0);
      }
    }
    var out = {};
    for (var k in doc) if (Object.prototype.hasOwnProperty.call(doc, k)) out[k] = doc[k];
    if (parent) {
      out.parent = parent;
      if (out.parent_amount === undefined) out.parent_amount = parent.amount_sesterces;
      if (out.parent_type === undefined) out.parent_type = (parent.payload && parent.payload.type) || parent.type;
      if (out.parent_is_broadcasted === undefined) out.parent_is_broadcasted = parent.status === "broadcasted" || parent.broadcasted === true;
    }
    if (out.existing_children_total === undefined) out.existing_children_total = spent;
    return out;
  }

  /* Рантайм-коды моста — не коды Слоя I. FD_CODES генерируется только из
   * src/frontier_rules/frontiers (Gleam), поэтому коды вида ENGINE-… и
   * FRONTIER-… в него не попадают по построению. Без подписи пользователь
   * видел сырой код без русского пояснения; отказ при этом срабатывал, то
   * есть это дефект отображения, а не fail-open. Список ниже — единственный
   * источник подписей для этих кодов. */
  var RUNTIME_CODES = [
    { code: "ENGINE-UNAVAILABLE", message: "Движок правил не загружен — проверка не выполнена" },
    { code: "ENGINE-INCOMPLETE", message: "Проверка выполнена не полностью — подпись невозможна" },
    { code: "FRONTIER-UNDECIDED", message: "Модуль правил не дал решения по документу" },
    { code: "NIST-RBAC-LIMIT", message: "Сумма документа превышает предел полномочий роли" },
    { code: "UIC-IRS-30301", message: "Сумма документа не является числом" }
  ];

  var api = {
    version: "66.0.0",
    modules: MODULES.slice(),
    setParentResolver: setParentResolver,
    toPayload: toPayload,
    verifyDocument: verifyDocument,
    verifyGleamFrontiers: verifyGleamFrontiers,
    runtimeCodes: RUNTIME_CODES.map(function (r) { return r.code; }),
    runtimeMessages: function () {
      var m = {};
      RUNTIME_CODES.forEach(function (r) { m[r.code] = r.message; });
      return m;
    }
  };

  if (typeof module !== "undefined" && module.exports) module.exports = api;
  if (root) root.FrontierDocGraphBridge = api;
})(typeof window !== "undefined" ? window : globalThis);