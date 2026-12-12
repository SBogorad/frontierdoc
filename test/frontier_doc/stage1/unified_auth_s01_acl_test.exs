defmodule FrontierDoc.Stage1.UnifiedAuthS01AclTest do
  @moduledoc """
  Aegis Directive v3 (§2): единая auth-шина Stage1 (/api/auth/login Cookie+CSRF
  и Stage1 Bearer) + /api/s01/documents, /api/messages/*, /api/s16/* с честным
  двухпользовательским ACL (P1 200 / P2 404 anti-enumeration) и 100% обратной
  совместимостью с legacy FRONTIERDOC_API_TOKENS.
  """

  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Stage1.Store
  alias FrontierDoc.Web.{Router, S01S16Store}

  @legacy_token "v3-legacy-mandate-token"

  setup do
    Store.reset()
    prev_anon = Application.get_env(:frontier_doc, :allow_anonymous_api)
    prev_env_anon = System.get_env("FRONTIERDOC_ALLOW_ANONYMOUS_API")
    prev_tokens = System.get_env("FRONTIERDOC_API_TOKENS")

    # R-2 Waiver (Aegis, v3): on_exit регистрируется ДО мутации env, чтобы сбой
    # в Store.register/1 не оставлял allow_anonymous_api=false и токены
    # последующим тестам (иначе 26 каскадных 401 в чужих модулях).
    on_exit(fn ->
      if is_nil(prev_anon) do
        Application.delete_env(:frontier_doc, :allow_anonymous_api)
      else
        Application.put_env(:frontier_doc, :allow_anonymous_api, prev_anon)
      end

      if is_nil(prev_env_anon) do
        System.delete_env("FRONTIERDOC_ALLOW_ANONYMOUS_API")
      else
        System.put_env("FRONTIERDOC_ALLOW_ANONYMOUS_API", prev_env_anon)
      end

      if is_nil(prev_tokens) do
        System.delete_env("FRONTIERDOC_API_TOKENS")
      else
        System.put_env("FRONTIERDOC_API_TOKENS", prev_tokens)
      end
    end)

    Application.put_env(:frontier_doc, :allow_anonymous_api, false)
    System.delete_env("FRONTIERDOC_ALLOW_ANONYMOUS_API")
    System.put_env("FRONTIERDOC_API_TOKENS", "#{@legacy_token}:tester:legacy-alice:1")

    {:ok, _p1} =
      Store.register(%{
        "user_id" => "u-p1",
        "login" => "p01",
        "password" => "password-p1",
        "role" => "editor",
        "display_name" => "Пользователь 1"
      })

    {:ok, _p2} =
      Store.register(%{
        "user_id" => "u-p2",
        "login" => "p02",
        "password" => "password-p2",
        "role" => "member",
        "display_name" => "Пользователь 2"
      })

    {:ok, _ga} =
      Store.register(%{
        "user_id" => "u-gadmin",
        "login" => "gadmin",
        "password" => "password-ga",
        "role" => "group_admin",
        "display_name" => "Админ группы"
      })

    :ok
  end

  defp login_cookie_headers(login, password) do
    conn =
      conn(:post, "/api/auth/login", Jason.encode!(%{"login" => login, "password" => password}))
      |> put_req_header("content-type", "application/json")
      |> Router.call([])

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    csrf = body["data"]["csrf_token"]
    assert is_binary(csrf) and byte_size(csrf) > 0

    session_cookie =
      conn
      |> get_resp_header("set-cookie")
      |> Enum.find_value(fn raw ->
        case Regex.run(~r/frontierdoc_session=([^;]+)/, raw) do
          [_, val] -> val
          _ -> nil
        end
      end)

    assert is_binary(session_cookie) and byte_size(session_cookie) > 0

    [
      {"cookie", "frontierdoc_session=#{session_cookie}; frontierdoc_csrf=#{csrf}"},
      {"x-csrf-token", csrf}
    ]
  end

  defp call_json(method, path, body, headers) do
    c =
      if is_nil(body) do
        conn(method, path)
      else
        conn(method, path, Jason.encode!(body))
        |> put_req_header("content-type", "application/json")
      end

    Enum.reduce(headers, c, fn {k, v}, acc -> put_req_header(acc, k, v) end)
    |> Router.call([])
  end

  test "Stage1 Cookie+CSRF login creates and reads own S-01 doc (201/200), P2 gets honest 404" do
    p1_headers = login_cookie_headers("p01", "password-p1")
    p2_headers = login_cookie_headers("p02", "password-p2")

    doc_id = "doc-v3-acl-#{System.unique_integer([:positive])}"

    created =
      call_json(
        :post,
        "/api/s01/documents",
        %{"doc_id" => doc_id, "title" => "Приказ P1", "body" => "Текст P1"},
        p1_headers
      )

    assert created.status == 201
    created_data = Jason.decode!(created.resp_body)["data"]
    assert created_data["doc_id"] == doc_id
    assert created_data["owner_user_id"] == "u-p1"

    # P1 видит и открывает свой документ (200)
    p1_get = call_json(:get, "/api/s01/documents/#{doc_id}", nil, p1_headers)
    assert p1_get.status == 200
    assert Jason.decode!(p1_get.resp_body)["data"]["owner_user_id"] == "u-p1"

    p1_list = call_json(:get, "/api/s01/documents", nil, p1_headers)
    assert p1_list.status == 200
    assert Enum.any?(Jason.decode!(p1_list.resp_body)["data"]["items"], &(&1["doc_id"] == doc_id))

    # P2 получает честный 404 DOCUMENT_NOT_FOUND (anti-enumeration) и не видит документ в списке
    p2_get = call_json(:get, "/api/s01/documents/#{doc_id}", nil, p2_headers)
    assert p2_get.status == 404
    assert Jason.decode!(p2_get.resp_body)["error"]["code"] == "DOCUMENT_NOT_FOUND"

    p2_list = call_json(:get, "/api/s01/documents", nil, p2_headers)
    assert p2_list.status == 200
    refute Enum.any?(Jason.decode!(p2_list.resp_body)["data"]["items"], &(&1["doc_id"] == doc_id))

    # P2 не может архивировать чужой документ (404, состояние не изменено)
    p2_archive = call_json(:post, "/api/s01/documents/#{doc_id}/archive", %{"reason" => "hijack"}, p2_headers)
    assert p2_archive.status == 404
    assert S01S16Store.get_doc(doc_id)["status"] == "draft"
  end

  test "Stage1 Bearer works on /api/s01/documents and enforces CSRF-XOR-Bearer (401)" do
    {:ok, bearer_p1} = Store.issue_bearer("u-p1")
    {:ok, bearer_p2} = Store.issue_bearer("u-p2")
    doc_id = "doc-v3-bearer-#{System.unique_integer([:positive])}"

    # Оба канала одновременно -> 401 AUTH_CHANNEL_AMBIGUOUS
    both =
      call_json(
        :post,
        "/api/s01/documents",
        %{"doc_id" => doc_id, "title" => "Ambiguous"},
        [{"authorization", "Bearer #{bearer_p1.token}"}, {"x-csrf-token", "fake-csrf"}]
      )

    assert both.status == 401
    assert Jason.decode!(both.resp_body)["error"]["code"] == "AUTH_CHANNEL_AMBIGUOUS"

    # Чистый Stage1 Bearer P1 -> 201 и 200; P2 -> 404
    created =
      call_json(
        :post,
        "/api/s01/documents",
        %{"doc_id" => doc_id, "title" => "Bearer P1"},
        [{"authorization", "Bearer #{bearer_p1.token}"}]
      )

    assert created.status == 201

    p1_get =
      call_json(:get, "/api/s01/documents/#{doc_id}", nil, [
        {"authorization", "Bearer #{bearer_p1.token}"}
      ])

    assert p1_get.status == 200

    p2_get =
      call_json(:get, "/api/s01/documents/#{doc_id}", nil, [
        {"authorization", "Bearer #{bearer_p2.token}"}
      ])

    assert p2_get.status == 404
  end

  test "Stage1 Cookie+CSRF works even when FRONTIERDOC_API_TOKENS is empty" do
    System.delete_env("FRONTIERDOC_API_TOKENS")
    p1_headers = login_cookie_headers("p01", "password-p1")
    doc_id = "doc-v3-nolegacy-#{System.unique_integer([:positive])}"

    created =
      call_json(:post, "/api/s01/documents", %{"doc_id" => doc_id, "title" => "No Legacy"}, p1_headers)

    assert created.status == 201
    assert call_json(:get, "/api/s01/documents/#{doc_id}", nil, p1_headers).status == 200
  end

  test "Legacy FRONTIERDOC_API_TOKENS Bearer stays 100% compatible" do
    doc_id = "doc-v3-legacy-#{System.unique_integer([:positive])}"
    S01S16Store.put_doc(%{"doc_id" => doc_id, "title" => "Legacy", "status" => "draft"})

    resp =
      call_json(:get, "/api/s01/documents/#{doc_id}", nil, [
        {"authorization", "Bearer #{@legacy_token}"}
      ])

    assert resp.status == 200
    assert Jason.decode!(resp.resp_body)["data"]["content_visible"] == true
  end

  test "Stage1 group_admin can mutate S-01 but is blocked (403) on server /api/demo/reset, and DELETE stays 405" do
    ga_headers = login_cookie_headers("gadmin", "password-ga")
    doc_id = "doc-v3-ga-#{System.unique_integer([:positive])}"

    assert call_json(:post, "/api/s01/documents", %{"doc_id" => doc_id, "title" => "GA Doc"}, ga_headers).status == 201

    del = call_json(:delete, "/api/s01/documents/#{doc_id}", nil, ga_headers)
    assert del.status == 405
    assert Jason.decode!(del.resp_body)["error"]["code"] == "PHYSICAL_DELETE_FORBIDDEN"

    # Серверный admin-маршрут не принимает Stage1 Cookie (остаётся на legacy admin-пороге)
    reset_resp = call_json(:post, "/api/demo/reset", %{}, ga_headers)
    assert reset_resp.status in [401, 403]
  end
end
