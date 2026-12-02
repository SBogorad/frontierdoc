//// R&D v66.1.0 («Архимед»): типизированная граница графа документов на чистом Gleam.
////
//// Обновление v0.3.0 (по заданию №516 «Эгиды» и №484 «Лапласа»):
//// 1. Нарушение иерархии типов (CUI -> CIM -> IRS) возвращает канонический код "MOREQ-DOC-GRAPH".
//// 2. Превышение потолка одного дочернего документа (child_amount > parent_amount) проверяется
////    независимо и возвращает "UIC-IRS-30301-LINK".
//// 3. Превышение кумулятивного бюджета (existing_total + child_amount > parent_amount)
////    возвращает "UIC-IRS-30301-CUMULATIVE". Все 3 проверки независимы (0 else-if подавления).
//// 4. В sum_active_children учитываются строго активные (ChildActive / broadcasted) дети;
////    ChildCancelled и ChildDraft игнорируются.
////
//// Clean-Room MIT. Zero-PII. Компилируется под BEAM и JS с голым gleam_stdlib.

import gleam/list

/// Максимальное безопасное целое для идентичного поведения BEAM и JS (2^53 - 1).
pub const max_js_safe_int = 9_007_199_254_740_991

/// Непрозрачный тип безопасной суммы: недопустимое значение не может попасть в правила.
pub opaque type SafeAmount {
  SafeAmount(value: Int)
}

pub type DecodeError {
  NegativeAmount(raw: Int)
  AmountExceedsJsSafeInt(raw: Int)
  EmptyParentId
  UnknownPayloadType(raw: String)
}

pub type DocPayloadType {
  CuiCapacity
  CimConsignment
  IrsSettlement
}

/// Заменяет россыпь nullable-полей parent_amount / parent_type / parent_is_broadcasted.
pub type ParentContext {
  NoParent
  ParentPending(parent_id: String)
  ParentApproved(
    parent_id: String,
    parent_type: DocPayloadType,
    parent_amount: SafeAmount,
    existing_children_total: SafeAmount,
  )
}

pub type ChildStatus {
  ChildActive
  ChildCancelled
  ChildDraft
}

pub type ExistingChild {
  ExistingChild(doc_id: String, status: ChildStatus, amount: SafeAmount)
}

pub type GraphViolation {
  GraphViolation(regulation_code: String, detail: String)
}

/// Чётко разделяет «правила пройдены», «нарушение правил» и «ошибка декодирования входа».
pub type VerifyOutcome {
  CheckPassed
  RuleViolated(violations: List(GraphViolation))
  BoundaryFailed(error: DecodeError)
}

pub fn safe_amount(raw: Int) -> Result(SafeAmount, DecodeError) {
  case raw < 0 {
    True -> Error(NegativeAmount(raw))
    False ->
      case raw > max_js_safe_int {
        True -> Error(AmountExceedsJsSafeInt(raw))
        False -> Ok(SafeAmount(raw))
      }
  }
}

pub fn amount_to_int(amount: SafeAmount) -> Int {
  amount.value
}

pub fn decode_payload_type(raw: String) -> Result(DocPayloadType, DecodeError) {
  case raw {
    "cui_capacity" -> Ok(CuiCapacity)
    "cim_consignment" -> Ok(CimConsignment)
    "irs_settlement" -> Ok(IrsSettlement)
    other -> Error(UnknownPayloadType(other))
  }
}

/// Суммирует строго активные (broadcasted) дочерние документы, игнорируя cancelled и draft.
pub fn sum_active_children(
  children: List(ExistingChild),
) -> Result(SafeAmount, DecodeError) {
  let total =
    children
    |> list.filter(fn(c) { c.status == ChildActive })
    |> list.fold(0, fn(acc, c) { acc + c.amount.value })
  safe_amount(total)
}

fn hierarchy_allowed(parent: DocPayloadType, child: DocPayloadType) -> Bool {
  case parent, child {
    CuiCapacity, CimConsignment -> True
    CuiCapacity, IrsSettlement -> True
    CimConsignment, IrsSettlement -> True
    _, _ -> False
  }
}

/// Чистая функция проверки графа: все 3 правила независимы (0 else-if подавления).
pub fn verify_doc_graph(
  parent_ctx: ParentContext,
  child_type: DocPayloadType,
  child_amount: SafeAmount,
) -> VerifyOutcome {
  case parent_ctx {
    NoParent -> CheckPassed

    ParentPending(pid) ->
      RuleViolated([
        GraphViolation(
          regulation_code: "MOREQ-DOC-GRAPH",
          detail: "Родительский документ " <> pid <> " не разослан (pending)",
        ),
      ])

    ParentApproved(_, parent_type, parent_amount, existing_total) -> {
      let hierarchy_err = case hierarchy_allowed(parent_type, child_type) {
        True -> []
        False -> [
          GraphViolation(
            regulation_code: "MOREQ-DOC-GRAPH",
            detail: "Нарушена иерархия типов документа (CUI -> CIM -> IRS)",
          ),
        ]
      }

      let single_cap_err = case child_amount.value > parent_amount.value {
        True -> [
          GraphViolation(
            regulation_code: "UIC-IRS-30301-LINK",
            detail: "Сумма дочернего документа превышает потолок родительского",
          ),
        ]
        False -> []
      }

      let cumulative = existing_total.value + child_amount.value
      let budget_err = case cumulative > parent_amount.value {
        True -> [
          GraphViolation(
            regulation_code: "UIC-IRS-30301-CUMULATIVE",
            detail: "Превышен кумулятивный бюджет родительского документа",
          ),
        ]
        False -> []
      }

      let all_violations =
        hierarchy_err
        |> list.append(single_cap_err)
        |> list.append(budget_err)

      case all_violations {
        [] -> CheckPassed
        violations -> RuleViolated(violations)
      }
    }
  }
}
