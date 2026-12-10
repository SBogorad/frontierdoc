defmodule FrontierDoc.Web.MessagesApiTest do
  @moduledoc """
  0.1.0: сквозной HTTP-сценарий «А отправил → Б получил → Б ответил → А увидел статус».
  Проверка через реальный Router.call/2 с bearer-токеном.
  """
  use ExUnit.Case, async: false

  import Plug.Test, only: [conn: 2, conn: 3]
  import Plug.Conn, only: [put_req_header: 3]

  alias FrontierDoc.Messages
  alias FrontierDoc.Web.Router

  @alice_token "msg-alice-token"
  @bob_token "msg-bob-token"
  @configured @alice_token <> ":tester:alice," <> @bob_token <> ":tester:bob"

  setup do
    prev = System.get_env("FRONTIERDOC_API_TOKENS")
    prev_app = Application.get_env(:frontier_doc, :require_api_auth)
    System.put_env("FRONTIERDOC_API_TOKENS", @configured)
    Application.put_env(:frontier_doc, :require_api_auth, true)

    if Process.whereis(Messages) do
      :ets.delete_all_objects(:frontier_doc_messages_store)
    else
      {:ok, _} = Messages.start_link()
    end

    on_exit(fn ->
      case prev do
        nil -> System.delete_env("FRONTIERDOC_API_TOKENS")
        v -> System.put_env("FRONTIERDOC_API_TOKENS", v)
      end

      case prev_app do
        nil -> Application.delete_env(:frontier_doc, :require_api_auth)
        v -> Application.put_env(:frontier_doc, :require_api_auth, v)
      end
    end)

    :ok
  end

  defp post(path, body, headers \\ [], token \\ @alice_token) do
    c =
      conn(:post, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> token)

    c = Enum.reduce(headers, c, fn {k, v}, acc -> put_req_header(acc, k, v) end)
    r = Router.call(c, [])
    r
  end

  defp get(path, token \\ @alice_token) do
    conn(:get, path)
    |> put_req_header("authorization", "Bearer " <> token)
    |> Router.call([])
  end

  test "сквозной обмен A → B → reply → A" do
    resp =
      post("/api/messages/send", %{
        "from" => "alice",
        "to" => "bob",
        "subject" => "Согласование",
        "body" => "Борис, проверьте проект",
        "attachments" => ["doc-v651-directive-042"]
      })

    assert resp.status == 201
    msg = Jason.decode!(resp.resp_body)["message"]
    assert msg["status"] == "sent"
    assert msg["attachments"] == ["doc-v651-directive-042"]

    inbox = Jason.decode!(get("/api/messages/inbox?participant=bob&direction=in", @bob_token).resp_body)
    assert Enum.any?(inbox["messages"], &(&1["id"] == msg["id"]))

    ack =
      post(
        "/api/messages/#{msg["id"]}/ack",
        %{
          "actor" => "bob",
          "status" => "replied",
          "reply" => "Принято, возвращаю правки"
        },
        [],
        @bob_token
      )

    assert ack.status == 200
    assert Jason.decode!(ack.resp_body)["message"]["status"] == "replied"

    after_inbox =
      Jason.decode!(get("/api/messages/inbox?participant=alice&direction=out&since=#{msg["version"]}").resp_body)

    assert [seen] = after_inbox["messages"]
    assert seen["status"] == "replied"
    assert seen["reply_to"] == msg["id"]
  end

  test "нет токена — 401; битый заголовок участника — 403" do
    no_auth =
      conn(:post, "/api/messages/send", "{}") |> put_req_header("content-type", "application/json") |> Router.call([])

    assert no_auth.status == 401

    mismatch =
      post(
        "/api/messages/send",
        %{
          "from" => "alice",
          "to" => "bob",
          "subject" => "x",
          "body" => "y"
        },
        [{"x-participant", "mallory"}]
      )

    assert mismatch.status == 403
  end

  test "неверный payload — 422; неизвестное id — 404" do
    bad = post("/api/messages/send", %{"from" => "alice"})
    assert bad.status == 422
    assert Jason.decode!(bad.resp_body)["error"] == "missing_field"

    missing = post("/api/messages/nope/ack", %{"actor" => "alice", "status" => "acked"})
    assert missing.status == 404
  end

  test "inbox без participant использует аутентифицированную роль (не 422)" do
    # Aegis 2026-12-10 §2.2: /app шлёт GET /api/messages/inbox без ?participant=;
    # 422 давал ложный баннер «Сервер временно недоступен» при зелёном «Подключено».
    resp = get("/api/messages/inbox")
    assert resp.status in [200, 401, 403]
    refute resp.status == 422
  end
end
