//// Фронтир квалифицированной электронной подписи (QES), неотказуемости и доверенных меток времени TSA
//// (eIDAS Regulation EU 910/2014 / ETSI EN 319 102 & IETF RFC 3161 Time-Stamp Protocol).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/int
import gleam/option.{type Option, None, Some}

/// Уровень криптографической гарантии электронной подписи (Assurance Level)
pub type SignatureAssuranceLevel {
  SimpleElectronicSignature
  AdvancedElectronicSignature
  QualifiedElectronicSignature
}

/// Проверяет, что для документов высокой стоимости (> 100 000 HS) применена квалифицированная ЭП (QES)
/// и сертификат открытого ключа не входит в список отозванных (CRL / OCSP).
pub fn verify_qes_assurance_and_revocation(
  amount_sesterces: Int,
  assurance: SignatureAssuranceLevel,
  cert_revoked_in_ocsp: Bool,
) -> Option(FrontierViolation) {
  case cert_revoked_in_ocsp {
    True ->
      Some(DocGraphViolation(
        detail: "certificate_revoked_in_ocsp",
        normative: NormativeRef(
          regulation_code: "EIDAS-QES-NONREPUDIATION",
          clause: "Art. 25 & ETSI EN 319 102 (OCSP Certificate Validity)",
          description: "Квалифицированный сертификат ключа проверки ЭП отозван по данным OCSP/CRL — подпись юридически ничтожна",
        ),
      ))
    False ->
      case amount_sesterces > 100_000, assurance {
        True, QualifiedElectronicSignature -> None
        True, _ ->
          Some(DocGraphViolation(
            detail: "qes_required_for_high_value ("
              <> int.to_string(amount_sesterces)
              <> ")",
            normative: NormativeRef(
              regulation_code: "EIDAS-QES-NONREPUDIATION",
              clause: "Art. 25.2 (Mandatory Qualified Electronic Signature)",
              description: "Документы свыше 100 000 сестерциев требуют усиленной квалифицированной электронной подписи (QES)",
            ),
          ))
        False, _ -> None
      }
  }
}

/// Проверяет синхронизацию доверенного штампа времени Удостоверяющего центра (RFC 3161 TSA):
/// расхождение между локальным временем подписания и квитанцией TSA не должно превышать 300 секунд (5 минут).
pub fn verify_tsa_timestamp_drift(
  signing_unix: Int,
  tsa_token_unix: Int,
  max_drift_seconds: Int,
) -> Option(FrontierViolation) {
  let diff = case signing_unix >= tsa_token_unix {
    True -> signing_unix - tsa_token_unix
    False -> tsa_token_unix - signing_unix
  }

  case diff > max_drift_seconds {
    True ->
      Some(DocGraphViolation(
        detail: "tsa_drift_exceeded (" <> int.to_string(diff) <> "s)",
        normative: NormativeRef(
          regulation_code: "RFC3161-TSA-DRIFT",
          clause: "Sec. 2.4 (Trusted Time-Stamp Authority Clock Skew)",
          description: "Расхождение метки времени документа со штампом центра времени TSA (RFC 3161) превышает допустимый предел",
        ),
      ))
    False -> None
  }
}
