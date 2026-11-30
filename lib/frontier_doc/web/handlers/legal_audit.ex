defmodule FrontierDoc.Web.Handlers.LegalAudit do
  @moduledoc """
  Контур «Право и аудит»: выгрузка криптографического пакета доказательств
  (`/api/audit/export`), сторож валидности NLVK и теневая репетиция правил.

  Вынесен из `FrontierDoc.Web.Router` (v63, Hermes, шаг 2 разрезки) без
  изменения URL, методов, статус-кодов и формата ответов. Маршруты и
  plug-пайплайн остаются в роутере; здесь только тела обработчиков.
  """
  import Plug.Conn
  import FrontierDoc.Web.RouterHelpers
  alias FrontierDoc.Dispatch.DocumentActor

  @doc "GET /api/audit/export — документы, полная цепь Меркла и статус её целостности."
  def export(conn) do
    docs = DocumentActor.list_all_documents() |> normalize_documents_actor_kind()
    audit = DocumentActor.list_full_audit_log()
    {chain_status, chain_len, legacy_unverifiable} = DocumentActor.verify_audit_chain_detailed()

    bundle = %{
      exported_at: DateTime.utc_now() |> DateTime.to_iso8601(),
      system: "FrontierDoc v25 Unified Enterprise Открытая СЭД & BPMS",
      merkle_integrity: %{
        status: inspect(chain_status),
        blocks: chain_len,
        legacy_unverifiable_count: legacy_unverifiable
      },
      documents_count: length(docs),
      documents: docs,
      # list_full_audit_log возвращает цепь oldest-first (от genesis к последней),
      # как и export до разрезки (RAM newest-first + reverse).
      audit_chain: audit
    }

    json_resp(conn, 200, bundle)
  end

  @doc """
  GET /api/audit/evidence/:doc_id — 1-кликовая read-only выгрузка «Арбитражного
  пакета доказательств» (ZIP: manifest/document/mandate/wal_segment/bundle.sha256)
  по одному документу (v65.1.0, `FrontierDoc.AuditChain.EvidenceBundle`).
  """
  def evidence(conn) do
    doc_id = conn.path_params["doc_id"]

    case DocumentActor.get_document_status(doc_id) do
      nil ->
        json_resp(conn, 404, %{error: "EVIDENCE_DOC_NOT_FOUND"})

      document ->
        {status, _blocks, _legacy} = DocumentActor.verify_audit_chain_detailed()
        wal_entries = DocumentActor.list_full_audit_log()

        case FrontierDoc.AuditChain.EvidenceBundle.build(document, %{status: status}, %{}, wal_entries) do
          {:ok, bytes} ->
            conn
            |> put_resp_content_type("application/zip")
            |> put_resp_header("content-disposition", "attachment; filename=evidence-bundle.zip")
            |> send_resp(200, bytes)

          {:error, _reason, code} ->
            json_resp(conn, 500, %{error: code})
        end
    end
  end

  @doc """
  GET /api/audit/siem.jsonl — живой Merkle WAL в формате `siem_event_v1` JSONL (№368).

  Снимок цепи снимается одним O(1)-вызовом, полная цечь читается из `:disk_log`
  через `list_full_audit_log/1`. Несовместимые со схемой записи не молча
  отбрасываются: их число отдаётся в заголовке `X-Siem-Invalid`.
  """
  def siem_jsonl(conn) do
    snapshot = DocumentActor.audit_chain_snapshot()
    entries = DocumentActor.list_full_audit_log()
    {events, invalid} = FrontierDoc.Telemetry.SiemExporter.export(entries, snapshot)
    body = FrontierDoc.Telemetry.SiemExporter.to_jsonl(events)

    conn
    |> put_resp_content_type("application/x-ndjson; charset=utf-8")
    |> put_resp_header("x-siem-schema", "siem_event_v1")
    |> put_resp_header("x-siem-events", Integer.to_string(length(events)))
    |> put_resp_header("x-siem-invalid", Integer.to_string(length(invalid)))
    |> send_resp(200, body)
  end

  @doc "GET /api/legal/nlvk/watchdog — контур B: 5 классов аномалий нормативных записей, read-only."
  def nlvk_watchdog(conn) do
    result = FrontierDoc.Legal.NlvkValidityWatchdog.check()

    json_resp(conn, 200, %{
      status: to_string(result.status),
      counts: %{
        zombie_rule: Map.fetch!(result.counts, :zombie_rule),
        orphan_rule: Map.fetch!(result.counts, :orphan_rule),
        temporal_collision: Map.fetch!(result.counts, :temporal_collision),
        supersede_gap: Map.fetch!(result.counts, :supersede_gap),
        regulatory_lag_alert: Map.fetch!(result.counts, :regulatory_lag_alert)
      },
      affected_codes: result.affected_codes,
      checked_at_utc: result.checked_at_utc
    })
  end

  @doc "POST /api/legal/nlvk/shadow_rehearsal — контур B: Diff(A, B) на Golden Corpus без мутации боевого состояния."
  def shadow_rehearsal(conn) do
    params = conn.body_params
    package_id = Map.get(params, "candidate_package_id")
    rules = Map.get(params, "rules")

    case {package_id, rules} do
      {package_id, rules} when is_binary(package_id) and byte_size(package_id) > 0 and is_list(rules) ->
        case FrontierDoc.Legal.ShadowRehearsalEngine.run(package_id, rules) do
          {:ok, result} ->
            json_resp(conn, 200, result)

          {:error, :invalid_rules} ->
            json_resp(conn, 400, %{
              error: "INVALID_RULES",
              detail: "rules must be a non-empty array of normative candidates"
            })
        end

      _ ->
        json_resp(conn, 400, %{
          error: "INVALID_REQUEST",
          detail: "candidate_package_id (string) and non-empty rules[] are required"
        })
    end
  end
end
