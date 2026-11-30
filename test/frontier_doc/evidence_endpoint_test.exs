defmodule FrontierDoc.EvidenceEndpointTest do
  @moduledoc """
  v65.1.0: read-only выгрузка «Арбитражного пакета доказательств» по `doc_id`
  через `GET /api/audit/evidence/:doc_id` (модуль Hermes de969b3).
  """
  use ExUnit.Case, async: false
  import Plug.Test
  alias FrontierDoc.Web.Router

  @opts Router.init([])

  test "GET /api/audit/evidence/:doc_id отдаёт 404 Fail-Closed для неизвестного документа" do
    conn = conn(:get, "/api/audit/evidence/does-not-exist-xyz") |> Router.call(@opts)

    assert conn.status == 404
    assert Jason.decode!(conn.resp_body)["error"] == "EVIDENCE_DOC_NOT_FOUND"
  end

  test "GET /api/audit/evidence/:doc_id отдаёт 200 ZIP-пакет с паспортом и контрольным хешем" do
    # Идемпотентное сидирование без reset_state: не пересекаемся с фоновой
    # загрузкой демо-набора при старте приложения (гонка на пустом state).
    _ = FrontierDoc.Dispatch.SeedDemo.seed!()
    doc = wait_for_document("DIR-UIC406-709-A")
    assert is_map(doc), "демо-документ DIR-UIC406-709-A не появился"

    conn = conn(:get, "/api/audit/evidence/DIR-UIC406-709-A") |> Router.call(@opts)

    assert conn.status == 200
    assert {:ok, files} = :zip.unzip(conn.resp_body, [:memory])
    names = Enum.map(files, fn {name, _data} -> to_string(name) end)

    assert "manifest.json" in names
    assert "document.json" in names
    assert "mandate.json" in names
    assert "wal_segment.json" in names
    assert "bundle.sha256" in names
  end

  defp wait_for_document(doc_id, attempts \\ 100) do
    case FrontierDoc.Dispatch.DocumentActor.get_document_status(doc_id) do
      nil when attempts > 0 ->
        Process.sleep(20)
        wait_for_document(doc_id, attempts - 1)

      doc ->
        doc
    end
  end
end
