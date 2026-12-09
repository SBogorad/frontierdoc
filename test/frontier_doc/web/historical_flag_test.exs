defmodule FrontierDoc.Web.HistoricalFlagTest do
  @moduledoc """
  ADR-010: исторический контур 1885 выключен по умолчанию.

  FRONTIERDOC_HISTORICAL_1885=0 (по умолчанию) → 404 на /showcase/1885
  и на все /api/sim/year1885/*; =1 → доступно.
  """
  use ExUnit.Case, async: false

  import Plug.Test, only: [conn: 2, conn: 3]
  import Plug.Conn, only: [put_req_header: 3]

  alias FrontierDoc.Web.Router

  setup do
    prev = System.get_env("FRONTIERDOC_HISTORICAL_1885")

    on_exit(fn ->
      case prev do
        nil -> System.delete_env("FRONTIERDOC_HISTORICAL_1885")
        v -> System.put_env("FRONTIERDOC_HISTORICAL_1885", v)
      end
    end)

    :ok
  end

  defp call(method, path) do
    c = conn(method, path)
    c = put_req_header(c, "authorization", "Bearer adr010-token")
    Router.call(c, [])
  end

  test "флаг 0: /showcase/1885 и API — 404" do
    System.put_env("FRONTIERDOC_HISTORICAL_1885", "0")

    assert call(:get, "/showcase/1885").status == 404
    assert call(:get, "/api/sim/year1885/state").status == 404
    assert call(:post, "/api/sim/year1885/run").status == 404
    assert call(:post, "/api/sim/year1885/intervene").status == 404
  end

  test "флаг отсутствует: тоже 404 (fail-closed)" do
    System.delete_env("FRONTIERDOC_HISTORICAL_1885")
    assert call(:get, "/showcase/1885").status == 404
    assert call(:get, "/api/sim/year1885/state").status == 404
  end

  test "флаг 1: /showcase/1885 и API доступны" do
    System.put_env("FRONTIERDOC_HISTORICAL_1885", "1")
    assert call(:get, "/showcase/1885").status == 200
    assert call(:get, "/api/sim/year1885/state").status in [200, 401]
  end
end
