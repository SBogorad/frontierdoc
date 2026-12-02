defmodule FrontierDoc.Security.ReleaseArtifactVerifier do
  @moduledoc """
  v66.1.1 (решение «Эгиды» №567, раздел 2): серверная сверка отгружаемых артефактов.

  Закрывает дефект №556: в ZIP v66.1.0 ушла старая карта (1 456 424 Б) без переписи
  1897, хотя верная карта v9 (1 804 760 Б) лежала в рабочем дереве. Гейт свежести
  `app.js` проверял только один файл — карта осталась вне контроля.

  Модуль сверяет три источника для каждого артефакта:
    * фактический SHA-256 файла в сборочном дереве / ZIP;
    * sidecar `<file>.sha256`;
    * значение, объявленное в манифесте релиза.

  Любое расхождение/отсутствие → `{:error, :artifact_mismatch, ...}` и, через
  `VerdictV1.sign_allowed?/1`, блокировка подписи сборки (fail-closed).

  100% @spec, без внешних зависимостей, Clean-Room, Слой I (src/) не трогается.
  """

  alias FrontierDoc.Security.VerdictV1

  @artifacts ["priv/ui/app.js", "priv/ui/map/imperial-map.html"]

  @type result :: {:ok, map()} | {:error, atom(), String.t()}

  @doc "Список контролируемых артефактов (для тестов и сборочного гейта)."
  @spec artifacts() :: [String.t()]
  def artifacts, do: @artifacts

  @doc """
  Проверяет один артефакт. `actual_sha` — посчитанный хеш файла,
  `sidecar_sha` — содержимое `<file>.sha256`, `manifest_sha` — из манифеста релиза.
  """
  @spec verify(String.t(), String.t(), String.t(), String.t()) :: result()
  def verify(path, actual_sha, sidecar_sha, manifest_sha)
      when is_binary(path) and is_binary(actual_sha) and is_binary(sidecar_sha) and
             is_binary(manifest_sha) do
    actual = normalize(actual_sha)
    sidecar = normalize(sidecar_sha)
    manifest = normalize(manifest_sha)

    cond do
      not is_binary(actual_sha) or not is_binary(sidecar_sha) or not is_binary(manifest_sha) ->
        {:error, :artifact_mismatch, "#{path}: missing or malformed sha256"}

      actual == nil or sidecar == nil or manifest == nil ->
        {:error, :artifact_mismatch, "#{path}: missing or malformed sha256"}

      actual != sidecar or actual != manifest ->
        {:error, :artifact_mismatch, "#{path}: actual=#{actual} sidecar=#{sidecar} manifest=#{manifest}"}

      true ->
        {:ok, %{path: path, sha256: actual, ok?: true}}
    end
  end

  def verify(_, _, _, _), do: {:error, :artifact_mismatch, "invalid input"}

  @doc "Проверяет все артефакты по карте `path => {actual, sidecar, manifest}`."
  @spec verify_all(map()) :: {:ok, [map()]} | {:error, atom(), String.t()}
  def verify_all(input) when is_map(input) do
    results =
      Enum.map(@artifacts, fn path ->
        case Map.fetch(input, path) do
          {:ok, {actual, sidecar, manifest}} -> verify(path, actual, sidecar, manifest)
          :error -> {:error, :artifact_mismatch, "#{path}: not present in release manifest"}
        end
      end)

    case Enum.find(results, &match?({:error, _, _}, &1)) do
      nil -> {:ok, Enum.map(results, fn {:ok, r} -> r end)}
      {:error, code, msg} -> {:error, code, msg}
    end
  end

  def verify_all(_), do: {:error, :artifact_mismatch, "invalid input"}

  @doc "Преобразует результат сверки в вердикт `VerdictV1` — для блокировки подписи."
  @spec verdict(map() | {:error, atom(), String.t()}) :: map()
  def verdict({:ok, _results}) do
    VerdictV1.evaluate(%{}, %{}, %{})
    |> Map.put(:source, "beam-runtime")
  end

  def verdict({:error, _, _}), do: unavailable_verdict()
  def verdict(_), do: unavailable_verdict()

  defp normalize(sha) when is_binary(sha) do
    s = String.trim(sha)
    if Regex.match?(~r/\A[0-9a-f]{64}\z/i, s), do: String.downcase(s), else: nil
  end

  defp unavailable_verdict do
    %{
      verdict: :unavailable,
      codes: ["ASSISTANT-UNAVAILABLE"],
      agent_policy_level: 0,
      human_gate?: true,
      modules_checked: 0,
      modules_total: 1,
      source: "beam-runtime"
    }
  end
end
