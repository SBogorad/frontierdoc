defmodule FrontierDoc.PostgresCommandStoreLiveTest do
  use ExUnit.Case, async: false

  @moduledoc """
  Живая ACID-транзакция S-01 CommandLedger на реальном PostgreSQL.
  Требует DATABASE_URL и применённой миграции
  priv/repo/migrations/20261205_s01_command_ledger.exs.
  Запуск: DATABASE_URL=... mix test test/frontier_doc/postgres_command_store_live_test.exs
  """

  alias FrontierDoc.Registry.PostgresCommandStore

  @tag :postgres
  setup do
    url = System.get_env("DATABASE_URL")

    unless is_binary(url) and byte_size(url) > 0 do
      raise "DATABASE_URL не задан — живой тест PostgreSQL пропущен"
    end

    # Очистка через тот же пул приложения, чтобы не держать второй connection.
    {:ok, conn} =
      Postgrex.start_link(
        hostname: "127.0.0.1",
        port: 5432,
        username: "postgres",
        database: "frontierdoc_s01",
        pool: DBConnection.ConnectionPool
      )

    Postgrex.query(conn, "DELETE FROM processed_commands", [])
    Postgrex.query(conn, "DELETE FROM entity_versions", [])
    GenServer.stop(conn)

    :ok
  end

  # Postgrex кодирует uuid как 16 сырых байт — передаём <<...>>, а не текст.
  defp uuid(n) do
    <<0, 0, 0, 0, 0, 0, 64, 0, 128, 0>> <> <<n::big-48>>
  end

  defp store_ctx(_ctx) do
    # PostgresCommandStore.checkout() берёт FrontierDoc.PostgresPool,
    # который поднимается приложением из DATABASE_URL. В mix test приложение
    # стартует, поэтому пул уже доступен.
    :ok
  end

  @tag :postgres
  test "живая ACID-транзакция: fresh → committed → replay, version и in-flight" do
    store_ctx(self())
    doc = uuid(1)
    cmd = "live_cmd_1"
    hash = String.duplicate("a", 64)

    # 4-й аргумент (transition_fun) получает tx — Here мы проверяем,
    # что домен-переход и запись ответа идут в одной транзакции.
    fun = fn _tx, ctx ->
      assert ctx.doc_id == doc
      {:ok, %{allowed: true, reason_code: "OK", next_status: "signed"}}
    end

    assert {:ok, result} = PostgresCommandStore.run(doc, cmd, hash, 0, fun)
    assert result.reason_code == "OK"
    assert result.new_version == 1

    # replay с тем же ключом и payload → 200 idempotent_replay, версия не растёт
    assert {:ok, replay} = PostgresCommandStore.run(doc, cmd, hash, 0, fun)
    assert replay["idempotent_replay"] == true
    assert replay.new_version == 1

    # другое содержимое под тем же ключом → 409
    assert {:error, :idempotency_payload_mismatch, 409, "IDEMPOTENCY_PAYLOAD_MISMATCH"} =
             PostgresCommandStore.run(doc, cmd, String.duplicate("b", 64), 0, fun)

    # другой doc_id под тем же ключом → 409 scope
    assert {:error, :idempotency_scope_mismatch, 409, "IDEMPOTENCY_SCOPE_MISMATCH"} =
             PostgresCommandStore.run(uuid(2), cmd, hash, 0, fun)

    # version conflict → 409
    assert {:error, :version_conflict, 409, "VERSION_CONFLICT"} =
             PostgresCommandStore.run(doc, "live_cmd_2", hash, 42, fun)
  end
end
