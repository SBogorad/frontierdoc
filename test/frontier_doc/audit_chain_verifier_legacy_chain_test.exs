defmodule FrontierDoc.AuditChainVerifierLegacyChainTest do
  @moduledoc """
  Регрессия отчёта Orca №420: на боевом WAL v64.5.0 3539 sequenced-записей
  (seq 1..3539, непрерывный prev_hash) + 1 legacy `ADMIN_FEATURE_FLAG_VERIFIED`
  без полей цепи. `complete?` сходится (3540 - 1 = 3539), но `fold/1` считал
  `:corrupted`, потому что legacy, оказавшись ВНУТРИ цепи, оставлял
  `expected_prev` на записи перед ним, а следующая sequenced-запись ссылалась
  на запись сразу перед собой.

  Инвариант фикса: legacy внутри цепи НЕ ломает проверку, но любой настоящий
  разрыв seq или подмена prev_hash/entry_hash остаётся строго `:corrupted`.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.AuditChain.Verifier

  @genesis String.duplicate("0", 64)

  defp compute(seq, prev) do
    :erlang.term_to_binary({seq, prev, "DISPATCH_BROADCASTED", "D#{seq}", "a", %{}})
    |> then(&(:crypto.hash(:sha256, &1) |> Base.encode16(case: :lower)))
  end

  defp entry(seq, prev) do
    %{
      seq: seq,
      event: "DISPATCH_BROADCASTED",
      doc_id: "D#{seq}",
      actor: "a",
      details: %{},
      prev_hash: prev,
      entry_hash: compute(seq, prev)
    }
  end

  # sequenced-цепь 1..n с непрерывным prev_hash; legacy вставляется после
  # positioned-after записи (как ADMIN_FEATURE_FLAG_VERIFIED на боевом WAL).
  defp chain_with_legacy(n, after_seq) do
    {sequenced, _} =
      Enum.reduce(1..n, {[], @genesis}, fn seq, {acc, prev} ->
        e = entry(seq, prev)
        {[e | acc], e.entry_hash}
      end)

    sequenced = Enum.reverse(sequenced)
    {prefix, tail_seq} = Enum.split(sequenced, after_seq)
    legacy = %{event: "ADMIN_FEATURE_FLAG_VERIFIED", toggle_id: "T-1", reason: "api", ts_unix: 1_700_000_000}
    {prefix ++ [legacy] ++ tail_seq, List.last(sequenced).entry_hash}
  end

  test "Orca №420: 1 legacy внутри цепи + непрерывные 3539 sequenced → :degraded_legacy" do
    n = 3_539
    {entries, last_hash} = chain_with_legacy(n, 1_500)
    assert length(entries) == n + 1

    assert {:degraded_legacy, 3_540, 1} =
             Verifier.verify(%{seq: n, last_hash: last_hash, ram_log: entries, wal_path: nil})
  end

  test "legacy в начале цепи ( после genesis) тоже даёт :degraded_legacy" do
    {entries, last_hash} = chain_with_legacy(20, 0)

    assert {:degraded_legacy, 21, 1} =
             Verifier.verify(%{seq: 20, last_hash: last_hash, ram_log: entries, wal_path: nil})
  end

  test "legacy в конце цепи даёт :degraded_legacy" do
    {entries, last_hash} = chain_with_legacy(20, 20)

    assert {:degraded_legacy, 21, 1} =
             Verifier.verify(%{seq: 20, last_hash: last_hash, ram_log: entries, wal_path: nil})
  end

  test "реальный разрыв seq рядом с legacy остаётся строго :corrupted" do
    {entries, last_hash} = chain_with_legacy(20, 10)
    # Удаляем sequenced-запись seq=11: prev_hash у seq=12 указывает на 11.
    entries = Enum.reject(entries, &(&1[:seq] == 11))

    assert {:corrupted, 20, 1} =
             Verifier.verify(%{seq: 20, last_hash: last_hash, ram_log: entries, wal_path: nil})
  end

  test "подмена prev_hash sequenced-записи после legacy остаётся строго :corrupted" do
    {entries, last_hash} = chain_with_legacy(20, 10)
    entries = Enum.map(entries, fn e -> if e[:seq] == 12, do: %{e | prev_hash: @genesis}, else: e end)

    assert {:corrupted, 21, 1} =
             Verifier.verify(%{seq: 20, last_hash: last_hash, ram_log: entries, wal_path: nil})
  end

  test "подмена entry_hash sequenced-записи после legacy остаётся строго :corrupted" do
    {entries, last_hash} = chain_with_legacy(20, 10)

    entries =
      Enum.map(entries, fn e ->
        if e[:seq] == 12, do: %{e | entry_hash: String.duplicate("b", 64)}, else: e
      end)

    assert {:corrupted, 21, 1} =
             Verifier.verify(%{seq: 20, last_hash: last_hash, ram_log: entries, wal_path: nil})
  end
end
