defmodule FrontierDoc.Security.S16AclAndDlpUtf8Test do
  @moduledoc """
  Hermes hardening packet (2026-12-10), deliberately separate from Zed's
  `security_audit_20261210_test.exs`.

  1. DLP must fail closed with 422 on invalid UTF-8, never raise ArgumentError.
  2. `/api/s16/analyze` must not hardcode `has_s01_access: true`: access is
     derived from the authenticated role, server-side mandate and real document.
  """

  use ExUnit.Case, async: false

  import Plug.Test, only: [conn: 3]
  import Plug.Conn, only: [put_req_header: 3]

  alias FrontierDoc.S16ProcessGraph.Domain.ProcessGraph, as: S16
  alias FrontierDoc.Web.Router
  alias FrontierDoc.Web.S01S16Store

  @token "s16-acl-test-token"
  @doc_id "doc-s16-acl-utf8"

  setup do
    prev_tokens = System.get_env("FRONTIERDOC_API_TOKENS")
    prev_auth = Application.get_env(:frontier_doc, :require_api_auth)
    prev_mandates = Application.get_env(:frontier_doc, :s01_mandates)

    System.put_env("FRONTIERDOC_API_TOKENS", @token <> ":tester")
    Application.put_env(:frontier_doc, :require_api_auth, true)
    Application.put_env(:frontier_doc, :s01_mandates, %{})

    on_exit(fn ->
      case prev_tokens do
        nil -> System.delete_env("FRONTIERDOC_API_TOKENS")
        value -> System.put_env("FRONTIERDOC_API_TOKENS", value)
      end

      case prev_auth do
        nil -> Application.delete_env(:frontier_doc, :require_api_auth)
        value -> Application.put_env(:frontier_doc, :require_api_auth, value)
      end

      case prev_mandates do
        nil -> Application.delete_env(:frontier_doc, :s01_mandates)
        value -> Application.put_env(:frontier_doc, :s01_mandates, value)
      end
    end)

    :ok
  end

  defp post_analyze(text) do
    conn(:post, "/api/s16/analyze", Jason.encode!(%{"doc_id" => @doc_id, "text" => text}))
    |> put_req_header("content-type", "application/json")
    |> put_req_header("authorization", "Bearer " <> @token)
    |> Router.call([])
  end

  test "DLP invalid UTF-8 returns 422 and never raises" do
    bad = <<255, 254, 65>>

    assert FrontierDoc.AiFirewall.contains_raw_pii?(bad) == true

    assert {:error, 422, "DLP_RAW_PII_REJECTED"} =
             S16.evaluate_guarded(has_s01_access: true, text: bad)
  end

  test "analyze without server-side mandate returns 404, not a bypass" do
    response = post_analyze("Ответственный <<PII:PERSON_01>>")

    assert response.status == 404

    assert Jason.decode!(response.resp_body)["error"]["code"] ==
             "DOCUMENT_ACCESS_DENIED_OR_NOT_FOUND"
  end

  test "with real document access, DLP green is 200 and raw PII is 422" do
    S01S16Store.put_doc(%{"doc_id" => @doc_id, "title" => "ACL probe"})
    Application.put_env(:frontier_doc, :s01_mandates, %{"tester" => true})

    green = post_analyze("Ответственный <<PII:PERSON_01>>")
    assert green.status == 200

    red = post_analyze("Employee SNILS 123-456-789 01 requires update")
    assert red.status == 422
    assert Jason.decode!(red.resp_body)["error"]["code"] == "DLP_RAW_PII_REJECTED"
  end
end
