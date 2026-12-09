defmodule FrontierDoc.Adr010HistoricalIsolationTest do
  @moduledoc """
  RED -> GREEN ExUnit HTTP/profile isolation test for ADR-010 (dev/v0.1.0).
  Verifies FRONTIERDOC_HISTORICAL_1885=0 (enterprise default: 404 on historical routes,
  200 on /healthz, /app, /api/messages/*) vs FRONTIERDOC_HISTORICAL_1885=1 (showcase).

  Run targeted suite during post-demo ADR-010 migration:
      mix test --only adr010_isolation
  """

  use ExUnit.Case, async: false

  @moduletag :adr010_isolation
  @moduletag :tdd_red_pending

  @plugin_flag_mod FrontierDoc.Config.HistoricalFeatureFlag

  defp assert_flag_module_loaded! do
    assert Code.ensure_loaded?(@plugin_flag_mod),
           "RED (expected before ADR-010 migration): #{@plugin_flag_mod} is not implemented yet"
  end

  test "enterprise profile (FRONTIERDOC_HISTORICAL_1885=0): historical routes return 404 while /healthz and /app stay 200" do
    assert_flag_module_loaded!()

    prev = System.get_env("FRONTIERDOC_HISTORICAL_1885")
    System.put_env("FRONTIERDOC_HISTORICAL_1885", "0")

    on_exit(fn ->
      if prev == nil,
        do: System.delete_env("FRONTIERDOC_HISTORICAL_1885"),
        else: System.put_env("FRONTIERDOC_HISTORICAL_1885", prev)
    end)

    refute @plugin_flag_mod.enabled?()

    # Historical routes MUST return 404 when FRONTIERDOC_HISTORICAL_1885=0
    assert {:status, 404} = @plugin_flag_mod.probe_route("GET", "/api/sim/year1885/state")
    assert {:status, 404} = @plugin_flag_mod.probe_route("GET", "/showcase/1885")

    # Enterprise core routes MUST remain operational (200)
    assert {:status, 200} = @plugin_flag_mod.probe_route("GET", "/healthz")
    assert {:status, 200} = @plugin_flag_mod.probe_route("GET", "/app")
  end

  test "showcase profile (FRONTIERDOC_HISTORICAL_1885=1): historical routes are mounted over enterprise ports" do
    assert_flag_module_loaded!()

    prev = System.get_env("FRONTIERDOC_HISTORICAL_1885")
    System.put_env("FRONTIERDOC_HISTORICAL_1885", "1")

    on_exit(fn ->
      if prev == nil,
        do: System.delete_env("FRONTIERDOC_HISTORICAL_1885"),
        else: System.put_env("FRONTIERDOC_HISTORICAL_1885", prev)
    end)

    assert @plugin_flag_mod.enabled?() == true
    assert {:status, 200} = @plugin_flag_mod.probe_route("GET", "/showcase/1885")
    assert {:status, 200} = @plugin_flag_mod.probe_route("GET", "/api/sim/year1885/state")
    assert {:status, 200} = @plugin_flag_mod.probe_route("GET", "/healthz")
  end
end
