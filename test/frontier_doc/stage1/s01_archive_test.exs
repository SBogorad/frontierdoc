defmodule FrontierDoc.Stage1.S01ArchiveTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Web.{Router, S01S16Store}

  defp post_json(path, params) do
    conn(:post, path, Jason.encode!(params))
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Router.call([])
  end

  defp doc_id(name), do: "doc-#{name}-#{System.unique_integer([:positive])}"

  defp create(id) do
    conn = post_json("/api/s01/documents", %{"doc_id" => id, "title" => "Card"})
    assert conn.status == 201
    Jason.decode!(conn.resp_body)["data"]
  end

  defp code(conn), do: Jason.decode!(conn.resp_body)["error"]["code"]

  test "create returns draft document" do
    data = create(doc_id("create"))
    assert data["status"] == "draft"
    assert data["version"] == 1
  end

  test "delete returns 405 for unknown id" do
    conn = conn(:delete, "/api/s01/documents/doc-missing-#{System.unique_integer([:positive])}") |> Router.call([])

    assert conn.status == 405
    assert code(conn) == "PHYSICAL_DELETE_FORBIDDEN"
  end

  test "delete never removes stored document" do
    id = doc_id("nodelete")
    create(id)

    conn = conn(:delete, "/api/s01/documents/#{id}") |> Router.call([])

    assert conn.status == 405
    assert S01S16Store.get_doc(id)["doc_id"] == id
  end

  test "archive returns 200 and archived status" do
    id = doc_id("archive")
    create(id)

    conn = post_json("/api/s01/documents/#{id}/archive", %{"reason" => "retention"})

    assert conn.status == 200
    data = Jason.decode!(conn.resp_body)["data"]
    assert data["status"] == "archived"
    assert is_binary(data["archived_at"])
    assert S01S16Store.get_doc(id)["status"] == "archived"
  end

  test "restore returns 200 and draft status" do
    id = doc_id("restore")
    create(id)
    assert post_json("/api/s01/documents/#{id}/archive", %{"reason" => "retention"}).status == 200

    conn = post_json("/api/s01/documents/#{id}/restore", %{})

    assert conn.status == 200
    assert Jason.decode!(conn.resp_body)["data"]["status"] == "draft"
  end

  test "signed document archive immutable" do
    id = doc_id("signed")
    S01S16Store.put_doc(%{"doc_id" => id, "status" => "signed", "signed_by_human_mchd_003" => true, "version" => 7})

    conn = post_json("/api/s01/documents/#{id}/archive", %{"reason" => "retention"})

    assert conn.status == 409
    assert code(conn) == "SIGNED_DOCUMENT_IMMUTABLE"
    assert S01S16Store.get_doc(id)["status"] == "signed"
  end
end
