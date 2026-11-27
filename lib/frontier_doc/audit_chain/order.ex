defmodule FrontierDoc.AuditChain.Order do
  @moduledoc """
  v63.1.0 (Hermes): единая нормализация порядка цепи аудита.

  Источник цепи может быть:
  * RAM-хвост `DocumentActor.list_audit_log/1` — newest-first;
  * полный WAL `DocumentActor.list_full_audit_log/1` — oldest-first;
  * исторический WAL на VPS — записи разных эпох: без `:seq`, с `:seq`
    в виде строки, без `prev_hash`/`entry_hash`.

  Порядок обязателен для `verify_audit_chain`, CQRS-replay, OCEL-экспорта и
  HTTP-выгрузки — раньше каждый потребитель делал `Enum.reverse` под своё
  направление входа, и при смене источника цепь переворачивалась.

  Правила:
  * если все числовые seq строго убывают — вход newest-first, реверсируем;
  * затем стабильная сортировка: legacy-записи без числового seq первыми
    в исходном порядке, затем записи с seq по возрастанию;
  * в term-порядке Erlang `number < atom`, поэтому `nil`-ключ оказался бы
    ПОСЛЕ чисел — используется явный тег `{0,…}` / `{1,…}`.

  Функции чистые; ничего не бросают на неполных записях.
  """

  @doc "Хронологический порядок цепи (см. правила модуля)."
  def normalize(entries) when is_list(entries) do
    entries
    |> maybe_reverse_newest_first()
    |> Enum.with_index()
    |> Enum.sort_by(fn {entry, idx} -> sort_key(entry, idx) end)
    |> Enum.map(&elem(&1, 0))
  end

  @doc "Числовой seq записи или `:error` (нет / строка не числом / отрицательный)."
  def numeric_seq(entry) when is_map(entry) do
    case Map.get(entry, :seq) do
      seq when is_integer(seq) and seq >= 0 ->
        {:ok, seq}

      seq when is_binary(seq) ->
        case Integer.parse(seq) do
          {n, ""} when n >= 0 -> {:ok, n}
          _ -> :error
        end

      _ ->
        :error
    end
  end

  def numeric_seq(_), do: :error

  @doc "Дедупликация записей с числовым seq по `{seq, entry_hash}` (дубли после `:repair`). Legacy не отбрасываются."
  def dedupe_numeric(entries) when is_list(entries) do
    {kept, _seen} =
      Enum.reduce(entries, {[], MapSet.new()}, fn entry, {acc, seen} ->
        case numeric_seq(entry) do
          {:ok, seq} ->
            key = {seq, Map.get(entry, :entry_hash)}
            if MapSet.member?(seen, key), do: {acc, seen}, else: {[entry | acc], MapSet.put(seen, key)}

          # Legacy-записи без seq не дедуплицируем: ключа нет, риск потери.
          _ ->
            {[entry | acc], seen}
        end
      end)

    Enum.reverse(kept)
  end

  defp sort_key(entry, idx) do
    case numeric_seq(entry) do
      {:ok, seq} -> {1, seq, idx}
      _ -> {0, 0, idx}
    end
  end

  defp maybe_reverse_newest_first(entries) do
    seqs = entries |> Enum.map(&numeric_seq/1) |> Enum.filter(&match?({:ok, _}, &1)) |> Enum.map(&elem(&1, 1))

    strictly_decreasing? =
      length(seqs) >= 2 and Enum.zip(seqs, tl(seqs)) |> Enum.all?(fn {a, b} -> a > b end)

    if strictly_decreasing?, do: Enum.reverse(entries), else: entries
  end
end
