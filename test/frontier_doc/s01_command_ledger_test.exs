defmodule FrontierDoc.S01CommandLedgerTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Registry.{CommandLedger, DocumentRegistry}
  alias FrontierDoc.Web.Router

  @moduledoc """
  Канон №729/693: processed_commands → payload_sha256 → version в чистом ExUnit.
  """

  setup do
    CommandLedger.ensure_tables()
    :ok = DocumentRegistry.ensure_table()
    :ok
  end

  defp doc(id) do
    %{
      "doc_id" => id,
      "status" => "draft",
      "amount" => 100,
      "pii_token" => "pii_tok_0000000000000001",
      "parent_amount" => 1_000_000,
      "children" => [],
      "context_sha256" =>
        DocumentRegistry.context_sha256(%{
          parent_doc_id: "parent",
          parent_status: "broadcasted",
          parent_amount: 1_000_000,
          parent_legal_hold: false,
          active_mchd_003_fp: "mchd",
          children: []
        })
    }
  end

  # Тот же канонический контекст, что собирает doc/1: expected_context_sha256
  # обязан совпадать, иначе переход отклоняется CONTEXT_SHA256_MISMATCH.
  defp context_sha256_of(_id) do
    DocumentRegistry.context_sha256(%{
      parent_doc_id: "parent",
      parent_status: "broadcasted",
      parent_amount: 1_000_000,
      parent_legal_hold: false,
      active_mchd_003_fp: "mchd",
      children: []
    })
  end

  defp send_transition(id, command) do
    conn(:post, "/api/registry/documents/#{id}/transition", Jason.encode!(command))
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Router.call([])
  end

  defp base_command(id, cid, extra \\ %{}) do
    %{
      "command_id" => cid,
      "doc_id" => id,
      "from_status" => "draft",
      "to_status" => "broadcasted",
      "actor_id" => "ledger_actor",
      "expected_context_sha256" => context_sha256_of(id),
      "command" => "sign"
    }
    |> Map.merge(extra)
  end

  setup do
    {:ok, _} =
      DocumentRegistry.put_actor(%{
        actor_id: "ledger_actor",
        actor_trust_level: "human_verified",
        role: "owner",
        mchd_003_fp: String.duplicate("0", 64)
      })

    :ok
  end

  test "повтор того же command_id с тем же payload → 200 idempotent_replay" do
    id = "idem_#{System.unique_integer([:positive])}"
    {:ok, _} = DocumentRegistry.put_document(doc(id))
    cid = "cmd_#{System.unique_integer([:positive])}"
    cmd = base_command(id, cid)

    first = send_transition(id, cmd)
    assert first.status == 200
    refute String.contains?(first.resp_body, "idempotent_replay")

    second = send_transition(id, cmd)
    assert second.status == 200
    body = Jason.decode!(second.resp_body)
    assert body["idempotent_replay"] == true
    assert body["reason_code"] == "OK"
  end

  test "тот же command_id с другим payload → 409 IDEMPOTENCY_PAYLOAD_MISMATCH" do
    id = "mismatch_#{System.unique_integer([:positive])}"
    {:ok, _} = DocumentRegistry.put_document(doc(id))
    cid = "cmd_#{System.unique_integer([:positive])}"

    assert send_transition(id, base_command(id, cid)).status == 200

    changed = send_transition(id, base_command(id, cid, %{"to_status" => "cancelled"}))
    assert changed.status == 409
    assert Jason.decode!(changed.resp_body)["error"] == "IDEMPOTENCY_PAYLOAD_MISMATCH"
  end

  test "expected_version не совпадает → 409 VERSION_CONFLICT, ключ освобождён" do
    id = "ver_#{System.unique_integer([:positive])}"
    {:ok, _} = DocumentRegistry.put_document(doc(id))
    cid = "cmd_#{System.unique_integer([:positive])}"

    resp = send_transition(id, base_command(id, cid, %{"expected_version" => 7}))
    assert resp.status == 409
    assert Jason.decode!(resp.resp_body)["error"] == "VERSION_CONFLICT"

    # тот же command_id теперь проходит со правильной версией
    ok = send_transition(id, base_command(id, cid, %{"expected_version" => 0}))
    assert ok.status == 200
  end

  test "in-flight повтор → 409 COMMAND_IN_FLIGHT" do
    id = "flight_#{System.unique_integer([:positive])}"
    cid = "cmd_#{System.unique_integer([:positive])}"
    hash = CommandLedger.payload_sha256(base_command(id, cid))

    assert {:fresh, 0} = CommandLedger.acquire(id, cid, hash, nil)

    assert {:error, :command_in_flight, 409, "COMMAND_IN_FLIGHT"} =
             CommandLedger.acquire(id, cid, hash, nil)

    CommandLedger.release(cid)
  end
end
