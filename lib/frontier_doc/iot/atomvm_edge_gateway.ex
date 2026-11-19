defmodule FrontierDoc.IoT.AtomVMEdgeGateway do
  @moduledoc """
  Шлюз приёма бортовой телеметрии от встраиваемых микроконтроллеров ESP32 под управлением AtomVM / проекта Orbital
  и верификации границы FFI (`@external` / бинарные кадры) по принципу Саймона Пейтона Джонса и Луи Пилфолда
  («Types move bugs to boundaries»).
  Сквозным образом вызывает Фронтир #16 (`ffi_iot_boundary_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Верифицирует внешний FFI-конверт, бинарный кадр бортового контроллера AtomVM/ESP32 вагона и паритет целевых платформ"
  def evaluate_atomvm_edge_frame(params \\ %{}) do
    boundary_id = Map.get(params, :boundary_id, "FFI-GATE-WAGON-94810234")
    schema_version = Map.get(params, :schema_version, 23)
    payload_bytes = Map.get(params, :payload_bytes, 512)
    max_frame_bytes = Map.get(params, :max_frame_bytes, 4096)
    verified_decoder_tag = Map.get(params, :verified_decoder_tag, true)

    wagon_mcu_id = Map.get(params, :wagon_mcu_id, "ESP32-ATOMVM-WAGON-94810234")
    frame_magic_byte = Map.get(params, :frame_magic_byte, 253)
    heap_used_bytes = Map.get(params, :heap_used_bytes, 28_672)
    max_atomvm_heap_bytes = Map.get(params, :max_atomvm_heap_bytes, 65_536)
    crc_valid = Map.get(params, :crc_valid, true)

    module_name = Map.get(params, :module_name, "frontier_rules/frontiers/convoy_platooning_frontier")
    erlang_exports = Map.get(params, :erlang_exports_count, 3)
    js_exports = Map.get(params, :js_exports_count, 3)
    atomvm_exports = Map.get(params, :atomvm_exports_count, 3)
    divergent_sigs = Map.get(params, :divergent_target_signatures, 0)

    gate_res =
      FrontierGate.verify_ffi_and_atomvm_boundary(
        boundary_id,
        schema_version,
        payload_bytes,
        max_frame_bytes,
        verified_decoder_tag,
        wagon_mcu_id,
        frame_magic_byte,
        heap_used_bytes,
        max_atomvm_heap_bytes,
        crc_valid,
        module_name,
        erlang_exports,
        js_exports,
        atomvm_exports,
        divergent_sigs
      )

    %{
      boundary_id: boundary_id,
      schema_version: schema_version,
      payload_bytes: payload_bytes,
      max_frame_bytes: max_frame_bytes,
      wagon_mcu_id: wagon_mcu_id,
      frame_magic_hex: "0x" <> Integer.to_string(frame_magic_byte, 16),
      atomvm_heap_used_bytes: heap_used_bytes,
      atomvm_heap_limit_bytes: max_atomvm_heap_bytes,
      atomvm_heap_utilization_pct: Float.round(heap_used_bytes / max(max_atomvm_heap_bytes, 1) * 100.0, 1),
      target_parity: %{
        module: module_name,
        erlang: erlang_exports,
        javascript_lustre: js_exports,
        atomvm_esp32: atomvm_exports,
        divergent_signatures: divergent_sigs
      },
      frontier_16_status: gate_res
    }
  end
end
