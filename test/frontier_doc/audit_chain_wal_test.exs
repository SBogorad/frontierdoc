defmodule FrontierDoc.AuditChainWalTest do
  @moduledoc """
  Hermes (v63 backend), задача 1: риск обрезки `audit_log` в RAM.

  В v61.0.0 `DocumentActor` держит в памяти только последние 500 записей
  (`Enum.take([entry | state.audit_log], 500)`), но `verify_audit_chain`
  и `/api/audit/export` читали цепь только из RAM. При `seq > 500` первая
  запись в RAM имеет `prev_hash != genesis`, поэтому проверка отвечала
  `:corrupted`, а экспорт отдавал 500 записей вместо полной цепи.

  Полная цепь при этом целиком лежит в append-only WAL `:disk_log`
  (`StorageEngine.append_merkle_disk_log/2`). Тест фиксирует инвариант:
  при `length(ram) < seq` и верификация, и экспорт обязаны читать WAL.

  Второй дефект, закрытый здесь: `:disk_log` регистрирует логи по имени
  глобально на узел. Раньше имя было фиксированным, и второй актор с другим
  каталогом получал `{:error, {:name_already_open, _}}` и молча писал в ЧУЖОЙ
  уже открытый файл (в контейнере — потеря аудита при смене FRONTIER_STORAGE_DIR).
  Теперь имя лога выводится из пути, а путь фиксируется в `state.wal_path`.
  """
  use ExUnit.Case, async: false
  alias FrontierDoc.Dispatch.DocumentActor
  alias FrontierDoc.Storage.StorageEngine

  @ram_cap 500
  @overshoot 12

  defp tmp_dir, do: Path.join(System.tmp_dir!(), "fd_wal_#{System.unique_integer([:positive])}")

  defp with_isolated_wal(fun) do
    dir = tmp_dir()
    wal = Path.join(dir, "merkle_audit.dlog")

    try do
      fun.(dir, wal)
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
      doc_id: "DOC-WAL-CAP-#{Integer.to_string(i)}",
      title: "Директива для проверки полной цепи Меркла из WAL при переполнении RAM-кэша",
      amount_sesterces: 100,
      payload: %{type: :cui_capacity, corridor: "Roma — Mediolanum", util_pct: 70, headway_min: 5}
    }
  end

  defp start_actor(dir, wal),
    do: DocumentActor.start_link(name: nil, snapshot_path: Path.join(dir, "snap.etf"), wal_path: wal)

  defp sign_many(pid, n) do
    for i <- 1..n do
      assert {:ok, _} = DocumentActor.sign_and_broadcast(pid, caesar(), doc(i), ["PROV-GALLIA"])
    end
  end

  test "verify_audit_chain читает полную цепь из WAL, когда RAM-кэш обрезан" do
    with_isolated_wal(fn dir, wal ->
      {:ok, pid} = start_actor(dir, wal)
      total = @ram_cap + @overshoot
      sign_many(pid, total)

      ram_log = DocumentActor.list_audit_log(pid)
      assert length(ram_log) == @ram_cap, "RAM-кэш обязан быть ограничен #{@ram_cap}"

      assert {:ok, wal_entries} = StorageEngine.read_merkle_disk_log(wal)
      assert length(wal_entries) == total

      # До фикса: {:corrupted, 500} — первая RAM-запись ссылается не на genesis.
      assert {:ok, ^total} = DocumentActor.verify_audit_chain(pid)
      assert {:ok, ^total} = DocumentActor.verify_audit_chain_full(pid)

      GenServer.stop(pid)
    end)
  end

  test "list_full_audit_log отдаёт всю цепь из WAL, а не только RAM-хвост" do
    with_isolated_wal(fn dir, wal ->
      {:ok, pid} = start_actor(dir, wal)
      total = @ram_cap + @overshoot
      sign_many(pid, total)

      full = DocumentActor.list_full_audit_log(pid)
      assert length(full) == total
      assert Enum.map(full, & &1.seq) == Enum.to_list(1..total)

      # Хвост RAM-кэша совпадает с хвостом полной цепи.
      ram = DocumentActor.list_audit_log(pid)
      assert Enum.reverse(ram) == Enum.take(full, -@ram_cap)

      GenServer.stop(pid)
    end)
  end

  test "WAL пишется по wal_path из state, а не по FRONTIER_STORAGE_DIR на момент записи" do
    with_isolated_wal(fn dir, wal ->
      other = Path.join(dir, "other")
      File.mkdir_p!(other)
      prev = System.get_env("FRONTIER_STORAGE_DIR")
      System.put_env("FRONTIER_STORAGE_DIR", other)

      try do
        {:ok, pid} = start_actor(dir, wal)
        sign_many(pid, 3)
        GenServer.stop(pid)
      after
        if prev, do: System.put_env("FRONTIER_STORAGE_DIR", prev), else: System.delete_env("FRONTIER_STORAGE_DIR")
      end

      assert File.exists?(wal), "запись обязана уйти в wal_path актора"
      assert {:ok, entries} = StorageEngine.read_merkle_disk_log(wal)
      assert length(entries) == 3
      assert File.ls!(other) == [], "FRONTIER_STORAGE_DIR не должен перехватывать WAL актора"
    end)
  end

  test "два актора с разными wal_path не перехватывают лог друг у друга" do
    with_isolated_wal(fn dir, wal_a ->
      dir_b = Path.join(dir, "b")
      wal_b = Path.join(dir_b, "merkle_audit.dlog")
      File.mkdir_p!(dir_b)
      {:ok, pid_a} = start_actor(dir, wal_a)
      {:ok, pid_b} = start_actor(dir_b, wal_b)

      sign_many(pid_a, 5)
      sign_many(pid_b, 7)

      assert {:ok, a} = StorageEngine.read_merkle_disk_log(wal_a)
      assert {:ok, b} = StorageEngine.read_merkle_disk_log(wal_b)
      assert length(a) == 5
      assert length(b) == 7

      assert {:ok, 5} = DocumentActor.verify_audit_chain(pid_a)
      assert {:ok, 7} = DocumentActor.verify_audit_chain(pid_b)

      GenServer.stop(pid_a)
      GenServer.stop(pid_b)
      _ = :disk_log.close(StorageEngine.wal_name_for(wal_b))
    end)
  end

  test "при потерянном WAL верификация отвечает corrupted, а не ok по обрезанному хвосту" do
    with_isolated_wal(fn dir, wal ->
      {:ok, pid} = start_actor(dir, wal)
      total = @ram_cap + @overshoot
      sign_many(pid, total)
      GenServer.stop(pid)
      _ = :disk_log.close(StorageEngine.wal_name_for(wal))

      # Снапшот восстановил seq = total и хвост 500, но WAL (единственный источник
      # полной цепи) потерян. Проверка не имеет права говорить :ok по хвосту:
      # первая запись хвоста ссылается не на genesis.
      File.rm(wal)
      {:ok, pid2} = start_actor(dir, wal)
      assert {:corrupted, @ram_cap} = DocumentActor.verify_audit_chain_full(pid2)
      assert {:corrupted, @ram_cap} = DocumentActor.verify_audit_chain(pid2)
      GenServer.stop(pid2)
    end)
  end
end
