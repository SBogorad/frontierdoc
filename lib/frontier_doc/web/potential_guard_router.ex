defmodule FrontierDoc.Web.PotentialGuardRouter do
  @moduledoc """
  Подмаршрутизатор Слоя II (v56.0.0) для HTTP API контура потенциала и защиты от перегрузки.
  Подключается одной строкой в `FrontierDoc.Web.Router`:
      forward "/api/v1/potential", to: FrontierDoc.Web.PotentialGuardRouter
  Автоматически наследует проверку Bearer-токена (`authenticate_api`), CORS и `IdempotencyPlug`.
  """
  use Plug.Router
  alias FrontierDoc.PotentialGuard

  plug(:match)
  plug(:dispatch)

  post "/evaluate" do
    profile = Map.get(conn.body_params, "profile", %{})
    task = Map.get(conn.body_params, "task", %{})

    body =
      case PotentialGuard.evaluate_assignment(profile, task) do
        {:allow, meta} ->
          Map.put(meta, :decision, "allow")

        {:deny, code, meta} ->
          meta
          |> Map.put(:decision, "deny")
          |> Map.put(:code, Atom.to_string(code))
      end

    send_json(conn, 200, body)
  end

  post "/recommend" do
    profile = Map.get(conn.body_params, "profile", %{})
    tasks = Map.get(conn.body_params, "tasks", [])
    plan = PotentialGuard.recommend_tasks(profile, tasks)
    send_json(conn, 200, plan)
  end

  post "/fairness" do
    profiles = Map.get(conn.body_params, "profiles", [])
    skew_limit = Map.get(conn.body_params, "skew_limit", 1.35)
    report = PotentialGuard.check_team_fairness(profiles, skew_limit)
    send_json(conn, 200, Map.update!(report, :status, &Atom.to_string/1))
  end

  match _ do
    send_json(conn, 404, %{error: "not_found"})
  end

  defp send_json(conn, status, payload) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(payload))
  end
end
