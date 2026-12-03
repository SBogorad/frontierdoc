defmodule FrontierDoc.EASD.SmartNormativeDagEngine do
  @moduledoc """
  Движок SMART-распоряжений, автоматической каскадной отмены устаревших нормативных актов
  и выверки числовых параметров текста документа с JSON-пакетом диспетчерского центра / АСОУ (Распоряжение Корпорация «Синтез» SMART-Стандарт).
  Вызывает Фронтир #21 (`smart_normative_dag_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Верифицирует SMART-распоряжение, каскадную отмену старого акта и совпадение параметров текста и JSON"
  def evaluate_smart_normative_dag(params \\ %{}) do
    new_doc_id = Map.get(params, :new_doc_id, "РАСП-ДИРЕКЦИЯ-ВОСТОК-2026-805/р")
    replaces_existing = Map.get(params, :replaces_existing_doc, true)
    old_active = Map.get(params, :old_doc_still_active, false)
    superseded_archived = Map.get(params, :superseded_archived, true)

    metric_code = Map.get(params, :station_or_metric_code, "СТ-ДЕПО-02")
    text_param_x10 = Map.get(params, :text_param_x10, 805)
    json_param_x10 = Map.get(params, :json_param_x10, 805)

    total_refs = Map.get(params, :total_cross_refs, 4)
    revoked_refs = Map.get(params, :revoked_cross_refs_count, 0)

    gate_res =
      FrontierGate.verify_smart_normative_dag_gate(
        new_doc_id,
        replaces_existing,
        old_active,
        superseded_archived,
        metric_code,
        text_param_x10,
        json_param_x10,
        total_refs,
        revoked_refs
      )

    %{
      new_doc_id: new_doc_id,
      supersede_cascade: %{
        replaces_existing_doc: replaces_existing,
        old_doc_still_active: old_active,
        superseded_archived: superseded_archived
      },
      parameter_parity: %{
        station_or_metric_code: metric_code,
        text_param_x10: text_param_x10,
        json_param_x10: json_param_x10,
        exact_match: text_param_x10 == json_param_x10
      },
      cross_references: %{
        total_cross_refs: total_refs,
        revoked_cross_refs_count: revoked_refs
      },
      frontier_21_status: gate_res
    }
  end
end
