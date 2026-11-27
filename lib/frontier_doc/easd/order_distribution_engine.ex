defmodule FrontierDoc.EASD.OrderDistributionEngine do
  @moduledoc """
  Движок каскадной отправки (рассылки) подписанных распоряжений, сверки визового и подписанного
  экземпляров и контроля Указателя рассылки Открытая СЭД Корпорация «Синтез» (Типовой регламент СЭД пп. 2.61–2.63, 4.34, 5.39
  и Регламент оперативного согласования SLA).
  Вызывает Фронтир #19 (`order_distribution_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Проверяет предотправочный шлюз каскадной рассылки распоряжения в Открытая СЭД"
  def evaluate_distribution_gate(params \\ %{}) do
    doc_id = Map.get(params, :doc_id, "РАСП-2026-SLA-ORD")
    visa_hash = Map.get(params, :visa_exemplar_hash, "GOST3411-STREEBOG256-9F86D081884C7D65")
    signed_hash = Map.get(params, :signed_exemplar_hash, "GOST3411-STREEBOG256-9F86D081884C7D65")
    post_edits = Map.get(params, :post_visa_edits_count, 0)

    recipients_count = Map.get(params, :recipient_units_count, 6)
    mandatory_included = Map.get(params, :mandatory_units_included, true)
    valid_routing_idx = Map.get(params, :has_valid_routing_index, true)

    is_restricted = Map.get(params, :is_restricted_access, true)
    min_rank = Map.get(params, :min_recipient_clearance_rank, 3)
    req_rank = Map.get(params, :required_clearance_rank, 3)
    ext_unverified = Map.get(params, :external_unverified_recipients, 0)

    gate_res =
      FrontierGate.verify_order_distribution_gate(
        doc_id,
        visa_hash,
        signed_hash,
        post_edits,
        recipients_count,
        mandatory_included,
        valid_routing_idx,
        is_restricted,
        min_rank,
        req_rank,
        ext_unverified
      )

    %{
      doc_id: doc_id,
      exemplar_verification: %{
        visa_exemplar_hash: visa_hash,
        signed_exemplar_hash: signed_hash,
        post_visa_edits_count: post_edits,
        exemplars_identical: visa_hash == signed_hash and post_edits == 0
      },
      distribution_list: %{
        recipient_units_count: recipients_count,
        mandatory_units_included: mandatory_included,
        has_valid_routing_index: valid_routing_idx,
        target_units: [
          "ЦД",
          "ДЛ-02",
          "ОЦ-2 (Дирекция-Восток)",
          "Узел Северный-Синтез 90100",
          "Узел Западный-Хаб 90200",
          "ПД-1"
        ]
      },
      restricted_access_gate: %{
        is_restricted_access: is_restricted,
        min_recipient_clearance_rank: min_rank,
        required_clearance_rank: req_rank,
        external_unverified_recipients: ext_unverified
      },
      frontier_19_status: gate_res
    }
  end
end
