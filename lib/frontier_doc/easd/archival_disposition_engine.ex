defmodule FrontierDoc.EASD.ArchivalDispositionEngine do
  @moduledoc """
  Движок архивного делопроизводства, экспертизы ценности документов (ЭПК), годовых разделов описей дел
  постоянного/долговременного хранения и Актов о выделении к уничтожению документов с истекшими сроками хранения
  по Разделу 6 Типового регламента СЭД (ГОСТ Р 7.0.97-2016 / ISO 15489) и ISO 15489 (Релиз v31, Фронтир №26).
  Вызывает `archival_transfer_and_destruction_act_frontier.gleam` через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Верифицирует архивное списание, протокол ЭПК, отсутствие запретов Legal Hold и хэш-сверку описей дел (Фронтир #26)"
  def evaluate_archival_disposition(params \\ %{}) do
    delo_index = Map.get(params, :delo_index, "02-11 (Телеграммы по безопасности движения 2020 г.)")
    elapsed_years = Map.get(params, :elapsed_retention_years, 6)
    normative_years = Map.get(params, :normative_retention_years, 5)
    is_permanent = Map.get(params, :is_permanent_storage, false)

    act_id = Map.get(params, :act_id, "АКТ-УНИЧТ-Дирекция-Восток-2026-019")
    epk_signed = Map.get(params, :epk_protocol_signed, true)
    open_resolutions = Map.get(params, :open_control_resolutions, 0)
    legal_hold = Map.get(params, :legal_hold_active, false)

    inventory_id = Map.get(params, :inventory_id, "ОПИСЬ-ПОСТ-01-04-2026")
    inventory_units = Map.get(params, :inventory_units_count, 48)
    verified_units = Map.get(params, :verified_hash_units_count, 48)
    archivist_ukep = Map.get(params, :archivist_ukep_signed, true)

    gate_res =
      FrontierGate.verify_archival_epk_destruction_gate(
        delo_index,
        elapsed_years,
        normative_years,
        is_permanent,
        act_id,
        epk_signed,
        open_resolutions,
        legal_hold,
        inventory_id,
        inventory_units,
        verified_units,
        archivist_ukep
      )

    %{
      retention_expiry_check: %{
        delo_index: delo_index,
        elapsed_retention_years: elapsed_years,
        normative_retention_years: normative_years,
        is_permanent_storage: is_permanent
      },
      epk_destruction_act: %{
        act_id: act_id,
        epk_protocol_signed: epk_signed,
        open_control_resolutions: open_resolutions,
        legal_hold_active: legal_hold
      },
      archival_inventory_handover: %{
        inventory_id: inventory_id,
        inventory_units_count: inventory_units,
        verified_hash_units_count: verified_units,
        archivist_ukep_signed: archivist_ukep
      },
      frontier_26_status: gate_res
    }
  end
end
