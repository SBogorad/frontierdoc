defmodule FrontierDoc.AuditChain.EvidenceBundle do
  @moduledoc """
  v65.1.0 (Макет 1, задача 3): 1-кликовый «Арбитражный пакет доказательств».

  Чистый read-only модуль без внешних зависимостей: на встроенном `:zip` собирает
  самодостаточный пакет для юристов и внешнего аудитора:
    * `manifest.json` — паспорт с честным статусом цепи и флагом расхождения;
    * `document.json` — карточка документа и его коммиты;
    * `mandate.json` — действовавшая на секунду операции доверенность и KYA-статус;
    * `wal_segment.json` — отрезок Merkle WAL (сцепка, без ложного пересчёта хеша);
    * `bundle.sha256` — контрольный хеш пакета.

  Гарантия честности: `:degraded_legacy` никогда не подменяется на `:ok`,
  а флаг расхождения импорта (`divergence_flag: true`) попадает в паспорт
  отдельным полем. Ничего не пишет в WAL и не трогает Слой I.
  """

  @genesis String.duplicate("0", 64)

  @doc """
  Собирает пакет из переданных данных. Все аргументы — уже прочитанные снимки;
  модуль сам ничего не читает с диска и не обращается к актору.
  """
  @spec build(map(), map(), map(), [map()]) :: {:ok, binary()} | {:error, atom(), String.t()}
  def build(document, chain, mandate, wal_entries)
      when is_map(document) and is_map(chain) and is_map(mandate) and is_list(wal_entries) do
    status = honest_status(chain)
    divergence = divergence_flag(document)

    manifest = %{
      schema: "frontierdoc.evidence_bundle_v1",
      built_at_utc: DateTime.utc_now() |> DateTime.to_iso8601(),
      document_id: Map.get(document, :uuid) || Map.get(document, "doc_id") || Map.get(document, :doc_id),
      chain_status: status,
      divergence_flag: divergence,
      honest: true,
      note: if(status == :degraded_legacy, do: "LEGACY_UNVERIFIABLE", else: "CHAIN_CHECKED")
    }

    segment = %{
      entries: sanitize_entries(wal_entries),
      count: length(wal_entries),
      genesis: @genesis,
      # №437/a61df43: в формате 1 хеш зависит от порядка atom-таблицы VM,
      # поэтому для старых записей пакет проверяет СЦЕПКУ, а не пересчёт.
      # v66.3.1: записи с chain_format: 2 переносимы, их хеш воспроизводим в
      # любой VM (см. HashFormat) — отчёт №709.
      linkage: linkage_report(wal_entries)
    }

    files = [
      {"manifest.json", Jason.encode!(manifest)},
      {"document.json", Jason.encode!(sanitize_map(document))},
      {"mandate.json", Jason.encode!(sanitize_map(mandate))},
      {"wal_segment.json", Jason.encode!(segment)}
    ]

    bundle_hash = files |> Map.new() |> Jason.encode!() |> sha256()

    complete = files ++ [{"bundle.sha256", bundle_hash <> "\n"}]

    case :zip.create(~c"evidence", Enum.map(complete, fn {name, body} -> {~c"#{name}", body} end), [:memory]) do
      {:ok, {_name, bytes}} when is_binary(bytes) -> {:ok, bytes}
      {:error, reason} -> {:error, :zip_error, inspect(reason)}
    end
  end

  def build(_, _, _, _), do: {:error, :invalid_input, "EXPECTED_MAPS_AND_WAL_LIST"}

  @doc "Честно(): :degraded_legacy остаётся degraded, а не превращается в :ok."
  @spec honest_status(map()) :: atom()
  def honest_status(chain) do
    case Map.get(chain, :status) || Map.get(chain, "status") do
      :degraded_legacy -> :degraded_legacy
      "degraded_legacy" -> :degraded_legacy
      :ok -> :ok
      "ok" -> :ok
      :corrupted -> :corrupted
      "corrupted" -> :corrupted
      _ -> :unknown
    end
  end

  @doc "Извлекает флаг расхождения импорта из карточки — без тихой подмены."
  @spec divergence_flag(map()) :: boolean()
  def divergence_flag(doc) do
    flag = Map.get(doc, :divergence_flag) || Map.get(doc, "divergence_flag")
    flag == true or flag == "true"
  end

  defp linkage_report(entries) do
    pairs = Enum.zip(entries, tl(entries))

    {linked, broken} =
      Enum.reduce(pairs, {0, 0}, fn {a, b}, {ok, bad} ->
        prev = Map.get(b, :prev_hash) || Map.get(b, "prev_hash")
        hash = Map.get(a, :entry_hash) || Map.get(a, "entry_hash")
        if prev == hash, do: {ok + 1, bad}, else: {ok, bad + 1}
      end)

    %{linked_pairs: linked, broken_pairs: broken, method: "linkage_not_recompute"}
  end

  defp sanitize_entries(entries) do
    Enum.map(entries, fn e ->
      %{
        seq: Map.get(e, :seq) || Map.get(e, "seq"),
        prev_hash: Map.get(e, :prev_hash) || Map.get(e, "prev_hash"),
        entry_hash: Map.get(e, :entry_hash) || Map.get(e, "entry_hash"),
        event: Map.get(e, :event) || Map.get(e, "event")
      }
    end)
  end

  defp sanitize_map(map) do
    Map.new(map, fn {k, v} -> {to_string(k), v} end)
  end

  defp sha256(value), do: value |> then(&:crypto.hash(:sha256, &1)) |> Base.encode16(case: :lower)
end
