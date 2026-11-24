//// Фронтир 32: Приоритетная защита от операционных, правовых (152-ФЗ / 63-ФЗ) и инфраструктурных векторов атак (Векторы 6–10).
//// Реализует 5 детерминированных правил по результатам критического аудита безопасности:
//// 6) `ATK-06-KILL-SWITCH-CIRCUIT-BREAKER`: Мгновенный отзыв полномочий агента (Kill-Switch) и автоматическое
////    размыкание цепи (Circuit Breaker) при скачке доли отказов или статистической аномалии поведения;
//// 7) `ATK-07-TEMPORAL-RULE-VERSION-VALIDITY`: Привязка каждого решения к версии правил и дате операции (Temporal Validity) —
////    защита от применения утративших силу или ещё не вступивших в действие приказов;
//// 8) `ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING`: Контур данных и 152-ФЗ — документы с ПДн, персональными данными по 152-ФЗ и ролевыми ограничениями RBAC
////    разрешено обрабатывать только локальным моделям в закрытом контуре (On-Prem), а в неизменяемую цепь Меркла
////    записываются только криптохэши (сами ПДн хранятся во внешнем отчуждаемом хранилище с поддержкой удаления по 152-ФЗ);
//// 9) `ATK-09-ANTI-RITUAL-BATCH-SIGNATURE-GUARD`: Защита от «ритуальной подписи» человека в РМР — жёсткий потолок
////    размера пакета УКЭП, запрет пакетного подписания высокорисковых актов, минимальное время ознакомления и выборочный аудит;
//// 10) `ATK-10-FAIL-CLOSED-NONCE-ANTI-REPLAY`: Режим Fail-Closed при недоступности или рассинхронизации шлюза проверок
////     плюс криптографическая защита от повторного воспроизведения перехваченных пакетов (Nonce + TTL).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Вектор 6: Kill-switch (мгновенный отзыв доверенности) и Circuit Breaker при росте отказов или аномалий (ATK-06-KILL-SWITCH-CIRCUIT-BREAKER)
pub fn verify_kill_switch_and_circuit_breaker(
  agent_id: String,
  mchd_revoked_in_realtime: Bool,
  circuit_breaker_open: Bool,
  recent_rejection_rate_permille: Int,
  max_allowed_rejection_permille: Int,
  anomaly_zscore_x10: Int,
) -> Option(FrontierViolation) {
  let breaker_tripped =
    mchd_revoked_in_realtime
    || circuit_breaker_open
    || recent_rejection_rate_permille < 0
    || max_allowed_rejection_permille <= 0
    || recent_rejection_rate_permille > max_allowed_rejection_permille
    || anomaly_zscore_x10 > 30

  use <- bool.guard(
    when: breaker_tripped,
    return: Some(DocGraphViolation(
      detail: "kill_switch_or_circuit_breaker_tripped ("
        <> agent_id
        <> ": revoked="
        <> bool.to_string(mchd_revoked_in_realtime)
        <> ", cb_open="
        <> bool.to_string(circuit_breaker_open)
        <> ", rej_permille="
        <> int.to_string(recent_rejection_rate_permille)
        <> "/"
        <> int.to_string(max_allowed_rejection_permille)
        <> ", z_x10="
        <> int.to_string(anomaly_zscore_x10)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-06-KILL-SWITCH-CIRCUIT-BREAKER",
        clause: "Стандарт аварийного отключения агентов и размыкания цепи (Kill-Switch & Circuit Breaker Sec. 6)",
        description: "Автостоп агента: машиночитаемая доверенность отозвана в реальном времени либо сработал автоматический предохранитель из-за всплеска отказов шлюза проверок / аномалии поведения",
      ),
    )),
  )

  None
}

/// Вектор 7: Темпоральная валидность — привязка операции к дате действия приказа и актуальной версии правил (ATK-07-TEMPORAL-RULE-VERSION-VALIDITY)
pub fn verify_temporal_rule_validity(
  doc_id: String,
  operation_date_unix: Int,
  rule_effective_from_unix: Int,
  rule_effective_until_unix: Int,
  evaluated_rule_version: Int,
  active_production_rule_version: Int,
) -> Option(FrontierViolation) {
  let temporal_invalid =
    operation_date_unix <= 0
    || rule_effective_from_unix <= 0
    || rule_effective_until_unix < rule_effective_from_unix
    || operation_date_unix < rule_effective_from_unix
    || operation_date_unix > rule_effective_until_unix
    || evaluated_rule_version <= 0
    || evaluated_rule_version != active_production_rule_version

  use <- bool.guard(
    when: temporal_invalid,
    return: Some(DocGraphViolation(
      detail: "temporal_rule_validity_mismatch ("
        <> doc_id
        <> ": op_ts="
        <> int.to_string(operation_date_unix)
        <> ", window=["
        <> int.to_string(rule_effective_from_unix)
        <> ".."
        <> int.to_string(rule_effective_until_unix)
        <> "], rule_vsn="
        <> int.to_string(evaluated_rule_version)
        <> " vs active="
        <> int.to_string(active_production_rule_version)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-07-TEMPORAL-RULE-VERSION-VALIDITY",
        clause: "Стандарт темпоральной привязки нормативных правил к дате операции (Temporal Validity Sec. 7)",
        description: "Операция отклонена: нормативное правило не действовало на дату совершения операции либо проверка выполнена по устаревшей версии набора правил",
      ),
    )),
  )

  None
}

/// Вектор 8: Контур данных по 152-ФЗ — запрет внешних LLM для ПДн/КТ/СТ и вынос ПДн из неизменяемой хэш-цепи Меркла (ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING)
pub fn verify_data_contour_and_fz152_offchain_pii(
  doc_id: String,
  data_sensitivity_level: Int,
  model_deployment_tier: Int,
  raw_pii_in_merkle_log: Bool,
  offchain_pii_token_erasable: Bool,
) -> Option(FrontierViolation) {
  let contour_breached =
    data_sensitivity_level < 0
    || model_deployment_tier < 0
    || data_sensitivity_level >= 2
    && model_deployment_tier != 0
    || raw_pii_in_merkle_log
    || !offchain_pii_token_erasable

  use <- bool.guard(
    when: contour_breached,
    return: Some(DocGraphViolation(
      detail: "fz152_data_contour_or_merkle_pii_violation ("
        <> doc_id
        <> ": sensitivity="
        <> int.to_string(data_sensitivity_level)
        <> ", model_tier="
        <> int.to_string(model_deployment_tier)
        <> ", raw_pii_in_merkle="
        <> bool.to_string(raw_pii_in_merkle_log)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING",
        clause: "Федеральный закон № 152-ФЗ «О персональных данных» ст. 18, 21 и Регламент контуров моделей ИИ разд. 8",
        description: "Блокировка по 152-ФЗ и режиму КТ: попытка передать документ с ПДн/коммерческой/служебной тайной во внешнюю облачную LLM либо записать открытые ПДн напрямую в неизменяемую цепь Меркла вместо отчуждаемого хранилища",
      ),
    )),
  )

  None
}

/// Вектор 9: Защита от «ритуальной подписи» человека в РМР — лимит пакета УКЭП, минимальное время чтения и выборочный аудит (ATK-09-ANTI-RITUAL-BATCH-SIGNATURE-GUARD)
pub fn verify_anti_ritual_human_signature(
  signer_id: String,
  batch_documents_count: Int,
  max_allowed_batch_size: Int,
  reading_dwell_seconds: Int,
  min_required_dwell_seconds: Int,
  high_risk_docs_in_batch: Int,
  random_audit_challenge_passed: Bool,
) -> Option(FrontierViolation) {
  let ritual_signing_detected =
    batch_documents_count < 1
    || max_allowed_batch_size < 1
    || batch_documents_count > max_allowed_batch_size
    || high_risk_docs_in_batch > 0
    && batch_documents_count > 1
    || reading_dwell_seconds < min_required_dwell_seconds
    || !random_audit_challenge_passed

  use <- bool.guard(
    when: ritual_signing_detected,
    return: Some(DocGraphViolation(
      detail: "ritual_batch_signature_blocked ("
        <> signer_id
        <> ": batch="
        <> int.to_string(batch_documents_count)
        <> "/"
        <> int.to_string(max_allowed_batch_size)
        <> ", high_risk_in_batch="
        <> int.to_string(high_risk_docs_in_batch)
        <> ", dwell_sec="
        <> int.to_string(reading_dwell_seconds)
        <> "/"
        <> int.to_string(min_required_dwell_seconds)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-09-ANTI-RITUAL-BATCH-SIGNATURE-GUARD",
        clause: "Стандарт защиты от формального штампования УКЭП в РМР разд. 9 (Anti-Ritual Signing & Spot-Check)",
        description: "Подписание пакета УКЭП отклонено: превышен лимит пакетного подписания, в пакет включён высокорисковый акт, время ознакомления меньше физиологического минимума либо не пройдена контрольная точка выборочного аудита",
      ),
    )),
  )

  None
}

/// Вектор 10: Режим Fail-Closed при сбое шлюза проверок и защита от Replay-атак через одноразовый Nonce и окно TTL (ATK-10-FAIL-CLOSED-NONCE-ANTI-REPLAY)
pub fn verify_fail_closed_and_nonce_anti_replay(
  request_id: String,
  turnstile_health_ok: Bool,
  policy_store_synced: Bool,
  nonce_already_seen: Bool,
  request_age_seconds: Int,
  max_nonce_ttl_seconds: Int,
) -> Option(FrontierViolation) {
  let fail_closed_or_replay =
    !turnstile_health_ok
    || !policy_store_synced
    || nonce_already_seen
    || request_age_seconds < 0
    || max_nonce_ttl_seconds <= 0
    || request_age_seconds > max_nonce_ttl_seconds

  use <- bool.guard(
    when: fail_closed_or_replay,
    return: Some(DocGraphViolation(
      detail: "fail_closed_or_replay_attack_blocked ("
        <> request_id
        <> ": health="
        <> bool.to_string(turnstile_health_ok)
        <> ", synced="
        <> bool.to_string(policy_store_synced)
        <> ", replay="
        <> bool.to_string(nonce_already_seen)
        <> ", age_sec="
        <> int.to_string(request_age_seconds)
        <> "/"
        <> int.to_string(max_nonce_ttl_seconds)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATK-10-FAIL-CLOSED-NONCE-ANTI-REPLAY",
        clause: "Стандарт отказобезопасного закрытия шлюза и защиты от повтора (Fail-Closed & Nonce Anti-Replay Sec. 10)",
        description: "Сработал режим Fail-Closed: шлюз проверок или реестр правил недоступен/рассинхронизирован, либо обнаружена попытка повторной отправки ранее использованного криптографического Nonce (Replay Attack)",
      ),
    )),
  )

  None
}
