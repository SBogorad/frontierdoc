defmodule FrontierDoc.SeedDemoIdempotencyTest do
  @moduledoc """
  v63.2.0 (№342): защита `SeedDemo.seed!/2` от повторного выполнения при
  рестарте контейнера. Раньше `Task` в `application.ex` при каждом старте
  подписывал те же 6 демо-документов заново → дубли в Мерkle-цепи и рост
  audit_log без действительно новых событий.
  """
  use ExUnit.Case, async: false
  alias FrontierDoc.Dispatch.{DocumentActor, SeedDemo}

  setup do
    # Изолируем актор и ETS-метатаблицу от остальных тестов.
    dir = Path.join(System.tmp_dir!(), "fd_seed_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    :ok = Supervisor.terminate_child(FrontierDoc.Supervisor, DocumentActor)
    :ok = Supervisor.delete_child(FrontierDoc.Supervisor, DocumentActor)

    {:ok, pid} =
      DocumentActor.start_link(
        name: DocumentActor,
        snapshot_path: Path.join(dir, "snap.etf"),
        wal_path: Path.join(dir, "merkle_audit.dlog")
      )

    on_exit(fn ->
      # Гонка (найдена на прогоне v66.5.0): актор связан с процессом теста и
      # может умереть между `whereis/1` и `GenServer.stop/2` — тогда teardown
      # падал ДО восстановления глобального актора, и каскадом падали все
      # тесты, зависящие от DocumentActor. Teardown сделан устойчивым.
      case Process.whereis(DocumentActor) do
        nil ->
          :ok

        pid ->
          try do
            if Process.alive?(pid), do: GenServer.stop(pid, :normal, 5_000)
          catch
            :exit, _ -> :ok
          end
      end

      case Supervisor.start_child(FrontierDoc.Supervisor, {DocumentActor, []}) do
        {:ok, _pid} -> :ok
        {:error, {:already_started, _pid}} -> :ok
      end

      File.rm_rf!(dir)
    end)

    %{pid: pid}
  end

  test "повторный seed! после successful run ничего не меняет" do
    assert :ok = SeedDemo.seed!()
    docs_after_first = length(DocumentActor.list_all_documents())
    audit_after_first = DocumentActor.list_audit_log() |> length()
    assert docs_after_first > 0

    assert :already_seeded = SeedDemo.seed!()
    assert length(DocumentActor.list_all_documents()) == docs_after_first
    assert DocumentActor.list_audit_log() |> length() == audit_after_first
  end

  test "два параллельных seed! создают документы ровно один раз" do
    parent = self()

    tasks =
      for _ <- 1..2 do
        Task.async(fn ->
          r = SeedDemo.seed!()
          send(parent, {:result, r})
          r
        end)
      end

    results = Task.await_many(tasks, 15_000)
    assert Enum.count(results, &(&1 == :ok)) == 1
    assert Enum.count(results, &(&1 == :already_seeded)) == 1

    # Один из шести демо-документов карантинируется Фронтиром (OPENAPI-TYPESPEC-
    # STRICT / AI-ANTISLOP), поэтому в реестре 5. Важно, что это ровно столько же,
    # сколько даёт одиночный проход, — а не 10 после двух параллельных сидов.
    assert length(DocumentActor.list_all_documents()) == 5
  end

  test "force: true пересоздаёт демо-набор после reset_state" do
    assert :ok = SeedDemo.seed!()
    first_docs = length(DocumentActor.list_all_documents())
    assert :ok = DocumentActor.reset_state()
    assert DocumentActor.list_all_documents() == []

    assert :ok = SeedDemo.seed!(DocumentActor, force: true)
    assert length(DocumentActor.list_all_documents()) == first_docs
  end
end
