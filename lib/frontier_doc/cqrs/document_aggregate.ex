defmodule FrontierDoc.CQRS.DocumentAggregate do
  alias FrontierDoc.AuditChain.Order

  @moduledoc """
  Декларативный CQRS / Event Sourcing агрегат электронного документа в парадигме `Commanded` / `AshCommanded`.
  Реализует:
  1) Разделение команд (Commands: `DispatchDocument`, `AcknowledgeReceipt`, `PlaceLegalHold`, `RevokeDocument`)
     и неизменяемых доменных событий (Domain Events);
  2) Защиту от одновременных мутаций через ядро Gleam (`CQRS-OCC-CONCURRENCY`);
  3) Каузальную трассировку (`command_id`, `causation_id`, `correlation_id` — `ES-CAUSATION-LINEAGE`);
  4) Машину времени (Time-Travel State Replay): воссоздание точного состояния любого документа
     на произвольный исторический момент (`replay_stream_up_to_seq/2`).
  """

  @gleam_cqrs :frontier_rules@frontiers@cqrs_event_sourcing_frontier

  defstruct [
    :doc_id,
    :title,
    :signer_name,
    :amount_sesterces,
    status: :uninitialized,
    legal_hold: false,
    stream_version: 0,
    acknowledged_units: [],
    disputed_units: [],
    last_command_id: nil,
    last_correlation_id: nil
  ]

  @doc "Проверяет оптимистичную блокировку (OCC) и каузальные метаданные команды через ядро Gleam"
  def verify_command_envelope(doc_id, expected_version, actual_version, meta) do
    cmd_id = Map.get(meta, :command_id, "")
    caus_id = Map.get(meta, :causation_id, "")
    corr_id = Map.get(meta, :correlation_id, "")

    occ_res = @gleam_cqrs.verify_optimistic_concurrency(to_string(doc_id), expected_version, actual_version)
    lin_res = @gleam_cqrs.verify_event_causation_lineage(to_string(cmd_id), to_string(caus_id), to_string(corr_id))

    case {occ_res, lin_res} do
      {:none, :none} -> :ok
      {{:some, v}, _} -> {:error, format_violation(v)}
      {_, {:some, v}} -> {:error, format_violation(v)}
    end
  end

  @doc "Чистая функция редукции события (Event Handler `apply/2` в стиле Commanded)"
  def apply_event(%__MODULE__{} = agg, event_entry) do
    next_vsn = agg.stream_version + 1
    # v63.1.0: точечный доступ заменён на Map.get — исторические записи WAL
    # могли не иметь :seq / :actor / :doc_id.
    seq = Map.get(event_entry, :seq)
    doc_id = Map.get(event_entry, :doc_id)

    base = %{
      agg
      | doc_id: agg.doc_id || doc_id,
        stream_version: next_vsn,
        last_command_id: Map.get(event_entry, :command_id, "CMD-#{seq}"),
        last_correlation_id: Map.get(event_entry, :correlation_id, "CORR-#{doc_id}")
    }

    case Map.get(event_entry, :event) do
      # Актор пишет DISPATCH_BROADCASTED; DISPATCH_APPROVED — имя из ранних сборок.
      event when event in ["DISPATCH_BROADCASTED", "DISPATCH_APPROVED"] ->
        %{base | status: :broadcasted, signer_name: Map.get(event_entry, :actor)}

      event when event in ["DISPATCH_QUARANTINED", "FRONTIER_QUARANTINED"] ->
        %{base | status: :quarantined, signer_name: Map.get(event_entry, :actor)}

      # Актор пишет PROVINCE_RECEIPT с решением в details; старые имена тоже поддерживаем.
      "PROVINCE_RECEIPT" ->
        case get_in(event_entry, [:details, :decision]) do
          :disputed ->
            %{base | disputed_units: Enum.uniq([Map.get(event_entry, :actor) | base.disputed_units])}

          _ ->
            %{base | acknowledged_units: Enum.uniq([Map.get(event_entry, :actor) | base.acknowledged_units])}
        end

      "PROVINCE_RECEIPT_ACKNOWLEDGED" ->
        %{base | acknowledged_units: Enum.uniq([Map.get(event_entry, :actor) | base.acknowledged_units])}

      "PROVINCE_RECEIPT_DISPUTED" ->
        %{base | disputed_units: Enum.uniq([Map.get(event_entry, :actor) | base.disputed_units])}

      "LEGAL_HOLD_PLACED" ->
        %{base | legal_hold: true}

      "LEGAL_HOLD_RELEASED" ->
        %{base | legal_hold: false}

      "DOCUMENT_REVOKED_CASCADE" ->
        %{base | status: :revoked}

      _ ->
        base
    end
  end

  @doc """
  Воссоздаёт состояние всех агрегатов путём проигрывания (Event Replay) потока событий
  вплоть до указанного порядкового номера `max_seq` (Time-Travel Audit).
  """
  def replay_audit_stream(audit_log, max_seq \\ :infinity) do
    # v63.1.0: принимает цепь в любом порядке (RAM newest-first из list_audit_log
    # или oldest-first из list_full_audit_log) и приводит к хронологическому:
    # legacy-записи без seq — первыми в исходном порядке, затем по seq.
    chronological =
      audit_log
      |> Order.normalize()
      |> Enum.filter(fn entry ->
        # При явном фильтре по max_seq позиция legacy-записи неизвестна — пропускаем.
        case max_seq do
          :infinity -> true
          _ -> is_integer(Map.get(entry, :seq)) and Map.get(entry, :seq) <= max_seq
        end
      end)

    aggregates_map =
      Enum.reduce(chronological, %{}, fn entry, acc ->
        doc_id = Map.get(entry, :doc_id)
        current_agg = Map.get(acc, doc_id, %__MODULE__{doc_id: doc_id})
        updated_agg = apply_event(current_agg, entry)
        Map.put(acc, doc_id, updated_agg)
      end)

    %{
      cqrs_engine: "AshCommanded / Commanded Declarative Projection v15",
      replayed_up_to_seq: max_seq,
      replayed_events_count: length(chronological),
      aggregates_count: map_size(aggregates_map),
      aggregates: Map.values(aggregates_map) |> Enum.map(&Map.from_struct/1)
    }
  end

  defp format_violation({:doc_graph_violation, detail, {:normative_ref, code, clause, desc}}) do
    %{
      violation_type: :doc_graph_violation,
      detail: detail,
      regulation_code: code,
      clause: clause,
      description: desc
    }
  end
end
