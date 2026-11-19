//// Фронтир событийно-ориентированной архитектуры CQRS / Event Sourcing (Commanded / AshCommanded).
//// Обеспечивает математическую защиту агрегатов от одновременных мутаций (Optimistic Concurrency Control)
//// и сквозную каузальную трассировку команд и доменных событий (Causation & Correlation Lineage).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/string

/// Защита агрегата от одновременных мутаций (Optimistic Concurrency Control — CQRS-OCC-CONCURRENCY):
/// Ожидаемая версия агрегата в команде (`expected_stream_version`) обязана строго совпадать
/// с текущей версией потока событий агрегата (`actual_stream_version`).
pub fn verify_optimistic_concurrency(
  doc_id: String,
  expected_stream_version: Int,
  actual_stream_version: Int,
) -> Option(FrontierViolation) {
  let conflict =
    expected_stream_version != actual_stream_version
    || expected_stream_version < 0

  use <- bool.guard(
    when: conflict,
    return: Some(DocGraphViolation(
      detail: "occ_version_conflict ("
        <> doc_id
        <> ": expected="
        <> int.to_string(expected_stream_version)
        <> ", actual="
        <> int.to_string(actual_stream_version)
        <> ")",
      normative: NormativeRef(
        regulation_code: "CQRS-OCC-CONCURRENCY",
        clause: "Commanded Sec. 4.1 (Aggregate Optimistic Concurrency Control)",
        description: "Обнаружен конфликт одновременной мутации агрегата (Optimistic Concurrency Conflict): версия потока событий изменилась",
      ),
    )),
  )

  None
}

/// Проверка каузальной целостности события в Event Store (ES-CAUSATION-LINEAGE):
/// Каждое доменное событие обязано иметь непустые идентификаторы породившей команды (`command_id`),
/// причины (`causation_id`) и сквозной бизнес-транзакции (`correlation_id`).
pub fn verify_event_causation_lineage(
  command_id: String,
  causation_id: String,
  correlation_id: String,
) -> Option(FrontierViolation) {
  let missing_meta =
    string.is_empty(string.trim(command_id))
    || string.is_empty(string.trim(causation_id))
    || string.is_empty(string.trim(correlation_id))

  use <- bool.guard(
    when: missing_meta,
    return: Some(DocGraphViolation(
      detail: "missing_cqrs_causation_metadata",
      normative: NormativeRef(
        regulation_code: "ES-CAUSATION-LINEAGE",
        clause: "AshCommanded Sec. 2.3 (Mandatory Command/Causation/Correlation Metadata)",
        description: "Нарушена трассируемость Event Sourcing: доменное событие не содержит обязательных метаданных command_id, causation_id или correlation_id",
      ),
    )),
  )

  None
}
