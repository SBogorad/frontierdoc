defmodule FrontierDoc.Web.IdempotencyPlugTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn

  alias FrontierDoc.Web.IdempotencyPlug

  defmodule DummyRouter do
    use Plug.Router
    plug IdempotencyPlug, ttl_sec: 60
    plug :match
    plug :dispatch

    post "/api/dispatch" do
      count = Agent.get_and_update(:idemp_test_counter, fn n -> {n + 1, n + 1} end)
      send_resp(conn, 200, ~s({"ok":true,"seq":#{count}}))
    end
  end

  setup do
    IdempotencyPlug.clear_cache()
    {:ok, _pid} = Agent.start_link(fn -> 0 end, name: :idemp_test_counter)
    on_exit(fn ->
      if Process.whereis(:idemp_test_counter), do: Agent.stop(:idemp_test_counter)
    end)
    :ok
  end

  test "повторный POST с тем же X-Idempotency-Key не создаёт дубль" do
    conn1 =
      conn(:post, "/api/dispatch", "")
      |> put_req_header("x-idempotency-key", "offline-op-1720")
      |> DummyRouter.call(DummyRouter.init([]))

    assert conn1.status == 200
    assert conn1.resp_body == ~s({"ok":true,"seq":1})
    assert get_resp_header(conn1, "x-idempotency-replayed") == []

    conn2 =
      conn(:post, "/api/dispatch", "")
      |> put_req_header("x-idempotency-key", "offline-op-1720")
      |> DummyRouter.call(DummyRouter.init([]))

    assert conn2.status == 200
    assert conn2.resp_body == ~s({"ok":true,"seq":1})
    assert get_resp_header(conn2, "x-idempotency-replayed") == ["true"]
  end

  test "разные ключи обрабатываются независимо" do
    c1 =
      conn(:post, "/api/dispatch", "")
      |> put_req_header("x-idempotency-key", "op-key-0001")
      |> DummyRouter.call(DummyRouter.init([]))

    c2 =
      conn(:post, "/api/dispatch", "")
      |> put_req_header("x-idempotency-key", "op-key-0002")
      |> DummyRouter.call(DummyRouter.init([]))

    assert c1.resp_body == ~s({"ok":true,"seq":1})
    assert c2.resp_body == ~s({"ok":true,"seq":2})
  end
end
