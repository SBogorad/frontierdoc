defmodule FrontierDoc.Web.V57RouterTest do
  use ExUnit.Case, async: false

  import Plug.Test
  import Plug.Conn

  alias FrontierDoc.Web.Router

  setup do
    prev_tokens = System.get_env("FRONTIERDOC_API_TOKENS")
    prev_ai_roles = System.get_env("FRONTIERDOC_V57_AI_ROLES")
    prev_anon = Application.get_env(:frontier_doc, :allow_anonymous_api)
    Application.put_env(:frontier_doc, :allow_anonymous_api, false)
    token_value = "v57-test-token" <> ":" <> "laplace"
    System.put_env("FRONTIERDOC_API_TOKENS", token_value)
    System.put_env("FRONTIERDOC_V57_AI_ROLES", "laplace")

    on_exit(fn ->
      case prev_anon do
        nil -> Application.delete_env(:frontier_doc, :allow_anonymous_api)
        value -> Application.put_env(:frontier_doc, :allow_anonymous_api, value)
      end

      for {name, value} <- [{"FRONTIERDOC_API_TOKENS", prev_tokens}, {"FRONTIERDOC_V57_AI_ROLES", prev_ai_roles}] do
        case value do
          nil -> System.delete_env(name)
          other -> System.put_env(name, other)
        end
      end
    end)

    :ok
  end

  test "dogfooding registry answers with a clean JSON list" do
    conn =
      conn(:get, "/api/v1/dogfooding/documents?status=all")
      |> put_req_header("authorization", "Bearer v57-test-token")
      |> Router.call([])

    assert conn.status == 200
    assert %{"documents" => documents} = Jason.decode!(conn.resp_body)
    assert is_list(documents)
  end

  test "comment author_kind follows the verified bearer role, not the JSON body" do
    body = Jason.encode!(%{"doc_id" => "DOC-V57-A", "text" => "test-comment", "author_kind" => "human"})

    conn =
      conn(:post, "/api/v1/dogfooding/documents/DOC-V57-A/discussions", body)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer v57-test-token")
      |> Router.call([])

    assert conn.status == 201
    payload = Jason.decode!(conn.resp_body)
    comment = payload["comment"]
    assert comment["author_kind"] == "ai_agent"
    assert comment["author_role"] == "laplace"
  end
end
