defmodule FrontierDoc.AuditChain.Verifier do
  @moduledoc """
  v63.2.0 (№338, №342): чистая свёрка Мерkle-цепи **вне GenServer актора**.

  Раньше `verify_audit_chain` делал полный проход по цепи внутри
  `DocumentActor` (измерено: 20k записей ~158 мс, 100k ~684 мс). Пока шла
  свёрка, весь документооборот стоял за одним актором. Здесь тот же код
  вынесен в отдельный `Task`: актор отдаёт только снимок `{seq, last_hash,
  wal_path, ram_log}`, а вычисление идёт в HTTP-воркере.

  Ничего не пишет и не меняет состояние: `verify/1` — чистая функция.
  Кэш результата и его инвалидацию по мутации ведёт `DocumentActor`.
  """
  alias FrontierDoc.AuditChain.Order
  alias FrontierDoc.Storage.StorageEngine

  @genesis_hash "0000000000000000000000000000000000000000000000000000000000000000"

  @doc """
  Сворачивает цепь из снимка актора и возвращает `{status, blocks}`.

  `status`:
    * `:ok` — все `seq` от 1 до `seq` проверены, разрывов нет;
    * `:degraded_legacy` — повреждений в новых записях нет, но есть
      исторические записи без `:seq`/`:prev_hash`, которые нельзя проверить
      (решение «Эгиды» №342 раздел 2, запланировано на v63.1.2/v64.0.0);
    * `:corrupted` — повреждена запись **с** `:seq`.
  """
  def verify(%{seq: seq, ram_log: ram, wal_path: wal_path}) do
    entries = choose_chain(seq, ram, wal_path)
    {legacy_count, valid?} = fold(entries)

    # №375: из длины цепи вычитаются только legacy БЕЗ :seq — они не занимают
    # номер в счётчике актора. Legacy с :seq (№342) номер занял и не вычитается.
    # Иначе 1 legacy + 3521 новых даёт 3522 != 3521 и ложное :corrupted
    # вместо честного :degraded_legacy.
    unsequenced_legacy_count =
      entries
      |> Enum.count(fn e ->
        Map.get(e, :seq) == nil and chain_fields(e, @genesis_hash) == :legacy
      end)

    sequenced_count = length(entries) - unsequenced_legacy_count
    complete? = sequenced_count == seq
    legacy? = legacy_count > 0

    status =
      cond do
        not valid? or not complete? -> :corrupted
        legacy? -> :degraded_legacy
        true -> :ok
      end

    # №342 раздел 2: параметр для прозрачности состояния Orca/владельцу.
    {status, length(entries), legacy_count}
  end

  def verify(_), do: {:corrupted, 0, 0}

  # RAM полон (length >= seq) — источник RAM, WAL не читаем вообще.
  # Иначе читаем WAL: он источник полной цепи.
  defp choose_chain(seq, ram, wal_path) do
    # НЕ реверсируем вручную: Order.normalize/1 сам определяет направление
    # (строго убывающие seq => newest-first) и реверсирует один раз.
    ram = ram || []

    if length(ram) >= seq do
      Order.normalize(ram)
    else
      case StorageEngine.read_merkle_disk_log(wal_path) do
        {:ok, wal} when wal != [] ->
          wal
          |> Enum.map(&Map.put_new(&1, :details, %{}))
          |> Order.dedupe_numeric()
          |> Order.normalize()

        _ ->
          Order.normalize(ram)
      end
    end
  end

  defp fold(entries) do
    # №420: legacy внутри цепи не разрывает sequenced-подцепь. Состояние:
    # {legacy_count, expected_prev, expected_seq, desync?}. expect_sync=true
    # после legacy — следующая sequenced-запись становится новым якорем цепи.
    {legacy, result} =
      case Enum.reduce_while(
             entries,
             {0, @genesis_hash, 1, false},
             fn entry, {n, expected_prev, expected_seq, desync?} ->
               case chain_fields(entry, if(desync?, do: Map.get(entry, :prev_hash), else: expected_prev)) do
                 {:ok, seq, prev_hash, entry_hash, recomputed} ->
                   continuous_seq? = seq == expected_seq
                   # Обычный путь: prev_hash должен совпадать с ожидаемым.
                   # После legacy: якорь — prev_hash самой записи; проверяем его
                   # пересчётом хеша (подмена prev_hash ловится через recompute).
                   prev_ok? = if desync?, do: true, else: prev_hash == expected_prev

                   if continuous_seq? and prev_ok? and entry_hash == recomputed do
                     {:cont, {n, entry_hash, seq + 1, false}}
                   else
                     {:halt, {n, :corrupted}}
                   end

                 :legacy ->
                   # Историческая запись: хеш пересчитать нельзя. Она не ломает цепь,
                   # но помечает её как degradation и требует пересинхронизации
                   # по следующей sequenced-записи (№420).
                   {:cont, {n + 1, expected_prev, expected_seq, true}}

                 :corrupted ->
                   {:halt, {n, :corrupted}}
               end
             end
           ) do
        {legacy, entry_hash, _next_seq, _desync?} -> {legacy, entry_hash}
        {legacy, :corrupted} -> {legacy, :corrupted}
      end

    {legacy, result != :corrupted}
  end

  defp chain_fields(entry, expected_prev) do
    # Историческая запись отличается от повреждённой ОТСУТСТВИЕМ полей, а не
    # неверным значением. Отсутствие любого поля хеш-цепочки => legacy.
    required = [:event, :doc_id, :actor, :details, :prev_hash, :entry_hash]

    if Enum.any?(required, fn k -> Map.get(entry, k) == nil end) do
      :legacy
    else
      with {:ok, seq} <- Order.numeric_seq(entry),
           {:ok, recomputed} <- recompute(entry, seq, expected_prev),
           {:ok, prev_hash} <- field(entry, :prev_hash),
           {:ok, entry_hash} <- field(entry, :entry_hash) do
        {:ok, seq, prev_hash, entry_hash, recomputed}
      else
        _ -> :corrupted
      end
    end
  end

  defp recompute(entry, seq, prev_hash) do
    {:ok,
     :erlang.term_to_binary(
       {seq, prev_hash, Map.get(entry, :event), Map.get(entry, :doc_id), Map.get(entry, :actor),
        Map.get(entry, :details)}
     )
     |> then(&(:crypto.hash(:sha256, &1) |> Base.encode16(case: :lower)))}
  end

  defp field(entry, key) do
    case Map.get(entry, key) do
      nil -> :error
      value -> {:ok, value}
    end
  end
end
