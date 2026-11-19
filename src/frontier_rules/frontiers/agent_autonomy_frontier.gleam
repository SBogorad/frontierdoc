//// Фронтир операционного бюджета автономии ИИ-агентов (Rate & Token Quota)
//// и защиты от бесконечных циклов самоисправления (NIST AI RMF 1.0 Govern 1.4 & Manage 2.4).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/int
import gleam/option.{type Option, None, Some}

/// Проверяет, что цифровой сотрудник не превысил выделенную квоту автономных операций за смену (`max_ops_per_window`)
/// и бюджет вычислительных токенов на один пакет документов (`max_tokens_per_doc`).
pub fn verify_agent_operational_quota(
  ops_used_in_window: Int,
  max_ops_per_window: Int,
  tokens_used: Int,
  max_tokens_per_doc: Int,
) -> Option(FrontierViolation) {
  let ops_exceeded = ops_used_in_window > max_ops_per_window
  let tokens_exceeded = tokens_used > max_tokens_per_doc

  case ops_exceeded || tokens_exceeded {
    True ->
      Some(DocGraphViolation(
        detail: "agent_quota_exhausted (ops="
          <> int.to_string(ops_used_in_window)
          <> ", tokens="
          <> int.to_string(tokens_used)
          <> ")",
        normative: NormativeRef(
          regulation_code: "AI-GOV-RATE-QUOTA",
          clause: "NIST AI RMF Manage 2.4 (Autonomous Agent Compute & Rate Ceiling)",
          description: "Исчерпан операционный лимит вызовов или бюджет токенов цифрового сотрудника — требуется подтверждение администратора",
        ),
      ))
    False -> None
  }
}

/// Защита от зацикливания (Ping-Pong Loop Guard): блокирует цикл самоисправления ИИ-референта,
/// если после правок отпечаток черновика совпал с предыдущей отвергнутой итерацией или число попыток превысило предел (<= 3).
pub fn verify_no_self_repair_oscillation(
  attempt_number: Int,
  max_attempts: Int,
  previous_fingerprint: String,
  current_fingerprint: String,
) -> Option(FrontierViolation) {
  let limit_breached = attempt_number > max_attempts
  let stagnated =
    attempt_number > 1 && previous_fingerprint == current_fingerprint

  case limit_breached || stagnated {
    True ->
      Some(DocGraphViolation(
        detail: "agent_repair_loop_detected (attempt="
          <> int.to_string(attempt_number)
          <> ")",
        normative: NormativeRef(
          regulation_code: "AI-GOV-LOOP-GUARD",
          clause: "NIST AI RMF Govern 1.4 (Anti-Oscillation & Termination Guarantee)",
          description: "Обнаружено зацикливание или стагнация при самоисправлении черновика ИИ-референтом — цикл принудительно остановлен",
        ),
      ))
    False -> None
  }
}
