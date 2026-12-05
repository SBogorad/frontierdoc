defmodule FrontierDoc.PostgresCommandStoreTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Registry.PostgresCommandStore
  alias FrontierDoc.Web.Router

  @moduledoc """
  Fail-closed проверка SQL-бэкенда S-01 (v66.3.2).
  Реальная ACID-транзакция требует DATABASE_URL (зона VPS/Orca) — здесь
  честно проверяется, что без БД нет тихого перехода на ETS, а строго 503.
  """

  test "available?/0 false без DATABASE_URL" do
    former = System.get_env("DATABASE_URL")
    System.delete_env("DATABASE_URL")

    on_exit(fn ->
      case former do
        nil -> System.delete_env("DATABASE_URL")
        v -> System.put_env("DATABASE_URL", v)
      end
    end)

    refute PostgresCommandStore.available?()
  end

  test "run/5 fail-closed: {:error, :postgres_unavailable, 503, ...}" do
    former = System.get_env("DATABASE_URL")
    System.delete_env("DATABASE_URL")

    on_exit(fn ->
      case former do
        nil -> System.delete_env("DATABASE_URL")
        v -> System.put_env("DATABASE_URL", v)
      end
    end)

    assert {:error, :postgres_unavailable, 503, "RegistryUnavailable"} =
             PostgresCommandStore.run("doc", "cmd", String.duplicate("a", 64), 0, fn _, _ ->
               {:ok, %{allowed: true}}
             end)
  end

  test "POST /transition в postgres-режиме без БД → 503 (не ETS, не 200)" do
    former_storage = System.get_env("FRONTIER_STORAGE")
    former_db = System.get_env("DATABASE_URL")
    System.put_env("FRONTIER_STORAGE", "postgres")
    System.delete_env("DATABASE_URL")

    on_exit(fn ->
      case former_storage do
        nil -> System.delete_env("FRONTIER_STORAGE")
        v -> System.put_env("FRONTIER_STORAGE", v)
      end

      case former_db do
        nil -> System.delete_env("DATABASE_URL")
        v -> System.put_env("DATABASE_URL", v)
      end
    end)

    body =
      Jason.encode!(%{
        "command_id" => "pg_fail_cmd",
        "doc_id" => "doc",
        "from_status" => "draft",
        "to_status" => "signed",
        "actor_id" => "a",
        "expected_context_sha256" => "x"
      })

    conn =
      conn(:post, "/api/registry/documents/doc/transition", body)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Router.call([])

    assert conn.status == 503
    assert String.contains?(conn.resp_body, "RegistryUnavailable")
  end
end
