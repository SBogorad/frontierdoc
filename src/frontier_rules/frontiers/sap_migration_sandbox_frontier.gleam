//// Фронтир 17: Импортозамещение SAP Logon (SAP GUI / SAP ERP), безопасные крипто-расширения
//// ГОСТ Р 34.10-2012 / МЧД 003 через Rust NIF (Gleamler) и трёхуровневая изоляция песочниц ИИ-агентов
//// по стандарту ISO/IEC 42001:2023 (Wasmtime WASI / Anthropic srt / AWS Firecracker MicroVMs).
//// Проверяет 3 строгих архитектурных инварианта масштаба Корпорация «Синтез» (1 000 000+ сотрудников):
//// 1) `SAP-STRANGLER-DEFERRED-SLA`: Замена синхронных экранов SAP GUI (`MIRO`, `ME21N`, `FB60`, `B2B-Клиринг`)
////    на реактивный контур Inertia.js 2.0 (`Deferred Props`) + Lustre с временем отклика каркаса `<= 50 мс`
////    и обязательной обёрткой legacy RFC/BAPI в строгие контракты TypeSpec;
//// 2) `GOST3410-MCHD003-GLEAMLER-NIF`: Верификация УКЭП ГОСТ Р 34.10-2012 (Стрибог 256/512 бит) и МЧД ФНС 003
////    через библиотеку `Gleamler` (Rust NIF), гарантирующую перехват любых `panic!` в тип `Result` без падения BEAM;
//// 3) `ISO42001-SANDBOX-TIER-ISOLATION`: Эшелонированная песочница ИИ-сотрудников (Эшелон 1: Wasm 1..5 мс,
////    Эшелон 2: ОС-песочница `srt`/Landlock <= 50 мс, Эшелон 3: Firecracker MicroVM <= 150 мс) с полным запретом
////    обычных Docker-контейнеров с общим ядром хоста и блокировкой внешнего сетевого трафика (`deny-all egress`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Контроль SLA отклика реактивного окна Inertia 2.0 / Lustre (<= 50 мс) и обёртки RFC/BAPI при вытеснении SAP Logon (SAP-STRANGLER-DEFERRED-SLA)
pub fn verify_deferred_props_ttfb_sla(
  transaction_code: String,
  shell_ttfb_ms: Int,
  max_shell_ttfb_ms: Int,
  rfc_bapi_wrapped_in_typespec: Bool,
) -> Option(FrontierViolation) {
  let sap_sla_breach =
    shell_ttfb_ms <= 0
    || max_shell_ttfb_ms > 50
    || shell_ttfb_ms > max_shell_ttfb_ms
    || !rfc_bapi_wrapped_in_typespec

  use <- bool.guard(
    when: sap_sla_breach,
    return: Some(DocGraphViolation(
      detail: "sap_strangler_ttfb_or_bapi_violation ("
        <> transaction_code
        <> ": ttfb="
        <> int.to_string(shell_ttfb_ms)
        <> "ms, max="
        <> int.to_string(max_shell_ttfb_ms)
        <> "ms)",
      normative: NormativeRef(
        regulation_code: "SAP-STRANGLER-DEFERRED-SLA",
        clause: "ISO/IEC/IEEE 42010 & FrontierDoc SAP Replacement Spec Sec. 2.1 / 6.2",
        description: "Нарушен норматив вытеснения SAP Logon: время отклика оболочки Deferred Props превышает 50 мс или вызов RFC/BAPI не обёрнут в контракт TypeSpec",
      ),
    )),
  )

  None
}

/// Проверка УКЭП ГОСТ Р 34.10-2012 (Стрибог), МЧД ФНС формата 003 и перехвата паник Rust NIF через Gleamler (GOST3410-MCHD003-GLEAMLER-NIF)
pub fn verify_gost_mchd_gleamler_nif(
  doc_id: String,
  gost_streebog_bits: Int,
  mchd_format_version: Int,
  cprr_status_active: Bool,
  rust_nif_panic_guarded: Bool,
) -> Option(FrontierViolation) {
  let valid_streebog = gost_streebog_bits == 256 || gost_streebog_bits == 512
  let crypto_nif_invalid =
    !valid_streebog
    || mchd_format_version != 3
    || !cprr_status_active
    || !rust_nif_panic_guarded

  use <- bool.guard(
    when: crypto_nif_invalid,
    return: Some(DocGraphViolation(
      detail: "gost_mchd003_gleamler_rejected ("
        <> doc_id
        <> ": streebog="
        <> int.to_string(gost_streebog_bits)
        <> ", mchd_v="
        <> int.to_string(mchd_format_version)
        <> ")",
      normative: NormativeRef(
        regulation_code: "GOST3410-MCHD003-GLEAMLER-NIF",
        clause: "ГОСТ Р 34.10-2012 / ФНС МЧД 003 / Gleamler Rust NIF Safety Standard Sec. 2.1",
        description: "Отклонена криптопроверка документа: неверный профиль ГОСТ Стрибог, формат МЧД не равен 003, доверенность отозвана в ЦПРР или Rust NIF не защищён от паники через Gleamler",
      ),
    )),
  )

  None
}

/// Контроль 3-уровневой песочницы ИИ-сотрудников (Wasm / srt / Firecracker MicroVM) по стандарту ISO/IEC 42001:2023 (ISO42001-SANDBOX-TIER-ISOLATION)
pub fn verify_ai_sandbox_tier_isolation(
  sandbox_tier: Int,
  cold_start_ms: Int,
  max_tier_cold_start_ms: Int,
  host_kernel_shared_docker: Bool,
  network_egress_denied: Bool,
) -> Option(FrontierViolation) {
  let invalid_sandbox =
    sandbox_tier < 1
    || sandbox_tier > 3
    || cold_start_ms <= 0
    || max_tier_cold_start_ms > 150
    || cold_start_ms > max_tier_cold_start_ms
    || host_kernel_shared_docker
    || !network_egress_denied

  use <- bool.guard(
    when: invalid_sandbox,
    return: Some(DocGraphViolation(
      detail: "ai_sandbox_isolation_breach (tier="
        <> int.to_string(sandbox_tier)
        <> ", start="
        <> int.to_string(cold_start_ms)
        <> "ms/"
        <> int.to_string(max_tier_cold_start_ms)
        <> "ms)",
      normative: NormativeRef(
        regulation_code: "ISO42001-SANDBOX-TIER-ISOLATION",
        clause: "ISO/IEC 42001:2023 Sec. 4.3 (Wasmtime / Anthropic srt / Firecracker MicroVM Isolation)",
        description: "Нарушена изоляция песочницы цифрового сотрудника: запрещено использование стандартного Docker с общим ядром хоста, открыт внешний сетевой доступ или превышен бюджет холодного старта (150 мс)",
      ),
    )),
  )

  None
}
