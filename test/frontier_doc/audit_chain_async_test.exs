defmodule FrontierDoc.AuditChainAsyncTest do
  @moduledoc """
  v63.2.0 (№338, №342): сверка цепи идёт в Task вне актора, а в ответе есть
  `legacy_unverifiable_count` и статус `:degraded_legacy`.
  """
  use ExUnit.Case, async: false
  alias FrontierDoc.AuditChain.Verifier
  alias FrontierDoc.Dispatch.DocumentActor
  alias FrontierDoc.Storage.StorageEngine

  @genesis String.duplicate("0", 64)
  @hash String.duplicate("a", 64)

  # Хеш считается тем же payload, что и в compute_entry_hash/6 актора —
  # подставленный фиктивный @hash давал ложное :corrupted в первых двух тестах.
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

  test "Verifier: полная валидная цепь без legacy — :ok" do
    e1 = entry(1, @genesis)
    assert {:ok, 1, 0} = Verifier.verify(%{seq: 1, ram_log: [e1], wal_path: nil})
  end

  test "Verifier: историческая запись без хешей — :degraded_legacy с count (№342 разд. 2)" do
    # Одна полная запись и одна legacy без prev_hash/entry_hash.
    e1 = entry(1, @genesis)
    legacy = %{seq: 2, event: "DISPATCH_BROADCASTED", doc_id: "OLD", actor: "a", details: %{}, prev_hash: @hash}
    assert {:degraded_legacy, 2, 1} = Verifier.verify(%{seq: 2, ram_log: [e1, legacy], wal_path: nil})
  end

  # Регрессия №375: legacy-запись без :seq не должна удлинять цепь в сравнении
  # со счётчиком актора. До исправления: 1 legacy + 3521 новых → length=3522,
  # seq=3521 → complete? false → :corrupted вместо :degraded_legacy.
  test "Verifier: 1 legacy без :seq + N новых → :degraded_legacy (№375 off-by-one)" do
    n = 3_521

    sequenced =
      Enum.reduce(1..n, {@genesis, []}, fn seq, {prev, acc} ->
        e = entry(seq, prev)
        {e.entry_hash, [e | acc]}
      end)
      |> elem(1)
      |> Enum.reverse()

    legacy = %{event: "OLD_BROADCAST", doc_id: "OLD", actor: "a", details: %{}}
    entries = [legacy | sequenced]

    assert {:degraded_legacy, 3_522, 1} =
             Verifier.verify(%{seq: n, ram_log: entries, wal_path: nil})
  end

  test "Verifier: разрыв в sequenced-записях остаётся :corrupted (№375 не ослабляет проверку)" do
    e1 = entry(1, @genesis)
    e3 = entry(3, @hash)
    legacy = %{event: "OLD_BROADCAST", doc_id: "OLD", actor: "a", details: %{}}

    assert {:corrupted, 3, 1} =
             Verifier.verify(%{seq: 2, ram_log: [legacy, e1, e3], wal_path: nil})
  end

  test "Verifier: повреждена запись С :seq — :corrupted, а не degraded (№342 разд. 2)" do
    e1 = %{entry(1, @genesis) | entry_hash: "bad" <> String.duplicate("0", 61)}
    assert {:corrupted, 1, 0} = Verifier.verify(%{seq: 1, ram_log: [e1], wal_path: nil})
  end

  test "снимок актора не содержит свёрки: seq/last_hash/wal_path/ram_log и O(1)" do
    dir = Path.join(System.tmp_dir!(), "fd_snap_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    {:ok, pid} =
      DocumentActor.start_link(
        name: nil,
        snapshot_path: Path.join(dir, "snap.etf"),
        wal_path: Path.join(dir, "merkle_audit.dlog")
      )

    snap = DocumentActor.audit_chain_snapshot(pid)
    assert %{seq: 0, last_hash: @genesis, ram_log: []} = snap
    assert is_binary(Map.get(snap, :wal_path))
    GenServer.stop(pid)
    File.rm_rf!(dir)
  end

  test "verify_audit_chain_async возвращает совместимый 2-кортеж, detailed — 3-кортеж" do
    dir = Path.join(System.tmp_dir!(), "fd_async_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    {:ok, pid} =
      DocumentActor.start_link(
        name: nil,
        snapshot_path: Path.join(dir, "snap.etf"),
        wal_path: Path.join(dir, "merkle_audit.dlog")
      )

    assert {:ok, 0} = DocumentActor.verify_audit_chain_async(pid)
    assert {:ok, 0, 0} = DocumentActor.verify_audit_chain_detailed(pid)
    GenServer.stop(pid)
    File.rm_rf!(dir)
  end
end
