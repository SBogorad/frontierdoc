//// Фронтир долговременной архивной сохранности пакетов OAIS (ISO 14721 SIP/AIP/DIP),
//// строго монотонного версионирования редакций документа (MoReq2010 M07 Versioning)
//// и 20-летней живучести информационной базы (Bi-temporal SQL:2011, изоляция сменных
//// векторных индексов ИИ и самоописываемые капсулы OAIS на 20-50 лет).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/string

/// Проверяет целостность архивного информационного пакета (OAIS AIP Fixity Check по ISO 14721):
/// контрольная сумма при приёме пакета (SIP) обязана совпадать с контрольной суммой хранения (AIP)
/// и иметь валидную длину SHA-256 (64 шестнадцатеричных символа).
pub fn verify_oais_aip_fixity(
  sip_ingest_sha256: String,
  aip_stored_sha256: String,
) -> Option(FrontierViolation) {
  let valid_len =
    string.length(sip_ingest_sha256) == 64
    && string.length(aip_stored_sha256) == 64

  case valid_len && sip_ingest_sha256 == aip_stored_sha256 {
    True -> None
    False ->
      Some(DocGraphViolation(
        detail: "oais_fixity_mismatch",
        normative: NormativeRef(
          regulation_code: "OAIS-AIP-FIXITY",
          clause: "ISO 14721 Sec. 4.2.1 (Archival Information Package Fixity)",
          description: "Нарушена целостность архивного контейнера OAIS (SIP != AIP SHA-256 или некорректная длина дайджеста)",
        ),
      ))
  }
}

/// Проверяет строгую монотонность номеров версий электронного документа при перевыпуске редакции
/// (запрет отката версии назад или перезаписи существующего номера редакции).
pub fn verify_monotonic_version_increment(
  previous_version: Int,
  next_version: Int,
) -> Option(FrontierViolation) {
  case next_version == previous_version + 1 && previous_version >= 1 {
    True -> None
    False ->
      Some(DocGraphViolation(
        detail: "non_monotonic_version ("
          <> int.to_string(previous_version)
          <> " -> "
          <> int.to_string(next_version)
          <> ")",
        normative: NormativeRef(
          regulation_code: "MOREQ-VERSION-MONOTONIC",
          clause: "M07.3 (Strict Monotonic Record Versioning)",
          description: "Нарушена последовательность версий документа: новая редакция должна увеличивать номер версии ровно на +1",
        ),
      ))
  }
}

/// Проверяет двухтемпоральную непротиворечивость записи по стандарту ISO/IEC 9075 SQL:2011
/// (Valid Time [valid_from_unix, valid_to_unix] x Transaction Time [tx_recorded_at_unix, tx_superseded_at_unix))
/// и блокирует деструктивную перезапись истории на месте (destructive_in_place_update).
pub fn verify_bitemporal_valid_and_tx_window(
  record_id: String,
  valid_from_unix: Int,
  valid_to_unix: Int,
  query_valid_unix: Int,
  tx_recorded_at_unix: Int,
  tx_superseded_at_unix: Int,
  query_tx_unix: Int,
  destructive_in_place_update: Bool,
) -> Option(FrontierViolation) {
  let invalid_bitemporal =
    string.trim(record_id) == ""
    || valid_from_unix <= 0
    || valid_to_unix < valid_from_unix
    || query_valid_unix < valid_from_unix
    || query_valid_unix > valid_to_unix
    || tx_recorded_at_unix <= 0
    || query_tx_unix < tx_recorded_at_unix
    || tx_superseded_at_unix > 0
    && query_tx_unix >= tx_superseded_at_unix
    || destructive_in_place_update

  case invalid_bitemporal {
    False -> None
    True ->
      Some(DocGraphViolation(
        detail: "bitemporal_as_of_violation (" <> record_id <> ")",
        normative: NormativeRef(
          regulation_code: "OAIS-BITEMPORAL-SQL2011-AS-OF",
          clause: "ISO/IEC 9075-2:2011 (SQL:2011 Application-Time & System-Versioned Bitemporal Tables)",
          description: "Нарушен двухтемпоральный срез (Valid Time x Transaction Time) или зафиксирована попытка перезаписи исторической версии без закрытия интервала системного времени",
        ),
      ))
  }
}

/// Проверяет изоляцию сменного векторного ИИ-слоя (срок жизни 1-3 года) от неизменяемого ядра
/// смысловых блоков AST и журнала Меркла (срок жизни 20-50 лет): запрещает запись сырых векторов
/// в неизменяемый архив, требует совпадения эпохи эмбеддингов и привязки к SHA-256 узла AST.
pub fn verify_ephemeral_vector_index_isolation(
  index_id: String,
  query_model_epoch_id: Int,
  index_model_epoch_id: Int,
  vector_written_to_immutable_log: Bool,
  ast_node_sha256_linked: Bool,
) -> Option(FrontierViolation) {
  let invalid_vector_layer =
    string.trim(index_id) == ""
    || query_model_epoch_id <= 0
    || index_model_epoch_id <= 0
    || query_model_epoch_id != index_model_epoch_id
    || vector_written_to_immutable_log
    || !ast_node_sha256_linked

  case invalid_vector_layer {
    False -> None
    True ->
      Some(DocGraphViolation(
        detail: "ephemeral_vector_epoch_violation (" <> index_id <> ")",
        normative: NormativeRef(
          regulation_code: "AI-EPHEMERAL-VECTOR-EPOCH-ISOLATION",
          clause: "NIST AI RMF 1.0 & Clean Architecture Ephemeral Vector Projection Rule",
          description: "Рассинхронизация эпохи векторного индекса при смене ИИ-модели, отсутствие ссылки на SHA-256 узла AST или попытка записать временный эмбеддинг в вечный архив Меркла",
        ),
      ))
  }
}

/// Проверяет самоописываемость долгосрочной архивной капсулы OAIS AIP на горизонте 20-50 лет
/// (ISO 14721:2025): капсула обязана содержать каноническое дерево смысловых блоков AST,
/// встроенную схему/грамматику представления (Representation Information), криптоцепь происхождения
/// (PDI) и 0 закрытых проприетарных бинарных блобов.
pub fn verify_oais_self_describing_20yr_capsule(
  capsule_id: String,
  has_canonical_ast_blocks: Bool,
  has_embedded_representation_schema: Bool,
  has_merkle_provenance_chain: Bool,
  proprietary_binary_blobs_count: Int,
) -> Option(FrontierViolation) {
  let invalid_capsule =
    string.trim(capsule_id) == ""
    || !has_canonical_ast_blocks
    || !has_embedded_representation_schema
    || !has_merkle_provenance_chain
    || proprietary_binary_blobs_count != 0

  case invalid_capsule {
    False -> None
    True ->
      Some(DocGraphViolation(
        detail: "oais_20yr_capsule_incomplete (" <> capsule_id <> ")",
        normative: NormativeRef(
          regulation_code: "OAIS-20YR-SELF-DESCRIBING-CAPSULE",
          clause: "ISO 14721:2025 Sec. 4.2 (Self-Describing AIP with Representation & PDI Metadata)",
          description: "Архивная капсула не самоописываема на 20-летнем горизонте: отсутствуют блоки AST, встроенная схема представления, цепь происхождения Меркла или обнаружены закрытые бинарные блобы",
        ),
      ))
  }
}
