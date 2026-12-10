defmodule FrontierDoc.Application do
  @moduledoc false
  use Application
  require Logger

  # Пул соединений Tier 3. Поднимается только при FRONTIER_STORAGE=postgres:
  # при локальном старте (ETS) лишних соединений не открываем.
  defp postgres_pool_spec do
    case {System.get_env("FRONTIER_STORAGE", "ets"), System.get_env("DATABASE_URL")} do
      {"postgres", url} when is_binary(url) ->
        uri = URI.parse(url)

        {username, password} =
          case uri.userinfo do
            nil ->
              {"postgres", "postgres"}

            "" ->
              {"postgres", "postgres"}

            info ->
              case String.split(info, ":", parts: 2) do
                [u, p] -> {u, p}
                [u] -> {u, "postgres"}
              end
          end

        %{
          id: FrontierDoc.PostgresPool,
          start:
            {Postgrex, :start_link,
             [
               [
                 name: FrontierDoc.PostgresPool,
                 pool_size: parse_db_pool_size(System.get_env("FRONTIER_DB_POOL_SIZE"), 20),
                 queue_target: 500,
                 queue_interval: 5_000,
                 hostname: uri.host || "localhost",
                 port: uri.port || 5432,
                 username: username,
                 password: password,
                 database: String.trim_leading(uri.path || "/postgres", "/")
               ]
             ]}
        }

      _ ->
        # Пул не нужен: возвращаем nil, и он отфильтровывается из children.
        nil
    end
  end

  @impl true
  def start(_type, _args) do
    port = String.to_integer(System.get_env("PORT") || "4000")

    base_children =
      [
        %{
          id: :frontier_doc_pg,
          start: {:pg, :start_link, [:frontier_doc_pg]}
        },
        {Registry, keys: :duplicate, name: FrontierDoc.EventBus},
        {Registry, keys: :unique, name: FrontierDoc.AgentRegistry},
        {Task.Supervisor, name: FrontierDoc.LlmTaskSupervisor},
        {DynamicSupervisor, strategy: :one_for_one, name: FrontierDoc.AgentSupervisor},
        {FrontierDoc.Dispatch.DocumentActor, []},
        {FrontierDoc.DogfoodingHub, []},
        # 0.1.0: серверный обмен сообщениями между живыми участниками.
        {FrontierDoc.Messages, []},
        # dev/v0.1.0: S-01/S-16 HTTP-контур (15 маршрутов).
        {FrontierDoc.Web.S01S16Store, []},
        # ADR-012 Stage 1: auth/groups/AI ACL/promotion gate state.
        {FrontierDoc.Stage1.Store, []},
        # ADR-010: исторический контур поднимается только при включённом флаге
        # FRONTIERDOC_HISTORICAL_1885=1 (в тестовом окружении — всегда, тесты
        # управляют флагом на уровне роутера и own setup).
        {FrontierDoc.WebRtcSignaling, []},
        {Task, fn -> FrontierDoc.Dispatch.SeedDemo.seed!() end}
      ]
      |> then(fn children -> [postgres_pool_spec() | children] |> Enum.reject(&is_nil/1) end)

    # В релизе модуля Mix нет, поэтому определяем режим без него.
    test_env? = Application.get_env(:frontier_doc, :env) == :test

    historical_children =
      if test_env? or System.get_env("FRONTIERDOC_HISTORICAL_1885") == "1" do
        [{FrontierDocHistorical.Year1885, []}]
      else
        []
      end

    children =
      if test_env? do
        historical_children ++ base_children
      else
        Logger.info("Запуск веб-пульта FrontierDoc v13 (Cursus Publicus) на http://localhost:#{port}")
        # Слушаем 0.0.0.0: стенд должен быть доступен с других машин
        # (LAN / Tailscale / VPS), а не только с localhost.
        ip = {0, 0, 0, 0}

        historical_children ++
          base_children ++
          [
            {Bandit, plug: FrontierDoc.Web.Router, scheme: :http, port: port, ip: ip}
          ]
      end

    opts = [strategy: :one_for_one, name: FrontierDoc.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp parse_db_pool_size(nil, default), do: default

  defp parse_db_pool_size(raw, default) when is_binary(raw) do
    case Integer.parse(String.trim(raw)) do
      {n, ""} when n >= 2 and n <= 100 -> n
      _ -> default
    end
  end
end
