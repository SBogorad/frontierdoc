defmodule FrontierDoc.Layer2.RuleArchive do
  @moduledoc """
  v66.0.0 (Этап 2): автоархивация устаревшей редакции Правила в неизменяемую
  Запись при выпуске версии v(N+1) — ISO 9001 A.6 (контроль документации).

  Чистая функция: ничего не пишет на диск. Исходная редакцияRules помечается
  immutable, получает класс :record и link на новую версию; новая версия
  сохраняет класс :rule и версионируется. 100% @spec, без зависимостей.
  """

  alias FrontierDoc.Layer2DocumentAndMandates, as: L2

  @doc """
  Архивирует предыдущую редакцию правила при переходе vN → v(N+1).
  Возвращает `{:ok, %{archived: ..., successor: ...}}` или fail-closed ошибку.
  """
  @spec archive_previous(map(), map()) :: {:ok, map()} | {:error, atom(), String.t()}
  def archive_previous(previous, successor) when is_map(previous) and is_map(successor) do
    prev_class = L2.entity_class(previous)
    next_class = L2.entity_class(successor)
    prev_ver = version_of(previous)
    next_ver = version_of(successor)

    cond do
      prev_class != :rule ->
        {:error, :not_a_rule, "PREVIOUS_NOT_RULE"}

      next_class != :rule ->
        {:error, :not_a_rule, "SUCCESSOR_NOT_RULE"}

      next_ver <= prev_ver ->
        {:error, :version_not_incremented, "VERSION_MUST_INCREASE"}

      true ->
        archived =
          previous
          |> Map.put(:entity_class, :record)
          |> Map.put(:lifecycle_status, "superseded")
          |> Map.put(:mutable, false)
          |> Map.put(:archived_at_version, next_ver)
          |> Map.put(:superseded_by, Map.get(successor, :uuid) || Map.get(successor, "doc_id"))

        {:ok,
         %{
           archived: archived,
           successor: Map.put(successor, :version, next_ver),
           standard: "ISO 9001 A.6",
           immutable: true
         }}
    end
  end

  def archive_previous(_, _), do: {:error, :invalid_input, "EXPECTED_RULE_MAPS"}

  defp version_of(doc) do
    v = Map.get(doc, :version) || Map.get(doc, "version") || 0

    case v do
      n when is_integer(n) -> n
      "v" <> digits -> String.to_integer(digits)
      binary when is_binary(binary) -> String.to_integer(binary)
      _ -> 0
    end
  rescue
    _ -> 0
  end
end
