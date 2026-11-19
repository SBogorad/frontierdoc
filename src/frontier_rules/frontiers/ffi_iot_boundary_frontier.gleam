//// Фронтир 16: Защита FFI-границы («Types Move Bugs to Boundaries»), верификация бортовых кадров
//// микроконтроллеров AtomVM/ESP32 (проект Orbital) и паритет целевых платформ без дрейфа `@target`
//// (по материалам интервью создателя Gleam Луи Пилфолда в подкасте BEAM There, Done That с Франческо Чезарини).
//// Проверяет 3 строгих инварианта:
//// 1) `GLEAM-FFI-BOUNDARY-GUARD`: Принцип Саймона Пейтона Джонса и Луи Пилфолда («Типы вытесняют ошибки на границы FFI»):
////    любой внешний пакет из Elixir/Erlang FFI или сети обязан пройти проверку версии схемы, размера и тега декодера до входа в чистое ядро;
//// 2) `ATOMVM-EMBEDDED-TELEMETRY-FRAME`: Верификация бинарных телеметрических кадров от бортовых микроконтроллеров ESP32 (AtomVM / Orbital)
////    автономных самоходных вагонов (стартовый байт `0xFD` = 253, контрольная сумма CRC и лимит кучи `<= 65536` байт);
//// 3) `GLEAM-TARGET-PARITY-NO-CFG-DRIFT`: Запрет расхождения сигнатур между целевыми компиляторами (`erlang`, `javascript`, `atomvm`)
////    без злоупотребления условной компиляцией `@target`.

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Принцип Саймона Пейтона Джонса / Луи Пилфолда: защита границы FFI (@external / untrusted wire bytes) (GLEAM-FFI-BOUNDARY-GUARD)
pub fn verify_ffi_boundary_envelope(
  boundary_id: String,
  schema_version: Int,
  payload_bytes: Int,
  max_frame_bytes: Int,
  verified_decoder_tag: Bool,
) -> Option(FrontierViolation) {
  let invalid_boundary =
    schema_version < 1
    || payload_bytes <= 0
    || max_frame_bytes < 64
    || payload_bytes > max_frame_bytes
    || !verified_decoder_tag

  use <- bool.guard(
    when: invalid_boundary,
    return: Some(DocGraphViolation(
      detail: "untrusted_ffi_boundary_payload ("
        <> boundary_id
        <> ": schema_v="
        <> int.to_string(schema_version)
        <> ", bytes="
        <> int.to_string(payload_bytes)
        <> "/"
        <> int.to_string(max_frame_bytes)
        <> ")",
      normative: NormativeRef(
        regulation_code: "GLEAM-FFI-BOUNDARY-GUARD",
        clause: "Gleam FFI Boundary Soundness Standard (Peyton Jones / Pilfold Principle Sec. 4.1)",
        description: "Заблокирован невалидированный внешний пакет на границе FFI (@external): нарушение схемы декодера или лимита размера кадра",
      ),
    )),
  )

  None
}

/// Проверка бортового кадра телеметрии микроконтроллера ESP32 под управлением AtomVM / Orbital (ATOMVM-EMBEDDED-TELEMETRY-FRAME)
pub fn verify_atomvm_embedded_telemetry_frame(
  wagon_mcu_id: String,
  frame_magic_byte: Int,
  heap_used_bytes: Int,
  max_atomvm_heap_bytes: Int,
  crc_valid: Bool,
) -> Option(FrontierViolation) {
  let corrupt_mcu_frame =
    frame_magic_byte != 253
    || heap_used_bytes <= 0
    || max_atomvm_heap_bytes > 65_536
    || heap_used_bytes > max_atomvm_heap_bytes
    || !crc_valid

  use <- bool.guard(
    when: corrupt_mcu_frame,
    return: Some(DocGraphViolation(
      detail: "atomvm_esp32_telemetry_rejected ("
        <> wagon_mcu_id
        <> ": magic="
        <> int.to_string(frame_magic_byte)
        <> ", heap="
        <> int.to_string(heap_used_bytes)
        <> "/"
        <> int.to_string(max_atomvm_heap_bytes)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ATOMVM-EMBEDDED-TELEMETRY-FRAME",
        clause: "AtomVM / Orbital Embedded BEAM Telemetry Profile Sec. 2.3 (ESP32 64KB Heap Envelope)",
        description: "Отклонён повреждённый бинарный кадр бортового микроконтроллера AtomVM/ESP32 автономного вагона или превышен бюджет памяти 64 КБ",
      ),
    )),
  )

  None
}

/// Контроль идентичности контрактов между компиляцией в Erlang BEAM, JavaScript (Lustre) и AtomVM (GLEAM-TARGET-PARITY-NO-CFG-DRIFT)
pub fn verify_multi_target_signature_parity(
  module_name: String,
  erlang_exports_count: Int,
  js_exports_count: Int,
  atomvm_exports_count: Int,
  divergent_target_signatures: Int,
) -> Option(FrontierViolation) {
  let target_drift =
    erlang_exports_count <= 0
    || erlang_exports_count != js_exports_count
    || erlang_exports_count != atomvm_exports_count
    || divergent_target_signatures != 0

  use <- bool.guard(
    when: target_drift,
    return: Some(DocGraphViolation(
      detail: "gleam_target_cfg_drift ("
        <> module_name
        <> ": erl="
        <> int.to_string(erlang_exports_count)
        <> ", js="
        <> int.to_string(js_exports_count)
        <> ", atomvm="
        <> int.to_string(atomvm_exports_count)
        <> ", drift="
        <> int.to_string(divergent_target_signatures)
        <> ")",
      normative: NormativeRef(
        regulation_code: "GLEAM-TARGET-PARITY-NO-CFG-DRIFT",
        clause: "Gleam Multi-Target Deterministic Parity Rule Sec. 1.2 (No @target API Divergence)",
        description: "Обнаружен дрейф сигнатур публичного API нормативного модуля между целевыми платформами Erlang BEAM, JavaScript и AtomVM",
      ),
    )),
  )

  None
}
