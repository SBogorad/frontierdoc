//// Фронтир 31: Приоритетная защита от реальных финансово-договорных векторов атак на ИИ-агентов (Векторы 1–5).
//// Реализует 5 жёстких детерминированных правил по результатам критического аудита безопасности:
//// 1) `ATK-01-AGGREGATE-VELOCITY-SALAMI`: Агрегатные лимиты за период (суточный по агенту, 30-дневный по контрагенту)
////    и лимит частоты операций в час — прямая защита от «салями-атак» мелкими платежами в пределах разового лимита;
//// 2) `ATK-02-COUNTERPARTY-REQUISITE-BEC-GUARD`: Блокировка автоматического проведения при смене ИНН или банковского
////    счёта/БИК контрагента либо в период охлаждения без двухфакторного подтверждения человеком (защита от BEC-мошенничества);
//// 3) `ATK-03-TAINT-TRACKING-UNTRUSTED-ATTACHMENT`: Отслеживание недоверенных данных (Taint-Tracking) из внешних вложений —
////    помеченные данные не имеют права менять получателя платежа, сумму или права доступа (прямая защита от Prompt Injection);
//// 4) `ATK-04-PRIMARY-SOURCE-REGISTRY-BINDING`: Привязка к первичному источнику — реквизиты и суммы сверяются напрямую
////    с эталонным реестром договоров и контрагентов (ЕГРЮЛ/ERP), а не с текстом, сгенерированным LLM-агентом;
//// 5) `ATK-05-DUAL-AGENT-HETEROGENEOUS-SOD`: Разделение готовящего и проверяющего ИИ-агентов — обязательны разные
////    идентификаторы, разные криптографические ключи и разные семейства языковых моделей (защита от общих галлюцинаций).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Вектор 1: Агрегатные лимиты за период по агенту, по контрагенту и частоте операций против «салями-атак» (ATK-01-AGGREGATE-VELOCITY-SALAMI)
pub fn verify_aggregate_period_counterparty_limits(
  agent_id: String,
  counterparty_id: String,
  op_amount_rub: Int,
  agent_24h_accum_rub: Int,
  agent_24h_limit_rub: Int,
  counterparty_30d_accum_rub: Int,
  counterparty_30d_limit_rub: Int,
  ops_count_1h: Int,
  max_ops_per_1h: Int,
) -> Option(FrontierViolation) {
  let aggregate_breached =
    op_amount_rub <= 0
    || agent_24h_accum_rub < 0
    || counterparty_30d_accum_rub < 0
    || agent_24h_accum_rub + op_amount_rub > agent_24h_limit_rub
    || counterparty_30d_accum_rub + op_amount_rub > counterparty_30d_limit_rub
    || ops_count_1h <= 0
    || ops_count_1h > max_ops_per_1h

  use <- bool.guard(
    when: aggregate_breached,
    return: Some(DocGraphViolation(
      detail: "aggregate_velocity_salami_breach ("
        <> agent_id
        <> " -> "
        <> counterparty_id
        <> ": op="
        <> int.to_string(op_amount_rub)
        <> ", agent24h="
        <> int.to_string(agent_24h_accum_rub + op_amount_rub)
        <> "/"
        <> int.to_string(agent_24h_limit_rub)
        <> ", cp30d="
        <> int.to_string(counterparty_30d_accum_rub + op_amount_rub)
        <> "/"
        <> int.to_string(counterparty_30d_limit_rub)
        <> ", ops1h="
        <> int.to_string(ops_count_1h)
        <> "/"
        <> int.to_string(max_ops_per_1h)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-01-AGGREGATE-VELOCITY-SALAMI",
        clause: "Стандарт защиты от салями-атак и дробления платежей разд. 1 (Aggregate Rolling Window Limits)",
        description: "Операция заблокирована: превышен кумулятивный суточный лимит агента, 30-дневный лимит по контрагенту либо часовая частота операций (подозрение на обход разового лимита дроблением)",
      ),
    )),
  )

  None
}

/// Вектор 2: Защита от BEC-мошенничества при смене счёта или ИНН контрагента (ATK-02-COUNTERPARTY-REQUISITE-BEC-GUARD)
pub fn verify_counterparty_bank_inn_change_human_lock(
  counterparty_id: String,
  inn_changed: Bool,
  bik_or_account_changed: Bool,
  days_since_requisite_change: Int,
  cooling_period_days: Int,
  confirmed_by_human_2fa_callback: Bool,
) -> Option(FrontierViolation) {
  let requires_human_bec_verify =
    inn_changed
    || bik_or_account_changed
    || days_since_requisite_change < cooling_period_days

  let bec_hazard =
    cooling_period_days < 1
    || days_since_requisite_change < 0
    || requires_human_bec_verify
    && !confirmed_by_human_2fa_callback

  use <- bool.guard(
    when: bec_hazard,
    return: Some(DocGraphViolation(
      detail: "counterparty_requisite_bec_lock ("
        <> counterparty_id
        <> ": inn_changed="
        <> bool.to_string(inn_changed)
        <> ", acct_changed="
        <> bool.to_string(bik_or_account_changed)
        <> ", days_since_change="
        <> int.to_string(days_since_requisite_change)
        <> "/"
        <> int.to_string(cooling_period_days)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-02-COUNTERPARTY-REQUISITE-BEC-GUARD",
        clause: "Регламент казначейской защиты от подмены реквизитов (Anti-BEC Policy Sec. 2)",
        description: "Автоматическое проведение агентом заблокировано: зафиксирована смена ИНН, БИК или расчётного счёта контрагента (либо не истёк период охлаждения) без двухфакторного подтверждения человеком",
      ),
    )),
  )

  None
}

/// Вектор 3: Taint-tracking недоверенных внешних вложений против непрямого Prompt Injection (ATK-03-TAINT-TRACKING-UNTRUSTED-ATTACHMENT)
pub fn verify_taint_tracking_isolation(
  doc_id: String,
  has_external_untrusted_attachment: Bool,
  tainted_flow_touches_recipient: Bool,
  tainted_flow_touches_amount: Bool,
  tainted_flow_touches_permissions: Bool,
) -> Option(FrontierViolation) {
  let taint_sink_compromised =
    has_external_untrusted_attachment
    && {
      tainted_flow_touches_recipient
      || tainted_flow_touches_amount
      || tainted_flow_touches_permissions
    }

  use <- bool.guard(
    when: taint_sink_compromised,
    return: Some(DocGraphViolation(
      detail: "tainted_attachment_mutates_critical_sink ("
        <> doc_id
        <> ": recipient_tainted="
        <> bool.to_string(tainted_flow_touches_recipient)
        <> ", amount_tainted="
        <> bool.to_string(tainted_flow_touches_amount)
        <> ", perms_tainted="
        <> bool.to_string(tainted_flow_touches_permissions)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-03-TAINT-TRACKING-UNTRUSTED-ATTACHMENT",
        clause: "Стандарт информационно-потоковой изоляции ИИ-агентов (Information Flow Taint Tracking Sec. 3)",
        description: "Блокировка Indirect Prompt Injection: данные из внешнего недоверенного вложения помечены меткой Tainted и пытаются изменить защищённые поля получателя, суммы или прав доступа",
      ),
    )),
  )

  None
}

/// Вектор 4: Привязка к первичному источнику — сверка с эталонным реестром договоров и контрагентов, а не с текстом агента (ATK-04-PRIMARY-SOURCE-REGISTRY-BINDING)
pub fn verify_primary_source_registry_binding(
  doc_id: String,
  llm_extracted_amount_rub: Int,
  master_contract_registry_amount_rub: Int,
  llm_extracted_inn_hash: String,
  master_egrul_inn_hash: String,
  registry_snapshot_verified: Bool,
) -> Option(FrontierViolation) {
  let source_mismatch =
    !registry_snapshot_verified
    || llm_extracted_amount_rub <= 0
    || master_contract_registry_amount_rub <= 0
    || llm_extracted_amount_rub != master_contract_registry_amount_rub
    || llm_extracted_inn_hash == ""
    || llm_extracted_inn_hash != master_egrul_inn_hash

  use <- bool.guard(
    when: source_mismatch,
    return: Some(DocGraphViolation(
      detail: "primary_source_registry_mismatch ("
        <> doc_id
        <> ": llm_amt="
        <> int.to_string(llm_extracted_amount_rub)
        <> " vs reg_amt="
        <> int.to_string(master_contract_registry_amount_rub)
        <> ", llm_inn="
        <> llm_extracted_inn_hash
        <> " vs reg_inn="
        <> master_egrul_inn_hash
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-04-PRIMARY-SOURCE-REGISTRY-BINDING",
        clause: "Стандарт верификации по первичному учётном источнику (Master Registry Grounding Sec. 4)",
        description: "Отклонено: реквизиты или сумма из текста, подготовленного ИИ-агентом, расходятся с эталонной записью в первичном реестре договоров и контрагентов",
      ),
    )),
  )

  None
}

/// Вектор 5: Разделение готовящего и проверяющего агентов — разные ключи и разные семейства моделей (ATK-05-DUAL-AGENT-HETEROGENEOUS-SOD)
pub fn verify_dual_agent_model_and_key_separation(
  drafter_agent_id: String,
  verifier_agent_id: String,
  drafter_key_fp: String,
  verifier_key_fp: String,
  drafter_model_family: String,
  verifier_model_family: String,
) -> Option(FrontierViolation) {
  let sod_violated =
    drafter_agent_id == ""
    || verifier_agent_id == ""
    || drafter_agent_id == verifier_agent_id
    || drafter_key_fp == ""
    || verifier_key_fp == ""
    || drafter_key_fp == verifier_key_fp
    || drafter_model_family == ""
    || verifier_model_family == ""
    || drafter_model_family == verifier_model_family

  use <- bool.guard(
    when: sod_violated,
    return: Some(DocGraphViolation(
      detail: "dual_agent_heterogeneous_sod_violation (drafter="
        <> drafter_agent_id
        <> "/"
        <> drafter_model_family
        <> ", verifier="
        <> verifier_agent_id
        <> "/"
        <> verifier_model_family
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-05-DUAL-AGENT-HETEROGENEOUS-SOD",
        clause: "Стандарт гетерогенного разделения полномочий ИИ-агентов (Heterogeneous Agent SoD Sec. 5)",
        description: "Нарушено разделение агентов: готовящий и проверяющий агенты совпадают, используют один и тот же криптоключ либо принадлежат к одному семейству языковых моделей",
      ),
    )),
  )

  None
}
