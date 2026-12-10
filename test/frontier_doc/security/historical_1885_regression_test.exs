defmodule FrontierDoc.Security.Historical1885RegressionTest do
  @moduledoc """
  Guard against the №3055 OCR/header relapse seen when the 241-act corpus was
  merged (2026-12-09). Keeps ADR-010 showcase honest: normalized title,
  `excerpt_only=true`, no raw `purity_only_v1` filter line, no OCR garbage.
  """

  use ExUnit.Case, async: true

  @garbage ["бовьтиь", "жедтьзnodорож", "Оълаз5", "оълаз5"]

  for path <- [
        "priv/contracts/imperial_year_1885_scenario_v1.json",
        "contracts/imperial_year_1885_scenario_v1.json"
      ] do
    test "#{path}: акт №3055 чистый и помечен excerpt_only" do
      full = Path.join(File.cwd!(), unquote(path))

      case File.read(full) do
        {:error, :enoent} ->
          :ok

        {:ok, raw} ->
          data = Jason.decode!(raw)

          act =
            Enum.find(data["events"], fn event ->
              to_string(Map.get(event, "pszri_number", "")) == "3055"
            end)

          unless is_nil(act) do
            assert is_binary(Map.get(act, "title"))
            assert String.starts_with?(act["title"], "Высочайше утверждённое")
            assert Map.get(act, "excerpt_only") == true
            refute String.contains?(act["body"], "purity_only_v1")

            for token <- @garbage do
              refute String.contains?(act["title"], token)
              refute String.contains?(act["body"], token)
            end
          end
      end
    end
  end

  test "priv/historical_1885/fulltexts/pszri_3055.json не содержит сырой OCR-заголовок" do
    full = Path.join([File.cwd!(), "priv", "historical_1885", "fulltexts", "pszri_3055.json"])

    case File.read(full) do
      {:error, :enoent} ->
        :ok

      {:ok, raw} ->
        for token <- @garbage ++ ["purity_only_v1"] do
          refute String.contains?(raw, token), "в fulltext попал мусор: #{token}"
        end
    end
  end
end
