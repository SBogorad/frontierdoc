defmodule FrontierDoc.AuditChainVerifierHashFormatTest do
  @moduledoc """
  Регрессия отчёта №709: ложный `:corrupted` на здоровой цепи.

  Причина: формат 1 считал хеш через `term_to_binary/1`, а для `map` ETF пишет
  пары в term-порядке, где атомы сравниваются по номеру в таблице атомов
  загружающей VM. Запись, созданная в одной VM, в другой не воспроизводилась.

  Здесь это воспроизведено без второй VM: хеш записи строится с ЯВНО заданным
  порядком ключей (`HashFormat.legacy_hash_with_order/7`), отличным от того,
  который даёт текущая VM. Старое правило (`legacy_hash/6`) такой хеш не
  воспроизводит — тест это фиксирует, — а верификатор обязан признать цепь
  здоровой, потому что набор полей тот же.
  """
  use ExUnit.Case, async: true

  alias FrontierDoc.AuditChain.HashFormat
  alias FrontierDoc.AuditChain.Verifier

  @genesis String.duplicate("0", 64)

  @details %{
    fingerprint: "16:DIR-1|353:Указ|70|6",
    signature: "18ff",
    targets: ["PROV-GALLIA"],
    parent_doc_id: nil
  }

  # Порядок ключей, которым «писала другая VM». В текущей VM term_to_binary
  # для этой map даёт другой порядок, поэтому strict-пересчёт не сойдётся.
  @foreign_order [:parent_doc_id, :fingerprint, :signature, :targets]

  # Порядок, которым «писала другая VM»: сначала ключи в чужом порядке, затем
  # остальные (нужно для случая с вложенной details).
  defp foreign_order(details) do
    Enum.filter(@foreign_order, &Map.has_key?(details, &1)) ++
      (Map.keys(details) -- @foreign_order)
  end

  defp fmt1(seq, prev, details \\ @details) do
    %{
      seq: seq,
      event: "DISPATCH_BROADCASTED",
      doc_id: "D#{seq}",
      actor: "a",
      details: details,
      prev_hash: prev,
      entry_hash:
        HashFormat.legacy_hash_with_order(
          seq,
          prev,
          "DISPATCH_BROADCASTED",
          "D#{seq}",
          "a",
          details,
          foreign_order(details)
        )
    }
  end

  defp fmt2(seq, prev, details \\ @details) do
    %{
      seq: seq,
      event: "DISPATCH_BROADCASTED",
      doc_id: "D#{seq}",
      actor: "a",
      details: details,
      prev_hash: prev,
      entry_hash: HashFormat.hash(seq, prev, "DISPATCH_BROADCASTED", "D#{seq}", "a", details),
      chain_format: 2
    }
  end

  defp unverifiable(seq, prev, details) do
    %{
      seq: seq,
      event: "DISPATCH_BROADCASTED",
      doc_id: "D#{seq}",
      actor: "a",
      details: details,
      prev_hash: prev,
      entry_hash: String.duplicate("0", 64)
    }
  end

  defp chain(n, build) do
    {entries, last} =
      Enum.reduce(1..n, {[], @genesis}, fn seq, {acc, prev} ->
        e = build.(seq, prev)
        {[e | acc], e.entry_hash}
      end)

    {Enum.reverse(entries), last}
  end

  test "дефект воспроизводится: strict-пересчёт формата 1 не даёт stored-хеш" do
    e = fmt1(1, @genesis)

    refute HashFormat.legacy_hash(1, @genesis, "DISPATCH_BROADCASTED", "D1", "a", @details) ==
             e.entry_hash
  end

  test "формат 1 в чужом порядке ключей: цепь признаётся здоровой, а не :corrupted" do
    {entries, last} = chain(24, &fmt1/2)

    assert {:ok, 24, 0} =
             Verifier.verify(%{seq: 24, last_hash: last, ram_log: entries, wal_path: nil})
  end

  test "формат 1: подмена details в записи остаётся :corrupted" do
    {entries, last} = chain(5, &fmt1/2)

    entries =
      Enum.map(entries, fn e ->
        if e.seq == 3, do: %{e | details: %{e.details | signature: "dead"}}, else: e
      end)

    assert {:corrupted, _, _} =
             Verifier.verify(%{seq: 5, last_hash: last, ram_log: entries, wal_path: nil})
  end

  test "формат 1: подмена entry_hash остаётся :corrupted" do
    {entries, _last} = chain(5, &fmt1/2)

    entries =
      Enum.map(entries, fn e ->
        if e.seq == 2, do: %{e | entry_hash: String.duplicate("b", 64)}, else: e
      end)

    assert {:corrupted, _, _} =
             Verifier.verify(%{seq: 5, last_hash: nil, ram_log: entries, wal_path: nil})
  end

  test "формат 2: цепь проверяется строго и без перебора" do
    {entries, last} = chain(10, &fmt2/2)

    assert {:ok, 10, 0} =
             Verifier.verify(%{seq: 10, last_hash: last, ram_log: entries, wal_path: nil})
  end

  test "формат 2: подмена details не маскируется перебором ключей" do
    {entries, last} = chain(4, &fmt2/2)

    entries =
      Enum.map(entries, fn e ->
        if e.seq == 2, do: %{e | details: %{e.details | signature: "dead"}}, else: e
      end)

    assert {:corrupted, _, _} =
             Verifier.verify(%{seq: 4, last_hash: last, ram_log: entries, wal_path: nil})
  end

  test "смешанная цепь: старые записи формата 1 + новые формата 2 → :ok" do
    {old, last_old} = chain(3, &fmt1/2)

    {rebuilt, last} =
      Enum.reduce(4..6, {[], last_old}, fn seq, {acc, prev} ->
        e = fmt2(seq, prev)
        {[e | acc], e.entry_hash}
      end)

    entries = old ++ Enum.reverse(rebuilt)

    assert {:ok, 6, 0} =
             Verifier.verify(%{seq: 6, last_hash: last, ram_log: entries, wal_path: nil})
  end

  test "формат 1 с вложенной details: :degraded_legacy, а не ложное :ok" do
    nested = %{inner: %{z: 1, a: 2}, signature: "18ff"}

    # Вложенную map перебором не доказать: хеш не воспроизводим ни одним
    # порядком внешних ключей. Честный ответ — «не проверено», а не :ok.
    {entries, last} = chain(3, fn seq, prev -> unverifiable(seq, prev, nested) end)

    assert {:degraded_legacy, 3, 3} =
             Verifier.verify(%{seq: 3, last_hash: last, ram_log: entries, wal_path: nil})
  end

  test "classify_entry различает доказанный перебор и mismatch" do
    proved = fmt1(1, @genesis)
    assert {:sequenced, 1, _, _, :match_legacy_keyorder} = Verifier.classify_entry(proved)

    forged = %{fmt1(1, @genesis) | entry_hash: String.duplicate("c", 64)}
    assert {:sequenced, 1, _, _, :mismatch} = Verifier.classify_entry(forged)

    assert Verifier.classify_entry(%{event: "X"}) == :legacy
  end
end
