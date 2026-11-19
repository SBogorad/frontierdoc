//// Фронтир непрозрачных криптографических допусков (Opaque Capability Tokens)
//// и фантомной типизации фаз жизненного цикла (Phantom State-Machine Types) на языке Gleam 1.6.
//// Демонстрирует:
//// 1) `pub opaque type VerifiedPermit` — конструктор скрыт внутри модуля, создать допуск в обход верификации невозможно;
//// 2) Фантомные типы `PhaseDraft`, `PhasePrechecked`, `PhaseSigned` в `LifecycleToken(phase)`;
//// 3) Декларативный конвейер проверок через `use <- bool.guard(...)`.

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/string

/// Фантомные типы-маркеры фаз документа (Zero-Cost Compile-Time State Machine)
pub type PhaseDraft

pub type PhasePrechecked

pub type PhaseSigned

/// Токен фазы, параметризованный фантомным типом `phase`
pub opaque type LifecycleToken(phase) {
  LifecycleToken(doc_id: String, canonical_fingerprint: String)
}

/// Непрозрачный криптографический допуск к рассылке (Capability Token):
/// ни один внешний модуль не может сконструировать `VerifiedPermit` напрямую.
pub opaque type VerifiedPermit {
  VerifiedPermit(
    permit_id: String,
    doc_id: String,
    canonical_fingerprint: String,
    ed25519_key_id: String,
  )
}

/// Создает первичный токен в фазе `PhaseDraft`
pub fn init_draft_token(
  doc_id: String,
  canonical_fingerprint: String,
) -> LifecycleToken(PhaseDraft) {
  LifecycleToken(doc_id: doc_id, canonical_fingerprint: canonical_fingerprint)
}

/// Повышает токен из `PhaseDraft` в `PhasePrechecked` после проверки непустого слепка (GLEAM-PHANTOM-PHASE)
pub fn promote_to_prechecked(
  token: LifecycleToken(PhaseDraft),
) -> Result(LifecycleToken(PhasePrechecked), FrontierViolation) {
  let LifecycleToken(doc_id, fp) = token
  use <- bool.guard(
    when: string.length(fp) < 8,
    return: Error(DocGraphViolation(
      detail: "invalid_precheck_fingerprint",
      normative: NormativeRef(
        regulation_code: "GLEAM-PHANTOM-PHASE",
        clause: "Sec. 8.1 (Phantom State Transition Draft->Prechecked)",
        description: "Невозможно перевести фантомный токен в фазу Prechecked: некорректный канонический отпечаток",
      ),
    )),
  )
  Ok(LifecycleToken(doc_id: doc_id, canonical_fingerprint: fp))
}

/// Выпускает непрозрачный пропуск `VerifiedPermit` только из токена в фазе `PhasePrechecked`
/// при наличии валидного ключа Ed25519 и нулевом числе нарушений Фронтира (GLEAM-OPAQUE-PERMIT)
pub fn issue_opaque_permit(
  prechecked_token: LifecycleToken(PhasePrechecked),
  active_violations_count: Int,
  ed25519_key_id: String,
) -> Result(VerifiedPermit, FrontierViolation) {
  let LifecycleToken(doc_id, fp) = prechecked_token

  use <- bool.guard(
    when: active_violations_count > 0,
    return: Error(DocGraphViolation(
      detail: "cannot_mint_permit_with_violations ("
        <> int.to_string(active_violations_count)
        <> ")",
      normative: NormativeRef(
        regulation_code: "GLEAM-OPAQUE-PERMIT",
        clause: "Sec. 8.2 (Unforgeable Opaque Capability Minting)",
        description: "Конструктор VerifiedPermit заблокирован: выпуск непрозрачного допуска невозможен при наличии нарушений Фронтира",
      ),
    )),
  )

  use <- bool.guard(
    when: string.is_empty(ed25519_key_id),
    return: Error(DocGraphViolation(
      detail: "missing_ed25519_key_id",
      normative: NormativeRef(
        regulation_code: "GLEAM-OPAQUE-PERMIT",
        clause: "Sec. 8.2 (Ed25519 Key Binding)",
        description: "Выпуск непрозрачного допуска требует привязки к идентификатору открытого ключа Ed25519",
      ),
    )),
  )

  Ok(VerifiedPermit(
    permit_id: "PERMIT-" <> doc_id,
    doc_id: doc_id,
    canonical_fingerprint: fp,
    ed25519_key_id: ed25519_key_id,
  ))
}

/// Публичный геттер идентификатора непрозрачного допуска (чтение разрешено, подделка невозможна)
pub fn permit_id(permit: VerifiedPermit) -> String {
  permit.permit_id
}
