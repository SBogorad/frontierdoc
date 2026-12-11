//// Canonical API error codes and Russian user-facing messages (ADR-012 §3.2).

pub type ApiErrorCode {
  PreviewTokenRequired
  PhysicalDeleteForbidden
  AiEsignatureForbidden
  PiiUntokenizedForbidden
  DocumentNotFound
  MembershipRevokedOrStale
  DelegationEscalationForbidden
  SignedDocumentImmutable
  PromotionVetoBlocked
}

pub fn to_wire_code(code: ApiErrorCode) -> String {
  case code {
    PreviewTokenRequired -> "PREVIEW_TOKEN_REQUIRED"
    PhysicalDeleteForbidden -> "PHYSICAL_DELETE_FORBIDDEN"
    AiEsignatureForbidden -> "AI_ESIGNATURE_FORBIDDEN"
    PiiUntokenizedForbidden -> "PII_UNTOKENIZED_FORBIDDEN"
    DocumentNotFound -> "DOCUMENT_NOT_FOUND"
    MembershipRevokedOrStale -> "MEMBERSHIP_REVOKED_OR_STALE"
    DelegationEscalationForbidden -> "DELEGATION_ESCALATION_FORBIDDEN"
    SignedDocumentImmutable -> "SIGNED_DOCUMENT_IMMUTABLE"
    PromotionVetoBlocked -> "PROMOTION_VETO_BLOCKED"
  }
}

pub fn from_wire_code(raw: String) -> Result(ApiErrorCode, Nil) {
  case raw {
    "PREVIEW_TOKEN_REQUIRED" -> Ok(PreviewTokenRequired)
    "PHYSICAL_DELETE_FORBIDDEN" -> Ok(PhysicalDeleteForbidden)
    "AI_ESIGNATURE_FORBIDDEN" -> Ok(AiEsignatureForbidden)
    "PII_UNTOKENIZED_FORBIDDEN" -> Ok(PiiUntokenizedForbidden)
    "DOCUMENT_NOT_FOUND" -> Ok(DocumentNotFound)
    "MEMBERSHIP_REVOKED_OR_STALE" -> Ok(MembershipRevokedOrStale)
    "DELEGATION_ESCALATION_FORBIDDEN" -> Ok(DelegationEscalationForbidden)
    "SIGNED_DOCUMENT_IMMUTABLE" -> Ok(SignedDocumentImmutable)
    "PROMOTION_VETO_BLOCKED" -> Ok(PromotionVetoBlocked)
    _ -> Error(Nil)
  }
}

pub fn http_status(code: ApiErrorCode) -> Int {
  case code {
    PreviewTokenRequired -> 400
    PhysicalDeleteForbidden -> 405
    AiEsignatureForbidden -> 403
    PiiUntokenizedForbidden -> 422
    DocumentNotFound -> 404
    MembershipRevokedOrStale -> 403
    DelegationEscalationForbidden -> 403
    SignedDocumentImmutable -> 409
    PromotionVetoBlocked -> 409
  }
}

pub fn error_message_ru(code: ApiErrorCode) -> String {
  case code {
    PreviewTokenRequired ->
      "Сначала проверьте предпросмотр изменений и подтвердите действие."
    PhysicalDeleteForbidden ->
      "Физическое удаление запрещено. Используйте перенос в архив."
    AiEsignatureForbidden ->
      "ИИ не имеет права подписывать документы — подпись ставит только человек."
    PiiUntokenizedForbidden ->
      "Обнаружены незащищённые персональные данные (152-ФЗ). Отправка заблокирована."
    DocumentNotFound -> "Документ не найден или недоступен."
    MembershipRevokedOrStale ->
      "Права доступа изменились. Обновите сессию и повторите действие."
    DelegationEscalationForbidden ->
      "Нельзя назначать роль выше собственного уровня прав."
    SignedDocumentImmutable ->
      "Подписанный документ неизменяем — создайте новую версию."
    PromotionVetoBlocked ->
      "Перевод в корпоративный контур заблокирован проверкой требований."
  }
}
