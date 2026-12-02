//// R&D v66.1 («Архимед»): единственная нетипизированная граница графа документов
//// на базе `gleam/dynamic/decode`.
////
//// Принцип (пункты 2 и 4 аудита Claude):
////   Всё, что приходит из JS, UI и API (`Dynamic`), декодируется ровно один раз
////   на входе в строгие типы `doc_graph_boundary`. Внутри ядра нет `Dynamic` и нет
////   «полей как есть». Ошибка декодирования громко возвращает `BoundaryFailed(DecodeError)`,
////   никогда не маскируясь под нарушение доменного правила.
////
//// Защищает от всех багов v66.0.0:
//// - строковый `"null"` или `"undefined"` в `parent_doc_id` отклоняется как `LiteralNullString`
////   (или трактуется как `NoParent` только если поле действительно `None` / пусто);
//// - при `parent_is_broadcasted = True` отсутствие `parent_amount` или `parent_type`
////   возвращает `IncompleteParentContext` вместо тихого пропуска проверки бюджета;
//// - суммы вне `0..2^53-1` отклоняются конструктором `opaque SafeAmount`.
////
//// Clean-Room MIT. Zero-PII. Двойной таргет BEAM + JS (только gleam_stdlib).

import frontier_doc/doc_graph_boundary.{
  type DecodeError, type DocPayloadType, type ParentContext, type SafeAmount,
  type VerifyOutcome, BoundaryFailed, NoParent, ParentApproved, ParentPending,
  decode_payload_type, safe_amount, verify_doc_graph,
}
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type BoundaryDecodeIssue {
  SchemaDecodeFailed(message: String)
  LiteralNullStringInParentId(raw: String)
  IncompleteParentContext(missing_field: String)
  DomainDecodeFailed(error: DecodeError)
}

pub type DecodedGraphRequest {
  DecodedGraphRequest(
    doc_id: String,
    child_type: DocPayloadType,
    child_amount: SafeAmount,
    parent_ctx: ParentContext,
  )
}

type RawGraphInput {
  RawGraphInput(
    doc_id: String,
    child_type: String,
    child_amount: Int,
    parent_doc_id: Option(String),
    parent_is_broadcasted: Option(Bool),
    parent_type: Option(String),
    parent_amount: Option(Int),
    existing_children_total: Option(Int),
  )
}

fn raw_graph_decoder() -> decode.Decoder(RawGraphInput) {
  use doc_id <- decode.field("doc_id", decode.string)
  use child_type <- decode.field("child_type", decode.string)
  use child_amount <- decode.field("child_amount", decode.int)
  use parent_doc_id <- decode.optional_field(
    "parent_doc_id",
    None,
    decode.optional(decode.string),
  )
  use parent_is_broadcasted <- decode.optional_field(
    "parent_is_broadcasted",
    None,
    decode.optional(decode.bool),
  )
  use parent_type <- decode.optional_field(
    "parent_type",
    None,
    decode.optional(decode.string),
  )
  use parent_amount <- decode.optional_field(
    "parent_amount",
    None,
    decode.optional(decode.int),
  )
  use existing_children_total <- decode.optional_field(
    "existing_children_total",
    None,
    decode.optional(decode.int),
  )
  decode.success(RawGraphInput(
    doc_id: doc_id,
    child_type: child_type,
    child_amount: child_amount,
    parent_doc_id: parent_doc_id,
    parent_is_broadcasted: parent_is_broadcasted,
    parent_type: parent_type,
    parent_amount: parent_amount,
    existing_children_total: existing_children_total,
  ))
}

fn decode_parent_context(
  raw: RawGraphInput,
) -> Result(ParentContext, BoundaryDecodeIssue) {
  case raw.parent_doc_id {
    None -> Ok(NoParent)
    Some(pid_raw) -> {
      let pid = string.trim(pid_raw)
      case pid {
        "" -> Ok(NoParent)
        "null" | "undefined" | "nil" -> Error(LiteralNullStringInParentId(pid))
        valid_pid ->
          case raw.parent_is_broadcasted {
            Some(True) -> {
              use p_type_str <- result.try(case raw.parent_type {
                Some(t) -> Ok(t)
                None -> Error(IncompleteParentContext("parent_type"))
              })
              use p_amt_int <- result.try(case raw.parent_amount {
                Some(a) -> Ok(a)
                None -> Error(IncompleteParentContext("parent_amount"))
              })
              use ex_int <- result.try(case raw.existing_children_total {
                Some(e) -> Ok(e)
                None ->
                  Error(IncompleteParentContext("existing_children_total"))
              })
              use p_type <- result.try(
                decode_payload_type(p_type_str)
                |> result.map_error(DomainDecodeFailed),
              )
              use p_amt <- result.try(
                safe_amount(p_amt_int)
                |> result.map_error(DomainDecodeFailed),
              )
              use ex_amt <- result.try(
                safe_amount(ex_int)
                |> result.map_error(DomainDecodeFailed),
              )
              Ok(ParentApproved(
                parent_id: valid_pid,
                parent_type: p_type,
                parent_amount: p_amt,
                existing_children_total: ex_amt,
              ))
            }
            _ -> Ok(ParentPending(parent_id: valid_pid))
          }
      }
    }
  }
}

/// Декодирует сырой `Dynamic` (из JS/UI/API) в строгий `DecodedGraphRequest`.
pub fn decode_request(
  input: Dynamic,
) -> Result(DecodedGraphRequest, BoundaryDecodeIssue) {
  use raw <- result.try(
    decode.run(input, raw_graph_decoder())
    |> result.map_error(fn(_) {
      SchemaDecodeFailed("Нарушена схема входного объекта графа документов")
    }),
  )
  use child_type <- result.try(
    decode_payload_type(raw.child_type)
    |> result.map_error(DomainDecodeFailed),
  )
  use child_amount <- result.try(
    safe_amount(raw.child_amount)
    |> result.map_error(DomainDecodeFailed),
  )
  use parent_ctx <- result.try(decode_parent_context(raw))

  Ok(DecodedGraphRequest(
    doc_id: raw.doc_id,
    child_type: child_type,
    child_amount: child_amount,
    parent_ctx: parent_ctx,
  ))
}

/// Единственная публичная точка входа с границы `Dynamic` -> строгий `VerifyOutcome`.
pub fn verify_dynamic(input: Dynamic) -> VerifyOutcome {
  case decode_request(input) {
    Ok(req) -> verify_doc_graph(req.parent_ctx, req.child_type, req.child_amount)
    Error(DomainDecodeFailed(err)) -> BoundaryFailed(err)
    Error(LiteralNullStringInParentId(_)) ->
      BoundaryFailed(doc_graph_boundary.EmptyParentId)
    Error(IncompleteParentContext(field)) ->
      BoundaryFailed(doc_graph_boundary.UnknownPayloadType(
        "MISSING_" <> field,
      ))
    Error(SchemaDecodeFailed(msg)) ->
      BoundaryFailed(doc_graph_boundary.UnknownPayloadType(msg))
  }
}
