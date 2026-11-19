defmodule FrontierDoc.Application do
  @moduledoc false
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    port = String.to_integer(System.get_env("PORT") || "4000")

    base_children = [
      %{
        id: :frontier_doc_pg,
        start: {:pg, :start_link, [:frontier_doc_pg]}
      },
      {Registry, keys: :duplicate, name: FrontierDoc.EventBus},
      {Registry, keys: :unique, name: FrontierDoc.AgentRegistry},
      {Task.Supervisor, name: FrontierDoc.LlmTaskSupervisor},
      {PartitionSupervisor, child_spec: DynamicSupervisor, name: FrontierDoc.DocPartitionSupervisor},
      {DynamicSupervisor, strategy: :one_for_one, name: FrontierDoc.AgentSupervisor},
      {FrontierDoc.Dispatch.DocumentActor, []},
      {Task, fn -> FrontierDoc.Dispatch.SeedDemo.seed!() end}
    ]

    # В релизе модуля Mix нет, поэтому определяем режим без него.
    test_env? = Application.get_env(:frontier_doc, :env) == :test

    children =
      if test_env? do
        base_children
      else
        Logger.info("Запуск веб-пульта FrontierDoc v13 (Cursus Publicus) на http://localhost:#{port}")
        base_children ++ [{Bandit, plug: FrontierDoc.Web.Router, scheme: :http, port: port}]
      end

    opts = [strategy: :one_for_one, name: FrontierDoc.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
