defmodule FrontierDoc.AuditChainLegacyWalTest do
  @moduledoc """
  v63.1.0 (Hermes): исторический WAL на живом VPS содержит записи БЕЗ ключа `:seq`
  (и других полей, добавленных позже). `full_audit_chain/1` читала `entry.seq`
  напрямую → `KeyError` на `/api/audit/export`, `/api/cqrs/stream`, `/api/ocel2`.

  Сценарий VPS воспроизводится честно: снапшот восстанавливает `seq = 1000`
  при пустом RAM-хвосте (или хвосте короче seq), поэтому `full_audit_chain/1`
  уходит в ветку WAL — и там лежат записи разных эпох.

  Инвариант, который фиксирует тест:
  * старые записи не роняют ни чтение цепи, ни HTTP-эндпоинты;
  * порядок не ломается (записи без `:seq` сохраняют позицию из WAL);
  * верификация честно отвечает `:corrupted` по старым записям (их хеш
    пересчитать нельзя), а не падает и не говорит `:ok`;
  * записи с `:seq` в виде строки сортируются численно, дубли не роняют.
  """
  use ExUnit.Case, async: false
  use Plug.Test
  alias FrontierDoc.Dispatch.DocumentActor
  alias FrontierDoc.Storage.StorageEngine
  alias FrontierDoc.Web.Router

  @opts Router.init([])
  @snapshot_seq 3

  defp tmp_dir, do: Path.join(System.tmp_dir!(), "fd_wal_legacy_#{System.unique_integer([:positive])}")

  defp with_isolated_wal(fun) do
    dir = tmp_dir()
    wal = Path.join(dir, "merkle_audit.dlog")
    snap = Path.join(dir, "snap.etf")
    File.mkdir_p!(dir)

    # Снапшот как на VPS после рестарта. Чтобы full_audit_chain/1 ушла в WAL,
    # нужно length(wal) >= seq > length(ram): seq = 3 (длина WAL), RAM-хвост пуст.
    {:ok, _, _} =
      StorageEngine.save_snapshot(
        %{documents: %{}, audit_log: [], last_hash: String.duplicate("0", 64), seq: @snapshot_seq},
        snap
      )

    try do
      fun.(dir, wal, snap)
    after
      _ = :disk_log.close(StorageEngine.wal_name_for(wal))
      File.rm_rf!(dir)
    end
  end

  defp caesar do
    %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }
  end

  defp doc(i) do
    %{
      doc_id: "DOC-LEGACY-#{Integer.to_string(i)}",
      title: "Директива для проверки чтения исторического WAL без ключа :seq",
      amount_sesterces: 100,
      payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 70, headway_min: 5}
    }
  end

  # Исторические записи: как они лежат на VPS. Форматы разных эпох.
  defp legacy_entries do
    [
      # Эпоха 1: только event/doc_id/timestamp, без seq/prev_hash/entry_hash.
      %{event: "DISPATCH_BROADCASTED", doc_id: "OLD-1", actor: "Легат", timestamp_ms: 1_700_000_000_000},
      # Эпоха 2: есть prev_hash/entry_hash, но seq отсутствует.
      %{
        event: "DISPATCH_BROADCASTED",
        doc_id: "OLD-2",
        actor: "Легат",
        details: %{},
        prev_hash: String.duplicate("0", 64),
        entry_hash: "ab" <> String.duplicate("c", 62),
        timestamp_ms: 1_700_000_001_000
      },
      # Эпоха 3: seq есть, но в виде строки (экспорт/импорт).
      %{
        seq: "3",
        event: "DISPATCH_QUARANTINED",
        doc_id: "OLD-3",
        actor: "Легат",
        details: %{},
        prev_hash: "ab" <> String.duplicate("c", 62),
        entry_hash: "de" <> String.duplicate("f", 62),
        timestamp_ms: 1_700_000_002_000
      }
    ]
  end

  defp seed_legacy_wal(wal) do
    Enum.each(legacy_entries(), fn e -> assert :ok = StorageEngine.append_merkle_disk_log(e, wal) end)
  end

  defp start_actor(snap, wal),
    do: DocumentActor.start_link(name: nil, snapshot_path: snap, wal_path: wal)

  defp sign_one(pid), do: DocumentActor.sign_and_broadcast(pid, caesar(), doc(1), ["PROV-GALLIA"])

  # ─── Уровень актора ───

  test "list_full_audit_log не падает на WAL со старыми записями без :seq и сохраняет порядок" do
    with_isolated_wal(fn _dir, wal, snap ->
      seed_legacy_wal(wal)
      {:ok, pid} = start_actor(snap, wal)
      assert {:ok, _} = sign_one(pid)

      full = DocumentActor.list_full_audit_log(pid)
      assert length(full) == 4, "3 старые + 1 новая"

      assert Enum.map(full, &Map.get(&1, :doc_id)) == ["OLD-1", "OLD-2", "OLD-3", "DOC-LEGACY-1"],
             "порядок из WAL сохранён"

      GenServer.stop(pid)
    end)
  end

  test "verify_audit_chain отвечает corrupted, а не падает, когда в WAL есть записи без :seq" do
    with_isolated_wal(fn _dir, wal, snap ->
      seed_legacy_wal(wal)
      {:ok, pid} = start_actor(snap, wal)
      assert {:ok, _} = sign_one(pid)

      # Хеш старых записей пересчитать нельзя (нет seq) → цепь не может быть :ok.
      # Но это ДОЛЖНО быть кортеж, а не KeyError.
      assert {:corrupted, 4} = DocumentActor.verify_audit_chain_full(pid)
      assert {:corrupted, 4} = DocumentActor.verify_audit_chain(pid)
      GenServer.stop(pid)
    end)
  end

  test "записи с seq в виде строки сортируются численно, дубли по seq не роняют uniq_by" do
    with_isolated_wal(fn _dir, wal, snap ->
      seed_legacy_wal(wal)

      # Дубли с seq=7 (repair) — не должны ронить uniq_by и не должны терять записи.
      assert :ok = StorageEngine.append_merkle_disk_log(%{seq: 7, event: "X", doc_id: "DUP", actor: "a"}, wal)
      assert :ok = StorageEngine.append_merkle_disk_log(%{seq: 7, event: "X", doc_id: "DUP", actor: "a"}, wal)

      {:ok, pid} = start_actor(snap, wal)
      assert {:ok, _} = sign_one(pid)
      full = DocumentActor.list_full_audit_log(pid)
      # 3 legacy + 1 уникальный DUP + 1 новая = 5
      assert length(full) == 5

      # Порядок по seq: legacy (без seq) первыми, затем seq=4 (новая), затем seq=7 (DUP).
      assert Enum.map(full, &Map.get(&1, :doc_id)) == ["OLD-1", "OLD-2", "OLD-3", "DOC-LEGACY-1", "DUP"]
      GenServer.stop(pid)
    end)
  end

  # Эпоха 4 (найдена бенчмарком на release/v63.1.0 уже ПОСЛЕ фикса :seq):
  # полный payload (seq/event/doc_id/actor/details), но без prev_hash/entry_hash.
  # Первая запись цепи — до неё reduce_while не доходил в ранних тестах.
  #
  # v66.3.1: статус унифицирован с `Verifier` (§342 разд. 2, №709). Раньше
  # здесь был дубликат свёртки в акторе, и он отвечал `:corrupted` там, где
  # `Verifier` отвечал `:degraded_legacy`, — два ответа на одну цепь. Запись
  # без хешей нельзя проверить, но нельзя и объявить подменённой: честный
  # статус — `:degraded_legacy`. Настоящая запись всегда пишет оба хеша,
  # поэтому такой WAL мог появиться только ручной правкой.
  test "запись с полным payload, но без prev_hash/entry_hash, даёт degraded_legacy, а не KeyError" do
    with_isolated_wal(fn _dir, wal, snap ->
      for i <- 1..3 do
        assert :ok =
                 StorageEngine.append_merkle_disk_log(
                   %{seq: i, event: "DISPATCH_BROADCASTED", doc_id: "NOHASH-#{i}", actor: "a", details: %{}},
                   wal
                 )
      end

      {:ok, pid} = start_actor(snap, wal)
      assert {:degraded_legacy, 3} = DocumentActor.verify_audit_chain_full(pid)
      full = DocumentActor.list_full_audit_log(pid)
      assert length(full) == 3
      GenServer.stop(pid)
    end)
  end

  # Ровно сценарий VPS после рестарта: снапшот seq = length(WAL), RAM пуст,
  # /healthz → verify_audit_chain() → ETS пуст → GenServer → полная цепь из WAL.
  test "verify через именованный актор с пустым RAM и legacy WAL отвечает, а не падает" do
    with_isolated_wal(fn _dir, wal, snap ->
      seed_legacy_wal(wal)

      with_named_actor(snap, wal, fn ->
        assert {:corrupted, 3} = DocumentActor.verify_audit_chain()
        # И HTTP /healthz, который ходит в тот же verify_audit_chain().
        conn = conn(:get, "/healthz") |> Router.call(@opts)
        assert conn.status == 200
        {:ok, body} = Jason.decode(conn.resp_body)
        assert body["merkle_chain_status"] == ":corrupted"
        assert body["verified_blocks"] == 3
      end)
    end)
  end

  test "полностью старый WAL (ни одной записи с целочисленным seq) читается без падения" do
    with_isolated_wal(fn _dir, wal, snap ->
      seed_legacy_wal(wal)
      {:ok, pid} = start_actor(snap, wal)

      full = DocumentActor.list_full_audit_log(pid)
      assert length(full) == 3
      assert {:corrupted, 3} = DocumentActor.verify_audit_chain_full(pid)
      GenServer.stop(pid)
    end)
  end

  # ─── Уровень HTTP (ровно те эндпоинты, что упали на VPS) ───

  # Актор — дочерний процесс FrontierDoc.Supervisor (one_for_one). GenServer.stop
  # вызовет автоперезапуск супервизором и гонку за имя; поэтому отключаем child
  # через супервизор, а после теста возвращаем его на место.
  defp with_named_actor(snap, wal, fun) do
    :ok = Supervisor.terminate_child(FrontierDoc.Supervisor, DocumentActor)
    :ok = Supervisor.delete_child(FrontierDoc.Supervisor, DocumentActor)
    {:ok, _} = DocumentActor.start_link(name: DocumentActor, snapshot_path: snap, wal_path: wal)

    try do
      fun.()
    after
      if Process.whereis(DocumentActor), do: GenServer.stop(DocumentActor)
      {:ok, _} = Supervisor.start_child(FrontierDoc.Supervisor, {DocumentActor, []})
    end
  end

  test "GET /api/audit/export отвечает 200 на WAL со старыми записями (регрессия KeyError с VPS)" do
    with_isolated_wal(fn _dir, wal, snap ->
      seed_legacy_wal(wal)

      with_named_actor(snap, wal, fn ->
        assert {:ok, _} = DocumentActor.sign_and_broadcast(DocumentActor, caesar(), doc(1), ["PROV-GALLIA"])

        conn = conn(:get, "/api/audit/export") |> Router.call(@opts)
        assert conn.status == 200, "экспорт не должен падать: #{conn.status}"
        {:ok, body} = Jason.decode(conn.resp_body)
        assert length(body["audit_chain"]) == 4
        assert Enum.map(body["audit_chain"], & &1["doc_id"]) == ["OLD-1", "OLD-2", "OLD-3", "DOC-LEGACY-1"]
        assert body["merkle_integrity"]["status"] == ":corrupted"
        assert body["merkle_integrity"]["blocks"] == 4
      end)
    end)
  end

  test "GET /api/cqrs/stream и /api/ocel2 не падают на старых записях" do
    with_isolated_wal(fn _dir, wal, snap ->
      seed_legacy_wal(wal)

      with_named_actor(snap, wal, fn ->
        assert {:ok, _} = DocumentActor.sign_and_broadcast(DocumentActor, caesar(), doc(1), ["PROV-GALLIA"])

        c1 = conn(:get, "/api/cqrs/stream") |> Router.call(@opts)
        assert c1.status == 200, "cqrs/stream: #{c1.status}"

        c2 = conn(:get, "/api/ocel2") |> Router.call(@opts)
        assert c2.status == 200, "ocel2: #{c2.status}"
        {:ok, ocel} = Jason.decode(c2.resp_body)
        assert is_list(ocel["events"])
      end)
    end)
  end
end

defmodule FrontierDoc.AuditChainEtsCacheTest do
  @moduledoc """
  v63.1.0 (Hermes): `verify_audit_chain/1` для именованного актора читал ETS-кэш
  `{:audit_chain_status, …}`, а `sync_meta_ets/2` писал туда `{:ok, seq}` при
  КАЖДОЙ записи без сверки. Итог: `/api/audit/export` показывал `merkle_integrity
  .status = :ok` для любой цепи, включая повреждённую.

  Инвариант: ETS-кэш ставится только результатом реальной сверки; изменение
  цепи сбрасывает кэш; повреждённая цепь через именованный актор — `:corrupted`.
  """
  use ExUnit.Case, async: false
  alias FrontierDoc.Dispatch.DocumentActor
  alias FrontierDoc.Storage.StorageEngine

  defp caesar do
    %{
      mandate_id: "DIPLOMA-CAESAR-709",
      signer_name: "Гай Юлий Цезарь",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      actor_kind: :human,
      evectio_valid: true
    }
  end

  defp doc(i) do
    %{
      doc_id: "DOC-ETS-#{Integer.to_string(i)}",
      title: "Директива для проверки сброса ETS-кэша целостности цепи",
      amount_sesterces: 100,
      payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 70, headway_min: 5}
    }
  end

  defp with_named_actor(fun) do
    :ok = Supervisor.terminate_child(FrontierDoc.Supervisor, DocumentActor)
    :ok = Supervisor.delete_child(FrontierDoc.Supervisor, DocumentActor)
    dir = Path.join(System.tmp_dir!(), "fd_ets_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    wal = Path.join(dir, "merkle_audit.dlog")
    {:ok, _} = DocumentActor.start_link(name: DocumentActor, snapshot_path: Path.join(dir, "snap.etf"), wal_path: wal)

    try do
      fun.(wal)
    after
      if Process.whereis(DocumentActor), do: GenServer.stop(DocumentActor)
      _ = :disk_log.close(StorageEngine.wal_name_for(wal))
      File.rm_rf!(dir)
      {:ok, _} = Supervisor.start_child(FrontierDoc.Supervisor, {DocumentActor, []})
    end
  end

  test "запись в цепь сбрасывает ETS-кэш целостности; :ok ставит только реальная сверка" do
    with_named_actor(fn _wal ->
      table = :frontier_doc_meta

      assert {:ok, _} = DocumentActor.sign_and_broadcast(DocumentActor, caesar(), doc(1), ["PROV-GALLIA"])
      # До фикса здесь в ETS лежало {:audit_chain_status, {:ok, 1}} — :ok без сверки.
      assert :ets.lookup(table, :audit_chain_status) == [],
             "после записи кэш целостности обязан быть сброшен, а не подставлен как :ok"

      # Реальная сверка (ETS пуст → GenServer) ставит кэш.
      assert {:ok, 1} = DocumentActor.verify_audit_chain()
      assert :ets.lookup(table, :audit_chain_status) == [{:audit_chain_status, {:ok, 1}}]

      # Повторный вызов читает ETS — тот же результат, цепь не менялась.
      assert {:ok, 1} = DocumentActor.verify_audit_chain()

      # Новая запись снова сбрасывает кэш: результат для новой цепи неизвестен.
      assert {:ok, _} = DocumentActor.sign_and_broadcast(DocumentActor, caesar(), doc(2), ["PROV-GALLIA"])
      assert :ets.lookup(table, :audit_chain_status) == []
      assert {:ok, 2} = DocumentActor.verify_audit_chain()
    end)
  end
end
