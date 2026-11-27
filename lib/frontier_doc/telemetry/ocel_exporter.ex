defmodule FrontierDoc.Telemetry.OcelExporter do
  alias FrontierDoc.AuditChain.Order

  @moduledoc """
  Экспортёр объектно-центричного журнала событий (OCEL 2.0 JSON Standard).
  Связывает объекты 4 типов (`document`, `province_unit`, `official_actor`, `corridor`)
  с событиями прохождения Фронтира Gleam, веерной рассылки и квитирования,
  обеспечивая ссылочную целостность всех objectId.
  """

  @doc "Формирует валидную структуру OCEL 2.0 из текущего состояния документов и цепочки Меркла"
  def export_ocel2_json(documents, audit_log) do
    object_types = [
      %{
        name: "document",
        attributes: [
          %{name: "title", type: "string"},
          %{name: "amount_sesterces", type: "integer"},
          %{name: "status", type: "string"}
        ]
      },
      %{name: "province_unit", attributes: [%{name: "unit_code", type: "string"}]},
      %{
        name: "official_actor",
        attributes: [%{name: "actor_name", type: "string"}, %{name: "actor_kind", type: "string"}]
      },
      %{name: "corridor", attributes: [%{name: "corridor_name", type: "string"}]}
    ]

    event_types = [
      %{
        name: "DISPATCH_APPROVED",
        attributes: [%{name: "entry_hash", type: "string"}, %{name: "prev_hash", type: "string"}]
      },
      %{
        name: "FRONTIER_QUARANTINED",
        attributes: [%{name: "entry_hash", type: "string"}, %{name: "codes", type: "string"}]
      },
      %{name: "PROVINCE_RECEIPT_ACKNOWLEDGED", attributes: [%{name: "entry_hash", type: "string"}]},
      %{name: "PROVINCE_RECEIPT_DISPUTED", attributes: [%{name: "entry_hash", type: "string"}]}
    ]

    now_iso = DateTime.utc_now() |> DateTime.to_iso8601()

    doc_objects =
      Enum.map(documents, fn d ->
        %{
          id: "doc:" <> to_string(d.doc_id),
          type: "document",
          attributes: [
            %{name: "title", value: d.title, time: now_iso},
            %{name: "amount_sesterces", value: d.amount_sesterces, time: now_iso},
            %{name: "status", value: to_string(d.status), time: now_iso}
          ]
        }
      end)

    unit_objects =
      ["ROME-HQ", "ROME-DISPATCH", "PROV-GALLIA", "PROV-HISPANIA", "PROV-SYRIA", "PROV-AEGYPTUS"]
      |> Enum.map(fn u ->
        %{
          id: "unit:" <> u,
          type: "province_unit",
          attributes: [%{name: "unit_code", value: u, time: now_iso}]
        }
      end)

    actor_objects =
      audit_log
      |> Enum.uniq_by(&Map.get(&1, :actor))
      |> Enum.map(fn entry ->
        %{
          id: "actor:" <> to_string(Map.get(entry, :actor, "unknown")),
          type: "official_actor",
          attributes: [
            %{name: "actor_name", value: to_string(Map.get(entry, :actor, "unknown")), time: now_iso},
            %{name: "actor_kind", value: to_string(Map.get(entry, :actor_kind, "human")), time: now_iso}
          ]
        }
      end)

    corridor_objects =
      documents
      |> Enum.map(fn d -> get_in(d, [:payload, :corridor]) end)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.map(fn c ->
        %{
          id: "corridor:" <> to_string(c),
          type: "corridor",
          attributes: [%{name: "corridor_name", value: to_string(c), time: now_iso}]
        }
      end)

    # v63.1.0: единая нормализация порядка (любое направление входа, legacy без :seq).
    events =
      audit_log
      |> Order.normalize()
      |> Enum.map(fn entry ->
        iso_time =
          entry
          |> entry_time_ms()
          |> DateTime.from_unix!(:millisecond)
          |> DateTime.to_iso8601()

        relationships = [
          %{objectId: "doc:" <> to_string(Map.get(entry, :doc_id, "unknown")), qualifier: "subject_document"},
          %{objectId: "actor:" <> to_string(Map.get(entry, :actor, "unknown")), qualifier: "performed_by"}
        ]

        %{
          id: "evt:" <> to_string(Map.get(entry, :seq, "legacy")),
          type: Map.get(entry, :event, "UNKNOWN"),
          time: iso_time,
          attributes: [
            %{name: "entry_hash", value: Map.get(entry, :entry_hash, "")},
            %{name: "prev_hash", value: Map.get(entry, :prev_hash, "")},
            %{name: "payload_sha256", value: Map.get(entry, :payload_sha256, "")}
          ],
          relationships: relationships
        }
      end)

    %{
      ocelVersion: "2.0",
      objectTypes: object_types,
      eventTypes: event_types,
      objects: doc_objects ++ unit_objects ++ actor_objects ++ corridor_objects,
      events: events
    }
  end

  defp entry_time_ms(entry) do
    cond do
      Map.has_key?(entry, :timestamp_ms) -> Map.get(entry, :timestamp_ms)
      Map.has_key?(entry, :ts_unix) -> Map.get(entry, :ts_unix) * 1000
      true -> System.system_time(:millisecond)
    end
  end
end
