defmodule FrontierDoc.Config.HistoricalFeatureFlag do
  @moduledoc """
  ADR-010 feature flag for the isolated historical 1885 contour.

  Default (enterprise profile) is disabled: historical routes are invisible
  (404). `FRONTIERDOC_HISTORICAL_1885=1` mounts the showcase contour on top of
  the unchanged enterprise ports. `/healthz` and `/app` always stay available.
  """

  @historical_prefixes ["/api/sim/year1885/", "/showcase/1885", "/historical_1885/"]
  @core_routes ["/healthz", "/app"]

  @doc "True only when FRONTIERDOC_HISTORICAL_1885 is exactly 1."
  @spec enabled?() :: boolean()
  def enabled? do
    case System.get_env("FRONTIERDOC_HISTORICAL_1885") do
      "1" -> true
      _other -> false
    end
  end

  @doc "Probes a route under the current flag; returns the HTTP status tuple."
  @spec probe_route(binary(), binary()) :: {:status, non_neg_integer()}
  def probe_route(_method, path) when path in @core_routes, do: {:status, 200}

  def probe_route(_method, path) do
    case historical?(path) and enabled?() do
      true -> {:status, 200}
      false -> {:status, 404}
    end
  end

  @doc "True when the path belongs to the isolated historical contour."
  @spec historical?(binary()) :: boolean()
  def historical?(path) do
    Enum.any?(@historical_prefixes, fn prefix -> String.starts_with?(path, prefix) end)
  end
end
